# W3C SPARQL 1.2 Protocol Clients & Query Results JSON Codec (`package:sparql` `0.2.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-12-01

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies **Milestone 2** of `package:sparql` (`0.2.0`). Subsequent `package:sparql` `0.3.0` and `package:oxigraph` `0.2.0` ([sparql_protocol_server.md](./sparql_protocol_server.md)) expanded `packages/sparql` to seven public barrels ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart)), extracted shared [sparql_http_response.dart](../../packages/sparql/lib/src/http/sparql_http_response.dart) (`SparqlHttpResponse` / `GspResponse`), added optional `Duration? timeout` on `SparqlQueryExecutor` / `SparqlUpdateExecutor`, construction-memoized `SparqlResultsDocument.minimumProfile`, and `SparqlEngineException` (subsequently relocated to [sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart) in `0.4.0`), added `scrubDiagnosticErrorMessage` and `sanitizeOutboundRetryAfter` to [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart), extended [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) (`negotiateResultsJsonAccept`, `resolveProtocolRequestContentType`, candidate-profile `Accept` scoring, and `.srj` headers omitting `; charset=utf-8`) and [sparql_protocol_coding.dart](../../packages/sparql/lib/src/protocol/sparql_protocol_coding.dart) (`tryDecodeStrictSparqlParams`), and updated [sparql_protocol_example.dart](../../packages/sparql/example/sparql_protocol_example.dart) to run `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` over `SparqlHttpHandler`. Subsequent `package:sparql` `0.4.0` ([sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md)) added an eighth barrel ([service_description.dart](../../packages/sparql/lib/service_description.dart)), IETF RFC 10008 HTTP `QUERY` (`SparqlQueryTransportMode.queryDirect` in [sparql_transport_mode.dart](../../packages/sparql/lib/src/protocol/sparql_transport_mode.dart) and read-only `QUERY` on `SparqlHttpHandler`), `maxGraphTriples` ([bounded_graph.dart](../../packages/sparql/lib/src/media/bounded_graph.dart)), `256` RDF nesting depth, non-browser `200 OK` `Content-Length` EOF checks (`HttpAbortableOperation.readVerified200Body`), sanitized `405` `allow` capture and constructor-level URL stripping on `SparqlStatusException` / `SparqlProtocolException` (backed by [sparql_base_exception.dart](../../packages/sparql/lib/src/sparql_base_exception.dart) and [sparql_iri_utils.dart](../../packages/sparql/lib/src/sparql_iri_utils.dart)), and frozen `GraphStore` `0.4.0` contracts (subsequently implemented on `OxigraphStore` alongside RocksDB persistence and native RDF 1.2 `load*` / `bulkLoad*` / `dump*` I/O in `package:oxigraph` `0.3.0`, [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md)).

The World Wide Web Consortium (W3C) Resource Description Framework (**RDF**) represents linked data as sets of three-part statements called **triples** (subject, predicate, object) grouped into **graphs**. Multiple graphs are organized into **datasets** consisting of a single **unnamed default graph** alongside zero or more **named graphs**, each identified by an Internationalized Resource Identifier (**IRI**, IETF RFC 3987—the Unicode generalization of an ASCII Uniform Resource Identifier, or **URI**, RFC 3986).

