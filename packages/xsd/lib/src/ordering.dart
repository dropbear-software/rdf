/// Four-valued W3C XSD 1.1 Part 2 partial and timeline ordering kernel for
/// calendar and duration value spaces.
///
/// XSD 1.1 separates 7-property structural identity (`operator ==`,
/// [Object.hashCode], and `XsdValueKey`) from value ordering:
///
/// * [compareXsdTimeline] orders `xsd:dateTime`, `xsd:date`, and `xsd:time`
///   values on the UTC timeline with the normative `±14:00` (`±840`-minute)
///   timezone-uncertainty cushion (§3.3.7.1 & §E.3.4).
/// * [compareXsdGregorianPartialTimeline] fills omitted year, month, and day
///   fields for `xsd:gYear`, `xsd:gYearMonth`, `xsd:gMonth`, `xsd:gMonthDay`,
///   and `xsd:gDay` using the `1972-12-31` leap-year reference baseline and
///   month-end clamping (§D.2.1 & §E.3.4). It remains a separate top-level
///   entry point so browser and WebAssembly builds that only evaluate SPARQL
///   1.2 `dateTime`, `date`, and `time` comparisons tree-shake Gregorian
///   partial clamping code.
/// * [compareXsdDurationFourBaselines] compares mixed month-and-second
///   [XsdDuration] pairs across the four normative W3C reference timestamps
///   using unbounded [BigInt] arithmetic (§3.3.6.1 & §E.3.3), also isolated so
///   SPARQL `yearMonthDuration` and `dayTimeDuration` callers tree-shake it.
library;

import 'calendar_kernel.dart';
import 'values/xsd_decimal.dart';
import 'values/xsd_duration.dart';

/// Base-10 radix constant for fractional-second scale alignment.
final BigInt _ten = BigInt.from(10);

/// Months per Gregorian calendar year (`12`).
final BigInt _twelve = BigInt.from(12);

/// Minutes per civil day (`24 * 60 = 1440`).
final BigInt _minPerDay = BigInt.from(1440);

/// Whole seconds per civil day (`24 * 60 * 60 = 86400`).
final BigInt _secPerDay = BigInt.from(86400);

/// Maximum XSD 1.1 timezone offset magnitude in minutes (`14 * 60 = 840`).
final BigInt _maxTzOffsetMinutes = BigInt.from(840);

/// Four-valued comparison outcome for W3C XSD 1.1 Part 2 partially ordered
/// calendar and duration value spaces.
///
/// Unlike 7-property structural value identity (`==` and [Object.hashCode]),
/// XSD 1.1 timeline and duration ordering compares positions on the UTC
/// timeline (`"2002-10-10T17:00:00Z"` and `"2002-10-10T12:00:00-05:00"` yield
/// [XsdOrdering.equal] while remaining distinct under `==`) and returns
/// [XsdOrdering.indeterminate] when timezone uncertainty (`±14:00`) or
/// month-to-day calendar variation prevents a single strict order.
enum XsdOrdering {
  /// The left operand precedes the right operand under all valid baseline or
  /// imputed-timezone assignments.
  less,

  /// The left and right operands occupy the exact same timeline instant or
  /// duration offset across all normative baselines.
  equal,

  /// The left operand follows the right operand under all valid baseline or
  /// imputed-timezone assignments.
  greater,

  /// The operands are incomparable because different valid imputed timezone
  /// offsets (`±14:00`) or W3C duration reference instants yield conflicting
  /// orders.
  indeterminate;

  /// Whether this outcome is strictly [XsdOrdering.less].
  bool get isLess => this == XsdOrdering.less;

  /// Whether this outcome is [XsdOrdering.less] or [XsdOrdering.equal].
  bool get isLessOrEqual =>
      this == XsdOrdering.less || this == XsdOrdering.equal;

  /// Whether this outcome is [XsdOrdering.equal].
  bool get isEqual => this == XsdOrdering.equal;

  /// Whether this outcome is strictly [XsdOrdering.greater].
  bool get isGreater => this == XsdOrdering.greater;

  /// Whether this outcome is [XsdOrdering.greater] or [XsdOrdering.equal].
  bool get isGreaterOrEqual =>
      this == XsdOrdering.greater || this == XsdOrdering.equal;

  /// Whether this outcome is determinate ([less], [equal], or [greater]).
  bool get isDeterminate => this != XsdOrdering.indeterminate;

  /// Whether this outcome is [XsdOrdering.indeterminate].
  bool get isIndeterminate => this == XsdOrdering.indeterminate;
}

