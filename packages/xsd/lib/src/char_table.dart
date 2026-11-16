import 'dart:typed_data';

/// Bitflag for ASCII digits (`0-9`).
const int kFlagDigit = 0x01;

/// Bitflag for ASCII hexadecimal digits (`0-9`, `A-F`, `a-f`).
const int kFlagHex = 0x02;

/// Bitflag for ASCII letters (`A-Z`, `a-z`).
const int kFlagAlpha = 0x04;

/// Bitflag for ASCII alphanumeric characters (`A-Z`, `a-z`, `0-9`).
const int kFlagAlphaNum = 0x08;

/// Bitflag for XML 1.1 `S` whitespace characters (`#x9`, `#xA`, `#xD`, `#x20`).
const int kFlagXmlWs = 0x10;

/// Bitflag for ASCII XML 1.1 `NameStartChar` (`:`, `A-Z`, `_`, `a-z`).
const int kFlagNameStartAscii = 0x20;

/// Bitflag for ASCII XML 1.1 `NameChar` (`NameStartChar`, `-`, `.`, `0-9`).
const int kFlagNameCharAscii = 0x40;

/// Bitflag for XSD 1.1 `B16` Base64 pad characters (`AEIMQUYcgkosw048`).
const int kFlagBase64B16 = 0x80;

/// Precomputed 128-byte ASCII classification lookup table (`0x00..0x7F`).
final Uint8List asciiFlags = _buildAsciiFlags();

/// Precomputed 128-byte Base64 sextet lookup table (`0..63`, or `0xFF` when
/// not a Base64 alphabet character).
final Uint8List base64Sextets = _buildBase64Sextets();

Uint8List _buildAsciiFlags() {
  final table = Uint8List(128);

  for (var c = 0x30; c <= 0x39; c++) {
    table[c] |= kFlagDigit | kFlagHex | kFlagAlphaNum | kFlagNameCharAscii;
  }
  for (var c = 0x41; c <= 0x5A; c++) {
    table[c] |=
        kFlagAlpha |
        kFlagAlphaNum |
        kFlagNameStartAscii |
        kFlagNameCharAscii |
        (c <= 0x46 ? kFlagHex : 0);
  }
  for (var c = 0x61; c <= 0x7A; c++) {
    table[c] |=
        kFlagAlpha |
        kFlagAlphaNum |
        kFlagNameStartAscii |
        kFlagNameCharAscii |
        (c <= 0x66 ? kFlagHex : 0);
  }

  table[0x3A] |= kFlagNameStartAscii | kFlagNameCharAscii; // :
  table[0x5F] |= kFlagNameStartAscii | kFlagNameCharAscii; // _
  table[0x2D] |= kFlagNameCharAscii; // -
  table[0x2E] |= kFlagNameCharAscii; // .

  table[0x09] |= kFlagXmlWs;
  table[0x0A] |= kFlagXmlWs;
  table[0x0D] |= kFlagXmlWs;
  table[0x20] |= kFlagXmlWs;

  const b16Chars = 'AEIMQUYcgkosw048';
  for (var i = 0; i < b16Chars.length; i++) {
    table[b16Chars.codeUnitAt(i)] |= kFlagBase64B16;
  }

  return table;
}

Uint8List _buildBase64Sextets() {
  final table = Uint8List(128);
  table.fillRange(0, 128, 0xFF);

  for (var i = 0; i < 26; i++) {
    table[0x41 + i] = i; // A-Z -> 0..25
    table[0x61 + i] = 26 + i; // a-z -> 26..51
  }
  for (var i = 0; i < 10; i++) {
    table[0x30 + i] = 52 + i; // 0-9 -> 52..61
  }
  table[0x2B] = 62; // +
  table[0x2F] = 63; // /

  return table;
}

/// Returns `true` if UTF-16 code unit [cu] (`>= 0`) is an ASCII decimal digit
/// (`0-9`).
@pragma('vm:prefer-inline')
@pragma('dart2js:tryInline')
bool isAsciiDigit(int cu) => (cu ^ 0x30) <= 9;

/// Returns `true` if [cu] is an ASCII letter (`A-Z` or `a-z`).
@pragma('vm:prefer-inline')
bool isAsciiAlpha(int cu) => cu < 128 && (asciiFlags[cu] & kFlagAlpha) != 0;

/// Returns `true` if [cu] is an ASCII letter or digit (`A-Z`, `a-z`, `0-9`).
@pragma('vm:prefer-inline')
bool isAsciiAlphaNum(int cu) =>
    cu < 128 && (asciiFlags[cu] & kFlagAlphaNum) != 0;

