import '../calendar_kernel.dart';
import '../diagnostics.dart';
import '../ordering.dart';
import 'xsd_date_time.dart';
import 'xsd_decimal.dart';

final XsdDecimal _sixty = XsdDecimal.fromInt(60);

/// Immutable calendar date value representing W3C XSD 1.1 `xsd:date`.
final class XsdDate {
  const XsdDate._(this.year, this.month, this.day, this.timezoneOffsetMinutes);

  /// Creates an [XsdDate], throwing [RangeError] if out of proleptic Gregorian
  /// or timezone bounds.
  factory XsdDate(int year, int month, int day, {int? timezoneOffsetMinutes}) {
    final normYear = year == 0 ? 0 : year;
    checkValidYearMonthDay(normYear, month, day);
    final tz = normalizeAndCheckTimezoneOffset(timezoneOffsetMinutes);
    return XsdDate._(normYear, month, day, tz);
  }

  /// Proleptic Gregorian year (`0` = 1 BCE; within `±(2^53 - 1)`).
  final int year;

  /// Month of year (`1..12`).
  final int month;

  /// Day of month (`1..31`).
  final int day;

  /// Optional timezone offset in minutes (`-840..840`).
  final int? timezoneOffsetMinutes;

  /// Parses `input.substring(start, end)` as `xsd:date`, or throws
  /// [FormatException].
  static XsdDate parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdDate(input, start, resolvedEnd, decode: true);
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'date',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` as `xsd:date`, or returns `null`.
  static XsdDate? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdDate(input, start, resolvedEnd, decode: true).$1;
  }

  /// Compares this date with [other] on the W3C XSD 1.1 Part 2 §D.2.1 / §E.3.4
  /// timeline, returning [XsdOrdering.indeterminate] when a zoned and unzoned
  /// date lie within `±14:00`.
  XsdOrdering compareTimelineTo(XsdDate other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    return compareXsdTimeline(
      yearA: year,
      monthA: month,
      dayA: day,
      tzA: timezoneOffsetMinutes,
      yearB: other.year,
      monthB: other.month,
      dayB: other.day,
      tzB: other.timezoneOffsetMinutes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdDate &&
          year == other.year &&
          month == other.month &&
          day == other.day &&
          timezoneOffsetMinutes == other.timezoneOffsetMinutes);

  @override
  int get hashCode => Object.hash(year, month, day, timezoneOffsetMinutes);

  @override
  String toString() =>
      '${formatXsdYear(year)}-${formatTwoDigits(month)}-${formatTwoDigits(day)}'
      '${formatXsdTimezone(timezoneOffsetMinutes)}';
}

/// Immutable time-of-day value representing W3C XSD 1.1 `xsd:time`.
final class XsdTime {
  const XsdTime._(
    this.hour,
    this.minute,
    this.second,
    this.timezoneOffsetMinutes,
  );

  /// Creates an [XsdTime], wrapping `24:00:00` to `00:00:00` and throwing
  /// [RangeError] if any component is out of bounds.
  factory XsdTime(
    int hour,
    int minute, [
    XsdDecimal? second,
    int? timezoneOffsetMinutes,
  ]) {
    final sec = second ?? XsdDecimal.zero;
    if (sec.isNegative || sec >= _sixty) {
      throw RangeError('second ($sec) must satisfy 0 <= second < 60.');
    }
    final min = minute == 0 ? 0 : minute;
    RangeError.checkValueInInterval(min, 0, 59, 'minute');
    var h = hour == 0 ? 0 : hour;
    if (h == 24) {
      if (min != 0 || !sec.isZero) {
        throw RangeError('hour 24 is only valid for 24:00:00.');
      }
      h = 0;
    } else {
      RangeError.checkValueInInterval(h, 0, 23, 'hour');
    }
    final tz = normalizeAndCheckTimezoneOffset(timezoneOffsetMinutes);
    return XsdTime._(h, min, sec, tz);
  }

  /// Hour of day (`0..23`, with `24:00:00` wrapped to `0`).
  final int hour;

  /// Minute of hour (`0..59`).
  final int minute;

  /// Second of minute (`0 <= second < 60`).
  final XsdDecimal second;

  /// Optional timezone offset in minutes (`-840..840`).
  final int? timezoneOffsetMinutes;

  /// Parses `input.substring(start, end)` as `xsd:time`, or throws
  /// [FormatException].
  static XsdTime parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdTime(input, start, resolvedEnd, decode: true);
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'time',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` as `xsd:time`, or returns `null`.
  static XsdTime? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdTime(input, start, resolvedEnd, decode: true).$1;
  }

  /// Compares this time-of-day with [other] on the W3C XSD 1.1 Part 2 §3.3.8.1
  /// / §E.3.4 `1972-12-31` reference timeline, returning
  /// [XsdOrdering.indeterminate] when a zoned and unzoned time lie within
  /// `±14:00`.
  XsdOrdering compareTimelineTo(XsdTime other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    return compareXsdTimeline(
      yearA: 1972,
      monthA: 12,
      dayA: 31,
      hourA: hour,
      minuteA: minute,
      secondA: second,
      tzA: timezoneOffsetMinutes,
      yearB: 1972,
      monthB: 12,
      dayB: 31,
      hourB: other.hour,
      minuteB: other.minute,
      secondB: other.second,
      tzB: other.timezoneOffsetMinutes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdTime &&
          hour == other.hour &&
          minute == other.minute &&
          second == other.second &&
          timezoneOffsetMinutes == other.timezoneOffsetMinutes);

  @override
  int get hashCode => Object.hash(hour, minute, second, timezoneOffsetMinutes);

  @override
  String toString() =>
      '${formatXsdTimeFields(hour, minute, second)}'
      '${formatXsdTimezone(timezoneOffsetMinutes)}';
}

