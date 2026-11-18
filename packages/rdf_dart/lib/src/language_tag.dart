import 'diagnostics.dart';

/// Initial text direction for W3C RDF 1.2 directional language-tagged strings
/// (`rdf:dirLangString`, Concepts §3.4).
enum BaseDirection {
  /// Left-to-right initial text direction (`'ltr'`).
  ltr('ltr'),

  /// Right-to-left initial text direction (`'rtl'`).
  rtl('rtl');

  /// Canonical lowercase textual representation (`'ltr'` or `'rtl'`).
  final String value;

  const BaseDirection(this.value);

  /// Parses `input[start..end)` as strictly lowercase `'ltr'` or `'rtl'`.
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  /// Throws [FormatException] if `input[start..end)` is not `'ltr'` or `'rtl'`.
  static BaseDirection parse(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    final parsed = _tryParseSlice(input, start, actualEnd);
    if (parsed != null) {
      return parsed;
    }
    throw buildFormatException(
      'Invalid RDF 1.2 base direction; expected lowercase "ltr" or "rtl"',
      input,
      start,
      actualEnd,
      start,
    );
  }

  /// Parses `input[start..end)` as lowercase `'ltr'` or `'rtl'`, or returns
  /// `null` without allocating or throwing when invalid.
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  static BaseDirection? tryParse(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    return _tryParseSlice(input, start, actualEnd);
  }

  static BaseDirection? _tryParseSlice(String input, int start, int end) {
    if (end - start != 3) {
      return null;
    }
    final c0 = input.codeUnitAt(start);
    final c1 = input.codeUnitAt(start + 1);
    final c2 = input.codeUnitAt(start + 2);
    if (c0 == 0x6C && c1 == 0x74 && c2 == 0x72) {
      // 'ltr'
      return BaseDirection.ltr;
    }
    if (c0 == 0x72 && c1 == 0x74 && c2 == 0x6C) {
      // 'rtl'
      return BaseDirection.rtl;
    }
    return null;
  }

  @override
  String toString() => value;
}

/// All 26 closed RFC 5646 §2.1 `grandfathered` tags (`17` irregular + `9`
/// regular), stored in lowercase ASCII for full-slice case-insensitive lookup.
const List<String> _kGrandfatheredTags = <String>[
  // 17 irregular tags:
  'en-gb-oed',
  'i-ami',
  'i-bnn',
  'i-default',
  'i-enochian',
  'i-hak',
  'i-klingon',
  'i-lux',
  'i-mingo',
  'i-navajo',
  'i-pwn',
  'i-tao',
  'i-tay',
  'i-tsu',
  'sgn-be-fr',
  'sgn-be-nl',
  'sgn-ch-de',
  // 9 regular tags:
  'art-lojban',
  'cel-gaulish',
  'no-bok',
  'no-nyn',
  'zh-guoyu',
  'zh-hakka',
  'zh-min',
  'zh-min-nan',
  'zh-xiang',
];

/// Well-formed BCP 47 language tag (RFC 5646 §2.1 & §2.2.9) implementing
/// normative W3C RDF 1.2 Concepts §3.4 ASCII case-insensitive equality,
/// hashing, and ordering.
///
/// Note on JavaScript runtimes (`dart2js` / V8): slicing small substrings out
/// of multi-megabyte source buffers via non-zero `start`/`end` in [parse] or
/// [tryParse] can retain a V8 `SlicedString` reference to the parent buffer if
/// stored in long-lived graph collections; pass detached strings or intern
/// parsed tags when retaining beyond the source buffer's lifetime.
final class LanguageTag implements Comparable<LanguageTag> {
  /// Validated BCP 47 tag preserving the caller's original subtag casing (for
  /// example, `'en-GB'`).
  final String value;

  @override
  final int hashCode;

  LanguageTag._(this.value) : hashCode = _computeLowerHash(value);

