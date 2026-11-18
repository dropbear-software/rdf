import 'dart:convert';

import '../diagnostics.dart';
import '../model.dart';
import 'lexical.dart';

/// Statement consumer invoked for each parsed triple (`graphName == null`) or
/// quad (`graphName != null`) without coupling `line_parser.dart` to `Dataset`.
typedef StatementSink = void Function(
  RdfSubject subject,
  IriTerm predicate,
  RdfTerm object,
  RdfSubject? graphName,
);

/// Validates decoder configuration bounds at runtime (including release builds
/// where constructor assertions are disabled).
void validateDecoderBounds({
  required int maxTripleTermDepth,
  required int maxLineLength,
}) {
  if (maxTripleTermDepth < 0) {
    throw RangeError.value(
      maxTripleTermDepth,
      'maxTripleTermDepth',
      'Must be non-negative',
    );
  }
  if (maxLineLength <= 0) {
    throw RangeError.value(
      maxLineLength,
      'maxLineLength',
      'Must be greater than zero',
    );
  }
}

/// Parses a complete synchronous [input] document as W3C RDF 1.2 N-Triples
/// (`allowGraphLabel == false`) or N-Quads (`allowGraphLabel == true`),
/// invoking [onStatement] for every asserted statement.
void parseDocumentLines(
  String input, {
  required bool allowGraphLabel,
  required int maxTripleTermDepth,
  required int maxLineLength,
  required StatementSink onStatement,
}) {
  final bnodeLabels = <String, BlankNode>{};
  final pool = CodecTermPool();
  final len = input.length;
  if (len == 0) {
    return;
  }

  var lineStart = 0;
  var lineNumber = 1;

  while (lineStart < len) {
    final maxEnd = (lineStart + maxLineLength) < len
        ? (lineStart + maxLineLength)
        : len;
    var scan = lineStart;
    while (scan < maxEnd) {
      final cu = input.codeUnitAt(scan);
      if (cu == 0x0A || cu == 0x0D) {
        break;
      }
      scan++;
    }

    // Check if the line exceeded `maxLineLength` without hitting EOL or EOF.
    if (scan == lineStart + maxLineLength && scan < len) {
      final nextCu = input.codeUnitAt(scan);
      if (nextCu != 0x0A && nextCu != 0x0D) {
        throw buildLineFormatException(
          'Line exceeds maxLineLength ($maxLineLength UTF-16 code units)',
          input,
          lineStart,
          scan,
          line: lineNumber,
          column: maxLineLength + 1,
          documentOffset: scan,
          localFailureOffset: scan,
        );
      }
    }

    parseAssembledLine(
      input,
      lineStart,
      scan,
      line: lineNumber,
      lineStartDocumentOffset: lineStart,
      allowGraphLabel: allowGraphLabel,
      maxTripleTermDepth: maxTripleTermDepth,
      bnodeLabels: bnodeLabels,
      pool: pool,
      onStatement: onStatement,
    );

    if (scan >= len) {
      break;
    }

    final eolCu = input.codeUnitAt(scan);
    if (eolCu == 0x0D && scan + 1 < len && input.codeUnitAt(scan + 1) == 0x0A) {
      lineStart = scan + 2;
    } else {
      lineStart = scan + 1;
    }
    lineNumber++;
  }
}

