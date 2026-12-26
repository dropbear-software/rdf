# W3C JSON-LD 1.1 Framing (`package:jsonld` `0.3.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-12-23

--------------------------------------------------------------------------------

## Overview

Milestones 1 and 2 (`0.1.0` in [jsonld.md](./jsonld.md) and `0.2.0` in [jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md)) of `package:jsonld` ([`packages/jsonld`](../../packages/jsonld/)) implemented four of the five World Wide Web Consortium (W3C) JavaScript Object Notation for Linked Data (JSON-LD) 1.1 operation families (`five` of the `six` W3C `JsonLdProcessor` methods) across the Native Dart Virtual Machine (VM, `vm:kernel`), JavaScript (JS, `chrome:dart2js`), and WebAssembly (Wasm, `chrome:dart2wasm`): Expansion (`expand` / `expandAsync`), Resource Description Framework (RDF) conversion (`toRdf` / `toRdfAsync` and `fromRdf`), Compaction (`compact` / `compactAsync` and `compactFromRdf` / `compactFromRdfAsync`), and Flattening (`flatten` / `flattenAsync` and `flattenCompacted` / `flattenCompactedAsync`), alongside an opt-in Hypertext Transfer Protocol (HTTP) document loader (`package:jsonld/http_loader.dart`). All `1,177` active `0.1.0` and `0.2.0` W3C JSON-LD 1.1 conformance tests pass across all three runtimes.

However, `0.2.0` cannot reshape how graph nodes are nested relative to one another. Compaction shortens Internationalized Resource Identifier (IRI) keys and values while keeping whatever parent-child nesting the input document happened to use, and Flattening (as well as `fromRdf` and `compactFromRdf`) collapses all relationships into a flat list of one-level node objects connected only by `{"@id": "..."}` node references. Applications consuming Linked Data from external sources, SPARQL Protocol and RDF Query Language (SPARQL, [`packages/sparql`](../../packages/sparql/)) `CONSTRUCT` / `DESCRIBE` queries, or embedded RDF quad stores (`package:oxigraph`, [`packages/oxigraph`](../../packages/oxigraph/)) cannot assume a stable JSON tree shape unless they can run **W3C JSON-LD 1.1 Framing**: taking a graph of linked records and a declarative JSON template (a *Frame*) that selects matching root records, embeds related records inline up to a controlled policy, supplies default or `null` values for missing fields, and compacts the resulting tree under the frame's `@context`.

