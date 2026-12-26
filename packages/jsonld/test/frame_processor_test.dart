import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jsonld/http_loader.dart';
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:test/test.dart';

final class _LazyTripleSet extends SetBase<Triple> {
  final int _length;
  final Iterable<Triple> Function() _generate;

  _LazyTripleSet(this._length, this._generate);

  @override
  int get length => _length;

  @override
  Iterator<Triple> get iterator => _generate().iterator;

  @override
  bool add(Triple value) => throw UnsupportedError('read-only');

  @override
  bool contains(Object? element) => throw UnsupportedError('read-only');

  @override
  Triple? lookup(Object? element) => throw UnsupportedError('read-only');

  @override
  bool remove(Object? value) => throw UnsupportedError('read-only');

  @override
  Set<Triple> toSet() => Set<Triple>.of(_generate());
}

final class _LazyDefaultGraph implements Graph {
  @override
  final Set<Triple> triples;

  _LazyDefaultGraph(int count, Iterable<Triple> Function() generate)
    : triples = _LazyTripleSet(count, generate);

  @override
  int get length => triples.length;

  @override
  bool get isEmpty => triples.isEmpty;

  @override
  bool get isNotEmpty => triples.isNotEmpty;

  @override
  RdfVersionProfile get minimumProfile => RdfVersionProfile.rdf11;

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

final class _LazyRdf11Dataset implements Dataset {
  @override
  final Graph defaultGraph;

  _LazyRdf11Dataset(int count, Iterable<Triple> Function() generate)
    : defaultGraph = _LazyDefaultGraph(count, generate);

  @override
  int get length => defaultGraph.length;

  @override
  bool get isEmpty => defaultGraph.isEmpty;

  @override
  bool get isNotEmpty => defaultGraph.isNotEmpty;

  @override
  RdfVersionProfile get minimumProfile => RdfVersionProfile.rdf11;