/// Parses a single complete EOL-stripped line `input[lineStart..lineEnd)` as a
/// blank/comment line, `VERSION` announcement, or statement.
void parseAssembledLine(
  String input,
  int lineStart,
  int lineEnd, {
  required int line,
  required int lineStartDocumentOffset,
  required bool allowGraphLabel,
  required int maxTripleTermDepth,
  required Map<String, BlankNode> bnodeLabels,
  required CodecTermPool pool,
  required StatementSink onStatement,
}) {
  final ctx = LineDiagnosticContext(
    input: input,
    lineStart: lineStart,
    lineEnd: lineEnd,
    line: line,
    lineStartDocumentOffset: lineStartDocumentOffset,
  );

  // Per W3C RDF 1.2 N-Triples §5, the entire line (including `#` comments) must
  // consist of valid Unicode scalar values.
  final badSurrogate = findUnpairedSurrogateOffset(input, lineStart, lineEnd);
  if (badSurrogate >= 0) {
    ctx.fail(badSurrogate, 'Unpaired UTF-16 surrogate in RDF document');
  }

  var pos = skipHorizontalWhitespace(input, lineStart, lineEnd);
  if (pos >= lineEnd || input.codeUnitAt(pos) == 0x23) {
    // Empty, whitespace-only, or comment-only line.
    return;
  }

  final formatName = allowGraphLabel ? 'N-Quads' : 'N-Triples';

  // Case-sensitive `VERSION "..."` announcement (W3C §2.2 / §5).
  if (input.codeUnitAt(pos) == 0x56 &&
      pos + 7 <= lineEnd &&
      _startsWithAscii(input, pos, 'VERSION')) {
    _parseVersionDirective(input, pos, lineEnd, ctx, formatName);
    return;
  }

  // Iterative statement + `<<( s p o )>>` TripleTerm parser (`O(1)` call stack).
  List<(RdfSubject, IriTerm)>? stack;
  late RdfSubject currentSubject;
  late IriTerm currentPredicate;
  late RdfTerm objectTerm;

  while (true) {
    final isInner = stack != null && stack.isNotEmpty;

    // 1. `subject ::= IRIREF | BLANK_NODE_LABEL`
    final subjRes = _parseSubjectSlot(
      input,
      pos,
      lineEnd,
      bnodeLabels: bnodeLabels,
      pool: pool,
      ctx: ctx,
      slot: isInner ? 'tripleTerm subject' : 'subject',
      formatName: formatName,
      internIri: false,
    );
    currentSubject = subjRes.subject;
    pos = skipHorizontalWhitespace(input, subjRes.nextPos, lineEnd);

    // 2. `predicate ::= IRIREF`
    if (pos >= lineEnd || input.codeUnitAt(pos) != 0x3C) {
      _failUnexpectedToken(
        ctx,
        pos,
        slot: isInner ? 'tripleTerm predicate' : 'predicate',
        formatName: formatName,
      );
    }
    if (pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x3C) {
      _failUnexpectedToken(
        ctx,
        pos,
        slot: isInner ? 'tripleTerm predicate' : 'predicate',
        formatName: formatName,
      );
    }
    final predRes = scanIriTerm(input, pos, lineEnd, pool, ctx, intern: true);
    currentPredicate = predRes.term;
    pos = skipHorizontalWhitespace(input, predRes.nextPos, lineEnd);

    // 3. `object ::= IRIREF | BLANK_NODE_LABEL | literal | tripleTerm`
    if (pos >= lineEnd) {
      ctx.fail(
        pos,
        'Unexpected end of line; expected ${isInner ? "tripleTerm object" : "object"}',
      );
    }

    final objCu = input.codeUnitAt(pos);
    if (objCu == 0x3C) {
      // `<IRIREF>` or `<<( ... )>>` (or invalid `<< ... >>`).
      if (pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x3C) {
        if (pos + 2 < lineEnd && input.codeUnitAt(pos + 2) == 0x28) {
          final currentDepth = stack?.length ?? 0;
          if (currentDepth >= maxTripleTermDepth) {
            ctx.fail(pos, 'Exceeded maxTripleTermDepth ($maxTripleTermDepth)');
          }
          (stack ??= <(RdfSubject, IriTerm)>[]).add((
            currentSubject,
            currentPredicate,
          ));
          pos = skipHorizontalWhitespace(input, pos + 3, lineEnd);
          continue;
        }
        _failUnexpectedToken(
          ctx,
          pos,
          slot: isInner ? 'tripleTerm object' : 'object',
          formatName: formatName,
        );
      }
      final objIri = scanIriTerm(input, pos, lineEnd, pool, ctx, intern: false);
      objectTerm = objIri.term;
      pos = objIri.nextPos;
      break;
    }

    if (objCu == 0x5F &&
        pos + 1 < lineEnd &&
        input.codeUnitAt(pos + 1) == 0x3A) {
      final bnode = scanBlankNodeLabel(input, pos, lineEnd, ctx);
      objectTerm = bnodeLabels.putIfAbsent(
        bnode.label,
        () => BlankNode(bnode.label),
      );
      pos = bnode.nextPos;
      break;
    }

    if (objCu == 0x22) {
      if (pos + 2 < lineEnd &&
          input.codeUnitAt(pos + 1) == 0x22 &&
          input.codeUnitAt(pos + 2) == 0x22) {
        ctx.fail(
          pos,
          'Triple-quoted string literals ("""...""") are not permitted in '
          '$formatName; use single-line "..." with \\n escapes',
        );
      }
      final lit = scanLiteral(input, pos, lineEnd, pool, ctx);
      objectTerm = lit.literal;
      pos = lit.nextPos;
      break;
    }

    _failUnexpectedToken(
      ctx,
      pos,
      slot: isInner ? 'tripleTerm object' : 'object',
      formatName: formatName,
    );
  }

  // Unwind any enclosing `<<( subject predicate ... )>>` frames iteratively.
  if (stack != null && stack.isNotEmpty) {
    while (stack.isNotEmpty) {
      pos = skipHorizontalWhitespace(input, pos, lineEnd);
      if (pos + 2 >= lineEnd ||
          input.codeUnitAt(pos) != 0x29 ||
          input.codeUnitAt(pos + 1) != 0x3E ||
          input.codeUnitAt(pos + 2) != 0x3E) {
        _failExpectedTripleTermClose(ctx, pos, formatName);
      }
      pos += 3;
      objectTerm = TripleTerm(
        Triple(currentSubject, currentPredicate, objectTerm),
      );
      final outerFrame = stack.removeLast();
      currentSubject = outerFrame.$1;
      currentPredicate = outerFrame.$2;
    }
  }

  pos = skipHorizontalWhitespace(input, pos, lineEnd);

  // 4. Optional `graphLabel ::= IRIREF | BLANK_NODE_LABEL` in N-Quads.
  RdfSubject? graphName;
  if (allowGraphLabel && pos < lineEnd && input.codeUnitAt(pos) != 0x2E) {
    final graphRes = _parseSubjectSlot(
      input,
      pos,
      lineEnd,
      bnodeLabels: bnodeLabels,
      pool: pool,
      ctx: ctx,
      slot: 'graphLabel',
      formatName: formatName,
      internIri: true,
    );
    graphName = graphRes.subject;
    pos = skipHorizontalWhitespace(input, graphRes.nextPos, lineEnd);
  }

  // 5. Terminating `.` followed only by optional horizontal whitespace and `#`.
  if (pos >= lineEnd || input.codeUnitAt(pos) != 0x2E) {
    _failExpectedTerminatingDot(
      ctx,
      pos,
      allowGraphLabel: allowGraphLabel,
      hasGraphName: graphName != null,
      formatName: formatName,
    );
  }

  final afterDot = skipHorizontalWhitespace(input, pos + 1, lineEnd);
  if (afterDot < lineEnd && input.codeUnitAt(afterDot) != 0x23) {
    if (afterDot + 1 < lineEnd &&
        input.codeUnitAt(afterDot) == 0x7B &&
        input.codeUnitAt(afterDot + 1) == 0x7C) {
      ctx.fail(
        afterDot,
        'Annotation syntax "{| ... |}" is not permitted in $formatName',
      );
    }
    ctx.fail(
      afterDot,
      'Unexpected token after "."; each statement in $formatName must end '
      'with a line break',
    );
  }

  onStatement(currentSubject, currentPredicate, objectTerm, graphName);
}

