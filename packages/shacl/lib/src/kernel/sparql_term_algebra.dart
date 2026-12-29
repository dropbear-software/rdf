/// W3C SPARQL 1.2 term algebra, value ordering, Effective Boolean Value, and
/// SHACL datatype validation primitives.
///
/// Key invariants enforced by this library:
///
/// * **Cross-primitive numeric promotion without double-rounding:** Operands in
///   the XSD numeric family (`integer`, `decimal`, `float`, `double`) promote
///   along the SPARQL 1.2 §17.3 type ladder (`integer -> decimal -> float ->
///   double`). When comparing or combining `xsd:decimal` with `xsd:float` (with
///   no `xsd:double`), [XsdDecimal.toFloat32] and IEEE-754 binary32
///   quantization avoid intermediate binary64 double-rounding.
/// * **Disjoint non-numeric SPARQL value spaces:** Calendar and duration
///   comparisons execute strictly within matching SPARQL primitive spaces
///   (`dateTime`/`dateTimeStamp`, `date`, `time`, `yearMonthDuration`, and
///   `dayTimeDuration`). `yearMonthDuration` and `dayTimeDuration` compare
///   their `months` and `seconds` fields directly rather than calling
///   [XsdDuration.partialCompareTo], and [sparqlEquals] / [sparqlSameValue]
///   compare non-numeric, non-calendar recognized XSD datatypes via
///   [XsdDatatype.tryDecodeValueKey], keeping unused mixed-duration and
///   Gregorian-partial (`xsd:g*`) ordering tables out of compiled bundles.
/// * **Reasoner-free datatype validation:** [matchesShaclDatatype] validates
///   all `41` SPARQL 1.2 built-in datatypes (`39` [XsdDatatypes] codecs plus
///   `rdf:langString` and `rdf:dirLangString`) without importing
///   `package:rdf_dart/reasoner.dart`.
library;

import 'dart:typed_data';

import 'package:rdf_dart/rdf_dart.dart';

/// Base-10 radix constant (`10`) for decimal scaling and digit normalization.
final BigInt _ten = BigInt.from(10);

/// Base-5 factor (`5`) used in exact binary64-vs-decimal rational comparisons.
final BigInt _five = BigInt.from(5);

/// Chunk divisor (`10^9`) for fast trailing-zero stripping on [XsdDecimal]s.
final BigInt _tenPow9 = BigInt.from(1000000000);

/// Bit-shift multiplier (`2^32`) for assembling 53-bit IEEE-754 significands.
final BigInt _twoPow32 = BigInt.from(0x100000000);

/// Reusable single-element buffer for quantizing [double] values to IEEE-754
/// binary32 precision.
final Float32List _f32Scratch = Float32List(1);

/// Reusable 8-byte buffer for extracting IEEE-754 binary64 exponent and
/// significand bits.
final ByteData _f64BitsScratch = ByteData(8);

/// Quantizes a Dart binary64 [double] to IEEE-754 binary32 precision (overflowing
/// finite magnitudes above `kFloat32Max` to `±Infinity` per IEEE-754 binary32
/// arithmetic).
double _quantizeToFloat32(double value) {
  _f32Scratch[0] = value;
  return _f32Scratch[0];
}

/// SPARQL 1.2 §17.3 relational operator used by SHACL 1.2 Core value-range
/// (`sh:minExclusive`, `sh:minInclusive`, `sh:maxExclusive`, `sh:maxInclusive`),
/// property-pair (`sh:lessThan`, `sh:lessThanOrEquals`), and `sparql:*`
/// relational functions.
enum SparqlOrderOp {
  /// `<`
  lt,

  /// `<=`
  lte,

  /// `>`
  gt,

  /// `>=`
  gte,
}

/// Five-valued relational comparison result under SPARQL 1.2 §17.3.
enum SparqlCompareOutcome {
  /// Left term is strictly less than right term.
  less,

  /// Left and right terms are equal under SPARQL 1.2 §17.3 `<`/`<=`/`>=`.
  equal,

  /// Left term is strictly greater than right term.
  greater,

  /// Both terms are well-typed XSD numeric literals and at least one is
  /// IEEE-754 `NaN`.
  ///
  /// Under SPARQL 1.2 §17.3, `sparql:less-than` through
  /// `sparql:greater-than-or-equal` evaluate to `false` without raising a type
  /// error, and [satisfiesSparqlOrder] returns `false`.
  unorderedNaN,

  /// Terms cannot be ordered against one another under SPARQL 1.2 §17.3.
  ///
  /// Covers non-literals, ill-typed literals, disjoint primitive value spaces,
  /// and [XsdOrdering.indeterminate] calendar pairs; SHACL Core value-range
  /// constraints treat this outcome as non-conforming (`false`), whereas
  /// `sparql:*` relational functions surface an evaluation failure.
  incomparable,
}

/// Evaluates whether [outcome] satisfies relational operator [op].
bool satisfiesSparqlOrder(SparqlCompareOutcome outcome, SparqlOrderOp op) =>
    switch (op) {
      SparqlOrderOp.lt => outcome == SparqlCompareOutcome.less,
      SparqlOrderOp.lte =>
        outcome == SparqlCompareOutcome.less ||
            outcome == SparqlCompareOutcome.equal,
      SparqlOrderOp.gt => outcome == SparqlCompareOutcome.greater,
      SparqlOrderOp.gte =>
        outcome == SparqlCompareOutcome.greater ||
            outcome == SparqlCompareOutcome.equal,
    };

/// Pre-decoded SPARQL 1.2 §17.3 literal operand used for `O(1)` value-range
/// bound evaluation and `sh:lessThan` / `sh:lessThanOrEquals` comparisons.
sealed class CompiledRangeBound {
  const CompiledRangeBound._();

  /// Decodes [term] once into its SPARQL 1.2 §17.3 comparable representation.
  factory CompiledRangeBound.fromTerm(RdfTerm term) => _decodeOperand(term);

  /// Whether this bound can participate in at least one determinate SPARQL 1.2
  /// §17.3 `<`, `<=`, `>`, or `>=` comparison.
  ///
  /// Returns `false` for non-literals, ill-typed literals, `NaN`,
  /// language-tagged strings, `xsd:anyURI`, Gregorian partial dates (`xsd:g*`),
  /// and unprofiled `xsd:duration`.
  bool get isComparable =>
      this is! _IncomparableOperand && this is! _NumericNaNOperand;

  /// Compares runtime [valueNode] (on the left) against `this` bound (on the
  /// right), returning `valueNode ? this`.
  SparqlCompareOutcome compareLeftValue(RdfTerm valueNode) {
    if (this is _IncomparableOperand) {
      return SparqlCompareOutcome.incomparable;
    }
    final left = _decodeOperand(valueNode);
    if (left is _IncomparableOperand) {
      return SparqlCompareOutcome.incomparable;
    }
    return _compareDecodedOperands(left, this);
  }

  /// Evaluates `valueNode <op> this`.
  bool matchesValue(RdfTerm valueNode, SparqlOrderOp op) =>
      satisfiesSparqlOrder(compareLeftValue(valueNode), op);
}

/// Sentinel operand representing any term that cannot participate in SPARQL 1.2
/// §17.3 `<` / `>` ordering (non-literals, language-tagged strings, ill-typed
/// literals, or unmapped datatypes such as `xsd:gYear` or `xsd:duration`).
final class _IncomparableOperand extends CompiledRangeBound {
  const _IncomparableOperand() : super._();
}

/// Sentinel operand representing a well-typed IEEE-754 `xsd:float` or
/// `xsd:double` `NaN` literal (`unorderedNaN` against numeric operands and
/// `incomparable` against non-numeric operands).
final class _NumericNaNOperand extends CompiledRangeBound {
  const _NumericNaNOperand() : super._();
}

/// Decoded arbitrary-precision `xsd:decimal` (and derived `xsd:integer`)
/// operand.
final class _DecimalOperand extends CompiledRangeBound {
  const _DecimalOperand(this.value) : super._();

  /// Exact base-10 decimal value.
  final XsdDecimal value;
}

/// Decoded non-`NaN` IEEE-754 binary32 `xsd:float` operand (widened in a Dart
/// [double]).
final class _FloatOperand extends CompiledRangeBound {
  const _FloatOperand(this.value) : super._();

  /// Quantized finite or infinite binary32 value.
  final double value;
}

/// Decoded non-`NaN` IEEE-754 binary64 `xsd:double` operand.
final class _DoubleOperand extends CompiledRangeBound {
  const _DoubleOperand(this.value) : super._();

  /// Finite or infinite binary64 value.
  final double value;
}

/// Decoded `xsd:boolean` operand (`false < true`).
final class _BooleanOperand extends CompiledRangeBound {
  const _BooleanOperand(this.value) : super._();

  /// Decoded boolean value.
  final bool value;
}

/// Validated `xsd:string` (or XSD derived string subtype) operand ordered by
/// Unicode scalar code points.
final class _StringOperand extends CompiledRangeBound {
  const _StringOperand(this.lexicalForm) : super._();

  /// Validated XML 1.1 `Char*` lexical form.
  final String lexicalForm;
}