  @override
  Set<RdfGraphName> get namedGraphNames => const <RdfGraphName>{};

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

void main() {
  group('frame* & frameFromRdf* sync/async parity & omitGraph return-shape matrix', () {
    test('maintains sync/async parity across all JsonLdInput variants and enforces 0 / 1 / >= 2 omitGraph and compactArrays shapes', () async {
      const inputJson = '''
{
  "@context": {
    "@version": 1.1,
    "ex": "https://example.org/",
    "Book": "ex:Book",
    "Author": "ex:Author",
    "title": "ex:title",
    "author": {"@id": "ex:author", "@type": "@id"}
  },
  "@graph": [
    {"@id": "ex:b1", "@type": "Book", "title": "Logic", "author": "ex:a1"},
    {"@id": "ex:b2", "@type": "Book", "title": "Graphs", "author": "ex:a1"},
    {"@id": "ex:a1", "@type": "Author", "title": "Ada"}
  ]
}
''';
      const frame2Matches = '''
{
  "@context": {
    "@version": 1.1,
    "ex": "https://example.org/",
    "items": "@graph",
    "Book": "ex:Book",
    "title": "ex:title",
    "author": "ex:author"
  },
  "@type": "Book",
  "author": {"@embed": "@once"}
}
''';

      // Verify parity across `.json`, `.utf8`, `.parsed`, `.iri`, and `.remote`:
      final docUrl = Iri.parse('https://example.org/data.jsonld');
      final frameUrl = Iri.parse('https://example.org/frame.jsonld');
      final loader = InMemoryDocumentLoader(<Iri, RemoteDocument>{
        docUrl: RemoteDocument.json(inputJson, documentUrl: docUrl),
        frameUrl: RemoteDocument.json(frame2Matches, documentUrl: frameUrl),
      });

      final expectedMulti = frame(
        const JsonLdInput.json(inputJson),
        const JsonLdInput.json(frame2Matches),
        options: const JsonLdFrameOptions(ordered: true),
      );
      expect(
        await frameAsync(
          JsonLdInput.utf8(utf8.encode(inputJson)),
          JsonLdInput.utf8(utf8.encode(frame2Matches)),
          options: const JsonLdFrameOptions(ordered: true),
        ),
        equals(expectedMulti),
      );
      expect(
        frame(
          JsonLdInput.iri(docUrl),
          JsonLdInput.iri(frameUrl),
          options: const JsonLdFrameOptions(ordered: true),
          documentLoader: loader.call,
        ),
        equals(expectedMulti),
      );
      expect(
        await frameAsync(
          JsonLdInput.remote(
            RemoteDocument.json(inputJson, documentUrl: docUrl),
          ),
          JsonLdInput.remote(
            RemoteDocument.json(frame2Matches, documentUrl: frameUrl),
          ),
          options: const JsonLdFrameOptions(ordered: true),
        ),
        equals(expectedMulti),
      );

      // >= 2 matches wrap under `items` (`@graph` alias) regardless of `omitGraph`:
      expect(expectedMulti['items'], isA<List<Object?>>());
      expect((expectedMulti['items'] as List<Object?>).length, 2);
      expect(
        frame(
          const JsonLdInput.json(inputJson),
          const JsonLdInput.json(frame2Matches),
          options: const JsonLdFrameOptions(omitGraph: false, ordered: true),
        ),
        equals(expectedMulti),
      );

      // 0 matches: `omitGraph: true` -> `{'@context': ...}` (or `{}` when no
      // context), vs `omitGraph: false` -> `{'@context': ..., 'items': []}`:
      const frame0Matches = '''
{
  "@context": {"@version": 1.1, "items": "@graph"},
  "@type": "https://example.org/Missing"
}
''';
      final zeroOmitTrue = frame(
        const JsonLdInput.json(inputJson),
        const JsonLdInput.json(frame0Matches),
      );
      expect(zeroOmitTrue.keys.toList(), equals(<String>['@context']));
      final zeroNoCtx = frame(
        const JsonLdInput.json(inputJson),
        const JsonLdInput.json('{"@type": "https://example.org/Missing"}'),
      );
      expect(zeroNoCtx, isEmpty);

      final zeroOmitFalse = frame(
        const JsonLdInput.json(inputJson),
        const JsonLdInput.json(frame0Matches),
        options: const JsonLdFrameOptions(omitGraph: false),
      );
      expect(zeroOmitFalse['items'], equals(const <Object?>[]));

      // 1 match: `omitGraph: true` unwraps onto root when `compactArrays: true`
      // and wraps under `items` when `compactArrays: false` or `omitGraph: false`:
      const frame1Match = '''
{
  "@context": {
    "@version": 1.1,
    "ex": "https://example.org/",
    "items": "@graph",
    "Author": "ex:Author",
    "title": "ex:title"
  },
  "@type": "Author"
}
''';
      final oneOmitTrue = frame(
        const JsonLdInput.json(inputJson),
        const JsonLdInput.json(frame1Match),
      );
      expect(oneOmitTrue.containsKey('items'), isFalse);
      expect(oneOmitTrue['@id'], 'ex:a1');
      expect(oneOmitTrue['title'], 'Ada');

      final oneCompactArraysFalse = frame(
        const JsonLdInput.json(inputJson),
        const JsonLdInput.json(frame1Match),
        options: const JsonLdFrameOptions(compactArrays: false),
      );
      expect((oneCompactArraysFalse['items'] as List<Object?>).length, 1);

      final oneOmitFalse = frame(
        const JsonLdInput.json(inputJson),
        const JsonLdInput.json(frame1Match),
        options: const JsonLdFrameOptions(omitGraph: false),
      );
      expect((oneOmitFalse['items'] as List<Object?>).length, 1);

      // 1 single-reference blank node pruned to `{}` under `@explicit: true`:
      // `omitGraph: true` -> `{}` (indistinguishable from 0 matches without
      // `omitGraph: false`), while `omitGraph: false` -> `{'@graph': [{}]}`!
      const singleBnodeInput = '{"https://example.org/p": "v"}';
      const explicitEmptyFrame = '{"@explicit": true}';
      expect(
        frame(
          const JsonLdInput.json(singleBnodeInput),
          const JsonLdInput.json(explicitEmptyFrame),
        ),
        equals(const <String, Object?>{}),
      );
      expect(
        frame(
          const JsonLdInput.json(singleBnodeInput),
          const JsonLdInput.json(explicitEmptyFrame),
          options: const JsonLdFrameOptions(omitGraph: false),
        ),
        equals(<String, Object?>{
          '@graph': <Object?>[<String, Object?>{}],
        }),
      );

      // Returned map is detached and mutable:
      oneOmitTrue['mutated'] = true;
      final freshOne = frame(
        const JsonLdInput.json(inputJson),
        const JsonLdInput.json(frame1Match),
      );
      expect(freshOne.containsKey('mutated'), isFalse);
    });
  });

  group('frameFromRdf* encoder parity, >= 500,001-quad headroom & RDF 1.1 profile guard', () {
    test('matches frame(JsonLdEncoder(...).convert(dataset), frame) identically across named graphs, rdf:List, compound-literal / i18n-datatype, and multi-ref blank nodes', () async {
      final ex = 'https://example.org/';
      final rdfFirst = Rdf.first;
      final rdfRest = Rdf.rest;
      final rdfNil = Rdf.nil;
      final rdfType = Rdf.type;
      final rdfValue = IriTerm.parse(
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#value',
      );
      final rdfLanguage = IriTerm.parse(
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#language',
      );
      final rdfDirection = IriTerm.parse(
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#direction',
      );

      final s1 = IriTerm.parse('${ex}s1');
      final g1 = IriTerm.parse('${ex}g1');
      final sharedBnode = BlankNode('shared_custom');
      final listHead = BlankNode('list_h');
      final listTail = BlankNode('list_t');
      final cl1 = BlankNode('cl_dup_1');
      final cl2 = BlankNode('cl_dup_2');

      final dataset = Dataset(<Quad>[
        // Multi-referenced blank node (`s1 -> sharedBnode` via two predicates):
        Quad(Triple(s1, rdfType, IriTerm.parse('${ex}Doc'))),
        Quad(Triple(s1, IriTerm.parse('${ex}primary'), sharedBnode)),
        Quad(Triple(s1, IriTerm.parse('${ex}secondary'), sharedBnode)),
        Quad(
          Triple(
            sharedBnode,
            IriTerm.parse('${ex}count'),
            Literal.typed('42', Xsd.integer),
          ),
        ),
        // `rdf:List` (`["first", sharedBnode]`):
        Quad(Triple(s1, IriTerm.parse('${ex}items'), listHead)),
        Quad(Triple(listHead, rdfFirst, Literal.string('first'))),
        Quad(Triple(listHead, rdfRest, listTail)),
        Quad(Triple(listTail, rdfFirst, sharedBnode)),
        Quad(Triple(listTail, rdfRest, rdfNil)),
        // Duplicate `compound-literal` blank nodes folding to identical value
        // maps (verifying `NodeMapGenerator` deduplication):
        Quad(Triple(s1, IriTerm.parse('${ex}dirNote'), cl1)),
        Quad(Triple(cl1, rdfValue, Literal.string('مرحبا'))),
        Quad(Triple(cl1, rdfLanguage, Literal.string('ar'))),
        Quad(Triple(cl1, rdfDirection, Literal.string('rtl'))),
        Quad(Triple(s1, IriTerm.parse('${ex}dirNote'), cl2)),
        Quad(Triple(cl2, rdfValue, Literal.string('مرحبا'))),
        Quad(Triple(cl2, rdfLanguage, Literal.string('ar'))),
        Quad(Triple(cl2, rdfDirection, Literal.string('rtl'))),
        // `i18n-datatype` literal in named graph `g1`:
        Quad(Triple(s1, IriTerm.parse('${ex}gLink'), g1)),
        Quad(
          Triple(
            IriTerm.parse('${ex}inGraph'),
            IriTerm.parse('${ex}i18nLabel'),
            Literal.typed(
              'שלום',
              IriTerm.parse('https://www.w3.org/ns/i18n#he_rtl'),
            ),
          ),
          g1,
        ),
      ]);

      const frameInput = JsonLdInput.json('''
{
  "@context": {
    "@version": 1.1,
    "ex": "https://example.org/",
    "items": {"@id": "ex:items", "@container": "@list"}
  },
  "@type": "ex:Doc"
}
''');

      for (final (dirMode, nativeTypes, useRdfType, frameDef)
          in <(RdfDirectionMode?, bool, bool, bool)>[
            (RdfDirectionMode.compoundLiteral, true, false, false),
            (RdfDirectionMode.i18nDatatype, false, true, true),
          ]) {
        final fromRdfOpts = JsonLdFrameFromRdfOptions(
          rdfDirection: dirMode,
          useNativeTypes: nativeTypes,
          useRdfType: useRdfType,
          frameDefault: frameDef,
          omitGraph: false,
          ordered: true,
        );
        final frameOpts = JsonLdFrameOptions(
          frameDefault: frameDef,
          omitGraph: false,
          ordered: true,
        );
        final encodedJson = JsonLdEncoder(
          rdfDirection: dirMode,
          useNativeTypes: nativeTypes,
          useRdfType: useRdfType,
          ordered: false,
          preserveBlankNodeLabels: false,
        ).convert(dataset);

        final viaEncoder = frame(
          JsonLdInput.json(encodedJson),
          frameInput,
          options: frameOpts,
        );
        final viaFrameFromRdfSync = frameFromRdf(
          dataset,
          frameInput,
          options: fromRdfOpts,
        );
        final viaFrameFromRdfAsync = await frameFromRdfAsync(
          dataset,
          frameInput,
          options: fromRdfOpts,
        );

        expect(viaFrameFromRdfSync, equals(viaEncoder));
        expect(viaFrameFromRdfAsync, equals(viaEncoder));
      }
    });

    test('frames >= 500,001-quad literal Dataset under default JsonLdQuotas()', () async {
      // Yield a browser macrotask window so sibling Chrome test iframes parse
      // and connect without waiting behind back-to-back 500k-quad runs:
      await Future<void>.delayed(const Duration(milliseconds: 100));
      const subjectCount = 1000;
      const predCount = 501;
      const expectedQuadCount = subjectCount * predCount; // 501,000

      final subjects = List<IriTerm>.generate(
        subjectCount,
        (i) => IriTerm.parse('https://example.org/s$i'),
        growable: false,
      );
      final preds = List<IriTerm>.generate(
        predCount,
        (j) => IriTerm.parse('https://example.org/p$j'),
        growable: false,
      );
      final lit = Literal.string('v');

      final literalDataset = _LazyRdf11Dataset(expectedQuadCount, () sync* {
        for (var i = 0; i < subjectCount; i++) {
          final s = subjects[i];
          for (var j = 0; j < predCount; j++) {
            yield Triple(s, preds[j], lit);
          }
        }
      });
      expect(literalDataset.length, expectedQuadCount);

      final litOut = frameFromRdf(
        literalDataset,
        const JsonLdInput.json('{"@id": "https://example.org/s0"}'),
        options: const JsonLdFrameFromRdfOptions(
          omitGraph: false,
          compactToRelative: false,
        ),
      );
      expect((litOut['@graph'] as List<Object?>).length, 1);

      // Tight `maxExpandedNodes: 10` full-output check (`5,000` literal slots):
      final smallLitDs = Dataset(<Quad>[
        for (var i = 0; i < 50; i++)
          for (var j = 0; j < 100; j++)
            Quad(Triple(subjects[i], preds[j], lit)),
      ]);
      final fullSmallLit = frameFromRdf(
        smallLitDs,
        const JsonLdInput.json('{}'),
        options: const JsonLdFrameFromRdfOptions(
          omitGraph: false,
          compactToRelative: false,
          quotas: JsonLdQuotas(maxExpandedNodes: 10),
        ),
      );
      expect((fullSmallLit['@graph'] as List<Object?>).length, 50);
    });

    test('frames >= 500,001-quad typed-subject (rdf:type) Dataset under default JsonLdQuotas()', () async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      const subjectCount = 100001;
      const typesPerSubject = 5;
      const expectedQuadCount = subjectCount * typesPerSubject; // 500,005

      final rdfType = Rdf.type;
      final s0 = IriTerm.parse('https://example.org/s0');
      final classes = List<IriTerm>.generate(
        typesPerSubject,
        (t) => IriTerm.parse('https://example.org/T$t'),
        growable: false,
      );
      final bnodes = List<RdfSubject>.generate(
        subjectCount,
        (i) => i == 0 ? s0 : BlankNode('b$i'),
        growable: false,
      );
      final typedDataset = _LazyRdf11Dataset(expectedQuadCount, () sync* {
        for (var i = 0; i < subjectCount; i++) {
          final subj = bnodes[i];
          for (var t = 0; t < typesPerSubject; t++) {
            yield Triple(subj, rdfType, classes[t]);
          }
        }
      });
      expect(typedDataset.length, expectedQuadCount);

      final typedOut = await frameFromRdfAsync(
        typedDataset,
        const JsonLdInput.json('{"@id": "https://example.org/s0"}'),
        options: const JsonLdFrameFromRdfOptions(
          omitGraph: false,
          compactToRelative: false,
        ),
      );
      expect((typedOut['@graph'] as List<Object?>).length, 1);

      // Tight `maxExpandedNodes: 10` full-output check (`5,000` `@type` slots):
      final smallTypedDs = Dataset(<Quad>[
        for (var i = 0; i < 1000; i++)
          for (var t = 0; t < typesPerSubject; t++)
            Quad(Triple(bnodes[i], rdfType, classes[t])),
      ]);
      final fullSmallTyped = await frameFromRdfAsync(
        smallTypedDs,
        const JsonLdInput.json('{}'),
        options: const JsonLdFrameFromRdfOptions(
          omitGraph: false,
          compactToRelative: false,
          quotas: JsonLdQuotas(maxExpandedNodes: 10),
        ),
      );
      expect((fullSmallTyped['@graph'] as List<Object?>).length, 1000);
    });

    test(
      'frames >= 500,001-quad IRI-edge Dataset under default JsonLdQuotas()',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        const subjectCount = 1000;
        const predCount = 501;
        const expectedQuadCount = subjectCount * predCount; // 501,000

        final subjects = List<IriTerm>.generate(
          subjectCount,
          (i) => IriTerm.parse('https://example.org/s$i'),
          growable: false,
        );
        final preds = List<IriTerm>.generate(
          predCount,
          (j) => IriTerm.parse('https://example.org/p$j'),
          growable: false,
        );
        final target = IriTerm.parse('https://example.org/target');

        final edgeDataset = _LazyRdf11Dataset(expectedQuadCount, () sync* {
          for (var i = 0; i < subjectCount; i++) {
            final s = subjects[i];
            for (var j = 0; j < predCount; j++) {
              yield Triple(s, preds[j], target);
            }
          }
        });
        expect(edgeDataset.length, expectedQuadCount);

        final edgeOut = frameFromRdf(
          edgeDataset,
          const JsonLdInput.json('{"@id": "https://example.org/s0"}'),
          options: const JsonLdFrameFromRdfOptions(
            embed: JsonLdEmbed.never,
            omitGraph: false,
            compactToRelative: false,
          ),
        );
        expect((edgeOut['@graph'] as List<Object?>).length, 1);

        // Tight `maxExpandedNodes: 10` full-output check (`5,000` IRI-edge stubs):
        final smallEdgeDs = Dataset(<Quad>[
          for (var i = 0; i < 50; i++)
            for (var j = 0; j < 100; j++)
              Quad(Triple(subjects[i], preds[j], target)),
        ]);
        final fullSmallEdge = frameFromRdf(
          smallEdgeDs,
          const JsonLdInput.json('{}'),
          options: const JsonLdFrameFromRdfOptions(
            embed: JsonLdEmbed.never,
            omitGraph: false,
            compactToRelative: false,
            quotas: JsonLdQuotas(maxExpandedNodes: 10),
          ),
        );
        expect((fullSmallEdge['@graph'] as List<Object?>).length, 51);
      },
    );

    test('fast-fails with JsonLdProfileException on RDF 1.2 TripleTerm and rdf:dirLangString', () async {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final o = IriTerm.parse('https://example.org/o');
      final tripleTermDs = Dataset(<Quad>[
        Quad(Triple(s, p, TripleTerm(Triple(s, p, o)))),
      ]);
      final dirLangDs = Dataset(<Quad>[
        Quad(
          Triple(s, p, Literal.langString('hello', 'en', BaseDirection.ltr)),
        ),
      ]);
      const emptyFrame = JsonLdInput.json('{}');

      for (final badDs in <Dataset>[tripleTermDs, dirLangDs]) {
        expect(
          () => frameFromRdf(badDs, emptyFrame),
          throwsA(isA<JsonLdProfileException>()),
        );
        await expectLater(
          () => frameFromRdfAsync(badDs, emptyFrame),
          throwsA(isA<JsonLdProfileException>()),
        );
      }
    });
  });