({RdfSubject subject, int nextPos}) _parseSubjectSlot(
  String input,
  int pos,
  int lineEnd, {
  required Map<String, BlankNode> bnodeLabels,
  required CodecTermPool pool,
  required LineDiagnosticContext ctx,
  required String slot,
  required String formatName,
  required bool internIri,
}) {
  if (pos >= lineEnd) {
    ctx.fail(pos, 'Unexpected end of line; expected $slot');
  }
  final cu = input.codeUnitAt(pos);
  if (cu == 0x3C) {
    if (pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x3C) {
      _failUnexpectedToken(ctx, pos, slot: slot, formatName: formatName);
    }
    final iri = scanIriTerm(input, pos, lineEnd, pool, ctx, intern: internIri);
    return (subject: iri.term, nextPos: iri.nextPos);
  }
  if (cu == 0x5F && pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x3A) {
    final bnode = scanBlankNodeLabel(input, pos, lineEnd, ctx);
    final node = bnodeLabels.putIfAbsent(
      bnode.label,
      () => BlankNode(bnode.label),
    );
    return (subject: node, nextPos: bnode.nextPos);
  }
  _failUnexpectedToken(ctx, pos, slot: slot, formatName: formatName);
}

void _parseVersionDirective(
  String input,
  int pos,
  int lineEnd,
  LineDiagnosticContext ctx,
  String formatName,
) {
  // Verify `'VERSION'` is not merely a prefix of an identifier like `VERSION2`.
  if (pos + 7 < lineEnd) {
    final nextCu = input.codeUnitAt(pos + 7);
    if (nextCu != 0x20 &&
        nextCu != 0x09 &&
        nextCu != 0x22 &&
        nextCu != 0x27 &&
        nextCu != 0x3C) {
      ctx.fail(
        pos,
        'Unexpected token at start of $formatName statement; expected <IRIREF>, '
        '_:blankNode, or VERSION "..."',
      );
    }
  }

  final specPos = skipHorizontalWhitespace(input, pos + 7, lineEnd);
  if (specPos >= lineEnd) {
    ctx.fail(specPos, 'Missing version specifier string ("...") after VERSION');
  }
  final specCu = input.codeUnitAt(specPos);
  if (specCu == 0x27) {
    ctx.fail(
      specPos,
      'VERSION directive in $formatName requires a double-quoted string '
      '("..."), not single quotes',
    );
  }
  if (specCu == 0x3C) {
    ctx.fail(
      specPos,
      'VERSION directive in $formatName requires a double-quoted string '
      '("..."), not <IRIREF>',
    );
  }
  if (specCu != 0x22) {
    ctx.fail(
      specPos,
      'VERSION directive in $formatName requires a double-quoted string '
      '("...")',
    );
  }
  if (specPos + 2 < lineEnd &&
      input.codeUnitAt(specPos + 1) == 0x22 &&
      input.codeUnitAt(specPos + 2) == 0x22) {
    ctx.fail(
      specPos,
      'Triple-quoted strings ("""...""") are not permitted in VERSION '
      'directive',
    );
  }

  final spec = scanDoubleQuotedString(input, specPos, lineEnd, ctx);
  final tail = skipHorizontalWhitespace(input, spec.nextPos, lineEnd);
  if (tail < lineEnd && input.codeUnitAt(tail) != 0x23) {
    if (input.codeUnitAt(tail) == 0x2E) {
      ctx.fail(
        tail,
        'Trailing "." is not permitted after VERSION directive in $formatName',
      );
    }
    ctx.fail(tail, 'Unexpected token after VERSION directive');
  }
}

