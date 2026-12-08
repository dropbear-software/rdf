import 'dart:convert';
import 'dart:typed_data';

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show RdfVersionProfile, findUnpairedSurrogateOffset;

import '../http/http_transport_utils.dart';
import '../media/content_negotiation.dart';
import '../media/rdf_graph_media_codec.dart';
import 'sparql_dataset.dart';
import 'sparql_transport_mode.dart';

/// Default full-URI UTF-8/ASCII length threshold (`2,048` bytes) at which
/// `auto` transport mode switches from URL-carried parameters (`GET` on query,
/// `postDirect` with URL dataset params on update) to URL-encoded `POST` bodies
/// (`application/x-www-form-urlencoded`).
const int defaultAutoMaxUrlBytes = 2048;

/// Protocol parameter names reserved by W3C SPARQL 1.2 Protocol §2.1–§2.3 and
/// forbidden inside a caller's static `endpointIri` query string so base
/// routing parameters never collide with per-operation protocol parameters.
const Set<String> kReservedSparqlProtocolParams = <String>{
  'query',
  'update',
  'version',
  'default-graph-uri',
  'named-graph-uri',
  'using-graph-uri',
  'using-named-graph-uri',
};

/// Standard W3C RDF graph serialization media types recognized for cross-family
/// `SparqlUnexpectedResultException` classification on `select()` and `ask()`
/// (intentionally excluding `'text/plain'`, which is an ambiguous error/text
/// media type outside explicit `CONSTRUCT`/`DESCRIBE` N-Triples fallback).
const Set<String> kW3cRdfGraphMimeTypes = <String>{
  'text/turtle',
  'application/n-triples',
  'application/rdf+xml',
  'application/ld+json',
  'application/n-quads',
  'application/trig',
  'text/n3',
};

/// Standard W3C SPARQL tabular/boolean query result media types recognized for
/// cross-family `SparqlUnexpectedResultException` classification on
/// `construct()` and `describe()` (excluding generic `'application/json'`;
/// unsupported `.srx`/CSV/TSV formats on `select()`/`ask()`/`query()` report
/// `SparqlFormatException`).
const Set<String> kW3cSparqlResultsMimeTypes = <String>{
  'application/sparql-results+json',
  'application/sparql-results+xml',
  'text/csv',
  'text/tab-separated-values',
};

/// Pre-validated SPARQL 1.2 Protocol HTTP endpoint metadata shared by
/// `SparqlQueryHttpClient` and `SparqlUpdateHttpClient`.
final class ValidatedProtocolEndpoint {
  /// Original validated `http`/`https` endpoint [Iri] (may include non-reserved
  /// base query parameters such as `?namespace=prod`).
  final Iri endpointIri;

  /// Converted `dart:core` [Uri] preserving any raw base query string verbatim.
  final Uri endpointUri;

  /// Pre-`'?'` slice of [endpointUri] (`scheme://[userinfo@]host[:port][/path]`)
  /// used to append protocol query parameters without `Uri.replace` re-encoding.
  final String baseUriWithoutQuery;

  /// Raw base query string from [endpointUri] (`''` when [endpointIri] has no
  /// `?query`), preserved verbatim on every outbound request URL across all
  /// transport modes.
  final String rawBaseQuery;

  /// Unmodifiable `(rawKey, rawValue?)` pairs parsed from [rawBaseQuery].
  final List<(String, String?)> baseQueryPairs;

  /// Credential-, query-, and fragment-stripped base [Iri]
  /// (`scheme://host[:port][/path]`) passed as `baseIri` when decoding
  /// `CONSTRUCT` / `DESCRIBE` graphs so endpoint `userInfo` or API keys never
  /// leak into resolved RDF graph terms.
  final Iri endpointBaseIri;

  /// Query- and fragment-stripped, credential-redacted endpoint label
  /// (`scheme://[***@]host[:port][/path]`) attached to exceptions.
  final String redactedTarget;

  const ValidatedProtocolEndpoint._({
    required this.endpointIri,
    required this.endpointUri,
    required this.baseUriWithoutQuery,
    required this.rawBaseQuery,
    required this.baseQueryPairs,
    required this.endpointBaseIri,
    required this.redactedTarget,
  });
}

