import 'dart:convert';

import 'ascii_table.dart';
import 'components.dart';
import 'validator.dart';

const String _hexDigits = '0123456789ABCDEF';

/// Converts a validated IRI or relative IRI reference [value] (with
/// [hasScheme]) to an ASCII RFC 3986 URI reference string per RFC 3987
/// Section 3.1 Step 2.
String convertIriToUriString(
  String value, {
  required bool hasScheme,
  String Function(String regName)? hostEncoder,
}) {
  // Fast path when the entire IRI reference is already ASCII:
  var allAscii = true;
  for (var i = 0; i < value.length; i++) {
    if (value.codeUnitAt(i) >= 0x80) {
      allAscii = false;
      break;
    }
  }
  if (allAscii) {
    return value;
  }

  final spans = parseInternalSpans(value, hasScheme: hasScheme);
  final buf = StringBuffer();

  if (spans.hasScheme) {
    buf
      ..write(value.substring(0, spans.schemeEnd))
      ..write(':');
  }

  if (spans.hasAuthority) {
    buf.write('//');
    if (spans.userInfoStart >= 0) {
      _writeUtf8PercentEncoded(
        buf,
        value,
        spans.userInfoStart,
        spans.userInfoEnd,
      );
      buf.write('@');
    }

    final hStart = spans.hostStart;
    final hEnd = spans.hostEnd;
    if (spans.isIpLiteralHost) {
      // IP-literal is already ASCII.
      buf.write(value.substring(hStart, hEnd));
    } else if (_rangeHasNonAscii(value, hStart, hEnd)) {
      if (hostEncoder == null) {
        throw UnsupportedError(
          'Cannot convert non-ASCII IRI host to URI without an IDNA hostEncoder callback.',
        );
      }
      final rawHost = value.substring(hStart, hEnd);
      final encodedHost = hostEncoder(rawHost);
      if (!isValidAsciiRegName(encodedHost)) {
        throw FormatException(
          'hostEncoder returned a string that is not a valid ASCII reg-name',
          encodedHost,
        );
      }
      buf.write(encodedHost);
    } else {
      buf.write(value.substring(hStart, hEnd));
    }

    if (spans.portStart >= 0) {
      buf
        ..write(':')
        ..write(value.substring(spans.portStart, spans.portEnd));
    }
  }

  _writeUtf8PercentEncoded(buf, value, spans.pathStart, spans.pathEnd);

  if (spans.hasQuery) {
    buf.write('?');
    _writeUtf8PercentEncoded(buf, value, spans.queryStart, spans.queryEnd);
  }

  if (spans.hasFragment) {
    buf.write('#');
    _writeUtf8PercentEncoded(
      buf,
      value,
      spans.fragmentStart,
      spans.fragmentEnd,
    );
  }

  return buf.toString();
}

/// Converts a validated IRI or relative IRI reference [value] (with
/// [hasScheme]) to a `dart:core` [Uri], throwing [UnsupportedError] on
/// constructs rejected or misparsed by `dart:core` `Uri` (`IPvFuture`, RFC 6874
/// `%25` zone IDs, non-empty ports outside `0..65535`, and non-ASCII hosts
/// without [hostEncoder]).
Uri convertIriToDartUri(
  String value, {
  required bool hasScheme,
  String Function(String regName)? hostEncoder,
}) {
  final spans = parseInternalSpans(value, hasScheme: hasScheme);

  if (spans.isIpFutureHost) {
    throw UnsupportedError(
      'dart:core Uri does not support RFC 3986 IPvFuture host literals.',
    );
  }
  if (spans.hasIpZoneId) {
    throw UnsupportedError(
      'dart:core Uri does not support RFC 6874 IPv6 zone identifiers (%25).',
    );
  }

  if (spans.portStart >= 0 &&
      spans.portStart < spans.portEnd &&
      parseSafePortRange(value, spans.portStart, spans.portEnd) == null) {
    throw UnsupportedError(
      'dart:core Uri does not support port numbers outside 0..65535.',
    );
  }

  final uriString = convertIriToUriString(
    value,
    hasScheme: hasScheme,
    hostEncoder: hostEncoder,
  );
  return Uri.parse(uriString);
}

