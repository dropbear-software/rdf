/// Internal parsed UTF-16 delimiter offsets for a validated IRI or relative
/// IRI reference string.
final class InternalIriSpans {
  /// Raw validated IRI / relative IRI reference string.
  final String source;

  /// End index of `scheme` (`-1` when scheme is absent).
  final int schemeEnd;

  /// Start index of `authority` after `"//"` (`-1` when `"//"` is absent).
  final int authorityStart;

  /// End index of `authority` (`-1` when `"//"` is absent).
  final int authorityEnd;

  /// Start index of `userInfo` (`-1` when `@` is absent).
  final int userInfoStart;

  /// End index of `userInfo` at `@` (`-1` when `@` is absent).
  final int userInfoEnd;

  /// Start index of `host` (`-1` when `"//"` is absent).
  final int hostStart;

  /// End index of `host` (`-1` when `"//"` is absent).
  final int hostEnd;

  /// Start index of `port` after `:` (`-1` when port `:` is absent).
  final int portStart;

  /// End index of `port` (`-1` when port `:` is absent).
  final int portEnd;

  /// Start index of `path` (always `>= 0`).
  final int pathStart;

  /// End index of `path` (always `>= pathStart`).
  final int pathEnd;

  /// Start index of `query` after `?` (`-1` when `?` is absent).
  final int queryStart;

  /// End index of `query` (`-1` when `?` is absent).
  final int queryEnd;

  /// Start index of `fragment` after `#` (`-1` when `#` is absent).
  final int fragmentStart;

  /// End index of `fragment` (`-1` when `#` is absent).
  final int fragmentEnd;

  /// Creates an immutable set of UTF-16 component spans over [source].
  const InternalIriSpans({
    required this.source,
    required this.schemeEnd,
    required this.authorityStart,
    required this.authorityEnd,
    required this.userInfoStart,
    required this.userInfoEnd,
    required this.hostStart,
    required this.hostEnd,
    required this.portStart,
    required this.portEnd,
    required this.pathStart,
    required this.pathEnd,
    required this.queryStart,
    required this.queryEnd,
    required this.fragmentStart,
    required this.fragmentEnd,
  });

  /// Whether a `scheme` component is present.
  bool get hasScheme => schemeEnd >= 0;

  /// Whether a `//` authority delimiter is present.
  bool get hasAuthority => authorityStart >= 0;

  /// Whether a `?` query delimiter is present.
  bool get hasQuery => queryStart >= 0;

  /// Whether a `#` fragment delimiter is present.
  bool get hasFragment => fragmentStart >= 0;

  /// Whether the `host` slice is a bracketed `IP-literal` (`[...]`).
  bool get isIpLiteralHost =>
      hostStart >= 0 &&
      hostStart < hostEnd &&
      source.codeUnitAt(hostStart) == 0x5B;

  /// Whether the `host` slice is an RFC 3986 `IPvFuture` literal (`[v...]`).
  bool get isIpFutureHost =>
      isIpLiteralHost && (source.codeUnitAt(hostStart + 1) | 0x20) == 0x76;

  /// Whether an `IP-literal` `host` slice contains an RFC 6874 `%25` `ZoneID`.
  bool get hasIpZoneId {
    if (!isIpLiteralHost) {
      return false;
    }
    for (var i = hostStart + 1; i < hostEnd - 1; i++) {
      if (source.codeUnitAt(i) == 0x25) {
        return true;
      }
    }
    return false;
  }

  /// Sliced `scheme` string, or `null` when absent.
  String? get scheme => hasScheme ? source.substring(0, schemeEnd) : null;

  /// Sliced `authority` string, or `null` when `//` is absent.
  String? get authority =>
      hasAuthority ? source.substring(authorityStart, authorityEnd) : null;

  /// Sliced `path` string (always non-null).
  String get path => source.substring(pathStart, pathEnd);

  /// Sliced `query` string, or `null` when `?` is absent.
  String? get query => hasQuery ? source.substring(queryStart, queryEnd) : null;

