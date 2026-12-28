import '../char_table.dart';
import '../diagnostics.dart';
import '../ordering.dart';
import 'xsd_decimal.dart';

/// Maximum magnitude of `months` supported by [XsdDuration] (`2^53 - 1`),
/// exact across Native VM, `dart2js`, and `dart2wasm`.
const int kMaxSafeDurationMonths = 9007199254740991;

final BigInt _ten = BigInt.from(10);
final BigInt _secPerDay = BigInt.from(86400);
final BigInt _maxVmMicros = BigInt.parse('9223372036854775807');
final BigInt _maxJsMicros = BigInt.from(9007199254740991);

/// Lexical restriction mode for XSD 1.1 duration datatypes.
enum XsdDurationLexicalKind {
  /// `xsd:duration`: allows both year/month and day/time components.
  all,

  /// `xsd:yearMonthDuration`: lexical pattern `[^DT]*` (`Y` and/or `M` only).
  yearMonthOnly,

  /// `xsd:dayTimeDuration`: lexical pattern `[^YM]*(T.*)?` (`D`/`H`/`M`/`S`
  /// only).
  dayTimeOnly,
}

/// Immutable value representing the W3C XSD 1.1 `xsd:duration` primitive value
/// space (shared by `xsd:duration`, `xsd:yearMonthDuration`, and
/// `xsd:dayTimeDuration`) as `(int months, XsdDecimal seconds)`.
final class XsdDuration {
  const XsdDuration._(this.months, this.seconds);

  /// Maximum supported absolute month count (`2^53 - 1`).
  static const int maxSafeMonths = kMaxSafeDurationMonths;

  /// Canonical zero duration (`months == 0`, `seconds == 0`).
  static final XsdDuration zero = XsdDuration._(0, XsdDecimal.zero);

  /// Creates a normalized [XsdDuration] from calendar [months] and [seconds].
  ///
  /// Throws [RangeError] if `|months| > maxSafeMonths` and [ArgumentError] if
  /// [months] and [seconds] have opposite non-zero signs (violating XSD 1.1
  /// `du-sign`).
  factory XsdDuration({int months = 0, XsdDecimal? seconds}) {
    final normMonths = months == 0 ? 0 : months;
    if (normMonths < -maxSafeMonths || normMonths > maxSafeMonths) {
      throw RangeError.range(
        normMonths,
        -maxSafeMonths,
        maxSafeMonths,
        'months',
      );
    }
    final sec = seconds ?? XsdDecimal.zero;
    if ((normMonths > 0 && sec.isNegative) ||
        (normMonths < 0 && !sec.isZero && !sec.isNegative)) {
      throw ArgumentError(
        'months ($normMonths) and seconds ($sec) cannot have opposite signs.',
      );
    }
    if (normMonths == 0 && sec.isZero) {
      return zero;
    }
    return XsdDuration._(normMonths, sec);
  }

  /// Creates a day/time [XsdDuration] (`months == 0`) from a Dart [duration].
  factory XsdDuration.fromDartDuration(Duration duration) {
    final micros = BigInt.from(duration.inMicroseconds);
    if (micros == BigInt.zero) {
      return zero;
    }
    return XsdDuration._(0, XsdDecimal.fromUnscaled(micros, 6));
  }

  /// Signed total calendar months (`years * 12 + months`, within
  /// `±maxSafeMonths`).
  final int months;

  /// Signed total day/time seconds (`days * 86400 + hours * 3600 + ...`).
  final XsdDecimal seconds;

  /// Returns `true` if both [months] and [seconds] are zero.
  bool get isZero => months == 0 && seconds.isZero;

  /// Returns `true` if this duration is strictly negative.
  bool get isNegative => months < 0 || seconds.isNegative;

  /// Returns `true` if [seconds] is zero (`xsd:yearMonthDuration` value space).
  bool get isYearMonthOnly => seconds.isZero;

