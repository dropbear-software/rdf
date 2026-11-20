import 'dart:io';

import 'package:rdf_dart/rdf_dart.dart';

import 'w3c_test_codegen.dart';

const String _generatorCommand =
    'dart run tool/generate_w3c_semantics_tests.dart';

final class _SemanticsSuiteSpec {
  final String outFileName;
  final String groupLabel;
  final String relativeManifestPath;
  final int expectedActiveEntries;
  final int expectedSkippedEntries;

  const _SemanticsSuiteSpec({
    required this.outFileName,
    required this.groupLabel,
    required this.relativeManifestPath,
    required this.expectedActiveEntries,
    required this.expectedSkippedEntries,
  });
}

final class _SemanticsEntry {
  final String id;
  final String name;
  final bool isPositive;
  final String regimeName;
  final List<String> recognizedDatatypeIris;
  final String? deferredDatatypeSkipReason;
  final String actionIri;
  final String actionContent;

  /// `null` when `mf:result false` (unsatisfiability / consistency check).
  final String? resultIri;
  final String? resultContent;

  const _SemanticsEntry({
    required this.id,
    required this.name,
    required this.isPositive,
    required this.regimeName,
    required this.recognizedDatatypeIris,
    required this.deferredDatatypeSkipReason,
    required this.actionIri,
    required this.actionContent,
    required this.resultIri,
    required this.resultContent,
  });
}

const List<_SemanticsSuiteSpec> _suites = <_SemanticsSuiteSpec>[
  _SemanticsSuiteSpec(
    outFileName: 'w3c_rdf12_semantics_test.dart',
    groupLabel: 'W3C RDF 1.2 Semantics Entailment & Consistency',
    relativeManifestPath: 'rdf/rdf12/rdf-semantics/manifest.ttl',
    expectedActiveEntries: 29,
    expectedSkippedEntries: 0,
  ),
  _SemanticsSuiteSpec(
    outFileName: 'w3c_rdf11_mt_test.dart',
    groupLabel: 'W3C RDF 1.1 Model Theory (rdf-mt) Entailment & Consistency',
    relativeManifestPath: 'rdf/rdf11/rdf-mt/manifest.ttl',
    expectedActiveEntries: 48,
    expectedSkippedEntries: 1,
  ),
];

void main(List<String> args) {
  final (checkMode, packageDir, specsRoot) = parseArgsAndResolveSpecs(
    args: args,
    scriptUri: Platform.script,
    usageCommand: _generatorCommand,
  );

  final targets = <({String outPath, String rawSource})>[
    for (final suite in _suites)
      (
        outPath: '${packageDir.path}/test/${suite.outFileName}',
        rawSource: _buildSemanticsSuiteSource(specsRoot, suite),
      ),
  ];

  writeOrCheckGeneratedTargets(
    checkMode: checkMode,
    targets: targets,
    regenerateCommand: _generatorCommand,
    verifySummary:
        'Verified 77 W3C RDF 1.2 Semantics (29: 29 active + 0 skipped) and '
        'RDF 1.1 rdf-mt (48: 47 active + 1 skipped) tests match '
        'specs/rdf-tests-main.',
    generateSummary:
        'Generated 77 W3C semantics conformance tests across '
        'w3c_rdf12_semantics_test.dart (29 active + 0 skipped) and '
        'w3c_rdf11_mt_test.dart (47 active + 1 skipped).',
  );
}