  group('HttpDocumentLoader frameOptions, dual-origin 303 bases, Link #context, budgets, warnings & redaction', () {
    test('advertises JsonLdProfiles.frame on frame loads, handles cross-origin 303 remoteInputUrl vs remoteFrameUrl base dispositions, and composes plain-JSON Link #context', () async {
      final seenAcceptHeaders = <String, String>{};
      final mockClient = MockClient((request) async {
        final url = request.url.toString();
        seenAcceptHeaders[url] = request.headers['accept'] ?? '';

        switch (url) {
          case 'https://short.data.example/in':
            return http.Response(
              '',
              303,
              headers: <String, String>{
                'Location': 'https://cdn.data.example/dir/doc.jsonld',
              },
            );
          case 'https://cdn.data.example/dir/doc.jsonld':
            return http.Response(
              '{"@id": "item1", '
              '"https://example.org/ref": {"@id": "item2"}, '
              '"https://example.org/title": "Item One"}',
              200,
              headers: <String, String>{'Content-Type': 'application/ld+json'},
            );
          case 'https://short.frames.example/f':
            return http.Response(
              '',
              303,
              headers: <String, String>{
                'Location': 'https://reg.frames.example/v1/book-frame.jsonld',
              },
            );
          case 'https://reg.frames.example/v1/book-frame.jsonld':
            // Uses relative `@context: "rel-ctx.jsonld"` (must resolve against
            // post-redirect `remoteFrameUrl`, while untouched `@base` compacts
            // output IRIs relative to post-redirect `remoteInputUrl`!):
            return http.Response(
              '{"@context": "rel-ctx.jsonld", "title": {}}',
              200,
              headers: <String, String>{'Content-Type': 'application/ld+json'},
            );
          case 'https://reg.frames.example/v1/rel-ctx.jsonld':
            return http.Response(
              '{"@context": {"@version": 1.1, '
              '"title": "https://example.org/title", '
              '"ref": {"@id": "https://example.org/ref", "@type": "@id"}}}',
              200,
              headers: <String, String>{'Content-Type': 'application/ld+json'},
            );
          case 'https://reg.frames.example/v1/null-remote-ctx.jsonld':
            return http.Response(
              '{"@context": null}',
              200,
              headers: <String, String>{'Content-Type': 'application/ld+json'},
            );
          case 'https://reg.frames.example/v1/plain-frame-no-ctx.json':
            return http.Response(
              '{"title": {}}',
              200,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'Link': '<rel-ctx.jsonld>; rel="http://www.w3.org/ns/json-ld#context"',
              },
            );
          case 'https://reg.frames.example/v1/plain-frame-dict-ctx.json':
            return http.Response(
              '{"@context": {"t": "https://example.org/title"}, "t": {}}',
              200,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'Link': '<rel-ctx.jsonld>; rel="http://www.w3.org/ns/json-ld#context"',
              },
            );
          case 'https://reg.frames.example/v1/plain-frame-null-ctx.json':
            return http.Response(
              '{"@context": null, "https://example.org/title": {}}',
              200,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'Link': '<rel-ctx.jsonld>; rel="http://www.w3.org/ns/json-ld#context"',
              },
            );
          case 'https://reg.frames.example/v1/plain-frame-empty-ctx.json':
            return http.Response(
              '{"@context": {}, "title": {}}',
              200,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'Link': '<rel-ctx.jsonld>; rel="http://www.w3.org/ns/json-ld#context"',
              },
            );
          default:
            return http.Response('Not found', 404);
        }
      });

