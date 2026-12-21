import 'exception.dart';

/// Maximum length of a raw JSON number token passed directly to [double.parse]
/// before synthesizing a sticky-digit scientific representation.
const int _kDirectParseMaxLength = 800;

/// Number of significant decimal digits preserved before folding remaining
/// non-zero digits into a trailing sticky `'1'` (`768` exceeds the `767` digits
/// needed to distinguish every binary64 midpoint near `5e-324`).
const int _kFloat64StickyDigits = 768;

/// Outcome of scanning and formatting an RFC 8259 Section 6 number token.
final class JsonNumberScanResult {
  /// Canonical ECMA-262 Section 7.1.12.1 ASCII representation when valid.
  final String? canonical;

  /// Exclusive end index of the scanned number token in the input string.
  final int tokenEnd;

  /// Structured failure descriptor when scanning or binary64 conversion fails.
  final JcsFailure? failure;

  /// Creates a successful number scan outcome.
  const JsonNumberScanResult.ok(String this.canonical, this.tokenEnd)
    : failure = null;

  /// Creates a failed number scan outcome.
  const JsonNumberScanResult.err(JcsFailure this.failure)
    : canonical = null,
      tokenEnd = -1;
}

/// Scans an RFC 8259 Section 6 JSON number starting at [tokenStart] within
/// `[tokenStart, actualEnd)` of [input], converts it to IEEE-754 binary64
/// round-ties-to-even, and formats it per ECMA-262 Section 7.1.12.1.
JsonNumberScanResult scanAndFormatJsonNumber(
  String input,
  int tokenStart,
  int actualEnd,
) {
  var i = tokenStart;
  if (i >= actualEnd) {
    return JsonNumberScanResult.err(
      JcsFailure.raw(
        JcsErrorReason.syntaxError,
        actualEnd,
        detail: 'Expected JSON number',
      ),
    );
  }

  var isNeg = false;
  if (input.codeUnitAt(i) == 0x2D) {
    isNeg = true;
    i++;
    if (i >= actualEnd) {
      return JsonNumberScanResult.err(
        JcsFailure.raw(
          JcsErrorReason.syntaxError,
          actualEnd,
          detail: 'Expected digit after leading minus sign in JSON number',
        ),
      );
    }
  }

  var firstNz = -1;
  var firstNzInInt = false;
  final firstDigit = input.codeUnitAt(i);
  if (firstDigit == 0x30) {
    i++;
  } else if (firstDigit >= 0x31 && firstDigit <= 0x39) {
    firstNz = i;
    firstNzInInt = true;
    i++;
    while (i < actualEnd && (input.codeUnitAt(i) ^ 0x30) <= 9) {
      i++;
    }
  } else {
    return JsonNumberScanResult.err(
      JcsFailure.raw(
        JcsErrorReason.syntaxError,
        i,
        detail: 'Invalid leading character in JSON number',
      ),
    );
  }
  final intEnd = i;

  var fracStart = i;
  var fracEnd = i;
  if (i < actualEnd && input.codeUnitAt(i) == 0x2E) {
    i++;
    fracStart = i;
    if (i >= actualEnd || (input.codeUnitAt(i) ^ 0x30) > 9) {
      return JsonNumberScanResult.err(
        JcsFailure.raw(
          JcsErrorReason.syntaxError,
          i,
          detail: 'Expected fractional digit after decimal point',
        ),
      );
    }
    while (i < actualEnd) {
      final cu = input.codeUnitAt(i);
      if ((cu ^ 0x30) > 9) {
        break;
      }
      if (firstNz < 0 && cu != 0x30) {
        firstNz = i;
        firstNzInInt = false;
      }
      i++;
    }
    fracEnd = i;
  }

  var signedExp = 0;
  if (i < actualEnd) {
    final expCu = input.codeUnitAt(i);
    if (expCu == 0x65 || expCu == 0x45) {
      final expPos = i;
      i++;
      if (i >= actualEnd) {
        return JsonNumberScanResult.err(
          JcsFailure.raw(
            JcsErrorReason.syntaxError,
            actualEnd,
            detail: 'Expected exponent digits in JSON number',
          ),
        );
      }
      var expNeg = false;
      final signCu = input.codeUnitAt(i);
      if (signCu == 0x2B || signCu == 0x2D) {
        expNeg = signCu == 0x2D;
        i++;
      }
      if (i >= actualEnd || (input.codeUnitAt(i) ^ 0x30) > 9) {
        return JsonNumberScanResult.err(
          JcsFailure.raw(
            JcsErrorReason.syntaxError,
            i,
            detail: 'Expected exponent digits in JSON number',
          ),
        );
      }
      final saturation = (expPos - tokenStart) + 2048;
      var rawExp = 0;
      while (i < actualEnd) {
        final d = input.codeUnitAt(i) ^ 0x30;
        if (d > 9) {
          break;
        }
        if (rawExp < saturation) {
          rawExp = rawExp * 10 + d;
        }
        i++;
      }
      signedExp = expNeg ? -rawExp : rawExp;
    }
  }

  final tokenEnd = i;
  if (tokenEnd < actualEnd &&
      !_isNumberTerminator(input.codeUnitAt(tokenEnd))) {
    return JsonNumberScanResult.err(
      JcsFailure.raw(
        JcsErrorReason.syntaxError,
        tokenEnd,
        detail: 'Unexpected character in JSON number',
      ),
    );
  }

  // All-zero mantissa (`0`, `-0`, `0.00`, `0e+999999999`) -> canonical `"0"`.
  if (firstNz < 0) {
    return JsonNumberScanResult.ok('0', tokenEnd);
  }

  final sciExp10 = firstNzInInt
      ? (intEnd - firstNz - 1) + signedExp
      : -(firstNz - fracStart + 1) + signedExp;

  if (sciExp10 > 309) {
    return JsonNumberScanResult.err(
      JcsFailure.raw(JcsErrorReason.nonFiniteNumber, tokenStart),
    );
  }
  if (sciExp10 < -325) {
    return JsonNumberScanResult.ok('0', tokenEnd);
  }

  final tokenLen = tokenEnd - tokenStart;
  final double parsed;
  if (tokenLen <= _kDirectParseMaxLength) {
    parsed = double.parse(input.substring(tokenStart, tokenEnd));
  } else {
    final normalized = _buildStickyNormalizedScientific(
      input: input,
      intEnd: intEnd,
      fracStart: fracStart,
      fracEnd: fracEnd,
      firstNz: firstNz,
      firstNzInInt: firstNzInInt,
      isNeg: isNeg,
      exp10: sciExp10,
    );
    parsed = double.parse(normalized);
  }

  final formatted = formatEs6Number(parsed);
  if (formatted == null) {
    return JsonNumberScanResult.err(
      JcsFailure.raw(JcsErrorReason.nonFiniteNumber, tokenStart),
    );
  }
  return JsonNumberScanResult.ok(formatted, tokenEnd);
}

