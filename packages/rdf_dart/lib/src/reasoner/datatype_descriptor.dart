import 'package:xsd/xsd.dart';

import '../language_tag.dart';
import '../model.dart';
import '../vocab/iris.dart';

/// Descriptor for a datatype recognized during W3C RDF 1.1 and RDF 1.2
/// datatype (`D`), RDF, and RDFS entailment.
///
/// Wraps built-in or custom `package:xsd` [XsdDatatype] codecs via
/// [RdfDatatype.xsd] alongside W3C `rdf:langString` ([RdfDatatype.langString])
/// and RDF 1.2 `rdf:dirLangString` ([RdfDatatype.dirLangString]).
///
/// Equality ([==]) and [hashCode] are defined by datatype [iri].
sealed class RdfDatatype {
  const RdfDatatype._();

  /// Full datatype IRI (for example,
  /// `'http://www.w3.org/2001/XMLSchema#integer'` or
  /// `'http://www.w3.org/1999/02/22-rdf-syntax-ns#langString'`).
  String get iri;

  /// Wraps an XSD 1.1 [datatype] descriptor from `package:xsd`.
  const factory RdfDatatype.xsd(XsdDatatype<Object> datatype) = _XsdRdfDatatype;

  /// Built-in W3C `rdf:langString` datatype descriptor.
  static const RdfDatatype langString = _LangStringRdfDatatype(
    iri: RdfIris.langString,
    isDirectional: false,
  );

  /// Built-in W3C RDF 1.2 `rdf:dirLangString` datatype descriptor.
  static const RdfDatatype dirLangString = _LangStringRdfDatatype(
    iri: RdfIris.dirLangString,
    isDirectional: true,
  );

  /// Resolves a recognized built-in datatype descriptor by [iri] (`xsd:*`,
  /// `rdf:langString`, or `rdf:dirLangString`).
  ///
  /// Throws [UnsupportedError] for deferred optional RDF datatypes (`rdf:JSON`,
  /// `rdf:XMLLiteral`, and `rdf:HTML`) and [ArgumentError] for unknown IRIs.
  ///
  /// Note: Calling this method references `XsdDatatypes.byIri`, which retains
  /// the 39 built-in XSD codecs in compiled web bundles. Prefer
  /// [RdfDatatype.xsd] with specific `XsdDatatypes` fields when tree-shaking
  /// unused XSD codecs.
  static RdfDatatype byIri(String iri) {
    if (iri == RdfIris.langString) {
      return langString;
    }
    if (iri == RdfIris.dirLangString) {
      return dirLangString;
    }
    if (iri == RdfIris.json ||
        iri == RdfIris.xmlLiteral ||
        iri == RdfIris.html) {
      throw UnsupportedError(
        'Optional W3C RDF datatype <$iri> is not supported in 0.4.0.',
      );
    }
    final xsdDatatype = XsdDatatypes.byIri(iri);
    if (xsdDatatype != null) {
      return RdfDatatype.xsd(xsdDatatype);
    }
    throw ArgumentError.value(iri, 'iri', 'Unrecognized RDF datatype IRI');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is RdfDatatype && iri == other.iri);

  @override
  int get hashCode => iri.hashCode;

  @override
  String toString() => 'RdfDatatype(<$iri>)';
}

/// [RdfDatatype] adapter delegating lexical validation, semantic value-key
/// decoding, and value-space subset/disjointness queries to `package:xsd`'s
/// [XsdDatatype].
final class _XsdRdfDatatype extends RdfDatatype {
  final XsdDatatype<Object> _datatype;

  const _XsdRdfDatatype(this._datatype) : super._();

  @override
  String get iri => _datatype.iri;
}

/// [RdfDatatype] implementation for W3C `rdf:langString`
/// (`isDirectional == false`) and RDF 1.2 `rdf:dirLangString`
/// (`isDirectional == true`), whose disjoint value spaces are `(string, lang)`
/// and `(string, lang, baseDirection)` respectively.
final class _LangStringRdfDatatype extends RdfDatatype {
  @override
  final String iri;

  final bool isDirectional;

  const _LangStringRdfDatatype({required this.iri, required this.isDirectional})
    : super._();
}

/// Canonical semantic value key for `rdf:langString` (`baseDirection == null`)
/// and `rdf:dirLangString` (`baseDirection != null`).
///
/// Relies on [LanguageTag.==] and [LanguageTag.hashCode], which are ASCII
/// case-insensitive per RFC 5646 / W3C RDF 1.2 Concepts §3.4, so `"chat"@fr`
/// and `"chat"@FR` produce equal value keys while `"chat"@fr` and
/// `"chat"@fr--ltr` remain distinct.
final class _LangStringValueKey {
  final String lexicalForm;
  final LanguageTag language;
  final BaseDirection? baseDirection;

