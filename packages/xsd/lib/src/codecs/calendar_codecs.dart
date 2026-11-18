import '../datatype.dart';
import '../diagnostics.dart';
import '../value_key.dart';
import '../values/xsd_date_time.dart';

/// Codec and descriptor for `xsd:dateTime` and `xsd:dateTimeStamp`.
final class XsdDateTimeDatatype extends BuiltinXsdDatatype<XsdDateTime> {
  /// Creates an `xsd:dateTime` (`requireTimezone: false`) or
  /// `xsd:dateTimeStamp` (`requireTimezone: true`) descriptor.
  const XsdDateTimeDatatype({
    required super.iri,
    required super.localName,
    super.baseDatatype,
    required super.setMetadata,
    required this.requireTimezone,
  }) : super(primitiveSpace: XsdPrimitiveSpace.dateTime);

  /// Whether `timezoneOffsetMinutes` is required to be non-null.
  final bool requireTimezone;

  @override
  bool isValidValue(Object? value) =>
      value is XsdDateTime &&
      (!requireTimezone || value.timezoneOffsetMinutes != null);

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdDateTime(
          input,
          start,
          resolvedEnd,
          requireTimezone: requireTimezone,
          decode: false,
        ).$2 ==
        null;
  }

  @override
  XsdDateTime? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdDateTime(
      input,
      start,
      resolvedEnd,
      requireTimezone: requireTimezone,
      decode: true,
    ).$1;
  }

  @override
  XsdDateTime decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final res = scanXsdDateTime(
      encoded,
      start,
      resolvedEnd,
      requireTimezone: requireTimezone,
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
  String encode(XsdDateTime input) {
    if (requireTimezone && input.timezoneOffsetMinutes == null) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: 'unzoned XsdDateTime($input) requires a timezone offset',
      );
    }
    return input.toString();
  }

  @override
  XsdValueKey valueKey(XsdDateTime value) {
    if (requireTimezone && value.timezoneOffsetMinutes == null) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: 'unzoned XsdDateTime($value) requires a timezone offset',
      );
    }
    return createXsdValueKey(XsdPrimitiveSpace.dateTime, value);
  }
}

/// Generic codec adapter for the 7 single-type partial calendar primitives
/// (`date`, `time`, `gYear`, `gYearMonth`, `gMonth`, `gMonthDay`, `gDay`).
final class XsdPartialCalendarDatatype<T extends Object>
    extends BuiltinXsdDatatype<T> {
  /// Creates a partial-calendar datatype descriptor.
  const XsdPartialCalendarDatatype({
    required super.iri,
    required super.localName,
    required super.primitiveSpace,
    required this.scanFn,
  });

  /// Slice scanner function for `T`.
  final (T?, (int, String)?) Function(
    String input,
    int start,
    int end, {
    required bool decode,
  })
  scanFn;

  @override
  bool isValidValue(Object? value) => value is T;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanFn(input, start, resolvedEnd, decode: false).$2 == null;
  }

  @override
  T? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanFn(input, start, resolvedEnd, decode: true).$1;
  }

  @override
  T decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final res = scanFn(encoded, start, resolvedEnd, decode: true);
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
  String encode(T input) => input.toString();

  @override
  XsdValueKey valueKey(T value) => createXsdValueKey(primitiveSpace, value);
}
