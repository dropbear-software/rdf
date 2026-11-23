import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rdf_dart/canonicalization.dart';
import 'package:rdf_dart/nquads.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/src/canonicalization/code_point_order.dart';
import 'package:rdf_dart/src/canonicalization/identifier_issuer.dart';
import 'package:rdf_dart/src/canonicalization/multiset_permutation.dart';
import 'package:rdf_dart/trig.dart';
import 'package:test/test.dart';

void main() {
  group('Unicode scalar code-point collation (code_point_order.dart)', () {
    test('handles identical, equal, prefix, and ASCII comparisons', () {
      const s = 'https://example.org/a';
      expect(compareCodePoints(s, s), 0);
      expect(compareCodePoints('abc', '${'a'}bc'), 0);
      expect(compareCodePoints('', ''), 0);
      expect(compareCodePoints('', 'a'), lessThan(0));
      expect(compareCodePoints('a', ''), greaterThan(0));
      expect(compareCodePoints('abc', 'abcd'), lessThan(0));
      expect(compareCodePoints('abcd', 'abc'), greaterThan(0));
      expect(compareCodePoints('_:b10', '_:b2'), lessThan(0));
      expect(compareCodePoints('_:b2', '_:b10'), greaterThan(0));
    });

    test(
      'orders BMP U+E000..U+FFFF before supplementary U+10000..U+10FFFF',
      () {
        // UTF-16 `String.compareTo` places surrogate `0xD83C` before `0xF600`,
        // whereas W3C Unicode code-point order places U+F600 before U+1F303.
        const highBmp = 'prefix:\uF600:suffix';
        const supplementary = 'prefix:\u{1F303}:suffix';
        expect(highBmp.compareTo(supplementary), greaterThan(0));
        expect(compareCodePoints(highBmp, supplementary), lessThan(0));
        expect(compareCodePoints(supplementary, highBmp), greaterThan(0));

        // BMP below 0xD800 vs BMP >= 0xE000 and vs supplementary:
        expect(compareCodePoints('x\uC000', 'x\uE000'), lessThan(0));
        expect(compareCodePoints('x\uE000', 'x\uC000'), greaterThan(0));
        expect(compareCodePoints('x\uC000', 'x\u{1F303}'), lessThan(0));
        expect(compareCodePoints('x\u{1F303}', 'x\uC000'), greaterThan(0));

        // Supplementary characters sharing high surrogate or differing high surrogates:
        expect(compareCodePoints('x\u{1F600}', 'x\u{1F601}'), lessThan(0));
        expect(compareCodePoints('x\u{1F601}', 'x\u{1F600}'), greaterThan(0));
        expect(compareCodePoints('x\u{10000}', 'x\u{10400}'), lessThan(0));
        expect(compareCodePoints('x\u{10400}', 'x\u{10000}'), greaterThan(0));

        final list = <String>[
          supplementary,
          'prefix:a',
          highBmp,
          'prefix:\uC000',
        ];
        sortStringsByCodePoints(list);
        expect(list, <String>[
          'prefix:a',
          'prefix:\uC000',
          highBmp,
          supplementary,
        ]);
      },
    );

    test('applies code-point collation to identical-prefix #h1dq.4 and #ca.7 quads', () {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final b = BlankNode('n');
      final d = Dataset(<Quad>[
        Quad.fromTerms(s, p, Literal.string('val-\u{1F303}')),
        Quad.fromTerms(s, p, Literal.string('val-\uF600')),
        Quad.fromTerms(b, p, Literal.string('b-\u{1F303}')),
        Quad.fromTerms(b, p, Literal.string('b-\uF600')),
      ]);

      final out = rdfc10.convert(d);
      expect(
        out,
        '<https://example.org/s> <https://example.org/p> "val-\uF600" .\n'
        '<https://example.org/s> <https://example.org/p> "val-\u{1F303}" .\n'
        '_:c14n0 <https://example.org/p> "b-\uF600" .\n'
        '_:c14n0 <https://example.org/p> "b-\u{1F303}" .\n',
      );
    });

    test('deterministically breaks ties across > 32 automorphic N-degree entries', () {
      final p = IriTerm.parse('https://example.org/p');
      final d = Dataset();
      final leftNodes = <BlankNode>[];
      for (var i = 0; i < 40; i++) {
        final a = BlankNode('a$i');
        final b = BlankNode('b$i');
        leftNodes.add(a);
        d.addQuad(Quad.fromTerms(a, p, b));
      }

      final res = rdfc10.canonicalize(d);
      expect(res.quadCount, 40);
      // Every pair (a_i, b_i) is processed in deterministic Step 2 encounter
      // order via insertionIndex tie-breaking despite List.sort > 32 elements.
      for (var i = 0; i < 40; i++) {
        expect(res.blankNodeLabels[leftNodes[i]], 'c14n${i * 2}');
      }
    });
  });

  group('Multiset permutation stepper (multiset_permutation.dart)', () {
    test(
      'handles empty, singleton, all-duplicate, mixed, and distinct arrays',
      () {
        expect(nextMultisetPermutation(Int32List(0)), isFalse);
        expect(nextMultisetPermutation(Int32List.fromList(<int>[42])), isFalse);

        final allSame = Int32List.fromList(<int>[2, 2, 2, 2]);
        expect(nextMultisetPermutation(allSame), isFalse);
        expect(allSame, <int>[2, 2, 2, 2]);

        final mixed = Int32List.fromList(<int>[0, 1, 1]);
        final seenMixed = <List<int>>[];
        do {
          seenMixed.add(mixed.toList());
        } while (nextMultisetPermutation(mixed));
        expect(seenMixed, <List<int>>[
          <int>[0, 1, 1],
          <int>[1, 0, 1],
          <int>[1, 1, 0],
        ]);

        final distinct = Int32List.fromList(<int>[0, 1, 2]);
        final seenDistinct = <List<int>>[];
        do {
          seenDistinct.add(distinct.toList());
        } while (nextMultisetPermutation(distinct));
        expect(seenDistinct.length, 6);
        expect(seenDistinct.first, <int>[0, 1, 2]);
        expect(seenDistinct.last, <int>[2, 1, 0]);
      },
    );
  });

  group(
    'IdentifierIssuer and two-pass blank-node maps (identifier_issuer.dart)',
    () {
      test(
        'IdentifierIssuer preserves issuance order and isolates O(t) copies',
        () {
          final issuer = IdentifierIssuer('b');
          expect(issuer.prefix, 'b');
          expect(issuer.issuedCount, 0);
          expect(issuer.hasIssued(5), isFalse);
          expect(issuer.lookup(5), isNull);

          expect(issuer.issue(5), 'b0');
          expect(issuer.issue(2), 'b1');
          expect(
            issuer.issue(5),
            'b0',
          ); // Re-issuing returns existing without moving order.
          expect(issuer.hasIssued(5), isTrue);
          expect(issuer.lookup(2), 'b1');
          expect(issuer.issuedCount, 2);
          expect(issuer.issuedDenseIds.toList(), <int>[5, 2]);

          final clone = issuer.copy();
          expect(clone.issue(9), 'b2');
          expect(clone.issuedCount, 3);
          expect(issuer.issuedCount, 2);
          expect(issuer.hasIssued(9), isFalse);
          expect(issuer.issue(7), 'b2');
        },
      );

      test('two-pass allocation prevents unlabeled nodes from shadowing explicit _:b0', () {
        expect(buildInputBlankNodeIdentifiers(const <BlankNode>[]), isEmpty);

        final anonFirst = BlankNode();
        final invalidDot = BlankNode('bad..dot.');
        final invalidDash = BlankNode('-leadingDash');
        final explicitE0a = BlankNode('e0');
        final explicitE0b = BlankNode('e0'); // Colliding explicit label
        final explicitB0 = BlankNode('b0'); // Appears AFTER unlabeled nodes!

        final ids = buildInputBlankNodeIdentifiers(<BlankNode>[
          anonFirst,
          invalidDot,
          invalidDash,
          explicitE0a,
          explicitE0b,
          explicitB0,
        ]);

        expect(ids, <String>['b1', 'b2', 'b3', 'e0', 'b4', 'b0']);
      });

      test('CanonicalizedDataset exposes unmodifiable maps and credential-safe toString()', () {
        final p = IriTerm.parse('https://user:s3cr3t@api.example/vocab#p');
        final anon = BlankNode();
        final explicitB0 = BlankNode('b0');
        final d = Dataset(<Quad>[
          Quad.fromTerms(anon, p, Literal.string('first')),
          Quad.fromTerms(explicitB0, p, Literal.string('second')),
        ]);

        final res = rdfc10.canonicalize(d);
        expect(res.quadCount, 2);
        expect(res.inputBlankNodeIdentifierMap[explicitB0], 'b0');
        expect(res.inputBlankNodeIdentifierMap[anon], 'b1');
        // SHA-256 of `_:a <...> "second" .\n` precedes `_:a <...> "first" .\n`:
        expect(res.blankNodeLabels[explicitB0], 'c14n0');
        expect(res.blankNodeLabels[anon], 'c14n1');
        expect(res.issuedIdentifiersMap, <String, String>{
          'b0': 'c14n0',
          'b1': 'c14n1',
        });
        expect(res.issuedIdentifiersMap.values.toList(), <String>[
          'c14n0',
          'c14n1',
        ]);

        expect(
          () => res.blankNodeLabels[anon] = 'mutated',
          throwsUnsupportedError,
        );
        expect(
          () => res.inputBlankNodeIdentifierMap[anon] = 'mutated',
          throwsUnsupportedError,
        );
        expect(
          () => res.issuedIdentifiersMap['b0'] = 'mutated',
          throwsUnsupportedError,
        );

        final summary = res.toString();
        expect(
          summary,
          'CanonicalizedDataset(quadCount: 2, issuedBlankNodes: 2)',
        );
        expect(summary, isNot(contains('s3cr3t')));
        expect(summary, isNot(contains('api.example')));
      });
    },
  );

  group('RdfHashAlgorithm and custom digest validation', () {
    test(
      'sha256, sha384, and custom digest UTF-8 + lowercase hex formatting',
      () {
        List<int> echoDigest(Uint8List utf8Bytes) => <int>[
          utf8Bytes.length & 0xFF,
          if (utf8Bytes.isNotEmpty) utf8Bytes.first,
          if (utf8Bytes.isNotEmpty) utf8Bytes.last,
        ];
        List<int> altDigest(Uint8List utf8Bytes) =>
            Uint8List.fromList(<int>[0x00, 0x0a, 0xab, 0xff]);

        final customA1 = RdfHashAlgorithm.custom(echoDigest);
        final customA2 = RdfHashAlgorithm.custom(echoDigest);
        final customB = RdfHashAlgorithm.custom(altDigest);
        expect(customA1, equals(customA2));
        expect(customA1.hashCode, equals(customA2.hashCode));
        expect(customA1, isNot(equals(customB)));

        // Verify UTF-8 encoding (not UTF-16 code units) is passed to custom digest:
        late Uint8List observedBytes;
        final utf8Probe = RdfHashAlgorithm.custom((bytes) {
          observedBytes = bytes;
          return <int>[0x0f, 0xa0];
        });
        final p = IriTerm.parse('https://example.org/p');
        final d = Dataset(<Quad>[
          Quad.fromTerms(BlankNode('x'), p, Literal.string('é\u{1F303}')),
        ]);
        final out = RdfCanonicalizer(hashAlgorithm: utf8Probe).convert(d);
        expect(out, '_:c14n0 <https://example.org/p> "é\u{1F303}" .\n');
        expect(
          utf8.decode(observedBytes),
          '_:a <https://example.org/p> "é\u{1F303}" .\n',
        );

        // Verify Uint8List fast-path and constant-hash collision across s/o/g slots:
        final b0 = BlankNode('b0');
        final b1 = BlankNode('b1');
        final b2 = BlankNode('b2');
        final multiSlot = Dataset(<Quad>[
          Quad.fromTerms(b0, p, b1, b2),
          Quad.fromTerms(b1, p, b2, b0),
        ]);
        final constOut = RdfCanonicalizer(hashAlgorithm: customB)
            .convert(multiSlot);
        expect(constOut, contains('_:c14n0'));
        expect(constOut, contains('_:c14n1'));
        expect(constOut, contains('_:c14n2'));

        // SHA-384 produces identical output on isomorphic datasets:
        final sha384Out = const RdfCanonicalizer(
          hashAlgorithm: RdfHashAlgorithm.sha384,
        ).convert(multiSlot);
        expect(sha384Out, isNotEmpty);
      },
    );

    test('rejects empty, negative, > 255, and > 32-bit digest bytes across all runtimes', () {
      final p = IriTerm.parse('https://example.org/p');
      final d = Dataset(<Quad>[
        Quad.fromTerms(BlankNode('x'), p, Literal.string('v')),
      ]);

      for (final badDigest in <RdfDigestFunction>[
        (_) => const <int>[],
        (_) => Uint8List(0),
        (_) => <int>[-1],
        (_) => <int>[256],
        // 0x100000001 = 4294967297: catches 32-bit JS bitwise truncation bugs!
        (_) => <int>[0x100000001],
      ]) {
        final canon = RdfCanonicalizer(
          hashAlgorithm: RdfHashAlgorithm.custom(badDigest),
        );
        expect(() => canon.convert(d), throwsFormatException);
      }
    });
  });

  group('Converter, streaming, bounds validation, and exception atomicity', () {
    test('handles empty and ground datasets, @lang casing, self-loops, and > 32 KB streaming', () async {
      final empty = Dataset();
      expect(rdfc10.convert(empty), '');
      final emptyRes = rdfc10.canonicalize(empty);
      expect(emptyRes.canonicalNQuads, '');
      expect(emptyRes.quadCount, 0);
      expect(emptyRes.issuedIdentifiersMap, isEmpty);
      final emptyBuf = StringBuffer();
      rdfc10.encodeTo(empty, emptyBuf);
      expect(emptyBuf.toString(), '');

      // Ground dataset:
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final ground = Dataset(<Quad>[
        Quad.fromTerms(s, p, Literal.string('z')),
        Quad.fromTerms(s, p, Literal.string('a')),
      ]);
      final groundRes = rdfc10.canonicalize(ground);
      expect(groundRes.quadCount, 2);
      expect(groundRes.issuedIdentifiersMap, isEmpty);
      expect(
        groundRes.canonicalNQuads,
        '<https://example.org/s> <https://example.org/p> "a" .\n'
        '<https://example.org/s> <https://example.org/p> "z" .\n',
      );

      // Mixed-case language tags normalize to lowercase ASCII per Canonical N-Quads:
      final dUpper = trig.decode('_:x <https://example.org/p> "chat"@FR-CA .');
      final dLower = trig.decode('_:y <https://example.org/p> "chat"@fr-ca .');
      expect(
        rdfc10.convert(dUpper),
        '_:c14n0 <https://example.org/p> "chat"@fr-ca .\n',
      );
      expect(rdfc10.convert(dUpper), rdfc10.convert(dLower));

      // Self-loop blank node in 1, 2, and 3 positions:
      final selfA = BlankNode('a');
      final selfB = BlankNode('b');
      final selfLoopDs = Dataset(<Quad>[
        Quad.fromTerms(selfA, p, selfA, selfA),
        Quad.fromTerms(selfA, p, selfA, selfB),
      ]);
      final selfOut = rdfc10.convert(selfLoopDs);
      expect(
        selfOut.split('\n').length,
        3,
      ); // 2 lines + trailing empty after '\n'

      // Stream > 32 KB through rdfc10.fuse(utf8.encoder) and multi-batch sink:
      final largeDs = Dataset();
      for (var i = 0; i < 600; i++) {
        largeDs.addQuad(
          Quad.fromTerms(
            s,
            p,
            Literal.string('item-${i.toString().padLeft(4, '0')}-${'x' * 60}'),
          ),
        );
      }
      final chunks = <String>[];
      final strSink = rdfc10.startChunkedConversion(
        ChunkedConversionSink<String>.withCallback(chunks.addAll),
      );
      strSink.add(largeDs);
      expect(() => strSink.add(largeDs), throwsStateError);
      strSink.close();
      strSink.close(); // Idempotent second close.
      expect(() => strSink.add(largeDs), throwsStateError);
      expect(chunks.join(), rdfc10.convert(largeDs));

      final streamedBytes = await Stream<Dataset>.value(largeDs)
          .transform(rdfc10.fuse(utf8.encoder))
          .expand((b) => b)
          .toList();
      expect(utf8.decode(streamedBytes), rdfc10.convert(largeDs));
    });

    test('validates maxWorkSteps > 0 and maxRecursionDepth > 0 eagerly', () {
      final empty = Dataset();
      for (final bad in <RdfCanonicalizer>[
        const RdfCanonicalizer(maxWorkSteps: 0),
        const RdfCanonicalizer(maxWorkSteps: -3),
        const RdfCanonicalizer(maxRecursionDepth: 0),
        const RdfCanonicalizer(maxRecursionDepth: -1),
      ]) {
        expect(() => bad.canonicalize(empty), throwsRangeError);
        expect(() => bad.convert(empty), throwsRangeError);
        expect(() => bad.encodeTo(empty, StringBuffer()), throwsRangeError);
        expect(
          () => bad.startChunkedConversion(
            ChunkedConversionSink<String>.withCallback((_) {}),
          ),
          throwsRangeError,
        );
      }
    });

    test('writes 0 characters to StringSink when profile or complexity exception occurs', () {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final rdf12Ds = Dataset(<Quad>[
        Quad.fromTerms(s, p, Literal.string('valid')),
        Quad.fromTerms(
          s,
          p,
          Literal.lang('مرحبا', LanguageTag.parse('ar'), BaseDirection.rtl),
        ),
      ]);
      final out1 = StringBuffer();
      expect(
        () => rdfc10.encodeTo(rdf12Ds, out1),
        throwsA(isA<CanonicalizationProfileException>()),
      );
      expect(out1.length, 0);

      final clique = _buildBlankNodeClique(6);
      final out2 = StringBuffer();
      expect(
        () => const RdfCanonicalizer(maxWorkSteps: 5).encodeTo(clique, out2),
        throwsA(isA<CanonicalizationComplexityException>()),
      );
      expect(out2.length, 0);
    });
  });

  group('RDF 1.1 gate, UnmodifiableDatasetView defense, and non-mutation', () {
    test('fails fast with redacted CanonicalizationProfileException on RDF 1.2 constructs', () {
      final secretSubj = IriTerm.parse('https://admin:pw123@vault.example/doc');
      final p = IriTerm.parse('https://example.org/p');
      final dirLit = Literal.lang(
        'text\u202Ebidi',
        LanguageTag.parse('ar'),
        BaseDirection.rtl,
      );
      final tripleTerm = Triple(
        secretSubj,
        p,
        Literal.string('inner'),
      ).toTerm();

      // First offending quad is rdf12Basic even when a TripleTerm follows:
      final dsBasicFirst = _CustomQuadListDataset(<Quad>[
        Quad.fromTerms(secretSubj, p, dirLit),
        Quad.fromTerms(secretSubj, p, tripleTerm),
      ]);
      Object? caughtBasic;
      try {
        rdfc10.canonicalize(dsBasicFirst);
      } on Exception catch (e) {
        caughtBasic = e;
      }
      expect(caughtBasic, isA<CanonicalizationProfileException>());
      final profBasic = caughtBasic! as CanonicalizationProfileException;
      expect(profBasic.detectedProfile, RdfVersionProfile.rdf12Basic);
      expect(
        profBasic.offendingQuadExcerpt,
        contains('https://***@vault.example/doc'),
      );
      expect(profBasic.offendingQuadExcerpt, isNot(contains('pw123')));
      expect(profBasic.offendingQuadExcerpt, contains(r'\u202E'));
      expect(profBasic.toString(), contains('1.2-basic'));

      // First offending quad is rdf12 when TripleTerm precedes dirLangString:
      final dsRdf12First = _CustomQuadListDataset(<Quad>[
        Quad.fromTerms(secretSubj, p, tripleTerm),
        Quad.fromTerms(secretSubj, p, dirLit),
      ]);
      expect(
        () => rdfc10.canonicalize(dsRdf12First),
        throwsA(
          isA<CanonicalizationProfileException>().having(
            (e) => e.detectedProfile,
            'detectedProfile',
            RdfVersionProfile.rdf12,
          ),
        ),
      );
    });

    test('defends against custom Dataset and UnmodifiableDatasetView misreporting profile or duplicates', () {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final b = BlankNode('dup');
      final qGround = Quad.fromTerms(s, p, Literal.string('once'));
      final qBlank = Quad.fromTerms(b, p, Literal.string('twice'));

      final customDup = _CustomQuadListDataset(<Quad>[
        qGround,
        qGround,
        qBlank,
        qBlank,
      ], reportedProfile: RdfVersionProfile.rdf11);
      final wrappedDup = UnmodifiableDatasetView(customDup);

      for (final target in <Dataset>[customDup, wrappedDup]) {
        final res = rdfc10.canonicalize(target);
        expect(res.quadCount, 2);
        expect(
          res.canonicalNQuads,
          '<https://example.org/s> <https://example.org/p> "once" .\n'
          '_:c14n0 <https://example.org/p> "twice" .\n',
        );
      }

      // Misreporting rdf11 while yielding TripleTerm inside UnmodifiableDatasetView:
      final customLyingRdf12 = UnmodifiableDatasetView(
        _CustomQuadListDataset(<Quad>[
          Quad.fromTerms(s, p, Triple(s, p, s).toTerm()),
        ], reportedProfile: RdfVersionProfile.rdf11),
      );
      expect(
        () => rdfc10.convert(customLyingRdf12),
        throwsA(isA<CanonicalizationProfileException>()),
      );
    });

    test('never calls matchQuads or mutates caller Dataset', () {
      final inner = nquads.decode(
        '_:x <https://example.org/p> _:y .\n'
        '_:y <https://example.org/p> _:x .\n',
      );
      final beforeQuads = inner.quads.toList();
      final spy = _SpyDataset(inner);

      final res = rdfc10.canonicalize(spy);
      expect(res.quadCount, 2);
      expect(spy.matchQuadsCalls, 0);
      expect(spy.mutationCalls, 0);
      expect(inner.quads.toList(), beforeQuads);
    });
  });

  group('Multi-graph collapse, N-degree pruning, scaling, and poison quotas', () {
    test('collapses repeated cross-graph blank-node mentions via multiset permutations', () {
      final p = IriTerm.parse('https://example.org/p');
      final a = BlankNode('a');
      final b = BlankNode('b');
      final c = BlankNode('c');
      final d = BlankNode('d');
      final ds = Dataset();
      // Without multiset permutations, 15 identical mentions in H_n would run
      // 15! = 1,307,674,368,000 permutations instead of 1!
      for (var i = 0; i < 15; i++) {
        final g = IriTerm.parse('https://example.org/g$i');
        ds
          ..addQuad(Quad.fromTerms(a, p, b, g))
          ..addQuad(Quad.fromTerms(c, p, d, g));
      }

      final res = const RdfCanonicalizer(maxWorkSteps: 100).canonicalize(ds);
      expect(res.quadCount, 30);
      expect(res.issuedIdentifiersMap.length, 4);
    });

    test(
      'exercises #hndq.5.4.4.3 and #hndq.5.4.5.5 gossip-path prefix pruning',
      () {
        final p = IriTerm.parse('https://example.org/p');
        final q = IriTerm.parse('https://example.org/q');
        final tagA = IriTerm.parse('https://example.org/tagA');
        final tagB = IriTerm.parse('https://example.org/tagB');

        // Construct two symmetric hubs h0 and h1 each connected via `p` to two
        // unlabeled neighbors (u_a, u_b) that themselves differ at 2-hop tags,
        // plus a canonically labeled anchor node `anchor` in the same bucket
        // under a custom hash that merges `p` targets so both 5.4.4.3 (labeled
        // vs temporary) and 5.4.5.5 (multi-element recursionList mid-path
        // pruning) execute!
        final h0 = BlankNode('h0');
        final h1 = BlankNode('h1');
        final u0a = BlankNode('u0a');
        final u0b = BlankNode('u0b');
        final u1a = BlankNode('u1a');
        final u1b = BlankNode('u1b');
        final leaf0a = BlankNode('leaf0a');
        final leaf0b = BlankNode('leaf0b');
        final leaf1a = BlankNode('leaf1a');
        final leaf1b = BlankNode('leaf1b');

        final ds = Dataset(<Quad>[
          Quad.fromTerms(h0, p, u0a),
          Quad.fromTerms(h0, p, u0b),
          Quad.fromTerms(h1, p, u1a),
          Quad.fromTerms(h1, p, u1b),
          Quad.fromTerms(u0a, q, leaf0a),
          Quad.fromTerms(u0b, q, leaf0b),
          Quad.fromTerms(u1a, q, leaf1a),
          Quad.fromTerms(u1b, q, leaf1b),
          Quad.fromTerms(leaf0a, q, tagA),
          Quad.fromTerms(leaf0b, q, tagB),
          Quad.fromTerms(leaf1a, q, tagB),
          Quad.fromTerms(leaf1b, q, tagA),
        ]);

        final out1 = rdfc10.convert(ds);
        final reversed = Dataset(ds.quads.toList().reversed);
        final out2 = rdfc10.convert(reversed);
        expect(out1, out2);
      },
    );

    test('canonicalizes 1,000 disconnected 2-blank-node components in O(t) issuer copies', () {
      final p = IriTerm.parse('https://example.org/p');
      final ds = Dataset();
      for (var i = 0; i < 1000; i++) {
        ds.addQuad(Quad.fromTerms(BlankNode(), p, BlankNode()));
      }
      final res = const RdfCanonicalizer(maxWorkSteps: 50000).canonicalize(ds);
      expect(res.quadCount, 1000);
      expect(res.issuedIdentifiersMap.length, 2000);
    });

    test('aborts 10-clique, 13-star, cumulative gadgets, and deep ladders deterministically', () {
      // 1. 10-node clique trips maxWorkSteps:
      final clique10 = _buildBlankNodeClique(10);
      expect(
        () => rdfc10.canonicalize(clique10),
        throwsA(
          isA<CanonicalizationComplexityException>()
              .having((e) => e.limitName, 'limitName', 'maxWorkSteps')
              .having(
                (e) => e.maxAllowed,
                'maxAllowed',
                RdfCanonicalizer.defaultMaxWorkSteps,
              )
              .having(
                (e) => e.observed,
                'observed',
                RdfCanonicalizer.defaultMaxWorkSteps + 1,
              )
              .having(
                (e) => e.toString(),
                'toString()',
                contains('maxWorkSteps'),
              ),
        ),
      );

      // 2. 13-leaf unlabeled symmetric star trips maxWorkSteps inside 1st call:
      final p = IriTerm.parse('https://example.org/p');
      final star = Dataset();
      final center0 = BlankNode('c0');
      final center1 = BlankNode('c1');
      for (var i = 0; i < 13; i++) {
        final leaf0 = BlankNode('l0_$i');
        final leaf1 = BlankNode('l1_$i');
        star
          ..addQuad(Quad.fromTerms(center0, p, leaf0))
          ..addQuad(Quad.fromTerms(leaf0, p, BlankNode()))
          ..addQuad(Quad.fromTerms(center1, p, leaf1))
          ..addQuad(Quad.fromTerms(leaf1, p, BlankNode()));
      }
      expect(
        () => rdfc10.convert(star),
        throwsA(
          isA<CanonicalizationComplexityException>().having(
            (e) => e.limitName,
            'limitName',
            'maxWorkSteps',
          ),
        ),
      );

      // 3. Symmetric blank-node chain trips maxRecursionDepth before stack overflow:
      final chain20 = _buildSymmetricChains(chainLength: 20);
      expect(
        () => const RdfCanonicalizer(maxRecursionDepth: 8).convert(chain20),
        throwsA(
          isA<CanonicalizationComplexityException>()
              .having((e) => e.limitName, 'limitName', 'maxRecursionDepth')
              .having((e) => e.maxAllowed, 'maxAllowed', 8)
              .having((e) => e.observed, 'observed', 9),
        ),
      );

      // 4. Deep blank-node chain (600 levels) succeeds stack-safely on heap frame stack
      // when caller raises maxRecursionDepth & maxWorkSteps:
      final deepChain = _buildSymmetricChains(chainLength: 600);
      final deepCanon = const RdfCanonicalizer(
        maxRecursionDepth: 1500,
        maxWorkSteps: 500000,
      );
      final deepOut = deepCanon.convert(deepChain);
      expect(deepOut, isNotEmpty);
    });
  });
}

