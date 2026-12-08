import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_client.dart';
import 'package:sparql/gsp_server.dart';

/// Self-contained W3C SPARQL 1.2 Graph Store Protocol (GSP) example wiring
/// [GspHttpClient] to [GspHttpHandler] and [InMemoryGraphStore] in-process
/// without OS sockets, demonstrating per-call deadlines, triple quotas,
/// nullable [GraphHeadInfo.minimumProfile], and [SparqlServerDiagnostic]
/// stage/latency telemetry.
Future<void> main() async {
  final storeIri = Iri.parse('https://data.example.org/gsp');
  final store = InMemoryGraphStore(baseIri: storeIri);
  final handler = GspHttpHandler(
    store: store,
    storeIri: storeIri,
    maxGraphTriples: 100000,
    requestTimeout: const Duration(seconds: 10),
    onDiagnostic: (d) {
      print(
        'GSP diagnostic [${d.stage.name}, ${d.elapsed.inMicroseconds}us]: '
        '${d.statusCode} ${d.method} ${d.redactedTarget} — ${d.message}',
      );
    },
  );

  // Wire GspHttpClient directly to GspHttpHandler in-process without OS sockets:
  final transport = MockClient.streaming((request, bodyStream) async {
    final response = await handler.handle(
      request.method,
      request.url,
      request.headers,
      bodyStream,
    );
    return http.StreamedResponse(
      response.body,
      response.statusCode,
      headers: response.headers,
    );
  });

  final client = GspHttpClient(
    storeIri: storeIri,
    httpClient: transport,
    closeInnerClient: true,
    maxGraphTriples: 100000,
    requestTimeout: const Duration(seconds: 5),
  );

  try {
    final alice = IriTerm.parse('https://example.org/people/alice');
    final namePred = IriTerm.parse('http://xmlns.com/foaf/0.1/name');
    final claimsPred = IriTerm.parse('https://example.org/vocab#claims');

    // 1. Replace a named graph (`PUT /gsp?graph=...` -> 201 Created):
    final profileTarget = GspGraphTarget.named(
      Iri.parse('https://data.example.org/gsp/profiles/alice'),
    );
    final writeOutcome = await client.put(
      profileTarget,
      Graph([Triple(alice, namePred, Literal.string('Alice'))]),
      timeout: const Duration(seconds: 3),
    );
    print('PUT named graph -> $writeOutcome');

    // 2. Merge an RDF 1.2 quoted triple term (`POST /gsp?graph=...` -> 204):
    final proposition = TripleTerm(
      Triple(alice, namePred, Literal.string('Alice Smith')),
    );
    final mergeOutcome = await client.merge(
      profileTarget,
      Graph([Triple(alice, claimsPred, proposition)]),
      timeout: const Duration(seconds: 3),
    );
    print('POST merge RDF 1.2 graph -> $mergeOutcome');

    // 3. Probe metadata via HEAD without transferring triples:
    final headInfo = await client.head(
      profileTarget,
      timeout: const Duration(seconds: 2),
    );
    print(
      'HEAD minimumProfile -> ${headInfo?.minimumProfile?.label ?? "unindexed"}',
    );

    // 4. Fetch snapshot via GET:
    final fetched = await client.get(
      profileTarget,
      timeout: const Duration(seconds: 3),
    );
    print('GET triple count -> ${fetched?.length}');

    // 5. Mint a new server-named graph via store-root POST (`/gsp` -> 201 + Location):
    final mintedIri = await client.create(
      Graph([Triple(alice, namePred, Literal.string('Minted Snapshot'))]),
      timeout: const Duration(seconds: 3),
    );
    print('POST create minted -> $mintedIri');

    // 6. Delete named graph (`DELETE` -> 204 No Content):
    final deleteOutcome = await client.delete(
      profileTarget,
      timeout: const Duration(seconds: 2),
    );
    print('DELETE named graph -> $deleteOutcome');
  } finally {
    await client.close();
    await store.close();
  }
}
