# Foundational W3C RDF 1.2 Data Model, Graph & Dataset Package (`package:rdf_dart`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-17

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Specifies the foundational `package:rdf_dart` data model, vocabularies, indexed `Graph`/`Dataset` collections, and `isomorphism.dart` (`0.1.0`, paired with `0.2.0` line codecs in [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)). Subsequent milestones extended `packages/rdf_dart` through `0.3.0` ([rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md): `turtle.dart` and `trig.dart`), `0.4.0` ([rdf_dart_reasoner.md](./rdf_dart_reasoner.md) and [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md): `xsd: ^1.1.0`, `rdfs` topic, `reasoner.dart`, `RdfDatatype.json`, extracted [hash30.dart](../../packages/rdf_dart/lib/src/hash30.dart) re-exported by [signature.dart](../../packages/rdf_dart/lib/src/isomorphism/signature.dart), `formatDiagnosticExcerpt` in [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), `isRdfContainerMembershipIri` in [iris.dart](../../packages/rdf_dart/lib/src/vocab/iris.dart), and `tool/w3c_test_codegen.dart`), and `0.5.0` ([rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md): standalone `canonicalization.dart` and `crypto: ^3.0.0`; plus [sparql_gsp.md](./sparql_gsp.md) and [sparql_protocol.md](./sparql_protocol.md): public export of `formatDiagnosticExcerpt`, `findUnpairedSurrogateOffset`, and `writeNTriplesString` from [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart), `%2F%2F***%40` percent-encoded authority redaction and whitespace/SPARQL delimiter termination in [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), and [diagnostics_test.dart](../../packages/rdf_dart/test/diagnostics_test.dart)).

The World Wide Web Consortium (W3C) Resource Description Framework (RDF) represents structured data as directed, labeled graphs of three-part statements called **triples**—each consisting of a **subject** (the entity being described), a **predicate** (the property or relationship), and an **object** (the target entity, typed value, or quoted statement)—and groups named collections of graphs into **datasets**. Version 1.2 of the W3C RDF specification ([RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html)) extends RDF 1.1 with two core data-model capabilities: **directional language-tagged strings** (attaching an initial `ltr` or `rtl` text direction alongside a language tag for bidirectional scripts such as Arabic and Hebrew) and **triple terms** (quoting a triple in the object slot of another triple to attach provenance, timestamps, or confidence scores to individual statements).

This document specifies `package:rdf_dart` (`packages/rdf_dart`), the third foundational package in the `egm_rdf` Dart Pub Workspace ([pubspec.yaml](../../pubspec.yaml)) alongside `package:iri` ([iri.md](./iri.md)) and `package:xsd` ([xsd.md](./xsd.md)). `package:rdf_dart` provides the W3C RDF 1.2 in-memory abstract data model, standard `rdf:`, `rdfs:`, and `xsd:` vocabulary catalogs, synchronous `Graph` and `Dataset` interfaces with indexed in-memory implementations (`InMemoryGraph` and `InMemoryDataset`), and a standalone blank-node isomorphism solver (`package:rdf_dart/isomorphism.dart`). It runs identically across the Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`), depending exclusively on workspace `package:iri` and `package:xsd` with zero third-party runtime dependencies and zero bundled lookup-table assets.

### Impact, Cost, and Milestone Scope

*   **Who Consumes This Package:** Dart and Flutter applications modeling linked data or knowledge graphs in memory, as well as every planned downstream package in this workspace—concrete syntax codecs (`N-Triples`, `N-Quads`, `Turtle`, `TriG`, `RDF/XML`, `JSON-LD 1.1`), W3C RDF Dataset Canonicalization (`RDF-C 1.0`), parameterized D-entailment / RDFS 1.2 / OWL 2 profile reasoners, and SPARQL 1.2 query processors.
*   **Resource & Bundle Footprint:** Zero native FFI hooks, zero network calls, and `0 KB` of external Unicode or IANA subtag tables. Isolating blank-node isomorphism in `package:rdf_dart/isomorphism.dart` and keeping registry-wide `XsdDatatypes` lookups off core `IriTerm` and `Literal.string`/`Literal.typed`/`Literal.lang` paths ensures web and WebAssembly applications retain only the XSD codecs and graph operations they import.
*   **Timeline & Staged Delivery:** Single-engineer implementation partitioned into four incremental, buildable phases within this milestone (workspace scaffolding & `LanguageTag`, term/vocabulary/XSD model, indexed `Graph`/`Dataset` collections, and bounded blank-node isomorphism & docs), preceding concrete syntax parsers so downstream codecs target a single verified data model.

## The Problem

Existing Dart RDF packages on `pub.dev`—including `package:rdf` (`1.0.0`, `anusii/rdf`), `package:rdflib` (`0.2.12`), and `package:locorda_rdf_core` (`0.12.3`, formerly `package:rdf_core`)—as well as ad-hoc representations built on `dart:core` collections, lack W3C RDF 1.2 conformance and multi-runtime Dart guarantees in five areas:

1.  **Missing W3C RDF 1.2 Data-Model Primitives and Compile-Time Position Safety:**
    Existing `pub.dev` libraries target RDF 1.1 only: none model RDF 1.2 directional language-tagged strings (`rdf:dirLangString` with mandatory `ltr` or `rtl` base direction), RDF 1.2 object-position `TripleTerm`s (`<<( s p o )>>`), W3C RDF 1.2 Section 2.1 version profiles (`1.1`, `1.2-basic`, `1.2`), or the new RDF 1.2 / RDFS 1.2 vocabulary terms (`rdf:reifies`, `rdf:CompoundLiteral`, `rdf:language`, `rdf:direction`, `rdfs:Proposition`). Libraries that collapse all terms into a flat base class also defer term-position checks (such as preventing literals or quoted triples from appearing as subjects or predicates) to runtime exceptions rather than enforcing them at compile time through Dart 3 `sealed` types.
2.  **Incompatible IRI, String, Language-Tag, and XSD Invariants:**
    Existing Dart RDF models wrap `dart:core` `Uri` (which normalizes case, strips `:80` ports, collapses dot segments, and rejects RFC 6874 IPv6 `%25` zone IDs—merging distinct RDF nodes) and lack post-facet XSD 1.1 value codecs. In addition, W3C RDF 1.2 Concepts defines three lexical boundaries that differ from Dart's `String` and `Locale` types:
    *   **RDF Strings (§2.2):** Every literal lexical string must consist of Unicode scalar values, rejecting unpaired UTF-16 surrogates (`0xD800..0xDFFF`) while *permitting* `U+0000` and `U+FFFE..U+FFFF` (which XML 1.1 `xsd:string` classifies as semantically ill-typed rather than syntactically malformed).
    *   **Case-Insensitive BCP 47 Language Tags (§3.4):** Unlike RDF 1.1, RDF 1.2 makes ASCII case-insensitive language-tag equality normative in the abstract data model (`"chat"@fr == "chat"@FR`) and requires RFC 5646 Section 2.2.9 well-formedness (matching the Section 2.1 ABNF grammar, including all 26 grandfathered tags) without UTS #35 subtag aliasing (`iw` to `he`).
    *   **Syntactic vs. Semantic Literal Equality (§3.4.2):** RDF graphs must preserve `"1"^^xsd:integer` and `"01"^^xsd:integer` as distinct terms and accept ill-typed literals (`"abc"^^xsd:int`) without throwing during graph construction, while providing datatype-checked conversion to Dart values when requested.
3.  **Blank-Node String-Label Collisions Across Graphs:**
    Under W3C RDF 1.2 Concepts Section 3.5, blank nodes (anonymous local nodes without global IRIs) have no persistent string identifier: `_:b0` parsed from two separate documents denotes two distinct blank nodes. Libraries that define `BlankNode('b0') == BlankNode('b0')` by label silently merge unrelated anonymous nodes whenever two graphs are combined in memory.
4.  **Unindexed Scans, `Dataset` Query Ambiguities, and Mutable Equality Bugs:**
    Representing a graph as a flat `Set<Triple>` degrades every subject/predicate/object pattern lookup into an `O(N)` full-graph scan. On `Dataset`s, overloading a nullable `graphName` parameter in pattern queries (`null` meaning *default graph* on `Quad` vs. *match any graph* in a query) causes cross-graph query ambiguity or unintended deletions, while overriding `operator ==` and `hashCode` on mutable `Graph` or `Dataset` collections corrupts Dart `Set` and `Map` hash buckets whenever triples are added or removed.
5.  **Package Registry Collisions, Isomorphism Complexity, and Web Bundle Cost:**
    Both `package:rdf` and `package:rdf_core` are already claimed by third parties on `pub.dev`, blocking publication under those names. Testing RDF equivalence across graphs containing blank nodes requires blank-node graph and dataset isomorphism (RDF 1.2 Concepts Sections 3.7 and 4.1), where unbounded backtracking can stall single-threaded VM isolates and browser event loops in factorial `O(B!)` time on symmetric blank-node graphs (*Dataset Poisoning*, RDF 1.2 Concepts Appendix E). Placing isomorphism methods directly on `Graph` or `Dataset` interfaces also prevents web compilers from tree-shaking the solver out of applications that do not call it.

## Goals

*   **Publishable Multi-Runtime Workspace Package:** Establish `packages/rdf_dart` (`package:rdf_dart`, established at `0.1.0` and extended to `0.2.0` by [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)) in the `egm_rdf` workspace (`sdk: ^3.14.0`) depending exclusively on `package:iri` and `package:xsd`, passing `dart analyze --fatal-infos` and identical unit test suites across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Compile-Time-Safe W3C RDF 1.2 Term & Statement Model:** Enforce non-generalized RDF 1.2 term positions via a `sealed class RdfTerm` hierarchy (`sealed class RdfSubject extends RdfTerm` implemented only by `IriTerm` and reference-identity `BlankNode`; syntactic `Literal`; and dedicated object-position `TripleTerm` wrapping `Triple`), paired with `Triple`, `Quad`, and `isGround` predicates.
*   **Spec-Conformant `Literal`, `LanguageTag`, and Tree-Shakeable XSD Integration:** Reject unpaired UTF-16 surrogates on `Literal.lexicalForm` while permitting `U+0000` and `U+FFFE..U+FFFF`. Implement zero-dependency RFC 5646 Sections 2.1 and 2.2.9 ABNF well-formed `LanguageTag` validation (`[start, end)` slice parsing, full-slice matching on all 26 grandfathered tags, and normative RDF 1.2 ASCII case-insensitive equality/hashing) alongside lowercase `BaseDirection` (`ltr` | `rtl`). Provide canonical `package:xsd` value constructors and subtype-checked `XsdDatatype<T>` decoding without pulling `XsdDatatypes` into core syntactic constructors.
*   **Complete RDF 1.2, RDFS 1.2, and XSD 1.1 Vocabulary Catalogs:** Expose `RdfIris`/`Rdf`, `RdfsIris`/`Rdfs`, and `Xsd` catalogs providing both `const String` IRI constants (for `switch` pattern matching) and lazy `IriTerm` singletons across all normative RDF 1.2, RDFS 1.2, and 39 RDF-compatible XSD 1.1 terms (including `Rdf.li(int index)`).
*   **Synchronous `Graph` & `Dataset` Interfaces with Lazy Pattern Indexing:** Define synchronous `abstract interface class Graph` and `Dataset` contracts backed by `InMemoryGraph`, `InMemoryDataset`, `UnmodifiableGraphView`, and `UnmodifiableDatasetView`. Support all 8 `(s?, p?, o?)` triple patterns via an eager `SPO` index and lazily materialized `POS`/`OSP` indexes, `O(1)` `isGround` and W3C Section 2.1 `RdfVersionProfile` (`minimumProfile`) tracking for concrete syntax `VERSION` directives and HTTP headers, auto-pruned empty named graphs, 3-state `GraphTarget` quad selectors, `Object` identity on `operator ==`, and `O(N)` `containsSameTriples` / `containsSameQuads`.
*   **Tree-Shakeable, Bounded Blank-Node Isomorphism (`package:rdf_dart/isomorphism.dart`):** Deliver standalone W3C RDF 1.2 Section 3.7 Graph and Section 4.1 Dataset isomorphism functions (`areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, `findDatasetIsomorphism`) supporting nested `TripleTerm`s and blank-node dataset graph names, 1-WL color refinement, connected-component bucket pairing, witness `Map<BlankNode, BlankNode>` output, and a configurable `maxBacktrackSteps` cap.
*   **Mid-Term & Final Verification Exams:**
    *   *Mid-Term Exam:* Term, `Literal`, `LanguageTag`, and vocabulary modules pass 100% of W3C RDF 1.1/1.2 literal, surrogate, directional-language, and negative term-position test vectors ported from `specs/rdf-tests-main/` across VM, `dart2js`, and `dart2wasm`, while a minimal `dart2js -O1` program constructing untyped/integer triples and `Xsd.dateTime` retains zero XSD float or calendar codec classes in its compiled output.
    *   *Final Exam:* Full `Graph`, `Dataset`, and `isomorphism.dart` suites pass all 8 triple-pattern routing invariants, concurrent-modification and unmodifiable-view isolation checks, deep `TripleTerm` chains (`depth >= 10,000`) without `StackOverflowError`, and W3C blank-node/triple-term/dataset isomorphism vectors plus bounded `IsomorphismComplexityException` termination on adversarial regular blank-node graphs across all three Dart runtimes.

## Non-Goals

*   **Prefix/Block & External-Format RDF Syntax Codecs (`Turtle`, `TriG`, `RDF/XML`, `JSON-LD 1.1`):** Line-oriented W3C RDF 1.2 `N-Triples` and `N-Quads` codecs are specified in companion design [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md) (`package:rdf_dart` `0.2.0`); stateful `Turtle` and `TriG` codecs as well as `RDF/XML` and `JSON-LD 1.1` remain deferred to subsequent milestones/packages.
*   **Asynchronous or Resource-Closing Persistent Stores on `Graph` / `Dataset`:** `Future`/`Stream`-based query APIs, `close()` lifecycle methods, and transaction boundaries (needed by web IndexedDB or remote HTTP SPARQL Graph Stores) are excluded from `Graph` and `Dataset`; asynchronous stores belong behind a dedicated async store abstraction in a future package.
*   **Generalized RDF Positions and SPARQL Pattern Variables:** Allowing literals or triple terms as subjects, allowing blank nodes or literals as predicates, or adding query variables inside `sealed class RdfTerm` is excluded so W3C RDF 1.2 data-model invariants hold at compile time.
*   **Retaining Empty Named Graphs in `Dataset`:** Tracking empty named graphs after their last triple is removed (relevant only to optional stateful SPARQL Update `CREATE GRAPH`, not W3C RDF 1.2 quad or TriG dataset evaluation) is excluded.
*   **Lexical Validation of `rdf:JSON`, `rdf:HTML`, and `rdf:XMLLiteral` in Core `rdf_dart.dart`:** `package:rdf_dart/rdf_dart.dart` exposes their vocabulary `IriTerm` and `String` constants (`Rdf.json`, `Rdf.html`, `Rdf.xmlLiteral`) while keeping `Literal` purely syntactic without bundling RFC 8259 / RFC 7493 (I-JSON) parsers or WHATWG HTML/DOM `DocumentFragment.isEqualNode` validators (RDF 1.2 Concepts Appendix A.2 and A.3). Semantic `rdf:JSON` validation and value equivalence are provided separately in `package:rdf_dart/reasoner.dart` (see [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)).
*   **`RDF-C 1.0` SHA-256 Canonicalization, Entailment Engines, and IANA Language Registries in `rdf_dart.dart`:** Cryptographic blank-node canonicalization (`RDFC-1.0`, subsequently added as standalone barrel `package:rdf_dart/canonicalization.dart` in `0.5.0` per [rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md)), parameterized D-entailment / RDFS 1.2 inference engines (subsequently added in `package:rdf_dart/reasoner.dart` in `0.4.0` per [rdf_dart_reasoner.md](./rdf_dart_reasoner.md)), and IANA Language Subtag Registry validation or deprecated-subtag aliasing are out of scope for this core data-model specification.

