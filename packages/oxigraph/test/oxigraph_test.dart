import 'package:oxigraph/oxigraph.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/sparql.dart';
import 'package:test/test.dart';

void main() {
  group('OxigraphStore FFI & Build Hook Smoke Test', () {
    test(
      'executes RDF 1.2 SPARQL Update, SELECT, ASK, and CONSTRUCT end-to-end',
      () async {
        final store = OxigraphStore.memory();
        addTearDown(store.close);

        expect(await store.length(), 0);
        expect(await store.ask('ASK WHERE { ?s ?p ?o }'), isFalse);

        // Insert RDF 1.2 directional language literal + triple term via SPARQL 1.2 Update:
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
        expect(rows.variables, ['msg', 'claim']);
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
      },
    );

    test(
      'surfaces syntax errors from Oxigraph and enforces closed state',
      () async {
        final store = OxigraphStore.memory();
        await expectLater(
          store.select('SELECT * WHERE {'),
          throwsA(isA<FormatException>()),
        );

        await store.close();
        // Idempotent second close:
        await store.close();

        await expectLater(
          store.select('SELECT * WHERE { ?s ?p ?o }'),
          throwsStateError,
        );
        await expectLater(store.ask('ASK { ?s ?p ?o }'), throwsStateError);
      },
    );

    test('runs concurrent parallel read queries across isolates', () async {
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
        8,
        (_) => store.select(
          'SELECT ?s ?v WHERE { ?s <https://example.org/p> ?v }',
        ),
      );
      final results = await Future.wait(futures);
      for (final res in results) {
        expect(res.bindings, hasLength(3));
      }
    });
  });
}
