import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

/// Common exception interface shared by `GraphStoreException`,
/// `SparqlProtocolException`, and `SparqlEngineException` so callers can catch
/// any SPARQL client or local engine failure with `on SparqlException` while
/// preserving per-hierarchy exhaustive switches.
abstract interface class SparqlException implements Exception {
  /// Bounded, credential-redacted, query-stripped endpoint or target label.
  String get redactedTarget;

  /// Human-readable, log-safe failure description.
  String get message;
}

/// Removes any `?query` or `#fragment` suffix from [input] without allocating a
/// `Uri` or importing `package:http`.
String stripUrlQueryAndFragment(String input) {
  for (var i = 0; i < input.length; i++) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x3F || cu == 0x23) {
      return input.substring(0, i);
    }
  }
  return input;
}

/// Scans [text] for case-insensitive `http://` and `https://` URL tokens and
/// removes any `?query` or `#fragment` portion up to the end of that URL token
/// (delimited by whitespace, quotes, angle brackets, or closing `)` / `]`).
String stripQueriesFromEmbeddedHttpUrls(String text) {
  if (!text.contains('?') && !text.contains('#')) {
    return text;
  }
  final buf = StringBuffer();
  final len = text.length;
  var i = 0;
  while (i < len) {
    final schemeLen = _matchHttpSchemeAt(text, i, len);
    if (schemeLen == 0) {
      buf.writeCharCode(text.codeUnitAt(i));
      i++;
      continue;
    }
    // Copy `http://` or `https://` and its authority/path up to `?`, `#`, or
    // token end delimiter.
    final urlEnd = i + schemeLen;
    buf.write(text.substring(i, urlEnd));
    i = urlEnd;
    while (i < len && !_isUrlTokenTerminator(text.codeUnitAt(i))) {
      final cu = text.codeUnitAt(i);
      if (cu == 0x3F || cu == 0x23) {
        // Skip `?query` and `#fragment` until the URL token ends.
        while (i < len && !_isUrlTokenTerminator(text.codeUnitAt(i))) {
          i++;
        }
        break;
      }
      buf.writeCharCode(cu);
      i++;
    }
  }
  return buf.toString();
}

/// Returns `true` when [value] is a non-empty RFC 9110 §5.6.2 `token`
/// (`1*tchar`).
bool isValidRfc9110Token(String value) {
  if (value.isEmpty) {
    return false;
  }
  for (var i = 0; i < value.length; i++) {
    if (!_isRfc9110Tchar(value.codeUnitAt(i))) {
      return false;
    }
  }
  return true;
}

/// Sanitizes an inbound HTTP `Allow` header against RFC 9110 §5.6.1 `#token`
/// list syntax.
///
/// Trims RFC 9110 optional whitespace (`SP` and `HTAB`) around comma-separated
/// method tokens, ignores empty list elements, and joins valid tokens with
/// `', '`. Returns `null` when [rawAllow] is `null`, contains zero tokens, or
/// contains any non-`tchar` / control / CR / LF character.
String? sanitizeInboundAllowHeader(String? rawAllow) {
  if (rawAllow == null) {
    return null;
  }
  final parts = rawAllow.split(',');
  final tokens = <String>[];
  for (final part in parts) {
    final trimmed = _trimRfc9110Ows(part);
    if (trimmed.isEmpty) {
      continue;
    }
    if (!isValidRfc9110Token(trimmed)) {
      return null;
    }
    tokens.add(trimmed);
  }
  if (tokens.isEmpty) {
    return null;
  }
  return tokens.join(', ');
}

/// Sanitizes an inbound HTTP `Location` redirect header by trimming whitespace,
/// stripping `?query` and `#fragment` suffixes on both absolute and relative
/// URLs, and redacting authority credentials.
///
/// Returns `null` when [rawLocation] is `null`, whitespace-only, or empty after
/// stripping `?query` and `#fragment` (for example `'?token=secret'`).
String? formatRedactedLocationHeader(String? rawLocation) {
  if (rawLocation == null) {
    return null;
  }
  final trimmed = rawLocation.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final stripped = stripUrlQueryAndFragment(trimmed);
  return stripped.isEmpty
      ? null
      : formatDiagnosticExcerpt(stripped, maxCodeUnits: 512);
}

/// Sanitizes an inbound HTTP `Retry-After` header for diagnostic exception
/// storage by trimming whitespace, scrubbing embedded `http(s)://` URL queries,
/// and bounding length.
///
/// Returns `null` when [rawRetryAfter] is `null` or whitespace-only.
String? sanitizeInboundRetryAfterField(String? rawRetryAfter) {
  if (rawRetryAfter == null) {
    return null;
  }
  final trimmed = rawRetryAfter.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  return formatDiagnosticExcerpt(
    stripQueriesFromEmbeddedHttpUrls(trimmed),
    maxCodeUnits: 512,
  );
}

String _trimRfc9110Ows(String input) {
  var start = 0;
  var end = input.length;
  while (start < end) {
    final cu = input.codeUnitAt(start);
    if (cu != 0x20 && cu != 0x09) {
      break;
    }
    start++;
  }
  while (end > start) {
    final cu = input.codeUnitAt(end - 1);
    if (cu != 0x20 && cu != 0x09) {
      break;
    }
    end--;
  }
  return input.substring(start, end);
}

bool _isRfc9110Tchar(int cu) {
  if ((cu >= 0x30 && cu <= 0x39) ||
      (cu >= 0x41 && cu <= 0x5A) ||
      (cu >= 0x61 && cu <= 0x7A)) {
    return true;
  }
  return switch (cu) {
    0x21 || // '!'
    0x23 || // '#'
    0x24 || // '$'
    0x25 || // '%'
    0x26 || // '&'
    0x27 || // "'"
    0x2A || // '*'
    0x2B || // '+'
    0x2D || // '-'
    0x2E || // '.'
    0x5E || // '^'
    0x5F || // '_'
    0x60 || // '`'
    0x7C || // '|'
    0x7E => true, // '~'
    _ => false,
  };
}

/// Returns `7` for case-insensitive `'http://'`, `8` for `'https://'`, or `0`.
int _matchHttpSchemeAt(String s, int pos, int len) {
  if (pos + 7 > len) {
    return 0;
  }
  if ((s.codeUnitAt(pos) | 0x20) != 0x68 || // 'h'
      (s.codeUnitAt(pos + 1) | 0x20) != 0x74 || // 't'
      (s.codeUnitAt(pos + 2) | 0x20) != 0x74 || // 't'
      (s.codeUnitAt(pos + 3) | 0x20) != 0x70) {
    // 'p'
    return 0;
  }
  var idx = pos + 4;
  if ((s.codeUnitAt(idx) | 0x20) == 0x73) {
    // 's'
    idx++;
    if (idx + 3 > len) {
      return 0;
    }
  }
  if (s.codeUnitAt(idx) == 0x3A &&
      s.codeUnitAt(idx + 1) == 0x2F &&
      s.codeUnitAt(idx + 2) == 0x2F) {
    return (idx + 3) - pos;
  }
  return 0;
}

bool _isUrlTokenTerminator(int cu) =>
    cu <= 0x20 ||
    cu == 0x22 || // '"'
    cu == 0x27 || // "'"
    cu == 0x29 || // ')'
    cu == 0x3C || // '<'
    cu == 0x3E || // '>'
    cu == 0x5D; // ']'
