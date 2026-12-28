# W3C SHACL 1.2 Core Validation Engine (`package:shacl` `0.1.0` & `package:xsd` `1.2.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-12-28

--------------------------------------------------------------------------------

## Overview

The `egm_rdf` Dart Pub Workspace ([`pubspec.yaml`](../../pubspec.yaml), `sdk: ^3.14.0`) provides standards-compliant building blocks for World Wide Web Consortium (W3C) Resource Description Framework (RDF) 1.1 and 1.2 and Linked Data systems:

*   **Multi-runtime pure-Dart packages (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`):** Internationalized Resource Identifiers (IRIs) in `package:iri` ([`packages/iri`](../../packages/iri/), [iri.md](./iri.md)); XML Schema Definition Language (XSD) 1.1 built-in datatypes in `package:xsd` ([`packages/xsd`](../../packages/xsd/), [xsd.md](./xsd.md)); RFC 8785 JSON canonicalization in `package:rfc8785` ([`packages/rfc8785`](../../packages/rfc8785/), [rfc8785.md](./rfc8785.md)); RDF 1.1/1.2 graphs, datasets, codecs, isomorphism, canonicalization, and Simple, Datatype (`D`), RDF, and RDF Schema (RDFS) entailment reasoning in `package:rdf_dart` ([`packages/rdf_dart`](../../packages/rdf_dart/), [rdf_dart.md](./rdf_dart.md), [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md), [rdf_dart_reasoner.md](./rdf_dart_reasoner.md)); JavaScript Object Notation for Linked Data (JSON-LD) 1.1 in `package:jsonld` ([`packages/jsonld`](../../packages/jsonld/), [jsonld.md](./jsonld.md), [jsonld_framing.md](./jsonld_framing.md)); and SPARQL Protocol and RDF Query Language (SPARQL) 1.2 HTTP and Graph Store Protocol (GSP) contracts in `package:sparql` ([`packages/sparql`](../../packages/sparql/), [sparql_gsp.md](./sparql_gsp.md), [sparql_protocol.md](./sparql_protocol.md)).
*   **Native Dart Virtual Machine (`dart:ffi`) storage:** Embedded RocksDB/Oxigraph quad persistence in `package:oxigraph` ([`packages/oxigraph`](../../packages/oxigraph/), [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md)).

What the workspace lacks is a declarative schema and data-validation engine. Applications that ingest external RDF 1.1/1.2 graphs, JSON-LD payloads, or SPARQL graph updates can check low-level syntax, lexical datatype forms, and RDFS consistency, yet have no portable way to enforce domain-level structural constraints—such as required fields, cardinality bounds, value ranges, regular-expression patterns, closed record schemas, RDF list structure, or RDF 1.2 triple-term reification metadata—and receive a structured, interoperable report of what failed and why.

This document specifies Milestone 1 of declarative RDF validation in `egm_rdf`, delivered across two coordinated workspace releases (bringing the workspace total to `8` packages while leaving [`packages/iri`](../../packages/iri/), [`packages/rfc8785`](../../packages/rfc8785/), [`packages/rdf_dart`](../../packages/rdf_dart/), [`packages/jsonld`](../../packages/jsonld/), [`packages/sparql`](../../packages/sparql/), and [`packages/oxigraph`](../../packages/oxigraph/) untouched):

1.  **`package:xsd` `1.2.0` ([`packages/xsd`](../../packages/xsd/)):** An additive minor release adding W3C XSD 1.1 Part 2 partial and timeline ordering via `compareTimelineTo` / `partialCompareTo` instance methods returning an `Xsd`-prefixed `XsdOrdering` enum across all nine XSD calendar and duration value classes, plus single-step 24-bit IEEE-754 binary32 rounding (`XsdDecimal.toFloat32()`), while leaving existing 7-property value-space equality (`operator ==`, `hashCode`, `XsdValueKey`) untouched.
2.  **`package:shacl` `0.1.0` ([`packages/shacl`](../../packages/shacl/)):** A new pure-Dart workspace package implementing the 17 December 2026 W3C Shapes Constraint Language (SHACL) 1.2 Core Working Draft ([SHACL 1.2 Core](https://www.w3.org/TR/shacl12-core/), local snapshot: [SHACL 1.2 Core.html](../../specs/SHACL%201.2%20Core.html) and [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl)), targeting a `100%` pass rate across all `174` `sht:Core` tests (`163` `sht:approved` and `11` `sht:proposed`) in the W3C SHACL 1.2 test suite ([`shacl12-test-suite`](../../specs/data-shapes-gh-pages/shacl12-test-suite/)) on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`. Local `../../specs/` links in this document reference git-ignored specification and W3C test-suite snapshots paired with canonical upstream URLs in [Additional Resources](#additional-resources).

### Impact, Cost, and Scope

*   **Objectives:** Give Dart applications on native servers, desktop/mobile devices, web browsers, and WebAssembly a single engine that takes a SHACL shapes graph (written as standard RDF data) and checks whether incoming graph data satisfies its constraints. Callers compile a shapes graph once into an immutable Dart object and run it against many data graphs, receiving either a fast pass/fail check or a detailed validation report naming violated constraints, focus nodes, and optional property paths or offending values within configured evaluation quotas—without network calls, third-party runtime dependencies, stack overflows, or unbounded memory/CPU consumption on hostile inputs.
*   **State of the Art and Current Limits:** Within `egm_rdf`, `package:rdf_dart` parses RDF syntaxes and checks open-world RDFS/datatype entailment consistency ([`package:rdf_dart/reasoner.dart`](../../packages/rdf_dart/lib/reasoner.dart)), while `package:jsonld` frames JSON-LD trees (`frameFromRdf`). Neither expresses closed-world domain constraints (`sh:minCount`, `sh:closed`, `sh:pattern`, `sh:or`, `sh:reifierShape`, `sh:lessThan`). Outside `egm_rdf`, existing SHACL 1.0 and 1.2 engines reside in Java (Apache Jena, RDF4J/TopBraid), Python (`pySHACL`), JavaScript/Node, or Rust runtimes that require external processes or FFI/JS bridges rather than executing natively across Dart VM, `dart2js`, and `dart2wasm`.
*   **New Approach:**
    1.  *Two-package ordering boundary with Dead-Code Elimination (DCE):* Expose W3C XSD 1.1 Part 2 partial and timeline comparison in `package:xsd` `1.2.0` as per-class instance methods (with zero central registry dispatcher), while keeping SPARQL 1.2 §17.3 relational operator dispatch (`<`, `<=`, `>`, `>=`) and cross-primitive numeric promotion inside `package:shacl` so web builds tree-shake unused Gregorian partial and 4-baseline mixed-duration comparators (verified under `dart compile js -O1`).
    2.  *Decoupled graph assembly and zero-retained-graph synchronous compilation:* Isolate Web Ontology Language (OWL) `owl:imports` / `owl:versionIRI` / `owl:incompatibleWith` resolution and opt-in `sh:shapesGraph` discovery in pre-compile `assembleShapesGraph` / `assembleShapesGraphAsync` helpers, and keep `ShapesGraph.compile` purely synchronous over an already-assembled `Graph`. Extract all validation-relevant schema structures at compile time so `ShapesGraph` retains **zero** raw RDF `Graph` references.
    3.  *Cycle-aware `O(1)`-stack 3-valued conformance engine and linear-time Thompson NFA regex execution:* Compute reverse cycle reachability at compile time so cycle-free combinator branches and remaining `conforms()` target assignments skip in `O(1)` per branch while cyclic shapes preserve normative Core §6.10.7 failure propagation and §6.10.8.3 `sh:someValue` failure suppression; memoize nested conformance checks across diamond shape Directed Acyclic Graphs (DAGs) with `O(1)` per-node `subtreeSize` result-quota accounting; and execute backreference-free XPath 3.1 `REGEX` patterns on a single built-in pure-Dart Thompson Non-Deterministic Finite Automaton (NFA) simulator in `O(|states| * |input|)` worst-case time (~6–8 KB Unicode block interval table and `< 400`-byte XPath `case-variant` delta table; `0 KB` bundled `General_Category` Unicode Character Database tables) to eliminate Regular Expression Denial of Service (ReDoS) backtracking.
    4.  *Two-barrel tree-shaking layout and additive `0.1.0` -> `0.2.0+` seams:* Keep `package:shacl/shacl.dart` free of RDF text codecs, `package:rdf_dart/reasoner.dart`, and `package:http`; isolate non-mutating RDFS/RDF entailment in opt-in `package:shacl/entailment.dart`; seal only closed Core grammars (`Shape` and 7-operator `ShaclPath`); leave `ShaclConstraint`, `ShaclTarget`, and `ShaclNodeExpression` unsealed; and classify non-Core triples deterministically across active unenabled `0.2.0+` hooks (`ShaclUnsupportedProfileException`), zero-triple empty expressions, and passive annotation metadata.
*   **Audience and Impact:**
    1.  *Backend RDF/JSON-LD/SPARQL services (`package:rdf_dart`, `package:jsonld`, `package:sparql`, `package:oxigraph`):* Gate untrusted graph writes, GSP `PUT`/`POST` payloads, and ingestion batches against compiled SHACL 1.2 Core schemas before persistence.
    2.  *Browser and WebAssembly Linked Data clients:* Run offline client-side graph validation with minimal bundle size (`0` linked RDF text codecs or RDFS reasoner code unless explicitly imported).
    3.  *Foundation for `0.2.0+` SHACL 1.2 suite:* Establishes stable public types and internal execution seams for `SHACL 1.2 Node Expressions`, `SHACL 1.2 Inference Rules`, `SHACL 1.2 SPARQL-Related Features`, `SHACL 1.2 Profiling`, and `SHACL 1.2 User Interfaces`.
*   **Risks and Payoffs:** Principal technical risks are (a) W3C SHACL 1.2 Working Draft and test-suite conformance edge cases across unreferenced blank-node fragments, passive extension metadata, zero-triple blank-node expressions, blank-node provenance vs. path unrolling, and asymmetric Core §6.7.1 failure propagation; (b) CPU/memory exhaustion on untrusted shapes and data graphs; and (c) SemVer lock-in ahead of `0.2.0+` specifications. Resolving these upfront delivers `174 / 174` W3C `sht:Core` conformance across all three Dart runtimes without breaking redesigns in `0.2.0+`.
*   **Resource and Bundle Cost:** `0` third-party runtime dependencies (`package:shacl` depends only on workspace siblings `iri`, `xsd: ^1.2.0`, and `rdf_dart`); `0` edits or breaking changes to `iri`, `rfc8785`, `rdf_dart`, `jsonld`, `sparql`, or `oxigraph`; `0` retained shapes-graph clone overhead on compiled `ShapesGraph`; zero caller `dataGraph` index mutation during opt-in `package:shacl/entailment.dart` validation; and tree-shakeable module boundaries across `dart2js` and `dart2wasm` with automated `dart compile js -O1` verification proving dead-code elimination of `RdfReasoner`, RDF text codecs, HTTP clients, and non-SPARQL `XsdG*` / 4-baseline `XsdDuration` ordering code when unused.
*   **Timeline and Phased Roadmap:** Executed across five incremental, independently verifiable phases:
    1.  *Phase 1 (`package:xsd` `1.2.0` — independent checkpoint):* `XsdOrdering`, timeline and partial ordering instance methods across all 9 XSD calendar/duration classes, and `XsdDecimal.toFloat32()`, verified across `xsd`, `rdf_dart`, `jsonld`, `sparql`, and VM-only `oxigraph` before [`packages/shacl`](../../packages/shacl/) is created;
    2.  *Phase 2 ([`packages/shacl`](../../packages/shacl/) foundation, vocabulary, quotas, diagnostics, Thompson NFA regex kernel, & SPARQL §17.3 term algebra):* Workspace wiring, collision-free `253`-term `ShaclIris`/`Shacl` + `OwlIris`/`Owl` catalogs, scrubbed `ShaclException` hierarchy, `ShaclQuotas`, XPath 3.1 Thompson NFA regex engine, SPARQL 1.2 §17.3 comparison kernel, and Tier 1 AST/report models;
    3.  *Phase 3 (Graph assembly & demand-driven §6.12 compiler):* `assembleShapesGraph` / `assembleShapesGraphAsync`, purely synchronous `O(1)`-stack Core §6.12 shapes compiler, 3-way non-Core disposition with 4-branch compile-time hook attribution, reverse out-degree cycle-reachability analysis, and pre-extracted `sh:closed` / `rdfs:subClassOf` tables;
    4.  *Phase 4 (Runtime validator, all 39 Core components, reports, & [entailment.dart](../../packages/shacl/lib/entailment.dart)):* `O(1)`-stack heap-frame evaluator, 7 target resolvers, set-deduplicated 7-operator path engine, 39 Core component validators, `ValidationReport` / `toGraph()`, and `package:shacl/entailment.dart`;
    5.  *Phase 5 (W3C `sht:Core` test generator, multi-runtime & DCE verification, and workspace docs):* Inlined 174-test W3C `sht:Core` generator (`sht-approved` and `sht-proposed` test tags, committed to git for offline execution) with rooted report isomorphism diffing, security/quota tests, `dart compile js -O1` tree-shaking smoke tests, and [README.md](../../packages/shacl/README.md) documentation.
*   **Metrics and Exams:**
    *   *Mid-implementation exams:*
        *   Phase 1 passes `package:xsd` unit tests (including `±14:00` indeterminate timezone boundaries, zoned month-end `gMonth`/`gYearMonth` day clamping, cross-timezone timeline equality vs. 7-property `==` inequality, unbounded-`BigInt` two-operand 4-baseline `XsdDuration` comparisons across `4,096`-scale fractional seconds, and single-step binary32 ties-to-even rounding) across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`, plus existing workspace test suites with `rdf_dart`'s `xsd: ^1.1.0` constraint unchanged.
        *   Phase 2 passes multi-runtime unit tests for SPARQL 1.2 §17.3 term ordering (including `> 2^53 - 1` `BigInt`/`XsdDecimal` exactness on `dart2js`, surrogate-adjusted Unicode scalar code-point string order, `NaN` and `indeterminate` rejection, and `date` vs. `dateTime` incomparability), XPath 3.1 `s`/`m`/`i`/`x`/`q` Thompson NFA execution (`[A-[B]]`, `#x0A`-only `m` anchors, `\p{Is...}` block intervals, closed `IsCategory` validation, XPath `case-variant` `i`-folding including `'ı'`, `'k'`/`U+212A`, and non-transitive Greek symbols, `maxRegexStates` `{m,n}` pre-unroll bounds, and `regexBackreference` rejection), and bounded fragment-preserving literal/credential/`Bidi_Control` exception scrubbing.
        *   Phase 3 passes compiler unit tests for Core §6.12 syntax rules (`108` fatal shapes-graph well-formedness rules with `syntaxRuleId` attribution plus `2` `SHOULD` warnings), Core §6.1 `^owl:versionIRI?/owl:imports` / `owl:incompatibleWith` cyclic and diamond deduplication, root `BlankNode` preservation, unreferenced malformed path ignoring (`path-unused-001`), passive `sh:declare` / `sh:rule` ignoring, and `ShaclUnsupportedProfileException` on active unenabled hooks.
        *   Phase 4 passes component, recursion/failure-propagation (Core §6.10.7 vs. §6.10.8.3), `>= 2,000`-depth heap-stack safety, diamond-DAG memoization (including `subtreeSize` `maxValidationResults` bounds on failing diamonds and linear chains under `includeDetails: true`), and non-mutating `package:shacl/entailment.dart` tests.
    *   *Final exams:* `0` issues under workspace `dart analyze --fatal-infos`, `dart format --output=none --set-exit-if-changed .`, and `dart doc --dry-run`; `0` generator drift under `dart run tool/generate_w3c_shacl_tests.dart --check`; `100%` pass rate across all `174` W3C `sht:Core` tests (`163` `sht-approved` + `11` `sht-proposed`) on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`; and `100%` pass rate on `dart compile js -O1` tree-shaking smoke tests confirming `package:shacl/shacl.dart` links zero reasoner, RDF text-codec, HTTP client, or non-SPARQL Gregorian/mixed-duration ordering code.

--------------------------------------------------------------------------------

## The Problem

Developers building Linked Data services, ingestion pipelines, and browser/Wasm applications on `egm_rdf` face six concrete technical problems that prevent declarative RDF 1.1 and RDF 1.2 validation today:

1.  **No Multi-Runtime Declarative Constraint Engine for RDF 1.1 and RDF 1.2 Graphs:**
    *   `package:rdf_dart` validates syntax and open-world RDFS/datatype consistency (`RdfReasoner`), where missing properties are never errors and extra properties are always permitted. Application APIs require closed-world structural validation: mandatory properties (`sh:minCount`), closed schemas (`sh:closed true` and SHACL 1.2 `sh:closed sh:ByTypes`), value ranges, regular-expression patterns, list integrity (`sh:memberShape`, `sh:uniqueMembers`, `sh:minListLength`, `sh:maxListLength`), conditional applicability (`sh:condition`), and RDF 1.2 triple-term reification rules (`sh:TripleTerm`, `sh:reifierShape`, `sh:reificationRequired`, and reifier-level `sh:severity`, `sh:message`, `sh:deactivated`).
    *   Without `package:shacl`, every `egm_rdf` consumer must hand-write imperative `Graph.match` validation logic that cannot consume standard W3C SHACL shapes graphs or emit interoperable `sh:ValidationReport` RDF graphs.
2.  **Mismatch Between `package:xsd` `1.1.0` Value Identity and XSD 1.1 / SPARQL 1.2 Ordering:**
    *   SHACL 1.2 Core value-range (`sh:minExclusive`, `sh:minInclusive`, `sh:maxExclusive`, `sh:maxInclusive`) and property-pair (`sh:lessThan`, `sh:lessThanOrEquals`) validators delegate to SPARQL 1.2 §17.3 `<`, `<=`, `>`, `>=`.
    *   `package:xsd` `1.1.0` implements `Comparable` only on `XsdDecimal`. Its nine calendar and duration classes (`XsdDateTime`, `XsdDate`, `XsdTime`, `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay`, `XsdGDay`, `XsdDuration`) implement XSD 1.1 7-property structural identity (`"2002-10-10T17:00:00Z" != "2002-10-10T12:00:00-05:00"`) required by `XsdValueKey` and `package:rdf_dart` D-entailment, without timeline comparison (where those two instants are equal on the timeline while zoned-vs-unzoned timestamps within `±14:00` are *indeterminate*). Meanwhile, `XsdDecimal` exposes only binary64 `toDouble()`, causing midpoint double-rounding if promoted to binary32 `xsd:float` via `double`, and `package:rdf_dart` re-exports [`package:xsd/xsd.dart`](../../packages/xsd/lib/xsd.dart) without a `show` filter, meaning unprefixed new exports in `package:xsd` would pollute downstream namespaces.
3.  **W3C SHACL 1.2 Core Specification and Test-Suite Edge Cases Break Naive Compilers and Report Serializers:**
    *   Auditing the 17 December 2026 Working Draft and all `174` `sht:Core` tests surfaces five conformance edge cases:
        *   *(a) Unreferenced malformed path triples and cyclic data lists in shapes graphs:* Official `sht:Core` test `path-unused-001` places detached, cyclic, and 1-item `sh:*Path` blank nodes in the shapes graph that no shape references, and self-hosted `<>` tests (`memberShape-001`) include cyclic data lists (`ex:list9`/`ex:list10`) in the same graph as shapes; global triple-level syntax scans falsely fail compilation.
        *   *(b) Passive extension metadata vs. active unenabled hooks:* `sht:Core` test `shacl-shacl` contains `sh:declare` SPARQL prefix metadata and object-position mentions (`sh:targetSubjectsOf ... sh:sparql`), self-contained ontology files declare `<> owl:imports <http://www.w3.org/ns/shacl#>`, dual `sh:ShapesGraph` + `sh:RulesGraph` ontologies carry passive `sh:rule` triples without `sh:entailment`, and `qualified-001` places `sh:qualifiedMinCount` / `sh:qualifiedMaxCount` / `sh:qualifiedValueShapesDisjoint "1"^^xsd:boolean` on a `NodeShape` without `sh:qualifiedValueShape`. Blanket rejection of extension vocabulary or orphan optional parameters fails approved Core tests, whereas silently skipping *active* unenabled hooks (`sh:sparql` on a shape, unhandled `sh:entailment`, non-empty blank-node/triple-term `evalExpr`) produces false-positive `sh:conforms true` reports.
        *   *(c) Bare blank-node target in `nodeKind-002`:* Approved `sht:Core` test `nodeKind-002` declares `sh:targetNode _:bob` on a blank node with zero outgoing triples; Core §5 defines only IRI and Literal constant expressions, whereas `SHACL 1.2 Node Expressions` §4.1.1 defines a zero-outgoing-triple blank node `[]` as `shnex:EmptyExpression` returning `()`.
        *   *(d) Asymmetric blank-node provenance (`sh:sourceShape` vs. `sh:resultPath`) and result multiplicity:* `personexample` requires validation results to preserve the exact root shapes-graph `BlankNode` identity in `sh:sourceShape` (which `Graph.mergeFrom` destroys if applied to the root graph), whereas `path-complex-002` (`sh:path ( _:pinv _:pinv )`) requires `sh:resultPath` to tree-unroll shared path blank nodes into fresh `BlankNode` instances per occurrence and per result, and `validation-reports/shared` requires preserving duplicate top-level results when a shared property shape is reached via multiple `sh:property` links.
        *   *(e) Asymmetric Core §6.7.1 failure propagation:* Under recursive `(shape, focusNode)` runtime cycle detection, `sh:and`, `sh:or`, and `sh:xone` (Core §6.10.7) must propagate a failure if *any* member shape fails (forbidding naive boolean short-circuiting across potentially cyclic branches), whereas `sh:someValue` (Core §6.10.8.3) must *suppress* a value-node failure whenever at least one sibling value node conforms (without ever suppressing resource/DoS quota aborts).
4.  **Quadratic/Exponential Graph Scans, Synchronous ReDoS, XPath `REGEX` Dialect Divergence, and Stack Overflow Vectors:**
    *   *(a) Native call-stack overflow:* Deep shape chains, cyclic RDF lists, or transitive paths (`*`, `+`) overflow tight browser JS/Wasm call stacks under recursive AST or graph evaluation.
    *   *(b) Diamond-DAG blowups:* Acyclic diamond shape DAGs (`S_i -> sh:and (S_{i+1} S_{i+1})`) and un-deduplicated sequence/transitive property paths trigger `O(2^D)` evaluation work or `2^D` tree-unrolled `sh:detail` report nodes.
    *   *(c) Quadratic graph scans:* Naive `sh:uniqueValuesFor`, `sh:closed sh:ByTypes`, and `sh:lessThan` cross-products degrade to `O(N^2)` full-graph scans.
    *   *(d) Synchronous ReDoS backtracking:* Host `dart:core` `RegExp` suffers exponential or polynomial backtracking on `^(a+)+$`, `a+a+a+a+a+a+b`, `(a{1,50}){1,50}b`, and backreferences, freezing a synchronous Dart isolate or browser tab on short strings.
    *   *(e) W3C XPath 3.1 vs. ECMA-262 `RegExp` divergence:* XPath 3.1 `REGEX` flags `q`/`x`, `[A-[B]]` character-class subtraction, `\p{IsBlockName}` block escapes, `#x0A`-only `m` anchors, `.` / `\s` / `\d` / `\w` / `\i` / `\c` escapes, and `fn:lower-case`/`fn:upper-case` `case-variant` rules (`'ı'` vs. `'i'`, non-transitive Greek symbols) diverge from ECMA-262 `RegExp`.
    *   *(f) Untrusted graph injection:* Automatically following `sh:shapesGraph` triples inside untrusted data graphs or unallowlisted `owl:imports` IRIs enables external schema injection and Server-Side Request Forgery (SSRF).
5.  **Memory Amplification, Live-View Mutation Races, Bundle Coupling, and PII Leakage:**
    *   `UnmodifiableGraphView` (`graph.asUnmodifiable()`) in `package:rdf_dart` is a live wrapper over a mutable `Graph`; retaining it inside compiled shapes risks post-compile mutation races, while defensively cloning imported ontologies or triggering lazy `_pos`/`_osp` secondary index materialization on a caller's `dataGraph` expands memory by `2x–3x`.
    *   Importing [`package:rdf_dart/reasoner.dart`](../../packages/rdf_dart/lib/reasoner.dart) or RDF text codecs inside `package:shacl/shacl.dart` defeats `dart2js`/`dart2wasm` tree-shaking for minimal web apps.
    *   Interpolating untrusted literals, unbounded composite paths/triple terms, or unredacted `?query`/`//userinfo@` IRIs into `ShaclException` or `toString()` outputs leaks secrets, Personally Identifiable Information (PII), and unescaped Unicode `Bidi_Control` characters into logs (SHACL 1.2 Core §6.15).
6.  **`0.1.0` -> `0.2.0+` Breaking-Change Traps Across Companion SHACL 1.2 Specifications:**
    *   SHACL 1.2 spans six companion specifications (`Node Expressions` including `Dynamic SHACL`, `Inference Rules`, `SPARQL-Related Features`, `Profiling`, `User Interfaces`, and `SPARQL 1.2 RL`), and `sh:` vocabulary terms include case-only collisions (`sh:Shape` vs. `sh:shape` vs. `sh:ShapeClass`, `sh:DataGraph` vs. `sh:dataGraph`, `sh:Severity` vs. `sh:severity`), `sh:ConstraintComponent` vs. `sh:ClassConstraintComponent`, `sh:namespace` vs. `ShaclIris.namespace`, and Dart reserved keywords (`sh:class`, `sh:in`, `sh:this`).
    *   Publicly sealing extensible AST interfaces (`ShaclConstraint`, `ShaclTarget`, `ShaclNodeExpression`), freezing a `hasMatch`-only public regex SPI before `0.2.0` `sparql:replace` capture-group support, typing `sh:deactivated` as a static `bool`, modeling `ShaclSeverity` as a closed 5-value Dart `enum`, locking placeholder `RdfTerm?` fields onto `ValidationResult` before blank-node subgraph deep-copy semantics land, or omitting `shapesGraph` from `ShaclEntailmentStrategy` would force SemVer-breaking API rewrites in `0.2.0+`.

--------------------------------------------------------------------------------

## Goals

*   **G1 — Additive `package:xsd` `1.2.0` Partial & Timeline Ordering (Independent Phase 1 Gate):** Ship W3C XSD 1.1 Part 2 partial/timeline ordering via tree-shakeable `compareTimelineTo` / `partialCompareTo` instance methods returning an `Xsd`-prefixed `XsdOrdering` enum across all nine XSD calendar and duration value classes (`XsdDateTime`, `XsdDate`, `XsdTime`, `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay`, `XsdGDay`, `XsdDuration`) plus single-step `XsdDecimal.toFloat32()`, preserving 7-property `==`/`hashCode`/`XsdValueKey`, external `XsdDatatype<T>` subclass compatibility, and `package:rdf_dart`'s `xsd: ^1.1.0` constraint.
*   **G2 — Complete W3C SHACL 1.2 Core (17 December 2026 WD) Coverage:** Implement all `39` Core constraint components (`38` Core §6.10 subsections; the `29` SHACL 1.0 Core components plus all `10` SHACL 1.2 Core additions), `7` target mechanisms (`sh:targetNode` with Core constant + package-internal zero-triple `shnex:EmptyExpression` `evalExpr`, `sh:targetClass`, implicit class targets including unified `sh:ShapeClass`, `sh:targetSubjectsOf`, `sh:targetObjectsOf`, `sh:targetWhere`, and explicit `sh:shape`), `7` property path operators, `sh:values` and `sh:defaultValue` Core `evalExpr`, RDF 1.2 reifier-level constraint annotations (`sh:severity` including `sh:Trace`/`sh:Debug`/custom IRIs, `sh:message`, `sh:deactivated` via `evalExpr`), `sh:condition`, `sh:conformanceDisallows`, `subClassOfInShapesGraph`, and demand-driven Core §6.12 shapes-graph well-formedness checking.
*   **G3 — `100%` W3C `sht:Core` Multi-Runtime Conformance:** Pass all `174` `sht:Core` tests (`163` `sht:approved` and `11` `sht:proposed`, tagged `sht-approved` and `sht-proposed` in [dart_test.yaml](../../packages/shacl/dart_test.yaml)) across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` using a git-committed generated W3C test suite and rooted report-isomorphism diff diagnostics.
*   **G4 — Zero-Third-Party, Tree-Shakeable Two-Barrel Package Layout With Zero Sibling Edits:** Restrict `package:shacl` runtime dependencies to `package:iri`, `package:xsd` (`^1.2.0`), and `package:rdf_dart` without modifying `iri`, `rfc8785`, `rdf_dart`, `jsonld`, `sparql`, or `oxigraph`. Ensure `package:shacl/shacl.dart` links zero RDF text codecs, zero `RdfReasoner` code, zero `package:http` code, and zero non-SPARQL `XsdG*` / 4-baseline mixed `XsdDuration` comparators under `dart compile js -O1`, while `package:shacl/entailment.dart` adapts `package:rdf_dart/reasoner.dart` (`{simple, rdf, rdfs}`) without mutating `dataGraph` or forcing secondary index builds on `dataGraph`.
*   **G5 — Decoupled Pre-Compile Graph Assembly & Purely Synchronous Zero-Retained-Graph AST:** Provide `assembleShapesGraph` / `assembleShapesGraphAsync` (resolving Core §6.1 `^owl:versionIRI?/owl:imports`, `owl:incompatibleWith`, and opt-in `dataGraph` `sh:shapesGraph` via fail-closed offline-by-default `Graph` loaders while preserving root `BlankNode` identity and standardizing imported blank nodes apart), purely synchronous `ShapesGraph.compile`, and synchronous whole-graph and targeted focus-node `validate` / `conforms`, retaining **zero** raw shapes `Graph` inside `ShapesGraph`.
*   **G6 — Deterministic `O(1)`-Stack Execution, Quotas, Linear-Time Thompson NFA Regex Execution, and Scrubbed Diagnostics:** Execute compilation and validation without recursive Dart call-stack growth; enforce compile and runtime `ShaclQuotas` (with quota breaches always throwing uncaught `ShaclQuotaException`); skip cycle-free combinator branches and remaining `conforms()` assignments in `O(1)` per branch while preserving Core §6.10.7 / §6.10.8.3 runtime `(shape, focusNode)` cycle failure semantics; execute backreference-free XPath 3.1 `sh:pattern` expressions on a single built-in pure-Dart Thompson NFA simulator bounded by `maxRegexStates` and metered by `maxEvaluationSteps` (rejecting `\1`–`\9` backreferences deterministically with `ShaclQuotaKind.regexBackreference`); and scrub all `ShaclException` / `ShaclWarning` / `toString()` outputs against literal PII, unbounded path/term amplification, IRI credentials/`?query` tokens (preserving `#LocalName` fragments even on `> 120`-code-unit IRIs), and `Bidi_Control` spoofing.
*   **G7 — Forward-Compatible `0.1.0` -> `0.2.0+` Extension Seams:** Seal only closed Core grammars (`Shape`, `ShaclPath`), leave `ShaclConstraint`, `ShaclTarget`, and `ShaclNodeExpression` unsealed, type `sh:targetNode`/`sh:deactivated`/`sh:values`/`sh:defaultValue` with `ShaclNodeExpression`, pass `ShaclEntailmentContext` into single-method `ShaclEntailmentStrategy.apply`, expose single-namespace collision-free `Shacl`/`ShaclIris` (`253` `sh:*` terms; `254` `const String` members on `ShaclIris` including `namespace`), `Owl`/`OwlIris`, and `ShaclEntailmentRegimes`/`ShaclEntailmentRegimeIris` catalogs, and fail closed with `ShaclUnsupportedProfileException` exclusively on active unenabled `0.2.0+` hooks.

--------------------------------------------------------------------------------

## Non-Goals

*   **NG1 — Non-Core `0.2.0+` SHACL 1.2 Profiles, Standalone `ent:D` Entailment, & Auxiliary `0.5.0+` UI/Incompleteness Readers:** Evaluating non-empty blank-node or `TripleTerm` `SHACL 1.2 Node Expressions` (`shnex:*` beyond package-internal zero-outgoing-triple `EmptyNodeExpression`, `sparql:*`, custom IRI functions, or `Dynamic SHACL` expression-valued parameters), `SHACL 1.2 Inference Rules` (`sh:TripleRule`, `sh:SPARQLRule`), `SHACL 1.2 SPARQL-Related Features` (`sh:sparql`, `sh:SPARQLTarget`, SPARQL validators), standalone `sh:entailment <http://www.w3.org/ns/entailment/D>` literal-value canonicalization, `SHACL 1.2 Profiling`, `SHACL 1.2 User Interfaces` metadata/form readers (`ShaclMetadataReader`) and Core §6.9.3.1 `DataIncompleteness` query views, or `SPARQL 1.2 RL` is out of scope for `0.1.0` (§6.9.3.1 and §6.11 IRI constants are included in `ShaclIris` / `Shacl`).
*   **NG2 — Speculative Asynchronous Validation Entry Points or Public Regex Plugin SPI in `0.1.0`:** Shipping `validateAsync` / `conformsAsync` before `0.4.0` introduces asynchronous `SparqlQueryExecutor` / `OxigraphStore` validators, or freezing a `hasMatch`-only public regex SPI (`ShaclRegexEngine`) before `0.2.0` `sparql:replace` capture-group requirements land, is excluded (both can be added non-breakingly in `0.2.0+`).
*   **NG3 — Programmatic Fluent Shape-Builder DSL or `SHACL-C` Codec:** Authoring a parallel Dart builder DSL for 39 constraint components or parsing/serializing experimental SHACL Compact Syntax (`SHACL-C`) is out of scope; callers author shapes in standard RDF (`Graph`, Turtle, TriG, JSON-LD).
*   **NG4 — Built-In HTTP Fetching or RDF Text Parsing Inside `package:shacl`:** `package:shacl` loaders operate strictly over decoded `Graph` instances; callers fetch bytes and decode Turtle/N-Triples/JSON-LD externally.
*   **NG5 — Coinductive Fixed-Point Recursion Dialect:** Polarity-stratified coinductive fixed-point evaluation for runtime `(shape, focusNode)` cycles is excluded from `0.1.0` in favor of deterministic Core §6.7.1 cycle failures.

--------------------------------------------------------------------------------

## Open Questions

*   None.

--------------------------------------------------------------------------------

## Critical User Journeys (CUJs)

### CUJ 1: Compiling a SHACL 1.2 Core Shapes Graph Once and Validating Untrusted RDF 1.2 Data Graphs

*   **Given:** A backend service or browser/Wasm app decodes a developer-authored SHACL 1.2 Core shapes `Graph` (using `sh:ShapeClass`, `sh:condition`, list constraints, `sh:closed sh:ByTypes`, and RDF 1.2 `sh:reifierShape` + reifier-level `sh:severity` / `sh:message` / `sh:deactivated`) and compiles it once synchronously via `ShapesGraph.compile(shapesGraph)`.
*   **When:** The application validates multiple incoming untrusted RDF 1.2 `dataGraph` payloads synchronously via `compiled.validate(dataGraph)` and `compiled.conforms(dataGraph)` (even after mutating or discarding the original `shapesGraph`), opts into `ValidationOptions(includeShapeAssignments: true)` when auditing target coverage, and serializes reports via `report.toGraph()`.
*   **Then:** Neither `dataGraph` nor `shapesGraph` is mutated; any `sh:shapesGraph` or `owl:imports` triples inside `dataGraph` are ignored during validation; `compiled.conforms(dataGraph)` skips remaining cycle-free target assignments in `O(1)` per assignment after the first disallowed violation and matches `report.conforms`; and `ValidationReport` exposes unmodifiable `List<ValidationResult>` entries, optional Core §6.9.1.5 `nodeAssignmentCount` / `assignments`, and `toGraph()` output with preserved root `sh:sourceShape` `BlankNode`s and freshly tree-unrolled `sh:resultPath` `BlankNode`s.

### CUJ 2: Assembling Versioned `owl:imports` Modules and Running Non-Mutating RDFS Entailment

*   **Given:** An enterprise shapes module imports versioned sub-modules via `owl:imports` / `owl:versionIRI` registered in an offline `InMemoryShapesGraphLoader`, and declares `sh:entailment <http://www.w3.org/ns/entailment/RDFS>`.
*   **When:** The caller resolves the import closure once with `final assembled = await assembleShapesGraphAsync(rootGraph, graphIri: rootIri, loader: loader.call)`, compiles synchronously via `final compiled = ShapesGraph.compile(assembled)`, and validates a `dataGraph` containing subclass instances and an ill-typed numeric literal `"twenty"^^xsd:integer` using `ValidationOptions(entailmentStrategy: RdfEntailmentStrategy.standard())` from `package:shacl/entailment.dart` (or passes `assumedEntailments: {ShaclEntailmentRegimes.rdfs}` when `dataGraph` was pre-saturated upstream).
*   **Then:** `assembleShapesGraphAsync` resolves Core §6.1 `^owl:versionIRI?/owl:imports` headers (pre-seeding `rootGraph`'s ontology identity so mutual cycles never re-import `rootGraph`), deduplicates diamond imports with OWL 2 §3.4 `owl:incompatibleWith` and named-series version-clash checking (including versioned vs. unversioned series clashes), preserves root `BlankNode`s while standardizing imported blank nodes apart, and passes an already-assembled `Graph` into `ShapesGraph.compile` without re-fetching imports; `RdfEntailmentStrategy` materializes RDFS-entailed triples into a separate `InMemoryGraph` without mutating `dataGraph` or forcing `_pos`/`_osp` index builds on `dataGraph`; and strict W3C `RdfReasoner.rdfs()` lets `"twenty"^^xsd:integer` reach `sh:DatatypeConstraintComponent` to emit a normal `ValidationResult` rather than aborting RDFS materialization.

### CUJ 3: Evaluating XSD 1.1 `±14:00` Indeterminate Timezones and SPARQL 1.2 Numeric Promotion Identically Across VM, JS, and Wasm

*   **Given:** A compiled `ShapesGraph` constrains timestamps with `sh:minInclusive "2002-10-10T12:00:00"^^xsd:dateTime` (unzoned) and `sh:minInclusive "2002-10-10T12:00:00-05:00"^^xsd:dateTime` (zoned), numeric bounds exceeding `2^53 - 1` (`xsd:integer` / `xsd:decimal`), and cross-primitive `sh:lessThan` comparisons mixing `xsd:decimal`, `xsd:float`, and `xsd:double`.
*   **When:** `validate(dataGraph)` runs across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Then:** Same-instant cross-timezone values (`"2002-10-10T17:00:00Z"` vs. `"2002-10-10T12:00:00-05:00"`) evaluate as timeline-equal (`<=` true) while preserving 7-property `XsdDateTime` `!=` identity in `package:xsd`; zoned-vs-unzoned values within `±14:00` return `XsdOrdering.indeterminate` and emit SHACL violations; `> 2^53 - 1` decimal/integer comparisons remain exact on `dart2js`; single-step `XsdDecimal.toFloat32()` avoids double-rounding on `decimal -> float` promotion; and unmapped SPARQL §17.3 pairs (`xsd:date` vs. `xsd:dateTime`, `xsd:gYear`, general `xsd:duration`, `NaN`) emit deterministic SHACL violations.

### CUJ 4: Containing Adversarial Recursion, Diamond DAGs, ReDoS Patterns, Unenabled Extensions, and PII Leakage

*   **Given:** A multi-tenant linter or validation endpoint processes untrusted shapes and data graphs containing:
    1.  A runtime `(shape, focusNode)` recursion cycle inside `sh:or` and `sh:someValue`;
    2.  A 30-level acyclic shape diamond, a 450-deep linear `sh:node` chain, and a `5,000 x 5,000` `sh:lessThan` quadratic Cartesian product;
    3.  Multi-quantifier `sh:pattern "^(a+)+$"` alongside backreference `sh:pattern "([a-z]+)\\1b"` and oversized `sh:pattern "(a{1,500}){1,500}"`;
    4.  An active `sh:sparql` constraint; and
    5.  Failing nodes carrying an overlong `> 120`-character IRI `https://user:secret@example.org/ontologies/2026/enterprise/department/customer/records/v1/schema?token=xyz#ProfileShape`, a `1,000`-step sequence path, and sensitive string literals with `Bidi_Control` characters.
*   **When:** `ShapesGraph.compile` and `validate` run under default `ShaclQuotas`, default `CompileOptions`, and `ValidationOptions(includeDetails: true)`.
*   **Then:**
    1.  Active `sh:sparql` fails compilation deterministically with `ShaclUnsupportedProfileException`.
    2.  `^(a+)+$` executes in `O(|states| * |input|)` worst-case time on the pure-Dart Thompson NFA (with transitions metered against `maxEvaluationSteps`), while `([a-z]+)\1b` and `(a{1,500}){1,500}` fail compilation with `ShaclQuotaException` (`regexBackreference` with `limit: 0, observed: 1`, and `maxRegexStates`).
    3.  Conforming 30-level diamonds and 450-deep linear chains complete in `O(D)` linear time without overcounting `maxValidationResults`, while failing 30-level diamonds under `includeDetails: true` trip `maxValidationResults` via per-node `subtreeSize` accounting before constructing `2^30` unrolled report nodes.
    4.  `maxEvaluationSteps` / `maxValidationResults` abort the quadratic `sh:lessThan` product with an uncaught `ShaclQuotaException` (never swallowed by `sh:someValue`), and unsuppressed runtime `(shape, focusNode)` cycles throw `ShaclEvaluationFailureException` with a `<= 64`-frame redacted trace.
    5.  Every exception/`toString()` output masks `//userinfo@`, strips `?token=xyz` while preserving `#ProfileShape` past `120` code units, caps composite path/term excerpts to `<= 256` code units, escapes `Bidi_Control`, and replaces literal values with `<redacted-literal^^datatypeIri>`.

### CUJ 5: Running All 174 W3C `sht:Core` Conformance Tests Offline and Verifying Web Dead-Code Elimination

*   **Given:** Any contributor or Continuous Integration (CI) runner checks out a fresh git clone of `egm_rdf` (even when the git-ignored [`specs/`](../../specs/) directory is absent, because generated [`packages/shacl/test/w3c_core_test.dart`](../../packages/shacl/test/w3c_core_test.dart) is committed to git and excluded only from published `pub.dev` tarballs via [.pubignore](../../packages/shacl/.pubignore)).
*   **When:** They run `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` inside [`packages/xsd`](../../packages/xsd/) and [`packages/shacl`](../../packages/shacl/) (and `dart run tool/generate_w3c_shacl_tests.dart --check` whenever [`specs/`](../../specs/) is populated locally).
*   **Then:** All `174` generated `sht:Core` tests (`163` tagged `sht-approved`, `11` tagged `sht-proposed`, filterable via `-t sht-approved` or `-x sht-proposed`) pass rooted graph isomorphism (skolemizing non-manifest shared input `BlankNode`s exclusively in `sh:focusNode`, `sh:value`, and `sh:sourceShape`) against W3C `mf:result` reports across all three runtimes, and [tree_shaking_smoke_test.dart](../../packages/shacl/test/tree_shaking_smoke_test.dart) verifies via `dart compile js -O1` that importing `package:shacl/shacl.dart` links zero `RdfReasoner`, RDF text-codec, HTTP, or non-SPARQL Gregorian/mixed-duration ordering code.

--------------------------------------------------------------------------------

## Technical Plan (Architecture)

### 1. Workspace Dependency Graph, Two-Barrel Layout, and Acyclic Module Architecture

Milestone 1 extends [`packages/xsd`](../../packages/xsd/) (`1.1.0` -> `1.2.0`) and adds [`packages/shacl`](../../packages/shacl/) (`0.1.0`) to the root workspace [`pubspec.yaml`](../../pubspec.yaml) while keeping [`packages/rdf_dart/pubspec.yaml`](../../packages/rdf_dart/pubspec.yaml)'s `xsd: ^1.1.0` dependency constraint unchanged (and touching zero files in `iri`, `rfc8785`, `rdf_dart`, `jsonld`, `sparql`, or `oxigraph`) so `package:xsd` `1.2.0` can be released, tested, and reverted independently of `package:shacl`.

```mermaid
flowchart TD
    IRI["package:iri (^1.0.0)"]
    XSD["package:xsd (^1.2.0) - XsdOrdering + toFloat32()"]
    RDFCore["package:rdf_dart/rdf_dart.dart (^0.5.0) - RdfTerm, Graph, diagnostics"]
    RDFReasoner["package:rdf_dart/reasoner.dart - RdfReasoner (Simple, D, RDF, RDFS)"]
    ShaclCore["package:shacl/shacl.dart (0.1.0) - Assembly, compiler, AST, validator, reports"]
    ShaclEntail["package:shacl/entailment.dart (0.1.0) - RdfEntailmentStrategy + ShaclEntailmentRegimes"]

    IRI --> RDFCore
    XSD --> RDFCore
    RDFCore --> RDFReasoner
    IRI --> ShaclCore
    XSD --> ShaclCore
    RDFCore --> ShaclCore
    ShaclCore --> ShaclEntail
    RDFReasoner --> ShaclEntail
```

Inside [`packages/shacl/lib/`](../../packages/shacl/lib/), imports form a strict four-tier Directed Acyclic Graph (DAG) with zero upward references across any tier boundary:

*   **Tier 0 — Foundation, Vocabularies, Quotas & Diagnostics ([`lib/src/vocab/`](../../packages/shacl/lib/src/vocab/), [`lib/src/diagnostics.dart`](../../packages/shacl/lib/src/diagnostics.dart), [`lib/src/quotas.dart`](../../packages/shacl/lib/src/quotas.dart)):** Depends only on `package:iri`, `package:xsd`, and [`package:rdf_dart/rdf_dart.dart`](../../packages/rdf_dart/lib/rdf_dart.dart). Zero Tier 1, Tier 2, or Tier 3 imports.
*   **Tier 1 — Immutable Models, Exceptions & Kernels ([`lib/src/model/shacl_ast.dart`](../../packages/shacl/lib/src/model/shacl_ast.dart), [`lib/src/model/validation_report.dart`](../../packages/shacl/lib/src/model/validation_report.dart), [`lib/src/exception.dart`](../../packages/shacl/lib/src/exception.dart), [`lib/src/kernel/sparql_term_algebra.dart`](../../packages/shacl/lib/src/kernel/sparql_term_algebra.dart), [`lib/src/kernel/xpath_regex.dart`](../../packages/shacl/lib/src/kernel/xpath_regex.dart)):** Acyclic within Tier 1 ([exception.dart](../../packages/shacl/lib/src/exception.dart) imports `ShaclPath` from `model/`, and `kernel/` imports exceptions from [exception.dart](../../packages/shacl/lib/src/exception.dart); `model/` imports neither [exception.dart](../../packages/shacl/lib/src/exception.dart) nor `kernel/`): immutable AST, `CompileOptions`, and report data classes (`Shape`, `ShaclPath`, `ShaclTarget`, `ShaclConstraint`, `ShaclNodeExpression`, `ShaclSeverity`, `CompileOptions`, `ValidationReport`, `ValidationResult`, `ShapeAssignment`), closed `sealed class ShaclException` hierarchy (with `ShaclEvaluationFrame` accepting `ShaclPath?`), pure SPARQL 1.2 §17.3 RDF term comparison and numeric-promotion kernel, and XPath 3.1 `REGEX` parser + Thompson NFA simulator. Depends only on Tier 0; zero imports from Tier 2 or Tier 3.
*   **Tier 2 — Pre-Compile Assembly, Core §6.12 Compiler & Synchronous Validator ([`lib/src/assembly/`](../../packages/shacl/lib/src/assembly/), [`lib/src/compiler/`](../../packages/shacl/lib/src/compiler/), [`lib/src/validator/`](../../packages/shacl/lib/src/validator/)):**
    *   `assembly/` implements `assembleShapesGraph` / `assembleShapesGraphAsync` and `InMemoryShapesGraphLoader` (depending only on Tier 0 and [`lib/src/exception.dart`](../../packages/shacl/lib/src/exception.dart), with zero `model/`, `kernel/`, `compiler/`, `validator/`, or Tier 3 imports).
    *   `compiler/` implements iterative Core §6.12 syntax validation, 3-way non-Core disposition with 4-branch compile-time hook attribution, paired source/sink peeling for `maxCompileDepth` and `mayProduceFailure`, and pre-extraction of shapes-graph `rdfs:subClassOf` edges and `sh:closed` allowed-property maps (depending only on Tier 0 and Tier 1).
    *   `validator/` defines `ShaclEntailmentContext`, `ShaclEntailmentStrategy`, `ValidationOptions`, and `ShapesGraph`, plus the synchronous `O(1)`-stack heap-frame evaluator, 7 target resolvers, set-deduplicated 7-operator path engine, and all 39 Core constraint validators (depending one-way on `compiler/`, Tier 1, and Tier 0; zero imports from Tier 3).
*   **Tier 3 — Opt-In Entailment Barrel ([`lib/entailment.dart`](../../packages/shacl/lib/entailment.dart), [`lib/src/entailment/`](../../packages/shacl/lib/src/entailment/)):** The *only* layer importing [`package:rdf_dart/reasoner.dart`](../../packages/rdf_dart/lib/reasoner.dart). Implements `ShaclEntailmentRegimeIris` / `ShaclEntailmentRegimes` and `RdfEntailmentStrategy`.

### 2. Phase 1 Foundation: W3C XSD 1.1 Partial & Timeline Ordering in `package:xsd` `1.2.0`

`package:xsd` `1.1.0` defines `operator ==`, `hashCode`, and [`XsdValueKey`](../../packages/xsd/lib/src/value_key.dart) using W3C XSD 1.1 7-property structural identity (`"2002-10-10T17:00:00Z" != "2002-10-10T12:00:00-05:00"` because timezone offsets `0` and `-300` differ). Because [`package:rdf_dart/rdf_dart.dart`](../../packages/rdf_dart/lib/rdf_dart.dart) re-exports [`package:xsd/xsd.dart`](../../packages/xsd/lib/xsd.dart) without a `show` filter and [`XsdDatatype<T>`](../../packages/xsd/lib/src/datatype.dart) is an `abstract base class`, `package:xsd` `1.2.0` enforces four invariants:

1.  **Unchanged `==` / `hashCode` / `XsdValueKey` & Non-`Comparable` Partial Types:** None of the nine calendar or duration value classes implement `Comparable<T>` or boolean `<`/`<=`/`>`/`>=` operators (which would violate `Set`/`Map` trichotomy on `indeterminate` values and conflict with 7-property `==`).
2.  **`Xsd`-Prefixed Four-Valued Ordering Enum ([`lib/src/ordering.dart`](../../packages/xsd/lib/src/ordering.dart), exported from [`package:xsd/xsd.dart`](../../packages/xsd/lib/xsd.dart)):**
    *   `enum XsdOrdering { less, equal, greater, indeterminate }` with boolean getters `isLess`, `isLessOrEqual`, `isEqual`, `isGreater`, `isGreaterOrEqual`, `isDeterminate`, and `isIndeterminate`.
3.  **Tree-Shakeable Instance Methods Across All 9 Calendar and Duration Value Classes (Zero Central Dispatcher):**
    *   `XsdDateTime.compareTimelineTo(XsdDateTime other)` ([`xsd_date_time.dart`](../../packages/xsd/lib/src/values/xsd_date_time.dart)), `XsdDate.compareTimelineTo(XsdDate other)`, `XsdTime.compareTimelineTo(XsdTime other)`, `XsdGYear.compareTimelineTo(XsdGYear other)`, `XsdGYearMonth.compareTimelineTo(XsdGYearMonth other)`, `XsdGMonth.compareTimelineTo(XsdGMonth other)`, `XsdGMonthDay.compareTimelineTo(XsdGMonthDay other)`, and `XsdGDay.compareTimelineTo(XsdGDay other)` ([`xsd_calendar_partials.dart`](../../packages/xsd/lib/src/values/xsd_calendar_partials.dart)) implement W3C XSD 1.1 Part 2 §3.3.7.1, §D.2.1, and §E.3.4 `dateTime` / `timeOnTimeline` comparison using the normative reference fill-in components (`1972-12-31` leap-year baseline for `time`, `gMonthDay`, and `gDay`; `month = 12, day = 31` for `gYear`; and `day = daysInCalendarMonth(effectiveYear, month)` via [`calendar_kernel.dart`](../../packages/xsd/lib/src/calendar_kernel.dart) when `day` is absent and `month` is present on `gYearMonth` and `gMonth` [`effectiveYear = 1972`], clamping `--02` to `1972-02-29` and `--04` to `1972-04-30`):
        *   *Identical-timezone and year-gap fast paths:* Direct lexicographical field comparison when both timezone offsets are identical (`null` or equal minutes), and direct 53-bit `year` comparison when `|yearA - yearB| > 1` on `XsdDateTime`, `XsdDate`, `XsdGYear`, and `XsdGYearMonth` (since `±14:00` can never bridge more than one calendar day across a year boundary).
        *   *UTC timeline normalization & `±14:00` cushion:* Zoned operands normalize to UTC epoch time via [`daysFromUnixEpoch`](../../packages/xsd/lib/src/calendar_kernel.dart). When both operands are zoned, return `less`, `equal`, or `greater`. When exactly one operand is unzoned, compare the zoned instant against `[unzoned - 840 min, unzoned + 840 min]` per XSD 1.1 Part 2 §3.3.7.1 and §E.3.4, returning `less` strictly below `unzoned - 840 min`, `greater` strictly above `unzoned + 840 min`, and `indeterminate` anywhere inside or touching `±840` minutes. The five `XsdG*` classes delegate through a distinct package-internal `compareXsdGregorianPartialTimeline` helper so web DCE tests can verify its elimination directly.
    *   `XsdDuration.partialCompareTo(XsdDuration other)` ([`xsd_duration.dart`](../../packages/xsd/lib/src/values/xsd_duration.dart)) implements W3C XSD 1.1 Part 2 §3.3.6.1 and §E.3.3:
        *   *Total-order fast path:* Direct `months.compareTo(other.months)` when both `seconds` are zero, or `seconds.compareTo(other.seconds)` when `months == other.months`.
        *   *Unbounded-`BigInt` 4-baseline comparison (`compareXsdDurationFourBaselines`):* Adds `this` and `other` to each of the four W3C reference instants (`1696-09-01T00:00:00Z`, `1697-02-01T00:00:00Z`, `1903-03-01T00:00:00Z`, `1903-07-01T00:00:00Z`) using unbounded `BigInt` whole- and scale-aligned fractional-second arithmetic (converting `BigInt.from(months)` before adding `refYear * 12` to avoid 53-bit `dart2js` integer overflow), returning `less`, `equal`, or `greater` iff all four baselines agree and `indeterminate` otherwise. Direct `BigInt` arithmetic handles non-linear month-to-day boundaries (`P2M` vs. `P1M + P31D` at `1696-09-01`) and spans up to `4,118` digits (`|months| <= XsdDuration.maxSafeMonths` [`2^53 - 1`, matching `kMaxSafeCalendarYear` in [`calendar_kernel.dart`](../../packages/xsd/lib/src/calendar_kernel.dart)] combined with `seconds.scale <= 4,096`), exceeding [`XsdDecimal`](../../packages/xsd/lib/src/values/xsd_decimal.dart)'s `4,096`-significant-digit cap without instantiating `XsdDateTime` or `XsdDecimal`.
4.  **Single-Step Binary32 Promotion (`XsdDecimal.toFloat32()`):**
    *   Add `double toFloat32()` on [`XsdDecimal`](../../packages/xsd/lib/src/values/xsd_decimal.dart) reusing existing single-step 24-bit IEEE-754 ties-to-even `xsd:float` decoding in [`float_kernel.dart`](../../packages/xsd/lib/src/float_kernel.dart) (requiring zero edits to [`float_kernel.dart`](../../packages/xsd/lib/src/float_kernel.dart) and preserving exact binary32 overflow at `>= (2 - 2^-24) * 2^127` while values in `(kFloat32Max, (2 - 2^-24) * 2^127)` round to finite `±kFloat32Max`).

### 3. Public API Contracts, Forward-Compatible Dart 3 AST, and Collision-Free Vocabularies

#### 3.1 Core Entry Points, Options, and Pre-Compile Assembly (`package:shacl/shacl.dart`)

```dart
typedef SyncShapesGraphLoader = LoadedShapesGraph Function(Iri iri);
typedef AsyncShapesGraphLoader = FutureOr<LoadedShapesGraph> Function(Iri iri);

final class LoadedShapesGraph {
  const LoadedShapesGraph(this.graph, {this.resolvedGraphIri});
  final Graph graph;
  final Iri? resolvedGraphIri;
}

final class InMemoryShapesGraphLoader {
  InMemoryShapesGraphLoader([Map<Iri, Graph> graphs = const <Iri, Graph>{}]);
  LoadedShapesGraph call(Iri iri);
  SyncShapesGraphLoader withSyncFallback(SyncShapesGraphLoader fallback);
  AsyncShapesGraphLoader withAsyncFallback(AsyncShapesGraphLoader fallback);
}

LoadedShapesGraph offlineSyncShapesGraphLoader(Iri iri);
FutureOr<LoadedShapesGraph> offlineAsyncShapesGraphLoader(Iri iri);

Graph assembleShapesGraph(
  Graph rootShapesGraph, {
  Iri? graphIri,
  Graph? dataGraph,
  bool includeDataGraphShapesGraph = false,
  SyncShapesGraphLoader loader = offlineSyncShapesGraphLoader,
  ShaclQuotas quotas = ShaclQuotas.defaults,
  ShaclWarningCallback? onWarning,
});

Future<Graph> assembleShapesGraphAsync(
  Graph rootShapesGraph, {
  Iri? graphIri,
  Graph? dataGraph,
  bool includeDataGraphShapesGraph = false,
  AsyncShapesGraphLoader loader = offlineAsyncShapesGraphLoader,
  ShaclQuotas quotas = ShaclQuotas.defaults,
  ShaclWarningCallback? onWarning,
});

final class CompileOptions {
  const CompileOptions({
    this.quotas = ShaclQuotas.defaults,
    this.onWarning,
  });
  final ShaclQuotas quotas;
  final ShaclWarningCallback? onWarning;
}

final class ValidationOptions {
  const ValidationOptions({
    this.conformanceDisallows,
    this.subClassOfInShapesGraph = false,
    this.entailmentStrategy,
    this.assumedEntailments = const <IriTerm>{},
    this.includeDetails = false,
    this.includeShapeAssignments = false,
    this.includeShapesGraphWellFormed = false,
    this.includeDefaultMessages = false,
    this.quotas = ShaclQuotas.defaults,
  });
  final Set<ShaclSeverity>? conformanceDisallows;
  final bool subClassOfInShapesGraph;
  final ShaclEntailmentStrategy? entailmentStrategy;
  final Set<IriTerm> assumedEntailments;
  final bool includeDetails;
  final bool includeShapeAssignments;
  final bool includeShapesGraphWellFormed;
  final bool includeDefaultMessages;
  final ShaclQuotas quotas;
}

final class ShapesGraph {
  static ShapesGraph compile(
    Graph shapesGraph, {
    CompileOptions options = const CompileOptions(),
  });
  List<Shape> get shapes;
  Shape? shapeById(RdfSubject id);
  Set<IriTerm> get entailmentRegimes;

  ValidationReport validate(
    Graph dataGraph, {
    ValidationOptions options = const ValidationOptions(),
  });
  bool conforms(
    Graph dataGraph, {
    ValidationOptions options = const ValidationOptions(),
  });
  ValidationReport validateNode(
    Graph dataGraph,
    RdfTerm focusNode, {
    RdfSubject? shapeId,
    ValidationOptions options = const ValidationOptions(),
  });
  bool conformsNode(
    Graph dataGraph,
    RdfTerm focusNode, {
    RdfSubject? shapeId,
    ValidationOptions options = const ValidationOptions(),
  });
}
```

*   **Uniform Core §6.1 `H(G, u)` Assembly & OWL 2 §3.4 Conflict Rules:**
    *   `InMemoryShapesGraphLoader` snapshots its input `Map<Iri, Graph>` at construction, indexing each registered `Graph` by its primary map-key `Iri` (`resolvedGraphIri: primaryIri`) and any `(?ont, owl:versionIRI, ?ver)` `IriTerm` triple (throwing `ArgumentError` if two distinct primary graphs declare the same `owl:versionIRI`, returning `LoadedShapesGraph(graph, resolvedGraphIri: primaryIri)` on `owl:versionIRI` matches, and throwing `ShaclImportsException` on unknown IRIs; `withSyncFallback` and `withAsyncFallback` probe the internal registry directly and delegate to `fallback(iri)` strictly on lookup miss without catching `fallback`'s exceptions; `offlineSyncShapesGraphLoader` and `offlineAsyncShapesGraphLoader` always throw `ShaclImportsException`).
    *   For any graph `G` loaded at effective IRI `u = loaded.resolvedGraphIri ?? requestedIri` (or `graphIri` on `rootShapesGraph`), active ontology-header subjects are `H(G, u) = {IriTerm(u)} ∪ {s in RdfSubject | (s, owl:versionIRI, IriTerm(u)) in G}` per Core §6.1 `^owl:versionIRI?/owl:imports` when `u != null` (also probing `IriTerm(requestedIri)` and `{s in RdfSubject | (s, owl:versionIRI, IriTerm(requestedIri)) in G}` whenever `requestedIri != null && requestedIri != u`, so anonymous `BlankNode` ontology headers matched via `InMemoryShapesGraphLoader`'s `owl:versionIRI` index retain their active header triples), and all `G.subjects` when `u == null` (`rootShapesGraph` with `graphIri == null`). Objects of `owl:imports`, `owl:versionIRI`, and `owl:incompatibleWith` on `H(G, u)` must be `IriTerm`s (`ShaclImportsException` otherwise), and at most one `owl:versionIRI` may appear per ontology header subject (`ShaclImportsException` otherwise). When `includeDataGraphShapesGraph: true`, `(?dg, sh:shapesGraph, ?sg)` triples in `dataGraph` are also queued (enforcing Core §6.12 `shapesGraph-nodeKind` via `ShaclImportsException`; when `false` and `dataGraph` contains `sh:shapesGraph` triples, `ShaclWarningCode.ignoredDataGraphShapesGraph` is emitted to `onWarning`).
    *   Before resolving imports, `assembleShapesGraph*` checks `rootShapesGraph.length <= quotas.maxTotalShapesTriples` (`ShaclQuotaKind.maxTotalShapesTriples`) and pre-seeds the visited document table from `rootShapesGraph` with `graphIri` (when non-null) and every active named `(O, V?)` ontology header in `H(rootShapesGraph, graphIri)` (`O is IriTerm` typed `owl:Ontology` / `sh:ShapesGraph` or carrying `owl:imports` / `owl:versionIRI` / `owl:incompatibleWith`, paired with its optional `owl:versionIRI` `V?`). Imports are resolved transitively (metering `maxImports`, `maxImportDepth`, and cumulative scanned triples `|rootShapesGraph| + sum(|G_i|) <= quotas.maxTotalShapesTriples` prior to `mergeFrom`). Whenever a loaded document matches an already-visited `requestedIri`, `u`, or `(O, V?)` identity, merging is skipped (preventing cyclic root re-import and `BlankNode` shape duplication). Across distinct loaded documents, named `IriTerm` ontology headers (exempting anonymous `BlankNode` ontology headers so distinct anonymous modules never collide) are checked for two OWL 2 §3.4 conflicts (`ShaclImportsException`): (1) `owl:incompatibleWith` matching any active `O` or `V` IRI in the closure, and (2) two distinct documents sharing named ontology series `O` with unequal version IRIs `V1 != V2` (including `V1 != null && V2 == null`). If zero external documents are merged, `rootShapesGraph` is returned directly without copying; otherwise `rootShapesGraph.triples` are copied via `addAll` (preserving root `BlankNode` identity) and each distinct imported module is merged once via `mergeFrom` (standardizing imported `BlankNode`s apart).
*   **Option & Entry-Point Semantics:**
    *   `ValidationOptions.conformanceDisallows == null` defaults directly to `ShaclSeverity.defaultDisallowed` (`{violation, warning, info}`) per Core §6.9.1.2 without scanning `shapesGraph` (`sh:conformanceDisallows` has `rdfs:domain sh:ValidationReport`).
    *   `ValidationOptions.includeDefaultMessages` (`false` by default) controls whether `ValidationReport.toGraph()` synthesizes a zero-PII fallback `sh:resultMessage` literal (`'Constraint violated (${result.sourceConstraintComponent.value})'`) whenever `ValidationResult.resultMessages` (which always contains only declared `sh:message` literals) is empty.
    *   *Core §6.4 `ValidationOptions.subClassOfInShapesGraph` (`false` by default):* When `false`, `rdfs:subClassOf*` queries for class targets, `sh:class`, and `sh:rootClass` traverse `dataGraph` `rdfs:subClassOf` triples only; when `true`, they traverse the union of pre-extracted shapes-graph `rdfs:subClassOf` edges and `dataGraph` `rdfs:subClassOf` triples. Per Core §6.10.9.1 and §3.1.7, `sh:closed sh:ByTypes` and `sh:condition` class-shape superclass expansion always use shapes-graph `rdfs:subClassOf` edges exclusively.
    *   `ShapesGraph.compile` is purely synchronous over an already-assembled `Graph` (never dereferencing `owl:imports`), enforces `shapesGraph.length <= options.quotas.maxTotalShapesTriples` at entry, checks graph-level `entailment-nodeKind` (populating unmodifiable `entailmentRegimes` from all `(?s, sh:entailment, ?o)` triples) and `dataGraph-nodeKind` (Core §6.6 `sh:dataGraph`), exposes all discovered shapes (including inline anonymous blank-node shapes and deactivated shapes) in deterministic discovery order via unmodifiable `shapes` and `O(1)` `shapeById`, and guarantees `conforms == validate.conforms` for all runs that do not breach `ShaclQuotas`.
    *   `validateNode` / `conformsNode`: when `shapeId != null`, throws `ArgumentError.value(shapeId, 'shapeId', ...)` if `shapeById(shapeId) == null` and otherwise validates `focusNode` against that shape (if not deactivated, recording `ShapeAssignment(focusNode: focusNode, sourceShape: shapeId)` when `includeShapeAssignments: true` and keeping `sh:uniqueValuesFor` anchored to `targetNodes(S)` per Core §6.10.9.5); when `shapeId == null`, validates `focusNode` strictly against active shapes whose declared targets match `focusNode` or whose **IRI** `sIri` (`sIri is IriTerm`, enforcing `shape-nodeKind`) appears in `(focusNode, sh:shape, sIri)` in `dataGraph`.

#### 3.2 Closed-Grammar Sealing & `0.2.0+`-Ready AST, Severity, and Report Types

```dart
sealed class Shape {
  RdfSubject get id;
  List<ShaclTarget> get targets;
  List<Shape> get conditions;
  List<ShaclConstraint> get constraints;
  ShaclSeverity get severity;
  List<Literal> get messages;
  ShaclNodeExpression? get deactivated;
  bool get isStaticallyDeactivated;
}

final class NodeShape extends Shape { /* library-private ._(...) + package-internal builder */ }

final class PropertyShape extends Shape {
  /* library-private ._(...) + package-internal builder */
  final ShaclPath path;
  final ShaclNodeExpression? values;
  final ShaclNodeExpression? defaultValue;
}

sealed class ShaclPath {
  const ShaclPath();
  RdfSubject materializeInto(Graph targetGraph);
}
final class PredicatePath extends ShaclPath {
  const PredicatePath(this.predicate);
  final IriTerm predicate;
}
final class SequencePath extends ShaclPath {
  SequencePath(Iterable<ShaclPath> members); // List.unmodifiable; ArgumentError if < 2
  final List<ShaclPath> members;
}
final class AlternativePath extends ShaclPath {
  AlternativePath(Iterable<ShaclPath> members); // List.unmodifiable; ArgumentError if < 2
  final List<ShaclPath> members;
}
final class InversePath extends ShaclPath {
  const InversePath(this.elt);
  final ShaclPath elt;
}
final class ZeroOrMorePath extends ShaclPath {
  const ZeroOrMorePath(this.elt);
  final ShaclPath elt;
}
final class OneOrMorePath extends ShaclPath {
  const OneOrMorePath(this.elt);
  final ShaclPath elt;
}
final class ZeroOrOnePath extends ShaclPath {
  const ZeroOrOnePath(this.elt);
  final ShaclPath elt;
}

abstract interface class ShaclConstraint {
  IriTerm get constraintComponent;
  ShaclSeverity? get severityOverride;
  List<Literal> get messageOverrides;
  List<ShaclNodeExpression> get deactivatedOverrides;
}

abstract interface class ShaclTarget {}
final class NodeTarget implements ShaclTarget {
  const NodeTarget(this.expression);
  final ShaclNodeExpression expression;
}
final class ClassTarget implements ShaclTarget {
  const ClassTarget(this.classIri, {required this.isImplicit});
  final IriTerm classIri;
  final bool isImplicit;
}
final class SubjectsOfTarget implements ShaclTarget {
  const SubjectsOfTarget(this.predicate);
  final IriTerm predicate;
}
final class ObjectsOfTarget implements ShaclTarget {
  const ObjectsOfTarget(this.predicate);
  final IriTerm predicate;
}
final class WhereTarget implements ShaclTarget {
  const WhereTarget(this.shape);
  final Shape shape;
}

abstract interface class ShaclNodeExpression {
  IriTerm get functionIri;
}
final class IriNodeExpression implements ShaclNodeExpression {
  const IriNodeExpression(this.iri);
  final IriTerm iri;
  @override
  IriTerm get functionIri => Shacl.iriExpression;
}
final class LiteralNodeExpression implements ShaclNodeExpression {
  const LiteralNodeExpression(this.literal);
  final Literal literal;
  @override
  IriTerm get functionIri => Shacl.literalExpression;
}

final class ShaclSeverity {
  const ShaclSeverity.custom(this.iri);
  final IriTerm iri;
  static final ShaclSeverity violation = ShaclSeverity.custom(Shacl.severityViolation);
  static final ShaclSeverity warning = ShaclSeverity.custom(Shacl.severityWarning);
  static final ShaclSeverity info = ShaclSeverity.custom(Shacl.severityInfo);
  static final ShaclSeverity debug = ShaclSeverity.custom(Shacl.severityDebug);
  static final ShaclSeverity trace = ShaclSeverity.custom(Shacl.severityTrace);
  static final Set<ShaclSeverity> defaultDisallowed =
      Set<ShaclSeverity>.unmodifiable(<ShaclSeverity>{violation, warning, info});
  static final Set<ShaclSeverity> violationsOnly =
      Set<ShaclSeverity>.unmodifiable(<ShaclSeverity>{violation});
}

final class ShapeAssignment {
  const ShapeAssignment({required this.focusNode, required this.sourceShape});
  final RdfTerm focusNode;
  final RdfSubject sourceShape;
}

final class ValidationReport {
  /* library-private ._(...) + package-internal builder */
  final bool conforms;
  final Set<ShaclSeverity> conformanceDisallows;
  final bool isDefaultConformanceDisallows;
  final List<ValidationResult> results;
  Iterable<ValidationResult> get disallowedResults;
  final bool? shapesGraphWellFormed;
  final int? nodeAssignmentCount;
  final List<ShapeAssignment>? assignments;
  Graph toGraph();
}

final class ValidationResult {
  /* library-private ._(...) + package-internal builder */
  final RdfTerm focusNode;
  final ShaclPath? resultPath;
  final RdfTerm? value;
  final RdfSubject? sourceShape;
  final IriTerm sourceConstraintComponent;
  final ShaclSeverity resultSeverity;
  final List<Literal> resultMessages;
  final List<ValidationResult> details;
  String diagnosticSummary();
}
```

*   **AST & Report Invariants:**
    *   `NodeShape`, `PropertyShape`, `ValidationReport`, and `ValidationResult` hide their constructors via library-private `._(...)` constructors paired with unexported `package-internal` builder functions in [`lib/src/model/`](../../packages/shacl/lib/src/model/) so Tier 2 `compiler/` and `validator/` construct them without leaking public constructors in `package:shacl/shacl.dart`. All collection getters/fields on `Shape`, `ShaclConstraint`, `ShapesGraph`, `ValidationReport`, and `ValidationResult` (plus `ShaclSeverity.defaultDisallowed` and `ShaclSeverity.violationsOnly`) are wrapped in `List.unmodifiable` / `Set.unmodifiable`.
    *   `Shape.isStaticallyDeactivated` returns `true` iff `deactivated` is a `LiteralNodeExpression` whose decoded `xsd:boolean` value is `true` (and `false` otherwise).
    *   All `7` `ShaclPath` subclasses, all `5` `ShaclTarget` subclasses (`WhereTarget` comparing `shape.id`), `IriNodeExpression`, `LiteralNodeExpression`, `ShaclSeverity`, and `ShapeAssignment` implement structural `operator ==` and `hashCode`. Zero-outgoing-triple blank nodes `[]` in `sh:targetNode`/`sh:values`/`sh:defaultValue` compile to an unexported `package-internal` `EmptyNodeExpression implements ShaclNodeExpression` (`functionIri` = `http://www.w3.org/ns/shacl-node-expr#EmptyExpression`) so `0.1.0` exports zero premature `shnex:` symbols while passing [nodeKind-002.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/nodeKind-002.ttl).
    *   `ValidationReport.isDefaultConformanceDisallows` is `true` iff `conformanceDisallows` has the same element set as `ShaclSeverity.defaultDisallowed` (`conformanceDisallows.length == 3 && conformanceDisallows.containsAll(ShaclSeverity.defaultDisallowed)`).
    *   When `includeShapesGraphWellFormed: true`, `ValidationReport.shapesGraphWellFormed` is `true` when `ShapesGraph.compile` confirmed zero uncompiled `sh:*Path` triples and zero `emptyBlankNodeExpression` fallbacks in `shapesGraph`, and `null` otherwise (Core §6.9.1.4 asserts `sh:shapesGraphWellFormed true` strictly when certain; `SHOULD` warnings do not affect well-formedness).
    *   `ShapeAssignment` uses `sourceShape` (matching Core §6.9.3 `sh:sourceShape`). When `includeShapeAssignments: true`, `(focusNode, sourceShape)` pairs produced across overlapping active target declarations ([multipleTargets-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/targets/multipleTargets-001.ttl), excluding deactivated shapes and recording condition-guarded shapes prior to `sh:condition` evaluation per Core §6.9.1.5) are deduplicated in deterministic insertion order (metered against `quotas.maxValidationResults`).
    *   `ValidationReport.toGraph()` emits `[ a sh:ValidationReport ; sh:conforms ... ]`, adding `sh:conformanceDisallows` triples iff `!isDefaultConformanceDisallows` (Core §6.9.1.2), `sh:shapesGraphWellFormed` (`Literal.boolean`) when non-null, `sh:nodeAssignmentCount` (`Literal.bigInt(BigInt.from(nodeAssignmentCount!))`) and `sh:assignment [ a sh:ShapeAssignment ; sh:focusNode ... ; sh:sourceShape ... ]` when `assignments != null`, and iterative heap-stack `sh:result` / `sh:detail` trees minting a distinct `BlankNode` per `ValidationResult` occurrence and fresh path blank nodes via `ShaclPath.materializeInto`. (Speculative `sourceConstraint` and `customAnnotations` fields are omitted in `0.1.0` so `0.2.0` / `0.4.0` can add subgraph-materializing descriptors non-breakingly.)

#### 3.3 Single-Namespace `ShaclIris` / `Shacl` (`253` Terms) and `OwlIris` / `Owl` Naming Rules

`ShaclIris` (`const String`, with `static const String namespace = 'http://www.w3.org/ns/shacl#'` plus `253` vocabulary term constants = `254` `const String` members) and `Shacl` (lazy `static final IriTerm`, **omitting** `namespace` = `253` `IriTerm` members, matching [`rdf_vocab.dart`](../../packages/rdf_dart/lib/src/vocab/rdf_vocab.dart)) cover a closed, single-namespace inventory of **`253` `sh:*` terms**: all **`250` non-empty, non-hyphenated `sh:<localName>` subjects in [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl)** ([shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl) contains `304` `sh:*` subjects total: `1` empty-local-name ontology root `sh: a owl:Ontology` mapped solely to `ShaclIris.namespace`, `250` non-empty non-hyphenated `sh:<localName>` subjects, and `53` hyphenated `sh:*ConstraintComponent-*` and `sh:*Expression-*` `sh:Parameter` individuals) **plus the `3` Core §6.9 report terms (`sh:ShapeAssignment`, `sh:nodeAssignmentCount`, `sh:assignment`)** omitted from [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl). Multi-letter uppercase acronyms (`SPARQL`, `IRI`, `URI`) normalize to Dart camelCase (`Sparql`, `Iri`, `Uri`), resolving all `10` case-only class/property collisions (`Shape`/`shape`/`ShapeClass`, `DataGraph`/`dataGraph`, etc.), `sh:ConstraintComponent` (`constraintComponent`) vs. `sh:ClassConstraintComponent` (`classConstraintComponent`), `sh:namespace` (`namespace_`) vs. `ShaclIris.namespace`, and Dart reserved keywords (`sh:class`, `sh:in`, `sh:this`; note [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl) defines `sh:returnType`) with zero collisions:

| W3C `sh:` Category (`253` Terms) | Naming Convention in `ShaclIris` / `Shacl` | Examples |
| :--- | :--- | :--- |
| Lowercase-leading properties & terms (`142`: `140` in [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl) [including `6` `rdfs:comment`-only deprecated terms] + `nodeAssignmentCount`, `assignment`) | Exact `lowerCamelCase` (`URI`/`IRI`/`SPARQL` -> `Uri`/`Iri`/`Sparql`), appending `_` strictly on Dart reserved words and `namespace` | `shape`, `dataGraph`, `shapesGraph`, `nodeKind`, `severity`, `target`, `parameter`, `validator`, `rule`, `resultAnnotation`, `returnType`, `incompleteUriStart`, `nodeAssignmentCount`, `assignment`, `class_`, `in_`, `this_`, `namespace_` |
| Uppercase-leading `rdfs:Class` classes except `sh:ConstraintComponent` (`49`: `48` of the `49` `rdfs:Class` subjects in [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl) + `ShapeAssignment`) | `class` + `UpperCamelCase` (`SPARQL`/`IRI`/`URI` -> `Sparql`/`Iri`/`Uri`) | `classShape`, `classShapeClass`, `classNodeShape`, `classPropertyShape`, `classPropertyGroup` (§6.11.8), `classDataGraph`, `classShapesGraph`, `classSeverity`, `classNodeKind`, `classNodeExpression`, `classValidationReport`, `classValidationResult`, `classShapeAssignment`, `classSparqlConstraint` |
| Built-in `sh:Severity` individuals (`5`) | `severity` + `UpperCamelCase` | `severityViolation`, `severityWarning`, `severityInfo`, `severityDebug`, `severityTrace` |
| Built-in `sh:NodeKind` individuals (`7`) | `nodeKind` + `UpperCamelCase` (`IRI` -> `Iri`) | `nodeKindBlankNode`, `nodeKindIri`, `nodeKindLiteral`, `nodeKindBlankNodeOrIri`, `nodeKindBlankNodeOrLiteral`, `nodeKindIriOrLiteral`, `nodeKindTripleTerm` |
| `sh:ConstraintComponent` (`1`), built-in `sh:*ConstraintComponent` (`42`: `39` Core + `3` extension), `sh:*Expression` function (`5`: `sh:NodeExpressionFunction` / `sh:NamedParameterExpressionFunction`), & `rdfs:Resource` (`2`) individuals (`50`) | Exact `lowerCamelCase` (`IRI`/`SPARQL` -> `Iri`/`Sparql`) | `constraintComponent`, `classConstraintComponent`, `sparqlConstraintComponent`, `reifierShapeConstraintComponent`, `iriExpression`, `literalExpression`, `tripleTermExpression`, `selectExpression`, `sparqlExprExpression`, `byTypes`, `rulesEntailment` |

Minimal `OwlIris` (`static const String namespace = 'http://www.w3.org/2002/07/owl#'` + `4` term constants) and `Owl` (`4` `IriTerm`s, omitting `namespace`) export `ontology` (`owl:Ontology`), `imports` (`owl:imports`), `versionIri` (`owl:versionIRI`), and `incompatibleWith` (`owl:incompatibleWith`).

### 4. Demand-Driven Core §6.12 Compiler, 3-Way Non-Core Disposition, and Thompson NFA XPath 3.1 `REGEX` Engine

```mermaid
flowchart LR
    RawSG["Input Shapes Graph + Optional owl:imports Loader"] --> Assemble["assembleShapesGraph / assembleShapesGraphAsync (Core §6.1 H(G,u) headers, root pre-seed, OWL 2 §3.4 checks)"]
    Assemble --> Discover["Core §3.1 / §6.12 Shape Root Discovery + Custom ConstraintComponent Pre-Index"]
    Discover --> Validate612["Iterative O(1)-Stack §6.12 Syntax Pass (108 fatal rules, 2 SHOULD warnings, 3-way disposition, Thompson NFA REGEX)"]
    Validate612 --> Peel["Reverse Out-Degree Sink Peeling (mayProduceFailure) + Raw-Graph sh:closed & rdfs:subClassOf Tables"]
    Peel --> Compiled["Self-Contained Immutable ShapesGraph (Zero retained raw Graph)"]
```

#### 4.1 Demand-Driven Reachability (Passing `path-unused-001` & `memberShape-001`)

*   Discover shape roots strictly per Core §3.1 syntax rule `shape`: (a) SHACL instances of `sh:NodeShape`, `sh:PropertyShape`, or `sh:ShapeClass` (honoring shapes-graph `rdfs:subClassOf*` so `sh:Parameter` meta-instances in imported [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl) compile as valid targetless property shapes); (b) subjects of `sh:targetClass`, `sh:targetNode`, `sh:targetObjectsOf`, `sh:targetSubjectsOf`, or `sh:targetWhere`; (c) subjects of any Core constraint parameter predicate; and (d) objects/list-members of shape-expecting parameters (`sh:node`, `sh:not`, `sh:property`, `sh:qualifiedValueShape`, `sh:memberShape`, `sh:reifierShape`, `sh:someValue`, `sh:and`, `sh:or`, `sh:xone`), `sh:condition`, and `sh:targetWhere` reachable from discovered shapes (ensuring untyped filter shapes such as `sh:targetWhere []` are discovered and compiled).
*   Validate `SHACL-list` acyclicity/structure and `path-*` syntax rules (`path-metarule`, `path-non-recursive`, `path-sequence` length `>= 2`, `path-alternative` length `>= 2`) **exclusively** on list and path nodes reachable from discovered shapes (`sh:path`, `sh:equals`, `sh:disjoint`, `sh:subsetOf`, `sh:lessThan`, `sh:lessThanOrEquals` for property paths, and list-taking parameters including `sh:uniqueValuesFor` under `uniqueValuesFor-node`, which takes a property `IriTerm` or a `SHACL-list` of property `IriTerm`s rather than `path-*` paths). Unreferenced blank-node path fragments ([path-unused-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/path/path-unused-001.ttl)) and data-only cyclic lists ([memberShape-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/memberShape-001.ttl)) are never scanned or compiled (recording only an `O(1)` boolean when uncompiled `sh:*Path` triples exist in `shapesGraph` so `ValidationReport.shapesGraphWellFormed` remains `null` rather than `true`).

#### 4.2 Core §6.12 `120`-Row Partition, Scope & Multiplicity Rules, and Reifier Aggregation (`qualified-001`)

*   Validate all syntax-checked `xsd:boolean` (`"true"`, `"false"`, `"1"`, `"0"`) and `xsd:integer` (`BigInt`, enforcing `>= 0` on `minListLength-minInclusive` / `maxListLength-minInclusive`) constraint and annotation literals via `package:xsd` codecs (`XsdDatatypes.boolean`, `XsdDatatypes.integer`), never via 64-bit `int.parse`. For boolean-flag constraint parameters (`sh:uniqueLang`, `sh:singleLine`, `sh:uniqueMembers`, `sh:qualifiedValueShapesDisjoint`, `sh:reificationRequired`, and `sh:closed`), enforce `XsdDatatypes.boolean.tryDecode(...) != null` for Core §6.12 `*-datatype` well-formedness ([qualified-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/qualified-001.ttl)) and test `term == Literal.boolean(true)` for activation per Core §1.2 (where `true` denotes the RDF term `"true"^^xsd:boolean`, passing [uniqueLang-002.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/property/uniqueLang-002.ttl)), whereas `sh:deactivated` evaluates `XsdDatatypes.boolean` value decoding (`Shape.isStaticallyDeactivated` / `isDeactivatedExpressionTrue`).
*   Partition all `120` rows of the Core §6.12 `#syntax-rules-table` accurately:
    *   **`108` fatal shapes-graph well-formedness rules** (including graph-level `entailment-nodeKind` and Core §6.6 `dataGraph-nodeKind` across all `sh:entailment` and `sh:dataGraph` triples in `shapesGraph`) throw `ShaclIllFormedShapesGraphException(..., syntaxRuleId: ...)`. In addition to explicit `*-scope` table rows, `sh:reifierShape` on a `NodeShape` throws `ShaclIllFormedShapesGraphException(..., syntaxRuleId: 'reifierShape-node')`, `sh:values` or `sh:defaultValue` on a `NodeShape` throws `syntaxRuleId: 'path-values'` or `'path-defaultValue'`, and Core §3.1.1 `multiple-parameters` (`maxCount 1`, `syntaxRuleId: 'multiple-parameters'`) is enforced unconditionally across all `10` parameters of multi-parameter Core components (`sh:pattern`, `sh:flags`, `sh:closed`, `sh:ignoredProperties`, `sh:qualifiedValueShape`, `sh:qualifiedMinCount`, `sh:qualifiedMaxCount`, `sh:qualifiedValueShapesDisjoint`, `sh:reifierShape`, and `sh:reificationRequired`, even when mandatory companion parameters are absent).
    *   **`5` positive classification / grammar-branch definitions** (`shape`, `PropertyShape`, `path-predicate`, `IRIExpression-syntax`, `LiteralExpression-syntax`) define valid AST dispatch arms rather than negative error rules.
    *   **`2` shapes-graph `SHOULD` recommendations** (`in-minListLength` and `xone-minListLength` when `()` is supplied) emit `ShaclWarning(code: ShaclWarningCode.recommendedMinListLength, message: ..., syntaxRuleId: ...)` and never fail compilation.
    *   **`5` data-graph rules** (`shape-nodeKind`, `shapesGraph-nodeKind`, `incomplete-datatype`, `incompleteURIStart-datatype`, `incompleteURIStart-subject`) apply exclusively to `dataGraph` (`shapesGraph-nodeKind` during opt-in `assembleShapesGraph*` `includeDataGraphShapesGraph: true`, and `shape-nodeKind` by filtering `(focusNode, sh:shape, o)` strictly to `o is IriTerm` during target lookup without failing shapes-graph compilation).
*   Instantiate a multi-parameter constraint component **only** when all mandatory parameters are present (`sh:pattern` with optional `sh:flags`; `sh:reifierShape` with optional `sh:reificationRequired`; `sh:closed` with optional `sh:ignoredProperties`; and separate `QualifiedMinCountConstraintComponent` over `T_min = {sh:qualifiedValueShape, sh:qualifiedMinCount, [sh:qualifiedValueShapesDisjoint]}` and/or `QualifiedMaxCountConstraintComponent` over `T_max = {sh:qualifiedValueShape, sh:qualifiedMaxCount, [sh:qualifiedValueShapesDisjoint]}` when `sh:qualifiedValueShape` is accompanied by `sh:qualifiedMinCount` and/or `sh:qualifiedMaxCount`), emitting `ShaclWarningCode.incompleteConstraintComponentParameters` when optional companion parameters appear alone (`qualified-001`, including orphan `sh:reificationRequired`).
*   Resolve RDF 1.2 reifier annotations across the parameter-triple set `T` of each instantiated constraint (`(?r, rdf:reifies, TripleTerm.from(s, p, o))` for `(s, p, o) in T`): enforce **constraint-wide** `severity-reifier-maxCount` across `T` (at most one reifier across all triples in `T` carrying `sh:severity`, and at most one `sh:severity` value on that reifier per Core §3.1.4); enforce **per-parameter-triple** `deactivated-reifier-maxCount` (at most one `sh:deactivated`-bearing reifier per triple in `T` and at most one `sh:deactivated` value on that reifier per Core §3.1.6, collecting them into `ShaclConstraint.deactivatedOverrides` where any expression evaluating to `true` deactivates the constraint); and enforce `message-datatype` across the union of reifier `sh:message` values on `T`.

#### 4.3 Three-Way Non-Core Disposition, Four-Branch Hook Attribution & Zero-Triple Empty Expressions (`shacl-shacl` & `nodeKind-002`)

Every non-Core construct encountered on discovered shapes falls deterministically into one of three disposition buckets:

1.  **Active unenabled extension hooks during compilation (fail closed -> throw `ShaclUnsupportedProfileException` across four compile-time `ShaclExtensionProfile` branches; runtime `sh:entailment` regime mismatches throw `ShaclExtensionProfile.entailment` during `validate*` / `conforms*`):**
    *   `ShaclExtensionProfile.sparql`: discovered shapes carrying `sh:sparql` or `sh:target` (`sh:SPARQLTarget` / custom targets), or any `BlankNode` carrying `sh:select` or `sh:sparqlExpr` outgoing triples inside an `evalExpr` or constraint-parameter slot.
    *   `ShaclExtensionProfile.nodeExpressions`: discovered shapes carrying `sh:expression` or `sh:nodeByExpression`, or `evalExpr` slots (`sh:targetNode`, `sh:values`, `sh:defaultValue`, `sh:deactivated` on shape or reifier) whose value is a `TripleTerm` (`sh:TripleTermExpression`) or a non-SPARQL `BlankNode` that is the subject of **at least one** triple in the shapes graph (`shnex:*`, `rdf:first`, etc.).
    *   `ShaclExtensionProfile.dynamicShacl`: non-shape, non-path Core constraint-parameter slots whose object is a non-SPARQL `BlankNode` carrying at least one outgoing triple with a predicate in `http://www.w3.org/ns/shacl-node-expr#` (`shnex:*`) or `http://www.w3.org/ns/sparql#` (`sparql:*`); all other invalid blank nodes fall through to standard Core §6.12 syntax rules (`ShaclIllFormedShapesGraphException`).
    *   `ShaclExtensionProfile.customConstraintComponent`: discovered shapes carrying parameter predicates declared via `sh:parameter` / `sh:path` on non-Core `sh:ConstraintComponent` instances in the shapes graph.
2.  **Zero-outgoing-triple `BlankNode` in `evalExpr`:** On `sh:targetNode`, `sh:values`, and `sh:defaultValue`, compile into `package-internal` `EmptyNodeExpression` evaluating to `()` (`shnex:EmptyExpression`, emitting `ShaclWarningCode.emptyBlankNodeExpression` when `onWarning` is set and leaving `shapesGraphWellFormed` `null`), passing [nodeKind-002.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/nodeKind-002.ttl). On `sh:deactivated`, `()` violates `deactivated-datatype` (Core §3.1.6 requires `true` or `false` as the sole output node) and throws `ShaclIllFormedShapesGraphException(..., syntaxRuleId: 'deactivated-datatype')`.
3.  **Inert declarative metadata (ignored during Core validation):** `owl:imports` / `owl:Ontology` headers during `compile`, `sh:declare` / `sh:PrefixDeclaration`, `sh:Function` definitions, vocabulary meta-definitions in [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl), object-position IRI mentions (`sh:targetSubjectsOf sh:sparql`), passive `sh:rule` / `sh:RuleSet` triples when no `sh:entailment` regime activates rules, and non-validating Core §6.11 / unknown annotation predicates (emitting `ShaclWarningCode.unrecognizedShaclNamespacePredicate` whenever a `http://www.w3.org/ns/shacl#*` predicate on a discovered shape is outside the closed `253`-term `ShaclIris` catalog).

#### 4.4 Compile-Time XPath 3.1 `REGEX` Parser & Single Built-In Pure-Dart Thompson NFA Simulator

*   Validate `flags` against XPath 3.1 allowed flags `{s, m, i, x, q}` (any unknown flag character throws `ShaclIllFormedShapesGraphException(..., syntaxRuleId: 'pattern-regex')`) and enforce `pattern.runes.length <= quotas.maxRegexPatternLength` (`ShaclQuotaKind.maxRegexPatternLength`). At runtime, enforce `input.runes.length <= quotas.maxRegexInputLength` (`ShaclQuotaKind.maxRegexInputLength`) uniformly across `q`, `qi`, and NFA evaluation, and charge per-rune substring comparisons and active NFA state transitions against `quotas.maxEvaluationSteps`.
*   When `flags.contains('q')`, bypass regex parsing: evaluate `O(N)` exact code-point substring matching when `!i`, or an instance-scoped `qi` matcher combining `RegExp(RegExp.escape(pattern), unicode: true, caseSensitive: false)` with the `< 400`-byte XPath 3.1 `case-variant` delta table below (zero static/global pattern cache, avoiding multi-character `String.toLowerCase()` expansion on `'İ'` while matching XPath `'ı'` <-> `'i'`/`'I'` and rejecting ECMA-262 false positives such as `'ϴ'` vs. `'ϑ'`).
*   Otherwise, parse the pattern according to W3C XPath and XQuery Functions and Operators 3.1 §5.6.1 / §5.6.2 and W3C XSD 1.1 Part 2 Appendix G (`§G.4.1`–`§G.4.2`) into an XPath regex AST (throwing `ShaclIllFormedShapesGraphException(..., syntaxRuleId: 'pattern-regex')` on malformed syntax across VM, JS, and Wasm):
    *   Support XPath 3.1 reluctant quantifiers (`??`, `*?`, `+?`, `{n,m}?`), non-capturing `(?:...)` groups (which do not increment capture-group indices), and `\$` in `SingleCharEsc`; strip `#x9`, `#xA`, `#xD`, `#x20` under `x` strictly outside `[...]` character classes; support nested `[A-[B]]` character-class subtraction, `\-`, unescaped `.` matching `[^\n\r]` when `!s` and any scalar code point when `s`, `#x0A`-only (`\n`) `m`-mode `^`/`$` line anchors (and end-of-string-only `$` when `!m`), XPath `\s` (`[\u0020\t\n\r]`), `\d` (`\p{Nd}`), `\w` (`[#x0000-#x10FFFF-[\p{P}\p{Z}\p{C}]]`), and XML 1.0 5th Ed. §2.3 `\i`/`\I`/`\c`/`\C` including astral `[#x10000-#xEFFFF]`;
    *   Pre-validate non-`Is` `\p{...}` / `\P{...}` category tokens against the closed `36`-code XSD 1.1 `IsCategory` grammar (`L[ultmo]? | M[nce]? | N[dlo]? | P[cdseifo]? | Z[slp]? | S[mcko]? | C[cfon]?`, rejecting ECMA-262-only `\p{ASCII}`, `\p{Emoji}`, `\p{Cs}` with `pattern-regex`) and test single non-ASCII code points via the fixed `36` static quantifier-free 1-character `RegExp(..., unicode: true)` predicates (explicitly excluding unpaired UTF-16 surrogates `0xD800..0xDFFF` before `\p{C}` so `Cs` never matches; `0 KB` bundled `General_Category` UCD tables);
    *   Validate `\p{Is...}` / `\P{Is...}` tokens strictly against XSD 1.1 §G.4.2.3 production `[96]` (`IsBlock ::= 'Is' [a-zA-Z0-9#x2D]+`, rejecting spaces or underscores in user regex tokens such as `\p{IsBasic_Latin}` with `pattern-regex`) and resolve block names against a compact (~6–8 KB) pure-Dart Unicode block code-point interval table whose pre-compiled UCD `Blocks.txt` keys strip spaces/underscores while preserving hyphens (including legacy aliases `Greek`, `CombiningMarksforSymbols`, and 3-range `PrivateUse`, throwing `pattern-regex` on unknown `Is*` names per XPath 3.1 `FORX0002`);
    *   Compile each character-class / `i`-mode atom onto the `PatternConstraint` instance (zero global/static `[c1-c2]` `RegExp` cache) with a precomputed 128-bit ASCII bitmask (handling ASCII `'k'`/`'K'` <-> `U+212A`, `'s'`/`'S'` <-> `U+017F`, and `'i'`/`'I'` <-> `U+0131` with zero runtime `String` or `RegExp` calls on ASCII inputs) and evaluate non-ASCII `i`-mode atoms via instance-scoped 1-character `RegExp(..., unicode: true, caseSensitive: false)` patched by a `< 400`-byte XPath 3.1 `case-variant` delta table covering the ~95 code points where `fn:lower-case(c1) == fn:lower-case(c2) || fn:upper-case(c1) == fn:upper-case(c2)` diverges from ECMA-262 `CaseFolding.txt` `C + S` (`U+0131` `'ı'`, polytonic Greek `prosgegrammeni` pairs, and non-transitive Greek symbol pairs such as `U+03F4` vs. `U+03D1`);
    *   Parse `[0-9]+` `{m,n}` quantifier bounds via `BigInt` (checking `m <= n` -> `pattern-regex` first without integer overflow), then enforce `quotas.maxRegexStates` in `O(1)` *before* unrolling (charging `>= 1` state per repetition even for nullable sub-expressions such as `(){100000000}`).
*   **Closed-capture validation, deterministic backreference rejection & `O(|states| * |input|)` Thompson NFA execution:** Validate backreference group numbers against captures closed prior to the backreference (`FORX0002` -> `ShaclIllFormedShapesGraphException(..., syntaxRuleId: 'pattern-regex')` on forward, unclosed `(\1)`, or non-existent group numbers). For any valid closed-group backreference (`\1`–`\9` or valid multi-digit `\10+`), throw `ShaclQuotaException(..., kind: ShaclQuotaKind.regexBackreference, limit: 0, observed: backreferenceNumber)` at compile time. Otherwise, compile the AST into a Thompson NFA (`<= quotas.maxRegexStates`) and simulate active state sets step-by-step over `input.runes` (`<= quotas.maxRegexInputLength`, charging active-state transitions to `quotas.maxEvaluationSteps`) in `O(|states| * |input|)` worst-case time with zero backtracking.

#### 4.5 Source & Sink Peeling (`maxCompileDepth` & `mayProduceFailure`) and Raw-Graph Pre-Extracted Schema Tables

*   Precompute `siblingShapes(Q)` statically for every `PropertyShape` `Q` declaring `sh:qualifiedValueShapesDisjoint true`: per Core §6.10.8.4, across all `(P, sh:property, Q)` triples in `shapesGraph`, collect every `(P, sh:property, S)` -> `(S, sh:qualifiedValueShape, V)` minus `Q`'s own `sh:qualifiedValueShape`.
*   Construct the static runtime shape-dependency graph whose directed edges from shape `S` are `(Core §6.7.3 refers) ∪ (static disjoint siblingShapes) ∪ (sh:condition + class-shape superclasses) ∪ (WhereTarget.shape)`, pair iterative in-degree-0 forward source peeling with out-degree-0 reverse sink peeling in `O(|V| + |E|)` to enforce `quotas.maxCompileDepth` across deep acyclic shape-dependency chains (including chains feeding into or hanging off a static recursion cycle, without rejecting valid static cycles), and derive `mayProduceFailure` (reverse reachability from any cycle or self-loop) from the unpeeled complement.
*   Pre-extract immutable shapes-graph `rdfs:subClassOf` adjacency maps, direct `sh:closed true` `sh:property/sh:path` IRI predicate sets, and `sh:closed sh:ByTypes` `collectProperties(S)` maps **over raw shapes-graph triples prior to any `sh:deactivated` or `sh:condition` filtering** ([condition-011.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/misc/condition-011.ttl), [deactivated-003.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/misc/deactivated-003.ttl)). Per Core §6.10.9.1, `collectProperties(S)` is a cycle-guarded walk collecting:
    1.  All direct `(S, sh:property, ?ps)` + `(?ps, sh:path, ?predIri)` `IriTerm`s in `shapesGraph`;
    2.  Recursively `(S, rdfs:subClassOf, ?sup)` and `(?ts, sh:targetClass, S)` in `shapesGraph` whenever `S` is a SHACL instance of `rdfs:Class` (including `sh:ShapeClass`) in `shapesGraph`; and
    3.  Recursively `(S, sh:node, ?ns)` in `shapesGraph` whenever `S` is a SHACL instance of `sh:NodeShape` (including `sh:ShapeClass`) in `shapesGraph` ([closed-003.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/closed-003.ttl), [closed-004.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/closed-004.ttl)).

### 5. Synchronous `O(1)`-Stack Heap-Frame Evaluator, 39 Core Components, and SPARQL 1.2 §17.3 Term Algebra

#### 5.1 Frame Separation, Cycle-Reachability Short-Circuiting, and `O(1)` `subtreeSize`-Metered 3-Valued Memoization

Runtime evaluation runs on an explicit heap-allocated frame stack (`0` recursive Dart function calls across shape-to-shape edges, `SHACL-list` walks, and property paths) divided into two evaluation modes:

1.  **Top-level validation frames** (seeded from target resolution and `sh:property` constraint components): emit `ValidationResult`s directly into the report's result accumulator without `(shape, focusNode)` deduplication (preserving mandatory duplicate results in `validation-reports/shared`), while tracking active `(shape, focusNode)` pairs on the open ancestor chain to detect Core §6.7.1 recursion cycles. During top-level `conforms` / `conformsNode`, once any disallowed violation is recorded, remaining active target assignments whose shape has `mayProduceFailure == false` are skipped in `O(1)` per assignment, while remaining assignments with `mayProduceFailure == true` are still probed so unsuppressed recursion failures throw `ShaclEvaluationFailureException` identically to `validate` / `validateNode`.
2.  **Nested 3-valued conformance frames** (`sh:node`, `sh:not`, `sh:and`, `sh:or`, `sh:xone`, `sh:someValue`, `sh:qualifiedValueShape` + disjoint `siblingShapes`, `sh:memberShape`, `sh:reifierShape`, `sh:condition`, and `sh:targetWhere`, where `sh:targetWhere` streams distinct `dataGraph` `subjects ∪ objects` with zero extra `HashSet` allocation by yielding `dataGraph.subjects` followed by `o in dataGraph.objects` where `!(o is RdfSubject && dataGraph.match(subject: o).isNotEmpty)`, metered against `maxEvaluationSteps`): compute a 3-valued conformance outcome (`conforms`, `nonConforming`, or `evaluationFailure`) against the active `conformanceDisallows` set:
    *   **Active Cycle Detection:** Re-entering an `(activeShape, focusNode)` pair currently open on the ancestor stack records the shallowest cycle-ancestor depth on the current subtree and yields `evaluationFailure` carrying an unformatted `<= 64`-frame (`32` head + `32` tail) cycle-trace snapshot.
    *   **Combinator Laws & `mayProduceFailure` Short-Circuiting:**
        *   `sh:and`: propagates `evaluationFailure` if *any* member fails; once a member returns `nonConforming`, skips remaining members with `mayProduceFailure == false` in `O(1)` per branch (when `!options.includeDetails`) and probes members with `mayProduceFailure == true`.
        *   `sh:or`: propagates `evaluationFailure` if *any* member fails; once a member returns `conforms`, skips remaining members with `mayProduceFailure == false` in `O(1)` per branch and probes members with `mayProduceFailure == true`.
        *   `sh:xone`: propagates `evaluationFailure` if *any* member fails; once two members conform, skips remaining members with `mayProduceFailure == false` in `O(1)` per branch.
        *   `sh:memberShape`: evaluates list members against `sh:memberShape`; propagates `evaluationFailure` if *any* member fails, and once a member returns `nonConforming`, skips remaining list members only when `!options.includeDetails && !memberShape.mayProduceFailure`.
        *   `sh:someValue` (Core §6.10.8.3): evaluates value nodes sequentially; immediately short-circuits with `conforms` on the first conforming value node (suppressing any earlier or unvisited sibling `evaluationFailure`), and propagates `evaluationFailure` only if *zero* value nodes conformed and at least one returned `evaluationFailure`.
        *   `sh:condition` (Core §3.1.7): evaluates direct `sh:condition` shapes plus—when a condition `C` is a SHACL instance of both `sh:NodeShape` and `rdfs:Class` in the shapes graph (including `sh:ShapeClass`)—all shapes-graph superclasses of `C` that are SHACL instances of both `sh:NodeShape` and `rdfs:Class` (`condition-007`). Any `evaluationFailure` in a condition propagates as a failure; `nonConforming` skips the guarded shape without emitting `sh:detail` results.
    *   **Per-Component `ValidationResult.details` Population (`options.includeDetails == true`) & Cycle-Safe `subtreeSize` Memoization:**
        *   Effective result messages obey Core §3.1.5 / §6.9.2.7 replacement precedence ([message-003.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/misc/message-003.ttl)): `constraint.messageOverrides.isNotEmpty ? constraint.messageOverrides : shape.messages`. When `options.includeDetails == true`, non-conforming child `ValidationResult`s populate `ValidationResult.details` on `sh:node`, `sh:and`, `sh:or`, `sh:someValue`, `sh:memberShape` (across all non-conforming list members), `sh:reifierShape`, and `sh:xone` (strictly when `0` branches conformed; `const []` when `>= 2` branches conformed), while `sh:not`, `sh:qualifiedMinCount`, `sh:qualifiedMaxCount`, and `sh:uniqueMembers` always emit `const []`.
        *   Whenever a nested conformance frame completes without depending on an open cycle ancestor above its own stack depth, its `(shape, focusNode)` 3-valued outcome and immutable shared `List<ValidationResult>` detail slice are committed to the per-run memo table. Each constructed `ValidationResult` stores `package-internal` `subtreeSize = 1 + sum(d.subtreeSize)` (`1` when `includeDetails == false`), verifying `subtreeSize <= quotas.maxValidationResults` immediately upon construction (aborting failing 30-level diamonds at depth ~17 before 53-bit `int` overflow on `dart2js`), and `result.subtreeSize` is charged against the run's emitted-result counter **once** per top-level `ValidationResult` added to `ValidationReport.results` (exact unrolled tree count, with zero `O(D^2)` linear-chain overcounting).
    *   **Top-Level Failure vs. Quota Surfacing:** Any unsuppressed `evaluationFailure` reaching top-level `validate*` or `conforms*` throws `ShaclEvaluationFailureException`. Resource quota breaches (`maxEvaluationSteps`, `maxActiveRecursionDepth`, `maxListLength`, `maxRegexInputLength`, `maxValidationResults`, `maxEntailedTriples`) throw `ShaclQuotaException` directly without entering 3-valued conformance outcomes, so `sh:someValue` can never suppress a DoS abort.

#### 5.2 All 39 W3C SHACL 1.2 Core Constraint Components & Index-Backed Algorithms

| Core §6.10 Family | Constraint Component IRIs (`39` Total) | Key SHACL 1.2 Semantics & Algorithmic Safeguards |
| :--- | :--- | :--- |
| **§6.10.1 Value Type (`3`)** | `ClassConstraintComponent`, `DatatypeConstraintComponent`, `NodeKindConstraintComponent` | `sh:class`, `sh:datatype`, and `sh:nodeKind` check `param is IriTerm` first (so `Rdf.nil` `()` takes the single-IRI branch) and expand union lists strictly on `param is BlankNode` `SHACL-list`; `sh:nodeKind` supports RDF 1.2 `sh:TripleTerm`, and §6.10.1.3 `nodeKind-in` permits all `7` `sh:NodeKind` individuals when `sh:nodeKind` is a direct IRI while restricting `BlankNode` `SHACL-list` members to the `4` atomic kinds (`sh:BlankNode`, `sh:IRI`, `sh:Literal`, `sh:TripleTerm`); `sh:datatype` validates lexical well-formedness across all `41` SPARQL 1.2 built-in datatypes (`39` `XsdDatatypes.byIri` codecs, `rdf:langString` requiring non-empty language and no direction, and `rdf:dirLangString` requiring non-empty language and direction) and matches non-SPARQL datatype IRIs (including `rdf:JSON`) by IRI equality per §6.10.1.2. |
| **§6.10.2 Cardinality (`2`)** | `MinCountConstraintComponent`, `MaxCountConstraintComponent` | Exact `BigInt` comparison against distinct value-node set size (`PropertyShape` only). |
| **§6.10.3 Value Range (`4`)** | `MinExclusiveConstraintComponent`, `MinInclusiveConstraintComponent`, `MaxExclusiveConstraintComponent`, `MaxInclusiveConstraintComponent` | Pre-decoded `CompiledRangeBound` evaluated via `sparql_term_algebra` (`<`, `<=`, `>`, `>=`); `IriTerm`s, `BlankNode`s, `TripleTerm`s, incomparable datatypes, `NaN`, and `XsdOrdering.indeterminate` emit one result per failing value node (`sh:value = v`). |
| **§6.10.4 String-Based (`6`)** | `MinLengthConstraintComponent`, `MaxLengthConstraintComponent`, `PatternConstraintComponent`, `SingleLineConstraintComponent`, `LanguageInConstraintComponent`, `UniqueLangConstraintComponent` | `sh:minLength` / `sh:maxLength` / `sh:pattern`: blank nodes and `TripleTerm`s always fail (`sh:value = v`); lengths count Unicode scalar code points (`str.runes.length`, SPARQL `STRLEN`) over SPARQL `str()` (IRI value or literal lexical form).<br>`sh:singleLine true` (§6.10.4.4, [singleLine-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/property/singleLine-001.ttl)): applies exclusively to literal value nodes (non-literals do not fail), emitting `sh:value = v` whenever `v.lexicalForm` contains `U+000A` (`\n`), `U+000B` (`\v`), `U+000C` (`\f`), or `U+000D` (`\r`).<br>`sh:languageIn`: matches BCP-47 prefix tags (`langMatches`) on language-tagged literals.<br>`sh:uniqueLang true` (§6.10.4.6, [uniqueLang-003.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/property/uniqueLang-003.ttl)): keys uniqueness by `(LanguageTag, BaseDirection?)` across `rdf:langString` and RDF 1.2 `rdf:dirLangString` (`"A"@ar`, `"A"@ar--ltr`, `"A"@ar--rtl` are distinct), emitting one result with `value == null` per duplicate `(LanguageTag, BaseDirection?)` key. |
| **§6.10.5 List (`4`)** | `MemberShapeConstraintComponent`, `MinListLengthConstraintComponent`, `MaxListLengthConstraintComponent`, `UniqueMembersConstraintComponent` | Iterative `O(1)`-stack `SHACL-list` walker with `Set<RdfTerm>` cycle detection and `maxListLength` quota; non-lists (literals, `TripleTerm`s, cyclic `rdf:rest+`, missing/multiple `rdf:first` or `rdf:rest`, or `rdf:nil` having `rdf:first`/`rdf:rest`) emit one violation with list head `v` as `sh:value`; for valid `SHACL-list`s, `sh:memberShape` and `sh:uniqueMembers true` (`Set<RdfTerm>` RDF term equality) each emit **at most one** top-level `ValidationResult` per list `v` (`sh:value = v`, [memberShape-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/memberShape-001.ttl), [uniqueMembers-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/uniqueMembers-001.ttl)). |
| **§6.10.6 Property Pair (`5`)** | `EqualsConstraintComponent`, `DisjointConstraintComponent`, `SubsetOfConstraintComponent`, `LessThanConstraintComponent`, `LessThanOrEqualsConstraintComponent` | Parameters accept arbitrary **SHACL property paths** in SHACL 1.2; `equals`/`disjoint`/`subsetOf` compare RDF term sets (`O(\|V\| + \|Other\|)`); `lessThan` and `lessThanOrEquals` (`PropertyShape` only) meter every `(v, other)` pair against `maxEvaluationSteps` and emit one result (`sh:value = v`) per failing `(v, other)` pair per §6.10.6.4–§6.10.6.5 ([lessThan-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/property/lessThan-001.ttl)–[lessThan-003.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/property/lessThan-003.ttl)). |
| **§6.10.7 Logical (`4`)** | `NotConstraintComponent`, `AndConstraintComponent`, `OrConstraintComponent`, `XoneConstraintComponent` | 3-valued conformance combinators obeying §6.10.7 all-branch failure propagation with `mayProduceFailure` short-circuiting (`sh:value = v`). |
| **§6.10.8 Shape-Based (`6`)** | `NodeConstraintComponent`, `PropertyConstraintComponent`, `SomeValueConstraintComponent`, `QualifiedMinCountConstraintComponent`, `QualifiedMaxCountConstraintComponent`, `ReifierShapeConstraintComponent` | `sh:someValue` obeys §6.10.8.3 existential failure suppression (emitting `ValidationResult` with `value == null` when `0` value nodes conform); `sh:qualifiedMinCount` and `sh:qualifiedMaxCount` use precomputed static `siblingShapes(Q)` when `sh:qualifiedValueShapesDisjoint true` (emitting `value == null`); `sh:reifierShape` (`PropertyShape` only, constraining `sh:path` to a predicate `IriTerm` per §6.10.8.5) forms `t = TripleTerm.from(focusNode, pathIri, v)` when `focusNode is RdfSubject`, queries `(?r, rdf:reifies, t)` in `dataGraph`, validates each `r` against `sh:reifierShape` (emitting `sh:value = v` per non-conforming `r`), and emits `sh:value = v` when `sh:reificationRequired` is `true` and `t` has zero reifiers. |
| **§6.10.9 Other (`5`)** | `ClosedConstraintComponent`, `HasValueConstraintComponent`, `InConstraintComponent`, `RootClassConstraintComponent`, `UniqueValuesForConstraintComponent` | `sh:closed` (§6.10.9.1, [closed-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/closed-001.ttl)): inspects outgoing triples `(v, pred, obj)` of each value node `v` (`v is RdfSubject`), emitting `sh:focusNode = focusNode`, `sh:resultPath = PredicatePath(pred)` (overriding `PropertyShape.path`), and `sh:value = obj` when `pred` is disallowed (`false` -> no-op; `true` -> allows strictly pre-extracted raw shapes-graph direct `sh:property/sh:path` IRI predicates unioned with `sh:ignoredProperties`, with `rdf:type` **not** auto-allowed; `sh:ByTypes` -> allows `rdf:type`, `sh:ignoredProperties`, and `collectProperties(T)` for every direct `(v, rdf:type, T)` triple in `dataGraph` without walking `dataGraph` `rdfs:subClassOf*`).<br>`sh:rootClass`: checks `param is IriTerm` before `param is BlankNode` `SHACL-list`, testing `v == c` or `v rdfs:subClassOf+ c` (honoring `ValidationOptions.subClassOfInShapesGraph`).<br>`sh:uniqueValuesFor` (§6.10.9.5): checks `param == Rdf.nil` or `param is BlankNode` `SHACL-list` first (`()` emits zero results) and treats non-list `IriTerm`s as single property IRIs; maps each property on a node to its deduplicated `Set<RdfTerm>` ([uniqueValuesFor-002.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/uniqueValuesFor-002.ttl)/[uniqueValuesFor-003.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/uniqueValuesFor-003.ttl), skipping `v` iff all property sets are empty per [uniqueValuesFor-004.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/uniqueValuesFor-004.ttl)), lazily indexes `targetNodes(S)` (unioning `S.targets` with `(n, sh:shape, S.id)` [`S.id is IriTerm`] in `dataGraph` and propagating 3-valued `WhereTarget` `evaluationFailure`) in `O(\|targetNodes(S)\| + \|Evaluations\|)`, and emits one result (`value == null`) whenever `targetNodes(S)` contains any `other != v` with matching property sets ([uniqueValuesFor-006.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/uniqueValuesFor-006.ttl)). |

#### 5.3 Value Nodes (Core §6.9.4.2) & SPARQL 1.2 §17.3 Term Algebra ([`lib/src/kernel/sparql_term_algebra.dart`](../../packages/shacl/lib/src/kernel/sparql_term_algebra.dart))

*   **Property Shape Value Nodes:** Computed in strict Core §6.9.4.2 order as a `LinkedHashSet<RdfTerm>`: (1) path-mapped nodes from `focusNode` over `sh:path` in `dataGraph` (using set-deduplicated frontier iteration metered by `maxEvaluationSteps`, where `ZeroOrMorePath` and `ZeroOrOnePath` include the 0-step input frontier reflexively even when `focusNode` does not appear in `dataGraph`); (2) when `shape.values != null`, unioned with `evalExpr(shape.values!, dataGraph, focusNode, {})`; (3) if the set is still empty and `shape.defaultValue != null`, unioned with `evalExpr(shape.defaultValue!, dataGraph, focusNode, {})`. (Per Core §6.12, `path-values-iri` restricts `sh:path` to a single predicate IRI whenever `sh:values` or `sh:defaultValue` is present, while `path-values` and `path-defaultValue` enforce `PropertyShape` scope, `maxCount 1`, and node-expression syntax.)
*   **SPARQL 1.2 §17.3 Operator Dispatch Rules (`<`, `<=`, `>`, `>=`):**
    *   Non-literals (`IriTerm`, `BlankNode`, `TripleTerm`), `rdf:langString`, `rdf:dirLangString`, `rdf:JSON`, and ill-typed XSD literals (decoded via `Literal.tryDecode(..., allowSubtypes: true)`) always return `incomparable` (`false` -> SHACL violation).
    *   *Numeric family (`XsdPrimitiveSpace.decimal`, `.float`, `.double`):* Both `decimal` -> exact `XsdDecimal.compareTo`; either `double` -> promote `decimal` via `XsdDecimal.toDouble()` and `float` via binary64 widening, returning `incomparable` if either is `NaN`; otherwise (at least one `float` and no `double`) -> promote any `decimal` operand via single-step `XsdDecimal.toFloat32()` and compare IEEE-754 binary32 values, returning `incomparable` if either is `NaN` (`-0.0 == +0.0` in IEEE-754 `<`/`<=`).
    *   *Boolean family (`xsd:boolean` vs. `xsd:boolean`):* `false < true`.
    *   *String family (`XsdPrimitiveSpace.string` — `xsd:string` and its 6 XSD derived string subtypes):* Package-internal surrogate-adjusted Unicode scalar code-point `compareCodePoints` helper over `lexicalForm` (matching `package:jsonld` without modifying sibling packages, never calling UTF-16 `String.compareTo`, and never cross-comparing `XsdPrimitiveSpace.string` against `XsdPrimitiveSpace.anyUri` or `rdf:langString` / `rdf:dirLangString`).
    *   *Calendar & Duration families (strictly within identical SPARQL primitive family—never cross-comparing `xsd:dateTime` with `xsd:date` or `xsd:time`):*
        *   `xsd:dateTime` / `xsd:dateTimeStamp` -> `XsdDateTime.compareTimelineTo`
        *   `xsd:date` -> `XsdDate.compareTimelineTo`
        *   `xsd:time` -> `XsdTime.compareTimelineTo`
        *   `xsd:yearMonthDuration` vs. `xsd:yearMonthDuration` -> direct `a.months.compareTo(b.months)`
        *   `xsd:dayTimeDuration` vs. `xsd:dayTimeDuration` -> direct `a.seconds.compareTo(b.seconds)`
        *   *(Comparing `months` and `seconds` directly rather than calling `XsdDuration.partialCompareTo` ensures web builds dead-code-eliminate `compareXsdDurationFourBaselines` alongside `compareXsdGregorianPartialTimeline`.)*
        *   All other XSD datatypes (`xsd:gYear`, `xsd:gYearMonth`, `xsd:gMonth`, `xsd:gMonthDay`, `xsd:gDay`, general `xsd:duration`, `xsd:hexBinary`, `xsd:base64Binary`, `xsd:anyURI`) -> `incomparable` (SPARQL 1.2 §17.3 type error -> SHACL violation).

### 6. Opt-In Entailment Barrel (`package:shacl/entailment.dart`), Quotas, and Diagnostic-Boundary Scrubbing

#### 6.1 `ShaclEntailmentContext`, `RdfEntailmentStrategy`, and `ShaclEntailmentRegimes`

```dart
// Exported from package:shacl/shacl.dart (Tier 2):
final class ShaclEntailmentContext {
  const ShaclEntailmentContext({
    required this.dataGraph,
    required this.shapesGraph,
    required this.entailmentIris,
    required this.quotas,
  });
  final Graph dataGraph;
  final ShapesGraph shapesGraph;
  final Set<IriTerm> entailmentIris;
  final ShaclQuotas quotas;
}

abstract interface class ShaclEntailmentStrategy {
  Graph apply(ShaclEntailmentContext context);
}

// Exported from package:shacl/entailment.dart (Tier 3):
abstract final class ShaclEntailmentRegimeIris {
  static const String namespace = 'http://www.w3.org/ns/entailment/';
  static const String simple = '${namespace}Simple';
  static const String rdf = '${namespace}RDF';
  static const String rdfs = '${namespace}RDFS';
  static const String d = '${namespace}D';
  static const String owlDirect = '${namespace}OWL-Direct';
  static const String owlRdfBased = '${namespace}OWL-RDF-Based';
  static const String rif = '${namespace}RIF';
}

abstract final class ShaclEntailmentRegimes {
  static final IriTerm simple = IriTerm.parse(ShaclEntailmentRegimeIris.simple);
  static final IriTerm rdf = IriTerm.parse(ShaclEntailmentRegimeIris.rdf);
  static final IriTerm rdfs = IriTerm.parse(ShaclEntailmentRegimeIris.rdfs);
  static final IriTerm d = IriTerm.parse(ShaclEntailmentRegimeIris.d);
  static final IriTerm owlDirect = IriTerm.parse(ShaclEntailmentRegimeIris.owlDirect);
  static final IriTerm owlRdfBased = IriTerm.parse(ShaclEntailmentRegimeIris.owlRdfBased);
  static final IriTerm rif = IriTerm.parse(ShaclEntailmentRegimeIris.rif);
}

final class RdfEntailmentStrategy implements ShaclEntailmentStrategy {
  const RdfEntailmentStrategy.standard({
    Iterable<RdfDatatype> extraDatatypes = const <RdfDatatype>[],
  });
  factory RdfEntailmentStrategy.withFullDatatypes({
    Iterable<RdfDatatype> extraDatatypes = const <RdfDatatype>[],
  });
  @override
  Graph apply(ShaclEntailmentContext context);
}
```

*   **Runtime Entailment Dispatch & `{simple, rdf, rdfs}` Regime Contract:**
    *   At the start of `validate*` and `conforms*`, the engine computes `unmet = shapesGraph.entailmentRegimes.difference(options.assumedEntailments)`. When `unmet.isEmpty`, `options.entailmentStrategy` is bypassed completely; when `unmet.isNotEmpty && options.entailmentStrategy == null`, validation throws `ShaclUnsupportedProfileException(..., profile: ShaclExtensionProfile.entailment)`; otherwise `options.entailmentStrategy!.apply` is invoked with `entailmentIris: unmet`.
    *   `ShaclEntailmentRegimeIris` and `ShaclEntailmentRegimes` use a `Shacl` prefix so callers importing both `package:shacl/entailment.dart` and [`package:sparql/service_description.dart`](../../packages/sparql/lib/service_description.dart) (`W3cEntailmentRegimes`) never encounter Dart `ambiguous_import` errors.
    *   Because `RdfReasoner.materialize` in [`package:rdf_dart/reasoner.dart`](../../packages/rdf_dart/lib/reasoner.dart) returns `<Triple>{}` unconditionally for `EntailmentRegime.d` without literal lexical canonicalization (`"01"^^xsd:integer` vs. `"1"^^xsd:integer`), both `RdfEntailmentStrategy.standard` and `RdfEntailmentStrategy.withFullDatatypes` support **strictly `{simple, rdf, rdfs}`** in `0.1.0`, throwing `ShaclUnsupportedProfileException(..., profile: ShaclExtensionProfile.entailment)` on `ShaclEntailmentRegimes.d` or any other regime IRI per Core §1.4.
    *   When `context.entailmentIris` is empty or `{simple}`, `apply` returns `context.dataGraph` in `O(1)` unconditionally (W3C Simple Entailment has `D = {}`, regardless of `withFullDatatypes` or `extraDatatypes`). Otherwise, `apply` selects the single lattice-supremum `RdfReasoner` (`rdfs` > `rdf`): under `standard`, passing `datatypes: extraDatatypes` and `maxDerivedTuples: context.quotas.maxEntailedTriples` to `RdfReasoner.rdfs` or `RdfReasoner.rdf`; under `withFullDatatypes` (which eagerly caches `final fullDatatypes = RdfReasoner.rdfsFull(datatypes: extraDatatypes).recognizedDatatypes` at factory construction time), passing `datatypes: extraDatatypes` to `RdfReasoner.rdfsFull` when the supremum is `rdfs` and `datatypes: fullDatatypes` to `RdfReasoner.rdf` when `rdf`.
    *   When `delta.isEmpty`, `context.dataGraph` is returned directly; otherwise `InMemoryGraph(context.dataGraph.triples)..addAll(delta)` is returned (allocating only eager `_spo` initially while leaving `context.dataGraph` and its lazy `_pos`/`_osp` index state completely untouched). Caught `InconsistentGraphException`s scrub `e.result.witnesses` (`sealed class InconsistencyWitness`) via `scrubDiagnosticTerm` / `scrubDiagnosticIri` into `ShaclEvaluationFailureException`, and `ReasonerComplexityException` translates into `ShaclQuotaException(..., kind: ShaclQuotaKind.maxEntailedTriples, ...)`.

#### 6.2 `ShaclQuotas`, Diagnostics, & Exception Scrubbing Contract

| Quota Field (`ShaclQuotas`) | `.defaults` Value | `.untrusted` Preset | Enforcement Stage & Breach Exception |
| :--- | :--- | :--- | :--- |
| `maxImports` / `maxImportDepth` | `64` / `16` | `16` / `8` | `assembleShapesGraph*` -> `ShaclQuotaException` |
| `maxTotalShapesTriples` | `250,000` | `50,000` | `assembleShapesGraph*` (entry & cumulative) / `ShapesGraph.compile` (entry) -> `ShaclQuotaException` |
| `maxCompileDepth` | `256` | `128` | Iterative shape/path/regex AST compiler & acyclic shape-dependency source/sink peeling -> `ShaclQuotaException` |
| `maxRegexPatternLength` | `1,024` | `256` | `ShapesGraph.compile` XPath regex parser (code points) -> `ShaclQuotaException` |
| `maxRegexStates` | `4,096` | `1,024` | `ShapesGraph.compile` Thompson NFA pre-unroll & builder -> `ShaclQuotaException` |
| `maxRegexInputLength` | `65,536` | `16,384` | `sh:pattern` `q`, `qi`, & Thompson NFA evaluator (code points) -> `ShaclQuotaException` |
| `maxListLength` | `10,000` | `2,000` | Compile & runtime `SHACL-list` walks -> `ShaclQuotaException` |
| `maxActiveRecursionDepth` | `512` | `128` | Runtime heap evaluation stack depth -> `ShaclQuotaException` |
| `maxEvaluationSteps` | `2,000,000` | `250,000` | Target scans, shape frames, path edges, NFA transitions / `q` scans, `lessThan` pairs -> `ShaclQuotaException` |
| `maxValidationResults` | `100,000` | `10,000` | Per-node `details` `subtreeSize`, emitted results, & `ShapeAssignment`s -> `ShaclQuotaException` |
| `maxEntailedTriples` | `250,000` | `50,000` | `package:shacl/entailment.dart` -> `ShaclQuotaException` |

*Note on `ShaclQuotaKind.regexBackreference` (`12` `ShaclQuotas` fields vs. `13` `ShaclQuotaKind` variants):* In `0.1.0`, valid closed-group XPath backreferences (`\1`–`\9` and `\10+`) represent an unconditional `limit: 0` compile-time ceiling on the built-in linear-time Thompson NFA (`ShaclQuotaException(..., kind: ShaclQuotaKind.regexBackreference, limit: 0, observed: backreferenceNumber)`), with no configurable positive field on `ShaclQuotas`.

```dart
final class ShaclQuotas {
  ShaclQuotas({
    int maxImports = 64,
    int maxImportDepth = 16,
    int maxTotalShapesTriples = 250000,
    int maxCompileDepth = 256,
    int maxRegexPatternLength = 1024,
    int maxRegexStates = 4096,
    int maxRegexInputLength = 65536,
    int maxListLength = 10000,
    int maxActiveRecursionDepth = 512,
    int maxEvaluationSteps = 2000000,
    int maxValidationResults = 100000,
    int maxEntailedTriples = 250000,
  }); // Throws RangeError if any ceiling is <= 0.

  static const ShaclQuotas defaults;
  static const ShaclQuotas untrusted;

  final int maxImports;
  final int maxImportDepth;
  final int maxTotalShapesTriples;
  final int maxCompileDepth;
  final int maxRegexPatternLength;
  final int maxRegexStates;
  final int maxRegexInputLength;
  final int maxListLength;
  final int maxActiveRecursionDepth;
  final int maxEvaluationSteps;
  final int maxValidationResults;
  final int maxEntailedTriples;

  ShaclQuotas copyWith({
    int? maxImports,
    int? maxImportDepth,
    int? maxTotalShapesTriples,
    int? maxCompileDepth,
    int? maxRegexPatternLength,
    int? maxRegexStates,
    int? maxRegexInputLength,
    int? maxListLength,
    int? maxActiveRecursionDepth,
    int? maxEvaluationSteps,
    int? maxValidationResults,
    int? maxEntailedTriples,
  });
}

enum ShaclWarningCode {
  incompleteConstraintComponentParameters,
  emptyBlankNodeExpression,
  unrecognizedShaclNamespacePredicate,
  ignoredDataGraphShapesGraph,
  recommendedMinListLength,
}
typedef ShaclWarningCallback = void Function(ShaclWarning warning);

final class ShaclWarning {
  ShaclWarning({
    required this.code,
    required String message,
    this.syntaxRuleId,
    RdfTerm? subject,
    Iri? predicate,
  });
  final ShaclWarningCode code;
  final String? syntaxRuleId;
  final String? redactedSubject;
  final String? redactedPredicate;
  final String message;
}

enum ShaclExtensionProfile {
  nodeExpressions,
  dynamicShacl,
  sparql,
  entailment,
  customConstraintComponent,
}

enum ShaclQuotaKind {
  maxImports,
  maxImportDepth,
  maxTotalShapesTriples,
  maxCompileDepth,
  maxRegexPatternLength,
  maxRegexStates,
  maxRegexInputLength,
  regexBackreference,
  maxListLength,
  maxActiveRecursionDepth,
  maxEvaluationSteps,
  maxValidationResults,
  maxEntailedTriples,
}

final class ShaclEvaluationFrame {
  ShaclEvaluationFrame({
    required RdfSubject shape,
    required RdfTerm focusNode,
    ShaclPath? path,
  });
  final String redactedShape;
  final String redactedFocusNode;
  final String? redactedPath;
}

sealed class ShaclException implements Exception {
  String get message;
}
final class ShaclIllFormedShapesGraphException extends ShaclException {
  ShaclIllFormedShapesGraphException(
    String message, {
    this.syntaxRuleId,
    RdfTerm? subject,
    Iri? predicate,
  });
  final String? syntaxRuleId;
  final String? redactedSubject;
  final String? redactedPredicate;
  @override
  final String message;
}
final class ShaclUnsupportedProfileException extends ShaclException {
  ShaclUnsupportedProfileException(
    String message, {
    required this.profile,
    RdfTerm? subject,
    Iri? predicate,
  });
  final ShaclExtensionProfile profile;
  final String? redactedSubject;
  final String? redactedPredicate;
  @override
  final String message;
}
final class ShaclImportsException extends ShaclException {
  ShaclImportsException(
    String message, {
    required Iri importIri,
    Iri? conflictingIri,
  });
  final String redactedImportIri;
  final String? redactedConflictingIri;
  @override
  final String message;
}
final class ShaclEvaluationFailureException extends ShaclException {
  ShaclEvaluationFailureException(
    String message, {
    Iterable<ShaclEvaluationFrame> trace = const <ShaclEvaluationFrame>[],
  }); // Elides > 64 frames to 32 head + 32 tail (<= 64 unmodifiable frames).
  final List<ShaclEvaluationFrame> redactedTrace;
  @override
  final String message;
}
final class ShaclQuotaException extends ShaclException {
  ShaclQuotaException(
    String message, {
    required this.kind,
    required this.limit,
    required this.observed,
  });
  final ShaclQuotaKind kind;
  final int limit;
  final int observed;
  @override
  final String message;
}
```

*   **Bounded Long-IRI Fragment-Preserving Diagnostic-Boundary Scrubbing (Core §6.15):** Programmatic `ValidationReport.results` and `ValidationReport.toGraph()` retain exact `RdfTerm` values for Core §6.9 conformance. Every `ShaclException`, `ShaclWarning`, `ShaclEvaluationFrame`, `ValidationReport.toString()`, and `ValidationResult.toString()` / `diagnosticSummary()` accepts typed `RdfTerm` / `Iri` / `ShaclPath` inputs and scrubs them at construction time on an `O(1)` iterative stack using `formatDiagnosticExcerpt` (publicly exported by [`package:rdf_dart/rdf_dart.dart`](../../packages/rdf_dart/lib/rdf_dart.dart), implemented in [`diagnostics.dart`](../../packages/rdf_dart/lib/src/diagnostics.dart); `message` inputs are sanitized via `formatDiagnosticExcerpt(message, maxCodeUnits: 256)`):
    *   `scrubDiagnosticIri(Iri iri)` slices the IRI base substring prior to `'?'` / `'#'` (stripping any `?query` component). When `iri.hasFragment` is `false`, it formats `formatDiagnosticExcerpt(base, maxCodeUnits: 120)`; when `iri.hasFragment` is `true`, it formats `'${formatDiagnosticExcerpt(base, maxCodeUnits: 88)}#${formatDiagnosticExcerpt(iri.fragment!, maxCodeUnits: 32)}'` so `#LocalName` fragments survive even on `> 120`-code-unit ontology IRIs while masking `//userinfo@` credentials and escaping all Unicode `Bidi_Control` / control / lone-surrogate code units.
    *   `scrubDiagnosticTerm(RdfTerm term)` formats `IriTerm` as `<${scrubDiagnosticIri(term.iri)}>`, `BlankNode` as `'_:${formatDiagnosticExcerpt(debugLabel, maxCodeUnits: 64)}'` when `term.debugLabel` is non-null and non-empty (and `term.toString()` otherwise), `Literal` as `<redacted-literal^^${scrubDiagnosticIri(term.datatype.iri)}>`, and nested RDF 1.2 `TripleTerm`s iteratively as `<<( s p o )>>`, halting stack traversal immediately with `'...'` once the output buffer reaches `256` UTF-16 code units.
    *   `scrubDiagnosticPath(ShaclPath path)` formats `ShaclPath` trees iteratively in SPARQL path syntax (`<iri>`, `p1 / p2`, `p1 | p2`, `^elt`, `elt*`, `elt+`, `elt?`, parenthesizing compound operands) via `scrubDiagnosticIri`, halting traversal immediately with `'...'` at `256` UTF-16 code units. Cycle traces are middle-elided to `<= 64` raw `(shape, focusNode, path)` entries (`32` head + `32` tail) *before* constructing `ShaclEvaluationFrame`s so composite paths or deep `TripleTerm`s never cause multi-megabyte diagnostic allocations.

### 7. Multi-Runtime W3C `sht:Core` Test Codegen (`174` Tests) and Web DCE Verification

*   **Inlined W3C Test Generator ([`packages/shacl/tool/generate_w3c_shacl_tests.dart`](../../packages/shacl/tool/generate_w3c_shacl_tests.dart) -> [`packages/shacl/test/w3c_core_test.dart`](../../packages/shacl/test/w3c_core_test.dart)):**
    *   Walks [`specs/data-shapes-gh-pages/shacl12-test-suite/tests/manifest.ttl`](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/manifest.ttl) transitively via a dedicated SHACL `mf:include` + optional `mf:entries` walker (`mf:` = `http://www.w3.org/2001/sw/DataAccess/tests/test-manifest#`, `sht:` = `http://www.w3.org/ns/shacl-test#`), selecting every `sht:Validate` entry whose `mf:requires` is `{sht:Core}` (`173` under [`tests/core/manifest.ttl`](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/manifest.ttl) plus `1` under [`tests/sparql/scope-interactions/complex-sequence-inverse-path/manifest.ttl`](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/sparql/scope-interactions/complex-sequence-inverse-path/manifest.ttl) = `174` tests, asserting every selected entry's `mf:result` is a `sh:ValidationReport`), reusing CLI/list/file-check helpers from [`w3c_test_codegen.dart`](../../packages/rdf_dart/tool/w3c_test_codegen.dart) and emitting the [W3C Software and Document License](https://www.w3.org/Consortium/Legal/copyright-software) header required by [`LICENSE.md`](../../specs/data-shapes-gh-pages/LICENSE.md).
    *   Inlines raw Turtle source strings and expected report strings directly into generated [`packages/shacl/test/w3c_core_test.dart`](../../packages/shacl/test/w3c_core_test.dart), which is **committed to git** (and excluded only from published `pub.dev` archives via [.pubignore](../../packages/shacl/.pubignore)) so fresh git clones execute all `174` tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` without `dart:io` or [`specs/`](../../specs/). When regenerating fixtures locally against [`specs/data-shapes-gh-pages`](../../specs/data-shapes-gh-pages/) (populated from `https://github.com/w3c/data-shapes` `gh-pages` at the `17 December 2026` `WD-shacl12-core-20261217` snapshot containing `163` `sht:approved` + `11` `sht:proposed` = `174` `sht:Core` tests), `--check` verifies zero drift (exiting `0` with a skip notice only when git-ignored [`specs/`](../../specs/) is absent).
    *   Tags each generated `test(...)` with `'sht-approved'` (`163` tests) or `'sht-proposed'` (`11` tests) from `mf:status`, registered in [`packages/shacl/dart_test.yaml`](../../packages/shacl/dart_test.yaml) (both enabled by default).
    *   **W3C Harness Semantics ([`test/src/w3c_report_matcher.dart`](../../packages/shacl/test/src/w3c_report_matcher.dart)):**
        1.  Decodes each unique resolved Turtle graph URI per test case **once** (`turtle.decode(src, baseIri: ...)`), sharing the same `Graph` instance (wrapped in `.asUnmodifiable()`) whenever `manifest`, `sht:shapesGraph`, and `sht:dataGraph` resolve to the same URI (`<>`), and compiles directly via `ShapesGraph.compile(shapesGraph)` (all `174` `sht:Core` entries produce `sh:ValidationReport`s with `0` `sht:Failure`, `0` `sh:entailment`, and `0` `owl:imports` / `sh:shapesGraph` entries).
        2.  Configures `ValidationOptions` from `mf:result` assertions (`conformanceDisallows` from `sh:conformanceDisallows` as in [conformance-disallows-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/validation-reports/conformance-disallows-001.ttl), plus `includeDetails` / `includeShapeAssignments` / `includeShapesGraphWellFormed` strictly when `mf:result` asserts `sh:detail`, `sh:nodeAssignmentCount` / `sh:assignment`, or `sh:shapesGraphWellFormed`).
        3.  Extracts both actual `report.toGraph()` and expected `mf:result` subgraphs via a **rooted traversal** starting from the `sh:ValidationReport` node (preventing unrooted data/shape `rdf:type` leakage on shared `<>` graphs): traverses `sh:result`, `sh:detail`, `sh:assignment`, and all complex path and `rdf:List` triples (`rdf:first`, `rdf:rest`, `sh:alternativePath`, `sh:inversePath`, `sh:zeroOrMorePath`, `sh:oneOrMorePath`, `sh:zeroOrOnePath`) reachable from blank-node `sh:resultPath` values, **without** traversing outgoing triples of blank-node `sh:focusNode`, `sh:value`, or `sh:sourceShape` objects, and retains `sh:resultMessage` triples in `actualSubgraph` iff `expectedSubgraph` contains at least one triple with predicate `Shacl.resultMessage`.
        4.  Partitions `manifestOwnedTriples` (rooted `mf:Manifest`, `mf:entries`, `mf:action`, and `mf:result` `expectedSubgraph` triples in `manifestGraph`) from non-manifest input triples to compute `sharedInputBlankNodes = (identical(shapesGraph, manifestGraph) ? blankNodesIn(shapesGraph.triples.difference(manifestOwnedTriples)) : <BlankNode>{}) ∪ (identical(dataGraph, manifestGraph) ? blankNodesIn(dataGraph.triples.difference(manifestOwnedTriples)) : <BlankNode>{})` (traversing nested `TripleTerm`s), and skolemizes `bnode in sharedInputBlankNodes` **exclusively** inside `sh:focusNode`, `sh:value`, and `sh:sourceShape` object values (including nested `TripleTerm`s) across both `actualSubgraph` and `expectedSubgraph` prior to calling [`areGraphsIsomorphic`](../../packages/rdf_dart/lib/isomorphism.dart)—preserving shared input blank-node identity on `<>` tests ([personexample.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/complex/personexample.ttl), [nodeKind-001.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/property/nodeKind-001.ttl)) while keeping structural `sh:ValidationReport`, `sh:ValidationResult`, `sh:ShapeAssignment`, `sh:resultPath`, and separate-file blank nodes existential—and formats tuple-level missing vs. unexpected result diffs on failure.
*   **Web Dead-Code-Elimination Smoke Test ([`packages/shacl/test/tree_shaking_smoke_test.dart`](../../packages/shacl/test/tree_shaking_smoke_test.dart), `@TestOn('vm')`):**
    *   Compiles two minimal entry points with `dart compile js -O1 --packages=...` and inspects compiled JS output to verify:
        1.  Importing `package:shacl/shacl.dart` (`ShapesGraph.compile` + `validate`) excludes `RdfReasoner`, `TurtleDecoder`, `TurtleEncoder`, `NTriplesDecoder`, `ClientException`, `compareXsdGregorianPartialTimeline`, and `compareXsdDurationFourBaselines` (note `XsdDatatypes.byIri` retains the 39 XSD codec singletons for `sh:datatype` lexical validation).
        2.  Positive control: importing `package:shacl/entailment.dart` and validating a shapes graph declaring `(s, Shacl.entailment, ShaclEntailmentRegimes.rdfs)` with `RdfEntailmentStrategy.standard()` retains `RdfReasoner` while still excluding `TurtleDecoder`, `NTriplesDecoder`, and `ClientException`.

--------------------------------------------------------------------------------

## Alternatives Considered

### Alternative A: Coinductive Cycle-Breaking, Compile-Time Static Cycle Rejection, or Polarity-Stratified Fixed-Point Recursion in `0.1.0`

*   **Pros:** Assuming active `(shape, focusNode)` pairs conform avoids recursion errors on cyclic data in three lines of code; rejecting static Core §6.7.3 recursive shapes at compile time eliminates runtime cycle tracking; polarity-stratified coinductive fixed-point evaluation handles cyclic RDF data graphs across positive-only shape cycles (`Alice foaf:knows Bob . Bob foaf:knows Alice .`).
*   **Cons:** Coinductive cycle-breaking across `sh:not`, `sh:xone`, or `sh:condition` is logically unsound (`S = sh:not S` contradicts itself) and makes outcomes depend on focus-node traversal order; rejecting all static recursive shapes forbids validating finite acyclic trees and DAGs (`skos:broader` hierarchies, parent/child chains); shipping polarity-stratified fixed-point semantics in `0.1.0` commits the package to a non-standard recursion dialect while W3C SHACL 1.2 Core §6.7.3 intentionally leaves recursion undefined.
*   **Reason for Rejection:** Allowing static recursive shapes at compile time while failing deterministically with a SHACL Core §6.7.1 evaluation failure whenever an active runtime `(shape, focusNode)` pair repeats preserves logical soundness and evaluation-order determinism across finite trees and DAGs, matches the §6.7.1 failure specification, and keeps an opt-in fixed-point recursion mode additive for `0.5.0+`.

### Alternative B: Private Temporal Ordering Inside `package:shacl`, SPARQL Numeric Promotion Inside `package:xsd`, or a Central XSD Ordering Dispatcher

*   **Pros:** Implementing calendar/duration ordering privately inside `package:shacl` avoids releasing `package:xsd` `1.2.0`; putting SPARQL `<` promotion inside `package:xsd` keeps all literal comparison code in one package; a central `XsdValueKey` or `XsdDatatypes` ordering dispatcher offers one uniform dynamic call site.
*   **Cons:** Private ordering inside `package:shacl` duplicates XSD 1.1 `±14:00` timezone and leap-year arithmetic needed by `package:xsd` callers and `0.2.0+` `Node Expressions` / `SPARQL`; pushing SPARQL 1.2 cross-primitive numeric promotion (`xsd:decimal -> xsd:float` / `xsd:double`) into `package:xsd` violates `package:xsd`'s XSD 1.1 §2.2.1 disjoint primitive-space contract ([`value_key.dart`](../../packages/xsd/lib/src/value_key.dart)); and routing ordering through a central dispatcher (or calling `XsdDuration.partialCompareTo` for `yearMonthDuration`/`dayTimeDuration`) retains `XsdGYear`–`XsdGDay` and 4-baseline mixed `XsdDuration` comparators in compiled web bundles even though SPARQL 1.2 §17.3 never uses them.
*   **Reason for Rejection:** Exposing W3C XSD 1.1 Part 2 partial and timeline ordering directly via `compareTimelineTo` / `partialCompareTo` instance methods returning an `Xsd`-prefixed `XsdOrdering` enum across all nine XSD calendar/duration classes (plus single-step `XsdDecimal.toFloat32()`) in `package:xsd` `1.2.0` while dispatching SPARQL 1.2 §17.3 operators (including direct `months`/`seconds` comparisons on `yearMonthDuration`/`dayTimeDuration`) inside `package:shacl` maintains clean specification boundaries and tree-shakeable web output (verified under `dart compile js -O1`).

### Alternative C: Publicly Sealing `ShaclConstraint`, `ShaclTarget`, and `ShaclNodeExpression`, Retaining Raw Shapes Graphs, or Including `0.5.0+` UI/Incompleteness Helpers in `0.1.0`

*   **Pros:** Publicly `sealed` root interfaces allow exhaustive `switch` expressions across all `0.1.0` Core constraints, targets, and expressions; retaining the input shapes `Graph` inside `ShapesGraph` enables shape annotation getters without a `Graph` argument; shipping Core §6.11 metadata and §6.9.3.1 data-incompleteness readers alongside `sourceConstraint` / `customAnnotations` placeholder fields pre-populates later milestone surfaces early.
*   **Cons:** Adding `0.2.0+` `Node Expressions`, `Dynamic SHACL`, `SPARQL`, and `Inference Rules` subtypes to a publicly `sealed` root interface breaks every downstream exhaustive `switch`; `Graph.asUnmodifiable()` ([`graph.dart`](../../packages/rdf_dart/lib/src/graph.dart)) is a live wrapper over a mutable `Graph` while defensive ontology cloning doubles index memory; and shipping untested `0.5.0+` UI/incompleteness APIs or bare `RdfTerm? sourceConstraint` fields before blank-node subgraph deep-copy requirements land locks `0.1.0` into premature signatures.
*   **Reason for Rejection:** Sealing only closed Core grammars (`Shape` and 7-operator `ShaclPath`), keeping `ShaclConstraint`, `ShaclTarget`, and `ShaclNodeExpression` unsealed with `ShaclNodeExpression` slots in `0.1.0`, retaining zero raw `Graph` on `ShapesGraph`, and deferring `sourceConstraint`, `customAnnotations`, `ShaclMetadataReader`, and `DataIncompleteness` until their normative companion milestones (`0.2.0`–`0.5.0+`) avoids both SemVer breakage and ontology memory duplication.

### Alternative D: Programmatic Fluent Dart Shape-Builder DSL in `0.1.0`

*   **Pros:** Allows constructing shapes in pure Dart code without building an RDF `Graph` or decoding Turtle/JSON-LD strings.
*   **Cons:** Doubles the `0.1.0` public API surface across `39` constraint components, `7` targets, `7` path operators, and RDF 1.2 reifier annotations, and creates high API-churn risk when `0.2.0+` introduces `Dynamic SHACL` expression parameters, `Inference Rules`, or W3C SHACL Compact Syntax (`SHACL-C`).
*   **Reason for Rejection:** Compiling exclusively from RDF `Graph` inputs in `0.1.0` keeps RDF (`Graph`, `package:rdf_dart/turtle.dart`, `package:jsonld`) as the single authoring source of truth while avoiding premature builder redesigns before `0.2.0+`.

### Alternative E: Embedding `owl:imports` Resolution Inside `ShapesGraph.compile` or Shipping `validateAsync` / `conformsAsync` in `0.1.0`

*   **Pros:** Folding `owl:imports` loading into `ShapesGraph.compile` / `compileAsync` offers a one-call compile shortcut, and shipping `validateAsync` / `conformsAsync` anticipates `0.4.0` `SparqlQueryExecutor` / `OxigraphStore` integration.
*   **Cons:** Running `owl:imports` inside `ShapesGraph.compile` by default causes `assembleShapesGraph* -> ShapesGraph.compile` pipelines and self-contained ontologies declaring `<> owl:imports <http://www.w3.org/ns/shacl#>` to fail offline, while maintaining an async continuation state machine across `39` synchronous Core components adds complexity and allocation overhead with zero `0.1.0` async validators.
*   **Reason for Rejection:** Isolating `owl:imports` and opt-in `sh:shapesGraph` assembly in `assembleShapesGraph` / `assembleShapesGraphAsync` lets `ShapesGraph.compile` remain purely synchronous over an already-assembled `Graph`, and adding `validateAsync` / `conformsAsync` to `final class ShapesGraph` in `0.4.0` is non-breaking.

### Alternative F: Translating XPath Regexes Onto Backtracking `dart:core` `RegExp`, Public `0.1.0` `hasMatch`-Only Regex SPI, or Rejecting Zero-Outgoing-Triple Blank Nodes in `sh:targetNode`

*   **Pros:** Translating XPath patterns to ECMA-262 source strings (with a star-height heuristic or an `allowUnboundedRegexBacktracking` fallback) reuses host `RegExp` directly and supports `\1`–`\9` backreferences; exposing a `hasMatch`-only `ShaclRegexEngine` plugin interface lets callers swap matchers in `0.1.0`; rejecting every `BlankNode` in `evalExpr` slots treats all blank nodes uniformly in Core.
*   **Cons:** Host ECMA-262 `RegExp` rejects XPath `\p{IsBlockName}` block escapes, lacks `v`-mode `[A-[B]]` class subtraction, diverges on `#x0A`-only `m` anchors, `\s`/`\d`/`\w`/`\i`/`\c`, and XPath 3.1 `case-variant` rules (`'ı'`, non-transitive Greek symbols), and suffers polynomial/exponential backtracking on `a+a+a+a+a+a+b` (star height `1`) and `(a{1,50}){1,50}b` (star height `0`), while keeping a second built-in `RegExp` translator solely for `\1`–`\9` backreferences (`0 / 174` `sht:Core` tests) duplicates XPath 3.1 translation logic, and freezing a `hasMatch`-only `ShaclRegexEngine` SPI in `0.1.0` precedes `0.2.0` `sparql:replace` capture-group substitution requirements. Meanwhile, rejecting zero-outgoing-triple blank nodes in `sh:targetNode` fails approved W3C `sht:Core` test [nodeKind-002.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/nodeKind-002.ttl) (`sh:targetNode _:bob`).
*   **Reason for Rejection:** Executing backreference-free XPath 3.1 regex ASTs on a single built-in pure-Dart Thompson NFA simulator over `input.runes` (bounded by `maxRegexStates` and metered by `maxEvaluationSteps`, with a ~6–8 KB Unicode block interval table, `< 400`-byte XPath `case-variant` delta table, instance-scoped character-class predicates, compile-time `\1`–`\9` backreference rejection via `ShaclQuotaKind.regexBackreference`, and `CompileOptions.regexEngine` deferred to `0.2.0+`) guarantees `O(|states| * |input|)` worst-case execution without duplicate engines or premature SPI lock-in, and compiling zero-outgoing-triple blank nodes on `sh:targetNode`/`sh:values`/`sh:defaultValue` into `package-internal` `EmptyNodeExpression` passes [nodeKind-002.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/core/node/nodeKind-002.ttl) with zero `0.1.0` -> `0.2.0` behavioral drift.

### Alternative G: Silently Skipping Unenabled Extension Hooks or Rejecting Unknown Non-Validating Predicates

*   **Pros:** Silently skipping unenabled `sh:sparql`, `sh:entailment`, or non-empty blank-node expressions allows any multi-profile shapes graph to run without configuration; rejecting all unrecognized predicates on shapes catches typos without a warning callback.
*   **Cons:** Silently skipping active constraints or entailments returns false-positive `sh:conforms true` reports on invalid data (violating Core §1.4 on `sh:entailment`); rejecting unknown predicates on shapes violates Core §6.11 and breaks ontologies annotated with `rdfs:*`, `skos:*`, `dcterms:*`, or `shui:*`.
*   **Reason for Rejection:** Failing closed with `ShaclUnsupportedProfileException` exclusively on *active* unenabled execution hooks while ignoring non-validating annotations and passive `sh:declare` / `sh:rule` metadata (surfaced via `ShaclWarningCallback`) prevents silent false positives without breaking annotated or self-hosted graphs (`shacl-shacl`).

### Alternative H: Importing `package:rdf_dart/reasoner.dart` or RDF Text Codecs in `package:shacl/shacl.dart`, Uncanonicalized Standalone `ent:D` Support, or Suppressing Quota Exceptions in `sh:someValue`

*   **Pros:** Bundling `RdfReasoner` and Turtle decoding in `package:shacl/shacl.dart` avoids a second [entailment.dart](../../packages/shacl/lib/entailment.dart) barrel; mapping `sh:entailment ent:D` directly to `RdfReasoner.d` adds a fourth regime constant with zero graph projection code; catching all `ShaclException`s uniformly inside `sh:someValue` simplifies exception plumbing.
*   **Cons:** Importing [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart) or text codecs in `package:shacl/shacl.dart` pulls `RdfReasoner`, all 42 datatype descriptors, and parser tables into minimal web builds; `RdfReasoner.materialize` returns `<Triple>{}` for `EntailmentRegime.d` without canonicalizing lexical forms (`"01"^^xsd:integer` vs. `"1"^^xsd:integer`), causing syntactic Core validators (`sh:hasValue`, `sh:maxCount`) to violate Core §1.4; and catching `ShaclQuotaException` inside `sh:someValue` (Core §6.10.8.3) lets adversarial graphs bypass `maxEvaluationSteps` whenever one sibling value node conforms.
*   **Reason for Rejection:** Isolating `RdfReasoner` in opt-in `package:shacl/entailment.dart` over `{simple, rdf, rdfs}` (failing closed on standalone `ent:D`) preserves web tree-shaking and Core §1.4 soundness, and keeping `ShaclQuotaException` outside 3-valued conformance outcomes guarantees immediate uncaught DoS aborts.

--------------------------------------------------------------------------------

## Risks & Mitigations

| Risk | Severity | Mitigation |
| :--- | :--- | :--- |
| **W3C SHACL 1.2 Working Draft volatility (`sh:singleLine` marked "At Risk" in Core §6.10.4.4; `11` `sht:proposed` tests)** | Medium | Pin the `17 December 2026` Working Draft baseline in package docs while `package:shacl` is `0.x`, tag generated W3C tests with `sht-approved` (`163`) and `sht-proposed` (`11`) in [dart_test.yaml](../../packages/shacl/dart_test.yaml) so CI can monitor or filter each set independently, and defer unfinalized UI/profiling helpers to `0.5.0+`. |
| **User-authored shapes containing non-regular XPath backreferences (`\1`–`\9`) or large `{m,n}` repetitions** | Low | Execute all backreference-free patterns on the `O(\|states\| * \|input\|)` Thompson NFA simulator with `O(1)` pre-unroll `maxRegexStates` checks and `maxEvaluationSteps` transition metering, reject `\1`–`\9` backreferences deterministically with `ShaclQuotaException(..., kind: ShaclQuotaKind.regexBackreference, limit: 0, observed: ...)`, and reserve `CompileOptions.regexEngine` as an additive `0.2.0+` extension once `sparql:replace` capture-group requirements are finalized. |
| **3x `InMemoryGraph` RAM expansion when inverse paths or predicate scans trigger lazy `_pos` and `_osp` indexes** | Medium | Never wrap `context.dataGraph` in a view that calls `base.match(predicate: ...)` / `base.match(object: ...)` during entailment (construct `InMemoryGraph(context.dataGraph.triples)..addAll(delta)` only when `delta.isNotEmpty`), stream `sh:targetWhere` candidates via eager `_spo` without extra `HashSet` allocations, retain zero shapes `Graph` inside `ShapesGraph`, check `ValidationResult` `subtreeSize <= maxValidationResults` upon construction, and enforce `maxEvaluationSteps` / `maxValidationResults` bounds. |
| **SHACL 1.0 -> SHACL 1.2 migration surprises (`conformanceDisallows` default `{Violation, Warning, Info}` and `subClassOfInShapesGraph: false`)** | Low | Provide unmodifiable `ShaclSeverity.defaultDisallowed` and `ShaclSeverity.violationsOnly` presets, document custom-severity inclusion in `conformanceDisallows` and `ValidationOptions(subClassOfInShapesGraph: true)` for split TBox/ABox architectures, and expose opt-in `includeShapeAssignments: true` (`ValidationReport.nodeAssignmentCount`) so vacuous `0`-target passes are auditable. |
| **`RdfReasoner.rdfsFull()` aborting on ill-typed data literals before `sh:datatype` runs** | Low | Default `RdfEntailmentStrategy.standard()` for `ent:RDFS` to strict W3C `RdfReasoner.rdfs()` (recognizing `{xsd:string, rdf:langString, rdf:dirLangString}`), reserving `RdfEntailmentStrategy.withFullDatatypes()` for datatype-consistent `rdf`/`rdfs` workflows and translating `InconsistentGraphException.result.witnesses` into literal-redacted `ShaclEvaluationFailureException`. |

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Privacy:**
    *   *Offline-by-default & zero untrusted graph injection:* `owl:imports` is never followed on `dataGraph` (Core §6.2); `ShapesGraph.compile` never performs import dereferencing; `sh:shapesGraph` in `dataGraph` is ignored unless `includeDataGraphShapesGraph: true` is passed to `assembleShapesGraph*`; and default loaders throw `ShaclImportsException` on any unregistered IRI.
    *   *DoS & stack containment:* Compilation, `SHACL-list` traversal, property-path evaluation, and shape validation execute in `O(1)` native Dart call-stack space (`>= 2,000`-depth shapes and lists complete without `StackOverflowError` on `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`), bounded by positive-validated `ShaclQuotas`, `O(1)` per-node `subtreeSize` detail-DAG bounds, and instance-scoped `O(|states| * |input|)` Thompson NFA regex matching metered against `maxEvaluationSteps` (rejecting `\1`–`\9` backreferences at compile time).
    *   *Diagnostic & log hygiene (Core §6.15):* Every `ShaclException`, `ShaclWarning`, `ShaclEvaluationFrame`, and `toString()` / `diagnosticSummary()` scrubs all diagnostic IRIs, paths, and terms uniformly via [`package:rdf_dart/rdf_dart.dart`](../../packages/rdf_dart/lib/rdf_dart.dart) `formatDiagnosticExcerpt`—stripping `?query` while preserving `#LocalName` fragments on overlong IRIs, masking `//userinfo@` credentials, escaping `Bidi_Control` / control / lone-surrogate characters, replacing every `Literal` lexical value with `<redacted-literal^^datatypeIri>` (including inside nested RDF 1.2 `TripleTerm`s), and capping composite term/path excerpts and elided traces (`<= 64` frames, `<= 256` code units per excerpt)—while `report.toGraph()` emits zero synthesized `sh:resultMessage` triples unless `includeDefaultMessages: true` is opted in.
*   **Performance, Memory & Web Bundle Size:**
    *   *Cross-runtime parity:* Identical validation results, `BigInt`/`XsdDecimal` `> 2^53 - 1` numeric precision, unbounded-`BigInt` 4-baseline `XsdDuration` ordering, single-step binary32 promotion, surrogate-adjusted Unicode scalar code-point string ordering, XPath 3.1 `case-variant` regex matching, and deterministic `LinkedHashSet` / `LinkedHashMap` result ordering across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.
    *   *Memory & DCE:* `0` retained shapes `Graph` bytes on compiled `ShapesGraph`; zero caller `dataGraph` mutation or forced secondary index materialization during entailment; zero global/static pattern or `[c1-c2]` `RegExp` cache growth across `ShapesGraph.compile` calls; `0` per-result detail/assignment allocations when `includeDetails` and `includeShapeAssignments` are `false`; and verified `dart compile js -O1` dead-code elimination of `RdfReasoner`, RDF text codecs, HTTP clients, and non-SPARQL Gregorian/mixed-duration ordering helpers.
*   **Rollout & Rollback:**
    *   *Phase-gated workspace release:* Release and verify `package:xsd` `1.2.0` first (keeping [`packages/rdf_dart/pubspec.yaml`](../../packages/rdf_dart/pubspec.yaml) pinned to `xsd: ^1.1.0` so `package:xsd` `1.2.0` can be rolled back without touching `iri`, `rfc8785`, `rdf_dart`, `jsonld`, `sparql`, or `oxigraph`), then land [`packages/shacl`](../../packages/shacl/) `0.1.0`. Rolling back `package:shacl` `0.1.0` requires only removing `- packages/shacl` from root [`pubspec.yaml`](../../pubspec.yaml) and [`packages/shacl/`](../../packages/shacl/), because zero existing workspace packages depend on `package:shacl`.

--------------------------------------------------------------------------------

## Additional Resources

*   **W3C SHACL 1.2 Specifications & Test Suite (Upstream Links Paired With Local [`specs/`](../../specs/) Snapshots):**
    *   [W3C SHACL 1.2 Core (17 December 2026 Working Draft, `WD-shacl12-core-20261217`)](https://www.w3.org/TR/shacl12-core/) (local snapshot: [SHACL 1.2 Core.html](../../specs/SHACL%201.2%20Core.html))
    *   [W3C SHACL 1.2 Vocabulary Namespace](http://www.w3.org/ns/shacl#) (local snapshot: [shacl.ttl](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl))
    *   [W3C SHACL 1.2 Test Suite](https://w3c.github.io/data-shapes/shacl12-test-suite/), [W3C Data Shapes Upstream Repository (`gh-pages`)](https://github.com/w3c/data-shapes), and [W3C Software and Document License](https://www.w3.org/Consortium/Legal/copyright-software) (local snapshots: [`shacl12-test-suite`](../../specs/data-shapes-gh-pages/shacl12-test-suite/) and [LICENSE.md](../../specs/data-shapes-gh-pages/LICENSE.md))
    *   W3C SHACL 1.2 Companion Drafts (`0.2.0+` Roadmap):
        *   [W3C SHACL 1.2 Node Expressions](https://www.w3.org/TR/shacl12-node-expr/) (local snapshot: [SHACL 1.2 Node Expressions.html](../../specs/SHACL%201.2%20Node%20Expressions.html))
        *   [W3C SHACL 1.2 Inference Rules](https://www.w3.org/TR/shacl12-inference-rules/) (local snapshot: [SHACL 1.2 Inference Rules.html](../../specs/SHACL%201.2%20Inference%20Rules.html))
        *   [W3C SHACL 1.2 SPARQL-Related Features](https://www.w3.org/TR/shacl12-sparql/) (local snapshot: [SHACL 1.2 SPARQL-Related Features.html](../../specs/SHACL%201.2%20SPARQL-Related%20Features.html))
        *   [W3C SHACL 1.2 Profiling](https://www.w3.org/TR/shacl12-profiling/) (local snapshot: [SHACL 1.2 Profiling.html](../../specs/SHACL%201.2%20Profiling.html))
        *   [W3C SHACL 1.2 User Interfaces](https://www.w3.org/TR/shacl12-ui/) (local snapshot: [SHACL 1.2 User Interfaces.html](../../specs/SHACL%201.2%20User%20Interfaces.html))
        *   [W3C SPARQL 1.2 RL](https://www.w3.org/TR/sparql12-rl/) (local snapshot: [SPARQL 1.2 RL.html](../../specs/SPARQL%201.2%20RL.html))
*   **External W3C Normative Dependencies:**
    *   [W3C XSD 1.1 Part 2: Datatypes](https://www.w3.org/TR/xmlschema11-2/)
    *   [W3C XPath and XQuery Functions and Operators 3.1 (§5.6.1 Regular Expressions)](https://www.w3.org/TR/xpath-functions-31/)
    *   [W3C SPARQL 1.2 Query Language (§17.3 Operator Mapping)](https://www.w3.org/TR/sparql12-query/)
    *   [W3C OWL 2 Structural Specification (§3.4 Imports & Versioning)](https://www.w3.org/TR/owl2-syntax/)
*   **Workspace Design Specifications (`17` Sibling Documents):**
    *   [iri.md](./iri.md), [xsd.md](./xsd.md), [rfc8785.md](./rfc8785.md), [rdf_dart.md](./rdf_dart.md), [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md), [rdf_dart_reasoner.md](./rdf_dart_reasoner.md), [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md), [rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md), [jsonld.md](./jsonld.md), [jsonld_compaction_flattening_http.md](./jsonld_compaction_flattening_http.md), [jsonld_framing.md](./jsonld_framing.md), [sparql_gsp.md](./sparql_gsp.md), [sparql_protocol.md](./sparql_protocol.md), [sparql_protocol_server.md](./sparql_protocol_server.md), [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md), [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md)

--------------------------------------------------------------------------------

## Future Improvements

*   **`0.2.0` — W3C SHACL 1.2 Node Expressions, Dynamic SHACL, & Pluggable Regex/Substitution SPI:** Add `ShnexIris` / `Shnex`, implement the `shnex:*` and `sparql:*` function library (including `sparql:replace` and optional `CompileOptions.regexEngine` capture-group substitution), `sh:TripleTermExpression`, `sh:expression`, `sh:nodeByExpression` (adding a subgraph-materializing `sourceConstraint` descriptor on `final class ValidationResult`), and `Dynamic SHACL` expression-valued constraint parameters behind `ShaclNodeExpression` and `ShaclConstraint`.
*   **`0.3.0` — W3C SHACL 1.2 Inference Rules & Canonical `ent:D` Projection:** Compile `sh:TripleRule` and `sh:RuleSet` declarations into immutable rule attachments on `ShapesGraph` and execute `sh:RulesEntailment` / `sh:RuleSet` regime IRIs (and optional canonical D-literal projection) via `ShaclEntailmentStrategy.apply(ShaclEntailmentContext)` without retaining raw shapes `Graph`s.
*   **`0.4.0` — W3C SHACL 1.2 SPARQL-Related Features & Async Validation:** Add `package:shacl/sparql.dart` integrating `SparqlQueryExecutor` (`package:sparql` and `package:oxigraph`) for `sh:sparql`, `sh:SelectExpression`, `sh:SPARQLExprExpression`, `sh:SPARQLRule`, and `sh:ResultAnnotation` (adding `customAnnotations` on `final class ValidationResult`), plus additive `validateAsync` and `conformsAsync` methods on `ShapesGraph`.
*   **`0.5.0+` — W3C SHACL 1.2 Profiling, User Interfaces, Data Incompleteness, and Opt-In Stratified Recursion:** Add `sh:ShaclActivity` profiling provenance graphs, Core §6.11 UI metadata/form-group models (`ShaclMetadataReader`), Core §6.9.3.1 shapes-aware `DataIncompleteness` queries, and an opt-in polarity-stratified fixed-point recursion mode once W3C recursion profiles stabilize.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Implement Milestone 1 across **five sequential phases** touching **`48` target files** (`13` modified, `35` created; zero edits to `iri`, `rfc8785`, `rdf_dart`, `jsonld`, `sparql`, or `oxigraph`). Each phase leaves the workspace buildable, `dart analyze --fatal-infos`-clean, `dart doc --dry-run`-clean, and passing all active multi-runtime test suites across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm` without upward cross-tier imports. Multi-runtime test files under [`test/`](../../packages/shacl/test/) omit `dart:io`; VM-only [tree_shaking_smoke_test.dart](../../packages/shacl/test/tree_shaking_smoke_test.dart) carries `@TestOn('vm')`.

### Target Files to Create/Modify

#### Phase 1: `package:xsd` `1.2.0` Partial & Timeline Ordering and Single-Step `toFloat32()` (Independent Checkpoint — `12` Files: `11` Modified, `1` Created)

*Phase 1 Checkpoint: Before creating [`packages/shacl/`](../../packages/shacl/), verify `dart pub get`, `dart analyze --fatal-infos`, `dart format --output=none --set-exit-if-changed .`, and all six Phase 1 `package:xsd` and dependent-package regression commands in [Verification Plan](#verification-plan) exit `0` with [`packages/rdf_dart/pubspec.yaml`](../../packages/rdf_dart/pubspec.yaml)'s `xsd: ^1.1.0` constraint untouched.*

##### 1. [`./packages/xsd/pubspec.yaml`](../../packages/xsd/pubspec.yaml) (Modify)

*   **Type / Scope:** Package Manifest (`package:xsd` `1.2.0`)
*   **Rationale & Proposed Changes:** Bump `version: 1.2.0` and update `description:` to document W3C XSD 1.1 partial/timeline ordering alongside lexical validation, canonicalization, codecs, and value-space identity, with zero changes to `dependencies:` or `dev_dependencies:`.

##### 2. [`./packages/xsd/lib/src/ordering.dart`](../../packages/xsd/lib/src/ordering.dart) (Create)

*   **Type / Scope:** XSD 1.1 Four-Valued Partial & Timeline Ordering Kernel
*   **Rationale & Proposed Changes:**
    *   Define `enum XsdOrdering { less, equal, greater, indeterminate }` and its seven boolean convenience getters per Technical Plan §2.
    *   Implement `package-internal` core `±840`-minute timezone-cushion timeline comparison plus distinctly named `compareXsdGregorianPartialTimeline` (for the five `XsdG*` classes) and `compareXsdDurationFourBaselines` (unbounded-`BigInt` 4-baseline duration comparison converting `BigInt.from(months)` prior to `refYear * 12` addition) per Technical Plan §2.

##### 3. [`./packages/xsd/lib/src/values/xsd_decimal.dart`](../../packages/xsd/lib/src/values/xsd_decimal.dart) (Modify)

*   **Type / Scope:** `XsdDecimal.toFloat32()` Public Method
*   **Rationale & Proposed Changes:** Add `double toFloat32()` returning `0.0` when `isZero` and otherwise delegating `toString()` to `scanAndDecodeXsdFloat(..., isFloat32: true, decode: true).value` in [`float_kernel.dart`](../../packages/xsd/lib/src/float_kernel.dart) per Technical Plan §2 (zero edits to [`float_kernel.dart`](../../packages/xsd/lib/src/float_kernel.dart)).

##### 4. [`./packages/xsd/lib/src/values/xsd_date_time.dart`](../../packages/xsd/lib/src/values/xsd_date_time.dart) (Modify)

*   **Type / Scope:** `XsdDateTime.compareTimelineTo` Instance Method
*   **Rationale & Proposed Changes:** Add `XsdOrdering compareTimelineTo(XsdDateTime other)` per Technical Plan §2, leaving 7-property `operator ==` and `hashCode` untouched and without implementing `Comparable<XsdDateTime>`.

##### 5. [`./packages/xsd/lib/src/values/xsd_calendar_partials.dart`](../../packages/xsd/lib/src/values/xsd_calendar_partials.dart) (Modify)

*   **Type / Scope:** `compareTimelineTo` Instance Methods Across All 7 Partial Calendar Classes
*   **Rationale & Proposed Changes:** Add `XsdOrdering compareTimelineTo(...)` on `XsdDate` and `XsdTime` (via core timeline comparison) and on `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay`, and `XsdGDay` (delegating to `compareXsdGregorianPartialTimeline` and [`calendar_kernel.dart`](../../packages/xsd/lib/src/calendar_kernel.dart) `daysInCalendarMonth`) per Technical Plan §2, with zero central registry dispatcher.

##### 6. [`./packages/xsd/lib/src/values/xsd_duration.dart`](../../packages/xsd/lib/src/values/xsd_duration.dart) (Modify)

*   **Type / Scope:** `XsdDuration.partialCompareTo` Instance Method
*   **Rationale & Proposed Changes:** Add `XsdOrdering partialCompareTo(XsdDuration other)` implementing the `O(1)` total-order fast path and delegating mixed month/second pairs to `compareXsdDurationFourBaselines` per Technical Plan §2.

##### 7. [`./packages/xsd/lib/xsd.dart`](../../packages/xsd/lib/xsd.dart) (Modify)

*   **Type / Scope:** Public Barrel (`package:xsd/xsd.dart`)
*   **Rationale & Proposed Changes:** Add `export 'src/ordering.dart' show XsdOrdering;` alongside existing exports.

##### 8. [`./packages/xsd/test/temporal_and_duration_test.dart`](../../packages/xsd/test/temporal_and_duration_test.dart) (Modify)

*   **Type / Scope:** Multi-Runtime Temporal & Duration Ordering Unit Tests
*   **Rationale & Proposed Changes:**
    *   Verify `compareTimelineTo` across `XsdDateTime`, `XsdDate`, `XsdTime`, and `XsdG*`: cross-timezone timeline equality (`Z` vs. `-05:00`) paired with 7-property `!=` / `XsdValueKey` inequality, `±14:00` (`±840` min) `indeterminate` vs. `±14:00:01` determinate boundaries, `1972-02-29` `gMonthDay` ordering, and zoned month-end `gMonth`/`gYearMonth` `daysInCalendarMonth` clamping.
    *   Verify `XsdDuration.partialCompareTo`: `P2M` vs. `P1M + P31D` non-linear baseline comparison, `P1Y` vs. `P365D`/`P366D` and `P1M` vs. `P28D`–`P31D` indeterminacy, and `±XsdDuration.maxSafeMonths` with `4,096`-scale fractional seconds without `RangeError` across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 9. [`./packages/xsd/test/numeric_and_boolean_test.dart`](../../packages/xsd/test/numeric_and_boolean_test.dart) (Modify)

*   **Type / Scope:** Multi-Runtime Single-Step `XsdDecimal.toFloat32()` Unit Tests
*   **Rationale & Proposed Changes:** Add midpoint and boundary tests proving `XsdDecimal.toFloat32()` matches `XsdDatatypes.float.decode(d.toString())` without binary64->binary32 double-rounding across normal, subnormal, `0`, finite `(kFloat32Max, (2 - 2^-24) * 2^127)` rounding to `±kFloat32Max`, and `>= (2 - 2^-24) * 2^127` overflow to `±double.infinity`.

##### 10. [`./packages/xsd/README.md`](../../packages/xsd/README.md) (Modify)

*   **Type / Scope:** `package:xsd` Documentation (`1.2.0`)
*   **Rationale & Proposed Changes:** Document `XsdOrdering`, `compareTimelineTo`, `partialCompareTo` (contrasting 7-property `==` identity with timeline `XsdOrdering.equal`), and `XsdDecimal.toFloat32()`.

##### 11. [`./packages/xsd/CHANGELOG.md`](../../packages/xsd/CHANGELOG.md) (Modify)

*   **Type / Scope:** `package:xsd` Release Notes (`1.2.0`)
*   **Rationale & Proposed Changes:** Prepend `## 1.2.0` recording `XsdOrdering`, partial/timeline comparison methods across all nine calendar/duration classes, and `XsdDecimal.toFloat32()`.

##### 12. [`./docs/designs/xsd.md`](./xsd.md) (Modify)

*   **Type / Scope:** `package:xsd` Specification Supersession Note
*   **Rationale & Proposed Changes:** Extend the existing top `> [!NOTE]` banner under `## Overview` (`lines 11–12`) to record the additive `package:xsd` `1.2.0` API surface (`XsdOrdering`, `compareTimelineTo`, `partialCompareTo`, and `XsdDecimal.toFloat32()`) introduced by ([shacl.md](./shacl.md)) without creating consecutive alert blocks.

#### Phase 2: [`packages/shacl`](../../packages/shacl/) Workspace Scaffolding, Tier 0 Foundation, and Tier 1 Kernels & Models (`18` Files: `1` Modified, `17` Created)

*Phase 2 Checkpoint: `dart pub get`, `dart analyze --fatal-infos`, `(cd packages/shacl && dart doc --dry-run)`, and `(cd packages/shacl && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0` with zero Tier 2/3 references.*

##### 13. [`./pubspec.yaml`](../../pubspec.yaml) (Modify)

*   **Type / Scope:** Root Dart Pub Workspace Manifest
*   **Rationale & Proposed Changes:** Register `- packages/shacl` under `workspace:`.

##### 14. [`./packages/shacl/pubspec.yaml`](../../packages/shacl/pubspec.yaml) (Create)

*   **Type / Scope:** Package Manifest (`package:shacl` `0.1.0`)
*   **Rationale & Proposed Changes:** Declare `name: shacl`, `version: 0.1.0`, `description: Pure-Dart W3C SHACL 1.2 Core validation engine for RDF 1.1 and RDF 1.2 graphs across VM, JS, and Wasm.`, `repository: https://github.com/dropbear-software/rdf_dart`, `issue_tracker: https://github.com/dropbear-software/rdf_dart/issues`, `topics: [shacl, rdf, validation, linked-data, semantic-web]`, `resolution: workspace`, `environment: { sdk: ^3.14.0 }`, runtime `dependencies: { iri: ^1.0.0, rdf_dart: ^0.5.0, xsd: ^1.2.0 }` (zero third-party runtime dependencies), and `dev_dependencies: { lints: ^6.1.0, test: ^1.32.0 }`.

##### 15. [`./packages/shacl/analysis_options.yaml`](../../packages/shacl/analysis_options.yaml) (Create)

*   **Type / Scope:** Static Analysis Configuration
*   **Rationale & Proposed Changes:** Include [`../../analysis_options.yaml`](../../analysis_options.yaml) and enable `comment_references: true` to enforce workspace lints (including `public_member_api_docs` and `[identifier]` doc-comment reference verification across both public and internal declarations) across [`packages/shacl/`](../../packages/shacl/).

##### 16. [`./packages/shacl/dartdoc_options.yaml`](../../packages/shacl/dartdoc_options.yaml) (Create)

*   **Type / Scope:** API Documentation Verification Config
*   **Rationale & Proposed Changes:** Configure `broken-link`, `missing-from-search-index`, `orphaned-file`, and `unresolved-doc-reference` as fatal `dartdoc` errors (matching [`dartdoc_options.yaml`](../../packages/jsonld/dartdoc_options.yaml)). Tier 0 and Tier 1 doc comments use backtick code spans (`` `ShapesGraph` ``) rather than bracketed `[ShapesGraph]` links when mentioning Tier 2/3 types so zero upward `/// @docImport` directives are needed.

##### 17. [`./packages/shacl/dart_test.yaml`](../../packages/shacl/dart_test.yaml) (Create)

*   **Type / Scope:** Test Runner Tag Configuration
*   **Rationale & Proposed Changes:** Register `tags: { sht-approved: {}, sht-proposed: {} }` so both `sht:approved` (`163`) and `sht:proposed` (`11`) W3C `sht:Core` tests execute by default while supporting `-t sht-approved` or `-x sht-proposed` filtering.

##### 18. [`./packages/shacl/.pubignore`](../../packages/shacl/.pubignore) (Create)

*   **Type / Scope:** Pub Archive Exclusion Rules
*   **Rationale & Proposed Changes:** Exclude `.dart_tool/`, `build/`, `coverage/`, `doc/`, `pubspec.lock`, IDE metadata, [`tool/`](../../packages/shacl/tool/), and `test/w3c_*.dart` from published `pub.dev` tarballs while keeping [`test/w3c_core_test.dart`](../../packages/shacl/test/w3c_core_test.dart) tracked in git (matching [`.pubignore`](../../packages/jsonld/.pubignore)).

##### 19. [`./packages/shacl/LICENSE`](../../packages/shacl/LICENSE) (Create)

*   **Type / Scope:** Package License
*   **Rationale & Proposed Changes:** Add the workspace MIT License (`Copyright (c) 2025-2026 Dropbear Software`, matching [`LICENSE`](../../packages/xsd/LICENSE)).

##### 20. [`./packages/shacl/lib/src/vocab/shacl_iris.dart`](../../packages/shacl/lib/src/vocab/shacl_iris.dart) (Create)

*   **Type / Scope:** Tier 0 Single-Namespace `ShaclIris` (`254` `const String` Members) and `OwlIris` (`5` `const String` Members) Catalogs
*   **Rationale & Proposed Changes:** Define `ShaclIris` (`static const String namespace = 'http://www.w3.org/ns/shacl#'` plus `253` vocabulary term constants: all `250` non-empty, non-hyphenated `sh:<localName>` subjects in [`shacl.ttl`](../../specs/data-shapes-gh-pages/shacl12-vocabularies/shacl.ttl) plus `classShapeAssignment`, `nodeAssignmentCount`, and `assignment`) and `OwlIris` (`namespace`, `ontology`, `imports`, `versionIri`, `incompatibleWith`) under the collision-free 5-category rules in Technical Plan §3.3 (routing `sh:ConstraintComponent` to `constraintComponent` and `sh:ClassConstraintComponent` to `classConstraintComponent`, with zero `shnex:` members).

##### 21. [`./packages/shacl/lib/src/vocab/shacl_vocab.dart`](../../packages/shacl/lib/src/vocab/shacl_vocab.dart) (Create)

*   **Type / Scope:** Tier 0 `Shacl` (`253` Terms) and `Owl` (`4` Terms) Lazy `IriTerm` Catalogs
*   **Rationale & Proposed Changes:** Define `abstract final class Shacl` and `abstract final class Owl` exposing `static final IriTerm` constants corresponding 1:1 to every vocabulary term in `ShaclIris` and `OwlIris` **except** `namespace` (matching [`rdf_vocab.dart`](../../packages/rdf_dart/lib/src/vocab/rdf_vocab.dart)).

##### 22. [`./packages/shacl/lib/src/quotas.dart`](../../packages/shacl/lib/src/quotas.dart) (Create)

*   **Type / Scope:** Tier 0 `ShaclQuotas` & `ShaclWarning` Contracts
*   **Rationale & Proposed Changes:** Implement `ShaclQuotas` (public `ShaclQuotas({...})` constructor validating all `12` ceilings `> 0` with `RangeError`, private `const ShaclQuotas._(...)` backing `defaults` and `untrusted`, and `copyWith({...})`), `ShaclWarningCode` (`5` variants), `ShaclWarningCallback`, and `ShaclWarning` (`redactedSubject`, `redactedPredicate`, and `formatDiagnosticExcerpt`-sanitized `message` scrubbed at construction time) per Technical Plan §6.2.

##### 23. [`./packages/shacl/lib/src/diagnostics.dart`](../../packages/shacl/lib/src/diagnostics.dart) (Create)

*   **Type / Scope:** Tier 0 Bounded Long-IRI Fragment-Preserving Scrubber
*   **Rationale & Proposed Changes:** Implement `O(1)`-stack `scrubDiagnosticIri(Iri iri)` and `<= 256`-code-unit `scrubDiagnosticTerm(RdfTerm term)` (across `IriTerm`, `BlankNode`, `Literal`, and nested `TripleTerm`s, importing `formatDiagnosticExcerpt` from [`package:rdf_dart/rdf_dart.dart`](../../packages/rdf_dart/lib/rdf_dart.dart)) per Technical Plan §6.2, with zero Tier 1 imports.

##### 24. [`./packages/shacl/lib/src/exception.dart`](../../packages/shacl/lib/src/exception.dart) (Create)

*   **Type / Scope:** Tier 1 Closed `sealed class ShaclException` Hierarchy & Frame Formatter
*   **Rationale & Proposed Changes:** Implement `sealed class ShaclException implements Exception`, its five `final` subtypes (`ShaclIllFormedShapesGraphException` and `ShaclUnsupportedProfileException` with `redactedSubject`/`redactedPredicate`, `ShaclImportsException` with `redactedImportIri`/`redactedConflictingIri`, `ShaclEvaluationFailureException` eliding raw traces to `<= 64` frames before formatting, and `ShaclQuotaException`), `ShaclExtensionProfile` (`5` variants), `ShaclQuotaKind` (`13` variants including `regexBackreference`), and `ShaclEvaluationFrame` (using `<= 256`-code-unit `scrubDiagnosticPath` on `ShaclPath?`) per Technical Plan §6.2.

##### 25. [`./packages/shacl/lib/src/kernel/sparql_term_algebra.dart`](../../packages/shacl/lib/src/kernel/sparql_term_algebra.dart) (Create)

*   **Type / Scope:** Tier 1 SPARQL 1.2 §17.3 Relational Algebra, Range Bounds & Datatype Helpers
*   **Rationale & Proposed Changes:**
    *   Implement `SparqlOrderOp` (`lt`, `lte`, `gt`, `gte`), `CompiledRangeBound` pre-decoding, and SPARQL 1.2 §17.3 term comparison (including `float` + `float` and `decimal` -> `float`/`double` promotion, `package-internal` `compareCodePoints`, `compareTimelineTo` dispatch, and direct `months`/`seconds` duration comparison) per Technical Plan §5.3.
    *   Implement `str.runes.length` code-point counting (`STRLEN`), BCP-47 `matchesLanguageRange`, and `41`-datatype SPARQL 1.2 lexical validation plus non-SPARQL datatype IRI equality (`rdf:JSON`) per Technical Plan §5.2 without importing `package:rdf_dart/reasoner.dart`.

##### 26. [`./packages/shacl/lib/src/kernel/xpath_regex.dart`](../../packages/shacl/lib/src/kernel/xpath_regex.dart) (Create)

*   **Type / Scope:** Tier 1 XPath 3.1 `REGEX` Parser & Single Built-In Pure-Dart Thompson NFA Simulator
*   **Rationale & Proposed Changes:**
    *   Implement `{s, m, i, x, q}` flag validation (`pattern-regex`), `maxRegexPatternLength` / uniform `maxRegexInputLength` enforcement, and `maxEvaluationSteps`-metered `q` / instance-scoped `qi` matching per Technical Plan §4.4.
    *   Implement the XPath 3.1 §5.6.1 / XSD 1.1 Appendix G parser and compiler per Technical Plan §4.4 (including reluctant quantifiers, `(?:...)`, `\$`, `0xD800..0xDFFF` surrogate exclusion before `\p{C}`, strict `[a-zA-Z0-9-]+` `IsBlock` token validation against pre-normalized ~6–8 KB UCD block keys, instance-scoped 128-bit ASCII bitmasks + `< 400`-byte XPath `case-variant` delta table with zero unbounded static `RegExp` cache, and `BigInt` `{m,n}` `maxRegexStates` pre-unroll accounting).
    *   Enforce closed-before-use capture validation (`pattern-regex`), reject valid closed-group backreferences via `ShaclQuotaException(..., kind: ShaclQuotaKind.regexBackreference, limit: 0, observed: backreferenceNumber)`, and simulate backreference-free Thompson NFAs step-by-step per Technical Plan §4.4.

##### 27. [`./packages/shacl/lib/src/model/shacl_ast.dart`](../../packages/shacl/lib/src/model/shacl_ast.dart) (Create)

*   **Type / Scope:** Tier 1 Forward-Compatible Dart 3 AST, Severity, and `CompileOptions`
*   **Rationale & Proposed Changes:** Implement `Shape` (`NodeShape`, `PropertyShape` with library-private `._(...)` constructors, `package-internal` builder helpers, unmodifiable collection getters, and `isStaticallyDeactivated`), `ShaclPath` (`7` `final` subclasses + `package-internal` `scrubDiagnosticPath`), `ShaclConstraint`, `ShaclTarget` (`5` `final` subclasses), `ShaclNodeExpression` (`IriNodeExpression`, `LiteralNodeExpression`, and `package-internal` `EmptyNodeExpression`), `ShaclSeverity` (with `Set.unmodifiable` `defaultDisallowed` and `violationsOnly`), and `CompileOptions` (`quotas`, `onWarning`) per Technical Plan §3.1 and §3.2.

##### 28. [`./packages/shacl/lib/src/model/validation_report.dart`](../../packages/shacl/lib/src/model/validation_report.dart) (Create)

*   **Type / Scope:** Tier 1 `ValidationReport`, `ValidationResult`, & `ShapeAssignment`
*   **Rationale & Proposed Changes:** Implement `ShapeAssignment`, `ValidationResult` (library-private `._(...)` constructor, `package-internal` builder + `int subtreeSize`, unmodifiable `resultMessages`/`details`, `diagnosticSummary()`, `toString()`), and `ValidationReport` (library-private `._(...)` constructor, `package-internal` builder, unmodifiable `conformanceDisallows`/`results`/`assignments`, `isDefaultConformanceDisallows` set-equality check, scrubbed `toString()`, and iterative heap-stack `Graph toGraph()`) per Technical Plan §3.1 and §3.2.

##### 29. [`./packages/shacl/lib/shacl.dart`](../../packages/shacl/lib/shacl.dart) (Create)

*   **Type / Scope:** Primary Public Package Barrel (`package:shacl/shacl.dart`)
*   **Rationale & Proposed Changes:** Export public symbols via explicit `show` lists as each phase lands (using `/// @docImport 'src/...';` above `library;` for any bracketed library-level doc references), maintaining zero imports of `package:rdf_dart/reasoner.dart`, RDF text codecs, or `package:http`:
    *   *Phase 2 exports:* `Owl`, `OwlIris`, `Shacl`, `ShaclIris`, `ShaclQuotas`, `ShaclQuotaKind`, `ShaclWarning`, `ShaclWarningCallback`, `ShaclWarningCode`, `ShaclException`, `ShaclIllFormedShapesGraphException`, `ShaclUnsupportedProfileException`, `ShaclImportsException`, `ShaclEvaluationFailureException`, `ShaclQuotaException`, `ShaclEvaluationFrame`, `ShaclExtensionProfile`, `Shape`, `NodeShape`, `PropertyShape`, `ShaclPath`, `PredicatePath`, `SequencePath`, `AlternativePath`, `InversePath`, `ZeroOrMorePath`, `OneOrMorePath`, `ZeroOrOnePath`, `ShaclConstraint`, `ShaclTarget`, `NodeTarget`, `ClassTarget`, `SubjectsOfTarget`, `ObjectsOfTarget`, `WhereTarget`, `ShaclNodeExpression`, `IriNodeExpression`, `LiteralNodeExpression`, `ShaclSeverity`, `CompileOptions`, `ValidationReport`, `ValidationResult`, `ShapeAssignment`.
    *   *Phase 3 additions:* `LoadedShapesGraph`, `SyncShapesGraphLoader`, `AsyncShapesGraphLoader`, `InMemoryShapesGraphLoader`, `offlineSyncShapesGraphLoader`, `offlineAsyncShapesGraphLoader`, `assembleShapesGraph`, `assembleShapesGraphAsync`.
    *   *Phase 4 additions:* `ShaclEntailmentContext`, `ShaclEntailmentStrategy`, `ValidationOptions`, `ShapesGraph`.

##### 30. [`./packages/shacl/test/kernel_and_diagnostics_test.dart`](../../packages/shacl/test/kernel_and_diagnostics_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Unit Tests for Tier 0 & Tier 1 Kernels
*   **Rationale & Proposed Changes:**
    *   *Vocabularies & quotas:* Verify collision-free `Shacl`/`ShaclIris` (`253` terms / `254` `const String` members, including `constraintComponent` vs. `classConstraintComponent`, `namespace_`, `rulesEntailment`) and `Owl`/`OwlIris`, `ShaclSeverity.defaultDisallowed` unmodifiability, and `ShaclQuotas` `> 0` `RangeError` + `copyWith`.
    *   *`sparql_term_algebra`:* Verify `> 2^53 - 1` `BigInt`/`XsdDecimal` comparisons on `dart2js`, `float` + `float` and single-step `decimal -> float` promotion, surrogate-adjusted `U+E000` vs. `U+1F600` `compareCodePoints`, `NaN` / `±14:00` indeterminate rejection, and astral `runes.length`.
    *   *`xpath_regex`:* Verify `q`/`qi`/`x`/`m`/`s` flags, reluctant quantifiers, `(?:...)`, `\$`, `[a-z-[aeiou]]`, astral `\i`/`\c`, `0xD800..0xDFFF` exclusion from `\p{C}`, `\p{IsBasicLatin}` / `\p{IsGreek}` vs. invalid `\p{IsBasic_Latin}` / `\p{ASCII}`, XPath `case-variant` `i`-folding (`'ı'` <-> `'i'`, `'k'` <-> `U+212A`, `'ϴ'` `!=` `'ϑ'`), linear-time NFA on `^(a+)+$` with `maxEvaluationSteps` metering, `{m,n}` `maxRegexStates`, and `(\1)` `pattern-regex` vs. `(a)\1` `regexBackreference`.
    *   *AST & scrubbing:* Verify `ShaclPath` `< 2`-member `ArgumentError`, `materializeInto` tree unrolling, `> 120`-unit fragment-preserving `scrubDiagnosticIri`, and `<= 256`-unit capped `scrubDiagnosticTerm` / `scrubDiagnosticPath` across deep `TripleTerm`s and `10,000`-step paths.

#### Phase 3: Pre-Compile Graph Assembly & Demand-Driven Core §6.12 Compiler (`3` Created Files + Phase 3 Exports in `#29`)

*Phase 3 Checkpoint: `dart analyze --fatal-infos`, `(cd packages/shacl && dart doc --dry-run)`, and `(cd packages/shacl && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 31. [`./packages/shacl/lib/src/assembly/shapes_graph_loader.dart`](../../packages/shacl/lib/src/assembly/shapes_graph_loader.dart) (Create)

*   **Type / Scope:** Tier 2 `owl:imports` / `owl:versionIRI` / `sh:shapesGraph` Loaders & Pre-Compile Graph Assembly
*   **Rationale & Proposed Changes:**
    *   Implement `LoadedShapesGraph`, `SyncShapesGraphLoader`, `AsyncShapesGraphLoader`, `InMemoryShapesGraphLoader` (input map snapshotting, duplicate `owl:versionIRI` `ArgumentError`, and miss-only `withSyncFallback` / `withAsyncFallback`), and `offline*ShapesGraphLoader` per Technical Plan §3.1 (importing only Tier 0 and [`lib/src/exception.dart`](../../packages/shacl/lib/src/exception.dart)).
    *   Implement `assembleShapesGraph` and `assembleShapesGraphAsync` per Technical Plan §3.1 (`RdfSubject`-inclusive `H(G, u)` probing `requestedIri` when `requestedIri != u`, root `(O, V?)` pre-seeding preventing cyclic root re-import, entry and cumulative `maxTotalShapesTriples` checks, OWL 2 §3.4 `owl:incompatibleWith` and `V1 != V2` version-clash checks including `V1 != null && V2 == null`, root `BlankNode` preservation via `addAll`, and imported blank-node standardization via `mergeFrom`).

##### 32. [`./packages/shacl/lib/src/compiler/shapes_compiler.dart`](../../packages/shacl/lib/src/compiler/shapes_compiler.dart) (Create)

*   **Type / Scope:** Tier 2 Purely Synchronous `O(1)`-Stack Core §6.12 Shapes Compiler, 3-Way Disposition & Cycle-Reachability Analyzer
*   **Rationale & Proposed Changes:**
    *   Implement `package-internal` `compileShapesGraph(Graph shapesGraph, {CompileOptions options = const CompileOptions()})` enforcing entry `shapesGraph.length <= options.quotas.maxTotalShapesTriples` and producing an immutable zero-retained-graph compiled IR (with `O(1)` `shapesGraphWellFormed` certainty tracking) per Technical Plan §3.1, §3.2, and §4.1–§4.5.
    *   Enforce demand-driven shape/path/list reachability (`§4.1`), all `108` fatal Core §6.12 rules + `NodeShape` scope rejections (`reifierShape-node`, `path-values`, `path-defaultValue`) + unconditional `multiple-parameters` (`maxCount 1`) + separate `QualifiedMinCount`/`QualifiedMaxCount` constraints + `TripleTerm.from` reifier lookup (`§4.2`), 3-way non-Core disposition with 4-branch `ShaclExtensionProfile` attribution and `EmptyNodeExpression` (`§4.3`), and static `siblingShapes`, source/sink peeling (`maxCompileDepth` and `mayProduceFailure`), `rdfs:subClassOf`, and raw-graph `collectProperties(S)` pre-extraction (`§4.5`).

##### 33. [`./packages/shacl/test/compiler_and_assembly_test.dart`](../../packages/shacl/test/compiler_and_assembly_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Compiler, Well-Formedness & Import-Closure Unit Tests
*   **Rationale & Proposed Changes:**
    *   *Core §6.12 syntax & warnings:* Test fatal rules (`syntaxRuleId` attribution, `NodeShape` rejection of `sh:reifierShape`/`sh:values`/`sh:defaultValue`, unconditional `multiple-parameters`, `nodeKind-in` `BlankNode` list vs. `Rdf.nil`, `uniqueValuesFor-node`, separate `T_min`/`T_max` qualified reifier annotations, `severity-reifier-maxCount` vs. `deactivated-reifier-maxCount`) and `SHOULD` / incomplete-parameter warnings (`qualified-001`).
    *   *Core §6.1 / OWL 2 §3.4 assembly:* Test `^owl:versionIRI?/owl:imports` chaining (including `BlankNode` ontology headers), cyclic root re-import immunity (`graphIri: null` and versioned roots), anonymous `BlankNode` ontology coexistence, `owl:incompatibleWith` and `(O, V1)` vs. `(O, null)` clashes, root `BlankNode` preservation, and entry/cumulative `maxTotalShapesTriples`.
    *   *Reachability, hooks & depth:* Test `path-unused-001`, `nodeKind-002`, `shacl-shacl` passive metadata, `<> owl:imports sh:` offline compilation, untyped `sh:targetWhere []`, raw-graph `collectProperties` across deactivated shapes, `mayProduceFailure` sink peeling, 4-branch `ShaclUnsupportedProfileException` attribution, and `>= 2,000`-depth iterative compilation.

#### Phase 4: Synchronous `O(1)`-Stack Validator, 39 Core Components, and Opt-In [entailment.dart](../../packages/shacl/lib/entailment.dart) (`7` Created Files + Phase 4 Exports in `#29`)

*Phase 4 Checkpoint: `dart analyze --fatal-infos`, `(cd packages/shacl && dart doc --dry-run)`, and `(cd packages/shacl && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` exit `0`.*

##### 34. [`./packages/shacl/lib/src/validator/entailment_contract.dart`](../../packages/shacl/lib/src/validator/entailment_contract.dart) (Create)

*   **Type / Scope:** Tier 2 `ShaclEntailmentContext`, `ShaclEntailmentStrategy`, & `ValidationOptions`
*   **Rationale & Proposed Changes:** Define `ShaclEntailmentContext`, single-method `ShaclEntailmentStrategy`, and `ValidationOptions` (`subClassOfInShapesGraph = false`, `conformanceDisallows == null` defaulting to `ShaclSeverity.defaultDisallowed`, and no `onWarning`) per Technical Plan §3.1 and §6.1 without importing `package:rdf_dart/reasoner.dart`.

##### 35. [`./packages/shacl/lib/src/validator/path_evaluator.dart`](../../packages/shacl/lib/src/validator/path_evaluator.dart) (Create)

*   **Type / Scope:** Tier 2 Iterative Set-Deduplicated 7-Operator Path Evaluator & Core §6.9.4.2 Value-Node Resolver
*   **Rationale & Proposed Changes:** Implement set-deduplicated frontier evaluation across all `7` `ShaclPath` operators (including reflexive 0-step frontier inclusion on `ZeroOrMorePath` and `ZeroOrOnePath` even when `focusNode` is absent from `dataGraph`, metered against `maxEvaluationSteps`) plus Core §6.9.4.2 `shape.values` and `shape.defaultValue` resolution per Technical Plan §5.3.

##### 36. [`./packages/shacl/lib/src/validator/constraint_validators.dart`](../../packages/shacl/lib/src/validator/constraint_validators.dart) (Create)

*   **Type / Scope:** Tier 2 Evaluators for All `39` W3C SHACL 1.2 Core Constraint Components
*   **Rationale & Proposed Changes:**
    *   Implement all `39` Core constraint validators per Technical Plan §5.2 (`IriTerm`-before-`BlankNode`-list dispatch on `sh:class`/`sh:datatype`/`sh:nodeKind`/`sh:rootClass`, `sh:singleLine` with `sh:value = v`, single-result-per-list `sh:memberShape`/`sh:uniqueMembers`, static `siblingShapes` `sh:qualified*`, and `TripleTerm.from` `sh:reifierShape` + `sh:reificationRequired`).
    *   Implement 3-branch `sh:closed` (`false` -> no-op; `true` -> `directPropertyPathIris ∪ ignoredProperties` without auto-allowing `rdf:type`; `sh:ByTypes` -> `rdf:type`, `ignoredProperties`, and direct-type `collectProperties`), `sh:uniqueValuesFor` lazy per-(run, shape, property-list) set-tuple collision buckets over `targetNodes(S)` (including `dataGraph` `sh:shape` targets and `WhereTarget` failure propagation), reifier `messageOverrides` replacement, and per-component `ValidationResult.details` population per Technical Plan §5.1 and §5.2.

##### 37. [`./packages/shacl/lib/src/validator/validation_engine.dart`](../../packages/shacl/lib/src/validator/validation_engine.dart) (Create)

*   **Type / Scope:** Tier 2 `ShapesGraph` Facade & `O(1)`-Stack 3-Valued Heap-Frame Evaluator
*   **Rationale & Proposed Changes:**
    *   Implement `ShapesGraph` (`compile`, unmodifiable `shapes`, `shapeById`, unmodifiable `entailmentRegimes`, `validate`, `conforms`, `validateNode`, `conformsNode`) and runtime `unmet = entailmentRegimes.difference(options.assumedEntailments)` dispatch per Technical Plan §3.1, §5.1, and §6.1.
    *   Implement all `7` target mechanisms (including zero-`HashSet` `_spo`-streamed `sh:targetWhere` and `o is IriTerm` `sh:shape`), `ShapeAssignment` collection, `ValidationOptions.subClassOfInShapesGraph` per-run closure cache, top-level vs. memoized 3-valued conformance frames (with `O(1)` per-node `subtreeSize` checked at construction and charged once per top-level result), `mayProduceFailure` short-circuiting, Core §6.10.7 / §6.10.8.3 failure handling, and immediate uncaught `ShaclQuotaException` aborts per Technical Plan §5.1.

##### 38. [`./packages/shacl/lib/src/entailment/rdf_entailment_strategy.dart`](../../packages/shacl/lib/src/entailment/rdf_entailment_strategy.dart) (Create)

*   **Type / Scope:** Tier 3 `RdfEntailmentStrategy` & `ShaclEntailmentRegimeIris` / `ShaclEntailmentRegimes`
*   **Rationale & Proposed Changes:**
    *   Define `ShaclEntailmentRegimeIris` (`7` W3C regime IRIs + `namespace`) and `ShaclEntailmentRegimes` (`7` lazy `IriTerm`s, omitting `namespace`) per Technical Plan §6.1.
    *   Implement `RdfEntailmentStrategy` (`standard` forwarding `datatypes: extraDatatypes`, and `withFullDatatypes` eagerly caching `RdfReasoner.rdfsFull(datatypes: extraDatatypes).recognizedDatatypes` at factory construction; `O(1)` passthrough on empty or `{simple}` `entailmentIris`; `{simple, rdf, rdfs}` lattice-supremum `RdfReasoner.materialize` forwarding `maxDerivedTuples: context.quotas.maxEntailedTriples`; returning `InMemoryGraph(context.dataGraph.triples)..addAll(delta)` when `delta.isNotEmpty`; and witness-scrubbed `InconsistentGraphException` / `ReasonerComplexityException` translation) per Technical Plan §6.1.

##### 39. [`./packages/shacl/lib/entailment.dart`](../../packages/shacl/lib/entailment.dart) (Create)

*   **Type / Scope:** Opt-In Entailment Barrel (`package:shacl/entailment.dart`)
*   **Rationale & Proposed Changes:** Export `ShaclEntailmentRegimeIris`, `ShaclEntailmentRegimes`, and `RdfEntailmentStrategy` (using `/// @docImport 'src/entailment/...';` above `library;` for library doc links; the sole barrel in `package:shacl` importing `package:rdf_dart/reasoner.dart`).

##### 40. [`./packages/shacl/test/validator_and_entailment_test.dart`](../../packages/shacl/test/validator_and_entailment_test.dart) (Create)

*   **Type / Scope:** Multi-Runtime Validator, Recursion/Quota & Entailment Test Suite
*   **Rationale & Proposed Changes:**
    *   *Recursion, diamonds & quotas:* Test `>= 2,000`-depth shape/`SHACL-list` stack safety, 450-deep linear chain `includeDetails: true` exact `subtreeSize` counting (no `O(D^2)` quota breach), 30-level diamond linear-time conformance and failing-diamond `ShaclQuotaKind.maxValidationResults` abort, stack-relative cycle taint isolation, Core §6.10.7 propagation vs. §6.10.8.3 `sh:someValue` suppression, uncaught `ShaclQuotaException` inside `sh:someValue`, `conforms == validate.conforms` parity, and post-compile `shapesGraph` mutation immunity.
    *   *API, report & entailment:* Test `validateNode`/`conformsNode` (`ArgumentError` on unknown `shapeId`, `ShapeAssignment` recording, blank-node `sh:shape _:s` ignoring), `ValidationOptions.subClassOfInShapesGraph`, `shapesGraphWellFormed` (`true` vs. `null`), `includeDefaultMessages`, and `RdfEntailmentStrategy` (`dataGraph` non-mutation, empty/`{simple}` passthrough, `ent:D` rejection, `standard()` vs. `withFullDatatypes()` with `extraDatatypes`, witness-scrubbed `InconsistentGraphException`, and `assumedEntailments` bypass).

#### Phase 5: Inlined 174-Test W3C `sht:Core` Generator, Web DCE Verification, Example, and Workspace Docs (`8` Files: `1` Modified, `7` Created)

*Phase 5 Checkpoint: Generate and commit [`packages/shacl/test/w3c_core_test.dart`](../../packages/shacl/test/w3c_core_test.dart) via `(cd packages/shacl && dart run tool/generate_w3c_shacl_tests.dart)` and verify every command in [Verification Plan](#verification-plan) exits `0`.*

##### 41. [`./packages/shacl/tool/generate_w3c_shacl_tests.dart`](../../packages/shacl/tool/generate_w3c_shacl_tests.dart) (Create)

*   **Type / Scope:** Offline W3C SHACL 1.2 `sht:Core` Conformance Test Generator (`174` Tests)
*   **Rationale & Proposed Changes:**
    *   Import `parseArgsAndResolveSpecs` (`specsRelativeDir: 'specs/data-shapes-gh-pages/shacl12-test-suite/tests'`, `cloneRepoUrl: 'https://github.com/w3c/data-shapes'`), `readRdfList`, `readLocalW3cFile`, `writeOrCheckGeneratedTargets`, `encodeDartString`, `mfNamespace`, `mfManifest`, `mfEntries`, `mfAction`, and `mfResult` from [`w3c_test_codegen.dart`](../../packages/rdf_dart/tool/w3c_test_codegen.dart) (relative import `'../../rdf_dart/tool/w3c_test_codegen.dart'`), setting `baseRoot = 'https://w3c.github.io/data-shapes/shacl12-test-suite/tests/'` and `shtNamespace = 'http://www.w3.org/ns/shacl-test#'`.
    *   Traverse `mf:include` and `mf:entries` from [manifest.ttl](../../specs/data-shapes-gh-pages/shacl12-test-suite/tests/manifest.ttl) to select all `174` `{sht:Core}` `sht:Validate` entries (`163` `sht:approved` + `11` `sht:proposed`) per Technical Plan §7.
    *   Inline deduplicated Turtle fixtures into git-committed [`test/w3c_core_test.dart`](../../packages/shacl/test/w3c_core_test.dart) with the W3C Software and Document License header ([`LICENSE.md`](../../specs/data-shapes-gh-pages/LICENSE.md)), `'sht-approved'` / `'sht-proposed'` tags, and `--check` drift verification per Technical Plan §7.

##### 42. [`./packages/shacl/test/src/w3c_report_matcher.dart`](../../packages/shacl/test/src/w3c_report_matcher.dart) (Create)

*   **Type / Scope:** Multi-Runtime W3C SHACL 1.2 Rooted Report Extractor, Shared-Input-Blank-Node Skolemizer & Diff Formatter
*   **Rationale & Proposed Changes:**
    *   Implement single-parse URI graph caching, `mf:result`-driven `ValidationOptions` derivation, and rooted traversal from `sh:ValidationReport` (stopping at `sh:focusNode`/`sh:value`/`sh:sourceShape` objects and retaining `sh:resultMessage` iff `expectedSubgraph` contains `Shacl.resultMessage`) per Technical Plan §7.
    *   Subtract `manifestOwnedTriples` before computing `sharedInputBlankNodes` and skolemize `sharedInputBlankNodes` exclusively inside `sh:focusNode`, `sh:value`, and `sh:sourceShape` across both subgraphs prior to [`areGraphsIsomorphic`](../../packages/rdf_dart/lib/isomorphism.dart), formatting tuple-level missing vs. unexpected result diffs on failure per Technical Plan §7.

##### 43. [`./packages/shacl/test/w3c_core_test.dart`](../../packages/shacl/test/w3c_core_test.dart) (Create)

*   **Type / Scope:** Git-Committed Generated Multi-Runtime W3C SHACL 1.2 Core Conformance Suite (`174` Tests)
*   **Rationale & Proposed Changes:** Generated by [`tool/generate_w3c_shacl_tests.dart`](../../packages/shacl/tool/generate_w3c_shacl_tests.dart) and committed to git for offline clone testing; executes all `174` W3C `sht:Core` tests (checking both `report.toGraph()` isomorphism and `conforms() == report.conforms` parity) across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`.

##### 44. [`./packages/shacl/test/tree_shaking_smoke_test.dart`](../../packages/shacl/test/tree_shaking_smoke_test.dart) (Create)

*   **Type / Scope:** `@TestOn('vm')` `dart compile js -O1` Web Dead-Code-Elimination Smoke Test
*   **Rationale & Proposed Changes:** Compile the `package:shacl/shacl.dart` negative-retention entry point and `package:shacl/entailment.dart` positive-control entry point in `Directory.systemTemp` via `dart compile js -O1 --packages=${(await Isolate.packageConfig)!.toFilePath()}`, asserting the symbol exclusion/retention invariants in Technical Plan §7.

##### 45. [`./packages/shacl/example/shacl_example.dart`](../../packages/shacl/example/shacl_example.dart) (Create)

*   **Type / Scope:** Runnable Offline Package Example
*   **Rationale & Proposed Changes:** Demonstrate decoding a SHACL 1.2 Core shapes graph and RDF 1.2 data graph with `package:rdf_dart/turtle.dart`, compiling once via `ShapesGraph.compile`, validating with RDF 1.2 reifier annotations and `sh:reifierShape`, inspecting `ValidationReport` (`conforms`, `results`, `nodeAssignmentCount`), and serializing `report.toGraph()`.

##### 46. [`./packages/shacl/README.md`](../../packages/shacl/README.md) (Create)

*   **Type / Scope:** Package Documentation (`0.1.0`)
*   **Rationale & Proposed Changes:** Document quickstart, SHACL 1.2 Core feature coverage (`39` components, `7` targets, `7` path operators, RDF 1.2 reifiers, `174 / 174` W3C `sht:Core` tests), `package:shacl/shacl.dart` vs. `package:shacl/entailment.dart` (`ShaclEntailmentRegimes`) tree-shaking, `assembleShapesGraph*` offline-by-default `owl:imports`, `ShaclQuotas` & linear-time Thompson NFA `sh:pattern` execution, bounded fragment-preserving diagnostic scrubbing, and `0.2.0+` additive extension seams.

##### 47. [`./packages/shacl/CHANGELOG.md`](../../packages/shacl/CHANGELOG.md) (Create)

*   **Type / Scope:** Package Release History (`0.1.0`)
*   **Rationale & Proposed Changes:** Add `## 0.1.0` summarizing initial W3C SHACL 1.2 Core compliance (`174` W3C tests across VM, `dart2js`, and `dart2wasm`), `package:shacl/entailment.dart`, quotas and linear-time Thompson NFA regex protection, and scrubbed diagnostics.

##### 48. [`./README.md`](../../README.md) (Modify)

*   **Type / Scope:** Workspace Root Package Table, Development Commands & Design Index
*   **Rationale & Proposed Changes:** Update `package:xsd` in `## Packages` to note XSD 1.1 partial/timeline ordering (`1.2.0`), add `package:shacl` to `## Packages` and `## Development Commands` (`cd ../shacl && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm`), and register [`docs/designs/shacl.md`](./shacl.md) under `## Design Documents`.

### Verification Plan

*   **Local Environment Prerequisites:**
    *   `chrome:dart2js` and `chrome:dart2wasm` browser test runs require a local Chrome or Chromium binary on `PATH` (or `CHROME_EXECUTABLE`).
    *   [`packages/oxigraph`](../../packages/oxigraph/) VM FFI regression tests require the local Rust `1.96.0` and C++/`libclang` native build-hook toolchain (or cached build-hook binary; see [`packages/oxigraph/README.md`](../../packages/oxigraph/README.md)) and set `TMPDIR="$PWD/../../.dart_tool/tmp"` so Linux hosts with `/tmp` mounted `noexec` allow `dlopen` on staged native code assets.
*   **Workspace Dependency Resolution, Static Analysis & Formatting (from workspace root):**
    *   `dart pub get`
    *   `dart analyze --fatal-infos` (`0` errors, warnings, or infos across all `8` workspace packages)
    *   `dart format --output=none --set-exit-if-changed .`
*   **Phase 1 Independent `package:xsd` `1.2.0` Multi-Runtime & Dependent Regression Checks:**
    *   `(cd packages/xsd && dart doc --dry-run)`
    *   `(cd packages/xsd && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)`
    *   `(cd packages/rdf_dart && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)`
    *   `(cd packages/jsonld && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)`
    *   `(cd packages/sparql && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)`
    *   `(mkdir -p .dart_tool/tmp && cd packages/oxigraph && TMPDIR="$PWD/../../.dart_tool/tmp" dart test)` (VM `dart:ffi` regression check)
*   **`package:shacl` `0.1.0` W3C Codegen Drift, API Docs, [.pubignore](../../packages/shacl/.pubignore) & Example Checks:**
    *   `(cd packages/shacl && dart run tool/generate_w3c_shacl_tests.dart --check)` (`0` drift across `174` `sht:Core` tests when [`specs/`](../../specs/) is present)
    *   `(cd packages/shacl && dart doc --dry-run)` (`0` broken links or unresolved doc references across [shacl.dart](../../packages/shacl/lib/shacl.dart) and [entailment.dart](../../packages/shacl/lib/entailment.dart))
    *   `(cd packages/shacl && dart run example/shacl_example.dart)`
    *   `grep -qxF 'tool/' packages/shacl/.pubignore && grep -qxF 'test/w3c_*.dart' packages/shacl/.pubignore`
*   **`package:shacl` Multi-Runtime Conformance, Tag Filtering, Security & Tree-Shaking Suites (`vm:kernel`, `chrome:dart2js`, `chrome:dart2wasm`):**
    *   `(cd packages/shacl && dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm)` — executes all Tier 0/1 kernel, compiler/assembly, validator/entailment, `@TestOn('vm')` `dart compile js -O1` DCE smoke tests, and all `174` generated W3C `sht:Core` tests (`163` `sht-approved` + `11` `sht-proposed`).
    *   `(cd packages/shacl && dart test -p vm -t sht-approved)` and `(cd packages/shacl && dart test -p vm -t sht-proposed)` — verifies independent tag filtering (`163` and `11` tests respectively).
*   **Static Four-Tier Import-Graph Hygiene Checks (`Tier 0 -> Tier 1 -> Tier 2 -> Tier 3`):**
    *   `! grep -rnE --exclude=entailment.dart --exclude-dir=entailment "^\s*(///\s*@docImport|import|export)\s+['\"]package:rdf_dart/reasoner\.dart" packages/shacl/lib/` (confirming [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart) is isolated strictly to Tier 3 [entailment.dart](../../packages/shacl/lib/entailment.dart) / [`lib/src/entailment/`](../../packages/shacl/lib/src/entailment/))
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"]package:rdf_dart/(ntriples|nquads|turtle|trig|canonicalization|isomorphism)\.dart" packages/shacl/lib/` (confirming zero RDF text-codec, canonicalization, or isomorphism imports anywhere in [`packages/shacl/lib/`](../../packages/shacl/lib/))
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(model/|exception\.dart|kernel/|assembly/|compiler/|validator/|entailment/|shacl\.dart|entailment\.dart)" packages/shacl/lib/src/vocab/ packages/shacl/lib/src/quotas.dart packages/shacl/lib/src/diagnostics.dart` (confirming zero upward imports from Tier 0 into Tiers 1, 2, or 3)
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(assembly/|compiler/|validator/|entailment/|shacl\.dart|entailment\.dart)" packages/shacl/lib/src/model/ packages/shacl/lib/src/exception.dart packages/shacl/lib/src/kernel/` (confirming zero upward imports from Tier 1 into Tiers 2 or 3)
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(model/|kernel/|compiler/|validator/|entailment/|shacl\.dart|entailment\.dart)" packages/shacl/lib/src/assembly/` (confirming `assembly/` imports only Tier 0 and [`lib/src/exception.dart`](../../packages/shacl/lib/src/exception.dart))
    *   `! grep -rnE "^\s*(///\s*@docImport|import|export)\s+['\"].*(entailment/|entailment\.dart)" packages/shacl/lib/shacl.dart packages/shacl/lib/src/assembly/ packages/shacl/lib/src/compiler/ packages/shacl/lib/src/validator/` (confirming zero upward imports from [shacl.dart](../../packages/shacl/lib/shacl.dart) or Tier 2 into Tier 3)

--------------------------------------------------------------------------------

*Drafted with EGM*
