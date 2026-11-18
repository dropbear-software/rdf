/// Maximum UTF-16 code units included in a diagnostic excerpt window.
const int _kMaxExcerptUnits = 120;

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

/// Scans [input] in a single allocation-free `O(L)` pass to verify that all
/// UTF-16 code units form valid Unicode scalar values.
///
/// Returns `-1` when [input] contains only valid scalar values (including
/// `U+0000` and noncharacters `U+FFFE..U+FFFF`), or the UTF-16 index of the
/// first unpaired high (`0xD800..0xDBFF`) or low (`0xDC00..0xDFFF`) surrogate.
int findUnpairedSurrogateOffset(String input) {
  final len = input.length;
  var i = 0;
  while (i < len) {
    final cu = input.codeUnitAt(i);
    if (cu >= 0xD800 && cu <= 0xDFFF) {
      if (cu <= 0xDBFF && i + 1 < len) {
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
  final excerpt = _formatSafeExcerpt(input, start, end, center);
  final offsetSuffix = failureOffset != null
      ? ' (at offset $failureOffset)'
      : '';
  final fullMessage = excerpt.isEmpty
      ? '$message$offsetSuffix'
      : '$message$offsetSuffix: "$excerpt"';
  return FormatException(fullMessage, null, failureOffset);
}

String _formatSafeExcerpt(String input, int start, int end, int failureOffset) {
  if (start >= end) {
    return '';
  }

  const halfWindow = _kMaxExcerptUnits ~/ 2;
  final center = failureOffset.clamp(start, end);
  var winStart = center - halfWindow;
  var winEnd = center + halfWindow;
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

  final buf = StringBuffer();
  if (winStart > start) {
    buf.write('...');
  }

  var i = winStart;
  while (i < winEnd) {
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

    if (isLowSurrogate(cu) || _shouldEscapeExcerptBmp(cu)) {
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

bool _shouldEscapeExcerptBmp(int cu) =>
    cu <= 0x1F ||
    cu == 0x22 ||
    cu == 0x5C ||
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