/// Cold-path diagnostic helper producing targeted error messages for disallowed
/// term positions and unsupported Turtle / SPARQL / RDF-star constructs.
Never _failUnexpectedToken(
  LineDiagnosticContext ctx,
  int pos, {
  required String slot,
  required String formatName,
}) {
  final input = ctx.input;
  final lineEnd = ctx.lineEnd;
  if (pos >= lineEnd) {
    ctx.fail(pos, 'Unexpected end of line; expected $slot');
  }

  final cu = input.codeUnitAt(pos);

  // `<<(` vs `<<`
  if (cu == 0x3C && pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x3C) {
    if (pos + 2 < lineEnd && input.codeUnitAt(pos + 2) == 0x28) {
      ctx.fail(
        pos,
        'Triple terms "<<( ... )>>" are only permitted in object position, '
        'not $slot',
      );
    }
    ctx.fail(
      pos,
      'Reified triple syntax "<< ... >>" is not permitted in $formatName; '
      'only object triple terms "<<( s p o )>>" are allowed',
    );
  }

  // Turtle `@prefix`, `@base`, `@version` directives at statement start.
  if (cu == 0x40 && slot == 'subject') {
    if (_startsWithAsciiIgnoreCase(input, pos, lineEnd, '@prefix')) {
      ctx.fail(pos, '"@prefix" directive is not permitted in $formatName');
    }
    if (_startsWithAsciiIgnoreCase(input, pos, lineEnd, '@base')) {
      ctx.fail(pos, '"@base" directive is not permitted in $formatName');
    }
    if (_startsWithAsciiIgnoreCase(input, pos, lineEnd, '@version')) {
      ctx.fail(
        pos,
        '"@version" directive is not permitted in $formatName; use uppercase '
        'VERSION "..." without a trailing "."',
      );
    }
  }

  // Case-insensitive `version`, `prefix`, `base` keywords at statement start.
  if (slot == 'subject') {
    if (_matchesKeywordIgnoreCase(input, pos, lineEnd, 'version')) {
      ctx.fail(
        pos,
        'VERSION directive keyword in $formatName is case-sensitive and must '
        'be uppercase "VERSION"',
      );
    }
    if (_matchesKeywordIgnoreCase(input, pos, lineEnd, 'prefix')) {
      ctx.fail(
        pos,
        'SPARQL "PREFIX" directive is not permitted in $formatName',
      );
    }
    if (_matchesKeywordIgnoreCase(input, pos, lineEnd, 'base')) {
      ctx.fail(pos, 'SPARQL "BASE" directive is not permitted in $formatName');
    }
  }

  // Single-quoted `'...'` or `'''...'''` literals.
  if (cu == 0x27) {
    if (pos + 2 < lineEnd &&
        input.codeUnitAt(pos + 1) == 0x27 &&
        input.codeUnitAt(pos + 2) == 0x27) {
      ctx.fail(
        pos,
        "Triple-quoted string literals ('''...''') are not permitted in "
        '$formatName',
      );
    }
    ctx.fail(
      pos,
      "Single-quoted string literals ('...') are not permitted in "
      '$formatName; use double quotes ("...")',
    );
  }

  // Double-quoted literal in non-object slot (`subject`, `predicate`, `graphLabel`).
  if (cu == 0x22) {
    if (slot == 'graphLabel') {
      ctx.fail(
        pos,
        'Graph label in N-Quads must be an <IRIREF> or _:blankNode, not a '
        'literal',
      );
    }
    ctx.fail(pos, 'String literals are not permitted in $slot position');
  }

  // Blank node in `predicate` slot.
  if (cu == 0x5F && pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x3A) {
    ctx.fail(
      pos,
      'Blank nodes are not permitted in $slot position; expected <IRIREF>',
    );
  }

  // Annotation `{| ... |}`, blank-node property list `[...]`, collection `(...)`.
  if (cu == 0x7B && pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x7C) {
    ctx.fail(
      pos,
      'Annotation syntax "{| ... |}" is not permitted in $formatName',
    );
  }
  if (cu == 0x5B) {
    ctx.fail(
      pos,
      'Blank-node property lists "[...]" are not permitted in $formatName',
    );
  }
  if (cu == 0x28) {
    ctx.fail(
      pos,
      'RDF collection lists "(...)" are not permitted in $formatName',
    );
  }

  // Colon after blank node (`_:abc:def`) or prefixed name (`:x` / `ex:x`).
  if (cu == 0x3A) {
    ctx.fail(
      pos,
      '":" is not permitted inside blank node labels, and prefixed names are '
      'not supported in $formatName',
    );
  }

  // Turtle predicate `a` shorthand.
  if ((slot == 'predicate' || slot == 'tripleTerm predicate') &&
      _matchesKeywordIgnoreCase(input, pos, lineEnd, 'a') &&
      cu == 0x61) {
    ctx.fail(
      pos,
      'Predicate shorthand "a" is not permitted in $formatName; write '
      '<http://www.w3.org/1999/02/22-rdf-syntax-ns#type>',
    );
  }

  // Unquoted numeric or boolean literals in object slot.
  if (slot == 'object' || slot == 'tripleTerm object') {
    if ((cu >= 0x30 && cu <= 0x39) || cu == 0x2B || cu == 0x2D) {
      ctx.fail(
        pos,
        'Unquoted numeric literals are not permitted in $formatName; use a '
        'typed string literal such as "1"^^<http://www.w3.org/2001/XMLSchema#integer>',
      );
    }
    if (_matchesKeywordIgnoreCase(input, pos, lineEnd, 'true') ||
        _matchesKeywordIgnoreCase(input, pos, lineEnd, 'false')) {
      ctx.fail(
        pos,
        'Unquoted boolean literals are not permitted in $formatName; use '
        '"true"^^<http://www.w3.org/2001/XMLSchema#boolean>',
      );
    }
  }

  ctx.fail(pos, 'Unexpected token in $slot position');
}

