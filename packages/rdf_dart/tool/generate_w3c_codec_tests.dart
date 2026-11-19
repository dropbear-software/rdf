import 'dart:io';

import 'package:rdf_dart/rdf_dart.dart';

import 'w3c_test_codegen.dart';

const String _generatorCommand = 'dart run tool/generate_w3c_codec_tests.dart';

enum _CodecTarget { ntriples, nquads, turtle, trig }

enum _TestKind { positiveSyntax, negativeSyntax, positiveC14n, eval }

final class _SuiteSpec {
  final String groupLabel;
  final String relativeManifestPath;
  final int expectedCount;

  const _SuiteSpec({
    required this.groupLabel,
    required this.relativeManifestPath,
    required this.expectedCount,
  });
}

final class _ManifestEntry {
  final String id;
  final String name;
  final _TestKind kind;
  final String actionIri;
  final String actionContent;
  final String? resultContent;

  const _ManifestEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.actionIri,
    required this.actionContent,
    this.resultContent,
  });
}

const List<_SuiteSpec> _ntriplesSuites = <_SuiteSpec>[
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.1 N-Triples Syntax',
    relativeManifestPath: 'rdf/rdf11/rdf-n-triples/manifest.ttl',
    expectedCount: 70,
  ),
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.2 N-Triples Syntax',
    relativeManifestPath: 'rdf/rdf12/rdf-n-triples/syntax/manifest.ttl',
    expectedCount: 34,
  ),
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.2 N-Triples Canonicalization (c14n)',
    relativeManifestPath: 'rdf/rdf12/rdf-n-triples/c14n/manifest.ttl',
    expectedCount: 41,
  ),
];

const List<_SuiteSpec> _nquadsSuites = <_SuiteSpec>[
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.1 N-Quads Syntax',
    relativeManifestPath: 'rdf/rdf11/rdf-n-quads/manifest.ttl',
    expectedCount: 87,
  ),
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.2 N-Quads Syntax',
    relativeManifestPath: 'rdf/rdf12/rdf-n-quads/syntax/manifest.ttl',
    expectedCount: 31,
  ),
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.2 N-Quads Canonicalization (c14n)',
    relativeManifestPath: 'rdf/rdf12/rdf-n-quads/c14n/manifest.ttl',
    expectedCount: 41,
  ),
];

const List<_SuiteSpec> _turtleSuites = <_SuiteSpec>[
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.1 Turtle',
    relativeManifestPath: 'rdf/rdf11/rdf-turtle/manifest.ttl',
    expectedCount: 313,
  ),
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.2 Turtle Syntax',
    relativeManifestPath: 'rdf/rdf12/rdf-turtle/syntax/manifest.ttl',
    expectedCount: 77,
  ),
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.2 Turtle Evaluation',
    relativeManifestPath: 'rdf/rdf12/rdf-turtle/eval/manifest.ttl',
    expectedCount: 32,
  ),
];

const List<_SuiteSpec> _trigSuites = <_SuiteSpec>[
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.1 TriG',
    relativeManifestPath: 'rdf/rdf11/rdf-trig/manifest.ttl',
    expectedCount: 357,
  ),
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.2 TriG Syntax',
    relativeManifestPath: 'rdf/rdf12/rdf-trig/syntax/manifest.ttl',
    expectedCount: 38,
  ),
  _SuiteSpec(
    groupLabel: 'W3C RDF 1.2 TriG Evaluation',
    relativeManifestPath: 'rdf/rdf12/rdf-trig/eval/manifest.ttl',
    expectedCount: 26,
  ),
];

void main(List<String> args) {
  final (checkMode, packageDir, specsRoot) = parseArgsAndResolveSpecs(
    args: args,
    scriptUri: Platform.script,
    usageCommand: _generatorCommand,
  );

  final targets = <({String outPath, String rawSource})>[
    (
      outPath: '${packageDir.path}/test/w3c_ntriples_test.dart',
      rawSource: _buildTestFileSource(
        specsRoot: specsRoot,
        suites: _ntriplesSuites,
        target: _CodecTarget.ntriples,
        expectedTotal: 145,
      ),
    ),
    (
      outPath: '${packageDir.path}/test/w3c_nquads_test.dart',
      rawSource: _buildTestFileSource(
        specsRoot: specsRoot,
        suites: _nquadsSuites,
        target: _CodecTarget.nquads,
        expectedTotal: 159,
      ),
    ),
    (
      outPath: '${packageDir.path}/test/w3c_turtle_test.dart',
      rawSource: _buildTestFileSource(
        specsRoot: specsRoot,
        suites: _turtleSuites,
        target: _CodecTarget.turtle,
        expectedTotal: 422,
      ),
    ),
    (
      outPath: '${packageDir.path}/test/w3c_trig_test.dart',
      rawSource: _buildTestFileSource(
        specsRoot: specsRoot,
        suites: _trigSuites,
        target: _CodecTarget.trig,
        expectedTotal: 421,
      ),
    ),
  ];

  writeOrCheckGeneratedTargets(
    checkMode: checkMode,
    targets: targets,
    regenerateCommand: _generatorCommand,
    verifySummary:
        'Verified 1,147 W3C N-Triples (145), N-Quads (159), Turtle (422), and '
        'TriG (421) tests match specs/rdf-tests-main.',
    generateSummary:
        'Generated 1,147 W3C conformance vectors across N-Triples (145), '
        'N-Quads (159), Turtle (422), and TriG (421).',
  );
}