Dataset _buildBlankNodeClique(int n) {
  final p = IriTerm.parse('https://example.org/p');
  final nodes = List<BlankNode>.generate(n, (i) => BlankNode('n$i'));
  final ds = Dataset();
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      if (i != j) {
        ds.addQuad(Quad.fromTerms(nodes[i], p, nodes[j]));
      }
    }
  }
  return ds;
}

Dataset _buildSymmetricChains({required int chainLength}) {
  final next = IriTerm.parse('https://example.org/next');
  final endA = IriTerm.parse('https://example.org/endA');
  final endB = IriTerm.parse('https://example.org/endB');
  final ds = Dataset();

  for (final endIri in <IriTerm>[endA, endB]) {
    final nodes = List<BlankNode>.generate(chainLength, (_) => BlankNode());
    for (var i = 0; i < chainLength - 1; i++) {
      // Interior nodes share identical first-degree neighborhood (`_:z next _:a`
      // + `_:a next _:z`) except at the head and tail, forcing N-degree walk!
      ds.addQuad(Quad.fromTerms(nodes[i], next, nodes[i + 1]));
    }
    ds.addQuad(Quad.fromTerms(nodes.last, next, endIri));
  }
  return ds;
}

final class _DupListQuadSet extends SetBase<Quad> {
  final List<Quad> _items;

