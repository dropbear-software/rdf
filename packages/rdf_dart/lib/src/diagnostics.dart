/// Maximum UTF-16 code units included in a diagnostic excerpt window.
const int _kMaxExcerptUnits = 120;

/// Maximum UTF-16 code units scanned on each side of an excerpt window when
/// redacting `//userinfo@` authority credentials (`32,768` matches the default
/// `maxDecodedIriLength`).
const int _kMaxUserInfoRedactionRadius = 32768;

/// Returns `true` when [cu] is a UTF-16 high surrogate (`0xD800..0xDBFF`).
bool isHighSurrogate(int cu) => cu >= 0xD800 && cu <= 0xDBFF;

/// Returns `true` when [cu] is a UTF-16 low surrogate (`0xDC00..0xDFFF`).
bool isLowSurrogate(int cu) => cu >= 0xDC00 && cu <= 0xDFFF;

/// Combines a UTF-16 [high] and [low] surrogate pair into a supplementary
/// Unicode scalar value (`0x10000..0x10FFFF`).
int combineSurrogates(int high, int low) =>
    0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);

/// Returns `true` when [cp] is one of the 12 Unicode `Bidi_Control` characters
/// (`U+061C`, `U+200E..U+200F`, `U+202A..U+202E`, `U+2066..U+2069`).
bool isBidiControl(int cp) =>
    cp == 0x061C ||
    (cp >= 0x200E && cp <= 0x200F) ||
    (cp >= 0x202A && cp <= 0x202E) ||
    (cp >= 0x2066 && cp <= 0x2069);

/// Scans `input[start..end)` in a single allocation-free `O(L)` pass to verify
/// that all UTF-16 code units form valid Unicode scalar values.
///
/// Returns `-1` when `input[start..end)` contains only valid scalar values
/// (including `U+0000` and noncharacters `U+FFFE..U+FFFF`), or the UTF-16 index
/// in [input] of the first unpaired high (`0xD800..0xDBFF`) or low
/// (`0xDC00..0xDFFF`) surrogate.
int findUnpairedSurrogateOffset(String input, [int start = 0, int? end]) {
  final actualEnd = RangeError.checkValidRange(start, end, input.length);
  var i = start;
  while (i < actualEnd) {
    final cu = input.codeUnitAt(i);
    if (cu >= 0xD800 && cu <= 0xDFFF) {
      if (cu <= 0xDBFF && i + 1 < actualEnd) {
        final next = input.codeUnitAt(i + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          i += 2;
          continue;
        }
      }
      return i;
    }
    i++;
  }
  return -1;
}

/// Builds a [FormatException] with `source == null` and optional UTF-16
/// [failureOffset], embedding a `<= 120`-unit excerpt from `input[start..end)`
/// with ASCII/C1 controls, unpaired surrogates, noncharacters, and all 12
/// Unicode `Bidi_Control` code points escaped via Dart `\uXXXX` / `\u{XXXXXX}`.
FormatException buildFormatException(
  String message,
  String input,
  int start,
  int end, [
  int? failureOffset,
]) {
  final center = failureOffset ?? start;
  final excerpt = _formatSafeExcerpt(
    input,
    start,
    end,
    center,
    redactAuthorityUserInfo: false,
  );
  final offsetSuffix = failureOffset != null
      ? ' (at offset $failureOffset)'
      : '';
  final fullMessage = excerpt.isEmpty
      ? '$message$offsetSuffix'
      : '$message$offsetSuffix: "$excerpt"';
  return FormatException(fullMessage, null, failureOffset);
}