Never _failExpectedTripleTermClose(
  LineDiagnosticContext ctx,
  int pos,
  String formatName,
) {
  final input = ctx.input;
  final lineEnd = ctx.lineEnd;
  if (pos < lineEnd) {
    final cu = input.codeUnitAt(pos);
    if (cu == 0x7B && pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x7C) {
      ctx.fail(
        pos,
        'Annotation syntax "{| ... |}" is not permitted inside triple terms '
        'in $formatName',
      );
    }
    if (cu == 0x3A) {
      ctx.fail(
        pos,
        '":" is not permitted inside blank node labels in $formatName',
      );
    }
  }
  ctx.fail(pos, 'Expected ")>>" to close triple term');
}

Never _failExpectedTerminatingDot(
  LineDiagnosticContext ctx,
  int pos, {
  required bool allowGraphLabel,
  required bool hasGraphName,
  required String formatName,
}) {
  final input = ctx.input;
  final lineEnd = ctx.lineEnd;
  if (pos >= lineEnd) {
    ctx.fail(pos, 'Expected terminating "." before end of line');
  }
  final cu = input.codeUnitAt(pos);
  if (cu == 0x3B) {
    ctx.fail(
      pos,
      'Predicate-object list separator ";" is not permitted in $formatName',
    );
  }
  if (cu == 0x2C) {
    ctx.fail(pos, 'Object list separator "," is not permitted in $formatName');
  }
  if (cu == 0x7B && pos + 1 < lineEnd && input.codeUnitAt(pos + 1) == 0x7C) {
    ctx.fail(
      pos,
      'Annotation syntax "{| ... |}" is not permitted in $formatName',
    );
  }
  if (cu == 0x3A) {
    ctx.fail(
      pos,
      '":" is not permitted inside blank node labels, and prefixed names are '
      'not supported in $formatName',
    );
  }
  if (allowGraphLabel && hasGraphName) {
    ctx.fail(
      pos,
      'Expected terminating "." after graph label (N-Quads statements have at '
      'most four terms)',
    );
  }
  ctx.fail(pos, 'Expected terminating "." at end of $formatName statement');
}

