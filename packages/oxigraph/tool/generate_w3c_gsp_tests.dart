import 'dart:convert';
import 'dart:io';

import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';

import '../../rdf_dart/tool/w3c_test_codegen.dart';

const String _htNamespace = 'http://www.w3.org/2011/http#';
const String _htsNamespace = 'http://www.w3.org/2011/http-statusCodes#';
const String _cntNamespace = 'http://www.w3.org/2011/content#';

final IriTerm _mfInclude = IriTerm.parse('${mfNamespace}include');
final IriTerm _mfGraphStoreProtocolTest = IriTerm.parse(
  '${mfNamespace}GraphStoreProtocolTest',
);
final IriTerm _mfExpectedStatus = IriTerm.parse('${mfNamespace}expectedStatus');
final IriTerm _mfExpectedLocation = IriTerm.parse(
  '${mfNamespace}expectedLocation',
);
final IriTerm _rdfsLabel = IriTerm.parse(RdfsIris.label);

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

const Map<String, int> _statusMap = <String, int>{
  '${_htsNamespace}OK': 200,
  '${_htsNamespace}Created': 201,
  '${_htsNamespace}Accepted': 202,
  '${_htsNamespace}NoContent': 204,
  '${_htsNamespace}NotFound': 404,
};

final class _HeaderSpec {
  final String name;
  final String value;

  const _HeaderSpec(this.name, this.value);
}

final class _RequestStepSpec {
  final String method;
  final String absolutePath;
  final List<_HeaderSpec> requestHeaders;
  final String? requestBody;
  final List<int> expectedStatuses;
  final String? expectedLocationVar;
  final List<_HeaderSpec> expectedResponseHeaders;
  final String? expectedResponseBody;

  const _RequestStepSpec({
    required this.method,
    required this.absolutePath,
    required this.requestHeaders,
    required this.requestBody,
    required this.expectedStatuses,
    required this.expectedLocationVar,
    required this.expectedResponseHeaders,
    required this.expectedResponseBody,
  });
}

final class _GspScriptSpec {
  final String id;
  final String name;
  final String authority;
  final List<_RequestStepSpec> steps;

  const _GspScriptSpec({
    required this.id,
    required this.name,
    required this.authority,
    required this.steps,
  });
}

final class _ManifestGroupSpec {
  final String label;
  final List<_GspScriptSpec> scripts;

  const _ManifestGroupSpec({required this.label, required this.scripts});
}

void main(List<String> args) {
  final (checkMode, packageDir, specsRoot) = parseArgsAndResolveSpecs(
    args: args,
    scriptUri: Platform.script,
    usageCommand: 'dart run tool/generate_w3c_gsp_tests.dart',
  );

  const rootRelPath = 'sparql/sparql11/graph-store-protocol/manifest.ttl';
  final rootFile = File('${specsRoot.path}/$rootRelPath');
  if (!rootFile.existsSync()) {
    throw StateError('Missing W3C GSP root manifest: ${rootFile.path}');
  }
  final rootText = utf8.decode(
    rootFile.readAsBytesSync(),
    allowMalformed: false,
  );
  final rootUrl = '$w3cTestBaseRoot$rootRelPath';
  final rootGraph = turtle.decode(rootText, baseIri: Iri.parse(rootUrl));

  final rootManifestSubject = rootGraph
      .match(predicate: Rdf.type, object: mfManifest)
      .map((t) => t.subject)
      .single;
  final includeHead = rootGraph
      .objectsOf(rootManifestSubject, _mfInclude)
      .single;
  final includedManifestIris = readRdfList(
    rootGraph,
    includeHead,
  ).map((t) => t as IriTerm).toList(growable: false);

  final groups = <_ManifestGroupSpec>[];
  var totalScripts = 0;

  for (final childIri in includedManifestIris) {
    if (!childIri.value.startsWith(w3cTestBaseRoot)) {
      throw FormatException(
        'Unexpected mf:include IRI outside $w3cTestBaseRoot: <${childIri.value}>',
      );
    }
    final childRelPath = childIri.value.substring(w3cTestBaseRoot.length);
    final (childGraph, childManifestSubj, linkedEntries) = loadManifestEntries(
      specsRoot,
      childRelPath,
    );

    // Append any unlinked `mf:GraphStoreProtocolTest` subjects (such as
    // `gsp:head_non_existing_direct` in `manifest-direct.ttl`) sorted by IRI
    // code point.
    final linkedSet = linkedEntries.toSet();
    final unlinkedEntries =
        childGraph
            .match(predicate: Rdf.type, object: _mfGraphStoreProtocolTest)
            .map((t) => t.subject)
            .whereType<IriTerm>()
            .where((iri) => !linkedSet.contains(iri))
            .toList()
          ..sort((a, b) => a.iri.compareTo(b.iri));

    final allEntryIris = <IriTerm>[...linkedEntries, ...unlinkedEntries];
    final labelLit =
        childGraph.objectsOf(childManifestSubj, _rdfsLabel).single as Literal;

    final scripts = <_GspScriptSpec>[];
    for (final testIri in allEntryIris) {
      scripts.add(_extractScript(childGraph, testIri));
    }
    totalScripts += scripts.length;
    groups.add(
      _ManifestGroupSpec(label: labelLit.lexicalForm, scripts: scripts),
    );
  }

  if (totalScripts != 14) {
    throw StateError(
      'Expected exactly 14 W3C GSP test scripts (5 direct + 9 indirect), '
      'found $totalScripts.',
    );
  }

  final rawSource = _emitDartTestSuite(groups);
  final outPath = '${packageDir.path}/test/w3c_gsp_test.dart';

  writeOrCheckGeneratedTargets(
    checkMode: checkMode,
    targets: <({String outPath, String rawSource})>[
      (outPath: outPath, rawSource: rawSource),
    ],
    regenerateCommand:
        'cd packages/oxigraph && dart run tool/generate_w3c_gsp_tests.dart',
    verifySummary:
        'Verified Oxigraph W3C GSP conformance test suite ($totalScripts scripts) is up to date.',
    generateSummary:
        'Generated Oxigraph W3C GSP conformance test suite ($totalScripts scripts) -> $outPath',
  );
}