  const _LangStringValueKey(
    this.lexicalForm,
    this.language,
    this.baseDirection,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _LangStringValueKey &&
          lexicalForm == other.lexicalForm &&
          language == other.language &&
          baseDirection == other.baseDirection);

  @override
  int get hashCode => Object.hash(lexicalForm, language, baseDirection);
}

/// Bounded cache (`<= 64` entries) of parsed [IriTerm]s for XSD datatypes so
/// repeated `RdfReasoner` construction avoids re-validating the 39 built-in XSD
/// IRIs while preventing unbounded memory growth if dynamic custom datatype
/// IRIs are passed at runtime.
final Map<String, IriTerm> _boundedXsdIriTerms = <String, IriTerm>{};

/// Package-internal semantic operations on [RdfDatatype] kept off the public
/// `package:rdf_dart/reasoner.dart` API surface.
extension RdfDatatypeInternal on RdfDatatype {
  /// Validated [IriTerm] for this datatype's [iri].
  IriTerm get iriTerm {
    final self = this;
    switch (self) {
      case _LangStringRdfDatatype(:final isDirectional):
        return isDirectional ? kRdfDirLangStringIri : kRdfLangStringIri;
      case _XsdRdfDatatype(:final _datatype):
        final dtIri = _datatype.iri;
        if (dtIri == XsdIris.string) {
          return kXsdStringIri;
        }
        if (dtIri == XsdIris.integer) {
          return kXsdIntegerIri;
        }
        final cached = _boundedXsdIriTerms[dtIri];
        if (cached != null) {
          return cached;
        }
        final parsed = IriTerm.parse(dtIri);
        if (_boundedXsdIriTerms.length < 64) {
          _boundedXsdIriTerms[dtIri] = parsed;
        }
        return parsed;
    }
  }

  /// Returns `true` when [other] has the same underlying codec definition as
  /// `this` (used to reject conflicting custom descriptors claiming the same
  /// [iri]).
  bool hasSameImplementationAs(RdfDatatype other) {
    final self = this;
    return switch (self) {
      _XsdRdfDatatype(:final _datatype) =>
        other is _XsdRdfDatatype && identical(_datatype, other._datatype),
      _LangStringRdfDatatype(:final isDirectional) =>
        other is _LangStringRdfDatatype && isDirectional == other.isDirectional,
    };
  }

  /// Decodes [literal] into a normalized semantic value key when [literal] has
  /// this datatype's [iri] and is lexically well-typed, or returns `null` when
  /// [literal]'s datatype differs or its lexical form is ill-typed.
  ///
  /// Relies on [Literal]'s construction invariants: `literal.language` is
  /// non-null iff `literal.datatype` is `rdf:langString` or
  /// `rdf:dirLangString`, and `literal.baseDirection` is non-null iff
  /// `literal.datatype` is `rdf:dirLangString`.
  Object? tryDecodeValueKey(Literal literal) {
    if (literal.datatype.value != iri) {
      return null;
    }
    final self = this;
    return switch (self) {
      _XsdRdfDatatype(:final _datatype) => _datatype.tryDecodeValueKey(
        literal.lexicalForm,
      ),
      _LangStringRdfDatatype() => _LangStringValueKey(
        literal.lexicalForm,
        literal.language!,
        literal.baseDirection,
      ),
    };
  }

  /// Returns `true` if [valueKey] (decoded by any recognized [RdfDatatype])
  /// belongs to this datatype's semantic value space.
  bool containsValueKey(Object valueKey) {
    final self = this;
    return switch (self) {
      _XsdRdfDatatype(:final _datatype) =>
        valueKey is XsdValueKey && _datatype.containsValueKey(valueKey),
      _LangStringRdfDatatype(:final isDirectional) =>
        valueKey is _LangStringValueKey &&
            (isDirectional
                ? valueKey.baseDirection != null
                : valueKey.baseDirection == null),
    };
  }

  /// Returns `true` if every value in `this` also belongs to [other]'s value
  /// space.
  bool isValueSpaceSubsetOf(RdfDatatype other) {
    final self = this;
    return switch (self) {
      _XsdRdfDatatype(:final _datatype) =>
        other is _XsdRdfDatatype &&
            _datatype.isValueSpaceSubsetOf(other._datatype),
      _LangStringRdfDatatype(:final isDirectional) =>
        other is _LangStringRdfDatatype && isDirectional == other.isDirectional,
    };
  }

  /// Returns `true` if `this` and [other] have empty value-space intersection.
  bool isValueSpaceDisjointWith(RdfDatatype other) {
    final self = this;
    return switch (self) {
      _XsdRdfDatatype(:final _datatype) =>
        other is! _XsdRdfDatatype ||
            _datatype.isValueSpaceDisjointWith(other._datatype),
      _LangStringRdfDatatype(:final isDirectional) =>
        other is! _LangStringRdfDatatype ||
            isDirectional != other.isDirectional,
    };
  }
}
