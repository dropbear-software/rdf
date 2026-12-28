# Foundational XSD 1.1 Datatype Package (`package:xsd`) for RDF 1.1, RDF 1.2 & RDFS 1.2

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-16

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> `package:xsd` initially shipped at `1.0.0` with all 39 RDF-compatible XSD 1.1 built-in datatypes, was updated to `1.1.0` ([rdf_dart_reasoner.md](./rdf_dart_reasoner.md)) with additive `XsdDatatype.containsValueKey(XsdValueKey)` for cross-datatype RDF/RDFS value-space membership, and was updated to `1.2.0` ([shacl.md](./shacl.md)) with additive W3C XSD 1.1 Part 2 partial/timeline ordering (`XsdOrdering`, `compareTimelineTo`, `partialCompareTo`) and single-step binary32 rounding (`XsdDecimal.toFloat32()`).

This document specifies `package:xsd` (`1.2.0`, originally introduced at `1.0.0` and updated at `1.1.0`), a standalone Dart library in `/home/mark/Code/egm_rdf` ([`packages/xsd`](../../packages/xsd/)) with zero runtime dependencies (including no dependency on sibling `package:iri`, specified in [iri.md](./iri.md)). It implements all **39** W3C XML Schema Definition Language (XSD) 1.1 Part 2 built-in datatypes recommended for W3C Resource Description Framework (RDF) 1.1, RDF 1.2, and RDF Schema (RDFS) 1.2, providing identical XSD lexical validation, canonicalization, `XsdValueKey` equivalence, partial/timeline ordering (`XsdOrdering`), and RDFS set-relation behavior across the Native Dart VM (`vm`), JavaScript (`dart2js` / `ddc`), and WebAssembly (`dart2wasm`).

`package:xsd` addresses two distinct requirements when working with typed RDF literals in Dart:

1.  **Idiomatic Dart Application Serialization:** Applications using RDF as a data store convert literal strings to and from built-in `dart:core` types (`bool`, `int`, `BigInt`, `double`, `String`) via `dart:convert` `Codec<T, String>` without wrapping primitive numbers or strings in 39 custom classes. Dedicated immutable value classes (`XsdDecimal`, `XsdDuration`, `XsdDateTime`, `XsdDate`, `XsdTime`, five `XsdG*` partial-date classes, and `XsdBytes`) are introduced only where Dart SDK types lose precision, discard timezone offsets, or lack value-based `==` and `hashCode`.
2.  **W3C RDF 1.2 & RDFS 1.2 Semantic Conformance:** Downstream workspace packages (`package:rdf_dart`—including [reasoner.dart](../../packages/rdf_dart/lib/reasoner.dart), [turtle.dart](../../packages/rdf_dart/lib/turtle.dart), and [trig.dart](../../packages/rdf_dart/lib/trig.dart)—`package:jsonld`, and `package:shacl`) need non-throwing lexical validation to classify ill-typed literals, canonical XSD 1.1 string formatting, hash-based cross-datatype value-space identity (`"1"^^xsd:boolean` and `"true"^^xsd:boolean` denote the same boolean; `"10"^^xsd:int`, `"10"^^xsd:integer`, and `"10.0"^^xsd:decimal` denote the same number), W3C XSD 1.1 partial/timeline ordering (`compareTimelineTo`, `partialCompareTo`, and single-step `XsdDecimal.toFloat32()`), and set-theoretic datatype relationships (value-space inclusion, disjointness, and cross-datatype `XsdValueKey` membership).

## The Problem

