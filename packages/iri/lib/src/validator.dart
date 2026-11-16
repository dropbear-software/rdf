import 'ascii_table.dart';
import 'diagnostics.dart';

/// Packed status indicating a valid schemed `IRI`.
const int kValidIri = -1;

/// Packed status indicating a valid scheme-less `irelative-ref`.
const int kValidRelativeIri = -2;

@pragma('vm:prefer-inline')
int _packError(int offset, int errorCode) => offset * 16 + errorCode;

/// Validates `input[start..end)` in a single pass against W3C RDF 1.2 Appendix G
/// (`iri-grammar.abnf`).
///
/// Returns [kValidIri] (`-1`) for a valid schemed IRI, [kValidRelativeIri]
/// (`-2`) for a valid scheme-less relative IRI reference (when
/// [requireScheme] is `false`), or a non-negative arithmetic-packed status
/// `failureOffset * 16 + errorCode` on invalid input.
int validateIriSlice(
  String input,
  int start,
  int end, {
  required bool requireScheme,
}) {
  if (start == end) {
    return requireScheme
        ? _packError(start, kErrEmptyInput)
        : kValidRelativeIri;
  }

  final flags = asciiFlags;
  final first = input.codeUnitAt(start);

  // Attempt to match `scheme ":"` (`ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"`).
  if (first < 0x80 && (flags[first] & kFlagAlpha) != 0) {
    var i = start + 1;
    while (i < end) {
      final c = input.codeUnitAt(i);
      if (c >= 0x80 || (flags[c] & kFlagSchemeCont) == 0) {
        break;
      }
      i++;
    }
    if (i < end && input.codeUnitAt(i) == 0x3A) {
      // Matched `scheme ":"`; validate `ihier-part [ "?" iquery ] [ "#" ifragment ]`.
      final err = _validateHierAndTail(
        input,
        i + 1,
        end,
        allowColonInFirstSeg: true,
      );
      return err < 0 ? kValidIri : err;
    }

    if (requireScheme) {
      return _classifyFailedSchemeAfterAlpha(input, start, i, end);
    }
  } else if (requireScheme) {
    return _classifyFailedSchemeAtStart(input, start, end);
  }

  // Validate `irelative-ref = irelative-part [ "?" iquery ] [ "#" ifragment ]`.
  final err = _validateHierAndTail(
    input,
    start,
    end,
    allowColonInFirstSeg: false,
  );
  return err < 0 ? kValidRelativeIri : err;
}

int _classifyFailedSchemeAfterAlpha(
  String input,
  int start,
  int failPos,
  int end,
) {
  if (failPos == end) {
    return _packError(start, kErrMissingScheme);
  }
  final ch = input.codeUnitAt(failPos);
  if (ch == 0x2F || ch == 0x3F || ch == 0x23) {
    return _packError(start, kErrMissingScheme);
  }
  // Check whether ':' appears before '/', '?', '#', or end.
  for (var k = failPos + 1; k < end; k++) {
    final c = input.codeUnitAt(k);
    if (c == 0x3A) {
      return _packError(
        failPos,
        _surrogateOrCodeError(input, failPos, end, kErrInvalidScheme),
      );
    }
    if (c == 0x2F || c == 0x3F || c == 0x23) {
      break;
    }
  }
  return _packError(start, kErrMissingScheme);
}

int _classifyFailedSchemeAtStart(String input, int start, int end) {
  final first = input.codeUnitAt(start);
  if (first == 0x3A) {
    return _packError(start, kErrInvalidScheme);
  }
  for (var k = start; k < end; k++) {
    final c = input.codeUnitAt(k);
    if (c == 0x3A) {
      return _packError(
        start,
        _surrogateOrCodeError(input, start, end, kErrInvalidScheme),
      );
    }
    if (c == 0x2F || c == 0x3F || c == 0x23) {
      break;
    }
  }
  return _packError(start, kErrMissingScheme);
}