/// Decoded `xsd:dateTime` or `xsd:dateTimeStamp` operand.
final class _DateTimeOperand extends CompiledRangeBound {
  const _DateTimeOperand(this.value) : super._();

  /// Parsed calendar timestamp preserving optional timezone offset.
  final XsdDateTime value;
}

/// Decoded `xsd:date` operand.
final class _DateOperand extends CompiledRangeBound {
  const _DateOperand(this.value) : super._();

  /// Parsed calendar date preserving optional timezone offset.
  final XsdDate value;
}

/// Decoded `xsd:time` operand.
final class _TimeOperand extends CompiledRangeBound {
  const _TimeOperand(this.value) : super._();

  /// Parsed time-of-day preserving optional timezone offset.
  final XsdTime value;
}

/// Decoded totally ordered `xsd:yearMonthDuration` operand (`months` only).
final class _YearMonthDurationOperand extends CompiledRangeBound {
  const _YearMonthDurationOperand(this.months) : super._();

  /// Signed total months (`years * 12 + months`).
  final int months;
}

/// Decoded totally ordered `xsd:dayTimeDuration` operand (`seconds` only).
final class _DayTimeDurationOperand extends CompiledRangeBound {
  const _DayTimeDurationOperand(this.seconds) : super._();

  /// Signed total seconds (`days * 86400 + hours * 3600 + minutes * 60 + s`).
  final XsdDecimal seconds;
}

/// Shared singleton returned for all non-orderable RDF terms.
const _IncomparableOperand _incomparable = _IncomparableOperand();

/// Shared singleton returned for well-typed numeric `NaN` literals.
const _NumericNaNOperand _numericNaN = _NumericNaNOperand();

/// Compares two arbitrary RDF terms [left] and [right] according to W3C SPARQL
/// 1.2 §17.3 operator mapping rules.
SparqlCompareOutcome compareSparqlTerms(RdfTerm left, RdfTerm right) {
  final a = _decodeOperand(left);
  if (a is _IncomparableOperand) {
    return SparqlCompareOutcome.incomparable;
  }
  final b = _decodeOperand(right);
  if (b is _IncomparableOperand) {
    return SparqlCompareOutcome.incomparable;
  }
  return _compareDecodedOperands(a, b);
}

/// Evaluates `left <op> right` under W3C SPARQL 1.2 §17.3.
bool evaluateSparqlOrder(RdfTerm left, RdfTerm right, SparqlOrderOp op) =>
    satisfiesSparqlOrder(compareSparqlTerms(left, right), op);

/// Decodes [term] into a normalized [CompiledRangeBound] for SPARQL 1.2 §17.3
/// relational comparison, or returns [_incomparable] when [term] has no `<`/`>`
/// operator mapping.
CompiledRangeBound _decodeOperand(RdfTerm term) {
  if (term is! Literal) {
    return _incomparable;
  }
  // Language-tagged strings (`rdf:langString`, `rdf:dirLangString`) are not
  // ordered by `<` / `>` in SPARQL 1.2 §17.3.
  if (term.language != null) {
    return _incomparable;
  }

  final dtIri = term.datatype.value;
  final lex = term.lexicalForm;

  // Fast paths for the most common SPARQL primitive datatypes before general
  // `XsdDatatypes.byIri` lookup.
  if (dtIri == XsdIris.string) {
    return XsdDatatypes.string.isValidLexical(lex)
        ? _StringOperand(lex)
        : _incomparable;
  }
  if (dtIri == XsdIris.integer) {
    final dec = XsdDatatypes.integer.isValidLexical(lex)
        ? XsdDecimal.tryParse(lex)
        : null;
    return dec != null ? _DecimalOperand(dec) : _incomparable;
  }
  if (dtIri == XsdIris.decimal) {
    final dec = XsdDecimal.tryParse(lex);
    return dec != null ? _DecimalOperand(dec) : _incomparable;
  }
  if (dtIri == XsdIris.double) {
    final v = XsdDatatypes.double.tryDecode(lex);
    if (v == null) {
      return _incomparable;
    }
    return v.isNaN ? _numericNaN : _DoubleOperand(v);
  }
  if (dtIri == XsdIris.float) {
    final v = XsdDatatypes.float.tryDecode(lex);
    if (v == null) {
      return _incomparable;
    }
    return v.isNaN ? _numericNaN : _FloatOperand(v);
  }
  if (dtIri == XsdIris.boolean) {
    final v = XsdDatatypes.boolean.tryDecode(lex);
    return v != null ? _BooleanOperand(v) : _incomparable;
  }
  if (dtIri == XsdIris.dateTime) {
    final v = XsdDatatypes.dateTime.tryDecode(lex);
    return v != null ? _DateTimeOperand(v) : _incomparable;
  }
  if (dtIri == XsdIris.dateTimeStamp) {
    final v = XsdDatatypes.dateTimeStamp.tryDecode(lex);
    return v != null ? _DateTimeOperand(v) : _incomparable;
  }
  if (dtIri == XsdIris.date) {
    final v = XsdDatatypes.date.tryDecode(lex);
    return v != null ? _DateOperand(v) : _incomparable;
  }
  if (dtIri == XsdIris.time) {
    final v = XsdDatatypes.time.tryDecode(lex);
    return v != null ? _TimeOperand(v) : _incomparable;
  }
  if (dtIri == XsdIris.yearMonthDuration) {
    final v = XsdDatatypes.yearMonthDuration.tryDecode(lex);
    return v != null ? _YearMonthDurationOperand(v.months) : _incomparable;
  }
  if (dtIri == XsdIris.dayTimeDuration) {
    final v = XsdDatatypes.dayTimeDuration.tryDecode(lex);
    return v != null ? _DayTimeDurationOperand(v.seconds) : _incomparable;
  }

  final codec = XsdDatatypes.byIri(dtIri);
  if (codec == null) {
    return _incomparable;
  }

  // Derived XSD integer subtypes (`long`, `int`, `short`, `byte`, `unsigned*`,
  // `nonNegativeInteger`, `positiveInteger`, `nonPositiveInteger`,
  // `negativeInteger`) and derived XSD string subtypes (`normalizedString`,
  // `token`, `language`, `NMTOKEN`, `Name`, `NCName`).
  if (codec.isValueSpaceSubsetOf(XsdDatatypes.decimal)) {
    if (!codec.isValidLexical(lex)) {
      return _incomparable;
    }
    final dec = XsdDecimal.tryParse(lex);
    return dec != null ? _DecimalOperand(dec) : _incomparable;
  }
  if (codec.isValueSpaceSubsetOf(XsdDatatypes.string)) {
    return codec.isValidLexical(lex) ? _StringOperand(lex) : _incomparable;
  }

  // Remaining XSD primitives (`anyURI`, `hexBinary`, `base64Binary`,
  // `duration`, `gYear`, `gYearMonth`, `gMonth`, `gMonthDay`, `gDay`) have no
  // `<` / `>` operator mapping in SPARQL 1.2 §17.3.
  return _incomparable;
}

/// Compares two pre-decoded non-[_IncomparableOperand] bounds [left] and
/// [right] under W3C SPARQL 1.2 §17.3 operator mapping rules.
SparqlCompareOutcome _compareDecodedOperands(
  CompiledRangeBound left,
  CompiledRangeBound right,
) {
  // 1. Numeric family (decimal, float, double, NaN) with SPARQL 1.2 §17.3
  // promotion.
  if (_isNumericOperand(left) && _isNumericOperand(right)) {
    if (left is _NumericNaNOperand || right is _NumericNaNOperand) {
      return SparqlCompareOutcome.unorderedNaN;
    }
    if (left is _DecimalOperand && right is _DecimalOperand) {
      return _fromSign(left.value.compareTo(right.value));
    }
    if (left is _DoubleOperand || right is _DoubleOperand) {
      final a = _toFloat64(left);
      final b = _toFloat64(right);
      if (a.isNaN || b.isNaN) {
        return SparqlCompareOutcome.unorderedNaN;
      }
      return a < b
          ? SparqlCompareOutcome.less
          : (a > b ? SparqlCompareOutcome.greater : SparqlCompareOutcome.equal);
    }
    // At least one float and no double: promote decimal via single-step
    // XsdDecimal.toFloat32().
    final a = _toFloat32(left);
    final b = _toFloat32(right);
    if (a.isNaN || b.isNaN) {
      return SparqlCompareOutcome.unorderedNaN;
    }
    return a < b
        ? SparqlCompareOutcome.less
        : (a > b ? SparqlCompareOutcome.greater : SparqlCompareOutcome.equal);
  }

  // 2. Non-numeric families (strictly within identical SPARQL primitive space).
  return switch ((left, right)) {
    (_BooleanOperand(value: final a), _BooleanOperand(value: final b)) =>
      (!a && b)
          ? SparqlCompareOutcome.less
          : ((a && !b)
                ? SparqlCompareOutcome.greater
                : SparqlCompareOutcome.equal),
    (
      _StringOperand(lexicalForm: final a),
      _StringOperand(lexicalForm: final b),
    ) =>
      _fromSign(compareCodePoints(a, b)),
    (_DateTimeOperand(value: final a), _DateTimeOperand(value: final b)) =>
      _fromXsdOrdering(a.compareTimelineTo(b)),
    (_DateOperand(value: final a), _DateOperand(value: final b)) =>
      _fromXsdOrdering(a.compareTimelineTo(b)),
    (_TimeOperand(value: final a), _TimeOperand(value: final b)) =>
      _fromXsdOrdering(a.compareTimelineTo(b)),
    (
      _YearMonthDurationOperand(months: final a),
      _YearMonthDurationOperand(months: final b),
    ) =>
      _fromSign(a.compareTo(b)),
    (
      _DayTimeDurationOperand(seconds: final a),
      _DayTimeDurationOperand(seconds: final b),
    ) =>
      _fromSign(a.compareTo(b)),
    _ => SparqlCompareOutcome.incomparable,
  };
}

