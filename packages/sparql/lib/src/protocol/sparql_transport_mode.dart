/// Outbound HTTP protocol binding mode used by `SparqlQueryHttpClient` (W3C
/// SPARQL 1.2 Protocol §2.2 and IETF RFC 10008).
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

  /// Always sends the raw UTF-8 SPARQL query string in an IETF RFC 10008 HTTP
  /// `QUERY` body with `Content-Type: application/sparql-query` (plus
  /// `; version=<label>` when opt-in `version` is set) and dataset parameters
  /// on the URL (§2.2.3).
  queryDirect,
}

/// Outbound HTTP protocol binding mode used by `SparqlUpdateHttpClient` (W3C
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