int _surrogateOrCodeError(String input, int pos, int end, int fallbackCode) {
  final cu = input.codeUnitAt(pos);
  if (isLowSurrogate(cu)) {
    return kErrUnpairedSurrogate;
  }
  if (isHighSurrogate(cu) &&
      (pos + 1 >= end || !isLowSurrogate(input.codeUnitAt(pos + 1)))) {
    return kErrUnpairedSurrogate;
  }
  return fallbackCode;
}

int _validateHierAndTail(
  String input,
  int pos,
  int end, {
  required bool allowColonInFirstSeg,
}) {
  var i = pos;

  if (i < end) {
    final c0 = input.codeUnitAt(i);
    if (c0 == 0x2F) {
      // '/'
      if (i + 1 < end && input.codeUnitAt(i + 1) == 0x2F) {
        // `"//" iauthority ipath-abempty`
        final authRes = _validateAuthority(input, i + 2, end);
        if (authRes >= 0) {
          return authRes;
        }
        i = -1 - authRes;
        // Validate `ipath-abempty = *( "/" isegment )` (next char, if not '?'/'#'/end, is '/').
        final pathRes = _validatePathTail(
          input,
          i,
          end,
          allowColonFirstSeg: true,
        );
        if (pathRes >= 0) {
          return pathRes;
        }
        i = -1 - pathRes;
      } else {
        // `ipath-absolute = "/" [ isegment-nz *( "/" isegment ) ]`
        final pathRes = _validatePathTail(
          input,
          i + 1,
          end,
          allowColonFirstSeg: true,
        );
        if (pathRes >= 0) {
          return pathRes;
        }
        i = -1 - pathRes;
      }
    } else if (c0 != 0x3F && c0 != 0x23) {
      // `ipath-rootless` (when allowColonInFirstSeg) or `ipath-noscheme` (when !allowColonInFirstSeg).
      final pathRes = _validatePathTail(
        input,
        i,
        end,
        allowColonFirstSeg: allowColonInFirstSeg,
      );
      if (pathRes >= 0) {
        return pathRes;
      }
      i = -1 - pathRes;
    }
  }

  // Optional `"?" iquery`
  if (i < end && input.codeUnitAt(i) == 0x3F) {
    final qRes = _validateQueryOrFragment(input, i + 1, end, isQuery: true);
    if (qRes >= 0) {
      return qRes;
    }
    i = -1 - qRes;
  }

  // Optional `"#" ifragment`
  if (i < end && input.codeUnitAt(i) == 0x23) {
    final fRes = _validateQueryOrFragment(input, i + 1, end, isQuery: false);
    if (fRes >= 0) {
      return fRes;
    }
    i = -1 - fRes;
  }

  return -1;
}

/// Validates `iauthority = [ iuserinfo "@" ] ihost [ ":" port ]` starting at
/// [authStart]. Returns `-1 - authEnd` on success, or packed non-negative error.
int _validateAuthority(String input, int authStart, int end) {
  var authEnd = authStart;
  var firstAt = -1;
  while (authEnd < end) {
    final c = input.codeUnitAt(authEnd);
    if (c == 0x2F || c == 0x3F || c == 0x23) {
      break;
    }
    if (c == 0x40 && firstAt < 0) {
      firstAt = authEnd;
    }
    authEnd++;
  }

  var hostStart = authStart;
  if (firstAt >= 0) {
    final uErr = _validateUserInfo(input, authStart, firstAt);
    if (uErr >= 0) {
      return uErr;
    }
    hostStart = firstAt + 1;
  }

  final hErr = _validateHostAndPort(input, hostStart, authEnd);
  if (hErr >= 0) {
    return hErr;
  }
  return -1 - authEnd;
}

