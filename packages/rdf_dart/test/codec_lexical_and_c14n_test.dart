import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/src/codec/block_parser.dart';
import 'package:rdf_dart/src/codec/canonical_writer.dart';
import 'package:rdf_dart/src/codec/char_classes.dart';
import 'package:rdf_dart/src/codec/lexical.dart';
import 'package:rdf_dart/src/codec/line_parser.dart';
import 'package:rdf_dart/src/diagnostics.dart';
import 'package:rdf_dart/src/language_tag.dart';
import 'package:test/test.dart';

LineDiagnosticContext _ctx(
  String input, {
  int lineStart = 0,
  int? lineEnd,
  int line = 1,
  int docOffset = 0,
}) => LineDiagnosticContext(
  input: input,
  lineStart: lineStart,
  lineEnd: lineEnd ?? input.length,
  line: line,
  lineStartDocumentOffset: docOffset,
);

void main() {
  group('char_classes.dart', () {
    test('hexDigitValue maps ASCII hex digits and rejects others', () {
      expect(hexDigitValue(0x30), 0);
      expect(hexDigitValue(0x39), 9);
      expect(hexDigitValue(0x41), 10);
      expect(hexDigitValue(0x46), 15);
      expect(hexDigitValue(0x61), 10);
      expect(hexDigitValue(0x66), 15);
      expect(hexDigitValue(0x2F), -1);
      expect(hexDigitValue(0x3A), -1);
      expect(hexDigitValue(0x47), -1);
      expect(hexDigitValue(0x67), -1);
    });

    test('isHorizontalWhitespace allows only space and tab', () {
      expect(isHorizontalWhitespace(0x20), isTrue);
      expect(isHorizontalWhitespace(0x09), isTrue);
      expect(isHorizontalWhitespace(0x0A), isFalse);
      expect(isHorizontalWhitespace(0x0D), isFalse);
      expect(isHorizontalWhitespace(0x0B), isFalse);
      expect(isHorizontalWhitespace(0x0C), isFalse);
      expect(isHorizontalWhitespace(0xA0), isFalse);

      expect(isTurtleWhitespace(0x20), isTrue);
      expect(isTurtleWhitespace(0x09), isTrue);
      expect(isTurtleWhitespace(0x0D), isTrue);
      expect(isTurtleWhitespace(0x0A), isTrue);
      expect(isTurtleWhitespace(0x0B), isFalse);
      expect(isTurtleWhitespace(0x0C), isFalse);

      const validEscapes = "_~.-!\$&'()*+,;=/?#@%";
      expect(validEscapes, hasLength(20));
      for (final cu in validEscapes.codeUnits) {
        expect(decodePnLocalEscCodeUnit(cu), cu);
      }
      expect(decodePnLocalEscCodeUnit(0x3A), -1); // ':' not allowed escaped
      expect(decodePnLocalEscCodeUnit(0x5C), -1); // '\' not allowed escaped
      expect(decodePnLocalEscCodeUnit(0x22), -1); // '"' not allowed escaped
      expect(decodePnLocalEscCodeUnit(0x61), -1); // 'a' not allowed escaped
    });

    test('PN_CHARS* and isValidBlankNodeLabel follow W3C BNF boundaries', () {
      expect(isPnCharsBase(0x41), isTrue);
      expect(isPnCharsBase(0x00D7), isFalse); // multiplication sign excluded
      expect(isPnCharsBase(0x00F7), isFalse); // division sign excluded
      expect(isPnCharsBase(0xFFFD), isTrue);
      expect(isPnCharsBase(0xFFFE), isFalse);
      expect(isPnCharsBase(0x10000), isTrue);
      expect(isPnCharsBase(0xEFFFF), isTrue);
      expect(isPnCharsBase(0xF0000), isFalse);

      expect(isPnCharsU(0x5F), isTrue); // '_'
      expect(isPnCharsU(0x3A), isFalse); // ':' excluded
      expect(isPnChars(0x2D), isTrue); // '-'
      expect(isPnChars(0x00B7), isTrue);
      expect(isPnChars(0x0300), isTrue);
      expect(isPnChars(0x203F), isTrue);

      expect(isValidBlankNodeLabel(''), isFalse);
      expect(isValidBlankNodeLabel('.'), isFalse);
      expect(isValidBlankNodeLabel('o1'), isTrue);
      expect(isValidBlankNodeLabel('0a.b-c_1'), isTrue);
      expect(isValidBlankNodeLabel('o1.'), isFalse);
      expect(isValidBlankNodeLabel('-bad'), isFalse);
      expect(isValidBlankNodeLabel('a:b'), isFalse);
      expect(isValidBlankNodeLabel('\u{10000}x\u{10001}'), isTrue);
      expect(isValidBlankNodeLabel('\u{F0000}'), isFalse);
      // Unpaired surrogates rejected.
      expect(isValidBlankNodeLabel(String.fromCharCodes([0xD800])), isFalse);
      expect(isValidBlankNodeLabel(String.fromCharCodes([0xDC00])), isFalse);
      expect(
        isValidBlankNodeLabel(String.fromCharCodes([0x61, 0xD800])),
        isFalse,
      );
      expect(
        isValidBlankNodeLabel(String.fromCharCodes([0x61, 0xDC00])),
        isFalse,
      );
      expect(
        isValidBlankNodeLabel(String.fromCharCodes([0xD800, 0x61, 0x62])),
        isFalse,
      );
      expect(
        isValidBlankNodeLabel(String.fromCharCodes([0x61, 0xD800, 0x62])),
        isFalse,
      );
    });

    test(
      'needsCanonicalStringUcharEscape matches exact 30 BMP code points',
      () {
        final matched = <int>[];
        for (var cu = 0; cu <= 0xFFFF; cu++) {
          if (needsCanonicalStringUcharEscape(cu)) {
            matched.add(cu);
          }
        }
        expect(matched, hasLength(30));
        expect(
          matched,
          equals(<int>[
            0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, // 8
            0x0B, // 1
            0x0E, 0x0F, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, // 9
            0x17, 0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F, // 9
            0x7F, // 1
            0xFFFE, 0xFFFF, // 2
          ]),
        );
      },
    );
  });

  group('diagnostics.dart', () {
    test('findUnpairedSurrogateOffset honors [start, end) slice bounds', () {
      final raw = String.fromCharCodes([
        0xD800, // unpaired before slice
        0x61,
        0xD83D,
        0xDE00, // valid emoji inside slice
        0xDC00, // unpaired after slice
      ]);
      expect(findUnpairedSurrogateOffset(raw, 1, 4), -1);
      expect(findUnpairedSurrogateOffset(raw, 0, 4), 0);
      expect(findUnpairedSurrogateOffset(raw, 1, 5), 4);
      // High surrogate cut off by `end` is detected as unpaired within slice.
      expect(findUnpairedSurrogateOffset(raw, 1, 3), 2);
    });

    test('buildLineFormatException formats line/column and masks //userinfo@', () {
      const line =
          '<https://admin:s3cr3t@db.example.org/r> <https://u2:p@ss word@h2> bad';
      final ex = buildLineFormatException(
        'Unexpected token',
        line,
        0,
        line.length,
        line: 42,
        column: 67,
        documentOffset: 1066,
      );
      expect(ex.source, isNull);
      expect(ex.offset, 1066);
      expect(ex.message, contains('(line 42, column 67, offset 1066)'));
      expect(ex.message, isNot(contains('s3cr3t')));
      expect(ex.message, isNot(contains('p@ss word')));
      expect(ex.message, contains('https://***@db.example.org/r'));
      expect(ex.message, contains('https://***@h2'));
    });

    test(
      'masks unclosed <https://user:secret@host and clipped >120-unit windows',
      () {
        final padding = 'x' * 90;
        final line = '<https://leaked_user:super_secret_token@host$padding!';
        final ex = buildLineFormatException(
          'Unclosed <IRIREF>',
          line,
          0,
          line.length,
          line: 3,
          column: line.length,
          documentOffset: 200 + line.length - 1,
        );
        expect(ex.message, isNot(contains('leaked_user')));
        expect(ex.message, isNot(contains('super_secret_token')));
        expect(ex.message, contains('***@host'));

        // Empty line omits `: "..."` suffix.
        final emptyEx = buildLineFormatException(
          'Empty failure',
          'abc',
          2,
          2,
          line: 1,
          column: 1,
          documentOffset: 2,
        );
        expect(
          emptyEx.message,
          equals('Empty failure (line 1, column 1, offset 2)'),
        );
      },
    );

    test('DocumentDiagnosticContext resolves CRLF/CR/LF coordinates, masks >4096-unit IRI credentials in O(1), and preserves single-quoted URLs', () {
      const multiLine = 'line1\r\nline2\rline3\ncol123!rest\r\nlast';
      final bangOffset = multiLine.indexOf('!');
      expect(
        () =>
            const DocumentDiagnosticContext(multiLine)
                .fail(bangOffset, 'Bad char'),
        throwsA(
          isA<FormatException>()
              .having((e) => e.source, 'source', isNull)
              .having((e) => e.offset, 'offset', bangOffset)
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains('(line 4, column 7, offset $bangOffset)'),
                  contains('"col123!rest"'),
                ),
              ),
        ),
      );

      // Offset landing on `\n` of `\r\n` stays on line 1.
      expect(
        () => const DocumentDiagnosticContext('ab\r\ncd').fail(3, 'Mid CRLF'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('(line 1, column 4, offset 3)'),
          ),
        ),
      );

      // Credentials inside a `20,000`-unit IRI (`> 4,096` units before the
      // failure site!) are still masked within the `±32,768`-unit window on a
      // 200,000-unit minified line.
      final prefixPad = ' ' * 100000;
      final longPath = 'p' * 20000;
      final suffixPad = ' ' * 80000;
      final minified =
          '$prefixPad<https://root_user:top_s3cr3t@vault.example/$longPath> !bad$suffixPad';
      final errIdx = minified.indexOf('!bad');
      expect(
        () => DocumentDiagnosticContext(minified).fail(errIdx, 'Syntax error'),
        throwsA(
          isA<FormatException>()
              .having((e) => e.offset, 'offset', errIdx)
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains('(line 1, column ${errIdx + 1}, offset $errIdx)'),
                  contains('!bad'),
                  isNot(contains('root_user')),
                  isNot(contains('top_s3cr3t')),
                ),
              ),
        ),
      );

      // Single-quoted Turtle URL literal followed by `@en` is NOT mangled as
      // `//userinfo@`.
      const singleQuotedUrl = ":s :p 'http://example.org'@en bad";
      expect(
        () =>
            const DocumentDiagnosticContext(singleQuotedUrl)
                .fail(singleQuotedUrl.indexOf('bad'), 'Unexpected'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains("'http://example.org'@en"),
          ),
        ),
      );
    });

    test('DocumentDiagnosticContext resolves CRLF/CR/LF coordinates, masks >4096-unit IRI credentials in O(1), and preserves single-quoted URLs', () {
      const multiLine = 'line1\r\nline2\rline3\ncol123!rest\r\nlast';
      final bangOffset = multiLine.indexOf('!');
      expect(
        () =>
            const DocumentDiagnosticContext(multiLine)
                .fail(bangOffset, 'Bad char'),
        throwsA(
          isA<FormatException>()
              .having((e) => e.source, 'source', isNull)
              .having((e) => e.offset, 'offset', bangOffset)
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains('(line 4, column 7, offset $bangOffset)'),
                  contains('"col123!rest"'),
                ),
              ),
        ),
      );

      // Offset landing on `\n` of `\r\n` stays on line 1.
      expect(
        () => const DocumentDiagnosticContext('ab\r\ncd').fail(3, 'Mid CRLF'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('(line 1, column 4, offset 3)'),
          ),
        ),
      );

      // Credentials inside a `20,000`-unit IRI (`> 4,096` units before the
      // failure site!) are still masked within the `±32,768`-unit window on a
      // 200,000-unit minified line.
      final prefixPad = ' ' * 100000;
      final longPath = 'p' * 20000;
      final suffixPad = ' ' * 80000;
      final minified =
          '$prefixPad<https://root_user:top_s3cr3t@vault.example/$longPath> !bad$suffixPad';
      final errIdx = minified.indexOf('!bad');
      expect(
        () => DocumentDiagnosticContext(minified).fail(errIdx, 'Syntax error'),
        throwsA(
          isA<FormatException>()
              .having((e) => e.offset, 'offset', errIdx)
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains('(line 1, column ${errIdx + 1}, offset $errIdx)'),
                  contains('!bad'),
                  isNot(contains('root_user')),
                  isNot(contains('top_s3cr3t')),
                ),
              ),
        ),
      );

      // Single-quoted Turtle URL literal followed by `@en` is NOT mangled as
      // `//userinfo@`.
      const singleQuotedUrl = ":s :p 'http://example.org'@en bad";
      expect(
        () =>
            const DocumentDiagnosticContext(singleQuotedUrl)
                .fail(singleQuotedUrl.indexOf('bad'), 'Unexpected'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains("'http://example.org'@en"),
          ),
        ),
      );
    });
  });

  group('lexical.dart', () {
    test('detachSlice copies from large buffers and preserves content', () {
      final large = '${'a' * 5000}hello_world${'b' * 100}';
      final sliced = detachSlice(large, 5000, 5011);
      expect(sliced, equals('hello_world'));
      expect(detachSlice(large, 10, 10), equals(''));
      expect(identical(detachSlice('short', 0, 5), 'short'), isTrue);
    });

    test('scanIriTerm fast-paths built-ins, unescapes UCHAR, and maps errors', () {
      final pool = CodecTermPool();
      const input =
          '<http://www.w3.org/1999/02/22-rdf-syntax-ns#type>'
          r'<http://example/\u0053\U0001F600>';
      final first = scanIriTerm(
        input,
        0,
        input.length,
        pool,
        _ctx(input),
        intern: true,
      );
      expect(identical(first.term, Rdf.type), isTrue);
      expect(pool.iriCount, 0); // Built-in skipped pool insertion.

      final second = scanIriTerm(
        input,
        first.nextPos,
        input.length,
        pool,
        _ctx(input),
        intern: true,
      );
      expect(second.term.value, equals('http://example/S😀'));
      expect(second.nextPos, input.length);
      expect(pool.iriCount, 1);

      // Escaped built-in IRI also hits built-in singleton.
      const escapedType =
          r'<http://www.w3.org/1999/02/22-rdf-syntax-ns#\u0074ype>';
      final third = scanIriTerm(
        escapedType,
        0,
        escapedType.length,
        pool,
        _ctx(escapedType),
        intern: false,
      );
      expect(identical(third.term, Rdf.type), isTrue);

      // Post-unescape disallowed space `<http://example/\u0020x>` maps back to
      // the `\u0020` escape offset (`16`), not unescaped offset.
      const badEscapedSpace = r'<http://example/\u0020x>';
      expect(
        () => scanIriTerm(
          badEscapedSpace,
          0,
          badEscapedSpace.length,
          pool,
          _ctx(badEscapedSpace, line: 2, docOffset: 100),
          intern: false,
        ),
        throwsA(
          isA<FormatException>()
              .having((e) => e.offset, 'offset', 116)
              .having(
                (e) => e.message,
                'message',
                contains('(line 2, column 17, offset 116)'),
              ),
        ),
      );

      // Post-unescape error *after* both `\u` and supplementary `\U` escapes
      // maps accurately across shrunk UTF-16 offsets.
      const badAfterLongEscape = r'<http://example/\u0041\U0001F600\u0020>';
      expect(
        () => scanIriTerm(
          badAfterLongEscape,
          0,
          badAfterLongEscape.length,
          pool,
          _ctx(badAfterLongEscape),
          intern: false,
        ),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 32)),
      );

      // ECHAR `\n` and truncated/unclosed `<IRIREF>` edge cases rejected.
      for (final badIri in <String>[
        r'<http://example/\n>',
        r'<http://example/\u12>',
        r'<http://example/\U1234>',
        '<http://example/\\',
        '<http://example/unclosed',
        'not_an_iri',
      ]) {
        expect(
          () => scanIriTerm(
            badIri,
            0,
            badIri.length,
            pool,
            _ctx(badIri),
            intern: true,
          ),
          throwsFormatException,
          reason: 'Expected $badIri to fail',
        );
      }

      // Escaped IRI intern cache hit on second call.
      final escapedHit = scanIriTerm(
        input,
        first.nextPos,
        input.length,
        pool,
        _ctx(input),
        intern: true,
      );
      expect(identical(escapedHit.term, second.term), isTrue);
    });

    test('CodecTermPool enforces 512 IRI and 256 LanguageTag caps', () {
      final pool = CodecTermPool();
      for (var i = 0; i < kMaxInternedIris; i++) {
        final s = '<https://example.org/p$i>';
        scanIriTerm(s, 0, s.length, pool, _ctx(s), intern: true);
      }
      expect(pool.iriCount, kMaxInternedIris);
      const overflow = '<https://example.org/overflow>';
      scanIriTerm(
        overflow,
        0,
        overflow.length,
        pool,
        _ctx(overflow),
        intern: true,
      );
      expect(pool.iriCount, 1);

      // LanguageTag pool preserves case per distinct lexical slice and clears
      // at 256.
      final upper = pool.internValidatedLanguageTag('@EN', 1, 3);
      final lower = pool.internValidatedLanguageTag('@en', 1, 3);
      final lowerHit = pool.internValidatedLanguageTag('@en', 1, 3);
      expect(upper.value, 'EN');
      expect(identical(lower, lowerHit), isTrue);
      for (var i = 0; i < kMaxInternedLanguageTags; i++) {
        final tag = 'en-${100 + i}';
        expect(validateLanguageTagSlice(tag, 0, tag.length), -1);
        pool.internValidatedLanguageTag(tag, 0, tag.length);
      }
      expect(
        pool.languageTagCount,
        lessThanOrEqualTo(kMaxInternedLanguageTags),
      );
    });

    test('scanBlankNodeLabel strips _: and trims trailing dots safely', () {
      const line = '_:o1... ';
      final res = scanBlankNodeLabel(line, 0, line.length, _ctx(line));
      expect(res.label, 'o1');
      expect(res.nextPos, 4); // Leaves `... ` unconsumed!

      const unicodeBnode = '_:\u{10000}.a.';
      final uRes = scanBlankNodeLabel(
        unicodeBnode,
        0,
        unicodeBnode.length,
        _ctx(unicodeBnode),
      );
      expect(uRes.label, '\u{10000}.a');
      expect(uRes.nextPos, unicodeBnode.length - 1);

      expect(
        () => scanBlankNodeLabel('_:.', 0, 3, _ctx('_:.')),
        throwsFormatException,
      );
      expect(
        () => scanBlankNodeLabel('_::a', 0, 4, _ctx('_::a')),
        throwsFormatException,
      );
      expect(
        () => scanBlankNodeLabel('_:', 0, 2, _ctx('_:')),
        throwsFormatException,
      );
      expect(
        () => scanBlankNodeLabel('abc', 0, 3, _ctx('abc')),
        throwsFormatException,
      );
    });

    test('scanDoubleQuotedString & scanLiteral handle escapes, surrogate UCHAR rejection, and LANG_DIR', () {
      final pool = CodecTermPool();

      // All 8 input ECHAR escapes (including `\'`) + `\u` + `\U`.
      const allEsc =
          r'"\t\b\n\r\f\\\"'
          r"\'"
          r'\u00E9\U0001F600"';
      final parsedStr = scanDoubleQuotedString(
        allEsc,
        0,
        allEsc.length,
        _ctx(allEsc),
      );
      expect(parsedStr.value, equals('\t\b\n\r\f\\"\'\u00E9😀'));

      // Paired surrogate escapes `\uD83D\uDE00` rejected at first escape site!
      const pairedSurrogates = r'"\uD83D\uDE00"';
      expect(
        () => scanDoubleQuotedString(
          pairedSurrogates,
          0,
          pairedSurrogates.length,
          _ctx(pairedSurrogates),
        ),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 1)),
      );

      // Above U+10FFFF rejected.
      const outOfRange = r'"\U00110000"';
      expect(
        () => scanDoubleQuotedString(
          outOfRange,
          0,
          outOfRange.length,
          _ctx(outOfRange),
        ),
        throwsFormatException,
      );

      // Literal with extra horizontal whitespace before `^^` and `@`.
      const explicitString =
          '"hello" \t ^^ \t <http://www.w3.org/2001/XMLSchema#string>';
      final lit1 = scanLiteral(
        explicitString,
        0,
        explicitString.length,
        pool,
        _ctx(explicitString),
      );
      expect(identical(lit1.literal.datatype, Xsd.string), isTrue);
      expect(lit1.literal.lexicalForm, 'hello');

      const dirLang = '"مرحبا"  @AR-EG--rtl ';
      final lit2 = scanLiteral(dirLang, 0, dirLang.length, pool, _ctx(dirLang));
      expect(lit2.literal.language?.value, 'AR-EG');
      expect(lit2.literal.baseDirection, BaseDirection.rtl);
      expect(lit2.nextPos, dirLang.length - 1);

      // Bare `rdf:langString` and `rdf:dirLangString` rejected with exact
      // datatype `<IRIREF>` offset (`10`).
      const bareLangDt =
          '"Hello" ^^<http://www.w3.org/1999/02/22-rdf-syntax-ns#langString>';
      expect(
        () => scanLiteral(
          bareLangDt,
          0,
          bareLangDt.length,
          pool,
          _ctx(bareLangDt, line: 5, docOffset: 50),
        ),
        throwsA(
          isA<FormatException>()
              .having((e) => e.offset, 'offset', 60)
              .having(
                (e) => e.message,
                'message',
                contains('(line 5, column 11, offset 60)'),
              ),
        ),
      );

      // Invalid LANG_DIR and literal syntax variants rejected.
      expect(
        () => scanDoubleQuotedString('abc', 0, 3, _ctx('abc')),
        throwsFormatException,
      );
      expect(
        () => scanDoubleQuotedString('"abc\\', 0, 5, _ctx('"abc\\')),
        throwsFormatException,
      );
      expect(
        () => scanLangDir('en', 0, 2, pool, _ctx('en')),
        throwsFormatException,
      );
      for (final bad in <String>[
        '"x"@en--LTR',
        '"x"@en--ltr--rtl',
        '"x"@en--',
        '"x"@1',
        '"x"@cantbethislong',
        '"x"^<http://example/dt>',
        '"x"^^xsd:int',
      ]) {
        expect(
          () => scanLiteral(bad, 0, bad.length, pool, _ctx(bad)),
          throwsFormatException,
          reason: 'Expected $bad to fail',
        );
      }
    });
  });

  group('canonical_writer.dart', () {
    test('writeCanonicalQuotedString escapes exact 7 ECHARs + 30 BMP UCHARs and preserves native Unicode', () {
      // 7 ECHARs + single quote `'`.
      final echarsBuf = StringBuffer();
      writeCanonicalQuotedString(echarsBuf, '\b\t\n\f\r"\\\'');
      expect(
        echarsBuf.toString(),
        equals(
          r'"\b\t\n\f\r\"\\'
          "'\"",
        ),
      );

      // All 30 BMP UCHAR escapes match W3C `literal_needing_uchar_escaping-01-c14n.nt`.
      final raw30 = String.fromCharCodes(<int>[
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, //
        0x0B, //
        0x0E, 0x0F, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, //
        0x17, 0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F, //
        0x7F, //
        0xFFFE, 0xFFFF,
      ]);
      final c14n30 = StringBuffer();
      writeCanonicalQuotedString(c14n30, raw30);
      expect(
        c14n30.toString(),
        equals(
          r'"\u0000\u0001\u0002\u0003\u0004\u0005\u0006\u0007\u000B'
          r'\u000E\u000F\u0010\u0011\u0012\u0013\u0014\u0015\u0016'
          r'\u0017\u0018\u0019\u001A\u001B\u001C\u001D\u001E\u001F'
          r'\u007F\uFFFE\uFFFF"',
        ),
      );

      // Native Unicode preserved for C1 (`0x80..0x9F`), Bidi_Control
      // (`\u202E`), `U+FFFD`, `0xFDD0`, and supplementary `U+10FFFD` / `U+10FFFF`.
      const nativeChars = '\u0080\u009F\u202E\uFFFD\uFDD0\u{10FFFD}\u{10FFFF}';
      final nativeBuf = StringBuffer();
      writeCanonicalQuotedString(nativeBuf, nativeChars);
      expect(nativeBuf.toString(), equals('"$nativeChars"'));
    });

    test('BlankNodeLabeler preserves valid unclaimed labels, resolves collisions, and skips claimed b0', () {
      final s = BlankNode('b0');
      final o1First = BlankNode('o1');
      final o1Collision = BlankNode('o1');
      final invalidLabel = BlankNode('bad:label');
      final unlabeled = BlankNode();
      final p = IriTerm.parse('http://example.com/p');

      final labeler = BlankNodeLabeler(preserveLabels: true);
      final out = StringBuffer();
      final quad = Quad(
        Triple(
          s,
          p,
          TripleTerm(
            Triple(
              o1First,
              p,
              TripleTerm(Triple(o1Collision, p, invalidLabel)),
            ),
          ),
        ),
        unlabeled,
      );
      writeCanonicalQuad(out, quad, labeler.resolve);

      // `s` claimed `b0`; `o1First` claimed `o1`; `o1Collision` fell back to
      // `b1` (skipping claimed `b0`!); `invalidLabel` got `b2`; `unlabeled`
      // graphName got `b3`.
      expect(
        out.toString(),
        equals(
          '_:b0 <http://example.com/p> '
          '<<( _:o1 <http://example.com/p> '
          '<<( _:b1 <http://example.com/p> _:b2 )>> )>> _:b3 .\n',
        ),
      );

      // With preserveLabels: false, all nodes numbered b0..b4 sequentially.
      final seqLabeler = BlankNodeLabeler(preserveLabels: false);
      final seqOut = StringBuffer();
      writeCanonicalQuad(seqOut, quad, seqLabeler.resolve);
      expect(
        seqOut.toString(),
        equals(
          '_:b0 <http://example.com/p> '
          '<<( _:b1 <http://example.com/p> '
          '<<( _:b2 <http://example.com/p> _:b3 )>> )>> _:b4 .\n',
        ),
      );
    });

    test('writeVersionDirective and BatchingStringSink flush at threshold', () {
      final chunks = <String>[];
      final sink = BatchingStringSink(_ListSink(chunks), threshold: 16);
      writeVersionDirective(sink, RdfVersionProfile.rdf12);
      sink
        ..writeAll(<String>['a', 'b'], '-')
        ..writeln('end')
        ..close();
      expect(chunks.length, greaterThan(1));
      expect(chunks.join(), equals('VERSION "1.2"\na-bend\n'));

      validateDecoderBounds(maxTripleTermDepth: 0, maxLineLength: 1);
      expect(
        () => validateDecoderBounds(maxTripleTermDepth: -1, maxLineLength: 1),
        throwsRangeError,
      );
      expect(
        () => validateDecoderBounds(maxTripleTermDepth: 0, maxLineLength: 0),
        throwsRangeError,
      );

      // writeCanonicalSubject & SingleValueEncoderSink<Graph>.
      final subjBuf = StringBuffer();
      final labeler = BlankNodeLabeler(preserveLabels: true);
      writeCanonicalSubject(
        subjBuf,
        IriTerm.parse('http://example.org/g'),
        labeler.resolve,
      );
      subjBuf.write(' ');
      writeCanonicalSubject(subjBuf, BlankNode('g0'), labeler.resolve);
      expect(subjBuf.toString(), '<http://example.org/g> _:g0');

      final outChunks = <String>[];
      final listSink = _ListSink(outChunks);
      final singleSink = SingleValueEncoderSink<Graph>(
        listSink,
        (g, out) {
          for (final t in g.triples) {
            writeCanonicalTriple(out, t, labeler.resolve);
          }
        },
        encoderName: 'TurtleEncoder',
        valueTypeName: 'Graph',
      );
      final g = InMemoryGraph()
        ..add(
          Triple(
            IriTerm.parse('http://example.org/s'),
            IriTerm.parse('http://example.org/p'),
            Literal.string('v'),
          ),
        );
      singleSink.add(g);
      expect(() => singleSink.add(g), throwsStateError);
      singleSink.close();
      singleSink.close(); // idempotent close
      expect(listSink.isClosed, isTrue);
      expect(() => singleSink.add(g), throwsStateError);
      expect(
        outChunks.join(),
        '<http://example.org/s> <http://example.org/p> "v" .\n',
      );
    });
  });

  group('Milestone 2 lexical extensions & block_parser.dart', () {
    test('scanShortQuotedString, scanLongQuotedString, scanNumericLiteral, scanIriTermWithBase, and scanPnPrefix/scanPnLocal cover W3C boundaries', () {
      const docCtx = DocumentDiagnosticContext('');
      expect(docCtx.input, isEmpty);

      // Short single- and double-quoted strings reject raw CR and LF.
      const sq = r"'single \' quote\n'";
      final sqRes = scanShortQuotedString(
        sq,
        0,
        sq.length,
        0x27,
        const DocumentDiagnosticContext(sq),
      );
      expect(sqRes.value, "single ' quote\n");
      for (final rawBreak in <String>['"a\nb"', '"a\rb"', "'a\nb'", "'a\rb'"]) {
        expect(
          () => scanShortQuotedString(
            rawBreak,
            0,
            rawBreak.length,
            rawBreak.codeUnitAt(0),
            DocumentDiagnosticContext(rawBreak),
          ),
          throwsFormatException,
        );
      }

      // Long triple-quoted strings preserve raw CR/LF, allow 1-2 embedded
      // quotes, and stop at the first 3 unescaped quotes.
      const lq1 = '"""line1\r\n"one" ""two"" \\"four\\""""@en';
      final lq1Res = scanLongQuotedString(
        lq1,
        0,
        lq1.length,
        0x22,
        const DocumentDiagnosticContext(lq1),
      );
      expect(lq1Res.value, 'line1\r\n"one" ""two"" "four"');
      expect(lq1.substring(lq1Res.nextPos), '@en');

      const fourQuotes = '"""abc""""';
      final fourRes = scanLongQuotedString(
        fourQuotes,
        0,
        fourQuotes.length,
        0x22,
        const DocumentDiagnosticContext(fourQuotes),
      );
      expect(fourRes.value, 'abc');
      expect(fourRes.nextPos, fourQuotes.length - 1); // 4th quote unconsumed

      const escapedFourth = r'"""a\""""';
      final escRes = scanLongQuotedString(
        escapedFourth,
        0,
        escapedFourth.length,
        0x22,
        const DocumentDiagnosticContext(escapedFourth),
      );
      expect(escRes.value, 'a"');
      expect(escRes.nextPos, escapedFourth.length);

      // Numeric maximal munch: `123.` vs `123.E+1`, `+01`, `.5`, `-.2e3`.
      const n1 = '123.';
      final r1 = scanNumericLiteral(
        n1,
        0,
        n1.length,
        const DocumentDiagnosticContext(n1),
      );
      expect(r1.literal, Literal.typed('123', Xsd.integer));
      expect(r1.nextPos, 3); // `.` left in stream!

      const n2 = '123.E+1';
      final r2 = scanNumericLiteral(
        n2,
        0,
        n2.length,
        const DocumentDiagnosticContext(n2),
      );
      expect(r2.literal, Literal.typed('123.E+1', Xsd.double));
      expect(r2.nextPos, n2.length);

      const n3 = '+01';
      expect(
        scanNumericLiteral(
          n3,
          0,
          n3.length,
          const DocumentDiagnosticContext(n3),
        ).literal,
        Literal.typed('+01', Xsd.integer),
      );

      const n4 = '.5';
      expect(
        scanNumericLiteral(
          n4,
          0,
          n4.length,
          const DocumentDiagnosticContext(n4),
        ).literal,
        Literal.typed('.5', Xsd.decimal),
      );

      for (final badNum in <String>['+-1', '.', '+', '-e2']) {
        expect(
          () => scanNumericLiteral(
            badNum,
            0,
            badNum.length,
            DocumentDiagnosticContext(badNum),
          ),
          throwsFormatException,
        );
      }

      // scanIriTermWithBase: schemed dot-segment preservation vs relative
      // resolution, interning, null-base error, and maxDecodedIriLength.
      final pool = CodecTermPool();
      final base = Iri.parse('http://example.org/dir/file.ttl');
      const dotSchemed = '<http://example.org/a/../b>';
      final schemedRes = scanIriTermWithBase(
        dotSchemed,
        0,
        dotSchemed.length,
        pool,
        const DocumentDiagnosticContext(dotSchemed),
        baseIri: base,
        maxDecodedIriLength: 1024,
        intern: false,
      );
      expect(schemedRes.term.value, 'http://example.org/a/../b');
      expect(schemedRes.allocatedNewString, isFalse);

      const relIri = '<sub#frag>';
      final relUninterned = scanIriTermWithBase(
        relIri,
        0,
        relIri.length,
        pool,
        const DocumentDiagnosticContext(relIri),
        baseIri: base,
        maxDecodedIriLength: 1024,
        intern: false,
      );
      expect(relUninterned.term.value, 'http://example.org/dir/sub#frag');
      expect(relUninterned.allocatedNewString, isTrue);

      expect(
        () => scanIriTermWithBase(
          relIri,
          0,
          relIri.length,
          pool,
          const DocumentDiagnosticContext(relIri),
          baseIri: null,
          maxDecodedIriLength: 1024,
          intern: false,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('@base'), contains('baseIri')),
          ),
        ),
      );

      expect(
        () => scanIriTermWithBase(
          relIri,
          0,
          relIri.length,
          pool,
          const DocumentDiagnosticContext(relIri),
          baseIri: base,
          maxDecodedIriLength: 20, // resolved length > 20
          intern: false,
        ),
        throwsFormatException,
      );

      // scanPnPrefix & scanPnLocal: trailing dot rollback vs escaped `\.`,
      // `%HH` verbatim, and `\uXXXX` rejection.
      expect(
        scanPnPrefix(
          'e.g:rest',
          0,
          8,
          const DocumentDiagnosticContext('e.g:rest'),
        ),
        (prefix: 'e.g', nextPos: 4),
      );
      expect(
        scanPnPrefix(':rest', 0, 5, const DocumentDiagnosticContext(':rest')),
        (prefix: '', nextPos: 1),
      );
      for (final badPfx in <String>['.eg:', 'eg.:', 'eg :', r'e\u0067:']) {
        expect(
          () => scanPnPrefix(
            badPfx,
            0,
            badPfx.length,
            DocumentDiagnosticContext(badPfx),
          ),
          throwsFormatException,
        );
      }

      expect(scanPnLocal(' .', 0, 2, const DocumentDiagnosticContext(' .')), (
        local: '',
        nextPos: 0,
      ));
      expect(
        scanPnLocal('o..2.', 0, 5, const DocumentDiagnosticContext('o..2.')),
        (local: 'o..2', nextPos: 4),
      );
      const escDotThenStmtDot = r'abc\..';
      expect(
        scanPnLocal(
          escDotThenStmtDot,
          0,
          escDotThenStmtDot.length,
          const DocumentDiagnosticContext(escDotThenStmtDot),
        ),
        (local: 'abc.', nextPos: 5), // leaves 2nd `.` as statement terminator
      );
      const pctLocal = '%66oo:bar';
      expect(
        scanPnLocal(
          pctLocal,
          0,
          pctLocal.length,
          const DocumentDiagnosticContext(pctLocal),
        ),
        (local: '%66oo:bar', nextPos: pctLocal.length), // `%66` NOT decoded
      );
      for (final badLocal in <String>['%2G', '%2', r'\u0039', r'\:', r'\']) {
        expect(
          () => scanPnLocal(
            badLocal,
            0,
            badLocal.length,
            DocumentDiagnosticContext(badLocal),
          ),
          throwsFormatException,
        );
      }
    });

    test('validateBlockDecoderBounds, DocumentBufferingStringSink, and parseTurtleOrTrigDocument enforce grammar, stack safety, and quotas', () {
      validateBlockDecoderBounds(
        maxNestingDepth: 0,
        maxInputLength: 1,
        maxDecodedIriLength: 1,
      );
      expect(
        () => validateBlockDecoderBounds(
          maxNestingDepth: -1,
          maxInputLength: 1,
          maxDecodedIriLength: 1,
        ),
        throwsRangeError,
      );
      expect(
        () => validateBlockDecoderBounds(
          maxNestingDepth: 0,
          maxInputLength: 0,
          maxDecodedIriLength: 1,
        ),
        throwsRangeError,
      );
      expect(
        () => validateBlockDecoderBounds(
          maxNestingDepth: 0,
          maxInputLength: 1,
          maxDecodedIriLength: 0,
        ),
        throwsRangeError,
      );

      // DocumentBufferingStringSink chunk assembly, idempotent close,
      // post-close StateError, and coordinate-formatted overflow.
      String? completedDoc;
      final docSink = DocumentBufferingStringSink(
        maxInputLength: 16,
        onComplete: (doc) => completedDoc = doc,
      );
      docSink.addSlice('xxhello\n', 2, 8, false);
      docSink.addSlice('world!', 0, 6, true);
      docSink.close();
      expect(completedDoc, 'hello\nworld!');
      expect(() => docSink.add('more'), throwsStateError);

      final overflowSink = DocumentBufferingStringSink(
        maxInputLength: 10,
        onComplete: (_) {},
      );
      overflowSink.add('line1\n');
      expect(
        () => overflowSink.add('12345'),
        throwsA(
          isA<FormatException>()
              .having((e) => e.offset, 'offset', 10)
              .having(
                (e) => e.message,
                'message',
                contains('(line 2, column 5, offset 10)'),
              ),
        ),
      );

      // Minimal-whitespace `true.:s2` succeeds while concatenated barewords
      // (`atrue`, `a1`, `a-1`, `truefalse`, `@prefixfoo:`) fail.
      final quads = <Quad>[];
      parseTurtleOrTrigDocument(
        '@version "1.1" .\n'
        'VERSION \'other\'\n'
        '@prefix : <http://example.org/> .\n'
        ':s :p true.:s2 :p2 false .\n'
        '<< :a :b :c >> :d :e ~ :r1 {| :m1 1 |} {| :m2 2 |} .\n'
        '_:shared { _:shared :inGraph :o }\n'
        '{ _:shared :inDefault :o2 }',
        allowGraphBlocks: true,
        initialBaseIri: null,
        maxNestingDepth: 16,
        maxInputLength: 100000,
        maxDecodedIriLength: 1024,
        onStatement: (s, p, o, g) => quads.add(Quad(Triple(s, p, o), g)),
      );
      // Verify `_:shared` resolved to the identical BlankNode across named
      // graph label, named graph subject, and default graph subject!
      final sharedBnodes = quads
          .expand((q) => <RdfTerm?>[q.subject, q.graphName])
          .whereType<BlankNode>()
          .where((b) => b.debugLabel == 'shared')
          .toSet();
      expect(sharedBnodes, hasLength(1));

      for (final invalidDoc in <String>[
        '@prefix : <http://example.org/> .\n:s atrue :o .',
        '@prefix : <http://example.org/> .\n:s a1 :o .',
        '@prefix : <http://example.org/> .\n:s a-1 :o .',
        '@prefix : <http://example.org/> .\n:s :p (truefalse) .',
        '@prefixfoo: <http://example.org/> .',
        // Double `#` produced by expanding `p:a#b` wraps IriTerm.parse error
        // with document coordinates and `source == null`:
        '@prefix p: <http://example.org/#> .\np:a#b p:p p:o .',
      ]) {
        expect(
          () => parseTurtleOrTrigDocument(
            invalidDoc,
            allowGraphBlocks: false,
            initialBaseIri: null,
            maxNestingDepth: 16,
            maxInputLength: 10000,
            maxDecodedIriLength: 1024,
            onStatement: (_, _, _, _) {},
          ),
          throwsA(
            isA<FormatException>()
                .having((e) => e.source, 'source', isNull)
                .having((e) => e.offset, 'offset', isNotNull),
          ),
          reason: 'Expected invalid Turtle to fail: $invalidDoc',
        );
      }

      // `maxNestingDepth == 0` accepts atomic `[]` and empty `()` while
      // rejecting `[ :p :o ]` and `( 1 )`.
      final depthZeroTriples = <Triple>[];
      parseTurtleOrTrigDocument(
        '@prefix : <http://example.org/> .\n[] :p () .',
        allowGraphBlocks: false,
        initialBaseIri: null,
        maxNestingDepth: 0,
        maxInputLength: 1024,
        maxDecodedIriLength: 1024,
        onStatement: (s, p, o, _) => depthZeroTriples.add(Triple(s, p, o)),
      );
      expect(depthZeroTriples, hasLength(1));
      expect(depthZeroTriples.single.object, Rdf.nil);

      expect(
        () => parseTurtleOrTrigDocument(
          '@prefix : <http://example.org/> .\n:s :p [ :q :z ] .',
          allowGraphBlocks: false,
          initialBaseIri: null,
          maxNestingDepth: 0,
          maxInputLength: 1024,
          maxDecodedIriLength: 1024,
          onStatement: (_, _, _, _) {},
        ),
        throwsFormatException,
      );

      // Flat `20,000`-item `( ... )` list succeeds at `maxNestingDepth: 1`!
      final flatListBuf = StringBuffer('@prefix : <http://e/> .\n:s :p (');
      for (var i = 0; i < 20000; i++) {
        flatListBuf
          ..write(' ')
          ..write(i);
      }
      flatListBuf.write(' ) .');
      final flatDoc = flatListBuf.toString();
      var emittedCount = 0;
      parseTurtleOrTrigDocument(
        flatDoc,
        allowGraphBlocks: false,
        initialBaseIri: null,
        maxNestingDepth: 1,
        maxInputLength: flatDoc.length + 16,
        maxDecodedIriLength: 1024,
        onStatement: (_, _, _, _) => emittedCount++,
      );
      expect(emittedCount, 40001); // 1 head link + 20,000 * (first + rest)

      // `depth = 15,000` nested `[ :p [ ... ] ]` succeeds in O(1) call stack!
      final deepBuf = StringBuffer('@prefix : <http://e/> .\n:s :p ');
      for (var i = 0; i < 15000; i++) {
        deepBuf.write('[:p ');
      }
      deepBuf.write('1');
      for (var i = 0; i < 15000; i++) {
        deepBuf.write(']');
      }
      deepBuf.write(' .');
      final deepDoc = deepBuf.toString();
      var deepTriples = 0;
      parseTurtleOrTrigDocument(
        deepDoc,
        allowGraphBlocks: false,
        initialBaseIri: null,
        maxNestingDepth: 16384,
        maxInputLength: deepDoc.length + 16,
        maxDecodedIriLength: 1024,
        onStatement: (_, _, _, _) => deepTriples++,
      );
      expect(deepTriples, 15001);

      // Per-IRI `maxDecodedIriLength` overflow (`20,000`-unit `@prefix` +
      // `15,000`-unit `p:local` > `32,768`).
      final pfx20k = 'http://example.org/${'a' * 19980}/';
      final loc15k = 'b' * 15000;
      final perIriDoc = '@prefix p: <$pfx20k> .\np:$loc15k p:q 1 .';
      expect(
        () => parseTurtleOrTrigDocument(
          perIriDoc,
          allowGraphBlocks: false,
          initialBaseIri: null,
          maxNestingDepth: 16,
          maxInputLength: perIriDoc.length + 16,
          maxDecodedIriLength: 32768,
          onStatement: (_, _, _, _) {},
        ),
        throwsFormatException,
      );

      // Cumulative `@prefix` expansion overflow (`4 * maxInputLength` budget).
      final pfx1k = 'http://example.org/${'x' * 980}/';
      final ampBuf = StringBuffer('@prefix p: <$pfx1k> .\np:s p:p p:o0');
      for (var i = 1; i <= 30; i++) {
        ampBuf.write(',p:o$i');
      }
      ampBuf.write(' .');
      final ampDoc = ampBuf.toString();
      expect(
        () => parseTurtleOrTrigDocument(
          ampDoc,
          allowGraphBlocks: false,
          initialBaseIri: null,
          maxNestingDepth: 16,
          maxInputLength: ampDoc.length, // budget = ~5 KB, expanded > 30 KB
          maxDecodedIriLength: 32768,
          onStatement: (_, _, _, _) {},
        ),
        throwsFormatException,
      );

      // Additional boundary and diagnostic branch coverage across `lexical.dart`
      // and `block_parser.dart`.
      final edgePool = CodecTermPool();
      final edgeBase = Iri.parse('http://example.org/base/');
      expect(scanMaximalPnPrefixEnd('', 0, 0), -1);
      expect(scanPnLocal('', 0, 0, const DocumentDiagnosticContext('')), (
        local: '',
        nextPos: 0,
      ));
      expect(
        scanPnLocal(r'\_%20', 0, 5, const DocumentDiagnosticContext(r'\_%20')),
        (local: '_%20', nextPos: 5),
      );
      // Relative `<rel>` intern cache hit on second call.
      final rel1 = scanIriTermWithBase(
        '<rel>',
        0,
        5,
        edgePool,
        const DocumentDiagnosticContext('<rel>'),
        baseIri: edgeBase,
        maxDecodedIriLength: 1024,
        intern: true,
      );
      final rel2 = scanIriTermWithBase(
        '<rel>',
        0,
        5,
        edgePool,
        const DocumentDiagnosticContext('<rel>'),
        baseIri: edgeBase,
        maxDecodedIriLength: 1024,
        intern: true,
      );
      expect(identical(rel1.term, rel2.term), isTrue);

      // Raw `<IRIREF>` exceeding `maxDecodedIriLength` and invalid unescaped
      // `<IRIREF>` offset mapping.
      expect(
        () => scanIriTermWithBase(
          '<http://example.org/too_long>',
          0,
          29,
          edgePool,
          const DocumentDiagnosticContext('<http://example.org/too_long>'),
          baseIri: null,
          maxDecodedIriLength: 10,
          intern: false,
        ),
        throwsFormatException,
      );
      expect(
        () => scanIriTermWithBase(
          '<http://[::1]:abc/>',
          0,
          19,
          edgePool,
          const DocumentDiagnosticContext('<http://[::1]:abc/>'),
          baseIri: null,
          maxDecodedIriLength: 1024,
          intern: false,
        ),
        throwsFormatException,
      );
      expect(
        () => scanPnPrefix('', 0, 0, const DocumentDiagnosticContext('')),
        throwsFormatException,
      );
      expect(
        () => scanPnPrefix(
          r'\bad:',
          0,
          5,
          const DocumentDiagnosticContext(r'\bad:'),
        ),
        throwsFormatException,
      );
      expect(
        () => scanLongQuotedString(
          '"short"',
          0,
          7,
          0x22,
          const DocumentDiagnosticContext('"short"'),
        ),
        throwsFormatException,
      );
      expect(
        () => scanLongQuotedString(
          '"""abc\\',
          0,
          7,
          0x22,
          const DocumentDiagnosticContext('"""abc\\'),
        ),
        throwsFormatException,
      );
      expect(
        () => scanLongQuotedString(
          r'"""\z"""',
          0,
          8,
          0x22,
          const DocumentDiagnosticContext(r'"""\z"""'),
        ),
        throwsFormatException,
      );
      expect(
        () => scanNumericLiteral('', 0, 0, const DocumentDiagnosticContext('')),
        throwsFormatException,
      );

      // Valid TriG / RDF 1.2 combinations exercising prefixed graph names,
      // `~` reifier identifiers inside `[ ... ]`, and `<<(...)>>` inside `<<...>>`.
      final extraQuads = <Quad>[];
      parseTurtleOrTrigDocument(
        'PREFIX p: <http://example.org/>\n'
        'p:g1 { [ p:k p:v ~ p:r1 {| p:m 1 |} ; p:k2 p:v2 ~ _:b1 ~ [] ] }\n'
        'GRAPH p:g2 { << p:s p:p <<( p:x p:y [] )>> ~ p:r2 >> p:q true }',
        allowGraphBlocks: true,
        initialBaseIri: null,
        maxNestingDepth: 16,
        maxInputLength: 10000,
        maxDecodedIriLength: 1024,
        onStatement: (s, p, o, g) => extraQuads.add(Quad(Triple(s, p, o), g)),
      );
      expect(extraQuads, isNotEmpty);

      // Negative syntax branches across `block_parser.dart` (both Turtle and TriG).
      final badTrigDocs = <String>[
        String.fromCharCodes(<int>[0xD800]), // unpaired UTF-16 surrogate
        '@prefix p: <http://example.org/#> .\np:a\\#b p:p p:o .', // double `#`
        '<http://e/s> <http://e/p> "x"^<http://e/dt> .',
        '<http://e/s> <http://e/p> "x"^^',
        '@version',
        '@version "1.2"',
        '@prefix : <http://e/>',
        '@base <http://e/>',
        '@prefix',
        'PREFIX p: <http://e/>\np:s p:p invalid.:o .',
        '{ @prefix : <http://e/> . }',
        '{ VERSION "1.2" }',
        '}',
        '{| <http://e/p> 1 |}',
        '{ { } }',
        '{',
        'GRAPH',
        'GRAPH << <http://e/s> <http://e/p> 1 >> { }',
        'GRAPH [ <http://e/p> 1 ] { }',
        'GRAPH bad { }',
        'PREFIX p: <http://e/>\np:s p:p 1 ~ [ p:x 2 ] .',
        'PREFIX p: <http://e/>\np:s p:p 1 ~ bad .',
        'PREFIX p: <http://e/>\np:s p:p 1 ~',
        'PREFIX p: <http://e/>\np:s p:p ( 1',
        '<<',
        '<< <<( <http://e/s> <http://e/p> 1 )>> <http://e/q> 2 >> .',
        '<< <http://e/s>',
        '<< <http://e/s> <http://e/p>',
        '<< <http://e/s> <http://e/p> 1',
        '<<( ',
        '<<( <http://e/s>',
        '<<( <http://e/s> <http://e/p>',
        '<<( <http://e/s> <http://e/p> << <http://e/a> <http://e/b> 1 >> )>> .',
        '<<( <http://e/s> <http://e/p> [ <http://e/a> 1 ] )>> .',
        '<<( <http://e/s> <http://e/p> ( 1 ) )>> .',
        '<<( <http://e/s> <http://e/p> bad )>> .',
        '<<( <http://e/s> <http://e/p> 1 )>',
      ];
      for (final bad in badTrigDocs) {
        expect(
          () => parseTurtleOrTrigDocument(
            bad,
            allowGraphBlocks: true,
            initialBaseIri: null,
            maxNestingDepth: 16,
            maxInputLength: 10000,
            maxDecodedIriLength: 1024,
            onStatement: (_, _, _, _) {},
          ),
          throwsFormatException,
          reason: 'Expected invalid TriG to fail: $bad',
        );
      }
      expect(
        () => parseTurtleOrTrigDocument(
          'GRAPH <http://e/g> { }',
          allowGraphBlocks: false,
          initialBaseIri: null,
          maxNestingDepth: 16,
          maxInputLength: 10000,
          maxDecodedIriLength: 1024,
          onStatement: (_, _, _, _) {},
        ),
        throwsFormatException,
      );
    });
  });
}

final class _ListSink implements Sink<String> {
  final List<String> target;
  bool isClosed = false;

  _ListSink(this.target);

  @override
  void add(String data) {
    target.add(data);
  }

  @override
  void close() {
    isClosed = true;
  }
}