      final httpLoader = HttpDocumentLoader(httpClient: mockClient);
      addTearDown(httpLoader.close);

      // 1. `Accept` profile check + untouched `@base` dual-origin 303 test:
      final outUntouched = await frameAsync(
        JsonLdInput.iri(Iri.parse('https://short.data.example/in')),
        JsonLdInput.iri(Iri.parse('https://short.frames.example/f')),
        documentLoader: httpLoader.call,
      );
      expect(
        seenAcceptHeaders['https://short.frames.example/f'],
        contains(JsonLdProfiles.frame),
      );
      expect(
        seenAcceptHeaders['https://short.data.example/in'],
        isNot(contains(JsonLdProfiles.frame)),
      );
      expect(
        seenAcceptHeaders['https://reg.frames.example/v1/rel-ctx.jsonld'],
        contains(JsonLdProfiles.context),
      );
      // Output `@id` compacted relative to `https://cdn.data.example/dir/doc.jsonld`:
      expect(outUntouched['@id'], 'item1');
      expect(outUntouched['title'], 'Item One');

      // 2. Relative inline `@base: "sub/"`, `[null, {"@base": "sub/"}]`,
      // `"@propagate": false`, remote `"@context": null`, term-scoped `@base`,
      // and `"@context": null` on `frameFromRdf*` / inline `input`:
      final remoteFrameBase = Iri.parse(
        'https://reg.frames.example/v1/custom.jsonld',
      );
      final ds = Dataset(<Quad>[
        Quad(
          Triple(
            IriTerm.parse('https://reg.frames.example/v1/sub/nodeA'),
            IriTerm.parse('https://example.org/title'),
            Literal.string('FromRdf'),
          ),
        ),
        Quad(
          Triple(
            IriTerm.parse('https://cdn.data.example/dir/item1'),
            IriTerm.parse('https://example.org/title'),
            Literal.string('DataDir'),
          ),
        ),
      ]);