/// Builds a multi-line codec [FormatException] with `source == null`, 1-based
/// [line] and UTF-16 [column] coordinates, and global [documentOffset],
/// embedding a `<= 120`-unit single-line excerpt from `input[lineStart..lineEnd)`
/// with authority `//userinfo@` credentials within `±32,768` UTF-16 code units
/// of the excerpt window masked as `//***@` and controls/`Bidi_Control`
/// characters escaped.
FormatException buildLineFormatException(
  String message,
  String input,
  int lineStart,
  int lineEnd, {
  required int line,
  required int column,
  required int documentOffset,
  int? localFailureOffset,
}) {
  final center = localFailureOffset ?? (lineStart + column - 1);
  final excerpt = _formatSafeExcerpt(
    input,
    lineStart,
    lineEnd,
    center,
    redactAuthorityUserInfo: true,
  );
  final coords = '(line $line, column $column, offset $documentOffset)';
  final fullMessage = excerpt.isEmpty
      ? '$message $coords'
      : '$message $coords: "$excerpt"';
  return FormatException(fullMessage, null, documentOffset);
}

/// Formats [input] as a bounded log-safe diagnostic excerpt over an input
/// window of at most [maxCodeUnits] UTF-16 code units (prior to `\uXXXX`
/// escaping and `'...'` truncation), escaping ASCII/C1 controls, unpaired
/// surrogates, noncharacters, and Unicode `Bidi_Control` characters, and
/// masking both literal `//userinfo@` (`//***@`) and percent-encoded
/// `%2F%2Fuserinfo%40` (`%2F%2F***%40`) authority credentials.
String formatDiagnosticExcerpt(
  String input, {
  int maxCodeUnits = _kMaxExcerptUnits,
}) => _formatSafeExcerpt(
  input,
  0,
  input.length,
  0,
  redactAuthorityUserInfo: true,
  escapeQuotesAndBackslashes: false,
  maxCodeUnits: maxCodeUnits,
);

String _formatSafeExcerpt(
  String input,
  int start,
  int end,
  int failureOffset, {
  required bool redactAuthorityUserInfo,
  bool escapeQuotesAndBackslashes = true,
  int maxCodeUnits = _kMaxExcerptUnits,
}) {
  if (start >= end || maxCodeUnits <= 0) {
    return '';
  }

  final halfWindow = maxCodeUnits ~/ 2;
  final rightHalf = maxCodeUnits - halfWindow;
  final center = failureOffset.clamp(start, end);
  var winStart = center - halfWindow;
  var winEnd = center + rightHalf;
  if (winStart < start) {
    winEnd = (winEnd + (start - winStart)).clamp(start, end);
    winStart = start;
  }
  if (winEnd > end) {
    winStart = (winStart - (winEnd - end)).clamp(start, end);
    winEnd = end;
  }

  // Avoid splitting a valid UTF-16 surrogate pair at excerpt window boundaries.
  if (winStart > start &&
      isLowSurrogate(input.codeUnitAt(winStart)) &&
      isHighSurrogate(input.codeUnitAt(winStart - 1))) {
    winStart--;
  }
  if (winEnd < end &&
      winEnd > winStart &&
      isHighSurrogate(input.codeUnitAt(winEnd - 1)) &&
      isLowSurrogate(input.codeUnitAt(winEnd))) {
    winEnd++;
  }

  final redactStart = (winStart - _kMaxUserInfoRedactionRadius) > start
      ? (winStart - _kMaxUserInfoRedactionRadius)
      : start;
  final redactEnd = (winEnd + _kMaxUserInfoRedactionRadius) < end
      ? (winEnd + _kMaxUserInfoRedactionRadius)
      : end;
  final userInfoSpans = redactAuthorityUserInfo
      ? _findCandidateUserInfoSpans(input, redactStart, redactEnd)
      : const <(int, int)>[];

  final buf = StringBuffer();
  if (winStart > start) {
    buf.write('...');
  }

  var spanIdx = 0;
  var i = winStart;
  while (i < winEnd) {
    while (spanIdx < userInfoSpans.length && userInfoSpans[spanIdx].$2 <= i) {
      spanIdx++;
    }
    if (spanIdx < userInfoSpans.length) {
      final span = userInfoSpans[spanIdx];
      if (i >= span.$1 && i < span.$2) {
        buf.write('***');
        i = span.$2 < winEnd ? span.$2 : winEnd;
        continue;
      }
    }

    final cu = input.codeUnitAt(i);
    if (isHighSurrogate(cu)) {
      if (i + 1 < winEnd && isLowSurrogate(input.codeUnitAt(i + 1))) {
        final cp = combineSurrogates(cu, input.codeUnitAt(i + 1));
        if (_shouldEscapeSupplementary(cp)) {
          buf.write('\\u{${cp.toRadixString(16).toUpperCase()}}');
        } else {
          buf.writeCharCode(cu);
          buf.writeCharCode(input.codeUnitAt(i + 1));
        }
        i += 2;
        continue;
      }
      _writeBmpEscape(buf, cu);
      i++;
      continue;
    }

    if (isLowSurrogate(cu) ||
        _shouldEscapeExcerptBmp(
          cu,
          escapeQuotesAndBackslashes: escapeQuotesAndBackslashes,
        )) {
      _writeBmpEscape(buf, cu);
    } else {
      buf.writeCharCode(cu);
    }
    i++;
  }

  if (winEnd < end) {
    buf.write('...');
  }
  return buf.toString();
}

