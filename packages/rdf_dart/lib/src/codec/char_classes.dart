import '../diagnostics.dart';

/// Returns `0..15` when [cu] is an ASCII hexadecimal digit (`0-9`, `A-F`,
/// `a-f`), or `-1` otherwise.
int hexDigitValue(int cu) {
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

/// Returns `true` when [cu] is W3C N-Triples / N-Quads intra-line horizontal
/// whitespace (`U+0020` space or `U+0009` tab).
bool isHorizontalWhitespace(int cu) => cu == 0x20 || cu == 0x09;

/// Returns `true` when [cu] is W3C Turtle / TriG `WS` (`U+0020` space,
/// `U+0009` tab, `U+000D` carriage return, or `U+000A` line feed).
bool isTurtleWhitespace(int cu) =>
    cu == 0x20 || cu == 0x09 || cu == 0x0D || cu == 0x0A;

/// Returns [cu] when [cu] is one of the 20 W3C `PN_LOCAL_ESC` reserved
/// punctuation characters (`_~.-!$&'()*+,;=/?#@%`), or `-1` otherwise.
int decodePnLocalEscCodeUnit(int cu) => switch (cu) {
  0x5F || // _
  0x7E || // ~
  0x2E || // .
  0x2D || // -
  0x21 || // !
  0x24 || // $
  0x26 || // &
  0x27 || // '
  0x28 || // (
  0x29 || // )
  0x2A || // *
  0x2B || // +
  0x2C || // ,
  0x3B || // ;
  0x3D || // =
  0x2F || // /
  0x3F || // ?
  0x23 || // #
  0x40 || // @
  0x25 => cu, // %
  _ => -1,
};

/// Returns `true` when Unicode scalar value [cp] matches the W3C RDF 1.2
/// `PN_CHARS_BASE` production (`ntriples.bnf` / `turtle.bnf`).
bool isPnCharsBase(int cp) =>
    (cp >= 0x41 && cp <= 0x5A) ||
    (cp >= 0x61 && cp <= 0x7A) ||
    (cp >= 0x00C0 && cp <= 0x00D6) ||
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

/// Returns `true` when Unicode scalar value [cp] matches W3C `PN_CHARS_U`
/// (`PN_CHARS_BASE | '_';` note `':'` is excluded in `BLANK_NODE_LABEL`).
bool isPnCharsU(int cp) => cp == 0x5F || isPnCharsBase(cp);

/// Returns `true` when Unicode scalar value [cp] matches W3C `PN_CHARS`.
bool isPnChars(int cp) =>
    isPnCharsU(cp) ||
    cp == 0x2D ||
    (cp >= 0x30 && cp <= 0x39) ||
    cp == 0x00B7 ||
    (cp >= 0x0300 && cp <= 0x036F) ||
    (cp >= 0x203F && cp <= 0x2040);

/// Returns `true` when [cu] is forbidden as an unescaped UTF-16 code unit
/// inside W3C `<IRIREF>` (`0x00..0x20` or one of `` <>"{}|^`\ ``).
bool isDisallowedIriRefCodeUnit(int cu) =>
    cu <= 0x20 ||
    cu == 0x22 || // '"'
    cu == 0x3C || // '<'
    cu == 0x3E || // '>'
    cu == 0x5C || // '\'
    cu == 0x5E || // '^'
    cu == 0x60 || // '`'
    cu == 0x7B || // '{'
    cu == 0x7C || // '|'
    cu == 0x7D; // '}'

/// Returns `true` when BMP code unit [cu] is one of the 30 code points that
/// W3C Canonical N-Triples / N-Quads (§3) requires escaping as `\uXXXX` inside
/// `STRING_LITERAL_QUOTE` (`0x00..0x07`, `0x0B`, `0x0E..0x1F`, `0x7F`,
/// `0xFFFE`, `0xFFFF`).
bool needsCanonicalStringUcharEscape(int cu) =>
    cu <= 0x07 ||
    cu == 0x0B ||
    (cu >= 0x0E && cu <= 0x1F) ||
    cu == 0x7F ||
    cu == 0xFFFE ||
    cu == 0xFFFF;

/// Returns `true` when unprefixed [label] (without leading `_:`) satisfies the
/// W3C `BLANK_NODE_LABEL` suffix grammar
/// `(PN_CHARS_U | [0-9]) ((PN_CHARS | '.')* PN_CHARS)?` with valid UTF-16
/// scalar values.
bool isValidBlankNodeLabel(String label) {
  final len = label.length;
  if (len == 0 || label.codeUnitAt(len - 1) == 0x2E) {
    return false;
  }

  var i = 0;
  final firstCu = label.codeUnitAt(0);
  int firstCp;
  if (isHighSurrogate(firstCu)) {
    if (len < 2) {
      return false;
    }
    final low = label.codeUnitAt(1);
    if (!isLowSurrogate(low)) {
      return false;
    }
    firstCp = combineSurrogates(firstCu, low);
    i = 2;
  } else if (isLowSurrogate(firstCu)) {
    return false;
  } else {
    firstCp = firstCu;
    i = 1;
  }

  if (!isPnCharsU(firstCp) && !(firstCp >= 0x30 && firstCp <= 0x39)) {
    return false;
  }

  while (i < len) {
    final cu = label.codeUnitAt(i);
    int cp;
    if (isHighSurrogate(cu)) {
      if (i + 1 >= len) {
        return false;
      }
      final low = label.codeUnitAt(i + 1);
      if (!isLowSurrogate(low)) {
        return false;
      }
      cp = combineSurrogates(cu, low);
      i += 2;
    } else if (isLowSurrogate(cu)) {
      return false;
    } else {
      cp = cu;
      i += 1;
    }

    if (cp != 0x2E && !isPnChars(cp)) {
      return false;
    }
  }
  return true;
}
