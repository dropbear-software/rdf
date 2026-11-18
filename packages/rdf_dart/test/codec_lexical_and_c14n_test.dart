import 'package:rdf_dart/rdf_dart.dart';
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
