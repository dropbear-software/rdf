import 'dart:typed_data';

/// Bitflag for ASCII `ALPHA` (`A-Z`, `a-z`).
const int kFlagAlpha = 0x01;

/// Bitflag for ASCII `DIGIT` (`0-9`).
const int kFlagDigit = 0x02;

/// Bitflag for ASCII `HEXDIG` (`0-9`, `A-F`, `a-f`).
const int kFlagHex = 0x04;

/// Bitflag for `scheme` continuation characters (`ALPHA / DIGIT / "+" / "-" / "."`).
const int kFlagSchemeCont = 0x08;

/// Bitflag for ASCII `unreserved` (`ALPHA / DIGIT / "-" / "." / "_" / "~"`).
const int kFlagUnreserved = 0x10;

/// Bitflag for `sub-delims` (`! $ & ' ( ) * + , ; =`).
const int kFlagSubDelim = 0x20;

/// Bitflag for ASCII `isegment-nz-nc` characters excluding `%`
/// (`unreserved / sub-delims / "@"`).
const int kFlagPcharNoColon = 0x40;

/// Bitflag for ASCII `ipchar` characters excluding `%`
/// (`unreserved / sub-delims / ":" / "@"`).
const int kFlagPchar = 0x80;

/// Combined mask for ASCII `reg-name` characters excluding `%`
/// (`unreserved / sub-delims`).
const int kMaskRegNameAscii = kFlagUnreserved | kFlagSubDelim;

/// Precomputed 128-byte ASCII classification lookup table (`0x00..0x7F`).
final Uint8List asciiFlags = _buildAsciiFlags();

Uint8List _buildAsciiFlags() {
  final table = Uint8List(128);

  for (var c = 0x41; c <= 0x5A; c++) {
    table[c] |= kFlagAlpha | kFlagSchemeCont | kFlagUnreserved;
    if (c <= 0x46) {
      table[c] |= kFlagHex;
    }
  }
  for (var c = 0x61; c <= 0x7A; c++) {
    table[c] |= kFlagAlpha | kFlagSchemeCont | kFlagUnreserved;
    if (c <= 0x66) {
      table[c] |= kFlagHex;
    }
  }
  for (var c = 0x30; c <= 0x39; c++) {
    table[c] |= kFlagDigit | kFlagHex | kFlagSchemeCont | kFlagUnreserved;
  }

  // Scheme continuation extras: + - .
  table[0x2B] |= kFlagSchemeCont; // +
  table[0x2D] |= kFlagSchemeCont | kFlagUnreserved; // -
  table[0x2E] |= kFlagSchemeCont | kFlagUnreserved; // .

  // Remaining unreserved: _ ~
  table[0x5F] |= kFlagUnreserved; // _
  table[0x7E] |= kFlagUnreserved; // ~

  // sub-delims: ! $ & ' ( ) * + , ; =
  const subDelims = <int>[
    0x21, // !
    0x24, // $
    0x26, // &
    0x27, // '
    0x28, // (
    0x29, // )
    0x2A, // *
    0x2B, // +
    0x2C, // ,
    0x3B, // ;
    0x3D, // =
  ];
  for (final c in subDelims) {
    table[c] |= kFlagSubDelim;
  }

  for (var c = 0; c < 128; c++) {
    if ((table[c] & kMaskRegNameAscii) != 0) {
      table[c] |= kFlagPcharNoColon | kFlagPchar;
    }
  }
  table[0x40] |= kFlagPcharNoColon | kFlagPchar; // @
  table[0x3A] |= kFlagPchar; // :

  return table;
}

/// Returns `true` if BMP code unit [cu] (`>= 0xA0`, non-surrogate) matches
/// RFC 3987 `ucschar`.
@pragma('vm:prefer-inline')
bool isBmpUcschar(int cu) =>
    (cu >= 0x00A0 && cu <= 0xD7FF) ||
    (cu >= 0xF900 && cu <= 0xFDCF) ||
    (cu >= 0xFDF0 && cu <= 0xFFEF);

/// Returns `true` if BMP code unit [cu] matches RFC 3987 `iprivate`
/// (`%xE000-F8FF`).
@pragma('vm:prefer-inline')
bool isBmpIprivate(int cu) => cu >= 0xE000 && cu <= 0xF8FF;

/// Returns `true` if supplementary code point [cp] (`0x10000..0x10FFFF`)
/// matches W3C RDF 1.2 Appendix G `ucschar`.
@pragma('vm:prefer-inline')
bool isSupplementaryUcschar(int cp) =>
    ((cp <= 0xDFFFD) || (cp >= 0xE1000 && cp <= 0xEFFFD)) &&
    (cp & 0xFFFE) != 0xFFFE;

/// Returns `true` if supplementary code point [cp] (`0x10000..0x10FFFF`)
/// matches RFC 3987 `iprivate` (`%xF0000-FFFFD / %x100000-10FFFD`).
@pragma('vm:prefer-inline')
bool isSupplementaryIprivate(int cp) =>
    cp >= 0xF0000 && cp <= 0x10FFFD && (cp & 0xFFFE) != 0xFFFE;

/// Returns `true` if [cu] is one of the 12 Unicode `Bidi_Control` characters
/// (`U+061C`, `U+200E..U+200F`, `U+202A..U+202E`, `U+2066..U+2069`).
@pragma('vm:prefer-inline')
bool isBidiControl(int cu) =>
    cu == 0x061C ||
    cu == 0x200E ||
    cu == 0x200F ||
    (cu >= 0x202A && cu <= 0x202E) ||
    (cu >= 0x2066 && cu <= 0x2069);

/// Returns `true` if [cu] is a UTF-16 high surrogate (`0xD800..0xDBFF`).
@pragma('vm:prefer-inline')
bool isHighSurrogate(int cu) => cu >= 0xD800 && cu <= 0xDBFF;

/// Returns `true` if [cu] is a UTF-16 low surrogate (`0xDC00..0xDFFF`).
@pragma('vm:prefer-inline')
bool isLowSurrogate(int cu) => cu >= 0xDC00 && cu <= 0xDFFF;

/// Combines a UTF-16 [high] surrogate and [low] surrogate into a scalar value.
@pragma('vm:prefer-inline')
int combineSurrogates(int high, int low) =>
    0x10000 + ((high - 0xD800) * 0x400) + (low - 0xDC00);