/// Validates [endpointIri] for W3C SPARQL 1.2 Protocol clients, preserving
/// non-reserved base query parameters while rejecting reserved SPARQL Protocol
/// keys, malformed `%HH` sequences, empty `?` / `&` segments, `#fragment`s, and
/// `.` / `..` dot segments.
ValidatedProtocolEndpoint validateProtocolEndpointIri(Iri endpointIri) {
  final endpointUri = validateHttpEndpointBase(
    endpointIri,
    argName: 'endpointIri',
    allowQuery: true,
  );

  // Check `endpointIri.hasQuery` rather than `endpointUri.hasQuery`: on a
  // trailing `'https://example.org/sparql?'`, `dart:core` `Uri.hasQuery` is
  // `false` while `Iri.hasQuery` is `true` with `endpointUri.query == ''`.
  var rawBaseQuery = '';
  List<(String, String?)> frozenPairs = const <(String, String?)>[];
  if (endpointIri.hasQuery) {
    rawBaseQuery = endpointUri.query;
    if (rawBaseQuery.isEmpty) {
      throw ArgumentError.value(
        endpointIri,
        'endpointIri',
        'endpointIri must not end with an empty "?" query delimiter.',
      );
    }
    final pairs = <(String, String?)>[];
    for (final segment in rawBaseQuery.split('&')) {
      if (segment.isEmpty) {
        throw ArgumentError.value(
          endpointIri,
          'endpointIri',
          'endpointIri query must not contain empty "&"-delimited segments.',
        );
      }
      final eq = segment.indexOf('=');
      if (eq == 0) {
        throw ArgumentError.value(
          endpointIri,
          'endpointIri',
          'endpointIri query parameter key must not be empty.',
        );
      }
      final rawKey = eq < 0 ? segment : segment.substring(0, eq);
      final rawVal = eq < 0 ? null : segment.substring(eq + 1);

      final String decodedKey;
      try {
        decodedKey = Uri.decodeComponent(rawKey);
        if (rawVal != null && rawVal.isNotEmpty) {
          // Verify rawVal also contains valid UTF-8 percent-encoding so
          // malformed `%ZZ` or truncated `%C3` sequences fail fast at startup.
          Uri.decodeComponent(rawVal);
        }
      } on FormatException catch (e) {
        throw ArgumentError.value(
          endpointIri,
          'endpointIri',
          'Malformed percent-encoding in endpointIri query: ${e.message}',
        );
      } on ArgumentError catch (e) {
        throw ArgumentError.value(
          endpointIri,
          'endpointIri',
          'Malformed percent-encoding in endpointIri query: ${e.message}',
        );
      }

      if (kReservedSparqlProtocolParams.contains(decodedKey)) {
        throw ArgumentError.value(
          endpointIri,
          'endpointIri',
          'endpointIri query must not contain reserved SPARQL Protocol parameter "$decodedKey".',
        );
      }
      pairs.add((rawKey, rawVal));
    }
    frozenPairs = List<(String, String?)>.unmodifiable(pairs);
  }

  final fullUriStr = endpointUri.toString();
  final qIdx = fullUriStr.indexOf('?');
  final baseUriWithoutQuery = qIdx < 0
      ? fullUriStr
      : fullUriStr.substring(0, qIdx);

  return ValidatedProtocolEndpoint._(
    endpointIri: endpointIri,
    endpointUri: endpointUri,
    baseUriWithoutQuery: baseUriWithoutQuery,
    rawBaseQuery: rawBaseQuery,
    baseQueryPairs: frozenPairs,
    endpointBaseIri: stripUriUserInfoQueryAndFragment(endpointIri),
    redactedTarget: formatRedactedEndpointTarget(endpointUri),
  );
}

/// Rejects unpaired UTF-16 surrogates in a SPARQL query or update string before
/// encoding so `postDirect` never silently substitutes `U+FFFD` replacement
/// characters on the wire.
void validateSparqlOperationText(String sparql, String argName) {
  if (findUnpairedSurrogateOffset(sparql) >= 0) {
    throw ArgumentError.value(
      sparql,
      argName,
      'SPARQL $argName string contains an unpaired UTF-16 surrogate.',
    );
  }
}

