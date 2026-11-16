import 'dart:typed_data';

import 'diagnostics.dart';

/// Exact IEEE-754 binary32 maximum finite value `(2 - 2^-23) * 2^127` widened
/// into Dart `double`.
const double kFloat32Max = 3.4028234663852886e38;

/// Sticky-digit ceiling for single-step binary32 rounding.
const int _kFloat32StickyDigits = 150;

/// Sticky-digit ceiling for oversized binary64 decimal inputs.
const int _kFloat64StickyDigits = 768;

final BigInt _ten = BigInt.from(10);

/// Result of validating or decoding an XSD `float` or `double` lexical slice.
final class FloatScanResult {
  /// Valid lexical scan with decoded [value].
  const FloatScanResult.ok(this.value)
    : isValid = true,
      errorOffset = -1,
      errorReason = null;

  /// Valid lexical scan when `decode: false`.
  const FloatScanResult.validOnly()
    : value = 0.0,
      isValid = true,
      errorOffset = -1,
      errorReason = null;

  /// Invalid lexical scan at [errorOffset].
  const FloatScanResult.err(this.errorOffset, this.errorReason)
    : value = 0.0,
      isValid = false;

  /// Decoded IEEE-754 value when `isValid` and `decode: true`.
  final double value;

  /// Whether the input slice matches XSD 1.1 `float`/`double` lexical syntax.
  final bool isValid;

  /// UTF-16 failure offset when invalid.
  final int errorOffset;

  /// Human-readable error reason when invalid.
  final String? errorReason;
}

/// Validates and optionally decodes `input.substring(start, end)` according to
/// XSD 1.1 `xsd:float` (`isFloat32: true`, single-step 24-bit `floatPtRound`)
/// or `xsd:double` (`isFloat32: false`, native binary64 `double.parse`).
FloatScanResult scanAndDecodeXsdFloat(
  String input,
  int start,
  int end, {
  required bool isFloat32,
  required bool decode,
}) {
  if (start >= end) {
    return FloatScanResult.err(start, 'empty floating-point literal');
  }

  final len = end - start;
  // Exact special values: "INF", "+INF", "-INF", "NaN".
  if (len == 3) {
    final c0 = input.codeUnitAt(start);
    final c1 = input.codeUnitAt(start + 1);
    final c2 = input.codeUnitAt(start + 2);
    if (c0 == 0x49 && c1 == 0x4E && c2 == 0x46) {
      return decode
          ? const FloatScanResult.ok(double.infinity)
          : const FloatScanResult.validOnly();
    }
    if (c0 == 0x4E && c1 == 0x61 && c2 == 0x4E) {
      return decode
          ? const FloatScanResult.ok(double.nan)
          : const FloatScanResult.validOnly();
    }
  } else if (len == 4) {
    final c0 = input.codeUnitAt(start);
    final c1 = input.codeUnitAt(start + 1);
    final c2 = input.codeUnitAt(start + 2);
    final c3 = input.codeUnitAt(start + 3);
    if ((c0 == 0x2B || c0 == 0x2D) && c1 == 0x49 && c2 == 0x4E && c3 == 0x46) {
      return decode
          ? FloatScanResult.ok(
              c0 == 0x2D ? double.negativeInfinity : double.infinity,
            )
          : const FloatScanResult.validOnly();
    }
  }

  var i = start;
  var isNeg = false;
  final firstCu = input.codeUnitAt(i);
  if (firstCu == 0x2B || firstCu == 0x2D) {
    isNeg = firstCu == 0x2D;
    i++;
    if (i >= end) {
      return FloatScanResult.err(i, 'expected mantissa digits after sign');
    }
  }

  var firstNz = -1;
  var firstNzInInt = false;
  final intStart = i;
  while (i < end && input.codeUnitAt(i) == 0x30) {
    i++;
  }
  if (i < end && (input.codeUnitAt(i) ^ 0x30) <= 9) {
    firstNz = i;
    firstNzInInt = true;
    i++;
    while (i < end && (input.codeUnitAt(i) ^ 0x30) <= 9) {
      i++;
    }
  }
  final intEnd = i;

  var fracStart = i;
  var fracEnd = i;
  if (i < end && input.codeUnitAt(i) == 0x2E) {
    i++;
    fracStart = i;
    if (firstNz >= 0) {
      while (i < end && (input.codeUnitAt(i) ^ 0x30) <= 9) {
        i++;
      }
    } else {
      while (i < end && input.codeUnitAt(i) == 0x30) {
        i++;
      }
      if (i < end && (input.codeUnitAt(i) ^ 0x30) <= 9) {
        firstNz = i;
        i++;
        while (i < end && (input.codeUnitAt(i) ^ 0x30) <= 9) {
          i++;
        }
      }
    }
    fracEnd = i;
  }

  if (intEnd == intStart && fracEnd == fracStart) {
    return FloatScanResult.err(
      start,
      'floating-point mantissa requires at least one digit',
    );
  }

  var signedExp = 0;
  if (i < end && (input.codeUnitAt(i) == 0x45 || input.codeUnitAt(i) == 0x65)) {
    i++;
    if (i >= end) {
      return FloatScanResult.err(i, 'expected exponent digits after E');
    }
    var expNeg = false;
    final expSignCu = input.codeUnitAt(i);
    if (expSignCu == 0x2B || expSignCu == 0x2D) {
      expNeg = expSignCu == 0x2D;
      i++;
    }
    final expDigitStart = i;
    final saturation = len + 4096;
    var rawExp = 0;
    while (i < end) {
      final d = input.codeUnitAt(i) ^ 0x30;
      if (d > 9) {
        break;
      }
      if (rawExp < saturation) {
        rawExp = rawExp * 10 + d;
      }
      i++;
    }
    if (i == expDigitStart) {
      return FloatScanResult.err(i, 'expected exponent digits after E');
    }
    signedExp = expNeg ? -rawExp : rawExp;
  }

  if (i < end) {
    return FloatScanResult.err(
      i,
      'unexpected character in floating-point literal',
    );
  }

  if (!decode) {
    return const FloatScanResult.validOnly();
  }

  // Short-circuit all-zero mantissas ("0e9999999999999999999999" -> +0.0,
  // "-0e999999" -> -0.0) before exponent clamping.
  if (firstNz < 0) {
    return FloatScanResult.ok(isNeg ? -0.0 : 0.0);
  }

  final exp10 = firstNzInInt
      ? (intEnd - firstNz - 1) + signedExp
      : -(firstNz - fracStart + 1) + signedExp;

  if (isFloat32) {
    return FloatScanResult.ok(
      _roundToFloat32SingleStep(
        input: input,
        intEnd: intEnd,
        fracStart: fracStart,
        fracEnd: fracEnd,
        firstNz: firstNz,
        firstNzInInt: firstNzInInt,
        isNeg: isNeg,
        exp10: exp10,
      ),
    );
  }

  if (exp10 > 309) {
    return FloatScanResult.ok(
      isNeg ? double.negativeInfinity : double.infinity,
    );
  }
  if (exp10 < -325) {
    return FloatScanResult.ok(isNeg ? -0.0 : 0.0);
  }

  if (len <= 800) {
    final parsed = double.parse(input.substring(start, end));
    return FloatScanResult.ok(parsed == 0.0 && isNeg ? -0.0 : parsed);
  }

  final normalizedSlice = _buildStickyNormalizedScientific(
    input: input,
    intEnd: intEnd,
    fracStart: fracStart,
    fracEnd: fracEnd,
    firstNz: firstNz,
    firstNzInInt: firstNzInInt,
    isNeg: isNeg,
    exp10: exp10,
    maxSigDigits: _kFloat64StickyDigits,
  );
  final parsed = double.parse(normalizedSlice);
  return FloatScanResult.ok(parsed == 0.0 && isNeg ? -0.0 : parsed);
}

