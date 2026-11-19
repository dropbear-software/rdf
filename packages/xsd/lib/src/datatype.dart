import 'dart:convert';

import 'value_key.dart';
import 'values/xsd_date_time.dart';
import 'values/xsd_decimal.dart';
import 'values/xsd_duration.dart';

/// Internal classification of intra-family value-space set relationships used
/// by [XsdDatatype.isValueSpaceSubsetOf] and
/// [XsdDatatype.isValueSpaceDisjointWith].
enum XsdSetSubKind {
  /// Only datatype in its primitive space (`boolean`, `float`, `double`, etc.).
  singleton,

  /// Root `xsd:decimal` datatype.
  decimalRoot,

  /// One of the 13 integer subtypes inside `XsdPrimitiveSpace.decimal`.
  integerInterval,

  /// One of the 7 types in the `xsd:string` inclusion chain.
  stringChain,

  /// Root `xsd:duration` datatype.
  durationAll,

  /// `xsd:yearMonthDuration` (`seconds == 0`).
  durationYearMonth,

  /// `xsd:dayTimeDuration` (`months == 0`).
  durationDayTime,

  /// Root `xsd:dateTime` datatype.
  dateTimeAll,

  /// `xsd:dateTimeStamp` (`timezoneOffsetMinutes != null`).
  dateTimeStamped,
}

/// Package-internal set-relation metadata attached to an [XsdDatatype] without
/// exposing private interval bounds or rank fields on the public API.
final class XsdSetMetadata {
  /// Creates package-internal set-relation metadata.
  const XsdSetMetadata({
    this.subKind = XsdSetSubKind.singleton,
    this.stringRank = 0,
    this.minInt,
    this.maxInt,
  });

  /// Default metadata for primitive spaces containing a single datatype.
  static const XsdSetMetadata singleton = XsdSetMetadata();

  /// Intra-family classification for subset/disjointness checks.
  final XsdSetSubKind subKind;

  /// Inclusion rank (`1..7`) within the `xsd:string` derivation family.
  final int stringRank;

  /// Inclusive lower integer bound, or `null` when unbounded below.
  final BigInt? minInt;

  /// Inclusive upper integer bound, or `null` when unbounded above.
  final BigInt? maxInt;
}

