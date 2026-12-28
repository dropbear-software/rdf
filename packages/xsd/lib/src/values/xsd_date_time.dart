import '../calendar_kernel.dart';
import '../char_table.dart';
import '../diagnostics.dart';
import '../ordering.dart';
import 'xsd_decimal.dart';

final BigInt _ten = BigInt.from(10);
final BigInt _sixty = BigInt.from(60);
final BigInt _maxEpochMs = BigInt.from(kMaxDateTimeEpochMilliseconds);

/// Immutable 7-property calendar value representing the W3C XSD 1.1
/// `xsd:dateTime` primitive value space (shared by `xsd:dateTime` and
/// `xsd:dateTimeStamp`).
///
/// Equality (`==`) and [hashCode] implement XSD 1.1 7-property value identity,
/// keeping unzoned (`null`), UTC (`0`), and non-zero timezone offsets (`-300`)
/// distinct.
final class XsdDateTime {
  const XsdDateTime._(
    this.year,
    this.month,
    this.day,
    this.hour,
    this.minute,
    this.second,
    this.timezoneOffsetMinutes,
  );

  /// Maximum supported absolute calendar year (`2^53 - 1`).
  static const int maxSafeYear = kMaxSafeCalendarYear;

  /// Creates an [XsdDateTime], rolling end-of-day `24:00:00` forward to
  /// `00:00:00` of the next calendar day.
  ///
  /// Throws [RangeError] if any component or precision invariant is violated.
  factory XsdDateTime(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
    XsdDecimal? second,
    int? timezoneOffsetMinutes,
  ]) {
    final normYear = year == 0 ? 0 : year;
    checkValidYearMonthDay(normYear, month, day);
    final sec = second ?? XsdDecimal.zero;
    final tz = normalizeAndCheckTimezoneOffset(timezoneOffsetMinutes);

    if (sec.isNegative || sec >= _sixtyDecimal) {
      throw RangeError('second ($sec) must satisfy 0 <= second < 60.');
    }

    var y = normYear;
    var m = month;
    var d = day;
    var h = hour == 0 ? 0 : hour;
    final min = minute == 0 ? 0 : minute;
    RangeError.checkValueInInterval(min, 0, 59, 'minute');

    if (h == 24) {
      if (min != 0 || !sec.isZero) {
        throw RangeError('hour 24 is only valid for 24:00:00.');
      }
      final rolled = rollNextCalendarDay(y, m, d);
      if (rolled.$1 > maxSafeYear) {
        throw RangeError(
          '24:00:00 rollover exceeds maxSafeYear ($maxSafeYear).',
        );
      }
      y = rolled.$1;
      m = rolled.$2;
      d = rolled.$3;
      h = 0;
    } else {
      RangeError.checkValueInInterval(h, 0, 23, 'hour');
    }

    return XsdDateTime._(y, m, d, h, min, sec, tz);
  }

  /// Creates an [XsdDateTime] from a `dart:core` [dateTime], preserving `Z`
  /// (`0`) when `dateTime.isUtc` and encoding `dateTime.timeZoneOffset` when
  /// local.
  ///
  /// Throws [UnsupportedError] if a historical local [dateTime] carries a
  /// sub-minute LMT timezone offset (`inSeconds % 60 != 0`) or an offset
  /// exceeding `±14:00` (`|inMinutes| > 840`).
  factory XsdDateTime.fromDateTime(DateTime dateTime) {
    final int tzMinutes;
    if (dateTime.isUtc) {
      tzMinutes = 0;
    } else {
      final offset = dateTime.timeZoneOffset;
      if (offset.inSeconds % 60 != 0 || offset.inMinutes.abs() > 840) {
        throw UnsupportedError(
          'Local DateTime offset ($offset) cannot be represented losslessly '
          'in XSD ±hh:mm timezone format.',
        );
      }
      tzMinutes = offset.inMinutes == 0 ? 0 : offset.inMinutes;
    }

    final subSecMicros = dateTime.millisecond * 1000 + dateTime.microsecond;
    final totalMicros =
        BigInt.from(dateTime.second) * BigInt.from(1000000) +
        BigInt.from(subSecMicros);
    final sec = XsdDecimal.fromUnscaled(totalMicros, 6);

    return XsdDateTime._(
      dateTime.year,
      dateTime.month,
      dateTime.day,
      dateTime.hour,
      dateTime.minute,
      sec,
      tzMinutes,
    );
  }

  static final XsdDecimal _sixtyDecimal = XsdDecimal.fromInt(60);

  /// Proleptic Gregorian year (`0` = 1 BCE; within `±maxSafeYear`).
  final int year;

  /// Month of year (`1..12`).
  final int month;

  /// Day of month (`1..31`).
  final int day;

  /// Hour of day (`0..23` after `24:00:00` rollover).
  final int hour;

  /// Minute of hour (`0..59`).
  final int minute;

  /// Second of minute (`0 <= second < 60`).
  final XsdDecimal second;

  /// Timezone offset in minutes (`-840..840`), or `null` when unzoned.
  final int? timezoneOffsetMinutes;

  /// Parses `input.substring(start, end)` according to XSD 1.1 `xsd:dateTime`,
  /// or throws a [FormatException].
  static XsdDateTime parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdDateTime(
      input,
      start,
      resolvedEnd,
      requireTimezone: false,
      decode: true,
    );
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'dateTime',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` according to XSD 1.1 `xsd:dateTime`,
  /// or returns `null` if invalid.
  static XsdDateTime? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdDateTime(
      input,
      start,
      resolvedEnd,
      requireTimezone: false,
      decode: true,
    ).$1;
  }

  /// Converts this timestamp to a UTC `dart:core` [DateTime] when
  /// [timezoneOffsetMinutes] is non-null, fractional seconds fit the active
  /// runtime (`scale <= 3` on `dart2js`, `scale <= 6` on `vm`/`dart2wasm`),
  /// and the resulting UTC instant lies within `±100,000,000` days of Unix
  /// epoch, or returns `null` otherwise.
  DateTime? tryToUtcDateTime() {
    final tz = timezoneOffsetMinutes;
    if (tz == null) {
      return null;
    }
    final isJs = identical(1, 1.0);
    final maxAllowedScale = isJs ? 3 : 6;
    if (second.scale > maxAllowedScale) {
      return null;
    }

    final epochDays = daysFromUnixEpoch(year, month, day);
    final totalMinutes =
        epochDays * BigInt.from(1440) + BigInt.from(hour * 60 + minute - tz);
    final secInMicros = second.unscaledValue * _ten.pow(6 - second.scale);
    final epochMicros =
        totalMinutes * _sixty * BigInt.from(1000000) + secInMicros;
    final maxEpochMicros = _maxEpochMs * BigInt.from(1000);
    if (epochMicros.abs() > maxEpochMicros) {
      return null;
    }
    return isJs
        ? DateTime.fromMillisecondsSinceEpoch(
            (epochMicros ~/ BigInt.from(1000)).toInt(),
            isUtc: true,
          )
        : DateTime.fromMicrosecondsSinceEpoch(epochMicros.toInt(), isUtc: true);
  }

  /// Converts this timestamp to a UTC `dart:core` [DateTime], or throws
  /// [UnsupportedError] when unzoned, when fractional precision exceeds the
  /// active runtime's `DateTime` resolution, or when outside `DateTime` epoch
  /// bounds.
  DateTime toUtcDateTime() {
    final converted = tryToUtcDateTime();
    if (converted != null) {
      return converted;
    }
    throw UnsupportedError(
      'Cannot convert XsdDateTime($this) to UTC DateTime without loss.',
    );
  }

  /// Compares this timestamp with [other] on the W3C XSD 1.1 Part 2 §3.3.7.1
  /// timeline.
  ///
  /// Zoned timestamps denoting the same UTC instant (`"2002-10-10T17:00:00Z"`
  /// and `"2002-10-10T12:00:00-05:00"`) return [XsdOrdering.equal] even though
  /// 7-property `==` treats them as distinct values. Comparing a zoned
  /// timestamp against an unzoned timestamp within the `±14:00` (`±840`-minute)
  /// timezone uncertainty window returns [XsdOrdering.indeterminate].
  XsdOrdering compareTimelineTo(XsdDateTime other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    return compareXsdTimeline(
      yearA: year,
      monthA: month,
      dayA: day,
      hourA: hour,
      minuteA: minute,
      secondA: second,
      tzA: timezoneOffsetMinutes,
      yearB: other.year,
      monthB: other.month,
      dayB: other.day,
      hourB: other.hour,
      minuteB: other.minute,
      secondB: other.second,
      tzB: other.timezoneOffsetMinutes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdDateTime &&
          year == other.year &&
          month == other.month &&
          day == other.day &&
          hour == other.hour &&
          minute == other.minute &&
          second == other.second &&
          timezoneOffsetMinutes == other.timezoneOffsetMinutes);

  @override
  int get hashCode => Object.hash(
    year,
    month,
    day,
    hour,
    minute,
    second,
    timezoneOffsetMinutes,
  );

  /// Formats the canonical XSD 1.1 `xsd:dateTime` lexical string.
  @override
  String toString() =>
      '${formatXsdYear(year)}-${formatTwoDigits(month)}-${formatTwoDigits(day)}'
      'T${formatXsdTimeFields(hour, minute, second)}'
      '${formatXsdTimezone(timezoneOffsetMinutes)}';
}

/// Formats `hh:mm:ss(.s+)?` with two-digit integer seconds and stripped
/// trailing fractional zeros.
String formatXsdTimeFields(int hour, int minute, XsdDecimal second) {
  final hh = formatTwoDigits(hour);
  final mm = formatTwoDigits(minute);
  if (second.scale == 0) {
    final whole = second.unscaledValue.toInt();
    return '$hh:$mm:${formatTwoDigits(whole)}';
  }
  final scalePow = _ten.pow(second.scale);
  final whole = (second.unscaledValue ~/ scalePow).toInt();
  final frac = second.unscaledValue
      .remainder(scalePow)
      .toString()
      .padLeft(second.scale, '0');
  return '$hh:$mm:${formatTwoDigits(whole)}.$frac';
}

/// Package-internal scanner for `hh:mm:ss(.s+)?` starting at [pos], returning
/// `(hour, minute, second, nextPos, error)` where `hour == 24` is permitted
/// solely when `minute == 0 && second.isZero`.
(int, int, XsdDecimal?, int, (int, String)?) scanXsdTimeFrag(
  String input,
  int pos,
  int end, {
  required bool decode,
}) {
  if (pos + 8 > end ||
      input.codeUnitAt(pos + 2) != 0x3A ||
      input.codeUnitAt(pos + 5) != 0x3A) {
    return (0, 0, null, pos, (pos, 'expected "hh:mm:ss" time fragment'));
  }

  final hh = parseFixedTwoDigits(input, pos, end, 0, 24);
  if (hh < 0) {
    return (0, 0, null, pos, (pos, 'hour must be 00..24'));
  }
  final mm = parseFixedTwoDigits(input, pos + 3, end, 0, 59);
  if (mm < 0) {
    return (0, 0, null, pos + 3, (pos + 3, 'minute must be 00..59'));
  }
  final ss = parseFixedTwoDigits(input, pos + 6, end, 0, 59);
  if (ss < 0) {
    return (
      0,
      0,
      null,
      pos + 6,
      (pos + 6, 'second must be 00..59 (leap second 60 is disallowed)'),
    );
  }

  var i = pos + 8;
  var fracStart = i;
  var sigFracEnd = i;
  if (i < end && input.codeUnitAt(i) == 0x2E) {
    i++;
    fracStart = i;
    while (i < end && isAsciiDigit(input.codeUnitAt(i))) {
      i++;
    }
    if (i == fracStart) {
      return (
        0,
        0,
        null,
        fracStart,
        (fracStart, 'expected fractional digits after "." in seconds'),
      );
    }
    sigFracEnd = i;
    while (sigFracEnd > fracStart && input.codeUnitAt(sigFracEnd - 1) == 0x30) {
      sigFracEnd--;
    }
  }

  final scale = sigFracEnd - fracStart;
  if (scale > XsdDecimal.maxScale) {
    return (
      0,
      0,
      null,
      fracStart + XsdDecimal.maxScale,
      (
        fracStart + XsdDecimal.maxScale,
        'fractional seconds exceed ${XsdDecimal.maxScale} digits',
      ),
    );
  }

  if (hh == 24 && (mm != 0 || ss != 0 || scale != 0)) {
    return (
      0,
      0,
      null,
      pos,
      (pos, 'end-of-day hour 24 requires 24:00:00(.0*)'),
    );
  }

  if (!decode) {
    return (hh, mm, null, i, null);
  }

  final XsdDecimal secValue;
  if (scale == 0) {
    secValue = XsdDecimal.fromInt(ss);
  } else {
    final unscaled =
        BigInt.from(ss) * _ten.pow(scale) +
        BigInt.parse(input.substring(fracStart, sigFracEnd));
    secValue = XsdDecimal.fromUnscaled(unscaled, scale);
  }
  return (hh, mm, secValue, i, null);
}

/// Package-internal scanner and decoder for `xsd:dateTime` and
/// `xsd:dateTimeStamp`.
(XsdDateTime?, (int, String)?) scanXsdDateTime(
  String input,
  int start,
  int end, {
  required bool requireTimezone,
  required bool decode,
}) {
  final yRes = scanXsdYearFrag(input, start, end);
  if (yRes.errorReason != null) {
    return (null, (yRes.errorOffset, yRes.errorReason!));
  }

  final i = yRes.nextIndex;
  if (i + 6 >= end ||
      input.codeUnitAt(i) != 0x2D ||
      input.codeUnitAt(i + 3) != 0x2D ||
      input.codeUnitAt(i + 6) != 0x54) {
    return (null, (i, 'expected "-MM-DDT" in dateTime'));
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

  final tRes = scanXsdTimeFrag(input, i + 7, end, decode: decode);
  if (tRes.$5 != null) {
    return (null, tRes.$5);
  }

  var year = yRes.year;
  var m = month;
  var d = day;
  var hour = tRes.$1;
  if (hour == 24) {
    final rolled = rollNextCalendarDay(year, m, d);
    if (rolled.$1 > kMaxSafeCalendarYear) {
      return (
        null,
        (start, '24:00:00 rollover exceeds ±(2^53 - 1) year limit'),
      );
    }
    year = rolled.$1;
    m = rolled.$2;
    d = rolled.$3;
    hour = 0;
  }

  final tzRes = scanXsdTimezoneTail(
    input,
    tRes.$4,
    end,
    requireTimezone: requireTimezone,
  );
  if (tzRes.$2 != null) {
    return (null, tzRes.$2);
  }

  if (!decode) {
    return (null, null);
  }

  return (XsdDateTime._(year, m, d, hour, tRes.$2, tRes.$3!, tzRes.$1), null);
}
