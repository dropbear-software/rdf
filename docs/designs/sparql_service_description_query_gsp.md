# W3C SPARQL 1.2 Service Description, HTTP `QUERY`, and GSP Hardening Parity (`package:sparql` `0.4.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-12-07

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies **Cycle 1** (`package:sparql` `0.4.0`). Subsequent **Cycle 2** (`package:oxigraph` `0.3.0`, [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md)) implemented `GraphStore` on `OxigraphStore` against Cycle 1's frozen `0.4.0` contract (`14/14` W3C GSP scripts across in-memory and persistent RocksDB stores), enabled RocksDB on-disk persistence by default (`OxigraphStore.open`, `openReadOnly`, `backup`, `flush`, `optimize`, `isRocksDbSupported`, pure-Rust `rocksdb: false` opt-out, six-target [rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml), worker-isolate `close()`, `PermitCoordinator`, `OxigraphStorageException`, and `OxigraphStoreStateError`), and added native dataset/single-graph RDF 1.2 `load*`, `bulkLoad*`, and `dump*` I/O (`RdfDatasetFormat`, `RdfGraphFormat`).

The World Wide Web Consortium (**W3C**) Resource Description Framework (**RDF**) models linked data as three-part statements called **triples** (subject, predicate, object) grouped into **graphs**. Multiple graphs form an RDF **dataset** consisting of one **unnamed default graph** and zero or more **named graphs**, each identified by an Internationalized Resource Identifier (**IRI**, IETF RFC 3987—the Unicode superset of an ASCII Uniform Resource Identifier, or **URI**, RFC 3986). RDF 1.2 extends RDF 1.1 with **triple terms** (`<<( s p o )>>`, allowing statements about other statements) and **directional language-tagged literals** (`"hello"@en--ltr`), tracked across this workspace via three monotonically ordered feature profiles (`RdfVersionProfile.rdf11` < `rdf12Basic` < `rdf12`).

Applications discover, query, and mutate RDF datasets over HTTP using three W3C specifications:

*   **W3C SPARQL 1.2 Protocol** ([online draft](https://www.w3.org/TR/sparql12-protocol/) | [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html)): Executes **SPARQL** (*SPARQL Protocol and RDF Query Language*) read queries (`SELECT` variable-binding tables, `ASK` boolean checks, and `CONSTRUCT` / `DESCRIBE` RDF graphs) over HTTP `GET`, `HEAD`, `POST`, and **IETF RFC 10008 HTTP `QUERY`** ([RFC 10008](https://www.rfc-editor.org/rfc/rfc10008), a safe, idempotent, body-carrying HTTP read method specified in Protocol §2.2), and executes dataset mutations (`INSERT DATA`, `DELETE WHERE`, `LOAD`, `CLEAR`) over HTTP `POST`. Tabular and boolean query results use the **W3C SPARQL 1.2 Query Results JSON Format** (`application/sparql-results+json`, **`.srj`**; [online draft](https://www.w3.org/TR/sparql12-results-json/) | [SPARQL 1.2 Query Results JSON Format.html](../../specs/SPARQL%201.2%20Query%20Results%20JSON%20Format.html)).
*   **W3C SPARQL 1.2 Service Description** ([online draft](https://www.w3.org/TR/sparql12-service-description/) | [SPARQL 1.2 Service Description.html](../../specs/SPARQL%201.2%20Service%20Description.html)): Publishes machine-readable RDF metadata under the `sd:` namespace (`http://www.w3.org/ns/sparql-service-description#`) when a client sends an HTTP `GET` or `HEAD` request with no `?` query delimiter and an RDF `Accept` header to a SPARQL Protocol endpoint, advertising supported SPARQL sub-languages, protocol versions (`1.0`, `1.1`, `1.2`), serialization formats, extension functions, entailment regimes, and optional dataset metadata.
*   **W3C SPARQL 1.2 Graph Store Protocol (GSP)** ([online draft](https://www.w3.org/TR/sparql12-graph-store-protocol/) | [SPARQL 1.2 Graph Store Protocol.html](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html)): Fetches, probes, replaces, merges, mints, and deletes whole RDF graphs over HTTP (`GET`, `HEAD`, `PUT`, `POST`, `DELETE`) using either Indirect identification (`/store?default` or `/store?graph=<encoded_iri>`) or Direct path identification (`/store/<segment>`).

*(Repository layout note: `./specs/` holds untracked local specification and W3C test-suite copies excluded by [.gitignore](../../.gitignore), so canonical upstream URLs are paired with local workspace paths throughout.)*

In the `egm_rdf` Dart Pub Workspace ([pubspec.yaml](../../pubspec.yaml)), `package:sparql` (`0.3.0`) currently exposes seven public barrels across the Native Dart Virtual Machine (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`): core query/update contracts ([sparql.dart](../../packages/sparql/lib/sparql.dart)), SPARQL Protocol HTTP clients ([protocol_client.dart](../../packages/sparql/lib/protocol_client.dart)), the framework-neutral SPARQL Protocol HTTP server handler ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart)), the `.srj` codec ([results_json.dart](../../packages/sparql/lib/results_json.dart)), and the GSP store, client, and server barrels ([gsp.dart](../../packages/sparql/lib/gsp.dart), [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart), [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart)). Separately, `package:oxigraph` (`0.2.0`, [oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart)) wraps the Rust `oxigraph` `0.5.13` RDF quad store over Dart's Foreign Function Interface (**FFI**, `vm:kernel`) and implements `SparqlQueryExecutor` and `SparqlUpdateExecutor`.

`package:sparql` `0.2.0` ([sparql_protocol.md](./sparql_protocol.md)) and `0.3.0` ([sparql_protocol_server.md](./sparql_protocol_server.md)) hardened the SPARQL Protocol clients and server handler with per-call deadlines, synchronous preconditions, redirect blocking, `Content-Length` truncation checks, payload and cell quotas, disjoint local-versus-proxy error hierarchies, and redacted diagnostics. By contrast, `package:sparql`'s GSP layer ([sparql_gsp.md](./sparql_gsp.md)) retained its `0.1.0` baseline without equivalent deadlines, diagnostics, redirect blocking, or decoded triple-count caps. At the same time, `SparqlHttpHandler` and `SparqlQueryHttpClient` lack RFC 10008 HTTP `QUERY` support, `package:sparql` provides no W3C SPARQL 1.2 Service Description support, and `GraphStore` carries signatures that prevent an on-disk RocksDB store (`package:oxigraph` Cycle 2) from answering `HEAD` without full-graph disk scans or sharing a single store instance across `/sparql` and `/store`.

This document specifies **Cycle 1: `package:sparql` `0.4.0`** (plus a lockstep `sparql: ^0.4.0` dependency constraint update in `packages/oxigraph`'s [pubspec.yaml](../../packages/oxigraph/pubspec.yaml)), upgrading the pure-Dart cross-runtime protocol layer with zero new third-party dependencies and no backward-compatibility shims ahead of **Cycle 2 (`package:oxigraph` `0.3.0`: RocksDB persistence, bulk N-Quads/TriG hydration and snapshot I/O, and `OxigraphStore implements GraphStore`)**:

1.  **Frozen `GraphStore` Contracts, RDF Graph Memory/Depth Quotas, Neutral Internal Layering, and GSP Hardening Parity:** Adds `{Duration? timeout}` across all `GraphStore` operations, `{Iri? baseIri, Duration? timeout}` on `GraphStore.create`, nullable `GraphHeadInfo.minimumProfile`, and synchronous non-`async` precondition wrappers on `InMemoryGraphStore` and `GspHttpClient`. Bounds decoded RDF graph memory (`maxGraphTriples = 1,000,000` default) and container/`TripleTerm` nesting depth (`256`) across GSP and `CONSTRUCT`/`DESCRIBE` HTTP paths. Extracts transport-free base exceptions/IRI helpers and protocol-neutral `HttpAbortableOperation`, `SparqlServerDiagnostic` (with `elapsed` and `stage`), and shared server framing utilities out of `lib/src/protocol/`, and closes wire-framing, truncation, redirect, keep-alive draining, credential-isolation, proxy error-mapping, and uploaded-token PII gaps across `GspHttpHandler`, `GspHttpClient`, and `SparqlQueryHttpClient`.
2.  **IETF RFC 10008 HTTP `QUERY` Across Server and Client:** Extends `SparqlHttpHandler` to serve safe, idempotent body-carrying SPARQL read queries over HTTP `QUERY` (`application/sparql-query` and `application/x-www-form-urlencoded`, blocking all update payloads and parameters even on unified endpoints) and adds explicit opt-in `SparqlQueryTransportMode.queryDirect` to `SparqlQueryHttpClient` (keeping `auto` on `GET -> postUrlEncoded`), paired with sanitized `Allow` header capture on `405` client exceptions.
3.  **W3C SPARQL 1.2 Service Description Vocabulary, Flat Builder, and Opt-In Endpoint Serving:** Introduces an eighth isolated, tree-shakeable barrel ([service_description.dart](../../packages/sparql/lib/service_description.dart)) exposing two-tier `const String` and lazy `IriTerm` catalogs (`Sd`/`SdIris`, `W3cFormats`/`W3cFormatIris`, `SparqlVersions`/`SparqlVersionIris`, W3C entailment regimes, and OWL 2 profiles) plus a flat `Graph buildSparqlServiceDescription(...)` factory with `additionalTriples`. Adds opt-in `Graph? serviceDescription` (`null` by default) to `SparqlHttpHandler` to serve bare `GET` and `HEAD` requests across query-only, update-only, and unified endpoints without coupling `protocol_server.dart` to `service_description.dart`.

### Impact, Cost, and Scope

*   **Audience and Impact:** Enables Dart backend servers, scale-to-zero Cloud Run gateways proxying VPC triplestores (such as Apache Jena Fuseki or remote Oxigraph instances), local-first Dart/Flutter applications, and socket-free test harnesses to run W3C SPARQL 1.2 Protocol and Graph Store Protocol clients and handlers under uniform deadline, memory-quota, wire-framing, and PII-redaction guarantees—while freezing `GraphStore` so Cycle 2 (`package:oxigraph` `0.3.0`) can implement RocksDB persistence and `GraphStore` without revisiting `package:sparql` public interfaces.
*   **Verification Gates:**
    *   *Per-phase verification gates:*
        *   **Phase 1:** Transport-free IRI/exception/engine-exception relocation, neutral `lib/src/http/` framing/diagnostics/client operations, and `BoundedGraph` / `256`-depth unit verification (`dart analyze --fatal-infos`, `dart doc`, `dart test`).
        *   **Phase 2:** Frozen `GraphStore` `0.4.0` contract, `GspHttpClient`, and `GspHttpHandler` wire/fault/quota tests + `14/14` official W3C GSP specification test scripts ([w3c_gsp_test.dart](../../packages/sparql/test/w3c_gsp_test.dart)).
        *   **Phase 3:** HTTP `QUERY` and W3C Service Description client/server tests + all `3/3` declarative W3C `sparql11/service-description/manifest.ttl` conformance checks (`:returns-rdf`, `:has-endpoint-triple`, `:conforms-to-schema` in [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/service-description/manifest.ttl), implemented directly in Dart with zero runtime `./specs/` file reads) + `34/34` W3C `sparql11/protocol/manifest.ttl` tests in `packages/oxigraph`.
        *   **Phase 4:** Expanded `dart compile js -O1` bundle-isolation assertions, runnable examples, lockstep `0.4.0` version/constraint updates, and documentation checks.
    *   *Final release conformance gate:* `100%` pass rate across `packages/sparql` on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` (`55/55` W3C `.srj` tests, `14/14` W3C GSP scripts, `3/3` W3C Service Description checks, and `dart compile js -O1` symbol-isolation assertions in [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart)), `100%` pass rate across all `34` official W3C `sparql11/protocol/manifest.ttl` tests in `packages/oxigraph`, and zero warnings or infos under workspace-wide `dart analyze --fatal-infos`, `dart format --output=none --set-exit-if-changed .`, and per-package `dart doc`.
*   **Resource and Bundle Cost:** Adds zero external dependencies (`packages/sparql` retains only `http`, `http_parser`, `iri`, and `rdf_dart`). `service_description.dart` compiles with zero dependency on `package:http`, `package:http_parser`, HTTP clients/servers, or `.srj` codecs; `protocol_server.dart` has zero import dependency on `service_description.dart` or `src/gsp/`; and `gsp_server.dart` has zero import dependency on `src/protocol/` or `.srj` codecs.
*   **Timeline and Milestones:** Scoped as a single pure-Dart milestone partitioned into four sequential, independently buildable and testable vertical phases matching the verification gates above.

--------------------------------------------------------------------------------

## The Problem

Developers deploying `package:sparql` (`0.3.0`) in production HTTP gateways, embedded SPARQL/GSP servers, or multi-package storage integrations encounter four concrete technical gaps:

1.  **Unfrozen `GraphStore` Contracts Block Cycle 2 RocksDB Persistence and Shared `/sparql` + `/store` Topologies:**
    *   **Non-nullable `GraphHeadInfo.minimumProfile` forces `O(N)` disk scans on RocksDB `HEAD`:** In `0.3.0`'s [graph_store.dart](../../packages/sparql/lib/src/gsp/graph_store.dart#L31-L51), `GraphHeadInfo.minimumProfile` was required and non-nullable. While `InMemoryGraph` caches `minimumProfile` in `O(1)` memory, Rust `oxigraph::store::Store` ([sparql.rs](../../packages/oxigraph/rust/src/sparql.rs#L319-L532) and [gsp.rs](../../packages/oxigraph/rust/src/gsp.rs#L56-L78)) indexes quads in prefix tables without maintaining a per-graph RDF 1.2 feature summary. Keeping `minimumProfile` non-nullable would force Cycle 2's RocksDB `head()` implementation to scan all quads in the target graph (`O(N)`) from disk on an HTTP `HEAD` probe instead of executing an `O(log N)` prefix existence seek.
    *   **Missing per-call `baseIri` on `GraphStore.create` corrupts `201 Created` `Location` headers on shared stores:** When a single store instance backs both `SparqlHttpHandler` at `/sparql` (configured with store-level `baseIri: https://example.org/sparql`) and `GspHttpHandler` at `/store`, calling `store.create(graph)` from [gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart#L687-L723) without a per-call `baseIri` override causes a constructor-only `baseIri` mismatch—minting named graphs under `/sparql/<uuid>` (or failing when store `baseIri` is `null`) and returning a `Location` header that `GET /store/<uuid>` cannot resolve.
    *   **Missing `GraphStore` deadlines, async precondition drift, and missing closed-store / engine-exception server wiring:** In `0.3.0`, none of the six `GraphStore` methods accepted `{Duration? timeout}`, preventing `GspHttpHandler` from delegating remaining request deadlines to underlying stores or proxies. Furthermore, `0.3.0`'s `InMemoryGraphStore` ([in_memory_graph_store.dart](../../packages/sparql/lib/src/gsp/in_memory_graph_store.dart#L81-L232)) and `GspHttpClient` ([gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart#L239-L774)) marked their public methods `async`, deferring closed-store `StateError` and `ArgumentError` failures into `Future` rejections—diverging from `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, and `OxigraphStore`, which throw preconditions synchronously. On the server side, `GspHttpHandler` neither mapped closed-store `StateError` to `503 Service Unavailable` nor re-exported `SparqlEngineException` from [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart).

2.  **Unbounded RDF Graph Memory Amplification, Cross-Protocol `TripleTerm` Depth Failures, GSP Wire/PII/Credential Bugs, and Coupled `lib/src/` Internals:**
    *   **`16 MiB` wire limits still allow `> 3 GiB` Turtle triple-expansion OOMs and `> 256`-deep `TripleTerm` `.srj` crashes:** `.srj` decoding caps byte length (`16 MiB`), cell count (`maxSelectCells = 2,097,152`), and `TripleTerm` depth (`maxTripleTermDepth = 256` in [sparql_json_results_codec.dart](../../packages/sparql/lib/src/results_json/sparql_json_results_codec.dart#L44-L58)). By contrast, in `0.3.0`, RDF graph decoding across `GspHttpHandler`, [multipart_decoder.dart](../../packages/sparql/lib/src/gsp/server/multipart_decoder.dart), `GspHttpClient`, and `SparqlQueryHttpClient` enforced only payload byte limits while [rdf_graph_media_codec.dart](../../packages/sparql/lib/src/media/rdf_graph_media_codec.dart#L59-L107) delegated to `const TurtleDecoder()` (`defaultMaxNestingDepth = 16,384` in [turtle_codec.dart](../../packages/rdf_dart/lib/src/codec/turtle_codec.dart#L95)) and `const NTriplesDecoder()` (`defaultMaxTripleTermDepth = 16,384` in [ntriples_codec.dart](../../packages/rdf_dart/lib/src/codec/ntriples_codec.dart#L115)). A valid `16 MiB` Turtle collection `<a> <b> (1 1 1 ...) .` emits roughly one `rdf:first`/`rdf:rest` triple per wire byte (`~16.7M` triples -> `> 3 GiB` indexed `InMemoryGraph` heap). Independently, a `500`-deep `TripleTerm` uploaded via `GspHttpHandler` succeeded under `16,384` depth and then crashed `SparqlHttpHandler` `.srj` encoding (`maxTripleTermDepth = 256`) with `500 Internal Server Error`.
    *   **`GspHttpHandler` wire-framing defects, uploaded-token PII leaks, and proxy `404` ambiguity:**
        *   In `0.3.0`'s `GspHttpHandler` (superseded by raw-URI `?`/`#` scanning in [gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart#L180-L207)), `requestUri.hasQuery` and `requestUri.hasFragment` evaluated `false` on empty trailing delimiters (`/gsp?` and `/gsp#`), causing `POST /gsp?` and `POST /gsp#` to mint an unintended named graph (`201 Created`) and `GET /gsp?` to return `405 Allow: POST` instead of `400 Bad Request`.
        *   `CaseInsensitiveMap.from(headers)` overwrites duplicate `Content-Length` or `Content-Type` headers (an HTTP request-smuggling hazard under RFC 9112 §6.3); `GET`, `HEAD`, and `DELETE` neither reject non-zero `Content-Length` nor probe for unexpected body bytes; and `PUT`/`POST` check `bytes.isEmpty -> 204` *before* verifying `bytes.length == expectedContentLength`, causing a truncated `PUT` (`Content-Length: 100` closing at `0` bytes) to erroneously overwrite a graph with `{}` and return `204 No Content`.
        *   `TurtleDecoder` and `NTriplesDecoder` embed uploaded prefix/IRI tokens and a 120-character source excerpt inside `FormatException.message` ([diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart#L75-L112)); passing `e.message` or `cause: e` directly to `onDiagnostic` leaks uploaded RDF literal and IRI personally identifiable information (**PII**) into server logs.
        *   `0.3.0`'s `GspHttpHandler` had no `onDiagnostic` hook, mapped upstream proxy `GraphStoreStatusException(statusCode: 404)` during `put`/`merge`/`create` to a client `404` instead of `502 Bad Gateway`, and lacked canonical `storeIri` anchoring to prevent Direct child paths (`/store/<uuid>`) from causing unbounded metric label cardinality.
    *   **`GspHttpClient` transport/credential gaps, `200 OK` truncation blind spots, and internal reverse dependencies:** In `0.3.0`, `GspHttpClient` followed `301`/`302`/`307`/`308` redirects automatically, exposed no `requestTimeout`, per-call `timeout`/`headers`, or validated `defaultHeaders`, discarded `2XX`/`404` confirmation streams via immediate `cancel()` instead of bounded draining (closing `dart:io` keep-alive sockets), mapped upstream `404` on `?default` (`GspDefaultGraphTarget`) to `null` / `notFound` in violation of `GraphStore`'s default-graph invariant, and conflated wire `storeUri` with RDF `storeBaseIri` in [gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart#L10-L74) (leaking `userInfo` into decoded default-graph terms and resolved relative `201 Location` IRIs). Neither `GspHttpClient` nor `SparqlQueryHttpClient` verified post-EOF `bytes.length == expectedContentLength` on `200 OK` responses on native sockets, allowing mid-stream disconnects on N-Triples or Turtle responses to parse as truncated RDF graphs. Internally, `0.3.0`'s [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart#L11) (`HttpAbortableOperation` now at [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart#L252-L524)), [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart#L4-L7), and [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart#L3) imported `lib/src/protocol/`, while `SparqlServerDiagnostic` lived inside `lib/src/protocol/server/`—preventing GSP and Service Description modules from sharing infrastructure without importing `lib/src/protocol/` or `package:http`.

3.  **No Safe, Idempotent Body-Carrying SPARQL Query Transport (IETF RFC 10008 HTTP `QUERY`):**
    *   Production SPARQL `SELECT` and `CONSTRUCT` queries with large `VALUES` blocks or complex graph patterns can exceed the `2,048`–`8,192` byte URL limits enforced by HTTP load balancers and proxies, forcing clients off `GET` and onto `POST`.
    *   Because HTTP `POST` is neither safe nor idempotent in HTTP semantics—and because unified `/sparql` endpoints accept mutating SPARQL Update payloads over `POST`—API gateways, zero-trust proxies, and read-replica routers cannot enforce read-only method policies without inspecting and parsing request bodies.
    *   W3C SPARQL 1.2 Protocol §2.2 specifies IETF RFC 10008 HTTP `QUERY` as the standard body-carrying read-only query method, yet `SparqlHttpHandler` rejects `QUERY` with `405`, `SparqlQueryHttpClient` offers no opt-in `QUERY` transport mode, and `SparqlStatusException` / `GraphStoreStatusException` discard the server's `Allow` response header on `405 Method Not Allowed`.

4.  **No W3C SPARQL 1.2 Service Description Support and Missing Latency/Stage Context in `SparqlServerDiagnostic`:**
    *   Semantic-web clients, federated query planners, and dataset crawlers probe `GET <endpoint>` (with no `?` query delimiter and an RDF `Accept` header such as `text/turtle`) expecting a W3C SPARQL 1.2 Service Description RDF graph containing `?service sd:endpoint <endpoint>`. Today, `package:sparql` provides neither the `sd:` / W3C Format / SPARQL Version IRI constants and graph builder nor an opt-in hook on `SparqlHttpHandler` to serve a Service Description graph on bare `GET` and `HEAD` (while private OAuth/IAM-fronted endpoints still require bare `GET` disabled by default so unconfigured deployments disclose zero metadata).
    *   In `0.3.0`, `SparqlServerDiagnostic` (extracted in `0.4.0` to [sparql_server_diagnostic.dart](../../packages/sparql/lib/src/http/sparql_server_diagnostic.dart#L45-L95)) recorded status code, HTTP method, redacted target, and summary message, but lacked elapsed wall-clock time (`Duration elapsed`) and processing stage (`stage`), leaving operators unable to tell whether a `503` timeout stalled waiting for client request bytes (`inboundStream`) or executing inside the local store (`query`, `update`, `gspWrite`).

--------------------------------------------------------------------------------

## Goals

*   **Freeze `GraphStore` `0.4.0` Contracts for Cycle 2 RocksDB and Shared-Store Compatibility:**
    *   Add optional `{Duration? timeout}` (`> Duration.zero` when non-null) to `get`, `head`, `put`, `merge`, and `delete` on `GraphStore`, and add optional `{Iri? baseIri, Duration? timeout}` to `GraphStore.create`.
    *   Change `GraphHeadInfo.minimumProfile` to nullable `RdfVersionProfile?` so stores without a per-graph RDF 1.2 feature index (such as RocksDB-backed `OxigraphStore` in Cycle 2) can answer `head()` in `O(log N)` without scanning triples, while `GspHttpHandler` falls back to `store.get` when `headInfo.minimumProfile == null` on an existing graph (after checking `Accept` against `rdf11` so unacceptable media types fail fast with `406`) to guarantee exact `GET`/`HEAD` status and `; version=` parity per W3C GSP §5.6.
    *   Convert `InMemoryGraphStore` and `GspHttpClient` public methods to non-`async` outer wrappers that validate closed state (`StateError`), positive timeouts (`RangeError`), and argument invariants (`ArgumentError`, including rejecting `userInfo` on mint `baseIri`s) synchronously.
    *   Update `packages/oxigraph`'s [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) to `sparql: ^0.4.0` in lockstep.
*   **Bound RDF Graph Memory & Nesting Depth, Extract Transport-Free & Neutral HTTP Foundations, and Harden GSP Client & Server:**
    *   Enforce configurable `maxGraphTriples` (`1,000,000` default distinct asserted triples via a package-internal `BoundedGraph` wrapper, cumulative across `multipart/form-data` parts with in-place per-part `version=` enforcement -> `413` on `GspHttpHandler`, `GraphStoreQuotaException` / `SparqlQuotaException` with `limitName: 'maxGraphTriples'` on clients) and align `RdfGraphMediaCodec.turtle` and `RdfGraphMediaCodec.ntriples` container/`TripleTerm` nesting depth to `256`.
    *   Extract transport-free `SparqlException` + URL redaction ([sparql_base_exception.dart](../../packages/sparql/lib/src/sparql_base_exception.dart)), transport-free IRI/version helpers ([sparql_iri_utils.dart](../../packages/sparql/lib/src/sparql_iri_utils.dart)), relocated `SparqlEngineException` ([sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart)), callback-parameterized `HttpAbortableOperation` with shared `readVerified200Body` ([http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart)), `SparqlServerDiagnostic` with `Duration elapsed` and `SparqlDiagnosticStage stage` ([sparql_server_diagnostic.dart](../../packages/sparql/lib/src/http/sparql_server_diagnostic.dart)), and shared server framing/diagnostic helpers ([server_framing_utils.dart](../../packages/sparql/lib/src/http/server_framing_utils.dart)) with zero imports of `src/protocol/` or `src/gsp/`, while removing orphaned `readBoundedBytes` from [byte_budget_transformer.dart](../../packages/sparql/lib/src/byte_budget_transformer.dart).
    *   Upgrade `GspHttpHandler` across framing, security, deadlines, and diagnostics:
        *   Enforce raw-URI `?`/`#` checking (preserving GSP §5.1 `405` method precedence), single-pass duplicate `Content-Length`/`Content-Type` rejection (`400`), `0`-byte stream probes on `GET`/`HEAD`/`DELETE` (mapping non-timeout stream errors to `400`), and exact `Content-Length` verification before `204` empty-body checks on `PUT`/`POST`.
        *   Format RDF syntax failures via an allowlist coordinate helper (`formatRedactedRdfSyntaxError`) with `cause: null` so uploaded tokens and literals do not enter `onDiagnostic`.
        *   Enforce two-stage per-request `requestTimeout` budgets (handler-owned inbound stream read/probe followed by backing `GraphStore` dispatch with the remaining deadline), forward credential-free `baseIri: _endpoint.storeBaseIri` on `create`, map closed-store `StateError -> 503` and upstream proxy `put`/`merge`/`create`/`?default` `404 -> 502`, anchor `redactedTarget` to `storeIri`, and re-export `SparqlEngineException` + `SparqlServerDiagnostic` from `gsp_server.dart`.
    *   Upgrade `GspHttpClient` across transport, credentials, error context, and `200 OK` framing:
        *   Separate wire `storeUri` from credential-free `storeBaseIri` in `ValidatedStoreEndpoint`, block redirects (`followRedirects = false`), add `requestTimeout`, per-call `{Duration? timeout, Map<String, String>? headers}`, validated `defaultHeaders`, and `GraphStoreTimeoutException` (exported across `sparql.dart`, `gsp.dart`, `gsp_client.dart`, `gsp_server.dart`).
        *   Enforce constructor-level URL query/credential stripping across `GraphStoreException` and `SparqlProtocolException`, populate `location` (`3XX`) / `retryAfter` (`429`/`503`) / `allow` (`405`) on `GraphStoreStatusException` across all six operations and `responseExcerpt` on `GraphStoreFormatException`, reject upstream `404` on `GspDefaultGraphTarget` with `GraphStoreStatusException(404)`, drain up to `4 KiB` on confirmation responses, and verify post-EOF `bytes.length == expectedContentLength` on non-browser `200 OK` responses across both `GspHttpClient` and `SparqlQueryHttpClient`.
*   **Deliver RFC 10008 HTTP `QUERY` Support on `SparqlHttpHandler` and `SparqlQueryHttpClient`:**
    *   Extend `SparqlHttpHandler` when `queryExecutor != null` to accept `QUERY` (`Allow: GET, HEAD, POST, QUERY`) with `application/sparql-query` or `application/x-www-form-urlencoded` bodies, parsing URL dataset IRIs and pre-screening `Accept` (on `QUERY` and `DirectQuery`) in a single pass before inbound body buffering, rejecting `application/sparql-update` (`415`) and `update=` / `using-*` parameters (`400`) on `QUERY` even when `updateExecutor != null`, and interpolating `$method` across diagnostic messages.
    *   Add explicit opt-in `SparqlQueryTransportMode.queryDirect` (`QUERY` + `application/sparql-query`) to `SparqlQueryHttpClient` via exhaustive enum dispatch while keeping `SparqlQueryTransportMode.auto` on `GET -> postUrlEncoded`, and add sanitized `String? allow` capture on `405` responses to `SparqlStatusException` and `GraphStoreStatusException`.
*   **Deliver W3C SPARQL 1.2 Service Description ([service_description.dart](../../packages/sparql/lib/service_description.dart) + Opt-In `SparqlHttpHandler` Serving):**
    *   Add [service_description.dart](../../packages/sparql/lib/service_description.dart) providing two-tier `const String` (`*Iris`) and lazy `static final IriTerm` vocabularies (`Sd`, `W3cFormats`, `SparqlVersions`, W3C entailment regimes, and OWL 2 profiles, using `*Class` suffixes for the four colliding `sd:` class names) and a flat `Graph buildSparqlServiceDescription(...)` factory supporting `RdfSubject? serviceNode` and `Iterable<Triple> additionalTriples`.
    *   Add optional `Graph? serviceDescription` (`null` by default) to `SparqlHttpHandler`, validating non-empty `graphCodecs`, `serviceDescription.length <= defaultMaxGraphTriples` (`1,000,000`), and presence of `?s sd:endpoint <endpointBaseIri>` on a detached immutable `InMemoryGraph` snapshot at construction. Serve `GET` and `HEAD` requests whose raw URI contains no `?` query delimiter across query-only, update-only (`Allow: GET, HEAD, POST`, rejecting all `?`-bearing `GET`/`HEAD` requests on update-only endpoints with `400`), and unified endpoints via `codec.encodeUtf8Stream(snapshot)` after `Content-Length: 0`, `Accept` negotiation, and the `0`-byte inbound stream probe.
*   **Pass Targeted W3C Conformance Suites and Verify Tree-Shaking Isolation Across All Runtimes:**
    *   Pass `14/14` W3C GSP test scripts, `55/55` W3C `.srj` tests, and `3/3` W3C `sparql11/service-description/manifest.ttl` conformance checks across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, pass `34/34` W3C `sparql11/protocol/manifest.ttl` tests in `packages/oxigraph`, verify symbol isolation across `service_description.dart`, `gsp_server.dart`, and `protocol_server.dart` under `dart compile js -O1`, and pass `dart analyze --fatal-infos`, `dart format`, and `dart doc`.

--------------------------------------------------------------------------------

## Non-Goals

*   **RocksDB Persistence (`OxigraphStore.open`), Bulk N-Quads/TriG `load`/`dump` Hydration Streams, and `OxigraphStore implements GraphStore`:** Native C++ `oxrocksdb-sys` compilation hooks, POSIX file locking, write-through Cloud Storage snapshot helpers, and FFI `GraphStore` methods belong to Cycle 2 (`package:oxigraph` `0.3.0`) once Cycle 1 freezes `GraphStore` `0.4.0`.
*   **Client-Side Service Description Discovery, RDF-to-Dart Struct Parsing, Nested Dataset/Graph Wrapper Classes, Live Store Scanning, or RFC 8288 `Link` Configuration:** `package:sparql` does not fetch or parse remote Service Description documents into Dart structs, does not wrap `sd:Dataset` / `sd:Graph` / `sd:NamedGraph` in parallel Dart configuration classes (static dataset or *Vocabulary of Interlinked Datasets* **VoID** / *Data Catalog Vocabulary* **DCAT** triples are supplied via `additionalTriples` or decoded `.ttl` `Graph`s), does not scan live store named graphs or triple counts on bare `GET`, and adds no `Link: rel="service-desc"` parameter to `SparqlHttpHandler`.
*   **Client-Side `queryUrlEncoded` Transport Mode or Automatic `QUERY -> POST` Client Fallback:** `SparqlQueryHttpClient` adds only `SparqlQueryTransportMode.queryDirect` (omitting `3x`-inflated URL-encoded `QUERY` requests) and does not retry `405`/`501` `QUERY` responses as `POST`, keeping `auto` on `GET -> postUrlEncoded` so browser Cross-Origin Resource Sharing (**CORS**) preflights and legacy SPARQL 1.1 compatibility do not regress.
*   **Built-In Distributed Trace Header Parsing, Authentication Middleware, HTML Workbenches, Additional Result Codecs, Row Streaming, HTTP `ETag`s, or GSP `PATCH`:** Correlation headers (`traceparent`, `X-Cloud-Trace-Context`), OAuth/OIDC/IAM access control, and HTML query UIs remain in outer middleware (`onDiagnostic` fires synchronously in the caller's `Zone`); XML/CSV/TSV tabular codecs, `Stream<SparqlSolution>` streaming SPIs, conditional `ETag`/`If-Match` caching, and GSP `PATCH` remain out of scope.

--------------------------------------------------------------------------------

## Open Questions

*   None.

--------------------------------------------------------------------------------

## Critical User Journeys (CUJs)

### CUJ 1: Opt-In W3C SPARQL 1.2 Service Description Discovery vs. Private Endpoint Default

*   **Given**: Two `SparqlHttpHandler` instances at `https://example.org/sparql`—a public endpoint configured with `serviceDescription` built via `buildSparqlServiceDescription(endpointIri: Iri.parse('https://example.org/sparql'), supportedLanguages: [Sd.sparqlQuery], supportedVersions: [SparqlVersions.version12], resultFormats: [W3cFormats.sparqlResultsJson, W3cFormats.turtle])` (or decoded from a static `.ttl` file), and a private OAuth-fronted endpoint using the default `serviceDescription: null`.
*   **When**: A linked-data crawler sends `GET /sparql` (no `?` query delimiter) with `Accept: text/turtle` and an empty body to both handlers.
*   **Then**: The public handler negotiates `text/turtle` against `graphCodecs`, probes the request stream to confirm `0` payload bytes, and returns `200 OK` (`Content-Type: text/turtle; charset=utf-8`, `Vary: Accept`) whose streamed RDF graph snapshot parses without error and satisfies all three W3C `sparql11/service-description/manifest.ttl` checks (`:returns-rdf`, `:has-endpoint-triple`, and `:conforms-to-schema`). The private handler rejects `GET /sparql` with `400 Bad Request`, an empty wire body, and zero metadata disclosure.

### CUJ 2: Safe Body-Carrying SPARQL Queries via RFC 10008 HTTP `QUERY` and Read-Only Enforcement

*   **Given**: A unified `SparqlHttpHandler` configured with both `queryExecutor` and `updateExecutor` behind an API gateway that permits `GET`, `HEAD`, and `QUERY` to read-only callers while restricting `POST` to authenticated writers, paired with a `SparqlQueryHttpClient` configured with `transportMode: SparqlQueryTransportMode.queryDirect`.
*   **When**: The client executes a `20 KiB` `SELECT` query (exceeding `GET` URL limits), and an untrusted caller separately sends `QUERY /sparql` carrying either `Content-Type: application/sparql-update` or an `application/x-www-form-urlencoded` body containing `update=DROP+ALL`.
*   **Then**: `SparqlQueryHttpClient` dispatches `QUERY /sparql` with `Content-Type: application/sparql-query` and receives `200 OK` `.srj` results. `SparqlHttpHandler` rejects the `application/sparql-update` `QUERY` request with `415 Unsupported Media Type` and the `update=DROP+ALL` form `QUERY` request with `400 Bad Request` without invoking `updateExecutor`. If the client instead targets a legacy SPARQL 1.1 server that returns `405` with `Allow: GET, HEAD, POST`, the thrown `SparqlStatusException` exposes `statusCode == 405` and `allow == 'GET, HEAD, POST'`.

### CUJ 3: GSP Whole-Graph Upload Protected Against High-Expansion Turtle Payloads, Deep `TripleTerm`s, Truncation, and PII Leaks

*   **Given**: A `GspHttpHandler` mounted at `https://example.org/store` with default `maxPayloadBytes` (`16 MiB`), `maxGraphTriples` (`1,000,000`), `RdfGraphMediaCodec` nesting depth `256`, and an `onDiagnostic` logger.
*   **When**: (a) A client uploads a `2 MiB` compact Turtle collection `(1 1 1 ...)` expanding past `1,000,000` triples; (b) a client uploads a `300`-deep nested `TripleTerm` or malformed Turtle containing a sensitive literal `"SSN-123-45-6789"`; (c) a client's `PUT /store?default` with `Content-Length: 4096` drops at `0` bytes; and (d) a client sends `POST /store?` with a trailing empty `?`.
*   **Then**: Case (a) aborts during parsing via `BoundedGraph` and returns `413 Content Too Large` before allocating `> 1,000,000` triples; case (b) returns `400 Bad Request` with an empty wire body while `onDiagnostic` receives `cause == null` and only numeric `(line L, column C, offset O)` coordinates with zero uploaded tokens or literals; case (c) returns `400 Bad Request` rather than `204 No Content`; and case (d) returns `400 Bad Request` without minting a named graph.

### CUJ 4: Shared Store Behind `/sparql` and `/store` with Frozen `GraphStore` `0.4.0` Contracts

*   **Given**: A single `GraphStore` instance mounted behind `GspHttpHandler(storeIri: Iri.parse('https://example.org/store'), ...)` while sharing an underlying store configured for `/sparql`, where `head()` returns `GraphHeadInfo(minimumProfile: null)` to avoid full-graph disk scans.
*   **When**: A caller sends `POST /store` (`text/turtle`) to mint a new named graph, follows up with `HEAD /store/<minted-id>` (`Accept: text/turtle`), and later invokes an operation after the store is closed.
*   **Then**: `GspHttpHandler` calls `store.create(graph, baseIri: storeBaseIri, timeout: remaining)` so `201 Created` returns `Location: https://example.org/store/<minted-id>`; `HEAD /store/<minted-id>` probes `store.head` (`O(log N)` without scanning triples on `404` or non-RDF `406`), falls back to `store.get` when `headInfo.minimumProfile == null` so RDF 1.2 `version=` negotiation matches `GET`, and returns `200 OK` (`text/turtle; charset=utf-8`) with an empty body; and once closed, direct callers observe a synchronous `StateError` while `GspHttpHandler` returns `503 Service Unavailable` with `stage == SparqlDiagnosticStage.gspRead`.

### CUJ 5: Hardened GSP Gateway Proxying with Redirect Blocking, Truncation Detection, and Zone-Bound Stage Diagnostics

*   **Given**: A `GspHttpHandler` wrapping `GspHttpClient` as a stateless gateway in front of an internal VPC triplestore on `vm:kernel`, wrapped in request middleware that binds a correlation ID in `Zone.current`.
*   **When**: (a) The upstream endpoint misroutes `PUT /store?default` or `GET /store?default` to `404 Not Found`; (b) an upstream `200 OK` `GET` response with `Content-Length: 8192` drops the TCP socket after `2048` bytes; or (c) an upstream proxy returns `302 Found` to another host.
*   **Then**: In (a), `GspHttpClient` throws `GraphStoreStatusException(404)` and `GspHttpHandler` maps it to `502 Bad Gateway` (distinguishing it from a valid absent named-graph `404` on `get`/`head`/`delete`) while invoking `onDiagnostic` synchronously inside the caller's `Zone` with `elapsed > Duration.zero`; in (b), `GspHttpClient` detects the `Content-Length` shortfall at EOF and throws `GraphStoreTransportException` (`502` on the gateway) instead of returning a truncated RDF graph; and in (c), `followRedirects = false` blocks the redirect and surfaces `GraphStoreStatusException(302, location: ...)` (`502` on the gateway).

--------------------------------------------------------------------------------

## Technical Plan

### 1. Eight-Barrel Package Topology, Dependency DAG, and Neutral `lib/src/` Layering

`package:sparql` (`0.4.0`) expands from seven to eight tree-shakeable public entry points while eliminating all reverse dependencies from `lib/src/http/`, `lib/src/media/`, and `lib/src/gsp/` onto `lib/src/protocol/`, and keeping `package:sparql/service_description.dart` free of `package:http` and `package:http_parser`.

```mermaid
flowchart TD
    Oxigraph["package:oxigraph 0.2.x (sparql: ^0.4.0)"] --> B_Sparql["package:sparql/sparql.dart"]
    Oxigraph --> B_ProtoServer["package:sparql/protocol_server.dart"]

    B_SvcDesc["package:sparql/service_description.dart"] --> SrcSvcDesc["src/service_description/ (vocab + builder)"]
    B_ResultsJson["package:sparql/results_json.dart"] --> SrcResultsJson["src/results_json/ (.srj codec)"]
    B_Sparql --> SrcBaseEx["src/sparql_base_exception.dart"]
    B_Sparql --> SrcEngineEx["src/sparql_engine_exception.dart"]
    B_Sparql --> SrcGspContracts["src/gsp/ (GraphStore, GspGraphTarget, GraphStoreException)"]
    B_Sparql --> SrcProtoContracts["src/protocol/ (Executors, Dataset, Result, SparqlProtocolException)"]

    B_Gsp["package:sparql/gsp.dart"] --> SrcGspStore["src/gsp/in_memory_graph_store.dart"]
    B_Gsp --> SrcGspContracts

    B_GspClient["package:sparql/gsp_client.dart"] --> SrcGspClient["src/gsp/client/gsp_http_client.dart"]
    B_GspServer["package:sparql/gsp_server.dart"] --> SrcGspServer["src/gsp/server/gsp_http_handler.dart"]
    B_GspServer --> SrcGspStore
    B_GspServer --> SrcEngineEx

    B_ProtoClient["package:sparql/protocol_client.dart"] --> SrcProtoClient["src/protocol/ (Query & Update HTTP Clients)"]
    B_ProtoServer --> SrcProtoServer["src/protocol/server/sparql_http_handler.dart"]
    B_ProtoServer --> SrcEngineEx

    SrcSvcDesc --> SrcIriUtils["src/sparql_iri_utils.dart (transport-free IRI & RDF version helpers)"]
    SrcGspStore --> SrcIriUtils
    SrcMedia["src/media/ (RdfGraphMediaCodec, BoundedGraph, Negotiation)"] --> SrcIriUtils
    SrcProtoContracts --> SrcIriUtils
    SrcHttp["src/http/ (HttpAbortableOperation, Diagnostic & Server Framing)"] --> SrcIriUtils

    SrcGspClient --> SrcHttp
    SrcProtoClient --> SrcHttp
    SrcGspServer --> SrcHttp
    SrcProtoServer --> SrcHttp

    SrcGspClient --> SrcMedia
    SrcGspServer --> SrcMedia
    SrcProtoClient --> SrcMedia
    SrcProtoServer --> SrcMedia
    SrcProtoClient --> SrcResultsJson
    SrcProtoServer --> SrcResultsJson

    SrcGspContracts --> SrcBaseEx
    SrcProtoContracts --> SrcBaseEx
    SrcEngineEx --> SrcBaseEx
    SrcHttp --> SrcBaseEx
    SrcHttp --> SrcEngineEx
```

#### Neutral Base, Transport-Free IRI/Version, and HTTP Infrastructure Extraction

1.  **Transport-Free Exception Root ([sparql_base_exception.dart](../../packages/sparql/lib/src/sparql_base_exception.dart)) & Engine Exceptions ([sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart)):** `sparql_base_exception.dart` imports only `dart:core` and `package:rdf_dart/rdf_dart.dart` (`show formatDiagnosticExcerpt`) and hosts `abstract interface class SparqlException`, `stripUrlQueryAndFragment(String)`, `stripQueriesFromEmbeddedHttpUrls(String)`, `formatRedactedLocationHeader(String?)`, `sanitizeInboundRetryAfterField(String?)`, `isValidRfc9110Token(String)` (`1*tchar`), and `sanitizeInboundAllowHeader(String?)`—keeping `sparql.dart`, `gsp.dart`, `sparql_engine_exception.dart`, `gsp_exception.dart`, and `sparql_exception.dart` free of `lib/src/http/` and `package:http`. `sparql_engine_exception.dart` relocates from `lib/src/protocol/` to `lib/src/` (retaining its `sparql_engine_exception` library stem for `{@canonicalFor}` continuity) so both `SparqlHttpHandler` and `GspHttpHandler` map local storage/engine exceptions without `src/gsp/` or `src/http/` importing `src/protocol/`.
2.  **Transport-Free IRI & RDF Version Helpers ([sparql_iri_utils.dart](../../packages/sparql/lib/src/sparql_iri_utils.dart)):** Extracts `validateHttpEndpointBase`, `containsDotSegment`, `extractUriPathFromValidatedUri`, and `stripUriUserInfoQueryAndFragment` from `http_transport_utils.dart`, lifts `tryParseRdfVersionLabel` and `rdfTermProfile` from `sparql_result.dart`, and adds `validateMintBaseIri`—importing only `dart:core`, `package:iri`, and `package:rdf_dart` so `service_description.dart`, `gsp.dart`, and `src/media/` carry zero `package:http` or `http_parser` coupling.
3.  **Callback-Parameterized `HttpAbortableOperation` ([http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart)):** Replaces `SparqlAbortableOperation` with `HttpAbortableOperation` parameterized by typed exception factories (`onTimeout`, `onTransport`, `onQuota`), adds one shared `readVerified200Body` method (accepting `CaseInsensitiveMap<String> responseHeaders` and an `onFormat` callback) for `200 OK` body reading and non-browser `Content-Length` EOF/overrun verification, re-exports `sparql_base_exception.dart` / `sparql_iri_utils.dart` helpers, and centralizes `freezeValidatedHttpHeaders` and `hasNonIdentityContentEncoding` across HTTP clients and handlers.
4.  **Protocol-Neutral Server Diagnostics & Shared Framing ([sparql_server_diagnostic.dart](../../packages/sparql/lib/src/http/sparql_server_diagnostic.dart), [server_framing_utils.dart](../../packages/sparql/lib/src/http/server_framing_utils.dart)):** `sparql_server_diagnostic.dart` hosts `SparqlDiagnosticStage` and `SparqlServerDiagnostic`. `server_framing_utils.dart` shares single-pass header folding (`foldServerRequestHeaders`, rejecting duplicate `Content-Length` and `Content-Type` headers while comma-joining multiple `Content-Encoding` and `Accept` headers), timed bounded stream reading (`readServerRequestStreamBounded` + `ServerStreamTimeoutException`), allowlist RDF syntax coordinate formatting (`formatRedactedRdfSyntaxError`), `sparqlEngineExceptionStatusCode`, and observer-isolated `emitServerDiagnostic`. Both server handlers enforce the same two-stage per-request `requestTimeout` split: **inbound stream read/probe** (handler-owned stream buffering under `requestTimeout`) followed by **executor/store dispatch** (passing the remaining deadline budget to `Sparql*Executor` or `GraphStore`).

#### Barrel Matrix & Single-Owner `{@canonicalFor}` Assignments

Because [dartdoc_options.yaml](../../packages/sparql/dartdoc_options.yaml) promotes `missing-from-search-index`, `unresolved-doc-reference`, and `orphaned-file` to fatal errors (and `dart analyze --fatal-infos` flags any unreferenced `import` with `unused_import`), every public symbol across all eight barrels has one `{@canonicalFor}` owner—barrels only `import` files whose symbols appear in `[...]` brackets inside their `///` library doc comment (using `export`-only directives for re-exported non-canonical symbols), and leaf files use inline code backticks for unimported cross-layer types:

| Public Barrel | Exported Capabilities | Excluded Symbols (Dead-Code Eliminated on Web) | `{@canonicalFor}` Ownership |
| :--- | :--- | :--- | :--- |
| `package:sparql/sparql.dart` | Pure contracts (`GraphStore`, `SparqlQueryExecutor`, `SparqlUpdateExecutor`), targets/datasets, result models, `encodeSparqlTerm`, and all three exception hierarchies (including `GraphStoreTimeoutException`). | `package:http`, `InMemoryGraphStore`, `InMemoryDataset`, HTTP clients/handlers, RDF/`.srj` codecs, `service_description.dart`. | `sparql_base_exception.SparqlException`, `GraphStore*`, `Gsp*Target`, `Sparql*Dataset`, `SparqlEngine*`, `SparqlProtocol*`, `Sparql*Executor`, `Sparql*Result*`, `encodeSparqlTerm`. |
| `package:sparql/results_json.dart` | `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, `sparqlJsonResults`, result models. | `package:http`, HTTP clients/handlers, `GraphStore`, RDF graph codecs, `service_description.dart`. | `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, `sparqlJsonResults`. |
| `package:sparql/service_description.dart` *(New)* | `SdIris`, `Sd`, `W3cFormatIris`, `W3cFormats`, `SparqlVersionIris`, `SparqlVersions`, `W3cEntailmentRegimeIris`, `W3cEntailmentRegimes`, `Owl2ProfileIris`, `Owl2Profiles`, `buildSparqlServiceDescription`. | `package:http`, `http_parser`, HTTP clients/handlers, `.srj` codecs, `TurtleDecoder`/`Encoder`, `NTriplesDecoder`/`Encoder`, `InMemoryDataset`. | All 10 vocabulary catalog classes and `buildSparqlServiceDescription`. |
| `package:sparql/gsp.dart` | `InMemoryGraphStore` + GSP contracts and `GraphStoreException` subtypes (including `GraphStoreTimeoutException`). | `package:http`, HTTP clients/handlers, RDF/`.srj` codecs, `service_description.dart`. | `InMemoryGraphStore`. |
| `package:sparql/gsp_client.dart` | `GspHttpClient`, `GspAddressingMode`, `RdfGraphMediaCodec`, GSP contracts, `GraphStoreException` subtypes (including `GraphStoreTimeoutException`). | Server handlers, `InMemoryGraphStore`, `InMemoryDataset`, `.srj` codecs, `service_description.dart`. | `GspHttpClient`, `GspAddressingMode`, `RdfGraphMediaCodec`. |
| `package:sparql/gsp_server.dart` | `GspHttpHandler`, `GspResponse`, `SparqlHttpResponse`, `SparqlServerDiagnostic`, `SparqlDiagnosticStage`, `InMemoryGraphStore`, `RdfGraphMediaCodec`, GSP contracts, `GraphStoreException` subtypes, and `SparqlEngineException` (+ 6 subtypes). | HTTP clients, `SparqlHttpHandler`, `.srj` codecs, `service_description.dart`. | `GspHttpHandler`, `GspResponse`. *(Re-exports `SparqlServerDiagnostic`, `SparqlDiagnosticStage`, and `SparqlEngineException` without duplicate `@canonicalFor`.)* |
| `package:sparql/protocol_client.dart` | `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `SparqlQueryTransportMode` (with `queryDirect`), `SparqlUpdateTransportMode`, `RdfGraphMediaCodec`, `.srj` codec, query/update contracts, `SparqlProtocolException` subtypes. | Server handlers, `InMemoryGraphStore`, `InMemoryDataset`, `service_description.dart`, RDF graph decoders when `graphCodecs: const []`. | `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `sparql_transport_mode.SparqlQueryTransportMode`, `sparql_transport_mode.SparqlUpdateTransportMode`. |
| `package:sparql/protocol_server.dart` | `SparqlHttpHandler`, `SparqlHttpResponse`, `SparqlServerDiagnostic`, `SparqlDiagnosticStage`, `RdfGraphMediaCodec`, `.srj` encoder, query/update contracts, `SparqlEngineException` & `SparqlProtocolException` subtypes. | HTTP clients, `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset`, inbound decoders (`SparqlJsonResultsDecoder`, `TurtleDecoder`, `NTriplesDecoder`), `service_description.dart`, and RDF graph encoders when `graphCodecs: const []`. | `SparqlHttpHandler`, `SparqlHttpResponse`, `sparql_server_diagnostic.SparqlServerDiagnostic`, `sparql_server_diagnostic.SparqlDiagnosticStage`. |

--------------------------------------------------------------------------------

### 2. Frozen `GraphStore` `0.4.0` Contract, Synchronous Preconditions, and Exception Redaction

#### `GraphHeadInfo` and `GraphStore` Signatures

```dart
final class GraphHeadInfo {
  /// Minimum W3C RDF version profile required by the target graph, or `null`
  /// when the backing store or remote HTTP `HEAD` response confirms graph
  /// existence without pre-indexed or explicit `version=` profile metadata.
  final RdfVersionProfile? minimumProfile;

  const GraphHeadInfo({this.minimumProfile});
}

abstract interface class GraphStore {
  Future<Graph?> get(GspGraphTarget target, {Duration? timeout});
  Future<GraphHeadInfo?> head(GspGraphTarget target, {Duration? timeout});
  Future<GraphWriteOutcome> put(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  });
  Future<GraphWriteOutcome> merge(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  });
  Future<Iri> create(Graph graph, {Iri? baseIri, Duration? timeout});
  Future<GraphDeleteOutcome> delete(GspGraphTarget target, {Duration? timeout});
  Future<void> close();
}
```

*   **Nullable `GraphHeadInfo.minimumProfile` semantics:**
    *   `InMemoryGraphStore.head` continues returning `GraphHeadInfo(minimumProfile: graph.minimumProfile)` in `O(1)` (`RdfVersionProfile.rdf11` on empty graphs).
    *   Cycle 2's RocksDB `OxigraphStore.head` will return `const GraphHeadInfo()` (`minimumProfile: null`) in a single `O(log N)` prefix probe without scanning quads.
    *   `GspHttpClient.head` returns `GraphHeadInfo(minimumProfile: pinnedVersion)`, preserving explicit `version=1.1`, `version=1.2-basic`, or `version=1.2` parameters from response `Content-Type` headers while returning `null` without synthesizing `RdfVersionProfile.rdf11` when an upstream server omits `version=` on `HEAD`.
    *   In `negotiateOutboundCodec(String? acceptHeader, List<RdfGraphMediaCodec> codecs, RdfVersionProfile? minimumProfile)`, a `null` `minimumProfile` treats all candidate profiles (`rdf11`, `rdf12Basic`, `rdf12`) as eligible during `Accept` scoring and emits `; version=<label>` on the negotiated `Content-Type` header only when the winning `Accept` media range pinned `version=`.
*   **Per-call `baseIri` on `GraphStore.create` and Credential-Free Mint Validation (`validateMintBaseIri`):**
    *   When `baseIri` is provided to `InMemoryGraphStore.create` (and Cycle 2's `OxigraphStore.create`), it overrides the store-level `baseIri` for that minting operation; when `null`, the store falls back to its configured `baseIri` (defaulting to `https://sparql.invalid/.well-known/genid` on `InMemoryGraphStore`).
    *   `InMemoryGraphStore` (constructor and `create`) and `GspHttpClient.create` validate any non-null `baseIri` synchronously via `validateMintBaseIri` in `sparql_iri_utils.dart`—requiring an absolute IRI without `userInfo`, `?query`, or `#fragment` for which `baseIri.toUriString()` succeeds without throwing `UnsupportedError`, and throwing `ArgumentError` otherwise. Over HTTP GSP §5.5, `GspHttpClient.create` always sends `POST <storeUri>` because URI minting belongs to the remote server.
*   **Synchronous Precondition Invariant (Non-`async` Outer Wrappers):**
    *   Every public operation on `InMemoryGraphStore` and `GspHttpClient` is implemented as a non-`async` outer method that checks closed state (`StateError`), `timeout != null && timeout <= Duration.zero` (`RangeError`), per-call `headers` RFC 9110 validity (`ArgumentError` on `GspHttpClient`), `graph.isEmpty` and `baseIri` validity on `create` (`ArgumentError`), and Direct-mode target routability (`ArgumentError` on `GspHttpClient`) synchronously before delegating to an internal worker.

#### `GraphStoreException` & `SparqlProtocolException` Constructor-Level Redaction and Parity

1.  **Constructor-Level URL Query & Credential Stripping:**
    *   Both `GraphStoreException` and `SparqlProtocolException` base constructors sanitize `target` via `formatDiagnosticExcerpt(stripUrlQueryAndFragment(target), maxCodeUnits: 512)` so Indirect GSP URLs (`?graph=...`) and API-key query parameters (`?apikey=...`) are stripped even when an exception subclass is instantiated directly.
    *   `causeMessage` and `responseExcerpt` fields across all subtypes of `GraphStoreException` and `SparqlProtocolException` apply `stripQueriesFromEmbeddedHttpUrls` prior to `formatDiagnosticExcerpt`.
2.  **`GraphStoreTimeoutException` ([gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart)):**
    *   Mirrors `SparqlTimeoutException` with constructor parameters `{required this.method, required this.timeout, required super.target, required String cause}` initializing sanitized `final String causeMessage;` and message format `'GSP request timed out after ${timeout.inMilliseconds}ms for $method $redactedTarget: $causeMessage'`. Re-exported across `sparql.dart`, `gsp.dart`, `gsp_client.dart`, and `gsp_server.dart`.
3.  **`GraphStoreStatusException`, `SparqlStatusException`, and `GraphStoreFormatException` Parity:**
    *   Both `GraphStoreStatusException` and `SparqlStatusException` sanitize optional `String? location` (`formatRedactedLocationHeader`, trimming whitespace, stripping `?query` and `#fragment` on both absolute and relative `/store?token=...` redirects, and normalizing empty post-strip values to `null`), `String? retryAfter` (`sanitizeInboundRetryAfterField`, trimming whitespace, normalizing empty strings to `null`, and applying `stripQueriesFromEmbeddedHttpUrls` + `formatDiagnosticExcerpt`), and `String? allow` (`sanitizeInboundAllowHeader`) inside their constructors, appending `' (Location: $location)'`, `' (Retry-After: $retryAfter)'`, and `' (Allow: $allow)'` to `message` only when the corresponding sanitized field is non-null.
    *   `GraphStoreFormatException` adds optional `String responseBody = ''` (`final String responseExcerpt;`), matching `SparqlFormatException`.

--------------------------------------------------------------------------------

### 3. RDF Graph Memory & Depth Quotas (`BoundedGraph`, `maxGraphTriples`, and `256` Nesting Depth)

Inbound RDF graph decoding across `GspHttpHandler`, `multipart_decoder.dart`, `GspHttpClient`, and `SparqlQueryHttpClient` (`CONSTRUCT`, `DESCRIBE`, and graph-returning `query()`) is bounded on both memory axes without altering `package:rdf_dart`:

1.  **Horizontal Triple-Expansion Bound & In-Place Profile Enforcement (`BoundedGraph` + `maxGraphTriples = 1,000,000`):**
    *   [bounded_graph.dart](../../packages/sparql/lib/src/media/bounded_graph.dart) defines `defaultMaxGraphTriples = 1000000`, `final class GraphTripleQuotaExceededException implements Exception { final int maxAllowed; final int observed; ... }`, and `final class BoundedGraph implements Graph` with constructor `BoundedGraph({required this.maxTriples, this.maxProfile})` (`maxTriples > 0`, `RangeError.value` otherwise) and mutable `RdfVersionProfile? maxProfile`.
    *   `BoundedGraph` wraps a backing `InMemoryGraph` by composition, routing `addAll` through `add`, throwing `UnsupportedError` on `mergeFrom` (unused by decoders), delegating all read methods plus `remove`, `removeMatching`, `clear`, and `asUnmodifiable` to the backing `InMemoryGraph`, and exposing `InMemoryGraph takeInner()`. Inside `add(Triple triple)`: if `maxProfile != null` and `rdfTermProfile(triple.object).index > maxProfile!.index`, `add` throws a PII-free `FormatException` before insertion; if the triple is already present in the backing `InMemoryGraph`, `add` returns `false` without charging the quota; otherwise, if `length >= maxTriples`, `BoundedGraph` throws `GraphTripleQuotaExceededException(maxAllowed: maxTriples, observed: maxTriples + 1)` during parsing before allocating additional index nodes. `BoundedGraph` is strictly a parse-time staging adapter: `GspHttpHandler` and `decodeMultipartBytes` unwrap `bounded.takeInner()` before invoking `GraphStore`, and `GspHttpClient` / `SparqlQueryHttpClient` return `UnmodifiableGraphView(bounded.takeInner())`.
    *   In `decodeMultipartBytes` (`multipart_decoder.dart`), all parts of a `POST multipart/form-data` upload decode directly into one shared `BoundedGraph(maxTriples: maxGraphTriples)` instance (updating `stagedGraph.maxProfile = partPinnedVersion` prior to decoding each part), enforcing cumulative `maxGraphTriples` and per-part `version=` bounds with zero temporary `InMemoryGraph` allocations and exact cross-part duplicate deduplication.
    *   Overflow mapping: `GspHttpHandler` maps `GraphTripleQuotaExceededException` to `413 Content Too Large`; `GspHttpClient` maps it to `GraphStoreQuotaException(limitName: 'maxGraphTriples', maxAllowed: ..., observed: ..., target: ...)`; and `SparqlQueryHttpClient` maps it to `SparqlQuotaException(limitName: 'maxGraphTriples', maxAllowed: ..., observed: ..., target: ...)`.
2.  **Vertical Container & `TripleTerm` Depth Alignment (`256`):**
    *   `RdfGraphMediaCodec` defines `static const int defaultMaxNestingDepth = 256;` and passes `maxNestingDepth: 256` to `TurtleDecoder` and `maxTripleTermDepth: 256` to `NTriplesDecoder`, aligning inbound Turtle container and RDF 1.2 `TripleTerm` nesting depth with `SparqlJsonResultsCodec.defaultMaxTripleTermDepth` (`256`) so GSP-ingested graphs always serialize over `.srj` without `500` depth errors.

--------------------------------------------------------------------------------

### 4. `GspHttpClient` & `GspHttpHandler` Hardening (+ `SparqlQueryHttpClient` `200 OK` EOF Parity)

#### `GspHttpClient` Transport, Credential Separation, Deadline, Drain, and Truncation Semantics

*   **Root `storeBaseIri` Separation ([gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart)) & Client Surface:**
    *   `ValidatedStoreEndpoint` separates wire `storeUri` from credential-free `storeBaseIri = stripUriUserInfoQueryAndFragment(storeIri)` (matching `ValidatedProtocolEndpoint.endpointBaseIri` in [sparql_protocol_coding.dart](../../packages/sparql/lib/src/protocol/sparql_protocol_coding.dart)), deriving `storePrefix` from `storeBaseIri`, preserving wire `storeUri` authority credentials on Direct requests via `endpoint.storeUri.replace(path: uri.path)`, and using `storeBaseIri` for `GspHttpClient.get(defaultGraph)` `baseIri` and `GspHttpClient.create` relative `201 Location` resolution (rejecting `resolved.hasUserInfo || resolved == storeBaseIri`).
    *   `GspHttpClient` adds `this.maxGraphTriples = defaultMaxGraphTriples` (`> 0`, `RangeError`), `this.requestTimeout` (`> Duration.zero` when non-null, `RangeError`), and public unmodifiable `final Map<String, String> defaultHeaders` validated via `freezeValidatedHttpHeaders` in [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart).
    *   `get`, `head`, `put`, `merge`, and `delete` accept `{Duration? timeout, Map<String, String>? headers}`; `create` accepts `{Iri? baseIri, Duration? timeout, Map<String, String>? headers}`. Protocol-owned `Accept` and `Content-Type` headers override caller headers.
*   **Redirect Blocking, Default-Graph `404` Enforcement, Bounded Keep-Alive Draining, and Shared `readVerified200Body`:**
    *   Every outbound request executes through `HttpAbortableOperation` (`followRedirects = false`), with one shared status-error helper across all six operations populating `location` (`3XX`), `retryAfter` (`429`/`503`), `allow` (`405`), and `1,024`-byte `responseBody` excerpts on `GraphStoreStatusException`.
    *   On `get`, `head`, and `delete`, `404 Not Found` returns `null` / `GraphDeleteOutcome.notFound` only when `target is GspNamedGraphTarget`; when `target is GspDefaultGraphTarget`, `404` throws `GraphStoreStatusException(statusCode: 404, ...)` (upholding `GraphStore`'s non-nullable default-graph invariant and enabling `502` gateway detection).
    *   Non-body confirmation responses (`200`/`201`/`202`/`204` on `head`, `put`, `merge`, `create` after `201 Location` validation, and `delete`, plus `404` on `GspNamedGraphTarget` `get`/`head`/`delete`) drain up to `4,096` bytes via `op.readStream(..., maxBytes: 4096, throwOnOverflow: false)` to preserve HTTP/1.1 keep-alive socket reuse. In `GspHttpClient`, header-level `200 OK` `Content-Type` / `Content-Length` rejections and `201 Location` rejections cancel `response.stream` immediately (`responseBody: ''`) so unclosed streams do not stall when no timeout is set (whereas `SparqlQueryHttpClient` preserves its `0.3.0` `<= 1,024`-byte `responseExcerpt` on `200 OK` `Content-Type` rejections prior to invoking `readVerified200Body`), and body-level UTF-8, RDF syntax, and `version=` failures attach up to `1,024` buffered bytes as `responseExcerpt`.
    *   **Shared `200 OK` Body Completeness (`HttpAbortableOperation.readVerified200Body`):** Used by `GspHttpClient.get` and all three `SparqlQueryHttpClient` `200 OK` read paths (accepting `CaseInsensitiveMap<String> responseHeaders`). Immediately cancels/discards `stream` before throwing on header-level `ContentLengthExceedsLimit` (`onQuota`) or `ContentLengthMalformed` (`onFormat`), and enforces `maxResponseBytes` stream caps across all runtimes. When `!const bool.fromEnvironment('dart.library.js_interop')` and `Content-Length` is present (`ContentLengthOk(:final length)`) and `Content-Encoding` is absent or case-insensitively equal to `'identity'`, `readVerified200Body` reads with `maxBytes: length` (mapping byte overruns via `onFormat` to `*FormatException` rather than `*QuotaException`) and verifies `bytes.length == length` at EOF (`bytes.length < length` throws `*TransportException`). On Web (`dart.library.js_interop`), WHATWG `fetch()` validates wire framing natively prior to transparent decompression even when CORS hides `Content-Encoding`.

#### `GspHttpHandler` Validation Precedence, Allowlist PII Redaction, and Proxy Error Mapping

*   **Constructor Additions:** `this.maxGraphTriples = defaultMaxGraphTriples` (`> 0`, `RangeError`), `this.requestTimeout` (`> Duration.zero` when non-null, `RangeError`), and `this.onDiagnostic` (`void Function(SparqlServerDiagnostic)?`).
*   **Deterministic Request Validation Sequence:**
    1.  **Route Match (`404`, Silent, Untouched Stream):** If the request path matches neither the store root path nor a non-empty Direct child path under the store prefix, return `404` immediately without listening to `body` or invoking `onDiagnostic`.
    2.  **GSP §5.1 Method Precedence & Raw-URI Bare-Root Check (`405`, `wireValidation`):** Start the request `Stopwatch`. Compute `rawUri = requestUri.toString()` and `isBareStoreRoot = isExactStoreRoot && !rawUri.contains('?')`. Unsupported HTTP methods return `405` (`Allow: POST` when `isBareStoreRoot`, else `Allow: GET, HEAD, PUT, POST, DELETE`, preserving `PATCH /store#frag -> 405 Allow: POST`). Supported GSP methods proceed to Step 3 before checking `isBareStoreRoot && method != 'POST' -> 405 Allow: POST`, so `GET /store?`, `POST /store?`, `GET /store#`, and `POST /store#` return `400` rather than `405` or `201`.
    3.  **Raw `#fragment` / Trailing `?` / Target Resolution & Single-Pass Header Fold (`400`, `wireValidation`):** Reject `rawUri.contains('#')` (`400`), trailing empty `?` (`400`), any `?` query delimiter on Direct paths (`400`), invalid Direct or Indirect graph targets (`400`, resolving `payloadBaseIri` to credential-free `_endpoint.storeBaseIri` for bare-root `POST` and `GspDefaultGraphTarget`), and duplicate `Content-Length` or `Content-Type` headers (`400` via `foldServerRequestHeaders`).
    4.  **`GET` / `HEAD` / `DELETE` Framing & `0`-Byte Inbound Stream Probe:** Enforce `Content-Length` absent or `0` (`400` at `wireValidation`); on `GET` and `HEAD`, pre-screen `Accept` syntax (`400` on `AcceptMalformed` at `wireValidation`); then probe `body` with `readServerRequestStreamBounded(body, maxBytes: 0, ...)` (`503` on `ServerStreamTimeoutException`, `400` with `cause: null` on `ByteBudgetExceededException` or non-timeout stream errors, all at `stage: inboundStream`).
    5.  **`PUT` / `POST` Framing, `Content-Encoding` Rejection, Exact `Content-Length`, Bounded Decode, and Allowlist Coordinate Diagnostics:**
        *   Reject non-identity `Content-Encoding` (`hasNonIdentityContentEncoding(contentEncoding) -> 415 Unsupported Media Type`), validate `Content-Length` (`400` malformed, `413` `> maxPayloadBytes`), and validate `Content-Type` (`400` malformed or invalid multipart boundary; `415` unsupported media type, missing `Content-Type` on `PUT`, or `multipart/form-data` on `PUT`; `POST` with missing `Content-Type` defers `415` vs. `204` until body length is verified) at `stage: wireValidation` (`cause: null`).
        *   Read `body` up to `expectedLength ?? maxPayloadBytes` (`503` on timeout, `413` / `400` on byte overrun, and `400` with `cause: null` on non-timeout stream errors, all at `stage: inboundStream`).
        *   Verify `expectedLength != null && bytes.length != expectedLength -> 400` (`stage: inboundStream`, `cause: null`) **before** any `bytes.isEmpty -> 204` branch (`POST`) or empty-graph `PUT` decode, eliminating erroneous `204 No Content` truncation overwrites.
        *   Decode UTF-8 and RDF triples (single-part or `multipart/form-data`) into `BoundedGraph(maxTriples: maxGraphTriples, maxProfile: pinnedVersion)` and unwrap `takeInner()` (`413` on `GraphTripleQuotaExceededException`, `400`/`413`/`415` on multipart framing/quota rejections, and `400` on UTF-8 or RDF `FormatException`s—all at `stage: wireValidation` with `cause: null`). RDF `FormatException`s pass `formatRedactedRdfSyntaxError(e)` to `onDiagnostic`, extracting only numeric `(line L, column C, offset O)` or `(at offset O)` coordinates onto `'Invalid RDF payload syntax ...'` so zero uploaded tokens or literals enter server logs.
    6.  **Store Dispatch & Disjoint Exception Mapping (`gspRead`, `gspWrite`, `gspDelete`):**
        *   Compute remaining `requestTimeout` budget (`503` if already `<= Duration.zero` at the target `gsp*` stage) and invoke `store.get` / `head` (`stage: gspRead`), `store.put` / `merge` / `create(..., baseIri: _endpoint.storeBaseIri)` (`stage: gspWrite`), or `store.delete` (`stage: gspDelete`) with `timeout: remainingTimeout` (post-read `406 Not Acceptable` emits `stage: gspRead`).
        *   On `create`, verify `mintedIri.isAbsoluteIri && !mintedIri.hasUserInfo && mintedIri != _endpoint.storeBaseIri` and guard `mintedIri.toUriString()` against `UnsupportedError` (`500` at `stage: gspWrite` via `onDiagnostic` if violated).
        *   Absent named-graph `null` returns on `get`/`head` (`404` with `Vary: Accept`) and `GraphDeleteOutcome.notFound` on `delete` (`404`) are normal GSP outcomes and do not trigger `onDiagnostic`.
        *   Exceptions thrown by `store` map across all HTTP methods via shared `sparqlEngineExceptionStatusCode` (`SparqlSyntaxException` / `SparqlDatasetConflictException -> 400`; `SparqlEngineTimeoutException` or closed-store `StateError -> 503`; other `SparqlEngineException` subtypes `-> 500`) and gateway `GraphStoreException` mapping (`GraphStoreTimeoutException -> 504`; `GraphStoreStatusException`: `400 -> 400`, `429`/`503 -> 503` forwarding sanitized `Retry-After`, `504 -> 504`, all other status codes including upstream `404` on `put`/`merge`/`create`/`?default` `-> 502`; `GraphStoreTransportException` / `GraphStoreFormatException` / `GraphStoreQuotaException -> 502`; any other `Object -> 500`), anchoring `redactedTarget` to canonical `storeIri`.

--------------------------------------------------------------------------------

### 5. RFC 10008 HTTP `QUERY` Method Across `SparqlHttpHandler` and `SparqlQueryHttpClient`

```mermaid
sequenceDiagram
    participant C as SparqlQueryHttpClient (queryDirect)
    participant H as SparqlHttpHandler (/sparql)
    participant Q as SparqlQueryExecutor
    participant U as SparqlUpdateExecutor

    C->>H: QUERY /sparql?default-graph-uri=... (Content-Type: application/sparql-query)
    Note over H: 1. Method allowed (queryExecutor != null)<br/>2. Validate Content-Type (415 on application/sparql-update), Content-Length,<br/>URL dataset IRIs, and Accept BEFORE body read<br/>3. Read exact body bytes & validate UTF-8
    H->>Q: query(sparql, dataset: ..., timeout: remaining)
    Q-->>H: SparqlResultsDocument / SparqlGraphResult
    H-->>C: 200 OK (application/sparql-results+json or RDF graph, Vary: Accept)

    C->>H: QUERY /sparql (Content-Type: application/x-www-form-urlencoded, body: update=DROP+ALL)
    Note over H: Form body contains "update=" on HTTP QUERY -> 400 Bad Request
    H--xU: Never invoked on HTTP QUERY
    H-->>C: 400 Bad Request (empty body)
```

#### Server Method Matrix & Single-Pass Pre-Body URL Screening (`SparqlHttpHandler`)

| Endpoint Configuration | `serviceDescription == null` (Default) | `serviceDescription != null` (Opt-In) |
| :--- | :--- | :--- |
| **Query-Only** (`queryExecutor != null`, `updateExecutor == null`) | Accepts `GET`, `HEAD`, `POST`, `QUERY`<br/>`405 Allow: GET, HEAD, POST, QUERY` | Accepts `GET`, `HEAD`, `POST`, `QUERY`<br/>`405 Allow: GET, HEAD, POST, QUERY` |
| **Unified** (`queryExecutor != null`, `updateExecutor != null`) | Accepts `GET`, `HEAD`, `POST`, `QUERY`<br/>`405 Allow: GET, HEAD, POST, QUERY` | Accepts `GET`, `HEAD`, `POST`, `QUERY`<br/>`405 Allow: GET, HEAD, POST, QUERY` |
| **Update-Only** (`queryExecutor == null`, `updateExecutor != null`) | Accepts `POST`<br/>`405 Allow: POST` | Accepts `GET` and `HEAD` *(strictly when raw URI has no `?` delimiter; any `?`-bearing `GET`/`HEAD` returns `400`, satisfying `:bad_update_get` in W3C `sparql11/protocol/manifest.ttl`)*, plus `POST`<br/>`405 Allow: GET, HEAD, POST` |

*   **Read-Only `QUERY` & Pre-Body Validation Invariants (`SparqlHttpHandler`):**
    *   `QUERY` shares body-framing rules with `POST`: non-identity `Content-Encoding` rejection (`415` at `stage: wireValidation`, `cause: null`), explicit `Content-Type` with UTF-8 charset validation (`415`), `Content-Length <= maxPayloadBytes` (`400`/`413`), bounded inbound stream reading (`503`/`413`/`400` with `cause: null` on client stream errors at `stage: inboundStream`), exact `bodyBytes.length == expectedLength` (`400` at `stage: inboundStream`), and UTF-8 / unpaired-surrogate rejection (`400` at `stage: wireValidation`).
    *   **Single-Pass Pre-Body URL Dataset & `Accept` Screening (`POST` and `QUERY`):** After `Content-Encoding`, `Content-Type`, and `Content-Length` header checks and **before** reading the inbound request stream (avoiding `16 MiB` body reads on invalid URLs or unacceptable media ranges), `SparqlHttpHandler` validates and parses URL parameters into `Iri` lists once (`400` on invalid keys/IRIs, `413` when exceeding `maxDatasetIris`, both at `stage: wireValidation`) and reuses those parsed lists after body decoding:
        *   `DirectQuery`: permits only `default-graph-uri` and `named-graph-uri` on the URL, and pre-screens `Accept` (`400` on malformed syntax and `406` with `Vary: Accept` on unacceptable media ranges, both at `stage: wireValidation`) prior to reading the body.
        *   `DirectUpdate` (`POST` only): permits only `using-graph-uri` and `using-named-graph-uri` on the URL.
        *   `FormUrlEncoded`: forbids `query`, `update`, and `version` on the URL; additionally forbids `using-graph-uri` and `using-named-graph-uri` (and pre-screens `Accept` for `400` and `406` at `stage: wireValidation`) when `method == 'QUERY'` or `updateExecutor == null`, forbids `default-graph-uri` / `named-graph-uri` when `queryExecutor == null`, and runs the same `Accept` pre-screen (`400`/`406` at `stage: wireValidation`) post-body on unified `POST` endpoints once a `query=` form parameter is confirmed.
    *   **Zero Update Execution Over `QUERY`:** Even when `updateExecutor != null`, `method == 'QUERY'` rejects `Content-Type: application/sparql-update` with `415 Unsupported Media Type` and rejects `application/x-www-form-urlencoded` bodies containing `update=` or `using-graph-uri` / `using-named-graph-uri` (or missing `query=`, reporting a `QUERY`-specific diagnostic without mentioning `"update"`) with `400 Bad Request`.
    *   All body-request diagnostic messages interpolate `$method` rather than hardcoding `'POST'`.

#### Client Transport Mode & Exhaustive Encoding (`SparqlQueryHttpClient`)

*   [sparql_transport_mode.dart](../../packages/sparql/lib/src/protocol/sparql_transport_mode.dart) houses `SparqlQueryTransportMode` (`auto`, `get`, `postUrlEncoded`, `postDirect`, `queryDirect`) and `SparqlUpdateTransportMode` (`auto`, `postDirect`, `postUrlEncoded`), re-exported by [protocol_client.dart](../../packages/sparql/lib/protocol_client.dart).
*   `encodeQueryProtocolRequest` and `encodeUpdateProtocolRequest` in [sparql_protocol_coding.dart](../../packages/sparql/lib/src/protocol/sparql_protocol_coding.dart) replace their three boolean mode flags (`isAuto`, `isGet`, `isPostUrlEncoded`) with exhaustive `switch (mode)` statements.
*   Under `SparqlQueryTransportMode.queryDirect`:
    *   `method` is `'QUERY'`.
    *   Static endpoint base query parameters remain verbatim on the URL, joined with any `default-graph-uri` and `named-graph-uri` parameters from `SparqlQueryDataset`.
    *   `Content-Type` is `'application/sparql-query'` (or `'application/sparql-query; version=${version.label}'` when `version != null`), and `bodyBytes` carries the raw UTF-8 query string.
*   `SparqlQueryTransportMode.auto` remains `GET` (`<= 2,048` URL bytes) falling back to `POST` (`application/x-www-form-urlencoded`).
*   `SparqlQueryHttpClient` also adds `this.maxGraphTriples = defaultMaxGraphTriples` (`1,000,000` default, `> 0` `RangeError`) enforced via `BoundedGraph` (unwrapping `UnmodifiableGraphView(bounded.takeInner())`) when decoding `CONSTRUCT`, `DESCRIBE`, and graph-returning `query()` responses.

--------------------------------------------------------------------------------

### 6. W3C SPARQL 1.2 Service Description ([service_description.dart](../../packages/sparql/lib/service_description.dart) & Opt-In `SparqlHttpHandler` Serving)

#### Two-Tier Vocabulary Catalogs ([service_description_vocab.dart](../../packages/sparql/lib/src/service_description/service_description_vocab.dart))

Following `package:rdf_dart`'s two-tier `const String` (`*Iris`) + lazy `static final IriTerm` convention ([iris.dart](../../packages/rdf_dart/lib/src/vocab/iris.dart), [rdf_vocab.dart](../../packages/rdf_dart/lib/src/vocab/rdf_vocab.dart)):

1.  **`SdIris` & `Sd` (`http://www.w3.org/ns/sparql-service-description#`):**
    *   `namespace = 'http://www.w3.org/ns/sparql-service-description#'` (on `SdIris`).
    *   **20 Properties (lowerCamelCase matching local name):** `endpoint`, `feature`, `defaultEntailmentRegime`, `entailmentRegime`, `defaultSupportedEntailmentProfile`, `supportedEntailmentProfile`, `extensionFunction`, `extensionAggregate`, `languageExtension`, `supportedLanguage`, `supportedVersion`, `propertyFeature`, `defaultDataset`, `availableGraphs`, `resultFormat`, `inputFormat`, `defaultGraph`, `namedGraph`, `name`, `graph`.
    *   **11 Classes (with `*Class` suffixes on the 4 names that collide case-insensitively with properties):** `service` (`sd:Service`), `featureClass` (`sd:Feature`), `language` (`sd:Language`), `function` (`sd:Function`), `aggregate` (`sd:Aggregate`), `entailmentRegimeClass` (`sd:EntailmentRegime`), `entailmentProfile` (`sd:EntailmentProfile`), `graphCollection` (`sd:GraphCollection`), `dataset` (`sd:Dataset`), `graphClass` (`sd:Graph`), `namedGraphClass` (`sd:NamedGraph`).
    *   **10 Named Instances (SPARQL 1.0/1.1 + SPARQL 1.2):** `sparql10Query` (`sd:SPARQL10Query`), `sparql11Query` (`sd:SPARQL11Query`), `sparql11Update` (`sd:SPARQL11Update`), `sparqlQuery` (`sd:SPARQLQuery`), `sparqlUpdate` (`sd:SPARQLUpdate`), `dereferencesUris` (`sd:DereferencesURIs`), `unionDefaultGraph` (`sd:UnionDefaultGraph`), `requiresDataset` (`sd:RequiresDataset`), `emptyGraphs` (`sd:EmptyGraphs`), `basicFederatedQuery` (`sd:BasicFederatedQuery`).
2.  **`SparqlVersionIris` & `SparqlVersions` (`http://www.w3.org/ns/sparql#`):**
    *   `namespace = 'http://www.w3.org/ns/sparql#'`, `version10` (`version-1.0`), `version11` (`version-1.1`), `version12Basic` (`version-1.2-basic`), `version12` (`version-1.2`).
3.  **`W3cFormatIris` & `W3cFormats` (`http://www.w3.org/ns/formats/`):**
    *   `namespace = 'http://www.w3.org/ns/formats/'`, ontology terms (`formatClass` -> `Format`, `mediaType` -> `media_type`, `preferredSuffix` -> `preferred_suffix`), and standard RDF/SPARQL format IRIs (`turtle` -> `Turtle`, `nTriples` -> `N-Triples`, `nQuads` -> `N-Quads`, `triG` -> `TriG`, `jsonLd` -> `JSON-LD`, `rdfXml` -> `RDF_XML`, `n3` -> `N3`, `rdfa` -> `RDFa`, `sparqlResultsJson` -> `SPARQL_Results_JSON`, `sparqlResultsXml` -> `SPARQL_Results_XML`, `sparqlResultsCsv` -> `SPARQL_Results_CSV`, `sparqlResultsTsv` -> `SPARQL_Results_TSV`).
4.  **`W3cEntailmentRegimeIris` & `W3cEntailmentRegimes` (`http://www.w3.org/ns/entailment/`):**
    *   `namespace = 'http://www.w3.org/ns/entailment/'`, `simple` (`Simple`), `rdf` (`RDF`), `rdfs` (`RDFS`), `d` (`D`), `owlDirect` (`OWL-Direct`), `owlRdfBased` (`OWL-RDF-Based`), `rif` (`RIF`).
5.  **`Owl2ProfileIris` & `Owl2Profiles` (`http://www.w3.org/ns/owl-profile/`):**
    *   `namespace = 'http://www.w3.org/ns/owl-profile/'`, `el` (`EL`), `ql` (`QL`), `rl` (`RL`), `dl` (`DL`), `full` (`Full`).

#### Flat Service Description Graph Builder ([service_description_builder.dart](../../packages/sparql/lib/src/service_description/service_description_builder.dart))

```dart
Graph buildSparqlServiceDescription({
  required Iri endpointIri,
  RdfSubject? serviceNode,
  Iterable<IriTerm> supportedLanguages = const <IriTerm>[],
  Iterable<IriTerm> supportedVersions = const <IriTerm>[],
  Iterable<IriTerm> features = const <IriTerm>[],
  Iterable<IriTerm> resultFormats = const <IriTerm>[],
  Iterable<IriTerm> inputFormats = const <IriTerm>[],
  Iterable<IriTerm> extensionFunctions = const <IriTerm>[],
  Iterable<IriTerm> extensionAggregates = const <IriTerm>[],
  Iterable<IriTerm> languageExtensions = const <IriTerm>[],
  Iterable<IriTerm> propertyFeatures = const <IriTerm>[],
  IriTerm? defaultEntailmentRegime,
  Iterable<IriTerm> defaultSupportedEntailmentProfiles = const <IriTerm>[],
  Iterable<Triple> additionalTriples = const <Triple>[],
});
```

*   **Validation & Emission Rules:**
    1.  Validates `endpointIri` via `validateHttpEndpointBase(endpointIri, argName: 'endpointIri', allowQuery: false)` in `sparql_iri_utils.dart` and rejects non-empty `userInfo` (`endpointIri.hasUserInfo` -> `ArgumentError`) so authority credentials are not published inside an `sd:endpoint` triple.
    2.  Uses `serviceNode ?? BlankNode()` as the service subject and asserts `(subject, Rdf.type, Sd.service)` and `(subject, Sd.endpoint, IriTerm(endpointIri))`.
    3.  Emits `sd:supportedLanguage`, `sd:supportedVersion`, `sd:feature`, `sd:resultFormat`, `sd:inputFormat`, `sd:languageExtension`, `sd:propertyFeature`, `sd:defaultEntailmentRegime`, and `sd:defaultSupportedEntailmentProfile` triples directly on `subject`.
    4.  For each `fn` in `extensionFunctions`, emits both `(subject, Sd.extensionFunction, fn)` and `(fn, Rdf.type, Sd.function)`; for each `agg` in `extensionAggregates`, emits both `(subject, Sd.extensionAggregate, agg)` and `(agg, Rdf.type, Sd.aggregate)` (satisfying W3C Service Description §5.2 and `:conforms-to-schema` in W3C `sparql11/service-description/manifest.ttl`).
    5.  Inserts `additionalTriples` (allowing callers to attach static `sd:defaultDataset`, `sd:availableGraphs`, `void:triples`, or custom metadata linked to a known `serviceNode`; `sealed class RdfTerm` in `package:rdf_dart` already enforces Unicode scalar validity on all `IriTerm` and `Literal` instances) and returns an `UnmodifiableGraphView`.

#### Opt-In `Graph? serviceDescription` Serving on `SparqlHttpHandler`

*   **Construction Validation & Immutable Snapshot (`SparqlHttpHandler`):**
    *   Adds optional `Graph? serviceDescription` (`null` by default). [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) imports only `Graph` from `package:rdf_dart` (plus `defaultMaxGraphTriples` from [bounded_graph.dart](../../packages/sparql/lib/src/media/bounded_graph.dart)) and checks `'http://www.w3.org/ns/sparql-service-description#endpoint'` internally—maintaining zero dependency on [service_description.dart](../../packages/sparql/lib/service_description.dart).
    *   When `serviceDescription != null`:
        1.  If `graphCodecs.isEmpty`, throws `ArgumentError.value(graphCodecs, 'graphCodecs', 'At least one RdfGraphMediaCodec is required when serviceDescription is provided.')`.
        2.  If `serviceDescription.length > defaultMaxGraphTriples` (`1,000,000`), throws `ArgumentError.value(serviceDescription.length, 'serviceDescription', 'serviceDescription triple count exceeds $defaultMaxGraphTriples.')`.
        3.  Copies `serviceDescription.triples` into a private detached `InMemoryGraph` snapshot (so subsequent caller mutations to the input `Graph` cannot mutate live server responses) and exposes `late final Graph? serviceDescription` as an `UnmodifiableGraphView` over that snapshot.
        4.  Verifies the snapshot contains at least one triple `(_, sd:endpoint, IriTerm(endpointBaseIri))` where `endpointBaseIri = stripUriUserInfoQueryAndFragment(endpointIri)` ([sparql_iri_utils.dart](../../packages/sparql/lib/src/sparql_iri_utils.dart)), throwing `ArgumentError` otherwise (enforcing W3C `sparql11/service-description/manifest.ttl` `:has-endpoint-triple` at construction).
*   **Request Routing on Bare `GET` and `HEAD` (No `?` Query Delimiter on Raw Request URI):**
    *   When `serviceDescription != null` and `method == 'GET' || method == 'HEAD'` and the raw request URI contains no `?` delimiter:
        1.  Verify `Content-Length` is absent or `0` (`400` at `stage: wireValidation` otherwise).
        2.  Negotiate `acceptHeader` against `graphCodecs` and the snapshot's `minimumProfile` via `negotiateOutboundCodec` (`400` on `AcceptMalformed`, `406` with `Vary: Accept` on `AcceptNotAcceptable`, both at `stage: serviceDescription`).
        3.  Run the `0`-byte inbound stream probe (`readServerRequestStreamBounded(body, maxBytes: 0, ...)`, returning `503` on timeout or `400` with `cause: null` on unexpected body bytes or stream errors at `stage: inboundStream`).
        4.  Return `200 OK` with `{'content-type': contentTypeHeader, 'vary': 'Accept'}` and `body: method == 'HEAD' ? const Stream<List<int>>.empty() : codec.encodeUtf8Stream(snapshot)`.
    *   **Parameterized `GET` and `HEAD` Edge Cases (Raw Request URI Contains `?`):**
        *   `GET /sparql?` (trailing empty `?`) returns `400 Bad Request` (`stage: wireValidation`).
        *   `GET /sparql?default-graph-uri=...` (missing `query=`) returns `400 Bad Request` (`stage: wireValidation`).
        *   On an update-only endpoint (`queryExecutor == null`, `serviceDescription != null`), *any* `GET` or `HEAD` request containing `?`—including `GET /update?update=...` (`:bad_update_get` in W3C `sparql11/protocol/manifest.ttl`), `GET /update?query=ASK%20%7B%7D`, and `HEAD /update?query=ASK%20%7B%7D`—immediately returns `400 Bad Request` (`stage: wireValidation`) before parameterized query parsing.

--------------------------------------------------------------------------------

### 7. Structured Server Diagnostics (`elapsed`, `stage`, Caller-`Zone` Guarantee) & `405` `Allow` Capture

```dart
/// Processing lifecycle stage at which a `SparqlHttpHandler` or
/// `GspHttpHandler` request produced a diagnostic `4xx` or `5xx` response.
enum SparqlDiagnosticStage {
  /// Pre-dispatch HTTP method, URI, header, parameter, media-type, or payload
  /// syntax/quota validation.
  wireValidation,

  /// Handler-owned inbound request body stream reading, timeout, or `0`-byte
  /// probing.
  inboundStream,

  /// Bare `GET`/`HEAD` W3C Service Description `Accept` negotiation.
  serviceDescription,

  /// SPARQL Query dispatch, deadline check, or outbound query result framing.
  query,

  /// SPARQL Update dispatch or deadline check.
  update,

  /// GSP `get` or `head` store dispatch, deadline check, or outbound `Accept`
  /// negotiation.
  gspRead,

  /// GSP `put`, `merge`, or `create` store dispatch, deadline check, or minted
  /// IRI validation.
  gspWrite,

  /// GSP `delete` store dispatch or deadline check.
  gspDelete,
}

final class SparqlServerDiagnostic {
  final int statusCode;
  final String method;
  final String redactedTarget;
  final SparqlDiagnosticStage stage;
  final Duration elapsed;
  final String message;
  final Object? cause;

  SparqlServerDiagnostic({
    required this.statusCode,
    required String method,
    required String redactedTarget,
    required this.stage,
    required this.elapsed,
    required String message,
    this.cause,
  });
}
```

*   **Unconditional `Stopwatch`, Deterministic Stage Assignment, & Caller-`Zone` Invocation Contract:** Both `SparqlHttpHandler.handle` and `GspHttpHandler.handle` start a `Stopwatch` immediately after passing the `404` path-match gate, populating `elapsed: stopwatch.elapsed` on every `SparqlServerDiagnostic` and formatting `toString()` as `'SparqlServerDiagnostic($statusCode $method $redactedTarget [${stage.name}, ${elapsed.inMicroseconds}us]: $message)'`. All pre-stream wire checks (including pre-dispatch query `Accept` `400`/`406` rejections and non-identity `Content-Encoding` `415` rejections) and post-stream pre-dispatch payload/UTF-8/surrogate/form/multipart/RDF/`version=`/`maxGraphTriples` (`413`) validations emit `wireValidation` (`cause: null`); stream timeouts (`503`), stream errors (`400`), byte overruns (`400`/`413`), and `Content-Length` shortfalls (`400`) emit `inboundStream` (`cause: null`); bare `GET`/`HEAD` Service Description `Accept` failures emit `serviceDescription`; and pre-dispatch `remaining <= Duration.zero` (`503`), store/executor exceptions (such as `SparqlSyntaxException -> 400` with `cause: error`), `mintedIri` validation (`500`), and post-execution result/profile `406` rejections emit the corresponding `query`/`update`/`gspRead`/`gspWrite`/`gspDelete` stage. Both handlers invoke `onDiagnostic` synchronously inside the `Zone` active when `handle(...)` was called (isolating observer exceptions via `emitServerDiagnostic`), allowing middleware to read `Zone.current[#traceId]` directly.
*   **RFC 9110 `Allow` Header Sanitization (`sanitizeInboundAllowHeader`):** `sanitizeInboundAllowHeader(rawAllow)` trims leading/trailing whitespace, parses comma-separated RFC 9110 `tchar` method tokens via `isValidRfc9110Token` (ignoring empty list elements per RFC 9110 §5.6.1), and joins valid tokens as canonical `', '`-separated text. It returns `null` if empty or if any character violates RFC 9110 `token` / `OWS` syntax, preventing malformed or control-character-injected `Allow` headers from entering `SparqlStatusException.allow` or `GraphStoreStatusException.allow`.

--------------------------------------------------------------------------------

## Alternatives

### Alternative A: Single Combined Release Cycle Spanning `package:sparql` `0.4.0` and `package:oxigraph` `0.3.0` (RocksDB + `GraphStore` FFI)

*   **Pros**: Delivers protocol contracts, HTTP `QUERY`, Service Description, RocksDB native compilation, bulk N-Quads/TriG snapshot I/O, and `OxigraphStore implements GraphStore` in one release PR.
*   **Cons**: Mixes pure-Dart cross-runtime HTTP semantics (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`) with `vm:kernel`-only C++ `oxrocksdb-sys` native build hooks (`hook/build.dart`), POSIX file-lock behavior, and Rust FFI transaction plumbing; forces `OxigraphStore` FFI code to target moving `GraphStore` signatures.
*   **Reason for Rejection**: `packages/oxigraph` depends one-way on `packages/sparql`. Freezing `GraphStore` `0.4.0` (nullable `GraphHeadInfo.minimumProfile`, per-call `create(baseIri: ...)`, deadlines, and synchronous preconditions) and completing pure-Dart protocol/GSP hardening in Cycle 1 isolates cross-runtime protocol verification from C++/Rust RocksDB toolchain complexity in Cycle 2.

### Alternative B: Mounting Read-Write RocksDB Directly on Cloud Run Cloud Storage FUSE Volumes, or Flushing Writes Only on Cloud Run `SIGTERM` (Evaluated for Cycle 2 Staging)

*   **Pros**: Avoids explicit startup hydration or mutating-request snapshot exports on scale-to-zero Cloud Run containers.
*   **Cons**: Google Cloud Storage FUSE is non-POSIX, lacks cross-instance file locks ("last write wins"), buffers ~64 MiB RAM per open streaming write, and only finalizes objects on `close()`, risking SSTable and write-ahead log (**WAL**) corruption under RocksDB compaction. Conversely, flushing an in-memory store only on `SIGTERM` loses acknowledged writes on OOM kills or unhandled crashes (which bypass `SIGTERM`), must finish inside Cloud Run's 10-second `SIGTERM`-to-`SIGKILL` window, and races overlapping containers during rolling revision deploys.
*   **Reason for Rejection**: Cycle 2 will restrict RocksDB `OxigraphStore.open` to local POSIX filesystems (Linux/macOS/Windows VMs and workstations) while providing bulk N-Quads/TriG `load`/`dump` primitives so single-writer scale-to-zero Cloud Run services (`min-instances=0, max-instances=1`) hydrate on startup and flush write-through snapshots before returning `2XX` on mutating requests. Stateless multi-instance Cloud Run gateways continue proxying remote VPC triplestores (such as Apache Jena Fuseki) via `Sparql*HttpClient` and `GspHttpClient` with zero `package:oxigraph` coupling.

### Alternative C: W3C SPARQL 1.2 Query Results TSV (`text/tab-separated-values`) and CSV (`text/csv`) Codecs

*   **Pros**: Adds tabular text serialization formats alongside `.srj`.
*   **Cons**: CSV is lossy (discarding IRI-versus-literal distinctions, datatypes, language tags, base directions, and `TripleTerm` structure), TSV introduces a second tabular parser/encoder surface across clients and servers, and neither format supports `ASK` boolean responses.
*   **Reason for Rejection**: No current application workload requires CSV or TSV results, whereas `.srj` already provides lossless RDF 1.2 tabular and boolean serialization across all three Dart runtimes.

### Alternative D: Client-Side Service Description HTTP Discovery and RDF-to-Dart Struct Parsing

*   **Pros**: Allows Dart clients to call a helper method to fetch `GET <endpoint>` and inspect an endpoint's advertised capabilities as typed Dart fields.
*   **Cons**: Real-world SPARQL endpoints emit irregular `void:*`, `dcat:*`, blank-node cycles, and vendor-specific extension triples (or serve HTML query workbenches requiring RFC 8288 `Link` traversal), making rigid RDF-to-Dart struct projection brittle; adds HTTP client and parser surface with no active caller requirement.
*   **Reason for Rejection**: No caller currently needs client-side Service Description discovery or parsing, and any future caller that inspects remote Service Descriptions can query or match triples directly using `package:rdf_dart`'s `Graph` API and `package:sparql/service_description.dart`'s `Sd` vocabulary constants.

### Alternative E: Enabled-by-Default Service Description or Live Named-Graph Scanning on `SparqlHttpHandler`

*   **Pros**: Serves an automatic `sd:Service` description (including live named-graph IRIs and triple counts) on `GET /sparql` without caller configuration.
*   **Cons**: Discloses endpoint topology, supported update languages, and tenant named-graph IRIs by default on private or internal services where authentication is enforced selectively, and turns unparameterized `GET /sparql` into an `O(N)` CPU/disk denial-of-service vector on large datasets (warned against in W3C Service Description §B and §C).
*   **Reason for Rejection**: `SparqlHttpHandler` defaults `serviceDescription` to `null` (returning `400 Bad Request` with an empty wire body on bare `GET`), and when opted in, streams an immutable `InMemoryGraph` snapshot without scanning the backing store.

### Alternative F: Typing `SparqlHttpHandler`'s Parameter as a Custom `SparqlServiceDescription` Class or Adding Nested `sd:Dataset` / `sd:Graph` Wrapper Classes

*   **Pros**: Guides callers through nested Dart constructor trees for `sd:Dataset`, `sd:Graph`, and `sd:NamedGraph`.
*   **Cons**: Forces `protocol_server.dart` to import Service Description model classes, requires callers who author Service Descriptions as static `.ttl` files to round-trip RDF into Dart wrapper structs only for the handler to serialize them back into RDF, and mirrors `sd:Graph`—a class for which W3C Service Description §4.3.10 defines zero properties in the `sd:` namespace because descriptions attach external `void:*` or `dcat:*` predicates.
*   **Reason for Rejection**: Accepting `Graph? serviceDescription` on `SparqlHttpHandler` keeps `protocol_server.dart` decoupled from `service_description.dart`, supports `.ttl`-loaded graphs and `buildSparqlServiceDescription(...)` outputs interchangeably, and expresses `sd:Dataset` / `void:*` / `dcat:*` subgraphs via `serviceNode` + `additionalTriples`.

### Alternative G: Adding an RFC 8288 `Link: <...>; rel="service-desc"` Parameter to `SparqlHttpHandler`

*   **Pros**: Emits a `Link` header pointing to an out-of-band Service Description URL.
*   **Cons**: W3C Service Description §3 and §5.3 define `Link: <...>; rel="service-desc"` for endpoints that return non-RDF representations (such as HTML query UIs) on bare `GET <endpoint>`, whereas `SparqlHttpHandler` either serves the RDF Service Description directly on bare `GET` (`serviceDescription != null`) or rejects bare `GET` (`400`).
*   **Reason for Rejection**: HTML workbenches and custom response headers live in outer `package:shelf` or `dart:io` middleware; adding a `Link` header parameter to `SparqlHttpHandler` adds unused configuration surface.

### Alternative H: Selecting HTTP `QUERY` Automatically in `SparqlQueryTransportMode.auto`, Adding Client `queryUrlEncoded`, or Retrying `QUERY` as `POST`

*   **Pros**: Adopts RFC 10008 `QUERY` transparently for callers using the default `auto` mode.
*   **Cons**: Unlike `GET` and `POST` with `application/x-www-form-urlencoded`, HTTP `QUERY` is not a Fetch CORS-safelisted method, so browser clients (`chrome:dart2js`, `chrome:dart2wasm`) trigger mandatory `OPTIONS` preflight requests that many public SPARQL endpoints reject; legacy SPARQL 1.1 servers and HTTP proxies return `405` or `501` on `QUERY`; automatic `QUERY -> POST` fallback doubles round-trip latency on uncached calls; and `application/x-www-form-urlencoded` over `QUERY` inflates UTF-8 SPARQL bodies up to `3x` via percent-encoding with zero CORS preflight advantage over `application/sparql-query`.
*   **Reason for Rejection**: Keeping `auto` on `GET -> postUrlEncoded` preserves zero-preflight browser compatibility and SPARQL 1.1 interoperability, while opt-in `SparqlQueryTransportMode.queryDirect` (`QUERY` + `application/sparql-query`) gives callers targeting SPARQL 1.2 / RFC 10008 gateways read-only body transport without hidden retries.

### Alternative I: Relying Solely on Wire Byte Limits (`16 MiB`) and `package:rdf_dart` Default `16,384` Nesting Depth for HTTP RDF Graph Decoding

*   **Pros**: Requires no `BoundedGraph` wrapper and no `RdfGraphMediaCodec` decoder parameter changes.
*   **Cons**: Valid Turtle list syntax `(1 1 1 ...)` achieves ~1 asserted triple per wire byte, allowing a single `16 MiB` GSP upload or `CONSTRUCT` response to allocate `~16.7M` indexed `Triple` objects (`> 3 GiB` heap -> OOM), while `> 256`-deep `TripleTerm`s accepted over GSP under `16,384` depth subsequently fail `SparqlHttpHandler` `.srj` serialization (`maxTripleTermDepth = 256`) with `500 Internal Server Error`.
*   **Reason for Rejection**: Enforcing configurable `maxGraphTriples` (`1,000,000` default) via `BoundedGraph` and `256` nesting depth in `RdfGraphMediaCodec` bounds worst-case heap expansion and guarantees cross-protocol round-trip compatibility between GSP and SPARQL `.srj` endpoints without altering `package:rdf_dart`.

### Alternative J: Built-In W3C `traceparent` Header Parsing Inside `SparqlServerDiagnostic`

*   **Pros**: Automatically extracts a W3C Trace Context trace ID string onto `SparqlServerDiagnostic`.
*   **Cons**: Couples `package:sparql` to one tracing specification while Dart servers in production use diverse correlation mechanisms (`X-Cloud-Trace-Context` on Google Cloud Run, `traceparent`, `X-Request-Id`, OpenTelemetry context zones) that outer request middleware already parses and binds into `Zone.current`.
*   **Reason for Rejection**: Guaranteeing synchronous invocation of `onDiagnostic` inside the caller's active `Zone` of `handle(...)` lets operators read `Zone.current` trace context directly while keeping `SparqlServerDiagnostic` focused on protocol-owned facts (`statusCode`, `method`, `redactedTarget`, `stage`, `elapsed`, `message`, `cause`).

### Alternative K: Retaining `0.1.0`–`0.3.0` Backward-Compatibility Shims on `GraphStore` and `GraphStoreException`

*   **Pros**: Avoids updating existing pre-`1.0` GSP test call sites that rely on non-nullable `GraphHeadInfo.minimumProfile` or async precondition `Future` rejections.
*   **Cons**: Preserves dual method signatures, inconsistent synchronous-versus-async error behavior across `package:sparql` interfaces, and dead shim branches before initial publication.
*   **Reason for Rejection**: All packages in `egm_rdf` are unpublished `0.x` workspace packages with zero external backward-compatibility constraints, enabling direct contract updates without deprecated shims prior to Cycle 2.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Peak `InMemoryGraph` Heap Footprint Under Concurrent Uploads (`~350–450 MiB` at `defaultMaxGraphTriples = 1,000,000`):**
    *   *Risk:* `InMemoryGraph` in `package:rdf_dart` builds a 3-level nested `LinkedHashMap` `_spo` index; a worst-case `1,000,000`-triple Turtle collection `(1 1 1 ...)` with `500,000` distinct blank-node subjects allocates `~350–450 MiB` of Dart heap per request, so `4–8` concurrent uploads can exhaust a `1–2 GiB` container.
    *   *Mitigation:* `BoundedGraph` reduces unbounded `> 3 GiB` single-request expansion by `~8–10x` and exposes `maxGraphTriples` on `GspHttpHandler`, `GspHttpClient`, and `SparqlQueryHttpClient`. Documentation in [README.md](../../packages/sparql/README.md) advises lowering `maxGraphTriples` (e.g., `100,000`–`250,000`) or bounding request concurrency (`max-instances` / isolate concurrency) on memory-constrained Cloud Run gateways.
*   **W3C GSP §5.6 `HEAD`-vs-`GET` `version=` Header Relaxation When `GraphHeadInfo.minimumProfile == null`:**
    *   *Risk:* When a backing store returns `GraphHeadInfo(minimumProfile: null)` (such as Cycle 2 RocksDB `OxigraphStore.head`) for a graph containing RDF 1.2 terms, `HEAD` omits `; version=1.2` on unpinned `Accept` headers and returns `200 OK` on `Accept: text/turtle; version=1.1` where `GET` returns `406 Not Acceptable`.
    *   *Mitigation:* Documented explicitly on `GraphHeadInfo.minimumProfile` and `GspHttpHandler` as an intentional trade-off avoiding `O(N)` disk scans on `HEAD`; stores that index per-graph profile metadata (`InMemoryGraphStore`) continue returning exact `minimumProfile` values.
*   **Browser Cross-Origin Compressed `Content-Length` vs. Stripped `Content-Encoding` (`chrome:dart2js`, `chrome:dart2wasm`):**
    *   *Risk:* On cross-origin `gzip`/`br` responses lacking `Access-Control-Expose-Headers: Content-Encoding`, browsers expose compressed wire `Content-Length` while yielding decompressed stream bytes, making Dart-level `bytes.length == Content-Length` checks invalid on Web.
    *   *Mitigation:* `HttpAbortableOperation.readVerified200Body` enforces `Content-Length <= maxResponseBytes` header fast-fail and `maxResponseBytes` stream caps across all runtimes, delegates wire framing to WHATWG `fetch()` when `const bool.fromEnvironment('dart.library.js_interop')` is `true`, and enforces post-EOF `bytes.length == Content-Length` on native VM sockets.
*   **Browser CORS `OPTIONS` Preflights and Legacy SPARQL 1.1 `405` / `501` Rejections on `SparqlQueryTransportMode.queryDirect`:**
    *   *Risk:* HTTP `QUERY` triggers mandatory Fetch CORS `OPTIONS` preflight requests in browsers and returns `405` or `501` against legacy SPARQL 1.1 servers or HTTP proxies that do not recognize RFC 10008.
    *   *Mitigation:* `SparqlQueryTransportMode.auto` remains `GET -> postUrlEncoded`; `queryDirect` requires explicit caller opt-in; and `405` responses capture sanitized `SparqlStatusException.allow` so callers can inspect advertised server methods.
*   **Unbounded Client Socket Idle Hold When Server `requestTimeout` Is `null`:**
    *   *Risk:* Both `SparqlHttpHandler` and `GspHttpHandler` default `requestTimeout` to `null` for in-memory test compatibility; a stalled client upload holds the request open unless outer HTTP server timeouts or `requestTimeout` are configured.
    *   *Mitigation:* Runnable examples and [README.md](../../packages/sparql/README.md) configure explicit `requestTimeout` values alongside host `HttpServer.idleTimeout` / Cloud Run request timeouts.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Privacy:**
    *   **Zero Wire PII Reflection & Coordinate-Only RDF Diagnostics:** `SparqlHttpHandler` and `GspHttpHandler` return empty bodies on all `4xx` and `5xx` responses, set `SparqlServerDiagnostic.cause` to `null` on all pre-dispatch wire, stream, and payload `4xx` rejections (including parameterized `GET`/`HEAD` `0`-byte probes, while preserving `cause` on backing executor/proxy exceptions), and format RDF parse failures via `formatRedactedRdfSyntaxError` (retaining only numeric line/column/offset coordinates).
    *   **Constructor-Level URL & Credential Redaction:** `GraphStoreException` and `SparqlProtocolException` strip `?query` and `#fragment` components from `target` and `location`, redact authority `userInfo` (`//***@`), scrub embedded `http(s)://` URLs in `causeMessage`, `responseExcerpt`, and `retryAfter`, validate `allow` against RFC 9110 `tchar` tokens, and isolate credential-free `storeBaseIri` / `endpointBaseIri` from wire `Uri`s.
    *   **Private-by-Default Discovery & Framing/Redirect Hardening:**
        *   `SparqlHttpHandler.serviceDescription` defaults to `null` (`400` on bare `GET`), and `buildSparqlServiceDescription` + `validateMintBaseIri` reject `userInfo`, `?query`, and `#fragment`.
        *   Both server handlers reject duplicate `Content-Length` and `Content-Type` headers (`400`), verify exact `Content-Length` byte counts, and block all update media types and parameters over HTTP `QUERY`.
        *   All three HTTP clients set `followRedirects = false` and validate outbound `defaultHeaders` and per-call `headers` against RFC 9110 syntax.
*   **Performance, Memory & Resource Bounds:**
    *   **Bounded Heap & Nesting Depth:** Default quotas cap wire payloads at `16 MiB` (`maxPayloadBytes` / `maxResponseBytes`), parsed graph cardinality at `1,000,000` distinct asserted triples (`maxGraphTriples` via `BoundedGraph`, cumulative across up to `64` `multipart/form-data` parts), syntactic container / `TripleTerm` depth at `256`, and protocol dataset parameters at `1,024` IRIs.
    *   **Snapshot Streaming, Pre-Body URL Screening, Keep-Alive Reuse, & `O(log N)` Cycle 2 `HEAD` Readiness:**
        *   `SparqlHttpHandler` serves bare `GET` Service Description requests from a detached immutable `InMemoryGraph` snapshot without querying the backing store.
        *   Single-pass pre-body URL parameter and `Accept` screening on `POST`/`QUERY` rejects invalid bindings before reading `16 MiB` bodies.
        *   `4 KiB` bounded draining on `GspHttpClient` recycles HTTP/1.1 keep-alive sockets; canonical `storeIri` `redactedTarget` bounds GSP metric label cardinality to `O(1)`; and nullable `GraphHeadInfo.minimumProfile` prevents `O(N)` disk scans on Cycle 2 RocksDB `HEAD` requests.
*   **Portability, Bundle Isolation & Rollout:**
    *   **Cross-Runtime & Zero New Dependencies:** Compiles and passes tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` using only `http`, `http_parser`, `iri`, and `rdf_dart`, with `dart compile js -O1` smoke tests enforcing symbol isolation across `sparql.dart`, `results_json.dart`, `service_description.dart`, `gsp_client.dart`, `gsp_server.dart`, `protocol_client.dart`, and `protocol_server.dart`.
    *   **Lockstep Workspace Versioning:** Bumps `packages/sparql` to `0.4.0` ([pubspec.yaml](../../packages/sparql/pubspec.yaml)) and updates `packages/oxigraph`'s [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) to `sparql: ^0.4.0` in the same workspace change.

--------------------------------------------------------------------------------

## Additional Resources

*   **W3C SPARQL 1.2 Specifications & Test Suites:**
    *   W3C SPARQL 1.2 Service Description ([online draft](https://www.w3.org/TR/sparql12-service-description/) | [SPARQL 1.2 Service Description.html](../../specs/SPARQL%201.2%20Service%20Description.html)) & Conformance Manifest ([upstream](https://github.com/w3c/rdf-tests/tree/main/sparql/sparql11/service-description) | [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/service-description/manifest.ttl))
    *   W3C SPARQL 1.2 Protocol ([online draft](https://www.w3.org/TR/sparql12-protocol/) | [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html)) & Conformance Manifest ([upstream](https://github.com/w3c/rdf-tests/tree/main/sparql/sparql11/protocol) | [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl))
    *   W3C SPARQL 1.2 Graph Store Protocol ([online draft](https://www.w3.org/TR/sparql12-graph-store-protocol/) | [SPARQL 1.2 Graph Store Protocol.html](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html))
    *   W3C Registries: [Unique URIs for File Formats](https://www.w3.org/ns/formats/), [Semantic Web Entailment Regimes](https://www.w3.org/ns/entailment/), and [OWL 2 Profiles](https://www.w3.org/ns/owl-profile/)
*   **IETF HTTP Standards & Cloud Run Contracts:**
    *   IETF [RFC 10008 (*The HTTP `QUERY` Method*)](https://www.rfc-editor.org/rfc/rfc10008), [RFC 9110 (*HTTP Semantics*)](https://www.rfc-editor.org/rfc/rfc9110), and [RFC 9112 (*HTTP/1.1*)](https://www.rfc-editor.org/rfc/rfc9112)
    *   Google Cloud Run [Container Runtime Contract](https://docs.cloud.google.com/run/docs/container-contract) and [Cloud Storage FUSE Volume Mounts](https://docs.cloud.google.com/run/docs/configuring/services/cloud-storage-volume-mounts)
*   **Predecessor Workspace Design Documents:**
    *   [sparql_gsp.md](./sparql_gsp.md) (`package:sparql` `0.1.0`)
    *   [sparql_protocol.md](./sparql_protocol.md) (`package:sparql` `0.2.0`)
    *   [sparql_protocol_server.md](./sparql_protocol_server.md) (`package:sparql` `0.3.0` + `package:oxigraph` `0.2.0`)

--------------------------------------------------------------------------------

## Future Improvements

*   **Cycle 2 — `package:oxigraph` `0.3.0` (RocksDB Persistence, Cloud Run Snapshot I/O, and `GraphStore` FFI):** Enable Oxigraph's `rocksdb` feature on `vm:kernel` (`OxigraphStore.open`, `openReadOnly`, `flush`, `backup`), expose bulk streaming N-Quads/TriG `load` and `dump` primitives for write-through Cloud Storage snapshots on single-writer scale-to-zero Cloud Run services, and implement `GraphStore` on `OxigraphStore` against Cycle 1's frozen `0.4.0` interface *(delivered in `package:oxigraph` `0.3.0` for local POSIX/Windows RocksDB persistence, `OxigraphStore implements GraphStore` across `14/14` W3C GSP scripts, and native dataset/single-graph RDF 1.2 `load*`, `bulkLoad*`, and `dump*` I/O per [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md); Cloud Run scale-to-zero mutable GCS `GraphStore` storage separated into a future pure-Dart package)*.
*   **Structured / Redactable Decoder Diagnostics in `package:rdf_dart`:** Expose structured coordinate fields or an excerpt-suppression option on `TurtleDecoder` and `NTriplesDecoder` in `package:rdf_dart` so downstream server handlers do not need regex coordinate extraction.
*   **Conditional HTTP Caching (`ETag` / `If-None-Match` / `If-Match`) and GSP `PATCH`:** Layer optional content-hash or sequence-number entity tags onto Service Description and GSP graph responses, or evaluate SPARQL Patch / RDF Patch formats once W3C standardizes a GSP `PATCH` media type.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

### Execution Phases & Buildability Checkpoints

Work executes in four sequential, vertical phases; every phase updates its dependent internal callers, public barrels, examples, and tests together so `dart analyze --fatal-infos`, `dart doc`, and `dart test` pass at every phase boundary:

*   **Phase 1 — Transport-Free & Neutral HTTP Foundations + Two-Axis RDF Media Bounds (Items 1–11, plus `[Phase 1]` sub-bullets in Items 14–15, 23–24, 28–34, 39, 41):** Creates [sparql_base_exception.dart](../../packages/sparql/lib/src/sparql_base_exception.dart), [sparql_iri_utils.dart](../../packages/sparql/lib/src/sparql_iri_utils.dart), relocated [sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart) (deleting legacy `lib/src/protocol/sparql_engine_exception.dart`), [sparql_server_diagnostic.dart](../../packages/sparql/lib/src/http/sparql_server_diagnostic.dart), [server_framing_utils.dart](../../packages/sparql/lib/src/http/server_framing_utils.dart), and [bounded_graph.dart](../../packages/sparql/lib/src/media/bounded_graph.dart); updates [sparql_result.dart](../../packages/sparql/lib/src/protocol/sparql_result.dart), [rdf_graph_media_codec.dart](../../packages/sparql/lib/src/media/rdf_graph_media_codec.dart) (`256` depth), [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) (`RdfVersionProfile? minimumProfile`), and [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) (`HttpAbortableOperation` + `readVerified200Body`); and applies `[Phase 1]` caller/barrel/test updates so `dart analyze --fatal-infos`, `dart doc`, and `dart test` pass cleanly.
*   **Phase 2 — Frozen `GraphStore` `0.4.0` Contract & GSP Client/Server Hardening Parity (Items 12–13, 16–20, 35–38, 45, plus `[Phase 2]` sub-bullets in Items 14–15, 29–32, 39, 43):** Updates [byte_budget_transformer.dart](../../packages/sparql/lib/src/byte_budget_transformer.dart) (deleting `readBoundedBytes`), [graph_store.dart](../../packages/sparql/lib/src/gsp/graph_store.dart), [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart), [sparql_exception.dart](../../packages/sparql/lib/src/protocol/sparql_exception.dart), [gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart), [in_memory_graph_store.dart](../../packages/sparql/lib/src/gsp/in_memory_graph_store.dart), [multipart_decoder.dart](../../packages/sparql/lib/src/gsp/server/multipart_decoder.dart), [gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart), [gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart), GSP barrel exports (`sparql.dart`, `gsp.dart`, `gsp_client.dart`, `gsp_server.dart`), [gsp_example.dart](../../packages/sparql/example/gsp_example.dart), [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) (line 65 nullable `minimumProfile`), [sparql_contracts_and_escaping_test.dart](../../packages/sparql/test/sparql_contracts_and_escaping_test.dart), and all four GSP test suites ([gsp_store_test.dart](../../packages/sparql/test/gsp_store_test.dart), [gsp_iri_and_negotiation_test.dart](../../packages/sparql/test/gsp_iri_and_negotiation_test.dart), [gsp_multipart_and_quotas_test.dart](../../packages/sparql/test/gsp_multipart_and_quotas_test.dart), [gsp_client_server_test.dart](../../packages/sparql/test/gsp_client_server_test.dart)).
*   **Phase 3 — RFC 10008 HTTP `QUERY` & W3C SPARQL 1.2 Service Description (Items 21–22, 25–27, 40, 42, plus `[Phase 3]` sub-bullets in Items 23–24, 28–29, 33–34, 41):** Creates [sparql_transport_mode.dart](../../packages/sparql/lib/src/protocol/sparql_transport_mode.dart), [service_description_vocab.dart](../../packages/sparql/lib/src/service_description/service_description_vocab.dart), [service_description_builder.dart](../../packages/sparql/lib/src/service_description/service_description_builder.dart), [service_description.dart](../../packages/sparql/lib/service_description.dart), and [service_description_test.dart](../../packages/sparql/test/service_description_test.dart), and completes [sparql_protocol_coding.dart](../../packages/sparql/lib/src/protocol/sparql_protocol_coding.dart), [sparql_query_http_client.dart](../../packages/sparql/lib/src/protocol/sparql_query_http_client.dart) (`queryDirect`, `maxGraphTriples`, `405 allow`), [sparql_update_http_client.dart](../../packages/sparql/lib/src/protocol/sparql_update_http_client.dart) (`405 allow`), [sparql_http_handler.dart](../../packages/sparql/lib/src/protocol/server/sparql_http_handler.dart) (`QUERY` + `serviceDescription`), `sparql.dart`, `protocol_client.dart`, `protocol_server.dart`, [protocol_client_test.dart](../../packages/sparql/test/protocol_client_test.dart), and [protocol_server_test.dart](../../packages/sparql/test/protocol_server_test.dart).
*   **Phase 4 — Bundle Isolation Expansion, Protocol Example, Lockstep `0.4.0` Versioning, & Documentation (Items 44, 46–50, plus `[Phase 4]` sub-bullets in Item 43):** Expands [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) (`service_description.dart`, `gsp_server.dart`, `protocol_server.dart`), updates [sparql_protocol_example.dart](../../packages/sparql/example/sparql_protocol_example.dart), bumps `packages/sparql`'s [pubspec.yaml](../../packages/sparql/pubspec.yaml) (`0.4.0`) and `packages/oxigraph`'s [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) (`sparql: ^0.4.0`), and updates `packages/sparql`'s [CHANGELOG.md](../../packages/sparql/CHANGELOG.md), `packages/sparql`'s [README.md](../../packages/sparql/README.md), and root [README.md](../../README.md).

### Target Files to Create/Modify/Delete

#### 1. [sparql_base_exception.dart](../../packages/sparql/lib/src/sparql_base_exception.dart) (`packages/sparql/lib/src/sparql_base_exception.dart`, Create — Phase 1)

*   **Type / Scope**: Transport-free root exception interface, URL-stripping, and exception-field header sanitization module (`package:sparql` internal).
*   **Rationale**: Breaks the reverse dependency from `lib/src/http/` and [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart) onto [sparql_exception.dart](../../packages/sparql/lib/src/protocol/sparql_exception.dart) while ensuring `sparql.dart` and `gsp.dart` never transitively import `package:http` or `package:http_parser`.
*   **Proposed Changes**:
    *   Import only `dart:core` and `package:rdf_dart/rdf_dart.dart` (`show formatDiagnosticExcerpt`).
    *   Move `abstract interface class SparqlException` (`redactedTarget`, `message`), `stripUrlQueryAndFragment(String input)`, and `stripQueriesFromEmbeddedHttpUrls(String text)` (with `_matchHttpSchemeAt` and `_isUrlTokenTerminator`) from `sparql_exception.dart`.
    *   Define `bool isValidRfc9110Token(String value)` (`value.isNotEmpty` and every code unit is an RFC 9110 §5.6.2 `tchar`), `String? sanitizeInboundAllowHeader(String? rawAllow)` (validating comma-separated RFC 9110 `tchar` tokens and joining non-empty tokens with `', '`, returning `null` if empty or invalid), `String? formatRedactedLocationHeader(String? rawLocation)` (trimming whitespace, applying `stripUrlQueryAndFragment`, returning `null` if empty, else `formatDiagnosticExcerpt(..., maxCodeUnits: 512)`), and `String? sanitizeInboundRetryAfterField(String? rawRetryAfter)` (trimming whitespace, returning `null` if empty, else `formatDiagnosticExcerpt(stripQueriesFromEmbeddedHttpUrls(...), maxCodeUnits: 512)`).
    *   Format cross-layer type mentions (`SparqlProtocolException`, `GraphStoreException`, `SparqlEngineException`) in doc comments using inline code backticks rather than unimported `[...]` doc links.

#### 2. [sparql_iri_utils.dart](../../packages/sparql/lib/src/sparql_iri_utils.dart) (`packages/sparql/lib/src/sparql_iri_utils.dart`, Create — Phase 1)

*   **Type / Scope**: Transport-free endpoint IRI, mint-prefix, and RDF version-profile helper module (`package:sparql` internal).
*   **Rationale**: Keeps `package:sparql/service_description.dart`, `package:sparql/gsp.dart`, and `lib/src/media/` free of `package:http`, `package:http_parser`, and `lib/src/protocol/` imports while sharing one `baseIri` validator across `InMemoryGraphStore` and `GspHttpClient`.
*   **Proposed Changes**:
    *   Import only `dart:core`, `package:iri/iri.dart`, and `package:rdf_dart/rdf_dart.dart` (`Literal`, `RdfTerm`, `RdfVersionProfile`, `TripleTerm`).
    *   Move `validateHttpEndpointBase`, `containsDotSegment`, `extractUriPathFromValidatedUri`, and `stripUriUserInfoQueryAndFragment` from `http_transport_utils.dart`.
    *   Move `tryParseRdfVersionLabel(String label)` and `RdfVersionProfile rdfTermProfile(RdfTerm term)` (`TripleTerm -> rdf12`, `Literal` with `baseDirection != null -> rdf12Basic`, else `rdf11`) from `sparql_result.dart`.
    *   Add `String validateMintBaseIri(Iri baseIri, {String argName = 'baseIri'})` verifying `baseIri.isAbsoluteIri`, `!baseIri.hasUserInfo`, `!baseIri.hasQuery`, `!baseIri.hasFragment`, and `baseIri.toUriString()` succeeding without `UnsupportedError` (throwing `ArgumentError.value` otherwise), stripping any trailing `'/'` characters from `baseIri.value` (while preserving scheme/authority slashes when stripping reaches `':'`) and appending a single `'/'` so callers mint `'${prefix}${id}'` cleanly.

#### 3. `packages/sparql/lib/src/protocol/sparql_engine_exception.dart` (Delete — Phase 1)

*   **Type / Scope**: Relocated legacy `lib/src/protocol/` engine exception file.
*   **Rationale**: Removes `SparqlEngineException` from `lib/src/protocol/` so `gsp_server.dart`, `gsp_http_handler.dart`, and `server_framing_utils.dart` do not reverse-import `lib/src/protocol/`.
*   **Proposed Changes**: Delete after relocating contents to [sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart) (Item 4).

#### 4. [sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart) (`packages/sparql/lib/src/sparql_engine_exception.dart`, Create — Phase 1)

*   **Type / Scope**: Public sealed `SparqlEngineException` hierarchy for local evaluation and storage engines (re-exported by `sparql.dart`, `protocol_server.dart`, and `gsp_server.dart`).
*   **Rationale**: Places `SparqlEngineException` at the protocol-neutral `lib/src/` root while retaining the `sparql_engine_exception` library filename stem so `{@canonicalFor sparql_engine_exception.*}` tags in `sparql.dart` remain unchanged.
*   **Proposed Changes**: Move `sealed class SparqlEngineException` and its 6 subtypes from deleted `lib/src/protocol/sparql_engine_exception.dart`, import only `package:rdf_dart/rdf_dart.dart` (`show formatDiagnosticExcerpt`) and `sparql_base_exception.dart` (zero `http/` imports), and format unimported handler names (`SparqlHttpHandler`, `GspHttpHandler`) in doc comments using inline code backticks.

#### 5. [sparql_result.dart](../../packages/sparql/lib/src/protocol/sparql_result.dart) (`packages/sparql/lib/src/protocol/sparql_result.dart`, Modify — Phase 1)

*   **Type / Scope**: Transport-free SPARQL query result data models.
*   **Rationale**: Eliminates duplicate `tryParseRdfVersionLabel` and `_termProfile` definitions after lifting them into `sparql_iri_utils.dart`.
*   **Proposed Changes**: Import and re-export `tryParseRdfVersionLabel` (and import `rdfTermProfile`) from `../sparql_iri_utils.dart`, deleting the local duplicates.

#### 6. [sparql_server_diagnostic.dart](../../packages/sparql/lib/src/http/sparql_server_diagnostic.dart) (`packages/sparql/lib/src/http/sparql_server_diagnostic.dart`, Create — Phase 1)

*   **Type / Scope**: Protocol-neutral server diagnostic telemetry model (`package:sparql` internal, re-exported by `protocol_server.dart` and `gsp_server.dart`).
*   **Rationale**: Decouples `SparqlServerDiagnostic` from [sparql_http_handler.dart](../../packages/sparql/lib/src/protocol/server/sparql_http_handler.dart) so `GspHttpHandler` and `SparqlHttpHandler` share one diagnostic model with stage and latency fields.
*   **Proposed Changes**:
    *   Define `enum SparqlDiagnosticStage` (`wireValidation`, `inboundStream`, `serviceDescription`, `query`, `update`, `gspRead`, `gspWrite`, `gspDelete`) using inline code backticks for `SparqlHttpHandler` and `GspHttpHandler` in doc comments.
    *   Define `final class SparqlServerDiagnostic` with constructor `SparqlServerDiagnostic({required this.statusCode, required String method, required String redactedTarget, required this.stage, required this.elapsed, required String message, this.cause})`.
    *   Sanitize `method` via `formatDiagnosticExcerpt(method, maxCodeUnits: 120)`, `redactedTarget` via `formatDiagnosticExcerpt(stripUrlQueryAndFragment(redactedTarget), maxCodeUnits: 512)`, and `message` via `formatDiagnosticExcerpt(stripQueriesFromEmbeddedHttpUrls(message), maxCodeUnits: 512)`.
    *   Implement `toString()` returning `'SparqlServerDiagnostic($statusCode $method $redactedTarget [${stage.name}, ${elapsed.inMicroseconds}us]: $message)'`.

#### 7. [server_framing_utils.dart](../../packages/sparql/lib/src/http/server_framing_utils.dart) (`packages/sparql/lib/src/http/server_framing_utils.dart`, Create — Phase 1)

*   **Type / Scope**: Shared HTTP server header-folding, timed stream-reading, allowlist RDF coordinate formatting, engine-status mapping, and observer-isolated diagnostic emission helpers (`package:sparql` internal).
*   **Rationale**: Deduplicates request framing and diagnostic plumbing across `SparqlHttpHandler` and `GspHttpHandler`, blocks duplicate-header smuggling and uncompressed-assumption `Content-Encoding` wipes, and prevents uploaded RDF tokens/literals from entering `onDiagnostic`.
*   **Proposed Changes**:
    *   Add `({String? contentLength, String? contentType, String? contentEncoding, String? accept, String? duplicateHeaderError}) foldServerRequestHeaders(Map<String, String> headers)` rejecting duplicate `Content-Length` or `Content-Type` headers while comma-joining multiple `Content-Encoding` and `Accept` header entries.
    *   Lift `ServerStreamTimeoutException` and `readServerRequestStreamBounded(Stream<List<int>> stream, {required int maxBytes, required Duration? requestTimeout, required Stopwatch stopwatch})` from `sparql_http_handler.dart`.
    *   Add `String formatRedactedRdfSyntaxError(FormatException error)` matching `RegExp(r'\((?:line \d+, column \d+(?:, offset \d+)?|at offset \d+)\)')` on `error.message` (falling back to `error.offset != null ? '(at offset ${error.offset})' : ''`) and returning `'Invalid RDF payload syntax${coords.isEmpty ? "." : " $coords."}'`.
    *   Add `int sparqlEngineExceptionStatusCode(SparqlEngineException error)` (`SparqlSyntaxException` / `SparqlDatasetConflictException -> 400`, `SparqlEngineTimeoutException -> 503`, `SparqlEngineQuotaException` / `SparqlEngineUnexpectedResultException` / `SparqlEvaluationException -> 500`).
    *   Add `void emitServerDiagnostic(void Function(SparqlServerDiagnostic)? onDiagnostic, SparqlServerDiagnostic diagnostic)` invoking `onDiagnostic` synchronously in the caller's `Zone` inside `try / on Object`.

#### 8. [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) (`packages/sparql/lib/src/http/http_transport_utils.dart`, Modify — Phase 1)

*   **Type / Scope**: Protocol-neutral HTTP client deadline, cancellation, `200 OK` body verification, and header validation utilities (`package:sparql` internal).
*   **Rationale**: Removes `../protocol/sparql_exception.dart` coupling, deduplicates header validation across clients, and centralizes Web-CORS-safe `200 OK` `Content-Length` EOF/overrun checks.
*   **Proposed Changes**:
    *   Import and re-export `../sparql_base_exception.dart` (`formatRedactedLocationHeader`, `sanitizeInboundRetryAfterField`, `isValidRfc9110Token`, `sanitizeInboundAllowHeader`, `stripUrlQueryAndFragment`, `stripQueriesFromEmbeddedHttpUrls`) and `../sparql_iri_utils.dart` (removing moved local definitions).
    *   Add `Map<String, String> freezeValidatedHttpHeaders(Map<String, String>? headers, String argName)` (shared by all three HTTP clients) and `bool hasNonIdentityContentEncoding(String? raw)` (`raw != null && raw.trim().isNotEmpty && raw.trim().toLowerCase() != 'identity'`).
    *   Generalize `SparqlAbortableOperation` into `HttpAbortableOperation` accepting `required Exception Function(String phaseDescription) onTimeout`, `required Exception Function(String limitName, int maxAllowed, int observed) onQuota`, and `required Exception Function(String scrubbedCause) onTransport` (`followRedirects = false`, checking `if (_timedOut) throw _buildTimeoutException();` first in catch blocks before `_abortCompleter.complete()`, and discarding late-response streams).
    *   Add `Future<Uint8List> readVerified200Body(Stream<List<int>> stream, {required CaseInsensitiveMap<String> responseHeaders, required int maxResponseBytes, required Exception Function(String reason) onFormat})`: immediately call `discardStream(stream)` before throwing on `ContentLengthExceedsLimit` (`onQuota('maxResponseBytes', maxResponseBytes, observed)`) or `ContentLengthMalformed` (`onFormat(...)`); enforce `maxResponseBytes` stream caps across all runtimes; and when `!const bool.fromEnvironment('dart.library.js_interop')` and `!hasNonIdentityContentEncoding(responseHeaders['content-encoding'])` and `Content-Length` is `ContentLengthOk(:final length)`, read up to `length` bytes (mapping `ByteBudgetExceededException` to `onFormat('200 OK response body exceeded declared Content-Length ($length).')`) and throw `onTransport('Premature EOF on 200 OK response: expected $length bytes from Content-Length, received ${bytes.length}.')` if `bytes.length < length`.

#### 9. [bounded_graph.dart](../../packages/sparql/lib/src/media/bounded_graph.dart) (`packages/sparql/lib/src/media/bounded_graph.dart`, Create — Phase 1)

*   **Type / Scope**: Package-internal triple-quota and profile-enforcing `Graph` wrapper (`package:sparql` internal).
*   **Rationale**: Aborts RDF decoding during parsing as soon as distinct asserted triples exceed `maxGraphTriples` (`1,000,000` default) or violate a pinned `Content-Type` `version=` profile, eliminating temporary per-part `InMemoryGraph` allocations in `multipart/form-data`.
*   **Proposed Changes**:
    *   Define `const int defaultMaxGraphTriples = 1000000;` and `final class GraphTripleQuotaExceededException implements Exception` (`final int maxAllowed;`, `final int observed;`).
    *   Define `final class BoundedGraph implements Graph` with `BoundedGraph({required this.maxTriples, this.maxProfile})` (checking `if (maxTriples <= 0) { throw RangeError.value(maxTriples, 'maxTriples', 'maxTriples must be greater than zero.'); }`) and mutable `RdfVersionProfile? maxProfile` wrapping a private `InMemoryGraph _inner`.
    *   In `add(Triple triple)`: compute `final profile = rdfTermProfile(triple.object);` and if `maxProfile != null && profile.index > maxProfile!.index`, throw `FormatException('RDF term requires profile ${profile.label}, exceeding pinned version=${maxProfile!.label}.')`; if `_inner.contains(triple)`, return `false` without charging quota; if `_inner.length >= maxTriples`, throw `GraphTripleQuotaExceededException(maxAllowed: maxTriples, observed: maxTriples + 1)`; otherwise delegate to `_inner.add(triple)`.
    *   Implement `addAll(Iterable<Triple> triples)` by iterating `for (final t in triples) { add(t); }` (do not delegate to `_inner.addAll`), throw `UnsupportedError` on `mergeFrom`, delegate all read members plus `remove`, `removeMatching`, `clear`, and `asUnmodifiable` to `_inner`, and expose `InMemoryGraph takeInner()`.

#### 10. [rdf_graph_media_codec.dart](../../packages/sparql/lib/src/media/rdf_graph_media_codec.dart) (`packages/sparql/lib/src/media/rdf_graph_media_codec.dart`, Modify — Phase 1)

*   **Type / Scope**: HTTP RDF graph media codec (`text/turtle` and `application/n-triples`).
*   **Rationale**: Aligns Turtle container and N-Triples/Turtle `TripleTerm` syntactic nesting depth (`256`) with `SparqlJsonResultsCodec.defaultMaxTripleTermDepth` (`256`) without expanding `RdfGraphMediaCodec`'s public method surface.
*   **Proposed Changes**:
    *   Add `static const int defaultMaxNestingDepth = 256;` on `RdfGraphMediaCodec`.
    *   Update `_TurtleGraphMediaCodec.decodeInto` to invoke `const TurtleDecoder(maxNestingDepth: RdfGraphMediaCodec.defaultMaxNestingDepth)`.
    *   Update `_NTriplesGraphMediaCodec.decodeInto` to invoke `const NTriplesDecoder(maxTripleTermDepth: RdfGraphMediaCodec.defaultMaxNestingDepth)`.

#### 11. [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) (`packages/sparql/lib/src/media/content_negotiation.dart`, Modify — Phase 1)

*   **Type / Scope**: Outbound `Accept` and inbound `Content-Type` negotiation engine (`package:sparql` internal).
*   **Rationale**: Removes the `../protocol/sparql_result.dart` import from `lib/src/media/` and supports nullable `GraphHeadInfo.minimumProfile` on `GspHttpHandler` `HEAD` requests.
*   **Proposed Changes**:
    *   Switch `import` and `export` of `tryParseRdfVersionLabel` from `../protocol/sparql_result.dart` to `../sparql_iri_utils.dart`.
    *   Widen `negotiateOutboundCodec`'s third parameter to `RdfVersionProfile? minimumProfile`: compute `final effectiveFloor = minimumProfile ?? RdfVersionProfile.rdf11;` at entry; in the `parsedRanges == null` absent-`Accept` early return (`L509-L519`), pass `outputProfile: effectiveFloor, emitVersion: effectiveFloor != RdfVersionProfile.rdf11`; and when `minimumProfile == null` with non-empty `parsedRanges`, evaluate all `RdfVersionProfile.values` as candidates and set `emitVersion: effectiveFloor != RdfVersionProfile.rdf11 || bestRangePinnedVersion` (emitting `; version=<label>` only when the winning `Accept` range pinned `version=`).

#### 12. [byte_budget_transformer.dart](../../packages/sparql/lib/src/byte_budget_transformer.dart) (`packages/sparql/lib/src/byte_budget_transformer.dart`, Modify — Phase 2)

*   **Type / Scope**: Inbound stream byte-budget enforcement transformer (`package:sparql` internal).
*   **Rationale**: Removes dead code and its unused import once `GspHttpClient` and `GspHttpHandler` migrate to `HttpAbortableOperation` and `readServerRequestStreamBounded`.
*   **Proposed Changes**: Delete the orphaned `readBoundedBytes` helper function and remove unused `import 'dart:typed_data';`, retaining `ContentLengthCheck` (+ 4 subtypes), `inspectContentLength`, `ByteBudgetExceededException`, and `ByteBudgetTransformer`.

#### 13. [graph_store.dart](../../packages/sparql/lib/src/gsp/graph_store.dart) (`packages/sparql/lib/src/gsp/graph_store.dart`, Modify — Phase 2)

*   **Type / Scope**: Public transport-free W3C GSP `GraphStore` and `GraphHeadInfo` contract.
*   **Rationale**: Freezes `GraphStore` `0.4.0` ahead of Cycle 2 (`package:oxigraph` `0.3.0`) so RocksDB `head()` avoids `O(N)` quad scans, shared `/sparql` + `/store` instances mint `/store/<id>` `Location` headers, and deadlines propagate through all six GSP operations.
*   **Proposed Changes**:
    *   Change `GraphHeadInfo.minimumProfile` to nullable `final RdfVersionProfile? minimumProfile;` with `const GraphHeadInfo({this.minimumProfile});` and update `toString()` to `'GraphHeadInfo(minimumProfile: ${minimumProfile?.label})'`.
    *   Add `{Duration? timeout}` to `get`, `head`, `put`, `merge`, and `delete`, and `{Iri? baseIri, Duration? timeout}` to `create`.
    *   Document synchronous preconditions: `StateError` (closed store), `RangeError` (`timeout != null && timeout <= Duration.zero`), and `ArgumentError` (empty `graph` or non-absolute / credentialed / `?query`- or `#fragment`-bearing / non-URI-convertible `baseIri` on `create`, and unroutable Direct targets on `GspHttpClient`).

#### 14. [gsp_exception.dart](../../packages/sparql/lib/src/gsp/gsp_exception.dart) (`packages/sparql/lib/src/gsp/gsp_exception.dart`, Modify — Phase 1/2)

*   **Type / Scope**: Public sealed `GraphStoreException` hierarchy.
*   **Rationale**: Eliminates `../protocol/sparql_exception.dart` and `lib/src/http/` imports while aligning `GraphStoreException` with `SparqlProtocolException`.
*   **Proposed Changes**:
    *   `[Phase 1]` Replace `import '../protocol/sparql_exception.dart';` with `import '../sparql_base_exception.dart';` (importing `package:rdf_dart/rdf_dart.dart` `show formatDiagnosticExcerpt` and zero `http/` files).
    *   `[Phase 2]` Apply `formatDiagnosticExcerpt(stripUrlQueryAndFragment(target), maxCodeUnits: 512)` inside `GraphStoreException._` and `stripQueriesFromEmbeddedHttpUrls` + `formatDiagnosticExcerpt` on `responseBody` and `cause`.
    *   `[Phase 2]` Extend `GraphStoreStatusException` with optional `String? location` (`formatRedactedLocationHeader`), `String? retryAfter` (`sanitizeInboundRetryAfterField`), and `String? allow` (`sanitizeInboundAllowHeader`), appending `' (Location: ...)'`, `' (Retry-After: ...)'`, and `' (Allow: ...)'` to `message` when non-null.
    *   `[Phase 2]` Extend `GraphStoreFormatException` with `String responseBody = ''` (`final String responseExcerpt;`), appending `' ("$responseExcerpt")'` when non-empty.
    *   `[Phase 2]` Add `final class GraphStoreTimeoutException extends GraphStoreException` accepting `{required this.method, required this.timeout, required super.target, required String cause}` and storing sanitized `final String causeMessage;`.

#### 15. [sparql_exception.dart](../../packages/sparql/lib/src/protocol/sparql_exception.dart) (`packages/sparql/lib/src/protocol/sparql_exception.dart`, Modify — Phase 1/2)

*   **Type / Scope**: Public sealed `SparqlProtocolException` hierarchy.
*   **Rationale**: Enforces constructor-level URL/header sanitization across `SparqlProtocolException` subtypes without importing `lib/src/http/`, and adds sanitized `405` `Allow` header capture to `SparqlStatusException`.
*   **Proposed Changes**:
    *   `[Phase 1]` Import `../sparql_base_exception.dart` and `package:rdf_dart/rdf_dart.dart` (`show formatDiagnosticExcerpt`, zero `http/` imports), removing the moved `SparqlException` and URL-stripping definitions.
    *   `[Phase 2]` Apply `formatDiagnosticExcerpt(stripUrlQueryAndFragment(target), maxCodeUnits: 512)` inside `SparqlProtocolException._` and `stripQueriesFromEmbeddedHttpUrls` + `formatDiagnosticExcerpt` on `responseBody` and `cause`, sanitize `SparqlStatusException.location` via `formatRedactedLocationHeader` and `retryAfter` via `sanitizeInboundRetryAfterField`, add optional `String? allow` sanitized via `sanitizeInboundAllowHeader` (appending `' (Allow: $allow)'` to `message` when non-null), and update method doc comments to include `'QUERY'`.

#### 16. [gsp_iri_coding.dart](../../packages/sparql/lib/src/gsp/gsp_iri_coding.dart) (`packages/sparql/lib/src/gsp/gsp_iri_coding.dart`, Modify — Phase 2)

*   **Type / Scope**: GSP endpoint and Direct/Indirect graph IRI encoder/decoder (`package:sparql` internal).
*   **Rationale**: Separates wire `storeUri` from credential-free `storeBaseIri` at the root `ValidatedStoreEndpoint` so `userInfo` on `storeIri` never leaks into decoded default-graph terms, resolved `201 Location` IRIs, minted graph `Location` headers, or Direct `ArgumentError` messages.
*   **Proposed Changes**:
    *   Add `final Iri storeBaseIri = stripUriUserInfoQueryAndFragment(storeIri);` to `ValidatedStoreEndpoint` and derive `storePrefix` from `storeBaseIri`.
    *   In `buildDirectTargetUri`, match target named-graph IRIs against credential-free `endpoint.storePrefix` and return `endpoint.storeUri.replace(path: uri.path)` so wire requests retain `storeUri` authority credentials without requiring credentials in RDF graph IRIs.

#### 17. [in_memory_graph_store.dart](../../packages/sparql/lib/src/gsp/in_memory_graph_store.dart) (`packages/sparql/lib/src/gsp/in_memory_graph_store.dart`, Modify — Phase 2)

*   **Type / Scope**: Snapshot-isolated in-memory `GraphStore` implementation.
*   **Rationale**: Implements frozen `GraphStore` `0.4.0` signatures (`timeout` and per-call `create(baseIri: ...)`) with shared `validateMintBaseIri` validation and synchronous precondition throwing.
*   **Proposed Changes**:
    *   Use `validateMintBaseIri` (`sparql_iri_utils.dart`) for constructor `baseIri` validation (rejecting `hasUserInfo` in addition to `?query`, `#fragment`, non-absolute IRIs, and `toUriString()` `UnsupportedError`, and returning a `'.../'`-terminated mint prefix).
    *   Convert `get`, `head`, `put`, `merge`, `create`, and `delete` from `async` methods into non-`async` outer wrappers checking `_checkOpen()` (`StateError`) and `_checkTimeout(timeout)` (`RangeError` when `timeout != null && timeout <= Duration.zero`) synchronously before reading or mutating `_dataset`.
    *   In `create`, validate `graph.isNotEmpty` (`ArgumentError`) and resolve `final prefix = baseIri == null ? _mintPrefix : validateMintBaseIri(baseIri);` (`ArgumentError`) synchronously before minting `Iri.parse('$prefix${_randomHex32()}')` and returning `Future<Iri>.value(...)`.

#### 18. [multipart_decoder.dart](../../packages/sparql/lib/src/gsp/server/multipart_decoder.dart) (`packages/sparql/lib/src/gsp/server/multipart_decoder.dart`, Modify — Phase 2)

*   **Type / Scope**: RFC 7578 `multipart/form-data` RDF payload decoder (`package:sparql` internal).
*   **Rationale**: Enforces cumulative `maxGraphTriples` and per-part `version=` bounds in place via one `BoundedGraph`, reuses `isValidRfc9110Token`, and formats RDF parse errors via `formatRedactedRdfSyntaxError`.
*   **Proposed Changes**:
    *   Replace duplicate `_isValidHttpToken` / `_isTchar` helpers with `isValidRfc9110Token` from `sparql_base_exception.dart`.
    *   Add `required int maxGraphTriples` to `decodeMultipartBytes` and instantiate one `final stagedGraph = BoundedGraph(maxTriples: maxGraphTriples);`.
    *   Before decoding each part, set `stagedGraph.maxProfile = pinnedVersion` and decode directly into `stagedGraph` (eliminating temporary per-part `InMemoryGraph` staging).
    *   Catch `GraphTripleQuotaExceededException` and throw `GspHttpStatusException(413, 'Multipart upload exceeds maxGraphTriples ($maxGraphTriples).')`.
    *   Catch `FormatException` and throw `GspHttpStatusException(400, formatRedactedRdfSyntaxError(e))`.
    *   Return `stagedGraph.takeInner()`.

#### 19. [gsp_http_client.dart](../../packages/sparql/lib/src/gsp/client/gsp_http_client.dart) (`packages/sparql/lib/src/gsp/client/gsp_http_client.dart`, Modify — Phase 2)

*   **Type / Scope**: Cross-runtime W3C GSP HTTP client implementing `GraphStore`.
*   **Rationale**: Aligns `GspHttpClient` with `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` across synchronous preconditions, `HttpAbortableOperation` deadlines and redirect blocking, `storeBaseIri` credential separation, `defaultHeaders`, `maxGraphTriples`, `4 KiB` keep-alive draining, `readVerified200Body` completeness checks, default-graph `404` enforcement, and nullable `head()` profile mapping.
*   **Proposed Changes**:
    *   Add `static const int defaultMaxGraphTriples = 1000000;`, `final int maxGraphTriples;` (`> 0`, `RangeError`), `final Duration? requestTimeout;` (`> Duration.zero` when non-null, `RangeError`), and `final Map<String, String> defaultHeaders` initialized via `freezeValidatedHttpHeaders(defaultHeaders, 'defaultHeaders')`.
    *   Convert `get`, `head`, `put`, `merge`, `create`, and `delete` into non-`async` outer wrappers accepting `{Duration? timeout, Map<String, String>? headers}` (plus `{Iri? baseIri}` on `create` validated synchronously via `validateMintBaseIri`), keeping async `_encodeGraphPayload` inside the internal worker dispatched via `HttpAbortableOperation`.
    *   Centralize non-success status handling across all six operations in one shared `_throwUnexpectedStatus` helper draining up to `1,024` bytes and populating `location` (`3XX`), `retryAfter` (`429`/`503`), and `allow` (`405`) on `GraphStoreStatusException`.
    *   In `get`, `head`, and `delete`: on `404`, throw via `_throwUnexpectedStatus` when `target is GspDefaultGraphTarget`; when `target is GspNamedGraphTarget`, drain `4 KiB` and return `null` / `GraphDeleteOutcome.notFound`.
    *   In `get`: on `200 OK`, validate `Content-Type` first (cancelling `response.stream` immediately on header errors with `responseBody: ''`), read bytes via `op.readVerified200Body(...)` (`onFormat: (reason) => GraphStoreFormatException(...)`), decode into `BoundedGraph(maxTriples: maxGraphTriples, maxProfile: pinnedVersion)` using `_endpoint.storeBaseIri` for `GspDefaultGraphTarget` (`GraphTripleQuotaExceededException -> GraphStoreQuotaException(limitName: 'maxGraphTriples', ...)`), and return `UnmodifiableGraphView(bounded.takeInner())` (attaching `_excerptFromBytes(bytes)` to body-decode `GraphStoreFormatException`s).
    *   In `head`: on `200 OK`, validate `Content-Type`, drain `4 KiB`, and return `GraphHeadInfo(minimumProfile: pinnedVersion)`.
    *   In `put`, `merge`, `delete`, and `create`: on `create`, validate `201 Location` against `_endpoint.storeBaseIri` first (rejecting missing/invalid `Location`, `resolved.hasUserInfo`, or `resolved == _endpoint.storeBaseIri` with immediate stream cancellation), then drain up to `4 KiB` on `2XX` confirmations.

#### 20. [gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart) (`packages/sparql/lib/src/gsp/server/gsp_http_handler.dart`, Modify — Phase 2)

*   **Type / Scope**: Framework-neutral W3C GSP HTTP server handler.
*   **Rationale**: Fixes trailing `/gsp?` and `/gsp#` routing, `payloadBaseIri` credential isolation, duplicate-header smuggling, non-identity `Content-Encoding` wipes, unprobed `GET`/`HEAD`/`DELETE` bodies, non-timeout stream errors, truncated `PUT`/`POST` overwrites, uploaded-token PII leaks, unbounded `maxGraphTriples`, missing two-stage deadlines, and missing engine/proxy/closed-store exception mapping and `onDiagnostic` telemetry.
*   **Proposed Changes**:
    *   Add `this.maxGraphTriples = defaultMaxGraphTriples` (`> 0`, `RangeError`), `this.requestTimeout` (`> Duration.zero` when non-null, `RangeError`), and `this.onDiagnostic` (`void Function(SparqlServerDiagnostic)?`), storing canonical `_redactedTarget = formatRedactedEndpointTarget(_endpoint.storeUri)`.
    *   Start a `Stopwatch` after the `404` route check; compute `rawUri = requestUri.toString()`, `qIdx = rawUri.indexOf('?')`, and `isBareStoreRoot = isExactStoreRoot && qIdx < 0` for Step 2 unsupported-method `405` (`Allow: POST` vs. `Allow: GET, HEAD, PUT, POST, DELETE`); then reject `rawUri.contains('#')`, `qIdx == rawUri.length - 1` (trailing empty `?`), `directRelPath != null && qIdx >= 0` (Direct `?query`), invalid graph targets, and duplicate `Content-Length`/`Content-Type` headers (`foldServerRequestHeaders`) with `400` (`stage: wireValidation`, `cause: null`) before checking `isBareStoreRoot && method != 'POST' -> 405 Allow: POST`. Set `payloadBaseIri = _endpoint.storeBaseIri` (never raw `storeIri`) on both `isBareStoreRoot` and `GspDefaultGraphTarget()`.
    *   On `GET`, `HEAD`, and `DELETE`: enforce `Content-Length` absent or `0` (`400`) and pre-screen `Accept` on `GET`/`HEAD` (`400`) at `stage: wireValidation`; run the `0`-byte stream probe (`503` on timeout, `400` with `cause: null` on body bytes or non-timeout stream errors at `stage: inboundStream`); check remaining deadline (`503`) and delegate `timeout: remaining` to `store.get` / `store.head` (`stage: gspRead`; when `headInfo != null && headInfo.minimumProfile == null`, pre-check `Accept` at `null` to fail fast on `406` before falling back to `store.get` within the remaining deadline so `HEAD` matches `GET` status and `; version=` headers per W3C GSP §5.6) or `store.delete` (`stage: gspDelete`), keeping absent named-graph `null` / `notFound` `404` responses silent.
    *   On `PUT` and `POST`: reject `hasNonIdentityContentEncoding(contentEncoding)` (`415` at `wireValidation`, `cause: null`), validate `Content-Length` and `Content-Type` (`wireValidation`), read `body` via `readServerRequestStreamBounded` (`503` on timeout, `400`/`413` on overrun, `400` with `cause: null` on non-timeout stream errors at `inboundStream`), verify `expectedLength != null && bytes.length != expectedLength -> 400` (`inboundStream`, `cause: null`) **before** `bytes.isEmpty -> 204`, decode into `BoundedGraph(maxTriples: maxGraphTriples, maxProfile: pinnedVersion)` and unwrap `final graph = bounded.takeInner();` (`413` on triple quota, `400` with `formatRedactedRdfSyntaxError` and `cause: null` on RDF syntax errors at `wireValidation`), and dispatch `store.put`, `store.merge`, or `store.create(graph, baseIri: _endpoint.storeBaseIri, timeout: remaining)` (`stage: gspWrite`), validating `mintedIri.isAbsoluteIri && !mintedIri.hasUserInfo && mintedIri != _endpoint.storeBaseIri` and `mintedIri.toUriString()` (`500` at `gspWrite` if invalid).
    *   Across all HTTP methods, map `SparqlEngineException` via `sparqlEngineExceptionStatusCode`, closed-store `StateError -> 503`, `GraphStoreException` (`400`, `502` including upstream `404` on `put`/`merge`/`create`/`?default`, `503` + sanitized `Retry-After`, `504`), and unexpected `Object -> 500`, invoking `emitServerDiagnostic` synchronously in the caller's `Zone`.

#### 21. [sparql_transport_mode.dart](../../packages/sparql/lib/src/protocol/sparql_transport_mode.dart) (`packages/sparql/lib/src/protocol/sparql_transport_mode.dart`, Create — Phase 3)

*   **Type / Scope**: Public SPARQL 1.2 Protocol client transport-mode enums (re-exported by `protocol_client.dart`).
*   **Rationale**: Lifts `SparqlQueryTransportMode` (with `queryDirect`) and `SparqlUpdateTransportMode` into a standalone protocol module so `sparql_protocol_coding.dart` switches exhaustively on enum values without circular imports.
*   **Proposed Changes**: Move `SparqlQueryTransportMode` (adding `queryDirect` for IETF RFC 10008 HTTP `QUERY` with `application/sparql-query`) and `SparqlUpdateTransportMode` into this file, formatting unimported client class names (`SparqlQueryHttpClient`, `SparqlUpdateHttpClient`) in doc comments using inline code backticks.

#### 22. [sparql_protocol_coding.dart](../../packages/sparql/lib/src/protocol/sparql_protocol_coding.dart) (`packages/sparql/lib/src/protocol/sparql_protocol_coding.dart`, Modify — Phase 3)

*   **Type / Scope**: SPARQL 1.2 Protocol client wire encoder and parameter codec (`package:sparql` internal).
*   **Rationale**: Replaces the three boolean mode flags (`isAuto`, `isGet`, `isPostUrlEncoded`) with exhaustive `switch (mode)` dispatch and encodes `SparqlQueryTransportMode.queryDirect` while keeping `auto` on `GET -> postUrlEncoded`.
*   **Proposed Changes**: Replace boolean mode parameters on `encodeQueryProtocolRequest` and `encodeUpdateProtocolRequest` with `required SparqlQueryTransportMode mode` and `required SparqlUpdateTransportMode mode`, sharing Direct-query encoding across `postDirect` (`method: 'POST'`) and `queryDirect` (`method: 'QUERY'`, dataset IRIs on URL, optional `version=` on `Content-Type: application/sparql-query`, raw UTF-8 query bytes in body).

#### 23. [sparql_query_http_client.dart](../../packages/sparql/lib/src/protocol/sparql_query_http_client.dart) (`packages/sparql/lib/src/protocol/sparql_query_http_client.dart`, Modify — Phase 1/3)

*   **Type / Scope**: Cross-runtime W3C SPARQL 1.2 Protocol HTTP query client.
*   **Rationale**: Wires `HttpAbortableOperation` + `readVerified200Body`, `freezeValidatedHttpHeaders`, `maxGraphTriples` (`BoundedGraph`), `SparqlQueryTransportMode.queryDirect`, and `405` `Allow` header capture.
*   **Proposed Changes**:
    *   `[Phase 1]` Replace `SparqlAbortableOperation` with `HttpAbortableOperation`, use `freezeValidatedHttpHeaders` from `http_transport_utils.dart`, and replace `_verify200ContentLength` + manual `op.readStream` across `.srj` and RDF graph `200 OK` paths (after header-level `Content-Type` validation, preserving `0.3.0`'s `<= 1,024`-byte `responseExcerpt` on `Content-Type` errors) with `op.readVerified200Body(...)` (`onFormat: (reason) => SparqlFormatException(...)`).
    *   `[Phase 3]` Import `SparqlQueryTransportMode` from `sparql_transport_mode.dart`, pass `mode: effectiveMode` to `encodeQueryProtocolRequest`, add `static const int defaultMaxGraphTriples = 1000000;` and `this.maxGraphTriples = defaultMaxGraphTriples` (`> 0`, `RangeError`), decode `CONSTRUCT`, `DESCRIBE`, and graph-returning `query()` payloads into `BoundedGraph(maxTriples: maxGraphTriples, maxProfile: pinnedVersion)` returning `UnmodifiableGraphView(bounded.takeInner())` (`GraphTripleQuotaExceededException -> SparqlQuotaException(limitName: 'maxGraphTriples', ...)`), and pass `allow: code == 405 ? respHeaders['allow'] : null` to `SparqlStatusException`.

#### 24. [sparql_update_http_client.dart](../../packages/sparql/lib/src/protocol/sparql_update_http_client.dart) (`packages/sparql/lib/src/protocol/sparql_update_http_client.dart`, Modify — Phase 1/3)

*   **Type / Scope**: Cross-runtime W3C SPARQL 1.2 Protocol HTTP update client.
*   **Rationale**: Migrates `SparqlUpdateHttpClient` to `HttpAbortableOperation`, `freezeValidatedHttpHeaders`, `sparql_transport_mode.dart`, and `405` `Allow` header capture.
*   **Proposed Changes**:
    *   `[Phase 1]` Replace `SparqlAbortableOperation` with `HttpAbortableOperation` and use `freezeValidatedHttpHeaders` from `http_transport_utils.dart`.
    *   `[Phase 3]` Import `SparqlUpdateTransportMode` from `sparql_transport_mode.dart`, pass `mode: effectiveMode` to `encodeUpdateProtocolRequest`, and pass `allow: code == 405 ? respHeaders['allow'] : null` to `SparqlStatusException`.

#### 25. [service_description_vocab.dart](../../packages/sparql/lib/src/service_description/service_description_vocab.dart) (`packages/sparql/lib/src/service_description/service_description_vocab.dart`, Create — Phase 3)

*   **Type / Scope**: Two-tier `const String` and lazy `IriTerm` W3C SPARQL 1.2 Service Description vocabulary catalogs.
*   **Rationale**: Provides standard W3C Service Description, SPARQL Version, File Format, Entailment Regime, and OWL 2 Profile IRIs matching `package:rdf_dart`'s `RdfIris` / `Rdf` pattern with zero runtime initialization cost when unused.
*   **Proposed Changes**:
    *   `SdIris` (`static const String namespace = 'http://www.w3.org/ns/sparql-service-description#';`) and `Sd`: all 20 properties, 11 classes (`featureClass`, `entailmentRegimeClass`, `graphClass`, `namedGraphClass` for the 4 case-colliding names), and 10 instances (including `sparqlQuery` and `sparqlUpdate`).
    *   `SparqlVersionIris` (`namespace = 'http://www.w3.org/ns/sparql#'`) and `SparqlVersions`: `version10`, `version11`, `version12Basic`, `version12`.
    *   `W3cFormatIris` (`namespace = 'http://www.w3.org/ns/formats/'`) and `W3cFormats`: `formatClass`, `mediaType`, `preferredSuffix`, and 12 RDF/SPARQL format IRIs.
    *   `W3cEntailmentRegimeIris` (`namespace = 'http://www.w3.org/ns/entailment/'`) and `W3cEntailmentRegimes`: 7 W3C entailment regimes.
    *   `Owl2ProfileIris` (`namespace = 'http://www.w3.org/ns/owl-profile/'`) and `Owl2Profiles`: 5 OWL 2 profiles.

#### 26. [service_description_builder.dart](../../packages/sparql/lib/src/service_description/service_description_builder.dart) (`packages/sparql/lib/src/service_description/service_description_builder.dart`, Create — Phase 3)

*   **Type / Scope**: Flat W3C SPARQL 1.2 Service Description RDF `Graph` factory.
*   **Rationale**: Constructs schema-conformant `sd:Service` graphs in Dart while delegating static `sd:Dataset` / `void:*` / `dcat:*` subgraphs to `serviceNode` + `additionalTriples` with zero `package:http` dependency.
*   **Proposed Changes**:
    *   Implement `Graph buildSparqlServiceDescription({required Iri endpointIri, RdfSubject? serviceNode, Iterable<IriTerm> supportedLanguages = const <IriTerm>[], Iterable<IriTerm> supportedVersions = const <IriTerm>[], Iterable<IriTerm> features = const <IriTerm>[], Iterable<IriTerm> resultFormats = const <IriTerm>[], Iterable<IriTerm> inputFormats = const <IriTerm>[], Iterable<IriTerm> extensionFunctions = const <IriTerm>[], Iterable<IriTerm> extensionAggregates = const <IriTerm>[], Iterable<IriTerm> languageExtensions = const <IriTerm>[], Iterable<IriTerm> propertyFeatures = const <IriTerm>[], IriTerm? defaultEntailmentRegime, Iterable<IriTerm> defaultSupportedEntailmentProfiles = const <IriTerm>[], Iterable<Triple> additionalTriples = const <Triple>[]})`.
    *   Validate `endpointIri` via `validateHttpEndpointBase(endpointIri, argName: 'endpointIri', allowQuery: false)` from `../sparql_iri_utils.dart` and throw `ArgumentError.value` when `endpointIri.hasUserInfo` is `true`.
    *   Assert `(subject, Rdf.type, Sd.service)` and `(subject, Sd.endpoint, IriTerm(endpointIri))` on `final subject = serviceNode ?? BlankNode();`, emit configured `sd:*` triples (including `(fn, Rdf.type, Sd.function)` for `extensionFunctions` and `(agg, Rdf.type, Sd.aggregate)` for `extensionAggregates`), insert `additionalTriples`, and return `UnmodifiableGraphView`.

#### 27. [service_description.dart](../../packages/sparql/lib/service_description.dart) (`packages/sparql/lib/service_description.dart`, Create — Phase 3)

*   **Type / Scope**: Eighth public barrel of `package:sparql`.
*   **Rationale**: Exposes Service Description vocabularies and `buildSparqlServiceDescription` in an isolated entry point free of `package:http`, `package:http_parser`, HTTP clients/servers, `.srj`, and RDF text-codec imports.
*   **Proposed Changes**: Reference `[Sd]`, `[SparqlVersions]`, `[W3cFormats]`, `[W3cEntailmentRegimes]`, `[Owl2Profiles]`, and `[buildSparqlServiceDescription]` in `[...]` brackets inside the `///` library doc comment (satisfying `dart analyze --fatal-infos` `unused_import`), and pair `import` and `export` directives for `SdIris`, `Sd`, `SparqlVersionIris`, `SparqlVersions`, `W3cFormatIris`, `W3cFormats`, `W3cEntailmentRegimeIris`, `W3cEntailmentRegimes`, `Owl2ProfileIris`, `Owl2Profiles`, and `buildSparqlServiceDescription` with `{@canonicalFor}` tags on all 11 symbols.

#### 28. [sparql_http_handler.dart](../../packages/sparql/lib/src/protocol/server/sparql_http_handler.dart) (`packages/sparql/lib/src/protocol/server/sparql_http_handler.dart`, Modify — Phase 1/3)

*   **Type / Scope**: Framework-neutral W3C SPARQL 1.2 Protocol HTTP server handler.
*   **Rationale**: Adds RFC 10008 HTTP `QUERY` support (read-only with single-pass pre-body URL dataset & `Accept` screening), non-identity `Content-Encoding` rejection, opt-in `Graph? serviceDescription` (`null` default) serving on bare `GET` and `HEAD`, `cause: null` on pre-dispatch `4xx` stream errors, and shared `SparqlServerDiagnostic` `stage` + `elapsed` telemetry without importing `service_description.dart`.
*   **Proposed Changes**:
    *   `[Phase 1]` Replace inline `SparqlServerDiagnostic` and private framing/stream/status helpers with `../../sparql_engine_exception.dart`, `../../http/sparql_server_diagnostic.dart`, and `../../http/server_framing_utils.dart`; start a `Stopwatch` unconditionally after `404` route matching **and** replace `if (stopwatch != null)` guards around `requestTimeout! - stopwatch.elapsed` (`L1251-L1263`, `L1386-L1398`) with `if (requestTimeout != null)`; track `activeStage` across `handle()` and pass `stage`, `stopwatch.elapsed`, and `cause: null` (on all pre-dispatch `4xx` wire/stream/payload errors, including `L412-L420` and `L578-L586`) to `_errorResponse` via `emitServerDiagnostic`.
    *   `[Phase 3]` Add optional `Graph? serviceDescription` (`null` default): when non-null, validate `graphCodecs.isNotEmpty` (`ArgumentError`) and `serviceDescription.length <= defaultMaxGraphTriples` (`1,000,000`, `ArgumentError`), copy `serviceDescription.triples` into a private detached `InMemoryGraph` `snapshot` (exposing `UnmodifiableGraphView(snapshot)`), and verify at least one `(_, IriTerm.parse('http://www.w3.org/ns/sparql-service-description#endpoint'), IriTerm(_endpoint.endpointBaseIri))` triple exists (`ArgumentError`), where `_endpoint.endpointBaseIri = stripUriUserInfoQueryAndFragment(endpointIri)`.
    *   `[Phase 3]` Update Step 2 HTTP method gate per Technical Plan §5 (`Allow: GET, HEAD, POST, QUERY` whenever `queryExecutor != null`; `Allow: POST` on update-only without `serviceDescription`; `Allow: GET, HEAD, POST` on update-only with `serviceDescription`).
    *   `[Phase 3]` On `GET`/`HEAD` (with `final qIdx = rawUri.indexOf('?');`):
        *   After `#fragment` rejection, single-pass header fold, and `Content-Length` absent/`0` validation: when `qIdx < 0` and `serviceDescription != null`, negotiate `acceptHeader` against `graphCodecs` and `snapshot.minimumProfile` (`400`/`406` + `Vary: Accept` at `stage: serviceDescription`), run the `0`-byte stream probe (`stage: inboundStream`), and return `200 OK` with `Vary: Accept` and `codec.encodeUtf8Stream(snapshot)` (empty stream on `HEAD`).
        *   When `queryExecutor == null` and `qIdx >= 0`, immediately return `400 Bad Request` (`stage: wireValidation`) before parameterized `GET`/`HEAD` query parsing (preventing null-dereference on `GET /update?query=...` and satisfying `:bad_update_get`).
    *   `[Phase 3]` On `POST` and `QUERY`: reject `hasNonIdentityContentEncoding(contentEncoding)` (`415` at `stage: wireValidation`, `cause: null`); reject `ProtocolContentTypeDirectUpdate` when `method == 'QUERY'` or `updateExecutor == null` (`415`); validate and parse URL dataset `Iri` lists (`maxDatasetIris -> 413`) and run full `_preScreenQueryAccept` (`400` and `406` with `Vary: Accept` at `stage: wireValidation` when `ctResolution is ProtocolContentTypeDirectQuery || method == 'QUERY' || updateExecutor == null`) in a single pass **before** reading the request stream (reusing the parsed URL dataset lists after body decode and retaining post-body `_preScreenQueryAccept` at `stage: wireValidation` on unified `POST` `FormUrlEncoded` once `formQuery != null`); reject `update=` and `using-*` form parameters when `method == 'QUERY'` (`400`, emitting a `QUERY`-specific diagnostic when `query=` is absent); and interpolate `$method` across all diagnostic messages.

#### 29. [sparql.dart](../../packages/sparql/lib/sparql.dart) (`packages/sparql/lib/sparql.dart`, Modify — Phase 1/2/3)

*   **Type / Scope**: Pure-contract public barrel.
*   **Rationale**: Exports `GraphStoreTimeoutException` and updates `SparqlException` and `SparqlEngineException` to their neutral `lib/src/` origins.
*   **Proposed Changes**:
    *   `[Phase 1]` Pair `import` and `export` of `SparqlException` from `src/sparql_base_exception.dart` and `SparqlEngineException` (+ 6 subtypes) from `src/sparql_engine_exception.dart`, updating `{@canonicalFor sparql_base_exception.SparqlException}`.
    *   `[Phase 2]` Add `GraphStoreTimeoutException` to `src/gsp/gsp_exception.dart` exports and add `{@canonicalFor gsp_exception.GraphStoreTimeoutException}`.
    *   `[Phase 3]` Mention `package:sparql/service_description.dart` in the `///` library doc comment.

#### 30. [gsp.dart](../../packages/sparql/lib/gsp.dart) (`packages/sparql/lib/gsp.dart`, Modify — Phase 1/2)

*   **Type / Scope**: Transport-free GSP + `InMemoryGraphStore` public barrel.
*   **Rationale**: Re-exports `GraphStoreTimeoutException` and sources `SparqlException` from `src/sparql_base_exception.dart` (eliminating `src/protocol/` imports from `gsp.dart`).
*   **Proposed Changes**:
    *   `[Phase 1]` Replace `export 'src/protocol/sparql_exception.dart'` with `export 'src/sparql_base_exception.dart'`.
    *   `[Phase 2]` Add `GraphStoreTimeoutException` to `export 'src/gsp/gsp_exception.dart'` `show` list.

#### 31. [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart) (`packages/sparql/lib/gsp_client.dart`, Modify — Phase 1/2)

*   **Type / Scope**: Client-only GSP public barrel.
*   **Rationale**: Re-exports `GraphStoreTimeoutException`, removes `src/protocol/` `export`, and adds canonical dartdoc ownership for `GspHttpClient` and `GspAddressingMode`.
*   **Proposed Changes**:
    *   `[Phase 1]` Replace `export 'src/protocol/sparql_exception.dart'` with `export 'src/sparql_base_exception.dart'`, keep `{@canonicalFor rdf_graph_media_codec.RdfGraphMediaCodec}`, and **add** `{@canonicalFor gsp_http_client.GspAddressingMode}` and `{@canonicalFor gsp_http_client.GspHttpClient}` (`src/gsp/client/gsp_http_client.dart` is imported on line 15).
    *   `[Phase 2]` Add `GraphStoreTimeoutException` to `export 'src/gsp/gsp_exception.dart'`.

#### 32. [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart) (`packages/sparql/lib/gsp_server.dart`, Modify — Phase 1/2)

*   **Type / Scope**: Server-only GSP public barrel.
*   **Rationale**: Exposes `GraphStoreTimeoutException`, `SparqlServerDiagnostic`, `SparqlDiagnosticStage`, and `SparqlEngineException` (+ 6 subtypes) without importing `src/protocol/` or triggering `unused_import` errors.
*   **Proposed Changes**:
    *   `[Phase 1]` Replace `export 'src/protocol/sparql_exception.dart'` with `export 'src/sparql_base_exception.dart'`, and add `export`-only directives (no unused `import`s) for `SparqlServerDiagnostic` and `SparqlDiagnosticStage` (`src/http/sparql_server_diagnostic.dart`) and `SparqlEngineException` + 6 subtypes (`src/sparql_engine_exception.dart`), keeping `{@canonicalFor}` strictly on `GspHttpHandler` and `GspResponse`.
    *   `[Phase 2]` Add `GraphStoreTimeoutException` to `export 'src/gsp/gsp_exception.dart'`.

#### 33. [protocol_client.dart](../../packages/sparql/lib/protocol_client.dart) (`packages/sparql/lib/protocol_client.dart`, Modify — Phase 1/3)

*   **Type / Scope**: Client-only SPARQL 1.2 Protocol public barrel.
*   **Rationale**: Re-exports `SparqlException` from `src/sparql_base_exception.dart` and `SparqlQueryTransportMode` (including `queryDirect`) / `SparqlUpdateTransportMode` from `src/protocol/sparql_transport_mode.dart`.
*   **Proposed Changes**:
    *   `[Phase 1]` Replace `export 'src/protocol/sparql_exception.dart' show SparqlException, ...` with `export 'src/sparql_base_exception.dart' show SparqlException;` plus `export 'src/protocol/sparql_exception.dart' show ...`.
    *   `[Phase 3]` Pair `import` and `export` of `SparqlQueryTransportMode` and `SparqlUpdateTransportMode` from `src/protocol/sparql_transport_mode.dart` (removing them from the `sparql_*_http_client.dart` exports), updating `{@canonicalFor sparql_transport_mode.SparqlQueryTransportMode}` and `{@canonicalFor sparql_transport_mode.SparqlUpdateTransportMode}`.

#### 34. [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) (`packages/sparql/lib/protocol_server.dart`, Modify — Phase 1)

*   **Type / Scope**: Server-only SPARQL 1.2 Protocol public barrel.
*   **Rationale**: Exports `SparqlException`, relocated `SparqlEngineException`, and `SparqlServerDiagnostic` + `SparqlDiagnosticStage` with canonical dartdoc ownership.
*   **Proposed Changes**: Export `SparqlException` from `src/sparql_base_exception.dart`, update `import`/`export` of `SparqlEngineException` (+ 6 subtypes) to `src/sparql_engine_exception.dart`, pair `import` and `export` of `SparqlServerDiagnostic` + `SparqlDiagnosticStage` from `src/http/sparql_server_diagnostic.dart` (referencing `[SparqlDiagnosticStage]` in the `///` doc comment alongside `[SparqlServerDiagnostic]`), and update `{@canonicalFor sparql_server_diagnostic.SparqlServerDiagnostic}` and `{@canonicalFor sparql_server_diagnostic.SparqlDiagnosticStage}`.

#### 35. [gsp_store_test.dart](../../packages/sparql/test/gsp_store_test.dart) (`packages/sparql/test/gsp_store_test.dart`, Modify — Phase 2)

*   **Type / Scope**: Cross-runtime unit tests for `GraphHeadInfo`, `InMemoryGraphStore`, and `GraphStoreException`.
*   **Rationale**: Aligns existing GSP contract assertions with nullable `GraphHeadInfo.minimumProfile`, synchronous `InMemoryGraphStore` preconditions, credential-free `baseIri` validation, `GraphStoreTimeoutException`, and constructor-level URL redaction.
*   **Proposed Changes**:
    *   Update `const GraphHeadInfo()` default assertion (`isNull`, `'GraphHeadInfo(minimumProfile: null)'`) and update lines `52-79` (`GraphHeadInfo` equality/hashCode for `null` vs. `rdf11`).
    *   Update line `496` (`ex.redactedTarget == 'https://***@store.example/gsp'`) for constructor-level `?query` stripping, and add direct-instantiation tests covering relative `Location` `?token=SECRET` stripping (including query-only `Location: '?token=SECRET' -> null`), whitespace-only `retryAfter -> null`, `allow`, and `responseExcerpt`.
    *   Migrate closed-store `StateError` and empty-graph `create` `ArgumentError` checks from `await expectLater(store.op(...), ...)` to synchronous `expect(() => store.op(...), ...)`.
    *   Add tests for `timeout <= Duration.zero` synchronous `RangeError`, `InMemoryGraphStore(baseIri: ...)` and `create(baseIri: ...)` rejecting `userInfo` synchronously with `ArgumentError`, per-call `create(baseIri: ...)` minting override (both with and without trailing `'/'`), and `GraphStoreTimeoutException` in the exhaustive `GraphStoreException` switch.

#### 36. [gsp_iri_and_negotiation_test.dart](../../packages/sparql/test/gsp_iri_and_negotiation_test.dart) (`packages/sparql/test/gsp_iri_and_negotiation_test.dart`, Modify — Phase 2)

*   **Type / Scope**: Cross-runtime GSP IRI coding, `Accept` negotiation, and `GspHttpClient` wire/quota test suite.
*   **Rationale**: Verifies `ValidatedStoreEndpoint.storeBaseIri` credential isolation, nullable `minimumProfile` negotiation, default-graph `404` rejection, and `0.4.0` `GspHttpClient` transport, timeout, header, redirect, keep-alive drain, and `readVerified200Body` defenses.
*   **Proposed Changes**:
    *   Migrate `directClient.create(Graph())` and closed `sharedGsp.get(...)` checks to synchronous `expect(() => ..., ...)`, and add `negotiateOutboundCodec(..., null)` tests (absent `Accept`, unpinned `Accept`, and `version=`-pinned `Accept`).
    *   Test `GspHttpClient` configured with `userInfo` in `storeIri`: verify `get(defaultGraph)` decodes relative `<IRIREF>` terms without `userInfo`, `create` resolves relative `201 Location: /gsp/g1` without `userInfo` (while rejecting self-referential `Location: https://internal.example.org/gsp`), and `GspAddressingMode.direct` routes credential-free named-graph IRIs while preserving `storeUri` wire credentials.
    *   Test `get`, `head`, and `delete` throwing `GraphStoreStatusException(404)` on `GspDefaultGraphTarget` while returning `null` / `notFound` on `GspNamedGraphTarget`.
    *   Test `head()` returning `minimumProfile: null` on unparameterized `Content-Type` and `RdfVersionProfile` when `version=` is present, `followRedirects = false` (`302` `location`), `requestTimeout` and per-call `timeout` (`GraphStoreTimeoutException`, `timeout <= Duration.zero` synchronous `RangeError`), `defaultHeaders` and per-call `headers` validation + `Accept`/`Content-Type` precedence, `405` sanitized `allow`, `4 KiB` bounded confirmation draining, and `200 OK` `Content-Length` shortfall (`GraphStoreTransportException` on `@TestOn('vm')`), overrun (`GraphStoreFormatException` on `@TestOn('vm')`), `Content-Encoding: gzip` bypass, and Browser CORS compressed `Content-Length` without `Content-Encoding` (`@TestOn('browser')`) decoding without throwing a `Content-Length` mismatch exception.

#### 37. [gsp_multipart_and_quotas_test.dart](../../packages/sparql/test/gsp_multipart_and_quotas_test.dart) (`packages/sparql/test/gsp_multipart_and_quotas_test.dart`, Modify — Phase 2)

*   **Type / Scope**: Cross-runtime `GspHttpHandler` multipart, framing, and quota test suite.
*   **Rationale**: Updates `_SpyGraphStore` for `GraphStore` `0.4.0` signatures and verifies `BoundedGraph` (`maxGraphTriples` + cross-part duplicate deduplication on `version=1.1` parts), `256` nesting depth, trailing `/gsp?` & `/gsp#` fixes, duplicate-header and `Content-Encoding` rejection, `GET`/`HEAD`/`DELETE` body and stream-error rejection, truncated `PUT`/`POST` rejection, and coordinate-only RDF diagnostics.
*   **Proposed Changes**:
    *   Update `_SpyGraphStore` methods to accept `{Duration? timeout}` and `{Iri? baseIri, Duration? timeout}`.
    *   Add tests for single-part and cumulative multi-part `maxGraphTriples` overflow (`413` on `GspHttpHandler`, `GraphStoreQuotaException(limitName: 'maxGraphTriples')` on `GspHttpClient`), plus a multi-part test where a `version=1.1` part repeats ground triples already staged at `maxGraphTriples` (`201`/`204`, zero false `413`).
    *   Add tests for `256`-deep vs. `257`-deep `TripleTerm` and Turtle collection bounds, `POST /gsp? -> 400` and `POST /gsp# -> 400` (zero graphs minted), `GET /gsp? -> 400`, `PATCH /gsp? -> 405`, and preserved `PATCH /gsp#frag -> 405 Allow: POST` (`L519-L526`).
    *   Add tests for `Content-Encoding: gzip` on `PUT /gsp?default` (including `Content-Length: 0`) and `POST /gsp` returning `415` (`stage: wireValidation`, preserving existing default-graph triples), duplicate `Content-Length`/`Content-Type` (`400`), non-empty `GET`/`HEAD`/`DELETE` body (`400`), mid-stream `HttpException` (`400` with `cause == null` at `inboundStream`), stalled stream (`503` at `inboundStream`), `PUT`/`POST` `Content-Length: 100` closing at `0` bytes (`400`, never `204`), and `onDiagnostic` verifying malformed Turtle containing `"SSN-123-45-6789"` and undeclared prefix `secret_tenant:x` emits `cause == null` and only numeric `(line L, column C, offset O)` coordinates in `diagnostic.message`.

#### 38. [gsp_client_server_test.dart](../../packages/sparql/test/gsp_client_server_test.dart) (`packages/sparql/test/gsp_client_server_test.dart`, Modify — Phase 2)

*   **Type / Scope**: End-to-end in-memory `GspHttpClient <-> GspHttpHandler` integration, proxy, and diagnostic test suite.
*   **Rationale**: Validates shared-store `create(baseIri: storeBaseIri)` and `payloadBaseIri` credential isolation, nullable `HEAD` profile serving, local engine vs. upstream proxy error mapping (including `?default` `404 -> 502`), canonical `storeIri` `redactedTarget`, and synchronous caller-`Zone` diagnostics.
*   **Proposed Changes**:
    *   Test shared store configured with `/sparql` `baseIri` mounted behind `GspHttpHandler` at `/store` (including `storeIri` with `userInfo`) minting credential-free `https://example.org/store/<id>` on `POST /store` and resolving relative `<#item>` IRIs on `POST /store` and `PUT /store?default` without `userInfo`.
    *   Test custom `GraphStore` returning `GraphHeadInfo(minimumProfile: null)` on `HEAD`, closed-store `StateError -> 503`, and all 6 `SparqlEngineException` subtypes mapped to `400`/`500`/`503`.
    *   Test gateway `GspHttpHandler(store: GspHttpClient(...))` mapping upstream `404` on `put`, `merge`, `create`, and `?default` (`get`/`head`/`delete`) to `502` (emitting `onDiagnostic`) while keeping absent named-graph `404` on `get`/`head`/`delete` silent.
    *   Test canonical `storeIri` `redactedTarget` on Direct `/store/<child>` errors, `elapsed` and `stage` accuracy across `wireValidation`, `inboundStream`, `gspRead`, `gspWrite`, and `gspDelete`, and `runZoned(..., zoneValues: {#traceId: 'req-42'})` synchronous caller-`Zone` correlation inside `onDiagnostic`.

#### 39. [sparql_contracts_and_escaping_test.dart](../../packages/sparql/test/sparql_contracts_and_escaping_test.dart) (`packages/sparql/test/sparql_contracts_and_escaping_test.dart`, Modify — Phase 1/2)

*   **Type / Scope**: Pure-contract, `encodeSparqlTerm`, `BoundedGraph`, and exception redaction unit tests.
*   **Rationale**: Verifies Phase 1 `BoundedGraph` and `sparql_base_exception.dart` helpers, and Phase 2 `GraphStoreTimeoutException` + constructor-level URL/header stripping across all exception hierarchies.
*   **Proposed Changes**:
    *   `[Phase 1]` Add unit tests for `BoundedGraph` (`maxTriples` overflow, duplicate non-charging, `maxProfile` `FormatException`, `addAll`, `mergeFrom` `UnsupportedError`, `takeInner()`) and `sanitizeInboundAllowHeader` / `formatRedactedLocationHeader` / `sanitizeInboundRetryAfterField`.
    *   `[Phase 2]` Add `GraphStoreTimeoutException` to `SparqlException` / `GraphStoreException` exhaustive switch tests, test direct instantiation of `GraphStore*Exception` and `Sparql*Exception` with unstripped `target`, relative `location: '/store?token=SECRET#frag'`, and embedded `cause` URLs (`?apikey=SECRET`), and test `allow` sanitization and rendering on `SparqlStatusException` and `GraphStoreStatusException`.

#### 40. [protocol_client_test.dart](../../packages/sparql/test/protocol_client_test.dart) (`packages/sparql/test/protocol_client_test.dart`, Modify — Phase 3)

*   **Type / Scope**: Cross-runtime `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` unit and wire test suite.
*   **Rationale**: Tests `SparqlQueryTransportMode.queryDirect`, `405` `allow` sanitization, `maxGraphTriples` on graph queries, and `readVerified200Body` VM truncation/overrun and Browser CORS decompression handling.
*   **Proposed Changes**:
    *   Test `queryDirect` sending HTTP `'QUERY'` with `Content-Type: application/sparql-query` (and `; version=1.2` when `version` is set), preserving static base query parameters + `default-graph-uri` / `named-graph-uri` on the URL, while `auto` stays `GET -> postUrlEncoded`.
    *   Test `405` responses populating sanitized `SparqlStatusException.allow` (and dropping control-character-injected `Allow` values to `null`) on both query and update clients.
    *   Test `maxGraphTriples` aborting oversized `CONSTRUCT` responses with `SparqlQuotaException(limitName: 'maxGraphTriples')`.
    *   Test `200 OK` `.srj` and Turtle responses with truncated `Content-Length` throwing `SparqlTransportException` (`@TestOn('vm')`), overruns throwing `SparqlFormatException` (`@TestOn('vm')`), and `Content-Encoding: gzip` + Browser CORS compressed `Content-Length` without `Content-Encoding` (`@TestOn('browser')`) decoding without throwing a `Content-Length` mismatch exception.

#### 41. [protocol_server_test.dart](../../packages/sparql/test/protocol_server_test.dart) (`packages/sparql/test/protocol_server_test.dart`, Modify — Phase 1/3)

*   **Type / Scope**: Cross-runtime `SparqlHttpHandler` wire, proxy, timeout, HTTP `QUERY`, Service Description routing, and diagnostic test suite.
*   **Rationale**: Verifies Phase 1 `SparqlServerDiagnostic` `stage`/`elapsed` fields, updates Phase 3 `405` assertions on query-capable endpoints for `QUERY`, and tests HTTP `QUERY` read-only enforcement, `Content-Encoding` rejection, single-pass pre-body URL/`Accept` screening, and bare vs. `?`-parameterized `GET`/`HEAD` Service Description routing.
*   **Proposed Changes**:
    *   `[Phase 1]` Assert `SparqlServerDiagnostic.stage`, `elapsed`, `toString()`, `cause == null` on pre-dispatch `4xx` stream errors, and synchronous caller-`Zone` (`Zone.current[#requestId]`) correlation across `wireValidation`, `inboundStream`, `query`, and `update` (including when `requestTimeout == null`).
    *   `[Phase 3]` Update `405` `Allow` header expectations on query-capable `SparqlHttpHandler` instances from `'GET, HEAD, POST'` to `'GET, HEAD, POST, QUERY'`, and remove `'QUERY'` from `unifiedHandler`'s `disallowed` loop at line `328` (updating `diagnostics.length` at line `339` from `4` to `3`, while keeping `'QUERY'` in `updateOnlyHandler`'s disallowed list at line `343`).
    *   `[Phase 3]` Add HTTP `QUERY` and `POST` framing tests: direct `application/sparql-query` and form `application/x-www-form-urlencoded` queries (`SELECT`, `ASK`, `CONSTRUCT`), URL + form dataset merging, `415` (`stage: wireValidation`) on non-identity `Content-Encoding: gzip` across `POST` and `QUERY`, pre-body URL dataset IRI (`400`/`413`) and `Accept` (`400`/`406` at `stage: wireValidation`) rejection (verifying an oversized or stalled `body` is never read), `415` on `QUERY` with `application/sparql-update` even when `updateExecutor != null`, `400` on `QUERY` with `update=` or `using-*` (and missing `query=` emitting a `QUERY`-accurate diagnostic) even when `updateExecutor != null`, `405` on `QUERY` against an update-only endpoint, and `$method` (`'QUERY'`) interpolation in `SparqlServerDiagnostic.message`.
    *   `[Phase 3]` Add bare-endpoint matrix tests across `/sparql`, `/sparql?`, `/sparql?query=`, and `/sparql?default-graph-uri=https://example.org/g` with `serviceDescription: null` (`400` across all four) vs. `serviceDescription != null`:
        *   `200 OK` on bare `GET /sparql` and `HEAD /sparql` across query-only, update-only (`Allow: GET, HEAD, POST`), and unified handlers.
        *   `400 Bad Request` (`stage: wireValidation`) on `/sparql?`, `/sparql?default-graph-uri=...`, update-only `GET /update?update=...` (`:bad_update_get`), update-only `GET /update?query=ASK%20%7B%7D` and `HEAD /update?query=ASK%20%7B%7D`, and non-zero `Content-Length`; `400 Bad Request` (`stage: query`, `cause is SparqlSyntaxException`) on `/sparql?query=` empty-query syntax failure; and `400 Bad Request` (`stage: inboundStream`, `cause == null`) on non-empty `GET` body.
        *   `406 Not Acceptable` with `Vary: Accept` (`stage: serviceDescription`) on bare `GET /sparql` with `Accept: application/sparql-results+json`.

#### 42. [service_description_test.dart](../../packages/sparql/test/service_description_test.dart) (`packages/sparql/test/service_description_test.dart`, Create — Phase 3)

*   **Type / Scope**: Self-contained cross-runtime unit and W3C `sparql11/service-description/manifest.ttl` conformance test suite (zero codegen and zero `./specs/` filesystem reads).
*   **Rationale**: Validates `package:sparql/service_description.dart` vocabularies, `buildSparqlServiceDescription` edge cases, `.ttl`-loaded Service Description serving, and all three declarative W3C Service Description conformance tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Proposed Changes**:
    *   Verify every constant in `SdIris`/`Sd`, `SparqlVersionIris`/`SparqlVersions`, `W3cFormatIris`/`W3cFormats`, `W3cEntailmentRegimeIris`/`W3cEntailmentRegimes`, and `Owl2ProfileIris`/`Owl2Profiles` (`namespace` and `IriTerm.value == const String`).
    *   Verify `buildSparqlServiceDescription` rejects `userInfo`, `?query`, `#fragment`, non-`http(s)` schemes, and `.` / `..` dot segments with `ArgumentError`; returns an `UnmodifiableGraphView`; types `extensionFunctions` as `sd:Function` and `extensionAggregates` as `sd:Aggregate`; and links custom `sd:defaultDataset` / `void:triples` triples via an explicit `serviceNode`.
    *   Verify `SparqlHttpHandler` construction rejects `serviceDescription` when `graphCodecs` is empty, when `serviceDescription.length > 1,000,000` (`defaultMaxGraphTriples`), or when `(_, sd:endpoint, <endpointBaseIri>)` is absent (including matching credential-free `endpointBaseIri` when `SparqlHttpHandler.endpointIri` contains `userInfo`), and verify mutating the caller's input `Graph` after constructing `SparqlHttpHandler` does not alter served responses.
    *   Execute all **3 W3C `sparql11/service-description/manifest.ttl` conformance tests** directly in Dart against `SparqlHttpHandler` (both `buildSparqlServiceDescription`-generated and `.ttl`-decoded graphs across Turtle and N-Triples negotiation):
        1.  `:returns-rdf` (bare `GET` on endpoint with RDF `Accept` returns `200 OK` valid RDF graph);
        2.  `:has-endpoint-triple` (decoded graph contains `?service sd:endpoint <endpointBaseIri>`);
        3.  `:conforms-to-schema` (self-contained ~30-line static predicate/class audit verifying: `?service a sd:Service`; every predicate in `SdIris.namespace` belongs to the 20 standard `sd:` properties; every `sd:*` triple object is non-`Literal` `RdfSubject`, with `sd:endpoint` and `sd:name` objects `IriTerm`; every `sd:Dataset` resource has `sd:defaultGraph` and every `sd:NamedGraph` resource has `sd:name`; and explicit plus domain/range-implied `sd:*` types—with `sd:Dataset -> sd:GraphCollection` and `{sd:Language, sd:Function, sd:Aggregate, sd:EntailmentRegime, sd:EntailmentProfile} -> sd:Feature` superclass propagation—satisfy W3C Service Description §4.2–§4.4 without pairwise disjoint class collisions across `{sd:Service, sd:Feature, sd:GraphCollection, sd:Graph, sd:NamedGraph, format:Format}` and `{sd:Language, sd:Function, sd:Aggregate, sd:EntailmentRegime, sd:EntailmentProfile}`).

#### 43. [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) (`packages/sparql/test/tree_shaking_smoke_test.dart`, Modify — Phase 2/4)

*   **Type / Scope**: VM-driven `dart compile js -O1` dead-code elimination verification suite (`@TestOn('vm')`).
*   **Rationale**: Updates the pure-contract probe for nullable `GraphHeadInfo.minimumProfile` and verifies `service_description.dart`, `gsp_server.dart`, and `protocol_server.dart` bundle isolation without short-substring or top-level inlining false failures.
*   **Proposed Changes**:
    *   `[Phase 2]` Update line 65 from `head.minimumProfile.index + 1` to `(head?.minimumProfile?.index ?? -1) + 1`.
    *   `[Phase 4]` Add a `dart compile js -O1` test importing only `package:sparql/service_description.dart`, calling `buildSparqlServiceDescription(...)`, and printing a tear-off (`print('$buildSparqlServiceDescription:${desc.length}')`), asserting `'buildSparqlServiceDescription'`, `'http://www.w3.org/ns/sparql-service-description#'`, and `'SPARQLQuery'` are retained while `ClientException`, `StreamedResponse`, `MediaType`, `CaseInsensitiveMap`, `SparqlHttpHandler`, `GspHttpHandler`, `SparqlQueryHttpClient`, `SparqlJsonResultsEncoder`, `SparqlJsonResultsDecoder`, `TurtleDecoder`, `TurtleEncoder`, `NTriplesDecoder`, `NTriplesEncoder`, and `InMemoryDataset` are excluded.
    *   `[Phase 4]` Add a `dart compile js -O1` test importing `package:sparql/gsp_server.dart` (`GspHttpHandler` + `SparqlServerDiagnostic`), asserting `SparqlHttpHandler`, `SparqlJsonResultsEncoder`, `SparqlJsonResultsDecoder`, `SparqlQueryHttpClient`, and `buildSparqlServiceDescription` are excluded.
    *   `[Phase 4]` Assert `'buildSparqlServiceDescription'`, `'SPARQL11Query'`, `'EntailmentProfile'`, and `'http://www.w3.org/ns/formats/'` are excluded in the existing `protocol_server.dart` tests (including `graphCodecs: const []` continuing to eliminate `TurtleEncoder` and `NTriplesEncoder`).

#### 44. [sparql_protocol_example.dart](../../packages/sparql/example/sparql_protocol_example.dart) (`packages/sparql/example/sparql_protocol_example.dart`, Modify — Phase 4)

*   **Type / Scope**: Runnable `package:sparql` SPARQL Protocol client/server example.
*   **Rationale**: Demonstrates opt-in W3C Service Description construction and serving alongside RFC 10008 HTTP `QUERY` (`SparqlQueryTransportMode.queryDirect`), explicit `requestTimeout`, and `SparqlServerDiagnostic` `stage`/`elapsed` inspection.
*   **Proposed Changes**: Import `package:sparql/service_description.dart`, construct a Service Description graph with `buildSparqlServiceDescription`, pass `serviceDescription` and `requestTimeout` to `SparqlHttpHandler`, perform a bare `GET` discovery check, and execute a query using `transportMode: SparqlQueryTransportMode.queryDirect`.

#### 45. [gsp_example.dart](../../packages/sparql/example/gsp_example.dart) (`packages/sparql/example/gsp_example.dart`, Modify — Phase 2)

*   **Type / Scope**: Runnable `package:sparql` GSP client/server example.
*   **Rationale**: Demonstrates `0.4.0` `GspHttpHandler` quotas/diagnostics (`maxGraphTriples`, `requestTimeout`, `onDiagnostic` reading `stage` and `elapsed`), `GspHttpClient` per-call `timeout`/`headers`, and nullable `GraphHeadInfo.minimumProfile`.
*   **Proposed Changes**: Configure `requestTimeout`, `maxGraphTriples`, and `onDiagnostic` on `GspHttpHandler`, pass `timeout` on `GspHttpClient` calls, and read `headInfo?.minimumProfile?.label ?? 'unindexed'`.

#### 46. [pubspec.yaml](../../packages/sparql/pubspec.yaml) (`packages/sparql/pubspec.yaml`, Modify — Phase 4)

*   **Type / Scope**: `package:sparql` package manifest.
*   **Rationale**: Advances `package:sparql` to `0.4.0` for the frozen `GraphStore` contract, HTTP `QUERY`, Service Description, and GSP hardening release without adding dependencies.
*   **Proposed Changes**: Update `version: 0.3.0` to `version: 0.4.0` and update `description` to list W3C SPARQL 1.2 Protocol (including HTTP `QUERY`), Service Description, Query Results JSON (`.srj`), and Graph Store Protocol clients, servers, and contracts.

#### 47. [CHANGELOG.md](../../packages/sparql/CHANGELOG.md) (`packages/sparql/CHANGELOG.md`, Modify — Phase 4)

*   **Type / Scope**: `package:sparql` release changelog.
*   **Rationale**: Documents all user-facing `0.4.0` additions, breaking pre-`1.0` `GraphStore` / `GraphStoreException` updates, and security/wire fixes.
*   **Proposed Changes**:
    *   Prepend a `## 0.4.0` entry with bulleted user-facing changes:
        *   New `package:sparql/service_description.dart` barrel (W3C Service Description, SPARQL Version, Format, Entailment Regime, and OWL 2 Profile vocabularies + `buildSparqlServiceDescription`) and opt-in `SparqlHttpHandler.serviceDescription` serving on bare `GET` and `HEAD`.
        *   IETF RFC 10008 HTTP `QUERY` support on `SparqlHttpHandler` and opt-in `SparqlQueryTransportMode.queryDirect` on `SparqlQueryHttpClient`, plus sanitized `405` `allow` header capture on `SparqlStatusException` and `GraphStoreStatusException`.
        *   Frozen `GraphStore` `0.4.0` signatures: nullable `GraphHeadInfo.minimumProfile`, per-call `{Duration? timeout}` across all operations, `{Iri? baseIri, Duration? timeout}` on `create`, and synchronous non-`async` precondition checks on `InMemoryGraphStore` and `GspHttpClient`.
        *   Two-axis RDF graph decoding bounds (`maxGraphTriples = 1,000,000` default and `256` container/`TripleTerm` nesting depth) across GSP and SPARQL `CONSTRUCT`/`DESCRIBE` HTTP paths.
        *   `GspHttpClient` and `GspHttpHandler` deadlines (`GraphStoreTimeoutException`), redirect blocking, `defaultHeaders` and per-call `headers`, `4 KiB` keep-alive draining, `storeBaseIri` credential isolation, default-graph `404` rejection, duplicate-header and trailing-`?`/`#` framing checks, coordinate-only RDF syntax diagnostics, and non-browser `200 OK` post-EOF `Content-Length` completeness checks.
        *   Protocol-neutral `SparqlServerDiagnostic` adding `stage` (`SparqlDiagnosticStage`), `elapsed` (`Duration`), and synchronous caller-`Zone` delivery across `SparqlHttpHandler` and `GspHttpHandler`.

#### 48. [README.md](../../packages/sparql/README.md) (`packages/sparql/README.md`, Modify — Phase 4)

*   **Type / Scope**: `package:sparql` package documentation.
*   **Rationale**: Documents the 8-barrel layout, Service Description authoring (`.ttl` and `buildSparqlServiceDescription`) and private-by-default posture, HTTP `QUERY` server/client usage, `maxGraphTriples` heap-sizing guidance, updated `GraphStore` `0.4.0` contracts, and caller-`Zone` server diagnostics.
*   **Proposed Changes**: Add `package:sparql/service_description.dart` to the barrel table, add sections for W3C SPARQL 1.2 Service Description (contrasting `serviceDescription: null` default for private endpoints with opt-in serving) and RFC 10008 HTTP `QUERY` (`queryDirect`), document `maxGraphTriples` memory tuning and `requestTimeout` recommendations, and update GSP client/server examples for nullable `GraphHeadInfo.minimumProfile` and `SparqlServerDiagnostic` (`stage` and `elapsed`).

#### 49. [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) (`packages/oxigraph/pubspec.yaml`, Modify — Phase 4)

*   **Type / Scope**: `package:oxigraph` package manifest (`0.x` workspace lockstep dependency update).
*   **Rationale**: Dart SemVer treats `^0.3.0` as `>=0.3.0 <0.4.0`; bumping `packages/sparql` to `0.4.0` requires updating [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) to `sparql: ^0.4.0` so workspace `dart pub get` and `packages/oxigraph`'s 34-test W3C SPARQL Protocol suite resolve against `SparqlHttpHandler` `0.4.0`.
*   **Proposed Changes**: Change line 27 from `sparql: ^0.3.0` to `sparql: ^0.4.0`.

#### 50. [README.md](../../README.md) (`README.md`, Modify — Phase 4)

*   **Type / Scope**: Workspace root documentation and design index.
*   **Rationale**: Updates the workspace `package:sparql` summary from seven to eight barrels (including Service Description and HTTP `QUERY`) and registers this design document under `## Design Documents`.
*   **Proposed Changes**: Update the `package:sparql` row under `## Packages` to describe the eight-barrel layout (`Service Description`, `HTTP QUERY`, `.srj`, GSP, and contracts) and append `* [docs/designs/sparql_service_description_query_gsp.md](./docs/designs/sparql_service_description_query_gsp.md) — Architecture and implementation specification for W3C SPARQL 1.2 Service Description, RFC 10008 HTTP QUERY, and GSP hardening parity (package:sparql 0.4.0).` under `## Design Documents`.

### Verification Plan

*   **Workspace Dependency Resolution & W3C Codegen Drift Checks** *(if gitignored `./specs/rdf-tests-main` is absent on a clean checkout, `--check` exits `0` via [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart); clone or extract the `main` branch of `https://github.com/w3c/rdf-tests` to `specs/rdf-tests-main/` to verify full regeneration; W3C `sparql11/service-description/manifest.ttl` has no external fixture files and runs directly in `service_description_test.dart` without codegen)*:
    *   `dart pub get`
    *   `(cd packages/sparql && dart run tool/generate_w3c_gsp_tests.dart --check && dart run tool/generate_w3c_results_json_tests.dart --check)`
    *   `(cd packages/oxigraph && dart run tool/generate_w3c_sparql_protocol_tests.dart --check)`
*   **Static Analysis, Formatting, and Documentation Gates (Zero Warnings or Infos):**
    *   `dart analyze --fatal-infos`
    *   `dart format --output=none --set-exit-if-changed .`
    *   `(cd packages/sparql && dart doc)` *(verifies zero `missing-from-search-index`, `unresolved-doc-reference`, `broken-link`, or `orphaned-file` errors across all 8 barrels)*
    *   `(cd packages/oxigraph && dart doc)`
*   **Cross-Runtime `packages/sparql` Unit, Wire, Proxy, Conformance, & Tree-Shaking Suite (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`):**
    *   `(cd packages/sparql && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)`
    *   *(Verifies `14/14` official W3C GSP test scripts, `55/55` W3C `.srj` conformance tests, `3/3` W3C `sparql11/service-description` conformance tests, HTTP `QUERY` + GSP parity/quota/PII/truncation/CORS tests across all three runtimes, and `dart compile js -O1` dead-code elimination across `sparql.dart`, `results_json.dart`, `service_description.dart`, `gsp_client.dart`, `gsp_server.dart`, `protocol_client.dart`, and `protocol_server.dart`.)*
*   **Native FFI `packages/oxigraph` 34-Test W3C SPARQL Protocol Regression Suite (`vm:kernel`):**
    *   `(mkdir -p .dart_tool/tmp && cd packages/oxigraph && TMPDIR="$PWD/../../.dart_tool/tmp" dart test)`
    *   *(Overrides `TMPDIR` to an executable workspace directory for Linux `noexec` `/tmp` hosts and confirms `34/34` W3C `sparql11/protocol/manifest.ttl` conformance tests continue passing against `SparqlHttpHandler` `0.4.0`.)*
*   **Runnable Package Examples & Sibling Workspace Regression Suites:**
    *   `(cd packages/sparql && dart run example/sparql_protocol_example.dart && dart run example/gsp_example.dart)`
    *   `(cd packages/iri && dart test)`
    *   `(cd packages/xsd && dart test)`
    *   `(cd packages/rdf_dart && dart test)`

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