  /// Sliced `fragment` string, or `null` when `#` is absent.
  String? get fragment =>
      hasFragment ? source.substring(fragmentStart, fragmentEnd) : null;
}

/// Computes all component UTF-16 spans for a validated [value] in a single pass.
InternalIriSpans parseInternalSpans(String value, {required bool hasScheme}) {
  final len = value.length;
  var schemeEnd = -1;
  var pos = 0;

  if (hasScheme) {
    schemeEnd = value.indexOf(':');
    pos = schemeEnd + 1;
  }

  var authorityStart = -1;
  var authorityEnd = -1;
  var userInfoStart = -1;
  var userInfoEnd = -1;
  var hostStart = -1;
  var hostEnd = -1;
  var portStart = -1;
  var portEnd = -1;

  if (pos + 1 < len &&
      value.codeUnitAt(pos) == 0x2F &&
      value.codeUnitAt(pos + 1) == 0x2F) {
    authorityStart = pos + 2;
    var scan = authorityStart;
    var atPos = -1;
    while (scan < len) {
      final cu = value.codeUnitAt(scan);
      if (cu == 0x2F || cu == 0x3F || cu == 0x23) {
        break;
      }
      if (cu == 0x40 && atPos < 0) {
        atPos = scan;
      }
      scan++;
    }
    authorityEnd = scan;

    if (atPos >= 0) {
      userInfoStart = authorityStart;
      userInfoEnd = atPos;
      hostStart = atPos + 1;
    } else {
      hostStart = authorityStart;
    }

    if (hostStart < authorityEnd && value.codeUnitAt(hostStart) == 0x5B) {
      var close = hostStart + 1;
      while (close < authorityEnd && value.codeUnitAt(close) != 0x5D) {
        close++;
      }
      hostEnd = close + 1;
    } else {
      var h = hostStart;
      while (h < authorityEnd && value.codeUnitAt(h) != 0x3A) {
        h++;
      }
      hostEnd = h;
    }

    if (hostEnd < authorityEnd && value.codeUnitAt(hostEnd) == 0x3A) {
      portStart = hostEnd + 1;
      portEnd = authorityEnd;
    }

    pos = authorityEnd;
  }

  final pathStart = pos;
  var qPos = -1;
  var fPos = -1;
  while (pos < len) {
    final cu = value.codeUnitAt(pos);
    if (cu == 0x3F && qPos < 0) {
      qPos = pos;
    } else if (cu == 0x23) {
      fPos = pos;
      break;
    }
    pos++;
  }

  final pathEnd = qPos >= 0 ? qPos : (fPos >= 0 ? fPos : len);
  final queryStart = qPos >= 0 ? qPos + 1 : -1;
  final queryEnd = qPos >= 0 ? (fPos >= 0 ? fPos : len) : -1;
  final fragmentStart = fPos >= 0 ? fPos + 1 : -1;
  final fragmentEnd = fPos >= 0 ? len : -1;

  return InternalIriSpans(
    source: value,
    schemeEnd: schemeEnd,
    authorityStart: authorityStart,
    authorityEnd: authorityEnd,
    userInfoStart: userInfoStart,
    userInfoEnd: userInfoEnd,
    hostStart: hostStart,
    hostEnd: hostEnd,
    portStart: portStart,
    portEnd: portEnd,
    pathStart: pathStart,
    pathEnd: pathEnd,
    queryStart: queryStart,
    queryEnd: queryEnd,
    fragmentStart: fragmentStart,
    fragmentEnd: fragmentEnd,
  );
}

int _hierStart(String value, {required bool hasScheme}) =>
    hasScheme ? value.indexOf(':') + 1 : 0;

/// Extracts the `scheme` slice from a validated schemed IRI [value].
String extractScheme(String value) => value.substring(0, value.indexOf(':'));

/// Returns `true` if `//` authority delimiter is present in [value].
bool hasAuthorityComponent(String value, {required bool hasScheme}) {
  final start = _hierStart(value, hasScheme: hasScheme);
  return start + 1 < value.length &&
      value.codeUnitAt(start) == 0x2F &&
      value.codeUnitAt(start + 1) == 0x2F;
}