/// Whether [op] belongs to the SPARQL numeric promotion family (`decimal`,
/// `float`, `double`, or numeric `NaN`).
bool _isNumericOperand(CompiledRangeBound op) =>
    op is _DecimalOperand ||
    op is _FloatOperand ||
    op is _DoubleOperand ||
    op is _NumericNaNOperand;

/// Widens a numeric operand [op] to IEEE-754 binary64 [double].
double _toFloat64(CompiledRangeBound op) => switch (op) {
  _DoubleOperand(:final value) => value,
  _FloatOperand(:final value) => value,
  _DecimalOperand(:final value) => value.toDouble(),
  _ => double.nan,
};

/// Promotes a `float` or `decimal` operand [op] to IEEE-754 binary32 precision
/// using single-step [XsdDecimal.toFloat32] rounding.
double _toFloat32(CompiledRangeBound op) => switch (op) {
  _FloatOperand(:final value) => value,
  _DecimalOperand(:final value) => value.toFloat32(),
  _ => double.nan,
};

/// Maps a standard 3-way `compareTo` sign [cmp] (`< 0`, `0`, `> 0`) to a
/// [SparqlCompareOutcome].
SparqlCompareOutcome _fromSign(int cmp) => cmp < 0
    ? SparqlCompareOutcome.less
    : (cmp > 0 ? SparqlCompareOutcome.greater : SparqlCompareOutcome.equal);

/// Maps a four-valued [XsdOrdering] [ord] to [SparqlCompareOutcome]
/// (translating [XsdOrdering.indeterminate] to
/// [SparqlCompareOutcome.incomparable]).
SparqlCompareOutcome _fromXsdOrdering(XsdOrdering ord) => switch (ord) {
  XsdOrdering.less => SparqlCompareOutcome.less,
  XsdOrdering.equal => SparqlCompareOutcome.equal,
  XsdOrdering.greater => SparqlCompareOutcome.greater,
  XsdOrdering.indeterminate => SparqlCompareOutcome.incomparable,
};

// ============================================================================
// SPARQL 1.2 Numeric Promotion, XsdDecimal Algebra & XPath 3.1 fn:round
// ============================================================================

/// Decoded SPARQL 1.2 numeric operand normalized to one of the four SPARQL
/// result numeric types (`xsd:integer`, `xsd:decimal`, `xsd:float`, or
/// `xsd:double`).
sealed class SparqlNumericValue {
  const SparqlNumericValue();

  /// Whether this numeric value is IEEE-754 `NaN`.
  bool get isNaN;

  /// Converts this value to an [XsdDecimal] when in the integer/decimal family.
  XsdDecimal toXsdDecimal();

  /// Converts this value to IEEE-754 binary32 precision.
  double toFloat32();

  /// Converts this value to IEEE-754 binary64 precision.
  double toFloat64();
}

/// Decoded `xsd:integer` (or derived XSD integer subtype) numeric operand.
final class SparqlIntegerValue extends SparqlNumericValue {
  /// Creates a [SparqlIntegerValue] wrapping [value].
  const SparqlIntegerValue(this.value);

  /// Arbitrary-precision integer value (`<= 4,096` digits).
  final BigInt value;

  @override
  bool get isNaN => false;

  @override
  XsdDecimal toXsdDecimal() => XsdDecimal.fromBigInt(value);

  @override
  double toFloat32() => XsdDecimal.fromBigInt(value).toFloat32();

  @override
  double toFloat64() => XsdDecimal.fromBigInt(value).toDouble();
}

/// Decoded `xsd:decimal` numeric operand.
final class SparqlDecimalValue extends SparqlNumericValue {
  /// Creates a [SparqlDecimalValue] wrapping [value].
  const SparqlDecimalValue(this.value);

  /// Base-10 decimal value (`<= 4,096` significant digits).
  final XsdDecimal value;

  @override
  bool get isNaN => false;

  @override
  XsdDecimal toXsdDecimal() => value;

  @override
  double toFloat32() => value.toFloat32();

  @override
  double toFloat64() => value.toDouble();
}

/// Decoded IEEE-754 binary32 `xsd:float` numeric operand.
final class SparqlFloatValue extends SparqlNumericValue {
  /// Creates a [SparqlFloatValue] wrapping [value].
  const SparqlFloatValue(this.value);

  /// Binary32 floating-point value (including `NaN`, `±INF`, and `±0.0`).
  final double value;

  @override
  bool get isNaN => value.isNaN;

  @override
  XsdDecimal toXsdDecimal() => throw StateError('float is not decimal');

  @override
  double toFloat32() => value;

  @override
  double toFloat64() => value;
}

/// Decoded IEEE-754 binary64 `xsd:double` numeric operand.
final class SparqlDoubleValue extends SparqlNumericValue {
  /// Creates a [SparqlDoubleValue] wrapping [value].
  const SparqlDoubleValue(this.value);

  /// Binary64 floating-point value (including `NaN`, `±INF`, and `±0.0`).
  final double value;

  @override
  bool get isNaN => value.isNaN;

  @override
  XsdDecimal toXsdDecimal() => throw StateError('double is not decimal');

  @override
  double toFloat32() => _quantizeToFloat32(value);

  @override
  double toFloat64() => value;
}

/// Decodes [term] as a well-typed built-in XSD numeric literal (`xsd:integer`
/// and its `12` derived integer subtypes, `xsd:decimal`, `xsd:float`, or
/// `xsd:double`), or returns `null` when [term] is non-numeric or ill-typed.
SparqlNumericValue? decodeSparqlNumeric(RdfTerm term) {
  if (term is! Literal || term.language != null) {
    return null;
  }
  final dtIri = term.datatype.value;
  final lex = term.lexicalForm;
  if (dtIri == XsdIris.integer) {
    final v = XsdDatatypes.integer.tryDecode(lex);
    return v != null ? SparqlIntegerValue(v) : null;
  }
  if (dtIri == XsdIris.decimal) {
    final v = XsdDecimal.tryParse(lex);
    return v != null ? SparqlDecimalValue(v) : null;
  }
  if (dtIri == XsdIris.double) {
    final v = XsdDatatypes.double.tryDecode(lex);
    return v != null ? SparqlDoubleValue(v) : null;
  }
  if (dtIri == XsdIris.float) {
    final v = XsdDatatypes.float.tryDecode(lex);
    return v != null ? SparqlFloatValue(v) : null;
  }
  final subInt = term.tryDecode(XsdDatatypes.integer, allowSubtypes: true);
  return subInt != null ? SparqlIntegerValue(subInt) : null;
}

/// Encodes [numValue] into a canonical W3C XSD 1.1 [Literal], or returns `null`
/// if an integer or decimal result exceeds `4,096` base-10 digits.
Literal? encodeSparqlNumeric(SparqlNumericValue numValue) {
  switch (numValue) {
    case SparqlIntegerValue(:final value):
      if (!XsdDatatypes.integer.isValidValue(value)) {
        return null;
      }
      try {
        return Literal.bigInt(value);
      } on FormatException {
        return null;
      } on RangeError {
        return null;
      }
    case SparqlDecimalValue(:final value):
      try {
        return Literal.decimal(value);
      } on FormatException {
        return null;
      } on RangeError {
        return null;
      }
    case SparqlFloatValue(:final value):
      return Literal.fromXsd(_quantizeToFloat32(value), XsdDatatypes.float);
    case SparqlDoubleValue(:final value):
      return Literal.double(value);
  }
}

/// Strips trailing powers of `10` from `(unscaled, scale)` while `scale > 0`
/// prior to calling [XsdDecimal.fromUnscaled], returning `null` if the
/// resulting scale or significant digit count exceeds `4,096`.
XsdDecimal? _buildNormalizedXsdDecimal(BigInt unscaled, int scale) {
  if (unscaled == BigInt.zero) {
    return XsdDecimal.zero;
  }
  var v = unscaled;
  var s = scale;
  if (s > 0) {
    while (s >= 9 && v.remainder(_tenPow9) == BigInt.zero) {
      v = v ~/ _tenPow9;
      s -= 9;
    }
    while (s > 0 && v.remainder(_ten) == BigInt.zero) {
      v = v ~/ _ten;
      s -= 1;
    }
  }
  if (s < -XsdDecimal.maxScale || s > XsdDecimal.maxScale) {
    return null;
  }
  try {
    return XsdDecimal.fromUnscaled(v, s);
  } on RangeError {
    return null;
  } on FormatException {
    return null;
  }
}

