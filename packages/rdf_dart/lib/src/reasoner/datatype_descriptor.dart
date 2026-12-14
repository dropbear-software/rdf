import 'package:xsd/xsd.dart';

import '../language_tag.dart';
import '../model.dart';
import '../vocab/iris.dart';
import '../vocab/rdf_vocab.dart';
import 'json_datatype.dart';

/// Descriptor for a datatype recognized during W3C RDF 1.1 and RDF 1.2
/// datatype (`D`), RDF, and RDFS entailment.
///
/// Wraps built-in or custom `package:xsd` [XsdDatatype] codecs via
/// [RdfDatatype.xsd] alongside W3C `rdf:langString` ([RdfDatatype.langString]),
/// RDF 1.2 `rdf:dirLangString` ([RdfDatatype.dirLangString]), and RDF 1.2
/// `rdf:JSON` ([RdfDatatype.json]).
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

  /// Built-in W3C RDF 1.2 `rdf:JSON` (`http://www.w3.org/1999/02/22-rdf-syntax-ns#JSON`)
  /// datatype descriptor.
  ///
  /// Validates lexical forms against RFC 8259 constrained by RFC 7493 (I-JSON)—
  /// rejecting duplicate object member names after escape decoding, unpaired
  /// UTF-16 surrogates, and all 66 Unicode noncharacters—and maps numeric
  /// tokens to IEEE 754 binary64 (`xsd:double`, distinguishing `-0.0` from
  /// `+0.0` and overflowing to `±INF`).
  ///
  /// Construct `rdf:JSON` literals syntactically via
  /// `Literal.typed(rawJson, Rdf.json)`. In `RdfReasoner`, `rdf:JSON`'s value
  /// space is treated as disjoint from all non-`rdf:JSON` datatypes (including
  /// `xsd:string` and `xsd:double`) so plain literals never entail `rdf:JSON`
  /// membership and `rdfs:range rdf:JSON` mismatches surface as
  /// `DisjointDatatypeClashWitness`.
  ///
  /// Resource note: parsing and equality run in `O(1)` Dart call-stack space
  /// with no artificial nesting-depth limit; pipelines ingesting untrusted
  /// graphs should enforce upstream document/literal byte limits at codec
  /// boundaries before reasoning.
  static const RdfDatatype json = _JsonRdfDatatype();

  /// Resolves a recognized built-in datatype descriptor by [iri] (`xsd:*`,
  /// `rdf:langString`, `rdf:dirLangString`, or `rdf:JSON`).
  ///
  /// Throws [UnsupportedError] for unsupported optional RDF datatypes
  /// (`rdf:XMLLiteral` and `rdf:HTML`) and [ArgumentError] for unknown IRIs.
  ///
  /// Note: Calling this method references `XsdDatatypes.byIri` and
  /// [RdfDatatype.json], which retains the 39 built-in XSD codecs and the
  /// `rdf:JSON` parser in compiled web bundles. Prefer [RdfDatatype.xsd] with
  /// specific `XsdDatatypes` fields (and [RdfDatatype.json] only when needed)
  /// when tree-shaking unused codecs.
  static RdfDatatype byIri(String iri) {
    if (iri == RdfIris.langString) {
      return langString;
    }
    if (iri == RdfIris.dirLangString) {
      return dirLangString;
    }
    if (iri == RdfIris.json) {
      return json;
    }
    if (iri == RdfIris.xmlLiteral || iri == RdfIris.html) {
      throw UnsupportedError(
        'Optional W3C RDF datatype <$iri> is not supported.',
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

/// [RdfDatatype] implementation for W3C RDF 1.2 `rdf:JSON`, delegating RFC 8259
/// + RFC 7493 (I-JSON) lexical validation and canonical [JsonValueKey] decoding
/// to `json_datatype.dart` while keeping `rdf:JSON`'s value space disjoint from
/// all non-`rdf:JSON` datatypes.
final class _JsonRdfDatatype extends RdfDatatype {
  const _JsonRdfDatatype() : super._();

  @override
  String get iri => RdfIris.json;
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
      case _JsonRdfDatatype():
        return Rdf.json;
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
      _JsonRdfDatatype() => other is _JsonRdfDatatype,
    };
  }

  /// Underlying [XsdPrimitiveSpace] when this descriptor wraps an [XsdDatatype],
  /// or `null` for non-XSD RDF datatypes.
  XsdPrimitiveSpace? get xsdPrimitiveSpace {
    final self = this;
    return self is _XsdRdfDatatype ? self._datatype.primitiveSpace : null;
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
      _JsonRdfDatatype() => tryDecodeJsonValueKey(literal.lexicalForm),
    };
  }

  /// Decodes [lexicalForm] directly against this datatype's codec without
  /// allocating a syntactic [Literal], or returns `null` if ill-typed or if
  /// this datatype requires language/direction metadata.
  Object? tryDecodeLexicalValueKey(String lexicalForm) {
    final self = this;
    return switch (self) {
      _XsdRdfDatatype(:final _datatype) => _datatype.tryDecodeValueKey(
        lexicalForm,
      ),
      _LangStringRdfDatatype() => null,
      _JsonRdfDatatype() => tryDecodeJsonValueKey(lexicalForm),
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
      _JsonRdfDatatype() => valueKey is JsonValueKey,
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
      _JsonRdfDatatype() => other is _JsonRdfDatatype,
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
      _JsonRdfDatatype() => other is! _JsonRdfDatatype,
    };
  }
}
