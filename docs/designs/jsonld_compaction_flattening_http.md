# W3C JSON-LD 1.1 Compaction, Flattening & Opt-In HTTP Document Loader (`package:jsonld` `0.2.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-12-22

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies **Milestone 2** of `package:jsonld` (`0.2.0`). Subsequent `package:jsonld` `0.3.0` ([jsonld_framing.md](./jsonld_framing.md)) consolidated W3C JSON-LD 1.1 Framing (`frame` / `frameAsync`, `frameFromRdf` / `frameFromRdfAsync`, `JsonLdEmbed`, `JsonLdFrameOptions`, and `JsonLdFrameFromRdfOptions`) directly into [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) (`20` `export` directives, `54` public symbols, superseding the earlier `package:jsonld/framing.dart` reservation), added `LoadDocumentOptions.frameOptions` ([document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart)), three-state `ActiveContext.baseDisposition` dual-base tracking across [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart) and [context_stepper.dart](../../packages/jsonld/lib/src/context/context_stepper.dart), parameterized single-pass Frame Expansion (`ExpansionStepper(frameExpansion: true)` and `expandFrameWithMetadata*` in [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart)), in-compaction `@preserve` support / `runRawCompaction*` / dual-site `opaqueJsonContainers` in [compaction_stepper.dart](../../packages/jsonld/lib/src/compact/compaction_stepper.dart), six-profile + HTTP positive control web tree-shaking checks (`7` compiled JS tests in [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart)), and dual-repository W3C conformance generation across `7` suites (`1,250` active W3C JSON-LD 1.1 tests in [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart)).

Milestone 1 (`0.1.0`, [jsonld.md](./jsonld.md)) of `package:jsonld` ([packages/jsonld](../../packages/jsonld/)) delivered pure-Dart World Wide Web Consortium (W3C) JavaScript Object Notation for Linked Data (JSON-LD) 1.1 Context Processing, Expansion (`expand` / `expandAsync`), Resource Description Framework (RDF) 1.1 deserialization (`toRdf` / `toRdfAsync`), Expanded JSON-LD serialization (`fromRdf`, `JsonLdCodec`), and offline-by-default document loading (`SyncDocumentLoader`, `AsyncDocumentLoader`, `InMemoryDocumentLoader`). All `888` active `0.1.0` W3C JSON-LD 1.1 conformance tests pass across the Native Dart Virtual Machine (VM, `vm:kernel`), JavaScript (JS, `chrome:dart2js`), and WebAssembly (Wasm, `chrome:dart2wasm`). However, `0.1.0` emits only verbose Expanded JSON-LD arrays—where every property is a full Internationalized Resource Identifier (IRI) and every value is wrapped in an array of `{"@value": ...}` or `{"@id": ...}` maps—and leaves live Hypertext Transfer Protocol (HTTP) document retrieval to caller-written loaders.

