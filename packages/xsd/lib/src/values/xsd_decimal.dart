import '../diagnostics.dart';
import '../float_kernel.dart';

/// Maximum number of significant base-10 digits supported by [XsdDecimal] and
/// unbounded integer codecs (per W3C XSD 1.1 Part 2 Section 5.4).
const int _kMaxSignificantDigits = 4096;

/// Upper bit-length guard for `10^4096` (`4096 * log2(10) ≈ 13606.6`) used to
/// reject oversized [BigInt] inputs in `O(1)` before base-10 formatting.
const int _kMaxAllowedBitLength = 13610;

final BigInt _ten = BigInt.from(10);
final BigInt _tenPow9 = BigInt.from(1000000000);

/// Immutable, arbitrary-precision base-10 decimal value representing the
/// W3C XSD 1.1 `xsd:decimal` primitive value space (`unscaledValue * 10^-scale`).
///
/// Zero is normalized to `(BigInt.zero, 0)`, and non-zero values with
/// `scale > 0` strip all trailing factors of `10` so XSD 1.1 value equality
/// (`10 == 10.00`) is direct structural equality on `(unscaledValue, scale)`.
final class XsdDecimal implements Comparable<XsdDecimal> {
  const XsdDecimal._(this.unscaledValue, this.scale);

  /// Maximum supported base-10 significant digit count (`4,096`).
  static const int maxSignificantDigits = _kMaxSignificantDigits;

  /// Maximum supported fractional scale (`4,096`).
  static const int maxScale = _kMaxSignificantDigits;

  /// Canonical zero decimal (`0`).
  static final XsdDecimal zero = XsdDecimal._(BigInt.zero, 0);

  /// Creates a normalized [XsdDecimal] representing
  /// `unscaledValue * 10^(-scale)`.
  ///
  /// Negative [scale] multiplies [unscaledValue] by `10^(-scale)` and sets
  /// [XsdDecimal.scale] to `0`. Throws [RangeError] if `|scale| > maxScale` or
  /// if the normalized significant digits exceed [maxSignificantDigits].
  factory XsdDecimal.fromUnscaled(BigInt unscaledValue, int scale) {
    if (scale < -maxScale || scale > maxScale) {
      throw RangeError.range(scale, -maxScale, maxScale, 'scale');
    }
    if (unscaledValue == BigInt.zero) {
      return zero;
    }
    if (unscaledValue.abs().bitLength > _kMaxAllowedBitLength) {
      throw RangeError(
        'unscaledValue exceeds $maxSignificantDigits base-10 digits.',
      );
    }

    var v = unscaledValue;
    var s = scale;
    if (s < 0) {
      v = v * _ten.pow(-s);
      s = 0;
    } else if (s > 0) {
      while (s >= 9 && v.remainder(_tenPow9) == BigInt.zero) {
        v = v ~/ _tenPow9;
        s -= 9;
      }
      while (s > 0 && v.remainder(_ten) == BigInt.zero) {
        v = v ~/ _ten;
        s -= 1;
      }
    }

    _checkSignificantDigits(v);
    return XsdDecimal._(v, s);
  }

  /// Creates an integer-valued [XsdDecimal] from Dart [value] (normalizing
  /// JavaScript `-0` to `0`).
  factory XsdDecimal.fromInt(int value) =>
      value == 0 ? zero : XsdDecimal._(BigInt.from(value), 0);

  /// Creates an integer-valued [XsdDecimal] from [value].
  ///
  /// Throws [RangeError] if [value] exceeds [maxSignificantDigits] base-10
  /// digits.
  factory XsdDecimal.fromBigInt(BigInt value) {
    if (value == BigInt.zero) {
      return zero;
    }
    _checkSignificantDigits(value);
    return XsdDecimal._(value, 0);
  }

  /// Normalized integer significand (`0` when `isZero`, and not divisible by
  /// `10` whenever `scale > 0`).
  final BigInt unscaledValue;

  /// Non-negative fractional base-10 scale (`0 <= scale <= maxScale`).
  final int scale;

  /// Returns `true` if this decimal equals `0`.
  bool get isZero => unscaledValue == BigInt.zero;

  /// Returns `true` if this decimal is strictly less than `0`.
  bool get isNegative => unscaledValue.isNegative;

  /// Returns `true` if this decimal has zero fractional digits (`scale == 0`).
  bool get isInteger => scale == 0;