/// Orders `xsd:dateTime`, `xsd:date`, and `xsd:time` field tuples on the W3C
/// XSD 1.1 Part 2 §3.3.7.1 / §D.2.1 / §E.3.4 timeline.
///
/// The [secondA] and [secondB] components default to [XsdDecimal.zero] when
/// omitted (as on `xsd:date`), while [tzA] and [tzB] carry signed UTC offsets
/// in minutes (`-840..840`) or `null` when unzoned.
///
/// When one operand is zoned and the other is unzoned, the unzoned wall time is
/// expanded to the closed UTC interval `[wall - 840 min, wall + 840 min]`; any
/// overlap or boundary touch with the zoned UTC instant yields
/// [XsdOrdering.indeterminate].
XsdOrdering compareXsdTimeline({
  required int yearA,
  required int monthA,
  required int dayA,
  int hourA = 0,
  int minuteA = 0,
  XsdDecimal? secondA,
  required int? tzA,
  required int yearB,
  required int monthB,
  required int dayB,
  int hourB = 0,
  int minuteB = 0,
  XsdDecimal? secondB,
  required int? tzB,
}) {
  final secA = secondA ?? XsdDecimal.zero;
  final secB = secondB ?? XsdDecimal.zero;

  // Fast path 1: identical timezone offsets (both unzoned or equal minutes).
  if (tzA == tzB) {
    if (yearA != yearB) {
      return yearA < yearB ? XsdOrdering.less : XsdOrdering.greater;
    }
    if (monthA != monthB) {
      return monthA < monthB ? XsdOrdering.less : XsdOrdering.greater;
    }
    if (dayA != dayB) {
      return dayA < dayB ? XsdOrdering.less : XsdOrdering.greater;
    }
    if (hourA != hourB) {
      return hourA < hourB ? XsdOrdering.less : XsdOrdering.greater;
    }
    if (minuteA != minuteB) {
      return minuteA < minuteB ? XsdOrdering.less : XsdOrdering.greater;
    }
    final secCmp = secA.compareTo(secB);
    return secCmp < 0
        ? XsdOrdering.less
        : (secCmp > 0 ? XsdOrdering.greater : XsdOrdering.equal);
  }

  // Fast path 2: |yearA - yearB| > 1 cannot be bridged by ±14:00 (28 hours).
  if (yearA < yearB) {
    if (yearB - yearA > 1) {
      return XsdOrdering.less;
    }
  } else if (yearA > yearB) {
    if (yearA - yearB > 1) {
      return XsdOrdering.greater;
    }
  }

  final wallMinA =
      daysFromUnixEpoch(yearA, monthA, dayA) * _minPerDay +
      BigInt.from(hourA * 60 + minuteA);
  final wallMinB =
      daysFromUnixEpoch(yearB, monthB, dayB) * _minPerDay +
      BigInt.from(hourB * 60 + minuteB);

  if (tzA != null && tzB != null) {
    final utcMinA = wallMinA - BigInt.from(tzA);
    final utcMinB = wallMinB - BigInt.from(tzB);
    return _compareMinutesAndSeconds(utcMinA, secA, utcMinB, secB);
  }

  if (tzA != null) {
    // A is zoned; B is unzoned with imputed interval [wallMinB - 840, wallMinB + 840].
    final utcMinA = wallMinA - BigInt.from(tzA);
    final minPossibleB = wallMinB - _maxTzOffsetMinutes;
    if (_compareMinutesAndSeconds(utcMinA, secA, minPossibleB, secB) ==
        XsdOrdering.less) {
      return XsdOrdering.less;
    }
    final maxPossibleB = wallMinB + _maxTzOffsetMinutes;
    if (_compareMinutesAndSeconds(utcMinA, secA, maxPossibleB, secB) ==
        XsdOrdering.greater) {
      return XsdOrdering.greater;
    }
    return XsdOrdering.indeterminate;
  }

  // A is unzoned; B is zoned.
  final utcMinB = wallMinB - BigInt.from(tzB!);
  final maxPossibleA = wallMinA + _maxTzOffsetMinutes;
  if (_compareMinutesAndSeconds(maxPossibleA, secA, utcMinB, secB) ==
      XsdOrdering.less) {
    return XsdOrdering.less;
  }
  final minPossibleA = wallMinA - _maxTzOffsetMinutes;
  if (_compareMinutesAndSeconds(minPossibleA, secA, utcMinB, secB) ==
      XsdOrdering.greater) {
    return XsdOrdering.greater;
  }
  return XsdOrdering.indeterminate;
}

