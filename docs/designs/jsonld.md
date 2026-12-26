# W3C JSON-LD 1.1 Processor & RDF 1.1 Dataset Codec (`package:jsonld` `0.1.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-12-22

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies **Milestone 1** of `package:jsonld` (`0.1.0`). Subsequent `package:jsonld` `0.2.0` ([jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md)) added `http: ^1.6.0` to [pubspec.yaml](../../packages/jsonld/pubspec.yaml) isolated to opt-in [http_loader.dart](../../packages/jsonld/lib/http_loader.dart) and [`lib/src/http/`](../../packages/jsonld/lib/src/http/) (`HttpDocumentLoader`, superseding the `package:http` Verification Plan check below with `--exclude=http_loader.dart --exclude-dir=http`), expanded [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) to `17` `export` directives (`47` public symbols: `compact` / `compactAsync`, `compactFromRdf` / `compactFromRdfAsync`, `flatten` / `flattenAsync`, `flattenCompacted` / `flattenCompactedAsync`, `JsonLdCompactOptions`, `JsonLdFlattenOptions`, `JsonLdCompactFromRdfOptions`, `JsonLdValueEncoder`, and `jsonLdValueEncoder`), extended [lax_iri_resolver.dart](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart) (`compactRelativeLaxIri`), [json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart) (`validateJsonIndent`, unified `writeJsonValue` indentation/input validation, and shared `SingleValueEncoderSink<T>` replacing `_SingleDatasetEncoderSink` in [jsonld_encoder.dart](../../packages/jsonld/lib/src/codec/jsonld_encoder.dart)), [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) (`fromRdfInternal`), [input.dart](../../packages/jsonld/lib/src/input.dart) (`extractContextInput`, `unwrapContextWrapper`, W3C structural predicates, and `addJsonLdValue`), [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart) (`InMemoryDocumentLoader.lookup` / `withSyncFallback` / `withAsyncFallback`, zero-copy `createOwnedUtf8RemoteDocument`, promoted `parseMediaTypeHeader` / `skipOws` / `trimOws`, and narrowed `on Exception` loader catches), and [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart) (`expandWithMetadataSync` / `expandWithMetadataAsync`), updated [w3c_jsonld_comparator.dart](../../packages/jsonld/test/w3c_jsonld_comparator.dart) (`@context` ordered arrays) and [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) (`5` separate profile tests), and expanded [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) to `6` suites (`1,177` active W3C JSON-LD 1.1 tests). Subsequent `package:jsonld` `0.3.0` ([jsonld_framing.md](./jsonld_framing.md)) exported W3C JSON-LD 1.1 Framing directly from [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) (`20` `export` directives, `54` public symbols: `frame` / `frameAsync`, `frameFromRdf` / `frameFromRdfAsync`, `JsonLdEmbed`, `JsonLdFrameOptions`, and `JsonLdFrameFromRdfOptions`, superseding the earlier `package:jsonld/framing.dart` reservation), added `LoadDocumentOptions.frameOptions`, `ActiveContext.baseDisposition`, `ExpansionStepper(frameExpansion: true)`, and `CompactionStepper` `@preserve` / `runRawCompaction*` / `opaqueJsonContainers` seams, expanded [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) to `7` compiled JS tests (`6` profiles + HTTP positive control), and expanded [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) to `7` suites (`1,250` active W3C JSON-LD 1.1 tests).

