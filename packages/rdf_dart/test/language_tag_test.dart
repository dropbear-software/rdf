import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/src/diagnostics.dart';
import 'package:test/test.dart';

void main() {
  group('BaseDirection', () {
    test('parses strictly lowercase ltr and rtl including buffer slices', () {
      expect(BaseDirection.parse('ltr'), same(BaseDirection.ltr));
      expect(BaseDirection.parse('rtl'), same(BaseDirection.rtl));
      expect(BaseDirection.ltr.value, 'ltr');
      expect(BaseDirection.rtl.value, 'rtl');
      expect(BaseDirection.ltr.toString(), 'ltr');
      expect(BaseDirection.rtl.toString(), 'rtl');

      const buf = 'lang=en--rtl;';
      expect(BaseDirection.parse(buf, 9, 12), same(BaseDirection.rtl));
      expect(BaseDirection.tryParse(buf, 9, 12), same(BaseDirection.rtl));
      expect(BaseDirection.tryParse('ltr'), same(BaseDirection.ltr));
    });

    test(
      'rejects uppercase and unknown directions per W3C RDF 1.2 vectors',
      () {
        // W3C ntriples-langdir-bad-1 (`"Hello"@en--unk`) &
        // W3C ntriples-langdir-bad-2 (`"Hello"@en--LTR`).
        for (final invalid in <String>[
          '',
          'LTR',
          'RTL',
          'Ltr',
          'unk',
          'auto',
          'lt',
          'ltr ',
        ]) {
          expect(BaseDirection.tryParse(invalid), isNull, reason: invalid);
          expect(
            () => BaseDirection.parse(invalid),
            throwsA(
              isA<FormatException>()
                  .having((e) => e.source, 'source', isNull)
                  .having((e) => e.offset, 'offset', 0),
            ),
            reason: invalid,
          );
        }

        expect(
          () => BaseDirection.parse('xxLTRyy', 2, 5),
          throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 2)),
        );
      },
    );

    test('enforces RangeError on invalid start/end bounds', () {
      expect(() => BaseDirection.parse('ltr', -1, 3), throwsRangeError);
      expect(() => BaseDirection.parse('ltr', 0, 4), throwsRangeError);
      expect(() => BaseDirection.tryParse('ltr', 2, 1), throwsRangeError);
    });
  });

  group('LanguageTag RFC 5646 §2.1 & §2.2.9 ABNF', () {
    test('accepts all 26 closed RFC 5646 §2.1 grandfathered tags', () {
      const grandfathered = <String>[
        'en-GB-oed',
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
        'sgn-BE-FR',
        'sgn-BE-NL',
        'sgn-CH-DE',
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
      expect(grandfathered, hasLength(26));
      for (final raw in grandfathered) {
        final lower = LanguageTag.parse(raw.toLowerCase());
        final upper = LanguageTag.parse(raw.toUpperCase());
        final mixed = LanguageTag.parse(raw);
        expect(mixed.value, raw);
        expect(mixed.toString(), raw);
        expect(mixed, equals(lower));
        expect(mixed, equals(upper));
        expect(mixed.hashCode, equals(lower.hashCode));
        expect(mixed.hashCode, equals(upper.hashCode));
        expect(mixed.toLowerCase(), raw.toLowerCase());
      }
    });

    test('matches grandfathered tags only on full slice and falls through to langtag on extended prefixes', () {
      // `no-bok` and `zh-min` are regular grandfathered tags, while
      // `no-bok-NO` (extlang + region) and `zh-min-x-priv` (extlang +
      // privateuse) are well-formed `langtag` productions.
      final noBokNo = LanguageTag.parse('no-bok-NO');
      expect(noBokNo.value, 'no-bok-NO');
      expect(noBokNo.toLowerCase(), 'no-bok-no');

      final zhMinPriv = LanguageTag.parse('zh-min-x-priv');
      expect(zhMinPriv.value, 'zh-min-x-priv');

      // Conversely, extending an irregular grandfathered tag like `i-klingon`
      // (`1ALPHA` primary != 'x') fails `langtag` primary length.
      expect(LanguageTag.tryParse('i-klingon-extra'), isNull);
      expect(LanguageTag.tryParse('en-GB-oed-extra'), isNull);
    });

    test('accepts well-formed primary, extlang, script, region, variant, extension, and privateuse tags', () {
      const validTags = <String>[
        'en',
        'fr',
        'de-DE',
        'zh-Hant-HK',
        'zh-cmn-Hans-CN',
        'zh-yue-hk',
        'ar-afb-apd-arz-EG', // Max 3 extlang subtags after 2..3ALPHA
        'abcd', // 4ALPHA reserved primary language
        'abcdefgh', // 5..8ALPHA primary language
        'es-419', // 3DIGIT UN M.49 region
        'sl-rozaj-biske-1994', // Multiple variants including DIGIT 3alphanum
        'de-CH-1996',
        'en-Latn-GB-boont-r-extended-sequence-x-private',
        'ja-JP-u-ca-japanese-t-ja',
        'en-0-ab-9-cd-w-ef-z-gh', // Digit & alpha extension singletons
        'en-a-foo-A-bar', // Well-formed per RFC 5646 §2.2.9 ABNF
        'sl-rozaj-ROZAJ', // Well-formed per RFC 5646 §2.2.9 ABNF
        'x-private',
        'X-1-a-bcdefgh', // 8-char privateuse subtag
        'en-x-a-x-b', // Repeated 'x' inside privateuse tail
      ];

      for (final tag in validTags) {
        final parsed = LanguageTag.tryParse(tag);
        expect(parsed, isNotNull, reason: tag);
        expect(parsed!.value, tag);
      }

      // Verify `[start, end)` slice parsing without pre-slicing input.
      const source = '"chat"@fr-CA--ltr .';
      final sliced = LanguageTag.parse(source, 7, 12);
      expect(sliced.value, 'fr-CA');
      expect(sliced.toLowerCase(), 'fr-ca');
      // Already-lowercase `toLowerCase()` returns identical string instance.
      final alreadyLower = LanguageTag.parse('fr-ca');
      expect(identical(alreadyLower.toLowerCase(), alreadyLower.value), isTrue);
    });

    test(
      'rejects W3C negative language-tag vectors and RFC 5646 ABNF errors',
      () {
        const invalidTags = <String>[
          '', // Empty
          '1', // W3C nt-syntax-bad-lang-01 (`"string"@1`)
          'cantbethislong', // W3C ntriples-langdir-bad-4 (> 8-letter primary)
          'a', // Single non-'x' primary subtag
          'x', // Bare 'x' without privateuse subtag
          'x-', // Trailing hyphen after 'x'
          'x-123456789', // > 8 chars in privateuse subtag
          '-en', // Leading hyphen
          'en-', // Trailing hyphen
          'en--GB', // Empty subtag (RDF 1.2 dir separator leaked into tag)
          'en_GB', // Underscore instead of hyphen
          'en-12', // 2-digit region (must be 2ALPHA or 3DIGIT)
          'en-1234', // 4-digit non-variant? Wait: 4 chars starting with digit IS variant! Check 'en-12' and 'en-US-12'
          'en-US-12', // 2-digit after region
          'ar-aaa-bbb-ccc-ddd', // 4 extlang subtags (capped at 3)
          'abcd-ext', // extlang forbidden after 4ALPHA primary
          'abcde-ext', // extlang forbidden after 5..8ALPHA primary
          'en-Latn-Cyrl', // Duplicate script (4ALPHA is not a valid variant)
          'en-US-GB', // Duplicate region (2ALPHA is not a valid variant)
          'en-a', // Extension singleton without subtag
          'en-a-b', // Extension subtag must be 2..8 alphanum (1 char invalid)
          'en-a-123456789', // Extension subtag > 8 chars
          'en-x', // Trailing singleton 'x' without privateuse subtag
          'en-GB ', // Trailing space
          'en-G\u00DF', // Non-ASCII character
        ];

        for (final bad in invalidTags) {
          if (bad == 'en-1234') {
            // RFC 5646 §2.1: `variant = 5*8alphanum / (DIGIT 3alphanum)`, so
            // `en-1234` is a valid language + variant! Test `en-a123` (4 chars
            // starting with alpha after script) instead.
            continue;
          }
          expect(LanguageTag.tryParse(bad), isNull, reason: bad);
          expect(
            () => LanguageTag.parse(bad),
            throwsA(
              isA<FormatException>()
                  .having((e) => e.source, 'source', isNull)
                  .having((e) => e.offset, 'offset', isNotNull),
            ),
            reason: bad,
          );
        }

        // `en-1234` IS valid (`language` + `DIGIT 3alphanum` variant), whereas
        // `en-Latn-abcd` (`language` + `script` + `4ALPHA`) is invalid!
        expect(LanguageTag.tryParse('en-1234'), isNotNull);
        expect(LanguageTag.tryParse('en-Latn-abcd'), isNull);
      },
    );

    test(
      'enforces ASCII case-insensitive equality, hashCode, and compareTo',
      () {
        final frLower = LanguageTag.parse('fr');
        final frUpper = LanguageTag.parse('FR');
        final enGb = LanguageTag.parse('en-GB');
        final enUs = LanguageTag.parse('en-us');
        final en = LanguageTag.parse('en');

        expect(frLower, equals(frUpper));
        expect(frLower == frLower, isTrue);
        expect(frLower.hashCode, equals(frUpper.hashCode));
        expect(frLower.compareTo(frUpper), 0);
        expect(frLower.compareTo(frLower), 0);
        expect(frLower == ('fr' as Object), isFalse);
        expect(en == enGb, isFalse);
        expect(en == frLower, isFalse);

        final slicedTry = LanguageTag.tryParse(' @en-GB ', 2, 7);
        expect(slicedTry, isNotNull);
        expect(slicedTry!.value, 'en-GB');

        expect(en.compareTo(enGb), lessThan(0));
        expect(enGb.compareTo(en), greaterThan(0));
        expect(enGb.compareTo(enUs), lessThan(0));
        expect(enUs.compareTo(enGb), greaterThan(0));

        // Additional RFC 5646 subtag transitions & failure offsets:
        expect(LanguageTag.parse('zh-yue').toLowerCase(), 'zh-yue');
        expect(LanguageTag.parse('zh-Hant').toLowerCase(), 'zh-hant');
        expect(LanguageTag.parse('en-a-bb-ccc').toLowerCase(), 'en-a-bb-ccc');
        for (final bad in const <String>[
          'e1-US',
          'zh-yue-@',
          'zh-Hant-@',
          'en-US-@',
          'sl-rozaj-@',
          'en-a-@',
          'en-a-bb-@',
          'en-a-bb-ccc-@',
          'x-abc-@',
          'en-x-@',
        ]) {
          expect(LanguageTag.tryParse(bad), isNull, reason: bad);
        }
      },
    );

    test('enforces RangeError on invalid slice bounds', () {
      expect(() => LanguageTag.parse('en', -1, 2), throwsRangeError);
      expect(() => LanguageTag.parse('en', 0, 3), throwsRangeError);
      expect(() => LanguageTag.tryParse('en', 2, 1), throwsRangeError);
    });
  });

  group('Diagnostics & N-Triples 1.2 Escaping Helpers', () {
    test('findUnpairedSurrogateOffset accepts scalar values including NUL and noncharacters and flags lone surrogates', () {
      expect(findUnpairedSurrogateOffset(''), -1);
      expect(findUnpairedSurrogateOffset('hello\u0000\uFFFE\uFFFF'), -1);
      expect(findUnpairedSurrogateOffset('emoji \u{1F600}!'), -1);
      expect(findUnpairedSurrogateOffset('bad \uD800 high'), 4);
      expect(findUnpairedSurrogateOffset('bad \uDC00 low'), 4);
      expect(findUnpairedSurrogateOffset('end\uD83D'), 3);
    });

    test('buildFormatException clamps excerpts and escapes controls, surrogates, noncharacters, and Bidi_Control', () {
      final raw = 'abc\u202Edef\u0000\uD800\uFFFF\u{1FFFE}';
      final ex = buildFormatException('Bad input', raw, 0, raw.length, 3);
      expect(ex.source, isNull);
      expect(ex.offset, 3);
      expect(ex.message, contains(r'\u202E'));
      expect(ex.message, contains(r'\u0000'));
      expect(ex.message, contains(r'\uD800'));
      expect(ex.message, contains(r'\uFFFF'));
      expect(ex.message, contains(r'\u{1FFFE}'));

      final longInput = '${'a' * 90}!\u{1F600}${'b' * 90}';
      final clamped = buildFormatException(
        'Long error',
        longInput,
        0,
        longInput.length,
        90,
      );
      expect(clamped.message, contains('...'));

      // Near-end failure offset (`winEnd > end` clamping):
      final nearEnd = buildFormatException(
        'Tail error',
        longInput,
        0,
        longInput.length,
        longInput.length - 2,
      );
      expect(nearEnd.message, contains('...'));

      // Surrogate pair straddling `winStart` (`center - 32` lands on low
      // surrogate at index 19 when pair is at 18..19 and center = 51):
      final straddleStart = '${'a' * 18}\u{1F600}${'b' * 80}';
      final startEx = buildFormatException(
        'Start straddle',
        straddleStart,
        0,
        straddleStart.length,
        51,
      );
      expect(startEx.message, contains('\u{1F600}'));

      // Surrogate pair straddling `winEnd` (`center + 32` lands on low
      // surrogate at index 64 when pair is at 63..64 and center = 10):
      final straddleEnd = '${'a' * 63}\u{1F600}${'b' * 30}';
      final endEx = buildFormatException(
        'End straddle',
        straddleEnd,
        0,
        straddleEnd.length,
        10,
      );
      expect(endEx.message, contains('\u{1F600}'));

      final noOffset = buildFormatException('Empty error', '', 0, 0);
      expect(noOffset.offset, isNull);
      expect(noOffset.message, 'Empty error');
    });

    test('formatNTriplesIri and formatNTriplesString follow W3C N-Triples 1.2 UCHAR and ECHAR rules', () {
      expect(
        formatNTriplesIri('http://example.org/a b\n\u202E\u{1FFFE}\u{1F600}'),
        '<http://example.org/a\\u0020b\\u000A\\u202E\\U0001FFFE\u{1F600}>',
      );
      expect(
        formatNTriplesIri('http://example.org/\uD800x\uDC00'),
        r'<http://example.org/\uD800x\uDC00>',
      );
      expect(
        formatNTriplesString(
          'a\b\t\n\f\r"\\\u0000\u007F\u2066\u{1FFFE}\u{1F600}',
        ),
        r'"a\b\t\n\f\r\"\\\u0000\u007F\u2066\U0001FFFE'
        '\u{1F600}"',
      );
      expect(formatNTriplesString('\uD800x\uDC00'), r'"\uD800x\uDC00"');
    });
  });
}
