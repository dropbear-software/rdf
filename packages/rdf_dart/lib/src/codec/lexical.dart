import 'package:xsd/xsd.dart';

import '../diagnostics.dart';
import '../language_tag.dart';
import '../model.dart';
import '../vocab/iris.dart';
import '../vocab/rdf_vocab.dart';
import 'char_classes.dart';

const bool _kIsJsNumbers = identical(1, 1.0);
const int _kJsDetachBufferThreshold = 4096;

/// Maximum entries retained in [CodecTermPool]'s predicate/datatype/graph-name
/// [IriTerm] map before resetting to bound auxiliary parser memory to `O(1)`.
const int kMaxInternedIris = 512;

/// Maximum entries retained in [CodecTermPool]'s case-preserving [LanguageTag]
/// map before resetting to bound auxiliary parser memory to `O(1)`.
const int kMaxInternedLanguageTags = 256;

/// Source-line coordinate context passed to stateless terminal scanners so
/// every lexical error reports exact 1-based `(line, column, documentOffset)`
/// and `//***@` authority-redacted excerpts.
final class LineDiagnosticContext {
  /// Buffer containing the current line slice `[lineStart..lineEnd)`.
  final String input;

  /// Inclusive start index of the current line inside [input].
  final int lineStart;

  /// Exclusive end index (prior to `\r` or `\n`) of the current line in [input].
  final int lineEnd;

  /// 1-based line number in the source document or stream.
  final int line;

  /// 0-based UTF-16 offset of [lineStart] from the beginning of the document or
  /// stream.
  final int lineStartDocumentOffset;

  /// Creates a [LineDiagnosticContext] for a single line slice.
  const LineDiagnosticContext({
    required this.input,
    required this.lineStart,
    required this.lineEnd,
    required this.line,
    required this.lineStartDocumentOffset,
  });

  /// Throws a [FormatException] formatted by [buildLineFormatException] at
  /// [localOffset] within `input[lineStart..lineEnd)`.
  Never fail(int localOffset, String reason) {
    final clamped = localOffset.clamp(lineStart, lineEnd);
    final rel = clamped - lineStart;
    throw buildLineFormatException(
      reason,
      input,
      lineStart,
      lineEnd,
      line: line,
      column: rel + 1,
      documentOffset: lineStartDocumentOffset + rel,
      localFailureOffset: clamped,
    );
  }
}

/// Role-scoped per-decode intern pool for repeated predicate, datatype, and
/// graph-name [IriTerm]s and [LanguageTag]s.
final class CodecTermPool {
  final Map<String, IriTerm> _iris = <String, IriTerm>{};
  final Map<String, LanguageTag> _languageTags = <String, LanguageTag>{};

  /// Creates an empty per-session [CodecTermPool].
  CodecTermPool();

  /// Number of currently cached [IriTerm] entries (exposed for unit testing).
  int get iriCount => _iris.length;

  /// Number of currently cached [LanguageTag] entries (exposed for unit
  /// testing).
  int get languageTagCount => _languageTags.length;

  /// Looks up a previously validated [IriTerm] for [key], or returns `null`.
  IriTerm? lookupIri(String key) => _iris[key];

  /// Stores [term] under [detachedKey], clearing the map first if
  /// [kMaxInternedIris] has been reached.
  IriTerm storeIri(String detachedKey, IriTerm term) {
    if (_iris.length >= kMaxInternedIris) {
      _iris.clear();
    }
    _iris[detachedKey] = term;
    return term;
  }

  /// Returns a cached or newly constructed [LanguageTag] for the pre-validated
  /// `input[start..end)` slice, detaching on JavaScript when needed.
  LanguageTag internValidatedLanguageTag(String input, int start, int end) {
    final detached = detachSlice(input, start, end);
    final cached = _languageTags[detached];
    if (cached != null) {
      return cached;
    }
    if (_languageTags.length >= kMaxInternedLanguageTags) {
      _languageTags.clear();
    }
    final created = createValidatedLanguageTag(detached);
    _languageTags[detached] = created;
    return created;
  }
}