/// Descriptor and checked `Codec<T, String>` for a W3C XSD 1.1 datatype used in
/// RDF 1.1, RDF 1.2, and RDFS 1.2.
abstract base class XsdDatatype<T extends Object> extends Codec<T, String> {
  /// Creates an [XsdDatatype] descriptor.
  const XsdDatatype({
    required this.iri,
    required this.localName,
    required this.primitiveSpace,
    this.baseDatatype,
  });

  /// Full W3C XML Schema datatype IRI (`http://www.w3.org/2001/XMLSchema#...`).
  final String iri;

  /// Exact W3C XML Schema local name (e.g., `'string'`, `'NMTOKEN'`,
  /// `'anyURI'`).
  final String localName;

  /// Disjoint XSD 1.1 primitive value space for this datatype.
  final XsdPrimitiveSpace primitiveSpace;

  /// Immediate base datatype in the XSD 1.1 derivation hierarchy, or `null` if
  /// this datatype is primitive.
  final XsdDatatype<Object>? baseDatatype;

  /// Root primitive datatype ancestor (returns `this` when [baseDatatype] is
  /// `null`).
  XsdDatatype<Object> get primitiveDatatype {
    XsdDatatype<Object> current = this;
    while (true) {
      final parent = current.baseDatatype;
      if (parent == null) {
        return current;
      }
      current = parent;
    }
  }

  /// Returns `true` if `this` is derived from [other] in the XSD 1.1 type
  /// hierarchy (reflexive: `dt.isDerivedFrom(dt)` is `true`).
  bool isDerivedFrom(XsdDatatype<Object> other) {
    XsdDatatype<Object>? current = this;
    while (current != null) {
      if (identical(current, other) || current.iri == other.iri) {
        return true;
      }
      current = current.baseDatatype;
    }
    return false;
  }

  /// Returns `true` if every value in the value space of `this` is also in the
  /// value space of [other] under RDFS 1.2 semantics recognizing XSD 1.1.
  bool isValueSpaceSubsetOf(XsdDatatype<Object> other) {
    if (primitiveSpace != other.primitiveSpace) {
      return false;
    }
    if (identical(this, other) || iri == other.iri) {
      return true;
    }
    final XsdDatatype<Object> self = this;
    if (self is! BuiltinXsdDatatype<Object> ||
        other is! BuiltinXsdDatatype<Object>) {
      return isDerivedFrom(other);
    }
    final selfMeta = self.setMetadata;
    final otherMeta = other.setMetadata;
    return switch (selfMeta.subKind) {
      XsdSetSubKind.singleton => true,
      XsdSetSubKind.decimalRoot =>
        otherMeta.subKind == XsdSetSubKind.decimalRoot,
      XsdSetSubKind.integerInterval =>
        otherMeta.subKind == XsdSetSubKind.decimalRoot ||
            (_minGe(selfMeta.minInt, otherMeta.minInt) &&
                _maxLe(selfMeta.maxInt, otherMeta.maxInt)),
      XsdSetSubKind.stringChain => selfMeta.stringRank <= otherMeta.stringRank,
      XsdSetSubKind.durationAll =>
        otherMeta.subKind == XsdSetSubKind.durationAll,
      XsdSetSubKind.durationYearMonth || XsdSetSubKind.durationDayTime =>
        otherMeta.subKind == XsdSetSubKind.durationAll ||
            selfMeta.subKind == otherMeta.subKind,
      XsdSetSubKind.dateTimeAll =>
        otherMeta.subKind == XsdSetSubKind.dateTimeAll,
      XsdSetSubKind.dateTimeStamped =>
        otherMeta.subKind == XsdSetSubKind.dateTimeAll ||
            otherMeta.subKind == XsdSetSubKind.dateTimeStamped,
    };
  }

  /// Returns `true` if the value spaces of `this` and [other] share zero
  /// common elements under RDFS 1.2 semantics recognizing XSD 1.1.
  bool isValueSpaceDisjointWith(XsdDatatype<Object> other) {
    if (primitiveSpace != other.primitiveSpace) {
      return true;
    }
    if (identical(this, other) || iri == other.iri) {
      return false;
    }
    final XsdDatatype<Object> self = this;
    if (self is BuiltinXsdDatatype<Object> &&
        other is BuiltinXsdDatatype<Object> &&
        self.setMetadata.subKind == XsdSetSubKind.integerInterval &&
        other.setMetadata.subKind == XsdSetSubKind.integerInterval) {
      final maxA = self.setMetadata.maxInt;
      final minB = other.setMetadata.minInt;
      if (maxA != null && minB != null && maxA < minB) {
        return true;
      }
      final maxB = other.setMetadata.maxInt;
      final minA = self.setMetadata.minInt;
      if (maxB != null && minA != null && maxB < minA) {
        return true;
      }
    }
    return false;
  }

  /// Returns `true` if the semantic value represented by [key] belongs to this
  /// datatype's value space under W3C XSD 1.1 and RDF 1.1 / 1.2 D-entailment.
  bool containsValueKey(XsdValueKey key) {
    if (primitiveSpace != key.primitiveSpace) {
      return false;
    }
    final payload = xsdValueKeyPayload(key);
    final XsdDatatype<Object> self = this;
    if (self is! BuiltinXsdDatatype<Object>) {
      return switch (primitiveSpace) {
        XsdPrimitiveSpace.decimal => isValidLexical(
          (payload as XsdDecimal).toString(),
        ),
        XsdPrimitiveSpace.float ||
        XsdPrimitiveSpace.double => isValidValue(xsdUnwrappedHostPayload(key)),
        _ => isValidValue(payload),
      };
    }
    final selfMeta = self.setMetadata;
    return switch (selfMeta.subKind) {
      XsdSetSubKind.singleton ||
      XsdSetSubKind.decimalRoot ||
      XsdSetSubKind.durationAll ||
      XsdSetSubKind.dateTimeAll => true,
      XsdSetSubKind.integerInterval => _containsIntegerDecimal(
        payload as XsdDecimal,
        selfMeta.minInt,
        selfMeta.maxInt,
      ),
      XsdSetSubKind.stringChain => isValidLexical(payload as String),
      XsdSetSubKind.durationYearMonth =>
        (payload as XsdDuration).seconds.isZero,
      XsdSetSubKind.durationDayTime => (payload as XsdDuration).months == 0,
      XsdSetSubKind.dateTimeStamped =>
        (payload as XsdDateTime).timezoneOffsetMinutes != null,
    };
  }

  /// Returns `true` if [value] is a Dart host value belonging to this
  /// datatype's value space.
  ///
  /// Note: On JavaScript (`dart2js`), Dart's unified `Number` representation
  /// causes `(25.0 as Object) is int` to evaluate to `true` for whole-valued
  /// floats; use [XsdValueKey] for cross-datatype RDF D-entailment identity.
  bool isValidValue(Object? value);

  /// Returns `true` if `input.substring(start, end)` is a well-typed post-facet
  /// lexical form for this datatype, without allocating on invalid inputs.
  bool isValidLexical(String input, [int start = 0, int? end]);

  /// Decodes `input.substring(start, end)` if well-typed, or returns `null`
  /// without allocating exceptions, substrings, or `BigInt`s on invalid input.
  T? tryDecode(String input, [int start = 0, int? end]);

  /// Formats `input.substring(start, end)` into its XSD 1.1 canonical lexical
  /// string, or returns `null` if ill-typed.
  String? tryCanonicalize(String input, [int start = 0, int? end]) {
    final decoded = tryDecode(input, start, end);
    if (decoded == null) {
      return null;
    }
    return encode(decoded);
  }

  /// Projects `input.substring(start, end)` to an [XsdValueKey], or returns
  /// `null` if ill-typed.
  XsdValueKey? tryDecodeValueKey(String input, [int start = 0, int? end]) {
    final decoded = tryDecode(input, start, end);
    if (decoded == null) {
      return null;
    }
    return valueKey(decoded);
  }

  /// Decodes `encoded.substring(start, end)` or throws a [FormatException]
  /// with `source == null` and exact UTF-16 `offset` in [encoded].
  @override
  T decode(String encoded, [int start = 0, int? end]);

  /// Formats [input] into its XSD 1.1 canonical lexical string, or throws a
  /// [FormatException] if [input] violates this datatype's value-space facets.
  @override
  String encode(T input);

  /// Projects [value] to its [XsdValueKey], or throws a [FormatException] if
  /// [value] violates this datatype's value-space facets.
  XsdValueKey valueKey(T value);

  @override
  Converter<T, String> get encoder => _XsdEncoder<T>(this);

  @override
  Converter<String, T> get decoder => _XsdDecoder<T>(this);

  static bool _minGe(BigInt? minA, BigInt? minB) =>
      minB == null || (minA != null && minA >= minB);

  static bool _maxLe(BigInt? maxA, BigInt? maxB) =>
      maxB == null || (maxA != null && maxA <= maxB);

  static bool _containsIntegerDecimal(
    XsdDecimal decimal,
    BigInt? minInt,
    BigInt? maxInt,
  ) {
    if (decimal.scale != 0) {
      return false;
    }
    final intVal = decimal.unscaledValue;
    if (minInt != null && intVal < minInt) {
      return false;
    }
    if (maxInt != null && intVal > maxInt) {
      return false;
    }
    return true;
  }
}