bool _startsWithAscii(String input, int pos, String target) {
  for (var i = 0; i < target.length; i++) {
    if (input.codeUnitAt(pos + i) != target.codeUnitAt(i)) {
      return false;
    }
  }
  return true;
}

bool _startsWithAsciiIgnoreCase(
  String input,
  int pos,
  int lineEnd,
  String lowerTarget,
) {
  if (pos + lowerTarget.length > lineEnd) {
    return false;
  }
  for (var i = 0; i < lowerTarget.length; i++) {
    var cu = input.codeUnitAt(pos + i);
    if (cu >= 0x41 && cu <= 0x5A) {
      cu |= 0x20;
    }
    if (cu != lowerTarget.codeUnitAt(i)) {
      return false;
    }
  }
  return true;
}

bool _matchesKeywordIgnoreCase(
  String input,
  int pos,
  int lineEnd,
  String lowerKeyword,
) {
  if (!_startsWithAsciiIgnoreCase(input, pos, lineEnd, lowerKeyword)) {
    return false;
  }
  final after = pos + lowerKeyword.length;
  if (after >= lineEnd) {
    return true;
  }
  final nextCu = input.codeUnitAt(after);
  final isIdent =
      (nextCu >= 0x30 && nextCu <= 0x39) ||
      (nextCu >= 0x41 && nextCu <= 0x5A) ||
      (nextCu >= 0x61 && nextCu <= 0x7A) ||
      nextCu == 0x5F ||
      nextCu == 0x2D;
  return !isIdent;
}

/// Line-buffering [StringConversionSink] that processes arbitrary UTF-16
/// stream chunks (`\r\n`, surrogate pairs, `\UXXXXXXXX` escapes, and trailing
/// non-EOL fragments) using a shared per-stream blank-node and intern scope.
final class LineBufferingStringSink extends StringConversionSinkBase {
  final bool _allowGraphLabel;
  final int _maxTripleTermDepth;
  final int _maxLineLength;
  final StatementSink _onStatement;
  final void Function() _onDone;

  final StringBuffer _pending = StringBuffer();
  final Map<String, BlankNode> _bnodeLabels = <String, BlankNode>{};
  final CodecTermPool _pool = CodecTermPool();

  int _lineNumber = 1;
  int _lineStartOffset = 0;
  bool _lastWasCr = false;
  bool _closed = false;

  /// Creates a [LineBufferingStringSink] forwarding complete reassembled lines
  /// to [parseAssembledLine] and invoking [_onDone] idempotently on stream
  /// completion.
  LineBufferingStringSink({
    required this._allowGraphLabel,
    required this._maxTripleTermDepth,
    required this._maxLineLength,
    required this._onStatement,
    required this._onDone,
  });