This document specifies Milestone 3 (`0.3.0`) of `package:jsonld` (`sdk: ^3.14.0`), adding W3C [JSON-LD 1.1 Framing](https://www.w3.org/TR/json-ld11-framing/) (local snapshot: [JSON-LD 1.1 Framing.html](../../specs/JSON-LD%201.1%20Framing.html)) (`frame`, `frameAsync`, `frameFromRdf`, `frameFromRdfAsync`, `JsonLdEmbed`, `JsonLdFrameOptions`, and `JsonLdFrameFromRdfOptions`) directly to `package:jsonld/jsonld.dart` to complete all five W3C JSON-LD 1.1 operation families (`all six` W3C `JsonLdProcessor` methods; `1,250` active W3C 1.1 tests across VM, JS, and Wasm). Because none of the packages in the `egm_rdf` workspace have been published to `pub.dev` yet, `0.3.0` drops the earlier `0.1.0` / `0.2.0` reservation of a separate `package:jsonld/framing.dart` barrel so `package:jsonld/jsonld.dart` exposes all five W3C JSON-LD 1.1 operation families from one core import while `package:jsonld/http_loader.dart` remains the sole opt-in barrel for `package:http`. Local `../../specs/` links in this document reference git-ignored specification and W3C test-suite snapshots paired with canonical upstream URLs in [Additional Resources](#additional-resources).

### Impact, Cost, and Scope

*   **Objectives:** Let Dart applications project W3C JSON-LD 1.1 documents and RDF 1.1 `Dataset`s (within configured resource quotas) into a predictable nested JSON object layout defined by a template object. The engine selects only records matching the template, nests related child records inline without infinite loops on circular links, fills in fallback values for missing fields, and runs identically on native servers, mobile/desktop apps, browsers, and WebAssembly with zero new external dependencies.
*   **State of the Art and Current Limits:** `package:jsonld` `0.2.0` supports `expand`, `toRdf`, `fromRdf`, `compact`, `compactFromRdf`, `flatten`, and `flattenCompacted`. None of those operations can re-root or re-nest a graph: `fromRdf`, `compactFromRdf`, and `flattenCompacted` always emit flat one-level node lists or objects whose related entities remain unembedded `@id` node references, while `compact` preserves arbitrary sender-chosen nesting (for example, a `Book` embedded inside an `Author` versus an `Author` embedded inside a `Book`). Callers today must write custom graph-walking, cycle-breaking, and blank-node cleanup code by hand on top of `flatten` or `fromRdf` output.
*   **New Approach:**
    1. *Single core barrel (`package:jsonld/jsonld.dart`) and five-tier acyclic internal module graph:* Export `frame` / `frameAsync` (JSON-LD input + JSON-LD frame -> `Map<String, Object?>`) and `frameFromRdf` / `frameFromRdfAsync` (RDF 1.1 `Dataset` from [`packages/rdf_dart`](../../packages/rdf_dart/) + JSON-LD frame -> `Map<String, Object?>`) from [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) while isolating the Framing engine in a top-level internal layer (`Tier 1D`, [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/)) with zero upward imports from [`expand/`](../../packages/jsonld/lib/src/expand/), [`node_map/`](../../packages/jsonld/lib/src/node_map/), [`compact/`](../../packages/jsonld/lib/src/compact/), or [`from_rdf/`](../../packages/jsonld/lib/src/from_rdf/), preserving dead-code elimination (tree-shaking) for non-framing web builds.
    2. *Iterative `O(1)`-stack Framing and quota-bounded memoized Frame Matching:* Implement W3C Framing, Frame Matching, Value Pattern Matching, List Pattern Matching, single-reference blank-node `@id` pruning, and post-compaction `@preserve` / `@null` cleanup on explicit heap-allocated cursor stacks (`0` recursive Dart call-stack growth). Memoize `(graph, subject, subframe, requireAll)` match outcomes and full-graph matched subject slices across a quota-bounded per-call cache (`O((|V| + |E|) * |F|)` with cycle-taint tracking) so deep node-pattern lookahead and repeated `@included` / `@graph` subframes cannot trigger exponential `O(|V| * D^K)` or quadratic `O(|V|^2)` CPU/heap blowups even when zero output nodes match, and build a lazy linear `O(|V| + |E|)` reverse-edge index per graph on first `@reverse` use.
    3. *Direct `1,000,000`-quad `Dataset` framing (`frameFromRdf*`) with zero-copy single-graph `@merged` aliasing and read-only leaf value passthrough:* Convert `Dataset` instances directly from RDF into W3C subject maps prior to any async suspension point without running JSON-LD expansion on the data graph or hitting `JsonLdInput.parsed`'s `166,667`-quad container ceiling, leave Tier 1A [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) and Tier 1B [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart) untouched, alias `@merged` directly to `@default` when no named graphs exist, and pass value maps into framing results read-only by reference.
    4. *Dual-input base-IRI separation and single-layer DAG amplification budgets:* Decouple the frame's context-resolution base URL from the data document's relative-compaction base IRI (`null` on `Dataset` inputs) via a 3-state `@base` disposition field on immutable `ActiveContext` instances (restored recursively across `"@propagate": false` rollback chains), and bound `@embed: @always` diamond-DAG node, `@type`-slot, value-slot, `@default`, and `@type: @json` memory amplification alongside `|V| * |F|` match probes inside the framing layer under `JsonLdQuotas.maxExpandedNodes` (`500,000` extra units above the pre-merge input graph baseline) and `JsonLdQuotas.maxNestingDepth` (`512`).
*   **Audience and Impact:**
    1. *W3C Verifiable Credential, ActivityPub, and Schema.org API consumers:* Project incoming JSON-LD payloads with unpredictable sender nesting or flat `@graph` arrays into a single canonical tree layout before domain deserialization.
    2. *RDF 1.1 `Dataset`, SPARQL, and `package:oxigraph` applications:* Turn flat triple/quad query results up to `1,000,000` quads directly into nested JSON-LD API responses via `frameFromRdf` / `frameFromRdfAsync` + `jsonLdValueEncoder`.
    3. *Standards completeness for `package:jsonld`:* Completes all five W3C JSON-LD 1.1 operation families (`expand`, `compact`, `flatten`, `frame`, and `toRdf` / `fromRdf`) prior to initial `pub.dev` publication.
*   **Risks and Payoffs:** Principal engineering risks are ten W3C JSON-LD 1.1 Framing specification prose errata where literal HTML algorithm steps contradict official W3C Framing 1.1 conformance tests (detailed in [The Problem](#the-problem) Item 3), alongside exponential or bilinear diamond-DAG CPU/RAM amplification under deep node patterns, repeated `@included` passes, and `@embed: @always`. Resolving these upfront raises automated multi-runtime conformance from `1,177` to `1,250` active W3C JSON-LD 1.1 tests (`+73` `frame`).
*   **Resource and Bundle Cost:** `0` new external or workspace dependencies; `0` changes to `package:iri` `1.0.0` ([`packages/iri`](../../packages/iri/)), `package:rfc8785` `1.0.0` ([`packages/rfc8785`](../../packages/rfc8785/), RFC 8785 JSON Canonicalization Scheme, JCS), [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart), [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart), [value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart), [lax_iri_resolver.dart](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart), `JsonLdException`, or `JsonLdQuotas` fields; `0` bytes added to Tier 1A encode-only (`fromRdf`, `JsonLdEncoder`, `jsonLdValueEncoder`) web bundles; full dead-code elimination of [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/) across `toRdf`, `compact*`, `compactFromRdf*`, and `flatten*` web bundles; and elimination of [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) (`764` lines) from pure JSON-LD `frame*` web bundles.
*   **Timeline and Phased Roadmap:** Structured across four incremental buildable phases touching `27` files (`20` modified, `7` created):
    1. *Phase 1:* `LoadDocumentOptions.frameOptions` (`JsonLdProfiles.frame`), 3-state root `@base` disposition tracking and `previousContext` base restoration in [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart) and [context_stepper.dart](../../packages/jsonld/lib/src/context/context_stepper.dart), parameterized single-pass Frame Expansion in [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart), and `@preserve`, dual-base raw compaction, and `@type: @json` container-shielding support in [compaction_stepper.dart](../../packages/jsonld/lib/src/compact/compaction_stepper.dart);
    2. *Phase 2:* Tier 1D [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/) ([frame_options.dart](../../packages/jsonld/lib/src/frame/frame_options.dart) and [framing_engine.dart](../../packages/jsonld/lib/src/frame/framing_engine.dart) covering symmetric pre-merge graph baseline accounting, `Merge Node Maps`, quota-bounded memoized `O(1)`-stack Frame/Value/List Matching, cursor-indexed Framing, lazy `O(|V| + |E|)` `@reverse` indexing, blank-node `@id` pruning, and `@type: @json`-safe post-compaction `@preserve` / `@null` / `omitGraph` root assembly);
    3. *Phase 3:* Top-level `frame` / `frameAsync` ([frame_processor.dart](../../packages/jsonld/lib/src/frame/frame_processor.dart)), `frameFromRdf` / `frameFromRdfAsync` ([frame_from_rdf.dart](../../packages/jsonld/lib/src/frame/frame_from_rdf.dart)), and `package:jsonld/jsonld.dart` exports + multi-runtime integration/security tests;
    4. *Phase 4:* Dual-repository W3C test generator update ([generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) -> [w3c_frame_test.dart](../../packages/jsonld/test/w3c_frame_test.dart), `1,250` active W3C 1.1 tests), `Six-Profile + HTTP Positive Control` `dart compile js -O1` tree-shaking verification, and documentation / supersession banners.
*   **Metrics and Exams:**
    *   *Mid-implementation exams:*
        *   Phase 1 passes `frameExpansion: true` (`@id`/`@type` blank-node rejection, `@embed`/boolean flag domains, `@default: "@null"`, value/list-pattern `@default` & `@omitDefault`, pre-unwrap `@graph` detection) and `CompactionStepper` `@preserve` / dual-base (including `"@propagate": false`, remote `"@context": null`, and `[null, {"@base": "sub/"}]`) unit tests across `vm`, `dart2js`, and `dart2wasm`.
        *   Phase 2 passes standalone `FramingEngine` unit tests covering `>= 5,000`-depth stack safety (including nested `@list`-of-`@list`s, with `maxNestingDepth: null`), cyclic `<g> <p> "v" <g>` named-graph termination, cycle-taint-safe memoized `Frame Matching`, full-graph `@included` slice caching, `|V| * |F|` match-probe ceiling enforcement, and `@embed: @always` node + value-slot + `@type: @json` + `@default` amplification ceiling enforcement.
        *   Phase 3 passes `frame*` and `1,000,000`-quad `frameFromRdf*` parity (across literal, typed-subject, and IRI-edge workloads), dual-remote base-IRI (including relative inline `@base`, `"@propagate": false`, and `"@context": null`), and plain-JSON `Link` `#context` composition tests.
    *   *Final exams:* `0` issues under workspace `dart analyze --fatal-infos` and `dart doc --dry-run`, `0` drift under `dart run tool/generate_w3c_jsonld_tests.dart --check`, `100%` pass rate across all `1,250` active W3C JSON-LD 1.1 tests (`371` `expand`, `449` `toRdf`, `53` `fromRdf`, `15` `remote-doc`, `234` `compact`, `55` `flatten`, `73` `frame`) across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, and `100%` pass rate across all `7` compiled JS tests (`6` DCE profiles + `1` HTTP positive control) in [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart).

--------------------------------------------------------------------------------

## The Problem

Developers building JSON-LD consumers and RDF 1.1 `Dataset` query pipelines on `package:jsonld` `0.2.0` face six concrete technical barriers:

1. **No Graph Re-Rooting, Subgraph Embedding, or Declarative Projection Engine:**
    *   A single RDF graph or JSON-LD document can be serialized into many equivalent JSON trees (`Library -> Book -> Chapter`, `Chapter -> @reverse -> Book`, or a flat `@graph` list of three sibling objects). `compact` preserves the input's existing nesting, while `flattenCompacted`, `fromRdf`, and `compactFromRdf` always emit flat one-level node tables with `{"@id": "..."}` stubs.
    *   Without W3C JSON-LD 1.1 Framing, callers cannot declaratively filter top-level subjects by `@type`, `@id`, or deep property/value/list patterns, control inline object embedding (`@once`, `@always`, `@never`), project incoming edges via `@reverse`, scope across `@merged` versus `@default` and named `@graph` subgraphs, synthesize fallback `@default` or `null` properties (`@explicit`, `@omitDefault`, `@requireAll`), or prune unreferenced blank-node `@id` keys.
2. **`Dataset`-to-Framed-JSON Conversion Hits `166,667`-Quad Ingress Caps and Redundant Expansion:**
    *   In `package:rdf_dart`, `package:sparql`, and `package:oxigraph` workflows, `fromRdf(dataset)` emits flat subject arrays up to `defaultMaxQuads = 1,000,000`, making Framing the primary way to project RDF `Dataset` results into nested domain JSON objects.
    *   Without dedicated `frameFromRdf` / `frameFromRdfAsync` entry points, feeding `fromRdf(dataset)` back into `frame(JsonLdInput.parsed(...), frame)` trips `normalizeParsedJsonValue`'s `defaultMaxExpandedNodes = 500,000` container limit around `~166,667` single-property quads and wastes CPU/memory re-running `ExpansionStepper` over already-expanded maps; conversely, naive `Merge Node Maps` clones `@default` unnecessarily when no named graphs exist.
3. **Ten W3C JSON-LD 1.1 Framing Specification Prose Errata Contradict Official Conformance Tests:**
    *   Implementing the published HTML algorithm steps in [JSON-LD 1.1 Framing.html](../../specs/JSON-LD%201.1%20Framing.html) and [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html) verbatim causes failures or infinite recursion across active W3C JSON-LD 1.1 tests in [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld):
        *   *(a) Root top-level `uniqueEmbeds` retention vs. `@graph` / `@included` Step 4.2 deduplication:* In JSON-LD 1.0, retaining `uniqueEmbeds` across root top-level (`activeProperty == null && !embedded`) matches caused Framing §4.1 Step 4.2 to skip top-level subjects embedded in earlier root results (breaking `#t0013`–`#t0015` and `#t0019`); conversely, disabling Step 4.2 globally or resetting `uniqueEmbeds` on `!embedded` named-`@graph` / `@included` passes duplicates subjects already embedded within the same named `@graph` (`#tg010`) or `@included` pass (`#tin01`–`#tin03`);
        *   *(b) `@included` infinite recursion typo:* Framing §4.1 Step 4.6 passes the enclosing `frame` instead of iterating each subframe in `frame['@included']` (`#tin01`–`#tin03`);
        *   *(c) Pre-compaction `@preserve` unwrap contradiction:* Framing §5.1 Step 18 unwraps `@preserve` *before* calling `compact()` (Step 19), contradicting W3C JSON-LD 1.1 API §6.1 Step 12.4 and §6.2 Step 4.2 and breaking term selection and `@container: @set` / `@null` handling (`#t0051`, `#t0061`, `#t0063`);
        *   *(d) Value Pattern `"or null"` bug & missing output value filter:* Framing §4.3 Steps 3.2–3.3 match non-null `@type` / `@language` whenever the pattern omits `@type` / `@language` (breaking `#t0045`), omit `@direction`, and Framing §4.1 Step 4.7.3.3 omits output-side value/node/list filtering (`#t0045`, `#t0065`, `#t0066`);
        *   *(e) Omitted `@list` pattern matching & mixed-list subframe typo:* Framing §4.2 omits `@list` matching (`#t0056`–`#t0058`, `#t0067`), treats value/list subframes as empty wildcard node frames (`#t0057`), and §4.1 Step 4.7.3.1.1 reads `frame['@list']` instead of `frame[property][0]['@list'][0]`;
        *   *(f) Missing `@type` `@default` emission & Steps 4.7.4–4.7.6 nested inside Step 4.7 loop:* Framing §4.1 Step 4.7.4 excludes `@type` (`#t0064`, while `@type` default maps must also be ignored during §4.2 Frame Matching) and nests Steps 4.7.4–4.7.6 inside the per-property `node` loop;
        *   *(g) Frame Matching `@id` Step 2.1.2 `@type` reference, hard-veto short-circuits, & child `@requireAll`:* Framing §4.2 Step 2.1.2 references `@type` / `match none` under `@id`, allows early `requireAll: false` short-circuits past `match none` vetoes (`#t0023`, `#t0034`), depends on key encounter order for `@default`-only bootstrapping (`#t0025`), and ignores child `nodePattern['@requireAll']` in Step 2.9.2;
        *   *(h) String boolean flags, `@default: "@null"`, & `@type: @json` wildcards:* `#tg005` and `#tg008` pass `"@omitDefault": "true"` as a JSON string, `#t0063` expands `"@default": "@null"` / `["@null"]`, and `#t0069` uses `{"@value": {}, "@type": "@json"}` as a wildcard;
        *   *(i) Single-key top-level `@graph` erasure (`#tg010`):* `ExpansionStepper`'s `expand()` Step 8 unwraps single-entry `{'@graph': [...]}` root maps, erasing the top-level `@graph` signal needed to set `frameDefault = true` in `#tg010`;
        *   *(j) Self-describing named-graph infinite recursion & cross-graph cycle keys:* Removing `graph stack` in W3C Framing 1.1 while Step 4.5.3 sets `embedded = false` causes valid 1-quad self-describing RDF named graphs (`<g> <p> "v" <g> .`) to recurse infinitely, while graph-unqualified ancestor sets false-positive on same-IRI subjects across named graphs (`#t0048`, `#tg010`).
4. **Dual-Input Base-IRI Conflicts and Plain-JSON `Link` `#context` Divergence:**
    *   `frame(input, frame)` is the first `package:jsonld` operation ingesting two full JSON-LD documents that may originate from **two distinct remote URLs** (`remoteInputUrl` vs. `remoteFrameUrl`). `0.2.0`'s `CompactionStepper` accepts only one `remoteDocumentUrl` for both resolving relative `@context` imports / relative inline `@base` directives and relativizing output node `@id`s; using `remoteInputUrl` misresolves relative `@context` URLs or relative `@base` directives inside `frame` (or crashes with `invalidBaseIri` when `input` has no document URL), while using `remoteFrameUrl` wrongly relativizes data node IRIs against the frame's host.
    *   When a plain-JSON (`application/json`) remote `frame` supplies both an [RFC 8288](https://www.rfc-editor.org/rfc/rfc8288) HTTP `Link` `#context` header (`RemoteDocument.contextUrl`, surfaced on plain-JSON responses via `ConsumedRemoteDocument.effectiveContextUrl` in [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart)) and an inline `@context`, evaluating both during compaction while emitting only inline `@context` produces a framed document that cannot re-expand terms compacted via `contextUrl`.
5. **Acyclic Diamond-DAG & Bilinear Matching CPU/Memory Amplification Under Untrusted Frames and Graphs:**
    *   In `0.1.0` and `0.2.0`, expanded JSON-LD structures are trees where each input container is visited once. In Framing, non-cyclic diamond DAGs (`#tg009`) and multi-subframe `@included` arrays intentionally bypass ancestor circular-reference checks:
        *   Under deep node-pattern lookahead (`#t0035`), unmemoized `Frame Matching` over an `82`-node diamond DAG (`< 4 KiB` JSON) with a `40`-level failing pattern runs `2^40 > 10^12` comparisons while allocating `0` output maps; even with memoization, pairing `50,000` subjects with `50,000` `@included` subframes (`|V| * |F|`) allocates `2.5` billion memoization entries on zero-output workloads unless match probes are quota-bounded, and repeated `!embedded` `@included` / `@graph` passes rescan `subjectMap` `O(|V|^2)` times unless full-graph matched slices are cached.
        *   Under `@embed: @always`, a `60`-node diamond DAG expands to `2^30` output maps; a `19`-level diamond DAG sharing one leaf node with `50,000` string values or `50,000` `@type` IRIs appends `6.55`–`13.1` billion list slots (`> 100 GiB` across Framing and Compaction) if leaf value or `@type` slots are uncharged; and re-embedding a shared node carrying a `30,000`-container `@type: @json` literal or deep `@default` subtree `50,000` times causes `CompactionStepper` to deep-clone `1.5` billion JSON containers (`~45 GiB` RAM) unless container weights are charged on every emission.
        *   Naive `@reverse` evaluation scans the entire `subjectMap` per matched node (`O(|V|^2)` across `500,000`-subject graphs).
6. **Barrel Fragmentation vs. Web Dead-Code Elimination and Dual-Repository Conformance Codegen:**
    *   Splitting Framing into a third `package:jsonld/framing.dart` barrel fragments imports even though Framing introduces zero external dependencies, yet adding `frameExpansion` to `ExpansionStepper` and `@preserve` to `CompactionStepper` must not pull [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/) into encode-only, `toRdf`, `compactFromRdf*`, or `compact*`/`flatten*` web bundles (or pull [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) into pure JSON-LD `frame*` bundles).
    *   Meanwhile, [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) currently hardcodes a single W3C repository root (`https://w3c.github.io/json-ld-api/tests/` -> [`specs/json-ld-api-main`](../../specs/json-ld-api-main/)), whereas W3C Framing tests live under a second repository root (`https://w3c.github.io/json-ld-framing/tests/` -> [`specs/json-ld-framing-main`](../../specs/json-ld-framing-main/)) that cross-references `json-ld-api/tests/context.jsonld`.

--------------------------------------------------------------------------------

## Goals

*   **Complete W3C JSON-LD 1.1 Framing Conformance (`1,250` Cumulative Active Tests Across 3 Runtimes):**
    *   Implement W3C JSON-LD 1.1 Frame Expansion, Merge Node Maps, Framing (§4.1), Frame Matching (§4.2), Value Pattern Matching (§4.3), List Pattern Matching, single-reference blank-node `@id` pruning (§5.1 Step 17), in-compaction `@preserve` (API §6.1 Step 12.4 and §6.2 Step 4.2), post-compaction `@preserve` / `@null` cleanup (§5.1 Step 20), and `omitGraph` root assembly (§5.1 Step 21).
    *   Pass all `73` active JSON-LD 1.1 tests in [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld) (`92` total minus `19` skipped `json-ld-1.0` tests, verified with exact `allowBlankNodeBijection: false` blank-node label comparison in [w3c_frame_test.dart](../../packages/jsonld/test/w3c_frame_test.dart)) alongside all `1,177` existing `0.1.0`/`0.2.0` tests (`1,250` active W3C 1.1 tests total) offline across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   Codify and enforce all ten W3C JSON-LD 1.1 Framing errata resolutions in favor of official W3C 1.1 conformance test expectations.
*   **Unified `package:jsonld/jsonld.dart` Public Surface & `1,000,000`-Quad `Dataset` Framing:**
    *   Export `frame`, `frameAsync`, `frameFromRdf`, `frameFromRdfAsync` (all accepting `JsonLdInput frame` and returning `Map<String, Object?>`), `JsonLdEmbed` (`always`, `once`, `never`, with `final String keyword`), `JsonLdFrameOptions`, and `JsonLdFrameFromRdfOptions` directly from [jsonld.dart](../../packages/jsonld/lib/jsonld.dart), superseding the `0.1.0`/`0.2.0` `package:jsonld/framing.dart` reservation while keeping `JsonLdException`, `JsonLdErrorCode`, `JsonLdQuotas`, `JsonLdQuotaKind`, `package:iri` `1.0.0`, and `package:rfc8785` `1.0.0` unchanged.
    *   Advertise `JsonLdProfiles.frame` (`http://www.w3.org/ns/json-ld#frame`) via `LoadDocumentOptions.frameOptions` when dereferencing remote frame IRIs.
    *   Frame RDF 1.1 `Dataset` instances up to `defaultMaxQuads = 1,000,000` (across literal, IRI-edge, and typed-subject workloads) in `frameFromRdf` / `frameFromRdfAsync` via [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) -> [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart) with exact `frame(JsonLdInput.json(JsonLdEncoder(..., ordered: false, preserveBlankNodeLabels: false).convert(dataset)), frame)` output and blank-node parity, zero-copy single-graph `@merged` aliasing, and read-only value-object passthrough.
*   **`O(1)` Call-Stack Safety, Polynomial Matching/Reverse Bounds, and Single-Layer DAG Amplification Quotas:**
    *   Execute Frame Expansion, Framing, Frame Matching, List Pattern Matching, blank-node `@id` pruning, Compaction, and `@preserve` / `@null` cleanup in `O(1)` native call-stack space (`>= 5,000`-depth verified across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, `0` `Future` allocations on synchronous `frame` and `frameFromRdf`).
    *   Guarantee cycle-taint-safe `O((|V| + |E|) * |F|)` `Frame Matching` memoization, `O(K)` cached full-graph Step 3 subject slices across repeated `@included` / `@graph` passes, `O(|V| + |E|)` lazy per-graph `@reverse` indexing (`0` overhead when `@reverse` is unused), and finite termination on cyclic data graphs and self-describing named graphs (`<g> <p> "v" <g>`).
    *   Enforce `JsonLdQuotas.maxNestingDepth` (`512` default) on cursor-indexed tree depth (independent of sibling count) and two independent Framing-stage `baselineGraphUnits + quotas.maxExpandedNodes!` ceilings (`500,000` extra units default, computed prior to `mergeNodeMaps` when `quotas.maxExpandedNodes != null`, with stage-identifying `JsonLdQuotaException` messages)—one bounding `|V| * |F|` match-probe / memoization entries and one bounding emitted Framing containers, `@type` and property/list item slots, injected `@default` subtree weights, and emitted `@type: @json` subtree weights—while sharing one `InputByteBudget` ([json_parser.dart](../../packages/jsonld/lib/src/json/json_parser.dart)), `SessionContextCache` ([document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart)), and `ContextEvaluationBudget` ([context_stepper.dart](../../packages/jsonld/lib/src/context/context_stepper.dart)) per call (`validateQuotas` in [quotas.dart](../../packages/jsonld/lib/src/quotas.dart)).
*   **Dual-Input Base-IRI Precision & Preserved Multi-Profile Web Dead-Code Elimination:**
    *   Resolve relative remote `@context` / `@import` URLs in `frame` against `remoteFrameUrl ?? options.baseIri` and relative inline `@base` directives in `frame` against `options.baseIri ?? remoteFrameUrl`, restore post-context relative output node compaction (including across `"@propagate": false` rollback contexts) to `options.baseIri ?? remoteInputUrl` when `@base` was untouched or `remoteInputUrl ?? options.baseIri` when reset by `"@context": null` (`null` in `frameFromRdf*` when `options.baseIri == null`), and compose plain-JSON `ConsumedRemoteDocument.effectiveContextUrl` + inline `rawFrame['@context']` identically across Compaction and emitted `'@context'`.
    *   Verify via `dart compile js -O1` in [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) that Profiles 1–4 dead-code-eliminate [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/), pure JSON-LD `frame*` (Profile 6a) eliminates [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart), and offline `frame*` / `frameFromRdf*` (Profiles 6a and 6b) eliminate `package:rfc8785` and `package:http`.

--------------------------------------------------------------------------------

## Non-Goals

*   **JSON-LD 1.0 Processing Mode & Removed 1.0 Embed Modes:** `specVersion: "json-ld-1.0"`, `processingMode: "json-ld-1.0"`, and removed JSON-LD 1.0 `@first` / `@last` `@embed` values (`19` skipped tests in [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld)) are excluded (`@first` and `@last` fail with `JsonLdErrorCode.invalidEmbedValue`).
*   **Unstandardized JSON-LD 1.2 Editor's Draft Framing Extensions:** Open or unstandardized features noted in W3C drafts (class-scoped framing, multiple top-level frames per frame document, and relationship reframing) are excluded.
*   **Generalized RDF, Direct RDF 1.2 `Dataset` Framing, & HTML `<script>` Extraction:** `produceGeneralizedRdf: true`, direct serialization/framing of RDF 1.2 `TripleTerm` instances or `@lang--dir` `rdf:dirLangString` literals in `fromRdf` / `frameFromRdf*` (which fast-fail with `JsonLdProfileException`), and HTML `<script type="application/ld+json">` extraction remain out of scope.
*   **Public `frameExpansion` Option, Separate `framing.dart` Barrel, or New Input/Exception Wrapper Types:** Exposing internal `frameExpansion` on public `JsonLdExpandOptions`, creating a separate `package:jsonld/framing.dart` barrel, adding a third `JsonLdFrameInput` wrapper class, or adding new fields/variants to `JsonLdException`, `JsonLdQuotas`, or `JsonLdQuotaKind` are out of scope.

--------------------------------------------------------------------------------

## Open Questions

*   None.

--------------------------------------------------------------------------------

## Critical User Journeys (CUJs)

### CUJ 1: Reshaping Arbitrary Multi-Graph JSON-LD Documents Into Domain Trees With Controlled Embedding, Defaults, and `@reverse`

*   **Given:** A Linked Data client running on `vm:kernel`, `chrome:dart2js`, or `chrome:dart2wasm` receives a compacted or flattened JSON-LD document containing a `Library`, `Book`, `Chapter`, and `Author` graph with circular back-links (`Chapter -> topic -> Library`) and optional missing metadata fields, along with a declarative JSON-LD frame specifying `@type: "ex:Library"`, `@embed: "@always"`, `@explicit: true`, `@default` fallbacks, and `@reverse` incoming links.
*   **When:** The client calls `frame(JsonLdInput.json(payloadJson), JsonLdInput.json(frameJson), options: const JsonLdFrameOptions(omitGraph: false, ordered: true), documentLoader: loader)` (or `await frameAsync(...)` with an async loader) and serializes the returned `Map<String, Object?>` via `jsonLdValueEncoder.convert(framed)`.
*   **Then:**
    *   `frame` expands both documents in `O(1)` native call-stack space, matches root `ex:Library` nodes, embeds `Book` and `Chapter` subtrees inline while breaking the `Chapter -> Library` ancestor cycle into an `{"@id": "..."}` reference, injects compacted `@default` or `null` values for missing framed properties, prunes single-reference blank-node `@id` entries, and returns a detached `Map<String, Object?>` whose `@graph` array holds `[libraryNode]` across `0`, `1`, or `N` matches because `omitGraph: false` was requested.
    *   `jsonLdValueEncoder` serializes the framed tree into byte-for-byte identical JSON across Native VM, JavaScript, and WebAssembly.

### CUJ 2: Framing a `1,000,000`-Quad RDF 1.1 `Dataset` From SPARQL / `package:oxigraph` Directly Into Nested JSON-LD

*   **Given:** A backend service or web worker queries an in-memory `package:rdf_dart` `Dataset` (or `package:oxigraph` `CONSTRUCT` result) containing up to `1,000,000` RDF 1.1 quads across default and named graphs (including `rdf:List` collections, `xsd:integer` / `xsd:boolean` literals, typed subjects, IRI edges, and `rdf:JSON` payloads) and wants nested domain JSON-LD shaped by a remote frame `https://api.example.org/frames/catalog.jsonld`.
*   **When:** The service calls `await frameFromRdfAsync(dataset, JsonLdInput.iri(frameIri), options: const JsonLdFrameFromRdfOptions(useNativeTypes: true, omitGraph: false), documentLoader: catalogWithHttpFallback)`.
*   **Then:**
    *   `frameFromRdfAsync` dereferences `frameIri` once with `LoadDocumentOptions.frameOptions` (`Accept: application/ld+json;profile="http://www.w3.org/ns/json-ld#frame", ...`), converts `dataset` via `fromRdfInternal -> NodeMapGenerator` without running `ExpansionStepper` on the data graph or hitting `JsonLdInput.parsed`'s `166,667`-quad container ceiling, passes value maps read-only by reference under the `baselineGraphUnits + quotas.maxExpandedNodes!` ceiling, and returns output and `_:bN` numbering identical to `frameAsync(JsonLdInput.json(JsonLdEncoder(useNativeTypes: true).convert(dataset)), ...)`.
    *   Dataset node IRIs never relativize against `https://api.example.org/frames/catalog.jsonld` unless the frame's own `@context` declares a propagated `@base` (including relative `@base`, which resolves against `frameIri`) or the caller supplies `options.baseIri`.

### CUJ 3: Framing Remote Data Against a Cross-Origin Remote Frame With Distinct Redirected Base IRIs and Plain-JSON `Link` Contexts

*   **Given:** `input` is loaded via `JsonLdInput.iri(shortDataUrl)` (which `303`-redirects to `https://data.example.org/items/42.jsonld`), while `frame` is loaded via `JsonLdInput.iri(frameUrl)` from `https://frames.example.net/v1/item-frame.json` served as `application/json` with an HTTP `Link: <../contexts/item.jsonld>; rel="http://www.w3.org/ns/json-ld#context"` header and an inline `"@context": {"label": "http://www.w3.org/2000/01/rdf-schema#label"}`.
*   **When:** The caller executes `await frameAsync(JsonLdInput.iri(shortDataUrl), JsonLdInput.iri(frameUrl), documentLoader: httpLoader.call)`.
*   **Then:**
    *   Relative context link `../contexts/item.jsonld` and any relative `@context` / `@import` URLs inside `frame` resolve against `https://frames.example.net/v1/item-frame.json`, whereas output data node IRIs compact relative to `https://data.example.org/items/42.jsonld` (never against `frames.example.net`).
    *   Both `https://frames.example.net/contexts/item.jsonld` and the inline `{"label": ...}` map are applied during Frame Expansion and Compaction and emitted together as `["https://frames.example.net/contexts/item.jsonld", {"label": "..."}]` in the returned `'@context'`, so re-expanding the framed output recovers the exact RDF graph.

### CUJ 4: Blocking Untrusted Diamond-DAG Amplification and Invalid Frames Deterministically Under Default Quotas

*   **Given:** A multi-tenant server invokes `frame` with default `const JsonLdQuotas()` on: (a) an `82`-node acyclic diamond DAG paired with a `40`-level failing node-pattern frame (or a `50,000`-subject graph paired with `2,500` failing `@included` node-pattern chains); (b) a `60`-node acyclic diamond DAG carrying a `30,000`-container `@type: @json` payload (or `50,000` string literals on a shared leaf node) framed with `@embed: "@always"`; (c) a cyclic self-describing named graph (`<g> <p> "v" <g>`); and (d) synthetic root-level malformed frames `{"@id": "_:b0"}` and `{"@embed": "@sometimes"}` (cf. `#t0052`, `#t0054`).
*   **When:** `frame` executes each workload.
*   **Then:**
    *   Workload (a) finishes in `O((|V| + |E|) * |F|)` time on the `82`-node diamond DAG via three-state `Frame Matching` memoization (and aborts `|V| * |F|` zero-output Cartesian probes with `JsonLdQuotaException(quota: JsonLdQuotaKind.maxExpandedNodes)`); workload (b) aborts inside `FramingEngine` with `JsonLdQuotaException(quota: JsonLdQuotaKind.maxExpandedNodes)` and a framing-stage diagnostic message before `CompactionStepper` deep-clones or heap exhaustion occurs; workload (c) terminates via the `activeGraphs` cycle guard; and workloads (d) throw `JsonLdProcessingException` with `JsonLdErrorCode.invalidFrame` (`jsonPointer: '/@id'`) and `JsonLdErrorCode.invalidEmbedValue` (`jsonPointer: '/@embed'`) respectively.

### CUJ 5: Verifying `1,250` Active W3C JSON-LD 1.1 Tests and Six Web Dead-Code-Elimination Profiles Offline

*   **Given:** A contributor or CI runner checks out `egm_rdf` offline (with committed `test/w3c_*.dart` suites and [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart), and optional git-ignored [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) + [`specs/json-ld-framing-main/`](../../specs/json-ld-framing-main/) checkouts for codegen regeneration and `--check` verification).
*   **When:** They run `dart run tool/generate_w3c_jsonld_tests.dart --check`, `dart analyze --fatal-infos`, `dart doc --dry-run`, and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` inside [`packages/jsonld`](../../packages/jsonld/).
*   **Then:**
    *   Codegen `--check` verifies zero drift across both W3C repositories (`1,177` API + `73` Framing = `1,250` active tests, exiting `0` with a skip notice only when both [`specs/`](../../specs/) directories are absent and exiting `1` if only one is checked out).
    *   All `1,250` W3C JSON-LD 1.1 conformance tests pass across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, and [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) (`6` DCE profiles + `1` HTTP positive control = `7` compiled JS tests) confirms [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/) elimination from encode-only, decode-only, `compactFromRdf*`, and `compact`/`flatten` bundles, [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) elimination from pure JSON-LD `frame*` bundles, and `package:rfc8785` + `package:http` elimination from offline `frame*` / `frameFromRdf*` bundles.

--------------------------------------------------------------------------------

## Technical Plan (Architecture)

### 1. Five-Tier Acyclic Module DAG, Single Core Barrel, and Public API Surface

`0.3.0` adds a top-level internal layer (**Tier 1D**, [`packages/jsonld/lib/src/frame/`](../../packages/jsonld/lib/src/frame/)) above `0.2.0`'s Tier 0, Tier 1A, Tier 1B, and Tier 1C modules while keeping opt-in HTTP transport isolated in **Tier 2** ([http_loader.dart](../../packages/jsonld/lib/http_loader.dart) and [`lib/src/http/`](../../packages/jsonld/lib/src/http/)). No module in Tiers 0, 1A, 1B, 1C, or 2 imports, exports, or `@docImport`s [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/).

```mermaid
flowchart TD
    subgraph Public["Public Barrels (packages/jsonld/lib/)"]
        CoreBarrel["jsonld.dart (all 5 W3C 1.1 operation families, zero package:http)"]
        HttpBarrel["http_loader.dart (opt-in package:http)"]
    end

    subgraph Tier1D["Tier 1D: Framing (lib/src/frame/)"]
        FrameOpt["frame_options.dart (JsonLdEmbed, JsonLdFrame*Options)"]
        FrameEng["framing_engine.dart (FramingEngine, mergeNodeMaps, baselineGraphUnits)"]
        FrameProc["frame_processor.dart (frame, frameAsync, frameNodeMap* — zero from_rdf/ imports)"]
        FrameRdf["frame_from_rdf.dart (frameFromRdf, frameFromRdfAsync — zero context/ imports)"]
    end

    subgraph Tier1C["Tier 1C: Compaction & Flattening"]
        CompactStep["compact/compaction_stepper.dart (@preserve, dual-base raw seam, opaqueJsonContainers)"]
        CompactOther["compact/compact_processor.dart, compact_from_rdf.dart, flatten/"]
    end

    subgraph Tier1B["Tier 1B: Context, Expansion, NodeMap & toRdf"]
        Loader["loader/document_loader.dart (LoadDocumentOptions.frameOptions, SessionContextCache)"]
        Input["input.dart (JsonLdInput, isJsonLd*Object)"]
        Context["context/ (ActiveContext.baseDisposition, ContextProcessingStepper)"]
        Expand["expand/expansion_stepper.dart (frameExpansion & expandFrameWithMetadata*)"]
        NodeMap["node_map/node_map_generator.dart (NodeMapGenerator, BlankNodeIdIssuer)"]
        ToRdf["to_rdf/ + codec/jsonld_decoder.dart (package:rfc8785)"]
    end

    subgraph Tier1A["Tier 1A: Context-Free RDF & Value Serialization"]
        FromRdf["from_rdf/ (fromRdfInternal, JsonLdFromRdfOptions)"]
        Encoders["codec/jsonld_encoder.dart + jsonld_value_encoder.dart"]
    end

    subgraph Tier0["Tier 0: Leaf Foundations"]
        Leaf["exception.dart, quotas.dart (RdfDirectionMode, validateQuotas), collation/, json/ (InputByteBudget), iri/"]
    end

    subgraph Tier2["Tier 2: Opt-In HTTP"]
        HttpImpl["http/ (HttpDocumentLoader, package:http)"]
    end

    CoreBarrel --> FrameOpt
    CoreBarrel --> FrameProc
    CoreBarrel --> FrameRdf
    CoreBarrel --> Tier1C
    CoreBarrel --> Tier1B
    CoreBarrel --> Tier1A
    CoreBarrel --> Leaf

    HttpBarrel --> HttpImpl
    HttpImpl --> Loader
    HttpImpl --> Leaf

    FrameProc --> FrameOpt
    FrameProc --> FrameEng
    FrameProc --> Expand
    FrameProc --> NodeMap
    FrameProc --> CompactStep
    FrameProc --> Context
    FrameProc --> Loader
    FrameProc --> Input
    FrameProc --> Leaf

    FrameRdf --> FrameOpt
    FrameRdf --> FrameProc
    FrameRdf --> FromRdf
    FrameRdf --> NodeMap
    FrameRdf --> Input
    FrameRdf --> Leaf

    FrameEng --> FrameOpt
    FrameEng --> CompactStep
    FrameEng --> Input
    FrameEng --> Leaf
    FrameOpt --> Input
    FrameOpt --> Leaf

    CompactOther --> CompactStep
    CompactStep --> Context
    CompactStep --> Input
    CompactStep --> Loader
    CompactStep --> Leaf
    Expand --> Context
    Expand --> Input
    Expand --> Loader
    NodeMap --> Leaf
    ToRdf --> Expand
    ToRdf --> NodeMap
    FromRdf --> Leaf
    Encoders --> FromRdf
    Encoders --> Leaf
```

Six web dead-code-elimination profiles plus one HTTP positive control (`7` compiled JS tests total in [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart)) follow directly from this import graph:

1. **Profile 1 (Encode-Only: `fromRdf`, `JsonLdEncoder`, `jsonld.encode`, `JsonLdValueEncoder`):** Eliminates `ContextProcessingStepper`, `ExpansionStepper`, `CompactionStepper`, `InverseContext`, `NodeMapGenerator`, `FramingEngine`, `toRdf`, `package:rfc8785`, and `package:http`.
2. **Profile 2 (Decode-Only: `toRdf`, `JsonLdDecoder`):** Eliminates `CompactionStepper`, `InverseContext`, `FramingEngine`, and `package:http`.
3. **Profile 3 (`compactFromRdf` / `compactFromRdfAsync`):** Eliminates `ExpansionStepper`, `NodeMapGenerator`, `FramingEngine`, `toRdf`, `package:rfc8785`, and `package:http`.
4. **Profile 4 (Offline `compact` / `flatten` / `flattenCompacted`):** Eliminates `FramingEngine` and `package:http`.
5. **Profile 5 (HTTP Positive Control: `package:jsonld/http_loader.dart`):** Retains `HttpDocumentLoader` and `package:http`.
6. **Profiles 6a & 6b (Offline Framing: pure JSON-LD `frame` / `frameAsync` vs. `frameFromRdf` / `frameFromRdfAsync`):** Profile 6a (`frame` + `frameAsync`) retains `FramingEngine`, `ExpansionStepper`, `NodeMapGenerator`, and `CompactionStepper` while eliminating [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) (`fromRdfInternal`), [`lib/src/to_rdf/`](../../packages/jsonld/lib/src/to_rdf/) + `package:rfc8785` (`JcsCanonicalizer` and `JcsException` from [`packages/rfc8785`](../../packages/rfc8785/), pulled in exclusively by [`to_rdf/`](../../packages/jsonld/lib/src/to_rdf/)), and `package:http` (`HttpDocumentLoader`); Profile 6b (`frameFromRdf` + `frameFromRdfAsync`) retains `FramingEngine` and `fromRdfInternal` while eliminating [`lib/src/to_rdf/`](../../packages/jsonld/lib/src/to_rdf/) + `package:rfc8785` (`JcsCanonicalizer`, `JcsException`) and `package:http`.

#### Public API Signatures (`package:jsonld/jsonld.dart` Additions)

```dart
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart';

/// Object-embedding policies for W3C JSON-LD 1.1 Framing (`@embed`).
enum JsonLdEmbed {
  /// Always embeds matching node objects inline unless doing so creates a
  /// circular ancestor reference within the same graph (`'@always'`).
  always('@always'),

  /// Embeds only the first encountered reference to each node per non-embedded
  /// top-level subject pass, emitting node references (`{'@id': ...}`) on
  /// subsequent encounters within that pass (`'@once'`, W3C 1.1 default).
  once('@once'),

  /// Never embeds referenced node objects inline, always emitting node
  /// references (`'@never'`).
  never('@never');

  /// Canonical W3C JSON-LD 1.1 keyword token (`'@always'`, `'@once'`, or
  /// `'@never'`).
  final String keyword;

  const JsonLdEmbed(this.keyword);
}

/// Options for `frame` and `frameAsync` (W3C JSON-LD 1.1 Framing Section 5.3.2).
final class JsonLdFrameOptions {
  /// Optional base IRI overriding `input`'s document URL during data expansion,
  /// serving as the fallback base for `frame` expansion/context loading when
  /// `frame` has no `RemoteDocument.documentUrl`, and serving as the fallback
  /// compaction base when `frame`'s `@context` neither defines nor nullifies
  /// `@base`.
  final Iri? baseIri;

  /// Optional external context applied only when expanding `input` (never
  /// applied to `frame` expansion or emitted in output `'@context'`).
  final JsonLdContextInput? expandContext;

  /// Default object-embedding policy (`JsonLdEmbed.once` by default; overridable
  /// per frame/subframe via `@embed`).
  final JsonLdEmbed embed;

  /// Default explicit-inclusion flag (`false` by default; when `true`, unframed
  /// node properties are omitted from output; overridable via `@explicit`).
  final bool explicit;

  /// Default omit-default flag (`false` by default; when `false`, absent
  /// properties mentioned in a frame synthesize `@default` or `null` in output;
  /// overridable via `@omitDefault`).
  final bool omitDefault;

  /// Whether top-level `@graph` wrapping is omitted unless `>= 2` nodes match
  /// (`true` by default in JSON-LD 1.1; pass `false` to obtain a uniform
  /// top-level `@graph` list across `0`, `1`, and `N` matches).
  final bool omitGraph;

  /// Default require-all flag (`false` by default; when `false`, any single
  /// non-`@id`/`@type` property match suffices once `@id`/`@type` and
  /// `match none` constraints pass; overridable via `@requireAll`).
  final bool requireAll;

  /// Whether top-level framing queries only the `@default` graph rather than
  /// the merged graph across all named graphs (`false` by default; also forced
  /// to `true` whenever the top-level frame contains a property expanding to
  /// `@graph`).
  final bool frameDefault;

  /// Whether single-element compacted arrays collapse to scalar or object
  /// values when unconstrained by `@set`/`@list`/`@graph` (`true` by default).
  final bool compactArrays;

  /// Whether output IRIs compact relative to the active base IRI (`true` by
  /// default).
  final bool compactToRelative;

  /// Whether matched subject iterations, reverse-subject lists, and compacted
  /// map keys use Unicode scalar code-point order (`false` by default).
  final bool ordered;

  /// Whether `@type: @json` literals in `input` and `frame` permit the 66
  /// Unicode noncharacters (`false` by default).
  final bool allowJsonNoncharacters;

  /// Cumulative and per-stage resource bounds.
  final JsonLdQuotas quotas;

  /// Optional callback notified on non-fatal W3C JSON-LD 1.1 warnings during
  /// `input` expansion, `frame` expansion, and output compaction.
  final JsonLdWarningCallback? onWarning;

  const JsonLdFrameOptions({
    this.baseIri,
    this.expandContext,
    this.embed = JsonLdEmbed.once,
    this.explicit = false,
    this.omitDefault = false,
    this.omitGraph = true,
    this.requireAll = false,
    this.frameDefault = false,
    this.compactArrays = true,
    this.compactToRelative = true,
    this.ordered = false,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Options for `frameFromRdf` and `frameFromRdfAsync`, combining RDF 1.1
/// `Dataset` conversion settings with W3C JSON-LD 1.1 Framing settings.
///
/// Intentionally omits `expandContext` (`dataset` is already expanded RDF) and
/// `preserveBlankNodeLabels` (W3C Framing runs `NodeMapGenerator`, which
/// canonicalizes multi-reference blank nodes to `_:b0`, `_:b1`, ... and prunes
/// single-reference blank-node `@id` entries).
final class JsonLdFrameFromRdfOptions {
  final Iri? baseIri;
  final JsonLdEmbed embed;
  final bool explicit;
  final bool omitDefault;
  final bool omitGraph;
  final bool requireAll;
  final bool frameDefault;
  final bool compactArrays;
  final bool compactToRelative;

  /// Whether `xsd:boolean`, `xsd:integer`, and finite `xsd:double` RDF literals
  /// convert to native JSON `bool` / `num` scalars (`false` by default).
  final bool useNativeTypes;

  /// Whether `rdf:type` quads serialize as explicit `rdf:type` properties
  /// rather than JSON-LD `@type` arrays (`false` by default).
  final bool useRdfType;

  final bool ordered;

  /// Optional W3C JSON-LD 1.1 base-direction decoding mode (`i18nDatatype` or
  /// `compoundLiteral`, defined in Tier 0 `quotas.dart`; `null` treats
  /// directional RDF constructs as ordinary literals/triples).
  final RdfDirectionMode? rdfDirection;

  final bool allowJsonNoncharacters;
  final JsonLdQuotas quotas;
  final JsonLdWarningCallback? onWarning;

  const JsonLdFrameFromRdfOptions({
    this.baseIri,
    this.embed = JsonLdEmbed.once,
    this.explicit = false,
    this.omitDefault = false,
    this.omitGraph = true,
    this.requireAll = false,
    this.frameDefault = false,
    this.compactArrays = true,
    this.compactToRelative = true,
    this.useNativeTypes = false,
    this.useRdfType = false,
    this.ordered = false,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Frames [input] against [frame] synchronously (`0` `Future` allocations),
/// returning a detached mutable JSON-LD object (`Map<String, Object?>`).
Map<String, Object?> frame(
  JsonLdInput input,
  JsonLdInput frame, {
  JsonLdFrameOptions options = const JsonLdFrameOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
});

/// Frames [input] against [frame] asynchronously, returning a detached mutable
/// JSON-LD object (`Map<String, Object?>`).
Future<Map<String, Object?>> frameAsync(
  JsonLdInput input,
  JsonLdInput frame, {
  JsonLdFrameOptions options = const JsonLdFrameOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
});

/// Converts an RDF 1.1 [dataset] (up to `defaultMaxQuads = 1,000,000`) and
/// frames it against [frame] synchronously (`0` `Future` allocations) without
/// running `ExpansionStepper` on the data graph.
Map<String, Object?> frameFromRdf(
  Dataset dataset,
  JsonLdInput frame, {
  JsonLdFrameFromRdfOptions options = const JsonLdFrameFromRdfOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
});

/// Converts an RDF 1.1 [dataset] (up to `defaultMaxQuads = 1,000,000`) and
/// frames it against [frame] asynchronously without running `ExpansionStepper`
/// on the data graph.
Future<Map<String, Object?>> frameFromRdfAsync(
  Dataset dataset,
  JsonLdInput frame, {
  JsonLdFrameFromRdfOptions options = const JsonLdFrameFromRdfOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
});
```

In addition, [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart) adds a public `static const LoadDocumentOptions frameOptions` constant alongside `LoadDocumentOptions.contextOptions`, wiring the pre-staged `JsonLdProfiles.frame` constant (`'http://www.w3.org/ns/json-ld#frame'`):

```dart
static const LoadDocumentOptions frameOptions = LoadDocumentOptions(
  profile: JsonLdProfiles.frame,
  requestProfiles: <String>[JsonLdProfiles.frame],
);
```

#### Top-Level Return Shape Under `omitGraph: true` vs. `omitGraph: false`

Because W3C JSON-LD 1.1 defaults `omitGraph` to `true`, all four `frame*` Dartdoc blocks and `omitGraph` field comments document the exact cardinality matrix below (where `graphKey` is the compacted `@graph` term or alias in `frame`'s `@context`, and `'@context'` is prepended only when the extracted context is neither `null`, `{}`, nor `[]`):

| Matched Top-Level Nodes (`results.length`) | `omitGraph: true` (W3C 1.1 Default) | `omitGraph: false` (Uniform Query List) |
| :--- | :--- | :--- |
| `0` matches | `{'@context': ...}` (or `{}`) | `{'@context': ..., graphKey: <Object?>[]}` (`#t0058`) |
| `1` match (`node`, including `{}` after blank-node `@id` pruning; with default `compactArrays: true`) | `{'@context': ..., ...node}` (`#tg001`, `#tp050`; when `compactArrays: false`, wraps as `{graphKey: [node]}`) | `{'@context': ..., graphKey: <Object?>[node]}` |
| `>= 2` matches (`node1, node2, ...`) | `{'@context': ..., graphKey: <Object?>[node1, node2, ...]}` | `{'@context': ..., graphKey: <Object?>[node1, node2, ...]}` |

Callers treating Framing as a multi-row graph query should pass `omitGraph: false` so `result[graphKey]` is always a `List<Object?>` and `0` matches (`[]`) remain distinguishable from `1` unreferenced blank-node match (`[{}]`).

### 2. Dual-Input Pipeline, Single-Pass Frame Expansion (`frameExpansion: true`), and `1,000,000`-Quad `Dataset` Ingestion

```mermaid
flowchart LR
    subgraph DataIngress["Data Graph Ingress (Pre-await Graph Map Construction)"]
        JsonIn["JsonLdInput input (frame / frameAsync)"] --> ExpData["expandWithMetadata* (ordered: false, expandContext)"]
        RdfIn["Dataset dataset (frameFromRdf*)"] --> FromRdf["fromRdfInternal (JsonLdFromRdfOptions: ordered: false, preserveBlankNodeLabels: false)"]
        ExpData --> Nmg["NodeMapGenerator(BlankNodeIdIssuer()).generate -> graphMap"]
        FromRdf --> Nmg
    end

    subgraph FrameIngress["Single-Pass Frame Ingress"]
        FrameIn["JsonLdInput frame"] --> ExpFrame["expandFrameWithMetadata* (frameExpansion: true, LoadDocumentOptions.frameOptions)"]
    end

    Nmg --> Base["frameNodeMap*: computeBaselineGraphUnits (pre-merge when maxExpandedNodes != null) & Select @default or mergeNodeMaps (@merged)"]
    ExpFrame -->|"expanded, remoteFrameUrl, extractedContext, hadTopLevelGraph"| Base
    Base --> Engine["FramingEngine.frame (quota-bounded memoized matching, cursor framing, lazy @reverse, bnode pruning)"]
    Engine --> Compact["runRawCompaction* (CompactionStepper @preserve, ActiveContext.baseDisposition, opaqueJsonContainers)"]
    Compact --> Post["FramingEngine.finalizeCompactedRoot (static: @preserve unwrap, scoped @null -> null, omitGraph root)"]
```

#### Shared Parameterized Frame Expansion (`expandFrameWithMetadataSync` / `expandFrameWithMetadataAsync`)

Rather than duplicating `expandWithMetadataSync` / `expandWithMetadataAsync`, [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart) shares one parameterized internal sync/async expansion driver (`frameExpansion: bool`) and exposes:

```dart
typedef ExpandedFrameMetadata = ({
  List<Map<String, Object?>> expanded,
  Iri? remoteFrameUrl,
  Object? extractedContext,
  bool hadTopLevelGraph,
});

ExpandedFrameMetadata expandFrameWithMetadataSync(
  JsonLdInput frame, {
  required Iri? baseIri,
  required bool allowJsonNoncharacters,
  required JsonLdQuotas quotas,
  required JsonLdWarningCallback? onWarning,
  required SyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
}); // + Future<ExpandedFrameMetadata> expandFrameWithMetadataAsync(...)
```

1. **Single-Resolution Input & Top-Level `Map` Guard:** Extend input resolution with `LoadDocumentOptions loadOptions = const LoadDocumentOptions()`, forwarding `LoadDocumentOptions.frameOptions` into `loadAndConsumeSync` / `loadAndConsumeAsync` (`JsonLdInput.iri`) alongside `consumeValidatedRemoteDocument` (`JsonLdInput.remote`) in [document_loader.dart](../../packages/jsonld/lib/src/loader/document_loader.dart) (both returning `ConsumedRemoteDocument`, which populates `effectiveContextUrl` only on plain-JSON non-`application/ld+json` responses and sets `null` on `application/ld+json` responses). Resolve or parse `frame` **once** against the shared `InputByteBudget` (using `(remoteFrameUrl ?? baseIri)?.value` for error `documentUrl` attribution). If the parsed root value is not a `Map<String, Object?>` (`List`, `null`, `bool`, `num`, or `String`), throw `JsonLdProcessingException(code: JsonLdErrorCode.invalidFrame)` prior to `@context` extraction.
2. **Unified `extractedContext` Composition (Inline `@context` + Plain-JSON `Link` `#context`):** Compose `extractedContext` from the parsed raw frame's inline `'@context'` entry (if present) and `ConsumedRemoteDocument.effectiveContextUrl` (if non-null) identically for Compaction context evaluation and root `'@context'` emission:
    *   Inline `'@context'` only (`effectiveContextUrl == null`): use the inline `'@context'` value as-is;
    *   Plain-JSON `Link` `effectiveContextUrl` only (no inline `'@context'` key): use `effectiveContextUrl.value` (`String` IRI);
    *   Both present: emit `[effectiveContextUrl.value, null]` when inline `'@context'` is `null` (preserving the explicit context reset after `effectiveContextUrl`), emit `effectiveContextUrl.value` when inline `'@context'` is `{}` or `[]`, and otherwise prepend `effectiveContextUrl.value` ahead of the inline context list (or 1-element-wrapped inline context item);
    *   Neither present: default `extractedContext` to `const <String, Object?>{}` (matching W3C Framing §5.1 Step 8 so Compaction does not trigger a `null` context reset while `isNonEmptyContextValue({}) == false` omits `'@context'` from output).
3. **Isolation From `options.expandContext` & Pre-Unwrap `hadTopLevelGraph` Capture:** Construct internal `JsonLdExpandOptions(baseIri: baseIri, expandContext: null, ordered: false, allowJsonNoncharacters: allowJsonNoncharacters, quotas: quotas, onWarning: onWarning)` and run `ExpansionStepper` with `frameExpansion: true`. Capture `hadTopLevelGraph = true` whenever the expanded root result **prior** to W3C `expand()` Step 8 single-key `@graph` unwrapping is a `Map<String, Object?>` containing `'@graph'` (`#t0047`, `#tg010`).

#### `ExpansionStepper(frameExpansion: true)` Behavioral Contract

*   **Lexical Subtree Scoping, Enclosing `activeProperty` Preservation on `@default`, & Explicit Keyword Allowlist:** Thread an immutable `bool frameExpansion` flag across all five [expansion_stepper.dart](../../packages/jsonld/lib/src/expand/expansion_stepper.dart) stack-frame variants (scalar, array, map, container-map, and `@nest`-unfold frames). In W3C API §5.1 Step 13.4, admit only the `12` standard node/value expansion keywords when `!frameExpansion`, and additionally admit the `5` framing keywords (`@default`, `@embed`, `@explicit`, `@omitDefault`, and `@requireAll`) when `frameExpansion == true`, silently dropping all remaining non-`@context` JSON-LD keywords (such as `@preserve`, `@vocab`, and `@base`) before regular-property expansion. When `frameExpansion == true` and `expandedProperty == '@default'`, **preserve the enclosing `activeProperty`** rather than replacing it with `'@default'` (so `activeContext.terms[activeProperty]` continues applying `@type: @id`/`@vocab`, datatype `@type`, term `@language`/`@direction`, and property-scoped contexts per W3C API §5.1 Step 13.4.15): intercept immediate scalar strings or immediate 1-level array string elements expanding under `vocab: true` to `'@null'` directly as bare `'@null'` strings without value-object wrapping (`#t0063`), and expand non-`'@null'` values and nested elements with the enclosing `activeProperty`, `frameExpansion: false`, and suppression of duplicate property-scoped `@context` re-application, restoring `frameExpansion: true` for sibling entries when the `@default` value completes.
*   **Frame Keyword & Flag Expansion Rules (`frameExpansion == true`):** Both `ExpansionStepper(frameExpansion: true)` and `FramingEngine` validate non-wildcard frame IRIs via `Iri.tryParse(s) != null` from `package:iri` (which requires an ASCII `ALPHA` leading scheme character and rejects `'_:...'` blank-node strings in `O(1)`):

| Expanded Keyword | Permitted Frame Values (`frameExpansion == true`) | Validation & Normalization Rule |
| :--- | :--- | :--- |
| `@id` | `{}`, `[{}]`, `[]`, IRI `String`, or `List<String>` | Normalize `{}`/`[{}]` -> `[{}]`, `[]` -> `[]`; expand strings with `documentRelative: true, vocab: false` into `List<String>`; reject `null` expansions, `_:...` blank nodes (`#t0052`), strings failing `Iri.tryParse(s) != null`, or other types with `JsonLdErrorCode.invalidFrame`. |
| `@type` | `{}`, `[{}]`, `[]`, `{'@default': ...}` (or alias), `'@json'`, IRI `String`, or `List<String>` | Expand strings (and `@type.@default` values, ignoring non-`@default` keys) via `typeScopedContext` (`documentRelative: true, vocab: true`) into `List<Object?>` or `[{'@default': List<String>}]` (`#t0064`); reject `null` expansions, `_:...` blank nodes (`#t0053`), including inside `@default`, strings other than `'@json'` failing `Iri.tryParse(s) != null`, or multi-key alias collisions mixing `[{}]`/`[{'@default': ...}]` with IRIs via `JsonLdErrorCode.invalidFrame`. |
| `@value` | `{}`, `[{}]`, `[]`, scalar (`String`, `num`, `bool`), `null`, or `List` of scalars | Normalize non-`null` non-`@json` forms to `List<Object?>` (`#t0036`, `#t0037`, `#t0042`); preserve raw `@type: @json` `@value` shapes (`#t0069`). |
| `@language` / `@direction` | `{}`, `[{}]`, `[]`, `String`, or `List<String>` | Preserve existing BCP-47 warning handling on `@language` (`#t0039`, `#t0041`, `#t0044`) and `'ltr'`/`'rtl'` validation (`invalidBaseDirection`) on `@direction`. |
| `@embed` | 1-item-unwrapped `'@always'`, `'@once'`, `'@never'` (or keyword alias), `true`, `false` | Validate directly under `expandedProperty` (preserving source RFC 6901 `jsonPointer`), expanding string terms for keyword-alias lookup only when `!hasKeywordForm(rawStr)` ([lax_iri_resolver.dart](../../packages/jsonld/lib/src/iri/lax_iri_resolver.dart)) so invalid `@`-tokens never emit `JsonLdWarningKind.keywordFormIgnored`; normalize to `['@always']`, `['@once']` (`true`, `#teo01`), or `['@never']` (`false`, `#teo01`); reject `'@first'`, `'@last'`, `'@sometimes'` (`#t0054`), `'true'`, `'false'`, numbers, `null`, maps, and empty/multi-item arrays with `JsonLdErrorCode.invalidEmbedValue`. |
| `@explicit`, `@omitDefault`, `@requireAll` | 1-item-unwrapped `bool` (`true`/`false`) or `'true'`/`'false'` | Normalize to `[true]` or `[false]` (`#tg005`, `#tg008`); reject all other shapes with `JsonLdErrorCode.invalidFrame`. |
| `@default` | Arbitrary JSON-LD value (expanded under enclosing `activeProperty` with `frameExpansion: false`) | Preserve immediate scalar strings (or immediate 1-level array elements) expanding under `vocab: true` to `'@null'` as bare `'@null'` strings without value-object `@language`/`@direction` wrapping (`#t0063`), while applying the enclosing `activeProperty`'s term coercion to non-`'@null'` values; normalize output to `List<Object?>` (`{}` -> `[{}]` `#t0061`, `"@null"` / `["@null"]` -> `['@null']` `#t0063`). |

*   **Post-Processing Retention (W3C API §5.1 Steps 15, 17, & 19 under `frameExpansion == true`):**
    *   In value-object validation (Step 15), permit `@default` and `@omitDefault` alongside `@value`, `@language`, `@direction`, `@index`, and `@type` (Step 15.1, W3C Framing §§2.2, 2.3.3, and 4.1.1); exempt `[]` (`match none`) from `@type` vs. `@language`/`@direction` mutual exclusion; recognize both `'@json'` and 1-element `['@json']` as `@json` types (`#t0069`); drop a value map only when `@value` is `null` on a non-`@json` map (retaining `[]` match-none); verify non-wildcard `@value` elements are `String` when `@language` is non-empty (`#t0037`–`#t0045`); and accept `[]`, `[{}]`, `'@json'`/`['@json']`, or RFC 3987 IRI lists (`Iri.tryParse`) on `@type`.
    *   In `@set` / `@list` object validation (Step 17.1), permit `@default` and `@omitDefault` alongside `@list` and `@index` on `@list`-pattern maps.
    *   In free-floating node filtering (Step 19 at `activeProperty == null || activeProperty == '@graph'`), retain empty `{}` frames (`#t0013`, `#t0047`, `#t0070`) and 1-key `{'@id': ...}` frames (`#t0032`, `#t0033`, `#t0062`, `#t0068`), dropping only free-floating `@value` or `@list` maps.

#### `1,000,000`-Quad `frameFromRdf*` Pipeline, Pre-Merge `baselineGraphUnits`, and `Merge Node Maps`

1. **Pre-`await` `Dataset -> graphMap` Ingestion ([frame_from_rdf.dart](../../packages/jsonld/lib/src/frame/frame_from_rdf.dart) -> [frame_processor.dart](../../packages/jsonld/lib/src/frame/frame_processor.dart)):** `frameFromRdf` and `frameFromRdfAsync` call `validateQuotas(options.quotas)` ([quotas.dart](../../packages/jsonld/lib/src/quotas.dart)), construct `InputByteBudget(options.quotas.maxInputBytes)` ([json_parser.dart](../../packages/jsonld/lib/src/json/json_parser.dart)), and convert `dataset` into `graphMap` inside a synchronous helper block (`fromRdfInternal(dataset, options: JsonLdFromRdfOptions(useNativeTypes: options.useNativeTypes, useRdfType: options.useRdfType, ordered: false, rdfDirection: options.rdfDirection, allowJsonNoncharacters: options.allowJsonNoncharacters, preserveBlankNodeLabels: false, quotas: options.quotas), byteBudget: byteBudget)` in [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart), backed by [`packages/xsd`](../../packages/xsd/), piped directly into `NodeMapGenerator(BlankNodeIdIssuer()).generate(..., documentUrl: options.baseIri?.value)` in [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart)). Building `graphMap` synchronously before `frameFromRdfAsync`'s first `await` releases the `1,000,000`-quad intermediate `List<Map<String, Object?>>` immediately, keeps [frame_from_rdf.dart](../../packages/jsonld/lib/src/frame/frame_from_rdf.dart) free of [`lib/src/context/`](../../packages/jsonld/lib/src/context/) imports (delegating `graphMap`, projected `JsonLdFrameOptions`, and `byteBudget` to package-internal `frameNodeMapSync` / `frameNodeMapAsync` in [frame_processor.dart](../../packages/jsonld/lib/src/frame/frame_processor.dart)), and preserves W3C §7.2 Step 4 deduplication across all modes including `compound-literal` with zero edits to [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) or [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart).
2. **Symmetric Pre-Merge `baselineGraphUnits` & `computeSubtreeUnits` Accounting (`computeBaselineGraphUnits`):** [framing_engine.dart](../../packages/jsonld/lib/src/frame/framing_engine.dart) defines one shared iterative container-and-slot unit counter `computeSubtreeUnits(Object? value)`: `1` unit per `Map` or `List` container plus `1` unit per `Map` entry or `List` element slot (`0` extra units for bare scalar values). Immediately after `NodeMapGenerator.generate` returns `graphMap`—and **before** `mergeNodeMaps` inserts `'@merged'`—when `quotas.maxExpandedNodes != null` (`0` when `null`), scan `graphMap` iteratively once (traversing nested `@list`-of-`@list`s on a heap stack) to compute `baselineGraphUnits`: `1` unit per subject map, `1` slot unit per `@type` list element (`(node['@type'] as List?)?.length ?? 0`), `1` slot unit for every non-keyword property or `@list` item (excluding scalar `@id` and `@index` entries), `1` container unit for every `{'@id': ...}` node-reference map and `@list` wrapper map inside those slots, and `Set<Object>.identity()`-deduplicated `computeSubtreeUnits(valueMap['@value'])` for every `@type: @json` literal payload. Counting `@type` elements and `{'@id': ...}` reference maps symmetrically with `FramingEngine`'s output debit ensures multi-graph inputs never double-count baseline units while every non-amplified 1:1 `@default` or `@merged` framing pass up to `1,000,000` quads (across literal, `rdf:type`, and IRI-edge workloads) incurs `0` net amplification above `baselineGraphUnits`.
3. **`Merge Node Maps` (W3C API §7.3, `mergeNodeMaps`):** Select initial `graphName = (options.frameDefault || frameMeta.hadTopLevelGraph) ? '@default' : '@merged'`. When `graphName == '@merged'`: if `graphMap.length == 1` (`'@default'` only), alias `graphMap['@merged'] = graphMap['@default']` in `O(1)` time with zero allocations. Otherwise iterate graph keys, subject IDs, and node entries (sorted by `compareCodePoints` in [code_point_order.dart](../../packages/jsonld/lib/src/collation/code_point_order.dart) when `options.ordered == true`), allocating detached `mergedNode` maps, copying scalar `@index` strings directly (W3C §7.3 Step 2.2.1), and merging `@type` and predicate `List<Object?>` arrays via `createJsonStructuralSet()` in [value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart) (`#t0068`) without mutating named-graph subject maps needed by subsequent `@graph` subframes (`#t0048`, `#tp049`).

### 3. Instantiated `O(1)`-Stack `FramingEngine`, Memoized Frame Matching, and Codified W3C 1.1 Errata ([`lib/src/frame/framing_engine.dart`](../../packages/jsonld/lib/src/frame/framing_engine.dart))

Because Framing operates over already-expanded `graphMap` and `expandedFrame` maps with zero `DocumentLoader` calls or async suspension points, [framing_engine.dart](../../packages/jsonld/lib/src/frame/framing_engine.dart) defines an instantiated stateful `final class FramingEngine` (retaining the `'FramingEngine'` class symbol under `dart compile js -O1` for [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart)) paired with a `static` post-compaction root assembler so the `FramingEngine` instance and its `1,000,000`-quad subject maps and caches become GC-eligible immediately after `.frame(...)` returns:

```dart
final class FramingEngine {
  FramingEngine({
    required this.graphMap,
    required this.initialGraphName,
    required this.embed,
    required this.explicit,
    required this.omitDefault,
    required this.omitGraph,
    required this.requireAll,
    required this.ordered,
    required this.quotas,
    required int baselineGraphUnits,
    this.frameDocumentUrl,
    this.inputDocumentUrl,
  });

  /// Validates [expandedFrame], executes W3C Framing + Step 17 single-reference
  /// blank-node `@id` pruning, and returns uncompacted
  /// `(results, hadMatchedNodes, hasPreserveWrapper)`.
  ({List<Object?> results, bool hadMatchedNodes, bool hasPreserveWrapper})
  frame(List<Map<String, Object?>> expandedFrame);

  /// Runs post-compaction `@preserve` unwrapping / scoped `@null -> null`
  /// cleanup and assembles the 4-case `(hadMatchedNodes, omitGraph)` root map.
  static Map<String, Object?> finalizeCompactedRoot({
    required Object? rawCompacted,
    required bool hadMatchedNodes,
    required bool hasPreserveWrapper,
    required String compactedGraphKey,
    required Object? extractedContext,
    required Set<Object> opaqueJsonContainers,
    required bool omitGraph,
    required bool ordered,
  });
}
```

#### Iterative Structural Frame Validation

Validate `expandedFrame` iteratively on an `O(1)` heap stack (enforcing `quotas.maxNestingDepth`, attributing `invalidFrame` errors to `frameDocumentUrl`, and reusing `isJsonLdNodeObject`, `isJsonLdValueObject`, and `isJsonLdListObject` from [input.dart](../../packages/jsonld/lib/src/input.dart)) prior to matching:

*   **Root frame:** `expandedFrame` must have length `0` (representing `{}`) or `1` whose sole element satisfies `isJsonLdNodeObject` (`Map<String, Object?>` lacking `@value`, `@list`, and `@set`), else throw `JsonLdProcessingException(code: JsonLdErrorCode.invalidFrame)`.
*   **Node frames, subframes, & opaque data subtrees:** Every `@id` entry (`String` from Value Expansion / `@container: @id`, `[{}]`, `[]`, or `List<String>`) and `@type` entry (`String`, `[{}]`, `[]`, `[{'@default': List<String>}]`, `'@json'`/`['@json']`, or `List<String>`) that bypassed W3C JSON-LD 1.1 API §5.1 Step 13.4 must satisfy `Iri.tryParse(s) != null` (besides `{}` and `'@json'`), throwing `JsonLdErrorCode.invalidFrame` on any `_:...` blank node or invalid IRI (`#t0052`, `#t0053`, `#t0066`). Non-keyword property values must be `List<Object?>` of length `0` (`[]` match-none) or `1` (`Map<String, Object?>` node frame, value pattern, or `@list` pattern); `@list` patterns must hold a `List<Object?>` of `0` or `1` valid node/value/nested-`@list` pattern `Map`s; `@included` must hold a `List<Object?>` of valid node-frame `Map`s; `@graph` must hold `0` or `1` valid node-frame `Map`s; and `@reverse` must map expanded property IRIs to `0` or `1` valid node-frame `Map`s (`JsonLdErrorCode.invalidFrame` otherwise). Do **not** apply frame-pattern cardinality or blank-node `@id` rejection inside non-`@type` `@default` subtrees (expanded as data with `frameExpansion: false`) or `@type: @json` `@value` payloads.

#### Three-State Memoized `O(1)`-Stack `Frame Matching` (`O((|V| + |E|) * |F|)`)

1. **Quota-Bounded Memoization, Full-Graph Slice Caching, & Cycle-Taint Propagation:**
    *   Cache per-call match states keyed by `(subjectMapIdentity, subframeIdentity, effectiveRequireAll) -> subjectId -> {inProgress, matched, unmatched}`, bounding active match-stack depth by `quotas.maxNestingDepth` (`JsonLdQuotaKind.maxNestingDepth`, `documentUrl: inputDocumentUrl ?? frameDocumentUrl`). When `quotas.maxExpandedNodes != null`, maintain an independent per-call match-probe counter bounded by `baselineGraphUnits + quotas.maxExpandedNodes!` (separate from the output-emission counter), debiting `1` unit per uncached `(subjectMapIdentity, subframeIdentity, effectiveRequireAll, subjectId)` evaluation and throwing a stage-qualified `JsonLdQuotaException(quota: JsonLdQuotaKind.maxExpandedNodes)` before `|V| * |F|` zero-output Cartesian memoization tables exhaust heap/CPU.
    *   Propagate a `bool hitCycle` taint bit up the iterative match stack whenever a child probe hits an `inProgress` ancestor (treating that cyclic edge as `false` and propagating `hitCycle = true` to the parent frame if that child failure remains undecided): always persist `matched` in the per-call cache, and persist `unmatched` only when `!hitCycle` so cycle-dependent failures never poison alternative non-cyclic paths.
    *   Whenever Framing §4.1 Step 3 filters a full `subjectMap` (`!embedded` root, `@included`, and Step 4.5 named-`@graph` passes), cache the resulting `List<String>` of matched subject IDs per `(subjectMapIdentity, subframeIdentity, effectiveRequireAll)` on `FramingEngine` (omitting `ordered` from the key because `this.ordered` is final per engine instance, and preserving W3C Step 3 insertion order under `ordered: false`) so repeated `@included` and `@graph` passes reuse the slice in `O(K)` (`O(1)` when `K == 0`).
2. **Node-Frame Matching & Wildcard Node-Frame Rules (§4.2 + Errata Resolutions):**
    *   Value-pattern (`isJsonLdValueObject`) and `@list`-pattern (`isJsonLdListObject`) maps never match as node frames (`return false`, `#t0057`). Define a **wildcard node frame** (`isWildcardNodeFrame(Map<String, Object?> map)`) per W3C Framing §4.2 (`wildcard`) as `isJsonLdNodeObject(map)` whose keys are a subset of `{'@default', '@embed', '@explicit', '@omitDefault', '@requireAll'}` (containing no `@id`, `@type`, `@graph`, `@included`, `@reverse`, or non-keyword property IRIs).
    *   Matchable constraints on a node frame consist of `@id`, non-default `@type` (excluding `@type` whenever it is a default-type map `[{'@default': ...}]`, per W3C Framing's *"Changes since JSON-LD CG Final Report"* appendix), and all non-keyword property keys (ignoring `@embed`, `@explicit`, `@omitDefault`, `@requireAll`, `@default`, `@graph`, `@included`, and `@reverse`). When zero matchable constraints exist, every node in `subjectMap` matches (`#t0013`, `#t0070`, `#tg010`).
    *   **Mandatory `@id` and non-default `@type` vetoes (enforced regardless of `requireAll`):**
        *   `@id` (normalized from scalar `String` or `List<Object?>`): matches iff wildcard `[{}]` (`#t0061`) or contains `node['@id']` (`#t0032`, `#t0033`, `#t0066`); empty `[]` never matches; counts as a real constraint match when present and satisfied (`#t0032`, `#t0033`, `#t0061`, `#t0062`, `#t0066`, `#t0068`).
        *   Non-default `@type` (normalized from scalar `String` or `List<Object?>`): matches iff (a) pattern is `[]` and `node` has no `@type` (`#t0031`), (b) pattern is wildcard `[{}]` and `node` has `>= 1` `@type`, or (c) `node['@type']` intersects the pattern list (`#t0012`); counts as a real constraint match when present and satisfied.
    *   **Full non-keyword property scan (no early OR short-circuit past `[]` vetoes):** Evaluate every non-keyword `prop` in the subframe:
        *   Empty `[]` (`match none`): **immediate `false` veto** if `node[prop]` is non-empty (`#t0023`, `#t0034`); counts as a real match if `node[prop]` is empty.
        *   Absent `node[prop]` with a `@default`-only property frame (`propFrame.containsKey('@default') && isWildcardNodeFrame(propFrame)`): satisfies that property under `requireAll: true` without counting as a real data match (`#t0025`, `#t0061`).
        *   Present `node[prop]`: counts as a real match iff `isWildcardNodeFrame(propFrame)`, `propFrame` is a matching Value Pattern on any value item, `propFrame` is a matching List Pattern on any `@list` item, or `propFrame` is a child Node Frame (evaluated with `childSubframe['@requireAll'] ?? defaultRequireAll`, fixing W3C §4.2 Step 2.9.2) matching `subjectMap[refId]` for any node reference `{'@id': refId}` (`#t0025`, `#t0035`, `#t0066`).
    *   **Order-independent decision (`#t0025`, `#tra01`–`#tra03`):** Under `effectiveRequireAll == true`, match iff zero properties failed and at least one real match occurred; under `effectiveRequireAll == false`, match iff at least one real match occurred.

#### Value Pattern Matching (§4.3 + `"or null"` Fix, Scalar/List Slots, `@direction`, & `@type: @json`) and Iterative List Pattern Matching

| Pattern Aspect | Pattern Slot Value | Match Condition Against Candidate Value / List Object |
| :--- | :--- | :--- |
| Metadata slots (`@type`, ASCII-lowercased `@language`, ASCII-lowercased `@direction`) | `null` (omitted) or `[]` (`match none`) | Candidate slot must be `null` (fixing W3C §4.3 Steps 3.2–3.3 `"or null"` bug, `#t0045`). |
| Metadata slots (`@type`, `@language`, `@direction`) | `{}` or `[{}]` (wildcard) | Candidate slot must be non-`null` (`#t0038`, `#t0039`). |
| Metadata slots (`@type`, `@language`, `@direction`) | Scalar `String` or `List<String>` | Candidate slot must be non-`null` and equal (after ASCII lowercasing on `@language`/`@direction`) to the `String` or an element of the `List` (`#t0036`, `#t0040`–`#t0044`, `#t0065`). |
| `@value` on `@type: @json` candidate (`#t0069`) | Omitted, `{}`, `[{}]`, `[]`, or JSON value | After `@type` matches `'@json'` (or wildcard `[{}]`), omitted/`{}`/`[{}]` matches any `@json` literal; `[]` returns `false` when pattern `@type` is wildcard `{}`/`[{}]`; all other JSON values (including `[]` under explicit `@type: '@json'`) compare via `jsonStructuralEquals(actualValue, patternValue)` in [value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart). |
| `@value` on non-`@json` candidate | Omitted, `{}`, `[{}]`, `[]`, scalar, or `List` | After `@type`, `@language`, and `@direction` match: omitted/`{}`/`[{}]` requires `actualValue != null` (`#t0037`); `[]` fails; otherwise `actualValue` structurally equals the scalar or an element of the `List` (`#t0036`, `#t0042`, `#t0065`). |
| `@list` pattern (`{'@list': pList}`, evaluated iteratively on heap stack under `maxNestingDepth`) | `[]`, `[{}]`, or `[elemPattern]` | `[]` matches empty `vList`; `[{}]` matches non-empty `vList`; `[elemPattern]` matches iff any element of `vList` matches `elemPattern` as a value pattern, iterative nested `@list` pattern, or memoized node-frame match (`#t0056`–`#t0058`, `#t0067`). |

#### Cursor-Indexed `Framing` (§4.1), Amplification Ceiling, Lazy `O(|V| + |E|)` `@reverse`, and Blank-Node `@id` Pruning

1. **Single-Layer Output Amplification Ceiling (`baselineGraphUnits + quotas.maxExpandedNodes!`):** When `quotas.maxExpandedNodes != null`, `FramingEngine` enforces one cumulative output-unit ceiling `baselineGraphUnits + quotas.maxExpandedNodes!` (`documentUrl: inputDocumentUrl ?? frameDocumentUrl`), debiting `1` unit for every allocated Framing map (`output` node map, `{'@id': ...}` stub, `@list` wrapper, `{'@preserve': ...}` wrapper, `@reverse` map), `1` unit for every emitted `@type` list element (`List.of(node['@type'])` and injected `frame['@type']` `@default` elements), `1` unit for every emitted non-keyword property, `@list`, `@included`, `@graph`, or `@reverse` element slot (including read-only leaf value references, while **excluding** top-level `results` root-list append slots and scalar `@id`/`@index` entries), and `Map<Object, int>.identity()`-memoized `computeSubtreeUnits` integer weight **debited on every emission** of a `@type: @json` `@value` payload or injected `propFrame['@default']` element—throwing a stage-qualified `JsonLdQuotaException(quota: JsonLdQuotaKind.maxExpandedNodes)` before Compaction runs whenever amplification exceeds `quotas.maxExpandedNodes!`.
2. **Flag Inheritance Scope (W3C Framing §2.3 Note):** Global `embed`, `explicit`, `requireAll`, and `omitDefault` defaults remain immutable for explicit child subframes; frame-local overrides propagate **only** into synthetic implicit subframes (`{'@embed': [embed], '@explicit': [explicit], '@requireAll': [requireAll]}`) created for unframed properties or `@list` items when no explicit `@list` pattern is active (`#tg009`, `#tin01`).
3. **Step 4.2 `uniqueEmbeds` Scoping, `@included` `@once` Sharing, & Dual Cycle Guards (`#t0013`–`#t0015`, `#t0019`, `#t0048`, `#t0060`, `#tg003`–`#tg010`, `#tin01`–`#tin03`):**
    *   Retain W3C §4.1 Step 4.2 (`if (!embedded && uniqueEmbeds[graphName].contains(id)) continue;`) while resetting `uniqueEmbeds` only on **root top-level** matched subjects (`!embedded && activeProperty == null`) and initializing a fresh `uniqueEmbeds[namedGraphId]` set once upon entering Step 4.5.3 prior to iterating that named graph's matched subjects, recording `id` in `uniqueEmbeds[graphName]` whenever a node is framed or embedded. Root top-level matches (`activeProperty == null`) start with an empty `uniqueEmbeds` table and never skip (`#t0013`–`#t0015`, `#t0019`, `#tp020`, `#tp021`), whereas `activeProperty == '@graph'` (`#tg010`) and `activeProperty == '@included'` (`#tin01`–`#tin03`) share `uniqueEmbeds[graphName]` with the enclosing pass and skip already-embedded subjects.
    *   On `embedded == true`, emit `{'@id': id}` whenever `embed == JsonLdEmbed.never`, `(graphName, id)` is in active embed ancestors (`#t0048`, `#tg003`–`#tg008`), or `embed == JsonLdEmbed.once` and `id` is already in `uniqueEmbeds[graphName]` (`#t0060`).
    *   At Step 4.5 (named `@graph` framing), guard recursion with an `activeGraphs` set on the Framing stack (preventing `<g> <p> "v" <g>` infinite self-recursion): recurse into `graphMap[id]` (using `const <String, Object?>{}` as the subframe when `frame['@graph']` is omitted or `[]`, W3C §4.1 Step 4.5.2) when `id` is a named graph not in `activeGraphs` (suppressing `@merged`/`@default`, and recursing without an explicit `@graph` key only when `graphName != '@merged'`, `#t0048`, `#t0050`, `#tg010`, `#tp049`); when `id` is already in `activeGraphs`, emit `id`'s node properties while omitting the `'@graph'` entry on that inner node.
    *   At Step 4.6 (`@included`), iterate each subframe in `frame['@included']` (`embedded: false`, `activeProperty: '@included'`, `#tin01`–`#tin03`).
4. **Step 4.7 Node Properties, Iterative Detached `@list` Framing, Defaults, & Lazy `O(|V| + |E|)` `@reverse`:**
    *   Copy `@id`, `@type` (`List.of`), and `@index`. For non-keyword properties (skipping unframed properties when `explicit == true`, `#t0026`, and allocating `output[property]` lazily so `0` matched values fall through to Step 4.7.4 defaults, `#tg006`): `isWildcardNodeFrame(propFrame)` emits read-only value objects, detached `@list`s, and framed nodes; value patterns emit matching value objects only (`#t0045`, `#t0065`); `@list` patterns emit matching `@list`s only; and non-wildcard node frames frame node references only (`#t0035`, `#t0066`).
    *   Frame `@list` values iteratively on the `O(1)` heap stack (bounded by `quotas.maxNestingDepth`), allocating detached `{'@list': <Object?>[]}` maps at every nested list level and passing non-node scalar/value items unfiltered (`#t0057` Node 1). Track an optional `Map<String, Object?>? activeListPattern` across list depth (`propFrame` initially when `isJsonLdListObject(propFrame)`, `null` when `propFrame` omits `'@list'` as in `#t0055`): when `activeListPattern == null`, frame node references with the synthetic implicit node frame; when `activeListPattern` holds `{'@list': pList}`, frame node references against `pList[0]` only when `pList` is non-empty and `isJsonLdNodeObject(pList[0])` (`#t0067`, `#t0057` Node 4), **omit** node references whenever `pList` is `[]` or `pList[0]` is a value pattern (`#t0057` Node 3) or nested `@list` pattern, and when descending into a nested child data `{'@list': ...}`, set the child level's `activeListPattern` to `pList[0]` if `pList` is non-empty and `isJsonLdListObject(pList[0])` or `null` otherwise.
    *   After the property loop: inject `frame['@type']` `@default` lists directly onto `output['@type']` without `@preserve` when `@type` is absent and `!omitDefault` (`#t0064`); synthesize `{'@preserve': propFrame['@default'] ?? const <Object?>['@null']}` (setting `hasPreserveWrapper = true`) for absent framed properties when `!(propOmitDefault ?? frameOmitDefault)` (`#t0023`, `#t0027`, `#t0051`, `#t0061`, `#t0063`); and evaluate `@reverse` via a lazy per-`graphName` `O(|V| + |E|)` reverse adjacency index (`reverseProp -> targetId -> reverseSubjectIds`, pre-sorted when `ordered == true`, ignoring `@list`-nested references per §4.1 Step 4.7.5.2, with an empty `[]` `frame['@reverse'][reverseProp]` matching `0` subjects), omitting both empty `reverseDict[reverseProp]` arrays and empty `output['@reverse']` maps (`#t0028`, `#t0029`).
5. **Single-Reference Blank-Node `@id` Pruning (§5.1 Step 17, `#t0062`, `#tp020`–`#tp050`, `#tg010`):**
    *   Record `hadMatchedNodes = results.isNotEmpty`, then traverse `results` iteratively in `O(1)` stack space—skipping **both** `isJsonLdValueObject(map)` and `map.containsKey('@preserve')` subtrees so literal `"_:b0"` strings and shared read-only `@default` templates never collide with data-graph counts or mutate `expandedFrame`. Count `'_:...'` strings across node `@id`, node `@type` (`#tp021`), and `'_:...'` property keys, and remove `'@id'` from every non-value, non-`@preserve` map whose `'_:...'` `@id` has total count `== 1` (`#tg010`, `#tp049`, `#tp050`).

#### Summary of Codified W3C JSON-LD 1.1 Framing Specification Errata

| # | W3C Spec Location | Published W3C Step | W3C 1.1 Conformance Resolution | Verified Tests |
| :--- | :--- | :--- | :--- | :--- |
| 1 | Framing §5.1 Step 14.6 & `expand()` Step 8 | Sets non-default `graph name` to `false`; `expand()` unwraps 1-key `{'@graph': ...}` before `frameDefault` check | Default `graphName` to `'@merged'`; detect `hadTopLevelGraph` prior to `expand()` Step 8 unwrap | `#t0047`, `#t0048`, `#tg010` |
| 2 | Framing §4.1 Step 4.2 | Retains 1.0 `uniqueEmbeds` across root top-level subjects (`activeProperty == null`) while `@graph` / `@included` require Step 4.2 deduplication | Retain Step 4.2 `!embedded` `uniqueEmbeds` skip; reset `uniqueEmbeds` only on root top-level subjects (`!embedded && activeProperty == null`) and Step 4.5.3 named-graph entry | `#t0013`–`#t0015`, `#t0019`, `#t0060`, `#tg010`, `#tin03` |
| 3 | Framing §4.1 Step 4.5.3 | Removes 1.0 `graph stack` while setting `embedded = false` on `@graph` recursion | Track `activeGraphs` on Framing stack (`<g> <p> "v" <g>`) and key embed ancestors by `(graphName, id)` | `#t0048`, `#tg003`–`#tg010` |
| 4 | Framing §4.1 Step 4.6 | Passes enclosing `frame` recursively for `@included` | Iterate each subframe in `frame['@included']` | `#tin01`–`#tin03` |
| 5 | Framing §5.1 Step 18 | Unwraps `@preserve` *before* `compact()` (Step 19) | Keep `@preserve` through `CompactionStepper` (API §6.1 Step 12.4 & §6.2 Step 4.2); unwrap post-compaction with list splicing before `@preserve`-scoped `@null -> null` / `[null] -> []` cleanup | `#t0051`, `#t0061`, `#t0063` |
| 6 | Framing §4.3 Steps 3.2–3.3 & §4.1 Step 4.7.3.3 | `"or t2/l2 is null"` matches typed/lang literals; omits `@direction` and output value filtering | `null` / `[]` pattern slot requires `null` actual slot; handle scalar `String` & `List` slots; filter Step 4.7.3 outputs by pattern kind | `#t0036`–`#t0045`, `#t0065`, `#t0066`, `#t0069` |
| 7 | Framing §4.2 & §4.1 Step 4.7.3.1.1 | Omits `@list` matching; reads `frame['@list']`; treats value patterns as empty node frames | Reject value/list objects in node matching; match `@list` patterns iteratively; use implicit node frame only when no `@list` pattern is active, and omit node items when explicit `@list` pattern is non-node | `#t0055`–`#t0058`, `#t0067` |
| 8 | Framing §4.2 Steps 2.1.2, 2.5–2.9 | `@id` references `@type` / `match none`; early OR short-circuit skips `[]` vetoes; passes parent `requireAll` | `@id: []` never matches and satisfied `@id` counts as a real match; accept scalar `String` `@id`; scan all properties before OR decision; order-independent `@default`; evaluate child `nodePattern['@requireAll'] ?? defaultRequireAll` | `#t0023`–`#t0025`, `#t0031`–`#t0034`, `#t0061`, `#t0066`, `#tra01`–`#tra03` |
| 9 | Framing §4.1 Steps 4.7.4–4.7.6 & §4.2 | Excludes `@type` defaults; nests 4.7.4–4.7.6 inside per-property `<ol>`; pre-creates empty `@reverse` | Ignore `@type: {'@default': ...}` in Frame Matching; inject `@type` `@default` directly without `@preserve`; run 4.7.4–4.7.6 post-loop; omit empty `reverseProp` arrays and empty `@reverse` | `#t0027`–`#t0029`, `#t0064`, `#tg006` |
| 10 | Framing §2.3 / API §5.1 | Boolean-only `@omitDefault` prose; Step 2 `@default` active-property prose vs. Step 13.4.15 coercion & `@null` wrapping; `@json` `{}` wildcard | Accept `'true'`/`'false'` on `@explicit`/`@omitDefault`/`@requireAll`; preserve enclosing `activeProperty` and bare `'@null'` in `@default`; treat `{}`/`[{}]` `@value` as `@json` wildcard | `#t0063`, `#t0069`, `#tg005`, `#tg008` |

### 4. In-Compaction `@preserve`, Dual-Base Compaction Seam, `@type: @json`-Safe Post-Compaction Cleanup, and `JsonLdQuotas` Accounting

#### Package-Internal Raw Compaction Seam, Shared Helpers, & `@preserve` Support

[compaction_stepper.dart](../../packages/jsonld/lib/src/compact/compaction_stepper.dart) exposes package-internal `isNonEmptyContextValue`, `sortMapKeysShallow`, and the dual-base raw compaction drivers (which `compactExpandedSync` / `compactExpandedAsync` also delegate through). [frame_processor.dart](../../packages/jsonld/lib/src/frame/frame_processor.dart) passes `expandedInput: frameOutcome.results` (`List<Object?>`) and projected `JsonLdCompactOptions(baseIri: options.baseIri, compactArrays: options.compactArrays, compactToRelative: options.compactToRelative, ordered: options.ordered, allowJsonNoncharacters: options.allowJsonNoncharacters, quotas: options.quotas, onWarning: options.onWarning)` into `runRawCompaction*`, which normalizes internal omitted-item sentinels to `null`, encapsulates `@graph` keyword/alias compaction inside `RawCompactionOutcome`, and returns raw W3C §6.1 output (`[]` on `0` matches, a collapsed `Map<String, Object?>` on `1` match when `compactArrays == true`, or `List<Object?>` otherwise) prior to W3C API §5.2 Step 8 `[] -> {}` conversion and `@context` wrapping:

```dart
typedef RawCompactionOutcome = ({
  Object? rawCompacted,
  String compactedGraphKey,
});

RawCompactionOutcome runRawCompactionSync({
  required Object? expandedInput,
  required Object? unwrappedContext,
  required Iri? contextBaseUrl,
  required Iri? documentBaseIri,
  required JsonLdCompactOptions options,
  required SyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
  Set<Object>? opaqueJsonContainers,
}); // + Future<RawCompactionOutcome> runRawCompactionAsync(...)
```

1. **Immutable `ActiveContext.baseDisposition` & Speculative-Safe `previousContext` Dual-Base Restoration:**
    *   [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart) defines package-internal `enum ContextBaseDisposition { untouched, resetByNull, setExplicitly }` and `final ContextBaseDisposition baseDisposition;` directly on immutable `ActiveContext` (`untouched` by default in `ActiveContext.initial`, `resetByNull` in `ActiveContext.resetForNull`, `setExplicitly` when [context_stepper.dart](../../packages/jsonld/lib/src/context/context_stepper.dart) commits a non-remote dictionary that processed Step 5.7 `@base`, and preserved across term-only copies). Storing `baseDisposition` on `ActiveContext` leaves `ContextStepDone` and `ContextProcessingStepper.runSync` / `runAsync` unchanged, automatically discards speculative Create Term Definition Step 21.3 term-scoped `@context` mutations when their temporary `ActiveContext` is discarded, and preserves each node's disposition across multi-hop `"@propagate": false` `previousContext` chains and Step 5.1 `null` resets.
    *   `runRawCompaction*` seeds root context evaluation via `ActiveContext.initial(baseIri: options.baseIri, originalBaseIri: contextBaseUrl)` and evaluates `unwrappedContext` with `baseUrl: contextBaseUrl ?? options.baseIri` (so relative remote `@context`/`@import` URLs resolve against `contextBaseUrl ?? options.baseIri`, relative inline `@base` resolves against `options.baseIri ?? contextBaseUrl`, and `[null, {"@base": "sub/"}]` inside a remote frame resolves identically to Frame Expansion without crashing on `frameFromRdf*` or base-less inline `input`).
    *   Once root context evaluation completes, `runRawCompaction*` invokes a recursive `ActiveContext.restoreDocumentBase(documentBaseIri: documentBaseIri, optionsBaseIri: options.baseIri)` helper across `rootActiveContext` and every node in its `previousContext` chain—stamping `originalBaseIri = documentBaseIri ?? optionsBaseIri` and restoring `baseIri` to `(optionsBaseIri ?? documentBaseIri)?.value` when `baseDisposition == untouched`, `(documentBaseIri ?? optionsBaseIri)?.value` when `baseDisposition == resetByNull`, or leaving `baseIri` unchanged when `baseDisposition == setExplicitly`—then runs `CompactionStepper` with `baseUrl: documentBaseIri ?? options.baseIri ?? contextBaseUrl` and computes `compactedGraphKey = stepper.compactKeyword(rootActiveContext, '@graph')`.
2. **In-Compaction `@preserve` Rules (W3C API §6.1 Step 12.4 & §6.2 Step 4.2) and Dual-Site `opaqueJsonContainers`:**
    *   **Term selection (§6.2 Step 4.2):** When compacting a property IRI whose value is `{'@preserve': preserved}`, inspect the first element of `preserved` (when non-empty `List`) or `preserved` (`#t0051`). When that element is `'@null'`, select terms with `typeLanguage = '@any'`, `preferredValues = ['@none', '@any']`, and **all 17 JSON-LD 1.1 container keys** (`@set`, `@list`, `@language`, `@language@set`, `@index`, `@index@set`, `@id`, `@id@set`, `@type`, `@set@type`, `@graph`, `@graph@set`, `@graph@id`, `@graph@id@set`, `@graph@index`, `@graph@index@set`, `@none`) so any container-, type-, or language-mapped term compacts to its short name.
    *   **Pre-Step-12.7 element-level unwrapping, Step 5–11 `@preserve` short-circuit, & Step 12.8.9 container-map bypass (§6.1 Step 12.4, `#t0061`, `#t0063`):** **Before Step 12.7** (empty-list handling) runs on a property's `expandedValue`, flatten each `{'@preserve': preservedList}` entry per element of `preservedList`: splice non-`'@null'`, non-empty-`{}` elements directly into `expandedValue` (so `"@default": []` unwraps to `[]` and enters Step 12.7 to emit `'prop': []`, and `@container: @language`, `@index`, `@id`, `@type`, `@list`, and `@graph` compact non-null defaults identically to regular property values), while keeping `'@null'` sentinels and empty `{}` maps individually wrapped as `{'@preserve': <Object?>[elem]}`. When map compaction encounters a retained `{'@preserve': ...}` map, short-circuit Steps 5–11 (`previousContext` rollback and property-scoped context re-entry) to compact its payload directly under the active context and property into `{'@preserve': compactedValue}` (`#t0061`), and bypass Step 12.8.9 container-map bucketing for **every** retained `{'@preserve': ...}` wrapper (`'@null'` and `{}`) so absent or `{}`-defaulted container-mapped properties emit `'prop': null`, `'prop': []` (under `@set`, `#t0063`), or `'prop': {}` rather than bucketing under `'@none'`.
    *   **Dual-site `@type: @json` registration:** Record detached cloned root `Map`/`List` payloads in `opaqueJsonContainers` (`Set<Object>.identity()`) at **both** `@type: @json` `normalizeParsedJsonValue` sites in `CompactionStepper`—§6.3 coerced unwrap and §6.1 Step 12.6 uncoerced `@value` cloning (covering keyword-aliased `@type`/`@json`/`@value`).
3. **Scoped Post-Compaction Cleanup & 4-Case Root Assembly (`FramingEngine.finalizeCompactedRoot`):**
    *   When `hasPreserveWrapper == true`, run one post-order `O(1)`-stack pass over `rawCompacted` **before** prepending `'@context'`, skipping every container in `opaqueJsonContainers`: unwrap each `{'@preserve': v}` entry (replacing `'@null'` strings inside `v` with `null`), splice `...v` into any enclosing `List` when `v is List`, and **after** splicing, clear any `List` whose elements are non-empty and consist solely of `@preserve`-unwrapped `null`s to `<Object?>[]` (`#t0063`, preserving `[null, 'foo']` on mixed `"@default": ["@null", "foo"]` arrays and never altering user `"@null"` string literals outside `@preserve`).
    *   Assemble the root `Map<String, Object?>` from `(hadMatchedNodes, rawCompacted, omitGraph)` using `compactedGraphKey` according to the [return-shape cardinality matrix](#top-level-return-shape-under-omitgraph-true-vs-omitgraph-false) in §1 (`#t0058`, `#tg001`, `#tp050`, wrapping `1` matched node pruned to `{}` as `[{}]` when `omitGraph: false`).
    *   When `isNonEmptyContextValue(extractedContext)` (`#t0070`), prepend `'@context': normalizeParsedJsonValue(extractedContext)` first (calling `normalizeParsedJsonValue` in [value_normalizer.dart](../../packages/jsonld/lib/src/json/value_normalizer.dart) with its default `maxContainers: null` to detach a defensive copy, since `extractedContext` was already ingress-checked when `frame` was parsed) and apply `sortMapKeysShallow` when `ordered == true`.

#### Resource Quotas & Per-Stage Amplification Enforcement

| `JsonLdQuotas` Field ([quotas.dart](../../packages/jsonld/lib/src/quotas.dart)) | Default | Enforcement Across `frame*` & `frameFromRdf*` | Exception on Breach |
| :--- | :--- | :--- | :--- |
| `maxInputBytes` | `16,777,216` (`16 MiB`) | Cumulative `InputByteBudget` shared across `input` / `Dataset` `rdf:JSON` literals, single-parse `frame`, and all uncached remote `@context` / `@import` payloads | `JsonLdQuotaException(maxInputBytes)` |
| `maxRemoteContexts` | `32` | Per-inclusion-chain remote `@context` / `@import` depth across `input`, `frame`, and scoped compaction contexts | `JsonLdProcessingException(contextOverflow)` |
| `maxRemoteContextLoads` | `64` | Cumulative uncached remote context loads per call via shared `SessionContextCache` (`(url, profile)`) | `JsonLdQuotaException(maxRemoteContextLoads)` |
| `maxContextEvaluations` | `32,768` | Cumulative term-weighted context credits across `input`, `frame`, and `CompactionStepper` | `JsonLdQuotaException(maxContextEvaluations)` |
| `maxExpandedIriLength` | `32,768` | UTF-16 code-unit ceiling on every expanded IRI during `input` and `frame` expansion | `JsonLdQuotaException(maxExpandedIriLength)` |
| `maxQuads` | `1,000,000` | Input quad ceiling in `frameFromRdf` / `frameFromRdfAsync` (`fromRdfInternal`) | `JsonLdQuotaException(maxQuads)` |
| `maxNestingDepth` | `512` | Per-stage JSON ingress depth, context/expansion depth, iterative frame validation / `Frame Matching` / `List Pattern Matching` depth, cursor-indexed `Framing` depth (unaffected by sibling fan-out), and delegated scoped compaction `@context` depth | `JsonLdQuotaException(maxNestingDepth)` |
| `maxExpandedNodes` | `500,000` | Per-stage cap on: (1) `input` expansion maps, (2) `frame` expansion maps, (3) `FramingEngine` uncached `Frame Matching` probes (`<= baselineGraphUnits + maxExpandedNodes`), and (4) `FramingEngine` output amplification (`<= baselineGraphUnits + maxExpandedNodes`, charging `1` per emitted Framing map and `@type`/property/`@list`/`@included`/`@graph`/`@reverse` item slot—excluding root `results` slots—plus `Map<Object, int>.identity()`-memoized `computeSubtreeUnits` weight debited on every emitted `@type: @json` `@value` payload and injected `@default` element) | `JsonLdQuotaException(maxExpandedNodes)` (stage-qualified message) |

### 5. Multi-Repository W3C Conformance Codegen (`1,250` Tests)

[generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) is extended to ingest both W3C test repositories into the single shared deduplicated [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart) map without modifying the `6` existing generated `w3c/json-ld-api` suite files:

1. **Two-Prefix Mount Table, Per-Suite `baseIri` Resolution, & Scoped License Headers:** Replace the single-root base constant with an ordered two-prefix mount table mapping `'https://w3c.github.io/json-ld-api/tests/' -> 'specs/json-ld-api-main/tests'` and `'https://w3c.github.io/json-ld-framing/tests/' -> 'specs/json-ld-framing-main/tests'` (resolved relative to the workspace root regardless of `Directory.current`), parameterizing suite loading by each suite's mount entry and expected `baseIri` (resolving cross-repository references such as [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld)'s `"https://w3c.github.io/json-ld-api/tests/context.jsonld"`). Keep the `w3c/json-ld-api` W3C Software and Document License header unchanged on the `6` existing `test/w3c_*_test.dart` suites (`0` diff on unlisted files), while emitting a dual-repository (`w3c/json-ld-api` + `w3c/json-ld-framing`) header on [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart) and `w3c/json-ld-framing` attribution on [w3c_frame_test.dart](../../packages/jsonld/test/w3c_frame_test.dart).
2. **Offline Committed Suites, Snapshot Provenance, & All-or-Nothing Partial-Checkout Guard:** Committed `test/w3c_*_test.dart` suites and [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart) run completely offline without local [`specs/`](../../specs/) directories (`--check` exits `0` with a skip notice only when **both** [`specs/json-ld-api-main/tests`](../../specs/json-ld-api-main/tests/) and [`specs/json-ld-framing-main/tests`](../../specs/json-ld-framing-main/tests/) are absent, whereas regeneration mode and single-directory partial checkouts exit `1` naming the missing snapshot before writing any files). Local [`specs/json-ld-api-main`](../../specs/json-ld-api-main/) (`1,177` active W3C 1.1 tests, `2,403` deduplicated baseline fixtures) and [`specs/json-ld-framing-main`](../../specs/json-ld-framing-main/) (`92` manifest entries in [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld): `73` active 1.1 + `19` skipped `1.0`) are extracted upstream `main` snapshots harvested only from manifest entries and transitive `@context`/`@import` references (ignoring unreferenced files outside manifest sequences).
3. **[`test/w3c_frame_test.dart`](../../packages/jsonld/test/w3c_frame_test.dart) Generation (`73` Active Tests, `19` Skipped `1.0` Tests):**
    *   Skip the `19` entries carrying `specVersion: "json-ld-1.0"` or `processingMode: "json-ld-1.0"` (`#t0001`–`#t0010`, `#t0016`–`#t0018`, `#t0020`–`#t0022`, `#t0046`, `#t0049`, `#t0059`), generating `73` active JSON-LD 1.1 tests (`70` `PositiveEvaluationTest` and `3` `NegativeEvaluationTest` `#t0052`–`#t0054`) across both `frame(JsonLdInput.iri(inputIri), JsonLdInput.iri(frameIri), ...)` and `frameAsync(...)`.
    *   Map manifest options `omitGraph` (`bool`, default `true`), `ordered`, `embed` (`'@always' -> JsonLdEmbed.always`, `'@once'` or `true -> JsonLdEmbed.once`, `'@never'` or `false -> JsonLdEmbed.never`), `explicit`, `omitDefault`, `requireAll`, `frameDefault`, `base`, `expandContext`, `compactArrays`, and `compactToRelative` onto `JsonLdFrameOptions`.
    *   Assert `jsonLdEquals(actual, expected, ordered: c.ordered)` via [w3c_jsonld_comparator.dart](../../packages/jsonld/test/w3c_jsonld_comparator.dart) (whose `allowBlankNodeBijection` parameter defaults to `false`, verifying exact `_:b0`, `_:b1`, ... agreement on `#t0014`, `#t0015`, `#tp020`, `#tp021`). Because [.pubignore](../../packages/jsonld/.pubignore) already excludes `test/w3c_*.dart`, [w3c_frame_test.dart](../../packages/jsonld/test/w3c_frame_test.dart) is excluded from `pub.dev` tarballs automatically.

--------------------------------------------------------------------------------

## Alternatives Considered

### Alternative A: Separate `package:jsonld/framing.dart` Barrel (`0.1.0` / `0.2.0` Reservation)

*   **Pros:** Matches the forward reservation noted in [jsonld.md](./jsonld.md) and [jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md) and visually separates Framing symbols from `0.1.0` / `0.2.0` exports.
*   **Cons:** Unlike [http_loader.dart](../../packages/jsonld/lib/http_loader.dart) (which exists specifically to keep external `package:http` out of offline dependency closures), Framing introduces zero external dependencies. Because `dart compile js` and `dart2wasm` tree-shake unreferenced top-level functions and classes exported from a barrel when Tier 1B/1C steppers hold zero upward imports into [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/), a third barrel adds an extra barrel `import` for the fifth standard W3C JSON-LD 1.1 operation family with zero web-bundle savings.
*   **Reason for Rejection:** Exporting `frame*`, `frameFromRdf*`, `JsonLdEmbed`, `JsonLdFrameOptions`, and `JsonLdFrameFromRdfOptions` directly from `package:jsonld/jsonld.dart` under the pre-publication workspace policy gives callers one unified core barrel for all five W3C JSON-LD 1.1 operation families while leaving `package:jsonld/http_loader.dart` as the sole opt-in transport barrel.

### Alternative B: Piping `Dataset` Through `JsonLdInput.parsed(fromRdf(dataset))` or Adding `JsonLdInput.dataset(Dataset)` Instead of `frameFromRdf` / `frameFromRdfAsync`

*   **Pros:** Asking callers to compose `frame(JsonLdInput.parsed(fromRdf(dataset)), frame)` avoids two top-level functions and `JsonLdFrameFromRdfOptions`; adding `JsonLdInput.dataset(Dataset)` lets `frame` accept `Dataset` directly without separate `*FromRdf` entry points.
*   **Cons:** Routing `fromRdf(dataset)` through `JsonLdInput.parsed` triggers `normalizeParsedJsonValue` (`maxContainers: quotas.maxExpandedNodes = 500,000`, failing around `~166,667` single-property quads—one-sixth of `defaultMaxQuads = 1,000,000`), charges synthetic `maxInputBytes` against expanded predicate IRIs, and runs a full redundant `ExpansionStepper` pass over already-expanded maps. Adding `JsonLdInput.dataset(Dataset)` to [input.dart](../../packages/jsonld/lib/src/input.dart) pulls [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) (`764` lines) into decode-only `toRdf` / pure JSON-LD `frame*` web bundles and allows invalid `Dataset`-as-`frame` arguments at compile time.
*   **Reason for Rejection:** Dedicated `frameFromRdf` and `frameFromRdfAsync` entry points (symmetric with `0.2.0`'s `compactFromRdf` and `compactFromRdfAsync`) support `Dataset` framing up to `1,000,000` quads without data-graph expansion while keeping [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) tree-shaken out of pure JSON-LD `frame*` bundles.

### Alternative C: Bypassing `NodeMapGenerator` in `frameFromRdf*` or Exposing `preserveBlankNodeLabels` on `JsonLdFrameFromRdfOptions`

*   **Pros:** Feeding [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart)'s internal `graphMap` straight into `FramingEngine` avoids constructing an intermediate expanded list and running `NodeMapGenerator`, while copying `preserveBlankNodeLabels` from `JsonLdCompactFromRdfOptions` keeps `*FromRdfOptions` field lists visually identical.
*   **Cons:** [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart)'s internal `graphMap` retains temporary `@id`-only stub entries for `rdf:type` class IRIs and folded `rdf:nil` list terminators until Step 7–8 filtering, which would match empty `{}` or wildcard `@id` frames and corrupt Framing results unless [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) were coupled to Framing rules. Meanwhile, W3C Framing §5.1 Step 14.7 runs `NodeMapGenerator(BlankNodeIdIssuer())` in [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart), which deduplicates folded `compound-literal` values and unconditionally relabels all multi-reference blank nodes to sequential `_:b0`, `_:b1`, ... prior to Step 17 single-reference blank-node `@id` pruning—making `preserveBlankNodeLabels` a no-op on Framing.
*   **Reason for Rejection:** Running `fromRdfInternal(dataset, options: JsonLdFromRdfOptions(..., preserveBlankNodeLabels: false, ordered: false), byteBudget: byteBudget) -> NodeMapGenerator(BlankNodeIdIssuer()).generate(...)` guarantees exact W3C §7.2 subject maps and identical output maps and `_:bN` numbering relative to `frame(JsonLdInput.json(JsonLdEncoder(..., ordered: false, preserveBlankNodeLabels: false).convert(dataset)), frame)` while omitting a no-op `preserveBlankNodeLabels` option and leaving [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart) and [node_map_generator.dart](../../packages/jsonld/lib/src/node_map/node_map_generator.dart) untouched.

### Alternative D: Unwrapping `@preserve` Prior to `CompactionStepper` (W3C Framing §5.1 Step 18 Literal Prose)

*   **Pros:** Follows the literal step ordering printed in W3C [JSON-LD 1.1 Framing.html](../../specs/JSON-LD%201.1%20Framing.html) §5.1 Steps 18–20 (`unwrap @preserve -> compact() -> replace @null`) and avoids adding `@preserve` handling inside [compaction_stepper.dart](../../packages/jsonld/lib/src/compact/compaction_stepper.dart).
*   **Cons:** Unwrapping `{'@preserve': [...]}` before `CompactionStepper` directly contradicts the `@preserve` compaction steps added in W3C [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html) (§6.1 Step 12.4 and §6.2 Step 4.2) and breaks active W3C 1.1 conformance tests: typed default values fail term selection (`#t0051`), empty-map defaults `{"@default": {}}` drop or miscompact (`#t0061`), and `"@default": ["@null"]` under `@container: @set` fails to preserve array structure prior to `@null` cleanup (`#t0063`).
*   **Reason for Rejection:** Keeping `{'@preserve': [...]}` wrappers through `CompactionStepper` (§6.2 Step 4.2 term-selection inspection, pre-Step-12.7 element-level unwrapping of non-null defaults, and Step 12.8.9 container-map bypass on retained `'@null'` / `{}` sentinels) and unwrapping post-compaction with list splicing prior to sole-`null` clearing passes `#t0051`, `#t0061`, and `#t0063`.

### Alternative E: Adding Framing-Specific `JsonLdQuotas` Fields / `JsonLdQuotaKind` Variants or Unadjusted `500,000`-Map Output Caps

*   **Pros:** Adding `maxFramedNodes` / `maxFrameDepth` fields to [quotas.dart](../../packages/jsonld/lib/src/quotas.dart) and new variants to `JsonLdQuotaKind` gives Framing dedicated quota names, while a raw `500,000` output-map counter avoids computing `baselineGraphUnits`.
*   **Cons:** Expanding `JsonLdQuotas` beyond its existing `8` fields and `JsonLdQuotaKind` beyond its existing `7` variants widens the public quota surface and forces exhaustive `switch (e.quota)` updates across callers when per-stage `maxExpandedNodes` (`500,000`) and `maxNestingDepth` (`512`) with stage-qualified diagnostic messages already express the resource bounds. Conversely, capping total Framing output at a raw `500,000` maps causes non-amplified `1,000,000`-quad `Dataset`s with `500,001` typed subjects or IRI edges to fail in `frameFromRdf*`, while leaving `@type` or leaf value slots uncharged allows `6.55`–`13.1` billion list-slot amplification under `@embed: @always`.
*   **Reason for Rejection:** Keeping `JsonLdQuotas` at `8` fields and `JsonLdQuotaKind` at `7` variants while enforcing `baselineGraphUnits + quotas.maxExpandedNodes!` (computed on `graphMap` prior to `mergeNodeMaps` across all emitted maps, `@type` and item slots, `@type: @json` subtree weights, and `@default` element weights) preserves `1,000,000`-quad `frameFromRdf*` totality and blocks every `@embed: @always` node, `@type`-slot, value-slot, and JSON-literal amplification vector inside `FramingEngine`.

### Alternative F: Disjoint `JsonLdFrameInput` Wrapper Class and `JsonLdInputRole` Field on `JsonLdException`

*   **Pros:** A disjoint `JsonLdFrameInput` wrapper (`const factory` `.json`, `.utf8`, `.parsed`, `.iri`, `.remote`) prevents accidentally swapping `frame(input, frame)` arguments at compile time (mirroring `compact(input, JsonLdContextInput)`), and an optional `JsonLdInputRole? inputRole` field on `JsonLdException` distinguishes inline `input` failures from inline `frame` failures programmatically.
*   **Cons:** Unlike `@context` (`JsonLdContextInput`, which unwraps outer `{"@context": ...}` envelopes and omits `.remote`), a JSON-LD Frame is itself a JSON-LD document (`JsonLdInput` in W3C Framing §5.1), so `JsonLdFrameInput` duplicates all five `JsonLdInput` factories and dispatch plumbing. Adding `JsonLdInputRole` modifies [exception.dart](../../packages/jsonld/lib/src/exception.dart) across every existing processor operation when `JsonLdErrorCode.invalidFrame` / `invalidEmbedValue`, stage-identifying messages, source RFC 6901 `jsonPointer`s, and per-stage `remoteFrameUrl` / `remoteInputUrl` `documentUrl` attribution already localize frame failures.
*   **Reason for Rejection:** Keeping `JsonLdInput frame` and leaving `JsonLdException` unmodified keeps the public input and exception hierarchy minimal and consistent with `0.1.0` / `0.2.0`.

### Alternative G: Resumable `FrameStepper` / `FrameStepYieldLoad` State Machine Inside [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/)

*   **Pros:** Mirrors the `*Stepper` / `*StepResult` class naming used in `ContextProcessingStepper`, `ExpansionStepper`, and `CompactionStepper`.
*   **Cons:** `ContextProcessingStepper`, `ExpansionStepper`, and `CompactionStepper` implement yield/resume state machines solely because remote `@context` and `@import` URLs can suspend mid-traversal on `AsyncDocumentLoader` futures. Framing's middle stage (`mergeNodeMaps`, `Frame Matching`, `Framing`, lazy `@reverse` indexing, and blank-node `@id` pruning) runs exclusively over already-expanded in-memory maps with zero `ActiveContext` evaluations, zero `DocumentLoader` calls, and zero suspension points; building a resumable state machine adds boilerplate with no behavioral benefit.
*   **Reason for Rejection:** Plain synchronous, `0`-`Future`, cursor-indexed heap stacks inside an instantiated `FramingEngine` give `O(1)` native call-stack execution with minimal code complexity across sync and async entry points.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **`omitGraph: true` (`0` vs. `1` vs. `>= 2` Matches) Return-Shape Surprises for Dart Callers:**
    *   *Risk:* Under W3C JSON-LD 1.1's mandatory default `omitGraph: true` (with default `compactArrays: true`), a frame matching `1` subject places that subject's properties directly on the root `Map<String, Object?>`, whereas `>= 2` matches wrap subjects inside `result[graphKey] = [...]` and `0` matches return `{'@context': ...}` or `{}`—causing production `TypeError` or `null` bugs for callers who only tested against a single-match or multi-match fixture.
    *   *Mitigation:* Document the explicit `0` / `1` / `>= 2` return-shape table in the Dartdoc of `frame`, `frameAsync`, `frameFromRdf`, `frameFromRdfAsync`, and `omitGraph` on both option classes, directing query-style callers to pass `omitGraph: false` for a uniform `List<Object?>` under `graphKey` (and to distinguish `0` matches `[]` from `1` pruned blank-node match `[{}]`).
*   **Post-Compaction `@preserve` / `@null` Cleanup Corrupting User `"@null"` Strings, `@type: @json` Literals, or `'@context'`:**
    *   *Risk:* A whole-tree post-compaction pass over `rawCompacted` would turn legitimate user `"@null"` string literals (`Literal.string('@null')`) or `@type: @json` strings into `null`, collapse legitimate `[null]` JSON arrays into `[]`, unwrap user `{"@preserve": ...}` keys inside `@type: @json` payloads, or corrupt `"nullAlias": "@null"` inside `'@context'`.
    *   *Mitigation:* Run post-compaction cleanup **before** prepending `'@context'`, register detached `@type: @json` clones in `opaqueJsonContainers` at **both** coerced (§6.3) and uncoerced (§6.1 Step 12.6) `CompactionStepper` clone sites so `@type: @json` subtrees are skipped completely, and apply `'@null' -> null` replacement, list splicing, and subsequent `[null] -> []` clearing **only to values unwrapped from `{'@preserve': ...}`** (§5.1 Step 20).
*   **Acyclic Diamond-DAG & Bilinear Matching CPU/Memory Amplification Bypassing Tree Quotas:**
    *   *Risk:* Small non-cyclic diamond DAGs (`< 4 KiB` JSON) or multi-subframe `@included` arrays pass ingress byte/container/depth limits yet trigger `O(|V| * D^K)` recursive `Frame Matching` hangs on failing deep node patterns, `|V| * |F|` zero-output memoization heap blowups, `O(|V|^2)` repeated `@included` `subjectMap` rescans, `2^D` node, `@type`-slot, or value-slot duplication under `@embed: @always`, or `45 GiB` `@type: @json` / `@default` deep-cloning OOMs during Compaction, while `<g> <p> "v" <g>` named graphs trigger infinite `@graph` recursion.
    *   *Mitigation:* Memoize cycle-taint-safe three-state `Frame Matching` per `(subjectMap, subframe, requireAll)` (`O((|V| + |E|) * |F|)`) under an independent `baselineGraphUnits + quotas.maxExpandedNodes!` probe counter, cache full-graph Step 3 filtered `List<String>` subject slices across repeated `@included` / `@graph` passes, guard `@graph` transitions with `activeGraphs`, enforce `quotas.maxNestingDepth` (`512`) on iterative validation, matching, list-matching, and framing stacks, and enforce `baselineGraphUnits + quotas.maxExpandedNodes!` (`500,000` extra units, seeded before `mergeNodeMaps` via `computeSubtreeUnits`) inside `FramingEngine` across all emitted maps, `@type` and item slots, and `Map<Object, int>.identity()`-memoized `@type: @json` and `@default` weights debited on every emission.
*   **Partial Local [`specs/`](../../specs/) Checkouts Clobbering Shared [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart):**
    *   *Risk:* Because [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) and [`specs/json-ld-framing-main/`](../../specs/json-ld-framing-main/) are git-ignored external checkouts that both feed one deduplicated [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart), running [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) with only one repository checked out would delete fixtures for the missing repository or half-verify `--check`.
    *   *Mitigation:* Enforce all-or-nothing [`specs/`](../../specs/) validation in [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart): `--check` exits `0` with a skip notice only when **both** directories are absent, whereas regeneration mode (`!checkMode`) and single-directory partial checkouts exit `1` naming the missing checkout prior to writing any files.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security, Denial-of-Service & Diagnostic Redaction:**
    *   **`O(1)` Native Stack & Polynomial Graph Matching:** Frame Expansion, structural validation, `Frame Matching`, `List Pattern Matching`, `Framing`, blank-node `@id` pruning, `CompactionStepper`, and `@preserve` / `@null` cleanup execute on heap-allocated stacks (`O(1)` native call-stack frames, verified at `>= 5,000` depth including nested lists with `maxNestingDepth: null` across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`), with `O((|V| + |E|) * |F|)` memoized matching and `O(|V| + |E|)` lazy `@reverse` indexing.
    *   **Offline-by-Default & Credential/Query Scrubbing:** `frame*` and `frameFromRdf*` default to `offlineSyncDocumentLoader` / `offlineAsyncDocumentLoader`, advertise `LoadDocumentOptions.frameOptions` (`JsonLdProfiles.frame`) on remote frame loads, attribute `documentUrl` per stage (`remoteInputUrl` vs. `remoteFrameUrl`), and route every exception and `JsonLdWarning` through `0.1.0`'s `?query`, `#fragment`, `//***@`, and `Bidi_Control` redaction pipeline in [exception.dart](../../packages/jsonld/lib/src/exception.dart) with zero raw JSON scalar excerpts.
*   **Performance, Memory & Web Bundle Dead-Code Elimination:**
    *   **Zero-`Future` Sync Execution & `1,000,000`-Quad `Dataset` Headroom:** Synchronous `frame` and `frameFromRdf` allocate `0` `Future` instances; `frameFromRdf*` builds `graphMap` synchronously (`fromRdfInternal -> NodeMapGenerator.generate`) before any `await` to release the intermediate expanded `List` immediately, releases `FramingEngine` before `CompactionStepper` runs via `static FramingEngine.finalizeCompactedRoot`, aliases single-graph `@merged` to `@default` in `O(1)`, passes value maps read-only by reference, and shares `SessionContextCache` across frame expansion and compaction.
    *   **Six-Profile + HTTP Positive Control Web Tree-Shaking:** Verified via `7` `dart compile js -O1` tests in [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) so non-framing bundles eliminate [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/), pure JSON-LD `frame*` bundles eliminate [from_rdf_processor.dart](../../packages/jsonld/lib/src/from_rdf/from_rdf_processor.dart), and offline Framing bundles eliminate `package:rfc8785` and `package:http`.
*   **Compatibility, Rollout & Rollback:**
    *   `0.3.0` is additive on top of `package:jsonld` `0.2.0` (`0` changes to sibling packages `package:iri`, `package:xsd`, `package:rfc8785`, `package:rdf_dart`, `package:sparql`, or `package:oxigraph`, and `0` breaking changes to existing `0.1.0`/`0.2.0` `package:jsonld` symbols). Supersession notes in [jsonld.md](./jsonld.md) and [jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md) record the consolidation of Framing into `package:jsonld/jsonld.dart`. Rollback requires reverting only the [`packages/jsonld`](../../packages/jsonld/) `0.3.0` commit range.

--------------------------------------------------------------------------------

## Additional Resources

*   **W3C JSON-LD 1.1 Framing Recommendation (16 July 2020):** [W3C JSON-LD 1.1 Framing TR](https://www.w3.org/TR/json-ld11-framing/) (local Editor's Draft snapshot: [JSON-LD 1.1 Framing.html](../../specs/JSON-LD%201.1%20Framing.html))
*   **W3C JSON-LD 1.1 Framing Test Suite ([frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld)):** [W3C Framing Test Manifest](https://w3c.github.io/json-ld-framing/tests/frame-manifest.html) and [w3c/json-ld-framing](https://github.com/w3c/json-ld-framing) (local workspace snapshot: [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld))
*   **W3C JSON-LD 1.1 Processing Algorithms and API Recommendation & Test Suite:** [W3C JSON-LD 1.1 API TR](https://www.w3.org/TR/json-ld11-api/) and [w3c/json-ld-api](https://github.com/w3c/json-ld-api) (local Editor's Draft snapshot: [JSON-LD 1.1 Processing Algorithms and API.html](../../specs/JSON-LD%201.1%20Processing%20Algorithms%20and%20API.html) and [`specs/json-ld-api-main`](../../specs/json-ld-api-main/))
*   **Milestone 1 (`0.1.0`) & Milestone 2 (`0.2.0`) Specifications:** [jsonld.md](./jsonld.md) and [jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md)

--------------------------------------------------------------------------------

## Future Improvements

*   **W3C JSON-LD 1.2 Framing Standardization Tracking:** Monitor the W3C JSON-LD Working Group's open Framing issues (class-scoped framing, multi-frame documents, and relationship reframing) once a future JSON-LD 1.2 Candidate Recommendation freezes normative algorithms and test manifests.
*   **Compiled Reusable `PreparedJsonLdFrame` Handle:** If profiling high-throughput server endpoints framing millions of small independent payloads against one static frame (with remote contexts pinned in an `InMemoryDocumentLoader` catalog) shows measurable per-call `expandFrameWithMetadata*` overhead, add an immutable pre-expanded frame handle in a minor `0.4.x` release.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Implement `0.3.0` across **four sequential phases** touching **27 target files** (`20` modified, `7` created). Each phase leaves the workspace buildable, `dart analyze --fatal-infos`-clean, `dart doc --dry-run`-clean, and passing all active multi-runtime test suites across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` without stubs or upward cross-tier imports. Multi-runtime test files omit `dart:io`; VM-only [tree_shaking_smoke_test.dart](../../packages/jsonld/test/tree_shaking_smoke_test.dart) retains `@TestOn('vm')`.

### Target Files to Create/Modify

#### Phase 1: Package Version, Tier 0/1B/1C Seams, `ActiveContext.baseDisposition`, `frameExpansion: true`, and `CompactionStepper` `@preserve` Support

*Phase 1 Checkpoint: `dart pub get`, `dart analyze --fatal-infos`, `(cd packages/jsonld && dart doc --dry-run)`, and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 1. [`./packages/jsonld/pubspec.yaml`](../../packages/jsonld/pubspec.yaml) (Modify)

*   **Type / Scope:** Package Manifest (`package:jsonld` `0.3.0`)
*   **Rationale & Proposed Changes:** Bump `version: 0.3.0` and update `description:` to include W3C JSON-LD 1.1 Framing alongside Expansion, Compaction, Flattening, `toRdf`, and `fromRdf`, with zero changes to `dependencies:` or `dev_dependencies:`.

##### 2. [`./packages/jsonld/lib/src/quotas.dart`](../../packages/jsonld/lib/src/quotas.dart) (Modify)

*   **Type / Scope:** Tier 0 Resource-Quota Documentation
*   **Rationale & Proposed Changes:**
    *   Refresh the library Dartdoc from `0.1.0`'s `"shared across expand, toRdf, and fromRdf"` wording to cover all five W3C JSON-LD 1.1 operation families.
    *   Update Dartdoc on `JsonLdQuotas`, `maxNestingDepth` (iterative frame validation, matching, list-matching, framing depth, and delegated scoped compaction `@context` depth), and `maxExpandedNodes` (`FramingEngine` uncached match-probe and output amplification ceilings `baselineGraphUnits + maxExpandedNodes` across emitted maps, `@type`/item slots, and per-emission `@type: @json` and `@default` weights), using inline code backticks for cross-tier processor and `FramingEngine` names and leaving all fields and defaults unchanged.

##### 3. [`./packages/jsonld/lib/src/exception.dart`](../../packages/jsonld/lib/src/exception.dart) (Modify)

*   **Type / Scope:** Tier 0 Exception & Quota-Kind Documentation
*   **Rationale & Proposed Changes:** Update Dartdoc on `JsonLdQuotaKind.maxExpandedNodes` and `JsonLdQuotaKind.maxNestingDepth` to reflect per-stage Framing match-probe/amplification and cursor-stack bounds, and update `JsonLdProfileException` Dartdoc to list `compactFromRdf*` and `frameFromRdf*` alongside `fromRdf` and `JsonLdEncoder`, leaving all classes and enum variants untouched.

##### 4. [`./packages/jsonld/lib/src/input.dart`](../../packages/jsonld/lib/src/input.dart) (Modify)

*   **Type / Scope:** Tier 1B Input Descriptor Documentation
*   **Rationale & Proposed Changes:** Update `JsonLdInput`'s class Dartdoc from `0.1.0`'s `"expand, expandAsync, toRdf, and toRdfAsync"` list to enumerate `expand` / `expandAsync`, `compact` / `compactAsync`, `flatten` / `flattenAsync` / `flattenCompacted` / `flattenCompactedAsync`, `frame` / `frameAsync`, `frameFromRdf` / `frameFromRdfAsync` (`frame` argument), and `toRdf` / `toRdfAsync`, keeping all wrapper classes and package-internal predicates (`isJsonLdNodeObject`, `isJsonLdValueObject`, `isJsonLdListObject`) unchanged.

##### 5. [`./packages/jsonld/lib/src/loader/document_loader.dart`](../../packages/jsonld/lib/src/loader/document_loader.dart) (Modify)

*   **Type / Scope:** Tier 1B `LoadDocumentOptions.frameOptions` Constant
*   **Rationale & Proposed Changes:** Add `static const LoadDocumentOptions frameOptions` (`profile: JsonLdProfiles.frame, requestProfiles: <String>[JsonLdProfiles.frame]`) alongside `LoadDocumentOptions.contextOptions` so dereferencing remote frame IRIs via `HttpDocumentLoader` advertises `Accept: application/ld+json;profile="http://www.w3.org/ns/json-ld#frame", ...` per W3C JSON-LD 1.1 Framing IANA Considerations.

##### 6. [`./packages/jsonld/lib/src/context/active_context.dart`](../../packages/jsonld/lib/src/context/active_context.dart) (Modify)

*   **Type / Scope:** Tier 1B Immutable `ContextBaseDisposition` Field & Recursive `restoreDocumentBase` Helper
*   **Rationale & Proposed Changes:** Define package-internal `enum ContextBaseDisposition { untouched, resetByNull, setExplicitly }` and `final ContextBaseDisposition baseDisposition;` on `ActiveContext` (`untouched` by default in `ActiveContext.initial`, `resetByNull` in `ActiveContext.resetForNull`, and preserved across `withPreviousContextIfAbsent` / term-only copies). Add package-internal recursive `restoreDocumentBase({required Iri? documentBaseIri, required Iri? optionsBaseIri})` updating `originalBaseIri = documentBaseIri ?? optionsBaseIri` and `baseIri` (`(optionsBaseIri ?? documentBaseIri)?.value` when `untouched`, `(documentBaseIri ?? optionsBaseIri)?.value` when `resetByNull`, or unchanged when `setExplicitly`) across `this` and any `"@propagate": false` `previousContext` chain, with zero upward cross-tier imports.

##### 7. [`./packages/jsonld/lib/src/context/context_stepper.dart`](../../packages/jsonld/lib/src/context/context_stepper.dart) (Modify)

*   **Type / Scope:** Tier 1B Step 5.7 `ContextBaseDisposition.setExplicitly` Propagation
*   **Rationale & Proposed Changes:** When `_ContextDictFrame` commits a dictionary that executed Step 5.7 (`map.containsKey('@base') && !parent.isRemoteContext` after `@import` merge), stamp `baseDisposition: ContextBaseDisposition.setExplicitly` onto the resulting `ActiveContext` (and preserve `frame.resultBeforeMap.baseDisposition` otherwise). Leave `ContextStepDone` (`1` field) and `ContextProcessingStepper.runSync` / `runAsync` unchanged so discarded speculative Step 21.3 term-scoped `@context` validations (`_ScopedErrorBarrierFrame`) discard their temporary `ActiveContext` without affecting root `@base` disposition.

##### 8. [`./packages/jsonld/lib/src/expand/expansion_stepper.dart`](../../packages/jsonld/lib/src/expand/expansion_stepper.dart) (Modify)

*   **Type / Scope:** Tier 1B Parameterized `ExpansionStepper(frameExpansion: true)` & `expandFrameWithMetadata*`
*   **Rationale & Proposed Changes:**
    *   Extend `_resolveInputSync` / `_resolveInputAsync` with `LoadDocumentOptions loadOptions = const LoadDocumentOptions()` (forwarded into `loadAndConsumeSync` / `loadAndConsumeAsync`), refactor `expandWithMetadataSync` / `expandWithMetadataAsync` to share one parameterized internal sync/async driver (`frameExpansion: bool`), and expose package-internal `expandFrameWithMetadataSync` and `expandFrameWithMetadataAsync` returning `ExpandedFrameMetadata` (`expanded`, `remoteFrameUrl`, `extractedContext` defaulting to `{}` when absent, and pre-Step-8-unwrap `hadTopLevelGraph` for `#t0047` / `#tg010`) per Technical Plan §2.
    *   Thread `bool frameExpansion` (`false` default) across all five internal expansion frame subclasses. When `frameExpansion == true` and `expandedProperty == '@default'` in `_processSingleMapEntry`, preserve the enclosing `activeProperty` (never setting `activeProperty = '@default'`), intercept immediate scalar strings or 1-level array string elements expanding under `vocab: true` to `'@null'` as bare `'@null'` strings, and push non-`'@null'` values and nested elements with `activeProperty: activeProperty`, `frameExpansion: false`, and suppression of duplicate property-scoped `@context` re-application.
    *   Admit `_kHandledExpansionKeywords` union `_kHandledFrameKeywords = {'@default', '@embed', '@explicit', '@omitDefault', '@requireAll'}` in Step 13.4 when `frameExpansion == true` (dropping all remaining non-`@context` JSON-LD keywords via `return false;`); validate frame IRIs via `Iri.tryParse(s) != null`; guard `@embed` string alias lookup with `!hasKeywordForm(rawStr)`; permit `@default` and `@omitDefault` in Steps 15.1 and 17.1 (exempting `[]` match-none from `@type` vs. `@language`/`@direction` mutual exclusion and recognizing `'@json'`/`['@json']`); and retain `{}` / 1-key `@id` node frames at Step 19, with zero imports of [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/).

##### 9. [`./packages/jsonld/lib/src/compact/compaction_stepper.dart`](../../packages/jsonld/lib/src/compact/compaction_stepper.dart) (Modify)

*   **Type / Scope:** Tier 1C `runRawCompaction*` Dual-Base Seam, Shared Helpers, `@preserve` Support & Dual-Site `opaqueJsonContainers`
*   **Rationale & Proposed Changes:**
    *   Expose package-internal `isNonEmptyContextValue`, `sortMapKeysShallow`, `runRawCompactionSync`, and `runRawCompactionAsync` returning `RawCompactionOutcome = ({Object? rawCompacted, String compactedGraphKey})` (normalizing `identical(stepRes.compacted, _kOmittedCompactedItem) ? null : stepRes.compacted`) per Technical Plan §4, with `compactExpandedSync` / `compactExpandedAsync` delegating through `runRawCompaction*`. Seed root context evaluation via `ActiveContext.initial(baseIri: options.baseIri, originalBaseIri: contextBaseUrl)` with `baseUrl: contextBaseUrl ?? options.baseIri` on `ContextProcessingStepper`, restore post-context base IRIs via `rootActiveContext.restoreDocumentBase(documentBaseIri: documentBaseIri, optionsBaseIri: options.baseIri)`, and run `CompactionStepper` with `baseUrl: documentBaseIri ?? options.baseIri ?? contextBaseUrl`.
    *   Implement Technical Plan §4 `@preserve` compaction: `_compactIri` `@preserve` unwrapping (`#t0051`) with all 17 JSON-LD 1.1 container keys enabled for `'@null'`; **pre-Step-12.7** element-level list splicing of non-`'@null'`, non-empty-`{}` `@default` elements so `"@default": []` emits `'prop': []` via Step 12.7 and container-mapped properties compact non-null defaults identically to regular property values; `_MapCompactFrame` Step 5–11 short-circuiting on retained `{'@preserve': <Object?>[elem]}` `'@null'` / `{}` wrappers; and `_completePropertyItemCompaction` Step 12.8.9 container-map bypass for every retained `expandedItem is Map<String, Object?> && expandedItem.containsKey('@preserve')` wrapper (`#t0061`, `#t0063`).
    *   Record detached `@type: @json` root `Map`/`List` clones in `opaqueJsonContainers` at both §6.3 coerced unwrap and §6.1 Step 12.6 uncoerced `@value` clone sites, with zero imports of [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/).

##### 10. [`./packages/jsonld/test/compaction_stepper_unit_test.dart`](../../packages/jsonld/test/compaction_stepper_unit_test.dart) (Modify)

*   **Type / Scope:** Multi-Runtime Unit Tests for Phase 1 `frameExpansion`, `@preserve`, and `ActiveContext.baseDisposition` Seams
*   **Rationale & Proposed Changes:** Add unit tests across VM, `dart2js`, and `dart2wasm` covering:
    *   `LoadDocumentOptions.frameOptions` and single-parse `expandFrameWithMetadata*` (`hadTopLevelGraph` on 1-key `@graph` frames, non-`Map` `invalidFrame`, `extractedContext = {}` when absent, blank-node `@id`/`@type` rejection with source `jsonPointer`, dropping unpermitted keywords like `@preserve`/`@vocab`, `['@json']` Step 15 retention, `@default`/`@omitDefault` on value and `@list` patterns, alias-aware `@embed` without spurious `keywordFormIgnored` warnings, `'true'`/`'false'` boolean flags, `@default: "@null"` under active `@language`, enclosing-property `@type`/`@id` coercion on compact `@default` scalars, and `@nest` / container-map frame flags).
    *   `runRawCompaction*` (`compactedGraphKey`, omitted-sentinel `null` normalization, `@preserve` `'@null'`, `{}`, `[]`, and mixed `["@null", "foo"]` / non-null multi-item defaults across `@type`-scoped contexts, `@container: @set`, `@language`, `@list`, `@index`, `@id`, `@type`, and `@graph`; dual-site `opaqueJsonContainers` recording under coerced and keyword-aliased uncoerced `@type: @json`; and split `contextBaseUrl` vs. `documentBaseIri` across relative inline `@base`, `"@context": null`, remote `"@context": null`, `[null, {"@base": "sub/"}]`, `"@propagate": false`, and term-scoped `"@context": {"@base": ...}` / `"@context": null` Step 21.3 isolation).

#### Phase 2: Tier 1D [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/) Options, Memoized Matching & Instantiated `FramingEngine`

*Phase 2 Checkpoint: `dart analyze --fatal-infos`, `(cd packages/jsonld && dart doc --dry-run)`, and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 11. [`./packages/jsonld/lib/src/frame/frame_options.dart`](../../packages/jsonld/lib/src/frame/frame_options.dart) (Create)

*   **Type / Scope:** Tier 1D Public Framing Enum & Option Classes (`JsonLdEmbed`, `JsonLdFrameOptions`, `JsonLdFrameFromRdfOptions`)
*   **Rationale & Proposed Changes:** Define `enum JsonLdEmbed` (`always`, `once`, `never`, `final String keyword`), `final class JsonLdFrameOptions`, and `final class JsonLdFrameFromRdfOptions` (importing `RdfDirectionMode` from Tier 0 [quotas.dart](../../packages/jsonld/lib/src/quotas.dart)) per Technical Plan §1, with class and field Dartdoc covering `useNativeTypes`, `useRdfType`, `rdfDirection`, the `0` / `1` / `>= 2` `omitGraph` return-shape table under default `compactArrays: true`, `frameDefault` promotion on top-level `@graph`, `expandContext` data-only scoping, and omission of `preserveBlankNodeLabels`, using inline code backticks for top-level processor names.

##### 12. [`./packages/jsonld/lib/src/frame/framing_engine.dart`](../../packages/jsonld/lib/src/frame/framing_engine.dart) (Create)

*   **Type / Scope:** Tier 1D Instantiated `O(1)`-Stack `FramingEngine`, `computeSubtreeUnits`, `computeBaselineGraphUnits`, `mergeNodeMaps` & Static Root Assembler
*   **Rationale & Proposed Changes:** Implement Technical Plan §§2–4:
    *   `computeSubtreeUnits`, `computeBaselineGraphUnits` (symmetric pre-merge iterative `graphMap` scan—including nested `@list`-of-`@list`s—counting subject maps, `@type` list elements, non-keyword property/`@list` slots, `{'@id': ...}` node-reference maps, `@list` wrapper maps, and `Set<Object>.identity()`-deduplicated `@type: @json` `@value` weights), and `mergeNodeMaps` (`O(1)` single-graph `@merged` alias, direct scalar `@index` copy, and detached `createJsonStructuralSet` multi-graph merge).
    *   Instantiated `final class FramingEngine` (with `frameDocumentUrl` and `inputDocumentUrl` attribution) implementing iterative `O(1)`-stack structural frame validation (skipping non-`@type` `@default` subtrees and `@type: @json` `@value` payloads, validating `@list` patterns, and checking `Iri.tryParse(s) != null` on `@id`/`@type` values bypassing W3C API §5.1 Step 13.4).
    *   `isWildcardNodeFrame` (`isJsonLdNodeObject` subset of `{'@default', '@embed', '@explicit', '@omitDefault', '@requireAll'}`), quota-bounded three-state memoized `Frame Matching` (`O((|V| + |E|) * |F|)` with `hitCycle` taint propagation, full-graph Step 3 `List<String>` slice caching, real-match `@id` counting, scalar/list `@id`, and non-filtering `@type` `@default`), Value Pattern Matching (`"or null"` fix, scalar/list metadata slots, `@direction`, `@type: @json`), and iterative `List Pattern Matching`.
    *   Cursor-indexed `Framing` enforcing `baselineGraphUnits + quotas.maxExpandedNodes!` across emitted maps, `@type`/property/`@list`/`@included`/`@graph`/`@reverse` slots (excluding root `results` slots), and `Map<Object, int>.identity()`-memoized `computeSubtreeUnits` weights debited on every `@type: @json` and `@default` emission, with Step 4.2 `!embedded` `uniqueEmbeds` skipping scoped by root top-level / Step 4.5.3 named-graph resets, read-only value passthrough, iterative detached nested `@list` framing (tracking `activeListPattern` across list depth), direct `@type` `@default` injection, lazy `O(|V| + |E|)` `@reverse` indexing, and Step 17 single-reference blank-node `@id` pruning (skipping value objects and `@preserve` wrappers).
    *   `static finalizeCompactedRoot` (`opaqueJsonContainers`-shielded `@preserve` unwrapping and list splicing prior to `@preserve`-scoped sole-`null` `[null] -> []` clearing, plus 4-case `(hadMatchedNodes, omitGraph)` root assembly reusing `isNonEmptyContextValue` and `sortMapKeysShallow`).

##### 13. [`./packages/jsonld/test/framing_engine_unit_test.dart`](../../packages/jsonld/test/framing_engine_unit_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Standalone Unit & Security Test Suite for `FramingEngine`
*   **Rationale & Proposed Changes:** Test across VM, `dart2js`, and `dart2wasm`:
    *   `>= 5,000`-depth linear node chains, deep node-pattern matching, and `>= 5,000`-depth nested `@list`-of-`@list`s (`maxNestingDepth: null`, verifying `O(1)` native stack), plus `> 600` flat sibling subjects passing under default `maxNestingDepth = 512`.
    *   `82`-node diamond DAG with a `40`-level failing node pattern completing in `O((|V| + |E|) * |F|)` time, full-graph `@included` slice reuse avoiding `O(|V|^2)` rescans, `|V| * |F|` zero-output match-probe ceiling enforcement, `hitCycle`-safe cyclic graph node-pattern matching without cache poisoning, and self-describing `<g> <p> "v" <g>` named-graph termination via `activeGraphs`.
    *   `@embed: @always` diamond-DAG node, `50,000`-`@type` array-slot, `50,000`-string-literal value-slot, `@type: @json`, and `@default` amplification aborting with stage-qualified `JsonLdQuotaException(maxExpandedNodes)` while symmetric pre-merge `baselineGraphUnits` preserves multi-graph, `rdf:type`, and IRI-edge 1:1 totality.
    *   Step 4.2 `uniqueEmbeds` deduplication across `@graph` (`#tg010`) and `@included` vs. root top-level resets, absent-`@list` vs. explicit value-`@list` node-reference omission (`#t0057` Node 3) and nested `@list` descent, `isWildcardNodeFrame` (`#t0025`) vs. node-only subframes, non-`@type` `@default` blank-node/multi-item data subtrees bypassing frame-pattern validation, `@id`-only real-match counting, scalar `String` `@id` / metadata slots, non-filtering `@type: {'@default': ...}` under `requireAll: false`, lazy `O(|V| + |E|)` `@reverse` sorting and empty-property omission, blank-node pruning skipping value objects and `@preserve` subtrees, and post-compaction cleanup preserving mixed `[null, 'foo']` defaults, user `"@null"` string literals, and coerced/aliased-uncoerced `@type: @json` payloads.

#### Phase 3: Top-Level `frame*` & `frameFromRdf*` Processors and `package:jsonld/jsonld.dart` Exports

*Phase 3 Checkpoint: `dart analyze --fatal-infos`, `(cd packages/jsonld && dart doc --dry-run)`, and `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 14. [`./packages/jsonld/lib/src/frame/frame_processor.dart`](../../packages/jsonld/lib/src/frame/frame_processor.dart) (Create)

*   **Type / Scope:** Tier 1D `frame`, `frameAsync` & Package-Internal `frameNodeMap*` Orchestrator (Zero `from_rdf/` Imports)
*   **Rationale & Proposed Changes:**
    *   Implement `frame` (`0` `Future` allocations) and `frameAsync`: call `validateQuotas(options.quotas)`, create shared `(InputByteBudget, SessionContextCache, ContextEvaluationBudget)`, expand `input` (`ordered: false`, `expandContext: options.expandContext`), build `graphMap` via `NodeMapGenerator(BlankNodeIdIssuer()).generate(expandedInput, documentUrl: (remoteInputUrl ?? options.baseIri)?.value)` (releasing `expandedInput` before `frameAsync` expands `frame`), and delegate to `frameNodeMapSync` / `frameNodeMapAsync`.
    *   Implement package-internal `frameNodeMapSync` and `frameNodeMapAsync` (accepting `graphMap`, `frame`, `JsonLdFrameOptions options`, `Iri? remoteInputUrl`, `InputByteBudget byteBudget`, and optional `SessionContextCache` / `ContextEvaluationBudget` defaulted internally for `frameFromRdf*`): expand `frame` via `expandFrameWithMetadata*`, compute pre-merge `baselineGraphUnits` when `options.quotas.maxExpandedNodes != null` (`0` otherwise), select `@default` or `mergeNodeMaps`, run `FramingEngine(..., frameDocumentUrl: (frameMeta.remoteFrameUrl ?? options.baseIri)?.value, inputDocumentUrl: (remoteInputUrl ?? options.baseIri)?.value).frame(...)`, compact `frameOutcome.results` via `runRawCompaction*` (`contextBaseUrl: frameMeta.remoteFrameUrl, documentBaseIri: remoteInputUrl`), and return `FramingEngine.finalizeCompactedRoot(..., omitGraph: options.omitGraph, ordered: options.ordered)`.

##### 15. [`./packages/jsonld/lib/src/frame/frame_from_rdf.dart`](../../packages/jsonld/lib/src/frame/frame_from_rdf.dart) (Create)

*   **Type / Scope:** Tier 1D `frameFromRdf` & `frameFromRdfAsync` `1,000,000`-Quad `Dataset` Framing Entry Points (Zero `context/` Imports)
*   **Rationale & Proposed Changes:** Implement `frameFromRdf` (`0` `Future` allocations) and `frameFromRdfAsync`: call `validateQuotas(options.quotas)`, create `InputByteBudget(options.quotas.maxInputBytes)`, convert `dataset` into `graphMap` synchronously inside a helper (`fromRdfInternal(dataset, options: JsonLdFromRdfOptions(useNativeTypes: options.useNativeTypes, useRdfType: options.useRdfType, ordered: false, rdfDirection: options.rdfDirection, allowJsonNoncharacters: options.allowJsonNoncharacters, preserveBlankNodeLabels: false, quotas: options.quotas), byteBudget: byteBudget)` -> `NodeMapGenerator(BlankNodeIdIssuer()).generate(..., documentUrl: options.baseIri?.value)` so the intermediate expanded `List` is released before `frameFromRdfAsync`'s first `await`), project `JsonLdFrameFromRdfOptions` onto `JsonLdFrameOptions` (`expandContext: null`), and delegate `graphMap` directly to `frameNodeMapSync` / `frameNodeMapAsync` (`remoteInputUrl: null`).

##### 16. [`./packages/jsonld/lib/jsonld.dart`](../../packages/jsonld/lib/jsonld.dart) (Modify)

*   **Type / Scope:** Primary Public Package Barrel (`package:jsonld/jsonld.dart`)
*   **Rationale & Proposed Changes:** Export `JsonLdEmbed`, `JsonLdFrameOptions`, `JsonLdFrameFromRdfOptions` ([frame_options.dart](../../packages/jsonld/lib/src/frame/frame_options.dart)), `frame`, `frameAsync` ([frame_processor.dart](../../packages/jsonld/lib/src/frame/frame_processor.dart)), and `frameFromRdf`, `frameFromRdfAsync` ([frame_from_rdf.dart](../../packages/jsonld/lib/src/frame/frame_from_rdf.dart)) (`20` `export` directives, `20` matching `/// @docImport` directives, `54` public symbols, zero `package:http` imports), and update library Dartdoc (`Choosing Entry Points`, `Scope, Silent Drops, and Offline-by-Default Security`, and `Web Bundle Tree-Shaking`).

##### 17. [`./packages/jsonld/test/frame_processor_test.dart`](../../packages/jsonld/test/frame_processor_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Integration & Security Test Suite for `frame*` and `frameFromRdf*`
*   **Rationale & Proposed Changes:** Verify across VM, `dart2js`, and `dart2wasm`:
    *   Sync/async parity across `frame*` and `frameFromRdf*`, and `0` / `1` / `>= 2` match shapes under `omitGraph: true` vs. `omitGraph: false` (including `compactArrays: false` and `1` blank node pruned to `{}` -> `[{}]`).
    *   `frameFromRdf*` exact parity with `frame(JsonLdInput.json(JsonLdEncoder(..., ordered: false, preserveBlankNodeLabels: false).convert(dataset)), frame)` across named graphs, `rdf:List`, duplicate-folding `compound-literal` / `i18n-datatype`, and multi-referenced blank nodes; `>= 500,001`-quad literal, typed-subject, and IRI-edge `Dataset` framing succeeding under default `JsonLdQuotas()` (`defaultMaxQuads = 1,000,000`); and `JsonLdProfileException` fast-fail on RDF 1.2 `TripleTerm` and `rdf:dirLangString`.
    *   `HttpDocumentLoader` (`MockClient`) sending `JsonLdProfiles.frame` in `Accept`; cross-origin `303`-redirected `remoteInputUrl` vs. `remoteFrameUrl` (including relative inline `@base`, `"@propagate": false`, remote `"@context": null`, `[null, {"@base": "sub/"}]`, term-scoped `"@context": {"@base": ...}`, and `"@context": null` on `frameFromRdf*` / inline `input`); all plain-JSON `effectiveContextUrl` + inline `@context` combinations; `expandContext` isolation from `frame`; shared `SessionContextCache`; `onWarning` forwarding; and `?secret=TOKEN` diagnostic redaction across `remoteInputUrl` and `remoteFrameUrl`.

#### Phase 4: Dual-Repository W3C Conformance Codegen (`1,250` Tests), Tree-Shaking & Documentation

*Phase 4 Checkpoint: With local git-ignored [`specs/json-ld-api-main`](../../specs/json-ld-api-main/) and [`specs/json-ld-framing-main`](../../specs/json-ld-framing-main/) snapshots present (extracted from [w3c/json-ld-api](https://github.com/w3c/json-ld-api) and [w3c/json-ld-framing](https://github.com/w3c/json-ld-framing) if regenerating from a fresh checkout), regenerate W3C suites via `(cd packages/jsonld && dart run tool/generate_w3c_jsonld_tests.dart)` and verify every command in [Verification Plan](#verification-plan) exits `0`.*

##### 18. [`./packages/jsonld/tool/generate_w3c_jsonld_tests.dart`](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) (Modify)

*   **Type / Scope:** Multi-Repository W3C JSON-LD 1.1 Conformance Test Generator (`1,250` Active Tests)
*   **Rationale & Proposed Changes:**
    *   Replace `_w3cJsonLdBaseRoot` with the workspace-root-resolved two-entry mount table (`https://w3c.github.io/json-ld-api/tests/` -> [`specs/json-ld-api-main/tests`](../../specs/json-ld-api-main/tests/) and `https://w3c.github.io/json-ld-framing/tests/` -> [`specs/json-ld-framing-main/tests`](../../specs/json-ld-framing-main/tests/)), parameterize `loadSuite` by each suite's mount entry and expected `baseIri`, enforce all-or-nothing [`specs/`](../../specs/) presence in both generate and `--check` modes, and keep `_w3cSoftwareLicenseHeader` unchanged for the `6` existing `w3c/json-ld-api` suites while adding dedicated dual-repository and `w3c/json-ld-framing` license headers for [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart) and [w3c_frame_test.dart](../../packages/jsonld/test/w3c_frame_test.dart).
    *   Add `_SuiteKind.frame` ([frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld), `expectedActiveCount: 73`, skipping `19` `json-ld-1.0` entries, updating `totalTests` guard from `1177` to `1250`), harvest only manifest-referenced `rawEntry['frame']`/`input`/`expect` files and transitive `@context`/`@import` fixtures, parse all Framing manifest options (`omitGraph` defaulting to `true`, `ordered`, `embed` mapping `'@always' -> JsonLdEmbed.always`, `'@once'`/`true -> JsonLdEmbed.once`, `'@never'`/`false -> JsonLdEmbed.never`, `explicit`, `omitDefault`, `requireAll`, `frameDefault`, `base`, `expandContext`, `compactArrays`, `compactToRelative`), and emit [w3c_frame_test.dart](../../packages/jsonld/test/w3c_frame_test.dart) calling `frame` and `frameAsync` with `JsonLdInput.iri` and asserting `jsonLdEquals(actual, expected, ordered: c.ordered)` ([w3c_jsonld_comparator.dart](../../packages/jsonld/test/w3c_jsonld_comparator.dart)).

##### 19. [`./packages/jsonld/test/w3c_fixtures.dart`](../../packages/jsonld/test/w3c_fixtures.dart) (Modify)

*   **Type / Scope:** Generated Shared Deduplicated W3C Fixture Table
*   **Rationale & Proposed Changes:** Regenerate via [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) to include the input, frame, context, and expected-output fixtures for all `73` active [frame-manifest.jsonld](../../specs/json-ld-framing-main/tests/frame-manifest.jsonld) tests alongside the `2,403` existing deduplicated `0.1.0`/`0.2.0` fixture entries.

##### 20. [`./packages/jsonld/test/w3c_frame_test.dart`](../../packages/jsonld/test/w3c_frame_test.dart) (Create)

*   **Type / Scope:** Generated Multi-Runtime W3C JSON-LD 1.1 Framing Conformance Suite (`73` Active Tests)
*   **Rationale & Proposed Changes:** Generate via [generate_w3c_jsonld_tests.dart](../../packages/jsonld/tool/generate_w3c_jsonld_tests.dart) to verify all `70` positive and `3` negative (`#t0052`–`#t0054`) W3C JSON-LD 1.1 Framing conformance tests across both `frame` and `frameAsync` on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` (automatically excluded from published archives by `test/w3c_*.dart` in [.pubignore](../../packages/jsonld/.pubignore)).

##### 21. [`./packages/jsonld/test/tree_shaking_smoke_test.dart`](../../packages/jsonld/test/tree_shaking_smoke_test.dart) (Modify)

*   **Type / Scope:** `@TestOn('vm')` Six-Profile + HTTP Positive Control `dart compile js -O1` Smoke Test (`7` Compiled Tests)
*   **Rationale & Proposed Changes:**
    *   Add `FramingEngine` to Profiles 1–3's `_kForbidden*Symbols` lists and add a dedicated `_kForbiddenCompactFlattenSymbols` list (`<String>[..._kHttpSymbols, 'FramingEngine']`) for Profile 4 while leaving `_kHttpSymbols` untouched for Profile 5 ([http_loader.dart](../../packages/jsonld/lib/http_loader.dart) positive control).
    *   Add Profile 6a (offline pure JSON-LD `frame` + `frameAsync`, retaining `FramingEngine` and eliminating `fromRdfInternal`) and Profile 6b (offline `frameFromRdf` + `frameFromRdfAsync`, retaining `FramingEngine` and `fromRdfInternal`), asserting that both Profiles 6a and 6b eliminate `package:rfc8785` sentinels (`JcsCanonicalizer`, `JcsException`) and `package:http` sentinels (`HttpDocumentLoader`, `ClientException`, `StreamedResponse`).

##### 22. [`./packages/jsonld/example/jsonld_example.dart`](../../packages/jsonld/example/jsonld_example.dart) (Modify)

*   **Type / Scope:** Runnable Offline Package Example
*   **Rationale & Proposed Changes:** Add a Framing walkthrough demonstrating `frame` and `frameFromRdf` (`JsonLdFrameOptions(omitGraph: false, explicit: true)`, `@embed`, `@default`, and `JsonLdValueEncoder(indent: '  ')`).

##### 23. [`./packages/jsonld/README.md`](../../packages/jsonld/README.md) (Modify)

*   **Type / Scope:** Package Documentation (`0.3.0`)
*   **Rationale & Proposed Changes:** Update version (`^0.3.0`), opening summary link to W3C JSON-LD 1.1 Framing, `Zero-Future Synchronous Hot Path` and `JsonLdValueEncoder` entry-point lists, conformance summary (`1,250` offline multi-runtime W3C 1.1 tests including `73` Framing tests), operations table (`frame` / `frameAsync` and `frameFromRdf` / `frameFromRdfAsync`), `omitGraph: false` uniform-list query guidance, RDF 1.1 `JsonLdProfileException` scope list, and six-profile tree-shaking summary, and remove the `"W3C JSON-LD 1.1 Framing (0.3.0) is planned for a future release"` sentence.

##### 24. [`./packages/jsonld/CHANGELOG.md`](../../packages/jsonld/CHANGELOG.md) (Modify)

*   **Type / Scope:** Package Release History (`0.3.0`)
*   **Rationale & Proposed Changes:** Prepend `## 0.3.0` summarizing W3C JSON-LD 1.1 Framing (`frame`, `frameAsync`, `frameFromRdf`, `frameFromRdfAsync`, `JsonLdEmbed`, `JsonLdFrameOptions`, `JsonLdFrameFromRdfOptions`), `LoadDocumentOptions.frameOptions` (`JsonLdProfiles.frame`), DAG matching/amplification guards, and `1,250` active W3C JSON-LD 1.1 conformance tests across VM, JS, and Wasm.

##### 25. [`./docs/designs/jsonld.md`](./jsonld.md) (Modify)

*   **Type / Scope:** Milestone 1 (`0.1.0`) Specification Supersession Note
*   **Rationale & Proposed Changes:** Extend the top `> [!NOTE]` banner (correcting `0.2.0`'s baseline barrel count to `17` `export` directives / `47` symbols) to record `package:jsonld` `0.3.0` ([jsonld_framing.md](./jsonld_framing.md)) exporting Framing directly from `package:jsonld/jsonld.dart` (`20` `export` directives, `54` public symbols, superseding the earlier `package:jsonld/framing.dart` reservation) and expanding conformance generation to `7` suites (`1,250` active W3C JSON-LD 1.1 tests).

##### 26. [`./docs/designs/jsonld_compaction_flattening_http.md`](./jsonld_compaction_flattening_http.md) (Modify)

*   **Type / Scope:** Milestone 2 (`0.2.0`) Specification Supersession Note
*   **Rationale & Proposed Changes:** Add a top `> [!NOTE]` supersession banner recording `package:jsonld` `0.3.0` ([jsonld_framing.md](./jsonld_framing.md)): consolidation of `frame*`, `frameFromRdf*`, `JsonLdEmbed`, `JsonLdFrameOptions`, and `JsonLdFrameFromRdfOptions` into `package:jsonld/jsonld.dart` (superseding `package:jsonld/framing.dart`), `LoadDocumentOptions.frameOptions`, 3-state `ActiveContext.baseDisposition` tracking across [active_context.dart](../../packages/jsonld/lib/src/context/active_context.dart) and [context_stepper.dart](../../packages/jsonld/lib/src/context/context_stepper.dart), `ExpansionStepper(frameExpansion: true)`, `CompactionStepper` `@preserve` / `runRawCompaction*` / `opaqueJsonContainers`, six-profile + HTTP positive control tree-shaking checks, and `7` W3C suites (`1,250` active tests).

##### 27. [`./README.md`](../../README.md) (Modify)

*   **Type / Scope:** Workspace Root Package Table & Design Document Index
*   **Rationale & Proposed Changes:** Update the `package:jsonld` entry in `## Packages` to list `frame`/`frameAsync` and `frameFromRdf`/`frameFromRdfAsync` (`1,250` W3C 1.1 tests), and append `` * [`docs/designs/jsonld_framing.md`](./docs/designs/jsonld_framing.md) — Architecture and implementation specification for `package:jsonld` `0.3.0` (W3C JSON-LD 1.1 Framing). `` under `## Design Documents`.

### Verification Plan

*   **Workspace Dependency Resolution, Static Analysis & Formatting (from workspace root):**
    *   `dart pub get`
    *   `dart analyze --fatal-infos` (`0` errors, warnings, or infos)
    *   `dart format --output=none --set-exit-if-changed packages/jsonld`
*   **Dual-Repository W3C Codegen Drift, API Documentation, [.pubignore](../../packages/jsonld/.pubignore) & Example Checks:**
    *   `(cd packages/jsonld && dart run tool/generate_w3c_jsonld_tests.dart --check)` (`0` drift across all seven committed W3C suites and [w3c_fixtures.dart](../../packages/jsonld/test/w3c_fixtures.dart) when local [`specs/json-ld-api-main/`](../../specs/json-ld-api-main/) and [`specs/json-ld-framing-main/`](../../specs/json-ld-framing-main/) are present; exits `0` with a skip notice only when both git-ignored [`specs/`](../../specs/) directories are absent, and exits `1` if only one is present)
    *   `(cd packages/jsonld && dart doc --dry-run)` (`0` broken links, ambiguous re-exports, or unresolved doc references across [jsonld.dart](../../packages/jsonld/lib/jsonld.dart) and [http_loader.dart](../../packages/jsonld/lib/http_loader.dart))
    *   `(cd packages/jsonld && dart run example/jsonld_example.dart)`
    *   `grep -qxF 'tool/' packages/jsonld/.pubignore && grep -qxF 'test/w3c_*.dart' packages/jsonld/.pubignore`
*   **Multi-Runtime Conformance, Framing Engine, Security & Tree-Shaking Suites (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`):**
    *   `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` — executes:
        *   Existing Tier 0, `fromRdf`, context/loader, `compact*`/`compactFromRdf*`/`flatten*`/`flattenCompacted*`, and `HttpDocumentLoader` suites;
        *   Phase 1 `frameExpansion: true`, `@preserve` container/type, dual-site `opaqueJsonContainers`, and 3-state `ActiveContext.baseDisposition` `runRawCompaction*` (`"@propagate": false`, remote `"@context": null`, `[null, {"@base": "sub/"}]`, term-scoped Step 21.3 isolation) unit tests;
        *   Phase 2 `FramingEngine` (`>= 5,000`-depth node/list stack safety, `40`-level diamond-DAG `O((|V| + |E|) * |F|)` `hitCycle`-safe memoized matching, full-graph `@included` slice caching, `|V| * |F|` match-probe ceiling, `<g> <p> "v" <g>` cycle guard, symmetric `@type`/slot `baselineGraphUnits + maxExpandedNodes` amplification bounds, user `"@null"` & `@type: @json` cleanup protection) and Phase 3 `frame*`/`frameFromRdf*` (`frameFromRdf*` encoder parity on RDF 1.1 fixtures, `>= 500,001`-quad `Dataset` quota-headroom framing across literal, typed-subject, and IRI-edge workloads, dual-origin base IRIs, plain-JSON `Link` `#context`, `LoadDocumentOptions.frameOptions`) suites;
        *   `@TestOn('vm')` `Six-Profile + HTTP Positive Control` (`7` compiled JS tests) `dart compile js -O1` dead-code-elimination smoke tests;
        *   All `1,250` generated W3C JSON-LD 1.1 conformance tests (`371` `expand` + `449` `toRdf` + `53` `fromRdf` + `15` `remote-doc` + `234` `compact` + `55` `flatten` + `73` `frame`).
*   **Static Five-Tier Import-Graph Hygiene Checks:**
    *   `! grep -rnE --exclude=http_loader.dart --exclude-dir=http "^\s*(///\s*@docImport|import|export)\s+['\"]package:http/" packages/jsonld/lib/` (confirming `package:http` remains isolated to Tier 2)
    *   `! grep -rnE --exclude=jsonld.dart --exclude-dir=frame "^\s*(///\s*@docImport|import|export)\s+['\"].*frame/" packages/jsonld/lib/` (confirming zero upward imports from Tiers 0, 1A, 1B, 1C, or 2 into Tier 1D [`lib/src/frame/`](../../packages/jsonld/lib/src/frame/))
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(jsonld\.dart|http_loader\.dart|frame_from_rdf\.dart|from_rdf/|to_rdf/|http/|jsonld_encoder\.dart|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/|package:http/)" packages/jsonld/lib/src/frame/frame_options.dart packages/jsonld/lib/src/frame/framing_engine.dart packages/jsonld/lib/src/frame/frame_processor.dart` (verifying direct Tier 1D pure-JSON-LD `frame*` import boundary against barrels, [frame_from_rdf.dart](../../packages/jsonld/lib/src/frame/frame_from_rdf.dart), [`from_rdf/`](../../packages/jsonld/lib/src/from_rdf/), [`to_rdf/`](../../packages/jsonld/lib/src/to_rdf/), [`http/`](../../packages/jsonld/lib/src/http/), `Dataset` codecs [jsonld_encoder.dart](../../packages/jsonld/lib/src/codec/jsonld_encoder.dart)/[jsonld_decoder.dart](../../packages/jsonld/lib/src/codec/jsonld_decoder.dart)/[jsonld_codec.dart](../../packages/jsonld/lib/src/codec/jsonld_codec.dart), `package:rfc8785`, and `package:http`)
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(jsonld\.dart|http_loader\.dart|context/|to_rdf/|http/|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/|package:http/)" packages/jsonld/lib/src/frame/frame_from_rdf.dart` (verifying direct Tier 1D [frame_from_rdf.dart](../../packages/jsonld/lib/src/frame/frame_from_rdf.dart) import boundary against barrels, [`context/`](../../packages/jsonld/lib/src/context/), [`to_rdf/`](../../packages/jsonld/lib/src/to_rdf/), [`http/`](../../packages/jsonld/lib/src/http/), decode codecs [jsonld_decoder.dart](../../packages/jsonld/lib/src/codec/jsonld_decoder.dart)/[jsonld_codec.dart](../../packages/jsonld/lib/src/codec/jsonld_codec.dart), `package:rfc8785`, and `package:http`)
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(jsonld\.dart|http_loader\.dart|http/|frame/|compact_processor\.dart|flatten/|expansion_stepper\.dart|node_map/|to_rdf/|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/|package:http/)" packages/jsonld/lib/src/compact/compaction_stepper.dart packages/jsonld/lib/src/compact/inverse_context.dart packages/jsonld/lib/src/compact/compact_from_rdf.dart packages/jsonld/lib/src/compact/compact_options.dart` (confirming expansion-free `compactFromRdf*` boundary)
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(jsonld\.dart|http_loader\.dart|http/|frame/|compact/|flatten/|context/|expand/|node_map/|to_rdf/|loader/|input\.dart|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/|package:http/)" packages/jsonld/lib/src/from_rdf/ packages/jsonld/lib/src/codec/jsonld_encoder.dart` (confirming Tier 1A encode-only purity)
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(jsonld\.dart|http_loader\.dart|http/|frame/|compact/|flatten/|context/|expand/|node_map/|to_rdf/|from_rdf/|jsonld_encoder\.dart|loader/|input\.dart|jsonld_decoder\.dart|jsonld_codec\.dart|package:rfc8785/|package:http/)" packages/jsonld/lib/src/codec/jsonld_value_encoder.dart packages/jsonld/lib/src/exception.dart packages/jsonld/lib/src/quotas.dart packages/jsonld/lib/src/collation/ packages/jsonld/lib/src/json/ packages/jsonld/lib/src/iri/` (confirming Tier 0 leaf purity)

--------------------------------------------------------------------------------

*Drafted with EGM*