  /// Validates `input[start..end)` against RFC 5646 §2.1 & §2.2.9 ABNF
  /// well-formedness (`Language-Tag = langtag / privateuse / grandfathered`).
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  /// Throws [FormatException] with exact UTF-16 `offset` if `input[start..end)`
  /// is not a well-formed BCP 47 language tag.
  static LanguageTag parse(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    final failOffset = _validateLanguageTagSlice(input, start, actualEnd);
    if (failOffset >= 0) {
      throw buildFormatException(
        'Invalid BCP 47 language tag (RFC 5646 §2.2.9)',
        input,
        start,
        actualEnd,
        failOffset,
      );
    }
    final slice = (start == 0 && actualEnd == input.length)
        ? input
        : input.substring(start, actualEnd);
    return LanguageTag._(slice);
  }

  /// Validates `input[start..end)` against RFC 5646 §2.1 & §2.2.9 ABNF
  /// well-formedness, returning `null` without throwing or allocating substrings
  /// when invalid.
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  static LanguageTag? tryParse(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    if (_validateLanguageTagSlice(input, start, actualEnd) >= 0) {
      return null;
    }
    final slice = (start == 0 && actualEnd == input.length)
        ? input
        : input.substring(start, actualEnd);
    return LanguageTag._(slice);
  }

  /// Returns the canonical all-lowercase ASCII form (for example, `'en-gb'`)
  /// required by W3C Canonical N-Triples / N-Quads and RDF-C 1.0, returning
  /// [value] unchanged when already lowercase.
  String toLowerCase() {
    final len = value.length;
    for (var i = 0; i < len; i++) {
      final cu = value.codeUnitAt(i);
      if (cu >= 0x41 && cu <= 0x5A) {
        return value.toLowerCase();
      }
    }
    return value;
  }

  @override
  int compareTo(LanguageTag other) {
    if (identical(this, other)) {
      return 0;
    }
    final a = value;
    final b = other.value;
    final minLen = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < minLen; i++) {
      final ca = _toAsciiLower(a.codeUnitAt(i));
      final cb = _toAsciiLower(b.codeUnitAt(i));
      if (ca != cb) {
        return ca - cb;
      }
    }
    return a.length - b.length;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! LanguageTag) {
      return false;
    }
    final a = value;
    final b = other.value;
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (_toAsciiLower(a.codeUnitAt(i)) != _toAsciiLower(b.codeUnitAt(i))) {
        return false;
      }
    }
    return true;
  }

  @override
  String toString() => value;
}

/// Package-internal zero-allocation validator checking `input[start..end)`
/// against RFC 5646 §2.1 & §2.2.9 ABNF well-formedness.
///
/// Returns `-1` when valid, or the UTF-16 failure index in [input] when
/// invalid.
int validateLanguageTagSlice(String input, int start, int end) =>
    _validateLanguageTagSlice(input, start, end);

/// Package-internal constructor creating a [LanguageTag] directly from a
/// pre-validated, JS-detached tag string [detachedValue].
LanguageTag createValidatedLanguageTag(String detachedValue) =>
    LanguageTag._(detachedValue);

int _toAsciiLower(int cu) => (cu >= 0x41 && cu <= 0x5A) ? (cu | 0x20) : cu;

bool _isAsciiAlpha(int cu) =>
    (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A);

bool _isAsciiDigit(int cu) => cu >= 0x30 && cu <= 0x39;

bool _isAsciiAlphaNum(int cu) => _isAsciiAlpha(cu) || _isAsciiDigit(cu);

int _computeLowerHash(String s) {
  var h = 0x1505;
  for (var i = 0; i < s.length; i++) {
    h = ((h * 33) ^ _toAsciiLower(s.codeUnitAt(i))) & 0x1fffffff;
  }
  return h;
}