/// Counts base-10 digits in non-negative [absVal] (`0` when `absVal == 0`).
int _decimalDigits(BigInt absVal) =>
    absVal == BigInt.zero ? 0 : absVal.toString().length;

/// Computes `a + b` in `XsdDecimal` value space, or `null` on `> 4,096`-digit
/// overflow.
XsdDecimal? addXsdDecimals(XsdDecimal a, XsdDecimal b) {
  if (a.isZero) {
    return b;
  }
  if (b.isZero) {
    return a;
  }
  final maxS = a.scale >= b.scale ? a.scale : b.scale;
  final ua = a.scale == maxS
      ? a.unscaledValue
      : a.unscaledValue * _ten.pow(maxS - a.scale);
  final ub = b.scale == maxS
      ? b.unscaledValue
      : b.unscaledValue * _ten.pow(maxS - b.scale);
  return _buildNormalizedXsdDecimal(ua + ub, maxS);
}

/// Computes `a - b` in `XsdDecimal` value space, or `null` on `> 4,096`-digit
/// overflow.
XsdDecimal? subtractXsdDecimals(XsdDecimal a, XsdDecimal b) =>
    addXsdDecimals(a, -b);

/// Computes `a * b` in `XsdDecimal` value space, or `null` on `> 4,096`-digit
/// or `> 4,096`-scale overflow.
XsdDecimal? multiplyXsdDecimals(XsdDecimal a, XsdDecimal b) {
  if (a.isZero || b.isZero) {
    return XsdDecimal.zero;
  }
  return _buildNormalizedXsdDecimal(
    a.unscaledValue * b.unscaledValue,
    a.scale + b.scale,
  );
}

/// Computes `a / b` in `XsdDecimal` value space with dynamic `>= 34`
/// significant-digit half-to-even rounding and trailing-zero stripping,
/// returning `null` on division by zero or `> 4,096`-digit overflow.
XsdDecimal? divideXsdDecimals(XsdDecimal a, XsdDecimal b) {
  if (b.isZero) {
    return null;
  }
  if (a.isZero) {
    return XsdDecimal.zero;
  }
  final absA = a.unscaledValue.abs();
  final absB = b.unscaledValue.abs();
  final estimatedIntDigits =
      (_decimalDigits(absA) - a.scale) - (_decimalDigits(absB) - b.scale);
  if (estimatedIntDigits > XsdDecimal.maxSignificantDigits) {
    return null;
  }

  final naturalScale = a.scale - b.scale;
  final sigScale = 34 - estimatedIntDigits;
  final rawTarget = naturalScale >= sigScale ? naturalScale : sigScale;
  final maxAllowedScale =
      XsdDecimal.maxScale - (estimatedIntDigits > 0 ? estimatedIntDigits : 0);
  final targetScale = rawTarget < 0
      ? 0
      : (rawTarget > maxAllowedScale ? maxAllowedScale : rawTarget);

  final shift = targetScale - naturalScale;
  final scaledNum = shift >= 0 ? absA * _ten.pow(shift) : absA;
  final scaledDen = shift < 0 ? absB * _ten.pow(-shift) : absB;

  var q = scaledNum ~/ scaledDen;
  final rem = scaledNum.remainder(scaledDen);
  final cmp = (rem + rem).compareTo(scaledDen);
  if (cmp > 0 || (cmp == 0 && q.isOdd)) {
    q += BigInt.one;
  }
  final isNeg = a.unscaledValue.isNegative != b.unscaledValue.isNegative;
  return _buildNormalizedXsdDecimal(isNeg ? -q : q, targetScale);
}

/// Computes XPath 3.1 `fn:ceiling` on [d].
XsdDecimal? ceilXsdDecimal(XsdDecimal d) {
  if (d.scale == 0) {
    return d;
  }
  final divisor = _ten.pow(d.scale);
  final trunc = d.unscaledValue ~/ divisor;
  final ceilInt = d.unscaledValue > BigInt.zero ? trunc + BigInt.one : trunc;
  return _buildNormalizedXsdDecimal(ceilInt, 0);
}

/// Computes XPath 3.1 `fn:floor` on [d].
XsdDecimal? floorXsdDecimal(XsdDecimal d) {
  if (d.scale == 0) {
    return d;
  }
  final divisor = _ten.pow(d.scale);
  final trunc = d.unscaledValue ~/ divisor;
  final floorInt = d.unscaledValue < BigInt.zero ? trunc - BigInt.one : trunc;
  return _buildNormalizedXsdDecimal(floorInt, 0);
}

/// Computes W3C XPath 3.1 §4.4.3 `fn:round` (half-toward-`+Infinity`:
/// `2.5 -> 3`, `-2.5 -> -2`, `-0.5 -> 0`) on [d].
XsdDecimal? roundXsdDecimal(XsdDecimal d) {
  if (d.scale == 0) {
    return d;
  }
  final divisor = _ten.pow(d.scale);
  final trunc = d.unscaledValue ~/ divisor;
  final floorInt = d.unscaledValue < BigInt.zero ? trunc - BigInt.one : trunc;
  final r = d.unscaledValue - floorInt * divisor;
  final roundedInt = (r + r) >= divisor ? floorInt + BigInt.one : floorInt;
  return _buildNormalizedXsdDecimal(roundedInt, 0);
}

/// Computes W3C XPath 3.1 §4.4.3 `fn:round` (half-toward-`+Infinity`) on an
/// IEEE-754 floating-point [value], preserving `NaN`, `±INF`, and `-0.0` (with
/// `-0.5 <= value < -0.0` rounding to `-0.0`).
double xpathRoundDouble(double value) {
  if (value.isNaN || value.isInfinite || value == 0.0) {
    return value;
  }
  if (value >= -0.5 && value < 0.0) {
    return -0.0;
  }
  if (value.abs() >= 4503599627370496.0) {
    return value;
  }
  final f = value.floorToDouble();
  final diff = value - f;
  final rounded = diff >= 0.5 ? f + 1.0 : f;
  return (rounded == 0.0 && value.isNegative) ? -0.0 : rounded;
}

/// Computes XPath 3.1 `fn:ceiling` on an IEEE-754 floating-point [value],
/// preserving `-0.0` on `(-1.0, -0.0]`.
double xpathCeilDouble(double value) {
  if (value.isNaN || value.isInfinite || value == 0.0) {
    return value;
  }
  final c = value.ceilToDouble();
  return (c == 0.0 && value.isNegative) ? -0.0 : c;
}

/// Computes XPath 3.1 `fn:floor` on an IEEE-754 floating-point [value],
/// preserving `-0.0`.
double xpathFloorDouble(double value) {
  if (value.isNaN || value.isInfinite || value == 0.0) {
    return value;
  }
  return value.floorToDouble();
}

/// Evaluates SPARQL 1.2 numeric `+` (`sparql:plus` / `shnex:sum`) with numeric
/// type promotion, returning `null` on non-numeric inputs or `> 4,096`-digit
/// overflow.
Literal? sparqlNumericAdd(RdfTerm left, RdfTerm right) {
  final a = decodeSparqlNumeric(left);
  final b = decodeSparqlNumeric(right);
  if (a == null || b == null) {
    return null;
  }
  if (a is SparqlIntegerValue && b is SparqlIntegerValue) {
    return encodeSparqlNumeric(SparqlIntegerValue(a.value + b.value));
  }
  if (a is SparqlDoubleValue || b is SparqlDoubleValue) {
    return encodeSparqlNumeric(
      SparqlDoubleValue(a.toFloat64() + b.toFloat64()),
    );
  }
  if (a is SparqlFloatValue || b is SparqlFloatValue) {
    return encodeSparqlNumeric(SparqlFloatValue(a.toFloat32() + b.toFloat32()));
  }
  final sum = addXsdDecimals(a.toXsdDecimal(), b.toXsdDecimal());
  return sum == null ? null : encodeSparqlNumeric(SparqlDecimalValue(sum));
}

/// Evaluates SPARQL 1.2 numeric `-` (`sparql:subtract`), returning `null` on
/// non-numeric inputs or `> 4,096`-digit overflow.
Literal? sparqlNumericSubtract(RdfTerm left, RdfTerm right) {
  final a = decodeSparqlNumeric(left);
  final b = decodeSparqlNumeric(right);
  if (a == null || b == null) {
    return null;
  }
  if (a is SparqlIntegerValue && b is SparqlIntegerValue) {
    return encodeSparqlNumeric(SparqlIntegerValue(a.value - b.value));
  }
  if (a is SparqlDoubleValue || b is SparqlDoubleValue) {
    return encodeSparqlNumeric(
      SparqlDoubleValue(a.toFloat64() - b.toFloat64()),
    );
  }
  if (a is SparqlFloatValue || b is SparqlFloatValue) {
    return encodeSparqlNumeric(SparqlFloatValue(a.toFloat32() - b.toFloat32()));
  }
  final diff = subtractXsdDecimals(a.toXsdDecimal(), b.toXsdDecimal());
  return diff == null ? null : encodeSparqlNumeric(SparqlDecimalValue(diff));
}

