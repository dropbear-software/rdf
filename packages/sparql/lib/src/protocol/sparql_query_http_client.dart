import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show CaseInsensitiveMap;
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show Graph, InMemoryGraph, RdfVersionProfile, UnmodifiableGraphView;

import '../byte_budget_transformer.dart';
import '../http/http_transport_utils.dart';
import '../media/content_negotiation.dart';
import '../media/rdf_graph_media_codec.dart';
import '../results_json/sparql_json_results_codec.dart';
import 'sparql_dataset.dart';
import 'sparql_exception.dart';
import 'sparql_executor.dart';
import 'sparql_protocol_coding.dart';
import 'sparql_result.dart';

/// Outbound HTTP protocol binding mode used by [SparqlQueryHttpClient] (W3C
/// SPARQL 1.2 Protocol §2.2).
enum SparqlQueryTransportMode {
  /// Sends `GET` while the full encoded request URI stays `<= 2,048` bytes, and
  /// switches automatically to URL-encoded `POST`
  /// (`application/x-www-form-urlencoded`) above `2,048` bytes so oversized
  /// queries or dataset IRI lists neither hit `414 URI Too Long` nor trigger
  /// browser CORS `OPTIONS` preflights.
  auto,

  /// Always sends query and dataset parameters on the URL query string via HTTP
  /// `GET` (§2.2.1).
  get,

  /// Always sends `query`, optional `version`, and dataset parameters inside an
  /// `application/x-www-form-urlencoded` `POST` body while keeping static
  /// endpoint query parameters on the URL (§2.2.2).
  postUrlEncoded,

  /// Always sends the raw UTF-8 SPARQL query string in a `POST` body with
  /// `Content-Type: application/sparql-query` (plus `; version=<label>` when
  /// opt-in `version` is set) and dataset parameters on the URL (§2.2.3).
  postDirect,
}

/// Cross-runtime W3C SPARQL 1.2 Protocol HTTP query client implementing
/// [SparqlQueryExecutor] across the Dart VM, JavaScript (`dart2js`), and
/// WebAssembly (`dart2wasm`).
///
/// Key safety and bundle-size properties:
/// * **Uniform redirect blocking (`followRedirects = false`):** Rejects `3XX`
///   redirects on both `GET` and `POST` so `POST` queries are never rewritten
///   into bodyless `GET` requests returning Service Description graphs and
///   `CONSTRUCT` relative IRIs never resolve against a stale pre-redirect base
///   IRI.
/// * **Graph-parser dead-code elimination:** Passing `graphCodecs: const []`
///   allows `SELECT`/`ASK`-only web applications to tree-shake `TurtleDecoder`
///   and `NTriplesDecoder` under `dart compile js -O1` / `dart compile wasm`
///   (throwing [StateError] synchronously if [construct] or [describe] is
///   called).
/// * **Abortable deadlines & byte caps:** Uses `http.AbortableRequest` under a
///   request-scoped timer ([requestTimeout] / per-call `timeout`) and caps
///   `200 OK` bodies at [maxResponseBytes] (`16 MiB` default).
final class SparqlQueryHttpClient implements SparqlQueryExecutor {
  /// Default maximum inbound `200 OK` response body size (`16 MiB`).
  static const int defaultMaxResponseBytes = 16 * 1024 * 1024;

  static const int _maxErrorExcerptBytes = 1024;

  /// Validated HTTP/HTTPS query endpoint [Iri] (preserving any non-reserved
  /// base query parameters).
  final Iri endpointIri;

  /// Default HTTP binding mode ([SparqlQueryTransportMode.auto] by default).
  final SparqlQueryTransportMode transportMode;

  /// Unmodifiable ordered list of RDF graph codecs used for `CONSTRUCT`,
  /// `DESCRIBE`, and graph-returning `query` calls (may be empty for
  /// `SELECT`/`ASK`-only bundles).
  final List<RdfGraphMediaCodec> graphCodecs;

  /// Codec used to decode `.srj` (`application/sparql-results+json`) payloads.
  final SparqlJsonResultsCodec resultsCodec;

