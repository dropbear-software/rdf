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
  test('dart compile js -O1 on sparql.dart retains contracts while excluding InMemoryGraphStore, InMemoryDataset, HTTP client/server, and RDF codecs', () async {
    final jsOutput = await _compileToDart2JsO1('sparql_contract_treeshake_', '''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/sparql.dart';

Future<int> probe(GraphStore store, String targetIri) async {
  final target = GspGraphTarget.named(Iri.parse(targetIri));
  final head = await store.head(target);
  return head == null ? 0 : head.minimumProfile.index + 1;
}

void main(List<String> args) {
  final iri = args.isEmpty ? 'https://example.org/g1' : args.first;
  final target = GspGraphTarget.named(Iri.parse(iri));
  final err = GraphStoreStatusException(
    statusCode: 404,
    method: 'GET',
    target: iri,
  );
  print('\$target:\$err:\$probe');
}
''');

    expect(jsOutput, contains('GspNamedGraphTarget'));
    expect(jsOutput, contains('GraphStoreStatusException'));

    expect(jsOutput, isNot(contains('InMemoryGraphStore')));
    expect(jsOutput, isNot(contains('InMemoryDataset')));
    expect(jsOutput, isNot(contains('GspHttpClient')));
    expect(jsOutput, isNot(contains('GspHttpHandler')));
    expect(jsOutput, isNot(contains('TurtleDecoder')));
    expect(jsOutput, isNot(contains('TurtleEncoder')));
    expect(jsOutput, isNot(contains('NTriplesDecoder')));
    expect(jsOutput, isNot(contains('NTriplesEncoder')));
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
}