/// Orders Gregorian partial calendar values (`gYear`, `gYearMonth`, `gMonth`,
/// `gMonthDay`, and `gDay`) on the W3C XSD 1.1 Part 2 §D.2.1 / §E.3.4 timeline.
///
/// Omitted fields default to the leap-year reference components (`year = 1972`,
/// `month = 12`, and `day = daysInCalendarMonth(effectiveYear, effectiveMonth)`
/// so `--02` clamps to `1972-02-29` and `--04` clamps to `1972-04-30`). Kept as
/// a distinct top-level helper from [compareXsdTimeline] so web builds that
/// only compare SPARQL 1.2 `dateTime`, `date`, and `time` values can
/// dead-code-eliminate Gregorian partial fill-in logic.
XsdOrdering compareXsdGregorianPartialTimeline({
  int? yearA,
  int? monthA,
  int? dayA,
  required int? tzA,
  int? yearB,
  int? monthB,
  int? dayB,
  required int? tzB,
}) {
  final effYearA = yearA ?? 1972;
  final effYearB = yearB ?? 1972;
  final effMonthA = monthA ?? 12;
  final effMonthB = monthB ?? 12;
  final effDayA = dayA ?? daysInCalendarMonth(effYearA, effMonthA);
  final effDayB = dayB ?? daysInCalendarMonth(effYearB, effMonthB);
  return compareXsdTimeline(
    yearA: effYearA,
    monthA: effMonthA,
    dayA: effDayA,
    tzA: tzA,
    yearB: effYearB,
    monthB: effMonthB,
    dayB: effDayB,
    tzB: tzB,
  );
}

/// Orders mixed month-and-second [XsdDuration] pairs `[a]` and `[b]` across the
/// four W3C XSD 1.1 Part 2 §3.3.6.1 / §E.3.3 reference instants.
///
/// Adds [a] and [b] to `1696-09-01T00:00:00Z`, `1697-02-01T00:00:00Z`,
/// `1903-03-01T00:00:00Z`, and `1903-07-01T00:00:00Z` using unbounded [BigInt]
/// whole-second and scale-aligned fractional-second arithmetic. Returns a
/// strict order only when all four baselines agree, and
/// [XsdOrdering.indeterminate] if any two baselines disagree (for example,
/// `P1M` vs. `P30D`).
XsdOrdering compareXsdDurationFourBaselines(XsdDuration a, XsdDuration b) {
  // Decompose signed decimal seconds once into `(floorWhole, nonNegFraction)`
  // so fractional comparison is invariant across all four integer-day
  // baselines.
  final (floorWholeA, fracA) = _splitFloorSeconds(a.seconds);
  final (floorWholeB, fracB) = _splitFloorSeconds(b.seconds);
  final fracCmp = _compareAlignedFractions(
    fracA,
    a.seconds.scale,
    fracB,
    b.seconds.scale,
  );

  // Convert `months` (`<= 2^53 - 1`) to BigInt *before* adding the reference
  // year's month offset so JavaScript (`dart2js`) never overflows 53-bit `int`.
  final monthsBigA = BigInt.from(a.months);
  final monthsBigB = BigInt.from(b.months);

  // Normative W3C XSD 1.1 §3.3.6.1 anchor instants (`00:00:00Z` on the 1st of
  // each month), chosen by W3C to bracket 28/29/30/31-day month combinations
  // and century non-leap boundaries (1700, 1900).
  const baselines = <(int, int)>[(1696, 9), (1697, 2), (1903, 3), (1903, 7)];

  int? consensusSign;
  for (final (refYear, refMonth) in baselines) {
    final refZeroBasedMonths = BigInt.from(refYear * 12 + (refMonth - 1));
    final daysA = _daysAfterAddingMonthsToFirstOfMonth(
      refZeroBasedMonths + monthsBigA,
    );
    final daysB = _daysAfterAddingMonthsToFirstOfMonth(
      refZeroBasedMonths + monthsBigB,
    );

    final totalWholeA = daysA * _secPerDay + floorWholeA;
    final totalWholeB = daysB * _secPerDay + floorWholeB;
    final wholeCmp = totalWholeA.compareTo(totalWholeB);
    final cmp = wholeCmp != 0 ? wholeCmp : fracCmp;
    final sign = cmp < 0 ? -1 : (cmp > 0 ? 1 : 0);

    if (consensusSign == null) {
      consensusSign = sign;
    } else if (consensusSign != sign) {
      return XsdOrdering.indeterminate;
    }
  }

  return switch (consensusSign!) {
    < 0 => XsdOrdering.less,
    > 0 => XsdOrdering.greater,
    _ => XsdOrdering.equal,
  };
}