/// Immutable partial Gregorian year value representing W3C XSD 1.1 `xsd:gYear`.
final class XsdGYear {
  const XsdGYear._(this.year, this.timezoneOffsetMinutes);

  /// Creates an [XsdGYear], throwing [RangeError] if out of bounds.
  factory XsdGYear(int year, {int? timezoneOffsetMinutes}) {
    final normYear = year == 0 ? 0 : year;
    RangeError.checkValueInInterval(
      normYear,
      -kMaxSafeCalendarYear,
      kMaxSafeCalendarYear,
      'year',
    );
    final tz = normalizeAndCheckTimezoneOffset(timezoneOffsetMinutes);
    return XsdGYear._(normYear, tz);
  }

  /// Proleptic Gregorian year (`0` = 1 BCE; within `±(2^53 - 1)`).
  final int year;

  /// Optional timezone offset in minutes (`-840..840`).
  final int? timezoneOffsetMinutes;

  /// Parses `input.substring(start, end)` as `xsd:gYear`, or throws
  /// [FormatException].
  static XsdGYear parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdGYear(input, start, resolvedEnd, decode: true);
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'gYear',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` as `xsd:gYear`, or returns `null`.
  static XsdGYear? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdGYear(input, start, resolvedEnd, decode: true).$1;
  }

  /// Compares this Gregorian year with [other] on the W3C XSD 1.1 Part 2
  /// §D.2.1 / §E.3.4 timeline (filling month `12` and day `31`).
  XsdOrdering compareTimelineTo(XsdGYear other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    return compareXsdGregorianPartialTimeline(
      yearA: year,
      tzA: timezoneOffsetMinutes,
      yearB: other.year,
      tzB: other.timezoneOffsetMinutes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdGYear &&
          year == other.year &&
          timezoneOffsetMinutes == other.timezoneOffsetMinutes);

  @override
  int get hashCode => Object.hash(year, timezoneOffsetMinutes);

  @override
  String toString() =>
      '${formatXsdYear(year)}${formatXsdTimezone(timezoneOffsetMinutes)}';
}

/// Immutable partial Gregorian year-month value representing W3C XSD 1.1
/// `xsd:gYearMonth`.
final class XsdGYearMonth {
  const XsdGYearMonth._(this.year, this.month, this.timezoneOffsetMinutes);

  /// Creates an [XsdGYearMonth], throwing [RangeError] if out of bounds.
  factory XsdGYearMonth(int year, int month, {int? timezoneOffsetMinutes}) {
    final normYear = year == 0 ? 0 : year;
    RangeError.checkValueInInterval(
      normYear,
      -kMaxSafeCalendarYear,
      kMaxSafeCalendarYear,
      'year',
    );
    RangeError.checkValueInInterval(month, 1, 12, 'month');
    final tz = normalizeAndCheckTimezoneOffset(timezoneOffsetMinutes);
    return XsdGYearMonth._(normYear, month, tz);
  }

  /// Proleptic Gregorian year (`0` = 1 BCE; within `±(2^53 - 1)`).
  final int year;

  /// Month of year (`1..12`).
  final int month;

  /// Optional timezone offset in minutes (`-840..840`).
  final int? timezoneOffsetMinutes;

  /// Parses `input.substring(start, end)` as `xsd:gYearMonth`, or throws
  /// [FormatException].
  static XsdGYearMonth parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdGYearMonth(input, start, resolvedEnd, decode: true);
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'gYearMonth',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` as `xsd:gYearMonth`, or returns
  /// `null`.
  static XsdGYearMonth? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdGYearMonth(input, start, resolvedEnd, decode: true).$1;
  }

  /// Compares this Gregorian year-month with [other] on the W3C XSD 1.1 Part 2
  /// §D.2.1 / §E.3.4 timeline (clamping absent day to the last day of [month]
  /// in [year]).
  XsdOrdering compareTimelineTo(XsdGYearMonth other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    return compareXsdGregorianPartialTimeline(
      yearA: year,
      monthA: month,
      tzA: timezoneOffsetMinutes,
      yearB: other.year,
      monthB: other.month,
      tzB: other.timezoneOffsetMinutes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdGYearMonth &&
          year == other.year &&
          month == other.month &&
          timezoneOffsetMinutes == other.timezoneOffsetMinutes);

  @override
  int get hashCode => Object.hash(year, month, timezoneOffsetMinutes);

  @override
  String toString() =>
      '${formatXsdYear(year)}-${formatTwoDigits(month)}'
      '${formatXsdTimezone(timezoneOffsetMinutes)}';
}