In RDF 1.1 and RDF 1.2 ([RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html#L3281-L3546)), typed literals combine a lexical string with a datatype IRI (`http://www.w3.org/2001/XMLSchema#xxx`). While syntactic RDF operations (such as graph storage and W3C RDF Dataset Canonicalization, `RDF-C 1.0`) compare literals by exact lexical string and datatype IRI, both **application data binding** and **W3C RDF/RDFS 1.2 semantic entailment** ([RDF 1.2 Semantics.html](../../specs/RDF%201.2%20Semantics.html#L2080-L2896)) depend on XSD 1.1 lexical-to-value (`L2V`) rules where built-in Dart primitives and existing `pub.dev` libraries violate XSD 1.1 invariants:

1.  **Dart Built-In Types Lose Data or Violate XSD 1.1 Value Spaces:**
    *   **JavaScript 53-bit `int` & Unified `Number`:** On `dart2js`, Dart `int` is backed by an IEEE-754 double that rounds 64-bit `xsd:long` and `xsd:unsignedLong` values above `2^53 - 1` (and signed 64-bit `int` on `vm`/`dart2wasm` cannot represent `xsd:unsignedLong >= 2^63`). JavaScript also unifies `int` and `double` (`(25.0 as Object) is int` and `identical(-0.0, 0.0)` are both `true` on `dart2js`), and `(-0).toString()` can emit `"-0.0"`.
    *   **No Base-10 Decimal or Binary32 Float in `dart:core`:** `dart:core` has no arbitrary-precision base-10 decimal type for `xsd:decimal` (while `package:decimal` wraps fraction-reducing `package:rational` and accepts `"1e5"` scientific notation forbidden by `xsd:decimal`). Representing `xsd:float` with 64-bit `double.parse` followed by `Float32List` performs two-step rounding (`decimal -> binary64 -> binary32`), mis-rounding binary32 midpoints ([float-16777206-5.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/datatypes/float-16777206-5.ttl#L4)), while `double.toString()` emits 64-bit precision digits instead of 32-bit XSD canonical scientific form (`"1.0E-1"`).
    *   **Lossy `DateTime`, `Duration`, and Mutable `Uint8List`:** `dart:core` `DateTime` cannot represent timezone-less local wall times, discards explicit timezone offsets (`-05:00` vs. `Z`, which XSD 1.1 preserves in its value space and canonical form), truncates microseconds to milliseconds on `dart2js`, and cannot represent date-only, time-only, or partial Gregorian dates (`gYear`, `gMonthDay`). `dart:core` `Duration` cannot represent calendar months (`P1Y2M`) or arbitrary decimal seconds. `Uint8List` (`hexBinary`, `base64Binary`) is mutable and uses object-reference identity for `==` and `hashCode`.
2.  **Dart `Object.==` Diverges from RDF 1.2 D-Entailment Value Identity:**
    Under RDF 1.2 D-entailment ([RDF 1.2 Semantics.html](../../specs/RDF%201.2%20Semantics.html#L2200-L2292)), all 13 integer subtypes share `xsd:decimal`'s value space (`"10"^^xsd:int`, `"10"^^xsd:integer`, and `"10.0"^^xsd:decimal` denote the same value), yet in Dart `10 == BigInt.from(10)` is `false`. Conversely, XSD 1.1 makes primitive value spaces mutually disjoint (`"10"^^xsd:int` != `"10.0E0"^^xsd:double`; `xsd:string` != `xsd:anyURI`; `xsd:hexBinary` != `xsd:base64Binary`), whereas Dart evaluates `10 == 10.0` as `true` and shares `String` and `XsdBytes` across disjoint XSD primitives. On `xsd:float` and `xsd:double`, XSD 1.1 treats `+0.0` and `-0.0` as distinct values and `NaN` as identical to `NaN`—opposite to Dart's `double.==`.
3.  **Divergent RDF Lexical Spaces vs. Dart SDK and XML Pre-Lexical Parsers:**
    Dart's `int.parse`, `double.parse`, and `base64.decode` accept constructs that XSD 1.1 in RDF rejects, or vice versa. W3C RDF Semantics does not apply XML pre-lexical whitespace normalization to RDF literals in any concrete syntax (including RDF/XML), so `" 3 "^^xsd:int` is ill-typed ([test002.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/xmlsch-02/test002.ttl#L23)), `"\u0000"^^xsd:string` is ill-typed under XML 1.1 `Char` ([ill-formed-string.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/az-tests/ill-formed-string.ttl#L1)), and ill-typed literals are syntactically legal RDF graph terms that must be classified without exception-throwing overhead.
4.  **XSD Derivation Trees Diverge from RDFS Set Semantics:**
    Under RDFS recognizing `D` ([RDF 1.2 Semantics.html](../../specs/RDF%201.2%20Semantics.html#L2562-L2603)), datatypes behave as classes whose extensions are their mathematical value spaces. Single-parent XSD `baseType` ancestry misses cross-branch subsets (`xsd:unsignedByte` `0..255` is a subset of `xsd:short` `-32768..32767`; `xsd:language` is a subset of `xsd:NCName`, `xsd:Name`, and `xsd:NMTOKEN`), intra-family disjointness (`positiveInteger` vs. `negativeInteger`), and singleton overlaps (`nonNegativeInteger` and `nonPositiveInteger` intersect at `{0}` per [same-as-one001.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/az-tests/same-as-one001.ttl#L1-L5)).

`package:xsd` addresses these requirements by pairing idiomatic Dart representations (one immutable custom class per non-SDK XSD primitive space, plain SDK primitives everywhere else) with a closed catalog of 39 `XsdDatatype<T>` descriptors providing `Codec<T, String>` conversion, zero-allocation slice validation, XSD 1.1 canonicalization, covariance-safe `XsdValueKey` identity, and set-theoretic datatype relations.

## Goals

*   **Zero-Dependency Multi-Runtime Leaf Package:** Deliver [`packages/xsd`](../../packages/xsd/) (`package:xsd` `1.2.0`, originally `1.0.0`, `sdk: ^3.14.0`) with zero external `pub.dev` dependencies, zero dependency on `package:iri`, `0 KB` of bundled Unicode Character Database lookup tables, and identical XSD validation, canonicalization, `XsdValueKey` equivalence, partial/timeline ordering, and RDFS set-relation results across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
*   **Complete 39-Datatype W3C RDF 1.2 Coverage:** Support all **39** RDF-compatible XSD 1.1 built-in datatypes listed in Section 5.1 of [RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html#L3383-L3443), indexed via `XsdDatatypes` and `XsdIris`.
*   **Strict Post-Facet Lexical Validation & Allocation-Free Negative Paths:** Enforce XSD 1.1 lexical-space membership without XML pre-lexical whitespace trimming (passing W3C `xmlsch-02`, `malformed-literal`, `ill-formed-string`, `float-*`, and `double-*` semantics tests), exposing `[start, end)` slice-aware `isValidLexical`, `tryDecode`, `tryCanonicalize`, and `tryDecodeValueKey` with zero exception, substring, or `BigInt` heap allocations on invalid inputs.
*   **Idiomatic Dart Value Mapping & Checked `Codec<T, String>`:** Map XSD types that fit without loss in `dart:core` to `bool`, `int` (`<= 32`-bit), `BigInt` (`64`-bit and unbounded up to the implementation digit limit), `double` (with single-step IEEE-754 binary32 `floatPtRound` rounding on `xsd:float`), and `String`. Provide dedicated immutable value classes (`XsdDecimal` with `Comparable<XsdDecimal>`, `XsdDuration`, `XsdDateTime`, `XsdDate`, `XsdTime`, `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay`, `XsdGDay`, and defensive-copied `XsdBytes`) where Dart SDK types lose data or lack value equality, validating value-space bounds inside every `encode(T)` and `valueKey(T)` call.
*   **Cross-Datatype Value Identity (`XsdValueKey`) & RDFS Set Relations:** Provide covariance-safe `XsdValueKey` projection (`O(1)` in datatype hierarchy depth, enabling expected `O(1)` `Set`/`Map` lookup with `O(L)` worst-case hashing and equality in payload length `L`) alongside `baseDatatype`, `primitiveDatatype`, `isDerivedFrom`, `isValueSpaceSubsetOf`, `isValueSpaceDisjointWith`, and `containsValueKey`.
*   **Bounded Diagnostics & Adversarial Input Resilience:** Guarantee `O(N)` worst-case lexical validation time, enforce XSD 1.1 Section 5.4 partial-implementation bounds (`<= 4,096` significant base-10 digits/scale and `±(2^53 - 1)` calendar years/months) against CPU/memory amplification, and format `FormatException` messages with `source: null`, original-buffer UTF-16 `offset`s on lexical failures, `<= 120`-unit excerpts, and escaped control/surrogate/noncharacter/`Bidi_Control` characters.

## Non-Goals

*   **Four-State XSD 1.1 Partial Ordering (`less`, `equal`, `greater`, `indeterminate`) in `1.0.0` (superseded in `1.2.0` by [shacl.md](./shacl.md)):** Comparing timezone-uncertain calendar values (`±14:00` window) and month-vs.-day durations (4 anchor timestamps) was excluded from `1.0.0` because RDF 1.2 and RDFS 1.2 Semantics never invoke `<` or `>` ordering, and subsequently shipped additively in `1.2.0` (`XsdOrdering`, `compareTimelineTo`, `partialCompareTo`, and `XsdDecimal.toFloat32()`) while keeping SPARQL dynamic implicit timezones and cross-primitive numeric promotion outside `package:xsd`.
*   **`package:iri` Dependency or RFC 3987 Grammar Validation in `xsd:anyURI`:** `xsd:anyURI` implements normative XSD 1.1 Section 3.3.17 (XML 1.1 `Char*` sequences with no URI syntax validation); RFC 3987 `IRI-reference` grammar validation belongs exclusively to `package:iri`.
*   **Full BCP 47 Subtag Registry Validation in `xsd:language`:** `xsd:language` implements normative XSD 1.1 Section 3.4.3 (`[a-zA-Z]{1,8}(-[a-zA-Z0-9]{1,8})*` with case-sensitive `xsd:string` value identity); case-insensitive BCP 47 `rdf:langString` and `rdf:dirLangString` handling belongs in `package:rdf_dart` (a downstream workspace package).
*   **RDF-Namespace and Excluded XML-Only Datatypes:** `rdf:langString`, `rdf:dirLangString`, `rdf:JSON`, `rdf:HTML`, and `rdf:XMLLiteral` belong in downstream RDF packages, and the XML-context/sequence XSD types unsuitable for RDF (`QName`, `ENTITY`, `ID`, `IDREF`, `NOTATION`, `IDREFS`, `ENTITIES`, `NMTOKENS`) are excluded per [RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html#L3451-L3468).
*   **RDF Dataset Canonicalization (`RDF-C 1.0`), SPARQL Type Promotion, and Decimal Division:** Blank-node dataset canonicalization (`RDF-C 1.0`), SPARQL/XPath cross-family numeric equality (`25 == 25.0e0`), general-purpose decimal division/rounding arithmetic, and user-defined XML Schema facet derivation are out of scope.

## Open Questions

*   None currently open.

## Critical User Journeys (CUJs)

### CUJ 1: Serializing and Deserializing Dart Application Data via `XsdDatatype` and `Codec`

*   **Given**: A Dart application running on `vm`, `dart2js`, or `dart2wasm` maps domain models (containing booleans, 8/32-bit `int` counts, 64-bit `BigInt` counters, `XsdDecimal` amounts, timezone-offset `XsdDateTime` timestamps, `XsdDuration` billing cycles, and `XsdBytes` digests) to and from XSD literal strings.
*   **When**: The caller invokes `XsdDatatypes.decimal.decode("025.00")` / `.encode(...)`, `XsdDatatypes.unsignedLong.decode("18446744073709551615")`, `XsdDatatypes.dateTime.decode("2026-11-16T07:00:00-05:00")`, or passes an out-of-range Dart value such as `XsdDatatypes.byte.encode(300)` or `XsdDatatypes.token.encode("  a  ")`.
*   **Then**: Valid strings decode without loss into immutable Dart values with value-based `==` and `hashCode`; `encode` emits XSD 1.1 canonical lexical strings (`"25"`, `"18446744073709551615"`, `"2026-11-16T07:00:00-05:00"`); and out-of-domain Dart inputs to `encode` throw a `FormatException` rather than emitting ill-typed RDF literals.

### CUJ 2: Validating Raw Parser Slices and Classifying Ill-Typed RDF Literals

*   **Given**: A downstream Turtle/N-Triples parser or RDF 1.2 D-entailment engine holds raw literal spans inside an input buffer, including syntactically legal RDF literals that are ill-typed in XSD 1.1—such as `" 3 "^^xsd:int` ([test002.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/xmlsch-02/test002.ttl#L23)), `"\u0000"^^xsd:string` ([ill-formed-string.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/az-tests/ill-formed-string.ttl#L1)), `"c"^^xsd:integer` ([malformed-literal.ttl](../../specs/rdf-tests-main/rdf/rdf12/rdf-semantics/malformed-literal.ttl#L4)), and Base64 strings with non-zero trailing pad bits.
*   **When**: The caller resolves the datatype via `XsdDatatypes.byIri(buffer, iriStart, iriEnd)` or `XsdDatatypes.byLocalName(buffer, localStart, localEnd)` and calls `dt.isValidLexical(buffer, start, end)` or `dt.tryDecode(buffer, start, end)` (or calls `dt.decode(buffer, start, end)` when an explicit diagnostic is desired).
*   **Then**: `isValidLexical` returns `false` and `tryDecode` returns `null` with zero exception, substring, or `BigInt` heap allocation; calling throwing `decode` produces a `dart:core` `FormatException` with `source == null`, the UTF-16 `offset` in `buffer`, and escaped non-printable or directional control characters (per Section 5.4).

### CUJ 3: Computing Cross-Datatype Value-Space Equivalence in RDF 1.2 D-Entailment

*   **Given**: An RDF 1.2 D-entailment processor evaluates literal equivalence across `"1"^^xsd:boolean` and `"true"^^xsd:boolean`, `"10"^^xsd:int` and `"10"^^xsd:integer` and `"10.0"^^xsd:decimal` ([test005a.nt](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/datatypes/test005a.nt#L16)), `"P0Y"^^xsd:yearMonthDuration` and `"PT0S"^^xsd:dayTimeDuration`, `"+0.0"^^xsd:double` and `"-0.0"^^xsd:double`, `"10"^^xsd:int` and `"10.0E0"^^xsd:double`, and `"0FB7"^^xsd:hexBinary` and `"D7c="^^xsd:base64Binary` on `vm`, `dart2js`, and `dart2wasm`.
*   **When**: Each well-typed literal is projected to an `XsdValueKey` via `dt.tryDecodeValueKey(lexical, start, end)` (or `dt.valueKey(decodedValue)`) and inserted into a `Set<XsdValueKey>`.
*   **Then**: Co-referent values within a shared primitive space (`"1"` and `"true"`; `10` across `int`, `integer`, and `decimal`; zero duration across `yearMonthDuration` and `dayTimeDuration`; `NaN` with `NaN`) produce `==`-equal `XsdValueKey`s with matching within-runtime `hashCode`s for expected `O(1)` `Set`/`Map` lookup, whereas `+0.0` vs. `-0.0`, `12:00:00Z` vs. `07:00:00-05:00`, and values from disjoint primitive spaces (`decimal` vs. `double` even on `dart2js`, `float` vs. `double`, `string` vs. `anyURI`, `hexBinary` vs. `base64Binary`) compare unequal.

### CUJ 4: Querying RDFS Datatype Subsumption and Disjointness

*   **Given**: An RDFS 1.2 entailment engine recognizing `D` evaluates schema constraints involving `xsd:unsignedByte` vs. `xsd:short`, `xsd:language` vs. `xsd:NCName`, `xsd:boolean` vs. `xsd:integer` ([RDF 1.2 Semantics.html](../../specs/RDF%201.2%20Semantics.html#L2888-L2893)), and `xsd:nonNegativeInteger` vs. `xsd:nonPositiveInteger` ([same-as-one001.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/az-tests/same-as-one001.ttl#L1-L5)).
*   **When**: The reasoner inspects `isValueSpaceSubsetOf`, `isValueSpaceDisjointWith`, `baseDatatype`, `primitiveDatatype`, and `isDerivedFrom` on `XsdDatatype`.
*   **Then**: Cross-branch value-space subsets (`unsignedByte` subset of `short`; `language` subset of `ncName`) evaluate to `true`, disjoint value spaces (`boolean` vs. `integer`; `positiveInteger` vs. `nonPositiveInteger`) evaluate to `true`, and overlapping value spaces (`nonNegativeInteger` vs. `nonPositiveInteger` intersecting at `{0}`; `yearMonthDuration` vs. `dayTimeDuration` intersecting at zero duration) evaluate `isValueSpaceDisjointWith` to `false`.

## Technical Plan (Architecture)

### 1. Workspace and Package Module Structure

The root workspace ([pubspec.yaml](../../pubspec.yaml)) adds [`packages/xsd`](../../packages/xsd/) alongside [`packages/iri`](../../packages/iri/) (`workspace: [packages/iri, packages/xsd]`, later joined by [`packages/rdf_dart`](../../packages/rdf_dart/) and sibling packages), inheriting the strict workspace analyzer settings ([analysis_options.yaml](../../analysis_options.yaml): `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true`, `implementation_imports: error`, `public_member_api_docs`). `package:xsd` exposes a single public barrel ([xsd.dart](../../packages/xsd/lib/xsd.dart)) backed by an acyclic [`lib/src/`](../../packages/xsd/lib/src/) module graph.

```mermaid
flowchart TD
    subgraph Workspace["Dart Pub Workspace (/home/mark/Code/egm_rdf)"]
        Specs["specs/ (RDF 1.2 Concepts, RDF 1.2 Semantics, W3C rdf-tests)"]
        subgraph PkgXsd["packages/xsd (Zero External Dependencies)"]
            Barrel["lib/xsd.dart (Public Barrel: XsdDatatype, XsdDatatypes, XsdIris, XsdValueKey, XsdOrdering, Value Classes)"]
            Registry["lib/src/registry.dart (XsdIris & XsdDatatypes 39-Type Catalog)"]
            Codecs["lib/src/codecs/ (String, Boolean, Decimal/Int, Float, Duration, Calendar, Binary)"]
            Datatype["lib/src/datatype.dart (XsdDatatype Base & RDFS Set Relations)"]
            ValueKey["lib/src/value_key.dart (XsdPrimitiveSpace & XsdValueKey Projection)"]
            Ordering["lib/src/ordering.dart (XsdOrdering & Timeline/Baseline Helpers — 1.2.0)"]
            Values["lib/src/values/ (XsdDecimal, XsdDuration, Calendar Types, XsdBytes)"]
            CalendarKernel["lib/src/calendar_kernel.dart (Proleptic Gregorian & Timezone Helpers)"]
            FloatKernel["lib/src/float_kernel.dart (Binary32 floatPtRound & Scientific Formatter)"]
            Diagnostics["lib/src/diagnostics.dart (Bounded & Escaped FormatException Builder)"]
            CharTable["lib/src/char_table.dart (128-Byte ASCII Flags & XML 1.1 Char/Name Ranges)"]

            Barrel --> Registry
            Barrel --> Datatype
            Barrel --> ValueKey
            Barrel --> Ordering
            Barrel --> Values
            Registry --> Codecs
            Registry --> Datatype
            Registry --> ValueKey
            Registry --> Values
            Codecs --> Datatype
            Codecs --> ValueKey
            Codecs --> Values
            Codecs --> FloatKernel
            Codecs --> CharTable
            Codecs --> Diagnostics
            Datatype --> ValueKey
            Datatype --> Values
            Values --> Ordering
            Values --> FloatKernel
            Values --> CalendarKernel
            Values --> CharTable
            Values --> Diagnostics
            Ordering --> CalendarKernel
            CalendarKernel --> CharTable
            FloatKernel --> Diagnostics
            Diagnostics --> CharTable
        end
        PkgIri["packages/iri (Sibling Leaf Package — No Dependency Edge)"]
        FutureRdf["Downstream Workspace Packages (package:rdf_dart, package:jsonld, package:shacl)"]
        FutureRdf --> Barrel
        FutureRdf --> PkgIri
    end
```

### 2. Core Datatype, `Codec`, Registry, and `XsdValueKey` Public API

[xsd.dart](../../packages/xsd/lib/xsd.dart) exports via explicit `show` clauses only `XsdPrimitiveSpace`, `XsdValueKey`, `XsdOrdering` (`1.2.0`, [ordering.dart](../../packages/xsd/lib/src/ordering.dart)), `XsdDatatype`, the closed 39-datatype catalog (`XsdDatatypes` and `XsdIris`—leaving the identifier `Xsd` free for `IriTerm` vocabulary constants in `package:rdf_dart`), and the 11 custom value classes. All 39 Dart static member identifiers use `lowerCamelCase` (`nmToken`, `name`, `ncName`, `anyUri`, matching `constant_identifier_names` and `non_constant_identifier_names` under `--fatal-infos`), while `.localName`, `.iri`, and `XsdDatatypes.byLocalName(...)` preserve exact XSD 1.1 capitalization (`'NMTOKEN'`, `'Name'`, `'NCName'`, `'anyURI'`).

```dart
enum XsdPrimitiveSpace {
  string,
  boolean,
  decimal,
  float,
  double,
  duration,
  dateTime,
  time,
  date,
  gYearMonth,
  gYear,
  gMonthDay,
  gDay,
  gMonth,
  hexBinary,
  base64Binary,
  anyUri,
}

final class XsdValueKey {
  final XsdPrimitiveSpace primitiveSpace;

  @override
  bool operator ==(Object other);
  @override
  int get hashCode;
  @override
  String toString();
}

abstract base class XsdDatatype<T extends Object> extends Codec<T, String> {
  const XsdDatatype({
    required this.iri,
    required this.localName,
    required this.primitiveSpace,
    this.baseDatatype,
  });

  final String iri;
  final String localName;
  final XsdPrimitiveSpace primitiveSpace;
  final XsdDatatype<Object>? baseDatatype;
  XsdDatatype<Object> get primitiveDatatype;

  bool isDerivedFrom(XsdDatatype<Object> other);
  bool isValueSpaceSubsetOf(XsdDatatype<Object> other);
  bool isValueSpaceDisjointWith(XsdDatatype<Object> other);
  bool isValidValue(Object? value);
  bool containsValueKey(XsdValueKey key);

  bool isValidLexical(String input, [int start = 0, int? end]);
  T? tryDecode(String input, [int start = 0, int? end]);
  String? tryCanonicalize(String input, [int start = 0, int? end]);
  XsdValueKey? tryDecodeValueKey(String input, [int start = 0, int? end]);

  @override
  T decode(String encoded, [int start = 0, int? end]);
  @override
  String encode(T input);

  XsdValueKey valueKey(T value);
}

abstract final class XsdIris {
  static const String namespace = 'http://www.w3.org/2001/XMLSchema#';
  static const String string = '${namespace}string';
  static const String normalizedString = '${namespace}normalizedString';
  static const String token = '${namespace}token';
  static const String language = '${namespace}language';
  static const String nmToken = '${namespace}NMTOKEN';
  static const String name = '${namespace}Name';
  static const String ncName = '${namespace}NCName';
  static const String anyUri = '${namespace}anyURI';
  // Mirrors all 39 lowerCamelCase static member names declared on XsdDatatypes below.
}

abstract final class XsdDatatypes {
  static final XsdDatatype<String> string;
  static final XsdDatatype<String> normalizedString;
  static final XsdDatatype<String> token;
  static final XsdDatatype<String> language;
  static final XsdDatatype<String> nmToken;
  static final XsdDatatype<String> name;
  static final XsdDatatype<String> ncName;
  static final XsdDatatype<String> anyUri;
  static final XsdDatatype<bool> boolean;
  static final XsdDatatype<XsdDecimal> decimal;
  static final XsdDatatype<BigInt> integer;
  static final XsdDatatype<BigInt> long;
  static final XsdDatatype<core.int> int;
  static final XsdDatatype<core.int> short;
  static final XsdDatatype<core.int> byte;
  static final XsdDatatype<BigInt> nonNegativeInteger;
  static final XsdDatatype<BigInt> unsignedLong;
  static final XsdDatatype<core.int> unsignedInt;
  static final XsdDatatype<core.int> unsignedShort;
  static final XsdDatatype<core.int> unsignedByte;
  static final XsdDatatype<BigInt> positiveInteger;
  static final XsdDatatype<BigInt> nonPositiveInteger;
  static final XsdDatatype<BigInt> negativeInteger;
  static final XsdDatatype<core.double> double;
  static final XsdDatatype<core.double> float;
  static final XsdDatatype<XsdDateTime> dateTime;
  static final XsdDatatype<XsdDateTime> dateTimeStamp;
  static final XsdDatatype<XsdDate> date;
  static final XsdDatatype<XsdTime> time;
  static final XsdDatatype<XsdGYear> gYear;
  static final XsdDatatype<XsdGYearMonth> gYearMonth;
  static final XsdDatatype<XsdGMonth> gMonth;
  static final XsdDatatype<XsdGMonthDay> gMonthDay;
  static final XsdDatatype<XsdGDay> gDay;
  static final XsdDatatype<XsdDuration> duration;
  static final XsdDatatype<XsdDuration> yearMonthDuration;
  static final XsdDatatype<XsdDuration> dayTimeDuration;
  static final XsdDatatype<XsdBytes> hexBinary;
  static final XsdDatatype<XsdBytes> base64Binary;

  /// Unmodifiable 39-element catalog of all RDF-compatible XSD 1.1 datatypes.
  static List<XsdDatatype<Object>> get values;

  static XsdDatatype<Object>? byIri(String iri, [core.int start = 0, core.int? end]);
  static XsdDatatype<Object>? byLocalName(String localName, [core.int start = 0, core.int? end]);
}
```

Key behavioral contracts on `XsdDatatype<T>` and `XsdValueKey`:

*   **Slice-Bound Validation & Zero-Allocation Negative Paths:** Every method accepting `[int start = 0, int? end]` (including `byIri` and `byLocalName`) validates bounds upfront via `RangeError.checkValidRange(start, end, input.length)`. When `isValidLexical`, `tryDecode`, `tryCanonicalize`, or `tryDecodeValueKey` rejects an ill-typed literal slice, it returns `false` or `null` with zero exception, substring, or `BigInt` heap allocations.
*   **Derivation Hierarchy Getters:** `baseDatatype` returns `null` on the 17 primitive datatypes and the immediate XSD 1.1 base datatype on the 22 derived datatypes. `primitiveDatatype` returns `this` when `baseDatatype == null` and otherwise walks `baseDatatype` to the root primitive ancestor. `isDerivedFrom(other)` performs a **reflexive** transitive walk over `baseDatatype` (`dt.isDerivedFrom(dt) == true`, matching XSD 1.1 Section 3.16.6.3 and `isValueSpaceSubsetOf`).
*   **Checked `Codec<T, String>` & Host-Value Quantization:** `decode` enforces post-facet XSD 1.1 lexical-space membership without whitespace trimming. Both `encode(T input)` and `valueKey(T value)` validate `isValidValue(input)` and throw a `FormatException` when a wider Dart host value violates subtype facets (e.g., `XsdDatatypes.byte.encode(300)`, `XsdDatatypes.unsignedLong.valueKey(BigInt.from(-1))`, `XsdDatatypes.string.encode('\u0000')`, `XsdDatatypes.token.encode('  a  ')`, `XsdDatatypes.dateTimeStamp.encode(unzonedDateTime)`, or `XsdDatatypes.yearMonthDuration.encode(XsdDuration.parse('PT1S'))`). On the 6 `int`-backed codecs (`int`, `short`, `byte`, `unsignedInt`, `unsignedShort`, `unsignedByte`), JS `-0` is normalized (`v == 0 ? 0 : v`) in `decode`, `encode`, and `valueKey`. On `XsdDatatypes.float` (`XsdDatatype<double>`), `float32Max` is `3.4028234663852886e38` (`(2 - 2^-23) * 2^127`): `isValidValue` accepts `NaN`, `±Infinity`, and finite `double` values with `|v| <= float32Max` whose IEEE-754 binary32 ties-to-even rounding via 4-byte `ByteData` (`setFloat32`/`getFloat32`) remains finite, and both `float.encode` and `float.valueKey` quantize finite `double` inputs through `ByteData` (preserving `-0.0`) so `float.valueKey(0.1) == float.tryDecodeValueKey('0.1')`. Chunked `Converter.startChunkedConversion` throws `UnsupportedError`.
*   **Covariance-Safe `XsdValueKey` Projection:** Because `XsdDatatype<int>` widens covariantly to `XsdDatatype<Object>` in dynamic registries, cross-datatype D-entailment projects literals to `XsdValueKey` (`(primitiveSpace, normalizedPayload)`):
    *   All 14 `decimal`-space types normalize into `XsdPrimitiveSpace.decimal` with a canonical `XsdDecimal` payload (`scale == 0` on whole numbers), so `int(10)`, `BigInt.from(10)`, and `XsdDecimal.parse('10.00')` produce `==`-equal `XsdValueKey`s across `vm`, `dart2js`, and `dart2wasm` without colliding with `XsdPrimitiveSpace.double` (`10.0E0`).
    *   `float` and `double` carry distinct `XsdPrimitiveSpace.float` and `XsdPrimitiveSpace.double` tags, distinguish `-0.0` from `+0.0` via `v == 0.0 && v.isNegative`, and map all `NaN` bit patterns (`v.isNaN`) to a single canonical `NaN` sentinel.
    *   `hexBinary` and `base64Binary` carry distinct tags over `XsdBytes`, and `string` and `anyUri` carry distinct tags over `String`, preserving XSD 1.1 Section 2.2.1 primitive disjointness. Within every runtime, `a == b` implies `a.hashCode == b.hashCode` via `Object.hash`.

### 3. Complete 39-Datatype Mapping, Lexical, Canonical, and RDFS Set-Relation Catalog

All 39 RDF-compatible XSD 1.1 built-in datatypes ([RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html#L3383-L3443)) are mapped below (`XsdDatatypes` / `XsdIris` identifier in parentheses where `lowerCamelCase` differs from XSD `localName`).

| XSD `localName` | Primitive Space | Base Datatype | Dart Type `T` | Lexical & Value-Domain Constraints | XSD 1.1 Canonical Form |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `string` | `string` | — | `String` | XML 1.1 `Char*` (rejects `U+0000`, lone surrogates, `U+FFFE..U+FFFF`) | Verbatim `String` |
| `normalizedString` | `string` | `string` | `String` | XML 1.1 `Char*` excluding `#x9`, `#xA`, `#xD` | Verbatim `String` |
| `token` | `string` | `normalizedString` | `String` | `normalizedString` with no leading/trailing `#x20` and no `#x20#x20` | Verbatim `String` |
| `language` | `string` | `token` | `String` | `[a-zA-Z]{1,8}(-[a-zA-Z0-9]{1,8})*` (case-sensitive value space) | Case-preserved `String` |
| `NMTOKEN` (`nmToken`) | `string` | `token` | `String` | XML 1.1 `NameChar+` | Verbatim `String` |
| `Name` (`name`) | `string` | `token` | `String` | XML 1.1 `NameStartChar NameChar*` | Verbatim `String` |
| `NCName` (`ncName`) | `string` | `Name` | `String` | XML 1.1 `Name` excluding `':'` | Verbatim `String` |
| `anyURI` (`anyUri`) | `anyUri` | — | `String` | XML 1.1 `Char*` (disjoint from `string`) | Verbatim `String` |
| `boolean` | `boolean` | — | `bool` | `"true"`, `"false"`, `"1"`, `"0"` | `"true"` or `"false"` |
| `decimal` | `decimal` | — | `XsdDecimal` | `[+-]?(\d+(\.\d*)?\|\.\d+)` (no `E`/`e`; `<= 4,096` sig. digits & scale) | Minimal digits; no `+`; whole values omit `.0` (`"25"`, `"0"`, `"0.5"`) |
| `integer` | `decimal` | `decimal` | `BigInt` | `[+-]?\d+` (`<= 4,096` significant digits after leading `'0'` strip) | Minimal digits; no `+` or leading zeros (`"0"` for `-0`) |
| `long` | `decimal` | `integer` | `BigInt` | Integer in `-2^63 .. 2^63 - 1` | Same as `integer` |
| `int` | `decimal` | `long` | `int` | Integer in `-2^31 .. 2^31 - 1` | Same as `integer` |
| `short` | `decimal` | `int` | `int` | Integer in `-32768 .. 32767` | Same as `integer` |
| `byte` | `decimal` | `short` | `int` | Integer in `-128 .. 127` | Same as `integer` |
| `nonNegativeInteger` | `decimal` | `integer` | `BigInt` | Integer `>= 0` (`<= 4,096` significant digits) | Same as `integer` |
| `unsignedLong` | `decimal` | `nonNegativeInteger` | `BigInt` | Integer in `0 .. 2^64 - 1` | Same as `integer` |
| `unsignedInt` | `decimal` | `unsignedLong` | `int` | Integer in `0 .. 2^32 - 1` | Same as `integer` |
| `unsignedShort` | `decimal` | `unsignedInt` | `int` | Integer in `0 .. 65535` | Same as `integer` |
| `unsignedByte` | `decimal` | `unsignedShort` | `int` | Integer in `0 .. 255` | Same as `integer` |
| `positiveInteger` | `decimal` | `nonNegativeInteger` | `BigInt` | Integer `>= 1` (`<= 4,096` significant digits) | Same as `integer` |
| `nonPositiveInteger` | `decimal` | `integer` | `BigInt` | Integer `<= 0` (`<= 4,096` significant digits) | Same as `integer` |
| `negativeInteger` | `decimal` | `nonPositiveInteger` | `BigInt` | Integer `<= -1` (`<= 4,096` significant digits) | Same as `integer` |
| `double` | `double` | — | `double` | IEEE-754 binary64 decimal/scientific or `"INF"`, `"+INF"`, `"-INF"`, `"NaN"` | Shortest 53-bit `-?[1-9]\.\d+E-?\d+`, `"0.0E0"`, `"-0.0E0"`, `"INF"`, `"-INF"`, `"NaN"` |
| `float` | `float` | — | `double` | IEEE-754 binary32 single-rounded (`floatPtRound`) or `"INF"`, `"+INF"`, `"-INF"`, `"NaN"` | Shortest 24-bit `-?[1-9]\.\d+E-?\d+`, `"0.0E0"`, `"-0.0E0"`, `"INF"`, `"-INF"`, `"NaN"` |
| `dateTime` | `dateTime` | — | `XsdDateTime` | `(-?\d{4,})-MM-DDThh:mm:ss(.s+)?(Z\|[+-]hh:mm)?` (no `'+'` year; `24:00:00` valid) | `24:00:00` rolled to next day `00:00:00`; `±00:00` -> `Z`; fractional `0`s stripped |
| `dateTimeStamp` | `dateTime` | `dateTime` | `XsdDateTime` | `dateTime` with required `timezoneFrag` (`timezoneOffsetMinutes != null`) | Same as `dateTime` |
| `date` | `date` | — | `XsdDate` | `(-?\d{4,})-MM-DD(Z\|[+-]hh:mm)?` (no `'+'` year; `year` in `±(2^53 - 1)`) | `±00:00` -> `Z`; non-zero offset preserved |
| `time` | `time` | — | `XsdTime` | `hh:mm:ss(.s+)?(Z\|[+-]hh:mm)?` (`24:00:00` wraps to `00:00:00`) | `00:00:00` wrap; `±00:00` -> `Z`; trailing fractional `0`s stripped |
| `gYear` | `gYear` | — | `XsdGYear` | `(-?\d{4,})(Z\|[+-]hh:mm)?` (no `'+'` year; `year` in `±(2^53 - 1)`) | `±00:00` -> `Z` |
| `gYearMonth` | `gYearMonth` | — | `XsdGYearMonth` | `(-?\d{4,})-MM(Z\|[+-]hh:mm)?` (no `'+'` year; `year` in `±(2^53 - 1)`) | `±00:00` -> `Z` |
| `gMonth` | `gMonth` | — | `XsdGMonth` | `--MM(Z\|[+-]hh:mm)?` | `±00:00` -> `Z` |
| `gMonthDay` | `gMonthDay` | — | `XsdGMonthDay` | `--MM-DD(Z\|[+-]hh:mm)?` (`--02-29` valid) | `±00:00` -> `Z` |
| `gDay` | `gDay` | — | `XsdGDay` | `---DD(Z\|[+-]hh:mm)?` | `±00:00` -> `Z` |
| `duration` | `duration` | — | `XsdDuration` | `-?P(\d+Y)?(\d+M)?(\d+D)?(T(\d+H)?(\d+M)?(\d+(\.\d+)?S)?)?` (`>= 1` unit; non-empty `T`; no `'+'`) | Carry `1Y=12M`, `1D=86400S`, `1H=3600S`, `1M=60S` (days not carried to months); `"PT0S"` for `±0` |
| `yearMonthDuration` | `duration` | `duration` | `XsdDuration` | Lexical `duration` matching `[^DT]*` (`Y`/`M` only; value `seconds == 0`) | `"P[nY][nM]"`, or `"P0M"` for `±0` |
| `dayTimeDuration` | `duration` | `duration` | `XsdDuration` | Lexical `duration` matching `[^YM]*(T.*)?` (`D`/`H`/`M`/`S` only; value `months == 0`) | `"P[nD][T[nH][nM][n(.s+)S]]"`, or `"PT0S"` for `±0` |
| `hexBinary` | `hexBinary` | — | `XsdBytes` | Even count of `[0-9a-fA-F]` | Uppercase `[0-9A-F]*` |
| `base64Binary` | `base64Binary` | — | `XsdBytes` | XSD 1.1 `Base64Binary` (`#x20?` after chars/first `=`; `B16`/`B04` zero-pad bits) | Contiguous RFC 4648 Base64 without spaces |

Set-theoretic RDFS relation rules (`isValueSpaceSubsetOf` and `isValueSpaceDisjointWith`):

1.  **Cross-Primitive Disjointness:** Whenever `a.primitiveSpace != b.primitiveSpace`, `a.isValueSpaceDisjointWith(b)` is `true` and `a.isValueSpaceSubsetOf(b)` is `false`.
2.  **`decimal` Family:** `a.isValueSpaceSubsetOf(decimal)` is `true` for all 14 types; `decimal.isValueSpaceSubsetOf(b)` is `false` for all 13 integer types; no type in the `decimal` family is disjoint with `decimal`. Between any two of the 13 integer types, subset and disjointness are computed from private `[minInclusive, maxInclusive]` integer bounds (where `null` denotes `-∞` or `+∞`): `A ⊆ B` iff `minA >= minB && maxA <= maxB` (`unsignedByte [0, 255] ⊆ short [-32768, 32767]`), and `A ∩ B = ∅` iff `maxA < minB || maxB < minA` (`positiveInteger [1, +∞)` is disjoint from `nonPositiveInteger (-∞, 0]`, whereas `nonNegativeInteger [0, +∞)` and `nonPositiveInteger (-∞, 0]` are **not** disjoint because they intersect at `{0}`).
3.  **`string` Family:** Strict inclusion chain `language ⊂ ncName ⊂ name ⊂ nmToken ⊂ token ⊂ normalizedString ⊂ string`. Every pair in the `string` family is **non-disjoint** because ASCII alphabetic tokens like `"en"` inhabit all seven value spaces.
4.  **`duration` Family:** `yearMonthDuration ⊂ duration` and `dayTimeDuration ⊂ duration`, while `yearMonthDuration` and `dayTimeDuration` are **not** disjoint because both contain zero duration (`months == 0` and `seconds.isZero`, so `"P0M"^^xsd:yearMonthDuration` and `"PT0S"^^xsd:dayTimeDuration` share the same `XsdValueKey`).
5.  **`dateTime` Family:** `dateTimeStamp ⊂ dateTime`, and they are **not** disjoint.

### 4. Custom Immutable Value Classes and Guarded SDK Interop

All 11 custom value classes are `final` and immutable, format their canonical XSD 1.1 lexical string in `toString()`, evaluate `a == b` identically across `vm`, `dart2js`, and `dart2wasm`, and uphold `a == b => a.hashCode == b.hashCode` within every runtime. Programmatic constructors validate field/precision invariants and throw `RangeError` or `ArgumentError` on invalid arguments, whereas `parse` (exposed alongside non-throwing `tryParse` on the 10 single-grammar decimal, duration, and calendar classes) throws `FormatException`.

```dart
enum XsdOrdering {
  less,
  equal,
  greater,
  indeterminate;

  bool get isLess;
  bool get isLessOrEqual;
  bool get isEqual;
  bool get isGreater;
  bool get isGreaterOrEqual;
  bool get isDeterminate;
  bool get isIndeterminate;
}

final class XsdDecimal implements Comparable<XsdDecimal> {
  static const int maxSignificantDigits = 4096;
  static const int maxScale = 4096;
  static final XsdDecimal zero = XsdDecimal.fromInt(0);

  factory XsdDecimal.fromUnscaled(BigInt unscaledValue, int scale);
  factory XsdDecimal.fromInt(int value);
  factory XsdDecimal.fromBigInt(BigInt value);
  static XsdDecimal parse(String input, [int start = 0, int? end]);
  static XsdDecimal? tryParse(String input, [int start = 0, int? end]);

  BigInt get unscaledValue;
  int get scale;
  bool get isZero;
  bool get isNegative;
  bool get isInteger;

  XsdDecimal operator -();
  XsdDecimal abs();
  bool operator <(XsdDecimal other);
  bool operator <=(XsdDecimal other);
  bool operator >(XsdDecimal other);
  bool operator >=(XsdDecimal other);
  @override
  int compareTo(XsdDecimal other);

  BigInt? toBigIntIfExact();
  int? toIntIfExact();
  double toDouble();
  double toFloat32(); // Added in 1.2.0
}

final class XsdDuration {
  static const int maxSafeMonths = 9007199254740991; // 2^53 - 1
  static final XsdDuration zero = XsdDuration();

  factory XsdDuration({int months = 0, XsdDecimal? seconds});
  factory XsdDuration.fromDartDuration(Duration duration);
  static XsdDuration parse(String input, [int start = 0, int? end]);
  static XsdDuration? tryParse(String input, [int start = 0, int? end]);

  int get months;
  XsdDecimal get seconds;
  bool get isZero;
  bool get isNegative;
  bool get isYearMonthOnly;
  bool get isDayTimeOnly;

  XsdOrdering partialCompareTo(XsdDuration other); // Added in 1.2.0
  Duration? tryToDartDuration();
  Duration toDartDuration();
}

final class XsdDateTime {
  static const int maxSafeYear = 9007199254740991; // 2^53 - 1

  factory XsdDateTime(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
    XsdDecimal? second,
    int? timezoneOffsetMinutes,
  ]);
  factory XsdDateTime.fromDateTime(DateTime dateTime);
  static XsdDateTime parse(String input, [int start = 0, int? end]);
  static XsdDateTime? tryParse(String input, [int start = 0, int? end]);

  int get year;
  int get month;
  int get day;
  int get hour;
  int get minute;
  XsdDecimal get second;
  int? get timezoneOffsetMinutes;

  XsdOrdering compareTimelineTo(XsdDateTime other); // Added in 1.2.0
  DateTime? tryToUtcDateTime();
  DateTime toUtcDateTime();
}

final class XsdDate {
  factory XsdDate(int year, int month, int day, {int? timezoneOffsetMinutes});
  static XsdDate parse(String input, [int start = 0, int? end]);
  static XsdDate? tryParse(String input, [int start = 0, int? end]);
  int get year;
  int get month;
  int get day;
  int? get timezoneOffsetMinutes;
  XsdOrdering compareTimelineTo(XsdDate other); // Added in 1.2.0
}

final class XsdTime {
  factory XsdTime(int hour, int minute, [XsdDecimal? second, int? timezoneOffsetMinutes]);
  static XsdTime parse(String input, [int start = 0, int? end]);
  static XsdTime? tryParse(String input, [int start = 0, int? end]);
  int get hour;
  int get minute;
  XsdDecimal get second;
  int? get timezoneOffsetMinutes;
  XsdOrdering compareTimelineTo(XsdTime other); // Added in 1.2.0
}

final class XsdGYear {
  factory XsdGYear(int year, {int? timezoneOffsetMinutes});
  static XsdGYear parse(String input, [int start = 0, int? end]);
  static XsdGYear? tryParse(String input, [int start = 0, int? end]);
  int get year;
  int? get timezoneOffsetMinutes;
  XsdOrdering compareTimelineTo(XsdGYear other); // Added in 1.2.0
}

final class XsdGYearMonth {
  factory XsdGYearMonth(int year, int month, {int? timezoneOffsetMinutes});
  static XsdGYearMonth parse(String input, [int start = 0, int? end]);
  static XsdGYearMonth? tryParse(String input, [int start = 0, int? end]);
  int get year;
  int get month;
  int? get timezoneOffsetMinutes;
  XsdOrdering compareTimelineTo(XsdGYearMonth other); // Added in 1.2.0
}

final class XsdGMonth {
  factory XsdGMonth(int month, {int? timezoneOffsetMinutes});
  static XsdGMonth parse(String input, [int start = 0, int? end]);
  static XsdGMonth? tryParse(String input, [int start = 0, int? end]);
  int get month;
  int? get timezoneOffsetMinutes;
  XsdOrdering compareTimelineTo(XsdGMonth other); // Added in 1.2.0
}

final class XsdGMonthDay {
  factory XsdGMonthDay(int month, int day, {int? timezoneOffsetMinutes});
  static XsdGMonthDay parse(String input, [int start = 0, int? end]);
  static XsdGMonthDay? tryParse(String input, [int start = 0, int? end]);
  int get month;
  int get day;
  int? get timezoneOffsetMinutes;
  XsdOrdering compareTimelineTo(XsdGMonthDay other); // Added in 1.2.0
}

final class XsdGDay {
  factory XsdGDay(int day, {int? timezoneOffsetMinutes});
  static XsdGDay parse(String input, [int start = 0, int? end]);
  static XsdGDay? tryParse(String input, [int start = 0, int? end]);
  int get day;
  int? get timezoneOffsetMinutes;
  XsdOrdering compareTimelineTo(XsdGDay other); // Added in 1.2.0
}

final class XsdBytes {
  static final XsdBytes empty = XsdBytes.fromBytes(const <int>[]);

  factory XsdBytes.fromBytes(List<int> bytes);
  Uint8List get bytes;
  int get length;
  int operator [](int index);
}
```

Key value-class invariants and SDK conversion rules:

*   **`XsdDecimal`:** Normalizes `unscaledValue * 10^(-scale)` so zero is `(BigInt.zero, 0)` and non-zero values with `scale > 0` strip trailing factors of 10. Negative `scale` in `fromUnscaled` multiplies `unscaledValue` by `10^(-scale)` and sets `scale = 0`; `fromUnscaled` and `fromBigInt` throw `RangeError` if `|scale| > 4096` or if the normalized value exceeds `4,096` base-10 digits. `toIntIfExact()` returns `int` when `scale == 0` and `unscaledValue` fits the active runtime's exact `int` range (`±(2^53 - 1)` when `identical(1, 1.0)` on `dart2js`; signed 64-bit `isValidInt` on `vm`/`dart2wasm`), returning `null` otherwise. `toDouble()` delegates `toString()` to `dart:core` `double.parse` for single-step IEEE-754 binary64 rounding, and `1.2.0` `toFloat32()` delegates `toString()` to [float_kernel.dart](../../packages/xsd/lib/src/float_kernel.dart) for single-step 24-bit IEEE-754 binary32 ties-to-even rounding ([shacl.md](./shacl.md)).
*   **`XsdDuration`:** Enforces `|months| <= 2^53 - 1` (`RangeError` otherwise, normalizing JS `-0` to `0`) and XSD 1.1 sign consistency (`ArgumentError` if `months` and `seconds` have opposite non-zero signs; zero normalizes to `(0, XsdDecimal.zero)`). `1.2.0` `partialCompareTo` implements W3C XSD 1.1 Part 2 §3.3.6.1 4-baseline partial ordering via [ordering.dart](../../packages/xsd/lib/src/ordering.dart). `tryToDartDuration()` / `toDartDuration()` return `null` / throw `UnsupportedError` when `months != 0`, when `seconds.scale > 6`, or when total microseconds exceed `±(2^53 - 1)` on `dart2js` (`identical(1, 1.0)`) or `-(2^63 - 1) .. +(2^63 - 1)` on `vm`/`dart2wasm`.
*   **Calendar Classes (`XsdDateTime`, `XsdDate`, `XsdTime`, `XsdG*`):** Enforce proleptic Gregorian invariants via [calendar_kernel.dart](../../packages/xsd/lib/src/calendar_kernel.dart): `year` in `-(2^53 - 1) .. +(2^53 - 1)` (year `0` = 1 BCE leap year; lexical `"-0000"`, leading `'+'`, and leading zeros on `> 4`-digit years rejected), `month` in `1..12`, `day` in `1..daysInMonth(year, month)` (`XsdGMonthDay` validates against leap year `1972` so `--02-29` is valid), `hour` in `0..23` (plus `24` solely when `minute == 0 && second.isZero`, rolling forward to `00:00:00` of the next day on `XsdDateTime`—rejecting rollover past `+maxSafeYear`—and wrapping to `00:00:00` on `XsdTime`), `minute` in `0..59`, `second` in `[0, 60)` (`<= 4,096` fractional scale, rejecting leap second `60`), and `timezoneOffsetMinutes` in `-840..840` (lexical `timezoneFrag` restricted to `Z | [+-]((0[0-9]|1[0-3]):[0-5][0-9] | 14:00)`, normalizing `±00:00` to `0`). `operator ==` and `hashCode` implement XSD 1.1 7-property value identity (`a == b` iff `a.toString() == b.toString()`), while `1.2.0` `compareTimelineTo` implements W3C XSD 1.1 Part 2 §3.3.7.1 `±14:00` timeline ordering via [ordering.dart](../../packages/xsd/lib/src/ordering.dart) without implementing `Comparable`. `XsdDateTime.tryToUtcDateTime()` / `toUtcDateTime()` require `timezoneOffsetMinutes != null`, `second.scale <= (identical(1, 1.0) ? 3 : 6)`, and UTC epoch milliseconds within `±8,640,000,000,000,000` (returning `null` / throwing `UnsupportedError` otherwise). `XsdDateTime.fromDateTime(DateTime dt)` preserves `0` when `dt.isUtc` and encodes `dt.timeZoneOffset.inMinutes` when local—throwing `UnsupportedError` if a historical local `DateTime` has sub-minute offset seconds (`dt.timeZoneOffset.inSeconds % 60 != 0`) or `|inMinutes| > 840`.
*   **`XsdBytes`:** `fromBytes(List<int>)` validates each element in `0..255` (`RangeError.checkValueInInterval`) and defensively copies into a private `Uint8List`. `bytes` returns `_bytes.asUnmodifiableView()`. `hashCode` caches a JS 53-bit-safe rolling byte hash (`h = ((h * 31) + byte) & 0x1fffffff`). `toString()` formats uppercase hexadecimal via [char_table.dart](../../packages/xsd/lib/src/char_table.dart) without importing [registry.dart](../../packages/xsd/lib/src/registry.dart); `XsdBytes` intentionally omits `parse`/`tryParse` because it backs both `hexBinary` and `base64Binary`.

### 5. Single-Pass Validation, IEEE-754 Rounding/Formatting, DoS Ceilings, and Safe Diagnostics

1.  **Zero-Lookup-Table XML 1.1 Character & Token Classification ([char_table.dart](../../packages/xsd/lib/src/char_table.dart)):**
    *   Uses a `Uint8List(128)` ASCII bitflag table plus optional 128-byte Base64 sextet table (`<= 512 bytes` total static data; `0 KB` of bundled Unicode Character Database lookup tables).
    *   Enforces XML 1.1 Second Edition `[2] Char ::= [#x1-#xD7FF] | [#xE000-#xFFFD] | [#x10000-#x10FFFF]` per [RDF 1.2 Semantics.html](../../specs/RDF%201.2%20Semantics.html#L2229-L2232) (decoding valid UTF-16 surrogate pairs inside `[start, end)`, rejecting `U+0000`, lone surrogates, and `U+FFFE..U+FFFF`, while permitting C0/C1 controls `#x1..#x1F` and `#x7F..#x9F`).
    *   Enforces XML 1.1 Second Edition `[4] NameStartChar` (`':'` `0x3A`, `'_'` `0x5F`, plus the 14 intervals `A-Z`, `a-z`, `0xC0..0xD6`, `0xD8..0xF6`, `0xF8..0x2FF`, `0x370..0x37D`, `0x37F..0x1FFF`, `0x200C..0x200D`, `0x2070..0x218F`, `0x2C00..0x2FEF`, `0x3001..0xD7FF`, `0xF900..0xFDCF`, `0xFDF0..0xFFFD`, `0x10000..0xEFFFF`) and `[4a] NameChar` (`NameStartChar` plus `'-'`, `'.'`, `'0'..'9'`, `0xB7`, `0x0300..0x036F`, `0x203F..0x2040`), excluding `':'` for `NCName`.
2.  **IEEE-754 Floating-Point Rounding and Parameterized Scientific Formatting ([float_kernel.dart](../../packages/xsd/lib/src/float_kernel.dart)):**
    *   Validates XSD 1.1 lexical syntax (`[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?` or `"INF"`, `"+INF"`, `"-INF"`, `"NaN"`), rejecting Dart's `"Infinity"`, `"+NaN"`, `"-NaN"`, hex floats, and whitespace.
    *   Short-circuits all-zero mantissas (`"0e9999999999999999999999"` -> `+0.0`, `"-0e999999"` -> `-0.0`) before exponent clamping, accumulates `[eE][+-]?\d+` with saturation (`±(sliceLength + 2048)`) to prevent 64-bit `int` wraparound, and computes normalized scientific `[1, 10)` exponent `exp10` (`d.ddd * 10^exp10`).
    *   Clamps extreme normalized exponents with strict inequalities (`exp10 > 309` -> `±Infinity`, `exp10 < -325` -> `±0.0` for binary64; `exp10 > 39` -> `±Infinity`, `exp10 < -46` -> `±0.0` for binary32, preserving `-0.0` on negative underflow).
    *   Delegates validated `xsd:double` slices (folding excess mantissa digits beyond `768` into a sticky non-zero digit when needed) to `dart:core` `double.parse`, which performs native IEEE-754 binary64 `roundTiesToEven` across `vm`, `dart2js`, and `dart2wasm`. Computes `xsd:float` string slices (`150`-digit sticky-bit folding) directly to a 24-bit IEEE-754 binary32 significand and 8-bit exponent in a single ties-to-even rounding step (widened into Dart `double` via `ByteData`), avoiding `double.parse` -> `Float32List` double-rounding on binary32 midpoints.
    *   Formats `xsd:float` (`p = 24, emin = -126`) and `xsd:double` (`p = 53, emin = -1022`) through one precision-parameterized shortest-round-trip scientific formatter (`-?[1-9]\.[0-9]+E-?[0-9]+`, `"0.0E0"`, `"-0.0E0"`, `"INF"`, `"-INF"`, `"NaN"`), breaking ties between equal-length decimal candidates toward the exact binary value and then to an even final digit.
3.  **Zero-Allocation Validation & Exact-Buffer `hexBinary` and `base64Binary` Codecs:**
    *   `hexBinary` validates even-length ASCII hex pairs in a single zero-allocation pass on `isValidLexical` (allocating an exact-sized `Uint8List` on `decode` / `tryDecode`) and emits uppercase hex.
    *   `base64Binary` implements XSD 1.1 Section 3.3.16's `Base64Binary` BNF: validates and counts decoded bytes in a first pass (so `isValidLexical` and invalid `decode` / `tryDecode` inputs allocate zero buffers) before writing into an exact-sized `Uint8List` on `decode` / `tryDecode`. Accepts empty input `""`, allows at most one `#x20` after any Base64 character or first `=` pad character—including before `=` and between `=` and `=` (`"AQ = ="` valid; `#x9`, `#xA`, `#xD`, leading `#x20`, trailing `#x20`, and `#x20#x20` invalid)—and enforces zero unused trailing bits (`B16` `[AEIMQUYcgkosw048]` before `=`, `B04` `[AQgw]` before `=` `#x20?` `=`). Encoding delegates directly to `dart:convert`'s `base64.encode`.
4.  **Bounded and Escaped `FormatException` Diagnostics ([diagnostics.dart](../../packages/xsd/lib/src/diagnostics.dart)):**
    *   All throwing `parse`, `decode`, `encode`, and `valueKey` paths throw `FormatException(formattedMessage, null, failureOffset)` with `source == null` (preventing retention of multi-megabyte RDF document buffers). String lexical/domain failures report the exact UTF-16 code-unit `offset` in the caller's `input` buffer, while non-`String` host-value domain failures (`encode(T)` / `valueKey(T)`) pass `offset: null`. Messages name the target `xsd:<localName>` datatype, clamp string excerpts to `<= 120` code units within `[start, end)` without splitting surrogate pairs, and escape ASCII/C1 controls, lone surrogates, noncharacters (`U+FDD0..U+FDEF`, `U+xFFFE..U+xFFFF`), and all **12** Unicode `Bidi_Control` code points (`U+061C`, `U+200E..U+200F`, `U+202A..U+202E`, `U+2066..U+2069`) as `\uXXXX` / `\u{XXXXXX}`.

## Alternatives Considered

### Alternative 1: 39 Nominal Wrapper or `extension type` Classes (`XsdByte`, `XsdToken`, etc.)

*   **Pros**: `extension type` wrappers are erased at compile time and add zero runtime wrapper allocation; 39 nominal wrapper classes preserve originating XSD datatype identity on every decoded object at runtime.
*   **Cons**: Dart erases `extension type` wrappers at runtime (`XsdByte(1)` and `XsdShort(1)` both become raw `int`), losing datatype identity in dynamic collections, leaving `Uint8List` mutable with reference-identity `==`, and leaving `double` with `-0.0 == 0.0` and `NaN != NaN`. Conversely, 39 nominal wrapper classes force boxing and unwrapping boilerplate onto application models whenever `int`, `BigInt`, `bool`, or `String` already represents values without loss.
*   **Reason for Rejection**: Pairing unwrapped SDK primitives (where lossless) with `XsdDatatype<T>` codecs and `XsdValueKey` keeps application models idiomatic while preserving runtime semantic identity for RDF D-entailment.

### Alternative 2: Bare `dart:convert` `Codec<T, String>` Alone Without `XsdDatatype` Metadata or `XsdValueKey`

*   **Pros**: Minimal API surface relying solely on standard `dart:convert` interfaces.
*   **Cons**: Raw decoded Dart values cannot express cross-datatype XSD 1.1 value-space identity (`10 != BigInt.from(10)`, `(25.0 as Object) is int` on `dart2js`, `-0.0 == +0.0`, `NaN != NaN`, and shared Dart types across disjoint `string`/`anyURI`, `double`/`float`, and `hexBinary`/`base64Binary`). In addition, `Codec.decode(String)` throws exceptions on invalid inputs and lacks `[start, end)` buffer slicing, penalizing RDF parsers and entailment engines where ill-typed literals are syntactically legal.
*   **Reason for Rejection**: `XsdDatatype<T> extends Codec<T, String>` retains `dart:convert` compatibility while adding non-throwing slice APIs, `XsdValueKey` identity, and RDFS set-relation queries.

### Alternative 3: Embedding XSD Datatypes Directly Inside `package:rdf_dart`

*   **Pros**: Eliminates one workspace package and allows datatype descriptors to reference `package:iri`'s `Iri` class directly alongside `rdf:langString`, `rdf:dirLangString`, and `rdf:JSON`.
*   **Cons**: Couples 39 datatype codecs and lexical validators, IEEE-754 binary32 rounding and scientific formatting, base-10 decimal normalization, binary pad-bit scanners, and proleptic Gregorian calendar classes directly into the core RDF graph model before triples, quads, blank nodes, or triple terms exist.
*   **Reason for Rejection**: Isolating [`packages/xsd`](../../packages/xsd/) lets the XSD 1.1 specification surface be built, benchmarked, and verified independently while `package:rdf_dart` bridges `Iri` to `XsdDatatype` via `XsdDatatypes.byIri(iri.value)`.

### Alternative 4: Using Dart `int` or `package:fixnum` for 64-Bit `xsd:long` and `xsd:unsignedLong`

*   **Pros**: Signed 64-bit `xsd:long` fits in Dart `int` on Native VM and `dart2wasm` without `BigInt` allocation; `package:fixnum` provides fixed-width `Int64` across VM and JS.
*   **Cons**: Signed 64-bit Dart `int` (`-2^63 .. 2^63 - 1`) cannot represent `xsd:unsignedLong` values in `[2^63, 2^64 - 1]` on Native VM or `dart2wasm`, and on `dart2js` Dart `int` rounds integers above `2^53 - 1`, corrupting both `xsd:long` and `xsd:unsignedLong`. `package:fixnum` adds an external dependency and provides signed `Int64` only, offering no unsigned 64-bit `Uint64` type.
*   **Reason for Rejection**: `dart:core` `BigInt` handles `long`, `unsignedLong`, `integer`, and the four sign-restricted `*Integer` types without precision loss across `vm`, `dart2js` (native JS `BigInt`), and `dart2wasm` with zero dependencies.

### Alternative 5: Depending On or Vendoring `package:decimal` (`package:rational`)

*   **Pros**: Reuses an existing `pub.dev` decimal implementation with arithmetic operators already written.
*   **Cons**: `package:decimal` is built atop `package:rational`, running `BigInt.gcd` fraction reduction on operations, and `Decimal.parse` accepts exponential notation (`"1e5"`), which is illegal in XSD 1.1 `xsd:decimal`.
*   **Reason for Rejection**: XSD 1.1 defines `xsd:decimal` directly as `i * 10^(-n)` without general division; a self-contained normalized `XsdDecimal(BigInt unscaledValue, int scale)` class in `dart:core` avoids `gcd` overhead, enforces exact XSD 1.1 syntax and canonical rules, and preserves zero external dependencies.

### Alternative 6: Implementing Four-State XSD 1.1 Partial Ordering (`less`, `equal`, `greater`, `indeterminate`) in `1.0.0`

*   **Pros**: Provides built-in XSD 1.1 partial-order comparison across timezone-uncertain calendar values and month-vs.-day durations.
*   **Cons**: W3C RDF 1.1 and RDF 1.2 Semantics contain zero `<` or `>` ordering operations; implementing XSD partial ordering requires `±14:00` interval comparisons across 9 calendar types and 4-anchor-timestamp tests on `xsd:duration`, introduces a second equivalence relation (`equal`) that conflicts with XSD 1.1 value-space identity on `±0.0`, `NaN`, and timezoned `dateTime`s, and still fails to satisfy SPARQL `ORDER BY`/`FILTER` (which requires dynamic implicit timezones and float-decimal promotion).
*   **Reason for Rejection**: Deferred from `1.0.0` until a downstream SPARQL or SHACL package required ordering (subsequently delivered additively in `package:xsd` `1.2.0` via `XsdOrdering`, `compareTimelineTo`, and `partialCompareTo` in [shacl.md](./shacl.md)); totally ordered `XsdDecimal` implements standard Dart `Comparable<XsdDecimal>`, while partially ordered calendar and duration classes omit `Comparable`.

### Alternative 7: Separate `XsdYearMonthDuration` / `XsdDayTimeDuration` Classes or a Single 7-Nullable-Field Calendar Class

*   **Pros**: Separate duration classes mirror XSD subtype names in the Dart type system; a single 7-field nullable calendar struct minimizes class count across the 9 calendar types.
*   **Cons**: Separate duration classes complicate `Object.==` symmetry across `xsd:duration`'s shared `(months, seconds)` value space (`"P0M"^^xsd:yearMonthDuration` == `"PT0S"^^xsd:dayTimeDuration`), while a single 7-nullable-field calendar class forces callers to write null assertions (`!`) on fields guaranteed by the datatype (such as `.year` and `.month` on `xsd:gYearMonth`).
*   **Reason for Rejection**: Creating one value class per non-SDK XSD *primitive* space (`XsdDuration` for all 3 duration types; `XsdDateTime` for `dateTime` and `dateTimeStamp`; dedicated immutable value classes with non-nullable component fields for `XsdDate`, `XsdTime`, and the five `XsdG*` primitives over a shared private [calendar_kernel.dart](../../packages/xsd/lib/src/calendar_kernel.dart)) preserves both `==` symmetry and field type safety.

### Alternative 8: Pre-Trimming Whitespace in `Codec.decode` or Exposing an XML Whitespace Normalization Helper

*   **Pros**: Convenience when callers pass untrimmed user form strings (`" 42 "`) or raw XML element text.
*   **Cons**: RDF 1.1 and RDF 1.2 evaluate literal lexical strings directly against XSD post-facet lexical spaces without XML Infoset whitespace normalization; accepting `" 3 "` on `xsd:int` violates W3C RDF Semantics conformance tests (`xmlsch-02-whitespace-facet-*` in [test002.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/xmlsch-02/test002.ttl#L23)), and W3C `xmlsch-02` explicitly forbids RDF/XML parsers from applying XSD `whiteSpace` facet normalization to typed literal text.
*   **Reason for Rejection**: `decode`, `tryDecode`, and `isValidLexical` enforce strict post-facet RDF lexical conformance, and `package:xsd` omits public XML pre-lexical whitespace helpers so downstream RDF/XML parsers are not tempted into `xmlsch-02` conformance bugs.

### Alternative 9: Approximating `rdf:HTML` and `rdf:XMLLiteral` with String Equality

*   **Pros**: Avoids depending on HTML5 or XML 1.1 DOM parsers while recognizing those two datatype IRIs.
*   **Cons**: [RDF 1.2 Semantics.html](../../specs/RDF%201.2%20Semantics.html#L2129-L2131) mandates that if an implementation marks `rdf:HTML` or `rdf:XMLLiteral` as recognized in `D`, it *must* implement DOM `DocumentFragment.isEqualNode` comparison ([RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html#L3691-L3769)), whereas recognizing them is optional and unrecognized datatype literals are compared syntactically by exact lexical form and datatype IRI.
*   **Reason for Rejection**: Excluded from `package:xsd` and left unrecognized by default in core RDF packages, reserving DOM-backed recognition for an optional future extension package.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **V8 / `dart2js` `SlicedString` Parent-Buffer Retention:** Calling `input.substring(start, end)` on JavaScript V8 (`chrome` / `node`) can allocate a `SlicedString` retaining the underlying multi-megabyte RDF document buffer when decoded `String` literals (`string`, `normalizedString`, `token`, `anyUri`) are stored in long-lived graph sets. *Mitigation:* Documented in [README.md](../../packages/xsd/README.md) and slice-based decoder API docs (matching [iri.md](./iri.md#risks--mitigations)) so downstream `rdf_dart` literal pools materialize detached copies when retaining parsed strings beyond the input buffer's lifetime.
*   **Quadratic `BigInt` Base-10 Conversion and String Materialization Amplification:** `dart:core` `BigInt.parse` and `BigInt.toString()` run in `O(N^2)` time in non-zero digit count, and large negative scales (`fromUnscaled(BigInt.one, -1000000)`) can allocate multi-megabyte strings. *Mitigation:* Enforce a uniform W3C XSD 1.1 Section 5.4 partial-implementation ceiling of `<= 4,096` significant base-10 digits and `0 <= scale <= 4,096` (after `O(N)` lexical stripping of leading/trailing `'0'`s) across `isValidLexical`, `tryDecode`, `decode`, `tryCanonicalize`, `XsdDecimal` constructors, `XsdDuration.seconds`, and integer codecs, plus `±(2^53 - 1)` `int` bounds on calendar `year` and duration `months`.
*   **JavaScript (`dart2js`) Unified `Number` Erasure on Untyped `Object?` Values:** On `dart2js`, `(25.0 as Object) is int` and `(-0.0 as Object) is int` evaluate to `true`, so untyped `XsdDatatypes.int.isValidValue(25.0)` cannot distinguish boxed whole-valued JS floats from JS ints at runtime. *Mitigation:* Documented on `isValidValue`; JS `-0` is normalized to `0` across all `int` codecs, while cross-datatype D-entailment equivalence always routes through datatype-tagged `XsdValueKey` (`XsdDatatypes.int.valueKey(25) != XsdDatatypes.double.valueKey(25.0)` on all three runtimes).
*   **64-Bit `double` Host Representation for 32-Bit `xsd:float`:** Dart lacks a 32-bit float primitive, so `XsdDatatypes.float.decode('0.1')` returns the widened IEEE-754 binary32 value (`0.10000000149011612`), which does not `==` the binary64 literal `0.1`. *Mitigation:* Both `float.encode(double)` and `float.valueKey(double)` quantize in-range `double` inputs through 4-byte `ByteData` (`setFloat32`/`getFloat32`), guaranteeing `float.valueKey(0.1) == float.tryDecodeValueKey('0.1')` and `float.encode(0.1) == '1.0E-1'`.
*   **Runtime-Dependent `dart:core` `DateTime`, `Duration`, and `int` Conversion Boundaries:** `dart:core` `int` and `DateTime` have narrower precision on `dart2js` (`2^53 - 1` and milliseconds) than on `vm`/`dart2wasm` (`2^63 - 1` and microseconds), and historical local `DateTime`s can carry sub-minute LMT offsets that XSD `±hh:mm` cannot represent. *Mitigation:* `toIntIfExact()`, `tryToUtcDateTime()` / `toUtcDateTime()`, `tryToDartDuration()` / `toDartDuration()`, and `fromDateTime()` check active-runtime precision and sub-minute offset invariants explicitly, returning `null` or throwing `UnsupportedError` instead of silently truncating values.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Denial-of-Service Resilience:**
    *   **Linear-Time Lexical Scanning & Bounded Arithmetic:** All 39 `isValidLexical` implementations (as well as zero-padded numeric literals and bounded-mantissa `float`/`double` `tryDecode` paths) execute in `O(N)` worst-case time (`< 50 ms` regression budget on 100,000-character inputs across `vm`, `dart2js`, and `dart2wasm`), rejecting non-zero decimal/integer payloads beyond `4,096` significant digits before `BigInt.parse` runs.
    *   **Immutable Binary Storage:** Public `XsdBytes.fromBytes` validates `0..255` byte range and defensively copies caller byte lists so mutating an external `Uint8List` cannot corrupt `Set<XsdBytes>` or `Set<XsdValueKey>` hash tables.
    *   **Bounded & Escaped Diagnostics:** `FormatException` messages set `source: null`, clamp excerpts to `<= 120` code units within `[start, end)`, and escape control, surrogate, noncharacter, and `Bidi_Control` code points per Section 5.4.
*   **Performance, Memory & Bundle Footprint:**
    *   **Zero-Allocation Negative Paths:** Rejecting an ill-typed literal slice via `isValidLexical`, `tryDecode`, `tryCanonicalize`, or `tryDecodeValueKey` allocates zero exceptions, substrings, or `BigInt`s.
    *   **Zero Bundled UCD Tables:** Static character/hex/Base64 lookup tables stay `<= 512 bytes` total (`0 KB` of bundled Unicode Character Database lookup tables in `dart2js` and `dart2wasm` builds).
*   **Rollout & Backward Compatibility:**
    *   `pub.dev` currently has no published `xsd` package, giving `package:xsd` `1.0.0` a greenfield namespace. Shipping all 39 RDF-compatible XSD 1.1 datatypes together in `1.0.0` (followed by additive `XsdDatatype.containsValueKey` in `1.1.0` and additive `XsdOrdering` / `compareTimelineTo` / `partialCompareTo` / `XsdDecimal.toFloat32()` in `1.2.0`) ensures `baseDatatype` pointers and `XsdDatatypes` lookup behavior require zero breaking changes after release.

--------------------------------------------------------------------------------

## Additional Resources

*   [RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html) — W3C RDF 1.2 Concepts Section 3.4 (Literals), Section 5 (XSD Datatypes), and Appendix A (local git-ignored copy in [`./specs/`](../../specs/); upstream: [https://www.w3.org/TR/rdf12-concepts/](https://www.w3.org/TR/rdf12-concepts/)).
*   [RDF 1.2 Semantics.html](../../specs/RDF%201.2%20Semantics.html) — W3C RDF 1.2 Semantics Sections 7–9 (D-interpretations, D-entailment, RDF/RDFS entailment recognizing `D`; local git-ignored copy in [`./specs/`](../../specs/); upstream: [https://www.w3.org/TR/rdf12-semantics/](https://www.w3.org/TR/rdf12-semantics/)).
*   RDF 1.1 [manifest.ttl](../../specs/rdf-tests-main/rdf/rdf11/rdf-mt/manifest.ttl) & RDF 1.2 [manifest.ttl](../../specs/rdf-tests-main/rdf/rdf12/rdf-semantics/manifest.ttl) — Official W3C RDF Semantics conformance test suites in git-ignored [`./specs/rdf-tests-main/`](../../specs/rdf-tests-main/) (upstream: [https://github.com/w3c/rdf-tests](https://github.com/w3c/rdf-tests)).
*   [iri.md](./iri.md), [rdf_dart_reasoner.md](./rdf_dart_reasoner.md), and [shacl.md](./shacl.md) — Sibling workspace design specifications establishing slice-parsing and `FormatException` conventions (`package:iri` `1.0.0`), `XsdDatatype.containsValueKey` (`package:xsd` `1.1.0`), and W3C XSD 1.1 partial/timeline ordering + `XsdDecimal.toFloat32()` (`package:xsd` `1.2.0` & `package:shacl` `0.1.0`).
*   [W3C XML Schema Definition Language (XSD) 1.1 Part 2: Datatypes](https://www.w3.org/TR/xmlschema11-2/) and [Extensible Markup Language (XML) 1.1 Second Edition](https://www.w3.org/TR/xml11/) (`[2] Char`, `[4] NameStartChar`, `[4a] NameChar`).

--------------------------------------------------------------------------------

## Future Improvements

*   **SPARQL / SHACL Ordering & Expression Layer (XSD 1.1 four-state partial/timeline ordering delivered in `package:xsd` `1.2.0` and SPARQL 1.2 §17.3 relational operator dispatch/promotion delivered in `package:shacl` `0.1.0` via [shacl.md](./shacl.md)):** Implement dynamic implicit timezone comparison and total-order `ORDER BY` tie-breaking inside a future SPARQL query evaluation engine when full SPARQL 1.2 expression evaluation is added to the workspace.
*   **Optional Reasoner Cardinality & Interval Facet Extensions:** If a future OWL 2 RL/DL or finite-domain SAT reasoner requires finite value-space cardinalities or integer interval endpoints, expose well-typed methods non-breakingly on `XsdDatatype` in a minor `1.x` release.
*   **Optional DOM-Backed `rdf:HTML` and `rdf:XMLLiteral` Extension Package:** Provide an opt-in workspace package registering HTML5 and XML 1.1 `DocumentFragment.isEqualNode` datatype descriptors into `package:rdf_dart`'s recognized datatype map `D`.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is divided into four sequential phases, each ending with a CLI verification checkpoint. Grouping Phase 2 around all 27 non-temporal datatypes and Phase 3 around all 12 duration/calendar datatypes plus the 39-type registry ensures every [`lib/src/`](../../packages/xsd/lib/src/) module and test suite is created once in final form without throwaway base descriptors. All `./...` paths are relative to the workspace root (`/home/mark/Code/egm_rdf`), and all W3C `rdf-tests` vectors are embedded inline as Dart string constants in `test/*.dart` (never read from git-ignored [`./specs/`](../../specs/) at test runtime).

### Target Files to Create/Modify

#### Phase 1: Workspace Registration, Package Skeleton, Character Tables, Diagnostics & Core Descriptor Contracts
*Phase 1 Checkpoint: `dart pub get` and `dart analyze --fatal-infos` (at `/home/mark/Code/egm_rdf`) exit `0`.*

##### 1. [`./pubspec.yaml`](../../pubspec.yaml) (Modify)

*   **Type / Scope**: Dart Pub Workspace Root Manifest
*   **Rationale & Proposed Changes**: Appends [`packages/xsd`](../../packages/xsd/) to `workspace: [packages/iri, packages/xsd]` (subsequently extended with [`packages/rdf_dart`](../../packages/rdf_dart/) and sibling packages) so `package:xsd` shares the root SDK (`^3.14.0`) and dev-dependency lockfile with `package:iri`.

##### 2. [`./packages/xsd/pubspec.yaml`](../../packages/xsd/pubspec.yaml) (Create)

*   **Type / Scope**: Package Manifest (`package:xsd`)
*   **Rationale & Proposed Changes**: Declares `name: xsd`, `version: 1.0.0` (bumped to `1.1.0` in [rdf_dart_reasoner.md](./rdf_dart_reasoner.md) and to `1.2.0` in [shacl.md](./shacl.md)), `description: "W3C XML Schema (XSD) 1.1 datatype validation, canonicalization, Dart value codecs, and value-space identity for RDF 1.1, RDF 1.2, and RDFS 1.2."` (extended in `1.2.0` to note partial/timeline ordering), `repository: https://github.com/dropbear-software/xsd`, `issue_tracker: https://github.com/dropbear-software/xsd/issues`, `topics: [xsd, xml-schema, rdf, rdfs, linked-data]`, `resolution: workspace`, `environment: { sdk: ^3.14.0 }`, zero runtime `dependencies`, and `dev_dependencies: { lints: ^6.1.0, test: ^1.32.0 }`.

##### 3. [`./packages/xsd/analysis_options.yaml`](../../packages/xsd/analysis_options.yaml) (Create)

*   **Type / Scope**: Package Static Analysis Configuration
*   **Rationale & Proposed Changes**: Includes [`../../analysis_options.yaml`](../../analysis_options.yaml) and enables `comment_references: true` so running `dart analyze` inside [`./packages/xsd`](../../packages/xsd/) enforces `strict-casts`, `strict-inference`, `strict-raw-types`, `implementation_imports: error`, `constant_identifier_names`, `non_constant_identifier_names`, `public_member_api_docs`, and `[identifier]` doc-comment reference verification.

##### 4. [`./packages/xsd/dartdoc_options.yaml`](../../packages/xsd/dartdoc_options.yaml) (Create)

*   **Type / Scope**: API Documentation Analyzer Configuration
*   **Rationale & Proposed Changes**: Configures `dartdoc` to promote `broken-link`, `missing-from-search-index`, `orphaned-file`, and `unresolved-doc-reference` warnings to errors (matching [dartdoc_options.yaml](../../packages/iri/dartdoc_options.yaml)) so `dart doc --dry-run` catches broken API doc links without writing HTML files.

##### 5. [`./packages/xsd/LICENSE`](../../packages/xsd/LICENSE) (Create)

*   **Type / Scope**: Package License
*   **Rationale & Proposed Changes**: Adds the MIT License text (`Copyright (c) 2025-2026 Dropbear Software`), matching [LICENSE](../../packages/iri/LICENSE).

##### 6. [`./packages/xsd/lib/src/char_table.dart`](../../packages/xsd/lib/src/char_table.dart) (Create)

*   **Type / Scope**: Dart Library Module (ASCII Flags, Base64 Table & XML 1.1 Character Intervals)
*   **Rationale & Proposed Changes**: Defines a `Uint8List(128)` ASCII bitflag table plus 128-byte Base64 sextet decode table (`<= 512 bytes` total static data), UTF-16 surrogate-pair decoding inside `[start, end)`, and stateless range predicates for XML 1.1 Second Edition `[2] Char` (`0x1..0xD7FF`, `0xE000..0xFFFD`, `0x10000..0x10FFFF`), `[4] NameStartChar` (`':'` `0x3A`, `'_'` `0x5F`, plus `A-Z`, `a-z`, `0xC0..0xD6`, `0xD8..0xF6`, `0xF8..0x2FF`, `0x370..0x37D`, `0x37F..0x1FFF`, `0x200C..0x200D`, `0x2070..0x218F`, `0x2C00..0x2FEF`, `0x3001..0xD7FF`, `0xF900..0xFDCF`, `0xFDF0..0xFFFD`, `0x10000..0xEFFFF`), `[4a] NameChar` (`NameStartChar` plus `'-'`, `'.'`, `'0'..'9'`, `0xB7`, `0x0300..0x036F`, `0x203F..0x2040`), and all 12 Unicode `Bidi_Control` code points.

##### 7. [`./packages/xsd/lib/src/diagnostics.dart`](../../packages/xsd/lib/src/diagnostics.dart) (Create)

*   **Type / Scope**: Dart Library Module (`FormatException` Formatting)
*   **Rationale & Proposed Changes**: Builds `FormatException(formattedMessage, null, failureOffset)` naming `xsd:<localName>`, passing exact UTF-16 `failureOffset` on `String` lexical/domain failures and `null` on non-`String` host-value domain failures (`encode(T)` / `valueKey(T)`), clamping `String` excerpts to `<= 120` code units inside `[start, end)` without splitting surrogate pairs, and escaping ASCII/C1 controls, lone surrogates, noncharacters, and all 12 `Bidi_Control` code points as `\uXXXX` / `\u{XXXXXX}`.

##### 8. [`./packages/xsd/lib/src/value_key.dart`](../../packages/xsd/lib/src/value_key.dart) (Create)

*   **Type / Scope**: Dart Library Module (Cross-Datatype Semantic Identity Key)
*   **Rationale & Proposed Changes**: Declares `XsdPrimitiveSpace` (`anyUri` in `lowerCamelCase`) and `final class XsdValueKey` with zero imports from [`lib/src/values/`](../../packages/xsd/lib/src/values/), storing `(XsdPrimitiveSpace primitiveSpace, Object _payload)` via library-private `const XsdValueKey._(...)` and non-exported top-level helpers (`createXsdValueKey` and `createXsdFloatValueKey`, distinguishing `-0.0` from `+0.0` via `v == 0.0 && v.isNegative` and collapsing `NaN` bit patterns to one sentinel, plus `1.1.0` payload extractors `xsdValueKeyPayload` and `xsdUnwrappedHostPayload` for `XsdDatatype.containsValueKey`) with `Object.hash(primitiveSpace, _payload)`.

##### 9. [`./packages/xsd/lib/src/datatype.dart`](../../packages/xsd/lib/src/datatype.dart) (Create)

*   **Type / Scope**: Dart Library Module (Base Descriptor & RDFS Set Relations)
*   **Rationale & Proposed Changes**: Declares `abstract base class XsdDatatype<T extends Object> extends Codec<T, String>` with a public `const XsdDatatype({required this.iri, required this.localName, required this.primitiveSpace, this.baseDatatype})` constructor alongside an unexported `abstract base class BuiltinXsdDatatype<T extends Object> extends XsdDatatype<T>` holding internal `XsdSetMetadata` (`XsdSetSubKind`, `stringRank`, and `BigInt?` `[minInt, maxInt]` integer bounds, requiring zero imports from [registry.dart](../../packages/xsd/lib/src/registry.dart) and importing only [`values/xsd_date_time.dart`](../../packages/xsd/lib/src/values/xsd_date_time.dart), [`values/xsd_decimal.dart`](../../packages/xsd/lib/src/values/xsd_decimal.dart), and [`values/xsd_duration.dart`](../../packages/xsd/lib/src/values/xsd_duration.dart) to evaluate `1.1.0` `containsValueKey`, while keeping internal metadata out of `XsdDatatype`'s public constructor). Implements non-chunked `Converter` wrappers (`encoder` / `decoder`), `primitiveDatatype`, reflexive `isDerivedFrom`, `isValueSpaceSubsetOf`, `isValueSpaceDisjointWith`, and `containsValueKey` across primitive spaces, integer intervals, the 7-type `string` chain, `duration` zero-overlap, `dateTimeStamp`, and external custom `XsdDatatype` subclasses.

##### 10. [`./packages/xsd/lib/xsd.dart`](../../packages/xsd/lib/xsd.dart) (Create)

*   **Type / Scope**: Public Library Barrel (Phase 1 Surface)
*   **Rationale & Proposed Changes**: Creates a documented `library;` entry point exporting `show XsdPrimitiveSpace, XsdValueKey` from [`src/value_key.dart`](../../packages/xsd/lib/src/value_key.dart) and `show XsdDatatype` from [`src/datatype.dart`](../../packages/xsd/lib/src/datatype.dart) so internal helper functions stay private to the package.

#### Phase 2: Non-Temporal Value Classes, Float Kernel & All 27 Non-Temporal Datatype Codecs
*Phase 2 Checkpoint: `dart analyze --fatal-infos` (at `/home/mark/Code/egm_rdf`) and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (inside [`./packages/xsd`](../../packages/xsd/)) exit `0` across all 27 non-temporal datatypes.*

##### 11. [`./packages/xsd/lib/src/values/xsd_decimal.dart`](../../packages/xsd/lib/src/values/xsd_decimal.dart) (Create)

*   **Type / Scope**: Dart Library Module (`XsdDecimal` Value Class)
*   **Rationale & Proposed Changes**: Implements `final class XsdDecimal implements Comparable<XsdDecimal>` per Section 4 (`maxSignificantDigits = 4096`, `maxScale = 4096`, `(BigInt.zero, 0)` zero normalization, trailing factor-of-10 stripping, `RangeError` on out-of-bounds `fromUnscaled` / `fromBigInt`, `O(N)` zero-stripping `parse` / `tryParse`, XSD 1.1 canonical `toString()`, scale-aligned `compareTo`, `toBigIntIfExact`, active-runtime-safe `toIntIfExact`, `toDouble()` delegating `toString()` to `dart:core` `double.parse`, and `1.2.0` `toFloat32()` delegating `toString()` to [float_kernel.dart](../../packages/xsd/lib/src/float_kernel.dart)).

##### 12. [`./packages/xsd/lib/src/values/xsd_bytes.dart`](../../packages/xsd/lib/src/values/xsd_bytes.dart) (Create)

*   **Type / Scope**: Dart Library Module (`XsdBytes` Value Class)
*   **Rationale & Proposed Changes**: Implements `final class XsdBytes` with `0..255`-validating defensive-copy `fromBytes(List<int>)`, library-private `XsdBytes._owned(Uint8List)` paired with non-exported top-level `XsdBytes createOwnedXsdBytes(Uint8List)` for binary codecs, `empty` singleton, `Uint8List get bytes => _bytes.asUnmodifiableView()`, JS 53-bit-safe cached rolling byte hash (`h = ((h * 31) + byte) & 0x1fffffff`), and uppercase-hex `toString()` via [char_table.dart](../../packages/xsd/lib/src/char_table.dart) (no `parse` / `tryParse`).

##### 13. [`./packages/xsd/lib/src/float_kernel.dart`](../../packages/xsd/lib/src/float_kernel.dart) (Create)

*   **Type / Scope**: Dart Library Module (Binary32 `floatPtRound`, Binary64 Validation & Scientific Formatter)
*   **Rationale & Proposed Changes**: Implements XSD 1.1 float/double lexical validation, all-zero mantissa short-circuiting (`"0e999999..."` -> `±0.0`), saturated exponent parsing, strict normalized `[1, 10)` `exp10` clamping (`exp10 > 309` / `exp10 < -325` for binary64; `exp10 > 39` / `exp10 < -46` for binary32, preserving `-0.0`), `dart:core` `double.parse` delegation for `xsd:double`, custom single-step `BigInt` `floatPtRound` (`150`-digit sticky-bit folding) for 24-bit `xsd:float`, and one precision-parameterized (`p = 24` / `p = 53`) shortest-round-trip uppercase `E` scientific formatter (`-?[1-9]\.[0-9]+E-?[0-9]+`) with closest-then-even-digit tie-breaking.

##### 14. [`./packages/xsd/lib/src/codecs/boolean_codec.dart`](../../packages/xsd/lib/src/codecs/boolean_codec.dart) (Create)

*   **Type / Scope**: Dart Library Module (`xsd:boolean` Codec)
*   **Rationale & Proposed Changes**: Implements `XsdDatatype<bool>` accepting `"true"`, `"false"`, `"1"`, and `"0"` without whitespace and emitting `"true"` or `"false"`.

##### 15. [`./packages/xsd/lib/src/codecs/string_codecs.dart`](../../packages/xsd/lib/src/codecs/string_codecs.dart) (Create)

*   **Type / Scope**: Dart Library Module (All 7 `string`-Family Codecs & `xsd:anyURI`)
*   **Rationale & Proposed Changes**: Implements `XsdDatatype<String>` descriptors for `string` (XML 1.1 `Char*`), `normalizedString` (rejecting `#x9`, `#xA`, `#xD`), `token` (also rejecting leading/trailing `#x20` and `#x20#x20`), `language` (`[a-zA-Z]{1,8}(-[a-zA-Z0-9]{1,8})*`), `NMTOKEN` (`NameChar+`), `Name` (`NameStartChar NameChar*`), `NCName` (`Name` without `':'`), and `anyURI` (XML 1.1 `Char*` under `XsdPrimitiveSpace.anyUri`), enforcing constraints in `decode`, `encode`, and `valueKey`.

##### 16. [`./packages/xsd/lib/src/codecs/decimal_codecs.dart`](../../packages/xsd/lib/src/codecs/decimal_codecs.dart) (Create)

*   **Type / Scope**: Dart Library Module (`xsd:decimal` & All 13 Integer Subtype Codecs)
*   **Rationale & Proposed Changes**: Implements `XsdDatatype<XsdDecimal>` (`decimal`), parameterized `BigInt` integer descriptors (`integer`, `long`, `nonNegativeInteger`, `unsignedLong`, `positiveInteger`, `nonPositiveInteger`, `negativeInteger`, enforcing `[min, max]` bounds and `<= 4,096` significant digits), and parameterized `int` descriptors (`int`, `short`, `byte`, `unsignedInt`, `unsignedShort`, `unsignedByte`, normalizing JS `-0` to `0` and enforcing `[min, max]` in `decode`, `encode`, and `valueKey`), projecting all 14 types to `XsdPrimitiveSpace.decimal` `XsdValueKey`s.

##### 17. [`./packages/xsd/lib/src/codecs/float_codecs.dart`](../../packages/xsd/lib/src/codecs/float_codecs.dart) (Create)

*   **Type / Scope**: Dart Library Module (`xsd:double` & `xsd:float` Codecs)
*   **Rationale & Proposed Changes**: Implements `XsdDatatype<double>` descriptors delegating lexical parsing/formatting to [float_kernel.dart](../../packages/xsd/lib/src/float_kernel.dart), enforcing `|v| <= float32Max` (`3.4028234663852886e38`) and 4-byte `ByteData` (`setFloat32`/`getFloat32`) binary32 quantization in `float.isValidValue`, `float.encode`, and `float.valueKey`, and tagging keys under `XsdPrimitiveSpace.double` and `XsdPrimitiveSpace.float`.

##### 18. [`./packages/xsd/lib/src/codecs/binary_codecs.dart`](../../packages/xsd/lib/src/codecs/binary_codecs.dart) (Create)

*   **Type / Scope**: Dart Library Module (`xsd:hexBinary` & `xsd:base64Binary` Codecs)
*   **Rationale & Proposed Changes**: Implements zero-allocation validation (`isValidLexical`) and two-pass exact-sized `Uint8List` decoding (`decode` / `tryDecode`) for `hexBinary` (even-length hex, uppercase canonical) and `base64Binary` (XSD 1.1 `Base64Binary` BNF on decode allowing single `#x20` after Base64 chars or first `=`, rejecting `#x9`/`#xA`/`#xD`, leading or trailing `#x20`, and `#x20#x20`, enforcing `B16`/`B04` zero-pad bits, and delegating `encode` to `dart:convert` `base64.encode`), wrapping decoded buffers via `createOwnedXsdBytes` and tagging keys under `XsdPrimitiveSpace.hexBinary` and `XsdPrimitiveSpace.base64Binary`.

##### 19. [`./packages/xsd/test/numeric_and_boolean_test.dart`](../../packages/xsd/test/numeric_and_boolean_test.dart) (Create)

*   **Type / Scope**: Multi-Runtime Unit Test Suite (Boolean, Decimal, All 13 Integers & Floats)
*   **Rationale & Proposed Changes**: Tests `boolean`, `decimal`, all 13 integer subtypes (`min - 1`, `min`, `max`, `max + 1`, `encode`/`valueKey` domain rejection, JS `-0` normalization, cross-subtype `XsdValueKey` equivalence per W3C `test005`), and `double`/`float` across `vm`, `dart2js`, and `dart2wasm`—including inline W3C vectors (`xmlsch-02` `" 3 "`, `malformed-literal`, `float-zero`, `double-zero`, `float-round-different` `"16777206.5"`, `float-round-same`, `double-round-different`, `double-round-same`, `float-infinity`, `double-infinity`), binary32 non-double-rounding (`"16777206.5000000001"` -> `"1.6777207E7"`), `"0e9999999999999999999999"` -> `"0.0E0"`, `float.valueKey(0.1) == float.tryDecodeValueKey('0.1')`, `dart2js` `25` vs. `25.0` `XsdValueKey` disjointness, `> 4,096` significant-digit rejection, and `< 50 ms` regression checks on 100,000-character zero-padded/exponent inputs.

##### 20. [`./packages/xsd/test/string_and_binary_test.dart`](../../packages/xsd/test/string_and_binary_test.dart) (Create)

*   **Type / Scope**: Multi-Runtime Unit Test Suite (All 7 Strings, `anyURI`, Binary & Diagnostics)
*   **Rationale & Proposed Changes**: Tests `string` (XML 1.1 `Char`, W3C `ill-formed-string` `U+0000`, lone surrogates at slice edges, `U+FFFE..U+FFFF`, C0/C1 controls), `normalizedString`, `token`, `language` (case-sensitive identity), `NMTOKEN`, `Name`, `NCName` (`':'`/`'_'` singletons, colon rejection on `NCName`, supplementary `U+10000..U+EFFFF` code points), `anyURI` (`string` vs. `anyUri` disjointness), `hexBinary`, `base64Binary` (`"AQ = ="` valid, `B16`/`B04` zero-pad bits, rejected leading/trailing/`#x20#x20`/`\n`), `XsdBytes` `0..255` `RangeError`, defensive-copy immutability, and cached hash parity across `vm`, `dart2js`, and `dart2wasm`, `[start, end)` `RangeError` checks, and `FormatException` (`source == null`, exact `offset` vs. `null` on non-`String` `encode`, and 12-character `Bidi_Control` escaping).

#### Phase 3: Calendar & Duration Value Classes, Temporal Codecs, Complete 39-Type Registry & 39×39 RDFS Matrix
*Phase 3 Checkpoint: `dart analyze --fatal-infos` (at `/home/mark/Code/egm_rdf`) and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (inside [`./packages/xsd`](../../packages/xsd/)) exit `0` across all 39 datatypes.*

##### 21. [`./packages/xsd/lib/src/values/xsd_duration.dart`](../../packages/xsd/lib/src/values/xsd_duration.dart) (Create)

*   **Type / Scope**: Dart Library Module (`XsdDuration` Value Class)
*   **Rationale & Proposed Changes**: Implements `final class XsdDuration` per Section 4 (`int months` in `±(2^53 - 1)`, `XsdDecimal seconds` with `<= 4,096` sig. digits/scale, `ArgumentError` on opposite non-zero signs, zero normalized to `(0, XsdDecimal.zero)`, canonical `durationCanonicalMap` carry formatting in `toString()` without carrying days into months, `parse`/`tryParse` rejecting leading `'+'` and empty trailing `'T'`, zero-allocation `4,096`-digit carry checking on `isValidLexical`, `fromDartDuration`, guarded `tryToDartDuration` / `toDartDuration`, and `1.2.0` `partialCompareTo` via [ordering.dart](../../packages/xsd/lib/src/ordering.dart)).

##### 22. [`./packages/xsd/lib/src/calendar_kernel.dart`](../../packages/xsd/lib/src/calendar_kernel.dart) (Create)

*   **Type / Scope**: Dart Library Module (Proleptic Gregorian & Timezone Helpers)
*   **Rationale & Proposed Changes**: Implements private XSD 1.1 Section 3.3.7 and Appendix E helpers over `int` and `String` slices (with zero imports from [`lib/src/values/`](../../packages/xsd/lib/src/values/)): `int year` in `±(2^53 - 1)` (year `0` leap rules, rejecting `"-0000"`, leading `'+'`, and leading zeros on `> 4`-digit years), `daysInMonth`, next-day date rollover for `24:00:00`, and `timezoneFrag` parsing/formatting (`Z | [+-]((0[0-9]|1[0-3]):[0-5][0-9] | 14:00)`, normalizing `±00:00` -> `Z`).

##### 23. [`./packages/xsd/lib/src/values/xsd_date_time.dart`](../../packages/xsd/lib/src/values/xsd_date_time.dart) (Create)

*   **Type / Scope**: Dart Library Module (`XsdDateTime` Value Class)
*   **Rationale & Proposed Changes**: Implements `final class XsdDateTime` per Section 4 over [calendar_kernel.dart](../../packages/xsd/lib/src/calendar_kernel.dart) (`24:00:00` rollover when `minute == 0 && second.isZero`, rejecting `24:00:00.1`, leap second `:60`, and rollover past `+maxSafeYear`), 7-property `==`/`hashCode`, `parse`/`tryParse`, canonical `toString()`, `fromDateTime` (throwing `UnsupportedError` on sub-minute LMT offsets `inSeconds % 60 != 0` or `|inMinutes| > 840`), guarded `tryToUtcDateTime` / `toUtcDateTime`, and `1.2.0` `compareTimelineTo` via [ordering.dart](../../packages/xsd/lib/src/ordering.dart).

##### 24. [`./packages/xsd/lib/src/values/xsd_calendar_partials.dart`](../../packages/xsd/lib/src/values/xsd_calendar_partials.dart) (Create)

*   **Type / Scope**: Dart Library Module (`XsdDate`, `XsdTime` & Five `XsdG*` Value Classes)
*   **Rationale & Proposed Changes**: Implements `XsdDate`, `XsdTime` (`24:00:00` wrapping to `00:00:00`), `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay` (leap-year `1972` validation accepting `--02-29` and rejecting `--02-30`), and `XsdGDay` per Section 4 with non-nullable date/time component fields and nullable `int? timezoneOffsetMinutes`, `RangeError` constructor validation, `parse`/`tryParse`, 7-property `==`/`hashCode`, canonical `toString()`, and `1.2.0` `compareTimelineTo` via [ordering.dart](../../packages/xsd/lib/src/ordering.dart).

##### 25. [`./packages/xsd/lib/src/codecs/duration_codecs.dart`](../../packages/xsd/lib/src/codecs/duration_codecs.dart) (Create)

*   **Type / Scope**: Dart Library Module (`duration`, `yearMonthDuration` & `dayTimeDuration` Codecs)
*   **Rationale & Proposed Changes**: Implements `XsdDatatype<XsdDuration>` descriptors for `duration`, `yearMonthDuration` (enforcing lexical pattern `[^DT]*` on `isValidLexical`/`decode` so `"PT0S"` and `"P1Y0D"` are rejected, `seconds.isZero` on `isValidValue`/`encode`/`valueKey`, and canonical `"P0M"` on zero), and `dayTimeDuration` (enforcing lexical pattern `[^YM]*(T.*)?` on `isValidLexical`/`decode` so `"P0Y"` and `"P0M1D"` are rejected, `months == 0` on `isValidValue`/`encode`/`valueKey`, and canonical `"PT0S"` on zero) under `XsdPrimitiveSpace.duration`.

##### 26. [`./packages/xsd/lib/src/codecs/calendar_codecs.dart`](../../packages/xsd/lib/src/codecs/calendar_codecs.dart) (Create)

*   **Type / Scope**: Dart Library Module (All 9 Calendar Datatype Codecs)
*   **Rationale & Proposed Changes**: Implements `XsdDatatype` descriptors for `dateTime`, `dateTimeStamp` (requiring `timezoneOffsetMinutes != null` in `decode`, `encode`, and `valueKey` under shared `XsdPrimitiveSpace.dateTime`), `date`, `time`, `gYear`, `gYearMonth`, `gMonth`, `gMonthDay`, and `gDay` under their respective `XsdPrimitiveSpace` tags.

##### 27. [`./packages/xsd/lib/src/registry.dart`](../../packages/xsd/lib/src/registry.dart) (Create)

*   **Type / Scope**: Dart Library Module (`XsdIris` & `XsdDatatypes` 39-Type Catalog)
*   **Rationale & Proposed Changes**: Declares `XsdIris` and `XsdDatatypes` (keeping unprefixed `import 'dart:core';` alongside `import 'dart:core' as core;` so `core.int` and `core.double` avoid shadowing), publishing all 39 `lowerCamelCase` constants/descriptors (`values` as an unmodifiable 39-element list) and slice-aware `byIri(String, [int start = 0, int? end])` and `byLocalName(String, [int start = 0, int? end])` lookups (resolving exact XSD names `'NMTOKEN'`, `'Name'`, `'NCName'`, `'anyURI'` and returning `null` for excluded XML types `QName`, `ENTITY`, `ID`, `IDREF`, `NOTATION`, `IDREFS`, `ENTITIES`, `NMTOKENS`).

##### 28. [`./packages/xsd/lib/xsd.dart`](../../packages/xsd/lib/xsd.dart) (Modify)

*   **Type / Scope**: Public Library Barrel (Complete `1.0.0` Surface, extended with `XsdOrdering` in `1.2.0`)
*   **Rationale & Proposed Changes**: Exports via explicit `show` clauses `XsdPrimitiveSpace`, `XsdValueKey`, `XsdOrdering` (added in `1.2.0` from [ordering.dart](../../packages/xsd/lib/src/ordering.dart)), `XsdDatatype`, `XsdIris`, `XsdDatatypes`, `XsdDecimal`, `XsdBytes`, `XsdDuration`, `XsdDateTime`, `XsdDate`, `XsdTime`, `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay`, and `XsdGDay`.

##### 29. [`./packages/xsd/test/temporal_and_duration_test.dart`](../../packages/xsd/test/temporal_and_duration_test.dart) (Create)

*   **Type / Scope**: Multi-Runtime Unit Test Suite (All 9 Calendar & 3 Duration Types)
*   **Rationale & Proposed Changes**: Verifies all 9 calendar and 3 duration datatypes across `vm`, `dart2js`, and `dart2wasm`—covering proleptic Gregorian year `0000` (`0000-02-29` valid, `"-0000"` and `"+2026"` rejected), `±(2^53 - 1)` year/month bounds, `24:00:00` rollover/wrap vs. `24:00:00.1` rejection, leap-second `:60` rejection, `timezoneFrag` validation (rejecting `"+00:60"`), 7-property `==`/`XsdValueKey` distinction between `-05:00`, `Z`, and unzoned, `yearMonthDuration` / `dayTimeDuration` lexical rejection of `"PT0S"` / `"P0Y"` alongside zero-duration `XsdValueKey` equality (`"P0M"` vs. `"PT0S"`), `fromDateTime` sub-minute offset `UnsupportedError`, and guarded `DateTime`/`Duration` conversions.

##### 30. [`./packages/xsd/test/registry_and_rdfs_relations_test.dart`](../../packages/xsd/test/registry_and_rdfs_relations_test.dart) (Create)

*   **Type / Scope**: Multi-Runtime Unit Test Suite (39×39 RDFS Relation Matrix & Registry)
*   **Rationale & Proposed Changes**: Verifies all `39 × 39` (`1,521`) pairs for reflexive `isDerivedFrom`, `primitiveDatatype`, `isValueSpaceSubsetOf`, and `isValueSpaceDisjointWith` (confirming `unsignedByte ⊂ short`, `language ⊂ ncName ⊂ name ⊂ nmToken`, `positiveInteger` disjoint from `nonPositiveInteger`, `nonNegativeInteger` non-disjoint with `nonPositiveInteger` per W3C `same-as-one`, and `yearMonthDuration` non-disjoint with `dayTimeDuration`), unmodifiable `XsdDatatypes.values`, slice-based `byIri` and `byLocalName` (`'NMTOKEN'` -> `XsdDatatypes.nmToken`), and `null` return on excluded XML types.

#### Phase 4: Package & Workspace Documentation, Runnable Example & Release Verification
*Phase 4 Checkpoint: `dart format --output=none --set-exit-if-changed .` and `dart analyze --fatal-infos` (at `/home/mark/Code/egm_rdf`), plus `dart doc --dry-run`, `dart test --branch-coverage --coverage-path=coverage/lcov.info` (`>= 95%` line and branch coverage across [`lib/src/`](../../packages/xsd/lib/src/)), and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` (inside [`./packages/xsd`](../../packages/xsd/)), exit `0`.*

##### 31. [`./packages/xsd/README.md`](../../packages/xsd/README.md) (Create)

*   **Type / Scope**: Package Documentation
*   **Rationale & Proposed Changes**: Documents `package:xsd` usage (`1.0.0`, subsequently updated for `1.1.0` `containsValueKey` and `1.2.0` `XsdOrdering` / `compareTimelineTo` / `partialCompareTo` / `toFloat32()`), the 39-datatype Dart mapping table (`lowerCamelCase` member names vs. XSD local names), W3C XSD 1.1 and RDF 1.2 conformance notes (strict post-facet RDF lexical spaces, XSD 1.1 §5.4 `4,096`-digit and `±(2^53 - 1)` bounds, `XsdValueKey` D-entailment usage, `xsd:anyURI` vs. `package:iri`, `xsd:language` vs. `rdf:langString`, V8 `SlicedString` parser memory guidance), and guarded `DateTime`/`Duration`/`int` conversion boundaries.

##### 32. [`./README.md`](../../README.md) (Modify)

*   **Type / Scope**: Workspace Root Documentation
*   **Rationale & Proposed Changes**: Adds ``[`package:xsd`](./packages/xsd/README.md)`` to the `Packages` table, documents multi-runtime test execution inside [`./packages/xsd`](../../packages/xsd/), and links [`./docs/designs/xsd.md`](./xsd.md) alongside [`./docs/designs/iri.md`](./iri.md) (subsequently joined by `package:rdf_dart` and [`./docs/designs/rdf_dart.md`](./rdf_dart.md)) under `Design Documents`.

##### 33. [`./packages/xsd/CHANGELOG.md`](../../packages/xsd/CHANGELOG.md) (Create)

*   **Type / Scope**: Release Changelog
*   **Rationale & Proposed Changes**: Documents the `1.0.0` public API surface of `package:xsd` across all 39 RDF-compatible XSD 1.1 built-in datatypes (subsequently prepended with `## 1.1.0` for `XsdDatatype.containsValueKey` and `## 1.2.0` for `XsdOrdering`, `compareTimelineTo`, `partialCompareTo`, and `XsdDecimal.toFloat32()`).

##### 34. [`./packages/xsd/example/xsd_example.dart`](../../packages/xsd/example/xsd_example.dart) (Create)

*   **Type / Scope**: Executable Package Example
*   **Rationale & Proposed Changes**: Demonstrates `Codec` model serialization, zero-allocation `[start, end)` ill-typed literal inspection (`isValidLexical` / `tryDecode`), cross-datatype `XsdValueKey` deduplication (`xsd:int`, `xsd:integer`, `xsd:decimal`), and RDFS `isValueSpaceSubsetOf` / `isValueSpaceDisjointWith` queries.

### Verification Plan

*   **Workspace Resolution & Zero-Dependency Check**: `dart pub get` at `/home/mark/Code/egm_rdf` exits `0` with zero runtime `dependencies` in [pubspec.yaml](../../packages/xsd/pubspec.yaml).
*   **Static Analysis & Formatting**: `dart analyze --fatal-infos` and `dart format --output=none --set-exit-if-changed .` at `/home/mark/Code/egm_rdf` exits `0`.
*   **Multi-Runtime Conformance Tests**: `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` inside [`./packages/xsd`](../../packages/xsd/) exits `0` across all unit test suites, embedded W3C `rdf-tests` vectors (`xmlsch-02`, `ill-formed-string`, `malformed-literal`, `float-zero`, `float-round-different`, `float-round-same`, `float-infinity`, `double-zero`, `double-round-different`, `double-round-same`, `double-infinity`, `test005`, `same-as-one`), `dart2js` unified-`Number` disjointness checks, and the `39 × 39` RDFS relation matrix.
*   **Test Coverage Requirement**: `dart test --branch-coverage --coverage-path=coverage/lcov.info` inside [`./packages/xsd`](../../packages/xsd/) achieves `>= 95%` line (`LH / LF >= 0.95`) and branch (`BRH / BRF >= 0.95`) coverage across [`lib/src/`](../../packages/xsd/lib/src/).
*   **Adversarial Input DoS Regression**: `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm test/numeric_and_boolean_test.dart` inside [`./packages/xsd`](../../packages/xsd/) ([numeric_and_boolean_test.dart](../../packages/xsd/test/numeric_and_boolean_test.dart)) completes 100,000-character zero-padded decimal/integer, `> 4,096`-digit rejection, and extreme-exponent float validation/decoding regression cases in `< 50 ms` per case.
*   **API Documentation Check**: `dart doc --dry-run` inside [`./packages/xsd`](../../packages/xsd/) exits `0` with zero unresolved doc references or broken links.

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
