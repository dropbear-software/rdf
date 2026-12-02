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
  });
}