/// Evaluates SPARQL 1.2 numeric `*` (`sparql:multiply`), returning `null` on
/// non-numeric inputs or `> 4,096`-digit overflow.
Literal? sparqlNumericMultiply(RdfTerm left, RdfTerm right) {
  final a = decodeSparqlNumeric(left);
  final b = decodeSparqlNumeric(right);
  if (a == null || b == null) {
    return null;
  }
  if (a is SparqlIntegerValue && b is SparqlIntegerValue) {
    return encodeSparqlNumeric(SparqlIntegerValue(a.value * b.value));
  }
  if (a is SparqlDoubleValue || b is SparqlDoubleValue) {
    return encodeSparqlNumeric(
      SparqlDoubleValue(a.toFloat64() * b.toFloat64()),
    );
  }
  if (a is SparqlFloatValue || b is SparqlFloatValue) {
    return encodeSparqlNumeric(SparqlFloatValue(a.toFloat32() * b.toFloat32()));
  }
  final prod = multiplyXsdDecimals(a.toXsdDecimal(), b.toXsdDecimal());
  return prod == null ? null : encodeSparqlNumeric(SparqlDecimalValue(prod));
}

/// Evaluates SPARQL 1.2 numeric `/` (`sparql:divide`), promoting
/// `integer / integer` to `xsd:decimal` and returning `null` on non-numeric
/// inputs, integer/decimal division by zero, or `> 4,096`-digit overflow.
Literal? sparqlNumericDivide(RdfTerm left, RdfTerm right) {
  final a = decodeSparqlNumeric(left);
  final b = decodeSparqlNumeric(right);
  if (a == null || b == null) {
    return null;
  }
  if (a is SparqlDoubleValue || b is SparqlDoubleValue) {
    return encodeSparqlNumeric(
      SparqlDoubleValue(a.toFloat64() / b.toFloat64()),
    );
  }
  if (a is SparqlFloatValue || b is SparqlFloatValue) {
    return encodeSparqlNumeric(SparqlFloatValue(a.toFloat32() / b.toFloat32()));
  }
  final quot = divideXsdDecimals(a.toXsdDecimal(), b.toXsdDecimal());
  return quot == null ? null : encodeSparqlNumeric(SparqlDecimalValue(quot));
}

/// Evaluates SPARQL 1.2 unary `+` (`sparql:unary-plus`).
Literal? sparqlNumericUnaryPlus(RdfTerm term) {
  final v = decodeSparqlNumeric(term);
  return v == null ? null : encodeSparqlNumeric(v);
}

/// Evaluates SPARQL 1.2 unary `-` (`sparql:unary-minus`).
Literal? sparqlNumericUnaryMinus(RdfTerm term) {
  final v = decodeSparqlNumeric(term);
  if (v == null) {
    return null;
  }
  return switch (v) {
    SparqlIntegerValue(:final value) => encodeSparqlNumeric(
      SparqlIntegerValue(-value),
    ),
    SparqlDecimalValue(:final value) => encodeSparqlNumeric(
      SparqlDecimalValue(-value),
    ),
    SparqlFloatValue(:final value) => encodeSparqlNumeric(
      SparqlFloatValue(-value),
    ),
    SparqlDoubleValue(:final value) => encodeSparqlNumeric(
      SparqlDoubleValue(-value),
    ),
  };
}

/// Evaluates SPARQL 1.2 `ABS` (`sparql:abs`).
Literal? sparqlNumericAbs(RdfTerm term) {
  final v = decodeSparqlNumeric(term);
  if (v == null) {
    return null;
  }
  return switch (v) {
    SparqlIntegerValue(:final value) => encodeSparqlNumeric(
      SparqlIntegerValue(value.abs()),
    ),
    SparqlDecimalValue(:final value) => encodeSparqlNumeric(
      SparqlDecimalValue(value.abs()),
    ),
    SparqlFloatValue(:final value) => encodeSparqlNumeric(
      SparqlFloatValue(value.abs()),
    ),
    SparqlDoubleValue(:final value) => encodeSparqlNumeric(
      SparqlDoubleValue(value.abs()),
    ),
  };
}

/// Evaluates SPARQL 1.2 `CEIL` (`sparql:ceil`).
Literal? sparqlNumericCeil(RdfTerm term) {
  final v = decodeSparqlNumeric(term);
  if (v == null) {
    return null;
  }
  return switch (v) {
    SparqlIntegerValue() => encodeSparqlNumeric(v),
    SparqlDecimalValue(:final value) => switch (ceilXsdDecimal(value)) {
      final XsdDecimal c => encodeSparqlNumeric(SparqlDecimalValue(c)),
      null => null,
    },
    SparqlFloatValue(:final value) => encodeSparqlNumeric(
      SparqlFloatValue(xpathCeilDouble(value)),
    ),
    SparqlDoubleValue(:final value) => encodeSparqlNumeric(
      SparqlDoubleValue(xpathCeilDouble(value)),
    ),
  };
}

/// Evaluates SPARQL 1.2 `FLOOR` (`sparql:floor`).
Literal? sparqlNumericFloor(RdfTerm term) {
  final v = decodeSparqlNumeric(term);
  if (v == null) {
    return null;
  }
  return switch (v) {
    SparqlIntegerValue() => encodeSparqlNumeric(v),
    SparqlDecimalValue(:final value) => switch (floorXsdDecimal(value)) {
      final XsdDecimal f => encodeSparqlNumeric(SparqlDecimalValue(f)),
      null => null,
    },
    SparqlFloatValue(:final value) => encodeSparqlNumeric(
      SparqlFloatValue(xpathFloorDouble(value)),
    ),
    SparqlDoubleValue(:final value) => encodeSparqlNumeric(
      SparqlDoubleValue(xpathFloorDouble(value)),
    ),
  };
}

/// Evaluates SPARQL 1.2 `ROUND` (`sparql:round`) following XPath 3.1 `fn:round`
/// (half-toward-`+Infinity`).
Literal? sparqlNumericRound(RdfTerm term) {
  final v = decodeSparqlNumeric(term);
  if (v == null) {
    return null;
  }
  return switch (v) {
    SparqlIntegerValue() => encodeSparqlNumeric(v),
    SparqlDecimalValue(:final value) => switch (roundXsdDecimal(value)) {
      final XsdDecimal r => encodeSparqlNumeric(SparqlDecimalValue(r)),
      null => null,
    },
    SparqlFloatValue(:final value) => encodeSparqlNumeric(
      SparqlFloatValue(xpathRoundDouble(value)),
    ),
    SparqlDoubleValue(:final value) => encodeSparqlNumeric(
      SparqlDoubleValue(xpathRoundDouble(value)),
    ),
  };
}

// ============================================================================
// SPARQL 1.2 §17.4.1.2 Effective Boolean Value & §17.4.2.2 Equality
// ============================================================================

/// Computes the W3C SPARQL 1.2 §17.4.1.2 Effective Boolean Value of [term].
///
/// Returns `null` when [term] is not a boolean, string, or well-typed numeric
/// literal and therefore raises a SPARQL type error.
bool? effectiveBooleanValue(RdfTerm term) {
  if (term is! Literal) {
    return null;
  }
  if (term.language != null) {
    return term.lexicalForm.isNotEmpty;
  }
  final dtIri = term.datatype.value;
  if (dtIri == XsdIris.string) {
    return term.lexicalForm.isNotEmpty;
  }
  if (dtIri == XsdIris.boolean) {
    return XsdDatatypes.boolean.tryDecode(term.lexicalForm);
  }
  final numVal = decodeSparqlNumeric(term);
  if (numVal == null) {
    return null;
  }
  return switch (numVal) {
    SparqlIntegerValue(:final value) => value != BigInt.zero,
    SparqlDecimalValue(:final value) => !value.isZero,
    SparqlFloatValue(:final value) => !value.isNaN && value != 0.0,
    SparqlDoubleValue(:final value) => !value.isNaN && value != 0.0,
  };
}

/// Evaluates W3C SPARQL 1.2 `=` (`sparql:equals`, §17.4.1.7 `RDFterm-equal`)
/// between [left] and [right].
///
/// Returns `false` when comparing `NaN` with `NaN`, and returns `null` when
/// open-world value comparison raises a SPARQL type error (such as unmapped
/// datatypes on non-identical literals, ill-typed lexical forms, or
/// indeterminate calendar timezone offsets).
bool? sparqlEquals(RdfTerm left, RdfTerm right) =>
    _sparqlEqualTerms(left, right, nanEqualsNan: false);

/// Evaluates W3C SPARQL 1.2 `sameValue` (`sparql:sameValue`, §17.4.2.2) between
/// [left] and [right].
///
/// Follows the same value-space rules as [sparqlEquals] except that comparing
/// two numeric `NaN` literals returns `true`. Returns `null` when comparison
/// raises a SPARQL type error.
bool? sparqlSameValue(RdfTerm left, RdfTerm right) =>
    _sparqlEqualTerms(left, right, nanEqualsNan: true);

