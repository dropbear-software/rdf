@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

const List<String> _kHttpSymbols = <String>[
  'HttpDocumentLoader',
  'ClientException',
  'StreamedResponse',
];

const List<String> _kForbiddenEncodeOnlySymbols = <String>[
  'ContextProcessingStepper',
  'ExpansionStepper',
  'CompactionStepper',
  'InverseContext',
  'NodeMapGenerator',
  'FramingEngine',
  'InMemoryDocumentLoader',
  'JcsCanonicalizer',
  'JcsException',
  ..._kHttpSymbols,
];

const List<String> _kForbiddenDecodeOnlySymbols = <String>[
  'CompactionStepper',
  'InverseContext',
  'FramingEngine',
  ..._kHttpSymbols,
];

const List<String> _kForbiddenCompactFromRdfSymbols = <String>[
  'ExpansionStepper',
  'NodeMapGenerator',
  'FramingEngine',
  'JcsCanonicalizer',
  'JcsException',
  ..._kHttpSymbols,
];

const List<String> _kForbiddenCompactFlattenSymbols = <String>[
  ..._kHttpSymbols,
  'FramingEngine',
];

const List<String> _kForbiddenPureFrameSymbols = <String>[
  'fromRdfInternal',
  'JcsCanonicalizer',
  'JcsException',
  ..._kHttpSymbols,
];

const List<String> _kForbiddenFrameFromRdfSymbols = <String>[
  'JcsCanonicalizer',
  'JcsException',
  ..._kHttpSymbols,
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

Future<Directory> _createTempBuildDir() async {
  final tempDir = await Directory.systemTemp.createTemp('jsonld_treeshake_');
  addTearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });
  return tempDir;
}