/// Extracts `input[start..end)` while preventing V8 `SlicedString` retention of
/// multi-megabyte parent buffers on JavaScript runtimes (`dart2js`).
String detachSlice(String input, int start, int end) {
  if (start == end) {
    return '';
  }
  if (start == 0 && end == input.length) {
    return input;
  }
  if (_kIsJsNumbers && input.length > _kJsDetachBufferThreshold) {
    return String.fromCharCodes(input.codeUnits, start, end);
  }
  return input.substring(start, end);
}

/// Advances [pos] past any `U+0020` (space) or `U+0009` (tab) code units up to
/// [lineEnd].
int skipHorizontalWhitespace(String input, int pos, int lineEnd) {
  var i = pos;
  while (i < lineEnd && isHorizontalWhitespace(input.codeUnitAt(i))) {
    i++;
  }
  return i;
}

/// Maps the character following `\` in a W3C `ECHAR` escape (`\t`, `\b`, `\n`,
/// `\r`, `\f`, `\\`, `\"`, `\'`) to its decoded UTF-16 code unit, or returns
/// `-1` if [escapedCu] is not a valid `ECHAR` designator.
int decodeEcharCodeUnit(int escapedCu) => switch (escapedCu) {
  0x74 => 0x09, // \t
  0x62 => 0x08, // \b
  0x6E => 0x0A, // \n
  0x72 => 0x0D, // \r
  0x66 => 0x0C, // \f
  0x5C => 0x5C, // \\
  0x22 => 0x22, // \"
  0x27 => 0x27, // \'
  _ => -1,
};

/// Decodes a `\uXXXX` or `\UXXXXXXXX` `UCHAR` escape starting at [backslashPos]
/// (`input[backslashPos] == '\\'`), rejecting non-hex digits, UTF-16 surrogates
/// (`0xD800..0xDFFF`), and values above `0x10FFFF` immediately at the escape
/// site.
({int codePoint, int nextPos}) readUcharCodePoint(
  String input,
  int backslashPos,
  int limitEnd,
  LineDiagnosticContext ctx,
) {
  final designator = input.codeUnitAt(backslashPos + 1);
  final digits = designator == 0x75 ? 4 : 8;
  final nextPos = backslashPos + 2 + digits;
  if (nextPos > limitEnd) {
    ctx.fail(
      backslashPos,
      digits == 4
          ? r'Truncated \uXXXX Unicode escape sequence'
          : r'Truncated \UXXXXXXXX Unicode escape sequence',
    );
  }

  var cp = 0;
  for (var i = backslashPos + 2; i < nextPos; i++) {
    final hv = hexDigitValue(input.codeUnitAt(i));
    if (hv < 0) {
      ctx.fail(i, 'Invalid hexadecimal digit in Unicode escape sequence');
    }
    cp = (cp * 16) + hv;
  }

  if (cp >= 0xD800 && cp <= 0xDFFF) {
    ctx.fail(
      backslashPos,
      'UTF-16 surrogate code point is not permitted in Unicode escape sequence',
    );
  }
  if (cp > 0x10FFFF) {
    ctx.fail(
      backslashPos,
      'Unicode escape sequence exceeds maximum scalar value U+10FFFF',
    );
  }

  return (codePoint: cp, nextPos: nextPos);
}

