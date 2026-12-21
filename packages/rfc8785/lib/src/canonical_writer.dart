import 'exception.dart';

const String _kLowerHex = '0123456789abcdef';

/// Whether [codeUnit] is a UTF-16 high (leading) surrogate (`0xD800..0xDBFF`).
bool isHighSurrogate(int codeUnit) => (codeUnit & 0xFC00) == 0xD800;

/// Whether [codeUnit] is a UTF-16 low (trailing) surrogate (`0xDC00..0xDFFF`).
bool isLowSurrogate(int codeUnit) => (codeUnit & 0xFC00) == 0xDC00;

/// Combines a UTF-16 [high] (`0xD800..0xDBFF`) and [low] (`0xDC00..0xDFFF`)
/// surrogate pair into its supplementary Unicode scalar value
/// (`U+10000..U+10FFFF`).
int combineSurrogatePair(int high, int low) =>
    0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);

/// Whether [scalar] is one of the 66 Unicode noncharacters
/// (`U+FDD0..U+FDEF` or `U+xFFFE` / `U+xFFFF` across planes `0..16`).
bool isUnicodeNoncharacter(int scalar) =>
    (scalar >= 0xFDD0 && scalar <= 0xFDEF) ||
    (scalar <= 0x10FFFF && (scalar & 0xFFFE) == 0xFFFE);

/// Returns the canonical RFC 8785 Section 3.2.2.2 UTF-8 byte cost of a single
/// decoded Unicode [scalar] inside a quoted JSON string.
int canonicalScalarUtf8ByteLength(int scalar) {
  if (scalar < 0x20) {
    if (scalar == 0x08 ||
        scalar == 0x09 ||
        scalar == 0x0A ||
        scalar == 0x0C ||
        scalar == 0x0D) {
      return 2;
    }
    return 6;
  }
  if (scalar < 0x80) {
    return (scalar == 0x22 || scalar == 0x5C) ? 2 : 1;
  }
  if (scalar <= 0x7FF) {
    return 2;
  }
  if (scalar <= 0xFFFF) {
    return 3;
  }
  return 4;
}

String _controlOrSpecialEscape(int codeUnit) {
  switch (codeUnit) {
    case 0x08:
      return r'\b';
    case 0x09:
      return r'\t';
    case 0x0A:
      return r'\n';
    case 0x0C:
      return r'\f';
    case 0x0D:
      return r'\r';
    case 0x22:
      return r'\"';
    case 0x5C:
      return r'\\';
    default:
      final hi = _kLowerHex.codeUnitAt((codeUnit >>> 4) & 0xF);
      final lo = _kLowerHex.codeUnitAt(codeUnit & 0xF);
      return String.fromCharCodes(<int>[0x5C, 0x75, 0x30, 0x30, hi, lo]);
  }
}

/// Single `StringBuffer`-backed canonical RFC 8785 output writer tracking
/// emitted UTF-8 byte count and enforcing optional `maxOutputBytes` quotas.
final class CanonicalWriter {
  final StringBuffer _buffer = StringBuffer();

  /// Whether the 66 Unicode noncharacters are permitted in strings and keys.
  final bool allowNoncharacters;

  /// Optional maximum canonical UTF-8 byte length.
  final int? maxOutputBytes;

  int _utf8Bytes = 0;

  /// Creates a canonical output writer with the given profile and byte quota.
  CanonicalWriter({required this.allowNoncharacters, this.maxOutputBytes});

  /// Cumulative canonical UTF-8 bytes emitted or reserved so far (including
  /// `+2`-byte upfront reservations for all currently open containers).
  int get utf8Bytes => _utf8Bytes;

  /// Reserves `+2` canonical UTF-8 bytes upfront for a `{}` or `[]` container
  /// and writes [openCharCode] (`0x7B` or `0x5B`), returning `false` if
  /// [maxOutputBytes] would be exceeded.
  bool writeContainerOpen(int openCharCode) {
    final limit = maxOutputBytes;
    if (limit != null && _utf8Bytes + 2 > limit) {
      return false;
    }
    _utf8Bytes += 2;
    _buffer.writeCharCode(openCharCode);
    return true;
  }

  /// Writes closing container delimiter [closeCharCode] (`0x7D` or `0x5D`)
  /// using the byte already reserved by [writeContainerOpen].
  void writeContainerClose(int closeCharCode) {
    _buffer.writeCharCode(closeCharCode);
  }

  /// Writes a single ASCII delimiter [charCode] (`,` or `:`), returning `false`
  /// if [maxOutputBytes] would be exceeded.
  bool writeSingleAscii(int charCode) {
    final limit = maxOutputBytes;
    if (limit != null && _utf8Bytes + 1 > limit) {
      return false;
    }
    _utf8Bytes += 1;
    _buffer.writeCharCode(charCode);
    return true;
  }

