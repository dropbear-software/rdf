import 'dart:collection';

import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:shacl/shacl.dart';
import 'package:shacl/src/model/shacl_ast.dart' show copyBlankNodeCbd;
import 'package:test/test.dart';

const String _mfNs =
    'http://www.w3.org/2001/sw/DataAccess/tests/test-manifest#';
const String _shtNs = 'http://www.w3.org/ns/shacl-test#';
const String _shtScopePrefix = '${_shtNs}scope-';

final IriTerm _mfManifest = IriTerm.parse('${_mfNs}Manifest');
final IriTerm _mfEntries = IriTerm.parse('${_mfNs}entries');
final IriTerm _mfInclude = IriTerm.parse('${_mfNs}include');
final IriTerm _mfAction = IriTerm.parse('${_mfNs}action');
final IriTerm _mfResult = IriTerm.parse('${_mfNs}result');

final IriTerm _shtNodeExpr = IriTerm.parse('${_shtNs}nodeExpr');
final IriTerm _shtFocusNode = IriTerm.parse('${_shtNs}focusNode');
final IriTerm _shtDataGraph = IriTerm.parse('${_shtNs}dataGraph');
final IriTerm _shtShapesGraph = IriTerm.parse('${_shtNs}shapesGraph');
final IriTerm _shtIgnoreOrder = IriTerm.parse('${_shtNs}ignoreOrder');
final IriTerm _shtFailure = IriTerm.parse('${_shtNs}Failure');

final Set<IriTerm> _kPathAndListPredicates = <IriTerm>{
  Rdf.first,
  Rdf.rest,
  Shacl.alternativePath,
  Shacl.inversePath,
  Shacl.zeroOrMorePath,
  Shacl.oneOrMorePath,
  Shacl.zeroOrOnePath,
};

final Set<IriTerm> _kInputIdentityPredicates = <IriTerm>{
  Shacl.focusNode,
  Shacl.value,
  Shacl.sourceShape,
};