/// Scans a raw `<IRIREF>` starting at [pos] (`input[pos] == '<'`), unescaping
/// any `\uXXXX` / `\UXXXXXXXX` sequences while rejecting raw disallowed
/// `<IRIREF>` code units and `ECHAR` escapes.
///
/// When no `\` escape occurs inside `<...>`, `unescaped` is `null` and callers
/// read `input[iriStart..iriEnd)` directly without allocating an intermediate
/// buffer. Reusable by Milestone 2 `Turtle` and `TriG` prior to `@base`
/// resolution.
({int iriStart, int iriEnd, String? unescaped, int nextPos}) scanIriRefRaw(
  String input,
  int pos,
  int lineEnd,
  LineDiagnosticContext ctx,
) {
  if (pos >= lineEnd || input.codeUnitAt(pos) != 0x3C) {
    ctx.fail(pos, 'Expected "<" to start <IRIREF>');
  }

  final iriStart = pos + 1;
  StringBuffer? buf;
  var cur = iriStart;

  while (cur < lineEnd) {
    final cu = input.codeUnitAt(cur);
    if (cu == 0x3E) {
      // '>'
      return (
        iriStart: iriStart,
        iriEnd: cur,
        unescaped: buf?.toString(),
        nextPos: cur + 1,
      );
    }
    if (cu == 0x5C) {
      // '\'
      if (buf == null) {
        buf = StringBuffer();
        if (cur > iriStart) {
          buf.write(input.substring(iriStart, cur));
        }
      }
      if (cur + 1 >= lineEnd) {
        ctx.fail(cur, 'Truncated escape sequence inside <IRIREF>');
      }
      final nextCu = input.codeUnitAt(cur + 1);
      if (nextCu != 0x75 && nextCu != 0x55) {
        if (decodeEcharCodeUnit(nextCu) >= 0) {
          ctx.fail(
            cur,
            'Character escape \\${String.fromCharCode(nextCu)} is not '
            r'permitted inside <IRIREF>; only \uXXXX and \UXXXXXXXX are allowed',
          );
        }
        ctx.fail(
          cur,
          r'Invalid escape sequence inside <IRIREF>; expected \uXXXX or \UXXXXXXXX',
        );
      }
      final uchar = readUcharCodePoint(input, cur, lineEnd, ctx);
      buf.writeCharCode(uchar.codePoint);
      cur = uchar.nextPos;
      continue;
    }
    if (isDisallowedIriRefCodeUnit(cu)) {
      ctx.fail(cur, 'Disallowed character inside <IRIREF>');
    }
    if (buf != null) {
      buf.writeCharCode(cu);
    }
    cur++;
  }

  ctx.fail(pos, 'Unclosed <IRIREF>; expected closing ">" before end of line');
}

/// Scans `<IRIREF>` starting at [pos] and validates it as a schemed RFC 3987
/// [IriTerm], interning in [pool] when [intern] is `true` (predicate, datatype,
/// and graph-name slots).
({IriTerm term, int nextPos}) scanIriTerm(
  String input,
  int pos,
  int lineEnd,
  CodecTermPool pool,
  LineDiagnosticContext ctx, {
  required bool intern,
}) {
  final raw = scanIriRefRaw(input, pos, lineEnd, ctx);
  final unescaped = raw.unescaped;

  if (unescaped == null) {
    final builtin = _matchBuiltinIriSlice(input, raw.iriStart, raw.iriEnd);
    if (builtin != null) {
      return (term: builtin, nextPos: raw.nextPos);
    }
    final detached = detachSlice(input, raw.iriStart, raw.iriEnd);
    if (intern) {
      final cached = pool.lookupIri(detached);
      if (cached != null) {
        return (term: cached, nextPos: raw.nextPos);
      }
    }
    final IriTerm parsed;
    try {
      parsed = IriTerm.parse(detached);
    } on FormatException catch (e) {
      final localErr = raw.iriStart + (e.offset ?? 0);
      ctx.fail(localErr, _extractCoreReason(e.message));
    }
    if (intern) {
      pool.storeIri(detached, parsed);
    }
    return (term: parsed, nextPos: raw.nextPos);
  }

  final builtin = _matchBuiltinIriSlice(unescaped, 0, unescaped.length);
  if (builtin != null) {
    return (term: builtin, nextPos: raw.nextPos);
  }
  if (intern) {
    final cached = pool.lookupIri(unescaped);
    if (cached != null) {
      return (term: cached, nextPos: raw.nextPos);
    }
  }
  final IriTerm parsed;
  try {
    parsed = IriTerm.parse(unescaped);
  } on FormatException catch (e) {
    final localErr = _mapUnescapedIriOffsetToSource(
      input,
      raw.iriStart,
      raw.iriEnd,
      e.offset ?? 0,
    );
    ctx.fail(localErr, _extractCoreReason(e.message));
  }
  if (intern) {
    pool.storeIri(unescaped, parsed);
  }
  return (term: parsed, nextPos: raw.nextPos);
}

