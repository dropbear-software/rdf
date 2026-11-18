import 'package:iri/iri.dart';
import 'package:test/test.dart';

void main() {
  group('Sealed Hierarchy & Subtype Dispatch', () {
    test('IriReference.parse returns canonical concrete subtypes and fromUri validates', () {
      final schemed = IriReference.parse('https://example.org/ns#type');
      final relative = IriReference.parse('../other?x=1#frag');

      expect(schemed, isA<Iri>());
      expect(schemed.hasScheme, isTrue);
      expect(schemed.isRelative, isFalse);
      expect(schemed.isAbsoluteIri, isFalse); // has fragment

      final absIri = Iri.parse('https://example.org/ns');
      expect(absIri.isAbsoluteIri, isTrue);

      expect(relative, isA<RelativeIriReference>());
      expect(relative.scheme, isNull);
      expect(relative.hasScheme, isFalse);
      expect(relative.isRelative, isTrue);
      expect(relative.isAbsoluteIri, isFalse);

      // Exhaustive pattern matching on sealed IriReference.
      final label = switch (schemed) {
        Iri(:final scheme) => 'iri:$scheme',
        RelativeIriReference() => 'rel',
      };
      expect(label, 'iri:https');

      // fromUri validates against Appendix G (rejects U+FFFD and scheme-less on Iri.fromUri).
      final fromValidUri = Iri.fromUri(Uri.parse('https://example.org/a%20b'));
      expect(fromValidUri.value, 'https://example.org/a%20b');

      final relFromUri = IriReference.fromUri(Uri.parse('/rel/path?q=1'));
      expect(relFromUri, isA<RelativeIriReference>());
      expect(() => Iri.fromUri(Uri.parse('/rel/path')), throwsFormatException);

      // Custom Uri implementations returning unescaped U+FFFD in toString()
      // are rejected by both Iri.fromUri and IriReference.fromUri.
      expect(
        () => Iri.fromUri(const _RawUri('https://example.org/\uFFFD')),
        throwsFormatException,
      );
      expect(
        () => IriReference.fromUri(const _RawUri('/rel/\uFFFD')),
        throwsFormatException,
      );

      expect(
        IriReference.fromUri(Uri.parse('urn:example:animal:ferret:nose')),
        isA<Iri>(),
      );
    });
  });

  group('RDF Simple String Comparison Equality & HashCode', () {
    test('preserves case, default ports, dot segments, and percent-encoding as distinct IRIs', () {
      final upper = Iri.parse('HTTP://EXAMPLE.ORG:80/a/../~alice');
      final lower = Iri.parse('http://example.org/~alice');
      final pctUpper = Iri.parse('http://example.org/%7Ealice');
      final pctLower = Iri.parse('http://example.org/%7ealice');
      final unicode = Iri.parse('http://example.org/館');
      final encodedUnicode = Iri.parse('http://example.org/%E9%A4%A8');

      final set = <IriReference>{
        upper,
        lower,
        pctUpper,
        pctLower,
        unicode,
        encodedUnicode,
      };
      expect(set, hasLength(6));

      // Symmetry across IriReference.parse and Iri.parse:
      final viaRef = IriReference.parse('http://example.org/館');
      expect(unicode, equals(viaRef));
      expect(viaRef, equals(unicode));
      expect(unicode.hashCode, equals(viaRef.hashCode));
      expect(unicode.toString(), 'http://example.org/館');
      expect(unicode, isNot(equals('http://example.org/館')));
    });
  });

  group('Unicode Code-Point Ordering (Comparable)', () {
    test(
      'sorts BMP U+E000..U+FFEF before supplementary planes U+10000..U+10FFFD',
      () {
        final ascii = IriReference.parse('http://example.org/?a');
        final bmpLow = IriReference.parse(
          'http://example.org/?\u00E9',
        ); // U+00E9
        final bmpHighBeforeSurrogates = IriReference.parse(
          'http://example.org/?\uD7FF',
        );
        final bmpPrivate = IriReference.parse('http://example.org/?\uE000');
        final bmpCompatibility = IriReference.parse(
          'http://example.org/?\uF900',
        );
        final bmpMaxValid = IriReference.parse('http://example.org/?\uFFEF');
        final plane1Min = IriReference.parse('http://example.org/?\u{10000}');
        final plane1Next = IriReference.parse('http://example.org/?\u{10001}');
        final plane2 = IriReference.parse('http://example.org/?\u{20000}');
        final plane16Max = IriReference.parse('http://example.org/?\u{10FFFD}');

        // Verify raw Dart String.compareTo gets U+E000 vs U+10000 backwards:
        expect(bmpPrivate.value.compareTo(plane1Min.value), greaterThan(0));
        // Whereas IriReference.compareTo orders by true Unicode scalar value:
        expect(bmpPrivate.compareTo(plane1Min), lessThan(0));
        expect(plane1Min.compareTo(bmpPrivate), greaterThan(0));

        final shuffled = <IriReference>[
          plane16Max,
          bmpCompatibility,
          plane1Next,
          ascii,
          plane2,
          bmpPrivate,
          plane1Min,
          bmpMaxValid,
          bmpLow,
          bmpHighBeforeSurrogates,
        ]..sort();

        expect(shuffled, <IriReference>[
          ascii,
          bmpLow,
          bmpHighBeforeSurrogates,
          bmpPrivate,
          bmpCompatibility,
          bmpMaxValid,
          plane1Min,
          plane1Next,
          plane2,
          plane16Max,
        ]);

        // Prefix & identical comparisons:
        expect(ascii.compareTo(IriReference.parse('http://example.org/?a')), 0);
        expect(ascii.compareTo(ascii), 0);
        expect(
          Iri.parse('http://example.org/a')
              .compareTo(Iri.parse('http://example.org/ab')),
          lessThan(0),
        );
      },
    );
  });

  group(
    'Uncached Component Slicing, Delimiter Presence & Cross-Runtime portValue',
    () {
      test('distinguishes null (absent delimiter) from empty string ("") across all components', () {
        final urn = Iri.parse('urn:isbn:0451450523');
        expect(urn.scheme, 'urn');
        expect(urn.authority, isNull);
        expect(urn.hasAuthority, isFalse);
        expect(urn.userInfo, isNull);
        expect(urn.hasUserInfo, isFalse);
        expect(urn.host, isNull);
        expect(urn.port, isNull);
        expect(urn.hasPort, isFalse);
        expect(urn.portValue, isNull);
        expect(urn.path, 'isbn:0451450523');
        expect(urn.query, isNull);
        expect(urn.hasQuery, isFalse);
        expect(urn.fragment, isNull);
        expect(urn.hasFragment, isFalse);

        final emptyDelims = Iri.parse('http://@:/?#');
        expect(emptyDelims.scheme, 'http');
        expect(emptyDelims.authority, '@:');
        expect(emptyDelims.hasAuthority, isTrue);
        expect(emptyDelims.userInfo, '');
        expect(emptyDelims.hasUserInfo, isTrue);
        expect(emptyDelims.host, '');
        expect(emptyDelims.port, '');
        expect(emptyDelims.hasPort, isTrue);
        expect(emptyDelims.portValue, isNull);
        expect(emptyDelims.path, '/');
        expect(emptyDelims.query, '');
        expect(emptyDelims.hasQuery, isTrue);
        expect(emptyDelims.fragment, '');
        expect(emptyDelims.hasFragment, isTrue);
        expect(emptyDelims.isAbsoluteIri, isFalse);

        final fileIri = Iri.parse('file:///Users/alice/doc.ttl');
        expect(fileIri.authority, '');
        expect(fileIri.hasAuthority, isTrue);
        expect(fileIri.host, '');
        expect(fileIri.path, '/Users/alice/doc.ttl');

        final ipv6Zoned = Iri.parse(
          'https://alice:pw@[fe80::1%25eth0]:00443/p?a=1?2#f/2?x',
        );
        expect(ipv6Zoned.scheme, 'https');
        expect(ipv6Zoned.authority, 'alice:pw@[fe80::1%25eth0]:00443');
        expect(ipv6Zoned.userInfo, 'alice:pw');
        expect(ipv6Zoned.host, '[fe80::1%25eth0]');
        expect(ipv6Zoned.port, '00443');
        expect(ipv6Zoned.portValue, 443);
        expect(ipv6Zoned.path, '/p');
        expect(ipv6Zoned.query, 'a=1?2');
        expect(ipv6Zoned.fragment, 'f/2?x');

        // Question mark inside fragment is not a query delimiter!
        final fragWithQ = Iri.parse('http://example.org/path#frag?not-query');
        expect(fragWithQ.hasQuery, isFalse);
        expect(fragWithQ.query, isNull);
        expect(fragWithQ.fragment, 'frag?not-query');

        // Relative network-path reference components:
        final netRel = IriReference.parse('//example.org:0/rel');
        expect(netRel.scheme, isNull);
        expect(netRel.authority, 'example.org:0');
        expect(netRel.host, 'example.org');
        expect(netRel.port, '0');
        expect(netRel.portValue, 0);
        expect(netRel.path, '/rel');
      });

      test(
        'enforces identical 0..65535 portValue bounds across VM, JS, and Wasm',
        () {
          expect(Iri.parse('http://example.org:0/').portValue, 0);
          expect(Iri.parse('http://example.org:80/').portValue, 80);
          expect(Iri.parse('http://example.org:65535/').portValue, 65535);
          expect(Iri.parse('http://example.org:65536/').port, '65536');
          expect(Iri.parse('http://example.org:65536/').portValue, isNull);

          // >53-bit and >64-bit port strings return null identically on JS and VM/Wasm.
          final over53 = Iri.parse('http://example.org:9007199254740993/');
          expect(over53.port, '9007199254740993');
          expect(over53.portValue, isNull);

          final over64 = Iri.parse(
            'http://example.org:99999999999999999999999999999/',
          );
          expect(over64.port, '99999999999999999999999999999');
          expect(over64.portValue, isNull);
        },
      );
    },
  );
}

final class _RawUri implements Uri {
  final String _raw;
  const _RawUri(this._raw);

  @override
  String toString() => _raw;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