/// Extracts the `authority` slice (or `null` if `//` is absent).
String? extractAuthority(String value, {required bool hasScheme}) {
  final start = _hierStart(value, hasScheme: hasScheme);
  if (start + 1 >= value.length ||
      value.codeUnitAt(start) != 0x2F ||
      value.codeUnitAt(start + 1) != 0x2F) {
    return null;
  }
  final authStart = start + 2;
  var authEnd = authStart;
  while (authEnd < value.length) {
    final cu = value.codeUnitAt(authEnd);
    if (cu == 0x2F || cu == 0x3F || cu == 0x23) {
      break;
    }
    authEnd++;
  }
  return value.substring(authStart, authEnd);
}

/// Extracts `userInfo` (or `null` if `@` is absent in authority).
String? extractUserInfo(String value, {required bool hasScheme}) {
  final spans = parseInternalSpans(value, hasScheme: hasScheme);
  return spans.userInfoStart >= 0
      ? value.substring(spans.userInfoStart, spans.userInfoEnd)
      : null;
}

/// Extracts `host` (or `null` iff `authority == null`; retains `[` and `]` on
/// `IP-literal`).
String? extractHost(String value, {required bool hasScheme}) {
  final spans = parseInternalSpans(value, hasScheme: hasScheme);
  return spans.hostStart >= 0
      ? value.substring(spans.hostStart, spans.hostEnd)
      : null;
}

/// Extracts raw `port` digits (or `null` if port `:` is absent).
String? extractPort(String value, {required bool hasScheme}) {
  final spans = parseInternalSpans(value, hasScheme: hasScheme);
  return spans.portStart >= 0
      ? value.substring(spans.portStart, spans.portEnd)
      : null;
}

/// Parses non-empty `port` digits in `0..65535` identically across VM, JS, and
/// Wasm, returning `null` if `port` is absent, empty, or `> 65535`.
int? extractPortValue(String value, {required bool hasScheme}) {
  final spans = parseInternalSpans(value, hasScheme: hasScheme);
  return parseSafePortRange(value, spans.portStart, spans.portEnd);
}

/// Accumulates ASCII digits in `value[portStart..portEnd)` up to `65535`.
int? parseSafePortRange(String value, int portStart, int portEnd) {
  if (portStart < 0 || portStart >= portEnd) {
    return null;
  }
  var acc = 0;
  for (var i = portStart; i < portEnd; i++) {
    acc = acc * 10 + (value.codeUnitAt(i) - 0x30);
    if (acc > 65535) {
      return null;
    }
  }
  return acc;
}

/// Extracts the non-null `path` slice.
String extractPath(String value, {required bool hasScheme}) {
  final spans = parseInternalSpans(value, hasScheme: hasScheme);
  return value.substring(spans.pathStart, spans.pathEnd);
}

/// Returns `true` if `?` query delimiter is present in [value].
bool hasQueryComponent(String value) {
  for (var i = 0; i < value.length; i++) {
    final cu = value.codeUnitAt(i);
    if (cu == 0x3F) {
      return true;
    }
    if (cu == 0x23) {
      return false;
    }
  }
  return false;
}

/// Extracts `query` (or `null` when `?` is absent).
String? extractQuery(String value) {
  for (var i = 0; i < value.length; i++) {
    final cu = value.codeUnitAt(i);
    if (cu == 0x3F) {
      var end = i + 1;
      while (end < value.length && value.codeUnitAt(end) != 0x23) {
        end++;
      }
      return value.substring(i + 1, end);
    }
    if (cu == 0x23) {
      return null;
    }
  }
  return null;
}

/// Returns `true` if `#` fragment delimiter is present in [value].
bool hasFragmentComponent(String value) => value.contains('#');

/// Extracts `fragment` (or `null` when `#` is absent).
String? extractFragment(String value) {
  final idx = value.indexOf('#');
  return idx >= 0 ? value.substring(idx + 1) : null;
}