String _buildTestFileSource({
  required Directory specsRoot,
  required List<_SuiteSpec> suites,
  required _CodecTarget target,
  required int expectedTotal,
}) {
  final buf = StringBuffer()
    ..write(buildW3cBsdHeader(_generatorCommand))
    ..writeln();

  switch (target) {
    case _CodecTarget.ntriples:
      buf.writeln("import 'package:rdf_dart/ntriples.dart';");
    case _CodecTarget.nquads:
      buf.writeln("import 'package:rdf_dart/nquads.dart';");
    case _CodecTarget.turtle:
      buf
        ..writeln("import 'package:rdf_dart/isomorphism.dart';")
        ..writeln("import 'package:rdf_dart/ntriples.dart';")
        ..writeln("import 'package:rdf_dart/rdf_dart.dart';")
        ..writeln("import 'package:rdf_dart/turtle.dart';");
    case _CodecTarget.trig:
      buf
        ..writeln("import 'package:rdf_dart/isomorphism.dart';")
        ..writeln("import 'package:rdf_dart/nquads.dart';")
        ..writeln("import 'package:rdf_dart/rdf_dart.dart';")
        ..writeln("import 'package:rdf_dart/trig.dart';");
  }
  buf
    ..writeln("import 'package:test/test.dart';")
    ..writeln()
    ..writeln('void main() {');

  final codecIdent = switch (target) {
    _CodecTarget.ntriples => 'ntriples',
    _CodecTarget.nquads => 'nquads',
    _CodecTarget.turtle => 'turtle',
    _CodecTarget.trig => 'trig',
  };
  final needsBaseIri =
      target == _CodecTarget.turtle || target == _CodecTarget.trig;
  final oracleIdent = target == _CodecTarget.trig ? 'nquads' : 'ntriples';
  final isoFn = target == _CodecTarget.trig
      ? 'areDatasetsIsomorphic'
      : 'areGraphsIsomorphic';

  var totalCount = 0;

  for (final suite in suites) {
    final entries = _parseManifest(
      specsRoot: specsRoot,
      suite: suite,
      target: target,
    );
    if (entries.length != suite.expectedCount) {
      throw StateError(
        'Expected ${suite.expectedCount} active entries in '
        '${suite.relativeManifestPath}, found ${entries.length}.',
      );
    }
    totalCount += entries.length;

    buf.writeln('  group(${encodeDartString(suite.groupLabel)}, () {');
    for (final entry in entries) {
      final label = '${entry.id}: ${entry.name}';
      buf.writeln('    test(${encodeDartString(label)}, () {');
      final encodedAction = encodeDartString(entry.actionContent);
      final baseArg = needsBaseIri
          ? ', baseIri: Iri.parse(${encodeDartString(entry.actionIri)})'
          : '';
      switch (entry.kind) {
        case _TestKind.positiveSyntax:
          buf.writeln(
            '      final decoded = $codecIdent.decode($encodedAction$baseArg);',
          );
          buf.writeln('      expect(decoded.length, greaterThanOrEqualTo(0));');
        case _TestKind.negativeSyntax:
          buf.writeln(
            '      expect(() => $codecIdent.decode($encodedAction$baseArg), throwsFormatException);',
          );
        case _TestKind.positiveC14n:
          buf.writeln(
            '      final decoded = $codecIdent.decode($encodedAction);',
          );
          buf.writeln(
            '      expect($codecIdent.encode(decoded), equals(${encodeDartString(entry.resultContent!)}));',
          );
        case _TestKind.eval:
          buf.writeln(
            '      final actual = $codecIdent.decode($encodedAction$baseArg);',
          );
          buf.writeln(
            '      final expected = $oracleIdent.decode(${encodeDartString(entry.resultContent!)});',
          );
          buf.writeln('      expect($isoFn(actual, expected), isTrue);');
          buf.writeln(
            '      final roundTrip = $codecIdent.decode($codecIdent.encode(actual));',
          );
          buf.writeln('      expect($isoFn(actual, roundTrip), isTrue);');
      }
      buf.writeln('    });');
    }
    buf.writeln('  });');
  }

  if (totalCount != expectedTotal) {
    throw StateError('Expected $expectedTotal total entries, got $totalCount');
  }

  buf.writeln('}');
  return buf.toString();
}