## Open Questions

*   None. (`package:rdf_dart` shipped its initial core data-model release at `0.1.0` and added `ntriples.dart` / `nquads.dart` in `0.2.0` per [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md); `package:rdf_dart/rdf_dart.dart` re-exports `package:iri/iri.dart` and `package:xsd/xsd.dart` alongside its own types.)

## Critical User Journeys (CUJs)

### CUJ 1: Modeling Compile-Time-Safe RDF 1.2 Statements, Directional Language Strings, and Reified Triple Terms

*   **Given**: A Dart application on `vm`, `dart2js`, or `dart2wasm` models multilingual book metadata and provenance annotations using `package:rdf_dart/rdf_dart.dart`—including valid Arabic right-to-left titles (`"تصميم مواقع الويب"@ar--rtl`), case-varied language tags (`"chat"@FR` vs. `"chat"@fr`), nested quoted `TripleTerm` assertions, and malformed inputs (unpaired UTF-16 surrogates `"\uD800"`, invalid BCP 47 tags `"hello"@1` or `"hello"@cantbethislong`, uppercase direction `"hello"@en--LTR`, or `"text"^^rdf:langString` without a language tag).
*   **When**: The caller constructs `IriTerm`, `BlankNode`, `Literal`, `Triple`, and `TripleTerm` instances (`triple.toTerm()`), inserts them into a `Graph`, and pattern-matches over `RdfTerm` and `RdfSubject` with Dart 3 `switch` expressions.
*   **Then**: Valid statements compile and deduplicate `"chat"@FR` and `"chat"@fr` as identical RDF 1.2 terms; invalid term positions (such as passing a `Literal` or `TripleTerm` as a `Triple` subject or predicate) fail to compile; malformed UTF-16 surrogates, language tags, base directions, or bare `rdf:langString`/`rdf:dirLangString` datatypes throw `FormatException` with escaped diagnostics; and exhaustive `switch` expressions over `RdfSubject` (`IriTerm | BlankNode`) and `RdfTerm` (`IriTerm | BlankNode | Literal | TripleTerm`) require no wildcard default branch.

### CUJ 2: Converting Typed Dart Values to and from Syntactic RDF Literals

*   **Given**: A caller holds domain values (`42`, `BigInt.parse("18446744073709551615")`, `XsdDecimal.parse("25.00")`, `double.infinity`, `XsdDateTime`) alongside raw RDF literals parsed or constructed syntactically—including non-canonical `"025"^^xsd:integer`, `"1"^^xsd:byte`, ill-typed `"abc"^^xsd:int`, ill-typed subtype `"999"^^xsd:byte`, and `"a\u0000b"^^xsd:string`.
*   **When**: The caller encodes Dart values via `Literal.integer(42)`, `Literal.double(double.infinity)`, or `Literal.fromXsd(value, datatype)`, inserts syntactic literals into a `Graph`, and decodes literals via `literal.tryDecode(XsdDatatypes.integer)` vs. `literal.tryDecode(XsdDatatypes.int, allowSubtypes: true)` vs. `literal.tryDecode(XsdDatatypes.boolean)`.
*   **Then**: Typed constructors emit canonical XSD lexical forms (`"42"^^xsd:integer`, `"25"^^xsd:decimal`, `"INF"^^xsd:double`); syntactic construction preserves `"025"^^xsd:integer != "25"^^xsd:integer` and accepts ill-typed `"abc"^^xsd:int` and `"\u0000"^^xsd:string` without throwing; `tryDecode(XsdDatatypes.int, allowSubtypes: true)` returns `1` on `"1"^^xsd:byte` yet returns `null` on ill-typed `"999"^^xsd:byte`; `tryDecode(XsdDatatypes.boolean)` on `"1"^^xsd:integer` returns `null`; and web builds that do not invoke `allowSubtypes: true` or unused `XsdDatatypes` members tree-shake unreferenced XSD codecs.

### CUJ 3: Querying Indexed In-Memory Graphs and Quad-Consistent Datasets Through Safe Views

*   **Given**: An application populates an `InMemoryDataset` with default-graph triples and named graphs keyed by both `IriTerm`s and `BlankNode`s, inspects `dataset.minimumProfile` and `dataset.isGround`, exposes `dataset.asUnmodifiable()` to downstream readers, queries `(subject?, predicate?, object?)` and `GraphTarget` (`all`, `defaultGraph`, `named(g)`) patterns—including `(S, null, O)`—and later removes the last quad from a named graph `g`.
*   **When**: Readers query `match(...)` / `matchQuads(...)` and attempt to mutate `unmodifiableDataset.defaultGraph.add(triple)`, while the owner mutates the underlying dataset.
*   **Then**: All 8 triple-pattern shapes resolve via `SPO` or lazily materialized `POS`/`OSP` indexes without scanning unrelated triples; `GraphTarget.defaultGraph` queries strictly the default graph without leaking named-graph quads; removing the last quad from `g` automatically prunes `g` from `namedGraphNames` while any retained `dataset.namedGraph(g)` view stays live across subsequent insertions; mutating any sub-graph obtained from `UnmodifiableDatasetView` throws `UnsupportedError`; and mutating a `Graph` or `Dataset` during active `match` or `quads` iteration throws `ConcurrentModificationError`.

### CUJ 4: Verifying Blank-Node Graph and Dataset Isomorphism in Tests and Sync Pipelines

*   **Given**: Two separately constructed `Graph`s or `Dataset`s containing distinct `BlankNode()` heap instances—including blank nodes shared across `defaultGraph` and named-graph keys, disconnected 1-WL-equivalent blank-node components, blank nodes nested inside deep `TripleTerm` chains, and an adversarial non-isomorphic regular blank-node graph pair—are compared using `package:rdf_dart/isomorphism.dart`.
*   **When**: The caller invokes `findGraphIsomorphism(g1, g2)` or `areDatasetsIsomorphic(d1, d2, maxBacktrackSteps: 50000)`.
*   **Then**: Structurally equivalent graphs and datasets return a verified `Map<BlankNode, BlankNode>` bijection `M` (`areDatasetsIsomorphic == true`) even though `g1 == g2` (`Object` identity) and `g1.containsSameTriples(g2)` (same `BlankNode` instances) are both `false`; non-isomorphic structures return `null` (`false`); and adversarial symmetric inputs exceeding `maxBacktrackSteps` throw `IsomorphismComplexityException` rather than hanging the isolate or browser tab.

## Technical Plan (Architecture)

### 1. Workspace, Entry Points, and Acyclic Module Graph

The root workspace ([pubspec.yaml](../../pubspec.yaml)) registers `packages/rdf_dart` (`package:rdf_dart`, `version: 0.2.0`, `sdk: ^3.14.0`, `resolution: workspace`), inheriting the workspace analyzer rules ([analysis_options.yaml](../../analysis_options.yaml): `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true`, `implementation_imports: error`, `prefer_final_locals: true`, `public_member_api_docs: true`). `packages/rdf_dart` declares runtime dependencies exclusively on `iri: ^1.0.0` and `xsd: ^1.0.0` and exposes two core data-model and isomorphism entry points (alongside standalone [ntriples.dart](../../packages/rdf_dart/lib/ntriples.dart) and [nquads.dart](../../packages/rdf_dart/lib/nquads.dart) codec entry points added in `0.2.0` per [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)):