  /// Returns `true` if [months] is zero (`xsd:dayTimeDuration` value space).
  bool get isDayTimeOnly => months == 0;

  /// Parses `input.substring(start, end)` according to XSD 1.1 `xsd:duration`,
  /// or throws a [FormatException].
  static XsdDuration parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanXsdDuration(
      input,
      start,
      resolvedEnd,
      kind: XsdDurationLexicalKind.all,
      decode: true,
    );
    if (res.$1 != null) {
      return res.$1!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'duration',
      reason: res.$2!.$2,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: res.$2!.$1,
    );
  }

  /// Parses `input.substring(start, end)` according to XSD 1.1 `xsd:duration`,
  /// or returns `null` if invalid.
  static XsdDuration? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdDuration(
      input,
      start,
      resolvedEnd,
      kind: XsdDurationLexicalKind.all,
      decode: true,
    ).$1;
  }

  /// Converts this duration to a Dart [Duration] when `months == 0`,
  /// `seconds.scale <= 6`, and total microseconds fit exact runtime integer
  /// bounds (`±(2^53 - 1)` on `dart2js`, `±(2^63 - 1)` on `vm`/`dart2wasm`),
  /// or returns `null` otherwise.
  Duration? tryToDartDuration() {
    if (months != 0 || seconds.scale > 6) {
      return null;
    }
    if (seconds.isZero) {
      return Duration.zero;
    }
    final totalMicros = seconds.unscaledValue * _ten.pow(6 - seconds.scale);
    final limit = identical(1, 1.0) ? _maxJsMicros : _maxVmMicros;
    if (totalMicros.abs() > limit) {
      return null;
    }
    return Duration(microseconds: totalMicros.toInt());
  }

  /// Converts this duration to a Dart [Duration], or throws [UnsupportedError]
  /// when calendar months are non-zero, fractional seconds exceed microseconds,
  /// or total microseconds overflow safe integer bounds.
  Duration toDartDuration() {
    final converted = tryToDartDuration();
    if (converted != null) {
      return converted;
    }
    throw UnsupportedError(
      'Cannot convert XsdDuration($this) to dart:core Duration without loss.',
    );
  }

  /// Partially orders this duration against [other] according to W3C XSD 1.1
  /// Part 2 §3.3.6.1 and §E.3.3.
  ///
  /// Pure `yearMonthDuration` pairs (both [seconds] zero) and equal-[months]
  /// pairs are totally ordered in `O(1)`. Mixed month-and-second pairs are
  /// compared across the four normative reference timestamps
  /// (`1696-09-01T00:00:00Z`, `1697-02-01T00:00:00Z`, `1903-03-01T00:00:00Z`,
  /// `1903-07-01T00:00:00Z`), returning [XsdOrdering.indeterminate] unless all
  /// four baselines agree.
  XsdOrdering partialCompareTo(XsdDuration other) {
    if (identical(this, other)) {
      return XsdOrdering.equal;
    }
    if (seconds.isZero && other.seconds.isZero) {
      return months < other.months
          ? XsdOrdering.less
          : (months > other.months ? XsdOrdering.greater : XsdOrdering.equal);
    }
    if (months == other.months) {
      final cmp = seconds.compareTo(other.seconds);
      return cmp < 0
          ? XsdOrdering.less
          : (cmp > 0 ? XsdOrdering.greater : XsdOrdering.equal);
    }
    return compareXsdDurationFourBaselines(this, other);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdDuration &&
          months == other.months &&
          seconds == other.seconds);

  @override
  int get hashCode => Object.hash(months, seconds);

  /// Formats the XSD 1.1 `xsd:duration` canonical string (`"PT0S"` on zero;
  /// `1Y = 12M`, `1D = 86400S`, `1H = 3600S`, `1M = 60S`, never carrying days
  /// into months).
  @override
  String toString() {
    if (isZero) {
      return 'PT0S';
    }
    final buf = StringBuffer();
    if (isNegative) {
      buf.writeCharCode(0x2D);
    }
    buf.writeCharCode(0x50); // 'P'

    final absMonths = months.abs();
    final years = absMonths ~/ 12;
    final remMonths = absMonths % 12;
    if (years > 0) {
      buf.write('${years}Y');
    }
    if (remMonths > 0) {
      buf.write('${remMonths}M');
    }

    if (!seconds.isZero) {
      final absSec = seconds.abs();
      final scaleFactor = _ten.pow(absSec.scale);
      final wholeSeconds = absSec.unscaledValue ~/ scaleFactor;
      final fracUnscaled = absSec.unscaledValue.remainder(scaleFactor);

      final days = wholeSeconds ~/ _secPerDay;
      final remSec = (wholeSeconds.remainder(_secPerDay)).toInt();
      final hours = remSec ~/ 3600;
      final minutes = (remSec % 3600) ~/ 60;
      final secWhole = remSec % 60;

      if (days > BigInt.zero) {
        buf.write('${days}D');
      }
      if (hours > 0 ||
          minutes > 0 ||
          secWhole > 0 ||
          fracUnscaled > BigInt.zero) {
        buf.writeCharCode(0x54); // 'T'
        if (hours > 0) {
          buf.write('${hours}H');
        }
        if (minutes > 0) {
          buf.write('${minutes}M');
        }
        if (secWhole > 0 || fracUnscaled > BigInt.zero) {
          buf.write(secWhole);
          if (fracUnscaled > BigInt.zero) {
            buf.writeCharCode(0x2E);
            buf.write(fracUnscaled.toString().padLeft(absSec.scale, '0'));
          }
          buf.writeCharCode(0x53); // 'S'
        }
      }
    }

    return buf.toString();
  }
}

