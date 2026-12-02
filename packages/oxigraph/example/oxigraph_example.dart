import 'dart:async';
import 'dart:convert';

import 'package:oxigraph/oxigraph.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_server.dart';

Future<void> main() async {
  final endpointIri = Iri.parse('https://data.example.org/sparql');
  final store = OxigraphStore.memory(baseIri: endpointIri);
  final handler = SparqlHttpHandler(
    endpointIri: endpointIri,
    queryExecutor: store,
    updateExecutor: store,
    requestTimeout: const Duration(seconds: 10),
  );

  try {
    // 1. Direct typed update & query with store-level baseIri and timeout:
    await store.update('''
      INSERT DATA {
        <#alice> <https://example.org/greeting> "مرحبا"@ar--rtl .
      }
      ''', timeout: const Duration(seconds: 5));

    final results = await store.select(
      'SELECT ?who ?msg WHERE { ?who <https://example.org/greeting> ?msg }',
      timeout: const Duration(seconds: 5),
    );
    for (final row in results.bindings) {
      if (row case {'who': IriTerm(:final iri), 'msg': final Literal msg}) {
        print('${iri.value} -> ${msg.lexicalForm} (${msg.baseDirection})');
      }
    }

    // 2. Dispatch an HTTP SPARQL 1.2 Protocol GET request via SparqlHttpHandler:
    final httpResponse = await handler.handle(
      'GET',
      Uri.parse(
        '/sparql?query=ASK%20WHERE%20%7B%20%3C%23alice%3E%20%3Fp%20%3Fo%20%7D',
      ),
      const <String, String>{'Accept': 'application/sparql-results+json'},
      const Stream<List<int>>.empty(),
    );
    final bodyChunks = await httpResponse.body.toList();
    final bodyJson = utf8.decode(bodyChunks.expand((c) => c).toList());
    print(
      'HTTP ${httpResponse.statusCode} '
      '(${httpResponse.headers["content-type"]}): $bodyJson',
    );
  } finally {
    await store.close();
  }
}
