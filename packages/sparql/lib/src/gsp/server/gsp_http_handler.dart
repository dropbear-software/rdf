import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http_parser/http_parser.dart' show CaseInsensitiveMap;
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show Graph, InMemoryGraph, RdfVersionProfile;

import '../../byte_budget_transformer.dart';
import '../../media/content_negotiation.dart';
import '../../media/rdf_graph_media_codec.dart';
import '../graph_store.dart';
import '../gsp_iri_coding.dart';
import '../gsp_target.dart';
import 'multipart_decoder.dart';

/// Immutable HTTP response produced by [GspHttpHandler.handle].
final class GspResponse {
  /// HTTP status code (e.g., `200`, `201`, `204`, `400`, `404`, `405`, `406`,
  /// `413`, `415`).
  final int statusCode;

  /// Unmodifiable case-insensitive HTTP headers serialized with lowercase
  /// canonical keys.
  final Map<String, String> headers;

  /// Outbound response body byte stream (empty on `HEAD`, `201`, `204`, and
  /// `4xx` responses).
  final Stream<List<int>> body;

  /// Creates an immutable [GspResponse].
  GspResponse({
    required this.statusCode,
    Map<String, String> headers = const <String, String>{},
    this.body = const Stream<List<int>>.empty(),
  }) : headers = UnmodifiableMapView<String, String>(
         CaseInsensitiveMap<String>.fromEntries(
           headers.entries.map(
             (e) => MapEntry<String, String>(e.key.toLowerCase(), e.value),
           ),
         ),
       );
}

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
  /// reconstruction, relative `baseIri` resolution, and `Location` headers.
  final Iri storeIri;

  /// Unmodifiable ordered list of supported [RdfGraphMediaCodec]s.
  final List<RdfGraphMediaCodec> codecs;

  /// Maximum inbound payload bytes accepted on `PUT` and `POST` (`413` on
  /// overflow).
  final int maxPayloadBytes;

  /// Maximum parts accepted per `POST multipart/form-data` request (`413` on
  /// overflow).
  final int maxMultipartParts;

  final ValidatedStoreEndpoint _endpoint;

  /// Creates a [GspHttpHandler] serving [store] at canonical [storeIri].
  ///
  /// Throws [ArgumentError] if [storeIri] is not a valid canonical HTTP/HTTPS
  /// endpoint IRI or if [codecs] is empty. Throws [RangeError] if
  /// `maxPayloadBytes <= 0` or `maxMultipartParts <= 0`.
  GspHttpHandler({
    required this.store,
    required this.storeIri,
    List<RdfGraphMediaCodec> codecs = RdfGraphMediaCodec.defaultCodecs,
    this.maxPayloadBytes = defaultMaxPayloadBytes,
    this.maxMultipartParts = defaultMaxMultipartParts,
  }) : _endpoint = validateStoreIri(storeIri),
       codecs = _validateCodecs(codecs) {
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
  Future<GspResponse> handle(
    String method,
    Uri requestUri,
    Map<String, String> headers,
    Stream<List<int>> body,
  ) async {
    var bodyConsumed = false;
    try {
      // 1. Path boundary check against canonical storePath / storePathPrefix.
      final reqPath = requestUri.path.isEmpty ? '/' : requestUri.path;
      final isExactStoreRoot = reqPath == _endpoint.storePath;
      final String? directRelPath;
      if (!isExactStoreRoot && reqPath.startsWith(_endpoint.storePathPrefix)) {
        final candidateRel = reqPath.substring(
          _endpoint.storePathPrefix.length,
        );
        directRelPath = candidateRel.isEmpty ? null : candidateRel;
      } else {
        directRelPath = null;
      }

      if (!isExactStoreRoot && directRelPath == null) {
        return GspResponse(statusCode: 404);
      }

      // 2. GSP §5.1 HTTP method precedence BEFORE query or fragment inspection.
      final isBareStoreRoot = isExactStoreRoot && !requestUri.hasQuery;
      if (!_isSupportedGspMethod(method)) {
        return GspResponse(
          statusCode: 405,
          headers: <String, String>{
            'allow': isBareStoreRoot ? 'POST' : 'GET, HEAD, PUT, POST, DELETE',
          },
        );
      }
      if (isBareStoreRoot && method != 'POST') {
        return GspResponse(
          statusCode: 405,
          headers: const <String, String>{'allow': 'POST'},
        );
      }

      // 3. Reject #fragment on all GSP requests.
      if (requestUri.hasFragment) {
        return GspResponse(statusCode: 400);
      }

      // 4. Resolve target graph (`null` on store-root POST) and payload baseIri.
      final GspGraphTarget? target;
      final Iri payloadBaseIri;
      if (isBareStoreRoot) {
        target = null;
        payloadBaseIri = storeIri;
      } else if (directRelPath != null) {
        if (requestUri.hasQuery) {
          return GspResponse(statusCode: 400);
        }
        final directIri = tryResolveDirectRelativePath(
          _endpoint,
          directRelPath,
        );
        if (directIri == null) {
          return GspResponse(statusCode: 400);
        }
        target = GspGraphTarget.named(directIri);
        payloadBaseIri = directIri;
      } else {
        final indirectTarget = tryResolveIndirectQuery(requestUri.query);
        if (indirectTarget == null) {
          return GspResponse(statusCode: 400);
        }
        target = indirectTarget;
        payloadBaseIri = switch (indirectTarget) {
          GspDefaultGraphTarget() => storeIri,
          GspNamedGraphTarget(:final iri) => iri,
        };
      }

      // 5. Dispatch by HTTP method.
      final reqHeaders = CaseInsensitiveMap<String>.from(headers);
      switch (method) {
        case 'GET':
          return await _handleGet(target!, reqHeaders['accept']);
        case 'HEAD':
          return await _handleHead(target!, reqHeaders['accept']);
        case 'DELETE':
          return await _handleDelete(target!);
        case 'PUT':
          return await _handlePut(
            target!,
            payloadBaseIri: payloadBaseIri,
            reqHeaders: reqHeaders,
            body: body,
            markConsumed: () => bodyConsumed = true,
          );
        case 'POST':
          return await _handlePost(
            target,
            payloadBaseIri: payloadBaseIri,
            reqHeaders: reqHeaders,
            body: body,
            markConsumed: () => bodyConsumed = true,
          );
        default:
          return GspResponse(statusCode: 405);
      }
    } finally {
      if (!bodyConsumed) {
        _discardStream(body);
      }
    }
  }

  Future<GspResponse> _handleGet(
    GspGraphTarget target,
    String? acceptHeader,
  ) async {
    if (negotiateOutboundCodec(acceptHeader, codecs, RdfVersionProfile.rdf11)
        is AcceptMalformed) {
      return GspResponse(statusCode: 400);
    }

    final graph = await store.get(target);
    if (graph == null) {
      return GspResponse(
        statusCode: 404,
        headers: const <String, String>{'vary': 'Accept'},
      );
    }

    return switch (negotiateOutboundCodec(
      acceptHeader,
      codecs,
      graph.minimumProfile,
    )) {
      AcceptMalformed() => GspResponse(statusCode: 400),
      AcceptNotAcceptable() => GspResponse(
        statusCode: 406,
        headers: const <String, String>{'vary': 'Accept'},
      ),
      AcceptMatched(:final codec, :final contentTypeHeader) => GspResponse(
        statusCode: 200,
        headers: <String, String>{
          'content-type': contentTypeHeader,
          'vary': 'Accept',
        },
        body: codec.encodeUtf8Stream(graph),
      ),
    };
  }

  Future<GspResponse> _handleHead(
    GspGraphTarget target,
    String? acceptHeader,
  ) async {
    if (negotiateOutboundCodec(acceptHeader, codecs, RdfVersionProfile.rdf11)
        is AcceptMalformed) {
      return GspResponse(statusCode: 400);
    }

    final headInfo = await store.head(target);
    if (headInfo == null) {
      return GspResponse(
        statusCode: 404,
        headers: const <String, String>{'vary': 'Accept'},
      );
    }

    return switch (negotiateOutboundCodec(
      acceptHeader,
      codecs,
      headInfo.minimumProfile,
    )) {
      AcceptMalformed() => GspResponse(statusCode: 400),
      AcceptNotAcceptable() => GspResponse(
        statusCode: 406,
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

  Future<GspResponse> _handleDelete(GspGraphTarget target) async {
    final outcome = await store.delete(target);
    return GspResponse(
      statusCode: outcome == GraphDeleteOutcome.deleted ? 204 : 404,
    );
  }

  Future<GspResponse> _handlePut(
    GspGraphTarget target, {
    required Iri payloadBaseIri,
    required Map<String, String> reqHeaders,
    required Stream<List<int>> body,
    required void Function() markConsumed,
  }) async {
    switch (inspectContentLength(
      reqHeaders['content-length'],
      maxPayloadBytes,
    )) {
      case ContentLengthAbsent() || ContentLengthOk():
        break;
      case ContentLengthMalformed():
        return GspResponse(statusCode: 400);
      case ContentLengthExceedsLimit():
        return GspResponse(statusCode: 413);
    }

    final ContentTypeMatched matched;
    switch (resolveInboundContentType(reqHeaders['content-type'], codecs)) {
      case final ContentTypeMatched m:
        matched = m;
      case ContentTypeMalformed():
        return GspResponse(statusCode: 400);
      case ContentTypeMissing() ||
          ContentTypeMultipart() ||
          ContentTypeUnsupported():
        return GspResponse(statusCode: 415);
    }

    markConsumed();
    final Uint8List bytes;
    try {
      bytes = await readBoundedBytes(body, maxPayloadBytes);
    } on ByteBudgetExceededException {
      return GspResponse(statusCode: 413);
    }

    final Graph staged;
    try {
      staged = _decodeSinglePayload(
        bytes: bytes,
        codec: matched.codec,
        pinnedVersion: matched.pinnedVersion,
        baseIri: payloadBaseIri,
      );
    } on GspHttpStatusException catch (e) {
      return GspResponse(statusCode: e.statusCode);
    }

    final outcome = await store.put(target, staged);
    return GspResponse(
      statusCode: outcome == GraphWriteOutcome.created ? 201 : 204,
    );
  }

  Future<GspResponse> _handlePost(
    GspGraphTarget? target, {
    required Iri payloadBaseIri,
    required Map<String, String> reqHeaders,
    required Stream<List<int>> body,
    required void Function() markConsumed,
  }) async {
    switch (inspectContentLength(
      reqHeaders['content-length'],
      maxPayloadBytes,
    )) {
      case ContentLengthAbsent() || ContentLengthOk():
        break;
      case ContentLengthMalformed():
        return GspResponse(statusCode: 400);
      case ContentLengthExceedsLimit():
        return GspResponse(statusCode: 413);
    }

    final ctRes = resolveInboundContentType(reqHeaders['content-type'], codecs);
    final Graph staged;

    switch (ctRes) {
      case ContentTypeMalformed():
        return GspResponse(statusCode: 400);
      case ContentTypeUnsupported():
        return GspResponse(statusCode: 415);
      case ContentTypeMultipart(:final boundary):
        if (boundary == null || !isValidRfc2046Boundary(boundary)) {
          return GspResponse(statusCode: 400);
        }
        markConsumed();
        final Uint8List bytes;
        try {
          bytes = await readBoundedBytes(body, maxPayloadBytes);
        } on ByteBudgetExceededException {
          return GspResponse(statusCode: 413);
        }
        try {
          staged = decodeMultipartBytes(
            bytes: bytes,
            boundary: boundary,
            codecs: codecs,
            maxMultipartParts: maxMultipartParts,
            baseIri: payloadBaseIri,
          );
        } on GspHttpStatusException catch (e) {
          return GspResponse(statusCode: e.statusCode);
        }
      case ContentTypeMissing():
        markConsumed();
        final Uint8List bytes;
        try {
          bytes = await readBoundedBytes(body, maxPayloadBytes);
        } on ByteBudgetExceededException {
          return GspResponse(statusCode: 413);
        }
        if (bytes.isEmpty) {
          return GspResponse(statusCode: 204);
        }
        return GspResponse(statusCode: 415);
      case ContentTypeMatched(:final codec, :final pinnedVersion):
        markConsumed();
        final Uint8List bytes;
        try {
          bytes = await readBoundedBytes(body, maxPayloadBytes);
        } on ByteBudgetExceededException {
          return GspResponse(statusCode: 413);
        }
        if (bytes.isEmpty) {
          return GspResponse(statusCode: 204);
        }
        try {
          staged = _decodeSinglePayload(
            bytes: bytes,
            codec: codec,
            pinnedVersion: pinnedVersion,
            baseIri: payloadBaseIri,
          );
        } on GspHttpStatusException catch (e) {
          return GspResponse(statusCode: e.statusCode);
        }
    }

    if (target == null) {
      if (staged.isEmpty) {
        return GspResponse(statusCode: 204);
      }
      final mintedIri = await store.create(staged);
      return GspResponse(
        statusCode: 201,
        headers: <String, String>{'location': mintedIri.toUriString()},
      );
    }

    final outcome = await store.merge(target, staged);
    return GspResponse(
      statusCode: outcome == GraphWriteOutcome.created ? 201 : 204,
    );
  }

  static Graph _decodeSinglePayload({
    required Uint8List bytes,
    required RdfGraphMediaCodec codec,
    required RdfVersionProfile? pinnedVersion,
    required Iri baseIri,
  }) {
    final String text;
    try {
      text = const Utf8Decoder(allowMalformed: false).convert(bytes);
    } on FormatException catch (e) {
      throw GspHttpStatusException(400, e.message);
    }

    final staged = InMemoryGraph();
    try {
      codec.decodeInto(text, staged, baseIri: baseIri);
    } on FormatException catch (e) {
      throw GspHttpStatusException(400, e.message);
    }

    if (pinnedVersion != null &&
        staged.minimumProfile.index > pinnedVersion.index) {
      throw GspHttpStatusException(
        400,
        'Payload requires RDF ${staged.minimumProfile.label}, exceeding '
        'Content-Type version=${pinnedVersion.label}.',
      );
    }

    return staged;
  }

  static bool _isSupportedGspMethod(String method) => switch (method) {
    'GET' || 'HEAD' || 'PUT' || 'POST' || 'DELETE' => true,
    _ => false,
  };

  static void _discardStream(Stream<List<int>> stream) {
    try {
      unawaited(stream.listen(null).cancel().catchError((Object _) {}));
    } on StateError {
      // Already listened.
    }
  }
}