/// Immutable recurring Gregorian month value representing W3C XSD 1.1
/// `xsd:gMonth`.
final class XsdGMonth {
  const XsdGMonth._(this.month, this.timezoneOffsetMinutes);

  /// Creates an [XsdGMonth], throwing [RangeError] if [month] is outside
  /// `1..12` or [timezoneOffsetMinutes] is outside `-840..840`.
  factory XsdGMonth(int month, {int? timezoneOffsetMinutes}) {
    RangeError.checkValueInInterval(month, 1, 12, 'month');
    final tz = normalizeAndCheckTimezoneOffset(timezoneOffsetMinutes);
    return XsdGMonth._(month, tz);
  }

  /// Month of year (`1..12`).
  final int month;

  /// Optional timezone offset in minutes (`-840..840`).
  final int? timezoneOffsetMinutes;

  /// Parses `input.substring(start, end)` as `xsd:gMonth`, or throws
  /// [FormatException].
  static XsdGMonth parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdGMonth(input, start, resolvedEnd, decode: true);
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'gMonth',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` as `xsd:gMonth`, or returns `null`.
  static XsdGMonth? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdGMonth(input, start, resolvedEnd, decode: true).$1;
  }

  /// Compares this recurring Gregorian month with [other] on the W3C XSD 1.1
  /// Part 2 §D.2.1 / §E.3.4 timeline (using leap year `1972` and clamping
  /// absent day to the last day of [month]).
  XsdOrdering compareTimelineTo(XsdGMonth other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    return compareXsdGregorianPartialTimeline(
      monthA: month,
      tzA: timezoneOffsetMinutes,
      monthB: other.month,
      tzB: other.timezoneOffsetMinutes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdGMonth &&
          month == other.month &&
          timezoneOffsetMinutes == other.timezoneOffsetMinutes);

  @override
  int get hashCode => Object.hash(month, timezoneOffsetMinutes);

  @override
  String toString() =>
      '--${formatTwoDigits(month)}${formatXsdTimezone(timezoneOffsetMinutes)}';
}

/// Immutable recurring Gregorian month-day value representing W3C XSD 1.1
/// `xsd:gMonthDay` (`--02-29` is valid per leap year `1972`).
final class XsdGMonthDay {
  const XsdGMonthDay._(this.month, this.day, this.timezoneOffsetMinutes);

  /// Creates an [XsdGMonthDay], validating `(month, day)` against leap year
  /// `1972` so February 29 is permitted while February 30 and April 31 throw
  /// [RangeError].
  factory XsdGMonthDay(int month, int day, {int? timezoneOffsetMinutes}) {
    checkValidYearMonthDay(1972, month, day);
    final tz = normalizeAndCheckTimezoneOffset(timezoneOffsetMinutes);
    return XsdGMonthDay._(month, day, tz);
  }

  /// Month of year (`1..12`).
  final int month;

  /// Day of month (`1..31`, constrained by [month] in a leap year).
  final int day;

  /// Optional timezone offset in minutes (`-840..840`).
  final int? timezoneOffsetMinutes;

  /// Parses `input.substring(start, end)` as `xsd:gMonthDay`, or throws
  /// [FormatException].
  static XsdGMonthDay parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdGMonthDay(input, start, resolvedEnd, decode: true);
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'gMonthDay',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` as `xsd:gMonthDay`, or returns `null`.
  static XsdGMonthDay? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdGMonthDay(input, start, resolvedEnd, decode: true).$1;
  }

  /// Compares this recurring Gregorian month-day with [other] on the W3C XSD
  /// 1.1 Part 2 §D.2.1 / §E.3.4 leap-year `1972` reference timeline.
  XsdOrdering compareTimelineTo(XsdGMonthDay other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    return compareXsdGregorianPartialTimeline(
      monthA: month,
      dayA: day,
      tzA: timezoneOffsetMinutes,
      monthB: other.month,
      dayB: other.day,
      tzB: other.timezoneOffsetMinutes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdGMonthDay &&
          month == other.month &&
          day == other.day &&
          timezoneOffsetMinutes == other.timezoneOffsetMinutes);

  @override
  int get hashCode => Object.hash(month, day, timezoneOffsetMinutes);

  @override
  String toString() =>
      '--${formatTwoDigits(month)}-${formatTwoDigits(day)}'
      '${formatXsdTimezone(timezoneOffsetMinutes)}';
}