  /// Optional opt-in SPARQL/RDF version profile (`null` by default for maximum
  /// interoperability with SPARQL 1.1 endpoints per §2.1).
  final RdfVersionProfile? version;

  /// Maximum bytes permitted on inbound `200 OK` responses (`> 0`).
  final int maxResponseBytes;

  /// Optional default deadline spanning header send and response body reads
  /// (`> Duration.zero` when non-null).
  final Duration? requestTimeout;

  /// Unmodifiable validated default HTTP headers sent with every request
  /// (overridable per call; protocol-owned `Accept` and `Content-Type` always
  /// win).
  final Map<String, String> defaultHeaders;

  /// Whether [close] closes the underlying `http.Client`.
  ///
  /// Defaults to `true` when [SparqlQueryHttpClient] allocates its own internal
  /// `http.Client`, and `false` when a caller injects a shared `httpClient`.
  final bool closeInnerClient;

  final ValidatedProtocolEndpoint _endpoint;
  final http.Client _client;
  final String _resultsOnlyAcceptHeader;
  final String? _graphsOnlyAcceptHeader;
  final String _combinedQueryAcceptHeader;
  bool _isClosed = false;

  /// Creates a [SparqlQueryHttpClient] targeting [endpointIri].
  ///
  /// Note on web tree-shaking: [RdfGraphMediaCodec.defaultCodecs] is referenced
  /// solely as the default value of [graphCodecs] so callers passing
  /// `graphCodecs: const []` retain zero references to `TurtleDecoder` or
  /// `NTriplesDecoder`.
  ///
  /// Throws [ArgumentError] if [endpointIri] is invalid, contains reserved
  /// SPARQL Protocol query keys, or if [defaultHeaders] fails RFC 9110 header
  /// validation. Throws [RangeError] if `maxResponseBytes <= 0` or
  /// `requestTimeout <= Duration.zero`.
  SparqlQueryHttpClient({
    required this.endpointIri,
    http.Client? httpClient,
    bool? closeInnerClient,
    this.transportMode = SparqlQueryTransportMode.auto,
    List<RdfGraphMediaCodec> graphCodecs = RdfGraphMediaCodec.defaultCodecs,
    this.resultsCodec = sparqlJsonResults,
    this.version,
    this.maxResponseBytes = defaultMaxResponseBytes,
    this.requestTimeout,
    Map<String, String> defaultHeaders = const <String, String>{},
  }) : _endpoint = validateProtocolEndpointIri(endpointIri),
       graphCodecs = graphCodecs.isEmpty
           ? const <RdfGraphMediaCodec>[]
           : List<RdfGraphMediaCodec>.unmodifiable(graphCodecs),
       closeInnerClient = closeInnerClient ?? (httpClient == null),
       _client = httpClient ?? http.Client(),
       defaultHeaders = _freezeValidatedHeaders(defaultHeaders),
       _resultsOnlyAcceptHeader = buildQueryAcceptHeader(
         graphCodecs: const <RdfGraphMediaCodec>[],
         acceptResultsJson: true,
         acceptGraphs: false,
       ),
       _graphsOnlyAcceptHeader = graphCodecs.isEmpty
           ? null
           : buildQueryAcceptHeader(
               graphCodecs: graphCodecs,
               acceptResultsJson: false,
               acceptGraphs: true,
             ),
       _combinedQueryAcceptHeader = buildQueryAcceptHeader(
         graphCodecs: graphCodecs,
         acceptResultsJson: true,
         acceptGraphs: true,
       ) {
    if (maxResponseBytes <= 0) {
      throw RangeError.value(
        maxResponseBytes,
        'maxResponseBytes',
        'maxResponseBytes must be greater than zero.',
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

  static Map<String, String> _freezeValidatedHeaders(
    Map<String, String> headers,
  ) {
    if (headers.isEmpty) {
      return const <String, String>{};
    }
    validateHttpHeaders(headers, 'defaultHeaders');
    return UnmodifiableMapView<String, String>(Map<String, String>.of(headers));
  }

  // Note: Public query methods (`select`, `ask`, `construct`, `describe`,
  // `query`) are intentionally non-`async` outer wrappers so synchronous
  // contract checks (`_checkOpen()`, `graphCodecs.isEmpty`, surrogate checks,
  // header validation, and `timeout <= Duration.zero`) throw synchronously at
  // the call site rather than returning a rejected Future.

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Map<String, String>? headers,
    Duration? timeout,
    SparqlQueryTransportMode? transportMode,
  }) {
    final prep = _prepareCall(
      query: query,
      headers: headers,
      timeout: timeout,
      transportMode: transportMode,
      requireGraphCodecs: false,
    );
    return _executeTabularOrAsk<SparqlSelectResults>(
      query: query,
      dataset: dataset,
      prep: prep,
      expectedForm: 'SELECT',
      extract: (doc, method) => switch (doc) {
        final SparqlSelectResults sel => sel,
        SparqlAskResult() => throw SparqlUnexpectedResultException(
          method: method,
          expectedForm: 'SELECT',
          actualKind: 'SparqlAskResult',
          target: _endpoint.redactedTarget,
          cause:
              'Expected SELECT variable bindings in .srj response, '
              'but received an ASK boolean document.',
        ),
      },
    );
  }

  @override
  Future<bool> ask(
    String query, {
    SparqlQueryDataset? dataset,
    Map<String, String>? headers,
    Duration? timeout,
    SparqlQueryTransportMode? transportMode,
  }) {
    final prep = _prepareCall(
      query: query,
      headers: headers,
      timeout: timeout,
      transportMode: transportMode,
      requireGraphCodecs: false,
    );
    return _executeTabularOrAsk<bool>(
      query: query,
      dataset: dataset,
      prep: prep,
      expectedForm: 'ASK',
      extract: (doc, method) => switch (doc) {
        SparqlAskResult(:final value) => value,
        SparqlSelectResults() => throw SparqlUnexpectedResultException(
          method: method,
          expectedForm: 'ASK',
          actualKind: 'SparqlSelectResults',
          target: _endpoint.redactedTarget,
          cause:
              'Expected ASK boolean in .srj response, '
              'but received SELECT variable bindings.',
        ),
      },
    );
  }

  @override
  Future<Graph> construct(
    String query, {
    SparqlQueryDataset? dataset,
    Map<String, String>? headers,
    Duration? timeout,
    SparqlQueryTransportMode? transportMode,
  }) {
    final prep = _prepareCall(
      query: query,
      headers: headers,
      timeout: timeout,
      transportMode: transportMode,
      requireGraphCodecs: true,
    );
    return _executeGraphForm(
      query: query,
      dataset: dataset,
      prep: prep,
      expectedForm: 'CONSTRUCT',
    );
  }

  @override
  Future<Graph> describe(
    String query, {
    SparqlQueryDataset? dataset,
    Map<String, String>? headers,
    Duration? timeout,
    SparqlQueryTransportMode? transportMode,
  }) {
    final prep = _prepareCall(
      query: query,
      headers: headers,
      timeout: timeout,
      transportMode: transportMode,
      requireGraphCodecs: true,
    );
    return _executeGraphForm(
      query: query,
      dataset: dataset,
      prep: prep,
      expectedForm: 'DESCRIBE',
    );
  }

  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Map<String, String>? headers,
    Duration? timeout,
    SparqlQueryTransportMode? transportMode,
  }) {
    final prep = _prepareCall(
      query: query,
      headers: headers,
      timeout: timeout,
      transportMode: transportMode,
      requireGraphCodecs: false,
    );
    return _executeGenericQuery(query: query, dataset: dataset, prep: prep);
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

  _PreparedQueryCall _prepareCall({
    required String query,
    required Map<String, String>? headers,
    required Duration? timeout,
    required SparqlQueryTransportMode? transportMode,
    required bool requireGraphCodecs,
  }) {
    if (_isClosed) {
      throw StateError('SparqlQueryHttpClient has already been closed.');
    }
    if (requireGraphCodecs && graphCodecs.isEmpty) {
      throw StateError(
        'Cannot execute CONSTRUCT or DESCRIBE queries when graphCodecs is '
        'empty; supply at least one RdfGraphMediaCodec (for example, '
        'RdfGraphMediaCodec.defaultCodecs).',
      );
    }
    validateSparqlOperationText(query, 'query');
    final mergedHeaders = mergeAndValidateHeaders(defaultHeaders, headers);
    if (timeout != null && timeout <= Duration.zero) {
      throw RangeError.value(
        timeout.inMicroseconds,
        'timeout',
        'Per-call timeout must be greater than Duration.zero.',
      );
    }
    return _PreparedQueryCall(
      mergedHeaders: mergedHeaders,
      effectiveTimeout: timeout ?? requestTimeout,
      effectiveMode: transportMode ?? this.transportMode,
    );
  }

  EncodedProtocolRequest _encodeRequest(
    String query,
    SparqlQueryDataset? dataset,
    SparqlQueryTransportMode mode,
  ) => encodeQueryProtocolRequest(
    endpoint: _endpoint,
    query: query,
    dataset: dataset,
    version: version,
    isAuto: mode == SparqlQueryTransportMode.auto,
    isGet: mode == SparqlQueryTransportMode.get,
    isPostUrlEncoded: mode == SparqlQueryTransportMode.postUrlEncoded,
  );

  void _populateRequest(
    http.AbortableRequest request,
    EncodedProtocolRequest encoded,
    CaseInsensitiveMap<String> mergedCallerHeaders,
    String acceptHeader,
  ) {
    if (mergedCallerHeaders.isNotEmpty) {
      request.headers.addAll(mergedCallerHeaders);
    }
    // Protocol-owned Accept and Content-Type always override caller headers,
    // and Content-Type is assigned BEFORE bodyBytes so package:http never
    // mutates Content-Type (e.g., avoiding `; charset=utf-8` on form POSTs).
    request.headers['accept'] = acceptHeader;
    final contentType = encoded.contentType;
    if (contentType != null) {
      request.headers['content-type'] = contentType;
    }
    final bodyBytes = encoded.bodyBytes;
    if (bodyBytes != null) {
      request.bodyBytes = bodyBytes;
    }
  }

  /// Executes `select()` or `ask()`, enforcing `.srj` `Content-Type` and
  /// mapping cross-family RDF graph media types (even when `graphCodecs` is
  /// empty) to [SparqlUnexpectedResultException].
  Future<T> _executeTabularOrAsk<T>({
    required String query,
    required SparqlQueryDataset? dataset,
    required _PreparedQueryCall prep,
    required String expectedForm,
    required T Function(SparqlResultsDocument doc, String method) extract,
  }) async {
    final encoded = _encodeRequest(query, dataset, prep.effectiveMode);
    final op = SparqlAbortableOperation(
      method: encoded.method,
      uri: encoded.uri,
      redactedTarget: _endpoint.redactedTarget,
      timeout: prep.effectiveTimeout,
    );
    _populateRequest(
      op.request,
      encoded,
      prep.mergedHeaders,
      _resultsOnlyAcceptHeader,
    );

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        if (response.statusCode != 200) {
          streamConsumed = true;
          await _throwNon200Status(op, response, respHeaders);
        }

        await _verify200ContentLength(op, response, respHeaders, () {
          streamConsumed = true;
        });

        final jsonCt = validateInboundJsonResultsContentType(
          respHeaders['content-type'],
        );
        switch (jsonCt) {
          case JsonContentTypeValid():
            break;
          case JsonContentTypeInvalid(:final reason):
            streamConsumed = true;
            final excerpt = await _readErrorExcerpt(op, response.stream);
            throw SparqlFormatException(
              method: encoded.method,
              target: _endpoint.redactedTarget,
              cause: reason,
              responseBody: excerpt,
            );
          case JsonContentTypeOtherMime(:final mimeType):
            if (_isRdfGraphMediaType(mimeType)) {
              throw SparqlUnexpectedResultException(
                method: encoded.method,
                expectedForm: expectedForm,
                actualKind: mimeType,
                target: _endpoint.redactedTarget,
                cause:
                    'Received RDF graph media type "$mimeType" when expecting '
                    '$expectedForm results.',
              );
            }
            streamConsumed = true;
            final excerpt = await _readErrorExcerpt(op, response.stream);
            throw SparqlFormatException(
              method: encoded.method,
              target: _endpoint.redactedTarget,
              cause: 'Unsupported Content-Type "$mimeType" for $expectedForm.',
              responseBody: excerpt,
            );
        }

        streamConsumed = true;
        final bytes = await op.readStream(
          response.stream,
          maxBytes: maxResponseBytes,
          throwOnOverflow: true,
          phaseDescription: 'reading SPARQL $expectedForm response body',
        );
        final doc = _decodeSrjBytes(bytes, encoded.method);
        return extract(doc, encoded.method);
      } finally {
        if (!streamConsumed) {
          discardStream(response.stream);
        }
      }
    } finally {
      op.dispose();
    }
  }

  /// Executes `construct()` or `describe()`, enabling `additionalMimeTypes`
  /// (`text/plain` N-Triples fallback), resolving relative IRIs against the
  /// credential- and query-stripped `_endpoint.endpointBaseIri`, and mapping
  /// cross-family SPARQL tabular/boolean media types to
  /// [SparqlUnexpectedResultException].
  Future<Graph> _executeGraphForm({
    required String query,
    required SparqlQueryDataset? dataset,
    required _PreparedQueryCall prep,
    required String expectedForm,
  }) async {
    final encoded = _encodeRequest(query, dataset, prep.effectiveMode);
    final op = SparqlAbortableOperation(
      method: encoded.method,
      uri: encoded.uri,
      redactedTarget: _endpoint.redactedTarget,
      timeout: prep.effectiveTimeout,
    );
    _populateRequest(
      op.request,
      encoded,
      prep.mergedHeaders,
      _graphsOnlyAcceptHeader!,
    );

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        if (response.statusCode != 200) {
          streamConsumed = true;
          await _throwNon200Status(op, response, respHeaders);
        }

        await _verify200ContentLength(op, response, respHeaders, () {
          streamConsumed = true;
        });

        final ctRes = resolveInboundContentType(
          respHeaders['content-type'],
          graphCodecs,
          allowAdditionalMimeTypes: true,
        );
        final ContentTypeMatched matched;
        switch (ctRes) {
          case final ContentTypeMatched m:
            matched = m;
          case ContentTypeUnsupported(:final mimeType)
              when mimeType != null &&
                  kW3cSparqlResultsMimeTypes.contains(mimeType):
            throw SparqlUnexpectedResultException(
              method: encoded.method,
              expectedForm: expectedForm,
              actualKind: mimeType,
              target: _endpoint.redactedTarget,
              cause:
                  'Received SPARQL tabular/boolean media type "$mimeType" when '
                  'expecting an RDF graph for $expectedForm.',
            );
          case ContentTypeMissing():
            streamConsumed = true;
            final excerpt = await _readErrorExcerpt(op, response.stream);
            throw SparqlFormatException(
              method: encoded.method,
              target: _endpoint.redactedTarget,
              cause: '200 OK response missing Content-Type header.',
              responseBody: excerpt,
            );
          case ContentTypeMalformed(:final detail):
            streamConsumed = true;
            final excerpt = await _readErrorExcerpt(op, response.stream);
            throw SparqlFormatException(
              method: encoded.method,
              target: _endpoint.redactedTarget,
              cause: detail,
              responseBody: excerpt,
            );
          case ContentTypeMultipart():
            streamConsumed = true;
            final excerpt = await _readErrorExcerpt(op, response.stream);
            throw SparqlFormatException(
              method: encoded.method,
              target: _endpoint.redactedTarget,
              cause:
                  'Unexpected multipart/form-data Content-Type on $expectedForm.',
              responseBody: excerpt,
            );
          case ContentTypeUnsupported(:final detail):
            streamConsumed = true;
            final excerpt = await _readErrorExcerpt(op, response.stream);
            throw SparqlFormatException(
              method: encoded.method,
              target: _endpoint.redactedTarget,
              cause: detail,
              responseBody: excerpt,
            );
        }

        streamConsumed = true;
        final bytes = await op.readStream(
          response.stream,
          maxBytes: maxResponseBytes,
          throwOnOverflow: true,
          phaseDescription: 'reading SPARQL $expectedForm graph body',
        );
        return _decodeGraphBytes(bytes, matched, encoded.method);
      } finally {
        if (!streamConsumed) {
          discardStream(response.stream);
        }
      }
    } finally {
      op.dispose();
    }
  }

  /// Executes generic `query()`, dispatching between `.srj` and configured
  /// [graphCodecs] based on the response `Content-Type` while keeping
  /// `allowAdditionalMimeTypes: false` so ambiguous `text/plain` error payloads
  /// are never misparsed as N-Triples.
  Future<SparqlQueryResult> _executeGenericQuery({
    required String query,
    required SparqlQueryDataset? dataset,
    required _PreparedQueryCall prep,
  }) async {
    final encoded = _encodeRequest(query, dataset, prep.effectiveMode);
    final op = SparqlAbortableOperation(
      method: encoded.method,
      uri: encoded.uri,
      redactedTarget: _endpoint.redactedTarget,
      timeout: prep.effectiveTimeout,
    );
    _populateRequest(
      op.request,
      encoded,
      prep.mergedHeaders,
      _combinedQueryAcceptHeader,
    );

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        if (response.statusCode != 200) {
          streamConsumed = true;
          await _throwNon200Status(op, response, respHeaders);
        }

        await _verify200ContentLength(op, response, respHeaders, () {
          streamConsumed = true;
        });

        final rawContentType = respHeaders['content-type'];
        final jsonCt = validateInboundJsonResultsContentType(rawContentType);
        switch (jsonCt) {
          case JsonContentTypeValid():
            streamConsumed = true;
            final bytes = await op.readStream(
              response.stream,
              maxBytes: maxResponseBytes,
              throwOnOverflow: true,
              phaseDescription: 'reading SPARQL query results body',
            );
            return _decodeSrjBytes(bytes, encoded.method);

          case JsonContentTypeInvalid(:final reason):
            streamConsumed = true;
            final excerpt = await _readErrorExcerpt(op, response.stream);
            throw SparqlFormatException(
              method: encoded.method,
              target: _endpoint.redactedTarget,
              cause: reason,
              responseBody: excerpt,
            );

          case JsonContentTypeOtherMime(:final mimeType):
            if (graphCodecs.isNotEmpty) {
              final graphCt = resolveInboundContentType(
                rawContentType,
                graphCodecs,
                allowAdditionalMimeTypes: false,
              );
              if (graphCt case final ContentTypeMatched matched) {
                streamConsumed = true;
                final bytes = await op.readStream(
                  response.stream,
                  maxBytes: maxResponseBytes,
                  throwOnOverflow: true,
                  phaseDescription: 'reading SPARQL graph query body',
                );
                final graph = _decodeGraphBytes(bytes, matched, encoded.method);
                return SparqlGraphResult(graph);
              }
            }
            streamConsumed = true;
            final excerpt = await _readErrorExcerpt(op, response.stream);
            throw SparqlFormatException(
              method: encoded.method,
              target: _endpoint.redactedTarget,
              cause: 'Unsupported Content-Type "$mimeType" on query().',
              responseBody: excerpt,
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

  bool _isRdfGraphMediaType(String mimeType) {
    if (kW3cRdfGraphMimeTypes.contains(mimeType)) {
      return true;
    }
    for (final codec in graphCodecs) {
      if (codec.primaryMimeType == mimeType) {
        return true;
      }
    }
    return false;
  }

  Future<void> _verify200ContentLength(
    SparqlAbortableOperation op,
    http.StreamedResponse response,
    CaseInsensitiveMap<String> respHeaders,
    void Function() markConsumed,
  ) async {
    switch (inspectContentLength(
      respHeaders['content-length'],
      maxResponseBytes,
    )) {
      case ContentLengthAbsent() || ContentLengthOk():
        return;
      case ContentLengthExceedsLimit(:final observed):
        throw SparqlQuotaException(
          limitName: 'maxResponseBytes',
          maxAllowed: maxResponseBytes,
          observed: observed,
          target: _endpoint.redactedTarget,
        );
      case ContentLengthMalformed():
        markConsumed();
        final excerpt = await _readErrorExcerpt(op, response.stream);
        throw SparqlFormatException(
          method: op.method,
          target: _endpoint.redactedTarget,
          cause: 'Malformed Content-Length header on 200 OK response.',
          responseBody: excerpt,
        );
    }
  }

  Future<Never> _throwNon200Status(
    SparqlAbortableOperation op,
    http.StreamedResponse response,
    CaseInsensitiveMap<String> respHeaders,
  ) async {
    final code = response.statusCode;
    final excerpt = await _readErrorExcerpt(op, response.stream);
    final location = (code >= 300 && code < 400)
        ? formatRedactedLocationHeader(respHeaders['location'])
        : null;
    final retryAfter = (code == 429 || code == 503)
        ? _trimNonEmpty(respHeaders['retry-after'])
        : null;
    throw SparqlStatusException(
      statusCode: code,
      method: op.method,
      target: _endpoint.redactedTarget,
      responseBody: excerpt,
      location: location,
      retryAfter: retryAfter,
    );
  }

  Future<String> _readErrorExcerpt(
    SparqlAbortableOperation op,
    Stream<List<int>> stream,
  ) async {
    final bytes = await op.readStream(
      stream,
      maxBytes: _maxErrorExcerptBytes,
      throwOnOverflow: false,
      phaseDescription: 'reading HTTP error response excerpt',
    );
    if (bytes.isEmpty) {
      return '';
    }
    return const Utf8Decoder(allowMalformed: true).convert(bytes);
  }

  SparqlResultsDocument _decodeSrjBytes(Uint8List bytes, String method) {
    try {
      return resultsCodec.decodeUtf8(bytes);
    } on FormatException catch (e) {
      throw SparqlFormatException(
        method: method,
        target: _endpoint.redactedTarget,
        cause: e.message,
        responseBody: _excerptFromBytes(bytes),
      );
    }
  }

  Graph _decodeGraphBytes(
    Uint8List bytes,
    ContentTypeMatched matched,
    String method,
  ) {
    final String decodedText;
    try {
      decodedText = const Utf8Decoder(allowMalformed: false).convert(bytes);
    } on FormatException catch (e) {
      throw SparqlFormatException(
        method: method,
        target: _endpoint.redactedTarget,
        cause: 'Invalid UTF-8 in RDF graph response: ${e.message}',
        responseBody: _excerptFromBytes(bytes),
      );
    }

    final staged = InMemoryGraph();
    try {
      matched.codec.decodeInto(
        decodedText,
        staged,
        baseIri: _endpoint.endpointBaseIri,
      );
    } on FormatException catch (e) {
      throw SparqlFormatException(
        method: method,
        target: _endpoint.redactedTarget,
        cause: e.message,
        responseBody: _excerptFromBytes(bytes),
      );
    }

    final pinned = matched.pinnedVersion;
    if (pinned != null && staged.minimumProfile.index > pinned.index) {
      throw SparqlFormatException(
        method: method,
        target: _endpoint.redactedTarget,
        cause:
            'Decoded graph requires RDF ${staged.minimumProfile.label}, '
            'exceeding Content-Type version=${pinned.label}.',
        responseBody: _excerptFromBytes(bytes),
      );
    }

    return UnmodifiableGraphView(staged);
  }
}

final class _PreparedQueryCall {
  final CaseInsensitiveMap<String> mergedHeaders;
  final Duration? effectiveTimeout;
  final SparqlQueryTransportMode effectiveMode;

  const _PreparedQueryCall({
    required this.mergedHeaders,
    required this.effectiveTimeout,
    required this.effectiveMode,
  });
}

String? _trimNonEmpty(String? raw) {
  if (raw == null) {
    return null;
  }
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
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