/// Iteratively compares [rootLeft] and [rootRight] (including nested
/// [TripleTerm] components) for SPARQL value equality in `O(1)` call-stack
/// space.
///
/// Evaluates all component pairs of a [TripleTerm] before returning `false` so
/// that a SPARQL type error (`null`) in any component takes precedence over a
/// mismatch in an earlier component.
bool? _sparqlEqualTerms(
  RdfTerm rootLeft,
  RdfTerm rootRight, {
  required bool nanEqualsNan,
}) {
  var allEqual = true;
  final stack = <(RdfTerm, RdfTerm)>[(rootLeft, rootRight)];

  while (stack.isNotEmpty) {
    final (a, b) = stack.removeLast();
    if (a is TripleTerm && b is TripleTerm) {
      // Evaluate all three component pairs iteratively on an O(1) stack so any
      // component SPARQL type error takes precedence over `false`.
      stack
        ..add((a.object, b.object))
        ..add((a.predicate, b.predicate))
        ..add((a.subject, b.subject));
      continue;
    }

    if (a is! Literal || b is! Literal) {
      if (a != b) {
        allEqual = false;
      }
      continue;
    }

    final litEq = _compareLiteralEquality(a, b, nanEqualsNan: nanEqualsNan);
    if (litEq == null) {
      return null;
    }
    if (!litEq) {
      allEqual = false;
    }
  }

  return allEqual;
}

/// Compares two [Literal] terms [a] and [b] under SPARQL 1.2 §17.4.1.7 /
/// §17.4.2.2 value-equality rules, returning `null` on a SPARQL type error.
bool? _compareLiteralEquality(
  Literal a,
  Literal b, {
  required bool nanEqualsNan,
}) {
  // Language-tagged literals (`rdf:langString` / `rdf:dirLangString`).
  if (a.language != null || b.language != null) {
    if (a.language != null && b.language != null) {
      return a == b;
    }
    final nonLang = a.language == null ? a : b;
    final codec = XsdDatatypes.byIri(nonLang.datatype.value);
    if (codec == null || !codec.isValidLexical(nonLang.lexicalForm)) {
      return null;
    }
    return false;
  }

  final codecA = XsdDatatypes.byIri(a.datatype.value);
  final codecB = XsdDatatypes.byIri(b.datatype.value);

  // (1) Identical unrecognized-datatype terms are equal.
  if (a == b && codecA == null) {
    return true;
  }
  // (2) Any unrecognized datatype on non-identical pairs or ill-typed
  // recognized literal raises a SPARQL type error.
  if (codecA == null ||
      codecB == null ||
      !codecA.isValidLexical(a.lexicalForm) ||
      !codecB.isValidLexical(b.lexicalForm)) {
    return null;
  }

  final spaceA = codecA.primitiveSpace;
  final spaceB = codecB.primitiveSpace;

  // (3) Numeric family (`decimal`/`integer`, `float`, `double`).
  if (_isNumericSpace(spaceA) && _isNumericSpace(spaceB)) {
    final numA = decodeSparqlNumeric(a)!;
    final numB = decodeSparqlNumeric(b)!;
    if (numA.isNaN && numB.isNaN) {
      return nanEqualsNan;
    }
    if (numA.isNaN || numB.isNaN) {
      return false;
    }
    if (numA is SparqlDoubleValue || numB is SparqlDoubleValue) {
      return numA.toFloat64() == numB.toFloat64();
    }
    if (numA is SparqlFloatValue || numB is SparqlFloatValue) {
      return numA.toFloat32() == numB.toFloat32();
    }
    return numA.toXsdDecimal() == numB.toXsdDecimal();
  }

  // (4) Calendar timeline spaces (`dateTime`, `date`, `time`).
  if (spaceA == spaceB) {
    if (spaceA == XsdPrimitiveSpace.dateTime) {
      final dtA = codecA.tryDecode(a.lexicalForm) as XsdDateTime;
      final dtB = codecB.tryDecode(b.lexicalForm) as XsdDateTime;
      return switch (dtA.compareTimelineTo(dtB)) {
        XsdOrdering.equal => true,
        XsdOrdering.less || XsdOrdering.greater => false,
        XsdOrdering.indeterminate => null,
      };
    }
    if (spaceA == XsdPrimitiveSpace.date) {
      final dA = codecA.tryDecode(a.lexicalForm) as XsdDate;
      final dB = codecB.tryDecode(b.lexicalForm) as XsdDate;
      return switch (dA.compareTimelineTo(dB)) {
        XsdOrdering.equal => true,
        XsdOrdering.less || XsdOrdering.greater => false,
        XsdOrdering.indeterminate => null,
      };
    }
    if (spaceA == XsdPrimitiveSpace.time) {
      final tA = codecA.tryDecode(a.lexicalForm) as XsdTime;
      final tB = codecB.tryDecode(b.lexicalForm) as XsdTime;
      return switch (tA.compareTimelineTo(tB)) {
        XsdOrdering.equal => true,
        XsdOrdering.less || XsdOrdering.greater => false,
        XsdOrdering.indeterminate => null,
      };
    }
  }

  // (5) All other recognized XSD datatypes (`hexBinary`, `base64Binary`,
  // `duration`, `g*`, `anyURI`, `boolean`, `string` subtypes, and disjoint
  // recognized primitive spaces) via XsdValueKey equality.
  if (spaceA != spaceB) {
    return false;
  }
  final keyA = codecA.tryDecodeValueKey(a.lexicalForm);
  final keyB = codecB.tryDecodeValueKey(b.lexicalForm);
  if (keyA == null || keyB == null) {
    return null;
  }
  return keyA == keyB;
}

/// Whether [space] belongs to the XSD numeric primitive family (`decimal`,
/// `float`, or `double`).
bool _isNumericSpace(XsdPrimitiveSpace space) =>
    space == XsdPrimitiveSpace.decimal ||
    space == XsdPrimitiveSpace.float ||
    space == XsdPrimitiveSpace.double;

// ============================================================================
// Transitive W3C SPARQL 1.2 §15.1 / §18.5.2 ORDER BY Total Comparator
// ============================================================================

/// Orders [left] and [right] (`null` = unbound) under a transitive total
/// extension of W3C SPARQL 1.2 §15.1 `ORDER BY`.
///
/// Shared by `shnex:orderBy`, `shnex:min`, and `shnex:max`. Orders term kinds
/// as `null` (unbound) `< BlankNode < IriTerm < Literal < TripleTerm`,
/// breaking [BlankNode] ties via [blankNodeId] and comparing nested
/// [TripleTerm] components iteratively in `O(1)` call-stack space.
int compareSparqlOrderBy(
  RdfTerm? left,
  RdfTerm? right, {
  required int Function(BlankNode) blankNodeId,
}) {
  if (identical(left, right)) {
    return 0;
  }
  final stack = <(RdfTerm?, RdfTerm?)>[(left, right)];
  while (stack.isNotEmpty) {
    final (a, b) = stack.removeLast();
    if (identical(a, b)) {
      continue;
    }
    if (a is TripleTerm && b is TripleTerm) {
      stack
        ..add((a.object, b.object))
        ..add((a.predicate, b.predicate))
        ..add((a.subject, b.subject));
      continue;
    }
    final cmp = _compareNonTripleOrderBy(a, b, blankNodeId);
    if (cmp != 0) {
      return cmp;
    }
  }
  return 0;
}

/// Returns the primary SPARQL 1.2 §15.1 `ORDER BY` rank for [term] (`0` for
/// unbound `null` through `4` for [TripleTerm]).
int _termKindRank(RdfTerm? term) => switch (term) {
  null => 0,
  BlankNode() => 1,
  IriTerm() => 2,
  Literal() => 3,
  TripleTerm() => 4,
};

/// Compares two non-(both-[TripleTerm]) operands [a] and [b] under SPARQL 1.2
/// §15.1 `ORDER BY`.
int _compareNonTripleOrderBy(
  RdfTerm? a,
  RdfTerm? b,
  int Function(BlankNode) blankNodeId,
) {
  final rankA = _termKindRank(a);
  final rankB = _termKindRank(b);
  if (rankA != rankB) {
    return rankA.compareTo(rankB);
  }
  return switch ((a, b)) {
    (null, null) => 0,
    (final BlankNode ba, final BlankNode bb) => blankNodeId(
      ba,
    ).compareTo(blankNodeId(bb)),
    (final IriTerm ia, final IriTerm ib) => compareCodePoints(
      ia.value,
      ib.value,
    ),
    (final Literal la, final Literal lb) => _compareLiteralsOrderBy(la, lb),
    _ => 0,
  };
}

/// Classified literal family rank and decoded value payload for
/// [compareSparqlOrderBy].
///
/// Sub-ranks establish a strict total partition across literal families:
/// `0` boolean `< 1` numeric `< 2` simpleString `< 3` langString `< 4`
/// dirLangString `< 5` dateTime `< 6` date `< 7` time `< 8` yearMonthDuration
/// `< 9` dayTimeDuration `< 10` otherLiteral.
final class _ClassifiedOrderLiteral {
  const _ClassifiedOrderLiteral(this.subRank, this.payload);

