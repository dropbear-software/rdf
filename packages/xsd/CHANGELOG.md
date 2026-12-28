## 1.2.0

* Added `XsdOrdering` (`less`, `equal`, `greater`, `indeterminate`) with convenience boolean getters (`isLess`, `isLessOrEqual`, `isEqual`, `isGreater`, `isGreaterOrEqual`, `isDeterminate`, `isIndeterminate`).
* Added W3C XSD 1.1 Part 2 timeline ordering (`compareTimelineTo`) on `XsdDateTime`, `XsdDate`, `XsdTime`, `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay`, and `XsdGDay`, and 4-baseline partial ordering (`partialCompareTo`) on `XsdDuration`, preserving existing 7-property `==`, `hashCode`, and `XsdValueKey` semantics.
* Added `XsdDecimal.toFloat32()` for single-step 24-bit IEEE-754 binary32 ties-to-even rounding without intermediate binary64 double-rounding.

## 1.1.0

* Added `XsdDatatype.containsValueKey(XsdValueKey)` for cross-datatype semantic value-space membership checks in W3C RDF 1.1 / 1.2 D-entailment and RDFS domain/range validation across all 39 built-in XSD 1.1 datatypes and custom `XsdDatatype` subclasses.

## 1.0.0

* Initial `1.0.0` release of `package:xsd` with zero external runtime dependencies across Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).
* Added `XsdDatatype<T> extends Codec<T, String>`, `XsdIris`, and `XsdDatatypes` covering all 39 RDF-compatible W3C XSD 1.1 Part 2 built-in datatypes (`byIri`, `byLocalName`, `values`).
* Added zero-allocation `[start, end)` buffer-slice lexical validation (`isValidLexical`), non-throwing decoding (`tryDecode`, `tryCanonicalize`, `tryDecodeValueKey`), checked canonical formatting (`encode`), and control/surrogate/`Bidi_Control`-escaped `FormatException` diagnostics.
* Added single-step IEEE-754 binary32 `floatPtRound` rounding on `xsd:float` and precision-parameterized Burger-Dybvig shortest-round-trip scientific canonical formatting on `xsd:float` and `xsd:double`.
* Added 11 immutable value classes (`XsdDecimal`, `XsdDuration`, `XsdDateTime`, `XsdDate`, `XsdTime`, `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay`, `XsdGDay`, and defensive-copied `XsdBytes`) with guarded `dart:core` `DateTime`, `Duration`, and `int` conversions.
* Added covariance-safe `XsdValueKey` projection for W3C RDF 1.1 / 1.2 D-entailment value equivalence and RDFS 1.2 set-theoretic `isValueSpaceSubsetOf` and `isValueSpaceDisjointWith` queries.