/// Throws a lexical [FormatException] for `xsd:float` or `xsd:double`.
Never throwFloatLexicalError({
  required String datatypeLocalName,
  required FloatScanResult result,
  required String input,
  required int start,
  required int end,
}) {
  throw buildLexicalFormatException(
    datatypeLocalName: datatypeLocalName,
    reason: result.errorReason ?? 'invalid floating-point literal',
    input: input,
    start: start,
    end: end,
    failureOffset: result.errorOffset,
  );
}

/// Quantizes a Dart binary64 [value] to IEEE-754 binary32 (`roundTiesToEven`),
/// preserving `-0.0`, `±Infinity`, and `NaN`.
double quantizeDoubleToFloat32(double value) {
  if (value.isNaN || value.isInfinite) {
    return value;
  }
  if (value == 0.0) {
    return value.isNegative ? -0.0 : 0.0;
  }
  final bd = ByteData(4)..setFloat32(0, value);
  return bd.getFloat32(0);
}

double _roundToFloat32SingleStep({
  required String input,
  required int intEnd,
  required int fracStart,
  required int fracEnd,
  required int firstNz,
  required bool firstNzInInt,
  required bool isNeg,
  required int exp10,
}) {
  if (exp10 > 39) {
    return isNeg ? double.negativeInfinity : double.infinity;
  }
  if (exp10 < -46) {
    return isNeg ? -0.0 : 0.0;
  }

  // Collect up to 150 significant digits, folding any trailing non-zero digit
  // into a sticky '1' at position 151.
  final sigBuf = StringBuffer();
  var count = 0;
  var hasSticky = false;

  void feedSpan(int from, int to) {
    for (var p = from; p < to; p++) {
      final cu = input.codeUnitAt(p);
      if (count < _kFloat32StickyDigits) {
        sigBuf.writeCharCode(cu);
        count++;
      } else if (cu != 0x30) {
        hasSticky = true;
        return;
      }
    }
  }

  if (firstNzInInt) {
    feedSpan(firstNz, intEnd);
    if (!hasSticky) {
      feedSpan(fracStart, fracEnd);
    }
  } else {
    feedSpan(firstNz, fracEnd);
  }

  if (hasSticky) {
    sigBuf.writeCharCode(0x31); // '1'
    count++;
  }

  var sigStr = sigBuf.toString();
  var trimEnd = sigStr.length;
  while (trimEnd > 1 && sigStr.codeUnitAt(trimEnd - 1) == 0x30) {
    trimEnd--;
  }
  if (trimEnd < sigStr.length) {
    sigStr = sigStr.substring(0, trimEnd);
  }

  final decSig = BigInt.parse(sigStr);
  final decExp = exp10 - (sigStr.length - 1);

  final BigInt n0;
  final BigInt d0;
  if (decExp >= 0) {
    n0 = decSig * _ten.pow(decExp);
    d0 = BigInt.one;
  } else {
    n0 = decSig;
    d0 = _ten.pow(-decExp);
  }

  var e2 = n0.bitLength - d0.bitLength;
  final geGuess = e2 >= 0 ? (n0 >= (d0 << e2)) : ((n0 << (-e2)) >= d0);
  if (!geGuess) {
    e2--;
  }

  if (e2 > 127) {
    return isNeg ? double.negativeInfinity : double.infinity;
  }

  final q = (e2 - 23) > -149 ? (e2 - 23) : -149;
  final BigInt numScaled;
  final BigInt denScaled;
  if (q >= 0) {
    numScaled = n0;
    denScaled = d0 << q;
  } else {
    numScaled = n0 << (-q);
    denScaled = d0;
  }

  final mFloor = numScaled ~/ denScaled;
  final rem = numScaled.remainder(denScaled);
  final cmp = (rem << 1).compareTo(denScaled);
  final m = (cmp > 0 || (cmp == 0 && mFloor.isOdd))
      ? (mFloor + BigInt.one)
      : mFloor;
  final mInt = m.toInt();

  int biasedExp;
  int frac;
  if (e2 < -126) {
    if (mInt == 0) {
      return isNeg ? -0.0 : 0.0;
    }
    if (mInt == 0x800000) {
      biasedExp = 1;
      frac = 0;
    } else {
      biasedExp = 0;
      frac = mInt;
    }
  } else {
    if (mInt == 0x1000000) {
      final bumpedE2 = e2 + 1;
      if (bumpedE2 > 127) {
        return isNeg ? double.negativeInfinity : double.infinity;
      }
      biasedExp = bumpedE2 + 127;
      frac = 0;
    } else {
      biasedExp = e2 + 127;
      frac = mInt & 0x7FFFFF;
    }
  }

  final bits = (isNeg ? 0x80000000 : 0) + (biasedExp * 0x800000) + frac;
  final bd = ByteData(4)..setUint32(0, bits);
  return bd.getFloat32(0);
}

