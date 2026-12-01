import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show CaseInsensitiveMap;
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show Graph, InMemoryGraph, RdfVersionProfile, UnmodifiableGraphView;

import '../../byte_budget_transformer.dart';
import '../../media/content_negotiation.dart';
import '../../media/rdf_graph_media_codec.dart';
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
final class GspHttpClient implements GraphStore {
  /// Default maximum inbound response body size (`16 MiB`).
  static const int defaultMaxResponseBytes = 16 * 1024 * 1024;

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
  /// aborting with [GraphStoreQuotaException].
  final int maxResponseBytes;

  /// Whether [close] closes the underlying `http.Client`.
  ///
  /// Defaults to `true` when [GspHttpClient] allocates its own internal
  /// `http.Client`, and `false` when a caller injects a shared `httpClient`.
  final bool closeInnerClient;

  final ValidatedStoreEndpoint _endpoint;
  final http.Client _client;
  final Map<String, String> _defaultHeaders;
  final String _acceptHeader;
  bool _isClosed = false;

  /// Creates a [GspHttpClient] anchored to canonical [storeIri].
  ///
  /// Throws [ArgumentError] if [storeIri] is not a valid canonical HTTP/HTTPS
  /// endpoint IRI or if [codecs] is empty. Throws [RangeError] if
  /// `maxResponseBytes <= 0`.
  GspHttpClient({
    required this.storeIri,
    http.Client? httpClient,
    bool? closeInnerClient,
    this.addressingMode = GspAddressingMode.indirect,
    List<RdfGraphMediaCodec> codecs = RdfGraphMediaCodec.defaultCodecs,
    RdfGraphMediaCodec? writeCodec,
    this.maxResponseBytes = defaultMaxResponseBytes,
    Map<String, String> defaultHeaders = const <String, String>{},
  }) : _endpoint = validateStoreIri(storeIri),
       codecs = _validateCodecs(codecs),
       writeCodec = writeCodec ?? _firstCodec(codecs),
       closeInnerClient = closeInnerClient ?? (httpClient == null),
       _client = httpClient ?? http.Client(),
       _defaultHeaders = Map<String, String>.unmodifiable(
         Map<String, String>.of(defaultHeaders),
       ),
       _acceptHeader = buildAcceptHeader(_validateCodecs(codecs)) {
    if (maxResponseBytes <= 0) {
      throw RangeError.value(
        maxResponseBytes,
        'maxResponseBytes',
        'maxResponseBytes must be greater than zero.',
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

  Uri _resolveTargetUri(GspGraphTarget target) => switch (addressingMode) {
    GspAddressingMode.indirect => buildIndirectTargetUri(_endpoint, target),
    GspAddressingMode.direct => switch (target) {
      GspDefaultGraphTarget() => buildIndirectTargetUri(_endpoint, target),
      final GspNamedGraphTarget named => buildDirectTargetUri(_endpoint, named),
    },
  };

  @override
  Future<Graph?> get(GspGraphTarget target) async {
    _checkOpen();
    final uri = _resolveTargetUri(target);
    final targetLabel = uri.toString();
    final request = _buildRequest('GET', uri)
      ..headers['accept'] = _acceptHeader;

    final response = await _sendRequest(request, targetLabel);
    var streamConsumed = false;
    try {
      final headers = CaseInsensitiveMap<String>.from(response.headers);
      if (response.statusCode == 404) {
        return null;
      }
      if (response.statusCode != 200) {
        streamConsumed = true;
        final excerpt = await _readBoundedErrorExcerpt(response.stream);
        throw GraphStoreStatusException(
          statusCode: response.statusCode,
          method: 'GET',
          target: targetLabel,
          responseBody: excerpt,
        );
      }

      final ctRes = resolveInboundContentType(headers['content-type'], codecs);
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

      switch (inspectContentLength(
        headers['content-length'],
        maxResponseBytes,
      )) {
        case ContentLengthAbsent() || ContentLengthOk():
          break;
        case ContentLengthMalformed():
          throw GraphStoreFormatException(
            method: 'GET',
            target: targetLabel,
            cause: 'Malformed Content-Length header on 200 OK response.',
          );
        case ContentLengthExceedsLimit(:final observed):
          throw GraphStoreQuotaException(
            limitName: 'maxResponseBytes',
            maxAllowed: maxResponseBytes,
            observed: observed,
            target: targetLabel,
          );
      }

      streamConsumed = true;
      final Uint8List bytes;
      try {
        bytes = await readBoundedBytes(response.stream, maxResponseBytes);
      } on ByteBudgetExceededException catch (e) {
        throw GraphStoreQuotaException(
          limitName: 'maxResponseBytes',
          maxAllowed: e.maxAllowed,
          observed: e.observed,
          target: targetLabel,
        );
      } on http.ClientException catch (e) {
        throw GraphStoreTransportException(
          method: 'GET',
          target: targetLabel,
          cause: e.message,
        );
      }

      final String decodedText;
      try {
        decodedText = const Utf8Decoder(allowMalformed: false).convert(bytes);
      } on FormatException catch (e) {
        throw GraphStoreFormatException(
          method: 'GET',
          target: targetLabel,
          cause: 'Invalid UTF-8 in response body: ${e.message}',
        );
      }

      final baseIri = switch (target) {
        GspDefaultGraphTarget() => storeIri,
        GspNamedGraphTarget(:final iri) => iri,
      };
      final staged = InMemoryGraph();
      try {
        matched.codec.decodeInto(decodedText, staged, baseIri: baseIri);
      } on FormatException catch (e) {
        throw GraphStoreFormatException(
          method: 'GET',
          target: targetLabel,
          cause: e.message,
        );
      }

      final pinned = matched.pinnedVersion;
      if (pinned != null && staged.minimumProfile.index > pinned.index) {
        throw GraphStoreFormatException(
          method: 'GET',
          target: targetLabel,
          cause:
              'Decoded graph requires RDF ${staged.minimumProfile.label}, '
              'exceeding Content-Type version=${pinned.label}.',
        );
      }

      return UnmodifiableGraphView(staged);
    } finally {
      if (!streamConsumed) {
        _discardStream(response.stream);
      }
    }
  }

  @override
  Future<GraphHeadInfo?> head(GspGraphTarget target) async {
    _checkOpen();
    final uri = _resolveTargetUri(target);
    final targetLabel = uri.toString();
    final request = _buildRequest('HEAD', uri)
      ..headers['accept'] = _acceptHeader;

    final response = await _sendRequest(request, targetLabel);
    var streamConsumed = false;
    try {
      final headers = CaseInsensitiveMap<String>.from(response.headers);
      if (response.statusCode == 404) {
        return null;
      }
      if (response.statusCode != 200) {
        streamConsumed = true;
        final excerpt = await _readBoundedErrorExcerpt(response.stream);
        throw GraphStoreStatusException(
          statusCode: response.statusCode,
          method: 'HEAD',
          target: targetLabel,
          responseBody: excerpt,
        );
      }

      final ctRes = resolveInboundContentType(headers['content-type'], codecs);
      return switch (ctRes) {
        ContentTypeMatched(:final pinnedVersion) => GraphHeadInfo(
          minimumProfile: pinnedVersion ?? RdfVersionProfile.rdf11,
        ),
        ContentTypeMissing() => throw GraphStoreFormatException(
          method: 'HEAD',
          target: targetLabel,
          cause: '200 OK HEAD response missing Content-Type header.',
        ),
        ContentTypeMalformed(:final detail) => throw GraphStoreFormatException(
          method: 'HEAD',
          target: targetLabel,
          cause: detail,
        ),
        ContentTypeMultipart() => throw GraphStoreFormatException(
          method: 'HEAD',
          target: targetLabel,
          cause: 'Unexpected multipart/form-data Content-Type on HEAD.',
        ),
        ContentTypeUnsupported(:final detail) =>
          throw GraphStoreFormatException(
            method: 'HEAD',
            target: targetLabel,
            cause: detail,
          ),
      };
    } finally {
      if (!streamConsumed) {
        _discardStream(response.stream);
      }
    }
  }

  @override
  Future<GraphWriteOutcome> put(GspGraphTarget target, Graph graph) =>
      _writeTargetGraph('PUT', target, graph);

  @override
  Future<GraphWriteOutcome> merge(GspGraphTarget target, Graph graph) =>
      _writeTargetGraph('POST', target, graph);

  Future<GraphWriteOutcome> _writeTargetGraph(
    String method,
    GspGraphTarget target,
    Graph graph,
  ) async {
    _checkOpen();
    final uri = _resolveTargetUri(target);
    final targetLabel = uri.toString();
    final payloadBytes = await _encodeGraphPayload(graph);
    final request = _buildRequest(method, uri)
      ..headers['content-type'] = _buildWriteContentType(graph)
      ..bodyBytes = payloadBytes;

    final response = await _sendRequest(request, targetLabel);
    var streamConsumed = false;
    try {
      final code = response.statusCode;
      if (code == 201) {
        return GraphWriteOutcome.created;
      }
      if (code == 200 || code == 202 || code == 204) {
        return GraphWriteOutcome.updated;
      }
      streamConsumed = true;
      final excerpt = await _readBoundedErrorExcerpt(response.stream);
      throw GraphStoreStatusException(
        statusCode: code,
        method: method,
        target: targetLabel,
        responseBody: excerpt,
      );
    } finally {
      if (!streamConsumed) {
        _discardStream(response.stream);
      }
    }
  }

  @override
  Future<Iri> create(Graph graph) async {
    _checkOpen();
    if (graph.isEmpty) {
      throw ArgumentError.value(
        graph,
        'graph',
        'GraphStore.create requires a non-empty Graph under quad-store semantics.',
      );
    }

    final uri = _endpoint.storeUri;
    final targetLabel = uri.toString();
    final payloadBytes = await _encodeGraphPayload(graph);
    final request = _buildRequest('POST', uri)
      ..headers['content-type'] = _buildWriteContentType(graph)
      ..bodyBytes = payloadBytes;

    final response = await _sendRequest(request, targetLabel);
    var streamConsumed = false;
    try {
      if (response.statusCode != 201) {
        streamConsumed = true;
        final excerpt = await _readBoundedErrorExcerpt(response.stream);
        throw GraphStoreStatusException(
          statusCode: response.statusCode,
          method: 'POST',
          target: targetLabel,
          responseBody: excerpt,
        );
      }

      final headers = CaseInsensitiveMap<String>.from(response.headers);
      final rawLocation = headers['location']?.trim();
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

      final resolved = storeIri.resolve(parsedRef);
      if (!resolved.isAbsoluteIri || resolved == storeIri) {
        throw GraphStoreFormatException(
          method: 'POST',
          target: targetLabel,
          cause:
              'Location header must resolve to a fragment-free named graph IRI '
              'distinct from storeIri.',
        );
      }
      return resolved;
    } finally {
      if (!streamConsumed) {
        _discardStream(response.stream);
      }
    }
  }

  @override
  Future<GraphDeleteOutcome> delete(GspGraphTarget target) async {
    _checkOpen();
    final uri = _resolveTargetUri(target);
    final targetLabel = uri.toString();
    final request = _buildRequest('DELETE', uri);

    final response = await _sendRequest(request, targetLabel);
    var streamConsumed = false;
    try {
      final code = response.statusCode;
      if (code == 200 || code == 202 || code == 204) {
        return GraphDeleteOutcome.deleted;
      }
      if (code == 404) {
        return GraphDeleteOutcome.notFound;
      }
      streamConsumed = true;
      final excerpt = await _readBoundedErrorExcerpt(response.stream);
      throw GraphStoreStatusException(
        statusCode: code,
        method: 'DELETE',
        target: targetLabel,
        responseBody: excerpt,
      );
    } finally {
      if (!streamConsumed) {
        _discardStream(response.stream);
      }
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

  http.Request _buildRequest(String method, Uri uri) {
    final req = http.Request(method, uri);
    if (_defaultHeaders.isNotEmpty) {
      req.headers.addAll(_defaultHeaders);
    }
    return req;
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

  Future<http.StreamedResponse> _sendRequest(
    http.Request request,
    String targetLabel,
  ) async {
    try {
      return await _client.send(request);
    } on http.ClientException catch (e) {
      throw GraphStoreTransportException(
        method: request.method,
        target: targetLabel,
        cause: e.message,
      );
    }
  }

  Future<String> _readBoundedErrorExcerpt(Stream<List<int>> stream) async {
    final builder = BytesBuilder(copy: false);
    final completer = Completer<void>();
    StreamSubscription<List<int>>? sub;
    sub = stream.listen(
      (chunk) {
        final remaining = _maxErrorExcerptBytes - builder.length;
        if (remaining > 0) {
          if (chunk.length <= remaining) {
            builder.add(chunk);
          } else {
            builder.add(chunk.sublist(0, remaining));
          }
        }
        if (builder.length >= _maxErrorExcerptBytes && !completer.isCompleted) {
          final active = sub;
          sub = null;
          if (active != null) {
            unawaited(active.cancel().catchError((Object _) {}));
          }
          completer.complete();
        }
      },
      onError: (Object _) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete();
        }
      },
      cancelOnError: true,
    );
    await completer.future;
    final bytes = builder.takeBytes();
    if (bytes.isEmpty) {
      return '';
    }
    return const Utf8Decoder(allowMalformed: true).convert(bytes);
  }

  static void _discardStream(Stream<List<int>> stream) {
    try {
      unawaited(stream.listen(null).cancel().catchError((Object _) {}));
    } on StateError {
      // Stream was already listened to.
    }
  }
}