      // `[null, {"@base": "sub/"}]` inside remote frame on `frameFromRdfAsync`
      // (`remoteInputUrl == null`): resolves `"sub/"` against `remoteFrameUrl`!
      final nullThenSubOnFromRdf = await frameFromRdfAsync(
        ds,
        JsonLdInput.remote(
          RemoteDocument.json(
            '{"@context": [null, {"@version": 1.1, "@base": "sub/", '
            '"title": "https://example.org/title"}], '
            '"@id": "nodeA", "title": {}}',
            documentUrl: remoteFrameBase,
          ),
        ),
        documentLoader: httpLoader.call,
      );
      expect(nullThenSubOnFromRdf['@id'], 'nodeA');
      expect(nullThenSubOnFromRdf['title'], 'FromRdf');

      // Inline `"@context": null` on `frameFromRdf` (`remoteInputUrl == null`,
      // `baseIri == null`) leaves `@base` null (absolute IRIs retained):
      final nullCtxOnFromRdf = frameFromRdf(
        ds,
        const JsonLdInput.json(
          '{"@context": null, "https://example.org/title": "FromRdf"}',
        ),
      );
      expect(
        nullCtxOnFromRdf['@id'],
        'https://reg.frames.example/v1/sub/nodeA',
      );

      // Remote `"@context": null` + `options.baseIri`: remote `@base` is
      // ignored (`untouched`), restoring `options.baseIri`:
      final remoteNullCtxOut = await frameFromRdfAsync(
        ds,
        JsonLdInput.remote(
          RemoteDocument.json(
            '{"@context": "null-remote-ctx.jsonld", '
            '"https://example.org/title": "DataDir"}',
            documentUrl: remoteFrameBase,
          ),
        ),
        options: JsonLdFrameFromRdfOptions(
          baseIri: Iri.parse('https://cdn.data.example/dir/base'),
        ),
        documentLoader: httpLoader.call,
      );
      expect(remoteNullCtxOut['@id'], 'item1');

