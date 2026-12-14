import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show Graph, RdfVersionProfile;

import '../../byte_budget_transformer.dart';
import '../../http/http_transport_utils.dart'
    show
        discardStream,
        formatRedactedEndpointTarget,
        hasNonIdentityContentEncoding,
        sanitizeOutboundRetryAfter,
        scrubDiagnosticErrorMessage;
import '../../http/server_framing_utils.dart';
import '../../http/sparql_http_response.dart';
import '../../http/sparql_server_diagnostic.dart';
import '../../media/bounded_graph.dart'
    show
        BoundedGraph,
        GraphTripleQuotaExceededException,
        defaultMaxGraphTriples;
import '../../media/content_negotiation.dart';
import '../../media/rdf_graph_media_codec.dart';
import '../../sparql_engine_exception.dart';
import '../graph_store.dart';
import '../gsp_exception.dart';
import '../gsp_iri_coding.dart';
import '../gsp_target.dart';
import 'multipart_decoder.dart';

/// Framework-neutral W3C SPARQL 1.2 Graph Store Protocol HTTP server handler.
///
/// Operates on plain HTTP request primitives (`method`, `requestUri`,
/// `headers`, `body`) so callers can wire it into `package:shelf`, `dart:io`
/// `HttpServer`, serverless Fetch handlers, or socket-free
/// `MockClient.streaming` tests across VM, `dart2js`, and `dart2wasm`.
final class GspHttpHandler {
  /// Default maximum inbound request payload size (`16 MiB`).
  static const int defaultMaxPayloadBytes = 16 * 1024 * 1024;

  /// Default maximum part count accepted in a single `POST multipart/form-data`
  /// request (`64`).
  static const int defaultMaxMultipartParts = 64;

  /// Backing asynchronous [GraphStore].
  final GraphStore store;

  /// Canonical public GSP endpoint [Iri] used for Direct/Indirect target
  /// reconstruction, credential-free relative `baseIri` resolution, and
  /// `Location` headers.
  final Iri storeIri;

  /// Unmodifiable ordered list of supported [RdfGraphMediaCodec]s.
  final List<RdfGraphMediaCodec> codecs;

  /// Maximum inbound payload bytes accepted on `PUT` and `POST` (`413` on
  /// overflow).
  final int maxPayloadBytes;

  /// Maximum parts accepted per `POST multipart/form-data` request (`413` on
  /// overflow).
  final int maxMultipartParts;

  /// Maximum distinct asserted triples accepted per `PUT` or `POST` request
  /// (cumulative across `multipart/form-data` parts, `413` on overflow).
  final int maxGraphTriples;

  /// Optional end-to-end request budget (`> Duration.zero` when non-null),
  /// bounding inbound request stream reads (`503`) and delegating the remaining
  /// deadline to [store].
  final Duration? requestTimeout;

  /// Optional observer invoked synchronously in the caller's active `Zone` once
  /// per matched `4xx` or `5xx` diagnostic response (never invoked on `404`
  /// route misses or absent named-graph `404` outcomes).
  final void Function(SparqlServerDiagnostic)? onDiagnostic;

  final ValidatedStoreEndpoint _endpoint;
  late final String _redactedTarget;

