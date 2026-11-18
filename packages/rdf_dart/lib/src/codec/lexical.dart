import 'package:iri/iri.dart';
import 'package:xsd/xsd.dart' show XsdIris;

import '../diagnostics.dart';
import '../language_tag.dart';
import '../model.dart';
import '../vocab/iris.dart';
import '../vocab/rdf_vocab.dart';
import '../vocab/xsd_vocab.dart';
import 'char_classes.dart';

const bool _kIsJsNumbers = identical(1, 1.0);
const int _kJsDetachBufferThreshold = 4096;

/// Maximum entries retained in [CodecTermPool]'s predicate/datatype/graph-name
/// [IriTerm] map before resetting to bound auxiliary parser memory to `O(1)`.
const int kMaxInternedIris = 512;

/// Maximum entries retained in [CodecTermPool]'s case-preserving [LanguageTag]
/// map before resetting to bound auxiliary parser memory to `O(1)`.
const int kMaxInternedLanguageTags = 256;

/// Statement consumer invoked for each parsed triple (`graphName == null`) or
/// quad (`graphName != null`) without coupling parsers to `Dataset`.
typedef StatementSink = void Function(
  RdfSubject subject,
  IriTerm predicate,
  RdfTerm object,
  RdfSubject? graphName,
);

/// Cold-path failure seam shared by line-oriented ([LineDiagnosticContext]) and
/// multi-line whole-document ([DocumentDiagnosticContext]) terminal scanners.
abstract interface class DiagnosticFailer {
  /// Throws a [FormatException] with 1-based `(line, column, offset)`
  /// coordinates and a credential-redacted excerpt at [offset].
  Never fail(int offset, String reason);
}

/// Source-line coordinate context passed to stateless terminal scanners so
/// every lexical error reports exact 1-based `(line, column, documentOffset)`
/// and `//***@` authority-redacted excerpts.
final class LineDiagnosticContext implements DiagnosticFailer {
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
  @override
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

/// Whole-document cold-path diagnostic context for multi-line Turtle and TriG
/// buffers.
///
/// Resolves 1-based `(line, column)` lazily only when [fail] is invoked and
/// bounds forward EOL scanning so multi-megabyte minified lines format in `O(1)`
/// window time.
final class DocumentDiagnosticContext implements DiagnosticFailer {
  /// Maximum UTF-16 code units scanned forward from a failure offset to locate
  /// the end of a physical line (`32,768` redaction radius + `128` excerpt
  /// margin).
  static const int _kMaxForwardLineScan = 32896;

  /// Complete document text being parsed.
  final String input;

  /// Creates a [DocumentDiagnosticContext] over [input].
  const DocumentDiagnosticContext(this.input);