/// Strictly decodes `'&'`-delimited SPARQL 1.2 Protocol URL query or
/// `application/x-www-form-urlencoded` body parameters into `(key, value)`
/// pairs, returning `null` on any framing, encoding, surrogate, or unknown-key
/// error (`400 Bad Request` on the server).
///
/// * Returns an empty list when [raw] is `''` (e.g., `0`-byte form body).
/// * Rejects empty `'&'` segments, missing `'='` delimiters, and empty keys.
/// * Translates `'+'` (`0x2B`) to `' '` (`0x20`) **prior** to
///   [Uri.decodeComponent] only when [plusAsSpace] is `true`
///   (`application/x-www-form-urlencoded`), keeping `'+'` literal on URL query
///   strings (`plusAsSpace: false`).
/// * Rejects invalid UTF-8 `%HH` sequences, lone UTF-16 surrogates, and any
///   decoded key outside [kReservedSparqlProtocolParams].
List<(String, String)>? tryDecodeStrictSparqlParams(
  String raw, {
  required bool plusAsSpace,
}) {
  if (raw.isEmpty) {
    return const <(String, String)>[];
  }
  final pairs = <(String, String)>[];
  for (final segment in raw.split('&')) {
    if (segment.isEmpty) {
      return null;
    }
    final eq = segment.indexOf('=');
    if (eq <= 0) {
      return null;
    }
    var rawKey = segment.substring(0, eq);
    var rawVal = segment.substring(eq + 1);
    if (plusAsSpace) {
      if (rawKey.contains('+')) {
        rawKey = rawKey.replaceAll('+', ' ');
      }
      if (rawVal.contains('+')) {
        rawVal = rawVal.replaceAll('+', ' ');
      }
    }

    final String decodedKey;
    final String decodedVal;
    try {
      decodedKey = Uri.decodeComponent(rawKey);
      decodedVal = rawVal.isEmpty ? '' : Uri.decodeComponent(rawVal);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }

    if (findUnpairedSurrogateOffset(decodedKey) >= 0 ||
        findUnpairedSurrogateOffset(decodedVal) >= 0 ||
        !kReservedSparqlProtocolParams.contains(decodedKey)) {
      return null;
    }
    pairs.add((decodedKey, decodedVal));
  }
  return pairs;
}

/// Encoded HTTP wire representation of a SPARQL 1.2 Protocol Query or Update
/// request ready to populate an `http.AbortableRequest`.
final class EncodedProtocolRequest {
  /// HTTP method (`'GET'`, `'POST'`, or `'QUERY'`).
  final String method;

  /// Request target [Uri] (always retaining [ValidatedProtocolEndpoint.rawBaseQuery]
  /// verbatim on the URL).
  final Uri uri;

  /// Protocol-owned `Content-Type` header for `POST` and `QUERY` requests, or
  /// `null` for bodyless `GET` requests.
  final String? contentType;

  /// UTF-8 request body bytes for `POST` and `QUERY` requests, or `null` for
  /// `GET`.
  final Uint8List? bodyBytes;

  /// Creates an [EncodedProtocolRequest].
  const EncodedProtocolRequest({
    required this.method,
    required this.uri,
    this.contentType,
    this.bodyBytes,
  });
}

