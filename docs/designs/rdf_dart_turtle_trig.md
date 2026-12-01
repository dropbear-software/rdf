# Tree-Shakeable W3C RDF 1.2 Turtle and TriG Codecs (`package:rdf_dart`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-18

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies **Milestone 2** (`package:rdf_dart` `0.3.0`). Subsequent milestones extended `packages/rdf_dart` to `0.4.0` ([rdf_dart_reasoner.md](./rdf_dart_reasoner.md) and [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md): `xsd: ^1.1.0`, [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart), `formatDiagnosticExcerpt` in [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), and shared [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart) extracted from [generate_w3c_codec_tests.dart](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart)) and `0.5.0` ([rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md): [canonicalization.dart](../../packages/rdf_dart/lib/canonicalization.dart), `crypto: ^3.0.0`, and seven generated W3C test exclusions in [.pubignore](../../packages/rdf_dart/.pubignore); plus [sparql_gsp.md](./sparql_gsp.md) and [sparql_protocol.md](./sparql_protocol.md): `%2F%2F***%40` percent-encoded authority redaction, `<= 0x20` / SPARQL delimiter termination in [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), and public export of `formatDiagnosticExcerpt`, `findUnpairedSurrogateOffset`, and `writeNTriplesString` from [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart)).

The World Wide Web Consortium (W3C) Resource Description Framework (RDF) represents linked information as directed graphs of three-part statements called **triples**. Each triple pairs a **subject** (the resource being described), a **predicate** (the property or relationship), and an **object** (another resource, a typed or language-tagged value, or, in RDF 1.2, a quoted **triple term** `<<( s p o )>>`), while **datasets** group one default graph plus zero or more named graphs into four-part **quads**. Milestone 1 of `package:rdf_dart` (`0.2.0`, [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)) added line-oriented N-Triples and N-Quads codecs for flat machine-to-machine dumps. By contrast, human-authored RDF files, W3C test manifests (`manifest.ttl`), and formal Web Ontology Language (OWL) ontologies exported by tools such as Protégé use two compact, stateful W3C RDF 1.2 text formats:

*   **Turtle** ([W3C RDF 1.2 Turtle](https://www.w3.org/TR/rdf12-turtle/); local workspace copies `specs/RDF 1.2 Turtle.html` and `specs/turtle.bnf`): encodes a single RDF graph using namespace prefix declarations (`@prefix` / `PREFIX`), chained base Internationalized Resource Identifier (IRI, RFC 3987) directives (`@base` / `BASE`) for resolving relative `<IRI>` references, and RDF version announcements (`@version` / `VERSION`). Statement shorthands include predicate and object lists (`;` and `,`), `a` for `rdf:type`, unquoted numeric and boolean literals (`42`, `3.14`, `1e5`, `true`), single- and triple-quoted multi-line strings (`'...'`, `'''...'''`, `"""..."""`), directional language tags (`"..."@ar--rtl`), anonymous **blank nodes** (`[]` and `[ :p :o ]` property lists), and ordered RDF collections (`( :a :b )` expanding to `rdf:first` / `rdf:rest` / `rdf:nil` chains). RDF 1.2 adds quoted triple terms (`<<( s p o )>>`), **reified triples** (`<< s p o ~ r >>`, evaluating to a reifier IRI or blank node `r` and emitting `(r, rdf:reifies, <<( s p o )>>)` without asserting `(s, p, o)`), and **annotations** (`~ r` and `{| p o |}`, attaching metadata to an asserted triple via `rdf:reifies`).
*   **TriG** ([W3C RDF 1.2 TriG](https://www.w3.org/TR/rdf12-trig/); local workspace copies `specs/RDF 1.2 TriG.html` and `specs/trig.bnf`): extends Turtle with brace-delimited graph blocks (`{ ... }` for the default graph, and `<g> { ... }`, `_:b { ... }`, `[] { ... }`, or `GRAPH <g> { ... }` for named graphs) to represent an RDF dataset.

This document specifies **Milestone 2** (`package:rdf_dart` `0.3.0`) of `package:rdf_dart`'s roadmap (following `0.1.0` core data model and blank-node **isomorphism**—testing structural equivalence across anonymous blank nodes—in [rdf_dart.md](./rdf_dart.md) and `0.2.0` N-Triples/N-Quads in [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), and preceding **Milestone 3** for RDF 1.1 and 1.2 Semantics entailment reasoners). It adds two standalone `dart:convert` codec entry points—`package:rdf_dart/turtle.dart` (`Codec<Graph, String>`) and `package:rdf_dart/trig.dart` (`Codec<Dataset, String>`)—isolated for compiler dead-code elimination (*tree-shaking*), backed by one shared heap-stack parser for W3C RDF 1.1 and 1.2 ingestion and minimal whole-collection encoders that preserve indexed `Graph` and `Dataset` signatures for future pretty-printing.

### Impact, Cost, and Timeline

*   **Who Cares and What Difference It Makes (Impact):** Dart and Flutter applications across the Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`) gain spec-conformant ingestion of Protégé OWL ontologies, hand-authored `.ttl` and `.trig` configurations, and W3C RDF 1.2 reified knowledge graphs. Within the `egm_rdf` workspace, `package:rdf_dart/turtle.dart` also replaces Milestone 1's ~400-line bootstrap manifest scanner in [generate_w3c_codec_tests.dart](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart) and unblocks reading W3C `manifest.ttl` files in Milestone 3's entailment test suites.
*   **Risks and Payoffs:** The primary engineering risks are call-stack exhaustion on deeply nested `[ ... ]` / `( ... )` / `<< ... >>` / `{| ... |}` inputs, heap exhaustion on namespace prefix or base-IRI expansion (`@prefix` / `@base` amplification), lexical ambiguities between numbers, keywords, prefixes, and statement-ending periods, and accidental normalization of schemed `<IRI>` dot segments when a base IRI is active. Mitigating these via an explicit heap-allocated state stack, per-IRI and cumulative session IRI quotas, maximal-munch `PN_PREFIX` tokenization, and relative-only IRI resolution yields 100% conformance across all `843` official W3C RDF 1.1 and 1.2 Turtle and TriG tests on all three Dart runtimes.
*   **Resource and Bundle Cost:** No new third-party runtime dependencies (retaining only workspace `package:iri` in [iri.md](./iri.md) and `package:xsd` in [xsd.md](./xsd.md)), no bundled lookup-table assets, and `0 KB` added to compiled web/Wasm bundles importing `package:rdf_dart/rdf_dart.dart` or `package:rdf_dart/ntriples.dart` (while `package:rdf_dart/turtle.dart` also tree-shakes out `Dataset`, other codecs, isomorphism, and `package:xsd` value codecs—verified via sentinel `XsdFloatDatatype`, which confirms syntactic numeric parsing never pulls in XSD value-space converters). Pre-generated W3C conformance suites are excluded from published `pub.dev` archives via [.pubignore](../../packages/rdf_dart/.pubignore).
*   **Timeline and Phased Delivery:** Estimated at **~4–5 engineering days** for a single engineer, split into three buildable phases:
    *   **Phase 1 (~1.5 days):** Root window-bounded diagnostic redaction, multi-line quote/number/`PrefixedName`/base-aware IRI lexical extensions, shared encoder sink helpers, and the shared heap-stack Turtle/TriG parser engine with unit tests.
    *   **Phase 2 (~1.5 days):** `turtle.dart` and `trig.dart` `Codec`/`Encoder`/`Decoder` entry points, bounded whole-document `startChunkedConversion` sinks, minimal whole-collection encoders, dartdoc updates, and `dart2js` tree-shaking verification.
    *   **Phase 3 (~1.5 days):** Self-hosted `manifest.ttl` test generator in [generate_w3c_codec_tests.dart](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart), verification of all `843` W3C RDF 1.1 and 1.2 Turtle (`422`) and TriG (`421`) test cases plus `346` round-trip isomorphism checks across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`, and `0.3.0` package documentation.

## The Problem

Existing Dart RDF libraries on `pub.dev` (`package:rdf`, `package:rdflib`, `package:locorda_rdf_core`) and `package:rdf_dart` `0.2.0`'s line-oriented codecs leave five gaps blocking Turtle and TriG support:

1.  **No W3C RDF 1.2 Turtle or TriG Parser in the Dart Ecosystem:**
    Third-party `pub.dev` packages support only RDF 1.1 subsets—failing on RDF 1.2 `@version` / `VERSION` directives, directional language tags (`@ar--rtl`), quoted `TripleTerm`s (`<<( s p o )>>`), reified triple syntax (`<< s p o ~ r >>`), and annotation blocks (`{| p o |}`), while normalizing IRIs through `dart:core` `Uri`. Meanwhile, `package:rdf_dart` `0.2.0` supports only N-Triples and N-Quads, preventing applications from loading Protégé OWL ontologies, human-authored `.ttl`/`.trig` files, or W3C test manifests (`manifest.ttl`).
2.  **External Retrieval Base IRIs, Lossy Prefix Context, and Schemed `<IRI>` Normalization Hazards:**
    Turtle and TriG documents frequently omit an in-file `@base` directive and rely on the file or HTTP retrieval URL to resolve relative references such as `<> rdf:type owl:Ontology` in Protégé or `@prefix : <#> .` in W3C evaluation suites ([turtle-subm-01.ttl](https://github.com/w3c/rdf-tests/blob/main/rdf/rdf11/rdf-turtle/turtle-subm-01.ttl); local `specs/rdf-tests-main/rdf/rdf11/rdf-turtle/turtle-subm-01.ttl`), while `Graph` and `Dataset` intentionally omit prefix and base fields to preserve set-theoretic purity across graph merges. Additionally, `package:iri`'s `base.resolveString(...)` executes RFC 3986 §5.2.2 dot-segment removal even on already-schemed IRIs (`<http://example.org/a/../b>` becomes `<http://example.org/b>`), whereas W3C Turtle §6.3 forbids path normalization on non-relative IRIs—causing round-trip isomorphism failures if schemed `<IRI>`s are passed through `resolveString` whenever a base IRI is active.
3.  **Call-Stack Exhaustion, Prefix-Expansion Heap Exhaustion, and `dart:convert` Stream-Fusion Hazards:**
    *   Mutually recursive `[ ... ]`, `( ... )`, `<< ... >>`, `<<( ... )>>`, and `{| ... |}` productions overflow JavaScript and WebAssembly call stacks (`StackOverflowError` around `3,000–10,000` frames) under recursive-descent parsing, while counting flat list elements toward nesting depth would falsely reject multi-thousand-item Protégé `owl:oneOf ( ... )` lists.
    *   Unlike N-Triples (where output term size is bounded by input line size), a `~630 KB` Turtle file declaring a `32,750`-code-unit `@prefix p: <...>` (or `@base`) and `100,000` short `,p:x0`..`,p:x99999` (or `<0>`..`<99999>`) tokens expands into `>6 GB` of distinct concatenated UTF-16 IRI strings in heap memory unless both individual and cumulative expanded IRI lengths are bounded.
    *   Leaving `Converter.startChunkedConversion` unimplemented breaks idiomatic `utf8.decoder.fuse(turtle.decoder)` file and HTTP stream pipelines with `UnsupportedError`, whereas buffering chunks without a document-length ceiling exposes callers to unbounded pre-parse memory growth.
4.  **Absence of a Canonical Output Form and Future Pretty-Printing Lock-In:**
    W3C defines no canonical layout rules or serializer conformance tests for Turtle or TriG, and while Canonical N-Triples is valid Turtle, Canonical N-Quads is syntactically invalid TriG (`trig-turtle-bad-02` in `specs/rdf-tests-main/rdf/rdf11/rdf-trig/manifest.ttl`) because TriG requires `<g> { ... }` or `_:b { ... }` blocks for named graphs. Furthermore, typing encoder helpers over unindexed `Iterable<Triple>` or `Iterable<Quad>` sequences (as done for stateless N-Triples/N-Quads) would prevent future Turtle/TriG pretty-printers from using indexed `Graph` and `Dataset` queries to fold `[ ... ]` blank nodes, reconstruct `( ... )` lists, and group subjects without hidden collection copies.
5.  **Multi-Line Lexical Assumptions, Minified-Line Diagnostic Cost, and Hermetic W3C Manifest Bootstrapping:**
    Milestone 1's shared helpers in [lexical.dart](../../packages/rdf_dart/lib/src/codec/lexical.dart) and [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) assume pre-sliced single lines: `scanDoubleQuotedString` relies on callers pre-stripping `\r`/`\n` (which would accept illegal raw newlines inside short `"..."` strings on whole-document buffers), and excerpt formatting in `diagnostics.dart` scans the entire `[lineStart..lineEnd)` span for `//userinfo@` credentials without stopping on single quotes `'` or `\r`/`\n` line breaks (turning a syntax error on a multi-megabyte minified line into an `O(N)` scan and mis-redacting `'http://example.org'@en`). Finally, the `843` W3C Turtle and TriG tests in gitignored `specs/rdf-tests-main` (excluded via [.gitignore](../../.gitignore)) rely on directory-level `mf:assumedTestBase` HTTPS IRIs (`https://w3c.github.io/rdf-tests/...`)—including across relative-IRI `PositiveSyntax` vectors—that headless Chrome test runners cannot load via `dart:io`.

## Goals

*   **Tree-Shakeable `dart:convert` Entry Points (`0.3.0`):** Ship `package:rdf_dart/turtle.dart` (`const TurtleCodec turtle`, `TurtleCodec`, `TurtleEncoder`, `TurtleDecoder`) and `package:rdf_dart/trig.dart` (`const TrigCodec trig`, `TrigCodec`, `TrigEncoder`, `TrigDecoder`) in `packages/rdf_dart` with no new runtime dependencies and no changes to [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) exports or existing diagnostic `toString()` methods.
*   **Single Shared Heap-Stack Parser With Bounded Resource Quotas:** Parse W3C RDF 1.1 and 1.2 Turtle and TriG via one shared parser module (`allowGraphBlocks` + Milestone 1's `StatementSink` callback, keeping `Dataset` out of `turtle.dart`) using an explicit heap-allocated frame stack in `O(1)` Dart call-stack space. Enforce `maxNestingDepth = 16384` across open syntactic containers (`[`, `(`, `<<`, `<<(`, `{|`, keeping flat `( ... )` lists at depth `1`), `maxInputLength = 134217728` UTF-16 code units, `maxDecodedIriLength = 32768` UTF-16 code units per IRI, and an internal per-session cumulative expanded-IRI cap (`min(4 * maxInputLength, 268435456)` UTF-16 code units), while preserving non-canonical numeric lexical forms (`+01`, `.5`, `123.E+1`) and detaching JavaScript substrings.
*   **Ergonomic `baseIri` Resolution Without Schemed IRI Normalization:** Keep `Converter.convert(String input)` single-argument while exposing `{Iri? baseIri}` convenience overrides on `TurtleCodec.decode` / `TrigCodec.decode` and `decodeInto`, support whole-document buffered `startChunkedConversion` stream fusion, resolve relative `<IRI>` references (including chained `@base` and eager `@prefix` declarations) strictly when `!hasScheme` so dot segments in already-schemed `<IRI>`s remain untouched, and emit `line:column` `FormatException` messages naming `@base`/`BASE` and `baseIri` when `baseIri` is `null`.
*   **Minimal Whole-Collection Encoders Preserving Future Pretty-Printing Compatibility:** Implement `TurtleEncoder` and `TrigEncoder` with `{bool preserveBlankNodeLabels = true, RdfVersionProfile? version}`, `encodeTo(Graph, StringSink)` / `encodeTo(Dataset, StringSink)`, and `32,768`-code-unit batching `startChunkedConversion` sinks—delegating Turtle statements to [canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart) and formatting TriG named graphs as `<g> { ... }` or `_:b0 { ... }` blocks under one dataset-wide blank-node scope—so every encoder entry point retains indexed collection access for future pretty-printing.
*   **Bounded Multi-Line `line:column` and Credential-Redacted Diagnostics:** Report exact 1-based `line`, `column`, and UTF-16 `offset` (`FormatException.source == null`) across multi-line `"""..."""` strings, `#` comments, and upfront unpaired-surrogate checks using lazy cold-path coordinate resolution and root-level window-bounded (`±32,768` UTF-16 code units around the `<= 120`-code-unit excerpt) `//***@` authority redaction.
*   **Phased Conformance and Bundle Verification:**
    *   *Phase 1 Gate:* Shared diagnostics, multi-line quote, number, `PrefixedName` (`PN_LOCAL_ESC` / `%HH` / trailing-dot / maximal-munch keyword boundary), relative-only `<IRIREF>`, and heap-stack parser modules pass unit suites covering `123.` vs. `123.E+1`, `true.:s2` vs. `atrue`, `:abc\.` vs. `:abc.`, schemed `<http://ex/a/../b>` preservation under active `baseIri`, alternating `~ :r` / `{| ... |}` annotations, flat `20,000`-item `( ... )` lists, `depth >= 15,000` nested containers, and per-IRI / cumulative IRI-expansion / input-length quota rejections across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   *Final Gate:* Self-hosted [generate_w3c_codec_tests.dart](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart) (parsing W3C `manifest.ttl` files with `package:rdf_dart/turtle.dart`) generates hermetic suites passing **100% of all 843 official W3C RDF 1.1 and 1.2 Turtle (`422`) and TriG (`421`) `PositiveSyntax`, `NegativeSyntax`, and `Eval` test vectors** plus **100% round-trip isomorphism (`decode(encode(x))`) across all `346` W3C `Eval` vectors** across all three runtimes; codec modules achieve `>= 95%` line and branch coverage; `dart doc --dry-run` and `dart analyze --fatal-infos` pass with zero warnings; and `dart compile js -O1` smoke tests verify bundle isolation across `rdf_dart.dart`, `ntriples.dart`, and `turtle.dart`.

## Non-Goals

*   **Incremental Statement-Streaming Turtle or TriG Parsers:** Tokenizing incomplete statements across arbitrary chunk boundaries (or exposing `Codec<Iterable<Triple>, String>` / `encodeTo(Iterable<Triple>, StringSink)` on Turtle/TriG) is out of scope; decoders accumulate bounded whole documents before parsing, and raw `Iterable` streaming remains the domain of `ntriples.dart` and `nquads.dart`.
*   **Pretty-Printing and Prefix/Base Compaction on `0.3.0` Encoders:** Emitting `@prefix` / `@base` headers, compacting IRIs to `prefix:local`, grouping subjects/predicates with `;` and `,`, emitting `a` or unquoted numeric/boolean shorthands, and folding `[ ... ]`, `( ... )`, or `<< ... >>` / `{| ... |}` structures are deferred together to a future pretty-printing release.
*   **Retaining `@prefix` or `@base` Metadata on `Graph`, `Dataset`, or Decoder Outputs:** `Graph` and `Dataset` remain pure RDF statement collections, and parsed `@prefix` / `@base` directives are discarded once decoding completes.
*   **RDF 1.1 / 1.2 Semantics Entailment, `RDF/XML`, `JSON-LD 1.1`, and `RDF-C 1.0` Canonicalization:** Reasoners (Milestone 3), XML/JSON syntaxes, and cryptographic SHA-256 blank-node canonicalization are out of scope for Milestone 2.

## Open Questions

*   None.

## Critical User Journeys (CUJs)

### CUJ 1: Ingesting Protégé OWL Ontologies and W3C RDF 1.2 Reified Graphs With Relative IRIs

*   **Given**: A Dart application on `vm`, `dart2js`, or `dart2wasm` imports `package:rdf_dart/turtle.dart` and `package:rdf_dart/trig.dart` to load a Protégé OWL ontology (`<> a owl:Ontology`, `@prefix : <#> .`, `[ a owl:Restriction ; owl:onProperty :hasPart ; owl:someValuesFrom ( :A :B :C ) ]`, multi-line `"""..."""` `rdfs:comment` literals, non-canonical `+01` / `.5` numbers, and schemed `<http://example.org/v1/../v2>` IRIs) alongside an RDF 1.2 TriG dataset using `VERSION '1.2'`, directional `"مرحبا"@ar--rtl` literals, `<< :s :p :o ~ :r1 >>`, `:a :b :c ~ :r2 {| :source :doc |} {| :confidence 0.9 |}`, and `[] { :x :y :z }` `BlankNode`-named graphs.
*   **When**: The caller runs `turtle.decode(ontologyText, baseIri: Iri.fromUri(fileUri))` and `trig.decode(trigText, baseIri: datasetIri)`.
*   **Then**:
    *   Relative IRIs (`<>`, `<#>`, chained `@base <sub/> .`) resolve against the active base IRI, while already-schemed `<http://example.org/v1/../v2>` preserves its dot segments verbatim.
    *   Collections expand into `rdf:first`/`rdf:rest`/`rdf:nil` chains, reifiers and annotation blocks emit exact W3C §7.3 `rdf:reifies` triples with distinct blank nodes per unannotated `{| ... |}` block, non-canonical numeric lexical forms are preserved without invoking `XsdDatatypes` float codecs, and parsed `@prefix` maps are discarded after IRI expansion.

### CUJ 2: Streaming UTF-8 File Pipelines, Incremental `decodeInto` Loading, and Isomorphic Dataset Round-Tripping

*   **Given**: A service reads a `.trig` dataset from a chunked `Stream<List<int>>` (with chunks splitting multi-byte UTF-8 sequences and `"""..."""` strings), merges an additional `.ttl` file into `dataset.namedGraph(targetGraph)` via `decodeInto`, and serializes the resulting `Dataset`—containing default-graph triples, IRI-named graphs, and `BlankNode`-named graphs—via `trig.encode(dataset)` and `trig.encoder.encodeTo(dataset, buffer)`.
*   **When**: The caller pipes `byteStream.transform(utf8.decoder.fuse(TrigDecoder(baseIri: docIri)))`, calls `turtle.decoder.decodeInto(ttlShard, dataset.namedGraph(targetGraph), baseIri: shardIri)`, and re-decodes the serialized TriG string via `trig.decode(encoded)`.
*   **Then**:
    *   `startChunkedConversion` accumulates chunks up to `maxInputLength` and emits one populated `Dataset` on stream close without throwing `UnsupportedError`.
    *   `decodeInto` inserts triples directly into `dataset.namedGraph(targetGraph)` with isolated per-document blank nodes and no intermediate `InMemoryGraph` allocation.
    *   `TrigEncoder` writes default-graph statements followed by `<g> { ... }` and `_:b0 { ... }` blocks under one dataset-wide collision-safe blank-node scope, and `areDatasetsIsomorphic(dataset, redecoded)` returns `true`.

### CUJ 3: Enforcing Resource Quotas and Triaging Multi-Line or Null-Base Syntax Errors Safely

*   **Given**: An application decodes untrusted Turtle and TriG inputs containing: (a) `<#relative>` without `@base` when `baseIri == null`, (b) either a `20,000`-code-unit `@prefix p: <...>` followed by a `15,000`-code-unit `p:local` exceeding `maxDecodedIriLength = 32768` or repeated `p:x0..p:xN` tokens exceeding the session cumulative IRI-expansion budget, (c) `20,000` nested `[ :p [ ... ] ]` frames exceeding `maxNestingDepth = 16384` vs. a flat `20,000`-item `( :x1 ... :x20000 )` collection, and (d) an invalid escape on line 85 inside a multi-line `"""..."""` literal or at offset `2,000,000` of a minified single-line file next to `<https://user:s3cr3t@db.example.org/p>`.
*   **When**: The caller invokes `turtle.decode(input)` or `trig.decode(input)`.
*   **Then**:
    *   The flat `20,000`-item `( ... )` collection succeeds at container depth `1`, while the `20,000`-deep nested `[ ... ]` chain, per-IRI and cumulative IRI-expansion overflows, and inputs exceeding `134,217,728` UTF-16 code units fail deterministically with `FormatException` and no `StackOverflowError` or out-of-memory crashes.
    *   Null-base relative IRIs throw `FormatException` instructing the caller to add `@base`/`BASE` or pass `baseIri: ...`, and every error reports exact 1-based `line`, `column`, and UTF-16 `offset` (`source == null`) with `user:s3cr3t` masked as `***` in `O(1)` bounded window time (including inside `<= 32,768`-code-unit IRIs).

### CUJ 4: Self-Hosting W3C `manifest.ttl` Test Generation and Verifying Web Bundle Tree-Shaking

*   **Given**: Offline generator [generate_w3c_codec_tests.dart](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart) parses all 12 leaf W3C RDF 1.1 and 1.2 N-Triples, N-Quads, Turtle, and TriG `manifest.ttl` files using `package:rdf_dart/turtle.dart`, and CI runs on a clean checkout across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **When**: CI executes `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (including generated W3C suites and [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart)).
*   **Then**: All `843` W3C Turtle (`422`) and TriG (`421`) tests and all `346` `Eval` round-trip isomorphism checks pass identically across all three runtimes alongside the existing `304` N-Triples/N-Quads tests; `dart2js -O1` output for `rdf_dart.dart` contains zero codec classes; and `dart2js -O1` output for `turtle.dart` retains `TurtleCodec` while tree-shaking out dataset, other-codec, isomorphism, and XSD value-codec classes.

## Technical Plan (Architecture)

### 1. Entry Points and Acyclic Module Dependency Graph

`packages/rdf_dart` (`version: 0.3.0`) retains its runtime dependencies exclusively on workspace `iri: ^1.0.0` and `xsd: ^1.0.0` and exposes six isolated public library entry points under `lib/`:

1.  **[rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) (Unchanged Core Barrel):** Exports the RDF 1.2 data model, `LanguageTag`, `Rdf`/`Rdfs`/`Xsd` vocabularies, and `Graph`/`Dataset` collections (plus `package:iri/iri.dart` and `package:xsd/xsd.dart`), with zero references to `lib/src/codec/`.
2.  **[isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart) (Unchanged Isomorphism Barrel):** Exports blank-node graph and dataset isomorphism functions.
3.  **[ntriples.dart](../../packages/rdf_dart/lib/ntriples.dart) & [nquads.dart](../../packages/rdf_dart/lib/nquads.dart) (Unchanged Milestone 1 Barrels):** Export line-oriented `NTriplesCodec` and `NQuadsCodec` without pulling in [block_parser.dart](../../packages/rdf_dart/lib/src/codec/block_parser.dart), [turtle_codec.dart](../../packages/rdf_dart/lib/src/codec/turtle_codec.dart), or [trig_codec.dart](../../packages/rdf_dart/lib/src/codec/trig_codec.dart).
4.  **[turtle.dart](../../packages/rdf_dart/lib/turtle.dart) (New Turtle Codec Barrel):** Exports `turtle`, `TurtleCodec`, `TurtleEncoder`, and `TurtleDecoder` via explicit `show` clauses from [turtle_codec.dart](../../packages/rdf_dart/lib/src/codec/turtle_codec.dart). Imports `Graph` ([graph.dart](../../packages/rdf_dart/lib/src/graph.dart)), `Iri` (`package:iri/iri.dart`), and core term modules without importing `dataset.dart`, `trig_codec.dart`, `line_parser.dart`, or `isomorphism/`.
5.  **[trig.dart](../../packages/rdf_dart/lib/trig.dart) (New TriG Codec Barrel):** Exports `trig`, `TrigCodec`, `TrigEncoder`, and `TrigDecoder` via explicit `show` clauses from [trig_codec.dart](../../packages/rdf_dart/lib/src/codec/trig_codec.dart). Imports `Dataset` ([dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart)), `RdfVersionProfile` ([graph.dart](../../packages/rdf_dart/lib/src/graph.dart)), `Iri` (`package:iri/iri.dart`), and core term modules without importing `turtle_codec.dart`, `line_parser.dart`, or `isomorphism/`.

Because [dartdoc_options.yaml](../../packages/rdf_dart/dartdoc_options.yaml) promotes `unresolved-doc-reference` and `orphaned-file` to errors, doc comments in `lib/turtle.dart`, `lib/trig.dart`, `turtle_codec.dart`, `trig_codec.dart`, and core model classes use backtick code spans rather than bracketed `[...]` doc links whenever referencing symbols outside that library's import scope.

```mermaid
flowchart TD
    subgraph PublicBarrels["Public Entry Points (packages/rdf_dart/lib/)"]
        CoreBarrel["lib/rdf_dart.dart (Core Model, Vocab, Graph, Dataset)"]
        IsoBarrel["lib/isomorphism.dart (Blank-Node Isomorphism)"]
        NtNqBarrels["lib/ntriples.dart + lib/nquads.dart (Line Codecs)"]
        TtlBarrel["lib/turtle.dart (Codec of Graph, String)"]
        TrigBarrel["lib/trig.dart (Codec of Dataset, String)"]
    end

    subgraph CodecModules["Codec Internals (packages/rdf_dart/lib/src/codec/)"]
        TtlCodec["turtle_codec.dart (TurtleCodec, Encoder, Decoder)"]
        TrigCodecMod["trig_codec.dart (TrigCodec, Encoder, Decoder)"]
        BlockCore["block_parser.dart (Shared Turtle/TriG Heap-Stack Parser & Buffering Sink)"]
        LineCore["line_parser.dart (Milestone 1 N-Triples/N-Quads Line Parser)"]
        C14nWriter["canonical_writer.dart (C14N Writer, BlankNodeLabeler, Batching & SingleValue Sinks)"]
        Lexical["lexical.dart (StatementSink, DiagnosticFailer, Base-Aware & Multi-Line Scanners)"]
        CharTables["char_classes.dart (HEX, PN_CHARS*, PN_LOCAL_ESC, C14N Tables)"]
    end

    subgraph CoreModules["Core Internals (packages/rdf_dart/lib/src/ + package:iri)"]
        DatasetMod["dataset.dart"]
        GraphMod["graph.dart (Graph, RdfVersionProfile)"]
        ModelMod["model.dart + language_tag.dart + vocab/ + diagnostics.dart + package:iri"]
        IsoMod["isomorphism/"]
    end

    TtlBarrel --> TtlCodec
    TrigBarrel --> TrigCodecMod
    NtNqBarrels --> LineCore
    CoreBarrel --> DatasetMod
    CoreBarrel --> GraphMod
    CoreBarrel --> ModelMod
    IsoBarrel --> IsoMod

    TtlCodec --> BlockCore
    TtlCodec --> C14nWriter
    TtlCodec --> GraphMod
    TtlCodec --> ModelMod

    TrigCodecMod --> BlockCore
    TrigCodecMod --> C14nWriter
    TrigCodecMod --> DatasetMod
    TrigCodecMod --> GraphMod
    TrigCodecMod --> ModelMod

    BlockCore --> Lexical
    BlockCore --> ModelMod
    LineCore --> Lexical

    C14nWriter --> CharTables
    C14nWriter --> GraphMod
    C14nWriter --> ModelMod

    Lexical --> CharTables
    Lexical --> ModelMod
```

### 2. Public Codec, Encoder, and Decoder Signatures

Both entry points follow Effective Dart acronym casing (`Turtle*` and `Trig*`, avoiding mixed-cap `TriGCodec`) and keep `const` default constructors so `const turtle` and `const trig` allocate zero startup state:

```dart
// lib/turtle.dart
library;

export 'src/codec/turtle_codec.dart'
    show TurtleCodec, TurtleDecoder, TurtleEncoder, turtle;
```

```dart
// lib/src/codec/turtle_codec.dart
import 'dart:convert';
import 'package:iri/iri.dart';
import '../graph.dart';
import '../model.dart';

/// Default W3C RDF 1.2 Turtle codec instance.
const TurtleCodec turtle = TurtleCodec();

final class TurtleCodec extends Codec<Graph, String> {
  @override
  final TurtleEncoder encoder;

  @override
  final TurtleDecoder decoder;

  const TurtleCodec({
    this.encoder = const TurtleEncoder(),
    this.decoder = const TurtleDecoder(),
  });

  /// Decodes [encoded] into a new [Graph], resolving relative IRI references
  /// against `baseIri ?? decoder.baseIri`.
  @override
  Graph decode(String encoded, {Iri? baseIri}) =>
      decoder.decodeInto(encoded, InMemoryGraph(), baseIri: baseIri);
}

final class TurtleEncoder extends Converter<Graph, String> {
  /// When true (default), preserves valid unclaimed [BlankNode.debugLabel]
  /// suffixes per encode session and falls back to sequential `_:b0`, `_:b1`
  /// on unlabeled, invalid, or colliding blank nodes.
  final bool preserveBlankNodeLabels;

  /// Optional explicit W3C RDF `VERSION` directive (`VERSION "<label>"\n`)
  /// emitted before statements (default null).
  final RdfVersionProfile? version;

  const TurtleEncoder({
    this.preserveBlankNodeLabels = true,
    this.version,
  });

  @override
  String convert(Graph input);

  /// Writes [input] to [out] using a single blank-node label scope without
  /// building a full-document [String] in memory. Typed on [Graph] (rather than
  /// `Iterable<Triple>`) so future pretty-printing extensions retain indexed
  /// graph access.
  void encodeTo(Graph input, StringSink out);

  /// Starts a single-conversion chunked sink writing 32,768-code-unit batches
  /// to [sink]. Throws [StateError] if `add` is called more than once or after
  /// `close`.
  @override
  Sink<Graph> startChunkedConversion(Sink<String> sink);
}

final class TurtleDecoder extends Converter<String, Graph> {
  static const int defaultMaxNestingDepth = 16384;
  static const int defaultMaxInputLength = 134217728; // 128 Mi UTF-16 code units
  static const int defaultMaxDecodedIriLength = 32768; // 32 Ki UTF-16 code units

  /// Optional initial base IRI used to resolve relative `<IRIREF>`s before any
  /// in-document `@base` or `BASE` directive.
  final Iri? baseIri;

  /// Maximum open syntactic container depth (`[`, `(`, `<<`, `<<(`, `{|`;
  /// `1` permits outermost containers without nesting; `0` rejects all
  /// non-empty container expressions, permitting only atomic `[]` and `()`).
  final int maxNestingDepth;

  /// Maximum UTF-16 code units permitted in a decoded document or stream.
  final int maxInputLength;

  /// Maximum UTF-16 code units permitted in any expanded `PrefixedName` or
  /// resolved `<IRIREF>` string.
  final int maxDecodedIriLength;

  const TurtleDecoder({
    this.baseIri,
    this.maxNestingDepth = defaultMaxNestingDepth,
    this.maxInputLength = defaultMaxInputLength,
    this.maxDecodedIriLength = defaultMaxDecodedIriLength,
  }) : assert(maxNestingDepth >= 0),
       assert(maxInputLength > 0),
       assert(maxDecodedIriLength > 0);

  @override
  Graph convert(String input) => decodeInto(input, InMemoryGraph());

  /// Parses [input] directly into [target] using `baseIri ?? this.baseIri` and
  /// a fresh blank-node scope without allocating an intermediate
  /// [InMemoryGraph], returning [target]. If [FormatException] is thrown
  /// mid-document, statements emitted prior to the failure remain in [target].
  Graph decodeInto(String input, Graph target, {Iri? baseIri});

  /// Buffers UTF-16 chunks up to [maxInputLength] and parses the accumulated
  /// document on stream close using [baseIri].
  @override
  StringConversionSink startChunkedConversion(Sink<Graph> sink);
}
```

`package:rdf_dart/trig.dart` exposes the symmetrical surface over `Dataset`:

*   `const TrigCodec trig = TrigCodec();`
*   `final class TrigCodec extends Codec<Dataset, String>` (`encoder = const TrigEncoder()`, `decoder = const TrigDecoder()`, `@override Dataset decode(String encoded, {Iri? baseIri})`)
*   `final class TrigEncoder extends Converter<Dataset, String>` (`preserveBlankNodeLabels = true`, `version`, `String convert(Dataset input)`, `void encodeTo(Dataset input, StringSink out)`, `Sink<Dataset> startChunkedConversion(Sink<String> sink)`)
*   `final class TrigDecoder extends Converter<String, Dataset>` (`defaultMaxNestingDepth = 16384`, `defaultMaxInputLength = 134217728`, `defaultMaxDecodedIriLength = 32768`, `baseIri`, `maxNestingDepth`, `maxInputLength`, `maxDecodedIriLength`, `Dataset convert(String input)`, `Dataset decodeInto(String input, Dataset target, {Iri? baseIri})`, `StringConversionSink startChunkedConversion(Sink<Dataset> sink)`)

If a caller constructs a non-`const` decoder in release mode with `maxNestingDepth < 0`, `maxInputLength <= 0`, or `maxDecodedIriLength <= 0`, `convert`, `decodeInto`, and `startChunkedConversion` fail immediately with `RangeError.value`.

### 3. Multi-Line Lexical Scanning, IRI Resolution, and Window-Bounded Diagnostics

To extend [lexical.dart](../../packages/rdf_dart/lib/src/codec/lexical.dart) and [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart) without regressing Milestone 1 single-line scanning or introducing dialect flags:

1.  **Single-Int Hot-Path Cursor & Root Window-Bounded Diagnostics:**
    *   `lexical.dart` defines `abstract interface class DiagnosticFailer` (`Never fail(int offset, String reason)`), implemented by both existing `LineDiagnosticContext` (used by `line_parser.dart`) and whole-document `DocumentDiagnosticContext(String input)` (allocated once per Turtle/TriG decode call).
    *   Before tokenizing, `block_parser.dart` checks `input.length > maxInputLength` and runs `findUnpairedSurrogateOffset(input, 0, input.length)` once in `O(N)` time so unpaired UTF-16 surrogates anywhere—including `#` comments and multi-line strings—fail immediately with exact `(line, column, offset)`.
    *   During parsing, the lexer advances a single `int pos` cursor without tracking line numbers on the hot path. On failure, `DocumentDiagnosticContext.fail` scans `0..offset` once to compute 1-based `line` (`\r\n` counted as one newline of `+2` code units, standalone `\r` or `\n` as `+1`) and physical `lineStart`, bounds forward EOL scanning for `lineEnd` to `±32,896` code units, and delegates to `diagnostics.dart`—where `//***@` authority redaction is bounded to `±32,768` UTF-16 code units around the `<= 120`-unit excerpt window and terminates candidate authority spans on single quotes `'` (`0x27`) and line breaks (`\n`, `\r`) in addition to `'/'`, `'?'`, `'#'`, `'>'`, and `'"'` (in `0.3.0`, not terminating on space `0x20` so malformed IRIs with spaces inside credentials such as `<https://user:p@ss word@host>` remained masked; subsequently narrowed to terminate on `<= 0x20` in [sparql_protocol.md](./sparql_protocol.md) so multi-token plain-text diagnostics never cross-redact across whitespace).
    *   Per `specs/turtle.bnf`, `U+FEFF` belongs to `PN_CHARS_BASE` (`[#xFDF0-#xFFFD]`), not `WS`. Byte streams decoded via `utf8.decoder` strip a leading UTF-8 byte-order mark automatically; if a raw `String` starting with `\uFEFF` fails `PrefixedName` scanning at offset `0` (for example, `"\uFEFF@prefix ..."`), the cold-path diagnostic emits a hint noting the leading `U+FEFF` byte-order mark.
2.  **General Whitespace, Comments, Directives, and Maximal-Munch Keyword Boundaries:**
    *   General Turtle whitespace skips `0x20`, `0x09`, `0x0D`, `0x0A`, and `#...` comments (up to `\r`, `\n`, or EOF).
    *   `@prefix`, `@base`, and `@version` are matched **case-sensitively**, require a terminating `.`, and fail immediately if followed by ASCII `[A-Za-z0-9-]` (`@prefixfoo:` fails on an invalid `@` directive, whereas zero-whitespace `@prefix:<...>` and `@base<...>` are valid). SPARQL-style `PREFIX`, `BASE`, and `VERSION` are matched **ASCII case-insensitively** (`version "1.2"` is valid) and forbid a terminating `.`.
    *   `VersionSpecifier` accepts single-line `"..."` or `'...'` strings only (rejecting `"""..."""`, `'''...'''`, `<IRI>`, and bare numbers). Per W3C Turtle §7.1 and TriG §7.1, the specifier string value (`"1.1"`, `"1.2"`, or any other label) is an informational announcement only and never disables RDF 1.2 constructs (`<<...>>`, `<<(...)>>`, `{|...|}`, or `--dir`).
    *   Per W3C longest-match rules, any `PN_CHARS_BASE` starter first scans a maximal `PN_PREFIX` span (`PN_CHARS_BASE ((PN_CHARS | '.')* PN_CHARS)?`): if followed by `:` (or `.` + `:`, which fails as an invalid trailing dot in `PN_PREFIX`), it scans as a `PrefixedName` (`a:foo`, `true:foo`, `PREFIX:foo`, `PREFIX.x:foo`, `GRAPH:foo`); otherwise the **entire** scanned `PN_PREFIX` span must equal case-sensitive `'a'`, `'true'`, or `'false'`, or ASCII case-insensitive `'PREFIX'`, `'BASE'`, `'VERSION'`, or (in TriG) `'GRAPH'`. Consequently, minimal-whitespace `:s :p true.:s2 :p2 :o2 .` leaves `.` unconsumed after `true`, while invalid concatenated identifiers (`atrue`, `a1`, `a-1`, `truefalse`) fail immediately without splitting mid-token.
3.  **Short vs. Long Quoted Strings and Maximal-Munch Numbers:**
    *   **Quoted Strings:** Short `"..."` (`STRING_LITERAL_QUOTE`) and `'...'` (`STRING_LITERAL_SINGLE_QUOTE`) share one parameterized scanner that rejects raw `0x0A` (`\n`) and `0x0D` (`\r`) while decoding all 8 `ECHAR`s and surrogate-checked `UCHAR`s. Long `"""..."""` (`STRING_LITERAL_LONG_QUOTE`) and `'''...'''` (`STRING_LITERAL_LONG_SINGLE_QUOTE`) preserve raw `0x0D` and `0x0A` verbatim without `\r\n` normalization and close on the *first* three consecutive unescaped quote characters (so `"""abc""""@en` leaves the 4th `"` outside and fails, while `"""a\""""` succeeds).
    *   **`RDFLiteral` Suffixes:** After any of the four string forms, skips general Turtle whitespace/comments and checks `'^^'` (general whitespace/comments + `iri` via `<IRIREF>` or `PrefixedName`, rejecting bare `rdf:langString` and `rdf:dirLangString` and normalizing `^^xsd:string` to `Literal.string`) or `LANG_DIR` (`scanLangDir`), disallowing both on the same literal.
    *   **`NumericLiteral` Maximal Munch:** Scans optional `[+-]`, integer digits, optional `.` + fractional digits, and optional `[eE][+-]?[0-9]+`:
        *   If an `EXPONENT` with `>= 1` digit follows (`1e5`, `.5e2`, `123.E+1`), emits `DOUBLE` (`Xsd.double`).
        *   Otherwise, if `.` is followed by `>= 1` digit (`3.14`, `.5`), emits `DECIMAL` (`Xsd.decimal`).
        *   Otherwise, if `>= 1` integer digit preceded `.` (`123.` or `123.e` without exponent digits), stops *before* `.` and emits `INTEGER("123")` (`kXsdIntegerIri`), leaving `.` in the input stream as a potential statement terminator (`<s> <p> 123.` succeeds; `[ :p 27. ]` fails on unexpected `.` inside `[...]`).
        *   Constructs all numeric and boolean literals via `Literal.typed(detachedLexical, datatypeTerm)` without referencing `XsdDatatypes` codecs.
4.  **`<IRIREF>` Resolution, `PrefixedName` Escapes, and Per-IRI + Cumulative Expansion Quotas:**
    *   **Base-Aware `<IRIREF>` Scanning (`lexical.dart`):** Unescapes `UCHAR`s (`scanIriRefRaw`, rejecting `ECHAR`), enforces `length <= maxDecodedIriLength`, detaches on JavaScript, and parses via `IriReference.parse`:
        *   If `ref is Iri` (`hasScheme == true`), wraps `IriTerm(ref)` directly without calling `base.resolve` (preserving dot segments such as `<http://example.org/a/../b>` verbatim regardless of the active base IRI).
        *   If `ref is RelativeIriReference`, checks the active base IRI: when `null`, fails via `DiagnosticFailer` instructing the caller to add `@base`/`BASE` or pass `baseIri`; when non-null, resolves via `baseIri.resolve(ref)`, enforces `resolved.value.length <= maxDecodedIriLength`, interns in `CodecTermPool` when in predicate/datatype/graph-name position, and charges uninterned resolved strings against the session's cumulative expanded-IRI budget (`min(4 * maxInputLength, 268435456)` UTF-16 code units).
    *   **`@base` / `BASE` and `@prefix` / `PREFIX`:** `@base` / `BASE` updates the session's active `Iri?` base (resolving relative `@base <sub/>` against the previous base without mutating `decoder.baseIri`). `@prefix` / `PREFIX` validates `PN_PREFIX?` before `:`, resolves the namespace `<IRIREF>` eagerly against the active base IRI at directive parse time, and stores the validated `IriTerm` directly in `Map<String, IriTerm> namespaces`.
    *   **`PrefixedName` (`PNAME_NS | PNAME_LN`):** Validates `PN_PREFIX?` through `:`. When no `PN_LOCAL` starter follows `:`, looks up `namespaces[prefix]` (failing if undeclared) and returns the stored `IriTerm` with zero per-use string allocation. For `PNAME_LN`, scans `(PN_CHARS_U | ':' | [0-9] | PLX)` followed by `(PN_CHARS | '.' | ':' | PLX)*`—tracking the source offset after the last character that is not an unescaped `.` so unescaped trailing `.` rolls back (`:o..2.` -> `:o..2` + `.`) while escaped trailing `\.` (`PN_LOCAL_ESC`) stays inside the local name (`:abc\.` -> `abc.`). Validates `%` + `HEX` + `HEX` (`PERCENT`, kept verbatim without decoding), unescapes the 20 `PN_LOCAL_ESC` characters (`\_~.-!$&'()*+,;=/?#@%`), rejects `\uXXXX` `UCHAR` escapes, checks `nsTerm.value.length + local.length <= maxDecodedIriLength` and the session's cumulative expanded-IRI budget (`min(4 * maxInputLength, 268435456)` UTF-16 code units), and parses `nsTerm.value + local` into an `IriTerm` (wrapping any `package:iri` `FormatException` with `(line, column, offset)` via `DiagnosticFailer`, and interning in `CodecTermPool` for predicate, datatype, and graph-name slots).

### 4. Shared Iterative Heap-Stack Parser (`block_parser.dart`) for Turtle 1.2 and TriG 1.2

`block_parser.dart` parses both Turtle (`allowGraphBlocks: false`) and TriG (`allowGraphBlocks: true`) in `O(1)` Dart call-stack space by driving a state loop over top-level statement state plus an explicit heap-allocated container frame stack capped at `maxNestingDepth`:

1.  **Document-Wide Blank-Node Scope, Top-Level Statement State & TriG Block Dispatch:**
    *   Maintains one document-wide `Map<String, BlankNode>` per `decode` / `decodeInto` call—shared across default-graph statements, `_:label { ... }` graph names, and separate `{ ... }` / `GRAPH` blocks in TriG, and discarded on completion—alongside `RdfSubject? activeGraph` (`null` in Turtle and in TriG's default graph) and `bool inWrappedGraph` (`false` outside `{ ... }`, `true` inside `{ ... }`).
    *   Maintains top-level statement registers `(subject, predicate, tripleTerm, pendingReifier)` alongside the container stack so top-level `triples` emit `(subject, predicate, object)` immediately upon completing each object and then bind `tripleTerm = TripleTerm(Triple(subject, predicate, object))` whenever trailing `~` or `{|` annotations follow.
    *   When `inWrappedGraph == false` (container stack empty):
        *   Accepts any of the 6 directives (`@prefix`, `@base`, `@version`, `PREFIX`, `BASE`, `VERSION`).
        *   When `allowGraphBlocks == true`:
            *   Bare `{` enters `inWrappedGraph = true` with `activeGraph = null`.
            *   Case-insensitive `GRAPH` requires `labelOrSubject` (`iri | _:label | ANON`, rejecting `[ :p :o ]`, `(...)`, `<<...>>`, `<<(...)>>`, and literals) followed by `{`, setting `activeGraph = label` and `inWrappedGraph = true`.
            *   When a statement begins with `[`, comment-skipping lookahead checks if the next code unit is `]`: if so, it consumes `ANON` (`BlankNode()`), entering a named graph block (`activeGraph = anon`, `inWrappedGraph = true`) if `{` follows or requiring `predicateObjectList '.'` otherwise (rejecting bare `[] .`). If `[` is not followed by `]`, it opens a blank-node property-list container (`triples2`: `{` after `]` is forbidden, `predicateObjectList?` is optional, and `.` is mandatory).
            *   When a statement begins with `iri` or `_:label`, if `{` follows, it sets `activeGraph = subject` and `inWrappedGraph = true`; otherwise it parses `predicateObjectList '.'` with `activeGraph = null` (rejecting a 4th N-Quads graph term before `.`).
            *   When a statement begins with `(` (`collection`), `predicateObjectList '.'` is mandatory (`(1 2) .` and `() { ... }` fail); when it begins with `<<` (`reifiedTriple`), `predicateObjectList? '.'` is optional (`<< :s :p :o >> .` is valid).
    *   When `inWrappedGraph == true`:
        *   Directives, `GRAPH`, and nested `{` are rejected via `DiagnosticFailer`.
        *   `}` when the container stack is empty closes the graph block (`inWrappedGraph = false`, `activeGraph = null`; a trailing `.` after `}` is rejected). Empty `<g> {}` validates `<g>` (including prefix lookup and non-null `baseIri` if relative) and emits zero statements.
        *   Inside `{ ... }`, `.` is required *between* `triples` statements, optional before `}` (including after trailing semicolons `{ :s :p :o ; }`), and rejected on empty or doubled dots (`{ . }`, `{ :s :p :o . . }`).
2.  **Heap-Stack Container Kinds and `maxNestingDepth` Accounting:**
    *   Comment-skipping lookahead handles atomic `[]` (`ANON`) and empty `()` (`Rdf.nil`) directly without pushing a container frame, and TriG's non-nestable outer `{ ... }` block is tracked via `inWrappedGraph`. Pushing any of the 5 non-empty open syntactic containers checks `stack.length >= maxNestingDepth` first (so `maxNestingDepth == 0` rejects all non-empty `[...]`, `(...)`, `<<...>>`, `<<(...)>>`, and `{|...|}` while permitting `[]` and `()`):
        *   **Blank-Node Property List (`[ ... ]`):** Allocates `BlankNode()`, evaluates non-empty `predicateObjectList` (permitting repeated/trailing `;` such as `[ :p :o ;; ]`, forbidding leading `;` and trailing `,`), and yields that `BlankNode` to the parent subject or object slot upon `]`.
        *   **Non-Empty Collection (`( item+ )`):** Maintains `(headNode, prevCell)` in-place inside a single frame so flat multi-thousand-item Protégé lists (`( :x1 :x2 ... :x20000 )`) remain at depth `1` while nested lists push one frame per nested `(`. Emits `(cell, Rdf.first, item)` per element (`{|...|}` and `~` annotations are forbidden directly on collection items), links `(prevCell, Rdf.rest, cell)`, and emits `(lastCell, Rdf.rest, Rdf.nil)` upon `)`.
        *   **Reified Triple (`<< rtSubject verb rtObject reifier? >>`):** Matches atomic `'<<'` (only after ruling out 3-char `'<<('`; handles `<<<<:s :p :o>> ...>>`). Restricts `rtSubject` to `iri | BlankNode | reifiedTriple` (allowing `[]` `ANON`, forbidding `[ :p :o ]` and `(...)`), allows `'a'` in `verb`, and restricts `rtObject` to `iri | BlankNode | literal | tripleTerm | reifiedTriple`. Binds a frame-local `reifier` from optional `~ (iri | BlankNode)?` (allocating `BlankNode()` on bare `~` or when `~` is omitted), emits `(reifier, Rdf.reifies, TripleTerm(Triple(rtS, rtP, rtO)))` to `onStatement(..., activeGraph)` on `'>>'`, and yields `reifier` without leaking it to enclosing frames.
        *   **Triple Term (`<<( ttSubject verb ttObject )>>`):** Matches atomic 3-character `'<<('` and `')>>'` (rejecting whitespace inside `'<< ('` or `') >>'`). Restricts `ttSubject` to `iri | BlankNode` (including `[]` `ANON` and `PrefixedName`, forbidding `reifiedTriple`, `[ :p :o ]`, and `(...)`), allows `'a'` in `verb`, restricts `ttObject` to `iri | BlankNode | literal | tripleTerm` (forbidding `reifiedTriple`), and constructs `TripleTerm(Triple(ttS, ttP, ttO))` on `')>>'` without emitting extra statements.
        *   **Annotation Block (`{| predicateObjectList |}`):** Attached inside `objectList` (`object annotation (',' object annotation)*`) at top level or inside `[ ... ]` / `{| ... |}`. After `(curS, curP, o)` is emitted and `'~'` or `'{|'` follows, `tt = TripleTerm(Triple(curS, curP, o))` is paired with a scope-local `pendingReifier = null`:
            *   Each `'~'` (`reifier`) reads optional `iri | BlankNode` (allocating `BlankNode()` on bare `'~'`), immediately emits `(r, Rdf.reifies, tt)` to `onStatement(..., activeGraph)`, and sets `pendingReifier = r`.
            *   Each `'{|'` (`annotationBlock`) reuses `r = pendingReifier` if non-null—or allocates `r = BlankNode()` and emits `(r, Rdf.reifies, tt)` if `pendingReifier == null`—clears `pendingReifier = null`, and pushes an annotation-block container frame with subject `r` to parse non-empty `predicateObjectList` until `'|}'`, after which the loop continues scanning any further `'~'` or `'{|'` in the `annotation` sequence.

| Grammar Slot | `<IRI>` / `PrefixedName` | `_:label` / `[]` (`ANON`) | `[ :p :o ]` | `( ... )` | `Literal` | `<<( s p o )>>` | `<< s p o >>` | `'a'` (`rdf:type`) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `subject` (statement) | Yes | Yes (`[]` needs `p o`) | Yes (`p o` optional) | Yes (needs `p o`) | No | No | Yes (`p o` optional) | No (unless `a:x`) |
| `verb` (`predicate`) | Yes | No | No | No | No | No | No | Yes |
| `object` (statement / list) | Yes | Yes | Yes | Yes | Yes | Yes | Yes | No (unless `a:x`) |
| `rtSubject` (`<< ... >>`) | Yes | Yes | No | No | No | No | Yes | No (unless `a:x`) |
| `rtObject` (`<< ... >>`) | Yes | Yes | No | No | Yes | Yes | Yes | No (unless `a:x`) |
| `ttSubject` (`<<( ... )>>`) | Yes | Yes | No | No | No | No | No | No (unless `a:x`) |
| `ttObject` (`<<( ... )>>`) | Yes | Yes | No | No | Yes | Yes | No | No (unless `a:x`) |
| `labelOrSubject` (TriG `{}`) | Yes | Yes | No | No | No | No | No | No (unless `a:x`) |

### 5. Minimal Whole-Collection Serialization and Chunked `dart:convert` Data Flow

```mermaid
flowchart LR
    subgraph DecodeFlow["Buffered Stream & Synchronous Decode Flow"]
        BytesIn["Stream of List of int / String"] -->|"utf8.decoder / decodeInto"| DocBuf["Whole-Document String Sink (maxInputLength Guard)"]
        DocBuf -->|"Complete Document String"| BlockParser["block_parser.dart + lexical.dart (Heap Stack <= maxNestingDepth)"]
        BlockParser -->|"Relative-Only Iri.resolve + JS Detach + CodecTermPool"| TargetCol["InMemoryGraph / InMemoryDataset / decodeInto Target"]
    end

    subgraph EncodeFlow["Batching Stream & Synchronous Encode Flow"]
        SourceCol["Graph / Dataset"] -->|"Dataset-Wide BlankNodeLabeler"| Writer["canonical_writer.dart (Flat Turtle / TriG Graph Blocks)"]
        Writer -->|"32,768-Code-Unit BatchingStringSink"| OutSink["StringBuffer / Sink of String"]
    end
```

*   **Whole-Document Chunked Decoding:** `TurtleDecoder.startChunkedConversion` and `TrigDecoder.startChunkedConversion` accumulate incoming UTF-16 chunks into a single-document buffer, checking against `maxInputLength` *before* appending each slice so oversized streams fail immediately with a coordinate-formatted `FormatException` without unbounded allocation. On `addSlice(..., isLast: true)` or `close()`, the sink decodes the accumulated document once via `decodeInto(..., baseIri: baseIri)`, emits the populated `Graph` or `Dataset` to the downstream sink, and rejects any post-close writes with `StateError`.
*   **`TurtleEncoder` and `TrigEncoder` Output Layout:**
    *   `TurtleEncoder.encodeTo(Graph input, StringSink out)` writes optional `VERSION "${version.label}"\n` via `writeVersionDirective`, creates a per-call `BlankNodeLabeler(preserveLabels: preserveBlankNodeLabels)`, and iterates `input.triples` calling `writeCanonicalTriple(out, triple, labeler.resolve)` from [canonical_writer.dart](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart) (`O(1)` call stack across deep `TripleTerm`s).
    *   `TrigEncoder.encodeTo(Dataset input, StringSink out)` writes optional `VERSION "${version.label}"\n`, creates **one** dataset-wide `BlankNodeLabeler(preserveLabels: preserveBlankNodeLabels)`, writes `input.defaultGraph.triples` at top level via `writeCanonicalTriple`, and then iterates `for (final graphName in input.namedGraphNames)`: formats `graphName` (`<${graphName.value}>` for `IriTerm` or `_:${labeler.resolve(graphName)}` for `BlankNode` via `writeCanonicalSubject`), writes `' {\n'`, writes each triple in `input.namedGraph(graphName).triples` indented by two spaces (`'  '` + `writeCanonicalTriple`), and closes with `'}\n'`.
    *   Both `TurtleEncoder.startChunkedConversion` and `TrigEncoder.startChunkedConversion` share a generic single-value encoder sink in `canonical_writer.dart` backed by `BatchingStringSink` (`32,768` UTF-16 code units per flush), accepting at most one `Graph` or `Dataset` per conversion (`StateError` on second `add` or `add` after `close()`).

## Alternatives Considered

### Alternative A: Separate Workspace Packages (`packages/rdf_turtle`, `packages/rdf_trig`) Instead of Entry Points in `package:rdf_dart`

*   **Pros**: Enforces physical package separation between the core RDF 1.2 model and stateful concrete-syntax codecs and allows independent version numbers on `pub.dev`.
*   **Cons**: Forces `package:rdf_dart` to export internal implementation modules—`char_classes.dart`, `lexical.dart`, `canonical_writer.dart`, [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), `validateLanguageTagSlice` in [language_tag.dart](../../packages/rdf_dart/lib/src/language_tag.dart), and internal IRI singletons (`kXsdStringIri`, `kXsdIntegerIri`, `kRdfLangStringIri`, `kRdfDirLangStringIri` in [model.dart](../../packages/rdf_dart/lib/src/model.dart))—as public cross-package contracts, while requiring consumers to declare multiple packages in `pubspec.yaml`.
*   **Reason for Rejection**: Standalone library barrels (`package:rdf_dart/turtle.dart` and `package:rdf_dart/trig.dart`, matching `ntriples.dart`, `nquads.dart`, and `isomorphism.dart`) achieve identical `dart2js` and `dart2wasm` dead-code elimination (`0 KB` added when unimported) while keeping shared lexical and diagnostic utilities package-private.

### Alternative B: Storing `@prefix` and `@base` Metadata on `Graph` and `Dataset`

*   **Pros**: Preserves declared `@prefix` and `@base` directives automatically across a `decode` -> mutate -> `encode` round-trip without extra configuration.
*   **Cons**: Mixes concrete-syntax formatting metadata into the mathematical W3C RDF set model, creates silent prefix-mapping collisions whenever two graphs from different files declare conflicting `@prefix : <...>` bindings, and modifies `lib/rdf_dart.dart` interfaces.
*   **Reason for Rejection**: Keeping `Graph` and `Dataset` strictly restricted to RDF statements preserves set-theoretic invariants and avoids cross-graph prefix corruption; future pretty-printing encoders can accept explicit `prefixes` and `baseIri` configuration directly on `TurtleEncoder` and `TrigEncoder`.

### Alternative C: Incremental Chunk-Streaming Turtle and TriG Lexer

*   **Pros**: Emits statements incrementally before EOF on multi-megabyte network streams without buffering the full document text in memory.
*   **Cons**: Multiplies lexer complexity across split `"""..."""` / `'''...'''` delimiters, split `PN_LOCAL_ESC` and `\UXXXXXXXX` escapes, `#` comments embedded inside `[ ... ]`, and multi-token TriG `[ ] {` lookahead—while `bnodeLabels`, `@prefix` maps, and target `InMemoryGraph` / `InMemoryDataset` collections remain document-scoped in memory anyway.
*   **Reason for Rejection**: Whole-document chunk buffering (`maxInputLength = 134,217,728` UTF-16 code units) satisfies `dart:convert` stream composition (`utf8.decoder.fuse(...)`, `Stream.transform`) with minimal state complexity, while stateless `ntriples.dart` and `nquads.dart` already serve unbounded line-streaming dumps.

### Alternative D: Partial `@prefix` / `@base` Compaction or Full Structural Pretty-Printing in `0.3.0` Encoders

*   **Pros**: Produces shorter IRI tokens or human-grouped `;`, `,`, `[ ... ]`, and `( ... )` Turtle/TriG output immediately in `0.3.0`.
*   **Cons**: Full structural folding (`[ ... ]` single-use blank-node inlining, well-formed `( ... )` list detection, and `<< ... >>` / `{| ... |}` reification folding) requires multi-pass whole-graph reference counting and cycle checks and lacks a W3C canonical specification or test suite; meanwhile, partial `@prefix` compaction on flat one-statement-per-line output still repeats subjects and predicates on every line while introducing `PN_PREFIX` key validation, `PN_LOCAL` escaping traps, and `const` map mutability hazards.
*   **Reason for Rejection**: Deferring `prefixes`, `baseIri`, and structural folding together keeps `0.3.0` focused on spec-complete ingestion while reusing `canonical_writer.dart`; adding optional formatting parameters to `TurtleEncoder` and `TrigEncoder` in a future pretty-printer iteration is backward-compatible in Dart.

### Alternative E: Typing `TurtleEncoder.encodeTo` and `TrigEncoder.encodeTo` on `Iterable<Triple>` and `Iterable<Quad>`

*   **Pros**: Matches the `encodeTo(Iterable<Triple>, StringSink)` and `encodeTo(Iterable<Quad>, StringSink)` parameter types of `NTriplesEncoder` and `NQuadsEncoder`.
*   **Cons**: Commits `TurtleEncoder` and `TrigEncoder` to unindexed, single-pass statement sequences—forcing `TrigEncoder` to handle interleaved graph names across quads today and preventing future pretty-printers from querying indexed `Graph` / `Dataset` structures to fold `[ ... ]`, `( ... )`, and subject groups without hidden `InMemoryGraph` / `InMemoryDataset` copies.
*   **Reason for Rejection**: Typing `TurtleEncoder.encodeTo(Graph input, StringSink out)` and `TrigEncoder.encodeTo(Dataset input, StringSink out)` avoids full-document `String` allocation today while guaranteeing indexed collection access across all three encoder entry points (`convert`, `encodeTo`, and `startChunkedConversion`) for future pretty-printing.

### Alternative F: Adding `{Iri? baseIri}` Directly to `Converter.convert(String input)`

*   **Pros**: Allows callers holding a `TurtleDecoder` or `TrigDecoder` reference to pass a per-call `baseIri` directly to `convert(...)`.
*   **Cons**: Diverges from `dart:convert`'s single-argument `Converter<String, T>.convert(String input)` signature and creates a Dart nullable-override ambiguity: inside `TurtleDecoder(baseIri: defaultBase).convert(input, baseIri: null)`, `baseIri ?? this.baseIri` cannot distinguish an omitted argument from an explicit `null`.
*   **Reason for Rejection**: Keeping `Converter.convert(String input)` single-argument while exposing `{Iri? baseIri}` convenience overrides on `TurtleCodec.decode` / `TrigCodec.decode` and `decodeInto` preserves `dart:convert` conformance and unambiguous configuration.

### Alternative G: Separate Parser Implementations for Turtle and TriG

*   **Pros**: Isolates Turtle statement parsing physically from TriG `{ ... }` and `GRAPH` block handling.
*   **Cons**: Duplicates ~95% of identical grammar rules (`directive`, `triples`, `predicateObjectList`, `objectList`, `collection`, `blankNodePropertyList`, `reifiedTriple`, `tripleTerm`, `annotation`, `literal`, and `PrefixedName`), doubling maintenance risk across W3C RDF 1.2 state-machine transitions.
*   **Reason for Rejection**: Routing one shared parser (`block_parser.dart`) through `bool allowGraphBlocks` and Milestone 1's `StatementSink` callback shares 100% of statement and term logic while keeping `Dataset` out of `turtle.dart`'s dependency graph.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Accidental Dot-Segment Stripping on Schemed `<IRIREF>`s:** Calling `package:iri`'s `base.resolveString(...)` unconditionally whenever `baseIri != null` strips `/../` segments from already-schemed IRIs (`<http://example.org/a/../b>`), violating W3C Turtle §6.3 and breaking round-trip isomorphism. *Mitigation:* Parse `<IRIREF>` via `IriReference.parse` first; wrap `Iri` instances directly and invoke `baseIri.resolve(ref)` strictly when `ref is RelativeIriReference`.
*   **Prefix- and Base-Expansion Heap Exhaustion & Call-Stack Overflow:** Short `prefix:local` or `<rel>` tokens backed by a `32,750`-code-unit `@prefix` or `@base` IRI can amplify heap usage by `>6,000x`, and nested containers can exhaust JS/Wasm call stacks. *Mitigation:* Enforce `maxInputLength = 134217728` UTF-16 code units, per-IRI `maxDecodedIriLength = 32768` UTF-16 code units, an internal per-session cumulative expanded-IRI limit (`min(4 * maxInputLength, 268435456)` UTF-16 code units), and an explicit heap-allocated frame stack capped at `maxNestingDepth = 16384` (keeping flat `( ... )` lists at depth `1`), while storing validated `IriTerm`s directly in `namespaces` for zero-allocation bare `PNAME_NS` reuse.
*   **Nested Reifier Leakage, Bareword Boundary Splitting & TriG Lookahead Errors:** Mutable global `curReifier` / `curTripleTerm` fields corrupt nested `<< ... >>` expressions and consecutive `{| ... |} {| ... |}` blocks; prefix-only keyword checks misparse `atrue` or reject `true.:s2`; and naive `[` / `(` scanning misparses `[\n # comment\n ] { ... }` or rejects `()` at `maxNestingDepth == 0`. *Mitigation:* Scope `(tripleTerm, pendingReifier)` per statement/container level, scan maximal `PN_PREFIX` before classifying barewords vs. `PrefixedName`s, and perform comment-skipping lookahead after `[` and `(` before opening container frames.
*   **Minified Single-Line Excerpt Redaction Latency & Credential Leakage:** Scanning an entire multi-megabyte minified line for `//userinfo@` turns a single `FormatException` into an `O(N)` scan, whereas clamping the caller slice to `±4,096` truncates `//...userinfo...@` spans inside legal `<= 32,768`-code-unit IRIs. *Mitigation:* Fix excerpt redaction at the root in `diagnostics.dart`—computing the `<= 120`-unit excerpt window first, bounding `//***@` authority scanning to `±32,768` UTF-16 code units around that window, and stopping candidate authority spans on single quotes `'` and `\r`/`\n` line breaks (plus `<= 0x20` whitespace per [sparql_protocol.md](./sparql_protocol.md)).

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Denial-of-Service Resilience:**
    *   **Stack-Safe Container Depth & Memory Quotas:** Iterative heap-stack decoding handles `depth >= 15,000` nested containers and `20,000`-item flat collections in `O(1)` Dart call-stack frames, while `maxNestingDepth` (`16,384` default), `maxInputLength` (`134,217,728` UTF-16 code units default, checked before chunk buffering), `maxDecodedIriLength` (`32,768` UTF-16 code units default), and the internal cumulative expanded-IRI cap (`min(4 * maxInputLength, 268435456)` UTF-16 code units) fail deterministically via `FormatException` on adversarial inputs.
    *   **Document-Wide Scalar Validation & Credential-Redacted Excerpts:** Upfront `findUnpairedSurrogateOffset` and per-escape `readUcharCodePoint` checks reject raw and escaped UTF-16 surrogates (`0xD800..0xDFFF`) across comments, IRIs, and literals; every `FormatException` keeps `source == null`, escapes `Bidi_Control` and control code points, and masks `//userinfo@` credentials across `±32,768` UTF-16 code units around the excerpt window in `O(1)` bounded time.
*   **Performance, Memory & Web Bundle Footprint:**
    *   **Single-Int Cursor & Role-Scoped Interning:** Hot-path scanning advances a single UTF-16 index without `RegExp`, token-object, or `LineDiagnosticContext` allocations, stores validated `IriTerm`s directly per `@prefix`, interns predicate/datatype/graph-name IRIs (`<= 512`) and `LanguageTag`s (`<= 256`) in `CodecTermPool`, and detaches substrings from buffers `> 4,096` code units on JavaScript (`dart2js`).
    *   **Strict Tree-Shaking Isolation:** [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) imports zero codec modules; [turtle.dart](../../packages/rdf_dart/lib/turtle.dart) excludes `InMemoryDataset`, `UnmodifiableDatasetView`, `TrigCodec`, `NTriplesCodec`, `NQuadsCodec`, `IsomorphismComplexityException`, and `XsdFloatDatatype` under `dart compile js -O1`.
*   **Rollout & Backward Compatibility:**
    *   Bumps `package:rdf_dart` from `0.2.0` to `0.3.0` ([pubspec.yaml](../../packages/rdf_dart/pubspec.yaml) and [CHANGELOG.md](../../packages/rdf_dart/CHANGELOG.md)) as a purely additive minor pre-1.0 release with zero breaking changes to `rdf_dart.dart`, `isomorphism.dart`, `ntriples.dart`, or `nquads.dart`. Reverting the `0.3.0` commit rolls back Milestone 2.

--------------------------------------------------------------------------------

## Additional Resources

*   [W3C RDF 1.2 Turtle](https://www.w3.org/TR/rdf12-turtle/) — Normative specification and grammar (local gitignored copies in `specs/RDF 1.2 Turtle.html` and `specs/turtle.bnf`).
*   [W3C RDF 1.2 TriG](https://www.w3.org/TR/rdf12-trig/) — Normative specification and grammar (local gitignored copies in `specs/RDF 1.2 TriG.html` and `specs/trig.bnf`).
*   [W3C RDF Test Suites (`w3c/rdf-tests`)](https://github.com/w3c/rdf-tests) — Official W3C RDF 1.1 and RDF 1.2 conformance suites (`422` Turtle + `421` TriG tests in local gitignored `specs/rdf-tests-main/`).
*   [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), [rdf_dart.md](./rdf_dart.md), [iri.md](./iri.md), and [xsd.md](./xsd.md) — Approved companion workspace design documents.

--------------------------------------------------------------------------------

## Future Improvements

*   **Pretty-Printing Extensions on `TurtleEncoder` and `TrigEncoder`:** Add backward-compatible optional `Map<String, Iri> prefixes` and `Iri? baseIri` compaction alongside multi-pass `;` / `,` subject-predicate grouping, `a` and numeric/boolean shorthands, single-use `[ ... ]` inlining, `( ... )` collection folding, and `{| ... |}` annotation folding over indexed `Graph` and `Dataset` inputs.
*   **Milestone 3 — RDF 1.1 & 1.2 Semantics Entailment and `RDF-C 1.0` Canonicalization:** Build Simple, RDF, RDFS, and `D`-entailment reasoners verified against W3C `rdf11/rdf-mt` and `rdf12/rdf-semantics` manifests (parsed via `package:rdf_dart/turtle.dart`), plus W3C `RDF-C 1.0` dataset canonicalization (`package:rdf_dart/canonicalization.dart`).

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Implementation is organized into three sequential phases. Every phase leaves the workspace formatted, warning-free, and passing tests across all target runtimes. Per root [analysis_options.yaml](../../analysis_options.yaml), all non-private declarations in `lib/src/**/*.dart` must carry `///` dartdoc comments (`public_member_api_docs`), and all tests under `packages/rdf_dart/test/` must import internal modules via `package:rdf_dart/src/...` (`avoid_relative_lib_imports`). All `./...` paths below are relative to the workspace root (`/home/mark/Code/egm_rdf`).

### Target Files to Create/Modify

#### Phase 1: Diagnostics Redaction, Multi-Line Lexical Extensions, Shared Sink Helpers & Heap-Stack Parser
*Phase 1 Checkpoint: `dart format --output=none --set-exit-if-changed .` and `dart analyze --fatal-infos` (from `/home/mark/Code/egm_rdf`) plus `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`) exit `0`.*

##### 1. [`./packages/rdf_dart/lib/src/diagnostics.dart`](../../packages/rdf_dart/lib/src/diagnostics.dart) (Modify)
*   **Type / Scope**: Internal Excerpt Formatting & Credential Redaction Module
*   **Rationale & Proposed Changes**: Bounds authority userinfo scanning in `O(1)` time across both line-oriented and whole-document diagnostics without truncating credentials inside `<= 32,768`-code-unit IRIs:
    *   In `_formatSafeExcerpt`, computes the `<= 120`-unit `[winStart..winEnd)` excerpt window around `failureOffset.clamp(start, end)` *before* scanning for credentials, and restricts `_findCandidateUserInfoSpans` to `[max(start, winStart - 32768), min(end, winEnd + 32768)]` (updating `buildLineFormatException` dartdoc accordingly).
    *   In `_findCandidateUserInfoSpans`, stops candidate authority scans on line breaks (`0x0A` `\n`, `0x0D` `\r`) and single quote `0x27` (`'`) in addition to `'/'` (`0x2F`), `'?'` (`0x3F`), `'#'` (`0x23`), `'>'` (`0x3E`), and `'"'` (`0x22`) so single-quoted Turtle literals such as `'http://example.org'@en` are not mis-redacted as `'http://***@en` while space-containing credentials inside malformed IRIs remain redacted.

##### 2. [`./packages/rdf_dart/lib/src/codec/char_classes.dart`](../../packages/rdf_dart/lib/src/codec/char_classes.dart) (Modify)
*   **Type / Scope**: Internal Character Classification Module
*   **Rationale & Proposed Changes**: Adds two allocation-free predicates for W3C Turtle and TriG scanning without altering Milestone 1 functions:
    *   `bool isTurtleWhitespace(int cu)` matching `0x20` (space), `0x09` (tab), `0x0D` (CR), and `0x0A` (LF).
    *   `int decodePnLocalEscCodeUnit(int cu)` returning `cu` when `cu` is one of the 20 W3C `PN_LOCAL_ESC` characters (`_`, `~`, `.`, `-`, `!`, `$`, `&`, `'`, `(`, `)`, `*`, `+`, `,`, `;`, `=`, `/`, `?`, `#`, `@`, `%`) and `-1` otherwise.

##### 3. [`./packages/rdf_dart/lib/src/codec/lexical.dart`](../../packages/rdf_dart/lib/src/codec/lexical.dart) (Modify)
*   **Type / Scope**: Internal Shared Terminal Scanners, Diagnostic Seam & Term Intern Pool
*   **Rationale & Proposed Changes**: Generalizes shared terminal scanning for multi-line buffers while preserving in-place single-line slice scanning for N-Triples and N-Quads:
    *   Moves `typedef StatementSink = void Function(RdfSubject subject, IriTerm predicate, RdfTerm object, RdfSubject? graphName)` into `lexical.dart` so `line_parser.dart` and `block_parser.dart` share it without cross-importing each other.
    *   Defines `abstract interface class DiagnosticFailer` (`Never fail(int offset, String reason)`), implemented by `LineDiagnosticContext` (unchanged) and new `final class DocumentDiagnosticContext` (`final String input`), whose `fail(offset, reason)` clamps `clampedOffset = offset.clamp(0, input.length)`, scans `0..clampedOffset` once (`\r\n` counted once, standalone `\r`/`\n` counted once) to compute 1-based `line` and physical `lineStart`, scans forward up to `min(input.length, clampedOffset + 32896)` (stopping at `\r` or `\n`) to bound `lineEnd`, and throws `buildLineFormatException(reason, input, lineStart, lineEnd, line: line, column: clampedOffset - lineStart + 1, documentOffset: clampedOffset, localFailureOffset: clampedOffset)`.
    *   Widens `readUcharCodePoint`, `scanIriRefRaw`, `scanBlankNodeLabel`, and `scanLangDir` parameter types from `LineDiagnosticContext` to `DiagnosticFailer`.
    *   Keeps `_matchBuiltinIriSlice`, `_extractCoreReason`, and `_mapUnescapedIriOffsetToSource` file-private inside `lexical.dart` and adds `({IriTerm term, bool allocatedNewString, int nextPos}) scanIriTermWithBase(String input, int pos, int limitEnd, CodecTermPool pool, DiagnosticFailer ctx, {required Iri? baseIri, required int maxDecodedIriLength, required bool intern})` (`import 'package:iri/iri.dart'`): scans via `scanIriRefRaw`, enforces `rawLength <= maxDecodedIriLength`, checks `_matchBuiltinIriSlice`, parses via `IriReference.parse` (mapping `FormatException` offsets to source coordinates via `_mapUnescapedIriOffsetToSource`), wraps schemed `Iri` directly without calling `resolve` (preserving dot segments), resolves `RelativeIriReference` via `baseIri.resolve(ref)` (failing via `ctx.fail` naming `@base`/`BASE` and `baseIri` when `baseIri == null`, and enforcing `resolved.value.length <= maxDecodedIriLength`), interns in `pool` when `intern == true`, and sets `allocatedNewString = true` whenever an uninterned `RelativeIriReference` allocates a new resolved IRI string.
    *   Adds `({String value, int nextPos}) scanShortQuotedString(String input, int pos, int limitEnd, int quoteCu, DiagnosticFailer ctx)` rejecting raw `0x0A` and `0x0D` (`scanDoubleQuotedString` delegates to it with `quoteCu = 0x22`), and `({String value, int nextPos}) scanLongQuotedString(String input, int pos, int limitEnd, int quoteCu, DiagnosticFailer ctx)` supporting `"""..."""` (`0x22`) and `'''...'''` (`0x27`), preserving raw `0x0D` and `0x0A` verbatim and closing on the first three consecutive unescaped `quoteCu` units.
    *   Adds `({Literal literal, int nextPos}) scanNumericLiteral(String input, int pos, int limitEnd, DiagnosticFailer ctx)` implementing maximal-munch `INTEGER` (`kXsdIntegerIri`), `DECIMAL` (`Xsd.decimal`), and `DOUBLE` (`Xsd.double`, imported from `../vocab/xsd_vocab.dart`—never `XsdDatatypes`), stopping before `.` when neither fractional digits nor a valid `EXPONENT` follow (`123.` -> `INTEGER("123")` + `.`; `123.E+1` -> `DOUBLE("123.E+1")`), and constructing `Literal.typed(detachedLexical, datatype)`.
    *   Adds `int scanMaximalPnPrefixEnd(String input, int pos, int limitEnd)` (returning the exclusive end offset of a maximal `PN_PREFIX` starting at `pos`, or `-1` if `input[pos]` is not `PN_CHARS_BASE`), `({String prefix, int nextPos}) scanPnPrefix(String input, int pos, int limitEnd, DiagnosticFailer ctx)` (scanning `PN_PREFIX?` starting at `pos`, failing via `ctx.fail` if `:` is absent, preceded by `.`, or contains `\uXXXX`, and returning `nextPos = colonPos + 1` immediately after `:`), and `({String local, int nextPos}) scanPnLocal(String input, int pos, int limitEnd, DiagnosticFailer ctx)` (returning `(local: '', nextPos: pos)` when `pos >= limitEnd` or the code point at `pos` is outside `PN_CHARS_U | ':' | [0-9] | '%' | '\\'`; otherwise validating `%HH` hex digits verbatim without percent-decoding, unescaping `PN_LOCAL_ESC`, calling `ctx.fail` on malformed `%` or `\` escapes including `\uXXXX`, rolling back unescaped trailing `.` characters to the offset after the last character that is not an unescaped `.`, and returning `(local: value, nextPos: localEnd)`).

##### 4. [`./packages/rdf_dart/lib/src/codec/line_parser.dart`](../../packages/rdf_dart/lib/src/codec/line_parser.dart) (Modify)
*   **Type / Scope**: Milestone 1 N-Triples & N-Quads Line Parser
*   **Rationale & Proposed Changes**: Imports `StatementSink` from `lexical.dart` with zero behavioral changes to `NTriplesDecoder` or `NQuadsDecoder`.

##### 5. [`./packages/rdf_dart/lib/src/codec/canonical_writer.dart`](../../packages/rdf_dart/lib/src/codec/canonical_writer.dart) (Modify)
*   **Type / Scope**: Internal W3C Canonical Statement Writer & Shared Single-Value Encoder Sink
*   **Rationale & Proposed Changes**:
    *   Promotes private `_writeSubject` to package-internal `void writeCanonicalSubject(StringSink out, RdfSubject subject, BlankNodeLabelResolver resolveBNode)` so `TrigEncoder` formats `<g>` (`IriTerm`) and `_:label` (`BlankNode`) named-graph headers without duplicating blank-node or IRI serialization code.
    *   Adds generic `final class SingleValueEncoderSink<T> implements Sink<T>` (`SingleValueEncoderSink(Sink<String> downstream, this._encode, {required String encoderName, required String valueTypeName})`) wrapping `BatchingStringSink` (`32,768` UTF-16 code units per flush) and throwing `StateError` on a second `add` or `add` after `close()`, shared by `TurtleEncoder.startChunkedConversion` and `TrigEncoder.startChunkedConversion`.

##### 6. [`./packages/rdf_dart/lib/src/codec/block_parser.dart`](../../packages/rdf_dart/lib/src/codec/block_parser.dart) (Create)
*   **Type / Scope**: Internal Shared Heap-Stack Turtle & TriG Parser and Buffered Stream Sink
*   **Rationale & Proposed Changes**: Imports `dart:convert`, `dart:math` (`min`), `package:iri/iri.dart`, `../diagnostics.dart`, `../model.dart`, `../vocab/iris.dart`, `../vocab/rdf_vocab.dart`, `../vocab/xsd_vocab.dart`, `char_classes.dart`, and `lexical.dart` (never `dataset.dart` or `line_parser.dart`):
    *   Implements `void validateBlockDecoderBounds({required int maxNestingDepth, required int maxInputLength, required int maxDecodedIriLength})` throwing `RangeError.value` when `maxNestingDepth < 0`, `maxInputLength <= 0`, or `maxDecodedIriLength <= 0`.
    *   Implements `void parseTurtleOrTrigDocument(String input, {required bool allowGraphBlocks, required Iri? initialBaseIri, required int maxNestingDepth, required int maxInputLength, required int maxDecodedIriLength, required StatementSink onStatement})`:
        *   Validates `input.length <= maxInputLength` and `findUnpairedSurrogateOffset(input, 0, input.length) < 0` upfront via `DocumentDiagnosticContext`, and initializes `int expandedIriUnitsRemaining = min(4 * maxInputLength, 268435456)`.
        *   Tracks `Iri? currentBaseIri = initialBaseIri`, `Map<String, IriTerm> namespaces`, document-wide `Map<String, BlankNode> bnodeLabels`, `CodecTermPool pool`, `RdfSubject? activeGraph`, `bool inWrappedGraph`, and top-level statement registers `(RdfSubject? topSubject, IriTerm? topPredicate, TripleTerm? topTripleTerm, RdfSubject? topPendingReifier)`.
        *   Resolves `<IRIREF>` via `scanIriTermWithBase`, deducting `term.value.length` from `expandedIriUnitsRemaining` (failing via `ctx.fail` when `< 0`) whenever `allocatedNewString == true`. Resolves `PrefixedName` via `scanPnPrefix` + `scanPnLocal`: returns `namespaces[prefix]` directly when `local.isEmpty` (`PNAME_NS`); when `local.isNotEmpty` (`PNAME_LN`), checks `nsTerm.value.length + local.length <= maxDecodedIriLength`, checks `pool.lookupIri(expanded)` when `intern == true`, deducts uninterned `expanded.length` from `expandedIriUnitsRemaining`, and parses `IriTerm.parse(expanded)` inside `try / on FormatException catch (e)` calling `ctx.fail(pnameStartOffset, ...)` (storing in `pool` when `intern == true`).
        *   Parses `@prefix`, `@base`, and `@version` case-sensitively with `.` (rejecting immediate trailing ASCII `[A-Za-z0-9-]`); parses `PREFIX`, `BASE`, `VERSION`, and (when `allowGraphBlocks == true`) `GRAPH` plus `a`, `true`, and `false` by scanning maximal `PN_PREFIX` (`PN_CHARS_BASE ((PN_CHARS | '.')* PN_CHARS)?`) on any `PN_CHARS_BASE` starter—routing to `PrefixedName` when followed by `:` (or `.` + `:`, failing on trailing dot in `PN_PREFIX`) and otherwise requiring the entire `PN_PREFIX` span to match a keyword (so `true.:s2` succeeds while `atrue`, `a1`, `a-1`, and `truefalse` fail). Treats `VersionSpecifier` values (short `"..."` or `'...'` only) as informational no-ops and emits a BOM hint when `input` starts with `U+FEFF` and fails at offset `0`.
        *   Drives an explicit `List<_ParserFrame>` heap stack (`_BlankNodePropertyListFrame`, `_CollectionFrame`, `_ReifiedTripleFrame`, `_TripleTermFrame`, `_AnnotationBlockFrame`): handles atomic `[]` (`ANON`) and empty `()` (`Rdf.nil`) via comment-skipping lookahead without pushing a frame, checks `stack.length >= maxNestingDepth` on every non-empty container open, keeps flat `( ... )` lists in a single `_CollectionFrame`, emits `(s, p, o)` before binding scope-local `(tripleTerm, pendingReifier)` for trailing `'~'` / `'{|'` annotations, and isolates `_ReifiedTripleFrame.reifier`.
        *   Implements TriG outer block dispatch when `allowGraphBlocks == true`: `{ ... }` default-graph blocks, `GRAPH labelOrSubject { ... }`, `labelOrSubject { ... }` (including comment-skipping `[] { ... }` vs. `[ :p :o ] .`), optional `.` before `}`, forbidden directives/GRAPH/nested `{` inside `{ ... }`, and validated zero-quad `<g> {}` blocks.
    *   Implements `final class DocumentBufferingStringSink extends StringConversionSinkBase` (`DocumentBufferingStringSink({required int maxInputLength, required void Function(String document) onComplete})`): throws `StateError` if `add` or `addSlice` is called after `close()` or `addSlice(..., isLast: true)`, checks `_buffer.length + (end - start) > maxInputLength` prior to appending each slice (throwing `FormatException` formatted via `DocumentDiagnosticContext` on overflow), and invokes `onComplete(_buffer.toString())` idempotently once on `addSlice(..., isLast: true)` or `close()`.

##### 7. [`./packages/rdf_dart/test/codec_lexical_and_c14n_test.dart`](../../packages/rdf_dart/test/codec_lexical_and_c14n_test.dart) (Modify)
*   **Type / Scope**: Multi-Runtime Lexical, Diagnostic, Sink & Block-Parser Unit Suite (Phase 1 Gate)
*   **Rationale & Proposed Changes**: Adds unit tests across `vm`, `chrome:dart2js`, and `chrome:dart2wasm` covering:
    *   `diagnostics.dart` & `DocumentDiagnosticContext`: `\r\n`/`\r`/`\n` multi-line coordinates, `±32,768`-unit window `//***@` redaction on multi-megabyte minified lines (including credentials inside `>4,096`-unit IRIs), exact `localFailureOffset` centering, and preserving single-quoted `'http://example.org'@en` literals without mangling.
    *   `lexical.dart` & `canonical_writer.dart`: `scanShortQuotedString` (`\r`/`\n` rejection in `"..."` and `'...'`), `scanLongQuotedString` (`"""abc""""` rejection, `"""a\""""` acceptance, raw `\r` preservation), `scanNumericLiteral` (`123.` vs. `123.E+1`, `+01`, `.5`), `scanIriTermWithBase` (schemed `<http://ex/a/../b>` dot-segment preservation vs. relative resolution and null-base failure), `scanPnPrefix` / `scanPnLocal` (`nextPos` after `:`, empty `PNAME_NS`, `:o..2.` vs. `:abc\.`, `%20` verbatim, `\u0041` rejection), `writeCanonicalSubject`, and `SingleValueEncoderSink` (`StateError` on second `add` or post-`close` `add`).
    *   `block_parser.dart`: `validateBlockDecoderBounds`, `DocumentBufferingStringSink` (chunk assembly, post-close `StateError`, coordinate-formatted `maxInputLength` overflow), and `parseTurtleOrTrigDocument` (`true.:s2` vs. `atrue`/`a1`/`truefalse`, `@prefixfoo:` rejection, `@version "1.1"` no-op semantics, document-wide TriG `_:label` scope, alternating `~ :r` / `{| ... |}` annotations, flat `20,000`-item `( ... )` lists, `depth = 15,000` nested containers, `maxNestingDepth == 0` empty `()`/`[]` acceptance vs. `[ :p :o ]` rejection, `PNAME_LN` `IriTerm.parse` coordinate wrapping, and per-IRI + cumulative IRI-expansion quota rejections).

#### Phase 2: `turtle.dart` & `trig.dart` Codecs, Buffered Stream Sinks, Docs & Bundle Isolation
*Phase 2 Checkpoint: `dart format --output=none --set-exit-if-changed .` and `dart analyze --fatal-infos` (from `/home/mark/Code/egm_rdf`), `dart doc --dry-run` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`), and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`) exit `0`.*

##### 8. [`./packages/rdf_dart/lib/src/codec/turtle_codec.dart`](../../packages/rdf_dart/lib/src/codec/turtle_codec.dart) (Create)
*   **Type / Scope**: Internal Turtle `Codec<Graph, String>` Implementation
*   **Rationale & Proposed Changes**: Imports `dart:convert`, `package:iri/iri.dart`, `../graph.dart`, `../model.dart`, `block_parser.dart`, and `canonical_writer.dart` (never `dataset.dart`, `trig_codec.dart`, or `line_parser.dart`). Implements `const TurtleCodec turtle`, `TurtleCodec` (`@override Graph decode(String encoded, {Iri? baseIri})`), `TurtleEncoder` (`preserveBlankNodeLabels = true`, `version`, `convert(Graph)`, `encodeTo(Graph, StringSink)`, and `startChunkedConversion` via `SingleValueEncoderSink<Graph>`), and `TurtleDecoder` (`baseIri`, `maxNestingDepth = 16384`, `maxInputLength = 134217728`, `maxDecodedIriLength = 32768`, single-argument `convert(String)`, `decodeInto(String, Graph, {Iri? baseIri})`, `startChunkedConversion` via `DocumentBufferingStringSink`, and runtime `RangeError.value` bounds validation).

##### 9. [`./packages/rdf_dart/lib/src/codec/trig_codec.dart`](../../packages/rdf_dart/lib/src/codec/trig_codec.dart) (Create)
*   **Type / Scope**: Internal TriG `Codec<Dataset, String>` Implementation
*   **Rationale & Proposed Changes**: Imports `dart:convert`, `package:iri/iri.dart`, `../dataset.dart`, `../graph.dart`, `../model.dart`, `block_parser.dart`, and `canonical_writer.dart` (never `turtle_codec.dart` or `line_parser.dart`). Implements `const TrigCodec trig`, `TrigCodec` (`@override Dataset decode(String encoded, {Iri? baseIri})`), `TrigEncoder` (`preserveBlankNodeLabels = true`, `version`, `convert(Dataset)`, `encodeTo(Dataset, StringSink)` writing `defaultGraph` statements followed by `<g> {\n  ...\n}\n` and `_:label {\n  ...\n}\n` blocks via `writeCanonicalSubject` and one dataset-wide `BlankNodeLabeler`, plus `startChunkedConversion` via `SingleValueEncoderSink<Dataset>`), and `TrigDecoder` (`baseIri`, `maxNestingDepth = 16384`, `maxInputLength = 134217728`, `maxDecodedIriLength = 32768`, single-argument `convert(String)`, `decodeInto(String, Dataset, {Iri? baseIri})`, `startChunkedConversion` via `DocumentBufferingStringSink`, and runtime `RangeError.value` bounds validation).

##### 10. [`./packages/rdf_dart/lib/turtle.dart`](../../packages/rdf_dart/lib/turtle.dart) (Create)
*   **Type / Scope**: Public Turtle Codec Barrel (`package:rdf_dart/turtle.dart`)
*   **Rationale & Proposed Changes**: Pure barrel (`library;` + `export 'src/codec/turtle_codec.dart' show TurtleCodec, TurtleDecoder, TurtleEncoder, turtle;`) documenting whole-document buffered stream fusion, `baseIri` usage (`Iri.parse` / `Iri.fromUri`), and minimal `0.3.0` encoding using backtick code spans for unimported symbols.

##### 11. [`./packages/rdf_dart/lib/trig.dart`](../../packages/rdf_dart/lib/trig.dart) (Create)
*   **Type / Scope**: Public TriG Codec Barrel (`package:rdf_dart/trig.dart`)
*   **Rationale & Proposed Changes**: Pure barrel (`library;` + `export 'src/codec/trig_codec.dart' show TrigCodec, TrigDecoder, TrigEncoder, trig;`) with library-level API documentation using backtick code spans for unimported symbols.

##### 12. [`./packages/rdf_dart/lib/src/model/blank_node.dart`](../../packages/rdf_dart/lib/src/model/blank_node.dart) (Modify)
*   **Type / Scope**: Blank-Node Model Documentation
*   **Rationale & Proposed Changes**: Updates `BlankNode.debugLabel` dartdoc to mention `` `package:rdf_dart/turtle.dart` `` and `` `package:rdf_dart/trig.dart` `` alongside `ntriples.dart` and `nquads.dart` (zero runtime behavior change).

##### 13. [`./packages/rdf_dart/lib/src/model/statement.dart`](../../packages/rdf_dart/lib/src/model/statement.dart) (Modify)
*   **Type / Scope**: Statement Model Documentation
*   **Rationale & Proposed Changes**: Updates `Triple.toString()` and `Quad.toString()` dartdoc to cross-reference `` `package:rdf_dart/turtle.dart` `` and `` `package:rdf_dart/trig.dart` `` alongside `ntriples.dart` and `nquads.dart` (zero runtime behavior change).

##### 14. [`./packages/rdf_dart/lib/src/graph.dart`](../../packages/rdf_dart/lib/src/graph.dart) (Modify)
*   **Type / Scope**: Graph Interface & Version Profile Documentation
*   **Rationale & Proposed Changes**: Updates `Graph` dartdoc to cross-reference `` `package:rdf_dart/turtle.dart` `` alongside `ntriples.dart`, and updates `RdfVersionProfile` dartdoc to cross-reference both `` `package:rdf_dart/turtle.dart` `` and `` `package:rdf_dart/trig.dart` `` alongside `ntriples.dart` and `nquads.dart` (zero runtime behavior change).

##### 15. [`./packages/rdf_dart/lib/src/dataset.dart`](../../packages/rdf_dart/lib/src/dataset.dart) (Modify)
*   **Type / Scope**: Dataset Interface Documentation
*   **Rationale & Proposed Changes**: Updates `Dataset` dartdoc to cross-reference `` `package:rdf_dart/trig.dart` `` alongside `nquads.dart` (zero runtime behavior change).

##### 16. [`./packages/rdf_dart/test/turtle_and_trig_codec_test.dart`](../../packages/rdf_dart/test/turtle_and_trig_codec_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Turtle & TriG Codec Integration Test Suite
*   **Rationale & Proposed Changes**: Verifies `turtle` and `trig` across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`:
    *   Protégé OWL ontology constructs (`<> a owl:Ontology`, `@prefix : <#> .`, nested `owl:Restriction` `[ ... ]` blocks, `20,000`-item flat `( ... )` lists at depth `1`, multi-line `"""..."""` string literals, and `+01`/`.5`/`123.E+1` lexical preservation).
    *   Schemed `<http://example.org/a/../b>` dot-segment preservation when `baseIri != null`, chained relative `@base`, eager `@prefix` resolution, `baseIri ?? decoder.baseIri` precedence on `decode`/`decodeInto`, and null-`baseIri` `FormatException`s across all 5 relative-IRI positions (`@base`, `@prefix`, statement `iri`, `^^<datatype>`, and TriG graph labels).
    *   Leading `U+FEFF` BOM diagnostic on `"\uFEFF@prefix ..."` vs. valid `\uFEFF:s` `PrefixedName`.
    *   RDF 1.2 nested `<< ... >>` without reifier leakage, alternating `~ :r` and `{| ... |}` sequences, `BlankNode`-named graph round-tripping in `TrigEncoder`, TriG `[\n # comment\n ] { ... }` vs. `[ :p :o ] .`, and empty `<g> {}` validation.
    *   1-byte/2-byte UTF-8 `utf8.decoder.fuse(...)` buffered stream decoding, `32,768`-code-unit batching `Encoder.startChunkedConversion` (`StateError` on second `add`), `depth = 15,000` nested container parsing/encoding without `StackOverflowError`, `maxNestingDepth = 0` rejection of `[ :p :o ]` vs. acceptance of `[]` and `()`, `maxInputLength` overflow, per-IRI `maxDecodedIriLength` overflow (`20,000`-unit `@prefix` + `15,000`-unit `p:local`), cumulative `@prefix`/`@base` expansion overflow, and release-mode `RangeError` checks.

##### 17. [`./packages/rdf_dart/test/tree_shaking_smoke_test.dart`](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart) (Modify)
*   **Type / Scope**: VM `dart2js` Bundle-Isolation Smoke Test
*   **Rationale & Proposed Changes**: Asserts `rdf_dart.dart` excludes `TurtleCodec` and `TrigCodec` alongside `NTriplesCodec` and `NQuadsCodec`, `ntriples.dart` excludes `TurtleCodec` and `TrigCodec`, and adds a `dart compile js -O1` smoke test for `package:rdf_dart/turtle.dart` verifying `TurtleCodec` is retained while `InMemoryDataset`, `UnmodifiableDatasetView`, `TrigCodec`, `NTriplesCodec`, `NQuadsCodec`, `IsomorphismComplexityException`, and `XsdFloatDatatype` are absent.

#### Phase 3: Self-Hosted W3C Manifest Generator, 843-Vector Conformance Suites, Packaging & Docs
*Phase 3 Checkpoint: Full Verification Plan below passes with zero warnings or errors.*

##### 18. [`./packages/rdf_dart/tool/generate_w3c_codec_tests.dart`](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart) (Modify)
*   **Type / Scope**: Self-Hosted Offline W3C Conformance Test Generator CLI
*   **Rationale & Proposed Changes**: Retires the ~400-line (`396`-line) bootstrap manifest scanner and replaces it with `package:rdf_dart/turtle.dart` (write-mode regeneration requires `https://github.com/w3c/rdf-tests` cloned at `/home/mark/Code/egm_rdf/specs/rdf-tests-main`):
    *   Decodes each of the 12 leaf `_SuiteSpec` manifests in a single pass via `turtle.decode(manifestText, baseIri: Iri.parse('https://w3c.github.io/rdf-tests/${suite.relativeManifestPath}'))` (no `mf:include` traversal; none of the 12 leaf manifests use `mf:include`), asserting that `mf:assumedTestBase`, when present, matches the manifest's `https://w3c.github.io/rdf-tests/.../` directory prefix.
    *   Queries the decoded `Graph` via `Graph.match` using `mf:` (`http://www.w3.org/2001/sw/DataAccess/tests/test-manifest#`: `Manifest`, `assumedTestBase`, `entries`, `name`, `action`, `result`) and `rdft:` (`http://www.w3.org/ns/rdftest#`: `TestTurtlePositiveSyntax`, `TestTurtleNegativeSyntax`, `TestTurtleEval`, `TestTrigPositiveSyntax`, `TestTrigNegativeSyntax`, `TestTrigEval` alongside Milestone 1's 6 `TestNTriples*`/`TestNQuads*` types), walks `mf:entries` RDF collections (`Rdf.first` / `Rdf.rest` / `Rdf.nil`), extracts short test IDs via `entryIri.iri.fragment!`, and strips `'https://w3c.github.io/rdf-tests/'` from resolved `mf:action` and `mf:result` `IriTerm`s to read UTF-8 files under `specsRoot` while retaining the full `https://w3c.github.io/rdf-tests/...` string as `actionIri`.
    *   Preserves byte-identical single-argument N-Triples (`145`) and N-Quads (`159`) generation (`--check` verified) and adds the 6 leaf W3C Turtle (`rdf/rdf11/rdf-turtle/manifest.ttl` = `313`, `rdf/rdf12/rdf-turtle/syntax/manifest.ttl` = `77`, `rdf/rdf12/rdf-turtle/eval/manifest.ttl` = `32`; `422` total) and TriG (`rdf/rdf11/rdf-trig/manifest.ttl` = `357`, `rdf/rdf12/rdf-trig/syntax/manifest.ttl` = `38`, `rdf/rdf12/rdf-trig/eval/manifest.ttl` = `26`; `421` total) suites (`843` new vectors; `1,147` total W3C vectors).
    *   Emits `baseIri: Iri.parse(actionIri)` across **all `843` Turtle and TriG tests** (`PositiveSyntax`, `NegativeSyntax`, and `Eval`—covering relative-IRI `PositiveSyntax` vectors such as `turtle-syntax-number-01.ttl`, `turtle-syntax-kw-01.ttl`, `turtle-syntax-datatypes-01.ttl`, and `trig-syntax-number-01.trig`), and for all `346` `Eval` vectors (`177` Turtle + `169` TriG) verifies isomorphism (`areGraphsIsomorphic` / `areDatasetsIsomorphic`) against `ntriples.decode(expectedNt)` / `nquads.decode(expectedNq)` plus encoder round-trip isomorphism (`codec.decode(codec.encode(actual))`).

##### 19. [`./packages/rdf_dart/test/w3c_turtle_test.dart`](../../packages/rdf_dart/test/w3c_turtle_test.dart) (Create — Generated)
*   **Type / Scope**: Generated Multi-Runtime W3C Turtle Conformance Suite
*   **Rationale & Proposed Changes**: Checked-in generated suite with W3C 3-Clause BSD attribution running all `422` official W3C RDF 1.1 (`313`) and RDF 1.2 (`77` `syntax` + `32` `eval`) Turtle tests (each invoked with `baseIri: Iri.parse(actionIri)`) and `177` round-trip encode isomorphism checks across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 20. [`./packages/rdf_dart/test/w3c_trig_test.dart`](../../packages/rdf_dart/test/w3c_trig_test.dart) (Create — Generated)
*   **Type / Scope**: Generated Multi-Runtime W3C TriG Conformance Suite
*   **Rationale & Proposed Changes**: Checked-in generated suite with W3C 3-Clause BSD attribution running all `421` official W3C RDF 1.1 (`357`) and RDF 1.2 (`38` `syntax` + `26` `eval`) TriG tests (each invoked with `baseIri: Iri.parse(actionIri)`) and `169` round-trip encode isomorphism checks across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 21. [`./packages/rdf_dart/.pubignore`](../../packages/rdf_dart/.pubignore) (Modify)
*   **Type / Scope**: Pub Package Archive Exclusion Rules
*   **Rationale & Proposed Changes**: Adds `test/w3c_turtle_test.dart` and `test/w3c_trig_test.dart` alongside `test/w3c_ntriples_test.dart` and `test/w3c_nquads_test.dart` so generated W3C test corpora remain excluded from published `pub.dev` archives while running in CI.

##### 22. [`./packages/rdf_dart/pubspec.yaml`](../../packages/rdf_dart/pubspec.yaml) (Modify)
*   **Type / Scope**: Package Manifest (`package:rdf_dart`)
*   **Rationale & Proposed Changes**: Updates `version` from `0.2.0` to `0.3.0` and updates `description` to include tree-shakeable W3C RDF 1.2 N-Triples, N-Quads, Turtle, and TriG codecs (keeping the existing 5 `topics` entries).

##### 23. [`./packages/rdf_dart/CHANGELOG.md`](../../packages/rdf_dart/CHANGELOG.md) (Modify)
*   **Type / Scope**: Package Release Notes
*   **Rationale & Proposed Changes**: Prepends the `## 0.3.0` release entry documenting `package:rdf_dart/turtle.dart`, `package:rdf_dart/trig.dart`, W3C RDF 1.1/1.2 `843`-vector conformance (`346` evaluation round-trips), heap-stack recursion safety, input and per-IRI/cumulative IRI quotas, relative-only `baseIri` resolution, and minimal whole-collection encoders.

##### 24. [`./packages/rdf_dart/example/rdf_dart_example.dart`](../../packages/rdf_dart/example/rdf_dart_example.dart) (Modify)
*   **Type / Scope**: Runnable Package Example
*   **Rationale & Proposed Changes**: Adds an end-to-end RDF 1.2 Turtle and TriG example (`@prefix`, `@base`, `[...]`, `(...)`, `<<...>>`, `{|...|}`, and `<g> { ... }`) alongside N-Triples, N-Quads, and `findDatasetIsomorphism`.

##### 25. [`./packages/rdf_dart/README.md`](../../packages/rdf_dart/README.md) (Modify)
*   **Type / Scope**: Package Documentation (`package:rdf_dart`)
*   **Rationale & Proposed Changes**: Adds `turtle.dart` and `trig.dart` usage sections (`baseIri: Iri.fromUri(...)`, buffered stream fusion vs. line-streaming `ntriples`/`nquads`, minimal `0.3.0` encoder output notes, resource-quota parameters, and isolated barrel tree-shaking).

##### 26. [`./README.md`](../../README.md) (Modify)
*   **Type / Scope**: Workspace Root Documentation
*   **Rationale & Proposed Changes**: Updates `package:rdf_dart`'s description in the workspace packages table to include Turtle and TriG codecs (`0.3.0`) and registers [`docs/designs/rdf_dart_turtle_trig.md`](./rdf_dart_turtle_trig.md) under `## Design Documents`.

### Verification Plan

*   **Dependency Resolution & Codegen Drift Check**:
    *   `dart pub get` (from `/home/mark/Code/egm_rdf`)
    *   `dart run tool/generate_w3c_codec_tests.dart --check` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`; verifies zero drift across all `1,147` generated W3C tests when `/home/mark/Code/egm_rdf/specs/rdf-tests-main`—cloned from `https://github.com/w3c/rdf-tests`—is present, and exits `0` with a `stderr` skip notice when absent)
*   **Formatting, Static Analysis & Documentation Validation**:
    *   `dart format --output=none --set-exit-if-changed .` (from `/home/mark/Code/egm_rdf`)
    *   `dart analyze --fatal-infos` (from `/home/mark/Code/egm_rdf`)
    *   `dart doc --dry-run` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`)
*   **Multi-Runtime Unit, Conformance & Tree-Shaking Tests**:
    *   `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`, verifying all unit, Protégé ontology, `15,000`-depth container, `dart2js -O1` tree-shaking, `304` N-Triples/N-Quads, and `843` Turtle/TriG W3C conformance and `346` round-trip isomorphism tests)
*   **Line & Branch Coverage (Publish Dry-Run Deferred)**:
    *   `dart test --branch-coverage --coverage-path=coverage/lcov.info` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`), verifying `LH / LF >= 0.95` and `BRH / BRF >= 0.95` across `SF:lib/turtle.dart`, `SF:lib/trig.dart`, `SF:lib/src/diagnostics.dart`, and `SF:lib/src/codec/*.dart` (`dart pub publish --dry-run` remains deferred until workspace dependencies `package:iri` `1.0.0` and `package:xsd` `1.0.0` are published to `pub.dev`)

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