      // `"@propagate": false` + explicit `@base` on remote frame with redirected
      // `remoteInputUrl`:
      // (a) multi-key node map rolls back at Compaction §6.1 Step 5 to
      // `previousContext` whose `untouched` `@base` was restored to
      // `remoteInputUrl` (`item1` and `item2`);
      // (b) 1-key `{'@id': ...}` root node (`@explicit: true`) skips Step 5
      // rollback and compacts against the non-propagated explicit frame `@base`:
      final nonPropagatedOut = await frameAsync(
        JsonLdInput.iri(Iri.parse('https://short.data.example/in')),
        JsonLdInput.remote(
          RemoteDocument.json(
            '{"@context": {"@version": 1.1, "@propagate": false, '
            '"@base": "https://other.example/ns/", '
            '"title": "https://example.org/title", '
            '"ref": "https://example.org/ref"}, '
            '"@embed": "@never", "title": {}}',
            documentUrl: remoteFrameBase,
          ),
        ),
        documentLoader: httpLoader.call,
      );
      expect(nonPropagatedOut['@id'], 'item1');
      expect(
        nonPropagatedOut['https://example.org/ref'],
        equals(<String, Object?>{'@id': 'item2'}),
      );

      final nonPropagatedIdOnlyOut = frame(
        const JsonLdInput.json(
          '{"@id": "https://other.example/ns/onlyId", '
          '"https://example.org/title": "Only"}',
        ),
        JsonLdInput.remote(
          RemoteDocument.json(
            '{"@context": {"@version": 1.1, "@propagate": false, '
            '"@base": "https://other.example/ns/"}, '
            '"@id": "onlyId", "@explicit": true}',
            documentUrl: remoteFrameBase,
          ),
        ),
      );
      expect(nonPropagatedIdOnlyOut['@id'], 'onlyId');