/// Immutable recurring day-of-month value representing W3C XSD 1.1 `xsd:gDay`.
final class XsdGDay {
  const XsdGDay._(this.day, this.timezoneOffsetMinutes);

  /// Creates an [XsdGDay], throwing [RangeError] if [day] is outside `1..31`.
  factory XsdGDay(int day, {int? timezoneOffsetMinutes}) {
    RangeError.checkValueInInterval(day, 1, 31, 'day');
    final tz = normalizeAndCheckTimezoneOffset(timezoneOffsetMinutes);
    return XsdGDay._(day, tz);
  }

  /// Day of month (`1..31`).
  final int day;

  /// Optional timezone offset in minutes (`-840..840`).
  final int? timezoneOffsetMinutes;

  /// Parses `input.substring(start, end)` as `xsd:gDay`, or throws
  /// [FormatException].
  static XsdGDay parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdGDay(input, start, resolvedEnd, decode: true);
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'gDay',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` as `xsd:gDay`, or returns `null`.
  static XsdGDay? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdGDay(input, start, resolvedEnd, decode: true).$1;
  }

  /// Compares this recurring Gregorian day-of-month with [other] on the W3C
  /// XSD 1.1 Part 2 §D.2.1 / §E.3.4 `1972-12` reference timeline.
  XsdOrdering compareTimelineTo(XsdGDay other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    return compareXsdGregorianPartialTimeline(
      dayA: day,
      tzA: timezoneOffsetMinutes,
      dayB: other.day,
      tzB: other.timezoneOffsetMinutes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdGDay &&
          day == other.day &&
          timezoneOffsetMinutes == other.timezoneOffsetMinutes);

  @override
  int get hashCode => Object.hash(day, timezoneOffsetMinutes);

  @override
  String toString() =>
      '---${formatTwoDigits(day)}${formatXsdTimezone(timezoneOffsetMinutes)}';
}

/// Package-internal scanner for `xsd:date`.
(XsdDate?, (int, String)?) scanXsdDate(
  String input,
  int start,
  int end, {
  required bool decode,
}) {
  final yRes = scanXsdYearFrag(input, start, end);
  if (yRes.errorReason != null) {
    return (null, (yRes.errorOffset, yRes.errorReason!));
  }
  final i = yRes.nextIndex;
  if (i + 6 > end ||
      input.codeUnitAt(i) != 0x2D ||
      input.codeUnitAt(i + 3) != 0x2D) {
    return (null, (i, 'expected "-MM-DD" in xsd:date'));
  }
  final month = parseFixedTwoDigits(input, i + 1, end, 1, 12);
  if (month < 0) {
    return (null, (i + 1, 'month must be 01..12'));
  }
  final maxDay = daysInCalendarMonth(yRes.year, month);
  final day = parseFixedTwoDigits(input, i + 4, end, 1, maxDay);
  if (day < 0) {
    return (null, (i + 4, 'day is out of range for $month/${yRes.year}'));
  }
  final tzRes = scanXsdTimezoneTail(input, i + 6, end, requireTimezone: false);
  if (tzRes.$2 != null) {
    return (null, tzRes.$2);
  }
  return (decode ? XsdDate._(yRes.year, month, day, tzRes.$1) : null, null);
}

/// Package-internal scanner for `xsd:time`.
(XsdTime?, (int, String)?) scanXsdTime(
  String input,
  int start,
  int end, {
  required bool decode,
}) {
  final tRes = scanXsdTimeFrag(input, start, end, decode: decode);
  if (tRes.$5 != null) {
    return (null, tRes.$5);
  }
  final tzRes = scanXsdTimezoneTail(
    input,
    tRes.$4,
    end,
    requireTimezone: false,
  );
  if (tzRes.$2 != null) {
    return (null, tzRes.$2);
  }
  if (!decode) {
    return (null, null);
  }
  final hour = tRes.$1 == 24 ? 0 : tRes.$1;
  return (XsdTime._(hour, tRes.$2, tRes.$3!, tzRes.$1), null);
}

/// Package-internal scanner for `xsd:gYear`.
(XsdGYear?, (int, String)?) scanXsdGYear(
  String input,
  int start,
  int end, {
  required bool decode,
}) {
  final yRes = scanXsdYearFrag(input, start, end);
  if (yRes.errorReason != null) {
    return (null, (yRes.errorOffset, yRes.errorReason!));
  }
  final tzRes = scanXsdTimezoneTail(
    input,
    yRes.nextIndex,
    end,
    requireTimezone: false,
  );
  if (tzRes.$2 != null) {
    return (null, tzRes.$2);
  }
  return (decode ? XsdGYear._(yRes.year, tzRes.$1) : null, null);
}

/// Package-internal scanner for `xsd:gYearMonth`.
(XsdGYearMonth?, (int, String)?) scanXsdGYearMonth(
  String input,
  int start,
  int end, {
  required bool decode,
}) {
  final yRes = scanXsdYearFrag(input, start, end);
  if (yRes.errorReason != null) {
    return (null, (yRes.errorOffset, yRes.errorReason!));
  }
  final i = yRes.nextIndex;
  if (i + 3 > end || input.codeUnitAt(i) != 0x2D) {
    return (null, (i, 'expected "-MM" in xsd:gYearMonth'));
  }
  final month = parseFixedTwoDigits(input, i + 1, end, 1, 12);
  if (month < 0) {
    return (null, (i + 1, 'month must be 01..12'));
  }
  final tzRes = scanXsdTimezoneTail(input, i + 3, end, requireTimezone: false);
  if (tzRes.$2 != null) {
    return (null, tzRes.$2);
  }
  return (decode ? XsdGYearMonth._(yRes.year, month, tzRes.$1) : null, null);
}

/// Package-internal scanner for `xsd:gMonth`.
(XsdGMonth?, (int, String)?) scanXsdGMonth(
  String input,
  int start,
  int end, {
  required bool decode,
}) {
  if (start + 4 > end ||
      input.codeUnitAt(start) != 0x2D ||
      input.codeUnitAt(start + 1) != 0x2D) {
    return (null, (start, 'expected "--MM" in xsd:gMonth'));
  }
  final month = parseFixedTwoDigits(input, start + 2, end, 1, 12);
  if (month < 0) {
    return (null, (start + 2, 'month must be 01..12'));
  }
  final tzRes = scanXsdTimezoneTail(
    input,
    start + 4,
    end,
    requireTimezone: false,
  );
  if (tzRes.$2 != null) {
    return (null, tzRes.$2);
  }
  return (decode ? XsdGMonth._(month, tzRes.$1) : null, null);
}

/// Package-internal scanner for `xsd:gMonthDay`.
(XsdGMonthDay?, (int, String)?) scanXsdGMonthDay(
  String input,
  int start,
  int end, {
  required bool decode,
}) {
  if (start + 7 > end ||
      input.codeUnitAt(start) != 0x2D ||
      input.codeUnitAt(start + 1) != 0x2D ||
      input.codeUnitAt(start + 4) != 0x2D) {
    return (null, (start, 'expected "--MM-DD" in xsd:gMonthDay'));
  }
  final month = parseFixedTwoDigits(input, start + 2, end, 1, 12);
  if (month < 0) {
    return (null, (start + 2, 'month must be 01..12'));
  }
  final maxDay = daysInCalendarMonth(1972, month);
  final day = parseFixedTwoDigits(input, start + 5, end, 1, maxDay);
  if (day < 0) {
    return (null, (start + 5, 'day is out of range for month $month'));
  }
  final tzRes = scanXsdTimezoneTail(
    input,
    start + 7,
    end,
    requireTimezone: false,
  );
  if (tzRes.$2 != null) {
    return (null, tzRes.$2);
  }
  return (decode ? XsdGMonthDay._(month, day, tzRes.$1) : null, null);
}

/// Package-internal scanner for `xsd:gDay`.
(XsdGDay?, (int, String)?) scanXsdGDay(
  String input,
  int start,
  int end, {
  required bool decode,
}) {
  if (start + 5 > end ||
      input.codeUnitAt(start) != 0x2D ||
      input.codeUnitAt(start + 1) != 0x2D ||
      input.codeUnitAt(start + 2) != 0x2D) {
    return (null, (start, 'expected "---DD" in xsd:gDay'));
  }
  final day = parseFixedTwoDigits(input, start + 3, end, 1, 31);
  if (day < 0) {
    return (null, (start + 3, 'day must be 01..31'));
  }
  final tzRes = scanXsdTimezoneTail(
    input,
    start + 5,
    end,
    requireTimezone: false,
  );
  if (tzRes.$2 != null) {
    return (null, tzRes.$2);
  }
  return (decode ? XsdGDay._(day, tzRes.$1) : null, null);
}
