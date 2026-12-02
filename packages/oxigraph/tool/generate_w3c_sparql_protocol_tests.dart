import 'dart:io';

import 'package:rdf_dart/ntriples.dart' show ntriples;
import 'package:rdf_dart/rdf_dart.dart';

import '../../rdf_dart/tool/w3c_test_codegen.dart';

const String _htNamespace = 'http://www.w3.org/2011/http#';
const String _htsNamespace = 'http://www.w3.org/2011/http-statusCodes#';
const String _cntNamespace = 'http://www.w3.org/2011/content#';
const String _utNamespace = 'http://www.w3.org/2009/sparql/tests/test-update#';

final IriTerm _mfProtocolTest = IriTerm.parse('${mfNamespace}ProtocolTest');
final IriTerm _mfExpectedStatus = IriTerm.parse('${mfNamespace}expectedStatus');
final IriTerm _mfExpectedFormat = IriTerm.parse('${mfNamespace}expectedFormat');
final IriTerm _mfExpectedBoolean = IriTerm.parse(
  '${mfNamespace}expectedBoolean',
);
final IriTerm _rdfsLabel = IriTerm.parse(RdfsIris.label);

final IriTerm _utGraphData = IriTerm.parse('${_utNamespace}graphData');
final IriTerm _utGraph = IriTerm.parse('${_utNamespace}graph');

final IriTerm _htConnectionAuthority = IriTerm.parse(
  '${_htNamespace}connectionAuthority',
);
final IriTerm _htRequests = IriTerm.parse('${_htNamespace}requests');
final IriTerm _htMethodName = IriTerm.parse('${_htNamespace}methodName');
final IriTerm _htAbsolutePath = IriTerm.parse('${_htNamespace}absolutePath');
final IriTerm _htHeaders = IriTerm.parse('${_htNamespace}headers');
final IriTerm _htFieldName = IriTerm.parse('${_htNamespace}fieldName');
final IriTerm _htFieldValue = IriTerm.parse('${_htNamespace}fieldValue');
final IriTerm _htBody = IriTerm.parse('${_htNamespace}body');
final IriTerm _htResp = IriTerm.parse('${_htNamespace}resp');

final IriTerm _cntChars = IriTerm.parse('${_cntNamespace}chars');
final IriTerm _cntCharacterEncoding = IriTerm.parse(
  '${_cntNamespace}characterEncoding',
);

const Map<String, int> _statusClassMap = <String, int>{
  '${_htsNamespace}StatusCode2xx': 2,
  '${_htsNamespace}StatusCode3xx': 3,
  '${_htsNamespace}StatusCode4xx': 4,
};

final class _SeededGraphSpec {
  final String graphIri;
  final String ntriplesText;

  const _SeededGraphSpec({required this.graphIri, required this.ntriplesText});
}

final class _HeaderSpec {
  final String name;
  final String value;

  const _HeaderSpec(this.name, this.value);
}

final class _ProtocolRequestSpec {
  final String method;
  final String absolutePath;
  final List<_HeaderSpec> headers;
  final String? bodyChars;
  final String? bodyEncoding;
  final List<int> expectedStatusClasses;
  final String? expectedFormat;
  final bool? expectedBoolean;

  const _ProtocolRequestSpec({
    required this.method,
    required this.absolutePath,
    required this.headers,
    required this.bodyChars,
    required this.bodyEncoding,
    required this.expectedStatusClasses,
    required this.expectedFormat,
    required this.expectedBoolean,
  });
}

final class _ProtocolTestSpec {
  final String id;
  final String name;
  final String authority;
  final List<_SeededGraphSpec> graphData;
  final List<_ProtocolRequestSpec> requests;

  const _ProtocolTestSpec({
    required this.id,
    required this.name,
    required this.authority,
    required this.graphData,
    required this.requests,
  });
}

void main(List<String> args) {
  final (checkMode, packageDir, specsRoot) = parseArgsAndResolveSpecs(
    args: args,
    scriptUri: Platform.script,
    usageCommand: 'dart run tool/generate_w3c_sparql_protocol_tests.dart',
  );

  const manifestRelPath = 'sparql/sparql11/protocol/manifest.ttl';
  final (graph, _, entryIris) = loadManifestEntries(specsRoot, manifestRelPath);
  if (entryIris.length != 34) {
    throw StateError(
      'Expected 34 mf:ProtocolTest entries in $manifestRelPath, '
      'found ${entryIris.length}.',
    );
  }

  final tests = <_ProtocolTestSpec>[];
  for (final entryIri in entryIris) {
    tests.add(_extractProtocolTest(graph, specsRoot, entryIri));
  }

  final rawSource = _renderGeneratedSuite(tests);
  final outPath = '${packageDir.path}/test/w3c_sparql_protocol_test.dart';

  writeOrCheckGeneratedTargets(
    checkMode: checkMode,
    targets: <({String outPath, String rawSource})>[
      (outPath: outPath, rawSource: rawSource),
    ],
    regenerateCommand: 'cd packages/oxigraph && dart run tool/generate_w3c_sparql_protocol_tests.dart',
    verifySummary:
        'Verified W3C SPARQL Protocol conformance suite (${tests.length} tests, zero drift).',
    generateSummary:
        'Generated W3C SPARQL Protocol conformance suite (${tests.length} tests) -> $outPath',
  );
}