int _validateUserInfo(String input, int start, int end) {
  final flags = asciiFlags;
  var i = start;
  while (i < end) {
    final cu = input.codeUnitAt(i);
    if (cu < 0x80) {
      if ((flags[cu] & kMaskRegNameAscii) != 0 || cu == 0x3A) {
        i++;
        continue;
      }
      if (cu == 0x25) {
        final pctErr = _checkPctEncoded(input, i, end);
        if (pctErr >= 0) {
          return pctErr;
        }
        i += 3;
        continue;
      }
      return _packError(i, kErrInvalidUserInfo);
    }
    final uniRes = _checkUnicodeChar(
      input,
      i,
      end,
      allowIprivate: false,
      errCode: kErrInvalidUserInfo,
    );
    if (uniRes >= 0) {
      return uniRes;
    }
    i += (-uniRes);
  }
  return -1;
}

int _validateHostAndPort(String input, int hostStart, int authEnd) {
  final flags = asciiFlags;
  if (hostStart < authEnd && input.codeUnitAt(hostStart) == 0x5B) {
    // `IP-literal = "[" ( IPv6address / IPv6addrz / IPvFuture ) "]"`
    var closeBracket = -1;
    for (var k = hostStart + 1; k < authEnd; k++) {
      if (input.codeUnitAt(k) == 0x5D) {
        closeBracket = k;
        break;
      }
    }
    if (closeBracket < 0) {
      return _packError(hostStart, kErrInvalidIpLiteral);
    }
    final ipErr = _validateIpLiteralBody(input, hostStart + 1, closeBracket);
    if (ipErr >= 0) {
      return ipErr;
    }
    final afterHost = closeBracket + 1;
    if (afterHost == authEnd) {
      return -1;
    }
    if (input.codeUnitAt(afterHost) != 0x3A) {
      return _packError(afterHost, kErrInvalidHost);
    }
    return _validatePort(input, afterHost + 1, authEnd);
  }

  // `ihost` = `IPv4address / ireg-name` (where `IPv4address` is a subset of `ireg-name`).
  var i = hostStart;
  while (i < authEnd) {
    final cu = input.codeUnitAt(i);
    if (cu < 0x80) {
      if ((flags[cu] & kMaskRegNameAscii) != 0) {
        i++;
        continue;
      }
      if (cu == 0x3A) {
        return _validatePort(input, i + 1, authEnd);
      }
      if (cu == 0x25) {
        final pctErr = _checkPctEncoded(input, i, authEnd);
        if (pctErr >= 0) {
          return pctErr;
        }
        i += 3;
        continue;
      }
      return _packError(i, kErrInvalidHost);
    }
    final uniRes = _checkUnicodeChar(
      input,
      i,
      authEnd,
      allowIprivate: false,
      errCode: kErrInvalidHost,
    );
    if (uniRes >= 0) {
      return uniRes;
    }
    i += (-uniRes);
  }
  return -1;
}

int _validatePort(String input, int portStart, int authEnd) {
  final flags = asciiFlags;
  for (var i = portStart; i < authEnd; i++) {
    final cu = input.codeUnitAt(i);
    if (cu >= 0x80 || (flags[cu] & kFlagDigit) == 0) {
      return _packError(
        i,
        _surrogateOrCodeError(input, i, authEnd, kErrInvalidPort),
      );
    }
  }
  return -1;
}

