import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show
        RdfVersionProfile,
        findUnpairedSurrogateOffset,
        formatDiagnosticExcerpt;

import '../../byte_budget_transformer.dart';
import '../../http/http_transport_utils.dart'
    show
        discardStream,
        formatRedactedEndpointTarget,
        readBoundedStream,
        sanitizeOutboundRetryAfter,
        scrubDiagnosticErrorMessage,
        validateHttpEndpointBase;
import '../../http/sparql_http_response.dart';
import '../../media/content_negotiation.dart';
import '../../media/rdf_graph_media_codec.dart';
import '../../results_json/sparql_json_results_codec.dart'
    show SparqlJsonResultsCodec, sparqlJsonResults;
import '../sparql_dataset.dart';
import '../sparql_engine_exception.dart';
import '../sparql_exception.dart';
import '../sparql_executor.dart';
import '../sparql_protocol_coding.dart' show tryDecodeStrictSparqlParams;
import '../sparql_result.dart';

/// Structured, credential- and query-scrubbed telemetry event emitted via
/// [SparqlHttpHandler.onDiagnostic] whenever a matched request produces an HTTP
/// `4xx` or `5xx` response.
///
/// Never emitted on `404 Not Found` path misses so multi-handler fallthrough
/// routing stays silent.
final class SparqlServerDiagnostic {
  /// HTTP `4xx` or `5xx` status code returned to the caller.
  final int statusCode;

  /// Sanitized HTTP method token (`<= 120` UTF-16 code units).
  final String method;

  /// Query- and fragment-stripped, credential-redacted endpoint label
  /// (`scheme://[***@]host[:port]/path`).
  final String redactedTarget;

  /// Bounded (`<= 512` UTF-16 code units), credential-redacted, URL-query-scrubbed
  /// diagnostic message containing no raw SPARQL query or update text.
  final String message;

  /// Optional underlying [SparqlEngineException], [SparqlProtocolException], or
  /// runtime error that triggered the failure (`null` on pure HTTP wire
  /// validation rejections).
  final Object? cause;

  /// Creates a sanitized [SparqlServerDiagnostic].
  SparqlServerDiagnostic({
    required this.statusCode,
    required String method,
    required String redactedTarget,
    required String message,
    this.cause,
  }) : method = formatDiagnosticExcerpt(method, maxCodeUnits: 120),
       redactedTarget = formatDiagnosticExcerpt(
         stripUrlQueryAndFragment(redactedTarget),
         maxCodeUnits: 512,
       ),
       message = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(message),
         maxCodeUnits: 512,
       );

  @override
  String toString() =>
      'SparqlServerDiagnostic($statusCode $method $redactedTarget: $message)';
}

/// Framework-neutral W3C SPARQL 1.2 Protocol HTTP server handler supporting
/// `/query`, `/update`, and unified `/sparql` endpoints over `GET`, `HEAD`, and
/// `POST`.
///
/// Operates on plain HTTP request primitives (`method`, `requestUri`,
/// `headers`, `body`) so callers can wire it into `package:shelf`, `dart:io`
/// `HttpServer`, serverless Fetch workers, MCP servers, or socket-free
/// `MockClient.streaming` test harnesses across VM, `dart2js`, and `dart2wasm`.
final class SparqlHttpHandler {
  /// Default maximum inbound `POST` payload size (`16 MiB`).
  static const int defaultMaxPayloadBytes = 16 * 1024 * 1024;

  /// Default maximum total dataset graph IRIs (`default-graph-uri` +
  /// `named-graph-uri` or `using-graph-uri` + `using-named-graph-uri`) accepted
  /// per request (`1,024`).
  static const int defaultMaxDatasetIris = 1024;

  /// Canonical public HTTP/HTTPS endpoint [Iri] (without `?query` or
  /// `#fragment`) whose normalized URL path is matched by [handle].
  final Iri endpointIri;

  /// Optional read executor handling SPARQL 1.2 Query operations (`GET`, `HEAD`,
  /// `POST application/sparql-query`, and `POST application/x-www-form-urlencoded`
  /// with `query=`).
  final SparqlQueryExecutor? queryExecutor;

