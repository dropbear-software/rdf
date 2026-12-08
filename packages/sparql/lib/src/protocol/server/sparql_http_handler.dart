import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show
        Graph,
        InMemoryGraph,
        IriTerm,
        RdfVersionProfile,
        UnmodifiableGraphView,
        findUnpairedSurrogateOffset;

import '../../byte_budget_transformer.dart';
import '../../http/http_transport_utils.dart'
    show
        discardStream,
        formatRedactedEndpointTarget,
        hasNonIdentityContentEncoding,
        sanitizeOutboundRetryAfter,
        scrubDiagnosticErrorMessage,
        stripUriUserInfoQueryAndFragment,
        validateHttpEndpointBase;
import '../../http/server_framing_utils.dart';
import '../../http/sparql_http_response.dart';
import '../../http/sparql_server_diagnostic.dart';
import '../../media/bounded_graph.dart' show defaultMaxGraphTriples;
import '../../media/content_negotiation.dart';
import '../../media/rdf_graph_media_codec.dart';
import '../../results_json/sparql_json_results_codec.dart'
    show SparqlJsonResultsCodec, sparqlJsonResults;
import '../../sparql_engine_exception.dart';
import '../sparql_dataset.dart';
import '../sparql_exception.dart';
import '../sparql_executor.dart';
import '../sparql_protocol_coding.dart' show tryDecodeStrictSparqlParams;
import '../sparql_result.dart';

/// Framework-neutral W3C SPARQL 1.2 Protocol HTTP server handler supporting
/// `/query`, `/update`, and unified `/sparql` endpoints over `GET`, `HEAD`,
/// `POST`, and IETF RFC 10008 HTTP `QUERY`, with opt-in W3C SPARQL 1.2 Service
/// Description serving on bare `GET` and `HEAD`.
///
/// Operates on plain HTTP request primitives (`method`, `requestUri`,
/// `headers`, `body`) so callers can wire it into `package:shelf`, `dart:io`
/// `HttpServer`, serverless Fetch workers, MCP servers, or socket-free
/// `MockClient.streaming` test harnesses across VM, `dart2js`, and `dart2wasm`.
final class SparqlHttpHandler {
  /// Default maximum inbound `POST` or `QUERY` payload size (`16 MiB`).
  static const int defaultMaxPayloadBytes = 16 * 1024 * 1024;

  /// Default maximum total dataset graph IRIs (`default-graph-uri` +
  /// `named-graph-uri` or `using-graph-uri` + `using-named-graph-uri`) accepted
  /// per request (`1,024`).
  static const int defaultMaxDatasetIris = 1024;

  static final IriTerm _sdEndpointPredicate = IriTerm.parse(
    'http://www.w3.org/ns/sparql-service-description#endpoint',
  );

  /// Canonical public HTTP/HTTPS endpoint [Iri] (without `?query` or
  /// `#fragment`) whose normalized URL path is matched by [handle].
  final Iri endpointIri;

  /// Optional read executor handling SPARQL 1.2 Query operations (`GET`, `HEAD`,
  /// `QUERY`, `POST application/sparql-query`, and
  /// `POST`/`QUERY application/x-www-form-urlencoded` with `query=`).
  final SparqlQueryExecutor? queryExecutor;

  /// Optional write executor handling SPARQL 1.2 Update operations
  /// (`POST application/sparql-update` and
  /// `POST application/x-www-form-urlencoded` with `update=`).
  final SparqlUpdateExecutor? updateExecutor;

  /// Unmodifiable ordered list of supported outbound [RdfGraphMediaCodec]s for
  /// `CONSTRUCT`, `DESCRIBE`, and bare-`GET` [serviceDescription] responses.
  ///
  /// Passing `const []` is permitted for `SELECT`/`ASK`/Update-only servers
  /// when [serviceDescription] is `null` (returning `406 Not Acceptable` on
  /// `CONSTRUCT`/`DESCRIBE` while eliminating `TurtleEncoder` and
  /// `NTriplesEncoder` from compiled bundles).
  final List<RdfGraphMediaCodec> graphCodecs;

  /// Outbound `.srj` codec used to serialize [SparqlResultsDocument] responses.
  final SparqlJsonResultsCodec resultsCodec;

  /// Optional immutable W3C SPARQL 1.2 Service Description RDF [Graph] served
  /// on bare `GET` and `HEAD` requests (containing no `?` query delimiter).
  ///
  /// Defaults to `null` (private-by-default: bare `GET` returns
  /// `400 Bad Request` with an empty body).
  late final Graph? serviceDescription;

  /// Maximum inbound `POST` or `QUERY` payload bytes accepted (`413` on
  /// overflow).
  final int maxPayloadBytes;

  /// Maximum dataset graph IRIs accepted per request (`413` on overflow).
  final int maxDatasetIris;

  /// Optional end-to-end request budget (`> Duration.zero` when non-null).
  ///
  /// Enforced in two single-owner phases:
  /// 1. **Phase 1 (Inbound body stream):** Bounds handler-owned stream reads on
  ///    `GET`/`HEAD` `0`-byte probes and `POST`/`QUERY` payloads, cancelling
  ///    stalled subscriptions and returning `503 Service Unavailable`.
  /// 2. **Phase 2 (Executor evaluation):** Delegates the remaining budget
  ///    directly to [SparqlQueryExecutor.query] or
  ///    [SparqlUpdateExecutor.update] via `timeout` rather than racing an outer
  ///    handler timer, allowing local transactional stores (`503`) and
  ///    downstream HTTP proxies (`504`) to linearize cancellation cleanly.
  final Duration? requestTimeout;