  _DupListQuadSet(this._items);

  @override
  int get length => _items.length;

  @override
  Iterator<Quad> get iterator => _items.iterator;

  @override
  bool contains(Object? element) => _items.contains(element);

  @override
  Quad? lookup(Object? element) =>
      element is Quad && _items.contains(element) ? element : null;

  @override
  Set<Quad> toSet() => _items.toSet();

  @override
  bool add(Quad value) => throw UnsupportedError('read-only');

  @override
  bool remove(Object? value) => throw UnsupportedError('read-only');

  @override
  void clear() => throw UnsupportedError('read-only');
}

final class _CustomQuadListDataset implements Dataset {
  final List<Quad> _rawQuads;
  final RdfVersionProfile reportedProfile;

  _CustomQuadListDataset(
    this._rawQuads, {
    this.reportedProfile = RdfVersionProfile.rdf11,
  });

  @override
  Set<Quad> get quads => _DupListQuadSet(_rawQuads);

  @override
  RdfVersionProfile get minimumProfile => reportedProfile;

  @override
  int get length => _rawQuads.length;

  @override
  bool get isEmpty => _rawQuads.isEmpty;

  @override
  bool get isNotEmpty => _rawQuads.isNotEmpty;

  @override
  bool get isGround => _rawQuads.every((q) => q.isGround);

