@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:oxigraph/oxigraph.dart';
import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:sparql/gsp_server.dart';
import 'package:sparql/protocol_server.dart';
import 'package:test/test.dart';

Future<Uint8List> _readAll(Stream<List<int>> stream) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}

String? _findHeader(Map<String, String> headers, String name) {
  final lower = name.toLowerCase();
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == lower) {
      return entry.value;
    }
  }
  return null;
}

void _registerGraphStoreContractSuite({
  required String label,
  String? skipReason,
  required Future<(OxigraphStore, Future<void> Function())> Function({
    Iri? baseIri,
    int maxResultBytes,
    int maxGraphTriples,
  })
  openStore,
}) {
  group('OxigraphStore implements GraphStore — $label', skip: skipReason, () {
    test('supports head, get, put, merge, create, delete, RDF 1.2 terms, and caller mutation isolation', () async {
      final (store, cleanup) = await openStore(
        baseIri: Iri.parse('https://example.org/store?apikey=SECRET'),
      );
      addTearDown(cleanup);

      // 1. Default graph always exists (empty unmodifiable Graph on get):
      expect(
        await store.head(GspGraphTarget.defaultGraph),
        const GraphHeadInfo(minimumProfile: null),
      );
      final emptyDefault = await store.get(GspGraphTarget.defaultGraph);
      expect(emptyDefault, isNotNull);
      expect(emptyDefault!.isEmpty, isTrue);
      expect(
        () => emptyDefault.add(
          Triple(
            IriTerm.parse('https://example.org/s'),
            IriTerm.parse('https://example.org/p'),
            Literal.string('x'),
          ),
        ),
        throwsUnsupportedError,
      );

      // 2. Absent named graph returns null on head and get, notFound on delete:
      final g1Target = GspNamedGraphTarget(
        Iri.parse('https://example.org/graphs/g1'),
      );
      expect(await store.head(g1Target), isNull);
      expect(await store.get(g1Target), isNull);
      expect(await store.delete(g1Target), GraphDeleteOutcome.notFound);

      // 3. Empty put/merge onto absent named graph returns updated and stays absent:
      expect(
        await store.put(g1Target, InMemoryGraph()),
        GraphWriteOutcome.updated,
      );
      expect(
        await store.merge(g1Target, InMemoryGraph()),
        GraphWriteOutcome.updated,
      );
      expect(await store.head(g1Target), isNull);

      // 4. Non-empty put creates named graph (RDF 1.2 triple terms & directional literals)
      // and snapshots caller graph synchronously before async work:
      final inputGraph = InMemoryGraph(<Triple>[
        Triple(
          IriTerm.parse('https://example.org/alice'),
          IriTerm.parse('https://example.org/greeting'),
          Literal.lang('hello', LanguageTag.parse('en'), BaseDirection.ltr),
        ),
        Triple(
          IriTerm.parse('https://example.org/r1'),
          Rdf.reifies,
          TripleTerm(
            Triple(
              IriTerm.parse('https://example.org/alice'),
              IriTerm.parse('https://example.org/knows'),
              IriTerm.parse('https://example.org/bob'),
            ),
          ),
        ),
      ]);
      final putFuture = store.put(g1Target, inputGraph);
      // Mutate inputGraph synchronously right after calling store.put:
      inputGraph.add(
        Triple(
          IriTerm.parse('https://example.org/mutated-after-call'),
          IriTerm.parse('https://example.org/p'),
          Literal.integer(99),
        ),
      );
      expect(await putFuture, GraphWriteOutcome.created);
      expect(
        await store.head(g1Target),
        const GraphHeadInfo(minimumProfile: null),
      );

      final loadedG1 = await store.get(g1Target);
      expect(loadedG1, isNotNull);
      expect(loadedG1!.length, 2);
      expect(loadedG1.minimumProfile, RdfVersionProfile.rdf12);

      // Second non-empty put updates existing graph -> updated:
      final replacement = InMemoryGraph(<Triple>[
        Triple(
          IriTerm.parse('https://example.org/only'),
          IriTerm.parse('https://example.org/p'),
          Literal.integer(1),
        ),
      ]);
      expect(await store.put(g1Target, replacement), GraphWriteOutcome.updated);
      expect((await store.get(g1Target))!.length, 1);

      // Empty put onto existing named graph deletes it and returns updated:
      expect(
        await store.put(g1Target, InMemoryGraph()),
        GraphWriteOutcome.updated,
      );
      expect(await store.head(g1Target), isNull);
      expect(await store.get(g1Target), isNull);
      expect(
        await store.ask('ASK { GRAPH <https://example.org/graphs/g1> {} }'),
        isFalse,
      );
    });

    test('standardizes blank nodes apart across sequential merge, put, and create while preserving intra-graph co-references', () async {
      final (store, cleanup) = await openStore(
        baseIri: Iri.parse('https://example.org/store'),
      );
      addTearDown(cleanup);

      final target = GspNamedGraphTarget(
        Iri.parse('https://example.org/graphs/bnodes'),
      );

      Graph buildBnodePair(String labelValue) {
        final b = BlankNode('b0');
        return InMemoryGraph(<Triple>[
          Triple(
            b,
            IriTerm.parse('https://example.org/type'),
            IriTerm.parse('https://example.org/Person'),
          ),
          Triple(
            b,
            IriTerm.parse('https://example.org/name'),
            Literal.string(labelValue),
          ),
        ]);
      }

      expect(
        await store.merge(target, buildBnodePair('First')),
        GraphWriteOutcome.created,
      );
      expect(
        await store.merge(target, buildBnodePair('Second')),
        GraphWriteOutcome.updated,
      );

      final merged = (await store.get(target))!;
      expect(merged.length, 4);
      // Must have 2 distinct BlankNode subjects, each keeping its 2 properties:
      final distinctSubjects = merged.triples.map((t) => t.subject).toSet();
      expect(distinctSubjects, hasLength(2));

      // Minting via create also standardizes blank nodes and preserves co-reference:
      final mintedIri = await store.create(buildBnodePair('Minted'));
      expect(mintedIri.value, startsWith('https://example.org/store/'));
      final mintedGraph = (await store.get(GspNamedGraphTarget(mintedIri)))!;
      expect(mintedGraph.length, 2);
      expect(mintedGraph.triples.map((t) => t.subject).toSet(), hasLength(1));
    });

    test('preserves quad-store SPARQL + GSP named-graph existence parity (DELETE WHERE auto-prune & CREATE GRAPH)', () async {
      final (store, cleanup) = await openStore();
      addTearDown(cleanup);

      final gIri = Iri.parse('https://example.org/graphs/parity');
      final gTarget = GspNamedGraphTarget(gIri);

      // 1. Empty CREATE GRAPH <g> via SPARQL remains absent under quad-store GSP:
      await store.update('CREATE GRAPH <https://example.org/graphs/parity>');
      expect(await store.head(gTarget), isNull);
      expect(await store.get(gTarget), isNull);
      // delete() still purges the orphaned graphs_cf entry and returns notFound:
      expect(await store.delete(gTarget), GraphDeleteOutcome.notFound);
      expect(
        await store.ask('ASK { GRAPH <https://example.org/graphs/parity> {} }'),
        isFalse,
      );

      // 2. Populate via GSP put, then delete all triples via SPARQL DELETE WHERE:
      await store.put(
        gTarget,
        InMemoryGraph(<Triple>[
          Triple(
            IriTerm.parse('https://example.org/s'),
            IriTerm.parse('https://example.org/p'),
            Literal.string('v'),
          ),
        ]),
      );
      expect(await store.head(gTarget), isNotNull);

      await store.update(
        'DELETE WHERE { GRAPH <https://example.org/graphs/parity> { ?s ?p ?o } }',
      );
      // Even though SPARQL DELETE WHERE leaves <g> in Oxigraph's graphs_cf,
      // GSP head/get check >= 1 quad in gspo_cf and return null (404):
      expect(await store.head(gTarget), isNull);
      expect(await store.get(gTarget), isNull);
    });

    test('resolves 3-tier create(baseIri: ...) mint prefixes (including Unicode IRI path segments and urn:/IDN fallbacks)', () async {
      // Tier 1 & Tier 2 with ?query-stripped store baseIri:
      final (store, cleanup) = await openStore(
        baseIri: Iri.parse('https://example.org/sparql?token=SECRET'),
      );
      addTearDown(cleanup);

      final sample = InMemoryGraph(<Triple>[
        Triple(
          IriTerm.parse('https://example.org/s'),
          IriTerm.parse('https://example.org/p'),
          Literal.integer(1),
        ),
      ]);

      // Tier 2 (omitted per-call baseIri uses ?query-stripped store baseIri):
      final tier2 = await store.create(sample);
      expect(tier2.value, startsWith('https://example.org/sparql/'));
      expect(tier2.value, isNot(contains('SECRET')));

      // Tier 1 (explicit per-call baseIri overrides store baseIri, preserving Unicode path):
      final unicodeStoreBase = Iri.parse('https://example.org/store/каталог');
      final tier1 = await store.create(sample, baseIri: unicodeStoreBase);
      expect(tier1.value, startsWith('https://example.org/store/каталог/'));

      // Tier 3 fallback when store baseIri is non-hierarchical (urn:) or IDN host:
      final (urnStore, cleanupUrn) = await openStore(
        baseIri: Iri.parse('urn:example:dataset'),
      );
      addTearDown(cleanupUrn);
      final tier3FromUrn = await urnStore.create(sample);
      expect(tier3FromUrn.value, startsWith('https://sparql.invalid/graphs/'));
      expect(tier3FromUrn.value, isNot(contains('/.well-known/genid/')));

      final (idnStore, cleanupIdn) = await openStore(
        baseIri: Iri.parse('https://bücher.example/sparql'),
      );
      addTearDown(cleanupIdn);
      final tier3FromIdn = await idnStore.create(sample);
      expect(tier3FromIdn.value, startsWith('https://sparql.invalid/graphs/'));
      expect(tier3FromIdn.value, isNot(contains('/.well-known/genid/')));

      // Synchronous ArgumentError on invalid per-call create preconditions:
      expect(() => store.create(InMemoryGraph()), throwsArgumentError);
      expect(
        () => store.create(sample, baseIri: Iri.parse('urn:example:bad')),
        throwsArgumentError,
      );
      expect(
        () => store.create(
          sample,
          baseIri: Iri.parse('https://example.org/s?q=1'),
        ),
        throwsArgumentError,
      );
      expect(
        () =>
            store.create(sample, baseIri: Iri.parse('https://example.org/s#f')),
        throwsArgumentError,
      );
      expect(
        () => store.create(
          sample,
          baseIri: Iri.parse('https://u:p@example.org/s'),
        ),
        throwsArgumentError,
      );
    });

    test('enforces maxGraphTriples (observed: graph.length on writes, observed: null on get) and maxResultBytes on get', () async {
      final (cappedTriplesStore, cleanup1) = await openStore(
        maxGraphTriples: 2,
      );
      addTearDown(cleanup1);

      final threeTriples = InMemoryGraph(<Triple>[
        for (var i = 0; i < 3; i++)
          Triple(
            IriTerm.parse('https://example.org/s$i'),
            IriTerm.parse('https://example.org/p'),
            Literal.integer(i),
          ),
      ]);
      final target = GspNamedGraphTarget(Iri.parse('https://example.org/g'));

      for (final op in <Future<Object?> Function()>[
        () => cappedTriplesStore.put(target, threeTriples),
        () => cappedTriplesStore.merge(target, threeTriples),
        () => cappedTriplesStore.create(threeTriples),
      ]) {
        await expectLater(
          op(),
          throwsA(
            isA<SparqlEngineQuotaException>()
                .having((e) => e.limitName, 'limitName', 'maxGraphTriples')
                .having((e) => e.maxAllowed, 'maxAllowed', 2)
                .having((e) => e.observed, 'observed', 3),
          ),
        );
      }

      // Insert 3 triples via SPARQL Update and verify GraphStore.get enforces maxGraphTriples:
      await cappedTriplesStore.update('''
          INSERT DATA {
            GRAPH <https://example.org/g> {
              <https://example.org/s0> <https://example.org/p> 0 .
              <https://example.org/s1> <https://example.org/p> 1 .
              <https://example.org/s2> <https://example.org/p> 2 .
            }
          }
        ''');
      await expectLater(
        cappedTriplesStore.get(target),
        throwsA(
          isA<SparqlEngineQuotaException>()
              .having((e) => e.limitName, 'limitName', 'maxGraphTriples')
              .having((e) => e.maxAllowed, 'maxAllowed', 2)
              .having((e) => e.observed, 'observed', isNull),
        ),
      );

      // Enforce maxResultBytes on GraphStore.get:
      final (cappedBytesStore, cleanup2) = await openStore(maxResultBytes: 128);
      addTearDown(cleanup2);
      await cappedBytesStore.update('''
          INSERT DATA {
            GRAPH <https://example.org/g> {
              <https://example.org/subject-one> <https://example.org/predicate-one> "long_literal_payload_value_one" .
              <https://example.org/subject-two> <https://example.org/predicate-two> "long_literal_payload_value_two" .
            }
          }
        ''');
      await expectLater(
        cappedBytesStore.get(target),
        throwsA(
          isA<SparqlEngineQuotaException>()
              .having((e) => e.limitName, 'limitName', 'maxResultBytes')
              .having((e) => e.maxAllowed, 'maxAllowed', 128),
        ),
      );
    });

    test('serves both SparqlHttpHandler (/sparql) and GspHttpHandler (/store) from one shared OxigraphStore', () async {
      final sparqlIri = Iri.parse('https://example.org/sparql');
      final gspIri = Iri.parse('https://example.org/store');
      final (store, cleanup) = await openStore(baseIri: sparqlIri);
      addTearDown(cleanup);

      final sparqlHandler = SparqlHttpHandler(
        endpointIri: sparqlIri,
        queryExecutor: store,
        updateExecutor: store,
      );
      final gspHandler = GspHttpHandler(store: store, storeIri: gspIri);

      // 1. POST /store mints under /store/<id> (not /sparql/<id>):
      const ttlPayload =
          '@prefix ex: <https://example.org/> .\n_:b0 ex:label "item-1" .\n';
      final createResp = await gspHandler.handle(
        'POST',
        Uri.parse('https://example.org/store'),
        const <String, String>{'content-type': 'text/turtle'},
        Stream<List<int>>.value(utf8.encode(ttlPayload)),
      );
      await _readAll(createResp.body);
      expect(createResp.statusCode, 201);
      final mintedLoc = _findHeader(createResp.headers, 'location')!;
      expect(mintedLoc, startsWith('https://example.org/store/'));

      // 2. Merge another _:b0 into the minted graph via POST /store/<id>:
      final mergeResp = await gspHandler.handle(
        'POST',
        Uri.parse(mintedLoc),
        const <String, String>{'content-type': 'text/turtle'},
        Stream<List<int>>.value(
          utf8.encode(
            '@prefix ex: <https://example.org/> .\n_:b0 ex:label "item-2" .\n',
          ),
        ),
      );
      await _readAll(mergeResp.body);
      expect(mergeResp.statusCode, anyOf(200, 204));

      // 3. Query /sparql to confirm 2 distinct blank-node triples exist in <mintedLoc>:
      final selectQuery = Uri.encodeComponent(
        'SELECT (COUNT(*) AS ?c) WHERE { GRAPH <$mintedLoc> { ?s ?p ?o } }',
      );
      final sparqlResp = await sparqlHandler.handle(
        'GET',
        Uri.parse('https://example.org/sparql?query=$selectQuery'),
        const <String, String>{'accept': 'application/sparql-results+json'},
        const Stream<List<int>>.empty(),
      );
      final sparqlBytes = await _readAll(sparqlResp.body);
      expect(sparqlResp.statusCode, 200);
      final selectDoc =
          sparqlJsonResults.decodeUtf8(sparqlBytes) as SparqlSelectResults;
      expect((selectDoc.bindings.single['c']! as Literal).lexicalForm, '2');

      // 4. GET /store/<id> returns isomorphic 2-triple Turtle graph:
      final getResp = await gspHandler.handle(
        'GET',
        Uri.parse(mintedLoc),
        const <String, String>{'accept': 'text/turtle'},
        const Stream<List<int>>.empty(),
      );
      final getBytes = await _readAll(getResp.body);
      expect(getResp.statusCode, 200);
      final fetchedGraph = turtle.decode(
        utf8.decode(getBytes),
        baseIri: Iri.parse(mintedLoc),
      );
      expect(fetchedGraph.length, 2);
      expect(
        areGraphsIsomorphic(
          fetchedGraph,
          turtle.decode('''
              @prefix ex: <https://example.org/> .
              _:x ex:label "item-1" .
              _:y ex:label "item-2" .
            '''),
        ),
        isTrue,
      );

      // 5. Delete triples via /sparql DELETE WHERE -> HEAD /store/<id> returns 404:
      final updateResp = await sparqlHandler.handle(
        'POST',
        Uri.parse('https://example.org/sparql'),
        const <String, String>{'content-type': 'application/sparql-update'},
        Stream<List<int>>.value(
          utf8.encode('DELETE WHERE { GRAPH <$mintedLoc> { ?s ?p ?o } }'),
        ),
      );
      await _readAll(updateResp.body);
      expect(updateResp.statusCode, anyOf(200, 204));

      final headResp = await gspHandler.handle(
        'HEAD',
        Uri.parse(mintedLoc),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      await _readAll(headResp.body);
      expect(headResp.statusCode, 404);
    });

    test('matches GET status and Content-Type on HEAD across rdf11, rdf12Basic, and rdf12 graphs', () async {
      final storeIri = Iri.parse('https://example.org/store');
      final (store, cleanup) = await openStore(baseIri: storeIri);
      addTearDown(cleanup);
      final handler = GspHttpHandler(store: store, storeIri: storeIri);

      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');

      await store.put(
        GspGraphTarget.named(Iri.parse('https://example.org/store/g11')),
        InMemoryGraph(<Triple>[Triple(s, p, Literal.string('plain'))]),
      );
      await store.put(
        GspGraphTarget.named(Iri.parse('https://example.org/store/g12basic')),
        InMemoryGraph(<Triple>[
          Triple(s, p, Literal.langString('hello', 'en', BaseDirection.ltr)),
        ]),
      );
      await store.put(
        GspGraphTarget.named(Iri.parse('https://example.org/store/g12')),
        InMemoryGraph(<Triple>[
          Triple(s, p, TripleTerm.from(s, p, Literal.string('nested'))),
        ]),
      );

      final acceptHeaders = <Map<String, String>>[
        const <String, String>{},
        const <String, String>{'accept': 'text/turtle'},
        const <String, String>{'accept': 'text/turtle; version=1.1'},
        const <String, String>{'accept': 'text/turtle; version=1.2-basic'},
        const <String, String>{'accept': 'application/n-triples'},
      ];

      for (final path in <String>['g11', 'g12basic', 'g12']) {
        final uri = Uri.parse('https://example.org/store/$path');
        for (final reqHeaders in acceptHeaders) {
          final getRes = await handler.handle(
            'GET',
            uri,
            reqHeaders,
            const Stream<List<int>>.empty(),
          );
          await _readAll(getRes.body);
          final headRes = await handler.handle(
            'HEAD',
            uri,
            reqHeaders,
            const Stream<List<int>>.empty(),
          );
          final headBytes = await _readAll(headRes.body);
          expect(headBytes, isEmpty);
          expect(headRes.statusCode, getRes.statusCode);
          expect(
            _findHeader(headRes.headers, 'content-type'),
            _findHeader(getRes.headers, 'content-type'),
          );
          expect(
            _findHeader(headRes.headers, 'vary'),
            _findHeader(getRes.headers, 'vary'),
          );
        }
      }
    });
  });
}

void main() {
  _registerGraphStoreContractSuite(
    label: 'OxigraphStore.memory()',
    openStore:
        ({
          Iri? baseIri,
          int maxResultBytes = OxigraphStore.defaultMaxResultBytes,
          int maxGraphTriples = OxigraphStore.defaultMaxGraphTriples,
        }) async {
          final store = OxigraphStore.memory(
            baseIri: baseIri,
            maxResultBytes: maxResultBytes,
            maxGraphTriples: maxGraphTriples,
          );
          return (store, store.close);
        },
  );

  _registerGraphStoreContractSuite(
    label: 'OxigraphStore.open() (RocksDB)',
    skipReason: OxigraphStore.isRocksDbSupported
        ? null
        : 'Compiled without RocksDB support',
    openStore:
        ({
          Iri? baseIri,
          int maxResultBytes = OxigraphStore.defaultMaxResultBytes,
          int maxGraphTriples = OxigraphStore.defaultMaxGraphTriples,
        }) async {
          final dir = await Directory.systemTemp.createTemp('oxigraph_gsp_');
          final store = await OxigraphStore.open(
            dir.path,
            baseIri: baseIri,
            maxResultBytes: maxResultBytes,
            maxGraphTriples: maxGraphTriples,
          );
          return (
            store,
            () async {
              await store.close();
              if (await dir.exists()) {
                await dir.delete(recursive: true);
              }
            },
          );
        },
  );

  group(
    'OxigraphStore.openReadOnly GraphStore mode guards',
    skip: OxigraphStore.isRocksDbSupported
        ? null
        : 'Compiled without RocksDB support',
    () {
      test('supports head and get on openReadOnly while rejecting put, merge, create, and delete synchronously with readOnly', () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'oxigraph_gsp_ro_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final dbPath = '${tempDir.path}/primary';
        final snapPath = '${tempDir.path}/snap';
        final gTarget = GspNamedGraphTarget(
          Iri.parse('https://example.org/ro-graph'),
        );
        final sampleGraph = InMemoryGraph(<Triple>[
          Triple(
            IriTerm.parse('https://example.org/s'),
            IriTerm.parse('https://example.org/p'),
            Literal.string('readonly'),
          ),
        ]);

        final rw = await OxigraphStore.open(dbPath);
        await rw.put(gTarget, sampleGraph);
        await rw.backup(snapPath);
        await rw.close();

        final ro = await OxigraphStore.openReadOnly(snapPath);
        expect(await ro.head(gTarget), isNotNull);
        expect((await ro.get(gTarget))!.length, 1);

        Matcher throwsReadOnly() => throwsA(
          isA<OxigraphStoreStateError>().having(
            (e) => e.reason,
            'reason',
            OxigraphStoreStateReason.readOnly,
          ),
        );
        expect(() => ro.put(gTarget, sampleGraph), throwsReadOnly());
        expect(() => ro.merge(gTarget, sampleGraph), throwsReadOnly());
        expect(() => ro.create(sampleGraph), throwsReadOnly());
        expect(() => ro.delete(gTarget), throwsReadOnly());

        await ro.close();
        // Closed takes precedence over readOnly:
        expect(
          () => ro.put(gTarget, sampleGraph),
          throwsA(
            isA<OxigraphStoreStateError>().having(
              (e) => e.reason,
              'reason',
              OxigraphStoreStateReason.closed,
            ),
          ),
        );
      });
    },
  );
}
