import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp.dart';
import 'package:test/test.dart';

void main() {
  final exS = IriTerm.parse('https://example.org/s');
  final exP = IriTerm.parse('https://example.org/p');
  final exO1 = Literal.string('one');
  final exO2 = Literal.string('two');

  group('GspGraphTarget & GraphHeadInfo', () {
    test('enforces fragment-free absolute IRIs and redacts diagnostics in toString()', () {
      expect(
        identical(GspGraphTarget.defaultGraph, GspGraphTarget.defaultGraph),
        isTrue,
      );
      expect(
        GspGraphTarget.defaultGraph.toString(),
        'GspGraphTarget.defaultGraph',
      );

      final g1 = Iri.parse('https://example.org/graphs/1');
      final t1 = GspGraphTarget.named(g1);
      final t2 = GspNamedGraphTarget(Iri.parse('https://example.org/graphs/1'));
      expect(t1, equals(t2));
      expect(t1.hashCode, equals(t2.hashCode));
      expect((t1 as GspNamedGraphTarget).iri, equals(g1));

      // Rejects #fragment (both non-empty and empty `#`):
      expect(
        () => GspGraphTarget.named(Iri.parse('https://example.org/g#frag')),
        throwsArgumentError,
      );
      expect(
        () => GspGraphTarget.named(Iri.parse('https://example.org/g#')),
        throwsArgumentError,
      );

      // Redacts //user:pass@ and escapes Bidi_Control in toString():
      final credTarget = GspGraphTarget.named(
        Iri.parse('https://admin:s3cr3t@example.org/g/\u202Ertl'),
      );
      expect(credTarget.toString(), isNot(contains('admin')));
      expect(credTarget.toString(), isNot(contains('s3cr3t')));
      expect(
        credTarget.toString(),
        r'GspGraphTarget.named(https://***@example.org/g/\u202Ertl)',
      );

      // GraphHeadInfo value equality & nullable defaults:
      const hDefault = GraphHeadInfo();
      expect(hDefault.minimumProfile, isNull);
      expect(hDefault, equals(const GraphHeadInfo(minimumProfile: null)));
      expect(
        hDefault.hashCode,
        equals(const GraphHeadInfo(minimumProfile: null).hashCode),
      );
      expect(
        hDefault,
        isNot(
          equals(const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf11)),
        ),
      );
      expect(
        const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf11),
        equals(const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf11)),
      );
      expect(
        const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf11),
        isNot(
          equals(const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf12)),
        ),
      );
      expect(hDefault.toString(), 'GraphHeadInfo(minimumProfile: null)');
      expect(
        const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf11).toString(),
        'GraphHeadInfo(minimumProfile: 1.1)',
      );
    });
  });

  group('InMemoryGraphStore Quad-Store Lifecycle & Snapshot Isolation', () {
    test('implements exact quad-store lifecycle matrix for defaultGraph and named graphs', () async {
      final store = InMemoryGraphStore();
      addTearDown(store.close);

      const def = GspGraphTarget.defaultGraph;
      final named = GspGraphTarget.named(Iri.parse('https://example.org/g1'));
      final nonEmpty = Graph([Triple(exS, exP, exO1)]);
      final nonEmpty2 = Graph([Triple(exS, exP, exO2)]);
      final empty = Graph();

      // Initial state: defaultGraph exists (empty), named graph is absent (null).
      final initDef = await store.get(def);
      expect(initDef, isNotNull);
      expect(initDef!.isEmpty, isTrue);
      expect(
        await store.head(def),
        const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf11),
      );
      expect(await store.get(named), isNull);
      expect(await store.head(named), isNull);

      // Default graph lifecycle: put/merge always return `updated`; delete always `deleted`.
      expect(await store.delete(def), GraphDeleteOutcome.deleted);
      expect(await store.put(def, empty), GraphWriteOutcome.updated);
      expect(await store.merge(def, empty), GraphWriteOutcome.updated);
      expect(await store.put(def, nonEmpty), GraphWriteOutcome.updated);
      expect((await store.get(def))!.length, 1);
      expect(await store.merge(def, nonEmpty2), GraphWriteOutcome.updated);
      expect((await store.get(def))!.length, 2);
      expect(await store.put(def, empty), GraphWriteOutcome.updated);
      expect((await store.get(def))!.isEmpty, isTrue);
      expect(await store.merge(def, nonEmpty), GraphWriteOutcome.updated);
      expect(await store.delete(def), GraphDeleteOutcome.deleted);
      expect((await store.get(def))!.isEmpty, isTrue);

      // Absent named graph with empty put/merge remains absent and returns `updated`; delete returns `notFound`:
      expect(await store.put(named, empty), GraphWriteOutcome.updated);
      expect(await store.get(named), isNull);
      expect(await store.merge(named, empty), GraphWriteOutcome.updated);
      expect(await store.get(named), isNull);
      expect(await store.delete(named), GraphDeleteOutcome.notFound);

      // Absent named graph + non-empty put -> `created`; existing + non-empty put -> `updated`:
      expect(await store.put(named, nonEmpty), GraphWriteOutcome.created);
      expect(
        (await store.get(named))!.contains(Triple(exS, exP, exO1)),
        isTrue,
      );
      expect(await store.put(named, nonEmpty2), GraphWriteOutcome.updated);
      final afterReplace = (await store.get(named))!;
      expect(afterReplace.length, 1);
      expect(afterReplace.contains(Triple(exS, exP, exO2)), isTrue);

      // Existing named graph + empty merge -> no-op `updated`:
      expect(await store.merge(named, empty), GraphWriteOutcome.updated);
      expect((await store.get(named))!.length, 1);

      // Existing named graph + empty put -> clears & auto-prunes, returns `updated`:
      expect(await store.put(named, empty), GraphWriteOutcome.updated);
      expect(await store.get(named), isNull);
      expect(await store.head(named), isNull);

      // Absent named graph + non-empty merge -> `created`; existing + non-empty merge -> `updated`:
      expect(await store.merge(named, nonEmpty), GraphWriteOutcome.created);
      expect(await store.merge(named, nonEmpty2), GraphWriteOutcome.updated);
      expect((await store.get(named))!.length, 2);

      // Delete existing named graph -> `deleted`; repeated delete -> `notFound`:
      expect(await store.delete(named), GraphDeleteOutcome.deleted);
      expect(await store.get(named), isNull);
      expect(await store.delete(named), GraphDeleteOutcome.notFound);
    });

    test(
      'tracks RdfVersionProfile across rdf11, rdf12Basic, and rdf12 in head()',
      () async {
        final store = InMemoryGraphStore();
        addTearDown(store.close);

        final gBasic = GspGraphTarget.named(
          Iri.parse('https://example.org/basic'),
        );
        final gFull = GspGraphTarget.named(
          Iri.parse('https://example.org/full'),
        );

        final dirLit = Literal.lang(
          'مرحبا',
          LanguageTag.parse('ar'),
          BaseDirection.rtl,
        );
        await store.put(gBasic, Graph([Triple(exS, exP, dirLit)]));
        expect(
          await store.head(gBasic),
          const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf12Basic),
        );

        final tripleTerm = TripleTerm(Triple(exS, exP, exO1));
        await store.put(gFull, Graph([Triple(exS, Rdf.reifies, tripleTerm)]));
        expect(
          await store.head(gFull),
          const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf12),
        );
      },
    );

    test('guarantees snapshot isolation on get, put, merge, and create without ConcurrentModificationError', () async {
      final store = InMemoryGraphStore();
      addTearDown(store.close);

      final target = GspGraphTarget.named(
        Iri.parse('https://example.org/snap'),
      );
      final callerGraph = Graph([
        Triple(exS, exP, Literal.integer(1)),
        Triple(exS, exP, Literal.integer(2)),
        Triple(exS, exP, Literal.integer(3)),
      ]);

      await store.put(target, callerGraph);
      // Mutating callerGraph after put does not affect stored triples:
      callerGraph.add(Triple(exS, exP, Literal.integer(999)));
      final snap = (await store.get(target))!;
      expect(snap.length, 3);
      expect(() => snap.add(Triple(exS, exP, exO1)), throwsUnsupportedError);

      // Interleave concurrent put/merge/delete while iterating snap across async turns:
      final seen = <Triple>[];
      final iter = snap.triples.iterator;
      expect(iter.moveNext(), isTrue);
      seen.add(iter.current);

      await store.put(
        target,
        Graph([Triple(exS, exP, Literal.string('replaced'))]),
      );
      await store.merge(
        target,
        Graph([Triple(exS, exP, Literal.string('merged'))]),
      );
      await store.delete(target);

      while (iter.moveNext()) {
        seen.add(iter.current);
      }
      expect(seen.length, 3);
      expect(await store.get(target), isNull);
    });

    test('seeds from initialDataset while ignoring BlankNode-named graphs and detaching from source Dataset', () async {
      final iriGraphName = IriTerm.parse('https://example.org/named');
      final bnodeGraphName = BlankNode('bGraph');
      final seed = Dataset([
        Quad(Triple(exS, exP, exO1)),
        Quad(Triple(exS, exP, exO2), iriGraphName),
        Quad(Triple(exS, exP, Literal.string('ignored')), bnodeGraphName),
      ]);

      final store = InMemoryGraphStore(initialDataset: seed);
      addTearDown(store.close);

      // Mutating seed afterwards does not leak into store:
      seed.clear();

      final defSnap = (await store.get(GspGraphTarget.defaultGraph))!;
      expect(defSnap.length, 1);
      expect(defSnap.contains(Triple(exS, exP, exO1)), isTrue);

      final namedSnap = (await store.get(
        GspGraphTarget.named(iriGraphName.iri),
      ))!;
      expect(namedSnap.length, 1);
      expect(namedSnap.contains(Triple(exS, exP, exO2)), isTrue);
    });

    test('standardizes blank nodes apart on merge including nested RDF 1.2 TripleTerms', () async {
      final store = InMemoryGraphStore();
      addTearDown(store.close);

      final target = GspGraphTarget.named(
        Iri.parse('https://example.org/bnode'),
      );
      final b0 = BlankNode('b0');
      final quoted = TripleTerm(Triple(b0, exP, exO1));
      final payload = Graph([
        Triple(b0, exP, exO2),
        Triple(b0, Rdf.reifies, quoted),
      ]);

      expect(await store.merge(target, payload), GraphWriteOutcome.created);
      expect(await store.merge(target, payload), GraphWriteOutcome.updated);

      final merged = (await store.get(target))!;
      expect(merged.length, 4);

      // Verify isomorphic to two disjoint copies of the bnode pattern:
      final bA = BlankNode('a');
      final bB = BlankNode('b');
      final expected = Graph([
        Triple(bA, exP, exO2),
        Triple(bA, Rdf.reifies, TripleTerm(Triple(bA, exP, exO1))),
        Triple(bB, exP, exO2),
        Triple(bB, Rdf.reifies, TripleTerm(Triple(bB, exP, exO1))),
      ]);
      expect(areGraphsIsomorphic(merged, expected), isTrue);
    });

    test('mints child IRIs on create(), validates baseIri, and enforces close() StateError', () async {
      // Invalid baseIri cases:
      expect(
        () => InMemoryGraphStore(
          baseIri: Iri.parse('https://example.org/store#frag'),
        ),
        throwsArgumentError,
      );
      expect(
        () => InMemoryGraphStore(
          baseIri: Iri.parse('https://example.org/store?q=1'),
        ),
        throwsArgumentError,
      );
      expect(
        () => InMemoryGraphStore(
          baseIri: Iri.parse('https://bücher.example/store'),
        ),
        throwsArgumentError,
      );
      expect(
        () => InMemoryGraphStore(
          baseIri: Iri.parse('https://svc:secret@example.org/store'),
        ),
        throwsArgumentError,
      );

      final defaultStore = InMemoryGraphStore();
      final g = Graph([Triple(exS, exP, exO1)]);
      final minted1 = await defaultStore.create(g);
      final minted2 = await defaultStore.create(g);
      expect(minted1, isNot(equals(minted2)));
      expect(
        minted1.value,
        matches(RegExp(r'^https://sparql\.invalid/graphs/[0-9a-f]{32}$')),
      );
      expect(minted1.value, isNot(contains('/.well-known/genid/')));
      expect(
        (await defaultStore.get(GspGraphTarget.named(minted1)))!.length,
        1,
      );

      // Per-call create(baseIri: ...) overrides store baseIri (with or without trailing '/'):
      final overrideNoSlash = await defaultStore.create(
        g,
        baseIri: Iri.parse('https://shared.example.org/store'),
      );
      final overrideWithSlash = await defaultStore.create(
        g,
        baseIri: Iri.parse('https://shared.example.org/store/'),
      );
      expect(
        overrideNoSlash.value,
        matches(RegExp(r'^https://shared\.example\.org/store/[0-9a-f]{32}$')),
      );
      expect(
        overrideWithSlash.value,
        matches(RegExp(r'^https://shared\.example\.org/store/[0-9a-f]{32}$')),
      );

      // Invalid per-call baseIri, empty graph, and non-positive timeout throw SYNCHRONOUSLY:
      expect(() => defaultStore.create(Graph()), throwsArgumentError);
      expect(
        () => defaultStore.create(
          g,
          baseIri: Iri.parse('https://u:pw@shared.example.org/store'),
        ),
        throwsArgumentError,
      );
      expect(
        () => defaultStore.create(
          g,
          baseIri: Iri.parse('https://shared.example.org/store?q=1'),
        ),
        throwsArgumentError,
      );
      expect(
        () => defaultStore.get(
          GspGraphTarget.defaultGraph,
          timeout: Duration.zero,
        ),
        throwsRangeError,
      );
      expect(
        () => defaultStore.head(
          GspGraphTarget.defaultGraph,
          timeout: const Duration(milliseconds: -1),
        ),
        throwsRangeError,
      );
      expect(
        () => defaultStore.put(
          GspGraphTarget.defaultGraph,
          g,
          timeout: Duration.zero,
        ),
        throwsRangeError,
      );
      expect(
        () => defaultStore.merge(
          GspGraphTarget.defaultGraph,
          g,
          timeout: Duration.zero,
        ),
        throwsRangeError,
      );
      expect(
        () => defaultStore.create(g, timeout: Duration.zero),
        throwsRangeError,
      );
      expect(
        () => defaultStore.delete(
          GspGraphTarget.defaultGraph,
          timeout: Duration.zero,
        ),
        throwsRangeError,
      );

      // Custom baseIri with empty path (`https://example.org`):
      final rootStore = InMemoryGraphStore(
        baseIri: Iri.parse('https://example.org'),
      );
      final rootMinted = await rootStore.create(g);
      expect(
        rootMinted.value,
        matches(RegExp(r'^https://example\.org/[0-9a-f]{32}$')),
      );
      await rootStore.close();

      // Close is idempotent and blocks subsequent operations SYNCHRONOUSLY with StateError:
      await defaultStore.close();
      await defaultStore.close();
      expect(
        () => defaultStore.get(GspGraphTarget.defaultGraph),
        throwsStateError,
      );
      expect(
        () => defaultStore.head(GspGraphTarget.defaultGraph),
        throwsStateError,
      );
      expect(
        () => defaultStore.put(GspGraphTarget.defaultGraph, g),
        throwsStateError,
      );
      expect(
        () => defaultStore.merge(GspGraphTarget.defaultGraph, g),
        throwsStateError,
      );
      expect(() => defaultStore.create(g), throwsStateError);
      expect(
        () => defaultStore.delete(GspGraphTarget.defaultGraph),
        throwsStateError,
      );
    });
  });

  group('GraphStoreException Credential & Bidi_Control Redaction', () {
    test('redacts literal //***@, percent-encoded %2F%2F***%40, and Bidi_Control across all subclasses', () {
      const targetWithBoth =
          'https://svc:pw1@store.example/gsp?graph=https%3A%2F%2Fusr%3Apw2%40inner.example%2Fg';

      final List<GraphStoreException> exceptions = <GraphStoreException>[
        GraphStoreStatusException(
          statusCode: 405,
          method: 'PATCH',
          target: targetWithBoth,
          location: ' /store/next?token=SECRET#frag ',
          retryAfter: '   ',
          allow: ' GET, HEAD, PUT, POST, DELETE ',
          responseBody: 'Upstream https://db:secret@backend.internal/?apikey=SECRET\u202Eerr',
        ),
        GraphStoreFormatException(
          method: 'GET',
          target: targetWithBoth,
          cause: 'Bad syntax near https://u:p@vault.example/x?token=SECRET',
          responseBody: 'broken payload https://u:p@vault.example/y?k=SECRET',
        ),
        GraphStoreQuotaException(
          limitName: 'maxGraphTriples',
          maxAllowed: 1024,
          observed: 1025,
          target: targetWithBoth,
        ),
        GraphStoreTimeoutException(
          method: 'GET',
          timeout: const Duration(milliseconds: 500),
          target: targetWithBoth,
          cause: 'Timed out fetching https://svc:pw1@store.example/gsp?token=SECRET',
        ),
        GraphStoreTransportException(
          method: 'POST',
          target: targetWithBoth,
          cause: 'SocketException connecting to https://svc:pw1@store.example/gsp?token=SECRET',
        ),
      ];

      for (final ex in exceptions) {
        final text = ex.toString();
        expect(text, isNot(contains('pw1')));
        expect(text, isNot(contains('pw2')));
        expect(text, isNot(contains('secret')));
        expect(text, isNot(contains('SECRET')));
        expect(text, isNot(contains('u:p')));
        expect(text, isNot(contains('\u202E')));
        expect(ex.redactedTarget, 'https://***@store.example/gsp');

        // Verify exhaustive sealed switch across all 5 GraphStoreException subtypes:
        final kind = switch (ex) {
          GraphStoreStatusException(
            :final statusCode,
            :final location,
            :final retryAfter,
            :final allow,
          ) =>
            'status:$statusCode:$location:$retryAfter:$allow',
          GraphStoreFormatException(:final method, :final responseExcerpt) =>
            'format:$method:$responseExcerpt',
          GraphStoreQuotaException(:final limitName) => 'quota:$limitName',
          GraphStoreTimeoutException(:final timeout) =>
            'timeout:${timeout.inMilliseconds}',
          GraphStoreTransportException(:final method) => 'transport:$method',
        };
        expect(kind, isNotEmpty);
      }

      final statusEx = exceptions.first as GraphStoreStatusException;
      expect(statusEx.location, '/store/next');
      expect(statusEx.retryAfter, isNull);
      expect(statusEx.allow, 'GET, HEAD, PUT, POST, DELETE');
      expect(statusEx.message, contains('(Location: /store/next)'));
      expect(
        statusEx.message,
        contains('(Allow: GET, HEAD, PUT, POST, DELETE)'),
      );
      expect(statusEx.message, isNot(contains('Retry-After')));

      final queryOnlyLoc = GraphStoreStatusException(
        statusCode: 302,
        method: 'GET',
        target: targetWithBoth,
        location: '?token=SECRET',
      );
      expect(queryOnlyLoc.location, isNull);
    });
  });
}