  /// Optional observer invoked synchronously in the caller's active `Zone` once
  /// per matched `4xx` or `5xx` response.
  final void Function(SparqlServerDiagnostic)? onDiagnostic;

  final ({String path, String redactedTarget, Iri endpointBaseIri}) _endpoint;
  late final InMemoryGraph? _serviceDescriptionSnapshot;

  /// Creates a [SparqlHttpHandler] serving [queryExecutor] and/or
  /// [updateExecutor] at [endpointIri].
  ///
  /// Throws [ArgumentError] if [endpointIri] is not a valid query- and
  /// fragment-free `http`/`https` IRI, if both [queryExecutor] and
  /// [updateExecutor] are `null`, or if non-null [serviceDescription] is paired
  /// with empty [graphCodecs] or lacks a matching
  /// `(_, sd:endpoint, <endpointBaseIri>)` triple. Throws [RangeError] if
  /// [maxPayloadBytes] `<= 0`, [maxDatasetIris] `<= 0`, or non-null
  /// [requestTimeout] `<= Duration.zero`.
  SparqlHttpHandler({
    required this.endpointIri,
    this.queryExecutor,
    this.updateExecutor,
    List<RdfGraphMediaCodec> graphCodecs = RdfGraphMediaCodec.defaultCodecs,
    this.resultsCodec = sparqlJsonResults,
    Graph? serviceDescription,
    this.maxPayloadBytes = defaultMaxPayloadBytes,
    this.maxDatasetIris = defaultMaxDatasetIris,
    this.requestTimeout,
    this.onDiagnostic,
  }) : graphCodecs = graphCodecs.isEmpty
           ? const <RdfGraphMediaCodec>[]
           : List<RdfGraphMediaCodec>.unmodifiable(graphCodecs),
       _endpoint = _resolveEndpoint(endpointIri) {
    if (queryExecutor == null && updateExecutor == null) {
      throw ArgumentError(
        'At least one of queryExecutor or updateExecutor must be provided.',
      );
    }
    if (maxPayloadBytes <= 0) {
      throw RangeError.value(
        maxPayloadBytes,
        'maxPayloadBytes',
        'maxPayloadBytes must be greater than zero.',
      );
    }
    if (maxDatasetIris <= 0) {
      throw RangeError.value(
        maxDatasetIris,
        'maxDatasetIris',
        'maxDatasetIris must be greater than zero.',
      );
    }
    final timeout = requestTimeout;
    if (timeout != null && timeout <= Duration.zero) {
      throw RangeError.value(
        timeout.inMicroseconds,
        'requestTimeout',
        'requestTimeout must be greater than Duration.zero.',
      );
    }

    if (serviceDescription == null) {
      _serviceDescriptionSnapshot = null;
      this.serviceDescription = null;
    } else {
      if (this.graphCodecs.isEmpty) {
        throw ArgumentError.value(
          this.graphCodecs,
          'graphCodecs',
          'At least one RdfGraphMediaCodec is required when serviceDescription is provided.',
        );
      }
      if (serviceDescription.length > defaultMaxGraphTriples) {
        throw ArgumentError.value(
          serviceDescription.length,
          'serviceDescription',
          'serviceDescription triple count exceeds $defaultMaxGraphTriples.',
        );
      }
      final snapshot = InMemoryGraph()..addAll(serviceDescription.triples);
      final expectedEndpointObject = IriTerm(_endpoint.endpointBaseIri);
      if (snapshot
          .match(
            predicate: _sdEndpointPredicate,
            object: expectedEndpointObject,
          )
          .isEmpty) {
        throw ArgumentError.value(
          serviceDescription,
          'serviceDescription',
          'serviceDescription must contain at least one '
              '(_, sd:endpoint, <${_endpoint.endpointBaseIri.value}>) triple.',
        );
      }
      _serviceDescriptionSnapshot = snapshot;
      this.serviceDescription = UnmodifiableGraphView(snapshot);
    }
  }

  static ({String path, String redactedTarget, Iri endpointBaseIri})
  _resolveEndpoint(Iri endpointIri) {
    final endpointUri = validateHttpEndpointBase(
      endpointIri,
      argName: 'endpointIri',
      allowQuery: false,
    );
    return (
      path: endpointUri.path.isEmpty ? '/' : endpointUri.path,
      redactedTarget: formatRedactedEndpointTarget(endpointUri),
      endpointBaseIri: stripUriUserInfoQueryAndFragment(endpointIri),
    );
  }