/// Converts a pre-validated all-ASCII RFC 3986 URI or relative URI reference
/// [uriString] (with [hasScheme]) into an RFC 3987 IRI reference string per
/// RFC 3987 Section 3.2.
///
/// Preserves bracketed `IP-literal` hosts (including RFC 6874 `%25` `ZoneID`s),
/// ASCII characters, and `%00..%7F` triplets verbatim. Decodes maximal valid
/// shortest-form `%80..%FF` UTF-8 sequences into Unicode scalar values only
/// when allowed in that IRI component (`ucschar && !Bidi_Control` in
/// `iuserinfo`, `ihost`, `ipath`, and `ifragment`; `(ucschar || iprivate) &&
/// !Bidi_Control` in `iquery`), preserving all other `%HH` triplets verbatim.
String convertUriReferenceToIriString(
  String uriString, {
  required bool hasScheme,
}) {
  if (!_hasNonAsciiPercentByte(uriString, 0, uriString.length)) {
    return uriString;
  }

  final spans = parseInternalSpans(uriString, hasScheme: hasScheme);
  final buf = StringBuffer();

  if (spans.hasScheme) {
    buf
      ..write(uriString.substring(0, spans.schemeEnd))
      ..write(':');
  }

  if (spans.hasAuthority) {
    buf.write('//');
    if (spans.userInfoStart >= 0) {
      _writeUriToIriComponent(
        buf,
        uriString,
        spans.userInfoStart,
        spans.userInfoEnd,
        allowIprivate: false,
      );
      buf.write('@');
    }

    final hStart = spans.hostStart;
    final hEnd = spans.hostEnd;
    if (spans.isIpLiteralHost) {
      // RFC 6874 ZoneIDs and IP-literals forbid raw non-ASCII ucschar.
      buf.write(uriString.substring(hStart, hEnd));
    } else {
      _writeUriToIriComponent(
        buf,
        uriString,
        hStart,
        hEnd,
        allowIprivate: false,
      );
    }

    if (spans.portStart >= 0) {
      buf
        ..write(':')
        ..write(uriString.substring(spans.portStart, spans.portEnd));
    }
  }

  _writeUriToIriComponent(
    buf,
    uriString,
    spans.pathStart,
    spans.pathEnd,
    allowIprivate: false,
  );

  if (spans.hasQuery) {
    buf.write('?');
    _writeUriToIriComponent(
      buf,
      uriString,
      spans.queryStart,
      spans.queryEnd,
      allowIprivate: true,
    );
  }

  if (spans.hasFragment) {
    buf.write('#');
    _writeUriToIriComponent(
      buf,
      uriString,
      spans.fragmentStart,
      spans.fragmentEnd,
      allowIprivate: false,
    );
  }

  return buf.toString();
}

/// Validates [asciiPath] as an all-ASCII RFC 3986 path (`*( pchar / "/" )`)
/// without scheme or authority parsing, and decodes maximal valid shortest-form
/// `%80..%FF` UTF-8 sequences matching `ucschar && !Bidi_Control` per RFC 3987
/// Section 3.2.
///
/// Returns `null` if [asciiPath] contains non-ASCII characters, characters
/// outside RFC 3986 `pchar` / `'/'`, or malformed `%HH` triplets.
String? decodeAsciiUriPathToIriPath(String asciiPath) {
  final flags = asciiFlags;
  final len = asciiPath.length;
  var hasNonAsciiPct = false;
  var i = 0;
  while (i < len) {
    final cu = asciiPath.codeUnitAt(i);
    if (cu >= 0x80) {
      return null;
    }
    if (cu == 0x2F || (flags[cu] & kFlagPchar) != 0) {
      i++;
      continue;
    }
    if (cu == 0x25) {
      if (i + 2 >= len) {
        return null;
      }
      final h1 = _hexValue(asciiPath.codeUnitAt(i + 1));
      final h2 = _hexValue(asciiPath.codeUnitAt(i + 2));
      if (h1 < 0 || h2 < 0) {
        return null;
      }
      if (h1 >= 8) {
        hasNonAsciiPct = true;
      }
      i += 3;
      continue;
    }
    return null;
  }

  if (!hasNonAsciiPct) {
    return asciiPath;
  }

  final buf = StringBuffer();
  _writeUriToIriComponent(buf, asciiPath, 0, len, allowIprivate: false);
  return buf.toString();
}

bool _hasNonAsciiPercentByte(String s, int start, int end) {
  for (var i = start; i + 2 < end; i++) {
    if (s.codeUnitAt(i) == 0x25) {
      if (_hexValue(s.codeUnitAt(i + 1)) >= 8) {
        return true;
      }
      i += 2;
    }
  }
  return false;
}

void _writeUriToIriComponent(
  StringBuffer buf,
  String s,
  int start,
  int end, {
  required bool allowIprivate,
}) {
  var copyStart = start;
  var i = start;
  while (i < end) {
    if (s.codeUnitAt(i) != 0x25) {
      i++;
      continue;
    }
    final b0 = _decodeValidatedHexPair(s, i + 1);
    if (b0 < 0x80) {
      i += 3;
      continue;
    }

    final (cp, consumedChars) = _tryDecodeShortestUtf8Pct(s, i, end, b0);
    if (cp < 0) {
      i += 3;
      continue;
    }
    if (!_isAllowedDecodedCodePoint(cp, allowIprivate: allowIprivate)) {
      i += consumedChars;
      continue;
    }

    if (i > copyStart) {
      buf.write(s.substring(copyStart, i));
    }
    buf.writeCharCode(cp);
    i += consumedChars;
    copyStart = i;
  }
  if (copyStart < end) {
    buf.write(s.substring(copyStart, end));
  }
}

