part of '../model.dart';

const bool _kIsJsNumbers = identical(1, 1.0);
const core.int _kMaxSafeJsInt = 9007199254740991;

/// Syntactic W3C RDF 1.2 literal (Concepts §3.4) consisting of a [lexicalForm],
/// [datatype], optional [language], and optional [baseDirection].
///
/// Equality ([==]) implements RDF 1.2 Literal Term Equality: exact Unicode
/// code-point comparison on [lexicalForm] and [datatype], ASCII
/// case-insensitive comparison on [language], and exact equality on
/// [baseDirection]—preserving `"1"^^xsd:integer != "01"^^xsd:integer` while
/// equating `"chat"@fr == "chat"@FR`.
///
/// Note on JavaScript runtimes (`dart2js` / V8): if [lexicalForm] was sliced
/// out of a multi-megabyte document buffer via `String.substring`, V8 may
/// retain a `SlicedString` reference to the parent buffer when stored in
/// long-lived graph collections; pass detached strings when retaining parsed
/// literals beyond the source buffer's lifetime.
final class Literal extends RdfTerm {
  /// Unicode scalar string representation of the literal's lexical form.
  final String lexicalForm;

  /// Datatype IRI (`xsd:string` for simple strings, `rdf:langString` for
  /// non-directional language-tagged strings, and `rdf:dirLangString` for
  /// directional language-tagged strings).
  final IriTerm datatype;

  /// Non-null iff [datatype] is `rdf:langString` or `rdf:dirLangString`.
  final LanguageTag? language;

  /// Non-null iff [datatype] is `rdf:dirLangString`.
  final BaseDirection? baseDirection;

  const Literal._(
    this.lexicalForm,
    this.datatype,
    this.language,
    this.baseDirection,
  );

  /// Creates a syntactic typed literal with [lexicalForm] and [datatype].
  ///
  /// Throws [FormatException] if [lexicalForm] contains unpaired UTF-16
  /// surrogates, or if [datatype] is `rdf:langString` or `rdf:dirLangString`
  /// (use [Literal.lang] or [Literal.langString] instead).
  factory Literal.typed(String lexicalForm, IriTerm datatype) {
    final dtVal = datatype.value;
    if (dtVal == RdfIris.langString || dtVal == RdfIris.dirLangString) {
      throw buildFormatException(
        'Literal.typed cannot use $dtVal without a language tag; '
        'use Literal.lang instead',
        lexicalForm,
        0,
        lexicalForm.length,
      );
    }
    _checkLexicalSurrogates(lexicalForm);
    return Literal._(lexicalForm, datatype, null, null);
  }

  /// Creates a simple `xsd:string` literal from [lexicalForm] (accepting any
  /// Unicode scalar values, including `U+0000` and `U+FFFE..U+FFFF`).
  ///
  /// Throws [FormatException] if [lexicalForm] contains unpaired UTF-16
  /// surrogates.
  factory Literal.string(String lexicalForm) {
    _checkLexicalSurrogates(lexicalForm);
    return Literal._(lexicalForm, kXsdStringIri, null, null);
  }

  /// Creates a language-tagged (`rdf:langString`) or directional
  /// language-tagged (`rdf:dirLangString`) literal.
  ///
  /// Throws [FormatException] if [lexicalForm] contains unpaired UTF-16
  /// surrogates.
  factory Literal.lang(
    String lexicalForm,
    LanguageTag language, [
    BaseDirection? baseDirection,
  ]) {
    _checkLexicalSurrogates(lexicalForm);
    final dt = baseDirection == null ? kRdfLangStringIri : kRdfDirLangStringIri;
    return Literal._(lexicalForm, dt, language, baseDirection);
  }

  /// Convenience language-tagged constructor parsing [languageTag] via
  /// [LanguageTag.parse].
  ///
  /// Throws [FormatException] if [lexicalForm] contains unpaired UTF-16
  /// surrogates or [languageTag] is not well-formed per RFC 5646 §2.2.9.
  factory Literal.langString(
    String lexicalForm,
    String languageTag, [
    BaseDirection? baseDirection,
  ]) =>
      Literal.lang(lexicalForm, LanguageTag.parse(languageTag), baseDirection);

  /// Encodes [value] as a canonical `xsd:boolean` literal (`"true"` or
  /// `"false"`).
  factory Literal.boolean(bool value) =>
      Literal.fromXsd(value, XsdDatatypes.boolean);

  /// Encodes [value] as a canonical `xsd:integer` literal (not `xsd:int`).
  ///
  /// Normalizes JavaScript `-0.0` to `'0'`. On JavaScript runtimes, throws
  /// [RangeError] if `value.abs() > 9007199254740991` (`2^53 - 1`); use
  /// [Literal.bigInt] for larger integers.
  factory Literal.integer(core.int value) {
    if (_kIsJsNumbers &&
        !(value >= -_kMaxSafeJsInt && value <= _kMaxSafeJsInt)) {
      throw RangeError.range(
        value,
        -_kMaxSafeJsInt,
        _kMaxSafeJsInt,
        'value',
        'Outside exact IEEE-754 safe integer range on JavaScript; '
            'use Literal.bigInt instead',
      );
    }
    final lex = value == 0 ? '0' : value.toString();
    return Literal._(lex, kXsdIntegerIri, null, null);
  }

  /// Encodes [value] as a canonical `xsd:integer` literal via
  /// `XsdDatatypes.integer`.
  ///
  /// Throws [FormatException] if [value] exceeds `package:xsd`'s `4,096`-digit
  /// implementation bound.
  factory Literal.bigInt(BigInt value) =>
      Literal.fromXsd(value, XsdDatatypes.integer);