String _buildStickyNormalizedScientific({
  required String input,
  required int intEnd,
  required int fracStart,
  required int fracEnd,
  required int firstNz,
  required bool firstNzInInt,
  required bool isNeg,
  required int exp10,
  required int maxSigDigits,
}) {
  final buf = StringBuffer();
  if (isNeg) {
    buf.writeCharCode(0x2D);
  }
  var count = 0;
  var hasSticky = false;

  void appendSpan(int from, int to) {
    for (var p = from; p < to; p++) {
      final cu = input.codeUnitAt(p);
      if (count == 0) {
        buf.writeCharCode(cu);
        buf.writeCharCode(0x2E); // '.'
        count = 1;
      } else if (count < maxSigDigits) {
        buf.writeCharCode(cu);
        count++;
      } else if (cu != 0x30) {
        hasSticky = true;
        return;
      }
    }
  }

  if (firstNzInInt) {
    appendSpan(firstNz, intEnd);
    if (!hasSticky) {
      appendSpan(fracStart, fracEnd);
    }
  } else {
    appendSpan(firstNz, fracEnd);
  }

  if (count == 1 && !hasSticky) {
    buf.writeCharCode(0x30);
  } else if (hasSticky) {
    buf.writeCharCode(0x31);
  }
  buf.write('e$exp10');
  return buf.toString();
}