void main() {
  test('Profile 1: context-free encode-only programs (fromRdf, JsonLdEncoder, jsonld.encode, JsonLdValueEncoder) dead-code-eliminate context, expansion, compaction, toRdf, rfc8785, and http', () async {
    final tempDir = await _createTempBuildDir();

    final js = await _compileToJs(tempDir, 'profile1_encode_only', '''
import 'dart:convert';
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final keep = DateTime.now().millisecondsSinceEpoch >= 0;
  final Converter<Dataset, String> encoder = keep
      ? JsonLdEncoder(preserveBlankNodeLabels: keep)
      : const JsonLdEncoder(ordered: true);
  final Converter<Object?, String> valueEncoder = keep
      ? JsonLdValueEncoder(indent: keep ? '  ' : null)
      : jsonLdValueEncoder;
  final ds = Dataset([
    Quad.fromTerms(
      IriTerm.parse('https://example.org/s'),
      IriTerm.parse('https://example.org/p'),
      Literal.string('hello'),
    ),
  ]);
  final nodes = fromRdf(ds);
  print(encoder.convert(ds));
  print(jsonld.encode(ds));
  print(valueEncoder.convert(nodes));
}
''');
    expect(js, contains('JsonLdEncoder'));
    expect(js, contains('JsonLdValueEncoder'));
    expect(js, contains('JsonLdProfileException'));
    for (final sym in _kForbiddenEncodeOnlySymbols) {
      expect(
        js,
        isNot(contains(sym)),
        reason: 'Encode-only profile unexpectedly retained $sym',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Profile 2: decode-only programs (toRdf / JsonLdDecoder) dead-code-eliminate compaction and http', () async {
    final tempDir = await _createTempBuildDir();

    final js = await _compileToJs(tempDir, 'profile2_decode_only', '''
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
    expect(js, contains('ContextProcessingStepper'));
    expect(js, contains('ExpansionStepper'));
    expect(js, contains('NodeMapGenerator'));
    expect(js, contains('InMemoryDocumentLoader'));
    expect(js, contains('JcsException'));
    for (final sym in _kForbiddenDecodeOnlySymbols) {
      expect(
        js,
        isNot(contains(sym)),
        reason: 'Decode-only profile unexpectedly retained $sym',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Profile 3: compactFromRdf / compactFromRdfAsync + JsonLdValueEncoder programs dead-code-eliminate ExpansionStepper, NodeMapGenerator, rfc8785, and http', () async {
    final tempDir = await _createTempBuildDir();

    final js = await _compileToJs(tempDir, 'profile3_compact_from_rdf', '''
import 'dart:convert';
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart';

Future<void> main() async {
  final keep = DateTime.now().millisecondsSinceEpoch >= 0;
  final Converter<Object?, String> valueEncoder = keep
      ? JsonLdValueEncoder(indent: keep ? '  ' : null)
      : jsonLdValueEncoder;
  final ds = Dataset([
    Quad.fromTerms(
      IriTerm.parse('https://example.org/s'),
      IriTerm.parse('https://schema.org/name'),
      Literal.string('Ada'),
    ),
  ]);
  const ctx = JsonLdContextInput.json(
    '{"@context":{"@version":1.1,"name":"https://schema.org/name"}}',
  );
  final syncMap = compactFromRdf(ds, ctx);
  final asyncMap = await compactFromRdfAsync(ds, ctx);
  print(valueEncoder.convert(syncMap));
  print(valueEncoder.convert(asyncMap));
}
''');
    expect(js, contains('ContextProcessingStepper'));
    expect(js, contains('CompactionStepper'));
    expect(js, contains('InverseContext'));
    expect(js, contains('JsonLdValueEncoder'));
    for (final sym in _kForbiddenCompactFromRdfSymbols) {
      expect(
        js,
        isNot(contains(sym)),
        reason: 'compactFromRdf profile unexpectedly retained $sym',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Profile 4: offline compact and flatten programs retain CompactionStepper and InverseContext while eliminating FramingEngine and package:http', () async {
    final tempDir = await _createTempBuildDir();

    final js = await _compileToJs(
      tempDir,
      'profile4_offline_compact_flatten',
      '''
import 'package:jsonld/jsonld.dart';

void main() {
  final loader = InMemoryDocumentLoader.fromJsonMap({
    'https://example.org/ctx':
        '{"@context":{"@version":1.1,"name":"https://schema.org/name"}}',
  });
  const doc = JsonLdInput.json(
    '{"@context":"https://example.org/ctx","@id":"https://example.org/a","name":"Ada"}',
  );
  const ctx = JsonLdContextInput.json(
    '{"@context":{"@version":1.1,"name":"https://schema.org/name"}}',
  );
  final compacted = compact(doc, ctx, documentLoader: loader.call);
  final flattened = flatten(doc, documentLoader: loader.call);
  final flatCompacted = flattenCompacted(doc, ctx, documentLoader: loader.call);
  print('\${compacted.length}:\${flattened.length}:\${flatCompacted.length}');
}
''',
    );
    expect(js, contains('CompactionStepper'));
    expect(js, contains('InverseContext'));
    expect(js, contains('ExpansionStepper'));
    expect(js, contains('NodeMapGenerator'));
    for (final sym in _kForbiddenCompactFlattenSymbols) {
      expect(
        js,
        isNot(contains(sym)),
        reason: 'Offline compact/flatten profile unexpectedly retained $sym',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Profile 5: positive control importing package:jsonld/http_loader.dart retains HttpDocumentLoader and package:http types', () async {
    final tempDir = await _createTempBuildDir();

    final js = await _compileToJs(tempDir, 'profile5_http_positive_control', '''
import 'package:jsonld/http_loader.dart';
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart' show Iri;

Future<void> main() async {
  final network = HttpDocumentLoader();
  try {
    if (DateTime.now().millisecondsSinceEpoch < 0) {
      await network.call(Iri.parse('https://example.org/doc.jsonld'));
    }
    print(network.maxRedirects);
  } finally {
    network.close();
  }
}
''');
    for (final sym in _kHttpSymbols) {
      expect(
        js,
        contains(sym),
        reason: 'HTTP positive control failed to retain $sym',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Profile 6a: offline pure JSON-LD frame and frameAsync retain FramingEngine while eliminating fromRdfInternal, rfc8785, and package:http', () async {
    final tempDir = await _createTempBuildDir();

    final js = await _compileToJs(tempDir, 'profile6a_pure_frame', '''
import 'package:jsonld/jsonld.dart';

Future<void> main() async {
  const doc = JsonLdInput.json(
    '{"@context":{"@version":1.1,"name":"https://schema.org/name"},'
    '"@id":"https://example.org/a","name":"Ada"}',
  );
  const frameDoc = JsonLdInput.json(
    '{"@context":{"@version":1.1,"name":"https://schema.org/name"},"name":{}}',
  );
  final syncFramed = frame(
    doc,
    frameDoc,
    options: const JsonLdFrameOptions(omitGraph: false),
  );
  final asyncFramed = await frameAsync(
    doc,
    frameDoc,
    options: const JsonLdFrameOptions(omitGraph: false),
  );
  print('\${syncFramed.length}:\${asyncFramed.length}');
}
''');
    expect(js, contains('FramingEngine'));
    expect(js, contains('ExpansionStepper'));
    expect(js, contains('NodeMapGenerator'));
    expect(js, contains('CompactionStepper'));
    for (final sym in _kForbiddenPureFrameSymbols) {
      expect(
        js,
        isNot(contains(sym)),
        reason: 'Offline pure JSON-LD frame profile unexpectedly retained $sym',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Profile 6b: offline frameFromRdf and frameFromRdfAsync retain FramingEngine and fromRdfInternal while eliminating rfc8785 and package:http', () async {
    final tempDir = await _createTempBuildDir();

    final js = await _compileToJs(tempDir, 'profile6b_frame_from_rdf', '''
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart';

Future<void> main() async {
  final ds = Dataset([
    Quad.fromTerms(
      IriTerm.parse('https://example.org/a'),
      IriTerm.parse('https://schema.org/name'),
      Literal.string('Ada'),
    ),
  ]);
  const frameDoc = JsonLdInput.json(
    '{"@context":{"@version":1.1,"name":"https://schema.org/name"},"name":{}}',
  );
  final syncFramed = frameFromRdf(
    ds,
    frameDoc,
    options: const JsonLdFrameFromRdfOptions(omitGraph: false),
  );
  final asyncFramed = await frameFromRdfAsync(
    ds,
    frameDoc,
    options: const JsonLdFrameFromRdfOptions(omitGraph: false),
  );
  print('\${syncFramed.length}:\${asyncFramed.length}');
}
''');
    expect(js, contains('FramingEngine'));
    expect(js, contains('fromRdfInternal'));
    expect(js, contains('NodeMapGenerator'));
    expect(js, contains('CompactionStepper'));
    for (final sym in _kForbiddenFrameFromRdfSymbols) {
      expect(
        js,
        isNot(contains(sym)),
        reason: 'Offline frameFromRdf profile unexpectedly retained $sym',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
