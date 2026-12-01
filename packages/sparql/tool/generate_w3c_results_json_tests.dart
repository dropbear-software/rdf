import 'dart:convert';
import 'dart:io';

import '../../rdf_dart/tool/w3c_test_codegen.dart';

final class _SrjFixture {
  /// Normalized POSIX path relative to `specs/rdf-tests-main/sparql/`
  /// (e.g., `'sparql12/lang-basedir/langdir-literal.srj'`).
  final String relativePath;

  /// Parent suite group key (e.g., `'sparql12/lang-basedir'`).
  final String suiteGroup;

  /// Raw UTF-8 `.srj` file contents.
  final String content;

  const _SrjFixture({
    required this.relativePath,
    required this.suiteGroup,
    required this.content,
  });
}

/// Offline generator compiling all 55 official W3C SPARQL 1.1 and SPARQL 1.2
/// Query Results JSON (`.srj`) conformance fixtures under
/// `specs/rdf-tests-main/sparql/` into a hermetic, `dart:io`-free test suite
/// (`test/w3c_results_json_test.dart`) executable across `vm:kernel`,
/// `chrome:dart2js`, and `chrome:dart2wasm`.
void main(List<String> args) {
  final (checkMode, packageDir, specsRoot) = parseArgsAndResolveSpecs(
    args: args,
    scriptUri: Platform.script,
    usageCommand: 'dart run tool/generate_w3c_results_json_tests.dart',
  );

  final sparqlRoot = Directory('${specsRoot.path}/sparql');
  if (!sparqlRoot.existsSync()) {
    throw StateError('Missing W3C SPARQL test root: ${sparqlRoot.path}');
  }

  final rootPrefix = '${sparqlRoot.path.replaceAll(r'\', '/')}/';
  final discoveredFiles = <(String, File)>[];

  for (final entity in sparqlRoot.listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('.srj')) {
      final normalizedFull = entity.path.replaceAll(r'\', '/');
      if (!normalizedFull.startsWith(rootPrefix)) {
        throw StateError(
          'Unexpected .srj path outside $rootPrefix: $normalizedFull',
        );
      }
      final relPath = normalizedFull.substring(rootPrefix.length);
      discoveredFiles.add((relPath, entity));
    }
  }

  // Sort deterministically by normalized POSIX relative path across OSes.
  discoveredFiles.sort((a, b) => a.$1.compareTo(b.$1));

  var jsonRes11Count = 0;
  var aggregates11Count = 0;
  var sparql12Count = 0;
  final fixtures = <_SrjFixture>[];

  for (final (relPath, file) in discoveredFiles) {
    if (relPath.startsWith('sparql11/json-res/')) {
      jsonRes11Count++;
    } else if (relPath.startsWith('sparql11/aggregates/')) {
      aggregates11Count++;
    } else if (relPath.startsWith('sparql12/')) {
      sparql12Count++;
    }
    final lastSlash = relPath.lastIndexOf('/');
    final suiteGroup = lastSlash > 0
        ? relPath.substring(0, lastSlash)
        : relPath;
    final rawText = utf8.decode(file.readAsBytesSync(), allowMalformed: false);
    fixtures.add(
      _SrjFixture(
        relativePath: relPath,
        suiteGroup: suiteGroup,
        content: rawText,
      ),
    );
  }

  if (fixtures.length != 55 ||
      jsonRes11Count != 4 ||
      aggregates11Count != 2 ||
      sparql12Count != 49) {
    throw StateError(
      'Expected exactly 55 W3C .srj fixtures '
      '(4 in sparql11/json-res, 2 in sparql11/aggregates, 49 in sparql12), '
      'found total=${fixtures.length} '
      '(json-res=$jsonRes11Count, aggregates=$aggregates11Count, sparql12=$sparql12Count).',
    );
  }

  final rawSource = _emitTestFile(fixtures);
  final outPath = '${packageDir.path}/test/w3c_results_json_test.dart';

  writeOrCheckGeneratedTargets(
    checkMode: checkMode,
    targets: <({String outPath, String rawSource})>[
      (outPath: outPath, rawSource: rawSource),
    ],
    regenerateCommand: 'cd packages/sparql && dart run tool/generate_w3c_results_json_tests.dart',
    verifySummary:
        'Verified W3C SPARQL JSON Results conformance suite (${fixtures.length} fixtures) is up to date.',
    generateSummary:
        'Generated W3C SPARQL JSON Results conformance suite (${fixtures.length} fixtures) -> $outPath',
  );
}