bool _matchesFullSliceGrandfathered(String input, int start, int end) {
  final len = end - start;
  if (len < 5 || len > 11) {
    return false;
  }
  final firstLower = _toAsciiLower(input.codeUnitAt(start));
  for (var idx = 0; idx < _kGrandfatheredTags.length; idx++) {
    final candidate = _kGrandfatheredTags[idx];
    if (candidate.length == len && candidate.codeUnitAt(0) == firstLower) {
      var match = true;
      for (var k = 1; k < len; k++) {
        if (_toAsciiLower(input.codeUnitAt(start + k)) !=
            candidate.codeUnitAt(k)) {
          match = false;
          break;
        }
      }
      if (match) {
        return true;
      }
    }
  }
  return false;
}

/// Validates `input[start..end)` against RFC 5646 §2.1 ABNF (`langtag /
/// privateuse / grandfathered`). Returns `-1` when valid, or the exact UTF-16
/// failure index in `input` when invalid.
int _validateLanguageTagSlice(String input, int start, int end) {
  if (start >= end) {
    return start;
  }

  // 1. Check 26 closed `grandfathered` tags against the entire `[start, end)`
  // slice first so tags like `no-bok-NO` still fall through to `langtag`.
  if (_matchesFullSliceGrandfathered(input, start, end)) {
    return -1;
  }

  // Scan the first subtag up to '-' or `end`.
  final firstEnd = _scanSubtagEnd(input, start, end);
  if (firstEnd < 0) {
    return ~firstEnd;
  }
  final firstLen = firstEnd - start;

  // 2. Top-level `privateuse = "x" 1*("-" (1*8alphanum))`.
  if (firstLen == 1 && _toAsciiLower(input.codeUnitAt(start)) == 0x78) {
    if (firstEnd == end) {
      return end; // Bare 'x' without '-subtag' is invalid.
    }
    return _validatePrivateUseTail(input, firstEnd + 1, end);
  }

  // 3. `langtag`:
  // Primary `language`: `2*3ALPHA ["-" extlang] / 4ALPHA / 5*8ALPHA`.
  if (firstLen < 2 || firstLen > 8) {
    return start;
  }
  final firstAlphaFail = _checkAllAlpha(input, start, firstEnd);
  if (firstAlphaFail >= 0) {
    return firstAlphaFail;
  }
  if (firstEnd == end) {
    return -1;
  }

  var subStart = firstEnd + 1;
  var subEnd = _scanSubtagEnd(input, subStart, end);
  if (subEnd < 0) {
    return ~subEnd;
  }

  // Optional `extlang = 3ALPHA *2("-" 3ALPHA)` (only after 2..3 letter primary
  // language subtag).
  if (firstLen <= 3) {
    var extCount = 0;
    while (extCount < 3 &&
        (subEnd - subStart) == 3 &&
        _checkAllAlpha(input, subStart, subEnd) < 0) {
      extCount++;
      if (subEnd == end) {
        return -1;
      }
      subStart = subEnd + 1;
      subEnd = _scanSubtagEnd(input, subStart, end);
      if (subEnd < 0) {
        return ~subEnd;
      }
    }
  }

  // Optional `script = 4ALPHA`.
  if ((subEnd - subStart) == 4 && _checkAllAlpha(input, subStart, subEnd) < 0) {
    if (subEnd == end) {
      return -1;
    }
    subStart = subEnd + 1;
    subEnd = _scanSubtagEnd(input, subStart, end);
    if (subEnd < 0) {
      return ~subEnd;
    }
  }

  // Optional `region = 2ALPHA / 3DIGIT`.
  final regionCandidateLen = subEnd - subStart;
  if ((regionCandidateLen == 2 &&
          _checkAllAlpha(input, subStart, subEnd) < 0) ||
      (regionCandidateLen == 3 &&
          _checkAllDigit(input, subStart, subEnd) < 0)) {
    if (subEnd == end) {
      return -1;
    }
    subStart = subEnd + 1;
    subEnd = _scanSubtagEnd(input, subStart, end);
    if (subEnd < 0) {
      return ~subEnd;
    }
  }

  // Zero or more `variant = 5*8alphanum / (DIGIT 3alphanum)`.
  while (_isVariantSubtag(input, subStart, subEnd)) {
    if (subEnd == end) {
      return -1;
    }
    subStart = subEnd + 1;
    subEnd = _scanSubtagEnd(input, subStart, end);
    if (subEnd < 0) {
      return ~subEnd;
    }
  }

  // Zero or more `extension = singleton 1*("-" (2*8alphanum))` where
  // `singleton` is any single ASCII alphanum except 'x'/'X'.
  while ((subEnd - subStart) == 1 &&
      _toAsciiLower(input.codeUnitAt(subStart)) != 0x78) {
    // At least one 2..8 alphanum subtag must follow the singleton.
    if (subEnd == end) {
      return subEnd;
    }
    subStart = subEnd + 1;
    subEnd = _scanSubtagEnd(input, subStart, end);
    if (subEnd < 0) {
      return ~subEnd;
    }
    final firstExtLen = subEnd - subStart;
    if (firstExtLen < 2 || firstExtLen > 8) {
      return subStart;
    }
    if (subEnd == end) {
      return -1;
    }
    subStart = subEnd + 1;
    subEnd = _scanSubtagEnd(input, subStart, end);
    if (subEnd < 0) {
      return ~subEnd;
    }
    // Additional 2..8 alphanum subtags belonging to this extension.
    while ((subEnd - subStart) >= 2 && (subEnd - subStart) <= 8) {
      if (subEnd == end) {
        return -1;
      }
      subStart = subEnd + 1;
      subEnd = _scanSubtagEnd(input, subStart, end);
      if (subEnd < 0) {
        return ~subEnd;
      }
    }
  }

  // Optional trailing `privateuse = "x" 1*("-" (1*8alphanum))`.
  if ((subEnd - subStart) == 1 &&
      _toAsciiLower(input.codeUnitAt(subStart)) == 0x78) {
    if (subEnd == end) {
      return subEnd;
    }
    return _validatePrivateUseTail(input, subEnd + 1, end);
  }

  return subStart;
}

