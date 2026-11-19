/// Disjoint primitive value spaces defined by W3C XSD 1.1 Part 2 for RDF 1.1
/// and RDF 1.2 built-in datatypes.
///
/// Under XSD 1.1 Section 2.2.1, values belonging to distinct primitive spaces
/// are always mutually disjoint (e.g., `xsd:decimal` vs. `xsd:double`,
/// `xsd:string` vs. `xsd:anyURI`, and `xsd:hexBinary` vs. `xsd:base64Binary`).
enum XsdPrimitiveSpace {
  /// Primitive value space of `xsd:string` and its 6 derived string subtypes.
  string,

  /// Primitive value space of `xsd:boolean`.
  boolean,

  /// Primitive value space of `xsd:decimal` and all 13 integer subtypes.
  decimal,

  /// Primitive value space of IEEE-754 binary32 `xsd:float`.
  float,

  /// Primitive value space of IEEE-754 binary64 `xsd:double`.
  double,

  /// Primitive value space of `xsd:duration`, `xsd:yearMonthDuration`, and
  /// `xsd:dayTimeDuration`.
  duration,

  /// Primitive value space of `xsd:dateTime` and `xsd:dateTimeStamp`.
  dateTime,

  /// Primitive value space of `xsd:time`.
  time,

  /// Primitive value space of `xsd:date`.
  date,

  /// Primitive value space of `xsd:gYearMonth`.
  gYearMonth,

  /// Primitive value space of `xsd:gYear`.
  gYear,

  /// Primitive value space of `xsd:gMonthDay`.
  gMonthDay,

  /// Primitive value space of `xsd:gDay`.
  gDay,

  /// Primitive value space of `xsd:gMonth`.
  gMonth,

  /// Primitive value space of `xsd:hexBinary`.
  hexBinary,

  /// Primitive value space of `xsd:base64Binary`.
  base64Binary,

  /// Primitive value space of `xsd:anyURI`.
  anyUri,
}

/// Covariance-safe cross-datatype value-space identity key for W3C RDF 1.1 and
/// RDF 1.2 D-entailment.
///
/// Two well-typed RDF literals denote the same value in XSD 1.1 if and only if
/// their projected [XsdValueKey] instances are `==`-equal.
final class XsdValueKey {
  const XsdValueKey._(this.primitiveSpace, this._payload);

  /// The primitive XSD 1.1 value space to which this value belongs.
  final XsdPrimitiveSpace primitiveSpace;

  final Object _payload;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdValueKey &&
          primitiveSpace == other.primitiveSpace &&
          _payload == other._payload);

  @override
  int get hashCode => Object.hash(primitiveSpace, _payload);

  @override
  String toString() => 'XsdValueKey(${primitiveSpace.name}: $_payload)';
}

final class _FloatSpecialPayload {
  const _FloatSpecialPayload(this._id, this._label);

  final int _id;
  final String _label;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _FloatSpecialPayload && _id == other._id);

  @override
  int get hashCode => _id;

  @override
  String toString() => _label;
}

const _FloatSpecialPayload _posZeroSentinel = _FloatSpecialPayload(1, '+0.0');
const _FloatSpecialPayload _negZeroSentinel = _FloatSpecialPayload(2, '-0.0');
const _FloatSpecialPayload _nanSentinel = _FloatSpecialPayload(3, 'NaN');

/// Package-internal helper constructing an [XsdValueKey] over a normalized
/// [payload].
XsdValueKey createXsdValueKey(XsdPrimitiveSpace space, Object payload) =>
    XsdValueKey._(space, payload);

/// Package-internal helper constructing an [XsdValueKey] for `xsd:float` or
/// `xsd:double`, distinguishing `-0.0` from `+0.0` (`v == 0.0 && v.isNegative`)
/// and collapsing all IEEE-754 `NaN` bit patterns to one sentinel.
XsdValueKey createXsdFloatValueKey(XsdPrimitiveSpace space, double value) {
  if (value.isNaN) {
    return XsdValueKey._(space, _nanSentinel);
  }
  if (value == 0.0) {
    return XsdValueKey._(
      space,
      value.isNegative ? _negZeroSentinel : _posZeroSentinel,
    );
  }
  return XsdValueKey._(space, value);
}

/// Package-internal accessor returning the normalized payload stored in [key].
Object xsdValueKeyPayload(XsdValueKey key) => key._payload;

/// Package-internal accessor returning the Dart host value of [key], mapping
/// `xsd:float` and `xsd:double` special sentinels back to `0.0`, `-0.0`, and
/// `double.nan`.
Object xsdUnwrappedHostPayload(XsdValueKey key) {
  final payload = key._payload;
  if (identical(payload, _posZeroSentinel)) {
    return 0.0;
  }
  if (identical(payload, _negZeroSentinel)) {
    return -0.0;
  }
  if (identical(payload, _nanSentinel)) {
    return double.nan;
  }
  return payload;
}