/// Executes a single W3C SHACL 1.2 `sht:Core` `sht:Validate` test case across
/// VM, `dart2js`, and `dart2wasm` without `dart:io`.
void runW3cShaclCoreValidateTest({
  required Map<String, String> fixtures,
  required String manifestIri,
  required String entryIri,
  required String shapesGraphIri,
  required String dataGraphIri,
}) {
  // 1. Decode each unique URI once and share the unmodifiable Graph instance
  // whenever manifest, shapesGraph, and/or dataGraph resolve to `<>`.
  final decodedByUri = <String, Graph>{};
  Graph getGraph(String uri) => decodedByUri.putIfAbsent(uri, () {
    final src = fixtures[uri];
    if (src == null) {
      throw StateError('Missing inlined W3C fixture for <$uri>.');
    }
    return turtle.decode(src, baseIri: Iri.parse(uri)).asUnmodifiable();
  });

  final manifestGraph = getGraph(manifestIri);
  final shapesGraph = getGraph(shapesGraphIri);
  final dataGraph = getGraph(dataGraphIri);

  final entryTerm = IriTerm.parse(entryIri);
  final expectedReportRoot =
      manifestGraph.objectsOf(entryTerm, _mfResult).single as RdfSubject;

  // 2. Extract rooted expected ValidationReport subgraph and derive
  // ValidationOptions from mf:result assertions.
  final expectedSubgraph = _extractRootedReportSubgraph(
    manifestGraph,
    expectedReportRoot,
    keepResultMessages: true,
  );

  final disallowObjs = expectedSubgraph
      .objectsOf(expectedReportRoot, Shacl.conformanceDisallows)
      .toList();
  final Set<ShaclSeverity>? conformanceDisallows = disallowObjs.isEmpty
      ? null
      : <ShaclSeverity>{
          for (final o in disallowObjs) ShaclSeverity.custom(o as IriTerm),
        };

  final includeDetails = expectedSubgraph
      .match(predicate: Shacl.detail)
      .isNotEmpty;
  final includeAssignments =
      expectedSubgraph.match(predicate: Shacl.nodeAssignmentCount).isNotEmpty ||
      expectedSubgraph.match(predicate: Shacl.assignment).isNotEmpty;
  final includeWellFormed = expectedSubgraph
      .match(predicate: Shacl.shapesGraphWellFormed)
      .isNotEmpty;
  final expectResultMessages = expectedSubgraph
      .match(predicate: Shacl.resultMessage)
      .isNotEmpty;

  final options = ValidationOptions(
    conformanceDisallows: conformanceDisallows,
    includeDetails: includeDetails,
    includeShapeAssignments: includeAssignments,
    includeShapesGraphWellFormed: includeWellFormed,
  );

  final compiled = ShapesGraph.compile(shapesGraph);
  final report = compiled.validate(dataGraph, options: options);
  final quickConforms = compiled.conforms(dataGraph, options: options);
  expect(
    quickConforms,
    equals(report.conforms),
    reason: 'ShapesGraph.conforms() must match ValidationReport.conforms.',
  );

  final actualFullGraph = report.toGraph();
  final actualReportRoot = actualFullGraph
      .match(predicate: Rdf.type, object: Shacl.classValidationReport)
      .single
      .subject;
  final actualSubgraph = _extractRootedReportSubgraph(
    actualFullGraph,
    actualReportRoot,
    keepResultMessages: expectResultMessages,
  );

  // 3. Partition `manifestOwnedTriples` from non-manifest input triples so
  // `sharedInputBlankNodes` preserves shared input BlankNodes on `<>` tests
  // (`personexample.ttl`, `nodeKind-001.ttl`) while keeping structural report
  // and path BlankNodes existential.
  final manifestOwnedTriples = _collectManifestOwnedTriples(manifestGraph);
  final sharedInputBlankNodes = <BlankNode>{};
  if (identical(shapesGraph, manifestGraph)) {
    _collectBlankNodesFromTriples(
      shapesGraph.triples.difference(manifestOwnedTriples),
      sharedInputBlankNodes,
    );
  }
  if (identical(dataGraph, manifestGraph)) {
    _collectBlankNodesFromTriples(
      dataGraph.triples.difference(manifestOwnedTriples),
      sharedInputBlankNodes,
    );
  }

  final skolemMap = <BlankNode, IriTerm>{};
  var skolemCounter = 0;
  for (final b in sharedInputBlankNodes) {
    skolemMap[b] = IriTerm.parse(
      'urn:w3c-shacl-shared-bnode:${skolemCounter++}',
    );
  }

  final skolemizedActual = _skolemizeReportIdentitySlots(
    actualSubgraph,
    skolemMap,
  );
  final skolemizedExpected = _skolemizeReportIdentitySlots(
    expectedSubgraph,
    skolemMap,
  );

  final matches = areGraphsIsomorphic(skolemizedActual, skolemizedExpected);
  if (!matches) {
    fail(
      _formatReportDiff(
        entryIri: entryIri,
        actualSubgraph: actualSubgraph,
        actualReportRoot: actualReportRoot,
        expectedSubgraph: expectedSubgraph,
        expectedReportRoot: expectedReportRoot,
      ),
    );
  }
}

/// Extracts the rooted `sh:ValidationReport` subgraph starting at [reportRoot],
/// traversing `sh:result`, `sh:detail`, `sh:assignment`, and blank-node
/// `sh:resultPath` structures without traversing outgoing triples of
/// `sh:focusNode`, `sh:value`, or `sh:sourceShape`.
Graph _extractRootedReportSubgraph(
  Graph source,
  RdfSubject reportRoot, {
  required bool keepResultMessages,
}) {
  final out = InMemoryGraph();
  final resultQueue = Queue<RdfSubject>();
  final visitedResults = <RdfSubject>{};
  final assignmentQueue = Queue<RdfSubject>();
  final visitedAssignments = <RdfSubject>{};
  final pathQueue = Queue<BlankNode>();
  final visitedPaths = <BlankNode>{};

  for (final t in source.match(subject: reportRoot)) {
    out.add(t);
    final obj = t.object;
    if (t.predicate == Shacl.result && obj is RdfSubject) {
      if (visitedResults.add(obj)) {
        resultQueue.addLast(obj);
      }
    } else if (t.predicate == Shacl.assignment && obj is RdfSubject) {
      if (visitedAssignments.add(obj)) {
        assignmentQueue.addLast(obj);
      }
    }
  }

  while (assignmentQueue.isNotEmpty) {
    final aNode = assignmentQueue.removeFirst();
    for (final t in source.match(subject: aNode)) {
      out.add(t);
    }
  }

  while (resultQueue.isNotEmpty) {
    final rNode = resultQueue.removeFirst();
    for (final t in source.match(subject: rNode)) {
      if (t.predicate == Shacl.resultMessage && !keepResultMessages) {
        continue;
      }
      out.add(t);
      final obj = t.object;
      if (t.predicate == Shacl.detail && obj is RdfSubject) {
        if (visitedResults.add(obj)) {
          resultQueue.addLast(obj);
        }
      } else if (t.predicate == Shacl.resultPath && obj is BlankNode) {
        if (visitedPaths.add(obj)) {
          pathQueue.addLast(obj);
        }
      } else if (t.predicate == Shacl.sourceConstraint && obj is BlankNode) {
        copyBlankNodeCbd(source, obj, out);
      }
    }
  }

  while (pathQueue.isNotEmpty) {
    final pNode = pathQueue.removeFirst();
    for (final t in source.match(subject: pNode)) {
      if (_kPathAndListPredicates.contains(t.predicate)) {
        out.add(t);
        final obj = t.object;
        if (obj is BlankNode && visitedPaths.add(obj)) {
          pathQueue.addLast(obj);
        }
      }
    }
  }

  return out;
}

