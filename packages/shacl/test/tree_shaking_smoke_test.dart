@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

void main() {
  test(
    'dart compile js -O1 on package:shacl/shacl.dart tree-shakes RdfReasoner, '
    'RDF text codecs, HTTP clients, and non-SPARQL Gregorian/mixed-duration '
    'comparators',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'shacl_core_treeshake_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final mainDart = File('${tempDir.path}/main.dart');
      await mainDart.writeAsString('''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:shacl/shacl.dart';

void main() {
  final exPerson = IriTerm.parse('https://example.org/Person');
  final exAge = IriTerm.parse('https://example.org/age');
  final exAlice = IriTerm.parse('https://example.org/alice');
  final propShape = BlankNode('ageProp');

  final shapesGraph = InMemoryGraph(<Triple>[
    Triple(exPerson, Rdf.type, Shacl.classShapeClass),
    Triple(exPerson, Shacl.property, propShape),
    Triple(propShape, Shacl.path, exAge),
    Triple(propShape, Shacl.datatype, Xsd.integer),
    Triple(propShape, Shacl.minInclusive, Literal.integer(0)),
  ]);

  final dataGraph = InMemoryGraph(<Triple>[
    Triple(exAlice, Rdf.type, exPerson),
    Triple(exAlice, exAge, Literal.integer(30)),
  ]);

  final compiled = ShapesGraph.compile(shapesGraph);
  final report = compiled.validate(dataGraph);
  print('\${report.conforms}:\${report.toGraph().length}');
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

      // Positive control: compiled core validator is present.
      expect(jsOutput, contains('ShapesGraph'));

      // Verify unused reasoner, text codecs, HTTP clients, and non-SPARQL XSD
      // comparators are tree-shaken.
      expect(jsOutput, isNot(contains('RdfReasoner')));
      expect(jsOutput, isNot(contains('TurtleDecoder')));
      expect(jsOutput, isNot(contains('TurtleEncoder')));
      expect(jsOutput, isNot(contains('NTriplesDecoder')));
      expect(jsOutput, isNot(contains('ClientException')));
      expect(jsOutput, isNot(contains('compareXsdGregorianPartialTimeline')));
      expect(jsOutput, isNot(contains('compareXsdDurationFourBaselines')));
    },
  );

  test(
    'dart compile js -O1 positive control on package:shacl/entailment.dart '
    'retains RdfReasoner while excluding RDF text codecs and HTTP clients',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'shacl_entailment_treeshake_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final mainDart = File('${tempDir.path}/main.dart');
      await mainDart.writeAsString('''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:shacl/entailment.dart';
import 'package:shacl/shacl.dart';

void main() {
  final exRoot = IriTerm.parse('https://example.org/shapes');
  final exPerson = IriTerm.parse('https://example.org/Person');
  final exWorksAt = IriTerm.parse('https://example.org/worksAt');
  final exAlice = IriTerm.parse('https://example.org/alice');
  final exAcme = IriTerm.parse('https://example.org/Acme');

  final shapesGraph = InMemoryGraph(<Triple>[
    Triple(exRoot, Shacl.entailment, ShaclEntailmentRegimes.rdfs),
    Triple(exPerson, Rdf.type, Shacl.classShapeClass),
  ]);

  final dataGraph = InMemoryGraph(<Triple>[
    Triple(exWorksAt, Rdfs.domain, exPerson),
    Triple(exAlice, exWorksAt, exAcme),
  ]);

  final compiled = ShapesGraph.compile(shapesGraph);
  final report = compiled.validate(
    dataGraph,
    options: const ValidationOptions(
      entailmentStrategy: RdfEntailmentStrategy.standard(),
    ),
  );
  print(report.conforms);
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

      // Positive control: RdfReasoner is retained when entailment.dart is used.
      expect(jsOutput, contains('RdfReasoner'));

      // Negative assertions: text codecs and HTTP clients remain absent.
      expect(jsOutput, isNot(contains('TurtleDecoder')));
      expect(jsOutput, isNot(contains('NTriplesDecoder')));
      expect(jsOutput, isNot(contains('ClientException')));
    },
  );
}
