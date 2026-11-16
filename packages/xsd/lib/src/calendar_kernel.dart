import 'char_table.dart';

/// Maximum absolute calendar year (`2^53 - 1`), exact across Native VM,
/// `dart2js`, and `dart2wasm`.
const int kMaxSafeCalendarYear = 9007199254740991;

/// Exact decimal digits of [kMaxSafeCalendarYear].
const String _kMaxSafeYearDigits = '9007199254740991';

/// Maximum absolute UTC epoch milliseconds supported by `dart:core` [DateTime]
/// (`±100,000,000` days).
const int kMaxDateTimeEpochMilliseconds = 8640000000000000;

/// Returns `true` if proleptic Gregorian [year] is a leap year under W3C XSD
/// 1.1 Section 3.3.7 (where astronomical year `0` = 1 BCE is a leap year).
@pragma('vm:prefer-inline')
bool isProlepticLeapYear(int year) =>
    (year % 4 == 0) && (year % 100 != 0 || year % 400 == 0);

/// Returns the number of days (`28..31`) in [month] (`1..12`) of proleptic
/// Gregorian [year].
int daysInCalendarMonth(int year, int month) => switch (month) {
  1 || 3 || 5 || 7 || 8 || 10 || 12 => 31,
  4 || 6 || 9 || 11 => 30,
  2 => isProlepticLeapYear(year) ? 29 : 28,
  _ => throw RangeError.range(month, 1, 12, 'month'),
};

/// Validates calendar [year], [month], and [day] in constructors, throwing
/// [RangeError] if out of bounds.
void checkValidYearMonthDay(int year, int month, int day) {
  RangeError.checkValueInInterval(
    year,
    -kMaxSafeCalendarYear,
    kMaxSafeCalendarYear,
    'year',
  );
  RangeError.checkValueInInterval(month, 1, 12, 'month');
  RangeError.checkValueInInterval(
    day,
    1,
    daysInCalendarMonth(year, month),
    'day',
  );
}

/// Validates optional [timezoneOffsetMinutes] (`-840..840`) in constructors and
/// normalizes `-0` to `0`.
int? normalizeAndCheckTimezoneOffset(int? timezoneOffsetMinutes) {
  if (timezoneOffsetMinutes == null) {
    return null;
  }
  RangeError.checkValueInInterval(
    timezoneOffsetMinutes,
    -840,
    840,
    'timezoneOffsetMinutes',
  );
  return timezoneOffsetMinutes == 0 ? 0 : timezoneOffsetMinutes;
}

/// Rolls `(year, month, day)` forward by one calendar day (used for XSD 1.1
/// end-of-day `24:00:00` normalization).
(int, int, int) rollNextCalendarDay(int year, int month, int day) {
  var y = year;
  var m = month;
  var d = day + 1;
  if (d > daysInCalendarMonth(y, m)) {
    d = 1;
    m++;
    if (m > 12) {
      m = 1;
      y++;
    }
  }
  return (y, m, d);
}

/// Computes exact proleptic Gregorian days since `1970-01-01` using Howard
/// Hinnant's civil-to-days formula in [BigInt].
BigInt daysFromUnixEpoch(int year, int month, int day) {
  final y = BigInt.from(year) - (month <= 2 ? BigInt.one : BigInt.zero);
  final era = (y >= BigInt.zero ? y : y - BigInt.from(399)) ~/ BigInt.from(400);
  final yoe = (y - era * BigInt.from(400)).toInt();
  final doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) ~/ 5 + day - 1;
  final doe = yoe * 365 + yoe ~/ 4 - yoe ~/ 100 + doy;
  return era * BigInt.from(146097) + BigInt.from(doe) - BigInt.from(719468);
}

/// Formats XSD 1.1 `yearFrag` (`0000`, `-0001`, `2026`, `10000`).
String formatXsdYear(int year) {
  final absDigits = year.abs().toString().padLeft(4, '0');
  return year < 0 ? '-$absDigits' : absDigits;
}

/// Formats a 2-digit calendar component (`01..59`).
@pragma('vm:prefer-inline')
String formatTwoDigits(int value) => value < 10 ? '0$value' : value.toString();

/// Formats XSD 1.1 canonical `timezoneFrag` (`""`, `"Z"`, `"+02:00"`,
/// `"-05:00"`).
String formatXsdTimezone(int? timezoneOffsetMinutes) {
  if (timezoneOffsetMinutes == null) {
    return '';
  }
  if (timezoneOffsetMinutes == 0) {
    return 'Z';
  }
  final sign = timezoneOffsetMinutes < 0 ? '-' : '+';
  final absMin = timezoneOffsetMinutes.abs();
  final hh = formatTwoDigits(absMin ~/ 60);
  final mm = formatTwoDigits(absMin % 60);
  return '$sign$hh:$mm';
}

/// Result of scanning XSD 1.1 `yearFrag` at `[start, end)`.
final class YearScanResult {
  /// Creates a valid year scan result advancing to [nextIndex].
  const YearScanResult.ok(this.year, this.nextIndex)
    : errorOffset = -1,
      errorReason = null;