/// Decodes an ASCII hex digit [cu] to `0..15`, or `-1` if invalid.
@pragma('vm:prefer-inline')
int decodeHexNibble(int cu) {
  if (cu >= 0x30 && cu <= 0x39) {
    return cu - 0x30;
  }
  if (cu >= 0x41 && cu <= 0x46) {
    return cu - 0x41 + 10;
  }
  if (cu >= 0x61 && cu <= 0x66) {
    return cu - 0x61 + 10;
  }
  return -1;
}

/// Returns the uppercase ASCII hex code unit (`'0'..'9'`, `'A'..'F'`) for
/// 4-bit [nibble] (`0..15`).
@pragma('vm:prefer-inline')
int upperHexCodeUnit(int nibble) =>
    nibble < 10 ? (0x30 + nibble) : (0x41 + nibble - 10);

/// Returns `true` if [cu] is an XSD 1.1 `B16` Base64 character
/// (`[AEIMQUYcgkosw048]`, whose low 2 bits are zero).
@pragma('vm:prefer-inline')
bool isBase64B16(int cu) => cu < 128 && (asciiFlags[cu] & kFlagBase64B16) != 0;

/// Returns `true` if [cu] is an XSD 1.1 `B04` Base64 character (`[AQgw]`,
/// whose low 4 bits are zero).
@pragma('vm:prefer-inline')
bool isBase64B04(int cu) =>
    cu == 0x41 || cu == 0x51 || cu == 0x67 || cu == 0x77;

/// Returns `true` if [cu] is a UTF-16 high surrogate (`0xD800..0xDBFF`).
@pragma('vm:prefer-inline')
bool isHighSurrogate(int cu) => cu >= 0xD800 && cu <= 0xDBFF;

/// Returns `true` if [cu] is a UTF-16 low surrogate (`0xDC00..0xDFFF`).
@pragma('vm:prefer-inline')
bool isLowSurrogate(int cu) => cu >= 0xDC00 && cu <= 0xDFFF;

/// Combines UTF-16 [high] and [low] surrogates into a Unicode scalar value.
@pragma('vm:prefer-inline')
int combineSurrogates(int high, int low) =>
    0x10000 + ((high - 0xD800) * 0x400) + (low - 0xDC00);

/// Returns `true` if BMP non-surrogate code unit [cu] satisfies XML 1.1 Second
/// Edition `[2] Char` (`#x1..#xD7FF` or `#xE000..#xFFFD`).
@pragma('vm:prefer-inline')
bool isBmpXml11Char(int cu) =>
    (cu >= 0x0001 && cu <= 0xD7FF) || (cu >= 0xE000 && cu <= 0xFFFD);

/// Returns `true` if Unicode scalar value [cp] satisfies XML 1.1 Second Edition
/// `[4] NameStartChar`.
@pragma('vm:prefer-inline')
bool isXmlNameStartChar(int cp) {
  if (cp < 0x80) {
    return (asciiFlags[cp] & kFlagNameStartAscii) != 0;
  }
  return (cp >= 0x00C0 && cp <= 0x00D6) ||
      (cp >= 0x00D8 && cp <= 0x00F6) ||
      (cp >= 0x00F8 && cp <= 0x02FF) ||
      (cp >= 0x0370 && cp <= 0x037D) ||
      (cp >= 0x037F && cp <= 0x1FFF) ||
      (cp >= 0x200C && cp <= 0x200D) ||
      (cp >= 0x2070 && cp <= 0x218F) ||
      (cp >= 0x2C00 && cp <= 0x2FEF) ||
      (cp >= 0x3001 && cp <= 0xD7FF) ||
      (cp >= 0xF900 && cp <= 0xFDCF) ||
      (cp >= 0xFDF0 && cp <= 0xFFFD) ||
      (cp >= 0x10000 && cp <= 0xEFFFF);
}

/// Returns `true` if Unicode scalar value [cp] satisfies XML 1.1 Second Edition
/// `[4a] NameChar`.
@pragma('vm:prefer-inline')
bool isXmlNameChar(int cp) {
  if (cp < 0x80) {
    return (asciiFlags[cp] & kFlagNameCharAscii) != 0;
  }
  return cp == 0x00B7 ||
      (cp >= 0x0300 && cp <= 0x036F) ||
      (cp >= 0x203F && cp <= 0x2040) ||
      isXmlNameStartChar(cp);
}

/// Returns `true` if [cu] is one of the 12 Unicode `Bidi_Control` code points
/// (`U+061C`, `U+200E..U+200F`, `U+202A..U+202E`, `U+2066..U+2069`).
@pragma('vm:prefer-inline')
bool isBidiControl(int cu) =>
    cu == 0x061C ||
    cu == 0x200E ||
    cu == 0x200F ||
    (cu >= 0x202A && cu <= 0x202E) ||
    (cu >= 0x2066 && cu <= 0x2069);
