import 'ascii_table.dart';

/// Error code for an empty input slice when a scheme is required.
const int kErrEmptyInput = 0;

/// Error code when no `scheme ":"` prefix is present.
const int kErrMissingScheme = 1;

/// Error code for an invalid character inside `scheme`.
const int kErrInvalidScheme = 2;

/// Error code for an invalid character inside `iuserinfo`.
const int kErrInvalidUserInfo = 3;

/// Error code for an invalid character inside `ihost`.
const int kErrInvalidHost = 4;

/// Error code for a malformed `[IP-literal]` host.
const int kErrInvalidIpLiteral = 5;

/// Error code for a non-digit character inside `port`.
const int kErrInvalidPort = 6;

/// Error code for a truncated or non-hex `%HH` sequence.
const int kErrInvalidPercentEncoding = 7;

/// Error code for an unescaped `:` in the first segment of `ipath-noscheme`.
const int kErrColonInRelativePath = 8;

/// Error code for an invalid character in path, query, or fragment.
const int kErrInvalidCharacter = 9;

/// Error code for an unpaired UTF-16 high or low surrogate.
const int kErrUnpairedSurrogate = 10;

/// Maximum UTF-16 code units included in a diagnostic excerpt window.
const int _kMaxExcerptUnits = 120;

/// Builds a [FormatException] with `source == null` and exact UTF-16
/// [failureOffset] in [input], embedding a redacted and control/Bidi-escaped
/// excerpt inside `message`.
FormatException buildIriFormatException(
  String input,
  int start,
  int end,
  int packedStatus,
) {
  final errorCode = packedStatus % 16;
  final failureOffset = packedStatus ~/ 16;
  final reason = _describeErrorCode(errorCode);
  final excerpt = _formatSafeExcerpt(input, start, end, failureOffset);
  final message = excerpt.isEmpty
      ? '$reason (at offset $failureOffset)'
      : '$reason (at offset $failureOffset): "$excerpt"';
  return FormatException(message, null, failureOffset);
}

String _describeErrorCode(int errorCode) => switch (errorCode) {
  kErrEmptyInput => 'Empty IRI input; expected a scheme',
  kErrMissingScheme => 'Missing IRI scheme',
  kErrInvalidScheme => 'Invalid character in IRI scheme',
  kErrInvalidUserInfo => 'Invalid character in IRI userinfo',
  kErrInvalidHost => 'Invalid character in IRI host',
  kErrInvalidIpLiteral => 'Malformed IP-literal in IRI authority',
  kErrInvalidPort => 'Invalid character in IRI port; expected ASCII digits',
  kErrInvalidPercentEncoding =>
    'Invalid percent-encoding; expected "%" followed by two hex digits',
  kErrColonInRelativePath =>
    'Unescaped ":" in first segment of scheme-less relative IRI path',
  kErrUnpairedSurrogate => 'Unpaired UTF-16 surrogate in IRI',
  _ => 'Invalid character in IRI',
};

String _formatSafeExcerpt(String input, int start, int end, int failureOffset) {
  if (start >= end) {
    return '';
  }

  // Locate candidate `//...@` userinfo span within [start, end) so credentials
  // are never emitted in diagnostic messages.
  final userInfoBounds = _findCandidateUserInfoBounds(input, start, end);
  final userInfoStart = userInfoBounds.$1;
  final userInfoEnd = userInfoBounds.$2;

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

  // Avoid splitting a valid surrogate pair cleanly at window edges.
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
    if (userInfoStart >= 0 && i >= userInfoStart && i < userInfoEnd) {
      buf.write('***');
      i = userInfoEnd;
      continue;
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

(int, int) _findCandidateUserInfoBounds(String input, int start, int end) {
  var scan = start;
  // Optional candidate scheme prefix up to ':' before '/', '?', '#'.
  while (scan < end) {
    final c = input.codeUnitAt(scan);
    if (c == 0x3A) {
      // ':'
      scan++;
      break;
    }
    if (c == 0x2F || c == 0x3F || c == 0x23) {
      scan = start;
      break;
    }
    scan++;
  }
  if (scan == end) {
    scan = start;
  }

  if (scan + 1 >= end ||
      input.codeUnitAt(scan) != 0x2F ||
      input.codeUnitAt(scan + 1) != 0x2F) {
    return (-1, -1);
  }

  final authStart = scan + 2;
  var authEnd = authStart;
  var lastAt = -1;
  while (authEnd < end) {
    final c = input.codeUnitAt(authEnd);
    if (c == 0x2F || c == 0x3F || c == 0x23) {
      break;
    }
    if (c == 0x40) {
      lastAt = authEnd;
    }
    authEnd++;
  }

  if (lastAt <= authStart) {
    return (-1, -1);
  }
  return (authStart, lastAt);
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
