import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show CaseInsensitiveMap;
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show Graph, RdfVersionProfile, UnmodifiableGraphView;

import '../../http/http_transport_utils.dart';
import '../../media/bounded_graph.dart';
import '../../media/content_negotiation.dart';
import '../../media/rdf_graph_media_codec.dart';
import '../../sparql_iri_utils.dart' show validateMintBaseIri;
import '../graph_store.dart';
import '../gsp_exception.dart';
import '../gsp_iri_coding.dart';
import '../gsp_target.dart';

/// W3C SPARQL 1.2 Graph Store Protocol HTTP graph-identification style used by
/// [GspHttpClient].
enum GspAddressingMode {
  /// Indirect graph identification (`<storeIri>?default` and
  /// `<storeIri>?graph=<percent-encoded-iri>` per GSP §4.2).
  ///
  /// Supports arbitrary named graph IRIs, including third-party domains,
  /// query-bearing graph IRIs, and internationalized domain names.
  indirect,

  /// Direct graph identification (`<storeIri>/<relative-path>` per GSP §4.1)
  /// for named graphs hosted beneath `storeIri`, while routing
  /// [GspGraphTarget.defaultGraph] to `<storeIri>?default` and
  /// [GraphStore.create] to `POST <storeIri>`.
  direct,
}

/// Cross-platform W3C SPARQL 1.2 Graph Store Protocol HTTP client implementing
/// [GraphStore] across the Dart VM, JavaScript (`dart2js`), and WebAssembly
/// (`dart2wasm`).
///
/// Key safety and connection-reuse properties:
/// * **Redirect blocking (`followRedirects = false`):** Blocks `3XX` redirects
///   uniformly so mutations are never rewritten into `GET` requests and
///   relative IRIs never resolve against a stale pre-redirect base IRI.
/// * **Two-axis RDF graph bounds:** Caps inbound `200 OK` payloads at
///   [maxResponseBytes] (`16 MiB` default), distinct asserted triples at
///   [maxGraphTriples] (`1,000,000` default), and container/`TripleTerm`
///   nesting depth at `256`.
/// * **Synchronous preconditions & abortable deadlines:** Validates closed
///   state, positive timeouts, headers, and Direct target routability
///   synchronously, and coordinates network cancellation via
///   [HttpAbortableOperation].
final class GspHttpClient implements GraphStore {
  /// Default maximum inbound response body size (`16 MiB`).
  static const int defaultMaxResponseBytes = 16 * 1024 * 1024;

  /// Default maximum distinct asserted triples decoded on [get] (`1,000,000`).
  static const int defaultMaxGraphTriples = 1000000;

  static const int _maxSuccessDrainBytes = 4096;
  static const int _maxErrorExcerptBytes = 1024;

  /// Canonical GSP endpoint [Iri].
  final Iri storeIri;

  /// Outbound HTTP addressing mode ([GspAddressingMode.indirect] by default).
  final GspAddressingMode addressingMode;

  /// Unmodifiable ordered list of accepted [RdfGraphMediaCodec]s.
  final List<RdfGraphMediaCodec> codecs;

  /// Codec used to serialize outbound `PUT` and `POST` graph payloads
  /// (defaults to `codecs.first`).
  final RdfGraphMediaCodec writeCodec;

  /// Maximum bytes permitted on inbound `200 OK` graph responses before
  /// aborting with [GraphStoreQuotaException] (`> 0`).
  final int maxResponseBytes;

  /// Maximum distinct asserted triples permitted on inbound `200 OK` graph
  /// responses before aborting with [GraphStoreQuotaException] (`> 0`).
  final int maxGraphTriples;

  /// Optional default deadline spanning header send and response body reads
  /// (`> Duration.zero` when non-null).
  final Duration? requestTimeout;

  /// Unmodifiable validated default HTTP headers sent with every request
  /// (overridable per call; protocol-owned `Accept` and `Content-Type` always
  /// win).
  final Map<String, String> defaultHeaders;

  /// Whether [close] closes the underlying `http.Client`.
  ///
  /// Defaults to `true` when [GspHttpClient] allocates its own internal
  /// `http.Client`, and `false` when a caller injects a shared `httpClient`.
  final bool closeInnerClient;

