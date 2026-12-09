import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:oxigraph/oxigraph.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_server.dart';
import 'package:sparql/protocol_server.dart';

Future<void> main() async {
  final sparqlIri = Iri.parse('https://data.example.org/sparql');
  final gspIri = Iri.parse('https://data.example.org/store');
  final tempDir = await Directory.systemTemp.createTemp('oxigraph_example_');

  try {
    // 1. Stage an RDF 1.2 N-Quads dataset file with a triple term and
    //    directional language-tagged literal:
    final seedPath = '${tempDir.path}/seed.nq';
    await File(seedPath).writeAsString(
      '<https://data.example.org/alice> <https://example.org/greeting> "مرحبا"@ar--rtl .\n'
      '<https://data.example.org/r1> <http://www.w3.org/1999/02/22-rdf-syntax-ns#reifies> '
      '<<( <https://data.example.org/alice> <https://example.org/knows> <https://data.example.org/bob> )>> '
      '<https://data.example.org/graphs/social> .\n',
    );

    final store = OxigraphStore.isRocksDbSupported
        ? await OxigraphStore.open(
            '${tempDir.path}/db',
            baseIri: sparqlIri,
            timeout: const Duration(seconds: 10),
          )
        : OxigraphStore.memory(baseIri: sparqlIri);

    // 2. One shared OxigraphStore backs both /sparql and /store:
    final sparqlHandler = SparqlHttpHandler(
      endpointIri: sparqlIri,
      queryExecutor: store,
      updateExecutor: store,
      requestTimeout: const Duration(seconds: 10),
    );
    final gspHandler = GspHttpHandler(
      storeIri: gspIri,
      store: store,
      requestTimeout: const Duration(seconds: 10),
    );

    try {
      // 3. Bulk-load on persistent RocksDB (or transactional loadFile in pure-Rust mode):
      if (store.isPersistent) {
        await store.bulkLoadFile(
          seedPath,
          renameBlankNodes: false,
          timeout: const Duration(seconds: 10),
        );
      } else {
        await store.loadFile(seedPath, timeout: const Duration(seconds: 10));
      }

      // 4. Mint a new named graph via POST /store (GspHttpHandler):
      final createResp = await gspHandler.handle(
        'POST',
        Uri.parse('https://data.example.org/store'),
        const <String, String>{'content-type': 'text/turtle'},
        Stream<List<int>>.value(
          utf8.encode(
            '@prefix ex: <https://example.org/> .\n'
            '<#note> ex:title "Created over GSP" .\n',
          ),
        ),
      );
      await createResp.body.drain<void>();
      final mintedLocation = createResp.headers['location']!;
      print('GSP POST /store -> ${createResp.statusCode} ($mintedLocation)');

      // 5. Query across the shared dataset via GET /sparql (SparqlHttpHandler):
      final queryParam = Uri.encodeComponent(
        'SELECT (COUNT(*) AS ?quads) WHERE { '
        '{ ?s ?p ?o } UNION { GRAPH ?g { ?s ?p ?o } } '
        '}',
      );
      final sparqlResp = await sparqlHandler.handle(
        'GET',
        Uri.parse('https://data.example.org/sparql?query=$queryParam'),
        const <String, String>{'accept': 'application/sparql-results+json'},
        const Stream<List<int>>.empty(),
      );
      final sparqlChunks = await sparqlResp.body.toList();
      final sparqlJson = utf8.decode(sparqlChunks.expand((c) => c).toList());
      print('SPARQL GET /sparql -> ${sparqlResp.statusCode}: $sparqlJson');

      // 6. Create a live RocksDB backup, open it read-only, and export N-Quads:
      if (store.isPersistent) {
        final backupPath = '${tempDir.path}/backup_snapshot';
        await store.backup(backupPath, timeout: const Duration(seconds: 10));
        final roSnapshot = await OxigraphStore.openReadOnly(
          backupPath,
          timeout: const Duration(seconds: 10),
        );
        try {
          final exported = await roSnapshot.dumpBytes(
            format: RdfDatasetFormat.nquads,
            timeout: const Duration(seconds: 10),
          );
          print(
            'Read-only snapshot exported ${exported.length} N-Quads bytes.',
          );
        } finally {
          await roSnapshot.close();
        }
      }
    } finally {
      await store.close();
    }
  } finally {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  }
}