/// Encodes a W3C SPARQL 1.2 Protocol §2.2 query operation according to [mode].
///
/// Key protocol invariants:
/// * Static base query parameters on [endpoint] stay strictly on the URL across
///   all modes—never duplicated into `application/x-www-form-urlencoded` bodies
///   and never re-encoded.
/// * All protocol parameters use RFC 3986 `%20` percent-encoding via
///   [Uri.encodeComponent] (preserving `#fragment`s as `%23`).
/// * Under [SparqlQueryTransportMode.postDirect] and
///   [SparqlQueryTransportMode.queryDirect] (§2.2.3), opt-in [version] is
///   placed strictly on `Content-Type: application/sparql-query; version=<label>`
///   —never as a `?version=` URL parameter.
/// * Under [SparqlQueryTransportMode.auto], switches from `GET` to
///   `application/x-www-form-urlencoded` `POST` (CORS-safelisted; moves both
///   `query` and dataset IRIs into the body) when the candidate `GET` URL
///   exceeds [autoMaxUrlBytes].
EncodedProtocolRequest encodeQueryProtocolRequest({
  required ValidatedProtocolEndpoint endpoint,
  required String query,
  required SparqlQueryDataset? dataset,
  required RdfVersionProfile? version,
  required SparqlQueryTransportMode mode,
  int autoMaxUrlBytes = defaultAutoMaxUrlBytes,
}) {
  switch (mode) {
    case SparqlQueryTransportMode.get:
    case SparqlQueryTransportMode.auto:
      final protoParams = _buildQueryFormOrUrlParams(
        query: query,
        dataset: dataset,
        version: version,
      );
      final candidateGetUri = _appendProtocolQuery(endpoint, protoParams);
      if (mode == SparqlQueryTransportMode.get ||
          candidateGetUri.toString().length <= autoMaxUrlBytes) {
        return EncodedProtocolRequest(method: 'GET', uri: candidateGetUri);
      }
      // `auto` exceeded `autoMaxUrlBytes`: reuse `protoParams` directly as the
      // `application/x-www-form-urlencoded` UTF-8 body.
      return EncodedProtocolRequest(
        method: 'POST',
        uri: endpoint.endpointUri,
        contentType: 'application/x-www-form-urlencoded',
        bodyBytes: Uint8List.fromList(utf8.encode(protoParams)),
      );

    case SparqlQueryTransportMode.postUrlEncoded:
      final formBody = _buildQueryFormOrUrlParams(
        query: query,
        dataset: dataset,
        version: version,
      );
      return EncodedProtocolRequest(
        method: 'POST',
        uri: endpoint.endpointUri,
        contentType: 'application/x-www-form-urlencoded',
        bodyBytes: Uint8List.fromList(utf8.encode(formBody)),
      );

    case SparqlQueryTransportMode.postDirect:
    case SparqlQueryTransportMode.queryDirect:
      final datasetQuery = _buildQueryDatasetUrlParams(dataset);
      final directUri = datasetQuery.isEmpty
          ? endpoint.endpointUri
          : _appendProtocolQuery(endpoint, datasetQuery);
      final contentType = version == null
          ? 'application/sparql-query'
          : 'application/sparql-query; version=${version.label}';
      return EncodedProtocolRequest(
        method: mode == SparqlQueryTransportMode.queryDirect ? 'QUERY' : 'POST',
        uri: directUri,
        contentType: contentType,
        bodyBytes: Uint8List.fromList(utf8.encode(query)),
      );
  }
}

/// Encodes a W3C SPARQL 1.2 Protocol §2.3 update operation according to [mode].
///
/// Key protocol invariants:
/// * Under [SparqlUpdateTransportMode.auto], whenever [dataset] is `null` or
///   empty, `postDirect` (`application/sparql-update`) is **always** selected—
///   even if [endpoint]'s base URL (e.g., a pre-signed URL) already exceeds
///   [autoMaxUrlBytes]—so large `INSERT DATA` payloads avoid `3x` `%XX`
///   form-encoding expansion.
/// * When [dataset] is non-empty under [SparqlUpdateTransportMode.auto],
///   `postDirect` is used while the URL carrying `using-graph-uri` /
///   `using-named-graph-uri` stays `<= 2,048` bytes, switching to
///   `postUrlEncoded` when dataset IRIs push the URL past [autoMaxUrlBytes].
EncodedProtocolRequest encodeUpdateProtocolRequest({
  required ValidatedProtocolEndpoint endpoint,
  required String update,
  required SparqlUpdateDataset? dataset,
  required RdfVersionProfile? version,
  required SparqlUpdateTransportMode mode,
  int autoMaxUrlBytes = defaultAutoMaxUrlBytes,
}) {
  switch (mode) {
    case SparqlUpdateTransportMode.postUrlEncoded:
      final formBody = _buildUpdateFormParams(
        update: update,
        dataset: dataset,
        version: version,
      );
      return EncodedProtocolRequest(
        method: 'POST',
        uri: endpoint.endpointUri,
        contentType: 'application/x-www-form-urlencoded',
        bodyBytes: Uint8List.fromList(utf8.encode(formBody)),
      );

    case SparqlUpdateTransportMode.postDirect:
    case SparqlUpdateTransportMode.auto:
      final datasetQuery = _buildUpdateDatasetUrlParams(dataset);
      final contentType = version == null
          ? 'application/sparql-update'
          : 'application/sparql-update; version=${version.label}';
      if (datasetQuery.isEmpty) {
        return EncodedProtocolRequest(
          method: 'POST',
          uri: endpoint.endpointUri,
          contentType: contentType,
          bodyBytes: Uint8List.fromList(utf8.encode(update)),
        );
      }

      final candidateDirectUri = _appendProtocolQuery(endpoint, datasetQuery);
      if (mode == SparqlUpdateTransportMode.postDirect ||
          candidateDirectUri.toString().length <= autoMaxUrlBytes) {
        return EncodedProtocolRequest(
          method: 'POST',
          uri: candidateDirectUri,
          contentType: contentType,
          bodyBytes: Uint8List.fromList(utf8.encode(update)),
        );
      }

      final formBody = _buildUpdateFormParams(
        update: update,
        dataset: dataset,
        version: version,
      );
      return EncodedProtocolRequest(
        method: 'POST',
        uri: endpoint.endpointUri,
        contentType: 'application/x-www-form-urlencoded',
        bodyBytes: Uint8List.fromList(utf8.encode(formBody)),
      );
  }
}

