@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

void main() {
  test('dart compile js -O1 tree-shakes isomorphism solver and unreferenced XsdDatatypes codecs', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'rdf_dart_treeshake_',
    );
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final mainDart = File('${tempDir.path}/main.dart');
    await mainDart.writeAsString('''
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final s = IriTerm.parse('https://example.org/book/1');
  final b = BlankNode('author');
  final title = Literal.string('RDF 1.2');
  final pages = Literal.integer(320);
  final dt = Xsd.dateTime;
  final g = Graph([
    Triple(s, Rdf.type, Rdfs.resource),
    Triple(s, dt, pages),
    Triple(b, Rdf.value, title),
  ]);
  print('\${g.length}:\${g.minimumProfile.label}:\${g.isGround}');
}
''');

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

    final jsOutput = await File(outJsPath).readAsString();

    // Positive control: unminified `-O1` output retains `InMemoryGraph`.
    expect(jsOutput, contains('InMemoryGraph'));

    // Negative assertions: standalone `isomorphism.dart` and unreferenced XSD
    // float/calendar codecs are completely tree-shaken!
    expect(jsOutput, isNot(contains('IsomorphismComplexityException')));
    expect(jsOutput, isNot(contains('XsdFloatDatatype')));
    expect(jsOutput, isNot(contains('FloatScanResult')));
    expect(jsOutput, isNot(contains('XsdDateTime')));
  });
}
