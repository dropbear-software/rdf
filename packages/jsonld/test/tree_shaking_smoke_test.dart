@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

const List<String> _kForbiddenEncodeOnlySymbols = <String>[
  'ContextProcessingStepper',
  'ExpansionStepper',
  'NodeMapGenerator',
  'InMemoryDocumentLoader',
  'JcsCanonicalizer',
  'JcsException',
];

Future<String> _compileToJs(
  Directory tempDir,
  String name,
  String source,
) async {
  final mainDart = File('${tempDir.path}/$name.dart');
  await mainDart.writeAsString(source);
  final outJsPath = '${tempDir.path}/$name.js';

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
    reason:
        'dart compile js failed for $name:\n${result.stdout}\n${result.stderr}',
  );
  return File(outJsPath).readAsString();
}

void main() {
  test('dart compile js -O1 tree-shakes decode/context/expansion and package:rfc8785 on encode-only builds (a)-(c) while retaining them on decode positive control (d)', () async {
    final tempDir = await Directory.systemTemp.createTemp('jsonld_treeshake_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    // (a) Runtime-instantiated `JsonLdEncoder`:
    final jsA = await _compileToJs(tempDir, 'encode_a', '''
import 'dart:convert';
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final keep = DateTime.now().millisecondsSinceEpoch >= 0;
  final Converter<Dataset, String> encoder = keep
      ? JsonLdEncoder(preserveBlankNodeLabels: keep)
      : const JsonLdEncoder(ordered: true);
  final ds = Dataset([
    Quad.fromTerms(
      IriTerm.parse('https://example.org/s'),
      IriTerm.parse('https://example.org/p'),
      Literal.string('hello'),
    ),
  ]);
  print(encoder.convert(ds));
}
''');
    expect(jsA, contains('JsonLdEncoder'));
    expect(jsA, contains('JsonLdProfileException'));
    for (final sym in _kForbiddenEncodeOnlySymbols) {
      expect(
        jsA,
        isNot(contains(sym)),
        reason: 'Encode-only build (a) unexpectedly retained $sym',
      );
    }

    // (b) Direct `fromRdf(dataset)`:
    final jsB = await _compileToJs(tempDir, 'encode_b', '''
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final ds = Dataset([
    Quad.fromTerms(
      IriTerm.parse('https://example.org/s'),
      IriTerm.parse('https://example.org/p'),
      Literal.string('hello'),
    ),
  ]);
  print(fromRdf(ds).length);
}
''');
    expect(jsB, contains('InMemoryDataset'));
    expect(jsB, contains('JsonLdProfileException'));
    for (final sym in _kForbiddenEncodeOnlySymbols) {
      expect(
        jsB,
        isNot(contains(sym)),
        reason: 'Encode-only build (b) unexpectedly retained $sym',
      );
    }

    // (c) `jsonld.encode(dataset)` via computed `encoder` getter:
    final jsC = await _compileToJs(tempDir, 'encode_c', '''
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final ds = Dataset([
    Quad.fromTerms(
      IriTerm.parse('https://example.org/s'),
      IriTerm.parse('https://example.org/p'),
      Literal.string('hello'),
    ),
  ]);
  print(jsonld.encode(ds));
}
''');
    expect(jsC, contains('InMemoryDataset'));
    expect(jsC, contains('JsonLdProfileException'));
    for (final sym in _kForbiddenEncodeOnlySymbols) {
      expect(
        jsC,
        isNot(contains(sym)),
        reason: 'Encode-only build (c) unexpectedly retained $sym',
      );
    }

    // (d) Positive control exercising `JsonLdDecoder` + `InMemoryDocumentLoader` + `@type: @json`:
    final jsD = await _compileToJs(tempDir, 'decode_d', '''
import 'package:jsonld/jsonld.dart';

void main() {
  final allowNonchars = DateTime.now().millisecondsSinceEpoch < 0;
  final loader = InMemoryDocumentLoader.fromJsonMap({
    'https://example.org/ctx': '{"@context":{"ex":"https://example.org/"}}',
  });
  final codec = JsonLdCodec(
    decoder: JsonLdDecoder(
      documentLoader: loader.call,
      allowJsonNoncharacters: allowNonchars,
    ),
  );
  final ds = codec.decode(
    '{"@context":"https://example.org/ctx","ex:p":{"@value":{"a":1},"@type":"@json"}}',
  );
  print(ds.length);
}
''');
    expect(jsD, contains('ContextProcessingStepper'));
    expect(jsD, contains('ExpansionStepper'));
    expect(jsD, contains('NodeMapGenerator'));
    expect(jsD, contains('InMemoryDocumentLoader'));
    expect(jsD, contains('JcsException'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