List<_ManifestEntry> _parseManifest({
  required Directory specsRoot,
  required _SuiteSpec suite,
  required _CodecTarget target,
}) {
  final (graph, _, entryTerms) = loadManifestEntries(
    specsRoot,
    suite.relativeManifestPath,
  );
  final results = <_ManifestEntry>[];

  for (final entryTerm in entryTerms) {
    final id = entryTerm.iri.fragment ?? entryTerm.value.split('/').last;
    final rdftType = graph
        .objectsOf(entryTerm, Rdf.type)
        .whereType<IriTerm>()
        .firstWhere(
          (t) => t.value.startsWith(rdftNamespace),
          orElse: () => throw FormatException(
            'Missing rdft:Test* rdf:type on ${entryTerm.value} in '
            '${suite.relativeManifestPath}',
          ),
        );
    final kind = _classifyTestType(rdftType.value, target: target);

    final nameLit = graph
        .objectsOf(entryTerm, mfName)
        .whereType<Literal>()
        .firstOrNull;
    final name = nameLit?.lexicalForm ?? id;

    final actionTerm = graph.objectsOf(entryTerm, mfAction).single as IriTerm;
    final actionIri = actionTerm.value;
    final actionText = readLocalW3cFile(specsRoot, actionIri);

    String? resultText;
    if (kind == _TestKind.positiveC14n || kind == _TestKind.eval) {
      final resultTerm =
          graph.objectsOf(entryTerm, mfResult).singleOrNull as IriTerm?;
      if (resultTerm == null) {
        throw FormatException(
          'Missing mf:result on ${entryTerm.value} in '
          '${suite.relativeManifestPath}',
        );
      }
      resultText = readLocalW3cFile(specsRoot, resultTerm.value);
    }

    results.add(
      _ManifestEntry(
        id: id,
        name: name,
        kind: kind,
        actionIri: actionIri,
        actionContent: actionText,
        resultContent: resultText,
      ),
    );
  }

  return results;
}

_TestKind _classifyTestType(String rdfTypeIri, {required _CodecTarget target}) {
  return switch ((target, rdfTypeIri)) {
    (_CodecTarget.ntriples, '${rdftNamespace}TestNTriplesPositiveSyntax') =>
      _TestKind.positiveSyntax,
    (_CodecTarget.ntriples, '${rdftNamespace}TestNTriplesNegativeSyntax') =>
      _TestKind.negativeSyntax,
    (_CodecTarget.ntriples, '${rdftNamespace}TestNTriplesPositiveC14N') =>
      _TestKind.positiveC14n,
    (_CodecTarget.nquads, '${rdftNamespace}TestNQuadsPositiveSyntax') =>
      _TestKind.positiveSyntax,
    (_CodecTarget.nquads, '${rdftNamespace}TestNQuadsNegativeSyntax') =>
      _TestKind.negativeSyntax,
    (_CodecTarget.nquads, '${rdftNamespace}TestNQuadsPositiveC14N') =>
      _TestKind.positiveC14n,
    (_CodecTarget.turtle, '${rdftNamespace}TestTurtlePositiveSyntax') =>
      _TestKind.positiveSyntax,
    (_CodecTarget.turtle, '${rdftNamespace}TestTurtleNegativeSyntax') =>
      _TestKind.negativeSyntax,
    (_CodecTarget.turtle, '${rdftNamespace}TestTurtleEval') => _TestKind.eval,
    (_CodecTarget.trig, '${rdftNamespace}TestTrigPositiveSyntax') =>
      _TestKind.positiveSyntax,
    (_CodecTarget.trig, '${rdftNamespace}TestTrigNegativeSyntax') =>
      _TestKind.negativeSyntax,
    (_CodecTarget.trig, '${rdftNamespace}TestTrigEval') => _TestKind.eval,
    _ => throw FormatException(
      'Unsupported W3C test type <$rdfTypeIri> for $target',
    ),
  };
}
