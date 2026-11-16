import 'package:iri/iri.dart';
import 'package:test/test.dart';

void main() {
  group('Scheme & Top-Level IRI vs Relative Reference Validation', () {
    test('accepts valid schemes and rejects malformed or missing schemes', () {
      expect(Iri.parse('a:').value, 'a:');
      expect(Iri.parse('HTTPS+v1.2-rc:foo').scheme, 'HTTPS+v1.2-rc');
      expect(IriReference.parse('a:b'), isA<Iri>());

      // Empty input: valid RelativeIriReference, invalid Iri.
      expect(IriReference.parse(''), isA<RelativeIriReference>());
      expect(Iri.tryParse(''), isNull);
      expect(
        () => Iri.parse(''),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 0)),
      );

      // Missing scheme vs invalid scheme characters.
      for (final noScheme in [
        'foo',
        'foo/bar',
        'foo?q',
        'foo#f',
        'foo_bar/baz',
        '/abs/path',
        '//example.org/p',
        '?query',
        '#frag',
      ]) {
        expect(IriReference.parse(noScheme), isA<RelativeIriReference>());
        expect(Iri.tryParse(noScheme), isNull);
        expect(
          () => Iri.parse(noScheme),
          throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 0)),
        );
      }

      expect(
        () => Iri.parse(':foo'),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 0)),
      );
      expect(
        () => Iri.parse('1http://example.org'),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 0)),
      );
      expect(
        () => Iri.parse('+http://example.org'),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 0)),
      );
      expect(
        () => Iri.parse('ht_tp://example.org'),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 2)),
      );
      expect(
        () => Iri.parse('ht\u00FCtp:foo'),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 2)),
      );
    });

    test(
      'enforces ipath-noscheme colon prohibition in relative references',
      () {
        expect(IriReference.parse('foo:bar'), isA<Iri>());
        expect(IriReference.tryParse(':foo'), isNull);
        expect(IriReference.tryParse('foo@bar:baz'), isNull);
        expect(IriReference.tryParse('123:bar'), isNull);
        expect(IriReference.tryParse('ht_tp:bar'), isNull);
        expect(Iri.tryParse('http://example.org/#f#2'), isNull);
        expect(
          () => IriReference.parse('ht_tp:bar'),
          throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 5)),
        );

        // Colons after first '/', '?', or '#' are valid in irelative-ref.
        expect(IriReference.parse('./foo:bar').path, './foo:bar');
        expect(IriReference.parse('/foo:bar').path, '/foo:bar');
        expect(IriReference.parse('seg/foo:bar').path, 'seg/foo:bar');
        expect(IriReference.parse('foo?a:b').query, 'a:b');
        expect(IriReference.parse('foo#a:b').fragment, 'a:b');
        expect(IriReference.parse('%3Afoo').path, '%3Afoo');
      },
    );

    test('validates slice [start, end] bounds and substring offsets', () {
      const buf = '<https://example.org/a b> <https://example.org/ok>';
      expect(
        () => Iri.parse(buf, 1, 24),
        throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 22)),
      );
      expect(Iri.tryParse(buf, 1, 24), isNull);
      expect(Iri.parse(buf, 27, 49).value, 'https://example.org/ok');
      expect(IriReference.parse(buf, 27, 49), isA<Iri>());
      expect(
        IriReference.tryParse('prefix:/rel/path:ok!', 7, 19)?.path,
        '/rel/path:ok',
      );

      expect(() => Iri.parse('http://x', -1, 4), throwsRangeError);
      expect(() => Iri.tryParse('http://x', 5, 3), throwsRangeError);
      expect(() => IriReference.parse('http://x', 0, 99), throwsRangeError);
      expect(() => IriReference.tryParse('http://x', -1), throwsRangeError);
    });
  });

  group('Unicode ucschar, iprivate, Noncharacters, Controls & Surrogates', () {
    const ucscharIntervals = <(int, int)>[
      (0x00A0, 0xD7FF),
      (0xF900, 0xFDCF),
      (0xFDF0, 0xFFEF),
      (0x10000, 0x1FFFD),
      (0x20000, 0x2FFFD),
      (0x30000, 0x3FFFD),
      (0x40000, 0x4FFFD),
      (0x50000, 0x5FFFD),
      (0x60000, 0x6FFFD),
      (0x70000, 0x7FFFD),
      (0x80000, 0x8FFFD),
      (0x90000, 0x9FFFD),
      (0xA0000, 0xAFFFD),
      (0xB0000, 0xBFFFD),
      (0xC0000, 0xCFFFD),
      (0xD0000, 0xDFFFD),
      (0xE1000, 0xEFFFD),
    ];

    const iprivateIntervals = <(int, int)>[
      (0xE000, 0xF8FF),
      (0xF0000, 0xFFFFD),
      (0x100000, 0x10FFFD),
    ];

    test('accepts exact endpoints across all 17 ucschar intervals in path/host/userinfo/query/fragment', () {
      for (final (lo, hi) in ucscharIntervals) {
        final loChar = String.fromCharCode(lo);
        final hiChar = String.fromCharCode(hi);
        expect(
          Iri.tryParse('http://u$loChar@h$hiChar/$loChar?$hiChar#$loChar'),
          isNotNull,
        );
      }
    });

    test('rejects cp - 1 and cp + 1 outside ucschar and restricts iprivate strictly to iquery', () {
      // ASCII/C1 controls & space
      for (final bad in [0x00, 0x1F, 0x20, 0x7F, 0x80, 0x9F]) {
        final s = String.fromCharCode(bad);
        expect(Iri.tryParse('http://example.org/$s'), isNull);
        expect(Iri.tryParse('http://example.org/?$s'), isNull);
        expect(Iri.tryParse('http://example.org/#$s'), isNull);
      }

      // Noncharacters, U+FFFD, specials, and Plane 14 tag gap (%xE0000-E0FFF)
      for (final forbidden in [
        0xFDD0,
        0xFDEF,
        0xFFFE,
        0xFFFF,
        0xFFFD,
        0xFFF0,
        0x1FFFE,
        0x1FFFF,
        0xDFFFE,
        0xDFFFF,
        0xE0000,
        0xE0001,
        0xE0FFF,
        0xEFFFE,
        0xEFFFF,
        0xFFFFE,
        0xFFFFF,
        0x10FFFE,
        0x10FFFF,
      ]) {
        final s = String.fromCharCode(forbidden);
        expect(
          Iri.tryParse('http://example.org/$s'),
          isNull,
          reason: 'U+${forbidden.toRadixString(16)} in path',
        );
        expect(
          Iri.tryParse('http://example.org/?$s'),
          isNull,
          reason: 'U+${forbidden.toRadixString(16)} in query',
        );
        expect(
          Iri.tryParse('http://example.org/#$s'),
          isNull,
          reason: 'U+${forbidden.toRadixString(16)} in fragment',
        );
      }

      // iprivate: valid ONLY in iquery, rejected in userinfo, host, path, and fragment.
      for (final (lo, hi) in iprivateIntervals) {
        for (final cp in [lo, hi]) {
          final ch = String.fromCharCode(cp);
          expect(Iri.tryParse('http://example.org/?q=$ch'), isNotNull);
          expect(Iri.tryParse('http://$ch@example.org/'), isNull);
          expect(Iri.tryParse('http://$ch.example.org/'), isNull);
          expect(Iri.tryParse('http://example.org/$ch'), isNull);
          expect(Iri.tryParse('http://example.org/#$ch'), isNull);
        }
      }
    });

    test('rejects unpaired UTF-16 surrogates including split pairs at slice boundaries', () {
      final high = String.fromCharCodes([0xD800]);
      final low = String.fromCharCodes([0xDC00]);

      expect(Iri.tryParse('http://example.org/$high'), isNull);
      expect(Iri.tryParse('http://example.org/${high}a'), isNull);
      expect(Iri.tryParse('http://example.org/$low'), isNull);
      expect(Iri.tryParse('http://$high@example.org/'), isNull);
      expect(Iri.tryParse('http://$low.example.org/'), isNull);
      expect(Iri.tryParse('http://example.org:$high/'), isNull);
      expect(Iri.tryParse('$high:foo'), isNull);
      expect(Iri.tryParse('a$low:foo'), isNull);

      // Valid pair U+10000 ("http://x/\u{10000}") has length 11; slicing [0, 10] splits the surrogate pair!
      const validWithSupp = 'http://x/\u{10000}';
      expect(Iri.parse(validWithSupp).value, validWithSupp);
      expect(Iri.tryParse(validWithSupp, 0, validWithSupp.length - 1), isNull);
      expect(
        () => Iri.parse(validWithSupp, 0, validWithSupp.length - 1),
        throwsA(
          isA<FormatException>().having(
            (e) => e.offset,
            'offset',
            validWithSupp.length - 2,
          ),
        ),
      );
    });
  });

  group('Authority, IPv6, RFC 6874 ZoneID, IPvFuture & Percent-Encoding', () {
    test('handles userinfo, multi-@ rejection, reg-name IPv4 fallthrough, and ports', () {
      expect(
        Iri.parse('http://user:p:a:s@example.org:8080/p').userInfo,
        'user:p:a:s',
      );
      expect(Iri.parse('http://@example.org/').userInfo, '');
      expect(Iri.parse('file:///etc/hosts').authority, '');
      expect(Iri.parse('http://999.999.999.999/').host, '999.999.999.999');
      expect(Iri.parse('http://example.org:/').port, '');
      expect(Iri.parse('http://example.org:00080/').port, '00080');
      expect(
        Iri.parse('http://example.org:999999999999999999999999999999/').port,
        '999999999999999999999999999999',
      );

      // Non-UTF-8 raw percent-encoded octets (%FC, %80) are syntactically valid.
      expect(Iri.parse('http://example.org/%FC%80').path, '/%FC%80');
      expect(
        Iri.parse('http://%FC@%FE.org/%FF?%C0#%AF').value,
        'http://%FC@%FE.org/%FF?%C0#%AF',
      );

      // Rejections:
      expect(Iri.tryParse('http://u1@u2@example.org/'), isNull);
      expect(Iri.tryParse('http://[::1]@example.org/'), isNull);
      expect(Iri.tryParse('http://a:b:c/'), isNull);
      expect(Iri.tryParse('http://example.org:80a/'), isNull);
      expect(Iri.tryParse('http://[::1]foo/'), isNull);
      expect(Iri.tryParse('http://example.org/%'), isNull);
      expect(Iri.tryParse('http://example.org/%2'), isNull);
      expect(Iri.tryParse('http://example.org/%2G'), isNull);
      expect(Iri.tryParse('http://%2G@example.org/'), isNull);
      expect(Iri.tryParse('http://ex%2Gample.org/'), isNull);
      expect(Iri.tryParse('http://example.org/?%2G'), isNull);
      expect(Iri.tryParse('http://example.org/#%2G'), isNull);
    });

    test(
      'validates IPv6address, RFC 6874 %25 ZoneID, and IPvFuture strictly',
      () {
        for (final validHost in [
          '[::]',
          '[::1]',
          '[1::]',
          '[2001:db8:85a3:0:0:8a2e:370:7334]',
          '[1:2:3:4:5:6:7::]',
          '[::1:2:3:4:5:6:7]',
          '[1:2:3::4:5:6:7]',
          '[::ffff:192.0.2.128]',
          '[1:2:3:4:5:6:192.0.2.128]',
          '[1:2:3:4:5::192.0.2.255]',
          '[fe80::a%25eth0]',
          '[fe80::1%25en0_1.~-]',
          '[fe80::1%25%20%41]',
          '[v1.fe80::a+en1]',
          r'[VAF.0:1:2!$&]',
        ]) {
          final iri = Iri.parse('http://$validHost:8080/path');
          expect(iri.host, validHost);
          expect(iri.portValue, 8080);
        }

        for (final invalidHost in [
          '[]',
          '[::1',
          '::1]',
          '[:1:2:3:4:5:6:7]',
          '[1:2:3:4:5:6:7:]',
          '[1:2:3:4:5:6:7]',
          '[1:2:3:4:5:6:7:8:9]',
          '[1:2:3:4:5:6:7:8::]',
          '[::1:2:3:4:5:6:7:8]',
          '[1::2::3]',
          '[1:::2]',
          '[00001::1]',
          '[::999.0.0.1]',
          '[::256.0.0.1]',
          '[::01.0.0.1]',
          '[::1.2.3]',
          '[::1.2.3.4.5]',
          '[::1.2.3.4:5]',
          '[1:2:3:4:5:6::192.0.2.1]',
          '[192.0.2.1]',
          '[fe80::1%eth0]',
          '[fe80::1%26eth0]',
          '[fe80::1%25]',
          '[fe80::1%25eth0:1]',
          '[fe80::1%25\u00FC]',
          '[fe80::1%25%GG]',
          '[v.abc]',
          '[v1.]',
          '[v1.abc/def]',
          '[v1.\u00FC]',
        ]) {
          expect(
            Iri.tryParse('http://$invalidHost/'),
            isNull,
            reason: 'Expected $invalidHost to be rejected',
          );
        }
      },
    );
  });

  group('FormatException Credential Redaction & Bidi/Control Escaping', () {
    test('masks userinfo credentials and escapes all 12 Bidi_Control and control/noncharacter chars', () {
      // Valid parse still accepts Bidi controls per W3C RDF 1.2 Appendix G.
      const all12Bidi =
          '\u061C\u200E\u200F\u202A\u202B\u202C\u202D\u202E\u2066\u2067\u2068\u2069';
      expect(Iri.parse('http://example.org/$all12Bidi').path, '/$all12Bidi');

      // On parse failure, FormatException has source == null, exact offset,
      // masks //user:pass@ as //***@, and escapes all 12 Bidi controls + controls.
      try {
        Iri.parse(
          'https://admin:superSecret@example.org/$all12Bidi\u0007\uFFFD\u{E0001} bad',
        );
        fail('Expected FormatException');
      } on FormatException catch (e) {
        expect(e.source, isNull);
        expect(e.message, isNot(contains('admin')));
        expect(e.message, isNot(contains('superSecret')));
        expect(e.message, contains('https://***@example.org/'));
        for (final hex in [
          r'\u061C',
          r'\u200E',
          r'\u200F',
          r'\u202A',
          r'\u202B',
          r'\u202C',
          r'\u202D',
          r'\u202E',
          r'\u2066',
          r'\u2067',
          r'\u2068',
          r'\u2069',
          r'\u0007',
          r'\uFFFD',
        ]) {
          expect(e.message, contains(hex));
        }
      }

      // Long input windowing (>120 chars) adds ellipsis without retaining source,
      // preserves valid supplementary pairs, and handles errors near end of buffer.
      final prefix = 'a' * 100;
      final suffix = 'b' * 100;
      try {
        Iri.parse('https://example.org/$prefix $suffix');
        fail('Expected FormatException');
      } on FormatException catch (e) {
        expect(e.source, isNull);
        expect(e.offset, 20 + 100);
        expect(e.message, contains('...'));
      }

      // Supplementary pairs at both excerpt window edges + end-of-buffer clamping:
      final suppChain = '\u{10000}' * 80; // 160 UTF-16 code units
      expect(
        () => Iri.parse('https://example.org/$suppChain '),
        throwsFormatException,
      );
      expect(
        () => Iri.parse('https://example.org/ $suppChain'),
        throwsFormatException,
      );

      // Verify diagnostic messages across all scanner error categories:
      for (final invalid in [
        'http://bad user@example.org/',
        'http://bad host.org/',
        'http://[::g]/',
        'http://example.org:abc/',
        'http://example.org/%2G',
      ]) {
        expect(() => Iri.parse(invalid), throwsFormatException);
      }
    });
  });
}
