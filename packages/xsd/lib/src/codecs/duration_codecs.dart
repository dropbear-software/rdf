import '../datatype.dart';
import '../diagnostics.dart';
import '../value_key.dart';
import '../values/xsd_duration.dart';

/// Codec and descriptor for `xsd:duration`, `xsd:yearMonthDuration`, and
/// `xsd:dayTimeDuration`.
final class XsdDurationDatatype extends BuiltinXsdDatatype<XsdDuration> {
  /// Creates a duration datatype descriptor.
  const XsdDurationDatatype({
    required super.iri,
    required super.localName,
    super.baseDatatype,
    required super.setMetadata,
    required this.lexicalKind,
  }) : super(primitiveSpace: XsdPrimitiveSpace.duration);

  /// Lexical and value-space restriction applied by this descriptor.
  final XsdDurationLexicalKind lexicalKind;

  @override
  bool isValidValue(Object? value) =>
      value is XsdDuration && _checkDomain(value) == null;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdDuration(
          input,
          start,
          resolvedEnd,
          kind: lexicalKind,
          decode: false,
        ).$2 ==
        null;
  }

  @override
  XsdDuration? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdDuration(
      input,
      start,
      resolvedEnd,
      kind: lexicalKind,
      decode: true,
    ).$1;
  }

  @override
  XsdDuration decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final res = scanXsdDuration(
      encoded,
      start,
      resolvedEnd,
      kind: lexicalKind,
      decode: true,
    );
    if (res.$2 != null) {
      throw buildLexicalFormatException(
        datatypeLocalName: localName,
        reason: res.$2!.$2,
        input: encoded,
        start: start,
        end: resolvedEnd,
        failureOffset: res.$2!.$1,
      );
    }
    return res.$1!;
  }

  @override
  String encode(XsdDuration input) {
    final err = _checkDomain(input);
    if (err != null) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: err,
      );
    }
    if (lexicalKind == XsdDurationLexicalKind.yearMonthOnly && input.isZero) {
      return 'P0M';
    }
    return input.toString();
  }

  @override
  XsdValueKey valueKey(XsdDuration value) {
    final err = _checkDomain(value);
    if (err != null) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: err,
      );
    }
    return createXsdValueKey(XsdPrimitiveSpace.duration, value);
  }

  String? _checkDomain(XsdDuration value) => switch (lexicalKind) {
    XsdDurationLexicalKind.all => null,
    XsdDurationLexicalKind.yearMonthOnly =>
      value.isYearMonthOnly
          ? null
          : 'duration $value has non-zero day/time seconds',
    XsdDurationLexicalKind.dayTimeOnly =>
      value.isDayTimeOnly
          ? null
          : 'duration $value has non-zero year/month months',
  };
}
