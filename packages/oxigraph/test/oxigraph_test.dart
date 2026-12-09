@TestOn('vm')
library;

import 'dart:async';

import 'package:oxigraph/oxigraph.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/sparql.dart' show SparqlProtocolException;
import 'package:test/test.dart';

void main() {
  group('OxigraphStore 0.2.0 FFI, Datasets, Quotas, Concurrency, & Rollback', () {
    test('executes RDF 1.2 SPARQL Update, SELECT, ASK, CONSTRUCT, and DESCRIBE end-to-end', () async {
      final store = OxigraphStore.memory();
      addTearDown(store.close);

      expect(await store.length(), 0);
      expect(await store.ask('ASK WHERE { ?s ?p ?o }'), isFalse);

      await store.update('''
        PREFIX ex: <https://example.org/>
        PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
        INSERT DATA {
          ex:alice ex:greeting "مرحبا"@ar--rtl .
          ex:reifier rdf:reifies <<( ex:alice ex:knows ex:bob )>> .
        }
      ''');

      expect(await store.length(), 2);
      expect(
        await store.ask(
          'ASK WHERE { <https://example.org/alice> ?p "مرحبا"@ar--rtl }',
          timeout: const Duration(seconds: 5),
        ),
        isTrue,
      );

      final rows = await store.select('''
        PREFIX ex: <https://example.org/>
        PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
        SELECT ?msg ?claim WHERE {
          ex:alice ex:greeting ?msg .
          ex:reifier rdf:reifies ?claim .
        }
      ''');
      expect(rows.variables, const <String>['msg', 'claim']);
      expect(rows.minimumProfile, RdfVersionProfile.rdf12);
      expect(rows.bindings, hasLength(1));

      final row = rows.bindings.single;
      final msg = row['msg']! as Literal;
      expect(msg.lexicalForm, 'مرحبا');
      expect(msg.language?.value, 'ar');
      expect(msg.baseDirection, BaseDirection.rtl);

      final claim = row['claim']! as TripleTerm;
      expect(
        claim.triple,
        Triple(
          IriTerm.parse('https://example.org/alice'),
          IriTerm.parse('https://example.org/knows'),
          IriTerm.parse('https://example.org/bob'),
        ),
      );

      final constructed = await store.construct('''
        PREFIX ex: <https://example.org/>
        CONSTRUCT { ?s ?p ?o } WHERE { ?s ?p ?o }
      ''');
      expect(constructed.length, 2);
      expect(constructed.minimumProfile, RdfVersionProfile.rdf12);

      final described = await store.describe(
        'DESCRIBE <https://example.org/alice>',
      );
      expect(described.length, greaterThanOrEqualTo(1));
    });

    test('enforces synchronous preconditions, token-free SparqlSyntaxException, query-stripped redactedTarget, and closed StateError', () async {
      expect(() => OxigraphStore.memory(maxResultBytes: 0), throwsRangeError);
      expect(
        () => OxigraphStore.memory(maxConcurrentQueries: 0),
        throwsRangeError,
      );
      expect(
        () => OxigraphStore.memory(
          baseIri: Iri.parse('https://example.org/ns#frag'),
        ),
        throwsArgumentError,
      );
      expect(
        () => OxigraphStore.memory(
          baseIri: Iri.parse('https://admin:s3cr3t@example.org/ns'),
        ),
        throwsArgumentError,
      );

      final store = OxigraphStore.memory(
        baseIri: Iri.parse('https://example.org/sparql?apikey=TOP_SECRET_KEY'),
      );
      expect(store.isPersistent, isFalse);
      expect(store.isReadOnly, isFalse);
      expect(store.isClosed, isFalse);

      // Ephemeral store rejects RocksDB maintenance methods synchronously with notPersistent:
      expect(
        () => store.backup('/tmp/unused-backup'),
        throwsA(
          isA<OxigraphStoreStateError>()
              .having((e) => e, 'isA<StateError>', isA<StateError>())
              .having(
                (e) => e.reason,
                'reason',
                OxigraphStoreStateReason.notPersistent,
              ),
        ),
      );
      expect(
        () => store.flush(),
        throwsA(
          isA<OxigraphStoreStateError>().having(
            (e) => e.reason,
            'reason',
            OxigraphStoreStateReason.notPersistent,
          ),
        ),
      );
      expect(
        () => store.optimize(),
        throwsA(
          isA<OxigraphStoreStateError>().having(
            (e) => e.reason,
            'reason',
            OxigraphStoreStateReason.notPersistent,
          ),
        ),
      );

      // ?query on store-level baseIri is stripped before SPARQL update & query base resolution:
      await store.update('INSERT DATA { <#item> <https://example.org/p> 1 }');
      expect(
        await store.ask('ASK { <#item> <https://example.org/p> 1 }'),
        isTrue,
      );
      expect(
        await store.ask(
          'ASK { <https://example.org/sparql#item> <https://example.org/p> 1 }',
        ),
        isTrue,
      );
      expect(
        await store.ask(
          'ASK { <https://example.org/sparql?apikey=TOP_SECRET_KEY#item> <https://example.org/p> 1 }',
        ),
        isFalse,
      );

      // Synchronous RangeError on timeout <= Duration.zero and ArgumentError on lone surrogates:
      final loneSurrogate = 'ASK { "${String.fromCharCode(0xD800)}" }';
      expect(() => store.length(timeout: Duration.zero), throwsRangeError);
      expect(
        () => store.select('SELECT * {}', timeout: Duration.zero),
        throwsRangeError,
      );
      expect(
        () => store.ask('ASK {}', timeout: const Duration(milliseconds: -1)),
        throwsRangeError,
      );
      expect(
        () => store.construct('CONSTRUCT WHERE {}', timeout: Duration.zero),
        throwsRangeError,
      );
      expect(
        () => store.describe('DESCRIBE <x:1>', timeout: Duration.zero),
        throwsRangeError,
      );
      expect(
        () => store.query('ASK {}', timeout: Duration.zero),
        throwsRangeError,
      );
      expect(
        () => store.update('CLEAR ALL', timeout: Duration.zero),
        throwsRangeError,
      );
      expect(() => store.query(loneSurrogate), throwsArgumentError);
      expect(() => store.update(loneSurrogate), throwsArgumentError);

      // Syntax errors throw SparqlSyntaxException with line/column only (zero query tokens or ?apikey=):
      late final SparqlSyntaxException syntaxErr;
      try {
        await store.select('SELECT * WHERE { ?s ?p "SECRET_SSN_123_45_6789"');
        fail('Expected SparqlSyntaxException');
      } on SparqlSyntaxException catch (e) {
        syntaxErr = e;
      }
      expect(syntaxErr, isNot(isA<SparqlProtocolException>()));
      expect(syntaxErr.redactedTarget, 'https://example.org/sparql');
      expect(syntaxErr.message, contains('line'));
      expect(syntaxErr.message, isNot(contains('TOP_SECRET_KEY')));
      expect(syntaxErr.message, isNot(contains('SECRET_SSN_123_45_6789')));
      expect(syntaxErr.toString(), isNot(contains('SECRET_SSN_123_45_6789')));

      await store.close();
      expect(store.isClosed, isTrue);
      await store.close(); // idempotent

      // Synchronous OxigraphStoreStateError(closed) (subclassing StateError) on all operations after close():
      Matcher throwsClosedStateError() => throwsA(
        isA<OxigraphStoreStateError>()
            .having((e) => e, 'isA<StateError>', isA<StateError>())
            .having((e) => e.reason, 'reason', OxigraphStoreStateReason.closed),
      );
      expect(
        () => store.select('SELECT * WHERE { ?s ?p ?o }'),
        throwsClosedStateError(),
      );
      expect(() => store.ask('ASK { ?s ?p ?o }'), throwsClosedStateError());
      expect(
        () => store.construct('CONSTRUCT WHERE {}'),
        throwsClosedStateError(),
      );
      expect(() => store.describe('DESCRIBE <x:1>'), throwsClosedStateError());
      expect(() => store.query('ASK {}'), throwsClosedStateError());
      expect(() => store.update('CLEAR ALL'), throwsClosedStateError());
      expect(() => store.length(), throwsClosedStateError());
      expect(() => store.flush(), throwsClosedStateError());
    });

    test('resolves store-level baseIri, overrides query/update datasets completely, and rejects USING/WITH conflicts before mutating', () async {
      final base = Iri.parse('https://data.example.org/ns/');
      final store = OxigraphStore.memory(baseIri: base);
      addTearDown(store.close);

      // 1. Store-level baseIri resolution across INSERT DATA and CONSTRUCT:
      await store.update('INSERT DATA { <alice> <knows> <#bob> }');
      expect(
        await store.ask(
          'ASK { <https://data.example.org/ns/alice> <https://data.example.org/ns/knows> <https://data.example.org/ns/#bob> }',
        ),
        isTrue,
      );
      final relGraph = await store.construct(
        'CONSTRUCT { <item> <tag> 1 } WHERE {}',
      );
      expect(
        relGraph.contains(
          Triple(
            IriTerm.parse('https://data.example.org/ns/item'),
            IriTerm.parse('https://data.example.org/ns/tag'),
            Literal.integer(1),
          ),
        ),
        isTrue,
      );

      // 2. Complete SparqlQueryDataset replacement (inline FROM and unrequested named graphs do not leak):
      final g1 = Iri.parse('https://data.example.org/g1');
      final g2 = Iri.parse('https://data.example.org/g2');
      await store.update('''
        CLEAR ALL ;
        INSERT DATA {
          <x:def> <x:p> "default" .
          GRAPH <https://data.example.org/g1> { <x:s1> <x:p> "g1" }
          GRAPH <https://data.example.org/g2> { <x:s2> <x:p> "g2" }
          GRAPH <https://data.example.org/g3> { <x:s3> <x:p> "g3" }
        }
      ''');

      // Protocol namedGraphIris: [g1] with empty defaultGraphIris wipes inline FROM <g3> and excludes g2/g3:
      final dsNamedOnly = SparqlQueryDataset(namedGraphIris: <Iri>[g1]);
      expect(
        await store.ask(
          'ASK FROM <https://data.example.org/g3> { ?s ?p ?o }',
          dataset: dsNamedOnly,
        ),
        isFalse,
      );
      final visibleNamed = await store.select(
        'SELECT ?g WHERE { GRAPH ?g { ?s ?p ?o } }',
        dataset: dsNamedOnly,
      );
      expect(visibleNamed.bindings, hasLength(1));
      expect(visibleNamed.bindings.single['g'], IriTerm(g1));

      // 3. Pre-execution USING / WITH conflict throws SparqlDatasetConflictException without committing earlier statements:
      final countBeforeConflict = await store.length();
      await expectLater(
        store.update('''
          INSERT DATA { <x:canary> <x:p> "should-not-commit" } ;
          WITH <https://data.example.org/g1>
          DELETE { ?s ?p ?o }
          WHERE { ?s ?p ?o }
          ''', dataset: SparqlUpdateDataset(usingGraphIris: <Iri>[g2])),
        throwsA(isA<SparqlDatasetConflictException>()),
      );
      expect(await store.length(), countBeforeConflict);
      expect(await store.ask('ASK { <x:canary> ?p ?o }'), isFalse);
    });

    test('enforces maxResultBytes quotas (observed: null) and throws SparqlEngineUnexpectedResultException on form mismatches', () async {
      final cappedStore = OxigraphStore.memory(maxResultBytes: 256);
      addTearDown(cappedStore.close);

      final triplesBuf = StringBuffer('INSERT DATA {\n');
      for (var i = 0; i < 20; i++) {
        triplesBuf.writeln(
          '  <https://example.org/item/$i> <https://example.org/value> "payload_string_$i" .',
        );
      }
      triplesBuf.writeln('}');
      await cappedStore.update(triplesBuf.toString());

      // Tiny ASK still fits well within 256 bytes:
      expect(await cappedStore.ask('ASK { ?s ?p ?o }'), isTrue);

      // SELECT & CONSTRUCT exceeding 256 bytes abortBoundedVecWriter -> SparqlEngineQuotaException(observed: null):
      await expectLater(
        cappedStore.select('SELECT ?s ?p ?o WHERE { ?s ?p ?o }'),
        throwsA(
          isA<SparqlEngineQuotaException>()
              .having((e) => e.limitName, 'limitName', 'maxResultBytes')
              .having((e) => e.maxAllowed, 'maxAllowed', 256)
              .having((e) => e.observed, 'observed', isNull),
        ),
      );
      await expectLater(
        cappedStore.construct('CONSTRUCT { ?s ?p ?o } WHERE { ?s ?p ?o }'),
        throwsA(
          isA<SparqlEngineQuotaException>().having(
            (e) => e.observed,
            'observed',
            isNull,
          ),
        ),
      );

      // Typed form mismatches throw SparqlEngineUnexpectedResultException (disjoint from SparqlProtocolException):
      await expectLater(
        cappedStore.select('ASK {}'),
        throwsA(
          isA<SparqlEngineUnexpectedResultException>()
              .having((e) => e.expectedForm, 'expectedForm', 'SELECT')
              .having((e) => e.actualKind, 'actualKind', 'ASK'),
        ),
      );
      await expectLater(
        cappedStore.ask('SELECT (1 AS ?x) {}'),
        throwsA(isA<SparqlEngineUnexpectedResultException>()),
      );
      await expectLater(
        cappedStore.construct('ASK {}'),
        throwsA(isA<SparqlEngineUnexpectedResultException>()),
      );
      await expectLater(
        cappedStore.describe('SELECT (1 AS ?x) {}'),
        throwsA(isA<SparqlEngineUnexpectedResultException>()),
      );
    });

    test('detaches timed-out permit-queue waiters in O(1), rolls back timed-out transactional updates, and cancels untimed queries on close()', () async {
      final store = OxigraphStore.memory(maxConcurrentQueries: 1);

      final seedBuf = StringBuffer(
        'INSERT DATA {\n  GRAPH <https://example.org/seed> {\n',
      );
      for (var i = 0; i < 32; i++) {
        seedBuf.writeln(
          '    <https://example.org/s$i> <https://example.org/p> "val_$i" .',
        );
      }
      seedBuf.writeln('  }\n}');
      await store.update(seedBuf.toString());
      expect(await store.length(), 32);

      // 1. Atomic rollback of a multi-statement update that times out mid-transaction:
      await expectLater(
        store.update('''
          INSERT DATA { <https://example.org/canary> <https://example.org/p> "must-rollback" } ;
          INSERT { <https://example.org/derived> <https://example.org/v> ?combo }
          WHERE {
            GRAPH <https://example.org/seed> {
              ?s1 ?p1 ?o1 .
              ?s2 ?p2 ?o2 .
              ?s3 ?p3 ?o3 .
              ?s4 ?p4 ?o4 .
            }
            BIND(CONCAT(STR(?s1), STR(?s2), STR(?s3), STR(?s4)) AS ?combo)
          }
          ''', timeout: const Duration(milliseconds: 25)),
        throwsA(isA<SparqlEngineTimeoutException>()),
      );

      // Earlier INSERT DATA statement in the same transaction was rolled back cleanly:
      expect(
        await store.ask('ASK { <https://example.org/canary> ?p ?o }'),
        isFalse,
      );
      expect(await store.length(), 32);

      // 2. maxConcurrentQueries: 1 permit-queue waiter timeout detaches in O(1) without leaking permits:
      final slowRead = store.select('''
        SELECT (COUNT(*) AS ?c) WHERE {
          GRAPH <https://example.org/seed> {
            ?s1 ?p1 ?o1 .
            ?s2 ?p2 ?o2 .
            ?s3 ?p3 ?o3 .
            ?s4 ?p4 ?o4 .
          }
        }
        ''', timeout: const Duration(milliseconds: 120));
      final queuedRead = store.ask(
        'ASK { GRAPH <https://example.org/seed> { ?s ?p ?o } }',
        timeout: const Duration(milliseconds: 15),
      );
      final queuedLen = store.length(timeout: const Duration(milliseconds: 15));

      await expectLater(
        queuedRead,
        throwsA(isA<SparqlEngineTimeoutException>()),
      );
      await expectLater(
        queuedLen,
        throwsA(isA<SparqlEngineTimeoutException>()),
      );
      await slowRead.catchError(
        (_) => SparqlSelectResults(variables: const <String>[]),
      );

      // Permit returned cleanly to pool after slowRead settled:
      expect(await store.length(), 32);
      expect(
        await store.ask(
          'ASK { GRAPH <https://example.org/seed> { ?s ?p ?o } }',
        ),
        isTrue,
      );

      // 3. close() cancels an untimed in-flight query via unconditional OxiCancelToken -> StateError:
      final untimedQuery = store.select('''
        SELECT (COUNT(*) AS ?c) WHERE {
          GRAPH <https://example.org/seed> {
            ?s1 ?p1 ?o1 .
            ?s2 ?p2 ?o2 .
            ?s3 ?p3 ?o3 .
            ?s4 ?p4 ?o4 .
            ?s5 ?p5 ?o5 .
          }
        }
      ''');
      final untimedExpectation = expectLater(
        untimedQuery,
        throwsA(
          isA<OxigraphStoreStateError>()
              .having((e) => e, 'isA<StateError>', isA<StateError>())
              .having(
                (e) => e.reason,
                'reason',
                OxigraphStoreStateReason.closed,
              ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));
      await store.close();
      await untimedExpectation;
    });

    test(
      'runs concurrent parallel read queries across worker isolates',
      () async {
        final store = OxigraphStore.memory();
        addTearDown(store.close);

        await store.update('''
        PREFIX ex: <https://example.org/>
        INSERT DATA {
          ex:s1 ex:p 1 .
          ex:s2 ex:p 2 .
          ex:s3 ex:p 3 .
        }
      ''');

        final futures = List<Future<SparqlSelectResults>>.generate(
          12,
          (_) => store.select(
            'SELECT ?s ?v WHERE { ?s <https://example.org/p> ?v }',
          ),
        );
        final results = await Future.wait(futures);
        for (final res in results) {
          expect(res.bindings, hasLength(3));
        }
      },
    );
  });
}