  /// Parses `input.substring(start, end)` according to XSD 1.1 `xsd:decimal`,
  /// or throws a [FormatException].
  static XsdDecimal parse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final result = _scanAndDecodeDecimal(
      input,
      start,
      resolvedEnd,
      decode: true,
    );
    if (result.value != null) {
      return result.value!;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: 'decimal',
      reason: result.errorReason!,
      input: input,
      start: start,
      end: resolvedEnd,
      failureOffset: result.errorOffset,
    );
  }

  /// Parses `input.substring(start, end)` according to XSD 1.1 `xsd:decimal`,
  /// or returns `null` without allocating exceptions or `BigInt`s on failure.
  static XsdDecimal? tryParse(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanAndDecodeDecimal(input, start, resolvedEnd, decode: true).value;
  }

  /// Returns the negation of this decimal (`-this`).
  XsdDecimal operator -() =>
      isZero ? zero : XsdDecimal._(-unscaledValue, scale);

  /// Returns the absolute value of this decimal (`|this|`).
  XsdDecimal abs() => isNegative ? XsdDecimal._(-unscaledValue, scale) : this;

  /// Returns `true` if `this < other`.
  bool operator <(XsdDecimal other) => compareTo(other) < 0;

  /// Returns `true` if `this <= other`.
  bool operator <=(XsdDecimal other) => compareTo(other) <= 0;

  /// Returns `true` if `this > other`.
  bool operator >(XsdDecimal other) => compareTo(other) > 0;

  /// Returns `true` if `this >= other`.
  bool operator >=(XsdDecimal other) => compareTo(other) >= 0;

  @override
  int compareTo(XsdDecimal other) {
    if (identical(this, other)) {
      return 0;
    }
    if (scale == other.scale) {
      return unscaledValue.compareTo(other.unscaledValue);
    }
    final signA = unscaledValue.sign;
    final signB = other.unscaledValue.sign;
    if (signA != signB) {
      return signA.compareTo(signB);
    }
    if (signA == 0) {
      return 0;
    }
    if (scale < other.scale) {
      final aligned = unscaledValue * _ten.pow(other.scale - scale);
      return aligned.compareTo(other.unscaledValue);
    }
    final alignedOther = other.unscaledValue * _ten.pow(scale - other.scale);
    return unscaledValue.compareTo(alignedOther);
  }

  /// Returns [unscaledValue] when [isInteger] is `true`, or `null` when this
  /// decimal has a non-zero fractional part.
  BigInt? toBigIntIfExact() => scale == 0 ? unscaledValue : null;

  /// Returns an exact Dart [int] when `scale == 0` and [unscaledValue] fits
  /// without precision loss on the active runtime (`±(2^53 - 1)` on `dart2js`,
  /// signed 64-bit on `vm` and `dart2wasm`), or `null` otherwise.
  int? toIntIfExact() {
    if (scale != 0) {
      return null;
    }
    if (identical(1, 1.0)) {
      // JavaScript unified Number runtime: safe integer range is ±(2^53 - 1).
      final maxJsSafe = BigInt.from(9007199254740991);
      if (unscaledValue < -maxJsSafe || unscaledValue > maxJsSafe) {
        return null;
      }
      final asInt = unscaledValue.toInt();
      return asInt == 0 ? 0 : asInt;
    }
    return unscaledValue.isValidInt ? unscaledValue.toInt() : null;
  }

  /// Converts this decimal to the nearest IEEE-754 binary64 [double] using
  /// single-step ties-to-even rounding (`dart:core` `double.parse`).
  double toDouble() => double.parse(toString());

  /// Converts this decimal to the nearest IEEE-754 binary32 float (widened into
  /// a Dart [double]) using single-step 24-bit ties-to-even rounding.
  ///
  /// Avoids intermediate binary64 double-rounding at binary32 midpoints.
  /// Magnitudes at or above the binary32 overflow threshold
  /// `(2 - 2^-24) * 2^127` overflow to [double.infinity] or
  /// [double.negativeInfinity], while magnitudes below `(2 - 2^-24) * 2^127`
  /// round to finite IEEE-754 binary32 values.
  double toFloat32() {
    if (isZero) {
      return 0.0;
    }
    final lexical = toString();
    return scanAndDecodeXsdFloat(
      lexical,
      0,
      lexical.length,
      isFloat32: true,
      decode: true,
    ).value;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is XsdDecimal &&
          scale == other.scale &&
          unscaledValue == other.unscaledValue);

  @override
  int get hashCode => Object.hash(unscaledValue, scale);

  /// Formats the XSD 1.1 canonical lexical representation (`"25"`, `"0"`,
  /// `"0.5"`, `"-0.005"`).
  @override
  String toString() {
    if (scale == 0) {
      return unscaledValue.toString();
    }
    final sign = unscaledValue.isNegative ? '-' : '';
    final digits = unscaledValue.abs().toString();
    if (digits.length <= scale) {
      final zeros = '0' * (scale - digits.length);
      return '${sign}0.$zeros$digits';
    }
    final split = digits.length - scale;
    return '$sign${digits.substring(0, split)}.${digits.substring(split)}';
  }

  static void _checkSignificantDigits(BigInt value) {
    final absVal = value.abs();
    if (absVal.bitLength > _kMaxAllowedBitLength ||
        absVal.toString().length > _kMaxSignificantDigits) {
      throw RangeError(
        'Decimal exceeds $_kMaxSignificantDigits significant base-10 digits.',
      );
    }
  }
}