int _validateIpLiteralBody(String input, int start, int end) {
  if (start == end) {
    return _packError(start, kErrInvalidIpLiteral);
  }
  final first = input.codeUnitAt(start);
  if (first == 0x76 || first == 0x56) {
    // `IPvFuture = "v" 1*HEXDIG "." 1*( unreserved / sub-delims / ":" )`
    return _validateIpvFuture(input, start, end);
  }

  // Check for RFC 6874 `%25` ZoneID suffix.
  var pctPos = -1;
  for (var i = start; i < end; i++) {
    if (input.codeUnitAt(i) == 0x25) {
      pctPos = i;
      break;
    }
  }

  final ipv6End = pctPos >= 0 ? pctPos : end;
  final ipv6Err = _validateIpv6Address(input, start, ipv6End);
  if (ipv6Err >= 0) {
    return ipv6Err;
  }

  if (pctPos >= 0) {
    // Must be literal "%25" followed by `ZoneID = 1*( unreserved / pct-encoded )`.
    if (pctPos + 2 >= end ||
        input.codeUnitAt(pctPos + 1) != 0x32 ||
        input.codeUnitAt(pctPos + 2) != 0x35) {
      return _packError(pctPos, kErrInvalidIpLiteral);
    }
    final zoneStart = pctPos + 3;
    if (zoneStart == end) {
      return _packError(zoneStart, kErrInvalidIpLiteral);
    }
    final flags = asciiFlags;
    var i = zoneStart;
    while (i < end) {
      final cu = input.codeUnitAt(i);
      if (cu < 0x80 && (flags[cu] & kFlagUnreserved) != 0) {
        i++;
        continue;
      }
      if (cu == 0x25) {
        final pctErr = _checkPctEncoded(input, i, end);
        if (pctErr >= 0) {
          return pctErr;
        }
        i += 3;
        continue;
      }
      return _packError(
        i,
        _surrogateOrCodeError(input, i, end, kErrInvalidIpLiteral),
      );
    }
  }
  return -1;
}

int _validateIpvFuture(String input, int start, int end) {
  final flags = asciiFlags;
  var i = start + 1;
  final hexStart = i;
  while (i < end) {
    final cu = input.codeUnitAt(i);
    if (cu >= 0x80 || (flags[cu] & kFlagHex) == 0) {
      break;
    }
    i++;
  }
  if (i == hexStart || i >= end || input.codeUnitAt(i) != 0x2E) {
    return _packError(
      i < end ? i : start,
      _surrogateOrCodeError(
        input,
        i < end ? i : start,
        end,
        kErrInvalidIpLiteral,
      ),
    );
  }
  i++; // past '.'
  if (i == end) {
    return _packError(i, kErrInvalidIpLiteral);
  }
  while (i < end) {
    final cu = input.codeUnitAt(i);
    if (cu >= 0x80 || ((flags[cu] & kMaskRegNameAscii) == 0 && cu != 0x3A)) {
      return _packError(
        i,
        _surrogateOrCodeError(input, i, end, kErrInvalidIpLiteral),
      );
    }
    i++;
  }
  return -1;
}

int _validateIpv6Address(String input, int start, int end) {
  if (start == end) {
    return _packError(start, kErrInvalidIpLiteral);
  }
  final flags = asciiFlags;
  var pos = start;
  var groupsBefore = 0;
  var groupsAfter = 0;
  var seenDoubleColon = false;

  if (input.codeUnitAt(pos) == 0x3A) {
    if (pos + 1 >= end || input.codeUnitAt(pos + 1) != 0x3A) {
      return _packError(pos, kErrInvalidIpLiteral);
    }
    seenDoubleColon = true;
    pos += 2;
    if (pos == end) {
      return -1; // `[::]`
    }
  }

  while (pos < end) {
    final groupStart = pos;
    while (pos < end) {
      final cu = input.codeUnitAt(pos);
      if (cu >= 0x80 || (flags[cu] & kFlagHex) == 0) {
        break;
      }
      pos++;
    }

    if (pos < end && input.codeUnitAt(pos) == 0x2E) {
      // Embedded trailing IPv4 address (`ls32`).
      final v4Err = _validateStrictIpv4(input, groupStart, end);
      if (v4Err >= 0) {
        return v4Err;
      }
      if (seenDoubleColon) {
        groupsAfter += 2;
      } else {
        groupsBefore += 2;
      }
      pos = end;
      break;
    }

    final hexLen = pos - groupStart;
    if (hexLen == 0 || hexLen > 4) {
      final failAt = pos < end ? pos : groupStart;
      return _packError(
        failAt,
        _surrogateOrCodeError(input, failAt, end, kErrInvalidIpLiteral),
      );
    }

    if (seenDoubleColon) {
      groupsAfter++;
    } else {
      groupsBefore++;
    }

    if (pos == end) {
      break;
    }

    if (input.codeUnitAt(pos) != 0x3A) {
      return _packError(
        pos,
        _surrogateOrCodeError(input, pos, end, kErrInvalidIpLiteral),
      );
    }
    pos++; // past ':'
    if (pos == end) {
      // Trailing single ':' is invalid.
      return _packError(pos - 1, kErrInvalidIpLiteral);
    }
    if (input.codeUnitAt(pos) == 0x3A) {
      if (seenDoubleColon) {
        return _packError(pos, kErrInvalidIpLiteral);
      }
      seenDoubleColon = true;
      pos++;
      if (pos == end) {
        break;
      }
    }
  }

  if (seenDoubleColon) {
    if (groupsBefore + groupsAfter > 7) {
      return _packError(start, kErrInvalidIpLiteral);
    }
  } else if (groupsBefore != 8) {
    return _packError(start, kErrInvalidIpLiteral);
  }
  return -1;
}

