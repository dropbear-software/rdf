import 'dart:convert';
import 'dart:math' show min;

import 'package:iri/iri.dart';
import 'package:xsd/xsd.dart' show XsdIris;

import '../diagnostics.dart';
import '../model.dart';
import '../vocab/iris.dart';
import '../vocab/rdf_vocab.dart';
import '../vocab/xsd_vocab.dart';
import 'char_classes.dart';
import 'lexical.dart';

/// Upper cap (`256 Mi` UTF-16 code units) on cumulative uninterned IRI strings
/// expanded via `@prefix` / `PREFIX` or `@base` / `BASE` within a single decode
/// session.
const int _kMaxCumulativeExpandedIriUnitsCap = 268435456;

final Literal _kTrueLiteral = Literal.typed('true', Xsd.boolean);
final Literal _kFalseLiteral = Literal.typed('false', Xsd.boolean);

/// Validates Turtle and TriG decoder configuration bounds at runtime (including
/// release builds where `assert` statements are disabled).
void validateBlockDecoderBounds({
  required int maxNestingDepth,
  required int maxInputLength,
  required int maxDecodedIriLength,
}) {
  if (maxNestingDepth < 0) {
    throw RangeError.value(
      maxNestingDepth,
      'maxNestingDepth',
      'Must be non-negative',
    );
  }
  if (maxInputLength <= 0) {
    throw RangeError.value(
      maxInputLength,
      'maxInputLength',
      'Must be greater than zero',
    );
  }
  if (maxDecodedIriLength <= 0) {
    throw RangeError.value(
      maxDecodedIriLength,
      'maxDecodedIriLength',
      'Must be greater than zero',
    );
  }
}

enum _Phase {
  statementStart,
  afterOptionalPListSubject,
  expectVerbRequired,
  expectObject,
  afterObjectAnnotation,
  collectionItem,
  reifiedSubject,
  reifiedVerb,
  reifiedObject,
  reifiedReifierOrClose,
  tripleTermSubject,
  tripleTermVerb,
  tripleTermObject,
  tripleTermClose,
}

enum _ReturnSlot {
  topBnodePListSubject,
  topReifiedSubject,
  topRequiredSubject,
  object,
  collectionItem,
  rtSubject,
  rtObject,
  ttObject,
}

sealed class _ParserFrame {}

sealed class _PredicateListFrame extends _ParserFrame {
  final RdfSubject subject;
  IriTerm? predicate;
  TripleTerm? tripleTerm;
  RdfSubject? pendingReifier;

  _PredicateListFrame(this.subject);
}

final class _BlankNodePropertyListFrame extends _PredicateListFrame {
  final _ReturnSlot returnSlot;

  _BlankNodePropertyListFrame(BlankNode super.subject, this.returnSlot);
}

final class _AnnotationBlockFrame extends _PredicateListFrame {
  _AnnotationBlockFrame(super.subject);
}

final class _CollectionFrame extends _ParserFrame {
  final BlankNode headNode = BlankNode();
  BlankNode? prevCell;
  final _ReturnSlot returnSlot;

  _CollectionFrame(this.returnSlot);
}

final class _ReifiedTripleFrame extends _ParserFrame {
  final _ReturnSlot returnSlot;
  RdfSubject? rtSubject;
  IriTerm? rtVerb;
  RdfTerm? rtObject;
  RdfSubject? reifier;

  _ReifiedTripleFrame(this.returnSlot);
}

final class _TripleTermFrame extends _ParserFrame {
  final _ReturnSlot returnSlot;
  RdfSubject? ttSubject;
  IriTerm? ttVerb;
  RdfTerm? ttObject;

  _TripleTermFrame(this.returnSlot);
}