  final ValidatedStoreEndpoint _endpoint;
  final http.Client _client;
  final String _acceptHeader;
  bool _isClosed = false;

  /// Creates a [GspHttpClient] anchored to canonical [storeIri].
  ///
  /// Throws [ArgumentError] if [storeIri] is not a valid canonical HTTP/HTTPS
  /// endpoint IRI, if [codecs] is empty, or if [defaultHeaders] fails RFC 9110
  /// header validation. Throws [RangeError] if `maxResponseBytes <= 0`,
  /// `maxGraphTriples <= 0`, or non-null `requestTimeout <= Duration.zero`.
  GspHttpClient({
    required this.storeIri,
    http.Client? httpClient,
    bool? closeInnerClient,
    this.addressingMode = GspAddressingMode.indirect,
    List<RdfGraphMediaCodec> codecs = RdfGraphMediaCodec.defaultCodecs,
    RdfGraphMediaCodec? writeCodec,
    this.maxResponseBytes = defaultMaxResponseBytes,
    this.maxGraphTriples = defaultMaxGraphTriples,
    this.requestTimeout,
    Map<String, String> defaultHeaders = const <String, String>{},
  }) : _endpoint = validateStoreIri(storeIri),
       codecs = _validateCodecs(codecs),
       writeCodec = writeCodec ?? _firstCodec(codecs),
       closeInnerClient = closeInnerClient ?? (httpClient == null),
       _client = httpClient ?? http.Client(),
       defaultHeaders = freezeValidatedHttpHeaders(
         defaultHeaders,
         'defaultHeaders',
       ),
       _acceptHeader = buildAcceptHeader(_validateCodecs(codecs)) {
    if (maxResponseBytes <= 0) {
      throw RangeError.value(
        maxResponseBytes,
        'maxResponseBytes',
        'maxResponseBytes must be greater than zero.',
      );
    }
    if (maxGraphTriples <= 0) {
      throw RangeError.value(
        maxGraphTriples,
        'maxGraphTriples',
        'maxGraphTriples must be greater than zero.',
      );
    }
    final defaultTimeout = requestTimeout;
    if (defaultTimeout != null && defaultTimeout <= Duration.zero) {
      throw RangeError.value(
        defaultTimeout.inMicroseconds,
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

  static RdfGraphMediaCodec _firstCodec(List<RdfGraphMediaCodec> codecs) {
    if (codecs.isEmpty) {
      throw ArgumentError.value(
        codecs,
        'codecs',
        'At least one RdfGraphMediaCodec must be provided.',
      );
    }
    return codecs.first;
  }

  void _checkOpen() {
    if (_isClosed) {
      throw StateError('GspHttpClient has already been closed.');
    }
  }

  Duration? _resolveTimeout(Duration? perCallTimeout) {
    if (perCallTimeout != null && perCallTimeout <= Duration.zero) {
      throw RangeError.value(
        perCallTimeout.inMicroseconds,
        'timeout',
        'Per-call timeout must be greater than Duration.zero.',
      );
    }
    return perCallTimeout ?? requestTimeout;
  }

  Uri _resolveTargetUri(GspGraphTarget target) => switch (addressingMode) {
    GspAddressingMode.indirect => buildIndirectTargetUri(_endpoint, target),
    GspAddressingMode.direct => switch (target) {
      GspDefaultGraphTarget() => buildIndirectTargetUri(_endpoint, target),
      final GspNamedGraphTarget named => buildDirectTargetUri(_endpoint, named),
    },
  };

  HttpAbortableOperation _createAbortableOp({
    required String method,
    required Uri uri,
    required String targetLabel,
    required Duration? timeout,
  }) => HttpAbortableOperation(
    method: method,
    uri: uri,
    timeout: timeout,
    onTimeout: (phase) => GraphStoreTimeoutException(
      method: method,
      timeout: timeout!,
      target: targetLabel,
      cause: 'Timed out while $phase.',
    ),
    onQuota: (limitName, maxAllowed, observed) => GraphStoreQuotaException(
      limitName: limitName,
      maxAllowed: maxAllowed,
      observed: observed,
      target: targetLabel,
    ),
    onTransport: (scrubbedCause) => GraphStoreTransportException(
      method: method,
      target: targetLabel,
      cause: scrubbedCause,
    ),
  );

  // Note: Public methods (`get`, `head`, `put`, `merge`, `create`, `delete`)
  // are intentionally non-`async` outer wrappers so closed-state, timeout,
  // header, Direct-target, `graph.isEmpty`, and `baseIri` preconditions throw
  // synchronously at the call site.

  @override
  Future<Graph?> get(
    GspGraphTarget target, {
    Duration? timeout,
    Map<String, String>? headers,
  }) {
    _checkOpen();
    final effectiveTimeout = _resolveTimeout(timeout);
    final mergedHeaders = mergeAndValidateHeaders(defaultHeaders, headers);
    final uri = _resolveTargetUri(target);
    return _executeGet(
      target: target,
      uri: uri,
      mergedHeaders: mergedHeaders,
      effectiveTimeout: effectiveTimeout,
    );
  }

  Future<Graph?> _executeGet({
    required GspGraphTarget target,
    required Uri uri,
    required CaseInsensitiveMap<String> mergedHeaders,
    required Duration? effectiveTimeout,
  }) async {
    final targetLabel = formatRedactedEndpointTarget(uri);
    final op = _createAbortableOp(
      method: 'GET',
      uri: uri,
      targetLabel: targetLabel,
      timeout: effectiveTimeout,
    );
    if (mergedHeaders.isNotEmpty) {
      op.request.headers.addAll(mergedHeaders);
    }
    op.request.headers['accept'] = _acceptHeader;

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        if (response.statusCode == 404) {
          streamConsumed = true;
          if (target is GspDefaultGraphTarget) {
            await _throwUnexpectedStatus(
              op,
              response,
              respHeaders,
              targetLabel,
            );
          }
          await _drainConfirmationStream(op, response.stream);
          return null;
        }
        if (response.statusCode != 200) {
          streamConsumed = true;
          await _throwUnexpectedStatus(op, response, respHeaders, targetLabel);
        }

        final ctRes = resolveInboundContentType(
          respHeaders['content-type'],
          codecs,
        );
        final ContentTypeMatched matched;
        switch (ctRes) {
          case final ContentTypeMatched m:
            matched = m;
          case ContentTypeMissing():
            throw GraphStoreFormatException(
              method: 'GET',
              target: targetLabel,
              cause: '200 OK response missing Content-Type header.',
            );
          case ContentTypeMalformed(:final detail):
            throw GraphStoreFormatException(
              method: 'GET',
              target: targetLabel,
              cause: detail,
            );
          case ContentTypeMultipart():
            throw GraphStoreFormatException(
              method: 'GET',
              target: targetLabel,
              cause: 'Unexpected multipart/form-data Content-Type on GET.',
            );
          case ContentTypeUnsupported(:final detail):
            throw GraphStoreFormatException(
              method: 'GET',
              target: targetLabel,
              cause: detail,
            );
        }

        streamConsumed = true;
        final bytes = await op.readVerified200Body(
          response.stream,
          responseHeaders: respHeaders,
          maxResponseBytes: maxResponseBytes,
          phaseDescription: 'reading GSP GET response body',
          onFormat: (reason) => GraphStoreFormatException(
            method: 'GET',
            target: targetLabel,
            cause: reason,
          ),
        );

        final String decodedText;
        try {
          decodedText = const Utf8Decoder(allowMalformed: false).convert(bytes);
        } on FormatException catch (e) {
          throw GraphStoreFormatException(
            method: 'GET',
            target: targetLabel,
            cause: 'Invalid UTF-8 in response body: ${e.message}',
            responseBody: _excerptFromBytes(bytes),
          );
        }

        final baseIri = switch (target) {
          GspDefaultGraphTarget() => _endpoint.storeBaseIri,
          GspNamedGraphTarget(:final iri) => iri,
        };
        final bounded = BoundedGraph(
          maxTriples: maxGraphTriples,
          maxProfile: matched.pinnedVersion,
        );
        try {
          matched.codec.decodeInto(decodedText, bounded, baseIri: baseIri);
        } on GraphTripleQuotaExceededException catch (e) {
          throw GraphStoreQuotaException(
            limitName: 'maxGraphTriples',
            maxAllowed: e.maxAllowed,
            observed: e.observed,
            target: targetLabel,
          );
        } on FormatException catch (e) {
          throw GraphStoreFormatException(
            method: 'GET',
            target: targetLabel,
            cause: e.message,
            responseBody: _excerptFromBytes(bytes),
          );
        }

        return UnmodifiableGraphView(bounded.takeInner());
      } finally {
        if (!streamConsumed) {
          discardStream(response.stream);
        }
      }
    } finally {
      op.dispose();
    }
  }

  @override
  Future<GraphHeadInfo?> head(
    GspGraphTarget target, {
    Duration? timeout,
    Map<String, String>? headers,
  }) {
    _checkOpen();
    final effectiveTimeout = _resolveTimeout(timeout);
    final mergedHeaders = mergeAndValidateHeaders(defaultHeaders, headers);
    final uri = _resolveTargetUri(target);
    return _executeHead(
      target: target,
      uri: uri,
      mergedHeaders: mergedHeaders,
      effectiveTimeout: effectiveTimeout,
    );
  }

  Future<GraphHeadInfo?> _executeHead({
    required GspGraphTarget target,
    required Uri uri,
    required CaseInsensitiveMap<String> mergedHeaders,
    required Duration? effectiveTimeout,
  }) async {
    final targetLabel = formatRedactedEndpointTarget(uri);
    final op = _createAbortableOp(
      method: 'HEAD',
      uri: uri,
      targetLabel: targetLabel,
      timeout: effectiveTimeout,
    );
    if (mergedHeaders.isNotEmpty) {
      op.request.headers.addAll(mergedHeaders);
    }
    op.request.headers['accept'] = _acceptHeader;

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        if (response.statusCode == 404) {
          streamConsumed = true;
          if (target is GspDefaultGraphTarget) {
            await _throwUnexpectedStatus(
              op,
              response,
              respHeaders,
              targetLabel,
            );
          }
          await _drainConfirmationStream(op, response.stream);
          return null;
        }
        if (response.statusCode != 200) {
          streamConsumed = true;
          await _throwUnexpectedStatus(op, response, respHeaders, targetLabel);
        }

        final ctRes = resolveInboundContentType(
          respHeaders['content-type'],
          codecs,
        );
        switch (ctRes) {
          case ContentTypeMatched(:final pinnedVersion):
            streamConsumed = true;
            await _drainConfirmationStream(op, response.stream);
            return GraphHeadInfo(minimumProfile: pinnedVersion);
          case ContentTypeMissing():
            throw GraphStoreFormatException(
              method: 'HEAD',
              target: targetLabel,
              cause: '200 OK HEAD response missing Content-Type header.',
            );
          case ContentTypeMalformed(:final detail):
            throw GraphStoreFormatException(
              method: 'HEAD',
              target: targetLabel,
              cause: detail,
            );
          case ContentTypeMultipart():
            throw GraphStoreFormatException(
              method: 'HEAD',
              target: targetLabel,
              cause: 'Unexpected multipart/form-data Content-Type on HEAD.',
            );
          case ContentTypeUnsupported(:final detail):
            throw GraphStoreFormatException(
              method: 'HEAD',
              target: targetLabel,
              cause: detail,
            );
        }
      } finally {
        if (!streamConsumed) {
          discardStream(response.stream);
        }
      }
    } finally {
      op.dispose();
    }
  }

  @override
  Future<GraphWriteOutcome> put(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
    Map<String, String>? headers,
  }) => _prepareWriteTargetGraph(
    'PUT',
    target,
    graph,
    timeout: timeout,
    headers: headers,
  );

  @override
  Future<GraphWriteOutcome> merge(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
    Map<String, String>? headers,
  }) => _prepareWriteTargetGraph(
    'POST',
    target,
    graph,
    timeout: timeout,
    headers: headers,
  );

  Future<GraphWriteOutcome> _prepareWriteTargetGraph(
    String method,
    GspGraphTarget target,
    Graph graph, {
    required Duration? timeout,
    required Map<String, String>? headers,
  }) {
    _checkOpen();
    final effectiveTimeout = _resolveTimeout(timeout);
    final mergedHeaders = mergeAndValidateHeaders(defaultHeaders, headers);
    final uri = _resolveTargetUri(target);
    return _executeWriteTargetGraph(
      method: method,
      uri: uri,
      graph: graph,
      mergedHeaders: mergedHeaders,
      effectiveTimeout: effectiveTimeout,
    );
  }

  Future<GraphWriteOutcome> _executeWriteTargetGraph({
    required String method,
    required Uri uri,
    required Graph graph,
    required CaseInsensitiveMap<String> mergedHeaders,
    required Duration? effectiveTimeout,
  }) async {
    final targetLabel = formatRedactedEndpointTarget(uri);
    final payloadBytes = await _encodeGraphPayload(graph);
    final op = _createAbortableOp(
      method: method,
      uri: uri,
      targetLabel: targetLabel,
      timeout: effectiveTimeout,
    );
    if (mergedHeaders.isNotEmpty) {
      op.request.headers.addAll(mergedHeaders);
    }
    op.request.headers['content-type'] = _buildWriteContentType(graph);
    op.request.bodyBytes = payloadBytes;

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final code = response.statusCode;
        if (code == 201) {
          streamConsumed = true;
          await _drainConfirmationStream(op, response.stream);
          return GraphWriteOutcome.created;
        }
        if (code == 200 || code == 202 || code == 204) {
          streamConsumed = true;
          await _drainConfirmationStream(op, response.stream);
          return GraphWriteOutcome.updated;
        }
        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        streamConsumed = true;
        await _throwUnexpectedStatus(op, response, respHeaders, targetLabel);
      } finally {
        if (!streamConsumed) {
          discardStream(response.stream);
        }
      }
    } finally {
      op.dispose();
    }
  }

  @override
  Future<Iri> create(
    Graph graph, {
    Iri? baseIri,
    Duration? timeout,
    Map<String, String>? headers,
  }) {
    _checkOpen();
    final effectiveTimeout = _resolveTimeout(timeout);
    final mergedHeaders = mergeAndValidateHeaders(defaultHeaders, headers);
    if (graph.isEmpty) {
      throw ArgumentError.value(
        graph,
        'graph',
        'GraphStore.create requires a non-empty Graph under quad-store semantics.',
      );
    }
    if (baseIri != null) {
      validateMintBaseIri(baseIri);
    }
    return _executeCreate(
      graph: graph,
      mergedHeaders: mergedHeaders,
      effectiveTimeout: effectiveTimeout,
    );
  }

  Future<Iri> _executeCreate({
    required Graph graph,
    required CaseInsensitiveMap<String> mergedHeaders,
    required Duration? effectiveTimeout,
  }) async {
    final uri = _endpoint.storeUri;
    final targetLabel = formatRedactedEndpointTarget(uri);
    final payloadBytes = await _encodeGraphPayload(graph);
    final op = _createAbortableOp(
      method: 'POST',
      uri: uri,
      targetLabel: targetLabel,
      timeout: effectiveTimeout,
    );
    if (mergedHeaders.isNotEmpty) {
      op.request.headers.addAll(mergedHeaders);
    }
    op.request.headers['content-type'] = _buildWriteContentType(graph);
    op.request.bodyBytes = payloadBytes;

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        if (response.statusCode != 201) {
          streamConsumed = true;
          await _throwUnexpectedStatus(op, response, respHeaders, targetLabel);
        }

        final rawLocation = respHeaders['location']?.trim();
        if (rawLocation == null || rawLocation.isEmpty) {
          throw GraphStoreFormatException(
            method: 'POST',
            target: targetLabel,
            cause: '201 Created response missing Location header.',
          );
        }

        final parsedRef = IriReference.tryParseUriReference(rawLocation);
        if (parsedRef == null) {
          throw GraphStoreFormatException(
            method: 'POST',
            target: targetLabel,
            cause: 'Invalid RFC 3986 URI reference in Location header.',
          );
        }

        final resolved = _endpoint.storeBaseIri.resolve(parsedRef);
        if (!resolved.isAbsoluteIri ||
            resolved.hasUserInfo ||
            resolved == _endpoint.storeBaseIri) {
          throw GraphStoreFormatException(
            method: 'POST',
            target: targetLabel,
            cause:
                'Location header must resolve to a credential- and fragment-free '
                'named graph IRI distinct from storeIri.',
          );
        }

        streamConsumed = true;
        await _drainConfirmationStream(op, response.stream);
        return resolved;
      } finally {
        if (!streamConsumed) {
          discardStream(response.stream);
        }
      }
    } finally {
      op.dispose();
    }
  }

  @override
  Future<GraphDeleteOutcome> delete(
    GspGraphTarget target, {
    Duration? timeout,
    Map<String, String>? headers,
  }) {
    _checkOpen();
    final effectiveTimeout = _resolveTimeout(timeout);
    final mergedHeaders = mergeAndValidateHeaders(defaultHeaders, headers);
    final uri = _resolveTargetUri(target);
    return _executeDelete(
      target: target,
      uri: uri,
      mergedHeaders: mergedHeaders,
      effectiveTimeout: effectiveTimeout,
    );
  }

  Future<GraphDeleteOutcome> _executeDelete({
    required GspGraphTarget target,
    required Uri uri,
    required CaseInsensitiveMap<String> mergedHeaders,
    required Duration? effectiveTimeout,
  }) async {
    final targetLabel = formatRedactedEndpointTarget(uri);
    final op = _createAbortableOp(
      method: 'DELETE',
      uri: uri,
      targetLabel: targetLabel,
      timeout: effectiveTimeout,
    );
    if (mergedHeaders.isNotEmpty) {
      op.request.headers.addAll(mergedHeaders);
    }

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final code = response.statusCode;
        if (code == 200 || code == 202 || code == 204) {
          streamConsumed = true;
          await _drainConfirmationStream(op, response.stream);
          return GraphDeleteOutcome.deleted;
        }
        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        if (code == 404) {
          streamConsumed = true;
          if (target is GspDefaultGraphTarget) {
            await _throwUnexpectedStatus(
              op,
              response,
              respHeaders,
              targetLabel,
            );
          }
          await _drainConfirmationStream(op, response.stream);
          return GraphDeleteOutcome.notFound;
        }
        streamConsumed = true;
        await _throwUnexpectedStatus(op, response, respHeaders, targetLabel);
      } finally {
        if (!streamConsumed) {
          discardStream(response.stream);
        }
      }
    } finally {
      op.dispose();
    }
  }

  @override
  Future<void> close() async {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    if (closeInnerClient) {
      _client.close();
    }
  }

  Future<Uint8List> _encodeGraphPayload(Graph graph) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in writeCodec.encodeUtf8Stream(graph)) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  String _buildWriteContentType(Graph graph) {
    final profile = graph.minimumProfile;
    return profile == RdfVersionProfile.rdf11
        ? '${writeCodec.primaryMimeType}; charset=utf-8'
        : '${writeCodec.primaryMimeType}; charset=utf-8; version=${profile.label}';
  }

  Future<void> _drainConfirmationStream(
    HttpAbortableOperation op,
    Stream<List<int>> stream,
  ) async {
    await op.readStream(
      stream,
      maxBytes: _maxSuccessDrainBytes,
      throwOnOverflow: false,
      phaseDescription: 'draining GSP confirmation body',
    );
  }

  Future<Never> _throwUnexpectedStatus(
    HttpAbortableOperation op,
    http.StreamedResponse response,
    CaseInsensitiveMap<String> respHeaders,
    String targetLabel,
  ) async {
    final code = response.statusCode;
    final excerptBytes = await op.readStream(
      response.stream,
      maxBytes: _maxErrorExcerptBytes,
      throwOnOverflow: false,
      phaseDescription: 'reading GSP error response excerpt',
    );
    final excerpt = excerptBytes.isEmpty
        ? ''
        : const Utf8Decoder(allowMalformed: true).convert(excerptBytes);
    final location = (code >= 300 && code < 400)
        ? respHeaders['location']
        : null;
    final retryAfter = (code == 429 || code == 503)
        ? respHeaders['retry-after']
        : null;
    final allow = code == 405 ? respHeaders['allow'] : null;
    throw GraphStoreStatusException(
      statusCode: code,
      method: op.method,
      target: targetLabel,
      responseBody: excerpt,
      location: location,
      retryAfter: retryAfter,
      allow: allow,
    );
  }
}

String _excerptFromBytes(Uint8List bytes) {
  if (bytes.isEmpty) {
    return '';
  }
  final slice = bytes.length <= 1024
      ? bytes
      : Uint8List.sublistView(bytes, 0, 1024);
  return const Utf8Decoder(allowMalformed: true).convert(slice);
}
