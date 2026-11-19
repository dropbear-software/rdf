# `package:xsd`

Zero-dependency W3C XML Schema Definition Language (XSD) 1.1 Part 2 built-in datatype validation, canonicalization, Dart `Codec<T, String>` value conversion, cross-datatype D-entailment value identity (`XsdValueKey`), and RDFS set-theoretic datatype relations across Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Why `package:xsd` for RDF 1.1, RDF 1.2 & RDFS 1.2?

* **Strict Post-Facet RDF Lexical Conformance:** W3C RDF 1.1 and RDF 1.2 evaluate literal strings directly against XSD post-facet lexical spaces without XML pre-lexical whitespace trimming (`" 3 "^^xsd:int` and `"\u0000"^^xsd:string` are ill-typed). Every `XsdDatatype<T>` exposes `[start, end)` buffer-slice `isValidLexical`, `tryDecode`, `tryCanonicalize`, and `tryDecodeValueKey` with zero exception, substring, or `BigInt` allocations on invalid inputs.
* **Idiomatic Dart Types + Lossless Value Classes:** Maps lossless value spaces directly to `bool`, `int` (`<= 32`-bit), `BigInt` (`64`-bit and unbounded up to `4,096` digits), `double` (with single-step 24-bit `floatPtRound` on `xsd:float`), and `String`, introducing immutable custom classes (`XsdDecimal`, `XsdDuration`, `XsdDateTime`, `XsdDate`, `XsdTime`, `XsdGYear`, `XsdGYearMonth`, `XsdGMonth`, `XsdGMonthDay`, `XsdGDay`, `XsdBytes`) only where Dart SDK types lose data, discard timezone offsets, or lack value equality.
* **Cross-Datatype Value Identity (`XsdValueKey`):** Projects co-referent values (`"1"^^xsd:boolean` and `"true"^^xsd:boolean`; `"10"^^xsd:int`, `"10"^^xsd:integer`, and `"10.00"^^xsd:decimal`; `"P0M"^^xsd:yearMonthDuration` and `"PT0S"^^xsd:dayTimeDuration`; `NaN` with `NaN`) to equal keys while keeping `+0.0` vs. `-0.0` and disjoint primitive spaces (`decimal` vs. `double` even on `dart2js`, `string` vs. `anyURI`, `hexBinary` vs. `base64Binary`) distinct, and tests cross-datatype value membership via `XsdDatatype.containsValueKey`.

## Quick Start

```dart
import 'package:xsd/xsd.dart';

void main() {
  // 1. Checked dart:convert Codec<T, String> serialization & canonicalization:
  final amount = XsdDatatypes.decimal.decode('025.00');
  print(XsdDatatypes.decimal.encode(amount)); // 25

  // 2. Allocation-free [start, end) lexical validation on raw parser buffers:
  const turtleLine = '_:s _:p " 3 "^^xsd:int .';
  print(XsdDatatypes.int.isValidLexical(turtleLine, 8, 11)); // false

  // 3. Cross-datatype RDF 1.2 D-entailment value equivalence:
  final keys = <XsdValueKey>{
    XsdDatatypes.int.tryDecodeValueKey('10')!,
    XsdDatatypes.integer.tryDecodeValueKey('+010')!,
    XsdDatatypes.decimal.tryDecodeValueKey('10.00')!,
  };
  print(keys.length); // 1

  // 4. RDFS set-theoretic datatype subsumption, disjointness & membership:
  print(XsdDatatypes.unsignedByte.isValueSpaceSubsetOf(XsdDatatypes.short)); // true
  print(
    XsdDatatypes.nonNegativeInteger.isValueSpaceDisjointWith(
      XsdDatatypes.nonPositiveInteger,
    ),
  ); // false (intersect at {0})
  final decimal25 = XsdDatatypes.decimal.tryDecodeValueKey('25.0')!;
  print(XsdDatatypes.byte.containsValueKey(decimal25)); // true
}
```

## 39 RDF-Compatible XSD 1.1 Built-In Datatypes

All 39 datatypes from W3C RDF 1.2 Concepts Section 5.1 are registered on `XsdDatatypes` and `XsdIris` (`lowerCamelCase` Dart member name shown in parentheses where it differs from the XSD `localName`):

| Family | XSD `localName`s | Dart Type `T` |
| :--- | :--- | :--- |
| String & `anyURI` | `string`, `normalizedString`, `token`, `language`, `NMTOKEN` (`nmToken`), `Name` (`name`), `NCName` (`ncName`), `anyURI` (`anyUri`) | `String` |
| Boolean | `boolean` | `bool` |
| Decimal | `decimal` | `XsdDecimal` |
| 64-Bit / Unbounded Integers | `integer`, `long`, `nonNegativeInteger`, `unsignedLong`, `positiveInteger`, `nonPositiveInteger`, `negativeInteger` | `BigInt` |
| `<= 32`-Bit Integers | `int`, `short`, `byte`, `unsignedInt`, `unsignedShort`, `unsignedByte` | `int` |
| IEEE-754 Floats | `double`, `float` | `double` |
| Calendar & Partial Dates | `dateTime`, `dateTimeStamp` (`XsdDateTime`); `date` (`XsdDate`); `time` (`XsdTime`); `gYear` (`XsdGYear`); `gYearMonth` (`XsdGYearMonth`); `gMonth` (`XsdGMonth`); `gMonthDay` (`XsdGMonthDay`); `gDay` (`XsdGDay`) | Dedicated value classes |
| Durations | `duration`, `yearMonthDuration`, `dayTimeDuration` | `XsdDuration` |
| Binary | `hexBinary`, `base64Binary` | `XsdBytes` |

## Conformance & Interop Notes

* **XSD 1.1 §5.4 Implementation Bounds:** `XsdDecimal` and unbounded `BigInt` integer/duration codecs support up to `4,096` significant base-10 digits and fractional scale `0..4,096` (after stripping leading/trailing `'0'`s). Calendar `year` and `XsdDuration.months` support exact cross-runtime integers in `±(2^53 - 1)` (`±9,007,199,254,740,991`).
* **`xsd:anyURI` vs. `package:iri` & `xsd:language` vs. `rdf:langString`:** Per XSD 1.1 §3.3.17, `xsd:anyURI` validates XML 1.1 `Char*` without RFC 3987 URI grammar parsing (use `package:iri` for RFC 3987 IRI validation and resolution). Per XSD 1.1 §3.4.3, `xsd:language` validates `[a-zA-Z]{1,8}(-[a-zA-Z0-9]{1,8})*` with case-sensitive `xsd:string` value identity.
* **Guarded `dart:core` Conversions:** `XsdDateTime.tryToUtcDateTime()` / `toUtcDateTime()`, `XsdDuration.tryToDartDuration()` / `toDartDuration()`, and `XsdDecimal.toIntIfExact()` verify active-runtime precision (`dart2js` 53-bit integers and millisecond `DateTime` vs. `vm`/`dart2wasm` 64-bit integers and microsecond `DateTime`), returning `null` or throwing `UnsupportedError` when conversion would lose data. `XsdDateTime.fromDateTime()` throws `UnsupportedError` if a historical local `DateTime` carries sub-minute LMT timezone offset seconds.
* **Parser Memory Guidance on JavaScript (`dart2js` / V8):** When decoding `String` datatypes from multi-megabyte RDF document buffers via `decode(buffer, start, end)`, V8's `String.prototype.substring` may allocate a `SlicedString` retaining the parent `buffer`. Long-lived in-memory graph stores should materialize detached string copies when retaining parsed strings beyond the source buffer's lifetime.