Set<Triple> _collectManifestOwnedTriples(Graph manifestGraph) {
  final owned = <Triple>{};

  void collectRdfListCells(RdfTerm head, List<RdfTerm> outMembers) {
    var cur = head;
    final seen = <RdfSubject>{};
    while (cur is RdfSubject && cur != Rdf.nil && seen.add(cur)) {
      for (final t in manifestGraph.match(subject: cur)) {
        if (t.predicate == Rdf.first || t.predicate == Rdf.rest) {
          owned.add(t);
          if (t.predicate == Rdf.first) {
            outMembers.add(t.object);
          }
        }
      }
      final rests = manifestGraph.objectsOf(cur, Rdf.rest);
      if (rests.length != 1) {
        break;
      }
      cur = rests.single;
    }
  }

  for (final mt in manifestGraph.match(
    predicate: Rdf.type,
    object: _mfManifest,
  )) {
    final manifestSubj = mt.subject;
    for (final t in manifestGraph.match(subject: manifestSubj)) {
      owned.add(t);
      if (t.predicate == _mfInclude && t.object is BlankNode) {
        collectRdfListCells(t.object, <RdfTerm>[]);
      } else if (t.predicate == _mfEntries) {
        final entries = <RdfTerm>[];
        collectRdfListCells(t.object, entries);
        for (final entry in entries) {
          if (entry is! RdfSubject) {
            continue;
          }
          for (final et in manifestGraph.match(subject: entry)) {
            owned.add(et);
            if (et.predicate == _mfAction && et.object is RdfSubject) {
              owned.addAll(
                manifestGraph.match(subject: et.object as RdfSubject),
              );
            } else if (et.predicate == _mfResult && et.object is RdfSubject) {
              final expectedReport = _extractRootedReportSubgraph(
                manifestGraph,
                et.object as RdfSubject,
                keepResultMessages: true,
              );
              owned.addAll(expectedReport.triples);
            }
          }
        }
      }
    }
  }

  return owned;
}

void _collectBlankNodesFromTriples(
  Iterable<Triple> triples,
  Set<BlankNode> out,
) {
  for (final t in triples) {
    _collectBlankNodesFromTerm(t.subject, out);
    _collectBlankNodesFromTerm(t.object, out);
  }
}

void _collectBlankNodesFromTerm(RdfTerm rootTerm, Set<BlankNode> out) {
  final stack = <RdfTerm>[rootTerm];
  while (stack.isNotEmpty) {
    final cur = stack.removeLast();
    if (cur is BlankNode) {
      out.add(cur);
    } else if (cur is TripleTerm) {
      stack
        ..add(cur.subject)
        ..add(cur.object);
    }
  }
}

Graph _skolemizeReportIdentitySlots(
  Graph reportSubgraph,
  Map<BlankNode, IriTerm> skolemMap,
) {
  if (skolemMap.isEmpty) {
    return reportSubgraph;
  }
  final out = InMemoryGraph();
  for (final t in reportSubgraph.triples) {
    if (_kInputIdentityPredicates.contains(t.predicate)) {
      out.add(
        Triple(t.subject, t.predicate, _skolemizeTerm(t.object, skolemMap)),
      );
    } else {
      out.add(t);
    }
  }
  return out;
}

