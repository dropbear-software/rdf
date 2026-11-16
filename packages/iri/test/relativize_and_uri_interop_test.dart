import 'package:iri/iri.dart';
import 'package:test/test.dart';

void main() {
  group('Conservative Inverse Relativization (tryRelativize)', () {
    test('shortens identical IRIs, fragments, queries, and child subpaths with exact round-trip', () {
      final base = Iri.parse('https://example.org/data/items/index');

      final cases = <(String, String)>[
        ('https://example.org/data/items/index', ''),
        ('https://example.org/data/items/index#sec1', '#sec1'),
        ('https://example.org/data/items/index#', '#'),
        ('https://example.org/data/items/index?page=2', '?page=2'),
        ('https://example.org/data/items/index?', '?'),
        ('https://example.org/data/items/index?page=2#top', '?page=2#top'),
        ('https://example.org/data/items/42', '42'),
        ('https://example.org/data/items/sub/99?x=1#f', 'sub/99?x=1#f'),
        ('https://example.org/data/items/sub/foo:bar', 'sub/foo:bar'),
        // Empty relPath on parent directory (both without and with ?query!):
        ('https://example.org/data/items/', '.'),
        ('https://example.org/data/items/#dirFrag', '.#dirFrag'),
        ('https://example.org/data/items/?page=2', '.?page=2'),
        ('https://example.org/data/items/?page=2#f', '.?page=2#f'),
        // Colon in first segment & leading-slash double-slash boundary guards:
        ('https://example.org/data/items/foo:bar', './foo:bar'),
        ('https://example.org/data/items/foo:bar/baz', './foo:bar/baz'),
        ('https://example.org/data/items//sub', './/sub'),
      ];

      for (final (targetStr, expectedRel) in cases) {
        final target = Iri.parse(targetStr);
        final rel = base.tryRelativize(target);
        expect(rel, isNotNull, reason: 'target=$targetStr');
        expect(rel!.value, expectedRel, reason: 'target=$targetStr');
        expect(
          base.resolve(rel),
          equals(target),
          reason: 'round-trip $targetStr',
        );
      }
    });

    test(
      'handles trailing-slash directory bases and empty-path authority bases',
      () {
        final dirBase = Iri.parse('https://example.org/data/items/');
        for (final (targetStr, expectedRel) in [
          ('https://example.org/data/items/', ''),
          ('https://example.org/data/items/#s', '#s'),
          ('https://example.org/data/items/?q=1', '?q=1'),
          ('https://example.org/data/items/42', '42'),
          ('https://example.org/data/items/foo:bar', './foo:bar'),
          ('https://example.org/data/items//sub', './/sub'),
        ]) {
          final target = Iri.parse(targetStr);
          final rel = dirBase.tryRelativize(target);
          expect(rel?.value, expectedRel, reason: 'dirBase -> $targetStr');
          expect(dirBase.resolve(rel!), equals(target));
        }
        // Empty path target cannot be relativized against slash-bearing base:
        expect(dirBase.tryRelativize(Iri.parse('https://example.org')), isNull);

        // Empty-path authority base (`https://example.org`):
        final rootAuthBase = Iri.parse('https://example.org');
        for (final (targetStr, expectedRel) in [
          ('https://example.org', ''),
          ('https://example.org#top', '#top'),
          ('https://example.org?q=1', '?q=1'),
          ('https://example.org/', '.'),
          ('https://example.org/?q=1', '.?q=1'),
          ('https://example.org/foo', 'foo'),
          ('https://example.org/foo/bar', 'foo/bar'),
          ('https://example.org/foo:bar', './foo:bar'),
          ('https://example.org//sub', './/sub'),
        ]) {
          final target = Iri.parse(targetStr);
          final rel = rootAuthBase.tryRelativize(target);
          expect(rel?.value, expectedRel, reason: 'rootAuthBase -> $targetStr');
          expect(rootAuthBase.resolve(rel!), equals(target));
        }

        // Authority-less hierarchical base (`urn:/catalog/v1`):
        final urnHierBase = Iri.parse('urn:/catalog/v1');
        final urnTarget = Iri.parse('urn:/catalog/item42');
        final urnRel = urnHierBase.tryRelativize(urnTarget);
        expect(urnRel?.value, 'item42');
        expect(urnHierBase.resolve(urnRel!), equals(urnTarget));
      },
    );

    test('returns null on dirty/rootless bases, mismatched scheme/authority, sibling subtrees, and dot-segment targets', () {
      // Bases with query, fragment, or rootless path:
      expect(
        Iri.parse('https://example.org/dir/?q=1')
            .tryRelativize(Iri.parse('https://example.org/dir/a')),
        isNull,
      );
      expect(
        Iri.parse('https://example.org/dir/#frag')
            .tryRelativize(Iri.parse('https://example.org/dir/a')),
        isNull,
      );
      expect(
        Iri.parse('urn:isbn:0451450523')
            .tryRelativize(Iri.parse('urn:isbn:9999999999')),
        isNull,
      );
      expect(Iri.parse('urn:').tryRelativize(Iri.parse('urn:foo')), isNull);

      // Mismatched scheme, case, port, authority, sibling/parent subtrees, and dot segments:
      final base = Iri.parse('https://example.org/data/items/index');
      for (final unshortenable in [
        'http://example.org/data/items/42',
        'HTTPS://example.org/data/items/42',
        'https://EXAMPLE.ORG/data/items/42',
        'https://example.org:443/data/items/42',
        'https://other.org/data/items/42',
        'https://example.org/data/other',
        'https://example.org/other/42',
        'https://example.org/data/items/./42',
        'https://example.org/data/items/a/../42',
        'https://example.org/data/items/.',
        'https://example.org/data/items/..',
      ]) {
        expect(
          base.tryRelativize(Iri.parse(unshortenable)),
          isNull,
          reason: 'Expected null for $unshortenable',
        );
      }
    });
  });

  group(
    'Guarded dart:core Uri Interoperability (toUriString, toUri, fromUri)',
    () {
      test('encodes non-ASCII userInfo, path, query, and fragment as uppercase UTF-8 %HH', () {
        // Pure ASCII fast-path returns identical string:
        final asciiIri = Iri.parse('https://example.org/SPARQL?q=1#res');
        expect(identical(asciiIri.toUriString(), asciiIri.value), isTrue);
        expect(
          asciiIri.toUri().toString(),
          'https://example.org/SPARQL?q=1#res',
        );

        // Unicode across userInfo, path, iprivate query, and supplementary fragment:
        final uniIri = Iri.parse(
          'https://太郎@example.org:8080/館/%7e?q=\uE000#\u{1F600}',
        );
        final uriStr = uniIri.toUriString();
        expect(
          uriStr,
          'https://%E5%A4%AA%E9%83%8E@example.org:8080/%E9%A4%A8/%7e?q=%EE%80%80#%F0%9F%98%80',
        );
        final dartUri = uniIri.toUri();
        expect(dartUri.host, 'example.org');
        expect(dartUri.port, 8080);

        // Relative IRI reference conversion (RFC 3987 §3.1):
        final rel = IriReference.parse('../館?x=é#ß');
        expect(rel.toUriString(), '../%E9%A4%A8?x=%C3%A9#%C3%9F');
        expect(rel.toUri().path, '../%E9%A4%A8');
      });

      test('guards non-ASCII hosts with hostEncoder and validates hostEncoder output', () {
        final idnIri = Iri.parse('https://bücher.example:8443/context.jsonld');

        expect(() => idnIri.toUriString(), throwsUnsupportedError);
        expect(() => idnIri.toUri(), throwsUnsupportedError);

        String mockIdna(String host) {
          expect(host, 'bücher.example');
          return 'xn--bcher-kva.example';
        }

        expect(
          idnIri.toUriString(hostEncoder: mockIdna),
          'https://xn--bcher-kva.example:8443/context.jsonld',
        );
        final uri = idnIri.toUri(hostEncoder: mockIdna);
        expect(uri.host, 'xn--bcher-kva.example');
        expect(uri.port, 8443);

        // Invalid hostEncoder outputs throw FormatException:
        expect(
          () => idnIri.toUriString(hostEncoder: (_) => 'still-bücher.example'),
          throwsFormatException,
        );
        expect(
          () => idnIri.toUri(hostEncoder: (_) => 'bad:port/slash'),
          throwsFormatException,
        );
        expect(
          () => idnIri.toUriString(hostEncoder: (_) => 'bad%2Gpct'),
          throwsFormatException,
        );

        // Valid percent-encoded ASCII reg-name from hostEncoder is accepted:
        expect(
          idnIri.toUriString(hostEncoder: (_) => 'custom%2Dhost.example'),
          'https://custom%2Dhost.example:8443/context.jsonld',
        );
      });

      test('throws UnsupportedError in toUri() for %25 ZoneID, IPvFuture, and >65535 ports while toUriString() succeeds', () {
        final zoned = Iri.parse('http://[fe80::1%25eth0]/館');
        expect(zoned.toUriString(), 'http://[fe80::1%25eth0]/%E9%A4%A8');
        expect(() => zoned.toUri(), throwsUnsupportedError);

        final ipvFuture = Iri.parse('http://[v1.fe80::a+en1]/p');
        expect(ipvFuture.toUriString(), 'http://[v1.fe80::a+en1]/p');
        expect(() => ipvFuture.toUri(), throwsUnsupportedError);

        final hugePort = Iri.parse('http://example.org:65536/p');
        expect(hugePort.toUriString(), 'http://example.org:65536/p');
        expect(() => hugePort.toUri(), throwsUnsupportedError);

        final over64Port = Iri.parse(
          'http://example.org:999999999999999999999999/p',
        );
        expect(
          over64Port.toUriString(),
          'http://example.org:999999999999999999999999/p',
        );
        expect(() => over64Port.toUri(), throwsUnsupportedError);

        // Bracketed standard IPv6 with Unicode path converts cleanly to Uri:
        final ipv6 = Iri.parse('http://[::1]:8080/館');
        expect(ipv6.toUri().toString(), 'http://[::1]:8080/%E9%A4%A8');
      });
    },
  );
}