  @override
  Never fail(int offset, String reason) {
    final len = input.length;
    final clamped = offset.clamp(0, len);
    var line = 1;
    var lineStart = 0;
    var i = 0;
    while (i < clamped) {
      final cu = input.codeUnitAt(i);
      if (cu == 0x0D) {
        if (i + 1 < len && input.codeUnitAt(i + 1) == 0x0A) {
          if (i + 1 == clamped) {
            break;
          }
          i += 2;
        } else {
          i++;
        }
        line++;
        lineStart = i;
        continue;
      }
      if (cu == 0x0A) {
        i++;
        line++;
        lineStart = i;
        continue;
      }
      i++;
    }

    final maxLineEnd = (clamped + _kMaxForwardLineScan) < len
        ? (clamped + _kMaxForwardLineScan)
        : len;
    var lineEnd = i;
    while (lineEnd < maxLineEnd) {
      final cu = input.codeUnitAt(lineEnd);
      if (cu == 0x0D || cu == 0x0A) {
        break;
      }
      lineEnd++;
    }

    throw buildLineFormatException(
      reason,
      input,
      lineStart,
      lineEnd,
      line: line,
      column: clamped - lineStart + 1,
      documentOffset: clamped,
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
  DiagnosticFailer ctx,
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
/// buffer.
({int iriStart, int iriEnd, String? unescaped, int nextPos}) scanIriRefRaw(
  String input,
  int pos,
  int limitEnd,
  DiagnosticFailer ctx,
) {
  if (pos >= limitEnd || input.codeUnitAt(pos) != 0x3C) {
    ctx.fail(pos, 'Expected "<" to start <IRIREF>');
  }

  final iriStart = pos + 1;
  StringBuffer? buf;
  var cur = iriStart;

  while (cur < limitEnd) {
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
      if (cur + 1 >= limitEnd) {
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
      final uchar = readUcharCodePoint(input, cur, limitEnd, ctx);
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
  DiagnosticFailer ctx, {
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

/// Scans `<IRIREF>` starting at [pos], enforcing [maxDecodedIriLength] and
/// resolving relative IRI references strictly when `!ref.hasScheme` so dot
/// segments in already-schemed IRIs remain untouched per W3C Turtle §6.3.
///
/// Sets `allocatedNewString` to `true` when an uninterned
/// [RelativeIriReference] resolves against [baseIri] to allocate a new IRI
/// string (allowing callers to charge per-session expansion quotas).
({IriTerm term, bool allocatedNewString, int nextPos}) scanIriTermWithBase(
  String input,
  int pos,
  int limitEnd,
  CodecTermPool pool,
  DiagnosticFailer ctx, {
  required Iri? baseIri,
  required int maxDecodedIriLength,
  required bool intern,
}) {
  final raw = scanIriRefRaw(input, pos, limitEnd, ctx);
  final unescaped = raw.unescaped;
  final rawDecodedLen = unescaped != null
      ? unescaped.length
      : (raw.iriEnd - raw.iriStart);
  if (rawDecodedLen > maxDecodedIriLength) {
    ctx.fail(
      pos,
      'Decoded <IRIREF> length ($rawDecodedLen) exceeds '
      'maxDecodedIriLength ($maxDecodedIriLength)',
    );
  }

  final builtin = unescaped == null
      ? _matchBuiltinIriSlice(input, raw.iriStart, raw.iriEnd)
      : _matchBuiltinIriSlice(unescaped, 0, unescaped.length);
  if (builtin != null) {
    return (term: builtin, allocatedNewString: false, nextPos: raw.nextPos);
  }

  final candidate = unescaped ?? detachSlice(input, raw.iriStart, raw.iriEnd);
  if (intern) {
    // All keys stored in `pool` are validated schemed IRIs, which are disjoint
    // from `RelativeIriReference`s and invariant across `@base` changes.
    final cached = pool.lookupIri(candidate);
    if (cached != null) {
      return (term: cached, allocatedNewString: false, nextPos: raw.nextPos);
    }
  }

  final IriReference parsedRef;
  try {
    parsedRef = IriReference.parse(candidate);
  } on FormatException catch (e) {
    final errOffset = e.offset ?? 0;
    final localErr = unescaped == null
        ? raw.iriStart + errOffset
        : _mapUnescapedIriOffsetToSource(
            input,
            raw.iriStart,
            raw.iriEnd,
            errOffset,
          );
    ctx.fail(localErr, _extractCoreReason(e.message));
  }

  switch (parsedRef) {
    case Iri():
      final term = IriTerm(parsedRef);
      if (intern) {
        pool.storeIri(candidate, term);
      }
      return (term: term, allocatedNewString: false, nextPos: raw.nextPos);
    case RelativeIriReference():
      if (baseIri == null) {
        ctx.fail(
          pos,
          'Cannot resolve relative IRI reference <$candidate> without a base '
          'IRI; add an @base / BASE directive or pass baseIri',
        );
      }
      final resolved = baseIri.resolve(parsedRef);
      if (resolved.value.length > maxDecodedIriLength) {
        ctx.fail(
          pos,
          'Resolved IRI length (${resolved.value.length}) exceeds '
          'maxDecodedIriLength ($maxDecodedIriLength)',
        );
      }
      if (intern) {
        final cachedResolved = pool.lookupIri(resolved.value);
        if (cachedResolved != null) {
          return (
            term: cachedResolved,
            allocatedNewString: false,
            nextPos: raw.nextPos,
          );
        }
        final term = IriTerm(resolved);
        pool.storeIri(resolved.value, term);
        return (term: term, allocatedNewString: false, nextPos: raw.nextPos);
      }
      return (
        term: IriTerm(resolved),
        allocatedNewString: true,
        nextPos: raw.nextPos,
      );
  }
}

/// Scans the maximal W3C `PN_PREFIX` span
/// (`PN_CHARS_BASE ((PN_CHARS | '.')* PN_CHARS)?`) starting at [pos] without
/// allocating, returning the exclusive end offset of the maximal valid
/// `PN_PREFIX` or `-1` when `input[pos]` is not `PN_CHARS_BASE`.
int scanMaximalPnPrefixEnd(String input, int pos, int limitEnd) {
  if (pos >= limitEnd) {
    return -1;
  }
  final first = _readScalarAt(input, pos, limitEnd);
  if (!isPnCharsBase(first.codePoint)) {
    return -1;
  }

  var cur = pos + first.unitCount;
  var lastNonDotEnd = cur;
  while (cur < limitEnd) {
    final cu = input.codeUnitAt(cur);
    if (cu == 0x2E) {
      cur++;
      continue;
    }
    final next = _readScalarAt(input, cur, limitEnd);
    if (isPnChars(next.codePoint)) {
      cur += next.unitCount;
      lastNonDotEnd = cur;
      continue;
    }
    break;
  }
  return lastNonDotEnd;
}

/// Scans W3C `PNAME_NS` (`PN_PREFIX? ':'`) starting at [pos], rejecting leading
/// or trailing `.` and `\` escapes inside `PN_PREFIX` and returning the
/// detached prefix (without `:`) plus `nextPos` immediately *after* `:`.
({String prefix, int nextPos}) scanPnPrefix(
  String input,
  int pos,
  int limitEnd,
  DiagnosticFailer ctx,
) {
  if (pos >= limitEnd) {
    ctx.fail(pos, 'Expected prefix name followed by ":"');
  }
  final firstCu = input.codeUnitAt(pos);
  if (firstCu == 0x3A) {
    return (prefix: '', nextPos: pos + 1);
  }
  if (firstCu == 0x2E) {
    ctx.fail(pos, 'Prefix name cannot start with "."');
  }
  if (firstCu == 0x5C) {
    ctx.fail(pos, 'Escape sequences are not permitted in prefix names');
  }

  final first = _readScalarAt(input, pos, limitEnd);
  if (!isPnCharsBase(first.codePoint)) {
    ctx.fail(pos, 'Invalid start character in prefix name');
  }

  var cur = pos + first.unitCount;
  var lastWasDot = false;
  while (cur < limitEnd) {
    final cu = input.codeUnitAt(cur);
    if (cu == 0x3A) {
      if (lastWasDot) {
        ctx.fail(cur - 1, 'Prefix name cannot end with "." before ":"');
      }
      return (prefix: detachSlice(input, pos, cur), nextPos: cur + 1);
    }
    if (cu == 0x2E) {
      lastWasDot = true;
      cur++;
      continue;
    }
    if (cu == 0x5C) {
      ctx.fail(cur, 'Escape sequences are not permitted in prefix names');
    }
    final next = _readScalarAt(input, cur, limitEnd);
    if (isPnChars(next.codePoint)) {
      lastWasDot = false;
      cur += next.unitCount;
      continue;
    }
    break;
  }

  ctx.fail(cur, 'Expected ":" at end of prefix name');
}

/// Scans optional W3C `PN_LOCAL` immediately after `:` at [pos].
///
/// Returns `(local: '', nextPos: pos)` when `pos >= limitEnd` or `input[pos]`
/// does not start a `PN_LOCAL` (`PNAME_NS`). Validates `%HH` (`PERCENT`, kept
/// verbatim without percent-decoding), unescapes the 20 `PN_LOCAL_ESC`
/// characters, rejects `\uXXXX` / `\UXXXXXXXX` escapes, and rolls back any
/// unescaped trailing `.` characters while keeping escaped trailing `\.`.
({String local, int nextPos}) scanPnLocal(
  String input,
  int pos,
  int limitEnd,
  DiagnosticFailer ctx,
) {
  if (pos >= limitEnd) {
    return (local: '', nextPos: pos);
  }

  // Check whether `input[pos]` can start `PN_LOCAL`:
  // `PN_CHARS_U | ':' | [0-9] | '%' | '\'`.
  final startCu = input.codeUnitAt(pos);
  final isAsciiStarter =
      startCu == 0x3A ||
      (startCu >= 0x30 && startCu <= 0x39) ||
      startCu == 0x25 ||
      startCu == 0x5C;
  if (!isAsciiStarter) {
    final firstScalar = _readScalarAt(input, pos, limitEnd);
    if (!isPnCharsU(firstScalar.codePoint)) {
      return (local: '', nextPos: pos);
    }
  }

  StringBuffer? buf;
  var cur = pos;
  var lastValidSrcEnd = pos;
  var lastValidBufLen = 0;

  while (cur < limitEnd) {
    final cu = input.codeUnitAt(cur);

    // `PERCENT ::= '%' HEX HEX` (kept verbatim without percent-decoding).
    if (cu == 0x25) {
      if (cur + 2 >= limitEnd ||
          hexDigitValue(input.codeUnitAt(cur + 1)) < 0 ||
          hexDigitValue(input.codeUnitAt(cur + 2)) < 0) {
        ctx.fail(
          cur,
          'Invalid %HH percent-encoded sequence in prefixed local name',
        );
      }
      if (buf != null) {
        buf
          ..writeCharCode(0x25)
          ..writeCharCode(input.codeUnitAt(cur + 1))
          ..writeCharCode(input.codeUnitAt(cur + 2));
        lastValidBufLen = buf.length;
      }
      cur += 3;
      lastValidSrcEnd = cur;
      continue;
    }

    // `PN_LOCAL_ESC ::= '\' ('_' | '~' | '.' | ... | '%')`.
    if (cu == 0x5C) {
      if (cur + 1 >= limitEnd) {
        ctx.fail(cur, 'Truncated escape sequence in prefixed local name');
      }
      final escCu = input.codeUnitAt(cur + 1);
      if (escCu == 0x75 || escCu == 0x55) {
        ctx.fail(
          cur,
          r'Unicode escapes (\uXXXX / \UXXXXXXXX) are not permitted in '
          'prefixed names',
        );
      }
      final decoded = decodePnLocalEscCodeUnit(escCu);
      if (decoded < 0) {
        ctx.fail(
          cur,
          'Invalid escape sequence \\${String.fromCharCode(escCu)} in '
          'prefixed local name',
        );
      }
      buf ??= StringBuffer()..write(input.substring(pos, cur));
      buf.writeCharCode(decoded);
      cur += 2;
      lastValidSrcEnd = cur;
      lastValidBufLen = buf.length;
      continue;
    }

    // Unescaped `.` is allowed after the starter, but cannot end `PN_LOCAL`.
    if (cu == 0x2E) {
      if (buf != null) {
        buf.writeCharCode(0x2E);
      }
      cur++;
      continue;
    }

    if (cu == 0x3A) {
      if (buf != null) {
        buf.writeCharCode(0x3A);
        lastValidBufLen = buf.length;
      }
      cur++;
      lastValidSrcEnd = cur;
      continue;
    }

    final scalar = _readScalarAt(input, cur, limitEnd);
    final allowed = cur == pos
        ? (isPnCharsU(scalar.codePoint) ||
              (scalar.codePoint >= 0x30 && scalar.codePoint <= 0x39))
        : isPnChars(scalar.codePoint);
    if (!allowed) {
      break;
    }
    if (buf != null) {
      buf.writeCharCode(scalar.codePoint);
      lastValidBufLen = buf.length;
    }
    cur += scalar.unitCount;
    lastValidSrcEnd = cur;
  }

  if (buf != null) {
    final full = buf.toString();
    final trimmed = cur > lastValidSrcEnd
        ? full.substring(0, lastValidBufLen)
        : full;
    return (local: trimmed, nextPos: lastValidSrcEnd);
  }
  return (
    local: detachSlice(input, pos, lastValidSrcEnd),
    nextPos: lastValidSrcEnd,
  );
}

/// Scans a W3C `BLANK_NODE_LABEL` (`_:` followed by
/// `(PN_CHARS_U | [0-9]) ((PN_CHARS | '.')* PN_CHARS)?`) at [pos], trimming any
/// trailing `.` characters back to the last `PN_CHARS` and returning the
/// detached label *without* the leading `_:` prefix.
({String label, int nextPos}) scanBlankNodeLabel(
  String input,
  int pos,
  int limitEnd,
  DiagnosticFailer ctx,
) {
  if (pos + 1 >= limitEnd ||
      input.codeUnitAt(pos) != 0x5F ||
      input.codeUnitAt(pos + 1) != 0x3A) {
    ctx.fail(pos, 'Expected "_:" to start blank node label');
  }

  final labelStart = pos + 2;
  if (labelStart >= limitEnd) {
    ctx.fail(pos, 'Empty blank node label after "_:"');
  }

  final first = _readScalarAt(input, labelStart, limitEnd);
  final firstCp = first.codePoint;
  if (!isPnCharsU(firstCp) && !(firstCp >= 0x30 && firstCp <= 0x39)) {
    if (firstCp == 0x3A) {
      ctx.fail(labelStart, '":" is not permitted in blank node labels');
    }
    ctx.fail(labelStart, 'Invalid start character in blank node label');
  }

  final minEnd = labelStart + first.unitCount;
  var cur = minEnd;
  while (cur < limitEnd) {
    final next = _readScalarAt(input, cur, limitEnd);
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

/// Scans a single-line W3C `STRING_LITERAL_QUOTE` (`"..."`, `quoteCu == 0x22`)
/// or `STRING_LITERAL_SINGLE_QUOTE` (`'...'`, `quoteCu == 0x27`) starting at
/// [pos], explicitly rejecting raw `0x0A` (`\n`) and `0x0D` (`\r`) while
/// decoding all 8 `ECHAR` escapes and surrogate-checked `UCHAR` escapes.
({String value, int nextPos}) scanShortQuotedString(
  String input,
  int pos,
  int limitEnd,
  int quoteCu,
  DiagnosticFailer ctx,
) {
  if (pos >= limitEnd || input.codeUnitAt(pos) != quoteCu) {
    final delim = quoteCu == 0x27 ? "'" : '"""';
    ctx.fail(pos, 'Expected $delim to start string literal');
  }

  final contentStart = pos + 1;
  StringBuffer? buf;
  var cur = contentStart;

  while (cur < limitEnd) {
    final cu = input.codeUnitAt(cur);
    if (cu == quoteCu) {
      final value = buf != null
          ? buf.toString()
          : detachSlice(input, contentStart, cur);
      return (value: value, nextPos: cur + 1);
    }
    if (cu == 0x0A || cu == 0x0D) {
      ctx.fail(
        cur,
        'Unescaped line break is not permitted in single-line string literal',
      );
    }
    if (cu == 0x5C) {
      if (buf == null) {
        buf = StringBuffer();
        if (cur > contentStart) {
          buf.write(input.substring(contentStart, cur));
        }
      }
      if (cur + 1 >= limitEnd) {
        ctx.fail(cur, 'Truncated escape sequence in string literal');
      }
      final escCu = input.codeUnitAt(cur + 1);
      if (escCu == 0x75 || escCu == 0x55) {
        final uchar = readUcharCodePoint(input, cur, limitEnd, ctx);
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

/// Scans a single-line W3C `STRING_LITERAL_QUOTE` (`"..."`) starting at [pos],
/// decoding all 8 input `ECHAR` escapes and `\uXXXX` / `\UXXXXXXXX` `UCHAR`
/// escapes while rejecting surrogate `UCHAR`s at each escape site.
({String value, int nextPos}) scanDoubleQuotedString(
  String input,
  int pos,
  int lineEnd,
  DiagnosticFailer ctx,
) => scanShortQuotedString(input, pos, lineEnd, 0x22, ctx);

/// Scans a multi-line W3C `STRING_LITERAL_LONG_QUOTE` (`"""..."""`,
/// `quoteCu == 0x22`) or `STRING_LITERAL_LONG_SINGLE_QUOTE` (`'''...'''`,
/// `quoteCu == 0x27`) starting at [pos], preserving raw `0x0D` and `0x0A`
/// verbatim and closing on the first three consecutive unescaped [quoteCu]
/// code units.
({String value, int nextPos}) scanLongQuotedString(
  String input,
  int pos,
  int limitEnd,
  int quoteCu,
  DiagnosticFailer ctx,
) {
  final delim = quoteCu == 0x27 ? "'''" : '"""';
  if (pos + 2 >= limitEnd ||
      input.codeUnitAt(pos) != quoteCu ||
      input.codeUnitAt(pos + 1) != quoteCu ||
      input.codeUnitAt(pos + 2) != quoteCu) {
    ctx.fail(pos, 'Expected $delim to start multi-line string literal');
  }

  final contentStart = pos + 3;
  StringBuffer? buf;
  var cur = contentStart;

  while (cur < limitEnd) {
    final cu = input.codeUnitAt(cur);
    if (cu == quoteCu &&
        cur + 2 < limitEnd &&
        input.codeUnitAt(cur + 1) == quoteCu &&
        input.codeUnitAt(cur + 2) == quoteCu) {
      final value = buf != null
          ? buf.toString()
          : detachSlice(input, contentStart, cur);
      return (value: value, nextPos: cur + 3);
    }
    if (cu == 0x5C) {
      if (buf == null) {
        buf = StringBuffer();
        if (cur > contentStart) {
          buf.write(input.substring(contentStart, cur));
        }
      }
      if (cur + 1 >= limitEnd) {
        ctx.fail(cur, 'Truncated escape sequence in multi-line string literal');
      }
      final escCu = input.codeUnitAt(cur + 1);
      if (escCu == 0x75 || escCu == 0x55) {
        final uchar = readUcharCodePoint(input, cur, limitEnd, ctx);
        buf.writeCharCode(uchar.codePoint);
        cur = uchar.nextPos;
        continue;
      }
      final decoded = decodeEcharCodeUnit(escCu);
      if (decoded < 0) {
        ctx.fail(
          cur,
          'Invalid escape sequence \\${String.fromCharCode(escCu)} in '
          'multi-line string literal',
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

  ctx.fail(pos, 'Unclosed $delim multi-line string literal');
}

/// Scans a W3C Turtle / TriG `NumericLiteral` (`INTEGER | DECIMAL | DOUBLE`) at
/// [pos] using maximal-munch lookahead so `123.` without fractional or exponent
/// digits emits `INTEGER("123")` (`kXsdIntegerIri`) and leaves `.` in the
/// input stream while `123.E+1` emits `DOUBLE("123.E+1")` (`Xsd.double`).
({Literal literal, int nextPos}) scanNumericLiteral(
  String input,
  int pos,
  int limitEnd,
  DiagnosticFailer ctx,
) {
  if (pos >= limitEnd) {
    ctx.fail(pos, 'Expected numeric literal');
  }

  var cur = pos;
  final firstCu = input.codeUnitAt(cur);
  if (firstCu == 0x2B || firstCu == 0x2D) {
    cur++;
  }

  final intStart = cur;
  while (cur < limitEnd && _isAsciiDigit(input.codeUnitAt(cur))) {
    cur++;
  }
  final hasIntDigits = cur > intStart;
  final afterIntPos = cur;

  if (cur < limitEnd && input.codeUnitAt(cur) == 0x2E) {
    final fracStart = cur + 1;
    var fracEnd = fracStart;
    while (fracEnd < limitEnd && _isAsciiDigit(input.codeUnitAt(fracEnd))) {
      fracEnd++;
    }
    final hasFracDigits = fracEnd > fracStart;

    if (hasFracDigits) {
      final expEnd = _tryScanExponent(input, fracEnd, limitEnd);
      if (expEnd > 0) {
        return (
          literal: Literal.typed(detachSlice(input, pos, expEnd), Xsd.double),
          nextPos: expEnd,
        );
      }
      return (
        literal: Literal.typed(detachSlice(input, pos, fracEnd), Xsd.decimal),
        nextPos: fracEnd,
      );
    }

    if (hasIntDigits) {
      // `123.E+1` matches `DOUBLE` (`[0-9]+ '.' [0-9]* EXPONENT`); otherwise
      // `123.` stops before `.` as `INTEGER("123")`.
      final expEnd = _tryScanExponent(input, fracStart, limitEnd);
      if (expEnd > 0) {
        return (
          literal: Literal.typed(detachSlice(input, pos, expEnd), Xsd.double),
          nextPos: expEnd,
        );
      }
      return (
        literal: Literal.typed(
          detachSlice(input, pos, afterIntPos),
          kXsdIntegerIri,
        ),
        nextPos: afterIntPos,
      );
    }

    ctx.fail(pos, 'Invalid numeric literal; expected digit after "."');
  }

  if (!hasIntDigits) {
    ctx.fail(pos, 'Invalid numeric literal; expected digit');
  }

  final expEnd = _tryScanExponent(input, afterIntPos, limitEnd);
  if (expEnd > 0) {
    return (
      literal: Literal.typed(detachSlice(input, pos, expEnd), Xsd.double),
      nextPos: expEnd,
    );
  }

  return (
    literal: Literal.typed(
      detachSlice(input, pos, afterIntPos),
      kXsdIntegerIri,
    ),
    nextPos: afterIntPos,
  );
}

int _tryScanExponent(String input, int pos, int limitEnd) {
  if (pos >= limitEnd) {
    return -1;
  }
  final eCu = input.codeUnitAt(pos);
  if (eCu != 0x65 && eCu != 0x45) {
    return -1;
  }
  var cur = pos + 1;
  if (cur < limitEnd) {
    final signCu = input.codeUnitAt(cur);
    if (signCu == 0x2B || signCu == 0x2D) {
      cur++;
    }
  }
  final digitStart = cur;
  while (cur < limitEnd && _isAsciiDigit(input.codeUnitAt(cur))) {
    cur++;
  }
  return cur > digitStart ? cur : -1;
}

/// Scans a W3C N-Triples / N-Quads `literal`
/// (`STRING_LITERAL_QUOTE ('^^' IRIREF | LANG_DIR)?`) starting at [pos].
({Literal literal, int nextPos}) scanLiteral(
  String input,
  int pos,
  int lineEnd,
  CodecTermPool pool,
  DiagnosticFailer ctx,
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
  int limitEnd,
  CodecTermPool pool,
  DiagnosticFailer ctx,
) {
  if (pos >= limitEnd || input.codeUnitAt(pos) != 0x40) {
    ctx.fail(pos, 'Expected "@" to start language tag');
  }
  final tagStart = pos + 1;
  if (tagStart >= limitEnd || !_isAsciiAlpha(input.codeUnitAt(tagStart))) {
    ctx.fail(
      tagStart,
      'Invalid language tag after "@"; expected ASCII letters',
    );
  }

  var cur = tagStart;
  var doubleDashPos = -1;
  while (cur < limitEnd) {
    final cu = input.codeUnitAt(cur);
    if (_isAsciiAlphaNum(cu)) {
      cur++;
      continue;
    }
    if (cu == 0x2D) {
      // '-'
      if (doubleDashPos < 0 &&
          cur + 1 < limitEnd &&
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

bool _isAsciiDigit(int cu) => cu >= 0x30 && cu <= 0x39;

bool _isAsciiAlpha(int cu) =>
    (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A);

bool _isAsciiAlphaNum(int cu) => _isAsciiAlpha(cu) || _isAsciiDigit(cu);

({int codePoint, int unitCount}) _readScalarAt(
  String input,
  int pos,
  int limitEnd,
) {
  final cu = input.codeUnitAt(pos);
  if (isHighSurrogate(cu) && pos + 1 < limitEnd) {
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