/// Package-internal base class for the 39 built-in XSD 1.1 datatypes, attaching
/// [XsdSetMetadata] without exposing internal metadata types on [XsdDatatype]'s
/// public constructor.
abstract base class BuiltinXsdDatatype<T extends Object>
    extends XsdDatatype<T> {
  /// Creates a built-in [XsdDatatype] descriptor with optional [setMetadata].
  const BuiltinXsdDatatype({
    required super.iri,
    required super.localName,
    required super.primitiveSpace,
    super.baseDatatype,
    this.setMetadata = XsdSetMetadata.singleton,
  });

  /// Intra-family set-relation metadata for RDFS subset/disjointness queries.
  final XsdSetMetadata setMetadata;
}

final class _XsdEncoder<T extends Object> extends Converter<T, String> {
  const _XsdEncoder(this._datatype);

  final XsdDatatype<T> _datatype;

  @override
  String convert(T input) => _datatype.encode(input);

  @override
  Sink<T> startChunkedConversion(Sink<String> sink) => throw UnsupportedError(
    'Chunked conversion is not supported for XSD datatypes.',
  );
}

final class _XsdDecoder<T extends Object> extends Converter<String, T> {
  const _XsdDecoder(this._datatype);

  final XsdDatatype<T> _datatype;

  @override
  T convert(String input) => _datatype.decode(input);

  @override
  Sink<String> startChunkedConversion(Sink<T> sink) => throw UnsupportedError(
    'Chunked conversion is not supported for XSD datatypes.',
  );
}