/// Scans one non-empty ASCII `alphanum` subtag starting at [subStart] (`< end`)
/// up to the next `'-'` (`0x2D`) or [end].
///
/// Returns the subtag end index (`subStart < result <= end`) when valid and if
/// stopped at `'-'`, guarantees at least one character remains after `'-'` (a
/// trailing `'-'` at `end - 1` fails at `end - 1`). On failure, returns the
/// bitwise complement `~failureOffset` (`< 0`).
int _scanSubtagEnd(String input, int subStart, int end) {
  var i = subStart;
  while (i < end) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x2D) {
      if (i == subStart) {
        return ~i; // Empty subtag ('--' or leading '-')
      }
      if (i + 1 == end) {
        return ~i; // Trailing '-'
      }
      return i;
    }
    if (!_isAsciiAlphaNum(cu)) {
      return ~i;
    }
    i++;
  }
  return end;
}

int _validatePrivateUseTail(String input, int start, int end) {
  var subStart = start;
  while (true) {
    final subEnd = _scanSubtagEnd(input, subStart, end);
    if (subEnd < 0) {
      return ~subEnd;
    }
    final len = subEnd - subStart;
    if (len < 1 || len > 8) {
      return subStart + 8;
    }
    if (subEnd == end) {
      return -1;
    }
    subStart = subEnd + 1;
  }
}

int _checkAllAlpha(String input, int start, int end) {
  for (var i = start; i < end; i++) {
    if (!_isAsciiAlpha(input.codeUnitAt(i))) {
      return i;
    }
  }
  return -1;
}

int _checkAllDigit(String input, int start, int end) {
  for (var i = start; i < end; i++) {
    if (!_isAsciiDigit(input.codeUnitAt(i))) {
      return i;
    }
  }
  return -1;
}

bool _isVariantSubtag(String input, int start, int end) {
  final len = end - start;
  if (len >= 5 && len <= 8) {
    return true; // `_scanSubtagEnd` already verified ASCII alphanum.
  }
  if (len == 4 && _isAsciiDigit(input.codeUnitAt(start))) {
    return true;
  }
  return false;
}
