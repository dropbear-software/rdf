import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show CaseInsensitiveMap;
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show RdfVersionProfile;

import '../http/http_transport_utils.dart';
import 'sparql_dataset.dart';
import 'sparql_exception.dart';
import 'sparql_executor.dart';
import 'sparql_protocol_coding.dart';

/// Outbound HTTP protocol binding mode used by [SparqlUpdateHttpClient] (W3C
/// SPARQL 1.2 Protocol §2.3).
enum SparqlUpdateTransportMode {
  /// Sends direct `POST` (`Content-Type: application/sparql-update`) whenever
  /// `dataset` is empty or the candidate URL carrying `using-graph-uri` /
  /// `using-named-graph-uri` stays `<= 2,048` bytes, and switches automatically
  /// to URL-encoded `POST` (`application/x-www-form-urlencoded`) when a
  /// non-empty `dataset` pushes the URL past `2,048` bytes.
  auto,

  /// Always sends the raw UTF-8 SPARQL update string in a `POST` body with
  /// `Content-Type: application/sparql-update` (plus `; version=<label>` when
  /// opt-in `version` is set) and `using-*` dataset parameters on the URL
  /// (§2.3.2).
  postDirect,

  /// Always sends `update`, optional `version`, and `using-*` dataset
  /// parameters inside an `application/x-www-form-urlencoded` `POST` body while
  /// keeping static endpoint query parameters on the URL (§2.3.1).
  postUrlEncoded,
}

/// Cross-runtime W3C SPARQL 1.2 Protocol HTTP update client implementing
/// [SparqlUpdateExecutor] across the Dart VM, JavaScript (`dart2js`), and
/// WebAssembly (`dart2wasm`).
///
/// Key safety and connection-reuse properties:
/// * **Silent write-loss prevention (`followRedirects = false`):** Standard HTTP
///   `301`/`302`/`303` redirects rewrite `POST` requests into bodyless `GET`
///   requests, which return `200 OK` Service Description pages on triple stores
///   such as Fuseki, GraphDB, and Blazegraph—masquerading as `2XX` update
///   success while silently dropping mutations. Blocking redirects uniformly
///   surfaces [SparqlStatusException] (with query-stripped `location`) or
///   [SparqlTransportException] (on browser `fetch` `redirect: 'error'`).
/// * **`4 KiB` keep-alive confirmation draining:** Drains up to `4,096` bytes on
///   `2XX` responses within the active deadline so short confirmation bodies
///   (e.g., Fuseki's `"Update succeeded\n"`) complete cleanly and preserve
///   `dart:io` keep-alive sockets without reading unbounded payloads.
final class SparqlUpdateHttpClient implements SparqlUpdateExecutor {
  static const int _maxSuccessDrainBytes = 4096;
  static const int _maxErrorExcerptBytes = 1024;

  /// Validated HTTP/HTTPS update endpoint [Iri] (preserving any non-reserved
  /// base query parameters).
  final Iri endpointIri;

  /// Default HTTP binding mode ([SparqlUpdateTransportMode.auto] by default).
  final SparqlUpdateTransportMode transportMode;

  /// Optional opt-in SPARQL/RDF version profile (`null` by default per §2.1).
  final RdfVersionProfile? version;

  /// Optional default deadline spanning header send and `2XX` confirmation
  /// draining (`> Duration.zero` when non-null).
  final Duration? requestTimeout;

  /// Unmodifiable validated default HTTP headers sent with every request
  /// (overridable per call; protocol-owned `Content-Type` always wins).
  final Map<String, String> defaultHeaders;

  /// Whether [close] closes the underlying `http.Client`.
  ///
  /// Defaults to `true` when [SparqlUpdateHttpClient] allocates its own internal
  /// `http.Client`, and `false` when a caller injects a shared `httpClient`.
  final bool closeInnerClient;

  final ValidatedProtocolEndpoint _endpoint;
  final http.Client _client;
  bool _isClosed = false;