/// Compares lexicographically normalized `(epochMinutes, secondsWithinMinute)`
/// pairs `[minA]`/`[secA]` and `[minB]`/`[secB]`.
///
/// Because [secA] and [secB] always lie in `[0, 60)`, comparing whole UTC
/// minutes first and breaking ties with [XsdDecimal.compareTo] avoids scaling
/// multi-millennium epoch minutes by up to `10^4096`.
XsdOrdering _compareMinutesAndSeconds(
  BigInt minA,
  XsdDecimal secA,
  BigInt minB,
  XsdDecimal secB,
) {
  final minCmp = minA.compareTo(minB);
  if (minCmp != 0) {
    return minCmp < 0 ? XsdOrdering.less : XsdOrdering.greater;
  }
  final secCmp = secA.compareTo(secB);
  return secCmp < 0
      ? XsdOrdering.less
      : (secCmp > 0 ? XsdOrdering.greater : XsdOrdering.equal);
}

/// Splits signed decimal seconds [sec] into `(floorWholeSeconds, fraction)`
/// where `sec == floorWholeSeconds + fraction * 10^(-sec.scale)` and
/// `0 <= fraction < 10^sec.scale`.
///
/// Relies on Dart's Euclidean [BigInt.operator %], which always returns a
/// non-negative remainder when the divisor `10^scale` is positive (so `-1.5`
/// splits cleanly into `(-2, 5)` rather than `(-1, -5)`).
(BigInt, BigInt) _splitFloorSeconds(XsdDecimal sec) {
  if (sec.scale == 0) {
    return (sec.unscaledValue, BigInt.zero);
  }
  final pow10 = _ten.pow(sec.scale);
  final frac = sec.unscaledValue % pow10;
  final floorWhole = (sec.unscaledValue - frac) ~/ pow10;
  return (floorWhole, frac);
}

/// Compares two non-negative fractional-second numerators [fracA] (at
/// `10^(-[scaleA])`) and [fracB] (at `10^(-[scaleB])`) by scaling the coarser
/// numerator up to the finer scale.
int _compareAlignedFractions(
  BigInt fracA,
  int scaleA,
  BigInt fracB,
  int scaleB,
) {
  if (scaleA == scaleB) {
    return fracA.compareTo(fracB);
  }
  if (scaleA < scaleB) {
    return (fracA * _ten.pow(scaleB - scaleA)).compareTo(fracB);
  }
  return fracA.compareTo(fracB * _ten.pow(scaleA - scaleB));
}

/// Converts a zero-based proleptic month index [totalZeroBasedMonths]
/// (`year * 12 + (month - 1)`, anchored on day `1` of the target month) into
/// UTC days since `1970-01-01`.
///
/// Because all four W3C duration baselines start on day `1` of their month,
/// month addition never triggers end-of-month day clamping (`28..31`).
BigInt _daysAfterAddingMonthsToFirstOfMonth(BigInt totalZeroBasedMonths) {
  // Euclidean `% 12` keeps `remMonth` in `0..11` even for negative years.
  final remMonth = (totalZeroBasedMonths % _twelve).toInt();
  final year = (totalZeroBasedMonths - BigInt.from(remMonth)) ~/ _twelve;
  final month = remMonth + 1;
  return _daysFromUnixEpochBigYear(year, month, 1);
}

/// Computes proleptic Gregorian days from `1970-01-01` for an arbitrary
/// [BigInt] [year], [month] (`1..12`), and [day] (`1..31`).
///
/// Uses Howard Hinnant's 400-year civil-era formula (`146097` days per 400-year
/// Gregorian cycle, shifting January/February to months `10..11` of `year - 1`
/// so leap day lands at the end of the cycle, and subtracting `719468` days to
/// translate `0000-03-01` to the `1970-01-01` Unix epoch) over [BigInt] years
/// so extreme `±XsdDuration.maxSafeMonths` offsets never overflow 53-bit JS
/// integers.
BigInt _daysFromUnixEpochBigYear(BigInt year, int month, int day) {
  final y = year - (month <= 2 ? BigInt.one : BigInt.zero);
  final era = (y >= BigInt.zero ? y : y - BigInt.from(399)) ~/ BigInt.from(400);
  final yoe = (y - era * BigInt.from(400)).toInt();
  final doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) ~/ 5 + day - 1;
  final doe = yoe * 365 + yoe ~/ 4 - yoe ~/ 100 + doy;
  return era * BigInt.from(146097) + BigInt.from(doe) - BigInt.from(719468);
}