/// Scans a W3C `BLANK_NODE_LABEL` (`_:` followed by
/// `(PN_CHARS_U | [0-9]) ((PN_CHARS | '.')* PN_CHARS)?`) at [pos], trimming any
/// trailing `.` characters back to the last `PN_CHARS` and returning the
/// detached label *without* the leading `_:` prefix.
({String label, int nextPos}) scanBlankNodeLabel(
  String input,
  int pos,
  int lineEnd,
  LineDiagnosticContext ctx,
) {
  if (pos + 1 >= lineEnd ||
      input.codeUnitAt(pos) != 0x5F ||
      input.codeUnitAt(pos + 1) != 0x3A) {
    ctx.fail(pos, 'Expected "_:" to start blank node label');
  }

  final labelStart = pos + 2;
  if (labelStart >= lineEnd) {
    ctx.fail(pos, 'Empty blank node label after "_:"');
  }

  final first = _readScalarAt(input, labelStart, lineEnd);
  final firstCp = first.codePoint;
  if (!isPnCharsU(firstCp) && !(firstCp >= 0x30 && firstCp <= 0x39)) {
    if (firstCp == 0x3A) {
      ctx.fail(labelStart, '":" is not permitted in blank node labels');
    }
    ctx.fail(labelStart, 'Invalid start character in blank node label');
  }

  final minEnd = labelStart + first.unitCount;
  var cur = minEnd;
  while (cur < lineEnd) {
    final next = _readScalarAt(input, cur, lineEnd);
    final cp = next.codePoint;
    if (cp == 0x2E || isPnChars(cp)) {
      cur += next.unitCount;
    } else {
      break;
    }
  }

  while (cur > minEnd && input.codeUnitAt(cur - 1) == 0x2E) {
    cur--;
  }

  return (label: detachSlice(input, labelStart, cur), nextPos: cur);
}

/// Scans a single-line W3C `STRING_LITERAL_QUOTE` (`"..."`) starting at [pos],
/// decoding all 8 input `ECHAR` escapes and `\uXXXX` / `\UXXXXXXXX` `UCHAR`
/// escapes while rejecting surrogate `UCHAR`s at each escape site.
({String value, int nextPos}) scanDoubleQuotedString(
  String input,
  int pos,
  int lineEnd,
  LineDiagnosticContext ctx,
) {
  if (pos >= lineEnd || input.codeUnitAt(pos) != 0x22) {
    ctx.fail(pos, 'Expected """ to start string literal');
  }

  final contentStart = pos + 1;
  StringBuffer? buf;
  var cur = contentStart;

  while (cur < lineEnd) {
    final cu = input.codeUnitAt(cur);
    if (cu == 0x22) {
      // '"'
      final value = buf != null
          ? buf.toString()
          : detachSlice(input, contentStart, cur);
      return (value: value, nextPos: cur + 1);
    }
    if (cu == 0x5C) {
      // '\'
      if (buf == null) {
        buf = StringBuffer();
        if (cur > contentStart) {
          buf.write(input.substring(contentStart, cur));
        }
      }
      if (cur + 1 >= lineEnd) {
        ctx.fail(cur, 'Truncated escape sequence in string literal');
      }
      final escCu = input.codeUnitAt(cur + 1);
      if (escCu == 0x75 || escCu == 0x55) {
        final uchar = readUcharCodePoint(input, cur, lineEnd, ctx);
        buf.writeCharCode(uchar.codePoint);
        cur = uchar.nextPos;
        continue;
      }
      final decoded = decodeEcharCodeUnit(escCu);
      if (decoded < 0) {
        ctx.fail(
          cur,
          'Invalid escape sequence \\${String.fromCharCode(escCu)} in string '
          'literal',
        );
      }
      buf.writeCharCode(decoded);
      cur += 2;
      continue;
    }
    if (buf != null) {
      buf.writeCharCode(cu);
    }
    cur++;
  }

  ctx.fail(pos, 'Unclosed string literal before end of line');
}

