# W3C SPARQL 1.2 Graph Store Protocol (`package:sparql` `0.1.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-26

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies **Milestone 1** of `package:sparql` (`0.1.0`). Subsequent `0.2.0` ([sparql_protocol.md](./sparql_protocol.md)) expanded `packages/sparql` to six public barrels ([results_json.dart](../../packages/sparql/lib/results_json.dart) and [protocol_client.dart](../../packages/sparql/lib/protocol_client.dart)), unified [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart) (`GraphStoreException`) and `SparqlProtocolException` under `SparqlException` (re-exported from [sparql.dart](../../packages/sparql/lib/sparql.dart), [gsp.dart](../../packages/sparql/lib/gsp.dart), [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart), and [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart)), narrowed [gsp.dart](../../packages/sparql/lib/gsp.dart) to explicit GSP `show` exports, extracted shared HTTP/endpoint/stream helpers into [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) (delegated from [gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart) and [gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart)), extended [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) with `allowAdditionalMimeTypes` and `validateInboundJsonResultsContentType`, and renamed the GSP example to [gsp_example.dart](../../packages/sparql/example/gsp_example.dart). Subsequent `0.3.0` ([sparql_protocol_server.md](./sparql_protocol_server.md)) added a seventh barrel ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart)) and `SparqlEngineException`, extracted `GspResponse` into [sparql_http_response.dart](../../packages/sparql/lib/src/http/sparql_http_response.dart) as `typedef GspResponse = SparqlHttpResponse` (exported alongside `SparqlHttpResponse` from [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart)), updated `negotiateOutboundCodec` to score `(codec, P)` per candidate profile, and updated `GspHttpHandler.handle` to preserve unlistened `body` streams on `404` path misses. Subsequent `0.4.0` ([sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md)) added an eighth barrel ([service_description.dart](../../packages/sparql/lib/service_description.dart)), froze `GraphStore` `0.4.0` (nullable `GraphHeadInfo.minimumProfile`, `{Duration? timeout}` across all operations, `{Iri? baseIri, Duration? timeout}` on `create`, and synchronous non-`async` preconditions on `InMemoryGraphStore` and `GspHttpClient`), added `GraphStoreTimeoutException` + `location`/`retryAfter`/`allow`/`responseExcerpt` and constructor-level URL stripping (via [sparql_base_exception.dart](../../packages/sparql/lib/src/sparql_base_exception.dart)), bounded RDF graph decoding via `BoundedGraph` (`maxGraphTriples = 1,000,000` in [bounded_graph.dart](../../packages/sparql/lib/src/media/bounded_graph.dart)) and `256` nesting depth in `RdfGraphMediaCodec`, separated credential-free `ValidatedStoreEndpoint.storeBaseIri`, hardened `GspHttpClient` (`requestTimeout`, `defaultHeaders`, per-call `headers`, redirect blocking, `4 KiB` keep-alive draining, `readVerified200Body`, default-graph `404` rejection) and `GspHttpHandler` (`maxGraphTriples`, `requestTimeout`, `onDiagnostic` with `SparqlServerDiagnostic` and `SparqlEngineException` re-exported from [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart), `0`-byte `GET`/`HEAD`/`DELETE` stream probes, and coordinate-only RDF syntax diagnostics), and removed `readBoundedBytes` from [byte_budget_transformer.dart](../../packages/sparql/lib/src/byte_budget_transformer.dart).

The World Wide Web Consortium (W3C) Resource Description Framework (**RDF**) represents linked data as sets of three-part statements called **triples** (subject, predicate, object) grouped into **graphs**. Multiple graphs are organized into **datasets** (and, when mutable over time, **graph stores**) consisting of a single unnamed **default graph** alongside zero or more **named graphs**, each identified by an Internationalized Resource Identifier (**IRI**, RFC 3987—the Unicode generalization of an ASCII Uniform Resource Identifier, or **URI**, RFC 3986).