  /// Creates an invalid year scan result at [errorOffset].
  const YearScanResult.err(this.errorOffset, this.errorReason)
    : year = 0,
      nextIndex = -1;

  /// Parsed year value (`±kMaxSafeCalendarYear`).
  final int year;

  /// Next UTF-16 index immediately following `yearFrag`.
  final int nextIndex;

  /// Failure offset when invalid (`< 0` when valid).
  final int errorOffset;

  /// Error description when invalid.
  final String? errorReason;
}

/// Scans XSD 1.1 `yearFrag ::= '-'? (([1-9][0-9]{3,}) | ('0'[0-9]{3}))`.
YearScanResult scanXsdYearFrag(String input, int start, int end) {
  if (start >= end) {
    return YearScanResult.err(start, 'expected 4-digit year');
  }

  var i = start;
  var isNeg = false;
  final firstCu = input.codeUnitAt(i);
  if (firstCu == 0x2B) {
    return YearScanResult.err(i, 'leading "+" is not allowed on XSD year');
  }
  if (firstCu == 0x2D) {
    isNeg = true;
    i++;
  }

  final digitStart = i;
  while (i < end && isAsciiDigit(input.codeUnitAt(i))) {
    i++;
  }
  final digitEnd = i;
  final digitLen = digitEnd - digitStart;

  if (digitLen < 4) {
    return YearScanResult.err(start, 'XSD year requires at least 4 digits');
  }
  if (digitLen > 4 && input.codeUnitAt(digitStart) == 0x30) {
    return YearScanResult.err(
      digitStart,
      'leading zero is forbidden on >4-digit XSD years',
    );
  }
  if (isNeg &&
      digitLen == 4 &&
      input.codeUnitAt(digitStart) == 0x30 &&
      input.codeUnitAt(digitStart + 1) == 0x30 &&
      input.codeUnitAt(digitStart + 2) == 0x30 &&
      input.codeUnitAt(digitStart + 3) == 0x30) {
    return YearScanResult.err(start, '"-0000" is not a valid XSD 1.1 year');
  }

  if (digitLen > _kMaxSafeYearDigits.length) {
    return YearScanResult.err(start, 'XSD year exceeds ±(2^53 - 1) limit');
  }
  if (digitLen == _kMaxSafeYearDigits.length) {
    for (var k = 0; k < digitLen; k++) {
      final a = input.codeUnitAt(digitStart + k);
      final b = _kMaxSafeYearDigits.codeUnitAt(k);
      if (a != b) {
        if (a > b) {
          return YearScanResult.err(
            start,
            'XSD year exceeds ±(2^53 - 1) limit',
          );
        }
        break;
      }
    }
  }

  var mag = 0;
  for (var p = digitStart; p < digitEnd; p++) {
    mag = mag * 10 + (input.codeUnitAt(p) - 0x30);
  }
  return YearScanResult.ok(mag == 0 ? 0 : (isNeg ? -mag : mag), digitEnd);
}

/// Parses exactly 2 ASCII digits at `[pos, pos + 2)` in `[min, max]`, or
/// returns `-1` if malformed or out of range.
int parseFixedTwoDigits(String input, int pos, int end, int min, int max) {
  if (pos + 2 > end) {
    return -1;
  }
  final c0 = input.codeUnitAt(pos);
  final c1 = input.codeUnitAt(pos + 1);
  if (!isAsciiDigit(c0) || !isAsciiDigit(c1)) {
    return -1;
  }
  final v = (c0 - 0x30) * 10 + (c1 - 0x30);
  return (v >= min && v <= max) ? v : -1;
}

/// Scans XSD 1.1 `timezoneFrag` (`Z | [+-]((0[0-9]|1[0-3]):[0-5][0-9] | 14:00)`)
/// from [pos] to [end].
(int?, (int, String)?) scanXsdTimezoneTail(
  String input,
  int pos,
  int end, {
  required bool requireTimezone,
}) {
  if (pos == end) {
    if (requireTimezone) {
      return (null, (pos, 'timezone offset is required'));
    }
    return (null, null);
  }

  final signCu = input.codeUnitAt(pos);
  if (signCu == 0x5A) {
    // 'Z'
    if (pos + 1 != end) {
      return (null, (pos + 1, 'unexpected characters after "Z" timezone'));
    }
    return (0, null);
  }

  if (signCu != 0x2B && signCu != 0x2D) {
    return (null, (pos, 'expected timezone ("Z" or "±hh:mm")'));
  }
  if (pos + 6 != end || input.codeUnitAt(pos + 3) != 0x3A) {
    return (null, (pos, 'malformed timezone offset; expected "±hh:mm"'));
  }

  final hh = parseFixedTwoDigits(input, pos + 1, end, 0, 14);
  final mm = parseFixedTwoDigits(input, pos + 4, end, 0, 59);
  if (hh < 0 || mm < 0 || (hh == 14 && mm != 0)) {
    return (
      null,
      (
        pos,
        'timezone offset must be within -14:00..+14:00 with 00..59 minutes',
      ),
    );
  }

  final total = hh * 60 + mm;
  if (total == 0) {
    return (0, null);
  }
  return (signCu == 0x2D ? -total : total, null);
}
