import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:test/test.dart';

void main() {
  group('compact / compactAsync & detached output immutability', () {
    test('maintains sync/async parity, returns detached mutable maps, and deduplicates shared SessionContextCache loads', () async {
      final ctxIri = Iri.parse('https://example.org/ctx.jsonld');
      final ctxV1Iri = Iri.parse('https://example.org/ctx.jsonld#v1');
      final ctxV2Iri = Iri.parse('https://example.org/ctx.jsonld#v2');

      final rawCatalog = <Iri, RemoteDocument>{
        ctxIri: RemoteDocument.json(
          '{"@context": {"@version": 1.1, "name": "https://schema.org/name"}}',
          documentUrl: ctxIri,
        ),
        ctxV1Iri: RemoteDocument.json(
          '{"@context": {"@version": 1.1, "v1Name": "https://schema.org/name"}}',
          documentUrl: ctxV1Iri,
        ),
        ctxV2Iri: RemoteDocument.json(
          '{"@context": {"@version": 1.1, "v2Name": "https://schema.org/name"}}',
          documentUrl: ctxV2Iri,
        ),
      };
      final baseLoader = InMemoryDocumentLoader(rawCatalog);

      var loadCalls = 0;
      RemoteDocument countingSyncLoader(
        Iri url, {
        LoadDocumentOptions options = const LoadDocumentOptions(),
      }) {
        loadCalls++;
        return baseLoader(url, options: options);
      }

      const docJson =
          '{"@context": "https://example.org/ctx.jsonld", '
          '"@id": "https://example.org/alice", "name": "Alice"}';

      final syncOut = compact(
        JsonLdInput.json(docJson),
        JsonLdContextInput.iri(ctxIri),
        documentLoader: countingSyncLoader,
      );
      // Shared `SessionContextCache` across expansion and compaction fetches
      // `ctxIri` strictly once!
      expect(loadCalls, 1);

      var asyncLoadCalls = 0;
      final asyncOut = await compactAsync(
        JsonLdInput.json(docJson),
        JsonLdContextInput.iri(ctxIri),
        documentLoader: (url, {options = const LoadDocumentOptions()}) async {
          asyncLoadCalls++;
          return baseLoader(url, options: options);
        },
      );
      expect(asyncLoadCalls, 1);
      expect(asyncOut, equals(syncOut));
      expect(syncOut.keys.first, '@context');
      expect(syncOut['@context'], ctxIri.value);
      expect(syncOut['name'], 'Alice');

      // Mutating the returned map (e.g. attaching a proof) does not affect
      // subsequent compactions:
      syncOut['proof'] = <String, Object?>{'type': 'DataIntegrityProof'};
      final secondOut = compact(
        JsonLdInput.json(docJson),
        JsonLdContextInput.iri(ctxIri),
        documentLoader: baseLoader.call,
      );
      expect(secondOut.containsKey('proof'), isFalse);

      // Exact `(url, profile)` SessionContextCache preserves distinct `#v1`,
      // `#v2`, and fragmentless `ctx` entries in `InMemoryDocumentLoader`:
      final v1toV2 = compact(
        const JsonLdInput.json(
          '{"@context": "https://example.org/ctx.jsonld#v1", "v1Name": "Bob"}',
        ),
        JsonLdContextInput.iri(ctxV2Iri),
        documentLoader: baseLoader.call,
      );
      expect(v1toV2['v2Name'], 'Bob');
    });
  });

  group('flatten* & flattenCompacted* post-redirect base & stack safety', () {
    test('preserves post-redirect RemoteDocument.documentUrl and [@context, @graph] key ordering', () async {
      final shortUrl = Iri.parse('https://short.example/doc');
      final redirectedUrl = Iri.parse(
        'https://data.example.org/catalog/items.jsonld',
      );
      final loader = InMemoryDocumentLoader(<Iri, RemoteDocument>{
        shortUrl: RemoteDocument.json(
          '{"@id": "item1", "https://schema.org/knows": {"@id": "_:x", "https://schema.org/name": "Nested"}}',
          documentUrl: redirectedUrl,
        ),
        Iri.parse(
          'https://data.example.org/catalog/rel-ctx.jsonld',
        ): RemoteDocument.json(
          '{"@context": {"@version": 1.1, "name": "https://schema.org/name", '
          '"knows": {"@id": "https://schema.org/knows", "@type": "@id"}}}',
          documentUrl: Iri.parse(
            'https://data.example.org/catalog/rel-ctx.jsonld',
          ),
        ),
      });

      final flatSync = flatten(
        JsonLdInput.iri(shortUrl),
        options: const JsonLdExpandOptions(ordered: true),
        documentLoader: loader.call,
      );
      final flatAsync = await flattenAsync(
        JsonLdInput.iri(shortUrl),
        options: const JsonLdExpandOptions(ordered: true),
        documentLoader: loader.call,
      );
      expect(flatAsync, equals(flatSync));
      expect(flatSync, hasLength(2));
      expect(flatSync[0]['@id'], '_:b0');
      expect(flatSync[1]['@id'], 'https://data.example.org/catalog/item1');

      // Relative context URL `'rel-ctx.jsonld'` and relative IRI `'item1'`
      // resolve against post-redirect `redirectedUrl`:
      const targetCtx = JsonLdContextInput.json('"rel-ctx.jsonld"');
      const compactOpts = JsonLdCompactOptions(ordered: true);
      final compFlatSync = flattenCompacted(
        JsonLdInput.iri(shortUrl),
        targetCtx,
        options: compactOpts,
        documentLoader: loader.call,
      );
      final compFlatAsync = await flattenCompactedAsync(
        JsonLdInput.iri(shortUrl),
        targetCtx,
        options: compactOpts,
        documentLoader: loader.call,
      );
      expect(compFlatAsync, equals(compFlatSync));
      expect(
        compFlatSync.keys.toList(),
        equals(<String>['@context', '@graph']),
      );
      final graphList = compFlatSync['@graph'] as List<Object?>;
      expect(graphList, hasLength(2));
      expect(
        graphList[1],
        equals(<String, Object?>{'@id': 'item1', 'knows': '_:b0'}),
      );

      final serialized = const JsonLdValueEncoder(indent: '  ')
          .convert(compFlatSync);
      expect(
        const JsonLdValueEncoder(indent: '  ').convert(compFlatAsync),
        serialized,
      );
    });

    test('flattens 5,000-deep @list chain with ordered: true in O(1) stack space while preserving @type: @json key order', () {
      const depth = 5000;
      Object current = <String, Object?>{
        '@type': '@json',
        '@value': <String, Object?>{'zKey': 1, 'aKey': 2},
      };
      for (var i = 0; i < depth; i++) {
        current = <String, Object?>{
          '@list': <Object?>[current],
        };
      }
      final rootNode = <String, Object?>{
        '@id': 'https://example.org/root',
        'https://example.org/zProp': <Object?>[
          <String, Object?>{'@value': 'z'},
        ],
        'https://example.org/aProp': <Object?>[current],
      };

      final flattened = flatten(
        JsonLdInput.parsed(<Object?>[rootNode]),
        options: const JsonLdFlattenOptions(
          ordered: true,
          quotas: JsonLdQuotas(
            maxNestingDepth: depth * 3 + 50,
            maxExpandedNodes: depth * 4 + 100,
          ),
        ),
      );
      expect(flattened, hasLength(1));
      expect(
        flattened.single.keys.toList(),
        equals(<String>[
          '@id',
          'https://example.org/aProp',
          'https://example.org/zProp',
        ]),
      );

      // Walk down 5,000 `@list` wrappers to verify opaque `@type: @json` map
      // keys were NOT reordered from `['zKey', 'aKey']`:
      Object? walk =
          (flattened.single['https://example.org/aProp'] as List).single;
      var steps = 0;
      while (walk is Map<String, Object?> && walk.containsKey('@list')) {
        walk = (walk['@list'] as List).single;
        steps++;
      }
      expect(steps, depth);
      final jsonValObj = walk as Map<String, Object?>;
      final opaqueMap = jsonValObj['@value'] as Map<String, Object?>;
      expect(opaqueMap.keys.toList(), equals(<String>['zKey', 'aKey']));
    });
  });

  group('compactFromRdf & compactFromRdfAsync (> 200,000 quads & shared budgets)', () {
    test('compacts > 200,000 quads without hitting maxExpandedNodes and shares cumulative maxInputBytes across rdf:JSON and context', () async {
      const quadCount = 200005;
      final pred = IriTerm.parse('https://schema.org/name');
      final val = Literal.string('Item');
      final quads = List<Quad>.generate(
        quadCount,
        (i) => Quad(
          Triple(IriTerm.parse('https://example.org/item/$i'), pred, val),
        ),
        growable: false,
      );
      final bigDataset = Dataset(quads);
      const targetCtx = JsonLdContextInput.json(
        '{"@context": {"@version": 1.1, "name": "https://schema.org/name"}}',
      );

      // 200,005 single-property subjects produce > 600,000 raw containers
      // (exceeding `defaultMaxExpandedNodes = 500,000` if re-ingested through
      // `JsonLdInput.parsed`), yet succeed cleanly through expansion-free
      // `compactFromRdf` and `compactFromRdfAsync`:
      final syncCompacted = compactFromRdf(bigDataset, targetCtx);
      expect(syncCompacted['@graph'] as List<Object?>, hasLength(quadCount));

      final asyncCompacted = await compactFromRdfAsync(bigDataset, targetCtx);
      expect(asyncCompacted['@graph'] as List<Object?>, hasLength(quadCount));

      // Cumulative `maxInputBytes` shared across `fromRdfInternal` `rdf:JSON`
      // literal parsing and compaction `context` parsing:
      const jsonLex = '{"hello":"world_1234567890"}';
      const ctxText =
          '{"@context":{"@version":1.1,"payload":{"@id":"https://example.org/p","@type":"@json"}}}';
      final smallDs = Dataset(<Quad>[
        Quad(
          Triple(
            IriTerm.parse('https://example.org/s'),
            IriTerm.parse('https://example.org/p'),
            Literal.typed(jsonLex, Rdf.json),
          ),
        ),
      ]);

      // Combined UTF-8 length is `jsonLex.length + ctxText.length`; setting
      // `maxInputBytes` above each individual piece but below the sum aborts:
      final tightLimit = ctxText.length + 5;
      expect(
        () => compactFromRdf(
          smallDs,
          const JsonLdContextInput.json(ctxText),
          options: JsonLdCompactFromRdfOptions(
            quotas: JsonLdQuotas(maxInputBytes: tightLimit),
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

      final exactOk = compactFromRdf(
        smallDs,
        const JsonLdContextInput.json(ctxText),
        options: const JsonLdCompactFromRdfOptions(ordered: true),
      );
      expect(
        exactOk['payload'],
        equals(<String, Object?>{'hello': 'world_1234567890'}),
      );
    });
  });
}