/// Package-internal scanner and decoder for `xsd:duration`,
/// `xsd:yearMonthDuration`, and `xsd:dayTimeDuration`.
(XsdDuration?, (int, String)?) scanXsdDuration(
  String input,
  int start,
  int end, {
  required XsdDurationLexicalKind kind,
  required bool decode,
}) {
  if (start >= end) {
    return (null, (start, 'empty duration literal'));
  }

  var i = start;
  var isNeg = false;
  if (input.codeUnitAt(i) == 0x2D) {
    isNeg = true;
    i++;
    if (i >= end) {
      return (null, (i, 'expected "P" after "-" in duration'));
    }
  } else if (input.codeUnitAt(i) == 0x2B) {
    return (null, (i, 'leading "+" is not allowed in duration'));
  }

  if (input.codeUnitAt(i) != 0x50) {
    return (null, (i, 'duration must start with "P" or "-P"'));
  }
  i++;
  if (i >= end) {
    return (null, (i, 'duration requires at least one unit after "P"'));
  }

  var unitCount = 0;
  var lastDateStage = 0; // 1=Y, 2=M, 3=D
  var years = 0;
  var monthsPart = 0;
  var daysSigStart = -1;
  var daysEnd = -1;

  while (i < end && input.codeUnitAt(i) != 0x54) {
    final numStart = i;
    while (i < end && isAsciiDigit(input.codeUnitAt(i))) {
      i++;
    }
    if (i == numStart || i >= end) {
      return (null, (numStart, 'expected digits followed by Y, M, or D'));
    }
    final designator = input.codeUnitAt(i);
    final numEnd = i;
    i++;

    var sigStart = numStart;
    while (sigStart < numEnd && input.codeUnitAt(sigStart) == 0x30) {
      sigStart++;
    }
    final sigLen = numEnd - sigStart;

    if (designator == 0x59) {
      // 'Y'
      if (kind == XsdDurationLexicalKind.dayTimeOnly) {
        return (
          null,
          (numEnd, 'year unit "Y" is not allowed in xsd:dayTimeDuration'),
        );
      }
      if (lastDateStage >= 1) {
        return (null, (numEnd, 'duplicate or out-of-order "Y" unit'));
      }
      lastDateStage = 1;
      final parsedY = _parseBoundedInt(
        input,
        sigStart,
        numEnd,
        kMaxSafeDurationMonths ~/ 12,
      );
      if (parsedY < 0) {
        return (null, (numStart, 'duration years exceed implementation limit'));
      }
      years = parsedY;
    } else if (designator == 0x4D) {
      // 'M'
      if (kind == XsdDurationLexicalKind.dayTimeOnly) {
        return (
          null,
          (numEnd, 'month unit "M" is not allowed in xsd:dayTimeDuration'),
        );
      }
      if (lastDateStage >= 2) {
        return (null, (numEnd, 'duplicate or out-of-order "M" unit'));
      }
      lastDateStage = 2;
      final parsedM = _parseBoundedInt(
        input,
        sigStart,
        numEnd,
        kMaxSafeDurationMonths - years * 12,
      );
      if (parsedM < 0) {
        return (
          null,
          (numStart, 'duration months exceed implementation limit'),
        );
      }
      monthsPart = parsedM;
    } else if (designator == 0x44) {
      // 'D'
      if (kind == XsdDurationLexicalKind.yearMonthOnly) {
        return (
          null,
          (numEnd, 'day unit "D" is not allowed in xsd:yearMonthDuration'),
        );
      }
      if (lastDateStage >= 3) {
        return (null, (numEnd, 'duplicate or out-of-order "D" unit'));
      }
      lastDateStage = 3;
      if (sigLen > XsdDecimal.maxSignificantDigits - 4) {
        return (
          null,
          (numStart, 'duration days exceed significant-digit limit'),
        );
      }
      daysSigStart = sigStart;
      daysEnd = numEnd;
    } else {
      return (null, (numEnd, 'invalid date unit designator in duration'));
    }
    unitCount++;
  }

  var hoursSigStart = -1;
  var hoursEnd = -1;
  var minutesSigStart = -1;
  var minutesEnd = -1;
  var secSigStart = -1;
  var secIntEnd = -1;
  var secFracStart = -1;
  var secSigFracEnd = -1;

  if (i < end && input.codeUnitAt(i) == 0x54) {
    if (kind == XsdDurationLexicalKind.yearMonthOnly) {
      return (
        null,
        (i, '"T" time separator is not allowed in xsd:yearMonthDuration'),
      );
    }
    final tOffset = i;
    i++;
    if (i >= end) {
      return (null, (tOffset, 'expected at least one time unit after "T"'));
    }

    var timeUnits = 0;
    var lastTimeStage = 0; // 1=H, 2=M, 3=S
    while (i < end) {
      final numStart = i;
      while (i < end && isAsciiDigit(input.codeUnitAt(i))) {
        i++;
      }
      if (i == numStart || i >= end) {
        return (null, (numStart, 'expected digits for H, M, or S time unit'));
      }
      final intEnd = i;
      var fracStart = i;
      var fracEnd = i;
      var hasDot = false;
      if (input.codeUnitAt(i) == 0x2E) {
        hasDot = true;
        i++;
        fracStart = i;
        while (i < end && isAsciiDigit(input.codeUnitAt(i))) {
          i++;
        }
        fracEnd = i;
        if (fracEnd == fracStart) {
          return (null, (fracStart, 'expected fractional digits after "."'));
        }
      }
      if (i >= end) {
        return (null, (numStart, 'missing H, M, or S time unit designator'));
      }
      final designator = input.codeUnitAt(i);
      final desigPos = i;
      i++;

      var sigStart = numStart;
      while (sigStart < intEnd && input.codeUnitAt(sigStart) == 0x30) {
        sigStart++;
      }
      final sigLen = intEnd - sigStart;

      if (hasDot && designator != 0x53) {
        return (
          null,
          (fracStart - 1, 'fractional digits are only allowed on "S"'),
        );
      }

      if (designator == 0x48) {
        // 'H'
        if (lastTimeStage >= 1) {
          return (null, (desigPos, 'duplicate or out-of-order "H" unit'));
        }
        lastTimeStage = 1;
        if (sigLen > XsdDecimal.maxSignificantDigits - 3) {
          return (
            null,
            (numStart, 'duration hours exceed significant-digit limit'),
          );
        }
        hoursSigStart = sigStart;
        hoursEnd = intEnd;
      } else if (designator == 0x4D) {
        // 'M'
        if (lastTimeStage >= 2) {
          return (null, (desigPos, 'duplicate or out-of-order "M" unit'));
        }
        lastTimeStage = 2;
        if (sigLen > XsdDecimal.maxSignificantDigits - 1) {
          return (
            null,
            (numStart, 'duration minutes exceed significant-digit limit'),
          );
        }
        minutesSigStart = sigStart;
        minutesEnd = intEnd;
      } else if (designator == 0x53) {
        // 'S'
        if (lastTimeStage >= 3) {
          return (null, (desigPos, 'duplicate or out-of-order "S" unit'));
        }
        lastTimeStage = 3;
        var sigFracEnd = fracEnd;
        while (sigFracEnd > fracStart &&
            input.codeUnitAt(sigFracEnd - 1) == 0x30) {
          sigFracEnd--;
        }
        final scale = sigFracEnd - fracStart;
        if (scale > XsdDecimal.maxScale ||
            sigLen + scale > XsdDecimal.maxSignificantDigits) {
          return (
            null,
            (numStart, 'duration seconds exceed significant-digit/scale limit'),
          );
        }
        secSigStart = sigStart;
        secIntEnd = intEnd;
        secFracStart = fracStart;
        secSigFracEnd = sigFracEnd;
      } else {
        return (null, (desigPos, 'invalid time unit designator in duration'));
      }
      timeUnits++;
      unitCount++;
    }

    if (timeUnits == 0) {
      return (null, (tOffset, 'expected at least one time unit after "T"'));
    }
  }

  if (unitCount == 0) {
    return (null, (start, 'duration requires at least one unit'));
  }

  final totalMonthsUnsigned = years * 12 + monthsPart;
  final dLen = daysSigStart >= 0 ? (daysEnd - daysSigStart) : 0;
  final hLen = hoursSigStart >= 0 ? (hoursEnd - hoursSigStart) : 0;
  final mLen = minutesSigStart >= 0 ? (minutesEnd - minutesSigStart) : 0;
  final sLen = secSigStart >= 0 ? (secIntEnd - secSigStart) : 0;
  final scale = secFracStart >= 0 ? (secSigFracEnd - secFracStart) : 0;
  final hasNonZeroWholeSec = dLen > 0 || hLen > 0 || mLen > 0 || sLen > 0;

  if (!hasNonZeroWholeSec && scale == 0) {
    if (!decode) {
      return (null, null);
    }
    if (totalMonthsUnsigned == 0) {
      return (XsdDuration.zero, null);
    }
    final signedMonths = isNeg ? -totalMonthsUnsigned : totalMonthsUnsigned;
    return (XsdDuration._(signedMonths, XsdDecimal.zero), null);
  }

  if (hasNonZeroWholeSec &&
      _exceedsMaxWholeSecondsDigits(
        input: input,
        dEnd: daysEnd,
        dLen: dLen,
        hEnd: hoursEnd,
        hLen: hLen,
        mEnd: minutesEnd,
        mLen: mLen,
        sEnd: secIntEnd,
        sLen: sLen,
        maxWholeDigits: XsdDecimal.maxSignificantDigits - scale,
      )) {
    return (
      null,
      (start, 'total duration seconds exceed 4,096 significant digits'),
    );
  }

  if (!decode) {
    return (null, null);
  }

  // Materialize normalized total seconds (already verified <= 4,096 digits).
  var wholeSec = BigInt.zero;
  if (dLen > 0) {
    wholeSec +=
        BigInt.parse(input.substring(daysSigStart, daysEnd)) * _secPerDay;
  }
  if (hLen > 0) {
    wholeSec +=
        BigInt.parse(input.substring(hoursSigStart, hoursEnd)) *
        BigInt.from(3600);
  }
  if (mLen > 0) {
    wholeSec +=
        BigInt.parse(input.substring(minutesSigStart, minutesEnd)) *
        BigInt.from(60);
  }
  if (sLen > 0) {
    wholeSec += BigInt.parse(input.substring(secSigStart, secIntEnd));
  }

  final fracBig = scale > 0
      ? BigInt.parse(input.substring(secFracStart, secSigFracEnd))
      : BigInt.zero;
  final unscaledUnsigned = scale == 0
      ? wholeSec
      : (wholeSec * _ten.pow(scale) + fracBig);
  final signedUnscaled = isNeg ? -unscaledUnsigned : unscaledUnsigned;
  final totalSeconds = XsdDecimal.fromUnscaled(signedUnscaled, scale);
  final signedMonths = isNeg ? -totalMonthsUnsigned : totalMonthsUnsigned;
  return (XsdDuration._(signedMonths, totalSeconds), null);
}