String _emitTestFile(List<_SrjFixture> fixtures) {
  final buf = StringBuffer()
    ..write(
      buildW3cBsdHeader(
        'dart run tool/generate_w3c_results_json_tests.dart',
        suiteTitle: 'W3C SPARQL 1.1 and SPARQL 1.2 Test Suites',
      ),
    )
    ..writeln()
    ..writeln("import 'dart:convert';")
    ..writeln("import 'dart:typed_data';")
    ..writeln()
    ..writeln("import 'package:rdf_dart/rdf_dart.dart';")
    ..writeln("import 'package:sparql/results_json.dart';")
    ..writeln("import 'package:test/test.dart';")
    ..writeln()
    ..writeln(r'''
/// Verifies structural and RDF term equivalence between [expected] and [actual]
/// while enforcing a document-wide 1-to-1 [BlankNode] bijection across all
/// rows and nested RDF 1.2 [TripleTerm]s.
void _expectBijectionEquivalent(
  SparqlResultsDocument expected,
  SparqlResultsDocument actual,
) {
  expect(actual.links, equals(expected.links));
  expect(actual.version, equals(expected.version));

  switch (expected) {
    case SparqlAskResult(:final value):
      expect(actual, isA<SparqlAskResult>());
      expect((actual as SparqlAskResult).value, equals(value));

    case SparqlSelectResults(:final variables, :final bindings):
      expect(actual, isA<SparqlSelectResults>());
      final actualSelect = actual as SparqlSelectResults;
      expect(actualSelect.variables, equals(variables));
      expect(actualSelect.bindings.length, equals(bindings.length));

      final forwardBnodes = Map<BlankNode, BlankNode>.identity();
      final inverseBnodes = Map<BlankNode, BlankNode>.identity();

      for (var rowIdx = 0; rowIdx < bindings.length; rowIdx++) {
        final expRow = bindings[rowIdx];
        final actRow = actualSelect.bindings[rowIdx];
        expect(
          actRow.keys.toList(),
          equals(expRow.keys.toList()),
          reason: 'Bound variable keys differed at row $rowIdx',
        );
        for (final entry in expRow.entries) {
          final actTerm = actRow[entry.key];
          expect(actTerm, isNotNull);
          _expectTermsBijective(
            entry.value,
            actTerm!,
            forwardBnodes,
            inverseBnodes,
            'row $rowIdx variable ?${entry.key}',
          );
        }
      }
  }
}

void _expectTermsBijective(
  RdfTerm expected,
  RdfTerm actual,
  Map<BlankNode, BlankNode> forwardBnodes,
  Map<BlankNode, BlankNode> inverseBnodes,
  String context,
) {
  var curExp = expected;
  var curAct = actual;
  while (curExp is TripleTerm) {
    expect(
      curAct,
      isA<TripleTerm>(),
      reason: 'Expected TripleTerm at $context, got $curAct',
    );
    final actTriple = (curAct as TripleTerm).triple;
    final expTriple = curExp.triple;
    _expectLeafBijective(
      expTriple.subject,
      actTriple.subject,
      forwardBnodes,
      inverseBnodes,
      '$context.subject',
    );
    expect(
      actTriple.predicate,
      equals(expTriple.predicate),
      reason: 'Predicate mismatch at $context',
    );
    curExp = expTriple.object;
    curAct = actTriple.object;
  }
  expect(
    curAct,
    isNot(isA<TripleTerm>()),
    reason: 'Unexpected TripleTerm at $context',
  );
  _expectLeafBijective(
    curExp,
    curAct,
    forwardBnodes,
    inverseBnodes,
    context,
  );
}

void _expectLeafBijective(
  RdfTerm expected,
  RdfTerm actual,
  Map<BlankNode, BlankNode> forwardBnodes,
  Map<BlankNode, BlankNode> inverseBnodes,
  String context,
) {
  if (expected is BlankNode) {
    expect(
      actual,
      isA<BlankNode>(),
      reason: 'Expected BlankNode at $context, got $actual',
    );
    final actBnode = actual as BlankNode;
    final mapped = forwardBnodes[expected];
    if (mapped != null) {
      expect(
        identical(mapped, actBnode),
        isTrue,
        reason: 'BlankNode co-reference broken in forward map at $context',
      );
      expect(
        identical(inverseBnodes[actBnode], expected),
        isTrue,
        reason: 'BlankNode co-reference broken in inverse map at $context',
      );
      return;
    }
    expect(
      inverseBnodes.containsKey(actBnode),
      isFalse,
      reason: 'Two distinct expected BlankNodes collapsed onto one actual BlankNode at $context',
    );
    forwardBnodes[expected] = actBnode;
    inverseBnodes[actBnode] = expected;
    return;
  }

  expect(actual, equals(expected), reason: 'Term mismatch at $context');
}

SparqlResultsDocument _verifyDecodeAndRoundTrip(String rawSrj) {
  final utf8Bytes = Uint8List.fromList(utf8.encode(rawSrj));
  final decodedUtf8 = sparqlJsonResults.decodeUtf8(utf8Bytes);
  final decodedString = sparqlJsonResults.decode(rawSrj);
  _expectBijectionEquivalent(decodedUtf8, decodedString);

  final reencoded = sparqlJsonResults.encode(decodedUtf8);
  final roundTripped = sparqlJsonResults.decodeUtf8(
    Uint8List.fromList(utf8.encode(reencoded)),
  );
  _expectBijectionEquivalent(decodedUtf8, roundTripped);
  return decodedUtf8;
}
''');

  // Group fixtures by suite directory while preserving deterministic order.
  final grouped = <String, List<_SrjFixture>>{};
  for (final fixture in fixtures) {
    (grouped[fixture.suiteGroup] ??= <_SrjFixture>[]).add(fixture);
  }

  buf.writeln('void main() {');
  for (final entry in grouped.entries) {
    buf.writeln('  group(${encodeDartString('W3C SRJ: ${entry.key}')}, () {');
    for (final fixture in entry.value) {
      final testName = fixture.relativePath.substring(entry.key.length + 1);
      buf
        ..writeln('    test(${encodeDartString(testName)}, () {')
        ..writeln(
          '      final doc = _verifyDecodeAndRoundTrip(${encodeDartString(fixture.content)});',
        );
      _emitRepresentativeAssertions(buf, fixture.relativePath);
      buf.writeln('    });');
    }
    buf.writeln('  });');
  }
  buf.writeln('}');
  return buf.toString();
}