      // Term-scoped `"@context": {"@base": ...}` does not pollute root
      // `untouched` `baseDisposition`:
      final termScopedBaseOut = await frameAsync(
        JsonLdInput.iri(Iri.parse('https://short.data.example/in')),
        JsonLdInput.remote(
          RemoteDocument.json(
            '{"@context": {"@version": 1.1, '
            '"title": {"@id": "https://example.org/title", '
            '"@context": {"@base": "https://scoped.example/"}}}, '
            '"title": {}}',
            documentUrl: remoteFrameBase,
          ),
        ),
        documentLoader: httpLoader.call,
      );
      expect(termScopedBaseOut['@id'], 'item1');

      // 3. All 4 plain-JSON `Link` `#context` (`effectiveContextUrl`) +
      // inline `@context` combinations:
      final linkOnlyOut = await frameAsync(
        JsonLdInput.iri(Iri.parse('https://short.data.example/in')),
        JsonLdInput.iri(
          Iri.parse('https://reg.frames.example/v1/plain-frame-no-ctx.json'),
        ),
        documentLoader: httpLoader.call,
      );
      expect(
        linkOnlyOut['@context'],
        'https://reg.frames.example/v1/rel-ctx.jsonld',
      );
      expect(linkOnlyOut['title'], 'Item One');

      final linkPlusDictOut = await frameAsync(
        JsonLdInput.iri(Iri.parse('https://short.data.example/in')),
        JsonLdInput.iri(
          Iri.parse('https://reg.frames.example/v1/plain-frame-dict-ctx.json'),
        ),
        documentLoader: httpLoader.call,
      );
      expect(
        linkPlusDictOut['@context'],
        equals(<Object?>[
          'https://reg.frames.example/v1/rel-ctx.jsonld',
          <String, Object?>{'t': 'https://example.org/title'},
        ]),
      );
      expect(linkPlusDictOut['t'], 'Item One');

      final linkPlusNullOut = await frameAsync(
        JsonLdInput.iri(Iri.parse('https://short.data.example/in')),
        JsonLdInput.iri(
          Iri.parse('https://reg.frames.example/v1/plain-frame-null-ctx.json'),
        ),
        documentLoader: httpLoader.call,
      );
      expect(
        linkPlusNullOut['@context'],
        equals(<Object?>['https://reg.frames.example/v1/rel-ctx.jsonld', null]),
      );
      expect(linkPlusNullOut['https://example.org/title'], 'Item One');