/// Parses a complete synchronous [input] document as W3C RDF 1.2 Turtle
/// (`allowGraphBlocks == false`) or TriG (`allowGraphBlocks == true`) in `O(1)`
/// Dart call-stack space, invoking [onStatement] for every asserted triple or
/// quad.
void parseTurtleOrTrigDocument(
  String input, {
  required bool allowGraphBlocks,
  required Iri? initialBaseIri,
  required int maxNestingDepth,
  required int maxInputLength,
  required int maxDecodedIriLength,
  required StatementSink onStatement,
}) {
  final ctx = DocumentDiagnosticContext(input);
  final len = input.length;
  if (len > maxInputLength) {
    ctx.fail(
      maxInputLength,
      'Document length ($len) exceeds maxInputLength '
      '($maxInputLength UTF-16 code units)',
    );
  }

  final badSurrogate = findUnpairedSurrogateOffset(input, 0, len);
  if (badSurrogate >= 0) {
    ctx.fail(badSurrogate, 'Unpaired UTF-16 surrogate in RDF document');
  }
  if (len == 0) {
    return;
  }

  final formatName = allowGraphBlocks ? 'TriG' : 'Turtle';
  var expandedIriUnitsRemaining = min(
    maxInputLength * 4,
    _kMaxCumulativeExpandedIriUnitsCap,
  );
  var currentBaseIri = initialBaseIri;
  final namespaces = <String, IriTerm>{};
  final bnodeLabels = <String, BlankNode>{};
  final pool = CodecTermPool();
  final stack = <_ParserFrame>[];

  RdfSubject? activeGraph;
  var inWrappedGraph = false;

  RdfSubject? topSubject;
  IriTerm? topPredicate;
  TripleTerm? topTripleTerm;
  RdfSubject? topPendingReifier;

  var pos = 0;
  var phase = _Phase.statementStart;

  void chargeExpandedIri(int charCount, int tokenOffset) {
    expandedIriUnitsRemaining -= charCount;
    if (expandedIriUnitsRemaining < 0) {
      ctx.fail(
        tokenOffset,
        'Cumulative expanded IRI output exceeds session quota',
      );
    }
  }

  IriTerm scanIriRefAt(int startOffset, {required bool intern}) {
    final res = scanIriTermWithBase(
      input,
      startOffset,
      len,
      pool,
      ctx,
      baseIri: currentBaseIri,
      maxDecodedIriLength: maxDecodedIriLength,
      intern: intern,
    );
    if (res.allocatedNewString) {
      chargeExpandedIri(res.term.value.length, startOffset);
    }
    pos = res.nextPos;
    return res.term;
  }

  IriTerm scanPrefixedNameAt(int startOffset, {required bool intern}) {
    final pfx = scanPnPrefix(input, startOffset, len, ctx);
    final nsTerm = namespaces[pfx.prefix];
    if (nsTerm == null) {
      ctx.fail(
        startOffset,
        'Undeclared namespace prefix "${pfx.prefix}:" in $formatName',
      );
    }
    final loc = scanPnLocal(input, pfx.nextPos, len, ctx);
    pos = loc.nextPos;
    if (loc.local.isEmpty) {
      return nsTerm;
    }

    final expandedLen = nsTerm.value.length + loc.local.length;
    if (expandedLen > maxDecodedIriLength) {
      ctx.fail(
        startOffset,
        'Expanded prefixed name length ($expandedLen) exceeds '
        'maxDecodedIriLength ($maxDecodedIriLength)',
      );
    }

    final expanded = nsTerm.value + loc.local;
    if (intern) {
      final cached = pool.lookupIri(expanded);
      if (cached != null) {
        return cached;
      }
    } else {
      chargeExpandedIri(expandedLen, startOffset);
    }

    final IriTerm parsed;
    try {
      parsed = IriTerm.parse(expanded);
    } on FormatException catch (e) {
      ctx.fail(
        startOffset,
        'Expanded prefixed name produces invalid IRI: '
        '${_stripOffsetSuffix(e.message)}',
      );
    }
    if (intern) {
      pool.storeIri(expanded, parsed);
    }
    return parsed;
  }

  BlankNode scanLabeledBlankNodeAt(int startOffset) {
    final bnode = scanBlankNodeLabel(input, startOffset, len, ctx);
    pos = bnode.nextPos;
    return bnodeLabels.putIfAbsent(bnode.label, () => BlankNode(bnode.label));
  }

  Literal scanStringAndSuffixAt(int startOffset) {
    final quoteCu = input.codeUnitAt(startOffset);
    final isLong =
        startOffset + 2 < len &&
        input.codeUnitAt(startOffset + 1) == quoteCu &&
        input.codeUnitAt(startOffset + 2) == quoteCu;
    final strRes = isLong
        ? scanLongQuotedString(input, startOffset, len, quoteCu, ctx)
        : scanShortQuotedString(input, startOffset, len, quoteCu, ctx);
    final cur = _skipWsAndComments(input, strRes.nextPos, len);
    if (cur < len) {
      final nextCu = input.codeUnitAt(cur);
      if (nextCu == 0x5E) {
        // `'^^' iri`
        if (cur + 1 >= len || input.codeUnitAt(cur + 1) != 0x5E) {
          ctx.fail(cur, 'Expected "^^" before literal datatype IRI');
        }
        final dtPos = _skipWsAndComments(input, cur + 2, len);
        if (dtPos >= len) {
          ctx.fail(dtPos, 'Expected datatype IRI after "^^"');
        }
        final dtCu = input.codeUnitAt(dtPos);
        final IriTerm dtTerm;
        if (dtCu == 0x3C) {
          dtTerm = scanIriRefAt(dtPos, intern: true);
        } else {
          dtTerm = scanPrefixedNameAt(dtPos, intern: true);
        }
        final dtVal = dtTerm.value;
        if (dtVal == RdfIris.langString || dtVal == RdfIris.dirLangString) {
          ctx.fail(
            dtPos,
            'Literal cannot specify <$dtVal> via "^^" without a language tag; '
            'use @lang or @lang--dir syntax instead',
          );
        }
        if (identical(dtTerm, kXsdStringIri) || dtVal == XsdIris.string) {
          return Literal.string(strRes.value);
        }
        return Literal.typed(strRes.value, dtTerm);
      }
      if (nextCu == 0x40) {
        final langDir = scanLangDir(input, cur, len, pool, ctx);
        pos = langDir.nextPos;
        return Literal.lang(
          strRes.value,
          langDir.language,
          langDir.baseDirection,
        );
      }
    }
    pos = strRes.nextPos;
    return Literal.string(strRes.value);
  }

  void pushContainer(_ParserFrame frame, int openOffset) {
    if (stack.length >= maxNestingDepth) {
      ctx.fail(openOffset, 'Exceeded maxNestingDepth ($maxNestingDepth)');
    }
    stack.add(frame);
  }

  void deliverTerm(RdfTerm term, _ReturnSlot slot) {
    switch (slot) {
      case _ReturnSlot.topBnodePListSubject:
      case _ReturnSlot.topReifiedSubject:
        topSubject = term as RdfSubject;
        phase = _Phase.afterOptionalPListSubject;
      case _ReturnSlot.topRequiredSubject:
        topSubject = term as RdfSubject;
        phase = _Phase.expectVerbRequired;
      case _ReturnSlot.object:
        if (stack.isEmpty) {
          final s = topSubject!;
          final p = topPredicate!;
          onStatement(s, p, term, activeGraph);
          topTripleTerm = TripleTerm(Triple(s, p, term));
          topPendingReifier = null;
        } else {
          final plist = stack.last as _PredicateListFrame;
          final s = plist.subject;
          final p = plist.predicate!;
          onStatement(s, p, term, activeGraph);
          plist.tripleTerm = TripleTerm(Triple(s, p, term));
          plist.pendingReifier = null;
        }
        phase = _Phase.afterObjectAnnotation;
      case _ReturnSlot.collectionItem:
        final col = stack.last as _CollectionFrame;
        if (col.prevCell == null) {
          onStatement(col.headNode, Rdf.first, term, activeGraph);
          col.prevCell = col.headNode;
        } else {
          final cell = BlankNode();
          onStatement(col.prevCell!, Rdf.rest, cell, activeGraph);
          onStatement(cell, Rdf.first, term, activeGraph);
          col.prevCell = cell;
        }
        phase = _Phase.collectionItem;
      case _ReturnSlot.rtSubject:
        (stack.last as _ReifiedTripleFrame).rtSubject = term as RdfSubject;
        phase = _Phase.reifiedVerb;
      case _ReturnSlot.rtObject:
        (stack.last as _ReifiedTripleFrame).rtObject = term;
        phase = _Phase.reifiedReifierOrClose;
      case _ReturnSlot.ttObject:
        (stack.last as _TripleTermFrame).ttObject = term;
        phase = _Phase.tripleTermClose;
    }
  }

  void resetTopLevelStatement() {
    topSubject = null;
    topPredicate = null;
    topTripleTerm = null;
    topPendingReifier = null;
  }

  void parseVersionSpecifier({required bool requireTrailingDot}) {
    pos = _skipWsAndComments(input, pos, len);
    if (pos >= len) {
      ctx.fail(pos, 'Expected version specifier string ("..." or \'...\')');
    }
    final qCu = input.codeUnitAt(pos);
    if (qCu != 0x22 && qCu != 0x27) {
      ctx.fail(
        pos,
        'Version directive requires a single-line string literal '
        '("..." or \'...\')',
      );
    }
    if (pos + 2 < len &&
        input.codeUnitAt(pos + 1) == qCu &&
        input.codeUnitAt(pos + 2) == qCu) {
      ctx.fail(
        pos,
        'Triple-quoted strings are not permitted in @version / VERSION '
        'directive',
      );
    }
    final spec = scanShortQuotedString(input, pos, len, qCu, ctx);
    pos = spec.nextPos;
    if (requireTrailingDot) {
      pos = _skipWsAndComments(input, pos, len);
      if (pos >= len || input.codeUnitAt(pos) != 0x2E) {
        ctx.fail(pos, 'Expected "." after @version directive');
      }
      pos++;
    }
  }

  void parsePrefixDirective({required bool requireTrailingDot}) {
    pos = _skipWsAndComments(input, pos, len);
    final pfx = scanPnPrefix(input, pos, len, ctx);
    pos = _skipWsAndComments(input, pfx.nextPos, len);
    if (pos >= len || input.codeUnitAt(pos) != 0x3C) {
      ctx.fail(pos, 'Expected <IRIREF> namespace in prefix directive');
    }
    final nsTerm = scanIriRefAt(pos, intern: false);
    namespaces[pfx.prefix] = nsTerm;
    if (requireTrailingDot) {
      pos = _skipWsAndComments(input, pos, len);
      if (pos >= len || input.codeUnitAt(pos) != 0x2E) {
        ctx.fail(pos, 'Expected "." after @prefix directive');
      }
      pos++;
    }
  }

  void parseBaseDirective({required bool requireTrailingDot}) {
    pos = _skipWsAndComments(input, pos, len);
    if (pos >= len || input.codeUnitAt(pos) != 0x3C) {
      ctx.fail(pos, 'Expected <IRIREF> in base directive');
    }
    final baseTerm = scanIriRefAt(pos, intern: false);
    currentBaseIri = baseTerm.iri;
    if (requireTrailingDot) {
      pos = _skipWsAndComments(input, pos, len);
      if (pos >= len || input.codeUnitAt(pos) != 0x2E) {
        ctx.fail(pos, 'Expected "." after @base directive');
      }
      pos++;
    }
  }

  Never failUnexpectedIdentifier(int startOffset, int prefixEnd, String slot) {
    if (startOffset == 0 && input.codeUnitAt(0) == 0xFEFF) {
      ctx.fail(
        0,
        'Leading U+FEFF byte-order mark (BOM) is not whitespace in W3C '
        '$formatName; strip U+FEFF or decode bytes via utf8.decoder',
      );
    }
    if (prefixEnd < len && input.codeUnitAt(prefixEnd) == 0x2E) {
      ctx.fail(prefixEnd, 'Prefix name cannot end with "."');
    }
    ctx.fail(startOffset, 'Unexpected bareword token in $slot position');
  }

  IriTerm parseVerbAt(int startOffset) {
    final cu = input.codeUnitAt(startOffset);
    if (cu == 0x3C) {
      if (startOffset + 1 < len && input.codeUnitAt(startOffset + 1) == 0x3C) {
        ctx.fail(
          startOffset,
          'Reified triples and triple terms are not permitted in predicate '
          'position',
        );
      }
      return scanIriRefAt(startOffset, intern: true);
    }
    if (cu == 0x3A) {
      return scanPrefixedNameAt(startOffset, intern: true);
    }
    final prefixEnd = scanMaximalPnPrefixEnd(input, startOffset, len);
    if (prefixEnd > 0) {
      if (prefixEnd < len && input.codeUnitAt(prefixEnd) == 0x3A) {
        return scanPrefixedNameAt(startOffset, intern: true);
      }
      if (prefixEnd - startOffset == 1 && cu == 0x61) {
        // Case-sensitive `'a'` (`rdf:type`).
        pos = prefixEnd;
        return Rdf.type;
      }
      failUnexpectedIdentifier(startOffset, prefixEnd, 'predicate');
    }
    ctx.fail(startOffset, 'Expected predicate IRI or "a"');
  }

  RdfSubject parseSimpleSubjectOrBnodeAt(
    int startOffset, {
    required String slot,
    required bool internIri,
  }) {
    final cu = input.codeUnitAt(startOffset);
    if (cu == 0x3C) {
      if (startOffset + 1 < len && input.codeUnitAt(startOffset + 1) == 0x3C) {
        ctx.fail(startOffset, 'Unexpected "<<" in $slot position');
      }
      return scanIriRefAt(startOffset, intern: internIri);
    }
    if (cu == 0x5F &&
        startOffset + 1 < len &&
        input.codeUnitAt(startOffset + 1) == 0x3A) {
      return scanLabeledBlankNodeAt(startOffset);
    }
    if (cu == 0x5B) {
      final afterOpen = _skipWsAndComments(input, startOffset + 1, len);
      if (afterOpen < len && input.codeUnitAt(afterOpen) == 0x5D) {
        pos = afterOpen + 1;
        return BlankNode();
      }
      ctx.fail(
        startOffset,
        'Blank-node property list "[ ... ]" is not permitted in $slot position',
      );
    }
    if (cu == 0x3A) {
      return scanPrefixedNameAt(startOffset, intern: internIri);
    }
    final prefixEnd = scanMaximalPnPrefixEnd(input, startOffset, len);
    if (prefixEnd > 0) {
      if (prefixEnd < len && input.codeUnitAt(prefixEnd) == 0x3A) {
        return scanPrefixedNameAt(startOffset, intern: internIri);
      }
      failUnexpectedIdentifier(startOffset, prefixEnd, slot);
    }
    ctx.fail(startOffset, 'Expected IRI or blank node in $slot position');
  }

  void parseObjectOrContainer(
    _ReturnSlot targetSlot, {
    required String slotLabel,
    bool allowContainers = true,
    bool allowReifiedTriple = true,
  }) {
    pos = _skipWsAndComments(input, pos, len);
    if (pos >= len) {
      ctx.fail(pos, 'Unexpected end of document; expected $slotLabel');
    }
    final cu = input.codeUnitAt(pos);

    // `<IRIREF>`, `<<( ... )>>`, or `<< ... >>`.
    if (cu == 0x3C) {
      if (pos + 1 < len && input.codeUnitAt(pos + 1) == 0x3C) {
        if (pos + 2 < len && input.codeUnitAt(pos + 2) == 0x28) {
          pushContainer(_TripleTermFrame(targetSlot), pos);
          pos += 3;
          phase = _Phase.tripleTermSubject;
          return;
        }
        if (!allowReifiedTriple) {
          ctx.fail(
            pos,
            'Reified triples "<< ... >>" are not permitted in $slotLabel '
            'position',
          );
        }
        pushContainer(_ReifiedTripleFrame(targetSlot), pos);
        pos += 2;
        phase = _Phase.reifiedSubject;
        return;
      }
      final iri = scanIriRefAt(pos, intern: false);
      deliverTerm(iri, targetSlot);
      return;
    }

    // `_:label` blank node.
    if (cu == 0x5F && pos + 1 < len && input.codeUnitAt(pos + 1) == 0x3A) {
      final bnode = scanLabeledBlankNodeAt(pos);
      deliverTerm(bnode, targetSlot);
      return;
    }

    // `[]` (`ANON`) or `[ predicateObjectList ]`.
    if (cu == 0x5B) {
      final afterOpen = _skipWsAndComments(input, pos + 1, len);
      if (afterOpen < len && input.codeUnitAt(afterOpen) == 0x5D) {
        pos = afterOpen + 1;
        deliverTerm(BlankNode(), targetSlot);
        return;
      }
      if (!allowContainers) {
        ctx.fail(
          pos,
          'Blank-node property list "[ ... ]" is not permitted in $slotLabel '
          'position',
        );
      }
      pushContainer(_BlankNodePropertyListFrame(BlankNode(), targetSlot), pos);
      pos++;
      phase = _Phase.expectVerbRequired;
      return;
    }

    // `()` (`Rdf.nil`) or `( item+ )`.
    if (cu == 0x28) {
      if (!allowContainers) {
        ctx.fail(
          pos,
          'Collections "( ... )" are not permitted in $slotLabel position',
        );
      }
      final afterOpen = _skipWsAndComments(input, pos + 1, len);
      if (afterOpen < len && input.codeUnitAt(afterOpen) == 0x29) {
        pos = afterOpen + 1;
        deliverTerm(Rdf.nil, targetSlot);
        return;
      }
      pushContainer(_CollectionFrame(targetSlot), pos);
      pos++;
      phase = _Phase.collectionItem;
      return;
    }

    // Quoted string literal (`"..."`, `'...'`, `"""..."""`, `'''...'''`).
    if (cu == 0x22 || cu == 0x27) {
      final lit = scanStringAndSuffixAt(pos);
      deliverTerm(lit, targetSlot);
      return;
    }

    // Numeric literal (`[+-0-9.]`).
    if ((cu >= 0x30 && cu <= 0x39) || cu == 0x2B || cu == 0x2D || cu == 0x2E) {
      final numRes = scanNumericLiteral(input, pos, len, ctx);
      pos = numRes.nextPos;
      deliverTerm(numRes.literal, targetSlot);
      return;
    }

    // `:local` (`PNAME_NS` / `PNAME_LN`).
    if (cu == 0x3A) {
      final iri = scanPrefixedNameAt(pos, intern: false);
      deliverTerm(iri, targetSlot);
      return;
    }

    // `PN_CHARS_BASE`: maximal-munch `PN_PREFIX` vs. `'true'` / `'false'`.
    final prefixEnd = scanMaximalPnPrefixEnd(input, pos, len);
    if (prefixEnd > 0) {
      if (prefixEnd < len && input.codeUnitAt(prefixEnd) == 0x3A) {
        final iri = scanPrefixedNameAt(pos, intern: false);
        deliverTerm(iri, targetSlot);
        return;
      }
      final spanLen = prefixEnd - pos;
      if (spanLen == 4 && _equalsAscii(input, pos, 'true')) {
        pos = prefixEnd;
        deliverTerm(_kTrueLiteral, targetSlot);
        return;
      }
      if (spanLen == 5 && _equalsAscii(input, pos, 'false')) {
        pos = prefixEnd;
        deliverTerm(_kFalseLiteral, targetSlot);
        return;
      }
      failUnexpectedIdentifier(pos, prefixEnd, slotLabel);
    }

    ctx.fail(pos, 'Unexpected token in $slotLabel position');
  }

  while (true) {
    switch (phase) {
      case _Phase.statementStart:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          if (inWrappedGraph) {
            ctx.fail(
              pos,
              'Unclosed TriG graph block; expected "}" before end of document',
            );
          }
          return;
        }

        final cu = input.codeUnitAt(pos);

        // Closing `}` of a TriG `{ ... }` block.
        if (cu == 0x7D) {
          if (!inWrappedGraph) {
            ctx.fail(pos, 'Unexpected "}" outside graph block');
          }
          pos++;
          inWrappedGraph = false;
          activeGraph = null;
          continue;
        }

        // `@prefix`, `@base`, `@version` directives.
        if (cu == 0x40) {
          if (inWrappedGraph) {
            ctx.fail(
              pos,
              'Directives are not permitted inside TriG "{ ... }" graph blocks',
            );
          }
          if (_matchesAtDirective(input, pos, len, '@prefix')) {
            pos += 7;
            parsePrefixDirective(requireTrailingDot: true);
            continue;
          }
          if (_matchesAtDirective(input, pos, len, '@base')) {
            pos += 5;
            parseBaseDirective(requireTrailingDot: true);
            continue;
          }
          if (_matchesAtDirective(input, pos, len, '@version')) {
            pos += 8;
            parseVersionSpecifier(requireTrailingDot: true);
            continue;
          }
          ctx.fail(
            pos,
            'Unknown "@" directive in $formatName; expected @prefix, @base, '
            'or @version',
          );
        }

        // Bare `{` default-graph block in TriG (ruling out `{|`).
        if (cu == 0x7B) {
          if (pos + 1 < len && input.codeUnitAt(pos + 1) == 0x7C) {
            ctx.fail(
              pos,
              'Unexpected "{|" annotation block at statement start',
            );
          }
          if (!allowGraphBlocks) {
            ctx.fail(
              pos,
              'Graph blocks "{ ... }" are not permitted in Turtle; use TriG',
            );
          }
          if (inWrappedGraph) {
            ctx.fail(
              pos,
              'Nested "{ ... }" graph blocks are not permitted in TriG',
            );
          }
          pos++;
          inWrappedGraph = true;
          activeGraph = null;
          continue;
        }

        // `<<` (`reifiedTriple`) vs disallowed `<<(` (`tripleTerm`) at subject.
        if (cu == 0x3C) {
          if (pos + 1 < len && input.codeUnitAt(pos + 1) == 0x3C) {
            if (pos + 2 < len && input.codeUnitAt(pos + 2) == 0x28) {
              ctx.fail(
                pos,
                'Triple terms "<<( ... )>>" are only permitted in object '
                'position, not subject',
              );
            }
            pushContainer(
              _ReifiedTripleFrame(_ReturnSlot.topReifiedSubject),
              pos,
            );
            pos += 2;
            phase = _Phase.reifiedSubject;
            continue;
          }
          final iri = scanIriRefAt(pos, intern: false);
          if (allowGraphBlocks && !inWrappedGraph) {
            final next = _skipWsAndComments(input, pos, len);
            if (next < len &&
                input.codeUnitAt(next) == 0x7B &&
                !(next + 1 < len && input.codeUnitAt(next + 1) == 0x7C)) {
              activeGraph = iri;
              inWrappedGraph = true;
              pos = next + 1;
              continue;
            }
          }
          topSubject = iri;
          phase = _Phase.expectVerbRequired;
          continue;
        }

        // `_:label` (`BLANK_NODE_LABEL`) as subject or TriG graph name.
        if (cu == 0x5F && pos + 1 < len && input.codeUnitAt(pos + 1) == 0x3A) {
          final bnode = scanLabeledBlankNodeAt(pos);
          if (allowGraphBlocks && !inWrappedGraph) {
            final next = _skipWsAndComments(input, pos, len);
            if (next < len &&
                input.codeUnitAt(next) == 0x7B &&
                !(next + 1 < len && input.codeUnitAt(next + 1) == 0x7C)) {
              activeGraph = bnode;
              inWrappedGraph = true;
              pos = next + 1;
              continue;
            }
          }
          topSubject = bnode;
          phase = _Phase.expectVerbRequired;
          continue;
        }

        // `[]` (`ANON`) or `[ predicateObjectList ]`.
        if (cu == 0x5B) {
          final afterOpen = _skipWsAndComments(input, pos + 1, len);
          if (afterOpen < len && input.codeUnitAt(afterOpen) == 0x5D) {
            final anon = BlankNode();
            pos = afterOpen + 1;
            if (allowGraphBlocks && !inWrappedGraph) {
              final next = _skipWsAndComments(input, pos, len);
              if (next < len &&
                  input.codeUnitAt(next) == 0x7B &&
                  !(next + 1 < len && input.codeUnitAt(next + 1) == 0x7C)) {
                activeGraph = anon;
                inWrappedGraph = true;
                pos = next + 1;
                continue;
              }
            }
            topSubject = anon;
            phase = _Phase.expectVerbRequired;
            continue;
          }
          pushContainer(
            _BlankNodePropertyListFrame(
              BlankNode(),
              _ReturnSlot.topBnodePListSubject,
            ),
            pos,
          );
          pos++;
          phase = _Phase.expectVerbRequired;
          continue;
        }

        // `()` or `( item+ )` collection subject (`predicateObjectList` required).
        if (cu == 0x28) {
          final afterOpen = _skipWsAndComments(input, pos + 1, len);
          if (afterOpen < len && input.codeUnitAt(afterOpen) == 0x29) {
            pos = afterOpen + 1;
            topSubject = Rdf.nil;
            phase = _Phase.expectVerbRequired;
            continue;
          }
          pushContainer(_CollectionFrame(_ReturnSlot.topRequiredSubject), pos);
          pos++;
          phase = _Phase.collectionItem;
          continue;
        }

        // `:local` (`PrefixedName` with empty prefix) as subject or TriG graph.
        if (cu == 0x3A) {
          final iri = scanPrefixedNameAt(pos, intern: false);
          if (allowGraphBlocks && !inWrappedGraph) {
            final next = _skipWsAndComments(input, pos, len);
            if (next < len &&
                input.codeUnitAt(next) == 0x7B &&
                !(next + 1 < len && input.codeUnitAt(next + 1) == 0x7C)) {
              activeGraph = iri;
              inWrappedGraph = true;
              pos = next + 1;
              continue;
            }
          }
          topSubject = iri;
          phase = _Phase.expectVerbRequired;
          continue;
        }

        // `PN_CHARS_BASE`: maximal-munch `PN_PREFIX` vs `PREFIX`/`BASE`/`VERSION`/`GRAPH`.
        final prefixEnd = scanMaximalPnPrefixEnd(input, pos, len);
        if (prefixEnd > 0) {
          if (prefixEnd < len && input.codeUnitAt(prefixEnd) == 0x3A) {
            final iri = scanPrefixedNameAt(pos, intern: false);
            if (allowGraphBlocks && !inWrappedGraph) {
              final next = _skipWsAndComments(input, pos, len);
              if (next < len &&
                  input.codeUnitAt(next) == 0x7B &&
                  !(next + 1 < len && input.codeUnitAt(next + 1) == 0x7C)) {
                activeGraph = iri;
                inWrappedGraph = true;
                pos = next + 1;
                continue;
              }
            }
            topSubject = iri;
            phase = _Phase.expectVerbRequired;
            continue;
          }

          final spanLen = prefixEnd - pos;
          if (spanLen == 6 && _equalsAsciiIgnoreCase(input, pos, 'prefix')) {
            if (inWrappedGraph) {
              ctx.fail(
                pos,
                'PREFIX directive is not permitted inside TriG "{ ... }" '
                'graph blocks',
              );
            }
            pos = prefixEnd;
            parsePrefixDirective(requireTrailingDot: false);
            continue;
          }
          if (spanLen == 4 && _equalsAsciiIgnoreCase(input, pos, 'base')) {
            if (inWrappedGraph) {
              ctx.fail(
                pos,
                'BASE directive is not permitted inside TriG "{ ... }" '
                'graph blocks',
              );
            }
            pos = prefixEnd;
            parseBaseDirective(requireTrailingDot: false);
            continue;
          }
          if (spanLen == 7 && _equalsAsciiIgnoreCase(input, pos, 'version')) {
            if (inWrappedGraph) {
              ctx.fail(
                pos,
                'VERSION directive is not permitted inside TriG "{ ... }" '
                'graph blocks',
              );
            }
            pos = prefixEnd;
            parseVersionSpecifier(requireTrailingDot: false);
            continue;
          }
          if (spanLen == 5 && _equalsAsciiIgnoreCase(input, pos, 'graph')) {
            if (!allowGraphBlocks) {
              ctx.fail(
                pos,
                '"GRAPH" keyword is not permitted in Turtle; use TriG',
              );
            }
            if (inWrappedGraph) {
              ctx.fail(
                pos,
                'Nested "GRAPH" blocks are not permitted inside TriG '
                '"{ ... }" blocks',
              );
            }
            final labelPos = _skipWsAndComments(input, prefixEnd, len);
            if (labelPos >= len) {
              ctx.fail(labelPos, 'Expected graph name after "GRAPH"');
            }
            final graphLabel = parseSimpleSubjectOrBnodeAt(
              labelPos,
              slot: 'TriG GRAPH name',
              internIri: true,
            );
            final bracePos = _skipWsAndComments(input, pos, len);
            if (bracePos >= len ||
                input.codeUnitAt(bracePos) != 0x7B ||
                (bracePos + 1 < len &&
                    input.codeUnitAt(bracePos + 1) == 0x7C)) {
              ctx.fail(bracePos, 'Expected "{" after TriG GRAPH name');
            }
            activeGraph = graphLabel;
            inWrappedGraph = true;
            pos = bracePos + 1;
            continue;
          }

          failUnexpectedIdentifier(pos, prefixEnd, 'subject');
        }

        if (cu == 0x2E) {
          ctx.fail(pos, 'Unexpected "." at start of statement');
        }
        ctx.fail(pos, 'Unexpected token at start of $formatName statement');

      case _Phase.afterOptionalPListSubject:
        pos = _skipWsAndComments(input, pos, len);
        if (pos < len) {
          final cu = input.codeUnitAt(pos);
          if (cu == 0x2E) {
            pos++;
            resetTopLevelStatement();
            phase = _Phase.statementStart;
            continue;
          }
          if (inWrappedGraph && cu == 0x7D) {
            pos++;
            inWrappedGraph = false;
            activeGraph = null;
            resetTopLevelStatement();
            phase = _Phase.statementStart;
            continue;
          }
          if (!inWrappedGraph &&
              cu == 0x7B &&
              !(pos + 1 < len && input.codeUnitAt(pos + 1) == 0x7C)) {
            ctx.fail(
              pos,
              'Blank-node property list or reified triple cannot be used as '
              'a TriG graph name',
            );
          }
        }
        phase = _Phase.expectVerbRequired;

      case _Phase.expectVerbRequired:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          ctx.fail(pos, 'Unexpected end of document; expected predicate');
        }
        final verb = parseVerbAt(pos);
        if (stack.isEmpty) {
          topPredicate = verb;
        } else {
          (stack.last as _PredicateListFrame).predicate = verb;
        }
        phase = _Phase.expectObject;

      case _Phase.expectObject:
        parseObjectOrContainer(_ReturnSlot.object, slotLabel: 'object');

      case _Phase.afterObjectAnnotation:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          ctx.fail(pos, 'Unexpected end of document; expected "."');
        }
        final cu = input.codeUnitAt(pos);

        // `reifier ::= '~' (iri | BlankNode)?`
        if (cu == 0x7E) {
          pos = _skipWsAndComments(input, pos + 1, len);
          final RdfSubject reifierNode;
          if (pos < len && _startsReifierIdentifier(input, pos, len)) {
            reifierNode = parseSimpleSubjectOrBnodeAt(
              pos,
              slot: 'reifier',
              internIri: false,
            );
          } else {
            reifierNode = BlankNode();
          }

          if (stack.isEmpty) {
            onStatement(reifierNode, Rdf.reifies, topTripleTerm!, activeGraph);
            topPendingReifier = reifierNode;
          } else {
            final plist = stack.last as _PredicateListFrame;
            onStatement(
              reifierNode,
              Rdf.reifies,
              plist.tripleTerm!,
              activeGraph,
            );
            plist.pendingReifier = reifierNode;
          }
          continue;
        }

        // `annotationBlock ::= '{|' predicateObjectList '|}'`
        if (cu == 0x7B && pos + 1 < len && input.codeUnitAt(pos + 1) == 0x7C) {
          final RdfSubject blockSubject;
          if (stack.isEmpty) {
            if (topPendingReifier != null) {
              blockSubject = topPendingReifier!;
              topPendingReifier = null;
            } else {
              blockSubject = BlankNode();
              onStatement(
                blockSubject,
                Rdf.reifies,
                topTripleTerm!,
                activeGraph,
              );
            }
          } else {
            final plist = stack.last as _PredicateListFrame;
            if (plist.pendingReifier != null) {
              blockSubject = plist.pendingReifier!;
              plist.pendingReifier = null;
            } else {
              blockSubject = BlankNode();
              onStatement(
                blockSubject,
                Rdf.reifies,
                plist.tripleTerm!,
                activeGraph,
              );
            }
          }
          pushContainer(_AnnotationBlockFrame(blockSubject), pos);
          pos += 2;
          phase = _Phase.expectVerbRequired;
          continue;
        }

        // `','` -> next object in `objectList`.
        if (cu == 0x2C) {
          if (stack.isEmpty) {
            topTripleTerm = null;
            topPendingReifier = null;
          } else {
            final plist = stack.last as _PredicateListFrame;
            plist.tripleTerm = null;
            plist.pendingReifier = null;
          }
          pos++;
          phase = _Phase.expectObject;
          continue;
        }

        // `';'` -> one or more semicolons in `predicateObjectList`, optionally
        // followed immediately by the closing delimiter.
        if (cu == 0x3B) {
          if (stack.isEmpty) {
            topTripleTerm = null;
            topPendingReifier = null;
          } else {
            final plist = stack.last as _PredicateListFrame;
            plist.tripleTerm = null;
            plist.pendingReifier = null;
          }
          while (pos < len && input.codeUnitAt(pos) == 0x3B) {
            pos = _skipWsAndComments(input, pos + 1, len);
          }
          if (pos >= len) {
            ctx.fail(pos, 'Unexpected end of document after ";"');
          }
          final afterSemiCu = input.codeUnitAt(pos);
          if (stack.isEmpty) {
            if (afterSemiCu == 0x2E) {
              pos++;
              resetTopLevelStatement();
              phase = _Phase.statementStart;
              continue;
            }
            if (inWrappedGraph && afterSemiCu == 0x7D) {
              pos++;
              inWrappedGraph = false;
              activeGraph = null;
              resetTopLevelStatement();
              phase = _Phase.statementStart;
              continue;
            }
            phase = _Phase.expectVerbRequired;
            continue;
          }
          final topFrame = stack.last;
          if (topFrame is _BlankNodePropertyListFrame && afterSemiCu == 0x5D) {
            pos++;
            stack.removeLast();
            deliverTerm(topFrame.subject, topFrame.returnSlot);
            continue;
          }
          if (topFrame is _AnnotationBlockFrame &&
              afterSemiCu == 0x7C &&
              pos + 1 < len &&
              input.codeUnitAt(pos + 1) == 0x7D) {
            pos += 2;
            stack.removeLast();
            phase = _Phase.afterObjectAnnotation;
            continue;
          }
          phase = _Phase.expectVerbRequired;
          continue;
        }

        // Closing delimiter without trailing `;`.
        if (stack.isEmpty) {
          if (cu == 0x2E) {
            pos++;
            resetTopLevelStatement();
            phase = _Phase.statementStart;
            continue;
          }
          if (inWrappedGraph && cu == 0x7D) {
            pos++;
            inWrappedGraph = false;
            activeGraph = null;
            resetTopLevelStatement();
            phase = _Phase.statementStart;
            continue;
          }
          ctx.fail(
            pos,
            'Expected ".", ";", ",", "~", or "{|" after object in $formatName',
          );
        }

        final topFrame = stack.last;
        if (topFrame is _BlankNodePropertyListFrame) {
          if (cu == 0x5D) {
            pos++;
            stack.removeLast();
            deliverTerm(topFrame.subject, topFrame.returnSlot);
            continue;
          }
          ctx.fail(
            pos,
            'Expected "]", ";", ",", "~", or "{|" inside blank-node property '
            'list',
          );
        }

        if (topFrame is _AnnotationBlockFrame) {
          if (cu == 0x7C &&
              pos + 1 < len &&
              input.codeUnitAt(pos + 1) == 0x7D) {
            pos += 2;
            stack.removeLast();
            phase = _Phase.afterObjectAnnotation;
            continue;
          }
          ctx.fail(
            pos,
            'Expected "|}", ";", ",", "~", or "{|" inside annotation block',
          );
        }

      case _Phase.collectionItem:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          ctx.fail(pos, 'Unclosed "(" collection; expected ")"');
        }
        if (input.codeUnitAt(pos) == 0x29) {
          pos++;
          final col = stack.removeLast() as _CollectionFrame;
          onStatement(col.prevCell!, Rdf.rest, Rdf.nil, activeGraph);
          deliverTerm(col.headNode, col.returnSlot);
          continue;
        }
        parseObjectOrContainer(
          _ReturnSlot.collectionItem,
          slotLabel: 'collection object',
        );

      case _Phase.reifiedSubject:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          ctx.fail(pos, 'Unexpected end of document inside "<< ... >>"');
        }
        if (input.codeUnitAt(pos) == 0x3C &&
            pos + 1 < len &&
            input.codeUnitAt(pos + 1) == 0x3C) {
          if (pos + 2 < len && input.codeUnitAt(pos + 2) == 0x28) {
            ctx.fail(
              pos,
              'Triple terms "<<( ... )>>" are not permitted in reifiedTriple '
              'subject position',
            );
          }
          pushContainer(_ReifiedTripleFrame(_ReturnSlot.rtSubject), pos);
          pos += 2;
          phase = _Phase.reifiedSubject;
          continue;
        }
        final rtSubj = parseSimpleSubjectOrBnodeAt(
          pos,
          slot: 'reifiedTriple subject',
          internIri: false,
        );
        (stack.last as _ReifiedTripleFrame).rtSubject = rtSubj;
        phase = _Phase.reifiedVerb;

      case _Phase.reifiedVerb:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          ctx.fail(pos, 'Unexpected end of document inside "<< ... >>"');
        }
        final rtVerb = parseVerbAt(pos);
        (stack.last as _ReifiedTripleFrame).rtVerb = rtVerb;
        phase = _Phase.reifiedObject;

      case _Phase.reifiedObject:
        parseObjectOrContainer(
          _ReturnSlot.rtObject,
          slotLabel: 'reifiedTriple object',
          allowContainers: false,
        );

      case _Phase.reifiedReifierOrClose:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          ctx.fail(pos, 'Unclosed "<< ... >>"; expected ">>"');
        }
        final rtFrame = stack.last as _ReifiedTripleFrame;
        if (rtFrame.reifier == null && input.codeUnitAt(pos) == 0x7E) {
          pos = _skipWsAndComments(input, pos + 1, len);
          if (pos < len &&
              !(input.codeUnitAt(pos) == 0x3E &&
                  pos + 1 < len &&
                  input.codeUnitAt(pos + 1) == 0x3E)) {
            rtFrame.reifier = parseSimpleSubjectOrBnodeAt(
              pos,
              slot: 'reifiedTriple reifier',
              internIri: false,
            );
            pos = _skipWsAndComments(input, pos, len);
          } else {
            rtFrame.reifier = BlankNode();
          }
        }
        if (pos + 1 >= len ||
            input.codeUnitAt(pos) != 0x3E ||
            input.codeUnitAt(pos + 1) != 0x3E) {
          ctx.fail(pos, 'Expected ">>" to close reifiedTriple');
        }
        pos += 2;
        stack.removeLast();
        final reifierNode = rtFrame.reifier ?? BlankNode();
        onStatement(
          reifierNode,
          Rdf.reifies,
          TripleTerm(
            Triple(rtFrame.rtSubject!, rtFrame.rtVerb!, rtFrame.rtObject!),
          ),
          activeGraph,
        );
        deliverTerm(reifierNode, rtFrame.returnSlot);

      case _Phase.tripleTermSubject:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          ctx.fail(pos, 'Unexpected end of document inside "<<( ... )>>"');
        }
        final ttSubj = parseSimpleSubjectOrBnodeAt(
          pos,
          slot: 'tripleTerm subject',
          internIri: false,
        );
        (stack.last as _TripleTermFrame).ttSubject = ttSubj;
        phase = _Phase.tripleTermVerb;

      case _Phase.tripleTermVerb:
        pos = _skipWsAndComments(input, pos, len);
        if (pos >= len) {
          ctx.fail(pos, 'Unexpected end of document inside "<<( ... )>>"');
        }
        final ttVerb = parseVerbAt(pos);
        (stack.last as _TripleTermFrame).ttVerb = ttVerb;
        phase = _Phase.tripleTermObject;

      case _Phase.tripleTermObject:
        parseObjectOrContainer(
          _ReturnSlot.ttObject,
          slotLabel: 'tripleTerm object',
          allowContainers: false,
          allowReifiedTriple: false,
        );

      case _Phase.tripleTermClose:
        pos = _skipWsAndComments(input, pos, len);
        if (pos + 2 >= len ||
            input.codeUnitAt(pos) != 0x29 ||
            input.codeUnitAt(pos + 1) != 0x3E ||
            input.codeUnitAt(pos + 2) != 0x3E) {
          ctx.fail(pos, 'Expected ")>>" to close tripleTerm');
        }
        pos += 3;
        final ttFrame = stack.removeLast() as _TripleTermFrame;
        final built = TripleTerm(
          Triple(ttFrame.ttSubject!, ttFrame.ttVerb!, ttFrame.ttObject!),
        );
        deliverTerm(built, ttFrame.returnSlot);
    }
  }
}

