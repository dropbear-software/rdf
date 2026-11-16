import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:xsd/xsd.dart';

void main() {
  final stringDt = XsdDatatypes.string;
  final normalizedStringDt = XsdDatatypes.normalizedString;
  final tokenDt = XsdDatatypes.token;
  final languageDt = XsdDatatypes.language;
  final nmTokenDt = XsdDatatypes.nmToken;
  final nameDt = XsdDatatypes.name;
  final ncNameDt = XsdDatatypes.ncName;
  final anyUriDt = XsdDatatypes.anyUri;
  final hexBinaryDt = XsdDatatypes.hexBinary;
  final base64BinaryDt = XsdDatatypes.base64Binary;
  final byteDt = XsdDatatypes.byte;

  group('String-Family Datatypes & anyURI', () {
    test('enforces XML 1.1 Char on xsd:string (W3C ill-formed-string)', () {
      // Permits C0/C1 controls (#x1..#x1F, #x7F..#x9F) and supplementary planes.
      expect(stringDt.isValidLexical('hello\t\n\r\u0001\u0085😀'), isTrue);
      expect(stringDt.decode('hello'), 'hello');

      // Rejects U+0000 (W3C az-tests/ill-formed-string.ttl), U+FFFE, U+FFFF,
      // and unpaired surrogates.
      expect(stringDt.isValidLexical('a\u0000b'), isFalse);
      expect(stringDt.isValidLexical('\uFFFE'), isFalse);
      expect(stringDt.isValidLexical('\uFFFF'), isFalse);
      final loneHigh = String.fromCharCodes([0xD800]);
      final loneLow = String.fromCharCodes([0xDC00]);
      expect(stringDt.isValidLexical(loneHigh), isFalse);
      expect(stringDt.isValidLexical(loneLow), isFalse);

      // Surrogate split at slice boundary must fail.
      const emoji = '😀'; // 2 UTF-16 code units
      expect(stringDt.isValidLexical(emoji, 0, 1), isFalse);
      expect(stringDt.isValidLexical(emoji, 1, 2), isFalse);
      expect(stringDt.decode(emoji, 0, 2), emoji);

      expect(() => stringDt.encode('bad\u0000'), throwsFormatException);
    });

    test('enforces normalizedString, token, and language constraints', () {
      expect(normalizedStringDt.isValidLexical('a  b'), isTrue);
      expect(normalizedStringDt.isValidLexical('a\tb'), isFalse);
      expect(normalizedStringDt.isValidLexical('a\nb'), isFalse);
      expect(normalizedStringDt.isValidLexical('a\rb'), isFalse);

      expect(tokenDt.isValidLexical(''), isTrue);
      expect(tokenDt.isValidLexical('a b c'), isTrue);
      expect(tokenDt.isValidLexical(' a'), isFalse);
      expect(tokenDt.isValidLexical('a '), isFalse);
      expect(tokenDt.isValidLexical('a  b'), isFalse);
      expect(() => tokenDt.encode('  a  '), throwsFormatException);

      expect(languageDt.decode('en-GB'), 'en-GB');
      expect(languageDt.isValidLexical('zh-Hant-HK'), isTrue);
      expect(languageDt.isValidLexical(''), isFalse);
      expect(languageDt.isValidLexical('123-ab'), isFalse);
      expect(languageDt.isValidLexical('abcdefghij'), isFalse);
      expect(languageDt.isValidLexical('en-'), isFalse);
      expect(languageDt.isValidLexical('en--US'), isFalse);

      // xsd:language is case-sensitive in XSD 1.1 value space.
      expect(
        languageDt.valueKey('en-US'),
        isNot(equals(languageDt.valueKey('en-us'))),
      );
      // Shares string primitive space with xsd:string.
      expect(languageDt.valueKey('en'), equals(stringDt.valueKey('en')));
    });

    test('enforces NMTOKEN, Name, NCName, and disjoint anyURI', () {
      expect(nmTokenDt.isValidLexical('123-abc.def:ghi_jkl'), isTrue);
      expect(nmTokenDt.isValidLexical(''), isFalse);
      expect(nmTokenDt.isValidLexical('a b'), isFalse);

      expect(nameDt.isValidLexical('_valid:Name-1.0'), isTrue);
      expect(nameDt.isValidLexical(':leadingColon'), isTrue);
      expect(nameDt.isValidLexical('1startsWithDigit'), isFalse);
      expect(nameDt.isValidLexical('-startsWithHyphen'), isFalse);

      // Supplementary U+10000..U+EFFFF NameStartChar.
      final linearB = String.fromCharCode(0x10000);
      expect(ncNameDt.isValidLexical(linearB), isTrue);
      expect(ncNameDt.isValidLexical('_local_name'), isTrue);
      expect(ncNameDt.isValidLexical('prefix:local'), isFalse);

      // xsd:anyURI allows arbitrary IRI/space chars (XML 1.1 Char*) and is
      // disjoint from xsd:string!
      expect(
        anyUriDt.decode('https://example.org/a b'),
        'https://example.org/a b',
      );
      expect(
        anyUriDt.valueKey('https://example.org'),
        isNot(equals(stringDt.valueKey('https://example.org'))),
      );
    });
  });

  group('XsdBytes, xsd:hexBinary & xsd:base64Binary', () {
    test(
      'enforces defensive copy, unmodifiable view, 0..255 check, and hash',
      () {
        final raw = Uint8List.fromList([0x0F, 0xB7]);
        final bytes = XsdBytes.fromBytes(raw);
        raw[0] = 0xFF; // Mutating caller buffer must not mutate XsdBytes!
        expect(bytes[0], 0x0F);
        expect(bytes.length, 2);
        expect(bytes.toString(), '0FB7');
        expect(() => bytes.bytes[0] = 0x00, throwsUnsupportedError);
        expect(() => XsdBytes.fromBytes([256]), throwsRangeError);
        expect(() => XsdBytes.fromBytes([-1]), throwsRangeError);

        final same = hexBinaryDt.decode('0fb7');
        expect(bytes, equals(same));
        expect(bytes.hashCode, equals(same.hashCode));
        expect(hexBinaryDt.encode(same), '0FB7');
      },
    );

    test('enforces XSD 1.1 hexBinary & Base64Binary BNF and pad-bit rules', () {
      expect(hexBinaryDt.decode(''), equals(XsdBytes.empty));
      expect(hexBinaryDt.isValidLexical('0FB'), isFalse); // odd length
      expect(hexBinaryDt.isValidLexical('0FG0'), isFalse);

      expect(base64BinaryDt.decode(''), equals(XsdBytes.empty));
      expect(
        base64BinaryDt.decode('D7c='),
        equals(XsdBytes.fromBytes([0x0F, 0xB7])),
      );
      expect(base64BinaryDt.encode(XsdBytes.fromBytes([0x0F, 0xB7])), 'D7c=');

      // Single inter-character #x20 spaces (including before '=' and '= =')!
      expect(base64BinaryDt.decode('AQ=='), equals(XsdBytes.fromBytes([0x01])));
      expect(
        base64BinaryDt.decode('A Q = ='),
        equals(XsdBytes.fromBytes([0x01])),
      );
      expect(base64BinaryDt.tryCanonicalize('A Q = ='), 'AQ==');

      // Reject leading/trailing/contiguous spaces, CR/LF/TAB, and non-zero pad bits!
      for (final bad in [
        ' ',
        ' AQ==',
        'AQ== ',
        'A  Q==',
        'AQ=\n=',
        'AQ=\t=',
        'AB==', // 'B' is not in B04 [AQgw]
        'D7d=', // 'd' (29 = 0b011101) is not in B16
        'AQ==AQ==',
        'A===',
      ]) {
        expect(base64BinaryDt.isValidLexical(bad), isFalse, reason: bad);
        expect(base64BinaryDt.tryDecode(bad), isNull, reason: bad);
        expect(() => base64BinaryDt.decode(bad), throwsFormatException);
      }

      // hexBinary and base64Binary have disjoint XsdValueKeys even on identical bytes!
      final rawBytes = XsdBytes.fromBytes([0x0F, 0xB7]);
      expect(
        hexBinaryDt.valueKey(rawBytes),
        isNot(equals(base64BinaryDt.valueKey(rawBytes))),
      );
    });
  });

  group('Range Checks & Redacted/Escaped FormatException Diagnostics', () {
    test('enforces RangeError on invalid [start, end) slices', () {
      expect(() => stringDt.isValidLexical('abc', -1, 2), throwsRangeError);
      expect(() => stringDt.isValidLexical('abc', 2, 1), throwsRangeError);
      expect(() => stringDt.isValidLexical('abc', 0, 4), throwsRangeError);
    });

    test('sets source == null, exact offset, and escapes Bidi_Control chars', () {
      const bidiPayload = 'prefix:"\u202Eevil\u0000"';
      try {
        stringDt.decode(bidiPayload, 8, bidiPayload.length - 1);
        fail('Expected FormatException');
      } on FormatException catch (e) {
        expect(e.source, isNull);
        expect(e.offset, 13); // exact UTF-16 offset of U+0000 in bidiPayload!
        expect(e.message, contains(r'\u202E'));
        expect(e.message, contains(r'\u0000'));
        expect(e.message, isNot(contains('\u202E')));
      }

      // Non-String host domain failure sets offset == null.
      try {
        byteDt.encode(300);
        fail('Expected FormatException');
      } on FormatException catch (e) {
        expect(e.source, isNull);
        expect(e.offset, isNull);
        expect(e.message, contains('xsd:byte'));
      }

      // Long (> 120 code unit) excerpt window clamping, surrogate boundary
      // preservation, supplementary noncharacter escaping, and lone surrogates.
      final emojiRun = '😀' * 80; // 160 UTF-16 code units
      final longBad = '${emojiRun}X\u{1FFFE}\u0000$emojiRun';
      try {
        stringDt.decode(longBad);
        fail('Expected FormatException');
      } on FormatException catch (e) {
        expect(e.source, isNull);
        expect(e.message, contains('...'));
        expect(e.message, contains(r'\u{1FFFE}'));
        expect(e.message, contains(r'\u0000'));
      }

      // Empty-input FormatException (no excerpt colon) & lone surrogates in excerpt.
      expect(() => languageDt.decode(''), throwsFormatException);
      final loneHighInName = 'abc${String.fromCharCode(0xD800)}!';
      final loneLowInName = 'abc${String.fromCharCode(0xDC00)}!';
      expect(() => nameDt.decode(loneHighInName), throwsFormatException);
      expect(() => nameDt.decode(loneLowInName), throwsFormatException);

      // String & binary slice/isValidValue/valueKey/empty coverage.
      expect(tokenDt.isValidValue('ok token'), isTrue);
      expect(tokenDt.isValidValue('  bad  '), isFalse);
      expect(tokenDt.isValidValue(123), isFalse);
      expect(tokenDt.tryDecode('xxokyy', 2, 4), 'ok');
      expect(tokenDt.decode('xxokyy', 2, 4), 'ok');
      expect(tokenDt.encode('ok'), 'ok');
      expect(() => tokenDt.valueKey('  bad  '), throwsFormatException);

      expect(hexBinaryDt.isValidValue(XsdBytes.empty), isTrue);
      expect(hexBinaryDt.isValidValue('not bytes'), isFalse);
      expect(base64BinaryDt.isValidValue(XsdBytes.empty), isTrue);
      expect(base64BinaryDt.isValidValue(123), isFalse);
      expect(XsdBytes.fromBytes(const <int>[]), same(XsdBytes.empty));
      expect(XsdBytes.empty.toString(), '');
      expect(hexBinaryDt.encode(XsdBytes.empty), '');
      expect(base64BinaryDt.encode(XsdBytes.empty), '');
      expect(hexBinaryDt.isValidLexical(''), isTrue);
      expect(hexBinaryDt.isValidLexical('0A'), isTrue);
      expect(base64BinaryDt.isValidLexical(''), isTrue);
      expect(base64BinaryDt.isValidLexical('AQgw'), isTrue);
      expect(
        base64BinaryDt.decode('A Q g w').bytes,
        equals(base64BinaryDt.decode('AQgw').bytes),
      );
      expect(
        base64BinaryDt.decode('D 7 c =').bytes,
        equals(base64BinaryDt.decode('D7c=').bytes),
      );
      expect(hexBinaryDt.tryDecode('0G'), isNull);
      expect(() => hexBinaryDt.decode('0G'), throwsFormatException);
      expect(
        XsdBytes.fromBytes([1, 2]),
        isNot(equals(XsdBytes.fromBytes([1, 3]))),
      );
      expect(XsdBytes.fromBytes([1, 2]), isNot(equals('not bytes')));

      for (final badB64 in [
        'A',
        'AQ',
        'AQg',
        'AQ=',
        'AQ=A',
        '@Q==',
        'A@==',
        'AQ@=',
        'AQa@',
        'AQ==X',
        'D7c=X',
        'AQ =',
        'A  Qgw==',
        'AQ  gw==',
        'AQg  w==',
        'AQgw  AQ==',
        'AQ==  AQ==',
      ]) {
        expect(base64BinaryDt.isValidLexical(badB64), isFalse, reason: badB64);
      }

      // Unicode Bidi_Control variants (U+061C, U+200E, U+2066).
      try {
        stringDt.decode('\u061C\u200E\u2066\u0000');
        fail('Expected FormatException');
      } on FormatException catch (e) {
        expect(e.message, contains(r'\u061C'));
        expect(e.message, contains(r'\u200E'));
        expect(e.message, contains(r'\u2066'));
      }
    });
  });
}