/// Emits explicit [RdfTerm] / boolean assertions on representative W3C SPARQL
/// 1.1 and 1.2 fixtures alongside the universal bijection round-trip check.
void _emitRepresentativeAssertions(StringBuffer buf, String relativePath) {
  switch (relativePath) {
    case 'sparql11/json-res/jsonres01.srj':
      buf.write('''
      final sel = doc as SparqlSelectResults;
      expect(sel.variables, const <String>['s', 'p', 'o']);
      expect(sel.length, 6);
      expect(sel.bindings[0]['s'], IriTerm.parse('http://example.org/s1'));
      expect(sel.bindings[1]['o'], Literal.string('foo'));
      expect(sel.bindings[3]['o'], Literal.integer(4));
      expect(
        sel.bindings[4]['o'],
        Literal.typed('5', IriTerm.parse('http://www.w3.org/2001/XMLSchema#decimal')),
      );
      expect(sel.bindings[5]['o'], isA<BlankNode>());
''');

    case 'sparql11/json-res/jsonres02.srj':
      buf.write('''
      final sel = doc as SparqlSelectResults;
      expect(sel.variables, const <String>['s', 'p', 'o', 'p2', 'o2']);
      expect(sel.length, 6);
      expect(sel.bindings[0]['o2'], Literal.string('foo'));
      expect(sel.bindings[1].isBound('p2'), isFalse);
      expect(sel.bindings[5]['o'], isA<BlankNode>());
''');

    case 'sparql11/json-res/jsonres03.srj':
      buf.write('''
      expect(doc, equals(SparqlAskResult(true)));
''');

    case 'sparql11/json-res/jsonres04.srj':
      buf.write('''
      expect(doc, equals(SparqlAskResult(false)));
''');

    case 'sparql12/lang-basedir/langdir-literal.srj':
      buf.write('''
      final sel = doc as SparqlSelectResults;
      expect(sel.variables, const <String>['v', 'langdir']);
      expect(sel.length, 3);
      expect(sel.bindings[0]['v'], Literal.langString('a', 'en'));
      expect(
        sel.bindings[1]['v'],
        Literal.langString('l', 'en', BaseDirection.ltr),
      );
      expect(
        sel.bindings[2]['v'],
        Literal.langString('r', 'en', BaseDirection.rtl),
      );
''');

    case 'sparql12/eval-triple-terms/results-reifiedtriples-1.srj':
      buf.write('''
      final sel = doc as SparqlSelectResults;
      expect(sel.variables, const <String>['o', 'p', 's']);
      // Row 0 and Row 1 share BlankNode bc_0_df_14_0:
      expect(identical(sel.bindings[0]['s'], sel.bindings[1]['s']), isTrue);
      // Row 2 subject and Row 3 object share BlankNode bc_0_df_14_1:
      expect(identical(sel.bindings[2]['s'], sel.bindings[3]['o']), isTrue);
      // Row 5 subject and Row 6 nested TripleTerm subject share BlankNode bc_0_df_14_2:
      final row6Triple = sel.bindings[6]['o']! as TripleTerm;
      expect(identical(sel.bindings[5]['s'], row6Triple.subject), isTrue);
''');

    case 'sparql12/eval-triple-terms/results-tripleterms-1.srj':
      buf.write('''
      final sel = doc as SparqlSelectResults;
      expect(sel.length, 2);
      final expectedNested = TripleTerm.from(
        IriTerm.parse('http://example/s'),
        IriTerm.parse('http://example/p'),
        TripleTerm.from(
          IriTerm.parse('http://example/x2'),
          IriTerm.parse('http://example/y3'),
          Literal.integer(123),
        ),
      );
      expect(sel.bindings[1]['o'], equals(expectedNested));
''');

    default:
      buf.writeln('      expect(doc, isA<SparqlResultsDocument>());');
  }
}
