import 'dart:convert';
import 'dart:io';

import 'package:rdf_dart/rdf_dart.dart';

import 'w3c_test_codegen.dart';

const String _generatorCommand =
    'dart run tool/generate_w3c_canonicalization_tests.dart';
const String _rdfCanonBaseRoot = 'https://w3c.github.io/rdf-canon/';
const String _rdfcVocabNamespace =
    'https://w3c.github.io/rdf-canon/tests/vocab#';

final IriTerm _rdftApproval = IriTerm.parse('${rdftNamespace}approval');
final IriTerm _rdftApproved = IriTerm.parse('${rdftNamespace}Approved');
final IriTerm _rdfcEvalTest = IriTerm.parse(
  '${_rdfcVocabNamespace}RDFC10EvalTest',
);
final IriTerm _rdfcMapTest = IriTerm.parse(
  '${_rdfcVocabNamespace}RDFC10MapTest',
);
final IriTerm _rdfcNegativeEvalTest = IriTerm.parse(
  '${_rdfcVocabNamespace}RDFC10NegativeEvalTest',
);
final IriTerm _rdfcHashAlgorithm = IriTerm.parse(
  '${_rdfcVocabNamespace}hashAlgorithm',
);

enum _CanonTestKind { eval, map, negativeEval }

final class _CanonEntry {
  final String id;
  final String name;
  final _CanonTestKind kind;
  final String hashAlgorithm;
  final String actionContent;
  final String? resultContent;

  const _CanonEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.hashAlgorithm,
    required this.actionContent,
    required this.resultContent,
  });
}

void main(List<String> args) {
  final (checkMode, packageDir, specsRoot) = parseArgsAndResolveSpecs(
    args: args,
    scriptUri: Platform.script,
    usageCommand: _generatorCommand,
    specsRelativeDir: 'specs/rdf-canon-main',
    cloneRepoUrl: 'https://github.com/w3c/rdf-canon',
  );

  final rawSource = _buildCanonicalizationSuiteSource(specsRoot);
  writeOrCheckGeneratedTargets(
    checkMode: checkMode,
    targets: <({String outPath, String rawSource})>[
      (
        outPath: '${packageDir.path}/test/w3c_canonicalization_test.dart',
        rawSource: rawSource,
      ),
    ],
    regenerateCommand: _generatorCommand,
    verifySummary:
        'Verified 86 W3C RDFC-1.0 tests (64 Eval, 21 Map, 1 NegativeEval) '
        'match specs/rdf-canon-main.',
    generateSummary:
        'Generated 86 W3C RDFC-1.0 conformance tests in '
        'test/w3c_canonicalization_test.dart (64 Eval, 21 Map, 1 NegativeEval).',
  );
}