Web APIs, W3C Verifiable Credential issuers, ActivityPub servers, and Schema.org publishers rarely exchange Expanded JSON-LD directly; they consume and publish **Compacted JSON-LD** (shortening full IRIs to human-readable property names, keyword aliases, and native scalars under a target `@context`) or **Flattened JSON-LD** (collecting all scattered properties of each graph node into a single flat node table with deterministic blank-node identifiers). At the same time, Linked Data clients operating beyond fixed offline context bundles need a standards-compliant HTTP document loader implementing W3C [JSON-LD 1.1 Processing Algorithms and API](https://www.w3.org/TR/json-ld11-api/) §9.4.1 (`LoadDocumentCallback`) and Internet Engineering Task Force (IETF) [RFC 8288](https://www.rfc-editor.org/rfc/rfc8288) `Link` header discovery without forcing `package:http` onto offline or encode-only consumers.

This document specifies Milestone 2 (`0.2.0`) of `package:jsonld` (`sdk: ^3.14.0`), adding W3C JSON-LD 1.1 Compaction, Flattening, expansion-free `Dataset` compaction, cross-runtime JSON-LD value serialization, `InMemoryDocumentLoader` fallback composition, and an opt-in `package:jsonld/http_loader.dart` transport barrel (`http: ^1.6.0`) with zero breaking changes to frozen `0.1.0` contracts. Local `../../specs/` links in this document reference git-ignored specification and W3C test-suite snapshots paired with canonical upstream URLs in [Additional Resources](#additional-resources).

### Impact, Cost, and Scope

*   **Objectives:** Add four capabilities to `package:jsonld` across Native Dart, JavaScript, and WebAssembly without breaking existing `0.1.0` callers:
    1. Convert verbose JSON-LD documents, nested node trees, or RDF 1.1 `Dataset` instances into compact JSON objects (`compact` / `compactAsync` and `compactFromRdf` / `compactFromRdfAsync`) and flat single-entry-per-node lists or objects (`flatten` / `flattenAsync` and `flattenCompacted` / `flattenCompactedAsync`).
    2. Serialize any in-memory JSON-LD value tree into cross-runtime-identical JSON text (`JsonLdValueEncoder` and `const jsonLdValueEncoder`).
    3. Provide non-throwing fallback chaining from bundled offline context catalogs to secondary loaders on `InMemoryDocumentLoader`.
    4. Ship an opt-in HTTP document loader (`package:jsonld/http_loader.dart`) that follows redirects, parses RFC 8288 `Link` context and alternate headers, enforces timeouts and byte caps, and blocks unsafe URLs by default while keeping `package:http` absent from `package:jsonld/jsonld.dart`.
*   **State of the Art and Current Limits:** `package:jsonld` `0.1.0` expands JSON-LD inputs and round-trips RDF 1.1 `Dataset` instances only as Expanded JSON-LD. Callers needing Compacted or Flattened JSON-LD cannot produce them with `package:jsonld` `0.1.0`. Callers passing `expand` or `fromRdf` maps to `dart:convert` `jsonEncode` hit recursive call-stack growth and cross-runtime float formatting mismatches (`1e20` serializes with a trailing `".0"` on VM/Wasm versus integer digits on JavaScript). Callers needing live HTTP context fetching must reimplement W3C `Accept` profiles, RFC 8288 `Link` header parsing, post-redirect `documentUrl` base tracking, streaming byte limits, and Server-Side Request Forgery (SSRF) guards by hand.
*   **New Approach:**
    1. *Four-tier acyclic internal module graph and `O(1)`-stack `CompactionStepper`:* Implement Compaction on an explicit heap-allocated frame stack (`CompactionStepper`) that delegates dynamic property-scoped and `@type`-scoped `@context` gates to `0.1.0`'s `ContextProcessingStepper`, keeping `CompactionStepper` independent of `ExpansionStepper` so web builds calling only `compactFromRdf` / `compactFromRdfAsync` (`Dataset -> fromRdfInternal -> CompactionStepper`) dead-code-eliminate Expansion, Flattening, `toRdf`, and `package:rfc8785`.
    2. *External reference-identity `InverseContext` memoization and compact-IRI prefix table:* Keep `ActiveContext` an untouched `const` class in [`lib/src/context/`](../../packages/jsonld/lib/src/context/) (preserving `expand`/`toRdf`-only web dead-code elimination of Compaction) while caching `InverseContext` per compaction call by `ActiveContext.terms` map reference identity plus default language and base direction, and pre-filtering `prefixFlag` terms inside [`lib/src/compact/`](../../packages/jsonld/lib/src/compact/).
    3. *Strongly typed Dart APIs and total `JsonLdValueEncoder`:* Split W3C's polymorphic `flatten` into `flatten` / `flattenAsync` (`List<Map<String, Object?>>`) and `flattenCompacted` / `flattenCompactedAsync` (`Map<String, Object?>`, preserving post-redirect `RemoteDocument.documentUrl` without double-expansion), provide symmetric `compactFromRdf` / `compactFromRdfAsync` (`Map<String, Object?>`) for `Dataset` compaction up to `1,000,000` quads, and expose Tier 0 `const JsonLdValueEncoder({this.indent})` (unconditional cycle and JSON domain validation, RFC 8259 whitespace-validated `indent`, and buffer-free pre-flight external-sink validation).
    4. *Credential-free, opt-in `package:jsonld/http_loader.dart`:* Isolate `http: ^1.6.0` inside [http_loader.dart](../../packages/jsonld/lib/http_loader.dart) and [`lib/src/http/`](../../packages/jsonld/lib/src/http/) and omit ambient custom credential headers so multi-origin Hop 0 (the initial unredirected HTTP request of a loader call) `@context` fetches never leak secrets or trigger browser Cross-Origin Resource Sharing (CORS) preflights. Handle manual hop-by-hop redirects alongside `BaseResponseWithUrl` post-redirect validation across VM, JS, and Wasm, translate data-driven `Iri.toUri()` `UnsupportedError` failures into redacted `JsonLdProcessingException` instances, and block insecure HTTP and private-network IPv4/IPv6/percent-encoded/octal/numeric-host literals by default.
*   **Audience and Impact:**
    1. *Verifiable Credential issuers, ActivityPub services, and Linked Data APIs:* Produce compact, deterministic JSON-LD documents and flat `@graph` payloads in Dart across server, Flutter mobile/desktop, and browser/Wasm runtimes with zero `Object` return casts.
    2. *RDF 1.1 `Dataset` pipelines (`package:rdf_dart`, `package:sparql`, `package:oxigraph`):* Compact `Dataset` instances across synchronous and asynchronous loaders via `compactFromRdf` / `compactFromRdfAsync` composed with `jsonLdValueEncoder`, while encode-only apps calling `fromRdf`, `const JsonLdEncoder()`, or `jsonld.encode(dataset)` retain `0.1.0`'s context-free web bundle footprint.
    3. *Milestone 3 (`0.3.0` JSON-LD 1.1 Framing):* `package:jsonld/framing.dart` will build directly on `NodeMapGenerator`, expansion-free `CompactionStepper`, and `JsonLdValueEncoder`.
*   **Risks and Payoffs:** Principal engineering risks are W3C JSON-LD 1.1 specification errata across scoped-context rollback, `@base`/`@context` root assembly, IRI/value/container compaction, and HTTP `303` base tracking; a breaking `'@none_<dir>'` divergence in the local JSON-LD 1.2 Editor's Draft snapshot (§4.3 Step 2); SSRF host-encoding bypasses; and browser `window.fetch` redirect/CORS differences versus native `dart:io` sockets. Resolving these upfront raises automated multi-runtime conformance from `888` to `1,177` active W3C JSON-LD 1.1 tests (`+234` `compact`, `+55` `flatten`).
*   **Resource and Bundle Cost:** Adds one direct runtime dependency (`http: ^1.6.0`, already present in the workspace via `package:sparql`) reachable exclusively from `package:jsonld/http_loader.dart`; `0` new dependencies reachable from `package:jsonld/jsonld.dart`; `0` changes to `package:iri` `1.0.0` or `package:rfc8785` `1.0.0`; `O(1)` native call-stack usage across all algorithms; and zero `RemoteDocument.utf8` double-buffering on `16 MiB` HTTP responses.
*   **Timeline and Phased Roadmap:** Structured across five incremental buildable phases touching `36` files (`19` modified, `17` created): (1) Tier 0 `JsonLdValueEncoder`, lax W3C §6.2 IRI relativizer, and `0.1.0` internal budget/loader seams; (2) `InverseContext` + compact-IRI prefix table and expansion-free `CompactionStepper`; (3) top-level `compact*`, `compactFromRdf*`, `flatten*`, and `flattenCompacted*`; (4) opt-in `package:jsonld/http_loader.dart` (`HttpDocumentLoader` and RFC 8288 `Link` parser); and (5) W3C `compact`/`flatten` test generation (`1,177` total tests), four-profile `dart compile js -O1` tree-shaking verification, and documentation.
*   **Metrics and Exams:**
    *   *Mid-implementation exams:*
        *   Phase 1 passes `JsonLdValueEncoder` totality, validated `indent`, atomic zero-character external-sink failure, and round-trip-verified lax `../` IRI relativization unit tests across `vm`, `dart2js`, and `dart2wasm`.
        *   Phase 2 passes standalone `InverseContext`, Term Selection, and `CompactionStepper` unit tests (`>= 5,000`-depth stack safety and `ActiveContext.terms` reference-identity cache hits).
        *   Phase 3 passes `compact*`, `compactFromRdf*`, `flatten*`, and `flattenCompacted*` unit tests.
        *   Phase 4 passes `HttpDocumentLoader` tests (`MockClient` + custom `BaseResponseWithUrl` `http.BaseClient` across VM/JS/Wasm, plus loopback `dart:io` `HttpServer` on VM) covering redirects, RFC 8288 `Link` headers, non-JSON `2xx` pre-stream rejection, SSRF host/IP blocks, Internationalized Domain Name (IDN) `Iri.toUri()` error translation, deadlines, and `maxResponseBytes` streaming aborts.
    *   *Final exams:* `0` issues under workspace `dart analyze --fatal-infos`, `0` drift under `dart run` of [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) `--check`, `100%` pass rate across all `1,177` active W3C JSON-LD 1.1 tests (`371` `expand`, `449` `toRdf`, `53` `fromRdf`, `15` `remote-doc`, `234` `compact`, `55` `flatten`) across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, and `100%` pass rate across all four `dart compile js -O1` dead-code-elimination profiles in [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart).

--------------------------------------------------------------------------------

## The Problem

Engineers building Linked Data APIs, Verifiable Credential issuers, and RDF storage pipelines on `package:jsonld` `0.1.0` hit six concrete limitations:

1. **No W3C JSON-LD 1.1 Compaction or Flattening Engine:**
    *   `expand` and `fromRdf` emit verbose Expanded JSON-LD arrays (`[{"@id": "...", "https://schema.org/name": [{"@value": "Alice"}]}]`), whereas REST APIs, Verifiable Credential Data Model payloads, and JSON document databases expect Compacted JSON-LD objects (`{"@context": ..., "id": "...", "name": "Alice"}`) or Flattened `@graph` tables where every node appears once under its subject identifier.
    *   W3C JSON-LD 1.1 Compaction (§4.3–4.4, §6.1–6.3) requires Term Selection to rank multi-dimensional `@container` (`@language`, `@index`, `@id`, `@type`, `@graph`, `@list`, `@set`), `@type`, `@language`, `@direction`, `@reverse`, and `@nest` mappings deterministically in Unicode code-point order, while Flattening (§7.1) merges cross-referenced node properties across `@default` and named graphs and detects `conflictingIndexes`.
2. **Dynamic Scoped Contexts Break Call-Stack Recursion and Per-Node Inverse Rebuilds:**
    *   During Compaction (§6.1 Step 6 property-scoped contexts and Step 11 `@type`-scoped contexts), compacting a node or value can trigger fresh `Context Processing` evaluations referencing uncached remote `@context` or `@import` IRIs. Recursive `Future` compaction overflows the native call stack on deeply nested trees, while duplicating sync and async engines risks behavioral drift.
    *   Rebuilding an `O(T)` `InverseContext` lookup trie on every node degrades homogeneous collections (`5,000` nodes × `500` terms) to `O(N * T)` work, while compact-IRI creation (§6.2 Step 7) scans all `T` term definitions on every unmatched IRI unless prefix-capable terms are pre-filtered.
3. **Polymorphic W3C `flatten`, `Dataset` Re-Ingestion Container-Quota Limits, and `dart:convert` Serialization Drift:**
    *   W3C Web Interface Definition Language (WebIDL) `flatten(input, context)` returns a JSON array when `context == null` and a JSON object when `context != null` (`flatten#t0044`), while `0.1.0` lacks an expansion-free compaction path for RDF 1.1 `Dataset` instances up to `defaultMaxQuads = 1,000,000` (piping `fromRdf(dataset)` back into `JsonLdInput.parsed` hits `defaultMaxExpandedNodes = 500,000` at `166,667` single-property quads and pulls `ExpansionStepper` into `Dataset`-only bundles).
    *   `0.1.0` exposes no public cross-runtime serializer for arbitrary JSON-LD value trees (`expand`, `fromRdf`, `compact`, `flatten`), and `dart:convert` `jsonEncode` recurses on the call stack while formatting integral binary64 floats in `[2^53, 10^21)` (such as `1e20`) inconsistently across VM/Wasm (`"100000000000000000000.0"`) and JavaScript (`"100000000000000000000"`).
4. **W3C JSON-LD 1.1 Specification Prose Errata, Local 1.2 Draft Snapshot Divergence, and `package:iri` Relativization Limits:**
    *   Published W3C JSON-LD 1.1 API text (carried over into the local JSON-LD 1.2 Editor's Draft snapshot [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html)) contains five errata categories where the official W3C JSON-LD 1.1 conformance test suite takes precedence:
        *   *(a) Scoped-context rollback ordering:* §6.1 Step 6 looks up `activeProperty` after Step 5 has already rolled back non-propagated parent `@type`-scoped contexts (`compact#tc013`, `compact#tc019`);
        *   *(b) Root `@context` omission and placement:* §9.1 `compact()` Step 9.3 omits empty-context/empty-output `@context` suppression (`compact#t0001`, `compact#t0003`, `compact#t0039`, `compact#t0040`, `compact#t0046`, `compact#t0051`) and first-key `@context` placement;
        *   *(c) `@base` preservation and IRI compaction defaults:* §9.1 `compact()` Step 8 and `flatten()` Step 6.1 overwrite inline `@base` defined in `context` (`compact#t0047`, `compact#t0076`, `compact#t0095`, `compact#t0107`, `compact#t0111`, `compact#tc015`), §6.2 Step 10 omits an explicit `compactToRelative` guard (`compact#tr002`), and §6.2's preamble contradicts the `IRI compacting` macro's `vocab: true` default;
        *   *(d) HTTP `303` base tracking:* §9.4.1 `LoadDocumentCallback` Step 3 excludes HTTP `303 See Other` from updating `RemoteDocument.documentUrl` (`remote-doc#t0006`);
        *   *(e) Value, `@index`, and container compaction edge cases:* §6.1–§6.3 underspecify `@type: @json` opaque map/null and outer `@type` compaction (`compact#tjs06`, `compact#tjs09`, `compact#tjs11`), scalar `@type` preservation on value objects under `!compactArrays` or `@type: {"@container": "@set"}`, key-based vs. property-valued `@index` absorption (`compact#t0030`, `compact#tpi02`, `compact#tpi04`, `compact#tpi06`), `@container: @type` remaining-value compaction (`compact#tm004`, `compact#tm006`), `{'@id': null}` maps from unrecognized keyword-like `@id` expansion (`expand#t0122`), `[@graph, @index]` `@none` aliasing, and `@reverse` container maps (`compact#t0036`, `compact#t0114`).
    *   In addition, the local JSON-LD 1.2 Editor's Draft HTML snapshot contains unexpanded ReSpec `data-include` definitions (`add value`, `simple graph object`) and introduces a breaking divergence in `InverseContext` §4.3 Step 2 that formats direction-only default language keys as `'@none_rtl'` instead of W3C JSON-LD 1.1's `'_rtl'`.
    *   Sibling `package:iri` `1.0.0`'s `Iri.tryRelativize` implements conservative child-only [RFC 3987](https://www.rfc-editor.org/rfc/rfc3987) shortening without `../` parent-directory traversal (`compact#t0045`, `compact#t0066`), non-slash self-IRI last-segment retention (`compact#t0076`), `"./"` prefixing for `"@"1*ALPHA` keyword-like relative paths (`compact#t0111`), or lax non-RFC-3987 `@base` strings.
5. **Live Multi-Origin HTTP Context Retrieval Hazards and Cross-Runtime Transport Pitfalls:**
    *   A JSON-LD document loader dereferences external third-party `@context` URLs across **multiple origins on Hop 0** within a single processor call, exposing server deployments to SSRF against cloud metadata (`169.254.169.254`, IPv6-mapped/NAT64/6to4/Teredo equivalents, percent-encoded or octal/numeric IPv4 hosts), loopback, private networks, slow-loris tarpits, and gzip bombs.
    *   Across VM, JS, and Wasm, `package:http` `1.6.0` loaders must also handle comma-bearing [RFC 8288](https://www.rfc-editor.org/rfc/rfc8288) `Link` headers without `headersSplitValues` corruption, `16 MiB` response payloads without `RemoteDocument.utf8` double-buffering, data-triggered `Iri.toUri()` `UnsupportedError` translations, and `BrowserClient` (`window.fetch`) differences (`followRedirects = false` aborting redirects, authority-only `response.url` slash normalization, and CORS-hidden `Content-Encoding` / `Link` headers).
6. **Preserving Offline Purity and Multi-Profile Web Dead-Code Elimination:**
    *   Exporting `HttpDocumentLoader` from `package:jsonld/jsonld.dart`, coupling `JsonLdEncoder` / `JsonLdCodec` to Compaction, linking `ActiveContext` to `InverseContext`, or coupling `CompactionStepper` to `ExpansionStepper` bloats web bundles for callers that only serialize `Dataset` instances (`fromRdf` / `JsonLdEncoder` / `compactFromRdf`) or run offline against `InMemoryDocumentLoader`.

--------------------------------------------------------------------------------

## Goals

*   **W3C JSON-LD 1.1 Compaction & Flattening Conformance (`1,177` Active Tests Across 3 Runtimes):**
    *   Implement W3C JSON-LD 1.1 Inverse Context Creation (§4.3), Term Selection (§4.4), Compaction (§6.1), IRI Compaction (§6.2, including round-trip-verified lax relative IRI compaction), Value Compaction (§6.3), and Flattening (§7.1, reusing `NodeMapGenerator` in [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart)).
    *   Pass all `234` active 1.1 tests in [compact-manifest.jsonld](../../specs/json-ld-api-main/tests/compact-manifest.jsonld) and all `55` active 1.1 tests in [flatten-manifest.jsonld](../../specs/json-ld-api-main/tests/flatten-manifest.jsonld) alongside all `888` existing `0.1.0` tests (`1,177` active W3C tests total) offline across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, generated by [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) and excluded from `pub.dev` archives via [.pubignore](../../packages/jsonld/.pubignore).
    *   Resolve all W3C JSON-LD 1.1 specification prose errata and the local 1.2 Draft `InverseContext` §4.3 Step 2 `'@none_<dir>'` divergence in favor of W3C JSON-LD 1.1 conformance test suite behavior.
*   **Strongly Typed Public Dart Surface & Zero `0.1.0` Breaking Changes (`package:jsonld/jsonld.dart`):**
    *   Preserve every `0.1.0` public contract unchanged (`JsonLdInput`, `JsonLdContextInput`, `RemoteDocument`, `JsonLdErrorCode`, `JsonLdQuotaKind`, `sealed class JsonLdException`, `JsonLdCodec.encoder` typed as `JsonLdEncoder`, and `package:iri` `1.0.0` / `package:rfc8785` `1.0.0`).
    *   Export four symmetric processor pairs returning strongly typed collections (`0` `Object` return casts): `compact` / `compactAsync` (`Map<String, Object?>`), `flatten` / `flattenAsync` (`List<Map<String, Object?>>`), `flattenCompacted` / `flattenCompactedAsync` (`Map<String, Object?>`, single-expansion with post-redirect `RemoteDocument.documentUrl` preservation), and expansion-free `compactFromRdf` / `compactFromRdfAsync` (`Map<String, Object?>`).
    *   Export Tier 0 `JsonLdValueEncoder` and `const jsonLdValueEncoder` (`const JsonLdValueEncoder({this.indent})`, total over all valid JSON-LD trees across VM, JS, and Wasm, with optional whitespace `indent` and atomic buffer-free external-sink validation), plus non-throwing `lookup`, `withSyncFallback`, and `withAsyncFallback` helpers on `InMemoryDocumentLoader`.
*   **`O(1)` Call-Stack Execution, Reference-Identity `InverseContext` Memoization, & Session Resource Accounting:**
    *   Run `CompactionStepper`, Flattening, and `JsonLdValueEncoder` in `O(1)` native call-stack space (verified on `>= 5,000`-deep inputs across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`) with `0` `Future` allocations on synchronous entry points.
    *   Memoize `InverseContext` per compaction call inside [`lib/src/compact/`](../../packages/jsonld/lib/src/compact/) by `ActiveContext.terms` reference identity and pre-filter compact-IRI prefix terms on `InverseContext`.
    *   Share `0.1.0`'s exact-keyed `SessionContextCache` (`(url, profile)`), `InputByteBudget`, and `ContextEvaluationBudget` cumulatively across stages of a single invocation under frozen `0.1.0` `JsonLdQuotaKind` variants while keeping structural tree container caps ingress-only.
*   **Opt-In Credential-Free `HttpDocumentLoader` (`package:jsonld/http_loader.dart`):**
    *   Add `http: ^1.6.0` to [packages/jsonld/pubspec.yaml](../../packages/jsonld/pubspec.yaml) isolated to `package:jsonld/http_loader.dart` (zero `package:http` imports reachable from `package:jsonld/jsonld.dart`), exporting `HttpDocumentLoader` with zero ambient credential headers.
    *   Support `#fragment`-bearing Linked Data `http`/`https` IRIs across manual `3xx` redirects, `BrowserClient` `BaseResponseWithUrl` redirects, and [RFC 8288](https://www.rfc-editor.org/rfc/rfc8288) `Link` (`#context` and `rel="alternate"`) discovery, rejecting non-JSON `2xx` responses lacking `rel="alternate"` before reading body streams.
    *   Block insecure HTTP and private/special-purpose IPv4, IPv6, percent-encoded, and octal/numeric `reg-name` hosts by default; enforce monotonic end-to-end deadlines and streaming byte caps without double-buffering `RemoteDocument` payloads; and propagate non-`Exception` `Error` instances (such as post-`close()` `StateError`) unwrapped through [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart).
*   **Four-Profile Web Dead-Code Elimination:**
    *   Verify via `dart compile js -O1` in [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) that Tier 1A encode-only builds, decode-only builds, `compactFromRdf*`-only builds, and offline `package:jsonld/jsonld.dart` processor builds each eliminate unused subsystems and `package:http`.

--------------------------------------------------------------------------------

## Non-Goals

*   **JSON-LD 1.0 Processing Mode & Unstandardized JSON-LD 1.2 Draft Features:** `specVersion: "json-ld-1.0"`, `processingMode: "json-ld-1.0"`, and unstandardized JSON-LD 1.2 Editor's Draft features remain excluded.
*   **Generalized RDF, Direct RDF 1.2 `fromRdf` Serialization, & HTML `<script>` Extraction:** Emitting blank-node predicates, serializing RDF 1.2 `TripleTerm` instances or `@lang--dir` literals in `fromRdf`, and extracting JSON-LD from HTML `<script type="application/ld+json">` elements remain out of scope.
*   **Milestone 3 (`0.3.0`) JSON-LD 1.1 Framing & `@preserve` Compaction:** Public Framing APIs (`package:jsonld/framing.dart`, `frame` / `frameAsync`, [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld)) and Framing-only `@preserve` handling inside package-private [`lib/src/compact/`](../../packages/jsonld/lib/src/compact/) (§6.1 Step 12.4 and §6.2 Step 4.2 value unwrapping) are deferred to `0.3.0`.
*   **Ambient Custom HTTP Request Headers, Built-In Loader Telemetry Types, & DNS-Level SSRF Hooks:** Static/ambient custom request headers on `HttpDocumentLoader`, frozen `HttpLoaderEventCallback` telemetry classes in `0.2.0` (callers wrap `http.BaseClient` or `AsyncDocumentLoader` directly), and DNS-resolution/socket-level SSRF interception inside `HttpDocumentLoader` are out of scope.
*   **Modifying Sibling Workspace Packages or Frozen `0.1.0` Contracts:** Modifying `package:iri` `1.0.0` or `package:rfc8785` `1.0.0`, or breaking any `0.1.0` `package:jsonld/jsonld.dart` public type, signature, or enum/sealed exhaustiveness contract, is out of scope.

--------------------------------------------------------------------------------

## Open Questions

*   None.

--------------------------------------------------------------------------------

## Critical User Journeys (CUJs)

### CUJ 1: Compacting Homogeneous Verifiable Credential Collections With Dynamic Scoped Contexts and Serializing Cross-Runtime JSON

*   **Given:** A Verifiable Credential service running on `vm:kernel`, `chrome:dart2js`, or `chrome:dart2wasm` holds an expanded or multi-context JSON-LD payload containing `5,000` `VerifiableCredential` nodes whose `@type`-scoped and property-scoped contexts define `500` protected terms, `@container: [@index, @set]`, `@type: @json` claims, and numeric values such as `1e20`.
*   **When:** The service calls `compact(JsonLdInput.utf8(payloadBytes), JsonLdContextInput.iri(vcV2ContextIri), documentLoader: bundledLoader.call)` (or `compactAsync` with an async loader) to obtain a `Map<String, Object?>`, mutates the returned map to attach a `proof` block, and serializes it via `jsonLdValueEncoder.convert(compacted)` (or `JsonLdValueEncoder(indent: '  ').encodeTo(compacted, sink)`).
*   **Then:**
    *   `CompactionStepper` executes in `O(1)` native call-stack space (`0` `Future` allocations on the sync path), reuses cached `InverseContext` instances whenever `ActiveContext.terms` map references and default language/direction match, preserves opaque `@type: @json` object keys without compacting them, and returns a detached mutable `Map<String, Object?>` without mutating cached context maps.
    *   `jsonLdValueEncoder` formats `1e20` identically as `100000000000000000000` across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, leaving `/` unescaped and rejecting invalid `indent` strings (`ArgumentError`) or cyclic/out-of-domain mutations atomically with zero partial characters written to external sinks.

### CUJ 2: Flattening Multi-Graph JSON-LD Documents Into Uncompacted Node Lists and Post-Redirect Compacted `@graph` Maps

*   **Given:** A knowledge-graph indexer fetches a multi-graph JSON-LD document via `JsonLdInput.iri(shortUrl)` whose loader redirects (`303 See Other`) to `https://data.example.org/catalog/items.jsonld`, referencing cross-embedded blank nodes and relative IRIs.
*   **When:** The indexer calls `await flattenAsync(JsonLdInput.iri(shortUrl), documentLoader: loader)` for raw subject indexing and `await flattenCompactedAsync(JsonLdInput.iri(shortUrl), JsonLdContextInput.json(targetContextJson), options: const JsonLdCompactOptions(ordered: true), documentLoader: loader)` for API publication.
*   **Then:**
    *   `flattenAsync` returns a strongly typed `List<Map<String, Object?>>` with deterministic `_:b0`, `_:b1`, ... blank-node identifiers and merged node properties across `@default` and named graphs.
    *   `flattenCompactedAsync` expands once, flattens via `NodeMapGenerator`, resolves `targetContextJson` and relative IRI compaction against the post-redirect `https://data.example.org/catalog/items.jsonld` `documentUrl` (per W3C JSON-LD 1.1 API §9.1 `flatten()` Steps 3 and 6.1, while supporting compacted flattening options such as `compactArrays: false` in `flatten#t0044`), and returns a strongly typed `Map<String, Object?>` containing compacted `@context` and `@graph` entries in deterministic code-point key order.

### CUJ 3: Compacting RDF 1.1 Datasets Across Sync and Async Loaders With Tree-Shaken Web Bundles

*   **Given:** One browser web application (`chrome:dart2js` / `chrome:dart2wasm`) calls only `jsonld.encode(dataset)` (`const JsonLdEncoder()`), while a second application compacts a multi-graph RDF 1.1 `Dataset` (up to `1,000,000` quads, including `rdf:JSON` literals) using `compactFromRdf` or `await compactFromRdfAsync(dataset, JsonLdContextInput.iri(ctxUrl), options: const JsonLdCompactFromRdfOptions(useNativeTypes: true, ordered: true), documentLoader: loader)` and serializes the resulting map with `const JsonLdValueEncoder(indent: '  ').convert(compacted)`.
*   **When:** Both applications are compiled with `dart compile js -O1` and executed.
*   **Then:**
    *   `compactFromRdf` / `compactFromRdfAsync` converts the `Dataset` via `fromRdfInternal` (sharing one `InputByteBudget` across `rdf:JSON` literals and remote/inline `context`, and sorting subjects when `ordered: true`) and passes the expanded list directly to `CompactionStepper` without running `ExpansionStepper` or hitting the `166,667`-quad `maxExpandedNodes` limit on `JsonLdInput.parsed`.
    *   The `jsonld.encode(dataset)` bundle contains zero compiled symbols from Context Processing, Expansion, Compaction, Flattening, `toRdf`, `package:rfc8785`, or `package:http`; and the `compactFromRdf*` bundle contains zero compiled symbols from `ExpansionStepper`, `NodeMapGenerator`, `toRdf`, `package:rfc8785`, or `package:http`.

### CUJ 4: Loading Remote Contexts and `rel="alternate"` Documents Over `HttpDocumentLoader` With Pinned Catalog Fallback and SSRF Guards

*   **Given:** A server or browser application imports `package:jsonld/http_loader.dart`, creates `final httpLoader = HttpDocumentLoader()`, and composes `final loader = pinnedCatalog.withAsyncFallback(httpLoader.call)` so standard W3C contexts resolve offline in memory while unbundled HTTPS vocabularies resolve over HTTP.
*   **When:** `compactAsync` dereferences: (a) an HTML vocabulary URL returning `200 OK` `text/html` with `Link: <vocab.jsonld>; rel="alternate"; type="application/ld+json"` that `301`-redirects to `https://cdn.example.org/v2/vocab.jsonld#ns`; (b) a top-level `JsonLdInput.iri(...)` plain `application/json` payload carrying two `rel="http://www.w3.org/ns/json-ld#context"` `Link` headers; and (c) untrusted `@context` URLs targeting `https://[::ffff:169.254.169.254]/latest/meta-data`, `https://169.254.169.%32%35%34/ctx`, `https://0177.0.0.1/ctx`, `http://insecure.example/ctx`, or an unconvertible port IRI `https://example.org:99999/ctx?token=SECRET`.
*   **Then:**
    *   Pinned catalog hits return in memory with zero network calls; for (a), `HttpDocumentLoader` cancels the unconsumed `text/html` stream immediately, follows the `rel="alternate"` and `301` hops within the shared `maxRedirects = 8` budget and `15s` deadline, strips `#ns` on wire requests and `RemoteDocument.documentUrl`, and parses the final JSON-LD context without defensive `Uint8List` buffer copying.
    *   Case (b) cancels the body stream and fails with `JsonLdProcessingException(code: JsonLdErrorCode.multipleContextLinkHeaders, httpStatusCode: 200)`.
    *   All five URLs in (c) fail before issuing any outbound HTTP request as `JsonLdProcessingException(code: JsonLdErrorCode.loadingRemoteContextFailed)` with `?token=SECRET` stripped from every diagnostic field and zero uncaught `UnsupportedError` escapes.

### CUJ 5: Verifying `1,177` Active W3C JSON-LD 1.1 Conformance Tests Offline Across VM, JS, and Wasm

*   **Given:** A contributor or CI runner checks out `egm_rdf` with zero external network access (where generated `test/w3c_*.dart` suites and [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart) are committed to git, while [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) is an optional git-ignored local checkout used when regenerating fixtures or checking drift).
*   **When:** They run `dart run tool/generate_w3c_jsonld_tests.dart --check`, `dart analyze --fatal-infos`, and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` inside [`packages/jsonld`](../../packages/jsonld/).
*   **Then:**
    *   Codegen `--check` exits `0` (verifying zero drift against [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) when present, or exiting `0` with a skip notice when [`specs/`](../../specs/) is absent on a clean offline checkout).
    *   Static analysis reports `0` errors, warnings, or infos.
    *   All `1,177` committed W3C JSON-LD 1.1 tests (`expand`, `toRdf`, `fromRdf`, `remote-doc`, `compact`, and `flatten`, exercising both synchronous and asynchronous entry points) pass identically across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   [.pubignore](../../packages/jsonld/.pubignore) excludes all generated `test/w3c_*.dart` files from published package archives.

--------------------------------------------------------------------------------

## Technical Plan (Architecture)

### 1. Public Barrels, Four-Tier Acyclic Module Graph, and Public API Contracts

`package:jsonld` `0.2.0` exposes two disjoint public barrels while reserving `package:jsonld/framing.dart` for Milestone 3 (`0.3.0`):

1. **`package:jsonld/jsonld.dart`:** Exports all `0.1.0` symbols unchanged plus `compact` / `compactAsync`, `compactFromRdf` / `compactFromRdfAsync`, `flatten` / `flattenAsync`, `flattenCompacted` / `flattenCompactedAsync`, `JsonLdCompactOptions`, `JsonLdFlattenOptions`, `JsonLdCompactFromRdfOptions`, `JsonLdValueEncoder`, and `jsonLdValueEncoder` (plus non-throwing fallback composition methods on `InMemoryDocumentLoader`). Retains **zero** transitive imports of `package:http`.
2. **`package:jsonld/http_loader.dart`:** Exports only `HttpDocumentLoader` (using `@docImport` directives for Dartdoc cross-references without re-exporting [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) symbols, preventing namespace collisions and canonicalization warnings). `HttpDocumentLoader.call` accepts `0.1.0`'s `LoadDocumentOptions` (`profile`, `requestProfiles`, and `LoadDocumentOptions.contextOptions`, where `JsonLdProfiles.context` is `'http://www.w3.org/ns/json-ld#context'`); direct callers passing custom `LoadDocumentOptions` import it from `package:jsonld/jsonld.dart`.

Internally, [lib/src/](../../packages/jsonld/lib/src/) extends `0.1.0`'s three-tier graph into an acyclic **four-tier** Directed Acyclic Graph (DAG) so `dart compile js -O1` and `dart2wasm` eliminate unused subsystems across four distinct build profiles:

```mermaid
flowchart TD
    PubCore["package:jsonld/jsonld.dart (Core Public Barrel)"]
    PubHttp["package:jsonld/http_loader.dart (Opt-In HTTP Barrel)"]
    FutureFrame["package:jsonld/framing.dart (Reserved 0.3.0)"]
    Codec["codec/jsonld_codec.dart (const jsonld / JsonLdCodec)"]

    subgraph Tier2["Tier 2: Opt-In HTTP Transport (package:http Isolated)"]
        HttpLoader["http/http_document_loader.dart (HttpDocumentLoader)"]
        LinkParser["http/rfc8288_link_parser.dart (Stateful RFC 8288 Link Scanner)"]
        IpPolicy["http/http_url_policy.dart (HTTPS, #fragment Strip & Host/IPv4/IPv6 SSRF Classifier)"]
    end

    subgraph Tier1C["Tier 1C: Compaction & Flattening"]
        CompactRdf["compact/compact_from_rdf.dart (compactFromRdf / compactFromRdfAsync)"]
        CompactProc["compact/compact_processor.dart (compact / compactAsync)"]
        FlattenProc["flatten/flatten_processor.dart (flatten* / flattenCompacted*)"]
        CompactStep["compact/compaction_stepper.dart (O(1)-Stack CompactionStepper)"]
        InvCtx["compact/inverse_context.dart (InverseContext + Term Selection + Prefix Table)"]
        CompactOpt["compact/compact_options.dart (JsonLdCompactOptions / Flatten / CompactFromRdf)"]
    end

    subgraph Tier1B["Tier 1B: Context, Expansion, Node Map & toRdf"]
        Decoder["codec/jsonld_decoder.dart (JsonLdDecoder)"]
        ToRdf["to_rdf/to_rdf_processor.dart (toRdf / toRdfAsync + JcsCanonicalizer)"]
        NodeMap["node_map/node_map_generator.dart (NodeMapGenerator + BlankNodeIdIssuer)"]
        Expand["expand/expansion_stepper.dart (ExpansionStepper)"]
        Context["context/context_stepper.dart (ContextProcessingStepper + const ActiveContext)"]
        Loader["loader/document_loader.dart (RemoteDocument, InMemoryDocumentLoader, SessionContextCache)"]
        Input["input.dart (JsonLdInput, JsonLdContextInput, W3C Predicates & addJsonLdValue)"]
    end

    subgraph Tier1A["Tier 1A: Context-Free RDF Serialization"]
        Encoder["codec/jsonld_encoder.dart (JsonLdEncoder)"]
        FromRdf["from_rdf/from_rdf_processor.dart (fromRdf / fromRdfInternal)"]
    end

    subgraph Tier0["Tier 0: Local Leaf Foundation"]
        ValueEnc["codec/jsonld_value_encoder.dart (JsonLdValueEncoder)"]
        JsonParser["json/json_parser.dart (Encounter-Order RFC 8259 Parser + InputByteBudget)"]
        JsonWriter["json/json_writer.dart (O(1)-Stack ECMA-262 Writer + Validated Indent + SingleValueEncoderSink)"]
        ValueNorm["json/value_normalizer.dart (Untouched 0.1.0 Normalizer & Structural Sets)"]
        Collation["collation/code_point_order.dart (compareCodePoints)"]
        LaxIri["iri/lax_iri_resolver.dart (Lax RFC 3986 Resolver + W3C 6.2 Step 10 Relativizer)"]
        Quotas["quotas.dart (JsonLdQuotas, JsonLdWarning, JsonLdProfiles)"]
        Exceptions["exception.dart (Untouched 0.1.0 JsonLdErrorCode, JsonLdQuotaKind & JsonLdException)"]
    end

    HttpPkg["package:http (^1.6.0)"]
    Rfc8785["package:rfc8785 (^1.0.0)"]
    RdfDeps["package:rdf_dart + package:iri + package:xsd"]

    PubCore --> Codec
    PubCore --> Encoder
    PubCore --> FromRdf
    PubCore --> ValueEnc
    PubCore --> CompactRdf
    PubCore --> CompactProc
    PubCore --> FlattenProc
    PubCore --> CompactOpt
    PubCore --> Decoder
    PubCore --> ToRdf
    PubCore --> Expand
    PubCore --> Loader
    PubCore --> Input
    PubCore --> Quotas
    PubCore --> Exceptions

    PubHttp --> HttpLoader
    HttpLoader --> LinkParser
    HttpLoader --> IpPolicy
    HttpLoader --> Loader
    HttpLoader --> Tier0
    HttpLoader --> HttpPkg

    Codec --> Encoder
    Codec -.->|"computed decoder getter"| Decoder
    Encoder --> FromRdf
    Encoder --> JsonWriter
    ValueEnc --> JsonWriter

    CompactRdf --> FromRdf
    CompactRdf --> CompactStep
    CompactRdf --> CompactOpt
    CompactProc --> Expand
    CompactProc --> CompactStep
    CompactProc --> CompactOpt
    FlattenProc --> Expand
    FlattenProc --> NodeMap
    FlattenProc --> CompactStep
    FlattenProc --> CompactOpt
    CompactStep --> InvCtx
    CompactStep --> CompactOpt
    CompactStep --> Context
    CompactStep --> Input
    CompactStep --> Loader
    CompactStep --> LaxIri
    CompactStep --> ValueNorm
    CompactOpt --> Input
    CompactOpt --> Tier0
    InvCtx --> Context
    InvCtx --> Collation

    Decoder --> ToRdf
    ToRdf --> Expand
    ToRdf --> NodeMap
    ToRdf --> Rfc8785
    Expand --> Context
    Expand --> Input
    Context --> Loader
    Input --> Loader
    Input --> Tier0
    Loader --> Tier0
    FromRdf --> Tier0
    FromRdf --> RdfDeps
    Tier0 --> RdfDeps

    FutureFrame -.-> Expand
    FutureFrame -.-> NodeMap
    FutureFrame -.-> CompactStep
```

Four dead-code-elimination invariants follow directly from this import graph:

1. **Tier 1A Encode-Only Profile (`fromRdf`, `const JsonLdEncoder()`, `jsonld.encode(dataset)`, `const jsonLdValueEncoder`):** Retains zero symbols from `ContextProcessingStepper`, `ExpansionStepper`, `CompactionStepper`, `InverseContext`, `NodeMapGenerator`, `toRdf`, `package:rfc8785`, or `package:http`.
2. **Decode-Only Profile (`expand`, `toRdf`, `JsonLdDecoder`):** Retains zero symbols from `CompactionStepper`, `InverseContext`, `flatten` / `flattenCompacted`, `compactFromRdf`, or `package:http` because `ActiveContext` holds no compaction fields or imports.
3. **`compactFromRdf*`-Only Profile (`Dataset -> Compacted JSON-LD`):** Retains `fromRdfInternal`, `ContextProcessingStepper`, `InverseContext`, and `CompactionStepper` (across both sync and async loaders), while eliminating `ExpansionStepper`, `NodeMapGenerator`, `toRdf`, `package:rfc8785`, and `package:http`.
4. **Offline Processor Profile (`package:jsonld/jsonld.dart` with `compact` / `flatten`):** Eliminates `package:http` and `HttpDocumentLoader`.

#### Public API Signatures (`package:jsonld/jsonld.dart` Additions)

```dart
import 'dart:async';
import 'dart:convert';

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart';

/// Options for `compact`, `compactAsync`, `flattenCompacted`, and
/// `flattenCompactedAsync`.
final class JsonLdCompactOptions {
  /// Optional base IRI overriding the input document's `documentUrl` during
  /// expansion and serving as the fallback compaction base when the target
  /// context neither defines nor nullifies `@base`.
  final Iri? baseIri;

  /// Optional external context applied when expanding the input document
  /// (inline `@context` declarations layer on top; not used as the target
  /// compaction context or emitted in the output `@context`).
  final JsonLdContextInput? expandContext;

  /// Whether single-element arrays collapse to scalar/object values when not
  /// constrained by `@container: @list`, `@container: @set`, `@graph`, or `@set`
  /// (`true` by default per W3C JSON-LD 1.1 API §9.3).
  final bool compactArrays;

  /// Whether document/node IRIs compact relative to the active base IRI when
  /// no term or compact-IRI prefix matches (`true` by default).
  final bool compactToRelative;

  /// Whether map keys (and flattened node tables in `flattenCompacted`) are
  /// processed and emitted in Unicode scalar code-point order (`false` by
  /// default).
  final bool ordered;

  /// Whether `@type: @json` subtrees permit the 66 Unicode noncharacters
  /// (`false` by default, matching [JsonLdExpandOptions]).
  final bool allowJsonNoncharacters;

  /// Cumulative and ingress resource bounds.
  final JsonLdQuotas quotas;

  /// Optional callback notified on non-fatal W3C JSON-LD 1.1 keyword-like
  /// ignores or malformed language tags.
  final JsonLdWarningCallback? onWarning;

  const JsonLdCompactOptions({
    this.baseIri,
    this.expandContext,
    this.compactArrays = true,
    this.compactToRelative = true,
    this.ordered = false,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Options alias for uncompacted `flatten` and `flattenAsync` (identical fields
/// and defaults to [JsonLdExpandOptions]).
typedef JsonLdFlattenOptions = JsonLdExpandOptions;

/// Options for `compactFromRdf` and `compactFromRdfAsync`, combining
/// RDF-to-JSON-LD serialization settings (`JsonLdFromRdfOptions`) with
/// compaction settings.
final class JsonLdCompactFromRdfOptions {
  /// Optional fallback base IRI for compaction when the target context does not
  /// define or explicitly nullify `@base`.
  final Iri? baseIri;

  /// Whether single-element arrays collapse to scalar/object values (`true` by
  /// default per W3C JSON-LD 1.1 API §9.3).
  final bool compactArrays;

  /// Whether document/node IRIs compact relative to the active base IRI (`true`
  /// by default).
  final bool compactToRelative;

  /// Whether `xsd:boolean`, `xsd:integer`, and `xsd:double` literals serialize
  /// as native JSON scalars during `fromRdf` (`false` by default).
  final bool useNativeTypes;

  /// Whether `rdf:type` quads serialize as full IRI predicates rather than
  /// `@type` during `fromRdf` (`false` by default).
  final bool useRdfType;

  /// Whether `fromRdf` graph/subject ordering and compacted output map keys use
  /// Unicode scalar code-point order (`false` by default).
  final bool ordered;

  /// Optional W3C JSON-LD 1.1 RDF 1.1 base-direction decoding mode
  /// (`i18n-datatype` or `compound-literal`; `null` ignores base direction).
  final RdfDirectionMode? rdfDirection;

  /// Whether `rdf:JSON` literals permit the 66 Unicode noncharacters during
  /// `fromRdf` (`false` by default).
  final bool allowJsonNoncharacters;

  /// Whether `fromRdf` preserves valid, unclaimed `BlankNode.debugLabel`
  /// suffixes (`true` by default) rather than relabeling all blank nodes to
  /// encounter-order `_:b0`, `_:b1`, ... identifiers.
  final bool preserveBlankNodeLabels;

  /// Cumulative resource bounds across `fromRdf` and compaction.
  final JsonLdQuotas quotas;

  /// Optional callback notified on non-fatal W3C JSON-LD 1.1 context-processing
  /// warnings during compaction.
  final JsonLdWarningCallback? onWarning;

  const JsonLdCompactFromRdfOptions({
    this.baseIri,
    this.compactArrays = true,
    this.compactToRelative = true,
    this.useNativeTypes = false,
    this.useRdfType = false,
    this.ordered = false,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.preserveBlankNodeLabels = true,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Compacts [input] against [context] synchronously (`0` `Future` allocations),
/// returning a detached mutable JSON-LD object (`Map<String, Object?>`).
Map<String, Object?> compact(
  JsonLdInput input,
  JsonLdContextInput context, {
  JsonLdCompactOptions options = const JsonLdCompactOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
});

/// Compacts [input] against [context] asynchronously, returning a detached
/// mutable JSON-LD object (`Map<String, Object?>`).
Future<Map<String, Object?>> compactAsync(
  JsonLdInput input,
  JsonLdContextInput context, {
  JsonLdCompactOptions options = const JsonLdCompactOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
});

/// Flattens [input] synchronously into uncompacted W3C Flattened Expanded form
/// (`List<Map<String, Object?>>`, `0` `Future` allocations).
List<Map<String, Object?>> flatten(
  JsonLdInput input, {
  JsonLdFlattenOptions options = const JsonLdExpandOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
});

/// Flattens [input] asynchronously into uncompacted W3C Flattened Expanded form
/// (`List<Map<String, Object?>>`).
Future<List<Map<String, Object?>>> flattenAsync(
  JsonLdInput input, {
  JsonLdFlattenOptions options = const JsonLdExpandOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
});

/// Flattens [input] and compacts the flattened graph against [context] in one
/// synchronous pipeline (`0` `Future` allocations), preserving post-redirect
/// `RemoteDocument.documentUrl` and avoiding redundant re-expansion.
Map<String, Object?> flattenCompacted(
  JsonLdInput input,
  JsonLdContextInput context, {
  JsonLdCompactOptions options = const JsonLdCompactOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
});

/// Flattens [input] and compacts the flattened graph against [context]
/// asynchronously, preserving post-redirect `RemoteDocument.documentUrl` and
/// avoiding redundant re-expansion.
Future<Map<String, Object?>> flattenCompactedAsync(
  JsonLdInput input,
  JsonLdContextInput context, {
  JsonLdCompactOptions options = const JsonLdCompactOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
});

/// Serializes [dataset] via `fromRdf` and compacts the expanded graph against
/// [context] in one synchronous, expansion-free pipeline (`0` `Future`
/// allocations), returning a detached mutable JSON-LD object
/// (`Map<String, Object?>`).
Map<String, Object?> compactFromRdf(
  Dataset dataset,
  JsonLdContextInput context, {
  JsonLdCompactFromRdfOptions options = const JsonLdCompactFromRdfOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
});

/// Serializes [dataset] via `fromRdf` and compacts the expanded graph against
/// [context] asynchronously, supporting [AsyncDocumentLoader] (such as
/// `HttpDocumentLoader`) without linking `ExpansionStepper`.
Future<Map<String, Object?>> compactFromRdfAsync(
  Dataset dataset,
  JsonLdContextInput context, {
  JsonLdCompactFromRdfOptions options = const JsonLdCompactFromRdfOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
});

/// Default cross-runtime `O(1)`-stack JSON-LD value tree serializer.
const JsonLdValueEncoder jsonLdValueEncoder = JsonLdValueEncoder();

/// `O(1)`-stack RFC 8259 JSON serializer for in-memory JSON-LD trees
/// (`expand`, `fromRdf`, `compact`, `compactFromRdf`, `flatten`,
/// `flattenCompacted`) with ECMA-262 number formatting across VM, JS, and Wasm.
final class JsonLdValueEncoder extends Converter<Object?, String> {
  /// Optional per-level indentation string consisting only of RFC 8259
  /// whitespace code units (`0x20`, `0x09`, `0x0A`, `0x0D`); `null` emits
  /// compact single-line JSON, and `''` emits newline-separated lines with zero
  /// leading spaces.
  final String? indent;

  const JsonLdValueEncoder({this.indent});

  @override
  String convert(Object? input);

  /// Atomically validates [input] in `O(1)` stack space before writing the
  /// first character to [out].
  void encodeTo(Object? input, StringSink out);

  /// Starts a chunked conversion flushing `32,768`-code-unit surrogate-safe
  /// string batches to [sink].
  @override
  Sink<Object?> startChunkedConversion(Sink<String> sink);
}

/// Immutable in-memory registry of pre-bundled contexts and fixture documents
/// (existing `0.1.0` constructors and `call(...)` remain unchanged).
final class InMemoryDocumentLoader {
  // Existing 0.1.0 constructors (InMemoryDocumentLoader, .empty, .fromJsonMap)
  // and RemoteDocument call(Iri url, {LoadDocumentOptions options}) unchanged.

  /// Looks up [url] by exact [Iri] equality without `#fragment` stripping,
  /// returning `null` when unregistered (`#fragment`-suffixed URLs miss
  /// fragmentless pinned entries unless registered explicitly or normalized by
  /// a caller closure).
  RemoteDocument? lookup(Iri url);

  /// Returns a [SyncDocumentLoader] resolving registered [Iri] entries in
  /// memory and delegating to [fallback] only when [lookup] returns `null`.
  SyncDocumentLoader withSyncFallback(SyncDocumentLoader fallback);

  /// Returns an [AsyncDocumentLoader] resolving registered [Iri] entries in
  /// memory and delegating to [fallback] only when [lookup] returns `null`.
  AsyncDocumentLoader withAsyncFallback(AsyncDocumentLoader fallback);
}
```

#### Public API Signatures (`package:jsonld/http_loader.dart`)

```dart
import 'package:http/http.dart' as http;
import 'package:iri/iri.dart';
import 'package:jsonld/jsonld.dart';

/// W3C JSON-LD 1.1 §9.4.1 HTTP/HTTPS document loader isolated to
/// `package:jsonld/http_loader.dart` ([AsyncDocumentLoader]-compatible via
/// [call]).
final class HttpDocumentLoader {
  static const Duration defaultTimeout = Duration(seconds: 15);
  static const int defaultMaxResponseBytes = JsonLdQuotas.defaultMaxInputBytes;
  static const int defaultMaxRedirects = 8;

  /// Whether [close] closes the underlying `http.Client` (`true` by default
  /// when [HttpDocumentLoader] allocates its own client; `false` when
  /// `httpClient` is injected).
  final bool closeInnerClient;

  /// End-to-end deadline spanning all redirect/`alternate` hops and body
  /// streaming (`15s` default; `null` disables the deadline; values
  /// `<= Duration.zero` throw [RangeError] at construction).
  final Duration? timeout;

  /// Maximum decompressed bytes permitted for a single final JSON/JSON-LD
  /// response (`16 MiB` default; `null` disables the byte limit; values `<= 0`
  /// throw [RangeError] at construction).
  final int? maxResponseBytes;

  /// Maximum combined `3xx` redirect and RFC 8288 `rel="alternate"` hops per
  /// [call] (`8` default; values `< 0` throw [RangeError] at construction).
  final int maxRedirects;

  /// Whether `http://` URLs are permitted (`false` by default; `https -> http`
  /// redirect and `rel="alternate"` downgrades are always rejected even when
  /// `true`).
  final bool allowInsecureHttp;

  /// Whether loopback, RFC 1918 private, link-local, unique local (`fc00::/7`),
  /// Carrier-Grade Network Address Translation (CGNAT, `100.64.0.0/10`),
  /// special-purpose IPv4/IPv6, `localhost` / `*.localhost`,
  /// IPv4-mapped/NAT64/6to4/Teredo IPv6, and numeric/octal/hex IPv4 `reg-name`
  /// literals are permitted (`false` by default).
  ///
  /// Inspects URL hosts syntactically only (does not intercept DNS resolution).
  final bool allowPrivateNetworkLiterals;

  /// Optional custom outbound URL policy predicate evaluated on the initial
  /// request, every manual `3xx` redirect hop, post-fetch `BrowserClient`
  /// `BaseResponseWithUrl.url`, and every `rel="alternate"` target.
  final bool Function(Iri url)? allowUrl;

  /// Optional RFC 9110-validated `User-Agent` header (`null` by default so
  /// browser `window.fetch` calls remain CORS-safelisted).
  final String? userAgent;

  HttpDocumentLoader({
    http.Client? httpClient,
    bool? closeInnerClient,
    this.timeout = defaultTimeout,
    this.maxResponseBytes = defaultMaxResponseBytes,
    this.maxRedirects = defaultMaxRedirects,
    this.allowInsecureHttp = false,
    this.allowPrivateNetworkLiterals = false,
    this.allowUrl,
    this.userAgent,
  });

  /// Dereferences [url] under W3C JSON-LD 1.1 §9.4.1 rules.
  ///
  /// Throws [StateError] if invoked after [close].
  Future<RemoteDocument> call(
    Iri url, {
    LoadDocumentOptions options = const LoadDocumentOptions(),
  });

  /// Idempotently marks this loader closed and closes the inner `http.Client`
  /// when [closeInnerClient] is `true`.
  void close();
}
```

### 2. Tier 0 Extensions: Total `JsonLdValueEncoder` Over Valid JSON-LD Trees and Lax W3C §6.2 Relative IRI Compaction

*(Unqualified `#t...` conformance test IDs in Technical Plan §§2–4 refer to [compact-manifest.jsonld](../../specs/json-ld-api-main/tests/compact-manifest.jsonld).)*

#### Single-Pass vs. Buffer-Free Pre-Flight-Validated `JsonLdValueEncoder` ([jsonld_value_encoder.dart](../../packages/jsonld/lib/src/codec/jsonld_value_encoder.dart), [json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart))

`JsonLdValueEncoder` exposes [json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart) across all `0.1.0`–`0.3.0` JSON-LD value trees through one shared `O(1)`-stack traversal:

1. **Validation & Domain Rules:** At operation entry (`convert`, `encodeTo`, `startChunkedConversion`), `JsonLdValueEncoder` validates `indent` (non-null `indent` containing any code unit outside RFC 8259 whitespace `{0x20, 0x09, 0x0A, 0x0D}` throws `ArgumentError.value`). Every serialized caller tree is checked in `O(1)` native call-stack space for:
    *   Active-ancestor reference cycles (`Set<Object>.identity()`, rejecting cycles unconditionally while allowing shared non-cyclic DAG subtrees);
    *   `TypedData` and `ByteBuffer` rejection checked *before* `is List` (`Uint8List(0)` satisfies `is List` and `.isEmpty`, and fails with `JsonLdSyntaxException` rather than serializing as `[]` or an integer array);
    *   `Map` key domain and duplicate-key rejection (non-`String` keys or custom-equality `Map` instances yielding duplicate `String` keys fail with `JsonLdSyntaxException`);
    *   Cross-runtime scalar domain (`double` checked before `int`, rejecting `NaN`, `±Infinity`, 64-bit `int` outside `±(2^53 - 1)`, custom objects without calling `.toJson()`, and unpaired UTF-16 surrogates), formatting finite numbers via `formatEs6Number` (`-0.0 -> "0"`, `1e20 -> "100000000000000000000"`) and strings without escaping `/` as `\/`, throwing redacted `JsonLdSyntaxException` messages with zero raw scalar excerpts (matching `0.1.0` [value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart) and [json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart); callers needing strict whole-tree RFC 7493 Internet JSON (I-JSON) serialization use `jcsIJson` in `package:rfc8785`).
2. **One Unified Writer Loop for Owned Buffers, External Sinks, and `JsonLdEncoder`:**
    *   One `O(1)`-stack traversal in [json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart) accepting an optional `StringSink?` and an internal input-validation toggle serves single-pass `JsonLdValueEncoder.convert(Object? input)` (passing a local `StringBuffer`), buffer-free pre-flight validation on `encodeTo(Object? input, StringSink out)` and `startChunkedConversion(Sink<String> sink)` (passing `null` before emitting, guaranteeing zero partial output on external sinks), and `0.1.0`'s `JsonLdEncoder` (skipping per-container cycle and duplicate-key sets over freshly constructed acyclic `fromRdf` output).
    *   `startChunkedConversion` reuses a generic Tier 0 `SingleValueEncoderSink<T>` over `32,768`-unit surrogate-safe `BatchingStringSink` (also shared by `0.1.0`'s [jsonld_encoder.dart](../../packages/jsonld/lib/src/codec/jsonld_encoder.dart)).
3. **Zero-Per-Line-Allocation Indentation:** When `indent != null`, non-empty arrays and maps write `\n`, emit `indent` `currentDepth` times directly to `StringSink` when `indent.isNotEmpty` without allocating per-line `indent * depth` strings, write `": "` after object keys, and keep empty containers compact as `[]` and `{}`.

#### Lax W3C §6.2 Step 10 Relative IRI Compaction ([lax_iri_resolver.dart](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart))

Because `package:iri` `1.0.0`'s `Iri.tryRelativize` is restricted to conservative same-or-child-directory shortening on strict RFC 3987 IRIs, [lax_iri_resolver.dart](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart) adds pure Tier 0 `compactRelativeLaxIri(String? baseIri, String iri)` per W3C JSON-LD 1.1 §6.2 Step 10:

*   Return `iri` unchanged when `baseIri == null`, either `baseIri` or `iri` lacks an RFC 3986 scheme, schemes or authorities differ, `baseIri` has an authority while `iri` does not (or vice versa), `iri` has a non-empty non-`'/'`-rooted path against an authority base, or `iri`'s path contains raw `.` or `..` dot segments (which `0.1.0` preserves verbatim on scheme-qualified IRIs).
*   Strip `#fragment` from `baseIri` and invert RFC 3986 §5.2 without prematurely rewriting an authority-only empty `baseIri` path (`"https://example.org"`):
    *   First evaluate empty-path relative reference cases against raw `baseIri` `path`: when raw `(path, query)` are identical, return `'#${iri.fragment}'` if `iri` has a fragment, `''` if `iri` carries a `?query` or `iri`'s path is empty or ends with `'/'`, or the final path segment otherwise (`#t0076`); when raw `path` is identical and `iri` carries a differing `?query`, return `'?${iri.query}...'` (preserving `""` on `"https://example.org?q=1"` under RFC 3986 §5.2.2).
    *   For all remaining cases (`iri` dropping `baseIri`'s `?query` on an identical non-empty path, or differing paths), normalize an empty authority-bearing `baseIri` path `""` (`"https://example.org"`) to `"/"` and remove dot segments on `baseIri`'s path only: when normalized `path` matches and `baseIri` had `?query` that `iri` dropped, emit `'./'` (if `iri`'s path is empty or ends with `'/'`) or the final path segment; on differing paths, climb from `baseIri`'s directory to the longest common directory prefix via `'../'` (`#t0045`, `#t0066`, `#t0095`, `#t0107`—never emitting root-relative `'/...'` paths), or emit `'./'` when landing on `baseIri`'s own directory with `0` climbs and `0` remaining segments.
*   Prepend `'./'` whenever the candidate relative reference matches `hasKeywordForm` (`"@"1*ALPHA`, `#t0111` -> `"./@special"`), starts with `'/'` or `'//'` (such as an empty path segment immediately after the shared directory prefix), or contains `':'` before the first `'/'`, `'?'`, or `'#'`.
*   **Two-Layer Round-Trip Postcondition:** Tier 0 verifies `resolveLaxIri(baseIri, candidate) == iri` via `resolveLaxIri` (returning `iri` unchanged on mismatch). In Tier 1C (§6.2 Step 10), `CompactionStepper` further verifies `ActiveContext.expandIriSync` (`documentRelative: true, vocab: false`, without `onWarning` side effects) in [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart)—retrying `'./$candidate'` when a bare relative path collides with a keyword alias (`"id": "@id"`) or slash-bearing `@prefix: true` term, falling back to `iri` when expansion still differs (such as `?next=https://...` triggering §5.2 Step 6.2), and enforcing `checkExpandedIriLength` in [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart) on the returned string.

### 3. External `InverseContext` Creation, Term Selection, and Compact-IRI Prefix Table

#### W3C §4.3 `InverseContext` & §4.4 Term Selection ([inverse_context.dart](../../packages/jsonld/lib/src/compact/inverse_context.dart))

`InverseContext` maps `expandedVar -> containerKey -> typeOrLangKind ('@language' | '@type' | '@any') -> preferenceKey -> winningTerm`:

*   Sort `activeContext.terms.keys` once by `(a.length.compareTo(b.length), compareCodePoints(a, b))` so the first term inserted into any leaf slot wins W3C §4.3 tie-breaking (`putIfAbsent`), skipping decoupled terms whose `TermDefinition.iriMapping` in [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart) is `null` (§4.3 Step 3.1, `#t0003`, `#t0017`).
*   Normalize `containerKey` by joining sorted `TermDefinition.containerMapping` entries (`''` -> `'@none'`), normalize `defaultLanguage` to ASCII lowercase, and format the default language/direction key in both **§4.3 Step 2** and **§6.2 Step 4.1** per W3C JSON-LD 1.1 Recommendation rules as `'_rtl'`, `'en_rtl'`, `'en'`, or `'@none'` (concatenating lowercased `defaultLanguage`—or `''` when absent—with `'_${defaultBaseDirection.value}'` whenever `defaultBaseDirection != null`, avoiding the local JSON-LD 1.2 Editor's Draft §4.3 Step 2 bug that produces `'@none_rtl'`).
*   Populate `@reverse`, `@type` (`@id`, `@vocab`, `@json`, `@none`, or expanded datatype IRI), `@language` / `@direction` (`@null`, `@none`, `lang`, `_dir`, `lang_dir`, distinguishing explicit `null` from unset term mappings via `TriState.isSet` in [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart)), and `@any['@none']` slots in W3C §4.3 order, and execute W3C §4.4 Term Selection synchronously over `(varIri, containers, typeLanguage, preferredValues)`.

#### Reference-Identity `ActiveContext.terms` Memoization & Pre-Filtered Compact-IRI Prefix Table

1. **Reference-Identity `ActiveContext.terms` `InverseContext` Cache:** Owned per compaction invocation inside `CompactionStepper` (zero fields on `ActiveContext`, zero `Expando` usage). Because `0.1.0`'s `ContextProcessingStepper` in [context_stepper.dart](../../packages/jsonld/lib/src/context/context_stepper.dart) reuses the exact `ActiveContext.terms` `Map<String, TermDefinition>` reference whenever zero term definitions change, keying the per-call cache by `(activeContext.terms [reference identity], normalizedDefaultLanguage, activeContext.defaultBaseDirection)` achieves `O(1)` hits across `@base`, `@vocab`, `previousContext`, and empty `"@context": {}` (`#tc028`). Each cache miss debits `ContextEvaluationBudget.debitEvaluation` in [context_stepper.dart](../../packages/jsonld/lib/src/context/context_stepper.dart) (`1 + (terms.length >> 6)` credits).
2. **Pre-Filtered Compact-IRI Prefix Table:** During `InverseContext` construction, store a flat pre-filtered list of `(term, iriMapping)` pairs where `prefixFlag == true && iriMapping != null` alongside a `Set<String> prefixTerms` of those term names. Used across **all** W3C §6.2 Steps 7–9 calls (both `vocab: true` when Term Selection and `@vocab` do not return a match, and `vocab: false`): Step 7 selects the winning `term:suffix` by `(candidate.length, compareCodePoints)` subject to Step 7.3's term-collision check (`#t0115` vs. `#t0020`), and Step 9 checks `prefixTerms` in `O(1)` for `JsonLdErrorCode.iriConfusedWithPrefix`.

### 4. `O(1)`-Stack `CompactionStepper`, Flattening, `compactFromRdf`, and W3C 1.1 Prose Errata

#### `CompactionStepper` Contract ([compaction_stepper.dart](../../packages/jsonld/lib/src/compact/compaction_stepper.dart))

`CompactionStepper` runs W3C §6.1 Compaction, §6.2 IRI Compaction, §6.3 Value Compaction, and §9.1 `compact()` root assembly on an explicit heap stack with zero imports of `ExpansionStepper`, `NodeMapGenerator`, `toRdf`, or `package:rfc8785`:

*   **Omission vs. JSON `null` Child Outcomes:** Distinguishes an omitted child item from a valid compacted JSON `null` result so `@type: @json` literals whose JSON value is `null` (`compact#tjs11` -> `{"e": null}`) are preserved while dropped items are omitted.
*   **Map Context Rollback & Two Async `ContextProcessingStepper` Suspension Gates:**
    1. *Pre-Step-5 `activeProperty` Capture, W3C §6.1 Step 5 `previousContext` Rollback, & Step 6 Property-Scoped `@context`:* At map entry, capture `activeProperty`'s term definition from the incoming pre-Step-5 `activeContext` (`#tc013`, `#tc019`); apply Step 5 `previousContext` rollback on maps lacking `'@value'` and not consisting solely of `{'@id': ...}` (`#tc009`, `#tc017`, `#tc023`, `#tc024`, `#tc027`); and evaluate any captured property-scoped `@context` onto the post-Step-5 `activeContext` (`overrideProtected: true`, `propagate: true` unless overridden locally, `#tc027`) before Step 7 Value Compaction and Step 8 `@container: @list`.
    2. *Post-Step-6 `typeScopedContext` Snapshot, W3C §6.1 Step 11.1 `@type`-Scoped Loop, & Step 12.2 `@type` Emission:* Snapshot `typeScopedContext = activeContext` **after Step 5 and Step 6** (immediately before Step 11, matching Expansion §5.1 Step 10 in [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart) and passing `#tc012`, `#tc014`, `#tc017`, `#tc018`). In Step 11, compact `@type` values against the current `activeContext` (`vocab: true`), sort compacted types via `compareCodePoints`, and evaluate each matching term definition in `typeScopedContext` carrying a local context via `ContextProcessingStepper` (`propagate: false`, `#tc009`, `#tc026`). In Step 12.2, compact emitted `@type` values against `typeScopedContext` (`vocab: true`), forcing `asArray = false` at Step 12.2.4 whenever `element.containsKey('@value')` so `!compactArrays` or `"@type": {"@container": "@set"}` (`#t0104`) never emits an illegal array `@type` on a value object.
*   **Five Heap-Frame Recursion Transitions & Shared Tier 1B W3C Structural Helpers:**
    *   Reuses shared W3C structural predicates (`isJsonLdValueObject`, `isJsonLdListObject`, `isJsonLdGraphObject`, `isJsonLdSimpleGraphObject`—a graph object lacking `'@id'`—and `isJsonLdNodeObject`) and `addJsonLdValue(target, key, value, {bool asArray = false})` promoted from [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart) into Tier 1B [input.dart](../../packages/jsonld/lib/src/input.dart). `addJsonLdValue` implements W3C `add value` with `allowDuplicate = true`: (1) when `asArray == true`, ensures `target[key]` is a `List<Object?>` (initializing `[]` when `!target.containsKey(key)` or wrapping a non-`List` value `[target[key]]` *before* iterating an empty `List` `value`); (2) when `value is List`, recursively adds each element with `asArray: false` (used everywhere except §6.1 Step 12.8.6 `@container: @list` direct assignment, `#tli01`–`#tli05`); and (3) for non-`List` `value`, checks **`target.containsKey(key)`** (not `target[key] != null`, preserving compacted `@type: @json` JSON `null` values `#tjs11`), appending to an existing `List<Object?>` or promoting an existing scalar/null to `[target[key], value]`.
    1. *Top-level & nested array compaction (§6.1 Step 3):* Collapses 1-element arrays only when `compactArrays == true`, `activeProperty != '@graph'`, `activeProperty != '@set'`, and `containerMapping` excludes `@list` and `@set`.
    2. *`@container: @list` compaction (§6.1 Step 8):* Compacts `element['@list']` items directly when `activeProperty`'s container includes `@list` (otherwise falling through to Step 12.8.7 `{'@list': ...}` map emission with `@index` preservation).
    3. *`@reverse` map compaction (§6.1 Step 12.3):* Compacts `element['@reverse']` properties (`reverse: true`), keeping `@index`/`@id`/`@type` container maps unwrapped as objects even when `@set` or `!compactArrays` is active (`#t0036`, `#t0114`) and omitting empty `@reverse` maps.
    4. *Property-value list compaction (§6.1 Step 12.8):* Routes items into `@nest` sub-maps (verifying `@nest` targets expand to `@nest`, else throwing `JsonLdErrorCode.invalidNestValue` `#ten01`), `@language` maps, `@index` maps (key-based and property-valued `#tpi01`–`#tpi06`), `@id` maps, `@type` maps, and `@graph` containers (`#t0080`–`#t0094`), skipping map-entry extraction when an item has already compacted to a `String` scalar (`#tm023`).
    5. *`@container: @type` single-`@id` re-compaction (§6.1 Step 12.8.9.8.4):* When `@container: @type` strips the matched `@type` and leaves a single `{'@id': expandedId}` entry (`#tm020`–`#tm023`), `CompactionStepper` pushes a child compaction frame for `{'@id': expandedId}` under `activeProperty` (re-entering Step 6 property-scoped context across sync and async execution).
*   **Cold-Path Diagnostics:** On compaction failures, `CompactionStepper` reconstructs `jsonPointer` along the **Expanded input** traversal stack via `buildProcessingExceptionFromRawPointer` in [exception.dart](../../packages/jsonld/lib/src/exception.dart), setting `offendingTerm` to the colliding prefix term name on `iriConfusedWithPrefix` and the invalid `@nest` target term on `invalidNestValue`.
*   **W3C JSON-LD 1.1 Specification Prose Errata Enforced:**
    *   *W3C §9.1 `compact()` Steps 7–8 `ActiveContext` `@base` Seeding & `compactToRelative` (`#t0047`, `#t0076`, `#t0095`, `#t0107`, `#t0111`, `#tc015`, `#tr001`, `#tr002`):* One shared root compaction driver unwraps `context` via [input.dart](../../packages/jsonld/lib/src/input.dart) and seeds Step 7's `ContextProcessingStepper` with `ActiveContext.initial(baseIri: options.baseIri, originalBaseIri: remoteDocumentUrl)` in [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart) (which internally sets `ActiveContext.baseIri` to `(options.baseIri ?? remoteDocumentUrl)?.value` and `originalBaseIri` to `remoteDocumentUrl ?? options.baseIri`) and `baseUrl: remoteDocumentUrl ?? options.baseIri`. This resolves relative `@base` (`{"@base": "sub/"}`), document-relative `@vocab` (`{"@vocab": "ns#"}`), explicit `{"@base": null}` nullification, and `[..., null]` resets identically to re-expansion without post-hoc `baseIri` clobbering, while §6.2 Step 10 relative IRI compaction runs only when `options.compactToRelative == true`.
    *   *W3C §6.2 `IRI compacting` `vocab: true` Default & Null-Safe `{'@id': null}` Handling (`expand#t0122`):* `compactIri` accepts `String?` (returning `null` on `null` per W3C §6.2 Step 1) and defaults `vocab: true` per W3C's `IRI compacting` algorithm-term macro (overriding the stale `vocab = false` preamble in local [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html) §6.2 and passing `vocab: false` only at `@id`-value sites: §6.1 Steps 12.1.1, 12.8.8.1.2 when `@id` is a `String`, 12.8.8.4.2 `@id` value, and §6.3 Step 6.1). Because `0.1.0` `ExpansionStepper` emits `{'@id': null}` on unrecognized `"@"1*ALPHA` `@id` values (`expand#t0122`), §6.3 Step 6 requires `value['@id'] is String`, §6.1 Step 12.1 keeps `compactedValue = null` when `expandedValue is! String`, and §6.1 Steps 12.8.8.1.2 / 12.8.8.4.2 treat `@id` as present only when `expandedItem['@id'] is String` (falling back to `compactIri('@none', vocab: true)` in Step 12.8.8.1.2).
    *   *Top-level `@graph` & first-key `@context` root assembly (W3C §9.1 `compact()` Steps 9.1–9.3):* Replace an empty root array `[]` with `{}`; wrap a non-empty root array in `{compactIri('@graph', vocab: true): array}`; and—**only when** the compacted root map is non-empty AND `unwrappedContext` is neither `null`, an empty `Map`, nor an empty `List` (`#t0001`, `#t0003`, `#t0039`, `#t0040`, `#t0046`, `#t0051`)—construct a fresh root map with `'@context': detachedUnwrappedContext` prepended as the **first** entry (`{'@context': detachedUnwrappedContext, ...compactedMap}`, deep-cloned without quota re-charging via `normalizeParsedJsonValue` in [value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart)), sorting the final root map's keys via `compareCodePoints` when `options.ordered == true`. When `context` was `JsonLdContextInput.iri(url)`, `unwrappedContext` is `url.value`.
    *   *Key-based `@index` absorption guard (§6.1 Step 12.5 & §6.3 Steps 6–10, `#t0030`) & `@type: @json` Value Compaction (§6.3 Step 7, `#tjs01`–`#tjs11`):* Define `absorbsKeyIndex = containerMapping.contains('@index') && termDef?.indexMapping == null`; omit `element['@index']` in §6.1 Step 12.5 and collapse values in §6.3 Steps 6, 7 (including §6.1 Step 7 `@type: @json` unwrapping), 9.1, and 10.1 **only when** `!value.containsKey('@index') || absorbsKeyIndex` (preserving node/value `@index` whenever `activeProperty` lacks `@container: @index` or uses property-valued `indexMapping != null`). When `value['@type'] == '@json'` and `activeProperty`'s `typeMapping == '@json'` (and `!value.containsKey('@index') || absorbsKeyIndex`), deep-clone `value['@value']` via `normalizeParsedJsonValue` in [value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart) and return it immediately without compacting opaque JSON object keys (`#tjs06`). When uncoerced (`typeMapping != '@json'` or `@index` is preserved, `#tjs08`, `#tjs09`), compact outer value-object keys (`@value`, `@type`, `@index`) **and** compact the outer `@type` value `'@json'` via `compactIri('@json', vocab: true)` while deep-cloning `value['@value']` untouched (`{"value": {"foo": "bar"}, "type": "json"}` in `#tjs09`).
    *   *Container-map `@none` aliasing (§6.1 Steps 12.8.8.1, 12.8.8.2, 12.8.9.9), property-valued `@index` key selection (§6.1 Step 12.8.9.6.1, `#t0114`), and remaining-value compaction (§6.1 Steps 12.8.9.6 & 12.8.9.8.2, `#tpi02`, `#tpi04`, `#tpi06`, `#tm004`, `#tm006`):* Compact fallback `'@none'` keys via `compactIri('@none', vocab: true)` across all `@index`/`@id`/`@type`/`[@graph, @index]` container maps. At Step 12.8.9.6.1 (property-valued `@container: @index` with `indexKey != '@index'`), compact `expandedIndexKey` against the compacted item's effective post-Step-6 / post-Step-11 `ActiveContext` passing `value: firstExpandedIndexValue` (the first item of `expandedItem[expandedIndexKey]`, if present) rather than W3C prose's outer `activeContext` and `value: null`, so `@type: @vocab`, `@type: @id`, and item-scoped index terms select the compacted key present in `compactedItem` (`#t0114`). Extract `mapKey` only when the first unwrapped element of `compactedItem[containerKey]` is a `String` (`#tpi06`); when extracted (and similarly when stripping the matched `@type` in Step 12.8.9.8.2), remove `containerKey` and re-insert any remaining elements governed by `containerKey`'s own `@set` / `!compactArrays` rule.

#### Flattening ([flatten_processor.dart](../../packages/jsonld/lib/src/flatten/flatten_processor.dart)) & Expansion-Free `compactFromRdf` ([compact_from_rdf.dart](../../packages/jsonld/lib/src/compact/compact_from_rdf.dart))

*   **Flattening (§7.1):** Invokes `0.1.0` expansion (`ordered: false`), runs `NodeMapGenerator(BlankNodeIdIssuer()).generate(expanded, documentUrl: (remoteDocumentUrl ?? options.baseIri)?.value)` (reusing [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart)), merges non-`@default` graphs into `defaultGraph[graphName]['@graph']`, omits `@id`-only stub nodes, and—when `options.ordered == true`—sorts graph names, node IDs, and nested non-`@json` node/value/`@list` maps in `compareCodePoints` order on an explicit `O(1)`-stack worklist.
*   **`flattenCompacted` / `flattenCompactedAsync`:** Runs the single-expansion + Flattening pass using shared `(InputByteBudget, SessionContextCache, ContextEvaluationBudget)` and passes the flattened `List<Map<String, Object?>>` plus `remoteDocumentUrl` into the shared compaction driver (satisfying W3C JSON-LD 1.1 API §9.1 `flatten()` Steps 3 and 6.1 and `flatten#t0044`).
*   **`compactFromRdf` / `compactFromRdfAsync`:** Allocates shared `(InputByteBudget, SessionContextCache, ContextEvaluationBudget)`, invokes package-internal `fromRdfInternal(dataset, options: ..., byteBudget: byteBudget)` (`ordered: options.ordered`), and passes the expanded list (`remoteDocumentUrl: null`) directly into the shared sync or async compaction driver with zero `ExpansionStepper` imports.

#### Cross-Stage Quota & Cache Accounting Under Frozen `0.1.0` `JsonLdQuotaKind`

| Resource / Quota | Scope Across `expand -> [flatten] -> compact` or `fromRdf -> compact` | Enforcement & `JsonLdException` Mapping |
| :--- | :--- | :--- |
| `SessionContextCache` & `maxRemoteContextLoads` | **Cumulative per invocation** (unmodified `0.1.0` exact `(url, profile)` key shared across stages) | Deduplicates shared remote contexts across input expansion, compaction `context` setup, and dynamic scoped contexts (`0` duplicate fetches) without shadowing distinct `#v1`/`#v2` offline catalog entries; misses exceeding limit throw `JsonLdQuotaException(maxRemoteContextLoads)`. |
| `InputByteBudget` (`maxInputBytes`) | **Cumulative per invocation** (`input`, `expandContext`, compaction `context`, all distinct `RemoteDocument` instances, and `fromRdfInternal` `rdf:JSON` literals) | Exceeding limit throws `JsonLdQuotaException(maxInputBytes)` (and per-response HTTP cap throws `JsonLdQuotaException(maxInputBytes)`). |
| `ContextEvaluationBudget` (`maxContextEvaluations`) | **Cumulative per invocation** (`ContextProcessingStepper` evaluations + `1 + (terms.length >> 6)` credits per distinct `InverseContext` build) | Exceeding limit throws `JsonLdQuotaException(maxContextEvaluations)`. |
| `maxRemoteContexts` | **Per inclusion chain** | Exceeding limit throws normative `JsonLdProcessingException(contextOverflow)`. |
| `maxExpandedIriLength` | **Every expanded, compacted, or relativized IRI** | Exceeding limit throws `JsonLdQuotaException(maxExpandedIriLength)`. |
| `maxQuads` | **`fromRdfInternal` input quad count** (in `compactFromRdf` / `compactFromRdfAsync`) | Exceeding limit throws `JsonLdQuotaException(maxQuads)`. |
| `maxNestingDepth` & `maxExpandedNodes` | **Ingress-only per input/context parse & `ExpansionStepper`** (matching `0.1.0` `NodeMapGenerator` and `toRdf`) | Enforced on raw JSON parses, `JsonLdInput.parsed` / context normalization, and `ExpansionStepper` output; neither Flattening nor Compaction re-rejects valid `0.1.0` `expand` or `1,000,000`-quad `fromRdf` trees. |

### 5. Opt-In Credential-Free `HttpDocumentLoader` and RFC 8288 `Link` Processing (`package:jsonld/http_loader.dart`)

The end-to-end request, redirect, RFC 8288 `Link` dispatch, and streaming budget pipeline for `HttpDocumentLoader.call` executes iteratively within a single shared deadline and hop budget:

```mermaid
flowchart LR
    Call["HttpDocumentLoader.call(url, options)"] --> Guard["Check Open State, Validate Host/IP Policy & Strip #fragment"]
    Guard --> Build["Build Abortable GET Request + RFC 9110 Accept (+ Optional User-Agent)"]
    Build --> Send["Send Request Under Shared Monotonic Deadline"]
    Send --> Mode{"301/302/303/307/308 + Location?"}
    Mode -->|"Yes"| Hop3xx["Cancel Stream, Debit Hop Budget & Validate Cycle, Downgrade & Policy"]
    Hop3xx --> Build
    Mode -->|"No"| WebCheck["If BaseResponseWithUrl Redirected: Debit Hop Budget & Validate Target"]
    WebCheck --> Headers["Require 2xx; Parse Content-Type & Stateful RFC 8288 Link Headers"]
    Headers --> IsJson{"JSON or +json Media Type?"}
    IsJson -->|"No"| Alt{"Matching rel='alternate' type='application/ld+json'?"}
    Alt -->|"Yes"| HopAlt["Cancel Stream, Debit Hop Budget & Validate Alternate Target"]
    HopAlt --> Build
    Alt -->|"No"| RejectCt["Cancel Stream & Throw loadingDocumentFailed (W3C 9.4.1 Step 6)"]
    IsJson -->|"Yes"| CtxLink["Enforce #context Link Rules (0/1 on Plain JSON; >1 -> multipleContextLinkHeaders)"]
    CtxLink --> Stream["Validate Content-Length & Stream Bounded Bytes Into Zero-Copy RemoteDocument"]
```

#### Outbound URL Security Policy & SSRF Host/IP Canonicalization ([http_url_policy.dart](../../packages/jsonld/lib/src/http/http_url_policy.dart))

1. **Scheme, Downgrade, & `userInfo` Guards:** Reject any `Iri` whose lowercased scheme is outside `{'https', if (allowInsecureHttp) 'http'}`, that downgrades from `'https'` to `'http'` across a redirect or `rel="alternate"` hop (even when `allowInsecureHttp == true`), whose `host` is missing or empty, or where `url.hasUserInfo` is `true` (`user:pass@` and empty `https://@example.org/` both rejected).
2. **`#fragment` Handling & Guarded `Iri -> Uri` Conversion:** Permit `#fragment` on input, `Location`, and `Link` IRIs, stripping `#fragment` via `stripIriFragment` in [http_url_policy.dart](../../packages/jsonld/lib/src/http/http_url_policy.dart) when forming wire `Uri` targets, `Set<Iri>` hop-cycle keys, and `RemoteDocument.documentUrl`. Reject `'%'` unconditionally in unbracketed `Iri.host` before calling `Iri.toUri()` (blocking percent-encoded bypasses such as `https://169.254.169.%32%35%34/` or `https://%6c%6f%63%61%6c%68%6f%73%74/`), and catch `UnsupportedError` (IDN hosts, `%25` IPv6 zone IDs, `IPvFuture`, ports `> 65535`), `ArgumentError`, and `FormatException` from `Iri -> Uri` conversions, translating each into redacted `JsonLdProcessingException(code: JsonLdErrorCode.loadingDocumentFailed)`.
3. **Private & Special-Purpose Host Classification (`allowPrivateNetworkLiterals == false`):**
    *   Lowercase unbracketed hosts, strip trailing `'.'` characters, and reject empty hosts (`https://./ctx`), `localhost`, and `*.localhost`.
    *   Require strict RFC 3986 `dec-octet` labels (no multi-digit label starting with `'0'`) before `Uri.parseIPv4Address` so octal hosts (`0177.0.0.1`, `012.0.0.1`) never parse as public decimal IPv4. Run the 32-bit IPv4 classifier when strict `dec-octet` parsing succeeds; otherwise, block any remaining host whose final dot-separated label begins with an ASCII digit or `0x`/`0X` prefix without decoding non-standard numeric IPv4 forms (blocking decimal `2130706433`, octal `0177.0.0.1`, hex `0x7f.1`, and shorthand `127.1`).
    *   Parse IPv6 literals via `Uri.parseIPv6Address` and unwrap embedded IPv4 addresses across IPv4-mapped (`::ffff:0:0/96`), Stateless IP/ICMP Translation (SIIT, `::ffff:0:0:0/96`), IPv4-compatible (`::/96` excluding `::` and `::1`), Well-Known NAT64 (`64:ff9b::/96`), 6to4 (`2002::/16`), and Teredo (`2001:0000::/32`, both server and XOR-obfuscated client IPv4 addresses) into the 32-bit IPv4 classifier.
    *   Block all non-globally-reachable Special-Purpose IPv4 ranges (`0.0.0.0/8`, `10.0.0.0/8`, `100.64.0.0/10`, `127.0.0.0/8`, `169.254.0.0/16`, `172.16.0.0/12`, `192.0.0.0/24`, `192.0.2.0/24`, `192.168.0.0/16`, `198.18.0.0/15`, `198.51.100.0/24`, `203.0.113.0/24`, `>= 224.0.0.0`) and IPv6 ranges (`::/128`, `::1/128`, `64:ff9b:1::/48` [blocking all RFC 8215 / RFC 6052 `/48`, `/56`, `/64`, and `/96` Local-Use NAT64 layouts], `100::/64`, `2001:2::/48`, `2001:db8::/32`, `fc00::/7`, `fe80::/10`, `ff00::/8`).
4. **Custom `allowUrl` Predicate:** Evaluate the optional `allowUrl` predicate on the fragment-stripped `Iri` after built-in checks, naming the blocking parameter (`allowInsecureHttp`, `allowPrivateNetworkLiterals`, or `allowUrl`) in `JsonLdProcessingException.message`.

#### RFC 9110 `Accept` Negotiation & Credential-Free Multi-Origin Headers

*   Merge `[if (options.profile != null) options.profile!, ...options.requestProfiles]` deduplicated in insertion order. Reject any empty `""` profile or profile containing code units outside visible ASCII `0x21..0x7E` or equal to `0x22` (`"`) or `0x5C` (`\`) inside `HttpDocumentLoader.call` with `JsonLdProcessingException(code: JsonLdErrorCode.loadingDocumentFailed)`. Emit `application/ld+json;profile="<p>"` entries followed by `application/ld+json;q=0.95, application/json;q=0.9, */*;q=0.1` (or `application/ld+json, application/json;q=0.9, */*;q=0.1` when no profiles are requested).
*   Attach `User-Agent: $userAgent` only when `userAgent != null` (validated at `HttpDocumentLoader` construction to be non-empty, free of leading or trailing `0x20`/`0x09` whitespace, and within RFC 9110 `field-content` bytes `0x09`, `0x20..0x7E`, throwing `ArgumentError.value` otherwise). Zero ambient credential headers exist to leak on Hop 0 or across cross-origin hops.

#### Unified Cross-Runtime Redirects & Stateful RFC 8288 `Link` Scanner ([http_document_loader.dart](../../packages/jsonld/lib/src/http/http_document_loader.dart), [rfc8288_link_parser.dart](../../packages/jsonld/lib/src/http/rfc8288_link_parser.dart))

*   **Case-Insensitive Response Header Lookup & `package:iri` RFC 3987 §3.2 URI-to-IRI Resolution:** Because `package:http` `1.6.0` stores `BaseResponse.headers` as a case-sensitive `Map<String, String>` on `Response`, `StreamedResponse`, `MockClient`, and custom `http.BaseClient` subclasses (and `package:jsonld` omits `package:http_parser`), all five inspected response headers (`location`, `content-type`, `link`, `content-length`, `content-encoding`) are matched via ASCII case-insensitive scanning over `response.headers.entries` rather than direct `response.headers['...']` indexing. Trimmed `3xx` `Location`, matched `rel="alternate"` / `#context` `Link` `<href>`, and RFC 8288 `anchor` strings parse via `package:iri`'s `IriReference.tryParseUriReference(trimmed) ?? IriReference.tryParse(trimmed)` and resolve via `currentUrl.resolve(ref)`, ensuring identical percent-encoded UTF-8 URI-to-IRI decoding across VM (`IOClient`), `MockClient`, and JS/Wasm (`BrowserClient`) without importing [lax_iri_resolver.dart](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart) into Tier 2.

1. **Manual `3xx` & `BaseResponseWithUrl` Redirects:** Enable native Fetch redirect following only on JS/Wasm (`dart.library.js_interop`) while remaining hop budget exists, keeping `followRedirects = false` on VM (`IOClient`) and `MockClient`:
    *   On `301`, `302`, `303`, `307`, or `308` with a non-empty `Location` header, cancel the unconsumed response stream without draining to EOF, debit the shared `maxRedirects` budget, parse and resolve `Location` against `currentUrl` (throwing `loadingDocumentFailed` if unparseable; `303` updates `documentUrl` per `remote-doc#t0006`), strip `#fragment` on the resolved `currentUrl`, verify no hop-cycle hit in the per-call `Set<Iri>` of visited fragment-stripped IRIs, no `https -> http` downgrade, and no URL policy violation occurred, and issue a new `GET` request.
    *   When `response is http.BaseResponseWithUrl` (`BrowserClient` on JS/Wasm and custom `BaseResponseWithUrl` `http.BaseClient` implementations across all runtimes, evaluated without gating on `request.followRedirects`): compare fragment-stripped `response.url` and the wire request `Uri` under Web Hypertext Application Technology Working Group (WHATWG) HTTP wire equivalence (normalizing dot segments via `.normalizePath()`, treating an empty authority path `https://schema.org` as wire-equivalent to `https://schema.org/`, and treating `'` as wire-equivalent to `%27` in `query`). When `response.url` is empty (ServiceWorker-synthesized response) or wire-equivalent, preserve `currentUrl` (`Iri`) verbatim without debiting `maxRedirects`. Otherwise debit `maxRedirects`, parse the redirected `Iri` (`%HH`-decoded via `Iri.tryParseUri` / `Iri.tryParse`), strip `#fragment`, validate `Set<Iri>` hop cycle, downgrade, and URL security policy (canceling the stream on violation), and update `currentUrl`.
    *   On non-`2xx` statuses, cancel the response stream immediately and throw `JsonLdProcessingException(code: JsonLdErrorCode.loadingDocumentFailed, httpStatusCode: response.statusCode, ...)`.
2. **Stateful RFC 8288 `Link` Grammar & W3C §9.4.1 Media-Type Dispatch:**
    *   Scan all ASCII case-insensitive `'link'` header entries (`<= 64 KiB` combined length and `<= 256` link values, else cancel stream + `loadingDocumentFailed`) following [RFC 8288](https://www.rfc-editor.org/rfc/rfc8288) §3 `#link-value` comma-delimited list grammar rather than Appendix B.2/B.3 verbatim (consuming `,` delimiters to avoid IETF RFC Errata 5768 truncation on comma-coalesced headers, skipping RFC 9110 empty comma elements, and skipping unrelated malformed `link-value` segments without throwing). Enforce RFC 8288 §3.3, §3.4.1, and Appendix B.2 first-parameter-wins for `rel`, `type`, and `anchor`, and ignore any `link-value` whose `anchor` fails to parse or whose fragment-stripped `currentUrl.resolve(anchorRef)` differs from `currentUrl` (supporting both Unicode IRIs and RFC 8288 §6 ASCII-encoded URIs under §3.2).
    *   *Non-JSON `2xx` responses (essence neither `application/ld+json`, `application/json`, nor `*/*+json`, including missing `Content-Type`):* If a `Link` entry has `SP`/`HTAB`-delimited `rel` containing ASCII case-insensitive `alternate` and `type` essence `application/ld+json` (`remote-doc#tla01`), cancel the response stream, debit `maxRedirects`, resolve `<href>` against `currentUrl` (throwing `loadingDocumentFailed` if unresolvable), strip `#fragment` on the new `currentUrl`, validate `Set<Iri>` hop cycle, downgrade, and URL policy, and restart with a new `GET` request. Otherwise cancel the stream and throw `loadingDocumentFailed` per W3C §9.4.1 Step 6 (`remote-doc#t0004`) before reading body bytes.
    *   *JSON `2xx` responses (never redirected via `rel="alternate"`, `remote-doc#tla03`, `remote-doc#tla04`):* On `application/json` or non-`ld+json` `*/*+json` (`remote-doc#t0010`, `remote-doc#t0011`, `remote-doc#t0012`), match `Link` entries whose `rel` contains ASCII case-insensitive `http://www.w3.org/ns/json-ld#context`: `> 1` matches cancel the stream and throw `JsonLdProcessingException(code: JsonLdErrorCode.multipleContextLinkHeaders, httpStatusCode: response.statusCode)`, while `1` match resolves `contextUrl` against `currentUrl` (throwing `loadingDocumentFailed` if unresolvable and preserving any `#fragment` on `RemoteDocument.contextUrl`). On `application/ld+json` (`remote-doc#t0009`), ignore `#context` `Link` headers.

#### Monotonic End-to-End Deadline, Streaming Byte Cap, Zero-Copy `RemoteDocument`, and Loader Error Remapping ([http_document_loader.dart](../../packages/jsonld/lib/src/http/http_document_loader.dart))

*   Enforce a single monotonic deadline across all hops and body streaming of one `call()` invocation via `http.AbortableRequest` and guarded stream-subscription cancellation (attaching an error-swallowing `onError` listener before canceling and catching `StateError` / cancel `Future` errors so synchronous `IOClient` `RequestAbortedException` deliveries never escape as unhandled `Zone` errors), passing `http.ClientException.message` (never `.uri` or `.toString()`) to `JsonLdProcessingException` for credential/query scrubbing via [exception.dart](../../packages/jsonld/lib/src/exception.dart).
*   Define a local multi-token `Content-Encoding` check over all ASCII case-insensitive `'content-encoding'` entries (returning `false` when absent, empty/OWS-only, or every comma-separated token is ASCII case-insensitive `'identity'`, and `true` on any non-`'identity'` token such as `'identity, gzip'`). Split comma-folded `'content-length'` entries and require matching leading-zero-normalized `1*DIGIT` values while clamping digit accumulation at `kMaxSafeJsonInt + 1` (`kMaxSafeJsonInt = 2^53 - 1` from [json_parser.dart](../../packages/jsonld/lib/src/json/json_parser.dart)) in **all** modes so 64-bit signed `int` never overflows: reject empty, non-digit, or conflicting segments with stream cancellation + `loadingDocumentFailed`; when `maxResponseBytes != null` and `Content-Encoding` is identity/absent, pre-reject clamped values `> maxResponseBytes` with stream cancellation + `JsonLdQuotaException(quota: JsonLdQuotaKind.maxInputBytes)` (and abort decompressed body streams mid-transfer with `JsonLdQuotaException(quota: JsonLdQuotaKind.maxInputBytes)`); otherwise reject clamped values `> kMaxSafeJsonInt` with stream cancellation + `loadingDocumentFailed`.
*   Verify exact post-stream `Content-Length` framing (`ownedBytes.length == contentLength`, rejecting both premature EOF `< contentLength` and excess bytes `> contentLength`) only on non-JS/Wasm runtimes when `Content-Encoding` is identity or absent (matching [http_transport_utils.dart](../../packages/sparql/lib/src/http/http_transport_utils.dart) in `package:sparql` so transparent `gzip`/`br` decompression and CORS-hidden `Content-Encoding` headers never trigger false framing errors), and wrap the owned `Uint8List` buffer in `RemoteDocument` without defensive-copy duplication via [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart).
*   `HttpDocumentLoader` throws `loadingDocumentFailed` (or `multipleContextLinkHeaders` / `JsonLdQuotaException`); [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart) and [context_stepper.dart](../../packages/jsonld/lib/src/context/context_stepper.dart) W3C §4.2 Step 21.3 remap remote-context and scoped-context failures to `loadingRemoteContextFailed` and `invalidScopedContext`, while narrowing loader catches from `on Object` to `on Exception` lets `Error` instances (such as post-`close()` `StateError`) propagate unwrapped.

--------------------------------------------------------------------------------

## Alternatives Considered

### Alternative A: Caching `InverseContext` Directly on `ActiveContext` or via Module-Global `Expando<InverseContext>`

*   **Pros:** Storing `InverseContext?` directly on `ActiveContext` or inside a module-global `Expando<InverseContext>` avoids passing a compaction-scoped memoization table through `CompactionStepper`.
*   **Cons:** Adding a mutable lazy field to `ActiveContext` breaks `const ActiveContext(...)` and imports `InverseContext` into [`lib/src/context/`](../../packages/jsonld/lib/src/context/), linking Compaction code into `expand`-only and `toRdf` / `JsonLdDecoder` web bundles. Indexing a Dart `Expando` with a canonicalized `const ActiveContext` instance throws `ArgumentError` at runtime on `vm:kernel` / `dart2wasm` and retains global isolate state. Furthermore, keying memoization on `ActiveContext` object identity misses across `@base`, `@vocab`, `previousContext`, and empty `"@context": {}` transitions (such as multi-thousand-node documents repeating `#tc028`'s empty scoped context) even when `ActiveContext.terms` is identical.
*   **Reason for Rejection:** Memoizing `InverseContext` per compaction call inside [`lib/src/compact/`](../../packages/jsonld/lib/src/compact/) by `(ActiveContext.terms [reference identity], normalizedDefaultLanguage, defaultBaseDirection)` preserves `const ActiveContext`, `expand`/`toRdf` tree-shaking, and `O(1)` reuse across non-term context transitions.

### Alternative B: Single Untyped `flatten(..., {JsonLdContextInput? context}) -> Object` Returning Either `List` or `Map`

*   **Pros:** Mirrors the single `JsonLdProcessor.flatten(input, optional context)` method signature in W3C JSON-LD 1.1 WebIDL.
*   **Cons:** Because uncompacted W3C `flatten` produces a JSON array (`List<Map<String, Object?>>`) whereas compacted `flatten` (`flatten#t0044`) produces a JSON object (`Map<String, Object?>`), a single Dart method must return `Object`, forcing unsafe runtime casts onto every caller. Conversely, omitting compacted flattening and asking callers to compose `compact(JsonLdInput.parsed(flatten(JsonLdInput.iri(url))), context)` runs `ExpansionStepper` twice, double-charges `maxInputBytes`, and loses the post-redirect `RemoteDocument.documentUrl` required by W3C JSON-LD 1.1 API §9.1 `flatten()` Steps 3 and 6.1.
*   **Reason for Rejection:** Splitting `flatten` / `flattenAsync` (`List<Map<String, Object?>>`) from `flattenCompacted` / `flattenCompactedAsync` (`Map<String, Object?>`) gives exact static return types while preserving post-redirect `RemoteDocument.documentUrl` in a single-expansion pipeline.

### Alternative C: Standalone `final class JsonLdFlattenOptions` Duplicating `JsonLdExpandOptions`

*   **Pros:** Gives uncompacted `flatten` / `flattenAsync` a distinct nominal class in IDE autocomplete.
*   **Cons:** Duplicates all six fields (`baseIri`, `expandContext`, `ordered`, `allowJsonNoncharacters`, `quotas`, `onWarning`) and defaults of `JsonLdExpandOptions` verbatim with zero distinct behavior, requiring redundant option-conversion boilerplate when delegating Step 4 expansion.
*   **Reason for Rejection:** `typedef JsonLdFlattenOptions = JsonLdExpandOptions;` preserves naming discoverability at zero class or allocation cost.

### Alternative D: Asking Callers to Use `dart:convert` `jsonEncode` or Adding `*ToJsonString` Variants to Every Processor Verb

*   **Pros:** Relying on `dart:convert` `jsonEncode` adds zero new public serializer classes; adding `compactToJson` / `flattenToJson` / `expandToJson` methods avoids a separate `Converter` call.
*   **Cons:** `dart:convert` `JsonEncoder` recurses on the native call stack (risking `StackOverflowError` on deep trees), accepts unpaired UTF-16 surrogates, and formats integral floats in `[2^53, 10^21)` such as `1e20` as `"100000000000000000000.0"` on VM/Wasm versus `"100000000000000000000"` on JavaScript. Conversely, adding `*ToJsonString` variants across sync and async processor methods doubles the top-level API surface without supporting chunked `Sink<String>` streaming.
*   **Reason for Rejection:** One Tier 0 `JsonLdValueEncoder` (`const jsonLdValueEncoder`) serializes all `0.1.0`–`0.3.0` JSON-LD value trees consistently across VM, JS, and Wasm with `convert`, `encodeTo`, and chunked `startChunkedConversion`.

### Alternative E: Attaching Output Container Caps or Whole-Tree Noncharacter Filters to `JsonLdValueEncoder`

*   **Pros:** Enforcing `maxDepth` / `maxContainers` caps or whole-tree RFC 7493 I-JSON noncharacter filtering on `JsonLdValueEncoder` mirrors ingress parser quotas on output serialization.
*   **Cons:** Any non-null container/depth cap or whole-tree noncharacter ban breaks serialization totality over valid `0.1.0` and `0.2.0` outputs (`allowJsonNoncharacters: false` restricts only `@type: @json` and `rdf:JSON` literals; a valid `511`-deep `@container: @list` / `@container: @graph` document expands to `2,045`–`2,556` raw levels; and a valid `1,000,000`-quad named-graph `Dataset` in `fromRdf` emits `5,000,001`–`10.59M` raw containers). Keeping no-op `allowNoncharacters`, `maxDepth`, and `maxContainers` fields on an output serializer diverges from `JsonLdEncoder` and sibling `package:rdf_dart` encoders, misapplies ingress `JsonLdQuotaKind.maxExpandedNodes` to compacted output maps, and duplicates `package:rfc8785`'s `jcsIJson` serializer for callers needing strict RFC 7493 I-JSON output.
*   **Reason for Rejection:** Keeping `const JsonLdValueEncoder({this.indent})` focused on unconditional active-ancestor cycle rejection, JSON value-domain validation, ECMA-262 number formatting, and validated indentation guarantees totality across all default and custom `JsonLdQuotas` without speculative output knobs.

### Alternative F: Synchronous `JsonLdCompactingEncoder` (`Converter<Dataset, String>`), Widening `JsonLdCodec.encoder`, or `compact*` Over `JsonLdInput.parsed(fromRdf(dataset))`

*   **Pros:** A `JsonLdCompactingEncoder extends Converter<Dataset, String>` mirrors `JsonLdEncoder` for sync string output; widening `JsonLdCodec.encoder` lets `JsonLdCodec` wrap a compacting encoder; and telling callers to compose `compact*` over `JsonLdInput.parsed(fromRdf(dataset))` avoids dedicated `Dataset` compaction functions.
*   **Cons:** Widening `JsonLdCodec.encoder`'s return type from `JsonLdEncoder` to `Converter<Dataset, String>` is a `0.1.0` static breaking change. A synchronous `Converter<Dataset, String>` (`JsonLdCompactingEncoder`) cannot accept `AsyncDocumentLoader` / `HttpDocumentLoader`, cannot return a `Map<String, Object?>` for post-compaction proof attachment, and duplicates `JsonLdValueEncoder.indent` / `Converter` surface. Meanwhile, composing `compact*` over `JsonLdInput.parsed(fromRdf(dataset))` routes already-expanded output through `normalizeParsedJsonValue(..., maxContainers: quotas.maxExpandedNodes /* 500,000 */, byteBudget: byteBudget)` and `ExpansionStepper`—aborting at `166,667` single-property quads (one-sixth of `defaultMaxQuads = 1,000,000`), charging synthetic `maxInputBytes` against expanded predicate IRIs, and linking `ExpansionStepper` into `Dataset`-only web bundles.
*   **Reason for Rejection:** Exposing expansion-free `compactFromRdf` and `compactFromRdfAsync` (`JsonLdCompactFromRdfOptions`) returning `Map<String, Object?>` and composing with `jsonLdValueEncoder` preserves `0.1.0` `JsonLdCodec.encoder` compatibility, supports both sync loaders and async `HttpDocumentLoader` up to `1,000,000` quads, and preserves Profile 3 dead-code elimination of `ExpansionStepper`.

### Alternative G: Ambient Custom Request `headers` or Frozen `HttpLoaderEventCallback` Telemetry Types on `HttpDocumentLoader`

*   **Pros:** Flat `defaultHeaders` and an `onEvent` telemetry hook mirror single-endpoint HTTP clients (`SparqlQueryHttpClient`) without requiring an injected `http.BaseClient` wrapper.
*   **Cons:** Unlike a single-endpoint SPARQL client, `HttpDocumentLoader` is a multi-origin dereferencer invoked across external third-party `@context` URLs on **Hop 0** within a single JSON-LD call. Attaching flat ambient `Authorization`, `Cookie`, or `X-Api-Key` headers leaks secrets on Hop 0 to third-party `@context` servers, triggers unsolicited browser CORS preflights against public context hosts (`w3.org`, `schema.org`), and forwards custom headers across cross-origin `3xx` redirects under browser `window.fetch`. Freezing an `HttpLoaderEvent` schema in `0.2.0` also locks public telemetry types when `AsyncDocumentLoader` is a 1-function typedef that callers can wrap directly for OpenTelemetry spans.
*   **Reason for Rejection:** Supporting optional `String? userAgent` only (`null` default) on `HttpDocumentLoader` and delegating origin-scoped authentication and telemetry spans to `http.BaseClient` / `AsyncDocumentLoader` wrappers eliminates Hop-0 credential leakage by construction while keeping `0.2.0`'s HTTP barrel surface minimal.

### Alternative H: Reusing `package:iri` `Iri.tryRelativize` for W3C §6.2 Step 10 Relative IRI Compaction

*   **Pros:** Reuses an existing workspace helper without adding relative IRI compaction logic inside `package:jsonld`.
*   **Cons:** `Iri.tryRelativize` in `package:iri` `1.0.0` implements Apache Jena's conservative same-or-child-directory shortening over strict RFC 3987 IRIs—it never emits `../` parent-directory segments (`#t0045`, `#t0066`, `#t0095`, `#t0107`), returns `""` instead of the final segment `"1"` when `iri == base` without a trailing `'/'` (`#t0076`), rejects `@base` values with `#fragment`, and rejects lax non-RFC-3987 `@base` strings. Modifying `package:iri` `1.0.0` would violate sibling package boundaries.
*   **Reason for Rejection:** Implementing round-trip-verified W3C JSON-LD 1.1 §6.2 Step 10 relative IRI compaction directly over lax IRI component spans in `package:jsonld` passes all W3C `compact` tests while leaving `package:iri` `1.0.0` untouched.

### Alternative I: Exporting `HttpDocumentLoader` from `package:jsonld/jsonld.dart` or Rejecting `#fragment` IRIs in `HttpDocumentLoader`

*   **Pros:** Single-barrel exports avoid a second `import 'package:jsonld/http_loader.dart';` line, and rejecting `#fragment` IRIs mirrors `package:sparql`'s endpoint URL validator.
*   **Cons:** Exporting `HttpDocumentLoader` from `package:jsonld/jsonld.dart` links `package:http` into the primary barrel's dependency closure for offline and bundled consumers; rejecting `#fragment` IRIs breaks standard Linked Data dereferencing and `303 See Other` redirects to fragment-bearing IRIs (`https://example.org/profile/card#me`).
*   **Reason for Rejection:** Isolating `HttpDocumentLoader` to `package:jsonld/http_loader.dart` keeps `package:jsonld/jsonld.dart` free of `package:http`, and stripping `#fragment` on wire requests, hop-cycle checks, and `RemoteDocument.documentUrl` supports Linked Data fragment IRIs across VM, JS, and Wasm.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Syntactic URL-Literal SSRF Filtering vs. DNS Rebinding on Multi-Tenant Backends:**
    *   *Risk:* Backend developers seeing `allowPrivateNetworkLiterals = false` on `HttpDocumentLoader` may assume complete SSRF immunity, whereas `package:http`'s cross-platform `http.Client` abstraction cannot inspect DNS answers (`127.0.0.1.nip.io`, internal split-horizon DNS names, or time-of-check/time-of-use DNS rebinding to `169.254.169.254`).
    *   *Mitigation:* Reject `%`-encoded unbracketed hosts, canonicalize and block all IPv4 (requiring strict `dec-octet` labels before `Uri.parseIPv4Address`), IPv6 (including `64:ff9b:1::/48` and IPv4-mapped/SIIT/compatible/Well-Known-NAT64/6to4/Teredo), trailing-dot `localhost.` / `.`, and decimal/octal/hex numeric IPv4 `reg-name` literals at every hop; document in `HttpDocumentLoader` Dartdoc and [packages/jsonld/README.md](../../packages/jsonld/README.md) that `allowPrivateNetworkLiterals` is a syntactic URL-host check only; and direct multi-tenant backend services to `InMemoryDocumentLoader` pinned catalogs, `allowUrl` host allowlists, or socket-level `dart:io` `HttpClient` / egress proxies.
*   **Browser `window.fetch` (`BrowserClient`) Platform Limits vs. Native `IOClient` Redirects:**
    *   *Risk:* On `chrome:dart2js` and `chrome:dart2wasm`, `BrowserClient` delegates redirects natively to WHATWG `window.fetch` (`redirect: 'follow'` while hop budget remains, `redirect: 'error'` when `maxRedirects == 0`). Consequently, the browser enforces Fetch's 20-redirect cap internally on `3xx` hops, executes intermediate `3xx` network fetches under browser CORS rules before Dart validates final `BaseResponseWithUrl.url`, normalizes authority-only request URLs (`https://schema.org` -> `https://schema.org/`) and percent-encodes Unicode IRIs on `response.url`, and hides cross-origin `Content-Encoding` and `Link` headers unless exposed via `Access-Control-Expose-Headers`.
    *   *Mitigation:* Omit ambient custom headers from `HttpDocumentLoader` (preventing cross-origin `window.fetch` header leakage), preserve `currentUrl` verbatim when `BaseResponseWithUrl.url` is empty or WHATWG-wire-equivalent to the request URL, debit the hop budget and re-validate URL policy when `BaseResponseWithUrl.url` differs, skip post-stream `Content-Length` exact-length comparisons on JS/Wasm, and document browser CORS/Fetch boundaries on `HttpDocumentLoader`.
*   **Data-Triggered `Iri.toUri()` `UnsupportedError` Escapes Under Narrowed `on Exception` Loader Catches:**
    *   *Risk:* Narrowing [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart) catches from `on Object` to `on Exception` (so post-`close()` `StateError` escapes unwrapped) would allow `Iri.toUri()`'s `UnsupportedError` (`Error`, not `Exception`) on valid RFC 3987 IDN hosts, `%25` IPv6 zone IDs, `IPvFuture`, or ports `> 65535` to bypass `on JsonLdException` handlers and `ContextProcessingStepper` W3C §4.2 Step 21.3 `invalidScopedContext` barriers.
    *   *Mitigation:* Wrap every `Iri -> Uri`, `Location`, and `Link` conversion inside `HttpDocumentLoader` to catch `UnsupportedError`, `ArgumentError`, and `FormatException` and translate them into redacted `JsonLdProcessingException(code: JsonLdErrorCode.loadingDocumentFailed)`.
*   **W3C Specification Prose Errata, Local 1.2 Draft `'@none_<dir>'` Bug, & Compaction Comparator Blind Spots:**
    *   *Risk:* Implementing W3C JSON-LD 1.1 specification prose verbatim fails official conformance tests on §6.1 Step 6 pre-rollback `activeProperty` lookup, empty `@context` omission, `compact()` Step 8 `@base` clobbering, §6.2 `vocab: true` default macro calls, and `303` redirects, while implementing the local 1.2 Draft HTML §4.3 Step 2 verbatim produces `'@none_rtl'` instead of `'_rtl'`. Additionally, structural comparison of compacted JSON maps alone misses element-order regressions inside `@context` arrays or aliased `@container: @list` terms when `ordered: false`.
    *   *Mitigation:* Enforce all W3C JSON-LD 1.1 conformance rules codified in Technical Plan [§3](#3-external-inversecontext-creation-term-selection-and-compact-iri-prefix-table), [§4](#4-o1-stack-compactionstepper-flattening-compactfromrdf-and-w3c-11-prose-errata), and [§5](#5-opt-in-credential-free-httpdocumentloader-and-rfc-8288-link-processing-packagejsonldhttp_loaderdart), preserve `@context` array ordering in [w3c_jsonld_comparator.dart](../../packages/jsonld/test/w3c_jsonld_comparator.dart), and emit secondary `jsonLdEquals(expand(actual, ...), expand(expected, ...), ordered: false)` assertions in [w3c_compact_test.dart](../../packages/jsonld/test/w3c_compact_test.dart) and [w3c_flatten_test.dart](../../packages/jsonld/test/w3c_flatten_test.dart).

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security, Denial-of-Service & Secret Redaction:**
    *   **`O(1)` Call-Stack & Memoized `InverseContext` Bounds:** `CompactionStepper`, Flattening, and `JsonLdValueEncoder` execute with `O(1)` native call-stack depth (verified at `>= 5,000` nesting depth across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`), while reference-identity `ActiveContext.terms` `InverseContext` memoization and pre-filtered compact-IRI prefix lists avoid redundant inverse-trie rebuilds and `O(T)` non-prefix scans.
    *   **Network & Quota Bounds:** `HttpDocumentLoader` defaults to HTTPS-only (`allowInsecureHttp = false`, always rejecting `https -> http` downgrades), blocks private/special-purpose IPv4, IPv6, percent-encoded, and octal/numeric `reg-name` literals (`allowPrivateNetworkLiterals = false`), enforces a single monotonic `15s` end-to-end deadline (`AbortableRequest` + active stream-subscription cancellation), caps combined `3xx` and `rel="alternate"` hops at `8`, rejects non-JSON `2xx` responses without `rel="alternate"` pre-stream, caps RFC 8288 `Link` headers at `64 KiB` / `256` entries, and aborts `> 16 MiB` responses pre-buffer via overflow-safe `Content-Length` checks and chunk-level streaming caps.
    *   **Zero Secret/Credential Exfiltration:** `HttpDocumentLoader` accepts zero ambient credential headers, reads `http.ClientException.message` (never unredacted `.uri`), and routes all diagnostics through `0.1.0`'s `?query`/`#fragment`/`//***@`/`Bidi_Control` redaction pipeline in [exception.dart](../../packages/jsonld/lib/src/exception.dart) with zero raw JSON scalar excerpts.
*   **Performance, Memory & Multi-Profile Web Bundle Footprint:**
    *   **Zero-`Future` Sync Path & Zero-Copy HTTP Buffers:** `compact`, `compactFromRdf`, `flatten`, `flattenCompacted`, and `JsonLdValueEncoder` allocate `0` `Future` objects on synchronous calls; `JsonLdValueEncoder.convert` serializes in a single pass; and owned `Uint8List` `RemoteDocument` construction in [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart) avoids an extra `16 MiB` defensive copy (`32 MiB` peak buffer retention) on maximum-size `16 MiB` HTTP payloads.
    *   **Four-Profile Web Dead-Code Elimination:** Verified under `dart compile js -O1` across Tier 1A encode-only, decode-only, `compactFromRdf*`-only, and offline `package:jsonld/jsonld.dart` profiles.
*   **Backward Compatibility, Rollout & Rollback:**
    *   `0.2.0` is additive within [`packages/jsonld`](../../packages/jsonld/) (plus workspace-root [README.md](../../README.md) index updates), leaving [`packages/iri`](../../packages/iri/), [`packages/xsd`](../../packages/xsd/), [`packages/rfc8785`](../../packages/rfc8785/), [`packages/rdf_dart`](../../packages/rdf_dart/), [`packages/sparql`](../../packages/sparql/), and [`packages/oxigraph`](../../packages/oxigraph/) untouched and keeping all `0.1.0` `package:jsonld/jsonld.dart` types, enum variants, and sealed hierarchies source- and exhaustiveness-compatible. Rollback requires reverting only the [`packages/jsonld`](../../packages/jsonld/) `0.2.0` commit range.

--------------------------------------------------------------------------------

## Additional Resources

*   [jsonld.md](./jsonld.md) — Milestone 1 (`0.1.0`) architecture and implementation specification for `package:jsonld`.
*   [JSON-LD 1.1.html](../../specs/JSON-LD%201.1.html) — W3C Recommendation: *JSON-LD 1.1: A JSON-based Serialization for Linked Data* (upstream: [W3C JSON-LD 1.1 Specification](https://www.w3.org/TR/json-ld11/)).
*   [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html) — W3C *JSON-LD 1.1 Processing Algorithms and API* (local JSON-LD 1.2 Editor's Draft snapshot; official W3C JSON-LD 1.1 conformance suite behavior takes precedence at the W3C 1.1 prose errata and local 1.2 Draft §4.3 Step 2 `'@none_<dir>'` bug documented in Technical Plan [§3](#3-external-inversecontext-creation-term-selection-and-compact-iri-prefix-table), [§4](#4-o1-stack-compactionstepper-flattening-compactfromrdf-and-w3c-11-prose-errata), and [§5](#5-opt-in-credential-free-httpdocumentloader-and-rfc-8288-link-processing-packagejsonldhttp_loaderdart); upstream REC: [W3C JSON-LD 1.1 API Recommendation](https://www.w3.org/TR/json-ld11-api/)).
*   [JSON-LD 1.1 Framing.html](../../specs/JSON-LD%201.1%20Framing.html) — W3C Recommendation: *JSON-LD 1.1 Framing* (Milestone 3 `0.3.0` specification: [jsonld_framing.md](./jsonld_framing.md); upstream: [W3C JSON-LD 1.1 Framing Recommendation](https://www.w3.org/TR/json-ld11-framing/)).
*   [compact-manifest.jsonld](../../specs/json-ld-api-main/tests/compact-manifest.jsonld) (`234` active 1.1 tests), [flatten-manifest.jsonld](../../specs/json-ld-api-main/tests/flatten-manifest.jsonld) (`55` active 1.1 tests), and [remote-doc-manifest.jsonld](../../specs/json-ld-api-main/tests/remote-doc-manifest.jsonld) (`15` non-HTML tests) — Official W3C JSON-LD 1.1 Conformance Test Suite (upstream: [w3c/json-ld-api Repository](https://github.com/w3c/json-ld-api); provision locally when regenerating `test/w3c_*.dart` via `git clone https://github.com/w3c/json-ld-api specs/json-ld-api-main`, paired in `0.3.0` with `git clone https://github.com/w3c/json-ld-framing specs/json-ld-framing-main` per [jsonld_framing.md](./jsonld_framing.md#verification-plan)).
*   IETF [rfc8288.txt](../../specs/rfc8288.txt) ([RFC 8288: *Web Linking*](https://www.rfc-editor.org/rfc/rfc8288)), [rfc3987.txt](../../specs/rfc3987.txt) ([RFC 3987: *Internationalized Resource Identifiers*](https://www.rfc-editor.org/rfc/rfc3987)), [RFC 9110: *HTTP Semantics*](https://www.rfc-editor.org/rfc/rfc9110), and sibling workspace specifications [rdf_dart.md](./rdf_dart.md), [iri.md](./iri.md), [xsd.md](./xsd.md), [rfc8785.md](./rfc8785.md), [sparql_protocol.md](./sparql_protocol.md), [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md), and [jsonld_framing.md](./jsonld_framing.md).

--------------------------------------------------------------------------------

## Future Improvements

*   **Milestone 3 (`0.3.0` — W3C JSON-LD 1.1 Framing; delivered in [jsonld_framing.md](./jsonld_framing.md), exported directly from `package:jsonld/jsonld.dart`):** Add `package:jsonld/framing.dart` (`frame` / `frameAsync`, [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld), `frameExpansion: true` in `ExpansionStepper`, and `@preserve` handling across §6.1 Step 12.4 and §6.2 Step 4.2 value unwrapping in [`lib/src/compact/`](../../packages/jsonld/lib/src/compact/)) without modifying frozen `JsonLdErrorCode` or `sealed class JsonLdException` types.
*   **Structured Outbound Loader Telemetry (`HttpLoaderEventCallback? onEvent`):** If production observability workloads need built-in hop/redirect/latency/byte metrics beyond wrapping `AsyncDocumentLoader` or `http.BaseClient`, add an optional credential- and query-redacted `HttpLoaderEventCallback? onEvent` in `package:jsonld/http_loader.dart`.
*   **Cross-Call Bundled Context Pre-Compilation (`0.x`):** Pre-parse and freeze `ActiveContext` / `InverseContext` snapshots inside `InMemoryDocumentLoader` for high-throughput server workloads evaluating identical static contexts (such as Schema.org or W3C Verifiable Credentials v2) across thousands of independent calls.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Implement `0.2.0` across **five sequential phases** touching **36 target files** (`19` modified, `17` created). Each phase leaves the workspace buildable, `dart analyze --fatal-infos`-clean, and passing all active multi-runtime test suites across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` without placeholder/unimplemented stubs or upward cross-tier imports. All paths are relative to the `egm_rdf` workspace root. Multi-runtime test files omit `dart:io`; VM-only tests ([tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) and [http_document_loader_vm_io_test.dart](../../packages/jsonld/test/http_document_loader_vm_io_test.dart)) carry `@TestOn('vm')`.

### Target Files to Create/Modify

#### Phase 1: Package Dependencies, Tier 0 `JsonLdValueEncoder` / Lax IRI Relativizer & `0.1.0` Internal Seams

*Phase 1 Checkpoint: `dart pub get`, `dart analyze --fatal-infos`, and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 1. [`./packages/jsonld/pubspec.yaml`](../../packages/jsonld/pubspec.yaml) (Modify)

*   **Type / Scope:** Package Manifest (`package:jsonld` `0.2.0`)
*   **Rationale & Proposed Changes:** Bump `version: 0.2.0`, update `description:` to include Compaction, Flattening, and opt-in [http_loader.dart](../../packages/jsonld/lib/http_loader.dart), and add `http: ^1.6.0` under `dependencies:` (matching [packages/sparql/pubspec.yaml](../../packages/sparql/pubspec.yaml), with zero `package:web` or `package:http_parser` additions).

##### 2. [`./packages/jsonld/.pubignore`](../../packages/jsonld/.pubignore) (Modify)

*   **Type / Scope:** `pub.dev` Archive Exclusion Rules
*   **Rationale & Proposed Changes:** Replace the six individual `test/w3c_*.dart` entries with the wildcard `test/w3c_*.dart` so all W3C fixture, comparator, and conformance suite files under [`test/`](../../packages/jsonld/test/) are excluded from published package archives.

##### 3. [`./packages/jsonld/lib/src/iri/lax_iri_resolver.dart`](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart) (Modify)

*   **Type / Scope:** Tier 0 Lax W3C JSON-LD 1.1 §6.2 Step 10 Relative IRI Compactor (RFC 3986 §5.2 Inverse)
*   **Rationale & Proposed Changes:**
    *   Add pure Tier 0 `String compactRelativeLaxIri(String? baseIri, String iri)` per Technical Plan §2: strip `#fragment` from `baseIri`, return `iri` unchanged when schemes/authorities mismatch or `iri`'s path contains raw `.` or `..` segments, and evaluate empty-path relative reference cases (identical raw `(path, query)` `#fragment` / final-segment `#t0076` / `''` outcomes, and identical raw `path` with differing non-null `iri` `?query`) against raw `baseIri` *before* normalizing an empty authority-bearing `baseIri` path `""` (`"https://example.org"`) to `"/"` and removing dot segments on `baseIri`.
    *   Handle query-drop same-path cases (`'./'` or final segment) and differing directory paths by climbing via `'../'` to the longest common directory prefix (`#t0045`, `#t0066`—never emitting root-relative `'/...'` paths) or emitting `'./'` on directory self-landing. Prepend `'./'` for `hasKeywordForm` (`#t0111`), leading `'/'` or `'//'`, and colon-bearing initial relative segments, and verify `resolveLaxIri(baseIri, candidate) == iri` (returning `iri` unchanged on mismatch).

##### 4. [`./packages/jsonld/lib/src/json/json_writer.dart`](../../packages/jsonld/lib/src/json/json_writer.dart) (Modify)

*   **Type / Scope:** Tier 0 Unified `O(1)`-Stack JSON Serializer, Validated Indentation & `SingleValueEncoderSink<T>`
*   **Rationale & Proposed Changes:**
    *   Add `validateJsonIndent(String? indent)` accepting `null` or strings containing only RFC 8259 whitespace code units `{0x20, 0x09, 0x0A, 0x0D}` (throwing `ArgumentError.value` otherwise, with no length cap).
    *   Unify serialization around **one** `O(1)`-stack traversal loop `writeJsonValue(Object? root, StringSink? out, {String? indent, bool validateInput = false})` supporting direct per-level `out.write(indent)` loop indentation when `indent != null && indent.isNotEmpty`, buffer-free pre-flight validation (`out == null`), and single-pass emission (`out != null`). When `validateInput == true` (used by `JsonLdValueEncoder`), enforce `Set<Object>.identity()` active-ancestor cycle checks, `TypedData` / `ByteBuffer` rejection *before* `List`, `String` and duplicate custom-equality map-key checks, finite binary64 / `±(2^53 - 1)` integer / `formatEs6Number` formatting, and unpaired UTF-16 surrogate rejection, throwing plain redacted `JsonLdSyntaxException` messages (matching `0.1.0`). When `validateInput == false` (default, used by `JsonLdEncoder` / `encodeJsonString` over freshly constructed acyclic `fromRdf` output), skip per-container cycle and duplicate-key set allocations on `1,000,000`-quad `fromRdf` serialization.
    *   Add generic `SingleValueEncoderSink<T>` over `BatchingStringSink`.

##### 5. [`./packages/jsonld/lib/src/codec/jsonld_encoder.dart`](../../packages/jsonld/lib/src/codec/jsonld_encoder.dart) (Modify)

*   **Type / Scope:** Tier 1A Shared Chunked Sink Reuse
*   **Rationale & Proposed Changes:** Replace private `_SingleDatasetEncoderSink` with the shared Tier 0 `SingleValueEncoderSink<Dataset>` from [json_writer.dart](../../packages/jsonld/lib/src/json/json_writer.dart), keeping `JsonLdEncoder`'s public API and behavior unchanged.

##### 6. [`./packages/jsonld/lib/src/codec/jsonld_value_encoder.dart`](../../packages/jsonld/lib/src/codec/jsonld_value_encoder.dart) (Create)

*   **Type / Scope:** Tier 0 Public `Converter<Object?, String>` (`JsonLdValueEncoder` & `const jsonLdValueEncoder`)
*   **Rationale & Proposed Changes:** Implement `final class JsonLdValueEncoder extends Converter<Object?, String>` (`const JsonLdValueEncoder({this.indent})`) and `const JsonLdValueEncoder jsonLdValueEncoder = JsonLdValueEncoder()` per Technical Plan §§1–2: single-pass `convert` (`writeJsonValue(input, buffer, indent: indent, validateInput: true)`), buffer-free pre-flight-validated `encodeTo` (`writeJsonValue(input, null, indent: indent, validateInput: true)` followed by emission), and `SingleValueEncoderSink<Object?>`-backed `startChunkedConversion`.

##### 7. [`./packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart`](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) (Modify)

*   **Type / Scope:** Tier 1A Shared Byte-Budget Entry Point (`fromRdfInternal`)
*   **Rationale & Proposed Changes:** Extract package-internal `fromRdfInternal(Dataset dataset, {required JsonLdFromRdfOptions options, InputByteBudget? byteBudget})` (delegated to by public `fromRdf`) so `compactFromRdf` and `compactFromRdfAsync` share one cumulative `InputByteBudget` across `rdf:JSON` literals and compaction `context` without adding upward dependencies to Tier 1A.

##### 8. [`./packages/jsonld/lib/src/input.dart`](../../packages/jsonld/lib/src/input.dart) (Modify)

*   **Type / Scope:** Tier 1B Shared `JsonLdContextInput` Extractor, W3C Structural Object Predicates & `addJsonLdValue`
*   **Rationale & Proposed Changes:**
    *   Move [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart)'s private `_extractExpandContextInput` and `_unwrapContextWrapper` to [input.dart](../../packages/jsonld/lib/src/input.dart) as package-internal `extractContextInput` and `unwrapContextWrapper` (preserving `0.1.0`'s uniform default `JsonLdQuotaException` formatting).
    *   Promote [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart)'s W3C structural predicates (`isJsonLdValueObject`, `isJsonLdListObject`, `isJsonLdGraphObject`, `isJsonLdSimpleGraphObject`, `isJsonLdNodeObject`) and generalized `addJsonLdValue(Map<String, Object?> target, String key, Object? value, {bool asArray = false})` into [input.dart](../../packages/jsonld/lib/src/input.dart) per Technical Plan §4 (using `target.containsKey(key)` rather than `target[key] != null` so compacted `@type: @json` JSON `null` values promote to `[null, nextValue]`, and initializing `target[key] = <Object?>[]` before iterating empty lists when `asArray == true`) so `ExpansionStepper` and `CompactionStepper` share W3C predicates and `add value` without cross-importing [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart).

##### 9. [`./packages/jsonld/lib/src/loader/document_loader.dart`](../../packages/jsonld/lib/src/loader/document_loader.dart) (Modify)

*   **Type / Scope:** Tier 1B Loader Fallbacks, Zero-Copy `createOwnedUtf8RemoteDocument`, Promoted Media-Type/OWS Helpers & `on Exception` Narrowing
*   **Rationale & Proposed Changes:**
    *   Add exact-key `lookup(Iri url)`, `withSyncFallback(SyncDocumentLoader)`, and `withAsyncFallback(AsyncDocumentLoader)` to `InMemoryDocumentLoader` per Technical Plan §1.
    *   Add private `RemoteDocument._ownedUtf8(...)` wrapped by package-internal `RemoteDocument createOwnedUtf8RemoteDocument({required Iri documentUrl, required Uint8List ownedUtf8Bytes, String contentType = 'application/ld+json', Iri? contextUrl, String? profile})` (omitted from [jsonld.dart](../../packages/jsonld/lib/jsonld.dart)'s `show` list), and promote `_parseMediaTypeHeader`, `_skipOws`, and `_trimOws` to package-internal `parseMediaTypeHeader`, `skipOws`, and `trimOws`.
    *   Narrow `consumeValidatedRemoteDocument`, `loadAndConsumeSync`, and `loadAndConsumeAsync` catches from `on Object` to `on Exception` and deduplicate repeated `${failureCode.code}: ` prefixes in `_wrapLoaderFailure`, leaving `0.1.0`'s exact `(url, profile)` `SessionContextCache` completely unmodified.

##### 10. [`./packages/jsonld/lib/src/expand/expansion_stepper.dart`](../../packages/jsonld/lib/src/expand/expansion_stepper.dart) (Modify)

*   **Type / Scope:** Tier 1B Shared-Budget & Post-Redirect `remoteDocumentUrl` Expansion Entry Points
*   **Rationale & Proposed Changes:**
    *   Refactor `expandInternalSync` and `expandInternalAsync` into 1-line `.expanded` wrappers around package-internal `expandWithMetadataSync` and `expandWithMetadataAsync`, returning `({List<Map<String, Object?>> expanded, Iri? remoteDocumentUrl})`.
    *   Preserve `initialDebitedBytes` and `preDebitedRootJson` for `JsonLdDecoder`, accept optional shared `InputByteBudget? byteBudget`, `SessionContextCache? sessionCache`, and `ContextEvaluationBudget? evaluationBudget` parameters, and reuse `extractContextInput`, W3C structural predicates, and `addJsonLdValue` from [input.dart](../../packages/jsonld/lib/src/input.dart).

##### 11. [`./packages/jsonld/test/json_and_iri_test.dart`](../../packages/jsonld/test/json_and_iri_test.dart) (Modify)

*   **Type / Scope:** Multi-Runtime Tier 0 & Loader Unit Tests
*   **Rationale & Proposed Changes:**
    *   `JsonLdValueEncoder`: verify `const JsonLdValueEncoder({this.indent})` totality (including Unicode noncharacters and deep/wide trees), valid/invalid `indent` (including `''`, `'  '`, `> 16`-unit whitespace, and non-whitespace `ArgumentError`), single-pass `convert`, and atomic zero-character `encodeTo` / `startChunkedConversion` failures on cycles, empty and non-empty `Uint8List`, duplicate custom-equality map keys, unpaired surrogates, and out-of-range integers/floats.
    *   `compactRelativeLaxIri`: verify authority-only `"https://example.org"` relativization against `"https://example.org"`, `"https://example.org#me"`, `"https://example.org?q=1"`, and `"https://example.org/a"`, `'../'` ancestor climbing (`#t0066`, never emitting root-relative `'/...'`), identical-path `#t0076` final-segment vs. `query != null` `''` cases, `#t0111` `'./@special'`, `'a//b'` paths, preserved raw dot segments on `iri`, and round-trip `resolveLaxIri(base, rel) == iri` checks.
    *   Shared [input.dart](../../packages/jsonld/lib/src/input.dart) & loader helpers: verify `addJsonLdValue` JSON `null` promotion (`[null, nextValue]`) and empty-list `asArray: true` initialization, `InMemoryDocumentLoader` exact-key `lookup` (`#fragment` miss preservation) and `withSyncFallback` / `withAsyncFallback` chaining, and unwrapped `StateError` propagation through `loadAndConsumeSync` / `loadAndConsumeAsync`.

#### Phase 2: External `InverseContext`, Term Selection & Expansion-Free `O(1)`-Stack `CompactionStepper`

*Phase 2 Checkpoint: `dart analyze --fatal-infos` and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 12. [`./packages/jsonld/lib/src/compact/compact_options.dart`](../../packages/jsonld/lib/src/compact/compact_options.dart) (Create)

*   **Type / Scope:** Tier 1C Options (`JsonLdCompactOptions`, `JsonLdFlattenOptions` & `JsonLdCompactFromRdfOptions`)
*   **Rationale & Proposed Changes:** Define immutable `final class JsonLdCompactOptions`, `typedef JsonLdFlattenOptions = JsonLdExpandOptions;`, and `final class JsonLdCompactFromRdfOptions` with their Technical Plan §1 fields, defaults, and Dartdoc comments. Format `JsonLdFromRdfOptions` and Phase 3 processor function names in inline code backticks (rather than `[...]` doc links) so [dartdoc_options.yaml](../../packages/jsonld/dartdoc_options.yaml)'s `unresolved-doc-reference` rule remains clean across Phases 2–5.

##### 13. [`./packages/jsonld/lib/src/compact/inverse_context.dart`](../../packages/jsonld/lib/src/compact/inverse_context.dart) (Create)

*   **Type / Scope:** Tier 1C W3C §4.3 `InverseContext`, §4.4 Term Selection & Pre-Filtered Compact-IRI Prefix Table
*   **Rationale & Proposed Changes:**
    *   Implement W3C §4.3 `InverseContext` construction and §4.4 Term Selection per Technical Plan §3: skip decoupled terms whose `iriMapping` is `null` at §4.3 Step 3.1 (`#t0003`, `#t0017`); branch on `TriState.isSet` for `languageMapping` and `directionMapping` before reading `.value` at §4.3 Steps 3.13–3.15 (`#t0048`, `#tdi01`, `#tdi06`); and format default language/direction keys per W3C JSON-LD 1.1 (`'_rtl'`, `'en_rtl'`, `'en'`, or `'@none'`, avoiding the local 1.2 Draft `'@none_rtl'` bug).
    *   Implement per-call `ActiveContext.terms` reference-identity memoization keyed by `(activeContext.terms [reference identity], normalizedDefaultLanguage, defaultBaseDirection)`, debiting `ContextEvaluationBudget.debitEvaluation` (`clonedTermCount: activeContext.terms.length, definedTermCount: 0`) on cache misses.
    *   Store the pre-filtered `(term, iriMapping)` Compact-IRI Prefix list (`prefixFlag == true && iriMapping != null`) and `Set<String> prefixTerms` on `InverseContext` for W3C §6.2 Steps 7–9 across both `vocab: true` and `vocab: false` calls.

##### 14. [`./packages/jsonld/lib/src/compact/compaction_stepper.dart`](../../packages/jsonld/lib/src/compact/compaction_stepper.dart) (Create)

*   **Type / Scope:** Tier 1C Expansion-Free `O(1)`-Stack `CompactionStepper` (W3C §6.1–§6.3 & §9.1 `compact()` Steps 6–9.3 Driver)
*   **Rationale & Proposed Changes:**
    *   Implement `CompactionStepper` with zero imports of [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart), [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart), [to_rdf_processor.dart](../../packages/jsonld/lib/src/to_rdf/to_rdf_processor.dart), or `package:rfc8785`, reusing `extractContextInput`, W3C structural predicates, and `addJsonLdValue` from [input.dart](../../packages/jsonld/lib/src/input.dart).
    *   Implement the shared sync/async root compaction driver per Technical Plan §4: unwrap `context` via `extractContextInput`, seed §9.1 `compact()` Step 7 `ContextProcessingStepper` with `ActiveContext.initial(baseIri: options.baseIri, originalBaseIri: remoteDocumentUrl)` and `baseUrl: remoteDocumentUrl ?? options.baseIri`, and assemble §9.1 `compact()` Steps 9.1–9.3 `@graph` and first-key `'@context'` (`{'@context': detachedUnwrappedContext, ...compactedMap}`, deep-cloned via quota-uncapped `normalizeParsedJsonValue`, sorting root keys via `compareCodePoints` when `options.ordered == true`).
    *   Implement the 4-step map-compaction context sequence per Technical Plan §4: (1) capture `activeProperty`'s term definition from pre-Step-5 `activeContext` (`#tc013`, `#tc019`); (2) apply §6.1 Step 5 `previousContext` rollback on maps lacking `'@value'` and not consisting solely of `{'@id': ...}`; (3) evaluate §6.1 Step 6 property-scoped `localContext` (`overrideProtected: true`, `propagate: true`) onto post-Step-5 `activeContext`; and (4) snapshot `typeScopedContext = activeContext` after Steps 5 and 6 immediately before §6.1 Step 11.1 (`propagate: false`) and Step 12.2 `@type` compaction (`vocab: true`, forcing `asArray = false` at Step 12.2.4 when `element.containsKey('@value')`).
    *   Implement §6.2 IRI Compaction: accept `String?` in `compactIri` (returning `null` on `null` and handling `{'@id': null}` safely across §6.1 Steps 12.1.1, 12.8.8.1.2, 12.8.8.4.2, and §6.3 Step 6), default `vocab: true` (passing `vocab: false` only at `@id`-value sites), validate §6.2 Step 10 relative IRI candidates when `options.compactToRelative == true` via `ActiveContext.expandIriSync` (`documentRelative: true, vocab: false`, retrying `'./$candidate'` on keyword-alias/prefix collisions and falling back to `iri` on `?next=https://...` mismatches), and enforce `checkExpandedIriLength`.
    *   Implement §6.3 Value Compaction and §6.1 container compaction per Technical Plan §4: branch on `TriState.isSet` in §6.3 Steps 4–5; gate §6.1 Step 12.5 `@index` omission and §6.3 Steps 6, 7 (plus §6.1 Step 7 `@type: @json`), 9.1, and 10.1 value collapsing on `!value.containsKey('@index') || (containerMapping.contains('@index') && termDef?.indexMapping == null)`; deep-clone `@type: @json` `@value` payloads via `normalizeParsedJsonValue` (compacting outer `'@json'` `@type` via `compactIri('@json', vocab: true)` when uncoerced, `#tjs08`, `#tjs09`, and preserving JSON `null` `#tjs11`); compact fallback `'@none'` via `compactIri('@none', vocab: true)` across all container maps including `[@graph, @index]`; keep `@index`/`@id`/`@type`-container `@reverse` maps unwrapped (`#t0036`, `#t0114`); compact §6.1 Step 12.8.9.6.1 property-valued `@index` keys against the compacted item's effective context passing `value: firstExpandedIndexValue` (`#t0114`); and handle §6.1 Steps 12.8.9.6–12.8.9.8.4 remaining-value and single-`@id` `@container: @type` re-compaction.
    *   Reconstruct cold-path Expanded-input `jsonPointer` and `offendingTerm` diagnostics via `buildProcessingExceptionFromRawPointer`.

##### 15. [`./packages/jsonld/test/compaction_stepper_unit_test.dart`](../../packages/jsonld/test/compaction_stepper_unit_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Unit Test Suite for `InverseContext`, Term Selection & `CompactionStepper`
*   **Rationale & Proposed Changes:** Verify across VM, `dart2js`, and `dart2wasm`: W3C §4.3/§4.4 tie-breaking (decoupled `iriMapping: null` terms, `TriState` explicit `null` vs. unset `@language`/`@direction`, direction-only `'_rtl'` slot selection, and equal-length `"aa:/b"` vs. `"z:a/b"` compact-IRI tie-breaking), `ActiveContext.terms` reference-identity cache reuse across `32,000` empty-`"@context": {}` nodes, `>= 5,000`-depth `CompactionStepper` stack safety, §6.1 Step 5 rollback + pre-rollback Step 6 `activeProperty` lookup (`#tc013`/`#tc019`) + post-Step-6 `typeScopedContext` interaction, `[..., null, {"@vocab": "ns#"}]` under `compactToRelative: false`, keyword-alias `"id"` and `?next=https://...` relative IRI round-trip safety, `@type: @json` `null`/`Map` preservation and uncoerced outer `'@json'` `@type` compaction (`#tjs09`), scalar value-object `@type` under `!compactArrays` / `"@type": {"@container": "@set"}`, `@index` preservation on non-`@index` and property-valued `@index` terms, `{'@id': null}` (`expand#t0122`) safety, first-key `'@context'` root placement, and cold-path `jsonPointer` + `offendingTerm` diagnostics on `iriConfusedWithPrefix` and `invalidNestValue`.

#### Phase 3: Top-Level `compact*`, `compactFromRdf*`, `flatten*`, `flattenCompacted*` & `package:jsonld/jsonld.dart`

*Phase 3 Checkpoint: `dart analyze --fatal-infos` and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 16. [`./packages/jsonld/lib/src/compact/compact_processor.dart`](../../packages/jsonld/lib/src/compact/compact_processor.dart) (Create)

*   **Type / Scope:** Tier 1C `compact` / `compactAsync` Orchestrator
*   **Rationale & Proposed Changes:** Implement `compact` (`0` `Future` allocations) and `compactAsync`, sharing `(InputByteBudget, SessionContextCache, ContextEvaluationBudget)` across `expandWithMetadataSync` / `expandWithMetadataAsync` (`ordered: false`) and `CompactionStepper`'s root compaction driver per Technical Plan §4.

##### 17. [`./packages/jsonld/lib/src/compact/compact_from_rdf.dart`](../../packages/jsonld/lib/src/compact/compact_from_rdf.dart) (Create)

*   **Type / Scope:** Tier 1C Expansion-Free `compactFromRdf` & `compactFromRdfAsync`
*   **Rationale & Proposed Changes:** Implement `compactFromRdf` (`0` `Future` allocations) and `compactFromRdfAsync` (`JsonLdCompactFromRdfOptions`) with zero `ExpansionStepper`, `NodeMapGenerator`, `toRdf`, or `package:rfc8785` imports: validate `quotas`, share `(InputByteBudget, SessionContextCache, ContextEvaluationBudget)` across `fromRdfInternal(dataset, options: ..., byteBudget: byteBudget)` (`ordered: options.ordered`) and `CompactionStepper`'s sync/async root compaction driver (`remoteDocumentUrl: null`, `ordered: options.ordered`) per Technical Plan §§1 and 4.

##### 18. [`./packages/jsonld/lib/src/flatten/flatten_processor.dart`](../../packages/jsonld/lib/src/flatten/flatten_processor.dart) (Create)

*   **Type / Scope:** Tier 1C `flatten`, `flattenAsync`, `flattenCompacted` & `flattenCompactedAsync`
*   **Rationale & Proposed Changes:**
    *   Implement `flatten` (`0` `Future` allocations) and `flattenAsync` per W3C §7.1 over `expandWithMetadataSync` / `expandWithMetadataAsync` (`ordered: false`) and `NodeMapGenerator(BlankNodeIdIssuer()).generate(expanded, documentUrl: (remoteDocumentUrl ?? options.baseIri)?.value)`: merge named graphs into `@default`, omit `@id`-only stubs, and—when `options.ordered == true`—sort graphs/subjects via `compareCodePoints` and deep-sort flattened node, `@list`, and value-object map keys on an iterative `O(1)`-stack worklist (skipping opaque `@value` subtrees where `map['@type'] == '@json'`).
    *   Implement single-expansion `flattenCompacted` (`0` `Future` allocations) and `flattenCompactedAsync` sharing `(InputByteBudget, SessionContextCache, ContextEvaluationBudget)` across expansion/flattening and forwarding `remoteDocumentUrl` into `CompactionStepper` per Technical Plan §4.

##### 19. [`./packages/jsonld/lib/jsonld.dart`](../../packages/jsonld/lib/jsonld.dart) (Modify)

*   **Type / Scope:** Primary Public Package Barrel (`package:jsonld/jsonld.dart`)
*   **Rationale & Proposed Changes:** Export `JsonLdCompactOptions`, `JsonLdFlattenOptions`, `JsonLdCompactFromRdfOptions`, `compact`, `compactAsync`, `compactFromRdf`, `compactFromRdfAsync`, `flatten`, `flattenAsync`, `flattenCompacted`, `flattenCompactedAsync`, `JsonLdValueEncoder`, and `jsonLdValueEncoder` alongside all frozen `0.1.0` exports (retaining zero `package:http` imports, omitting `createOwnedUtf8RemoteDocument`, and declaring `/// @docImport` directives for exported `src/` libraries referenced in barrel Dartdoc) and update library-level Dartdoc (`Choosing Entry Points` and `Web Bundle Tree-Shaking`).

##### 20. [`./packages/jsonld/test/compact_flatten_processor_test.dart`](../../packages/jsonld/test/compact_flatten_processor_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Unit Test Suite for `compact*`, `compactFromRdf*`, `flatten*` & `flattenCompacted*`
*   **Rationale & Proposed Changes:** Verify sync/async parity across all four processor pairs, detached mutable output maps (mutating returned `compact` / `compactFromRdf` outputs without affecting cached contexts), post-redirect `RemoteDocument.documentUrl` preservation and `['@context', '@graph']` key ordering in `flattenCompacted` / `flattenCompactedAsync`, cumulative `SessionContextCache` deduplication (`1` fetch when `input` and `context` reference the same remote context IRI, plus distinct `#v1`/`#v2` vs. fragmentless `ctx` isolation in `InMemoryDocumentLoader`), cumulative `maxInputBytes` accounting across `fromRdfInternal` `rdf:JSON` + `context` in `compactFromRdf*`, `> 200,000`-quad `compactFromRdf` / `compactFromRdfAsync` execution without hitting `maxExpandedNodes`, `>= 5,000`-depth `flatten(..., options: const JsonLdExpandOptions(ordered: true))` stack safety across VM/JS/Wasm, and `ordered: true` + `JsonLdValueEncoder(indent: '  ')` determinism.

#### Phase 4: Opt-In Credential-Free HTTP Document Loader (`package:jsonld/http_loader.dart`)

*Phase 4 Checkpoint: `dart analyze --fatal-infos` and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 21. [`./packages/jsonld/lib/src/http/http_url_policy.dart`](../../packages/jsonld/lib/src/http/http_url_policy.dart) (Create)

*   **Type / Scope:** Tier 2 `#fragment` Stripper, Outbound URL Policy & SSRF Host/IP Classifier
*   **Rationale & Proposed Changes:**
    *   Define package-internal `Iri stripIriFragment(Iri url)` in Tier 2, enforce scheme (`https` / `allowInsecureHttp`, always rejecting `https -> http` downgrades across hops), `!url.hasUserInfo`, non-empty `host`, unconditional `'%'` (`0x25`) rejection in unbracketed `url.host`, and guarded `Iri -> Uri` conversion (catching `UnsupportedError`, `ArgumentError`, and `FormatException` -> redacted `JsonLdProcessingException(loadingDocumentFailed)`).
    *   When `!allowPrivateNetworkLiterals`, classify `wireUri.host` (`dart:core` `Uri.host` strips enclosing `[` and `]`):
        *   *IPv6 hosts (`wireUri.host.contains(':')`):* parse 16 bytes via `Uri.parseIPv6Address`; unwrap IPv4-mapped (`::ffff:0:0/96`), SIIT (`::ffff:0:0:0/96`), IPv4-compatible (`::/96` excluding `::` and `::1`), Well-Known NAT64 (`64:ff9b::/96`), 6to4 (`2002::/16`), and Teredo (`2001:0000::/32`, server and XOR-obfuscated client IPv4 addresses) into the 32-bit IPv4 classifier; and block all Special-Purpose IPv6 CIDR ranges in Technical Plan §5 (including `64:ff9b:1::/48` directly).
        *   *Non-IPv6 hosts:* lowercase ASCII, strip trailing `'.'` characters, reject empty normalized hosts (`https://./ctx`), `localhost`, and `*.localhost`, gate `Uri.parseIPv4Address` on strict RFC 3986 `dec-octet` labels (no multi-digit leading `'0'`) before running the Technical Plan §5 IPv4 CIDR classifier, and block any remaining host whose final label starts with an ASCII digit or `0x`/`0X`.
    *   Evaluate `allowUrl` on the fragment-stripped `Iri` and emit redacted messages naming the blocking parameter (`allowInsecureHttp`, `allowPrivateNetworkLiterals`, or `allowUrl`).

##### 22. [`./packages/jsonld/lib/src/http/rfc8288_link_parser.dart`](../../packages/jsonld/lib/src/http/rfc8288_link_parser.dart) (Create)

*   **Type / Scope:** Tier 2 Stateful `<...>` and `"..."` RFC 8288 `Link` Header Scanner
*   **Rationale & Proposed Changes:** Scan all ASCII case-insensitive `'link'` entries in `response.headers.entries` using the RFC 8288 §3 `#link-value` comma-delimited grammar: consume `','` delimiters (avoiding Appendix B.2/B.3 RFC Errata 5768 truncation), skip RFC 9110 empty comma elements, and skip unrelated malformed `link-value` items without throwing. Throw `loadingDocumentFailed` only when combined `Link` headers exceed `64 KiB` or `256` link values, or when a matched `alternate` / `#context` link carries an `<href>` that fails `IriReference.tryParseUriReference(trimmed) ?? IriReference.tryParse(trimmed)` / `currentUrl.resolve(ref)` resolution. Enforce RFC 8288 §3.3, §3.4.1, and Appendix B.2 first-parameter-wins for `rel`, `type`, and `anchor`; ignore any `link-value` whose `anchor` fails `IriReference.tryParseUriReference` / `IriReference.tryParse` parsing or whose `stripIriFragment(currentUrl.resolve(anchorRef))` differs from `currentUrl` (RFC 8288 §3.2 and §6); and normalize `SP`/`HTAB`-delimited `rel` tokens (ASCII case-insensitive) and `parseMediaTypeHeader` `type` essence.

##### 23. [`./packages/jsonld/lib/src/http/http_document_loader.dart`](../../packages/jsonld/lib/src/http/http_document_loader.dart) (Create)

*   **Type / Scope:** Tier 2 `HttpDocumentLoader` Implementation
*   **Rationale & Proposed Changes:**
    *   Implement `final class HttpDocumentLoader` importing sibling Tier 2 [http_url_policy.dart](../../packages/jsonld/lib/src/http/http_url_policy.dart) and [rfc8288_link_parser.dart](../../packages/jsonld/lib/src/http/rfc8288_link_parser.dart), Tier 1B [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart), and Tier 0 [exception.dart](../../packages/jsonld/lib/src/exception.dart), [quotas.dart](../../packages/jsonld/lib/src/quotas.dart), and [json_parser.dart](../../packages/jsonld/lib/src/json/json_parser.dart) (`kMaxSafeJsonInt`)—never upward [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) (use inline backticks for `` `BrowserClient` `` and `` `http.BaseClient` `` in doc comments). Validate `timeout`, `maxResponseBytes`, `maxRedirects`, and `userAgent` (rejecting empty `""`, leading/trailing `0x20`/`0x09` OWS, or bytes outside RFC 9110 `field-content` `0x09`, `0x20..0x7E` at construction with `ArgumentError.value`); implement `close()`, `closeInnerClient`, post-`close()` `StateError`, and RFC 9110 `Accept` construction inside `call()` (throwing `JsonLdProcessingException(code: JsonLdErrorCode.loadingDocumentFailed)` on empty `""` or code units outside visible ASCII `0x21..0x7E` or equal to `"` / `\`).
    *   Match all inspected response headers (`location`, `content-type`, `link`, `content-length`, `content-encoding`) via ASCII case-insensitive scanning over `response.headers.entries` (never direct `response.headers['...']` indexing). Enforce a single monotonic end-to-end deadline via `AbortableRequest`, a timer race, and `onError`-guarded subscription cancellation (`try { response.stream.listen(null, onError: (Object _) {}).cancel().catchError((Object _) {}); } on StateError { ... }` without draining to EOF).
    *   Set `request.followRedirects` only on JS/Wasm (`dart.library.js_interop`) while hop budget remains, track visited fragment-stripped IRIs in `Set<Iri>`, and resolve manual `301`/`302`/`303`/`307`/`308` `Location` targets via `IriReference.tryParseUriReference` / `IriReference.tryParse` + `currentUrl.resolve` (stripping `#fragment` on `currentUrl`). Handle `http.BaseResponseWithUrl` without gating on `request.followRedirects`: preserve `currentUrl` verbatim when `response.url` is empty or WHATWG-wire-equivalent to the wire request `Uri` (normalizing dot segments via `.normalizePath()`, empty `http`/`https` `path == ''` to `'/'`, and `'` vs. `%27` in `query`); otherwise debit `maxRedirects`, parse the redirected `Iri` (`Iri.tryParseUri` / `Iri.tryParse`), strip `#fragment`, and enforce `Set<Iri>` cycle, downgrade, and URL-policy checks.
    *   Dispatch `2xx` responses per Technical Plan §5: follow non-JSON `rel="alternate"` (`type="application/ld+json"`) within `maxRedirects` (stripping `#fragment` on `currentUrl`), reject non-JSON `2xx` responses lacking `rel="alternate"` pre-stream (W3C §9.4.1 Step 6), and enforce `#context` (`#fragment` preserved on `RemoteDocument.contextUrl`) / `multipleContextLinkHeaders` on non-`ld+json` JSON.
    *   Define a local multi-token `_hasNonIdentityContentEncoding` helper per Technical Plan §5, validate comma-folded `1*DIGIT` `'content-length'` segments with digit accumulation clamped at `kMaxSafeJsonInt + 1` in **all** modes (throwing `JsonLdQuotaException(maxInputBytes)` first when `maxResponseBytes != null` on identity/absent `Content-Encoding` and `clamped > maxResponseBytes`, else `loadingDocumentFailed` when `clamped > kMaxSafeJsonInt`), buffer `2xx` chunks with mid-stream `maxResponseBytes` aborts (`JsonLdQuotaException(maxInputBytes)`), verify post-stream `Content-Length` completeness only on non-JS/Wasm runtimes under identity/absent `Content-Encoding`, return `createOwnedUtf8RemoteDocument`, and pass `http.ClientException.message` to `JsonLdProcessingException`.

##### 24. [`./packages/jsonld/lib/http_loader.dart`](../../packages/jsonld/lib/http_loader.dart) (Create)

*   **Type / Scope:** Opt-In HTTP Public Barrel (`package:jsonld/http_loader.dart`)
*   **Rationale & Proposed Changes:** Export only `HttpDocumentLoader` (`/// @docImport 'jsonld.dart';` and `/// @docImport 'src/http/http_document_loader.dart';`), documenting `InMemoryDocumentLoader.withAsyncFallback` composition, syntactic URL-literal vs. DNS SSRF boundaries, origin-scoped auth via `http.BaseClient`, and browser `window.fetch` / CORS semantics.

##### 25. [`./packages/jsonld/test/http_document_loader_test.dart`](../../packages/jsonld/test/http_document_loader_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime `HttpDocumentLoader` & RFC 8288 Unit/Security Test Suite (`dart:io`-Free)
*   **Rationale & Proposed Changes:**
    *   Test across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` using `MockClient`, `MockClient.streaming`, and a dedicated custom `http.BaseClient` test subclass returning `StreamedResponse implements BaseResponseWithUrl` (since `MockClient` strips `BaseResponseWithUrl` subtypes).
    *   W3C `remote-doc` & HTTP status coverage: all `15` non-HTML `remote-doc` scenarios (`301`/`303`/`307`, `+json` and non-JSON pre-stream rejection `#t0004`, `#context` on JSON vs. ignored on `application/ld+json`, `multipleContextLinkHeaders`, `rel="alternate"` restarts `#tla01` vs. JSON non-redirects `#tla03`/`#tla04`, `404` `httpStatusCode`), `302`/`308` redirects, `500` status handling, mixed-case response headers (`'Location'`, `'Content-Type'`, `'Link'`, `'Content-Length'`, `'Content-Encoding': 'gzip'`), `Accept` header deduplication (`LoadDocumentOptions()`, `LoadDocumentOptions.contextOptions`, multi-profile `requestProfiles`, and empty/CTL/`"`/`\`/non-ASCII profile rejection -> `loadingDocumentFailed`), and `userAgent` validation (`''` / leading-trailing OWS -> `ArgumentError.value`, omitted header when `null`).
    *   RFC 8288 `Link`, `#fragment`, & `BaseResponseWithUrl` coverage: comma-coalesced `#context` headers (Errata 5768 guard -> `multipleContextLinkHeaders`), comma-bearing `<tag:example,2026:ctx>`, quoted `title="a, b"`, unrelated malformed `link-value` recovery, duplicate `rel`/`type`/`anchor` first-parameter-wins, case-insensitive `#context` `rel`, `anchor`-mismatched links vs. non-ASCII `currentUrl` matching RFC 8288 §6 ASCII-URI `anchor`, percent-encoded UTF-8 `Location` / `Link` `<href>` decoding, `#fragment` stripping on `currentUrl` (`a#1 -> a#2` cycle rejection) vs. `#fragment` preservation on `#context` `RemoteDocument.contextUrl`, and `BaseResponseWithUrl` Unicode IRI + dot-segment + authority-only `https://schema.org` -> `https://schema.org/` preservation under `maxRedirects: 0` vs. post-redirect policy/hop-budget rejection.
    *   URL policy, SSRF, quota, & lifecycle coverage: unconditional `userInfo` rejection (`https://@example.org/`, `https://u:p@example.org/`); `https -> http` downgrade blocks even with `allowInsecureHttp: true`; `!allowPrivateNetworkLiterals` SSRF blocks (`169.254.169.%32%35%34`, `%6c%6f%63%61%6c%68%6f%73%74`, `0177.0.0.1`, `012.0.0.1`, `https://./ctx`, `0.0.0.0`, `localhost.`, `2130706433`, `0x7f.1`, `[::ffff:169.254.169.254]`, `[64:ff9b:1::a9fe:a9fe]`, `[64:ff9b:1:a9fe:00a9:fe00:0101:0101]`, `[2002:a9fe:a9fe::1]`); IDN / `:99999` `Iri.toUri()` `UnsupportedError` translation (including W3C §4.2 Step 21.3 `invalidScopedContext` barriers); comma-folded `"42, 42"` vs. `"42, 99"` `Content-Length`, `'Content-Encoding': 'gzip'` / `'identity, gzip'` payload length mismatch tolerance, `maxResponseBytes: null` `20+`-digit `Content-Length` rejection (`loadingDocumentFailed`), and `20+`-digit / mid-stream `maxResponseBytes` aborts (`JsonLdQuotaException(maxInputBytes)` without 64-bit `int` wraparound); end-to-end timeouts; `close()` / `closeInnerClient` / `StateError`; and `?api_key=SECRET` redaction on `ClientException`.

##### 26. [`./packages/jsonld/test/http_document_loader_vm_io_test.dart`](../../packages/jsonld/test/http_document_loader_vm_io_test.dart) (Create)

*   **Type / Scope:** `@TestOn('vm')` Real `dart:io` Loopback `HttpServer` Integration Suite
*   **Rationale & Proposed Changes:** Exercise `HttpDocumentLoader(allowInsecureHttp: true, allowPrivateNetworkLiterals: true)` over real TCP sockets against an ephemeral `127.0.0.1` `HttpServer` verifying live `IOClient` manual `301`/`303`/`307` redirect base updates, `200 OK` HTML `rel="alternate"` and non-JSON `200 OK` stream cancellation without reading large trailing bodies, premature-EOF `Content-Length` truncation detection, real socket abort on `timeout` (with zero unhandled `Zone` errors), and default blocking when `allowPrivateNetworkLiterals` or `allowInsecureHttp` is `false`.

#### Phase 5: W3C `compact` / `flatten` Conformance Suites (`1,177` Tests), Four-Profile Tree-Shaking & Documentation

*Phase 5 Checkpoint: Regenerate W3C suites (`(cd packages/jsonld && dart run tool/generate_w3c_jsonld_tests.dart)` against local [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/), provisioned if absent via `git clone https://github.com/w3c/json-ld-api specs/json-ld-api-main`; superseded in `0.3.0` by all-or-nothing dual-repository [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) + [`specs/json-ld-framing-main/`](../../specs/json-ld-framing-main/) presence per [jsonld_framing.md](./jsonld_framing.md#verification-plan)), then verify all commands in [Verification Plan](#verification-plan) exit `0`.*

##### 27. [`./packages/jsonld/tool/generate_w3c_jsonld_tests.dart`](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) (Modify)

*   **Type / Scope:** Offline W3C JSON-LD 1.1 Conformance Test Generator (`--check` Drift Gate)
*   **Rationale & Proposed Changes:**
    *   Add `_SuiteKind.compact` ([compact-manifest.jsonld](../../specs/json-ld-api-main/tests/compact-manifest.jsonld), asserting `expectedActiveCount: 234`) and `_SuiteKind.flatten` ([flatten-manifest.jsonld](../../specs/json-ld-api-main/tests/flatten-manifest.jsonld), asserting `expectedActiveCount: 55`), and update the aggregate `totalTests` guard from `888` to `1177`.
    *   Harvest manifest `rawEntry['context']` IRIs via `harvestIri` (capturing nested `@context`/`@import` references into `w3cJsonLdFixtures`), parse `option['compactArrays']` and `option['compactToRelative']` (both defaulting to `true`), pass manifest `context` fixtures via `JsonLdContextInput.json(w3cJsonLdFixtures[contextIri]!)`, and dispatch `flatten#t0044` to `flattenCompacted` / `flattenCompactedAsync`.
    *   Emit [w3c_compact_test.dart](../../packages/jsonld/test/w3c_compact_test.dart) and [w3c_flatten_test.dart](../../packages/jsonld/test/w3c_flatten_test.dart): keep primary `_emitFlattenSuiteFile` assertions at `allowBlankNodeBijection: false` (verifying canonical `_:b0`, `_:b1` relabeling on `flatten#t0045`), and on all positive `!c.ordered` `compact` and `flatten` cases emit secondary re-expansion assertions comparing `expand(JsonLdInput.parsed(actualSync), ...)` and `expand(JsonLdInput.parsed(actualAsync), ...)` against `expand(JsonLdInput.parsed(expected), ...)` under `JsonLdExpandOptions(baseIri: Iri.parse(c.baseOption ?? c.redirectToIri ?? c.inputIri), allowJsonNoncharacters: true)` via `jsonLdEquals(..., ordered: false)` (passing `allowBlankNodeBijection: true` on `flatten` re-expansion, including `flatten#t0044`).

##### 28. [`./packages/jsonld/test/w3c_jsonld_comparator.dart`](../../packages/jsonld/test/w3c_jsonld_comparator.dart) (Modify)

*   **Type / Scope:** W3C JSON-LD Structural & Blank-Node-Isomorphic Comparator Helper
*   **Rationale & Proposed Changes:** Preserve element ordering in `@context` arrays in addition to `@list` and `{"@type": "@json", "@value": ...}` when `ordered: false`, complementing the secondary re-expansion check on compacted outputs.

##### 29. [`./packages/jsonld/test/w3c_fixtures.dart`](../../packages/jsonld/test/w3c_fixtures.dart) (Modify)

*   **Type / Scope:** Generated Shared Deduplicated W3C Fixture Table
*   **Rationale & Proposed Changes:** Regenerate via [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) to include all [compact-manifest.jsonld](../../specs/json-ld-api-main/tests/compact-manifest.jsonld) and [flatten-manifest.jsonld](../../specs/json-ld-api-main/tests/flatten-manifest.jsonld) input, context, transitive import, and expected output fixtures alongside the `0.1.0` fixtures.

##### 30. [`./packages/jsonld/test/w3c_compact_test.dart`](../../packages/jsonld/test/w3c_compact_test.dart) (Create)

*   **Type / Scope:** Generated Multi-Runtime W3C JSON-LD 1.1 Compaction Conformance Suite (`234` Active Tests)
*   **Rationale & Proposed Changes:** Generate via [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) to run all `234` active W3C JSON-LD 1.1 Compaction positive and negative evaluation tests across both synchronous `compact` and asynchronous `compactAsync` on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 31. [`./packages/jsonld/test/w3c_flatten_test.dart`](../../packages/jsonld/test/w3c_flatten_test.dart) (Create)

*   **Type / Scope:** Generated Multi-Runtime W3C JSON-LD 1.1 Flattening Conformance Suite (`55` Active Tests)
*   **Rationale & Proposed Changes:** Generate via [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) to run all `55` active W3C JSON-LD 1.1 Flattening positive and negative evaluation tests across `flatten` / `flattenAsync` (`54` uncompacted tests) and `flattenCompacted` / `flattenCompactedAsync` (`#t0044`) on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 32. [`./packages/jsonld/test/tree_shaking_smoke_test.dart`](../../packages/jsonld/test/tree_shaking_smoke_test.dart) (Modify)

*   **Type / Scope:** `@TestOn('vm')` Four-Profile + HTTP Positive Control `dart compile js -O1` Dead-Code-Elimination Smoke Test
*   **Rationale & Proposed Changes:**
    *   Split each profile into its own `test(...)` case (so `dart compile js -O1` invocations do not contend for a single `2`-minute test timeout) and exercise runtime-instantiated `Converter` variables (`JsonLdEncoder`, `JsonLdValueEncoder`) so `dart2js -O1` cannot scalar-replace monomorphic `const` call sites.
    *   Verify across compiled JS outputs:
        1. Tier 1A encode-only programs (`fromRdf`, `JsonLdEncoder`, `jsonld.encode`, `JsonLdValueEncoder`) omit `ContextProcessingStepper`, `ExpansionStepper`, `CompactionStepper`, `InverseContext`, `NodeMapGenerator`, `InMemoryDocumentLoader`, `JcsCanonicalizer`, `JcsException`, `HttpDocumentLoader`, `ClientException`, and `StreamedResponse`;
        2. Decode-only programs (`toRdf` / `JsonLdDecoder`) omit `CompactionStepper`, `InverseContext`, `HttpDocumentLoader`, `ClientException`, and `StreamedResponse`;
        3. `compactFromRdf` + `compactFromRdfAsync` + `JsonLdValueEncoder` programs omit `ExpansionStepper`, `NodeMapGenerator`, `JcsCanonicalizer`, `JcsException`, `HttpDocumentLoader`, `ClientException`, and `StreamedResponse`;
        4. Offline `compact` / `flatten` programs retain `CompactionStepper` and `InverseContext` while omitting `HttpDocumentLoader`, `ClientException`, and `StreamedResponse`;
        5. A positive control invoking `HttpDocumentLoader().call` retains `HttpDocumentLoader`, `ClientException`, and `StreamedResponse`.

##### 33. [`./packages/jsonld/example/jsonld_example.dart`](../../packages/jsonld/example/jsonld_example.dart) (Modify)

*   **Type / Scope:** Runnable Package Example
*   **Rationale & Proposed Changes:** Extend the offline runnable example to demonstrate `compact`, `compactFromRdf`, `flatten`, `flattenCompacted`, `JsonLdValueEncoder(indent: '  ')`, and `InMemoryDocumentLoader.withAsyncFallback`.

##### 34. [`./packages/jsonld/README.md`](../../packages/jsonld/README.md) (Modify)

*   **Type / Scope:** Package Documentation
*   **Rationale & Proposed Changes:**
    *   Document `compact` / `compactAsync`, `compactFromRdf` / `compactFromRdfAsync`, `flatten` / `flattenAsync`, `flattenCompacted` / `flattenCompactedAsync`, `const JsonLdValueEncoder({this.indent})` (totality over processor outputs vs. `package:rfc8785` `jcsIJson` for strict RFC 7493 I-JSON serialization), `InMemoryDocumentLoader` fallback helpers (including exact-key `#fragment` miss behavior), and the four web tree-shaking profiles.
    *   Document `package:jsonld/http_loader.dart`: `HttpDocumentLoader` defaults, `maxResponseBytes` vs. `JsonLdQuotas.maxInputBytes`, DNS-rebinding SSRF mitigations (`InMemoryDocumentLoader` pinned catalogs, `allowUrl` host allowlists, and socket- or proxy-level DNS egress filtering), origin-scoped auth via `http.BaseClient`, and `BrowserClient` CORS-safelisted default headers + `window.fetch` `BaseResponseWithUrl` redirect tracking.

##### 35. [`./packages/jsonld/CHANGELOG.md`](../../packages/jsonld/CHANGELOG.md) (Modify)

*   **Type / Scope:** Package Release History (`0.2.0`)
*   **Rationale & Proposed Changes:** Prepend `## 0.2.0` documenting W3C JSON-LD 1.1 Compaction and Flattening (`1,177` active W3C tests), `compactFromRdf` / `compactFromRdfAsync`, `JsonLdValueEncoder`, `InMemoryDocumentLoader` fallback helpers, opt-in `package:jsonld/http_loader.dart` (`HttpDocumentLoader`), and narrowed `on Exception` loader catches allowing `Error` instances (such as post-`close()` `StateError`) to propagate unwrapped.

##### 36. [`./README.md`](../../README.md) (Modify)

*   **Type / Scope:** Workspace Root Documentation & Design Index
*   **Rationale & Proposed Changes:** Update the `package:jsonld` summary row in `## Packages` to reflect `0.2.0` capabilities and register `` * [`docs/designs/jsonld_compaction_flattening_http.md`](./docs/designs/jsonld_compaction_flattening_http.md) — Architecture and implementation specification for `package:jsonld` `0.2.0` (Compaction, Flattening, and opt-in HTTP document loader). `` under `## Design Documents`.

### Verification Plan

*   **Workspace Dependency Resolution, Static Analysis & Formatting (from workspace root):**
    *   `dart pub get`
    *   `dart analyze --fatal-infos` (`0` errors, warnings, or infos)
    *   `dart format --output=none --set-exit-if-changed packages/jsonld`
*   **W3C Conformance Codegen Drift, API Documentation, [.pubignore](../../packages/jsonld/.pubignore) & Example Checks:**
    *   `(cd packages/jsonld && dart run tool/generate_w3c_jsonld_tests.dart --check)` (`0` drift across all six committed W3C suites and [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart) when local [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) is present in `0.2.0`, or exits `0` with a skip notice on clean offline checkouts where git-ignored [`specs/`](../../specs/) is absent; superseded in `0.3.0` by all-or-nothing dual-repository [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) + [`specs/json-ld-framing-main/`](../../specs/json-ld-framing-main/) validation per [jsonld_framing.md](./jsonld_framing.md#verification-plan))
    *   `(cd packages/jsonld && dart doc --dry-run)` (`0` broken links, ambiguous re-exports, or unresolved doc references across [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) and [http_loader.dart](../../packages/jsonld/lib/http_loader.dart))
    *   `(cd packages/jsonld && dart run example/jsonld_example.dart)`
    *   `grep -qxF 'tool/' packages/jsonld/.pubignore && grep -qxF 'test/w3c_*.dart' packages/jsonld/.pubignore` (`dart pub publish --dry-run` is deferred while sibling workspace dependencies `iri`, `xsd`, `rfc8785`, and `rdf_dart` remain unpublished on `pub.dev`)
*   **Multi-Runtime Conformance, HTTP Transport, Security & Tree-Shaking Suites (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`):**
    *   `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` — executes all Tier 0, `fromRdf`, context/loader, `CompactionStepper`, `compact*`/`compactFromRdf*`/`flatten*`/`flattenCompacted*`, `HttpDocumentLoader` (`MockClient` + custom `BaseResponseWithUrl` `http.BaseClient` multi-runtime + `@TestOn('vm')` `dart:io` loopback `HttpServer`), four-profile `dart compile js -O1` tree-shaking, stack-safety (`>= 5,000` depth), `InverseContext` memoization, quota, redaction-canary, and `1,177` generated W3C JSON-LD 1.1 conformance tests (`371` `expand` + `449` `toRdf` + `53` `fromRdf` + `15` `remote-doc` + `234` `compact` + `55` `flatten`).
*   **Static Import-Graph Hygiene Checks:**
    *   `! grep -rnE --exclude=http_loader.dart --exclude-dir=http "^\s*(///\s*@docImport|import|export)\s+['\"]package:http/" packages/jsonld/lib/` (confirming `package:http` appears exclusively in [http_loader.dart](../../packages/jsonld/lib/http_loader.dart) and [`lib/src/http/`](../../packages/jsonld/lib/src/http/))
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(jsonld\.dart|http_loader\.dart|http/|compact_processor\.dart|flatten/|expansion_stepper\.dart|node_map/|to_rdf/|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/|package:http/)" packages/jsonld/lib/src/compact/compaction_stepper.dart packages/jsonld/lib/src/compact/inverse_context.dart packages/jsonld/lib/src/compact/compact_from_rdf.dart packages/jsonld/lib/src/compact/compact_options.dart` (confirming expansion-free Compaction and `compactFromRdf*` boundaries)
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(jsonld\.dart|http_loader\.dart|http/|compact/|flatten/|context/|expand/|node_map/|to_rdf/|loader/|input\.dart|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/|package:http/)" packages/jsonld/lib/src/from_rdf/ packages/jsonld/lib/src/codec/jsonld_encoder.dart` (confirming Tier 1A purity)
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(jsonld\.dart|http_loader\.dart|http/|compact/|flatten/|context/|expand/|node_map/|to_rdf/|from_rdf/|jsonld_encoder\.dart|loader/|input\.dart|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/|package:http/)" packages/jsonld/lib/src/codec/jsonld_value_encoder.dart packages/jsonld/lib/src/exception.dart packages/jsonld/lib/src/quotas.dart packages/jsonld/lib/src/collation/ packages/jsonld/lib/src/json/ packages/jsonld/lib/src/iri/` (confirming Tier 0 purity)

--------------------------------------------------------------------------------

*Drafted with EGM*