/// Formats [value] according to ECMA-262 Section 7.1.12.1 (`Number::toString`)
/// and IETF RFC 8785 Section 3.2.2.3 (`-0.0` -> `"0"`), returning `null` if
/// [value] is `NaN` or `±Infinity`.
String? formatEs6Number(double value) {
  if (!value.isFinite) {
    return null;
  }
  if (value == 0.0) {
    return '0';
  }

  final absVal = value.abs();
  if (value.truncateToDouble() == value && absVal <= 9007199254740991.0) {
    return value.toInt().toString();
  }

  final raw = absVal.toString();
  final rawLen = raw.length;

  var eIdx = -1;
  var dotIdx = -1;
  for (var idx = 0; idx < rawLen; idx++) {
    final cu = raw.codeUnitAt(idx);
    if (cu == 0x2E) {
      dotIdx = idx;
    } else if (cu == 0x65 || cu == 0x45) {
      eIdx = idx;
      break;
    }
  }

  final mantEnd = eIdx < 0 ? rawLen : eIdx;
  var exp = 0;
  if (eIdx >= 0) {
    var p = eIdx + 1;
    var expNeg = false;
    if (p < rawLen) {
      final sign = raw.codeUnitAt(p);
      if (sign == 0x2B || sign == 0x2D) {
        expNeg = sign == 0x2D;
        p++;
      }
    }
    while (p < rawLen) {
      exp = exp * 10 + (raw.codeUnitAt(p) ^ 0x30);
      p++;
    }
    if (expNeg) {
      exp = -exp;
    }
  }

  var n = (dotIdx < 0 ? mantEnd : dotIdx) + exp;

  // Collect significant digits into fixed char-code list (<= 24 digits for
  // binary64 shortest round-trip representations), stripping leading zeros
  // (decrementing `n` for each) and stripping trailing zeros.
  final sig = <int>[];
  var seenNonZero = false;
  for (var idx = 0; idx < mantEnd; idx++) {
    final cu = raw.codeUnitAt(idx);
    if (cu == 0x2E) {
      continue;
    }
    if (!seenNonZero) {
      if (cu == 0x30) {
        n--;
        continue;
      }
      seenNonZero = true;
    }
    sig.add(cu);
  }
  while (sig.length > 1 && sig.last == 0x30) {
    sig.removeLast();
  }

  final k = sig.length;
  final buf = StringBuffer();
  if (value < 0) {
    buf.writeCharCode(0x2D);
  }

  if (k <= n && n <= 21) {
    for (var idx = 0; idx < k; idx++) {
      buf.writeCharCode(sig[idx]);
    }
    for (var z = n - k; z > 0; z--) {
      buf.writeCharCode(0x30);
    }
  } else if (0 < n && n < k) {
    for (var idx = 0; idx < n; idx++) {
      buf.writeCharCode(sig[idx]);
    }
    buf.writeCharCode(0x2E);
    for (var idx = n; idx < k; idx++) {
      buf.writeCharCode(sig[idx]);
    }
  } else if (-6 < n && n <= 0) {
    buf.write('0.');
    for (var z = -n; z > 0; z--) {
      buf.writeCharCode(0x30);
    }
    for (var idx = 0; idx < k; idx++) {
      buf.writeCharCode(sig[idx]);
    }
  } else {
    buf.writeCharCode(sig[0]);
    if (k > 1) {
      buf.writeCharCode(0x2E);
      for (var idx = 1; idx < k; idx++) {
        buf.writeCharCode(sig[idx]);
      }
    }
    final expVal = n - 1;
    if (expVal >= 0) {
      buf.write('e+');
      buf.write(expVal);
    } else {
      buf.write('e-');
      buf.write(-expVal);
    }
  }

  return buf.toString();
}

bool _isNumberTerminator(int cu) =>
    cu == 0x20 ||
    cu == 0x09 ||
    cu == 0x0A ||
    cu == 0x0D ||
    cu == 0x2C ||
    cu == 0x5D ||
    cu == 0x7D;

String _buildStickyNormalizedScientific({
  required String input,
  required int intEnd,
  required int fracStart,
  required int fracEnd,
  required int firstNz,
  required bool firstNzInInt,
  required bool isNeg,
  required int exp10,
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
        buf.writeCharCode(0x2E);
        count = 1;
      } else if (count < _kFloat64StickyDigits) {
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