/// Scans a W3C N-Triples / N-Quads `literal`
/// (`STRING_LITERAL_QUOTE ('^^' IRIREF | LANG_DIR)?`) starting at [pos].
({Literal literal, int nextPos}) scanLiteral(
  String input,
  int pos,
  int lineEnd,
  CodecTermPool pool,
  LineDiagnosticContext ctx,
) {
  final str = scanDoubleQuotedString(input, pos, lineEnd, ctx);
  final afterQuote = skipHorizontalWhitespace(input, str.nextPos, lineEnd);

  if (afterQuote < lineEnd) {
    final nextCu = input.codeUnitAt(afterQuote);

    // Optional `'^^' IRIREF` datatype suffix.
    if (nextCu == 0x5E) {
      // '^'
      if (afterQuote + 1 >= lineEnd ||
          input.codeUnitAt(afterQuote + 1) != 0x5E) {
        ctx.fail(afterQuote, 'Expected "^^" before literal datatype <IRIREF>');
      }
      final dtPos = skipHorizontalWhitespace(input, afterQuote + 2, lineEnd);
      if (dtPos >= lineEnd || input.codeUnitAt(dtPos) != 0x3C) {
        ctx.fail(
          dtPos,
          'Expected "<IRIREF>" after "^^" in typed literal (prefixed datatype '
          'names are not permitted in N-Triples or N-Quads)',
        );
      }
      final dt = scanIriTerm(input, dtPos, lineEnd, pool, ctx, intern: true);
      final dtVal = dt.term.value;
      if (dtVal == RdfIris.langString || dtVal == RdfIris.dirLangString) {
        ctx.fail(
          dtPos,
          'Literal cannot specify <$dtVal> via "^^" without a language tag; '
          'use @lang or @lang--dir syntax instead',
        );
      }
      if (identical(dt.term, kXsdStringIri) || dtVal == XsdIris.string) {
        return (literal: Literal.string(str.value), nextPos: dt.nextPos);
      }
      return (literal: Literal.typed(str.value, dt.term), nextPos: dt.nextPos);
    }

    // Optional `LANG_DIR` (`@[a-zA-Z]+ ('-' [a-zA-Z0-9]+)* ('--' [a-zA-Z]+)?`).
    if (nextCu == 0x40) {
      // '@'
      final langDir = scanLangDir(input, afterQuote, lineEnd, pool, ctx);
      return (
        literal: Literal.lang(
          str.value,
          langDir.language,
          langDir.baseDirection,
        ),
        nextPos: langDir.nextPos,
      );
    }
  }

  return (literal: Literal.string(str.value), nextPos: str.nextPos);
}

/// Scans a W3C RDF 1.2 `LANG_DIR` token starting at [pos] (`input[pos] == '@'`),
/// validating both the grammar structure and RFC 5646 §2.2.9 language-tag
/// well-formedness plus optional `'ltr'` / `'rtl'` [BaseDirection].
({LanguageTag language, BaseDirection? baseDirection, int nextPos}) scanLangDir(
  String input,
  int pos,
  int lineEnd,
  CodecTermPool pool,
  LineDiagnosticContext ctx,
) {
  if (pos >= lineEnd || input.codeUnitAt(pos) != 0x40) {
    ctx.fail(pos, 'Expected "@" to start language tag');
  }
  final tagStart = pos + 1;
  if (tagStart >= lineEnd || !_isAsciiAlpha(input.codeUnitAt(tagStart))) {
    ctx.fail(
      tagStart,
      'Invalid language tag after "@"; expected ASCII letters',
    );
  }

  var cur = tagStart;
  var doubleDashPos = -1;
  while (cur < lineEnd) {
    final cu = input.codeUnitAt(cur);
    if (_isAsciiAlphaNum(cu)) {
      cur++;
      continue;
    }
    if (cu == 0x2D) {
      // '-'
      if (doubleDashPos < 0 &&
          cur + 1 < lineEnd &&
          input.codeUnitAt(cur + 1) == 0x2D) {
        doubleDashPos = cur;
        cur += 2;
        continue;
      }
      cur++;
      continue;
    }
    break;
  }

  final langEnd = doubleDashPos >= 0 ? doubleDashPos : cur;
  final langFail = validateLanguageTagSlice(input, tagStart, langEnd);
  if (langFail >= 0) {
    ctx.fail(langFail, 'Invalid BCP 47 language tag (RFC 5646 §2.2.9)');
  }

  BaseDirection? direction;
  if (doubleDashPos >= 0) {
    final dirStart = doubleDashPos + 2;
    if (dirStart >= cur) {
      ctx.fail(
        doubleDashPos,
        'Missing base direction after "--"; expected lowercase "ltr" or "rtl"',
      );
    }
    for (var i = dirStart; i < cur; i++) {
      if (!_isAsciiAlpha(input.codeUnitAt(i))) {
        ctx.fail(
          i,
          'Invalid character in base direction; expected lowercase "ltr" or "rtl"',
        );
      }
    }
    direction = BaseDirection.tryParse(input, dirStart, cur);
    if (direction == null) {
      ctx.fail(
        dirStart,
        'Invalid RDF 1.2 base direction; expected lowercase "ltr" or "rtl"',
      );
    }
  }

  final language = pool.internValidatedLanguageTag(input, tagStart, langEnd);
  return (language: language, baseDirection: direction, nextPos: cur);
}