RdfTerm _skolemizeTerm(RdfTerm term, Map<BlankNode, IriTerm> skolemMap) {
  if (term is BlankNode) {
    return skolemMap[term] ?? term;
  }
  if (term is TripleTerm) {
    final newSubj = _skolemizeTerm(term.subject, skolemMap) as RdfSubject;
    final newObj = _skolemizeTerm(term.object, skolemMap);
    return TripleTerm.from(newSubj, term.predicate, newObj);
  }
  return term;
}

String _formatReportDiff({
  required String entryIri,
  required Graph actualSubgraph,
  required RdfSubject actualReportRoot,
  required Graph expectedSubgraph,
  required RdfSubject expectedReportRoot,
}) {
  List<String> summarizeResults(Graph g, RdfSubject root) {
    final lines = <String>[];
    for (final resObj in g.objectsOf(root, Shacl.result)) {
      if (resObj is! RdfSubject) {
        continue;
      }
      final focus = g.objectsOf(resObj, Shacl.focusNode).firstOrNull;
      final path = g.objectsOf(resObj, Shacl.resultPath).firstOrNull;
      final val = g.objectsOf(resObj, Shacl.value).firstOrNull;
      final shape = g.objectsOf(resObj, Shacl.sourceShape).firstOrNull;
      final comp = g
          .objectsOf(resObj, Shacl.sourceConstraintComponent)
          .firstOrNull;
      final sc = g.objectsOf(resObj, Shacl.sourceConstraint).firstOrNull;
      final sev = g.objectsOf(resObj, Shacl.resultSeverity).firstOrNull;
      lines.add(
        'Result(sev: $sev, comp: $comp, sc: $sc, focus: $focus, path: $path, '
        'value: $val, shape: $shape)',
      );
    }
    lines.sort();
    return lines;
  }

  final actConforms = actualSubgraph
      .objectsOf(actualReportRoot, Shacl.conforms)
      .firstOrNull;
  final expConforms = expectedSubgraph
      .objectsOf(expectedReportRoot, Shacl.conforms)
      .firstOrNull;

  final actualRows = summarizeResults(actualSubgraph, actualReportRoot);
  final expectedRows = summarizeResults(expectedSubgraph, expectedReportRoot);

  final remainingActual = List<String>.of(actualRows);
  final missing = <String>[];
  for (final exp in expectedRows) {
    final idx = remainingActual.indexOf(exp);
    if (idx >= 0) {
      remainingActual.removeAt(idx);
    } else {
      missing.add(exp);
    }
  }

  final buf = StringBuffer()
    ..writeln('W3C SHACL report mismatch for <$entryIri>:')
    ..writeln(
      '  expected conforms: $expConforms (${expectedRows.length} results)',
    )
    ..writeln(
      '  actual conforms:   $actConforms (${actualRows.length} results)',
    );
  if (missing.isNotEmpty) {
    buf.writeln('  missing expected results (${missing.length}):');
    for (final m in missing) {
      buf.writeln('    - $m');
    }
  }
  if (remainingActual.isNotEmpty) {
    buf.writeln('  unexpected actual results (${remainingActual.length}):');
    for (final u in remainingActual) {
      buf.writeln('    + $u');
    }
  }
  return buf.toString();
}