In `package:sparql` `0.1.0` ([sparql_gsp.md](./sparql_gsp.md)), the `egm_rdf` Dart Pub Workspace ([pubspec.yaml](../../pubspec.yaml)) implemented the W3C SPARQL 1.2 Graph Store Protocol (**GSP**), allowing applications to fetch, replace, merge, create, and delete whole RDF graphs over HTTP. However, whole-graph transfers cannot filter triples on the server, join patterns across graphs, return tabular variable projections, check boolean graph conditions, or run multi-graph server-side mutations. For fine-grained queries and mutations, RDF systems use **SPARQL**—the W3C query and update language for RDF—exposed over HTTP by the [W3C SPARQL 1.2 Protocol](https://www.w3.org/TR/sparql12-protocol/) (local specification [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html)) and serialized for tabular and boolean queries using the [W3C SPARQL 1.2 Query Results JSON Format](https://www.w3.org/TR/sparql12-results-json/) (`application/sparql-results+json`, `.srj`; local specification [SPARQL 1.2 Query Results JSON Format.html](../../specs/SPARQL%201.2%20Query%20Results%20JSON%20Format.html)):

*   **SPARQL Query forms (`SELECT`, `ASK`, `CONSTRUCT`, `DESCRIBE`):** `SELECT` returns a table of variable-binding rows (`SparqlSolution`s); `ASK` returns a `true`/`false` boolean result; and `CONSTRUCT` and `DESCRIBE` return an RDF `Graph` serialized in an RDF triples syntax such as Turtle (`text/turtle`) or N-Triples (`application/n-triples`).
*   **SPARQL Update operations (`INSERT DATA`, `DELETE WHERE`, `LOAD`, `CLEAR`, etc.):** Mutate one or more graphs inside a remote dataset in a single HTTP request without transferring unaffected triples over the network.

As of December 2026, no maintained Dart 3 package on `pub.dev` implements the W3C SPARQL 1.1 or 1.2 Protocol or the SPARQL 1.2 Query Results JSON format (including RDF 1.2 quoted triple terms and directional language-tagged literals) across the Native Dart Virtual Machine (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).

This document specifies **`packages/sparql` (`0.2.0`)**, extending `package:sparql` with three layered capabilities and zero new third-party dependencies ([pubspec.yaml](../../packages/sparql/pubspec.yaml)):

1.  **Transport-free query and update contracts ([sparql.dart](../../packages/sparql/lib/sparql.dart)):** Separate read-only `SparqlQueryExecutor` (`select`, `ask`, `construct`, `describe`, `query`, `close`) and write-only `SparqlUpdateExecutor` (`update`, `close`) interfaces shared by HTTP clients today and local engines (such as a planned Rust Oxigraph Foreign Function Interface, or **FFI**, package) later; typed result models (`SparqlQueryResult`, `SparqlResultsDocument`, `SparqlSelectResults`, `SparqlAskResult`, `SparqlGraphResult`) with flat slot-indexed `SparqlSolution` rows; distinct `SparqlQueryDataset` and `SparqlUpdateDataset` descriptors; injection-safe ground-term `encodeSparqlTerm(RdfTerm)` formatting; and a credential-redacted `SparqlProtocolException` hierarchy sharing a common `SparqlException` base interface with `GraphStoreException`.
2.  **W3C SPARQL 1.2 Query Results JSON codec ([results_json.dart](../../packages/sparql/lib/results_json.dart)):** Transport-free `dart:convert` `Codec<SparqlResultsDocument, String>` (`SparqlJsonResultsCodec` and `const sparqlJsonResults`) for `application/sparql-results+json` (`.srj`), supporting `SELECT` variable bindings and `ASK` boolean results, document-scoped `BlankNode` identity across rows and nested RDF 1.2 `"type": "triple"` terms, `"its:dir"` (`"ltr"` | `"rtl"`) directional language strings, `head` metadata (`vars`, `link`, `version`), pre-parse JSON container and cell-budget DoS guards, and RFC 6901 JSON Pointer error paths.
3.  **Cross-runtime W3C SPARQL 1.2 Protocol HTTP clients ([protocol_client.dart](../../packages/sparql/lib/protocol_client.dart)):** Single-endpoint `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` supporting `GET`, URL-encoded `POST` (`application/x-www-form-urlencoded`), direct `POST` (`application/sparql-query` / `application/sparql-update`), and two-stage `2,048`-byte `auto` switching, per-form `Accept` header narrowing, `RdfGraphMediaCodec` reuse for `CONSTRUCT`/`DESCRIBE`, opt-in `version` signaling, uniform redirect blocking (`followRedirects = false`), abortable pre-header and stream timeouts, `16 MiB` response byte caps, per-call HTTP headers, and query-stripped diagnostic redaction.

### Impact, Cost, and Scope

*   **Audience and Impact:** Dart backend services, command-line tools, and Flutter web, desktop, and mobile applications can execute SPARQL 1.1 and 1.2 queries and updates against W3C SPARQL 1.1/1.2-conformant triple stores (such as Oxigraph Server, Apache Jena Fuseki, Wikidata Query Service, Blazegraph, and GraphDB) while writing application logic against transport-free `SparqlQueryExecutor` and `SparqlUpdateExecutor` contracts that also accommodate future in-process stores.
*   **Payoff and Success Criteria:** Conformance verification requires (a) `.srj` decode and encode-to-decode round-trip blank-node bijection equivalence across all `55` official W3C `.srj` fixtures in `specs/rdf-tests-main/sparql/` (`4` in `sparql11/json-res`, `2` in `sparql11/aggregates`, and `49` in `sparql12/`) plus adversarial depth, sparse-cell, and malformed inputs, and (b) full SPARQL 1.2 Protocol client wire-encoding, redirect, timeout, quota, content-negotiation, and redaction test coverage over socket-free `MockClient.streaming`. Release gates require zero issues under `dart analyze --fatal-infos` and `dart doc`, dead-code elimination verification via `dart compile js -O1`, and `100%` pass rates across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Resource and Bundle Cost:** Adds zero external dependencies beyond `packages/sparql`'s existing `http`, `http_parser`, `iri`, and `rdf_dart` dependencies. Isolated entry-point barrels keep `lib/sparql.dart` and `lib/results_json.dart` free of `package:http` and RDF graph parsers, while passing `graphCodecs: const []` to `SparqlQueryHttpClient` eliminates `TurtleDecoder` and `NTriplesDecoder` from `SELECT`/`ASK`-only web builds.
*   **Timeline and Milestones:** Scoped as a single ~4–5 day milestone (`0.2.0`) partitioned into four incremental build-and-test phases (Phase 1: `package:rdf_dart` authority-delimiter hardening and helper exports, `lib/sparql.dart` contracts/models/escaping/exceptions, and scoped `lib/gsp.dart` exports; Phase 2: `lib/results_json.dart` `.srj` codec and unit/adversarial tests; Phase 3: shared `lib/src/http/` and `lib/src/media/` refinements plus `lib/protocol_client.dart` HTTP clients and wire/fault tests; Phase 4: offline W3C `.srj` conformance codegen, `0.2.0` documentation, `dart compile js -O1` tree-shaking verification, and multi-runtime test execution).

## The Problem

Developers building SPARQL-backed applications in Dart face four concrete obstacles today:

1.  **Whole-Graph GSP (`0.1.0`) Cannot Filter, Project, or Mutate Individual Triples on Remote Stores, and No Transport-Free Query/Update Contract Exists:**
    *   `GspHttpClient` ([gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart)) operates strictly on whole named or default graphs. Answering a targeted lookup (`SELECT ?label WHERE { <...> rdfs:label ?label }`), checking an existence invariant (`ASK`), extracting a computed subgraph (`CONSTRUCT` / `DESCRIBE`), or applying a conditional multi-graph mutation (`DELETE/INSERT WHERE`) over GSP requires downloading entire graphs into client memory and re-uploading them—which is unworkable against multi-gigabyte datasets such as Wikidata or production knowledge graphs.
    *   Without transport-free `SparqlQueryExecutor` and `SparqlUpdateExecutor` interfaces (including lifecycle `close()` parity with `GraphStore` and a shared `SparqlException` hierarchy), downstream libraries must couple directly to HTTP client classes and cannot swap between remote HTTP endpoints, test doubles, and future embedded FFI engines.
    *   Public endpoints such as Wikidata expose query-only URLs, while servers such as Oxigraph (`/query` vs. `/update`) and Fuseki (`/ds/query` vs. `/ds/update`) separate read and write endpoints under distinct authentication policies. Combining query and update methods onto a single client class blurs read-only and mutating capabilities at compile time.

2.  **SPARQL 1.2 `.srj` Payloads Introduce Recursive Triple Terms, Scoped Blank-Node Co-Reference, and Severe Stack/Heap Amplification:**
    *   `application/sparql-results+json` (`.srj`) encodes `SELECT` bindings and `ASK` booleans, and SPARQL 1.2 extends binding values with directional language strings (`"its:dir": "ltr" | "rtl"`), `"head": { "version": ... }`, and arbitrarily nested quoted triple terms (`"type": "triple"`, whose `"value"` contains recursive `"subject"`, `"predicate"`, and `"object"` term objects).
    *   Within a single `.srj` document, identical `"type": "bnode"` labels (`"b0"`) across different rows and inside nested `"triple"` terms denote the same `BlankNode` instance ([results-reifiedtriples-1.srj](../../specs/rdf-tests-main/sparql/sparql12/eval-triple-terms/results-reifiedtriples-1.srj#L108-L161)), whereas two separate `.srj` responses using `"b0"` must produce distinct `BlankNode` instances so cross-query results never collide.
    *   Within a `16 MiB` response budget, an untrusted endpoint can send `200,000+` nested JSON arrays/objects inside `jsonDecode` or `100,000+` nested `"triple"` objects—crashing the Dart VM or browser tab with an uncatchable `StackOverflowError`—or send wide sparse headers (`10,000` `"vars"` × `30,000` empty `{}` rows in `170 KB`) to force gigabyte-scale slot allocations. Even on benign high-row-count `SELECT` results, full-document JSON DOM materialization spikes transient heap ~12x–18x (`~200–300 MiB` at `16 MiB`), while allocating a `LinkedHashMap<String, RdfTerm>` and `UnmodifiableMapView` wrapper per row inflates retained row-wrapper memory ~4x–6x over flat slot arrays.

3.  **Standard `package:http` Defaults Cause Silent Write Loss on Redirects, Browser CORS Preflights, `414 URI Too Long` Errors, and Leaked Connections:**
    *   **Silent `POST` -> `GET` redirect write loss and `auto`-mode redirect drift:** `package:http` enables `followRedirects = true` by default on both `IOClient` (VM) and `BrowserClient` (`fetch` on JS/Wasm). Under RFC 9110 §15.4.2–15.4.4, `301`, `302`, and `303` redirects rewrite `POST` into a bodyless `GET` against the `Location` URL (while `307`/`308` forward mutations to unverified target URLs). Because bare `GET <endpoint>` on Fuseki, GraphDB, and Blazegraph returns `200 OK` (serving a SPARQL Service Description graph or HTML query form), and W3C SPARQL 1.2 Protocol §2.3.4 treats any `2XX` status as update success, following redirects on `POST` silently drops `INSERT`/`DELETE` updates during `http` -> `https` or `/sparql` -> `/sparql/` migrations and returns Service Description graphs instead of query results on `POST` `CONSTRUCT` requests—while following redirects on `GET` resolves relative `CONSTRUCT` IRIs against the stale pre-redirect base IRI.
    *   **URL length limits vs. browser CORS preflights:** Long `GET` queries or large `default-graph-uri` lists exceed proxy URL limits (`414 URI Too Long`). However, switching oversized queries from `GET` to direct `POST` (`Content-Type: application/sparql-query`) triggers cross-origin CORS `OPTIONS` preflight round-trips in browsers (`dart2js`/`dart2wasm`) because `application/sparql-query` is not a Fetch CORS-safelisted content type, and still places `default-graph-uri` / `named-graph-uri` in the URL query string. Conversely, URL-encoding multi-megabyte `INSERT DATA` payloads (`application/x-www-form-urlencoded`) expands non-ASCII and reserved characters up to `3x` on the wire compared to direct `POST` (`application/sparql-update`).
    *   **Dataset parameter divergence between Query and Update:** Under W3C SPARQL 1.2 Protocol §2.2.4, `default-graph-uri` and `named-graph-uri` override `FROM` and `FROM NAMED` across the entire query. Under §2.3.3, `using-graph-uri` and `using-named-graph-uri` cause a mandatory `4XX` rejection if combined with inline `USING`, `USING NAMED`, or `WITH` clauses and apply *only* to `WHERE` pattern matching—having no effect on `INSERT DATA`, `DELETE DATA`, `CLEAR`, or `LOAD`, which still write to the store's unnamed default graph. Sharing a single dataset parameter class across queries and updates invites accidental writes to the unnamed default graph.
    *   **Endpoint query parameters, pre-header/stream timeouts, and socket reuse:** Production endpoints frequently carry fixed routing parameters (`https://store.example/sparql?namespace=kb`), which `0.1.0`'s `validateStoreIri` ([gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart#L52-L74), [sparql_iri_utils.dart](../../packages/sparql/lib/src/sparql_iri_utils.dart#L22-L85)) rejects, and dataset graph IRIs in SPARQL Protocol may carry `#fragment`s (`%23`). Furthermore, wrapping client calls in external `Future.timeout()` aborts neither in-flight `window.fetch` / `HttpClientRequest` calls (before headers arrive) nor active `StreamedResponse.stream` subscriptions—exhausting Chrome's 6-connection-per-origin pool after six hung queries—whereas immediately cancelling short (`<= 4 KiB`) `200 OK` update bodies (such as Fuseki's 17-byte `"Update succeeded\n"`) forces `dart:io` to tear down keep-alive sockets.

4.  **SPARQL Escape Injection, Credential & Query-String PII Leaks, and Web Bundle Bloat:**
    *   Without a full SPARQL Abstract Syntax Tree (**AST**) parser, applications interpolate ground `RdfTerm` values into `VALUES` clauses, `FILTER` expressions, and `INSERT DATA` templates. Delegating to debug-only `RdfTerm.toString()` or escaping quotes/backslashes/newlines with `\u0022`, `\u005C`, `\u000A`, or `\u000D` enables SPARQL 1.1 escape injection because W3C SPARQL 1.1 §A.7 expands `\uXXXX` code-point escapes *before* lexical tokenization (`\"` via `\u0022` closes the string literal early). Emitting `BlankNode`s as `_:label` silently turns values into fresh existential variables in `WHERE` patterns and causes `400 Bad Request` in `VALUES` or `DELETE` templates.
    *   In `0.1.0`, `GspHttpClient` passed `uri.toString()` as the exception target (subsequently replaced by `formatRedactedEndpointTarget(uri)` in [gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart#L262) and constructor-level URL stripping in [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart#L15-L19)). On SPARQL `GET` requests (`<endpoint>?query=...&apikey=...`) or `3XX` `Location` redirect headers, retaining query strings leaks query filter PII or endpoint API keys into logs, while retaining `userInfo` in `CONSTRUCT` base IRIs leaks credentials into resolved graph terms. In addition, authority redaction in [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) does not yet stop literal `//` scans at ASCII whitespace or `%2F%2F` scans at percent-encoded SPARQL delimiters, causing false `***` over-redaction across adjacent tokens.
    *   Bundling `.srj` decoding together with `TurtleDecoder` and `NTriplesDecoder` forces browser dashboards that run only `SELECT` and `ASK` queries to ship unused RDF graph parsers in compiled JavaScript and WebAssembly bundles.

## Goals

*   **Transport-Free Query & Update Contracts, Result Models, Dataset Types, and Safe Term Escaping (`lib/sparql.dart`):**
    *   Export `SparqlQueryExecutor` (`select`, `ask`, `construct`, `describe`, `query`, `close`) and `SparqlUpdateExecutor` (`update`, `close`) from [sparql.dart](../../packages/sparql/lib/sparql.dart), keeping [gsp.dart](../../packages/sparql/lib/gsp.dart) scoped strictly to GSP exports plus `SparqlException`.
    *   Define `sealed class SparqlQueryResult` with `sealed class SparqlResultsDocument extends SparqlQueryResult` (`SparqlSelectResults` | `SparqlAskResult` retaining `value`, `links`, and `version`) and `SparqlGraphResult(Graph graph)`, backed by an immutable slot-indexed `SparqlSolution` (`UnmodifiableMapBase<String, RdfTerm>`) sharing a per-result `head.vars` column index and throwing `ArgumentError` on leading `'?'` or `'$'` variable sigils.
    *   Provide distinct `SparqlQueryDataset` (`defaultGraphIris`, `namedGraphIris`) and `SparqlUpdateDataset` (`usingGraphIris`, `usingNamedGraphIris`) descriptors accepting any schemed `Iri` (including `#fragment`s), ground-term-only `encodeSparqlTerm(RdfTerm)` formatting (`ECHAR`-safe for SPARQL 1.1 and 1.2, rejecting non-ground `BlankNode` and non-ground `TripleTerm` inputs via `RdfTerm.isGround`), and `SparqlException` shared by `GraphStoreException` and `SparqlProtocolException`.
*   **Zero-Dependency, Bounded W3C SPARQL 1.2 Query Results JSON Codec (`lib/results_json.dart`):**
    *   Implement `SparqlJsonResultsCodec` (`Codec<SparqlResultsDocument, String>`) and `const sparqlJsonResults` in a transport-free [results_json.dart](../../packages/sparql/lib/results_json.dart) barrel supporting `SELECT` and `ASK` `.srj` documents, document-scoped `BlankNode` identity across rows and nested `TripleTerm`s, iterative RDF 1.2 `"type": "triple"` decoding/encoding (`maxTripleTermDepth = 256`), `"its:dir"` (`"ltr"` | `"rtl"`) directional literals, `head` metadata (`vars`, `link`, `version`), and collision-free `BlankNode` label preservation on encode.
    *   Enforce a single-pass quote-aware UTF-8/UTF-16 container nesting guard (`maxJsonDepth = 1024`) ahead of `utf8.decoder.fuse(json.decoder)` so byte-oriented callers avoid allocating an intermediate full-document `String` and untrusted payloads cannot trigger `StackOverflowError`, cap total allocated `SELECT` row slots via `maxSelectCells` (`2,097,152` default) with zero-allocation shared empty rows, and report validation failures with RFC 6901 JSON Pointer paths (`/results/bindings/0/o/value/subject`) sanitized through `formatDiagnosticExcerpt`.
*   **Cross-Runtime W3C SPARQL 1.2 Protocol HTTP Clients With Redirect, Timeout, and Redaction Safety ([protocol_client.dart](../../packages/sparql/lib/protocol_client.dart)):**
    *   Implement `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` sharing extracted [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) and [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) utilities with `GspHttpClient`, preserving non-reserved query parameters on `endpointIri` (while rejecting reserved SPARQL protocol keys), encoding query/form parameters with RFC 3986 `%20` percent-encoding, and supporting explicit binding modes plus two-stage `2,048`-byte `auto` switching (`GET -> URL-encoded POST` on queries; `direct POST -> URL-encoded POST` on updates with non-empty dataset overrides).
    *   Narrow outbound `Accept` headers per query form (`application/sparql-results+json` on `select`/`ask`; `graphCodecs` on `construct`/`describe`; combined `Accept` on `query`), tolerate legacy `application/json` responses on `.srj` endpoints, support opt-in `RdfVersionProfile` operation signaling (`?version=` / form `version=` on `GET` and URL-encoded `POST`; `Content-Type` `; version=` media parameter on direct `POST`), and fail fast before network I/O if `construct()` or `describe()` is called when `graphCodecs` is empty.
    *   Disable HTTP redirect following uniformly (`request.followRedirects = false` on all `GET` and `POST` requests); enforce `maxResponseBytes` (`16 MiB` default), `http.AbortableRequest`-backed `requestTimeout` and per-call `timeout` (`SparqlTimeoutException`), protocol-owned `Accept`/`Content-Type` over validated per-call `headers`, `4 KiB` bounded draining on `2XX` update responses, `Retry-After` capture on `429`/`503`, credential- and query-stripped `endpointBaseIri` / `redactedTarget` / `location` diagnostics, and hardened authority-delimiter scanning in `package:rdf_dart` ([diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart)).
*   **Hermetic W3C `.srj` Conformance and Web Dead-Code Elimination (`0.2.0`):**
    *   Pass offline-generated conformance tests across all `55` official W3C `.srj` fixtures (`sparql11/json-res`, `sparql11/aggregates`, and `sparql12/`) using a row-ordered blank-node bijection comparator plus explicit `RdfTerm` assertions, alongside comprehensive socket-free `MockClient.streaming` protocol wire and fault tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   Verify via `dart compile js -O1` ([tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart)) that `lib/sparql.dart` and `lib/results_json.dart` retain zero HTTP client/transport or `TurtleDecoder`/`NTriplesDecoder` symbols, `SparqlQueryHttpClient(endpointIri: ..., graphCodecs: const [])` eliminates `TurtleDecoder` and `NTriplesDecoder`, and `SparqlUpdateHttpClient`-only entry points exclude `SparqlJsonResultsDecoder` and graph decoders.

## Non-Goals

*   **W3C SPARQL Query Results CSV Codec (`text/csv`):** Excluded because the W3C CSV format ([SPARQL 1.2 Query Results CSV and TSV Formats.html](../../specs/SPARQL%201.2%20Query%20Results%20CSV%20and%20TSV%20Formats.html) §3.2) strips IRI angle brackets, literal quotes, datatypes, language tags, and base directions, making lossless `RdfTerm` reconstruction impossible.
*   **W3C SPARQL Query Results TSV Codec (`text/tab-separated-values`) and Pluggable `SparqlResultMediaCodec` Seam in `0.2.0`:** Deferred to a future streaming milestone because TSV requires a dedicated Turtle-subset cell lexer, cannot represent `ASK` boolean results, and targets line-by-line row streaming rather than buffered document codecs (`N = 1` tabular codec in `0.2.0`).
*   **W3C SPARQL Query Results XML Codec (`application/sparql-results+xml`, `.srx`):** Excluded in `0.2.0` to avoid adding `package:xml` or maintaining a bespoke XML parser in `packages/sparql`.
*   **Pure-Dart SPARQL 1.2 Lexer, Grammar Parser, AST, or Query-Builder DSL:** Out of scope because safe `?var` parameter substitution requires scope-aware AST analysis across ~150 grammar productions, SPARQL `\uXXXX` code-point escapes interact with grammar tokenization, and both remote HTTP endpoints and future Oxigraph Rust FFI bindings already parse SPARQL strings natively.
*   **Incremental Row-Streaming APIs (`Stream<SparqlSolution>`) in `0.2.0`:** `0.2.0` decodes bounded responses in memory up to configurable `maxResponseBytes` (`16 MiB` default) using flat slot-indexed `SparqlSolution` storage; chunked JSON/TSV row streaming is deferred until `0.3.0+`.
*   **Custom Client Telemetry Callback Hooks (`onRequestComplete`):** Excluded in favor of standard `http.Client` middleware injection, per-call `headers` (`traceparent`, `Authorization`), `requestTimeout` / `timeout`, and structured fields on `SparqlProtocolException`.
*   **Server-Side `SparqlHttpHandler`, Server `mf:ProtocolTest` Harness, or In-Memory SPARQL Evaluation Engine:** `0.2.0` provides client-side HTTP protocol implementations and transport-free executor contracts; server HTTP routing for `/query` and `/update` (and the server-targeted W3C `sparql11/protocol/manifest.ttl` `mf:ProtocolTest` suite) belongs with a future backing query engine.

## Open Questions

*   None.

## Critical User Journeys (CUJs)

### CUJ 1: Executing Typed RDF 1.1 and RDF 1.2 Queries Across `auto` HTTP Bindings

*   **Given:** A Dart CLI or Flutter web application configures `SparqlQueryHttpClient(endpointIri: Iri.parse('https://rdf.example.org/sparql?namespace=prod'))` against a SPARQL 1.2 endpoint.
*   **When:**
    1.  The caller runs a short `select(sparql)` query returning IRI, directional literal (`"مرحبا"@ar--rtl`), shared `BlankNode`, and nested RDF 1.2 `TripleTerm` bindings, and destructures each `SparqlSolution` row using Dart 3 map patterns (`case {'s': IriTerm(:final iri), 'claim': TripleTerm(:final triple)}`).
    2.  The caller runs a `3,500`-byte `select(largeSparql, dataset: SparqlQueryDataset(defaultGraphIris: [Iri.parse('https://rdf.example.org/graphs/g1#v2')]))` under the default `SparqlQueryTransportMode.auto`.
    3.  The caller runs `ask(askSparql)`, `construct(constructSparql)`, `describe(describeSparql)`, and `query(userSuppliedSparql)` (for an arbitrary query string whose form is not known ahead of time), then calls `await client.close()`.
*   **Then:**
    *   Query (1) preserves `?namespace=prod`, sends `GET` (`<= 2,048` URL bytes) with `Accept: application/sparql-results+json`, decodes `"its:dir": "rtl"` and nested `"type": "triple"` values without recursion, preserves `BlankNode` identity across rows and nested triple terms within that response, and exposes `O(1)` column-indexed `SparqlSolution` lookups.
    *   Query (2) exceeds `2,048` URL bytes and switches automatically to `POST` with `Content-Type: application/x-www-form-urlencoded` (preserving `?namespace=prod` on the URL while encoding `query` and `default-graph-uri=https%3A%2F%2Frdf.example.org%2Fgraphs%2Fg1%23v2` in the UTF-8 body without triggering browser CORS preflights or `414 URI Too Long`).
    *   `ask()` returns `bool`; `construct()` and `describe()` advertise only `graphCodecs` (`text/turtle, application/n-triples;q=0.9`), resolve relative IRIs against the credential- and query-stripped `endpointBaseIri`, and return an unmodifiable `Graph`; and `query()` switches on the response `Content-Type` to return `SparqlSelectResults`, `SparqlAskResult`, or `SparqlGraphResult`.

### CUJ 2: Running Ground-Term-Escaped Multi-Graph Updates With Redirect Write-Loss Protection

*   **Given:** A backend service configures `SparqlUpdateHttpClient(endpointIri: Iri.parse('http://store.example.org/ds/update'))` and builds a `DELETE DATA` / `INSERT DATA` update script interpolating untrusted user strings (containing quotes, backslashes, newlines, and `Bidi_Control` characters) and RDF 1.2 ground `TripleTerm`s via `encodeSparqlTerm(term)`.
*   **When:**
    1.  A developer accidentally passes a `BlankNode` (or a `TripleTerm` containing a `BlankNode`) to `encodeSparqlTerm`.
    2.  The service executes `await updateClient.update(sparqlUpdate, dataset: SparqlUpdateDataset(usingGraphIris: [graphIri]), headers: {'traceparent': traceId})` against an endpoint that first responds with `301 Moved Permanently` (`Location: https://store.example.org/ds/update?using-graph-uri=...`) before the caller updates `endpointIri` to the `https://` URL and retries.
*   **Then:**
    *   (1) throws `ArgumentError` immediately in `O(1)` via `term.isGround`, explaining that blank nodes act as wildcards in `WHERE` patterns and are illegal in `VALUES`/`DELETE` templates. Ground literals escape `\b`, `\t`, `\n`, `\f`, `\r`, `"`, and `\` strictly via `ECHAR` so SPARQL 1.1 pre-lexer `\uXXXX` expansion cannot break out of string delimiters.
    *   (2) sends `POST` with `followRedirects = false` and `Content-Type: application/sparql-update` (appending `?using-graph-uri=...` while `<= 2,048` URL bytes). Instead of following `301` as a `GET` and treating a `200 OK` Service Description page as update success, the client rejects the redirect—throwing `SparqlStatusException(statusCode: 301, location: 'https://store.example.org/ds/update', ...)` on VM/`IOClient` (with query parameters stripped from `location`) or `SparqlTransportException` on `BrowserClient` (where WHATWG Fetch `redirect: 'error'` blocks redirects without exposing `3XX` headers). Once pointed at `https://`, the retry drains Fuseki's short (`<= 4 KiB`) `200 OK` confirmation body so the underlying TLS socket stays reusable.

### CUJ 3: Enforcing Depth & Cell Bounds, Quotas, Abortable Timeouts, and Credential/Query Redaction

*   **Given:** `SparqlQueryHttpClient` connects to `https://svc:s3cr3t@internal.example.org/sparql?apikey=tok_live_99` with `maxResponseBytes: 1024 * 1024` (`1 MiB`) and `requestTimeout: Duration(seconds: 5)`.
*   **When:** Untrusted or failing endpoints respond with: (a) a `1,100`-deep nested JSON array, a `300`-deep nested `"type": "triple"`, or `10,000` `"vars"` × `1,000` sparse rows in `.srj`, (b) a chunked `2 MiB` `.srj` stream without `Content-Length`, (c) a query that stalls either before response headers arrive or mid-stream after `200 OK`, and (d) a `400 Bad Request` on a `GET` query containing `FILTER(?email = "alice@example.org")` and `<https://other.example/id>`.
*   **Then:**
    *   (a) aborts deterministically with `SparqlFormatException` (`FormatException` in standalone `SparqlJsonResultsCodec`) before `json.decoder`, deep `TripleTerm` nesting, or `M × N` slot allocation can overflow the stack or heap.
    *   (b) cancels `response.stream` as soon as cumulative bytes cross `1 MiB` and throws `SparqlQuotaException`.
    *   (c) triggers `http.AbortableRequest` (aborting in-flight `window.fetch` / `HttpClientRequest`) and cancels any active `StreamSubscription` at `5` seconds—freeing the browser/VM HTTP connection slot—and throws `SparqlTimeoutException`.
    *   (d) throws `SparqlStatusException` whose `redactedTarget` is `'https://***@internal.example.org/sparql'` (stripping both `?apikey=tok_live_99` and `?query=...`), while literal `//` and percent-encoded `%2F%2F` authority scans in diagnostic excerpts stop at whitespace and SPARQL delimiters without corrupting `"alice@example.org"`.

### CUJ 4: Compiling a `SELECT`-Only Browser/Wasm Client With Graph-Parser Dead-Code Elimination

*   **Given:** A Flutter web dashboard imports `package:sparql/sparql.dart`, `package:sparql/results_json.dart`, and `package:sparql/protocol_client.dart`, instantiating `SparqlQueryHttpClient(endpointIri: endpointIri, graphCodecs: const [])` to run `select()` and `ask()` queries.
*   **When:** The application is compiled with `dart compile js -O1` (and `dart compile wasm`), and a caller also attempts `await client.construct('CONSTRUCT WHERE { ?s ?p ?o }')` on that `graphCodecs: const []` client.
*   **Then:**
    *   The compiled JavaScript output retains `SparqlQueryHttpClient` and `SparqlJsonResultsCodec` while tree-shaking `TurtleDecoder`, `TurtleEncoder`, `NTriplesDecoder`, `NTriplesEncoder`, `GspHttpHandler`, and `InMemoryDataset`.
    *   Calling `construct()` (or `describe()`) on a client configured with `graphCodecs: const []` fails synchronously before issuing an HTTP request by throwing `StateError` with an actionable message instructing the caller to supply at least one `RdfGraphMediaCodec`.

## Technical Plan (Architecture)

*(Section references `§2.1`–`§2.3` below refer to [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html); `SRJ §2`–`§6` refers to [SPARQL 1.2 Query Results JSON Format.html](../../specs/SPARQL%201.2%20Query%20Results%20JSON%20Format.html); `RFC 6901` refers to JSON Pointer; `RFC 3986` / `RFC 3987` refer to URI/IRI syntax; and `RFC 9110` refers to HTTP Semantics.)*

### 1. Six-Barrel Entry-Point Layout and Dependency Isolation

`packages/sparql` (`version: 0.2.0`) keeps its existing four runtime dependencies (`http: ^1.6.0`, `http_parser: ^4.1.2`, `iri: ^1.0.0`, `rdf_dart: ^0.5.0`) and expands from four to six public entry-point barrels while consolidating shared HTTP endpoint, header, timeout, and bounded-stream helpers in `lib/src/http/`:

```text
  Public Entry-Point Barrels (packages/sparql/lib/)
  ┌─────────────────────┐ ┌──────────────────┐ ┌─────────────────────┐ ┌─────────────────────┐
  │ sparql.dart         │ │ gsp.dart         │ │ results_json.dart   │ │ protocol_client.dart│
  │ (transport-free     │ │ (GSP contracts + │ │ (transport-free     │ │ (SparqlQueryHttp-   │
  │  GraphStore, Query/ │ │  SparqlException │ │  SparqlJsonResults- │ │  Client, Sparql-    │
  │  Update executors,  │ │  + InMemory-     │ │  Codec + results    │ │  UpdateHttpClient,  │
  │  results, datasets, │ │  GraphStore)     │ │  models; no http or │ │  RdfGraphMediaCodec,│
  │  encodeSparqlTerm,  │ └────────┬─────────┘ │  graph codecs)      │ │  contracts; no      │
  │  SparqlException)   │          │           └──────────┬──────────┘ │  server/dataset)    │
  └──────────┬──────────┘          │                      │            └──────────┬──────────┘
             │                     │                      │                       │
  ┌──────────┴──────────┐ ┌────────┴─────────┐ ┌──────────┴──────────┐ ┌──────────┴──────────┐
  │ lib/src/protocol/   │ │ lib/src/gsp/     │ │ lib/src/            │ │ lib/src/http/       │
  │ • sparql_exception  │ │ • graph_store    │ │  results_json/      │ │ • http_transport_   │
  │ • sparql_dataset    │ │ • gsp_exception  │ │ • sparql_json_      │ │   utils.dart        │
  │ • sparql_result     │ │ • gsp_target     │ │   results_codec     │ │   (endpoint IRI,    │
  │ • sparql_executor   │ │ • gsp_iri_coding │ │   (depth + cell     │ │    AbortableRequest,│
  │ • sparql_term_      │ │ • in_memory_     │ │    guards, .srj)    │ │    bounded streams, │
  │   encoder           │ │   graph_store    │ └─────────────────────┘ │    URI scrubbing)   │
  │ • sparql_protocol_  │ │ • client/ (GSP)  │ ┌─────────────────────┐ └──────────┬──────────┘
  │   coding            │ │ • server/ (GSP)  │ │ lib/src/media/      │◄───────────┤
  │ • sparql_query_     │ └──────────────────┘ │ • rdf_graph_media_  │            ▼
  │   http_client       │                      │   codec.dart        │ ┌─────────────────────┐
  │ • sparql_update_    │                      │ • content_          │ │ lib/src/            │
  │   http_client       │                      │   negotiation.dart  │ │  byte_budget_       │
  └──────────┬──────────┘                      └─────────────────────┘ │  transformer.dart   │
             ▼                                                         └─────────────────────┘
  ┌──────────────────────────────────────────────────────────────────────────────────────────┐
  │ package:rdf_dart (formatDiagnosticExcerpt, writeNTriplesString, surrogate check) + iri   │
  └──────────────────────────────────────────────────────────────────────────────────────────┘
  (Existing gsp_client.dart and gsp_server.dart remain isolated GSP HTTP barrels.)
```

*   **Barrel Boundaries:**
    *   [sparql.dart](../../packages/sparql/lib/sparql.dart) exports all transport-free contracts (`GraphStore`, `SparqlQueryExecutor`, `SparqlUpdateExecutor`), target/dataset/result models, `encodeSparqlTerm`, and `SparqlException` / `GraphStoreException` / `SparqlProtocolException` hierarchies with zero imports of `package:http`, `package:http_parser`, `InMemoryDataset`, or RDF graph syntax codecs.
    *   [gsp.dart](../../packages/sparql/lib/gsp.dart) replaces `export 'sparql.dart';` with an explicit `show` export list covering only GSP contracts, `SparqlException`, `GraphStoreException` subtypes, and `InMemoryGraphStore`, preventing query/update symbols from leaking into GSP-only imports.
    *   [results_json.dart](../../packages/sparql/lib/results_json.dart) exports `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, `sparqlJsonResults`, and the `.srj`-relevant result types (`SparqlResultsDocument`, `SparqlSelectResults`, `SparqlAskResult`, `SparqlSolution`) with zero `package:http` or Turtle/N-Triples imports.
    *   [protocol_client.dart](../../packages/sparql/lib/protocol_client.dart) exports `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `SparqlQueryTransportMode`, `SparqlUpdateTransportMode`, `RdfGraphMediaCodec`, `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, `sparqlJsonResults`, and re-exports the SPARQL query/update contracts, result models, datasets, `encodeSparqlTerm`, and `SparqlException` / `SparqlProtocolException` subtypes—without exporting `GspHttpHandler`, `InMemoryGraphStore`, or `InMemoryDataset`.
*   **Single-Owner Dartdoc Canonicalization:** Each exported symbol has at most one `{@canonicalFor ...}` barrel owner under [dartdoc_options.yaml](../../packages/sparql/dartdoc_options.yaml): [sparql.dart](../../packages/sparql/lib/sparql.dart) owns transport-free contracts, datasets, result models, exceptions, and `encodeSparqlTerm`; [results_json.dart](../../packages/sparql/lib/results_json.dart) owns `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, and `sparqlJsonResults`; [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart) retains `RdfGraphMediaCodec` and `GspHttpClient`; and [protocol_client.dart](../../packages/sparql/lib/protocol_client.dart) owns `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `SparqlQueryTransportMode`, and `SparqlUpdateTransportMode`.

### 2. Transport-Free Contracts, Result Models, Slot-Indexed `SparqlSolution`, & `encodeSparqlTerm` (`lib/sparql.dart`)

> [!NOTE]
> `package:sparql` `0.3.0` ([sparql_protocol_server.md](./sparql_protocol_server.md)) additively extended the `0.2.0` contracts below with optional per-call `Duration? timeout` parameters on `SparqlQueryExecutor` and `SparqlUpdateExecutor`, construction-memoized `RdfVersionProfile minimumProfile` on `SparqlResultsDocument`, and a disjoint `SparqlEngineException` hierarchy for local evaluation engines. `package:sparql` `0.4.0` ([sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md)) added constructor-level URL query/credential stripping across `SparqlProtocolException` and `GraphStoreException`, sanitized `405` `String? allow` capture on `SparqlStatusException` and `GraphStoreStatusException`, `GraphStoreTimeoutException`, `SparqlQueryTransportMode.queryDirect`, and `maxGraphTriples` (`1,000,000` default) on `SparqlQueryHttpClient`.

#### 2.1 Shared `SparqlException` Hierarchy

```dart
/// Common exception interface shared by `GraphStoreException` and
/// [SparqlProtocolException] so callers can catch either protocol with
/// `on SparqlException` while preserving per-protocol exhaustive switches.
abstract interface class SparqlException implements Exception {
  /// Bounded, credential-redacted, query-stripped endpoint or target label.
  String get redactedTarget;

  /// Human-readable, log-safe failure description.
  String get message;
}

sealed class GraphStoreException implements SparqlException { ... }

sealed class SparqlProtocolException implements SparqlException {
  @override
  final String redactedTarget;
  ...
}
```

`SparqlProtocolException` defines six `final` subtypes aligned with `GraphStoreException`:

| Subtype | Structured Fields | Trigger Condition |
| :--- | :--- | :--- |
| `SparqlStatusException` | `statusCode`, `method`, `redactedTarget`, `responseExcerpt` (`<= 120` code units), `location` (query-stripped redacted `Location` on `3XX`), `retryAfter` (sanitized `Retry-After` on `429`/`503`) | Non-`200` on query, non-`2XX` on update, or any `3XX` redirect response when status headers are surfaced (`IOClient` / custom `http.Client`). |
| `SparqlFormatException` | `method`, `redactedTarget`, `causeMessage`, `responseExcerpt` (`<= 120` code units on `200 OK` header/body failures) | Missing/malformed/unsupported `Content-Type`, malformed `Content-Length`, invalid UTF-8, invalid `.srj` JSON/schema/cell quota, or invalid Turtle/N-Triples / RDF `version=` profile. |
| `SparqlUnexpectedResultException` | `method`, `expectedForm` (`'SELECT'` \| `'ASK'` \| `'CONSTRUCT'` \| `'DESCRIBE'`), `actualKind` (response media type or result variant), `redactedTarget`, `causeMessage` | Response `Content-Type` or decoded `SparqlQueryResult` variant belongs to a valid SPARQL/RDF family that does not match the typed executor method (`select`, `ask`, `construct`, `describe`). |
| `SparqlQuotaException` | `limitName`, `maxAllowed`, `observed`, `redactedTarget` | Response `Content-Length` or streamed byte count exceeds `maxResponseBytes`. |
| `SparqlTimeoutException` | `method`, `timeout` (`Duration`), `redactedTarget`, `causeMessage` | Request headers or response body stream exceeds `requestTimeout` / per-call `timeout` (`AbortableRequest` triggered and active stream cancelled before throwing). |
| `SparqlTransportException` | `method`, `redactedTarget`, `causeMessage` | Underlying `http.ClientException` (including `BrowserClient` WHATWG Fetch `redirect: 'error'` rejections) or mid-stream transport failure. |

#### 2.2 Result Hierarchy and Slot-Indexed `SparqlSolution`

```dart
sealed class SparqlQueryResult {
  const SparqlQueryResult._();
}

sealed class SparqlResultsDocument extends SparqlQueryResult {
  /// Unmodifiable list of metadata link URIs from `"head"."link"` (empty if omitted).
  final List<String> links;

  /// Optional SPARQL results version string from `"head"."version"`.
  final String? version;

  const SparqlResultsDocument._({required this.links, this.version}) : super._();
}

final class SparqlSelectResults extends SparqlResultsDocument {
  /// Unmodifiable ordered variable names from `"head"."vars"` (without `?` / `$`).
  final List<String> variables;

  /// Unmodifiable list of slot-indexed solution rows.
  final List<SparqlSolution> bindings;

  factory SparqlSelectResults({
    required Iterable<String> variables,
    Iterable<Map<String, RdfTerm>> bindings = const <Map<String, RdfTerm>>[],
    Iterable<String> links = const <String>[],
    String? version,
  }) => ...;

  bool get isEmpty => bindings.isEmpty;
  bool get isNotEmpty => bindings.isNotEmpty;
  int get length => bindings.length;
}

final class SparqlAskResult extends SparqlResultsDocument {
  final bool value;

  SparqlAskResult(
    this.value, {
    super.links = const <String>[],
    super.version,
  }) : super._();
}

final class SparqlGraphResult extends SparqlQueryResult {
  /// Unmodifiable snapshot graph produced by `CONSTRUCT` or `DESCRIBE`.
  final Graph graph;

  SparqlGraphResult(Graph graph) : graph = graph.asUnmodifiable(), super._();
}
```

*   **Slot-Indexed `SparqlSolution` Storage (`UnmodifiableMapBase<String, RdfTerm>`):**
    *   `SparqlSelectResults` validates `variables` once (allowing `0` projected variables while requiring each variable-name string to be non-empty, unique, free of leading `'?'`/`'$'` sigils, and free of unpaired UTF-16 surrogates), builds one `Map<String, int>` mapping each variable name to its slot index `0..N-1`, and shares that index across every row.
    *   Each `SparqlSolution` has a package-private constructor storing a flat `List<RdfTerm?>` (`null` for unbound variables, or a shared zero-allocation `const <RdfTerm?>[]` sentinel when `0` variables are bound in that row) plus its bound-entry count—cutting retained row-wrapper memory ~4x–6x over per-row `LinkedHashMap` + `UnmodifiableMapView` allocations while preserving `O(1)` lookup and Dart 3 map pattern matching (`case {'s': IriTerm(:final iri)}`). Undeclared binding keys are rejected per W3C SRJ §3.2.1.
    *   `keys` iterates only bound variable names in `variables` order, and `operator ==(Object other)` compares against `other is SparqlSolution` over bound `(variable, RdfTerm)` pairs (preserving `Object.==` symmetry against `LinkedHashMap`, paired with order-independent `Object.hashAllUnordered`).
    *   **Sigil Guard:** Passing a `String` starting with `'?'` or `'$'` to `row[key]`, `row.containsKey(key)`, or `row.isBound(variable)` throws `ArgumentError.value` explaining that variable names omit leading SPARQL sigils (whereas `row == {'?s': term}` uses internal slot lookups and returns `false` without throwing).

#### 2.3 Separate Dataset Descriptors & Executor Contracts

```dart
/// Protocol-level dataset override for SPARQL Query (`default-graph-uri`,
/// `named-graph-uri` per SPARQL 1.2 Protocol §2.2.4). Accepts any schemed [Iri],
/// including IRIs with `#fragment`s.
final class SparqlQueryDataset {
  final List<Iri> defaultGraphIris;
  final List<Iri> namedGraphIris;

  SparqlQueryDataset({
    Iterable<Iri> defaultGraphIris = const <Iri>[],
    Iterable<Iri> namedGraphIris = const <Iri>[],
  });
}

/// Protocol-level `WHERE`-clause dataset override for SPARQL Update
/// (`using-graph-uri`, `using-named-graph-uri` per SPARQL 1.2 Protocol §2.3.3).
/// Scopes `WHERE` matching only; ignored by `INSERT DATA`, `DELETE DATA`,
/// `CLEAR`, and `LOAD`, and rejected with `4XX` if combined with inline
/// `USING`, `USING NAMED`, or `WITH` clauses.
final class SparqlUpdateDataset {
  final List<Iri> usingGraphIris;
  final List<Iri> usingNamedGraphIris;

  SparqlUpdateDataset({
    Iterable<Iri> usingGraphIris = const <Iri>[],
    Iterable<Iri> usingNamedGraphIris = const <Iri>[],
  });
}

abstract interface class SparqlQueryExecutor {
  Future<SparqlSelectResults> select(String query, {SparqlQueryDataset? dataset});
  Future<bool> ask(String query, {SparqlQueryDataset? dataset});
  Future<Graph> construct(String query, {SparqlQueryDataset? dataset});
  Future<Graph> describe(String query, {SparqlQueryDataset? dataset});
  Future<SparqlQueryResult> query(String query, {SparqlQueryDataset? dataset});
  Future<void> close();
}

abstract interface class SparqlUpdateExecutor {
  Future<void> update(String update, {SparqlUpdateDataset? dataset});
  Future<void> close();
}
```

#### 2.4 Ground-Term SPARQL Escaping (`encodeSparqlTerm`)

`String encodeSparqlTerm(RdfTerm term)` formats ground RDF 1.1 and 1.2 terms for safe interpolation into `VALUES`, `FILTER`, and `INSERT DATA` / `DELETE DATA` templates without coupling to debug-only `RdfTerm.toString()`:

1.  **`O(1)` Ground-Term Enforcement:** Checks `if (!term.isGround)` (memoized on `TripleTerm`, `const` on `IriTerm`/`Literal`/`BlankNode`) and throws `ArgumentError.value` explaining that `BlankNode`s act as existential wildcards in `WHERE` patterns and are illegal in `VALUES` and `DELETE` templates.
2.  **Zero-Allocation Iterative `TripleTerm` Unwrapping:** Because `Triple.subject` (`RdfSubject`) and `Triple.predicate` (`IriTerm`) cannot contain `TripleTerm`s, nested ground `TripleTerm`s occur strictly in `triple.object` and unwrap via a single `int depth = 0` tail loop (`<<( <s> <p> <o> )>>`) with `O(1)` call-stack and `O(1)` heap overhead.
3.  **SPARQL 1.1 & 1.2 Formatting Rules:**
    *   `IriTerm`: emits `<${iri.value}>` directly, relying on `package:iri`'s W3C RDF 1.2 Appendix G validation (which guarantees `iri.value` contains no `<= 0x20`, `<>"{}|^\``, `0x7F..0x9F`, noncharacter, or `Bidi_Control` code points, avoiding invalid SPARQL 1.1/1.2 `\u0020`/`\u003E` escapes inside `<IRIREF>`).
    *   `Literal`: reuses `writeNTriplesString` exported from `package:rdf_dart`—escaping `\b`, `\t`, `\n`, `\f`, `\r`, `"`, and `\` strictly via **`ECHAR`** (never `\u0022`, `\u005C`, `\u000A`, or `\u000D`, preventing SPARQL 1.1 pre-lexer escape expansion from breaking out of quotes) and remaining ASCII/C1 controls, noncharacters, and `Bidi_Control` code points via `UCHAR`—followed by `@${lang.toLowerCase()}--${dir.value}` for `rdf:dirLangString`, `@${lang.toLowerCase()}` for `rdf:langString`, no suffix for `xsd:string`, or `^^<${datatype.value}>` for all other datatypes.

### 3. W3C SPARQL 1.2 Query Results JSON Codec (`lib/results_json.dart`)

`SparqlJsonResultsCodec extends Codec<SparqlResultsDocument, String>` (with default singleton `const sparqlJsonResults = SparqlJsonResultsCodec()`) supports configurable `maxJsonDepth` (default `1024`), `maxTripleTermDepth` (default `256`), and `maxSelectCells` (default `2097152`), validated `> 0` via `RangeError.value` checks at the entry of `decoder`, `encoder`, `decode`, `encode`, `decodeUtf8`, `convert`, and `convertUtf8`:

*   **Pre-Parse Structural Depth Guard & Progressive Cell Budget:**
    *   `SparqlJsonResultsDecoder.convertUtf8(Uint8List bytes)` (also exposed as `SparqlJsonResultsCodec.decodeUtf8(Uint8List bytes)`) scans the UTF-8 byte buffer in a single quote-aware pass (`1`-based container depth, clamped at `0` on unmatched closing brackets) and throws `FormatException` before invoking `const Utf8Decoder(allowMalformed: false).fuse(json.decoder)` if nesting exceeds `maxJsonDepth` (`1024 >= 2 * 256 + 5 = 517`, preserving round-trip symmetry for `256`-deep `TripleTerm`s while preventing `StackOverflowError` and avoiding a contiguous `16–32 MiB` intermediate `String`). `convert(String)` runs the equivalent UTF-16 pre-scan.
    *   During `SELECT` row conversion, empty `{}` rows share a single `SparqlSolution` sentinel, each row charges `(bindingObj.isEmpty ? 1 : columnCount)` against `maxSelectCells` (`FormatException` on overflow), and `bindingsJson[i] = null` is cleared progressively so JSON DOM maps and `SparqlSolution` rows do not stack simultaneously.
*   **Document & Term Validation (`SRJ §2`–`§4`) With RFC 6901 JSON Pointer Diagnostics:**
    *   Root must be a JSON object containing a `"head"` object; unknown vendor extension keys on root, `"head"`, and `"results"` are tolerated, and all JSON strings (`head.vars`, `head.link`, `head.version`, `bnode` labels) are checked against unpaired UTF-16 surrogates via `findUnpairedSurrogateOffset` (`package:rdf_dart`).
    *   `"head"."link"` (optional) must be an array of strings; `"head"."version"` (optional) must be a string; `"boolean"` and `"results"` are mutually exclusive (`FormatException` at `/`):
        *   **`ASK` (`"boolean"`):** `"boolean"` must be a JSON `bool`, and `"head"."vars"` must be absent (`FormatException` at `/head/vars` per `SRJ §4.1`).
        *   **`SELECT` (`"results"`):** requires `"head"."vars"` (an array of `0` or more unique, non-empty strings without leading `'?'` or `'$'`) and `"results"."bindings"` (an array of objects whose keys must all be declared in `"head"."vars"` per `SRJ §3.2.1`). Allocates one document-scoped `Map<String, BlankNode>` shared across all rows and nested `TripleTerm`s.
    *   **Term-Type Validation Rules (`SRJ §3.2.2`):**
        *   `"type": "uri"`: requires valid `Iri.tryParse(value)` -> `IriTerm`; rejects `"xml:lang"`, `"its:dir"`, `"datatype"`, and unknown keys.
        *   `"type": "bnode"`: requires non-empty surrogate-free string `"value"` -> document-scoped `BlankNode(value)`; rejects `"xml:lang"`, `"its:dir"`, `"datatype"`, and unknown keys.
        *   `"type": "literal"`: requires string `"value"` and rejects unknown keys; `"its:dir"` (`"ltr"` | `"rtl"`) requires `"xml:lang"` (`LanguageTag.tryParse`); when `"xml:lang"` is present without `"its:dir"`, `"datatype"` must be omitted or `rdf:langString`; when both `"xml:lang"` and `"its:dir"` are present, `"datatype"` must be omitted or `rdf:dirLangString`; when `"xml:lang"` is absent, `"datatype"` defaults to `xsd:string` and rejects `rdf:langString` / `rdf:dirLangString` or invalid IRIs.
        *   `"type": "triple"`: requires `"value"` object containing strictly `"subject"`, `"predicate"`, and `"object"` (rejecting `"xml:lang"`, `"its:dir"`, `"datatype"`), decoded iteratively via an explicit work stack (`<= maxTripleTermDepth`) enforcing `subject is RdfSubject` (`IriTerm | BlankNode`) and `predicate is IriTerm`.
    *   Every validation failure formats an RFC 6901 JSON Pointer (`~` -> `~0`, `/` -> `~1`, e.g., `/results/bindings/0/o/value/subject`) sanitized via `formatDiagnosticExcerpt`.
    *   On encode, `SparqlJsonResultsEncoder` preserves unclaimed non-empty surrogate-free `BlankNode.debugLabel` strings per document with collision-free `b0`, `b1`, ... fallback, omits `"link"` when empty and `"version"` when `null`, omits `"datatype"` on `xsd:string` and language-tagged literals (`SRJ §3.2.2`), normalizes `"xml:lang"` via `language.toLowerCase()`, emits `"its:dir"` on directional literals, and serializes nested `TripleTerm`s iteratively up to `maxTripleTermDepth` (throwing `FormatException` on depth overflow).

### 4. Cross-Runtime SPARQL 1.2 Protocol HTTP Clients (`lib/protocol_client.dart`)

#### 4.1 Endpoint Validation, Query-Parameter Preservation, and RFC 3986 Encoding

`validateProtocolEndpointIri(Iri endpointIri)` ([sparql_protocol_coding.dart](../../packages/sparql/lib/src/protocol/sparql_protocol_coding.dart)) shares canonical HTTP/HTTPS endpoint validation (`http`/`https` scheme, non-empty `host`, no `#fragment`, no literal/percent-encoded `.` or `..` dot segments, and `Iri.toUri()` path-fidelity verification) with GSP's `validateStoreIri` via [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart), adding three SPARQL Protocol rules:

1.  **Preserves Non-Reserved Base Query Parameters:** Percent-decodes raw base query keys (rejecting empty `?` or empty `&`-separated segments with `ArgumentError.value`) and rejects any reserved SPARQL Protocol key (`query`, `update`, `version`, `default-graph-uri`, `named-graph-uri`, `using-graph-uri`, `using-named-graph-uri`), while preserving all non-reserved base query pairs verbatim on outbound URLs.
2.  **Credential- and Query-Stripped `endpointBaseIri` and `redactedTarget`:** Precomputes `endpointBaseIri` (`scheme + host + port + path` with `userInfo`, `query`, and `fragment` stripped—used as `baseIri` when decoding `CONSTRUCT`/`DESCRIBE` graphs so endpoint credentials never leak into graph terms) and `redactedTarget` (`scheme://redacted-authority/path`, stripping `?apikey=...` and `?query=...`).
3.  **Surrogate Validation & RFC 3986 `%20` Encoding:** Validates query and update strings against unpaired UTF-16 surrogates up front (`ArgumentError.value`) so `postDirect` never silently emits `U+FFFD`, and encodes all query and `application/x-www-form-urlencoded` parameters via `Uri.encodeComponent` (`%20`, never `+`), preserving `#fragment`s (`%23`) in dataset IRIs.

#### 4.2 Two-Stage `auto` Transport Modes & Opt-In `version` Signaling

Both clients default to `auto` with a `2,048`-byte full-URI threshold (`defaultAutoMaxUrlBytes = 2048`):

| Client | Mode | Wire Method & `Content-Type` | Dataset & Opt-In `version` Placement |
| :--- | :--- | :--- | :--- |
| `SparqlQueryHttpClient` | `auto` (`<= 2,048` URL bytes) / `get` | `GET` (no body) | URL query: base params + `query` + optional `version` + `default-graph-uri` / `named-graph-uri`. |
| `SparqlQueryHttpClient` | `auto` (`> 2,048` URL bytes) / `postUrlEncoded` | `POST`, `application/x-www-form-urlencoded` | Base params on URL; `query`, optional `version`, and dataset params in UTF-8 form body (CORS-safelisted; avoids `414 URI Too Long`). |
| `SparqlQueryHttpClient` | `postDirect` | `POST`, `application/sparql-query` (`; version=<label>` if opt-in `version != null`) | Base params + dataset params on URL (`version` strictly in `Content-Type` media parameter, never in URL query per `§2.2.3`); raw UTF-8 query in body. |
| `SparqlUpdateHttpClient` | `auto` (empty dataset or `<= 2,048` URL bytes) / `postDirect` | `POST`, `application/sparql-update` (`; version=<label>` if opt-in `version != null`) | Base params + `using-graph-uri` / `using-named-graph-uri` on URL (`version` strictly in `Content-Type` per `§2.3.2`); raw UTF-8 update in body (avoids `%XX` `3x` expansion on large `INSERT DATA`, including on long pre-signed URLs when `dataset` is empty). |
| `SparqlUpdateHttpClient` | `auto` (non-empty dataset & `> 2,048` URL bytes) / `postUrlEncoded` | `POST`, `application/x-www-form-urlencoded` | Base params on URL; `update`, optional `version`, and `using-*` params in UTF-8 form body. |

Opt-in `RdfVersionProfile? version` defaults to `null` (omitted from outbound requests so SPARQL 1.1 endpoints do not reject requests with `4XX` under `§2.1`).

#### 4.3 HTTP Safety: Uniform Redirect Blocking, Per-Form `Accept`, Abortable Timeouts, & Keep-Alive Draining

*   **Uniform Redirect Blocking (`followRedirects = false`):** Every outbound `GET` and `POST` request sets `request.followRedirects = false`, eliminating both `301`/`302`/`303` `POST`-to-`GET` silent write loss, unverified `307`/`308` cross-URL write forwarding, `2,048`-byte `auto`-mode redirect cliffs, and post-redirect `CONSTRUCT` `baseIri` drift. On `IOClient` and custom `http.Client` implementations, `3XX` responses throw `SparqlStatusException` carrying the query-stripped redacted `location`; on `BrowserClient` (`chrome:dart2js`, `chrome:dart2wasm`), WHATWG Fetch `RequestInit(redirect: 'error')` aborts redirects without exposing `3XX` headers and surfaces `SparqlTransportException`.
*   **Per-Form `Accept` Negotiation, `200 OK` Error Precedence, & Empty `graphCodecs` Guard:**
    *   `select()` / `ask()`: sends parameter-free `Accept: application/sparql-results+json`.
    *   `construct()` / `describe()`: throws `StateError` synchronously before any HTTP I/O if `graphCodecs.isEmpty`; otherwise sends `Accept` built from `graphCodecs` ([content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart)).
    *   `query()`: sends `Accept: application/sparql-results+json` when `graphCodecs.isEmpty`, or `application/sparql-results+json, <graphCodecs[0].primaryMimeType>, <graphCodecs[1].primaryMimeType>;q=0.9, ...` (equal `q=1.0` for `.srj` and primary graph codec).
    *   Inbound `200 OK` responses apply deterministic `Content-Type` validation: (1) missing/malformed `Content-Type`, duplicate parameters, non-`utf-8` `charset`, or unknown `version=` labels throw `SparqlFormatException` (capturing a `<= 1 KiB` `responseExcerpt`); (2) cross-family W3C media types (RDF graph types on `select`/`ask`—even when `graphCodecs.isEmpty`—or SPARQL tabular/boolean result types on `construct`/`describe`) throw `SparqlUnexpectedResultException`; (3) `additionalMimeTypes` (`text/plain` N-Triples fallback) is enabled only on `construct()` and `describe()` (never on `select()`, `ask()`, or `query()`); and (4) all other unsupported media types (such as `text/html`) throw `SparqlFormatException` with a `<= 1 KiB` `responseExcerpt`.
*   **Abortable Timeouts, Protocol-Owned Headers, and `4 KiB` Update Draining ([http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart)):**
    *   Both clients accept optional constructor `Duration? requestTimeout` (`> Duration.zero` validated) and per-call `Duration? timeout` plus `Map<String, String>? headers` and `transportMode`.
    *   Outbound requests use `SparqlAbortableOperation` (`http.AbortableRequest` wired to a single request-scoped deadline timer spanning `client.send(request)`, `200 OK` body reads, `4 KiB` `2XX` update draining, and `1 KiB` error-excerpt reads)—aborting in-flight `window.fetch` / `HttpClientRequest` calls and cancelling active stream subscriptions on expiry (`SparqlTimeoutException`).
    *   `defaultHeaders` and per-call `headers` are validated against RFC 9110 token names and field-content bytes (`ArgumentError.value`) and merged case-insensitively before applying protocol-owned `Accept` (on `SparqlQueryHttpClient`) and `Content-Type` (on `POST`).
    *   On `SparqlUpdateHttpClient`, any `2XX` status (`200..299` per `§2.3.4`) drains up to `4 KiB` within the active deadline so short confirmation bodies complete and preserve `dart:io` keep-alive sockets before cancelling larger bodies.
*   **`package:rdf_dart` Authority-Delimiter Hardening:** [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) terminates literal `//` authority scans at ASCII whitespace (`<= 0x20`) and `%2F%2F` authority scans at `+` and percent-encoded whitespace/SPARQL delimiters (`%09`, `%0A`, `%0D`, `%20`, `%22`, `%27`, `%3C`, `%3E`), preventing false `***` spans across adjacent SPARQL tokens.

### 5. Hermetic W3C `.srj` Conformance Codegen (`55` Fixtures) & Protocol Client Suite

Following [generate_w3c_gsp_tests.dart](../../packages/sparql/tool/generate_w3c_gsp_tests.dart), an offline generator [generate_w3c_results_json_tests.dart](../../packages/sparql/tool/generate_w3c_results_json_tests.dart) (supporting `--check` in CI) compiles untracked `./specs/` `.srj` fixtures into a `dart:io`-free test file (excluded from `pub.dev` via [.pubignore](../../packages/sparql/.pubignore)):

1.  **[w3c_results_json_test.dart](../../packages/sparql/test/w3c_results_json_test.dart) (`55` W3C `.srj` fixtures):** Embeds all `55` official W3C `.srj` files (`4` in `sparql11/json-res`, `2` in `sparql11/aggregates`, and `49` in `sparql12/` across `eval-triple-terms`, `expression`, `lang-basedir`, and `rdf11`), verifying `sparqlJsonResults.decodeUtf8` and `encode -> decode` round-trip equivalence via a row-ordered blank-node bijection comparator (maintaining forward and inverse `BlankNode` identity maps across rows and nested `TripleTerm`s) plus explicit `RdfTerm` assertions on representative RDF 1.1 and 1.2 fixtures (`jsonres01`–`04`, `langdir-literal`, `results-reifiedtriples-1`, `results-tripleterms-1`).
2.  **[protocol_client_test.dart](../../packages/sparql/test/protocol_client_test.dart) (Client Wire & Fault Suite):** Exercises `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` over `MockClient.streaming` across all W3C SPARQL 1.2 Protocol request bindings (`GET`, `postUrlEncoded`, `postDirect`, `2,048`-byte `auto` transitions, `#fragment` dataset IRIs, base query preservation, opt-in `version`, per-form `Accept`, uniform redirect blocking, abortable pre-header/mid-stream timeouts, byte quotas, `4 KiB` update draining, and credential/query redaction) across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

## Risks & Mitigations

*   **Silent Update Write Loss, Service-Description Confusion, or `baseIri` Drift on HTTP Redirects:**
    *   *Risk:* Default `package:http` redirect following rewrites `301`/`302`/`303` `POST` requests into bodyless `GET`s (returning `200 OK` Service Description responses that masquerade as update success), forwards `307`/`308` writes to unverified URLs, and causes `GET` `CONSTRUCT` responses to resolve relative IRIs against stale pre-redirect base IRIs.
    *   *Mitigation:* Set `request.followRedirects = false` uniformly on all `GET` and `POST` requests—surfacing `SparqlStatusException` (with query-stripped `location`) on `IOClient`/custom clients and `SparqlTransportException` on `BrowserClient` (`fetch` `redirect: 'error'`).
*   **`StackOverflowError`, Sparse `M × N` Slot OOM, and JSON DOM Heap Amplification on Untrusted `.srj` Payloads:**
    *   *Risk:* Deeply nested JSON containers or recursive `"type": "triple"` values overflow the call stack; wide sparse headers (`10,000` `"vars"` × `30,000` `{}` rows in `170 KB`) trigger multi-gigabyte slot allocations; and full-document `json.decoder` DOM materialization spikes transient heap ~12x–18x (`~200–300 MiB` at `16 MiB`).
    *   *Mitigation:* Pre-scan UTF-8/UTF-16 input with `maxJsonDepth = 1024`, decode/encode `TripleTerm`s iteratively up to `maxTripleTermDepth = 256`, share a zero-allocation sentinel row for empty `{}` bindings while capping total allocated slots via `maxSelectCells = 2097152`, clear `bindingsJson[i] = null` progressively during row conversion, and allow callers in memory-constrained isolates to lower `maxResponseBytes` / `maxSelectCells` until `0.3.0+` row streaming lands.
*   **Browser Connection-Pool Exhaustion on Pre-Header / Mid-Stream Hangs vs. Keep-Alive Teardown on Updates:**
    *   *Risk:* Plain `http.Request` cannot abort pre-header `window.fetch` or `HttpClientRequest` hangs (exhausting Chrome's 6 connections/origin), while immediately cancelling short (`<= 4 KiB`) `200 OK` update bodies tears down `dart:io` keep-alive sockets.
    *   *Mitigation:* Construct requests with `http.AbortableRequest` under a unified deadline timer spanning `send()`, `200 OK` body reads, `4 KiB` update drains, and `1 KiB` error excerpts (`SparqlTimeoutException`), and drain up to `4 KiB` on `2XX` update responses before cancelling.
*   **SPARQL 1.1 Pre-Lexer Injection and Accidental Blank-Node Wildcards in `encodeSparqlTerm`:**
    *   *Risk:* Using `\u0022`/`\u005C` in string literals allows SPARQL 1.1 pre-lexer string breakout; interpolating `BlankNode`s turns terms into existential variables in `WHERE` or syntax errors in `VALUES`/`DELETE`.
    *   *Mitigation:* Reject `!term.isGround` in `O(1)` with `ArgumentError`, and reuse `package:rdf_dart`'s `writeNTriplesString` (`ECHAR`-strict for `\b`, `\t`, `\n`, `\f`, `\r`, `"`, `\`).
*   **Credential & Query-String PII Leakage and False Authority Over-Redaction:**
    *   *Risk:* Retaining `userInfo` in `endpointBaseIri` leaks credentials into `CONSTRUCT` graph terms; retaining `?query=` or `?apikey=` in `redactedTarget`, `SparqlStatusException.location`, or `ClientException` messages leaks secrets into logs; and un-delimited `//` / `%2F%2F` authority scans over-redact adjacent tokens.
    *   *Mitigation:* Strip `userInfo`, `query`, and `fragment` from `endpointBaseIri`; strip `query` and `fragment` from `redactedTarget`, `location`, and `SparqlTransportException` messages; and harden literal `//` whitespace and `%2F%2F` percent-encoded delimiter termination in `package:rdf_dart`.
*   **Retention of Graph Parsers in `SELECT`-Only Web Bundles:**
    *   *Risk:* Defaulting `graphCodecs` to `RdfGraphMediaCodec.defaultCodecs` without allowing an empty list forces `SELECT`-only web apps to bundle `TurtleDecoder` and `NTriplesDecoder`.
    *   *Mitigation:* Allow `graphCodecs: const []` on `SparqlQueryHttpClient` (failing fast with `StateError` on `construct()`/`describe()`) and verify symbol exclusion in [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) via `dart compile js -O1`.

## Alternatives Considered

### Alternative A: Building a Pure-Dart SPARQL 1.2 Lexer or Query-Builder DSL Before the HTTP Client

*   **Pros:** Enables client-side syntax checking, query-form inference (`SELECT` vs. `ASK` vs. `CONSTRUCT`) prior to HTTP dispatch, and AST-based `?var` parameter substitution.
*   **Cons:** Safe `?var` substitution requires scope-aware analysis across ~150 SPARQL 1.2 grammar productions (handling `SELECT ?var`, `GROUP BY ?var`, `BIND`, and shadowed subqueries); a standalone lexer cannot execute any official W3C `PositiveSyntaxTest` or `NegativeSyntaxTest` suite on its own; and both remote HTTP servers and future Rust Oxigraph (`spargebra`) FFI bindings already parse SPARQL queries natively.
*   **Reason for Rejection:** Ground-term `encodeSparqlTerm(RdfTerm)` plus separate typed (`select`/`ask`/`construct`/`describe`) and generic (`query`) executor methods deliver injection-safe interpolation and immediate HTTP interoperability without duplicating a ~150-rule parser.

### Alternative B: Single Combined `SparqlHttpClient` With a Nullable `updateEndpoint`

*   **Pros:** Exposes one HTTP client class when a triple store accepts both queries and updates at the same URL.
*   **Cons:** Public read-only endpoints (such as Wikidata) have no update endpoint, while servers such as Oxigraph (`/query` vs. `/update`) and Apache Jena Fuseki (`/ds/query` vs. `/ds/update`) split read and write URLs and authentication policies. Putting `update()` on a read-only client turns write-safety into a runtime null check instead of a compile-time interface boundary.
*   **Reason for Rejection:** Separate `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` classes preserve compile-time read/write separation and still share a single `http.Client` connection pool via `closeInnerClient: false`.

### Alternative C: Exposing Only Generic `query()` or Only Typed `select()` / `ask()` / `construct()` / `describe()`

*   **Pros:** A single `query()` method minimizes the interface surface; typed-only methods eliminate the `SparqlQueryResult` sealed union.
*   **Cons:** Exposing only `query()` forces boilerplate `switch` unwrapping at every call site and prevents narrowing outbound HTTP `Accept` headers per query form; exposing only typed methods blocks interactive CLI consoles, notebooks, and test runners that submit arbitrary user-authored SPARQL strings without a local parser.
*   **Reason for Rejection:** Providing both typed methods and generic `query()` with form-specific `Accept` paths in `SparqlQueryHttpClient` supports both usage patterns without a parser.

### Alternative D: Shipping a Pluggable `SparqlResultMediaCodec` Seam in `0.2.0` (`N = 1`)

*   **Pros:** Mirrors `RdfGraphMediaCodec` and anticipates future TSV or XML result codecs.
*   **Cons:** `0.2.0` implements only `application/sparql-results+json` (`N = 1`) in an unpublished pre-`1.0` workspace. Future TSV (`text/tab-separated-values`) codecs represent `SELECT` only (not `ASK` booleans) and target row-by-row `Stream<SparqlSolution>` streaming rather than buffered whole-document decoding.
*   **Reason for Rejection:** Wiring `SparqlJsonResultsCodec` directly avoids locking in an inverted buffered plugin abstraction before TSV and row streaming are designed in `0.3.0+`.

### Alternative E: Switching `SparqlQueryHttpClient.auto` From `GET` to Direct `POST` (`application/sparql-query`)

*   **Pros:** Avoids `%XX` form-encoding overhead on long query strings.
*   **Cons:** `Content-Type: application/sparql-query` is not a Fetch CORS-safelisted content type, so every oversized cross-origin query in `dart2js`/`dart2wasm` browser apps triggers an extra CORS `OPTIONS` preflight round-trip; moreover, direct `POST` leaves `default-graph-uri` and `named-graph-uri` in the URL query string, which still triggers `414 URI Too Long` when passing many graph IRIs.
*   **Reason for Rejection:** Switching `auto` from `GET` to URL-encoded `POST` (`application/x-www-form-urlencoded`) at `2,048` URL bytes avoids browser CORS preflights and moves both query text and dataset IRIs into the request body, while `SparqlQueryTransportMode.postDirect` remains explicitly selectable for non-browser workloads.

### Alternative F: Unifying `SparqlQueryDataset` and `SparqlUpdateDataset` Into a Single `SparqlDataset`

*   **Pros:** Removes one small immutable value class from `lib/sparql.dart`.
*   **Cons:** Under W3C SPARQL 1.2 Protocol §2.3.3, `using-graph-uri` / `using-named-graph-uri` trigger a mandatory `4XX` error if the update text contains `USING`, `USING NAMED`, or `WITH`, and scope *only* `WHERE` pattern matching—having zero effect on `INSERT DATA`, `DELETE DATA`, `CLEAR`, or `LOAD`. Naming the update field `defaultGraphIris` misleads callers into believing `INSERT DATA` targets that graph, causing silent writes to the store's unnamed default graph.
*   **Reason for Rejection:** Distinct `SparqlQueryDataset` (`defaultGraphIris`, `namedGraphIris`) and `SparqlUpdateDataset` (`usingGraphIris`, `usingNamedGraphIris`) classes encode the W3C protocol semantics directly in the type system.

### Alternative G: Delegating `encodeSparqlTerm` to `RdfTerm.toString()` or Allowing `BlankNode`

*   **Pros:** Reuses `RdfTerm.toString()` with minimal code and permits passing any `RdfTerm` without checking `isGround`.
*   **Cons:** `BlankNode.toString()` is documented as a non-semantic debug representation rather than a wire serializer ([blank_node.dart](../../packages/rdf_dart/lib/src/model/blank_node.dart#L15-L42)) and emits `_:b<id>`, which acts as an existential wildcard in `WHERE` patterns and causes `400 Bad Request` in `VALUES` or `DELETE` templates.
*   **Reason for Rejection:** A dedicated iterative `encodeSparqlTerm(RdfTerm)` that rejects `!term.isGround` in `O(1)` and reuses `package:rdf_dart`'s `ECHAR`-safe `writeNTriplesString` decouples query interpolation from debug formatting and prevents both blank-node wildcards and `\uXXXX` pre-lexer injection.

### Alternative H: Sending `version=1.2` by Default or Adding Custom `onRequestComplete` Telemetry Hooks

*   **Pros:** Signals SPARQL 1.2 capability automatically on every request and provides built-in timing callbacks without wrapping `http.Client`.
*   **Cons:** W3C SPARQL 1.2 Protocol §2.1 recommends (`SHOULD`) that servers reject unrecognized `version` parameters with `4XX` and discourages sending `version` when SPARQL 1.2 features are unused, risking interoperability failures against SPARQL 1.1 endpoints (Fuseki, Blazegraph, Wikidata) if sent by default. Custom telemetry callbacks duplicate standard `http.Client` middleware wrapping and add lifecycle/error-reentrancy surface.
*   **Reason for Rejection:** Keep `version` opt-in (`null` by default), and provide composable `http.Client` injection alongside `requestTimeout` / per-call `timeout`, per-call `headers`, and structured fields on `SparqlProtocolException`.

## Non-Functional Requirements

*   **Security, Resource Quotas, and Diagnostic Privacy:**
    *   *Pre-Parse Depth & Slot Bounds:* `SparqlJsonResultsCodec` enforces `maxJsonDepth` (default `1024`, validated `> 0`) via a single-pass quote-aware byte/code-unit scanner before invoking `dart:convert` `json.decoder`, enforces `maxTripleTermDepth` (default `256`, validated `> 0`) iteratively on both decode and encode, and enforces `maxSelectCells` (default `2097152`, validated `> 0`) with a shared zero-allocation empty-row sentinel.
    *   *Byte Quotas & Abortable Cancellation:* `SparqlQueryHttpClient` enforces `maxResponseBytes` (`16 MiB` default, validated `> 0`) via `Content-Length` fast-fail and `ByteBudgetTransformer`, cancelling `response.stream` immediately on overflow (`SparqlQuotaException`). `requestTimeout` and per-call `timeout` trigger `http.AbortableRequest` and cancel active `StreamSubscription`s across `send()`, `200 OK` body reads, `4 KiB` update drains, and `1 KiB` error excerpts (`SparqlTimeoutException`) to prevent browser 6-connection-per-origin pool exhaustion.
    *   *Redirect Safety & Header Hygiene:* All `GET` and `POST` requests set `followRedirects = false` (throwing `SparqlStatusException` with query-stripped `location` on `IOClient`/custom clients, or `SparqlTransportException` on `BrowserClient`). Outbound header names and values are validated against RFC 9110 `tchar` and field-content byte rules (`ArgumentError.value`), with protocol-owned `Accept` and `Content-Type` enforced over caller headers.
    *   *Credential & Query-String Redaction:* `endpointBaseIri` strips `userInfo`, `query`, and `fragment`; `SparqlProtocolException.redactedTarget`, `SparqlStatusException.location`, and `SparqlTransportException.causeMessage` strip query and fragment components; `formatDiagnosticExcerpt` caps excerpts (`120` or `512` UTF-16 code units) and escapes controls/`Bidi_Control` characters; and [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) terminates literal `//` scans at ASCII whitespace and `%2F%2F` scans at percent-encoded whitespace/SPARQL delimiters.
*   **Performance, Memory Footprint, and Connection Reuse:**
    *   `SparqlSelectResults` shares one `Map<String, int>` column index across all rows while each `SparqlSolution` stores a flat `List<RdfTerm?>` (and clears `bindingsJson[i] = null` progressively during decode), cutting retained row-wrapper memory ~4x–6x over per-row `LinkedHashMap` + `UnmodifiableMapView` allocations.
    *   `SparqlJsonResultsCodec.decodeUtf8` feeds `Uint8List` directly through `utf8.decoder.fuse(json.decoder)` after the depth pre-scan, avoiding a contiguous `16–32 MiB` intermediate `String`.
    *   `SparqlUpdateHttpClient` drains up to `4 KiB` on `2XX` responses so short confirmation bodies preserve `dart:io` HTTP keep-alive sockets.
*   **Cross-Runtime Determinism and Web Bundle Retention:**
    *   All unit, adversarial, protocol wire/fault, and offline-generated W3C `.srj` (`55` fixtures) tests execute without OS sockets across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   `dart compile js -O1` verification enforces: (1) `lib/sparql.dart` and `lib/results_json.dart` retain zero HTTP client/transport or `TurtleDecoder`/`NTriplesDecoder` symbols; (2) `SparqlQueryHttpClient` with `graphCodecs: const []` eliminates `TurtleDecoder` and `NTriplesDecoder`; and (3) `SparqlUpdateHttpClient`-only entry points exclude `SparqlJsonResultsDecoder` and graph decoders.

## Additional Resources

*   *(Note: `./specs/` holds untracked local specification and test-suite copies excluded by [.gitignore](../../.gitignore); use the upstream W3C / GitHub links below on clean checkouts.)*
*   W3C SPARQL 1.2 Protocol: [online draft](https://www.w3.org/TR/sparql12-protocol/) | [local HTML copy](../../specs/SPARQL%201.2%20Protocol.html)
*   W3C SPARQL 1.2 Query Results JSON Format: [online draft](https://www.w3.org/TR/sparql12-results-json/) | [local HTML copy](../../specs/SPARQL%201.2%20Query%20Results%20JSON%20Format.html)
*   W3C SPARQL 1.2 Query Results CSV and TSV Formats (non-goal rationale reference): [online draft](https://www.w3.org/TR/sparql12-results-csv-tsv/) | [local HTML copy](../../specs/SPARQL%201.2%20Query%20Results%20CSV%20and%20TSV%20Formats.html)
*   W3C Conformance Test Suites: [upstream repository](https://github.com/w3c/rdf-tests/tree/main/sparql) | [sparql11/json-res](../../specs/rdf-tests-main/sparql/sparql11/json-res/manifest.ttl) | [sparql11/aggregates](../../specs/rdf-tests-main/sparql/sparql11/aggregates/manifest.ttl) | [sparql12](../../specs/rdf-tests-main/sparql/sparql12/manifest.ttl) | [sparql11/protocol](../../specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl)
*   IETF RFCs: [RFC 6901 (JSON Pointer)](https://www.rfc-editor.org/info/rfc6901/), [RFC 3986 (URIs)](https://www.rfc-editor.org/info/rfc3986/), [RFC 3987 (IRIs)](https://www.rfc-editor.org/info/rfc3987/), [RFC 9110 (HTTP Semantics)](https://httpwg.org/specs/rfc9110.html)
*   Workspace design documents: [sparql_gsp.md](./sparql_gsp.md), [rdf_dart.md](./rdf_dart.md), [iri.md](./iri.md)

## Future Improvements

*   **Streaming Row API (`Stream<SparqlSolution>`) & W3C TSV Codec (`0.5.0+`):** Introduce an incremental streaming query API alongside a `text/tab-separated-values` cell lexer and a multi-codec result negotiation seam once `N >= 2` result formats exist.
*   **Local Embedded Query & Update Engine (`OxigraphStore`):** Implement `GraphStore`, `SparqlQueryExecutor`, and `SparqlUpdateExecutor` over an FFI-backed Rust Oxigraph store so callers can switch between remote HTTP and in-process storage with zero contract changes *(delivered for `SparqlQueryExecutor` and `SparqlUpdateExecutor` in `package:oxigraph` `0.2.0` per [sparql_protocol_server.md](./sparql_protocol_server.md), with `GraphStore` `0.4.0` frozen in [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md) and `OxigraphStore implements GraphStore`, persistent RocksDB storage, and native RDF 1.2 `load*` / `bulkLoad*` / `dump*` I/O delivered in `package:oxigraph` `0.3.0` per [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md))*.
*   **Server-Side `SparqlHttpHandler` & W3C `mf:ProtocolTest` Suite:** Expose a framework-neutral HTTP handler for `/query` and `/update` endpoints backed by `SparqlQueryExecutor` and `SparqlUpdateExecutor`—paired with offline codegen over the `34` server `mf:ProtocolTest` cases in [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl)—once an in-process or FFI SPARQL evaluator is available in the workspace *(delivered in [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) `0.3.0` and [w3c_sparql_protocol_test.dart](../../packages/oxigraph/test/w3c_sparql_protocol_test.dart) per [sparql_protocol_server.md](./sparql_protocol_server.md))*.
*   **W3C SPARQL Query Results XML Codec (`.srx`):** Add `application/sparql-results+xml` support if downstream enterprise triple-store integrations require XML-only fallback.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is partitioned into **4 incremental phases** across **37 target files** (`18` created manually, `1` generated, and `18` modified/renamed), leaving affected packages compiling and passing `dart analyze --fatal-infos`, `dart doc`, and `dart test` at each phase checkpoint. Workspace [analysis_options.yaml](../../analysis_options.yaml) enforces `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true`, `implementation_imports: error`, `annotate_overrides`, `prefer_final_locals: true`, and `public_member_api_docs: true` (requiring `///` dartdoc comments on all non-private declarations, including under `lib/src/`).

### Phase 1: `package:rdf_dart` Delimiter/Export Updates & Transport-Free Contracts (`packages/sparql/lib/sparql.dart`)

#### 1. [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) (`packages/rdf_dart/lib/src/diagnostics.dart`, Modify)

*   **Type / Scope:** `package:rdf_dart` internal diagnostic sanitizer.
*   **Rationale:** Prevents false `***` authority over-redaction across ASCII whitespace in plain-text error messages and across percent-encoded whitespace or SPARQL delimiters in URL-encoded excerpts.
*   **Proposed Changes:**
    *   In `_findCandidateUserInfoSpans` (`L251–L258`), extend the literal `//` authority scan termination condition to break on any ASCII control or space (`c <= 0x20`, covering `' '` `0x20` and `'\t'` `0x09` in addition to `\n`/`\r`).
    *   In `_findCandidateUserInfoSpans` (`L283–L320`), extend the `%2F%2F` authority scan termination condition to break on literal `+` (`0x2B`) and case-insensitive percent-encoded `%09` (`\t`), `%0A` (`\n`), `%0D` (`\r`), `%20` (space), `%22` (`"`), `%27` (`'`), `%3C` (`<`), and `%3E` (`>`) alongside existing `%2F`/`%3F`/`%23`.

#### 2. [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) (`packages/rdf_dart/lib/rdf_dart.dart`, Modify)

*   **Type / Scope:** `package:rdf_dart` public barrel.
*   **Rationale:** Exposes existing allocation-free surrogate checking and `ECHAR`+`UCHAR` string escaping to `packages/sparql` without violating `implementation_imports: error` or duplicating Unicode tables.
*   **Proposed Changes:** Expand `export 'src/diagnostics.dart'` (`L18`) to `show findUnpairedSurrogateOffset, formatDiagnosticExcerpt, writeNTriplesString;`.

#### 3. [diagnostics_test.dart](../../packages/rdf_dart/test/diagnostics_test.dart) (`packages/rdf_dart/test/diagnostics_test.dart`, Modify)

*   **Type / Scope:** `package:rdf_dart` unit tests.
*   **Rationale:** Verifies literal `//` whitespace termination, `%2F%2F` SPARQL delimiter termination, and newly exported `rdf_dart.dart` helpers without regressing credential redaction.
*   **Proposed Changes:**
    *   Add assertions that `'Failed to contact http://other.example for alice@example.org'` does not redact across spaces, and that `%2F%2Fexample.org%2Fid%3E%20%22alice%40example.org%22`, `+`, `%09`, `%0A`, `%0D`, `%27`, and `%3C` terminate `%2F%2F` authority scans while `%2F%2Fuser%3Apass%40example.org%2Fsparql` still masks to `%2F%2F***%40example.org%2Fsparql`.
    *   Verify `findUnpairedSurrogateOffset` and `writeNTriplesString` imported via `package:rdf_dart/rdf_dart.dart`.

#### 4. [sparql_exception.dart](../../packages/sparql/lib/src/protocol/sparql_exception.dart) (`packages/sparql/lib/src/protocol/sparql_exception.dart`, Create)

*   **Type / Scope:** Shared exception interface and sealed SPARQL Protocol exception hierarchy.
*   **Rationale:** Enables unified `on SparqlException` error handling across GSP and SPARQL Protocol while preserving per-protocol exhaustive `switch` checks and credential-redacted, query-stripped diagnostics.
*   **Proposed Changes:**
    *   Define `abstract interface class SparqlException implements Exception` with `String get redactedTarget;` and `String get message;` (writing `` `GraphStoreException` `` in backticks inside `sparql_exception.dart` doc comments so `unresolved-doc-reference` does not require importing `gsp_exception.dart`).
    *   Define `sealed class SparqlProtocolException implements SparqlException` with `@override final String redactedTarget;`, `SparqlProtocolException._({required String target}) : redactedTarget = formatDiagnosticExcerpt(target, maxCodeUnits: 512);`, and `@override String toString() => '$runtimeType: $message';`.
    *   Define six `final` subtypes mirroring [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart) (`formatDiagnosticExcerpt` uses default `maxCodeUnits: 120` unless `maxCodeUnits: 512` is passed):
        *   `SparqlStatusException({required int statusCode, required String method, required super.target, String responseBody = '', String? location, String? retryAfter})` (`location` sanitized with `maxCodeUnits: 512`, `responseExcerpt` and `retryAfter` with default `120`; `message` formats `'HTTP $statusCode for $method $redactedTarget'` appending ` (Location: $location)`, ` (Retry-After: $retryAfter)`, and `: "$responseExcerpt"` when present, ending with `.` when `responseExcerpt` is empty).
        *   `SparqlFormatException({required String method, required super.target, required String cause, String responseBody = ''})` (`causeMessage` and `responseExcerpt` sanitized; `message` formats `'Invalid SPARQL response for $method $redactedTarget: $causeMessage'` appending `' ("$responseExcerpt")'` when `responseExcerpt.isNotEmpty`).
        *   `SparqlUnexpectedResultException({required String method, required String expectedForm, required String actualKind, required super.target, required String cause})` (`causeMessage` sanitized; `message` formats `'Unexpected SPARQL result ($actualKind) when expecting $expectedForm for $method $redactedTarget: $causeMessage'`).
        *   `SparqlQuotaException({required String limitName, required int maxAllowed, required int observed, required super.target})` (`message`: `'Quota $limitName ($maxAllowed) exceeded (observed: $observed) for $redactedTarget.'`).
        *   `SparqlTimeoutException({required String method, required Duration timeout, required super.target, required String cause})` (`causeMessage` with `maxCodeUnits: 512`; `message`: `'SPARQL request timed out after ${timeout.inMilliseconds}ms for $method $redactedTarget: $causeMessage'`).
        *   `SparqlTransportException({required String method, required super.target, required String cause})` (`causeMessage` with `maxCodeUnits: 512`; `message`: `'Transport failure for $method $redactedTarget: $causeMessage'`).

#### 5. [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart) (`packages/sparql/lib/src/gsp/gsp_exception.dart`, Modify)

*   **Type / Scope:** Existing GSP sealed exception hierarchy.
*   **Rationale:** Unifies GSP and SPARQL Protocol exception catching without breaking `0.1.0` GSP callers or `annotate_overrides`.
*   **Proposed Changes:** Import `../protocol/sparql_exception.dart`, change `sealed class GraphStoreException implements Exception` (`L8`) to `sealed class GraphStoreException implements SparqlException`, and add `@override` annotations to `final String redactedTarget;` (`L11–L12`) and `String get message;` (`L18–L19`).

#### 6. [sparql_dataset.dart](../../packages/sparql/lib/src/protocol/sparql_dataset.dart) (`packages/sparql/lib/src/protocol/sparql_dataset.dart`, Create)

*   **Type / Scope:** Immutable protocol dataset descriptors.
*   **Rationale:** Separates Query `default-graph-uri`/`named-graph-uri` semantics (`§2.2.4`) from Update `WHERE`-only `using-graph-uri`/`using-named-graph-uri` semantics (`§2.3.3`) at compile time.
*   **Proposed Changes:**
    *   Define `final class SparqlQueryDataset({Iterable<Iri> defaultGraphIris = const <Iri>[], Iterable<Iri> namedGraphIris = const <Iri>[]})` storing `List<Iri>.unmodifiable` copies, `bool get isEmpty`, `bool get isNotEmpty`, ordered element-wise `operator ==`, and `Object.hash(Object.hashAll(defaultGraphIris), Object.hashAll(namedGraphIris))`.
    *   Define `final class SparqlUpdateDataset({Iterable<Iri> usingGraphIris = const <Iri>[], Iterable<Iri> usingNamedGraphIris = const <Iri>[]})` with matching unmodifiable lists, `isEmpty`/`isNotEmpty`, and ordered value `==`/`hashCode`, documenting `§2.3.3` `WHERE`-only scoping and `4XX` rejection when combined with inline `USING`, `USING NAMED`, or `WITH`.
    *   Accept any schemed `Iri` (including `#fragment`s).

#### 7. [sparql_result.dart](../../packages/sparql/lib/src/protocol/sparql_result.dart) (`packages/sparql/lib/src/protocol/sparql_result.dart`, Create)

*   **Type / Scope:** SPARQL 1.2 result model hierarchy and slot-indexed `SparqlSolution`.
*   **Rationale:** Cuts per-row `LinkedHashMap` wrapper allocations on `SELECT` tables, types `.srj` strictly over `SparqlResultsDocument`, and catches leading `?`/`$` variable-name mistakes immediately.
*   **Proposed Changes:**
    *   Define `sealed class SparqlQueryResult`, `sealed class SparqlResultsDocument extends SparqlQueryResult` (validating surrogate-free `links` wrapped in `List<String>.unmodifiable` and surrogate-free `String? version` via `ArgumentError.value`), `final class SparqlSelectResults extends SparqlResultsDocument` (`variables`, `bindings`, `isEmpty`, `isNotEmpty`, `length`, plus ordered element-wise `operator ==` and `hashCode` over `variables`, `bindings`, `links`, and `version`), `final class SparqlAskResult extends SparqlResultsDocument` (`value`, plus value `operator ==` and `hashCode` over `value`, `links`, and `version`), and `final class SparqlGraphResult extends SparqlQueryResult` (`SparqlGraphResult(Graph graph) : graph = graph.asUnmodifiable(), super._()`).
    *   Implement `factory SparqlSelectResults({required Iterable<String> variables, Iterable<Map<String, RdfTerm>> bindings = const <Map<String, RdfTerm>>[], Iterable<String> links = const <String>[], String? version})`: allow `0` projected variables (`[]`) while requiring each variable-name string to be non-empty (`v.isNotEmpty`), unique, sigil-free (`'?'`/`'$'`), and surrogate-free (`ArgumentError.value`); build one shared `Map<String, int>` column-to-slot index; and pack each row into `SparqlSolution` (reusing a shared empty `const <RdfTerm?>[]` sentinel when bound count is `0` and rejecting undeclared or invalid keys with `ArgumentError.value`).
    *   Define `final class SparqlSolution extends UnmodifiableMapBase<String, RdfTerm>` with private `const SparqlSolution._(this._columnIndex, this._slots, this._boundCount)`:
        *   Implement `operator [](Object? key)` and `containsKey(Object? key)` returning `null`/`false` when `key is! String`, throwing `ArgumentError.value` when `key` starts with `'?'` (`0x3F`) or `'$'` (`0x24`), short-circuiting `if (_boundCount == 0) return null;` / `false`, and performing `O(1)` `_slots[slot]` lookup otherwise; add `bool isBound(String variable)` with the same sigil guard.
        *   Implement `keys` (yielding bound variable names in `variables` order), `int get length => _boundCount`, `operator ==(Object other)` checking `other is SparqlSolution` with identical `_boundCount` and bound `(variable, RdfTerm)` pairs via internal slot lookups (preserving `Object.==` symmetry and returning `false` on `row == {'?s': term}` without throwing), and order-independent `Object.hashAllUnordered` over bound `Object.hash(variable, term)` entries.
    *   Expose package-internal `SparqlSolution createSlotIndexedSolution(Map<String, int> columnIndex, List<RdfTerm?> slots, int boundCount)` and `SparqlSelectResults createSlotIndexedSelectResults({required List<String> variables, required List<SparqlSolution> bindings, List<String> links = const <String>[], String? version})` (excluded from all barrel `show` lists) for zero-copy `.srj` construction.

#### 8. [sparql_executor.dart](../../packages/sparql/lib/src/protocol/sparql_executor.dart) (`packages/sparql/lib/src/protocol/sparql_executor.dart`, Create)

*   **Type / Scope:** Transport-free query and update executor contracts.
*   **Rationale:** Decouples application code from HTTP clients and future in-process/FFI engines while maintaining `close()` lifecycle parity with `GraphStore`.
*   **Proposed Changes:**
    *   Define `abstract interface class SparqlQueryExecutor` (`select`, `ask`, `construct`, `describe`, `query`, `close`).
    *   Define `abstract interface class SparqlUpdateExecutor` (`update`, `close`).

#### 9. [sparql_term_encoder.dart](../../packages/sparql/lib/src/protocol/sparql_term_encoder.dart) (`packages/sparql/lib/src/protocol/sparql_term_encoder.dart`, Create)

*   **Type / Scope:** Ground-term SPARQL 1.1 & 1.2 term serializer.
*   **Rationale:** Prevents SPARQL 1.1 `\uXXXX` pre-lexer string-breakout injection and accidental `BlankNode` wildcard interpolation without coupling to debug-only `RdfTerm.toString()`.
*   **Proposed Changes:**
    *   Implement `String encodeSparqlTerm(RdfTerm term)` checking `if (!term.isGround)` in `O(1)` (`ArgumentError.value` on `BlankNode` or non-ground `TripleTerm`).
    *   Unwrap nested `TripleTerm.object` values without call-stack recursion or heap list allocation via a `while (current is TripleTerm)` loop with an `int depth = 0` counter (`<<( <s> <p> ` per level and `' )>>' * depth` suffix).
    *   Format `IriTerm` as `<${iri.value}>` (backed by `package:iri` validation) and `Literal` via `writeNTriplesString` (`package:rdf_dart`) followed by `@${lang.toLowerCase()}--${dir.value}` (`rdf:dirLangString`), `@${lang.toLowerCase()}` (`rdf:langString`), no suffix (`xsd:string`), or `^^<${datatype.value}>` (other datatypes).

#### 10. [sparql.dart](../../packages/sparql/lib/sparql.dart) (`packages/sparql/lib/sparql.dart`, Modify)

*   **Type / Scope:** Transport-free root contract barrel.
*   **Rationale:** Exposes all transport-free GSP and SPARQL Protocol contracts with zero HTTP or codec dependencies and deterministic `dart doc` canonicalization.
*   **Proposed Changes:** Add `import 'src/protocol/...';` statements (for `[Symbol]` doc-comment scope under `unresolved-doc-reference: error`), `{@canonicalFor <src_stem>.<Symbol>}` tags for all `sparql_dataset`, `sparql_exception`, `sparql_executor`, `sparql_result` (public types only), and `sparql_term_encoder` symbols, and explicit `export ... show ...` clauses (excluding `createSlotIndexed*` internal builders; keep downstream barrel filenames and types such as `` `results_json.dart` ``, `` `protocol_client.dart` ``, `` `SparqlJsonResultsCodec` ``, `` `SparqlQueryHttpClient` ``, and `` `SparqlUpdateHttpClient` `` in backticks).

#### 11. [gsp.dart](../../packages/sparql/lib/gsp.dart) (`packages/sparql/lib/gsp.dart`, Modify)

*   **Type / Scope:** GSP domain barrel.
*   **Rationale:** Prevents query/update/result symbols from leaking into GSP-only imports.
*   **Proposed Changes:** Replace `export 'sparql.dart';` with explicit `show` exports of `GraphStore`, `GraphWriteOutcome`, `GraphDeleteOutcome`, `GraphHeadInfo`, `GspGraphTarget`, `GspDefaultGraphTarget`, `GspNamedGraphTarget`, `SparqlException`, `GraphStoreException` subtypes, and `InMemoryGraphStore` (with matching `import 'src/...';` statements for doc-referenced symbols).

#### 12. [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart) (`packages/sparql/lib/gsp_client.dart`, Modify)

*   **Type / Scope:** GSP HTTP client barrel.
*   **Rationale:** Makes `SparqlException` available to callers importing only `gsp_client.dart` while retaining single-owner `{@canonicalFor rdf_graph_media_codec.RdfGraphMediaCodec}`.
*   **Proposed Changes:** Add `export 'src/protocol/sparql_exception.dart' show SparqlException;`.

#### 13. [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart) (`packages/sparql/lib/gsp_server.dart`, Modify)

*   **Type / Scope:** GSP HTTP server barrel.
*   **Rationale:** Makes `SparqlException` available to callers importing only `gsp_server.dart`.
*   **Proposed Changes:** Add `export 'src/protocol/sparql_exception.dart' show SparqlException;`.

#### 14. [sparql_contracts_and_escaping_test.dart](../../packages/sparql/test/sparql_contracts_and_escaping_test.dart) (`packages/sparql/test/sparql_contracts_and_escaping_test.dart`, Create)

*   **Type / Scope:** Phase 1 unit tests (cross-runtime VM/JS/Wasm).
*   **Rationale:** Verifies Phase 1 contracts, slot-indexed `SparqlSolution`, dataset semantics, `SparqlException` polymorphism, and `encodeSparqlTerm` security invariants before Phase 2 begins.
*   **Proposed Changes:** Test `SparqlSelectResults` (including `0`-variable `[]` projections) / `SparqlSolution` slot-indexed lookups, map pattern matching, unbound keys, shared empty-row handling, `?`/`$` and undeclared-key `ArgumentError`, symmetric `SparqlSolution`/`SparqlSelectResults`/`SparqlAskResult` `==` and `hashCode` (including `row == {'?s': term}` returning `false`), `SparqlQueryDataset`/`SparqlUpdateDataset` `#fragment` support and ordered equality, `on SparqlException` catching both `GraphStoreException` and `SparqlProtocolException`, and `encodeSparqlTerm` (`ECHAR` escaping, `Bidi_Control`, directional literals via `dir.value`, `xsd:string` omission, deep iterative `TripleTerm`s, and `!isGround` rejection).

**Phase 1 Checkpoint:** `(cd packages/rdf_dart && dart analyze --fatal-infos && dart test test/diagnostics_test.dart) && (cd packages/sparql && dart analyze --fatal-infos && dart doc && dart test)`.

--------------------------------------------------------------------------------

### Phase 2: W3C SPARQL 1.2 Query Results JSON Codec (`packages/sparql/lib/results_json.dart`)

#### 15. [sparql_json_results_codec.dart](../../packages/sparql/lib/src/results_json/sparql_json_results_codec.dart) (`packages/sparql/lib/src/results_json/sparql_json_results_codec.dart`, Create)

*   **Type / Scope:** W3C SPARQL 1.2 Query Results JSON (`application/sparql-results+json`) codec and pre-parse depth guard.
*   **Rationale:** Implements lossless, bounded `.srj` decoding and encoding for `SELECT` and `ASK` documents with RDF 1.2 `"triple"` and `"its:dir"` support and bounded container-depth, triple-depth, and cell-count guards.
*   **Proposed Changes:**
    *   Implement `const SparqlJsonResultsCodec sparqlJsonResults = SparqlJsonResultsCodec()`, `SparqlJsonResultsCodec` (`defaultMaxJsonDepth = 1024`, `defaultMaxTripleTermDepth = 256`, `defaultMaxSelectCells = 2097152`), `const SparqlJsonResultsDecoder({int maxJsonDepth = 1024, int maxTripleTermDepth = 256, int maxSelectCells = 2097152})`, and `const SparqlJsonResultsEncoder({int maxTripleTermDepth = 256})`, omitting `: assert(...)` initializers on `const` constructors so `_checkBounds()` throws `RangeError.value` deterministically under `dart test` at the entry of `decoder`, `encoder`, `decode`, `encode`, `decodeUtf8`, `convert`, and `convertUtf8`.
    *   Include private single-pass quote-aware `_scanJsonDepthUtf8(Uint8List, int)` and `_scanJsonDepthString(String, int)` helpers (`1`-based container depth at root `{`/`[`, clamping `if (depth > 0) depth--` on unmatched `}`/`]`, throwing `FormatException` when `depth > maxJsonDepth` prior to `const Utf8Decoder(allowMalformed: false).fuse(json.decoder)` / `json.decode`).
    *   Enforce `SRJ §2`–`§4` validation with RFC 6901 JSON Pointer paths (`~0`/`~1`) sanitized via `formatDiagnosticExcerpt`:
        *   Tolerate unknown vendor keys on root, `"head"`, and `"results"`; reject unpaired UTF-16 surrogates via `findUnpairedSurrogateOffset` across `head.vars`, `head.link`, `head.version`, and `bnode.value`.
        *   Require mutually exclusive `"boolean"` (`bool`, rejecting `"head"."vars"` at `/head/vars`) vs. `"results"` (`"head"."vars"` array of `0` or more unique non-empty strings without `'?'`/`'$'`, `"results"."bindings"` objects whose keys all appear in `"head"."vars"`).
        *   Charge `(bindingObj.isEmpty ? 1 : columnCount)` against `maxSelectCells` (`FormatException` on overflow), reuse a shared empty `SparqlSolution` for `{}` rows via `createSlotIndexedSelectResults`, clear `bindingsJson[i] = null` progressively, and share one document-scoped `Map<String, BlankNode>` (`BlankNode(value)`) across rows and nested `TripleTerm`s.
        *   Validate `"uri"` (`Iri.tryParse`, no extra keys), `"bnode"` (non-empty surrogate-free string -> `BlankNode(value)`, no extra keys), `"literal"` (4-case `"xml:lang"` / `"its:dir"` / `"datatype"` matrix, no extra keys), and iterative `"triple"` (`"value"` with strictly `"subject"`/`"predicate"`/`"object"`, `<= maxTripleTermDepth`, `subject is RdfSubject`, `predicate is IriTerm`).
    *   On encode, preserve unclaimed `BlankNode.debugLabel` strings satisfying `label != null && label.isNotEmpty && findUnpairedSurrogateOffset(label) < 0` per document with collision-free `b0..bN` fallback, omit `"link"` when empty and `"version"` when `null`, omit `"datatype"` on `xsd:string` and language-tagged literals, emit `"its:dir"` on directional literals, and serialize nested `TripleTerm`s iteratively up to `maxTripleTermDepth` (`FormatException` on overflow).

#### 16. [results_json.dart](../../packages/sparql/lib/results_json.dart) (`packages/sparql/lib/results_json.dart`, Create)

*   **Type / Scope:** Transport-free `.srj` codec public barrel.
*   **Rationale:** Allows applications to parse and serialize `.srj` documents without importing `package:http` or RDF graph codecs.
*   **Proposed Changes:** Export `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, `sparqlJsonResults` (with `import` + `{@canonicalFor ...}` tags strictly for those four `.srj` codec symbols), and re-export `SparqlResultsDocument`, `SparqlSelectResults`, `SparqlAskResult`, and `SparqlSolution`.

#### 17. [results_json_codec_test.dart](../../packages/sparql/test/results_json_codec_test.dart) (`packages/sparql/test/results_json_codec_test.dart`, Create)

*   **Type / Scope:** Phase 2 unit and adversarial tests (cross-runtime VM/JS/Wasm).
*   **Rationale:** Verifies `.srj` schema edge cases, RDF 1.2 terms, blank-node scoping, and depth/cell DoS defenses.
*   **Proposed Changes:** Test `SELECT`/`ASK` round-trips (including `0`-variable `"vars": []`), `decodeUtf8`, cross-row and nested `TripleTerm` `BlankNode` co-reference and `debugLabel` preservation, cross-document `BlankNode` isolation, `"its:dir"` valid/invalid/missing-`xml:lang` cases, `"datatype"` matrix conflicts, unknown root/`head`/`results` extension keys, rejected `"head"."vars"` on `ASK`, rejected `?`/`$`/empty/undeclared variable keys, unpaired `\uD800` surrogate rejection, `maxJsonDepth` overflow (`1,025` nested containers) and unmatched leading `]` clamping, `maxTripleTermDepth` overflow (`257` nested triples on both decode and encode), `maxSelectCells` wide-sparse `{}` overflow, `RangeError` on `<= 0` bounds, and RFC 6901 JSON Pointer formatting (`~0`/`~1` and `Bidi_Control` redaction).

**Phase 2 Checkpoint:** `(cd packages/sparql && dart analyze --fatal-infos && dart doc && dart test)`.

--------------------------------------------------------------------------------

### Phase 3: Shared HTTP/Media Utilities & W3C SPARQL 1.2 Protocol HTTP Clients (`packages/sparql/lib/protocol_client.dart`)

#### 18. [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) (`packages/sparql/lib/src/http/http_transport_utils.dart`, Create)

*   **Type / Scope:** Shared internal HTTP endpoint validation, header validation, `AbortableRequest` deadline execution, bounded stream reading, and URI scrubbing helpers.
*   **Rationale:** Consolidates endpoint IRI validation, active pre-header/mid-stream timeout cancellation, bounded byte/drain/excerpt reading, and credential/query redaction across `packages/sparql`.
*   **Proposed Changes:**
    *   Implement `validateHttpEndpointBase(Iri iri, {required String argName, required bool allowQuery})` (`isAbsoluteIri`, `http`/`https` scheme, non-empty `host`, `containsDotSegment`, and `extractUriPathFromValidatedUri` `Iri.toUri()` path-fidelity check).
    *   Implement pre-`'?'`/`'#'` string-slicing helpers (never using `Uri.replace(query: '')` or `Uri.replace(query: null)`): `stripUriUserInfoQueryAndFragment(Iri)`, `formatRedactedEndpointTarget(Uri)`, `formatRedactedLocationHeader(String?)`, and `scrubTransportErrorMessage(Object)` (stripping `?query`/`#fragment` from embedded `http://`/`https://` URL tokens inside `error is http.ClientException ? error.message : error.toString()`, ignoring `ClientException.uri`).
    *   Implement `validateHttpHeaders(Map<String, String>, String)` and `mergeAndValidateHeaders(Map<String, String> defaults, Map<String, String>? perCall)` validating RFC 9110 `tchar` header names and field-content value bytes (`ArgumentError.value`) and merging case-insensitively.
    *   Implement `SparqlAbortableOperation` constructing `http.AbortableRequest(method, uri, abortTrigger: _abortCompleter.future)..followRedirects = false` with a single optional `Timer` spanning `send(client)` and `readStream(...)`: on expiry, set `_timedOut = true` *before* completing `_abortCompleter`, invoke `unawaited(_activeSubscription?.cancel().catchError((Object _) {}))`, and complete a raced timeout `Completer` with `SparqlTimeoutException` (attaching `sendFuture.then((r) { if (_timedOut) discardStream(r.stream); }, onError: (_) {})` and checking `if (_timedOut)` before mapping any `http.ClientException` / `http.RequestAbortedException` to `SparqlTransportException`).
    *   Implement `readBoundedStream(Stream<List<int>>, {required int maxBytes, required bool throwOnOverflow, ...})` delegating to `ByteBudgetTransformer` when `throwOnOverflow: true` (`maxResponseBytes`), and when `throwOnOverflow: false` performing direct `StreamSubscription` chunk-slicing (`chunk.sublist(0, remaining)` + immediate `unawaited(sub.cancel().catchError((Object _) {}))` once `builder.length >= maxBytes`, swallowing non-timeout mid-stream errors on `1,024`-byte error excerpts and best-effort `4,096`-byte update drains), plus `discardStream`.

#### 19. [gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart) (`packages/sparql/lib/src/gsp/gsp_iri_coding.dart`, Modify)

*   **Type / Scope:** Existing GSP endpoint IRI validator.
*   **Rationale:** Eliminates duplicate `http`/`https`, host, dot-segment, and `Iri.toUri()` path-drift checks between GSP and SPARQL Protocol.
*   **Proposed Changes:** Delegate `validateStoreIri` (`allowQuery: false`) and `containsDotSegment` to [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) while keeping `ValidatedStoreEndpoint` and all `0.1.0` GSP behavior unchanged.

#### 20. [gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart) (`packages/sparql/lib/src/gsp/client/gsp_http_client.dart`, Modify)

*   **Type / Scope:** Existing GSP HTTP client.
*   **Rationale:** Eliminates duplicate `_readBoundedErrorExcerpt` and `_discardStream` helpers in `GspHttpClient`.
*   **Proposed Changes:** Replace private `_readBoundedErrorExcerpt` body and `_discardStream` with `readBoundedStream(..., maxBytes: 1024, throwOnOverflow: false)` and `discardStream` from [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart), keeping all `0.1.0` GSP behavior and tests unchanged.

#### 21. [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) (`packages/sparql/lib/src/media/content_negotiation.dart`, Modify)

*   **Type / Scope:** Shared media-type and content-negotiation utilities.
*   **Rationale:** Prevents `text/plain` N-Triples false matching on `query()` and reuses RFC 9110 parameter/`charset`/`version=` validation for `.srj` responses.
*   **Proposed Changes:**
    *   Add `{bool allowAdditionalMimeTypes = true}` to `resolveInboundContentType` (`L249`, skipping `codec.additionalMimeTypes` when `false`).
    *   Define sealed `JsonContentTypeResolution` (`JsonContentTypeValid({RdfVersionProfile? version})` | `JsonContentTypeInvalid(String reason)` | `JsonContentTypeOtherMime(String mimeType)`) and `validateInboundJsonResultsContentType(String? headerValue)` reusing `_containsForbiddenHeaderChars`, `_splitOutsideQuotes`, `MediaType.parse`, duplicate-parameter detection, `charset` (`null` or `utf-8`), and optional `version=` syntax validation (`tryParseRdfVersionLabel`, without post-decode `.srj` row scanning) for `application/sparql-results+json` and `application/json`.

#### 22. [sparql_protocol_coding.dart](../../packages/sparql/lib/src/protocol/sparql_protocol_coding.dart) (`packages/sparql/lib/src/protocol/sparql_protocol_coding.dart`, Create)

*   **Type / Scope:** SPARQL 1.2 Protocol endpoint validation, RFC 3986 parameter encoding, and `Accept` header formatting.
*   **Rationale:** Preserves non-reserved endpoint query parameters, prevents reserved-key collisions and unpaired-surrogate corruption, computes exact `2,048`-byte `auto` URL thresholds, and formats form-specific `Accept` headers.
*   **Proposed Changes:**
    *   Define `ValidatedProtocolEndpoint` (`endpointIri`, `endpointUri`, `baseUriWithoutQuery`, `rawBaseQuery`, `baseQueryPairs`, `endpointBaseIri`, `redactedTarget`), `kReservedSparqlProtocolParams`, and `validateProtocolEndpointIri(Iri)` reusing `validateHttpEndpointBase(endpointIri, allowQuery: true)`: when `endpointIri.hasQuery`, split `endpointUri.query` on `'&'`, reject trailing empty `?`, empty `&` segments, or empty `=val` keys, percent-decode each key via `Uri.decodeComponent` (catching `FormatException`/`ArgumentError` as `ArgumentError.value`), and reject reserved keys (`query`, `update`, `version`, `default-graph-uri`, `named-graph-uri`, `using-graph-uri`, `using-named-graph-uri`).
    *   Implement `validateSparqlOperationText(String, String)` validating `findUnpairedSurrogateOffset(sparql) < 0` (`ArgumentError.value`) up front for all query and update strings.
    *   Define `EncodedProtocolRequest` (`method`, `uri`, `contentType`, `bodyBytes`), `encodeQueryProtocolRequest`, and `encodeUpdateProtocolRequest`: preserve `endpointUri.query` verbatim on the request URL across all transport modes (never re-encoding `%XX` or duplicating base parameters into `postUrlEncoded` bodies); encode protocol parameters via `Uri.encodeComponent` (`%20`) in deterministic order (`query`/`update`, `version`, `default-graph-uri`/`using-graph-uri`, `named-graph-uri`/`using-named-graph-uri`), using `defaultAutoMaxUrlBytes = 2048` (`candidateUri.toString().length <= 2048`, keeping `SparqlUpdateHttpClient.auto` on `postDirect` whenever `dataset == null || dataset.isEmpty`).
    *   Implement parameter-free `buildQueryAcceptHeader` (`application/sparql-results+json` on `select`/`ask`; `buildAcceptHeader(graphCodecs)` on `construct`/`describe`; combined `Accept` on `query`) and pure-string constant sets `kW3cRdfGraphMimeTypes = {'text/turtle', 'application/n-triples', 'application/rdf+xml', 'application/ld+json', 'application/n-quads', 'application/trig', 'text/n3'}` (excluding `'text/plain'`) and `kW3cSparqlResultsMimeTypes = {'application/sparql-results+json', 'application/sparql-results+xml', 'text/csv', 'text/tab-separated-values'}` (excluding `'application/json'`; unsupported `.srx`/CSV/TSV on `select`/`ask`/`query` throw `SparqlFormatException`).

#### 23. [sparql_query_http_client.dart](../../packages/sparql/lib/src/protocol/sparql_query_http_client.dart) (`packages/sparql/lib/src/protocol/sparql_query_http_client.dart`, Create)

*   **Type / Scope:** W3C SPARQL 1.2 Protocol query HTTP client.
*   **Rationale:** Executes `SELECT`, `ASK`, `CONSTRUCT`, `DESCRIBE`, and generic `query` over HTTP with two-stage `auto` (`GET -> URL-encoded POST`), uniform redirect blocking, abortable timeouts, and `graphCodecs: const []` web tree-shaking.
*   **Proposed Changes:**
    *   Define `enum SparqlQueryTransportMode { auto, get, postUrlEncoded, postDirect }` and `final class SparqlQueryHttpClient implements SparqlQueryExecutor` (`static const int defaultMaxResponseBytes = 16 * 1024 * 1024`) exposing final fields `endpointIri`, `transportMode`, `graphCodecs` (`List<RdfGraphMediaCodec>.unmodifiable`), `resultsCodec`, `version`, `maxResponseBytes`, `requestTimeout`, `defaultHeaders` (`UnmodifiableMapView`), and `closeInnerClient`.
    *   Accept `endpointIri`, optional `httpClient`, `bool? closeInnerClient` (defaulting to `httpClient == null`), `transportMode = auto`, `graphCodecs = RdfGraphMediaCodec.defaultCodecs` (permitting `const []`), `resultsCodec = sparqlJsonResults`, `version`, `maxResponseBytes = 16 MiB` (`RangeError.value` if `<= 0`), `requestTimeout` (`RangeError.value` if `<= Duration.zero`), and `defaultHeaders` (validated at construction).
    *   Implement `select`, `ask`, `construct`, `describe`, and `query` as non-`async` outer methods that synchronously validate `_checkOpen()` (`StateError`), `graphCodecs.isEmpty` (`StateError` on `construct`/`describe`), unpaired surrogates (`ArgumentError.value`), per-call `headers` (`ArgumentError.value`), and per-call `timeout` (`RangeError.value` when `<= Duration.zero`, resolving `timeout ?? requestTimeout`) before delegating to private `async` execution helpers, plus idempotent `close()`:
        *   Construct `http.AbortableRequest` with `followRedirects = false` on all `GET` and `POST` requests; apply protocol-owned `Accept` and `Content-Type` *after* merging caller headers and *before* assigning `request.bodyBytes = utf8.encode(body)`.
        *   Reject non-`200` (including `3XX` when status headers arrive) with `SparqlStatusException` (capturing query-stripped `location` on `3XX`, `retryAfter` on `429`/`503`, and `<= 1 KiB` `responseExcerpt`); map non-timeout `ClientException` (including `BrowserClient` Fetch redirect rejections) to `SparqlTransportException` with query-scrubbed `causeMessage`.
        *   On `200 OK` (case-insensitive `response.headers`, with `finally { if (!streamConsumed) discardStream(response.stream); }`), enforce `Content-Length <= maxResponseBytes` (`SparqlQuotaException`) and validate `Content-Type`: throw `SparqlUnexpectedResultException` on cross-family W3C media types (`kW3cRdfGraphMimeTypes` or configured `graphCodecs` on `select`/`ask` even when `graphCodecs.isEmpty`; `kW3cSparqlResultsMimeTypes` on `construct`/`describe`), pass `allowAdditionalMimeTypes: false` on `query()` and `true` on `construct()`/`describe()`, and throw `SparqlFormatException` (reading `<= 1 KiB` `responseExcerpt`) on malformed or unsupported headers.
        *   Decode `.srj` payloads via `resultsCodec.decodeUtf8` and RDF graphs via `codec.decodeInto` (`baseIri: endpointBaseIri` + pinned `version=` check), throwing `SparqlUnexpectedResultException` if `select()` receives `SparqlAskResult` or `ask()` receives `SparqlSelectResults`.

#### 24. [sparql_update_http_client.dart](../../packages/sparql/lib/src/protocol/sparql_update_http_client.dart) (`packages/sparql/lib/src/protocol/sparql_update_http_client.dart`, Create)

*   **Type / Scope:** W3C SPARQL 1.2 Protocol update HTTP client.
*   **Rationale:** Executes SPARQL 1.2 Update operations over HTTP with two-stage `auto` (`direct POST -> URL-encoded POST`), uniform redirect write-loss protection, abortable timeouts, and `4 KiB` keep-alive draining.
*   **Proposed Changes:**
    *   Define `enum SparqlUpdateTransportMode { auto, postDirect, postUrlEncoded }` and `final class SparqlUpdateHttpClient implements SparqlUpdateExecutor` exposing final fields `endpointIri`, `transportMode`, `version`, `requestTimeout`, `defaultHeaders`, and `closeInnerClient`.
    *   Accept `endpointIri`, optional `httpClient`, `bool? closeInnerClient` (`httpClient == null`), `transportMode = auto`, `version`, `requestTimeout` (`RangeError.value` if `<= Duration.zero`), and `defaultHeaders` (validated at construction).
    *   Implement `update(String update, {SparqlUpdateDataset? dataset, Map<String, String>? headers, Duration? timeout, SparqlUpdateTransportMode? transportMode})` as a non-`async` outer method synchronously validating `_checkOpen()`, surrogates, `headers`, and per-call `timeout` (`RangeError.value` if `<= Duration.zero`) before delegating to a private `async` helper, plus idempotent `close()`: construct `http.AbortableRequest` with `followRedirects = false`, set protocol-owned `Content-Type` *before* `request.bodyBytes`, treat `200..299` as success while best-effort draining up to `4,096` bytes within the active deadline (swallowing non-timeout mid-stream errors), and throw `SparqlStatusException` (with query-stripped `location` on `3XX`, `retryAfter` on `429`/`503`, and `<= 1 KiB` `responseExcerpt`) on non-`2XX`.

#### 25. [protocol_client.dart](../../packages/sparql/lib/protocol_client.dart) (`packages/sparql/lib/protocol_client.dart`, Create)

*   **Type / Scope:** SPARQL 1.2 Protocol HTTP client public barrel.
*   **Rationale:** Provides a single client import for HTTP query/update workflows without bundling GSP server handlers or `InMemoryDataset`.
*   **Proposed Changes:** Export `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `SparqlQueryTransportMode`, and `SparqlUpdateTransportMode` (with `import` + `{@canonicalFor ...}` tags strictly for those four symbols), and re-export `RdfGraphMediaCodec`, `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, `sparqlJsonResults`, and SPARQL query/update contracts, result models, datasets, `encodeSparqlTerm`, and `SparqlException` / `SparqlProtocolException` subtypes.

#### 26. [protocol_client_test.dart](../../packages/sparql/test/protocol_client_test.dart) (`packages/sparql/test/protocol_client_test.dart`, Create)

*   **Type / Scope:** Phase 3 unit and fault-injection tests over `MockClient.streaming` (cross-runtime VM/JS/Wasm).
*   **Rationale:** Verifies every SPARQL 1.2 Protocol wire binding, failure mode, abortable timeout, and redaction invariant without OS sockets.
*   **Proposed Changes:**
    *   *Endpoint & encoding:* base query-parameter URL-only preservation (including pre-encoded `%XX` and valueless flags), percent-decoded reserved-key / malformed-`%HH` / empty-`?` / empty-`&` rejection, unpaired UTF-16 surrogate rejection across all modes, `#fragment` dataset IRIs, `2,048`-byte `auto` transitions for query (`GET -> postUrlEncoded`) and update (`postDirect -> postUrlEncoded`, staying on `postDirect` when `dataset` is empty even on `> 2,048`-byte pre-signed URLs), `application/x-www-form-urlencoded` without `; charset=utf-8`, and opt-in `version` placement (`?version=`, form `version=`, `Content-Type` `; version=`).
    *   *Negotiation & result dispatch:* parameter-free per-form `Accept` narrowing, protocol-owned `Accept`/`Content-Type` winning over caller headers, `graphCodecs: const []` synchronous `StateError` on `construct`/`describe`, legacy `application/json`, `text/plain` accepted on `construct`/`describe` but rejected (`SparqlFormatException` + `responseExcerpt`) on `select`/`ask`/`query`, `SparqlUnexpectedResultException` on cross-family media types (including when `graphCodecs: const []`) and `SELECT`/`ASK` JSON mismatches, and `endpointBaseIri` stripping `userInfo` + `query` on `CONSTRUCT`.
    *   *Redirects, quotas, timeouts, & redaction:* uniform `followRedirects = false` across `GET` and `POST`, `301`/`302`/`303`/`307`/`308` `SparqlStatusException` with query-stripped `location` (plus `ClientException` -> `SparqlTransportException` simulation for `BrowserClient` redirects), `429`/`503` `Retry-After`, `maxResponseBytes` header/stream overflow (`SparqlQuotaException`), `http.AbortableRequest` pre-header hang abortion (asserting `(request as http.Abortable).abortTrigger` completed) + `RequestAbortedException` -> `SparqlTimeoutException` mapping + mid-stream/drain/excerpt timeout cancellation, `4 KiB` `2XX` update draining, RFC 9110 header validation, query-stripped `redactedTarget` and `SparqlTransportException` scrubbing, `closeInnerClient` ownership, and synchronous post-`close()` `StateError`.

**Phase 3 Checkpoint:** `(cd packages/sparql && dart analyze --fatal-infos && dart doc && dart test)`.

--------------------------------------------------------------------------------

### Phase 4: W3C `.srj` Codegen, `0.2.0` Release Metadata, Tree-Shaking, & Cross-Runtime Verification

#### 27. [generate_w3c_results_json_tests.dart](../../packages/sparql/tool/generate_w3c_results_json_tests.dart) (`packages/sparql/tool/generate_w3c_results_json_tests.dart`, Create)

*   **Type / Scope:** Offline deterministic W3C `.srj` test generator (`--check` supported, reusing [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart)).
*   **Rationale:** Compiles untracked `./specs/` W3C `.srj` fixtures into a hermetic `dart:io`-free test file executable on VM, Chrome JS, and Chrome Wasm.
*   **Proposed Changes:** Recursively discover all `.srj` files under `specs/rdf-tests-main/sparql/` sorted lexicographically by normalized POSIX relative path (asserting exact `count == 55` across `4` in `sparql11/json-res`, `2` in `sparql11/aggregates`, and `49` in `sparql12/`), and generate [w3c_results_json_test.dart](../../packages/sparql/test/w3c_results_json_test.dart) with `--check` drift verification (exiting `0` under `--check` when `specs/rdf-tests-main` is absent on a clean checkout).

#### 28. [w3c_results_json_test.dart](../../packages/sparql/test/w3c_results_json_test.dart) (`packages/sparql/test/w3c_results_json_test.dart`, Create / Generated)

*   **Type / Scope:** Generated W3C `.srj` conformance test suite (`55` fixtures, VM/JS/Wasm).
*   **Rationale:** Verifies `SparqlJsonResultsCodec` decode and encode->decode round-trip equivalence across all official W3C SPARQL 1.1 and 1.2 `.srj` fixtures.
*   **Proposed Changes:** Run `sparqlJsonResults.decodeUtf8` and `encode -> decode` round-trip verification on all `55` fixtures using a `SparqlResultsDocument` comparator (checking exact `value`, `links`, and `version` on `SparqlAskResult` documents, and exact `variables`, `links`, `version`, `bindings.length`, and row-ordered forward+inverse `Map<BlankNode, BlankNode>.identity()` bijection equivalence across rows and nested `TripleTerm`s on `SparqlSelectResults` documents), plus explicit `RdfTerm` and boolean `value` assertions on `jsonres01`–`04`, `langdir-literal`, `results-reifiedtriples-1`, and `results-tripleterms-1`.

#### 29. [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) (`packages/sparql/test/tree_shaking_smoke_test.dart`, Modify)

*   **Type / Scope:** VM `dart compile js -O1` dead-code elimination tests.
*   **Rationale:** Verifies web bundle isolation across all six barrels and `graphCodecs: const []` / update-only client configurations.
*   **Proposed Changes:**
    *   Update the existing `lib/sparql.dart` smoke test (`L44–L113`) to exercise `0.2.0` contracts/datasets/results/`encodeSparqlTerm` inside `if (args.contains('--run'))` while asserting exclusion of `ClientException`, `StreamedResponse`, `GspHttpClient`, `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `TurtleDecoder`, `NTriplesDecoder`, and `InMemoryDataset`.
    *   Add a `lib/results_json.dart` smoke test retaining `SparqlJsonResultsDecoder`/`SparqlJsonResultsEncoder` while excluding `ClientException`, `StreamedResponse`, `SparqlQueryHttpClient`, `TurtleDecoder`, and `NTriplesDecoder`.
    *   Add a `SparqlQueryHttpClient(graphCodecs: const [])` smoke test (invoking `select`/`ask` inside `if (args.contains('--run'))`) retaining `SparqlQueryHttpClient` and `SparqlJsonResultsDecoder` while excluding `TurtleDecoder`, `TurtleEncoder`, `NTriplesDecoder`, `NTriplesEncoder`, `GspHttpHandler`, and `InMemoryDataset`.
    *   Add a `SparqlUpdateHttpClient`-only smoke test (invoking `update` inside `if (args.contains('--run'))`) excluding `SparqlJsonResultsDecoder`, `TurtleDecoder`, `NTriplesDecoder`, `GspHttpHandler`, and `InMemoryDataset`.

#### 30. [.pubignore](../../packages/sparql/.pubignore) (`packages/sparql/.pubignore`, Modify)

*   **Type / Scope:** Package publication ignore rules.
*   **Rationale:** Keeps generated W3C test corpora out of published `pub.dev` tarballs.
*   **Proposed Changes:** Append `test/w3c_results_json_test.dart`.

#### 31. [pubspec.yaml](../../packages/sparql/pubspec.yaml) (`packages/sparql/pubspec.yaml`, Modify)

*   **Type / Scope:** Package manifest.
*   **Rationale:** Advances `package:sparql` to `0.2.0` and updates its pub description for the expanded protocol and `.srj` scope.
*   **Proposed Changes:** Bump `version: 0.2.0` and update `description` (`60..180` chars) to cover GSP, SPARQL 1.2 Protocol HTTP clients, and the Query Results JSON codec (zero new dependencies).

#### 32. [CHANGELOG.md](../../packages/sparql/CHANGELOG.md) (`packages/sparql/CHANGELOG.md`, Modify)

*   **Type / Scope:** Package changelog.
*   **Rationale:** Documents `0.2.0` additions and `lib/gsp.dart` export narrowing.
*   **Proposed Changes:** Prepend `## 0.2.0` entry covering `lib/sparql.dart` contracts/models/`encodeSparqlTerm`/`SparqlException`, `lib/results_json.dart`, `lib/protocol_client.dart`, `lib/gsp.dart` narrowing, and W3C `.srj` conformance tests.

#### 33. [README.md](../../packages/sparql/README.md) (`packages/sparql/README.md`, Modify)

*   **Type / Scope:** Package documentation.
*   **Rationale:** Documents all six entry-point barrels and provides runnable examples for query/update clients, `.srj` decoding, and `encodeSparqlTerm`.
*   **Proposed Changes:** Expand the barrel table to six barrels and add `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `encodeSparqlTerm`, and `sparqlJsonResults` usage snippets.

#### 34. [gsp_example.dart](../../packages/sparql/example/gsp_example.dart), [sparql_protocol_example.dart](../../packages/sparql/example/sparql_protocol_example.dart), & [wikidata_live_example.dart](../../packages/sparql/example/wikidata_live_example.dart) (`packages/sparql/example/`, Rename + Create)

*   **Type / Scope:** Package example programs.
*   **Rationale:** Keeps `0.1.0` GSP, offline `0.2.0` SPARQL Protocol + `.srj`, and live public-endpoint queries focused in dedicated, independently runnable `dart analyze`-checked programs rather than mixing them into a single file.
*   **Proposed Changes:** Rename `example/main.dart` to `example/gsp_example.dart`, add `example/sparql_protocol_example.dart` over an in-memory mock transport, and add `example/wikidata_live_example.dart` querying the public Wikidata Query Service (`https://query.wikidata.org/sparql`) with `graphCodecs: const []` and a polite `User-Agent` header.

#### 35. [README.md](../../README.md) (`README.md`, Modify)

*   **Type / Scope:** Workspace root documentation.
*   **Rationale:** Keeps the workspace package overview and design-document index synchronized with `0.2.0`.
*   **Proposed Changes:** Update the `package:sparql` description row and list `docs/designs/sparql_protocol.md` under `## Design Documents`.

**Phase 4 Checkpoint:** Execute full `### Verification Plan` below across the workspace.

--------------------------------------------------------------------------------

### Verification Plan

*   **Static Analysis & Formatting:**
    ```sh
    dart analyze --fatal-infos
    dart format --output=none --set-exit-if-changed .
    ```
*   **Documentation Build (`packages/sparql`):**
    ```sh
    (cd packages/sparql && dart doc)
    ```
*   **W3C Generator Freshness Check (`packages/sparql` — [generate_w3c_gsp_tests.dart](../../packages/sparql/tool/generate_w3c_gsp_tests.dart) & [generate_w3c_results_json_tests.dart](../../packages/sparql/tool/generate_w3c_results_json_tests.dart)):**
    ```sh
    (cd packages/sparql && dart run tool/generate_w3c_gsp_tests.dart --check && dart run tool/generate_w3c_results_json_tests.dart --check)
    ```
*   **Cross-Runtime Unit, Adversarial, Tree-Shaking, & W3C Conformance Tests:**
    ```sh
    (cd packages/rdf_dart && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm test/diagnostics_test.dart)
    (cd packages/sparql && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)
    ```
    *Required pass criteria:* `100%` pass rate across all `55` W3C `.srj` fixtures, all `14` existing W3C `mf:GraphStoreProtocolTest` cases, all `dart compile js -O1` tree-shaking smoke tests, and all SPARQL Protocol client wire, fault, and unit/adversarial tests on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Optional Manual Interoperability Check (Local `oxigraph_server`, Non-Blocking):**
    *   Not part of `dart test` or CI (to preserve hermeticity and browser-runner portability). After Phase 4 passes, optionally start a temporary local `oxigraph_server serve-in-memory --bind 127.0.0.1:7878` instance and run a one-off scratch script against `http://127.0.0.1:7878/query` and `http://127.0.0.1:7878/update` to confirm live keep-alive socket reuse after `204`/`200` updates and live RDF 1.2 `"its:dir"` / `"type": "triple"` `.srj` round-tripping.

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