  /// Optional write executor handling SPARQL 1.2 Update operations
  /// (`POST application/sparql-update` and
  /// `POST application/x-www-form-urlencoded` with `update=`).
  final SparqlUpdateExecutor? updateExecutor;

  /// Unmodifiable ordered list of supported outbound [RdfGraphMediaCodec]s for
  /// `CONSTRUCT` and `DESCRIBE` responses.
  ///
  /// Passing `const []` is permitted for `SELECT`/`ASK`/Update-only servers
  /// (returning `406 Not Acceptable` on `CONSTRUCT`/`DESCRIBE` while
  /// eliminating `TurtleEncoder` and `NTriplesEncoder` from compiled bundles).
  final List<RdfGraphMediaCodec> graphCodecs;

  /// Outbound `.srj` codec used to serialize [SparqlResultsDocument] responses.
  final SparqlJsonResultsCodec resultsCodec;

  /// Maximum inbound `POST` payload bytes accepted (`413` on overflow).
  final int maxPayloadBytes;

  /// Maximum dataset graph IRIs accepted per request (`413` on overflow).
  final int maxDatasetIris;

  /// Optional end-to-end request budget (`> Duration.zero` when non-null).
  ///
  /// Enforced in two single-owner phases:
  /// 1. **Phase 1 (Inbound body stream):** Bounds handler-owned stream reads on
  ///    `GET`/`HEAD` `0`-byte probes and `POST` payloads, cancelling stalled
  ///    subscriptions and returning `503 Service Unavailable`.
  /// 2. **Phase 2 (Executor evaluation):** Delegates the remaining budget
  ///    directly to [SparqlQueryExecutor.query] or
  ///    [SparqlUpdateExecutor.update] via `timeout` rather than racing an outer
  ///    handler timer, allowing local transactional stores (`503`) and
  ///    downstream HTTP proxies (`504`) to linearize cancellation cleanly.
  final Duration? requestTimeout;

  /// Optional observer invoked once per matched `4xx` or `5xx` response.
  final void Function(SparqlServerDiagnostic)? onDiagnostic;

  final String _endpointPath;
  final String _redactedTarget;

  /// Creates a [SparqlHttpHandler] serving [queryExecutor] and/or
  /// [updateExecutor] at [endpointIri].
  ///
  /// Throws [ArgumentError] if [endpointIri] is not a valid query- and
  /// fragment-free `http`/`https` IRI or if both [queryExecutor] and
  /// [updateExecutor] are `null`. Throws [RangeError] if [maxPayloadBytes]
  /// `<= 0`, [maxDatasetIris] `<= 0`, or non-null [requestTimeout]
  /// `<= Duration.zero`.
  SparqlHttpHandler({
    required this.endpointIri,
    this.queryExecutor,
    this.updateExecutor,
    List<RdfGraphMediaCodec> graphCodecs = RdfGraphMediaCodec.defaultCodecs,
    this.resultsCodec = sparqlJsonResults,
    this.maxPayloadBytes = defaultMaxPayloadBytes,
    this.maxDatasetIris = defaultMaxDatasetIris,
    this.requestTimeout,
    this.onDiagnostic,
  }) : graphCodecs = graphCodecs.isEmpty
           ? const <RdfGraphMediaCodec>[]
           : List<RdfGraphMediaCodec>.unmodifiable(graphCodecs),
       _endpointPath = _extractNormalizedPath(endpointIri),
       _redactedTarget = _extractRedactedTarget(endpointIri) {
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
  }

  static String _extractNormalizedPath(Iri endpointIri) {
    final uri = validateHttpEndpointBase(
      endpointIri,
      argName: 'endpointIri',
      allowQuery: false,
    );
    return uri.path.isEmpty ? '/' : uri.path;
  }

  static String _extractRedactedTarget(Iri endpointIri) =>
      formatRedactedEndpointTarget(endpointIri.toUri());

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
    if (reqPath != _endpointPath) {
      return SparqlHttpResponse(statusCode: 404);
    }

