import 'char_table.dart';

/// Maximum UTF-16 code units included in a diagnostic excerpt window.
const int _kMaxExcerptUnits = 120;

/// Builds a [FormatException] for a lexical or `String` domain failure on
/// `xsd:[datatypeLocalName]` with `source == null`, exact UTF-16
/// [failureOffset] in [input], and a control/surrogate/Bidi-escaped excerpt.
FormatException buildLexicalFormatException({
  required String datatypeLocalName,
  required String reason,
  required String input,
  required int start,
  required int end,
  required int failureOffset,
}) {
  final excerpt = _formatSafeExcerpt(input, start, end, failureOffset);
  final prefix =
      'Invalid xsd:$datatypeLocalName ($reason at offset $failureOffset)';
  final message = excerpt.isEmpty ? prefix : '$prefix: "$excerpt"';
  return FormatException(message, null, failureOffset);
}

/// Builds a [FormatException] for an out-of-domain non-`String` Dart host value
/// passed to `encode` or `valueKey` on `xsd:[datatypeLocalName]`, setting both
/// `source` and `offset` to `null`.
FormatException buildValueDomainFormatException({
  required String datatypeLocalName,
  required String reason,
}) =>
    FormatException('Invalid value for xsd:$datatypeLocalName: $reason', null);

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

    if (isLowSurrogate(cu) || _shouldEscapeBmp(cu)) {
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

bool _shouldEscapeBmp(int cu) =>
    cu <= 0x1F ||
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