List<(int, int)> _findCandidateUserInfoSpans(String input, int start, int end) {
  List<(int, int)>? spans;
  var i = start;
  while (i + 1 < end) {
    if (input.codeUnitAt(i) == 0x2F && input.codeUnitAt(i + 1) == 0x2F) {
      final authStart = i + 2;
      var scan = authStart;
      var lastAt = -1;
      var firstPctSlashSlash = -1;
      while (scan < end) {
        final c = input.codeUnitAt(scan);
        // Authority ends at ASCII control/whitespace, '/', '?', '#', closing '>',
        // or quotes '"' / "'".
        if (c <= 0x20 ||
            c == 0x2F ||
            c == 0x3F ||
            c == 0x23 ||
            c == 0x3E ||
            c == 0x22 ||
            c == 0x27) {
          break;
        }
        if (c == 0x40) {
          lastAt = scan;
        } else if (firstPctSlashSlash < 0 &&
            _isPct2F(input, scan, end) &&
            _isPct2F(input, scan + 3, end)) {
          firstPctSlashSlash = scan;
        }
        scan++;
      }
      if (lastAt > authStart) {
        (spans ??= <(int, int)>[]).add((authStart, lastAt));
        i = lastAt + 1;
        continue;
      }
      if (firstPctSlashSlash >= authStart) {
        i = firstPctSlashSlash;
        continue;
      }
      i = scan > authStart ? scan : authStart;
      continue;
    }

    if (_isPct2F(input, i, end) && _isPct2F(input, i + 3, end)) {
      final pctAuthStart = i + 6;
      var scan = pctAuthStart;
      var lastPctAt = -1;
      while (scan < end) {
        final c = input.codeUnitAt(scan);
        if (c <= 0x20 ||
            c == 0x26 ||
            c == 0x2B ||
            c == 0x2F ||
            c == 0x3F ||
            c == 0x23 ||
            c == 0x3E ||
            c == 0x22 ||
            c == 0x27) {
          break;
        }
        if (c == 0x25) {
          if (_isPctAuthorityDelimiter(input, scan, end)) {
            break;
          }
          if (_isPct40(input, scan, end)) {
            lastPctAt = scan;
            scan += 3;
            continue;
          }
        }
        scan++;
      }
      if (lastPctAt > pctAuthStart) {
        (spans ??= <(int, int)>[]).add((pctAuthStart, lastPctAt));
        i = lastPctAt + 3;
        continue;
      }
      i = scan > pctAuthStart ? scan : pctAuthStart;
      continue;
    }

    i++;
  }
  return spans ?? const <(int, int)>[];
}