  /// Processes an incoming HTTP request and returns an immutable
  /// [SparqlHttpResponse].
  ///
  /// When [requestUri]'s normalized path does not match [endpointIri], returns
  /// `404 Not Found` immediately without listening to [body] or invoking
  /// [onDiagnostic].
  Future<SparqlHttpResponse> handle(
    String method,
    Uri requestUri,
    Map<String, String> headers,
    Stream<List<int>> body,
  ) async {
    // 1. Exact normalized path match BEFORE entering the stream-discard guard.
    final reqPath = requestUri.path.isEmpty ? '/' : requestUri.path;
    if (reqPath != _endpoint.path) {
      return SparqlHttpResponse(statusCode: 404);
    }

    final stopwatch = Stopwatch()..start();
    var activeStage = SparqlDiagnosticStage.wireValidation;
    var bodyConsumed = false;
    try {
      // 2. HTTP method check BEFORE inspecting #fragment, query, or headers.
      final sdSnapshot = _serviceDescriptionSnapshot;
      if (queryExecutor == null) {
        final allowServiceDesc = sdSnapshot != null;
        final isAllowedMethod = allowServiceDesc
            ? (method == 'GET' || method == 'HEAD' || method == 'POST')
            : method == 'POST';
        if (!isAllowedMethod) {
          return _errorResponse(
            statusCode: 405,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'HTTP method is not allowed on update-only endpoint.',
            headers: <String, String>{
              'allow': allowServiceDesc ? 'GET, HEAD, POST' : 'POST',
            },
          );
        }
      } else if (method != 'GET' &&
          method != 'HEAD' &&
          method != 'POST' &&
          method != 'QUERY') {
        return _errorResponse(
          statusCode: 405,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: 'HTTP method is not allowed on SPARQL Protocol endpoint.',
          headers: const <String, String>{'allow': 'GET, HEAD, POST, QUERY'},
        );
      }

      // 3. Raw URI #fragment / trailing '?' scan, strict URL query decode, and
      // single-pass case-insensitive header fold.
      final rawUri = requestUri.toString();
      if (rawUri.contains('#')) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: 'Request URI must not contain a #fragment.',
        );
      }
      final qIdx = rawUri.indexOf('?');
      List<(String, String)> urlParams = const <(String, String)>[];
      if (qIdx >= 0) {
        final rawQuery = rawUri.substring(qIdx + 1);
        if (rawQuery.isEmpty) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'Request URI must not end with an empty "?" delimiter.',
          );
        }
        final decodedUrlParams = tryDecodeStrictSparqlParams(
          rawQuery,
          plusAsSpace: false,
        );
        if (decodedUrlParams == null) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message:
                'Malformed or unsupported SPARQL Protocol URL query parameter.',
          );
        }
        urlParams = decodedUrlParams;
      }

      final foldedHeaders = foldServerRequestHeaders(headers);
      if (foldedHeaders.duplicateHeaderError != null) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: foldedHeaders.duplicateHeaderError!,
        );
      }
      final contentLengthHeader = foldedHeaders.contentLength;
      final contentTypeHeader = foldedHeaders.contentType;
      final contentEncodingHeader = foldedHeaders.contentEncoding;
      final acceptHeader = foldedHeaders.accept;

      // 4. GET / HEAD: bare Service Description serving or parameterized query.
      if (method == 'GET' || method == 'HEAD') {
        switch (inspectContentLength(contentLengthHeader, 0)) {
          case ContentLengthAbsent() || ContentLengthOk(length: 0):
            break;
          case ContentLengthMalformed() ||
              ContentLengthExceedsLimit() ||
              ContentLengthOk():
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'GET and HEAD requests must not declare a non-zero or malformed Content-Length.',
            );
        }

        if (qIdx < 0 && sdSnapshot != null) {
          final sdNegotiated = negotiateOutboundCodec(
            acceptHeader,
            graphCodecs,
            sdSnapshot.minimumProfile,
          );
          final RdfGraphMediaCodec selectedCodec;
          final String selectedContentType;
          switch (sdNegotiated) {
            case AcceptMalformed(:final detail):
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: SparqlDiagnosticStage.serviceDescription,
                elapsed: stopwatch.elapsed,
                message: detail,
              );
            case AcceptNotAcceptable(:final detail):
              return _errorResponse(
                statusCode: 406,
                method: method,
                stage: SparqlDiagnosticStage.serviceDescription,
                elapsed: stopwatch.elapsed,
                message: detail,
                headers: const <String, String>{'vary': 'Accept'},
              );
            case AcceptMatched(:final codec, :final contentTypeHeader):
              selectedCodec = codec;
              selectedContentType = contentTypeHeader;
          }

          activeStage = SparqlDiagnosticStage.inboundStream;
          bodyConsumed = true;
          try {
            await readServerRequestStreamBounded(
              body,
              maxBytes: 0,
              requestTimeout: requestTimeout,
              stopwatch: stopwatch,
            );
          } on ServerStreamTimeoutException {
            return _errorResponse(
              statusCode: 503,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'Timed out reading inbound request body stream.',
            );
          } on ByteBudgetExceededException {
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'GET and HEAD requests must have an empty body.',
            );
          } on Object catch (e) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: scrubDiagnosticErrorMessage(e),
            );
          }

          final outHeaders = <String, String>{
            'content-type': selectedContentType,
            'vary': 'Accept',
          };
          if (method == 'HEAD') {
            return SparqlHttpResponse(statusCode: 200, headers: outHeaders);
          }
          return SparqlHttpResponse(
            statusCode: 200,
            headers: outHeaders,
            body: selectedCodec.encodeUtf8Stream(sdSnapshot),
          );
        }

        if (queryExecutor == null) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'Parameterized GET and HEAD requests are not supported on an update-only endpoint.',
          );
        }

        String? sparqlQuery;
        var seenVersion = false;
        final defaultGraphs = <Iri>[];
        final namedGraphs = <Iri>[];
        var datasetCount = 0;

        for (final (key, val) in urlParams) {
          switch (key) {
            case 'query':
              if (sparqlQuery != null) {
                return _errorResponse(
                  statusCode: 400,
                  method: method,
                  stage: activeStage,
                  elapsed: stopwatch.elapsed,
                  message: 'Multiple "query" parameters are not permitted.',
                );
              }
              sparqlQuery = val;
            case 'version':
              if (seenVersion || tryParseRdfVersionLabel(val) == null) {
                return _errorResponse(
                  statusCode: 400,
                  method: method,
                  stage: activeStage,
                  elapsed: stopwatch.elapsed,
                  message: 'Duplicate or unsupported SPARQL/RDF "version" parameter.',
                );
              }
              seenVersion = true;
            case 'default-graph-uri':
              datasetCount++;
              if (datasetCount > maxDatasetIris) {
                return _errorResponse(
                  statusCode: 413,
                  method: method,
                  stage: activeStage,
                  elapsed: stopwatch.elapsed,
                  message:
                      'Dataset graph IRI count exceeds maxDatasetIris ($maxDatasetIris).',
                );
              }
              final iri = Iri.tryParse(val);
              if (iri == null) {
                return _errorResponse(
                  statusCode: 400,
                  method: method,
                  stage: activeStage,
                  elapsed: stopwatch.elapsed,
                  message: 'Invalid or schemeless default-graph-uri IRI.',
                );
              }
              defaultGraphs.add(iri);
            case 'named-graph-uri':
              datasetCount++;
              if (datasetCount > maxDatasetIris) {
                return _errorResponse(
                  statusCode: 413,
                  method: method,
                  stage: activeStage,
                  elapsed: stopwatch.elapsed,
                  message:
                      'Dataset graph IRI count exceeds maxDatasetIris ($maxDatasetIris).',
                );
              }
              final iri = Iri.tryParse(val);
              if (iri == null) {
                return _errorResponse(
                  statusCode: 400,
                  method: method,
                  stage: activeStage,
                  elapsed: stopwatch.elapsed,
                  message: 'Invalid or schemeless named-graph-uri IRI.',
                );
              }
              namedGraphs.add(iri);
            default:
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message: 'Update and using-graph parameters are forbidden on GET and HEAD.',
              );
          }
        }

        if (sparqlQuery == null) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'GET and HEAD requests require a "query" parameter.',
          );
        }

        final preAcceptError = _preScreenQueryAccept(
          method: method,
          acceptHeader: acceptHeader,
          stage: activeStage,
          stopwatch: stopwatch,
        );
        if (preAcceptError != null) {
          return preAcceptError;
        }

        activeStage = SparqlDiagnosticStage.inboundStream;
        bodyConsumed = true;
        try {
          await readServerRequestStreamBounded(
            body,
            maxBytes: 0,
            requestTimeout: requestTimeout,
            stopwatch: stopwatch,
          );
        } on ServerStreamTimeoutException {
          return _errorResponse(
            statusCode: 503,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'Timed out reading inbound request body stream.',
          );
        } on ByteBudgetExceededException {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'GET and HEAD requests must have an empty body.',
          );
        } on Object catch (e) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: scrubDiagnosticErrorMessage(e),
          );
        }

        final dataset = (defaultGraphs.isEmpty && namedGraphs.isEmpty)
            ? null
            : SparqlQueryDataset(
                defaultGraphIris: defaultGraphs,
                namedGraphIris: namedGraphs,
              );
        activeStage = SparqlDiagnosticStage.query;
        return await _executeAndFormatQuery(
          method: method,
          sparql: sparqlQuery,
          dataset: dataset,
          acceptHeader: acceptHeader,
          stopwatch: stopwatch,
        );
      }

      // 5. POST / QUERY Content-Encoding, Content-Type, Content-Length, and
      // single-pass pre-body URL dataset & Accept screening.
      if (hasNonIdentityContentEncoding(contentEncodingHeader)) {
        return _errorResponse(
          statusCode: 415,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message:
              'Unsupported Content-Encoding header on $method request (only identity is supported).',
        );
      }

      final ctResolution = resolveProtocolRequestContentType(contentTypeHeader);
      switch (ctResolution) {
        case ProtocolContentTypeMissing():
          return _errorResponse(
            statusCode: 415,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: '$method request is missing required Content-Type header.',
          );
        case ProtocolContentTypeMalformed(:final detail):
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: detail,
          );
        case ProtocolContentTypeUnsupported(:final detail):
          return _errorResponse(
            statusCode: 415,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: detail,
          );
        case ProtocolContentTypeDirectQuery():
          if (queryExecutor == null) {
            return _errorResponse(
              statusCode: 415,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'application/sparql-query is not supported on an update-only endpoint.',
            );
          }
        case ProtocolContentTypeDirectUpdate():
          if (method == 'QUERY') {
            return _errorResponse(
              statusCode: 415,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message:
                  'application/sparql-update is not supported on HTTP QUERY.',
            );
          }
          if (updateExecutor == null) {
            return _errorResponse(
              statusCode: 415,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'application/sparql-update is not supported on a query-only endpoint.',
            );
          }
        case ProtocolContentTypeFormUrlEncoded():
          break;
      }

      int? expectedLength;
      switch (inspectContentLength(contentLengthHeader, maxPayloadBytes)) {
        case ContentLengthAbsent():
          expectedLength = null;
        case ContentLengthOk(:final length):
          expectedLength = length;
        case ContentLengthMalformed():
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'Malformed Content-Length header.',
          );
        case ContentLengthExceedsLimit():
          return _errorResponse(
            statusCode: 413,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message:
                'Content-Length exceeds maxPayloadBytes ($maxPayloadBytes).',
          );
      }

      // Pre-body single-pass URL dataset IRI parsing and Accept screening so
      // invalid URLs or unacceptable media ranges fail BEFORE reading 16 MiB.
      final defaultGraphs = <Iri>[];
      final namedGraphs = <Iri>[];
      final usingGraphs = <Iri>[];
      final usingNamedGraphs = <Iri>[];
      var datasetCount = 0;

      SparqlHttpResponse? collectDatasetParam(
        String key,
        String val, {
        String invalidMessage = 'Invalid or schemeless dataset graph IRI.',
      }) {
        datasetCount++;
        if (datasetCount > maxDatasetIris) {
          return _errorResponse(
            statusCode: 413,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message:
                'Dataset graph IRI count exceeds maxDatasetIris ($maxDatasetIris).',
          );
        }
        final iri = Iri.tryParse(val);
        if (iri == null) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: invalidMessage,
          );
        }
        switch (key) {
          case 'default-graph-uri':
            defaultGraphs.add(iri);
          case 'named-graph-uri':
            namedGraphs.add(iri);
          case 'using-graph-uri':
            usingGraphs.add(iri);
          case 'using-named-graph-uri':
            usingNamedGraphs.add(iri);
        }
        return null;
      }

      final isReadOnlyForm = method == 'QUERY' || updateExecutor == null;
      switch (ctResolution) {
        case ProtocolContentTypeDirectQuery():
          for (final (key, val) in urlParams) {
            if (key != 'default-graph-uri' && key != 'named-graph-uri') {
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message:
                    'Direct query $method URL allows only default-graph-uri and named-graph-uri.',
              );
            }
            final dsErr = collectDatasetParam(
              key,
              val,
              invalidMessage: 'Invalid or schemeless query dataset graph IRI.',
            );
            if (dsErr != null) {
              return dsErr;
            }
          }
          final preAcceptError = _preScreenQueryAccept(
            method: method,
            acceptHeader: acceptHeader,
            stage: activeStage,
            stopwatch: stopwatch,
          );
          if (preAcceptError != null) {
            return preAcceptError;
          }

        case ProtocolContentTypeDirectUpdate():
          for (final (key, val) in urlParams) {
            if (key != 'using-graph-uri' && key != 'using-named-graph-uri') {
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message:
                    'Direct update $method URL allows only using-graph-uri and using-named-graph-uri.',
              );
            }
            final dsErr = collectDatasetParam(
              key,
              val,
              invalidMessage: 'Invalid or schemeless update dataset graph IRI.',
            );
            if (dsErr != null) {
              return dsErr;
            }
          }

        case ProtocolContentTypeFormUrlEncoded():
          for (final (key, val) in urlParams) {
            if (key == 'query' || key == 'update' || key == 'version') {
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message:
                    'URL query, update, and version parameters are forbidden on form-encoded $method.',
              );
            }
            if (isReadOnlyForm &&
                (key == 'using-graph-uri' || key == 'using-named-graph-uri')) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message: 'using-graph-uri and using-named-graph-uri are forbidden on query requests.',
              );
            }
            if (queryExecutor == null &&
                (key == 'default-graph-uri' || key == 'named-graph-uri')) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message: 'default-graph-uri and named-graph-uri are forbidden on update requests.',
              );
            }
            final dsErr = collectDatasetParam(key, val);
            if (dsErr != null) {
              return dsErr;
            }
          }
          if (isReadOnlyForm) {
            final preAcceptError = _preScreenQueryAccept(
              method: method,
              acceptHeader: acceptHeader,
              stage: activeStage,
              stopwatch: stopwatch,
            );
            if (preAcceptError != null) {
              return preAcceptError;
            }
          }

        case ProtocolContentTypeMissing() ||
            ProtocolContentTypeMalformed() ||
            ProtocolContentTypeUnsupported():
          break;
      }

      activeStage = SparqlDiagnosticStage.inboundStream;
      bodyConsumed = true;
      final Uint8List bodyBytes;
      try {
        bodyBytes = await readServerRequestStreamBounded(
          body,
          maxBytes: expectedLength ?? maxPayloadBytes,
          requestTimeout: requestTimeout,
          stopwatch: stopwatch,
        );
      } on ServerStreamTimeoutException {
        return _errorResponse(
          statusCode: 503,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: 'Timed out reading inbound $method request body.',
        );
      } on ByteBudgetExceededException {
        if (expectedLength == null) {
          return _errorResponse(
            statusCode: 413,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message:
                '$method request payload exceeds maxPayloadBytes ($maxPayloadBytes).',
          );
        }
        return _errorResponse(
          statusCode: 400,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: '$method request body exceeded declared Content-Length.',
        );
      } on Object catch (e) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: scrubDiagnosticErrorMessage(e),
        );
      }

      if (expectedLength != null && bodyBytes.length != expectedLength) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message:
              '$method request body closed before declared Content-Length.',
        );
      }

      activeStage = SparqlDiagnosticStage.wireValidation;
      final String bodyText;
      try {
        bodyText = const Utf8Decoder(allowMalformed: false).convert(bodyBytes);
      } on FormatException {
        return _errorResponse(
          statusCode: 400,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: '$method request body is not valid UTF-8.',
        );
      }
      if (findUnpairedSurrogateOffset(bodyText) >= 0) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message:
              '$method request body contains an unpaired UTF-16 surrogate.',
        );
      }

      // 6. Direct POST/QUERY vs. Form POST/QUERY dispatch reusing parsed URL
      // dataset IRI lists.
      switch (ctResolution) {
        case ProtocolContentTypeDirectQuery():
          final dataset = (defaultGraphs.isEmpty && namedGraphs.isEmpty)
              ? null
              : SparqlQueryDataset(
                  defaultGraphIris: defaultGraphs,
                  namedGraphIris: namedGraphs,
                );
          activeStage = SparqlDiagnosticStage.query;
          return await _executeAndFormatQuery(
            method: method,
            sparql: bodyText,
            dataset: dataset,
            acceptHeader: acceptHeader,
            stopwatch: stopwatch,
          );

        case ProtocolContentTypeDirectUpdate():
          final dataset = (usingGraphs.isEmpty && usingNamedGraphs.isEmpty)
              ? null
              : SparqlUpdateDataset(
                  usingGraphIris: usingGraphs,
                  usingNamedGraphIris: usingNamedGraphs,
                );
          activeStage = SparqlDiagnosticStage.update;
          return await _executeUpdate(
            method: method,
            sparql: bodyText,
            dataset: dataset,
            stopwatch: stopwatch,
          );

        case ProtocolContentTypeFormUrlEncoded():
          final formParams = tryDecodeStrictSparqlParams(
            bodyText,
            plusAsSpace: true,
          );
          if (formParams == null) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'Malformed or unsupported parameter in application/x-www-form-urlencoded body.',
            );
          }

          String? formQuery;
          String? formUpdate;
          var seenVersion = false;

          for (final (key, val) in formParams) {
            switch (key) {
              case 'query':
                if (formQuery != null) {
                  return _errorResponse(
                    statusCode: 400,
                    method: method,
                    stage: activeStage,
                    elapsed: stopwatch.elapsed,
                    message: 'Multiple "query" parameters in form $method.',
                  );
                }
                formQuery = val;
              case 'update':
                if (method == 'QUERY') {
                  return _errorResponse(
                    statusCode: 400,
                    method: method,
                    stage: activeStage,
                    elapsed: stopwatch.elapsed,
                    message:
                        'SPARQL Update parameters are forbidden on HTTP QUERY.',
                  );
                }
                if (formUpdate != null) {
                  return _errorResponse(
                    statusCode: 400,
                    method: method,
                    stage: activeStage,
                    elapsed: stopwatch.elapsed,
                    message: 'Multiple "update" parameters in form $method.',
                  );
                }
                formUpdate = val;
              case 'version':
                if (seenVersion || tryParseRdfVersionLabel(val) == null) {
                  return _errorResponse(
                    statusCode: 400,
                    method: method,
                    stage: activeStage,
                    elapsed: stopwatch.elapsed,
                    message:
                        'Duplicate or unsupported SPARQL/RDF "version" parameter in form $method.',
                  );
                }
                seenVersion = true;
              default:
                if (method == 'QUERY' &&
                    (key == 'using-graph-uri' ||
                        key == 'using-named-graph-uri')) {
                  return _errorResponse(
                    statusCode: 400,
                    method: method,
                    stage: activeStage,
                    elapsed: stopwatch.elapsed,
                    message: 'using-graph-uri and using-named-graph-uri are forbidden on HTTP QUERY.',
                  );
                }
                final dsErr = collectDatasetParam(key, val);
                if (dsErr != null) {
                  return dsErr;
                }
            }
          }

          if (method == 'QUERY') {
            if (formQuery == null) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message:
                    'Form-encoded QUERY request requires a "query" parameter.',
              );
            }
          } else if ((formQuery != null) == (formUpdate != null)) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'Form-encoded POST must specify exactly one of "query" or "update".',
            );
          }

          if (formQuery != null) {
            if (usingGraphs.isNotEmpty || usingNamedGraphs.isNotEmpty) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message: 'using-graph-uri and using-named-graph-uri are forbidden on query requests.',
              );
            }
            if (queryExecutor == null) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message:
                    'SPARQL Query is not supported on an update-only endpoint.',
              );
            }
            if (!isReadOnlyForm) {
              final preAcceptError = _preScreenQueryAccept(
                method: method,
                acceptHeader: acceptHeader,
                stage: activeStage,
                stopwatch: stopwatch,
              );
              if (preAcceptError != null) {
                return preAcceptError;
              }
            }
            final dataset = (defaultGraphs.isEmpty && namedGraphs.isEmpty)
                ? null
                : SparqlQueryDataset(
                    defaultGraphIris: defaultGraphs,
                    namedGraphIris: namedGraphs,
                  );
            activeStage = SparqlDiagnosticStage.query;
            return await _executeAndFormatQuery(
              method: method,
              sparql: formQuery,
              dataset: dataset,
              acceptHeader: acceptHeader,
              stopwatch: stopwatch,
            );
          }

          if (defaultGraphs.isNotEmpty || namedGraphs.isNotEmpty) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'default-graph-uri and named-graph-uri are forbidden on update requests.',
            );
          }
          if (updateExecutor == null) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message:
                  'SPARQL Update is not supported on a query-only endpoint.',
            );
          }
          final dataset = (usingGraphs.isEmpty && usingNamedGraphs.isEmpty)
              ? null
              : SparqlUpdateDataset(
                  usingGraphIris: usingGraphs,
                  usingNamedGraphIris: usingNamedGraphs,
                );
          activeStage = SparqlDiagnosticStage.update;
          return await _executeUpdate(
            method: method,
            sparql: formUpdate!,
            dataset: dataset,
            stopwatch: stopwatch,
          );

        case ProtocolContentTypeMissing() ||
            ProtocolContentTypeMalformed() ||
            ProtocolContentTypeUnsupported():
          // Unreachable: already returned in Step 5.
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'Invalid Content-Type state.',
          );
      }
    } on SparqlEngineException catch (e) {
      return _mapEngineException(method, activeStage, stopwatch.elapsed, e);
    } on SparqlProtocolException catch (e) {
      return _mapProtocolException(method, activeStage, stopwatch.elapsed, e);
    } on Object catch (e) {
      return _errorResponse(
        statusCode: 500,
        method: method,
        stage: activeStage,
        elapsed: stopwatch.elapsed,
        message: scrubDiagnosticErrorMessage(e),
        cause: e,
      );
    } finally {
      if (!bodyConsumed) {
        discardStream(body);
      }
    }
  }

  /// Screens [acceptHeader] prior to query evaluation so malformed `Accept`
  /// headers (`400`) and media ranges incompatible with both `.srj` and every
  /// configured [graphCodecs] at `rdf11` (`406`) fail fast.
  SparqlHttpResponse? _preScreenQueryAccept({
    required String method,
    required String? acceptHeader,
    required SparqlDiagnosticStage stage,
    required Stopwatch stopwatch,
  }) {
    final srjRes = negotiateResultsJsonAccept(
      acceptHeader,
      RdfVersionProfile.rdf11,
    );
    if (srjRes is ResultsJsonAcceptMalformed) {
      return _errorResponse(
        statusCode: 400,
        method: method,
        stage: stage,
        elapsed: stopwatch.elapsed,
        message: srjRes.detail,
      );
    }
    final graphRes = negotiateOutboundCodec(
      acceptHeader,
      graphCodecs,
      RdfVersionProfile.rdf11,
    );
    if (graphRes is AcceptMalformed) {
      return _errorResponse(
        statusCode: 400,
        method: method,
        stage: stage,
        elapsed: stopwatch.elapsed,
        message: graphRes.detail,
      );
    }
    if (srjRes is ResultsJsonAcceptNotAcceptable &&
        graphRes is AcceptNotAcceptable) {
      return _errorResponse(
        statusCode: 406,
        method: method,
        stage: stage,
        elapsed: stopwatch.elapsed,
        message: 'Accept header does not match any supported SPARQL result or RDF graph media type.',
        headers: const <String, String>{'vary': 'Accept'},
      );
    }
    return null;
  }

  /// Executes Phase 2 query evaluation and post-execution `Accept` / profile
  /// negotiation without racing an outer handler timer.
  Future<SparqlHttpResponse> _executeAndFormatQuery({
    required String method,
    required String sparql,
    required SparqlQueryDataset? dataset,
    required String? acceptHeader,
    required Stopwatch stopwatch,
  }) async {
    Duration? remainingTimeout;
    if (requestTimeout != null) {
      final remaining = requestTimeout! - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        return _errorResponse(
          statusCode: 503,
          method: method,
          stage: SparqlDiagnosticStage.query,
          elapsed: stopwatch.elapsed,
          message: 'Request deadline expired prior to query execution.',
        );
      }
      remainingTimeout = remaining;
    }

    final SparqlQueryResult result;
    try {
      result = await queryExecutor!.query(
        sparql,
        dataset: dataset,
        timeout: remainingTimeout,
      );
    } on StateError catch (e) {
      return _errorResponse(
        statusCode: 503,
        method: method,
        stage: SparqlDiagnosticStage.query,
        elapsed: stopwatch.elapsed,
        message: scrubDiagnosticErrorMessage(e),
        cause: e,
      );
    }

    switch (result) {
      case final SparqlResultsDocument doc:
        final srjNegotiated = negotiateResultsJsonAccept(
          acceptHeader,
          doc.minimumProfile,
        );
        switch (srjNegotiated) {
          case ResultsJsonAcceptMalformed(:final detail):
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: SparqlDiagnosticStage.query,
              elapsed: stopwatch.elapsed,
              message: detail,
            );
          case ResultsJsonAcceptNotAcceptable(:final detail):
            return _errorResponse(
              statusCode: 406,
              method: method,
              stage: SparqlDiagnosticStage.query,
              elapsed: stopwatch.elapsed,
              message: detail,
              headers: const <String, String>{'vary': 'Accept'},
            );
          case ResultsJsonAcceptMatched(:final contentTypeHeader):
            final outHeaders = <String, String>{
              'content-type': contentTypeHeader,
              'vary': 'Accept',
            };
            if (method == 'HEAD') {
              return SparqlHttpResponse(statusCode: 200, headers: outHeaders);
            }
            final Uint8List encodedBytes;
            try {
              encodedBytes = Uint8List.fromList(
                utf8.encode(resultsCodec.encode(doc)),
              );
            } on FormatException catch (e) {
              return _errorResponse(
                statusCode: 500,
                method: method,
                stage: SparqlDiagnosticStage.query,
                elapsed: stopwatch.elapsed,
                message: scrubDiagnosticErrorMessage(e),
                cause: e,
              );
            }
            return SparqlHttpResponse(
              statusCode: 200,
              headers: outHeaders,
              body: Stream<List<int>>.value(encodedBytes),
            );
        }

      case SparqlGraphResult(:final graph):
        final graphNegotiated = negotiateOutboundCodec(
          acceptHeader,
          graphCodecs,
          graph.minimumProfile,
        );
        switch (graphNegotiated) {
          case AcceptMalformed(:final detail):
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: SparqlDiagnosticStage.query,
              elapsed: stopwatch.elapsed,
              message: detail,
            );
          case AcceptNotAcceptable(:final detail):
            return _errorResponse(
              statusCode: 406,
              method: method,
              stage: SparqlDiagnosticStage.query,
              elapsed: stopwatch.elapsed,
              message: detail,
              headers: const <String, String>{'vary': 'Accept'},
            );
          case AcceptMatched(:final codec, :final contentTypeHeader):
            final outHeaders = <String, String>{
              'content-type': contentTypeHeader,
              'vary': 'Accept',
            };
            if (method == 'HEAD') {
              return SparqlHttpResponse(statusCode: 200, headers: outHeaders);
            }
            return SparqlHttpResponse(
              statusCode: 200,
              headers: outHeaders,
              body: codec.encodeUtf8Stream(graph),
            );
        }
    }
  }

  /// Executes Phase 2 update evaluation without racing an outer handler timer.
  Future<SparqlHttpResponse> _executeUpdate({
    required String method,
    required String sparql,
    required SparqlUpdateDataset? dataset,
    required Stopwatch stopwatch,
  }) async {
    Duration? remainingTimeout;
    if (requestTimeout != null) {
      final remaining = requestTimeout! - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        return _errorResponse(
          statusCode: 503,
          method: method,
          stage: SparqlDiagnosticStage.update,
          elapsed: stopwatch.elapsed,
          message: 'Request deadline expired prior to update execution.',
        );
      }
      remainingTimeout = remaining;
    }

    try {
      await updateExecutor!.update(
        sparql,
        dataset: dataset,
        timeout: remainingTimeout,
      );
    } on StateError catch (e) {
      return _errorResponse(
        statusCode: 503,
        method: method,
        stage: SparqlDiagnosticStage.update,
        elapsed: stopwatch.elapsed,
        message: scrubDiagnosticErrorMessage(e),
        cause: e,
      );
    }

    return SparqlHttpResponse(statusCode: 204);
  }

  SparqlHttpResponse _mapEngineException(
    String method,
    SparqlDiagnosticStage stage,
    Duration elapsed,
    SparqlEngineException error,
  ) => _errorResponse(
    statusCode: sparqlEngineExceptionStatusCode(error),
    method: method,
    stage: stage,
    elapsed: elapsed,
    message: error.message,
    cause: error,
  );

  SparqlHttpResponse _mapProtocolException(
    String method,
    SparqlDiagnosticStage stage,
    Duration elapsed,
    SparqlProtocolException error,
  ) {
    switch (error) {
      case SparqlTimeoutException():
        return _errorResponse(
          statusCode: 504,
          method: method,
          stage: stage,
          elapsed: elapsed,
          message: error.message,
          cause: error,
        );
      case SparqlStatusException(:final statusCode, :final retryAfter):
        if (statusCode == 400) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: stage,
            elapsed: elapsed,
            message: error.message,
            cause: error,
          );
        }
        if (statusCode == 429 || statusCode == 503) {
          final validRetry = sanitizeOutboundRetryAfter(retryAfter);
          return _errorResponse(
            statusCode: 503,
            method: method,
            stage: stage,
            elapsed: elapsed,
            message: error.message,
            cause: error,
            headers: validRetry == null
                ? const <String, String>{}
                : <String, String>{'retry-after': validRetry},
          );
        }
        if (statusCode == 504) {
          return _errorResponse(
            statusCode: 504,
            method: method,
            stage: stage,
            elapsed: elapsed,
            message: error.message,
            cause: error,
          );
        }
        return _errorResponse(
          statusCode: 502,
          method: method,
          stage: stage,
          elapsed: elapsed,
          message: error.message,
          cause: error,
        );
      case SparqlTransportException() ||
          SparqlFormatException() ||
          SparqlQuotaException() ||
          SparqlUnexpectedResultException():
        return _errorResponse(
          statusCode: 502,
          method: method,
          stage: stage,
          elapsed: elapsed,
          message: error.message,
          cause: error,
        );
    }
  }

  SparqlHttpResponse _errorResponse({
    required int statusCode,
    required String method,
    required SparqlDiagnosticStage stage,
    required Duration elapsed,
    required String message,
    Object? cause,
    Map<String, String> headers = const <String, String>{},
  }) {
    if (onDiagnostic != null) {
      emitServerDiagnostic(
        onDiagnostic,
        SparqlServerDiagnostic(
          statusCode: statusCode,
          method: method,
          redactedTarget: _endpoint.redactedTarget,
          stage: stage,
          elapsed: elapsed,
          message: message,
          cause: cause,
        ),
      );
    }
    return SparqlHttpResponse(statusCode: statusCode, headers: headers);
  }
}