bool _startsReifierIdentifier(String input, int pos, int len) {
  final cu = input.codeUnitAt(pos);
  if (cu == 0x3C || cu == 0x5B || cu == 0x3A) {
    return true;
  }
  if (cu == 0x5F && pos + 1 < len && input.codeUnitAt(pos + 1) == 0x3A) {
    return true;
  }
  return scanMaximalPnPrefixEnd(input, pos, len) > 0;
}

int _skipWsAndComments(String input, int pos, int len) {
  var i = pos;
  while (i < len) {
    final cu = input.codeUnitAt(i);
    if (isTurtleWhitespace(cu)) {
      i++;
      continue;
    }
    if (cu == 0x23) {
      // `#` comment up to `\r`, `\n`, or EOF.
      i++;
      while (i < len) {
        final c = input.codeUnitAt(i);
        if (c == 0x0A || c == 0x0D) {
          break;
        }
        i++;
      }
      continue;
    }
    break;
  }
  return i;
}

bool _matchesAtDirective(String input, int pos, int len, String exactKeyword) {
  final kwLen = exactKeyword.length;
  if (pos + kwLen > len || !_equalsAscii(input, pos, exactKeyword)) {
    return false;
  }
  final after = pos + kwLen;
  if (after >= len) {
    return true;
  }
  final nextCu = input.codeUnitAt(after);
  final isTagChar =
      (nextCu >= 0x41 && nextCu <= 0x5A) ||
      (nextCu >= 0x61 && nextCu <= 0x7A) ||
      (nextCu >= 0x30 && nextCu <= 0x39) ||
      nextCu == 0x2D;
  return !isTagChar;
}