/// Formats the parameter-free outbound `Accept` header for a SPARQL query form:
/// * `select` / `ask`: `'application/sparql-results+json'`
/// * `construct` / `describe`: `buildAcceptHeader(graphCodecs)`
/// * `query`: `'application/sparql-results+json'` when [graphCodecs] is empty,
///   or `'application/sparql-results+json, <graphCodecs Accept>'` (giving
///   equal `q=1.0` weight to `.srj` and `graphCodecs.first`).
String buildQueryAcceptHeader({
  required List<RdfGraphMediaCodec> graphCodecs,
  required bool acceptResultsJson,
  required bool acceptGraphs,
}) {
  if (acceptResultsJson && !acceptGraphs) {
    return 'application/sparql-results+json';
  }
  if (!acceptResultsJson && acceptGraphs) {
    return buildAcceptHeader(graphCodecs);
  }
  if (graphCodecs.isEmpty) {
    return 'application/sparql-results+json';
  }
  return 'application/sparql-results+json, ${buildAcceptHeader(graphCodecs)}';
}

Uri _appendProtocolQuery(
  ValidatedProtocolEndpoint endpoint,
  String protocolQuery,
) {
  final combinedQuery = endpoint.rawBaseQuery.isEmpty
      ? protocolQuery
      : '${endpoint.rawBaseQuery}&$protocolQuery';
  return Uri.parse('${endpoint.baseUriWithoutQuery}?$combinedQuery');
}

String _buildQueryFormOrUrlParams({
  required String query,
  required SparqlQueryDataset? dataset,
  required RdfVersionProfile? version,
}) {
  final buf = StringBuffer('query=')..write(Uri.encodeComponent(query));
  if (version != null) {
    buf
      ..write('&version=')
      ..write(Uri.encodeComponent(version.label));
  }
  final datasetParams = _buildQueryDatasetUrlParams(dataset);
  if (datasetParams.isNotEmpty) {
    buf
      ..writeCharCode(0x26) // '&'
      ..write(datasetParams);
  }
  return buf.toString();
}

String _buildQueryDatasetUrlParams(SparqlQueryDataset? dataset) {
  if (dataset == null || dataset.isEmpty) {
    return '';
  }
  final buf = StringBuffer();
  var first = true;
  for (final iri in dataset.defaultGraphIris) {
    if (!first) {
      buf.writeCharCode(0x26);
    }
    first = false;
    buf
      ..write('default-graph-uri=')
      ..write(Uri.encodeComponent(iri.value));
  }
  for (final iri in dataset.namedGraphIris) {
    if (!first) {
      buf.writeCharCode(0x26);
    }
    first = false;
    buf
      ..write('named-graph-uri=')
      ..write(Uri.encodeComponent(iri.value));
  }
  return buf.toString();
}

String _buildUpdateFormParams({
  required String update,
  required SparqlUpdateDataset? dataset,
  required RdfVersionProfile? version,
}) {
  final buf = StringBuffer('update=')..write(Uri.encodeComponent(update));
  if (version != null) {
    buf
      ..write('&version=')
      ..write(Uri.encodeComponent(version.label));
  }
  final datasetParams = _buildUpdateDatasetUrlParams(dataset);
  if (datasetParams.isNotEmpty) {
    buf
      ..writeCharCode(0x26)
      ..write(datasetParams);
  }
  return buf.toString();
}

String _buildUpdateDatasetUrlParams(SparqlUpdateDataset? dataset) {
  if (dataset == null || dataset.isEmpty) {
    return '';
  }
  final buf = StringBuffer();
  var first = true;
  for (final iri in dataset.usingGraphIris) {
    if (!first) {
      buf.writeCharCode(0x26);
    }
    first = false;
    buf
      ..write('using-graph-uri=')
      ..write(Uri.encodeComponent(iri.value));
  }
  for (final iri in dataset.usingNamedGraphIris) {
    if (!first) {
      buf.writeCharCode(0x26);
    }
    first = false;
    buf
      ..write('using-named-graph-uri=')
      ..write(Uri.encodeComponent(iri.value));
  }
  return buf.toString();
}
