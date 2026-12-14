# W3C RDF 1.2 `rdf:JSON` Datatype Support (`package:rdf_dart`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-20

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> Shipped in `package:rdf_dart` `0.4.0` alongside [rdf_dart_reasoner.md](./rdf_dart_reasoner.md). Subsequent release `0.5.0` ([rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md)) added standalone W3C `RDFC-1.0` canonicalization ([canonicalization.dart](../../packages/rdf_dart/lib/canonicalization.dart)) and internal dependency `crypto: ^3.0.0`, extending [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart), [rdf_dart_example.dart](../../packages/rdf_dart/example/rdf_dart_example.dart), [README.md](../../packages/rdf_dart/README.md), and [CHANGELOG.md](../../packages/rdf_dart/CHANGELOG.md).

W3C [RDF 1.2 Concepts and Abstract Data Model](https://www.w3.org/TR/rdf12-concepts/) (checked-in copy [RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html), Appendix A.3) defines `rdf:JSON` (`http://www.w3.org/1999/02/22-rdf-syntax-ns#JSON`) as a built-in optional datatype for embedding JSON payloads directly inside RDF literals without converting them to JSON-LD or decomposing them into RDF triples. `package:rdf_dart` already defines the vocabulary constants (`Rdf.json`, `RdfIris.json`) and supports syntactic construction via `Literal.typed(rawJson, Rdf.json)`, but its reasoning library ([reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart)) currently defers `rdf:JSON`—throwing `UnsupportedError` in `RdfDatatype.byIri(RdfIris.json)` and skipping all 7 `trs:json-*` conformance tests in [w3c_rdf12_semantics_test.dart](../../packages/rdf_dart/test/w3c_rdf12_semantics_test.dart).

This design adds W3C RDF 1.2 `rdf:JSON` datatype recognition, validation, and semantic value equivalence to `package:rdf_dart/reasoner.dart` via `RdfDatatype.json`, `RdfDatatype.byIri(RdfIris.json)`, and a renamed full-datatype preset `RdfReasoner.rdfsFull`. It closes the remaining RDF 1.2 Semantics conformance gap so all 29 active tests in [manifest.ttl](../../specs/rdf-tests-main/rdf/rdf12/rdf-semantics/manifest.ttl) pass identically across Dart VM, `dart2js`, and `dart2wasm`, while keeping core `Literal` purely syntactic and preserving dead-code elimination for callers that do not reference `rdf:JSON`.

### Impact, Cost, and Scope

*   **Audience and Impact:** Authors and data pipelines that carry external or legacy JSON payloads inside RDF graphs gain RFC 7493 I-JSON lexical validation, structured inconsistency witnesses, and value-space entailment (order-independent object members, ordered arrays, and IEEE 754 binary64 numeric semantics including `-0.0` vs. `+0.0` and `±INF` overflow) without converting payloads to JSON-LD.
*   **Payoff:** Brings `package:rdf_dart` to 29 active (of 29 total) W3C RDF 1.2 Semantics conformance tests and 76 active (of 77 total) across RDF 1.1 and RDF 1.2, leaving only the optional RDF 1.1 `rdf:XMLLiteral` test skipped.
*   **Resource and Bundle Cost:** Adds zero new runtime dependencies (reusing workspace `package:xsd` for `xsd:double` value-key mapping and `package:rdf_dart`'s internal hashing and surrogate utilities), adds 0 bytes to compiled bundles importing only `package:rdf_dart/rdf_dart.dart` or using `RdfReasoner.rdf()` / `RdfReasoner.rdfs()` without `RdfDatatype.json`, and runs in `O(1)` Dart call-stack space regardless of JSON nesting depth.

## The Problem

Applications and data pipelines using `package:rdf_dart` face five problems when working with `rdf:JSON` literals today:

1.  **No `rdf:JSON` Recognition or W3C RDF 1.2 Conformance:**
    `RdfDatatype.byIri(RdfIris.json)` throws `UnsupportedError`, `RdfDatatype` exposes no `json` descriptor, and all 7 W3C RDF 1.2 Semantics `rdf:JSON` tests (`json-array-ordered`, `json-object-unordered`, `json-zero`, `json-zero-array`, `json-round-different`, `json-round-same`, `json-infinity`) are skipped. Graphs containing `rdf:JSON` literals cannot be validated for lexical well-formedness or evaluated for semantic entailment, including inside RDF 1.2 quoted `TripleTerm`s.
2.  **`dart:convert` (`jsonDecode`) Violates Both RFC 7493 (I-JSON) and W3C RDF 1.2 Value Semantics:**
    RDF 1.2 defines the `rdf:JSON` lexical space as RFC 8259 constrained by RFC 7493 (I-JSON) and maps every JSON number to `xsd:double` (IEEE 754 binary64, round-ties-to-even, distinct `-0.0` and `+0.0`, and overflow to `±INF`). Dart's standard `jsonDecode` breaks these requirements in four ways:
    *   It overwrites duplicate object member names silently; on `dart2js`, native JavaScript `JSON.parse` deduplicates keys before any `reviver` callback runs, violating RFC 7493 §2.3 (`MUST NOT` contain duplicate member names).
    *   It accepts escaped unpaired UTF-16 surrogates (such as `\uD800`) and Unicode noncharacters (such as `\uFFFE`), violating RFC 7493 §2.1 (`MUST NOT` include surrogates or noncharacters).
    *   On Dart VM, it parses `-0` as integer `0` (losing the `-0.0` vs. `+0.0` distinction required by `trs:json-zero` and `trs:json-zero-array`) and parses integers up to 64-bit `int` (breaking binary64 rounding required by `trs:json-round-different` and `trs:json-round-same`).
    *   It parses recursively on the Dart call stack—risking `StackOverflowError` on deeply nested inputs—and returns mutable `Map`/`List` instances without structural equality or canonical hashing.
3.  **Preset Naming and Missing Default Full-Datatype Support:**
    `RdfReasoner.rdfsWithXsd()` currently loads only the 39 XSD datatypes plus `rdf:langString` and `rdf:dirLangString` (41 total) and accepts no `datatypes` parameter for caller extensions. Including non-XSD `rdf:JSON` under a method named `rdfsWithXsd` contradicts its name, while omitting `rdf:JSON` forces callers wanting all built-in RDF 1.2 datatypes to wire `RdfDatatype.json` manually.
4.  **Value-Space Semantics and `TermDict` Identity Model:**
    Inside the reasoner ([rdf_dart_reasoner.md](./rdf_dart_reasoner.md)), `TermDict` stores semantic value keys for all recognized datatypes in one shared map, and saturation checks cross-datatype membership via `containsValueKey`, `isValueSpaceSubsetOf`, and `isValueSpaceDisjointWith`. Per W3C RDF 1.2 Concepts Appendix A.3 (`#JSON-value-space`, `#JSON-mapping`), top-level XML-1.1-compatible JSON strings and JSON numbers denote shared RDF string (`xsd:string`) and `xsd:double` values, while `U+0000`-bearing JSON strings, WHATWG `[INFRA]` booleans (`true`, `false`), `null`, arrays, and objects belong exclusively to `rdf:JSON` (`JsonValueKey`, with nested `[1]` vs `["1"]` kept distinct inside containers).
5.  **Adversarial Input Resilience Across Runtimes:**
    Pipelines ingesting untrusted JSON literals inside RDF graphs must handle deeply nested containers (`>= 10,000` levels) without call-stack overflow and objects with thousands of adversarially chosen keys without triggering quadratic hash-table collisions or quicksort worst cases on `dart2js`.

## Goals

*   **Public `rdf:JSON` Datatype API and `RdfReasoner.rdfsFull` Preset:**
    *   Expose `static const RdfDatatype json` and resolve `RdfDatatype.byIri(RdfIris.json)` to `RdfDatatype.json` in `package:rdf_dart/reasoner.dart`.
    *   Rename `RdfReasoner.rdfsWithXsd` to `RdfReasoner.rdfsFull({Iterable<RdfDatatype> datatypes = const <RdfDatatype>[], bool emitAxiomaticTriples = false, int maxDerivedTuples = 1000000, int maxBacktrackSteps = 100000})`, recognizing all 42 built-in datatypes (39 XSD + `rdf:langString` + `rdf:dirLangString` + `rdf:JSON`) plus caller-supplied `datatypes`.
    *   Keep `RdfReasoner.rdf()` and `RdfReasoner.rdfs()` minimal (`{xsd:string, rdf:langString, rdf:dirLangString}` plus opt-in `datatypes`) per W3C RDF 1.2 Semantics §8.
*   **RFC 8259 + RFC 7493 Lexical Compliance and W3C RDF 1.2 Value Equivalence:**
    *   Reject all RFC 8259 syntax errors and all RFC 7493 `MUST NOT` violations: duplicate object keys after escape decoding (including surrogate-pair equivalence such as `"\uD83D\uDE00"` vs. `"😀"`), unpaired UTF-16 surrogates, and all 66 Unicode noncharacters (`U+FDD0..U+FDEF` and `U+xFFFE` / `U+xFFFF` across `U+0000..U+10FFFF`, whether raw or escaped).
    *   Evaluate semantic equivalence identically across Dart VM, `dart2js`, and `dart2wasm`: ordered arrays, order-independent objects, exact string UTF-16 code-unit equality after unescaping, distinct booleans and null, and IEEE 754 binary64 numeric mapping (`-0.0 != +0.0`, round-ties-to-even, `±INF` overflow) by delegating RFC 8259-validated numeric slices to `XsdDatatypes.double.tryDecodeValueKey`.
    *   Align value-space semantics with W3C RDF 1.2 Concepts Appendix A.3: `tryDecodeJsonSemanticValueKey` projects top-level JSON numbers and XML-1.1-compatible JSON strings to `XsdValueKey` (`XsdPrimitiveSpace.double` and `XsdPrimitiveSpace.string`), while keeping `U+0000`-bearing JSON strings, WHATWG `[INFRA]` booleans (`true`, `false`), `null`, arrays, and objects wrapped in `JsonValueKey`.
*   **Stack Safety, Worst-Case Algorithmic Bounds, and Single-Pass Conclusion Validation:**
    *   Parse, hash, and compare JSON literals in `O(1)` Dart call-stack space with no artificial depth cap (verified at nesting depth `>= 10,000` across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`).
    *   Guarantee worst-case `O(K log K)` object-key duplicate detection and canonical ordering via iterative bottom-up merge sort.
    *   Validate conclusion literals in `RdfReasoner.entails()` by interning them once into the call's `TermDict`, eliminating duplicate literal parsing across all 42 datatypes while keeping the JSON parser single-mode.
*   **Tree-Shaking Preservation and Conformance Verification:**
    *   Keep `RdfReasoner.rdfs()` web bundles free of both the JSON parser and `XsdDatatypes.double` (`XsdFloatDatatype`), and keep `RdfReasoner.rdf(datatypes: [RdfDatatype.json])` bundles free of unrelated XSD codec families, verified in [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart).
    *   Update [generate_w3c_semantics_tests.dart](../../packages/rdf_dart/tool/generate_w3c_semantics_tests.dart) and regenerate [w3c_rdf12_semantics_test.dart](../../packages/rdf_dart/test/w3c_rdf12_semantics_test.dart) so all 29 W3C RDF 1.2 Semantics entries run and pass across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

## Non-Goals

*   **`rdf:XMLLiteral` and `rdf:HTML` Datatypes:** DOM-based literal datatypes remain out of scope; `RdfDatatype.byIri` continues throwing `UnsupportedError` (with a version-agnostic message omitting release numbers such as `0.4.0`), and the single RDF 1.1 `rdf:XMLLiteral` test remains skipped.
*   **RFC 8785 JSON Canonicalization Scheme (JCS) or Lexical Rewriting:** `materialize()` preserves original input lexical forms verbatim; canonical JSON string serialization is out of scope.
*   **JSON-LD 1.1 Parsing or Serialization:** `rdf:JSON` carries opaque JSON values inside a literal and does not interpret `@context`, `@id`, or JSON-LD graph expansion.
*   **Public `Literal.json(...)`, `decodeJson()`, or Public `RdfJsonValue` AST:** Core `Literal` in [rdf_dart.dart](../../packages/rdf_dart/lib/rdf_dart.dart) remains syntactic (`Literal.typed(rawJson, Rdf.json)`); exposing a public Dart JSON value model is deferred until JSON-LD 1.1 or SPARQL 1.2 requirements are defined.
*   **JSON-Specific Parse Offset Strings on `IllTypedLiteralWitness`:** `IllTypedLiteralWitness` remains uniform across all 42 built-in datatypes without special-casing `rdf:JSON` parse offsets (see Future Improvements).
*   **Backwards-Compatibility Shims for Unreleased `0.4.0`:** Because `package:rdf_dart` `0.4.0` is unreleased with zero external consumers, `RdfReasoner.rdfsWithXsd` is renamed directly to `RdfReasoner.rdfsFull` without a deprecated alias.

## Open Questions

*   None.

## Critical User Journeys (CUJs)

### CUJ 1: Evaluating W3C RDF 1.2 Semantic Entailment Over `rdf:JSON` Literals Across Runtimes

*   **Given:** A premise graph `P` asserting `:s :p '{"b": 1.0, "a": [1e400, -0, 9007199254740993]}'^^rdf:JSON .`, a conclusion graph `C` asserting `:s :p '{"a": [1e500, -0.0, 9007199254740992], "b": 1}'^^rdf:JSON .`, and a negative conclusion `C_neg` replacing `-0.0` with `0` or reordering array elements, evaluated with `RdfReasoner.d({RdfDatatype.json})` or `RdfReasoner.rdfsFull()`.
*   **When:** The caller runs `reasoner.entails(P, C)` and `reasoner.entails(P, C_neg)` across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Then:**
    *   `reasoner.entails(P, C)` returns `true` on Dart VM, `dart2js`, and `dart2wasm`: object keys compare order-independently, `1.0` equals `1`, `1e400` and `1e500` both map to `+INF`, `-0` equals `-0.0`, and `9007199254740993` rounds ties-to-even to `9007199254740992` under binary64.
    *   `reasoner.entails(P, C_neg)` returns `false` on all three runtimes because `-0.0 != +0.0` and arrays are ordered.
    *   Calling `reasoner.materialize(P)` preserves original JSON lexical strings in `P` verbatim without reformatting.

### CUJ 2: Detecting Ill-Typed `rdf:JSON` Payloads and Schema Range Clashes in a Pipeline

*   **Given:** An ingestion pipeline using `RdfReasoner.rdfsFull()` receives three batches:
    1.  `batchA` contains a literal with a duplicate object key after Unicode escape decoding (`'{"\uD83D\uDE00": 1, "😀": 2}'^^rdf:JSON`), an unpaired surrogate escape (`'"\uD800"'^^rdf:JSON`), or a Unicode noncharacter (`'"\uFFFE"'^^rdf:JSON`) inside an asserted triple or a quoted `TripleTerm`.
    2.  `batchB` declares `:payload rdfs:range rdf:JSON .` and asserts `:event1 :payload "42"^^xsd:integer .` (or `Literal.boolean(true)` / `"hi"@en`) alongside `:strictStr rdfs:range xsd:string .` with `:event2 :strictStr '"\\u0000"'^^rdf:JSON .`.
    3.  `batchC` contains a valid JSON structure nested `10,000` levels deep (`[[[...]]]` or `{"a":{"a":...}}`).
*   **When:** The pipeline calls `reasoner.checkConsistency(batch)` on each batch.
*   **Then:**
    *   `batchA` returns `isConsistent == false` with an `IllTypedLiteralWitness` identifying the literal, `RdfDatatype.json`, and enclosing triple.
    *   `batchB` returns `isConsistent == false` with a `DisjointDatatypeClashWitness` for `:event1` (since `xsd:integer` and `rdf:JSON` are disjoint) and an `OutOfRangeLiteralWitness` for `:event2` (since `U+0000` is in `rdf:JSON`'s RDF-string value space but outside `xsd:string`'s XML 1.1 `Char*` value space), whereas plain `xsd:string` and `xsd:double` values satisfy `rdfs:range rdf:JSON` per Appendix A.3.
    *   `batchC` returns `isConsistent == true` without `StackOverflowError` across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

### CUJ 3: Opting In to Minimal Regimes While Preserving Web Bundle Tree-Shaking

*   **Given:** Two browser/Wasm applications depend on `package:rdf_dart/reasoner.dart`: App 1 uses `RdfReasoner.rdfs()` (minimal W3C RDFS without `rdf:JSON` or numeric XSD), and App 2 uses `RdfReasoner.rdf(datatypes: [RdfDatatype.json])` (minimal RDF plus `rdf:JSON` only).
*   **When:** Both applications are compiled with `dart compile js -O1` (verified via [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart)).
*   **Then:**
    *   App 1's compiled output excludes both the `rdf:JSON` implementation (`_JsonRdfDatatype`, `JsonValueKey`) and `XsdFloatDatatype` (`XsdDatatypes.double`).
    *   App 2's compiled output retains `_JsonRdfDatatype`, `JsonValueKey`, and `XsdFloatDatatype`, while excluding unused XSD codec classes (`XsdDateTimeDatatype`, `XsdDecimalDatatype`, `XsdBigIntDatatype`, `XsdIntDatatype`, `XsdDurationDatatype`, `XsdBooleanDatatype`, `XsdHexBinaryDatatype`, and `XsdBase64BinaryDatatype`).

### CUJ 4: Running the Complete W3C RDF 1.2 Semantics Test Suite

*   **Given:** [generate_w3c_semantics_tests.dart](../../packages/rdf_dart/tool/generate_w3c_semantics_tests.dart) reads the checked-in manifests [rdf-semantics/manifest.ttl](../../specs/rdf-tests-main/rdf/rdf12/rdf-semantics/manifest.ttl) and [rdf-mt/manifest.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/manifest.ttl) and regenerates [w3c_rdf12_semantics_test.dart](../../packages/rdf_dart/test/w3c_rdf12_semantics_test.dart) and [w3c_rdf11_mt_test.dart](../../packages/rdf_dart/test/w3c_rdf11_mt_test.dart).
*   **When:** From `packages/rdf_dart`, a developer or CI runs `dart run tool/generate_w3c_semantics_tests.dart --check` and executes `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm`.
*   **Then:** The generator check passes with 0 skipped entries for RDF 1.2 Semantics, all 29 active RDF 1.2 Semantics tests (including all 7 `trs:json-*` entries) pass across all three targets, and 47 active (of 48 total) RDF 1.1 tests pass (with only `rdf:XMLLiteral` skipped).

## Technical Plan (Architecture)

### 1. Public API Surface, Acyclic Module Layout, and Tree-Shaking

All `rdf:JSON` semantic logic lives inside `package:rdf_dart/reasoner.dart` ([rdf_dart_reasoner.md](./rdf_dart_reasoner.md)), leaving `package:rdf_dart/rdf_dart.dart` ([rdf_dart.md](./rdf_dart.md)) and core `Literal` untouched (`Literal.typed(rawJson, Rdf.json)` remains purely syntactic).

#### Public API Overview (`package:rdf_dart/reasoner.dart`)

```dart
sealed class RdfDatatype {
  // Existing:
  const factory RdfDatatype.xsd(XsdDatatype<Object> datatype) = _XsdRdfDatatype;
  static const RdfDatatype langString = ...;
  static const RdfDatatype dirLangString = ...;

  // Added:
  static const RdfDatatype json = _JsonRdfDatatype();

  // Updated: returns `json` for `RdfIris.json`; throws `UnsupportedError`
  // with a version-agnostic message for `RdfIris.xmlLiteral` and `RdfIris.html`;
  // throws `ArgumentError` for unknown IRIs.
  static RdfDatatype byIri(String iri);
}

final class RdfReasoner {
  // Unchanged structural / explicit-D presets:
  // - `simple()`: pure blank-node subgraph homomorphism with no datatype recognition.
  // - `d(datatypes)`: pure datatype (`EntailmentRegime.d`) consistency and equivalence
  //   over an explicit positional `datatypes` iterable without RDF/RDFS axioms.
  const RdfReasoner.simple({this.maxBacktrackSteps = 100000});
  factory RdfReasoner.d(
    Iterable<RdfDatatype> datatypes, {
    int maxBacktrackSteps = 100000,
  });

  // Unchanged minimal presets (`{xsd:string, rdf:langString, rdf:dirLangString} ∪ datatypes`):
  factory RdfReasoner.rdf({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    bool emitAxiomaticTriples = false,
    int maxDerivedTuples = 1000000,
    int maxBacktrackSteps = 100000,
  });
  factory RdfReasoner.rdfs({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    bool emitAxiomaticTriples = false,
    int maxDerivedTuples = 1000000,
    int maxBacktrackSteps = 100000,
  });

  // Renamed from `rdfsWithXsd` and extended with optional `datatypes`:
  // Recognizes all 42 built-in datatypes (39 XSD + `rdf:langString` +
  // `rdf:dirLangString` + `rdf:JSON`) ∪ `datatypes`.
  factory RdfReasoner.rdfsFull({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    bool emitAxiomaticTriples = false,
    int maxDerivedTuples = 1000000,
    int maxBacktrackSteps = 100000,
  });

  // Existing operations (unchanged signatures):
  // - `isConsistent(graph)` returns a fast boolean (using direct lexical validation
  //   without rule saturation when `regime == EntailmentRegime.d`).
  // - `checkConsistency(graph)` returns a `ConsistencyResult` with structured witnesses.
  // - `entails(premise, conclusion)` and `materialize(graph)`.
}
```

*   **Datatype Registry Deduplication and Evolution Contract:** When `datatypes` is passed to `d()`, `rdf()`, `rdfs()`, or `rdfsFull()`, the internal registry builder deduplicates identical built-in descriptors (such as passing `RdfDatatype.json` to `rdfsFull(datatypes: [RdfDatatype.json])`), throws `ArgumentError` if two distinct implementations claim the same datatype IRI, and throws `FormatException` if a custom datatype IRI is syntactically invalid. Once `package:rdf_dart` reaches `1.0.0`, adding new optional built-in datatypes (such as `rdf:XMLLiteral` or `rdf:HTML`) to `RdfReasoner.rdfsFull` will be gated to a major version bump because recognizing an additional datatype can turn previously consistent graphs containing ill-typed literals of that datatype into inconsistent graphs.

#### Acyclic Module Dependency Graph

```text
  package:rdf_dart/reasoner.dart
               │
               ├──► reasoner.dart ──► saturation.dart ──► term_dict.dart
               │         │                   │                  │
               │         ▼                   ▼                  ▼
               └──► reasoner_types.dart ──► datatype_descriptor.dart
                                                   │             │
                                                   │             ├──► vocab/rdf_vocab.dart (`Rdf.json`)
                                                   ▼             ▼
                                              json_datatype.dart
                                                   │     │     │
                                                   │     │     └──► diagnostics.dart (surrogate helpers)
                                                   │     └────────► hash30.dart (`mix30`, `hashString30`)
                                                   └──────────────► package:xsd/xsd.dart (`XsdDatatypes.double`, `XsdValueKey`)
```

*   [json_datatype.dart](../../packages/rdf_dart/lib/src/reasoner/json_datatype.dart) is a leaf package-internal module with zero imports from [model.dart](../../packages/rdf_dart/lib/src/model.dart), [graph.dart](../../packages/rdf_dart/lib/src/graph.dart), [term_dict.dart](../../packages/rdf_dart/lib/src/reasoner/term_dict.dart), or [saturation.dart](../../packages/rdf_dart/lib/src/reasoner/saturation.dart).
*   Because `RdfDatatype` is `sealed` in [datatype_descriptor.dart](../../packages/rdf_dart/lib/src/reasoner/datatype_descriptor.dart), a zero-field `const` subclass `_JsonRdfDatatype` lives in `datatype_descriptor.dart` and delegates decoding and value-key membership to `json_datatype.dart`.
*   **Tree-Shaking Mechanism:** `_JsonRdfDatatype` is instantiated solely by `static const RdfDatatype json = _JsonRdfDatatype()`. Under `dart2js` and `dart2wasm` closed-world type inference, any application using `RdfReasoner.simple()`, `RdfReasoner.rdf()`, or `RdfReasoner.rdfs()` without referencing `RdfDatatype.json`, `RdfDatatype.byIri`, or `RdfReasoner.rdfsFull` leaves `_JsonRdfDatatype` uninstantiated. Every `_JsonRdfDatatype` switch branch in `datatype_descriptor.dart` becomes unreachable, allowing dead-code elimination of `json_datatype.dart`, `Rdf.json`, and `XsdDatatypes.double` (`XsdFloatDatatype` and its supporting `FloatScanResult` scanner in `package:xsd`). Conversely, `RdfReasoner.rdf(datatypes: [RdfDatatype.json])` references only `XsdDatatypes.string` and `XsdDatatypes.double`, allowing dead-code elimination of all other XSD codec classes.

### 2. Appendix A.3 Value-Space Unification, `JsonValueKey`, and Single-Pass `entails()` Validation

Inside [term_dict.dart](../../packages/rdf_dart/lib/src/reasoner/term_dict.dart) (see [rdf_dart_reasoner.md](./rdf_dart_reasoner.md)), all recognized datatypes share a single value-key map (`Map<Object, int>`), and [saturation.dart](../../packages/rdf_dart/lib/src/reasoner/saturation.dart) evaluates cross-datatype membership and set relations via `containsValueKey`, `isValueSpaceSubsetOf`, and `isValueSpaceDisjointWith`.

*   **Structural Container Keys vs. Top-Level Value Projection (`JsonValueKey` + `tryDecodeJsonSemanticValueKey`):**
    Every decoded `rdf:JSON` node inside arrays and objects—including nested scalars (`_JsonNullKey`, `_JsonBoolKey`, `_JsonNumberKey`, `_JsonStringKey`)—is represented by the package-internal `sealed class JsonValueKey` hierarchy in `json_datatype.dart` so arrays `[1]` and `["1"]` remain distinct. At the top level of a `Literal`, `tryDecodeJsonSemanticValueKey` unwraps JSON numbers to their underlying `XsdValueKey` (`XsdPrimitiveSpace.double`) and unwraps XML-1.1-compatible JSON strings to `XsdDatatypes.string`'s `XsdValueKey` (`XsdPrimitiveSpace.string`), while keeping `U+0000`-bearing JSON strings, WHATWG `[INFRA]` booleans (`true`, `false`), `null`, arrays, and objects as `JsonValueKey` instances.
*   **W3C RDF 1.2 Appendix A.3 Value-Space Contract:**

    | Operation on `_JsonRdfDatatype` | Result | Architectural Role |
    | :--- | :--- | :--- |
    | `iri` / `iriTerm` | `RdfIris.json` / `Rdf.json` | Reuses the lazy `Rdf.json` vocabulary constant directly without allocating entries in the bounded custom-XSD IRI cache. |
    | `hasSameImplementationAs(other)` | `other is _JsonRdfDatatype` | Enables idempotent deduplication when `RdfDatatype.json` appears in both base and caller `datatypes`. |
    | `tryDecodeValueKey(literal)` | Canonical `Object?` (`XsdValueKey` or `JsonValueKey`) or `null` | Returns `null` when `literal.datatype.value != iri` or when the lexical form violates RFC 8259 / RFC 7493; delegates to `tryDecodeJsonSemanticValueKey`. |
    | `containsValueKey(vk)` | `vk is JsonValueKey \|\| (vk is XsdValueKey && _isJsonCompatibleXsdSpace(vk.primitiveSpace))` | Admits all JSON values plus `XsdPrimitiveSpace.string` and `XsdPrimitiveSpace.double` per Appendix A.3. |
    | `isValueSpaceSubsetOf(other)` / reverse | `other is _JsonRdfDatatype`; from `_XsdRdfDatatype`: `_isJsonCompatibleXsdSpace(primitiveSpace)` | Establishes `V(xsd:string)` (and its 6 derived subtypes) ⊂ `V(rdf:JSON)` and `V(xsd:double)` ⊂ `V(rdf:JSON)` symmetrically across subtypes. |
    | `isValueSpaceDisjointWith(other)` (symmetric) | Disjoint iff `other` is `langString`, `dirLangString`, or an XSD type outside `{string, double}` | Keeps `rdf:JSON` non-disjoint with `xsd:string`/`xsd:double` while flagging `xsd:integer`, `xsd:float`, `xsd:boolean`, and language-tagged clashes as `DisjointDatatypeClashWitness` (and `rdf:JSON` numbers/NUL strings under `rdfs:range xsd:string` as `OutOfRangeLiteralWitness`). |

    *Specification Alignment Note:* W3C RDF 1.2 Concepts Appendix A.3 ([RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html)) defines `#JSON-value-space` over RDF strings (strictly containing `xsd:string`), `xsd:double`, finite maps, lists, and WHATWG `[INFRA]` `true`, `false`, and `null`. Keeping WHATWG `[INFRA]` booleans distinct from `xsd:boolean` follows `#JSON-mapping` ("maps JSON `true`, `false`, and `null` values to `[INFRA]` `true`, `false`, and `null` values, respectively") while also keeping `XsdBooleanDatatype` tree-shaken from `RdfReasoner.rdf(datatypes: [RdfDatatype.json])`. Because `U+0000` is valid in RDF strings (via `\u0000`) yet excluded from XML 1.1 `Char*` (`xsd:string`), `V(xsd:string)` is a proper subset of RDF strings inside `V(rdf:JSON)`.
*   **Single-Pass Conclusion Literal Validation in `RdfReasoner.entails()`:**
    Currently, [reasoner.dart](../../packages/rdf_dart/lib/src/reasoner/reasoner.dart) calls `containsIllTypedRecognizedLiteral(conclusion, _recognizedByIri)`—which walks `conclusion` (iteratively descending `TripleTerm` object chains; in RDF 1.2 abstract syntax, `Triple.subject` is `SubjectTerm` and `Triple.predicate` is `IriTerm`, so `Literal` and `TripleTerm` only appear in `Triple.object`) and calls `tryDecodeValueKey`—and then immediately interns the same conclusion literals again into `state.termDict` during `appendConclusionGroundSeeds` and `matchesConclusionHomomorphism`. Passing `termDict: state.termDict` into `containsIllTypedRecognizedLiteral` during `entails()` interns each recognized conclusion literal once into the ephemeral `state.termDict` (without mutating `state.store`, and after `premiseValueClassCount` is already frozen in `saturateGraph`) and returns `true` on `termDict.isIllTypedTerm(termId)`. Subsequent seed and homomorphism steps hit `TermDict`'s leaf cache in `O(1)`, eliminating duplicate literal parsing across all 42 datatypes while keeping `json_datatype.dart` single-mode (`tryDecodeJsonValueKey` only). `EntailmentRegime.d` `isConsistent()` continues calling `containsIllTypedRecognizedLiteral` with `termDict: null`.

### 3. Heap-Iterative RFC 8259 + RFC 7493 (I-JSON) Parser (No Nesting-Depth Cap)

`json_datatype.dart` exposes a single decoding entry point (`JsonValueKey? tryDecodeJsonValueKey(String input)`) backed by a heap-iterative state machine with zero recursive function calls.

```text
  input (String)
       │
       ▼
  [Iterative State Machine — O(1) Dart Call Stack, Heap Frame Stack]
       │
       ├──► String token ──► Fast substring slice (no `\`) or unescape buffer
       │                     Rejects U+0000..U+001F, invalid escapes, unpaired
       │                     UTF-16 surrogates, and all 66 Unicode noncharacters
       │
       ├──► Number token ──► Step 1: RFC 8259 §6 grammar scan [numStart, numEnd)
       │                     Step 2: XsdDatatypes.double.tryDecodeValueKey(
       │                               input, numStart, numEnd)
       │
       ├──► `[` ... `]` ───► Push/pop array frame on heap stack
       │                     Fold 30-bit element hashes bottom-up
       │
       └──► `{` ... `}` ───► Push/pop object frame on heap stack
                             On `}`: iterative O(K log K) merge sort on keys
                             + adjacent duplicate-key rejection + 30-bit hash fold
```

*   **No Artificial Depth Cap:** Open array and object containers are tracked on a growable heap stack inside a `while` loop, matching `TermDict`'s stack-safe `>= 10,000`-level `TripleTerm` interning invariant ([rdf_dart_reasoner.md](./rdf_dart_reasoner.md)) across Dart VM, `dart2js`, and `dart2wasm`.
*   **RFC 8259 + RFC 7493 Lexical Rules:**
    *   **Whitespace and Structure:** Accepts only RFC 8259 §2 whitespace (`0x20`, `0x09`, `0x0A`, `0x0D`) outside strings—rejecting UTF-8 BOM (`U+FEFF`), `\v`, `\f`, and `U+00A0`. Accepts any single top-level JSON value (`object`, `array`, `string`, `number`, `true`, `false`, `null`) and rejects empty/whitespace-only inputs, trailing commas in arrays or objects, comments, and trailing tokens.
    *   **Strings, Surrogates, and Noncharacters (RFC 7493 §2.1 `MUST NOT`):**
        *   Rejects unescaped control characters `U+0000..U+001F` (while allowing `\u0000`). Uses a zero-`StringBuffer` `substring` fast path when a string contains no `\` escapes, surrogates, controls, or noncharacters.
        *   Accepts only RFC 8259 escapes (`\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t`, and `\uXXXX` with four ASCII hex digits).
        *   Requires every escaped high surrogate (`\uD800..\uDBFF`) to be immediately followed by an escaped low surrogate (`\uDC00..\uDFFF`), emitting the UTF-16 pair so `"\uD83D\uDE00"` equals raw `"😀"`; rejects any unpaired escaped or raw UTF-16 surrogate.
        *   Rejects all 66 Unicode noncharacters (`U+FDD0..U+FDEF` and `(cp & 0xFFFE) == 0xFFFE` across BMP and supplementary planes `U+0000..U+10FFFF`), whether raw UTF-16 or `\uXXXX`-escaped (including escaped surrogate pairs such as `\uD83F\uDFFE` for `U+1FFFE` and `\uDBFF\uDFFF` for `U+10FFFF`), reusing `isHighSurrogate`, `isLowSurrogate`, and `combineSurrogates` from [diagnostics.dart](../../packages/rdf_dart/lib/src/diagnostics.dart).
    *   **Numbers (Two-Step Scan + `package:xsd` Delegation):**
        *   Step 1 scans the RFC 8259 §6 number grammar (`["-"] ("0" / (%x31-39 *DIGIT)) ["." 1*DIGIT] [("e" / "E") ["+" / "-"] 1*DIGIT]`), rejecting leading `+`, leading zeros (`01`, `-00`), bare decimal points (`.5`, `1.`, `1.e2`), incomplete exponents (`1e`, `1e+`), `INF`, and `NaN`.
        *   Step 2 delegates `[numStart, numEnd)` directly to `XsdDatatypes.double.tryDecodeValueKey(input, numStart, numEnd)` from `package:xsd` ([xsd.md](./xsd.md), whose `XsdDatatype.tryDecodeValueKey` already accepts optional `[int start, int? end]` substring bounds without allocating a substring). This reuses `package:xsd`'s IEEE 754 binary64 conversion, sticky-bit rounding on >800-digit inputs, `±INF` overflow / `±0.0` underflow clamping, and distinct `+0.0` / `-0.0` value-key sentinels across Dart VM, `dart2js`, and `dart2wasm`.

### 4. Canonical Object-Key Ordering, Precomputed 30-Bit Hashing, and Iterative Equality

*   **Worst-Case `O(K log K)` Duplicate-Key Rejection and Canonical Ordering:**
    When closing an object with `K >= 2` members, an iterative bottom-up stable merge sort orders member entries by UTF-16 code-unit order (`String.compareTo`) in `O(1)` call-stack space, followed by a single adjacent scan rejecting duplicate decoded keys (`keys[i] == keys[i - 1]`). Using bottom-up merge sort avoids `HashSet<String>` (which is vulnerable to `O(K^2)` hash flooding under `dart2js`'s deterministic `String.hashCode`) and Dart's `List.sort` (dual-pivot quicksort with `O(K^2)` worst case), while producing the canonical sorted key layout required for order-independent hashing and lockstep `O(K)` comparison.
*   **Bottom-Up Precomputed 30-Bit `hashCode`:**
    Every `JsonValueKey` stores or returns a JS-safe 30-bit integer hash (`0..0x3fffffff`) computed via `mix30` and `hashString30` from [hash30.dart](../../packages/rdf_dart/lib/src/hash30.dart) with distinct domain tags per JSON value kind. Container hashes are folded once when closing each array or sorted object frame, so reading `.hashCode` is `O(1)` with zero recursion at arbitrary depth.
*   **Iterative Heap-Worklist `operator ==`:**
    `JsonValueKey.==` short-circuits in `O(1)` on `identical`, runtime type, precomputed `hashCode`, value kind, and container length. Leaf primitives compare directly without allocation, while nested arrays and objects compare iteratively using a local heap worklist (`O(1)` Dart call-stack space at `>= 10,000` nesting levels).

### 5. W3C Semantics Conformance Suite Integration

[generate_w3c_semantics_tests.dart](../../packages/rdf_dart/tool/generate_w3c_semantics_tests.dart) maps manifest datatype IRIs to `RdfDatatype` expressions and verifies expected active/skipped test counts against the checked-in W3C manifests under `specs/rdf-tests-main/`. Adding `RdfIris.json -> RdfDatatype.json` and removing `RdfIris.json` from the generator's deferred-datatype skip filter activates all 7 `trs:json-*` entries in [w3c_rdf12_semantics_test.dart](../../packages/rdf_dart/test/w3c_rdf12_semantics_test.dart) (29 active, 0 skipped) and updates the remaining `rdf:XMLLiteral` skip message in [w3c_rdf11_mt_test.dart](../../packages/rdf_dart/test/w3c_rdf11_mt_test.dart) (47 active, 1 skipped) to remove hardcoded `0.4.0` version text.

## Risks & Mitigations

*   **Cross-Runtime Numeric and Duplicate-Key Divergence (`Dart VM` vs. `dart2js` vs. `dart2wasm`):**
    *   *Risk:* Native `int` vs. IEEE 754 `double` differences on Dart VM (`-0` collapsing to `0`, 64-bit integer precision) and silent duplicate-key overwriting in `JSON.parse` on `dart2js` cause inconsistent entailment results across platforms.
    *   *Mitigation:* Bypass `dart:convert` completely; validate RFC 8259 / RFC 7493 lexically in pure Dart and delegate all numeric slices to `XsdDatatypes.double.tryDecodeValueKey`, verified across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Deep-Nesting Stack Overflow and Intra-Object Hash/Sort Denial of Service:**
    *   *Risk:* Deeply nested JSON arrays/objects overflow the call stack under recursive parsing/hashing/equality, and crafted object keys trigger `O(K^2)` hash collisions in `HashSet<String>` on `dart2js` or quadratic quicksort pivots.
    *   *Mitigation:* Heap-iterative state machine for parsing, bottom-up 30-bit hash precomputation, iterative heap-worklist `==`, and iterative bottom-up `O(K log K)` merge sort on `String.compareTo`.
*   **Unbounded Heap and CPU Amplification on Multi-Megabyte JSON Literals:**
    *   *Limit:* `RdfReasoner`'s saturation budgets (`maxDerivedTuples`, `maxBacktrackSteps`) bound inferred triples and homomorphism search, not per-literal JSON parsing CPU or `JsonValueKey` heap footprint (for example, a 2 MB literal of 1,000,000 nested `[`...`]` brackets allocates ~1,000,000 array nodes, roughly 50–75x input byte size).
    *   *Mitigation:* Do not impose an artificial `maxJsonDepth` cap that would misclassify valid RFC 8259 literals as ill-typed; instead, document in `RdfDatatype.json` and `README.md` that pipelines ingesting untrusted graphs must enforce upstream document/literal byte limits at parser/codec boundaries before reasoning.
*   **Cross-Literal Deterministic 30-Bit Hashing in `TermDict`:**
    *   *Limit:* Like `TermDict`'s existing `TripleTerm` hashing ([hash30.dart](../../packages/rdf_dart/lib/src/hash30.dart)), `JsonValueKey.hashCode` uses deterministic unseeded 30-bit `hashString30`/`mix30`, so adversarially crafted distinct JSON literals with colliding 30-bit hashes could induce `O(M^2)` bucket probing in `TermDict`.
    *   *Mitigation:* Accepted as an explicit reasoner-wide limit mitigated by upstream input size bounds, avoiding speculative per-instance hash randomization across `TermDict` and `hash30.dart`.
*   **W3C Appendix A.3 Value-Space Unification (`xsd:string` / `xsd:double` ⊂ `rdf:JSON`):**
    *   *Contract:* Callers recognizing `rdf:JSON` alongside `xsd:string` or `xsd:double` (such as `RdfReasoner.rdfsFull()`) follow W3C RDF 1.2 Concepts Appendix A.3: `V(xsd:string)` (and its 6 subtypes) and `V(xsd:double)` are subsets of `V(rdf:JSON)`, whereas `U+0000` JSON strings and WHATWG `[INFRA]` booleans/null/arrays/objects remain distinct from XSD datatypes.
    *   *Mitigation:* Document Appendix A.3 subset/disjointness rules on `RdfDatatype.json` and in `README.md`, and verify the complete 42-datatype relation matrix and witness behavior in unit tests.

## Alternatives Considered

### Alternative A: Using `dart:convert` (`jsonDecode`) or a Hybrid Pre-Scan + `jsonDecode`

*   **Pros:** Reuses the Dart SDK's built-in JSON parser with fewer lines of code in `package:rdf_dart`.
*   **Cons:** Exhibits all four RFC 7493 and cross-runtime binary64 failures detailed in The Problem (#2). A hybrid pre-scanner that rejects duplicate keys, lone surrogates, and noncharacters while re-parsing numeric tokens and avoiding call-stack recursion already implements a full RFC 8259 parser while paying double parsing cost.
*   **Reason for Rejection:** Cannot satisfy RFC 7493 I-JSON or W3C RDF 1.2 numeric semantics across Dart VM, `dart2js`, and `dart2wasm`.

### Alternative B: Adding an External `pub.dev` JSON Package Dependency

*   **Pros:** Potentially offloads JSON tokenization to an external library.
*   **Cons:** No general-purpose Dart package on `pub.dev` enforces RFC 7493 duplicate-key, lone-surrogate, and noncharacter rejection alongside W3C RDF 1.2 `xsd:double` binary64 rounding (`-0.0 != +0.0`, `±INF` overflow) and `O(1)`-stack equality/hashing across Dart VM, `dart2js`, and `dart2wasm`, while adding third-party supply-chain and bundle surface.
*   **Reason for Rejection:** An internal leaf module meets all specification and cross-runtime constraints and adds no new runtime dependencies.

### Alternative C: Keeping the Preset Named `RdfReasoner.rdfsWithXsd()` While Including `rdf:JSON`

*   **Pros:** Avoids renaming an existing factory constructor.
*   **Cons:** Contradicts the method name (`rdf:JSON` is an RDF namespace datatype, not an XSD datatype), surprises callers expecting XSD-only bundling, and retains the missing `datatypes` extension parameter.
*   **Reason for Rejection:** `package:rdf_dart` `0.4.0` is unreleased with zero external users, so renaming to `RdfReasoner.rdfsFull({datatypes, ...})` states that the preset includes all built-in datatypes plus caller-supplied datatypes.

### Alternative D: Treating `rdf:JSON` as Completely Disjoint From `xsd:string` and `xsd:double` (or Unifying `[INFRA]` Booleans with `xsd:boolean`)

*   **Pros:** Complete disjointness causes `:payload rdfs:range rdf:JSON` to reject plain string and `xsd:double` literals; unifying JSON `true`/`false` with `xsd:boolean` treats `[INFRA]` and XSD booleans identically.
*   **Cons:** Complete disjointness contradicts W3C RDF 1.2 Concepts Appendix A.3 & Semantics §7 by reporting `IncompatibleDatatypeSubClassWitness` on valid `xsd:string rdfs:subClassOf rdf:JSON` assertions, reporting `DisjointDatatypeClashWitness` on valid string/double values, and missing valid cross-datatype D-entailments between `rdf:JSON` and `xsd:string`/`xsd:double`. Unifying WHATWG `[INFRA]` booleans with `[XMLSCHEMA11-2]` `xsd:boolean` diverges from `#JSON-mapping` and couples `XsdBooleanDatatype` into `json_datatype.dart`.
*   **Reason for Rejection:** Appendix A.3 explicitly defines JSON strings as RDF strings and JSON numbers as `xsd:double`, while mapping `true`, `false`, and `null` to `[INFRA]` literal values. Top-level string/double unification with distinct `[INFRA]` booleans matches the W3C specification cleanly and preserves minimal web tree-shaking.

### Alternative E: Adding `RdfDatatype.json` to `RdfReasoner.rdf()` and `RdfReasoner.rdfs()` by Default

*   **Pros:** Callers of `RdfReasoner.rdf()` and `RdfReasoner.rdfs()` would recognize `rdf:JSON` without passing `datatypes: [RdfDatatype.json]`.
*   **Cons:** Violates W3C RDF 1.2 Semantics §8, which specifies `rdf:JSON` as an optional datatype excluded from the minimal `{xsd:string, rdf:langString, rdf:dirLangString}` set, and retains `json_datatype.dart` and `XsdFloatDatatype` in every minimal web/Wasm bundle.
*   **Reason for Rejection:** Keeping `rdf()` and `rdfs()` minimal per W3C RDF 1.2 Semantics §8 preserves conformance and dead-code elimination; callers wanting all built-in datatypes by default use `RdfReasoner.rdfsFull()`.

### Alternative F: Direct `double.parse` Inside `json_datatype.dart` Instead of Delegating to `XsdDatatypes.double`

*   **Pros:** Slightly smaller JS output when `RdfDatatype.json` is used without any floating-point XSD datatype.
*   **Cons:** Duplicates `package:xsd`'s exponent saturation, early `±INF`/`±0.0` clamping, >800-digit sticky-bit normalizer, and `+0.0`/`-0.0` sentinel handling, creating a second binary64 code path that could drift from `xsd:double`.
*   **Reason for Rejection:** Delegating to `XsdDatatypes.double.tryDecodeValueKey(input, numStart, numEnd)` guarantees exact `xsd:double` parity with zero `package:xsd/src` imports while remaining tree-shaken out of non-JSON builds.

### Alternative G: Per-Object `HashSet<String>` or `List.sort` for Duplicate-Key Detection

*   **Pros:** Fewer lines of code than an iterative bottom-up merge sort.
*   **Cons:** On `dart2js`, `String.hashCode` is deterministic, leaving `HashSet<String>` open to `O(K^2)` hash-flooding slowdowns on crafted keys; Dart's `List.sort` uses dual-pivot quicksort (`O(K^2)` worst case); and `HashSet<String>` still requires sorting keys afterward for canonical hashing and lockstep `==`.
*   **Reason for Rejection:** Iterative bottom-up merge sort guarantees `O(K log K)` worst-case time and `O(1)` call-stack space while both detecting duplicates and producing canonical key order.

### Alternative H: Imposing an Artificial Nesting-Depth Cap (`maxJsonDepth`)

*   **Pros:** Bounds container nesting depth at parse time.
*   **Cons:** Rejects valid RFC 8259 / RFC 7493 JSON literals as ill-typed—violating W3C semantics by turning consistent graphs into inconsistent graphs—and adds a configuration option when a heap-iterative parser already runs in `O(1)` call-stack space at `>= 10,000` levels.
*   **Reason for Rejection:** Heap-iterative execution eliminates call-stack overflows without misclassifying valid JSON literals; overall memory/CPU remains bounded by upstream input size limits.

### Alternative I: Exposing Public `Literal.json(...)`, `decodeJson()`, or JSON-Only Witness Diagnostics Now

*   **Pros:** Provides convenience constructors/decoders on `Literal` and JSON-specific failure offsets on `IllTypedLiteralWitness.message`.
*   **Cons:** Returning standard Dart `Object?` loses `-0.0` vs. `+0.0`, collides JSON `null` with decode failure, and diverges between Dart VM `int` and JS `double`, while designing a public `RdfJsonValue` AST now locks in an API before JSON-LD 1.1 or SPARQL 1.2 consumers exist. Similarly, adding parse-offset formatting only for `rdf:JSON` on `IllTypedLiteralWitness` creates an asymmetric 4-file special case (41 of 42 datatypes return no parse detail) and couples offset tracking into the merge sort.
*   **Reason for Rejection:** Keeping core `Literal` syntactic and keeping `IllTypedLiteralWitness` uniform across all 42 datatypes preserves `0 bytes` impact on `rdf_dart.dart` and avoids asymmetric abstractions before uniform requirements exist.

## Non-Functional Requirements

*   **Call-Stack Bound:** `O(1)` Dart call-stack frames across JSON parsing, hashing, equality, and conclusion validation, verified at nesting depth `>= 10,000` across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Asymptotic Complexity:** `O(N + sum(K_i log K_i))` worst-case parse time for an input of `N` UTF-16 code units across objects of size `K_i`; `O(1)` `hashCode` lookup; single-pass conclusion literal interning in `RdfReasoner.entails()`.
*   **Cross-Runtime Parity:** Identical conformance and unit test outcomes across Dart VM (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).
*   **Bundle Retention Guarantees:** Zero retention of `_JsonRdfDatatype`, `JsonValueKey`, `XsdFloatDatatype`, or `FloatScanResult` in `dart compile js -O1` output for `RdfReasoner.rdfs()`, and zero retention of unrelated XSD codec classes in `RdfReasoner.rdf(datatypes: [RdfDatatype.json])`.

## Additional Resources

*   W3C RDF 1.2 Concepts and Abstract Data Model (Appendix A.3, `rdf:JSON`): [online specification](https://www.w3.org/TR/rdf12-concepts/#section-json) | [checked-in copy](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html)
*   W3C RDF 1.2 Semantics (§8 Datatype Entailment): [online specification](https://www.w3.org/TR/rdf12-semantics/) | [checked-in copy](../../specs/RDF%201.2%20Semantics.html)
*   W3C RDF 1.2 Semantics Test Manifest (`trs:json-*` entries): [manifest.ttl](../../specs/rdf-tests-main/rdf/rdf12/rdf-semantics/manifest.ttl)
*   [RFC 8259: The JavaScript Object Notation (JSON) Data Interchange Format](https://www.rfc-editor.org/rfc/rfc8259) and [RFC 7493: The I-JSON Message Format](https://www.rfc-editor.org/rfc/rfc7493)
*   Existing workspace design documents: [rdf_dart_reasoner.md](./rdf_dart_reasoner.md), [rdf_dart.md](./rdf_dart.md), [xsd.md](./xsd.md)

## Future Improvements

*   **Uniform Detailed Witness Diagnostics Across `RdfDatatype`:** If ingestion pipelines need offset-level lexical failure explanations on `IllTypedLiteralWitness`, add a uniform diagnostic hook across `RdfDatatype` covering both `package:xsd`'s `FormatException` offsets and `RdfDatatype.json` together.
*   **RFC 8785 (JCS) Canonicalization:** If a future dataset canonicalization or signing milestone requires canonical `rdf:JSON` serialization, an opt-in encoder can format `JsonValueKey` or raw I-JSON without changing `materialize()`'s lexical preservation contract.
*   **`rdf:XMLLiteral` and `rdf:HTML` Datatypes:** DOM-based optional RDF datatypes can follow the same isolated `RdfDatatype` descriptor and tree-shakeable sealed-subtype pattern in a dedicated milestone (gated to a major version if added to `RdfReasoner.rdfsFull` post-`1.0.0`).
*   **Typed Public JSON Value API (JSON-LD 1.1 / SPARQL 1.2):** If future JSON-LD 1.1 or SPARQL 1.2 modules require a public Dart representation of `rdf:JSON` values, design that API alongside those concrete consumers.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is partitioned into **5 incremental phases** (20 phase steps across **18 unique target files**: 2 created, 16 modified). Every phase leaves the workspace compiling cleanly with passing tests before the next phase begins. Note that workspace [analysis_options.yaml](../../analysis_options.yaml) enforces `public_member_api_docs: true` (requiring `///` dartdoc on all non-private declarations even under `lib/src/`), `prefer_final_locals: true`, and `avoid_relative_lib_imports: true` in `test/`.

### Phase 1: Leaf `rdf:JSON` Parser, `JsonValueKey` Model & Unit Tests

#### 1. [`packages/rdf_dart/lib/src/reasoner/json_datatype.dart`](../../packages/rdf_dart/lib/src/reasoner/json_datatype.dart) (Create)

*   **Type / Scope:** Package-internal leaf Dart library (`rdf:JSON` parser, validator, and `JsonValueKey` semantic value model).
*   **Proposed Changes:**
    *   Import only `package:xsd/xsd.dart` (`XsdDatatypes.double`, `XsdDatatypes.string`, `XsdPrimitiveSpace`, `XsdValueKey`), `../diagnostics.dart` (`isHighSurrogate`, `isLowSurrogate`, `combineSurrogates`), and `../hash30.dart` (`mix30`, `hashString30`). Add `///` dartdoc on `JsonValueKey`, `tryDecodeJsonValueKey`, and `tryDecodeJsonSemanticValueKey` to satisfy `public_member_api_docs`.
    *   Define package-internal `sealed class JsonValueKey` and private `final` subclasses:
        *   `_JsonNullKey` (`const _kJsonNullKey`, fixed 30-bit `hashCode = _kTagNull`)
        *   `_JsonBoolKey` (`const _kJsonFalseKey`, `const _kJsonTrueKey`, fixed 30-bit `hashCode = _kTagFalse` / `_kTagTrue`)
        *   `_JsonNumberKey(XsdValueKey xsdKey)` (`hashCode => mix30(_kTagNumber, xsdKey.hashCode)`)
        *   `_JsonStringKey(String value)` (`super._(mix30(_kTagString, hashString30(value)))`)
        *   `_JsonArrayKey(List<JsonValueKey> elements, int cachedHash)` (`const _kEmptyJsonArrayKey` with precomputed `const int` 30-bit hash matching `mix30(_kTagArray, 0)`)
        *   `_JsonObjectKey(List<String> sortedKeys, List<JsonValueKey> values, int cachedHash)` (`const _kEmptyJsonObjectKey` with precomputed `const int` 30-bit hash matching `mix30(_kTagObject, 0)`)
        *   Use distinct non-zero 30-bit domain tag constants (`_kTagNull`, `_kTagFalse`, `_kTagTrue`, `_kTagNumber`, `_kTagString`, `_kTagArray`, `_kTagObject`). For non-empty arrays, initialize `var h = _kTagArray`, fold `h = mix30(h, elements[i].hashCode)` for `i = 0..len - 1`, and finalize `mix30(h, len)`. For non-empty objects (after sorting), initialize `var h = _kTagObject`, fold `h = mix30(mix30(h, hashString30(sortedKeys[i])), values[i].hashCode)` for `i = 0..len - 1`, and finalize `mix30(h, len)`.
    *   Implement `operator ==` on `JsonValueKey`:
        *   `O(1)` fast paths: `identical(this, other)`, `other is! JsonValueKey`, `hashCode != other.hashCode`.
        *   Zero-allocation leaf equality for `_JsonNullKey`, `_JsonBoolKey`, `_JsonNumberKey` (`xsdKey == other.xsdKey`), and `_JsonStringKey` (`value == other.value`).
        *   Heap-worklist loop (`List<JsonValueKey>`) for `_JsonArrayKey` and `_JsonObjectKey`: check matching subtype and length, compare `sortedKeys[i] == other.sortedKeys[i]` in lockstep for objects, compare leaf children inline without pushing onto the worklist, and push nested container pairs (`O(1)` call stack).
    *   Also expose `Object? tryDecodeJsonSemanticValueKey(String input)` delegating to `tryDecodeJsonValueKey` and projecting top-level `_JsonNumberKey` to `XsdValueKey` (`xsdKey`) and top-level `_JsonStringKey` to `XsdDatatypes.string.tryDecodeValueKey(value) ?? key` so `TermDict` unifies `xsd:double` and XML-1.1-compatible `xsd:string` values while keeping `U+0000` JSON strings, `[INFRA]` booleans, `null`, arrays, and objects isolated in `JsonValueKey`.
        *   **8 Parser States:** `expectValue`, `expectArrayFirstOrEnd`, `expectArrayCommaOrEnd`, `expectObjectKeyOrEnd`, `expectObjectKey` (entered after `,` in `expectObjectCommaOrEnd`, accepting only `"` and rejecting `}` so trailing commas in objects such as `{"a": 1, }` are rejected), `expectObjectColon`, `expectObjectCommaOrEnd`, and `expectEof` (entered when the root value completes). Note that `,` in `expectArrayCommaOrEnd` transitions to `expectValue` (which already rejects `]`, rejecting array trailing commas `[1, ]`).
        *   **Heap Frame Stack:** `List<_ParseFrame>` holding `_ArrayFrame(List<JsonValueKey> elements)` and `_ObjectFrame(List<String> keys, List<JsonValueKey> values)` with no artificial nesting-depth limit.
        *   **Whitespace:** Skip only `0x20`, `0x09`, `0x0A`, `0x0D` (`_skipJsonWhitespace`); reject empty/whitespace-only inputs and any non-whitespace trailing code units in `expectEof`.
        *   **Strings, Surrogates & Noncharacters:** Helper `_isUnicodeNoncharacter(int cp) => (cp >= 0xFDD0 && cp <= 0xFDEF) || (cp & 0xFFFE) == 0xFFFE;`. Scan from opening `"`:
            *   Fast path (no `\` encountered before closing `"`): reject `cu <= 0x1F`, BMP noncharacters (`_isUnicodeNoncharacter(cu)`), unpaired surrogates, and raw supplementary noncharacters (`combineSurrogates(high, low)` satisfying `_isUnicodeNoncharacter(cp)`); return `input.substring(start, end)`.
            *   Slow path (`StringBuffer` when `\` encountered): allow only `\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t`, and `\uXXXX` (`[0-9A-Fa-f]{4}`); require escaped high surrogate (`\uD800..\uDBFF`) to be immediately followed by escaped low surrogate (`\uDC00..\uDFFF`), combine via `combineSurrogates(high, low)`, reject if `_isUnicodeNoncharacter(cp)`, and emit both UTF-16 code units (identical to raw supplementary characters); reject standalone escaped low surrogates (`\uDC00..\uDFFF`) and escaped BMP noncharacters (`\uFDD0..\uFDEF`, `\uFFFE`, `\uFFFF`).
        *   **Numbers:** Scan RFC 8259 §6 grammar over `[numStart, numEnd)`; delegate valid slice to `XsdDatatypes.double.tryDecodeValueKey(input, numStart, numEnd)` and wrap non-null `XsdValueKey` in `_JsonNumberKey`.
        *   **Object Closing (`}`):** `K == 0` -> `_kEmptyJsonObjectKey`; `K == 1` -> single-entry `_JsonObjectKey`; `K >= 2` -> run iterative bottom-up stable merge sort (`width = 1, 2, 4, ...`) over `keys` (`String.compareTo`) and `values` in lockstep using two temporary scratch lists (`List<String>` and `List<JsonValueKey>`) of length `K`, then scan `i = 1..K - 1` returning `null` if `keys[i] == keys[i - 1]`, otherwise compute `cachedHash` and return `_JsonObjectKey`.

#### 2. [`packages/rdf_dart/test/json_datatype_test.dart`](../../packages/rdf_dart/test/json_datatype_test.dart) (Create — Phase 1 Unit Subset)

*   **Type / Scope:** Direct unit tests for `json_datatype.dart` (`package:rdf_dart/src/reasoner/json_datatype.dart`).
*   **Proposed Changes (Phase 1):**
    *   Test RFC 8259 lexical rejection cases: empty/whitespace-only inputs, `01`, `-00`, `+1`, `.5`, `1.`, `1.e2`, `1e`, `1e+`, `INF`, `+INF`, `-INF`, `NaN`, array and object trailing commas (`[1,]`, `{"a":1,}`), comments, trailing tokens, unterminated strings/arrays/objects, unescaped `U+0000..U+001F`, invalid escapes (`\'`, `\v`, `\0`, `\x41`, `\u{41}`, truncated `\u12`), and non-RFC-8259 whitespace (`U+FEFF`, `\v`, `\f`, `U+00A0`).
    *   Test RFC 7493 `MUST NOT` rejection: duplicate raw keys, duplicate keys after ASCII escape decoding (`{"a":1,"\u0061":2}`), duplicate keys across surrogate-pair escape vs. raw supplementary character (`{"\uD83D\uDE00":1,"😀":2}`), nested duplicate keys, unpaired UTF-16 surrogates (`"\uD800"`, `"\uDC00"`, `"\uDC00\uD800"`, `"\uD800\u0041"`, `"\uD800\uD800"`, plus raw lone surrogates passed directly to `tryDecodeJsonValueKey`), and all classes of Unicode noncharacters—both escaped and raw—in keys and values (`\uFDD0`, `\uFDEF`, `\uFFFE`, `\uFFFF`, `\uD83F\uDFFE` (`U+1FFFE`), `\uDBFF\uDFFF` (`U+10FFFF`), and raw `U+FDD0`, `U+FFFE`, `U+FFFF`, `U+1FFFE`, `U+10FFFF`).
    *   Test RFC 8259 + RFC 7493 acceptance, `JsonValueKey` equality, and 30-bit hashing: top-level primitives (`null`, `true`, `false`, numbers, strings), empty singleton hash consistency (`_kEmptyJsonArrayKey.hashCode` and `_kEmptyJsonObjectKey.hashCode`), `\/` == `/`, `\u0000`, case-insensitive hex escapes, valid surrogate escape pairs matching raw supplementary characters, binary64 numeric equivalence (`-0` == `-0.0` != `0`, `1E400` == `1E500`, `-1E400` == `-1E500` != `1E400`, `-1E-400` == `-0.0`, `1E-400` == `0.0`, `> 800`-character decimal literals exercising sticky-bit rounding, `9007199254740993` == `9007199254740992`), order-independent objects, ordered arrays, and `JsonValueKey.==` negative branches (non-`JsonValueKey` `other`, differing kinds, differing array/object lengths, equal-length objects with differing sorted keys, and equal-key objects with differing nested values).

*   **Phase 1 Checkpoint (run from `packages/rdf_dart`):**
    ```sh
    dart analyze --fatal-infos && dart test test/json_datatype_test.dart
    ```

### Phase 2: `RdfDatatype.json`, Single-Pass `entails()` Validation & Reasoner Integration

#### 3. [`packages/rdf_dart/lib/src/reasoner/datatype_descriptor.dart`](../../packages/rdf_dart/lib/src/reasoner/datatype_descriptor.dart) (Modify)

*   **Type / Scope:** Public `RdfDatatype` API and internal `RdfDatatypeInternal` extension.
*   **Proposed Changes:**
    *   Import `../vocab/rdf_vocab.dart` (`Rdf.json`) and `json_datatype.dart` (`JsonValueKey`, `tryDecodeJsonValueKey`).
    *   Update `RdfDatatype`'s class dartdoc to list `RdfDatatype.json` alongside `xsd`, `langString`, and `dirLangString`.
    *   Add `static const RdfDatatype json = _JsonRdfDatatype();` with dartdoc covering RFC 8259 + RFC 7493 lexical compliance (duplicate-key, lone-surrogate, and noncharacter rejection), `xsd:double` binary64 numeric semantics, W3C Appendix A.3 subset unification with `xsd:string` and `xsd:double`, syntactic `Literal.typed(rawJson, Rdf.json)` construction, and upstream byte-size guidance for untrusted inputs.
    *   Add zero-field `final class _JsonRdfDatatype extends RdfDatatype` returning `RdfIris.json` from `iri`.
    *   Update `RdfDatatype.byIri(String iri)`:
        *   Return `json` when `iri == RdfIris.json`.
        *   Remove `' in 0.4.0'` from the `UnsupportedError` message thrown for `RdfIris.xmlLiteral` and `RdfIris.html` (`'Optional W3C RDF datatype <$iri> is not supported.'`).
        *   Update `byIri` dartdoc to list `rdf:JSON` as supported, list only `rdf:XMLLiteral` and `rdf:HTML` under `UnsupportedError`, and note in the tree-shaking warning that calling `byIri` retains both the 39 XSD codecs and `RdfDatatype.json`.
    *   Extend all exhaustive switches in `RdfDatatypeInternal`:
        *   `iriTerm`: `_JsonRdfDatatype() => Rdf.json`
        *   `hasSameImplementationAs`: `_JsonRdfDatatype() => other is _JsonRdfDatatype`
        *   `tryDecodeValueKey` / `tryDecodeLexicalValueKey`: `_JsonRdfDatatype() => tryDecodeJsonSemanticValueKey(...)`
        *   `containsValueKey`: `_JsonRdfDatatype() => valueKey is JsonValueKey || (valueKey is XsdValueKey && _isJsonCompatibleXsdSpace(valueKey.primitiveSpace))`
        *   `isValueSpaceSubsetOf`: symmetric XSD subset relation including `_XsdRdfDatatype` in `{string, double}` ⊂ `_JsonRdfDatatype`, with `_JsonRdfDatatype() => other is _JsonRdfDatatype`
        *   `isValueSpaceDisjointWith`: symmetric non-disjointness across `_JsonRdfDatatype` and `_XsdRdfDatatype` in `{string, double}`, disjoint from all other datatypes

#### 4. [`packages/rdf_dart/lib/src/reasoner/saturation.dart`](../../packages/rdf_dart/lib/src/reasoner/saturation.dart) (Modify)

*   **Type / Scope:** Reasoner ill-typed literal pre-check and internal comments.
*   **Proposed Changes:**
    *   Add optional named parameter `{TermDict? termDict}` to `containsIllTypedRecognizedLiteral`:
        *   When `termDict != null` and `recognizedByIri.containsKey(obj.datatype.value)`, intern `obj` via `final termId = termDict.internTerm(obj);` and return `true` if `termDict.isIllTypedTerm(termId)`.
        *   When `termDict == null` (used by `EntailmentRegime.d` `isConsistent`), preserve `final dt = recognizedByIri[obj.datatype.value]; if (dt != null && dt.tryDecodeValueKey(obj) == null) return true;`.
    *   Update the internal comment on line 262 referencing `rdfsWithXsd` to `rdfsFull`.

#### 5. [`packages/rdf_dart/lib/src/reasoner/reasoner.dart`](../../packages/rdf_dart/lib/src/reasoner/reasoner.dart) (Modify — Step 1: `entails()` Wiring)

*   **Type / Scope:** Single-pass conclusion literal validation in `RdfReasoner.entails()`.
*   **Proposed Changes (Phase 2):**
    *   In `RdfReasoner.entails`, pass `termDict: state.termDict` to `containsIllTypedRecognizedLiteral(conclusion, _recognizedByIri, termDict: state.termDict)`.

#### 6. [`packages/rdf_dart/test/reasoner_store_and_datatypes_test.dart`](../../packages/rdf_dart/test/reasoner_store_and_datatypes_test.dart) (Modify)

*   **Type / Scope:** Unit tests for `RdfDatatype` and `RdfDatatype.byIri`.
*   **Proposed Changes:**
    *   Update `RdfDatatype.byIri(RdfIris.json)` expectation (line 417) from `throwsUnsupportedError` to `same(RdfDatatype.json)`, while retaining `throwsUnsupportedError` assertions for `RdfIris.xmlLiteral` and `RdfIris.html`.
    *   Add direct defensive guard assertion `RdfDatatype.json.tryDecodeValueKey(Literal.string('{}')) == null` (via `RdfDatatypeInternal`).

#### 7. [`packages/rdf_dart/test/json_datatype_test.dart`](../../packages/rdf_dart/test/json_datatype_test.dart) (Modify — Phase 2 Reasoner Integration & Stress Subset)

*   **Type / Scope:** End-to-end reasoner integration and deep-nesting/wide-object stress tests.
*   **Proposed Changes (Phase 2):**
    *   Test `RdfDatatype.json` metadata, membership, and set-relation methods (`iri`, `iriTerm`, `hasSameImplementationAs`, `containsValueKey`, `isValueSpaceSubsetOf`, `isValueSpaceDisjointWith`) across all 42 built-in datatypes.
    *   Test end-to-end reasoner behavior under `RdfReasoner.d(...)`, `RdfReasoner.rdf(...)`, `RdfReasoner.rdfs(...)`, and `RdfReasoner.rdfsFull()`: ill-typed `rdf:JSON` in asserted triples and nested `TripleTerm`s producing `IllTypedLiteralWitness`, `entails()` over semantically equivalent `rdf:JSON` literals (plus bidirectional cross-datatype entailment with `xsd:string` / `xsd:NCName` / `xsd:double` in asserted triples and `TripleTerm`s), `U+0000` vs XML 1.1 `U+FDD0` string boundaries, `[INFRA]` boolean vs `xsd:boolean` distinctness, `:p rdfs:range rdf:JSON` satisfiability on plain `xsd:string`/`xsd:double` vs `DisjointDatatypeClashWitness` on `xsd:integer`/`xsd:boolean`/`rdf:langString`, `xsd:string`/`xsd:double rdfs:subClassOf rdf:JSON` satisfiability vs `rdf:JSON rdfs:subClassOf xsd:string` `IncompatibleDatatypeSubClassWitness`, `:p rdfs:range xsd:string` `OutOfRangeLiteralWitness` on `rdf:JSON` `U+0000` strings/numbers, and `materialize()` preserving exact input JSON lexical strings.
    *   Test stack-safe deep nesting (`>= 10,000` levels of nested arrays and nested objects) under `isConsistent`, `checkConsistency`, and `entails` (matching and leaf-mismatching pairs), plus objects with `>= 2,000` keys verifying deterministic order-independent equivalence and duplicate-key rejection within the standard test timeout.

*   **Phase 2 Checkpoint (run from `packages/rdf_dart`):**
    ```sh
    dart analyze --fatal-infos && dart test test/json_datatype_test.dart test/reasoner_store_and_datatypes_test.dart
    ```

### Phase 3: Atomic `RdfReasoner.rdfsFull` Preset Rename & Call-Site Migration

#### 8. [`packages/rdf_dart/lib/src/reasoner/reasoner.dart`](../../packages/rdf_dart/lib/src/reasoner/reasoner.dart) (Modify — Step 2: `rdfsFull` Rename)

*   **Type / Scope:** Public `RdfReasoner.rdfsFull` preset and factory documentation.
*   **Proposed Changes:**
    *   Rename `factory RdfReasoner.rdfsWithXsd` to `factory RdfReasoner.rdfsFull({Iterable<RdfDatatype> datatypes = const <RdfDatatype>[], bool emitAxiomaticTriples = false, int maxDerivedTuples = 1000000, int maxBacktrackSteps = 100000})`.
    *   Include `RdfDatatype.json` in `rdfsFull`'s `baseDatatypes` alongside `RdfDatatype.langString`, `RdfDatatype.dirLangString`, and all 39 `XsdDatatypes.values` (42 built-ins total), forwarding `datatypes` as `extraDatatypes` to `_buildDatatypeRegistry`.
    *   Update dartdoc across `RdfReasoner` factories to document `rdfsFull` vs. opt-in datatype recognition in minimal `rdf()`/`rdfs()` regimes, `rdfsFull`'s post-`1.0.0` major-version evolution contract for future optional datatypes, and `@throws` documentation on `rdfsFull` (`RangeError`, `ArgumentError`, `FormatException`).

#### 9. [`packages/rdf_dart/lib/reasoner.dart`](../../packages/rdf_dart/lib/reasoner.dart) (Modify)

*   **Type / Scope:** Public library barrel documentation.
*   **Proposed Changes:**
    *   Update library-level dartdoc replacing `[RdfReasoner.rdfsWithXsd]` with `[RdfReasoner.rdfsFull]` (42 built-in datatypes including `rdf:JSON`) and documenting opt-in datatype recognition in minimal `rdf()`/`rdfs()` regimes.

#### 10. [`packages/rdf_dart/test/reasoner_test.dart`](../../packages/rdf_dart/test/reasoner_test.dart) (Modify)

*   **Type / Scope:** Public `RdfReasoner` unit and end-to-end workflow tests.
*   **Proposed Changes:**
    *   Replace all `RdfReasoner.rdfsWithXsd` calls with `RdfReasoner.rdfsFull`.
    *   Update recognized-datatype count assertion (line 35) from `41` to `42` and assert `RdfDatatype.json` membership.
    *   Add tests for `RdfReasoner.rdfsFull()` `rdf:JSON` entailment, `RdfReasoner.rdfsFull(datatypes: [...])` custom datatype extension, idempotent built-in deduplication (`datatypes: [RdfDatatype.json]`), conflicting-IRI `ArgumentError`, and invalid-IRI `FormatException`.

#### 11. [`packages/rdf_dart/example/rdf_dart_example.dart`](../../packages/rdf_dart/example/rdf_dart_example.dart) (Modify)

*   **Type / Scope:** Runnable package example.
*   **Proposed Changes:**
    *   Update `RdfReasoner.rdfsWithXsd()` to `RdfReasoner.rdfsFull()`.

*   **Phase 3 Checkpoint (run from `packages/rdf_dart`):**
    ```sh
    dart analyze --fatal-infos && dart test test/reasoner_test.dart && dart run example/rdf_dart_example.dart
    ```

### Phase 4: W3C Conformance Codegen & Web Tree-Shaking Smoke Tests

#### 12. [`packages/rdf_dart/tool/generate_w3c_semantics_tests.dart`](../../packages/rdf_dart/tool/generate_w3c_semantics_tests.dart) (Modify)

*   **Type / Scope:** Offline W3C semantics conformance test generator.
*   **Proposed Changes:**
    *   Set `expectedSkippedEntries: 0` on the `w3c_rdf12_semantics_test.dart` `_SemanticsSuiteSpec`.
    *   Update `verifySummary` and `generateSummary` strings to `29 active + 0 skipped` for RDF 1.2 Semantics and `47 active + 1 skipped` for RDF 1.1 `rdf-mt`.
    *   Remove `dtIri == RdfIris.json` from the `deferredSkip` check and change the remaining `xmlLiteral`/`html` skip reason to `'Requires optional datatype <$dtIri> (not supported)'` (removing hardcoded `'0.4.0'`).
    *   Add `if (dtIri == RdfIris.json) return 'RdfDatatype.json';` to `_emitDatatypeExpr`.

#### 13. [`packages/rdf_dart/test/w3c_rdf12_semantics_test.dart`](../../packages/rdf_dart/test/w3c_rdf12_semantics_test.dart) (Modify — Regenerated)

*   **Type / Scope:** Generated W3C RDF 1.2 Semantics conformance test suite.
*   **Proposed Changes:**
    *   Regenerate from `packages/rdf_dart` via `dart run tool/generate_w3c_semantics_tests.dart` so all 7 `trs:json-*` entries are active (29 active, 0 skipped).

#### 14. [`packages/rdf_dart/test/w3c_rdf11_mt_test.dart`](../../packages/rdf_dart/test/w3c_rdf11_mt_test.dart) (Modify — Regenerated)

*   **Type / Scope:** Generated W3C RDF 1.1 Model Theory conformance test suite.
*   **Proposed Changes:**
    *   Regenerate from `packages/rdf_dart` via `dart run tool/generate_w3c_semantics_tests.dart` so the single `rdf:XMLLiteral` entry carries the version-agnostic skip reason (47 active, 1 skipped).

#### 15. [`packages/rdf_dart/test/tree_shaking_smoke_test.dart`](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart) (Modify)

*   **Type / Scope:** VM-hosted `dart compile js -O1` dead-code-elimination tests.
*   **Proposed Changes:**
    *   In the existing `RdfReasoner.rdfs()` test (which already asserts `isNot(contains('XsdFloatDatatype'))` at line 269), add negative assertions confirming `JsonValueKey`, `_JsonRdfDatatype`, and `FloatScanResult` are absent.
    *   Add a new `dart compile js -O1` test whose temporary `main.dart` builds two `Graph`s containing `Literal.typed('{"a": 1}', Rdf.json)` and `Literal.typed('{"a": 1.0}', Rdf.json)` (selected dynamically from `args` so `dart2js -O1` does not constant-fold away decoding) and prints `RdfReasoner.rdf(datatypes: [RdfDatatype.json]).entails(g1, g2)` and `isConsistent(g1)`. Assert positive retention of `RdfReasoner`, `_JsonRdfDatatype`, `JsonValueKey`, and `XsdFloatDatatype`, and negative exclusion of `XsdDateTimeDatatype`, `XsdDecimalDatatype`, `XsdBigIntDatatype`, `XsdIntDatatype`, `XsdDurationDatatype`, `XsdBooleanDatatype`, `XsdHexBinaryDatatype`, and `XsdBase64BinaryDatatype`.

*   **Phase 4 Checkpoint (run from `packages/rdf_dart`):**
    ```sh
    dart analyze --fatal-infos && dart run tool/generate_w3c_semantics_tests.dart --check && dart test test/w3c_rdf12_semantics_test.dart test/w3c_rdf11_mt_test.dart test/tree_shaking_smoke_test.dart
    ```

### Phase 5: Documentation, Changelog & Full Multi-Runtime Verification Gate

#### 16. [`packages/rdf_dart/README.md`](../../packages/rdf_dart/README.md) (Modify)

*   **Type / Scope:** Package documentation.
*   **Proposed Changes:**
    *   Replace `rdfsWithXsd` with `rdfsFull`, document `RdfDatatype.json` and opt-in datatype recognition in minimal `rdf()`/`rdfs()` regimes, explain `Literal.typed(rawJson, Rdf.json)` syntactic construction vs. semantic `entails()`, document Appendix A.3 value-space unification (`xsd:string` + subtypes and `xsd:double` as subsets of `rdf:JSON`, while `U+0000` strings, `[INFRA]` booleans, `null`, arrays, and objects remain distinct), `-0.0`/`+0.0`/`±INF` semantics, upstream byte-size limits for untrusted inputs, and non-goals (not JSON-LD, no RFC 8785 JCS canonicalization).

#### 17. [`packages/rdf_dart/CHANGELOG.md`](../../packages/rdf_dart/CHANGELOG.md) (Modify)

*   **Type / Scope:** Package changelog (`0.4.0` unreleased entry).
*   **Proposed Changes:**
    *   Update the `0.4.0` entry to list `RdfDatatype.json`, `RdfReasoner.rdfsFull`, and 76 active (of 77 total) W3C semantics tests (29 of 29 RDF 1.2 Semantics + 47 of 48 RDF 1.1 `rdf-mt`).

#### 18. [`docs/designs/rdf_dart_reasoner.md`](./rdf_dart_reasoner.md) (Modify)

*   **Type / Scope:** Sibling reasoner design document cross-reference.
*   **Proposed Changes:**
    *   Add a cross-reference note linking to [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md) for `RdfDatatype.json` support, single-pass `entails()` conclusion interning, and the rename of `RdfReasoner.rdfsWithXsd` to `RdfReasoner.rdfsFull`.

#### 19. [`docs/designs/rdf_dart.md`](./rdf_dart.md) (Modify)

*   **Type / Scope:** Sibling core package design document cross-reference.
*   **Proposed Changes:**
    *   Update the `rdf:JSON` non-goal bullet to clarify that core `package:rdf_dart/rdf_dart.dart` keeps `Literal` syntactic while semantic `rdf:JSON` recognition lives in `package:rdf_dart/reasoner.dart` (linking to [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md)).

#### 20. [`README.md`](../../README.md) (Modify)

*   **Type / Scope:** Workspace root `Design Documents` index.
*   **Proposed Changes:**
    *   Add [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md) to the `## Design Documents` list (lines 41–48).

### Verification Plan (Phase 5 Final Gate)

*   **W3C Codegen Freshness (from `packages/rdf_dart`):**
    *   `dart run tool/generate_w3c_semantics_tests.dart --check` — confirms `29 active + 0 skipped` for RDF 1.2 Semantics and `47 active + 1 skipped` for RDF 1.1 `rdf-mt`.
*   **Formatting, Fatal-Info Static Analysis & Dartdoc:**
    *   From workspace root: `dart format --output=none --set-exit-if-changed .` and `dart analyze --fatal-infos` (zero errors, warnings, or info-level lints).
    *   From `packages/rdf_dart`: `dart doc --dry-run` (zero broken doc references or warnings).
*   **Cross-Runtime Unit, Conformance & Stress Tests (from `packages/rdf_dart`):**
    *   `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm`
    *   Confirm all 29 active tests in [w3c_rdf12_semantics_test.dart](../../packages/rdf_dart/test/w3c_rdf12_semantics_test.dart), all 47 active (of 48 total) tests in [w3c_rdf11_mt_test.dart](../../packages/rdf_dart/test/w3c_rdf11_mt_test.dart), all [json_datatype_test.dart](../../packages/rdf_dart/test/json_datatype_test.dart) assertions (including `>= 10,000`-depth nesting and `>= 2,000`-key objects), updated [reasoner_test.dart](../../packages/rdf_dart/test/reasoner_test.dart) / [reasoner_store_and_datatypes_test.dart](../../packages/rdf_dart/test/reasoner_store_and_datatypes_test.dart), and VM-hosted [tree_shaking_smoke_test.dart](../../packages/rdf_dart/test/tree_shaking_smoke_test.dart) pass.
*   **Runnable Example Smoke Check (from `packages/rdf_dart`):**
    *   `dart run example/rdf_dart_example.dart` exits `0`.
*   **Per-File Line Coverage Gate (from `packages/rdf_dart`):**
    *   Run `dart test --branch-coverage --coverage-path=coverage/lcov.info` and verify `>= 95%` line coverage **per file** across [json_datatype.dart](../../packages/rdf_dart/lib/src/reasoner/json_datatype.dart) and every modified reasoner library file ([datatype_descriptor.dart](../../packages/rdf_dart/lib/src/reasoner/datatype_descriptor.dart), [reasoner.dart](../../packages/rdf_dart/lib/src/reasoner/reasoner.dart), [saturation.dart](../../packages/rdf_dart/lib/src/reasoner/saturation.dart)).

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