@pragma('vm:prefer-inline')
bool _isPct2F(String input, int pos, int end) =>
    pos + 2 < end &&
    input.codeUnitAt(pos) == 0x25 &&
    input.codeUnitAt(pos + 1) == 0x32 &&
    (input.codeUnitAt(pos + 2) | 0x20) == 0x66;

@pragma('vm:prefer-inline')
bool _isPctAuthorityDelimiter(String input, int pos, int end) {
  if (pos + 2 >= end || input.codeUnitAt(pos) != 0x25) {
    return false;
  }
  final c1 = input.codeUnitAt(pos + 1);
  final c2 = input.codeUnitAt(pos + 2);
  switch (c1) {
    case 0x30:
      // %09 (\t), %0A (\n), %0D (\r)
      final lower2 = c2 | 0x20;
      return c2 == 0x39 || lower2 == 0x61 || lower2 == 0x64;
    case 0x32:
      // %20 (' '), %22 ('"'), %23 ('#'), %27 ("'"), %2F ('/')
      return c2 == 0x30 ||
          c2 == 0x32 ||
          c2 == 0x33 ||
          c2 == 0x37 ||
          (c2 | 0x20) == 0x66;
    case 0x33:
      // %3C ('<'), %3E ('>'), %3F ('?')
      final lower2 = c2 | 0x20;
      return lower2 == 0x63 || lower2 == 0x65 || lower2 == 0x66;
    default:
      return false;
  }
}

@pragma('vm:prefer-inline')
bool _isPct40(String input, int pos, int end) =>
    pos + 2 < end &&
    input.codeUnitAt(pos) == 0x25 &&
    input.codeUnitAt(pos + 1) == 0x34 &&
    input.codeUnitAt(pos + 2) == 0x30;

bool _shouldEscapeExcerptBmp(
  int cu, {
  required bool escapeQuotesAndBackslashes,
}) =>
    cu <= 0x1F ||
    (escapeQuotesAndBackslashes && (cu == 0x22 || cu == 0x5C)) ||
    (cu >= 0x7F && cu <= 0x9F) ||
    isBidiControl(cu) ||
    (cu >= 0xFDD0 && cu <= 0xFDEF) ||
    cu >= 0xFFF0;

bool _shouldEscapeSupplementary(int cp) =>
    (cp & 0xFFFE) == 0xFFFE || (cp >= 0xE0000 && cp <= 0xE0FFF);

void _writeBmpEscape(StringBuffer buf, int cu) {
  final hex = cu.toRadixString(16).toUpperCase().padLeft(4, '0');
  buf.write('\\u$hex');
}

void _writeNTriplesUchar8(StringBuffer buf, int cp) {
  final hex = cp.toRadixString(16).toUpperCase().padLeft(8, '0');
  buf.write('\\U$hex');
}

/// Appends [iriValue] to [buf] as a diagnostic W3C N-Triples 1.2 `<IRIREF>`,
/// escaping forbidden IRI characters, ASCII/C1 controls, noncharacters, and
/// Unicode `Bidi_Control` code points strictly via `UCHAR` (`\uXXXX` /
/// `\UXXXXXXXX`).
void writeNTriplesIri(StringBuffer buf, String iriValue) {
  buf.writeCharCode(0x3C); // '<'
  final len = iriValue.length;
  var i = 0;
  while (i < len) {
    final cu = iriValue.codeUnitAt(i);
    if (isHighSurrogate(cu)) {
      if (i + 1 < len && isLowSurrogate(iriValue.codeUnitAt(i + 1))) {
        final cp = combineSurrogates(cu, iriValue.codeUnitAt(i + 1));
        if (_shouldEscapeSupplementary(cp)) {
          _writeNTriplesUchar8(buf, cp);
        } else {
          buf.writeCharCode(cu);
          buf.writeCharCode(iriValue.codeUnitAt(i + 1));
        }
        i += 2;
        continue;
      }
      _writeBmpEscape(buf, cu);
      i++;
      continue;
    }

    if (isLowSurrogate(cu) || _shouldEscapeIriBmp(cu)) {
      _writeBmpEscape(buf, cu);
    } else {
      buf.writeCharCode(cu);
    }
    i++;
  }
  buf.writeCharCode(0x3E); // '>'
}