String _buildSemanticsSuiteSource(
  Directory specsRoot,
  _SemanticsSuiteSpec suite,
) {
  final entries = _parseSemanticsManifest(specsRoot, suite);
  if (entries.length != suite.expectedActiveEntries) {
    throw StateError(
      'Expected ${suite.expectedActiveEntries} active entries in '
      '${suite.relativeManifestPath}, found ${entries.length}.',
    );
  }
  final skippedCount = entries
      .where((e) => e.deferredDatatypeSkipReason != null)
      .length;
  if (skippedCount != suite.expectedSkippedEntries) {
    throw StateError(
      'Expected ${suite.expectedSkippedEntries} skipped optional-datatype '
      'entries in ${suite.relativeManifestPath}, found $skippedCount.',
    );
  }

  final usesNTriples = entries.any(
    (e) =>
        e.deferredDatatypeSkipReason == null &&
        (_isNTriplesPath(e.actionIri) ||
            (e.resultIri != null && _isNTriplesPath(e.resultIri!))),
  );
  final usesTurtle = entries.any(
    (e) =>
        e.deferredDatatypeSkipReason == null &&
        (!_isNTriplesPath(e.actionIri) ||
            (e.resultIri != null && !_isNTriplesPath(e.resultIri!))),
  );

  final buf = StringBuffer()
    ..write(buildW3cBsdHeader(_generatorCommand))
    ..writeln();
  if (usesNTriples) {
    buf.writeln("import 'package:rdf_dart/ntriples.dart';");
  }
  buf
    ..writeln("import 'package:rdf_dart/rdf_dart.dart';")
    ..writeln("import 'package:rdf_dart/reasoner.dart';");
  if (usesTurtle) {
    buf.writeln("import 'package:rdf_dart/turtle.dart';");
  }
  buf
    ..writeln("import 'package:test/test.dart';")
    ..writeln()
    ..writeln('void main() {')
    ..writeln('  group(${encodeDartString(suite.groupLabel)}, () {');

  for (final entry in entries) {
    final label = '${entry.id}: ${entry.name}';
    if (entry.deferredDatatypeSkipReason != null) {
      buf.writeln(
        '    test(${encodeDartString(label)}, () {}, '
        'skip: ${encodeDartString(entry.deferredDatatypeSkipReason!)});',
      );
      continue;
    }

    buf.writeln('    test(${encodeDartString(label)}, () {');
    final reasonerExpr = _emitReasonerExpr(
      entry.regimeName,
      entry.recognizedDatatypeIris,
    );
    buf.writeln('      final reasoner = $reasonerExpr;');
    buf.writeln(
      '      final premise = ${_emitGraphDecodeExpr(entry.actionIri, entry.actionContent)};',
    );

    if (entry.resultIri == null) {
      // `mf:result false`:
      // - PositiveEntailmentTest to `false` => premise is inconsistent (`isFalse`).
      // - NegativeEntailmentTest to `false` => premise is consistent (`isTrue`).
      final expectedConsistency = entry.isPositive ? 'isFalse' : 'isTrue';
      buf.writeln(
        '      expect(reasoner.isConsistent(premise), $expectedConsistency);',
      );
    } else {
      buf.writeln(
        '      final conclusion = ${_emitGraphDecodeExpr(entry.resultIri!, entry.resultContent!)};',
      );
      final expectedEntailment = entry.isPositive ? 'isTrue' : 'isFalse';
      buf.writeln(
        '      expect(reasoner.entails(premise, conclusion), $expectedEntailment);',
      );
    }
    buf.writeln('    });');
  }

  buf
    ..writeln('  });')
    ..writeln('}');
  return buf.toString();
}

