# Tree-Shakeable W3C RDF 1.2 Entailment and Reasoning Engine (`package:rdf_dart`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-19

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Companion design [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md) was folded into the `0.4.0` release prior to publication—adding built-in W3C RDF 1.2 `rdf:JSON` support (`RdfDatatype.json` and [json_datatype.dart](../../packages/rdf_dart/lib/src/reasoner/json_datatype.dart), activating all 7 `trs:json-*` W3C RDF 1.2 Semantics tests for 76 active / 1 skipped tests overall), single-pass conclusion literal interning in `RdfReasoner.entails()`, and `RdfReasoner.rdfsFull({datatypes, ...})` (reflected inline below). Subsequent release `0.5.0` ([rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md)) added standalone [canonicalization.dart](../../packages/rdf_dart/lib/canonicalization.dart), internal `crypto: ^3.0.0`, parameterized [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart), and a seventh generated W3C test exclusion in [.pubignore](../../packages/rdf_dart/.pubignore).

The World Wide Web Consortium (W3C) Resource Description Framework (RDF) represents linked information as directed graphs of three-part statements (`subject`, `predicate`, `object`) called **triples**. Across Milestones 0–2 (`0.1.0`–`0.3.0`; see [rdf_dart.md](./rdf_dart.md), [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), and [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md)), `package:rdf_dart` parses, serializes, indexes, and compares RDF 1.1 and 1.2 graphs syntactically: two literals such as `"01"^^xsd:integer` and `"1"^^xsd:integer` are distinct terms, schema declarations such as `ex:author rdfs:subPropertyOf dcterms:creator` or `ex:age rdfs:range xsd:integer` remain inert data triples, and malformed typed values such as `"abc"^^xsd:integer` sit inside a `Graph` without raising semantic contradictions.