String _buildCanonicalizationSuiteSource(Directory specsRoot) {
  final entries = _parseManifest(specsRoot);
  final evalCount = entries.where((e) => e.kind == _CanonTestKind.eval).length;
  final mapCount = entries.where((e) => e.kind == _CanonTestKind.map).length;
  final negCount = entries
      .where((e) => e.kind == _CanonTestKind.negativeEval)
      .length;

  if (entries.length != 86 ||
      evalCount != 64 ||
      mapCount != 21 ||
      negCount != 1) {
    throw StateError(
      'Expected 86 approved W3C RDFC-1.0 entries (64 Eval, 21 Map, '
      '1 NegativeEval), found ${entries.length} '
      '($evalCount Eval, $mapCount Map, $negCount NegativeEval).',
    );
  }

  final buf = StringBuffer()
    ..write(
      buildW3cBsdHeader(
        _generatorCommand,
        suiteTitle: 'W3C RDF Dataset Canonicalization Test Suite',
        suiteRepoUrl: 'https://github.com/w3c/rdf-canon',
      ),
    )
    ..writeln()
    ..writeln("import 'package:rdf_dart/canonicalization.dart';")
    ..writeln("import 'package:rdf_dart/nquads.dart';")
    ..writeln("import 'package:rdf_dart/rdf_dart.dart';")
    ..writeln("import 'package:test/test.dart';")
    ..writeln()
    ..writeln('void main() {')
    ..writeln(
      "  group('W3C RDF Dataset Canonicalization 1.0 (RDFC-1.0)', () {",
    );

  for (final entry in entries) {
    final label = '${entry.id}: ${entry.name}';
    final canonExpr = switch (entry.hashAlgorithm) {
      'SHA256' => 'rdfc10',
      'SHA384' =>
        'const RdfCanonicalizer(hashAlgorithm: RdfHashAlgorithm.sha384)',
      final other => throw FormatException(
        'Unsupported rdfc:hashAlgorithm "$other" on ${entry.id}',
      ),
    };

    buf
      ..writeln('    test(${encodeDartString(label)}, () {')
      ..writeln(
        '      final dataset = nquads.decode(${encodeDartString(entry.actionContent)});',
      );

    switch (entry.kind) {
      case _CanonTestKind.eval:
        buf
          ..writeln(
            '      const expected = ${encodeDartString(entry.resultContent!)};',
          )
          ..writeln('      expect($canonExpr.convert(dataset), expected);')
          ..writeln(
            '      expect($canonExpr.convert(_reversedWithFreshBlankNodes(dataset)), expected);',
          );
      case _CanonTestKind.map:
        final decodedJson =
            jsonDecode(entry.resultContent!) as Map<String, Object?>;
        final mapEntries = decodedJson.entries
            .map(
              (kv) =>
                  '${encodeDartString(kv.key)}: ${encodeDartString(kv.value! as String)}',
            )
            .join(', ');
        buf
          ..writeln('      final res = $canonExpr.canonicalize(dataset);')
          ..writeln('      const expectedMap = <String, String>{$mapEntries};')
          ..writeln('      expect(res.issuedIdentifiersMap, expectedMap);')
          ..writeln(
            '      expect(res.issuedIdentifiersMap.values.toList(), '
            "List<String>.generate(expectedMap.length, (i) => 'c14n\$i'));",
          )
          ..writeln(
            '      expect(res.issuedIdentifiersMap.keys.toSet(), '
            'res.inputBlankNodeIdentifierMap.values.toSet());',
          );
      case _CanonTestKind.negativeEval:
        buf.writeln(
          '      expect(() => $canonExpr.canonicalize(dataset), '
          'throwsA(isA<CanonicalizationComplexityException>()));',
        );
    }

    buf.writeln('    });');
  }

  buf
    ..writeln('  });')
    ..writeln('}')
    ..writeln()
    ..writeln('Dataset _reversedWithFreshBlankNodes(Dataset source) {')
    ..writeln('  final mapping = <BlankNode, BlankNode>{};')
    ..writeln('  RdfSubject remapSubj(RdfSubject s) => switch (s) {')
    ..writeln('    BlankNode() => mapping.putIfAbsent(s, BlankNode.new),')
    ..writeln('    IriTerm() => s,')
    ..writeln('  };')
    ..writeln('  RdfTerm remapObj(RdfTerm o) => switch (o) {')
    ..writeln('    BlankNode() => mapping.putIfAbsent(o, BlankNode.new),')
    ..writeln('    _ => o,')
    ..writeln('  };')
    ..writeln('  final reversedQuads = source.quads.toList().reversed;')
    ..writeln('  final out = Dataset();')
    ..writeln('  for (final q in reversedQuads) {')
    ..writeln('    final g = q.graphName;')
    ..writeln('    out.addQuad(')
    ..writeln('      Quad.fromTerms(')
    ..writeln('        remapSubj(q.subject),')
    ..writeln('        q.predicate,')
    ..writeln('        remapObj(q.object),')
    ..writeln('        g == null ? null : remapSubj(g),')
    ..writeln('      ),')
    ..writeln('    );')
    ..writeln('  }')
    ..writeln('  return out;')
    ..writeln('}');

  return buf.toString();
}

List<_CanonEntry> _parseManifest(Directory specsRoot) {
  final (graph, _, entryTerms) = loadManifestEntries(
    specsRoot,
    'tests/manifest.ttl',
    baseRoot: _rdfCanonBaseRoot,
  );
  final entries = <_CanonEntry>[];

  for (final entryTerm in entryTerms) {
    final approvals = graph.objectsOf(entryTerm, _rdftApproval).toSet();
    if (!approvals.contains(_rdftApproved)) {
      continue;
    }

    final id = entryTerm.iri.fragment ?? entryTerm.value.split('/').last;
    final nameLit = graph
        .objectsOf(entryTerm, mfName)
        .whereType<Literal>()
        .firstOrNull;
    final name = nameLit?.lexicalForm ?? id;

    final types = graph.objectsOf(entryTerm, Rdf.type).toSet();
    final _CanonTestKind kind;
    if (types.contains(_rdfcEvalTest)) {
      kind = _CanonTestKind.eval;
    } else if (types.contains(_rdfcMapTest)) {
      kind = _CanonTestKind.map;
    } else if (types.contains(_rdfcNegativeEvalTest)) {
      kind = _CanonTestKind.negativeEval;
    } else {
      throw FormatException('Unsupported test type on ${entryTerm.value}');
    }

    final hashLit = graph
        .objectsOf(entryTerm, _rdfcHashAlgorithm)
        .whereType<Literal>()
        .firstOrNull;
    final hashAlgorithm = hashLit?.lexicalForm ?? 'SHA256';

    final actionTerm = graph.objectsOf(entryTerm, mfAction).single as IriTerm;
    final actionContent = readLocalW3cFile(
      specsRoot,
      actionTerm.value,
      baseRoot: _rdfCanonBaseRoot,
    );

    String? resultContent;
    if (kind != _CanonTestKind.negativeEval) {
      final resultTerm = graph.objectsOf(entryTerm, mfResult).single as IriTerm;
      resultContent = readLocalW3cFile(
        specsRoot,
        resultTerm.value,
        baseRoot: _rdfCanonBaseRoot,
      );
    }

    entries.add(
      _CanonEntry(
        id: id,
        name: name,
        kind: kind,
        hashAlgorithm: hashAlgorithm,
        actionContent: actionContent,
        resultContent: resultContent,
      ),
    );
  }

  return entries;
}