1.  **[rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) (Primary Barrel):** Exports `package:rdf_dart`'s core RDF 1.2 abstract data model, `LanguageTag` and `BaseDirection`, `RdfIris`/`Rdf`, `RdfsIris`/`Rdfs`, and `Xsd` vocabulary catalogs, synchronous `Graph` / `Dataset` interfaces (`RdfVersionProfile`, `InMemoryGraph`, `InMemoryDataset`, `UnmodifiableGraphView`, `UnmodifiableDatasetView`, `GraphTarget`), and `formatDiagnosticExcerpt`, `findUnpairedSurrogateOffset`, and `writeNTriplesString` (added to the public barrel for [sparql_gsp.md](./sparql_gsp.md) and [sparql_protocol.md](./sparql_protocol.md)), and re-exports `package:iri/iri.dart` and `package:xsd/xsd.dart` so applications importing `package:rdf_dart/rdf_dart.dart` can reference `Iri`, `XsdDatatypes`, `XsdDecimal`, `XsdDateTime`, and `XsdValueKey` without triggering `depend_on_referenced_packages` lint warnings.
2.  **[isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart) (Tree-Shakeable Isomorphism Entry Point):** Exports standalone W3C RDF 1.2 Section 3.7 and Section 4.1 blank-node isomorphism functions (`areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, `findDatasetIsomorphism`) and `IsomorphismComplexityException` without wiring solver references into `Graph` or `Dataset`.

Because Dart 3 requires all direct subtypes of a `sealed` class to reside in the **same Dart library**, `RdfTerm`, `RdfSubject`, `IriTerm`, `BlankNode`, `Literal`, `TripleTerm`, `Triple`, and `Quad` share a single library ([model.dart](../../packages/rdf_dart/lib/src/model.dart)) split across `part` files. Placing `const String` IRI catalogs (`RdfIris`, `RdfsIris`) in a zero-dependency leaf module ([iris.dart](../../packages/rdf_dart/lib/src/vocab/iris.dart)) below `lib/src/model.dart` while `IriTerm` catalogs (`Rdf`, `Rdfs`, `Xsd`) import `lib/src/model.dart` from above keeps the package module graph strictly acyclic:

```mermaid
flowchart TD
    subgraph Workspace["Dart Pub Workspace (/home/mark/Code/egm_rdf)"]
        PkgIri["packages/iri (package:iri 1.0.0)"]
        PkgXsd["packages/xsd (package:xsd 1.0.0)"]
        subgraph PkgRdf["packages/rdf_dart (package:rdf_dart 0.2.0 — Core Model & Isomorphism)"]
            MainBarrel["lib/rdf_dart.dart (Core Barrel + iri & xsd Re-Exports)"]
            IsoBarrel["lib/isomorphism.dart (Standalone Isomorphism Entry Point)"]
            Model["lib/src/model.dart + part files (Sealed RdfTerm, RdfSubject, IriTerm, BlankNode, Literal, TripleTerm, Triple, Quad)"]
            LangTag["lib/src/language_tag.dart (RFC 5646 §2.1/§2.2.9 LanguageTag & BaseDirection)"]
            VocabIris["lib/src/vocab/iris.dart (Leaf const String Catalogs: RdfIris, RdfsIris)"]
            VocabTerms["lib/src/vocab/*_vocab.dart (Lazy IriTerm Catalogs: Rdf, Rdfs, Xsd)"]
            GraphMod["lib/src/graph.dart (RdfVersionProfile, Graph, InMemoryGraph, UnmodifiableGraphView)"]
            DatasetMod["lib/src/dataset.dart (Dataset, InMemoryDataset, UnmodifiableDatasetView, GraphTarget)"]
            Diag["lib/src/diagnostics.dart (UTF-16 Scalar Check, Bidi-Escaped Excerpts & N-Triples Debug Formatter)"]
            IsoEngine["lib/src/isomorphism/ (1-WL Color Refinement, Component Buckets & Bounded Backtracker)"]

            MainBarrel --> Model
            MainBarrel --> LangTag
            MainBarrel --> VocabIris
            MainBarrel --> VocabTerms
            MainBarrel --> GraphMod
            MainBarrel --> DatasetMod
            MainBarrel --> Diag
            MainBarrel --> PkgIri
            MainBarrel --> PkgXsd

            IsoBarrel --> IsoEngine
            IsoEngine --> GraphMod
            IsoEngine --> DatasetMod
            IsoEngine --> Model

            DatasetMod --> GraphMod
            DatasetMod --> Model
            GraphMod --> Model
            VocabTerms --> Model
            VocabTerms --> VocabIris
            VocabTerms --> PkgXsd
            Model --> LangTag
            Model --> VocabIris
            Model --> Diag
            Model --> PkgIri
            Model --> PkgXsd
            LangTag --> Diag
        end
    end
```

### 2. Core Sealed `RdfTerm` Hierarchy and Statement Signatures

[model.dart](../../packages/rdf_dart/lib/src/model.dart) and [language_tag.dart](../../packages/rdf_dart/lib/src/language_tag.dart) expose the following public types and signatures (files defining members named `int` or `double` import both `import 'dart:core';` and `import 'dart:core' as core;` so `core.int` and `core.double` remain accessible alongside implicit `dart:core` types):

```dart
/// Initial text direction for RDF 1.2 directional language-tagged strings (§3.4).
enum BaseDirection {
  ltr('ltr'),
  rtl('rtl');

  final String value;
  const BaseDirection(this.value);

  /// Parses strictly lowercase 'ltr' or 'rtl'; throws FormatException otherwise.
  static BaseDirection parse(String input, [int start = 0, int? end]);
  static BaseDirection? tryParse(String input, [int start = 0, int? end]);

  @override
  String toString() => value;
}

/// Well-formed BCP 47 language tag (RFC 5646 §2.1 & §2.2.9) with RDF 1.2
/// ASCII case-insensitive equality, hashing, and ordering.
final class LanguageTag implements Comparable<LanguageTag> {
  /// Preserves the caller's validated subtag casing (e.g., 'en-GB').
  final String value;

  static LanguageTag parse(String input, [int start = 0, int? end]);
  static LanguageTag? tryParse(String input, [int start = 0, int? end]);

  /// Returns the canonical all-lowercase ASCII form (e.g., 'en-gb') required
  /// by W3C Canonical N-Triples / N-Quads and RDF-C 1.0.
  String toLowerCase();

  @override
  int compareTo(LanguageTag other);
  @override
  bool operator ==(Object other);
  @override
  int get hashCode;
  @override
  String toString(); // Returns value.
}

/// Root of the closed W3C RDF 1.2 term hierarchy (§3.2).
/// Valid in the object slot of every Triple and Quad.
sealed class RdfTerm {
  const RdfTerm();

  /// True iff no BlankNode appears in this term (or recursively in a TripleTerm).
  bool get isGround;
}

/// Closed union of RDF terms permitted as Triple subjects and Dataset graph names
/// (IriTerm | BlankNode) under W3C RDF 1.2 Concepts §3.1 and §4.
sealed class RdfSubject extends RdfTerm {
  const RdfSubject();
}

/// Alias for RDF terms valid as Dataset and Quad graph names (§4).
typedef RdfGraphName = RdfSubject;

/// RDF IRI term (§3.3) wrapping a validated package:iri [Iri].
final class IriTerm extends RdfSubject implements Comparable<IriTerm> {
  final Iri iri;

  const IriTerm(this.iri);

  factory IriTerm.parse(String input, [int start = 0, int? end]);
  static IriTerm? tryParse(String input, [int start = 0, int? end]);
  factory IriTerm.fromUri(Uri uri);

  String get value => iri.value;

  @override
  bool get isGround => true;

  /// Delegates to Iri.compareTo (Unicode scalar code-point order).
  @override
  int compareTo(IriTerm other);
  @override
  bool operator ==(Object other);
  @override
  int get hashCode;
  @override
  String toString(); // Diagnostic N-Triples 1.2 form: '<escaped-iri>' (UCHAR \uXXXX / \UXXXXXXXX)
}

/// Anonymous local RDF blank node (§3.5) with opaque object-reference identity.
final class BlankNode extends RdfSubject {
  /// Optional non-semantic hint used for human-readable debug [toString]
  /// output and preserved by default when unclaimed during concrete syntax
  /// serialization (`ntriples.dart`, `nquads.dart`); ignored by [==] and
  /// [hashCode].
  final String? debugLabel;

  BlankNode([this.debugLabel]);

  @override
  bool get isGround => false;

  // Inherits Object.== (identical) and Object.hashCode (identityHashCode).
  @override
  String toString(); // Isolate-unique '_:b<seq>' or '_:b<seq>_<safeLabel>'
}

/// Syntactic RDF 1.2 literal (§3.4): (lexicalForm, datatype, language?, baseDirection?).
final class Literal extends RdfTerm {
  final String lexicalForm;
  final IriTerm datatype;
  final LanguageTag? language;
  final BaseDirection? baseDirection;

  /// Syntactic typed literal constructor.
  /// Throws FormatException if [lexicalForm] contains unpaired UTF-16 surrogates,
  /// or if [datatype] is rdf:langString or rdf:dirLangString (use [Literal.lang]).
  factory Literal.typed(String lexicalForm, IriTerm datatype);

  /// Simple xsd:string literal (accepts any Unicode scalar values, including U+0000).
  factory Literal.string(String lexicalForm);

  /// Language-tagged (rdf:langString) or directional language-tagged (rdf:dirLangString) literal.
  factory Literal.lang(
    String lexicalForm,
    LanguageTag language, [
    BaseDirection? baseDirection,
  ]);

  /// Convenience language-tagged constructor parsing [languageTag] via LanguageTag.parse.
  factory Literal.langString(
    String lexicalForm,
    String languageTag, [
    BaseDirection? baseDirection,
  ]);

  /// Canonical XSD value constructors:
  factory Literal.boolean(bool value);
  factory Literal.integer(core.int value); // Emits canonical xsd:integer (not xsd:int)
  factory Literal.bigInt(BigInt value);    // Emits canonical xsd:integer via XsdDatatypes.integer
  factory Literal.decimal(XsdDecimal value);
  factory Literal.double(core.double value);
  static Literal fromXsd<T extends Object>(T value, XsdDatatype<T> datatype);

  /// Datatype-checked XSD decoding:
  /// Always checks exact `datatype.value == xsdDatatype.iri` first without
  /// referencing `XsdDatatypes.byIri`. When [allowSubtypes] == true and the IRI
  /// differs, also accepts recognized XSD subtypes whose value space is a subset
  /// of [xsdDatatype] and whose [lexicalForm] is valid for the subtype's own lexical space.
  T decode<T extends Object>(XsdDatatype<T> xsdDatatype, {bool allowSubtypes = false});
  T? tryDecode<T extends Object>(XsdDatatype<T> xsdDatatype, {bool allowSubtypes = false});

  @override
  bool get isGround => true;

  @override
  bool operator ==(Object other);
  @override
  int get hashCode;
  @override
  String toString(); // Diagnostic N-Triples 1.2 form: '"..."', '"..."@en--rtl', or '"..."^^<dt>'
}

/// Quoted RDF 1.2 triple term (§3.6), valid exclusively in Triple/Quad object slots.
final class TripleTerm extends RdfTerm {
  final Triple triple;

  factory TripleTerm(Triple triple);
  factory TripleTerm.from(RdfSubject subject, IriTerm predicate, RdfTerm object);

  RdfSubject get subject => triple.subject;
  IriTerm get predicate => triple.predicate;
  RdfTerm get object => triple.object;

  @override
  final bool isGround;

  @override
  final core.int hashCode;

  @override
  bool operator ==(Object other);
  @override
  String toString(); // Diagnostic N-Triples 1.2 form: '<<( <s> <p> <o> )>>'
}

/// Asserted RDF 1.2 statement (subject, predicate, object) (§3.1).
final class Triple {
  final RdfSubject subject;
  final IriTerm predicate;
  final RdfTerm object;

  const Triple(this.subject, this.predicate, this.object);

  bool get isGround =>
      subject.isGround && object.isGround; // predicate (IriTerm) is always ground; TripleTerm caches isGround in O(1).

  /// Wraps this statement as an object-position RDF 1.2 TripleTerm.
  TripleTerm toTerm() => TripleTerm(this);

  /// Wraps this statement as a Dataset Quad in [graphName] (null = default graph).
  Quad inGraph([RdfGraphName? graphName]) => Quad(this, graphName);

  @override
  bool operator ==(Object other);
  @override
  core.int get hashCode;
  @override
  String toString(); // Diagnostic N-Triples 1.2 form: '<s> <p> <o> .'
}

/// RDF 1.2 Dataset statement pairing a [Triple] with an optional [RdfGraphName] (§4.3).
final class Quad {
  final Triple triple;
  final RdfGraphName? graphName;

  const Quad(this.triple, [this.graphName]);
  Quad.fromTerms(
    RdfSubject subject,
    IriTerm predicate,
    RdfTerm object, [
    this.graphName,
  ]) : triple = Triple(subject, predicate, object);

  RdfSubject get subject => triple.subject;
  IriTerm get predicate => triple.predicate;
  RdfTerm get object => triple.object;

  bool get isDefaultGraph => graphName == null;
  bool get isGround => (graphName?.isGround ?? true) && triple.isGround;

  @override
  bool operator ==(Object other);
  @override
  core.int get hashCode;
  @override
  String toString(); // Diagnostic N-Quads 1.2 form: '<s> <p> <o> .' or '<s> <p> <o> <g> .'
}
```

### 3. Lexical Validation, `LanguageTag`, `Literal` Invariants, and Stack-Safe `TripleTerm` Rules

1.  **RDF String Validation (`Literal.lexicalForm`, §2.2):**
    *   All syntactic `Literal` constructors (`Literal.typed`, `Literal.string`, `Literal.lang`, `Literal.langString`) scan `lexicalForm` in a single allocation-free `O(L)` pass to verify well-formed UTF-16 scalar values: high surrogates (`0xD800..0xDBFF`) must be immediately followed by a low surrogate (`0xDC00..0xDFFF`), and unpaired low surrogates fail with `FormatException(escapedMessage, null, utf16Offset)`.
    *   All Unicode scalar values (`U+0000..U+D7FF` and `U+E000..U+10FFFF`, including `U+0000`, C0/C1 controls, and `U+FFFE..U+FFFF`) are accepted on syntactic construction so W3C conformance cases such as `"\u0000"^^xsd:string` remain syntactically representable in `Graph`s while failing `tryDecode(XsdDatatypes.string)` when XSD lexical decoding is requested.
2.  **RFC 5646 §2.1 & §2.2.9 `LanguageTag` ABNF State Machine:**
    *   Validates `[start, end)` via `RangeError.checkValidRange(start, end, input.length)`, returning `null` from `tryParse` without throwing or allocating substrings on invalid inputs.
    *   Implements W3C RDF 1.2 Concepts §3.4 well-formedness (RFC 5646 Section 2.2.9), which is defined strictly as matching the RFC 5646 Section 2.1 `Language-Tag = langtag / privateuse / grandfathered` ABNF grammar using pure ASCII range checks:
        *   **`grandfathered` (26 closed ABNF literals):** Matched ASCII-case-insensitively against the **entire `[start, end)` slice** before general subtag parsing (so extended tags sharing a regular-grandfathered prefix, such as `"no-bok-NO"` or `"zh-min-x-priv"`, fall through to `langtag`): 17 `irregular` (`en-GB-oed`, `i-ami`, `i-bnn`, `i-default`, `i-enochian`, `i-hak`, `i-klingon`, `i-lux`, `i-mingo`, `i-navajo`, `i-pwn`, `i-tao`, `i-tay`, `i-tsu`, `sgn-BE-FR`, `sgn-BE-NL`, `sgn-CH-DE`) and 9 `regular` (`art-lojban`, `cel-gaulish`, `no-bok`, `no-nyn`, `zh-guoyu`, `zh-hakka`, `zh-min`, `zh-min-nan`, `zh-xiang`).
        *   **`privateuse`:** Leading `'x'` or `'X'` followed by `1*("-" (1*8alphanum))`.
        *   **`langtag`:** Ordered sequence of `language` (`2*3ALPHA` optionally followed by up to **3** `3ALPHA` `extlang` subtags; or `4ALPHA`; or `5*8ALPHA`), optional `script` (`4ALPHA`), optional `region` (`2ALPHA / 3DIGIT`), zero or more `variant`s (`5*8alphanum / (DIGIT 3alphanum)`), zero or more `extension`s (`singleton 1*("-" (2*8alphanum))` where `singleton` is `DIGIT / A-W / Y-Z / a-w / y-z`), and optional trailing `privateuse` (`"x" 1*("-" (1*8alphanum))`). Empty subtags, leading/trailing `'-'`, `'_'` underscores, or trailing invalid characters fail with exact UTF-16 `offset`.
    *   **Equality, Hashing, and Ordering:** `LanguageTag` stores the validated substring in `value`, precomputes a 30-bit ASCII-lowercased `hashCode` (`0x1fffffff` mask, identical across VM/JS/Wasm), implements `==` and `compareTo` over ASCII-lowercased code units in `O(L)` without allocating lowercase strings, and exposes `toLowerCase()` returning `value` unchanged when already lowercase.
3.  **`Literal` Structural Invariants and `package:xsd` Value Bridge:**
    *   `Literal.typed(lexicalForm, datatype)` rejects `RdfIris.langString` and `RdfIris.dirLangString` with `FormatException` (since RDF 1.2 §3.4 forbids those datatypes without a language tag / direction). Conversely, `Literal.lang(lexicalForm, language)` sets `datatype = Rdf.langString` and `baseDirection = null`, while `Literal.lang(lexicalForm, language, dir)` sets `datatype = Rdf.dirLangString` and `baseDirection = dir`.
    *   `Literal.==` checks `identical(this, other)` or (`lexicalForm == other.lexicalForm && datatype == other.datatype && language == other.language && baseDirection == other.baseDirection`), keeping `"1"^^xsd:integer != "01"^^xsd:integer` while equating `"chat"@fr == "chat"@FR`.
    *   `Literal.fromXsd<T>(T value, XsdDatatype<T> datatype)` encodes `value` via `datatype.encode(value)`, resolves `datatype.iri` (reusing the shared `kXsdStringIri` / `kXsdIntegerIri` singletons when `datatype.iri` matches `XsdIris.string` or `XsdIris.integer` and calling `IriTerm.parse(datatype.iri)` otherwise), and delegates to `Literal.typed(...)`—validating custom `XsdDatatype<T>` subclasses without maintaining mutable cache state or referencing `XsdDatatypes.values`.
    *   `Literal.boolean`, `Literal.bigInt`, `Literal.decimal`, and `Literal.double` delegate directly to `Literal.fromXsd(value, XsdDatatypes.*)`, enforcing XSD 1.1 canonical lexical forms (`"INF"`, `"-INF"`, `"-0.0E0"`, `"4.2E1"`) and `package:xsd`'s `4,096`-digit ceiling while allowing unreferenced `XsdDatatypes` members to tree-shake. `Literal.integer(int value)` formats in-range integers directly with `datatype = Xsd.integer` (normalizing JS `-0` to `'0'` without allocating a `BigInt`), and on JavaScript (`identical(1, 1.0)`) throws `RangeError` if `value.abs() > 9007199254740991` so lossy JS floats never emit ill-typed scientific notation (`"1e+21"`).
    *   `literal.tryDecode<T>(XsdDatatype<T> xsdDatatype, {bool allowSubtypes = false})` always evaluates the exact-match fast path (`if (datatype.value == xsdDatatype.iri) return xsdDatatype.tryDecode(lexicalForm);`) first without referencing `XsdDatatypes.byIri` (preserving monotonicity for custom `XsdDatatype<T>` subclasses). Only when `allowSubtypes && datatype.value != xsdDatatype.iri` does it resolve `actual = XsdDatatypes.byIri(datatype.value)` and verify `actual != null && actual.isValueSpaceSubsetOf(xsdDatatype) && actual.isValidLexical(lexicalForm)` before calling `xsdDatatype.tryDecode(lexicalForm)` (returning `null` on ill-typed subtype literals such as `"999"^^xsd:byte` decoded as `XsdDatatypes.int`; `decode` throws `FormatException` whenever `tryDecode` returns `null`).
4.  **Stack-Safe `TripleTerm`, `BlankNode` Debug Formatting, and Escaped Diagnostics:**
    *   `TripleTerm(Triple triple)` eagerly memoizes `isGround` and a 30-bit `hashCode` in `O(1)` at construction using its immediate components' already-memoized properties, so constructing a nested `TripleTerm` chain of depth `D = 10,000+` executes in `O(D)` total time (`O(1)` per step).
    *   `Triple.==`, `TripleTerm.==`, `Triple.toString()`, and `TripleTerm.toString()` unwrap nested `TripleTerm` object chains iteratively via `while` loops rather than recursion, keeping call-stack depth `O(1)` across `vm`, `dart2js`, and `dart2wasm`.
    *   `BlankNode` retains inherited `Object` reference identity (`identical` / `identityHashCode`) for `==` and `hashCode`, while assigning an isolate-local monotonic sequence number so `toString()` emits `_:b<seq>` (or `_:b<seq>_<sanitizedLabel>` when `debugLabel` yields a non-empty ASCII-alphanumeric suffix, clamped to `<= 32` characters) and distinct live `BlankNode` instances within the same isolate never collide in test diffs or logs.
    *   `FormatException` excerpts (`source: null`, clamped to `<= 120` UTF-16 code units) escape ASCII/C1 controls, unpaired surrogates, noncharacters (`U+FFFE..U+FFFF`), and all 12 Unicode `Bidi_Control` code points (`U+061C`, `U+200E..U+200F`, `U+202A..U+202E`, `U+2066..U+2069`) using Dart `\uXXXX` / `\u{XXXXXX}` notation (consistent with `package:iri` and `package:xsd`). Diagnostic `toString()` on `IriTerm`, `Literal`, `TripleTerm`, `Triple`, and `Quad` formats W3C N-Triples / N-Quads 1.2 output using 4/8-hex-digit `UCHAR` escapes (`\uXXXX` / `\UXXXXXXXX`): `<IRIREF>` escapes forbidden IRI characters, ASCII/C1 controls, and `Bidi_Control` characters strictly via `\uXXXX` / `\UXXXXXXXX` (never `\n`, `\r`, `\t`, or `\"`), `Literal.toString()` omits `^^<http://www.w3.org/2001/XMLSchema#string>` iff `datatype == Xsd.string && language == null`, and `Quad.toString()` emits `'<s> <p> <o> .'` when `graphName == null` or `'<s> <p> <o> <g> .'` otherwise. `Graph.toString()` and `Dataset.toString()` emit bounded summaries (`Graph(length: 42)`, `Dataset(quads: 120, namedGraphs: 3)`).

### 4. Complete W3C RDF 1.2, RDFS 1.2, and XSD 1.1 Vocabulary Catalogs

`lib/src/vocab/` provides paired `static const String` IRI catalogs (`RdfIris` and `RdfsIris` in leaf [iris.dart](../../packages/rdf_dart/lib/src/vocab/iris.dart), alongside re-exported `XsdIris` from `package:xsd`) and lazy `static final IriTerm` catalogs (`Rdf`, `Rdfs`, `Xsd`). `Rdf.langString`, `Rdf.dirLangString`, `Xsd.string`, and `Xsd.integer` alias the shared lazy `IriTerm.parse(...)` singletons in [model.dart](../../packages/rdf_dart/lib/src/model.dart), and every remaining `static final IriTerm` singleton initializes lazily on first access via `IriTerm.parse(...)` over its corresponding `const String` constant—without referencing `XsdDatatypes`—so referencing `Xsd.integer` or `Xsd.dateTime` validates at most once per isolate and retains no XSD codec classes in compiled JS/Wasm output.

| Namespace | Class Pair | W3C `localName` -> Dart `lowerCamelCase` Identifier Mapping |
| :--- | :--- | :--- |
| `http://www.w3.org/1999/02/22-rdf-syntax-ns#` | `RdfIris` (`const String`) & `Rdf` (`IriTerm`) | `namespace` (`String` only), `type`, `reifies` *(RDF 1.2)*, `subject`, `predicate`, `object`, `first`, `rest`, `value`, `nil`, `langString`, `dirLangString` *(RDF 1.2)*, `json` (`JSON`, *RDF 1.2*), `html` (`HTML`), `xmlLiteral` (`XMLLiteral`), `property` (`Property`), `statement` (`Statement`), `list` (`List`), `alt` (`Alt`), `bag` (`Bag`), `seq` (`Seq`), `compoundLiteral` (`CompoundLiteral`, *`JSON-LD 1.1`*), `language` (*`JSON-LD 1.1`*), `direction` (*`JSON-LD 1.1`*), `plainLiteral` (`PlainLiteral`, *OWL 2 / `RDF-PLAIN-LITERAL`*), `langRange` (*OWL 2 / `RDF-PLAIN-LITERAL`*), `propositionForm` (`PropositionForm`, *`RDF-INTEROP`*), `propositionFormSubject` (*`RDF-INTEROP`*), `propositionFormPredicate` (*`RDF-INTEROP`*), `propositionFormObject` (*`RDF-INTEROP`*), plus container membership helpers `RdfIris.li(int index)` / `Rdf.li(int index)` (`rdf:_1`, `rdf:_2`, ...; enforces `RangeError.range(index, 1, 9007199254740991, 'index')`), `RdfIris.liBigInt(BigInt index)` / `Rdf.liBigInt(BigInt index)` (`index >= BigInt.one`), `RdfIris.isContainerMembershipIri(String iri)` / `Rdf.isContainerMembershipProperty(RdfTerm term)`, and `RdfIris.tryParseContainerIndex(String iri)` / `Rdf.tryParseContainerIndex(RdfTerm term)`. |
| `http://www.w3.org/2000/01/rdf-schema#` | `RdfsIris` (`const String`) & `Rdfs` (`IriTerm`) | `namespace` (`String` only), `domain`, `range`, `subClassOf`, `subPropertyOf`, `member`, `comment`, `seeAlso`, `isDefinedBy`, `label`, `resource` (`Resource`), `literal` (`Literal`), `datatype` (`Datatype`), `rdfsClass` (`Class` — prefixed to avoid Dart's reserved `class` keyword), `proposition` (`Proposition`, *RDFS 1.2*), `container` (`Container`), `containerMembershipProperty` (`ContainerMembershipProperty`). |
| `http://www.w3.org/2001/XMLSchema#` | `XsdIris` (`package:xsd`) & `Xsd` (`IriTerm`) | All **39** RDF-compatible XSD 1.1 built-in datatypes matching the exact `lowerCamelCase` member names of `XsdIris` / `XsdDatatypes` (`string`, `normalizedString`, `token`, `language`, `nmToken`, `name`, `ncName`, `anyUri`, `boolean`, `decimal`, `integer`, `long`, `int`, `short`, `byte`, `nonNegativeInteger`, `unsignedLong`, `unsignedInt`, `unsignedShort`, `unsignedByte`, `positiveInteger`, `nonPositiveInteger`, `negativeInteger`, `double`, `float`, `dateTime`, `dateTimeStamp`, `date`, `time`, `gYear`, `gYearMonth`, `gMonth`, `gMonthDay`, `gDay`, `duration`, `yearMonthDuration`, `dayTimeDuration`, `hexBinary`, `base64Binary`). |

### 5. Synchronous `Graph` & `Dataset` Contracts, Lazy Pattern Indexing, and View Semantics

```dart
/// Three-state graph selector for Dataset quad queries, preventing `null` from
/// colliding between 'default graph only' and 'wildcard across all graphs'.
sealed class GraphTarget {
  const GraphTarget();

  static const GraphTarget all = AllGraphsTarget._();
  static const GraphTarget defaultGraph = DefaultGraphTarget._();
  const factory GraphTarget.named(RdfGraphName graphName) = NamedGraphTarget;

  /// Maps `null` -> [GraphTarget.defaultGraph] and non-null [name] -> `GraphTarget.named(name)`.
  factory GraphTarget.fromGraphName(RdfGraphName? name);
}

final class AllGraphsTarget extends GraphTarget {
  const AllGraphsTarget._();

  @override
  String toString();
}

final class DefaultGraphTarget extends GraphTarget {
  const DefaultGraphTarget._();

  @override
  String toString();
}

final class NamedGraphTarget extends GraphTarget {
  final RdfGraphName graphName;
  const NamedGraphTarget(this.graphName);

  @override
  bool operator ==(Object other);
  @override
  int get hashCode;
  @override
  String toString();
}

/// Minimum W3C RDF 1.2 Concepts (§1.10 & §2.1) version label required to
/// announce a Graph or Dataset in concrete syntax VERSION directives or HTTP
/// Content-Type `version=` parameters prior to streaming statements.
enum RdfVersionProfile {
  /// Uses neither rdf:dirLangString nor TripleTerm (compatible with RDF 1.1).
  rdf11('1.1'),

  /// Uses rdf:dirLangString without any TripleTerm ('1.2-basic').
  rdf12Basic('1.2-basic'),

  /// Uses at least one TripleTerm ('1.2').
  rdf12('1.2');

  final String label;
  const RdfVersionProfile(this.label);
}

/// Synchronous RDF 1.2 Graph contract (§3). Retains Object identity for == and hashCode.
abstract interface class Graph {
  factory Graph([Iterable<Triple>? triples]) = InMemoryGraph;

  int get length;
  bool get isEmpty;
  bool get isNotEmpty;
  bool get isGround;
  RdfVersionProfile get minimumProfile;

  /// Live unmodifiable Set view over asserted triples in deterministic insertion order.
  Set<Triple> get triples;

  /// Distinct subjects appearing in asserted triples.
  Iterable<RdfSubject> get subjects;

  /// Distinct predicates appearing in asserted triples.
  Iterable<IriTerm> get predicates;

  /// Distinct objects appearing in asserted triples.
  Iterable<RdfTerm> get objects;

  bool contains(Triple triple);

  /// Answers all 8 (subject?, predicate?, object?) asserted-triple patterns.
  Iterable<Triple> match({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  });

  /// Convenience projection returning `o` for every asserted `(subject, predicate, o)`.
  Iterable<RdfTerm> objectsOf(RdfSubject subject, IriTerm predicate);

  bool add(Triple triple);
  void addAll(Iterable<Triple> triples); // RDF Union (preserves BlankNode instances)

  /// RDF Graph Merge (W3C RDF 1.2 Semantics §4.1): copies [other]'s triples into
  /// this graph while replacing every BlankNode in [other] (including inside
  /// nested TripleTerms) with a fresh BlankNode, returning the applied remapping.
  Map<BlankNode, BlankNode> mergeFrom(Graph other);

  bool remove(Triple triple);
  int removeMatching({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  });
  void clear();

  /// Exact O(N) asserted-triple set equality (requires identical BlankNode instances).
  bool containsSameTriples(Graph other);

  /// Zero-copy live read-only view (returns `this` if already an UnmodifiableGraphView).
  Graph asUnmodifiable();
}

final class InMemoryGraph implements Graph {
  InMemoryGraph([Iterable<Triple>? triples]);
  // ... implements Graph
}

final class UnmodifiableGraphView implements Graph {
  UnmodifiableGraphView(Graph source);
  // Delegates reads to source; throws UnsupportedError on add/addAll/mergeFrom/remove/removeMatching/clear.
}

/// Synchronous quad-consistent RDF 1.2 Dataset contract (§4).
/// Auto-prunes named graphs whenever their last triple is removed.
/// Retains Object identity for == and hashCode.
abstract interface class Dataset {
  factory Dataset([Iterable<Quad>? quads]) = InMemoryDataset;

  /// Number of quads across defaultGraph and all named graphs.
  int get length;
  bool get isEmpty;
  bool get isNotEmpty;

  /// True iff every quad in [quads] (including each non-empty named graph's [RdfGraphName]) is ground.
  bool get isGround;
  RdfVersionProfile get minimumProfile;

  /// Live default Graph owned by this Dataset (wrapped in UnmodifiableGraphView on read-only views).
  Graph get defaultGraph;

  /// Live unmodifiable Set view of currently non-empty named-graph keys.
  Set<RdfGraphName> get namedGraphNames;

  /// Returns a live name-bound Graph view for [name]: reads as empty when [name] is
  /// absent, auto-registers [name] in [namedGraphNames] when a triple is added, and
  /// auto-prunes [name] when its last triple is removed while staying live for reuse.
  Graph namedGraph(RdfGraphName name);

  bool containsNamedGraph(RdfGraphName name);

  /// Live unmodifiable Set view over all quads across defaultGraph and named graphs.
  Set<Quad> get quads;

  bool containsQuad(Quad quad);

  Iterable<Quad> matchQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  });

  bool addQuad(Quad quad);
  void addAllQuads(Iterable<Quad> quads); // RDF Dataset Union

  /// RDF Dataset Merge (W3C RDF 1.2 Semantics §10): copies [other]'s quads into
  /// this dataset while replacing every BlankNode in [other] (across defaultGraph,
  /// named-graph triples, nested TripleTerms, and BlankNode graph names) with a
  /// fresh BlankNode, returning the applied remapping.
  Map<BlankNode, BlankNode> mergeFromDataset(Dataset other);

  bool removeQuad(Quad quad);
  int removeMatchingQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  });

  /// Removes all triples from named graph [name] (auto-pruning [name]).
  bool removeNamedGraph(RdfGraphName name);
  void clear();

  /// Exact O(N) quad-set / graph-structure equality (requires identical BlankNode instances).
  bool containsSameQuads(Dataset other);

  /// Zero-copy live read-only view wrapping defaultGraph and every namedGraph in UnmodifiableGraphView.
  Dataset asUnmodifiable();
}

final class InMemoryDataset implements Dataset {
  InMemoryDataset([Iterable<Quad>? quads]);
  // ... implements Dataset
}

final class UnmodifiableDatasetView implements Dataset {
  UnmodifiableDatasetView(Dataset source);
  // Wraps defaultGraph and namedGraph(...) in UnmodifiableGraphView; throws UnsupportedError on mutations.
}
```

Key storage, indexing, and mutation invariants on `InMemoryGraph` and `InMemoryDataset`:

1.  **Deduplicated `Triple` Storage & 8-Pattern Routing Without Unnecessary Allocations:**
    *   `InMemoryGraph` stores deduplicated `Triple` instances in an insertion-ordered `LinkedHashSet<Triple>` (exposing a zero-copy `UnmodifiableSetView<Triple>` for `triples`, with `O(1)` `contains` and `length`) alongside an eager `SPO` nested `LinkedHashMap` storing existing `Triple` references at its leaves so `match(...)` yields stored `Triple`s without reallocating `Triple(s, p, o)`.
    *   Secondary `POS` (`P -> O -> S -> Triple`) and `OSP` (`O -> S -> P -> Triple`) indexes remain unallocated (`null`) until a `match(...)` pattern requires them (`predicates` and `objects` read materialized secondary indexes when already present and scan asserted triples with a per-iterator `Set` otherwise, keeping write-only and subject-centric graphs single-indexed):
        *   `(null, null, null)` -> iterates the primary triple set directly (`O(N)`).
        *   `(S, P, O)` -> looks up `Triple(S, P, O)` in the primary triple set (`O(1)`).
        *   `(S, P, null)` and `(S, null, null)` -> routes via `SPO` (`O(1)` lookup + `O(k)` results).
        *   `(null, P, O)` and `(null, P, null)` -> materializes `POS` on first call, then answers in `O(1) + O(k)`.
        *   `(S, null, O)` and `(null, null, O)` -> materializes `OSP` on first call (`OSP[O][S]` answers `(S, null, O)` in `O(1) + O(k)` without scanning unrelated predicates of `S`).
2.  **Atomic Incremental Maintenance, Empty-Map Pruning, and `O(1)` Ground & Profile Counters:**
    *   `add(triple)` inserts into the primary `Set<Triple>` first; only when the triple is novel does it update `SPO` and any materialized secondary indexes, update `O(1)` `isGround` and `minimumProfile` counters, and advance the modification counter. Because `TripleTerm` and `rdf:dirLangString` can appear only in `triple.object` (and any `rdf:dirLangString` nested inside a `TripleTerm` is already dominated by `RdfVersionProfile.rdf12`), each statement's profile contribution is classified in `O(1)` without recursion (`triple.object is TripleTerm` -> `rdf12`; `triple.object case Literal(baseDirection: _?)` -> `rdf12Basic`; otherwise `rdf11`).
    *   `remove(triple)` deletes from the primary `Set<Triple>` first; when present, it deletes leaf entries from `SPO` and materialized secondary indexes, immediately removes empty nested `LinkedHashMap`s so delete-heavy workloads retain no empty nested maps, decrements the `isGround` and `minimumProfile` counters, and advances the modification counter. `clear()` resets primary storage and drops secondary indexes.
    *   Collecting matched statements before deletion avoids throwing `ConcurrentModificationError` during `removeMatching` and `removeMatchingQuads`, whereas external lazy iterators from `triples`, `match`, `subjects`, `predicates`, `objects`, `namedGraphNames`, `quads`, and `matchQuads` verify the modification counter on every `moveNext()` and throw `ConcurrentModificationError` if mutated mid-iteration (including through `UnmodifiableGraphView` / `UnmodifiableDatasetView` while the owner mutates the backing store). When `mergeFrom` or `mergeFromDataset` aliases the receiver (`g.mergeFrom(g)` or `g.mergeFrom(g.asUnmodifiable())`), inputs are staged before minting fresh blank nodes; `addAll` and `addAllQuads` stream directly without `O(N)` defensive copies.
3.  **Exclusive `Dataset` Graph Ownership, Live Name-Bound Views, and `O(1)` Dataset Counters:**
    *   `InMemoryDataset` owns its default `InMemoryGraph` and a `LinkedHashMap<RdfGraphName, InMemoryGraph>` of non-empty named graphs. `dataset.namedGraph(name)` returns a lightweight name-bound `Graph` view that resolves `name` dynamically on every read and write (allocating zero `InMemoryGraph`s on empty reads, auto-registering `name` on `0 -> 1` triple insertion, auto-removing `name` when emptied, and remaining valid across repeated prune/re-insert cycles).
    *   Dataset-level `length`, `isGround`, `minimumProfile`, and modification counts update atomically in `O(1)` across both direct quad calls and `defaultGraph` / `namedGraph(g)` mutations—explicitly tracking non-empty `BlankNode` graph names so `Dataset.isGround` evaluates to `false` whenever any active named graph key is a `BlankNode`, even if all triples inside that named graph are ground. `Dataset.namedGraphNames` and `Dataset.quads` return live `dart:collection` `SetBase` views rather than `O(N)` snapshot copies.
4.  **V8 / `dart2js` `SlicedString` Buffer-Detachment Guidance:**
    *   Closing the memory contract deferred by [iri.md](./iri.md#non-functional-requirements) and [xsd.md](./xsd.md#non-functional-requirements), `IriTerm`, `LanguageTag`, and `Literal` document that long-lived in-memory stores populated from multi-megabyte parser buffers on `dart2js` should pass detached strings (or use a term-interning pool in upcoming syntax codecs) so V8 `SlicedString` substrings do not pin source document buffers in RAM.

### 6. Tree-Shakeable Blank-Node Isomorphism (`package:rdf_dart/isomorphism.dart`)

[isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart) exposes four functions and a bounded-complexity exception:

```dart
/// Thrown when blank-node isomorphism backtracking exceeds [maxBacktrackSteps]
/// on highly symmetric blank-node topologies (RDF 1.2 Concepts Appendix E).
final class IsomorphismComplexityException implements Exception {
  final int maxBacktrackSteps;
  const IsomorphismComplexityException(this.maxBacktrackSteps);

  @override
  String toString();
}

bool areGraphsIsomorphic(
  Graph a,
  Graph b, {
  int maxBacktrackSteps = 100000,
});

/// Returns an unmodifiable bijection mapping every BlankNode in [a] to its
/// corresponding BlankNode in [b], or `null` if [a] and [b] are not isomorphic.
Map<BlankNode, BlankNode>? findGraphIsomorphism(
  Graph a,
  Graph b, {
  int maxBacktrackSteps = 100000,
});

bool areDatasetsIsomorphic(
  Dataset a,
  Dataset b, {
  int maxBacktrackSteps = 100000,
});

/// Returns an unmodifiable bijection mapping every BlankNode in [a] (across
/// defaultGraph, named-graph triples, nested TripleTerms, and BlankNode graph
/// names) to its corresponding BlankNode in [b], or `null` if not isomorphic.
Map<BlankNode, BlankNode>? findDatasetIsomorphism(
  Dataset a,
  Dataset b, {
  int maxBacktrackSteps = 100000,
});
```

Both `findDatasetIsomorphism` (wrapping `a` and `b` in `_DatasetIsomorphismSource`) and `findGraphIsomorphism` (wrapping `a` and `b` in a zero-copy `_SingleGraphDatasetAdapter`) implement a minimal internal `IsomorphismSource` read-only contract and delegate to a shared `_findIsomorphism` pipeline that executes in five deterministic stages:

1.  **Fast-Path & Ground Partition Check (`O(N)`):**
    *   Validate `maxBacktrackSteps >= 0` (throwing `RangeError.checkNotNegative` if negative). If `identical(a, b)`, return an identity `Map<BlankNode, BlankNode>` over all blank nodes in `a`.
    *   Verify `a.length == b.length`, `a.defaultGraphLength == b.defaultGraphLength`, `a.namedGraphNames.length == b.namedGraphNames.length`, `a.isGround == b.isGround`, and `a.minimumProfile == b.minimumProfile`.
    *   Verify equal `BlankNode`-named-graph counts (`blankNamedGraphsA == blankNamedGraphsB`) and check that every `IriTerm` named graph in `a` exists in `b` with matching `length`, `isGround`, and `minimumProfile`. Partition statements into **ground** (`quad.isGround`) and **non-ground** sets, verify equal ground-statement counts (`groundCountA == groundCountB`), and check that every ground `Quad` in `a` exists in `b`. If `a.isGround && b.isGround`, return `const <BlankNode, BlankNode>{}` immediately.
2.  **Unified Blank-Node Extraction & Co-Occurrence Decomposition:**
    *   Collect the blank-node sets `B_a` and `B_b` iteratively across all non-ground `Quad`s (inspecting `graphName`, `subject`, and iteratively walking nested `TripleTerm` chains in `object`); if `B_a.length != B_b.length`, return `null`.
    *   Build the blank-node co-occurrence graph (connecting two blank nodes whenever they appear together in the same `Quad`, including its `graphName` and nested `TripleTerm`s), split `B_a` and `B_b` into connected components, and verify equal component counts (`componentsA.length == componentsB.length`) so disconnected blank-node subgraphs are solved per component rather than multiplying `O(b_1! * b_2!)` permutations.
3.  **53-Bit-Safe Iterative 1-WL (Weisfeiler-Leman) Color Refinement:**
    *   Initialize all blank-node vertices in `B_a` and `B_b` to uniform initial color `0` (`Int32List(n)`), without consulting non-deterministic `identityHashCode`.
    *   Iteratively refine colors across incident non-ground statements by building exact sorted per-vertex incident signature tuples (`_VertexColorTuple`, combining statement role/depth slots, 30-bit JS-safe ground `IriTerm`/`Literal` hashes from [hash30.dart](../../packages/rdf_dart/lib/src/hash30.dart), and current neighbor colors) and assigning dense canonical color IDs across `B_a ∪ B_b` until color-class cardinalities stabilize or diverge between `B_a` and `B_b` (returning `null` immediately whenever sorted color histograms differ).
    *   Group connected components into buckets keyed by `(vertexCount, nonGroundQuadCount, sorted1WlColorHistogram)` and return `null` immediately if bucket cardinalities differ between `a` and `b`.
4.  **Component Bucket Pairing & Bounded Backtracking (`maxBacktrackSteps`):**
    *   Within each component bucket, match each component of `a` greedily to the first unmatched component of `b` in that bucket for which the component solver returns a bijection (returning `null` if none matches; greedy pairing within a bucket is exact without cross-component backtracking by transitivity of graph isomorphism), sharing one cumulative `steps` counter across all component attempts.
    *   Inside a component, bind singleton color classes `[u] <-> [v]` directly in `O(1)`. For remaining ambiguous color classes (`size > 1`), pick the smallest color class and test candidate assignments in `B_b`, verifying incident ground/already-mapped statement existence (`O(1)` lookup) and propagating neighborhood color constraints before recursing.
    *   Increment `steps` on **every failed candidate assignment** (whether rejected by immediate incident-statement verification, neighborhood color propagation, or recursive search failure); if `steps > maxBacktrackSteps`, throw `IsomorphismComplexityException(maxBacktrackSteps)`.
5.  **Full Witness Verification:**
    *   Before returning `Map.unmodifiable(M)`, assert bijectivity (`M.length == B_a.length`) and verify in `O(N)` that applying `M` (iteratively over nested `TripleTerm`s and `graphName`s) maps every non-ground `Quad` of `a` into `b`.

## Alternatives Considered

### Alternative 1: Naming the Package `package:rdf` or `package:rdf_core`

*   **Pros**: Short import URI (`package:rdf/rdf.dart`) or continuity with early references to `package:rdf_core` in [iri.md](./iri.md) and [xsd.md](./xsd.md).
*   **Cons**: Both `package:rdf` (`1.0.0`, `github.com/anusii/rdf`) and `package:rdf_core` (`0.9.25`, discontinued under `locorda.dev`) are already registered on `pub.dev` by third parties. Because `pub.dev` forbids publishing any package that depends on an unpublished or unowned package, using either name blocks publication of this package and every future workspace package (`rdf_jsonld`, `rdf_canon`, etc.).
*   **Reason for Rejection**: `package:rdf_dart` is unclaimed on `pub.dev` and publishable immediately under `dropbear-software`.

### Alternative 2: Asynchronous (`FutureOr` / `Stream`) or Resource-Closing (`close()`) `Graph` and `Dataset` Interfaces

*   **Pros**: Allows browser IndexedDB stores, async file stores, and remote HTTP SPARQL Graph Stores to implement the same `Graph` and `Dataset` interfaces directly.
*   **Cons**: Returning `FutureOr<bool>` from `add` or `Stream<Triple>` from `match` allocates `Future`/`Stream` wrappers and requires `await` at synchronous in-memory call sites, parsers, serializers, and isomorphism checks, while adding `close()` or transaction methods exposes unused lifecycle methods on garbage-collected in-memory collections.
*   **Reason for Rejection**: Keeping `Graph` and `Dataset` as synchronous `abstract interface class` contracts supports `InMemoryGraph`, `UnmodifiableGraphView`, read-only snapshot graphs, and synchronous FFI/Wasm embedded stores (such as `sqlite3`, managing `close()` on their concrete subtype), while asynchronous persistent/network stores belong behind a dedicated async store contract in a future package.

### Alternative 3: Collapsing `TripleTerm` into `Triple` (`typedef TripleTerm = Triple` / `Triple extends RdfTerm`)

*   **Pros**: Eliminates one wrapper object allocation per quoted triple (`<<( s p o )>>`), since `RdfSubject` (`IriTerm | BlankNode`) still prevents `Triple` from appearing in subject, predicate, or graph-name slots.
*   **Cons**: Sharing a single runtime class between asserted statements and quoted proposition terms makes `toString()` ambiguous between statement syntax (`<s> <p> <o> .`) and term syntax (`<<( <s> <p> <o> )>>`); forces every plain asserted `Triple` in a million-triple graph to carry extra cached `hashCode` and `isGround` fields needed only for deep `TripleTerm` chains; permits accidental `graph.match(object: triple)` bugs to compile silently at call sites; and locks in an irreversible SemVer subtype relationship (`Triple is RdfTerm`).
*   **Reason for Rejection**: A dedicated `final class TripleTerm extends RdfTerm` wrapping `final Triple triple` (paired with `triple.toTerm()` and `TripleTerm.from(s, p, o)`) keeps plain `Triple` minimal at three fields, isolates memoized `hashCode`/`isGround` to quoted terms, and preserves unambiguous statement vs. term formatting.

### Alternative 4: Retaining Empty Named Graphs in `Dataset`

*   **Pros**: Preserves an explicit empty registration when a caller clears a named graph, matching stateful SPARQL 1.1/1.2 Update `CREATE GRAPH <g>`.
*   **Cons**: Under W3C RDF 1.2 Concepts §4.1, a dataset retaining `(<g>, {})` is **not** dataset-isomorphic to an empty `Dataset()`, even though both contain zero quads (`containsSameQuads == true`)—breaking `exactEquality => isomorphism`, making `addQuad(q)` + `removeQuad(q)` non-invertible, and losing empty graphs when round-tripping through N-Quads or `RDF-C 1.0`. Inspection of W3C TriG conformance tests ([manifest.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-trig/manifest.ttl#L2884-L2895), `trig-kw-graph-10.trig`: `GRAPH :g { }`) confirms that W3C TriG parses by emitting quads and never produces empty named graphs in dataset evaluation tests.
*   **Reason for Rejection**: Auto-pruning named graphs whenever their last triple is removed (matching Rust `oxrdf`, Eclipse RDF4J, and RDF/JS) makes quad mutations invertible and unifies `containsSameQuads` with exact structural dataset equality.

### Alternative 5: Exposing `isIsomorphicWith` as Instance Methods on `Graph` and `Dataset`

*   **Pros**: Discoverable IDE autocomplete (`g1.isIsomorphicWith(g2)`) without importing a second library entry point.
*   **Cons**: Polymorphic methods on `Graph` and `Dataset` (and `Unmodifiable*View`) prevent `dart2js` and `dart2wasm` whole-program tree-shaking from dropping the 1-WL color-refinement and backtracking solver, adding solver code size to every production web application even though blank-node isomorphism is primarily used in conformance test runners and diff/sync tools.
*   **Reason for Rejection**: Standalone functions in `package:rdf_dart/isomorphism.dart` guarantee `0 bytes` of isomorphism solver overhead in web and Wasm builds that do not import `isomorphism.dart`.

### Alternative 6: Delegating Language Tags to `package:intl4x` (`package:icu4x`)

*   **Pros**: Reuses a `labs.dart.dev` internationalization package with built-in locale parsing.
*   **Cons**: `package:intl4x` depends on `package:icu4x`, introducing Dart Native Assets (`package:hooks`) and precompiled Rust FFI dynamic libraries on native targets while delegating to browser `Intl.Locale` on web. Additionally, ICU4X and `Intl.Locale` implement Unicode UTS #35 Locale Identifiers rather than RFC 5646 BCP 47: they alias deprecated language/region subtags on parse (`"iw"` becomes `"he"`, `"in"` becomes `"id"`—merging distinct RDF literals contrary to RDF 1.2 §3.4), reject BCP 47 grandfathered tags (`i-klingon`), accept `_` underscores, and format regions in uppercase (`en-GB`) contrary to W3C Canonical N-Triples lowercase (`en-gb` in [dirlangtagged_string-c14n.nt](../../specs/rdf-tests-main/rdf/rdf12/rdf-n-triples/c14n/dirlangtagged_string-c14n.nt#L1)).
*   **Reason for Rejection**: Conflicts with W3C RDF 1.2 term equality, breaks pure-Dart multi-runtime parity, and adds native build hooks.

### Alternative 7: Using `package:ac_bcp47` or Extracting a Separate `package:bcp47` Workspace Package

*   **Pros**: `package:ac_bcp47` provides ready-made BCP 47 parsing; a standalone `package:bcp47` workspace package mirrors `package:iri` and `package:xsd`.
*   **Cons**: `package:ac_bcp47` pulls in third-party dependencies (`ac_dart_essentials`, `collection`, `meta`) and bundles IANA Language Subtag Registry canonicalization tables into JS/Wasm bundles even though RDF 1.2 Concepts §3.4 requires only RFC 5646 §2.2.9 ABNF *well-formedness* (zero registry lookups). Maintaining a standalone workspace package for ~150 lines of pure ASCII ABNF validation adds unnecessary package boundary and pubspec overhead.
*   **Reason for Rejection**: Implementing zero-dependency RFC 5646 §2.1 & §2.2.9 `LanguageTag` directly inside `package:rdf_dart` avoids external dependencies, excludes IANA tables, and keeps package count minimal.

### Alternative 8: Backing `Graph` and `Dataset` with `package:sector` or Vendored `package:armory`

*   **Pros**: Reuses third-party graph traversal (`sector`) or immutable set (`armory` `ImmutableSet` / `ReadOnlySetView`) data structures.
*   **Cons**: `package:sector` models unlabeled vertex-adjacency graphs (`Edge(source, target)`) for 2D pathfinding, whereas an RDF 1.2 graph is an edge-labeled multigraph in which predicate IRIs can simultaneously appear as subject/object nodes and objects include literals and recursive `TripleTerm`s. `package:armory` remains an unmaintained `0.1.0-alpha+1` pre-release, duplicates `dart:collection`'s `UnmodifiableSetView`, forces `O(N)` full-graph scans on triple-pattern lookups, and defines `ImmutableSet<Triple>.==` via element-wise equality—which evaluates to `false` on isomorphic graphs holding distinct `BlankNode` instances.
*   **Reason for Rejection**: Dedicated `SPO` + lazy `POS`/`OSP` indexing over `dart:collection` `LinkedHashSet`, `LinkedHashMap`, `UnmodifiableSetView`, and live `SetBase` views satisfies all 8 RDF triple-pattern shapes and `ConcurrentModificationError` contracts with zero vendored code.

### Alternative 9: Overloading `Graph.==` and `Dataset.==` with Blank-Node Isomorphism or Content Equality

*   **Pros**: Allows writing `graphA == graphB` directly in assertions and application code.
*   **Cons**: Overriding `==` and `hashCode` based on mutable contents violates Dart's `Object.hashCode` contract whenever a `Graph` or `Dataset` is mutated after insertion into a `Set` or `Map` (corrupting hash buckets, which is why `dart:core` `Set`, `List`, and `Map` retain identity `==`). Wiring blank-node isomorphism into `==` also hides worst-case backtracking search behind an equality operator without an `O(N)` canonical hash function outside full `RDF-C 1.0` SHA-256 canonicalization.
*   **Reason for Rejection**: Retaining `Object` identity on `==` while exposing explicit `containsSameTriples` / `containsSameQuads` (`O(N)`) and `areGraphsIsomorphic` / `areDatasetsIsomorphic` (`package:rdf_dart/isomorphism.dart`) keeps cost and semantics explicit.

### Alternative 10: Supporting Generalized RDF Term Positions or Bundling SPARQL Variables in `RdfTerm`

*   **Pros**: Allows RDFS/OWL intermediate rule engines, JSON-LD framing, or SPARQL triple patterns (`?s ?p ?o`) to reuse `Triple` and `RdfTerm` directly.
*   **Cons**: Forces every consumer of `Graph` and `Dataset` to handle impossible RDF 1.2 term combinations (such as `Literal` subjects, `BlankNode` predicates, or unbound `Variable`s inside a concrete `Graph`) at runtime instead of catching them at compile time.
*   **Reason for Rejection**: `sealed class RdfTerm` and `sealed class RdfSubject` model strict W3C RDF 1.2 data; future SPARQL pattern engines and rule engines will define a separate `TriplePattern` / `PatternTerm` hierarchy over `RdfTerm`.

### Alternative 11: Avoiding `package:iri` and `package:xsd` Re-Exports in `package:rdf_dart/rdf_dart.dart`

*   **Pros**: Keeps `package:rdf_dart`'s top-level namespace smaller and decouples `package:rdf_dart`'s SemVer major version from breaking changes in `package:iri` or `package:xsd`.
*   **Cons**: Because `Iri`, `XsdDatatype<T>`, and XSD value classes (`XsdDecimal`, `XsdDateTime`, `XsdDuration`, `XsdBytes`) appear directly in `IriTerm` and `Literal` method signatures, omitting re-exports triggers Dart's `depend_on_referenced_packages` lint warning whenever an application calls `Literal.fromXsd(v, XsdDatatypes.date)` without manually adding `xsd` and `iri` to its own `pubspec.yaml`.
*   **Reason for Rejection**: Re-exporting `package:iri/iri.dart` and `package:xsd/xsd.dart` from `lib/rdf_dart.dart` lets callers import a single library while unreferenced `XsdDatatypes` codecs remain tree-shaken; pre-1.0 (`0.1.0`) versioning permits breaking API adjustments across workspace packages via minor version bumps prior to `1.0.0`.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Deep `TripleTerm` Call-Stack Exhaustion:** Arbitrarily nested quoted triples (`<<( s p <<( ... )>> )>>`) can overflow JavaScript and WebAssembly call stacks during `==`, `hashCode`, or `toString()` if traversed recursively. *Mitigation:* `TripleTerm` memoizes `hashCode` and `isGround` in `O(1)` at construction and unwraps nested `TripleTerm` chains iteratively.
*   **Secondary Index Heap Overhead:** Maintaining three nested hash indexes (`SPO`, `POS`, `OSP`) triples map-node memory on write-heavy workloads. *Mitigation:* `InMemoryGraph` builds `SPO` eagerly, materializes `POS` and `OSP` lazily only when unbound-subject or `(S, null, O)` queries occur, and removes empty nested maps during `remove`.
*   **Designing Before Concrete Syntax Parsers Are Implemented:** Building the data model before `N-Triples`, `N-Quads`, `Turtle`, or `TriG` codecs risks missing zero-copy substring/offset entry points or version-header hooks. *Mitigation:* `IriTerm`, `LanguageTag`, and `BaseDirection` expose `[start, end)` buffer-slice parsers, `Graph` and `Dataset` track `RdfVersionProfile` (`minimumProfile`) in `O(1)` for early `VERSION` directives and HTTP `Content-Type` headers, W3C `rdf-tests` cases are ported into multi-runtime unit tests, and initial release at `0.1.0` allows pre-1.0 API adjustments if needed by Milestone 2 codecs.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Denial-of-Service Resilience:**
    *   **Bounded Isomorphism Backtracking:** `findGraphIsomorphism` and `findDatasetIsomorphism` partition ground statements in `O(N)`, factor disconnected blank-node components into 1-WL descriptor buckets, refine 1-WL signatures using deterministic 30-bit integer mixing, and enforce `maxBacktrackSteps = 100000` across every failed candidate assignment (throwing `IsomorphismComplexityException`) to prevent *Dataset Poisoning* CPU freezes ([RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html#L4089-L4098)).
    *   **Linear-Time & Stack-Safe Term Operations:** UTF-16 scalar validation on `Literal.lexicalForm` and RFC 5646 §2.2.9 ABNF validation on `LanguageTag` execute in single-pass `O(L)` time with zero backtracking regexes. `TripleTerm` memoizes `hashCode` and `isGround` in `O(1)` at construction and traverses nested `TripleTerm` chains iteratively so depth-`10,000+` reification chains cannot trigger `StackOverflowError` or `O(D^2)` hashing on `vm`, `dart2js`, or `dart2wasm`.
    *   **Escaped Diagnostics & Log-Injection Prevention:** All `FormatException` messages set `source: null`, clamp excerpts to `<= 120` UTF-16 code units, and escape ASCII/C1 controls, unpaired surrogates, noncharacters, and all 12 Unicode `Bidi_Control` characters via Dart `\uXXXX` / `\u{XXXXXX}` escapes, while diagnostic `toString()` on RDF terms and statements escapes control and `Bidi_Control` characters via W3C N-Triples 1.2 `\uXXXX` / `\UXXXXXXXX` escapes.
*   **Performance, Memory & Bundle Footprint:**
    *   **Lazy Secondary Indexing & Empty-Map Pruning:** Write-only and subject-grouped (`SPO`) workloads allocate zero `POS` or `OSP` maps; once materialized, secondary indexes update incrementally in `O(1)` per novel triple and prune empty nested maps on `remove`.
    *   **Tree-Shaking Isolation:** `lib/isomorphism.dart` isolates the isomorphism solver from `lib/rdf_dart.dart`, `Xsd` vocabulary constants parse `XsdIris` strings lazily without referencing `XsdDatatypes`, and `Literal.tryDecode` checks exact IRI equality before consulting `XsdDatatypes.byIri` only when `allowSubtypes: true` is passed.
*   **Rollout & Backward Compatibility:**
    *   Published initially inside the workspace at `version: 0.1.0` (`package:rdf_dart`) and extended additively to `0.2.0` (`ntriples.dart` and `nquads.dart`, see [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)) so concrete syntax codecs (`N-Triples`, `N-Quads`, `Turtle`, `TriG`) validate all streaming/builder boundaries prior to locking `1.0.0`.

--------------------------------------------------------------------------------

## Additional Resources

*   [RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html) — W3C RDF 1.2 Concepts (local git-ignored copy in `./specs/`; upstream: [W3C RDF 1.2 Concepts](https://www.w3.org/TR/rdf12-concepts/)).
*   [RDF 1.2 Semantics.html](../../specs/RDF%201.2%20Semantics.html) — W3C RDF 1.2 Semantics Sections 4, 5, 7–10, and RDF/RDFS vocabulary tables (local git-ignored copy in `./specs/`; upstream: [W3C RDF 1.2 Semantics](https://www.w3.org/TR/rdf12-semantics/)).
*   [README.md](../../specs/rdf-tests-main/README.md) — Official W3C RDF 1.1 and RDF 1.2 N-Triples, N-Quads, Turtle, TriG, and Semantics test suites in `./specs/rdf-tests-main/` (upstream: [w3c/rdf-tests](https://github.com/w3c/rdf-tests)).
*   [iri.md](./iri.md), [xsd.md](./xsd.md), and [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md) — Approved sibling and companion design specifications for `package:iri` `1.0.0`, `package:xsd` `1.0.0`, and `package:rdf_dart` `0.2.0` N-Triples/N-Quads codecs.
*   IETF [RFC 5646](https://www.rfc-editor.org/rfc/rfc5646) (BCP 47: Tags for Identifying Languages, Sections 2.1 and 2.2.9).

## Future Improvements

*   **Pure-Dart Stateful Prefix/Block Syntax Codecs (`Turtle` & `TriG`):** Building on `0.2.0`'s `N-Triples` and `N-Quads` codecs ([rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)), add parsers and serializers for RDF 1.2 `Turtle` and `TriG` (`package:rdf_dart/turtle.dart`, `package:rdf_dart/trig.dart`, delivered in `0.3.0` per [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md)) reusing [lexical.dart](../../packages/rdf_dart/lib/src/codec/lexical.dart) and `RdfVersionProfile`.
*   **Parameterized Entailment & Inference Engines (`D-Entailment`, `RDFS 1.2`, `OWL 2` Profiles):** Extensible `RdfDatatype` and `EntailmentRegime` abstractions supporting Simple, RDF, parameterized XSD/custom `D`-entailment, RDFS 1.2 subsumption (delivered in `0.4.0` via `package:rdf_dart/reasoner.dart` per [rdf_dart_reasoner.md](./rdf_dart_reasoner.md) and [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)), and future rule-based OWL 2 profile (e.g., OWL 2 RL) consistency checking and graph materialization.
*   **Dataset Canonicalization & External-Format Packages:** Cryptographic W3C RDF Dataset Canonicalization (`RDFC-1.0`, delivered in `0.5.0` as tree-shakeable barrel `package:rdf_dart/canonicalization.dart` per [rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md)), plus future separate workspace packages for `RDF/XML` and `JSON-LD 1.1`.
*   **Synchronous Embedded & Asynchronous Remote Persistence:** Synchronous embedded `Graph`/`Dataset` implementations (e.g., FFI/Wasm `sqlite3`) implementing `Graph`/`Dataset` directly, alongside a dedicated `Future`/`Stream`-based store abstraction for IndexedDB and SPARQL 1.2 Graph Store HTTP endpoints (delivered for W3C GSP in `package:sparql` `0.1.0` via `GraphStore`, `InMemoryGraphStore`, `GspHttpClient`, and `GspHttpHandler` per [sparql_gsp.md](./sparql_gsp.md), extended with `SparqlQueryExecutor`, `SparqlUpdateExecutor`, `SparqlQueryHttpClient`, and `SparqlUpdateHttpClient` in `0.2.0` per [sparql_protocol.md](./sparql_protocol.md), extended with `SparqlHttpHandler` in `package:sparql` `0.3.0` and embedded FFI `OxigraphStore` in `package:oxigraph` `0.2.0` per [sparql_protocol_server.md](./sparql_protocol_server.md), and extended with W3C Service Description in [service_description.dart](../../packages/sparql/lib/service_description.dart), RFC 10008 HTTP `QUERY` (`queryDirect`), and frozen `GraphStore` `0.4.0` contracts per [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md), and extended with persistent RocksDB storage (`OxigraphStore.open`, `openReadOnly`, `backup`, `flush`, `optimize`), `OxigraphStore implements GraphStore` (`14/14` W3C GSP scripts), and native RDF 1.2 `load*` / `bulkLoad*` / `dump*` I/O in `package:oxigraph` `0.3.0` per [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md)).

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is divided into four sequential phases, each ending with a CLI verification checkpoint that leaves the workspace buildable and passing all tests. All `./...` paths below are relative to the workspace root (`/home/mark/Code/egm_rdf`), and all W3C `rdf-tests` vectors are embedded inline as Dart constants inside `test/*.dart` (never read from git-ignored `./specs/` at test runtime so browser `dart2js` and `dart2wasm` suites execute identically to `vm`).

### Target Files to Create/Modify

#### Phase 1: Workspace Registration, Package Skeleton, Escaped Diagnostics & RFC 5646 `LanguageTag`
*Phase 1 Checkpoint: `dart pub get` and `dart analyze --fatal-infos` (at `/home/mark/Code/egm_rdf`), plus `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (inside `./packages/rdf_dart`), exit `0`.*

##### 1. [`./pubspec.yaml`](../../pubspec.yaml) (Modify)
*   **Type / Scope**: Dart Pub Workspace Root Manifest
*   **Rationale & Proposed Changes**: Appends `packages/rdf_dart` to `workspace: [packages/iri, packages/xsd, packages/rdf_dart]` so `package:rdf_dart` resolves against the shared workspace lockfile and SDK constraint (`^3.14.0`).

##### 2. [`./packages/rdf_dart/pubspec.yaml`](../../packages/rdf_dart/pubspec.yaml) (Create)
*   **Type / Scope**: Package Manifest (`package:rdf_dart`)
*   **Rationale & Proposed Changes**: Declares `name: rdf_dart`, `version: 0.2.0` (bumped from `0.1.0` in [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)), `description: "W3C RDF 1.2 data model, vocabularies, indexed Graph and Dataset collections, N-Triples and N-Quads codecs, and blank-node isomorphism for Dart."`, `repository: https://github.com/dropbear-software/rdf_dart`, `issue_tracker: https://github.com/dropbear-software/rdf_dart/issues`, `topics: [rdf, rdf12, linked-data, semantic-web, graph]`, `resolution: workspace`, `environment: { sdk: ^3.14.0 }`, `dependencies: { iri: ^1.0.0, xsd: ^1.0.0 }`, and `dev_dependencies: { lints: ^6.1.0, test: ^1.32.0 }` (paired with [`./packages/rdf_dart/.pubignore`](../../packages/rdf_dart/.pubignore) in `0.2.0`).

##### 3. [`./packages/rdf_dart/analysis_options.yaml`](../../packages/rdf_dart/analysis_options.yaml) (Create)
*   **Type / Scope**: Package Static Analysis Configuration
*   **Rationale & Proposed Changes**: Includes `../../analysis_options.yaml` so running `dart analyze` inside `./packages/rdf_dart` enforces `strict-casts`, `strict-inference`, `strict-raw-types`, `implementation_imports: error`, `constant_identifier_names`, `non_constant_identifier_names`, `prefer_final_locals: true`, and `public_member_api_docs: true`.

##### 4. [`./packages/rdf_dart/dartdoc_options.yaml`](../../packages/rdf_dart/dartdoc_options.yaml) (Create)
*   **Type / Scope**: API Documentation Analyzer Configuration
*   **Rationale & Proposed Changes**: Configures `dartdoc` to promote `broken-link`, `missing-from-search-index`, `orphaned-file`, and `unresolved-doc-reference` warnings to errors (matching `../iri/dartdoc_options.yaml` and `../xsd/dartdoc_options.yaml`) so `dart doc --dry-run` rejects broken documentation references.

##### 5. [`./packages/rdf_dart/LICENSE`](../../packages/rdf_dart/LICENSE) (Create)
*   **Type / Scope**: Package License
*   **Rationale & Proposed Changes**: Adds the MIT License text (`Copyright (c) 2025-2026 Dropbear Software`), matching `../iri/LICENSE` and `../xsd/LICENSE`.

##### 6. [`./packages/rdf_dart/lib/src/diagnostics.dart`](../../packages/rdf_dart/lib/src/diagnostics.dart) (Create)
*   **Type / Scope**: Dart Library Module (UTF-16 Scalar Scanner, Bidi-Escaped `FormatException` Builder & N-Triples 1.2 Debug Escaper)
*   **Rationale & Proposed Changes**: Implements single-pass `findUnpairedSurrogateOffset(String input, [int start = 0, int? end])` returning `-1` when valid or the UTF-16 failure index on an unpaired high (`0xD800..0xDBFF`) or low (`0xDC00..0xDFFF`) surrogate (allowing `U+0000` and `U+FFFE..U+FFFF`), alongside surrogate predicates `isHighSurrogate`, `isLowSurrogate`, and `combineSurrogates`. Implements `buildFormatException(String message, String input, int start, int end, [int? failureOffset])` (plus `0.2.0` multi-line `//***@`-redacting `buildLineFormatException(...)` per [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), `0.4.0` `formatDiagnosticExcerpt(...)` per [rdf_dart_reasoner.md](./rdf_dart_reasoner.md), and `0.5.0` `%2F%2F***%40` percent-encoded authority redaction, whitespace/SPARQL authority-delimiter termination, and public re-exports of `formatDiagnosticExcerpt`, `findUnpairedSurrogateOffset`, and `writeNTriplesString` from [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) per [sparql_gsp.md](./sparql_gsp.md) and [sparql_protocol.md](./sparql_protocol.md)) setting `source: null` with `<= 120`-unit clamped excerpts escaping `"`, `\`, ASCII/C1 controls, unpaired surrogates, noncharacters, and all 12 Unicode `Bidi_Control` characters via Dart `\uXXXX` / `\u{XXXXXX}` notation. Also provides N-Triples 1.2 string (`writeNTriplesString` / `formatNTriplesString`) and `<IRIREF>` (`writeNTriplesIri` / `formatNTriplesIri`) escaping helpers using `\uXXXX` / `\UXXXXXXXX` (`UCHAR`-only inside `<IRIREF>`) for `RdfTerm.toString()`.

##### 7. [`./packages/rdf_dart/lib/src/language_tag.dart`](../../packages/rdf_dart/lib/src/language_tag.dart) (Create)
*   **Type / Scope**: Dart Library Module (`BaseDirection` & RFC 5646 §2.1 / §2.2.9 `LanguageTag`)
*   **Rationale & Proposed Changes**: Implements `enum BaseDirection` (`ltr`, `rtl`, slice-aware lowercase-only `parse`/`tryParse`) and `final class LanguageTag implements Comparable<LanguageTag>` (plus package-internal `validateLanguageTagSlice` and `createValidatedLanguageTag` added in `0.2.0` per [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)). Enforces `RangeError.checkValidRange`, matches the 26 closed RFC 5646 §2.1 `grandfathered` tags (`17` irregular + `9` regular) ASCII-case-insensitively against the full `[start, end)` slice before falling through to `privateuse` and `langtag` subtag positions (`2*3ALPHA ["-" extlang]` capped at 3 `extlang` subtags, `4ALPHA`, `5*8ALPHA`, `script`, `region`, `variant`, `extension`, trailing `privateuse`), precomputes a 30-bit ASCII-lowercased `hashCode`, implements ASCII case-insensitive `==` and `compareTo` without allocating substrings, and provides `toLowerCase()`.

##### 8. [`./packages/rdf_dart/lib/rdf_dart.dart`](../../packages/rdf_dart/lib/rdf_dart.dart) (Create)
*   **Type / Scope**: Primary Public Library Barrel (Phase 1 Surface)
*   **Rationale & Proposed Changes**: Creates a documented `library;` entry point re-exporting `package:iri/iri.dart` and `package:xsd/xsd.dart` alongside `show BaseDirection, LanguageTag` from `src/language_tag.dart`.

##### 9. [`./packages/rdf_dart/test/language_tag_test.dart`](../../packages/rdf_dart/test/language_tag_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Unit Test Suite (`LanguageTag` & `BaseDirection`)
*   **Rationale & Proposed Changes**: Verifies `BaseDirection` (`'ltr'`, `'rtl'`, rejecting `'LTR'` per W3C `ntriples-langdir-bad-2` and `'unk'` per `ntriples-langdir-bad-1`), all 26 RFC 5646 §2.1 grandfathered tags (e.g., `i-klingon`, `en-GB-oed`, `sgn-BE-FR`, `zh-min-nan`) alongside extended prefix fallthrough (`'no-bok-NO'`, `'zh-min-x-priv'`), `extlang` bounds (`<= 3` after 2–3 letter primary tags, rejected after 4–8 letter primary tags), W3C negative vectors (`nt-syntax-bad-lang-01` rejecting `'1'` and `ntriples-langdir-bad-4` rejecting `'cantbethislong'`) plus RFC 5646 underscore/empty-subtag/2-digit-region rejections, `[start, end)` `RangeError`s, `null` returns without throwing on invalid `tryParse` inputs, case-preserving `value` with `toLowerCase()` (`'EN-GB'` -> `'en-gb'` per `dirlangtagged_string-c14n`), and ASCII case-insensitive `==`, `hashCode`, and `compareTo`.

#### Phase 2: Sealed `RdfTerm` Hierarchy, Statements (`Triple`, `Quad`), and Vocabularies (`RdfIris`/`Rdf`, `RdfsIris`/`Rdfs`, `Xsd`)
*Phase 2 Checkpoint: `dart analyze --fatal-infos` (at `/home/mark/Code/egm_rdf`) and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (inside `./packages/rdf_dart`) exit `0` across Phase 1 and Phase 2 suites.*

##### 10. [`./packages/rdf_dart/lib/src/vocab/iris.dart`](../../packages/rdf_dart/lib/src/vocab/iris.dart) (Create)
*   **Type / Scope**: Zero-Dependency Leaf Vocabulary String Module (`RdfIris` & `RdfsIris`)
*   **Rationale & Proposed Changes**: Declares `abstract final class RdfIris` (`static const String` constants for all 29 named RDF 1.2 Schema Appendix A.1 terms, `static String li(int index)` enforcing `RangeError.range(index, 1, 9007199254740991, 'index')`, plus arbitrary-precision `static String liBigInt(BigInt index)`, `static bool isContainerMembershipIri(String iri)`, and `static BigInt? tryParseContainerIndex(String iri)`) and `abstract final class RdfsIris` (`static const String` constants for all 16 named RDFS 1.2 terms) per Technical Plan Section 4 (built over package-internal `isRdfContainerMembershipIri(String iri)` added in `0.4.0` per [rdf_dart_reasoner.md](./rdf_dart_reasoner.md)) so `lib/src/model.dart` imports `RdfIris` without creating a library cycle with `Rdf`/`Rdfs`/`Xsd`.

##### 11. [`./packages/rdf_dart/lib/src/model.dart`](../../packages/rdf_dart/lib/src/model.dart) (Create)
*   **Type / Scope**: Dart Library Root (Sealed Term & Statement Hierarchy)
*   **Rationale & Proposed Changes**: Declares `sealed class RdfTerm`, `sealed class RdfSubject extends RdfTerm`, and `typedef RdfGraphName = RdfSubject` (`import 'dart:core'; import 'dart:core' as core;`). Links `part 'model/iri_term.dart';`, `part 'model/blank_node.dart';`, `part 'model/literal.dart';`, `part 'model/triple_term.dart';`, and `part 'model/statement.dart';` in a single library so Dart 3 exhaustiveness checks hold across `RdfTerm` and `RdfSubject`, and defines shared lazy `IriTerm.parse(...)` singletons (`kRdfLangStringIri`, `kRdfDirLangStringIri`, `kXsdStringIri`, `kXsdIntegerIri`) reused by `Literal` and `lib/src/vocab/`.

##### 12. [`./packages/rdf_dart/lib/src/model/iri_term.dart`](../../packages/rdf_dart/lib/src/model/iri_term.dart) (Create)
*   **Type / Scope**: `part of '../model.dart'` (`IriTerm`)
*   **Rationale & Proposed Changes**: Implements `final class IriTerm extends RdfSubject implements Comparable<IriTerm>` wrapping `final Iri iri`, delegating `parse`, `tryParse`, `fromUri`, `value`, `==`, `hashCode`, and `compareTo` to `Iri`, returning `isGround => true`, and formatting `toString()` as `<escaped-iri>` using N-Triples 1.2 `UCHAR` (`\uXXXX` / `\UXXXXXXXX`) escapes.

##### 13. [`./packages/rdf_dart/lib/src/model/blank_node.dart`](../../packages/rdf_dart/lib/src/model/blank_node.dart) (Create)
*   **Type / Scope**: `part of '../model.dart'` (`BlankNode`)
*   **Rationale & Proposed Changes**: Implements `final class BlankNode extends RdfSubject` with `final String? debugLabel` and `isGround => false`. Retains inherited `Object.==` (`identical`) and `Object.hashCode` (`identityHashCode`), and maintains an isolate-local monotonic `_nextBlankNodeDebugId` counter formatting `toString()` as `_:b$_debugId` (or `_:b${_debugId}_$sanitizedLabel` when `debugLabel` yields a non-empty ASCII-alphanumeric suffix clamped to `<= 32` characters) so distinct blank nodes within the same isolate never collide in debug diffs. In `0.2.0`, valid unclaimed `debugLabel` values are also preserved by default during N-Triples and N-Quads serialization ([rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)).

##### 14. [`./packages/rdf_dart/lib/src/model/literal.dart`](../../packages/rdf_dart/lib/src/model/literal.dart) (Create)
*   **Type / Scope**: `part of '../model.dart'` (`Literal`)
*   **Rationale & Proposed Changes**: Implements `final class Literal extends RdfTerm` per Technical Plan Sections 2 and 3: `Literal.typed` (rejecting unpaired UTF-16 surrogates and `RdfIris.langString` / `RdfIris.dirLangString` with `FormatException`), `Literal.string` (permitting `U+0000` and `U+FFFE..U+FFFF`), `Literal.lang` and `Literal.langString`, `Literal.fromXsd` (encoding via `datatype.encode(value)` and reusing `kXsdStringIri` / `kXsdIntegerIri` before falling back to `IriTerm.parse(datatype.iri)`), `Literal.boolean` / `Literal.bigInt` / `Literal.decimal` / `Literal.double` delegating to `Literal.fromXsd` over `XsdDatatypes.*`, `Literal.integer` (`core.int` -> `Xsd.integer`, normalizing JS `-0` to `'0'` and throwing `RangeError` on JS when `value.abs() > 9007199254740991`), datatype-checked `Literal.decode` / `Literal.tryDecode` (running exact `datatype.value == xsdDatatype.iri` first, and when `allowSubtypes: true` requiring `actual != null && actual.isValueSpaceSubsetOf(xsdDatatype) && actual.isValidLexical(lexicalForm)`), syntactic `==`/`hashCode`, and N-Triples 1.2 `toString()` (omitting `^^<...#string>` iff `datatype == Xsd.string && language == null`).

##### 15. [`./packages/rdf_dart/lib/src/model/triple_term.dart`](../../packages/rdf_dart/lib/src/model/triple_term.dart) (Create)
*   **Type / Scope**: `part of '../model.dart'` (`TripleTerm`)
*   **Rationale & Proposed Changes**: Implements `final class TripleTerm extends RdfTerm` wrapping `final Triple triple` (`TripleTerm(triple)` and `TripleTerm.from(s, p, o)`), eagerly computing `final bool isGround` and 30-bit `final core.int hashCode` in `O(1)` at construction, and unwrapping nested `TripleTerm` chains iteratively in `==` and `toString()` (`<<( <s> <p> <o> )>>`).

##### 16. [`./packages/rdf_dart/lib/src/model/statement.dart`](../../packages/rdf_dart/lib/src/model/statement.dart) (Create)
*   **Type / Scope**: `part of '../model.dart'` (`Triple` & `Quad`)
*   **Rationale & Proposed Changes**: Implements `final class Triple` (`const Triple(subject, predicate, object)`, `O(1)` `isGround`, `toTerm()`, `inGraph([graphName])`, iterative `==` and `toString()` `'<s> <p> <o> .'`) and `final class Quad` (`const Quad(triple, [graphName])`, `Quad.fromTerms(...)`, `isDefaultGraph`, `isGround`, `==`, `hashCode`, and `toString()` emitting `'<s> <p> <o> .'` when `graphName == null` or `'<s> <p> <o> <g> .'` otherwise).

##### 17. [`./packages/rdf_dart/lib/src/vocab/rdf_vocab.dart`](../../packages/rdf_dart/lib/src/vocab/rdf_vocab.dart) (Create)
*   **Type / Scope**: Dart Library Module (`Rdf` `IriTerm` Vocabulary Catalog)
*   **Rationale & Proposed Changes**: Declares `abstract final class Rdf` exposing lazy `static final IriTerm` singletons for all 29 named RDF 1.2 Schema Appendix A.1 terms (aliasing `kRdfLangStringIri` / `kRdfDirLangStringIri` from `model.dart` and calling `IriTerm.parse(RdfIris.*)` for the remaining 27 terms) alongside `static IriTerm li(int index)` (`IriTerm.parse(RdfIris.li(index))`), `static IriTerm liBigInt(BigInt index)`, `static bool isContainerMembershipProperty(RdfTerm term)`, and `static BigInt? tryParseContainerIndex(RdfTerm term)` per Technical Plan Section 4.

##### 18. [`./packages/rdf_dart/lib/src/vocab/rdfs_vocab.dart`](../../packages/rdf_dart/lib/src/vocab/rdfs_vocab.dart) (Create)
*   **Type / Scope**: Dart Library Module (`Rdfs` `IriTerm` Vocabulary Catalog)
*   **Rationale & Proposed Changes**: Declares `abstract final class Rdfs` exposing lazy `static final IriTerm` singletons (`IriTerm.parse(RdfsIris.*)`) for all 16 RDFS 1.2 terms (`rdfsClass` for `rdfs:Class` and `proposition` for RDFS 1.2 `rdfs:Proposition`).

##### 19. [`./packages/rdf_dart/lib/src/vocab/xsd_vocab.dart`](../../packages/rdf_dart/lib/src/vocab/xsd_vocab.dart) (Create)
*   **Type / Scope**: Dart Library Module (`Xsd` `IriTerm` Vocabulary Catalog)
*   **Rationale & Proposed Changes**: Declares `abstract final class Xsd` exposing lazy `static final IriTerm` singletons for all 39 RDF-compatible XSD 1.1 built-in datatypes (aliasing `kXsdStringIri` / `kXsdIntegerIri` from `model.dart` and calling `IriTerm.parse(XsdIris.*)` for the remaining 37 datatypes) without importing or referencing `XsdDatatypes`, so referencing `Xsd.*` retains no XSD codec classes.

##### 20. [`./packages/rdf_dart/lib/rdf_dart.dart`](../../packages/rdf_dart/lib/rdf_dart.dart) (Modify)
*   **Type / Scope**: Primary Public Library Barrel (Phase 2 Additions)
*   **Rationale & Proposed Changes**: Exports `RdfTerm`, `RdfSubject`, `RdfGraphName`, `IriTerm`, `BlankNode`, `Literal`, `TripleTerm`, `Triple`, `Quad`, `RdfIris`, `Rdf`, `RdfsIris`, `Rdfs`, and `Xsd` using explicit `show` clauses.

##### 21. [`./packages/rdf_dart/test/term_and_literal_test.dart`](../../packages/rdf_dart/test/term_and_literal_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Unit Test Suite (Terms, Literals, Vocabularies, XSD Bridge & Deep `TripleTerm`s)
*   **Rationale & Proposed Changes**: Verifies exhaustive Dart 3 `switch` matching on `RdfSubject` and `RdfTerm`, `BlankNode` reference identity and isolate-unique debug `toString()` (including punctuation-only and >32-char `debugLabel` sanitization), and UTF-16 unpaired-surrogate `FormatException`s (`turtle12-surrogates-bad-04`) vs. accepted `\u0000`/`\uFFFF` (`ill-formed-string`, `literal_all_controls`). Also tests rejected `Literal.typed('x', Rdf.langString)` (`ntriples-langdir-bad-3`, `ntriples-langdir-bad-5`), `"chat"@fr == "chat"@FR` (`lowercase-language-string`, `uppercase-dir-language-string`), `"1"^^xsd:integer != "01"^^xsd:integer`, `Literal.integer(-0)` -> `"0"^^xsd:integer`, `Literal.double(double.infinity)` -> `"INF"^^xsd:double`, `tryDecode` disjoint rejection (`"1"^^xsd:integer` as `XsdDatatypes.boolean` -> `null`), `allowSubtypes: true` valid subtype decoding (`"1"^^xsd:byte` as `XsdDatatypes.int` -> `1`) vs. ill-typed subtype rejection (`"999"^^xsd:byte` as `XsdDatatypes.int` -> `null`, `"1.5"^^xsd:integer` as `XsdDatatypes.decimal` -> `null`, `"2026-11-16T12:00:00"^^xsd:dateTimeStamp` as `XsdDatatypes.dateTime` -> `null`), custom `XsdDatatype<T>` exact-match consistency across `allowSubtypes`, all `Rdf`/`Rdfs`/`Xsd` IRI mappings, container membership `li`/`liBigInt`/`isContainerMembershipIri`/`isContainerMembershipProperty`/`tryParseContainerIndex` helpers (including `> 2^53 - 1` `BigInt` indices, `RangeError`s, and non-`IriTerm`s), and completion without `StackOverflowError` on a depth-`15,000` nested `TripleTerm` chain across `vm`, `dart2js`, and `dart2wasm`.

#### Phase 3: Synchronous `Graph` & `Dataset` Contracts, Lazy `SPO`/`POS`/`OSP` Indexing & Unmodifiable Views
*Phase 3 Checkpoint: `dart analyze --fatal-infos` (at `/home/mark/Code/egm_rdf`) and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (inside `./packages/rdf_dart`) exit `0` across Phases 1–3.*

##### 22. [`./packages/rdf_dart/lib/src/graph.dart`](../../packages/rdf_dart/lib/src/graph.dart) (Create)
*   **Type / Scope**: Dart Library Module (`RdfVersionProfile`, `Graph`, `InMemoryGraph` & `UnmodifiableGraphView`)
*   **Rationale & Proposed Changes**: Implements `enum RdfVersionProfile`, `abstract interface class Graph`, `final class InMemoryGraph implements Graph` (plus package-internal `createDatasetOwnedGraph`, `GraphViewUnwrapper` / `unwrapGraphTarget`, `remapTripleBlankNodes`, `ModCheckedIterable<T>`, and `debug*` secondary-index state getters for unit testing), and `final class UnmodifiableGraphView implements Graph`. Stores deduplicated `Triple` instances in `_triples` (`LinkedHashSet<Triple>`, exposed via `UnmodifiableSetView<Triple>`) alongside an eager `_spo` map and lazy `_pos`/`_osp` maps (`_osp` serving both `(null, null, O)` and `(S, null, O)`, while `predicates`/`objects` scan `_triples` with a per-iterator `Set` when unmaterialized), maintaining incremental `O(1)` index updates, empty nested map removal on `remove`, and `O(1)` non-recursive `_nonGroundCount` / `_dirLangCount` / `_tripleTermCount` counters (`isGround` and `minimumProfile`). Implements `mergeFrom` blank-node freshening (staging `other` on self-aliased merges and iteratively remapping nested `TripleTerm`s), `removeMatching`, `containsSameTriples`, and `_modificationCount` `ConcurrentModificationError` checks on all lazy iterators.

##### 23. [`./packages/rdf_dart/lib/src/dataset.dart`](../../packages/rdf_dart/lib/src/dataset.dart) (Create)
*   **Type / Scope**: Dart Library Module (`GraphTarget`, `Dataset`, `InMemoryDataset` & `UnmodifiableDatasetView`)
*   **Rationale & Proposed Changes**: Implements `sealed class GraphTarget` (`AllGraphsTarget`, `DefaultGraphTarget`, `NamedGraphTarget` with value-based `==`/`hashCode`/`toString()`, and `fromGraphName`), `abstract interface class Dataset`, `final class InMemoryDataset implements Dataset`, and `final class UnmodifiableDatasetView implements Dataset`. Owns private `InMemoryGraph` instances for `defaultGraph` and `_namedGraphs`, returns a dynamic name-keyed `_DatasetNamedGraphView` proxy from `namedGraph(name)` so retained handles stay live across `0 -> 1` auto-registration and `1 -> 0` auto-pruning, tracks dataset-level `_totalQuads`, `_nonGroundTripleCount`, `_blankGraphNameCount`, `_dirLangTripleCount`, and `_tripleTermTripleCount` in `O(1)` (`isGround` and `minimumProfile`), exposes live `SetBase` views for `namedGraphNames` and `quads` enforcing `_modificationCount` `ConcurrentModificationError` checks, wraps all `Graph` views returned from `UnmodifiableDatasetView` in `UnmodifiableGraphView`, and implements `mergeFromDataset` (staging `other` on self-aliased merges and freshening blank nodes across `defaultGraph`, named-graph triples, nested `TripleTerm`s, and `BlankNode` graph names).

##### 24. [`./packages/rdf_dart/lib/rdf_dart.dart`](../../packages/rdf_dart/lib/rdf_dart.dart) (Modify)
*   **Type / Scope**: Primary Public Library Barrel (Complete `0.1.0` Core Surface)
*   **Rationale & Proposed Changes**: Exports `RdfVersionProfile`, `Graph`, `InMemoryGraph`, `UnmodifiableGraphView`, `GraphTarget`, `AllGraphsTarget`, `DefaultGraphTarget`, `NamedGraphTarget`, `Dataset`, `InMemoryDataset`, and `UnmodifiableDatasetView`.

##### 25. [`./packages/rdf_dart/test/graph_and_dataset_test.dart`](../../packages/rdf_dart/test/graph_and_dataset_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Unit Test Suite (`Graph`, `Dataset`, Lazy Indexing, Views & Mutation Safety)
*   **Rationale & Proposed Changes**: Verifies all 8 `(subject?, predicate?, object?)` patterns against an unindexed oracle before and after secondary-index materialization and incremental `add`/`remove`/`clear` cycles. Tests `minimumProfile` transitions (`1.1` <-> `1.2-basic` <-> `1.2`) and `isGround` transitions on both `Graph` and `Dataset` (including `BlankNode`-named graphs holding ground triples), `GraphTarget` routing and `NamedGraphTarget` value equality, live `dataset.namedGraph(g)` proxy consistency across pre-insertion handles and `removeNamedGraph(g)` + `addQuad` re-insertion, deep `UnmodifiableDatasetView` `UnsupportedError` enforcement (`view.defaultGraph.add` and `view.namedGraph(g).add`), `addAll` RDF Union vs. `mergeFrom` / `mergeFromDataset` RDF Merge (including self-aliased `g.mergeFrom(g)`), `Object` identity on `==` (`Set<Graph>` stability across mutations) vs. `containsSameTriples` / `containsSameQuads`, and `ConcurrentModificationError` on mid-iteration mutations across `triples`, `match`, `namedGraphNames`, `quads`, and `matchQuads`.

#### Phase 4: Blank-Node Isomorphism (`package:rdf_dart/isomorphism.dart`), Tree-Shaking Check, Documentation & Release Readiness
*Phase 4 Checkpoint: `dart format --output=none --set-exit-if-changed .` and `dart analyze --fatal-infos` (at `/home/mark/Code/egm_rdf`), plus `dart doc --dry-run`, `dart test --branch-coverage --coverage-path=coverage/lcov.info` (`>= 95%` line and branch coverage across `lib/src/`), and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (inside `./packages/rdf_dart`), exit `0`.*

##### 26. [`./packages/rdf_dart/lib/src/isomorphism/signature.dart`](../../packages/rdf_dart/lib/src/isomorphism/signature.dart) (Create)
*   **Type / Scope**: Dart Library Module (`IsomorphismSource`, Ground Partitioning, Component Splitting & 1-WL Color Refinement)
*   **Rationale & Proposed Changes**: Defines the minimal read-only `abstract interface class IsomorphismSource` contract over `Dataset` and single-`Graph` adapters, implements `O(N)` `partitionAndCheckGroundQuads` (checking `length`, `defaultGraphLength`, `namedGraphNames.length`, `isGround`, `minimumProfile`, `BlankNode` named-graph count, per-IRI-named-graph `length`/`isGround`/`minimumProfile`, and ground-quad count/membership), iterative blank-node extraction across `graphName`, `subject`, and nested `TripleTerm` chains in `object`, co-occurrence connected-component partitioning, and deterministic 30-bit JS-safe iterative 1-WL color refinement (initializing vertex colors uniformly to `0` via `_VertexColorTuple` and mixing 30-bit hashes via `src/hash30.dart` extracted in `0.4.0` per [rdf_dart_reasoner.md](./rdf_dart_reasoner.md)) encoding statement positions and `TripleTerm` depth without consulting `identityHashCode`.

##### 27. [`./packages/rdf_dart/lib/src/isomorphism/solver.dart`](../../packages/rdf_dart/lib/src/isomorphism/solver.dart) (Create)
*   **Type / Scope**: Dart Library Module (`IsomorphismComplexityException` & Bounded Backtracking Bijection Solver)
*   **Rationale & Proposed Changes**: Implements `IsomorphismComplexityException`, `findDatasetIsomorphism` (via `_DatasetIsomorphismSource`), `areDatasetsIsomorphic`, `findGraphIsomorphism` (via a zero-copy `_SingleGraphDatasetAdapter implements IsomorphismSource`), and `areGraphsIsomorphic` routing through `_findIsomorphism` per Technical Plan Section 6: groups disconnected components into `(vertexCount, nonGroundQuadCount, sorted1WlColorHistogram)` buckets and matches each component greedily to the first isomorphic unmatched partner in its bucket, binds singleton color classes in `O(1)`, branches on smallest ambiguous color classes with immediate incident-statement and neighborhood-color pruning, increments a shared `steps` counter on every failed candidate assignment (`RangeError.checkNotNegative` when `maxBacktrackSteps < 0`, throwing `IsomorphismComplexityException` when `steps > maxBacktrackSteps`), and verifies the final `Map<BlankNode, BlankNode>` witness bijection in `O(N)` via `verifyIsomorphismWitness`.

##### 28. [`./packages/rdf_dart/lib/isomorphism.dart`](../../packages/rdf_dart/lib/isomorphism.dart) (Create)
*   **Type / Scope**: Standalone Public Library Entry Point (`package:rdf_dart/isomorphism.dart`)
*   **Rationale & Proposed Changes**: Exports via explicit `show` clauses `IsomorphismComplexityException`, `areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, and `findDatasetIsomorphism`.

##### 29. [`./packages/rdf_dart/test/isomorphism_test.dart`](../../packages/rdf_dart/test/isomorphism_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Unit Test Suite (RDF 1.1 & 1.2 Graph and Dataset Isomorphism)
*   **Rationale & Proposed Changes**: Verifies ground fast paths (including mismatched ground/non-ground quad counts with equal total length), cyclic and automorphic blank-node graphs, and disconnected blank-node components—including equisignature non-isomorphic 1-WL-equivalent component pairs ($K_{3,3} \sqcup \text{Prism}_3$ vs. $\text{Prism}_3 \sqcup K_{3,3}$). Tests blank-node-relabeled W3C RDF 1.2 `TripleTerm` pairs derived from Semantics `test002sbr`/`test002sor`, `test004sr`/`test004fr`, and TriG 1.2 `trig12-eval-bnode-1`/`trig12-eval-bnode-2`, a synthetic depth-`5,000` nested `TripleTerm` blank-node chain, W3C `Dataset` blank-node graph-name vectors (`alternating_bnode_graphs`, `labeled_blank_node_graph`) alongside a synthetic dataset co-referencing a `BlankNode` graph name inside `defaultGraph` and across named graphs, case-varied `@FR` vs. `@fr` literals adjacent to blank nodes, witness `Map<BlankNode, BlankNode>` bijectivity, and `IsomorphismComplexityException` termination when `maxBacktrackSteps: 50` is exceeded on the non-isomorphic 13-regular 16-blank-node pair ($\overline{C_{16}}$ vs. $\overline{C_8 \sqcup C_8}$) across `vm`, `dart2js`, and `dart2wasm`.

##### 30. [`./packages/rdf_dart/test/tree_shaking_smoke_test.dart`](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart) (Create)
*   **Type / Scope**: VM Compiler Smoke Test (`dart2js` Tree-Shaking Verification)
*   **Rationale & Proposed Changes**: Runs `@TestOn('vm')` `dart compile js -O1 --packages=${(await Isolate.packageConfig)!.toFilePath()}` checks verifying that a minimal `package:rdf_dart/rdf_dart.dart` program retains `InMemoryGraph` while eliminating `IsomorphismComplexityException`, `NTriplesCodec`, `NQuadsCodec`, `XsdFloatDatatype`, `FloatScanResult`, and `XsdDateTime` (plus `0.2.0`'s `package:rdf_dart/ntriples.dart` isolation check per [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)).

##### 31. [`./packages/rdf_dart/README.md`](../../packages/rdf_dart/README.md) (Create)
*   **Type / Scope**: Package Documentation
*   **Rationale & Proposed Changes**: Documents `package:rdf_dart` (`0.2.0`) quick-start examples, the sealed `RdfTerm` hierarchy, RDF 1.2 directional language strings, `TripleTerm`s, and `RdfVersionProfile`, typed `package:xsd` conversion (`[XsdDatatypes]`) and `package:iri` interop (`[Iri]`), N-Triples and N-Quads codecs (`package:rdf_dart/ntriples.dart`, `package:rdf_dart/nquads.dart`), the `Graph`/`Dataset` equality and canonicalization guide (`==` identity vs. `containsSameTriples`/`containsSameQuads` vs. `package:rdf_dart/isomorphism.dart` vs. W3C `c14n` and `RDF-C 1.0`), tree-shaking boundaries, and V8 `SlicedString` parser memory guidance.

##### 32. [`./packages/rdf_dart/CHANGELOG.md`](../../packages/rdf_dart/CHANGELOG.md) (Create)
*   **Type / Scope**: Release Changelog
*   **Rationale & Proposed Changes**: Records the `0.1.0` core data-model and isomorphism release alongside the `0.2.0` N-Triples and N-Quads codec release ([rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)).

##### 33. [`./packages/rdf_dart/example/rdf_dart_example.dart`](../../packages/rdf_dart/example/rdf_dart_example.dart) (Create)
*   **Type / Scope**: Executable Package Example
*   **Rationale & Proposed Changes**: Provides a runnable example building an RDF 1.2 `Dataset` with multilingual `BaseDirection.rtl` titles, typed `Literal.decimal` values, and `TripleTerm` provenance statements, inspecting `minimumProfile`, round-tripping through `nquads` and `ntriples` ([rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md)), and comparing `containsSameQuads` against `findDatasetIsomorphism`.

##### 34. [`./README.md`](../../README.md) (Modify)
*   **Type / Scope**: Workspace Root Documentation
*   **Rationale & Proposed Changes**: Adds ``[`package:rdf_dart`](./packages/rdf_dart/README.md)`` to the `Packages` table, adds the `cd packages/rdf_dart && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` command block under `Development Commands`, and links [rdf_dart.md](./rdf_dart.md) under `Design Documents`.

### Verification Plan

*   **Workspace Resolution & Dependency Boundary**: `dart pub get` at `/home/mark/Code/egm_rdf` exits `0`, with [pubspec.yaml](../../packages/rdf_dart/pubspec.yaml) declaring runtime `dependencies` exclusively on workspace `iri` and `xsd`.
*   **Static Analysis & Formatting**: `dart analyze --fatal-infos` and `dart format --output=none --set-exit-if-changed .` at `/home/mark/Code/egm_rdf` exit `0`.
*   **Multi-Runtime Unit & W3C Vector Tests**: `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` inside `./packages/rdf_dart` exits `0` across [language_tag_test.dart](../../packages/rdf_dart/test/language_tag_test.dart), [term_and_literal_test.dart](../../packages/rdf_dart/test/term_and_literal_test.dart), [graph_and_dataset_test.dart](../../packages/rdf_dart/test/graph_and_dataset_test.dart), [isomorphism_test.dart](../../packages/rdf_dart/test/isomorphism_test.dart), and VM [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart).
*   **Test Coverage Requirement**: `dart test --branch-coverage --coverage-path=coverage/lcov.info` inside `./packages/rdf_dart` achieves `>= 95%` line (`LH / LF >= 0.95`) and branch (`BRH / BRF >= 0.95`) coverage across all `SF:lib/src/...` files.
*   **Stack-Depth & Backtracking DoS Regression**: Depth-`15,000` `TripleTerm` hashing, equality, and formatting completes without `StackOverflowError`, and non-isomorphic 13-regular 16-blank-node isomorphism (`maxBacktrackSteps: 50`) throws `IsomorphismComplexityException` across `vm`, `dart2js`, and `dart2wasm`.
*   **API Documentation Check**: `dart doc --dry-run` inside `./packages/rdf_dart` exits `0`.

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