W3C [RDF 1.2 Semantics](https://www.w3.org/TR/rdf12-semantics/) (local copy `specs/RDF 1.2 Semantics.html`) and [RDF 1.2 Schema (RDFS)](https://www.w3.org/TR/rdf12-schema/) (local copy `specs/RDF 1.2 Schema.html`) define formal **entailment regimes**—rules governing when a graph is internally consistent (satisfiable) and which additional statements follow logically from asserted statements and datatype definitions:

*   **Simple entailment:** Evaluates structural subgraph matching where **blank nodes** (anonymous local identifiers) act as existential variables—including blank nodes nested inside RDF 1.2 quoted **triple terms** `<<( s p o )>>`.
*   **Datatype (`D`) entailment:** Interprets literals belonging to a configured set `D` of recognized datatypes—such as XML Schema Definition (XSD) types (`xsd:integer`, `xsd:decimal`, `xsd:double`, `xsd:dateTime`) alongside `xsd:string`, `rdf:langString`, and `rdf:dirLangString`—detecting ill-typed lexical strings and equating distinct lexical forms that map to the same value (`"042"^^xsd:integer`, `"42"^^xsd:integer`, and `"42.0"^^xsd:decimal`).
*   **RDF and RDFS entailment:** Adds property typing (`rdf:Property`), container membership (`rdf:_1`, `rdf:_2`, ...), class and property hierarchies (`rdfs:subClassOf`, `rdfs:subPropertyOf`), domain and range typing (`rdfs:domain`, `rdfs:range`), and RDF 1.2 proposition typing (`rdfs:Proposition`, `rdf:reifies`).

This document specifies **Milestone 3** (`package:rdf_dart` `0.4.0`): a standalone, tree-shakeable reasoning library (`package:rdf_dart/reasoner.dart`) targeting data-processing pipelines and conformance verification across the Native Dart Virtual Machine (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`). It exposes an immutable `RdfReasoner` supporting consistency checking with structured conflict diagnostics (`isConsistent`, `checkConsistency`), entailment testing (`entails`), and delta-only legal-RDF materialization (`materialize`, `materializeInto`). Internally, a private append-only columnar fact store (`Int32List`) and value-equivalence layer keep public model types unchanged while supporting a planned follow-up Web Ontology Language 2 RL Profile (OWL 2 RL; local copy `specs/OWL 2 Web Ontology Language Profiles.html`) milestone.

### Impact, Cost, and Timeline

*   **Who Cares and What Difference It Makes (Impact):** RDF ingestion and transformation pipelines running in Dart (for example, batch validation and enrichment jobs on Cloud Run Jobs, CLI validators, and browser/Wasm semantic tools) gain spec-compliant data validation—quarantining malformed literals and incompatible domain/range assertions with exact diagnostic witnesses—and automated RDFS fact enrichment without calling external Java (`Apache Jena` / `RDF4J`) or Python (`OWLRL`) processes.
*   **Risks and Payoffs:** The central risks are: (1) non-termination on RDF 1.2 generalized proposition rule `Grdfs14`, (2) silent pipeline data corruption if `materialize()` returns partial inferences on inconsistent graphs or induces blank-node renaming via `Graph.mergeFrom`, (3) missing legal conclusions if blank-node predicates and literal/triple-term subjects are barred inside intermediate derivations, (4) cross-datatype value-membership gaps in `package:xsd`, and (5) exponential backtracking on pathological blank-node conclusion graphs. Addressing these yields full conformance across all 76 active non-XML W3C RDF 1.1 (`rdf-mt`) and RDF 1.2 (`rdf-semantics`) entailment tests (77 total active entries minus 1 optional `rdf:XMLLiteral` skipped entry, with all 7 `rdf:JSON` entries enabled via [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)) across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`, while cutting internal per-fact memory by ~4–6× relative to boxed Dart collections.
*   **Resource and Bundle Cost:** Zero new external runtime dependencies (retaining workspace `package:iri` in [iri.md](./iri.md) and `package:xsd` in [xsd.md](./xsd.md), with an additive `containsValueKey` method on `XsdDatatype` in `package:xsd` `1.1.0`) and `0 KB` added to compiled JavaScript or Wasm bundles that import `package:rdf_dart/rdf_dart.dart`, `ntriples.dart`, `nquads.dart`, `turtle.dart`, or `trig.dart`. Even within `package:rdf_dart/reasoner.dart`, non-XSD presets (`simple`, `rdf`, `rdfs` without full XSD) avoid referencing `XsdDatatypes.values` so unused XSD codecs remain tree-shakeable.
*   **Timeline and Phased Delivery:** Estimated at **~5–6 engineering days** for a single engineer, split into four buildable phases:
    *   **Phase 1 (~1.5 days):** `package:xsd` `1.1.0` `containsValueKey` support, credential-redacting diagnostic excerpt wrapper, `RdfDatatype` descriptors (`xsd:*`, `rdf:langString`, `rdf:dirLangString`), leaf `reasoner_types.dart`, dual syntactic/value-class term dictionary with `O(1)`-stack `TripleTerm` interning, and the private append-only `Int32List` `FactStore` verified by seeded differential property tests and forced hash-collision tests.
    *   **Phase 2 (~1.5 days):** Vocabulary seeding (`rdf:_n` detection, static RDF/RDFS axioms, non-exportable existential witnesses), per-regime bounded RDF/D/RDFS semi-naive saturation engine, structured `InconsistencyWitness` detection, delta-only `materialize` / `materializeInto` primitives, and saturation unit tests.
    *   **Phase 3 (~1.5 days):** Iterative heap-stack connected-component blank-node subgraph homomorphism solver with minimum-remaining-values ordering and `maxBacktrackSteps` guardrails (`entails`), public `RdfReasoner` presets in `package:rdf_dart/reasoner.dart`, and `dart2js` tree-shaking verification.
    *   **Phase 4 (~1 day):** Shared W3C manifest/codegen utilities and [generate_w3c_semantics_tests.dart](../../packages/rdf_dart/tool/generate_w3c_semantics_tests.dart) (`rdf12/rdf-semantics` and `rdf11/rdf-mt`), cross-runtime CI verification (`vm`, `chrome:dart2js`, `chrome:dart2wasm`), and `0.4.0` package documentation.

## The Problem

Data pipelines and semantic applications built on `package:rdf_dart` `0.3.0` face five concrete gaps when validating or enriching RDF graphs:

1.  **No W3C RDF 1.1 / 1.2 Entailment or RDFS Reasoner in the Dart Ecosystem:**
    `package:rdf_dart` currently performs only syntactic term matching and 1-to-1 blank-node bijection (`package:rdf_dart/isomorphism.dart`), and no third-party `pub.dev` package implements W3C RDF 1.1 or RDF 1.2 Simple, D, RDF, or RDFS entailment, datatype consistency checking, or RDF 1.2 quoted `TripleTerm` semantics (`rdfs:Proposition`, `rdf:reifies`, and transparent literal value equivalence inside `<<( s p o )>>`).
2.  **Pipeline Data-Quality Hazards (Inconsistent Inputs, Blank-Node Severing, and Axiom Noise):**
    *   Under W3C model theory, an inconsistent graph (for example, containing `"not-an-int"^^xsd:integer` under D-entailment, or an entity typed into disjoint `xsd:integer` and `xsd:string` ranges) entails *every* triple (*ex falso quodlibet*), yet forward-chaining rules halt with a finite, partially corrupted set of triples. Silently returning those partial triples from `materialize()` injects corrupt derivations into downstream pipeline stages, while a bare `bool isConsistent(graph)` does not identify which literal or schema chain caused a 100,000-triple batch to fail.
    *   In `package:rdf_dart`, `Graph.mergeFrom(Graph)` implements W3C RDF Graph Merge by renaming every `BlankNode` to a fresh instance, whereas `Graph.addAll(Iterable<Triple>)` preserves `BlankNode` identity. Returning a `Graph` from `materialize()` invites callers to write `source.mergeFrom(delta)`, silently severing inferred triples (`_:b2 rdf:type :Person`) from their blank-node subjects (`_:b1 :name "Alice"`) in `source`.
    *   RDF and RDFS define an infinite family of container membership axioms (`rdf:_1`, `rdf:_2`, ...) plus 50 static meta-vocabulary axioms (expanding to ~120–360+ saturated vocabulary tautologies such as `rdf:type rdf:type rdf:Property` and `rdfs:Resource rdf:type rdfs:Class`). Emitting static axioms unconditionally buries small pipeline deltas in boilerplate noise, yet skipping them internally breaks legitimate domain inferences on `rdf:reifies`, `rdf:first`, and `rdf:Bag`.
3.  **Strict Public RDF Type Safety vs. Intermediate Generalized Completeness and `Grdfs14` Non-Termination:**
    *   `package:rdf_dart` enforces legal RDF syntax at compile time (`Triple.subject` is `RdfSubject` = `IriTerm | BlankNode`; `Triple.predicate` is `IriTerm`). However, as documented in W3C RDF 1.2 Semantics Appendix A, restricting *internal* intermediate derivations to legal RDF syntax misses legal RDF conclusions—for instance, deriving `ex:d rdf:type ex:c` from `ex:a rdfs:subPropertyOf _:b`, `_:b rdfs:domain ex:c`, and `ex:d ex:a ex:e` requires intermediate blank-node predicate fact `(ex:d, _:b, ex:e)`—and forces minting synthetic surrogate blank nodes (`rdfD1` for literal typing and `rdfs14` for triple-term proposition typing) that would pollute `materialize()` output.
    *   Conversely, naively running Appendix A's generalized triple-term rule `Grdfs14` (`p a rdf:Property`, `s a rdfs:Resource`, `o a rdfs:Resource` $\Rightarrow$ `<<(s p o)>> a rdfs:Proposition`) alongside `rdfs:Proposition rdfs:subClassOf rdfs:Resource` synthesizes infinitely nested `TripleTerm`s until out-of-memory failure, and recursive `TripleTerm` unwrapping overflows JavaScript and Wasm call stacks on deep (`10,000+`) chains.
4.  **Datatype Recognition Subtlety and `package:xsd` Cross-Type Value-Membership Gaps:**
    *   W3C `RDF` and `RDFS` regimes always recognize `{xsd:string, rdf:langString, rdf:dirLangString}` (where `xsd:string` rejects non-XML-1.1 characters `U+0000` and `U+FFFE..U+FFFF` allowed syntactically by `Literal.string`) while leaving numeric/calendar XSD types unrecognized unless combined with `D`-entailment—so default RDFS validation accepts `"abc"^^xsd:integer` unless XSD datatypes are added to `D`.
    *   `XsdDatatype` in `package:xsd` is `abstract base` (excluding `rdf:langString`, `rdf:dirLangString`, and future `rdf:JSON`), and `XsdDatatype.isValidValue(Object?)` checks the Dart runtime type (`BigInt` vs. `int` vs. `XsdDecimal`), returning `false` for cross-datatype checks such as whether `"25.0"^^xsd:decimal` belongs to `xsd:byte` or whether `"200"^^xsd:integer` violates `rdfs:range xsd:byte`. Furthermore, RDFS `rdfs:subClassOf` is intensional (`xsd:integer rdfs:subClassOf xsd:decimal` is not entailed by the empty graph, yet `xsd:integer rdfs:subClassOf xsd:string` is inconsistent even on an empty instance graph).
5.  **Subgraph Homomorphism Complexity, Cross-Runtime Integer Limits, and Future OWL 2 RL Memory Scaling:**
    *   Entailment witness matching (`entails(premise, conclusion)`) requires many-to-one blank-node subgraph homomorphism—an NP-complete problem distinct from 1-to-1 graph isomorphism—where `conclusion` blank nodes must remain existentially independent even if `premise` and `conclusion` share `BlankNode` object references in Dart memory.
    *   Storing hundreds of thousands of intermediate generalized triples as boxed Dart records inside nested `LinkedHashMap`/`Set` structures consumes ~250–400 bytes per fact and causes heavy Garbage Collection (GC) tracing—a cost that compounds when OWL 2 RL later adds property chains and equality reasoning—while 64-bit integer bit-packing silently corrupts data under `dart2js`'s 32-bit bitwise operations and $2^{53}-1$ safe-integer limit.

## Goals

*   **Standalone Tree-Shakeable `package:rdf_dart/reasoner.dart` Entry Point (`0.4.0`):** Provide `RdfReasoner` (`simple()`, `d(...)`, `rdf(...)`, `rdfs(...)`, and `rdfsFull(...)` constructors/factories) without modifying `Graph`, `Dataset`, `Triple`, `RdfSubject`, or `package:rdf_dart/rdf_dart.dart`, preserving zero reasoner and zero unused XSD/`rdf:JSON` codec retention in compiled `dart2js` / `dart2wasm` bundles that do not import `reasoner.dart` (or that use minimal presets).
*   **Fail-Fast Pipeline Data Quality and Actionable Diagnostics:**
    *   Expose `bool isConsistent(Graph)` alongside non-throwing `ConsistencyResult checkConsistency(Graph)` returning structured `InconsistencyWitness` records (pinpointing ill-typed literals—including inside unasserted `TripleTerm`s—disjoint datatype memberships, out-of-range literal values, or incompatible datatype `rdfs:subClassOf` chains).
    *   Return `Set<Triple>` (`inferred \ source`, preserving exact input `Literal` lexical forms and identical `BlankNode` heap instances) from `materialize(Graph)` and provide `int materializeInto(Graph source, Graph target)`—throwing `InconsistentGraphException` (carrying `ConsistencyResult`) whenever `source` is inconsistent without partially mutating `target`, and defaulting `emitAxiomaticTriples` to `false` while always applying RDF/RDFS axiomatic triples internally during rule saturation.
*   **Complete W3C Simple, D, RDF, and RDFS Entailment (Including RDF 1.2 `TripleTerm`s):**
    *   Support `bool entails(Graph premise, Graph conclusion)` across all four regimes: validating `premise` consistency before rejecting ill-typed `conclusion` literals, standardizing `conclusion` blank nodes apart from `premise`, seeding arbitrary-precision `rdf:_n` container axioms alongside resource typing (`rdfs4`) and non-empty datatype/proposition witnesses (`rdfD1a`, `rdfs14a`), bounding `Grdfs14` strictly to occurring `TripleTerm`s, and solving many-to-one blank-node subgraph homomorphism across connected blank-node components.
    *   Wrap all 39 `package:xsd` datatypes plus `rdf:langString`, `rdf:dirLangString`, and `rdf:JSON` ([rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)) behind an extensible `RdfDatatype` descriptor supporting exact cross-datatype value-space membership and separating extensional `rdf:type` propagation from intensional `rdfs:subClassOf` validation; reject unsupported datatype IRIs passed to `byIri` with `ArgumentError` / `UnsupportedError`.
*   **Compact Cross-Runtime Internal Engine With Bounded Quotas and OWL 2 RL Readiness:**
    *   Encapsulate intermediate generalized `(int s, int p, int o)` facts inside a package-internal append-only `Int32List` `FactStore` (~48–90 bytes/fact, 30-bit JS-safe hashing with exact column-equality chain checks, and zero-allocation `[deltaStart, deltaEnd)` semi-naive slices) backed by seeded differential property tests and forced hash-collision tests against `Set<(int, int, int)>` on `vm` and `dart2js`.
    *   Maintain `O(1)` Dart call-stack usage on `10,000+`-deep nested `TripleTerm`s and deep blank-node homomorphism chains, enforce configurable `maxDerivedTuples` and `maxBacktrackSteps` quotas throwing `ReasonerComplexityException`, and structure dual syntactic `termId` / semantic `valueClassId` tables plus a contradiction sink so a follow-up OWL 2 RL profile can layer onto the same internal engine.
*   **W3C Conformance and Regression Verification:** Pass **all 76 in-scope active W3C entailment tests** across `specs/rdf-tests-main/rdf/rdf12/rdf-semantics/manifest.ttl` (all 29 active entries, including 7 `rdf:JSON` entries per [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)) and `specs/rdf-tests-main/rdf/rdf11/rdf-mt/manifest.ttl` (47 of 48 active entries, with 1 `rdf:XMLLiteral` entry marked `skip`) identically on `vm`, `chrome:dart2js`, and `chrome:dart2wasm`, with `>= 95%` line and branch coverage on reasoner modules and zero analyzer or `dart doc --dry-run` warnings.

## Non-Goals

*   **User-Defined Custom Rules, Datalog Parsers, or SPARQL Query Evaluation:** Only built-in W3C specification profiles are supported; custom rule languages, general join planners, and SPARQL 1.2 query execution are out of scope.
*   **Dataset-Level or Named-Graph Entailment:** W3C RDF 1.2 Semantics defines entailment on individual `Graph`s; callers working with a `Dataset` iterate over or union graphs externally before invoking `RdfReasoner`.
*   **Public Generalized RDF Model Types:** `RdfTerm`, `RdfSubject`, `Triple`, `Quad`, `Graph`, and `Dataset` remain strictly legal W3C RDF 1.2; generalized `(s, p, o)` tuples exist solely inside private reasoner storage and are never exposed publicly or emitted by `materialize()`.
*   **`rdf:XMLLiteral` and `rdf:HTML` Datatype Value Codecs:** Structural DOM value equality for `rdf:XMLLiteral` and `rdf:HTML` remains deferred (`RdfDatatype.byIri` throws `UnsupportedError`, and the single RDF 1.1 `rdf:XMLLiteral` W3C semantics entry is generated as an explicit `skip` test; `rdf:JSON` is specified in companion design [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)).
*   **OWL 2 RL Rules and `owl:*` Vocabulary Execution in `0.4.0`:** OWL 2 RL rule tables (`owl:sameAs`, `LIST[h, e1, ..., en]`, property chains, class axioms) are deferred to the next milestone, with `0.4.0` providing only the shared internal fact-store, value-equivalence, and contradiction-sink foundation.
*   **General Co-NP Disjunctive Case-Splitting Over Arbitrary Finite Datatypes:** Combinatorial SAT/case-splitting across finite integer/binary value spaces (for example, enumerating all 256 `xsd:byte` or 65,536 `xsd:short` values across unconstrained properties) beyond deterministic D/RDFS entailment rules is out of scope.

## Open Questions

*   None.

## Critical User Journeys (CUJs)

### CUJ 1: Enriching a Valid RDF Data-Pipeline Batch via Delta Materialization Without Blank-Node Corruption or Axiom Noise

*   **Given**: A Cloud Run Job pipeline batch loads a Turtle `Graph` containing schema statements (`:author rdfs:subPropertyOf _:contributor`, `_:contributor rdfs:domain :Agent`, `:PublishedWork rdfs:subClassOf :CreativeWork`, `:age rdfs:range xsd:integer`) and instance data (`_:person1 :author :book1 ; :age "042"^^xsd:integer . :book1 a :PublishedWork . :rel1 rdf:reifies <<( _:person1 :author :book1 )>> .`), and constructs `final reasoner = RdfReasoner.rdfsFull()`.
*   **When**: The pipeline calls `final delta = reasoner.materialize(graph)` (with default `emitAxiomaticTriples: false`) and adds the inferred triples to `graph` via `graph.addAll(delta)` (or calls `reasoner.materializeInto(graph, graph)`).
*   **Then**:
    *   `delta` contains newly inferred legal RDF triples—including `(_:person1, rdf:type, :Agent)` (derived through the internal blank-node super-property `_:contributor`), `(:book1, rdf:type, :CreativeWork)`, and `(:rel1, rdf:type, rdfs:Resource)`—while generalized `TripleTerm`-subject derivations such as `(<<( _:person1 :author :book1 )>>, rdf:type, rdfs:Proposition)` participate internally during saturation and are excluded from `delta`. Emitted triples preserve the exact `BlankNode` reference `_:person1` and lexical literal `"042"^^xsd:integer`.
    *   Empty-graph RDF/RDFS vocabulary tautologies (~120–360+ `rdf:*`/`rdfs:*` triples) are absent from `delta` unless `emitAxiomaticTriples: true` is configured, and `graph.addAll(delta)` attaches `(_:person1, rdf:type, :Agent)` directly to the existing `_:person1` node without freshening blank nodes.

### CUJ 2: Quarantining and Triaging Inconsistent Pipeline Batches With Structured Inconsistency Witnesses

*   **Given**: Two untrusted pipeline input graphs are evaluated under `RdfReasoner.rdfsFull()`: `graphA` contains an unasserted quoted triple term with an ill-typed integer `:s :p <<( :x :age "forty"^^xsd:integer )>> .`, and `graphB` contains `:score rdfs:range xsd:byte . :item1 :score "200"^^xsd:integer .` (or schema clash `xsd:integer rdfs:subClassOf xsd:string .` with zero instances).
*   **When**: The pipeline calls `reasoner.materialize(graphA)` in an exception-guarded stage, and calls `final report = reasoner.checkConsistency(graphB)` in a quarantine-triage stage.
*   **Then**:
    *   `reasoner.materialize(graphA)` throws `InconsistentGraphException` rather than emitting partial triples, with `exception.result.witnesses` identifying the ill-typed literal `"forty"^^xsd:integer` and its enclosing triple `:s :p <<( :x :age "forty"^^xsd:integer )>>`.
    *   `report.isConsistent` is `false` for `graphB`, and `report.witnesses` pinpoints `"200"^^xsd:integer` violating the value space of `xsd:byte` (or the incompatible `xsd:integer rdfs:subClassOf xsd:string` chain), formatted with bounded length, escaped control/`Bidi_Control` characters, and masked `//***@` authority credentials for operational logs.

### CUJ 3: Checking W3C RDF 1.2 Entailment Across `TripleTerm` Value Equivalence, Existential Blank Nodes, and Complexity Caps

*   **Given**:
    1.  Premise `P1` (`:a1 :p1 <<( :a :b "042"^^xsd:integer )>> .`) and conclusion `C1` (`:a1 :p1 <<( :a :b "42"^^xsd:integer )>> .`) under `RdfReasoner.d({RdfDatatype.xsd(XsdDatatypes.integer)})`, plus conclusion `C2` (`:a1 :p1 _:pp . _:pp rdf:type rdfs:Proposition .`) under `RdfReasoner.rdfs()`.
    2.  An empty premise `Graph()` and conclusion `C3` (`rdf:_1 rdfs:subPropertyOf rdfs:member . _:x rdf:type rdfs:Proposition .`) under `RdfReasoner.rdfs()`.
    3.  A cyclic dense blank-node conclusion pattern exceeding `maxBacktrackSteps: 5000`.
*   **When**: The caller runs `reasoner.entails(premise, conclusion)`.
*   **Then**:
    *   `P1` entails `C1` under Simple D-entailment via transparent value-class interning inside `TripleTerm`s, and `P1` entails `C2` under RDFS by mapping `_:pp` to the occurring `TripleTerm` typed via bounded `Grdfs14`.
    *   `Graph()` RDFS-entails `C3` via the `rdf:_1` container fallback and the non-exportable `rdfs14a` proposition witness (`_:x rdf:type rdfs:Proposition`) without minting blank nodes in `materialize(Graph())`.
    *   The pathological blank-node search halts deterministically at `5,000` steps with `ReasonerComplexityException` across `vm`, `dart2js`, and `dart2wasm` without freezing the event loop.

### CUJ 4: Running Hermetic W3C RDF 1.1 and 1.2 Semantics Suites and Verifying Web Tree-Shaking

*   **Given**: Offline generator [generate_w3c_semantics_tests.dart](../../packages/rdf_dart/tool/generate_w3c_semantics_tests.dart) (sharing manifest and codegen helpers in [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart)) traverses `mf:entries` in `specs/rdf-tests-main/rdf/rdf12/rdf-semantics/manifest.ttl` (29 entries) and `specs/rdf-tests-main/rdf/rdf11/rdf-mt/manifest.ttl` (48 entries) using `package:rdf_dart/turtle.dart`, and Continuous Integration (CI) compiles and tests across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **When**: CI executes `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` including [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart).
*   **Then**: All 76 in-scope W3C entailment and consistency tests pass identically on all three runtimes (1 optional `rdf:XMLLiteral` entry reported as `skip` with zero silent drops), `FactStore` passes seeded differential and forced-collision tests against `Set<(int, int, int)>` on `vm` and `dart2js`, and `dart2js -O1` compilation of `rdf_dart.dart`, `ntriples.dart`, and `turtle.dart` retains zero `RdfReasoner` or `XsdFloatDatatype` symbols.

## Technical Plan (Architecture)

### 1. Entry Points, Cross-Package `package:xsd` Extension, and Acyclic Module Dependency Graph

1.  **`packages/xsd` (`version: 1.1.0`):**
    Adds one additive method `bool containsValueKey(XsdValueKey key)` on `XsdDatatype<T>` in [datatype.dart](../../packages/xsd/lib/src/datatype.dart) backed by [value_key.dart](../../packages/xsd/lib/src/value_key.dart). `containsValueKey` returns `false` when `primitiveSpace != key.primitiveSpace`, evaluates intra-space facets directly for all 39 built-in XSD datatypes (integer interval bounds, string subtype grammars, `yearMonthDuration`/`dayTimeDuration` zero components, and `dateTimeStamp` timezone presence), and provides a safe fallback for custom external `XsdDatatype<T>` subclasses.
2.  **`packages/rdf_dart` (`version: 0.4.0`, `xsd: ^1.1.0`):**
    Adds a seventh isolated public barrel [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart) (`package:rdf_dart/reasoner.dart`) while leaving [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart), [graph.dart](../../packages/rdf_dart/lib/src/graph.dart), [dataset.dart](../../packages/rdf_dart/lib/src/dataset.dart), [isomorphism.dart](../../packages/rdf_dart/lib/isomorphism.dart), and all four codec barrels ([ntriples.dart](../../packages/rdf_dart/lib/ntriples.dart), [nquads.dart](../../packages/rdf_dart/lib/nquads.dart), [turtle.dart](../../packages/rdf_dart/lib/turtle.dart), [trig.dart](../../packages/rdf_dart/lib/trig.dart)) untouched:
    *   **Shared `Dataset`-Free 30-Bit Hash Leaf ([hash30.dart](../../packages/rdf_dart/lib/src/hash30.dart)):** Extracts pure `mix30` and `hashString30` functions out of [signature.dart](../../packages/rdf_dart/lib/src/isomorphism/signature.dart) (part of `src/isomorphism/` alongside [solver.dart](../../packages/rdf_dart/lib/src/isomorphism/solver.dart), which imports `dataset.dart`) so both `src/isomorphism/` and `src/reasoner/` share identical 30-bit JS-safe hashing without coupling [fact_store.dart](../../packages/rdf_dart/lib/src/reasoner/fact_store.dart) or [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart) to `Quad`, `Dataset`, or `isomorphism/`.
    *   **Leaf Reasoner Types ([reasoner_types.dart](../../packages/rdf_dart/lib/src/reasoner/reasoner_types.dart)):** Places `EntailmentRegime`, `ConsistencyResult`, `InconsistencyWitness` subclasses, `InconsistentGraphException`, and `ReasonerComplexityException` in a leaf module below [fact_store.dart](../../packages/rdf_dart/lib/src/reasoner/fact_store.dart), [saturation.dart](../../packages/rdf_dart/lib/src/reasoner/saturation.dart), [homomorphism.dart](../../packages/rdf_dart/lib/src/reasoner/homomorphism.dart), and [reasoner.dart](../../packages/rdf_dart/lib/src/reasoner/reasoner.dart) so internal dependencies remain strictly acyclic.
    *   **`dartdoc` Cross-Barrel Hygiene:** Because [dartdoc_options.yaml](../../packages/rdf_dart/dartdoc_options.yaml) treats `unresolved-doc-reference` and `orphaned-file` as errors, doc comments in `lib/reasoner.dart` and `lib/src/reasoner/` reference symbols from `isomorphism.dart` or codec barrels using backtick code spans rather than `[...]` links.

```mermaid
flowchart TD
    subgraph PublicBarrels["Public Entry Points (packages/rdf_dart/lib/)"]
        CoreBarrel["lib/rdf_dart.dart (Core Model, Vocab, Graph, Dataset)"]
        ReasonerBarrel["lib/reasoner.dart (RdfReasoner, RdfDatatype, Witnesses, Exceptions)"]
        IsoBarrel["lib/isomorphism.dart (Blank-Node Isomorphism)"]
    end

    subgraph ReasonerInternals["Reasoner Internals (packages/rdf_dart/lib/src/reasoner/)"]
        ReasonerApi["reasoner.dart (RdfReasoner)"]
        SaturationMod["saturation.dart (Axiom Seeding, Appears-In Pass, RDFS+D Loop)"]
        HomomorphismMod["homomorphism.dart (DSU Components, Heap-Stack MRV Solver)"]
        TermDictMod["term_dict.dart (Syntactic termId & Semantic valueClassId)"]
        FactStoreMod["fact_store.dart (Append-Only Int32List Columns & Bucket Chains)"]
        ReasonerTypesMod["reasoner_types.dart (Regimes, Witnesses, Results, Exceptions)"]
        DatatypeMod["datatype_descriptor.dart (RdfDatatype, langString, json, XSD Adapter)"]
        JsonMod["json_datatype.dart (RFC 7493 I-JSON Parser & JsonValueKey)"]
    end

    subgraph SharedCore["Core Internals & Workspace Packages"]
        IsoEngine["src/isomorphism/ (signature.dart, solver.dart)"]
        GraphMod["src/graph.dart (Graph)"]
        ModelVocabMod["src/model.dart + src/vocab/ + src/diagnostics.dart"]
        Hash30Mod["src/hash30.dart (mix30, hashString30)"]
        XsdPkg["package:xsd (XsdDatatype, XsdValueKey, containsValueKey)"]
    end

    ReasonerBarrel --> ReasonerApi
    ReasonerBarrel --> ReasonerTypesMod
    ReasonerBarrel --> DatatypeMod
    CoreBarrel --> GraphMod
    CoreBarrel --> ModelVocabMod
    IsoBarrel --> IsoEngine
    IsoEngine --> Hash30Mod

    ReasonerApi --> SaturationMod
    ReasonerApi --> HomomorphismMod
    ReasonerApi --> ReasonerTypesMod
    ReasonerApi --> DatatypeMod
    ReasonerApi --> GraphMod
    ReasonerApi --> ModelVocabMod

    SaturationMod --> TermDictMod
    SaturationMod --> FactStoreMod
    SaturationMod --> ReasonerTypesMod
    SaturationMod --> DatatypeMod
    SaturationMod --> ModelVocabMod

    HomomorphismMod --> TermDictMod
    HomomorphismMod --> FactStoreMod
    HomomorphismMod --> ReasonerTypesMod
    HomomorphismMod --> GraphMod
    HomomorphismMod --> ModelVocabMod

    TermDictMod --> DatatypeMod
    TermDictMod --> ModelVocabMod
    TermDictMod --> Hash30Mod

    FactStoreMod --> ReasonerTypesMod
    FactStoreMod --> Hash30Mod

    ReasonerTypesMod --> DatatypeMod
    ReasonerTypesMod --> ModelVocabMod

    DatatypeMod --> JsonMod
    DatatypeMod --> ModelVocabMod
    DatatypeMod --> XsdPkg

    JsonMod --> ModelVocabMod
    JsonMod --> Hash30Mod
    JsonMod --> XsdPkg
```

### 2. Public Reasoner, Datatype Descriptor, and Diagnostic Signatures

The public surface in `package:rdf_dart/reasoner.dart` centers on an immutable `RdfReasoner` paired with a `sealed` `RdfDatatype` descriptor (implementing value equality by `iri`) and structured inconsistency witness types:

```dart
// lib/reasoner.dart
library;

export 'src/reasoner/datatype_descriptor.dart' show RdfDatatype;
export 'src/reasoner/reasoner.dart' show RdfReasoner;
export 'src/reasoner/reasoner_types.dart'
    show
        ConsistencyResult,
        DisjointDatatypeClashWitness,
        EntailmentRegime,
        IllTypedLiteralWitness,
        IncompatibleDatatypeSubClassWitness,
        InconsistencyWitness,
        InconsistentGraphException,
        OutOfRangeLiteralWitness,
        ReasonerComplexityException;
```

```dart
// Illustrative public API surface (lib/src/reasoner/)
enum EntailmentRegime { simple, d, rdf, rdfs }

sealed class RdfDatatype {
  String get iri;

  /// Wraps a built-in XSD 1.1 datatype from `package:xsd`.
  const factory RdfDatatype.xsd(XsdDatatype<Object> datatype);

  /// Built-in W3C `rdf:langString` descriptor.
  static const RdfDatatype langString;

  /// Built-in W3C RDF 1.2 `rdf:dirLangString` descriptor.
  static const RdfDatatype dirLangString;

  /// Built-in W3C RDF 1.2 `rdf:JSON` descriptor (see rdf_dart_json_datatype.md).
  static const RdfDatatype json;

  /// Resolves a recognized datatype by IRI (`xsd:*`, `rdf:langString`,
  /// `rdf:dirLangString`, or `rdf:JSON`).
  ///
  /// Throws [UnsupportedError] for optional DOM RDF datatypes
  /// (`rdf:XMLLiteral`, `rdf:HTML`) and [ArgumentError] for unknown IRIs.
  /// Note: references `XsdDatatypes.byIri` (`XsdDatatypes.values`) and `json`.
  static RdfDatatype byIri(String iri);

  @override
  bool operator ==(Object other);

  @override
  int get hashCode;

  @override
  String toString();
}

sealed class InconsistencyWitness {
  const InconsistencyWitness();
  String get message;
}

final class IllTypedLiteralWitness extends InconsistencyWitness {
  final Literal literal;
  final RdfDatatype datatype;
  final Triple enclosingTriple;
  const IllTypedLiteralWitness(this.literal, this.datatype, this.enclosingTriple);
}

final class DisjointDatatypeClashWitness extends InconsistencyWitness {
  final RdfTerm term;
  final RdfDatatype firstDatatype;
  final RdfDatatype secondDatatype;
  const DisjointDatatypeClashWitness(
    this.term,
    this.firstDatatype,
    this.secondDatatype,
  );
}

final class OutOfRangeLiteralWitness extends InconsistencyWitness {
  final Literal literal;
  final RdfDatatype requiredDatatype;
  const OutOfRangeLiteralWitness(this.literal, this.requiredDatatype);
}

final class IncompatibleDatatypeSubClassWitness extends InconsistencyWitness {
  final RdfDatatype subDatatype;
  final RdfDatatype superDatatype;
  const IncompatibleDatatypeSubClassWitness(this.subDatatype, this.superDatatype);
}

final class ConsistencyResult {
  final bool isConsistent;
  final List<InconsistencyWitness> witnesses;
  const ConsistencyResult.consistent() : isConsistent = true, witnesses = const [];
  ConsistencyResult.inconsistent(Iterable<InconsistencyWitness> witnesses);
}

final class InconsistentGraphException implements Exception {
  final ConsistencyResult result;
  const InconsistentGraphException(this.result);
}

final class ReasonerComplexityException implements Exception {
  /// Breached quota identifier (`'maxDerivedTuples'` or `'maxBacktrackSteps'`).
  final String limitName;
  final int maxAllowed;
  final int observed;
  const ReasonerComplexityException(this.limitName, this.maxAllowed, this.observed);
}

final class RdfReasoner {
  final EntailmentRegime regime;
  final Set<RdfDatatype> recognizedDatatypes;
  final bool emitAxiomaticTriples;
  final int maxDerivedTuples;
  final int maxBacktrackSteps;

  /// W3C Simple entailment (`D = {}`).
  const RdfReasoner.simple({this.maxBacktrackSteps = 100000})
    : assert(maxBacktrackSteps >= 0),
      regime = EntailmentRegime.simple,
      recognizedDatatypes = const <RdfDatatype>{},
      emitAxiomaticTriples = false,
      maxDerivedTuples = 1000000;

  /// W3C Simple D-entailment over exact [datatypes] (without auto-adding
  /// `xsd:string`, `rdf:langString`, or `rdf:dirLangString`, and without
  /// `rdf:type` vocabulary rules).
  RdfReasoner.d(
    Iterable<RdfDatatype> datatypes, {
    this.maxBacktrackSteps = 100000,
  });

  /// W3C RDF entailment recognizing `{xsd:string, rdf:langString,
  /// rdf:dirLangString} ∪ datatypes` (tree-shakes unused XSD codecs).
  RdfReasoner.rdf({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    this.emitAxiomaticTriples = false,
    this.maxDerivedTuples = 1000000,
    this.maxBacktrackSteps = 100000,
  });

  /// Strict W3C RDFS entailment recognizing `{xsd:string, rdf:langString,
  /// rdf:dirLangString} ∪ datatypes` (tree-shakes unused XSD codecs).
  RdfReasoner.rdfs({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    this.emitAxiomaticTriples = false,
    this.maxDerivedTuples = 1000000,
    this.maxBacktrackSteps = 100000,
  });

  /// Full built-in RDFS + datatype preset recognizing all 42 built-in
  /// datatypes (all 39 `XsdDatatypes.values`, `rdf:langString`,
  /// `rdf:dirLangString`, and `rdf:JSON`) unioned with optional [datatypes].
  factory RdfReasoner.rdfsFull({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    bool emitAxiomaticTriples = false,
    int maxDerivedTuples = 1000000,
    int maxBacktrackSteps = 100000,
  });

  bool isConsistent(Graph graph);
  ConsistencyResult checkConsistency(Graph graph);
  bool entails(Graph premise, Graph conclusion);

  /// Computes newly inferred legal RDF triples (`inferred \ graph`), preserving
  /// input `BlankNode` object identity and literal lexical forms.
  ///
  /// Throws [InconsistentGraphException] if [graph] is inconsistent under this
  /// reasoner's regime and datatype map, or [ReasonerComplexityException] if
  /// internal derivations exceed [maxDerivedTuples].
  Set<Triple> materialize(Graph graph);

  /// Inserts `materialize(source)` directly into [target] (supporting
  /// `identical(source, target)` and leaving [target] unmodified on any
  /// exception) and returns the number of newly added triples in [target].
  int materializeInto(Graph source, Graph target);
}
```

Keeping `RdfDatatype` `sealed` inside `package:rdf_dart` ensures exhaustive internal dispatch over built-in XSD and language-string descriptors today while allowing a future `rdf:JSON` descriptor to be added without changing any `RdfReasoner` constructor signature. `RdfReasoner.recognizedDatatypes` and `ConsistencyResult.witnesses` are wrapped in unmodifiable `Set` and `List` views.

### 3. Dual Syntactic/Value Term Dictionary and Encapsulated Columnar `FactStore`

1.  **Dual Term and Value-Class Dictionary (`term_dict.dart`):**
    *   **Syntactic `termId` (`0 .. T - 1`):** Every distinct `IriTerm`, `BlankNode`, `Literal`, and `TripleTerm` is interned once. `TripleTerm`s are interned bottom-up using an explicit heap stack (`O(1)` Dart call-stack frames on `10,000+`-deep chains) as structural integer triples `(int sTermId, int pTermId, int oTermId)` rather than opaque recursive AST objects. Non-exportable existential witness IDs (`rdfD1a` and `rdfs14a`) are allocated without minting `BlankNode()` instances and map diagnostically to their witnessed class `IriTerm` (`d.iriTerm` or `Rdfs.proposition`).
    *   **Semantic `valueClassId` (`0 .. V - 1`):**
        *   For an `IriTerm`, `BlankNode`, ill-typed literal, or literal whose datatype is *not* in `D`, `valueClassId` maps 1-to-1 to its syntactic identity (with ASCII case-folded language tags already handled by `Literal.==` when `rdf:langString` / `rdf:dirLangString` is recognized).
        *   For a well-typed `Literal` whose datatype `d` is in `D`, `d` decodes its semantic value key (`XsdValueKey` for XSD types, or `(lexicalForm, language, baseDirection)` reusing `LanguageTag`'s case-insensitive equality for language strings). Distinct syntactic literals sharing the same value key (`"042"^^xsd:integer`, `"42"^^xsd:integer`, `"42.0"^^xsd:decimal`) share a single `valueClassId` while keeping their distinct `termId`s.
        *   For a `TripleTerm(s, p, o)`, its `valueClassId` is interned structurally from `(valueClass(s), valueClass(p), valueClass(o))`—so `<<(:a :b "042"^^xsd:integer)>>` and `<<(:a :b "42"^^xsd:integer)>>` receive the same `valueClassId` in `O(1)` (`trs:opaque-literal`), while `materialize()` still decodes original lexical forms via `termId`.
    *   **Direct `valueClassId` Saturation vs. Syntactic `materialize()` Fidelity:** `isConsistent`, `checkConsistency`, and `entails` never emit RDF triples, so they saturate directly over canonical `valueClassId`s in a single `FactStore` (unifying equivalent literals and `TripleTerm`s across all predicates with zero projection copy). Only `materialize` and `materializeInto` saturate over syntactic `termId`s (propagating subject-position derivations across sibling `termId`s sharing `val(s)` and keying `ContradictionSink` by `valueClassId`).
    *   **OWL 2 RL Equivalence Seam:** Separating `termId` from `valueClassId` allows OWL 2 RL to back `valueClassId` with an `Int32List` Union-Find over `owl:sameAs` equivalence classes (supporting both canonical-representative compaction and optional full expansion) without altering how rules or `entails()` resolve canonical IDs.
2.  **Append-Only Columnar `FactStore` (`fact_store.dart`):**
    *   Stores generalized `(int s, int p, int o)` tuples sequentially in three parallel `Int32List` columns (`_sCol`, `_pCol`, `_oCol`, doubling capacity on growth via `setRange`) and enforces `maxDerivedTuples` (`ReasonerComplexityException('maxDerivedTuples', ...)`) at insertion time for all tuples added after asserted/static seeding.
    *   **30-Bit Flat Array-Chained Deduplication and Indexing:** Shares one internal power-of-two `Int32List` `_IntBucketTable` helper across `(s, p, o)` deduplication (`mix30(s, mix30(p, o))`), `(p, s) -> o` lookups (`mix30(p, s)`), `(p, o) -> s` lookups (`mix30(p, o)`), and predicate chains (`_pTable`, `mix30(0x27d4eb2f, p)`). Every chain walk verifies exact column equality (`_pCol[row] == p && _sCol[row] == s` or `_oCol[row] == o`) so 30-bit hash collisions never cross-wire unrelated terms, keeping per-fact memory at ~48–90 bytes (~4–6× smaller than boxed maps/sets, with ~10 typed-data heap objects total).
    *   **Zero-Allocation Semi-Naive Deltas:** Because facts are strictly monotonic (never deleted individually), round $k$ of semi-naive evaluation reads rows `[deltaStart .. deltaEnd)` and appends newly derived facts at `[deltaEnd .. newEnd)`.
    *   **Differential and Collision Verification:** `FactStore` is verified against a reference `Set<(int, int, int)>` across seeded random insertions, duplicate checks, resizes, index scans, and forced 30-bit hash collisions on `vm` and `dart2js`.

### 4. Vocabulary Seeding, Bounded Semi-Naive Saturation, and Contradiction Detection

1.  **Axiomatic Triples and Arbitrary-Precision `rdf:_n` Seeding:**
    *   Container membership IRIs (`http://www.w3.org/1999/02/22-rdf-syntax-ns#_[1-9][0-9]*`) are matched lexically in [iris.dart](../../packages/rdf_dart/lib/src/vocab/iris.dart) without `int.parse`—rejecting `rdf:_0` and `rdf:_01` while handling indices exceeding $2^{53}-1$ identically on JavaScript and VM.
    *   `rdf` seeds the 9 normative §8 RDF axiomatic triples plus `rdf:_n rdf:type rdf:Property` for occurring `rdf:_n` IRIs, non-exportable per-datatype witness rows `(_:w_d, rdf:type, d)` (`rdfD1a`) for each `d ∈ D`, and canonical non-exportable intersection witnesses via `store.addSeed` for overlapping non-subset datatype families (`-1`, `0`, `1` across `XsdPrimitiveSpace.decimal` datatypes and zero duration `PT0S` across `XsdPrimitiveSpace.duration` datatypes whenever `>= 2` descriptors of that family appear in `D`, decoded dynamically via `recognizedDatatypes` so unused codecs still tree-shake). Each synthetic intersection witness records all of its seeded datatypes in `ContradictionSink` so `IncompatibleDatatypeSubClassWitness` suppresses cascading synthetic clashes cleanly.
    *   `rdfs` adds the 41 normative §9 RDFS axiomatic triples (excluding the informative §9 legacy `rdf:XMLLiteral`/`rdf:HTML` rows), `(d.iriTerm, rdf:type, rdfs:Datatype)` for each `d ∈ D` (`rdfs1`), container RDFS axioms (`rdf:_n a rdfs:ContainerMembershipProperty`, `domain`, `range` — falling back to `rdf:_1` whenever no `rdf:_n` occurs so `rdfs:ContainerMembershipProperty` is non-empty across all `rdfs` entry points), and the non-exportable proposition witness `(_:w_prop, rdf:type, rdfs:Proposition)` (`rdfs14a`).
2.  **Premise "Appears-In" Pre-Pass and Bounded `Grdfs14`:**
    Before fixpoint iteration, one iterative heap-stack pass walks every asserted triple and nested `TripleTerm` appearing in the premise graph (`G` or `S`):
    *   **Datatype Lexical Validation & `GrdfD1`:** Every occurring `Literal` in the premise whose datatype `d` is in `D` is checked via `d.tryDecodeValueKey(literal)` (including `XsdDatatypes.string.isValidLexical`, which rejects `U+0000` and `U+FFFE..U+FFFF` whenever `xsd:string ∈ D`). If `null`, an `IllTypedLiteralWitness` (with enclosing `Triple`) is pushed to `ContradictionSink`. Under `rdf` and `rdfs`, well-typed literals assert `(litId, rdf:type, d2)` for `d` and every `d2 ∈ D` where `d2.containsValueKey(valueKey)`.
    *   **`rdfD2`, `rdfs4`, and Bounded `Grdfs14`:** Under `rdf` and `rdfs`, every predicate `p` of an appearing premise triple or `TripleTerm` asserts `(p, rdf:type, rdf:Property)` (`rdfD2`). Under `rdfs`, every appearing premise subject, predicate, and object asserts `(x, rdf:type, rdfs:Resource)` (`rdfs4a`/`rdfs4b`), and every appearing premise `TripleTerm` asserts `(ttId, rdf:type, rdfs:Proposition)` (`Grdfs14`). `Grdfs14` never synthesizes new `TripleTerm` IDs outside occurring terms, guaranteeing polynomial termination.
3.  **Per-Regime Semi-Naive Fixpoint Loop and Contradiction Rules:**
    *   **`simple` and `d`:** No forward rules run after premise lexical validation and value-class interning (`isConsistent` returns `witnesses.isEmpty`; `materialize` returns `{}` if consistent or throws `InconsistentGraphException`).
    *   **`rdf`:** Runs extensional `rdf:type` subset propagation—whenever `(x, rdf:type, d1)` holds for `d1 ∈ D`, derives `(x, rdf:type, d2)` for every `d2 ∈ D` where `d1.isValueSpaceSubsetOf(d2)`—and evaluates `OutOfRangeLiteralWitness` and `DisjointDatatypeClashWitness` without running `rdfs1`–`rdfs13`, `Grdfs14`, `rdfs14a`, or `IncompatibleDatatypeSubClassWitness`.
    *   **`rdfs`:** Processes semi-naive `[deltaStart .. deltaEnd)` slices over non-quoted tuples applying `rdfs2` (`domain`), `rdfs3` (`range`), `rdfs5` (`subPropertyOf` transitivity), `rdfs6` (`p a rdf:Property => p subPropertyOf p`), `rdfs7` (`x a y` + `a subPropertyOf b => x b y`, including blank-node `b`), `rdfs8` (`c a rdfs:Class => c subClassOf rdfs:Resource`), `rdfs9` (`x subClassOf y` + `z a x => z a y`), `rdfs10` (`c a rdfs:Class => c subClassOf c`), `rdfs11` (`subClassOf` transitivity), `rdfs12` (`ContainerMembershipProperty => subPropertyOf rdfs:member`), and `rdfs13` (`Datatype => subClassOf rdfs:Literal`), alongside extensional `rdf:type` subset propagation (never asserting `(d1, rdfs:subClassOf, d2)` from `isValueSpaceSubsetOf`, preserving `horst-01-subClassOf-intensional`).
    *   **`ContradictionSink` Witnesses, Precedence, and Deduplication (Keyed by `valueClassId`):**
        1.  **Incompatible Datatype `subClassOf` (`rdfs` only; `datatypes-intensional`):** `(d1, rdfs:subClassOf, d2)` derived for `d1, d2 ∈ D` where `!d1.isValueSpaceSubsetOf(d2)` $\rightarrow$ `IncompatibleDatatypeSubClassWitness` (suppressing redundant `DisjointDatatypeClashWitness` reports on synthetic `rdfD1a` and canonical intersection witnesses whenever any seeded datatype of that witness is a value-space subset of `d1`).
        2.  **Out-of-Range Known Value (`rdf` and `rdfs`):** A known literal of declared datatype `d0 ∈ D` with value key `vk` acquires `(x, rdf:type, d)` (`d ∈ D`) where `!d0.isValueSpaceDisjointWith(d)` and `!d.containsValueKey(vk)` $\rightarrow$ `OutOfRangeLiteralWitness` (deduplicated per `(valueClassId, d)`).
        3.  **Disjoint Datatype Clash (`rdf` and `rdfs`; `datatypes-range-clash`, `rdfs-entailment-test002`):** Any value class acquiring `(x, rdf:type, d1)` and `(x, rdf:type, d2)` (`d1, d2 ∈ D`) where `d1.isValueSpaceDisjointWith(d2)` (treating `rdf:langString`, `rdf:dirLangString`, and all 17 `XsdPrimitiveSpace`s as mutually disjoint, with `XsdPrimitiveSpace.string` and `XsdPrimitiveSpace.double` non-disjoint subsets of `rdf:JSON` per [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md); by Helly's theorem in 1D over $\mathbb{Z}$, pairwise disjointness also catches every empty intersection of XSD integer intervals) $\rightarrow$ `DisjointDatatypeClashWitness` (deduplicated per `(valueClassId, unorderedPair(d1, d2))`, preferring the declared literal datatype when `x` is a literal).
    *   `isConsistent(G)` halts on the first witness (`shortCircuit: true`), whereas `checkConsistency(G)` continues saturation (`shortCircuit: false`) to collect all witnesses for triage reports.
4.  **Delta Export and Axiom Suppression (`materialize` / `materializeInto`):**
    *   If `ContradictionSink` is non-empty, throws `InconsistentGraphException(ConsistencyResult.inconsistent(witnesses))` before mutating any target graph.
    *   When `emitAxiomaticTriples == false`, computes the empty-graph tautological set `T_0 = closure(Graph(), observedContainerIris)` so vocabulary tautologies (`rdf:type a rdf:Property`, `rdfs:Resource a rdfs:Class`, ...) are excluded while domain consequences triggered by `source` (`:a rdf:reifies :b` $\Rightarrow$ `:b a rdfs:Proposition`) remain in the delta.
    *   Iterates rows `[0 .. store.length)`, emitting `Triple(s, p, o)` iff `s`/`p`/`o` are exportable, `s is RdfSubject`, `p is IriTerm`, `!source.contains(triple)`, and (when `!emitAxiomaticTriples`) `!T_0.contains(triple)`. Because `term_dict` stores the original `BlankNode` and `Literal` instances from `source`, emitted triples preserve exact `BlankNode` heap identity and input lexical forms.

### 5. Connected-Component Subgraph Homomorphism Solver (`entails`)

```mermaid
flowchart LR
    Premise["Premise Graph S"] --> SatS["Saturate S Over valueClassId [0..N_S)"]
    SatS --> InconCheck{"Is S Inconsistent?"}
    InconCheck -- "Yes (Ex Falso Quodlibet)" --> ReturnTrue["Return true"]
    InconCheck -- "No" --> ScanE{"Any Ill-Typed Literal in E (d in D)?"}
    Conclusion["Conclusion Graph E"] --> ScanE
    ScanE -- "Yes" --> ReturnFalse["Return false"]
    ScanE -- "No" --> SeedE["Append E Ground Seeds [N_S..N_SE) & Continue Closure"]
    SeedE --> GroundCheck{"All Ground Triples of E in Closure?"}
    GroundCheck -- "No" --> ReturnFalse
    GroundCheck -- "Yes" --> DSU["Partition Non-Ground E Into Blank-Node Components (DSU)"]
    DSU --> MRV["Iterative Heap-Stack MRV Homomorphism (≤ maxBacktrackSteps)"]
    MRV -- "Exceeds maxBacktrackSteps" --> ThrowCap["Throw ReasonerComplexityException"]
    MRV -- "Within Budget" --> Result["Return true iff Every Component Matches"]
```

1.  **Two-Stage Premise Consistency, Conclusion Validation, and Standardization Apart:**
    *   `entails(S, E)` first saturates `S` alone across `[0 .. N_S)` over canonical `valueClassId`s (recording `premiseValueClassCount = termDict.valueClassCount`). If `S` is inconsistent, it immediately returns `true` (*ex falso quodlibet*). Otherwise, if `E.isEmpty`, it returns `true`.
    *   Next, `E` is scanned iteratively (including nested `TripleTerm`s) via `containsIllTypedRecognizedLiteral(conclusion, _recognizedByIri, termDict: state.termDict)`, interning each recognized conclusion literal once into `state.termDict` and returning `false` immediately if `termDict.isIllTypedTerm(termId)` is `true` (`xmlsch-02-whitespace-facet-1`) without adding witnesses to `S`.
    *   If `E` has no ill-typed literals, `E`'s ground vocabulary seeds—`rdf:_n` axioms, `GrdfD1` and `rdfs4` on `IriTerm`s and well-typed recognized `Literal`s in `E` (never `rdfD2` on `E` predicates and never `rdfs4` directly on unrecognized `E` literals, `E` blank nodes, or non-qualifying `TripleTerm`s), and bounded bottom-up `Grdfs14` on ground `TripleTerm`s `<<(s p o)>>` in `E` whose components satisfy `(s, rdf:type, rdfs:Resource)`, `(p, rdf:type, rdf:Property)`, and `(o, rdf:type, rdfs:Resource)` in the closure (typing qualifying `TripleTerm`s as `rdfs:Proposition` and `rdfs:Resource`)—are appended onto the same `FactStore` at `[N_S .. N_SE)` for one incremental semi-naive continuation.
    *   `E`'s `BlankNode`s are mapped into a dedicated pattern-variable array `0 .. B - 1` disjoint from `S`'s frozen `BlankNode` IDs, ensuring shared `BlankNode` instances in Dart memory never conflate existential scopes.
2.  **Per-Triple `O(1)` Ground Fast-Fail:**
    *   Every ground statement in `E` (`triple.isGround`) is translated to `(val(s), val(p), val(o))` and checked directly against the saturated `valueClassId` `FactStore` via `store.contains(...)` (`O(1)` lookup per triple), returning `false` immediately if any ground conclusion triple is absent.
3.  **DSU Component Decomposition and Iterative Heap-Stack MRV Backtracking:**
    *   Non-ground `E` triples are flattened iteratively into pattern constraints (supporting blank-node variables at `s`, `o`, or arbitrarily nested inside `TripleTerm`s) and partitioned via an `Int32List` Disjoint-Set Union (DSU) over co-occurring `E` blank nodes into independent components $C_1, \dots, C_k$, reducing worst-case search from $\prod_i |D_i|$ to $\sum_i |D_i|$.
    *   Within each component, static candidate arrays (bounded to `0 .. premiseValueClassCount - 1` plus seeded vocabulary/witness IDs, including generalized literal and `TripleTerm` subjects) are initialized from ground incident patterns, while dynamic candidates on multi-variable patterns resolve lazily from `FactStore` adjacency on already-bound neighbors without cloning mutable domain arrays. Search executes on an explicit heap-allocated frame stack (zero Dart call-stack recursion), selecting the unbound variable with the **minimum remaining candidate domain (MRV)** and incrementing a step counter checked against `maxBacktrackSteps` (`ReasonerComplexityException('maxBacktrackSteps', ...)`).

## Alternatives Considered

### Alternative A: User-Defined Rule DSL or Generic Datalog Join Engine

*   **Pros**: Allows external callers to author custom Horn rules at runtime and treats RDFS and future OWL 2 RL as declarative rule files.
*   **Cons**: Requires designing, parsing, validating, and planning arbitrary n-way joins, negation/contradiction heads, and RDF list patterns (`LIST[h, e1, ..., en]`), multiplying engine complexity and bundle size despite zero user requirement for custom rules.
*   **Reason for Rejection**: Built-in Dart-coded specification profiles (`simple`, `d`, `rdf`, `rdfs`, and later `owl2Rl`) execute fixed W3C inference patterns directly over `FactStore` with smaller code size and predictable performance.

### Alternative B: Exposing Public `GeneralizedTriple` and `GeneralizedGraph` Classes

*   **Pros**: Makes intermediate derivations with literal/triple-term subjects (`"42"^^xsd:integer rdf:type xsd:integer`) or blank-node predicates (`ex:d _:b ex:e`) directly representable in public `package:rdf_dart` collections.
*   **Cons**: Weakens `package:rdf_dart`'s core compile-time RDF 1.2 type safety (`RdfSubject` and `IriTerm` predicate invariants on `Triple`) or duplicates `Graph`, `Dataset`, codec, and isomorphism APIs across parallel generalized types.
*   **Reason for Rejection**: Representing generalized `(int s, int p, int o)` tuples exclusively inside private reasoner storage preserves full Appendix A entailment completeness while keeping every public API strictly legal W3C RDF 1.2.

### Alternative C: Strictly Legal-Syntax Internal Rules (`rdfD1` and `rdfs14` Blank-Node Surrogates)

*   **Pros**: Avoids storing literals/triple-terms in the subject slot or blank nodes in the predicate slot even inside private reasoner state.
*   **Cons**: Misses valid legal RDF conclusions when blank nodes appear in `rdfs:subPropertyOf` chains (`ex:a rdfs:subPropertyOf _:b`, `_:b rdfs:domain ex:c`, `ex:d ex:a ex:e` $\not\vdash$ `ex:d rdf:type ex:c`, per RDF 1.2 Semantics Appendix A) and mints fresh surrogate `BlankNode`s for every literal and nested `TripleTerm`, polluting `materialize()` deltas with synthetic existential nodes.
*   **Reason for Rejection**: Private generalized integer tuples derive all legal super-property conclusions and eliminate synthetic blank-node bloat in `materialize()`.

### Alternative D: Adding `isConsistent`, `entails`, and `materialize` Directly Onto `Graph`

*   **Pros**: Enables method-call syntax (`graph.materialize()`) directly from `package:rdf_dart/rdf_dart.dart` without importing a second library barrel.
*   **Cons**: Breaks backward compatibility for external implementations of `abstract interface class Graph` and forces every `Graph` consumer on `dart2js` and `dart2wasm` to retain the saturation engine, homomorphism solver, and `XsdDatatypes` codecs—failing [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart).
*   **Reason for Rejection**: Isolating reasoning in `package:rdf_dart/reasoner.dart` (matching `package:rdf_dart/isomorphism.dart` and the codec barrels) preserves `0 KB` overhead for non-reasoning bundles and keeps `Graph` minimal.

### Alternative E: Returning Partial Triples or a Sealed Wrapper Result From `materialize()` on Inconsistent Graphs

*   **Pros**: Returning partial triples avoids throwing exceptions on inconsistent inputs; returning a sealed wrapper (`MaterializeSuccess | MaterializeInconsistent`) forces callers to branch on consistency at every call site.
*   **Cons**: Under W3C *ex falso quodlibet*, partial forward-chaining output on an inconsistent graph is semantically unsound and silently corrupts downstream pipeline stores; conversely, a wrapper union adds unwrapping boilerplate to every happy-path `materialize()` call and diverges from `rdf_dart`'s `decode` / `tryDecode` convention.
*   **Reason for Rejection**: Throwing a typed `InconsistentGraphException` (carrying `ConsistencyResult` conflict witnesses) on `materialize()` while providing non-throwing `checkConsistency(Graph)` prevents silent pipeline corruption and matches idiomatic Dart error handling across `package:rdf_dart` and `package:xsd`.

### Alternative F: Returning `Graph` From `materialize()` and Defaulting `emitAxiomaticTriples: true`

*   **Pros**: Returning `Graph` allows immediate `.match(...)` queries on the delta; defaulting `emitAxiomaticTriples: true` mirrors textbook RDFS closure definitions.
*   **Cons**: Returning `Graph` invites callers to run `source.mergeFrom(delta)`, which freshens every `BlankNode` and silently disconnects inferred triples from blank-node subjects in `source`; defaulting `emitAxiomaticTriples: true` appends ~120–360+ empty-graph `rdf:`/`rdfs:` vocabulary triples to every small pipeline delta.
*   **Reason for Rejection**: Returning `Set<Triple>` (plus `materializeInto(source, target)`) guides callers to blank-node-preserving `source.addAll(delta)`, and defaulting `emitAxiomaticTriples: false` (while still applying axioms internally) keeps deltas concise without sacrificing domain inferences.

### Alternative G: Boxed `(int, int, int)` Records in Nested `Map`/`Set` Collections vs. Unencapsulated `Int32List` Arrays

*   **Pros**: Boxed `Set<(int, int, int)>` and `Map<int, Set<int>>` require ~40 lines of standard collection code; conversely, raw `Int32List` buffers manipulated directly inside rule loops avoid method-call indirection.
*   **Cons**: Boxed records and `LinkedHashMap`/`Set` nodes consume ~250–400 bytes per fact and allocate millions of heap nodes traced by GC on large pipeline batches and planned OWL 2 RL runs, whereas scattering raw `Int32List` indexing across rule passes invites off-by-one and resize bugs.
*   **Reason for Rejection**: Sealing append-only `Int32List` columns, 30-bit flat array-chained hashing, and intrusive index chains inside one ~250-line `FactStore` module—verified by seeded differential and forced-collision tests against `Set<(int, int, int)>`—achieves ~4–6× lower memory use and constant GC array count while keeping rule code high-level.

### Alternative H: Evaluating Cross-Datatype XSD Value Membership Inside `package:rdf_dart` Instead of `package:xsd`

*   **Pros**: Leaves `packages/xsd` at `1.0.0` with zero cross-package edits.
*   **Cons**: Because `XsdValueKey._payload` and `BuiltinXsdDatatype.setMetadata` are package-private in `packages/xsd`, implementing cross-type membership in `package:rdf_dart` requires retaining extra decoded host values and duplicating all 13 integer bounds, 7 string facet checks, duration component checks, and `dateTimeStamp` checks across two workspace packages.
*   **Reason for Rejection**: Adding `bool containsValueKey(XsdValueKey key)` directly to `XsdDatatype` in workspace `packages/xsd` (`1.1.0`) reuses existing `XsdSetMetadata` with zero logic duplication.

### Alternative I: Dataset-Level Entailment APIs or Bundling `rdf:JSON` / `rdf:XMLLiteral` / `rdf:HTML` Into `0.4.0`

*   **Pros**: Provides convenience helpers over `Dataset` and passes the remaining 8 optional-datatype W3C semantics tests immediately.
*   **Cons**: W3C RDF 1.2 Semantics defines entailment strictly over `Graph`s (leaving named-graph semantics open-ended), and `rdf:JSON` requires a dedicated RFC 7493 I-JSON parser (rejecting lone surrogates and duplicate keys while mapping numbers to `xsd:double` `-0.0`/`+0.0`/rounding semantics) orthogonal to core RDFS reasoning.
*   **Reason for Rejection**: Keeping `RdfReasoner` scoped to `Graph` follows the W3C specification, and `sealed class RdfDatatype` preserves a non-breaking extension seam so `rdf:JSON` can land in a focused follow-up milestone.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Non-Termination on `Grdfs14` Proposition Generation:** Evaluating `Grdfs14` bottom-up over `Resource × Property × Resource` diverges because `rdfs:Proposition rdfs:subClassOf rdfs:Resource`. *Mitigation:* Restrict `Grdfs14` strictly to ground `TripleTerm`s occurring in `G` or `S ∪ E` (intentionally excluding synthesizing unmentioned `TripleTerm`s for contrived non-ground meta-schemas) plus the non-exportable `rdfs14a` witness, and enforce `maxDerivedTuples` (`1,000,000` default).
*   **Hash Collisions, Stale Offsets, or 32-Bit Truncation in `FactStore` on `dart2js`:** 30-bit `mix30(p, s)` hashes collide with high probability above `100,000` pairs, and off-by-one bugs during `Int32List` growth or `>30`-bit shifts on JavaScript could corrupt joins. *Mitigation:* Route all hashing through `mix30` (`& 0x3fffffff`), verify exact column equality on every bucket-chain step, share one `_IntBucketTable` implementation, and run seeded differential and forced-collision tests against `Set<(int, int, int)>` across `vm` and `chrome:dart2js`.
*   **Intensional vs. Extensional Datatype Soundness Bugs:** Auto-asserting `d1 rdfs:subClassOf d2` from `d1.isValueSpaceSubsetOf(d2)` fails `horst-01-subClassOf-intensional`, whereas ignoring `d1 rdfs:subClassOf d2` fails `datatypes-intensional` on empty instance graphs. *Mitigation:* Propagate value-space subsets strictly at instance `rdf:type` level while validating derived `(d1, rdfs:subClassOf, d2)` pairs against `d1.isValueSpaceSubsetOf(d2)` inside `ContradictionSink`.
*   **Exponential Backtracking on Pathological Blank-Node Conclusions:** Subgraph homomorphism is NP-complete when conclusion graphs contain dense blank-node cycles or non-lean duplicates. *Mitigation:* Check ground conclusion triples in `O(1)` per triple first, partition blank nodes into independent connected components via DSU, run iterative heap-stack MRV search with lazy neighbor candidate resolution, and cap search steps at `maxBacktrackSteps` (`100,000` default) via `ReasonerComplexityException`.
*   **Orphan Rescinded Entries in W3C Manifests:** Both `rdf12/rdf-semantics/manifest.ttl` (`trs:opaque-iri` under non-standard `RDFS-Plus`) and `rdf11/rdf-mt/manifest.ttl` (3 rescinded RDF 1.1 blocks) contain unreferenced test triples commented out of `mf:entries`. *Mitigation:* Traverse only the `mf:entries` `rdf:first`/`rdf:rest` list when generating conformance tests, asserting active test counts (`29` + `48` = `77`).

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Safety, Determinism & Denial-of-Service Resilience:**
    *   **Stack-Safe Deep `TripleTerm` and Homomorphism Processing:** Iterative heap-worklist term interning, "appears-in" scanning, and heap-stack homomorphism search process `depth >= 10,000` nested `TripleTerm`s and multi-thousand-variable blank-node chains in `O(1)` Dart call-stack frames across `vm`, `dart2js`, and `dart2wasm`.
    *   **Bounded Compute & Heap Ceilings:** Configurable `maxDerivedTuples` (`1,000,000` default, enforced across pre-pass and semi-naive derivations) and `maxBacktrackSteps` (`100,000` default) halt runaway saturation and NP-complete homomorphism searches deterministically via `ReasonerComplexityException`.
    *   **Log-Safe Inconsistency Witnesses:** Diagnostic strings on `InconsistencyWitness` and `InconsistentGraphException` format IRIs and literals through [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart)'s bounded excerpt formatter (`<= 120` UTF-16 code units) to escape control and `Bidi_Control` characters and mask embedded `//userinfo@` credentials as `//***@`.
*   **Memory Footprint & Web Bundle Isolation:**
    *   **Columnar Storage Density:** `FactStore` stores internal `(s, p, o)` tuples and flat array-chained index links in `Int32List` buffers (~48–90 bytes/fact) with zero per-round delta allocations.
    *   **Strict Dead-Code Elimination:** Importing `package:rdf_dart/rdf_dart.dart`, `ntriples.dart`, `nquads.dart`, `turtle.dart`, or `trig.dart` retains zero `RdfReasoner`, `ReasonerComplexityException`, or `XsdFloatDatatype` symbols under `dart compile js -O1`; importing `package:rdf_dart/reasoner.dart` with `RdfReasoner.simple()`, `RdfReasoner.rdf()`, or `RdfReasoner.rdfs()` (without `rdfsFull`, `RdfDatatype.json`, or `RdfDatatype.byIri`) avoids pulling unused XSD float/calendar/binary or `rdf:JSON` codecs into JS/Wasm bundles.
*   **Rollout & Backward Compatibility:**
    *   Additive pre-1.0 minor version bumps on `packages/xsd` (`1.0.0` $\rightarrow$ `1.1.0`) and `packages/rdf_dart` (`0.3.0` $\rightarrow$ `0.4.0`) with zero breaking changes to any existing public class, method, or barrel export.

--------------------------------------------------------------------------------

## Additional Resources

*   [W3C RDF 1.2 Semantics](https://www.w3.org/TR/rdf12-semantics/) — Normative model-theoretic semantics and Appendix A entailment patterns (local copy `specs/RDF 1.2 Semantics.html`).
*   [W3C RDF 1.2 Schema](https://www.w3.org/TR/rdf12-schema/) — Normative RDFS vocabulary and classes (local copy `specs/RDF 1.2 Schema.html`).
*   [W3C OWL 2 Web Ontology Language Profiles (Second Edition) §4.3](https://www.w3.org/TR/owl2-profiles/#OWL_2_RL) — OWL 2 RL rule tables informing internal equivalence and contradiction seams (local copy `specs/OWL 2 Web Ontology Language Profiles.html`).
*   [W3C RDF Test Suites (`w3c/rdf-tests`)](https://github.com/w3c/rdf-tests) — Official RDF 1.1 (`rdf/rdf11/rdf-mt/manifest.ttl`) and RDF 1.2 (`rdf/rdf12/rdf-semantics/manifest.ttl`) entailment conformance suites (local copy `specs/rdf-tests-main/`).
*   [rdf_dart.md](./rdf_dart.md), [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md), [iri.md](./iri.md), and [xsd.md](./xsd.md) — Companion workspace design documents.

--------------------------------------------------------------------------------

## Future Improvements

*   **`rdf:XMLLiteral` and `rdf:HTML` DOM Datatype Descriptors:** Optional DOM-based RDF datatypes can follow the same isolated `RdfDatatype` sealed-subtype pattern used by `RdfDatatype.json` ([rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)) in a dedicated milestone (gated to a major version if added to `RdfReasoner.rdfsFull` post-`1.0.0`).
*   **OWL 2 RL Entailment Profile (`RdfReasoner.owl2Rl`):** Layer W3C OWL 2 RL Tables 4–9 onto `FactStore`, `term_dict` (`Int32List` Union-Find over `owl:sameAs` with configurable canonical-representative compaction vs. full `eq-rep-*` expansion), `ContradictionSink` (`false`-head rules and virtual `dt-diff` checks), and a cycle-safe `rdf:first`/`rdf:rest` `LIST[h, e1, ..., en]` chain index, accompanied by a dedicated `OwlIris` / `Owl` vocabulary catalog.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Implementation is organized into four sequential phases. Every phase leaves the workspace formatted, free of analyzer diagnostics, and passing all tests across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`. Per root [analysis_options.yaml](../../analysis_options.yaml), all non-private declarations in `lib/src/**/*.dart` carry `///` dartdoc comments (`public_member_api_docs`), and all tests under `packages/rdf_dart/test/` import internal modules via `package:rdf_dart/src/...` (`avoid_relative_lib_imports`). All `./...` paths below are relative to the workspace root (`/home/mark/Code/egm_rdf`).

### Target Files to Create/Modify

#### Phase 1: `package:xsd` `1.1.0` Value-Key Membership, Shared 30-Bit Hashing, Diagnostic Excerpts, Datatype Descriptors, Term Dictionary & Columnar `FactStore`
*Phase 1 Checkpoint: `dart pub get`, `dart format --output=none --set-exit-if-changed .`, and `dart analyze --fatal-infos` (from `/home/mark/Code/egm_rdf`) plus `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` in both `packages/xsd` and `packages/rdf_dart` exit `0`.*

##### 1. [`./packages/xsd/lib/src/value_key.dart`](../../packages/xsd/lib/src/value_key.dart) (Modify)
*   **Type / Scope**: `package:xsd` Internal Value-Key Representation
*   **Rationale & Proposed Changes**: Adds package-internal helpers `Object xsdValueKeyPayload(XsdValueKey key) => key._payload;` and `Object xsdUnwrappedHostPayload(XsdValueKey key)` (mapping `_FloatSpecialPayload` sentinels back to `0.0`, `-0.0`, and `double.nan`; neither helper is exported from `package:xsd/xsd.dart` so `XsdValueKey`'s public member surface remains unchanged) enabling `XsdDatatype.containsValueKey` in `datatype.dart` to inspect normalized payloads without duplicating decoding work.

##### 2. [`./packages/xsd/lib/src/datatype.dart`](../../packages/xsd/lib/src/datatype.dart) (Modify)
*   **Type / Scope**: `package:xsd` Public Datatype Descriptor Base Class
*   **Rationale & Proposed Changes**: Imports `values/xsd_date_time.dart`, `values/xsd_decimal.dart`, and `values/xsd_duration.dart`, and adds `bool containsValueKey(XsdValueKey key)` to `XsdDatatype<T>` so RDF D-entailment and RDFS range/domain checks can test cross-datatype value membership (for example, `"25.0"^^xsd:decimal` in `xsd:byte` or `"P0Y"^^xsd:yearMonthDuration` in `xsd:dayTimeDuration`) without runtime-type mismatches in `isValidValue`:
    *   Returns `false` when `primitiveSpace != key.primitiveSpace`.
    *   Guards `final self = this; if (self is! BuiltinXsdDatatype<Object>)` for external custom `XsdDatatype<T>` subclasses: evaluates `isValidLexical((payload as XsdDecimal).toString())` when `primitiveSpace == XsdPrimitiveSpace.decimal`, passes `xsdUnwrappedHostPayload(key)` to `isValidValue` for `float` and `double`, and calls `isValidValue(payload)` for all other primitive spaces.
    *   For `BuiltinXsdDatatype<Object>`, dispatches on `self.setMetadata.subKind`: returns `true` for `singleton`, `decimalRoot`, `durationAll`, and `dateTimeAll`; checks `decimal.scale == 0` and `[minInt, maxInt]` bounds on normalized `XsdDecimal` payloads for `integerInterval`; calls `isValidLexical(payload as String)` for `stringChain`; checks `(payload as XsdDuration).seconds.isZero` for `durationYearMonth` and `months == 0` for `durationDayTime`; and checks `(payload as XsdDateTime).timezoneOffsetMinutes != null` for `dateTimeStamped`.

##### 3. [`./packages/xsd/test/registry_and_rdfs_relations_test.dart`](../../packages/xsd/test/registry_and_rdfs_relations_test.dart) (Modify)
*   **Type / Scope**: `package:xsd` Multi-Runtime Unit Test Suite
*   **Rationale & Proposed Changes**: Adds cross-datatype `containsValueKey` assertions across all 17 `XsdPrimitiveSpace`s, including `"25.0"^^xsd:decimal` $\in$ `xsd:byte`, `"200"^^xsd:integer` $\notin$ `xsd:byte`, `"1.5"^^xsd:decimal` $\notin$ `xsd:integer`, `"P0Y"^^xsd:yearMonthDuration` $\in$ `xsd:dayTimeDuration`, `"P1Y"^^xsd:yearMonthDuration` $\notin$ `xsd:dayTimeDuration`, zoned vs. unzoned `xsd:dateTime` against `xsd:dateTimeStamp`, string facet chains (`xsd:string` $\rightarrow$ `xsd:NCName`), `-0.0` vs. `+0.0` float/double keys, and custom subclass `_CustomEvenIntDatatype` (`"24.0"^^xsd:decimal` $\in$ `evenInt`, `"25"^^xsd:integer` $\notin$ `evenInt`, `"24.5"^^xsd:decimal` $\notin$ `evenInt`).

##### 4. [`./packages/xsd/pubspec.yaml`](../../packages/xsd/pubspec.yaml) (Modify)
*   **Type / Scope**: Package Manifest (`package:xsd`)
*   **Rationale & Proposed Changes**: Bumps `version` from `1.0.0` to `1.1.0` for the additive `XsdDatatype.containsValueKey` API.

##### 5. [`./packages/xsd/CHANGELOG.md`](../../packages/xsd/CHANGELOG.md) (Modify)
*   **Type / Scope**: Package Release Notes (`package:xsd`)
*   **Rationale & Proposed Changes**: Prepends `## 1.1.0` documenting `XsdDatatype.containsValueKey(XsdValueKey)`.

##### 6. [`./packages/xsd/README.md`](../../packages/xsd/README.md) (Modify)
*   **Type / Scope**: Package Documentation (`package:xsd`)
*   **Rationale & Proposed Changes**: Documents `containsValueKey` alongside `isValueSpaceSubsetOf`, `isValueSpaceDisjointWith`, and `tryDecodeValueKey` under `## Why package:xsd for RDF 1.1, RDF 1.2 & RDFS 1.2?` and `## Quick Start`.

##### 7. [`./packages/rdf_dart/pubspec.yaml`](../../packages/rdf_dart/pubspec.yaml) (Modify)
*   **Type / Scope**: Package Manifest (`package:rdf_dart`)
*   **Rationale & Proposed Changes**: Updates `version` from `0.3.0` to `0.4.0`, updates `xsd` dependency constraint to `^1.1.0`, and updates `description` to mention W3C RDF 1.2 Simple, D, RDF, and RDFS entailment reasoning.

##### 8. [`./packages/rdf_dart/lib/src/hash30.dart`](../../packages/rdf_dart/lib/src/hash30.dart) (Create)
*   **Type / Scope**: Internal Shared `Dataset`-Free 30-Bit Hashing Leaf Module
*   **Rationale & Proposed Changes**: Defines pure `int mix30(int a, int b)`, `int hashString30(String s)`, and `int hashAsciiLower30(String s)` with zero imports outside `dart:core`, allowing both `lib/src/isomorphism/` and `lib/src/reasoner/` to compute deterministic 30-bit hashes across 64-bit VM/Wasm and 32-bit-bitwise `dart2js` without coupling `fact_store.dart` or `lib/reasoner.dart` to `Quad`, `Dataset`, or `isomorphism/`.

##### 9. [`./packages/rdf_dart/lib/src/isomorphism/signature.dart`](../../packages/rdf_dart/lib/src/isomorphism/signature.dart) (Modify)
*   **Type / Scope**: Internal Isomorphism Signature Module
*   **Rationale & Proposed Changes**: Imports and re-exports `mix30` and `hashString30` from `../hash30.dart` (delegating `_hashAsciiLower30` to `hashAsciiLower30`), eliminating duplicate bit-mixer code with zero behavioral change.

##### 10. [`./packages/rdf_dart/lib/src/diagnostics.dart`](../../packages/rdf_dart/lib/src/diagnostics.dart) (Modify)
*   **Type / Scope**: Internal Safe Diagnostic Excerpt Formatter
*   **Rationale & Proposed Changes**: Adds package-internal `String formatDiagnosticExcerpt(String input, {int maxCodeUnits = 120})` delegating to `_formatSafeExcerpt(input, maxCodeUnits: maxCodeUnits, redactAuthorityUserInfo: true)` so `InconsistencyWitness.message` and `InconsistentGraphException.toString()` reuse bounded length truncation, control/`Bidi_Control` escaping, and `//***@` authority-credential masking without duplicating scanner logic.

##### 11. [`./packages/rdf_dart/lib/src/vocab/iris.dart`](../../packages/rdf_dart/lib/src/vocab/iris.dart) (Modify)
*   **Type / Scope**: Internal RDF Vocabulary IRI Helpers
*   **Rationale & Proposed Changes**: Adds package-internal `bool isRdfContainerMembershipIri(String iri)` matching `http://www.w3.org/1999/02/22-rdf-syntax-ns#_[1-9][0-9]*` by scanning code units after the 44-character prefix (`first in 0x31..0x39`, remaining in `0x30..0x39`) without `int.parse`, rejecting `rdf:_0` and `rdf:_01` while supporting arbitrary-precision indices identically on VM and JavaScript.

##### 12. [`./packages/rdf_dart/lib/src/reasoner/datatype_descriptor.dart`](../../packages/rdf_dart/lib/src/reasoner/datatype_descriptor.dart) (Create)
*   **Type / Scope**: Reasoner Datatype Abstraction (`RdfDatatype`)
*   **Rationale & Proposed Changes**: Defines `sealed class RdfDatatype` with private implementations `_XsdRdfDatatype` (`const` wrapper over `XsdDatatype<Object>`), `_LangStringRdfDatatype` (`const` instances for `rdf:langString` and `rdf:dirLangString`), and `_JsonRdfDatatype` (`const` instance `RdfDatatype.json` delegating to [json_datatype.dart](../../packages/rdf_dart/lib/src/reasoner/json_datatype.dart) per [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)). Implements `operator ==`, `hashCode`, and `toString()` by `iri`, package-internal lazy `iriTerm` (`IriTerm`), lexical validation, semantic value-key projection (`XsdValueKey`, `JsonValueKey`, or `_LangStringValueKey(String lexicalForm, LanguageTag language, BaseDirection? baseDirection)` storing `LanguageTag` directly to reuse its case-insensitive equality), `containsValueKey`, `isValueSpaceSubsetOf`, and `isValueSpaceDisjointWith`. Isolates `RdfDatatype.byIri(String iri)` (`UnsupportedError` on `rdf:XMLLiteral`/`rdf:HTML`; `ArgumentError` on unknown IRIs) so non-`byIri` code paths do not retain `XsdDatatypes.values` or `RdfDatatype.json`.

##### 13. [`./packages/rdf_dart/lib/src/reasoner/reasoner_types.dart`](../../packages/rdf_dart/lib/src/reasoner/reasoner_types.dart) (Create)
*   **Type / Scope**: Leaf Reasoner Regimes, Inconsistency Witnesses, Results & Exceptions
*   **Rationale & Proposed Changes**: Leaf module (importing only `datatype_descriptor.dart`, `../diagnostics.dart`, and `../model.dart`) defining `EntailmentRegime`, `sealed class InconsistencyWitness` and its four `final` `const`-constructible subclasses (`IllTypedLiteralWitness`, `DisjointDatatypeClashWitness`, `OutOfRangeLiteralWitness`, `IncompatibleDatatypeSubClassWitness`, formatting `message` via `formatDiagnosticExcerpt`), `ConsistencyResult` (wrapping `witnesses` via `List.unmodifiable`), `InconsistentGraphException`, and `ReasonerComplexityException` (`limitName` values `'maxDerivedTuples'` and `'maxBacktrackSteps'`).

##### 14. [`./packages/rdf_dart/lib/src/reasoner/term_dict.dart`](../../packages/rdf_dart/lib/src/reasoner/term_dict.dart) (Create)
*   **Type / Scope**: Internal Dual Syntactic `termId` & Semantic `valueClassId` Dictionary
*   **Rationale & Proposed Changes**: Interns `RdfTerm`s into dense `0 .. T - 1` `termId`s and `0 .. V - 1` `valueClassId`s using an explicit heap worklist (`O(1)` Dart call-stack space on 10,000+-deep nested `TripleTerm`s). Stores structural `(int sTermId, int pTermId, int oTermId)` components for `TripleTerm`s and `(int sValId, int pValId, int oValId)` for canonical value-level `TripleTerm`s, maps `valueClassId` to decoded value keys for recognized well-typed literals and to member `termId` lists for syntactic sibling propagation in `materialize()`, records `premiseValueClassCount` after premise interning, allocates non-exportable synthetic witness IDs (`rdfD1a`, `rdfs14a`) mapped diagnostically to `d.iriTerm` / `Rdfs.proposition` without minting `BlankNode()` instances, and reconstructs legal `RdfTerm` / `Triple` instances iteratively at export boundaries.

##### 15. [`./packages/rdf_dart/lib/src/reasoner/fact_store.dart`](../../packages/rdf_dart/lib/src/reasoner/fact_store.dart) (Create)
*   **Type / Scope**: Package-Internal Append-Only `Int32List` Columnar Tuple Store
*   **Rationale & Proposed Changes**: Encapsulates `_sCol`, `_pCol`, `_oCol` `Int32List` columns and a shared internal power-of-two `_IntBucketTable` flat array-chained hash index (`Int32List _buckets` + `_next`) across `(s, p, o)` deduplication, `(p, s)` lookups, `(p, o)` lookups, and predicate row chains (`_pTable`)—verifying exact column equality at every chain step so 30-bit `mix30` collisions never cross-wire unrelated terms—behind high-level methods (`bool add(int s, int p, int o)`, `bool contains(int s, int p, int o)`, `int get length`, row accessors `subjectAt`/`predicateAt`/`objectAt`, and predicate/subject/object scan iterators). Enforces `maxDerivedTuples` (`ReasonerComplexityException('maxDerivedTuples', ...)`) on every tuple added after asserted/static seeding completes.

##### 16. [`./packages/rdf_dart/test/reasoner_store_and_datatypes_test.dart`](../../packages/rdf_dart/test/reasoner_store_and_datatypes_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime `FactStore` Differential, Collision, `TermDict` & `RdfDatatype` Unit Suite (Phase 1 Gate)
*   **Rationale & Proposed Changes**: Runs seeded randomized differential property tests comparing `FactStore` against a reference `Set<(int, int, int)>` across 50,000+ insertions, duplicate checks, capacity doublings, bucket rehashes, and index scans, plus deterministic forced 30-bit hash-collision tests on `(s, p, o)`, `(p, s)`, and `(p, o)` across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`. Verifies 12,000-deep nested `TripleTerm` interning/reconstruction in `O(1)` call-stack space, value-class unification (`"042"^^xsd:integer` == `"42.0"^^xsd:decimal` inside `TripleTerm`s), `RdfDatatype` equality/subset/disjointness/error contracts, `formatDiagnosticExcerpt` `//***@` redaction, and `isRdfContainerMembershipIri` lexical edge cases.

#### Phase 2: Axiom Seeding, Bounded Semi-Naive RDFS+D Saturation & Contradiction Witnesses
*Phase 2 Checkpoint: `dart format --output=none --set-exit-if-changed .`, `dart analyze --fatal-infos`, and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` exit `0`.*

##### 17. [`./packages/rdf_dart/lib/src/reasoner/saturation.dart`](../../packages/rdf_dart/lib/src/reasoner/saturation.dart) (Create)
*   **Type / Scope**: Internal Axiom Seeding, "Appears-In" Scanner, Per-Regime Semi-Naive Saturation & Contradiction Sink
*   **Rationale & Proposed Changes**: Implements:
    *   Per-regime static and dynamic seeding: 9 normative §8 RDF axiomatic triples + occurring `rdf:_n a rdf:Property` + non-exportable `rdfD1a` witnesses (`d.iriTerm`) and canonical non-exportable intersection witnesses (`-1`, `0`, `1` for decimal intervals; `PT0S` for duration subtypes) under `rdf` and `rdfs`; 41 normative §9 RDFS axiomatic triples (excluding informative §9 legacy `rdf:XMLLiteral`/`rdf:HTML` rows) + `rdfs1` + container RDFS axioms (falling back to `rdf:_1` when no `rdf:_n` occurs) + non-exportable `rdfs14a` witness (`Rdfs.proposition`) under `rdfs` across all saturation entry points.
    *   Direct canonical `valueClassId` saturation for `isConsistent`, `checkConsistency`, and `entails` versus syntactic `termId` saturation (propagating subject-position derivations across sibling `termId`s sharing `val(s)`) for `materialize` and `materializeInto`.
    *   Iterative heap-worklist premise "appears-in" pass validating recognized literals (including `XsdDatatypes.string.isValidLexical` rejecting `U+0000` and `U+FFFE..U+FFFF`), asserting `GrdfD1` (`d2.containsValueKey`), `rdfD2`, `rdfs4a`/`rdfs4b`, and occurring-only `Grdfs14`, plus two-stage incremental `[N_S .. N_SE)` conclusion seeding for `entails(S, E)` (scanning `E` for ill-typed literals first via single-pass `containsIllTypedRecognizedLiteral(..., termDict: state.termDict)` without mutating `S`'s `ContradictionSink`, then appending `E`'s `rdf:_n`, `GrdfD1`/`rdfs4` on `IriTerm`s and well-typed `Literal`s, and `Grdfs14` on ground `TripleTerm`s whose predicate is an `rdf:Property` in `S`'s closure).
    *   Semi-naive `[deltaStart .. deltaEnd)` fixpoint evaluation separated by regime (`simple`/`d` run zero forward rules; `rdf` runs extensional `rdf:type` subset propagation only; `rdfs` adds `rdfs2`–`rdfs3` and `rdfs5`–`rdfs13` without asserting `d1 rdfs:subClassOf d2`), `ContradictionSink` witness precedence and deduplication keyed by `valueClassId` (`shortCircuit` toggle for `isConsistent` vs. `checkConsistency`; `IncompatibleDatatypeSubClassWitness` under `rdfs` only, suppressing duplicate `rdfD1a` disjoint clashes; `OutOfRangeLiteralWitness` only when `!d0.isValueSpaceDisjointWith(d)`), and legal-RDF delta extraction subtracting `source` and (when `!emitAxiomaticTriples`) uncached empty-graph tautologies `T_0`.

##### 18. [`./packages/rdf_dart/test/reasoner_saturation_test.dart`](../../packages/rdf_dart/test/reasoner_saturation_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Saturation, Regime Isolation & Contradiction Witness Unit Suite (Phase 2 Gate)
*   **Rationale & Proposed Changes**: Verifies 9 RDF and 41 RDFS static axiom counts, `EntailmentRegime.rdf` vs. `rdfs` rule separation (`rdfs:*` vocabulary uninterpreted under `rdf`), canonical `valueClassId` vs. syntactic `termId` sibling equivalence propagation, two-stage `S` vs. `E` ill-typed literal scoping (`xmlsch-02-whitespace-facet-1` pattern), universal `rdfD1a`/`rdfs14a`/`rdf:_1` seeding without `BlankNode()` allocation, and witness precedence/deduplication across all four `InconsistencyWitness` subclasses.

#### Phase 3: Connected-Component Subgraph Homomorphism, Public `reasoner.dart` Barrel & Tree-Shaking Verification
*Phase 3 Checkpoint: `dart format --output=none --set-exit-if-changed .`, `dart analyze --fatal-infos`, `dart doc --dry-run`, and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` exit `0`.*

##### 19. [`./packages/rdf_dart/lib/src/reasoner/homomorphism.dart`](../../packages/rdf_dart/lib/src/reasoner/homomorphism.dart) (Create)
*   **Type / Scope**: Internal Blank-Node Connected-Component Subgraph Homomorphism Solver
*   **Rationale & Proposed Changes**: Standardizes `conclusion` `BlankNode`s apart from `premise`, checks each ground `conclusion` triple directly against the saturated `valueClassId` `FactStore` (`O(1)` lookup per triple, returning `false` on the first missing triple without allocating a second projected store), decomposes non-ground `conclusion` constraints into independent co-occurrence components via `Int32List` DSU (inspecting nested `TripleTerm`s iteratively), and solves each component on an explicit heap-allocated search stack (zero Dart call-stack recursion) using MRV variable ordering, `premiseValueClassCount` target bounds, and lazy neighbor candidate resolution bounded by `maxBacktrackSteps` (`ReasonerComplexityException('maxBacktrackSteps', ...)`).

##### 20. [`./packages/rdf_dart/lib/src/reasoner/reasoner.dart`](../../packages/rdf_dart/lib/src/reasoner/reasoner.dart) (Create)
*   **Type / Scope**: Public `RdfReasoner` Implementation
*   **Rationale & Proposed Changes**: Implements immutable `RdfReasoner` with five constructors (`const simple`, `d` without `maxDerivedTuples`, `rdf`, `rdfs`, and `rdfsFull` accepting optional `datatypes`) and five instance methods (`isConsistent`, `checkConsistency`, `entails`, `materialize`, and `materializeInto`). Validates `maxDerivedTuples <= 0` and `maxBacktrackSteps < 0` with `RangeError` eagerly on non-`const` constructors (and via `assert` plus `_checkBounds()` at method entry for `simple`), rejects conflicting `RdfDatatype` descriptors sharing an `iri` with `ArgumentError`, wraps `recognizedDatatypes` in `Set.unmodifiable`, and guarantees `materializeInto(source, target)` leaves `target` untouched when throwing `InconsistentGraphException` or `ReasonerComplexityException` (including when `identical(source, target)`).

##### 21. [`./packages/rdf_dart/lib/reasoner.dart`](../../packages/rdf_dart/lib/reasoner.dart) (Create)
*   **Type / Scope**: Public Standalone Reasoner Barrel (`package:rdf_dart/reasoner.dart`)
*   **Rationale & Proposed Changes**: Re-exports `RdfReasoner`, `EntailmentRegime`, `RdfDatatype`, `ConsistencyResult`, `InconsistencyWitness`, `IllTypedLiteralWitness`, `DisjointDatatypeClashWitness`, `OutOfRangeLiteralWitness`, `IncompatibleDatatypeSubClassWitness`, `InconsistentGraphException`, and `ReasonerComplexityException` via explicit `show` clauses, with library dartdoc covering regime/datatype presets, `graph.addAll(delta)` blank-node preservation vs. `mergeFrom` renaming, and `emitAxiomaticTriples` behavior.

##### 22. [`./packages/rdf_dart/test/reasoner_test.dart`](../../packages/rdf_dart/test/reasoner_test.dart) (Create)
*   **Type / Scope**: Multi-Runtime Reasoner API, Pipeline Contract & Edge-Case Integration Suite
*   **Rationale & Proposed Changes**: Tests all five `RdfReasoner` constructors and all five instance methods across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`, covering:
    *   Blank-node super-property domain/range derivations (`rdfs7` + `rdfs2`), `BlankNode` heap-identity preservation in `materialize()` + `graph.addAll(delta)`, `materializeInto` (including `identical(source, target)` and exception atomicity), sibling literal/triple-term subject equivalence in `materialize()`, lexical literal preservation (`"042"^^xsd:integer`), and `emitAxiomaticTriples: false` vs. `true` (including `:a rdf:reifies :b` $\Rightarrow$ `:b a rdfs:Proposition`).
    *   All four `InconsistencyWitness` subtypes via `checkConsistency()` and `InconsistentGraphException` on `materialize()` (unasserted `TripleTerm` malformed literals, `Literal.string('\u0000')` under `xsd:string` vs. Simple entailment, `xsd:integer` vs. `xsd:byte` out-of-range values, pairwise disjoint XSD integer subtypes such as `xsd:unsignedByte` vs. `xsd:negativeInteger`, `rdf:langString` vs. `xsd:string` range clashes, and `xsd:integer rdfs:subClassOf xsd:string` or empty-instance `rdfs:Proposition` / `rdfs:ContainerMembershipProperty` schema clashes).
    *   Standardizing apart `BlankNode` instances shared in memory between `premise` and `conclusion`, `rdf:_999999999999999999999` >53-bit container IRIs vs. rejected `rdf:_0` / `rdf:_01`, empty-graph `rdfD1a` and `rdfs14a` entailments, 10,000-deep nested `TripleTerm` entailment, 5,000-variable blank-node chain stack safety, and `maxDerivedTuples` / `maxBacktrackSteps` `ReasonerComplexityException` triggers.

##### 23. [`./packages/rdf_dart/test/tree_shaking_smoke_test.dart`](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart) (Modify)
*   **Type / Scope**: VM `dart2js` Dead-Code Elimination Smoke Suite
*   **Rationale & Proposed Changes**: Adds negative assertions verifying `RdfReasoner` and `ReasonerComplexityException` are absent from compiled `dart2js -O1` outputs of `rdf_dart.dart`, `ntriples.dart`, and `turtle.dart`. Adds a `dart2js -O1` test importing `package:rdf_dart/reasoner.dart` with `RdfReasoner.rdfs()` verifying `RdfReasoner` is retained while `InMemoryDataset`, `TurtleCodec`, `IsomorphismComplexityException`, and `XsdFloatDatatype` are excluded.

#### Phase 4: W3C Semantics Manifest Generator, Conformance Suites, Packaging & Documentation
*Phase 4 Checkpoint: Full Verification Plan below passes with zero warnings or errors.*

##### 24. [`./packages/rdf_dart/tool/w3c_test_codegen.dart`](../../packages/rdf_dart/tool/w3c_test_codegen.dart) (Create)
*   **Type / Scope**: Shared Internal W3C Manifest & Code-Generation Utilities
*   **Rationale & Proposed Changes**: Extracts shared W3C 3-Clause BSD file-header generation, `mf:entries` `rdf:first`/`rdf:rest` list traversal, `https://w3c.github.io/rdf-tests/<relPath>` fallback base-IRI derivation (used when `mf:assumedTestBase` is absent, as in RDF 1.1 `rdf-mt`), Bidi/control-safe `_encodeDartString` literal escaping, `dart format` invocation, and `--check` drift verification (exiting `0` with a `stderr` skip notice when `specs/rdf-tests-main` is absent) for reuse across W3C generator scripts.

##### 25. [`./packages/rdf_dart/tool/generate_w3c_codec_tests.dart`](../../packages/rdf_dart/tool/generate_w3c_codec_tests.dart) (Modify)
*   **Type / Scope**: Self-Hosted Offline W3C Syntax/Eval Codec Test Generator CLI
*   **Rationale & Proposed Changes**: Replaces duplicated manifest-list, base-IRI, string-escaping, and `--check` helpers with imports from `./w3c_test_codegen.dart` with zero change to generated codec test files.

##### 26. [`./packages/rdf_dart/tool/generate_w3c_semantics_tests.dart`](../../packages/rdf_dart/tool/generate_w3c_semantics_tests.dart) (Create)
*   **Type / Scope**: Self-Hosted Offline W3C Entailment Conformance Test Generator CLI
*   **Rationale & Proposed Changes**: Uses `./w3c_test_codegen.dart` and `package:rdf_dart/turtle.dart` to parse `specs/rdf-tests-main/rdf/rdf12/rdf-semantics/manifest.ttl` (29 active `mf:entries`) and `specs/rdf-tests-main/rdf/rdf11/rdf-mt/manifest.ttl` (48 active `mf:entries`), walking `mf:entries` RDF lists (ignoring commented-out orphan blocks such as `trs:opaque-iri` / `RDFS-Plus` and the 3 rescinded RDF 1.1 entries) and supporting `--check` drift verification:
    *   Maps `mf:entailmentRegime` (`"simple"`, `"RDF"`, `"RDFS"`) + `mf:recognizedDatatypes` list to the matching `RdfReasoner` constructor (`"simple"` + empty `D` $\rightarrow$ `const RdfReasoner.simple()`; `"simple"` + non-empty `D` $\rightarrow$ `RdfReasoner.d(...)`; `"RDF"` $\rightarrow$ `RdfReasoner.rdf(...)`; `"RDFS"` $\rightarrow$ `RdfReasoner.rdfs(...)`), emitting direct `RdfDatatype.xsd(XsdDatatypes.<type>)` / `RdfDatatype.langString` / `RdfDatatype.dirLangString` / `RdfDatatype.json` expressions.
    *   Emits an explicit `skip: 'Requires optional datatype <...> (not supported)'` test entry only for the 1 `rdf:XMLLiteral` test (`rdfs-entailment-test001`) in `rdf11/rdf-mt` (all 29 `rdf12/rdf-semantics` entries, including the 7 `rdf:JSON` tests, are active per [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)), asserting active entry counts (`29` and `48`).
    *   Emits `ntriples.decode(content)` for `.nt` premise/conclusion files and `turtle.decode(content, baseIri: Iri.parse(fileTestIri))` for `.ttl` files (deriving `fileTestIri` from `mf:assumedTestBase` when present or `https://w3c.github.io/rdf-tests/<relPath>` via `w3c_test_codegen.dart`), mapping `mf:PositiveEntailmentTest` / `mf:NegativeEntailmentTest` with `mf:result false` to `expect(reasoner.isConsistent(premise), isFalse / isTrue)` and graph results to `expect(reasoner.entails(premise, conclusion), isTrue / isFalse)`.

##### 27. [`./packages/rdf_dart/test/w3c_rdf12_semantics_test.dart`](../../packages/rdf_dart/test/w3c_rdf12_semantics_test.dart) (Create — Generated)
*   **Type / Scope**: Generated Multi-Runtime W3C RDF 1.2 Semantics Conformance Suite
*   **Rationale & Proposed Changes**: Checked-in generated suite with W3C 3-Clause BSD attribution executing all 29 active RDF 1.2 entailment and consistency tests (`TripleTerm` blank nodes, `trs:opaque-literal`, `trs:malformed-literal`, `trs:triple-terms-propositions`, `trs:reifies-range`, language-tag case folding, and all 7 `trs:json-*` vectors per [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)) with 0 skipped entries across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 28. [`./packages/rdf_dart/test/w3c_rdf11_mt_test.dart`](../../packages/rdf_dart/test/w3c_rdf11_mt_test.dart) (Create — Generated)
*   **Type / Scope**: Generated Multi-Runtime W3C RDF 1.1 Model-Theory Conformance Suite
*   **Rationale & Proposed Changes**: Checked-in generated suite with W3C 3-Clause BSD attribution executing 47 active RDF 1.1 entailment and consistency tests (datatype equivalences, float/double `-0.0`/`+0.0`/rounding/infinity, range clashes, `horst-01` intensionality, `rdf:_1` empty-premise container tests, `rdfs` cycle tests) plus 1 explicit `skip` entry for `rdf:XMLLiteral` across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 29. [`./packages/rdf_dart/.pubignore`](../../packages/rdf_dart/.pubignore) (Modify)
*   **Type / Scope**: Pub Package Archive Exclusion Rules
*   **Rationale & Proposed Changes**: Adds `test/w3c_rdf12_semantics_test.dart` and `test/w3c_rdf11_mt_test.dart` alongside the four generated W3C codec test files so W3C test corpora remain excluded from published `pub.dev` archives while running in CI.

##### 30. [`./packages/rdf_dart/CHANGELOG.md`](../../packages/rdf_dart/CHANGELOG.md) (Modify)
*   **Type / Scope**: Package Release Notes (`package:rdf_dart`)
*   **Rationale & Proposed Changes**: Prepends `## 0.4.0` documenting `package:rdf_dart/reasoner.dart`, `RdfReasoner` regimes/presets, structured inconsistency witnesses, delta-only materialization, `Int32List` `FactStore`, and W3C RDF 1.1/1.2 semantics conformance.

##### 31. [`./packages/rdf_dart/example/rdf_dart_example.dart`](../../packages/rdf_dart/example/rdf_dart_example.dart) (Modify)
*   **Type / Scope**: Runnable Package Example
*   **Rationale & Proposed Changes**: Adds an end-to-end `RdfReasoner.rdfsFull()` pipeline example demonstrating `checkConsistency`, `materialize` + `graph.addAll(delta)`, and `entails` over RDF 1.2 triple terms.

##### 32. [`./packages/rdf_dart/README.md`](../../packages/rdf_dart/README.md) (Modify)
*   **Type / Scope**: Package Documentation (`package:rdf_dart`)
*   **Rationale & Proposed Changes**: Adds a `Reasoning & Entailment (package:rdf_dart/reasoner.dart)` guide covering regime/datatype presets (`rdfs` vs. `rdfsFull`), `materialize` delta handling (`addAll` vs. `mergeFrom` warning and `emitAxiomaticTriples`), `checkConsistency` inconsistency witnesses, complexity guardrails, and tree-shaking isolation.

##### 33. [`./README.md`](../../README.md) (Modify)
*   **Type / Scope**: Workspace Root Documentation
*   **Rationale & Proposed Changes**: Updates `package:xsd` and `package:rdf_dart` capability descriptions in the `## Packages` table (`containsValueKey` and W3C RDF 1.1/1.2 entailment/RDFS reasoning) and appends [`docs/designs/rdf_dart_reasoner.md`](./rdf_dart_reasoner.md) (`package:rdf_dart` `0.4.0`) under `## Design Documents`.

### Verification Plan

*   **Dependency Resolution & W3C Generator Drift Checks**:
    *   `dart pub get` (from `/home/mark/Code/egm_rdf`)
    *   `dart run tool/generate_w3c_codec_tests.dart --check` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`)
    *   `dart run tool/generate_w3c_semantics_tests.dart --check` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`; verifies zero drift across all 77 generated W3C semantics tests when `/home/mark/Code/egm_rdf/specs/rdf-tests-main` is present)
*   **Formatting, Static Analysis & Documentation Validation**:
    *   `dart format --output=none --set-exit-if-changed .` (from `/home/mark/Code/egm_rdf`)
    *   `dart analyze --fatal-infos` (from `/home/mark/Code/egm_rdf`)
    *   `dart doc --dry-run` (from `/home/mark/Code/egm_rdf/packages/xsd` and `/home/mark/Code/egm_rdf/packages/rdf_dart`)
*   **Multi-Runtime Unit, Differential, Conformance & Tree-Shaking Tests**:
    *   `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (from `/home/mark/Code/egm_rdf/packages/xsd`)
    *   `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (from `/home/mark/Code/egm_rdf/packages/rdf_dart`, verifying `FactStore` differential and forced-collision tests, 10,000+-depth `TripleTerm` tests, `dart2js -O1` tree-shaking smoke tests, all 1,147 W3C codec tests, and all 76 active + 1 skipped W3C RDF 1.1/1.2 semantics tests)
*   **Line & Branch Coverage**:
    *   `dart test --branch-coverage --coverage-path=coverage/lcov.info` (in `packages/xsd` and `packages/rdf_dart`), verifying `LH / LF >= 0.95` and `BRH / BRF >= 0.95` across [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart), [hash30.dart](../../packages/rdf_dart/lib/src/hash30.dart), [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart), [iris.dart](../../packages/rdf_dart/lib/src/vocab/iris.dart), `packages/rdf_dart/lib/src/reasoner/*.dart`, and [datatype.dart](../../packages/xsd/lib/src/datatype.dart).

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