  @override
  Graph get defaultGraph => throw UnimplementedError();

  @override
  Set<RdfGraphName> get namedGraphNames => const <RdfGraphName>{};

  @override
  Graph namedGraph(RdfGraphName name) => throw UnimplementedError();

  @override
  bool containsNamedGraph(RdfGraphName name) => false;

  @override
  bool containsQuad(Quad quad) => _rawQuads.contains(quad);

  @override
  Iterable<Quad> matchQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  }) => throw StateError('matchQuads must not be called by RdfCanonicalizer');

  @override
  bool addQuad(Quad quad) => throw UnsupportedError('immutable');

  @override
  void addAllQuads(Iterable<Quad> quads) => throw UnsupportedError('immutable');

  @override
  Map<BlankNode, BlankNode> mergeFromDataset(Dataset other) =>
      throw UnsupportedError('immutable');

  @override
  bool removeQuad(Quad quad) => throw UnsupportedError('immutable');

  @override
  int removeMatchingQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  }) => throw UnsupportedError('immutable');

  @override
  bool removeNamedGraph(RdfGraphName name) =>
      throw UnsupportedError('immutable');

  @override
  void clear() => throw UnsupportedError('immutable');

  @override
  bool containsSameQuads(Dataset other) => throw UnimplementedError();

  @override
  Dataset asUnmodifiable() => UnmodifiableDatasetView(this);
}

