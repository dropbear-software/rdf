# Tree-Shakeable W3C RDF 1.2 N-Triples and N-Quads Codecs (`package:rdf_dart`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-18

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies **Milestone 1** (`package:rdf_dart` `0.2.0`). Subsequent milestones extended `packages/rdf_dart` through `0.3.0` ([rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md): [turtle.dart](../../packages/rdf_dart/lib/turtle.dart) & [trig.dart](../../packages/rdf_dart/lib/trig.dart), widening `LineDiagnosticContext` to `DiagnosticFailer`, moving `StatementSink` into [lexical.dart](../../packages/rdf_dart/lib/src/codec/lexical.dart) alongside prefix/multi-line/numeric scanners, adding `isTurtleWhitespace` / `decodePnLocalEscCodeUnit` in [char_classes.dart](../../packages/rdf_dart/lib/src/codec/char_classes.dart), promoting `writeCanonicalSubject` and adding `SingleValueEncoderSink<T>` in [canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart), and window-bounding `±32,768`-unit `//***@` scanning in [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart)), `0.4.0` ([rdf_dart_reasoner.md](./rdf_dart_reasoner.md) & [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md): `xsd: ^1.1.0`, [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart), `formatDiagnosticExcerpt`, and shared [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart) driving 12 suites / `1,147` vectors in [generate_w3c_codec_tests.dart](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart)), and `0.5.0` ([rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md): [canonicalization.dart](../../packages/rdf_dart/lib/canonicalization.dart), `crypto: ^3.0.0`, and seven generated W3C test exclusions in [.pubignore](../../packages/rdf_dart/.pubignore); plus [sparql_gsp.md](./sparql_gsp.md) and [sparql_protocol.md](./sparql_protocol.md): case-insensitive `%2F%2F***%40` percent-encoded authority redaction and whitespace/SPARQL delimiter termination in [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), public export of `formatDiagnosticExcerpt`, `findUnpairedSurrogateOffset`, and `writeNTriplesString` from [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart), and [diagnostics_test.dart](../../packages/rdf_dart/test/diagnostics_test.dart)).

The World Wide Web Consortium (W3C) Resource Description Framework (RDF) represents linked data as graphs of three-part statements called **triples**—each pairing a **subject** (the resource being described), a **predicate** (the property or relationship), and an **object** (another resource, a typed or language-tagged value, or, in RDF 1.2, a quoted **triple term** `<<( s p o )>>`)—and groups a default graph plus zero or more named graphs into **datasets** of four-part **quads**. To exchange graphs and datasets across files, databases, and HTTP streams without ambiguity, W3C RDF 1.2 defines two foundational line-oriented plain-text wire formats:

*   **N-Triples** ([W3C RDF 1.2 N-Triples](https://www.w3.org/TR/rdf12-n-triples/); local workspace copy `./specs/RDF 1.2 N-Triples.html`): encodes an RDF graph as one self-contained triple per line using full Internationalized Resource Identifiers (IRIs, RFC 3987), local anonymous **blank nodes** (`_:label`), double-quoted literals (including RDF 1.2 directional language tags such as `"..."@ar--rtl`), and quoted triple terms.
*   **N-Quads** ([W3C RDF 1.2 N-Quads](https://www.w3.org/TR/rdf12-n-quads/); local workspace copy `./specs/RDF 1.2 N-Quads.html`): extends N-Triples with an optional fourth graph-name column (`IRI` or `blank node`) before the terminating period on each line to serialize an entire RDF dataset.

Both specifications also define a deterministic per-line serialization profile—**Canonical N-Triples** and **Canonical N-Quads** (`c14n`)—that fixes single-space token delimiters, `LF` (`\n`) line endings, lowercase language tags, uppercase hexadecimal escapes, and minimal character escaping. Unlike **W3C RDF Dataset Canonicalization (`RDF-C 1.0`)**, which cryptographically hashes blank-node neighborhoods with SHA-256 and sorts lines across a dataset, Canonical N-Triples and N-Quads normalize each statement's text layout in linear `O(N)` time.

`package:rdf_dart` `0.1.0` ([rdf_dart.md](./rdf_dart.md), [pubspec.yaml](../../packages/rdf_dart/pubspec.yaml)) provides the W3C RDF 1.2 in-memory data model, vocabularies, indexed `Graph` and `Dataset` collections, and blank-node **isomorphism** solver (`package:rdf_dart/isomorphism.dart`, testing one-to-one blank-node structural equivalence), but cannot read or write any standard RDF serialization format. This document specifies **Milestone 1** (`package:rdf_dart` `0.2.0`) of a three-part roadmap (preceding **Milestone 2** for compact prefix/block `Turtle` and `TriG` codecs, and **Milestone 3** for RDF 1.1 and 1.2 Semantics **entailment**—deriving logically implied triples under formal semantic rules): adding two standalone, tree-shakeable `dart:convert` codec entry points—`package:rdf_dart/ntriples.dart` (`Codec<Graph, String>`) and `package:rdf_dart/nquads.dart` (`Codec<Dataset, String>`)—sharing format-neutral lexical scanning primitives that Milestone 2 will reuse directly and a canonical statement writer that future `RDF-C 1.0` canonicalization will consume without rework.

### Impact, Cost, and Timeline

*   **Who Cares and What Difference It Makes (Impact):** Dart and Flutter applications on the Native VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`) gain spec-compliant RDF 1.1 and 1.2 graph and dataset ingestion, export, and streaming over `dart:convert` byte pipelines. Within the `egm_rdf` workspace, Milestone 1 also provides the ground-truth `.nt`/`.nq` evaluation oracle required to test Milestone 2 (`Turtle` and `TriG` evaluation suites express expected graphs as `.nt` and `.nq` files) and Milestone 3 (entailment suites).
*   **Resource and Bundle Cost:** Zero new third-party runtime dependencies (retaining only workspace `package:iri` and `package:xsd`), zero bundled lookup-table assets, and `0 KB` added to compiled web/Wasm bundles that import only `package:rdf_dart/rdf_dart.dart` (with `package:rdf_dart/ntriples.dart` also excluding `InMemoryDataset` and `NQuadsCodec` via compiler dead-code elimination, or *tree-shaking*). Generated W3C conformance test corpora and offline generator scripts are excluded from published `pub.dev` archives via `.pubignore`.
*   **Timeline and Phased Delivery:** Estimated at **~3–4 engineering days** for a single engineer, partitioned into three incremental, buildable phases within Milestone 1:
    *   **Phase 1 (~1 day):** Shared character classification tables, unified line-aware diagnostics, stateless terminal scanners, and canonical statement formatting.
    *   **Phase 2 (~1.5 days):** `ntriples.dart` and `nquads.dart` `Codec`/`Encoder`/`Decoder` implementations, line-buffered chunked stream conversion, model dartdoc updates, and `dart2js` tree-shaking checks.
    *   **Phase 3 (~1 day):** Offline W3C test generator verifying all 304 official RDF 1.1 and 1.2 N-Triples and N-Quads test cases across all three Dart runtimes, `.pubignore` archive rules, and `0.2.0` package documentation.

## The Problem

Existing Dart packages on `pub.dev` (`package:rdf`, `package:rdflib`, `package:locorda_rdf_core`) and `package:rdf_dart` `0.1.0`'s current model methods leave five gaps blocking W3C RDF 1.1 and 1.2 wire interoperability:

1.  **No W3C RDF 1.2 N-Triples or N-Quads Parser or `dart:convert` Codec:**
    Third-party Dart RDF libraries target RDF 1.1 only—rejecting RDF 1.2 `VERSION` announcements, directional language tags (`@ar--rtl`), and object-position `TripleTerm`s (`<<( s p o )>>`), and validating IRIs with `dart:core` `Uri` rather than RFC 3987 `package:iri`. Meanwhile, `package:rdf_dart` `0.1.0` has no decoder at all and cannot ingest external `.nt` or `.nq` data or compose with `dart:convert` UTF-8 byte streams (`utf8.decoder.fuse(...)` or `Stream.transform`).
2.  **Direct Incompatibility Between Diagnostic `toString()` and W3C Canonical (`c14n`) Serialization:**
    `Triple.toString()`, `Quad.toString()`, and `Literal.toString()` in `package:rdf_dart` `0.1.0` were built as human debug formatters hardened against **Trojan Source** attacks (invisible Unicode `Bidi_Control` characters that visually reorder source text in logs and terminals). They diverge from W3C Canonical N-Triples and N-Quads Section 3 on four normative points:
    *   `toString()` escapes `Bidi_Control` code points (`\u202E`), C1 controls (`U+0080..U+009F`), replacement character `U+FFFD`, and noncharacters (`U+FDD0..U+FDEF`), whereas W3C `c14n` **forbids** escaping any code point outside the 7 canonical **escaped character (`ECHAR`)** sequences (`\b`, `\t`, `\n`, `\f`, `\r`, `\"`, `\\`—excluding `\'`, which is valid on input as an 8th `ECHAR` but written raw on canonical output) and 30 specific Basic Multilingual Plane (BMP) control/non-XML-1.1-`Char` code points (`U+0000..U+0007`, `U+000B`, `U+000E..U+001F`, `U+007F`, `U+FFFE`, `U+FFFF`) written via **Unicode code point escapes (`UCHAR`)** (`\uXXXX` or `\UXXXXXXXX`).
    *   `Literal.toString()` preserves mixed-case language tags (`"chat"@FR`), whereas W3C `c14n` mandates ASCII lowercase (`"chat"@fr`).
    *   `BlankNode.toString()` emits isolate-global allocation numbers (`_:b42_alice`), making serialized output depend on prior allocations in the Dart process.
    *   `Graph.toString()` and `Dataset.toString()` return `O(1)` summary strings (`Graph(length: 5)`) rather than statement lines ending in `\n`.
3.  **Blank-Node Document Scoping, Merge Collisions, and W3C `c14n` Text-Comparison Conformance:**
    Under W3C RDF 1.2 Concepts Section 3.5, `_:a` in two separate N-Triples files must decode to two distinct `BlankNode` instances, while multiple occurrences of `_:a` across lines, nested `TripleTerm`s, and named-graph labels within a single parse session must resolve to the identical `BlankNode` instance. Conversely, on serialization, W3C's `rdft:TestNTriplesPositiveC14N` and `rdft:TestNQuadsPositiveC14N` suites require **exact text equality** against expected `-c14n` files—including preserving input blank-node label `_:o1` in `triple-term-02`—yet a serializer must never emit duplicate `_:o1` labels if a caller combines two separate `BlankNode('o1')` instances into one `Graph` or `Dataset`.
4.  **Multi-Megabyte Memory Pinning, Call-Stack Exhaustion, and Line-Blind Diagnostics:**
    Line-based `.nt` and `.nq` dumps repeat full IRI strings on every line and can contain deep reification chains or malformed lines mid-stream:
    *   In `dart2js` (V8), slicing term strings out of a large input `String` via `substring` retains a pointer to the entire multi-megabyte buffer for the lifetime of the parsed `Graph`.
    *   Recursive-descent parsing or formatting of nested `<<( s p o )>>` terms exhausts JavaScript and WebAssembly call stacks (`StackOverflowError` around `1,000–8,000` frames), violating `package:rdf_dart`'s `depth >= 10,000` stack-safety contract.
    *   Existing `FormatException` helpers in `package:rdf_dart` report only flat UTF-16 character offsets (`at offset 849321`) without 1-based `line` and `column` coordinates and do not redact `//user:password@host` credentials in error excerpts.
5.  **Cross-Format Syntax Leakage and Hermetic Multi-Runtime W3C Conformance Testing:**
    Although N-Triples, N-Quads, Turtle, and TriG share terminal productions (`IRIREF`, `BLANK_NODE_LABEL`, `LANG_DIR`, `UCHAR`, `ECHAR`), routing N-Triples/N-Quads through a Turtle lexer risks accepting multi-line statements, `@version` or single-quoted strings, or relative IRIs that N-Triples/N-Quads must reject. Furthermore, the local W3C test repository (`./specs/rdf-tests-main`) is excluded by [.gitignore](../../.gitignore), its manifests (`manifest.ttl`) are written in Turtle (which is deferred to Milestone 2), its test files contain raw `NUL` (`0x00`), `0xFFFE..0xFFFF`, and `\r\n` bytes, and headless Chrome test runners (`dart2js` / `dart2wasm`) cannot read host files via `dart:io`.

## Goals

*   **Tree-Shakeable Idiomatic `dart:convert` Entry Points (`0.2.0`):** Ship `package:rdf_dart/ntriples.dart` (`const ntriples`, `NTriplesCodec`, `NTriplesEncoder`, `NTriplesDecoder`) and `package:rdf_dart/nquads.dart` (`const nquads`, `NQuadsCodec`, `NQuadsEncoder`, `NQuadsDecoder`) in `packages/rdf_dart` with zero new runtime dependencies and zero modifications to [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) exports or existing diagnostic `toString()` behavior.
*   **100% W3C Canonical N-Triples and N-Quads (`c14n`) Output with Collision-Safe Blank-Node Labels:** Emit W3C Section 3 Canonical N-Triples and N-Quads by default, preserving valid unclaimed `BlankNode.debugLabel` identifiers per `encode()` call (`preserveBlankNodeLabels = true` default, falling back to deterministic per-call `_:b0`, `_:b1` on unlabeled or colliding nodes, or numbering all blank nodes sequentially when `false`), supporting optional non-canonical `VERSION` directive headers via `RdfVersionProfile` (W3C RDF 1.2 §2.1 version labels `'1.1'`, `'1.2-basic'`, or `'1.2'`, which callers can also obtain in `O(1)` via `graph.minimumProfile` or `dataset.minimumProfile`), and parameterizing canonical statement formatting by a blank-node label callback so future `RDF-C 1.0` canonicalization reuses the writer directly.
*   **Chunked Stream Conversion, Zero-Copy Collection Helpers, and Bounded Parser Resources:** Override `Converter.startChunkedConversion` on all encoders and decoders so `utf8.decoder.fuse(...)` and `Stream.transform` process arbitrary UTF-16 chunk splits without full-document string buffering; provide `decodeInto` and `encodeTo` helpers to avoid throwaway `Graph`/`Dataset` allocations; enforce `O(1)` call-stack iterative `TripleTerm` parsing/encoding (`maxTripleTermDepth = 16384`) and line-length bounds (`maxLineLength = 16 * 1024 * 1024`); and detach sliced strings on JavaScript while interning repeated predicate, datatype, and graph-name IRIs and language tags per decode session.
*   **Reusable Stateless Terminal Scanners for Milestone 2 (`Turtle` / `TriG`):** Isolate format-neutral slice/cursor scanners (`IRIREF` `UCHAR` unescaping prior to IRI resolution, `BLANK_NODE_LABEL` using W3C `PN_CHARS*` identifier character classes with trailing-dot trim, single-line `STRING_LITERAL_QUOTE` scanning backed by a standalone `ECHAR`/`UCHAR` escape helper rejecting surrogate `UCHAR`s at each escape site, and `LANG_DIR`) from line-oriented whitespace and `VERSION` rules so Milestone 2 reuses them without dialect flags or `Dataset` coupling.
*   **Actionable `line:column` and Credential-Redacted Parse Diagnostics:** Extend [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) to report 1-based `line` and `column` alongside exact source-document UTF-16 `offset` on every `FormatException`, keep `FormatException.source == null`, escape `Bidi_Control`/control characters and mask `//userinfo@` credentials across the line before `<= 120`-unit window clamping, and emit specific error messages on unsupported Turtle, SPARQL, or **RDF-star** (the community draft predecessor to RDF 1.2 that used `<< s p o >>` syntax) constructs.
*   **Mid-Term and Final Verification Exams:**
    *   *Mid-Term Exam:* Shared lexical scanners, unescapers, diagnostic formatters, and canonical writers pass unit tests covering all 30 BMP `c14n` `\uXXXX` escapes, native supplementary/boundary Unicode preservation (`U+FFFD`, `U+10FFFD`), paired surrogate escape rejection (`\uD83D\uDE00`), trailing-dot blank-node labels (`_:o.`), `//user:pass@host` excerpt masking, and collision-safe blank-node numbering across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   *Final Exam:* Offline generator produces committed, W3C-BSD-attributed test suites that pass **100% of all 304 official W3C RDF 1.1 and RDF 1.2 N-Triples (`145`) and N-Quads (`159`) `syntax` and `c14n` test vectors** (using exact string comparison on all `82` `c14n` vectors including `triple-term-02`), pass chunked split-surrogate/split-escape stream tests and `depth >= 15,000` iterative `TripleTerm` round-trips, reach `>= 95%` line and branch coverage on codec modules, pass `dart doc --dry-run` and `dart analyze --fatal-infos` with zero warnings, and pass `dart compile js -O1` smoke checks proving `rdf_dart.dart` retains zero codec classes and `ntriples.dart` retains zero `InMemoryDataset` or `NQuadsCodec` classes.

## Non-Goals

*   **Stateful `Turtle` and `TriG` Codecs in Milestone 1:** Parsing and serializing `package:rdf_dart/turtle.dart` and `package:rdf_dart/trig.dart` (`@prefix`, `@base`, relative IRI resolution, numeric/boolean/multiline literals, RDF collections `(...)`, blank-node property lists `[...]`, reified triple sugar `<< ... >>`, and annotation blocks `{| ... |}`) are deferred to Milestone 2.
*   **RDF 1.1 and 1.2 Semantics Entailment Engines:** Simple, RDF, RDFS, and datatype (`D`-entailment) reasoners and the W3C `rdf-mt` / `rdf-semantics` test suites are deferred to Milestone 3.
*   **`RDF/XML`, `JSON-LD 1.1`, and `RDF-C 1.0` Dataset Canonicalization:** XML/JSON concrete syntaxes and cryptographic SHA-256 blank-node hashing / lexicographic quad sorting (`RDF-C 1.0`) are out of scope for Milestone 1; `ntriples.dart` and `nquads.dart` intentionally omit any `canonicalize` symbol name to reserve it for a future `RDF-C 1.0` entry point.
*   **Parallel Statement-Stream `Codec` Class Hierarchies:** Exposing separate `Codec<Iterable<Triple>, String>` or `StreamTransformer<String, Triple>` public classes is excluded from Milestone 1 in favor of `startChunkedConversion` plus `decodeInto` and `encodeTo`.
*   **Changing `lib/rdf_dart.dart` Exports or Diagnostic `toString()` Output:** Existing Trojan-Source-escaped `toString()` methods on `RdfTerm`, `Triple`, `Quad`, `Graph`, and `Dataset` remain unchanged.
*   **Adding `build_runner` or Third-Party Parser Dependencies:** Runtime and test generation use pure Dart SDK libraries alongside workspace `package:iri` and `package:xsd`.

## Open Questions

*   None. (Packaging entry points, collision-safe blank-node `c14n` label preservation, the `RDF-C 1.0` canonical writer boundary, chunked conversion and `decodeInto`/`encodeTo` helpers, explicit `RdfVersionProfile? version` header control without auto-version/callback flags, and hermetic W3C test code generation are all locked for `0.2.0`.)

## Critical User Journeys (CUJs)

### CUJ 1: Round-Tripping W3C RDF 1.2 Graphs and Datasets in Canonical Form With Collision-Safe Blank Nodes

*   **Given**: A Dart application on `vm`, `dart2js`, or `dart2wasm` imports `package:rdf_dart/ntriples.dart` and `package:rdf_dart/nquads.dart`. It processes documents containing `VERSION "1.2"`, non-canonical whitespace, escaped IRIs (`<http://example/\u0053>`), uppercase language tags with base direction (`"مرحبا"@AR--rtl`), quoted `TripleTerm`s referencing `_:o1`, and an in-memory `Graph` combining two separately parsed documents that both used `_:o1`.
*   **When**: The caller runs `ntriples.decode` and `nquads.decode`, combines decoded graphs via `graph.addAll(...)`, and serializes back via `ntriples.encode` (with default options, with `NTriplesEncoder(preserveBlankNodeLabels: false)`, and with `NTriplesEncoder(version: graph.minimumProfile)`).
*   **Then**:
    *   Each `decode` call allocates fresh `BlankNode` instances scoped to that document, sharing the same `BlankNode` across lines, `TripleTerm`s, and named-graph slots within the document while keeping separate documents distinct.
    *   Default `encode` emits W3C Canonical N-Triples/N-Quads (`<http://example/S>`, `"مرحبا"@ar--rtl`, single spaces after `<<(`, trailing `\n`, no `VERSION` header, and `""` on empty collections), preserving `_:o1` on the first node and assigning `_:b0` to the colliding second `BlankNode('o1')` so all `82` W3C `c14n` tests match byte-for-byte without merging distinct nodes.
    *   `preserveBlankNodeLabels: false` numbers all blank nodes sequentially (`_:b0`, `_:b1`, ...), and `NTriplesEncoder(version: graph.minimumProfile)` prepends `VERSION "1.2"\n`.

### CUJ 2: Streaming UTF-8 Byte Feeds and Incremental Collection Loading Without Intermediate Graph Copies

*   **Given**: A service ingests a multi-megabyte UTF-8 `.nq` byte stream (`Stream<List<int>>`) whose chunks split mid-line, mid-`\r\n`, mid-UTF-16 surrogate pair, and mid-`\U0001F600` escape, and also loads multiple `.nt` shards into an existing `dataset.namedGraph(g)` before writing filtered `dataset.matchQuads(...)` results to a `StringBuffer`.
*   **When**: The caller pipes `byteStream.transform(utf8.decoder.fuse(nquads.decoder))` (or `byteStream.transform(nquads.fuse(utf8).decoder)`), calls `ntriples.decoder.decodeInto(shardText, dataset.namedGraph(g))`, and writes query matches via `nquads.encoder.encodeTo(matchedQuads, buffer)`.
*   **Then**:
    *   The chunked decoder buffers only the trailing incomplete line fragment across chunks (flushing any final non-newline line on stream completion) while sharing one blank-node scope for the stream.
    *   `decodeInto` inserts triples directly into the target named graph with fresh per-shard blank nodes and zero intermediate `InMemoryGraph` allocation, while `encodeTo` writes canonical lines directly to `buffer`.
    *   Repeated predicate, datatype, and graph-name IRIs and language tags are interned per session, and substrings sliced from large buffers on JavaScript are detached so parsed terms do not pin multi-megabyte input chunks in V8 memory.

### CUJ 3: Triaging Malformed Multi-Line Inputs With `line:column` Coordinates and Redacted Excerpts

*   **Given**: An application decodes malformed N-Triples/N-Quads inputs—including unsupported Turtle/SPARQL/RDF-star constructs (`@prefix`, `@version "1.2" .`, lowercase `version "1.2"`, single-quoted `'lit'`, `<< s p o >>` reifiers, `{| ... |}` annotations, relative `<#id>`), `\n` escapes inside `<IRIREF>`, paired surrogate escapes (`"\uD83D\uDE00"`), raw unpaired surrogates inside `#` comments, deep `<<( ... )>>` chains exceeding `maxTripleTermDepth`, and a syntax error on line 4,210 next to `<https://admin:s3cr3t@db.example.org/resource>`.
*   **When**: The caller invokes `ntriples.decode(input)` or `nquads.decode(input)`.
*   **Then**:
    *   Every invalid input—including malformed IRIs, language tags, base directions, and bare `rdf:langString`/`rdf:dirLangString` datatypes—throws `FormatException` with `source == null`, the exact source-document UTF-16 `offset`, 1-based `line` and `column` in `message`, and a single-line excerpt (`<= 120` code units).
    *   Excerpts escape `Bidi_Control`/control characters and mask `admin:s3cr3t` as `***` (even when `<https://admin:s3cr3t@host` is unclosed or truncated by the 120-unit window), and deep `TripleTerm` chains never throw `StackOverflowError`.

### CUJ 4: Running Hermetic W3C Conformance Suites and Verifying Web Bundle Tree-Shaking

*   **Given**: A clean CI checkout (where gitignored `./specs/rdf-tests-main` is absent) runs tests across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`, and compiles minimal web entry points importing `package:rdf_dart/rdf_dart.dart` alone vs. `package:rdf_dart/ntriples.dart`.
*   **When**: CI executes `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (including `tree_shaking_smoke_test.dart`).
*   **Then**: All 304 pre-generated W3C RDF 1.1 and 1.2 N-Triples (`145`) and N-Quads (`159`) `syntax` and `c14n` tests run hermetically with preserved raw control/`\r\n` code units and pass identically on all three runtimes; `dart2js -O1` output for `rdf_dart.dart` contains zero `NTriplesCodec` or `NQuadsCodec` symbols; and `dart2js -O1` output for `ntriples.dart` retains `NTriplesCodec` while containing zero `InMemoryDataset`, `UnmodifiableDatasetView`, `NQuadsCodec`, `IsomorphismComplexityException`, or `XsdFloatDatatype` symbols.

## Technical Plan (Architecture)

### 1. Entry Points and Acyclic Module Dependency Graph

`packages/rdf_dart` (`version: 0.2.0`) retains its runtime dependencies exclusively on workspace `iri: ^1.0.0` and `xsd: ^1.0.0` and exposes four isolated public library entry points under `lib/`:

1.  **[rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) (Unchanged Core Barrel):** Exports the RDF 1.2 data model, `LanguageTag`, `Rdf`/`Rdfs`/`Xsd` vocabularies, and `Graph`/`Dataset` collections, with zero references to `lib/src/codec/`.
2.  **[isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart) (Unchanged Isomorphism Barrel):** Exports blank-node graph and dataset isomorphism functions.
3.  **[ntriples.dart](../../packages/rdf_dart/lib/ntriples.dart) (New N-Triples Codec Barrel):** Exports `ntriples`, `NTriplesCodec`, `NTriplesEncoder`, and `NTriplesDecoder` via explicit `show` clauses from [ntriples_codec.dart](../../packages/rdf_dart/lib/src/codec/ntriples_codec.dart). Imports `Graph` ([graph.dart](../../packages/rdf_dart/lib/src/graph.dart)) and core term modules without importing `dataset.dart`, `nquads_codec.dart`, or `isomorphism/`.
4.  **[nquads.dart](../../packages/rdf_dart/lib/nquads.dart) (New N-Quads Codec Barrel):** Exports `nquads`, `NQuadsCodec`, `NQuadsEncoder`, and `NQuadsDecoder` via explicit `show` clauses from [nquads_codec.dart](../../packages/rdf_dart/lib/src/codec/nquads_codec.dart). Imports `Dataset` ([dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart)), `RdfVersionProfile` ([graph.dart](../../packages/rdf_dart/lib/src/graph.dart)), and core term modules without importing `ntriples_codec.dart` or `isomorphism/`.

Because [dartdoc_options.yaml](../../packages/rdf_dart/dartdoc_options.yaml) promotes `unresolved-doc-reference` and `orphaned-file` to errors, doc comments in `ntriples.dart` that mention `NQuadsCodec` or `isomorphism.dart` use backtick code spans rather than bracketed `[...]` doc links.

```mermaid
flowchart TD
    subgraph PublicBarrels["Public Entry Points (packages/rdf_dart/lib/)"]
        CoreBarrel["lib/rdf_dart.dart (Core Model, Vocab, Graph, Dataset)"]
        IsoBarrel["lib/isomorphism.dart (Blank-Node Isomorphism)"]
        NtBarrel["lib/ntriples.dart (Codec&lt;Graph, String&gt;)"]
        NqBarrel["lib/nquads.dart (Codec&lt;Dataset, String&gt;)"]
    end

    subgraph CodecModules["Codec Internals (packages/rdf_dart/lib/src/codec/)"]
        NtCodec["ntriples_codec.dart (NTriplesCodec, Encoder, Decoder)"]
        NqCodec["nquads_codec.dart (NQuadsCodec, Encoder, Decoder)"]
        LineCore["line_parser.dart (Line Framing, EOL, VERSION, Iterative TripleTerm Stack)"]
        C14nWriter["canonical_writer.dart (W3C §3 C14N Formatter &amp; BlankNode Callback Seam)"]
        Lexical["lexical.dart (Stateless Slice Scanners, UCHAR/ECHAR, Role-Scoped Intern Pool)"]
        CharTables["char_classes.dart (HEX, PN_CHARS*, IRIREF &amp; C14N Tables)"]
    end

    subgraph CoreModules["Core Internals (packages/rdf_dart/lib/src/)"]
        DatasetMod["dataset.dart"]
        GraphMod["graph.dart (Graph, RdfVersionProfile)"]
        ModelMod["model.dart + language_tag.dart + vocab/ + diagnostics.dart"]
        IsoMod["isomorphism/"]
    end

    NtBarrel --> NtCodec
    NqBarrel --> NqCodec
    CoreBarrel --> DatasetMod
    CoreBarrel --> GraphMod
    CoreBarrel --> ModelMod
    IsoBarrel --> IsoMod

    NtCodec --> LineCore
    NtCodec --> C14nWriter
    NtCodec --> GraphMod
    NtCodec --> ModelMod

    NqCodec --> LineCore
    NqCodec --> C14nWriter
    NqCodec --> DatasetMod
    NqCodec --> GraphMod
    NqCodec --> ModelMod

    LineCore --> Lexical
    LineCore --> ModelMod

    C14nWriter --> CharTables
    C14nWriter --> GraphMod
    C14nWriter --> ModelMod

    Lexical --> CharTables
    Lexical --> ModelMod
```

### 2. Public Codec, Encoder, and Decoder Signatures

Both entry points are pure barrel files re-exporting their internal codec implementations (`ntriples_codec.dart` and `nquads_codec.dart` import narrow `src/` modules rather than `rdf_dart.dart` so `ntriples.dart` never pulls in `dataset.dart`). All public names omit the word `canonicalize` so that future W3C `RDF-C 1.0` dataset canonicalization owns that terminology unambiguously:

```dart
// lib/ntriples.dart
library;

export 'src/codec/ntriples_codec.dart'
    show NTriplesCodec, NTriplesDecoder, NTriplesEncoder, ntriples;
```

```dart
// lib/src/codec/ntriples_codec.dart
import 'dart:convert';
import '../graph.dart';
import '../model.dart';

/// Default canonical W3C RDF 1.2 N-Triples codec instance.
const NTriplesCodec ntriples = NTriplesCodec();

final class NTriplesCodec extends Codec<Graph, String> {
  @override
  final NTriplesEncoder encoder;

  @override
  final NTriplesDecoder decoder;

  const NTriplesCodec({
    this.encoder = const NTriplesEncoder(),
    this.decoder = const NTriplesDecoder(),
  });
}

final class NTriplesEncoder extends Converter<Graph, String> {
  /// When true (default), preserves valid unclaimed [BlankNode.debugLabel]
  /// suffixes per encode session and falls back to sequential `_:b0`, `_:b1`
  /// on unlabeled, invalid, or colliding blank nodes. When false, numbers all
  /// blank nodes sequentially (`_:b0`, `_:b1`, ...) in encounter order.
  final bool preserveBlankNodeLabels;

  /// Optional explicit W3C RDF `VERSION` directive (`VERSION "<label>"\n`)
  /// emitted before statements (non-canonical; default null for strict W3C
  /// c14n). Callers wanting an automatic header pass `graph.minimumProfile`.
  final RdfVersionProfile? version;

  const NTriplesEncoder({
    this.preserveBlankNodeLabels = true,
    this.version,
  });

  @override
  String convert(Graph input);

  /// Writes [triples] to [out] using a single blank-node label scope without
  /// allocating an intermediate [Graph].
  void encodeTo(Iterable<Triple> triples, StringSink out);

  /// Starts a single-conversion chunked sink writing ~32 KB batches to [sink].
  /// Throws [StateError] if `add` is called more than once or after `close`.
  @override
  Sink<Graph> startChunkedConversion(Sink<String> sink);
}

final class NTriplesDecoder extends Converter<String, Graph> {
  static const int defaultMaxTripleTermDepth = 16384;
  static const int defaultMaxLineLength = 16777216;

  /// Maximum nested `<<( ... )>>` [TripleTerm] depth permitted per statement
  /// (depth `1` is the outermost `<<(`; `0` rejects all triple terms).
  final int maxTripleTermDepth;

  /// Maximum UTF-16 code units permitted in a single line before EOL.
  final int maxLineLength;

  const NTriplesDecoder({
    this.maxTripleTermDepth = defaultMaxTripleTermDepth,
    this.maxLineLength = defaultMaxLineLength,
  }) : assert(maxTripleTermDepth >= 0),
       assert(maxLineLength > 0);

  @override
  Graph convert(String input);

  /// Parses [input] directly into [target] using a fresh blank-node scope for
  /// [input] without allocating an intermediate [InMemoryGraph], returning
  /// [target]. If [FormatException] is thrown mid-document, triples from
  /// preceding valid lines remain in [target].
  Graph decodeInto(String input, Graph target);

  @override
  StringConversionSink startChunkedConversion(Sink<Graph> sink);
}
```

`package:rdf_dart/nquads.dart` exposes the symmetrical surface over `Dataset` and `Iterable<Quad>`:

*   `const NQuadsCodec nquads = NQuadsCodec();`
*   `final class NQuadsCodec extends Codec<Dataset, String>` (`encoder = const NQuadsEncoder()`, `decoder = const NQuadsDecoder()`)
*   `final class NQuadsEncoder extends Converter<Dataset, String>` (`preserveBlankNodeLabels = true`, `version`, `String convert(Dataset input)`, `void encodeTo(Iterable<Quad> quads, StringSink out)`, `Sink<Dataset> startChunkedConversion(Sink<String> sink)`)
*   `final class NQuadsDecoder extends Converter<String, Dataset>` (`defaultMaxTripleTermDepth = 16384`, `defaultMaxLineLength = 16777216`, `maxTripleTermDepth = defaultMaxTripleTermDepth`, `maxLineLength = defaultMaxLineLength`, `Dataset convert(String input)`, `Dataset decodeInto(String input, Dataset target)`, `StringConversionSink startChunkedConversion(Sink<Dataset> sink)`)

`Decoder.convert(input)` delegates directly to `decodeInto(input, InMemoryGraph())` (or `InMemoryDataset()`), and `Encoder.convert(input)` delegates directly to `encodeTo(input.triples, StringBuffer())` (or `input.quads`). If a caller constructs a non-`const` decoder with `maxTripleTermDepth < 0` or `maxLineLength <= 0` when assertions are disabled, `convert`, `decodeInto`, and `startChunkedConversion` fail immediately with `RangeError`.

### 3. Stateless Terminal Scanning Seam and W3C RDF 1.2 Lexical Rules

Comparing the W3C N-Triples and N-Quads grammars (`./specs/ntriples.bnf`, `./specs/nquads.bnf`) with the Turtle and TriG grammars (`./specs/turtle.bnf`, `./specs/trig.bnf`) establishes a strict boundary between **format-neutral terminal scanners** (`lexical.dart`, reused directly by Milestone 2 Turtle and TriG) and **line-oriented framing** (`line_parser.dart`, specific to N-Triples and N-Quads):

1.  **Per-Line RDF String Scalar Validation:**
    *   Per [W3C RDF 1.2 N-Triples Section 5](https://www.w3.org/TR/rdf12-n-triples/#sec-parsing), an N-Triples or N-Quads document is an RDF string consisting exclusively of Unicode scalar values. Because `EOL` (`\r` / `\n`) never splits a surrogate pair whereas `StringConversionSink` chunks can split mid-surrogate pair, both synchronous `decodeInto` and chunked `startChunkedConversion` frame complete lines first and validate each assembled `[lineStart, lineEnd)` line slice for unpaired UTF-16 high (`0xD800..0xDBFF`) or low (`0xDC00..0xDFFF`) surrogates *before* stripping `#` comments—reporting exact `(line, column, offset)` coordinates even inside comments or whitespace lines while allowing valid surrogate pairs split across stream chunks.
2.  **Line Framing, Horizontal Whitespace, Comments, and `VERSION` Directives (`line_parser.dart`):**
    *   **Whitespace and `EOL`:** Intra-line token whitespace permits only `U+0020` (space) and `U+0009` (tab). Line terminators (`EOL ::= [#x0D#x0A]+`) match `\n`, `\r`, or `\r\n` and terminate statements and comments; newlines inside a statement or inside `<<( ... )>>` fail immediately with `FormatException`. Lines exceeding `maxLineLength` UTF-16 code units before `EOL` or EOF throw `FormatException`.
    *   **Comments:** `#` outside `<IRIREF>` and `STRING_LITERAL_QUOTE` begins a comment extending to `EOL` or EOF. Empty lines and whitespace/comment-only lines emit zero statements.
    *   **`VERSION` Directive:** Matches case-sensitive `'VERSION'` followed by optional horizontal whitespace and `STRING_LITERAL_QUOTE` (`"..."`), followed only by optional horizontal whitespace, optional `#` comment, and `EOL`/EOF (`VERSION"1.2"` with zero whitespace is valid; lowercase `version`, `@version`, single-quoted `VERSION '1.2'`, `VERSION <...>`, and trailing `VERSION "1.2" .` are rejected with targeted diagnostics). Per W3C Section 4.2 and Section 6.1, valid `VERSION` directives are accepted anywhere a `statement` is permitted without failing on unknown version strings (`VERSION "other"`).
3.  **Format-Neutral Terminal Scanners (`lexical.dart` + `char_classes.dart`):**
    *   Every terminal scanner operates as a stateless cursor function over `(String input, int pos, int lineEnd)` with zero `RegExp` or token-object allocations:
        *   **`<IRIREF>` Scanner (Unescaped Prior to Resolution):** Scans `<...>` rejecting raw `0x00..0x20` and `` `` <>"{}|^`\ `` ``, and rejecting `ECHAR` sequences (`\n`, `\"`, `\\`) because `<IRIREF>` permits `UCHAR` escapes only. When no `\` appears inside `<...>` (the common path), Milestone 1 passes the detached slice to the role-scoped intern pool / `IriTerm.parse` without allocating an unescaped intermediate string; when `UCHAR` escapes appear, `lexical.dart` decodes `\uXXXX` / `\UXXXXXXXX` using the shared per-escape surrogate-rejecting (`0xD800..0xDFFF`, `> 0x10FFFF`) `UCHAR` helper and validates the post-unescape string via `IriTerm.parse` (rejecting escaped disallowed characters such as `<\u0020>` or `<\u003C>` per W3C N-Triples §6.1). If `IriTerm.parse` throws `FormatException`, the `catch` block lazily rescans `[iriStart, iriEnd)` once to map the unescaped error offset back to the exact UTF-16 coordinate in `input` with zero hot-path allocation. Milestone 2 Turtle/TriG calls the same raw `<IRIREF>` scanner and passes the unescaped string to `baseIri.resolveString(...)` before constructing `IriTerm`.
        *   **`BLANK_NODE_LABEL` With Trailing-Dot Trim:** Scans `_:` followed by `PN_CHARS_U | [0-9]` at `pos + 2` (note `:` is excluded from `PN_CHARS_U` and `PN_CHARS`), followed by `(PN_CHARS | '.')*`, and trims any trailing `.` (`0x2E`) characters back to the last `PN_CHARS` (stopping at `pos + 3` so `_:.` fails immediately) in `O(1)` so minimal-whitespace inputs like `<http://s><http://p>_:o.` leave the statement-terminating `.` unconsumed. All blank-node label strings returned by `scanBlankNodeLabel`, stored in per-session blank-node maps, and passed to `BlankNode(label)` omit the leading `_:` prefix.
        *   **Single-Line `STRING_LITERAL_QUOTE` & Shared Escape Helper:** Milestone 1 scans single-line double-quoted `"..."` strings backed by a standalone `ECHAR`/`UCHAR` escape decoder (reusable directly by Milestone 2's single- and triple-quoted scanners without introducing untested multi-line branches in Milestone 1). Decodes all 8 input `ECHAR` escapes (`\t`, `\b`, `\n`, `\r`, `\f`, `\\`, `\"`, `\'`) and `UCHAR` (`\uXXXX` and `\UXXXXXXXX`), validating each `\u` and `\U` code point immediately to reject surrogates (`0xD800..0xDFFF`) and values `> 0x10FFFF` *before* appending to `StringBuffer` (blocking paired surrogate escapes such as `\uD83D\uDE00`).
        *   **`literal` and `LANG_DIR` Assembly:** After scanning `"..."` and skipping optional horizontal whitespace, checks for `^^` (optional horizontal whitespace + `<IRIREF>` -> rejects bare `rdf:langString` and `rdf:dirLangString` at the datatype `<IRIREF>` offset with `line:column` diagnostics before calling `Literal.string` when `datatype == XsdIris.string` or `Literal.typed` otherwise) or `@` (`LANG_DIR`: scans `[a-zA-Z0-9-]+`, requires `[A-Za-z]` at tag start, splits on the first `--` when present requiring `[A-Za-z]+` with zero `-` on direction via `BaseDirection.tryParse`, and validates the language slice via `validateLanguageTagSlice` -> `Literal.lang`), or defaults to `Literal.string`.
4.  **Shared Parameterized Statement & Iterative `TripleTerm` Parser (`line_parser.dart`):**
    *   N-Triples (`allowGraphLabel: false`) and N-Quads (`allowGraphLabel: true`) share one statement parser without referencing `Dataset`: `line_parser.dart` invokes a `void Function(RdfSubject s, IriTerm p, RdfTerm o, RdfSubject? g)` sink callback (`ntriples_codec.dart` binds `(s, p, o, _) => graph.add(Triple(s, p, o))`; `nquads_codec.dart` binds `(s, p, o, g) => dataset.addQuad(Quad.fromTerms(s, p, o, g))`).
    *   When `<<(` appears in `object` position, the parser checks `stack.length >= maxTripleTermDepth` before pushing `(subject, predicate)` onto an explicit heap `List` stack (so depth `1` is the outermost `<<(` and `maxTripleTermDepth == 0` rejects all `TripleTerm`s) and loops iteratively to parse inner `subject`, `predicate`, and `object`, unwinding sequential `)>>` closers without Dart call-stack recursion.
    *   Hot-path token dispatch checks only valid N-Triples/N-Quads starters (`<`, `_:`, `"`, `<<(`, `.`, `VERSION`); any unexpected token delegates to a cold-path diagnostic helper that names disallowed positions (`<<(` in `subject`, `predicate`, or `graphLabel`) or unsupported Turtle/SPARQL/RDF-star constructs (`@prefix`, `PREFIX`, `@base`, `BASE`, `@version`, `<<` without `(`, `{|`, `[`, `(`, `;`, `,`, `'`, `"""`, `'''`, or bare numbers/booleans).

### 4. W3C Canonical Serialization, Collision-Safe Blank Nodes, and the `RDF-C 1.0` Seam

[canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart) implements [W3C RDF 1.2 Canonical N-Triples](https://www.w3.org/TR/rdf12-n-triples/#canonical-ntriples) and [Canonical N-Quads](https://www.w3.org/TR/rdf12-n-quads/#canonical-quads) (Section 3) parameterized by `typedef BlankNodeLabelResolver = String Function(BlankNode node)`:

*   **Canonical Line & Whitespace Layout:**
    *   When `version != null`, prepends `VERSION "${version.label}"\n` once before writing statements (emitting `VERSION "${version.label}"\n` on an empty input as well). Default encoders (`version == null`) never emit `VERSION` and return `""` on empty inputs.
    *   Each triple writes `<subject> <predicate> <object> .\n`; each quad writes `<subject> <predicate> <object> .\n` when `quad.graphName == null` or `<subject> <predicate> <object> <graphName> .\n` when `quad.graphName != null`.
    *   Nested `TripleTerm`s unwrap iteratively in `O(1)` call-stack space (`maxTripleTermDepth`-independent), writing `<<( <subject> <predicate> <object> )>>`—preserving the mandatory single space (`0x20`) after `<<(` in both N-Triples and N-Quads per normative [triple-term-01-c14n.nq](https://github.com/w3c/rdf-tests/blob/main/rdf/rdf12/rdf-n-quads/c14n/triple-term-01-c14n.nq) (`./specs/rdf-tests-main/rdf/rdf12/rdf-n-quads/c14n/triple-term-01-c14n.nq`) despite the prose omission in `RDF 1.2 N-Quads` Section 3.
*   **Canonical Term Escaping Rules:**
    *   `IriTerm`: writes `<` + `iri.value` + `>` verbatim with zero escape scanning (validated `package:iri` `Iri` instances never contain `0x00..0x20`, `` `` <>"{}|^`\ `` ``, surrogates, or `U+FFFE..U+FFFF`).
    *   `Literal`: writes `"` + canonical-escaped `lexicalForm` + `"`, followed by nothing when `datatype.value == XsdIris.string`, `@${language.toLowerCase()}` (plus `--${baseDirection.value}` when non-null) on language-tagged strings, or `^^<${datatype.value}>` on all other datatypes.
    *   Inside `STRING_LITERAL_QUOTE`:
        *   Encodes `0x08` (`\b`), `0x09` (`\t`), `0x0A` (`\n`), `0x0C` (`\f`), `0x0D` (`\r`), `0x22` (`\"`), and `0x5C` (`\\`) via `ECHAR` (`0x27` `'` is written unescaped as `'`).
        *   Encodes the exact 30 BMP code points `0x00..0x07`, `0x0B`, `0x0E..0x1F`, `0x7F`, `0xFFFE`, and `0xFFFF` via lowercase `\u` + 4 uppercase `HEX` digits (`\u0000`..`\uFFFF`).
        *   Writes all other Unicode scalar values—including `0x80..0x9F`, all 12 `Bidi_Control` code points, `U+FFFD`, `0xFDD0..0xFDEF`, and all supplementary planes `0x10000..0x10FFFF`—as raw native Unicode characters (never `\UXXXXXXXX`).
*   **Single-Pass Per-Call Blank-Node Label Allocator & `RDF-C 1.0` Reuse:**
    *   Each `convert`, `encodeTo`, or chunked `Sink` conversion allocates a fresh per-call blank-node labeler tracking assigned `BlankNode` mappings, claimed label strings, and a sequential fallback counter starting at `0`.
    *   Statements are visited in collection iteration order, and terms within each statement are visited left-to-right: `subject`, then `object` (unwrapping nested `TripleTerm`s outer-to-inner: inner `subject`, then inner `object`), then `Quad.graphName`.
    *   On first encounter of a `BlankNode`, if `preserveBlankNodeLabels` is `true` and its `debugLabel` is non-null, satisfies `BLANK_NODE_LABEL` syntax (`(PN_CHARS_U | [0-9]) ((PN_CHARS | '.')* PN_CHARS)?`), and has not yet been claimed in this session, that `debugLabel` is claimed and emitted as `_:$debugLabel`; otherwise the allocator advances `b0`, `b1`, ... past any already-claimed labels, records the assignment, and writes `_:$assigned`.
    *   Future W3C `RDF-C 1.0` canonicalization (`package:rdf_dart/canonicalization.dart`) computes its cryptographic `Map<BlankNode, String>` (`c14n0`, `c14n1`, ...) over a `Dataset` and passes `(b) => c14nMap[b]!` into `canonical_writer.dart` without duplicating escaping or formatting code.

### 5. Chunked Conversion Data Flow, Role-Scoped Interning, and Unified Diagnostics

```mermaid
flowchart LR
    subgraph DecodeFlow["Streaming &amp; Synchronous Decode Flow"]
        BytesIn["Stream&lt;List&lt;int&gt;&gt; / String"] -->|"utf8.decoder / decodeInto"| LineBuf["Line Framing &amp; StringConversionSink (maxLineLength Guard)"]
        LineBuf -->|"Complete Line Slices"| LineParser["line_parser.dart + lexical.dart"]
        LineParser -->|"Role-Scoped Intern Pool + JS Detach + Per-Session bnodeLabels"| TargetSink["InMemoryGraph / InMemoryDataset / decodeInto Target"]
    end

    subgraph EncodeFlow["Streaming &amp; Synchronous Encode Flow"]
        SourceCol["Graph / Dataset / Iterable"] -->|"Per-Session BlankNodeLabeler"| C14n["canonical_writer.dart (Iterative TripleTerm Loop)"]
        C14n -->|"~32 KB Flushed Batches"| OutSink["StringBuffer / Sink&lt;String&gt;"]
    end
```

*   **Chunked `StringConversionSink` Decoding:** Buffers only the trailing incomplete line fragment across `add` / `addSlice` calls, checking `pendingLength + sliceRunLength > maxLineLength` prior to buffer append so multi-megabyte newline-free streams fail immediately without unbounded buffer growth. Tracks a trailing `\r` flag and cumulative line-start UTF-16 offset across chunks so a split `\r\n` increments `line` once (`+1`) and advances `documentOffset` by `+2` identically to synchronous `convert`. Finalizes idempotently on both `addSlice(..., isLast: true)` (used by `dart:convert`'s `_Utf8ConversionSink`) and `close()`, parsing any remaining non-empty trailing line fragment before emitting the populated `Graph` or `Dataset` once and closing the output sink.
*   **Single-Conversion Chunked `Sink<Graph>` / `Sink<Dataset>` Encoding:** Accepts a single `Graph` or `Dataset` per conversion (`StateError` on a second `add` or `add` after `close()`, matching `dart:convert`'s `JsonEncoder`), routing `encodeTo` through a `32 KB`-flushing `StringSink` wrapper over the downstream `Sink<String>` so peak string-buffer memory remains `O(1)` relative to statement count.
*   **Role-Scoped Per-Decode Interning & V8 `SlicedString` Detachment:**
    *   On JavaScript runtimes (`identical(1, 1.0)`), novel substrings sliced out of input buffers larger than `4,096` UTF-16 units are detached *before* constructing `IriTerm`, `LanguageTag`, `BlankNode`, or unescaped `Literal` via `String.fromCharCodes(input.codeUnits, start, end)` (avoiding both V8 `SlicedString` parent retention and intermediate `List<int>` copies), sharing the detached blank-node string between the session's `bnodeLabels` map and `BlankNode(label)`.
    *   Five ubiquitous schema IRIs (`xsd:string`, `xsd:integer`, `rdf:type`, `rdf:langString`, `rdf:dirLangString`) are matched via zero-allocation code-unit slice comparisons before any string allocation. Beyond those fast-paths, each decode session maintains a `512`-entry `Map<String, IriTerm>` (`clear()` when full) restricted strictly to **predicate, datatype, and graph-name** positions (so high-cardinality subject/object IRIs never evict repeated predicates) and a `256`-entry `Map<String, LanguageTag>` keyed by exact case-preserving tag slice (`clear()` when full).
*   **Unified Multi-Line `line:column` Diagnostics & Authority Redaction ([diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart)):**
    *   Extends [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) directly (avoiding a duplicate codec diagnostic module) to format `FormatException("$reason (line $line, column $column, offset $documentOffset): \"$excerpt\"", null, documentOffset)` with 1-based `line` and UTF-16 `column` coordinates.
    *   Scans the full `[lineStart, lineEnd)` line slice *prior* to `<= 120`-unit window clamping to redact any `//...@` authority userinfo span (from `//` up to `@` occurring before `/`, `?`, `#`, `>`, or `"`, even if `<...>` is unclosed, contains spaces, or has `<`/`>` clipped by the window) to `//***@`, and escapes ASCII/C1 controls, unpaired surrogates, noncharacters, and all 12 `Bidi_Control` code points via `\uXXXX` / `\u{XXXXXX}`.

### 6. Hermetic W3C Conformance Test Generation Architecture

[generate_w3c_codec_tests.dart](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart) is a standalone, zero-dependency Dart CLI script invoked manually during development whenever updating tests from local gitignored `./specs/rdf-tests-main/` (upstream [w3c/rdf-tests](https://github.com/w3c/rdf-tests)):

1.  **Manifest Extraction Across All 6 Suites (304 Active Vectors):**
    *   Resolves `../../../specs/rdf-tests-main/` relative to `File.fromUri(Platform.script)` (never `Directory.current`, so invoking the script from either workspace root or `packages/rdf_dart` locates `./specs/rdf-tests-main/` reliably) and reads:
        *   `rdf/rdf11/rdf-n-triples/manifest.ttl` (`70` active tests)
        *   `rdf/rdf12/rdf-n-triples/syntax/manifest.ttl` (`34` active tests)
        *   `rdf/rdf12/rdf-n-triples/c14n/manifest.ttl` (`41` active tests, skipping commented-out `# :lantag_with_subtag`) -> **`145` N-Triples vectors**
        *   `rdf/rdf11/rdf-n-quads/manifest.ttl` (`87` active tests)
        *   `rdf/rdf12/rdf-n-quads/syntax/manifest.ttl` (`31` active tests)
        *   `rdf/rdf12/rdf-n-quads/c14n/manifest.ttl` (`41` active tests, skipping commented-out `# :lantag_with_subtag`) -> **`159` N-Quads vectors** (`304` total; `82` `c14n` vectors)
    *   Uses an isolated manifest reader module handling all Turtle constructs used across those 6 manifests—tracking `<...>`, `"..."`, `'...'`, `"""..."""`, and `'''...'''` (honoring `\"`, `\'`, and `\\` escapes) before stripping `#` comments, accepting both `@prefix` and SPARQL `PREFIX`, skipping `[...]` blank-node property blocks in manifest headers, mapping predicate shorthand `a` to `rdf:type`, matching `<#id>`, `trs:id`, and `:id` entry subjects, and throwing `FormatException` on any unrecognized test `rdf:type`. Keying generated test names by manifest entry ID avoids duplicate `mf:name` collisions in `rdf-n-quads/c14n/manifest.ttl`. In Milestone 2, this isolated reader switches directly to `package:rdf_dart/turtle.dart`.
    *   Supports `--check` for drift verification: exits `0` (with a `stderr` skip notice referencing `https://github.com/w3c/rdf-tests`) if `--check` runs when `specs/rdf-tests-main/` is absent; exits `1` if write mode runs when `specs/rdf-tests-main/` is absent; and exits `1` if `--check` detects byte drift after formatting.
2.  **Raw-Byte Reading, ASCII-Safe Dart Literal Encoding & `dart format`:**
    *   Reads every `.nt` and `.nq` test file via `File.readAsBytesSync()` and `utf8.decode(bytes, allowMalformed: false)`, serializing every payload as a single-line double-quoted Dart string literal with explicit escapes (`\n`, `\r`, `\t`, `\"`, `\\`, `\$`, plus `\uXXXX` / `\u{XXXXXX}` for `0x00..0x1F`, `0x7F..0x9F`, `0xFDD0..0xFDEF`, `0xFFF0..0xFFFF`, and all 12 `Bidi_Control` code points), then runs `Process.runSync(Platform.resolvedExecutable, ['format', ...])` so generated files match Dart 3.14 tall-style formatting. Avoiding multi-line raw strings (`r'''...'''`) ensures raw `NUL` (`0x00`), `0xFFFE..0xFFFF`, bare `\r`, `\r\n`, and missing trailing newlines survive `dart format` and Git `core.autocrlf` identically across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
3.  **Exact W3C Test Assertions, Inline W3C BSD License, and `.pubignore`:**
    *   Emits [w3c_ntriples_test.dart](../../packages/rdf_dart/test/w3c_ntriples_test.dart) and [w3c_nquads_test.dart](../../packages/rdf_dart/test/w3c_nquads_test.dart) with `// GENERATED CODE - DO NOT MODIFY BY HAND` and an inline W3C 3-Clause BSD License header (`https://www.w3.org/Consortium/Legal/2008/03-bsd-license`, referenced by `./specs/rdf-tests-main/LICENSE.md`).
    *   Positive syntax tests assert `codec.decode(action)` completes without throwing; negative syntax tests assert `codec.decode(action)` throws `FormatException`; positive `c14n` tests assert `expect(codec.encode(codec.decode(action)), equals(expectedResult))` using exact string equality across all `82` `c14n` vectors (`41` per suite, including `triple-term-02`).
    *   Adds [.pubignore](../../packages/rdf_dart/.pubignore) excluding build/IDE directories alongside `tool/` and `test/w3c_*_test.dart` so `pub.dev` download archives stay compact while Git CI runs the full 304-vector suite.

## Alternatives Considered

### Alternative A: Separate Workspace Packages (`packages/rdf_ntriples`, `packages/rdf_codecs`) Instead of Entry Points in `package:rdf_dart`

*   **Pros**: Enforces physical package separation between the RDF 1.2 data model and concrete syntax codecs and allows independent version bumps on `pub.dev`.
*   **Cons**: Prevents codecs from accessing package-internal singletons (`kXsdStringIri`, `kXsdIntegerIri`, `kRdfLangStringIri`, `kRdfDirLangStringIri` in [model.dart](../../packages/rdf_dart/lib/src/model.dart)), `validateLanguageTagSlice` in [language_tag.dart](../../packages/rdf_dart/lib/src/language_tag.dart), and surrogate/excerpt helpers in [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) without either duplicating code or exporting internal helpers publicly, while forcing applications to declare multiple RDF dependencies in `pubspec.yaml`.
*   **Reason for Rejection**: Exposing standalone library barrels (`package:rdf_dart/ntriples.dart` and `package:rdf_dart/nquads.dart`, matching `package:rdf_dart/isomorphism.dart`) achieves identical `dart2js` and `dart2wasm` dead-code elimination while sharing `lib/src/codec/` and internal term singletons inside one package.

### Alternative B: Implementing All Four RDF 1.2 Text Formats (`N-Triples`, `N-Quads`, `Turtle`, `TriG`) in One Milestone

*   **Pros**: Validates `lib/src/codec/` against both line-oriented and prefix/block grammars simultaneously in a single release.
*   **Cons**: Expands scope by ~1,145 additional W3C test files alongside mutable `@base`/`@prefix` state, RFC 3987 relative IRI resolution, numeric/boolean/multiline literals, RDF collections `(...)`, blank-node property lists `[...]`, RDF 1.2 reified triple sugar `<< ... >>`, annotation blocks `{| ... |}`, and TriG `labelOrSubject` lookahead (where an IRI or blank node at statement start may be either a triple subject or a `{ ... }` graph name)—while W3C's `Turtle` and `TriG` evaluation suites depend on working `ntriples` and `nquads` decoders to parse expected `.nt` and `.nq` result files.
*   **Reason for Rejection**: Delivering `ntriples.dart` and `nquads.dart` in Milestone 1 establishes the verified test oracle and stateless terminal scanners first, bounding implementation scope per milestone.

### Alternative C: Unified Stateful Lexer Shared Across `N-Triples`, `N-Quads`, `Turtle`, and `TriG`

*   **Pros**: Writes a single tokenizer loop for all four RDF 1.2 text grammars.
*   **Cons**: Allocates intermediate token objects on every term and conflates incompatible lexical rules: N-Triples and N-Quads restrict intra-line whitespace to `0x20`/`0x09`, treat `\r`/`\n` as statement delimiters, require pre-resolved IRIs, and allow only case-sensitive `'VERSION'` with double-quoted strings, whereas Turtle and TriG treat newlines as general whitespace, allow single-quoted and triple-quoted strings, resolve relative `<IRIREF>`s against `@base`, and accept case-insensitive `"VERSION"` and `'@version'`.
*   **Reason for Rejection**: Stateless slice/cursor terminal scanners in `lexical.dart` eliminate token allocations and let Milestone 1 enforce strict line framing without dialect flags while Milestone 2 calls the same terminal functions from its stateful parser.

### Alternative D: Delegating Codec Serialization to `Triple.toString()`, `Quad.toString()`, or `diagnostics.dart`

*   **Pros**: Avoids writing `canonical_writer.dart` by reusing existing `toString()` formatters in [statement.dart](../../packages/rdf_dart/lib/src/model/statement.dart) and [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart).
*   **Cons**: Fails W3C Canonical N-Triples and N-Quads (`c14n`) conformance on four fronts: `diagnostics.dart` escapes `Bidi_Control`, C1 controls (`0x80..0x9F`), `U+FFFD`, and supplementary noncharacters; `Literal.toString()` preserves uppercase language tags; `BlankNode.toString()` leaks isolate-global `_debugId` counters; and changing `toString()` to raw `c14n` output removes Trojan-Source terminal protection and breaks existing unit tests in [term_and_literal_test.dart](../../packages/rdf_dart/test/term_and_literal_test.dart).
*   **Reason for Rejection**: Keeping `diagnostics.dart` dedicated to Trojan-Source-hardened debug and exception output while implementing W3C Section 3 `c14n` serialization in `canonical_writer.dart` satisfies both security and specification requirements.

### Alternative E: Unconditional `_:b0` Blank-Node Relabeling With Isomorphism-Only `c14n` Test Assertions

*   **Pros**: Simplifies blank-node serialization by ignoring `BlankNode.debugLabel` completely and numbering every blank node `_:b0`, `_:b1`, ... on all `encode` calls.
*   **Cons**: Emits `_:b0` instead of `_:o1` on W3C's `triple-term-02` vector ([triple-term-02-c14n.nt](https://github.com/w3c/rdf-tests/blob/main/rdf/rdf12/rdf-n-triples/c14n/triple-term-02-c14n.nt); local `./specs/rdf-tests-main/rdf/rdf12/rdf-n-triples/c14n/triple-term-02-c14n.nt`), violating the [W3C RDF 1.2 N-Triples Test Suite README](https://github.com/w3c/rdf-tests/blob/main/rdf/rdf12/rdf-n-triples/README.md) (`./specs/rdf-tests-main/rdf/rdf12/rdf-n-triples/README.md`) rule that `c14n` results be verified via exact text comparison, and discards human-readable blank-node labels constructed via `BlankNode('alice')`.
*   **Reason for Rejection**: Populating `BlankNode(detachedLabel)` on decode and defaulting `preserveBlankNodeLabels` to `true` with per-call collision fallback passes all `41/41` N-Triples and `41/41` N-Quads (`82` total) W3C `c14n` tests via exact string equality while preventing collisions in merged graphs and offering `preserveBlankNodeLabels: false` when sequential `_:b0` numbering is desired.

### Alternative F: Parallel Statement-Streaming `Codec<Iterable<Triple>, String>` Classes

*   **Pros**: Allows processing multi-gigabyte `.nt`/`.nq` files that exceed available RAM without building an `InMemoryGraph` or `InMemoryDataset`.
*   **Cons**: Doubles the public class surface (`8` codec/converter classes per format) in Milestone 1 before out-of-core graph workloads exist, while blank-node identity preservation across a document still requires `O(B)` memory in distinct blank nodes.
*   **Reason for Rejection**: Overriding `startChunkedConversion` alongside `decodeInto` and `encodeTo` covers `dart:convert` stream composition and eliminates intermediate collection copies with zero extra classes, while routing `line_parser.dart` through an internal statement callback allows adding a `StreamTransformer<String, Triple>` later without parser changes.

### Alternative G: Exposing `bool canonical`, `bool emitMinimumVersion`, or `onVersion` Options on Codecs

*   **Pros**: Mirrors encoders in other ecosystems that toggle pretty-printed vs. canonical spacing or auto-emit/observe `VERSION` headers via flags and callbacks.
*   **Cons**: Canonical spacing, `\n` line endings, uppercase hex escapes, minimal `ECHAR`/`UCHAR` usage, and lowercase language tags are valid everywhere in N-Triples and N-Quads; pairing `canonical: true` or `emitMinimumVersion: true` with `version` creates flag-precedence rules, empty-graph asymmetries, two-pass scans over lazy `Iterable`s in `encodeTo`, and multi-`add` chunked state ambiguities, while `onVersion` on decoders has no runtime consumer and blocks `const` closure construction.
*   **Reason for Rejection**: Always formatting statements canonically while exposing a single `RdfVersionProfile? version` field on encoders (default `null`; callers wanting automatic headers pass `graph.minimumProfile` or `dataset.minimumProfile` in `O(1)`) keeps default output strictly W3C `c14n`-compliant with zero overlapping options.

### Alternative H: Reading `specs/rdf-tests-main` Directly at `dart test` Runtime

*   **Pros**: Avoids maintaining `tool/generate_w3c_codec_tests.dart` and checking generated test files into `packages/rdf_dart/test/`.
*   **Cons**: Fails on clean Git clones and CI runners because `/specs/` is excluded in [.gitignore](../../.gitignore), cannot read host files directly inside headless Chrome (`dart2js` / `dart2wasm`), and cannot parse W3C's Turtle `manifest.ttl` files dynamically at runtime without coupling N-Triples tests to Milestone 2's Turtle parser.
*   **Reason for Rejection**: Offline code generation produces hermetic, ASCII-escaped Dart test suites that execute identically across `vm`, `chrome:dart2js`, and `chrome:dart2wasm` without filesystem dependencies, while `.pubignore` excludes generated corpora from `pub.dev` archives.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Diagnostic vs. Canonical Escaping Conflict:** Reusing `rdf_dart` `0.1.0`'s Trojan-Source-escaped `toString()` helpers would violate W3C `c14n` rules that require native Unicode output for bidirectional controls and `U+FFFD`. *Mitigation:* Keep `lib/src/diagnostics.dart` dedicated to `toString()` and `FormatException` excerpts while isolating W3C Section 3 canonical serialization in `lib/src/codec/canonical_writer.dart`.
*   **Blank-Node Merge Collisions vs. W3C `c14n` Exact-Text Vectors:** Unconditionally renaming blank nodes to `_:b0` fails W3C `c14n` vector `triple-term-02` (`_:o1`), whereas emitting raw `BlankNode.debugLabel` strings without collision tracking merges distinct blank nodes in combined graphs. *Mitigation:* Default `preserveBlankNodeLabels` to `true` using a per-call claimed-label set that preserves the first valid `debugLabel` and assigns `_:b0`, `_:b1`, ... to unlabeled or colliding nodes in `O(1)` amortized time.
*   **V8 `SlicedString` Pinning and JS/Wasm Call-Stack Exhaustion:** Slicing small substrings from multi-megabyte buffers in Chrome/V8 retains the parent string in memory, and recursive parsing of nested `<<( ... )>>` triple terms overflows JS/Wasm call stacks. *Mitigation:* Detach slices via `String.fromCharCodes(input.codeUnits, start, end)` on JS when `input.length > 4096`, intern repeated predicate/datatype/graph-name IRIs and language tags in bounded maps, enforce `maxLineLength` before chunk concatenation, and parse/format `TripleTerm`s on an iterative heap stack.
*   **W3C RDF 1.2 Working Draft `VERSION` Directive At-Risk Status:** Both W3C RDF 1.2 N-Triples and N-Quads Working Drafts mark the in-band `VERSION` directive `class="atrisk"` pending CR implementation feedback. *Mitigation:* Default encoders omit `VERSION` (`version == null`), decoders treat `VERSION` as an optional non-semantic announcement per W3C §4.2, and `package:rdf_dart` ships at pre-1.0 version `0.2.0` so any upstream W3C adjustment prior to Recommendation can land cleanly before `1.0.0`.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Denial-of-Service Resilience:**
    *   **Stack-Safe `TripleTerm` Depth & Line-Length Caps:** Iterative heap-stack parsing and encoding handle `depth >= 15,000` `TripleTerm` chains in `O(1)` call-stack frames, while `maxTripleTermDepth` (`16,384` default, 1-indexed) and `maxLineLength` (`16 MiB` UTF-16 code units default, enforced prior to chunk concatenation) prevent stack exhaustion and unbounded single-line buffer growth on untrusted streams.
    *   **Per-Escape & Per-Line Scalar Validation:** `UCHAR` decoding rejects `0xD800..0xDFFF` and `> 0x10FFFF` at each escape site before buffer assembly (blocking paired surrogate escapes such as `\uD83D\uDE00`), and raw unpaired UTF-16 surrogates are rejected across every reassembled line, including comments.
    *   **Trojan-Source & Credential-Safe Error Excerpts:** Codec `FormatException`s keep `source == null` (never pinning multi-megabyte documents in exception logs), redact `//...@` authority userinfo across `[lineStart, lineEnd)` before clamping excerpts to `<= 120` code units on the failing line, and escape ASCII/C1 controls, unpaired surrogates, noncharacters, and all 12 `Bidi_Control` characters.
*   **Performance, Memory & Web Bundle Footprint:**
    *   **Single-Pass Cursor Lexing & Zero-Copy IRI Serialization:** All terminal scanners inspect UTF-16 code units via `codeUnitAt` without `RegExp` allocations, and canonical `<IRIREF>` serialization writes `<${iri.value}>` without re-scanning characters.
    *   **Bounded Parser Interning & `O(N + B)` Collection Scaling:** Per-decode intern pools (`<= 512` predicate/datatype/graph-name `IriTerm`s, `<= 256` `LanguageTag`s, `clear()` when full) bound auxiliary parser state to `O(1)` while total decoded `Graph`/`Dataset` memory scales linearly as `O(N + B)` in `N` unique statements and `B` distinct blank nodes (`bnodeLabels`), with JavaScript slice detachment preventing V8 parent-buffer retention.
    *   **Strict Tree-Shaking Isolation:** Neither [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) nor [isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart) imports `lib/src/codec/`, and [ntriples.dart](../../packages/rdf_dart/lib/ntriples.dart) never imports `dataset.dart` or `nquads_codec.dart`, verified under `dart compile js -O1`.
*   **Rollout & Backward Compatibility:**
    *   Bumps `package:rdf_dart` from `0.1.0` to `0.2.0` ([pubspec.yaml](../../packages/rdf_dart/pubspec.yaml) and [CHANGELOG.md](../../packages/rdf_dart/CHANGELOG.md)) as a purely additive minor pre-1.0 release with zero breaking changes to `package:rdf_dart/rdf_dart.dart` or `package:rdf_dart/isomorphism.dart`. Rolling back Milestone 1 requires only reverting the `0.2.0` commit without migrating any `0.1.0` data structures.

--------------------------------------------------------------------------------

## Additional Resources

*   [W3C RDF 1.2 N-Triples](https://www.w3.org/TR/rdf12-n-triples/) — Normative specification and grammar (local gitignored copies in `./specs/RDF 1.2 N-Triples.html` and `./specs/ntriples.bnf`).
*   [W3C RDF 1.2 N-Quads](https://www.w3.org/TR/rdf12-n-quads/) — Normative specification and grammar (local gitignored copies in `./specs/RDF 1.2 N-Quads.html` and `./specs/nquads.bnf`).
*   [W3C RDF 1.2 Turtle](https://www.w3.org/TR/rdf12-turtle/) and [W3C RDF 1.2 TriG](https://www.w3.org/TR/rdf12-trig/) — Downstream Milestone 2 specifications establishing the shared `lexical.dart` terminal boundary (local gitignored copies in `./specs/RDF 1.2 Turtle.html`, `./specs/turtle.bnf`, `./specs/RDF 1.2 TriG.html`, and `./specs/trig.bnf`).
*   [W3C RDF Test Suites (`w3c/rdf-tests`)](https://github.com/w3c/rdf-tests) — Official W3C RDF 1.1 and RDF 1.2 conformance suites (local gitignored copy in `./specs/rdf-tests-main/`).
*   [rdf_dart.md](./rdf_dart.md), [iri.md](./iri.md), and [xsd.md](./xsd.md) — Approved foundational workspace design documents.

--------------------------------------------------------------------------------

## Future Improvements

*   **Milestone 2 — Stateful `Turtle` and `TriG` Codecs (`package:rdf_dart/turtle.dart`, `package:rdf_dart/trig.dart`):** Prefix/base-aware parsers and serializers reusing `lib/src/codec/lexical.dart` and `char_classes.dart`, verified against W3C RDF 1.1 and 1.2 `Turtle` and `TriG` `syntax` and `eval` suites using Milestone 1's `ntriples`/`nquads` decoders and `isomorphism.dart` (and switching `tool/` manifest parsing to `turtle.decode`).
*   **Milestone 3 — RDF 1.1 & 1.2 Semantics and `RDF-C 1.0` Canonicalization:** Parameterized Simple, RDF, RDFS, and `D`-entailment reasoners verified against `rdf11/rdf-mt` and `rdf12/rdf-semantics`, plus a standalone W3C `RDF-C 1.0` dataset canonicalization entry point (`package:rdf_dart/canonicalization.dart`) passing SHA-256 `c14n0..c14nN` blank-node mappings into `canonical_writer.dart`.
*   **Out-of-Core Statement `StreamTransformer`s:** If multi-gigabyte out-of-core pipelines are needed later, expose `StreamTransformer<String, Triple>` and `StreamTransformer<String, Quad>` directly over `line_parser.dart`'s existing statement sink callback.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Implementation is organized into three sequential phases. Every phase ends with a CLI verification gate that leaves the workspace formatted, warning-free, and passing tests across all target runtimes. Per root [analysis_options.yaml](../../analysis_options.yaml), all non-private declarations in `lib/src/**/*.dart` must carry `///` dartdoc comments (`public_member_api_docs`), and all tests under `packages/rdf_dart/test/` must import internal modules via `package:rdf_dart/src/...` (`avoid_relative_lib_imports`). All `./...` paths below are relative to the workspace root (`/home/mark/Code/egm_rdf`).

### Target Files to Create/Modify

#### Phase 1: Character Tables, Unified Diagnostics, Stateless Terminal Scanners & Canonical Writer
*Phase 1 Checkpoint: `dart analyze --fatal-infos` (from `/home/mark/Code/egm_rdf`) and `dart test test/codec_lexical_and_c14n_test.dart -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`) exit `0`.*

##### 1. [`./packages/rdf_dart/lib/src/codec/char_classes.dart`](../../packages/rdf_dart/lib/src/codec/char_classes.dart) (Create)
*   **Type / Scope**: Internal Character Classification Module
*   **Rationale & Proposed Changes**: Provides allocation-free ASCII bitmask lookups and Unicode scalar predicates shared by Milestone 1 (`N-Triples`, `N-Quads`) and Milestone 2 (`Turtle`, `TriG`):
    *   `int hexDigitValue(int cu)` (`0-9`, `A-F`, `a-f` -> `0..15`, else `-1`).
    *   `bool isHorizontalWhitespace(int cu)` (`cu == 0x20 || cu == 0x09`).
    *   `bool isPnCharsBase(int cp)`, `bool isPnCharsU(int cp)`, `bool isPnChars(int cp)`, and `bool isValidBlankNodeLabel(String label)` (verifying `(PN_CHARS_U | [0-9]) ((PN_CHARS | '.')* PN_CHARS)?` on unprefixed `BlankNode.debugLabel` strings).
    *   `bool isDisallowedIriRefCodeUnit(int cu)` (`cu <= 0x20` or one of `` `` <>"{}|^`\ `` ``).
    *   `bool needsCanonicalStringUcharEscape(int cu)` (matching the exact 30 BMP code points `0x00..0x07`, `0x0B`, `0x0E..0x1F`, `0x7F`, `0xFFFE`, and `0xFFFF`).

##### 2. [`./packages/rdf_dart/lib/src/diagnostics.dart`](../../packages/rdf_dart/lib/src/diagnostics.dart) (Modify)
*   **Type / Scope**: Unified Core & Multi-Line Diagnostic Formatter
*   **Rationale & Proposed Changes**: Extends the existing diagnostic module with zero breaking changes to `0.1.0` callers:
    *   Updates `int findUnpairedSurrogateOffset(String input, [int start = 0, int? end])` to support slice bounds without substring allocation.
    *   Adds `FormatException buildLineFormatException(String message, String input, int lineStart, int lineEnd, {required int line, required int column, required int documentOffset, int? localFailureOffset})` returning `FormatException("$message (line $line, column $column, offset $documentOffset): \"$excerpt\"", null, documentOffset)` (omitting `: "$excerpt"` when `lineStart >= lineEnd`).
    *   Scans `input[lineStart..lineEnd)` *prior* to `120`-unit window clamping to redact any authority credentials from `//` up to `@` occurring before `/`, `?`, `#`, `>`, or `"` into `//***@` (handling unclosed `<https://user:pass@host`, spaces in userinfo, and clipped window edges), while reusing existing `Bidi_Control`/control/surrogate/noncharacter escaping.

##### 3. [`./packages/rdf_dart/lib/src/language_tag.dart`](../../packages/rdf_dart/lib/src/language_tag.dart) (Modify)
*   **Type / Scope**: Internal Zero-Throw Language-Tag Slice Entry Points
*   **Rationale & Proposed Changes**: Exposes two package-internal helpers wrapping existing `_validateLanguageTagSlice` and `LanguageTag._`:
    *   `int validateLanguageTagSlice(String input, int start, int end)` returning `-1` when valid or the exact UTF-16 failure index in `input` without allocating or throwing.
    *   `LanguageTag createValidatedLanguageTag(String detachedValue)` constructing `LanguageTag._(detachedValue)` directly from a pre-validated, JS-detached tag string.

##### 4. [`./packages/rdf_dart/lib/src/codec/lexical.dart`](../../packages/rdf_dart/lib/src/codec/lexical.dart) (Create)
*   **Type / Scope**: Internal Stateless Terminal Scanners & Role-Scoped Term Intern Pool
*   **Rationale & Proposed Changes**: Imports `package:xsd/xsd.dart` (`XsdIris`), `../diagnostics.dart`, `../language_tag.dart`, `../model.dart`, `../vocab/iris.dart` (`RdfIris`), `../vocab/rdf_vocab.dart` (`Rdf`), and `char_classes.dart` to provide `kMaxInternedIris = 512`, `kMaxInternedLanguageTags = 256`, `LineDiagnosticContext`, and format-neutral cursor scanners over `(String input, int pos, int lineEnd, LineDiagnosticContext ctx)`:
    *   `String detachSlice(String input, int start, int end)` (returning `String.fromCharCodes(input.codeUnits, start, end)` when `identical(1, 1.0) && input.length > 4096`, otherwise `input.substring(start, end)`) and `int skipHorizontalWhitespace(String input, int pos, int lineEnd)`.
    *   `int decodeEcharCodeUnit(int escapedCu)` and `({int codePoint, int nextPos}) readUcharCodePoint(String input, int backslashPos, int limitEnd, LineDiagnosticContext ctx)`: shared escape helpers validating `\uXXXX` and `\UXXXXXXXX` hex digits and rejecting `0xD800..0xDFFF` and `> 0x10FFFF` at each escape site.
    *   `({IriTerm term, int nextPos}) scanIriTerm(String input, int pos, int lineEnd, CodecTermPool pool, LineDiagnosticContext ctx, {required bool intern})` (plus raw `({int iriStart, int iriEnd, String? unescaped, int nextPos}) scanIriRefRaw(...)` for Milestone 2 `@base` resolution): rejects raw disallowed `<IRIREF>` code units and `ECHAR` escapes; fast-paths `xsd:string`, `xsd:integer`, `rdf:type`, `rdf:langString`, and `rdf:dirLangString` on unescaped slices; detaches novel strings before `IriTerm.parse`; and catches `IriTerm.parse` `FormatException`s, lazily rescanning `[iriStart, iriEnd)` on escaped inputs to map `e.offset` back to exact source `(line, column, documentOffset)`.
    *   `({String label, int nextPos}) scanBlankNodeLabel(String input, int pos, int lineEnd, LineDiagnosticContext ctx)`: verifies `_:` at `pos..pos+2` and `PN_CHARS_U | [0-9]` at `pos + 2`, scans `(PN_CHARS | '.')*`, trims trailing `.` (`0x2E`) back to `>= pos + 3`, and returns the detached label *without* the leading `_:` prefix.
    *   `({String value, int nextPos}) scanDoubleQuotedString(String input, int pos, int lineEnd, LineDiagnosticContext ctx)`: single-line `"..."` scanner fast-pathing unescaped slices via `detachSlice` and decoding all 8 input `ECHAR`s + `UCHAR`s via `StringBuffer` when `\` is present.
    *   `({Literal literal, int nextPos}) scanLiteral(String input, int pos, int lineEnd, CodecTermPool pool, LineDiagnosticContext ctx)` and `({LanguageTag language, BaseDirection? baseDirection, int nextPos}) scanLangDir(String input, int pos, int lineEnd, CodecTermPool pool, LineDiagnosticContext ctx)`: scans `"..."` followed after optional horizontal whitespace by `^^<IRIREF>` (rejecting bare `kRdfLangStringIri` and `kRdfDirLangStringIri` via `LineDiagnosticContext.fail` at the datatype `<IRIREF>` start offset before calling `Literal.string` or `Literal.typed`), `@LANG_DIR` via `scanLangDir` (scanning `[a-zA-Z0-9-]+`, requiring `[A-Za-z]` at tag start, splitting on the first `--` when present, validating `[dirStart, dirEnd)` via `[A-Za-z]+` and `BaseDirection.tryParse`, and validating `[tagStart, tagEnd)` via `validateLanguageTagSlice` + `pool.internValidatedLanguageTag`), or untyped `Literal.string`.
    *   `final class CodecTermPool`: per-session cache exposing `iriCount`, `languageTagCount`, `lookupIri`, `storeIri` (`Map<String, IriTerm>`, `clear()` when `length >= kMaxInternedIris`, used only when `intern == true` on predicate, datatype, and graph-name slots), and `internValidatedLanguageTag` (`Map<String, LanguageTag>`, `clear()` when `length >= kMaxInternedLanguageTags`, keyed by exact case-preserving tag slice).

##### 5. [`./packages/rdf_dart/lib/src/codec/canonical_writer.dart`](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart) (Create)
*   **Type / Scope**: Internal W3C Section 3 Canonical Serializer & `RDF-C 1.0` Seam
*   **Rationale & Proposed Changes**: Imports `package:xsd/xsd.dart` (`XsdIris`), `../graph.dart` (`RdfVersionProfile`), `../model.dart`, and `char_classes.dart`:
    *   Defines `kEncoderChunkFlushThreshold = 32768`, `typedef BlankNodeLabelResolver = String Function(BlankNode node)`, and `final class BlankNodeLabeler` (`preserveLabels`, `Map<BlankNode, String> _assigned`, `Set<String> _used`, `int _nextId = 0`, `String resolve(BlankNode node)`).
    *   Implements `void writeVersionDirective(StringSink out, RdfVersionProfile version)` (`VERSION "${version.label}"\n`).
    *   Implements `void writeCanonicalTriple(StringSink out, Triple triple, BlankNodeLabelResolver resolveBNode)` and `void writeCanonicalQuad(StringSink out, Quad quad, BlankNodeLabelResolver resolveBNode)` visiting `subject`, then `object` (iteratively unwrapping nested `TripleTerm`s outer-to-inner in `O(1)` call-stack space as `<<( <s> <p> <o> )>>`), then `quad.graphName`, followed by ` .\n`.
    *   Implements `void writeCanonicalLiteral(StringSink out, Literal literal)` and `void writeCanonicalQuotedString(StringSink out, String lexicalForm)` writing canonical `STRING_LITERAL_QUOTE` (7 `ECHAR`s excluding `'`, 30 BMP `\uXXXX` escapes with uppercase hex, native Unicode for `U+FFFD`, `Bidi_Control`, and `0x10000..0x10FFFF`), omitted `^^xsd:string`, and lowercase `@${language.toLowerCase()}` / `--${baseDirection.value}`.
    *   Implements `final class BatchingStringSink implements StringSink` (`threshold = kEncoderChunkFlushThreshold`, `flush()`, `close()`) wrapping a `Sink<String>` with a `32768`-code-unit `StringBuffer` flush threshold shared by `NTriplesEncoder.startChunkedConversion` and `NQuadsEncoder.startChunkedConversion`.

##### 6. [`./packages/rdf_dart/test/codec_lexical_and_c14n_test.dart`](../../packages/rdf_dart/test/codec_lexical_and_c14n_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Unit Test Suite (Mid-Term Exam)
*   **Rationale & Proposed Changes**: Imports `package:rdf_dart/src/...` to test `char_classes.dart`, `diagnostics.dart`, `language_tag.dart`, `lexical.dart`, and `canonical_writer.dart` across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`—covering all 30 BMP `c14n` `\uXXXX` escapes, native `U+FFFD`/`Bidi_Control`/`U+10FFFD` retention, paired surrogate escape rejection (`\uD83D\uDE00`), `\'` input unescaping vs. raw `'` output, `BLANK_NODE_LABEL` trailing-dot trim (`_:o.` vs. invalid `_:.`), `<IRIREF>` `ECHAR` rejection, post-unescape `<\u0020>` rejection and lazy `UCHAR` error-offset mapping, unclosed `<https://user:secret@host` credential masking, `LANG_DIR` multi-`--` (`@en--ltr--rtl`) rejection, `CodecTermPool` `512`/`256` clear boundaries, JS `detachSlice` behavior, and `BlankNodeLabeler` left-to-right collision fallback.

#### Phase 2: `ntriples.dart` & `nquads.dart` Codecs, Chunked Conversion & Bundle Isolation
*Phase 2 Checkpoint: `dart analyze --fatal-infos` (from `/home/mark/Code/egm_rdf`), `dart doc --dry-run` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`), and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`) exit `0`.*

##### 7. [`./packages/rdf_dart/lib/src/codec/line_parser.dart`](../../packages/rdf_dart/lib/src/codec/line_parser.dart) (Create)
*   **Type / Scope**: Internal Shared Line-Statement Parser & Chunked Line Buffer
*   **Rationale & Proposed Changes**: Implements runtime `validateDecoderBounds` alongside N-Triples (`allowGraphLabel: false`) and N-Quads (`allowGraphLabel: true`) document (`parseDocumentLines`) and chunked line parsing without importing `dataset.dart`, emitting parsed tuples to `typedef StatementSink = void Function(RdfSubject subject, IriTerm predicate, RdfTerm object, RdfSubject? graphName)`:
    *   Frames lines by `\r`, `\n`, `\r\n`, or EOF (enforcing `maxLineLength` before buffer concatenation) and passes each reassembled `[lineStart, lineEnd)` slice to `parseAssembledLine`, which runs `findUnpairedSurrogateOffset(input, lineStart, lineEnd)` before `#` comment stripping, enforces `0x20`/`0x09`-only horizontal whitespace, and parses case-sensitive `'VERSION' "..."` directives.
    *   Parses nested `<<( s p o )>>` `TripleTerm`s iteratively via an explicit heap `List` stack checking `stack.length >= maxTripleTermDepth` before pushing (1-indexed depth; `0` rejects all `TripleTerm`s), and delegates unexpected tokens on the cold path to a diagnostic helper naming `<<(` position violations or unsupported `@prefix`, `PREFIX`, `@base`, `BASE`, `@version`, lowercase `version`, `'...'`, `"""`, `'''`, `<<` reifiers, `{| ... |}`, `[...]`, `(...)`, `;`, `,`, and bare numeric/boolean tokens.
    *   Provides `LineBufferingStringSink extends StringConversionSinkBase` tracking `bool _lastWasCr`, `int _lineNumber = 1`, `int _lineStartOffset = 0`, `bool _closed = false`, per-stream `Map<String, BlankNode> _bnodeLabels`, and `CodecTermPool _pool`: `addSlice(str, start, end, isLast)` processes `[start, end)` and calls `close()` when `isLast` is `true`, and `close()` idempotently flushes/parses any remaining non-EOL fragment before emitting the target collection once and closing the output sink.

##### 8. [`./packages/rdf_dart/lib/src/codec/ntriples_codec.dart`](../../packages/rdf_dart/lib/src/codec/ntriples_codec.dart) (Create)
*   **Type / Scope**: Internal N-Triples `Codec<Graph, String>` Implementation
*   **Rationale & Proposed Changes**: Imports `dart:convert`, `../graph.dart`, `../model.dart`, `canonical_writer.dart`, and `line_parser.dart` (never `dataset.dart`). Implements `ntriples`, `NTriplesCodec`, `NTriplesEncoder` (`convert`, `encodeTo`, single-conversion `32 KB`-batched `startChunkedConversion` throwing `StateError` on repeated `add` or `add` after `close()`), and `NTriplesDecoder` (`convert` delegating to `decodeInto`, `decodeInto`, `startChunkedConversion`, plus runtime `RangeError` checks when `maxTripleTermDepth < 0` or `maxLineLength <= 0`).

##### 9. [`./packages/rdf_dart/lib/src/codec/nquads_codec.dart`](../../packages/rdf_dart/lib/src/codec/nquads_codec.dart) (Create)
*   **Type / Scope**: Internal N-Quads `Codec<Dataset, String>` Implementation
*   **Rationale & Proposed Changes**: Imports `dart:convert`, `../dataset.dart`, `../graph.dart`, `../model.dart`, `canonical_writer.dart`, and `line_parser.dart`. Implements `nquads`, `NQuadsCodec`, `NQuadsEncoder` (`convert`, `encodeTo`, single-conversion `32 KB`-batched `startChunkedConversion`), and `NQuadsDecoder` (`convert` delegating to `decodeInto`, `decodeInto`, `startChunkedConversion`, plus runtime `RangeError` checks).

##### 10. [`./packages/rdf_dart/lib/ntriples.dart`](../../packages/rdf_dart/lib/ntriples.dart) (Create)
*   **Type / Scope**: Public N-Triples Codec Barrel (`package:rdf_dart/ntriples.dart`)
*   **Rationale & Proposed Changes**: Pure barrel (`library;` + `export 'src/codec/ntriples_codec.dart' show NTriplesCodec, NTriplesDecoder, NTriplesEncoder, ntriples;`) using code spans for unimported sibling entry points so `dart doc --dry-run` exits `0`.

##### 11. [`./packages/rdf_dart/lib/nquads.dart`](../../packages/rdf_dart/lib/nquads.dart) (Create)
*   **Type / Scope**: Public N-Quads Codec Barrel (`package:rdf_dart/nquads.dart`)
*   **Rationale & Proposed Changes**: Pure barrel (`library;` + `export 'src/codec/nquads_codec.dart' show NQuadsCodec, NQuadsDecoder, NQuadsEncoder, nquads;`) with library-level API documentation.

##### 12. [`./packages/rdf_dart/lib/src/model/blank_node.dart`](../../packages/rdf_dart/lib/src/model/blank_node.dart) (Modify)
*   **Type / Scope**: Blank-Node Model Documentation
*   **Rationale & Proposed Changes**: Updates `BlankNode.debugLabel` dartdoc to note that in addition to debug `toString()` output, serializers such as `` `package:rdf_dart/ntriples.dart` `` and `` `package:rdf_dart/nquads.dart` `` preserve valid unclaimed `debugLabel` values by default while `==` and `hashCode` remain strictly object-identity-based (zero runtime behavior change).

##### 13. [`./packages/rdf_dart/lib/src/model/statement.dart`](../../packages/rdf_dart/lib/src/model/statement.dart) (Modify)
*   **Type / Scope**: Core Statement Model Documentation
*   **Rationale & Proposed Changes**: Updates dartdoc on `Triple.toString()` and `Quad.toString()` to note that `toString()` applies Trojan-Source diagnostic escaping and isolate-global blank-node IDs, pointing callers to `` `package:rdf_dart/ntriples.dart` `` and `` `package:rdf_dart/nquads.dart` `` for W3C-compliant wire serialization (zero runtime behavior change).

##### 14. [`./packages/rdf_dart/lib/src/graph.dart`](../../packages/rdf_dart/lib/src/graph.dart) (Modify)
*   **Type / Scope**: Graph Interface Documentation
*   **Rationale & Proposed Changes**: Updates dartdoc on `Graph` and `RdfVersionProfile` to cross-reference `` `package:rdf_dart/ntriples.dart` `` for parsing and serializing graphs (zero runtime behavior change).

##### 15. [`./packages/rdf_dart/lib/src/dataset.dart`](../../packages/rdf_dart/lib/src/dataset.dart) (Modify)
*   **Type / Scope**: Dataset Interface Documentation
*   **Rationale & Proposed Changes**: Updates dartdoc on `Dataset` to cross-reference `` `package:rdf_dart/nquads.dart` `` for parsing and serializing datasets (zero runtime behavior change).

##### 16. [`./packages/rdf_dart/test/ntriples_and_nquads_codec_test.dart`](../../packages/rdf_dart/test/ntriples_and_nquads_codec_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Codec Integration & Streaming Test Suite
*   **Rationale & Proposed Changes**: Verifies `ntriples` and `nquads` synchronous and chunked conversions across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`:
    *   Empty vs. non-empty outputs, `version: null` vs. `version: graph.minimumProfile` (including empty-graph `VERSION` header emission), `preserveBlankNodeLabels: true` vs. `false`, merged-graph `BlankNode('o1')` collision disambiguation, and cross-call blank-node isolation vs. intra-document sharing across `defaultGraph`/`namedGraph`/`TripleTerm`.
    *   `decodeInto` (including `UnmodifiableGraphView` `UnsupportedError` and mid-document error partial retention), `encodeTo`, and single-conversion `Encoder.startChunkedConversion` (`32 KB` batching + `StateError` on second `add`).
    *   1-byte and 2-byte UTF-8 chunked `utf8.decoder.fuse(...)` and `StringConversionSink` streaming across `\r\n`, UTF-16 surrogate pairs, `\UXXXXXXXX` escapes, and trailing non-EOL lines.
    *   `depth = 15,000` iterative `TripleTerm` round-trips, `maxTripleTermDepth == 0` rejection, `maxLineLength` pre-append bounds, non-`const` `RangeError` checks, and `line:column` + `//***@` error diagnostics across all malformed term and foreign-syntax cases.

##### 17. [`./packages/rdf_dart/test/tree_shaking_smoke_test.dart`](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart) (Modify)
*   **Type / Scope**: VM `dart2js` Bundle-Isolation Smoke Test
*   **Rationale & Proposed Changes**: Adds negative assertions to the existing `rdf_dart.dart` compile check proving `NTriplesCodec` and `NQuadsCodec` are absent, and adds a second `dart compile js -O1` test instantiating a runtime non-`const` `NTriplesCodec(encoder: NTriplesEncoder(preserveBlankNodeLabels: DateTime.now().millisecondsSinceEpoch >= 0))` to verify `NTriplesCodec` is retained while `InMemoryDataset`, `UnmodifiableDatasetView`, `NQuadsCodec`, `IsomorphismComplexityException`, and `XsdFloatDatatype` are absent.

#### Phase 3: Offline W3C Conformance Test Generator, 304-Vector Suite, Packaging & Docs
*Phase 3 Checkpoint: Full Verification Plan below passes with zero warnings or errors.*

##### 18. [`./packages/rdf_dart/tool/generate_w3c_codec_tests.dart`](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart) (Create)
*   **Type / Scope**: Standalone Offline W3C Test Code Generator CLI
*   **Rationale & Proposed Changes**: Zero-dependency CLI resolving `../../../specs/rdf-tests-main/` via `File.fromUri(Platform.script)` and parsing all 6 W3C manifests via an isolated Turtle manifest reader (tracking `<...>`, `"..."`, `'...'`, `"""..."""`, and `'''...'''` with `\"`/`\'`/`\\` escapes before `#` stripping, mapping `a` to `rdf:type`, skipping `[...]` header blocks, and matching `<#id>`, `trs:id`, and `:id` subjects). Asserts exact active entry counts (`70 + 34 + 41 = 145` N-Triples; `87 + 31 + 41 = 159` N-Quads; `304` total), decodes `.nt`/`.nq` bytes via `utf8.decode(bytes, allowMalformed: false)`, emits single-line ASCII/Unicode-escaped Dart test files with an inline W3C 3-Clause BSD license header, formats output via `Process.runSync(Platform.resolvedExecutable, ['format', ...])`, and enforces `--check` vs. write-mode exit codes (`0` when `--check` skips missing `specs/`; `1` when write mode lacks `specs/` or `--check` detects drift).

##### 19. [`./packages/rdf_dart/test/w3c_ntriples_test.dart`](../../packages/rdf_dart/test/w3c_ntriples_test.dart) (Create — Generated)
*   **Type / Scope**: Generated Multi-Runtime W3C N-Triples Conformance Suite
*   **Rationale & Proposed Changes**: Checked-in generated test suite running all `145` official W3C RDF 1.1 (`70`) and RDF 1.2 (`34` `syntax` + `41` `c14n`) N-Triples vectors (asserting exact string equality on all `41` `c14n` tests including `triple-term-02`) across `vm`, `chrome:dart2js`, and `chrome:dart2wasm` with zero filesystem access.

##### 20. [`./packages/rdf_dart/test/w3c_nquads_test.dart`](../../packages/rdf_dart/test/w3c_nquads_test.dart) (Create — Generated)
*   **Type / Scope**: Generated Multi-Runtime W3C N-Quads Conformance Suite
*   **Rationale & Proposed Changes**: Checked-in generated test suite running all `159` official W3C RDF 1.1 (`87`) and RDF 1.2 (`31` `syntax` + `41` `c14n`) N-Quads vectors (asserting exact string equality on all `41` `c14n` tests including `triple-term-02`) across `vm`, `chrome:dart2js`, and `chrome:dart2wasm` with zero filesystem access.

##### 21. [`./packages/rdf_dart/.pubignore`](../../packages/rdf_dart/.pubignore) (Create)
*   **Type / Scope**: Pub Package Archive Exclusion Rules
*   **Rationale & Proposed Changes**: Because `.pubignore` overrides root `.gitignore` for `dart pub` inside `packages/rdf_dart/`, lists `.dart_tool/`, `build/`, `coverage/`, `doc/`, `pubspec.lock`, `.idea/`, `.vscode/`, `*.iml`, `.DS_Store`, `tool/`, `test/w3c_ntriples_test.dart`, and `test/w3c_nquads_test.dart` so published `pub.dev` archives stay compact and clean while Git CI executes the full 304-vector suite.

##### 22. [`./packages/rdf_dart/pubspec.yaml`](../../packages/rdf_dart/pubspec.yaml) (Modify)
*   **Type / Scope**: Package Manifest (`package:rdf_dart`)
*   **Rationale & Proposed Changes**: Updates `version` from `0.1.0` to `0.2.0` and updates `description` to include tree-shakeable W3C RDF 1.2 N-Triples and N-Quads codecs (retaining the existing 5 `topics` entries to stay within `pub.dev`'s 5-topic limit).

##### 23. [`./packages/rdf_dart/CHANGELOG.md`](../../packages/rdf_dart/CHANGELOG.md) (Modify)
*   **Type / Scope**: Package Release Notes
*   **Rationale & Proposed Changes**: Prepends the `## 0.2.0` release entry summarizing `package:rdf_dart/ntriples.dart`, `package:rdf_dart/nquads.dart`, W3C Canonical N-Triples/N-Quads (`c14n`) output with collision-safe blank-node preservation, chunked stream conversion, `decodeInto` / `encodeTo`, `line:column` + `//userinfo@`-redacted diagnostics, and 304-vector W3C RDF 1.1/1.2 conformance (`82` `c14n` vectors).

##### 24. [`./packages/rdf_dart/example/rdf_dart_example.dart`](../../packages/rdf_dart/example/rdf_dart_example.dart) (Modify)
*   **Type / Scope**: Runnable Package Example
*   **Rationale & Proposed Changes**: Demonstrates encoding and decoding `Graph` and `Dataset` instances with `package:rdf_dart/ntriples.dart` and `package:rdf_dart/nquads.dart` alongside `findDatasetIsomorphism`.

##### 25. [`./packages/rdf_dart/README.md`](../../packages/rdf_dart/README.md) (Modify)
*   **Type / Scope**: Package Documentation (`package:rdf_dart`)
*   **Rationale & Proposed Changes**: Adds usage examples for `ntriples` and `nquads` (including streaming `utf8.decoder.fuse(nquads.decoder)` / `nquads.fuse(utf8).decoder` and `decodeInto`), clarifies the distinction between Canonical N-Triples/N-Quads (`c14n`), diagnostic `toString()`, blank-node isomorphism, and `RDF-C 1.0`, and updates the tree-shaking documentation.

##### 26. [`./README.md`](../../README.md) (Modify)
*   **Type / Scope**: Workspace Root Documentation
*   **Rationale & Proposed Changes**: Updates `package:rdf_dart`'s summary in the workspace packages table to reflect N-Triples and N-Quads codecs (`0.2.0`) and registers [`docs/designs/rdf_dart_ntriples_nquads.md`](./rdf_dart_ntriples_nquads.md) under `## Design Documents`.

### Verification Plan

*   **Dependency Resolution & Codegen Drift Check**:
    *   `dart pub get` (from `/home/mark/Code/egm_rdf`)
    *   `dart run tool/generate_w3c_codec_tests.dart --check` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`; verifies zero drift when `./specs/rdf-tests-main` is present and exits `0` with a `stderr` skip notice when absent)
*   **Formatting, Static Analysis & Documentation Validation**:
    *   `dart format --output=none --set-exit-if-changed .` (from `/home/mark/Code/egm_rdf`)
    *   `dart analyze --fatal-infos` (from `/home/mark/Code/egm_rdf`)
    *   `dart doc --dry-run` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`)
*   **Multi-Runtime Unit, Conformance & Tree-Shaking Tests**:
    *   `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`, verifying all unit, streaming, `15,000`-depth `TripleTerm`, `dart2js -O1` tree-shaking, and 304 W3C conformance tests)
*   **Test Coverage & Archive Readiness**:
    *   `dart test --branch-coverage --coverage-path=coverage/lcov.info` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`), verifying `LH / LF >= 0.95` and `BRH / BRF >= 0.95` across `SF:lib/ntriples.dart`, `SF:lib/nquads.dart`, and `SF:lib/src/codec/*.dart` (`dart pub publish --dry-run` is deferred until workspace dependencies `package:iri` `1.0.0` and `package:xsd` `1.0.0` are published to `pub.dev`)

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