(int, int) _tryDecodeShortestUtf8Pct(String s, int pos, int end, int b0) {
  if (b0 >= 0xC2 && b0 <= 0xDF) {
    if (pos + 5 >= end || s.codeUnitAt(pos + 3) != 0x25) {
      return (-1, 3);
    }
    final b1 = _decodeValidatedHexPair(s, pos + 4);
    if (b1 < 0x80 || b1 > 0xBF) {
      return (-1, 3);
    }
    final cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F);
    return (cp, 6);
  }

  if (b0 >= 0xE0 && b0 <= 0xEF) {
    if (pos + 8 >= end ||
        s.codeUnitAt(pos + 3) != 0x25 ||
        s.codeUnitAt(pos + 6) != 0x25) {
      return (-1, 3);
    }
    final b1 = _decodeValidatedHexPair(s, pos + 4);
    final b2 = _decodeValidatedHexPair(s, pos + 7);
    if (b2 < 0x80 || b2 > 0xBF) {
      return (-1, 3);
    }
    if (b0 == 0xE0) {
      if (b1 < 0xA0 || b1 > 0xBF) {
        return (-1, 3);
      }
    } else if (b0 == 0xED) {
      if (b1 < 0x80 || b1 > 0x9F) {
        return (-1, 3);
      }
    } else if (b1 < 0x80 || b1 > 0xBF) {
      return (-1, 3);
    }
    final cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F);
    return (cp, 9);
  }

  if (b0 >= 0xF0 && b0 <= 0xF4) {
    if (pos + 11 >= end ||
        s.codeUnitAt(pos + 3) != 0x25 ||
        s.codeUnitAt(pos + 6) != 0x25 ||
        s.codeUnitAt(pos + 9) != 0x25) {
      return (-1, 3);
    }
    final b1 = _decodeValidatedHexPair(s, pos + 4);
    final b2 = _decodeValidatedHexPair(s, pos + 7);
    final b3 = _decodeValidatedHexPair(s, pos + 10);
    if (b2 < 0x80 || b2 > 0xBF || b3 < 0x80 || b3 > 0xBF) {
      return (-1, 3);
    }
    if (b0 == 0xF0) {
      if (b1 < 0x90 || b1 > 0xBF) {
        return (-1, 3);
      }
    } else if (b0 == 0xF4) {
      if (b1 < 0x80 || b1 > 0x8F) {
        return (-1, 3);
      }
    } else if (b1 < 0x80 || b1 > 0xBF) {
      return (-1, 3);
    }
    final cp =
        ((b0 & 0x07) << 18) |
        ((b1 & 0x3F) << 12) |
        ((b2 & 0x3F) << 6) |
        (b3 & 0x3F);
    return (cp, 12);
  }

  return (-1, 3);
}

@pragma('vm:prefer-inline')
bool _isAllowedDecodedCodePoint(int cp, {required bool allowIprivate}) {
  if (cp < 0x10000) {
    if (isBidiControl(cp)) {
      return false;
    }
    return isBmpUcschar(cp) || (allowIprivate && isBmpIprivate(cp));
  }
  return isSupplementaryUcschar(cp) ||
      (allowIprivate && isSupplementaryIprivate(cp));
}

@pragma('vm:prefer-inline')
int _decodeValidatedHexPair(String s, int hexStart) =>
    (_hexValue(s.codeUnitAt(hexStart)) << 4) |
    _hexValue(s.codeUnitAt(hexStart + 1));

@pragma('vm:prefer-inline')
int _hexValue(int cu) {
  if (cu >= 0x30 && cu <= 0x39) {
    return cu - 0x30;
  }
  final lower = cu | 0x20;
  if (lower >= 0x61 && lower <= 0x66) {
    return lower - 0x61 + 10;
  }
  return -1;
}

bool _rangeHasNonAscii(String s, int start, int end) {
  for (var i = start; i < end; i++) {
    if (s.codeUnitAt(i) >= 0x80) {
      return true;
    }
  }
  return false;
}

void _writeUtf8PercentEncoded(StringBuffer buf, String s, int start, int end) {
  var i = start;
  while (i < end) {
    final asciiRunStart = i;
    while (i < end && s.codeUnitAt(i) < 0x80) {
      i++;
    }
    if (i > asciiRunStart) {
      buf.write(s.substring(asciiRunStart, i));
    }
    if (i < end) {
      final nonAsciiStart = i;
      while (i < end && s.codeUnitAt(i) >= 0x80) {
        i++;
      }
      final utf8Bytes = utf8.encode(s.substring(nonAsciiStart, i));
      for (final byte in utf8Bytes) {
        buf
          ..writeCharCode(0x25) // %
          ..writeCharCode(_hexDigits.codeUnitAt(byte >> 4))
          ..writeCharCode(_hexDigits.codeUnitAt(byte & 0x0F));
      }
    }
  }
}
