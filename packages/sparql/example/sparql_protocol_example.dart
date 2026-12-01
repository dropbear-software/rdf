import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_client.dart';

/// Self-contained W3C SPARQL 1.2 Protocol and Query Results JSON (`.srj`)
/// example demonstrating [encodeSparqlTerm], [SparqlUpdateHttpClient],
/// [SparqlQueryHttpClient] (`select`, `ask`, `construct`), slot-indexed
/// [SparqlSolution] map pattern matching, and [sparqlJsonResults] over an
/// offline mock transport.
Future<void> main() async {
  final alice = IriTerm.parse('https://example.org/people/alice');
  final namePred = IriTerm.parse('http://xmlns.com/foaf/0.1/name');
  final greeting = Literal.langString('مرحبا', 'ar', BaseDirection.rtl);
  final quotedClaim = TripleTerm(
    Triple(alice, namePred, Literal.string('Alice')),
  );

  // Encode a SPARQL 1.2 SELECT results document (directional literal + quoted
  // TripleTerm) into W3C `.srj` wire JSON:
  final sampleResults = SparqlSelectResults(
    variables: const <String>['person', 'greeting', 'claim'],
    bindings: <Map<String, RdfTerm>>[
      <String, RdfTerm>{
        'person': alice,
        'greeting': greeting,
        'claim': quotedClaim,
      },
    ],
  );
  final wireSrj = sparqlJsonResults.encode(sampleResults);

  // Socket-free in-memory SPARQL 1.2 Protocol mock transport:
  final transport = MockClient.streaming((request, bodyStream) async {
    await bodyStream.drain<void>();
    if (request.url.path.endsWith('/update')) {
      return http.StreamedResponse(
        Stream<List<int>>.value(utf8.encode('Update succeeded\n')),
        200,
      );
    }
    if (request.url.query.contains('CONSTRUCT')) {
      return http.StreamedResponse(
        Stream<List<int>>.value(
          utf8.encode(
            '<people/alice> <http://xmlns.com/foaf/0.1/name> "Alice" .',
          ),
        ),
        200,
        headers: const <String, String>{
          'content-type': 'text/turtle; charset=utf-8',
        },
      );
    }
    if (request.url.query.contains('ASK')) {
      return http.StreamedResponse(
        Stream<List<int>>.value(
          utf8.encode(sparqlJsonResults.encode(SparqlAskResult(true))),
        ),
        200,
        headers: const <String, String>{
          'content-type': 'application/sparql-results+json',
        },
      );
    }
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(wireSrj)),
      200,
      headers: const <String, String>{
        'content-type': 'application/sparql-results+json',
      },
    );
  });

  final queryClient = SparqlQueryHttpClient(
    endpointIri: Iri.parse('https://rdf.example.org/sparql?namespace=demo'),
    httpClient: transport,
    requestTimeout: const Duration(seconds: 10),
  );
  final updateClient = SparqlUpdateHttpClient(
    endpointIri: Iri.parse('https://rdf.example.org/update?namespace=demo'),
    httpClient: transport,
    requestTimeout: const Duration(seconds: 10),
  );

  try {
    // 1. Safe ground-term interpolation (`ECHAR`-strict; rejects BlankNodes):
    final encodedGreeting = encodeSparqlTerm(greeting);
    await updateClient.update(
      'INSERT DATA { ${encodeSparqlTerm(alice)} <https://example.org/greet> $encodedGreeting }',
      dataset: SparqlUpdateDataset(
        usingGraphIris: <Iri>[
          Iri.parse('https://rdf.example.org/graphs/g1#v2'),
        ],
      ),
    );
    print('UPDATE completed cleanly');

    // 2. Execute SELECT and destructure slot-indexed SparqlSolution rows:
    final selectRes = await queryClient.select(
      'SELECT ?person ?greeting ?claim WHERE { ?person ?p $encodedGreeting }',
    );
    for (final row in selectRes.bindings) {
      if (row case {
        'person': IriTerm(:final iri),
        'greeting': Literal(:final lexicalForm, :final baseDirection),
        'claim': TripleTerm(:final triple),
      }) {
        print(
          'SELECT row -> ${iri.value}, "$lexicalForm" (${baseDirection?.value}), '
          'claim object=${triple.object}',
        );
      }
    }

    // 3. Execute boolean ASK query:
    final exists = await queryClient.ask(
      'ASK WHERE { ?s ?p $encodedGreeting }',
    );
    print('ASK result -> $exists');

    // 4. Execute CONSTRUCT query (resolving relative IRIs against endpointBaseIri):
    final graph = await queryClient.construct('CONSTRUCT WHERE { ?s ?p ?o }');
    print('CONSTRUCT graph triples -> ${graph.length}');
  } finally {
    await queryClient.close();
    await updateClient.close();
    transport.close();
  }
}