/// Executes a single W3C SHACL 1.2 `sht:NodeExpr` `sht:EvalNodeExpr` test case
/// across VM, `dart2js`, and `dart2wasm` without `dart:io`.
void runW3cShaclEvalNodeExprTest({
  required Map<String, String> fixtures,
  required String manifestIri,
  required String entryIri,
}) {
  final decodedByUri = <String, Graph>{};
  Graph getGraph(String uri) => decodedByUri.putIfAbsent(uri, () {
    final src = fixtures[uri];
    if (src == null) {
      throw StateError('Missing inlined W3C fixture for <$uri>.');
    }
    return turtle.decode(src, baseIri: Iri.parse(uri)).asUnmodifiable();
  });

  final manifestGraph = getGraph(manifestIri);
  final entryTerm = IriTerm.parse(entryIri);
  final actionNode =
      manifestGraph.objectsOf(entryTerm, _mfAction).single as RdfSubject;
  final nodeExpr = manifestGraph.objectsOf(actionNode, _shtNodeExpr).single;
  final focusNode = manifestGraph
      .objectsOf(actionNode, _shtFocusNode)
      .firstOrNull;

  final dataGraphTerm =
      manifestGraph.objectsOf(actionNode, _shtDataGraph).firstOrNull
          as IriTerm?;
  final shapesGraphTerm =
      manifestGraph.objectsOf(actionNode, _shtShapesGraph).firstOrNull
          as IriTerm?;

  final focusGraph = dataGraphTerm != null
      ? getGraph(dataGraphTerm.value)
      : manifestGraph;
  final explicitShapesGraph = shapesGraphTerm != null
      ? ShapesGraph.compile(getGraph(shapesGraphTerm.value))
      : null;

  final ignoreOrder =
      manifestGraph.objectsOf(actionNode, _shtIgnoreOrder).firstOrNull ==
      Literal.boolean(true);

  final scope = <String, RdfTerm>{};
  for (final t in manifestGraph.match(subject: actionNode)) {
    final predVal = t.predicate.value;
    if (predVal.startsWith(_shtScopePrefix)) {
      scope[predVal.substring(_shtScopePrefix.length)] = t.object;
    }
  }

  final resultObj = manifestGraph.objectsOf(entryTerm, _mfResult).single;
  final evalOptions = ValidationOptions(baseIri: Iri.parse(manifestIri));

  List<RdfTerm> runEval() => ShapesGraph.evaluateNodeExpression(
    focusGraph,
    nodeExpr,
    expressionGraph: manifestGraph,
    shapesGraph: explicitShapesGraph,
    focusNode: focusNode,
    scope: scope,
    validationOptions: evalOptions,
  );

  if (resultObj == _shtFailure) {
    expect(
      runEval,
      throwsA(isA<ShaclEvaluationFailureException>()),
      reason: 'Expected sht:Failure for <$entryIri>.',
    );
    return;
  }

  final expected = _readExpectedRdfList(manifestGraph, resultObj);
  final actual = runEval();

  if (actual.length != expected.length) {
    fail(
      'W3C sht:EvalNodeExpr length mismatch for <$entryIri>:\n'
      '  expected (${expected.length}): $expected\n'
      '  actual   (${actual.length}): $actual',
    );
  }

  if (!ignoreOrder) {
    for (var i = 0; i < expected.length; i++) {
      if (!_w3cEvalTermsMatch(actual[i], expected[i])) {
        fail(
          'W3C sht:EvalNodeExpr mismatch at index $i for <$entryIri>:\n'
          '  expected: ${expected[i]} (full: $expected)\n'
          '  actual:   ${actual[i]} (full: $actual)',
        );
      }
    }
    return;
  }

  final matchedExpected = List<bool>.filled(expected.length, false);
  for (final actTerm in actual) {
    var found = false;
    for (var j = 0; j < expected.length; j++) {
      if (!matchedExpected[j] && _w3cEvalTermsMatch(actTerm, expected[j])) {
        matchedExpected[j] = true;
        found = true;
        break;
      }
    }
    if (!found) {
      fail(
        'W3C sht:EvalNodeExpr unordered mismatch for <$entryIri>:\n'
        '  unmatched actual term: $actTerm\n'
        '  expected multiset: $expected\n'
        '  actual multiset:   $actual',
      );
    }
  }
}

List<RdfTerm> _readExpectedRdfList(Graph g, RdfTerm head) {
  final out = <RdfTerm>[];
  var cursor = head;
  while (cursor != Rdf.nil) {
    final cell = cursor as RdfSubject;
    out.add(g.objectsOf(cell, Rdf.first).single);
    cursor = g.objectsOf(cell, Rdf.rest).single;
  }
  return out;
}

/// Compares [actual] and [expected] using `XsdDecimal` value equality strictly
/// when both terms are well-typed `xsd:decimal` literals (bridging Apache
/// Jena's XSD 1.0 `.0` / `"00"^^xsd:decimal` formatting in `sum.ttl`,
/// `divide.ttl`, `floor.ttl`, `ceil.ttl`, `round.ttl`, and `seconds.ttl`), and
/// strict `RdfTerm ==` otherwise.
bool _w3cEvalTermsMatch(RdfTerm actual, RdfTerm expected) {
  if (actual is Literal &&
      expected is Literal &&
      actual.language == null &&
      expected.language == null &&
      actual.datatype == Xsd.decimal &&
      expected.datatype == Xsd.decimal) {
    final da = XsdDecimal.tryParse(actual.lexicalForm);
    final de = XsdDecimal.tryParse(expected.lexicalForm);
    if (da != null && de != null) {
      return da == de;
    }
  }
  return actual == expected;
}