  /// Creates a [GspHttpHandler] serving [store] at canonical [storeIri].
  ///
  /// Throws [ArgumentError] if [storeIri] is not a valid canonical HTTP/HTTPS
  /// endpoint IRI or if [codecs] is empty. Throws [RangeError] if
  /// `maxPayloadBytes <= 0`, `maxMultipartParts <= 0`, `maxGraphTriples <= 0`,
  /// or non-null `requestTimeout <= Duration.zero`.
  GspHttpHandler({
    required this.store,
    required this.storeIri,
    List<RdfGraphMediaCodec> codecs = RdfGraphMediaCodec.defaultCodecs,
    this.maxPayloadBytes = defaultMaxPayloadBytes,
    this.maxMultipartParts = defaultMaxMultipartParts,
    this.maxGraphTriples = defaultMaxGraphTriples,
    this.requestTimeout,
    this.onDiagnostic,
  }) : _endpoint = validateStoreIri(storeIri),
       codecs = _validateCodecs(codecs) {
    _redactedTarget = formatRedactedEndpointTarget(_endpoint.storeUri);
    if (maxPayloadBytes <= 0) {
      throw RangeError.value(
        maxPayloadBytes,
        'maxPayloadBytes',
        'maxPayloadBytes must be greater than zero.',
      );
    }
    if (maxMultipartParts <= 0) {
      throw RangeError.value(
        maxMultipartParts,
        'maxMultipartParts',
        'maxMultipartParts must be greater than zero.',
      );
    }
    if (maxGraphTriples <= 0) {
      throw RangeError.value(
        maxGraphTriples,
        'maxGraphTriples',
        'maxGraphTriples must be greater than zero.',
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

  static List<RdfGraphMediaCodec> _validateCodecs(
    List<RdfGraphMediaCodec> codecs,
  ) {
    if (codecs.isEmpty) {
      throw ArgumentError.value(
        codecs,
        'codecs',
        'At least one RdfGraphMediaCodec must be provided.',
      );
    }
    return List<RdfGraphMediaCodec>.unmodifiable(codecs);
  }

  /// Processes an incoming HTTP request and returns an immutable [GspResponse].
  ///
  /// When [requestUri] does not match [storeIri], returns `404 Not Found`
  /// immediately without listening to [body] or invoking [onDiagnostic] so
  /// single-subscription request streams can fall through to downstream
  /// handlers.
  Future<GspResponse> handle(
    String method,
    Uri requestUri,
    Map<String, String> headers,
    Stream<List<int>> body,
  ) async {
    // 1. Path boundary check BEFORE entering the stream-discard guard so 404
    // path misses leave single-subscription request bodies unlistened.
    final reqPath = requestUri.path.isEmpty ? '/' : requestUri.path;
    final isExactStoreRoot = reqPath == _endpoint.storePath;
    final String? directRelPath;
    if (!isExactStoreRoot && reqPath.startsWith(_endpoint.storePathPrefix)) {
      final candidateRel = reqPath.substring(_endpoint.storePathPrefix.length);
      directRelPath = candidateRel.isEmpty ? null : candidateRel;
    } else {
      directRelPath = null;
    }

    if (!isExactStoreRoot && directRelPath == null) {
      return GspResponse(statusCode: 404);
    }

    final stopwatch = Stopwatch()..start();
    var activeStage = SparqlDiagnosticStage.wireValidation;
    var bodyConsumed = false;
    try {
      // 2. GSP §5.1 unsupported HTTP method precedence BEFORE #fragment/query
      // validation, checking raw '?' so `/gsp?` advertises all 5 GSP verbs
      // while `/gsp#frag` advertises `POST`.
      final rawUri = requestUri.toString();
      final qIdx = rawUri.indexOf('?');
      final isBareStoreRoot = isExactStoreRoot && qIdx < 0;
      if (!_isSupportedGspMethod(method)) {
        return _errorResponse(
          statusCode: 405,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: 'HTTP method is not allowed on GSP endpoint.',
          headers: <String, String>{
            'allow': isBareStoreRoot ? 'POST' : 'GET, HEAD, PUT, POST, DELETE',
          },
        );
      }

      // 3. Raw #fragment rejection, Direct/Indirect target resolution, and
      // single-pass header fold BEFORE checking `isBareStoreRoot && method != 'POST'`
      // so `GET /gsp?`, `POST /gsp?`, `GET /gsp#`, and `POST /gsp#` return 400.
      if (rawUri.contains('#')) {
        return _errorResponse(
          statusCode: 400,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: 'Request URI must not contain a #fragment.',
        );
      }

      final GspGraphTarget? target;
      final Iri payloadBaseIri;
      if (isBareStoreRoot) {
        target = null;
        payloadBaseIri = _endpoint.storeBaseIri;
      } else if (directRelPath != null) {
        if (qIdx >= 0) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message:
                'Direct GSP graph URI must not contain a "?" query delimiter.',
          );
        }
        final directIri = tryResolveDirectRelativePath(
          _endpoint,
          directRelPath,
        );
        if (directIri == null) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'Invalid Direct GSP graph path.',
          );
        }
        target = GspGraphTarget.named(directIri);
        payloadBaseIri = directIri;
      } else {
        final rawQuery = rawUri.substring(qIdx + 1);
        final indirectTarget = tryResolveIndirectQuery(rawQuery);
        if (indirectTarget == null) {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: 'Malformed or unsupported Indirect GSP query parameter.',
          );
        }
        target = indirectTarget;
        payloadBaseIri = switch (indirectTarget) {
          GspDefaultGraphTarget() => _endpoint.storeBaseIri,
          GspNamedGraphTarget(:final iri) => iri,
        };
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

      if (isBareStoreRoot && method != 'POST') {
        return _errorResponse(
          statusCode: 405,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: 'Only POST is allowed on bare GSP store root.',
          headers: const <String, String>{'allow': 'POST'},
        );
      }

      // 4. GET / HEAD / DELETE framing, 0-byte probe, and store dispatch.
      if (method == 'GET' || method == 'HEAD' || method == 'DELETE') {
        switch (inspectContentLength(foldedHeaders.contentLength, 0)) {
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
              message:
                  '$method request must not declare a non-zero or malformed Content-Length.',
            );
        }

        if (method == 'GET' || method == 'HEAD') {
          if (negotiateOutboundCodec(foldedHeaders.accept, codecs, null)
              case AcceptMalformed(:final detail)) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: detail,
            );
          }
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
            message: 'Timed out reading inbound $method request body stream.',
          );
        } on ByteBudgetExceededException {
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: '$method request must have an empty body.',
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

        if (method == 'DELETE') {
          activeStage = SparqlDiagnosticStage.gspDelete;
          final (remainingTimeout, expiredRes) = _computeRemainingTimeout(
            method: method,
            stage: activeStage,
            stopwatch: stopwatch,
            phaseLabel: 'GSP delete',
          );
          if (expiredRes != null) {
            return expiredRes;
          }
          final outcome = await store.delete(
            target!,
            timeout: remainingTimeout,
          );
          return GspResponse(
            statusCode: outcome == GraphDeleteOutcome.deleted ? 204 : 404,
          );
        }

        activeStage = SparqlDiagnosticStage.gspRead;
        final (remainingTimeout, expiredRes) = _computeRemainingTimeout(
          method: method,
          stage: activeStage,
          stopwatch: stopwatch,
          phaseLabel: 'GSP read',
        );
        if (expiredRes != null) {
          return expiredRes;
        }

        if (method == 'GET') {
          final graph = await store.get(target!, timeout: remainingTimeout);
          if (graph == null) {
            return GspResponse(
              statusCode: 404,
              headers: const <String, String>{'vary': 'Accept'},
            );
          }
          return switch (negotiateOutboundCodec(
            foldedHeaders.accept,
            codecs,
            graph.minimumProfile,
          )) {
            AcceptMalformed(:final detail) => _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: detail,
            ),
            AcceptNotAcceptable(:final detail) => _errorResponse(
              statusCode: 406,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: detail,
              headers: const <String, String>{'vary': 'Accept'},
            ),
            AcceptMatched(:final codec, :final contentTypeHeader) =>
              GspResponse(
                statusCode: 200,
                headers: <String, String>{
                  'content-type': contentTypeHeader,
                  'vary': 'Accept',
                },
                body: codec.encodeUtf8Stream(graph),
              ),
          };
        }

        final headInfo = await store.head(target!, timeout: remainingTimeout);
        if (headInfo == null) {
          return GspResponse(
            statusCode: 404,
            headers: const <String, String>{'vary': 'Accept'},
          );
        }
        final RdfVersionProfile effectiveProfile;
        if (headInfo.minimumProfile != null) {
          effectiveProfile = headInfo.minimumProfile!;
        } else {
          // Pre-check Accept at the rdf11 floor so unacceptable media types
          // fail fast with 406 without materializing the graph via store.get.
          switch (negotiateOutboundCodec(foldedHeaders.accept, codecs, null)) {
            case AcceptMalformed(:final detail):
              return _errorResponse(
                statusCode: 400,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message: detail,
              );
            case AcceptNotAcceptable(:final detail):
              return _errorResponse(
                statusCode: 406,
                method: method,
                stage: activeStage,
                elapsed: stopwatch.elapsed,
                message: detail,
                headers: const <String, String>{'vary': 'Accept'},
              );
            case AcceptMatched():
              break;
          }
          final (getTimeout, getExpiredRes) = _computeRemainingTimeout(
            method: method,
            stage: activeStage,
            stopwatch: stopwatch,
            phaseLabel: 'GSP read',
          );
          if (getExpiredRes != null) {
            return getExpiredRes;
          }
          final graph = await store.get(target, timeout: getTimeout);
          if (graph == null) {
            return GspResponse(
              statusCode: 404,
              headers: const <String, String>{'vary': 'Accept'},
            );
          }
          effectiveProfile = graph.minimumProfile;
        }
        return switch (negotiateOutboundCodec(
          foldedHeaders.accept,
          codecs,
          effectiveProfile,
        )) {
          AcceptMalformed(:final detail) => _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: detail,
          ),
          AcceptNotAcceptable(:final detail) => _errorResponse(
            statusCode: 406,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: detail,
            headers: const <String, String>{'vary': 'Accept'},
          ),
          AcceptMatched(:final contentTypeHeader) => GspResponse(
            statusCode: 200,
            headers: <String, String>{
              'content-type': contentTypeHeader,
              'vary': 'Accept',
            },
          ),
        };
      }

      // 5. PUT / POST framing, Content-Encoding rejection, exact Content-Length
      // verification, bounded decode, and gspWrite dispatch.
      if (hasNonIdentityContentEncoding(foldedHeaders.contentEncoding)) {
        return _errorResponse(
          statusCode: 415,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: 'Unsupported Content-Encoding header (only identity is supported).',
        );
      }

      int? expectedLength;
      switch (inspectContentLength(
        foldedHeaders.contentLength,
        maxPayloadBytes,
      )) {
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

      final ctRes = resolveInboundContentType(
        foldedHeaders.contentType,
        codecs,
      );
      switch (ctRes) {
        case ContentTypeMalformed(:final detail):
          return _errorResponse(
            statusCode: 400,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: detail,
          );
        case ContentTypeUnsupported(:final detail):
          return _errorResponse(
            statusCode: 415,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: detail,
          );
        case ContentTypeMissing():
          if (method == 'PUT') {
            return _errorResponse(
              statusCode: 415,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'PUT request is missing required Content-Type header.',
            );
          }
        case ContentTypeMultipart(:final boundary):
          if (method == 'PUT') {
            return _errorResponse(
              statusCode: 415,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'multipart/form-data is not supported on PUT.',
            );
          }
          if (boundary == null || !isValidRfc2046Boundary(boundary)) {
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message:
                  'Invalid or missing RFC 2046 multipart boundary parameter.',
            );
          }
        case ContentTypeMatched():
          break;
      }

      activeStage = SparqlDiagnosticStage.inboundStream;
      bodyConsumed = true;
      final Uint8List bytes;
      try {
        bytes = await readServerRequestStreamBounded(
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

      if (expectedLength != null && bytes.length != expectedLength) {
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
      final Graph staged;
      try {
        switch (ctRes) {
          case ContentTypeMissing():
            if (bytes.isEmpty) {
              return GspResponse(statusCode: 204);
            }
            return _errorResponse(
              statusCode: 415,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'Non-empty POST request is missing Content-Type header.',
            );
          case ContentTypeMultipart(:final boundary):
            staged = decodeMultipartBytes(
              bytes: bytes,
              boundary: boundary!,
              codecs: codecs,
              maxMultipartParts: maxMultipartParts,
              maxGraphTriples: maxGraphTriples,
              baseIri: payloadBaseIri,
            );
          case ContentTypeMatched(:final codec, :final pinnedVersion):
            if (method == 'POST' && bytes.isEmpty) {
              return GspResponse(statusCode: 204);
            }
            staged = _decodeSinglePayload(
              bytes: bytes,
              codec: codec,
              pinnedVersion: pinnedVersion,
              maxGraphTriples: maxGraphTriples,
              baseIri: payloadBaseIri,
            );
          case ContentTypeMalformed() || ContentTypeUnsupported():
            return _errorResponse(
              statusCode: 400,
              method: method,
              stage: activeStage,
              elapsed: stopwatch.elapsed,
              message: 'Invalid Content-Type state.',
            );
        }
      } on GspHttpStatusException catch (e) {
        return _errorResponse(
          statusCode: e.statusCode,
          method: method,
          stage: activeStage,
          elapsed: stopwatch.elapsed,
          message: e.detail,
        );
      }

      if (method == 'POST' && target == null && staged.isEmpty) {
        return GspResponse(statusCode: 204);
      }

      activeStage = SparqlDiagnosticStage.gspWrite;
      final (remainingTimeout, expiredRes) = _computeRemainingTimeout(
        method: method,
        stage: activeStage,
        stopwatch: stopwatch,
        phaseLabel: 'GSP write',
      );
      if (expiredRes != null) {
        return expiredRes;
      }

      if (method == 'PUT') {
        final outcome = await store.put(
          target!,
          staged,
          timeout: remainingTimeout,
        );
        return GspResponse(
          statusCode: outcome == GraphWriteOutcome.created ? 201 : 204,
        );
      }

      if (target == null) {
        final mintedIri = await store.create(
          staged,
          baseIri: _endpoint.storeBaseIri,
          timeout: remainingTimeout,
        );
        if (!mintedIri.isAbsoluteIri ||
            mintedIri.hasUserInfo ||
            mintedIri == _endpoint.storeBaseIri) {
          return _errorResponse(
            statusCode: 500,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message:
                'GraphStore.create returned an invalid, credentialed, or '
                'self-referential minted graph IRI.',
          );
        }
        final String locationHeader;
        try {
          locationHeader = mintedIri.toUriString();
        } on UnsupportedError catch (e) {
          return _errorResponse(
            statusCode: 500,
            method: method,
            stage: activeStage,
            elapsed: stopwatch.elapsed,
            message: scrubDiagnosticErrorMessage(e),
            cause: e,
          );
        }
        return GspResponse(
          statusCode: 201,
          headers: <String, String>{'location': locationHeader},
        );
      }

      final outcome = await store.merge(
        target,
        staged,
        timeout: remainingTimeout,
      );
      return GspResponse(
        statusCode: outcome == GraphWriteOutcome.created ? 201 : 204,
      );
    } on StateError catch (e) {
      return _errorResponse(
        statusCode: 503,
        method: method,
        stage: activeStage,
        elapsed: stopwatch.elapsed,
        message: scrubDiagnosticErrorMessage(e),
        cause: e,
      );
    } on SparqlEngineException catch (e) {
      return _errorResponse(
        statusCode: sparqlEngineExceptionStatusCode(e),
        method: method,
        stage: activeStage,
        elapsed: stopwatch.elapsed,
        message: e.message,
        cause: e,
      );
    } on GraphStoreException catch (e) {
      return _mapGraphStoreException(method, activeStage, stopwatch.elapsed, e);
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

  (Duration?, GspResponse?) _computeRemainingTimeout({
    required String method,
    required SparqlDiagnosticStage stage,
    required Stopwatch stopwatch,
    required String phaseLabel,
  }) {
    if (requestTimeout == null) {
      return (null, null);
    }
    final remaining = requestTimeout! - stopwatch.elapsed;
    if (remaining <= Duration.zero) {
      return (
        null,
        _errorResponse(
          statusCode: 503,
          method: method,
          stage: stage,
          elapsed: stopwatch.elapsed,
          message: 'Request deadline expired prior to $phaseLabel execution.',
        ),
      );
    }
    return (remaining, null);
  }

  static Graph _decodeSinglePayload({
    required Uint8List bytes,
    required RdfGraphMediaCodec codec,
    required RdfVersionProfile? pinnedVersion,
    required int maxGraphTriples,
    required Iri baseIri,
  }) {
    final String text;
    try {
      text = const Utf8Decoder(allowMalformed: false).convert(bytes);
    } on FormatException {
      throw const GspHttpStatusException(
        400,
        'Request payload is not valid UTF-8.',
      );
    }

    final bounded = BoundedGraph(
      maxTriples: maxGraphTriples,
      maxProfile: pinnedVersion,
    );
    try {
      codec.decodeInto(text, bounded, baseIri: baseIri);
    } on GraphTripleQuotaExceededException {
      throw GspHttpStatusException(
        413,
        'RDF payload exceeds maxGraphTriples ($maxGraphTriples).',
      );
    } on FormatException catch (e) {
      throw GspHttpStatusException(400, formatRedactedRdfSyntaxError(e));
    }

    return bounded.takeInner();
  }

  GspResponse _mapGraphStoreException(
    String method,
    SparqlDiagnosticStage stage,
    Duration elapsed,
    GraphStoreException error,
  ) {
    switch (error) {
      case GraphStoreTimeoutException():
        return _errorResponse(
          statusCode: 504,
          method: method,
          stage: stage,
          elapsed: elapsed,
          message: error.message,
          cause: error,
        );
      case GraphStoreStatusException(:final statusCode, :final retryAfter):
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
      case GraphStoreTransportException() ||
          GraphStoreFormatException() ||
          GraphStoreQuotaException():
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

  GspResponse _errorResponse({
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
          redactedTarget: _redactedTarget,
          stage: stage,
          elapsed: elapsed,
          message: message,
          cause: cause,
        ),
      );
    }
    return GspResponse(statusCode: statusCode, headers: headers);
  }

  static bool _isSupportedGspMethod(String method) => switch (method) {
    'GET' || 'HEAD' || 'PUT' || 'POST' || 'DELETE' => true,
    _ => false,
  };
}