_GspScriptSpec _extractScript(Graph graph, IriTerm testIri) {
  final hash = testIri.value.lastIndexOf('#');
  final id = hash >= 0 ? testIri.value.substring(hash + 1) : testIri.value;
  final name = (graph.objectsOf(testIri, mfName).single as Literal).lexicalForm;
  final action = graph.objectsOf(testIri, mfAction).single as RdfSubject;
  final authority =
      (graph.objectsOf(action, _htConnectionAuthority).single as Literal)
          .lexicalForm;
  final reqListHead = graph.objectsOf(action, _htRequests).single;
  final reqNodes = readRdfList(
    graph,
    reqListHead,
  ).map((t) => t as RdfSubject).toList(growable: false);

  final steps = <_RequestStepSpec>[];
  for (final reqNode in reqNodes) {
    final method =
        (graph.objectsOf(reqNode, _htMethodName).single as Literal).lexicalForm;
    final absPath =
        (graph.objectsOf(reqNode, _htAbsolutePath).single as Literal)
            .lexicalForm;
    final reqHeaders = _extractHeaderList(graph, reqNode);
    final reqBody = _extractBodyChars(graph, reqNode);

    final respNode = graph.objectsOf(reqNode, _htResp).single as RdfSubject;
    final expectedStatuses =
        graph
            .objectsOf(respNode, _mfExpectedStatus)
            .map((term) {
              final iriVal = (term as IriTerm).value;
              final code = _statusMap[iriVal];
              if (code == null) {
                throw FormatException(
                  'Unsupported hts status IRI <$iriVal> in $id',
                );
              }
              return code;
            })
            .toSet()
            .toList()
          ..sort();
    if (expectedStatuses.isEmpty) {
      throw FormatException('Missing mf:expectedStatus in $id');
    }

    final locObjs = graph.objectsOf(respNode, _mfExpectedLocation).toList();
    final expectedLocationVar = locObjs.isEmpty
        ? null
        : (locObjs.single as Literal).lexicalForm;
    final expectedRespHeaders = _extractHeaderList(graph, respNode);
    final expectedRespBody = _extractBodyChars(graph, respNode);

    steps.add(
      _RequestStepSpec(
        method: method,
        absolutePath: absPath,
        requestHeaders: reqHeaders,
        requestBody: reqBody,
        expectedStatuses: expectedStatuses,
        expectedLocationVar: expectedLocationVar,
        expectedResponseHeaders: expectedRespHeaders,
        expectedResponseBody: expectedRespBody,
      ),
    );
  }

  return _GspScriptSpec(id: id, name: name, authority: authority, steps: steps);
}