_ProtocolTestSpec _extractProtocolTest(
  Graph graph,
  Directory specsRoot,
  IriTerm testIri,
) {
  if (!graph.contains(Triple(testIri, Rdf.type, _mfProtocolTest))) {
    throw FormatException(
      'Entry <${testIri.value}> is not typed as mf:ProtocolTest.',
    );
  }

  final hashIdx = testIri.value.lastIndexOf('#');
  final id = hashIdx >= 0
      ? testIri.value.substring(hashIdx + 1)
      : testIri.value;
  final name = (graph.objectsOf(testIri, mfName).single as Literal).lexicalForm;

  final seededGraphs = <_SeededGraphSpec>[];
  for (final gdObj in graph.objectsOf(testIri, _utGraphData)) {
    final gdSubj = gdObj as RdfSubject;
    final graphFileIri =
        (graph.objectsOf(gdSubj, _utGraph).single as IriTerm).value;
    final labelIri =
        (graph.objectsOf(gdSubj, _rdfsLabel).single as Literal).lexicalForm;
    final ntContent = readLocalW3cFile(specsRoot, graphFileIri).trim();
    // Validate N-Triples fixture syntax at codegen time.
    ntriples.decode(ntContent);
    seededGraphs.add(
      _SeededGraphSpec(graphIri: labelIri, ntriplesText: ntContent),
    );
  }
  seededGraphs.sort((a, b) => a.graphIri.compareTo(b.graphIri));

  final actionSubj = graph.objectsOf(testIri, mfAction).single as RdfSubject;
  final authority =
      (graph.objectsOf(actionSubj, _htConnectionAuthority).single as Literal)
          .lexicalForm;
  final reqListHead = graph.objectsOf(actionSubj, _htRequests).single;
  final reqTerms = readRdfList(graph, reqListHead);

  final requests = <_ProtocolRequestSpec>[];
  for (final reqTerm in reqTerms) {
    final reqSubj = reqTerm as RdfSubject;
    final method =
        (graph.objectsOf(reqSubj, _htMethodName).single as Literal).lexicalForm;
    final absolutePath =
        (graph.objectsOf(reqSubj, _htAbsolutePath).single as Literal)
            .lexicalForm;

    final headers = <_HeaderSpec>[];
    final headersHeads = graph.objectsOf(reqSubj, _htHeaders).toList();
    if (headersHeads.isNotEmpty) {
      for (final hTerm in readRdfList(graph, headersHeads.single)) {
        final hSubj = hTerm as RdfSubject;
        final fName = (graph.objectsOf(hSubj, _htFieldName).single as Literal)
            .lexicalForm;
        final fVal = (graph.objectsOf(hSubj, _htFieldValue).single as Literal)
            .lexicalForm;
        headers.add(_HeaderSpec(fName, fVal));
      }
    }

    String? bodyChars;
    String? bodyEncoding;
    final bodyNodes = graph.objectsOf(reqSubj, _htBody).toList();
    if (bodyNodes.isNotEmpty) {
      final bodySubj = bodyNodes.single as RdfSubject;
      bodyChars =
          (graph.objectsOf(bodySubj, _cntChars).single as Literal).lexicalForm;
      bodyEncoding =
          (graph.objectsOf(bodySubj, _cntCharacterEncoding).single as Literal)
              .lexicalForm;
    }

    final respSubj = graph.objectsOf(reqSubj, _htResp).single as RdfSubject;
    final statusClasses = <int>[];
    for (final stTerm in graph.objectsOf(respSubj, _mfExpectedStatus)) {
      final stIri = (stTerm as IriTerm).value;
      final cls = _statusClassMap[stIri];
      if (cls == null) {
        throw FormatException('Unsupported mf:expectedStatus <$stIri> in $id.');
      }
      statusClasses.add(cls);
    }
    statusClasses.sort();

    final formatNodes = graph.objectsOf(respSubj, _mfExpectedFormat).toList();
    final expectedFormat = formatNodes.isEmpty
        ? null
        : (formatNodes.single as Literal).lexicalForm;

    final boolNodes = graph.objectsOf(respSubj, _mfExpectedBoolean).toList();
    bool? expectedBoolean;
    if (boolNodes.isNotEmpty) {
      final boolLit = boolNodes.single as Literal;
      expectedBoolean = boolLit.lexicalForm == 'true';
    }

    requests.add(
      _ProtocolRequestSpec(
        method: method,
        absolutePath: absolutePath,
        headers: headers,
        bodyChars: bodyChars,
        bodyEncoding: bodyEncoding,
        expectedStatusClasses: statusClasses,
        expectedFormat: expectedFormat,
        expectedBoolean: expectedBoolean,
      ),
    );
  }

  return _ProtocolTestSpec(
    id: id,
    name: name,
    authority: authority,
    graphData: seededGraphs,
    requests: requests,
  );
}