/// Checks in `O(L)` scalar arithmetic (allocating zero heap objects) whether
/// `days * 86400 + hours * 3600 + minutes * 60 + wholeSeconds >= 10^maxWholeDigits`.
bool _exceedsMaxWholeSecondsDigits({
  required String input,
  required int dEnd,
  required int dLen,
  required int hEnd,
  required int hLen,
  required int mEnd,
  required int mLen,
  required int sEnd,
  required int sLen,
  required int maxWholeDigits,
}) {
  var minDigits = sLen;
  var maxDigits = sLen;
  if (dLen > 0) {
    if (dLen + 4 > minDigits) {
      minDigits = dLen + 4;
    }
    if (dLen + 5 > maxDigits) {
      maxDigits = dLen + 5;
    }
  }
  if (hLen > 0) {
    if (hLen + 3 > minDigits) {
      minDigits = hLen + 3;
    }
    if (hLen + 4 > maxDigits) {
      maxDigits = hLen + 4;
    }
  }
  if (mLen > 0) {
    if (mLen + 1 > minDigits) {
      minDigits = mLen + 1;
    }
    if (mLen + 2 > maxDigits) {
      maxDigits = mLen + 2;
    }
  }
  maxDigits += 1;

  if (maxDigits <= maxWholeDigits) {
    return false;
  }
  if (minDigits > maxWholeDigits) {
    return true;
  }

  var carry = 0;
  for (var p = 0; p < maxWholeDigits; p++) {
    final d = p < dLen ? (input.codeUnitAt(dEnd - 1 - p) - 0x30) : 0;
    final h = p < hLen ? (input.codeUnitAt(hEnd - 1 - p) - 0x30) : 0;
    final m = p < mLen ? (input.codeUnitAt(mEnd - 1 - p) - 0x30) : 0;
    final s = p < sLen ? (input.codeUnitAt(sEnd - 1 - p) - 0x30) : 0;
    final sum = carry + d * 86400 + h * 3600 + m * 60 + s;
    carry = sum ~/ 10;
  }
  return carry > 0;
}

int _parseBoundedInt(String input, int sigStart, int end, int maxAllowed) {
  if (sigStart >= end) {
    return 0;
  }
  var acc = 0;
  for (var k = sigStart; k < end; k++) {
    final d = input.codeUnitAt(k) - 0x30;
    if (acc > (maxAllowed - d) ~/ 10) {
      return -1;
    }
    acc = acc * 10 + d;
  }
  return acc;
}