List<_HeaderSpec> _extractHeaderList(Graph graph, RdfSubject owner) {
  final headerHeads = graph.objectsOf(owner, _htHeaders).toList();
  if (headerHeads.isEmpty) {
    return const <_HeaderSpec>[];
  }
  final nodes = readRdfList(graph, headerHeads.single);
  return nodes
      .map((t) {
        final hNode = t as RdfSubject;
        final fName = (graph.objectsOf(hNode, _htFieldName).single as Literal)
            .lexicalForm;
        final fVal = (graph.objectsOf(hNode, _htFieldValue).single as Literal)
            .lexicalForm;
        return _HeaderSpec(fName, fVal);
      })
      .toList(growable: false);
}

String? _extractBodyChars(Graph graph, RdfSubject owner) {
  final bodyNodes = graph.objectsOf(owner, _htBody).toList();
  if (bodyNodes.isEmpty) {
    return null;
  }
  final bodyNode = bodyNodes.single as RdfSubject;
  return (graph.objectsOf(bodyNode, _cntChars).single as Literal).lexicalForm;
}

String _emitDartTestSuite(List<_ManifestGroupSpec> groups) {
  final buf = StringBuffer()
    ..writeln(
      buildW3cBsdHeader(
        'cd packages/oxigraph && dart run tool/generate_w3c_gsp_tests.dart',
        suiteTitle: 'W3C SPARQL 1.1 / 1.2 Graph Store Protocol Conformance Suite (Oxigraph)',
      ),
    )
    ..writeln("@TestOn('vm')")
    ..writeln('library;')
    ..writeln()
    ..writeln("import 'dart:async';")
    ..writeln("import 'dart:convert';")
    ..writeln("import 'dart:io';")
    ..writeln("import 'dart:typed_data';")
    ..writeln()
    ..writeln("import 'package:iri/iri.dart';")
    ..writeln("import 'package:oxigraph/oxigraph.dart';")
    ..writeln("import 'package:rdf_dart/isomorphism.dart';")
    ..writeln("import 'package:rdf_dart/turtle.dart';")
    ..writeln("import 'package:sparql/gsp_server.dart';")
    ..writeln("import 'package:test/test.dart';")
    ..writeln()
    ..writeln('final class _W3cHeader {')
    ..writeln('  final String name;')
    ..writeln('  final String value;')
    ..writeln('  const _W3cHeader(this.name, this.value);')
    ..writeln('}')
    ..writeln()
    ..writeln('final class _W3cStep {')
    ..writeln('  final String method;')
    ..writeln('  final String absolutePath;')
    ..writeln('  final List<_W3cHeader> requestHeaders;')
    ..writeln('  final String? requestBody;')
    ..writeln('  final Set<int> expectedStatuses;')
    ..writeln('  final String? expectedLocationVar;')
    ..writeln('  final List<_W3cHeader> expectedResponseHeaders;')
    ..writeln('  final String? expectedResponseBody;')
    ..writeln()
    ..writeln('  const _W3cStep({')
    ..writeln('    required this.method,')
    ..writeln('    required this.absolutePath,')
    ..writeln('    this.requestHeaders = const <_W3cHeader>[],')
    ..writeln('    this.requestBody,')
    ..writeln('    required this.expectedStatuses,')
    ..writeln('    this.expectedLocationVar,')
    ..writeln('    this.expectedResponseHeaders = const <_W3cHeader>[],')
    ..writeln('    this.expectedResponseBody,')
    ..writeln('  });')
    ..writeln('}')
    ..writeln()
    ..writeln(
      'String _substituteVars(String template, Map<String, String> vars) {',
    )
    ..writeln('  var out = template;')
    ..writeln('  for (final entry in vars.entries) {')
    ..writeln('    out = out.replaceAll(entry.key, entry.value);')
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
    ..writeln('String? _findHeader(Map<String, String> headers, String name) {')
    ..writeln('  final lower = name.toLowerCase();')
    ..writeln('  for (final entry in headers.entries) {')
    ..writeln('    if (entry.key.toLowerCase() == lower) {')
    ..writeln('      return entry.value;')
    ..writeln('    }')
    ..writeln('  }')
    ..writeln('  return null;')
    ..writeln('}')
    ..writeln()
    ..writeln('Future<void> _runW3cGspScript({')
    ..writeln('  required OxigraphStore store,')
    ..writeln('  required String authority,')
    ..writeln('  required List<_W3cStep> steps,')
    ..writeln('}) async {')
    ..writeln("  final storeIri = Iri.parse('http://\$authority/gsp');")
    ..writeln(
      '  final handler = GspHttpHandler(store: store, storeIri: storeIri);',
    )
    ..writeln('  final vars = <String, String>{};')
    ..writeln('  for (var i = 0; i < steps.length; i++) {')
    ..writeln('    final step = steps[i];')
    ..writeln(
      '    final effectivePath = _substituteVars(step.absolutePath, vars);',
    )
    ..writeln(
      "    final reqUri = Uri.parse('http://\$authority\$effectivePath');",
    )
    ..writeln('    final reqHeaders = <String, String>{')
    ..writeln('      for (final h in step.requestHeaders)')
    ..writeln('        h.name: _substituteVars(h.value, vars),')
    ..writeln('    };')
    ..writeln(
      '    final Stream<List<int>> bodyStream = step.requestBody == null',
    )
    ..writeln('        ? const Stream<List<int>>.empty()')
    ..writeln(
      '        : Stream<List<int>>.value(utf8.encode(_substituteVars(step.requestBody!, vars)));',
    )
    ..writeln()
    ..writeln('    final resp = await handler.handle(')
    ..writeln('      step.method,')
    ..writeln('      reqUri,')
    ..writeln('      reqHeaders,')
    ..writeln('      bodyStream,')
    ..writeln('    );')
    ..writeln('    final respBytes = await _readAll(resp.body);')
    ..writeln()
    ..writeln('    expect(')
    ..writeln('      step.expectedStatuses,')
    ..writeln('      contains(resp.statusCode),')
    ..writeln(
      "      reason: 'Step \${i + 1} (\${step.method} \$effectivePath) status',",
    )
    ..writeln('    );')
    ..writeln()
    ..writeln("    if (step.method == 'HEAD') {")
    ..writeln('      expect(')
    ..writeln('        respBytes,')
    ..writeln('        isEmpty,')
    ..writeln(
      "        reason: 'Step \${i + 1} HEAD response body must be empty',",
    )
    ..writeln('      );')
    ..writeln('    }')
    ..writeln()
    ..writeln('    if (step.expectedLocationVar != null) {')
    ..writeln("      final loc = _findHeader(resp.headers, 'location');")
    ..writeln('      expect(')
    ..writeln('        loc,')
    ..writeln('        isNotNull,')
    ..writeln("        reason: 'Step \${i + 1} expected Location header',")
    ..writeln('      );')
    ..writeln('      expect(loc, isNotEmpty);')
    ..writeln('      vars[step.expectedLocationVar!] = loc!;')
    ..writeln('    }')
    ..writeln()
    ..writeln('    for (final expectedHdr in step.expectedResponseHeaders) {')
    ..writeln('      expect(')
    ..writeln(
      '        _findHeader(resp.headers, expectedHdr.name)?.toLowerCase(),',
    )
    ..writeln('        _substituteVars(expectedHdr.value, vars).toLowerCase(),')
    ..writeln("        reason: 'Step \${i + 1} header \${expectedHdr.name}',")
    ..writeln('      );')
    ..writeln('    }')
    ..writeln()
    ..writeln('    if (step.expectedResponseBody != null) {')
    ..writeln(
      "      final baseIri = Iri.parse('http://\$authority\$effectivePath');",
    )
    ..writeln(
      '      final actualText = utf8.decode(respBytes, allowMalformed: false);',
    )
    ..writeln(
      '      final actualGraph = turtle.decode(actualText, baseIri: baseIri);',
    )
    ..writeln('      final expectedGraph = turtle.decode(')
    ..writeln('        _substituteVars(step.expectedResponseBody!, vars),')
    ..writeln('        baseIri: baseIri,')
    ..writeln('      );')
    ..writeln('      expect(')
    ..writeln('        areGraphsIsomorphic(actualGraph, expectedGraph),')
    ..writeln('        isTrue,')
    ..writeln("        reason: 'Step \${i + 1} RDF graph isomorphism',")
    ..writeln('      );')
    ..writeln('    }')
    ..writeln('  }')
    ..writeln('}')
    ..writeln()
    ..writeln('void main() {');

  void emitBackendGroups({
    required String backendTitle,
    required bool persistent,
  }) {
    if (persistent) {
      buf
        ..writeln('  group(')
        ..writeln('    ${encodeDartString(backendTitle)},')
        ..writeln(
          "    skip: OxigraphStore.isRocksDbSupported ? null : 'Compiled without RocksDB support',",
        )
        ..writeln('    () {');
    } else {
      buf.writeln('  group(${encodeDartString(backendTitle)}, () {');
    }

    for (final groupSpec in groups) {
      buf.writeln('    group(${encodeDartString(groupSpec.label)}, () {');
      for (final script in groupSpec.scripts) {
        final title = '${script.id}: ${script.name}';
        final storeIriStr = 'http://${script.authority}/gsp';
        buf
          ..writeln('      test(${encodeDartString(title)}, () async {')
          ..writeln(
            '        final storeIri = Iri.parse(${encodeDartString(storeIriStr)});',
          );
        if (persistent) {
          buf
            ..writeln(
              "        final tempDir = await Directory.systemTemp.createTemp('w3c_gsp_oxi_');",
            )
            ..writeln(
              '        final store = await OxigraphStore.open(tempDir.path, baseIri: storeIri);',
            );
        } else {
          buf.writeln(
            '        final store = OxigraphStore.memory(baseIri: storeIri);',
          );
        }
        buf
          ..writeln('        try {')
          ..writeln('          await _runW3cGspScript(')
          ..writeln('            store: store,')
          ..writeln(
            '            authority: ${encodeDartString(script.authority)},',
          )
          ..writeln('            steps: const <_W3cStep>[');
        for (final step in script.steps) {
          buf
            ..writeln('              _W3cStep(')
            ..writeln(
              '                method: ${encodeDartString(step.method)},',
            )
            ..writeln(
              '                absolutePath: ${encodeDartString(step.absolutePath)},',
            );
          if (step.requestHeaders.isNotEmpty) {
            buf.writeln('                requestHeaders: <_W3cHeader>[');
            for (final h in step.requestHeaders) {
              buf.writeln(
                '                  _W3cHeader(${encodeDartString(h.name)}, ${encodeDartString(h.value)}),',
              );
            }
            buf.writeln('                ],');
          }
          if (step.requestBody != null) {
            buf.writeln(
              '                requestBody: ${encodeDartString(step.requestBody!)},',
            );
          }
          buf.writeln(
            '                expectedStatuses: <int>{${step.expectedStatuses.join(', ')}},',
          );
          if (step.expectedLocationVar != null) {
            buf.writeln(
              '                expectedLocationVar: ${encodeDartString(step.expectedLocationVar!)},',
            );
          }
          if (step.expectedResponseHeaders.isNotEmpty) {
            buf.writeln(
              '                expectedResponseHeaders: <_W3cHeader>[',
            );
            for (final h in step.expectedResponseHeaders) {
              buf.writeln(
                '                  _W3cHeader(${encodeDartString(h.name)}, ${encodeDartString(h.value)}),',
              );
            }
            buf.writeln('                ],');
          }
          if (step.expectedResponseBody != null) {
            buf.writeln(
              '                expectedResponseBody: ${encodeDartString(step.expectedResponseBody!)},',
            );
          }
          buf.writeln('              ),');
        }
        buf
          ..writeln('            ],')
          ..writeln('          );')
          ..writeln('        } finally {')
          ..writeln('          await store.close();');
        if (persistent) {
          buf
            ..writeln('          if (await tempDir.exists()) {')
            ..writeln('            await tempDir.delete(recursive: true);')
            ..writeln('          }');
        }
        buf
          ..writeln('        }')
          ..writeln('      });');
      }
      buf.writeln('    });');
    }

    if (persistent) {
      buf.writeln('    },');
      buf.writeln('  );');
    } else {
      buf.writeln('  });');
    }
  }

  emitBackendGroups(
    backendTitle: 'W3C GSP Conformance — OxigraphStore.memory()',
    persistent: false,
  );
  buf.writeln();
  emitBackendGroups(
    backendTitle: 'W3C GSP Conformance — OxigraphStore.open() (RocksDB)',
    persistent: true,
  );

  buf.writeln('}');
  return buf.toString();
}
