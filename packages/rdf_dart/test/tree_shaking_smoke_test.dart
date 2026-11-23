@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

void main() {
  test('dart compile js -O1 tree-shakes isomorphism solver, codecs, and unreferenced XsdDatatypes codecs', () async {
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

    // Negative assertions: standalone `isomorphism.dart`, `reasoner.dart`,
    // codecs, and unreferenced XSD float/calendar codecs are completely
    // tree-shaken!
    expect(jsOutput, isNot(contains('NTriplesCodec')));
    expect(jsOutput, isNot(contains('NQuadsCodec')));
    expect(jsOutput, isNot(contains('TurtleCodec')));
    expect(jsOutput, isNot(contains('TrigCodec')));
    expect(jsOutput, isNot(contains('IsomorphismComplexityException')));
    expect(jsOutput, isNot(contains('RdfReasoner')));
    expect(jsOutput, isNot(contains('ReasonerComplexityException')));
    expect(jsOutput, isNot(contains('RdfCanonicalizer')));
    expect(jsOutput, isNot(contains('CanonicalizationComplexityException')));
    expect(jsOutput, isNot(contains('Sha256')));
    expect(jsOutput, isNot(contains('Sha512')));
    expect(jsOutput, isNot(contains('XsdFloatDatatype')));
    expect(jsOutput, isNot(contains('FloatScanResult')));
    expect(jsOutput, isNot(contains('XsdDateTime')));
  });

  test('dart compile js -O1 on ntriples.dart retains NTriplesCodec while tree-shaking Dataset and NQuadsCodec', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'rdf_dart_nt_treeshake_',
    );
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final mainDart = File('${tempDir.path}/main.dart');
    await mainDart.writeAsString('''
import 'package:rdf_dart/ntriples.dart';
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final keepLabels = DateTime.now().millisecondsSinceEpoch >= 0;
  final codec = NTriplesCodec(
    encoder: NTriplesEncoder(preserveBlankNodeLabels: keepLabels),
  );
  final g = codec.decode('<https://example.org/s> <https://example.org/p> "hi" .\\n');
  print(codec.encode(g));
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

    // Positive control: runtime-instantiated `NTriplesCodec` is retained.
    expect(jsOutput, contains('NTriplesCodec'));

    // Negative assertions: `Dataset`, `NQuadsCodec`, `TurtleCodec`,
    // `TrigCodec`, `isomorphism.dart`, and `XsdDatatypes` float codecs are
    // completely absent!
    expect(jsOutput, isNot(contains('InMemoryDataset')));
    expect(jsOutput, isNot(contains('UnmodifiableDatasetView')));
    expect(jsOutput, isNot(contains('NQuadsCodec')));
    expect(jsOutput, isNot(contains('TurtleCodec')));
    expect(jsOutput, isNot(contains('TrigCodec')));
    expect(jsOutput, isNot(contains('IsomorphismComplexityException')));
    expect(jsOutput, isNot(contains('RdfReasoner')));
    expect(jsOutput, isNot(contains('ReasonerComplexityException')));
    expect(jsOutput, isNot(contains('RdfCanonicalizer')));
    expect(jsOutput, isNot(contains('CanonicalizationComplexityException')));
    expect(jsOutput, isNot(contains('Sha256')));
    expect(jsOutput, isNot(contains('Sha512')));
    expect(jsOutput, isNot(contains('XsdFloatDatatype')));
  });

  test('dart compile js -O1 on turtle.dart retains TurtleCodec while tree-shaking Dataset, TrigCodec, NTriplesCodec, NQuadsCodec, isomorphism, and XsdFloatDatatype', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'rdf_dart_ttl_treeshake_',
    );
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final mainDart = File('${tempDir.path}/main.dart');
    await mainDart.writeAsString('''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';

void main() {
  final keepLabels = DateTime.now().millisecondsSinceEpoch >= 0;
  final codec = TurtleCodec(
    encoder: TurtleEncoder(preserveBlankNodeLabels: keepLabels),
  );
  final g = codec.decode(
    '@prefix : <https://example.org/> . :s :p 42, 3.14, 1e5, true .\\n',
  );
  print(codec.encode(g));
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

    // Positive control: runtime-instantiated `TurtleCodec` is retained.
    expect(jsOutput, contains('TurtleCodec'));

    // Negative assertions: `Dataset`, `TrigCodec`, `NTriplesCodec`,
    // `NQuadsCodec`, `isomorphism.dart`, and `XsdDatatypes` float codecs are
    // completely absent!
    expect(jsOutput, isNot(contains('InMemoryDataset')));
    expect(jsOutput, isNot(contains('UnmodifiableDatasetView')));
    expect(jsOutput, isNot(contains('TrigCodec')));
    expect(jsOutput, isNot(contains('NTriplesCodec')));
    expect(jsOutput, isNot(contains('NQuadsCodec')));
    expect(jsOutput, isNot(contains('IsomorphismComplexityException')));
    expect(jsOutput, isNot(contains('RdfReasoner')));
    expect(jsOutput, isNot(contains('ReasonerComplexityException')));
    expect(jsOutput, isNot(contains('RdfCanonicalizer')));
    expect(jsOutput, isNot(contains('CanonicalizationComplexityException')));
    expect(jsOutput, isNot(contains('Sha256')));
    expect(jsOutput, isNot(contains('Sha512')));
    expect(jsOutput, isNot(contains('XsdFloatDatatype')));
  });

  test('dart compile js -O1 on reasoner.dart with RdfReasoner.rdfs() retains RdfReasoner while tree-shaking Dataset, codecs, isomorphism, and XsdFloatDatatype', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'rdf_dart_reasoner_treeshake_',
    );
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final mainDart = File('${tempDir.path}/main.dart');
    await mainDart.writeAsString('''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart';

void main() {
  final emitAxioms = DateTime.now().millisecondsSinceEpoch < 0;
  final reasoner = RdfReasoner.rdfs(emitAxiomaticTriples: emitAxioms);
  final a = IriTerm.parse('https://example.org/a');
  final b = IriTerm.parse('https://example.org/b');
  final g = Graph([
    Triple(a, Rdfs.subClassOf, b),
    Triple(a, Rdf.type, a),
  ]);
  final delta = reasoner.materialize(g);
  print('\${reasoner.isConsistent(g)}:\${delta.length}');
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

    // Positive control: `RdfReasoner` is retained.
    expect(jsOutput, contains('RdfReasoner'));

    // Negative assertions: `Dataset`, codecs, `isomorphism.dart`, and
    // unreferenced `XsdDatatypes` float codecs are completely absent!
    expect(jsOutput, isNot(contains('InMemoryDataset')));
    expect(jsOutput, isNot(contains('TurtleCodec')));
    expect(jsOutput, isNot(contains('NTriplesCodec')));
    expect(jsOutput, isNot(contains('IsomorphismComplexityException')));
    expect(jsOutput, isNot(contains('RdfCanonicalizer')));
    expect(jsOutput, isNot(contains('CanonicalizationComplexityException')));
    expect(jsOutput, isNot(contains('Sha256')));
    expect(jsOutput, isNot(contains('Sha512')));
    expect(jsOutput, isNot(contains('XsdFloatDatatype')));
    expect(jsOutput, isNot(contains('FloatScanResult')));
    expect(jsOutput, isNot(contains('_JsonRdfDatatype')));
    expect(jsOutput, isNot(contains('JsonValueKey')));
  });

  test('dart compile js -O1 on reasoner.dart with RdfReasoner.rdf(datatypes: [RdfDatatype.json]) retains JSON + XsdFloatDatatype while tree-shaking unrelated XSD codecs', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'rdf_dart_json_reasoner_treeshake_',
    );
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final mainDart = File('${tempDir.path}/main.dart');
    await mainDart.writeAsString('''
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart';

void main(List<String> args) {
  final raw1 = args.contains('--alt') ? '[1]' : '{"a": 1}';
  final raw2 = args.contains('--alt') ? '[1.0]' : '{"a": 1.0}';
  final s = IriTerm.parse('https://example.org/s');
  final p = IriTerm.parse('https://example.org/p');
  final g1 = Graph([Triple(s, p, Literal.typed(raw1, Rdf.json))]);
  final g2 = Graph([Triple(s, p, Literal.typed(raw2, Rdf.json))]);
  final reasoner = RdfReasoner.rdf(datatypes: [RdfDatatype.json]);
  print('\${reasoner.isConsistent(g1)}:\${reasoner.entails(g1, g2)}');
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

    // Positive retention controls:
    expect(jsOutput, contains('RdfReasoner'));
    expect(jsOutput, contains('_JsonRdfDatatype'));
    expect(jsOutput, contains('JsonValueKey'));
    expect(jsOutput, contains('XsdFloatDatatype'));

    // Unreferenced XSD codec families and unrelated barrels remain absent:
    expect(jsOutput, isNot(contains('InMemoryDataset')));
    expect(jsOutput, isNot(contains('TurtleCodec')));
    expect(jsOutput, isNot(contains('NTriplesCodec')));
    expect(jsOutput, isNot(contains('IsomorphismComplexityException')));
    expect(jsOutput, isNot(contains('RdfCanonicalizer')));
    expect(jsOutput, isNot(contains('CanonicalizationComplexityException')));
    expect(jsOutput, isNot(contains('Sha256')));
    expect(jsOutput, isNot(contains('Sha512')));
    expect(jsOutput, isNot(contains('XsdDateTimeDatatype')));
    expect(jsOutput, isNot(contains('XsdDecimalDatatype')));
    expect(jsOutput, isNot(contains('XsdBigIntDatatype')));
    expect(jsOutput, isNot(contains('XsdIntDatatype')));
    expect(jsOutput, isNot(contains('XsdDurationDatatype')));
    expect(jsOutput, isNot(contains('XsdBooleanDatatype')));
    expect(jsOutput, isNot(contains('XsdHexBinaryDatatype')));
    expect(jsOutput, isNot(contains('XsdBase64BinaryDatatype')));
  });

  test('dart compile js -O1 on canonicalization.dart with default SHA-256 tree-shakes Sha384/Sha512, codecs, isomorphism, and reasoner', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'rdf_dart_canon_sha256_treeshake_',
    );
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final mainDart = File('${tempDir.path}/main.dart');
    await mainDart.writeAsString('''
import 'package:rdf_dart/canonicalization.dart';
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final steps = DateTime.now().millisecondsSinceEpoch >= 0 ? 100000 : 50000;
  final canonicalizer = RdfCanonicalizer(maxWorkSteps: steps);
  final p = IriTerm.parse('https://example.org/p');
  final a = BlankNode('a');
  final b = BlankNode('b');
  final d = Dataset([
    Quad.fromTerms(a, p, b),
    Quad.fromTerms(b, p, a),
  ]);
  print(canonicalizer.convert(d));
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

    // Positive controls: `RdfCanonicalizer` and `Sha256` are retained.
    expect(jsOutput, contains('RdfCanonicalizer'));
    expect(jsOutput, contains('Sha256'));

    // Negative assertions: 64-bit `Sha384`/`Sha512` and unrelated barrels are
    // completely tree-shaken!
    expect(jsOutput, isNot(contains('Sha384')));
    expect(jsOutput, isNot(contains('Sha512')));
    expect(jsOutput, isNot(contains('NTriplesCodec')));
    expect(jsOutput, isNot(contains('NQuadsCodec')));
    expect(jsOutput, isNot(contains('TurtleCodec')));
    expect(jsOutput, isNot(contains('TrigCodec')));
    expect(jsOutput, isNot(contains('IsomorphismComplexityException')));
    expect(jsOutput, isNot(contains('RdfReasoner')));
  });

  test('dart compile js -O1 on canonicalization.dart with RdfHashAlgorithm.custom tree-shakes package:crypto completely', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'rdf_dart_canon_custom_treeshake_',
    );
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final mainDart = File('${tempDir.path}/main.dart');
    await mainDart.writeAsString('''
import 'dart:typed_data';

import 'package:rdf_dart/canonicalization.dart';
import 'package:rdf_dart/rdf_dart.dart';

List<int> _fnv1a32(Uint8List bytes) {
  var hash = 0x811c9dc5;
  for (var i = 0; i < bytes.length; i++) {
    hash ^= bytes[i];
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return <int>[
    (hash >> 24) & 0xff,
    (hash >> 16) & 0xff,
    (hash >> 8) & 0xff,
    hash & 0xff,
  ];
}

void main() {
  final steps = DateTime.now().millisecondsSinceEpoch >= 0 ? 100000 : 50000;
  final canonicalizer = RdfCanonicalizer(
    hashAlgorithm: const RdfHashAlgorithm.custom(_fnv1a32),
    maxWorkSteps: steps,
  );
  final p = IriTerm.parse('https://example.org/p');
  final a = BlankNode('a');
  final b = BlankNode('b');
  final d = Dataset([
    Quad.fromTerms(a, p, b),
    Quad.fromTerms(b, p, a),
  ]);
  print(canonicalizer.convert(d));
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

    expect(jsOutput, contains('RdfCanonicalizer'));
    expect(jsOutput, isNot(contains('Sha256')));
    expect(jsOutput, isNot(contains('Sha384')));
    expect(jsOutput, isNot(contains('Sha512')));
  });
}