  /// Literal family sub-rank (`0..10`).
  final int subRank;

  /// Pre-decoded value for value-ordered sub-ranks, or `null` when lexical
  /// comparison suffices.
  final Object? payload;
}

/// Classifies [lit] into its [_ClassifiedOrderLiteral] family sub-rank and
/// decoded value payload for [compareSparqlOrderBy].
_ClassifiedOrderLiteral _classifyOrderLiteral(Literal lit) {
  if (lit.language != null) {
    return _ClassifiedOrderLiteral(lit.baseDirection != null ? 4 : 3, null);
  }
  final dtIri = lit.datatype.value;
  final lex = lit.lexicalForm;
  final codec = XsdDatatypes.byIri(dtIri);
  if (codec == null) {
    return const _ClassifiedOrderLiteral(10, null);
  }
  switch (codec.primitiveSpace) {
    case XsdPrimitiveSpace.boolean:
      final v = XsdDatatypes.boolean.tryDecode(lex);
      return v != null
          ? _ClassifiedOrderLiteral(0, v)
          : const _ClassifiedOrderLiteral(10, null);
    case XsdPrimitiveSpace.decimal:
    case XsdPrimitiveSpace.float:
    case XsdPrimitiveSpace.double:
      final numVal = decodeSparqlNumeric(lit);
      if (numVal != null) {
        return _ClassifiedOrderLiteral(1, numVal);
      }
      // `decodeSparqlNumeric` covers `xsd:integer` subtypes, `xsd:decimal`,
      // `xsd:float`, and `xsd:double`; ill-typed literals fall into
      // `otherLiteral`.
      return const _ClassifiedOrderLiteral(10, null);
    case XsdPrimitiveSpace.string:
      return codec.isValidLexical(lex)
          ? const _ClassifiedOrderLiteral(2, null)
          : const _ClassifiedOrderLiteral(10, null);
    case XsdPrimitiveSpace.dateTime:
      final v = codec.tryDecode(lex) as XsdDateTime?;
      return v != null
          ? _ClassifiedOrderLiteral(5, v)
          : const _ClassifiedOrderLiteral(10, null);
    case XsdPrimitiveSpace.date:
      final v = codec.tryDecode(lex) as XsdDate?;
      return v != null
          ? _ClassifiedOrderLiteral(6, v)
          : const _ClassifiedOrderLiteral(10, null);
    case XsdPrimitiveSpace.time:
      final v = codec.tryDecode(lex) as XsdTime?;
      return v != null
          ? _ClassifiedOrderLiteral(7, v)
          : const _ClassifiedOrderLiteral(10, null);
    case XsdPrimitiveSpace.duration:
      if (dtIri == XsdIris.yearMonthDuration) {
        final v = XsdDatatypes.yearMonthDuration.tryDecode(lex);
        return v != null
            ? _ClassifiedOrderLiteral(8, v.months)
            : const _ClassifiedOrderLiteral(10, null);
      }
      if (dtIri == XsdIris.dayTimeDuration) {
        final v = XsdDatatypes.dayTimeDuration.tryDecode(lex);
        return v != null
            ? _ClassifiedOrderLiteral(9, v.seconds)
            : const _ClassifiedOrderLiteral(10, null);
      }
      return const _ClassifiedOrderLiteral(10, null);
    case XsdPrimitiveSpace.anyUri:
    case XsdPrimitiveSpace.hexBinary:
    case XsdPrimitiveSpace.base64Binary:
    case XsdPrimitiveSpace.gYear:
    case XsdPrimitiveSpace.gYearMonth:
    case XsdPrimitiveSpace.gMonth:
    case XsdPrimitiveSpace.gMonthDay:
    case XsdPrimitiveSpace.gDay:
      return const _ClassifiedOrderLiteral(10, null);
  }
}

/// Compares two [Literal] terms [a] and [b] deterministically across all
/// literal families for [compareSparqlOrderBy].
int _compareLiteralsOrderBy(Literal a, Literal b) {
  if (a == b && a.lexicalForm == b.lexicalForm) {
    return 0;
  }
  final ca = _classifyOrderLiteral(a);
  final cb = _classifyOrderLiteral(b);
  if (ca.subRank != cb.subRank) {
    return ca.subRank.compareTo(cb.subRank);
  }

  switch (ca.subRank) {
    case 0: // boolean
      final va = ca.payload as bool;
      final vb = cb.payload as bool;
      if (va != vb) {
        return va ? 1 : -1;
      }
      return _tieBreakDatatypeAndLexical(a, b);
    case 1: // numeric
      final na = ca.payload as SparqlNumericValue;
      final nb = cb.payload as SparqlNumericValue;
      final numCmp = _compareOrderNumericsReal(na, nb);
      if (numCmp != 0) {
        return numCmp;
      }
      return _tieBreakDatatypeAndLexical(a, b);
    case 2: // simpleString (including derived xsd:string subtypes)
      final lexCmp = compareCodePoints(a.lexicalForm, b.lexicalForm);
      if (lexCmp != 0) {
        return lexCmp;
      }
      return compareCodePoints(a.datatype.value, b.datatype.value);
    case 3: // langString
    case 4: // dirLangString
      final lexCmp = compareCodePoints(a.lexicalForm, b.lexicalForm);
      if (lexCmp != 0) {
        return lexCmp;
      }
      final langA = a.language!.value;
      final langB = b.language!.value;
      final langCi = compareCodePoints(
        langA.toLowerCase(),
        langB.toLowerCase(),
      );
      if (langCi != 0) {
        return langCi;
      }
      final dirA = a.baseDirection?.name ?? '';
      final dirB = b.baseDirection?.name ?? '';
      final dirCmp = dirA.compareTo(dirB);
      if (dirCmp != 0) {
        return dirCmp;
      }
      final dtCmp = compareCodePoints(a.datatype.value, b.datatype.value);
      if (dtCmp != 0) {
        return dtCmp;
      }
      return compareCodePoints(langA, langB);
    case 5: // dateTime / dateTimeStamp (imputed UTC timeline)
      final da = ca.payload as XsdDateTime;
      final db = cb.payload as XsdDateTime;
      final impA = da.timezoneOffsetMinutes != null
          ? da
          : XsdDateTime(
              da.year,
              da.month,
              da.day,
              da.hour,
              da.minute,
              da.second,
              0,
            );
      final impB = db.timezoneOffsetMinutes != null
          ? db
          : XsdDateTime(
              db.year,
              db.month,
              db.day,
              db.hour,
              db.minute,
              db.second,
              0,
            );
      final ord = impA.compareTimelineTo(impB);
      if (ord == XsdOrdering.less) {
        return -1;
      }
      if (ord == XsdOrdering.greater) {
        return 1;
      }
      return _tieBreakCalendar(
        da.timezoneOffsetMinutes,
        db.timezoneOffsetMinutes,
        a,
        b,
      );
    case 6: // date (imputed UTC timeline)
      final da = ca.payload as XsdDate;
      final db = cb.payload as XsdDate;
      final impA = da.timezoneOffsetMinutes != null
          ? da
          : XsdDate(da.year, da.month, da.day, timezoneOffsetMinutes: 0);
      final impB = db.timezoneOffsetMinutes != null
          ? db
          : XsdDate(db.year, db.month, db.day, timezoneOffsetMinutes: 0);
      final ord = impA.compareTimelineTo(impB);
      if (ord == XsdOrdering.less) {
        return -1;
      }
      if (ord == XsdOrdering.greater) {
        return 1;
      }
      return _tieBreakCalendar(
        da.timezoneOffsetMinutes,
        db.timezoneOffsetMinutes,
        a,
        b,
      );
    case 7: // time (imputed UTC timeline)
      final ta = ca.payload as XsdTime;
      final tb = cb.payload as XsdTime;
      final impA = ta.timezoneOffsetMinutes != null
          ? ta
          : XsdTime(ta.hour, ta.minute, ta.second, 0);
      final impB = tb.timezoneOffsetMinutes != null
          ? tb
          : XsdTime(tb.hour, tb.minute, tb.second, 0);
      final ord = impA.compareTimelineTo(impB);
      if (ord == XsdOrdering.less) {
        return -1;
      }
      if (ord == XsdOrdering.greater) {
        return 1;
      }
      return _tieBreakCalendar(
        ta.timezoneOffsetMinutes,
        tb.timezoneOffsetMinutes,
        a,
        b,
      );
    case 8: // yearMonthDuration
      final ma = ca.payload as int;
      final mb = cb.payload as int;
      final cmp = ma.compareTo(mb);
      return cmp != 0 ? cmp : _tieBreakDatatypeAndLexical(a, b);
    case 9: // dayTimeDuration
      final sa = ca.payload as XsdDecimal;
      final sb = cb.payload as XsdDecimal;
      final cmp = sa.compareTo(sb);
      return cmp != 0 ? cmp : _tieBreakDatatypeAndLexical(a, b);
    default: // 10: otherLiteral
      return _tieBreakDatatypeAndLexical(a, b);
  }
}