bool _isAsciiAlpha(int cu) =>
    (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A);

bool _isAsciiAlphaNum(int cu) =>
    _isAsciiAlpha(cu) || (cu >= 0x30 && cu <= 0x39);

({int codePoint, int unitCount}) _readScalarAt(
  String input,
  int pos,
  int lineEnd,
) {
  final cu = input.codeUnitAt(pos);
  if (isHighSurrogate(cu) && pos + 1 < lineEnd) {
    final low = input.codeUnitAt(pos + 1);
    if (isLowSurrogate(low)) {
      return (codePoint: combineSurrogates(cu, low), unitCount: 2);
    }
  }
  return (codePoint: cu, unitCount: 1);
}

IriTerm? _matchBuiltinIriSlice(String s, int start, int end) {
  final len = end - start;
  switch (len) {
    case 39:
      if (_equalsLiteralSlice(s, start, XsdIris.string)) {
        return kXsdStringIri;
      }
    case 40:
      if (_equalsLiteralSlice(s, start, XsdIris.integer)) {
        return kXsdIntegerIri;
      }
    case 47:
      if (_equalsLiteralSlice(s, start, RdfIris.type)) {
        return Rdf.type;
      }
    case 53:
      if (_equalsLiteralSlice(s, start, RdfIris.langString)) {
        return kRdfLangStringIri;
      }
    case 56:
      if (_equalsLiteralSlice(s, start, RdfIris.dirLangString)) {
        return kRdfDirLangStringIri;
      }
  }
  return null;
}

bool _equalsLiteralSlice(String input, int start, String target) {
  final len = target.length;
  // Compare trailing characters first because RDF/XSD IRIs share long prefixes.
  for (var i = len - 1; i >= 0; i--) {
    if (input.codeUnitAt(start + i) != target.codeUnitAt(i)) {
      return false;
    }
  }
  return true;
}

String _extractCoreReason(String message) {
  final idx = message.indexOf(' (at offset ');
  return idx >= 0 ? message.substring(0, idx) : message;
}

int _mapUnescapedIriOffsetToSource(
  String input,
  int iriStart,
  int iriEnd,
  int unescapedOffset,
) {
  var src = iriStart;
  var outUnits = 0;
  while (src < iriEnd && outUnits < unescapedOffset) {
    if (input.codeUnitAt(src) == 0x5C && src + 1 < iriEnd) {
      final kind = input.codeUnitAt(src + 1);
      if (kind == 0x75 && src + 6 <= iriEnd) {
        src += 6;
        outUnits += 1;
        continue;
      }
      if (kind == 0x55 && src + 10 <= iriEnd) {
        var cp = 0;
        for (var k = src + 2; k < src + 10; k++) {
          cp = (cp * 16) + hexDigitValue(input.codeUnitAt(k));
        }
        final utf16Len = cp > 0xFFFF ? 2 : 1;
        if (outUnits + utf16Len > unescapedOffset) {
          break;
        }
        src += 10;
        outUnits += utf16Len;
        continue;
      }
    }
    src++;
    outUnits++;
  }
  return src;
}
