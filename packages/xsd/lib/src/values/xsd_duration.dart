import '../char_table.dart';
import '../diagnostics.dart';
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
  (int, int)? daysSigSpan;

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
      if (sigLen > XsdDecimal.maxSignificantDigits - 5) {
        return (
          null,
          (numStart, 'duration days exceed significant-digit limit'),
        );
      }
      daysSigSpan = (sigStart, numEnd);
    } else {
      return (null, (numEnd, 'invalid date unit designator in duration'));
    }
    unitCount++;
  }

  (int, int)? hoursSigSpan;
  (int, int)? minutesSigSpan;
  (int, int, int, int)?
  secondsSpans; // (sigIntStart, intEnd, fracStart, sigFracEnd)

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
        if (sigLen > XsdDecimal.maxSignificantDigits - 4) {
          return (
            null,
            (numStart, 'duration hours exceed significant-digit limit'),
          );
        }
        hoursSigSpan = (sigStart, intEnd);
      } else if (designator == 0x4D) {
        // 'M'
        if (lastTimeStage >= 2) {
          return (null, (desigPos, 'duplicate or out-of-order "M" unit'));
        }
        lastTimeStage = 2;
        if (sigLen > XsdDecimal.maxSignificantDigits - 2) {
          return (
            null,
            (numStart, 'duration minutes exceed significant-digit limit'),
          );
        }
        minutesSigSpan = (sigStart, intEnd);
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
        secondsSpans = (sigStart, intEnd, fracStart, sigFracEnd);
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
  final hasNonZeroDayTime =
      (daysSigSpan != null && daysSigSpan.$1 < daysSigSpan.$2) ||
      (hoursSigSpan != null && hoursSigSpan.$1 < hoursSigSpan.$2) ||
      (minutesSigSpan != null && minutesSigSpan.$1 < minutesSigSpan.$2) ||
      (secondsSpans != null &&
          (secondsSpans.$1 < secondsSpans.$2 ||
              secondsSpans.$3 < secondsSpans.$4));

  if (!hasNonZeroDayTime) {
    if (!decode) {
      return (null, null);
    }
    if (totalMonthsUnsigned == 0) {
      return (XsdDuration.zero, null);
    }
    final signedMonths = isNeg ? -totalMonthsUnsigned : totalMonthsUnsigned;
    return (XsdDuration._(signedMonths, XsdDecimal.zero), null);
  }

  // Materialize total seconds and verify significant-digit limit.
  var wholeSec = BigInt.zero;
  if (daysSigSpan != null && daysSigSpan.$1 < daysSigSpan.$2) {
    wholeSec +=
        BigInt.parse(input.substring(daysSigSpan.$1, daysSigSpan.$2)) *
        _secPerDay;
  }
  if (hoursSigSpan != null && hoursSigSpan.$1 < hoursSigSpan.$2) {
    wholeSec +=
        BigInt.parse(input.substring(hoursSigSpan.$1, hoursSigSpan.$2)) *
        BigInt.from(3600);
  }
  if (minutesSigSpan != null && minutesSigSpan.$1 < minutesSigSpan.$2) {
    wholeSec +=
        BigInt.parse(input.substring(minutesSigSpan.$1, minutesSigSpan.$2)) *
        BigInt.from(60);
  }

  var scale = 0;
  var fracBig = BigInt.zero;
  if (secondsSpans != null) {
    if (secondsSpans.$1 < secondsSpans.$2) {
      wholeSec += BigInt.parse(
        input.substring(secondsSpans.$1, secondsSpans.$2),
      );
    }
    scale = secondsSpans.$4 - secondsSpans.$3;
    if (scale > 0) {
      fracBig = BigInt.parse(input.substring(secondsSpans.$3, secondsSpans.$4));
    }
  }

  final unscaledUnsigned = scale == 0
      ? wholeSec
      : (wholeSec * _ten.pow(scale) + fracBig);
  final signedUnscaled = isNeg ? -unscaledUnsigned : unscaledUnsigned;

  final XsdDecimal totalSeconds;
  try {
    totalSeconds = XsdDecimal.fromUnscaled(signedUnscaled, scale);
  } on RangeError {
    return (
      null,
      (start, 'total duration seconds exceed 4,096 significant digits'),
    );
  }

  if (!decode) {
    return (null, null);
  }

  final signedMonths = isNeg ? -totalMonthsUnsigned : totalMonthsUnsigned;
  return (XsdDuration._(signedMonths, totalSeconds), null);
}

int _parseBoundedInt(String input, int sigStart, int end, int maxAllowed) {
  final sigLen = end - sigStart;
  if (sigLen == 0) {
    return 0;
  }
  final maxStr = maxAllowed.toString();
  if (sigLen > maxStr.length) {
    return -1;
  }
  if (sigLen == maxStr.length) {
    for (var k = 0; k < sigLen; k++) {
      final a = input.codeUnitAt(sigStart + k);
      final b = maxStr.codeUnitAt(k);
      if (a != b) {
        if (a > b) {
          return -1;
        }
        break;
      }
    }
  }
  var acc = 0;
  for (var k = sigStart; k < end; k++) {
    acc = acc * 10 + (input.codeUnitAt(k) - 0x30);
  }
  return acc;
}