/// Breaks ties between calendar literals [a] and [b] that map to the same
/// imputed UTC instant by timezone presence, timezone offset (`tzA`, `tzB`),
/// datatype IRI, and lexical form.
int _tieBreakCalendar(int? tzA, int? tzB, Literal a, Literal b) {
  final zonedA = tzA != null ? 1 : 0;
  final zonedB = tzB != null ? 1 : 0;
  if (zonedA != zonedB) {
    return zonedA.compareTo(zonedB);
  }
  final tzCmp = (tzA ?? 0).compareTo(tzB ?? 0);
  if (tzCmp != 0) {
    return tzCmp;
  }
  return _tieBreakDatatypeAndLexical(a, b);
}

/// Breaks ties between value-equal literals [a] and [b] by datatype IRI and
/// then lexical form in Unicode code-point order.
int _tieBreakDatatypeAndLexical(Literal a, Literal b) {
  final dtCmp = compareCodePoints(a.datatype.value, b.datatype.value);
  if (dtCmp != 0) {
    return dtCmp;
  }
  return compareCodePoints(a.lexicalForm, b.lexicalForm);
}

/// Exact real-line weak order across `NaN < -INF < finite reals < +INF`
/// avoiding `double` rounding precision loss between large `XsdDecimal`s and
/// IEEE-754 floats so `List.sort` transitivity holds unconditionally.
int _compareOrderNumericsReal(SparqlNumericValue a, SparqlNumericValue b) {
  final aNaN = a.isNaN;
  final bNaN = b.isNaN;
  if (aNaN || bNaN) {
    return aNaN == bNaN ? 0 : (aNaN ? -1 : 1);
  }
  final aIsFloat = a is SparqlFloatValue || a is SparqlDoubleValue;
  final bIsFloat = b is SparqlFloatValue || b is SparqlDoubleValue;
  if (!aIsFloat && !bIsFloat) {
    return a.toXsdDecimal().compareTo(b.toXsdDecimal());
  }
  if (aIsFloat && bIsFloat) {
    final fa = a.toFloat64();
    final fb = b.toFloat64();
    if (fa == fb) {
      // Collapse -0.0 and +0.0 into one primary equivalence class so tie-break
      // orders them deterministically without violating cross-decimal equality.
      return 0;
    }
    return fa < fb ? -1 : 1;
  }
  if (aIsFloat) {
    return _compareFiniteOrInfDoubleWithDecimal(
      a.toFloat64(),
      b.toXsdDecimal(),
    );
  }
  return -_compareFiniteOrInfDoubleWithDecimal(b.toFloat64(), a.toXsdDecimal());
}

/// Compares non-`NaN` IEEE-754 binary64 [dbl] against [dec] in exact rational
/// value space (`sig53 * 2^exp2` vs. `unscaled * 10^-scale`).
int _compareFiniteOrInfDoubleWithDecimal(double dbl, XsdDecimal dec) {
  if (dbl.isInfinite) {
    return dbl.isNegative ? -1 : 1;
  }
  if (dbl == 0.0) {
    return 0.compareTo(dec.unscaledValue.sign);
  }
  final signDbl = dbl < 0.0 ? -1 : 1;
  final signDec = dec.unscaledValue.sign;
  if (signDbl != signDec) {
    return signDbl.compareTo(signDec);
  }

  _f64BitsScratch.setFloat64(0, dbl.abs(), Endian.big);
  final hi = _f64BitsScratch.getUint32(0, Endian.big);
  final lo = _f64BitsScratch.getUint32(4, Endian.big);
  final biasedExp = (hi ~/ 0x100000) & 0x7FF;
  final hiMant = hi & 0xFFFFF;
  final sig53 = biasedExp == 0
      ? BigInt.from(hiMant) * _twoPow32 + BigInt.from(lo)
      : BigInt.from(0x100000 + hiMant) * _twoPow32 + BigInt.from(lo);
  final exp2 = (biasedExp == 0 ? 1 : biasedExp) - 1075;

  // Compare `sig53 * 2^exp2` vs `|dec.unscaledValue| * 2^-scale * 5^-scale`
  // -> `sig53 * 5^scale * 2^max(0, exp2 + scale)` vs
  //    `|dec.unscaledValue| * 2^max(0, -(exp2 + scale))`.
  final shift2 = exp2 + dec.scale;
  var lhs = dec.scale == 0 ? sig53 : sig53 * _five.pow(dec.scale);
  var rhs = dec.unscaledValue.abs();
  if (shift2 > 0) {
    lhs = lhs << shift2;
  } else if (shift2 < 0) {
    rhs = rhs << (-shift2);
  }
  return signDbl * lhs.compareTo(rhs);
}

// ============================================================================
// String, Code-Point, Language-Range, and Datatype Helpers
// ============================================================================

/// Orders [a] and [b] by Unicode scalar value (code-point order) rather than
/// UTF-16 code-unit order, sorting BMP `U+E000..U+FFFF` before supplementary
/// planes `U+10000..U+10FFFF`.
int compareCodePoints(String a, String b) {
  if (identical(a, b)) {
    return 0;
  }
  final minLen = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < minLen; i++) {
    var ca = a.codeUnitAt(i);
    var cb = b.codeUnitAt(i);
    if (ca == cb) {
      continue;
    }
    if (ca >= 0xD800 || cb >= 0xD800) {
      if (ca >= 0xD800) {
        ca += ca <= 0xDFFF ? 0x2000 : -0x0800;
      }
      if (cb >= 0xD800) {
        cb += cb <= 0xDFFF ? 0x2000 : -0x0800;
      }
    }
    return ca < cb ? -1 : 1;
  }
  return a.length.compareTo(b.length);
}

/// Counts Unicode scalar values (SPARQL `STRLEN`) in [text] in `O(N)` without
/// allocating a `Runes` list.
int countUnicodeCodePoints(String text) {
  var count = 0;
  var i = 0;
  final len = text.length;
  while (i < len) {
    final cu = text.codeUnitAt(i);
    if (cu >= 0xD800 && cu <= 0xDBFF && i + 1 < len) {
      final next = text.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        count++;
        i += 2;
        continue;
      }
    }
    count++;
    i++;
  }
  return count;
}

/// Projects [term] to its SPARQL `STR()` string representation (`IriTerm.value`
/// or `Literal.lexicalForm`), or returns `null` for [BlankNode] and
/// [TripleTerm].
String? sparqlStringValue(RdfTerm term) => switch (term) {
  IriTerm(:final value) => value,
  Literal(:final lexicalForm) => lexicalForm,
  BlankNode() || TripleTerm() => null,
};

/// Computes SPARQL `STRLEN(STR(term))` in Unicode scalar code points, or
/// returns `null` for [BlankNode] and [TripleTerm].
int? sparqlStringLength(RdfTerm term) {
  final str = sparqlStringValue(term);
  return str == null ? null : countUnicodeCodePoints(str);
}

/// Evaluates RFC 4647 §3.3.1 Basic Filtering (`SPARQL langMatches`) for
/// `sh:languageIn` (SHACL 1.2 Core §6.10.4.5) and `sparql:langMatches`.
bool matchesLanguageRange(String languageTag, String range) {
  if (range == '*') {
    return languageTag.isNotEmpty;
  }
  if (range.isEmpty || languageTag.length < range.length) {
    return false;
  }
  for (var i = 0; i < range.length; i++) {
    final a = _asciiLower(languageTag.codeUnitAt(i));
    final b = _asciiLower(range.codeUnitAt(i));
    if (a != b) {
      return false;
    }
  }
  return languageTag.length == range.length ||
      languageTag.codeUnitAt(range.length) == 0x2D; // '-'
}

/// Converts an ASCII uppercase letter [cu] (`'A'..'Z'`) to lowercase, leaving
/// all other code units unchanged.
int _asciiLower(int cu) => (cu >= 0x41 && cu <= 0x5A) ? (cu | 0x20) : cu;

/// Evaluates W3C SHACL 1.2 Core §6.10.1.2 `sh:datatype` conformance for
/// [valueNode] against [expectedDatatype].
///
/// Validates lexical forms across all `41` SPARQL 1.2 built-in datatypes (`39`
/// XSD 1.1 codecs, `rdf:langString`, and `rdf:dirLangString`) and checks
/// datatype IRI equality for custom or non-SPARQL datatypes (such as
/// `rdf:JSON`).
bool matchesShaclDatatype(RdfTerm valueNode, IriTerm expectedDatatype) {
  if (valueNode is! Literal || valueNode.datatype != expectedDatatype) {
    return false;
  }
  if (expectedDatatype == Rdf.langString) {
    return valueNode.language != null &&
        valueNode.language!.value.isNotEmpty &&
        valueNode.baseDirection == null;
  }
  if (expectedDatatype == Rdf.dirLangString) {
    return valueNode.language != null &&
        valueNode.language!.value.isNotEmpty &&
        valueNode.baseDirection != null;
  }
  final xsdCodec = XsdDatatypes.byIri(expectedDatatype.value);
  if (xsdCodec != null) {
    return xsdCodec.isValidLexical(valueNode.lexicalForm);
  }
  return true;
}
