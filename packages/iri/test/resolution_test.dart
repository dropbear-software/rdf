import 'package:iri/iri.dart';
import 'package:test/test.dart';

void main() {
  group('RFC 3986 Section 5.4.1 Normal Resolution Examples', () {
    final base = Iri.parse('http://a/b/c/d;p?q');

    const normalVectors = <(String, String)>[
      ('g:h', 'g:h'),
      ('g', 'http://a/b/c/g'),
      ('./g', 'http://a/b/c/g'),
      ('g/', 'http://a/b/c/g/'),
      ('/g', 'http://a/g'),
      ('//g', 'http://g'),
      ('?y', 'http://a/b/c/d;p?y'),
      ('g?y', 'http://a/b/c/g?y'),
      ('#s', 'http://a/b/c/d;p?q#s'),
      ('g#s', 'http://a/b/c/g#s'),
      ('g?y#s', 'http://a/b/c/g?y#s'),
      (';x', 'http://a/b/c/;x'),
      ('g;x', 'http://a/b/c/g;x'),
      ('g;x?y#s', 'http://a/b/c/g;x?y#s'),
      ('', 'http://a/b/c/d;p?q'),
      ('.', 'http://a/b/c/'),
      ('./', 'http://a/b/c/'),
      ('..', 'http://a/b/'),
      ('../', 'http://a/b/'),
      ('../g', 'http://a/b/g'),
      ('../..', 'http://a/'),
      ('../../', 'http://a/'),
      ('../../g', 'http://a/g'),
    ];

    test('passes all 23 RFC 3986 §5.4.1 normal vectors via resolve and resolveString', () {
      for (final (ref, expected) in normalVectors) {
        final parsedRef = IriReference.parse(ref);
        expect(
          base.resolve(parsedRef).value,
          expected,
          reason: 'resolve($ref)',
        );
        final padded = '<$ref>';
        expect(
          base.resolveString(padded, 1, padded.length - 1).value,
          expected,
          reason: 'resolveString($ref)',
        );
      }
    });
  });

  group('RFC 3986 Section 5.4.2 Abnormal Resolution Examples', () {
    final base = Iri.parse('http://a/b/c/d;p?q');

    const abnormalVectors = <(String, String)>[
      ('../../../g', 'http://a/g'),
      ('../../../../g', 'http://a/g'),
      ('/./g', 'http://a/g'),
      ('/../g', 'http://a/g'),
      ('g.', 'http://a/b/c/g.'),
      ('.g', 'http://a/b/c/.g'),
      ('g..', 'http://a/b/c/g..'),
      ('..g', 'http://a/b/c/..g'),
      ('./../g', 'http://a/b/g'),
      ('./g/.', 'http://a/b/c/g/'),
      ('g/./h', 'http://a/b/c/g/h'),
      ('g/../h', 'http://a/b/c/h'),
      ('g;x=1/./y', 'http://a/b/c/g;x=1/y'),
      ('g;x=1/../y', 'http://a/b/c/y'),
      ('g?y/./x', 'http://a/b/c/g?y/./x'),
      ('g?y/../x', 'http://a/b/c/g?y/../x'),
      ('g#s/./x', 'http://a/b/c/g#s/./x'),
      ('g#s/../x', 'http://a/b/c/g#s/../x'),
      ('http:g', 'http:g'),
    ];

    test('passes all RFC 3986 §5.4.2 abnormal vectors identically', () {
      for (final (ref, expected) in abnormalVectors) {
        expect(
          base.resolve(IriReference.parse(ref)).value,
          expected,
          reason: 'resolve($ref)',
        );
        expect(
          base.resolveString(ref).value,
          expected,
          reason: 'resolveString($ref)',
        );
      }
    });
  });

  group('RDF 1.2 & RFC 3987 Edge Cases, Non-Normalization & §3.3 /. Guard', () {
    test('preserves case, Unicode ucschar/iprivate, and verbatim Base.path when R.path is empty', () {
      final base = Iri.parse(
        'HTTP://Example.ORG:80/館/./a/../doc.ttl?old=\uE000#oldFrag',
      );

      // Empty reference strips Base.fragment while keeping Base.path dot segments verbatim!
      expect(
        base.resolveString('').value,
        'HTTP://Example.ORG:80/館/./a/../doc.ttl?old=\uE000',
      );
      expect(
        base.resolveString('#newFrag').value,
        'HTTP://Example.ORG:80/館/./a/../doc.ttl?old=\uE000#newFrag',
      );
      expect(
        base.resolveString('?new=\u{F0000}').value,
        'HTTP://Example.ORG:80/館/./a/../doc.ttl?new=\u{F0000}',
      );

      // Non-empty relative path runs remove_dot_segments on merged path while keeping Unicode & case:
      expect(base.resolveString('図書').value, 'HTTP://Example.ORG:80/館/図書');
    });

    test('strips dot segments when R.scheme is defined and reuses instance when dot-free', () {
      final base = Iri.parse('https://example.org/base');
      final dotFree = Iri.parse('https://other.example/clean/path');
      expect(identical(base.resolve(dotFree), dotFree), isTrue);

      final withDots = Iri.parse('https://other.example/a/b/./../c/..');
      expect(base.resolve(withDots).value, 'https://other.example/a/');
      expect(
        base.resolveString('https://other.example/x/./y/../z').value,
        'https://other.example/x/z',
      );

      // Network-path reference (`//authority/path`) strips dot segments too:
      expect(
        base.resolveString('//cdn.example.org/a/b/../c/.').value,
        'https://cdn.example.org/a/c/',
      );
    });

    test('handles empty-path authority bases and rootless bases per RFC 3986 §5.2.3 merge', () {
      final emptyPathAuth = Iri.parse('https://example.org');
      expect(
        emptyPathAuth.resolveString('item').value,
        'https://example.org/item',
      );
      expect(emptyPathAuth.resolveString('.').value, 'https://example.org/');
      expect(emptyPathAuth.resolveString('..').value, 'https://example.org/');

      final rootless = Iri.parse('urn:opaque');
      expect(rootless.resolveString('sub').value, 'urn:sub');
      expect(rootless.resolveString('./a:b').value, 'urn:a:b');
      expect(rootless.resolveString('.').value, 'urn:');
      expect(rootless.resolveString('..').value, 'urn:');
      expect(rootless.resolveString('../sub').value, 'urn:sub');
    });

    test('applies RFC 3986 §3/§3.3 /. path-recomposition guard on authority-less bases', () {
      final urnSingleSeg = Iri.parse('urn:/foo');
      final resolved1 = urnSingleSeg.resolveString('.//a:b:c');
      expect(resolved1.value, 'urn:/.//a:b:c');
      expect(resolved1.hasAuthority, isFalse);
      expect(resolved1.path, '/.//a:b:c');
      // Idempotence under re-resolution:
      expect(urnSingleSeg.resolve(resolved1).value, 'urn:/.//a:b:c');

      final urnMultiSeg = Iri.parse('urn:/catalog/v1');
      expect(urnMultiSeg.resolveString('..//a:b:c').value, 'urn:/.//a:b:c');
      expect(
        urnMultiSeg.resolveString('.//a:b:c').value,
        'urn:/catalog//a:b:c',
      );

      final urnRootless = Iri.parse('urn:isbn:123');
      expect(
        urnRootless.resolveString('.//evil.com:80/x').value,
        'urn:/evil.com:80/x',
      );
      final resolved2 = urnRootless.resolveString('.///evil.com:80/x');
      expect(resolved2.value, 'urn:/.//evil.com:80/x');
      expect(resolved2.hasAuthority, isFalse);

      // Schemed IRI whose own dot removal yields leading '//' without authority:
      final schemedTrick = Iri.parse('urn:/a/..//evil.com:abc');
      final resolved3 = urnSingleSeg.resolve(schemedTrick);
      expect(resolved3.value, 'urn:/.//evil.com:abc');
      expect(resolved3.hasAuthority, isFalse);
    });

    test('validates slice bounds and invalid syntax in resolveString', () {
      final base = Iri.parse('https://example.org/dir/');
      expect(() => base.resolveString('bad space'), throwsFormatException);
      expect(() => base.resolveString('ok', -1, 2), throwsRangeError);
      expect(() => base.resolveString('ok', 0, 5), throwsRangeError);
    });

    test('completes 50,000-segment /../ path resolution in < 100 ms', () {
      final base = Iri.parse('https://example.org/root/');
      final warmSegs =
          List<String>.filled(1000, 'a') + List<String>.filled(1000, '..');
      final warmRef = '${warmSegs.join('/')}/final';
      expect(
        base.resolveString(warmRef).value,
        'https://example.org/root/final',
      );

      final segs =
          List<String>.filled(25000, 'a') + List<String>.filled(25000, '..');
      final deepRef = '${segs.join('/')}/final';

      final sw = Stopwatch()..start();
      final result = base.resolveString(deepRef);
      sw.stop();

      expect(result.value, 'https://example.org/root/final');
      expect(
        sw.elapsedMilliseconds,
        lessThan(100),
        reason:
            '50,000-segment removeDotSegments took ${sw.elapsedMilliseconds} ms',
      );
    });
  });
}