int _validateStrictIpv4(String input, int start, int end) {
  final flags = asciiFlags;
  var pos = start;
  for (var octet = 0; octet < 4; octet++) {
    if (pos >= end) {
      return _packError(start, kErrInvalidIpLiteral);
    }
    final octetStart = pos;
    var value = 0;
    while (pos < end) {
      final cu = input.codeUnitAt(pos);
      if (cu >= 0x80 || (flags[cu] & kFlagDigit) == 0) {
        break;
      }
      value = value * 10 + (cu - 0x30);
      pos++;
      if (pos - octetStart > 3) {
        return _packError(octetStart, kErrInvalidIpLiteral);
      }
    }
    final digitCount = pos - octetStart;
    if (digitCount == 0 ||
        (digitCount > 1 && input.codeUnitAt(octetStart) == 0x30) ||
        value > 255) {
      final failAt = pos < end && digitCount == 0 ? pos : octetStart;
      return _packError(
        failAt,
        _surrogateOrCodeError(input, failAt, end, kErrInvalidIpLiteral),
      );
    }
    if (octet < 3) {
      if (pos >= end || input.codeUnitAt(pos) != 0x2E) {
        final failAt = pos < end ? pos : start;
        return _packError(
          failAt,
          _surrogateOrCodeError(input, failAt, end, kErrInvalidIpLiteral),
        );
      }
      pos++; // past '.'
    }
  }
  if (pos != end) {
    return _packError(
      pos,
      _surrogateOrCodeError(input, pos, end, kErrInvalidIpLiteral),
    );
  }
  return -1;
}

/// Validates path characters from [start] until `'?'`, `'#'`, or [end].
/// Returns `-1 - pathEnd` on success, or packed non-negative error.
int _validatePathTail(
  String input,
  int start,
  int end, {
  required bool allowColonFirstSeg,
}) {
  final flags = asciiFlags;
  var allowColon = allowColonFirstSeg;
  var i = start;
  while (i < end) {
    final cu = input.codeUnitAt(i);
    if (cu < 0x80) {
      if (cu == 0x3F || cu == 0x23) {
        break;
      }
      if (cu == 0x2F) {
        allowColon = true;
        i++;
        continue;
      }
      final mask = allowColon ? kFlagPchar : kFlagPcharNoColon;
      if ((flags[cu] & mask) != 0) {
        i++;
        continue;
      }
      if (cu == 0x25) {
        final pctErr = _checkPctEncoded(input, i, end);
        if (pctErr >= 0) {
          return pctErr;
        }
        i += 3;
        continue;
      }
      if (cu == 0x3A && !allowColon) {
        return _packError(i, kErrColonInRelativePath);
      }
      return _packError(i, kErrInvalidCharacter);
    }
    final uniRes = _checkUnicodeChar(
      input,
      i,
      end,
      allowIprivate: false,
      errCode: kErrInvalidCharacter,
    );
    if (uniRes >= 0) {
      return uniRes;
    }
    i += (-uniRes);
  }
  return -1 - i;
}