    final stopwatch = requestTimeout == null ? null : (Stopwatch()..start());
    var bodyConsumed = false;
    try {
      // 2. HTTP method check BEFORE inspecting #fragment, query, or headers.
      if (queryExecutor == null) {
        if (method != 'POST') {
          return _errorResponse(
            statusCode: 405,
            method: method,
            message: 'HTTP method is not allowed on update-only endpoint.',
            headers: const <String, String>{'allow': 'POST'},
          );
        }
      } else if (method != 'GET' && method != 'HEAD' && method != 'POST') {
        return _errorResponse(
          statusCode: 405,
          method: method,
          message: 'HTTP method is not allowed on SPARQL Protocol endpoint.',
          headers: const <String, String>{'allow': 'GET, HEAD, POST'},
        );
      }

      // 3. Raw URI #fragment / trailing '?' scan, strict URL query decode, and
      // single-pass case-insensitive header fold.
      final rawUri = requestUri.toString();
      if (rawUri.contains('#')) {
        return _errorResponse(
          statusCode: 400,
          method: method,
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
            message:
                'Malformed or unsupported SPARQL Protocol URL query parameter.',
          );
        }
        urlParams = decodedUrlParams;
      }

      var seenContentLength = false;
      String? contentLengthHeader;
      var seenContentType = false;
      String? contentTypeHeader;
      String? acceptHeader;
      for (final entry in headers.entries) {
        final keyLower = entry.key.toLowerCase();
        if (keyLower == 'content-length') {
          if (seenContentLength) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              message: 'Duplicate Content-Length header.',
            );
          }
          seenContentLength = true;
          contentLengthHeader = entry.value;
        } else if (keyLower == 'content-type') {
          if (seenContentType) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              message: 'Duplicate Content-Type header.',
            );
          }
          seenContentType = true;
          contentTypeHeader = entry.value;
        } else if (keyLower == 'accept') {
          final currentAccept = acceptHeader;
          acceptHeader = currentAccept == null
              ? entry.value
              : '$currentAccept, ${entry.value}';
        }
      }

      // 4. GET / HEAD: synchronous validation + pre-Accept BEFORE 0-byte probe.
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
              message: 'GET and HEAD requests must not declare a non-zero or malformed Content-Length.',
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
                  message: 'Multiple "query" parameters are not permitted.',
                );
              }
              sparqlQuery = val;
            case 'version':
              if (seenVersion || tryParseRdfVersionLabel(val) == null) {
                return _errorResponse(
                  statusCode: 400,
                  method: method,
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
                  message:
                      'Dataset graph IRI count exceeds maxDatasetIris ($maxDatasetIris).',
                );
              }
              final iri = Iri.tryParse(val);
              if (iri == null) {
                return _errorResponse(
                  statusCode: 400,
                  method: method,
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
                  message:
                      'Dataset graph IRI count exceeds maxDatasetIris ($maxDatasetIris).',
                );
              }
              final iri = Iri.tryParse(val);
              if (iri == null) {
                return _errorResponse(
                  statusCode: 400,
                  method: method,
                  message: 'Invalid or schemeless named-graph-uri IRI.',
                );
              }
              namedGraphs.add(iri);
            default:
              return _errorResponse(
                statusCode: 400,
                method: method,
                message: 'Update and using-graph parameters are forbidden on GET and HEAD.',
              );
          }
        }

        if (sparqlQuery == null) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            message: 'GET and HEAD requests require a "query" parameter.',
          );
        }

        final preAcceptError = _preScreenQueryAccept(
          method: method,
          acceptHeader: acceptHeader,
        );
        if (preAcceptError != null) {
          return preAcceptError;
        }

        bodyConsumed = true;
        try {
          await _readRequestStreamBounded(
            body,
            maxBytes: 0,
            stopwatch: stopwatch,
          );
        } on _Phase1StreamTimeoutException {
          return _errorResponse(
            statusCode: 503,
            method: method,
            message: 'Timed out reading inbound request body stream.',
          );
        } on ByteBudgetExceededException {
          return _errorResponse(
            statusCode: 400,
            method: method,
            message: 'GET and HEAD requests must have an empty body.',
          );
        } on Object catch (e) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            message: scrubDiagnosticErrorMessage(e),
            cause: e,
          );
        }

        final dataset = (defaultGraphs.isEmpty && namedGraphs.isEmpty)
            ? null
            : SparqlQueryDataset(
                defaultGraphIris: defaultGraphs,
                namedGraphIris: namedGraphs,
              );
        return await _executeAndFormatQuery(
          method: method,
          sparql: sparqlQuery,
          dataset: dataset,
          acceptHeader: acceptHeader,
          stopwatch: stopwatch,
        );
      }

      // 5. POST Content-Type, Content-Length, and Phase-1 bounded body read.
      final ctResolution = resolveProtocolRequestContentType(contentTypeHeader);
      switch (ctResolution) {
        case ProtocolContentTypeMissing():
          return _errorResponse(
            statusCode: 415,
            method: method,
            message: 'POST request is missing required Content-Type header.',
          );
        case ProtocolContentTypeMalformed(:final detail):
          return _errorResponse(
            statusCode: 400,
            method: method,
            message: detail,
          );
        case ProtocolContentTypeUnsupported(:final detail):
          return _errorResponse(
            statusCode: 415,
            method: method,
            message: detail,
          );
        case ProtocolContentTypeDirectQuery():
          if (queryExecutor == null) {
            return _errorResponse(
              statusCode: 415,
              method: method,
              message: 'application/sparql-query is not supported on an update-only endpoint.',
            );
          }
        case ProtocolContentTypeDirectUpdate():
          if (updateExecutor == null) {
            return _errorResponse(
              statusCode: 415,
              method: method,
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
            message: 'Malformed Content-Length header.',
          );
        case ContentLengthExceedsLimit():
          return _errorResponse(
            statusCode: 413,
            method: method,
            message:
                'Content-Length exceeds maxPayloadBytes ($maxPayloadBytes).',
          );
      }

      bodyConsumed = true;
      final Uint8List bodyBytes;
      try {
        bodyBytes = await _readRequestStreamBounded(
          body,
          maxBytes: expectedLength ?? maxPayloadBytes,
          stopwatch: stopwatch,
        );
      } on _Phase1StreamTimeoutException {
        return _errorResponse(
          statusCode: 503,
          method: method,
          message: 'Timed out reading inbound POST request body.',
        );
      } on ByteBudgetExceededException {
        if (expectedLength == null) {
          return _errorResponse(
            statusCode: 413,
            method: method,
            message:
                'POST request payload exceeds maxPayloadBytes ($maxPayloadBytes).',
          );
        }
        return _errorResponse(
          statusCode: 400,
          method: method,
          message: 'POST request body exceeded declared Content-Length.',
        );
      } on Object catch (e) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          message: scrubDiagnosticErrorMessage(e),
          cause: e,
        );
      }

      if (expectedLength != null && bodyBytes.length != expectedLength) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          message: 'POST request body closed before declared Content-Length.',
        );
      }

      final String bodyText;
      try {
        bodyText = const Utf8Decoder(allowMalformed: false).convert(bodyBytes);
      } on FormatException {
        return _errorResponse(
          statusCode: 400,
          method: method,
          message: 'POST request body is not valid UTF-8.',
        );
      }
      if (findUnpairedSurrogateOffset(bodyText) >= 0) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          message: 'POST request body contains an unpaired UTF-16 surrogate.',
        );
      }

      // 6. Direct POST vs. Form POST parameter bindings and dataset merging.
      switch (ctResolution) {
        case ProtocolContentTypeDirectQuery():
          final defaultGraphs = <Iri>[];
          final namedGraphs = <Iri>[];
          var datasetCount = 0;
          for (final (key, val) in urlParams) {
            if (key != 'default-graph-uri' && key != 'named-graph-uri') {
              return _errorResponse(
                statusCode: 400,
                method: method,
                message: 'Direct query POST URL allows only default-graph-uri and named-graph-uri.',
              );
            }
            datasetCount++;
            if (datasetCount > maxDatasetIris) {
              return _errorResponse(
                statusCode: 413,
                method: method,
                message:
                    'Dataset graph IRI count exceeds maxDatasetIris ($maxDatasetIris).',
              );
            }
            final iri = Iri.tryParse(val);
            if (iri == null) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                message: 'Invalid or schemeless query dataset graph IRI.',
              );
            }
            if (key == 'default-graph-uri') {
              defaultGraphs.add(iri);
            } else {
              namedGraphs.add(iri);
            }
          }

          final preAcceptError = _preScreenQueryAccept(
            method: method,
            acceptHeader: acceptHeader,
          );
          if (preAcceptError != null) {
            return preAcceptError;
          }

          final dataset = (defaultGraphs.isEmpty && namedGraphs.isEmpty)
              ? null
              : SparqlQueryDataset(
                  defaultGraphIris: defaultGraphs,
                  namedGraphIris: namedGraphs,
                );
          return await _executeAndFormatQuery(
            method: method,
            sparql: bodyText,
            dataset: dataset,
            acceptHeader: acceptHeader,
            stopwatch: stopwatch,
          );

        case ProtocolContentTypeDirectUpdate():
          final usingGraphs = <Iri>[];
          final usingNamedGraphs = <Iri>[];
          var datasetCount = 0;
          for (final (key, val) in urlParams) {
            if (key != 'using-graph-uri' && key != 'using-named-graph-uri') {
              return _errorResponse(
                statusCode: 400,
                method: method,
                message: 'Direct update POST URL allows only using-graph-uri and using-named-graph-uri.',
              );
            }
            datasetCount++;
            if (datasetCount > maxDatasetIris) {
              return _errorResponse(
                statusCode: 413,
                method: method,
                message:
                    'Dataset graph IRI count exceeds maxDatasetIris ($maxDatasetIris).',
              );
            }
            final iri = Iri.tryParse(val);
            if (iri == null) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                message: 'Invalid or schemeless update dataset graph IRI.',
              );
            }
            if (key == 'using-graph-uri') {
              usingGraphs.add(iri);
            } else {
              usingNamedGraphs.add(iri);
            }
          }

          final dataset = (usingGraphs.isEmpty && usingNamedGraphs.isEmpty)
              ? null
              : SparqlUpdateDataset(
                  usingGraphIris: usingGraphs,
                  usingNamedGraphIris: usingNamedGraphs,
                );
          return await _executeUpdate(
            method: method,
            sparql: bodyText,
            dataset: dataset,
            stopwatch: stopwatch,
          );

        case ProtocolContentTypeFormUrlEncoded():
          for (final (key, _) in urlParams) {
            if (key == 'query' || key == 'update' || key == 'version') {
              return _errorResponse(
                statusCode: 400,
                method: method,
                message: 'URL query, update, and version parameters are forbidden on form-encoded POST.',
              );
            }
          }

          final formParams = tryDecodeStrictSparqlParams(
            bodyText,
            plusAsSpace: true,
          );
          if (formParams == null) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              message: 'Malformed or unsupported parameter in application/x-www-form-urlencoded body.',
            );
          }

          String? formQuery;
          String? formUpdate;
          var seenVersion = false;
          final defaultGraphs = <Iri>[];
          final namedGraphs = <Iri>[];
          final usingGraphs = <Iri>[];
          final usingNamedGraphs = <Iri>[];
          var datasetCount = 0;

          SparqlHttpResponse? collectDatasetParam(String key, String val) {
            datasetCount++;
            if (datasetCount > maxDatasetIris) {
              return _errorResponse(
                statusCode: 413,
                method: method,
                message:
                    'Dataset graph IRI count exceeds maxDatasetIris ($maxDatasetIris).',
              );
            }
            final iri = Iri.tryParse(val);
            if (iri == null) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                message: 'Invalid or schemeless dataset graph IRI.',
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

          // Merge URL dataset parameters first, followed by form parameters.
          for (final (key, val) in urlParams) {
            final dsErr = collectDatasetParam(key, val);
            if (dsErr != null) {
              return dsErr;
            }
          }

          for (final (key, val) in formParams) {
            switch (key) {
              case 'query':
                if (formQuery != null) {
                  return _errorResponse(
                    statusCode: 400,
                    method: method,
                    message: 'Multiple "query" parameters in form POST.',
                  );
                }
                formQuery = val;
              case 'update':
                if (formUpdate != null) {
                  return _errorResponse(
                    statusCode: 400,
                    method: method,
                    message: 'Multiple "update" parameters in form POST.',
                  );
                }
                formUpdate = val;
              case 'version':
                if (seenVersion || tryParseRdfVersionLabel(val) == null) {
                  return _errorResponse(
                    statusCode: 400,
                    method: method,
                    message: 'Duplicate or unsupported SPARQL/RDF "version" parameter in form POST.',
                  );
                }
                seenVersion = true;
              default:
                final dsErr = collectDatasetParam(key, val);
                if (dsErr != null) {
                  return dsErr;
                }
            }
          }

          if ((formQuery != null) == (formUpdate != null)) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              message: 'Form-encoded POST must specify exactly one of "query" or "update".',
            );
          }

          if (formQuery != null) {
            if (usingGraphs.isNotEmpty || usingNamedGraphs.isNotEmpty) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                message: 'using-graph-uri and using-named-graph-uri are forbidden on query requests.',
              );
            }
            if (queryExecutor == null) {
              return _errorResponse(
                statusCode: 400,
                method: method,
                message:
                    'SPARQL Query is not supported on an update-only endpoint.',
              );
            }
            final preAcceptError = _preScreenQueryAccept(
              method: method,
              acceptHeader: acceptHeader,
            );
            if (preAcceptError != null) {
              return preAcceptError;
            }
            final dataset = (defaultGraphs.isEmpty && namedGraphs.isEmpty)
                ? null
                : SparqlQueryDataset(
                    defaultGraphIris: defaultGraphs,
                    namedGraphIris: namedGraphs,
                  );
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
              message: 'default-graph-uri and named-graph-uri are forbidden on update requests.',
            );
          }
          if (updateExecutor == null) {
            return _errorResponse(
              statusCode: 400,
              method: method,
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
            message: 'Invalid Content-Type state.',
          );
      }
    } on SparqlEngineException catch (e) {
      return _mapEngineException(method, e);
    } on SparqlProtocolException catch (e) {
      return _mapProtocolException(method, e);
    } on Object catch (e) {
      return _errorResponse(
        statusCode: 500,
        method: method,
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
  }) {
    final srjRes = negotiateResultsJsonAccept(
      acceptHeader,
      RdfVersionProfile.rdf11,
    );
    if (srjRes is ResultsJsonAcceptMalformed) {
      return _errorResponse(
        statusCode: 400,
        method: method,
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
        message: graphRes.detail,
      );
    }
    if (srjRes is ResultsJsonAcceptNotAcceptable &&
        graphRes is AcceptNotAcceptable) {
      return _errorResponse(
        statusCode: 406,
        method: method,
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
    required Stopwatch? stopwatch,
  }) async {
    Duration? remainingTimeout;
    if (stopwatch != null) {
      final remaining = requestTimeout! - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        return _errorResponse(
          statusCode: 503,
          method: method,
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
              message: detail,
            );
          case ResultsJsonAcceptNotAcceptable(:final detail):
            return _errorResponse(
              statusCode: 406,
              method: method,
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
              message: detail,
            );
          case AcceptNotAcceptable(:final detail):
            return _errorResponse(
              statusCode: 406,
              method: method,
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
    required Stopwatch? stopwatch,
  }) async {
    Duration? remainingTimeout;
    if (stopwatch != null) {
      final remaining = requestTimeout! - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        return _errorResponse(
          statusCode: 503,
          method: method,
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
        message: scrubDiagnosticErrorMessage(e),
        cause: e,
      );
    }

    return SparqlHttpResponse(statusCode: 204);
  }

  Future<Uint8List> _readRequestStreamBounded(
    Stream<List<int>> stream, {
    required int maxBytes,
    required Stopwatch? stopwatch,
  }) async {
    if (stopwatch == null) {
      return readBoundedStream(
        stream,
        maxBytes: maxBytes,
        throwOnOverflow: true,
      );
    }

    final remaining = requestTimeout! - stopwatch.elapsed;
    if (remaining <= Duration.zero) {
      discardStream(stream);
      throw const _Phase1StreamTimeoutException();
    }

    StreamSubscription<List<int>>? activeSub;
    var timedOut = false;
    final timeoutRace = Completer<Never>();
    timeoutRace.future.ignore();
    final timer = Timer(remaining, () {
      timedOut = true;
      final sub = activeSub;
      activeSub = null;
      if (sub != null) {
        unawaited(sub.cancel().catchError((Object _) {}));
      }
      if (!timeoutRace.isCompleted) {
        timeoutRace.completeError(const _Phase1StreamTimeoutException());
      }
    });

    final readFuture = readBoundedStream(
      stream,
      maxBytes: maxBytes,
      throwOnOverflow: true,
      onSubscriptionChanged: (sub) {
        activeSub = sub;
      },
    );
    unawaited(readFuture.then((_) {}, onError: (Object _) {}));

    try {
      return await Future.any<Uint8List>(<Future<Uint8List>>[
        readFuture,
        timeoutRace.future,
      ]);
    } on _Phase1StreamTimeoutException {
      rethrow;
    } on Object {
      if (timedOut) {
        throw const _Phase1StreamTimeoutException();
      }
      rethrow;
    } finally {
      timer.cancel();
      activeSub = null;
    }
  }

  SparqlHttpResponse _mapEngineException(
    String method,
    SparqlEngineException error,
  ) {
    final status = switch (error) {
      SparqlSyntaxException() || SparqlDatasetConflictException() => 400,
      SparqlEngineTimeoutException() => 503,
      SparqlEngineQuotaException() ||
      SparqlEngineUnexpectedResultException() ||
      SparqlEvaluationException() => 500,
    };
    return _errorResponse(
      statusCode: status,
      method: method,
      message: error.message,
      cause: error,
    );
  }

  SparqlHttpResponse _mapProtocolException(
    String method,
    SparqlProtocolException error,
  ) {
    switch (error) {
      case SparqlTimeoutException():
        return _errorResponse(
          statusCode: 504,
          method: method,
          message: error.message,
          cause: error,
        );
      case SparqlStatusException(:final statusCode, :final retryAfter):
        if (statusCode == 400) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            message: error.message,
            cause: error,
          );
        }
        if (statusCode == 429 || statusCode == 503) {
          final validRetry = sanitizeOutboundRetryAfter(retryAfter);
          return _errorResponse(
            statusCode: 503,
            method: method,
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
            message: error.message,
            cause: error,
          );
        }
        return _errorResponse(
          statusCode: 502,
          method: method,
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
          message: error.message,
          cause: error,
        );
    }
  }

  SparqlHttpResponse _errorResponse({
    required int statusCode,
    required String method,
    required String message,
    Object? cause,
    Map<String, String> headers = const <String, String>{},
  }) {
    final callback = onDiagnostic;
    if (callback != null) {
      final diagnostic = SparqlServerDiagnostic(
        statusCode: statusCode,
        method: method,
        redactedTarget: _redactedTarget,
        message: message,
        cause: cause,
      );
      try {
        callback(diagnostic);
      } on Object {
        // Isolate telemetry observer errors so HTTP error responses always
        // settle cleanly.
      }
    }
    return SparqlHttpResponse(statusCode: statusCode, headers: headers);
  }
}

final class _Phase1StreamTimeoutException implements Exception {
  const _Phase1StreamTimeoutException();
}
