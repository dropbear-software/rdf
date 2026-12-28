/// W3C SPARQL 1.2 §17.3 relational term algebra (`<`, `<=`, `>`, `>=`),
/// pre-decoded value-range bounds ([CompiledRangeBound]), Unicode code-point
/// ordering ([compareCodePoints]), BCP-47 language filtering
/// ([matchesLanguageRange]), and `41`-datatype SHACL lexical validation
/// ([matchesShaclDatatype]).
///
/// Key architectural boundaries enforced in this kernel:
///
/// * **Cross-primitive numeric promotion without double-rounding:** Operands in
///   the XSD numeric family (`decimal`/`integer`, `float`, `double`) promote
///   along the SPARQL 1.2 §17.3 type ladder (`decimal -> float -> double`).
///   When comparing `xsd:decimal` with `xsd:float` (and no `xsd:double`),
///   [XsdDecimal.toFloat32] performs single-step 24-bit IEEE-754 ties-to-even
///   rounding instead of intermediate 64-bit `double` rounding.
/// * **Disjoint non-numeric SPARQL families & web DCE:** Calendar and duration
///   comparisons execute strictly within matching SPARQL primitive spaces
///   (`dateTime`/`dateTimeStamp`, `date`, `time`, `yearMonthDuration`, and
///   `dayTimeDuration`). `yearMonthDuration` and `dayTimeDuration` compare
///   their `months` and `seconds` fields directly rather than calling
///   [XsdDuration.partialCompareTo], allowing `dart2js` and `dart2wasm` to
///   dead-code-eliminate 4-baseline mixed-duration and Gregorian-partial (`g*`)
///   ordering tables.
/// * **Reasoner-free datatype validation:** [matchesShaclDatatype] validates
///   all `41` SPARQL 1.2 built-in datatypes (`39` [XsdDatatypes] codecs plus
///   `rdf:langString` and `rdf:dirLangString`) without importing
///   `package:rdf_dart/reasoner.dart`.
library;

import 'package:rdf_dart/rdf_dart.dart';

/// SPARQL 1.2 §17.3 relational operator used by SHACL 1.2 Core value-range
/// (`sh:minExclusive`, `sh:minInclusive`, `sh:maxExclusive`, `sh:maxInclusive`)
/// and property-pair (`sh:lessThan`, `sh:lessThanOrEquals`) constraints.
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

/// Four-valued relational comparison result under SPARQL 1.2 §17.3.
enum SparqlCompareOutcome {
  /// Left term is strictly less than right term.
  less,

  /// Left and right terms are equal under SPARQL 1.2 §17.3 `<`/`<=`/`>=`.
  equal,

  /// Left term is strictly greater than right term.
  greater,

  /// Terms are incomparable (type error, non-literal, ill-typed literal, `NaN`,
  /// or `XsdOrdering.indeterminate`), causing all `<`/`<=`/`>`/`>=` tests in
  /// SHACL to evaluate to `false` (a constraint violation).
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

  /// Whether this bound itself can participate in at least one determinate
  /// SPARQL 1.2 §17.3 `<`/`<=`/`>`/`>=` comparison (`false` for non-literals,
  /// ill-typed literals, `NaN`, language-tagged strings, `xsd:anyURI`, `xsd:g*`,
  /// or general `xsd:duration`).
  bool get isComparable => this is! _IncomparableOperand;

  /// Compares runtime [valueNode] (on the left) against `this` bound (on the
  /// right), returning `valueNode ? this`.
  SparqlCompareOutcome compareLeftValue(RdfTerm valueNode) {
    if (this is _IncomparableOperand) {
      return SparqlCompareOutcome.incomparable;
    }
    final left = _decodeOperand(valueNode);
    return _compareDecodedOperands(left, this);
  }

  /// Evaluates `valueNode <op> this`.
  bool matchesValue(RdfTerm valueNode, SparqlOrderOp op) =>
      satisfiesSparqlOrder(compareLeftValue(valueNode), op);
}

/// Sentinel operand representing any term that cannot participate in SPARQL 1.2
/// §17.3 `<` / `>` ordering (non-literals, language-tagged strings, ill-typed
/// literals, `NaN`, or unmapped datatypes such as `xsd:gYear` or `xsd:duration`).
final class _IncomparableOperand extends CompiledRangeBound {
  const _IncomparableOperand() : super._();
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
    return (v != null && !v.isNaN) ? _DoubleOperand(v) : _incomparable;
  }
  if (dtIri == XsdIris.float) {
    final v = XsdDatatypes.float.tryDecode(lex);
    return (v != null && !v.isNaN) ? _FloatOperand(v) : _incomparable;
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
  // 1. Numeric family (decimal, float, double) with SPARQL 1.2 §17.3 promotion.
  if (_isNumericOperand(left) && _isNumericOperand(right)) {
    if (left is _DecimalOperand && right is _DecimalOperand) {
      return _fromSign(left.value.compareTo(right.value));
    }
    if (left is _DoubleOperand || right is _DoubleOperand) {
      final a = _toFloat64(left);
      final b = _toFloat64(right);
      if (a.isNaN || b.isNaN) {
        return SparqlCompareOutcome.incomparable;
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
      return SparqlCompareOutcome.incomparable;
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
/// `float`, or `double`).
bool _isNumericOperand(CompiledRangeBound op) =>
    op is _DecimalOperand || op is _FloatOperand || op is _DoubleOperand;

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

/// Orders [a] and [b] by Unicode scalar value (code-point order) rather than
/// UTF-16 code-unit order, sorting BMP `U+E000..U+FFFF` before supplementary
/// planes `U+10000..U+10FFFF`.
///
/// In raw UTF-16, supplementary characters begin with a high surrogate in
/// `0xD800..0xDBFF`, which compares numerically *below* BMP Private Use /
/// Specials code units in `0xE000..0xFFFF`. Adding `+0x2000` to surrogates
/// (`0xD800..0xDFFF` -> `0xF800..0xFFFF`) and `-0x0800` to `0xE000..0xFFFF`
/// (`-> 0xD800..0xF7FF`) restores exact Unicode code-point order in `O(1)` at
/// the first differing UTF-16 index without decoding surrogate pairs.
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
/// `sh:languageIn` (SHACL 1.2 Core §6.10.4.5).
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
/// [valueNode] against [expectedDatatype] across all `41` SPARQL 1.2 built-in
/// datatypes (`39` XSD 1.1 codecs, `rdf:langString`, and `rdf:dirLangString`)
/// plus IRI equality on non-SPARQL datatypes (such as `rdf:JSON`).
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