/// Formats [iriValue] as a diagnostic W3C N-Triples 1.2 `<IRIREF>`.
String formatNTriplesIri(String iriValue) {
  final buf = StringBuffer();
  writeNTriplesIri(buf, iriValue);
  return buf.toString();
}

bool _shouldEscapeIriBmp(int cu) =>
    cu <= 0x20 ||
    cu == 0x22 || // '"'
    cu == 0x3C || // '<'
    cu == 0x3E || // '>'
    cu == 0x5C || // '\'
    cu == 0x5E || // '^'
    cu == 0x60 || // '`'
    cu == 0x7B || // '{'
    cu == 0x7C || // '|'
    cu == 0x7D || // '}'
    (cu >= 0x7F && cu <= 0x9F) ||
    isBidiControl(cu) ||
    (cu >= 0xFDD0 && cu <= 0xFDEF) ||
    cu >= 0xFFF0;

/// Appends [lexicalForm] to [buf] as a double-quoted W3C N-Triples 1.2
/// `STRING_LITERAL_QUOTE`, using `ECHAR` escapes (`\b`, `\t`, `\n`, `\f`, `\r`,
/// `\"`, `\\`) and `UCHAR` escapes (`\uXXXX` / `\UXXXXXXXX`) for remaining
/// ASCII/C1 controls, noncharacters, unpaired surrogates, and `Bidi_Control`
/// characters.
void writeNTriplesString(StringBuffer buf, String lexicalForm) {
  buf.writeCharCode(0x22); // '"'
  final len = lexicalForm.length;
  var i = 0;
  while (i < len) {
    final cu = lexicalForm.codeUnitAt(i);
    switch (cu) {
      case 0x08:
        buf.write(r'\b');
      case 0x09:
        buf.write(r'\t');
      case 0x0A:
        buf.write(r'\n');
      case 0x0C:
        buf.write(r'\f');
      case 0x0D:
        buf.write(r'\r');
      case 0x22:
        buf.write(r'\"');
      case 0x5C:
        buf.write(r'\\');
      default:
        if (isHighSurrogate(cu)) {
          if (i + 1 < len && isLowSurrogate(lexicalForm.codeUnitAt(i + 1))) {
            final cp = combineSurrogates(cu, lexicalForm.codeUnitAt(i + 1));
            if (_shouldEscapeSupplementary(cp)) {
              _writeNTriplesUchar8(buf, cp);
            } else {
              buf.writeCharCode(cu);
              buf.writeCharCode(lexicalForm.codeUnitAt(i + 1));
            }
            i += 2;
            continue;
          }
          _writeBmpEscape(buf, cu);
        } else if (isLowSurrogate(cu) || _shouldEscapeStringBmp(cu)) {
          _writeBmpEscape(buf, cu);
        } else {
          buf.writeCharCode(cu);
        }
    }
    i++;
  }
  buf.writeCharCode(0x22); // '"'
}

/// Formats [lexicalForm] as a double-quoted W3C N-Triples 1.2 string literal.
String formatNTriplesString(String lexicalForm) {
  final buf = StringBuffer();
  writeNTriplesString(buf, lexicalForm);
  return buf.toString();
}

bool _shouldEscapeStringBmp(int cu) =>
    cu <= 0x1F ||
    (cu >= 0x7F && cu <= 0x9F) ||
    isBidiControl(cu) ||
    (cu >= 0xFDD0 && cu <= 0xFDEF) ||
    cu >= 0xFFF0;