List<_SemanticsEntry> _parseSemanticsManifest(
  Directory specsRoot,
  _SemanticsSuiteSpec suite,
) {
  final (graph, _, entryTerms) = loadManifestEntries(
    specsRoot,
    suite.relativeManifestPath,
  );
  final entries = <_SemanticsEntry>[];

  for (final entryTerm in entryTerms) {
    final id = entryTerm.iri.fragment ?? entryTerm.value.split('/').last;
    final types = graph
        .objectsOf(entryTerm, Rdf.type)
        .whereType<IriTerm>()
        .map((t) => t.value)
        .toSet();
    final isPos = types.contains(mfPositiveEntailmentTest.value);
    final isNeg = types.contains(mfNegativeEntailmentTest.value);
    if (isPos == isNeg) {
      throw FormatException(
        'Expected exactly one of mf:PositiveEntailmentTest / '
        'mf:NegativeEntailmentTest on ${entryTerm.value}',
      );
    }

    final nameLit = graph
        .objectsOf(entryTerm, mfName)
        .whereType<Literal>()
        .firstOrNull;
    final name = nameLit?.lexicalForm ?? id;

    final regimeLit =
        graph.objectsOf(entryTerm, mfEntailmentRegime).single as Literal;
    final regimeName = regimeLit.lexicalForm;

    final dtHeads = graph
        .objectsOf(entryTerm, mfRecognizedDatatypes)
        .toList(growable: false);
    final dtIris = dtHeads.isEmpty
        ? const <String>[]
        : readRdfList(
            graph,
            dtHeads.single,
          ).map((t) => (t as IriTerm).value).toList(growable: false);

    String? deferredSkip;
    for (final dtIri in dtIris) {
      if (dtIri == RdfIris.xmlLiteral || dtIri == RdfIris.html) {
        deferredSkip = 'Requires optional datatype <$dtIri> (not supported)';
        break;
      }
    }

    final actionTerm = graph.objectsOf(entryTerm, mfAction).single as IriTerm;
    final actionIri = actionTerm.value;
    final actionContent = readLocalW3cFile(specsRoot, actionIri);

    final resultTerm = graph.objectsOf(entryTerm, mfResult).single;
    String? resultIri;
    String? resultContent;
    if (resultTerm is Literal) {
      if (resultTerm != Literal.boolean(false)) {
        throw FormatException(
          'Unexpected literal mf:result $resultTerm on ${entryTerm.value}',
        );
      }
    } else if (resultTerm is IriTerm) {
      resultIri = resultTerm.value;
      resultContent = readLocalW3cFile(specsRoot, resultIri);
    } else {
      throw FormatException(
        'Unsupported mf:result $resultTerm on ${entryTerm.value}',
      );
    }

    entries.add(
      _SemanticsEntry(
        id: id,
        name: name,
        isPositive: isPos,
        regimeName: regimeName,
        recognizedDatatypeIris: dtIris,
        deferredDatatypeSkipReason: deferredSkip,
        actionIri: actionIri,
        actionContent: actionContent,
        resultIri: resultIri,
        resultContent: resultContent,
      ),
    );
  }

  return entries;
}

bool _isNTriplesPath(String iri) => iri.endsWith('.nt');

String _emitGraphDecodeExpr(String fileIri, String content) {
  final encodedContent = encodeDartString(content);
  if (_isNTriplesPath(fileIri)) {
    return 'ntriples.decode($encodedContent)';
  }
  return 'turtle.decode($encodedContent, baseIri: Iri.parse(${encodeDartString(fileIri)}))';
}

String _emitReasonerExpr(String regimeName, List<String> dtIris) {
  final dtExprs = dtIris.map(_emitDatatypeExpr).join(', ');
  return switch (regimeName) {
    'simple' =>
      dtIris.isEmpty
          ? 'const RdfReasoner.simple()'
          : 'RdfReasoner.d(<RdfDatatype>[$dtExprs])',
    'RDF' =>
      dtIris.isEmpty
          ? 'RdfReasoner.rdf()'
          : 'RdfReasoner.rdf(datatypes: <RdfDatatype>[$dtExprs])',
    'RDFS' =>
      dtIris.isEmpty
          ? 'RdfReasoner.rdfs()'
          : 'RdfReasoner.rdfs(datatypes: <RdfDatatype>[$dtExprs])',
    _ => throw FormatException('Unsupported mf:entailmentRegime "$regimeName"'),
  };
}

String _emitDatatypeExpr(String dtIri) {
  if (dtIri == RdfIris.langString) {
    return 'RdfDatatype.langString';
  }
  if (dtIri == RdfIris.dirLangString) {
    return 'RdfDatatype.dirLangString';
  }
  if (dtIri == RdfIris.json) {
    return 'RdfDatatype.json';
  }
  final xsdDt = XsdDatatypes.byIri(dtIri);
  if (xsdDt == null) {
    throw FormatException('Unsupported datatype IRI <$dtIri> in W3C manifest');
  }
  final fieldName = switch (xsdDt.localName) {
    'NMTOKEN' => 'nmToken',
    'Name' => 'name',
    'NCName' => 'ncName',
    'anyURI' => 'anyUri',
    final other => other,
  };
  return 'RdfDatatype.xsd(XsdDatatypes.$fieldName)';
}