While the SPARQL query and update languages manipulate individual triples through query strings, many applications only need to read, replace, append to, create, or delete whole RDF graphs over HTTP. The [W3C SPARQL 1.2 Graph Store Protocol (**GSP**)](https://www.w3.org/TR/sparql12-graph-store-protocol/) (local workspace specification [SPARQL 1.2 Graph Store Protocol.html](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html)) defines a standard REST-style HTTP interface (`GET`, `PUT`, `POST`, `DELETE`, `HEAD`) for managing RDF graphs in a graph store without constructing SPARQL text strings. GSP supports two addressing styles:

*   **Indirect graph identification:** Clients send requests to a graph store endpoint IRI using query parameters—`?default` for the unnamed default graph, `?graph=<percent-encoded-iri>` for any named graph (even when that graph's IRI resides on a third-party domain), or no query string on `POST` to mint a named graph IRI under the store.
*   **Direct graph identification:** Clients send HTTP requests directly to an HTTP IRI hosted beneath the graph store path (for example, `GET https://example.org/store/graphs/people`), treating that URL itself as the named graph's IRI.

Today, the unpublished `egm_rdf` Dart Pub Workspace ([pubspec.yaml](../../pubspec.yaml)) provides `package:iri` (`1.0.0`), `package:xsd` (`1.1.0`), and `package:rdf_dart` (`0.5.0`) for in-memory RDF 1.1 and 1.2 modeling, streaming Turtle/TriG/N-Triples/N-Quads parsing and serialization, `RDFC-1.0` canonicalization, graph isomorphism, and entailment reasoning, yet has zero HTTP protocol packages. As of November 2026, no Dart 3-compatible package on `pub.dev` implements W3C SPARQL 1.1 or 1.2 GSP.

This document specifies **`packages/sparql` (`0.1.0`)**: a multi-barrel workspace package (`package:sparql`) implementing the W3C SPARQL 1.2 Graph Store Protocol across the Native Dart Virtual Machine (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`). `packages/sparql` separates a transport-free asynchronous `GraphStore` contract ([sparql.dart](../../packages/sparql/lib/sparql.dart)) and `InMemoryGraphStore` ([gsp.dart](../../packages/sparql/lib/gsp.dart)) from an HTTP client ([gsp_client.dart](../../packages/sparql/lib/gsp_client.dart)) and a framework-neutral HTTP server handler ([gsp_server.dart](../../packages/sparql/lib/gsp_server.dart)), while adding RFC 3987 §3.2 URI-to-IRI conversion to `package:iri` and exporting `formatDiagnosticExcerpt` from `package:rdf_dart` as the shared foundation that `package:sparql` `0.2.0` will extend with the SPARQL 1.2 Query/Update Protocol and Query Results codecs.

### Impact, Cost, and Scope

*   **Audience and Impact:** Dart backend services, command-line tools, and Flutter web/mobile/desktop applications can fetch, upload, merge, mint, and delete RDF 1.1 and RDF 1.2 graphs against external triple stores (such as Apache Jena Fuseki, Oxigraph Server, Blazegraph, and GraphDB) via `GspHttpClient`, and expose standards-compliant HTTP graph store endpoints backed by `InMemoryGraphStore` or custom persistent backends (such as a future Oxigraph FFI store) via `GspHttpHandler`.
*   **Payoff and Success Criteria:** Passes all `14 / 14` official multi-step W3C GSP conformance test scripts (`9` indirect scripts in [manifest-indirect.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest-indirect.ttl) and `5` direct scripts—including the unlinked `gsp:head_non_existing_direct` test—in [manifest-direct.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest-direct.ttl)), plus RDF 1.2 `version=` profile negotiation tests and adversarial payload/multipart tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` with zero OS socket dependencies.
*   **Resource and Bundle Cost:** Adds only first-party Dart team packages (`http: ^1.6.0`, `http_parser: ^4.1.2`) to `packages/sparql` with zero native C/FFI hooks and no `package:mime` dependency. Four isolated entry-point barrels ensure `lib/sparql.dart` and `lib/gsp.dart` pull zero HTTP code, while browser clients importing `lib/gsp_client.dart` retain zero `GspHttpHandler` or `InMemoryDataset` symbols under `dart2js -O1` dead-code elimination.
*   **Timeline and Milestones:** Scoped as a single ~4–5 day milestone (`0.1.0`) structured into four incremental build-and-test phases (1: package scaffold, shared `package:iri`/`package:rdf_dart` helpers, `GraphStore` contract, and `InMemoryGraphStore`; 2: `RdfGraphMediaCodec` negotiation, IRI routing, and `GspHttpClient`; 3: `GspHttpHandler` and bounded `multipart/form-data` ingestion; 4: offline W3C GSP test generator, cross-runtime conformance, and `dart2js` tree-shaking verification).

## The Problem

Developers building Linked Data clients or HTTP graph services in Dart currently face five concrete obstacles:

1.  **No Asynchronous, Snapshot-Safe Graph Store Contract Beyond In-Memory `Dataset`:**
    *   `Dataset` in [dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart) is a synchronous in-memory abstraction that allows `BlankNode` graph names and `GraphTarget.all` wildcards—neither of which is legal in W3C GSP—and cannot represent asynchronous I/O against network triple stores or disk-backed storage engines.
    *   `InMemoryDataset.defaultGraph`, `InMemoryDataset.namedGraph`, and `UnmodifiableGraphView` ([graph.dart](../../packages/rdf_dart/lib/src/graph.dart#L717-L805)) expose live views backed by `ModCheckedIterable` ([graph.dart](../../packages/rdf_dart/lib/src/graph.dart#L895-L950)). If an HTTP `GET` handler streams serialized triples asynchronously across event-loop turns while a concurrent `PUT`, `POST`, or `DELETE` mutates the underlying dataset, the view's modification check fails mid-response and throws `ConcurrentModificationError` after `200 OK` headers have already been committed.
    *   W3C GSP §5.3 (`PUT`), §5.4 (`DELETE`), and §5.5 (`POST`) require distinguishing whether an operation created a new graph (`201 Created`) or modified an existing one (`200 OK` / `204 No Content`), whether `DELETE` targeted an absent named graph (`404 Not Found`), and what graph IRI was minted on a store-root `POST`. Without single-call atomic store outcomes and a metadata-only `HEAD` probe, HTTP handlers must execute racy check-then-act `exists()` calls (doubling network round-trips when proxying remote stores) and serialize entire multi-megabyte graphs just to compute `HEAD` headers.
2.  **`dart:core` `Uri` Corrupts RDF Graph IRIs Across Indirect and Direct HTTP Addressing:**
    *   In RDF 1.1 and 1.2, graph names are compared by exact Unicode code-point sequence (`package:iri`). However, `dart:core` `Uri.queryParameters` applies HTML form decoding (`application/x-www-form-urlencoded`), turning literal `+` (`0x2B`, a valid IRI character) into a space (`0x20`), and passing a decoded `?graph=` value through `Uri.parse` unescapes percent-encoded octets a second time (`%2531` -> `%31` -> `1`), breaking W3C conformance test `gsp:put_get_uri_pct_encoded_twice`.
    *   Conversely, calling `iri.toUri()` ([iri_reference.dart](../../packages/iri/lib/src/iri_reference.dart#L216-L228), [uri_interop.dart](../../packages/iri/lib/src/uri_interop.dart#L55-L138)) to format an Indirect `?graph=` parameter throws `UnsupportedError` whenever the target graph IRI uses an internationalized domain name (`https://bücher.example/g1`), even though `?graph=` only requires UTF-8 percent-encoding inside an ASCII query component.
    *   In Direct addressing, HTTP clients transmit non-ASCII path segments as UTF-8 `%HH` byte triplets (`GET /store/%E9%A4%A8`), whereas Indirect requests decode to Unicode characters (`https://example.org/store/館`). Meanwhile, cloud load balancers and reverse proxies rewrite the incoming request's host and scheme (`http://127.0.0.1:8080/store/...`). Handlers that derive graph IRIs from `requestUri` instead of a configured canonical `storeIri` resolve the wrong graph key and emit `Location` headers referencing the internal proxy origin.
3.  **RDF 1.1 vs. RDF 1.2 Content Negotiation and Per-Mode Base IRI Resolution:**
    *   `package:rdf_dart` parses and serializes both RDF 1.1 graphs and RDF 1.2 graphs containing directional language-tagged strings (`RdfVersionProfile.rdf12Basic`, such as `"مرحبا"@ar--rtl`) or quoted triple terms (`RdfVersionProfile.rdf12`, `<<( :s :p :o )>>`), and exposes `Graph.minimumProfile`. Standard `dart:convert` `Codec<Graph, String>` instances cannot accept per-request `baseIri` arguments.
    *   W3C GSP conformance tests assert `content-type: text/turtle; charset=utf-8` on RDF 1.1 responses (rejecting unsolicited `; version=1.1` parameters on `Content-Type` or inline `VERSION` directives in Canonical N-Triples), whereas SPARQL 1.2 GSP requires advertising `; version=1.2-basic` or `; version=1.2` when serializing RDF 1.2 features and returning `406 Not Acceptable` if an `Accept` header pins a lower `version=` than the graph requires.
    *   Relative IRIs (`<>`, `<#alice>`) inside `PUT` and `POST` payloads resolve against distinct base IRIs depending on addressing mode: the Direct request graph IRI, the decoded Indirect `?graph=<iri>`, or the canonical `storeIri` (for `?default` and store-root `POST /store`, where non-empty staged graphs are committed via `GraphStore.create`).
4.  **`multipart/form-data` Stream Error Handling, Unbounded Payloads, and `package:http` Request Lifecycle Constraints:**
    *   W3C GSP §5.5 mandates server support for `POST` with `multipart/form-data` (RFC 7578) so multiple RDF files (`.ttl`, `.nt`) can be merged atomically into a target graph while keeping blank-node labels (`_:b0`) scoped independently per part.
    *   `package:mime`'s `MimeMultipartTransformer` throws `MimeMultipartException` or `FormatException` synchronously inside its upstream `onData` listener on malformed CRLF sequences or header bytes, escaping `await for` `try`/`catch` blocks as uncaught zone errors and deadlocking child part streams on mid-part errors. It also buffers unbounded part header bytes before emitting a part event, accepts invalid RFC 2046 §5.1.1 boundaries, and ships a 1,846-line `lookupMimeType` table that omits `.nt` (`application/n-triples`).
    *   Typing a server handler over `package:http` `BaseRequest` causes subtle lifecycle failures: `MultipartRequest` populates its boundary `content-type` header lazily inside `finalize()`, `MockClient.streaming` calls `finalize()` prior to invoking its callback (so calling `finalize()` inside the handler throws `StateError`), `StreamedRequest` deadlocks if body writes are awaited before `finalize()`, and `StreamedResponse.headers` uses a case-sensitive `Map<String, String>`.
5.  **Web Bundle Bloat and Credential Exposure in Protocol Diagnostics:**
    *   Bundling server multipart parsing, `InMemoryDataset`, and all RDF codecs behind a single import forces Flutter web and browser GSP clients (`dart2js` / `dart2wasm`) to pay for server-only code and unused parsers.
    *   Graph store endpoints and graph IRIs frequently pass through environments with embedded HTTP userinfo (`https://admin:s3cr3t@store.example/gsp`) or untrusted Unicode input containing `Bidi_Control` characters. Including raw URIs/IRIs or unredacted response bodies in exceptions or request logs leaks credentials and enables log-spoofing attacks.

## Goals

*   **Four-Barrel Workspace Package With Strict Web Bundle Isolation (`packages/sparql` `0.1.0`):**
    *   Create `packages/sparql` (`version: 0.1.0`, `sdk: ^3.14.0`, `resolution: workspace`) in [pubspec.yaml](../../pubspec.yaml) exposing four isolated public barrels: [sparql.dart](../../packages/sparql/lib/sparql.dart) (transport-free `GraphStore` contract and exceptions), [gsp.dart](../../packages/sparql/lib/gsp.dart) (contract re-exports plus `InMemoryGraphStore`), client-only [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart), and server-only [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart).
    *   Verify via `dart compile js -O1` ([tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart)) that compiling `lib/sparql.dart` retains zero `package:http` or `InMemoryDataset` symbols, compiling `lib/gsp_client.dart` retains zero `GspHttpHandler` or `InMemoryDataset` symbols, and passing a single-codec list (`[RdfGraphMediaCodec.ntriples]`) to `GspHttpClient` tree-shakes `TurtleDecoder` and `TurtleEncoder`.
*   **Atomic, Snapshot-Isolated `GraphStore` Contract With Quad-Store Semantics:**
    *   Define a two-state sealed `GspGraphTarget` (`GspDefaultGraphTarget` | `GspNamedGraphTarget(Iri)`) blocking `BlankNode` graph names and wildcards at compile time, paired with an asynchronous `GraphStore` interface (`get`, `put`, `merge`, `create`, `delete`, `head`, `close`) whose single-call outcome types (`GraphWriteOutcome`, `GraphDeleteOutcome`, `GraphHeadInfo`) eliminate check-then-act `exists()` races and full-graph `HEAD` serializations.
    *   Enforce snapshot isolation across `GraphStore`: `get` returns an unmodifiable snapshot, while `put`, `merge`, and `create` copy triples immediately. Implement `InMemoryGraphStore` with quad-store lifecycle rules matching `InMemoryDataset` and Oxigraph, ignoring `BlankNode`-named graphs in any seed `Dataset`. `defaultGraph` always exists (`put` and `delete` return `204 No Content`), whereas named graphs exist if and only if they contain at least one triple (empty `PUT` clears and returns `204 No Content`; `create` throws `ArgumentError` on an empty graph; empty HTTP `POST` returns `204 No Content` without minting a `Location`).
*   **W3C GSP-Compliant Indirect and Direct HTTP Addressing on `GspHttpClient` and `GspHttpHandler`:**
    *   Anchor both `GspHttpClient` (defaulting to Indirect addressing with opt-in Direct addressing) and plain-parameter `GspHttpHandler` (`handle(String method, Uri requestUri, Map<String, String> headers, Stream<List<int>> body)`) to an explicit canonical `storeIri: Iri`, enabling socket-free cross-runtime testing via `MockClient.streaming` and proxy-safe routing behind internal load-balancer URLs.
    *   Enforce GSP §5.1 HTTP method precedence before query or fragment validation, returning `405 Method Not Allowed` with an RFC 9110 `Allow` header (`Allow: POST` on bare non-`POST` store-root requests). Decode Indirect `?graph=` values in a single strict UTF-8 pass via `Uri.decodeComponent` (preserving literal `+` and double-encoded `%HH` octets) and validate via `IriReference.tryParse` and `.isAbsoluteIri`, rejecting relative references and `#fragment`s with `400 Bad Request`. Decode valid non-ASCII UTF-8 `%80..%FF` `ucschar` sequences on Direct paths per RFC 3987 §3.2 via `package:iri` (preserving ASCII `%00..%7F` and `Bidi_Control`/non-`ucschar` triplets) and resolve payload `baseIri` per mode across Direct, Indirect `?graph=`, Indirect `?default`, and store-root `POST` requests.
*   **Protocol-Neutral Media Negotiation, Bounded Server Multipart Staging, Quotas, and Redacted Diagnostics:**
    *   Provide `RdfGraphMediaCodec` descriptors for `text/turtle` (`.ttl`) and `application/n-triples` (`.nt`, plus legacy `text/plain` inbound decoding acceptance) supporting weighted RFC 9110 `Accept` (`q=`) selection, `Vary: Accept` headers, and conditional RDF 1.2 `version=` emission (omitting `version=` on `RdfVersionProfile.rdf11` responses for W3C GSP compatibility, emitting `; version=1.2-basic` or `; version=1.2` when `graph.minimumProfile` requires RDF 1.2, and returning `406 Not Acceptable` when `Accept` pins an incompatible lower version).
    *   Support atomic server-side `POST multipart/form-data` ingestion via a bounded `Uint8List` RFC 7578 slice scanner with RFC 2046 boundary validation, `maxPayloadBytes` (`413 Content Too Large`) and `maxMultipartParts` enforcement, quote-aware UTF-8 `Content-Disposition` parsing (requiring `name=`, supporting UTF-8 `filename` / `name` values per RFC 7578 §5.1.2, and skipping accompanying non-file HTML form controls while rejecting submissions with zero RDF parts), codec-based `.ttl`/`.nt` filename fallback, per-part `version=` validation via `BoundedGraph`, and per-part blank-node scope isolation via `decodeInto`.
    *   Enforce symmetric client `maxResponseBytes` caps (draining/cancelling `StreamedResponse.stream` on error and honoring `closeInnerClient` ownership on `GspHttpClient.close()`) and redact both literal `//***@` and percent-encoded `%2F%2F***%40` userinfo credentials plus `Bidi_Control` characters via `package:rdf_dart`'s exported `formatDiagnosticExcerpt`.
*   **Hermetic Cross-Runtime W3C GSP Conformance (`14 / 14` Scripts):**
    *   Ship a deterministic offline generator ([generate_w3c_gsp_tests.dart](../../packages/sparql/tool/generate_w3c_gsp_tests.dart) with `--check` verification) that compiles all `14` W3C GSP multi-request scripts (`9` indirect + `5` direct, explicitly capturing the unlinked `gsp:head_non_existing_direct` entry in `manifest-direct.ttl` and preserving `\r\n` multipart line endings) into a `dart:io`-free test suite ([w3c_gsp_test.dart](../../packages/sparql/test/w3c_gsp_test.dart)) verified with `areGraphsIsomorphic` across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

## Non-Goals

*   **HTTP Conditional Caching and Optimistic Concurrency (`ETag`, `If-Match`, `If-None-Match`, `Last-Modified`):** Deferred because computing deterministic graph digests requires canonicalization, and W3C `RDFC-1.0` (`package:rdf_dart/canonicalization.dart`) is defined exclusively over RDF 1.1 datasets rather than RDF 1.2 triple terms or directional literals.
*   **Retaining Empty Named Graphs in `InMemoryGraphStore`:** Intentionally excluded so `InMemoryGraphStore` maintains exact quad-store parity with `InMemoryDataset` and persistent quad stores such as Oxigraph.
*   **Client-Side `multipart/form-data` Upload Helpers on `GspHttpClient`:** Excluded because programmatic Dart callers combine `Graph` instances in memory before calling `put`/`merge`/`create`; `multipart/form-data` exists in GSP §5.5 for HTML `<form>` file uploads and multi-file server ingestion.
*   **Informative GSP §5.7 `HTTP PATCH`:** Out of scope until SPARQL 1.2 Update or RDF Patch exists in the workspace; `PATCH` requests deterministically return `405 Method Not Allowed` with an `Allow` header.
*   **Built-In `application/rdf+xml` or `application/ld+json` Media Codecs in `0.1.0`:** Neither syntax exists in the workspace yet; callers will be able to plug additional codecs into `codecs: List<RdfGraphMediaCodec>` once future packages land.
*   **Framework-Specific HTTP Server Adapters (`package:shelf` or `dart:io` `HttpServer`):** Kept out of `package:sparql` so `lib/gsp_server.dart` stays runtime-independent across VM, JS, and Wasm; adapting `GspHttpHandler` to `shelf` or `dart:io` requires ~15 lines in downstream server code.
*   **SPARQL 1.2 Query/Update Protocol, Query Results Formats, and Query Engines:** `?query=`, `application/sparql-query`, `application/sparql-update`, and SPARQL Query Results JSON/CSV/TSV codecs belong to `package:sparql` `0.2.0`; in-memory or FFI SPARQL query evaluation engines belong to separate future milestones.

## Open Questions

*   None.

## Critical User Journeys (CUJs)

### CUJ 1: Managing Remote RDF 1.1 and RDF 1.2 Graphs From a Cross-Platform Client

*   **Given:** A Dart CLI or Flutter web application configures `GspHttpClient(storeIri: Iri.parse('https://data.example.org/gsp'))` against a compliant GSP endpoint (or `GspHttpHandler` in tests). The caller prepares an RDF 1.1 `Graph`, an RDF 1.2 `Graph` containing a quoted triple term `<<( :alice :claims :bob )>>`, and named graph IRIs containing `+`, pre-escaped `%2531` sequences, non-ASCII Unicode paths (`https://data.example.org/gsp/館`), and internationalized domain names (`https://bücher.example/catalog`).
*   **When:** The client calls `put`, `head`, `get`, `merge`, `create`, and `delete` using `GspGraphTarget.defaultGraph` and `GspGraphTarget.named(iri)` (in default Indirect mode, and in Direct mode for child IRIs under `storeIri`), then calls `await client.close()`.
*   **Then:**
    *   Indirect requests encode `?graph=` without corrupting `+` or double-decoding `%2531` and without throwing on `https://bücher.example/catalog`; Direct requests round-trip `https://data.example.org/gsp/館` to the same stored graph key via RFC 3987 §3.2 UTF-8 percent-encoding/decoding.
    *   `put` and `merge` report `GraphWriteOutcome.created` (`201`) vs. `GraphWriteOutcome.updated` (`200`/`204`) in a single HTTP request; `create` mints a new named graph via `POST /gsp` and returns its `Iri` parsed from the response `Location` header; `head` returns `GraphHeadInfo` without downloading graph triples; and `delete` returns `GraphDeleteOutcome.deleted` or `GraphDeleteOutcome.notFound`.
    *   RDF 1.1 payloads negotiate `text/turtle; charset=utf-8`, while the RDF 1.2 graph automatically advertises `text/turtle; charset=utf-8; version=1.2` and round-trips into an isomorphic `Graph`.

### CUJ 2: Serving a Pluggable Graph Store Behind a Reverse Proxy With Atomic Multipart Uploads

*   **Given:** A Dart server exposes `GspHttpHandler(store: InMemoryGraphStore(baseIri: storeIri), storeIri: storeIri)` with `storeIri = Iri.parse('https://public.example.org/rdf/store')` behind a reverse proxy that forwards incoming requests with `requestUri = Uri.parse('http://127.0.0.1:8080/rdf/store?graph=...')`.
*   **When:**
    1.  Client A starts streaming a large `GET /rdf/store?default` response while Client B concurrently executes `PUT /rdf/store?default` to replace the default graph.
    2.  Client C sends `POST /rdf/store` (no query string) with a `multipart/form-data` body containing `part1.ttl` (using relative `<>` and blank node `_:b0`) and `part2.nt` (using `_:b0`, `Content-Type: application/octet-stream`, and `filename="part2.nt"`).
    3.  Client C sends a second `multipart/form-data` `POST` whose third part contains a Turtle syntax error.
*   **Then:**
    *   Client A finishes streaming a complete, consistent Turtle snapshot of the prior default graph without throwing `ConcurrentModificationError`, while subsequent `GET` requests observe Client B's replacement graph.
    *   Client C's valid `POST /rdf/store` resolves `<>` against `storeIri` (`https://public.example.org/rdf/store`), infers `application/n-triples` from `filename="part2.nt"`, keeps `_:b0` from `part1.ttl` distinct from `_:b0` in `part2.nt`, commits the merged graph via `store.create(staged)`, and returns `201 Created` with `Location: https://public.example.org/rdf/store/<id>`.
    *   Client C's malformed second upload aborts with `400 Bad Request` and leaves the target graph untouched.

### CUJ 3: Enforcing Protocol Precedence, Quotas, and Credential Redaction on Untrusted Requests

*   **Given:** `GspHttpHandler` is configured with `maxPayloadBytes: 1024 * 1024` (1 MiB) and `maxMultipartParts: 16`, while `GspHttpClient` connects to `https://svc_user:s3cr3t@internal.example.org/gsp` with `maxResponseBytes: 1024 * 1024`.
*   **When:** Untrusted callers send: (a) `PATCH /gsp?graph=not a valid iri`, (b) `GET /gsp?graph=https://example.org/g#frag`, (c) `GET` with `Accept: text/turtle; version=1.1` against a graph containing RDF 1.2 triple terms, (d) a `2 MiB` chunked `POST` stream without a `Content-Length` header, (e) a `multipart/form-data` body with an 80-character boundary or bare `\r` header line, and (f) a failing request to the `svc_user:s3cr3t` endpoint (or an Indirect request carrying `%2F%2Fsvc_user%3As3cr3t%40` inside `?graph=`).
*   **Then:**
    *   (a) returns `405 Method Not Allowed` with `Allow: GET, HEAD, PUT, POST, DELETE` (evaluating method precedence before query syntax per GSP §5.1); (b) returns `400 Bad Request` because GSP graph IRIs forbid `#fragment`; (c) returns `406 Not Acceptable` with `Vary: Accept`.
    *   (d) cancels the incoming byte stream immediately upon crossing `1 MiB` and returns `413 Content Too Large` before parsing; (e) returns `400 Bad Request` without leaking subscriptions or triggering uncaught zone errors.
    *   (f) throws `GraphStoreStatusException` with userinfo redacted to `//***@` (both literal `//***@internal.example.org/gsp` and percent-encoded `%2F%2F***%40`) and any `Bidi_Control` characters escaped.

### CUJ 4: Compiling a Minimal Browser/Wasm GSP Client With Dead-Code Elimination

*   **Given:** A web application imports only `package:sparql/gsp_client.dart` and constructs `GspHttpClient(storeIri: storeIri, codecs: const [RdfGraphMediaCodec.ntriples])`.
*   **When:** The application is compiled with `dart compile js -O1` (and `dart compile wasm`).
*   **Then:** The compiled output contains `GspHttpClient`, `NTriplesDecoder`, and `NTriplesEncoder`, while excluding `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset`, `TurtleDecoder`, and `TurtleEncoder`.

## Technical Plan (Architecture)

*(Section references `§4.1`, `§4.2`, and `§5.1`–`§5.7` below refer to [SPARQL 1.2 Graph Store Protocol.html](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html); `RFC 3987 §3.1`/`§3.2` refers to URI/IRI conversion; `RFC 7578` and `RFC 2046 §5.1.1` refer to `multipart/form-data` framing; and `RFC 9110` refers to HTTP Semantics.)*

### 1. Four-Barrel Entry-Point Layout and Dependency Isolation

`packages/sparql` (`version: 0.1.0`) joins the root [pubspec.yaml](../../pubspec.yaml) workspace alongside `packages/iri`, `packages/xsd`, and `packages/rdf_dart`, declaring `http: ^1.6.0`, `http_parser: ^4.1.2`, `iri: ^1.0.0`, and `rdf_dart: ^0.5.0` (with zero `package:mime` dependency). Public exports are partitioned across four barrels so each consumer pays only for the layers it imports:

```text
  Public Entry-Point Barrels (packages/sparql/lib/)
  ┌────────────────────┐ ┌────────────────────┐ ┌──────────────────────┐ ┌──────────────────────┐
  │ sparql.dart        │ │ gsp.dart           │ │ gsp_client.dart      │ │ gsp_server.dart      │
  │ (transport-free    │ │ (contracts +       │ │ (GspHttpClient +     │ │ (GspHttpHandler +    │
  │  GraphStore +      │ │  InMemoryGraphStore│ │  contract types +    │ │  InMemoryGraphStore +│
  │  Exceptions; +0.2.0│ │  in 0.1.0)         │ │  RdfGraphMediaCodec; │ │  RdfGraphMediaCodec) │
  │  results in future)│ └─────────┬──────────┘ │  no server/dataset)  │ └──────────┬───────────┘
  └─────────┬──────────┘           │            └──────────┬───────────┘            │
            └──────────┬───────────┘          ┌────────────┼────────────┐           │
                       ▼                      ▼            ▼            │           ▼
  ┌────────────────────────────────────────────┐ ┌───────────────────┐  │  ┌────────────────────┐
  │ lib/src/gsp/                               │ │ lib/src/media/    │◄─┴──┤ lib/src/gsp/server/│
  │ • gsp_target.dart (GspGraphTarget)         │ │ • rdf_graph_media_│     │ • gsp_http_handler │
  │ • graph_store.dart (GraphStore, outcomes)  │ │   codec.dart      │     │ • multipart_decoder│
  │ • gsp_exception.dart (GraphStoreException) │ │ • content_        │     │   (bounded Uint8List│
  │ • in_memory_graph_store.dart               │ │   negotiation.dart│     │    RFC 7578 scanner)│
  │ • gsp_iri_coding.dart (query + package:iri)│ └─────────┬─────────┘     └─────────┬──────────┘
  └────────────────────┬───────────────────────┘           │                         │
                       │                      ┌────────────┴───────────┐             │
                       ▼                      ▼                        ▼             ▼
  ┌────────────────────────────────────────────┐ ┌────────────────────────┐ ┌───────────────────┐
  │ package:rdf_dart (formatDiagnosticExcerpt) │ │ lib/src/gsp/client/    │ │ lib/src/          │
  │ + package:iri (RFC 3987 §3.2 URI-to-IRI)   │ │ • gsp_http_client.dart │ │  byte_budget_     │
  └────────────────────────────────────────────┘ │   (package:http)       │ │  transformer.dart │
                                                 └────────────────────────┘ └───────────────────┘
```

*   **Strict Dependency Boundaries:**
    *   [sparql.dart](../../packages/sparql/lib/sparql.dart) exports only the transport-free `GraphStore` contract, `GspGraphTarget`, outcome types, and `GraphStoreException` subtypes (importing zero `InMemoryDataset`, `package:http`, `package:http_parser`, or RDF syntax codecs). [gsp.dart](../../packages/sparql/lib/gsp.dart) re-exports those contracts alongside `InMemoryGraphStore`.
    *   [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart) exports the `GraphStore` contract, `GspAddressingMode`, `RdfGraphMediaCodec`, and `GspHttpClient` without exporting `InMemoryGraphStore` or importing `src/gsp/server/`.
    *   [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart) exports `GspHttpHandler`, `GspResponse`, `RdfGraphMediaCodec`, `InMemoryGraphStore`, and the `GraphStore` contract/exception types.
*   **Dartdoc Cross-Barrel Hygiene:** Matching [dartdoc_options.yaml](../../packages/rdf_dart/dartdoc_options.yaml), [dartdoc_options.yaml](../../packages/sparql/dartdoc_options.yaml) promotes `unresolved-doc-reference`, `broken-link`, and `orphaned-file` to errors (adding `ignore: [ambiguous-reexport]` paired with `{@canonicalFor rdf_graph_media_codec.RdfGraphMediaCodec}` on [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart)); doc comments reference symbols from unimported barrels via backtick code spans rather than `[...]` brackets.

### 2. Domain Contracts, Atomic Store Outcomes, and Quad-Store Semantics (`lib/gsp.dart`)

To prevent symbol collisions with `package:rdf_dart`'s three-state `GraphTarget` (which permits `GraphTarget.all` and `BlankNode` graph names) and eliminate check-then-act `exists()` races across asynchronous or remote backends, `lib/gsp.dart` defines a two-state target selector and single-round-trip store operations:

```dart
/// Identifies either the unnamed default graph or an absolute-IRI named graph
/// in a W3C SPARQL 1.2 `GraphStore`.
sealed class GspGraphTarget {
  const GspGraphTarget._();

  /// Targets the unnamed default graph (`?default`).
  static const GspGraphTarget defaultGraph = GspDefaultGraphTarget._();

  /// Targets the named graph identified by [iri].
  ///
  /// Throws [ArgumentError] if `!iri.isAbsoluteIri` (i.e., [iri] carries a
  /// `#fragment`, forbidden by W3C GSP §4.2).
  factory GspGraphTarget.named(Iri iri) = GspNamedGraphTarget;
}

final class GspDefaultGraphTarget extends GspGraphTarget { ... }
final class GspNamedGraphTarget extends GspGraphTarget {
  final Iri iri;
  ...
}

/// Whether a [GraphStore.put] or [GraphStore.merge] operation created a new
/// named graph (`201 Created`) or updated/cleared an existing target
/// (`200 OK` / `204 No Content`).
enum GraphWriteOutcome { created, updated }

/// Whether [GraphStore.delete] removed/cleared an existing graph (`204 No Content`)
/// or targeted an absent named graph (`404 Not Found`).
enum GraphDeleteOutcome { deleted, notFound }

/// Metadata returned by [GraphStore.head] without materializing or transferring
/// graph triples.
final class GraphHeadInfo {
  /// Minimum W3C RDF version profile required to represent all triples in the
  /// target graph (`RdfVersionProfile.rdf11` when empty).
  final RdfVersionProfile minimumProfile;
  const GraphHeadInfo({this.minimumProfile = RdfVersionProfile.rdf11});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GraphHeadInfo && minimumProfile == other.minimumProfile;

  @override
  int get hashCode => minimumProfile.hashCode;
}

/// Asynchronous W3C SPARQL 1.2 Graph Store contract with snapshot isolation
/// and quad-store named-graph semantics.
abstract interface class GraphStore {
  /// Returns an unmodifiable detached snapshot of [target], or `null` when
  /// [target] is an absent [GspNamedGraphTarget].
  Future<Graph?> get(GspGraphTarget target);

  /// Returns metadata for [target] without transferring triples, or `null`
  /// when [target] is an absent [GspNamedGraphTarget].
  Future<GraphHeadInfo?> head(GspGraphTarget target);

  /// Replaces [target] with a snapshot of [graph] (`DROP SILENT` + `INSERT DATA`).
  Future<GraphWriteOutcome> put(GspGraphTarget target, Graph graph);

  /// Performs an RDF Merge (blank nodes standardized apart) of [graph] into
  /// [target].
  Future<GraphWriteOutcome> merge(GspGraphTarget target, Graph graph);

  /// Mints a named graph IRI containing a snapshot of non-empty [graph].
  ///
  /// Throws [ArgumentError] if `graph.isEmpty`.
  Future<Iri> create(Graph graph);

  /// Clears `defaultGraph` or deletes a named graph.
  Future<GraphDeleteOutcome> delete(GspGraphTarget target);

  /// Idempotently releases underlying network clients or storage handles.
  Future<void> close();
}

/// Snapshot-isolated in-memory [GraphStore] backed by a private `InMemoryDataset`.
final class InMemoryGraphStore implements GraphStore {
  /// Creates an in-memory graph store optionally seeded from [initialDataset]
  /// (ignoring any `BlankNode`-named graphs) and minting [create] IRIs under
  /// [baseIri] (defaulting to `https://sparql.invalid/.well-known/genid`).
  InMemoryGraphStore({Dataset? initialDataset, Iri? baseIri});
}
```

*   **Snapshot Isolation Across Concurrent Async Operations:**
    *   `InMemoryGraphStore` encapsulates a private `InMemoryDataset` (never exposed publicly). When seeded with `initialDataset`, construction copies the default graph and all IRI-named graphs while ignoring any `BlankNode`-named graphs. Optional `baseIri` (defaulting to `https://sparql.invalid/.well-known/genid`) must be an absolute IRI without query parameters and convertible to an HTTP-safe URI string; `create(graph)` mints a unique 128-bit lowercase hex child IRI beneath `baseIri` (retrying on collision).
    *   `get(target)` copies triples into a fresh `InMemoryGraph` wrapped in `UnmodifiableGraphView`, so concurrent `put`/`merge`/`delete` calls never invalidate an in-flight HTTP `GET` response stream with `ConcurrentModificationError`.
    *   `put` and `create` copy triples immediately; `merge` delegates to `Graph.mergeFrom(graph)` ([graph.dart](../../packages/rdf_dart/lib/src/graph.dart#L102-L106)), which copies triples and standardizes blank nodes apart (including inside nested RDF 1.2 `TripleTerm`s) per W3C GSP §5.5 and RDF 1.2 Semantics §4.1.
    *   `head(target)` reads `Graph.minimumProfile` in `O(1)` without copying or serializing triples.
    *   After `await store.close()`, mutating or querying `InMemoryGraphStore` (or `GspHttpClient`) throws `StateError`, while repeated `close()` calls return silently.
*   **Quad-Store Lifecycle Matrix:**
    *(Note: Returning `GraphDeleteOutcome.notFound` -> `404 Not Found` on `DELETE` of an absent named graph intentionally exercises RFC 2119 `SHOULD` latitude in GSP §5.4 for parity with Oxigraph and Apache Jena Fuseki, while remaining compliant with all W3C GSP test expectations.)*

| Operation | `GspGraphTarget.defaultGraph` | Existing `GspNamedGraphTarget(g)` (`>= 1` triple) | Absent `GspNamedGraphTarget(g)` (`0` triples) |
| :--- | :--- | :--- | :--- |
| `get(target)` | Non-null snapshot (`isEmpty` if `0` triples) -> HTTP `200 OK` | Non-null snapshot -> HTTP `200 OK` | `null` -> HTTP `404 Not Found` |
| `head(target)` | `GraphHeadInfo(minimumProfile)` -> HTTP `200 OK` | `GraphHeadInfo(minimumProfile)` -> HTTP `200 OK` | `null` -> HTTP `404 Not Found` |
| `put(target, nonEmpty)` | Replaces triples, returns `updated` -> HTTP `204 No Content` | Replaces triples, returns `updated` -> HTTP `204 No Content` | Creates graph, returns `created` -> HTTP `201 Created` |
| `put(target, empty)` | Clears triples, returns `updated` -> HTTP `204 No Content` | Clears & auto-prunes `g`, returns `updated` -> HTTP `204 No Content` | Remains absent, returns `updated` -> HTTP `204 No Content` |
| `merge(target, nonEmpty)` | Merges triples, returns `updated` -> HTTP `204 No Content` | Merges triples, returns `updated` -> HTTP `204 No Content` | Creates graph, returns `created` -> HTTP `201 Created` |
| `merge(target, empty)` | No-op, returns `updated` -> HTTP `204 No Content` | No-op, returns `updated` -> HTTP `204 No Content` | Remains absent, returns `updated` -> HTTP `204 No Content` |
| `delete(target)` | Clears triples, returns `deleted` -> HTTP `204 No Content` | Removes `g`, returns `deleted` -> HTTP `204 No Content` | Returns `notFound` -> HTTP `404 Not Found` |

### 3. Canonical `storeIri`, Indirect & Direct Addressing, and Base IRI Matrix

Both `GspHttpClient` and `GspHttpHandler` require an explicit `storeIri: Iri` validated at construction to be an absolute HTTP/HTTPS IRI with a non-empty `host`, no query component, no `.` or `..` dot segments, and valid `Uri` conversion (`ArgumentError.value` otherwise, catching `UnsupportedError` on IDN hosts or unsupported `Uri` constructs). The endpoint normalizes `storePath` (treating an empty URI path as `'/'`), `storePathPrefix` (ensuring a trailing `'/'` for child-path matching), and `storePrefix` (ensuring a trailing `'/'` on the IRI string).

*   **Server Request Routing and GSP §5.1 Precedence (`GspHttpHandler`):**
    1.  **Path Boundary Check (`404 Not Found`):** Normalize an empty incoming `requestUri.path` to `'/'` and compare against `storePath` and `storePathPrefix` (for example, `/gsp` and `/gsp/`, or `/rdf/store` and `/rdf/store/`):
        *   *Exact store-root match:* `reqPath == storePath` (`/gsp/` with no trailing segment when `storePath == '/gsp'` is treated as an empty child segment and rejected with `404 Not Found`).
        *   *Direct child-path match:* `reqPath != storePath`, `reqPath.startsWith(storePathPrefix)`, and the remaining relative path segment is non-empty. Sibling prefixes such as `/gsp-other` do not match and immediately return `404 Not Found`.
    2.  **HTTP Method Precedence Before Query or Fragment Validation (`405 Method Not Allowed`, GSP §5.1):**
        *   Case-sensitively check `method` (`GET`, `HEAD`, `PUT`, `POST`, `DELETE`). Any other verb (including `PATCH`, `OPTIONS`, or lowercase verbs) immediately returns `405 Method Not Allowed`—*before* inspecting query parameters or fragments—with `Allow: POST` when matching the bare store root without query parameters, or `Allow: GET, HEAD, PUT, POST, DELETE` otherwise.
        *   On bare store-root requests without query parameters, any method in `{GET, HEAD, PUT, DELETE}` lacks a graph target and returns `405 Method Not Allowed` with `Allow: POST`.
    3.  **Fragment Rejection & Target Identification ([gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart) + `package:iri`):**
        *   If `requestUri.hasFragment` is `true`, return `400 Bad Request`.
        *   *Direct Mode (non-empty child path):* If `requestUri.hasQuery` is `true`, return `400 Bad Request` (Direct graph requests do not accept `?default` or `?graph=`; query-bearing graph IRIs use Indirect mode per GSP §4.2). Reject literal `.` / `..` and case-insensitive percent-encoded dot segments (`%2e`, `%2e%2e`, `.%2e`, `%2e.`) with `400 Bad Request`. Apply **RFC 3987 §3.2 URI-to-IRI path decoding** via `IriReference.tryDecodeUriPath(relEncodedPath)` (implemented in `package:iri` without scheme or authority parsing, so paths such as `/gsp/urn:item:1`, `/gsp/1a:b`, or `/gsp///x` are never misparsed) before prepending `storePrefix`: decode maximal valid shortest-form UTF-8 `%80..%FF` sequences into Unicode characters *only* when allowed in `ipath` (`isUcschar` and not `isBidiControl`), leaving ASCII `%00..%7F` triplets, ill-formed `%80..%FF` triplets, and non-`ucschar`/`Bidi_Control` sequences percent-encoded. Validate the combined IRI via `IriReference.tryParse` and `.isAbsoluteIri`, returning `400 Bad Request` on failure or binding `GspGraphTarget.named(ref)`.
        *   *Indirect Mode (store-root path with query):* Split raw `requestUri.query` on `'&'` (never calling `requestUri.queryParameters`).
            *   If the query consists of the single token `'default'` (with no `'='` sign), bind `GspGraphTarget.defaultGraph`. (`?default=` or `?default=true` returns `400 Bad Request`.)
            *   If the query consists of a single non-empty `'graph=<rawVal>'` pair, percent-decode `<rawVal>` **once** as strict UTF-8 via `Uri.decodeComponent`. Literal `'+'` remains `U+002B`, `%2531` decodes once to `%31`, and `ArgumentError`/`FormatException` on invalid hex or UTF-8 maps to `400 Bad Request`. Validate the decoded string directly via `IriReference.tryParse` (never `Uri.parse`); if it is not an absolute fragment-free `Iri`, return `400 Bad Request`; otherwise bind `GspGraphTarget.named(ref)`.
            *   Any other query combination (`?`, `?default&graph=...`, duplicate `graph=`, or unknown keys) returns `400 Bad Request`.
*   **Client Outbound Request URI Construction (`GspHttpClient`):**
    *   `GspAddressingMode.indirect` (default): `GspGraphTarget.defaultGraph` formats `<storeUri>?default`; `GspGraphTarget.named(iri)` formats `<storeUri>?graph=${Uri.encodeComponent(iri.value)}` directly from `iri.value` (never calling `iri.toUri()`, so internationalized domain names in `iri` work without an IDNA encoder, while `+`, `&`, `=`, `#`, `%`, and non-ASCII UTF-8 bytes are percent-encoded once).
    *   `GspAddressingMode.direct` (opt-in): `GspGraphTarget.defaultGraph` still uses `<storeUri>?default` and `create(graph)` still sends `POST <storeUri>` (as GSP §4.1 Direct mode applies only to named graphs). For `GspGraphTarget.named(iri)`, `GspHttpClient` verifies `iri` is a query-free child of `storePrefix` without `.`/`..` segments, converts `iri.toUri()` (catching `UnsupportedError`), and verifies round-trip path fidelity (`uri.path` matches the expected percent-encoded IRI path) so `dart:core` `Uri` normalization cannot silently target a different graph key—throwing `ArgumentError.value` when Indirect mode is required.
*   **`baseIri` Resolution Matrix for `PUT` and `POST` Payloads:**

| Request Addressing Mode | `baseIri` Passed to RDF Payload Decoder | Store Commit Behavior |
| :--- | :--- | :--- |
| Direct `/gsp/<path>` | Reconstructed canonical target `Iri` (`<storeIri>/<decodedPath>`) | `PUT` -> `store.put(named(iri), staged)`; `POST` -> `store.merge(named(iri), staged)` (or `204` if body was `0` bytes) |
| Indirect `/gsp?graph=<iri>` | Single-pass decoded target `Iri` | `PUT` -> `store.put(named(iri), staged)`; `POST` -> `store.merge(named(iri), staged)` (or `204` if body was `0` bytes) |
| Indirect `/gsp?default` | Canonical `storeIri` | `PUT` -> `store.put(defaultGraph, staged)`; `POST` -> `store.merge(defaultGraph, staged)` (or `204` if body was `0` bytes) |
| Store-root `POST /gsp` | Canonical `storeIri` (per RFC 3986 §5.1.3) | If body is `0` bytes or `staged.isEmpty`, return `204 No Content`; else `mintedIri = await store.create(staged)` and return `201 Created` + `Location: <mintedIri.toUriString()>` |

### 4. Protocol-Neutral `RdfGraphMediaCodec` and RDF 1.2 `version=` Negotiation

Because `dart:convert` `Codec<Graph, String>` cannot accept per-request `baseIri` arguments, [rdf_graph_media_codec.dart](../../packages/sparql/lib/src/media/rdf_graph_media_codec.dart) defines `RdfGraphMediaCodec` as a `sealed` hierarchy with independent `const` implementations so `dart2js -O1` eliminates unused codecs:

```dart
/// Protocol-neutral HTTP media-type adapter for RDF [Graph] payloads, shared
/// across GSP (`0.1.0`) and SPARQL Protocol `CONSTRUCT`/`DESCRIBE` (`0.2.0`).
sealed class RdfGraphMediaCodec {
  const RdfGraphMediaCodec._();

  /// W3C RDF 1.1 & 1.2 Turtle (`text/turtle`, `.ttl`).
  static const RdfGraphMediaCodec turtle = ...;

  /// W3C RDF 1.1 & 1.2 N-Triples (`application/n-triples`, `.nt`; also accepts
  /// legacy `text/plain` when decoding).
  static const RdfGraphMediaCodec ntriples = ...;

  /// Default ordered codec list (`turtle` preferred over `ntriples`).
  static const List<RdfGraphMediaCodec> defaultCodecs = <RdfGraphMediaCodec>[
    turtle,
    ntriples,
  ];

  String get primaryMimeType;
  List<String> get additionalMimeTypes;
  List<String> get fileExtensions;

  void decodeInto(String input, Graph target, {Iri? baseIri});
  Stream<List<int>> encodeUtf8Stream(Graph graph);
}
```

*   **Lazy ~32 KB Outbound Chunk Streaming:** `encodeUtf8Stream` binds `Stream.value(graph)` lazily on `listen()` through `const TurtleEncoder().fuse(utf8.encoder)` or `const NTriplesEncoder().fuse(utf8.encoder)`, emitting UTF-8 byte chunks in ~32 KB batches without materializing a contiguous whole-graph `String` or emitting unsolicited inline `VERSION` directives.
*   **RFC 9110 Content Negotiation and Conditional RDF 1.2 `version=` Handling ([content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart)):**
    *   *Inbound `Content-Type` (`PUT` / `POST`):*
        *   If `Content-Type` is absent: a `0`-byte `POST` body returns `204 No Content` per GSP §5.5; any non-empty `POST` or any `PUT` without `Content-Type` returns `415 Unsupported Media Type`.
        *   When present, `Content-Type` is parsed via `MediaType.parse` (`package:http_parser`), returning `400 Bad Request` on malformed syntax.
        *   If `charset` is present and not `utf-8`, or if `version` is present and not in `{'1.1', '1.2-basic', '1.2'}`, return `415 Unsupported Media Type`.
        *   For `PUT` or non-multipart `POST` with an unsupported media type, return `415 Unsupported Media Type` *before* checking for a `0`-byte body; a valid non-multipart `0`-byte `POST` returns `204 No Content`.
        *   When `version` pins `'1.1'` or `'1.2-basic'`, verify after decoding into the staged graph that its `minimumProfile` does not exceed the pinned profile (returning `400 Bad Request` if a payload declaring `version=1.1` contains RDF 1.2 triple terms or directional literals).
    *   *Outbound `Accept` (`GET` / `HEAD`):*
        *   Missing or empty `Accept` selects `codecs.first` (`text/turtle`). Validate `Accept` syntax *before* querying `store.get`/`store.head`: non-ASCII headers, invalid `*/subtype` ranges, duplicate/quoted/malformed `q=` weights (`0`..`1` with `<= 3` fractional digits), or malformed media-range syntax return `400 Bad Request`.
        *   Split comma-separated media ranges outside `"..."` quoted strings and split each range at `;q=` before `accept-ext` parameters. `negotiateOutboundCodec` matches strictly against each codec's `primaryMimeType` (`additionalMimeTypes` such as `text/plain` apply only to inbound `Content-Type` decoding) and excludes any range carrying unrecognized media parameters (other than `charset` and `version`) prior to `;q=`.
        *   Per RFC 9110 §12.5.1, resolve each codec's most specific matching `Accept` range first (ranking `*/*` < `type/*` < `type/subtype` < `type/subtype` with explicit `charset`/`version` parameters), excluding ranges with incompatible `charset`, unknown `version`, or `version` lower than `graphMinimumProfile`. If a codec's winning range has `q == 0` (or no range matches), exclude that codec; rank surviving codecs by `(q, specificity, -codecIndex)`, returning `406 Not Acceptable` with `Vary: Accept` if none remain.
        *   *Conditional `version=` formatting:* Response `Content-Type` formats as `'$primaryMimeType; charset=utf-8'` when `graphMinimumProfile == RdfVersionProfile.rdf11` and the winning `Accept` range did not explicitly request `version=`, and appends `'; version=$effectiveVersionLabel'` (`max(graphMinimumProfile, pinnedVersion)`) whenever `graphMinimumProfile != RdfVersionProfile.rdf11` or the winning `Accept` range explicitly included `version=`. Every `200`, `404`, and `406` response to `GET` or `HEAD` includes `Vary: Accept`.

### 5. Plain-Parameter `GspHttpHandler` and Bounded `multipart/form-data` Pipeline

To avoid `http.BaseRequest.finalize()` lazy-header mutations, `MockClient.streaming` double-finalization `StateError`s, and `StreamedRequest` deadlocks, `GspHttpHandler` operates on plain HTTP primitives, normalizes incoming request headers case-insensitively, and stores `GspResponse.headers` as an `UnmodifiableMapView` backed by a `CaseInsensitiveMap<String>` with lowercase canonical keys:

```dart
/// Immutable HTTP response produced by [GspHttpHandler.handle].
final class GspResponse {
  final int statusCode;

  /// Unmodifiable case-insensitive HTTP headers serialized with lowercase
  /// canonical keys.
  final Map<String, String> headers;

  /// Outbound response body byte stream (empty on `HEAD`, `201`, `204`, `4xx`).
  final Stream<List<int>> body;

  GspResponse({
    required this.statusCode,
    Map<String, String> headers = const <String, String>{},
    Stream<List<int>> body = const Stream<List<int>>.empty(),
  });
}

/// Framework-neutral W3C SPARQL 1.2 Graph Store Protocol HTTP server handler.
final class GspHttpHandler {
  static const int defaultMaxPayloadBytes = 16 * 1024 * 1024; // 16 MiB
  static const int defaultMaxMultipartParts = 64;

  final GraphStore store;
  final Iri storeIri;
  final List<RdfGraphMediaCodec> codecs;
  final int maxPayloadBytes;
  final int maxMultipartParts;

  GspHttpHandler({
    required this.store,
    required this.storeIri,
    List<RdfGraphMediaCodec> codecs = RdfGraphMediaCodec.defaultCodecs,
    this.maxPayloadBytes = defaultMaxPayloadBytes,
    this.maxMultipartParts = defaultMaxMultipartParts,
  }) : codecs = List<RdfGraphMediaCodec>.unmodifiable(codecs);

  Future<GspResponse> handle(
    String method,
    Uri requestUri,
    Map<String, String> headers,
    Stream<List<int>> body,
  );
}
```

*   **Bounded `POST multipart/form-data` Ingestion ([multipart_decoder.dart](../../packages/sparql/lib/src/gsp/server/multipart_decoder.dart)):**

```text
  Incoming Stream<List<int>> body
       │
       ▼
  [1] Validate method == 'POST' (PUT + multipart/form-data ─► 415 Unsupported Media Type)
      & validate RFC 2046 boundary: 1..70 permitted ASCII chars, no trailing space (─► 400)
       │
       ▼
  [2] Bounded Byte Collector (maxPayloadBytes = 16 MiB, plus Content-Length fast-fail)
      • Cancels upstream subscription immediately on overflow ─► 413 Content Too Large
      • Materializes a single Uint8List; 0-byte multipart/form-data ─► 400 Bad Request
       │
       ▼
  [3] Synchronous Pure-Dart RFC 7578 / RFC 2046 §5.1.1 Slice Scanner (no package:mime)
      • Matches --boundary ([ \t]*\r\n or --[ \t]*(?:\r\n|$)), rejects malformed headers/CRLF ─► 400
      • Decodes \r\n-delimited UTF-8 headers (rejecting C1/ASCII controls & non-ASCII Content-Type ─► 400)
      • Parses Content-Disposition via quote-aware RFC 7578 §4.2/§5.1.2 parser (UTF-8 quoted values, required name=)
       │
       ▼
  [4] Per-Part Loop (1 <= count <= maxMultipartParts = 64, else 0 ─► 400 / >64 ─► 413)
      • Require Content-Disposition: form-data; name="..." (─► 400)
      • Resolve codec: explicit part Content-Type (≠ application/octet-stream; unsupported ─► 415)
        else filename/name extension (.ttl / .nt) over registered codecs (non-file controls without
        Content-Type/filename/RDF-ext skipped; 0 RDF parts ─► 400; unmatched filename/.octet-stream ─► 400/415)
      • Decode UTF-8 strictly over zero-copy Uint8List.sublistView ─► decodeInto
        (temporary InMemoryGraph when version= pinned; fresh blank-node scope per part)
       │
       ▼
  [5] Atomic Commit to GraphStore
      • Store-root POST /gsp: stagedGraph.isEmpty ? 204 No Content
                              : store.create(stagedGraph) ─► 201 Created + Location
      • Target POST (?default | ?graph= | Direct): store.merge(target, stagedGraph) ─► 201 / 204
```

*   **Draining Unused Request Bodies:** On matched-path early rejections (`400`, `405`, `406`, `413`, `415`, and absent-graph `404`) and body-less methods (`GET`, `HEAD`, `DELETE`), `0.1.0`'s `GspHttpHandler` attaches and immediately cancels a listener on `body` (ignoring already-listened streams) so upstream `dart:io`, `shelf`, or `MockClient.streaming` byte controllers never leak paused streams *(updated in `0.3.0` per [sparql_protocol_server.md](./sparql_protocol_server.md) so `404` path-mismatch returns exit prior to listening to or cancelling `body`, and hardened in `0.4.0` per [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md) so `GET`, `HEAD`, and `DELETE` probe `body` with `maxBytes: 0` and reject unexpected payload bytes or stream errors with `400` and stalls with `503`)*.

### 6. Symmetric Client Quotas, Resource Ownership, and Redacted Diagnostics

*   **`GspHttpClient` ([gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart)):**
    *   Implements `GraphStore` (`get`, `head`, `put`, `merge`, `create`, `delete`, `close`), allowing any code written against `GraphStore` to switch between `InMemoryGraphStore` and a remote HTTP triple store without changing call sites.
    *   *Constructor & `http.Client` Ownership:*
        ```dart
        enum GspAddressingMode { indirect, direct }

        final class GspHttpClient implements GraphStore {
          static const int defaultMaxResponseBytes = 16 * 1024 * 1024; // 16 MiB

          final Iri storeIri;
          final GspAddressingMode addressingMode;
          final List<RdfGraphMediaCodec> codecs;
          final RdfGraphMediaCodec writeCodec;
          final int maxResponseBytes;
          final bool closeInnerClient;

          GspHttpClient({
            required this.storeIri,
            http.Client? httpClient,
            bool? closeInnerClient,
            this.addressingMode = GspAddressingMode.indirect,
            List<RdfGraphMediaCodec> codecs = RdfGraphMediaCodec.defaultCodecs,
            RdfGraphMediaCodec? writeCodec,
            this.maxResponseBytes = defaultMaxResponseBytes,
            Map<String, String> defaultHeaders = const <String, String>{},
          }) : codecs = List<RdfGraphMediaCodec>.unmodifiable(codecs), ...;
        }
        ```
        When `httpClient == null`, `GspHttpClient` allocates an internal `http.Client()` and sets `closeInnerClient = closeInnerClient ?? true`. When a caller injects a shared `httpClient`, `closeInnerClient` defaults to `false` unless explicitly set to `true`. `writeCodec` defaults to `codecs.first` (avoiding direct references to `RdfGraphMediaCodec.turtle` so single-codec web clients tree-shake unused codecs), and `defaultHeaders` is stored unmodifiably and applied before per-request protocol headers (`Accept`, `Content-Type`).
    *   *Bounded Streaming & Socket Cleanup:* Outbound writes (`put`, `merge`, `create`) assemble `writeCodec.encodeUtf8Stream(graph)` chunks into `http.Request.bodyBytes` (supplying an exact `Content-Length` without whole-graph `String` allocation or `StreamedRequest` deadlocks). Every request sends via `http.Client.send` inside a `try`/`finally` helper that normalizes `response.headers` case-insensitively, wraps `200 OK` `get` response streams in `ByteBudgetTransformer(maxResponseBytes)` (throwing `GraphStoreQuotaException` if exceeded), bounds `4xx`/`5xx` error-body excerpt reads to `<= 1024` bytes, and drains/cancels `response.stream` on every exit or `FormatException`.
    *   *Status Mapping:*
        *   `get` / `head`: `200 OK` -> decoded `UnmodifiableGraphView` (resolving relative IRIs against `target == defaultGraph ? storeIri : target.iri`) / `GraphHeadInfo` (deriving `minimumProfile` from response `Content-Type` `version=`, defaulting to `RdfVersionProfile.rdf11`); `404 Not Found` -> `null`; any missing/malformed/unsupported `200 OK` `Content-Type`, UTF-8/RDF `FormatException`, or `version=` profile mismatch -> `GraphStoreFormatException`; any other status -> `GraphStoreStatusException`.
        *   `put` / `merge`: `201 Created` -> `GraphWriteOutcome.created`; `200 OK`, `202 Accepted`, or `204 No Content` -> `GraphWriteOutcome.updated`; any other status -> `GraphStoreStatusException`.
        *   `create`: requires `graph.isNotEmpty` (`ArgumentError.value` otherwise); expects `201 Created` with a non-empty `Location` header, converts `location` via `IriReference.tryParseUriReference` (RFC 3987 §3.2 URI-reference-to-IRI-reference decoding), resolves against `storeIri` via `storeIri.resolve(parsedRef)`, and validates `resolved.isAbsoluteIri && resolved != storeIri` (missing, syntactically invalid, self-referential, or `#fragment`-bearing `Location` throws `GraphStoreFormatException`).
        *   `delete`: `200 OK`, `202 Accepted`, or `204 No Content` -> `GraphDeleteOutcome.deleted`; `404 Not Found` -> `GraphDeleteOutcome.notFound`; any other status -> `GraphStoreStatusException`.
*   **Credential-Redacted Exception Hierarchy (`package:rdf_dart` `formatDiagnosticExcerpt`):**
    *   `sealed class GraphStoreException implements SparqlException` ([gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart); initially `implements Exception` in `0.1.0`, widened to `SparqlException` in `0.2.0` per [sparql_protocol.md](./sparql_protocol.md)) exposes `String message` and `final String redactedTarget`. Both `redactedTarget` and error excerpts use `formatDiagnosticExcerpt` exported from `package:rdf_dart` ([diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart#L114-L385)), which masks both literal `//userinfo@` and percent-encoded `%2F%2F...%40` authority spans (terminating percent-encoded scans at `%2F`, `%3F`, `%23`, `&`, `+`, whitespace, or literal/SPARQL delimiters) as `//***@` / `%2F%2F***%40` prior to window truncation, caps the input excerpt window to `maxCodeUnits: 120` UTF-16 code units (before `\uXXXX` control-character escaping and `'...'` ellipsis) without splitting surrogate pairs, and escapes ASCII/C1 controls, unpaired surrogates, noncharacters, and the 12 Unicode `Bidi_Control` code points:
        *   `GraphStoreStatusException` (`statusCode`, `method`, `redactedTarget`, `responseExcerpt` formatted with `maxCodeUnits: 120`).
        *   `GraphStoreFormatException` (`method`, `redactedTarget`, `causeMessage` sanitized).
        *   `GraphStoreQuotaException` (`limitName` — `'maxResponseBytes'` on `GspHttpClient`, `maxAllowed`, `observed`, `redactedTarget`).
        *   `GraphStoreTransportException` (`method`, `redactedTarget`, `causeMessage` sanitized—wrapping `http.ClientException` without leaking raw `Uri` userinfo).

### 7. Hermetic W3C GSP Test Codegen (`14 / 14` Scripts)

Following and reusing the offline W3C test generation infrastructure in [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart), [generate_w3c_gsp_tests.dart](../../packages/sparql/tool/generate_w3c_gsp_tests.dart) (supporting `--check` in CI) uses `package:rdf_dart/turtle.dart` to parse [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest.ttl) (`mf:include`), [manifest-indirect.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest-indirect.ttl), and [manifest-direct.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest-direct.ttl) into [w3c_gsp_test.dart](../../packages/sparql/test/w3c_gsp_test.dart):

*   **Capturing Unlinked `gsp:head_non_existing_direct`:** In `manifest-direct.ttl`, `mf:entries` lists only 4 tests while lines 444–468 define `gsp:head_non_existing_direct` (`?t rdf:type mf:GraphStoreProtocolTest`). The generator collects ordered `mf:entries` first and appends any additional `?t rdf:type mf:GraphStoreProtocolTest` subjects sorted by IRI code point so all **14** scripts (`9` indirect + `5` direct) are generated deterministically.
*   **Exact Wire Reproduction Without OS Sockets:** Each generated test instantiates a fresh `InMemoryGraphStore` and `GspHttpHandler(store: store, storeIri: Iri.parse('http://www.example/gsp'))`, wires it into `MockClient.streaming` (`package:http/testing.dart`), and executes each `ht:Request` step in sequence:
    *   Preserves `\r\n` (`\x0D\x0A`) escapes verbatim inside `cnt:chars` strings and assigns `request.bodyBytes = utf8.encode(...)` so `multipart/form-data` bodies and `Content-Type` headers in `gsp:post_get_post_get_indirect` and `gsp:post_get_post_get_direct` remain unmodified RFC 7578 streams.
    *   Tracks `$LOCATION$` across requests within a connection when `mf:expectedLocation "$LOCATION$"` is present (`gsp:post_get_new_graph`), substituting the raw `Location` response header into both subsequent `ht:absolutePath` templates (`/gsp?graph=$LOCATION$`) and subsequent request `cnt:chars` bodies per `manifest.ttl`.
    *   Evaluates multi-valued `mf:expectedStatus` predicates (`hts:OK`, `hts:Created`, `hts:Accepted`, `hts:NoContent`, `hts:NotFound`) as set membership, verifies expected response headers case-insensitively, asserts empty body on `HEAD`, and compares expected vs. actual RDF response bodies via `areGraphsIsomorphic` (`package:rdf_dart/isomorphism.dart`, passing the step's effective request IRI as `baseIri` for Turtle decoding).

## Risks & Mitigations

*   **Malformed `multipart/form-data` Framing, Header Floods, and Boundary Injection:**
    *   *Risk:* Malformed CRLF sequences, unclosed boundaries, empty or `> 70`-character boundaries, or oversized part headers can cause unbounded buffering or parser hangs.
    *   *Mitigation:* Validate RFC 2046 boundary syntax (`1..70` permitted ASCII characters) upfront, collect inbound bytes via a single bounded reader (`maxPayloadBytes`, cancelling immediately on overflow -> `413 Content Too Large`) before parsing, and run a synchronous pure-Dart RFC 7578 slice scanner over the bounded `Uint8List` (without `package:mime`) so malformed headers/CRLF deterministically return `400 Bad Request` with zero stream deadlock risk.
*   **~15x–25x Inbound Heap Amplification on Large `Graph` Payloads:**
    *   *Risk:* Decoding a `16 MiB` Turtle/N-Triples payload into a contiguous `String` alongside an indexed `InMemoryGraph` and copying into `InMemoryGraphStore` peaks at ~200–400 MiB RAM—a potential OOM vector on `dart2wasm` or memory-constrained serverless containers.
    *   *Mitigation:* Callers in memory-constrained runtimes should configure smaller `maxPayloadBytes` / `maxResponseBytes` limits (e.g., `1–4 MiB`); `GspHttpHandler` and `GspHttpClient` also release the decoded `String` buffer prior to committing to `GraphStore` and enforce strict byte quotas before parsing.
*   **Silent Graph-Key Drift Between Indirect, Direct, and Reverse-Proxy Requests:**
    *   *Risk:* Using `Uri.queryParameters` turns `+` into space, re-parsing decoded `?graph=` values with `Uri.parse` collapses `%2531` to `1`, Direct paths carry `%E9%A4%A8` while Indirect `?graph=` carries `館`, `dart:core` `Uri` unescapes unreserved `%HH` octets or collapses `..` segments in Direct mode, and reverse proxies rewrite `requestUri.host` to internal addresses.
    *   *Mitigation:* Require canonical `storeIri: Iri` on `GspHttpHandler` and `GspHttpClient`, decode Indirect `?graph=` once via `Uri.decodeComponent` into `IriReference.tryParse` + `.isAbsoluteIri`, apply `package:iri` RFC 3987 §3.2 `ucschar` URI-to-IRI decoding on Direct paths and `Location` headers, reject `.`/`..` segments, verify Direct-mode `iri.toUri()` round-trip path fidelity on `GspHttpClient`, and format outbound Indirect `?graph=` via `Uri.encodeComponent(iri.value)`.
*   **Mid-Stream `ConcurrentModificationError` on Live `Dataset` Views:**
    *   *Risk:* Streaming `InMemoryDataset.defaultGraph` or `namedGraph` directly across async UTF-8 chunks throws `ConcurrentModificationError` after `200 OK` headers are sent if a concurrent request mutates the store.
    *   *Mitigation:* `InMemoryGraphStore.get` returns `UnmodifiableGraphView(InMemoryGraph(source.triples))`, detaching outbound `GET` serialization from subsequent writes while `head` inspects `minimumProfile` in `O(1)` without copying triples.
*   **W3C RDF 1.1 `Content-Type` Breakage From Unconditional RDF 1.2 `version=` Emission:**
    *   *Risk:* Always appending `; version=1.1` to `Content-Type` or emitting `VERSION "1.1"` in N-Triples fails W3C GSP assertions expecting `text/turtle; charset=utf-8` and violates Canonical N-Triples.
    *   *Mitigation:* Emit `; version=${effectiveProfile.label}` only when `minimumProfile != RdfVersionProfile.rdf11` (or when `Accept` explicitly requests `version=`), and keep `TurtleEncoder` / `NTriplesEncoder` at their default `const` settings without inline `VERSION` directives.
*   **Accidental Retention of Unused Codecs or Server Symbols in Web Client Bundles:**
    *   *Risk:* Sharing a `switch`-based codec registry or importing server stores in `gsp_client.dart` retains `InMemoryDataset` and `TurtleDecoder`/`TurtleEncoder` in `dart2js`/`dart2wasm` client bundles.
    *   *Mitigation:* Implement `RdfGraphMediaCodec` as polymorphic `const` subclasses, default `GspHttpClient.writeCodec` to `codecs.first`, and enforce symbol exclusion in [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) via `dart compile js -O1`.

## Alternatives Considered

### Alternative A: Implementing OWL 2 RL Entailment in `package:rdf_dart` Before `packages/sparql`

*   **Pros:** Extends `package:rdf_dart/reasoner.dart` ([rdf_dart_reasoner.md](./rdf_dart_reasoner.md)) directly without introducing a new workspace package or HTTP dependencies.
*   **Cons:** OWL 2 RL requires ~75 rules across class axioms, property chains (`LIST[...]`), dynamic mid-saturation `owl:sameAs` Union-Find congruence closure, and ~10 inconsistency witness classes (~8–12 engineering days) while leaving the workspace unable to exchange RDF graphs over HTTP.
*   **Reason for Rejection:** GSP (`0.1.0`) is a ~4–5 day milestone that enables HTTP RDF graph exchange and exercises `package:rdf_dart`'s codecs and IRI contracts across a real package boundary while the monorepo remains private.

### Alternative B: Narrow Package Naming (`package:rdf_gsp` or `package:sparql_gsp`) Instead of Multi-Barrel `package:sparql`

*   **Pros:** Makes the `0.1.0` package name match its initial single-specification scope.
*   **Cons:** Forces a second sibling HTTP protocol package as soon as `0.2.0` adds the W3C SPARQL 1.2 Protocol (`?query=`, `?update=`) and Query Results JSON/CSV/TSV codecs—even though both specifications target the same triple-store servers and share endpoint-IRI handling, `Accept`/`Content-Type` negotiation, byte quotas, and credential-redacted diagnostics.
*   **Reason for Rejection:** Using `package:sparql` with isolated entry-point barrels (`sparql.dart`, `gsp.dart`, `gsp_client.dart`, `gsp_server.dart`) avoids micro-package duplication while keeping each import's compiled bundle strictly scoped.

### Alternative C: Passing `package:rdf_dart` `Dataset` Directly to `GspHttpHandler` Without an Async `GraphStore` Interface

*   **Pros:** Eliminates `GraphStore`, `GspGraphTarget`, `InMemoryGraphStore`, and outcome enums.
*   **Cons:** `Dataset` ([dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart)) is synchronous (blocking persistent disk or remote proxy backends), permits `BlankNode` graph names and `GraphTarget.all` wildcards illegal in GSP, exposes live `ModCheckedIterable` views that throw `ConcurrentModificationError` during async chunked HTTP streaming, and provides no atomic creation/deletion outcome (`201` vs. `204` vs. `404`) or store-root `POST` graph-minting contract.
*   **Reason for Rejection:** A small asynchronous `GraphStore` interface with `GspGraphTarget` and snapshot isolation decouples HTTP protocol handling from storage backends and lets `GspHttpClient` implement the same `GraphStore` contract as `InMemoryGraphStore`.

### Alternative D: Retaining Empty Named Graphs via a Sidecar `Set<Iri>` on `InMemoryGraphStore`

*   **Pros:** Allows `PUT` with a zero-triple payload to create a persistent empty named graph that subsequently responds `200 OK` on `GET` and `204 No Content` on repeated `DELETE`.
*   **Cons:** Introduces divergent state between `InMemoryGraphStore` and `InMemoryDataset` (which auto-prunes empty named graphs), conflicts with GSP §5.5's `204 No Content` rule on empty `POST` bodies, and diverges from persistent quad stores such as Oxigraph where named graphs exist if and only if at least one quad carries that graph name.
*   **Reason for Rejection:** All `14` W3C GSP conformance test scripts (including `gsp:put_delete_get_delete_indirect` and `gsp:put_delete_get_delete_direct`, which permit `404` or `200`/`204` on repeated `DELETE` under GSP §5.4 `SHOULD` latitude) pass under quad-store semantics without auxiliary state.

### Alternative E: Single HTTP Barrel, `http.BaseRequest` Server Inputs, and Client `MultipartRequest` Helpers

*   **Pros:** Reduces barrel count and reuses `package:http` request/multipart classes symmetrically on client and server.
*   **Cons:** Combining client and server in one barrel risks retaining server handlers and `InMemoryDataset` in browser builds; typing `GspHttpHandler` on `http.BaseRequest` hits `MultipartRequest.finalize()` lazy boundary header generation, `MockClient.streaming` double-`finalize()` `StateError` crashes, and `StreamedRequest` deadlocks; and client-side `multipart/form-data` adds wire framing overhead for Dart callers that already combine `Graph` instances in memory.
*   **Reason for Rejection:** Four barrels, plain incoming server parameters `(method, requestUri, headers, body)`, and server-only `multipart/form-data` avoid `package:http` request-finalization constraints and keep client web bundles minimal.

### Alternative F: Binding `GspHttpHandler` Directly to `package:shelf` or `dart:io` `HttpServer`

*   **Pros:** Eliminates `GspResponse` for callers already using `package:shelf` on the Dart VM.
*   **Cons:** `dart:io` `HttpServer` cannot compile to `dart2js` or `dart2wasm` (preventing hermetic cross-platform execution of the W3C GSP test suite in Chrome/Wasm), while coupling `package:sparql` directly to `package:shelf` adds an unnecessary server-library dependency for non-`shelf` runtimes (such as `dart_frog`, `relic`, Cloudflare Workers/Wasm Fetch handlers, or embedded test harnesses).
*   **Reason for Rejection:** Typing `GspHttpHandler` over `(String method, Uri requestUri, Map<String, String> headers, Stream<List<int>> body)` runs across `vm`, `dart2js`, and `dart2wasm` via `MockClient.streaming` and adapts to `package:shelf` or `dart:io` in ~15 lines of downstream adapter code.

## Non-Functional Requirements

*   **Security, Resource Quotas, and Diagnostic Privacy:**
    *   *Inbound & Outbound Byte Quotas:* `GspHttpHandler` enforces `maxPayloadBytes` (`defaultMaxPayloadBytes = 16 MiB`, validated `> 0` via `RangeError.value`) via a bounded `Uint8List` collector (plus `Content-Length` fast-fail) prior to `multipart/form-data` and RDF decoding—returning `413 Content Too Large` and immediately cancelling the request body subscription—alongside `maxMultipartParts` (`defaultMaxMultipartParts = 64` -> `413`) and RFC 2046 `1..70` ASCII boundary checks (`400`). `GspHttpClient` enforces `maxResponseBytes` (`defaultMaxResponseBytes = 16 MiB` -> `GraphStoreQuotaException`) and drains/cancels `StreamedResponse.stream` in `finally` across all exit paths.
    *   *Synchronous Bounded Multipart Parsing:* Parsing `multipart/form-data` over a bounded `Uint8List` without `package:mime` prevents synchronous `onData` throws from escaping `await for` blocks as uncaught zone errors.
    *   *Credential & Log-Injection Redaction:* `formatDiagnosticExcerpt` (exported from `package:rdf_dart`) masks both literal `//userinfo@` and percent-encoded `%2F%2F...%40` credentials as `//***@` / `%2F%2F***%40` prior to window truncation, caps the input excerpt window to `maxCodeUnits: 120` UTF-16 code units (prior to `\uXXXX` escaping and `'...'` ellipsis) without splitting surrogate pairs, and escapes ASCII/C1 controls, unpaired surrogates, noncharacters, and all 12 Unicode `Bidi_Control` code points across `GraphStoreException` messages.
*   **Performance, Streaming, and Concurrency:**
    *   `InMemoryGraphStore.head` executes in `O(1)` time and `O(1)` allocations using `InMemoryGraph.minimumProfile`.
    *   Outbound `GET` responses stream lazily on `listen()` in ~32 KB UTF-8 chunks (`TurtleEncoder` / `NTriplesEncoder` fused with `utf8.encoder`) without allocating a contiguous whole-graph `String`.
    *   Snapshot isolation on `GraphStore` (`get`, `put`, `merge`, `create`) guarantees zero `ConcurrentModificationError` failures when reads and writes interleave across async event-loop turns.
*   **Cross-Runtime Determinism & Bundle Retention:**
    *   All unit, adversarial, and W3C GSP conformance suites execute without OS sockets across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   `dart compile js -O1` verification enforces: (1) `lib/sparql.dart` retains zero `package:http` or `InMemoryDataset` symbols; (2) `lib/gsp_client.dart` retains zero `GspHttpHandler` or `InMemoryDataset` symbols; and (3) `GspHttpClient` configured with `const [RdfGraphMediaCodec.ntriples]` retains `NTriplesDecoder`/`NTriplesEncoder` while excluding `TurtleDecoder` and `TurtleEncoder`.

## Additional Resources

*   *(Note: `./specs/` holds untracked local specification and test-suite copies excluded by [.gitignore](../../.gitignore); use the upstream W3C / GitHub links below on clean checkouts.)*
*   W3C SPARQL 1.2 Graph Store Protocol: [online draft](https://www.w3.org/TR/sparql12-graph-store-protocol/) | [local HTML copy](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html)
*   W3C GSP Conformance Test Suite (`14` scripts across Indirect and Direct manifests): [upstream repository](https://github.com/w3c/rdf-tests/tree/main/sparql/sparql11/graph-store-protocol) | [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest.ttl) | [manifest-indirect.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest-indirect.ttl) | [manifest-direct.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest-direct.ttl)
*   IETF RFCs: [RFC 3987 (IRIs)](https://www.rfc-editor.org/info/rfc3987/), [RFC 7578 (`multipart/form-data`)](https://www.rfc-editor.org/info/rfc7578/), [RFC 2046 §5.1.1 (MIME Multipart Boundaries)](https://www.rfc-editor.org/info/rfc2046/), [RFC 9110 (HTTP Semantics)](https://httpwg.org/specs/rfc9110.html)
*   Workspace design documents: [iri.md](./iri.md), [xsd.md](./xsd.md), [rdf_dart.md](./rdf_dart.md), [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md), [rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md), [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md), [rdf_dart_reasoner.md](./rdf_dart_reasoner.md)

## Future Improvements

*   **`packages/sparql` `0.2.0` — SPARQL 1.2 Protocol & Query Results Formats:** Add [results_json.dart](../../packages/sparql/lib/results_json.dart) (`application/sparql-results+json`), `lib/results_csv_tsv.dart` (`text/csv`, `text/tab-separated-values`), and `lib/protocol.dart` (`?query=`, `application/sparql-query`, `application/sparql-update`), reusing `RdfGraphMediaCodec` for `CONSTRUCT`/`DESCRIBE` responses, strict UTF-8 query encoding, byte quotas, and `GraphStoreException` redaction *(delivered for W3C SPARQL 1.2 Protocol HTTP clients in [protocol_client.dart](../../packages/sparql/lib/protocol_client.dart) and Query Results JSON in [results_json.dart](../../packages/sparql/lib/results_json.dart) in `0.2.0` per [sparql_protocol.md](./sparql_protocol.md), extended with [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) in `0.3.0` per [sparql_protocol_server.md](./sparql_protocol_server.md) and IETF RFC 10008 HTTP `QUERY` + [service_description.dart](../../packages/sparql/lib/service_description.dart) in `0.4.0` per [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md); streaming TSV deferred to `0.5.0+` and lossy CSV excluded)*.
*   **Persistent Quad-Store Implementations (`OxigraphGraphStore`):** Implement `GraphStore` over an FFI-backed Oxigraph quad store or SQLite/IndexedDB backend without changing `GspHttpHandler` or application call sites *(delivered for `OxigraphStore implements GraphStore` across in-memory and persistent RocksDB stores, passing `14/14` W3C GSP scripts, in `package:oxigraph` `0.3.0` per [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md))*.
*   **RDF 1.2 Canonicalization & HTTP Conditional Requests (`ETag` / `If-Match`):** Once W3C standardizes canonicalization over RDF 1.2 triple terms and directional literals, extend `GraphHeadInfo` and `GspHttpHandler` with opt-in `ETag`, `If-Match`, and `If-None-Match` concurrency guards.
*   **`HTTP PATCH` Graph Updates (GSP §5.7):** Support `PATCH` requests carrying SPARQL 1.2 Update or RDF Patch payloads once an update evaluator lands in the workspace.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is partitioned into **4 incremental phases** across **39 target files** (`30` created manually, `1` generated, and `8` modified), leaving the workspace compiling and passing tests at the end of every phase. Workspace [analysis_options.yaml](../../analysis_options.yaml) enforces `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true`, `implementation_imports: error`, `prefer_final_locals: true`, and `public_member_api_docs: true` (requiring `///` dartdoc comments on all non-private declarations, including under `lib/src/`).

### Phase 1: Workspace Scaffold, Shared IRI/Diagnostics Helpers, & Transport-Free `GraphStore`

#### 1. [pubspec.yaml](../../pubspec.yaml) (Modify)

*   **Type / Scope:** Root Dart Pub Workspace manifest.
*   **Rationale:** Registers `packages/sparql` in the shared workspace resolution graph so `dart pub get`, `dart analyze`, and `dart format` cover the new package.
*   **Proposed Changes:** Append `- packages/sparql` under `workspace:` alongside `packages/iri`, `packages/xsd`, and `packages/rdf_dart`.

#### 2. [pubspec.yaml](../../packages/sparql/pubspec.yaml) (Create)

*   **Type / Scope:** Package manifest and dependency configuration.
*   **Rationale:** Declares `package:sparql` (`0.1.0`) with workspace resolution, pub-compliant metadata (`description` within `60..180` characters, `<= 5` `topics`), and first-party HTTP dependencies (no `package:mime` dependency).
*   **Proposed Changes:**
    *   Set `name: sparql`, `version: 0.1.0`, `description: "W3C SPARQL 1.2 Graph Store Protocol client, framework-neutral HTTP server handler, and asynchronous GraphStore contracts for Dart."` (`130` chars), `repository: https://github.com/dropbear-software/rdf_dart`, `issue_tracker: https://github.com/dropbear-software/rdf_dart/issues`, `topics: [rdf, sparql, linked-data, semantic-web, graph-store]`, `resolution: workspace`, and `environment: sdk: ^3.14.0`.
    *   Declare `dependencies:` `http: ^1.6.0`, `http_parser: ^4.1.2`, `iri: ^1.0.0`, `rdf_dart: ^0.5.0`; declare `dev_dependencies:` `lints: ^6.1.0`, `test: ^1.32.0`.

#### 3. [analysis_options.yaml](../../packages/sparql/analysis_options.yaml) (Create)

*   **Type / Scope:** Package analyzer and linter configuration.
*   **Rationale:** Inherits workspace strict static analysis rules matching [analysis_options.yaml](../../packages/rdf_dart/analysis_options.yaml).
*   **Proposed Changes:** Single line `include: ../../analysis_options.yaml`.

#### 4. [dartdoc_options.yaml](../../packages/sparql/dartdoc_options.yaml) (Create)

*   **Type / Scope:** Documentation validation configuration.
*   **Rationale:** Promotes broken links, orphaned files, and cross-barrel unresolved doc references to errors matching [dartdoc_options.yaml](../../packages/rdf_dart/dartdoc_options.yaml).
*   **Proposed Changes:** Mirror the four `dartdoc: errors:` entries (`broken-link`, `missing-from-search-index`, `orphaned-file`, `unresolved-doc-reference`) and add `ignore: [ambiguous-reexport]` (paired with `{@canonicalFor rdf_graph_media_codec.RdfGraphMediaCodec}` on [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart) so shared `lib/src/media/` re-exports across equal-length `gsp_client` and `gsp_server` barrels produce zero warnings).

#### 5. [.pubignore](../../packages/sparql/.pubignore) (Create)

*   **Type / Scope:** Package publishing exclusion list.
*   **Rationale:** Excludes build artifacts, offline W3C test generator scripts (`tool/`), and generated W3C test corpora ([w3c_gsp_test.dart](../../packages/sparql/test/w3c_gsp_test.dart)) matching [.pubignore](../../packages/rdf_dart/.pubignore).
*   **Proposed Changes:** Exclude `.dart_tool/`, `build/`, `coverage/`, `doc/`, `pubspec.lock`, IDE metadata, `tool/`, and `test/w3c_gsp_test.dart`.

#### 6. [LICENSE](../../packages/sparql/LICENSE) (Create)

*   **Type / Scope:** Package MIT license file.
*   **Rationale:** Matches the workspace MIT license in [LICENSE](../../packages/rdf_dart/LICENSE).
*   **Proposed Changes:** Copy the MIT License (`Copyright (c) 2025-2026 Dropbear Software`).

#### 7. [uri_interop.dart](../../packages/iri/lib/src/uri_interop.dart), [iri_reference.dart](../../packages/iri/lib/src/iri_reference.dart), & [relativize_and_uri_interop_test.dart](../../packages/iri/test/relativize_and_uri_interop_test.dart) (Modify)

*   **Type / Scope:** Component-aware RFC 3987 §3.2 URI-to-IRI conversion and unit tests in `package:iri`.
*   **Rationale:** Centralizes generic RFC 3987 §3.2 percent-decoding alongside existing §3.1 IRI-to-URI encoding ([uri_interop.dart](../../packages/iri/lib/src/uri_interop.dart)), reusing [ascii_table.dart](../../packages/iri/lib/src/ascii_table.dart#L95-L128) (`isBmpUcschar`, `isSupplementaryUcschar`, `isBmpIprivate`, `isSupplementaryIprivate`, `isBidiControl`) and exposing public methods on `IriReference` / `Iri` so `packages/sparql` never imports `package:iri/src/...`.
*   **Proposed Changes:**
    *   In `uri_interop.dart`, implement `String convertUriReferenceToIriString(String uriString, {required bool hasScheme})` for pre-validated all-ASCII RFC 3986 inputs: keep `spans.isIpLiteralHost` ASCII-encoded verbatim (RFC 6874 `%25` `ZoneID`s forbid raw `ucschar`); for other components, copy ASCII characters and `%00..%7F` triplets verbatim, decode maximal valid shortest-form `%80..%FF` UTF-8 sequences (`2`-, `3`-, or `4`-byte sequences in `U+0080..U+10FFFF` excluding surrogates), emit raw Unicode characters only when permitted in that component (`isUcschar(cp) && !isBidiControl(cp)` in `iuserinfo`, `ihost`, `ipath`, and `ifragment`; `(isUcschar(cp) || isIprivate(cp)) && !isBidiControl(cp)` in `iquery`), and keep all other bytes in their original `%HH` representation.
    *   In `uri_interop.dart`, implement `String? decodeAsciiUriPathToIriPath(String asciiPath)`: validate that all code units are `< 0x80` and form valid RFC 3986 `pchar` / `'/'` characters and `%HH` triplets without scheme or authority parsing, then decode maximal valid shortest-form `%80..%FF` UTF-8 sequences with `isUcschar(cp) && !isBidiControl(cp)` (returning `null` on non-ASCII or malformed characters).
    *   On `IriReference` / `Iri` (`iri_reference.dart`), expose:
        *   `static IriReference? tryParseUriReference(String uriString)` and `static Iri? tryParseUri(String uriString)`: reject any code unit `>= 0x80`, run `validateIriSlice` first to verify RFC 3986 syntax and determine `hasScheme` (`status == kValidIri`), then convert via `convertUriReferenceToIriString` and construct the `Iri` / `RelativeIriReference`.
        *   `static String? tryDecodeUriPath(String asciiPath)`: public path-only entry point delegating to `decodeAsciiUriPathToIriPath`.
    *   In `packages/iri/test/relativize_and_uri_interop_test.dart`, add tests covering `tryParseUri`, `tryParseUriReference`, and `tryDecodeUriPath` across non-ASCII raw input rejection, `ifragment` vs. `iquery` `iprivate`, `IP-literal` `%25` zone preservation, overlong/surrogate UTF-8, `C1`/`Bidi_Control` preservation, and scheme/authority-like paths (`urn:item:1`, `1a:b`, `//evil.example/x`).

#### 8. [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) (Modify), & [diagnostics_test.dart](../../packages/rdf_dart/test/diagnostics_test.dart) (Create)

*   **Type / Scope:** Shared credential-redacting diagnostic formatter exported from `package:rdf_dart` plus unit tests.
*   **Rationale:** Avoids duplicating `diagnostics.dart` into a fourth workspace package while ensuring Indirect `?graph=` query strings carrying percent-encoded credentials (`%2F%2F...%40`) are masked accurately alongside literal `//userinfo@`.
*   **Proposed Changes:**
    *   In [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), update `_findCandidateUserInfoSpans` to scan across `input` within `±_kMaxUserInfoRedactionRadius` (`32,768`) prior to `maxCodeUnits` window truncation for both literal `//userinfo@` and case-insensitive percent-encoded `%2[Ff]%2[Ff]userinfo%40` authority spans. Terminate percent-encoded authority scans at case-insensitive `%2F`, `%3F`, `%23`, `&` (`0x26`), ASCII whitespace (`<= 0x20`), or existing literal delimiters (`/`, `?`, `#`, `>`, `"`, `'`, `\n`, `\r`), replacing `[pctAuthStart, lastPctAt)` with `'***'` while preserving `%40`.
    *   Export `formatDiagnosticExcerpt` from [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) (and drop the now-redundant `src/diagnostics.dart` import in [reasoner_store_and_datatypes_test.dart](../../packages/rdf_dart/test/reasoner_store_and_datatypes_test.dart)).
    *   Create [diagnostics_test.dart](../../packages/rdf_dart/test/diagnostics_test.dart) verifying literal `//user:pass@`, percent-encoded `%2F%2Fuser%3Apass%40`, non-credential `%40` in paths/sibling query params (`/gsp?graph=https%3A%2F%2Fexample.org%2Fusers%2Falice%40corp.com` not over-redacted), `Bidi_Control`/surrogate escaping, and `maxCodeUnits` input-window behavior.

#### 9. [gsp_target.dart](../../packages/sparql/lib/src/gsp/gsp_target.dart) (Create)

*   **Type / Scope:** Two-state sealed graph selector (`GspGraphTarget`).
*   **Rationale:** Blocks `BlankNode` graph names, `GraphTarget.all` wildcards, and `#fragment`-bearing IRIs at construction time while avoiding symbol collisions with `package:rdf_dart`'s `GraphTarget`.
*   **Proposed Changes:**
    *   Define `sealed class GspGraphTarget` (referencing `` `GraphStore` `` with backticks in dartdoc) with `static const GspGraphTarget defaultGraph = GspDefaultGraphTarget._();` and `factory GspGraphTarget.named(Iri iri) = GspNamedGraphTarget;`.
    *   `GspDefaultGraphTarget`: `const`, `toString() => 'GspGraphTarget.defaultGraph'`.
    *   `GspNamedGraphTarget`: `final Iri iri`; constructor throws `ArgumentError.value(iri, 'iri', 'GSP named graph IRI must be an absolute IRI without a #fragment.')` when `!iri.isAbsoluteIri`; implements value `==` and `hashCode` over `iri`; formats `toString() => 'GspGraphTarget.named(${formatDiagnosticExcerpt(iri.value, maxCodeUnits: 512)})'`.

#### 10. [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart) (Create)

*   **Type / Scope:** Sealed `GraphStoreException` hierarchy.
*   **Rationale:** Provides structured, credential-redacted `Exception` types shared across transport-free callers, `GspHttpClient`, and custom `GraphStore` implementations.
*   **Proposed Changes:**
    *   Define `sealed class GraphStoreException implements Exception` (widened to `implements SparqlException` in `0.2.0` per [sparql_protocol.md](./sparql_protocol.md)) with `String get message`, `final String redactedTarget` (formatted via `formatDiagnosticExcerpt(target, maxCodeUnits: 512)` on construction), and `@override String toString() => '$runtimeType: $message';`.
    *   Define four `final` subclasses with named-parameter constructors accepting raw `required String target`:
        1.  `GraphStoreStatusException({required this.statusCode, required this.method, required String target, String responseBody = ''})` (`final int statusCode`, `final String method`, `final String responseExcerpt = formatDiagnosticExcerpt(responseBody)`).
        2.  `GraphStoreFormatException({required this.method, required String target, required String cause})` (`final String method`, `final String causeMessage = formatDiagnosticExcerpt(cause)`).
        3.  `GraphStoreQuotaException({required this.limitName, required this.maxAllowed, required this.observed, required String target})` (`final String limitName` — `'maxResponseBytes'` on `GspHttpClient`, `final int maxAllowed`, `final int observed`).
        4.  `GraphStoreTransportException({required this.method, required String target, required String cause})` (`final String method`, `final String causeMessage = formatDiagnosticExcerpt(cause, maxCodeUnits: 512)`).

#### 11. [graph_store.dart](../../packages/sparql/lib/src/gsp/graph_store.dart) (Create)

*   **Type / Scope:** Core asynchronous `GraphStore` interface and atomic outcome types.
*   **Rationale:** Enables single-round-trip `201` vs. `204` vs. `404` HTTP status determination and `O(1)` `HEAD` checks without `exists()` race conditions or full-graph serialization.
*   **Proposed Changes:** Define `enum GraphWriteOutcome { created, updated }`, `enum GraphDeleteOutcome { deleted, notFound }`, `final class GraphHeadInfo` (`final RdfVersionProfile minimumProfile`, with value `==`, `hashCode`, and `toString()`), and `abstract interface class GraphStore` (`get`, `head`, `put`, `merge`, `create`, `delete`, `close`).

#### 12. [in_memory_graph_store.dart](../../packages/sparql/lib/src/gsp/in_memory_graph_store.dart) (Create)

*   **Type / Scope:** Snapshot-isolated quad-store implementation of `GraphStore`.
*   **Rationale:** Provides a built-in in-memory GSP store matching `InMemoryDataset` and Oxigraph quad-store semantics without exposing live mutable views.
*   **Proposed Changes:**
    *   Define `final class InMemoryGraphStore implements GraphStore` backed by a private `final InMemoryDataset _dataset = InMemoryDataset()`, `bool _isClosed = false`, `final String _mintPrefix`, and `final Random _rng` (`Random.secure()` falling back to `Random()` on `UnsupportedError`).
    *   Constructor `InMemoryGraphStore({Dataset? initialDataset, Iri? baseIri})`: validate `baseIri` (defaulting to `Iri.parse('https://sparql.invalid/.well-known/genid')`) satisfies `isAbsoluteIri && !hasQuery` and `toUriString()` succeeds (`ArgumentError.value` otherwise), normalize `_mintPrefix = effective.path.endsWith('/') ? effective.value : '${effective.value}/'` (avoiding misclassifying authority `://` slashes on empty paths), and if `initialDataset != null`, copy `initialDataset.defaultGraph.triples` and iterate `initialDataset.namedGraphNames.whereType<IriTerm>()` copying each named graph's triples.
    *   Enforce `_checkOpen()` (`if (_isClosed) throw StateError('GraphStore has already been closed.');`) on all methods except idempotent `close()`.
    *   Implement `GraphStore` methods with quad-store semantics:
        *   `get`: return `UnmodifiableGraphView(InMemoryGraph(_dataset.defaultGraph.triples))` on `defaultGraph`; on `named(iri)`, return `null` when `!_dataset.containsNamedGraph(IriTerm(iri))`, else `UnmodifiableGraphView(InMemoryGraph(_dataset.namedGraph(IriTerm(iri)).triples))`.
        *   `head`: return `GraphHeadInfo(minimumProfile: _dataset.defaultGraph.minimumProfile)` on `defaultGraph`; on `named(iri)`, return `null` when absent, else `GraphHeadInfo(minimumProfile: _dataset.namedGraph(IriTerm(iri)).minimumProfile)`.
        *   `put`: on `defaultGraph`, copy `graph.triples` first (safe even if `graph` references another snapshot), `_dataset.defaultGraph..clear()..addAll(copied)`, return `GraphWriteOutcome.updated`. On `named(iri)`, check `final existed = _dataset.containsNamedGraph(term);`, replace triples (`removeNamedGraph` if `copied.isEmpty`, else `namedGraph(term)..clear()..addAll(copied)`), and return `!existed && copied.isNotEmpty ? GraphWriteOutcome.created : GraphWriteOutcome.updated`.
        *   `merge`: on `defaultGraph`, `_dataset.defaultGraph.mergeFrom(graph)`, return `GraphWriteOutcome.updated`. On `named(iri)`, if `graph.isEmpty` return `GraphWriteOutcome.updated` without touching `_dataset`; else check `existed`, call `_dataset.namedGraph(term).mergeFrom(graph)` (standardizing blank nodes apart per W3C GSP §5.5), and return `existed ? GraphWriteOutcome.updated : GraphWriteOutcome.created`.
        *   `create`: if `graph.isEmpty` throw `ArgumentError.value(graph, 'graph', 'GraphStore.create requires a non-empty Graph under quad-store semantics.')`; generate 16 random bytes formatted as 32 lowercase hex digits `$_mintPrefix$hex32` (retrying if `_dataset.containsNamedGraph` is `true`), copy triples into `_dataset.namedGraph(IriTerm(minted))`, and return `minted`.
        *   `delete`: on `defaultGraph`, `_dataset.defaultGraph.clear()`, return `GraphDeleteOutcome.deleted`; on `named(iri)`, return `_dataset.removeNamedGraph(IriTerm(iri)) ? GraphDeleteOutcome.deleted : GraphDeleteOutcome.notFound`.

#### 13. [sparql.dart](../../packages/sparql/lib/sparql.dart) (Create)

*   **Type / Scope:** Package primary library and pure-contract barrel.
*   **Rationale:** Exports transport-free `GraphStore` contracts and `GraphStoreException` subtypes without pulling `InMemoryDataset`, `package:http`, or RDF syntax codecs.
*   **Proposed Changes:** Export `GspDefaultGraphTarget`, `GspGraphTarget`, `GspNamedGraphTarget`, `GraphDeleteOutcome`, `GraphHeadInfo`, `GraphStore`, `GraphWriteOutcome`, `GraphStoreException`, `GraphStoreFormatException`, `GraphStoreQuotaException`, `GraphStoreStatusException`, and `GraphStoreTransportException` with explicit `show` clauses and library-level dartdoc referencing `gsp.dart`, `gsp_client.dart`, and `gsp_server.dart` via backticks.

#### 14. [gsp.dart](../../packages/sparql/lib/gsp.dart) (Create)

*   **Type / Scope:** Transport-free GSP barrel including `InMemoryGraphStore`.
*   **Rationale:** Re-exports `sparql.dart` alongside `InMemoryGraphStore` without pulling `package:http`, `package:http_parser`, or RDF syntax codecs.
*   **Proposed Changes:** `export 'sparql.dart';` and `export 'src/gsp/in_memory_graph_store.dart' show InMemoryGraphStore;`.

#### 15. [gsp_store_test.dart](../../packages/sparql/test/gsp_store_test.dart) (Create)

*   **Type / Scope:** Cross-platform unit tests for `GspGraphTarget`, `InMemoryGraphStore`, snapshot isolation, and `formatDiagnosticExcerpt`.
*   **Rationale:** Verifies Phase 1 contracts across VM, JS, and Wasm before layering HTTP codecs.
*   **Proposed Changes:** Test `#fragment` rejection on `GspGraphTarget.named`, quad-store lifecycle table across `defaultGraph` and named graphs, snapshot isolation when mutating `InMemoryGraphStore` while iterating a previously fetched `Graph`, `BlankNode` graph-name filtering on `initialDataset`, blank-node standardization apart on `merge` (including nested RDF 1.2 `TripleTerm`s), `StateError` after `close()`, and `//***@`, `%2F%2F***%40`, and `Bidi_Control` redaction on `GraphStoreException` and `GspNamedGraphTarget.toString()`.

*   **Phase 1 Checkpoint:**
    ```sh
    dart pub get && dart analyze --fatal-infos && (cd packages/iri && dart test) && (cd packages/rdf_dart && dart test) && (cd packages/sparql && dart test)
    ```

### Phase 2: IRI Routing, Media Negotiation, Byte Quotas, & `GspHttpClient`

#### 16. [byte_budget_transformer.dart](../../packages/sparql/lib/src/byte_budget_transformer.dart) (Create)

*   **Type / Scope:** Shared `Content-Length` preflight inspector, stream byte-cap transformer, and bounded `Uint8List` collector for server requests and client responses.
*   **Rationale:** Cancels oversized streams before buffering or parsing completes, bounding inbound request payloads and outbound client response accumulation.
*   **Proposed Changes:**
    *   Define package-internal `ByteBudgetExceededException(this.maxAllowed, this.observed)`, `sealed class ContentLengthCheck` (`ContentLengthAbsent`, `ContentLengthMalformed`, `ContentLengthExceedsLimit`, `ContentLengthOk`) with `inspectContentLength(String? rawHeader, int maxBytes)` (validating ASCII `1*DIGIT` and treating >64-bit `int.tryParse == null` as exceeding `maxBytes`), and `ByteBudgetTransformer(this.maxBytes)` (`StreamTransformerBase<List<int>, List<int>>`): accumulate `observed += chunk.length` prior to emitting each chunk; when `observed > maxBytes`, cancel the upstream subscription immediately, emit `ByteBudgetExceededException(maxBytes, observed)`, and close the downstream controller.
    *   Define `Future<Uint8List> readBoundedBytes(Stream<List<int>> stream, int maxBytes)` consuming `stream.transform(ByteBudgetTransformer(maxBytes))` into `BytesBuilder(copy: false)` and returning `builder.takeBytes()`.

#### 17. [gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart) (Create)

*   **Type / Scope:** Canonical `storeIri` validation and Direct/Indirect IRI routing helpers.
*   **Rationale:** Centralizes endpoint validation and graph-IRI decoding so `GspHttpClient` and `GspHttpHandler` agree on exact graph keys across `+`, `%2531`, Unicode paths, IDN graph IRIs, and reverse proxies.
*   **Proposed Changes:**
    *   `ValidatedStoreEndpoint validateStoreIri(Iri storeIri)`: verify `storeIri.isAbsoluteIri`, ASCII `http`/`https` scheme (`scheme.toLowerCase()`), non-empty `host`, `!storeIri.hasQuery`, no literal `.` / `..` or case-insensitive percent-encoded dot segments (`%2e`, `%2e%2e`, `.%2e`, `%2e.`) in `storeIri.path`, valid `storeUri = storeIri.toUri()` conversion (catching `UnsupportedError` and rethrowing `ArgumentError.value`), and round-trip URI path fidelity (`storeUri.path == expectedUriPath`, rejecting unreserved `%HH` octets normalized by `dart:core` `Uri`); precompute `storePrefix` (`endsWith('/') ? value : '$value/'`), `storePath` (`storeUri.path.isEmpty ? '/' : storeUri.path`), and `storePathPrefix` (`storePath.endsWith('/') ? storePath : '$storePath/'`).
    *   Indirect `?graph=<rawVal>` decoding: call `Uri.decodeComponent(rawVal)` (preserving `'+'` and decoding `%HH` once as strict UTF-8, catching `ArgumentError` and `FormatException` -> `400`).
    *   Direct relative path decoding & outbound encoding: reject literal `.` / `..` and case-insensitive percent-encoded dot segments (`%2e`, `%2e%2e`, `.%2e`, `%2e.`), decode `relEncodedPath` via public `IriReference.tryDecodeUriPath(relEncodedPath)` (reusing `package:iri` RFC 3987 §3.2 `isUcschar && !isBidiControl` decoding without `package:iri/src/...` imports or scheme/authority misparsing), prepend `storePrefix`, and validate with `IriReference.tryParse` + `.isAbsoluteIri`; on outbound `buildDirectTargetUri`, verify both `targetUri.path == expectedUriPath` and `IriReference.tryDecodeUriPath(relUriPath) == relIriPath` so pre-escaped UTF-8 ASCII paths cannot collide with raw Unicode IRIs.

#### 18. [rdf_graph_media_codec.dart](../../packages/sparql/lib/src/media/rdf_graph_media_codec.dart) (Create)

*   **Type / Scope:** Protocol-neutral `RdfGraphMediaCodec` sealed hierarchy.
*   **Rationale:** Enables per-request `baseIri` handling, ~32 KB chunked UTF-8 outbound streaming, and `dart2js -O1` dead-code elimination of unreferenced codecs.
*   **Proposed Changes:**
    *   Implement `sealed class RdfGraphMediaCodec`:
        *   `RdfGraphMediaCodec.turtle` (`_TurtleGraphMediaCodec`): `'text/turtle'`, `['.ttl']`, decoding via `const TurtleDecoder().decodeInto(input, target, baseIri: baseIri)`, encoding lazily via `Stream<Graph>.value(graph).transform(const TurtleEncoder().fuse(utf8.encoder))`.
        *   `RdfGraphMediaCodec.ntriples` (`_NTriplesGraphMediaCodec`): `'application/n-triples'`, `additionalMimeTypes: const ['text/plain']`, `['.nt']`, decoding via `const NTriplesDecoder().decodeInto(input, target)`, encoding lazily via `Stream<Graph>.value(graph).transform(const NTriplesEncoder().fuse(utf8.encoder))`.
        *   `defaultCodecs = [turtle, ntriples]`.

#### 19. [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) (Create)

*   **Type / Scope:** RFC 9110 `Accept` and `Content-Type` parser, `q=` ranker, and RDF 1.2 `version=` negotiator.
*   **Rationale:** Implements W3C-compatible RDF 1.1 `Content-Type` headers alongside SPARQL 1.2 `version=` profile negotiation (`406 Not Acceptable` / `415 Unsupported Media Type` / `400 Bad Request`).
*   **Proposed Changes:**
    *   Implement `ContentTypeResolution resolveInboundContentType(String? headerValue, List<RdfGraphMediaCodec> codecs)` matching `primaryMimeType` and `additionalMimeTypes`, returning matched codec + optional pinned `RdfVersionProfile` (distinguishing malformed syntax -> `400`, missing header, `multipart/form-data` + `boundary` parameter, unsupported media type / non-UTF-8 `charset` / unknown `version` -> `415`).
    *   Implement `AcceptResolution negotiateOutboundCodec(String? acceptHeader, List<RdfGraphMediaCodec> codecs, RdfVersionProfile minimumProfile)`:
        *   Reject any non-ASCII code units (`>= 0x80`) in `acceptHeader` (`400`), split comma-separated media ranges outside `"..."` quoted strings, and split each range at `;q=` / `;Q=` *before* `accept-ext` parameters.
        *   Parse the pre-`q` media range via `MediaType.parse`, rejecting `type == '*' && subtype != '*'` (`400`), requiring at most one unquoted `q` token matching `^(?:0(?:\.\d{0,3})?|1(?:\.0{0,3})?)$` (`400`), and ignoring valid `accept-ext` tokens after `;q=`.
        *   Match strictly against each codec's `primaryMimeType` (`additionalMimeTypes` is inbound-only). Exclude any range carrying unrecognized media parameters (other than `charset` and `version`) prior to `;q=`, non-UTF-8 `charset`, unknown `version`, or `pinnedVersion.index < minimumProfile.index`. For each codec, find its best compatible matching `Accept` range ranked by `(specificity, q)` (`*/*` = `1`, `type/*` = `2`, `type/subtype` = `3`, plus matched `charset`/`version` params).
        *   Discard codecs with no match or whose winning range has `q == 0`; rank surviving codecs by `(q, specificity, -codecIndex)` (`406` if none remain).
        *   Compute `effectiveProfile = (pinnedVersion != null && pinnedVersion.index > minimumProfile.index) ? pinnedVersion : minimumProfile`, and format `contentTypeHeader` as `'$mime; charset=utf-8'`, appending `'; version=${effectiveProfile.label}'` when `minimumProfile != RdfVersionProfile.rdf11` or the winning range explicitly specified `version=`.
    *   Implement `String buildAcceptHeader(List<RdfGraphMediaCodec> codecs)` for `GspHttpClient` (`'text/turtle, application/n-triples;q=0.9'` for `defaultCodecs`).

#### 20. [gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart) (Create)

*   **Type / Scope:** Cross-platform HTTP `GraphStore` client (`GspHttpClient`).
*   **Rationale:** Connects Dart VM, JS, and Wasm callers to remote GSP endpoints or in-memory `MockClient.streaming` handlers using Indirect (default) or Direct addressing.
*   **Proposed Changes:**
    *   Define `enum GspAddressingMode { indirect, direct }` and `final class GspHttpClient implements GraphStore`:
        *   Validate `storeIri` via `validateStoreIri`, `codecs = List.unmodifiable(codecs)` with `codecs.isNotEmpty` (`ArgumentError.value`), `writeCodec = writeCodec ?? codecs.first`, `maxResponseBytes > 0` (`RangeError.value`), `defaultHeaders = Map.unmodifiable(defaultHeaders)`, and allocate `http.Client()` (`closeInnerClient = true`) only when `httpClient == null` (defaulting `closeInnerClient = false` when injected).
        *   Enforce `_checkOpen()` (`StateError` after `close()`) and `if (graph.isEmpty) throw ArgumentError.value(...)` in `create(graph)` prior to HTTP I/O.
        *   Build target URIs: Indirect `?default` / `?graph=${Uri.encodeComponent(iri.value)}`; Direct verifies `iri` is a query-free child of `storePrefix` without `.`/`..` segments, converts `iri.toUri()`, and asserts round-trip `uri.path` fidelity (`ArgumentError.value` otherwise), while routing `defaultGraph` to `?default` and `create` to `POST <storeUri>`.
        *   Serialize `put`, `merge`, and `create` bodies by collecting `writeCodec.encodeUtf8Stream(graph)` into `http.Request.bodyBytes` (`BytesBuilder(copy: false)`) with `Content-Type: ${writeCodec.primaryMimeType}; charset=utf-8` (appending `; version=${graph.minimumProfile.label}` when `graph.minimumProfile != RdfVersionProfile.rdf11`), applying `defaultHeaders` prior to protocol `Accept`/`Content-Type` headers.
        *   Wrap every `_client.send` call in a shared helper that:
            *   Normalizes `response.headers` case-insensitively and drains/cancels `response.stream` in `finally`.
            *   Fast-fail `Content-Length > maxResponseBytes` (validated as ASCII `1*DIGIT`, treating >64-bit `int.tryParse == null` as exceeding `maxResponseBytes`) and enforce `ByteBudgetTransformer(maxResponseBytes)` on `200 OK` `get` responses (`GraphStoreQuotaException(limitName: 'maxResponseBytes', ...)`), while capping `4xx`/`5xx` error-body excerpt reads to `<= 1024` bytes.
            *   Decodes `200 OK` `get` bodies via `const Utf8Decoder(allowMalformed: false)` and the response `Content-Type` codec (with `baseIri: target == defaultGraph ? storeIri : target.iri`) into an `UnmodifiableGraphView`, mapping missing/unsupported `Content-Type`, UTF-8/RDF `FormatException`s, and `version=` mismatches to `GraphStoreFormatException`.
            *   On `create` `201 Created`, parse non-empty `Location` via `IriReference.tryParseUriReference(location)`, resolve against `storeIri` via `storeIri.resolve(parsedRef)`, and check `resolved.isAbsoluteIri && resolved != storeIri` (`GraphStoreFormatException` otherwise).
            *   Maps `http.ClientException` to `GraphStoreTransportException` and unexpected status codes to `GraphStoreStatusException`.

#### 21. [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart) (Create)

*   **Type / Scope:** Client-only public barrel.
*   **Rationale:** Exports `GspHttpClient`, `GspAddressingMode`, `RdfGraphMediaCodec`, and the `GraphStore` contract/exception types while excluding `InMemoryGraphStore` and `GspHttpHandler`.
*   **Proposed Changes:** Export `GspAddressingMode`, `GspHttpClient`, `RdfGraphMediaCodec`, `GspDefaultGraphTarget`, `GspGraphTarget`, `GspNamedGraphTarget`, `GraphDeleteOutcome`, `GraphHeadInfo`, `GraphStore`, `GraphWriteOutcome`, and the five `GraphStoreException` classes with explicit `show` clauses (marking `{@canonicalFor rdf_graph_media_codec.RdfGraphMediaCodec}` on the library doc comment).

#### 22. [gsp_iri_and_negotiation_test.dart](../../packages/sparql/test/gsp_iri_and_negotiation_test.dart) (Create)

*   **Type / Scope:** Cross-platform unit tests for IRI coding, `Accept`/`Content-Type` negotiation, and `GspHttpClient` error/quota/lifecycle edge cases.
*   **Rationale:** Verifies Phase 2 invariants independently before server handler integration.
*   **Proposed Changes:** Test `+` preservation, single-pass `%2531` decoding, malformed `%GG` / truncated UTF-8 rejection, RFC 3987 §3.2 `%E9%A4%A8` -> `館` decoding (preserving ASCII `%20`/`%2F`, ill-formed `%FF`, `%C2%80` C1, `%EE%80%80` `iprivate`, and `%E2%80%AE` `Bidi_Control`), IDN graph IRIs in Indirect mode, Direct-mode `%31` / `..` rejection, `q=0` wildcard exclusion (`text/turtle;q=0, */*;q=0.8`), RDF 1.2 `version=` `406`/`415` matrix, `closeInnerClient` ownership defaults, `maxResponseBytes` cancellation, `200 OK` `GraphStoreFormatException` cases, and `StreamedResponse.stream` cleanup on `4xx`/`5xx`/parse failures.

*   **Phase 2 Checkpoint:**
    ```sh
    dart analyze --fatal-infos && cd packages/sparql && dart test
    ```

### Phase 3: Bounded `multipart/form-data`, `GspHttpHandler`, & Adversarial Suite

#### 23. [multipart_decoder.dart](../../packages/sparql/lib/src/gsp/server/multipart_decoder.dart) (Create)

*   **Type / Scope:** Server-only pure-Dart `multipart/form-data` slice scanner over bounded `Uint8List` payloads (no `package:mime` dependency).
*   **Rationale:** Eliminates `package:mime`'s synchronous `onData` throws, mid-part child-stream deadlocks, unbounded header buffering, and `media_types.g.dart` bundle bloat.
*   **Proposed Changes:**
    *   Define package-internal `GspHttpStatusException(this.statusCode, this.detail)` for `400` / `413` / `415` error propagation.
    *   Implement `bool isValidRfc2046Boundary(String boundary)` checking `1 <= boundary.length <= 70`, all code units in RFC 2046 `bchars` (`0-9`, `A-Z`, `a-z`, `' ( ) + _ , - . / : = ?`, and `' '`), and final code unit `!= 0x20`.
    *   Implement `Graph decodeMultipartBytes({required Uint8List bytes, required String boundary, required List<RdfGraphMediaCodec> codecs, required int maxMultipartParts, required Iri baseIri})`:
        *   Validate `isValidRfc2046Boundary(boundary)` (`400`) and non-empty `bytes` (`0` bytes -> `400`).
        *   Scan `--boundary` delimiters (at offset `0` or after `\r\n`, followed strictly by `[ \t]*\r\n` or closing `--[ \t]*(?:\r\n|$)`, ignoring any trailing RFC 2046 §5.1.1 epilogue bytes after the close delimiter) and `\r\n`-delimited UTF-8 part headers (rejecting malformed UTF-8, ASCII/C1 controls, non-ASCII `Content-Type` headers, and duplicate `Content-Disposition` or `Content-Type` headers within a part with `400`), enforcing `1 <= partCount <= maxMultipartParts` (`0` -> `400`, `> maxMultipartParts` -> `413`).
        *   Parse `Content-Disposition` via a dedicated quote-aware RFC 7578 §4.2 / §5.1.2 parser requiring disposition type `form-data` (`400`), unique RFC 9110 parameter names (`400`), valid unquoted token or UTF-8 `"..."` quoted-string parameter values (`400`), and mandatory `name` parameter (`400`), extracting `name` and optional `filename`.
        *   Resolve each part's codec from explicit `Content-Type` when present and `!= 'application/octet-stream'` (validating `charset=utf-8` and optional `version=` pin; unrecognized type -> `415`), otherwise from `filename` when present (`400` if unmatched) or `name` when `filename` is absent and `name` ends with a registered extension (`.ttl`/`.nt`); parts omitting `Content-Type` and `filename` without an RDF extension on `name` (such as HTML submit/text controls) are skipped, while payloads containing zero RDF parts fail with `400` (unmatched `application/octet-stream` -> `415`).
        *   Decode zero-copy `Uint8List.sublistView` part bytes as strict UTF-8 (`400` on `FormatException`); when `version=` is pinned (`1.1` or `1.2-basic`), decode into a temporary `InMemoryGraph()`, verify `partGraph.minimumProfile.index <= pinnedProfile.index` (`400` on violation), and add triples via `stagedGraph.addAll(partGraph.triples)` (retaining fresh per-part `BlankNode`s).

#### 24. [gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart) (Create)

*   **Type / Scope:** Framework-neutral W3C SPARQL 1.2 GSP HTTP server handler (`GspHttpHandler`, `GspResponse`).
*   **Rationale:** Executes full Indirect and Direct GSP routing over plain incoming HTTP parameters with reverse-proxy `storeIri` canonicalization, GSP §5.1 precedence, and `MockClient.streaming` compatibility.
*   **Proposed Changes:**
    *   Define `GspResponse` wrapping `headers` in `UnmodifiableMapView<String, String>(CaseInsensitiveMap<String>.fromEntries(headers.entries.map((e) => MapEntry(e.key.toLowerCase(), e.value))))` and `GspHttpHandler` (`validateStoreIri(storeIri)`, `codecs = List.unmodifiable(codecs)` with `ArgumentError.value` if empty, `RangeError.value` if `maxPayloadBytes <= 0` or `maxMultipartParts <= 0`).
    *   Implement `handle(method, requestUri, headers, body)`:
        1.  Normalize `reqPath = requestUri.path.isEmpty ? '/' : requestUri.path` and enforce path boundary against `storePath` and `storePathPrefix` (`404` on mismatch—leaving `body` unlistened from `0.3.0` onward per [sparql_protocol_server.md](./sparql_protocol_server.md)).
        2.  Wrap incoming `headers` in `CaseInsensitiveMap<String>.from(headers)` and ensure unused `body` streams on matched paths are cancelled (`discardStream(body)` in `finally`) on early exits.
        3.  Enforce GSP §5.1 method gate *before* query or fragment inspection (`405` + `Allow: POST` on bare store-root non-`POST`; `405` + `Allow: GET, HEAD, PUT, POST, DELETE` on any unsupported verb).
        4.  Reject `requestUri.hasFragment` (`400`), then resolve Direct child target (`400` if `requestUri.hasQuery` or `.`/`..` segments; `package:iri` RFC 3987 §3.2 `ucschar` decode + `IriReference.tryParse` + `.isAbsoluteIri`) or Indirect query target (`?default` vs. `Uri.decodeComponent` `?graph=` + `.isAbsoluteIri`; `400` on `?default=x`, `?default&graph=...`, duplicates, or unknown parameters).
        5.  Dispatch by HTTP method:
            *   `GET` / `HEAD`: validate `Accept` syntax first (`400` on malformed `Accept` prior to querying `store`), then call `store.get` / `store.head` (`404` with `Vary: Accept` if `null`), negotiate `Accept` with `Vary: Accept` (`406` on mismatch), and return lazy chunked UTF-8 bytes on `GET` or an empty body on `HEAD`.
            *   `DELETE`: call `store.delete` and return `204` (`deleted`) or `404` (`notFound`).
            *   `PUT`: validate `Content-Length` (when present) as ASCII `1*DIGIT` (`400` on negative/non-digit; `413` when `int.tryParse == null` or `> maxPayloadBytes`), reject `multipart/form-data` or missing/unsupported `Content-Type` (`415`), collect `readBoundedBytes(body, maxPayloadBytes)` (`413` on overflow), decode with per-mode `baseIri` (checking `version=` pin), call `store.put`, and return `201` (`created`) or `204` (`updated`).
            *   `POST`: validate `Content-Length` (when present) as ASCII `1*DIGIT` (`400` on negative/non-digit; `413` when `int.tryParse == null` or `> maxPayloadBytes`), validate `Content-Type` syntax (`400`) and support (`415`) when present, and collect `readBoundedBytes(body, maxPayloadBytes)`. On non-multipart `0`-byte `POST`, return `204 No Content`. Otherwise stage via `decodeMultipartBytes` (on `multipart/form-data`) or single-part decode with `baseIri` (`storeIri` on store-root `POST`). On store-root `POST`, return `204` if staged graph is empty, else commit via `await store.create(staged)` and return `201 Created` + `Location: mintedIri.toUriString()`; on target `POST`, commit via `store.merge` and return `201` or `204`.

#### 25. [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart) (Create)

*   **Type / Scope:** Server-only public barrel.
*   **Rationale:** Exports `GspHttpHandler`, `GspResponse`, `RdfGraphMediaCodec`, `InMemoryGraphStore`, and the `GraphStore` contract/exception types.
*   **Proposed Changes:** Export `GspHttpHandler`, `GspResponse`, `RdfGraphMediaCodec`, `InMemoryGraphStore`, `GspDefaultGraphTarget`, `GspGraphTarget`, `GspNamedGraphTarget`, `GraphDeleteOutcome`, `GraphHeadInfo`, `GraphStore`, `GraphWriteOutcome`, `GraphStoreException`, `GraphStoreFormatException`, `GraphStoreQuotaException`, `GraphStoreStatusException`, and `GraphStoreTransportException` via explicit `show` clauses.

#### 26. [gsp_client_server_test.dart](../../packages/sparql/test/gsp_client_server_test.dart) (Create)

*   **Type / Scope:** End-to-end `GspHttpClient` <-> `GspHttpHandler` integration tests over `MockClient.streaming`.
*   **Rationale:** Validates client/server interoperability across Indirect and Direct addressing, reverse-proxy `storeIri` rewriting, RDF 1.1 and RDF 1.2 graphs, relative `<>` resolution across all four `baseIri` cases, and concurrent `GET` streaming during `PUT` writes on VM, JS, and Wasm.
*   **Proposed Changes:** Wire `GspHttpClient` to `GspHttpHandler` via `MockClient.streaming` (including a reverse-proxy test rewriting `requestUri` to `http://127.0.0.1:8080/gsp...` while `storeIri` is `https://public.example/gsp`, plus trailing-slash and root-path `storeIri` cases) and verify all CUJ 1–3 workflows.

#### 27. [gsp_multipart_and_quotas_test.dart](../../packages/sparql/test/gsp_multipart_and_quotas_test.dart) (Create)

*   **Type / Scope:** Adversarial `multipart/form-data`, HTTP precedence, and quota security test suite.
*   **Rationale:** Exercises bounded `multipart/form-data` failure modes, payload/part quotas, GSP §5.1 method precedence, and HTTP `400`, `405`, `413`, and `415` rejection paths on `vm`, `dart2js`, and `dart2wasm`.
*   **Proposed Changes:** Test valid multi-file `.ttl` + `.nt` uploads with colliding `_:b0` labels (verifying blank-node separation), omitted part `Content-Type` with `.nt` filename fallback, `application/octet-stream` with `.ttl` filename fallback, mixed `version=1.2` + `version=1.1` multipart parts, mid-multipart syntax error atomicity (target graph unchanged), `PUT` with `multipart/form-data` (`415`), `0`-byte `multipart/form-data` `POST` (`400`), empty and `71`-char boundaries (`400`), bare `\r` / malformed header bytes (`400`), header-flood exceeding `maxPayloadBytes` (`413` + immediate stream cancellation), `> maxMultipartParts` (`413`), `PATCH /gsp?graph=bad` and `PATCH /gsp#frag` (`405` + `Allow` before `400`), and `GET /gsp` (`405` + `Allow: POST`).

*   **Phase 3 Checkpoint:**
    ```sh
    dart analyze --fatal-infos && cd packages/sparql && dart test
    ```

### Phase 4: W3C GSP Conformance Codegen, Bundle Tree-Shaking, & Documentation

#### 28. [generate_w3c_gsp_tests.dart](../../packages/sparql/tool/generate_w3c_gsp_tests.dart) (Create)

*   **Type / Scope:** Offline W3C GSP conformance test generator (`--check` supported).
*   **Rationale:** Compiles all `14` W3C GSP multi-request test scripts from `./specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/` into a `dart:io`-free Dart test file runnable on VM, `dart2js`, and `dart2wasm`.
*   **Proposed Changes:**
    *   Import [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart) via relative `tool/` import (permitted since neither file is under `lib/` and `tool/` is excluded from publishing by `.pubignore`) to reuse `parseArgsAndResolveSpecs`, `loadManifestEntries`, `readRdfList`, `buildW3cBsdHeader`, `encodeDartString`, and `dart format` + `writeOrCheckGeneratedTargets`, so `--check` exits `0` with a skip notice when gitignored `./specs/rdf-tests-main` is absent on clean checkouts (and non-`--check` exits `1` with `git clone https://github.com/w3c/rdf-tests specs/rdf-tests-main` instructions).
    *   Decode root `manifest.ttl` directly via `turtle.decode` and traverse `mf:include` via `readRdfList` to resolve `<manifest-direct.ttl>` and `<manifest-indirect.ttl>` (never calling `loadManifestEntries` on `manifest.ttl`, which has no `mf:entries`), then call `loadManifestEntries` on each included child manifest.
    *   Extract ordered `mf:entries` list items plus any unlinked `?t rdf:type mf:GraphStoreProtocolTest` subjects (capturing `gsp:head_non_existing_direct` as the 5th direct test -> `14` total scripts; fail if count `!= 14`).
    *   Emit W3C 3-Clause BSD license header and generate sequential `MockClient.streaming` step runners preserving `\r\n` escapes in `cnt:chars` strings, assigning `request.bodyBytes = utf8.encode(...)` after setting headers, substituting `$LOCATION$` in both subsequent `ht:absolutePath` templates and request `cnt:chars` bodies when `mf:expectedLocation` is present, asserting status membership in `mf:expectedStatus` (`hts:OK = 200`, `hts:Created = 201`, `hts:Accepted = 202`, `hts:NoContent = 204`, `hts:NotFound = 404`), matching expected response headers case-insensitively, asserting empty `HEAD` bodies, and verifying RDF response bodies via `areGraphsIsomorphic` (passing `Iri.parse('http://www.example$effectiveAbsolutePath')` as `baseIri` for Turtle decoding per RFC 3986 §5.1.3).

#### 29. [w3c_gsp_test.dart](../../packages/sparql/test/w3c_gsp_test.dart) (Create — Generated)

*   **Type / Scope:** Generated `dart:io`-free W3C GSP conformance test suite (`14` scripts: `9` indirect + `5` direct).
*   **Rationale:** Verifies that all 14 official W3C GSP test scripts pass across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Proposed Changes:** Generated deterministically by running `dart run tool/generate_w3c_gsp_tests.dart` inside `packages/sparql`.

#### 30. [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) (Create)

*   **Type / Scope:** `@TestOn('vm')` `dart compile js -O1` dead-code elimination test suite.
*   **Rationale:** Enforces Goal 1 bundle isolation invariants matching [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart).
*   **Proposed Changes:** Compile three minimal programs with `dart compile js -O1` and assert:
    1.  Importing `package:sparql/sparql.dart` and using `GspGraphTarget` / `GraphStore` retains `GspNamedGraphTarget` while excluding `InMemoryGraphStore`, `InMemoryDataset`, `GspHttpClient`, `GspHttpHandler`, `TurtleDecoder`, `TurtleEncoder`, `NTriplesDecoder`, and `NTriplesEncoder`.
    2.  Importing `package:sparql/gsp_client.dart` with default codecs and invoking both `get` and `put` retains `GspHttpClient`, `TurtleDecoder`, `TurtleEncoder`, `NTriplesDecoder`, and `NTriplesEncoder` while excluding `GspHttpHandler`, `InMemoryGraphStore`, and `InMemoryDataset`.
    3.  Importing `package:sparql/gsp_client.dart` with `codecs: const [RdfGraphMediaCodec.ntriples]` and invoking both `get` and `put` retains `NTriplesDecoder` and `NTriplesEncoder` while excluding `TurtleDecoder` and `TurtleEncoder`.

#### 31. [gsp_example.dart](../../packages/sparql/example/gsp_example.dart) (Create)

*   **Type / Scope:** Runnable package example.
*   **Rationale:** Demonstrates wiring `InMemoryGraphStore`, `GspHttpHandler`, and `GspHttpClient` over `MockClient.streaming` (covering `put`, `get`, `merge`, `create`, `head`, and `delete` across RDF 1.1 and RDF 1.2 graphs) and satisfies `pub` package layout conventions.
*   **Proposed Changes:** Self-contained socket-free runnable example verified under `dart analyze --fatal-infos`.

#### 32. [CHANGELOG.md](../../packages/sparql/CHANGELOG.md) (Create)

*   **Type / Scope:** Package release changelog.
*   **Rationale:** Records the initial `0.1.0` milestone scope.
*   **Proposed Changes:** Document `## 0.1.0` covering the four public barrels, `GraphStore` / `InMemoryGraphStore`, `GspHttpClient`, `GspHttpHandler`, `RdfGraphMediaCodec` RDF 1.2 negotiation, bounded `multipart/form-data`, and `14 / 14` W3C GSP conformance.

#### 33. [README.md](../../packages/sparql/README.md) (Create)

*   **Type / Scope:** Package documentation and adapter guide.
*   **Rationale:** Guides package consumers on selecting the minimal public barrel and integrating `GspHttpHandler` with HTTP server frameworks.
*   **Proposed Changes:** Document barrel selection (`sparql.dart`, `gsp.dart`, `gsp_client.dart`, `gsp_server.dart`), Indirect vs. Direct addressing, quad-store semantics, quota configuration, and a ~15-line `package:shelf` / `dart:io` adapter example.

#### 34. [README.md](../../README.md) (Modify)

*   **Type / Scope:** Root workspace documentation.
*   **Rationale:** Keeps the root package table, multi-runtime test commands, and design document index synchronized with the workspace.
*   **Proposed Changes:** Add `package:sparql` to `## Packages`, add `cd ../sparql && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` under `## Development Commands`, and list `docs/designs/sparql_gsp.md` under `## Design Documents`.

### Verification Plan

*   **Dependency Resolution & Codegen Drift Check:**
    *(Note: To regenerate or verify drift against the upstream W3C corpus on a clean checkout, first clone `https://github.com/w3c/rdf-tests` into `specs/rdf-tests-main`; `--check` exits `0` when `specs/rdf-tests-main` is absent.)*
    ```sh
    dart pub get
    cd packages/sparql && dart run tool/generate_w3c_gsp_tests.dart --check
    ```
*   **Static Analysis, Formatting, & Dartdoc Verification:**
    ```sh
    dart analyze --fatal-infos
    dart format --output=none --set-exit-if-changed .
    cd packages/sparql && dart doc
    ```
*   **Cross-Platform Unit, Adversarial, Tree-Shaking, & W3C Conformance Tests:**
    ```sh
    (cd packages/iri && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)
    (cd packages/rdf_dart && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)
    (cd packages/sparql && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)
    ```
*   **Success Criteria:** `0` analyzer infos/warnings/errors, `0` dartdoc errors, `14 / 14` W3C GSP conformance scripts passing across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, and `3 / 3` `dart2js -O1` bundle symbol-isolation smoke tests passing.

--------------------------------------------------------------------------------

*Drafted with EGM*