/// Package-internal result of scanning an XSD `decimal` lexical slice.
final class DecimalScanResult {
  /// Creates a valid scan result carrying decoded [value].
  const DecimalScanResult.ok(this.value)
    : isValid = true,
      errorOffset = -1,
      errorReason = null;

  /// Creates a valid scan result when `decode: false`.
  const DecimalScanResult.validOnly()
    : value = null,
      isValid = true,
      errorOffset = -1,
      errorReason = null;

  /// Creates an invalid scan result at [errorOffset].
  const DecimalScanResult.err(this.errorOffset, this.errorReason)
    : value = null,
      isValid = false;

  /// Decoded [XsdDecimal] when `decode: true` and valid.
  final XsdDecimal? value;

  /// Whether the input slice is a valid XSD 1.1 `decimal`.
  final bool isValid;

  /// UTF-16 failure offset when invalid.
  final int errorOffset;

  /// Human-readable error reason when invalid.
  final String? errorReason;
}

/// Package-internal single-pass scanner and decoder for `xsd:decimal`.
DecimalScanResult scanXsdDecimal(
  String input,
  int start,
  int end, {
  required bool decode,
}) => _scanAndDecodeDecimal(input, start, end, decode: decode);

DecimalScanResult _scanAndDecodeDecimal(
  String input,
  int start,
  int end, {
  required bool decode,
}) {
  if (start >= end) {
    return DecimalScanResult.err(start, 'empty decimal literal');
  }

  var i = start;
  var isNeg = false;
  final firstCu = input.codeUnitAt(i);
  if (firstCu == 0x2B || firstCu == 0x2D) {
    isNeg = firstCu == 0x2D;
    i++;
    if (i >= end) {
      return DecimalScanResult.err(i, 'expected digits after sign');
    }
  }

  final intStart = i;
  while (i < end && input.codeUnitAt(i) == 0x30) {
    i++;
  }
  final sigIntStart = i;
  while (i < end && (input.codeUnitAt(i) ^ 0x30) <= 9) {
    i++;
  }
  final intEnd = i;

  var fracStart = i;
  var fracEnd = i;
  var firstNonZeroFrac = -1;
  var lastNonZeroFrac = -1;
  if (i < end && input.codeUnitAt(i) == 0x2E) {
    i++;
    fracStart = i;
    while (i < end && input.codeUnitAt(i) == 0x30) {
      i++;
    }
    if (i < end && (input.codeUnitAt(i) ^ 0x30) <= 9) {
      firstNonZeroFrac = i;
      lastNonZeroFrac = i;
      i++;
      while (i < end && (input.codeUnitAt(i) ^ 0x30) <= 9) {
        if (input.codeUnitAt(i) != 0x30) {
          lastNonZeroFrac = i;
        }
        i++;
      }
    }
    fracEnd = i;
  }

  if (i < end) {
    final badCu = input.codeUnitAt(i);
    if (badCu == 0x45 || badCu == 0x65) {
      return DecimalScanResult.err(
        i,
        'scientific notation is not allowed in xsd:decimal',
      );
    }
    return DecimalScanResult.err(i, 'unexpected character in decimal');
  }

  final rawIntLen = intEnd - intStart;
  final rawFracLen = fracEnd - fracStart;
  if (rawIntLen == 0 && rawFracLen == 0) {
    return DecimalScanResult.err(start, 'decimal requires at least one digit');
  }

  final sigFracEnd = lastNonZeroFrac < 0 ? fracStart : (lastNonZeroFrac + 1);
  final sigIntLen = intEnd - sigIntStart;
  final scale = sigFracEnd - fracStart;

  if (sigIntLen == 0 && scale == 0) {
    return decode
        ? DecimalScanResult.ok(XsdDecimal.zero)
        : const DecimalScanResult.validOnly();
  }

  if (scale > _kMaxSignificantDigits) {
    return DecimalScanResult.err(
      fracStart + _kMaxSignificantDigits,
      'fractional scale exceeds $_kMaxSignificantDigits digits',
    );
  }

  final sigDigits = sigIntLen > 0
      ? (sigIntLen + scale)
      : (sigFracEnd - firstNonZeroFrac);

  if (sigDigits > _kMaxSignificantDigits) {
    return DecimalScanResult.err(
      start,
      'decimal exceeds $_kMaxSignificantDigits significant digits',
    );
  }

  if (!decode) {
    return const DecimalScanResult.validOnly();
  }

  final String unscaledDigits;
  if (scale == 0) {
    unscaledDigits = input.substring(sigIntStart, intEnd);
  } else if (sigIntLen == 0) {
    unscaledDigits = input.substring(firstNonZeroFrac, sigFracEnd);
  } else {
    unscaledDigits =
        '${input.substring(sigIntStart, intEnd)}${input.substring(fracStart, sigFracEnd)}';
  }

  final mag = BigInt.parse(unscaledDigits);
  final signed = isNeg ? -mag : mag;
  return DecimalScanResult.ok(XsdDecimal._(signed, scale));
}