/// Formats [value] into its XSD 1.1 canonical scientific string (`"1.0E-1"`,
/// `"0.0E0"`, `"-0.0E0"`, `"INF"`, `"-INF"`, `"NaN"`) for 24-bit `xsd:float`
/// (`isFloat32: true`) or 53-bit `xsd:double` (`isFloat32: false`).
///
/// Uses Burger-Dybvig exact `[v⁻, v⁺]` interval generation, breaking ties
/// between equal-length candidates toward exact [value] and then to an even
/// final digit.
String formatXsdScientific(double value, {required bool isFloat32}) {
  if (value.isNaN) {
    return 'NaN';
  }
  if (value.isInfinite) {
    return value.isNegative ? '-INF' : 'INF';
  }
  if (value == 0.0) {
    return value.isNegative ? '-0.0E0' : '0.0E0';
  }

  final isNeg = value.isNegative;
  final absVal = value.abs();

  late final BigInt f;
  late final int e;
  late final bool isLowerBoundary;

  if (isFloat32) {
    final bd = ByteData(4)..setFloat32(0, absVal);
    final bits = bd.getUint32(0);
    final biasedExp = (bits >> 23) & 0xFF;
    final frac = bits & 0x7FFFFF;
    if (biasedExp == 0) {
      f = BigInt.from(frac);
      e = -149;
      isLowerBoundary = false;
    } else {
      f = BigInt.from(0x800000 | frac);
      e = biasedExp - 150;
      isLowerBoundary = frac == 0 && biasedExp > 1;
    }
  } else {
    final bd = ByteData(8)..setFloat64(0, absVal);
    final hi = bd.getUint32(0);
    final lo = bd.getUint32(4);
    final biasedExp = (hi >> 20) & 0x7FF;
    final fracHi = hi & 0xFFFFF;
    final frac = (BigInt.from(fracHi) << 32) | BigInt.from(lo);
    if (biasedExp == 0) {
      f = frac;
      e = -1074;
      isLowerBoundary = false;
    } else {
      f = (BigInt.one << 52) | frac;
      e = biasedExp - 1075;
      isLowerBoundary = fracHi == 0 && lo == 0 && biasedExp > 1;
    }
  }

  final even = f.isEven;
  var r = BigInt.zero;
  var s = BigInt.zero;
  var mPlus = BigInt.zero;
  var mMinus = BigInt.zero;

  if (!isLowerBoundary) {
    if (e >= 0) {
      r = f << (e + 1);
      s = BigInt.two;
      mPlus = BigInt.one << e;
      mMinus = mPlus;
    } else {
      r = f << 1;
      s = BigInt.one << (1 - e);
      mPlus = BigInt.one;
      mMinus = BigInt.one;
    }
  } else {
    if (e >= 0) {
      r = f << (e + 2);
      s = BigInt.from(4);
      mPlus = BigInt.one << (e + 1);
      mMinus = BigInt.one << e;
    } else {
      r = f << 2;
      s = BigInt.one << (2 - e);
      mPlus = BigInt.two;
      mMinus = BigInt.one;
    }
  }

  final log2Approx = (f.bitLength - 1) + e;
  var k = ((log2Approx * 0.3010299956639812) - 1e-10).ceil();
  if (k >= 0) {
    s = s * _ten.pow(k);
  } else {
    final scale10 = _ten.pow(-k);
    r = r * scale10;
    mPlus = mPlus * scale10;
    mMinus = mMinus * scale10;
  }

  bool geRound(BigInt a, BigInt b) => even ? a >= b : a > b;
  bool leRound(BigInt a, BigInt b) => even ? a <= b : a < b;

  if (geRound(r + mPlus, s)) {
    s = s * _ten;
    k++;
  }

  final sciExp = k - 1;
  final digits = <int>[];

  while (true) {
    r = r * _ten;
    mPlus = mPlus * _ten;
    mMinus = mMinus * _ten;
    final d = (r ~/ s).toInt();
    r = r.remainder(s);

    final tc1 = leRound(r, mMinus);
    final tc2 = geRound(r + mPlus, s);

    if (!tc1 && !tc2) {
      digits.add(d);
      continue;
    }
    if (tc1 && !tc2) {
      digits.add(d);
      break;
    }
    if (!tc1 && tc2) {
      digits.add(d + 1);
      break;
    }
    // Both d and d + 1 round back to value: choose closest to exact value,
    // breaking exact midpoint ties to an even final digit.
    final cmp = (r << 1).compareTo(s);
    if (cmp < 0 || (cmp == 0 && d.isEven)) {
      digits.add(d);
    } else {
      digits.add(d + 1);
    }
    break;
  }

  final out = StringBuffer();
  if (isNeg) {
    out.writeCharCode(0x2D);
  }
  out.writeCharCode(0x30 + digits[0]);
  out.writeCharCode(0x2E);
  if (digits.length == 1) {
    out.writeCharCode(0x30);
  } else {
    for (var idx = 1; idx < digits.length; idx++) {
      out.writeCharCode(0x30 + digits[idx]);
    }
  }
  out.write('E$sciExp');
  return out.toString();
}