  /// Creates a [SparqlUpdateHttpClient] targeting [endpointIri].
  ///
  /// Throws [ArgumentError] if [endpointIri] is invalid, contains reserved
  /// SPARQL Protocol query keys, or if [defaultHeaders] fails RFC 9110 header
  /// validation. Throws [RangeError] if `requestTimeout <= Duration.zero`.
  SparqlUpdateHttpClient({
    required this.endpointIri,
    http.Client? httpClient,
    bool? closeInnerClient,
    this.transportMode = SparqlUpdateTransportMode.auto,
    this.version,
    this.requestTimeout,
    Map<String, String> defaultHeaders = const <String, String>{},
  }) : _endpoint = validateProtocolEndpointIri(endpointIri),
       closeInnerClient = closeInnerClient ?? (httpClient == null),
       _client = httpClient ?? http.Client(),
       defaultHeaders = _freezeValidatedHeaders(defaultHeaders) {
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

  // Intentionally non-`async` outer wrapper so `_isClosed`, surrogate, header,
  // and `timeout <= Duration.zero` checks throw synchronously at call time.
  @override
  Future<void> update(
    String update, {
    SparqlUpdateDataset? dataset,
    Map<String, String>? headers,
    Duration? timeout,
    SparqlUpdateTransportMode? transportMode,
  }) {
    if (_isClosed) {
      throw StateError('SparqlUpdateHttpClient has already been closed.');
    }
    validateSparqlOperationText(update, 'update');
    final mergedHeaders = mergeAndValidateHeaders(defaultHeaders, headers);
    if (timeout != null && timeout <= Duration.zero) {
      throw RangeError.value(
        timeout.inMicroseconds,
        'timeout',
        'Per-call timeout must be greater than Duration.zero.',
      );
    }
    return _executeUpdate(
      update: update,
      dataset: dataset,
      mergedHeaders: mergedHeaders,
      effectiveTimeout: timeout ?? requestTimeout,
      effectiveMode: transportMode ?? this.transportMode,
    );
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

  Future<void> _executeUpdate({
    required String update,
    required SparqlUpdateDataset? dataset,
    required CaseInsensitiveMap<String> mergedHeaders,
    required Duration? effectiveTimeout,
    required SparqlUpdateTransportMode effectiveMode,
  }) async {
    final encoded = encodeUpdateProtocolRequest(
      endpoint: _endpoint,
      update: update,
      dataset: dataset,
      version: version,
      isAuto: effectiveMode == SparqlUpdateTransportMode.auto,
      isPostUrlEncoded:
          effectiveMode == SparqlUpdateTransportMode.postUrlEncoded,
    );

    final op = SparqlAbortableOperation(
      method: encoded.method,
      uri: encoded.uri,
      redactedTarget: _endpoint.redactedTarget,
      timeout: effectiveTimeout,
    );

    if (mergedHeaders.isNotEmpty) {
      op.request.headers.addAll(mergedHeaders);
    }
    // Assign protocol-owned Content-Type BEFORE bodyBytes so package:http never
    // mutates Content-Type.
    op.request.headers['content-type'] = encoded.contentType!;
    op.request.bodyBytes = encoded.bodyBytes!;

    try {
      final response = await op.send(_client);
      var streamConsumed = false;
      try {
        final code = response.statusCode;
        if (code >= 200 && code < 300) {
          // W3C SPARQL 1.2 Protocol §2.3.4 treats any 2XX status as update
          // success. Drain up to 4 KiB so short confirmation bodies complete
          // cleanly and preserve dart:io HTTP keep-alive sockets.
          streamConsumed = true;
          await op.readStream(
            response.stream,
            maxBytes: _maxSuccessDrainBytes,
            throwOnOverflow: false,
            phaseDescription: 'draining SPARQL update confirmation body',
          );
          return;
        }

        final respHeaders = CaseInsensitiveMap<String>.from(response.headers);
        streamConsumed = true;
        final excerptBytes = await op.readStream(
          response.stream,
          maxBytes: _maxErrorExcerptBytes,
          throwOnOverflow: false,
          phaseDescription: 'reading SPARQL update error excerpt',
        );
        final excerpt = excerptBytes.isEmpty
            ? ''
            : const Utf8Decoder(allowMalformed: true).convert(excerptBytes);
        final location = (code >= 300 && code < 400)
            ? formatRedactedLocationHeader(respHeaders['location'])
            : null;
        final rawRetryAfter = respHeaders['retry-after']?.trim();
        final retryAfter =
            (code == 429 || code == 503) &&
                rawRetryAfter != null &&
                rawRetryAfter.isNotEmpty
            ? rawRetryAfter
            : null;

        throw SparqlStatusException(
          statusCode: code,
          method: encoded.method,
          target: _endpoint.redactedTarget,
          responseBody: excerpt,
          location: location,
          retryAfter: retryAfter,
        );
      } finally {
        if (!streamConsumed) {
          discardStream(response.stream);
        }
      }
    } finally {
      op.dispose();
    }
  }
}
