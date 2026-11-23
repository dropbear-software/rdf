# W3C RDF Dataset Canonicalization 1.0 (`package:rdf_dart/canonicalization.dart`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-22

--------------------------------------------------------------------------------

## Overview

The World Wide Web Consortium (W3C) Resource Description Framework (RDF) models data as sets of three-part statements called **triples** (subject, predicate, object) grouped into **datasets** of four-part **quads** (a triple plus an optional graph name separating a single default graph from zero or more named graphs). Datasets frequently contain **blank nodes** (`_:b0` in N-Quads, or `[]` in Turtle and TriG)—local anonymous placeholders that represent resources without assigning a global Internationalized Resource Identifier (IRI). Because blank-node labels have no meaning outside a single document or in-memory object graph, two **isomorphic** datasets (datasets carrying identical information up to a one-to-one renaming of blank nodes and reordering of statements) routinely serialize to different byte sequences.

[W3C RDF Dataset Canonicalization 1.0 (`RDFC-1.0`)](https://www.w3.org/TR/rdf-canon/) (local workspace copy [RDF Dataset Canonicalization.html](../../specs/RDF%20Dataset%20Canonicalization.html)) solves this representation mismatch for RDF 1.1 datasets. Given an RDF 1.1 dataset, `RDFC-1.0` hashes the immediate statement neighborhood ("first-degree quads") and, when symmetries arise, the multi-hop blank-node paths ("N-degree quads") around each blank node using SHA-256 (or SHA-384), assigns deterministic canonical identifiers (`c14n0`, `c14n1`, ...), formats every quad in W3C Canonical N-Quads syntax, and sorts the resulting lines by Unicode scalar code point so any two isomorphic RDF 1.1 datasets produce identical byte output.

`package:rdf_dart` `0.4.0` ([pubspec.yaml](../../packages/rdf_dart/pubspec.yaml)) already provides W3C RDF 1.1 and 1.2 data models, per-line Canonical N-Quads formatting (`package:rdf_dart/nquads.dart`, [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)), pairwise blank-node isomorphism testing (`package:rdf_dart/isomorphism.dart`), and entailment reasoners (`package:rdf_dart/reasoner.dart`, [rdf_dart_reasoner.md](./rdf_dart_reasoner.md)), and its internal Canonical N-Quads statement formatter (`writeCanonicalQuad` in [canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart)) was parameterized by `BlankNodeLabelResolver` specifically for `RDFC-1.0` reuse. This document specifies `package:rdf_dart` `0.5.0`: adding a standalone, synchronous, tree-shakeable `package:rdf_dart/canonicalization.dart` entry point backed internally by pure-Dart `package:crypto` (`^3.0.0`) that passes all `86 / 86` approved conformance tests in the [W3C `rdf-canon` test suite](https://github.com/w3c/rdf-canon) (local workspace copy [manifest.ttl](../../specs/rdf-canon-main/tests/manifest.ttl)) across the Native Dart VM (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).

### Impact, Cost, and Scope

*   **Audience and Impact:** Data-publishing pipelines, content-addressed RDF stores, dataset diffing tools, and cryptographic signing workflows (such as W3C Verifiable Credentials Data Integrity suites) can convert an RDF 1.1 `Dataset` into a Canonical N-Quads string or UTF-8 byte stream (`rdfc10.fuse(utf8.encoder)`) and inspect the input-to-canonical blank-node identifier mapping without mutating caller-owned graphs.
*   **Payoff:** Passes all `86 / 86` official W3C `rdf-canon` conformance tests (`64` evaluation tests, `21` identifier-map tests, and `1` negative poison-dataset test, including 64-bit SHA-384 vectors) across all supported Dart runtimes using a synchronous `dart:convert` `Converter<Dataset, String>` API.
*   **Resource and Bundle Cost:** Introduces `crypto: ^3.0.0` as `package:rdf_dart`'s first hosted runtime dependency, isolated inside `lib/src/canonicalization/` with zero native C/FFI build hooks and no browser Secure Context (`HTTPS`) restriction. Applications importing `rdf_dart.dart`, `ntriples.dart`, `nquads.dart`, `turtle.dart`, `trig.dart`, `isomorphism.dart`, or `reasoner.dart` retain zero canonicalization or `package:crypto` symbols under `dart2js`/`dart2wasm` dead-code elimination, and default SHA-256 callers tree-shake `package:crypto`'s 64-bit `Sha384`/`Sha512` classes.

## The Problem

Developers building RDF publishing, diffing, caching, or signing pipelines in Dart face five gaps today:

1.  **Per-Line `nquads.encode` and Pairwise `isomorphism.dart` Cannot Produce Canonical Dataset Digests:**
    *   `nquads.encode` ([nquads_codec.dart](../../packages/rdf_dart/lib/src/codec/nquads_codec.dart)) normalizes individual statement tokens (whitespace, minimal escapes, lowercase language tags), but assigns blank-node labels from `BlankNode.debugLabel` or encounter order (`_:b0`, `_:b1`, ...) and emits quads in `InMemoryDataset.quads` iteration order (all `defaultGraph` quads followed by `_namedGraphs` in insertion order). Re-parsing the same TriG or N-Quads dataset in a different statement order produces a different output string and a different cryptographic hash.
    *   `areDatasetsIsomorphic` ([isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart)) tests whether two datasets already in memory are structurally equivalent, requiring `O(N)` pairwise comparisons across `N` stored datasets rather than computing a single order-independent canonical byte representation per dataset for `O(1)` content addressing, git line-diffing, or detached signature verification.
2.  **Mismatch Between RDF 1.2 Default Parsers and the RDF 1.1-Only `RDFC-1.0` Standard:**
    *   Every built-in parser in `package:rdf_dart` (`ntriples`, `nquads`, `turtle`, `trig`) accepts RDF 1.2 quoted **triple terms** (`<<( s p o )>>`) and directional language-tagged strings (`rdf:dirLangString`, such as `"مرحبا"@ar--rtl`) by default, and `Dataset` ([dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart)) is an open `abstract interface class` whose shared `writeCanonicalQuad` helper serializes RDF 1.2 constructs without throwing.
    *   W3C `RDFC-1.0` is defined strictly over RDF 1.1 datasets: its neighborhood hashing specifies position markers only for subject (`s`), object (`o`), and graph name (`g`)—leaving blank nodes nested inside `TripleTerm`s undefined—and RDF 1.1 Canonical N-Quads forbids `@lang--dir` directional tags. Accepting RDF 1.2 inputs would produce non-standard hashes, while rejecting them with a Dart `Error` (such as `UnsupportedError`) in an ingestion pipeline would bypass `on Exception catch` blocks and terminate worker isolates without safe diagnostic context.
3.  **Cross-Platform Hashing Trade-Offs Between Browser WebCrypto, Native Toolchains, and Web Bundle Size:**
    *   Using `package:webcrypto` (`SubtleCrypto`) forces `Future`-returning APIs across hundreds of short per-blank-node hash invocations (preventing synchronous `Converter<Dataset, String>` integration), fails at runtime in non-HTTPS browser contexts, and compiles BoringSSL locally via `cmake` and a host C compiler (`gcc`, `clang`, or MSVC) for every native Dart consumer.
    *   Conversely, re-exporting `package:crypto` types or dispatching SHA-256 and SHA-384 through an `enum` `switch` couples public APIs to a third-party package and forces `dart2js` to retain 64-bit integer emulation for `Sha512` even when callers only use SHA-256. Callers needing custom digest algorithms (such as BLAKE2b or SHA3-256) also risk corrupting canonical order if a custom hook hashes UTF-16 code units instead of UTF-8 bytes or returns uppercase hex (`'A'..'F'` sorts before `'a'..'f'`) or delimiter characters (`<`, `>`).
4.  **UTF-16 Code-Unit Sorting vs. W3C Unicode Scalar Collation, Spec Contradictions, and Label Collisions:**
    *   Dart's `String.compareTo` compares UTF-16 code units, placing surrogate pairs (`0xD800..0xDFFF`, encoding supplementary characters `U+10000..U+10FFFF` such as `U+1F303`) *before* Basic Multilingual Plane (BMP) code points `U+E000..U+FFFF` (such as `U+F600`). Using `String.compareTo` inverts W3C Unicode code-point collation whenever quads sharing a prefix mix high-BMP and supplementary characters in intermediate first-degree quad hashes or final Canonical N-Quads line sorting (a regression that W3C `test060` alone does not catch because its `U+F600` and `U+1F303` lines have distinct ASCII subject/predicate prefixes and zero blank nodes).
    *   Informative §4.8.1 of the `RDFC-1.0` specification describes choosing the "shortest gossip path" (comparing string length first), contradicting normative Steps `5.4.4.3`, `5.4.5.5`, and `5.4.6`, which compare paths lexicographically by code point (where `"_:b10"` precedes `"_:b2"`).
    *   When building input-to-canonical blank-node maps for datasets mixing anonymous TriG/Turtle blank nodes (`[]`, `BlankNode()`) with explicit `_:b0` nodes, single-pass fallback numbering lets an earlier anonymous node claim `'b0'` before the explicit `BlankNode('b0')` is visited (complementing W3C `test063m`, which tests explicit `_:b0.._:b2` non-collision against internal temporary `b*` issuers).
5.  **Factorial Permutation Growth on Multi-Graph Duplicates and Adversarial ("Poison") Datasets:**
    *   In `RDFC-1.0` `Hash Related Blank Node`, the graph name is omitted when hashing subject or object relationships. When a benign multi-graph dataset repeats `_:e0 <p> _:e1` across `12` named graphs, the related-node bucket `H_n[hash]` collects `12` identical references to `_:e1`; permuting list positions via Heap's algorithm executes `12! = 479,001,600` identical iterations on a 2-node dataset.
    *   Adversarial symmetric blank-node topologies (**poison datasets**, W3C `RDFC-1.0` §6)—including dense cliques (`test074c`, which recurses only 1 level deep while evaluating `9! = 362,880` permutations per hash), unlabeled symmetric stars (`13!` permutations inside a single call before recursion), clique nodes padded with thousands of cross-graph mentions, and deep linear blank-node chains (`@list` ladders)—bypass single-metric guards and either hang the isolate or trigger uncatchable JavaScript/WebAssembly `StackOverflowError` crashes.

## Goals

*   **Standalone Tree-Shakeable `package:rdf_dart/canonicalization.dart` Entry Point (`0.5.0`):**
    *   Add `crypto: ^3.0.0` to [pubspec.yaml](../../packages/rdf_dart/pubspec.yaml) and expose seven public symbols (`rdfc10`, `RdfCanonicalizer`, `CanonicalizedDataset`, `RdfHashAlgorithm`, `RdfDigestFunction`, `CanonicalizationProfileException`, and `CanonicalizationComplexityException`) solely from `package:rdf_dart/canonicalization.dart`, keeping `package:crypto` private to `lib/src/canonicalization/`.
    *   Retain zero canonicalization or `package:crypto` symbols in `dart compile js -O1` bundles that do not import `canonicalization.dart`, and tree-shake `RdfHashAlgorithm.sha384` (`Sha384`/`Sha512`) when only default `RdfHashAlgorithm.sha256` is referenced.
*   **Fail-Fast RDF 1.1 Conformance Gate With Pipeline-Safe Diagnostics:**
    *   Reject non-RDF-1.1 datasets during the single Step 2 `dataset.quads` scan by failing fast on the first offending quad (`TripleTerm` -> `RdfVersionProfile.rdf12`; `Literal` with non-null `baseDirection` -> `RdfVersionProfile.rdf12Basic`) and throwing `CanonicalizationProfileException` (implementing `Exception`, not `Error`) carrying `detectedProfile` and a `Bidi_Control`-escaped, `//***@`-redacted excerpt of that quad via `formatDiagnosticExcerpt` ([diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart)).
    *   Deduplicate quads via `Set<Quad>` whenever `dataset is! InMemoryDataset` (covering both custom `Dataset` adapters and `UnmodifiableDatasetView` wrappers over custom `Dataset`s), and never mutate the input `Dataset` or call `matchQuads` patterns that materialize lazy secondary (`POS`/`OSP`) indexes on `InMemoryGraph`.
*   **Synchronous `Converter<Dataset, String>` Pipeline and Unprefixed Identifier Maps:**
    *   Implement `RdfCanonicalizer extends Converter<Dataset, String>` (`Dataset`-only input) with `CanonicalizedDataset canonicalize(Dataset)`, `String convert(Dataset)`, `void encodeTo(Dataset, StringSink)`, and `Sink<Dataset> startChunkedConversion(Sink<String>)` (reusing `SingleValueEncoderSink<Dataset>` for `.fuse(utf8.encoder)` streaming).
    *   Return an immutable `CanonicalizedDataset` carrying `canonicalNQuads`, deduplicated `quadCount`, a count-only summary `toString()` omitting statement payloads, and three unmodifiable maps using unprefixed W3C blank-node identifiers (`'e0'`, `'c14n0'`, never `'_:c14n0'`): `blankNodeLabels` (`BlankNode -> 'c14n*'`), two-pass collision-safe `inputBlankNodeIdentifierMap` (`BlankNode -> inputId`), and canonical issuance-ordered `issuedIdentifiersMap` (`inputId -> 'c14n*'`).
    *   Support `RdfHashAlgorithm.sha256` (default), `RdfHashAlgorithm.sha384`, and `RdfHashAlgorithm.custom(RdfDigestFunction)` accepting UTF-8 `Uint8List` bytes and validating returned `List<int>` digest bytes (`0..255` via relational range checks across all Dart runtimes, non-empty) before internal lowercase ASCII hex formatting.
*   **W3C `RDFC-1.0` Collation, Multiset Permutations, and Deterministic Poison-Dataset Quotas:**
    *   Reuse `writeCanonicalQuad` ([canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart)) for first-degree and final quad serialization, apply a shared allocation-free `compareCodePoints` comparator across all six sorting and comparison sites (with deterministic tie-breaking on `List.sort`), and follow normative lexicographical gossip-path comparison.
    *   Iterate over **distinct multiset permutations** in `O(k)` space inside `Hash N-Degree Quads` Step `5.4` so repeated cross-graph mentions collapse without factorial permutation growth, back `IdentifierIssuer` with an insertion-ordered `Map<int, String>` (`O(t)` temporary-issuer cloning), pre-filter multi-blank-node quads for N-degree exploration, and enforce dataset-wide deterministic limits (`maxWorkSteps` and `maxRecursionDepth`, validated `> 0` via `RangeError.value`) throwing `CanonicalizationComplexityException(limitName, maxAllowed, observed)` (matching `ReasonerComplexityException`).
*   **Hermetic Cross-Platform W3C `rdf-canon` Conformance (`86 / 86` Tests):**
    *   Provide an offline generator script ([generate_w3c_canonicalization_tests.dart](../../packages/rdf_dart/tool/generate_w3c_canonicalization_tests.dart) with `--check` mode) generating a `dart:io`-free test suite ([w3c_canonicalization_test.dart](../../packages/rdf_dart/test/w3c_canonicalization_test.dart)) that passes all `86` approved tests in [manifest.ttl](../../specs/rdf-canon-main/tests/manifest.ttl) (including high-complexity positive tests `test044c`–`test046c`, ground Unicode `test060`, map `test063m`, negative poison test `test074c`, SHA-384 `test075c`/`test075m`, and duplicate-quad `test076c`–`test077c`) identically on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

## Non-Goals

*   **Legacy `URGNA2012` Canonicalization:** Implementing the informative legacy `URGNA2012` appendix ([RDF Dataset Canonicalization.html](../../specs/RDF%20Dataset%20Canonicalization.html) Appendix C) is out of scope.
*   **RDF 1.2 Dataset Rewriting or Non-Standard `RDFC-1.0` Extensions:** Translating RDF 1.2 datasets via the draft W3C Group Note [RDF 1.2 Interoperability.html](../../specs/RDF%201.2%20Interoperability.html) (`basic-encode` / `basic-decode`) or inventing custom hashing rules for `TripleTerm` or `rdf:dirLangString` is out of scope.
*   **Single-`Graph` Canonicalization Convenience Overloads:** Input is `Dataset`-only; callers canonicalizing a standalone `Graph` populate a `Dataset`'s `defaultGraph`.
*   **Returning a Cloned Relabeled `Dataset` or Modifying `nquads.encode`:** `canonicalization.dart` does not construct cloned `Dataset` instances with `BlankNode('c14n0')` wrappers, does not alter `package:rdf_dart/nquads.dart`, and does not replace `areDatasetsIsomorphic` in `package:rdf_dart/isomorphism.dart`.
*   **Algorithmic Telemetry Structs or Step-Trace Hooks:** Public `CanonicalizationMetrics` objects and per-step diagnostic callbacks are excluded; complexity counters surface only on `CanonicalizationComplexityException` when bounds are exceeded.
*   **Asynchronous Digest Hooks, Native C/FFI Crypto, or Wall-Clock Timeouts:** `Future`-based hash callbacks, `package:webcrypto` BoringSSL hooks, and non-deterministic `Stopwatch` cutoffs are excluded.
*   **Cryptographic Signing Envelopes:** JWS, COSE, Linked Data Signatures, and W3C Verifiable Credential Data Integrity proof suites layered above canonical N-Quads output are out of scope.

## Open Questions

*   None.

## Critical User Journeys (CUJs)

### CUJ 1: Producing Identical Canonical N-Quads and Digests Across Isomorphic Datasets

*   **Given:** Two RDF 1.1 `Dataset` instances `d1` and `d2` on `vm`, `dart2js`, or `dart2wasm` parsed from differently ordered TriG and N-Quads documents using distinct blank-node labels (`_:alice` / `_:bob` vs. anonymous `[]`), mixed-case language tags (`"chat"@FR` vs. `"chat"@fr`), supplementary Unicode characters (`U+1F303`) alongside BMP Private Use characters (`U+F600`), and named graphs.
*   **When:** A publishing pipeline calls `rdfc10.convert(d1)` and `rdfc10.convert(d2)`, streams `Stream.value(d1).transform(rdfc10.fuse(utf8.encoder))`, and runs `RdfCanonicalizer(hashAlgorithm: RdfHashAlgorithm.sha384)` and `RdfCanonicalizer(hashAlgorithm: RdfHashAlgorithm.custom(customDigest))`.
*   **Then:**
    *   `rdfc10.convert(d1)` and `rdfc10.convert(d2)` return byte-for-byte identical W3C Canonical N-Quads strings with deterministic `_:c14n0`, `_:c14n1`, ... blank-node labels and lines globally sorted by Unicode scalar code point (`U+F600` preceding `U+1F303`).
    *   Streaming via `rdfc10.fuse(utf8.encoder)` emits the UTF-8 byte sequence of that canonical string in ~32 KB batches without mutating `d1` or materializing secondary `POS`/`OSP` indexes on its graphs.
    *   `RdfHashAlgorithm.sha384` matches W3C SHA-384 vectors (`test075c`), and `RdfHashAlgorithm.custom` hashes UTF-8 `Uint8List` inputs and formats validated `0..255` digest bytes to lowercase ASCII hexadecimal across VM, JS, and Wasm.

### CUJ 2: Inspecting Blank-Node Identifier Maps Without Explicit-Label Collisions or Credential Leaks

*   **Given:** A caller parses a TriG dataset containing both anonymous blank-node property lists (`[]`, producing unlabeled `BlankNode()` instances) and explicit `_:b0`, `_:e0` blank nodes (plus an IRI `<https://user:s3cr3t@api.example/doc>`), while retaining Dart `BlankNode` object references in application memory.
*   **When:** The caller runs `final result = rdfc10.canonicalize(dataset)`, looks up `result.blankNodeLabels[heldNode]`, inspects `result.inputBlankNodeIdentifierMap` and `result.issuedIdentifiersMap`, and logs `'$result'`.
*   **Then:**
    *   `result.blankNodeLabels[heldNode]` returns the unprefixed canonical identifier (`'c14n0'`, without `'_:'`) using `BlankNode` object identity because `dataset` was never cloned.
    *   `result.inputBlankNodeIdentifierMap` preserves `'b0'` for the explicit `BlankNode('b0')` and assigns `'b1'` to the earlier unlabeled `BlankNode()` via two-pass reservation, while `result.issuedIdentifiersMap` maps unprefixed input identifiers to `'c14n*'` values in canonical issuance order (`'c14n0'`, `'c14n1'`, ...) matching W3C `RDFC10MapTest` JSON expectations.
    *   `result.toString()` emits a fixed-size summary (`CanonicalizedDataset(quadCount: ..., issuedBlankNodes: ...)`) that never dumps statement payloads or `user:s3cr3t` credentials into logs.

### CUJ 3: Handling RDF 1.2 Rejections and Poison Datasets Safely in Ingestion Pipelines

*   **Given:** A multi-tenant ingestion service processes untrusted external datasets with `try { ... } on Exception catch (e) { ... }`:
    1.  `datasetRdf12` contains an RDF 1.2 `@ar--rtl` literal or `<<( :s :p :o )>>` triple term alongside `<https://admin:pw123@vault.example/item>` (in an `InMemoryDataset`, a custom `Dataset` adapter, or an `UnmodifiableDatasetView` wrapping a custom `Dataset`).
    2.  `datasetMultiGraph` asserts the same blank-node relationship `_:a <http://example/p> _:b` across `15` named graphs.
    3.  `datasetPoison` contains a symmetric `10`-node blank-node clique (`test074c`), a `13`-leaf symmetric star, or a `5,000`-node blank-node chain.
*   **When:** The service invokes `rdfc10.canonicalize(...)` on each dataset.
*   **Then:**
    *   `datasetRdf12` fails fast on the first non-RDF-1.1 quad and throws `CanonicalizationProfileException` (caught by `on Exception catch`), reporting that quad's `RdfVersionProfile` (`rdf12Basic` or `rdf12`) and a bounded excerpt with `admin:pw123` masked as `***` and `Bidi_Control` characters escaped.
    *   `datasetMultiGraph` collapses duplicate cross-graph mentions via multiset permutations and completes without combinatorial slowdown.
    *   `datasetPoison` aborts deterministically before isolate hang, partial sink output, or JS/Wasm `StackOverflowError`, throwing `CanonicalizationComplexityException` with `limitName`, `maxAllowed`, and `observed`.

### CUJ 4: Running Hermetic W3C `rdf-canon` Suites and Verifying Web Bundle Tree-Shaking

*   **Given:** A CI runner executes `dart run tool/generate_w3c_canonicalization_tests.dart --check`, runs `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm`, and runs [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart) compiling minimal entry points with `dart compile js -O1`.
*   **When:** All test targets and JS bundle checks complete.
*   **Then:**
    *   All `86` approved W3C `rdf-canon` tests (`64` `RDFC10EvalTest`, `21` `RDFC10MapTest`, and `1` `RDFC10NegativeEvalTest`) execute without `dart:io` file reads and pass identically across Dart VM, `dart2js`, and `dart2wasm`.
    *   Compiled `dart2js -O1` output for `rdf_dart.dart` and existing codec/isomorphism/reasoner entry points contains zero `RdfCanonicalizer` or `package:crypto` (`Sha256`, `Sha512`) symbols, and an entry point using default `RdfHashAlgorithm.sha256` excludes `Sha384`/`Sha512` 64-bit emulation classes.

## Technical Plan (Architecture)

*(Step anchor tags below—`#ca.*`, `#h1dq.*`, `#hrbn.*`, and `#hndq.*`—refer to the HTML step anchors in W3C `RDFC-1.0` §4.4 Canonicalization Algorithm, §4.6 Hash First Degree Quads, §4.7 Hash Related Blank Node, and §4.8 Hash N-Degree Quads.)*

### 1. Entry Point Isolation, Dependency Boundary, and Module Layout

`packages/rdf_dart` (`version: 0.5.0`) adds `crypto: ^3.0.0` to [pubspec.yaml](../../packages/rdf_dart/pubspec.yaml) and exposes an eighth standalone library entry point at [canonicalization.dart](../../packages/rdf_dart/lib/canonicalization.dart), isolated from the seven existing entry points ([rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart), [ntriples.dart](../../packages/rdf_dart/lib/ntriples.dart), [nquads.dart](../../packages/rdf_dart/lib/nquads.dart), [turtle.dart](../../packages/rdf_dart/lib/turtle.dart), [trig.dart](../../packages/rdf_dart/lib/trig.dart), [isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart), and [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart)):

```text
  Public Entry Point
  ┌────────────────────────────────────────────┐
  │  package:rdf_dart/canonicalization.dart    │
  │  (explicit `show` exports; no crypto leak) │
  └─────────────────────┬──────────────────────┘
                        │
                        ▼
  Internal Canonicalization Package (lib/src/canonicalization/)
  ┌──────────────────────────────────────────┐   ┌───────────────────────────────┐
  │ canonicalizer.dart                       │──►│ canonicalization_types.dart   │
  │ (RdfCanonicalizer, rdfc10, Steps 1-7,    │   │ (RdfHashAlgorithm,            │
  │  Hash First Degree / Related / N-Degree  │   │  RdfDigestFunction,           │
  │  Quads over iterative frame stack)       │   │  CanonicalizedDataset,        │
  └──────┬─────────────┬──────────────┬──────┘   │  Profile/Complexity Exceptions│
         │             │              │          │  and hex validation)          │
         ▼             ▼              ▼          └──────────────┬────────────────┘
  ┌────────────┐ ┌────────────┐ ┌──────────────┐                │
  │code_point_ │ │identifier_ │ │multiset_     │                ▼
  │order.dart  │ │issuer.dart │ │permutation   │ ┌───────────────────────────────┐
  │(scalar     │ │(Issuer +   │ │.dart (O(k)   │ │ package:crypto                │
  │ collation) │ │ 2-pass id) │ │ Algorithm L) │ │ (sha256; tree-shaken sha384)  │
  └────────────┘ └─────┬──────┘ └──────────────┘ └───────────────────────────────┘
                       │
        ┌──────────────┴────────────────────────────┐
        ▼                                           ▼
  ┌─────────────────────────────────────┐ ┌─────────────────────────────┐
  │ Shared Codec Leaf Primitives        │ │ Core RDF Model & Diag       │
  │ • codec/canonical_writer.dart       │ │ • model.dart                │
  │   (writeCanonicalQuad,              │ │ • graph.dart / dataset.dart │
  │    SingleValueEncoderSink)          │ │ • diagnostics.dart          │
  │ • codec/char_classes.dart           │ │   (formatDiagnosticExcerpt) │
  │   (isValidBlankNodeLabel)           │ └─────────────────────────────┘
  └─────────────────────────────────────┘
  (Zero imports of nquads_codec.dart, line_parser.dart, isomorphism/, or reasoner/)
```

*   **Private `package:crypto` Isolation:** `package:crypto` is imported only inside [canonicalization_types.dart](../../packages/rdf_dart/lib/src/canonicalization/canonicalization_types.dart) and never re-exported or referenced in any public parameter or return type ([model.dart](../../packages/rdf_dart/lib/src/model.dart), [graph.dart](../../packages/rdf_dart/lib/src/graph.dart), and [dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart) remain untouched).
*   **Dartdoc Cross-Library Link Hygiene:** Because [dartdoc_options.yaml](../../packages/rdf_dart/dartdoc_options.yaml) promotes `unresolved-doc-reference` and `orphaned-file` to errors, doc comments in `canonicalization.dart`, `canonicalization_types.dart`, `nquads.dart`, and `isomorphism.dart` refer to symbols outside their own library imports using backtick code spans rather than `[...]` doc links.

### 2. Public API Surface and Hash Strategy Tree-Shaking

`package:rdf_dart/canonicalization.dart` exports seven symbols (`rdfc10`, `RdfCanonicalizer`, `CanonicalizedDataset`, `RdfHashAlgorithm`, `RdfDigestFunction`, `CanonicalizationProfileException`, and `CanonicalizationComplexityException`):

```dart
/// Default W3C RDFC-1.0 canonicalizer (SHA-256, bounded work and depth).
const RdfCanonicalizer rdfc10 = RdfCanonicalizer();

/// Synchronous byte-level digest callback accepting UTF-8 input bytes and
/// returning raw digest bytes (each in `0..255`, non-empty).
typedef RdfDigestFunction = List<int> Function(Uint8List utf8Bytes);

/// Cryptographic hash strategy for W3C RDFC-1.0 digest computation.
sealed class RdfHashAlgorithm {
  static const RdfHashAlgorithm sha256 = _Sha256HashAlgorithm();
  static const RdfHashAlgorithm sha384 = _Sha384HashAlgorithm();
  const factory RdfHashAlgorithm.custom(RdfDigestFunction digest) =
      _CustomHashAlgorithm;
}

/// Converts RDF 1.1 [Dataset] instances into W3C RDFC-1.0 Canonical N-Quads.
final class RdfCanonicalizer extends Converter<Dataset, String> {
  static const int defaultMaxWorkSteps = 100000;
  static const int defaultMaxRecursionDepth = 512;

  final RdfHashAlgorithm hashAlgorithm;
  final int maxWorkSteps;
  final int maxRecursionDepth;

  const RdfCanonicalizer({
    this.hashAlgorithm = RdfHashAlgorithm.sha256,
    this.maxWorkSteps = defaultMaxWorkSteps,
    this.maxRecursionDepth = defaultMaxRecursionDepth,
  });

  CanonicalizedDataset canonicalize(Dataset dataset);

  @override
  String convert(Dataset input);

  void encodeTo(Dataset dataset, StringSink out);

  @override
  Sink<Dataset> startChunkedConversion(Sink<String> sink);
}

/// Result of W3C RDFC-1.0 canonicalization (Section 4.4 Step 7).
final class CanonicalizedDataset {
  /// Globally sorted W3C Canonical N-Quads representation.
  final String canonicalNQuads;

  /// Count of distinct quads serialized into [canonicalNQuads].
  final int quadCount;

  /// Unmodifiable map from each input [BlankNode] to its unprefixed canonical
  /// identifier (`'c14n0'`, `'c14n1'`, ...).
  final Map<BlankNode, String> blankNodeLabels;

  /// Unmodifiable map from each input [BlankNode] to its collision-safe
  /// unprefixed input identifier (`'e0'`, `'b0'`, ...).
  final Map<BlankNode, String> inputBlankNodeIdentifierMap;

  /// Unmodifiable map from unprefixed input blank-node identifier to
  /// unprefixed canonical identifier (`'c14n0'`, `'c14n1'`, ...), iterating
  /// entries in canonical issuance order (W3C RDFC-1.0 §4.4 Step 6).
  final Map<String, String> issuedIdentifiersMap;

  @override
  String toString(); // Count-only summary omitting quad payloads
}

/// Thrown when an input `Dataset` contains an RDF 1.2 (`1.2-basic` or `1.2`)
/// construct unsupported by W3C RDFC-1.0.
final class CanonicalizationProfileException implements Exception {
  final RdfVersionProfile detectedProfile;
  final String offendingQuadExcerpt;
  String get message;

  const CanonicalizationProfileException(
    this.detectedProfile,
    this.offendingQuadExcerpt,
  );

  @override
  String toString();
}

/// Thrown when Hash N-Degree Quads exceeds `maxWorkSteps` or
/// `maxRecursionDepth`.
final class CanonicalizationComplexityException implements Exception {
  /// Name of the breached quota (`'maxWorkSteps'` or `'maxRecursionDepth'`).
  final String limitName;
  final int maxAllowed;
  final int observed;

  const CanonicalizationComplexityException(
    this.limitName,
    this.maxAllowed,
    this.observed,
  );

  @override
  String toString();
}
```

*   **Polymorphic `const` Hash Presets for `dart2js` Tree-Shaking:** In `package:crypto`, `sha256` uses 32-bit `Uint32List` words whereas `sha384` delegates to the 64-bit `Sha512` implementation (pulling 64-bit integer emulation into JavaScript builds). Implementing `RdfHashAlgorithm` as a `sealed` hierarchy with independent zero-field `const` classes (`_Sha256HashAlgorithm`, `_Sha384HashAlgorithm`) and virtual internal `hashUtf8(String input)` dispatch—rather than an `enum` `switch`—allows `dart2js` and `dart2wasm` to eliminate `_Sha384HashAlgorithm` and `Sha512` whenever `RdfHashAlgorithm.sha384` is unreferenced, and to eliminate `package:crypto` when only `RdfHashAlgorithm.custom` is used.
*   **Cross-Runtime Byte Validation and Lowercase Hex Encoding:** `_CustomHashAlgorithm` encodes the input string to UTF-8 (`Uint8List`), invokes `digest`, and validates + formats the returned `List<int>` in a single pass—rejecting empty lists and any element with `byte < 0 || byte > 0xFF` via `FormatException` (avoiding `dart2js` 32-bit unsigned bitwise truncation on `> 32`-bit IEEE-754 integers) while fast-pathing `Uint8List` results—and emits lowercase ASCII hex (`[0-9a-f]`). Callers cannot hash UTF-16 code units or inject uppercase hex (`'A'..'F'`), `0x` prefixes, or `<`/`>` characters into gossip paths.
*   **Exception-Atomic Conversion & Map-Free Fast Path:**
    *   `canonicalize`, `convert`, `encodeTo`, and `startChunkedConversion` validate `maxWorkSteps > 0` and `maxRecursionDepth > 0` eagerly via `RangeError.value` before scanning `dataset.quads`.
    *   `convert(dataset)` and `encodeTo(dataset, out)` execute the shared `_runCanonicalization(dataset)` pipeline and consume only its sorted Canonical N-Quads lines, skipping construction of the three unmodifiable `Map` views built by `canonicalize(dataset)`.
    *   `encodeTo(dataset, out)` and `startChunkedConversion(sink)` (wrapping `SingleValueEncoderSink<Dataset>` and `BatchingStringSink` from [canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart)) compute canonical labels and sort all output lines *before* writing to `out`, ensuring `0` characters are written if `CanonicalizationProfileException` or `CanonicalizationComplexityException` is thrown.

### 3. Execution Pipeline, Single-Pass RDF 1.1 Gate, and Dense Indexing

```text
  Dataset ──► [1] Validate maxWorkSteps > 0 & maxRecursionDepth > 0 (RangeError.value)
          ──► [2] Single pass over dataset.quads (W3C §4.4 Step 2):
                  • Fail fast on first non-RDF-1.1 quad:
                    TripleTerm (rdf12) or baseDirection != null (rdf12Basic)
                    ─► throw CanonicalizationProfileException (redacted excerpt)
                  • Deduplicate via Set<Quad> whenever dataset is! InMemoryDataset
                  • Index distinct BlankNodes -> dense 0..B-1 IDs
                  • Populate blankNodeToQuads[id] (set of mentioning quads for #h1dq)
                    and multiBlankNodeQuads[id] (quads with >= 2 distinct blank nodes for #hndq)
          ──► [3] Fast paths:
                  • Q == 0 ─► return "" (and empty maps)
                  • B == 0 ─► writeCanonicalQuad x Q + compareCodePoints sort ─► return
          ──► [4] Step 3 (#h1dq): compute & memoize firstDegreeHashes[0..B-1], group hashToBlankNodes
          ──► [5] Step 4 (#ca.4): sort unique-bucket hashes via compareCodePoints ─► issue c14n*
          ──► [6] Step 5 (#hndq): for remaining multi-node hashes (compareCodePoints order):
                  • Run frame-stack Hash N-Degree Quads with multiset permutations + dataset-wide quotas
                  • Sort hash path list by (result.hash, insertionOrder) ─► issue c14n*
          ──► [7] Step 6 & 7 (#ca.6-#ca.7): format Q quads with c14n*, sort via compareCodePoints,
                  build 2-pass inputBlankNodeIdentifierMap & issuedIdentifiersMap if requested
```

*   **Unified Single-Pass Fail-Fast RDF 1.1 Gate:** Because `Dataset` is an open `abstract interface class` ([dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart)) and `writeCanonicalQuad` formats RDF 1.2 terms without error, RDF 1.1 validation runs directly inside the single Step 2 scan over `dataset.quads` without calling `dataset.minimumProfile`. On the first quad whose `object` is a `TripleTerm` (`rdf12`) or a `Literal` with non-null `baseDirection` (`rdf12Basic`), the canonicalizer formats `formatDiagnosticExcerpt(quad.toString())` (`<= 120` code units, `//***@` authority redaction, `Bidi_Control` escaping) and throws `CanonicalizationProfileException` immediately. `InMemoryDataset`, `UnmodifiableDatasetView` (including views wrapping custom `Dataset`s), and custom `Dataset` adapters share one identical code path where `detectedProfile` and `offendingQuadExcerpt` always describe the same offending quad.
*   **Non-Mutating Deduplication, Dense IDs, and Mention Partitioning:**
    *   `dataset.quads` is iterated once into a local `List<Quad>` without calling `dataset.matchQuads(...)` or `graph.match(...)` (preserving lazy secondary `POS`/`OSP` index state on `InMemoryGraph`). Whenever `dataset is! InMemoryDataset`, quads pass through a temporary `Set<Quad>` during this scan so duplicate quads (`test076c`, `test077c`) from custom `Dataset`s or `UnmodifiableDatasetView(customDataset)` wrappers are eliminated before indexing.
    *   Each distinct `BlankNode` across `subject`, `object`, and `graphName` receives a dense integer ID `0..B-1` via `Map<BlankNode, int>` (`BlankNode` object identity).
    *   Per W3C `RDFC-1.0` §4.2 and `#ca.2.1`, `blankNodeToQuads[id]` stores the *set* of quads mentioning `id` (adding a self-loop quad like `_:e0 <p> _:e0` once to `blankNodeToQuads[id]` rather than once per slot). Quads mentioning two or more distinct blank nodes are also recorded in `multiBlankNodeQuads[id]` so `Hash N-Degree Quads` (`#hndq.3`) skips ground-property quads on blank nodes during multi-hop exploration.

### 4. Unicode Scalar Code-Point Collation and Shared `writeCanonicalQuad`

*   **Allocation-Free `compareCodePoints`:** Every string ordering and comparison site in `RDFC-1.0` uses a single comparator matching `IriReference.compareTo` in `package:iri` ([iri_reference.dart](../../packages/iri/lib/src/iri_reference.dart), [iri.md](./iri.md)): walking UTF-16 code units until the first mismatch `ca != cb`, adjusting surrogate vs. high-BMP rank individually on any operand `>= 0xD800` so BMP `U+E000..U+FFFF` orders before supplementary `U+10000..U+10FFFF` (`U+F600 < U+1F303`) in `O(min(|a|, |b|))` time with zero heap allocations, and falling back to string length when one string is a prefix of the other.
    *   Applied at all six normative comparison sites:
        1.  `#ca.4`: sorting unique first-degree hashes.
        2.  `#ca.5`: sorting shared first-degree hashes.
        3.  `#ca.5.3`: sorting `hash path list` entries by `result.hash`, paired with an integer insertion-order tie-breaker on the entry struct so Dart's unstable `List.sort` (`length > 32`) stays deterministic when automorphic nodes produce identical N-degree hashes.
        4.  `#h1dq.4`: sorting serialized `_:a` / `_:z` quad lines before hashing.
        5.  `#hndq.5`: sorting `related hash` keys in `H_n`.
        6.  `#hndq.5.4.4.3`, `#hndq.5.4.5.5`, `#hndq.5.4.6` (comparing candidate `path` against `chosenPath`) and `#ca.7` (sorting final Canonical N-Quads lines).
*   **Normative Lexicographical Gossip-Path Ordering:** Steps `5.4.4.3` and `5.4.5.5` implement the normative prefix-pruning rule (`chosenPath != null && path.length >= chosenPath.length && compareCodePoints(path, chosenPath) > 0`), and Step `5.4.6` implements `chosenPath == null || compareCodePoints(path, chosenPath) < 0`, ignoring the contradictory length-first prose in informative §4.8.1.
*   **Reusing `writeCanonicalQuad` Without Duplicating N-Quads Serialization:** Both `#h1dq.3` (mapping the focus blank node to `'a'` and all other blank nodes to `'z'`, memoizing `firstDegreeHashes[focusId]` for `O(1)` lookup in `#hrbn.4`) and `#ca.7` (mapping each blank node to its issued `'c14n*'` label) format quads directly via `writeCanonicalQuad` ([canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart)).

### 5. `Map<int, String>` `IdentifierIssuer`, Multiset Permutations, and Frame-Stack Quotas

*   **Insertion-Ordered `Map<int, String>` `IdentifierIssuer` (`O(t)` Cloning):** Internal `IdentifierIssuer` (`prefix` `'c14n'` or `'b'`) keys issued identifiers by dense `int` IDs (`0..B-1`) inside a Dart `<int, String>{}` (`LinkedHashMap<int, String>`) alongside `int _counter`. Because Dart's default map preserves insertion order, `_issued.keys` tracks canonical issuance order directly without a second list, the uncopied dataset-wide `canonicalIssuer` uses `O(B)` total space, and cloning `temporaryIssuer` in `#hndq.5.4.1` copies only the `t` temporary IDs actually issued along the active gossip path (`O(t)` time and space rather than `O(B)`, preventing `O(B^2)` churn on multi-thousand-component datasets and multi-GB allocations on padded poison datasets).
*   **In-Place Distinct Multiset Permutations (`O(k)` Memory):**
    *   In `#hndq.3.1`, for each quad in `multiBlankNodeQuads[focusId]`, every blank-node slot (`'s'`, `'o'`, `'g'`) whose dense ID differs from `focusId` computes `Hash Related Blank Node` (`#hrbn`) and appends that related ID to `H_n[relatedHash]`. If the same related blank node appears in multiple slots of one quad (for example `_:focus <p> _:c _:c`), `#hndq.3.1` visits each slot separately (`'o'` and `'g'`), producing their respective position-tagged hashes.
    *   Before `#hndq.5.4`, each bucket's `Int32List` of length `k` is sorted ascending and stepped in place via Knuth's Algorithm L (`nextMultisetPermutation`). Identical dense IDs (`[e1, e1, ..., e1]` from repeated quads across `M` named graphs) yield `1` distinct permutation instead of `M!`, while distinct IDs enumerate all `k!` permutations in deterministic order and repeated mentions within a permutation still emit `_:bX` on every occurrence while recursing only on first unissued encounter.
*   **Iterative Frame-Stack Execution and Dataset-Wide Complexity Quotas:**
    *   `Hash N-Degree Quads` executes on an explicit heap-allocated `List<_NQuadsFrame>` stack rather than recursing on the native Dart call stack, guaranteeing `O(1)` native call-stack frames across Dart VM, `dart2js`, and `dart2wasm` at any configured `maxRecursionDepth`.
    *   Two deterministic counters guard execution:
        1.  `workSteps` (a single dataset-wide counter initialized once per canonicalization call, charged `+1` on every `_NQuadsFrame` push, `+1` on every `#hndq.3.1.1` `Hash Related Blank Node` digest evaluation, and `+1` on every distinct multiset permutation evaluated in `#hndq.5.4`): if `workSteps > maxWorkSteps` (`defaultMaxWorkSteps = 100000`), throw `CanonicalizationComplexityException('maxWorkSteps', maxWorkSteps, workSteps)`.
            *   *Calibration:* Positive high-complexity W3C tests `test044c`–`test046c` (two 6-node cubic components, max bucket size `3`) consume `~10,000` work steps (`10x` headroom below `100,000`), whereas negative poison test `test074c` (`10`-node clique, `9! = 362,880` permutations on the first node), `13`-leaf unlabeled symmetric stars, and cliques padded with cross-graph mentions all trip `maxWorkSteps` deterministically.
        2.  `frames.length` (active recursion depth, where top-level `#ca.5.2.4` frame is depth `1`): checked *before* pushing and charging a child frame in `#hndq.5.4.5.1`; if `frames.length >= maxRecursionDepth` (`defaultMaxRecursionDepth = 512`), throw `CanonicalizationComplexityException('maxRecursionDepth', maxRecursionDepth, frames.length + 1)`.

### 6. Two-Pass `inputBlankNodeIdentifierMap` and W3C `rdf-canon` Codegen

*   **Collision-Safe Two-Pass `inputBlankNodeIdentifierMap`:**
    When `canonicalize(dataset)` builds `blankNodeLabels`, `inputBlankNodeIdentifierMap`, and `issuedIdentifiersMap` from `_CanonicalizationOutput`:
    1.  *Pass 1 (Reserve Explicit Labels):* Iterate dense blank-node IDs `0..B-1` in Step 2 encounter order. If `node.debugLabel` is non-null, satisfies `isValidBlankNodeLabel(candidate)` ([char_classes.dart](../../packages/rdf_dart/lib/src/codec/char_classes.dart)), and has not yet been claimed, reserve `candidate` for that node.
    2.  *Pass 2 (Assign Fallback `b0`, `b1`, ...):* For every remaining blank node (unlabeled `BlankNode()` from Turtle/TriG `[]`, syntactically invalid `debugLabel`, or duplicate `debugLabel`), assign the next unclaimed `'b$k'` identifier.

    All three maps (`blankNodeLabels`, `inputBlankNodeIdentifierMap`, and `issuedIdentifiersMap`) store unprefixed identifiers (`'e0'`, `'b0'`, `'c14n0'`), and `issuedIdentifiersMap` maps `inputId -> canonicalId` in the order recorded by `canonicalIssuer` (`'c14n0'`, `'c14n1'`, ...) to match W3C `RDFC10MapTest` JSON fixtures (`test003m`–`test075m`).
*   **Hermetic Cross-Platform W3C Test Generator:**
    [generate_w3c_canonicalization_tests.dart](../../packages/rdf_dart/tool/generate_w3c_canonicalization_tests.dart) reuses parameterized `parseArgsAndResolveSpecs`, `loadManifestEntries`, `readLocalW3cFile`, `encodeDartString`, `writeOrCheckGeneratedTargets`, and `buildW3cBsdHeader` from [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart) (with `baseRoot: 'https://w3c.github.io/rdf-canon/'` and W3C `rdf-canon` BSD header metadata) to compile all `86` approved entries in [manifest.ttl](../../specs/rdf-canon-main/tests/manifest.ttl) into [w3c_canonicalization_test.dart](../../packages/rdf_dart/test/w3c_canonicalization_test.dart) with zero `dart:io` imports.

## Risks & Mitigations

*   **UTF-16 vs. Unicode Code-Point Collation Drift Across Call Sites:**
    *   *Risk:* Calling default `List.sort()` or `String.compareTo` at any of the six sorting/comparison sites inverts order on quads sharing a prefix that mix BMP `U+E000..U+FFFF` and supplementary `U+10000..U+10FFFF` characters (which W3C `test060` alone does not catch), and Dart's unstable `List.sort` above 32 items can reorder tied N-degree hashes non-deterministically.
    *   *Mitigation:* Centralize `compareCodePoints` and `sortStringsByCodePoints` in [code_point_order.dart](../../packages/rdf_dart/lib/src/canonicalization/code_point_order.dart), include an explicit `final int insertionIndex` tie-breaker on the Step `5.3` `hashPathList` struct, and add dedicated identical-prefix `U+F600` vs. `U+1F303` and `> 32`-item tied-bucket unit tests across VM, JS, and Wasm.
*   **Lowercase Language-Tag Normalization vs. Legacy Pre-RDFC-1.0 Implementations:**
    *   *Risk:* External callers migrating from legacy URDNA2015 implementations that did not lowercase `@FR` language tags may observe different digests on mixed-case language tags, while `InMemoryDataset` equates `"chat"@fr == "chat"@FR` on insertion.
    *   *Mitigation:* W3C `RDFC-1.0` normatively mandates W3C Canonical N-Quads (`@fr` lowercase), which `writeCanonicalQuad` already enforces—making digests invariant to `"chat"@FR` vs. `"chat"@fr` insertion order. Document this normative behavior in `canonicalization.dart` dartdoc and `README.md`.
*   **Per-Permutation Issuer Allocation Churn and Secondary Index Retention:**
    *   *Risk:* Backing temporary `'b'` issuers with full `O(B)` arrays causes `O(B^2)` copy churn on multi-thousand-component datasets and `O(maxWorkSteps * B)` allocations on padded poison datasets, while calling `dataset.matchQuads` permanently materializes `POS`/`OSP` indexes on caller-owned `InMemoryGraph` instances.
    *   *Mitigation:* Index blank nodes to dense `0..B-1` integers in a single `dataset.quads` pass without calling `matchQuads`, back `IdentifierIssuer` with an insertion-ordered `Map<int, String>` (`O(t)` cloning of issued path IDs), pre-filter `multiBlankNodeQuads`, memoize Step `3` first-degree hashes, and execute `Hash N-Degree Quads` on an iterative frame stack.
*   **Benign High-Symmetry Dataset Ceilings Under Default Complexity Quotas:**
    *   *Risk:* Under `defaultMaxWorkSteps = 100000` and `defaultMaxRecursionDepth = 512`, large benign datasets with tens of thousands of structurally identical multi-blank-node records sharing a first-degree hash (`> ~10,000–20,000` shared-bucket blank nodes depending on degree) or homogeneous RDF Collections (`rdf:List` chains with `> ~150–200` identical elements for `maxWorkSteps`, or `> 512` elements for `maxRecursionDepth`) can exceed the default budgets.
    *   *Mitigation:* Document default quota ceilings and constructor tuning (`RdfCanonicalizer(maxWorkSteps: ..., maxRecursionDepth: ...)`) in `canonicalization.dart` dartdoc and `README.md`; because execution uses a heap-allocated frame stack (`O(1)` native call stack), callers processing trusted large homogeneous lists or batches can raise both limits safely without `StackOverflowError`.
*   **Accidental Retention of `Sha512` (64-bit Emulation) in Default `dart2js` Bundles:**
    *   *Risk:* Referencing both `sha256` and `sha384` inside a shared helper or `enum` `switch` prevents `dart2js` from tree-shaking `package:crypto`'s 64-bit `Sha512` implementation.
    *   *Mitigation:* Isolate `sha256` and `sha384` into separate `const` `RdfHashAlgorithm` subclasses and assert exclusion of `Sha384`/`Sha512` in `dart compile js -O1` output inside [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart).

## Alternatives Considered

### Alternative A: Using `package:webcrypto` (`SubtleCrypto` / BoringSSL) for Hashing

*   **Pros:** Delegates SHA-256 and SHA-384 computation to browser `SubtleCrypto` on web targets and BoringSSL on native targets.
*   **Cons:** Browser `SubtleCrypto` is asynchronous-only, forcing `Future`-returning APIs across hundreds of short inner-loop hashes and preventing synchronous `Converter<Dataset, String>` integration. On web, `window.crypto.subtle` is unavailable outside Secure Contexts (`HTTPS` or `localhost`). On native platforms, `webcrypto ^0.6.2` does not ship pre-compiled binaries; its `hook/build.dart` compiles BoringSSL locally via `cmake` and a host C compiler (`gcc`, `clang`, or MSVC) for every native consumer of `package:rdf_dart`.
*   **Reason for Rejection:** Pure-Dart `package:crypto` (`^3.0.0`) runs synchronously across Dart VM, `dart2js`, and `dart2wasm` with zero C/FFI toolchain requirements and no Secure Context restriction.

### Alternative B: Implicit `RDF 1.2 Interoperability` (`basic-encode`) Rewriting for RDF 1.2 Datasets

*   **Pros:** Allows callers to pass certain RDF 1.2 datasets containing `TripleTerm`s without converting them to RDF 1.1 first.
*   **Cons:** [RDF 1.2 Interoperability.html](../../specs/RDF%201.2%20Interoperability.html) is a non-normative W3C Group Note Draft whose `basic-decode` section is unwritten (`Issue 2`) and which targets `1.2-basic` rather than RDF 1.1 (leaving `rdf:dirLangString` unsupported per `Issue 1`). Running `basic-encode` alters graph semantics and injects synthetic blank nodes and `rdf:PropositionForm` quads, producing non-standard digests and synthetic `c14n` mappings.
*   **Reason for Rejection:** `package:rdf_dart/canonicalization.dart` implements the normative W3C `RDFC-1.0` Recommendation rather than inventing non-standard RDF 1.2 canonicalization behavior.

### Alternative C: Throwing `UnsupportedError` Instead of a Typed `Exception` on RDF 1.2 Datasets

*   **Pros:** Reuses `dart:core`'s built-in `UnsupportedError` without introducing `CanonicalizationProfileException`.
*   **Cons:** All built-in `package:rdf_dart` decoders (`ntriples`, `nquads`, `turtle`, `trig`) accept RDF 1.2 `TripleTerm` and `@lang--dir` constructs by default when parsing external documents, and `NQuadsDecoder` / `TrigDecoder` expose no flag to reject `@lang--dir`. In a data-processing pipeline, encountering an RDF 1.2 dataset is an external input condition rather than a caller programming defect; throwing `UnsupportedError` (a subclass of `Error`, not `Exception`) bypasses `on Exception catch` handlers and crashes worker isolates.
*   **Reason for Rejection:** Throwing `CanonicalizationProfileException` (implementing `Exception` with `detectedProfile` and a credential-redacted quad excerpt) lets pipelines catch, log, and route rejected datasets safely.

### Alternative D: Returning a Cloned Relabeled `Dataset` for Downstream `nquads.encode` Serialization

*   **Pros:** Reuses `nquads.encode` as a separate post-processing step over a returned `Dataset`.
*   **Cons:** `InMemoryDataset.quads` yields all `defaultGraph` quads before `_namedGraphs` in insertion order ([dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart)), violating W3C `RDFC-1.0` Section 5's global cross-graph Unicode code-point line sort (`test055c`, `test070c`–`test073c`). Constructing fresh `BlankNode('c14n0')` wrappers also clones every graph, triple, and quad, breaks `Object` identity with caller-held `BlankNode` references, and corrupts canonical output if downstream code mutates the dataset or calls `NQuadsEncoder(preserveBlankNodeLabels: false)`.
*   **Reason for Rejection:** Reusing internal `writeCanonicalQuad` ([canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart)) inside `RdfCanonicalizer` avoids duplicating N-Quads formatting while guaranteeing globally sorted Canonical N-Quads output and preserving caller `BlankNode` object identity.

### Alternative E: Adding Single-`Graph` Canonicalization Convenience Helpers

*   **Pros:** Saves a one-line `Dataset()..defaultGraph.addAll(graph.triples)` wrapper when canonicalizing a standalone `Graph`.
*   **Cons:** W3C `RDFC-1.0` is defined over RDF datasets; duplicating `canonicalize` / `Converter` APIs across both `Graph` and `Dataset` widens the public API surface without adding capability.
*   **Reason for Rejection:** Keeping `RdfCanonicalizer` `Dataset`-only matches the W3C specification.

### Alternative F: Exposing `CanonicalizationMetrics` Structs and Diagnostic Step-Trace Hooks

*   **Pros:** Exposes work-step counts, max recursion depth, and intermediate hash traces on normal runs.
*   **Cons:** Neither metrics objects nor trace hooks appear in W3C `RDFC-1.0`, no concrete pipeline consumer requires them, and trace hooks add conditional branches inside inner hashing loops.
*   **Reason for Rejection:** Omitted to keep the public API minimal; complexity counters remain available on `CanonicalizationComplexityException` (`limitName`, `maxAllowed`, `observed`) when limits are exceeded.

### Alternative G: Wall-Clock Timeouts (`Stopwatch`) or Single-Metric Poison-Dataset Guards

*   **Pros:** Requires only a single counter or `Stopwatch` check at recursion entry.
*   **Cons:** Wall-clock timeouts vary with CPU speed, JIT warm-up, OS scheduling, and browser background tab throttling—risking flaky failures on valid high-complexity datasets (`test044c`–`test046c`) and inconsistent results across VM, JS, and Wasm. Depth-only limits miss cliques (`test074c` recurses only to depth `1` while evaluating `9! = 362,880` permutations), and call-count-only limits miss symmetric unlabeled stars (`13!` permutations inside a single call before recursing).
*   **Reason for Rejection:** Combining deterministic `maxWorkSteps` (counting frame pushes, `#hrbn` digests, and distinct multiset permutations) with `maxRecursionDepth` aborts cliques, stars, padded multi-graph gadgets, and deep chains identically on every platform.

### Alternative H: Index-Based Permutations (Heap's Algorithm) Over `H_n` Blank-Node Lists

*   **Pros:** Generates in-place index permutations over `0..k-1` without pre-sorting input elements.
*   **Cons:** Because `Hash Related Blank Node` omits `graphName` for `'s'` and `'o'` positions, asserting `_:e0 <p> _:e1` across `M` named graphs places `M` identical entries `[e1, ..., e1]` into `H_n[hash]`. Index-permuting duplicates runs `M!` identical evaluations (for `M = 12`, `479,001,600` iterations on a 2-blank-node dataset) and trips complexity cutoffs on benign multi-graph data.
*   **Reason for Rejection:** Stepping through distinct multiset permutations in place (`nextMultisetPermutation`) collapses `[e1, ..., e1]` to `1` iteration in `O(k)` memory while producing identical canonical results.

### Alternative I: Independent Per-Connected-Component Blank-Node Canonicalization

*   **Pros:** Decomposes disconnected blank-node subgraphs independently, similar to `areDatasetsIsomorphic` ([solver.dart](../../packages/rdf_dart/lib/src/isomorphism/solver.dart)).
*   **Cons:** In `RDFC-1.0` `Hash Related Blank Node` (`#hrbn.3`), intermediate digests hash the literal `_:c14nX` strings already assigned by the single dataset-wide `canonical issuer` in Step `4` and earlier Step `5` iterations. Running separate `c14n` counters per component changes those identifiers and produces non-conformant SHA-256 hashes.
*   **Reason for Rejection:** Violates W3C `RDFC-1.0` normative identifier issuance across components (`test044c`–`test046c`).

### Alternative J: Supporting Legacy `URGNA2012` Mode Alongside `RDFC-1.0`

*   **Pros:** Covers historical pre-standardization Linked Data Signatures datasets.
*   **Cons:** `URGNA2012` ([RDF Dataset Canonicalization.html](../../specs/RDF%20Dataset%20Canonicalization.html) Appendix C) is an informative legacy appendix with incompatible first-degree `_:g` placeholders, `p`/`r` direction markers, and undelimited predicates.
*   **Reason for Rejection:** Out of scope; `package:rdf_dart` targets only the official W3C `RDFC-1.0` Recommendation.

## Non-Functional Requirements

*   **Call-Stack Bound:** `O(1)` native Dart call-stack frames across quad formatting (`writeCanonicalQuad`) and `Hash N-Degree Quads` (explicit heap-allocated `List<_NQuadsFrame>` stack), preventing `StackOverflowError` on Dart VM, `dart2js`, and `dart2wasm` regardless of blank-node chain depth.
*   **Complexity & Memory Bounds:**
    *   Empty datasets (`Q == 0`): `O(1)` time and allocations.
    *   Ground datasets (`B == 0`): `O(Q log Q)` Unicode scalar code-point line sort with zero cryptographic hash invocations.
    *   Unique first-degree blank-node datasets: `O(Q + M log d_max)` formatting/sorting plus `B` hash evaluations (`M <= 3Q` total blank-node mentions).
    *   Worst-case N-degree exploration: bounded by dataset-wide `maxWorkSteps` (default `100,000`) and `maxRecursionDepth` (default `512`), using `O(k)` in-place multiset permutation buffers and `O(depth * t)` temporary-issuer map state (`t <= B` issued path IDs) without mutating caller `Dataset` instances or materializing lazy `InMemoryGraph` `POS`/`OSP` indexes.
*   **Security & Diagnostic Privacy:**
    *   `CanonicalizationProfileException` sanitizes offending quad excerpts through `formatDiagnosticExcerpt` (`<= 120` UTF-16 code units, `//***@` authority credential masking, and `Bidi_Control` / control-character escaping).
    *   `CanonicalizedDataset.toString()` emits only aggregate counts (`quadCount` and `issuedBlankNodes`) so logging result objects never leaks dataset statements or credentials.
    *   `RdfHashAlgorithm.custom` validates byte ranges (`0..255` via relational comparisons, non-empty) and encodes lowercase hex internally in one pass to prevent hash-injection corruption of gossip paths across all Dart runtimes.
*   **Cross-Runtime Determinism:** Byte-for-byte identical Canonical N-Quads output, identical `issuedIdentifiersMap` ordering, and identical `CanonicalizationComplexityException` cutoffs across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Bundle Retention & Tree-Shaking:**
    *   Zero symbols from `lib/src/canonicalization/` or `package:crypto` retained in `dart compile js -O1` output for `rdf_dart.dart`, `ntriples.dart`, `nquads.dart`, `turtle.dart`, `trig.dart`, `isomorphism.dart`, and `reasoner.dart`.
    *   Zero `Sha384`/`Sha512` 64-bit emulation classes retained in `dart compile js -O1` output when using default `RdfHashAlgorithm.sha256`, and zero `package:crypto` symbols retained when using only `RdfHashAlgorithm.custom`.

## Additional Resources

*   *(Note: `./specs/` holds untracked local specification and test-suite copies excluded by [.gitignore](../../.gitignore); use the upstream W3C / GitHub links below on clean checkouts, or clone `https://github.com/w3c/rdf-canon` into `specs/rdf-canon-main` when regenerating W3C tests.)*
*   W3C RDF Dataset Canonicalization (`RDFC-1.0`) Recommendation: [online specification](https://www.w3.org/TR/rdf-canon/) | [local HTML copy](../../specs/RDF%20Dataset%20Canonicalization.html) | [local ReSpec source](../../specs/rdf-canon-main/spec/index.html)
*   W3C `rdf-canon` Conformance Test Suite (`86` approved tests): [upstream repository](https://github.com/w3c/rdf-canon) | [local manifest.ttl](../../specs/rdf-canon-main/tests/manifest.ttl) | [local README.md](../../specs/rdf-canon-main/tests/README.md)
*   W3C RDF 1.2 N-Quads (§3 Canonical N-Quads): [online specification](https://www.w3.org/TR/rdf12-n-quads/) | [local HTML copy](../../specs/RDF%201.2%20N-Quads.html)
*   W3C RDF 1.2 Interoperability (Draft Group Note referenced in Alternative B): [online draft](https://w3c.github.io/rdf-interop/spec/) | [local HTML copy](../../specs/RDF%201.2%20Interoperability.html)
*   Workspace design documents: [iri.md](./iri.md), [rdf_dart.md](./rdf_dart.md), [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md), [rdf_dart_reasoner.md](./rdf_dart_reasoner.md), [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)

## Future Improvements

*   **W3C RDF 1.2 Dataset Canonicalization:** Once the W3C RDF-star / Canonicalization Working Group publishes normative position tags and Canonical N-Quads serialization rules for `TripleTerm` (`<<( s p o )>>`) and `rdf:dirLangString` (`@lang--dir`), `RdfCanonicalizer` can add an opt-in RDF 1.2 canonicalization profile without breaking default `RDFC-1.0` RDF 1.1 behavior.
*   **Higher-Level Data Integrity & Signing Suites:** W3C Verifiable Credential Data Integrity suites (`eddsa-rdfc-2022`, `ecdsa-rdfc-2019`) and detached JWS/COSE signing pipelines can consume `rdfc10.fuse(utf8.encoder)` in a separate higher-level package without adding signing key dependencies to `package:rdf_dart`.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is partitioned into **4 incremental phases** across **19 target files** (`8` created manually, `1` generated, and `10` modified), leaving the workspace compiling and passing tests at the end of every phase. Workspace [analysis_options.yaml](../../analysis_options.yaml) enforces `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true`, `implementation_imports: error`, `prefer_final_locals: true`, and `public_member_api_docs: true` (requiring `///` dartdoc comments on all non-private symbols, including declarations under `lib/src/`). Package [dartdoc_options.yaml](../../packages/rdf_dart/dartdoc_options.yaml) treats `broken-link`, `missing-from-search-index`, `orphaned-file`, and `unresolved-doc-reference` as errors.

### Phase 1: Manifest Update & Leaf Canonicalization Primitives

#### 1. [pubspec.yaml](../../packages/rdf_dart/pubspec.yaml) (Modify)

*   **Type / Scope:** Package manifest and dependency configuration.
*   **Rationale:** Bumps `package:rdf_dart` to `0.5.0` for `canonicalization.dart`, trims `description` within `pub`'s `60..180`-character limit, and declares pure-Dart `package:crypto` (`3.0.8` already resolved in workspace dev dependencies).
*   **Proposed Changes:**
    *   Update `version: 0.4.0` to `version: 0.5.0`.
    *   Set `description` (`130` characters) to: `"Spec-compliant RDF 1.1 and 1.2 data model, codecs, W3C RDFC-1.0 canonicalization, isomorphism, and entailment reasoning for Dart."` (keeping existing 5 `topics` entries unchanged).
    *   Add `crypto: ^3.0.0` under `dependencies:` alongside `iri: ^1.0.0` and `xsd: ^1.1.0`.

#### 2. [code_point_order.dart](../../packages/rdf_dart/lib/src/canonicalization/code_point_order.dart) (Create)

*   **Type / Scope:** Internal Unicode scalar code-point comparator and string-list sort helper.
*   **Rationale:** Dart's `String.compareTo` sorts by UTF-16 code units (`0xD800..0xDFFF < 0xE000..0xFFFF`), inverting W3C Unicode code-point collation on supplementary vs. high-BMP characters.
*   **Proposed Changes:**
    *   Implement `int compareCodePoints(String a, String b)` in `O(min(a.length, b.length))` time and zero allocations: scan UTF-16 code units until the first mismatch `ca != cb`, adjust any operand `>= 0xD800` individually (`cu <= 0xDFFF ? cu + 0x2000 : cu - 0x0800`), and return `ra < rb ? -1 : 1` (or `a.length.compareTo(b.length)` when no mismatch occurs).
    *   Provide `void sortStringsByCodePoints(List<String> values) => values.sort(compareCodePoints);`.

#### 3. [multiset_permutation.dart](../../packages/rdf_dart/lib/src/canonicalization/multiset_permutation.dart) (Create)

*   **Type / Scope:** Internal in-place `O(k)` multiset permutation stepper.
*   **Rationale:** Repeated blank-node mentions across named graphs produce duplicate IDs in `H_n[relatedHash]`; stepping through distinct multiset permutations avoids `O(k!)` redundant permutations without allocating per-permutation lists.
*   **Proposed Changes:**
    *   Implement `bool nextMultisetPermutation(Int32List values)` using Knuth's Algorithm L over sorted `Int32List` dense blank-node IDs:
        *   Scan right-to-left for largest `i` (`0 <= i <= values.length - 2`) where `values[i] < values[i + 1]`; return `false` when `values.length < 2` or no such `i` exists.
        *   Scan right-to-left for largest `j > i` where `values[i] < values[j]`, swap `values[i]` and `values[j]`, reverse `values[i + 1 .. values.length - 1]` in place, and return `true`.

#### 4. [identifier_issuer.dart](../../packages/rdf_dart/lib/src/canonicalization/identifier_issuer.dart) (Create)

*   **Type / Scope:** Internal W3C `RDFC-1.0` §4.5 `IdentifierIssuer` and two-pass input blank-node label allocator.
*   **Rationale:** Backing `IdentifierIssuer` with an insertion-ordered `Map<int, String>` gives `O(t)` cloning on temporary `'b'` issuers while preserving issuance order, and two-pass allocation prevents unlabeled `BlankNode()` instances from claiming explicit `'b0'` labels.
*   **Proposed Changes:**
    *   Import `../codec/char_classes.dart` (`isValidBlankNodeLabel`) and `../model.dart` (`BlankNode`).
    *   Define `final class IdentifierIssuer`:
        *   Fields & constructors: `final String prefix`, `int _counter`, and `final Map<int, String> _issued`; public constructor `IdentifierIssuer(this.prefix) : _counter = 0, _issued = <int, String>{};` and private copy constructor `IdentifierIssuer._copy(this.prefix, this._counter, this._issued);`.
        *   Methods: `bool hasIssued(int denseId) => _issued.containsKey(denseId)`, `String? lookup(int denseId) => _issued[denseId]`, `String issue(int denseId)` (if existing in `_issued`, return it; else assign `'$prefix${_counter++}'` into `_issued[denseId]` and return it), `Iterable<int> get issuedDenseIds => _issued.keys`, `int get issuedCount => _issued.length`, and `IdentifierIssuer copy() => IdentifierIssuer._copy(prefix, _counter, Map<int, String>.of(_issued))` (`O(t)` copy preserving `_counter` and issuance order).
    *   Define `List<String> buildInputBlankNodeIdentifiers(List<BlankNode> nodesByDenseId)`:
        *   Pass 1: Allocate `final result = List<String?>.filled(nodesByDenseId.length, null)` and `final used = <String>{}`. For each `id` in `0..B-1`, if `node.debugLabel` is non-null, `isValidBlankNodeLabel(label)` is `true`, and `used.add(label)` succeeds, store `result[id] = label`.
        *   Pass 2: Maintain `var nextFallback = 0;`; for each `id` in `0..B-1` where `result[id] == null`, advance `nextFallback` until `used.add('b$nextFallback')` succeeds and store `result[id] = 'b$nextFallback'`; return `List<String>.generate(result.length, (i) => result[i]!, growable: false)`.

*   **Phase 1 Checkpoint:**
    ```sh
    dart pub get && dart analyze --fatal-infos
    ```

### Phase 2: Core Canonicalizer, Public Entry Point & Cross-Platform Unit Suite

#### 5. [canonicalization_types.dart](../../packages/rdf_dart/lib/src/canonicalization/canonicalization_types.dart) (Create)

*   **Type / Scope:** Public canonicalization value types, hash strategy hierarchy (sole importer of `package:crypto`), and `Exception` subtypes.
*   **Rationale:** Isolates `package:crypto` to one private implementation file, enables `dart2js`/`dart2wasm` dead-code elimination of `Sha384`/`Sha512` when only `RdfHashAlgorithm.sha256` is used, enforces `dart2js`-safe byte-range validation on custom digests, and defines `Exception` subtypes for profile/complexity failures alongside a `CanonicalizedDataset` result whose `toString()` omits quad payloads.
*   **Proposed Changes:**
    *   Import `dart:convert` (`utf8`), `dart:typed_data` (`Uint8List`), `package:crypto/crypto.dart` (`as crypto show sha256, sha384`), `../graph.dart` (`RdfVersionProfile`), and `../model.dart` (`BlankNode`). Use backtick code spans (`Dataset`, `maxWorkSteps`, `maxRecursionDepth`) in dartdoc for symbols outside these imports.
    *   Define `typedef RdfDigestFunction = List<int> Function(Uint8List utf8Bytes);`.
    *   Define `sealed class RdfHashAlgorithm` with `const RdfHashAlgorithm._();`, package-internal `String hashUtf8(String input);`, `static const RdfHashAlgorithm sha256 = _Sha256HashAlgorithm();`, `static const RdfHashAlgorithm sha384 = _Sha384HashAlgorithm();`, and `const factory RdfHashAlgorithm.custom(RdfDigestFunction digest) = _CustomHashAlgorithm;`:
        *   `_Sha256HashAlgorithm` (`const`): `crypto.sha256.convert(utf8.encode(input)).toString()` (or shared single-pass lowercase hex over `Uint8List` digest bytes).
        *   `_Sha384HashAlgorithm` (`const`): `crypto.sha384.convert(utf8.encode(input)).toString()`.
        *   `_CustomHashAlgorithm` (`const`): passes `utf8.encode(input)` (`Uint8List`) to `digest`, throws `FormatException` if `bytes.isEmpty`, converts to lowercase ASCII hex (`'0123456789abcdef'`) in a single pass—fast-pathing `Uint8List` and otherwise checking `if (byte < 0 || byte > 0xFF) throw FormatException(...)` on each element before nibble extraction—and overrides `operator ==` and `hashCode` over `_digest`.
    *   Define `final class CanonicalizedDataset` with fields `canonicalNQuads`, `quadCount`, `blankNodeLabels`, `inputBlankNodeIdentifierMap`, `issuedIdentifiersMap`, a private `CanonicalizedDataset._(...)` constructor, an unexported package-internal `CanonicalizedDataset createCanonicalizedDataset({...})` factory helper wrapping all three maps in `Map.unmodifiable`, and `@override String toString() => 'CanonicalizedDataset(quadCount: $quadCount, issuedBlankNodes: ${issuedIdentifiersMap.length})';`.
    *   Define `final class CanonicalizationProfileException implements Exception`:
        *   Fields: `final RdfVersionProfile detectedProfile`, `final String offendingQuadExcerpt`, and `String get message => 'RDFC-1.0 canonicalization supports only RDF 1.1 datasets (detected ${detectedProfile.label} construct in quad: $offendingQuadExcerpt).';` with `const CanonicalizationProfileException(this.detectedProfile, this.offendingQuadExcerpt);`.
        *   `@override String toString() => 'CanonicalizationProfileException: $message';`.
    *   Define `final class CanonicalizationComplexityException implements Exception` matching `ReasonerComplexityException`:
        *   Fields & constructor: `final String limitName`, `final int maxAllowed`, `final int observed`, `const CanonicalizationComplexityException(this.limitName, this.maxAllowed, this.observed);`.
        *   `@override String toString() => 'CanonicalizationComplexityException: RDFC-1.0 canonicalization exceeded $limitName ($observed > $maxAllowed).';`.

#### 6. [canonicalizer.dart](../../packages/rdf_dart/lib/src/canonicalization/canonicalizer.dart) (Create)

*   **Type / Scope:** Core W3C `RDFC-1.0` canonicalizer and `Converter<Dataset, String>` implementation.
*   **Rationale:** Implements W3C `RDFC-1.0` §4.4–§4.8 and §5 over dense blank-node IDs and an iterative frame-stack state machine (`O(1)` call-stack depth), reusing `writeCanonicalQuad`, `SingleValueEncoderSink`, and `formatDiagnosticExcerpt`.
*   **Proposed Changes:**
    *   Import `dart:convert` (`Converter`), `dart:typed_data` (`Int32List`), `../codec/canonical_writer.dart` (`SingleValueEncoderSink`, `writeCanonicalQuad`), `../dataset.dart` (`Dataset`, `InMemoryDataset`), `../diagnostics.dart` (`formatDiagnosticExcerpt`), `../graph.dart` (`RdfVersionProfile`), `../model.dart`, and sibling `canonicalization/` modules.
    *   Define `const RdfCanonicalizer rdfc10 = RdfCanonicalizer();` and `final class RdfCanonicalizer extends Converter<Dataset, String>` (`defaultMaxWorkSteps = 100000`, `defaultMaxRecursionDepth = 512`):
        *   `_validateBounds()`: throw `RangeError.value` when `maxWorkSteps <= 0` or `maxRecursionDepth <= 0`, called at the entry of `canonicalize`, `convert`, `encodeTo`, and `startChunkedConversion`.
        *   **Single-Pass RDF 1.1 Gate, Deduplication & Dense Indexing (W3C §4.4 Step 2):**
            *   Iterate `dataset.quads` once. On each quad, check `quad.object`: if `TripleTerm`, throw `CanonicalizationProfileException(RdfVersionProfile.rdf12, formatDiagnosticExcerpt(quad.toString()))`; if `Literal` with `baseDirection != null`, throw `CanonicalizationProfileException(RdfVersionProfile.rdf12Basic, formatDiagnosticExcerpt(quad.toString()))`.
            *   When `dataset is! InMemoryDataset`, filter quads through a local `Set<Quad>` before appending to `quads` (`List<Quad>`).
            *   Assign dense IDs `0..B-1` to distinct `BlankNode`s across `subject`, `object`, and `graphName` (`Map<BlankNode, int>`). Append `quad` once per distinct mentioned blank node to `blankNodeToQuads[id]`, and when a quad mentions `>= 2` distinct blank-node IDs, also append `quad` to `multiBlankNodeQuads[id]` for each distinct blank node in that quad.
        *   **Empty & Ground Fast Paths:** Return empty string/maps when `quads.isEmpty`; when `B == 0`, format each quad via `writeCanonicalQuad` (which appends `' .\n'`), sort via `sortStringsByCodePoints`, and join with `lines.join()` (empty separator `''`) or write each line via `out.write(line)`.
        *   **Step 3 (`Hash First Degree Quads`):** For each `focusId` in `0..B-1`, serialize `blankNodeToQuads[focusId]` via `writeCanonicalQuad(buf, quad, (b) => identical(b, focusNode) ? 'a' : 'z')`, sort via `sortStringsByCodePoints`, concatenate with `lines.join()`, hash via `hashAlgorithm.hashUtf8`, store in `firstDegreeHashes[focusId]`, and append `focusId` to `hashToBlankNodes[hash]`.
        *   **Step 4 (Unique First-Degree Issuance):** Create `canonicalIssuer = IdentifierIssuer('c14n')`. Sort keys of `hashToBlankNodes` via `sortStringsByCodePoints`; for single-element buckets, issue via `canonicalIssuer.issue(id)` and retain multi-element buckets in sorted order for Step 5.
        *   **Step 5 (`Hash N-Degree Quads` Iterative Frame-Stack State Machine):**
            *   Instantiate a single per-call `_NDegreeEngine` holding dataset-wide `int _workSteps = 0` shared across all Step `5` buckets and blank-node calls, with helper `_chargeStep()` incrementing `_workSteps` and throwing `CanonicalizationComplexityException('maxWorkSteps', maxWorkSteps, _workSteps)` when `_workSteps > maxWorkSteps`.
            *   For each shared-hash bucket, iterate `n` in bucket skipping nodes where `canonicalIssuer.hasIssued(n)`; create `tempIssuer = IdentifierIssuer('b')..issue(n)` and invoke `engine.run(n, tempIssuer)` storing `_HashPathEntry(hash, issuer, insertionIndex)` in `hashPathList`.
            *   Execute `_NDegreeEngine.run` on an explicit `List<_NQuadsFrame>` stack (`O(1)` native call stack):
                *   Charge `_chargeStep()` on pushing the root frame (depth `1`).
                *   In `#hndq.3`, iterate `multiBlankNodeQuads[focusId]`; for each blank-node slot (`'s'`, `'o'`, `'g'`) with `relatedId != focusId`, charge `_chargeStep()`, compute `_hashRelatedBlankNode` (`position` + (`position != 'g'` ? `<predicate>` : `''`) + (`_:c14n*` from `canonicalIssuer`, else `_:b*` from frame `issuer`, else `firstDegreeHashes[relatedId]`)), and append `relatedId` to `H_n[relatedHash]`. Sort `H_n` keys via `sortStringsByCodePoints`.
                *   For each bucket in `H_n`, sort its `Int32List` ascending and iterate `do { ... } while (nextMultisetPermutation(perm))`: charge `_chargeStep()` at the start of each permutation, enforce normative prefix pruning in `5.4.4.3` and `5.4.5.5` (`chosenPath != null && path.length >= chosenPath.length && compareCodePoints(path, chosenPath) > 0`), check `if (frames.length >= maxRecursionDepth) throw CanonicalizationComplexityException('maxRecursionDepth', maxRecursionDepth, frames.length + 1)` *before* pushing and charging each child frame from `recursionList`, and update `(chosenPath, chosenIssuer)` when `chosenPath == null || compareCodePoints(path, chosenPath) < 0` (`5.4.6`).
            *   Sort `hashPathList` by `(final c = compareCodePoints(a.hash, b.hash); return c != 0 ? c : a.insertionIndex.compareTo(b.insertionIndex);)` (`#ca.5.3`) and issue canonical identifiers in `entry.issuer.issuedDenseIds` order (`#ca.5.3.1`).
        *   **Step 6 & 7 (Output & Optional Maps):** Format all deduplicated `Q` quads via `writeCanonicalQuad` using `canonicalIssuer.lookup(denseIdOf[b]!)!`, sort via `sortStringsByCodePoints`, and return `_CanonicalizationOutput(sortedLines, nodesByDenseId, canonicalIssuer)` from `_runCanonicalization`: `encodeTo` writes each line via `out.write(line)`, `convert` joins via `sortedLines.join()`, and `canonicalize` joins `sortedLines` and calls `createCanonicalizedDataset` with `blankNodeLabels`, `buildInputBlankNodeIdentifiers(nodesByDenseId)` mapped into `inputBlankNodeIdentifierMap`, and `{for (final id in canonicalIssuer.issuedDenseIds) inputIds[id]: canonicalIssuer.lookup(id)!}` for `issuedIdentifiersMap`.
        *   `startChunkedConversion(Sink<String> sink)` calls `_validateBounds()` and returns `SingleValueEncoderSink<Dataset>(sink, encodeTo, encoderName: 'RdfCanonicalizer', valueTypeName: 'Dataset')`.

#### 7. [canonicalization.dart](../../packages/rdf_dart/lib/canonicalization.dart) (Create)

*   **Type / Scope:** Standalone tree-shakeable public library entry point.
*   **Rationale:** Exposes the 7-symbol public `RDFC-1.0` API without adding canonicalization or `package:crypto` retention to [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) or codec libraries.
*   **Proposed Changes:**
    *   Write library-level dartdoc summarizing W3C `RDFC-1.0` RDF 1.1 dataset scope, `rdfc10.convert` / `rdfc10.canonicalize` / `rdfc10.fuse(utf8.encoder)` usage, default `maxWorkSteps`/`maxRecursionDepth` tuning guidance, lowercase `@lang` Canonical N-Quads normalization, and how `canonicalization.dart` differs from `package:rdf_dart/nquads.dart` and `package:rdf_dart/isomorphism.dart` (using backtick code spans for cross-library identifiers).
    *   Export `CanonicalizationComplexityException`, `CanonicalizationProfileException`, `CanonicalizedDataset`, `RdfDigestFunction`, and `RdfHashAlgorithm` from `src/canonicalization/canonicalization_types.dart`, and export `RdfCanonicalizer` and `rdfc10` from `src/canonicalization/canonicalizer.dart` via explicit `show` clauses.

#### 8. [nquads.dart](../../packages/rdf_dart/lib/nquads.dart) (Modify)

*   **Type / Scope:** Public N-Quads codec library documentation.
*   **Rationale:** Clarifies for package users that `nquads.encode` performs linear-time per-line W3C Canonical N-Quads formatting rather than dataset-wide blank-node hashing and line sorting.
*   **Proposed Changes:**
    *   Extend the library-level dartdoc comment (using backticks for `package:rdf_dart/canonicalization.dart` and `rdfc10`) to distinguish per-statement `nquads.encode` serialization from W3C `RDFC-1.0` dataset canonicalization.

#### 9. [isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart) (Modify)

*   **Type / Scope:** Public isomorphism library documentation.
*   **Rationale:** Guides callers choosing between pairwise RDF 1.1/1.2 in-memory isomorphism checking and deterministic RDF 1.1 dataset digest/serialization output.
*   **Proposed Changes:**
    *   Extend the library-level dartdoc comment (using backticks for `package:rdf_dart/canonicalization.dart` and `rdfc10`) noting when to use `areDatasetsIsomorphic` (supports RDF 1.2 `TripleTerm` and `rdf:dirLangString`) vs. `rdfc10` (deterministic Canonical N-Quads bytes and `c14n*` labels for RDF 1.1 datasets).

#### 10. [canonicalization_unit_test.dart](../../packages/rdf_dart/test/canonicalization_unit_test.dart) (Create)

*   **Type / Scope:** Cross-platform unit, boundary, diagnostic, and adversarial complexity test suite (`vm`, `chrome:dart2js`, `chrome:dart2wasm`).
*   **Rationale:** Exercises internal algorithms and public API contracts beyond W3C `rdf-canon` vectors (`UnmodifiableDatasetView(customDataset)`, identical-prefix Unicode collation, chunked sink errors, credential redaction, `dart2js` `> 32`-bit custom digest bounds, `> 32`-item sort tie-breaking, stars, padded cliques, deep chains, and non-mutation invariants).
*   **Proposed Changes:**
    *   **Collation & Multiset Primitives:** Test `compareCodePoints` across ASCII, identical-prefix BMP `U+E000..U+FFFF` vs. supplementary `U+10000..U+10FFFF` (`U+F600 < U+1F303` in both `#h1dq.4` and `#ca.7`), BMP `< 0xD800` vs. `>= 0xD800` (`U+C000 < U+E000`), shared high-surrogate pairs (`U+1F600 < U+1F601`), prefix lengths, and `> 32`-item Step `5.3` tie-breaking determinism; test `nextMultisetPermutation` on empty, singleton, all-identical `[2, 2, 2, 2]` (`1` step), mixed `[0, 1, 1]` (`3` steps), and distinct `[0, 1, 2]` (`6` steps).
    *   **Two-Pass Identifier Allocation & Maps:** Test `inputBlankNodeIdentifierMap` when anonymous `BlankNode()` instances precede explicit `BlankNode('b0')`, colliding `BlankNode('e0')` pairs, invalid `BlankNode('bad..dot.')` debug labels, unmodifiable map enforcement (`UnsupportedError` on mutation), `issuedIdentifiersMap` `{inputId: canonicalId}` direction and `values.toList()` sequence (`['c14n0', 'c14n1', ...]`), and count-only `CanonicalizedDataset.toString()` omitting quad payloads such as `<https://user:secret@host/path>`.
    *   **Hash Algorithms & Custom Digest Safety:** Test `RdfHashAlgorithm.sha256`, `RdfHashAlgorithm.sha384`, and `RdfHashAlgorithm.custom` verifying UTF-8 byte encoding on non-ASCII strings, `Uint8List` and `List<int>` lowercase hex formatting, and `FormatException` on empty `[]`, negative `-1`, `256`, and `> 32`-bit `0x100000001` (`4294967297`) digest elements across VM, `dart2js`, and `dart2wasm`.
    *   **Converter, Streaming & Exception Atomicity:** Test `rdfc10.convert`, `rdfc10.encodeTo`, `Stream.value(d).transform(rdfc10.fuse(utf8.encoder))`, multi-chunk `> 32 KB` batch flushing, `StateError` on second `sink.add` or `add` after `close`, `RangeError` on `maxWorkSteps <= 0` or `maxRecursionDepth <= 0` (even on empty datasets), `"chat"@FR` vs. `"chat"@fr` insertion-order invariance, single trailing `'\n'` per line, and `0`-character `StringBuffer` output when `encodeTo` throws `CanonicalizationProfileException` or `CanonicalizationComplexityException`.
    *   **RDF 1.1 Gate, `UnmodifiableDatasetView` Defense & Non-Mutation:** Test `CanonicalizationProfileException` (`on Exception catch`) on `rdf12Basic` (`@ar--rtl`), `rdf12` (`TripleTerm`), fail-fast first-offending-quad reporting on mixed datasets, credential redaction (`//***@`) + `Bidi_Control` escaping in `offendingQuadExcerpt` and `toString()`, and both a custom `Dataset` adapter and `UnmodifiableDatasetView(customDataset)` misreporting `minimumProfile == RdfVersionProfile.rdf11` or yielding duplicate quads (verifying deduplicated `quadCount`); verify via a `Dataset` wrapper spy that `matchQuads` / `Graph.match` is never invoked and input datasets remain unmutated.
    *   **Multi-Graph Collapse, Disconnected-Component Scaling & Poison Quotas:** Test `_:a <p> _:b` repeated across `15` named graphs succeeding under `RdfCanonicalizer(maxWorkSteps: 100)` via multiset collapse; test `1,000` disconnected 2-blank-node components completing cleanly with `O(t)` temporary-issuer copying; test `CanonicalizationComplexityException` (`limitName`, `maxAllowed`, `observed`, `toString()`) on dataset-wide cumulative symmetric gadgets, a `10`-node clique, a `13`-leaf symmetric unlabeled star (`'maxWorkSteps'`), and a symmetric blank-node ladder exceeding `maxRecursionDepth` (`'maxRecursionDepth'`), plus stack-safe execution at `maxRecursionDepth: 1500` on a deep ladder without `StackOverflowError`.

*   **Phase 2 Checkpoint (run from `packages/rdf_dart`):**
    ```sh
    dart analyze --fatal-infos && dart test test/canonicalization_unit_test.dart -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm
    ```

### Phase 3: W3C `rdf-canon` Conformance Codegen, `.pubignore` & Web Bundle Tree-Shaking

#### 11. [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart) (Modify)

*   **Type / Scope:** Shared offline W3C manifest reader and Dart test codegen utility.
*   **Rationale:** Parameterizes repo root, base IRI root, and BSD license header metadata so `generate_w3c_canonicalization_tests.dart` reuses `parseArgsAndResolveSpecs`, `loadManifestEntries`, `readLocalW3cFile`, and `buildW3cBsdHeader` directly without duplicating manifest/file plumbing or affecting existing codec and semantics generators.
*   **Proposed Changes:**
    *   Add optional named parameters with defaults to `buildW3cBsdHeader(String generatorCommand, {String suiteTitle = 'W3C RDF 1.1 and RDF 1.2 Test Suites', String suiteRepoUrl = 'https://github.com/w3c/rdf-tests'})`.
    *   Add optional named parameters with defaults to `parseArgsAndResolveSpecs({required List<String> args, required Uri scriptUri, required String usageCommand, String specsRelativeDir = 'specs/rdf-tests-main', String cloneRepoUrl = 'https://github.com/w3c/rdf-tests'})`.
    *   Add `{String baseRoot = w3cTestBaseRoot}` to `loadManifestEntries(Directory specsRoot, String relativeManifestPath, {String baseRoot = w3cTestBaseRoot})` and `readLocalW3cFile(Directory specsRoot, String w3cIri, {String baseRoot = w3cTestBaseRoot})`.

#### 12. [generate_w3c_canonicalization_tests.dart](../../packages/rdf_dart/tool/generate_w3c_canonicalization_tests.dart) (Create)

*   **Type / Scope:** Offline W3C `rdf-canon` conformance test generator (`--check` supported).
*   **Rationale:** Headless Chrome (`dart2js` and `dart2wasm`) cannot read `specs/rdf-canon-main/` via `dart:io` at test runtime, and `./specs/` is gitignored in clean checkouts (populated locally via `git clone https://github.com/w3c/rdf-canon specs/rdf-canon-main` when regenerating).
*   **Proposed Changes:**
    *   Call `parseArgsAndResolveSpecs(..., specsRelativeDir: 'specs/rdf-canon-main', cloneRepoUrl: 'https://github.com/w3c/rdf-canon')`, `loadManifestEntries(specsRoot, 'tests/manifest.ttl', baseRoot: 'https://w3c.github.io/rdf-canon/')`, and `buildW3cBsdHeader('dart run tool/generate_w3c_canonicalization_tests.dart', suiteTitle: 'W3C RDF Dataset Canonicalization Test Suite', suiteRepoUrl: 'https://github.com/w3c/rdf-canon')`.
    *   Assert `86` `rdft:Approved` entries in `mf:entries` (`64` `rdfc:RDFC10EvalTest`, `21` `rdfc:RDFC10MapTest`, `1` `rdfc:RDFC10NegativeEvalTest`), reading `mf:action` and optional `mf:result` via `readLocalW3cFile(..., baseRoot: 'https://w3c.github.io/rdf-canon/')` and optional `rdfc:hashAlgorithm` (`"SHA256"` default -> `RdfHashAlgorithm.sha256`; `"SHA384"` on `test075c`/`test075m` -> `RdfHashAlgorithm.sha384`).
    *   Emit [w3c_canonicalization_test.dart](../../packages/rdf_dart/test/w3c_canonicalization_test.dart) via `writeOrCheckGeneratedTargets` and `encodeDartString`:
        *   `RDFC10EvalTest`: decode action `.nq` via `nquads.decode`, assert `canonicalizer.convert(dataset) == expectedNQuads`, and construct a reversed-quad-order `Dataset` remapping every input `BlankNode` to a fresh unlabeled `BlankNode()` instance to assert isomorphic invariance (`canonicalizer.convert(remappedDataset) == expectedNQuads`).
        *   `RDFC10MapTest`: decode action `.nq` via `nquads.decode` (preserving explicit `_:label`s in `BlankNode.debugLabel`), run `final res = canonicalizer.canonicalize(dataset)`, assert `res.issuedIdentifiersMap` equals the expected JSON map, assert `res.issuedIdentifiersMap.values.toList()` equals `List<String>.generate(expectedMap.length, (i) => 'c14n$i')`, and assert `res.issuedIdentifiersMap.keys.toSet()` equals `res.inputBlankNodeIdentifierMap.values.toSet()`.
        *   `RDFC10NegativeEvalTest` (`:test074c`): decode action `.nq` and assert `() => canonicalizer.canonicalize(dataset)` throws `isA<CanonicalizationComplexityException>()`.

#### 13. [w3c_canonicalization_test.dart](../../packages/rdf_dart/test/w3c_canonicalization_test.dart) (Create — Generated)

*   **Type / Scope:** Generated `dart:io`-free W3C `RDFC-1.0` conformance suite (`86` tests).
*   **Rationale:** Runs identically across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` without runtime filesystem access.
*   **Proposed Changes:**
    *   Generate via `dart run tool/generate_w3c_canonicalization_tests.dart` from `packages/rdf_dart` and verify zero drift via `dart run tool/generate_w3c_canonicalization_tests.dart --check`.

#### 14. [.pubignore](../../packages/rdf_dart/.pubignore) (Modify)

*   **Type / Scope:** `pub.dev` archive exclusion rules.
*   **Rationale:** Excludes the large generated W3C conformance test file from published `pub.dev` packages, matching the existing six `test/w3c_*_test.dart` exclusions.
*   **Proposed Changes:**
    *   Append `test/w3c_canonicalization_test.dart` under `# Offline W3C conformance test generator and generated W3C test corpora.`.

#### 15. [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart) (Modify)

*   **Type / Scope:** VM-hosted `dart compile js -O1` dead-code-elimination smoke tests.
*   **Rationale:** Verifies that introducing `crypto: ^3.0.0` and `lib/canonicalization.dart` retains zero canonicalization or `package:crypto` symbols in existing entry points, and that `RdfHashAlgorithm.sha256` and `RdfHashAlgorithm.custom` tree-shake unused `package:crypto` engines.
*   **Proposed Changes:**
    *   Add negative assertions (`isNot(contains('RdfCanonicalizer'))`, `isNot(contains('CanonicalizationComplexityException'))`, `isNot(contains('Sha256'))`, `isNot(contains('Sha512'))`) to the existing `rdf_dart.dart`, `ntriples.dart`, `turtle.dart`, and `reasoner.dart` tests.
    *   Add a `dart compile js -O1` test importing `package:rdf_dart/canonicalization.dart` + `package:rdf_dart/rdf_dart.dart`, populating a `Dataset` with two `BlankNode` quads, and calling `RdfCanonicalizer(maxWorkSteps: DateTime.now().millisecondsSinceEpoch >= 0 ? 100000 : 50000).convert(dataset)` (preventing `const` inlining while retaining default `RdfHashAlgorithm.sha256`): assert retention of `RdfCanonicalizer` and `Sha256`, and assert exclusion of `Sha384`, `Sha512`, `NTriplesCodec`, `NQuadsCodec`, `TurtleCodec`, `TrigCodec`, `IsomorphismComplexityException`, and `RdfReasoner`.
    *   Add a `dart compile js -O1` test using `RdfCanonicalizer(hashAlgorithm: RdfHashAlgorithm.custom(...), maxWorkSteps: DateTime.now().millisecondsSinceEpoch >= 0 ? 100000 : 50000)` over a two-`BlankNode` dataset: assert retention of `RdfCanonicalizer` and exclusion of `Sha256`, `Sha384`, and `Sha512`.

*   **Phase 3 Checkpoint (run from `packages/rdf_dart`):**
    ```sh
    dart run tool/generate_w3c_canonicalization_tests.dart && dart run tool/generate_w3c_canonicalization_tests.dart --check && dart test test/w3c_canonicalization_test.dart test/tree_shaking_smoke_test.dart -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm
    ```

### Phase 4: Runnable Example, Documentation, Changelog & Release Gate

#### 16. [rdf_dart_example.dart](../../packages/rdf_dart/example/rdf_dart_example.dart) (Modify)

*   **Type / Scope:** Runnable package example.
*   **Rationale:** Demonstrates end-to-end `package:rdf_dart/canonicalization.dart` usage alongside codecs, isomorphism, and reasoning.
*   **Proposed Changes:**
    *   Import `package:rdf_dart/canonicalization.dart` and add step `5` constructing two differently ordered RDF 1.1 datasets with distinct blank-node labels across a named graph, calling `rdfc10.canonicalize(...)`, asserting identical `canonicalNQuads` strings, and printing `issuedIdentifiersMap`.

#### 17. [README.md](../../packages/rdf_dart/README.md) (Modify)

*   **Type / Scope:** Package user documentation.
*   **Rationale:** Documents `package:rdf_dart/canonicalization.dart`, replaces the `"future SHA-256 RDF-C 1.0"` placeholder in the equivalence table, and explains RDF 1.1 profile enforcement, default quota tuning, lowercase `@lang` normalization, and tree-shaking behavior.
*   **Proposed Changes:**
    *   Update package summary and `## Features` list to include `package:rdf_dart/canonicalization.dart`.
    *   Add a **W3C `RDFC-1.0` Dataset Canonicalization** row (`rdfc10.convert(dataset)` / `rdfc10.canonicalize(dataset)`) to `## Serialization vs. Debug toString() vs. Equivalence` and remove `"future"` from the **RDF 1.2 Isomorphism** row.
    *   Add a `## Dataset Canonicalization (package:rdf_dart/canonicalization.dart)` section covering `rdfc10`, `RdfHashAlgorithm.sha256` / `RdfHashAlgorithm.sha384` / `RdfHashAlgorithm.custom`, `CanonicalizedDataset` identifier maps (`blankNodeLabels`, `inputBlankNodeIdentifierMap`, `issuedIdentifiersMap`), `CanonicalizationProfileException` (RDF 1.1 scope), `CanonicalizationComplexityException` (`maxWorkSteps` and `maxRecursionDepth` ceilings and tuning), and lowercase `@lang` Canonical N-Quads normalization.
    *   Update `## Tree-Shaking, Streaming & Resource Quotas` to document `canonicalization.dart` isolation and `Sha384`/`Sha512` dead-code elimination.

#### 18. [CHANGELOG.md](../../packages/rdf_dart/CHANGELOG.md) (Modify)

*   **Type / Scope:** Package release changelog.
*   **Rationale:** Records all user-visible additions in `package:rdf_dart` `0.5.0`.
*   **Proposed Changes:**
    *   Prepend `## 0.5.0` summarizing `package:rdf_dart/canonicalization.dart` (`rdfc10`, `RdfCanonicalizer`, `CanonicalizedDataset`, `RdfHashAlgorithm`, `RdfDigestFunction`, `CanonicalizationProfileException`, `CanonicalizationComplexityException`), internal `crypto: ^3.0.0` integration with `Sha384`/`Sha512` tree-shaking, distinct multiset permutations, iterative frame-stack execution, `maxWorkSteps`/`maxRecursionDepth` complexity quotas, and `86 / 86` W3C `rdf-canon` conformance across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

#### 19. [README.md](../../README.md) (Modify)

*   **Type / Scope:** Workspace root documentation and design-document index.
*   **Rationale:** Keeps the workspace package summary and `## Design Documents` catalog synchronized with `package:rdf_dart` `0.5.0`.
*   **Proposed Changes:**
    *   Update the `package:rdf_dart` row in `## Packages` to include W3C `RDFC-1.0` dataset canonicalization.
    *   Append [rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md) under `## Design Documents`.

*   **Phase 4 Checkpoint:** Run the full `Verification Plan` below.

### Verification Plan

*   **Dependency Resolution & Codegen Drift Check:**
    *   From workspace root: `dart pub get`
    *   From `packages/rdf_dart`: `dart run tool/generate_w3c_canonicalization_tests.dart --check`
*   **Static Analysis, Formatting & Documentation Checks:**
    *   From workspace root: `dart analyze --fatal-infos && dart format --output=none --set-exit-if-changed .`
    *   From `packages/rdf_dart`: `dart doc --dry-run` (verifying zero `unresolved-doc-reference`, `broken-link`, or `orphaned-file` errors under [dartdoc_options.yaml](../../packages/rdf_dart/dartdoc_options.yaml)). Note: `dart pub publish --dry-run` is deferred while workspace dependencies `iri` and `xsd` remain unpublished (`publish_to: none` at workspace root); verify [.pubignore](../../packages/rdf_dart/.pubignore) exclusions directly.
*   **Unit, W3C Conformance & Tree-Shaking Tests Across All Supported Platforms:**
    *   From `packages/rdf_dart`:
        `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm`
        (verifying `86 / 86` W3C `rdf-canon` tests, [canonicalization_unit_test.dart](../../packages/rdf_dart/test/canonicalization_unit_test.dart), [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart), and zero regressions across all existing model, codec, isomorphism, and reasoner suites).
*   **Test Coverage Requirement:**
    *   From `packages/rdf_dart`: `dart test --branch-coverage --coverage-path=coverage/lcov.info` — verifying `>= 95%` line and branch coverage across `packages/rdf_dart/lib/src/canonicalization/` and [canonicalization.dart](../../packages/rdf_dart/lib/canonicalization.dart).
*   **Runnable Example Smoke Check:**
    *   From `packages/rdf_dart`: `dart run example/rdf_dart_example.dart`

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
