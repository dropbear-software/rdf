import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_client.dart';
import 'package:sparql/gsp_server.dart';
import 'package:test/test.dart';

http.Client _loopbackClient(
  GspHttpHandler handler, {
  Uri Function(Uri outbound)? rewriteForProxy,
}) => MockClient.streaming((request, bodyStream) async {
  final incomingUri = rewriteForProxy != null
      ? rewriteForProxy(request.url)
      : request.url;
  final gspRes = await handler.handle(
    request.method,
    incomingUri,
    request.headers,
    bodyStream,
  );
  return http.StreamedResponse(
    gspRes.body,
    gspRes.statusCode,
    headers: gspRes.headers,
  );
});

void main() {
  final exP = IriTerm.parse('https://example.org/p');

  group('End-to-End GspHttpClient <-> GspHttpHandler Interoperability', () {
    test('round-trips Indirect and Direct addressing, +, %2531, Unicode paths, IDN IRIs, and RDF 1.1 / 1.2 graphs', () async {
      final storeIri = Iri.parse('https://data.example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);

      final handler = GspHttpHandler(store: store, storeIri: storeIri);
      final mockHttp = _loopbackClient(handler);

      final indirectClient = GspHttpClient(
        storeIri: storeIri,
        httpClient: mockHttp,
      );
      final directClient = GspHttpClient(
        storeIri: storeIri,
        httpClient: mockHttp,
        addressingMode: GspAddressingMode.direct,
      );
      addTearDown(() async {
        await indirectClient.close();
        await directClient.close();
      });

      // 1. Unicode Direct path <-> Indirect ?graph= equivalence (`https://data.example.org/gsp/館`):
      final uniIri = Iri.parse('https://data.example.org/gsp/館');
      final uniTarget = GspGraphTarget.named(uniIri);
      final bnode = BlankNode('card');
      final rdf12Graph = Graph([
        Triple(
          IriTerm(uniIri),
          Rdf.reifies,
          TripleTerm(Triple(bnode, exP, Literal.string('quoted'))),
        ),
        Triple(
          bnode,
          exP,
          Literal.lang('مرحبا', LanguageTag.parse('ar'), BaseDirection.rtl),
        ),
      ]);

      expect(
        await directClient.put(uniTarget, rdf12Graph),
        GraphWriteOutcome.created,
      );
      expect(
        await indirectClient.head(uniTarget),
        const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf12),
      );
      final fetchedViaIndirect = (await indirectClient.get(uniTarget))!;
      expect(areGraphsIsomorphic(fetchedViaIndirect, rdf12Graph), isTrue);

      // Merge via Indirect, observe via Direct:
      final extra = Graph([Triple(IriTerm(uniIri), exP, Literal.integer(42))]);
      expect(
        await indirectClient.merge(uniTarget, extra),
        GraphWriteOutcome.updated,
      );
      final fetchedViaDirect = (await directClient.get(uniTarget))!;
      expect(fetchedViaDirect.length, 3);

      // 2. Tricky Indirect-only graph IRIs (`+`, double-encoded `%2531`, IDN host):
      for (final trickyStr in <String>[
        'https://example.org/graphs/a+b',
        'http://www.example/%31',
        'https://bücher.example/catalog',
      ]) {
        final target = GspGraphTarget.named(Iri.parse(trickyStr));
        final g = Graph([
          Triple(IriTerm.parse(trickyStr), exP, Literal.string(trickyStr)),
        ]);
        expect(await indirectClient.put(target, g), GraphWriteOutcome.created);
        final roundTripped = (await indirectClient.get(target))!;
        expect(areGraphsIsomorphic(roundTripped, g), isTrue);
        expect(await indirectClient.delete(target), GraphDeleteOutcome.deleted);
        expect(await indirectClient.get(target), isNull);
        expect(
          await indirectClient.delete(target),
          GraphDeleteOutcome.notFound,
        );
      }

      // 3. Single-codec N-Triples client interoperability:
      final ntClient = GspHttpClient(
        storeIri: storeIri,
        httpClient: mockHttp,
        codecs: const <RdfGraphMediaCodec>[RdfGraphMediaCodec.ntriples],
      );
      addTearDown(ntClient.close);

      final mintedIri = await ntClient.create(extra);
      expect(mintedIri.value, startsWith('https://data.example.org/gsp/'));
      final mintedFetched = (await directClient.get(
        GspGraphTarget.named(mintedIri),
      ))!;
      expect(areGraphsIsomorphic(mintedFetched, extra), isTrue);
    });

    test('canonicalizes reverse-proxy requestUri against storeIri and handles trailing-slash and root storeIri', () async {
      final publicStoreIri = Iri.parse('https://public.example.org/rdf/store');
      final store = InMemoryGraphStore(baseIri: publicStoreIri);
      addTearDown(store.close);

      final handler = GspHttpHandler(store: store, storeIri: publicStoreIri);
      // Simulate reverse proxy rewriting scheme/host/port to internal 127.0.0.1:8080:
      final proxyHttp = _loopbackClient(
        handler,
        rewriteForProxy: (u) =>
            u.replace(scheme: 'http', host: '127.0.0.1', port: 8080),
      );

      final directClient = GspHttpClient(
        storeIri: publicStoreIri,
        httpClient: proxyHttp,
        addressingMode: GspAddressingMode.direct,
      );
      final indirectClient = GspHttpClient(
        storeIri: publicStoreIri,
        httpClient: proxyHttp,
      );
      addTearDown(() async {
        await directClient.close();
        await indirectClient.close();
      });

      // Direct PUT under reverse proxy keys graph under canonical publicStoreIri:
      final peopleIri = Iri.parse(
        'https://public.example.org/rdf/store/people',
      );
      final peopleGraph = Graph([
        Triple(IriTerm(peopleIri), exP, Literal.string('Alice')),
      ]);
      expect(
        await directClient.put(GspGraphTarget.named(peopleIri), peopleGraph),
        GraphWriteOutcome.created,
      );
      final viaIndirect = await indirectClient.get(
        GspGraphTarget.named(peopleIri),
      );
      expect(viaIndirect, isNotNull);
      expect(areGraphsIsomorphic(viaIndirect!, peopleGraph), isTrue);

      // Store-root POST behind reverse proxy emits public Location IRI:
      final minted = await indirectClient.create(peopleGraph);
      expect(minted.value, startsWith('https://public.example.org/rdf/store/'));

      // Verify trailing-slash storeIri (`https://public.example.org/gsp/`) and
      // root-path storeIri (`https://public.example.org`):
      for (final variantStr in <String>[
        'https://public.example.org/gsp/',
        'https://public.example.org',
      ]) {
        final vIri = Iri.parse(variantStr);
        final vStore = InMemoryGraphStore(baseIri: vIri);
        final vHandler = GspHttpHandler(store: vStore, storeIri: vIri);
        final vClient = GspHttpClient(
          storeIri: vIri,
          httpClient: _loopbackClient(vHandler),
          addressingMode: GspAddressingMode.direct,
        );

        final childPrefix = variantStr.endsWith('/')
            ? variantStr
            : '$variantStr/';
        final childTarget = GspGraphTarget.named(
          Iri.parse('${childPrefix}items/1'),
        );
        expect(
          await vClient.put(childTarget, peopleGraph),
          GraphWriteOutcome.created,
        );
        expect((await vClient.get(childTarget))!.length, 1);
        final vMinted = await vClient.create(peopleGraph);
        expect(vMinted.value, startsWith(childPrefix));

        await vClient.close();
        await vStore.close();
      }
    });

    test('resolves relative <> and <#frag> against per-mode baseIri across all four GSP write modes', () async {
      final storeIri = Iri.parse('https://public.example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final handler = GspHttpHandler(store: store, storeIri: storeIri);

      final relTurtle = utf8.encode('<> <https://example.org/p> <#anchor> .\n');
      const ttlHeaders = <String, String>{
        'Content-Type': 'text/turtle; charset=utf-8',
      };

      // 1. Direct PUT `/gsp/doc1` -> baseIri = `https://public.example.org/gsp/doc1`
      final r1 = await handler.handle(
        'PUT',
        Uri.parse('http://127.0.0.1:8080/gsp/doc1'),
        ttlHeaders,
        Stream<List<int>>.value(relTurtle),
      );
      expect(r1.statusCode, 201);
      final g1 = (await store.get(
        GspGraphTarget.named(Iri.parse('https://public.example.org/gsp/doc1')),
      ))!;
      expect(
        g1.contains(
          Triple(
            IriTerm.parse('https://public.example.org/gsp/doc1'),
            exP,
            IriTerm.parse('https://public.example.org/gsp/doc1#anchor'),
          ),
        ),
        isTrue,
      );

      // 2. Indirect PUT `/gsp?graph=<external>` -> baseIri = `<external>`
      final extIri = Iri.parse('https://thirdparty.example/datasets/alpha');
      final r2 = await handler.handle(
        'PUT',
        Uri.parse(
          'http://127.0.0.1:8080/gsp?graph=${Uri.encodeComponent(extIri.value)}',
        ),
        ttlHeaders,
        Stream<List<int>>.value(relTurtle),
      );
      expect(r2.statusCode, 201);
      final g2 = (await store.get(GspGraphTarget.named(extIri)))!;
      expect(
        g2.contains(
          Triple(
            IriTerm(extIri),
            exP,
            IriTerm.parse('https://thirdparty.example/datasets/alpha#anchor'),
          ),
        ),
        isTrue,
      );

      // 3. Indirect PUT `/gsp?default` -> baseIri = canonical `storeIri`
      final r3 = await handler.handle(
        'PUT',
        Uri.parse('http://127.0.0.1:8080/gsp?default'),
        ttlHeaders,
        Stream<List<int>>.value(relTurtle),
      );
      expect(r3.statusCode, 204);
      final g3 = (await store.get(GspGraphTarget.defaultGraph))!;
      expect(
        g3.contains(
          Triple(
            IriTerm(storeIri),
            exP,
            IriTerm.parse('https://public.example.org/gsp#anchor'),
          ),
        ),
        isTrue,
      );

      // 4. Store-root POST `/gsp` -> baseIri = canonical `storeIri`
      final r4 = await handler.handle(
        'POST',
        Uri.parse('http://127.0.0.1:8080/gsp'),
        ttlHeaders,
        Stream<List<int>>.value(relTurtle),
      );
      expect(r4.statusCode, 201);
      final mintedLoc = Iri.parse(r4.headers['location']!);
      final g4 = (await store.get(GspGraphTarget.named(mintedLoc)))!;
      expect(
        g4.contains(
          Triple(
            IriTerm(storeIri),
            exP,
            IriTerm.parse('https://public.example.org/gsp#anchor'),
          ),
        ),
        isTrue,
      );
    });

    test('streams multi-chunk GET snapshot concurrently with PUT replacement without ConcurrentModificationError', () async {
      final storeIri = Iri.parse('https://public.example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final handler = GspHttpHandler(store: store, storeIri: storeIri);

      // Populate ~1,200 triples (> 32 KB serialized) so outbound TurtleEncoder emits multiple chunks:
      final initial = Graph([
        for (var i = 0; i < 1200; i++)
          Triple(
            IriTerm.parse('https://example.org/item/$i'),
            exP,
            Literal.string('payload_value_$i'),
          ),
      ]);
      await store.put(GspGraphTarget.defaultGraph, initial);

      final getRes = await handler.handle(
        'GET',
        Uri.parse('https://public.example.org/gsp?default'),
        const <String, String>{'Accept': 'text/turtle'},
        const Stream<List<int>>.empty(),
      );
      expect(getRes.statusCode, 200);
      expect(getRes.headers['vary'], 'Accept');

      // Interleave a concurrent PUT while consuming chunks from getRes.body:
      final collectedBytes = <int>[];
      var chunkCount = 0;
      await for (final chunk in getRes.body) {
        chunkCount++;
        collectedBytes.addAll(chunk);
        if (chunkCount == 1) {
          final putRes = await handler.handle(
            'PUT',
            Uri.parse('https://public.example.org/gsp?default'),
            const <String, String>{'Content-Type': 'application/n-triples'},
            Stream<List<int>>.value(
              utf8.encode(
                '<https://example.org/replaced> <https://example.org/p> "after" .\n',
              ),
            ),
          );
          expect(putRes.statusCode, 204);
        }
      }

      expect(chunkCount, greaterThan(1));
      final streamedGraph = Graph();
      RdfGraphMediaCodec.turtle.decodeInto(
        utf8.decode(collectedBytes),
        streamedGraph,
      );
      expect(streamedGraph.length, 1200);

      // Subsequent GET observes the replacement graph:
      final afterGraph = (await store.get(GspGraphTarget.defaultGraph))!;
      expect(afterGraph.length, 1);
    });

    test('returns SparqlHttpResponse and leaves single-subscription body unlistened on 404 path misses', () async {
      final storeIri = Iri.parse('https://public.example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final handler = GspHttpHandler(store: store, storeIri: storeIri);

      var listened = false;
      var cancelled = false;
      final controller = StreamController<List<int>>(
        onListen: () => listened = true,
        onCancel: () => cancelled = true,
      )..add(utf8.encode('downstream payload'));
      unawaited(controller.close());

      final SparqlHttpResponse miss = await handler.handle(
        'POST',
        Uri.parse('https://public.example.org/other'),
        const <String, String>{'content-type': 'text/plain'},
        controller.stream,
      );
      expect(miss.statusCode, 404);
      expect(listened, isFalse);
      expect(cancelled, isFalse);

      // Downstream handler can still consume the single-subscription stream:
      final downstreamBytes = await controller.stream
          .expand((chunk) => chunk)
          .toList();
      expect(utf8.decode(downstreamBytes), 'downstream payload');
    });

    test('supports shared-store create(baseIri: storeBaseIri) with credential isolation, nullable HEAD profile, engine/proxy error mapping, canonical redactedTarget, and caller-Zone diagnostics', () async {
      // 1. Shared store configured for `/sparql` mounted behind `/store` with userInfo in storeIri:
      final sharedStore = InMemoryGraphStore(
        baseIri: Iri.parse('https://example.org/sparql'),
      );
      addTearDown(sharedStore.close);

      final credStoreIri = Iri.parse(
        'https://svc:top_secret@example.org/store',
      );
      final diagnostics = <(SparqlServerDiagnostic, Object?)>[];
      final sharedHandler = GspHttpHandler(
        store: sharedStore,
        storeIri: credStoreIri,
        onDiagnostic: (d) {
          diagnostics.add((d, Zone.current[#traceId]));
        },
      );

      final relPayload = utf8.encode(
        '<#item> <https://example.org/p> "ok" .\n',
      );
      final postCreateRes = await sharedHandler.handle(
        'POST',
        Uri.parse('https://example.org/store'),
        const <String, String>{'Content-Type': 'text/turtle'},
        Stream<List<int>>.value(relPayload),
      );
      expect(postCreateRes.statusCode, 201);
      final mintedLoc = postCreateRes.headers['location']!;
      expect(mintedLoc, startsWith('https://example.org/store/'));
      expect(mintedLoc, isNot(contains('top_secret')));
      final createdSnap = (await sharedStore.get(
        GspGraphTarget.named(Iri.parse(mintedLoc)),
      ))!;
      expect(
        createdSnap.subjects.single,
        IriTerm.parse('https://example.org/store#item'),
      );

      final putDefRes = await sharedHandler.handle(
        'PUT',
        Uri.parse('https://example.org/store?default'),
        const <String, String>{'Content-Type': 'text/turtle'},
        Stream<List<int>>.value(relPayload),
      );
      expect(putDefRes.statusCode, 204);
      final defSnap = (await sharedStore.get(GspGraphTarget.defaultGraph))!;
      expect(
        defSnap.subjects.single,
        IriTerm.parse('https://example.org/store#item'),
      );

      // 2. Closed store StateError -> 503 with canonical redactedTarget & caller-Zone correlation:
      await sharedStore.close();
      diagnostics.clear();
      await runZoned(() async {
        final closedRes = await sharedHandler.handle(
          'GET',
          Uri.parse('https://example.org/store/direct-child-uuid'),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(closedRes.statusCode, 503);
      }, zoneValues: const <Object?, Object?>{#traceId: 'req-42'});
      expect(diagnostics, hasLength(1));
      expect(diagnostics.single.$2, 'req-42');
      expect(
        diagnostics.single.$1.redactedTarget,
        'https://***@example.org/store',
      );
      expect(diagnostics.single.$1.stage, SparqlDiagnosticStage.gspRead);
      expect(diagnostics.single.$1.elapsed >= Duration.zero, isTrue);

      // 3. Nullable HEAD profile + all 6 SparqlEngineException subtypes:
      Object? errorToThrow;
      final customStore = _StubGraphStore(
        onHead: (_, _) async {
          final err = errorToThrow;
          if (err != null) {
            throw err;
          }
          return const GraphHeadInfo();
        },
        onDelete: (_, _) async {
          final err = errorToThrow;
          if (err != null) {
            throw err;
          }
          return GraphDeleteOutcome.deleted;
        },
      );
      final customHandler = GspHttpHandler(
        store: customStore,
        storeIri: Iri.parse('https://example.org/store'),
        onDiagnostic: (d) => diagnostics.add((d, null)),
      );

      final headUnpinned = await customHandler.handle(
        'HEAD',
        Uri.parse('https://example.org/store?default'),
        const <String, String>{'Accept': 'text/turtle'},
        const Stream<List<int>>.empty(),
      );
      expect(headUnpinned.statusCode, 200);
      expect(
        headUnpinned.headers['content-type'],
        'text/turtle; charset=utf-8',
      );

      final headPinned12 = await customHandler.handle(
        'HEAD',
        Uri.parse('https://example.org/store?default'),
        const <String, String>{'Accept': 'text/turtle; version=1.2'},
        const Stream<List<int>>.empty(),
      );
      expect(headPinned12.statusCode, 200);
      expect(
        headPinned12.headers['content-type'],
        'text/turtle; charset=utf-8; version=1.2',
      );

      final engineCases = <(SparqlEngineException, int)>[
        (
          SparqlSyntaxException(
            operation: 'gsp',
            target: 'oxigraph://mem',
            cause: 'Syntax',
          ),
          400,
        ),
        (
          SparqlDatasetConflictException(
            operation: 'gsp',
            target: 'oxigraph://mem',
            cause: 'Conflict',
          ),
          400,
        ),
        (
          SparqlEngineTimeoutException(
            operation: 'gsp',
            timeout: const Duration(milliseconds: 50),
            target: 'oxigraph://mem',
            cause: 'Timeout',
          ),
          503,
        ),
        (
          SparqlEngineQuotaException(
            limitName: 'maxBytes',
            maxAllowed: 10,
            target: 'oxigraph://mem',
          ),
          500,
        ),
        (
          SparqlEngineUnexpectedResultException(
            operation: 'HEAD',
            expectedForm: 'GRAPH',
            actualKind: 'ASK',
            target: 'oxigraph://mem',
            cause: 'Unexpected',
          ),
          500,
        ),
        (
          SparqlEvaluationException(
            operation: 'gsp',
            target: 'oxigraph://mem',
            cause: 'Storage error',
          ),
          500,
        ),
      ];
      for (final (err, expectedCode) in engineCases) {
        errorToThrow = err;
        final res = await customHandler.handle(
          'DELETE',
          Uri.parse('https://example.org/store?default'),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(res.statusCode, expectedCode);
        expect(diagnostics.last.$1.stage, SparqlDiagnosticStage.gspDelete);
      }

      // 4. Gateway GspHttpHandler(store: GspHttpClient(...)) maps upstream 404 on
      // put, merge, create, and ?default (get/head/delete) to 502 while keeping
      // absent named-graph 404 on get/head/delete silent:
      final upstream404Mock = MockClient.streaming((_, body) async {
        await body.drain<void>();
        return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
      });
      final proxyClient = GspHttpClient(
        storeIri: Iri.parse('https://upstream.internal/store'),
        httpClient: upstream404Mock,
      );
      addTearDown(proxyClient.close);

      diagnostics.clear();
      final gateway = GspHttpHandler(
        store: proxyClient,
        storeIri: Iri.parse('https://gateway.example.org/store'),
        onDiagnostic: (d) => diagnostics.add((d, null)),
      );

      // Absent named graph on GET, HEAD, DELETE -> silent 404:
      for (final verb in <String>['GET', 'HEAD', 'DELETE']) {
        final r = await gateway.handle(
          verb,
          Uri.parse('https://gateway.example.org/store/absent'),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(r.statusCode, 404, reason: 'Named graph $verb');
      }
      expect(diagnostics, isEmpty);

      // Upstream 404 on PUT, merge POST, create POST, and ?default GET/HEAD/DELETE -> 502 with diagnostics:
      final ttlBytes = utf8.encode(
        '<https://example.org/s> <https://example.org/p> "v" .\n',
      );
      for (final (verb, url, hasBody, expectedStage)
          in <(String, String, bool, SparqlDiagnosticStage)>[
            (
              'PUT',
              'https://gateway.example.org/store/g1',
              true,
              SparqlDiagnosticStage.gspWrite,
            ),
            (
              'POST',
              'https://gateway.example.org/store/g1',
              true,
              SparqlDiagnosticStage.gspWrite,
            ),
            (
              'POST',
              'https://gateway.example.org/store',
              true,
              SparqlDiagnosticStage.gspWrite,
            ),
            (
              'GET',
              'https://gateway.example.org/store?default',
              false,
              SparqlDiagnosticStage.gspRead,
            ),
            (
              'HEAD',
              'https://gateway.example.org/store?default',
              false,
              SparqlDiagnosticStage.gspRead,
            ),
            (
              'DELETE',
              'https://gateway.example.org/store?default',
              false,
              SparqlDiagnosticStage.gspDelete,
            ),
          ]) {
        final r = await gateway.handle(
          verb,
          Uri.parse(url),
          hasBody
              ? const <String, String>{'Content-Type': 'text/turtle'}
              : const <String, String>{},
          hasBody
              ? Stream<List<int>>.value(ttlBytes)
              : const Stream<List<int>>.empty(),
        );
        expect(r.statusCode, 502, reason: 'Upstream 404 on $verb $url');
        expect(diagnostics.last.$1.stage, expectedStage);
      }
      expect(diagnostics, hasLength(6));
    });

    test('aligns HEAD status and Content-Type with GET across RDF 1.1/1.2 graphs when store.head omits minimumProfile', () async {
      final backing = InMemoryGraphStore();
      addTearDown(backing.close);
      var getCallCount = 0;
      final unindexedStore = _UnindexedHeadGraphStore(
        backing,
        onGet: () => getCallCount++,
      );
      final handler = GspHttpHandler(
        store: unindexedStore,
        storeIri: Iri.parse('https://example.org/store'),
      );

      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');

      final g11Target = GspGraphTarget.named(
        Iri.parse('https://example.org/store/g11'),
      );
      final g12BasicTarget = GspGraphTarget.named(
        Iri.parse('https://example.org/store/g12basic'),
      );
      final g12Target = GspGraphTarget.named(
        Iri.parse('https://example.org/store/g12'),
      );

      await backing.put(
        g11Target,
        Graph(<Triple>[Triple(s, p, Literal.string('plain'))]),
      );
      await backing.put(
        g12BasicTarget,
        Graph(<Triple>[
          Triple(s, p, Literal.langString('hello', 'en', BaseDirection.ltr)),
        ]),
      );
      await backing.put(
        g12Target,
        Graph(<Triple>[
          Triple(s, p, TripleTerm.from(s, p, Literal.string('nested'))),
        ]),
      );

      final acceptCases = <Map<String, String>>[
        const <String, String>{},
        const <String, String>{'Accept': 'text/turtle'},
        const <String, String>{'Accept': 'text/turtle; version=1.1'},
        const <String, String>{'Accept': 'text/turtle; version=1.2-basic'},
        const <String, String>{'Accept': 'application/n-triples'},
      ];

      for (final uri in <Uri>[
        Uri.parse('https://example.org/store/g11'),
        Uri.parse('https://example.org/store/g12basic'),
        Uri.parse('https://example.org/store/g12'),
      ]) {
        for (final reqHeaders in acceptCases) {
          final getRes = await handler.handle(
            'GET',
            uri,
            reqHeaders,
            const Stream<List<int>>.empty(),
          );
          await getRes.body.drain<void>();
          final headRes = await handler.handle(
            'HEAD',
            uri,
            reqHeaders,
            const Stream<List<int>>.empty(),
          );
          final headBody = await headRes.body.toList();
          expect(headBody, isEmpty, reason: 'HEAD body for $uri $reqHeaders');
          expect(
            headRes.statusCode,
            getRes.statusCode,
            reason: 'Status parity for $uri $reqHeaders',
          );
          expect(
            headRes.headers['content-type'],
            getRes.headers['content-type'],
            reason: 'Content-Type parity for $uri $reqHeaders',
          );
          expect(
            headRes.headers['vary'],
            getRes.headers['vary'],
            reason: 'Vary parity for $uri $reqHeaders',
          );
        }
      }

      // Specific status expectations confirming 406 on downgraded version= pins:
      final head12As11 = await handler.handle(
        'HEAD',
        Uri.parse('https://example.org/store/g12'),
        const <String, String>{'Accept': 'text/turtle; version=1.1'},
        const Stream<List<int>>.empty(),
      );
      expect(head12As11.statusCode, 406);
      final head12BasicAs11 = await handler.handle(
        'HEAD',
        Uri.parse('https://example.org/store/g12basic'),
        const <String, String>{'Accept': 'text/turtle; version=1.1'},
        const Stream<List<int>>.empty(),
      );
      expect(head12BasicAs11.statusCode, 406);
      final head12As12Basic = await handler.handle(
        'HEAD',
        Uri.parse('https://example.org/store/g12'),
        const <String, String>{'Accept': 'text/turtle; version=1.2-basic'},
        const Stream<List<int>>.empty(),
      );
      expect(head12As12Basic.statusCode, 406);

      // Absent graph (404), malformed Accept (400), and non-RDF Accept (406)
      // must NOT call store.get() on HEAD:
      getCallCount = 0;
      final absentHead = await handler.handle(
        'HEAD',
        Uri.parse('https://example.org/store/missing'),
        const <String, String>{'Accept': 'text/turtle'},
        const Stream<List<int>>.empty(),
      );
      expect(absentHead.statusCode, 404);
      expect(absentHead.headers['vary'], 'Accept');
      expect(getCallCount, 0);

      final badAcceptHead = await handler.handle(
        'HEAD',
        Uri.parse('https://example.org/store/g12'),
        const <String, String>{'Accept': 'text/turtle; q=bad'},
        const Stream<List<int>>.empty(),
      );
      expect(badAcceptHead.statusCode, 400);
      expect(getCallCount, 0);

      final htmlHead = await handler.handle(
        'HEAD',
        Uri.parse('https://example.org/store/g12'),
        const <String, String>{'Accept': 'text/html'},
        const Stream<List<int>>.empty(),
      );
      expect(htmlHead.statusCode, 406);
      expect(htmlHead.headers['vary'], 'Accept');
      expect(getCallCount, 0);
    });
  });
}

final class _StubGraphStore implements GraphStore {
  final Future<GraphHeadInfo?> Function(GspGraphTarget, Duration?)? onHead;
  final Future<GraphDeleteOutcome> Function(GspGraphTarget, Duration?)?
  onDelete;

  _StubGraphStore({this.onHead, this.onDelete});

  @override
  Future<Graph?> get(GspGraphTarget target, {Duration? timeout}) async =>
      Graph();

  @override
  Future<GraphHeadInfo?> head(GspGraphTarget target, {Duration? timeout}) =>
      onHead!(target, timeout);

  @override
  Future<GraphWriteOutcome> put(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) async => GraphWriteOutcome.updated;

  @override
  Future<GraphWriteOutcome> merge(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) async => GraphWriteOutcome.updated;

  @override
  Future<Iri> create(Graph graph, {Iri? baseIri, Duration? timeout}) async =>
      Iri.parse('https://example.org/store/stub');

  @override
  Future<GraphDeleteOutcome> delete(
    GspGraphTarget target, {
    Duration? timeout,
  }) => onDelete!(target, timeout);

  @override
  Future<void> close() async {}
}

final class _UnindexedHeadGraphStore implements GraphStore {
  final GraphStore _inner;
  final void Function() onGet;

  _UnindexedHeadGraphStore(this._inner, {required this.onGet});

  @override
  Future<Graph?> get(GspGraphTarget target, {Duration? timeout}) {
    onGet();
    return _inner.get(target, timeout: timeout);
  }

  @override
  Future<GraphHeadInfo?> head(
    GspGraphTarget target, {
    Duration? timeout,
  }) async {
    final info = await _inner.head(target, timeout: timeout);
    return info == null ? null : const GraphHeadInfo(minimumProfile: null);
  }

  @override
  Future<GraphWriteOutcome> put(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) => _inner.put(target, graph, timeout: timeout);

  @override
  Future<GraphWriteOutcome> merge(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) => _inner.merge(target, graph, timeout: timeout);

  @override
  Future<Iri> create(Graph graph, {Iri? baseIri, Duration? timeout}) =>
      _inner.create(graph, baseIri: baseIri, timeout: timeout);

  @override
  Future<GraphDeleteOutcome> delete(
    GspGraphTarget target, {
    Duration? timeout,
  }) => _inner.delete(target, timeout: timeout);

  @override
  Future<void> close() => _inner.close();
}