/// Validates `iquery` (until `'#'` or [end]) or `ifragment` (until [end]).
/// Returns `-1 - stopIndex` on success, or packed non-negative error.
int _validateQueryOrFragment(
  String input,
  int start,
  int end, {
  required bool isQuery,
}) {
  final flags = asciiFlags;
  var i = start;
  while (i < end) {
    final cu = input.codeUnitAt(i);
    if (cu < 0x80) {
      if (isQuery && cu == 0x23) {
        break;
      }
      if ((flags[cu] & kFlagPchar) != 0 || cu == 0x2F || cu == 0x3F) {
        i++;
        continue;
      }
      if (cu == 0x25) {
        final pctErr = _checkPctEncoded(input, i, end);
        if (pctErr >= 0) {
          return pctErr;
        }
        i += 3;
        continue;
      }
      return _packError(i, kErrInvalidCharacter);
    }
    final uniRes = _checkUnicodeChar(
      input,
      i,
      end,
      allowIprivate: isQuery,
      errCode: kErrInvalidCharacter,
    );
    if (uniRes >= 0) {
      return uniRes;
    }
    i += (-uniRes);
  }
  return -1 - i;
}

@pragma('vm:prefer-inline')
int _checkPctEncoded(String input, int pctIndex, int end) {
  if (pctIndex + 2 >= end) {
    return _packError(pctIndex, kErrInvalidPercentEncoding);
  }
  final flags = asciiFlags;
  final h1 = input.codeUnitAt(pctIndex + 1);
  if (h1 >= 0x80 || (flags[h1] & kFlagHex) == 0) {
    return _packError(pctIndex, kErrInvalidPercentEncoding);
  }
  final h2 = input.codeUnitAt(pctIndex + 2);
  if (h2 >= 0x80 || (flags[h2] & kFlagHex) == 0) {
    return _packError(pctIndex, kErrInvalidPercentEncoding);
  }
  return -1;
}

/// Validates a non-ASCII UTF-16 sequence at [pos] (`input.codeUnitAt(pos) >= 0x80`).
/// Returns `-1` (1 code unit consumed) or `-2` (2 code units consumed) on
/// success, or a packed non-negative error on failure.
int _checkUnicodeChar(
  String input,
  int pos,
  int end, {
  required bool allowIprivate,
  required int errCode,
}) {
  final cu = input.codeUnitAt(pos);
  if (cu < 0xA0) {
    return _packError(pos, errCode);
  }
  if (isHighSurrogate(cu)) {
    if (pos + 1 >= end) {
      return _packError(pos, kErrUnpairedSurrogate);
    }
    final low = input.codeUnitAt(pos + 1);
    if (!isLowSurrogate(low)) {
      return _packError(pos, kErrUnpairedSurrogate);
    }
    final cp = combineSurrogates(cu, low);
    if (isSupplementaryUcschar(cp) ||
        (allowIprivate && isSupplementaryIprivate(cp))) {
      return -2;
    }
    return _packError(pos, errCode);
  }
  if (isLowSurrogate(cu)) {
    return _packError(pos, kErrUnpairedSurrogate);
  }
  if (isBmpUcschar(cu) || (allowIprivate && isBmpIprivate(cu))) {
    return -1;
  }
  return _packError(pos, errCode);
}

/// Validates that [regName] matches RFC 3986 ASCII `reg-name`
/// (`*( unreserved / pct-encoded / sub-delims )`).
bool isValidAsciiRegName(String regName) {
  final flags = asciiFlags;
  final len = regName.length;
  var i = 0;
  while (i < len) {
    final cu = regName.codeUnitAt(i);
    if (cu >= 0x80) {
      return false;
    }
    if ((flags[cu] & kMaskRegNameAscii) != 0) {
      i++;
      continue;
    }
    if (cu == 0x25) {
      if (_checkPctEncoded(regName, i, len) >= 0) {
        return false;
      }
      i += 3;
      continue;
    }
    return false;
  }
  return true;
}