  /// Writes a pre-validated ASCII literal or number [asciiToken], returning
  /// `false` if [maxOutputBytes] would be exceeded.
  bool writeAsciiToken(String asciiToken) {
    final len = asciiToken.length;
    final limit = maxOutputBytes;
    if (limit != null && _utf8Bytes + len > limit) {
      return false;
    }
    _utf8Bytes += len;
    _buffer.write(asciiToken);
    return true;
  }

  /// Validates and writes [value] as an RFC 8785 Section 3.2.2.2 quoted string.
  ///
  /// Performs an `O(1)` length pre-check against [maxOutputBytes] before
  /// scanning [value], then validates lone UTF-16 surrogates, optional Unicode
  /// noncharacters, and per-scalar UTF-8 byte expansion in one pass. Returns
  /// `null` on success or the triggering [JcsErrorReason] on failure.
  JcsErrorReason? writeValidatedQuotedString(String value) {
    final len = value.length;
    final limit = maxOutputBytes;
    if (limit != null && _utf8Bytes + len + 2 > limit) {
      return JcsErrorReason.quotaExceeded;
    }

    _utf8Bytes += 2;
    _buffer.writeCharCode(0x22);

    var chunkStart = 0;
    var i = 0;
    while (i < len) {
      final cu = value.codeUnitAt(i);
      if (cu < 0x80) {
        if (cu >= 0x20 && cu != 0x22 && cu != 0x5C) {
          if (limit != null && _utf8Bytes + 1 > limit) {
            return JcsErrorReason.quotaExceeded;
          }
          _utf8Bytes += 1;
          i++;
        } else {
          final esc = _controlOrSpecialEscape(cu);
          final escLen = esc.length;
          if (limit != null && _utf8Bytes + escLen > limit) {
            return JcsErrorReason.quotaExceeded;
          }
          if (chunkStart < i) {
            _buffer.write(value.substring(chunkStart, i));
          }
          _utf8Bytes += escLen;
          _buffer.write(esc);
          i++;
          chunkStart = i;
        }
      } else if (isHighSurrogate(cu)) {
        if (i + 1 >= len) {
          return JcsErrorReason.loneSurrogate;
        }
        final low = value.codeUnitAt(i + 1);
        if (!isLowSurrogate(low)) {
          return JcsErrorReason.loneSurrogate;
        }
        if (!allowNoncharacters &&
            isUnicodeNoncharacter(combineSurrogatePair(cu, low))) {
          return JcsErrorReason.disallowedNoncharacter;
        }
        if (limit != null && _utf8Bytes + 4 > limit) {
          return JcsErrorReason.quotaExceeded;
        }
        _utf8Bytes += 4;
        i += 2;
      } else if (isLowSurrogate(cu)) {
        return JcsErrorReason.loneSurrogate;
      } else {
        if (!allowNoncharacters && isUnicodeNoncharacter(cu)) {
          return JcsErrorReason.disallowedNoncharacter;
        }
        final cost = cu <= 0x7FF ? 2 : 3;
        if (limit != null && _utf8Bytes + cost > limit) {
          return JcsErrorReason.quotaExceeded;
        }
        _utf8Bytes += cost;
        i++;
      }
    }

    if (chunkStart < len) {
      if (chunkStart == 0) {
        _buffer.write(value);
      } else {
        _buffer.write(value.substring(chunkStart, len));
      }
    }
    _buffer.writeCharCode(0x22);
    return null;
  }

  /// Appends a single trusted ASCII [charCode] without quota or validation
  /// branches (used by Pass 2 of the raw JSON parser).
  void writeTrustedChar(int charCode) {
    _buffer.writeCharCode(charCode);
  }

  /// Appends a trusted pre-validated ASCII [token] without quota or validation
  /// branches (used by Pass 2 of the raw JSON parser).
  void writeTrustedRaw(String token) {
    _buffer.write(token);
  }

  /// Escapes and appends an already-validated, already-quota-accounted
  /// [decoded] string per RFC 8785 Section 3.2.2.2 (used by Pass 2 of the raw
  /// JSON parser).
  void writeTrustedQuotedString(String decoded) {
    final len = decoded.length;
    _buffer.writeCharCode(0x22);
    var chunkStart = 0;
    for (var i = 0; i < len; i++) {
      final cu = decoded.codeUnitAt(i);
      if (cu < 0x20 || cu == 0x22 || cu == 0x5C) {
        if (chunkStart < i) {
          _buffer.write(decoded.substring(chunkStart, i));
        }
        _buffer.write(_controlOrSpecialEscape(cu));
        chunkStart = i + 1;
      }
    }
    if (chunkStart < len) {
      if (chunkStart == 0) {
        _buffer.write(decoded);
      } else {
        _buffer.write(decoded.substring(chunkStart, len));
      }
    }
    _buffer.writeCharCode(0x22);
  }

  /// Returns the completed canonical JSON string.
  String finish() => _buffer.toString();
}
