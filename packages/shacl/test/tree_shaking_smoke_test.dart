@TestOn('vm')
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

Future<String> _compileToJs(String mainSource, String prefix) async {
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
  test(
    'dart compile js -O1 on ShapesGraph.compileCore with runtime non-const '
    'quotas and onWarning tree-shakes package:crypto, SparqlExpr, '
    'FullExpressionKernel, _PikeVmExecutor, RdfReasoner, and RDF text codecs',
    () async {
      final jsOutput = await _compileToJs('''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:shacl/shacl.dart';

void main(List<String> args) {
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

  final dynamicMaxSteps = args.isEmpty ? 500000 : int.parse(args.first);
  final warnings = <ShaclWarning>[];
  final compiled = ShapesGraph.compileCore(
    shapesGraph,
    quotas: ShaclQuotas(maxEvaluationSteps: dynamicMaxSteps),
    onWarning: warnings.add,
  );
  final report = compiled.validate(dataGraph);
  final vals = compiled.propertyValues(dataGraph, exAlice, exAge);
  print('\${report.conforms}:\${vals.length}:\${warnings.length}');
}
''', 'shacl_compile_core_treeshake_');

      // Positive control: compiled Core validator is present.
      expect(jsOutput, contains('ShapesGraph'));

      // Verify zero retention of package:crypto, Node Expressions / SPARQL
      // evaluators, PikeVM replacer, reasoner, codecs, HTTP, and non-SPARQL
      // XSD comparators.
      for (final forbidden in <String>[
        'Md5',
        'Sha1',
        'Sha256',
        'Sha384',
        'Sha512',
        'Hmac',
        'SparqlExpr',
        'FullExpressionKernel',
        '_PikeVmExecutor',
        'RdfReasoner',
        'TurtleDecoder',
        'TurtleEncoder',
        'NTriplesDecoder',
        'ClientException',
        'compareXsdGregorianPartialTimeline',
        'compareXsdDurationFourBaselines',
      ]) {
        expect(
          jsOutput,
          isNot(contains(forbidden)),
          reason: 'Expected "$forbidden" to be tree-shaken in compileCore JS.',
        );
      }
    },
  );

  test(
    'dart compile js -O1 on ShapesGraph.compile retains FullExpressionKernel '
    'and Sha256 while tree-shaking Hmac, Sha224, RdfReasoner, RDF text codecs, '
    'HTTP clients, and non-SPARQL Gregorian/mixed-duration comparators',
    () async {
      final jsOutput = await _compileToJs('''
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
''', 'shacl_full_treeshake_');

      // Positive controls: full expression kernel and SHA-256 are retained.
      expect(jsOutput, contains('ShapesGraph'));
      expect(jsOutput, contains('FullExpressionKernel'));
      expect(jsOutput, contains('Sha256'));

      // Negative assertions: unused crypto primitives, reasoner, text codecs,
      // HTTP clients, and non-SPARQL XSD comparators remain tree-shaken.
      for (final forbidden in <String>[
        'Hmac',
        'Sha224',
        'RdfReasoner',
        'TurtleDecoder',
        'TurtleEncoder',
        'NTriplesDecoder',
        'ClientException',
        'compareXsdGregorianPartialTimeline',
        'compareXsdDurationFourBaselines',
      ]) {
        expect(
          jsOutput,
          isNot(contains(forbidden)),
          reason: 'Expected "$forbidden" to be tree-shaken in default JS.',
        );
      }
    },
  );

  test(
    'dart compile js -O1 positive control on package:shacl/entailment.dart '
    'retains RdfReasoner while excluding RDF text codecs and HTTP clients',
    () async {
      final jsOutput = await _compileToJs('''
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
''', 'shacl_entailment_treeshake_');

      // Positive control: RdfReasoner is retained when entailment.dart is used.
      expect(jsOutput, contains('RdfReasoner'));

      // Negative assertions: text codecs and HTTP clients remain absent.
      expect(jsOutput, isNot(contains('TurtleDecoder')));
      expect(jsOutput, isNot(contains('NTriplesDecoder')));
      expect(jsOutput, isNot(contains('ClientException')));
    },
  );
}