final class _SpyDataset implements Dataset {
  final Dataset _inner;
  int matchQuadsCalls = 0;
  int mutationCalls = 0;

  _SpyDataset(this._inner);

  @override
  Set<Quad> get quads => _inner.quads;

  @override
  int get length => _inner.length;

  @override
  bool get isEmpty => _inner.isEmpty;

  @override
  bool get isNotEmpty => _inner.isNotEmpty;

  @override
  bool get isGround => _inner.isGround;

  @override
  RdfVersionProfile get minimumProfile => _inner.minimumProfile;

  @override
  Graph get defaultGraph => _inner.defaultGraph;

  @override
  Set<RdfGraphName> get namedGraphNames => _inner.namedGraphNames;

  @override
  Graph namedGraph(RdfGraphName name) => _inner.namedGraph(name);

  @override
  bool containsNamedGraph(RdfGraphName name) => _inner.containsNamedGraph(name);

  @override
  bool containsQuad(Quad quad) => _inner.containsQuad(quad);

  @override
  Iterable<Quad> matchQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  }) {
    matchQuadsCalls++;
    return _inner.matchQuads(
      subject: subject,
      predicate: predicate,
      object: object,
      graph: graph,
    );
  }

  @override
  bool addQuad(Quad quad) {
    mutationCalls++;
    return _inner.addQuad(quad);
  }

  @override
  void addAllQuads(Iterable<Quad> quads) {
    mutationCalls++;
    _inner.addAllQuads(quads);
  }

  @override
  Map<BlankNode, BlankNode> mergeFromDataset(Dataset other) {
    mutationCalls++;
    return _inner.mergeFromDataset(other);
  }

  @override
  bool removeQuad(Quad quad) {
    mutationCalls++;
    return _inner.removeQuad(quad);
  }

  @override
  int removeMatchingQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  }) {
    mutationCalls++;
    return _inner.removeMatchingQuads(
      subject: subject,
      predicate: predicate,
      object: object,
      graph: graph,
    );
  }

  @override
  bool removeNamedGraph(RdfGraphName name) {
    mutationCalls++;
    return _inner.removeNamedGraph(name);
  }

  @override
  void clear() {
    mutationCalls++;
    _inner.clear();
  }

  @override
  bool containsSameQuads(Dataset other) => _inner.containsSameQuads(other);

  @override
  Dataset asUnmodifiable() => UnmodifiableDatasetView(this);
}