      final linkPlusEmptyOut = await frameAsync(
        JsonLdInput.iri(Iri.parse('https://short.data.example/in')),
        JsonLdInput.iri(
          Iri.parse('https://reg.frames.example/v1/plain-frame-empty-ctx.json'),
        ),
        documentLoader: httpLoader.call,
      );
      expect(
        linkPlusEmptyOut['@context'],
        'https://reg.frames.example/v1/rel-ctx.jsonld',
      );
      expect(linkPlusEmptyOut['title'], 'Item One');
    });

    test('isolates expandContext from frame, shares SessionContextCache & InputByteBudget, forwards onWarning, and scrubs ?secret=TOKEN from diagnostics', () async {
      final sharedCtxIri = Iri.parse('https://example.org/shared-ctx.jsonld');
      final baseCatalog = InMemoryDocumentLoader(<Iri, RemoteDocument>{
        sharedCtxIri: RemoteDocument.json(
          '{"@context": {"@version": 1.1, "name": "https://schema.org/name"}}',
          documentUrl: sharedCtxIri,
        ),
      });

      var ctxFetches = 0;
      RemoteDocument countingLoader(
        Iri url, {
        LoadDocumentOptions options = const LoadDocumentOptions(),
      }) {
        ctxFetches++;
        return baseCatalog(url, options: options);
      }

      // `expandContext` maps `rawName -> schema:name` ONLY on `input` (if
      // leaked into `frame`, `"rawName": {}` in `frame` would match instead of
      // being dropped as an unmapped relative property, and output `@context`
      // remains empty because `frame` had no `@context`):
      final warnings = <JsonLdWarning>[];
      final isolatedOut = frame(
        const JsonLdInput.json(
          '{"@id": "https://example.org/ada", "rawName": "Ada", "@badKw": "ignored"}',
        ),
        const JsonLdInput.json(
          '{"@id": "https://example.org/ada", "rawName": {}, "@frameBadKw": "ignored"}',
        ),
        options: JsonLdFrameOptions(
          expandContext: const JsonLdContextInput.json(
            '{"@context": {"rawName": "https://schema.org/name"}}',
          ),
          onWarning: warnings.add,
        ),
      );
      expect(isolatedOut.containsKey('@context'), isFalse);
      expect(isolatedOut['https://schema.org/name'], 'Ada');
      expect(isolatedOut.containsKey('rawName'), isFalse);
      // Warnings forwarded from both `input` expansion (`@badKw`) and `frame`
      // expansion (`@frameBadKw`):
      expect(warnings.length, greaterThanOrEqualTo(2));

      // Shared `SessionContextCache`: `sharedCtxIri` used by `input`, `frame`,
      // and output compaction is fetched strictly ONCE!
      final cachedOut = frame(
        const JsonLdInput.json(
          '{"@context": "https://example.org/shared-ctx.jsonld", '
          '"@id": "https://example.org/ada", "name": "Ada"}',
        ),
        const JsonLdInput.json(
          '{"@context": "https://example.org/shared-ctx.jsonld", "name": {}}',
        ),
        documentLoader: countingLoader,
      );
      expect(ctxFetches, 1);
      expect(cachedOut['name'], 'Ada');

      // Shared `InputByteBudget` across `input` and `frame`:
      const smallIn = '{"@id": "https://example.org/a"}';
      const smallFrame = '{"@id": "https://example.org/a"}';
      expect(
        () => frame(
          const JsonLdInput.json(smallIn),
          const JsonLdInput.json(smallFrame),
          options: const JsonLdFrameOptions(
            quotas: JsonLdQuotas(maxInputBytes: 40),
          ),
        ),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxInputBytes,
          ),
        ),
      );

      // Secret redaction (`?secret=CANARY` and `//user:CANARY@`) across both
      // `remoteInputUrl` and `remoteFrameUrl`:
      const canary = 'SUPER_SECRET_TOKEN_99';
      final secretInUrl = Iri.parse(
        'https://user:$canary@data.example.org/in.jsonld?secret=$canary#frag',
      );
      final secretFrameUrl = Iri.parse(
        'https://user:$canary@frames.example.org/f.jsonld?secret=$canary#frag',
      );

      try {
        frame(
          JsonLdInput.remote(
            RemoteDocument.json('{bad json', documentUrl: secretInUrl),
          ),
          const JsonLdInput.json('{}'),
        );
        fail('Expected JsonLdSyntaxException');
      } on JsonLdException catch (e) {
        expect(e.toString(), isNot(contains(canary)));
        expect(e.redactedDocumentUrl, 'https://***@data.example.org/in.jsonld');
      }

      try {
        await frameAsync(
          const JsonLdInput.json('{}'),
          JsonLdInput.remote(
            RemoteDocument.json(
              '{"@embed": "@invalid"}',
              documentUrl: secretFrameUrl,
            ),
          ),
        );
        fail('Expected JsonLdProcessingException');
      } on JsonLdProcessingException catch (e) {
        expect(e.code, JsonLdErrorCode.invalidEmbedValue);
        expect(e.toString(), isNot(contains(canary)));
        expect(
          e.redactedDocumentUrl,
          'https://***@frames.example.org/f.jsonld',
        );
      }
    });
  });
}