String _renderGeneratedSuite(List<_ProtocolTestSpec> tests) {
  final buf = StringBuffer()
    ..writeln(
      buildW3cBsdHeader(
        'dart run tool/generate_w3c_sparql_protocol_tests.dart',
        suiteTitle: 'W3C SPARQL 1.1 Protocol Conformance Test Suite',
      ),
    )
    ..writeln("@TestOn('vm')")
    ..writeln('library;')
    ..writeln()
    ..writeln("import 'dart:async';")
    ..writeln("import 'dart:convert';")
    ..writeln("import 'dart:typed_data';")
    ..writeln()
    ..writeln("import 'package:iri/iri.dart';")
    ..writeln("import 'package:oxigraph/oxigraph.dart';")
    ..writeln("import 'package:rdf_dart/ntriples.dart' show ntriples;")
    ..writeln("import 'package:rdf_dart/turtle.dart' show turtle;")
    ..writeln("import 'package:sparql/protocol_server.dart';")
    ..writeln("import 'package:test/test.dart';")
    ..writeln()
    ..writeln('Uint8List _encodeUtf16BeWithBom(String text) {')
    ..writeln('  final units = text.codeUnits;')
    ..writeln('  final out = Uint8List(2 + units.length * 2);')
    ..writeln('  out[0] = 0xFE;')
    ..writeln('  out[1] = 0xFF;')
    ..writeln('  for (var i = 0; i < units.length; i++) {')
    ..writeln('    final cu = units[i];')
    ..writeln('    out[2 + i * 2] = (cu >> 8) & 0xFF;')
    ..writeln('    out[3 + i * 2] = cu & 0xFF;')
    ..writeln('  }')
    ..writeln('  return out;')
    ..writeln('}')
    ..writeln()
    ..writeln('Future<Uint8List> _readAll(Stream<List<int>> stream) async {')
    ..writeln('  final builder = BytesBuilder(copy: false);')
    ..writeln('  await for (final chunk in stream) {')
    ..writeln('    builder.add(chunk);')
    ..writeln('  }')
    ..writeln('  return builder.takeBytes();')
    ..writeln('}')
    ..writeln()
    ..writeln('void _verifyExpectedPayload({')
    ..writeln('  required SparqlHttpResponse response,')
    ..writeln('  required Uint8List bodyBytes,')
    ..writeln('  required Iri endpointIri,')
    ..writeln('  required String? expectedFormat,')
    ..writeln('  required bool? expectedBoolean,')
    ..writeln('}) {')
    ..writeln('  if (expectedFormat == null && expectedBoolean == null) {')
    ..writeln('    return;')
    ..writeln('  }')
    ..writeln(
      "  final ct = (response.headers['content-type'] ?? '').toLowerCase();",
    )
    ..writeln('  switch (expectedFormat) {')
    ..writeln("    case 'boolean':")
    ..writeln(
      "      expect(ct, startsWith('application/sparql-results+json'));",
    )
    ..writeln('      final doc = sparqlJsonResults.decodeUtf8(bodyBytes);')
    ..writeln('      expect(doc, isA<SparqlAskResult>());')
    ..writeln('      if (expectedBoolean != null) {')
    ..writeln(
      '        expect((doc as SparqlAskResult).value, expectedBoolean);',
    )
    ..writeln('      }')
    ..writeln("    case 'tabular':")
    ..writeln(
      "      expect(ct, startsWith('application/sparql-results+json'));",
    )
    ..writeln('      final doc = sparqlJsonResults.decodeUtf8(bodyBytes);')
    ..writeln('      expect(doc, isA<SparqlSelectResults>());')
    ..writeln("    case 'RDF':")
    ..writeln('      final text = utf8.decode(bodyBytes);')
    ..writeln("      if (ct.startsWith('text/turtle')) {")
    ..writeln('        turtle.decode(text, baseIri: endpointIri);')
    ..writeln("      } else if (ct.startsWith('application/n-triples')) {")
    ..writeln('        ntriples.decode(text);')
    ..writeln('      } else {')
    ..writeln("        fail('Unexpected RDF Content-Type header: \"\$ct\"');")
    ..writeln('      }')
    ..writeln('    default:')
    ..writeln('      if (expectedBoolean != null) {')
    ..writeln('        final doc = sparqlJsonResults.decodeUtf8(bodyBytes);')
    ..writeln(
      '        expect((doc as SparqlAskResult).value, expectedBoolean);',
    )
    ..writeln('      }')
    ..writeln('  }')
    ..writeln('}')
    ..writeln()
    ..writeln('void main() {')
    ..writeln("  group('W3C SPARQL Protocol Conformance (34 tests)', () {");

  for (final t in tests) {
    final endpointStr = 'http://${t.authority}/sparql/';
    buf
      ..writeln(
        '    test(${encodeDartString('${t.id}: ${t.name}')}, () async {',
      )
      ..writeln(
        '      final endpointIri = Iri.parse(${encodeDartString(endpointStr)});',
      )
      ..writeln(
        '      final store = OxigraphStore.memory(baseIri: endpointIri);',
      )
      ..writeln('      addTearDown(store.close);')
      ..writeln('      final handler = SparqlHttpHandler(')
      ..writeln('        endpointIri: endpointIri,')
      ..writeln('        queryExecutor: store,')
      ..writeln('        updateExecutor: store,')
      ..writeln('      );');

    for (final gd in t.graphData) {
      final seedSparql =
          'INSERT DATA { GRAPH <${gd.graphIri}> { ${gd.ntriplesText} } }';
      buf.writeln('      await store.update(${encodeDartString(seedSparql)});');
    }

    for (var i = 0; i < t.requests.length; i++) {
      final r = t.requests[i];
      final fullUri = 'http://${t.authority}${r.absolutePath}';
      final bodyExpr = _renderBodyStreamExpr(r.bodyChars, r.bodyEncoding);
      final resVar = 'res$i';
      final bytesVar = 'bytes$i';

      buf
        ..writeln('      final $resVar = await handler.handle(')
        ..writeln('        ${encodeDartString(r.method)},')
        ..writeln('        Uri.parse(${encodeDartString(fullUri)}),');
      if (r.headers.isEmpty) {
        buf.writeln('        const <String, String>{},');
      } else {
        buf.writeln('        const <String, String>{');
        for (final h in r.headers) {
          buf.writeln(
            '          ${encodeDartString(h.name)}: ${encodeDartString(h.value)},',
          );
        }
        buf.writeln('        },');
      }
      buf
        ..writeln('        $bodyExpr,')
        ..writeln('      );')
        ..writeln(
          '      expect(const <int>[${r.expectedStatusClasses.join(', ')}], contains($resVar.statusCode ~/ 100));',
        );
      if (r.expectedFormat != null || r.expectedBoolean != null) {
        buf
          ..writeln('      final $bytesVar = await _readAll($resVar.body);')
          ..writeln('      _verifyExpectedPayload(')
          ..writeln('        response: $resVar,')
          ..writeln('        bodyBytes: $bytesVar,')
          ..writeln('        endpointIri: endpointIri,')
          ..writeln(
            '        expectedFormat: ${r.expectedFormat == null ? 'null' : encodeDartString(r.expectedFormat!)},',
          )
          ..writeln('        expectedBoolean: ${r.expectedBoolean},')
          ..writeln('      );');
      } else {
        buf.writeln('      await _readAll($resVar.body);');
      }
    }

    buf.writeln('    });');
  }

  buf
    ..writeln('  });')
    ..writeln('}');
  return buf.toString();
}

String _renderBodyStreamExpr(String? chars, String? encoding) {
  if (chars == null) {
    return 'const Stream<List<int>>.empty()';
  }
  final encUpper = (encoding ?? 'UTF-8').toUpperCase();
  if (encUpper == 'UTF-8') {
    return 'Stream<List<int>>.value(utf8.encode(${encodeDartString(chars)}))';
  }
  if (encUpper == 'UTF-16') {
    return 'Stream<List<int>>.value(_encodeUtf16BeWithBom(${encodeDartString(chars)}))';
  }
  throw FormatException('Unsupported cnt:characterEncoding "$encoding".');
}
