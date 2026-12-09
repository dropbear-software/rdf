# W3C SPARQL 1.2 Protocol HTTP Server Handler & Local Engine Contract Extensions (`packages/sparql` `0.3.0` + `packages/oxigraph` `0.2.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-12-01

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies **Milestone 3** of `package:sparql` (`0.3.0`) and `package:oxigraph` (`0.2.0`). Subsequent `package:sparql` `0.4.0` ([sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md), with lockstep `sparql: ^0.4.0` in `packages/oxigraph`'s [pubspec.yaml](../../packages/oxigraph/pubspec.yaml)) expanded `packages/sparql` to eight public barrels ([service_description.dart](../../packages/sparql/lib/service_description.dart)), added opt-in `SparqlHttpHandler.serviceDescription` serving on bare `GET` and `HEAD` (including `Allow: GET, HEAD, POST` on update-only endpoints when configured) and IETF RFC 10008 HTTP `QUERY` support (`Allow: GET, HEAD, POST, QUERY` when `queryExecutor != null`, single-pass pre-body URL dataset & `Accept` screening, and `415` rejection of non-identity `Content-Encoding`), relocated `SparqlEngineException` to [sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart) (re-exported from [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart)), extracted transport-free [sparql_base_exception.dart](../../packages/sparql/lib/src/sparql_base_exception.dart) and [sparql_iri_utils.dart](../../packages/sparql/lib/src/sparql_iri_utils.dart), and extracted `SparqlServerDiagnostic` + `SparqlDiagnosticStage` (`stage` and `elapsed`) into [sparql_server_diagnostic.dart](../../packages/sparql/lib/src/http/sparql_server_diagnostic.dart) alongside shared server framing helpers in [server_framing_utils.dart](../../packages/sparql/lib/src/http/server_framing_utils.dart). Subsequent `package:oxigraph` `0.3.0` ([oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md)) split `oxigraph_base.dart`, `cancellable_permit_queue.dart`, and [lib.rs](../../packages/oxigraph/rust/src/lib.rs) into [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart), [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart), [permit_coordinator.dart](../../packages/oxigraph/lib/src/permit_coordinator.dart), [storage_exception.dart](../../packages/oxigraph/lib/src/storage_exception.dart), [rdf_io_format.dart](../../packages/oxigraph/lib/src/rdf_io_format.dart), and `rust/src/` modules ([ffi_buffer.rs](../../packages/oxigraph/rust/src/ffi_buffer.rs), [storage.rs](../../packages/oxigraph/rust/src/storage.rs), [sparql.rs](../../packages/oxigraph/rust/src/sparql.rs), [gsp.rs](../../packages/oxigraph/rust/src/gsp.rs), [io.rs](../../packages/oxigraph/rust/src/io.rs)), enabled RocksDB persistence by default (`OxigraphStore.open`, `openReadOnly`, `backup`, `flush`, `optimize`, `isRocksDbSupported`, pure-Rust `rocksdb: false` opt-out, six-target [rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml), and worker-isolate `close()`), implemented `GraphStore` on `OxigraphStore` (`14/14` W3C GSP scripts), and added native RDF 1.2 `load*`, `bulkLoad*`, and `dump*` I/O.

The World Wide Web Consortium (**W3C**) Resource Description Framework (**RDF**) models linked data as three-part statements called **triples** (subject, predicate, object) grouped into **graphs**. Multiple graphs are organized into **datasets** containing one **unnamed default graph** alongside zero or more **named graphs**, each identified by an Internationalized Resource Identifier (**IRI**, IETF RFC 3987—the Unicode superset of an ASCII Uniform Resource Identifier, or **URI**, RFC 3986).

Applications read and mutate RDF datasets using two complementary W3C HTTP specifications *(note: `./specs/` holds untracked local specification and conformance copies excluded by [.gitignore](../../.gitignore), so canonical upstream URLs are paired with local paths throughout)*:

*   **W3C SPARQL 1.2 Graph Store Protocol (GSP)** ([online draft](https://www.w3.org/TR/sparql12-graph-store-protocol/) | [SPARQL 1.2 Graph Store Protocol.html](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html)): Fetches, replaces, merges, creates, and deletes whole RDF graphs over HTTP (`GET`, `HEAD`, `PUT`, `POST`, `DELETE`).
*   **W3C SPARQL 1.2 Protocol** ([online draft](https://www.w3.org/TR/sparql12-protocol/) | [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html)): Executes fine-grained **SPARQL** (*SPARQL Protocol and RDF Query Language*) queries (`SELECT` variable-binding tables, `ASK` boolean checks, and `CONSTRUCT` / `DESCRIBE` RDF subgraphs) and multi-graph mutations (`INSERT DATA`, `DELETE WHERE`, `LOAD`, `CLEAR`) over HTTP `GET`, `HEAD`, and `POST`. Tabular and boolean query results are serialized using the **W3C SPARQL 1.2 Query Results JSON Format** (`application/sparql-results+json`, **`.srj`**; [online draft](https://www.w3.org/TR/sparql12-results-json/) | [SPARQL 1.2 Query Results JSON Format.html](../../specs/SPARQL%201.2%20Query%20Results%20JSON%20Format.html)).

In the `egm_rdf` Dart Pub Workspace ([pubspec.yaml](../../pubspec.yaml)), `package:sparql` `0.1.0` ([sparql_gsp.md](./sparql_gsp.md)) implemented both the GSP HTTP client and the framework-neutral GSP server handler (`GspHttpHandler` in [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart)). `package:sparql` `0.2.0` ([sparql_protocol.md](./sparql_protocol.md)) added transport-free `SparqlQueryExecutor` and `SparqlUpdateExecutor` interfaces ([sparql.dart](../../packages/sparql/lib/sparql.dart)), the `.srj` codec ([results_json.dart](../../packages/sparql/lib/results_json.dart)), and cross-runtime SPARQL Protocol HTTP clients (`SparqlQueryHttpClient` and `SparqlUpdateHttpClient` in [protocol_client.dart](../../packages/sparql/lib/protocol_client.dart)). Separately, `package:oxigraph` `0.1.0` (`packages/oxigraph/lib/src/oxigraph_base.dart`, superseded in `0.3.0` by [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart) and [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart)) wrapped the Rust `oxigraph` `0.5.13` RDF quad store over Dart's Foreign Function Interface (**FFI**).

Despite having GSP server support, SPARQL Protocol clients, and an initial embedded Rust store, Dart applications still cannot host a W3C-conformant SPARQL 1.2 Protocol HTTP endpoint or pass the 34-test W3C SPARQL Protocol server conformance suite ([upstream repository](https://github.com/w3c/rdf-tests/tree/main/sparql/sparql11/protocol) | [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl)): `package:sparql` has no server-side protocol handler, `GspHttpHandler` consumes request streams even on `404` path misses, and `OxigraphStore` lacks base-IRI configuration, protocol dataset overrides, typed engine exceptions, bounded result buffers, and cancellable transactional execution.

This document specifies **`packages/sparql` (`0.3.0`)** (running across the Native Dart Virtual Machine `vm:kernel`, JavaScript `chrome:dart2js`, and WebAssembly `chrome:dart2wasm` with no new dependencies) in lockstep with **`packages/oxigraph` (`0.2.0`)** (`vm:kernel` FFI), delivering three capabilities:

1.  **Executor deadline contracts, `.srj` profile negotiation, and disjoint engine exceptions (`package:sparql`):** Lifts per-call `Duration? timeout` onto `SparqlQueryExecutor` and `SparqlUpdateExecutor`; memoizes `SparqlResultsDocument.minimumProfile` during construction for `O(1)` lookup in `.srj` `Accept` and `version=` content negotiation; extracts a shared `SparqlHttpResponse` value type used across SPARQL and GSP server handlers; and introduces a disjoint 6-subtype `SparqlEngineException` hierarchy separating local engine failures (`400`, `500`, `503`) from upstream HTTP client/proxy failures (`502`, `504`).
2.  **Framework-neutral W3C SPARQL 1.2 Protocol HTTP server handler ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart)):** Adds `SparqlHttpHandler` and `SparqlServerDiagnostic` to serve `/query`, `/update`, or unified `/sparql` endpoints over `GET`, `HEAD`, and `POST` across `package:shelf`, `dart:io` `HttpServer`, serverless Fetch workers, Model Context Protocol (**MCP**—[specification](https://modelcontextprotocol.io/), a JSON-RPC protocol connecting AI assistants to local data tools) servers, and socket-free test harnesses, while leaving unconsumed `body` streams intact on `404` responses across both `SparqlHttpHandler` and `GspHttpHandler`.
3.  **Bounded, cancellable, dataset-aware `OxigraphStore` (`package:oxigraph` `0.2.0`):** Extends `OxigraphStore` and its Rust FFI layer ([lib.rs](../../packages/oxigraph/rust/src/lib.rs)) with store-level `baseIri` resolution, complete `SparqlQueryDataset` and `SparqlUpdateDataset` overrides, pre-execution `USING` / `USING NAMED` / `WITH` conflict detection, `16 MiB` bounded query serialization, bounded read concurrency (`8` permits), serialized transactional updates with pre-commit cancellation rollback, and token-free `SparqlEngineException` mapping.

### Impact, Cost, and Scope

*   **Audience and Impact:** Enables local-first Dart/Flutter applications, CLI and MCP servers, socket-free `MockClient.streaming` test harnesses, and single-node Dart backend or gateway services (~10–100 concurrent requests with bounded payloads under a `16 MiB` default cap, typical payloads `< 1 MiB`) to expose standard SPARQL 1.2 `/query`, `/update`, and `/sparql` HTTP endpoints backed by `OxigraphStore`, downstream HTTP proxies, or custom executors.
*   **Verification Gates:**
    *   *Stage 1–2 verification:* Stage 1 unit tests for `SparqlEngineException`, `minimumProfile`, and candidate-profile `.srj` / graph `Accept` negotiation; Stage 2 cross-runtime wire, proxy, quota, timeout, and diagnostic tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, plus `dart compile js -O1` dead-code elimination assertions.
    *   *Release conformance gate:* `100%` pass rate across all `34` official W3C `sparql11/protocol/manifest.ttl` conformance tests against `SparqlHttpHandler` + `OxigraphStore` on `vm:kernel`, paired with zero warnings or errors under workspace-wide `dart analyze --fatal-infos` and per-package `dart doc`.
*   **Resource and Bundle Cost:** Adds no third-party dependencies to `packages/sparql` or `packages/oxigraph`. Server-only entry points using `SparqlHttpHandler` exclude `TurtleDecoder`, `NTriplesDecoder`, and `SparqlJsonResultsDecoder` from compiled JS/Wasm bundles, while passing `graphCodecs: const []` additionally eliminates `TurtleEncoder` and `NTriplesEncoder`.
*   **Timeline and Milestones:** Scoped as a single ~4–5 day milestone split across three sequential, independently testable stages: Stage 1 (`packages/sparql` contracts, `.srj` `minimumProfile` + negotiation, and shared `SparqlHttpResponse`), Stage 2 ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) `SparqlHttpHandler` and cross-runtime test suite), and Stage 3 (`packages/oxigraph` `0.2.0` FFI engine upgrade and 34-test W3C conformance gate).

--------------------------------------------------------------------------------

## The Problem

Developers building SPARQL servers, gateways, or embedded knowledge-graph services in Dart face four concrete obstacles today:

1.  **No Framework-Neutral SPARQL 1.2 Protocol Server Handler Exists, and `GspHttpHandler` Breaks `404` Stream Chaining:**
    *   `package:sparql` provides `GspHttpHandler` for whole-graph CRUD ([gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart)), yet provides no HTTP server handler to parse, validate, negotiate, and dispatch SPARQL 1.2 Query and Update requests across `/query`, `/update`, or unified `/sparql` endpoints—forcing each `package:shelf`, `dart:io` `HttpServer`, Fetch worker, or loopback test harness to reimplement protocol parsing, W3C status precedence, form-vs.-URL decoding, and content negotiation.
    *   In `0.2.0`'s `GspHttpHandler.handle` ([gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart#L151-L767)), returning `404 Not Found` on an unmatched path still cancels the request stream in `finally`. Listening to and cancelling a single-subscription `dart:io` or `package:shelf` request stream on `404` destroys the payload before a subsequent handler in a `/sparql` + `/store` fallthrough chain can read it, and `GspResponse` is tied to GSP rather than shared across `package:sparql` server handlers.

2.  **SPARQL 1.2 Protocol Wire Precedence, Framing Truncation, Parameter Floods, Negotiation Edge Cases, and Error-Body PII Leaks:**
    *   **Method, media-type, and `Content-Length` framing hazards:** W3C `manifest.ttl` requires rejecting unsupported HTTP methods (`405` with `Allow`) before inspecting query parameters or headers (`:bad_query_method`), rejecting missing `Content-Type` headers on `POST` (`415` even on empty bodies: `:bad_query_missing_form_type`, `:bad_query_missing_direct_type`, `:bad_update_missing_form_type`), rejecting non-UTF-8 charsets such as `UTF-16` (`415`: `:bad_query_non_utf8`, `:bad_update_non_utf8`), and rejecting `GET`/`HEAD` bodies (`400`). In addition, if `POST` does not verify exact `Content-Length` byte counts (`RFC 9110 §8.6`), a multi-statement update (`DROP ALL ; INSERT DATA { ... }`) truncated by a dropped connection after `"DROP ALL"` remains syntactically valid SPARQL Update and partially executes.
    *   **URL vs. form decoding, dataset merging, and parameter floods:** URL-encoded `POST` requests may split `default-graph-uri` / `named-graph-uri` across the URL query string and the `application/x-www-form-urlencoded` body (`:query_post_form`), where `+` denotes `0x20` space inside the form body (`:update_post_form`) but remains a literal `+` in RFC 3986 URL query strings. Meanwhile, `dart:core` `Uri.hasQuery` and `Uri.hasFragment` return `false` on bare trailing `?` and `#` delimiters, and a `16 MiB` form body can pack `~760,000` repeated dataset parameters unless parameter counts are bounded alongside byte budgets.
    *   **`.srj` RDF 1.2 `minimumProfile` negotiation, `q=0` version exclusions, and empty `graphCodecs` crashes:** In `0.2.0`, `SparqlResultsDocument` ([sparql_result.dart](../../packages/sparql/lib/src/protocol/sparql_result.dart#L27-L53)) does not track whether its bindings contain RDF 1.2 `TripleTerm`s (`1.2`) or directional literals (`1.2-basic`), preventing `SparqlHttpHandler` from rejecting incompatible `Accept: application/sparql-results+json;version=1.1` headers (`406`) or emitting `; version=1.2` on responses. Furthermore, `0.2.0`'s `negotiateOutboundCodec` ([content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart#L487-L574)) throws `StateError` when `codecs` is empty and `Accept` is absent, and falsely rejects parameterized exclusions such as `Accept: text/turtle;version=1.2;q=0, text/turtle` with `406` even on pure RDF 1.1 graphs.
    *   **Wire error reflection vs. server observability:** Reflecting exception messages in `4xx`/`5xx` HTTP response bodies leaks SPARQL `FILTER` personally identifiable information (**PII**), embedded credentials, upstream internal URLs, and host file paths to untrusted clients, whereas omitting diagnostics altogether leaves server operators blind to why a request failed.

3.  **Incomplete Executor Deadline Contracts and Proxy-vs-Local Exception Ambiguity:**
    *   `SparqlQueryExecutor` and `SparqlUpdateExecutor` ([sparql_executor.dart](../../packages/sparql/lib/src/protocol/sparql_executor.dart)) lack a `Duration? timeout` parameter, preventing `SparqlHttpHandler` or application callers from delegating per-request deadlines through transport-free executor abstractions without type-checking concrete implementations.
    *   `OxigraphStore` `0.1.0` (`packages/oxigraph/lib/src/oxigraph_base.dart`, superseded in `0.3.0` by [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart#L471-L592) and [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart#L871-L982)) throws `SparqlUnexpectedResultException`—a subtype of `SparqlProtocolException`—on local form mismatches, and throws raw `FormatException`s containing unredacted SPARQL source text on syntax or evaluation errors. Because `SparqlProtocolException` represents HTTP client/wire failures, sharing exception types between local engines and HTTP clients prevents `SparqlHttpHandler` from distinguishing a local engine timeout (`503 Service Unavailable`) or internal error (`500`) from an upstream proxy timeout (`504 Gateway Timeout`) or bad gateway response (`502`).

4.  **Missing Base-IRI/Dataset Semantics, Unbounded Buffers, Unthrottled Isolates, and Non-Atomic Cancellation in `OxigraphStore` `0.1.0`:**
    *   **No `baseIri` or protocol dataset support:** `OxigraphStore` `0.1.0` rejects `SparqlQueryDataset` and `SparqlUpdateDataset` with `UnsupportedError` (`packages/oxigraph/lib/src/oxigraph_base.dart`, superseded by [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart#L335-L398)) and exposes no `baseIri` configuration to resolve relative IRIs when queries or updates omit an inline `BASE` declaration (`:query_content_type_construct`, `:update_base_uri`). Partial dataset overrides in Rust also leak inline `FROM` clauses or store named graphs unless both default and available named graph sets are replaced together (`:query_multiple_dataset`), and W3C SPARQL 1.2 Protocol §2.3.3 requires rejecting updates that combine protocol `using-*` parameters with inline `USING`, `USING NAMED`, or `WITH` clauses (`:bad_update_dataset_conflict`) before any earlier statement in a multi-step update mutates the store.
    *   **Unbounded Rust buffers, unthrottled isolates, and non-atomic update timeouts:** In `0.1.0`'s `lib.rs` (superseded in `0.3.0` by [sparql.rs](../../packages/oxigraph/rust/src/sparql.rs#L319-L532)), Rust serialized query results into an unbounded buffer, allowing Cartesian-product queries to trigger an out-of-memory (**OOM**) crash. On the Dart side, `OxigraphStore` spawns an unbounded number of worker isolates under concurrent bursts, does not serialize concurrent updates, and provides no FFI cancellation or transactional pre-commit rollback—so a timed-out or closed store either runs updates to completion in the background or risks reporting a failure while still committing partial mutations.

--------------------------------------------------------------------------------

## Goals

*   **Refined Executor Contracts, `.srj` Negotiation, and Disjoint `SparqlEngineException` Hierarchy (`package:sparql` `0.3.0`):**
    *   Add optional `Duration? timeout` (`> Duration.zero` when non-null) to every query and update method on `SparqlQueryExecutor` and `SparqlUpdateExecutor` so callers and server handlers delegate execution deadlines through arbitrary decorators.
    *   Accumulate `SparqlResultsDocument.minimumProfile` in `O(1)` per bound cell (without recursing into `TripleTerm`s) during `SparqlSelectResults`, `SparqlAskResult`, and `.srj` decoding, memoizing the result for `O(1)` lookup (`TripleTerm` -> `rdf12`, directional `Literal` -> `rdf12Basic`, `SparqlAskResult` -> `rdf11`, combined with recognized `head.version` labels).
    *   Add candidate-profile `.srj` and RDF graph `Accept` / `version=` negotiation (accepting `application/sparql-results+json` and non-canonical `application/json` compatibility ranges, honoring parameterized `q=0` exclusions and `version=` caps, omitting unregistered `; charset=utf-8` on `.srj` headers, and returning `406` when `codecs` is empty).
    *   Extract `SparqlHttpResponse` into neutral HTTP infrastructure shared by [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) and [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart) (`typedef GspResponse = SparqlHttpResponse`), update `GspHttpHandler.handle` to return `404` without listening to or discarding `body`, and define the disjoint 6-subtype `SparqlEngineException` hierarchy in [sparql.dart](../../packages/sparql/lib/sparql.dart) while keeping `0.2.0` `SparqlProtocolException` unchanged.
*   **Framework-Neutral W3C SPARQL 1.2 Protocol HTTP Server Handler ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) `0.3.0`):**
    *   Implement `SparqlHttpHandler` supporting query-only, update-only, and unified `/sparql` endpoints across `GET`, `HEAD`, and `POST`, enforcing deterministic W3C status precedence (`404` with untouched `body`, `405` with `Allow`, `400` URI/header/framing/parameter validation, `415` `Content-Type`/charset/`version=` validation, and `406` pre- and post-execution `Accept` negotiation).
    *   Support URL + form dataset parameter merging with form-only `'+'` space decoding, exact `Content-Length` byte-count verification on `POST`, empty `""` update `204 No Content` acceptance, and `HEAD` query execution without payload serialization.
    *   Enforce `maxPayloadBytes` (`16 MiB` default -> `413`), `maxDatasetIris` (`1,024` default -> `413`), and two-phase `requestTimeout` (`503` on handler-owned inbound stream stalls, then delegating remaining deadline enforcement to the executor's `timeout` parameter).
    *   Map disjoint `SparqlEngineException`s (`400`, `500`, `503`) and downstream proxy `SparqlProtocolException`s (`400`, `502`, `503` with validated `Retry-After`, and `504`) without inspecting concrete executor types; emit empty `4xx`/`5xx` wire bodies; and surface redacted diagnostics via an exception-safe `onDiagnostic` hook (`SparqlServerDiagnostic`, excluding `404` path misses).
*   **Bounded, Cancellable, Dataset-Aware `OxigraphStore` (`package:oxigraph` `0.2.0`):**
    *   Extend `OxigraphStore.memory` with optional store-level `baseIri`, `maxResultBytes` (`16 MiB` default), and `maxConcurrentQueries` (`8` default).
    *   Wire complete query and update dataset overrides (replacing both default and available named graph sets together on queries and across every operation in an update) plus pre-execution `USING` / `USING NAMED` / `WITH` conflict rejection (`SparqlDatasetConflictException`).
    *   Cap Rust query serialization at `maxResultBytes` (`SparqlEngineQuotaException`), throttle concurrent read isolates (`query` and `length`) and serialize write updates through a cancellable permit queue, and execute updates inside an explicit Rust transaction with unconditional cancellation-token support and pre-commit rollback.
    *   Emit token-free diagnostics at the Rust boundary and map all engine errors (including typed `select`/`ask`/`construct`/`describe` form mismatches) to redacted `SparqlEngineException` subtypes.
*   **End-to-End W3C Protocol Conformance and Web Dead-Code Elimination:**
    *   Pass all `34` official W3C `sparql11/protocol/manifest.ttl` conformance tests against `SparqlHttpHandler` + `OxigraphStore` on `vm:kernel` (in `packages/oxigraph/test/`), pass cross-runtime wire/proxy/fault suites across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` (in `packages/sparql/test/`), verify decoder/encoder tree-shaking under `dart compile js -O1`, and pass workspace-wide `dart analyze --fatal-infos` and per-package `dart doc`.

--------------------------------------------------------------------------------

## Non-Goals

*   **Pure-Dart SPARQL 1.2 Lexer, Grammar Parser, Abstract Syntax Tree (AST), or In-Memory Query Engine in `package:sparql`:** `package:sparql` remains a protocol, codec, and contract package that includes no SPARQL grammar parser; local SPARQL parsing and evaluation are delegated to `package:oxigraph` or caller-supplied executors.
*   **IETF RFC 10008 HTTP `QUERY` Method Support in `0.3.0`:** W3C SPARQL 1.2 Protocol `§2.2` marks HTTP `QUERY` optional, `0` of the `34` W3C `manifest.ttl` conformance tests use `QUERY`, and `SparqlQueryHttpClient` has no `QUERY` transport mode; `0.3.0` scopes `SparqlHttpHandler` to `GET`, `HEAD`, and `POST`.
*   **W3C SPARQL 1.2 Service Description Generation on Bare `GET /sparql`:** Bare `GET` requests without a `?query=` parameter return `400 Bad Request`; applications that wish to serve an HTML query form or Service Description RDF graph on bare `GET` can intercept it in outer middleware before delegating to `SparqlHttpHandler`.
*   **Additional Tabular Result Codecs (`application/sparql-results+xml`, `text/csv`, `text/tab-separated-values`):** `.srj` (`application/sparql-results+json`) remains the sole tabular/boolean codec in `0.3.0`, avoiding XML parser dependencies and lossy CSV term serialization.
*   **Raw-Byte Passthrough or Row-Streaming Executor Service Provider Interfaces (SPIs, `Stream<SparqlSolution>`) in `0.3.0`:** Executor contracts materialize bounded (`<= 16 MiB`) typed `SparqlQueryResult` values so `SparqlHttpHandler` can serialize `Graph`s as Turtle, compute exact `minimumProfile` headers on `GET`/`HEAD`/`POST`, and treat `OxigraphStore`, HTTP proxies, and test doubles uniformly.
*   **On-Disk RocksDB Persistence (`OxigraphStore.open`) or `GraphStore` Implementation on `OxigraphStore`:** `packages/oxigraph` `0.2.0` scopes strictly to pure-Rust in-memory `OxigraphStore.memory` implementing `SparqlQueryExecutor` and `SparqlUpdateExecutor`; filesystem persistence and whole-graph `GraphStore` adapters are deferred to future milestones.

--------------------------------------------------------------------------------

## Open Questions

*   None.

--------------------------------------------------------------------------------

## Critical User Journeys (CUJs)

### CUJ 1: Serving Unified `/sparql` and Chained `/store` Endpoints Over `OxigraphStore`

*   **Given:** A Dart backend or MCP server creates `final store = OxigraphStore.memory(baseIri: Iri.parse('https://data.example.org/sparql'))`, mounts `SparqlHttpHandler(endpointIri: Iri.parse('https://data.example.org/sparql'), queryExecutor: store, updateExecutor: store)` alongside `GspHttpHandler(store: gspStore, storeIri: Iri.parse('https://data.example.org/store'))`, and routes incoming single-subscription `dart:io` requests by calling `sparqlHandler.handle(...)` first and falling through to `gspHandler.handle(...)` when `statusCode == 404`.
*   **When:**
    1.  A client sends `POST /store?default` (`Content-Type: text/turtle`) through the router chain.
    2.  A `SparqlUpdateHttpClient` sends a `POST /sparql` update containing relative IRIs (`INSERT DATA { <#alice> <#knows> <#bob> }`) and a subsequent multi-graph update scoped by `?using-graph-uri=...`.
    3.  A `SparqlQueryHttpClient` executes `select`, `ask`, and `construct` queries over `GET`, URL-encoded `POST`, and direct `POST` against `/sparql`.
*   **Then:**
    *   Request (1) receives `404` from `sparqlHandler` with `body` never listened to or cancelled, allowing `gspHandler` to read the Turtle stream and return `201 Created` without `StateError: Stream has already been listened to`, and without firing `sparqlHandler.onDiagnostic`.
    *   Request (2) resolves `<#alice>`, `<#knows>`, and `<#bob>` against `store`'s `baseIri`, applies the `using-graph-uri` dataset override solely to `WHERE` matching, and returns `204 No Content`.
    *   Request (3) negotiates `application/sparql-results+json` for `SELECT`/`ASK` and `text/turtle; charset=utf-8` for `CONSTRUCT`, preserving exact RDF terms across `SELECT` bindings, `ASK` boolean results, and `CONSTRUCT` triples.

### CUJ 2: Negotiating RDF 1.2 Profiles, Enforcing Protocol Wire Precedence, and Observing Redacted Diagnostics

*   **Given:** A server configures `SparqlHttpHandler` with `maxPayloadBytes: 1024 * 1024`, `maxDatasetIris: 16`, and an `onDiagnostic` logger forwarding `SparqlServerDiagnostic` events to application telemetry.
*   **When:**
    1.  A client queries pure RDF 1.1 `ASK {}` with `Accept: application/sparql-results+json;version=1.2;q=0, application/sparql-results+json`, then queries RDF 1.2 data containing quoted `TripleTerm`s with `Accept: application/sparql-results+json;version=1.1`, with `Accept: application/json, application/sparql-results+json;q=0`, and finally via `HEAD` and `GET` with `Accept: application/json`.
    2.  Untrusted clients send: (a) `PUT /sparql?query=ASK%20%7B%7D`, (b) `POST /sparql` (`Content-Type: application/sparql-update`, `Content-Length: 80`) whose stream closes prematurely after `"DROP ALL"`, (c) a URL-encoded `POST` with `20` `default-graph-uri` parameters, and (d) a malformed query `SELECT * WHERE { ?s ?p "secret-ssn-123-45-6789` containing sensitive filter text.
*   **Then:**
    *   In (1), the pure RDF 1.1 `ASK` query succeeds with `200 OK` and `Content-Type: application/sparql-results+json`; on the RDF 1.2 `TripleTerm` result, the `version=1.1` request is rejected with `406 Not Acceptable` and `Vary: Accept`, the `application/sparql-results+json;q=0` exclusion blocks the non-canonical `application/json` alias (`406`), and both `HEAD` and `GET` with `Accept: application/json` return `200 OK` with canonical `Content-Type: application/sparql-results+json; version=1.2` and `Vary: Accept` (`HEAD` returning an empty body without serializing JSON).
    *   In (2), (a) returns `405 Method Not Allowed` with `Allow: GET, HEAD, POST`; (b) returns `400 Bad Request` on `Content-Length` framing mismatch without executing `"DROP ALL"`; (c) returns `413 Content Too Large`; and (d) returns `400 Bad Request` with an empty HTTP body while invoking `onDiagnostic` once with `cause is SparqlSyntaxException` and a bounded, token-free message containing no raw query text.

### CUJ 3: Proxying Downstream SPARQL Endpoints and Rolling Back Timed-Out Local Updates

*   **Given:** One `SparqlHttpHandler` (`requestTimeout: Duration(milliseconds: 500)`) proxies read/write traffic to an upstream `SparqlQueryHttpClient` / `SparqlUpdateHttpClient` (wrapped in an application retry/logging decorator), while a second `SparqlHttpHandler` (`requestTimeout: Duration(milliseconds: 200)`) fronts a local `OxigraphStore.memory(maxResultBytes: 4 * 1024 * 1024, maxConcurrentQueries: 4)`.
*   **When:**
    1.  The upstream endpoint returns `503 Service Unavailable` with `Retry-After: 30` on one request and exceeds the remaining execution deadline (`SparqlTimeoutException`) on another.
    2.  Against the local `OxigraphStore`, a client submits a multi-statement update (`INSERT DATA { <https://example.org/s> <https://example.org/p> 1 } ; INSERT { ?a ?b ?c } WHERE { /* heavy cross-join */ }`) that exceeds the `200 ms` timeout, followed by a query whose `.srj` output exceeds `4 MiB`.
*   **Then:**
    *   In (1), delegating Phase 2 execution deadlines directly to the decorated executor's `timeout` parameter maps the upstream `503` to `503 Service Unavailable` with `Retry-After: 30` and maps the upstream `SparqlTimeoutException` deterministically to `504 Gateway Timeout` without racing an outer handler timer.
    *   In (2), `OxigraphStore` signals its native cancellation token on deadline expiry, aborts evaluation inside the explicit Rust transaction, rolls back the earlier `INSERT DATA` triple so no partial writes survive, returns `503 Service Unavailable` (`SparqlEngineTimeoutException`), and rejects the oversized query at `4 MiB` with `500 Internal Server Error` (`SparqlEngineQuotaException`) without growing an unbounded Rust buffer.

--------------------------------------------------------------------------------

## Technical Plan (Architecture)

*(Section references `§2.1`–`§2.4` below refer to W3C SPARQL 1.2 Protocol ([online draft](https://www.w3.org/TR/sparql12-protocol/) | [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html)); `SRJ §6` refers to W3C SPARQL 1.2 Query Results JSON Format ([online draft](https://www.w3.org/TR/sparql12-results-json/) | [SPARQL 1.2 Query Results JSON Format.html](../../specs/SPARQL%201.2%20Query%20Results%20JSON%20Format.html)); `RFC 3986` / `RFC 3987` refer to URI/IRI syntax; `RFC 6839` refers to `+json` media suffixes; and `RFC 9110` refers to HTTP Semantics.)*

### 1. Seven-Barrel Entry-Point Layout, Shared Response Value, and Workspace Isolation

`packages/sparql` (`0.3.0`) keeps its existing four runtime dependencies (`http: ^1.6.0`, `http_parser: ^4.1.2`, `iri: ^1.0.0`, `rdf_dart: ^0.5.0`) and adds a seventh public barrel, [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart), while keeping the workspace dependency graph acyclic (`packages/oxigraph` depends on `sparql: ^0.3.0`; `packages/sparql` has no runtime or dev dependency on `packages/oxigraph`):

```text
  packages/oxigraph (0.2.0, vm:kernel FFI + native_toolchain_rust)
  ┌──────────────────────────────────────────────────────────────────────────────────────┐
  │ lib/oxigraph.dart ──► OxigraphStore (implements SparqlQueryExecutor,                 │
  │                       SparqlUpdateExecutor; throws SparqlEngineException subtypes)   │
  │ test/w3c_sparql_protocol_test.dart ─► 34 W3C manifest.ttl tests via SparqlHttpHandler│
  └──────────────────────────────────────────┬───────────────────────────────────────────┘
                                             │ depends on sparql: ^0.3.0 (one-way)
                                             ▼
  packages/sparql (0.3.0, vm:kernel + chrome:dart2js + chrome:dart2wasm)
  ┌───────────────────┐ ┌───────────────────┐ ┌────────────────────┐ ┌───────────────────┐
  │ sparql.dart       │ │ results_json.dart │ │ protocol_client.   │ │ protocol_server.  │
  │ (contracts,       │ │ (.srj Codec +     │ │ dart (Query/Update │ │ dart [NEW]        │
  │  datasets,        │ │  results models;  │ │  HTTP clients +    │ │ (SparqlHttpHandler│
  │  results + O(1)   │ │  no http or       │ │  transport enums;  │ │  SparqlHttp-      │
  │  minimumProfile,  │ │  graph codecs)    │ │  no server/dataset)│ │  Response,        │
  │  encodeSparqlTerm,│ └─────────┬─────────┘ └─────────┬──────────┘ │  SparqlServer-    │
  │  GraphStore/      │           │                     │            │  Diagnostic; no   │
  │  SparqlProtocol/  │           │                     │            │  HTTP clients or  │
  │  SparqlEngine     │           │                     │            │  GspHttpHandler)  │
  │  exceptions)      │           │                     │            └─────────┬─────────┘
  └─────────┬─────────┘           │                     │                      │
            └─────────────────────┴──────────┬──────────┴──────────────────────┘
                                             ▼
  ┌──────────────────────────────────────────────────────────────────────────────────────┐
  │ Shared Internal Infrastructure (packages/sparql/lib/src/)                            │
  │ • http/sparql_http_response.dart [NEW] (SparqlHttpResponse + GspResponse typedef;    │
  │   imports only dart:async, dart:collection, and package:http_parser)                 │
  │ • http/http_transport_utils.dart (validateHttpEndpointBase, readBoundedStream,       │
  │   discardStream, formatRedactedEndpointTarget, sanitizeOutboundRetryAfter)           │
  │ • media/content_negotiation.dart & media/rdf_graph_media_codec.dart                  │
  │ • byte_budget_transformer.dart (inspectContentLength, ByteBudgetTransformer)         │
  │ • protocol/sparql_protocol_coding.dart (kReservedSparqlProtocolParams, param coding) │
  └──────────────────────────────────────────────────────────────────────────────────────┘
  (Existing gsp.dart, gsp_client.dart, and gsp_server.dart remain isolated GSP barrels.)
```

*   **Shared `SparqlHttpResponse` and `GspResponse` Alias:**
    *   `GspResponse` (previously in [gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart)) is extracted into [sparql_http_response.dart](../../packages/sparql/lib/src/http/sparql_http_response.dart#L8-L36) alongside `typedef GspResponse = SparqlHttpResponse;` (reusing [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart), [byte_budget_transformer.dart](../../packages/sparql/lib/src/byte_budget_transformer.dart), and [rdf_graph_media_codec.dart](../../packages/sparql/lib/src/media/rdf_graph_media_codec.dart) across server handlers):

        ```dart
        final class SparqlHttpResponse {
          final int statusCode;
          final Map<String, String> headers;
          final Stream<List<int>> body;

          SparqlHttpResponse({
            required this.statusCode,
            Map<String, String> headers = const <String, String>{},
            this.body = const Stream<List<int>>.empty(),
          });
        }

        typedef GspResponse = SparqlHttpResponse;
        ```

    *   [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart) exports both `SparqlHttpResponse` and `GspResponse`, while [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) exports `SparqlHttpResponse`, letting combined `/sparql` + `/store` servers use a single response adapter for `package:shelf` or `dart:io` `HttpServer`.
*   **`404` Single-Subscription Stream Preservation:**
    *   Both `SparqlHttpHandler.handle` and `GspHttpHandler.handle` perform path matching **before** entering the `try / finally` block that discards unconsumed request streams via `discardStream` ([http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart#L622-L633)). Returning `404` leaves `body` unlistened so router chains (`sparqlHandler` -> `gspHandler` -> application routes) pass single-subscription streams downstream without `StateError`. Once a path matches the handler, any unconsumed `body` on early `4xx`/`5xx` exits is cancelled in `finally`.
*   **Single-Owner Dartdoc Canonicalization & Tree-Shaking:**
    *   To satisfy [dartdoc_options.yaml](../../packages/sparql/dartdoc_options.yaml) (`missing-from-search-index`, `orphaned-file`, and `unresolved-doc-reference` as errors), [sparql.dart](../../packages/sparql/lib/sparql.dart) owns `{@canonicalFor}` for `SparqlEngineException` and its 6 subtypes; [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) owns `{@canonicalFor}` for `SparqlHttpHandler`, `SparqlHttpResponse`, and `SparqlServerDiagnostic`; [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart) owns `{@canonicalFor}` for `GspHttpHandler` and `GspResponse`; and [gsp_client.dart](../../packages/sparql/lib/gsp_client.dart) retains `{@canonicalFor}` for `RdfGraphMediaCodec`. [dartdoc_options.yaml](../../packages/oxigraph/dartdoc_options.yaml) mirrors the same error rules.
    *   Because `SparqlHttpHandler` calls only `resultsCodec.encode(...)` and `codec.encodeUtf8Stream(...)`, `TurtleDecoder`, `NTriplesDecoder`, and `SparqlJsonResultsDecoder` have no reachable call sites in server-only entry points and are eliminated by `dart compile js -O1` and `dart compile wasm`; passing `graphCodecs: const []` also eliminates `TurtleEncoder` and `NTriplesEncoder`.

### 2. Executor Deadlines and Disjoint `SparqlEngineException` Hierarchy

#### 2.1 Executor Deadline Contract ([sparql.dart](../../packages/sparql/lib/sparql.dart))

*   **Per-Call `Duration? timeout` on Base Executors:** Every execution method on `SparqlQueryExecutor` (`select`, `ask`, `construct`, `describe`, `query`) and `SparqlUpdateExecutor` (`update`) in [sparql_executor.dart](../../packages/sparql/lib/src/protocol/sparql_executor.dart) adds an optional named `Duration? timeout` parameter (`> Duration.zero` when non-null, throwing `RangeError` synchronously otherwise). `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` already accept `{Duration? timeout}` with identical preconditions, while `SparqlQueryDataset` and `SparqlUpdateDataset` ([sparql_dataset.dart](../../packages/sparql/lib/src/protocol/sparql_dataset.dart)) already enforce schemed IRIs at compile time via `final class Iri` ([iri_reference.dart](../../packages/iri/lib/src/iri_reference.dart#L172-L301)).
*   **Executor-Owned Execution Deadlines:** Executor contract documentation specifies that when `SparqlHttpHandler` runs with `requestTimeout`, Phase 2 delegates execution deadline enforcement directly to the executor's `timeout` parameter rather than racing an outer handler timer—allowing transactional stores (`OxigraphStore`) and HTTP clients (`Sparql*HttpClient`) to linearize cancellation, rollback, and upstream abort deterministically.

#### 2.2 Disjoint `SparqlEngineException` Hierarchy ([sparql.dart](../../packages/sparql/lib/sparql.dart))

`SparqlProtocolException` ([sparql_exception.dart](../../packages/sparql/lib/src/protocol/sparql_exception.dart#L9-L24)) remains unchanged for HTTP client/wire failures. A sibling `sealed class SparqlEngineException implements SparqlException` ([sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart)) represents local SPARQL engine failures across six `final` subtypes. All string fields strip `?query` / `#fragment` suffixes from target and embedded `http(s)://` URLs, redact authority credentials, escape control and Unicode `Bidi_Control` characters via `formatDiagnosticExcerpt`, and omit raw SPARQL query/update source text:

```text
  abstract interface class SparqlException implements Exception
  ├── sealed class GraphStoreException          (GSP client/store errors)
  ├── sealed class SparqlProtocolException      (HTTP protocol client / upstream proxy errors)
  │   ├── SparqlStatusException                 ──► Proxy HTTP 400 | 502 | 503 (+Retry-After) | 504
  │   ├── SparqlTimeoutException                ──► Proxy HTTP 504 Gateway Timeout
  │   ├── SparqlTransportException              ──► Proxy HTTP 502 Bad Gateway
  │   ├── SparqlFormatException                 ──► Proxy HTTP 502 Bad Gateway
  │   ├── SparqlQuotaException                  ──► Proxy HTTP 502 Bad Gateway
  │   └── SparqlUnexpectedResultException       ──► Proxy HTTP 502 Bad Gateway
  └── sealed class SparqlEngineException [NEW]  (Local evaluation engine errors)
      ├── SparqlSyntaxException                 ──► Server HTTP 400 Bad Request
      ├── SparqlDatasetConflictException        ──► Server HTTP 400 Bad Request
      ├── SparqlEngineTimeoutException          ──► Server HTTP 503 Service Unavailable
      ├── SparqlEngineQuotaException            ──► Server HTTP 500 Internal Server Error
      ├── SparqlEngineUnexpectedResultException ──► Server HTTP 500 Internal Server Error
      └── SparqlEvaluationException             ──► Server HTTP 500 Internal Server Error
```

```dart
sealed class SparqlEngineException implements SparqlException {
  @override
  final String redactedTarget;
  @override
  String get message;
}

final class SparqlSyntaxException extends SparqlEngineException {
  final String operation;
  final String causeMessage;
  SparqlSyntaxException({required String operation, required String target, required String cause});
}

final class SparqlDatasetConflictException extends SparqlEngineException {
  final String operation;
  final String causeMessage;
  SparqlDatasetConflictException({required String operation, required String target, required String cause});
}

final class SparqlEngineTimeoutException extends SparqlEngineException {
  final String operation;
  final Duration timeout;
  final String causeMessage;
  SparqlEngineTimeoutException({
    required String operation,
    required this.timeout,
    required String target,
    required String cause,
  });
}

final class SparqlEngineQuotaException extends SparqlEngineException {
  final String limitName;
  final int maxAllowed;
  final int? observed;
  SparqlEngineQuotaException({
    required String limitName,
    required this.maxAllowed,
    this.observed,
    required String target,
  });
}

final class SparqlEngineUnexpectedResultException extends SparqlEngineException {
  final String operation;
  final String expectedForm;
  final String actualKind;
  final String causeMessage;
  SparqlEngineUnexpectedResultException({
    required String operation,
    required String expectedForm,
    required String actualKind,
    required String target,
    required String cause,
  });
}

final class SparqlEvaluationException extends SparqlEngineException {
  final String operation;
  final String causeMessage;
  SparqlEvaluationException({required String operation, required String target, required String cause});
}
```

| `SparqlEngineException` Subtype | Trigger Condition | `SparqlHttpHandler` Status |
| :--- | :--- | :--- |
| `SparqlSyntaxException` | Query or update string fails SPARQL 1.2 lexical or grammar parsing (including empty `""` queries). | `400 Bad Request` |
| `SparqlDatasetConflictException` | Valid SPARQL Update combines non-empty `SparqlUpdateDataset` (`using-*`) with inline `USING`, `USING NAMED`, or `WITH` (§2.3.3). | `400 Bad Request` |
| `SparqlEngineTimeoutException` | Local query or update exceeds its permit-queue wait or execution `timeout`. | `503 Service Unavailable` |
| `SparqlEngineQuotaException` | Local query exceeds a configured engine quota such as `maxResultBytes` (§2.2.7). | `500 Internal Server Error` |
| `SparqlEngineUnexpectedResultException` | Caller or custom `query(...)` implementation invokes `select`, `ask`, `construct`, or `describe` and the query produces a different result form. | `500 Internal Server Error` |
| `SparqlEvaluationException` | Runtime evaluation error, internal FFI/serialization decode error, or caught native panic inside the engine (§2.2.7, §2.3.5). | `500 Internal Server Error` |

### 3. Memoized `SparqlResultsDocument.minimumProfile` and Candidate-Profile Content Negotiation

*   **Construction-Time `minimumProfile` Memoization:**
    *   `SparqlResultsDocument` ([sparql_result.dart](../../packages/sparql/lib/src/protocol/sparql_result.dart#L27-L53)) exposes `final RdfVersionProfile minimumProfile` for `O(1)` read lookup.
    *   `SparqlAskResult` has term profile `RdfVersionProfile.rdf11`.
    *   `SparqlSelectResults` (both public construction and `.srj` decoding) accumulates the highest profile across bound cells in `O(1)` per bound cell during row construction without recursing into `TripleTerm` components (`TripleTerm` -> `rdf12`, directional `Literal` -> `rdf12Basic`, otherwise `rdf11`).
    *   Both document variants combine the accumulated term profile with any recognized `"head"."version"` label (`'1.1'` -> `rdf11`, `'1.2-basic'` -> `rdf12Basic`, `'1.2'` -> `rdf12`, unrecognized/null -> `rdf11`) by retaining the higher profile.
*   **Candidate-Profile `Accept` Negotiation Across Graph Codecs and `.srj`:**
    *   Both `negotiateOutboundCodec` (for `CONSTRUCT` / `DESCRIBE` RDF graphs) and `negotiateResultsJsonAccept` (for `SELECT` / `ASK` `.srj` documents) in [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) share a single RFC 9110 §12.5.1 range parser and evaluate candidate output profiles `P` in `{rdf11, rdf12Basic, rdf12}` where `P.index >= minimumProfile.index`:
        1. Non-empty `Accept` headers are syntax-checked first (`400` on malformed syntax). If `codecs` is empty in `negotiateOutboundCodec`, `406 Not Acceptable` (`Vary: Accept`) is returned instead of reading `codecs.first`.
        2. Absent or whitespace-only `Accept` selects the default media type (`codecs.first` with `; charset=utf-8` for graphs, or `'application/sparql-results+json'` for `.srj`), appending `; version=${minimumProfile.label}` only when `minimumProfile != RdfVersionProfile.rdf11`.
        3. A media range carrying an explicit `version=` parameter matches candidate `(mime, P)` **only when** its requested profile equals `P`; an unparameterized media range matches every candidate `P` (`P.index >= minimumProfile.index`). Thus `Accept: application/sparql-results+json;version=1.2;q=0, application/sparql-results+json` (or `text/turtle;version=1.2;q=0, text/turtle`) excludes only `P = rdf12` while still matching `P = rdf11` (`200 OK`) when `minimumProfile == rdf11`.
        4. For `.srj`, canonical `application/sparql-results+json` matches `*/*`, `application/*`, and `application/sparql-results+json` ranges. The non-canonical `application/json` compatibility alias matches only explicit `application/json` `type/subtype` ranges, and is blocked for candidate `P` whenever an explicit `application/sparql-results+json` range excluded `P` (`q=0`) or restricted `application/sparql-results+json` to incompatible `version=` parameter(s) without any positive canonical match for `P`.
        5. Among positive matches (`q > 0`), the candidate `(media, P)` with highest `q` wins (tie-breaking on RFC 9110 specificity, codec preference order, and lowest `P`). Outbound `.srj` `Content-Type` headers omit unregistered `; charset=utf-8` per W3C SRJ §6 and RFC 6839 §3.1 (`'application/sparql-results+json'` or `'application/sparql-results+json; version=${P.label}'` when `minimumProfile != rdf11` or the winning range pinned `version=`), whereas `text/turtle` and `application/n-triples` retain `; charset=utf-8`.

### 4. `SparqlHttpHandler` Wire Pipeline, Two-Phase Deadlines, Proxy Mapping, and Diagnostics ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart))

#### 4.1 Public Server API Surface

```dart
final class SparqlHttpHandler {
  static const int defaultMaxPayloadBytes = 16 * 1024 * 1024;
  static const int defaultMaxDatasetIris = 1024;

  final Iri endpointIri;
  final SparqlQueryExecutor? queryExecutor;
  final SparqlUpdateExecutor? updateExecutor;
  final List<RdfGraphMediaCodec> graphCodecs;
  final SparqlJsonResultsCodec resultsCodec;
  final int maxPayloadBytes;
  final int maxDatasetIris;

  /// Optional end-to-end request budget (`> Duration.zero` when non-null).
  ///
  /// Enforced in two single-owner phases: Phase 1 bounds inbound request-stream
  /// reads inside the handler (`503` on stall), and Phase 2 delegates the
  /// remaining budget directly to the executor's `timeout` parameter without
  /// racing an outer handler timer.
  final Duration? requestTimeout;
  final void Function(SparqlServerDiagnostic)? onDiagnostic;

  SparqlHttpHandler({
    required Iri endpointIri,                     // Validated with allowQuery: false (no ?query or #fragment)
    this.queryExecutor,                           // At least one of queryExecutor or updateExecutor required
    this.updateExecutor,
    List<RdfGraphMediaCodec> graphCodecs = RdfGraphMediaCodec.defaultCodecs,
    this.resultsCodec = sparqlJsonResults,
    this.maxPayloadBytes = defaultMaxPayloadBytes,
    this.maxDatasetIris = defaultMaxDatasetIris,
    this.requestTimeout,
    this.onDiagnostic,
  });

  Future<SparqlHttpResponse> handle(
    String method,
    Uri requestUri,
    Map<String, String> headers,
    Stream<List<int>> body,
  );
}

final class SparqlServerDiagnostic {
  final int statusCode;     // 4xx or 5xx status returned (never fired on 404 path miss)
  final String method;      // Sanitized HTTP method token (<= 120 code units)
  final String redactedTarget; // Query/fragment-stripped, credential-redacted endpoint label
  final String message;     // Bounded, query/credential-scrubbed explanation (no raw SPARQL text)
  final Object? cause;      // Underlying SparqlEngineException, SparqlProtocolException, or error

  SparqlServerDiagnostic({
    required this.statusCode,
    required String method,
    required String redactedTarget,
    required String message,
    this.cause,
  });
}
```

#### 4.2 Deterministic 9-Step Request Pipeline

```text
  Incoming (method, requestUri, headers, body)
       │
       ▼
  [1. Normalized Path Match] ── mismatch ──► 404 Not Found (body untouched, no onDiagnostic)
       │ match (enter finally discardStream(body) guard + start requestTimeout stopwatch)
       ▼
  [2. HTTP Method Check] ────── disallowed ► 405 Method Not Allowed + Allow header
       │ GET | HEAD | POST
       ▼
  [3. Raw URI, Query & Header Fold] ── #frag / trailing ? / bad %HH / dup CT or CL ► 400
       │
       ├──► GET / HEAD ──► [4. Sync URL Params + Pre-Accept + Phase-1 0-Byte Body Probe]
       │                        │  (bad param/CL/non-empty body ► 400 | Accept ► 406 |
       │                        │   > maxDatasetIris ► 413 | stream stall ► 503)
       │                        ▼
       │                   (validated Query)
       │                        │
       └──► POST ────────► [5. Content-Type, Content-Length & Phase-1 Bounded Body Read]
                                │  (missing CT / UTF-16 / bad version= ► 415 |
                                │   bad CT/CL or bytes.length != CL ► 400 |
                                │   > maxPayloadBytes ► 413 | stream stall ► 503)
                                ▼
                           [6. Direct vs. Form '+' Binding & Dataset Merge (<= 1024 IRIs)]
                                │
       ┌────────────────────────┘
       │
       ├──► Query ───────► [7. Pre-Accept Screen + Phase-2 queryExecutor.query(timeout)]
       │                        │  (remaining <= 0 ► 503; post-exec profile check ► 406)
       │                        └──► HEAD: 200 OK (empty) | GET/POST: .srj or Graph stream
       │
       └──► Update ──────► [8. POST Only: Phase-2 updateExecutor.update(timeout)]
                                │  (remaining <= 0 ► 503; empty "" update valid)
                                └──► 204 No Content
       │
       ▼ (any 4xx / 5xx wire, engine, closed-executor, or upstream proxy failure)
  [9. Exception Mapping & onDiagnostic] ──► Empty 4xx/5xx body + guarded onDiagnostic(event)
```

| Step | Protocol Rule & W3C Test Coverage | Failure Status & Headers |
| :--- | :--- | :--- |
| **1. Path Match & Stream Guard** | Normalize empty `''` path to `'/'` on converted `endpointUri.path` and `requestUri.path` (preserving percent-encoded UTF-8 parity on internationalized IRIs); compare exact paths with no trailing-slash aliasing. On mismatch, return `404` immediately before `try / finally`. On match, start `Stopwatch` (when `requestTimeout != null`) and enter `finally` `discardStream(body)` cleanup. | `404` (`body` untouched; `onDiagnostic` skipped) |
| **2. Method Precedence** | Checked before `#fragment`, query string, or headers (`:bad_query_method`). Update-only (`queryExecutor == null`) allows `'POST'`; otherwise allows `'GET'`, `'HEAD'`, `'POST'`. | `405` + `Allow: POST` or `Allow: GET, HEAD, POST` |
| **3. Raw URI, Query & Header Fold** | Scan `requestUri.toString()` from index `0` for `'?'` or `'#'` (safe on both origin-form `/sparql?...` and absolute-form `Uri`s) to reject `#fragment`s and bare trailing `#` or `?` delimiters. Decode non-empty URL query segments requiring `key=value` (`'='` present, non-empty key, valid `%HH`/UTF-8, no lone UTF-16 surrogates, key in `kReservedSparqlProtocolParams`, keeping `'+'` literal). Fold `headers` in one case-insensitive pass: reject duplicate `Content-Length` or `Content-Type` keys (`400`) and comma-join duplicate `Accept` keys (`RFC 9110 §5.3`). | `400` |
| **4. `GET` / `HEAD` Params & Phase-1 `0`-Byte Probe** | Synchronously validate `inspectContentLength(..., 0)` (`ContentLengthMalformed` or `ContentLengthExceedsLimit` -> `400`), URL parameters (`1` `query=`, `0..1` recognized `version=`, `0..N` `default-graph-uri` / `named-graph-uri` `<= maxDatasetIris` parsed as `Iri`; reject `update=` `:bad_update_get`, `using-*`, or duplicate `query=` `:bad_multiple_queries`), and pre-execution `Accept` (`400` / `406` + `Vary: Accept`) **before** probing `body`. Then run `readBoundedStream(body, maxBytes: 0, throwOnOverflow: true, onSubscriptionChanged: ...)` under Phase-1 `requestTimeout` (`ByteBudgetExceededException` or stream error -> `400`, timeout -> `503`). | `400`, `406` (+ `Vary: Accept`), `413` (`> maxDatasetIris`), or `503` (timeout) |
| **5. `POST` `Content-Type`, `Content-Length` & Body Read** | Return `415` on: missing `Content-Type` (even on `0`-byte bodies: `:bad_query_missing_form_type`, `:bad_query_missing_direct_type`, `:bad_update_missing_form_type`), non-UTF-8 `charset` (`:bad_query_non_utf8`, `:bad_update_non_utf8`), unknown `; version=`, any `; version=` on `application/x-www-form-urlencoded`, unrecognized media types (`:bad_query_wrong_media_type`, `:bad_update_wrong_media_type`), `application/sparql-update` when `updateExecutor == null`, or `application/sparql-query` when `queryExecutor == null`. Return `400` on malformed `Content-Type` syntax or duplicate media parameters. Validate `inspectContentLength(..., maxPayloadBytes)` (`ContentLengthMalformed` -> `400`, `ContentLengthExceedsLimit` -> `413`). Read UTF-8 body up to `expectedLength ?? maxPayloadBytes` under Phase-1 `requestTimeout` (`503` on stall, `413` if `expectedLength == null` and `> maxPayloadBytes`, `400` on stream error, `bytes.length != expectedLength`, malformed UTF-8, or lone surrogates). | `400`, `413` (`> maxPayloadBytes`), `415`, or `503` (timeout) |
| **6. Three-Binding Parameter Validation** | **Direct `POST` (§2.2.3 / §2.3.2):** URL allows only matching dataset keys (`default-graph-uri`/`named-graph-uri` for `application/sparql-query`; `using-graph-uri`/`using-named-graph-uri` for `application/sparql-update`; `<= maxDatasetIris` -> `413`, `Iri.tryParse == null` -> `400`), rejecting URL `?query=`, `?update=`, `?version=`, or mismatched dataset keys (`400`). **Form `POST` (§2.2.2 / §2.3.1):** Reject URL `?query=`, `?update=`, or `?version=` (`400`); decode form body (`""` -> `0` pairs, translating `'+'` to `' '` before `Uri.decodeComponent`, `:update_post_form`); require form `query=` (`1`) XOR `update=` (`1`) (`:bad_multiple_updates`) and `0..1` recognized `version=` (`400`); reject missing executor capability (`400`); merge URL + form dataset parameters in URL-then-form order (`:query_post_form`) up to `maxDatasetIris` (`413`), rejecting mismatched dataset parameter families or relative IRIs (`400`). | `400` or `413` (`> maxDatasetIris`) |
| **7. Query Negotiation, Phase-2 Exec & Serialization** | On `POST` queries, run pre-execution `Accept` screening (`400` malformed, `406` + `Vary: Accept` if neither `.srj` nor `graphCodecs` satisfies `Accept` at `rdf11`). Check Phase-2 `remainingTimeout` (`<= Duration.zero` -> `503`) and delegate `queryExecutor.query(sparql, dataset: ..., timeout: remainingTimeout)` (passing empty `""` queries through so engines reject them with `SparqlSyntaxException` -> `400`) with no outer handler timer. Post-execution, negotiate against `doc.minimumProfile` or `graph.minimumProfile` (`406` + `Vary: Accept`). On `HEAD`, return `200 OK` + `Content-Type` + `Vary: Accept` with empty body; on `GET`/`POST`, eagerly encode `.srj` UTF-8 bytes before committing `200 OK` (`FormatException` -> `500`) or stream `codec.encodeUtf8Stream(graph)`. | `200`, `400`, `406` (+ `Vary: Accept`), `500`, or `503` |
| **8. Phase-2 Update Dispatch** | Check Phase-2 `remainingTimeout` (`<= Duration.zero` -> `503`) and delegate `updateExecutor.update(sparql, dataset: ..., timeout: remainingTimeout)` (including valid empty `""` `Prologue`-only updates) with no outer handler timer, returning `204 No Content` with empty body. | `204` or `503` |
| **9. Exception Mapping & `onDiagnostic`** | Map `SparqlEngineException` per Section 2.2. Map downstream `SparqlProtocolException`: `SparqlTimeoutException` -> `504`; `SparqlStatusException(400)` -> `400`, `429`/`503` -> `503` (forwarding `retryAfter` only if valid `1*DIGIT` or RFC 9110 `IMF-fixdate`), `504` -> `504`, all other statuses -> `502`; `Transport`/`Format`/`Quota`/`UnexpectedResult` -> `502`. Catch `on StateError` strictly around the Step 7/8 executor call -> `503`; uncaught errors -> `500`. Emit empty `4xx`/`5xx` bodies and invoke `onDiagnostic` inside a `try / catch` guard. | `400`, `500`, `502`, `503` (+ optional `Retry-After`), or `504` |

### 5. `OxigraphStore` `0.2.0` FFI Architecture, Dataset Semantics, Concurrency, and Atomic Rollback

#### 5.1 `OxigraphStore` Public API and Store-Level `baseIri`

```dart
final class OxigraphStore
    implements Finalizable, SparqlQueryExecutor, SparqlUpdateExecutor {
  static const int defaultMaxResultBytes = 16 * 1024 * 1024;
  static const int defaultMaxConcurrentQueries = 8;

  final Iri? baseIri;
  final int maxResultBytes;
  final int maxConcurrentQueries;

  factory OxigraphStore.memory({
    Iri? baseIri,
    int maxResultBytes = defaultMaxResultBytes,
    int maxConcurrentQueries = defaultMaxConcurrentQueries,
  });

  Future<int> length({Duration? timeout});
  // Implements select, ask, construct, describe, query, update ({Duration? timeout}), and close().
}
```

*   **Synchronous Preconditions (non-`async` outer methods):** At store construction, `maxResultBytes <= 0` and `maxConcurrentQueries <= 0` throw `RangeError`, and `baseIri` throws `ArgumentError` if it carries a `#fragment` (`!baseIri.isAbsoluteIri`) or authority `userInfo` (`baseIri.hasUserInfo`, matching §2.4 and preventing credential leakage into resolved RDF terms; any `?query` on `baseIri` is stripped when precomputing the store's diagnostic target). Before queueing or spawning an isolate, `length`, `select`, `ask`, `construct`, `describe`, `query`, and `update` synchronously check closed state (`StateError`), `timeout == null || timeout > Duration.zero` (`RangeError`), and unpaired UTF-16 surrogates in the SPARQL string (`ArgumentError`).
*   **Consistent Service Base IRI:** Configuring `baseIri` once on `OxigraphStore.memory` survives arbitrary `SparqlQueryExecutor` / `SparqlUpdateExecutor` decorators without downcasts and ensures split `/ds/query` and `/ds/update` handlers sharing one `OxigraphStore` resolve relative IRIs against the same namespace (`:query_content_type_construct`, `:update_base_uri`), while callers needing per-operation overrides use standard inline `BASE <...>`.

#### 5.2 Cancellable Permit Queues, GC-Safe `OxiCancelToken`, and Atomic Update Rollback

```text
  Caller (Main Isolate)                              Worker Isolate + Rust (oxigraph 0.5.13)
  ─────────────────────                              ───────────────────────────────────────
  query() / update() / length()
   ├─ 1. Sync checks (closed, surrogates, timeout)
   ├─ 2. Acquire permit (CancellablePermitQueue)
   │     • Reads (query, length): maxConcurrentQueries = 8 permits
   │     • Writes (update):       1 permit (held until Isolate.run settles)
   │     • Queue timeout ──► O(1) unlink ──► SparqlEngineTimeoutException (no FFI call)
   ├─ 3. Sync post-acquire checks: if closed ──► release + StateError
   │                               if remaining <= 0 ──► release + SparqlEngineTimeoutException
   ├─ 4. Increment in-flight count + allocate unconditional OxiCancelToken (isLeaf: true)
   │     • Optional remaining-deadline Timer sets timedOutByDeadline = true + cancels token
   └─ 5. Isolate.run (top-level scalar args) ──────► oxi_store_query / oxi_store_update (isLeaf: false)
          │                                           ├─ SparqlEvaluator + base_iri + cancel_token
          │                                           ├─ Query: replace default & named graphs
          │                                           │         + capped BoundedVecWriter
          │                                           └─ Update: pre-check inline USING / WITH (-5)
          │                                              ──► open Store Transaction
          │                                              ──► execute on Transaction
          │                                              ──► if cancelled: drop Transaction (-6)
          │                                              ──► commit Transaction
          └─ Completion cleanup (main isolate):
              ├─ Cancel Timer + free OxiCancelToken (isLeaf: true)
              ├─ Release permit to next queued waiter
              └─ Decrement in-flight count (wake close() drain waiter when 0)
```

*   **Decoupled `CancellablePermitQueue` and Safe `close()` Draining:** Read operations (`query` and `length`) acquire from an `8`-permit FIFO queue and `update` acquires from a `1`-permit queue. Timed-out waiters detach in `O(1)` without leaking permits or spawning isolates. Immediately upon resuming from `await acquire(...)`, `OxigraphStore` synchronously checks closed state and remaining deadline **before** incrementing the active in-flight counter or reading the native store pointer—closing the microtask handoff window so `close()` never frees the native store handle while a woken waiter is about to enter FFI. Allocating `OxiCancelToken` unconditionally on every `query` and `update` allows `close()` to cancel both timed and untimed operations; a local `timedOutByDeadline` flag distinguishes per-call timeout expiry (`SparqlEngineTimeoutException`) from `close()` cancellation (`StateError`). Worker entry points are top-level functions receiving extracted scalar/string locals so the `Finalizable` `OxigraphStore` instance is never captured across isolate messages.
*   **`isLeaf` Discipline and Token Lifetime:** `oxi_cancel_token_new`, `oxi_cancel_token_cancel`, `oxi_cancel_token_free`, `oxi_bytes_free`, and `oxi_store_free` are O(1) non-blocking calls marked `@Native(..., isLeaf: true)`. `oxi_store_query`, `oxi_store_update`, and `oxi_store_len` remain `isLeaf: false` so worker isolates enter Dart VM garbage-collection safepoints during long scans. Tokens are freed strictly after the worker isolate exits Rust.
*   **Dataset Overrides, Pre-Execution Conflict Check, Bounded Output, Chunked Decode, and C ABI:**
    *   **Query dataset (`SparqlQueryDataset`):** When non-empty, Rust replaces **both** default graph sources and available named graphs (`Vec<NamedOrBlankNode>`, empty when unspecified) on the prepared query so inline `FROM` / `FROM NAMED` clauses and unrequested store named graphs never leak (`:query_multiple_dataset`, `:query_dataset_*`).
    *   **Update dataset (`SparqlUpdateDataset`) & atomic transaction:** When non-empty, Rust checks every `DELETE/INSERT` dataset specification **before** opening a transaction; if any operation carries inline `USING`, `USING NAMED`, or `WITH`, Rust immediately returns status `-5` (`SparqlDatasetConflictException` -> `400` on `:bad_update_dataset_conflict`) with no store mutations. Otherwise, Rust overrides both default and available named graph sets across every operation, opens an explicit `Store` transaction, executes the update on that transaction, verifies the cancellation token is uncancelled immediately prior to committing (dropping the transaction and returning `-6` if cancelled so even ground `INSERT DATA` / `CLEAR` statements roll back), and commits. On the Dart side, `OxigraphStore` throws `SparqlEngineTimeoutException` only when Rust returns `-6` with `timedOutByDeadline == true`, ensuring a committed transaction never reports a false timeout.
    *   **Bounded query output, chunked `N-Triples` decode, & token-free C Application Binary Interface (ABI) errors:** Rust serializes `.srj` and `N-Triples` through a mutable `BoundedVecWriter` whose buffer growth is capped at `maxResultBytes`, aborting with status `-7` on overflow. On `status == 1`, Dart fuses `Utf8Decoder` directly into `ntriples.decoder` without allocating an intermediate full-document `String`. On negative status codes, Rust emits source-free messages at the FFI boundary (line/column coordinates only on `-2`, fixed category strings on `-1`, `-3`, `-4`, `-5`) so query tokens and data literals never cross into Dart exceptions.

| Rust C ABI Status | Meaning | Dart Mapping in `OxigraphStore` |
| :--- | :--- | :--- |
| `0` | Query succeeded; `out_buf` holds `.srj` UTF-8 bytes (`SELECT` or `ASK`). | Decode via `sparqlJsonResults.decodeUtf8` (mapping any internal decode `FormatException` to data-free `SparqlEvaluationException`). |
| `1` | Query succeeded; `out_buf` holds `N-Triples` UTF-8 bytes (`CONSTRUCT` or `DESCRIBE`). | Decode via chunked `Utf8Decoder(allowMalformed: false).fuse(ntriples.decoder)` into `SparqlGraphResult`. |
| `-1` | Null pointer, invalid UTF-8 input, or invalid IRI argument across FFI. | `SparqlEvaluationException` (fixed category message). |
| `-2` | SPARQL 1.2 lexical or grammar parse error (`SparqlSyntaxError`). | `SparqlSyntaxException` (`"SPARQL syntax error at line L, column C."` or `"SPARQL syntax error."`; zero query tokens). |
| `-3` | Runtime query/update evaluation, storage transaction, or serialization error. | `SparqlEvaluationException` (fixed category message). |
| `-4` | Caught Rust panic (`catch_unwind`). | `SparqlEvaluationException` (fixed category message). |
| `-5` | Non-empty `using-*` dataset combined with inline `USING` / `USING NAMED` / `WITH`. | `SparqlDatasetConflictException` (`400` in `SparqlHttpHandler`). |
| `-6` | Cancelled via `OxiCancelToken` before completion / transaction commit. | `SparqlEngineTimeoutException` (`503` in `SparqlHttpHandler`) if `timedOutByDeadline`, else `StateError` (`close()`). |
| `-7` | Serialized query output exceeded `maxResultBytes`. | `SparqlEngineQuotaException` (`limitName: 'maxResultBytes'`, `observed: null`; `500` in `SparqlHttpHandler`). |

### 6. Hermetic 34-Test W3C Protocol Conformance & Tree-Shaking Architecture

*   **Offline W3C Conformance Compilation:** Because `./specs/rdf-tests-main` is excluded from Git by [.gitignore](../../.gitignore), [generate_w3c_sparql_protocol_tests.dart](../../packages/oxigraph/tool/generate_w3c_sparql_protocol_tests.dart) reuses the workspace codegen harness in [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart) (matching [generate_w3c_gsp_tests.dart](../../packages/sparql/tool/generate_w3c_gsp_tests.dart) and [generate_w3c_results_json_tests.dart](../../packages/sparql/tool/generate_w3c_results_json_tests.dart)) to compile all `34` W3C `sparql11/protocol/manifest.ttl` entries and `data1.nt`–`data3.nt` fixtures into a checked-in, self-contained `@TestOn('vm')` suite ([w3c_sparql_protocol_test.dart](../../packages/oxigraph/test/w3c_sparql_protocol_test.dart)). On clean checkouts where `./specs/rdf-tests-main` is absent, `--check` exits `0` while `dart test` still executes all `34` generated conformance tests hermetically.
*   **Compiled Web Bundle Verification:** [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) compiles server entry points with `dart compile js -O1` to enforce that [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) retains zero RDF/JSON decoders, zero HTTP clients, and zero GSP/dataset classes, and eliminates `TurtleEncoder` and `NTriplesEncoder` when `graphCodecs: const []` is configured.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Multi-Isolate Transient Memory Amplification and Uncommitted Update Write Sets:**
    *   *Risk:* While `maxResultBytes` (`16 MiB`) caps serialized Rust output per query, each concurrent worker isolate (`maxConcurrentQueries = 8` default) transiently holds the Rust buffer (`<= 16 MiB`), Dart `Uint8List` copy (`<= 16 MiB`), decoded JSON DOM (`~200–300 MiB` on dense `16 MiB` `.srj` tables) or `InMemoryGraph`, plus cross-isolate return copying and main-isolate HTTP serialization—reaching `~1.5–2.4 GiB` under `8` simultaneous maximum-size `SELECT` queries. Similarly, `OxigraphStore` buffers uncommitted `INSERT ... WHERE` quads in memory inside its Rust `Transaction` prior to commit.
    *   *Mitigation:* Cap `BoundedVecWriter` reallocation so capacity never doubles past `maxResultBytes`, fuse `Utf8Decoder` with `ntriples.decoder` to eliminate the `16–32 MiB` intermediate `String` on `CONSTRUCT`/`DESCRIBE`, cap inbound payloads (`maxPayloadBytes = 16 MiB`) and dataset IRI lists (`maxDatasetIris = 1,024`), and expose `maxResultBytes` and `maxConcurrentQueries` on `OxigraphStore.memory` so memory-constrained hosts can lower concurrency (e.g., `maxConcurrentQueries: 2`, `maxResultBytes: 4 * 1024 * 1024`).
*   **Single-Writer Update Serialization and Per-Call `Isolate.run` Overhead:**
    *   *Risk:* `OxigraphStore` serializes `update` calls through a `1`-permit queue and spawns a short-lived worker isolate per `query`, `update`, or `length` call, limiting write throughput to sequential single-node workloads rather than high-write-concurrency analytical clusters.
    *   *Mitigation:* Document the target operational envelope (~10–100 concurrent requests, read-heavy local/embedded and single-node services), detach timed-out queue waiters in `O(1)` so slow writes cannot wedge queued callers past their `timeout`, and defer persistent worker-isolate pooling to `## Future Improvements` unless profiling shows spawn overhead dominating query time.
*   **Two-Phase Deadlines vs. Stalled Streams When `requestTimeout == null`:**
    *   *Risk:* Racing an outer handler timer against executor calls causes phantom update commits (`503` returned after `tx.commit()`) and misclassifies upstream proxy `504` timeouts as `503`. Conversely, when `requestTimeout` is left at its `null` default, a stalled chunked `GET`/`HEAD` or `POST` stream with no `Content-Length` waits on the underlying HTTP server.
    *   *Mitigation:* Enforce single-owner two-phase deadlines (Phase 1 cancels inbound `StreamSubscription`s on stall; Phase 2 delegates `timeout: remaining` exclusively to the executor), run all synchronous `GET`/`HEAD` parameter and `Accept` validations *before* probing the `0`-byte body stream so invalid requests reject immediately, and rely on host HTTP server `idleTimeout` / read timeouts when `requestTimeout == null` (matching `GspHttpHandler`).
*   **`OxigraphStore.close()` Handoff Races and `Finalizable` Isolate Capture:**
    *   *Risk:* Asynchronous microtask scheduling between permit release and `close()` can free `OxiStoreHandle` before an unlinked waiter enters FFI, untimed Rust queries ignore `close()` unless given a cancellation token, and capturing `this` on a `Finalizable` class inside `Isolate.run` crashes the Dart VM.
    *   *Mitigation:* Re-check `_isClosed` synchronously immediately after `await acquire(...)` before incrementing `_inFlight` or reading `_handle.address`, allocate `OxiCancelToken` unconditionally on every `query` and `update`, and pass only extracted scalar/string locals to top-level isolate functions.
*   **Parser/URL Secret Leakage and `404` Stream Consumption:**
    *   *Risk:* Third-party SPARQL parser errors echo literal tokens or `?apikey=` URLs, `FormatException.toString()` prints raw `.source`, and consuming `body` on `404` breaks multi-handler routing.
    *   *Mitigation:* Emit token-free error strings at the Rust FFI boundary, scrub embedded `http(s)://` `?query`/`#fragment` suffixes and `//userinfo@` credentials across `SparqlEngineException` and `SparqlServerDiagnostic` (reading `FormatException.message` rather than `.toString()`), emit empty `4xx`/`5xx` wire bodies, and return `404` before touching `body` in both `SparqlHttpHandler` and `GspHttpHandler`.

--------------------------------------------------------------------------------

## Alternatives Considered

### Alternative A: Dual-Sealed Exception Diamond Sharing `SparqlTimeoutException` and `SparqlUnexpectedResultException`

*   **Pros:** Reduces total exception class count by reusing `SparqlTimeoutException` and `SparqlUnexpectedResultException` across both `SparqlProtocolException` and `SparqlEngineException`.
*   **Cons:** Making leaf classes implement both `SparqlProtocolException` and `SparqlEngineException` causes local in-memory `OxigraphStore` timeouts and form mismatches to match `on SparqlProtocolException` catch blocks, and collapses upstream proxy gateway timeouts (`504 Gateway Timeout`) and bad-gateway result mismatches (`502 Bad Gateway`) into the same runtime types as local engine timeouts (`503 Service Unavailable`) and internal mismatches (`500 Internal Server Error`).
*   **Reason for Rejection:** Keeping `SparqlEngineException` disjoint from `SparqlProtocolException` leaves `0.2.0` `SparqlProtocolException` untouched and allows `SparqlHttpHandler` to map local (`400`/`500`/`503`) vs. upstream proxy (`400`/`502`/`503`/`504`) failures deterministically without concrete-type `is` checks on decorated executors.

### Alternative B: `SparqlLocalQueryExecutor` / `SparqlLocalUpdateExecutor` Subinterfaces (or `baseIri` on Base Executors)

*   **Pros:** Allows `SparqlHttpHandler` to pass its `endpointIri` into local executors per HTTP request instead of configuring `baseIri` on `OxigraphStore`.
*   **Cons:** Introducing `SparqlLocal*Executor` subinterfaces requires `is` downcasts inside `SparqlHttpHandler` that silently drop `baseIri` whenever callers wrap `OxigraphStore` in a logging, metrics, or retry `SparqlQueryExecutor` decorator, and causes relative IRIs to resolve to different namespaces across split `/ds/query` and `/ds/update` endpoints sharing one store. Conversely, adding `Iri? baseIri` to `SparqlQueryExecutor` and `SparqlUpdateExecutor` adds an unsupported parameter to remote HTTP client contracts because W3C SPARQL 1.2 Protocol defines no wire parameter to transmit a custom base IRI (`§2.4`).
*   **Reason for Rejection:** Configuring `OxigraphStore.memory({Iri? baseIri})` once at store construction matches `InMemoryGraphStore({Iri? baseIri})` and W3C SPARQL 1.2 Protocol `§2.4` ("SPARQL Protocol services MUST define their own base URI, which MAY be the service endpoint") with no new interfaces, decorator downcasts, or redundant per-call method parameters.

### Alternative C: Supporting Static Query Parameters (`?namespace=prod`) on `SparqlHttpHandler.endpointIri`

*   **Pros:** Mirrors `SparqlQueryHttpClient` and `SparqlUpdateHttpClient`, which preserve non-reserved static query parameters on outbound client requests.
*   **Cons:** On the server side, multi-tenant routing is handled by URL path prefixes (`/prod/sparql`) or outer host middleware. Matching static query parameters inside `SparqlHttpHandler` entangles routing keys with URL + `application/x-www-form-urlencoded` parameter merging and turns tenant mismatches on the same path into `400 Bad Request` (unknown parameter) instead of `404 Not Found`, breaking handler fallthrough chaining.
*   **Reason for Rejection:** Validating `SparqlHttpHandler.endpointIri` with `allowQuery: false` matches `GspHttpHandler`, keeps routing strictly path-based, and ensures every query parameter on a matched path is evaluated as a SPARQL Protocol parameter.

### Alternative D: Separate `SparqlQueryHttpHandler` and `SparqlUpdateHttpHandler` Classes or a Bundled SPARQL + GSP Router

*   **Pros:** Separate query and update handler classes mirror the split client classes; a single bundled SPARQL + GSP router handles `/sparql` and `/store` in one object.
*   **Cons:** Unified `/sparql` endpoints (including all 34 tests in W3C `sparql11/protocol/manifest.ttl`) accept both queries and updates via `POST application/x-www-form-urlencoded`, where the server cannot tell `query=` apart from `update=` until after reading and form-decoding the single-subscription request body—making separate handler classes unable to chain unified `POST` form requests. Conversely, bundling `GspHttpHandler` and `SparqlHttpHandler` into one router forces SPARQL-only servers to retain `InMemoryGraphStore`, multipart decoders, and RDF graph parsers in JS/Wasm bundles.
*   **Reason for Rejection:** A single `SparqlHttpHandler` parameterized by nullable `queryExecutor` and `updateExecutor` supports `/query`, `/update`, and unified `/sparql` while leaving `body` untouched on `404` across both `SparqlHttpHandler` and `GspHttpHandler`, enabling fallthrough chaining in the host router without coupling their barrels.

### Alternative E: Lifting `RdfVersionProfile? version` Onto `SparqlQueryExecutor` and `SparqlUpdateExecutor`

*   **Pros:** Threads inbound HTTP `version=` announcements (`'1.1'`, `'1.2-basic'`, `'1.2'`) into executor implementations.
*   **Cons:** Rust `spargebra` `0.4.8` (used by `oxigraph` `0.5.13`) parses the full SPARQL 1.2 grammar statically and provides no runtime switch to reject `TripleTerm` or directional-literal syntax when `version=1.1` is requested. Adding `version` to the base executor interfaces would create a misleading no-op parameter on `OxigraphStore` and force every custom executor or test double to accept an unused argument.
*   **Reason for Rejection:** `SparqlHttpHandler` validates inbound `version=` announcements at the HTTP boundary (`400` on unknown query/form `version=`, `415` on unknown `Content-Type` `; version=` per `§2.1`) and negotiates outbound response versions from `minimumProfile`, while concrete HTTP clients retain their existing opt-in `version` configuration.

### Alternative F: Adding a Raw-Byte Passthrough or Row-Streaming Executor SPI in `0.3.0`

*   **Pros:** Avoids decoding `.srj` / `N-Triples` in `OxigraphStore` and re-encoding `.srj` / `Turtle` in `SparqlHttpHandler`.
*   **Cons:** Raw N-Triples bytes from Rust cannot satisfy `Accept: text/turtle` without parsing; raw `.srj` bytes do not expose `minimumProfile` for `HEAD` requests or `Accept: application/sparql-results+json;version=1.1` rejection (`406`) without scanning the payload; and maintaining parallel raw-byte and typed execution paths splits proxy, mock, and FFI behavior.
*   **Reason for Rejection:** Within `0.3.0`'s target envelope (`<= 16 MiB` cap, `< 1 MiB` typical payloads), typed `SparqlQueryResult` execution provides Turtle serialization, `O(1)` memoized `minimumProfile` negotiation across `GET`/`HEAD`/`POST`, and identical semantics across `OxigraphStore`, HTTP proxies, and test doubles.

### Alternative G: Reflecting Diagnostic Error Text in `4xx` and `5xx` HTTP Response Bodies (or Adding a Parallel `SparqlDiagnosticReason` Enum)

*   **Pros:** Returning diagnostic prose in `4xx`/`5xx` bodies lets remote HTTP clients read parser messages directly; adding a closed `SparqlDiagnosticReason` enum on `SparqlServerDiagnostic` labels every failure branch.
*   **Cons:** Parser and upstream transport messages echo SPARQL `FILTER` literals (PII, credentials), internal hostnames, or file paths to unauthenticated callers; meanwhile, a parallel server-reason `enum` duplicates classification already present on `statusCode` and `Object? cause` (`sealed` `SparqlEngineException` and `SparqlProtocolException` subtypes) and makes adding any new fault reason in `0.4.0+` a breaking `switch`-exhaustiveness change.
*   **Reason for Rejection:** Emitting empty `4xx`/`5xx` wire bodies eliminates HTTP error-body data leaks, while `SparqlHttpHandler.onDiagnostic` delivers `SparqlServerDiagnostic` (`statusCode`, `method`, `redactedTarget`, `message`, `cause`) so hosts log redacted context and pattern-match existing `sealed` exception types on `cause`.

### Alternative H: Using `package:pool` (`^1.5.3`) for `OxigraphStore` Query Concurrency and Update Serialization

*   **Pros:** Reuses a published Dart team package instead of maintaining an internal permit queue.
*   **Cons:** Inspecting `package:pool` reveals four mismatches:
    1. `Pool.request()` appends non-cancellable `Completer`s to an internal FIFO `Queue`, so wrapping `pool.request().timeout(d)` either leaks permits permanently when the later `PoolResource` arrives unhandled (deadlocking a `Pool(1)` update mutex and `close()`) or leaves timed-out entries remaining in the queue until drained.
    2. `Pool(max, timeout: ...)` resets a single shared `RestartableTimer` on every request or release (never firing under steady traffic) and sets `_timer = null` after firing once, disabling timeouts thereafter.
    3. `Pool` only counts integer permits rather than pooling Dart `Isolate`s.
    4. `pool` pulls in `package:async` and `package:stack_trace`.
*   **Reason for Rejection:** A ~35-line internal `dart:collection` `LinkedList` permit queue (`CancellablePermitQueue`) inside `packages/oxigraph` detaches timed-out waiters in `O(1)` with no leaked permits, no stale queue entries, and no external dependencies.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Inbound Wire Framing and Quota Enforcement:**
    *   `SparqlHttpHandler` enforces `maxPayloadBytes` (`16 MiB` default, `> 0`) via `Content-Length` fast-fail, `ByteBudgetTransformer` (`413`), and exact `bytes.length == expectedLength` verification (`400`), enforces `maxDatasetIris` (`1,024` default, `> 0`) during URL + form parameter accumulation (`413` before `Iri` allocation), and enforces `0`-byte `GET`/`HEAD` bodies after synchronous parameter and `Accept` validation.
*   **Native FFI Output Quotas and Memory Discipline:**
    *   `OxigraphStore` caps serialized Rust query output at `maxResultBytes` (`16 MiB` default, `> 0`) via a non-overshooting `BoundedVecWriter` (`SparqlEngineQuotaException` -> `500`), fuses chunked `Utf8Decoder` + `ntriples.decoder` on `CONSTRUCT`/`DESCRIBE` results to avoid contiguous full-document `String` allocation, and preserves `.srj` decoder structural limits (`maxJsonDepth = 1,024`, `maxTripleTermDepth = 256`, `maxSelectCells = 2,097,152`).
*   **Zero Wire Error Reflection and Diagnostic Scrubbing:**
    *   All `4xx`/`5xx` HTTP responses emit empty bodies; Rust FFI error returns emit token-free diagnostic text; `SparqlEngineException` and `SparqlServerDiagnostic` strip `?query`/`#fragment` from target and embedded `http(s)://` URLs, redact authority credentials via `formatDiagnosticExcerpt`, read `FormatException.message` rather than `.toString()`, reject `userInfo` on `OxigraphStore` `baseIri`, and validate forwarded upstream `Retry-After` headers against RFC 9110 syntax.
*   **Concurrency Bounds, FFI GC Safepoints, and Transactional Atomicity:**
    *   `SparqlResultsDocument.minimumProfile` is accumulated in `O(1)` per bound cell without recursing into `TripleTerm`s and memoized for `O(1)` lookup during HTTP negotiation and `HEAD` requests.
    *   `OxigraphStore` bounds concurrent worker isolates (`query` and `length`) to `maxConcurrentQueries` (`8` default) plus `1` serialized `update` slot, marks only O(1) FFI calls (`oxi_cancel_token_*`, `oxi_bytes_free`, `oxi_store_free`) as `@Native(isLeaf: true)` while keeping `oxi_store_query`, `oxi_store_update`, and `oxi_store_len` as `isLeaf: false` for Dart VM GC safepoints, and frees tokens strictly after worker isolates exit.
    *   Updates execute inside an explicit Rust `Transaction` with an unconditional cancellation token checked prior to `commit()`, paired with single-owner Phase-2 deadline delegation in `SparqlHttpHandler` so timed-out updates never leave partial commits or return false `503`s after committing.
*   **Cross-Runtime Determinism and Web Dead-Code Elimination:**
    *   `packages/sparql` `0.3.0` retains no native/`dart:ffi` dependencies and passes its unit, wire, proxy, and fault test suites across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   `dart compile js -O1` verification enforces that `protocol_server.dart` with default codecs excludes `TurtleDecoder`, `NTriplesDecoder`, `SparqlJsonResultsDecoder`, `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `GspHttpHandler`, `InMemoryGraphStore`, and `InMemoryDataset`, and that passing `graphCodecs: const []` additionally eliminates `TurtleEncoder` and `NTriplesEncoder`.

--------------------------------------------------------------------------------

## Additional Resources

*   *(Local `./specs/` copies are untracked and gitignored by [.gitignore](../../.gitignore); to stage the W3C conformance corpus locally when regenerating tests, unpack `https://github.com/w3c/rdf-tests/archive/refs/heads/main.tar.gz` at `specs/rdf-tests-main/`.)*
*   W3C SPARQL 1.2 Protocol: [online draft](https://www.w3.org/TR/sparql12-protocol/) | [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html)
*   W3C SPARQL 1.2 Query Results JSON Format: [online draft](https://www.w3.org/TR/sparql12-results-json/) | [SPARQL 1.2 Query Results JSON Format.html](../../specs/SPARQL%201.2%20Query%20Results%20JSON%20Format.html)
*   W3C SPARQL 1.2 Graph Store Protocol: [online draft](https://www.w3.org/TR/sparql12-graph-store-protocol/) | [SPARQL 1.2 Graph Store Protocol.html](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html)
*   W3C SPARQL 1.2 Query Language & Update: [SPARQL 1.2 Query](https://www.w3.org/TR/sparql12-query/) | [SPARQL 1.2 Update](https://www.w3.org/TR/sparql12-update/)
*   W3C SPARQL Protocol Conformance Suite (`34` `mf:ProtocolTest` entries): [upstream repository](https://github.com/w3c/rdf-tests/tree/main/sparql/sparql11/protocol) | [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl)
*   IETF RFCs & Ecosystem Specs: [RFC 3986 (URIs)](https://www.rfc-editor.org/info/rfc3986/), [RFC 3987 (IRIs)](https://www.rfc-editor.org/info/rfc3987/), [RFC 6839 (+json Suffix)](https://www.rfc-editor.org/info/rfc6839/), [RFC 9110 (HTTP Semantics)](https://httpwg.org/specs/rfc9110.html), [Model Context Protocol (MCP)](https://modelcontextprotocol.io/)
*   Workspace predecessor designs: [sparql_protocol.md](./sparql_protocol.md), [sparql_gsp.md](./sparql_gsp.md), [rdf_dart.md](./rdf_dart.md), [iri.md](./iri.md)

--------------------------------------------------------------------------------

## Future Improvements

*   **IETF RFC 10008 HTTP `QUERY` Support Across Client and Server:** Add `SparqlQueryTransportMode.httpQuery` in `SparqlQueryHttpClient` paired with `QUERY` dispatch, safe-method mutation guards, and RFC 10008 `Accept-Query` discovery headers in `SparqlHttpHandler` *(delivered in `package:sparql` `0.4.0` via `SparqlQueryTransportMode.queryDirect`, `SparqlHttpHandler` read-only `QUERY` dispatch, and `405` `Allow` capture per [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md))*.
*   **Row-Streaming Query API (`Stream<SparqlSolution>`) & TSV Codec (`0.5.0+`):** Add incremental solution-row streaming across FFI and HTTP alongside a W3C `text/tab-separated-values` codec for multi-hundred-megabyte analytical exports.
*   **Persistent RocksDB Storage (`OxigraphStore.open`) & `GraphStore` Adapter:** Expose Oxigraph's on-disk storage backend on desktop/server platforms and implement `GraphStore` on `OxigraphStore` so a single embedded Rust store can back both `SparqlHttpHandler` and `GspHttpHandler` directly *(Cycle 1 `GraphStore` `0.4.0` contract frozen in [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md); delivered in `package:oxigraph` `0.3.0` alongside native RDF 1.2 `load*`, `bulkLoad*`, and `dump*` I/O per [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md))*.
*   **Persistent Worker Isolate Pool for `OxigraphStore`:** Replace per-call `Isolate.run` spawning with a fixed pool of long-lived worker isolates if sub-millisecond high-queries-per-second (**QPS**) embedded workloads show isolate-spawn overhead in profiling.
*   **Optional W3C SPARQL 1.2 Service Description Middleware:** Provide an opt-in helper or middleware generating an RDF Service Description graph on bare `GET /sparql` without altering `SparqlHttpHandler`'s core protocol dispatch *(delivered in `package:sparql` `0.4.0` via [service_description.dart](../../packages/sparql/lib/service_description.dart) and opt-in `SparqlHttpHandler.serviceDescription` per [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md))*.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is organized into **3 sequential stages** comprising **42 ordered steps** across **41 unique target files** (`10` created, including `1` offline-generated conformance test file, and `31` modified, with `packages/oxigraph/lib/src/oxigraph_base.dart`—subsequently split into [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart) and [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart) in `0.3.0`—updated incrementally in Step 13 for Stage 1 interface alignment and Step 34 for Stage 3 FFI capabilities). Workspace [analysis_options.yaml](../../analysis_options.yaml) enforces `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true`, `implementation_imports: error`, `prefer_final_locals: true`, and `public_member_api_docs: true` (`///` dartdoc comments on all non-private declarations, including under `lib/src/`). Because all workspace packages are unpublished, no deprecation shims or external migration adapters are needed. Executing each stage in step order leaves workspace `dart pub get`, `dart analyze --fatal-infos`, per-package `dart doc` (`packages/sparql` and `packages/oxigraph`), and `dart test` passing at every stage boundary.

### Stage 1: Contracts, `.srj` `minimumProfile`, Negotiation, & Shared `SparqlHttpResponse`

#### 1. [sparql_http_response.dart](../../packages/sparql/lib/src/http/sparql_http_response.dart) (`packages/sparql/lib/src/http/sparql_http_response.dart`, Create)

*   **Type / Scope:** Shared server HTTP response model and GSP type alias.
*   **Rationale:** Extracts `GspResponse` into a `package:http`-free module shared by `protocol_server.dart` and `gsp_server.dart` so combined `/sparql` + `/store` routers use one response type without pulling HTTP client classes into server bundles.
*   **Proposed Changes:**
    *   Import only `dart:async`, `dart:collection`, and `package:http_parser/http_parser.dart show CaseInsensitiveMap`.
    *   Define `final class SparqlHttpResponse` with `final int statusCode`, `final Map<String, String> headers` (wrapped in `UnmodifiableMapView<String, String>` over a lowercase-keyed `CaseInsensitiveMap<String>`), and `final Stream<List<int>> body` (defaulting to `const Stream<List<int>>.empty()`). Use backticks (`` `SparqlHttpHandler` `` and `` `GspHttpHandler` ``) rather than `[...]` brackets in doc comments so `dart doc` has no `unresolved-doc-reference` errors without importing handler classes.
    *   Declare `typedef GspResponse = SparqlHttpResponse;` in the same file.

#### 2. [sparql_exception.dart](../../packages/sparql/lib/src/protocol/sparql_exception.dart) (`packages/sparql/lib/src/protocol/sparql_exception.dart`, Modify)

*   **Type / Scope:** Shared `SparqlException` base interface, `SparqlProtocolException` hierarchy, and pure-Dart URL query/fragment scrubbing helpers.
*   **Rationale:** Documents all three sealed `SparqlException` families while hosting `package:http`-free URL query/fragment scrubbers shared by `sparql_engine_exception.dart` and `http_transport_utils.dart` so `sparql.dart` remains free of `package:http` and `http_parser`.
*   **Proposed Changes:**
    *   Update `SparqlException` doc comment (`L3–L6`, referencing `` `SparqlEngineException` `` in backticks) while leaving all `0.2.0` `SparqlProtocolException` classes unchanged.
    *   Move `_stripQueryAndFragment` and `_stripQueriesFromEmbeddedHttpUrls` (plus `_matchHttpSchemeAt` and `_isUrlTokenTerminator`) from [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) into `sparql_exception.dart` (`#L234-L318`) as package-internal `stripUrlQueryAndFragment(String input)` and `stripQueriesFromEmbeddedHttpUrls(String text)` with `///` dartdoc comments (not re-exported in `sparql.dart`'s `show` list).

#### 3. [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) (`packages/sparql/lib/src/http/http_transport_utils.dart`, Modify)

*   **Type / Scope:** Shared HTTP endpoint, header, stream, and diagnostic transport utilities.
*   **Rationale:** Reuses the shared URL query scrubbers from `sparql_exception.dart`, adds source-safe diagnostic error scrubbing for `SparqlHttpHandler`, and validates forwarded proxy `Retry-After` headers cross-runtime without `dart:io`.
*   **Proposed Changes:**
    *   Import `parseHttpDate` alongside `CaseInsensitiveMap` from `package:http_parser/http_parser.dart`, and replace deleted local `_stripQueryAndFragment` / `_stripQueriesFromEmbeddedHttpUrls` calls (`L218, L235, L247`) with `stripUrlQueryAndFragment` and `stripQueriesFromEmbeddedHttpUrls` from `../protocol/sparql_exception.dart`.
    *   Add `String scrubDiagnosticErrorMessage(Object error)` extracting `error.message` when `error is http.ClientException` or `error is FormatException` (avoiding `ClientException.uri` and `FormatException.source`) and `error.toString()` otherwise, then applying `stripQueriesFromEmbeddedHttpUrls` and `formatDiagnosticExcerpt(..., maxCodeUnits: 512)`.
    *   Add `String? sanitizeOutboundRetryAfter(String? rawRetryAfter)` returning trimmed `rawRetryAfter` only when non-empty, passing `_isValidHeaderFieldValue`, and matching either ASCII `1*DIGIT` `delay-seconds` or a 29-character RFC 9110 §5.6.7 `IMF-fixdate` ending in `' GMT'` verified via `parseHttpDate(trimmed)` inside `try / on FormatException`; otherwise return `null`.

#### 4. [gsp_http_handler.dart](../../packages/sparql/lib/src/gsp/server/gsp_http_handler.dart) (`packages/sparql/lib/src/gsp/server/gsp_http_handler.dart`, Modify)

*   **Type / Scope:** Existing GSP HTTP server handler.
*   **Rationale:** Adopts shared `SparqlHttpResponse` (`GspResponse`), preserves single-subscription `body` streams on `404` path misses, and removes duplicate stream-discard logic.
*   **Proposed Changes:**
    *   Remove the local `final class GspResponse` declaration (extracted into [sparql_http_response.dart](../../packages/sparql/lib/src/http/sparql_http_response.dart#L8-L36)), import `../../http/sparql_http_response.dart`, and delete private `_discardStream` in favor of `discardStream` from `../../http/http_transport_utils.dart`.
    *   In `handle` (`L101–L211`), move step 1 (`reqPath`, `isExactStoreRoot`, and `directRelPath` evaluation returning `GspResponse(statusCode: 404)` when `!isExactStoreRoot && directRelPath == null`) **above** `try { ... } finally { if (!bodyConsumed) { discardStream(body); } }` so `404` path-mismatch returns never listen to or cancel `body`.

#### 5. [gsp_server.dart](../../packages/sparql/lib/gsp_server.dart) (`packages/sparql/lib/gsp_server.dart`, Modify)

*   **Type / Scope:** GSP server public barrel.
*   **Rationale:** Exposes `SparqlHttpResponse` alongside `GspResponse` and assigns `{@canonicalFor}` ownership so `dart doc` passes without `missing-from-search-index` or `orphaned-file` errors.
*   **Proposed Changes:**
    *   Import `src/http/sparql_http_response.dart` in lexical scope and add `/// {@canonicalFor gsp_http_handler.GspHttpHandler}` and `/// {@canonicalFor sparql_http_response.GspResponse}` to the library doc comment.
    *   Export `src/http/sparql_http_response.dart show GspResponse, SparqlHttpResponse;` and update `export 'src/gsp/server/gsp_http_handler.dart' show GspHttpHandler;`.

#### 6. [sparql_executor.dart](../../packages/sparql/lib/src/protocol/sparql_executor.dart) (`packages/sparql/lib/src/protocol/sparql_executor.dart`, Modify)

*   **Type / Scope:** Transport-free query and update executor contracts.
*   **Rationale:** Propagates per-operation deadlines through `SparqlQueryExecutor` and `SparqlUpdateExecutor` decorators and `SparqlHttpHandler` without introducing extra subinterfaces.
*   **Proposed Changes:**
    *   Add optional named `Duration? timeout` to `select`, `ask`, `construct`, `describe`, and `query` on `SparqlQueryExecutor` and to `update` on `SparqlUpdateExecutor`.
    *   Document on both interfaces that non-null `timeout <= Duration.zero` throws `RangeError` synchronously, and that server handlers such as `` `SparqlHttpHandler` `` delegate Phase 2 execution deadline enforcement directly to `timeout` rather than racing an outer handler timer.

#### 7. [sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart) (`packages/sparql/lib/src/protocol/sparql_engine_exception.dart`, Create — relocated to `packages/sparql/lib/src/sparql_engine_exception.dart` in `0.4.0`)

*   **Type / Scope:** Sealed local SPARQL engine exception hierarchy.
*   **Rationale:** Provides a disjoint sibling hierarchy to `SparqlProtocolException` so `SparqlHttpHandler` and application callers distinguish local engine `400`/`500`/`503` failures from upstream HTTP proxy `502`/`504` failures while scrubbing embedded URL queries, authority credentials, and control characters.
*   **Proposed Changes:**
    *   Import `package:rdf_dart/rdf_dart.dart show formatDiagnosticExcerpt` and `sparql_exception.dart` (`SparqlException`, `stripQueriesFromEmbeddedHttpUrls`, `stripUrlQueryAndFragment`).
    *   Define `sealed class SparqlEngineException implements SparqlException` with `@override final String redactedTarget` initialized via `formatDiagnosticExcerpt(stripUrlQueryAndFragment(target), maxCodeUnits: 512)` and `@override String toString() => '$runtimeType: $message';`.
    *   Sanitize `operation`, `expectedForm`, `actualKind`, and `limitName` via `formatDiagnosticExcerpt(..., maxCodeUnits: 120)` and sanitize `cause` into `final String causeMessage` via `formatDiagnosticExcerpt(stripQueriesFromEmbeddedHttpUrls(cause), maxCodeUnits: 512)` across six `final` subclasses with exact `message` templates:
        *   `SparqlSyntaxException({required String operation, required super.target, required String cause})` -> `'SPARQL syntax error during $operation on $redactedTarget: $causeMessage'`
        *   `SparqlDatasetConflictException({required String operation, required super.target, required String cause})` -> `'SPARQL dataset conflict during $operation on $redactedTarget: $causeMessage'`
        *   `SparqlEngineTimeoutException({required String operation, required this.timeout, required super.target, required String cause})` -> `'SPARQL engine timed out after ${timeout.inMilliseconds}ms during $operation on $redactedTarget: $causeMessage'`
        *   `SparqlEngineQuotaException({required String limitName, required this.maxAllowed, this.observed, required super.target})` -> `observed == null ? 'Engine quota $limitName ($maxAllowed) exceeded on $redactedTarget.' : 'Engine quota $limitName ($maxAllowed) exceeded (observed: $observed) on $redactedTarget.'`
        *   `SparqlEngineUnexpectedResultException({required String operation, required String expectedForm, required String actualKind, required super.target, required String cause})` -> `'Unexpected SPARQL engine result ($actualKind) when expecting $expectedForm during $operation on $redactedTarget: $causeMessage'`
        *   `SparqlEvaluationException({required String operation, required super.target, required String cause})` -> `'SPARQL evaluation failure during $operation on $redactedTarget: $causeMessage'`

#### 8. [sparql.dart](../../packages/sparql/lib/sparql.dart) (`packages/sparql/lib/sparql.dart`, Modify)

*   **Type / Scope:** Transport-free contracts public barrel.
*   **Rationale:** Exports `SparqlEngineException` and its six subtypes with single-owner `{@canonicalFor}` tags while preserving zero `package:http` or RDF syntax codec imports.
*   **Proposed Changes:**
    *   Add lexical `import 'src/protocol/sparql_engine_exception.dart';`, `{@canonicalFor}` tags for `SparqlEngineException` and all 6 subtypes, and `export 'src/protocol/sparql_engine_exception.dart' show SparqlDatasetConflictException, SparqlEngineException, SparqlEngineQuotaException, SparqlEngineTimeoutException, SparqlEngineUnexpectedResultException, SparqlEvaluationException, SparqlSyntaxException;`.
    *   Update the library doc comment to mention `[SparqlEngineException]` and [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart).

#### 9. [sparql_result.dart](../../packages/sparql/lib/src/protocol/sparql_result.dart) (`packages/sparql/lib/src/protocol/sparql_result.dart`, Modify)

*   **Type / Scope:** SPARQL query result models and shared RDF version-label parser.
*   **Rationale:** Memoizes `SparqlResultsDocument.minimumProfile` at construction time and hosts package-internal `tryParseRdfVersionLabel` without importing `http_parser` or RDF graph codecs into `sparql.dart` or `results_json.dart`.
*   **Proposed Changes:**
    *   Update `package:rdf_dart/rdf_dart.dart` `show` list (`L3–L10`) to add `Literal`, `RdfVersionProfile`, and `TripleTerm` (do **not** import unused `BaseDirection`, avoiding `unused_shown_name`).
    *   Define package-internal `RdfVersionProfile? tryParseRdfVersionLabel(String label)` mapping `'1.1'` -> `rdf11`, `'1.2-basic'` -> `rdf12Basic`, `'1.2'` -> `rdf12`, and `_` -> `null`, plus private `_termProfile(RdfTerm term)` (`term is TripleTerm` -> `rdf12`; `term is Literal && term.baseDirection != null` -> `rdf12Basic`; otherwise `rdf11`).
    *   Add `final RdfVersionProfile minimumProfile;` to `SparqlResultsDocument`.
    *   In `SparqlAskResult`, set `minimumProfile` to `version == null ? RdfVersionProfile.rdf11 : (tryParseRdfVersionLabel(validatedVersion!) ?? RdfVersionProfile.rdf11)`.
    *   In `SparqlSelectResults` factory (`L92–L200`), accumulate `maxTermProfile` across bound terms during the existing row loop (short-circuiting term checks once `rdf12` is reached) and store the higher of `maxTermProfile` and the version profile.
    *   Add optional `RdfVersionProfile? precomputedTermProfile` to `createSlotIndexedSelectResults` (`L458–L481`) so `SparqlJsonResultsDecoder` passes its already-accumulated term profile in `O(1)` (scanning non-null slots only if `precomputedTermProfile` is omitted).

#### 10. [sparql_json_results_codec.dart](../../packages/sparql/lib/src/results_json/sparql_json_results_codec.dart) (`packages/sparql/lib/src/results_json/sparql_json_results_codec.dart`, Modify)

*   **Type / Scope:** `.srj` JSON decoder (`SparqlJsonResultsDecoder`).
*   **Rationale:** Tracks the highest `RdfVersionProfile` across decoded `SELECT` cells in `O(1)` per bound term during `_decodeSelectResults` so decoded documents never require a second row scan.
*   **Proposed Changes:**
    *   Add `RdfVersionProfile` to the `package:rdf_dart/rdf_dart.dart` import.
    *   In `_decodeSelectResults` (`L313–L460`), maintain `var maxTermProfile = RdfVersionProfile.rdf11` updated on each decoded bound `RdfTerm` (`TripleTerm` -> `rdf12`; directional `Literal` -> `rdf12Basic`) and pass `precomputedTermProfile: maxTermProfile` to `createSlotIndexedSelectResults`.

#### 11. [content_negotiation.dart](../../packages/sparql/lib/src/media/content_negotiation.dart) (`packages/sparql/lib/src/media/content_negotiation.dart`, Modify)

*   **Type / Scope:** Inbound `Content-Type` and candidate-profile outbound `Accept` negotiation helpers.
*   **Rationale:** Eliminates duplicate `Accept` parsers, fixes empty-`codecs` crashes, fixes `;version=1.2;q=0` exclusions and `application/json` version-cap bypasses across both RDF graphs and `.srj`, omits unregistered `; charset=utf-8` on `.srj` headers, and parses SPARQL Protocol `POST` `Content-Type` headers.
*   **Proposed Changes:**
    *   Replace the local `tryParseRdfVersionLabel` definition (`L4–L7`) with `import '../protocol/sparql_result.dart' show tryParseRdfVersionLabel;` and `export '../protocol/sparql_result.dart' show tryParseRdfVersionLabel;`.
    *   Extract a shared `_parseAcceptRanges(String acceptHeader)` helper returning parsed `_ParsedAcceptRange` entries or `null` on malformed syntax, plus a shared candidate-profile `(mime, P in RdfVersionProfile where P.index >= minimumProfile.index)` scorer where `range.pinnedVersion != null` matches candidate `(mime, P)` only when `range.pinnedVersion == P`.
    *   Update `negotiateOutboundCodec` (`L482–L568`) to validate non-empty `acceptHeader` syntax first (`AcceptMalformed`), then return `const AcceptNotAcceptable('No supported RDF media type is configured.')` when `codecs.isEmpty`, and score candidate `(codec, P)` pairs via the shared scorer (formatting graph `Content-Type` headers with `; charset=utf-8` and optional `; version=${P.label}`).
    *   Add `sealed class ResultsJsonAcceptResolution` (`ResultsJsonAcceptMalformed(String detail)`, `ResultsJsonAcceptNotAcceptable(String detail)`, `ResultsJsonAcceptMatched(String contentTypeHeader)`) and `negotiateResultsJsonAccept(String? acceptHeader, RdfVersionProfile minimumProfile)` using the shared candidate-profile scorer across canonical `application/sparql-results+json` (`*/*`, `application/*`, `application/sparql-results+json`) and explicit-only `application/json` (blocking `application/json` for `P` whenever an explicit `application/sparql-results+json` range excluded `P` with `q=0` or carried incompatible `version=` parameter(s) without a positive canonical match for `P`), formatting outbound headers without `; charset=utf-8` (`'application/sparql-results+json'` or `'application/sparql-results+json; version=${P.label}'`).
    *   Add `sealed class ProtocolRequestContentType` (`ProtocolContentTypeMissing`, `ProtocolContentTypeMalformed(String detail)`, `ProtocolContentTypeUnsupported(String detail)`, `ProtocolContentTypeFormUrlEncoded`, `ProtocolContentTypeDirectQuery(RdfVersionProfile? version)`, `ProtocolContentTypeDirectUpdate(RdfVersionProfile? version)`) and `resolveProtocolRequestContentType(String? headerValue)`: map `null`/whitespace-only headers to `ProtocolContentTypeMissing`; malformed syntax or duplicate media parameters via `_tryParseStrictContentType` to `ProtocolContentTypeMalformed`; and non-UTF-8 `charset`, unrecognized `; version=`, any `; version=` on `application/x-www-form-urlencoded`, or unrecognized media parameters/types to `ProtocolContentTypeUnsupported`.

#### 12. [sparql_protocol_coding.dart](../../packages/sparql/lib/src/protocol/sparql_protocol_coding.dart) (`packages/sparql/lib/src/protocol/sparql_protocol_coding.dart`, Modify)

*   **Type / Scope:** Shared SPARQL 1.2 Protocol query/form parameter coding helpers.
*   **Rationale:** Shares strict `&`-segmented parameter decoding between `validateProtocolEndpointIri` and `SparqlHttpHandler` without duplicating percent-decoding or surrogate checks.
*   **Proposed Changes:**
    *   Add `List<(String, String)>? tryDecodeStrictSparqlParams(String raw, {required bool plusAsSpace})`:
        *   Return `const <(String, String)>[]` when `raw.isEmpty` (so `0`-byte form bodies yield `0` pairs rather than `[""]`).
        *   Split `raw` on `'&'`; return `null` if any segment is empty, lacks `'='` (`eq <= 0`, rejecting both `=val` empty keys and valueless `key` segments), fails `Uri.decodeComponent` UTF-8 decoding (translating `'+'` `0x2B` to `' '` `0x20` before `Uri.decodeComponent` only when `plusAsSpace` is `true`), contains an unpaired UTF-16 surrogate (`findUnpairedSurrogateOffset >= 0`), or has a decoded key outside `kReservedSparqlProtocolParams`.

#### 13. `packages/oxigraph/lib/src/oxigraph_base.dart` (Modify — Stage 1 Signature Alignment; Split into [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart) in `0.3.0`)

*   **Type / Scope:** Interim Stage 1 `SparqlQueryExecutor` / `SparqlUpdateExecutor` signature alignment on `OxigraphStore`.
*   **Rationale:** Keeps `packages/oxigraph` compiling cleanly under workspace `dart analyze --fatal-infos` and `dart test` immediately at the Stage 1 checkpoint before Stage 3 (Step 34) wires native FFI cancellation.
*   **Proposed Changes:**
    *   Add optional `{Duration? timeout}` to `update`, `query`, `select`, `ask`, `construct`, and `describe` (`L224–L381` in final `0.2.0`), synchronously validating `if (timeout != null && timeout <= Duration.zero) throw RangeError.value(timeout.inMicroseconds, 'timeout', 'timeout must be > Duration.zero.');` and forwarding `timeout: timeout` from `select`, `ask`, `construct`, and `describe` to `this.query(...)`.

#### 14. [sparql_contracts_and_escaping_test.dart](../../packages/sparql/test/sparql_contracts_and_escaping_test.dart) (`packages/sparql/test/sparql_contracts_and_escaping_test.dart`, Modify)

*   **Type / Scope:** Cross-runtime unit tests for contracts, datasets, results, and exceptions.
*   **Rationale:** Updates `_FakeQueryExecutor` and `_FakeUpdateExecutor` for `{Duration? timeout}` and verifies Stage 1 `minimumProfile` and `SparqlEngineException` invariants.
*   **Proposed Changes:**
    *   Add `{Duration? timeout}` to `_FakeQueryExecutor` (`L9–L72`) and `_FakeUpdateExecutor` (`L74–L95`).
    *   Add tests for:
        *   `SparqlResultsDocument.minimumProfile` returning `rdf11`, `rdf12Basic` (directional literal or `version: '1.2-basic'`), and `rdf12` (`TripleTerm` or `version: '1.2'`) across `SparqlAskResult`, `SparqlSelectResults`, and `sparqlJsonResults.decode`.
        *   All 6 `SparqlEngineException` subtypes implementing `SparqlException`, never matching `is SparqlProtocolException`, formatting nullable vs. non-null `observed` on `SparqlEngineQuotaException`, and scrubbing `//userinfo@`, `?query`/`#fragment` URLs, and control characters.

#### 15. [gsp_iri_and_negotiation_test.dart](../../packages/sparql/test/gsp_iri_and_negotiation_test.dart) (`packages/sparql/test/gsp_iri_and_negotiation_test.dart`, Modify)

*   **Type / Scope:** Content negotiation and transport utility unit tests.
*   **Rationale:** Verifies candidate-profile `Accept` negotiation, empty-`codecs` handling, `.srj` header formatting without `; charset=utf-8`, and `sanitizeOutboundRetryAfter`.
*   **Proposed Changes:**
    *   Assert `negotiateOutboundCodec` with `codecs: const []` returns `AcceptMalformed` on malformed `Accept` (`400`) and `AcceptNotAcceptable` (`406`) on absent or valid `Accept`, and matches `text/turtle;version=1.2;q=0, text/turtle` (`200 OK`) when `minimumProfile == rdf11`.
    *   Add unit tests for `negotiateResultsJsonAccept` covering absent `Accept` (`'application/sparql-results+json'`), `*/*`, `application/*`, `application/json`, `application/sparql-results+json;version=1.2;q=0, application/sparql-results+json` (`200 OK` on `rdf11`, `406` on `rdf12`), `application/sparql-results+json;version=1.1, application/json;q=0.8` (`406` on `rdf12`), `application/json, application/sparql-results+json;q=0` (`406`), and `'application/sparql-results+json; version=1.2'` emission without `; charset=utf-8`.
    *   Add unit tests for `sanitizeOutboundRetryAfter` (`'30'`, valid `' GMT'` `IMF-fixdate`, negative/non-ASCII/CRLF/obsolete-date rejection -> `null`).

#### 16. [gsp_client_server_test.dart](../../packages/sparql/test/gsp_client_server_test.dart) (`packages/sparql/test/gsp_client_server_test.dart`, Modify)

*   **Type / Scope:** GSP server handler tests.
*   **Rationale:** Verifies `SparqlHttpResponse` / `GspResponse` compatibility and proves `GspHttpHandler.handle` leaves single-subscription `body` streams unlistened on `404` path misses.
*   **Proposed Changes:** Add a regression test passing a single-subscription `StreamController<List<int>>` body to `GspHttpHandler.handle` at an unmatched path (`/other`), asserting `statusCode == 404` and reading the full payload from `controller.stream` afterward without `StateError`.

#### 17. [sparql_protocol.md](./sparql_protocol.md) (`docs/designs/sparql_protocol.md`, Modify)

*   **Type / Scope:** Approved `0.2.0` design specification.
*   **Rationale:** Records a concise supersession note at the `0.2.0` contract definitions so repository drift audits recognize the `0.3.0` additions (`Duration? timeout` on executors, `minimumProfile` on `SparqlResultsDocument`, and `SparqlEngineException`).
*   **Proposed Changes:** Add a `> [!NOTE]` callout under `### 2. Transport-Free Contracts...` linking to `./sparql_protocol_server.md` for those three additive refinements.

### Stage 2: `SparqlHttpHandler` ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) `0.3.0`), Cross-Runtime Tests, & Package Docs

#### 18. [sparql_http_handler.dart](../../packages/sparql/lib/src/protocol/server/sparql_http_handler.dart) (`packages/sparql/lib/src/protocol/server/sparql_http_handler.dart`, Create)

*   **Type / Scope:** Framework-neutral W3C SPARQL 1.2 Protocol HTTP server handler and co-located `SparqlServerDiagnostic`.
*   **Rationale:** Implements the complete server-side SPARQL 1.2 Protocol for `/query`, `/update`, and unified `/sparql` across `GET`, `HEAD`, and `POST` over transport-free executors.
*   **Proposed Changes:**
    *   Define `final class SparqlServerDiagnostic` (`statusCode`, `method` sanitized with `maxCodeUnits: 120`, `redactedTarget` precomputed from `formatRedactedEndpointTarget(endpointUri)`, `message` sanitized with `stripQueriesFromEmbeddedHttpUrls` + `formatDiagnosticExcerpt(..., maxCodeUnits: 512)`, optional `Object? cause`).
    *   Define `final class SparqlHttpHandler` validating `endpointIri` via `validateHttpEndpointBase(endpointIri, argName: 'endpointIri', allowQuery: false)`, requiring `queryExecutor != null || updateExecutor != null` (`ArgumentError`), freezing `graphCodecs`, validating `maxPayloadBytes > 0`, `maxDatasetIris > 0`, and `requestTimeout == null || requestTimeout > Duration.zero` (`RangeError`), and documenting Phase-1 vs. Phase-2 `requestTimeout` semantics.
    *   Implement `handle(method, requestUri, headers, body)` aligned 1:1 with Steps `1`–`9` in Section 4.2:
        1. Compare exact normalized `endpointUri.path` vs. `requestUri.path` (`''` -> `'/'`), returning `404` before `try / finally`; on match, start `Stopwatch` (if `requestTimeout != null`) and enter `finally` `if (!bodyConsumed) discardStream(body);`.
        2. Enforce allowed methods (`'POST'` when `queryExecutor == null`; `'GET'`, `'HEAD'`, `'POST'` otherwise -> `405` + `Allow`).
        3. Scan `requestUri.toString()` from index `0` for `'?'` / `'#'` (rejecting `#fragment` and trailing `?`/`#` -> `400`), decode non-empty URL query via `tryDecodeStrictSparqlParams(rawQuery, plusAsSpace: false)` (`400`), and fold `headers` in one pass (`400` on duplicate case-insensitive `Content-Length` or `Content-Type`, comma-join `Accept`).
        4. On `GET`/`HEAD`: validate `inspectContentLength(..., 0)` (`400`), URL query parameters (`query=`, `0..1` `version=`, `<= maxDatasetIris` `default-graph-uri` / `named-graph-uri` via `Iri.tryParse` -> `400`/`413`), and pre-execution `Accept` (`400`/`406` + `Vary: Accept`), then run Phase-1 `readBoundedStream(body, maxBytes: 0, throwOnOverflow: true, onSubscriptionChanged: ...)` (`ByteBudgetExceededException` or stream error -> `400`, Phase-1 timeout -> `503`).
        5. On `POST`: resolve `resolveProtocolRequestContentType` (`415` / `400` plus missing executor capability -> `415`), check `inspectContentLength(..., maxPayloadBytes)` (`ContentLengthMalformed` -> `400`, `ContentLengthExceedsLimit` -> `413`), read body via Phase-1 `readBoundedStream(body, maxBytes: expectedLength ?? maxPayloadBytes, throwOnOverflow: true, onSubscriptionChanged: ...)` (`503` on stall, `413` when `expectedLength == null` and overflowed, `400` on stream error or `expectedLength != null && bytes.length != expectedLength`), and decode UTF-8 (`allowMalformed: false`) checking `findUnpairedSurrogateOffset < 0` (`400`).
        6. Validate direct `POST` vs. form `POST` (`tryDecodeStrictSparqlParams(bodyText, plusAsSpace: true)`) across W3C's bindings (`400` on URL `?query=`/`?update=`/`?version=` on `POST`, mismatched dataset families, `query=` XOR `update=` violations, unknown `version=`, missing executor capability, or `Iri.tryParse == null`; `413` on `> maxDatasetIris`).
        7. On queries: pre-screen `Accept` on `POST` (`400`/`406`), check Phase-2 `remainingTimeout <= Duration.zero` (`-> 503`), invoke `queryExecutor.query(..., timeout: remainingTimeout)` inside a narrow `on StateError` (`-> 503`) block with no outer timer, run post-execution negotiation against `minimumProfile` (`406` + `Vary: Accept`), return empty `200 OK` on `HEAD`, and eagerly encode `.srj` bytes (`FormatException` -> `500`) or stream `codec.encodeUtf8Stream(graph)`.
        8. On updates: check Phase-2 `remainingTimeout <= Duration.zero` (`-> 503`), invoke `updateExecutor.update(..., timeout: remainingTimeout)` inside a narrow `on StateError` (`-> 503`) block with no outer timer, and return `204 No Content`.
        9. Map `SparqlEngineException`, `SparqlProtocolException` (using `sanitizeOutboundRetryAfter` on `429`/`503`), and uncaught errors (formatted via `scrubDiagnosticErrorMessage`) to empty-body `4xx`/`5xx` responses and invoke `onDiagnostic` inside `try / catch`.

#### 19. [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) (`packages/sparql/lib/protocol_server.dart`, Create)

*   **Type / Scope:** Server-only W3C SPARQL 1.2 Protocol public barrel (`7th` barrel in `packages/sparql`).
*   **Rationale:** Exposes `SparqlHttpHandler`, `SparqlHttpResponse`, and `SparqlServerDiagnostic` alongside codecs, contracts, models, and exceptions without bundling HTTP clients, `GspHttpHandler`, or `InMemoryDataset`.
*   **Proposed Changes:**
    *   Add lexical `import` directives for `src/http/sparql_http_response.dart`, `src/media/rdf_graph_media_codec.dart`, `src/protocol/server/sparql_http_handler.dart`, `src/protocol/sparql_engine_exception.dart`, `src/protocol/sparql_exception.dart`, `src/protocol/sparql_executor.dart`, `src/protocol/sparql_term_encoder.dart`, and `src/results_json/sparql_json_results_codec.dart` so all doc references and `{@canonicalFor}` tags resolve under `dart doc`.
    *   Declare `{@canonicalFor sparql_http_handler.SparqlHttpHandler}`, `{@canonicalFor sparql_http_handler.SparqlServerDiagnostic}`, and `{@canonicalFor sparql_http_response.SparqlHttpResponse}`.
    *   Export with explicit `show` lists:
        *   `SparqlHttpResponse` (`src/http/sparql_http_response.dart`)
        *   `RdfGraphMediaCodec` (`src/media/rdf_graph_media_codec.dart`)
        *   `SparqlHttpHandler`, `SparqlServerDiagnostic` (`src/protocol/server/sparql_http_handler.dart`)
        *   `SparqlQueryDataset`, `SparqlUpdateDataset` (`src/protocol/sparql_dataset.dart`)
        *   `SparqlEngineException` and all 6 subtypes (`src/protocol/sparql_engine_exception.dart`)
        *   `SparqlException`, `SparqlProtocolException`, and all 6 subtypes (`src/protocol/sparql_exception.dart`)
        *   `SparqlQueryExecutor`, `SparqlUpdateExecutor` (`src/protocol/sparql_executor.dart`)
        *   `SparqlAskResult`, `SparqlGraphResult`, `SparqlQueryResult`, `SparqlResultsDocument`, `SparqlSelectResults`, `SparqlSolution` (`src/protocol/sparql_result.dart`)
        *   `encodeSparqlTerm` (`src/protocol/sparql_term_encoder.dart`)
        *   `SparqlJsonResultsCodec`, `SparqlJsonResultsEncoder`, `sparqlJsonResults` (`src/results_json/sparql_json_results_codec.dart`)

#### 20. [protocol_server_test.dart](../../packages/sparql/test/protocol_server_test.dart) (`packages/sparql/test/protocol_server_test.dart`, Create)

*   **Type / Scope:** Cross-runtime (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`) server unit, wire, proxy, quota, timeout, and loopback client-server test suite.
*   **Rationale:** Verifies every branch of `SparqlHttpHandler` over fake/decorator executors and `MockClient.streaming` round-trips without requiring native FFI.
*   **Proposed Changes:**
    *   *Routing, `404` chaining, & method precedence:* Unified `/sparql`, query-only `/query`, update-only `/update`, internationalized `endpointIri` (`https://example.org/café/sparql`), `404` path misses (`/sparql` vs `/sparql/`) leaving single-subscription `body` unlistened and chaining into `GspHttpHandler` without firing `onDiagnostic`, and `405` + `Allow: GET, HEAD, POST` / `Allow: POST` (including rejecting `PUT` and `QUERY` with `405` before inspecting `#fragment` or headers).
    *   *URI, header, & framing validation:* Origin-form `/sparql?default-graph-uri=http://example.org/g`, `#fragment`, bare trailing `#`/`?`, empty `&`, empty keys (`=val`), valueless keys (`?query`, `update`), malformed `%HH`, lone surrogates, duplicate case-variant `Content-Length`/`Content-Type` headers (`400`), comma-joined `Accept` headers, `GET`/`HEAD` synchronous param/`Accept` rejection without awaiting stalled chunked streams, `GET`/`HEAD` `Content-Length > 0` / `1`-byte body (`400`) and stalled chunked probe (`503`), and `POST` premature EOF with `bytes.length < Content-Length` (`400` without executing `"DROP ALL"`).
    *   *`Content-Type`, parameter bindings, & quotas:* Missing `Content-Type` on `0`-byte and non-empty `POST` (`415`), `charset=UTF-16` (`415`), malformed/duplicate `Content-Type` params (`400`), unknown `version=` in URL/form params (`400`), unknown `; version=` on direct `Content-Type` (`415`), any `; version=` on `application/x-www-form-urlencoded` (`415`), URL `?query=`/`?update=`/`?version=` on `POST` (`400`), mismatched dataset parameter families on direct and form `POST` (`400`), URL literal `'+'` vs. form `'+'` -> `' '` decoding, `[...url, ...form]` dataset merging, `maxPayloadBytes` (`413`), `maxDatasetIris` (`1,025` params -> `413`), `#fragment` dataset IRIs (`200`/`204`), schemeless dataset IRI strings (`400`), empty `""` updates (`204`), and empty `""` queries delegated to `queryExecutor` (`SparqlSyntaxException` -> `400`).
    *   *Negotiation, two-phase deadlines, exceptions, & loopback:* Pre-execution `Accept` `406` short-circuiting, post-execution `minimumProfile` (`rdf11`, `rdf12Basic`, `rdf12`), `;version=1.2;q=0` (`200` on `rdf11`, `406` on `rdf12`), `version=1.1, application/json;q=0.8` (`406` on `rdf12`), `application/json` omitting `; charset=utf-8`, `graphCodecs: const []` (`406` on `CONSTRUCT`), `HEAD` `200 OK` empty body, eager `.srj` `maxTripleTermDepth` overflow (`500`), Phase-2 `remainingTimeout <= Duration.zero` (`503` instead of `RangeError` `500`), Phase-2 executor-owned deadline (verifying proxy `SparqlTimeoutException` returns `504` without an outer handler `503` race), scoped `StateError` (`503` on closed executor vs. `400`/`500` elsewhere), all 6 `SparqlEngineException` mappings, proxy `Retry-After` sanitization, empty `4xx`/`5xx` bodies, `onDiagnostic` `FormatException.source` / `?apikey=` scrubbing + throwing-callback isolation, and full `SparqlQueryHttpClient` / `SparqlUpdateHttpClient` <-> `SparqlHttpHandler` loopback interoperability.

#### 21. [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) (`packages/sparql/test/tree_shaking_smoke_test.dart`, Modify)

*   **Type / Scope:** `dart compile js -O1` dead-code elimination tests (`@TestOn('vm')`).
*   **Rationale:** Proves `protocol_server.dart` eliminates decoders and client/GSP classes in compiled JS bundles.
*   **Proposed Changes:**
    *   Add a test compiling `SparqlHttpHandler` with default codecs and asserting `SparqlHttpHandler`, `SparqlJsonResultsEncoder`, `TurtleEncoder`, and `NTriplesEncoder` are retained while `SparqlJsonResultsDecoder`, `TurtleDecoder`, `NTriplesDecoder`, `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `GspHttpHandler`, `InMemoryGraphStore`, and `InMemoryDataset` are absent.
    *   Add a second test compiling `SparqlHttpHandler` with `graphCodecs: const []` and asserting `TurtleEncoder` and `NTriplesEncoder` are also eliminated.

#### 22. [pubspec.yaml](../../packages/sparql/pubspec.yaml) (`packages/sparql/pubspec.yaml`, Modify)

*   **Type / Scope:** `package:sparql` package manifest.
*   **Rationale:** Bumps `package:sparql` to `0.3.0` and updates its package description to include the SPARQL 1.2 Protocol server handler while keeping zero new dependencies.
*   **Proposed Changes:** Update `version: 0.3.0` and change `description` to mention `SPARQL 1.2 Protocol HTTP clients/server`.

#### 23. [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) (`packages/oxigraph/pubspec.yaml`, Modify)

*   **Type / Scope:** `package:oxigraph` package manifest (updated in lockstep with Step 22 so workspace `dart pub get` resolves `sparql: ^0.3.0` at the Stage 2 checkpoint).
*   **Rationale:** Bumps `package:oxigraph` to `0.2.0` and aligns its `package:sparql` workspace constraint with `^0.3.0`.
*   **Proposed Changes:** Update `version: 0.2.0` and `sparql: ^0.3.0`.

#### 24. [CHANGELOG.md](../../packages/sparql/CHANGELOG.md) (`packages/sparql/CHANGELOG.md`, Modify)

*   **Type / Scope:** `package:sparql` release changelog.
*   **Rationale:** Documents `0.3.0` additions and contract refinements.
*   **Proposed Changes:** Prepend a `## 0.3.0` entry summarizing `package:sparql/protocol_server.dart` (`SparqlHttpHandler`, `SparqlHttpResponse`, `SparqlServerDiagnostic`), `GspHttpHandler` `404` stream preservation, `SparqlEngineException` subtypes, `Duration? timeout` on executors, `SparqlResultsDocument.minimumProfile`, and candidate-profile `.srj` / graph `Accept` negotiation.

#### 25. [README.md](../../packages/sparql/README.md) (`packages/sparql/README.md`, Modify)

*   **Type / Scope:** `package:sparql` package documentation.
*   **Rationale:** Documents the 7-barrel layout, `SparqlHttpHandler` usage, `/sparql` + `/store` `404` router chaining, `onDiagnostic` logging, two-phase `requestTimeout` delegation, and URL `'+'` vs. form `'+'` percent-encoding note for `Uri.http(..., queryParameters)` callers.
*   **Proposed Changes:** Update the barrel table from 6 to 7 barrels ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) + `SparqlEngineException` in `sparql.dart` + `SparqlHttpResponse` in `gsp_server.dart`) and add a `SPARQL 1.2 Protocol Server (package:sparql/protocol_server.dart)` section.

#### 26. [sparql_protocol_example.dart](../../packages/sparql/example/sparql_protocol_example.dart) (`packages/sparql/example/sparql_protocol_example.dart`, Modify)

*   **Type / Scope:** Runnable `package:sparql` protocol example.
*   **Rationale:** Replaces ad-hoc mock response wiring with an end-to-end loopback demonstration pairing `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` against `SparqlHttpHandler`.
*   **Proposed Changes:** Update both `queryClient` and `updateClient` (`L148–L157`) to query-free `https://rdf.example.org/sparql`, back `SparqlHttpHandler` with a minimal in-file memory `SparqlQueryExecutor` / `SparqlUpdateExecutor` inside `MockClient.streaming`, and demonstrate `update`, `select`, `ask`, `construct`, and `onDiagnostic`.

### Stage 3: `OxigraphStore` (`packages/oxigraph` `0.2.0`) FFI Upgrade, 34-Test W3C Conformance Gate, & Workspace Index

#### 27. [dartdoc_options.yaml](../../packages/oxigraph/dartdoc_options.yaml) (`packages/oxigraph/dartdoc_options.yaml`, Create)

*   **Type / Scope:** `package:oxigraph` API documentation analyzer config.
*   **Rationale:** Enforces the same zero-broken-link / zero-missing-symbol `dart doc` gate used by `packages/sparql`.
*   **Proposed Changes:** Configure `dartdoc: errors: [broken-link, missing-from-search-index, orphaned-file, unresolved-doc-reference]` and `ignore: [ambiguous-reexport]` matching [dartdoc_options.yaml](../../packages/sparql/dartdoc_options.yaml).

#### 28. [.pubignore](../../packages/oxigraph/.pubignore) (`packages/oxigraph/.pubignore`, Create)

*   **Type / Scope:** `package:oxigraph` pub packaging exclusion list.
*   **Rationale:** Excludes local build artifacts, Rust `target/` outputs, offline W3C generator scripts, and generated W3C test corpora from package archives.
*   **Proposed Changes:** Exclude `.dart_tool/`, `build/`, `coverage/`, `doc/`, `pubspec.lock`, `rust/target/`, `.idea/`, `.vscode/`, `*.iml`, `.DS_Store`, `tool/`, and `test/w3c_sparql_protocol_test.dart`.

#### 29. [Cargo.toml](../../packages/oxigraph/rust/Cargo.toml) (`packages/oxigraph/rust/Cargo.toml`, Modify)

*   **Type / Scope:** Rust FFI crate manifest.
*   **Rationale:** Aligns crate version metadata with `packages/oxigraph` `0.2.0` while keeping `oxigraph = { version = "=0.5.13", default-features = false, features = ["rdf-12"] }`.
*   **Proposed Changes:** Bump `version = "0.2.0"`.

#### 30. [Cargo.lock](../../packages/oxigraph/rust/Cargo.lock) (`packages/oxigraph/rust/Cargo.lock`, Modify)

*   **Type / Scope:** Rust dependency lockfile.
*   **Rationale:** Keeps `Cargo.lock` synchronized with `oxigraph_dart_ffi` `0.2.0` so `--locked` native build hooks succeed without dirtying the working tree.
*   **Proposed Changes:** Update the root `oxigraph_dart_ffi` package entry version to `"0.2.0"`.

#### 31. [lib.rs](../../packages/oxigraph/rust/src/lib.rs) (`packages/oxigraph/rust/src/lib.rs`, Modify)

*   **Type / Scope:** Rust C ABI implementation wrapping `oxigraph` `0.5.13`.
*   **Rationale:** Implements `OxiCancelToken`, `base_iri`, complete query and update dataset overrides, pre-execution `USING`/`USING NAMED`/`WITH` conflict checks, non-overshooting `BoundedVecWriter` result-byte quotas, transactional pre-commit cancellation rollback, and token-free error strings.
*   **Proposed Changes:**
    *   Import `oxigraph::model::{GraphName, NamedNode, NamedOrBlankNode}` and `oxigraph::sparql::{CancellationToken, QueryEvaluationError, SparqlSyntaxError}`.
    *   Define `pub struct OxiCancelToken(CancellationToken)` and `#[unsafe(no_mangle)]` functions:
        *   `pub extern "C" fn oxi_cancel_token_new() -> *mut OxiCancelToken`
        *   `pub unsafe extern "C" fn oxi_cancel_token_cancel(token: *const OxiCancelToken)` (calling `(*token).0.cancel()`)
        *   `pub unsafe extern "C" fn oxi_cancel_token_free(token: *mut OxiCancelToken)` (dropping `Box::from_raw(token)`)
    *   Implement `BoundedVecWriter { buf: Vec<u8>, max_bytes: usize, exceeded: bool }` implementing `std::io::Write`: when `self.buf.len().saturating_add(chunk.len()) > self.max_bytes`, set `self.exceeded = true` and return `Err(std::io::Error::other("max_result_bytes exceeded"))`; otherwise reserve at most `self.max_bytes - self.buf.len()` additional capacity (`self.buf.reserve_exact(...)` when needed so `Vec` never doubles past `max_bytes`) and extend `self.buf`.
    *   Implement `format_redacted_syntax_error(err: &SparqlSyntaxError) -> String` extracting only numeric `line:column` coordinates from `err.to_string().strip_prefix("error at ")` (`"SPARQL syntax error at line {line}, column {col}."`), returning `"SPARQL syntax error."` when coordinates are absent—never interpolating parser token text or IRIs. Emit fixed source-free strings on `-1`, `-3`, `-4`, and `-5`.
    *   Extend `oxi_store_query` with `(handle, sparql_ptr, sparql_len, base_ptr, base_len, has_dataset: u8, default_graphs_ptr, default_graphs_len, named_graphs_ptr, named_graphs_len, max_result_bytes: usize, cancel_token: *const OxiCancelToken, out_buf)`:
        *   Configure `SparqlEvaluator::new()` with `.with_base_iri(base_str)` when `base_len > 0` (`-1` on error) and `.with_cancellation_token(token.clone())` when `!cancel_token.is_null()`.
        *   Parse query (`-2` with `format_redacted_syntax_error` on `SparqlSyntaxError`). When `has_dataset != 0`, split non-empty `\n`-joined `default_graphs` (no trailing `\n`) into `Vec<GraphName>` and `named_graphs` into `Vec<NamedOrBlankNode>` (`Vec::new()` when `len == 0`) and call **both** `prepared.dataset_mut().set_default_graph(default_vec)` and `prepared.dataset_mut().set_available_named_graphs(named_vec)`.
        *   Pass `&mut bounded` (`&mut BoundedVecWriter`) into `serialize_solutions_to_writer(&mut bounded, ...)`, `serialize_boolean_to_writer(&mut bounded, flag)`, and `RdfSerializer::from_format(RdfFormat::NTriples).for_writer(&mut bounded)`. On any `Err(e)`, check `if bounded.exceeded { return -7; }`, then `if matches!(e, QueryEvaluationError::Cancelled) || is_cancelled { return -6; }`, otherwise return `-3`. On `Ok`, transfer `bounded.buf` into `OxiBuffer::from_vec`.
    *   Extend `oxi_store_update` with `(handle, sparql_ptr, sparql_len, base_ptr, base_len, has_dataset: u8, using_graphs_ptr, using_graphs_len, using_named_graphs_ptr, using_named_graphs_len, cancel_token: *const OxiCancelToken, out_buf)`:
        *   Configure `SparqlEvaluator::new()` with optional `base_iri` and `cancellation_token`, and parse update (`-2` with `format_redacted_syntax_error`).
        *   When `has_dataset != 0`, inspect every `ds` in `prepared.using_datasets_mut()` **before** opening a transaction; if any `!ds.is_default_dataset()`, immediately return `-5`. Otherwise call `ds.set_default_graph(using_vec.clone())` and `ds.set_available_named_graphs(using_named_vec.clone())` on every `ds`.
        *   Match `store.start_transaction()` (`Ok(mut tx)` / `Err(_) => return -3`). Run `prepared.on_transaction(&mut tx).execute()`: on `Err(_)`, check `if is_cancelled { return -6; }` else `return -3;`. Immediately before `tx.commit()`, check `if is_cancelled { drop(tx); return -6; }`, then match `tx.commit()` (`Ok(()) => 0`, `Err(_) => -3`).

#### 32. [bindings.dart](../../packages/oxigraph/lib/src/ffi/bindings.dart) (`packages/oxigraph/lib/src/ffi/bindings.dart`, Modify)

*   **Type / Scope:** `dart:ffi` `@Native` C ABI bindings.
*   **Rationale:** Exposes `OxiCancelToken` and the extended `oxi_store_query` / `oxi_store_update` signatures with strict `isLeaf` discipline so worker isolates preserve Dart VM GC safepoints.
*   **Proposed Changes:**
    *   Declare `final class OxiCancelToken extends Opaque {}`.
    *   Declare `@Native<...>(isLeaf: true)` for `oxi_cancel_token_new`, `oxi_cancel_token_cancel`, `oxi_cancel_token_free`, `oxi_bytes_free`, and `oxi_store_free` (`oxi_store_new` remains `isLeaf: false`).
    *   Update `oxi_store_query` and `oxi_store_update` `@Native` declarations (`isLeaf: false`) to match Step 31's parameter lists.

#### 33. `packages/oxigraph/lib/src/cancellable_permit_queue.dart` (Create; Replaced by [permit_coordinator.dart](../../packages/oxigraph/lib/src/permit_coordinator.dart) in `0.3.0`)

*   **Type / Scope:** Internal `dart:collection` `LinkedList` cancellable semaphore/mutex.
*   **Rationale:** Bounds concurrent read isolates (`maxConcurrentQueries`) and serializes write updates (`1` permit) with `O(1)` waiter detachment on per-call `timeout` and zero extra dependencies.
*   **Proposed Changes:**
    *   Define `final class CancellablePermitQueue` backed by `LinkedList<_PermitWaiter>` (`final class _PermitWaiter extends LinkedListEntry<_PermitWaiter>`).
    *   Implement `Future<void> acquire({required String operation, required String target, Duration? timeout})`: grant immediately if `_available > 0`; otherwise enqueue `_PermitWaiter` with an optional `Timer(timeout, ...)` that calls `waiter.unlink()` in `O(1)` and completes its `Completer` with `SparqlEngineTimeoutException`.
    *   Implement `void release()` (handing the permit to the next linked waiter or incrementing `_available`) and `void close()` (unlinking all pending waiters and completing them with `StateError('OxigraphStore has already been closed.')`).

#### 34. `packages/oxigraph/lib/src/oxigraph_base.dart` (Modify — Stage 3 FFI Engine Upgrade; Split into [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart) & [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart) in `0.3.0`)

*   **Type / Scope:** Full `OxigraphStore` `0.2.0` FFI implementation (`SparqlQueryExecutor`, `SparqlUpdateExecutor`, `Finalizable`).
*   **Rationale:** Wires store-level `baseIri`, query/update datasets, `maxResultBytes`, `maxConcurrentQueries`, `CancellablePermitQueue`, unconditional `OxiCancelToken` cancellation, chunked `N-Triples` decoding, safe `close()` draining, and `SparqlEngineException` mapping.
*   **Proposed Changes:**
    *   Add `defaultMaxResultBytes = 16 * 1024 * 1024` and `defaultMaxConcurrentQueries = 8`. Update `factory OxigraphStore.memory({Iri? baseIri, int maxResultBytes = defaultMaxResultBytes, int maxConcurrentQueries = defaultMaxConcurrentQueries})` throwing `RangeError` when `maxResultBytes <= 0` or `maxConcurrentQueries <= 0`, and `ArgumentError` when `baseIri != null && (!baseIri.isAbsoluteIri || baseIri.hasUserInfo)`. Expose `final Iri? baseIri`, `final int maxResultBytes`, `final int maxConcurrentQueries`, and precompute `_redactedTarget` (`'oxigraph://memory'` when `baseIri == null`, otherwise query/fragment-stripped `formatDiagnosticExcerpt(..., maxCodeUnits: 512)`).
    *   Implement `length({Duration? timeout})`, `select`, `ask`, `construct`, `describe`, `query`, and `update` (all accepting `{Duration? timeout}` with **no** per-call `baseIri` parameter) as non-`async` outer methods enforcing synchronous preconditions (`_isClosed` -> `StateError`, `timeout != null && timeout <= Duration.zero` -> `RangeError`, unpaired UTF-16 surrogates via `findUnpairedSurrogateOffset` -> `ArgumentError`).
    *   Route `query` and `length` through `_readPermits` (`CancellablePermitQueue(maxConcurrentQueries)`) and `update` through `_writePermits` (`CancellablePermitQueue(1)`):
        *   Immediately after `await queue.acquire(...)`, synchronously check `if (_isClosed) { queue.release(); throw StateError('OxigraphStore has already been closed.'); }` and `if (remainingTimeout != null && remainingTimeout <= Duration.zero) { queue.release(); throw SparqlEngineTimeoutException(...); }` *before* incrementing `_inFlight` and reading `_handle.address`.
        *   Allocate `OxiCancelToken` unconditionally on every `query` and `update`, track active tokens in `Set<Pointer<OxiCancelToken>>`, set local `var timedOutByDeadline = false` inside the optional remaining-deadline `Timer` before calling `oxi_cancel_token_cancel`, and free the token + release the permit + decrement `_inFlight` (completing and clearing `_drainCompleter = null` when `_inFlight == 0`) strictly inside `isolateFuture.whenComplete(...)`. In `close()`, synchronously call `_readPermits.close()`, `_writePermits.close()`, and `oxi_cancel_token_cancel` on all active tokens before awaiting `_performClose()`.
        *   Pass only extracted local scalar/string values (`handleAddress`, `sparql`, `baseIriStr`, `\n`-joined dataset IRI strings with no trailing `\n`, `maxResultBytes`, `tokenAddress`) into top-level `Isolate.run` spawner wrappers (`_spawnQueryIsolate`, `_spawnUpdateIsolate`, `_spawnLengthIsolate`) invoking top-level `_executeQueryIsolate`, `_executeUpdateIsolate`, and `_executeLengthIsolate` functions (`L774–L970`) so the Dart VM closure `Context` inside `OxigraphStore` instance methods never captures `this` (`Finalizable`).
    *   Decode `status == 1` (`CONSTRUCT`/`DESCRIBE`) via `const Utf8Decoder(allowMalformed: false).fuse(ntriples.decoder).convert(payload)` (catching any post-FFI `.srj` or `N-Triples` `FormatException` as data-free `SparqlEvaluationException`), map Rust status `-1..-7` per the Section 5.2 table (`-6` -> `SparqlEngineTimeoutException` when `timedOutByDeadline` else `StateError`; `-7` -> `SparqlEngineQuotaException` with `observed: null`), and replace the six `SparqlUnexpectedResultException` throw sites (`L260–L381`) with `SparqlEngineUnexpectedResultException`.

#### 35. [oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart) (`packages/oxigraph/lib/oxigraph.dart`, Modify)

*   **Type / Scope:** `package:oxigraph` public barrel.
*   **Rationale:** Registers `{@canonicalFor oxigraph_base.OxigraphStore}` for strict `dart doc` checks and re-exports core SPARQL contracts, results (including `SparqlSolution`), and engine exceptions for single-import convenience.
*   **Proposed Changes:**
    *   Add lexical `import 'package:sparql/sparql.dart';` and `import 'src/oxigraph_base.dart';`, plus `/// {@canonicalFor oxigraph_base.OxigraphStore}` in the library doc comment.
    *   Export `src/oxigraph_base.dart show OxigraphStore;` and `package:sparql/sparql.dart show SparqlAskResult, SparqlDatasetConflictException, SparqlEngineException, SparqlEngineQuotaException, SparqlEngineTimeoutException, SparqlEngineUnexpectedResultException, SparqlEvaluationException, SparqlException, SparqlGraphResult, SparqlQueryDataset, SparqlQueryExecutor, SparqlQueryResult, SparqlResultsDocument, SparqlSelectResults, SparqlSolution, SparqlSyntaxException, SparqlUpdateDataset, SparqlUpdateExecutor;`.

#### 36. [generate_w3c_sparql_protocol_tests.dart](../../packages/oxigraph/tool/generate_w3c_sparql_protocol_tests.dart) (`packages/oxigraph/tool/generate_w3c_sparql_protocol_tests.dart`, Create)

*   **Type / Scope:** Offline W3C SPARQL Protocol conformance test generator (`--check` supported).
*   **Rationale:** Compiles all `34` `mf:ProtocolTest` entries from [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl) and `data1.nt`–`data3.nt` into a deterministic `@TestOn('vm')` test file while exiting `0` on `--check` when gitignored `./specs/rdf-tests-main` is absent.
*   **Proposed Changes:**
    *   Import `../../rdf_dart/tool/w3c_test_codegen.dart` and reuse `parseArgsAndResolveSpecs`, `loadManifestEntries`, `readRdfList`, `buildW3cBsdHeader`, `encodeDartString`, and `writeOrCheckGeneratedTargets`.
    *   Parse `specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl` and `data1.nt`–`data3.nt` (`package:rdf_dart/ntriples.dart`), extracting ordered `mf:entries` (`34` tests), `ut:graphData` (`ut:graph` + `rdfs:label` named graph IRIs), `ht:connectionAuthority`, ordered `ht:requests` (`ht:methodName`, `ht:absolutePath`, `ht:headers`, `ht:body` `cnt:chars` + `cnt:characterEncoding`), and `ht:resp` (`mf:expectedStatus` `hts:StatusCode2xx`/`3xx`/`4xx`, `mf:expectedFormat` `"boolean"`/`"tabular"`/`"RDF"`, `mf:expectedBoolean`).
    *   Encode `cnt:characterEncoding`: UTF-8 bytes for `"UTF-8"`, and UTF-16BE bytes with `0xFE, 0xFF` BOM for `"UTF-16"` (`:bad_query_non_utf8`, `:bad_update_non_utf8`).

#### 37. [w3c_sparql_protocol_test.dart](../../packages/oxigraph/test/w3c_sparql_protocol_test.dart) (`packages/oxigraph/test/w3c_sparql_protocol_test.dart`, Create, Generated)

*   **Type / Scope:** Generated 34-test W3C SPARQL Protocol conformance suite (`@TestOn('vm')`).
*   **Rationale:** Serves as the release specification gate proving `SparqlHttpHandler` + `OxigraphStore` pass all 34 official protocol tests end-to-end without unlisted package imports.
*   **Proposed Changes:** Import only `dart:async`, `dart:convert`, `dart:typed_data`, `package:iri/iri.dart`, `package:oxigraph/oxigraph.dart`, `package:rdf_dart/ntriples.dart show ntriples`, `package:rdf_dart/turtle.dart show turtle`, `package:sparql/protocol_server.dart`, and `package:test/test.dart` (do **not** import unlisted `package:http` or `package:http_parser`, and omit redundant `package:sparql/results_json.dart` since `protocol_server.dart` re-exports `sparqlJsonResults` while `oxigraph.dart` re-exports `SparqlAskResult` / `SparqlSelectResults`). For each test, create `OxigraphStore.memory(baseIri: Iri.parse('http://www.example/sparql/'))` and `SparqlHttpHandler(endpointIri: Iri.parse('http://www.example/sparql/'), queryExecutor: store, updateExecutor: store)`, seed `ut:graphData`, invoke `handler.handle(...)` directly with `Stream<List<int>>.value(...)`, and assert status class (`2xx` vs. `4xx`), `res.headers['content-type']` media family + parseable payload (`sparqlJsonResults` / `turtle` / `ntriples`) for `mf:expectedFormat`, and decoded `SparqlAskResult.value` for `mf:expectedBoolean`.

#### 38. [oxigraph_test.dart](../../packages/oxigraph/test/oxigraph_test.dart) (`packages/oxigraph/test/oxigraph_test.dart`, Modify)

*   **Type / Scope:** `OxigraphStore` unit, concurrency, quota, and cancellation test suite (`@TestOn('vm')`).
*   **Rationale:** Updates `0.1.0` syntax-error and synchronous closed-state assertions and verifies all `0.2.0` FFI invariants.
*   **Proposed Changes:**
    *   Add `@TestOn('vm')` header; assert `isA<SparqlSyntaxException>()` (`L133–L151`, verifying raw query tokens are absent from `e.message` and `e.toString()`); and assert synchronous closed `StateError` via closures (`L154–L165`: `expect(() => store.select(...), throwsStateError)`, `expect(() => store.ask(...), throwsStateError)`, and `expect(() => store.length(), throwsStateError)`).
    *   Add tests covering:
        *   Synchronous preconditions (`ArgumentError` on unpaired surrogates and `#fragment`/`userInfo` `baseIri`; `RangeError` on `timeout <= Duration.zero` and non-positive `maxResultBytes`/`maxConcurrentQueries`; `?query` stripped from `_redactedTarget` when `baseIri` has a query).
        *   Store-level `baseIri` resolution on `CONSTRUCT` and `INSERT DATA`.
        *   Complete `SparqlQueryDataset` replacement (confirming inline `FROM` and unrequested store named graphs do not leak) and `SparqlUpdateDataset` (`WHERE`-only scoping).
        *   Pre-execution `USING` / `USING NAMED` / `WITH` conflict (`SparqlDatasetConflictException` with zero earlier statements committed in a multi-step update).
        *   `maxResultBytes` overflow (`SparqlEngineQuotaException` with `observed == null` on cross-join `SELECT` and `CONSTRUCT`).
        *   `SparqlEngineUnexpectedResultException` across `select`, `ask`, `construct`, and `describe` form mismatches.
        *   `maxConcurrentQueries` queue waiter timeout (`O(1)` unlink throwing `SparqlEngineTimeoutException` without leaking permits for subsequent queries and `length()`).
        *   Active timed-out multi-statement update rolling back earlier `INSERT DATA` triples inside the Rust transaction (`await store.length() == 0`), plus `close()` cancelling an untimed cross-join query (`StateError`) and draining cleanly.

#### 39. [oxigraph_example.dart](../../packages/oxigraph/example/oxigraph_example.dart) (`packages/oxigraph/example/oxigraph_example.dart`, Modify)

*   **Type / Scope:** Runnable `package:oxigraph` example.
*   **Rationale:** Demonstrates `OxigraphStore.memory(baseIri: ...)` serving both direct typed queries/updates with `timeout` and HTTP requests via `SparqlHttpHandler`.
*   **Proposed Changes:** Configure `baseIri`, run a relative-IRI `INSERT DATA` + `SELECT` with `timeout`, and dispatch a sample `GET` request directly through `SparqlHttpHandler.handle` using `const Stream<List<int>>.empty()` (without importing `package:http` or `package:http_parser`).

#### 40. [CHANGELOG.md](../../packages/oxigraph/CHANGELOG.md) (`packages/oxigraph/CHANGELOG.md`, Modify)

*   **Type / Scope:** `package:oxigraph` release changelog.
*   **Rationale:** Records `0.2.0` capabilities and exception updates.
*   **Proposed Changes:** Prepend a `## 0.2.0` section documenting store-level `baseIri`, query/update datasets + conflict checks, `maxResultBytes`, `maxConcurrentQueries`, transactional cancellation rollback, `SparqlEngineException` adoption, and 34/34 W3C SPARQL Protocol conformance.

#### 41. [README.md](../../packages/oxigraph/README.md) (`packages/oxigraph/README.md`, Modify)

*   **Type / Scope:** `package:oxigraph` package documentation.
*   **Rationale:** Documents `OxigraphStore` configuration (`baseIri`, `maxResultBytes`, `maxConcurrentQueries`, per-call `timeout`), `SparqlEngineException` handling, mounting `OxigraphStore` behind `SparqlHttpHandler`, and Linux `TMPDIR` native-asset test execution.
*   **Proposed Changes:** Replace the experimental `0.1.0` stub description with `0.2.0` API usage, concurrency/rollback behavior, and an explanation that Linux hosts where `/tmp` is mounted `noexec` require pointing `TMPDIR` at an executable workspace directory so the Dart test runner can `dlopen` staged native code assets.

#### 42. [README.md](../../README.md) (`README.md`, Modify)

*   **Type / Scope:** Workspace root documentation and design index.
*   **Rationale:** Registers `package:oxigraph` in the workspace packages table, updates `package:sparql` to reflect 7 barrels + `SparqlHttpHandler`, adds `packages/oxigraph` test commands (including the Linux `noexec` `/tmp` `TMPDIR` note), and links this design document under `## Design Documents`.
*   **Proposed Changes:**
    *   Add the `package:oxigraph` row to `## Packages`, update the `package:sparql` row to 7 barrels, and add the `TMPDIR` `packages/oxigraph` `dart test` subshell command (with the Linux `/tmp` `noexec` `dlopen` explanation) under `## Development Commands`.
    *   Append under `## Design Documents`: `* [docs/designs/sparql_protocol_server.md](./docs/designs/sparql_protocol_server.md) — Architecture and implementation specification for W3C SPARQL 1.2 Protocol HTTP server (package:sparql 0.3.0) and OxigraphStore (package:oxigraph 0.2.0).`

### Verification Plan

*   **Dependency Resolution & W3C Codegen Drift Checks** *(if gitignored `./specs/rdf-tests-main` is absent on a clean checkout, `--check` exits `0` via `w3c_test_codegen.dart`; stage `w3c/rdf-tests` at `specs/rdf-tests-main/` to verify full regeneration)*:
    *   `dart pub get`
    *   `(cd packages/sparql && dart run tool/generate_w3c_gsp_tests.dart --check && dart run tool/generate_w3c_results_json_tests.dart --check)`
    *   `(cd packages/oxigraph && dart run tool/generate_w3c_sparql_protocol_tests.dart --check)`
*   **Static Analysis, Formatting, and Documentation Gates (Zero Warnings/Infos):**
    *   `dart analyze --fatal-infos`
    *   `dart format --output=none --set-exit-if-changed .`
    *   `(cd packages/sparql && dart doc)`
    *   `(cd packages/oxigraph && dart doc)`
*   **Cross-Runtime `packages/sparql` Unit, Wire, Proxy, & Tree-Shaking Suite (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`):**
    *   `(cd packages/sparql && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)`
    *   *(Includes [tree_shaking_smoke_test.dart](../../packages/sparql/test/tree_shaking_smoke_test.dart) verifying `dart compile js -O1` symbol exclusion on [protocol_server.dart](../../packages/sparql/lib/protocol_server.dart) with default codecs and `graphCodecs: const []`.)*
*   **Native FFI `packages/oxigraph` Unit, Fault, & 34-Test W3C Conformance Suite (`vm:kernel`):**
    *   `(mkdir -p .dart_tool/tmp && cd packages/oxigraph && TMPDIR="$PWD/../../.dart_tool/tmp" dart test)`
    *   *(Overrides `TMPDIR` to an executable workspace directory because Linux hosts with `/tmp` mounted `noexec` block `dlopen` on staged native code assets; verifies `100%` pass rate across all `34` official W3C `sparql11/protocol/manifest.ttl` conformance tests plus concurrency, quota, and transactional rollback tests.)*
*   **Workspace Regression Suites (`packages/iri`, `packages/xsd`, `packages/rdf_dart`):**
    *   `(cd packages/iri && dart test)`
    *   `(cd packages/xsd && dart test)`
    *   `(cd packages/rdf_dart && dart test)`

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