  @override
  void addSlice(String str, int start, int end, bool isLast) {
    if (_closed) {
      throw StateError('Sink has already been closed.');
    }
    final actualEnd = RangeError.checkValidRange(start, end, str.length);
    var cur = start;

    if (cur < actualEnd && _lastWasCr) {
      _lastWasCr = false;
      if (str.codeUnitAt(cur) == 0x0A) {
        // Second half of `\r\n` split across chunk boundary: line was already
        // incremented on `\r`, so advance `_lineStartOffset` by +1 (`+2` total
        // for `\r\n`).
        cur++;
        _lineStartOffset++;
      }
    }

    while (cur < actualEnd) {
      final remainingAllowed = _maxLineLength - _pending.length;
      final scanLimit = (cur + remainingAllowed) < actualEnd
          ? (cur + remainingAllowed)
          : actualEnd;
      var scan = cur;
      while (scan < scanLimit) {
        final cu = str.codeUnitAt(scan);
        if (cu == 0x0A || cu == 0x0D) {
          break;
        }
        scan++;
      }

      // Enforce `maxLineLength` *before* appending to `_pending`.
      if (scan == cur + remainingAllowed && scan < actualEnd) {
        final nextCu = str.codeUnitAt(scan);
        if (nextCu != 0x0A && nextCu != 0x0D) {
          final preview = _pending.isNotEmpty
              ? _pending.toString()
              : str.substring(cur, scan);
          throw buildLineFormatException(
            'Line exceeds maxLineLength ($_maxLineLength UTF-16 code units)',
            preview,
            0,
            preview.length,
            line: _lineNumber,
            column: _maxLineLength + 1,
            documentOffset: _lineStartOffset + _maxLineLength,
            localFailureOffset: preview.length,
          );
        }
      }

      if (scan < actualEnd) {
        // Found EOL (`\r` or `\n`) at `scan`.
        final int lineLen;
        if (_pending.isEmpty) {
          lineLen = scan - cur;
          parseAssembledLine(
            str,
            cur,
            scan,
            line: _lineNumber,
            lineStartDocumentOffset: _lineStartOffset,
            allowGraphLabel: _allowGraphLabel,
            maxTripleTermDepth: _maxTripleTermDepth,
            bnodeLabels: _bnodeLabels,
            pool: _pool,
            onStatement: _onStatement,
          );
        } else {
          if (scan > cur) {
            _pending.write(str.substring(cur, scan));
          }
          final assembled = _pending.toString();
          _pending.clear();
          lineLen = assembled.length;
          parseAssembledLine(
            assembled,
            0,
            lineLen,
            line: _lineNumber,
            lineStartDocumentOffset: _lineStartOffset,
            allowGraphLabel: _allowGraphLabel,
            maxTripleTermDepth: _maxTripleTermDepth,
            bnodeLabels: _bnodeLabels,
            pool: _pool,
            onStatement: _onStatement,
          );
        }

        final eolCu = str.codeUnitAt(scan);
        if (eolCu == 0x0D) {
          if (scan + 1 < actualEnd) {
            if (str.codeUnitAt(scan + 1) == 0x0A) {
              cur = scan + 2;
              _lineStartOffset += lineLen + 2;
              _lineNumber++;
            } else {
              cur = scan + 1;
              _lineStartOffset += lineLen + 1;
              _lineNumber++;
            }
          } else {
            cur = actualEnd;
            _lineStartOffset += lineLen + 1;
            _lineNumber++;
            _lastWasCr = true;
          }
        } else {
          cur = scan + 1;
          _lineStartOffset += lineLen + 1;
          _lineNumber++;
        }
      } else {
        // No EOL in `str[cur..actualEnd)`; buffer trailing incomplete line.
        _pending.write(
          cur == 0 && actualEnd == str.length
              ? str
              : str.substring(cur, actualEnd),
        );
        cur = actualEnd;
      }
    }

    if (isLast) {
      close();
    }
  }

  @override
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;

    if (_pending.isNotEmpty) {
      final tail = _pending.toString();
      _pending.clear();
      parseAssembledLine(
        tail,
        0,
        tail.length,
        line: _lineNumber,
        lineStartDocumentOffset: _lineStartOffset,
        allowGraphLabel: _allowGraphLabel,
        maxTripleTermDepth: _maxTripleTermDepth,
        bnodeLabels: _bnodeLabels,
        pool: _pool,
        onStatement: _onStatement,
      );
    }

    _onDone();
  }
}