JavaScript Object Notation for Linked Data (JSON-LD) lets web APIs, Verifiable Credentials, Schema.org metadata publishers, and Decentralized Identifiers represent directed RDF graphs inside standard JSON documents by mapping property names and values to Internationalized Resource Identifiers (IRIs) and datatypes through a `@context` dictionary. W3C [JSON-LD 1.1](https://www.w3.org/TR/json-ld11/) (local copy [JSON-LD 1.1.html](../../specs/JSON-LD%201.1.html)) and [JSON-LD 1.1 Processing Algorithms and API](https://www.w3.org/TR/json-ld11-api/) (local copy [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html)) standardize the context resolution, document expansion, and bidirectional RDF dataset conversion rules that bridge JSON payloads and W3C Resource Description Framework (RDF) stores.

Today, the `egm_rdf` Dart Pub Workspace ([pubspec.yaml](../../pubspec.yaml)) provides W3C RDF 1.1/1.2 terms, indexed graphs and datasets, N-Triples, N-Quads, Turtle, TriG, RDFS/D-entailment reasoning, and W3C `RDFC-1.0` canonicalization in `package:rdf_dart` ([rdf_dart.md](./rdf_dart.md), [rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md)). Sibling workspace packages provide IETF RFC 8785 JSON Canonicalization Scheme (JCS) in `package:rfc8785` ([rfc8785.md](./rfc8785.md)), SPARQL 1.2 HTTP clients and servers in `package:sparql` ([sparql_protocol.md](./sparql_protocol.md)), and embedded RocksDB quad storage in `package:oxigraph` ([oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md)). However, the workspace has no W3C JSON-LD 1.1 processor or `Dataset` codec integrating `package:rdf_dart`, `package:iri`, `package:xsd`, and `package:rfc8785` identically across Native Dart (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).

This document specifies Milestone 1 (`0.1.0`) of `package:jsonld` ([`packages/jsonld`](../../packages/jsonld/), `sdk: ^3.14.0`), a pure-Dart W3C JSON-LD 1.1 processor and W3C RDF 1.1-only `Dataset` serializer and deserializer depending directly at runtime only on workspace siblings `iri: ^1.0.0`, `xsd: ^1.1.0`, `rfc8785: ^1.0.0`, and `rdf_dart: ^0.5.0`. `package:jsonld` `0.1.0` pairs domain-disambiguated input descriptors (`JsonLdInput`, `JsonLdContextInput`) and a `dart:convert` `JsonLdCodec` (`Codec<Dataset, String>`) with an acyclic three-tier internal module graph and two composable `O(1)`-call-stack heap steppers (`ContextProcessingStepper` and `ExpansionStepper`). That architecture shares one context and expansion engine across zero-`Future` synchronous calls and asynchronous `DocumentLoader` calls while preserving IEEE-754 binary64 numeric parity across all three Dart targets without `dart:convert` `jsonDecode`. It also enforces uniform RFC 7493 I-JSON noncharacter checking (`allowJsonNoncharacters: false` by default) on `@type: @json` and `rdf:JSON` payloads, and eliminates the context, expansion, `toRdf`, and `package:rfc8785` subsystems from web builds calling only `fromRdf`, `const JsonLdEncoder()`, or `jsonld.encode(dataset)`. Local `../../specs/` links in this document reference git-ignored specification and test-suite snapshots paired with canonical upstream URLs in [Additional Resources](#additional-resources).

### Impact, Cost, and Scope

*   **Objectives:** Deliver pure-Dart W3C JSON-LD 1.1 Context Processing, Expansion (`expand` / `expandAsync`), JSON-LD-to-RDF deserialization (`toRdf` / `toRdfAsync`), RDF-to-Expanded-JSON-LD serialization (`fromRdf`), offline-by-default document loader architecture (`SyncDocumentLoader`, `AsyncDocumentLoader`, `InMemoryDocumentLoader`), and `Dataset`-level `JsonLdCodec` (`const jsonld = JsonLdCodec()`) in a single `package:jsonld/jsonld.dart` barrel.
*   **State of the Art and Current Limits:** Applications in the `egm_rdf` workspace can parse N-Triples, N-Quads, Turtle, and TriG, canonicalize RDF 1.1 datasets with `rdfc10`, and validate `rdf:JSON` literals with `RdfReasoner.rdfsFull()`, yet cannot ingest or emit JSON-LD 1.1 documents. JSON-LD processors built on `dart:convert` `jsonDecode` and recursive `Future` functions diverge across `dart2js` versus VM/Wasm (silent duplicate-key erasure, 64-bit `int` vs. IEEE-754 `Number` parsing, `1e20` `.toInt()` clamping, and `-0.0` sign leaks), overflow the native call stack on deeply nested payloads, or maintain separate synchronous and asynchronous state machines.
*   **New Approach:**
    1. *Acyclic three-tier [`lib/src/`](../../packages/jsonld/lib/src/) architecture:* Own a local `O(1)`-stack encounter-order Tier 0 RFC 8259 parser (reusing `XsdDatatypes.double.tryDecode` from `package:xsd` for binary64 conversion) and ECMA-262-number-consistent writer inside `package:jsonld`, leaving `package:rfc8785` `1.0.0` untouched so Tier 1A (`fromRdf` and `JsonLdEncoder`) depends only on Tier 0, `package:rdf_dart`, and `package:xsd`.
    2. *Composable heap-frame steppers:* Separate `ContextProcessingStepper` (suspending only on uncached remote string `@context` and `@import` loads, including mid-`Create Term Definition` Step 21.3 scoped-context validation) from `ExpansionStepper`, driving synchronous (`0` `Future` allocations) and asynchronous callers from one `O(1)`-call-stack engine over immutable `ActiveContext` maps and per-call `SessionContextCache` deduplication.
    3. *Two-regime IRI validation and uniform `@type: @json` totality:* Fast-path valid RFC 3987 IRIs through `package:iri` while preserving lax JSON-LD IRI strings through Expansion until `toRdf` filtering (required by W3C `#tli12`, `#twf01`–`#twf04`, and `#twf07`), and enforce `allowJsonNoncharacters` (`false` default) uniformly across `expand`, `toRdf`, and `fromRdf` so every expanded `@type: @json` document converts to an RDF dataset accepted by `package:rdf_dart`'s `RdfDatatype.json`.
*   **Audience and Impact:**
    1. *Verifiable Credentials and cryptographic RDF pipelines:* Callers verifying W3C Verifiable Credentials (`JSON-LD -> toRdf -> rdfc10` SHA-256/SHA-384 canonical N-Quads) run offline against bundled `InMemoryDocumentLoader` catalogs with deterministic DoS quotas and secret-redacted error messages.
    2. *Workspace RDF stores and HTTP services:* `package:rdf_dart`, `package:sparql`, and `package:oxigraph` applications gain `jsonld.decode` / `jsonld.encode` (`application/ld+json`) alongside `nquads`, `trig`, `ntriples`, and `turtle`.
    3. *Upcoming `package:jsonld` milestones:* Milestone 2 (`0.2.0`: Compaction, Flattening, and `package:jsonld/http_loader.dart`) and Milestone 3 (`0.3.0`: `package:jsonld/framing.dart`) build directly on `0.1.0`'s frozen `JsonLdInput`, `RemoteDocument`, `Node Map Generation`, `JsonLdErrorCode`, and `sealed class JsonLdException` contracts without breaking changes.
*   **Risks and Payoffs:** Engineering risks center on W3C JSON-LD 1.1 HTML specification errata (scoped-context base URL rollback in `#tc024`, `@container: @type` context propagation in `#tc013`/`#tm008`, and Phase 5 W3C fixture HTTP `303` `documentUrl` updates in `remote-doc#t0006`), cross-runtime numeric edge cases in `[2^53, 10^21)`, and CPU/heap amplification from inline scoped-context bombs or `fromRdf` high-fanout predicates. Resolving these upfront yields `888` passing W3C JSON-LD 1.1 conformance tests (`371` `expand`, `449` `toRdf`, `53` `fromRdf`, and `15` non-HTML-extraction `remote-doc` tests) identically across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Resource and Bundle Cost:** Zero direct third-party runtime dependencies (workspace siblings `iri`, `xsd`, `rfc8785`, and `rdf_dart` only; zero `package:http` or HTML5 DOM dependencies), `0 KB` of static Unicode or float lookup tables added by `package:jsonld`, `O(1)` native call-stack usage, and dead-code elimination of decode/context/JCS modules in web builds calling `fromRdf`, `const JsonLdEncoder()`, or `jsonld.encode(...)` directly.
*   **Timeline and Phased Roadmap:** `package:jsonld` `0.1.0` is structured across five sequential implementation phases (workspace scaffolding + Tier 0 JSON/exceptions -> Tier 1A `fromRdf`/`JsonLdEncoder` -> `DocumentLoader` + `ContextProcessingStepper` -> `ExpansionStepper` + `Node Map Generation` + `toRdf`/`JsonLdCodec` + `dart compile js -O1` tree-shaking smoke tests -> W3C codegen, `888`-test multi-runtime verification, and documentation), followed by `0.2.0` (`compact`, `flatten`, [http_loader.dart](../../packages/jsonld/lib/http_loader.dart)) and `0.3.0` (`framing.dart`).
*   **Metrics and Exams:**
    *   *Mid-implementation exams:* Phase 1 passes Tier 0 RFC 8259 parser/writer, binary64 rounding, and redaction unit tests across `vm`, `dart2js`, and `dart2wasm`; Phase 2 passes multi-runtime `fromRdf` / `JsonLdEncoder` unit tests with zero imports of Tier 1B or `package:rfc8785`; Phase 3 passes standalone context-processing, `@import`, `@protected`, and scoped-context unit suites; Phase 4 passes processor/security unit suites and verifies via `dart compile js -O1` that encode-only programs emit zero symbols from Tier 1B or `package:rfc8785`.
    *   *Final exams:* `0` analyzer issues under `dart analyze --fatal-infos`, `0` drift under `dart run tool/generate_w3c_jsonld_tests.dart --check`, `100%` pass rate across all `888` active W3C JSON-LD 1.1 conformance tests, `>= 5,000`-depth stack-safety tests, context-bomb/diamond-DAG quota tests, and secret-redaction canary tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

--------------------------------------------------------------------------------

## The Problem

Dart and Flutter engineers working with Linked Data, RDF knowledge graphs, and Verifiable Credentials face six concrete problems today:

1. **Missing Multi-Runtime W3C JSON-LD 1.1 Processor and `Dataset` Codec:**
    *   `package:rdf_dart` supports N-Triples, N-Quads, Turtle, TriG, and `RDFC-1.0` canonicalization, but has no `application/ld+json` serializer or deserializer. Pipelines verifying W3C Data Integrity proofs or exchanging JSON-LD with web APIs cannot convert JSON-LD 1.1 documents (using `@version: 1.1`, `@import`, `@propagate`, `@protected`, `@nest`, `@included`, `@type: @json`, `@direction`, or type- and property-scoped contexts) into `Dataset` instances or serialize `Dataset` instances back to JSON-LD.
2. **`dart:convert` (`jsonDecode` and `JsonEncoder`) Violates W3C JSON-LD 1.1 and Diverges Across Dart Targets:**
    *   **Silent duplicate-key loss and BOM acceptance:** W3C JSON-LD 1.1 requires unique object member names, yet `dart:convert` `jsonDecode` silently overwrites duplicate keys (and on `chrome:dart2js`, browser `JSON.parse` strips duplicate keys before any Dart `reviver` runs), while `utf8.decode` silently strips leading `0xEF 0xBB 0xBF` byte-order marks forbidden by RFC 8259 §2.
    *   **Cross-runtime numeric corruption in `[2^53, 10^21)` and `-0.0`:** On `vm:kernel` and `chrome:dart2wasm`, `jsonDecode` parses integers up to signed 64-bit `int` and parses `1e400` as `double.infinity`, whereas on `chrome:dart2js` all numbers are IEEE-754 binary64 (`(1.0 as Object) is int == true`). In W3C `toRdf`, numbers with zero fractional part and `|v| < 1e21` (such as `1e20`) must serialize as exact `xsd:integer` decimal digits per W3C JSON-LD 1.1 API §8.6 `(value).toFixed(0)`, yet `(1e20).toInt()` clamps to `9223372036854775807` (`2^63 - 1`) on VM/Wasm and `Literal.integer` throws `RangeError` above `2^53 - 1` on `dart2js`. Meanwhile, `(-0.0).toStringAsExponential(15)` emits `"-0.000000000000000e+0"` on VM/Wasm (producing `"-0.0E0"` after zero-stripping and `e+` -> `E` normalization versus `"0.0E0"` on JS, violating W3C JSON-LD 1.1 API §8.6's canonical `"0.0E0"` rule), and W3C JSON-LD 1.1 `toRdf` mandates 15-fractional-digit `toExponential(15)` formatting rather than `package:xsd`'s shortest-roundtrip `XsdDatatypes.double.encode`.
3. **Synchronous `Codec<Dataset, String>` Ergonomics Conflict With Asynchronous `DocumentLoader` Execution:**
    *   Callers with inline `@context` definitions or pre-bundled context registries (and `dart:convert` `Codec<Dataset, String>` consumers) require synchronous execution with zero `Future` overhead, whereas W3C's `LoadDocumentCallback` is asynchronous to support HTTP context retrieval (`0.2.0`).
    *   Static URL pre-scanning before synchronous expansion fails on valid JSON-LD 1.1 documents: `"@context"` inside an `@type: @json` literal (`#tjs21`) is opaque data and must never be fetched; HTTP redirects (`RemoteDocument.documentUrl`, `#tc031`) alter the base IRI for nested relative `@context` and `@import` URLs; `@context` can be aliased inside an imported remote context; and `Create Term Definition` Step 21.3 (`#tc034`, `#t0126`, `#t0127`) dereferences remote scoped contexts mid-definition. Conversely, recursive `FutureOr` functions overflow the native call stack on deep inputs, and maintaining separate sync and async engines duplicates algorithmic logic across `0.1.0`–`0.3.0`.
4. **Input-Domain Ambiguity, Overload Proliferation, and Cross-Milestone Dart 3 Exhaustiveness Traps:**
    *   In W3C WebIDL, a `String` argument to `expand(input)` or `expandContext` denotes a **remote IRI to dereference**, whereas Dart callers also pass raw JSON `String` slices, UTF-8 `List<int>` slices, and pre-parsed `Object?` trees. Per-domain method naming across sync/async execution requires 30+ overloads once two-input operations (`expandContext`, `0.2.0` `compact`/`flatten`, `0.3.0` `frame`) are included, while passing raw JSON text `'{ "@id": ... }'` into an untyped `Object?` entry point hits W3C Expansion's top-level scalar rule and silently returns `[]` or an empty `Dataset()`.
    *   Shipping an incomplete `enum JsonLdErrorCode` or open `sealed class JsonLdException` in `0.1.0` breaks exhaustive Dart 3 `switch` statements when `0.2.0` activates `"IRI confused with prefix"` / [http_loader.dart](../../packages/jsonld/lib/http_loader.dart) and `0.3.0` activates Framing error codes (`"invalid frame"`, `"invalid @embed value"`).
5. **Specification Friction Between W3C JSON-LD 1.1, `package:iri`, and `package:rdf_dart`:**
    *   **Strict RFC 3987 `Iri` vs. lax JSON-LD Expansion strings:** `package:iri` rejects `<`, `>`, and spaces per RFC 3987, yet official positive W3C JSON-LD 1.1 tests `#tli12` (`"@base": "http://invalid/<>/"`), `#twf01`–`#twf05`, and `#twf07` require Context Processing and Expansion to preserve and resolve ill-formed IRI strings (`#twf01`–`#twf04`, `#twf07`) and ill-formed `@language` tags (`"a b"` in `#twf05`), omitting only the non-well-formed RDF triples during `toRdf` (which also drops unresolved relative IRIs when `baseIri` is omitted, unlike `trig.decode` in `package:rdf_dart`).
    *   **`@type: @json` totality vs. W3C RDF 1.2 `RdfDatatype.json`:** W3C JSON-LD 1.1 predates RDF 1.2 and permits Unicode noncharacters (`U+FDD0..U+FDEF`, `U+xFFFE`/`U+xFFFF`) in `rdf:JSON`, whereas `package:rdf_dart`'s `RdfDatatype.json` ([rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)) enforces RFC 7493 I-JSON (`jcsIJson`). Allowing noncharacters in `expand` `@type: @json` while rejecting them in `toRdf` makes `toRdf` fail on valid `expand` outputs (and leaks `JcsException` outside `sealed class JsonLdException` if uncaught).
    *   **RDF 1.2 dataset terms in `fromRdf`:** `package:rdf_dart` `Dataset` instances can hold RDF 1.2 quoted `TripleTerm`s and directional `@lang--dir` (`rdf:dirLangString`) literals, which W3C JSON-LD 1.1 `fromRdf` cannot represent without silent loss or non-standard encodings.
6. **Offline Context Bombs, Diamond-DAG Heap Exhaustion, Web Bundle Coupling, and Secret Exfiltration:**
    *   Even offline with zero network calls, small JSON-LD inputs can trigger repeated context evaluations across nested `@propagate: false` scoped contexts, `2^32` node/element expansion via 32-level in-memory `Object?` diamond DAGs, `maxQuads` evasion via millions of dropped `#twf*` triples, or `O(M^2)` value deduplication scans on high-fanout predicates in `fromRdf`.
    *   Coupling `fromRdf` / `JsonLdEncoder` (or `const jsonld = JsonLdCodec()`) eagerly to `JsonLdDecoder` links Context Processing, Expansion, `toRdf`, and `package:rfc8785` into encode-only web bundles.
    *   Echoing raw JSON scalar excerpts or unredacted context URLs (including `//userinfo@` credentials or `?api_key=...` query tokens) in `FormatException` messages leaks private JWK signing scalars and PII from Verifiable Credentials into crash logs.

--------------------------------------------------------------------------------

## Goals

*   **Workspace Package & JSON-LD 1.1 / RDF 1.1-Only Conformance (`package:jsonld` `0.1.0`):**
    *   Register [`packages/jsonld`](../../packages/jsonld/) in root [pubspec.yaml](../../pubspec.yaml) (`sdk: ^3.14.0`, direct runtime dependencies restricted to `iri: ^1.0.0`, `xsd: ^1.1.0`, `rfc8785: ^1.0.0`, and `rdf_dart: ^0.5.0`, leaving `package:rfc8785` `1.0.0` and `package:rdf_dart` `0.5.0` unmodified) and pass workspace `dart analyze --fatal-infos`.
    *   Pass all `888` active W3C JSON-LD 1.1 conformance tests offline across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`: `371` active tests in [expand-manifest.jsonld](../../specs/json-ld-api-main/tests/expand-manifest.jsonld), `449` active tests in [toRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/toRdf-manifest.jsonld) (verified via `areDatasetsIsomorphic` in `package:rdf_dart/isomorphism.dart`), `53` active tests in [fromRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/fromRdf-manifest.jsonld), and all `15` non-`HTML Script Extraction` tests in [remote-doc-manifest.jsonld](../../specs/json-ld-api-main/tests/remote-doc-manifest.jsonld) (exercised offline via Phase 5's simulated fixture loader in `0.1.0`, with live HTTP transport deferred to `0.2.0` `package:jsonld/http_loader.dart`).
    *   Enforce `@version: 1.1` exclusively (`#tep03`), `produceGeneralizedRdf: false` semantics in `toRdf`, and `O(1)` `dataset.minimumProfile` fast-fail validation in `fromRdf` (throwing `JsonLdProfileException` on RDF 1.2 `TripleTerm` or `Literal.baseDirection != null` `@lang--dir` quads).
*   **Opaque Input Descriptors & `Dataset` Codec Parity:**
    *   Export `abstract final class JsonLdInput` (`.json`, `.utf8`, `.parsed`, `.iri`, `.remote`) and `abstract final class JsonLdContextInput` (`.json`, `.utf8`, `.parsed`, `.iri`) backed by disjoint library-private `const` wrappers alongside `expand` / `expandAsync` (`List<Map<String, Object?>>`), `toRdf` / `toRdfAsync` (`Dataset`), and `fromRdf` (`List<Map<String, Object?>>`) configured by per-operation option classes (`JsonLdExpandOptions`, `JsonLdToRdfOptions`, `JsonLdFromRdfOptions`) and `enum RdfDirectionMode { i18nDatatype, compoundLiteral }`.
    *   Export `JsonLdCodec extends Codec<Dataset, String>`, `JsonLdDecoder` (`decodeInto`, quota-guarded `startChunkedConversion`, `SyncDocumentLoader`), `JsonLdEncoder` (context-free Expanded JSON-LD, `encodeTo`, `32 KiB`-batched single-dataset `startChunkedConversion`, single-pass collision-safe `preserveBlankNodeLabels: true`), and `const JsonLdCodec jsonld = JsonLdCodec()` using computed getters so `jsonld.encode(dataset)` never retains `JsonLdDecoder`.
*   **Composable `O(1)`-Stack Heap Steppers & Offline-by-Default Document Loading:**
    *   Implement `ContextProcessingStepper` and `ExpansionStepper` on explicit heap-allocated frame stacks (`O(1)` native call stack, verified on `>= 5,000`-level nested inputs across all three runtimes), driving synchronous calls with `0` `Future` allocations and suspending asynchronous calls strictly on session-cache misses at Context Processing Step 5.2 (remote string `@context`) and Step 5.6 (`@import`).
    *   Default `SyncDocumentLoader` and `AsyncDocumentLoader` to offline rejection (`JsonLdErrorCode.loadingDocumentFailed` / `loadingRemoteContextFailed`), ship immutable `InMemoryDocumentLoader`, stateless `RemoteDocument` (`.json`, `.utf8`, `.parsed` with `O(|V| + |E|)` identity-memoized construction snapshots and post-media-type consumption normalization, quote-aware RFC 9110 `contentType` normalization, and W3C §9.4.1 `application/ld+json` vs. `application/json` / `*/*+json` `contextUrl` rules), and `LoadDocumentOptions`.
*   **Cross-Runtime Numeric Fidelity, Uniform `allowJsonNoncharacters` Totality, & Two-Regime IRI Handling:**
    *   Parse raw JSON numbers directly to finite IEEE-754 binary64 via `XsdDatatypes.double.tryDecode` (`package:xsd`), enforce `double`-before-`int` `±(2^53 - 1)` bounds on `.parsed(Object?)` inputs, normalize materialized numbers (`±0.0 -> 0`, integral binary64 within `±(2^53 - 1) -> int`, else `double`), format `toRdf` `[2^53, 10^21)` integral floats via `BigInt.from(d).toString()` and `xsd:double` via `"0.0E0"` + 15-fractional-digit exponential strings into `Literal.typed`, and implement W3C §8.5 (`§8.5.2`) `fromRdf` `useNativeTypes` conversion via `XsdDatatypes.double.tryDecode`.
    *   Default `allowJsonNoncharacters` to `false` (opt-in `true`) uniformly across `expand` (`O(1)`-stack `@type: @json` scan), `toRdf` (`JcsCanonicalizer` with `JcsException` translation), and `fromRdf` (`rdf:JSON` parsing) while keeping regular JSON-LD strings permissive of noncharacters.
    *   Pair fast-path `package:iri` resolution with lax `String` RFC 3986 §5.2 resolution during Context Processing and Expansion, strict `IriTerm.tryParse` (excluding `rdf:langString` and `rdf:dirLangString` on `@type`) and `LanguageTag.tryParse` filtering at `toRdf` emission, and an optional `JsonLdWarningCallback? onWarning` for observing or throwing on dropped statements.
*   **Three-Tier Web Tree-Shaking, Two-Tier DoS Quotas, & Secret-Redacted Frozen Exceptions:**
    *   Keep Tier 1A (`fromRdf`, `JsonLdEncoder`) independent of Tier 1B (`ContextProcessingStepper`, `ExpansionStepper`, `Node Map Generation`, `toRdf`, `DocumentLoader`, `JsonLdInput`) and `package:rfc8785`, verified by a `dart compile js -O1` tree-shaking smoke test.
    *   Bound untrusted workloads via per-chain `maxRemoteContexts` (`JsonLdErrorCode.contextOverflow`) plus local DoS quotas (`maxRemoteContextLoads`, `maxContextEvaluations`, `maxNestingDepth`, `maxExpandedNodes`, `maxExpandedIriLength`, pre-drop `maxQuads`, and single-charge cumulative `maxInputBytes`) raising `JsonLdQuotaException`.
    *   Freeze all `49` reachable W3C JSON-LD 1.1 API (`47`) + 1.1 Framing (`2`) `enum JsonLdErrorCode` variants (omitting permanently excluded `invalidScriptElement` and `processingModeConflict`) and all four direct `final class` subtypes of `sealed class JsonLdException` (`JsonLdSyntaxException implements FormatException`, `JsonLdProcessingException implements FormatException`, `JsonLdQuotaException`, `JsonLdProfileException`) in `0.1.0`, returning `null` from `FormatException.source`, typing `cause` as `JsonLdException?`, omitting raw JSON/RDF literal scalar excerpts, and scrubbing `//***@`, `%2F%2F***%40`, `?query`, `#fragment`, and `Bidi_Control` characters across all diagnostic fields and warnings.

--------------------------------------------------------------------------------

## Non-Goals

*   **JSON-LD 1.0 Processing Mode & Unstandardized `1.2` Draft Placeholders:** `specVersion: "json-ld-1.0"`, `processingMode: "json-ld-1.0"`, `"processing mode conflict"`, removed 1.0-only error codes (`"recursive context inclusion"`, `"list of lists"`), and mechanical `"json-ld-1.2"` / `@version: 1.2` Editor's Draft placeholders in [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html) are excluded.
*   **Generalized RDF (`produceGeneralizedRdf: true`) & Direct RDF 1.2 Dataset Serialization:** Emitting blank-node predicates in `toRdf` and serializing RDF 1.2 `TripleTerm`s or native `rdf:dirLangString` (`@lang--dir`) literals in `fromRdf` are out of scope (RDF 1.2 <-> RDF 1.1 downgrade/upgrade transforms belong in `package:rdf_dart`).
*   **HTML `<script type="application/ld+json">` Extraction:** Optional W3C `processorFeature: "HTML Script Extraction"` ([html-manifest.jsonld](../../specs/json-ld-api-main/tests/html-manifest.jsonld), `"invalid script element"`, and the 3 HTML-extraction entries `#t0013`, `#tla02`, `#tla05` in [remote-doc-manifest.jsonld](../../specs/json-ld-api-main/tests/remote-doc-manifest.jsonld)) is excluded so `package:jsonld` retains zero HTML5 DOM parser dependencies.
*   **Milestone 2 (`0.2.0`) & Milestone 3 (`0.3.0`) Algorithms and HTTP Transport:** Compaction ([compact-manifest.jsonld](../../specs/json-ld-api-main/tests/compact-manifest.jsonld)), Flattening ([flatten-manifest.jsonld](../../specs/json-ld-api-main/tests/flatten-manifest.jsonld)), `package:http` + RFC 8288 `Link`-header transport (`package:jsonld/http_loader.dart`), and JSON-LD 1.1 Framing (`package:jsonld/framing.dart`, [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld)) are deferred to `0.2.0` and `0.3.0`.
*   **Modifying `package:rfc8785` `1.0.0`, Custom Public JSON AST Wrappers, or Single-Graph Codecs:** Altering `package:rfc8785` `1.0.0`, wrapping `expand`/`fromRdf` outputs in custom `JsonValue` classes, invoking dynamic `.toJson()` on custom Dart objects, or exposing lossy single-graph `Codec<Graph, String>` wrappers are out of scope.

--------------------------------------------------------------------------------

## Open Questions

*   None.

--------------------------------------------------------------------------------

## Critical User Journeys (CUJs)

### CUJ 1: Deserializing Verifiable Credentials and `@type: @json` Payloads to Canonical RDF 1.1 Datasets

*   **Given:** A Verifiable Credential verifier running on `vm:kernel`, `chrome:dart2js`, or `chrome:dart2wasm` configures an `InMemoryDocumentLoader` with bundled W3C credential contexts (`https://www.w3.org/ns/credentials/v2`). It receives a signed UTF-8 JSON-LD payload (`Uint8List`) containing `@version: 1.1`, `@protected` terms, scoped contexts, `1e20` (`[2^53, 10^21)`), `-0e0`, `1e21`, and an `@type: @json` claim (`{"b": [1, 56.0], "a": "A\u030a"}`), plus a second payload embedding Unicode noncharacter `"\uFFFE"` inside `@type: @json`.
*   **When:** The verifier calls `toRdf(JsonLdInput.utf8(vcBytes), documentLoader: loader)` (and `expand(JsonLdInput.utf8(vcBytes), documentLoader: loader)`), passes the resulting `Dataset` to `rdfc10.convert(dataset)` (`package:rdf_dart/canonicalization.dart`) and `RdfReasoner.rdfsFull().checkConsistency(dataset.defaultGraph)`, and runs both `expand` and `toRdf` on the `"\uFFFE"` payload.
*   **Then:**
    *   `toRdf` executes synchronously with `0` `Future` allocations and zero network I/O, deduplicating per-call context fetches through `SessionContextCache`. It formats `1e20` as `"100000000000000000000"^^xsd:integer`, `-0e0` as `"0"^^xsd:integer`, `1e21` as `"1.0E21"^^xsd:double`, and the `@type: @json` claim via `jcsIJson` as `'{"a":"Å","b":[1,56]}'^^rdf:JSON`, producing byte-identical `RDFC-1.0` canonical N-Quads across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` that pass `RdfReasoner.rdfsFull()` consistency checks.
    *   Both `expand` and `toRdf` reject the `"\uFFFE"` `@type: @json` payload deterministically with `JsonLdProcessingException` (`code == JsonLdErrorCode.invalidJsonLiteral`, implementing `FormatException` with `source == null` and mentioning `allowJsonNoncharacters: true`), leaking zero `JcsException` instances or raw claim values.

### CUJ 2: Expanding Multi-Context JSON-LD Documents Across Sync and Async Loaders With Silent-Drop Visibility

*   **Given:** A Linked Data ingestion service calls `expandAsync(JsonLdInput.iri(docIri), documentLoader: customAsyncLoader)` on an `application/json` endpoint whose `RemoteDocument` carries a post-redirect `documentUrl` and an RFC 8288 `contextUrl` referencing `@import` and a remote scoped `@context` (`#tc034`). Separately, it calls `toRdf(JsonLdInput.json(rawJsonWithoutBase), options: JsonLdToRdfOptions(onWarning: handleWarning))` on a document containing an unresolved relative `"@id": "alice"` and an ill-formed `"@language": "en US"`.
*   **When:** `expandAsync` and `toRdf` execute across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Then:**
    *   `ExpansionStepper` applies `RemoteDocument.contextUrl` (because `contentType` is `application/json`, whereas `application/ld+json` ignores `contextUrl`). `ContextProcessingStepper` suspends only on uncached `@context` and `@import` IRIs, caches `(parsedDoc, redirectedDocumentUrl)` per call so repeated references fetch once, and resolves nested relative contexts against `redirectedDocumentUrl`, returning identical `List<Map<String, Object?>>` trees across all three targets.
    *   On `rawJsonWithoutBase`, `toRdf` conforms to W3C JSON-LD 1.1 by omitting the unresolved relative-IRI and ill-formed language-tag triples while firing credential- and query-redacted `JsonLdWarning` events to `onWarning` (allowing callers either to log dropped statements or to throw directly from `onWarning` for fail-fast rejection).

### CUJ 3: Serializing RDF 1.1 Datasets to Expanded JSON-LD While Tree-Shaking the Decode Engine on Web

*   **Given:** A browser/Wasm frontend imports `package:jsonld/jsonld.dart` and constructs an RDF 1.1 `Dataset` containing named graphs, `rdf:List` chains (including nested lists `#tli03` and cross-graph shared list nodes `#t0020`), `BlankNode('z0')` alongside anonymous `BlankNode()` instances, `rdf:JSON` literals, and `i18n-datatype` / `compound-literal` directional strings. It also holds an RDF 1.2 `Dataset` containing a `TripleTerm` or `Literal.lang('hello', 'en', BaseDirection.rtl)`.
*   **When:** The frontend compiles with `dart compile js -O1` calling only `const JsonLdEncoder(ordered: true, useNativeTypes: true, rdfDirection: RdfDirectionMode.i18nDatatype).convert(dataset)` (or `fromRdf` / `jsonld.encode(dataset)`), and also invokes the encoder on the RDF 1.2 dataset.
*   **Then:**
    *   The RDF 1.1 dataset serializes identically across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` with Unicode scalar code-point key ordering, single-pass collision-safe `"_:z0"` and `"_:b0"` blank-node labels, valid `@list` and `@direction` folding, and normalized `rdf:JSON` AST structural deduplication and serialization through `writeJsonValue` / `encodeJsonString` ([json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart)).
    *   The compiled `dart2js` output excludes `ContextProcessingStepper`, `ExpansionStepper`, `NodeMapGenerator`, `toRdf`, `InMemoryDocumentLoader`, and `package:rfc8785` (`JcsCanonicalizer` / `JcsException`).
    *   The RDF 1.2 dataset fails fast before emitting output to the sink with `JsonLdProfileException` (`detectedProfile`, `<redacted-literal>` / query-stripped `offendingQuadExcerpt`, and guidance pointing `@lang--dir` callers to `RdfDirectionMode`).

### CUJ 4: Defending Services Against Context Bombs, Diamond DAGs, and Secret Exfiltration

*   **Given:** A multi-tenant API endpoint running `package:jsonld` with default quotas receives five untrusted inputs: (a) a cyclic or `> maxRemoteContexts` remote-context / `@import` chain, (b) `10,000` sibling nodes referencing distinct remote context URLs, (c) an offline 20 KB payload with deeply nested `@propagate: false` inline scoped contexts, (d) a 32-level shared-reference `Object?` diamond DAG passed to `expand(JsonLdInput.parsed(dag))`, and (e) a malformed Verifiable Credential containing `"privateKeyMultibase": "zSECRET_KEY_991"`, an explicit `"@type": "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString"` value without `@language`, an IRI key `"https://user:pass@ctx.example/prop"`, and a context reference `"v1.jsonld?api_key=TOKEN_882"`.
*   **When:** The endpoint processes each untrusted request inside `try { ... } on JsonLdException catch (e) { ... }`.
*   **Then:**
    *   Case (a) throws `JsonLdProcessingException(code: JsonLdErrorCode.contextOverflow, ...)` (implementing `FormatException`); cases (b), (c), and (d) abort in bounded memory and CPU with `JsonLdQuotaException` naming the breached `JsonLdQuotaKind`, `maxAllowed`, and `observed`.
    *   Case (e) omits the ill-formed `rdf:langString` value without crashing `Literal.typed`. On syntax or context failure, it throws `JsonLdSyntaxException` or `JsonLdProcessingException` with `source == null`, `//***@` authority masking (including pre-escape RFC 6901 `jsonPointer` segment scrubbing), `?query` and `#fragment` stripped from structured URL/reference fields (`redactedDocumentUrl`, `redactedContextChain`, `offendingTerm`, and `JsonLdWarning` drops), `Bidi_Control` characters escaped, and zero bytes of `"zSECRET_KEY_991"` or `"TOKEN_882"` in `e.message` or `e.toString()`.

### CUJ 5: Running the 888-Test Offline Multi-Runtime W3C JSON-LD 1.1 Conformance Suite

*   **Given:** [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) resolves `<workspace-root>/specs/json-ld-api-main/tests/` relative to `Platform.script`, reads the local W3C manifests ([expand-manifest.jsonld](../../specs/json-ld-api-main/tests/expand-manifest.jsonld), [toRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/toRdf-manifest.jsonld), [fromRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/fromRdf-manifest.jsonld), and [remote-doc-manifest.jsonld](../../specs/json-ld-api-main/tests/remote-doc-manifest.jsonld)), and generates four committed `dart:io`-free test suites backed by a shared deduplicated fixture table and simulated offline loaders.
*   **When:** A developer or CI runs `dart run tool/generate_w3c_jsonld_tests.dart --check` and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` inside [`packages/jsonld`](../../packages/jsonld/).
*   **Then:** Drift check exits `0` (including when git-ignored `<workspace-root>/specs/` is absent in CI), and all `888` active W3C JSON-LD 1.1 tests execute offline and pass across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

--------------------------------------------------------------------------------

## Technical Plan (Architecture)

### 1. Public API Surface, Acyclic Three-Tier Module Graph, and Tree-Shaking

[`packages/jsonld`](../../packages/jsonld/) exposes one public barrel in `0.1.0` (`package:jsonld/jsonld.dart`), reserving `package:jsonld/http_loader.dart` for `0.2.0` (`package:http` + RFC 8288 `Link`-header loader) and `package:jsonld/framing.dart` for `0.3.0` (W3C JSON-LD 1.1 Framing).

Internally, [`lib/src/`](../../packages/jsonld/lib/src/) is partitioned into three acyclic tiers so `dart compile js -O1` dead-code-eliminates Context Processing, Document Loader, Expansion, Node Map Generation, `toRdf`, and `package:rfc8785` whenever an application calls only `fromRdf`, `const JsonLdEncoder()`, or `jsonld.encode(dataset)` directly. Web callers passing a converter polymorphically for serialization only should pass `const JsonLdEncoder()` rather than `jsonld`, because passing `JsonLdCodec` as an untyped `Codec<Dataset, String>` retains `JsonLdCodec.decoder` (`JsonLdDecoder`):

```mermaid
flowchart TD
    Pub["package:jsonld/jsonld.dart (0.1.0 Public Barrel)"]
    Codec["codec/jsonld_codec.dart (const jsonld / JsonLdCodec)"]
    FutureHttp["package:jsonld/http_loader.dart (Reserved 0.2.0)"]
    FutureFrame["package:jsonld/framing.dart (Reserved 0.3.0)"]

    subgraph Tier1A["Tier 1A: RDF-to-JSON-LD (Zero Context / Expansion / rfc8785 Imports)"]
        Encoder["codec/jsonld_encoder.dart (JsonLdEncoder)"]
        FromRdf["from_rdf/from_rdf_processor.dart (fromRdf)"]
    end

    subgraph Tier1B["Tier 1B: JSON-LD Input Pipeline (Tree-Shaken on Direct Encode-Only Builds)"]
        Decoder["codec/jsonld_decoder.dart (JsonLdDecoder)"]
        ToRdf["to_rdf/to_rdf_processor.dart (toRdf / toRdfAsync + JcsCanonicalizer)"]
        NodeMap["node_map/node_map_generator.dart (Shared by 0.1.0 toRdf, 0.2.0 flatten, 0.3.0 frame)"]
        Expand["expand/expansion_stepper.dart (ExpansionStepper: O(1) Heap Stack)"]
        Context["context/context_stepper.dart (ContextProcessingStepper + Immutable ActiveContext)"]
        Loader["loader/document_loader.dart (RemoteDocument, InMemoryDocumentLoader, SessionCache)"]
        Input["input.dart (Opaque JsonLdInput & JsonLdContextInput)"]
    end

    subgraph Tier0["Tier 0: Local Leaf Foundation"]
        JsonParser["json/json_parser.dart (Encounter-Order RFC 8259 Parser + UTF-8 Pre-Validator)"]
        JsonWriter["json/json_writer.dart (O(1)-Stack ECMA-262 Writer: writeJsonValue / encodeJsonString)"]
        ValueNorm["json/value_normalizer.dart (.parsed Normalizer/Snapshot, Structural Hash/Equals & Noncharacter Scanner)"]
        Collation["collation/code_point_order.dart (Unicode Scalar compareCodePoints)"]
        LaxIri["iri/lax_iri_resolver.dart (Fast-Path package:iri + Lax RFC 3986 Fallback)"]
        Quotas["quotas.dart (JsonLdProfiles, RdfDirectionMode, JsonLdQuotas, JsonLdWarning)"]
        Exceptions["exception.dart (Frozen 49-Code JsonLdErrorCode & 4-Branch JsonLdException)"]
    end

    RdfDart["package:rdf_dart + package:iri + package:xsd"]
    Rfc8785["package:rfc8785 (Untouched 1.0.0: jcs / jcsIJson)"]

    Pub --> Codec
    Pub --> Encoder
    Pub --> FromRdf
    Pub --> Decoder
    Pub --> ToRdf
    Pub --> Expand
    Pub --> Loader
    Pub --> Input
    Pub --> Quotas
    Pub --> Exceptions

    Codec --> Encoder
    Codec -.->|"computed decoder getter"| Decoder

    Encoder --> FromRdf
    Encoder --> JsonWriter
    FromRdf --> JsonParser
    FromRdf --> JsonWriter
    FromRdf --> ValueNorm
    FromRdf --> Collation
    FromRdf --> LaxIri
    FromRdf --> Quotas
    FromRdf --> Exceptions
    FromRdf --> RdfDart

    Decoder --> ToRdf
    ToRdf --> Expand
    ToRdf --> NodeMap
    ToRdf --> JsonWriter
    ToRdf --> Rfc8785
    ToRdf --> RdfDart
    NodeMap --> Collation
    NodeMap --> ValueNorm
    Expand --> Input
    Expand --> Context
    Expand --> Collation
    Expand --> ValueNorm
    Expand --> LaxIri
    Context --> Loader
    Context --> LaxIri
    Context --> Collation
    Context --> ValueNorm
    Input --> Loader
    Loader --> JsonParser
    Loader --> ValueNorm
    Loader --> Quotas
    Loader --> Exceptions
    Quotas --> Exceptions
    JsonParser --> RdfDart
    JsonParser --> Exceptions
    JsonWriter --> Exceptions
    ValueNorm --> RdfDart
    ValueNorm --> Exceptions
    LaxIri --> RdfDart

    FutureHttp -.-> Loader
    FutureFrame -.-> Expand
    FutureFrame -.-> NodeMap
```

#### Public API Signatures (`package:jsonld/jsonld.dart`)

Leaf [`lib/src/`](../../packages/jsonld/lib/src/) modules use inline backticks when referencing symbols declared in higher tiers so `dart analyze --fatal-infos` passes at every phase without upward imports and `dart doc --dry-run` passes with `unresolved-doc-reference: error` once [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) (with `/// @docImport` directives for cross-tier library documentation links) lands in Phase 4.

```dart
import 'dart:async';
import 'dart:convert';
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart';

/// Default W3C JSON-LD 1.1 Dataset codec (`application/ld+json`).
const JsonLdCodec jsonld = JsonLdCodec();

/// Standard W3C JSON-LD 1.1 IANA media-type `profile` parameter IRIs.
abstract final class JsonLdProfiles {
  static const String expanded = 'http://www.w3.org/ns/json-ld#expanded';
  static const String compacted = 'http://www.w3.org/ns/json-ld#compacted';
  static const String flattened = 'http://www.w3.org/ns/json-ld#flattened';
  static const String context = 'http://www.w3.org/ns/json-ld#context';
  static const String frame = 'http://www.w3.org/ns/json-ld#frame';
  static const String framed = 'http://www.w3.org/ns/json-ld#framed';
}

/// Disambiguated document input source for `expand`, `expandAsync`, `toRdf`,
/// and `toRdfAsync`, preventing `String`-as-JSON vs. `String`-as-IRI and
/// `Uint8List`-as-`List<Object?>` overload hazards across `0.1.0`–`0.3.0`.
abstract final class JsonLdInput {
  const factory JsonLdInput.json(String json, [int start, int? end]);
  const factory JsonLdInput.utf8(List<int> utf8Bytes, [int start, int? end]);

  /// Wraps an in-memory JSON value tree; do not feed `dart:convert`
  /// `jsonDecode` output here (use [JsonLdInput.json] or [JsonLdInput.utf8]
  /// for wire JSON to preserve duplicate-key rejection and `> 2^53` fidelity).
  const factory JsonLdInput.parsed(Object? value);
  const factory JsonLdInput.iri(Iri url);
  const factory JsonLdInput.remote(RemoteDocument document);
}

/// Disambiguated external context input for `expandContext` (and `0.2.0`
/// `compact` / `flatten` context parameters).
abstract final class JsonLdContextInput {
  const factory JsonLdContextInput.json(String json, [int start, int? end]);
  const factory JsonLdContextInput.utf8(
    List<int> utf8Bytes, [
    int start,
    int? end,
  ]);

  /// Wraps an in-memory context map/array/IRI; do not pass `dart:convert`
  /// `jsonDecode` output (use [JsonLdContextInput.json] or
  /// [JsonLdContextInput.utf8] for wire JSON contexts).
  const factory JsonLdContextInput.parsed(Object? context);
  const factory JsonLdContextInput.iri(Iri url);
}

/// W3C JSON-LD 1.1 RDF 1.1 base-direction encoding mode (`rdfDirection`).
enum RdfDirectionMode {
  /// Encodes directional literals via `https://www.w3.org/ns/i18n#<lang>_<dir>`.
  i18nDatatype,

  /// Encodes directional literals as blank nodes with `rdf:value`,
  /// `rdf:direction`, and optional `rdf:language`.
  compoundLiteral,
}

/// Options passed to [SyncDocumentLoader] and [AsyncDocumentLoader].
final class LoadDocumentOptions {
  final String? profile;
  final List<String> requestProfiles;

  const LoadDocumentOptions({
    this.profile,
    this.requestProfiles = const <String>[],
  });
}

/// Dereferenced JSON-LD or JSON document descriptor constructed via
/// domain-explicit factories so raw JSON text and pre-parsed Dart trees are
/// never confused. Payload storage remains package-private and stateless
/// across calls.
final class RemoteDocument {
  /// Final post-redirect document IRI used as base IRI.
  final Iri documentUrl;

  /// ASCII-lowercased media type essence (`type/subtype` without parameters).
  final String contentType;

  /// Optional context IRI from an HTTP RFC 8288 `Link` header (resolved
  /// against [documentUrl] by the loader before construction).
  final Iri? contextUrl;

  /// Optional media-type `profile` parameter.
  final String? profile;

  factory RemoteDocument.json(
    String json, {
    required Iri documentUrl,
    String contentType = 'application/ld+json',
    Iri? contextUrl,
    String? profile,
  });

  factory RemoteDocument.utf8(
    List<int> utf8Bytes, {
    required Iri documentUrl,
    String contentType = 'application/ld+json',
    Iri? contextUrl,
    String? profile,
  });

  factory RemoteDocument.parsed(
    Object? document, {
    required Iri documentUrl,
    String contentType = 'application/ld+json',
    Iri? contextUrl,
    String? profile,
  });
}

/// Synchronous document loader signature.
typedef SyncDocumentLoader = RemoteDocument Function(
  Iri url, {
  LoadDocumentOptions options,
});

/// Asynchronous document loader signature (`SyncDocumentLoader` is directly
/// assignable without wrapper classes because `RemoteDocument` subtypes
/// `FutureOr<RemoteDocument>`).
typedef AsyncDocumentLoader = FutureOr<RemoteDocument> Function(
  Iri url, {
  LoadDocumentOptions options,
});

/// Default offline [SyncDocumentLoader] rejecting all external IRI loads.
RemoteDocument offlineSyncDocumentLoader(
  Iri url, {
  LoadDocumentOptions options = const LoadDocumentOptions(),
});

/// Default offline [AsyncDocumentLoader] rejecting all external IRI loads.
FutureOr<RemoteDocument> offlineAsyncDocumentLoader(
  Iri url, {
  LoadDocumentOptions options = const LoadDocumentOptions(),
});

/// Immutable in-memory registry of pre-bundled contexts and fixture documents
/// usable directly as either a [SyncDocumentLoader] or [AsyncDocumentLoader].
final class InMemoryDocumentLoader {
  const InMemoryDocumentLoader.empty();
  factory InMemoryDocumentLoader(Map<Iri, RemoteDocument> documents);
  factory InMemoryDocumentLoader.fromJsonMap(Map<String, String> jsonByIri);

  RemoteDocument call(
    Iri url, {
    LoadDocumentOptions options = const LoadDocumentOptions(),
  });
}

/// Resource bounds protecting untrusted JSON-LD and RDF conversions against
/// stack, memory, and CPU amplification. Set any field to `null` to uncap for
/// trusted workloads.
final class JsonLdQuotas {
  static const int defaultMaxRemoteContexts = 32;
  static const int defaultMaxRemoteContextLoads = 64;
  static const int defaultMaxContextEvaluations = 32768;
  static const int defaultMaxNestingDepth = 512;
  static const int defaultMaxExpandedNodes = 500000;
  static const int defaultMaxExpandedIriLength = 32768;
  static const int defaultMaxQuads = 1000000;
  static const int defaultMaxInputBytes = 16777216; // 16 MiB

  final int? maxRemoteContexts;
  final int? maxRemoteContextLoads;
  final int? maxContextEvaluations;
  final int? maxNestingDepth;
  final int? maxExpandedNodes;
  final int? maxExpandedIriLength;
  final int? maxQuads;
  final int? maxInputBytes;

  const JsonLdQuotas({
    this.maxRemoteContexts = defaultMaxRemoteContexts,
    this.maxRemoteContextLoads = defaultMaxRemoteContextLoads,
    this.maxContextEvaluations = defaultMaxContextEvaluations,
    this.maxNestingDepth = defaultMaxNestingDepth,
    this.maxExpandedNodes = defaultMaxExpandedNodes,
    this.maxExpandedIriLength = defaultMaxExpandedIriLength,
    this.maxQuads = defaultMaxQuads,
    this.maxInputBytes = defaultMaxInputBytes,
  });
}

/// Non-fatal W3C JSON-LD 1.1 silent-drop warning categories.
enum JsonLdWarningKind {
  malformedIriDropped,
  malformedLanguageTagDropped,
  malformedDatatypeDropped,
  blankNodePredicateDropped,
  keywordFormIgnored,
}

/// Redacted diagnostic payload emitted when W3C JSON-LD 1.1 rules omit an
/// ill-formed term, `@`-keyword-like token, or statement.
///
/// Structured dropped IRI/reference arguments strip `?query` and `#fragment`
/// unconditionally, and the constructor scrubs [message] spans (`<...>`,
/// `scheme:\S+`, `//\S+`) before passing through `formatDiagnosticExcerpt`.
/// Callers requiring fail-fast strict behavior may throw directly from
/// [JsonLdWarningCallback]; processor steppers never catch or wrap exceptions
/// thrown by `onWarning`.
final class JsonLdWarning {
  final JsonLdWarningKind kind;
  final String message;
  JsonLdWarning({required this.kind, required String message});
}

typedef JsonLdWarningCallback = void Function(JsonLdWarning warning);

/// Options for `expand` and `expandAsync`.
final class JsonLdExpandOptions {
  final Iri? baseIri;
  final JsonLdContextInput? expandContext;
  final bool ordered;
  final bool allowJsonNoncharacters;
  final JsonLdQuotas quotas;
  final JsonLdWarningCallback? onWarning;

  const JsonLdExpandOptions({
    this.baseIri,
    this.expandContext,
    this.ordered = false,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Options for `toRdf` and `toRdfAsync`.
final class JsonLdToRdfOptions {
  final Iri? baseIri;
  final JsonLdContextInput? expandContext;
  final RdfDirectionMode? rdfDirection;
  final bool allowJsonNoncharacters;
  final JsonLdQuotas quotas;
  final JsonLdWarningCallback? onWarning;

  const JsonLdToRdfOptions({
    this.baseIri,
    this.expandContext,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Options for `fromRdf`.
final class JsonLdFromRdfOptions {
  final bool useNativeTypes;
  final bool useRdfType;
  final bool ordered;
  final RdfDirectionMode? rdfDirection;
  final bool allowJsonNoncharacters;
  final bool preserveBlankNodeLabels;
  final JsonLdQuotas quotas;

  const JsonLdFromRdfOptions({
    this.useNativeTypes = false,
    this.useRdfType = false,
    this.ordered = false,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.preserveBlankNodeLabels = true,
    this.quotas = const JsonLdQuotas(),
  });
}

/// Expands [input] synchronously into W3C Expanded JSON-LD form.
List<Map<String, Object?>> expand(
  JsonLdInput input, {
  JsonLdExpandOptions options = const JsonLdExpandOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
});

/// Expands [input] asynchronously into W3C Expanded JSON-LD form.
Future<List<Map<String, Object?>>> expandAsync(
  JsonLdInput input, {
  JsonLdExpandOptions options = const JsonLdExpandOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
});

/// Deserializes [input] synchronously into a W3C RDF 1.1 [Dataset] (adding
/// quads directly into caller-supplied [target] when provided).
///
/// Per W3C JSON-LD 1.1 `toRdf`, statements with unresolved relative IRIs (when
/// `baseIri` and `@base` are absent) or ill-formed IRIs/tags are omitted; use
/// [JsonLdToRdfOptions.onWarning] to observe or throw on dropped statements.
Dataset toRdf(
  JsonLdInput input, {
  Dataset? target,
  JsonLdToRdfOptions options = const JsonLdToRdfOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
});

/// Deserializes [input] asynchronously into a W3C RDF 1.1 [Dataset] (adding
/// quads directly into caller-supplied [target] when provided).
///
/// Per W3C JSON-LD 1.1 `toRdf`, statements with unresolved relative IRIs (when
/// `baseIri` and `@base` are absent) or ill-formed IRIs/tags are omitted; use
/// [JsonLdToRdfOptions.onWarning] to observe or throw on dropped statements.
Future<Dataset> toRdfAsync(
  JsonLdInput input, {
  Dataset? target,
  JsonLdToRdfOptions options = const JsonLdToRdfOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
});

/// Serializes an RDF 1.1 [dataset] synchronously into W3C Expanded JSON-LD.
///
/// Throws `JsonLdProfileException` if [dataset] contains RDF 1.2 terms.
List<Map<String, Object?>> fromRdf(
  Dataset dataset, {
  JsonLdFromRdfOptions options = const JsonLdFromRdfOptions(),
});

/// Tree-shakeable `dart:convert` [Codec] between RDF 1.1 [Dataset] instances
/// and W3C JSON-LD 1.1 strings (`application/ld+json`).
///
/// `encode` emits context-free Expanded JSON-LD (`fromRdf`), while `decode`
/// follows W3C JSON-LD 1.1 `toRdf` (omitting statements with unresolved
/// relative IRIs when `baseIri` and `@base` are absent). Uses computed
/// [encoder] and [decoder] getters so calling `jsonld.encode(dataset)` never
/// instantiates or retains [JsonLdDecoder]. Web callers passing polymorphic
/// converters for serialization only should pass `const JsonLdEncoder()` rather
/// than `jsonld`.
final class JsonLdCodec extends Codec<Dataset, String> {
  const JsonLdCodec({JsonLdEncoder? encoder, JsonLdDecoder? decoder});

  @override
  JsonLdEncoder get encoder;

  @override
  JsonLdDecoder get decoder;

  @override
  String encode(Dataset input);

  @override
  Dataset decode(String encoded, {Iri? baseIri});
}

/// Converts JSON-LD 1.1 strings and streams into RDF 1.1 [Dataset] collections.
///
/// Per W3C JSON-LD 1.1 `toRdf`, triples containing unresolved relative IRIs
/// (when neither [baseIri] nor inline `@base` is set) or ill-formed IRIs /
/// datatypes / language tags are omitted rather than throwing
/// [FormatException]; configure [onWarning] to observe or throw on dropped
/// statements.
final class JsonLdDecoder extends Converter<String, Dataset> {
  final Iri? baseIri;
  final JsonLdContextInput? expandContext;
  final RdfDirectionMode? rdfDirection;
  final bool allowJsonNoncharacters;
  final SyncDocumentLoader documentLoader;
  final JsonLdQuotas quotas;
  final JsonLdWarningCallback? onWarning;

  const JsonLdDecoder({
    this.baseIri,
    this.expandContext,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.documentLoader = offlineSyncDocumentLoader,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });

  @override
  Dataset convert(String input);

  /// Deserializes [input] directly into [target] (`baseIri ?? this.baseIri`).
  Dataset decodeInto(String input, Dataset target, {Iri? baseIri});

  @override
  StringConversionSink startChunkedConversion(Sink<Dataset> sink);
}

/// Serializes RDF 1.1 [Dataset] instances into W3C Expanded JSON-LD strings.
///
/// Emits context-free Expanded JSON-LD so [JsonLdEncoder] never links Context
/// Processing, Compaction, or Document Loaders into web bundles.
final class JsonLdEncoder extends Converter<Dataset, String> {
  final bool useNativeTypes;
  final bool useRdfType;
  final bool ordered;
  final RdfDirectionMode? rdfDirection;
  final bool allowJsonNoncharacters;
  final bool preserveBlankNodeLabels;
  final JsonLdQuotas quotas;

  const JsonLdEncoder({
    this.useNativeTypes = false,
    this.useRdfType = false,
    this.ordered = false,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.preserveBlankNodeLabels = true,
    this.quotas = const JsonLdQuotas(),
  });

  @override
  String convert(Dataset input);

  void encodeTo(Dataset input, StringSink out);

  /// Single-dataset chunked sink (`32,768`-code-unit batches); throws
  /// [StateError] if `add` is called more than once or after `close()`, and
  /// closes without emitting chunks if `0` datasets were added.
  @override
  Sink<Dataset> startChunkedConversion(Sink<String> sink);
}
```

### 2. Tier 0 Foundation: Encounter-Order RFC 8259 Parser, `.parsed` Normalizer, ECMA-262 Writer, and Unicode Code-Point Collation

*   **UTF-8 slice pre-validation and single-charge cumulative byte accounting ([json_parser.dart](../../packages/jsonld/lib/src/json/json_parser.dart)):**
    *   `maxInputBytes` tracks cumulative wire/synthetic input bytes across an operation's root input, `expandContext`, and distinct dereferenced remote documents (or across all `rdf:JSON` literals visited during a `fromRdf` call).
    *   On `JsonLdInput.utf8`, `JsonLdContextInput.utf8`, and `RemoteDocument.utf8`: validate slice bounds via `RangeError.checkValidRange(start, end, bytes.length)`. Debit `byteLength = actualEnd - start` against the call's remaining `maxInputBytes` budget **before** allocating any decoded `String` (throwing `JsonLdQuotaException(quota: JsonLdQuotaKind.maxInputBytes, ...)` on breach), and pass `preDebitedBytes: true` to the `String` parser so `.utf8` inputs are never double-charged.
    *   When `bytes is! Uint8List`, copy `bytes[start..actualEnd)` in one pass into a private `Uint8List`, testing `b < 0 || b > 0xFF` with relational operators (never bitwise `&`, which truncates to 32 bits on `dart2js`) and throwing `JsonLdSyntaxException` on out-of-range elements.
    *   Reject a leading UTF-8 BOM (`0xEF 0xBB 0xBF` at index `0` of the slice) before invoking `const Utf8Decoder(allowMalformed: false).convert(...)`. On `Utf8Decoder` `FormatException` or subsequent `String`-parser syntax error at UTF-16 offset `u16Pos`, run a cold-path RFC 3629 lead-byte scan to compute the exact original-container byte `offset` and 1-based `(line, column)` without paying offset-table overhead on valid documents.
*   **`O(1)`-stack iterative `String` RFC 8259 parser:**
    *   Validate `[start, end)` bounds via `RangeError.checkValidRange`. When `!preDebitedBytes` (direct `.json` `String` inputs and `fromRdf` `rdf:JSON` literals), fast-fail in `O(1)` when `actualEnd - start > remainingInputBytes` (every UTF-16 code unit encodes to `>= 1` UTF-8 byte) and debit exact UTF-8 byte counts of the raw input slice (`1..3` bytes per BMP unit, `4` bytes per surrogate pair, so `JsonLdInput.json(s)` and `JsonLdInput.utf8(utf8.encode(s))` enforce identical byte budgets even on `\uXXXX`-heavy strings).
    *   Reject unquoted leading `U+FEFF` (`0xFEFF` at `start`), accept only RFC 8259 §2 whitespace (`0x20`, `0x09`, `0x0A`, `0x0D`) between tokens, enforce `maxNestingDepth` on `{` and `[` frames (`depth == 0` permits root primitives only; `depth == 1` permits flat `{}`/`[]`), enforce an independent per-parse input-container ceiling (`quotas.maxExpandedNodes` on `{` and `[` allocations, capping `16 MiB` `[{},{},...]` `@type: @json` and `fromRdf` `rdf:JSON` payloads at `500,000` containers without sharing `ExpansionStepper`'s expanded-output node counter), and reject trailing non-whitespace tokens after the root value.
    *   Decode string escapes (`\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t`, `\uXXXX`), requiring high-surrogate escapes (`\uD800..\uDBFF`) or raw high surrogates to pair immediately with a low surrogate strictly inside `[start, actualEnd)`. When `allowNoncharacters == false` (used by `fromRdf` `rdf:JSON` parsing), reject all 66 Unicode noncharacters (`U+FDD0..U+FDEF` and `(cp & 0xFFFE) == 0xFFFE` across planes `0..16`).
    *   Populate `<String, Object?>{}` (`LinkedHashMap`) in document encounter order, checking `map.containsKey(decodedKey)` immediately on each decoded member name and failing at the duplicate key's opening `"` offset.
    *   Scan RFC 8259 §6 number token boundaries (`-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?`) in ~20 lines and delegate `[tokenStart, tokenEnd)` directly to `XsdDatatypes.double.tryDecode(input, tokenStart, tokenEnd)` (`package:xsd`, reusing its single-pass zero-mantissa short-circuit, `[-325, 309]` exponent bounds, and `768`-sticky-digit IEEE-754 binary64 conversion), rejecting `d == null || !d.isFinite` at `tokenStart` and normalizing via `normalizeJsonNumber(d)`:
        *   If `d == 0.0` (covering `-0.0` and `+0.0`), return `0` (`int`).
        *   If `d.truncateToDouble() == d && d.abs() <= 9007199254740991.0`, return `d.toInt()` (`int`).
        *   Otherwise return `d` (`double`).
*   **Pre-flight `.parsed(Object?)` normalizer, `O(|V| + |E|)` snapshotter, structural hash/equality, and `@type: @json` noncharacter scanner ([value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart)):**
    *   Provide `Object? freezeParsedDocumentSnapshot(Object? value)` for `RemoteDocument.parsed` construction: an `O(1)`-stack, `O(|V| + |E|)` defensive snapshotter memoizing visited containers in a `Map<Object, Object>.identity()` (`Map.unmodifiable` / `List.unmodifiable`) while rejecting active-ancestor reference cycles via a `Set<Object>.identity()`, so caller post-construction mutations cannot alter stored `RemoteDocument`s and 32-level diamond DAGs snapshot in linear time and memory without unrolling shared subtrees.
    *   Traverse `JsonLdInput.parsed`, `JsonLdContextInput.parsed`, and post-media-type `RemoteDocument.parsed` payloads via `normalizeParsedJsonValue` iteratively on a heap stack (`O(1)` native call stack), returning detached mutable `Map<String, Object?>` / `List<Object?>` copies so downstream algorithms never mutate caller-owned or cached collections:
        1. Test `if (v == null || v is bool)` -> debit `4` synthetic bytes against `maxInputBytes` and accept as-is.
        2. Test `else if (v is double)` **before** `v is int` -> reject `!v.isFinite`, debit `8` synthetic bytes against `maxInputBytes`, and apply `normalizeJsonNumber(v)` (converting `-0.0 -> 0` and integral `1.0 -> 1` identically across VM, JS, and Wasm).
        3. Test `else if (v is int)` (reachable only for non-`double` 64-bit `int` on VM and `dart2wasm`) -> reject values outside `[-9007199254740991, 9007199254740991]` with `JsonLdSyntaxException` advising wire JSON text input or `"@type": "xsd:integer"` string representation, else debit `8` synthetic bytes against `maxInputBytes`.
        4. Test `else if (v is String)` -> verify `findUnpairedSurrogateOffset(v) < 0` (`package:rdf_dart/rdf_dart.dart`, `findUnpairedSurrogateOffset` returns `-1` when valid) and debit `2 + utf8ByteLengthSlice(v)` against `maxInputBytes`.
        5. Reject `v is TypedData || v is ByteBuffer` **before** `v is List`, and reject `BigInt` and custom objects without invoking `.toJson()` or `.toString()`.
        6. On `List` and `Map` (accepting any `Map` whose runtime keys are all surrogate-free `String`s, checking `clonedMap.containsKey(key)` to reject duplicate `String` keys on custom-equality `Map` inputs with `JsonLdSyntaxException`, and debiting `2` synthetic delimiter bytes per container/element/entry plus `2 + utf8ByteLengthSlice(key)` per map key): enforce `maxNestingDepth`, enforce an independent per-normalization input-container ceiling (`quotas.maxExpandedNodes` when capped, without sharing `ExpansionStepper`'s expanded-output node counter), and enforce active-ancestor cycle detection with a single `Set<Object>.identity()` (permitting shared non-cyclic DAG subtrees while synthetic byte and container debits prevent numeric/container diamond-DAG heap exhaustion).
    *   Provide `int jsonStructuralHash(Object? value)` and `bool jsonStructuralEquals(Object? a, Object? b)`: `O(1)`-stack iterative JSON/JSON-LD structural hash and deep-equality helpers over normalized primitives, `List`s, and `Map`s, shared across `fromRdf` (Step 5.7.8), `NodeMapGenerator` (Steps 4.1.2, 6.5.2, 6.6.2.2, 6.7), and `ContextProcessingStepper` (`TermDefinition` Step 26 `@protected` `localContext` equivalence).
    *   Provide `bool containsUnicodeNoncharacter(Object? jsonTree)`: a zero-allocation `O(1)`-stack iterative scanner used by `ExpansionStepper` on `@type: @json` values when `!options.allowJsonNoncharacters`.
*   **`O(1)`-stack JSON writer and Unicode scalar code-point collation ([json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart), [code_point_order.dart](../../packages/jsonld/lib/src/collation/code_point_order.dart)):**
    *   `writeJsonValue` and `encodeJsonString` ([json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart)) serialize expanded `List<Map<String, Object?>>` trees iteratively in `O(1)` call-stack space (paired with a `32,768`-code-unit `BatchingStringSink` that holds back a trailing high surrogate `0xD800..0xDBFF` at flush boundaries so UTF-16 surrogate pairs are never split across chunks), escaping strings per RFC 8259 and W3C JSON-LD 1.1 API §8.6 (`\"`, `\\`, `\b`, `\f`, `\n`, `\r`, `\t`, `\u00xx` for remaining `0x00..0x1F`, never escaping `/` as `\/`) and formatting `double` values outside `±(2^53 - 1)` using the ~50-line `0 KB`-table ECMA-262 §7.1.12.1 ASCII normalizer over `double.toString()` (`k <= n <= 21` fixed integer digits without `".0"`, `0 < n < k` fixed decimal, `-6 < n <= 0` leading `0.000...`, else `d[.ddd]e[+|-]exp`), guaranteeing byte-identical JSON output across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   `compareCodePoints(String a, String b)` compares strings by **Unicode scalar value** (adjusting UTF-16 surrogate pairs vs. BMP `U+E000..U+FFFF` so `U+E000..U+FFFF` sorts *before* `U+10000..U+10FFFF`, matching `Iri.compareTo` in `package:iri`). All W3C JSON-LD `ordered: true` map/subject sorts and `@type` scoped-context ordering invoke standard `List.sort(compareCodePoints)` (worst-case `O(K log K)` stable sort across VM, Wasm, and JS, matching `package:rdf_dart`), whereas UTF-16 code-unit sorting is used strictly inside `package:rfc8785` for `@type: @json` JCS canonicalization.

### 3. Document Loading, Session Caching, and Composable `O(1)`-Stack Heap Steppers

*   **Stateless `RemoteDocument` immutability, post-media-type parsing, and `InMemoryDocumentLoader` contracts ([document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart)):**
    *   All three `RemoteDocument` factories (`.json`, `.utf8`, `.parsed`) normalize `contentType` per RFC 2045 / RFC 9110 using quote-aware `;` parameter scanning: trim optional whitespace (`OWS`), ASCII-lowercase `type/subtype` (`contentTypeEssence`), and when explicit `profile == null`, extract any `profile` parameter value (handling quoted `";"` substrings in preceding parameters and unquoting whitespace-separated profile URIs). Loaders resolve any relative HTTP `Link` `context` reference against `documentUrl` into an `Iri` before constructing `RemoteDocument.contextUrl`.
    *   **Stateless defensive freezing vs. uniform post-media-type consumption:** `RemoteDocument` carries zero mutable cross-call AST caches (`SessionContextCache` deduplicates repeated fetches within a single call). `RemoteDocument.utf8` copies a `Uint8List` via `Uint8List.fromList(utf8Bytes)` and wraps any non-`Uint8List` `List<int>` via `List<int>.unmodifiable(utf8Bytes)` so out-of-range integer elements (`< 0 || > 255`) are preserved rather than masked modulo `256` at construction and fail post-media-type validation (`loadingDocumentFailed` / `loadingRemoteContextFailed`). `RemoteDocument.parsed` freezes its input via `freezeParsedDocumentSnapshot` (`O(|V| + |E|)` identity-memoized snapshot, rejecting cycles without unrolling shared DAGs) on construction. All three variants (`.json`, `.utf8`, `.parsed`) defer UTF-8 decoding, JSON parsing, and quota-bounded `normalizeParsedJsonValue` execution until consumption **after** media-type validation (`remote-doc#t0004`) under the active operation's `JsonLdQuotas` via an unexported package-internal helper in [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart).
    *   **Media-type and `contextUrl` dispatch (W3C §9.4.1 Step 5, applied uniformly to `JsonLdInput.iri`, `JsonLdInput.remote`, and remote context / `@import` loads):**
        1. `contentTypeEssence == 'application/ld+json'`: accept document and **ignore** `RemoteDocument.contextUrl` (`remote-doc` `#t0001`, `#t0009`).
        2. `contentTypeEssence == 'application/json'` or `contentTypeEssence.endsWith('+json')` (other than `'application/ld+json'`): accept document and, for top-level document loads when `contextUrl != null`, apply `contextUrl` via `ContextProcessingStepper` passing `contextUrl.toString()` as `localContext` and `contextUrl` as `baseUrl` (`remote-doc` `#t0002`, `#t0003`, `#t0010`, `#t0011`).
        3. Any other media type: fail with `JsonLdProcessingException(code: JsonLdErrorCode.loadingDocumentFailed, ...)` on top-level document loads (`#t0004`) or `JsonLdErrorCode.loadingRemoteContextFailed` on remote context / `@import` loads.
    *   **`LoadDocumentOptions` population and loader error wrapping:** Top-level `JsonLdInput.iri` dereferences pass `const LoadDocumentOptions()`; remote `@context` (Step 5.2), `@import` (Step 5.6), and `JsonLdContextInput.iri` dereferences pass `const LoadDocumentOptions(profile: JsonLdProfiles.context, requestProfiles: [JsonLdProfiles.context])`. `offlineSyncDocumentLoader`, `offlineAsyncDocumentLoader`, and `InMemoryDocumentLoader.call` throw `JsonLdProcessingException(code: JsonLdErrorCode.loadingDocumentFailed, ...)` on uncached/missing IRIs (`InMemoryDocumentLoader.fromJsonMap` parses map keys via `Iri.parse` and registers `RemoteDocument.json` entries with `contentType: 'application/ld+json'`). Custom HTTP `AsyncDocumentLoader` implementations in `0.1.0` (and `HttpDocumentLoader` in `0.2.0`) populate `JsonLdProcessingException.httpStatusCode` directly (while Phase 5's offline fixture loader exercises HTTP `301`/`303`/`307` redirects and RFC 8288 `Link` headers for [remote-doc-manifest.jsonld](../../specs/json-ld-api-main/tests/remote-doc-manifest.jsonld) in `0.1.0`). At processor load sites, `JsonLdQuotaException` and `JsonLdProcessingException(code: JsonLdErrorCode.multipleContextLinkHeaders)` (`#t0012`) rethrow unwrapped, whereas any other loader failure or `RemoteDocument` validation failure (including malformed JSON inside `JsonLdInput.remote` per W3C `expand()` Step 4 or inside a remote context `#ter04`) wraps into `JsonLdProcessingException(code: loadingDocumentFailed | loadingRemoteContextFailed)`, preserving `inner.httpStatusCode` and `cause: inner` strictly when `inner is JsonLdException` (dropping raw third-party exception objects).
*   **Per-call `SessionContextCache` and immutable `ActiveContext` model ([`lib/src/context/`](../../packages/jsonld/lib/src/context/)):**
    *   `SessionContextCache` maps `(Iri resolvedUrl, String? profile)` to `(Object? immutableParsedDoc, Iri redirectedDocumentUrl)` across **both** string `@context` dereferences (Step 5.2) and `@import` dereferences (Step 5.6). `maxRemoteContextLoads` increments strictly on session-cache misses *before* invoking the loader.
    *   `ActiveContext` (`baseIri`, `originalBaseIri`, `vocabMapping`, `defaultLanguage`, `defaultBaseDirection`, `previousContext`, and unmodifiable `Map<String, TermDefinition> terms`) and `TermDefinition` (`iriMapping`, `prefixFlag`, `protectedFlag`, `reverseProperty`, `baseUrl`—set **only** when `hasLocalContext == true` and `null` otherwise per W3C §4.2 Step 21.4—`localContext`, `hasLocalContext`, `containerMapping`, `typeMapping`, `TriState<String> languageMapping`, `TriState<BaseDirection> directionMapping`, `nestValue`, `indexMapping`) are deeply immutable (`TriState<T>` distinguishes *unset / inherit active-context default*, *explicit `null` / clear default*, and *explicit value `T`*, while `hasLocalContext` distinguishes an unset scoped context from an explicit `localContext: null` reset). `ActiveContext` updates `terms` via `Map.of` shallow pointer copies (skipping `Map.of(activeContext.terms)` whenever a local context modifies zero term definitions) and debits `1 + ((clonedTermCount + definedTermCount) >> 6)` term-weighted credits against `quotas.maxContextEvaluations` per context evaluation (`clonedTermCount == 0` when `Map.of` is skipped).
*   **`ContextProcessingStepper` (`O(1)` native call stack) and yield/resume protocol:**
    *   **Yield/resume driver boundary:** On a `SessionContextCache` miss at Step 5.2 or Step 5.6, `step()` yields a context-load request `(resolvedIri, LoadDocumentOptions)`. The synchronous (`expand` / `toRdf`) or asynchronous (`expandAsync` / `toRdfAsync`) driver loop resolves and validates the `RemoteDocument` and resumes the stepper either via `resumeWithDocument(immutableParsedDoc, redirectedDocumentUrl)` or—on a `JsonLdProcessingException` load/parse failure—via `resumeWithError(JsonLdProcessingException)`.
    *   Executes W3C Context Processing (§4.1), Create Term Definition (§4.2), and context-time IRI Expansion (§5.2 with `localContext != null`) iteratively on a heap stack of context frames while tracking active frame keys/indices so cold-path errors reconstruct RFC 6901 `jsonPointer` strings with zero hot-path allocations:
        *   **Initialization & context array iteration (Steps 1–4, 5.1):** Initialize `var initialResult = activeContext` (assigning the immutable `ActiveContext` reference directly). Per W3C §4.1 Step 2, inspect `localContext['@propagate']` **only when `localContext is Map`** (reading `bool` values without throwing, deferring `invalidPropagateValue` to Step 5.11 after `@version` and `@import`) and set `initialResult = initialResult.withPreviousContextIfAbsent(activeContext)` when `!propagate && initialResult.previousContext == null` (Steps 2–3, `#tc026`–`#tc028`). Process normalized `localContext` array entries sequentially against `runningResult`: on `null` reset (Step 5.1), check `!overrideProtected && runningResult.hasProtectedTerms` against the running context (`JsonLdErrorCode.invalidContextNullification`), resetting `runningResult` to an empty `ActiveContext` that restores `activeContext.originalBaseIri` as `baseIri` and preserves `runningResult.previousContext ?? activeContext` when `!propagate`.
        *   **Remote string `@context` dereferencing (Step 5.2):** Per Step 5.2.1, if `baseUrl == null` and `Iri.tryParse(context) == null`, throw `JsonLdErrorCode.loadingDocumentFailed`; otherwise resolve `context` against `baseUrl` (failing with `loadingRemoteContextFailed` on invalid IRI syntax). Check **`!validateScopedContext && remoteContexts.contains(resolvedIri)` first** (Step 5.2.2 cycle short-circuit, required for `#t0126`/`#t0127`), **then** check `remoteContexts.length >= maxRemoteContexts` (`JsonLdErrorCode.contextOverflow`, Step 5.2.3). Branch a copied `remoteContexts = [...remoteContexts, resolvedIri]` list (`#t0128`), consult `SessionContextCache` (yielding a load request on miss), validate that the fetched document is a `Map` containing `'@context'` (`invalidRemoteContext`, `#ter05`), and evaluate that `'@context'` using `cached.redirectedDocumentUrl` as `baseUrl` (`remoteContext: true`, ignoring `@base` inside remote contexts).
        *   **Context dictionary processing & `@import` (Steps 5.4–5.13):** Snapshot `resultBeforeMap = result` before evaluating each context dictionary, and validate `@version` first (accepting strictly numeric `1.1`, rejecting `1.0`, `"1.1"`, or `1.2` with `invalidVersionValue`, `#tep03`). If `@import` is present (and rejected with `invalidContextEntry` when already inside an `@import` target `#tso03`/`#tso12`), validate `@import is String` (`invalidImportValue`, `#tso02`) and resolve `importIri` against `baseUrl` (Step 5.2.1/5.6.2). When `!validateScopedContext` and `scopedImportChain.contains(importIri)`, `continue` past the **entire importing context dictionary** (matching Step 5.2.2, because `currentMapWithoutImport` was already validated on the first occurrence in `scopedImportChain` with `@vocab` present). Otherwise follow W3C §4.1 Step 5.6 even when `importIri` is already in Step 5.2's `remoteContexts` (preserving valid `[null, {"@import": "C.jsonld", ...}]` scoped resets inside `C.jsonld`): check `remoteContexts.length >= maxRemoteContexts` (`contextOverflow`), branch `remoteContexts = [...remoteContexts, importIri]` (and record `importIri` in `scopedImportChain` when `!validateScopedContext`) while keeping `remoteContext` unchanged, consult/yield via `SessionContextCache`, verify the imported document's `'@context'` is a single `Map` without `@import` (`invalidRemoteContext` `#tso13` / `invalidContextEntry` `#tso12`), and replace the current dictionary with `{...importedMap, ...currentMapWithoutImport}` (`#tso05`–`#tso11`). Then process `@base` (Step 5.7, when `!remoteContext`), `@vocab` (Step 5.8, expanded via `IRI Expansion(value, documentRelative: true, vocab: true)` `#t0111`, `#t0112`, `#t0124`, `#t0125`, `#t0092`), `@language` (Step 5.9), `@direction` (Step 5.10, `'ltr'` | `'rtl'` | `null` via `BaseDirection`, else `invalidBaseDirection`), `@propagate` (Step 5.11, `bool` else `invalidPropagateValue`, setting `result.previousContext ??= resultBeforeMap` when `@propagate == false` `#tso05`–`#tso06`), and remaining term keys.
        *   **Create Term Definition (§4.2, Steps 1–28) & Step 21.3 error-barrier heap frame:** Track term recursion via `Map<String, bool> defined` (`false` = in progress -> `cyclicIriMapping` `#ter10`, `true` = completed), setting `defined[term] = true` before early returns on ignored non-keyword `"@"1*ALPHA` forms (Steps 5, 13.3, 14.2.2 + `onWarning`, tested against the closed 33-keyword `isJsonLdKeyword` set) and propagating `(baseUrl, protected: contextProtected, overrideProtected: overrideProtected, remoteContexts: remoteContexts)` whenever `IRI Expansion` pushes a dependency `Create Term Definition` frame (at Steps 14.2.4 and 18.2; note that W3C §4.2 Step 16 `term.contains('/')` expands `term` with `localContext: null, defined: null` while `defined[term]` is still `false` so relative slash-bearing terms reach Step 25 `@prefix` validation and raise `invalidTermDefinition` rather than self-recursing into `cyclicIriMapping`, `#ter49`). Permit `_:...` blank-node identifiers on `@reverse` (Step 13.4) and `@id` (Step 14.2.3), and per the W3C Step 13.7 erratum (`expand#t0131` / `toRdf#t0133`), continue `@reverse` definitions through Steps 20–28 while skipping Step 19. In **Step 21.3**, whenever a term defines a local `@context`, push a **Step 21.3 error-barrier heap frame** beneath an unconditional speculative context-validation frame (`overrideProtected: true`, `validateScopedContext: false`, passing an empty `scopedImportChain` when entering from `validateScopedContext == true` and inheriting a branched copy when already inside `!validateScopedContext`). The heap barrier intercepts `JsonLdProcessingException`s raised by child context frames or delivered via `resumeWithError` across async suspensions (`#tc032`–`#tc034`), rethrowing `contextOverflow` untouched and wrapping any other `JsonLdProcessingException` as `JsonLdProcessingException(code: JsonLdErrorCode.invalidScopedContext, cause: inner, offendingTerm: term)`—while `JsonLdQuotaException` and synchronous exceptions thrown by `onWarning` unwind the native Dart stack directly. Enforce Step 26 `@protected` redefinition checks via Tier 0's `jsonStructuralEquals` on `localContext` + `baseUrl` (`null` when `!hasLocalContext`) and set equality on `containerMapping` (`#tpr25`, `#tpr26`), and enforce `quotas.maxExpandedIriLength` on every resolved `@base`, `@vocab`, and term IRI mapping.
*   **`ExpansionStepper` (`O(1)` native call stack) and W3C HTML spec errata fixes:**
    *   Drives W3C Expansion (§5.1) iteratively on a heap stack:
        1. **Startup initialization (W3C `expand()` §9.1 Steps 2–8, `#t0060`, `#t0076`, `#t0077`, `#t0089`–`#t0091`, `#tli14`):** Dereference `JsonLdInput.iri` (or validate `JsonLdInput.remote`) to obtain optional `remoteDoc`. Initialize the root `ActiveContext` with `originalBaseIri = remoteDoc?.documentUrl ?? options.baseIri` and `baseIri = options.baseIri ?? remoteDoc?.documentUrl`. If `options.expandContext != null`, evaluate it via `ContextProcessingStepper` using `originalBaseIri` as `baseUrl`—passing `url.toString()` as `localContext` on `JsonLdContextInput.iri(url)` (so Step 5.2 dereferences it as a remote context) and unwrapping `map['@context']` first whenever `JsonLdContextInput.json` / `.utf8` / `.parsed` evaluates to a `Map` containing `'@context'` (`#t0077`, `#te077`). Next, if `remoteDoc?.contextUrl != null` on a non-`application/ld+json` JSON response, evaluate `remoteDoc!.contextUrl` via `ContextProcessingStepper`.
        2. **Six context delegation gates, closed 33-keyword Step 13.4 drop, & synchronous expansion-time IRI lookup:** Delegate startup contexts, **scalar property-scoped contexts (Step 4.2)**, map property-scoped contexts (Step 8), inline node `@context` (Step 9, passing `activeContext.originalBaseIri` as `baseUrl`), type-scoped contexts (Step 11.2), and `@container: @type` index-scoped / `@nest` property-scoped contexts (Steps 13.8.3.2 and 14.2.2) to `ContextProcessingStepper`, while running all expansion-time `IRI Expansion` calls (`localContext: null, defined: null`) synchronously and checking `quotas.maxExpandedIriLength` on every expanded IRI result. Recognize all `33` W3C JSON-LD 1.1 + API + Framing keywords (`23` syntax keywords + `@preserve` + `9` Framing keywords `@always`, `@default`, `@embed`, `@explicit`, `@never`, `@null`, `@omitDefault`, `@once`, `@requireAll`) in `isJsonLdKeyword`, and in Expansion Step 13.4 (`frameExpansion == false`) drop via `continue` any `expandedProperty` matching `isJsonLdKeyword` outside the `12` node/value expansion keywords (`@id`, `@type`, `@graph`, `@included`, `@value`, `@language`, `@direction`, `@index`, `@list`, `@set`, `@reverse`, `@nest`) without falling through to Step 13.4.15.
        3. **Erratum Fix A (Step 3 vs. Step 4.2 & Step 7/8, `#tc023`, `#tc024`, `#tc034`):** Capture **both** `propertyScopedContext` *and* `propertyScopedBaseUrl` from `activeProperty`'s `TermDefinition` in `activeContext` at **Step 3** (before Step 7 reverts non-propagated `activeContext` to `previousContext`), and pass `propertyScopedBaseUrl` with `overrideProtected: true` to `ContextProcessingStepper` at **both** Step 4.2 (scalars) and Step 8 (maps).
        4. **Erratum Fix B (Step 11.2, type-scoped contexts):** Snapshot `typeScopedContext = activeContext` before iterating `@type` terms sorted in Unicode scalar code-point order (`compareCodePoints`, `#tc011`), and read each term's `localContext` and `baseUrl` from `typeScopedContext` (`propagate: false`).
        5. **Erratum Fix C (Step 13.8.3.1–3, `@container: @id` and `@container: @type`, `#tc013`, `#tm008`):** Set `mapContext = activeContext.previousContext ?? activeContext` whenever `containerMapping` includes `@id` or `@type`, and then *if* `containerMapping` includes `@type` and `index`'s term definition in `mapContext` has a `localContext`, update `mapContext` via `ContextProcessingStepper` with **`propagate: false`** (never resetting `mapContext` back to `activeContext` when `index` has no scoped context).
        6. **`@nest` property-scoped isolation (`#tc037`):** Flatten `@nest` (and `@nest`-aliased properties) into the enclosing `result` map on the heap stack while confining any property-scoped context defined on the `@nest` term strictly to that `@nest` sub-frame.
        7. **`maxExpandedNodes` & uniform `@type: @json` noncharacter gate:** Increment `maxExpandedNodes` on every expanded `Map` allocated (node, value, list, and graph objects). Whenever an expanded value object resolves to `'@type': '@json'`, if `!options.allowJsonNoncharacters && containsUnicodeNoncharacter(valueObject['@value'])`, throw `JsonLdProcessingException(code: JsonLdErrorCode.invalidJsonLiteral, ...)` naming `allowJsonNoncharacters: true`.

#### Two-Regime IRI Validation Summary ([lax_iri_resolver.dart](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart))

| Processing Site | Validation Rule | Behavior on Non-RFC-3987 Characters (e.g., spaces, `<>`) or Relative Result |
| :--- | :--- | :--- |
| Public `Iri` parameters (`baseIri`, `JsonLdInput.iri`, `RemoteDocument.*Url`) & `DocumentLoader` target URL | Strict `package:iri` `Iri` (`Iri.tryParse`) | Rejected at construction or raises `loadingDocumentFailed` / `loadingRemoteContextFailed` |
| `@base` (Context Processing Step 5.7) | `null`, scheme-bearing lax IRI string (`^[A-Za-z][A-Za-z0-9+.-]*:`), or relative string resolved against non-null `activeContext.baseIri` | Accepted as `String` (`#tli12` `"http://invalid/<>/"`); throws `invalidBaseIri` if non-string (`#ter07`) or relative when `activeContext.baseIri == null` |
| `@vocab` (Context Processing Step 5.8) | `null`, or `String` (not matching non-keyword `"@"1*ALPHA`) whose `IRI Expansion(value, documentRelative: true, vocab: true)` result has an IRI scheme or starts with `'_:'` | Accepted as `String` (`#t0111`, `#t0112`, `#t0124`, `#t0125`, `#t0092`); throws `invalidVocabMapping` otherwise (`#ter08`) |
| General `IRI Expansion` (`@id`, properties, node `@type`) | Fast-path `Iri.resolveString`; fallback RFC 3986 §5.2 component splitter + `removeDotSegments` (`@vocab: ""` concatenates verbatim `#t0092`); `"@"1*ALPHA` non-keywords return `null` (`#t0122` + `onWarning`) | Preserved as `String` through `expand` (`#twf01`–`#twf04`, `#twf07`, `#tli12`), bounded by `maxExpandedIriLength` |
| Non-keyword term-definition `@type` (`#ter13`, `#ter23`, `#t0013`) & value-object `@type` in Expansion Step 15.5 (`#t0123`) | Strict `Iri.tryParse(expandedType) != null` (no blank nodes, no spaces/`<>`, preserving `expand(expand(x))` idempotency `#t0013`) | Throws `JsonLdErrorCode.invalidTypeMapping` (term definition) or `JsonLdErrorCode.invalidTypedValue` (Expansion Step 15.5) |
| Term definition `@reverse` (`#ter50`) & `@index` property (`#tpi03`) | Must expand to a scheme-bearing IRI without whitespace (`_:...` allowed on `@reverse` Step 13.4, disallowed on `@index`) | Throws `JsonLdErrorCode.invalidIriMapping` (`@reverse`) or `JsonLdErrorCode.invalidTermDefinition` (`@index`) |
| `toRdf` subject, predicate, graph name, node object, datatype IRI | Strict `IriTerm.tryParse` (blank-node predicates rejected under `produceGeneralizedRdf: false`; explicit `@type` equal to `Rdf.langString` or `Rdf.dirLangString` rejected) | Statement/graph omitted (`Object to RDF` returns `null`, preserving list nodes `#tli12`) and notifies `onWarning` |

### 4. Node Map Generation and JSON-LD to RDF 1.1 Deserialization (`toRdf` & `JsonLdDecoder`)

*   **Standalone `Node Map Generation` ([node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart)):**
    *   Implements W3C Node Map Generation (§7.2) and Generate Blank Node Identifier (§7.4) iteratively on a heap stack over expanded JSON-LD inputs, sharing a single `BlankNodeIdIssuer` (`_:b0`, `_:b1`, ...) across Node Map Generation, `List to RDF Conversion`, and `compound-literal` blank nodes (`#t0036`) and reusing Tier 0's `jsonStructuralHash` / `jsonStructuralEquals` ([value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart)) for `O(M)` linear-time `@type` and property-value deduplication.
    *   Checks `element.containsKey('@id')` before removing `'@id'`: when `'@id'` is explicitly present with value `null` (produced by unknown `"@"1*ALPHA` `@id` values in `expand#t0122` / `toRdf#te122`), executes Step 3 (`@type` blank-node relabeling), suppresses blank-node allocation, omits creating `graph[id]`, skips Step 6.10 (`@graph`), appends `{'@id': null}` to any enclosing `list['@list']` (W3C §7.2 **Step 6.6.3**, preserving list arity until `List to RDF Conversion` drops the non-well-formed item), and recurses into Step 6.9 (`@reverse` values), Step 6.11 (`@included`), and Step 6.12 (regular property values) passing `activeSubject: null, activeProperty: null, list: null` so valid nested node objects are registered in `graph` without attaching `null`-endpoint edges; issues a blank node strictly when `'@id'` is absent. Raises `JsonLdErrorCode.conflictingIndexes` when merging conflicting `@index` annotations (reusable by `0.2.0` `flatten` and `0.3.0` `framing.dart`).
*   **`toRdf` and `JsonLdDecoder` ([to_rdf_processor.dart](../../packages/jsonld/lib/src/to_rdf/to_rdf_processor.dart), [jsonld_decoder.dart](../../packages/jsonld/lib/src/codec/jsonld_decoder.dart)):**
    *   Exposes package-internal `deserializeJsonLdToRdfSync(..., {int initialDebitedBytes = 0, bool preDebitedRootJson = false})`: emits quads directly into `target ?? InMemoryDataset()` (matching `TrigDecoder.decodeInto` and `NQuadsDecoder.decodeInto` in `package:rdf_dart`, retaining quads already added if a late quota breach or `onWarning` throw aborts mid-emission). `JsonLdDecoder.decodeInto` resolves `effectiveBaseIri = baseIri ?? this.baseIri`, and `JsonLdDecoder.startChunkedConversion` runs `validateQuotas()` at entry, tracks a trailing high-surrogate flag across `addSlice` chunk boundaries for exact 4-byte surrogate-pair UTF-8 byte accounting, aborts immediately on the chunk exceeding `quotas.maxInputBytes` before `StringBuffer` growth, and invokes `deserializeJsonLdToRdfSync(..., initialDebitedBytes: streamedUtf8Bytes, preDebitedRootJson: true)` on `close()`.
    *   Allocates a per-call `Map<String, BlankNode>` mapping each `'_:'` suffix `label` to `BlankNode(label.isEmpty ? null : label)` (stripping the leading `'_:'` so `BlankNode.debugLabel` round-trips through `nquads`, `trig`, and `fromRdf` while keeping `BlankNode` identities distinct across separate `toRdf` invocations).
    *   Iterates `@default` and named graphs in `nodeMap` (omitting non-well-formed graph names via `IriTerm.tryParse` / blank-node check + `onWarning`), converting subjects, properties (`@type` -> `Rdf.type`), values, and `@list` chains (`List to RDF Conversion` §8.3):
        1. **Pre-drop `maxQuads` & explicit `@type` guard (Step 6):** Increment `attemptedQuads` against `quotas.maxQuads` on every `@list` link (`Rdf.first`/`Rdf.rest`) and attempted quad emission **before** well-formedness filtering or `Dataset.addQuad` set deduplication, throwing `JsonLdQuotaException(quota: JsonLdQuotaKind.maxQuads, ...)` on breach. When a value object specifies `@type` (other than `@json`), validate `IriTerm.tryParse(typeStr)` (if `null`, return `null` and emit `JsonLdWarningKind.malformedIriDropped`) **and** reject `explicitDatatypeTerm == Rdf.langString || explicitDatatypeTerm == Rdf.dirLangString` (returning `null` and emitting `JsonLdWarningKind.malformedDatatypeDropped` before calling `Literal.typed`).
        2. **Exact cross-runtime numeric conversion (`Object to RDF Conversion` §8.2.2 Steps 9–11 & Data Round Tripping §8.6):**
           *   `bool` -> `Literal.typed(v ? 'true' : 'false', explicitDatatypeTerm ?? Xsd.boolean)`.
           *   `num` (`int` or `double`): let `d = v.toDouble()`. If `(d % 1.0 != 0.0) || d.abs() >= 1e21 || explicitDatatypeTerm == Xsd.double`: format `lex = formatJsonLdDouble15(d)` (`d == 0.0 ? '0.0E0'` else `d.toStringAsExponential(15)` with ASCII stripping of trailing fractional zeros down to at least one fractional digit and `e+`/`e` -> `E`, e.g., `1e21 -> '1.0E21'`, `5.3 -> '5.3E0'`, `9.9` coerced to `xsd:integer` -> `'9.9E0'^^xsd:integer` and `1` coerced to `xsd:double` -> `'1.0E0'^^xsd:double` `#t0035`) and construct `Literal.typed(lex, explicitDatatypeTerm ?? Xsd.double)`.
           *   Otherwise (`d % 1.0 == 0.0 && d.abs() < 1e21`): format `lex` as `d == 0.0 ? '0' : (d.abs() <= 9007199254740991.0 ? d.toInt().toString() : BigInt.from(d).toString())`—matching W3C JSON-LD 1.1 API §8.6 JavaScript `(value).toFixed(0)` exact IEEE-754 binary64 integer digits across `vm`, `dart2js`, and `dart2wasm` without `.toInt()` `2^63 - 1` clamping or `Literal.integer` `RangeError`—and construct `Literal.typed(lex, explicitDatatypeTerm ?? Xsd.integer)`.
        3. **`@type: @json` conversion (Step 8):** Invoke `JcsCanonicalizer(allowNoncharacters: options.allowJsonNoncharacters, maxDepth: null, maxOutputBytes: null).encode(rawValue)` (`package:rfc8785`, passing `maxDepth: null` and `maxOutputBytes: null` because Tier 0 and Expansion already enforced `quotas.maxNestingDepth`, `quotas.maxInputBytes`, and `quotas.maxExpandedNodes`, avoiding false failures when `\u00xx` control escapes expand JCS output), constructing `Literal.typed(canonicalJson, Rdf.json)` and translating any `JcsException` to `JsonLdProcessingException(code: JsonLdErrorCode.invalidJsonLiteral, ...)`.
        4. **Language and `@direction` conversion (Steps 7, 12–14):** Validate `@language` via `LanguageTag.tryParse` (if invalid, fire `onWarning` and return `null` *before* Step 13 `#twf05`). When `@direction != null`:
           *   `options.rdfDirection == null`: ignore `@direction`, emitting `Literal.lang(str, langTag)` or `Literal.string(str)`.
           *   `RdfDirectionMode.i18nDatatype`: lowercase language (`lang?.toLowerCase() ?? ''`, `#tdi10`), enforce `quotas.maxExpandedIriLength` on `'https://www.w3.org/ns/i18n#${lcLang}_$dir'`, validate via `IriTerm.tryParse`, and emit `Literal.typed(str, i18nDatatypeTerm)`.
           *   `RdfDirectionMode.compoundLiteral`: allocate blank node `cl` from the shared session issuer, emit `cl Rdf.value Literal.string(str)`, `cl Rdf.direction Literal.string(dir)`, and (if `@language != null`) `cl Rdf.language Literal.string(lang.toLowerCase())` (`#tdi12`), returning `cl` as the triple's object.

### 5. RDF 1.1 Dataset to Expanded JSON-LD Serialization (`fromRdf` & `JsonLdEncoder`)

*   **Upfront RDF 1.1 profile check, `maxQuads` enforcement, and single-pass `BlankNode` labeling ([from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart)):**
    1. **Fast-path profile validation & redacted quad excerpt:** Check `dataset.minimumProfile` (`O(1)` on `InMemoryDataset`). If `dataset.minimumProfile != RdfVersionProfile.rdf11`, scan `dataset.defaultGraph.triples` then `dataset.namedGraph(name).triples` to locate the first offending quad (`TripleTerm` -> `RdfVersionProfile.rdf12`; `Literal.baseDirection != null` -> `RdfVersionProfile.rdf12Basic`) and throw `JsonLdProfileException` **before** writing any bytes to `StringSink`. Format `offendingQuadExcerpt` structurally with every `Literal` lexical value replaced by `<redacted-literal>` and every `IriTerm` stripped of `?query` and `#fragment` prior to calling `formatDiagnosticExcerpt`, explaining `RdfDirectionMode.i18nDatatype` / `compoundLiteral` when `rdf:dirLangString` is detected.
    2. **Index-friendly traversal, `maxQuads`, & deduplication:** On `InMemoryDataset`, enforce `if (quotas.maxQuads != null && dataset.length > quotas.maxQuads!) throw JsonLdQuotaException(...)` upfront in `O(1)`. Iterate `dataset.defaultGraph.triples` and `dataset.namedGraph(name).triples` directly (never calling `dataset.matchQuads(...)`, which would materialize lazy secondary `POS`/`OSP` indexes on `InMemoryGraph`). When `dataset is! InMemoryDataset`, deduplicate triples per graph through a `Set<Triple>` while charging `quotas.maxQuads` per unique statement so custom `Dataset` implementations with duplicate quads satisfy `#t0017` and `@list` single-`rdf:first` invariants (`#t0022`).
    3. **Single-pass encounter-order `BlankNode` labeler:** Maintain `Map<BlankNode, String> assigned` and `Set<String> used` in encounter order (matching `BlankNodeLabeler` in `package:rdf_dart`'s `NQuadsEncoder` / `TrigEncoder`, with zero extra `O(|Dataset|)` pre-scan pass). When `preserveBlankNodeLabels == true` (default), `node.debugLabel != null`, `isValidBlankNodeLabel(node.debugLabel!)` holds (validating the **unprefixed** suffix `(PN_CHARS_U | [0-9]) ((PN_CHARS | '.')* PN_CHARS)?` without leading `'_:'`), and the suffix is not yet in `used`, claim `used.add(label)` and assign `'_:$label'`; otherwise advance `counter` past any `'b$counter'` already in `used`, claim `'b$counter'`, and assign `'_:b$counter'`. When `preserveBlankNodeLabels == false`, assign `'_:b0'`, `'_:b1'`, ... sequentially in encounter order.
*   **W3C `Serialize RDF as JSON-LD` (§8.4) & `RDF to Object Conversion` (§8.5 / §8.5.2):**
    *   **Shared mutable node references for nested `@list` chains (`#tli03`, `#t0020`, `#t0021`):** Maintain `graphMap` (`@default` and named graphs), per-graph `compoundLiteralSubjects`, per-graph `Rdf.nil` `usages`, and **dataset-global** `referencedOnce` (recording strictly `BlankNode` object references, marking any `BlankNode` referenced two or more times across the dataset as multi-referenced). When `predicate == Rdf.type && !options.useRdfType`, append the object IRI/blank-node ID string to `node['@type']` (deduplicated) and **`continue` immediately** before updating `referencedOnce` (Step 5.7.5). For all other `IriTerm`/`BlankNode` objects, construct **one** mutable `{'@id': objectId}` map, store that exact map reference in `node[predicate]` and `usages` (and in `referencedOnce[objectId]` when `object is BlankNode`), so Step 6.4's in-place `@list` replacement updates outer lists when an inner list's `Rdf.nil` is processed later (`#tli03`).
    *   **`O(1)` amortized value deduplication (Step 5.7.8):** Maintain a per-`(node, predicate)` hash set backed by Tier 0's `O(1)`-stack `jsonStructuralHash` and `jsonStructuralEquals` ([value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart)) so high-fanout predicates deduplicate in `O(M)` time rather than `O(M^2)`.
    *   **Literal conversion (W3C §8.5.2):**
        1. If `options.rdfDirection == RdfDirectionMode.i18nDatatype` and `datatype` starts with `'https://www.w3.org/ns/i18n#'`: require the fragment after `'#'` to contain `'_'` (if `'_'` is absent, preserve as a regular typed literal with `datatype`), split on the first `'_'` into `lang` (before `'_'`, possibly empty `#tdi05`) and `dir` (after `'_'`), validate non-empty `lang` with `LanguageTag.tryParse` and `dir` with `BaseDirection.tryParse` (`'ltr'`|`'rtl'`), and if valid emit `{'@value': lex, if (lang.isNotEmpty) '@language': lang, '@direction': dir}` (otherwise preserve as a regular typed literal with `datatype`).
        2. Else if `options.useNativeTypes`:
           *   `datatype == XsdIris.boolean`: match **exact** `'true' | '1'` -> `true` and `'false' | '0'` -> `false` (`#t0027`, no whitespace trimming); otherwise keep typed string literal.
           *   `datatype == XsdIris.integer` (matching `^[+-]?[0-9]+$`) or `datatype == XsdIris.double`: decode via `final d = XsdDatatypes.double.tryDecode(lex)` (`package:xsd`); if `d != null && d.isFinite`, set `convertedValue = normalizeJsonNumber(d)` (`int` within `±(2^53 - 1)`, else `double`) and omit `@type`; if `d == null || !d.isFinite` (`±INF`, `NaN`, or overflow like `"0.1e999999999999999"`), keep typed string literal (`#t0027`).
        3. If not natively converted and `datatype == RdfIris.json` (`#t0028`, `#tjs01`–`#tjs11`): parse `lex` with Tier 0's `O(1)`-stack RFC 8259 parser (`allowNoncharacters: options.allowJsonNoncharacters`, bounded by `quotas.maxNestingDepth`, `quotas.maxExpandedNodes`, and cumulative `quotas.maxInputBytes`), mapping any `JsonLdSyntaxException` to `JsonLdProcessingException(code: JsonLdErrorCode.invalidJsonLiteral, ...)` and emitting `{'@value': parsedJson, '@type': '@json'}`.
        4. Else if `literal.language != null`: emit `{'@value': lex, '@language': literal.language!.value}`.
        5. Else if `datatype == XsdIris.string`: emit `{'@value': lex}`; otherwise emit `{'@value': lex, '@type': datatype}`.
    *   **`compound-literal` folding (Step 6.1, `#tdi11`, `#tdi12`):** When `options.rdfDirection == RdfDirectionMode.compoundLiteral`, fold each `cl` blank node in `compoundLiteralSubjects` **only** when `cl` has a single dataset-wide reference in `referencedOnce` and `clNode`'s keys consist solely of `'@id'`, a single plain `xsd:string` value in `clNode[RdfIris.value]`, a single plain `xsd:string` value in `clNode[RdfIris.direction]` (validated via `BaseDirection.tryParse`, throwing `JsonLdErrorCode.invalidBaseDirection` if invalid), an optional single plain `xsd:string` value in `clNode[RdfIris.language]` (validated via `LanguageTag.tryParse`, throwing `JsonLdErrorCode.invalidLanguageTaggedString` if invalid), and an optional `@type` containing only `RdfIris.compoundLiteral`—replacing the referencing `{'@id': cl}` map in place with the directional value object and calling `graphObject.remove(cl)` (retaining `cl` in `graphObject` if `clNode` carries extra predicates).
    *   **`rdf:List` `@list` folding (Steps 6.2–6.4, `#tli01`–`#tli03`, `#t0020`–`#t0022`):** For each `Rdf.nil` usage in a graph, walk backward while the current node has a blank-node `'@id'` referenced once in `referencedOnce` and its keys consist solely of `'@id'`, a single `RdfIris.first`, a single `RdfIris.rest`, and an optional `@type` containing only `RdfIris.list` (when `!options.useRdfType`), halting at an IRI subject or non-conforming node, replacing `head` in place with `{'@list': listElements}`, and calling `graphObject.remove(nodeId)` for every folded list node.
    *   **Output ordering & `JsonLdEncoder`:** Multi-key value objects construct their keys directly in Unicode scalar code-point order (`@direction`, `@language`, `@type`, `@value`, while `@type: @json` `'@value'` payloads preserve parsed JSON key encounter order), and when `options.ordered == true`, `fromRdf` sorts `@default` subjects, named-graph `@id`s, per-graph subjects, and per-node property keys using `List.sort(compareCodePoints)`. `JsonLdEncoder.encodeTo(dataset, out)` invokes `fromRdf(dataset, options: ...)` and serializes the resulting expanded array through Tier 0's `writeJsonValue` ([json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart), guaranteeing atomic validation before writing to `out`), while `JsonLdEncoder.startChunkedConversion` enforces a single-dataset sink contract (throwing `StateError` if `add` is called more than once or after `close()`, and closing as a no-op if `0` datasets were added).

### 6. Resource Quotas, Frozen `JsonLdException` Taxonomy, and Diagnostic Redaction

*   **Runtime quota validation:** Because `JsonLdQuotas`, option classes, and codecs have `const` constructors, validate all non-null quota fields on operation entry (`maxNestingDepth < 0` or any other non-null quota `<= 0` throws `RangeError.value` identically in debug and release builds, matching `SparqlJsonResultsCodec`).
*   **Frozen 49-code `enum JsonLdErrorCode` ([exception.dart](../../packages/jsonld/lib/src/exception.dart)):** Ship all `47` reachable normative W3C JSON-LD 1.1 API WebIDL error codes (`collidingKeywords`, `conflictingIndexes`, `contextOverflow`, `cyclicIriMapping`, `invalidIdValue`, `invalidImportValue`, `invalidIncludedValue`, `invalidIndexValue`, `invalidNestValue`, `invalidPrefixValue`, `invalidPropagateValue`, `invalidProtectedValue`, `invalidReverseValue`, `invalidVersionValue`, `invalidBaseDirection`, `invalidBaseIri`, `invalidContainerMapping`, `invalidContextEntry`, `invalidContextNullification`, `invalidDefaultLanguage`, `invalidIriMapping`, `invalidJsonLiteral`, `invalidKeywordAlias`, `invalidLanguageMapValue`, `invalidLanguageMapping`, `invalidLanguageTaggedString`, `invalidLanguageTaggedValue`, `invalidLocalContext`, `invalidRemoteContext`, `invalidReversePropertyMap`, `invalidReversePropertyValue`, `invalidReverseProperty`, `invalidScopedContext`, `invalidSetOrListObject`, `invalidTermDefinition`, `invalidTypeMapping`, `invalidTypeValue`, `invalidTypedValue`, `invalidValueObjectValue`, `invalidValueObject`, `invalidVocabMapping`, `iriConfusedWithPrefix`, `keywordRedefinition`, `loadingDocumentFailed`, `loadingRemoteContextFailed`, `multipleContextLinkHeaders`, `protectedTermRedefinition`—omitting `invalidScriptElement` and `processingModeConflict` for permanently excluded `Non-Goals`) plus both W3C JSON-LD 1.1 Framing codes (`invalidFrame`, `invalidEmbedValue`), each carrying its exact normative W3C `final String code` string so `0.2.0` and `0.3.0` add zero enum variants.

#### Frozen 4-Branch Exception Hierarchy ([exception.dart](../../packages/jsonld/lib/src/exception.dart))

```dart
enum JsonLdQuotaKind {
  maxRemoteContextLoads,
  maxContextEvaluations,
  maxNestingDepth,
  maxExpandedNodes,
  maxExpandedIriLength,
  maxQuads,
  maxInputBytes,
}

sealed class JsonLdException implements Exception {
  const JsonLdException();

  String get message;
  String? get redactedDocumentUrl;

  /// `true` for [JsonLdQuotaException] and for [JsonLdProcessingException]
  /// when `code == JsonLdErrorCode.contextOverflow`.
  bool get isQuotaExceeded;
}

/// Raw JSON / UTF-8 / `.parsed` value-domain failure; implements
/// [FormatException] (`source => null`) with zero raw value excerpts.
final class JsonLdSyntaxException extends JsonLdException
    implements FormatException {
  @override
  final String message;
  @override
  final int? offset;
  final int? line;
  final int? column;
  @override
  final String? redactedDocumentUrl;

  JsonLdSyntaxException(
    String message, {
    this.offset,
    this.line,
    this.column,
    String? documentUrl,
  });

  @override
  Object? get source => null;
  @override
  bool get isQuotaExceeded => false;
}

/// Normative W3C JSON-LD 1.1 processing failure; implements [FormatException]
/// (`source => null`) so generic `Codec.decode` callers catching
/// `on FormatException` handle invalid JSON-LD documents uniformly.
final class JsonLdProcessingException extends JsonLdException
    implements FormatException {
  final JsonLdErrorCode code;
  @override
  final String message;
  final String? jsonPointer;
  final String? offendingTerm;
  @override
  final String? redactedDocumentUrl;
  final List<String> redactedContextChain;

  /// Optional HTTP status code populated by custom HTTP `AsyncDocumentLoader`
  /// implementations in `0.1.0` (and `HttpDocumentLoader` in `0.2.0`), and
  /// preserved when processor load sites rethrow or wrap loader failures.
  final int? httpStatusCode;

  /// Optional underlying scrubbed [JsonLdException] cause (raw third-party
  /// exception objects are never retained here).
  final JsonLdException? cause;

  JsonLdProcessingException({
    required this.code,
    String? message,
    String? jsonPointer,
    String? offendingTerm,
    String? documentUrl,
    Iterable<String> contextChain = const <String>[],
    this.httpStatusCode,
    this.cause,
  });

  @override
  int? get offset => null;
  @override
  Object? get source => null;
  @override
  bool get isQuotaExceeded => code == JsonLdErrorCode.contextOverflow;
}

/// Local resource-quota abort protecting against DoS amplification.
final class JsonLdQuotaException extends JsonLdException {
  final JsonLdQuotaKind quota;
  final int maxAllowed;
  final int observed;
  @override
  final String message;
  @override
  final String? redactedDocumentUrl;

  JsonLdQuotaException({
    required this.quota,
    required this.maxAllowed,
    required this.observed,
    String? message,
    String? documentUrl,
  });

  @override
  bool get isQuotaExceeded => true;
}

/// Thrown by `fromRdf` and `JsonLdEncoder` when a [Dataset] requires an RDF
/// profile above RDF 1.1 (`TripleTerm` or `@lang--dir` `rdf:dirLangString`).
final class JsonLdProfileException extends JsonLdException {
  final RdfVersionProfile detectedProfile;
  final String offendingQuadExcerpt;
  @override
  final String message;

  JsonLdProfileException({
    required this.detectedProfile,
    required String offendingQuadExcerpt,
    String? message,
  });

  @override
  String? get redactedDocumentUrl => null;
  @override
  bool get isQuotaExceeded => false;
}
```

*   **Constructor auto-redaction, cold-path `jsonPointer` reconstruction, and deterministic `toString()` rules:**
    *   All four `JsonLdException` constructors and `JsonLdWarning` apply deterministic structural scrubbing on construction (and `cause` is typed as `JsonLdException?` so raw third-party `ClientException` or `dart:core` `FormatException` objects holding unredacted URIs or `.source` buffers are never retained):
        1. **Structured URL, reference, quad, and term parameters:** `documentUrl`, every `contextChain` entry (stored as `List<String>.unmodifiable` and capped at `64` entries with middle `'...'` elision), `offendingTerm`, and every dropped IRI/reference argument passed into internal `JsonLdWarning` builders strip unconditionally from the first `?` or `#` (covering scheme-less relative references such as `"v1.jsonld?api_key=SECRET"`) before passing through `formatDiagnosticExcerpt` (`package:rdf_dart/rdf_dart.dart`, masking `//userinfo@` -> `//***@` and `%2F%2Fuserinfo%40` -> `%2F%2F***%40`, escaping all 12 Unicode `Bidi_Control` code points, and bounding excerpt length). Unexported package-internal `String formatRedactedQuadExcerpt(Triple triple, [RdfGraphName? graphName])` in [exception.dart](../../packages/jsonld/lib/src/exception.dart) formats `fromRdf` offending quads with `<redacted-literal>` for every `Literal` and `?`/`#`-stripped `IriTerm`s, while `JsonLdProfileException`'s public constructor also replaces any quoted `"..."` literal spans with `<redacted-literal>` alongside `<...>`/`scheme:\S+`/`//\S+` scrubbing.
        2. **Single-pass internal and constructor-unescaped RFC 6901 `jsonPointer` scrubbing (`<= 64` segments):** Cold-path `jsonPointer` reconstruction walks the active `ExpansionStepper` / `ContextProcessingStepper` heap frames (`0` hot-path allocations), capping depth at `64` segments (with middle `'...'` elision), scrubbing each raw segment once (`?`/`#` stripping + `formatDiagnosticExcerpt`) **before** RFC 6901 escaping (`~` -> `~0`, `/` -> `~1`), and passing the pre-scrubbed pointer to an internal `JsonLdProcessingException` constructor so segments are never double-truncated. On the public `JsonLdProcessingException` constructor, any non-empty `jsonPointer` normalizes a missing leading `'/'`, splits on `/`, unescapes RFC 6901 segments (`~1` -> `/`, `~0` -> `~`), caps at `64` segments, scrubs each segment (`?`/`#` + `formatDiagnosticExcerpt` so `/https:~1~1user:pass@host~1prop` becomes `/https:~1~1***@host~1prop`), and re-escapes (`~` -> `~0`, `/` -> `~1`).
        3. **Free-form `message` span scrubbing and default synthesis:** Free-form `message` strings scrub `<...>`, `scheme:\S+`, and `//\S+` spans (`?`/`#` stripping + `formatDiagnosticExcerpt`) before passing the full string through `formatDiagnosticExcerpt`. When optional `String? message` is `null`, constructors synthesize deterministic scrubbed defaults (`code.code` on `JsonLdProcessingException`, `'${quota.name} quota exceeded ($observed > $maxAllowed)'` on `JsonLdQuotaException`, and `'Dataset requires RDF ${detectedProfile.label}; JSON-LD 1.1 fromRdf accepts only RDF 1.1'` on `JsonLdProfileException`).
    *   `toString()` formats deterministically using only scrubbed fields (`JsonLdSyntaxException(...)`, `JsonLdProcessingException(${code.code}: ...)`, `JsonLdQuotaException(${quota.name}: observed $observed > max $maxAllowed ...)`, `JsonLdProfileException(RDF ${detectedProfile.label}: ...)`), never embedding raw JSON scalar values or RDF literal lexical strings.

--------------------------------------------------------------------------------

## Alternatives Considered

### Alternative A: Delegating JSON Parsing or Writing to `dart:convert` (`jsonDecode` / `JsonEncoder`)

*   **Pros:** Reuses Dart SDK built-ins (`dart:convert`) without maintaining a dedicated Tier 0 RFC 8259 parser and JSON writer inside `package:jsonld`.
*   **Cons:** On `chrome:dart2js`, browser `JSON.parse` strips duplicate object keys before any Dart `reviver` runs, violating JSON-LD 1.1 unique-key rules; on `vm:kernel` and `chrome:dart2wasm`, `jsonDecode` parses integers up to signed 64-bit `int` (breaking `±(2^53 - 1)` cross-runtime parity) and parses `1e400` as `double.infinity`; `utf8.decode` silently strips leading `0xEF 0xBB 0xBF` BOMs; and `JsonEncoder` recurses on the native call stack (risking `StackOverflowError` on deep `@list` or `@type: @json` structures), accepts unpaired UTF-16 surrogates, and formats `1e20` as `"100000000000000000000.0"` on VM/Wasm versus `"100000000000000000000"` on JS.
*   **Reason for Rejection:** Owning a local `O(1)`-stack encounter-order Tier 0 RFC 8259 parser (backed by `XsdDatatypes.double.tryDecode`) and ECMA-262-number-consistent writer guarantees byte-identical parsing, duplicate-key rejection, BOM rejection, and binary64 serialization across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

### Alternative B: Modifying `package:rfc8785` `1.0.0` to Expose a Public Low-Level JSON Reader Barrel

*   **Pros:** Shares low-level RFC 8259 scanning, UTF-8 slice pre-validation, and ECMA-262 number helpers between `package:rfc8785` and `package:jsonld`.
*   **Cons:** Broadens `package:rfc8785`'s minimal five-symbol RFC 8785 JCS API surface with general-purpose non-sorting JSON parser contracts (excluded in [rfc8785.md](./rfc8785.md)), requires an encounter-order mode orthogonal to JCS's UTF-16 key-sorting pipeline, and forces Tier 1A (`fromRdf` and `JsonLdEncoder`) web bundles to retain a runtime dependency on `package:rfc8785`.
*   **Reason for Rejection:** Keeping `package:rfc8785` `1.0.0` untouched preserves its single-purpose JCS boundary and allows direct `fromRdf` / `JsonLdEncoder` web bundles to tree-shake `package:rfc8785`.

### Alternative C: Per-Domain Method-Name Overload Matrix (`*Json`, `*Utf8`, `*Object`, `*Iri`) Instead of `JsonLdInput` / `JsonLdContextInput` Descriptors

*   **Pros:** Mirrors the single-argument method-prefix style of `JcsCanonicalizer` (`encode*`, `canonicalize*`, `canonicalizeBytes*`) without wrapping input arguments in descriptor constructors.
*   **Cons:** Unlike `JcsCanonicalizer` (which always takes one input and never dereferences remote IRIs), JSON-LD operations span five input forms (`String` JSON, `List<int>` UTF-8, pre-parsed `Object?`, remote `Iri`, and `RemoteDocument`), two execution modes (sync and async), and two-input operations (`expandContext` in `0.1.0`, `compact` and `flatten` in `0.2.0`, and `frame` in `0.3.0`), multiplying the public API into 30+ method permutations. Passing raw JSON text `'{ "@id": ... }'` to an `Object?` overload also hits W3C Expansion's top-level scalar rule and returns `[]` or an empty `Dataset()`.
*   **Reason for Rejection:** `JsonLdInput` and `JsonLdContextInput` (`abstract final class` descriptors with disjoint library-private `const` wrappers behind `const factory` constructors) disambiguate input domains once across `0.1.0`–`0.3.0`, keeping each processor operation to a single sync/async pair while `const jsonld = JsonLdCodec()` serves direct `String <-> Dataset` callers.

### Alternative D: Exposing a Custom Public `JsonValue` AST Wrapper Class on `expand` and `fromRdf`

*   **Pros:** Preserves distinct wrapper types for JSON numbers, objects, and arrays at the Dart type-system level without relying on normalized `int` / `double` primitives.
*   **Cons:** Forces every caller of `expand` and `fromRdf` (as well as `0.2.0` `compact`/`flatten` and `0.3.0` `frame`) to allocate and unwrap non-standard AST nodes instead of working with standard Dart `List<Map<String, Object?>>` collections, even though W3C JSON-LD 1.1 defines numbers strictly by IEEE-754 mathematical value (`1` and `1.0` are indistinguishable).
*   **Reason for Rejection:** Normalizing finite binary64 numbers deterministically (`±0.0 -> 0`, integral within `±(2^53 - 1) -> int`, else `double`) inside standard `List<Map<String, Object?>>` trees preserves cross-runtime parity and feeds directly into `package:rfc8785`.

### Alternative E: Static URL Pre-Scanning, Recursive `FutureOr<T>`, a Single Monolithic Coroutine State Machine, or Cache-Miss Replay Re-Execution

*   **Pros:** Static URL pre-scanning or abort-and-replay keeps Context Processing written as a single synchronous pass; recursive `FutureOr<T>` follows the recursive prose of the W3C specification directly; and a single combined coroutine puts every algorithm step in one state enum.
*   **Cons:** Static pre-scanning fails on `"@context"` keys inside `@type: @json` literals (`#tjs21`), HTTP redirect `documentUrl` base shifts (`#tc031`), and imported keyword aliases (`{"ctx": "@context"}`). Recursive `FutureOr<T>` overflows the native call stack on deep documents and adds continuation branching to synchronous `JsonLdCodec` calls. Merging Context Processing and Expansion into one state enum couples `0.1.0` Expansion directly to context state transitions needed independently by `0.2.0` Compaction, whereas abort-and-replay re-executes `O(K * T)` inline term definitions and complicates `maxContextEvaluations` accounting when a context contains multiple remote scoped contexts (`#tc034`).
*   **Reason for Rejection:** Decomposing execution into two composable `O(1)`-stack heap steppers (`ContextProcessingStepper` suspending only at Context Processing Steps 5.2 and 5.6, invoked at `ExpansionStepper`'s context gates) avoids replay overhead, call-stack recursion, and cross-phase state coupling while making `ContextProcessingStepper` reusable by `0.2.0` `compact` and `0.3.0` `framing.dart`.

### Alternative F: Allowing Noncharacters in `expand` `@type: @json` While Rejecting Them in `toRdf`, or Defaulting `@type: @json` to `jcs` (`allowJsonNoncharacters: true`)

*   **Pros:** Skipping noncharacter checks in `expand` avoids scanning `@type: @json` values when `toRdf` is not called, while defaulting `allowJsonNoncharacters` to `true` (`jcs`) accepts all RFC 8259 Unicode scalar strings inside `rdf:JSON`.
*   **Cons:** Allowing noncharacters in `expand` while defaulting `toRdf` to `jcsIJson` (`allowJsonNoncharacters: false`) makes `toRdf` partial over valid `expand` outputs (`expand` succeeds with `{"@value": "\uFFFF", "@type": "@json"}` and `toRdf` fails at `Object to RDF Conversion` Step 8). Conversely, defaulting `allowJsonNoncharacters` to `true` allows `toRdf` to emit `Dataset` instances containing `Literal(..., Rdf.json)` values with Unicode noncharacters that `package:rdf_dart`'s `RdfReasoner.rdfsFull()` ([rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)) rejects as ill-typed under W3C RDF 1.2 / RFC 7493 I-JSON.
*   **Reason for Rejection:** Defaulting `allowJsonNoncharacters` to `false` uniformly across `expand` (via an `O(1)`-stack noncharacter scan on `@type: @json`), `toRdf` (`jcsIJson` with `JcsException` translation), and `fromRdf` preserves `expand -> toRdf` totality, passes all `888` W3C 1.1 tests, guarantees consistency with `RdfDatatype.json`, and retains an opt-in `allowJsonNoncharacters: true` switch for non-I-JSON callers.

### Alternative G: Using `package:xsd` `XsdDatatypes.double.encode` or `.toInt()` / `Literal.integer` for `toRdf` Numbers

*   **Pros:** Reuses `XsdDatatypes.double.encode` and `Literal.integer` directly without JSON-LD-specific numeric formatters.
*   **Cons:** `XsdDatatypes.double.encode` emits shortest round-trip IEEE-754 scientific notation (up to 17 significant digits, and `"-0.0E0"` for `-0.0`), violating W3C JSON-LD 1.1 API §8.6's 15-fractional-digit `toExponential(15)` and `"0.0E0"` canonical rules. Meanwhile, for integral floats in `[2^53, 10^21)` (which JSON-LD 1.1 maps to `xsd:integer`), `.toInt()` clamps `>= 2^63` (`1e20`) to `9223372036854775807` on VM/Wasm, `Literal.integer` throws `RangeError` above `2^53 - 1` on `dart2js`, ECMA-262 shortest-roundtrip `Number::toString` zero-pads precision beyond 17 digits relative to JS `(value).toFixed(0)`, and `XsdDatatypes.integer` rejects fractional numbers coerced to `@type: xsd:integer` (`9.9` -> `"9.9E0"^^xsd:integer` in `#t0035`).
*   **Reason for Rejection:** Formatting `[2^53, 10^21)` integral floats via `BigInt.from(d).toString()` and fractional / `>= 1e21` numbers via `"0.0E0"` + 15-fractional-digit exponential formatting into `Literal.typed` is required for cross-runtime W3C JSON-LD 1.1 API §8.6 conformance.

### Alternative H: Typing Internal `ActiveContext` `@base`, `@vocab`, and Expanded IRIs Strictly as `package:iri` `Iri`

*   **Pros:** Enforces RFC 3987 / RDF 1.2 IRI well-formedness eagerly at every context and expansion step without maintaining a lax RFC 3986 string fallback.
*   **Cons:** Fails official positive W3C JSON-LD 1.1 conformance tests `#tli12` (`"@base": "http://invalid/<>/"`, where `List to RDF Conversion` must still emit the list blank node and `rdf:rest rdf:nil` while omitting only `rdf:first`), `#twf01`–`#twf04`, and `#twf07` (where space-bearing IRIs must survive `expand` verbatim and be omitted only during `toRdf`).
*   **Reason for Rejection:** Keeping validated `Iri` on public options and `DocumentLoader` boundaries while storing internal `ActiveContext` base/vocab/expanded IRIs as `String?` (fast-pathing through `package:iri` and enforcing `IriTerm.tryParse` at `toRdf` emission) is required by W3C JSON-LD 1.1 conformance.

### Alternative I: Exposing a Single-Graph `Codec<Graph, String>` Wrapper Alongside `JsonLdCodec`

*   **Pros:** Lets callers holding an `InMemoryGraph` (for example, from `turtle.decode`) call a `Codec<Graph, String>` directly without wrapping or unwrapping `Dataset`.
*   **Cons:** JSON-LD is natively a multi-graph RDF dataset format (`@graph` named graphs), like TriG and N-Quads. Decoding a valid JSON-LD payload containing named graphs through a `Codec<Graph, String>` forces an unsafe choice: silently discarding named graphs loses data, merging named graphs into the default graph corrupts provenance and Verifiable Credential signatures, and throwing on named graphs breaks valid JSON-LD inputs.
*   **Reason for Rejection:** Exposing only `JsonLdCodec extends Codec<Dataset, String>` matches `TrigCodec` and `NQuadsCodec` in `package:rdf_dart` and preserves dataset graph boundaries unambiguously.

### Alternative J: Modifying `package:rdf_dart` in `0.1.0` to Export Internal `BlankNodeLabeler` or `isValidBlankNodeLabel` Helpers

*   **Pros:** Shares the single-pass `BlankNodeLabeler` ([canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart)) and unprefixed `isValidBlankNodeLabel` check ([char_classes.dart](../../packages/rdf_dart/lib/src/codec/char_classes.dart)) directly from `package:rdf_dart` instead of keeping an internal copy inside `package:jsonld`.
*   **Cons:** Requires a coordinated public API addition and release in [`packages/rdf_dart`](../../packages/rdf_dart/) alongside [`packages/jsonld`](../../packages/jsonld/) `0.1.0`, breaking the zero-sibling-edit single-package boundary for Milestone 1.
*   **Reason for Rejection:** Keeping [`packages/rdf_dart`](../../packages/rdf_dart/) unmodified in `0.1.0` and implementing the identical single-pass encounter-order `BlankNode` labeler and unprefixed `PN_CHARS` suffix check locally inside `package:jsonld` preserves single-package rollout and rollback while matching `NQuadsEncoder` and `TrigEncoder` behavior.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Silent Statement Omission Under W3C `toRdf` Rules When `baseIri` Is Omitted:**
    *   *Risk:* Unlike `trig.decode` in `package:rdf_dart` (which throws `FormatException` on unresolved relative IRIs), W3C JSON-LD 1.1 `toRdf` omits statements containing unresolved relative IRIs, ill-formed IRIs/language tags, explicit `@type: rdf:langString` / `rdf:dirLangString` without language/direction, or blank-node predicates, risking unnoticed data truncation in callers migrating from `trig.decode`.
    *   *Mitigation:* Document relative-IRI omission on `JsonLdCodec`, `JsonLdDecoder`, `toRdf`, `toRdfAsync`, and [packages/jsonld/README.md](../../packages/jsonld/README.md); emit redacted `JsonLdWarning` events via `onWarning` at every drop site; and guarantee that exceptions thrown inside `onWarning` propagate unwrapped for callers requiring fail-fast strict mode.
*   **W3C JSON-LD 1.1 HTML Specification Prose Errata vs. Conformance Test Suite:**
    *   *Risk:* Several prose steps in W3C `JSON-LD 1.1 Processing Algorithms and API` contradict official W3C conformance tests (`@reverse` Step 13.7 fallthrough `#t0131`/`#t0133` in the `2020-07-16` Recommendation, already patched in the local Editor's Draft; plus `#tc023`/`#tc024` scalar/map property-scoped base URL and `overrideProtected`, `#tc013`/`#tm008` `@container: @type` context propagation, and `remote-doc#t0006` HTTP `303` `documentUrl` updates, which remain unpatched in both the Recommendation and the local Editor's Draft).
    *   *Mitigation:* Codify the Context Processing and Expansion errata fixes explicitly in Technical Plan §3, handle `remote-doc#t0006` HTTP `303` `documentUrl` updates in the Phase 5 W3C test fixture simulator ([w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart), with production HTTP `303` handling deferred to `0.2.0` [http_loader.dart](../../packages/jsonld/lib/http_loader.dart)), and verify against all `888` active W3C conformance tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Cross-Runtime `dart2js` Number Representation on `.parsed(Object?)` Inputs:**
    *   *Risk:* On `chrome:dart2js`, all Dart numbers are IEEE-754 binary64 floats (`(1.0 as Object) is int == true` and integer literals `> 2^53 - 1` round at compile/parse time), whereas VM and `dart2wasm` distinguish 64-bit `int` from `double`. Callers piping `dart:convert` `jsonDecode` output into `JsonLdInput.parsed` lose duplicate-key detection and `> 2^53` integer precision before `package:jsonld` runs.
    *   *Mitigation:* Test `v is double` before `v is int` in [value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart), reject non-`double` 64-bit `int` values outside `±(2^53 - 1)` on VM/Wasm, format `[2^53, 10^21)` integral floats via `BigInt.from(d).toString()` in `toRdf`, and warn in API docs and [packages/jsonld/README.md](../../packages/jsonld/README.md) to pass wire JSON directly to `JsonLdInput.json` / `JsonLdInput.utf8` rather than through `dart:convert` `jsonDecode`.
*   **Benign Large-Workload Quota Ceilings, `dart2js` Unseeded String Hashing, & Full-AST Intermediate Memory:**
    *   *Risk:* Default DoS quotas (term-weighted `defaultMaxContextEvaluations = 32768`, `defaultMaxExpandedNodes = 500000`, `defaultMaxQuads = 1000000`, `defaultMaxInputBytes = 16 MiB`) can reject large trusted knowledge-graph exports; `dart2js` uses unseeded deterministic `String.hashCode` inside hash maps/sets (so raising or uncapping `maxInputBytes` exposes flat JSON objects with `K` keys to worst-case `O(K^2)` hash-bucket probing on `dart2js`); and both `toRdf` and `fromRdf` / `JsonLdEncoder` materialize the expanded `List<Map<String, Object?>>` AST in memory (`fromRdf` bounds dataset cardinality via `maxQuads` while applying `maxInputBytes` strictly to `rdf:JSON` literals).
    *   *Mitigation:* Charge term-weighted context credits (`1 + ((clonedTermCount + definedTermCount) >> 6)`, skipping `Map.of` when zero terms change), bound flat JSON object key cardinality via `maxInputBytes` (`16 MiB` default) and container/statement counts via `maxExpandedNodes` and `maxQuads`, and allow individual `JsonLdQuotas` fields to be tuned or set to `null` only for trusted batch pipelines.
*   **Secret, Credential, and Query-Token Leakage Through Error Paths:**
    *   *Risk:* Signed Verifiable Credentials and RDF 1.2 datasets can contain sensitive JWK scalars, PII literals, third-party loader exceptions carrying raw `.source` buffers or `Uri` credentials, or relative/absolute context references and RFC 6901 JSON Pointer segments carrying `user:pass@` (`~1~1user:pass@`) credentials and `?api_key=...` / `#token` parameters; furthermore, passing `@type: rdf:langString` directly to `package:rdf_dart`'s `Literal.typed` would embed raw `lexicalForm` into an uncaught `FormatException`.
    *   *Mitigation:* Reject `@type: rdf:langString` / `rdf:dirLangString` in `toRdf` before `Literal.typed`; return `null` from `FormatException.source`; type `JsonLdProcessingException.cause` as `JsonLdException?` so raw third-party exception objects are never retained; strip `?` and `#` unconditionally on structured URL/reference parameters and `<= 64`-segment RFC 6901 `jsonPointer` segments prior to `formatDiagnosticExcerpt`; replace literal values with `<redacted-literal>` in `JsonLdProfileException.offendingQuadExcerpt`; and enforce canary redaction tests across all error and warning paths.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security, Denial-of-Service & Secret Redaction:**
    *   **Call-Stack & Asymptotic Bounds:** `O(1)` native Dart call-stack usage across Tier 0 parsing/writing, `.parsed(Object?)` snapshotting/normalization, `ContextProcessingStepper`, `ExpansionStepper`, `Node Map Generation`, `toRdf`, and `fromRdf` (verified on `>= 5,000`-level nested inputs across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`); `O(K log K)` worst-case Unicode code-point sorting (`List.sort(compareCodePoints)`); and `O(M)` amortized value deduplication per `(subject, predicate)` in `NodeMapGenerator` and `fromRdf`.
    *   **Offline-by-Default & Two-Tier Quotas:** Zero implicit network I/O (`offlineSyncDocumentLoader` / `offlineAsyncDocumentLoader` default); per-chain `maxRemoteContexts` (`JsonLdErrorCode.contextOverflow`) paired with the local `JsonLdQuotas` bounds defined in Technical Plan §1 raising `JsonLdQuotaException` before heap or CPU exhaustion.
    *   **Zero Secret/Credential Exfiltration:** All four `JsonLdException` branches and `JsonLdWarning` enforce the constructor auto-redaction, `JsonLdException? cause` typing, `<redacted-literal>` quad formatting, `source == null`, `<= 64`-segment RFC 6901 `jsonPointer` scrubbing, and `?query`/`#fragment`/`formatDiagnosticExcerpt` scrubbing invariants specified in Technical Plan §6.
*   **Performance, Memory & Web Bundle Footprint:**
    *   **Zero-`Future` Synchronous Hot Path & Cold-Path Diagnostics:** `expand`, `toRdf`, `fromRdf`, and `JsonLdCodec` allocate `0` `Future` or microtask objects during synchronous execution and `0` RFC 6901 `jsonPointer` strings on error-free runs, while `SessionContextCache` guarantees single-parse context deduplication within each call.
    *   **Verified Encode-Only Web Tree-Shaking:** `dart compile js -O1` builds calling only `fromRdf`, `const JsonLdEncoder()`, or `jsonld.encode(dataset)` directly dead-code-eliminate `ContextProcessingStepper`, `ExpansionStepper`, `NodeMapGenerator`, `toRdf`, `InMemoryDocumentLoader`, and `package:rfc8785` (`JcsCanonicalizer` / `JcsException`).
*   **Rollout, Rollback & Forward Milestone Compatibility:**
    *   [`packages/jsonld`](../../packages/jsonld/) lands as an additive workspace package in root [pubspec.yaml](../../pubspec.yaml) and [README.md](../../README.md) with zero edits to [`packages/iri`](../../packages/iri/), [`packages/xsd`](../../packages/xsd/), [`packages/rfc8785`](../../packages/rfc8785/), [`packages/rdf_dart`](../../packages/rdf_dart/), [`packages/sparql`](../../packages/sparql/), or [`packages/oxigraph`](../../packages/oxigraph/), allowing single-commit `git revert` rollback.
    *   Freezing opaque `JsonLdInput`, `JsonLdContextInput`, `RemoteDocument`, `LoadDocumentOptions`, all `49` reachable `JsonLdErrorCode` variants, and all four direct `sealed class JsonLdException` branches in `0.1.0` allows `0.2.0` (`compact`, `flatten`, `package:jsonld/http_loader.dart`) and `0.3.0` (`package:jsonld/framing.dart`) to ship additively without breaking `0.1.0` exhaustive `switch` expressions.

--------------------------------------------------------------------------------

## Additional Resources

*   [JSON-LD 1.1.html](../../specs/JSON-LD%201.1.html) — W3C Recommendation: *JSON-LD 1.1: A JSON-based Serialization for Linked Data* (local git-ignored snapshot; upstream: [https://www.w3.org/TR/json-ld11/](https://www.w3.org/TR/json-ld11/)).
*   [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html) — W3C *JSON-LD 1.1 Processing Algorithms and API* (local git-ignored Editor's Draft snapshot incorporating post-2020 REC errata fixes through `2026-06-06`—including `@reverse` Step 13.7 on `2023-06-28`, `#t0027` on `2025-01-25`, and `#t0028` on `2026-06-06`; mechanical `"json-ld-1.2"` placeholders ignored per Non-Goals; upstream REC: [https://www.w3.org/TR/json-ld11-api/](https://www.w3.org/TR/json-ld11-api/)).
*   [JSON-LD 1.1 Framing.html](../../specs/JSON-LD%201.1%20Framing.html) — W3C Recommendation: *JSON-LD 1.1 Framing* (referenced for freezing Framing keywords and `JsonLdErrorCode` variants in `0.1.0`; upstream: [https://www.w3.org/TR/json-ld11-framing/](https://www.w3.org/TR/json-ld11-framing/)).
*   [expand-manifest.jsonld](../../specs/json-ld-api-main/tests/expand-manifest.jsonld), [toRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/toRdf-manifest.jsonld), [fromRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/fromRdf-manifest.jsonld), and [remote-doc-manifest.jsonld](../../specs/json-ld-api-main/tests/remote-doc-manifest.jsonld) — Official W3C JSON-LD 1.1 Conformance Test Suite (local git-ignored `888`-active-test snapshot at `<workspace-root>/specs/json-ld-api-main/tests/` unpacked from upstream `w3c/json-ld-api` `main` branch at [https://github.com/w3c/json-ld-api](https://github.com/w3c/json-ld-api) and resolved via `Platform.script` by `dart run tool/generate_w3c_jsonld_tests.dart` to emit committed `test/w3c_*.dart` suites; canonical test base IRI: [https://w3c.github.io/json-ld-api/tests/](https://w3c.github.io/json-ld-api/tests/)).
*   Sibling workspace design specifications: [iri.md](./iri.md), [xsd.md](./xsd.md), [rfc8785.md](./rfc8785.md), [rdf_dart.md](./rdf_dart.md), [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md), [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md), [rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md), [sparql_protocol.md](./sparql_protocol.md), [jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md), and [jsonld_framing.md](./jsonld_framing.md).

--------------------------------------------------------------------------------

## Future Improvements

*   **Milestone 2 (`0.2.0` — Compaction, Flattening, and `package:jsonld/http_loader.dart`; delivered in [jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md)):** Add `compact` / `compactAsync` ([compact-manifest.jsonld](../../specs/json-ld-api-main/tests/compact-manifest.jsonld)), `flatten` / `flattenAsync` and `flattenCompacted` / `flattenCompactedAsync` ([flatten-manifest.jsonld](../../specs/json-ld-api-main/tests/flatten-manifest.jsonld), reusing [`lib/src/node_map/`](../../packages/jsonld/lib/src/node_map/)), expansion-free `compactFromRdf` / `compactFromRdfAsync` paired with `JsonLdValueEncoder` (keeping `JsonLdEncoder` context-free for web tree-shaking), and an optional `package:http` + RFC 8288 `Link`-header `HttpDocumentLoader` barrel (`package:jsonld/http_loader.dart`).
*   **Milestone 3 (`0.3.0` — W3C JSON-LD 1.1 Framing; delivered in [jsonld_framing.md](./jsonld_framing.md), exported directly from `package:jsonld/jsonld.dart`):** Add `package:jsonld/framing.dart` (`frame` / `frameAsync`, [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld)) building on `ExpansionStepper`, `Node Map Generation`, and `0.2.0` Compaction without adding new `JsonLdErrorCode` or `sealed class JsonLdException` variants.
*   **Profiling-Gated `InMemoryDocumentLoader` Context Caching, Persistent `ActiveContext` Overlays & `ExpansionSink` Streaming (`0.x` Optimizations):** If high-throughput benchmarks over bundled multi-thousand-term vocabularies (such as Schema.org or `credentials/v2`) warrant cross-call caching, pre-parse/cache immutable context entries inside `InMemoryDocumentLoader` or introduce a persistent hash-array-mapped trie (HAMT) inside `ActiveContext`; similarly, if multi-megabyte `toRdf` workloads warrant avoiding intermediate expanded `List<Map<String, Object?>>` allocation, add an internal `RdfDatasetExpansionSink` inside `ExpansionStepper` without changing public APIs.
*   **Loader Telemetry Callback & Zero-Copy Single-`Graph` Serialization Helper (`0.x`):** Add an optional `onLoaderEvent` trace hook for OpenTelemetry span instrumentation across `InMemoryDocumentLoader` and `0.2.0` `HttpDocumentLoader`, plus a zero-copy read-only `Dataset` view helper (`fromRdfGraph(Graph)` / `JsonLdEncoder.convertGraph(Graph)`) if single-graph serialization profiling warrants avoiding `InMemoryDataset` triple copying.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is organized into **five sequential phases** covering **43 unique target files** (`2` modified, `41` created). Every target file is written once in its final form without stubs or forward imports, leaving the workspace buildable, static-analysis-clean (`dart analyze --fatal-infos`), and passing all active test suites across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` at the end of every phase. All paths below are relative to the `egm_rdf` workspace root. Workspace [analysis_options.yaml](../../analysis_options.yaml) enforces `public_member_api_docs: true` (requiring `///` documentation on all non-private declarations including [`lib/src/`](../../packages/jsonld/lib/src/), using inline backticks for downstream cross-tier identifiers in leaf modules so `dart analyze` passes without upward imports and `dart doc --dry-run` passes once [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) lands in Phase 4), `implementation_imports: error`, `prefer_final_locals: true`, `strict-casts: true`, `strict-inference: true`, and `strict-raw-types: true`. All test files other than `@TestOn('vm')` [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) omit `dart:io` so they execute identically across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

### Target Files to Create/Modify

#### Phase 1: Workspace Registration, Package Configuration & Tier 0 Leaf Foundation
*Phase 1 Checkpoint: `dart pub get`, `dart analyze --fatal-infos` (from workspace root), and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 1. [`./pubspec.yaml`](../../pubspec.yaml) (Modify)

*   **Type / Scope:** Dart Pub Workspace Root Manifest
*   **Rationale & Proposed Changes:** Register `- packages/jsonld` under `workspace:` alongside [`packages/iri`](../../packages/iri/), [`packages/xsd`](../../packages/xsd/), [`packages/rfc8785`](../../packages/rfc8785/), [`packages/rdf_dart`](../../packages/rdf_dart/), [`packages/sparql`](../../packages/sparql/), and [`packages/oxigraph`](../../packages/oxigraph/) without altering any sibling package.

##### 2. [`./packages/jsonld/pubspec.yaml`](../../packages/jsonld/pubspec.yaml) (Create)

*   **Type / Scope:** Package Manifest (`package:jsonld` `0.1.0`)
*   **Rationale & Proposed Changes:** Declare `name: jsonld`, `version: 0.1.0`, `description: "Pure-Dart W3C JSON-LD 1.1 processor (Context Processing, Expansion, toRdf, fromRdf) and RDF 1.1 Dataset codec across VM, JavaScript, and WebAssembly."`, `repository: https://github.com/dropbear-software/rdf_dart` and `issue_tracker: https://github.com/dropbear-software/rdf_dart/issues` (using the monorepo URLs matching RDF-family workspace siblings [`packages/rdf_dart`](../../packages/rdf_dart/), [`packages/sparql`](../../packages/sparql/), and [`packages/oxigraph`](../../packages/oxigraph/)), `topics: [json-ld, rdf, linked-data, semantic-web, verifiable-credentials]`, `resolution: workspace`, `environment: { sdk: ^3.14.0 }`, runtime `dependencies: { iri: ^1.0.0, rdf_dart: ^0.5.0, rfc8785: ^1.0.0, xsd: ^1.1.0 }`, and `dev_dependencies: { lints: ^6.1.0, test: ^1.32.0 }`.

##### 3. [`./packages/jsonld/analysis_options.yaml`](../../packages/jsonld/analysis_options.yaml) (Create)

*   **Type / Scope:** Package Static Analysis Configuration
*   **Rationale & Proposed Changes:** Include [analysis_options.yaml](../../analysis_options.yaml) so `dart analyze` inside [`packages/jsonld`](../../packages/jsonld/) enforces the workspace's strict type checks and `public_member_api_docs`.

##### 4. [`./packages/jsonld/dartdoc_options.yaml`](../../packages/jsonld/dartdoc_options.yaml) (Create)

*   **Type / Scope:** API Documentation Analyzer Configuration
*   **Rationale & Proposed Changes:** Promote `broken-link`, `missing-from-search-index`, `orphaned-file`, and `unresolved-doc-reference` warnings to errors (matching [dartdoc_options.yaml](../../packages/rfc8785/dartdoc_options.yaml)) so `dart doc --dry-run` verifies all public doc comments.

##### 5. [`./packages/jsonld/LICENSE`](../../packages/jsonld/LICENSE) (Create)

*   **Type / Scope:** Package License
*   **Rationale & Proposed Changes:** Add the MIT License text (`Copyright (c) 2025-2026 Dropbear Software`), matching [LICENSE](../../packages/rdf_dart/LICENSE).

##### 6. [`./packages/jsonld/.pubignore`](../../packages/jsonld/.pubignore) (Create)

*   **Type / Scope:** `pub.dev` Archive Exclusion Rules
*   **Rationale & Proposed Changes:** Mirror [.pubignore](../../packages/rdf_dart/.pubignore) to exclude `.dart_tool/`, `build/`, `coverage/`, `doc/`, `pubspec.lock`, IDE metadata, [`tool/`](../../packages/jsonld/tool/), and `test/w3c_*.dart` ([w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart), [w3c_jsonld_comparator.dart](../../packages/jsonld/test/w3c_jsonld_comparator.dart), and `w3c_*_test.dart`) from published `pub.dev` tarballs.

##### 7. [`./packages/jsonld/lib/src/exception.dart`](../../packages/jsonld/lib/src/exception.dart) (Create)

*   **Type / Scope:** Tier 0 Leaf Module (Frozen 49-Code `JsonLdErrorCode`, `JsonLdQuotaKind`, 4-Branch `sealed class JsonLdException` & Redaction Helpers)
*   **Rationale & Proposed Changes:** Define all `49` reachable W3C JSON-LD 1.1 API (`47`, omitting permanently excluded `invalidScriptElement` and `processingModeConflict`) + 1.1 Framing (`2`) `enum JsonLdErrorCode` constants (with normative `.code` string values), `enum JsonLdQuotaKind`, and `sealed class JsonLdException` with its four direct `final class` branches (`JsonLdSyntaxException implements FormatException`, `JsonLdProcessingException implements FormatException`, `JsonLdQuotaException`, `JsonLdProfileException`) and explicit public constructors (`httpStatusCode` and `JsonLdException? cause` on `JsonLdProcessingException`) per Technical Plan §6. Implement unconditional `?`/`#` stripping + `formatDiagnosticExcerpt` (`package:rdf_dart/rdf_dart.dart`) on structured URL/reference/term parameters (`<= 64`-entry `redactedContextChain`), single-pass internal pre-scrubbed and public RFC 6901 segment-unescaped `jsonPointer` scrubbing (`<= 64` segments, `~1~1userinfo@` -> `~1~1***@`), `<...>`/`scheme:\S+`/`//\S+` span scrubbing + default `message` synthesis, unexported package-internal `String formatRedactedQuadExcerpt(Triple triple, [RdfGraphName? graphName])` plus quoted-literal `<redacted-literal>` scrubbing and `detectedProfile.label` formatting on `JsonLdProfileException`, `source => null`, and deterministic `toString()`.

##### 8. [`./packages/jsonld/lib/src/quotas.dart`](../../packages/jsonld/lib/src/quotas.dart) (Create)

*   **Type / Scope:** Tier 0 Module (`JsonLdProfiles`, `RdfDirectionMode`, `JsonLdQuotas`, `JsonLdWarningKind`, `JsonLdWarning`, `JsonLdWarningCallback`)
*   **Rationale & Proposed Changes:** Import [exception.dart](../../packages/jsonld/lib/src/exception.dart) for shared redaction helpers and co-locate all six W3C JSON-LD 1.1 `JsonLdProfiles` constants (`expanded`, `compacted`, `flattened`, `context`, `frame`, `framed`), `RdfDirectionMode`, `JsonLdQuotas` (`defaultMaxContextEvaluations = 32768`), `JsonLdWarningKind`, auto-redacting `JsonLdWarning` (with deterministic `toString()`), `JsonLdWarningCallback`, and unexported package-internal top-level `validateQuotas(JsonLdQuotas)` and structured `?`/`#`-stripping `JsonLdWarning` builder functions so Tier 1A (`fromRdf`) stays independent of Tier 1B.

##### 9. [`./packages/jsonld/lib/src/collation/code_point_order.dart`](../../packages/jsonld/lib/src/collation/code_point_order.dart) (Create)

*   **Type / Scope:** Tier 0 Leaf Module (Unicode Scalar `compareCodePoints` Comparator)
*   **Rationale & Proposed Changes:** Implement `int compareCodePoints(String a, String b)` (ordering `U+E000..U+FFFF` before `U+10000..U+10FFFF`, used directly with `List.sort(compareCodePoints)`) per Technical Plan §2.

##### 10. [`./packages/jsonld/lib/src/json/json_parser.dart`](../../packages/jsonld/lib/src/json/json_parser.dart) (Create)

*   **Type / Scope:** Tier 0 Module (UTF-8 Slice Pre-Validator, Single-Charge Byte Budget Tracker & `O(1)`-Stack Encounter-Order RFC 8259 Parser)
*   **Rationale & Proposed Changes:** Implement pre-decode `maxInputBytes` debiting (`preDebitedBytes: true` handoff to avoid double-charging `.utf8` slices and chunked `JsonLdDecoder` buffers), relational `0..255` non-`Uint8List` validation, leading `0xEF 0xBB 0xBF` / `U+FEFF` BOM rejection, and `Utf8Decoder(allowMalformed: false)` decoding with cold-path byte-offset and 1-based `(line, column)` mapping. Implement iterative `O(1)`-stack `LinkedHashMap` parsing with immediate `map.containsKey` duplicate-key rejection, independent per-parse `quotas.maxExpandedNodes` input-container ceiling on `{` and `[` allocations, lone-surrogate rejection, configurable `allowNoncharacters`, RFC 8259 §6 number-token scanning delegated to `XsdDatatypes.double.tryDecode` (`package:xsd`), and `normalizeJsonNumber` per Technical Plan §2.

##### 11. [`./packages/jsonld/lib/src/json/json_writer.dart`](../../packages/jsonld/lib/src/json/json_writer.dart) (Create)

*   **Type / Scope:** Tier 0 Module (`O(1)`-Stack JSON Serializer, `0 KB`-Table ECMA-262 Number Normalizer & Surrogate-Safe `32,768`-Unit `BatchingStringSink`)
*   **Rationale & Proposed Changes:** Implement `O(1)`-stack JSON tree serialization, RFC 8259 / W3C §8.6 string escaping (never escaping `/` as `\/`), `formatEs6Number` for JSON number tokens, `formatJsonLdDouble15` (`0.0 -> '0.0E0'` + 15-fractional-digit exponential stripping for `toRdf`), and a `32,768`-code-unit `BatchingStringSink` (holding back any trailing high surrogate `0xD800..0xDBFF` across flushes) with zero imports of `package:rdf_dart` per Technical Plan §§2 and 4.

##### 12. [`./packages/jsonld/lib/src/json/value_normalizer.dart`](../../packages/jsonld/lib/src/json/value_normalizer.dart) (Create)

*   **Type / Scope:** Tier 0 Module (`O(1)`-Stack `.parsed(Object?)` Snapshotter/Normalizer, Structural Hash/Equals & Noncharacter Scanner)
*   **Rationale & Proposed Changes:** Implement `freezeParsedDocumentSnapshot` (`O(1)`-stack, `O(|V| + |E|)` `Map<Object, Object>.identity()`-memoized unmodifiable snapshot rejecting active-ancestor cycles for `RemoteDocument.parsed` construction) and `normalizeParsedJsonValue` (detached mutable copies, `double`-before-`int`, `±(2^53 - 1)` 64-bit `int` check, `TypedData`/`ByteBuffer`/`BigInt`/custom-object rejection without `.toJson()`, `findUnpairedSurrogateOffset(v) < 0` check, `clonedMap.containsKey(key)` duplicate-key rejection on custom-equality `Map`s, synthetic wire-JSON `maxInputBytes` debiting, independent per-normalization `quotas.maxExpandedNodes` input-container ceiling, `maxNestingDepth`, and `Set<Object>.identity()` active-ancestor cycle detection) alongside `O(1)`-stack `jsonStructuralHash` / `jsonStructuralEquals` and `containsUnicodeNoncharacter` per Technical Plan §2.

##### 13. [`./packages/jsonld/lib/src/iri/lax_iri_resolver.dart`](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart) (Create)

*   **Type / Scope:** Tier 0 Module (Two-Regime `package:iri` Fast-Path + Lax RFC 3986 §5.2 String Resolver, Closed 33-Keyword Table, `i18n:` Prefix & Unprefixed Blank-Node Suffix Validator)
*   **Rationale & Proposed Changes:** Implement scheme-form checks (`hasIriScheme`), the closed 33-keyword `isJsonLdKeyword` set (`23` W3C JSON-LD 1.1 syntax keywords + `@preserve` + `9` W3C JSON-LD 1.1 Framing keywords `@always`, `@default`, `@embed`, `@explicit`, `@never`, `@null`, `@omitDefault`, `@once`, `@requireAll`) alongside `"@"1*ALPHA` keyword-form detection, fast-path `Iri.tryParse` / `Iri.resolveString` paired with non-throwing RFC 3986 §5.2 component splitting + `removeDotSegments` over `String` (preserving `<`, `>`, and spaces for `#tli12`, `#twf01`–`#twf04`, and `#twf07`), the `'https://www.w3.org/ns/i18n#'` namespace constant, and `bool isValidBlankNodeLabel(String label)` validating the **unprefixed** suffix `(PN_CHARS_U | [0-9]) ((PN_CHARS | '.')* PN_CHARS)?` (matching `BlankNode.debugLabel`) per Technical Plan §§3–5.

##### 14. [`./packages/jsonld/test/json_and_iri_test.dart`](../../packages/jsonld/test/json_and_iri_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Unit Test Suite for JSON, IRI, Collation & Diagnostic Redaction Modules
*   **Rationale & Proposed Changes:** Verify across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`: UTF-8 BOM/malformed-byte/slice offsets, single-charge `maxInputBytes` parity between `.json` and `.utf8`, encounter-order `LinkedHashMap` parsing, duplicate decoded key rejection (wire JSON and custom-equality `.parsed` `Map`s), independent per-input `maxExpandedNodes` container ceilings, `5,000`-depth stack safety (including `jsonStructuralHash`/`jsonStructuralEquals`), `BatchingStringSink` surrogate-pair boundary preservation, `normalizeJsonNumber` and `[2^53, 10^21)` `BigInt.from(d)` / `0.0E0` / 15-digit `xsd:double` formatters, `.parsed(Object?)` `Uint8List` / `> 53`-bit `int64` / cycle rejections alongside within-quota shared-DAG acceptance, `freezeParsedDocumentSnapshot` `O(|V| + |E|)` 32-level diamond-DAG snapshotting, and deep diamond-DAG normalization quota aborts, `compareCodePoints` (`U+E000..U+FFFF` < `U+10000..U+10FFFF`), 33-keyword `isJsonLdKeyword` and unprefixed `isValidBlankNodeLabel`, lax `http://invalid/<>/` + `test` resolution, `formatRedactedQuadExcerpt`, and constructor auto-redaction (including RFC 6901 `/https:~1~1user:pass@host~1prop`, `> 64`-segment elision, and relative `"v1.jsonld?api_key=..."`) across all four `JsonLdException` branches and `JsonLdWarning`.

#### Phase 2: Tier 1A RDF 1.1 Dataset to Expanded JSON-LD Serialization (`fromRdf` & `JsonLdEncoder`)
*Phase 2 Checkpoint: `dart analyze --fatal-infos` (from workspace root) and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 15. [`./packages/jsonld/lib/src/from_rdf/from_rdf_options.dart`](../../packages/jsonld/lib/src/from_rdf/from_rdf_options.dart) (Create)

*   **Type / Scope:** Tier 1A Options Module (`JsonLdFromRdfOptions`)
*   **Rationale & Proposed Changes:** Define `const JsonLdFromRdfOptions` importing only [quotas.dart](../../packages/jsonld/lib/src/quotas.dart) (using inline backticks in doc comments) so Tier 1A remains disconnected from `JsonLdInput`, `RemoteDocument`, and `DocumentLoader`.

##### 16. [`./packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart`](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) (Create)

*   **Type / Scope:** Tier 1A Processor (`fromRdf`)
*   **Rationale & Proposed Changes:** Implement W3C Serialize RDF as JSON-LD (§8.4 & §8.5) per Technical Plan §5 using `package:rdf_dart`'s exported `Rdf.*`, `RdfIris.*`, and `XsdIris.*` constants. Include `O(1)` `dataset.minimumProfile` fast-fail (`JsonLdProfileException` via `formatRedactedQuadExcerpt`), upfront `O(1)` `InMemoryDataset` `maxQuads` validation plus non-`InMemoryDataset` per-graph triple deduplication, single-pass encounter-order `BlankNode` labeling (`isValidBlankNodeLabel` on unprefixed `debugLabel`), shared mutable `{'@id': ...}` map references across `node[predicate]`/`usages`/dataset-global `BlankNode`-only `referencedOnce` with Step 6.2–6.4 `@list` folding and `graphObject.remove(nodeId)` (`#tli01`–`#tli03`, `#t0020`–`#t0022`), `O(1)` amortized structural per-`(node, predicate)` deduplication via Tier 0's `jsonStructuralHash`/`jsonStructuralEquals`, `useNativeTypes` via `XsdDatatypes.double.tryDecode` (`#t0027`, `#t0028`), `rdf:JSON` Tier 0 AST parsing (`#tjs01`–`#tjs11`), `RdfDirectionMode.i18nDatatype` (`'_'`-required fragment check) and `compoundLiteral` folding (allowing `'@id'` on `clNode` and calling `graphObject.remove(cl)` when folded, `#tdi11`, `#tdi12`), and `ordered: true` `List.sort(compareCodePoints)` sorting.

##### 17. [`./packages/jsonld/lib/src/codec/jsonld_encoder.dart`](../../packages/jsonld/lib/src/codec/jsonld_encoder.dart) (Create)

*   **Type / Scope:** Tier 1A Converter (`JsonLdEncoder extends Converter<Dataset, String>`)
*   **Rationale & Proposed Changes:** Implement `const JsonLdEncoder`, `convert`, `encodeTo(Dataset, StringSink)` (routing `fromRdf` output directly through Tier 0's `writeJsonValue` in [json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart)), and `startChunkedConversion` backed by `BatchingStringSink` and a library-private `_SingleDatasetEncoderSink` (throwing `StateError` if `add` is called more than once or after `close()`, and closing as a no-op if `0` datasets were added).

##### 18. [`./packages/jsonld/test/from_rdf_unit_test.dart`](../../packages/jsonld/test/from_rdf_unit_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Unit Test Suite for `fromRdf` & `JsonLdEncoder`
*   **Rationale & Proposed Changes:** Verify RDF 1.2 `TripleTerm` and `@lang--dir` `JsonLdProfileException` fast-fail (confirming `<redacted-literal>` / `?query`-stripped excerpts and zero bytes written to `StringSink` on error), `InMemoryDataset` and custom-`Dataset` `maxQuads` enforcement, single-pass `BlankNode('b0')` vs. anonymous `BlankNode()` collision avoidance across both encounter orders, `preserveBlankNodeLabels: false`, `50,000`-value high-fanout predicate linear-time deduplication (including lexically distinct but structurally equal `rdf:JSON` literals), XSD `"+1"` / `".5"` / `"1."` `useNativeTypes` conversion, `5,000`-deep `rdf:JSON` stack safety and `allowJsonNoncharacters` toggling, malformed `compound-literal` / `'_'`-less `i18n-datatype` edge cases, and `startChunkedConversion` (`0`, `1`, and `2`-event `StateError`) across VM, `dart2js`, and `dart2wasm`.

#### Phase 3: Tier 1B Opaque Inputs, Document Loaders, Immutable `ActiveContext` & `ContextProcessingStepper`
*Phase 3 Checkpoint: `dart analyze --fatal-infos` (from workspace root) and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 19. [`./packages/jsonld/lib/src/input.dart`](../../packages/jsonld/lib/src/input.dart) (Create)

*   **Type / Scope:** Tier 1B Opaque Input Descriptors (`JsonLdInput`, `JsonLdContextInput` & Internal Dispatchers)
*   **Rationale & Proposed Changes:** Define `abstract final class JsonLdInput` (`.json`, `.utf8`, `.parsed`, `.iri`, `.remote` `const factory` constructors) and `abstract final class JsonLdContextInput` (`.json`, `.utf8`, `.parsed`, `.iri` `const factory` constructors) backed by nine disjoint library-private `const` wrapper classes (`5` implementing `JsonLdInput` and `4` implementing `JsonLdContextInput`, ensuring `(JsonLdContextInput.json('{}') as Object) is JsonLdInput` is `false`) alongside unexported package-internal `dispatchJsonLdInput<R>` and `dispatchJsonLdContextInput<R>` functions per Technical Plan §1.

##### 20. [`./packages/jsonld/lib/src/loader/document_loader.dart`](../../packages/jsonld/lib/src/loader/document_loader.dart) (Create)

*   **Type / Scope:** Tier 1B Document Loader Infrastructure (`LoadDocumentOptions`, `RemoteDocument`, `SyncDocumentLoader`, `AsyncDocumentLoader`, `InMemoryDocumentLoader`, `SessionContextCache`)
*   **Rationale & Proposed Changes:** Implement stateless opaque `final class RemoteDocument` (`.json`, `.utf8` copying `Uint8List` via `Uint8List.fromList` and non-`Uint8List` `List<int>` via `List<int>.unmodifiable`, `.parsed` capturing an `O(|V| + |E|)` `freezeParsedDocumentSnapshot` on construction, keeping payload storage `_`-private) with quote-aware RFC 9110 `contentType` `OWS`/parameter stripping, lowercasing, and automatic `profile` extraction, paired with an unexported package-internal post-media-type payload consumer running JSON parsing or `normalizeParsedJsonValue` under the active operation's `JsonLdQuotas` per Technical Plan §3. Implement `offlineSyncDocumentLoader` / `offlineAsyncDocumentLoader`, immutable `InMemoryDocumentLoader` (`.empty`, map constructor, `.fromJsonMap`, `.call`), W3C §9.4.1 media-type gating (`application/ld+json` vs. `application/json` / `*/*+json` excluding `application/ld+json` vs. non-JSON), load-site `httpStatusCode` and `JsonLdException? cause` preservation, and `SessionContextCache` enforcing `maxRemoteContextLoads`.

##### 21. [`./packages/jsonld/lib/src/context/active_context.dart`](../../packages/jsonld/lib/src/context/active_context.dart) (Create)

*   **Type / Scope:** Tier 1B Immutable Context Model (`TriState<T>`, `TermDefinition`, `ActiveContext`, `ActiveContext.expandIriSync` & `expandIriWithTerms`)
*   **Rationale & Proposed Changes:** Implement `TriState<T>` (*unset/inherit*, *explicit `null`/clear*, *explicit value `T`*), deeply immutable `TermDefinition` (populating `baseUrl` strictly when `hasLocalContext == true` and reusing Tier 0's `jsonStructuralEquals` modulo `@protected` for `#tpr25`/`#tpr26`), immutable `ActiveContext` storing `Map<String, TermDefinition> terms` updated via `Map.of` shallow pointer copies (skipping `Map.of` when zero terms change), and expansion-time / context-time IRI expansion (`ActiveContext.expandIriSync` and `expandIriWithTerms`, enforcing `quotas.maxExpandedIriLength`) per Technical Plan §3.

##### 22. [`./packages/jsonld/lib/src/context/context_stepper.dart`](../../packages/jsonld/lib/src/context/context_stepper.dart) (Create)

*   **Type / Scope:** Tier 1B Resumable Heap-Frame Context State Machine (`final class ContextProcessingStepper`)
*   **Rationale & Proposed Changes:** Implement concrete runtime-instantiated `final class ContextProcessingStepper` executing W3C Context Processing (§4.1), Create Term Definition (§4.2), and context-time IRI Expansion (§5.2) iteratively on `O(1)`-stack heap frames per Technical Plan §3:
    *   Expose explicit `step()` / `resumeWithDocument(...)` / `resumeWithError(JsonLdProcessingException)` transitions, inspecting `localContext['@propagate']` at Step 2 only when `localContext is Map` (deferring `invalidPropagateValue` to Step 5.11 and snapshotting `result.previousContext ??= resultBeforeMap` per context map `#tc026`–`#tc028`, `#tso05`–`#tso06`), checking `!overrideProtected && result.hasProtectedTerms` on `null` resets, and debiting `1 + ((clonedTermCount + definedTermCount) >> 6)` term-weighted credits against `quotas.maxContextEvaluations`.
    *   Suspend strictly on `SessionContextCache` misses at Steps 5.2 and 5.6 (passing `LoadDocumentOptions(profile: JsonLdProfiles.context, requestProfiles: const [JsonLdProfiles.context])`), enforce Step 5.2.1 `loadingDocumentFailed` when `baseUrl == null` and `context` is relative, order Step 5.2.2 cycle short-circuiting before Step 5.2.3 `maxRemoteContexts` (`contextOverflow`, `#t0126`–`#t0128`), and execute Step 5.6 `@import` on first import (`#tso02`–`#tso03`, `#tso05`–`#tso13`) while `continue`-skipping the entire importing dictionary whenever `!validateScopedContext` encounters a repeated `importIri` in `scopedImportChain`.
    *   Expand Step 5.8 `@vocab` via `IRI Expansion(..., documentRelative: true, vocab: true)` (`#t0111`, `#t0112`, `#t0124`, `#t0125`, `#t0092`), propagate `(baseUrl, protected: contextProtected, overrideProtected: overrideProtected, remoteContexts: remoteContexts)` into dependency `Create Term Definition` frames at Steps 14.2.4 and 18.2 (while omitting local-context dependency frames at Step 16 `term.contains('/')` per W3C §4.2 Step 16 / `#ter49`), require `Iri.tryParse(expandedType) != null` on non-keyword term `@type` (`#t0013`), enforce §4.2 `_:...` blank-node / `@reverse` Step 13.7 / 33-keyword `"@"1*ALPHA` `defined[term] = true` rules, push a Step 21.3 error-barrier heap frame beneath unconditional speculative scoped-context validation (`#tc032`–`#tc034`), and reconstruct single-pass-scrubbed `<= 64`-segment RFC 6901 `jsonPointer` diagnostics on error.

##### 23. [`./packages/jsonld/test/context_and_loader_test.dart`](../../packages/jsonld/test/context_and_loader_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Unit Test Suite for Loaders, Immutable `ActiveContext` & `ContextProcessingStepper`
*   **Rationale & Proposed Changes:** Verify quote-aware `RemoteDocument` `contentType` parameter extraction, construction-time `.utf8` (`Uint8List` copy vs. out-of-range non-`Uint8List` `List<int>.unmodifiable` post-media-type rejection) and `O(D)` 32-level diamond-DAG `RemoteDocument.parsed` construction snapshot + post-media-type consumption quota abort, custom-loader `httpStatusCode` preservation and non-`JsonLdException` `cause` stripping, `SessionContextCache` per-call single-fetch deduplication across `@context` and `@import`, redirected `documentUrl` base resolution, `[{"@protected": true, ...}, null]` nullification rejection, `[123, {"@propagate": "bad"}]` / `{"@version": 1.0, "@propagate": "bad"}` error precedence, `@vocab` chaining (`#t0111`, `#t0125`), `[null, {"@import": "C.jsonld", ...}]` scoped resets inside `C.jsonld` plus `scopedImportChain` full-dictionary cycle termination when `maxContextEvaluations: null`, term-weighted `maxContextEvaluations` vs. `maxRemoteContexts` (`contextOverflow`) and `maxRemoteContextLoads`, uncaught `onWarning` throwing inside Step 21.3, and non-scoped `@protected` equivalence across distinct remote context URLs on VM, `dart2js`, and `dart2wasm`.

#### Phase 4: Tier 1B `ExpansionStepper`, `Node Map Generation`, `toRdf`, `JsonLdCodec`, Public Barrel & Security/Tree-Shaking Tests
*Phase 4 Checkpoint: `dart analyze --fatal-infos` (from workspace root), `(cd packages/jsonld && dart doc --dry-run)`, and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 24. [`./packages/jsonld/lib/src/expand/expand_options.dart`](../../packages/jsonld/lib/src/expand/expand_options.dart) (Create)

*   **Type / Scope:** Tier 1B Options Module (`JsonLdExpandOptions`, `JsonLdToRdfOptions`)
*   **Rationale & Proposed Changes:** Define `const JsonLdExpandOptions` and `const JsonLdToRdfOptions` (using inline backticks in doc comments) per Technical Plan §1.

##### 25. [`./packages/jsonld/lib/src/expand/expansion_stepper.dart`](../../packages/jsonld/lib/src/expand/expansion_stepper.dart) (Create)

*   **Type / Scope:** Tier 1B Resumable Heap-Frame Expansion State Machine (`final class ExpansionStepper`, `expand`, `expandAsync`)
*   **Rationale & Proposed Changes:** Implement concrete runtime-instantiated `final class ExpansionStepper` executing W3C Expansion (§5.1 & §9.1 Steps 2–8) on an `O(1)`-stack heap frame stack driving zero-`Future` synchronous `expand` and asynchronous `expandAsync` per Technical Plan §3. Include `(originalBaseIri, baseIri)` startup separation (`#t0076`), `expandContext` handling (`url.toString()` delegation on `JsonLdContextInput.iri(url)` vs. `{"@context": ...}` unwrapping on `.json`/`.utf8`/`.parsed`, `#t0077`), uniform `JsonLdInput.remote` media-type/`contextUrl`/transformation-error handling, delegation across all six Expansion context gates (including **Step 4.2 scalar property-scoped contexts** and Step 9 `activeContext.originalBaseIri`), Step 13.4 non-node keyword dropping across the closed 33-keyword set, Erratum Fixes A (Step 4.2 & Step 8 `propertyScopedBaseUrl` + `overrideProtected: true`, `#tc023`, `#tc024`, `#tc034`), B (Step 11.2), and C (`#tc013`, `#tm008`), `@nest` context isolation (`#tc037`), `options.ordered` `List.sort(compareCodePoints)` key sorting, uniform `@type: @json` `containsUnicodeNoncharacter` checking, `maxExpandedNodes` / `maxExpandedIriLength` quotas, `onWarning` notifications, and single-pass-scrubbed `<= 64`-segment cold-path `jsonPointer` error reconstruction.

##### 26. [`./packages/jsonld/lib/src/node_map/node_map_generator.dart`](../../packages/jsonld/lib/src/node_map/node_map_generator.dart) (Create)

*   **Type / Scope:** Tier 1B Standalone Module (`BlankNodeIdIssuer` & `final class NodeMapGenerator`)
*   **Rationale & Proposed Changes:** Implement concrete runtime-instantiated `final class NodeMapGenerator` executing W3C Node Map Generation (§7.2, §7.4) iteratively, reusing Tier 0's `jsonStructuralHash`/`jsonStructuralEquals` for `O(M)` linear-time deduplication, shared sequential `_:b0`, `_:b1`, ... blank-node issuance, explicit `'@id': null` handling (executing Step 3 `@type` relabeling, omitting `graph[id]` and Step 6.10 `@graph`, appending `{'@id': null}` to enclosing `list['@list']` at Step 6.6.3, and recursing into `@reverse`, `@included`, and regular properties with `activeSubject: null, activeProperty: null, list: null`, `toRdf#te122`), and `conflictingIndexes` detection reusable by `0.1.0` `toRdf`, `0.2.0` `flatten`, and `0.3.0` `framing.dart` per Technical Plan §4.

##### 27. [`./packages/jsonld/lib/src/to_rdf/to_rdf_processor.dart`](../../packages/jsonld/lib/src/to_rdf/to_rdf_processor.dart) (Create)

*   **Type / Scope:** Tier 1B Processor (`toRdf`, `toRdfAsync` & Internal `deserializeJsonLdToRdfSync`)
*   **Rationale & Proposed Changes:** Implement W3C Deserialize JSON-LD to RDF (§8.1–§8.3, §8.6) per Technical Plan §4, including package-internal `deserializeJsonLdToRdfSync(..., {int initialDebitedBytes = 0, bool preDebitedRootJson = false})` adding quads directly into `target ?? InMemoryDataset()`. Include per-call unprefixed `BlankNode(label)` mapping, pre-drop `maxQuads` charging, explicit `@type` rejection of `Rdf.langString` and `Rdf.dirLangString` before `Literal.typed`, `[2^53, 10^21)` `BigInt.from(d).toString()` formatting into `Xsd.integer` and `"0.0E0"` + 15-fractional-digit formatting into `Xsd.double` (`#t0035`), `@type: @json` canonicalization via `JcsCanonicalizer(..., maxDepth: null, maxOutputBytes: null)` (`package:rfc8785`) translating any `JcsException` to `JsonLdProcessingException(code: JsonLdErrorCode.invalidJsonLiteral)`, `RdfDirectionMode` (`null`, `i18nDatatype`, `compoundLiteral`), strict `IriTerm.tryParse` / `LanguageTag.tryParse` filtering (`produceGeneralizedRdf: false`, preserving list nodes `#tli12`), and `onWarning` emission.

##### 28. [`./packages/jsonld/lib/src/codec/jsonld_decoder.dart`](../../packages/jsonld/lib/src/codec/jsonld_decoder.dart) (Create)

*   **Type / Scope:** Tier 1B Converter (`JsonLdDecoder extends Converter<String, Dataset>`)
*   **Rationale & Proposed Changes:** Implement `const JsonLdDecoder`, `convert`, `decodeInto(String, Dataset, {Iri? baseIri})` (`baseIri ?? this.baseIri`, adding quads directly into `target`), and a quota-enforcing `StringConversionSink` for `startChunkedConversion` (running `validateQuotas()` at entry, tracking a trailing high-surrogate flag across `addSlice` chunk boundaries for exact 4-byte surrogate-pair UTF-8 byte counting, aborting immediately on the chunk exceeding `quotas.maxInputBytes` before `StringBuffer` growth, and calling `deserializeJsonLdToRdfSync(..., initialDebitedBytes: streamedUtf8Bytes, preDebitedRootJson: true)` on `close()`) per Technical Plan §§1, 2, 4, and 6.

##### 29. [`./packages/jsonld/lib/src/codec/jsonld_codec.dart`](../../packages/jsonld/lib/src/codec/jsonld_codec.dart) (Create)

*   **Type / Scope:** Tier 1B/1A `dart:convert` Codec (`JsonLdCodec`, `const jsonld = JsonLdCodec()`)
*   **Rationale & Proposed Changes:** Implement `const JsonLdCodec({JsonLdEncoder? encoder, JsonLdDecoder? decoder})` storing nullable `_encoder` and `_decoder` fields with computed `get encoder`, `get decoder`, `encode(Dataset)`, and `decode(String, {Iri? baseIri})` methods so `jsonld.encode` never instantiates `JsonLdDecoder` per Technical Plan §1.

##### 30. [`./packages/jsonld/lib/jsonld.dart`](../../packages/jsonld/lib/jsonld.dart) (Create)

*   **Type / Scope:** Public Package Barrel (`package:jsonld/jsonld.dart`)
*   **Rationale & Proposed Changes:** Declare an explicit `library;` directive with `/// @docImport` directives and library-level `///` documentation (covering `JsonLdInput` vs. `JsonLdCodec`, JSON-LD 1.1 & RDF 1.1-only scope, `dart:convert` `jsonDecode` handoff warnings, relative-IRI drop behavior and `onWarning` logging/throwing, offline-by-default loaders, `allowJsonNoncharacters`, quotas, and encode-only web tree-shaking guidance), with zero `package:iri` or `package:rdf_dart` re-exports and the exact `12` explicit `show` exports (`34` public symbols):
    *   `export 'src/codec/jsonld_codec.dart' show JsonLdCodec, jsonld;`
    *   `export 'src/codec/jsonld_decoder.dart' show JsonLdDecoder;`
    *   `export 'src/codec/jsonld_encoder.dart' show JsonLdEncoder;`
    *   `export 'src/exception.dart' show JsonLdErrorCode, JsonLdException, JsonLdProcessingException, JsonLdProfileException, JsonLdQuotaException, JsonLdQuotaKind, JsonLdSyntaxException;`
    *   `export 'src/expand/expand_options.dart' show JsonLdExpandOptions, JsonLdToRdfOptions;`
    *   `export 'src/expand/expansion_stepper.dart' show expand, expandAsync;`
    *   `export 'src/from_rdf/from_rdf_options.dart' show JsonLdFromRdfOptions;`
    *   `export 'src/from_rdf/from_rdf_processor.dart' show fromRdf;`
    *   `export 'src/input.dart' show JsonLdContextInput, JsonLdInput;`
    *   `export 'src/loader/document_loader.dart' show AsyncDocumentLoader, InMemoryDocumentLoader, LoadDocumentOptions, RemoteDocument, SyncDocumentLoader, offlineAsyncDocumentLoader, offlineSyncDocumentLoader;`
    *   `export 'src/quotas.dart' show JsonLdProfiles, JsonLdQuotas, JsonLdWarning, JsonLdWarningCallback, JsonLdWarningKind, RdfDirectionMode;`
    *   `export 'src/to_rdf/to_rdf_processor.dart' show toRdf, toRdfAsync;`

##### 31. [`./packages/jsonld/test/processor_and_security_test.dart`](../../packages/jsonld/test/processor_and_security_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Integration, DoS Quota, Stack-Safety & Secret-Redaction Canary Suite
*   **Rationale & Proposed Changes:** Test across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`:
    *   Sync vs. async parity across all 5 `JsonLdInput` and 4 `JsonLdContextInput` constructors (verifying `(JsonLdContextInput.json('{}') as Object) is! JsonLdInput`), `JsonLdCodec` (`jsonld.decode` / `jsonld.encode` -> `rdfc10` round-trip), `utf8.decoder.fuse(jsonld.decoder)` chunked streaming (including split surrogate pairs across `String` chunks and mid-stream `maxInputBytes` abort without double-charging), scalar Step 4.2 remote/inline property-scoped contexts, `'@id': null` embedded child-subject preservation, and explicit `@type: rdf:langString` / `rdf:dirLangString` omission in `toRdf`.
    *   `5,000`-level nested node and `@list` JSON-LD expansion, `toRdf`, and `JsonLdEncoder(ordered: true)` stack safety (`O(1)` call stack), 32-level `.parsed` container and numeric-leaf diamond-DAG aborts (`maxExpandedNodes` / `maxInputBytes`), `16 MiB` `[{},{},...]` `@type: @json` container-ceiling abort (`maxExpandedNodes`), term-weighted `@propagate: false` scoped-context bomb abort (`maxContextEvaluations`), `1,000`-sibling remote-context fan-out abort (`maxRemoteContextLoads`), per-chain `"context overflow"` (`maxRemoteContexts`), `maxExpandedIriLength` prefix bomb abort, and pre-drop `#twf*` `maxQuads` abort.
    *   Uniform `allowJsonNoncharacters: false` vs. `true` and `\u0000`-heavy control-escaped `@type: @json` canonicalization across `expand`, `toRdf` (+ `RdfReasoner.rdfsFull().checkConsistency`), and `fromRdf`, confirming zero raw `JcsException` leaks.
    *   Secret-redaction canary suite verifying `e.source == null`, `e.cause == null` when a custom loader throws a third-party exception carrying a secret URL/buffer, and zero leakage of private JWK scalar values (`"PRIVATE_JWK_CANARY_441"`), RDF 1.2 literal values, basic-auth credentials (`user:secret_pass@` and RFC 6901 `/https:~1~1user:secret_pass@host~1prop`), scheme-less relative and absolute `?api_key=SECRET_TOKEN_992` query tokens, `#frag_secret`, or raw `Bidi_Control` characters across all four `JsonLdException` subtypes and `JsonLdWarning`.

##### 32. [`./packages/jsonld/test/tree_shaking_smoke_test.dart`](../../packages/jsonld/test/tree_shaking_smoke_test.dart) (Create)

*   **Type / Scope:** VM-Only (`@TestOn('vm')`) `dart compile js -O1` Web Bundle Dead-Code-Elimination Smoke Test
*   **Rationale & Proposed Changes:** Mirror [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart): compile minimal Dart programs importing `package:jsonld/jsonld.dart` with `dart compile js -O1 --packages=...` for (a) runtime-instantiated `final Converter<Dataset, String> encoder = keep ? JsonLdEncoder(preserveBlankNodeLabels: keep) : const JsonLdEncoder(ordered: true); encoder.convert(dataset)` (preventing `dart2js -O1` scalar replacement of a monomorphic `JsonLdEncoder(...).convert(dataset)` call site while asserting retention of `JsonLdEncoder` and `JsonLdProfileException`), (b) `fromRdf(dataset)` (asserting retention of `InMemoryDataset` and `JsonLdProfileException`), and (c) `jsonld.encode(dataset)` (asserting retention of `InMemoryDataset` and `JsonLdProfileException`), verifying across all three encode-only JS outputs the absence of `ContextProcessingStepper`, `ExpansionStepper`, `NodeMapGenerator`, `InMemoryDocumentLoader`, `JcsCanonicalizer`, and `JcsException`, paired with (d) a positive-control `JsonLdCodec(decoder: JsonLdDecoder(documentLoader: InMemoryDocumentLoader.fromJsonMap({'https://example.org/ctx': '{"@context":{"ex":"https://example.org/"}}'}).call, allowJsonNoncharacters: DateTime.now().millisecondsSinceEpoch < 0)).decode('{"@context":"https://example.org/ctx","ex:p":{"@value":{"a":1},"@type":"@json"}}')` compilation asserting retention of `ContextProcessingStepper`, `ExpansionStepper`, `NodeMapGenerator`, `InMemoryDocumentLoader`, and `JcsException` (`dart2js -O1` scalar-replaces `JcsCanonicalizer` into `JcsException`-throwing helpers).

#### Phase 5: W3C Conformance Code Generator, 4 Committed Offline Suites (`888` Tests), Example & Documentation
*Phase 5 Checkpoint: All commands in `### Verification Plan` below pass.*

##### 33. [`./packages/jsonld/tool/generate_w3c_jsonld_tests.dart`](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) (Create)

*   **Type / Scope:** W3C JSON-LD 1.1 Conformance Test Generator & `--check` Drift Verifier
*   **Rationale & Proposed Changes:** Model on [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart) (resolving `<workspace-root>/specs/json-ld-api-main/` relative to `Platform.script` via `File.fromUri(Platform.script).parent.parent.parent.parent`, exiting `0` in `--check` mode and failing with exit code `1` in generate mode when `<workspace-root>/specs/json-ld-api-main/` is absent, emitting the **W3C Software and Document License** header matching [LICENSE.md](../../specs/json-ld-api-main/LICENSE.md), and escaping Bidi/control code points in Dart string literals):
    *   Parse [expand-manifest.jsonld](../../specs/json-ld-api-main/tests/expand-manifest.jsonld), [toRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/toRdf-manifest.jsonld), [fromRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/fromRdf-manifest.jsonld), and [remote-doc-manifest.jsonld](../../specs/json-ld-api-main/tests/remote-doc-manifest.jsonld), filtering out `option.specVersion == 'json-ld-1.0'`, `option.processingMode == 'json-ld-1.0'`, `option.produceGeneralizedRdf == true`, and `option.processorFeature == 'HTML Script Extraction'`, and asserting exact active counts (`371` `expand`, `449` `toRdf`, `53` `fromRdf`, `15` `remote-doc` = `888` total).
    *   Disambiguate duplicate `"@id": "#t0133"` in [expand-manifest.jsonld](../../specs/json-ld-api-main/tests/expand-manifest.jsonld), support `jld:PositiveSyntaxTest` (`#tnt01`–`#tnt16`, where `entry['expect'] == null`) and cross-directory fixtures (`#ter56`), tolerate virtual/missing on-disk `entry['input']` paths when `option.redirectTo` (`remote-doc` `#t0005`–`#t0007`) or `jld:NegativeEvaluationTest` (`#t0008` `missing-in.jsonld`) is present, and include `.html` (`remote-doc#tla01` `la01-in.html`) alongside `.jsonld`/`.json`/`.jldt`/`.jldte`/`.nq`.
    *   Harvest existing on-disk fixtures using the three distinct W3C base-IRI rules: (1) resolve manifest-level `entry['input']`, optional `entry['expect']` (`entry['expect'] != null`), `option.expandContext` (`#t0077`, `#te077`), and `option.redirectTo` against `manifest.baseIri` (`https://w3c.github.io/json-ld-api/tests/`); (2) resolve `option.httpLink` `<href>` values (`String` or `List<Object?>` of strings) against `inputIri` (`manifest.baseIri.resolve(entry['input'])`) using non-throwing IRI resolution + `file.existsSync()` filtering; and (3) transitively harvest `@context` and `@import` strings inside `.jsonld`/`.json`/`.jldt` fixture files (skipping `.nq` and `.html`, and ignoring JSON parse errors on intentionally malformed/empty negative payloads such as `0004-in.jldte`) resolved against **that fixture file's own physical IRI** (ignoring inline `@base`) with non-throwing IRI resolution + `file.existsSync()` filtering under `manifest.baseIri` (skipping non-HTTP schemes such as `tag:` in `#ter04` and `@type: @json` literal subtrees in `#tjs21`), emitting one `List.sort(compareCodePoints)`-ordered `const Map<String, String> w3cJsonLdFixtures` table in [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart) plus the four suite files below.

##### 34. [`./packages/jsonld/test/w3c_jsonld_comparator.dart`](../../packages/jsonld/test/w3c_jsonld_comparator.dart) (Create)

*   **Type / Scope:** W3C JSON-LD Structural & Blank-Node-Isomorphic Test Comparator Helper
*   **Rationale & Proposed Changes:** Implement W3C `jsonLdEquals(Object? actual, Object? expected, {required bool ordered, bool allowBlankNodeBijection = false})` for `expand`, `fromRdf`, and `remote-doc` conformance assertions. Support numeric value equality (`num`), ASCII case-insensitive `@language` string comparison outside `@type: @json`, exact blank-node string comparison when `!allowBlankNodeBijection` (`expand#t0068`) vs. continuation-passing blank-node bijection backtracking (`bool Function() next` threaded across coupled unordered array permutations, ordered list elements, and map entry sequences, binding `"_:..."` strings strictly in `@id`, `@type`, and non-keyword property-key slots outside `@type: @json` and rolling back tentative forward/reverse bindings whenever `next()` returns `false`) when `allowBlankNodeBijection` (`fromRdf`), and order-independent array matching when `!ordered` except under `@list` and inside `{"@type": "@json", "@value": ...}` (where exact JSON array order and string casing apply).

##### 35. [`./packages/jsonld/test/w3c_fixtures.dart`](../../packages/jsonld/test/w3c_fixtures.dart) (Create)

*   **Type / Scope:** Generated Shared Offline W3C Fixture Table & Simulated `RemoteDocument` Loader Helper
*   **Rationale & Proposed Changes:** Generated by [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart): holds the code-point-sorted `const Map<String, String> w3cJsonLdFixtures` of all existing referenced `.jsonld`, `.json`, `.jldt`, `.jldte`, `.html`, and `.nq` W3C fixture payloads and builds per-test offline simulated loaders. Apply `option.contentType`, `option.redirectTo`, and `option.httpLink` **strictly when `url == inputIri`** (never on secondary `@context`, `@import`, redirect-target, or `rel="alternate"` target loads); default `contentType` by path extension otherwise (`.jsonld` -> `'application/ld+json'`, `.json` -> `'application/json'`, `.html` -> `'text/html'`, `.jldt`/`.jldte` -> `'application/octet-stream'`); update `RemoteDocument.documentUrl` to the resolved `option.redirectTo` target across `301`, `303` (required by `remote-doc#t0006` despite contradicting prose in W3C JSON-LD 1.1 API §9.4.1 `LoadDocumentCallback` Step 3), and `307` redirects; follow `httpLink` `rel="alternate"` (`type="application/ld+json"`) only when the current media type is non-JSON (`#tla01` vs. `#tla04`), delegating to the resolved `alternateIri` so `RemoteDocument.documentUrl` updates to `alternateIri` (W3C §9.4.1 Step 4); and throw `JsonLdProcessingException(code: JsonLdErrorCode.multipleContextLinkHeaders)` when `> 1` `rel="http://www.w3.org/ns/json-ld#context"` links appear on a non-`application/ld+json` JSON response (`#t0012`).

##### 36. [`./packages/jsonld/test/w3c_expand_test.dart`](../../packages/jsonld/test/w3c_expand_test.dart) (Create)

*   **Type / Scope:** Generated Multi-Runtime W3C JSON-LD 1.1 Expansion Conformance Suite (`371` Active Tests)
*   **Rationale & Proposed Changes:** Generated by [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart): executes all `371` active [expand-manifest.jsonld](../../specs/json-ld-api-main/tests/expand-manifest.jsonld) positive and negative evaluation tests across both synchronous `expand` and asynchronous `expandAsync` using `JsonLdInput.iri(inputIri)` (plus `JsonLdContextInput.iri(...)` for `option.expandContext`, passing `baseIri` only when `option.base` is set), parsing expected `*-out.jsonld` fixtures with Tier 0's [json_parser.dart](../../packages/jsonld/lib/src/json/json_parser.dart) (never `dart:convert` `jsonDecode`) and asserting `jsonLdEquals(..., ordered: option.ordered)` on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 37. [`./packages/jsonld/test/w3c_to_rdf_test.dart`](../../packages/jsonld/test/w3c_to_rdf_test.dart) (Create)

*   **Type / Scope:** Generated Multi-Runtime W3C JSON-LD 1.1 `toRdf` Conformance Suite (`449` Active Tests)
*   **Rationale & Proposed Changes:** Generated by [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart): executes all `449` active [toRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/toRdf-manifest.jsonld) positive evaluation (including `#tjs01`–`#tjs23`), positive syntax (`#tnt01`–`#tnt16`), and negative evaluation tests via `JsonLdInput.iri(inputIri)` and `JsonLdToRdfOptions` (`baseIri: option.base`, `expandContext: option.expandContext`, `rdfDirection: option.rdfDirection`) across `toRdf` and `toRdfAsync`, comparing expected `.nq` datasets via `nquads.decode` (`package:rdf_dart/nquads.dart`) + `areDatasetsIsomorphic` (`package:rdf_dart/isomorphism.dart`, printing `rdfc10.convert` diffs on RDF 1.1 isomorphism failure) on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 38. [`./packages/jsonld/test/w3c_from_rdf_test.dart`](../../packages/jsonld/test/w3c_from_rdf_test.dart) (Create)

*   **Type / Scope:** Generated Multi-Runtime W3C JSON-LD 1.1 `fromRdf` Conformance Suite (`53` Active Tests)
*   **Rationale & Proposed Changes:** Generated by [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart): decodes each `.nq` input with `nquads.decode`, runs `fromRdf` with `JsonLdFromRdfOptions` (`useNativeTypes: option.useNativeTypes`, `useRdfType: option.useRdfType`, `rdfDirection: option.rdfDirection`, `ordered: option.ordered`), parses expected `*-out.jsonld` fixtures and `JsonLdEncoder.convert` round-trip output with Tier 0's [json_parser.dart](../../packages/jsonld/lib/src/json/json_parser.dart) (never `dart:convert` `jsonDecode`), and asserts `jsonLdEquals(..., ordered: option.ordered, allowBlankNodeBijection: true)` or `expectErrorCode` across all `53` active [fromRdf-manifest.jsonld](../../specs/json-ld-api-main/tests/fromRdf-manifest.jsonld) tests on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 39. [`./packages/jsonld/test/w3c_remote_doc_test.dart`](../../packages/jsonld/test/w3c_remote_doc_test.dart) (Create)

*   **Type / Scope:** Generated Multi-Runtime W3C JSON-LD 1.1 `remote-doc` Conformance Suite (`15` Active Non-HTML-Extraction Tests)
*   **Rationale & Proposed Changes:** Generated by [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart): executes all `15` non-`HTML Script Extraction` entries (`#t0001`–`#t0012`, `#tla01`, `#tla03`, `#tla04`) in [remote-doc-manifest.jsonld](../../specs/json-ld-api-main/tests/remote-doc-manifest.jsonld) via `expandAsync(JsonLdInput.iri(...))` and `expand(JsonLdInput.iri(...))` against the simulated offline fixture loader (parsing expected `*-out.jsonld` fixtures via Tier 0's [json_parser.dart](../../packages/jsonld/lib/src/json/json_parser.dart)) across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 40. [`./packages/jsonld/example/jsonld_example.dart`](../../packages/jsonld/example/jsonld_example.dart) (Create)

*   **Type / Scope:** Runnable `pub.dev` Package Example
*   **Rationale & Proposed Changes:** Demonstrate offline context registration with `InMemoryDocumentLoader`, `JsonLdCodec(decoder: JsonLdDecoder(documentLoader: loader)).decode(...)` / `toRdf(..., documentLoader: loader)` -> `rdfc10.convert(dataset)` canonical Verifiable Credential N-Quads serialization, `expand` / `expandAsync` over `JsonLdInput`, `fromRdf` / `JsonLdEncoder` with `RdfDirectionMode.i18nDatatype`, `onWarning` silent-drop monitoring and fail-fast throwing, and exhaustive `switch (e)` error handling over `sealed class JsonLdException`.

##### 41. [`./packages/jsonld/README.md`](../../packages/jsonld/README.md) (Create)

*   **Type / Scope:** Package Documentation ([README.md](../../packages/jsonld/README.md))
*   **Rationale & Proposed Changes:** Document installation, JSON-LD 1.1 and RDF 1.1-only scope, `JsonLdCodec` (`jsonld.decode` / `jsonld.encode` Expanded JSON-LD output and `baseIri` / `onWarning` relative-IRI behavior), `JsonLdInput` / `JsonLdContextInput` usage, why wire JSON must not be piped through `dart:convert` `jsonDecode` into `.parsed`, offline-by-default `InMemoryDocumentLoader` and custom `AsyncDocumentLoader` integration, `allowJsonNoncharacters` (`jcsIJson` default vs. `jcs`), `JsonLdQuotas`, redacted `JsonLdException` handling, and encode-only web tree-shaking (`const JsonLdEncoder()`).

##### 42. [`./packages/jsonld/CHANGELOG.md`](../../packages/jsonld/CHANGELOG.md) (Create)

*   **Type / Scope:** Package Release History (`0.1.0`)
*   **Rationale & Proposed Changes:** Record Milestone 1 (`0.1.0`) deliverables: W3C JSON-LD 1.1 Context Processing, `expand`/`expandAsync`, `toRdf`/`toRdfAsync`, `fromRdf`, `JsonLdCodec`, offline-by-default `SyncDocumentLoader`/`AsyncDocumentLoader`/`InMemoryDocumentLoader`, frozen 49-code `JsonLdErrorCode` & 4-branch `sealed class JsonLdException`, two-tier DoS quotas, and `888` passing multi-runtime W3C JSON-LD 1.1 conformance tests.

##### 43. [`./README.md`](../../README.md) (Modify)

*   **Type / Scope:** Workspace Root Documentation
*   **Rationale & Proposed Changes:** Add `` [`package:jsonld`](./packages/jsonld/README.md) `` to the `## Packages` table, add `packages/jsonld` to the multi-runtime unit-test list and command block (`cd ../jsonld` + `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm`) in `## Development Commands`, and register `` * [`docs/designs/jsonld.md`](./docs/designs/jsonld.md) — Architecture and implementation specification for `package:jsonld` `0.1.0`. `` in `## Design Documents`.

### Verification Plan

*   **Workspace Dependency Resolution, Static Analysis & Formatting (from workspace root):**
    *   `dart pub get`
    *   `dart analyze --fatal-infos` (`0` errors, warnings, or infos)
    *   `dart format --output=none --set-exit-if-changed packages/jsonld`
*   **W3C Conformance Codegen Drift, API Documentation & Example Checks:**
    *   During Phase 5 authoring (when local `<workspace-root>/specs/json-ld-api-main/` is present in `0.1.0`, resolved via `Platform.script`; superseded in `0.3.0` by all-or-nothing dual-repository [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) + [`specs/json-ld-framing-main/`](../../specs/json-ld-framing-main/) validation per [jsonld_framing.md](./jsonld_framing.md#verification-plan)), generate the committed suites once via `(cd packages/jsonld && dart run tool/generate_w3c_jsonld_tests.dart)`, then verify `(cd packages/jsonld && dart run tool/generate_w3c_jsonld_tests.dart --check)` (`0` drift across all generated W3C suites; exits `0` when git-ignored `<workspace-root>/specs/` is absent in CI)
    *   `(cd packages/jsonld && dart doc --dry-run)` (`0` broken links or unresolved doc references)
    *   `(cd packages/jsonld && dart run example/jsonld_example.dart)`
*   **Multi-Runtime Conformance, Security & Tree-Shaking Test Suites (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`):**
    *   `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` — executes `@TestOn('vm')` `dart compile js -O1` tree-shaking on `vm:kernel` and all unit, security/quota, redaction-canary, and `888` generated W3C JSON-LD 1.1 conformance tests across all three compilation targets.
*   **Dependency Hygiene & Acyclic Tier-1A / Tier-0 Import Verification:**
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"]package:http/" packages/jsonld/lib/` (verifying zero `package:http` directives in [`packages/jsonld/lib/`](../../packages/jsonld/lib/) in `0.1.0`; superseded in `0.2.0` by `--exclude=http_loader.dart --exclude-dir=http` per [jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md#verification-plan))
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*((^|/)jsonld\.dart|context/|expand/|node_map/|to_rdf/|loader/|input\.dart|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/)" packages/jsonld/lib/src/from_rdf/ packages/jsonld/lib/src/codec/jsonld_encoder.dart packages/jsonld/lib/src/exception.dart packages/jsonld/lib/src/quotas.dart packages/jsonld/lib/src/collation/ packages/jsonld/lib/src/json/ packages/jsonld/lib/src/iri/` (verifying Tier 1A and Tier 0 have zero direct or transitive imports of [jsonld.dart](../../packages/jsonld/lib/jsonld.dart), Tier 1B, or `package:rfc8785`)

--------------------------------------------------------------------------------

*Drafted with EGM*