bool _equalsAscii(String input, int pos, String target) {
  for (var i = 0; i < target.length; i++) {
    if (input.codeUnitAt(pos + i) != target.codeUnitAt(i)) {
      return false;
    }
  }
  return true;
}

bool _equalsAsciiIgnoreCase(String input, int pos, String lowerTarget) {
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

String _stripOffsetSuffix(String message) {
  final idx = message.indexOf(' (at offset ');
  return idx >= 0 ? message.substring(0, idx) : message;
}

/// Whole-document chunked [StringConversionSink] shared by `TurtleDecoder` and
/// `TrigDecoder`.
///
/// Enforces `maxInputLength` *before* appending each chunk slice so oversized
/// streams fail deterministically with coordinate-formatted [FormatException]s
/// without unbounded buffer growth, and invokes `onComplete` idempotently once
/// on `addSlice(..., isLast: true)` or [close].
final class DocumentBufferingStringSink extends StringConversionSinkBase {
  final int _maxInputLength;
  final void Function(String document) _onComplete;
  final StringBuffer _buffer = StringBuffer();
  bool _closed = false;

  /// Creates a [DocumentBufferingStringSink] capped at `maxInputLength` UTF-16
  /// code units.
  DocumentBufferingStringSink({
    required this._maxInputLength,
    required this._onComplete,
  });

  @override
  void addSlice(String str, int start, int end, bool isLast) {
    if (_closed) {
      throw StateError('Sink has already been closed.');
    }
    final actualEnd = RangeError.checkValidRange(start, end, str.length);
    final sliceLen = actualEnd - start;
    if (sliceLen > 0) {
      if (_buffer.length + sliceLen > _maxInputLength) {
        final room = _maxInputLength - _buffer.length;
        if (room > 0) {
          _buffer.write(str.substring(start, start + room));
        }
        final prefixDoc = _buffer.toString();
        _buffer.clear();
        _closed = true;
        DocumentDiagnosticContext(prefixDoc).fail(
          prefixDoc.length,
          'Stream input exceeds maxInputLength '
          '($_maxInputLength UTF-16 code units)',
        );
      }
      if (start == 0 && actualEnd == str.length) {
        _buffer.write(str);
      } else {
        _buffer.write(str.substring(start, actualEnd));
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
    final doc = _buffer.toString();
    _buffer.clear();
    _onComplete(doc);
  }
}
