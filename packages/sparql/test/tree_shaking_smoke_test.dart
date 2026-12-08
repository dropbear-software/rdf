@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

Future<String> _compileToDart2JsO1(String prefix, String mainSource) async {
  final tempDir = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  final mainDart = File('${tempDir.path}/main.dart');
  await mainDart.writeAsString(mainSource);

  final outJsPath = '${tempDir.path}/out.js';
  final packageConfigUri = await Isolate.packageConfig;
  expect(packageConfigUri, isNotNull);

  final result = await Process.run(Platform.resolvedExecutable, <String>[
    'compile',
    'js',
    '-O1',
    '--packages=${packageConfigUri!.toFilePath()}',
    '-o',
    outJsPath,
    mainDart.path,
  ]);

  expect(
    result.exitCode,
    0,
    reason: 'dart compile js failed:\n${result.stdout}\n${result.stderr}',
  );

  return File(outJsPath).readAsString();
}

void main() {
  test('dart compile js -O1 on sparql.dart retains 0.2.0 contracts and encodeSparqlTerm while excluding HTTP transports, clients, InMemoryGraphStore, InMemoryDataset, and RDF codecs', () async {
    final jsOutput = await _compileToDart2JsO1('sparql_contract_treeshake_', '''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/sparql.dart';

Future<int> probe(
  GraphStore store,
  SparqlQueryExecutor queryExec,
  SparqlUpdateExecutor updateExec,
  String targetIri,
) async {
  final target = GspGraphTarget.named(Iri.parse(targetIri));
  final head = await store.head(target);
  final sel = await queryExec.select(
    'SELECT ?s WHERE { ?s ?p \${encodeSparqlTerm(Literal.string("v"))} }',
    dataset: SparqlQueryDataset(defaultGraphIris: [Iri.parse(targetIri)]),
  );
  await updateExec.update(
    'CLEAR DEFAULT',
    dataset: SparqlUpdateDataset(usingGraphIris: [Iri.parse(targetIri)]),
  );
  return (head?.minimumProfile?.index ?? -1) + 1 + sel.length;
}

Future<void> main(List<String> args) async {
  final iri = args.isEmpty ? 'https://example.org/g1' : args.first;
  final target = GspGraphTarget.named(Iri.parse(iri));
  final err = GraphStoreStatusException(
    statusCode: 404,
    method: 'GET',
    target: iri,
  );
  final pErr = SparqlStatusException(
    statusCode: 500,
    method: 'POST',
    target: iri,
  );
  final res = SparqlSelectResults(
    variables: const ['s'],
    bindings: [
      {'s': IriTerm.parse(iri)},
    ],
  );
  final ask = SparqlAskResult(true);
  final encodedTerm = encodeSparqlTerm(Literal.string('hi'));
  if (args.contains('--run')) {
    print('\$probe');
  }
  print('\$target:\$err:\$pErr:\$res:\$ask:\$encodedTerm');
}
''');

    expect(jsOutput, contains('GspNamedGraphTarget'));
    expect(jsOutput, contains('GraphStoreStatusException'));
    expect(jsOutput, contains('SparqlStatusException'));
    expect(jsOutput, contains('SparqlSelectResults'));

    expect(jsOutput, isNot(contains('ClientException')));
    expect(jsOutput, isNot(contains('StreamedResponse')));
    expect(jsOutput, isNot(contains('InMemoryGraphStore')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
    expect(jsOutput, isNot(contains('GspHttpClient')));
    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('SparqlQueryHttpClient')));
    expect(jsOutput, isNot(contains('SparqlUpdateHttpClient')));
    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('TurtleEncoder')));
    expect(jsOutput, isNot(contains('NTriplesDecoder')));
    expect(jsOutput, isNot(contains('NTriplesEncoder')));
  });

  test('dart compile js -O1 on results_json.dart retains SparqlJsonResultsDecoder/Encoder while excluding HTTP transports, clients, and RDF graph codecs', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_results_json_treeshake_',
      '''
import 'package:sparql/results_json.dart';

void main(List<String> args) {
  if (args.contains('--run')) {
    final doc = sparqlJsonResults.decode(args.first);
    print(sparqlJsonResults.encode(doc));
  }
}
''',
    );

    expect(jsOutput, contains('SparqlJsonResultsDecoder'));
    expect(jsOutput, contains('SparqlJsonResultsEncoder'));

    expect(jsOutput, isNot(contains('ClientException')));
    expect(jsOutput, isNot(contains('StreamedResponse')));
    expect(jsOutput, isNot(contains('SparqlQueryHttpClient')));
    expect(jsOutput, isNot(contains('SparqlUpdateHttpClient')));
    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('NTriplesDecoder')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
  });

  test('dart compile js -O1 on SparqlQueryHttpClient with graphCodecs: const [] retains query client and SRJ codec while eliminating Turtle and N-Triples codecs', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_query_select_only_treeshake_',
      '''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_client.dart';

Future<void> main(List<String> args) async {
  if (args.contains('--run')) {
    final client = SparqlQueryHttpClient(
      endpointIri: Iri.parse(args.first),
      graphCodecs: const <RdfGraphMediaCodec>[],
    );
    final sel = await client.select('SELECT ?s WHERE { ?s ?p ?o }');
    final ok = await client.ask('ASK WHERE { ?s ?p ?o }');
    print('\${sel.length}:\$ok');
    await client.close();
  }
}
''',
    );

    expect(jsOutput, contains('SparqlQueryHttpClient'));
    expect(jsOutput, contains('SparqlJsonResultsDecoder'));

    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('TurtleEncoder')));
    expect(jsOutput, isNot(contains('NTriplesDecoder')));
    expect(jsOutput, isNot(contains('NTriplesEncoder')));
    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('InMemoryGraphStore')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
  });

  test('dart compile js -O1 on SparqlUpdateHttpClient-only entry point excludes SparqlJsonResultsDecoder, graph decoders, GspHttpHandler, and InMemoryDataset', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_update_only_treeshake_',
      '''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_client.dart';

Future<void> main(List<String> args) async {
  if (args.contains('--run')) {
    final client = SparqlUpdateHttpClient(
      endpointIri: Iri.parse(args.first),
    );
    await client.update(
      'INSERT DATA { <https://example.org/s> <https://example.org/p> \${encodeSparqlTerm(Literal.string("v"))} }',
    );
    await client.close();
  }
}
''',
    );

    expect(jsOutput, contains('SparqlUpdateHttpClient'));

    expect(jsOutput, isNot(contains('SparqlJsonResultsDecoder')));
    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('NTriplesDecoder')));
    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('InMemoryGraphStore')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
  });

  test('dart compile js -O1 on gsp_client.dart with default codecs retains GspHttpClient and codecs while excluding GspHttpHandler, InMemoryGraphStore, and InMemoryDataset', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_client_default_treeshake_',
      '''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_client.dart';

Future<void> main(List<String> args) async {
  if (args.contains('--run')) {
    final client = GspHttpClient(storeIri: Iri.parse(args.first));
    final g = Graph([
      Triple(
        IriTerm.parse('https://example.org/s'),
        IriTerm.parse('https://example.org/p'),
        Literal.string('v'),
      ),
    ]);
    await client.put(GspGraphTarget.defaultGraph, g);
    final out = await client.get(GspGraphTarget.defaultGraph);
    print(out?.length);
    await client.close();
  }
}
''',
    );

    expect(jsOutput, contains('GspHttpClient'));
    expect(jsOutput, contains('TurtleDecoder'));
    expect(jsOutput, contains('TurtleEncoder'));
    expect(jsOutput, contains('NTriplesDecoder'));
    expect(jsOutput, contains('NTriplesEncoder'));

    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('InMemoryGraphStore')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
  });

  test('dart compile js -O1 on gsp_client.dart with const [RdfGraphMediaCodec.ntriples] tree-shakes TurtleDecoder and TurtleEncoder', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_client_ntriples_treeshake_',
      '''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_client.dart';

Future<void> main(List<String> args) async {
  if (args.contains('--run')) {
    final client = GspHttpClient(
      storeIri: Iri.parse(args.first),
      codecs: const <RdfGraphMediaCodec>[RdfGraphMediaCodec.ntriples],
    );
    final g = Graph([
      Triple(
        IriTerm.parse('https://example.org/s'),
        IriTerm.parse('https://example.org/p'),
        Literal.string('v'),
      ),
    ]);
    await client.put(GspGraphTarget.defaultGraph, g);
    final out = await client.get(GspGraphTarget.defaultGraph);
    print(out?.length);
    await client.close();
  }
}
''',
    );

    expect(jsOutput, contains('GspHttpClient'));
    expect(jsOutput, contains('NTriplesDecoder'));
    expect(jsOutput, contains('NTriplesEncoder'));

    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('TurtleEncoder')));
    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('InMemoryGraphStore')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
  });

  test('dart compile js -O1 on protocol_server.dart with default codecs retains SparqlHttpHandler and encoders while excluding decoders, HTTP clients, and GSP classes', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_protocol_server_default_treeshake_',
      '''
import 'dart:async';

import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_server.dart';

final class _MinimalQueryExec implements SparqlQueryExecutor {
  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async =>
      query.isEmpty ? SparqlAskResult(true) : SparqlGraphResult(Graph());

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => SparqlSelectResults(variables: const <String>[]);

  @override
  Future<bool> ask(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => true;

  @override
  Future<Graph> construct(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => Graph();

  @override
  Future<Graph> describe(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => Graph();

  @override
  Future<void> close() async {}
}

Future<void> main(List<String> args) async {
  if (args.contains('--run')) {
    final handler = SparqlHttpHandler(
      endpointIri: Iri.parse(args.first),
      queryExecutor: _MinimalQueryExec(),
    );
    final res = await handler.handle(
      'GET',
      Uri.parse(args[1]),
      const <String, String>{},
      const Stream<List<int>>.empty(),
    );
    print(res.statusCode);
  }
}
''',
    );

    expect(jsOutput, contains('SparqlHttpHandler'));
    expect(jsOutput, contains('SparqlJsonResultsEncoder'));
    expect(jsOutput, contains('TurtleEncoder'));
    expect(jsOutput, contains('NTriplesEncoder'));

    expect(jsOutput, isNot(contains('SparqlJsonResultsDecoder')));
    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('NTriplesDecoder')));
    expect(jsOutput, isNot(contains('SparqlQueryHttpClient')));
    expect(jsOutput, isNot(contains('SparqlUpdateHttpClient')));
    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('InMemoryGraphStore')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
    expect(jsOutput, isNot(contains('buildSparqlServiceDescription')));
    expect(jsOutput, isNot(contains('SPARQL11Query')));
    expect(jsOutput, isNot(contains('EntailmentProfile')));
    expect(jsOutput, isNot(contains('http://www.w3.org/ns/formats/')));
  });

  test('dart compile js -O1 on protocol_server.dart with graphCodecs: const [] also eliminates TurtleEncoder and NTriplesEncoder', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_protocol_server_no_graphs_treeshake_',
      '''
import 'dart:async';

import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_server.dart';

final class _AskOnlyExec implements SparqlQueryExecutor {
  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async =>
      query.isEmpty ? SparqlAskResult(true) : SparqlGraphResult(Graph());

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => SparqlSelectResults(variables: const <String>[]);

  @override
  Future<bool> ask(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => true;

  @override
  Future<Graph> construct(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => Graph();

  @override
  Future<Graph> describe(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => Graph();

  @override
  Future<void> close() async {}
}

Future<void> main(List<String> args) async {
  if (args.contains('--run')) {
    final handler = SparqlHttpHandler(
      endpointIri: Iri.parse(args.first),
      queryExecutor: _AskOnlyExec(),
      graphCodecs: const <RdfGraphMediaCodec>[],
    );
    final res = await handler.handle(
      'GET',
      Uri.parse(args[1]),
      const <String, String>{},
      const Stream<List<int>>.empty(),
    );
    print(res.statusCode);
  }
}
''',
    );

    expect(jsOutput, contains('SparqlHttpHandler'));
    expect(jsOutput, contains('SparqlJsonResultsEncoder'));

    expect(jsOutput, isNot(contains('TurtleEncoder')));
    expect(jsOutput, isNot(contains('NTriplesEncoder')));
    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('NTriplesDecoder')));
    expect(jsOutput, isNot(contains('SparqlJsonResultsDecoder')));
    expect(jsOutput, isNot(contains('SparqlQueryHttpClient')));
    expect(jsOutput, isNot(contains('SparqlUpdateHttpClient')));
    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('buildSparqlServiceDescription')));
    expect(jsOutput, isNot(contains('SPARQL11Query')));
    expect(jsOutput, isNot(contains('EntailmentProfile')));
    expect(jsOutput, isNot(contains('http://www.w3.org/ns/formats/')));
  });

  test('dart compile js -O1 on service_description.dart retains vocabularies and builder while excluding package:http, HTTP clients/handlers, SRJ, and RDF codecs', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_service_description_treeshake_',
      '''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/service_description.dart';

void main(List<String> args) {
  final iri = args.isEmpty ? 'https://example.org/sparql' : args.first;
  final desc = buildSparqlServiceDescription(
    endpointIri: Iri.parse(iri),
    supportedLanguages: <IriTerm>[Sd.sparqlQuery, Sd.sparqlUpdate],
    supportedVersions: <IriTerm>[SparqlVersions.version12],
    resultFormats: <IriTerm>[W3cFormats.sparqlResultsJson, W3cFormats.turtle],
    defaultEntailmentRegime: W3cEntailmentRegimes.simple,
    defaultSupportedEntailmentProfiles: <IriTerm>[Owl2Profiles.el],
  );
  print('\$buildSparqlServiceDescription:\${desc.length}');
}
''',
    );

    expect(jsOutput, contains('buildSparqlServiceDescription'));
    expect(
      jsOutput,
      contains('http://www.w3.org/ns/sparql-service-description#'),
    );
    expect(jsOutput, contains('SPARQLQuery'));

    expect(jsOutput, isNot(contains('ClientException')));
    expect(jsOutput, isNot(contains('StreamedResponse')));
    expect(jsOutput, isNot(contains('MediaType')));
    expect(jsOutput, isNot(contains('CaseInsensitiveMap')));
    expect(jsOutput, isNot(contains('SparqlHttpHandler')));
    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('SparqlQueryHttpClient')));
    expect(jsOutput, isNot(contains('SparqlJsonResultsEncoder')));
    expect(jsOutput, isNot(contains('SparqlJsonResultsDecoder')));
    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('TurtleEncoder')));
    expect(jsOutput, isNot(contains('NTriplesDecoder')));
    expect(jsOutput, isNot(contains('NTriplesEncoder')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
  });

  test('dart compile js -O1 on gsp_server.dart retains GspHttpHandler and SparqlServerDiagnostic while excluding SparqlHttpHandler, SRJ codecs, HTTP clients, and Service Description', () async {
    final jsOutput = await _compileToDart2JsO1(
      'sparql_gsp_server_treeshake_',
      '''
import 'dart:async';

import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_server.dart';

Future<void> main(List<String> args) async {
  if (args.contains('--run')) {
    final storeIri = Iri.parse(args.first);
    final store = InMemoryGraphStore(baseIri: storeIri);
    final handler = GspHttpHandler(
      store: store,
      storeIri: storeIri,
      onDiagnostic: (SparqlServerDiagnostic d) {
        print('\${d.stage.name}:\${d.elapsed.inMicroseconds}');
      },
    );
    final res = await handler.handle(
      'GET',
      Uri.parse('\${args.first}?default'),
      const <String, String>{},
      const Stream<List<int>>.empty(),
    );
    print(res.statusCode);
    await store.close();
  }
}
''',
    );

    expect(jsOutput, contains('GspHttpHandler'));

    expect(jsOutput, isNot(contains('SparqlHttpHandler')));
    expect(jsOutput, isNot(contains('SparqlJsonResultsEncoder')));
    expect(jsOutput, isNot(contains('SparqlJsonResultsDecoder')));
    expect(jsOutput, isNot(contains('SparqlQueryHttpClient')));
    expect(jsOutput, isNot(contains('buildSparqlServiceDescription')));
  });
}