  /// Encodes [value] as a canonical `xsd:decimal` literal via
  /// `XsdDatatypes.decimal`.
  factory Literal.decimal(XsdDecimal value) =>
      Literal.fromXsd(value, XsdDatatypes.decimal);

  /// Encodes [value] as a canonical `xsd:double` literal (`"INF"`, `"-INF"`,
  /// `"NaN"`, `"-0.0E0"`, `"4.2E1"`) via `XsdDatatypes.double`.
  factory Literal.double(core.double value) =>
      Literal.fromXsd(value, XsdDatatypes.double);

  /// Encodes [value] using [datatype] into a validated typed [Literal].
  ///
  /// Throws [FormatException] if [value] violates [datatype]'s value space or
  /// if [datatype] produces an invalid IRI or UTF-16 sequence.
  static Literal fromXsd<T extends Object>(T value, XsdDatatype<T> datatype) {
    final encoded = datatype.encode(value);
    final iriStr = datatype.iri;
    final dtTerm = switch (iriStr) {
      XsdIris.string => kXsdStringIri,
      XsdIris.integer => kXsdIntegerIri,
      _ => IriTerm.parse(iriStr),
    };
    return Literal.typed(encoded, dtTerm);
  }

  /// Decodes [lexicalForm] using [xsdDatatype], or throws [FormatException] on
  /// datatype mismatch or ill-typed lexical content.
  ///
  /// Always checks exact `datatype.value == xsdDatatype.iri` first without
  /// referencing `XsdDatatypes.byIri`. When [allowSubtypes] is `true` and the
  /// datatype IRI differs, also accepts recognized built-in XSD subtypes whose
  /// value space is a subset of [xsdDatatype] and whose [lexicalForm] is valid
  /// for the subtype's own lexical space.
  T decode<T extends Object>(
    XsdDatatype<T> xsdDatatype, {
    bool allowSubtypes = false,
  }) {
    if (datatype.value == xsdDatatype.iri) {
      return xsdDatatype.decode(lexicalForm);
    }
    if (!allowSubtypes) {
      throw buildFormatException(
        'Literal datatype <${datatype.value}> does not match expected '
        '<${xsdDatatype.iri}>',
        lexicalForm,
        0,
        lexicalForm.length,
      );
    }
    final actual = XsdDatatypes.byIri(datatype.value);
    if (actual == null || !actual.isValueSpaceSubsetOf(xsdDatatype)) {
      throw buildFormatException(
        'Literal datatype <${datatype.value}> is not a value-space subset of '
        '<${xsdDatatype.iri}>',
        lexicalForm,
        0,
        lexicalForm.length,
      );
    }
    // Validate against the declared subtype's narrower lexical space first
    // (preserving exact UTF-16 failure offset on ill-typed subtype strings).
    actual.decode(lexicalForm);
    return xsdDatatype.decode(lexicalForm);
  }

  /// Decodes [lexicalForm] using [xsdDatatype], returning `null` on datatype
  /// mismatch or ill-typed lexical content.
  ///
  /// Always checks exact `datatype.value == xsdDatatype.iri` first without
  /// referencing `XsdDatatypes.byIri`. When [allowSubtypes] is `true` and the
  /// datatype IRI differs, also accepts recognized built-in XSD subtypes whose
  /// value space is a subset of [xsdDatatype] and whose [lexicalForm] is valid
  /// for the subtype's own lexical space.
  T? tryDecode<T extends Object>(
    XsdDatatype<T> xsdDatatype, {
    bool allowSubtypes = false,
  }) {
    if (datatype.value == xsdDatatype.iri) {
      return xsdDatatype.tryDecode(lexicalForm);
    }
    if (!allowSubtypes) {
      return null;
    }
    final actual = XsdDatatypes.byIri(datatype.value);
    if (actual == null ||
        !actual.isValueSpaceSubsetOf(xsdDatatype) ||
        !actual.isValidLexical(lexicalForm)) {
      return null;
    }
    return xsdDatatype.tryDecode(lexicalForm);
  }

  @override
  bool get isGround => true;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Literal &&
          lexicalForm == other.lexicalForm &&
          datatype == other.datatype &&
          language == other.language &&
          baseDirection == other.baseDirection);

  @override
  core.int get hashCode =>
      Object.hash(lexicalForm, datatype, language, baseDirection);

  @override
  String toString() {
    final buf = StringBuffer();
    _writeTo(buf);
    return buf.toString();
  }

  void _writeTo(StringBuffer buf) {
    writeNTriplesString(buf, lexicalForm);
    final lang = language;
    if (lang != null) {
      buf
        ..writeCharCode(0x40) // '@'
        ..write(lang.value);
      final dir = baseDirection;
      if (dir != null) {
        buf
          ..write('--')
          ..write(dir.value);
      }
      return;
    }
    if (datatype.value != XsdIris.string) {
      buf.write('^^');
      writeNTriplesIri(buf, datatype.value);
    }
  }
}

void _checkLexicalSurrogates(String lexicalForm) {
  final badOffset = findUnpairedSurrogateOffset(lexicalForm);
  if (badOffset >= 0) {
    throw buildFormatException(
      'Unpaired UTF-16 surrogate in RDF literal lexical form',
      lexicalForm,
      0,
      lexicalForm.length,
      badOffset,
    );
  }
}
