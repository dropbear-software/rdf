import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart' show RdfDatatype;
import 'package:shacl/entailment.dart';
import 'package:shacl/shacl.dart';
import 'package:test/test.dart';

IriTerm _ex(String local) => IriTerm.parse('http://example.org/$local');

Graph _graph(Iterable<Triple> triples) => InMemoryGraph(triples);

RdfSubject _addList(Graph g, List<RdfTerm> items) {
  if (items.isEmpty) {
    return Rdf.nil;
  }
  final cells = List<BlankNode>.generate(items.length, (_) => BlankNode());
  for (var i = 0; i < items.length; i++) {
    g.add(Triple(cells[i], Rdf.first, items[i]));
    g.add(
      Triple(cells[i], Rdf.rest, i + 1 < items.length ? cells[i + 1] : Rdf.nil),
    );
  }
  return cells.first;
}

void main() {
  group('O(1)-stack recursion, diamonds, cycle propagation & quotas', () {
    test(
      'executes >= 2,000-depth shape chains and SHACL-lists in O(1) call-stack '
      'space and enforces maxActiveRecursionDepth and maxListLength',
      () {
        const depth = 2050;
        final sg = _graph(<Triple>[
          Triple(_ex('S0'), Shacl.targetNode, Literal.integer(42)),
        ]);
        for (var i = 0; i < depth; i++) {
          sg
            ..add(Triple(_ex('S$i'), Rdf.type, Shacl.classNodeShape))
            ..add(Triple(_ex('S$i'), Shacl.node, _ex('S${i + 1}')));
        }
        sg
          ..add(Triple(_ex('S$depth'), Rdf.type, Shacl.classNodeShape))
          ..add(Triple(_ex('S$depth'), Shacl.datatype, Xsd.integer));

        final compiled = ShapesGraph.compile(
          sg,
          options: CompileOptions(quotas: ShaclQuotas(maxCompileDepth: 2200)),
        );
        final dg = _graph(const <Triple>[]);

        // Default maxActiveRecursionDepth (512) aborts cleanly with ShaclQuotaException.
        expect(
          () => compiled.validate(dg),
          throwsA(
            isA<ShaclQuotaException>().having(
              (e) => e.kind,
              'kind',
              ShaclQuotaKind.maxActiveRecursionDepth,
            ),
          ),
        );

        // Raised maxActiveRecursionDepth completes all 2,051 nested frames on VM, JS, and Wasm.
        final deepOpts = ValidationOptions(
          quotas: ShaclQuotas(maxActiveRecursionDepth: 2200),
        );
        expect(compiled.conforms(dg, options: deepOpts), isTrue);
        expect(compiled.validate(dg, options: deepOpts).conforms, isTrue);

        // >= 2,000-element runtime SHACL-list validated by sh:memberShape and sh:uniqueMembers.
        final listSg = _graph(<Triple>[
          Triple(_ex('ItemShape'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('ItemShape'), Shacl.datatype, Xsd.integer),
          Triple(_ex('ListShape'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('ListShape'), Shacl.targetNode, _ex('head')),
          Triple(_ex('ListShape'), Shacl.memberShape, _ex('ItemShape')),
          Triple(_ex('ListShape'), Shacl.uniqueMembers, Literal.boolean(true)),
        ]);
        final compiledListSg = ShapesGraph.compile(listSg);

        final listDg = _graph(const <Triple>[]);
        final items = List<RdfTerm>.generate(2050, Literal.integer);
        final bHead = _addList(listDg, items);
        // Alias `_ex('head')` as the list head cell.
        final firstObj = listDg.objectsOf(bHead, Rdf.first).single;
        final restObj = listDg.objectsOf(bHead, Rdf.rest).single;
        listDg
          ..add(Triple(_ex('head'), Rdf.first, firstObj))
          ..add(Triple(_ex('head'), Rdf.rest, restObj));

        expect(
          () => compiledListSg.validate(
            listDg,
            options: ValidationOptions(quotas: ShaclQuotas(maxListLength: 500)),
          ),
          throwsA(
            isA<ShaclQuotaException>().having(
              (e) => e.kind,
              'kind',
              ShaclQuotaKind.maxListLength,
            ),
          ),
        );
        expect(compiledListSg.validate(listDg).conforms, isTrue);
      },
    );

    test('450-deep linear sh:node chain with includeDetails: true charges exact '
        'subtreeSize without O(D^2) overcounting', () {
      const depth = 450;
      final sg = _graph(<Triple>[
        Triple(_ex('L0'), Shacl.targetNode, Literal.string('not-an-int')),
      ]);
      for (var i = 0; i < depth; i++) {
        sg
          ..add(Triple(_ex('L$i'), Rdf.type, Shacl.classNodeShape))
          ..add(Triple(_ex('L$i'), Shacl.node, _ex('L${i + 1}')));
      }
      sg
        ..add(Triple(_ex('L$depth'), Rdf.type, Shacl.classNodeShape))
        ..add(Triple(_ex('L$depth'), Shacl.datatype, Xsd.integer));

      final compiled = ShapesGraph.compile(
        sg,
        options: CompileOptions(quotas: ShaclQuotas(maxCompileDepth: 500)),
      );
      // Note: 451 * 452 / 2 = 101,926 > default maxValidationResults (100,000),
      // so naive O(D^2) intermediate charging would falsely breach 100,000!
      final report = compiled.validate(
        _graph(const <Triple>[]),
        options: const ValidationOptions(includeDetails: true),
      );
      expect(report.conforms, isFalse);
      expect(report.results, hasLength(1));

      var count = 0;
      ValidationResult? cur = report.results.single;
      while (cur != null) {
        count++;
        cur = cur.details.isEmpty ? null : cur.details.single;
      }
      // L0 (sh:node) -> L1 (sh:node) -> ... -> L449 (sh:node) -> L450 (sh:datatype) = 451 nodes.
      expect(count, equals(depth + 1));
    });

    test('30-level acyclic diamond conforms in linear time and aborts failing '
        'includeDetails: true unrolling via per-node subtreeSize quota', () {
      const levels = 30;
      Graph buildDiamond({required IriTerm leafDatatype}) {
        final g = _graph(<Triple>[
          Triple(_ex('D0'), Shacl.targetNode, Literal.integer(7)),
        ]);
        for (var i = 0; i < levels; i++) {
          final cur = _ex('D$i');
          final next = _ex('D${i + 1}');
          final pairList = _addList(g, <RdfTerm>[next, next]);
          g
            ..add(Triple(cur, Rdf.type, Shacl.classNodeShape))
            ..add(Triple(cur, Shacl.and, pairList));
        }
        g
          ..add(Triple(_ex('D$levels'), Rdf.type, Shacl.classNodeShape))
          ..add(Triple(_ex('D$levels'), Shacl.datatype, leafDatatype));
        return g;
      }

      final conformingDiamond = ShapesGraph.compile(
        buildDiamond(leafDatatype: Xsd.integer),
      );
      expect(
        conformingDiamond.conforms(
          _graph(const <Triple>[]),
          options: const ValidationOptions(includeDetails: true),
        ),
        isTrue,
      );

      final failingDiamond = ShapesGraph.compile(
        buildDiamond(leafDatatype: Xsd.string),
      );
      // Without details, 30-level failing diamond finishes in O(30) and emits 1 result.
      final flatReport = failingDiamond.validate(_graph(const <Triple>[]));
      expect(flatReport.conforms, isFalse);
      expect(flatReport.results, hasLength(1));

      // With includeDetails: true, 2^31 - 1 unrolled detail nodes is caught at
      // depth ~17 via O(1) subtreeSize <= maxValidationResults!
      expect(
        () => failingDiamond.validate(
          _graph(const <Triple>[]),
          options: const ValidationOptions(includeDetails: true),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxValidationResults,
          ),
        ),
      );
    });

    test('enforces Core §6.10.7 failure propagation vs §6.10.8.3 sh:someValue '
        'existential suppression, stack-relative cycle taint isolation, and '
        'uncaught ShaclQuotaException inside sh:someValue', () {
      // 1. Core §6.10.7: `sh:or ( PassShape CycleShape )` MUST still probe
      // CycleShape (`mayProduceFailure == true`) and propagate failure!
      final orCycleSg = _graph(<Triple>[
        Triple(_ex('PassShape'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('CycleShape'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('CycleShape'), Shacl.not, _ex('CycleShape')),
        Triple(_ex('Root'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('Root'), Shacl.targetNode, _ex('x')),
      ]);
      final orList = _addList(orCycleSg, <RdfTerm>[
        _ex('PassShape'),
        _ex('CycleShape'),
      ]);
      orCycleSg.add(Triple(_ex('Root'), Shacl.or, orList));

      final compiledOrCycle = ShapesGraph.compile(orCycleSg);
      expect(
        () => compiledOrCycle.validate(_graph(const <Triple>[])),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      expect(
        () => compiledOrCycle.conforms(_graph(const <Triple>[])),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // Also verify `conforms()` probes later target shapes with
      // `mayProduceFailure == true` even after an earlier cycle-free target failed!
      final twoTargetsSg = _graph(<Triple>[
        Triple(_ex('EarlyFail'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('EarlyFail'), Shacl.targetNode, _ex('x')),
        Triple(_ex('EarlyFail'), Shacl.datatype, Xsd.integer),
        Triple(_ex('LateCycle'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('LateCycle'), Shacl.targetNode, _ex('x')),
        Triple(_ex('LateCycle'), Shacl.node, _ex('LateCycle')),
      ]);
      final compiledTwoTargets = ShapesGraph.compile(twoTargetsSg);
      expect(
        () => compiledTwoTargets.conforms(_graph(const <Triple>[])),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // 2. Core §6.10.8.3 + stack-relative cycle taint isolation:
      // Shape A has `sh:someValue B` over `ex:p` (`ex:v1`, `ex:v2`).
      // Shape B checks `sh:or ( [ sh:hasValue ex:v2 ] [ sh:property [ sh:path ex:back ; sh:someValue A ] ] )`.
      // On `ex:v1` (`ex:v1 ex:back ex:root`), B re-enters open `(A, ex:root)` -> fails!
      // On `ex:v2`, B conforms! So A suppresses `ex:v1`'s failure and conforms!
      // Furthermore, if another shape later checks `(B, ex:v1)` directly (when A is
      // already memoized as conforming on `ex:root`!), `(B, ex:v1)` was NOT poisoned
      // with `failure` in `_conformanceMemo` and now conforms via memoized `(A, ex:root)`!
      final backProp = BlankNode('backProp');
      final backHolder = BlankNode('backHolder');
      final hasV2 = BlankNode('hasV2');
      final taintSg = _graph(<Triple>[
        Triple(_ex('A'), Rdf.type, Shacl.classPropertyShape),
        Triple(_ex('A'), Shacl.targetNode, _ex('root')),
        Triple(_ex('A'), Shacl.path, _ex('p')),
        Triple(_ex('A'), Shacl.someValue, _ex('B')),
        Triple(_ex('B'), Rdf.type, Shacl.classNodeShape),
        Triple(hasV2, Shacl.hasValue, _ex('v2')),
        Triple(backHolder, Shacl.property, backProp),
        Triple(backProp, Shacl.path, _ex('back')),
        Triple(backProp, Shacl.someValue, _ex('A')),
        Triple(_ex('AfterA'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('AfterA'), Shacl.targetNode, _ex('v1')),
        Triple(_ex('AfterA'), Shacl.node, _ex('B')),
      ]);
      final bOr = _addList(taintSg, <RdfTerm>[hasV2, backHolder]);
      taintSg.add(Triple(_ex('B'), Shacl.or, bOr));

      final taintDg = _graph(<Triple>[
        Triple(_ex('root'), _ex('p'), _ex('v1')),
        Triple(_ex('root'), _ex('p'), _ex('v2')),
        Triple(_ex('v1'), _ex('back'), _ex('root')),
      ]);
      final compiledTaint = ShapesGraph.compile(taintSg);
      final taintReport = compiledTaint.validate(taintDg);
      expect(taintReport.conforms, isTrue);
      expect(compiledTaint.conforms(taintDg), isTrue);

      // When `ex:v2` is removed so 0 value nodes conform and `ex:v1` fails,
      // `sh:someValue` propagates `ShaclEvaluationFailureException`!
      final failingSomeValueDg = _graph(<Triple>[
        Triple(_ex('root'), _ex('p'), _ex('v1')),
        Triple(_ex('v1'), _ex('back'), _ex('root')),
      ]);
      expect(
        () => compiledTaint.validate(failingSomeValueDg),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // 3. Uncaught ShaclQuotaException inside sh:someValue is NEVER suppressed!
      final quotaSg = _graph(<Triple>[
        Triple(_ex('PS'), Rdf.type, Shacl.classPropertyShape),
        Triple(_ex('PS'), Shacl.targetNode, _ex('root')),
        Triple(_ex('PS'), Shacl.path, _ex('p')),
        Triple(_ex('PS'), Shacl.someValue, _ex('ListCheck')),
        Triple(_ex('ListCheck'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('ListCheck'), Shacl.minListLength, Literal.integer(0)),
      ]);
      final quotaDg = _graph(const <Triple>[]);
      final longList = _addList(
        quotaDg,
        List<RdfTerm>.generate(25, Literal.integer),
      );
      quotaDg
        ..add(Triple(_ex('root'), _ex('p'), longList))
        ..add(Triple(_ex('root'), _ex('p'), Rdf.nil));

      final compiledQuotaSg = ShapesGraph.compile(quotaSg);
      expect(
        () => compiledQuotaSg.validate(
          quotaDg,
          options: ValidationOptions(quotas: ShaclQuotas(maxListLength: 10)),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxListLength,
          ),
        ),
      );

      // 4. > 64-frame cycle trace middle-elides to 64 frames (32 head + 32 tail).
      final bigCycleSg = _graph(<Triple>[
        Triple(_ex('C0'), Shacl.targetNode, _ex('node')),
      ]);
      for (var i = 0; i < 75; i++) {
        bigCycleSg
          ..add(Triple(_ex('C$i'), Rdf.type, Shacl.classNodeShape))
          ..add(Triple(_ex('C$i'), Shacl.node, _ex('C${(i + 1) % 75}')));
      }
      final compiledBigCycle = ShapesGraph.compile(bigCycleSg);
      expect(
        () => compiledBigCycle.validate(_graph(const <Triple>[])),
        throwsA(
          isA<ShaclEvaluationFailureException>().having(
            (e) => e.redactedTrace.length,
            'redactedTrace.length',
            64,
          ),
        ),
      );
    });

    test(
      'compiled ShapesGraph retains zero live reference to input shapes Graph',
      () {
        final rawSg = _graph(<Triple>[
          Triple(_ex('PersonShape'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('PersonShape'), Shacl.targetClass, _ex('Person')),
          Triple(_ex('PersonShape'), Shacl.closed, Literal.boolean(true)),
          Triple(
            _ex('PersonShape'),
            Shacl.ignoredProperties,
            _addList(_graph(const <Triple>[]), const <RdfTerm>[]),
          ),
        ]);
        // Re-add list in rawSg properly.
        rawSg.clear();
        final ign = _addList(rawSg, <RdfTerm>[Rdf.type]);
        final ps = BlankNode();
        rawSg
          ..add(Triple(_ex('PersonShape'), Rdf.type, Shacl.classNodeShape))
          ..add(Triple(_ex('PersonShape'), Shacl.targetClass, _ex('Person')))
          ..add(Triple(_ex('PersonShape'), Shacl.closed, Literal.boolean(true)))
          ..add(Triple(_ex('PersonShape'), Shacl.ignoredProperties, ign))
          ..add(Triple(_ex('PersonShape'), Shacl.property, ps))
          ..add(Triple(ps, Shacl.path, _ex('name')))
          ..add(Triple(ps, Shacl.minCount, Literal.integer(1)));

        final compiled = ShapesGraph.compile(rawSg);
        // Mutate and wipe rawSg completely after compile!
        rawSg.clear();
        rawSg.add(
          Triple(_ex('Injected'), Shacl.targetNode, Literal.string('bad')),
        );

        final validDg = _graph(<Triple>[
          Triple(_ex('alice'), Rdf.type, _ex('Person')),
          Triple(_ex('alice'), _ex('name'), Literal.string('Alice')),
        ]);
        final invalidDg = _graph(<Triple>[
          Triple(_ex('bob'), Rdf.type, _ex('Person')),
          Triple(_ex('bob'), _ex('extra'), Literal.integer(1)),
        ]);

        expect(compiled.conforms(validDg), isTrue);
        final rep = compiled.validate(invalidDg);
        expect(rep.conforms, isFalse);
        expect(rep.results.length, equals(2));
      },
    );
  });

  group(
    'validateNode/conformsNode, ValidationOptions & RdfEntailmentStrategy',
    () {
      test('validateNode and conformsNode enforce shapeId lookup, record assignments, '
          'ignore blank-node sh:shape, and anchor sh:uniqueValuesFor to targetNodes(S)', () {
        final bShapeId = BlankNode('bShape');
        final sg = _graph(<Triple>[
          Triple(_ex('RecordShape'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('RecordShape'), Shacl.targetClass, _ex('Record')),
          Triple(_ex('RecordShape'), Shacl.uniqueValuesFor, _ex('code')),
          Triple(_ex('TagShape'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('TagShape'), Shacl.datatype, Xsd.string),
          Triple(bShapeId, Rdf.type, Shacl.classNodeShape),
          Triple(bShapeId, Shacl.datatype, Xsd.integer),
        ]);
        final compiled = ShapesGraph.compile(sg);

        final dg = _graph(<Triple>[
          Triple(_ex('r1'), Rdf.type, _ex('Record')),
          Triple(_ex('r1'), _ex('code'), Literal.string('K1')),
          Triple(_ex('outsider'), _ex('code'), Literal.string('K1')),
          Triple(_ex('taggedBad'), Shacl.shape, _ex('TagShape')),
          // Blank-node sh:shape in dataGraph violates shape-nodeKind and must be ignored!
          Triple(_ex('bTargeted'), Shacl.shape, bShapeId),
        ]);

        expect(
          () => compiled.validateNode(dg, _ex('r1'), shapeId: _ex('Missing')),
          throwsArgumentError,
        );
        expect(
          () => compiled.conformsNode(dg, _ex('r1'), shapeId: _ex('Missing')),
          throwsArgumentError,
        );

        // Explicit shapeId validates `outsider` against `RecordShape`'s targetNodes (`r1`)!
        final outsiderRep = compiled.validateNode(
          dg,
          _ex('outsider'),
          shapeId: _ex('RecordShape'),
          options: const ValidationOptions(includeShapeAssignments: true),
        );
        expect(outsiderRep.conforms, isFalse);
        expect(
          compiled.conformsNode(
            dg,
            _ex('outsider'),
            shapeId: _ex('RecordShape'),
          ),
          isFalse,
        );
        expect(outsiderRep.nodeAssignmentCount, equals(1));
        expect(
          outsiderRep.assignments,
          equals(<ShapeAssignment>[
            ShapeAssignment(
              focusNode: _ex('outsider'),
              sourceShape: _ex('RecordShape'),
            ),
          ]),
        );

        // Implicit target discovery on single node honors IRI `sh:shape` and ignores BlankNode `sh:shape`.
        expect(compiled.conformsNode(dg, _ex('taggedBad')), isFalse);
        expect(compiled.conformsNode(dg, _ex('bTargeted')), isTrue);
      });

      test('honors subClassOfInShapesGraph, shapesGraphWellFormed, includeShapeAssignments, '
          'includeDefaultMessages, and xone 0-vs-2 branch details', () {
        final sg = _graph(<Triple>[
          Triple(_ex('Sub'), Rdfs.subClassOf, _ex('Base')),
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('S'), Shacl.targetClass, _ex('Base')),
          Triple(_ex('S'), Shacl.targetNode, _ex('inst')),
          Triple(_ex('S'), Shacl.class_, _ex('Base')),
          Triple(_ex('Deact'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('Deact'), Shacl.deactivated, Literal.boolean(true)),
          Triple(_ex('Deact'), Shacl.targetNode, _ex('inst')),
        ]);
        final compiled = ShapesGraph.compile(sg);
        final dg = _graph(<Triple>[Triple(_ex('inst'), Rdf.type, _ex('Sub'))]);

        // Default subClassOfInShapesGraph: false -> `inst` fails `sh:class ex:Base`!
        final repFalse = compiled.validate(
          dg,
          options: const ValidationOptions(
            subClassOfInShapesGraph: false,
            includeShapeAssignments: true,
            includeShapesGraphWellFormed: true,
            includeDefaultMessages: true,
          ),
        );
        expect(repFalse.conforms, isFalse);
        expect(repFalse.shapesGraphWellFormed, isTrue);
        // `sh:targetNode ex:inst` matched (1 deduplicated assignment; deactivated shape excluded).
        expect(repFalse.nodeAssignmentCount, equals(1));
        final gDefaultMsg = repFalse.toGraph();
        final msgLit =
            gDefaultMsg.match(predicate: Shacl.resultMessage).single.object
                as Literal;
        expect(msgLit.lexicalForm, contains('ClassConstraintComponent'));
        expect(msgLit.lexicalForm.contains('inst'), isFalse);

        // subClassOfInShapesGraph: true -> `inst` is recognized as instance of `ex:Base`!
        final repTrue = compiled.validate(
          dg,
          options: const ValidationOptions(
            subClassOfInShapesGraph: true,
            includeShapeAssignments: true,
          ),
        );
        expect(repTrue.conforms, isTrue);
        // Both `sh:targetClass ex:Base` and `sh:targetNode ex:inst` matched `ex:inst`,
        // deduplicated to 1 `(ex:inst, ex:S)` ShapeAssignment!
        expect(repTrue.nodeAssignmentCount, equals(1));

        // sh:xone includeDetails: populated when 0 branches conform, empty when >= 2 conform!
        final b1 = _ex('B1');
        final b2 = _ex('B2');
        final xoneSg = _graph(<Triple>[
          Triple(b1, Rdf.type, Shacl.classNodeShape),
          Triple(b1, Shacl.minLength, Literal.integer(3)),
          Triple(b2, Rdf.type, Shacl.classNodeShape),
          Triple(b2, Shacl.maxLength, Literal.integer(5)),
          Triple(_ex('XShape'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('XShape'), Shacl.targetNode, Literal.string('abcd')),
        ]);
        final xList = _addList(xoneSg, <RdfTerm>[b1, b2]);
        xoneSg.add(Triple(_ex('XShape'), Shacl.xone, xList));
        // For "abcd" (len 4), BOTH b1 (>=3) and b2 (<=5) conform -> 2 conform -> details empty!
        final twoConformRep = ShapesGraph.compile(xoneSg).validate(
          _graph(const <Triple>[]),
          options: const ValidationOptions(includeDetails: true),
        );
        expect(twoConformRep.conforms, isFalse);
        expect(twoConformRep.results.single.details, isEmpty);

        // When b1 requires >= 5 and b2 requires <= 2, "abcd" (len 4) conforms to 0 branches -> 2 details!
        final zeroConformSg = _graph(<Triple>[
          Triple(b1, Rdf.type, Shacl.classNodeShape),
          Triple(b1, Shacl.minLength, Literal.integer(5)),
          Triple(b2, Rdf.type, Shacl.classNodeShape),
          Triple(b2, Shacl.maxLength, Literal.integer(2)),
          Triple(_ex('XShape'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('XShape'), Shacl.targetNode, Literal.string('abcd')),
        ]);
        zeroConformSg.add(
          Triple(
            _ex('XShape'),
            Shacl.xone,
            _addList(zeroConformSg, <RdfTerm>[b1, b2]),
          ),
        );
        final zeroConformRep = ShapesGraph.compile(zeroConformSg).validate(
          _graph(const <Triple>[]),
          options: const ValidationOptions(includeDetails: true),
        );
        expect(zeroConformRep.conforms, isFalse);
        expect(zeroConformRep.results.single.details, hasLength(2));
      });

      test('RdfEntailmentStrategy supports non-mutating Simple/RDF/RDFS, rejects ent:D, '
          'honors assumedEntailments, and scrubs InconsistentGraphException witnesses', () {
        final psAge = BlankNode('psAge');
        final sgRdfs = _graph(<Triple>[
          Triple(_ex('Shapes'), Shacl.entailment, ShaclEntailmentRegimes.rdfs),
          Triple(_ex('PersonShape'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('PersonShape'), Shacl.targetClass, _ex('Person')),
          Triple(_ex('PersonShape'), Shacl.property, psAge),
          Triple(psAge, Shacl.path, _ex('age')),
          Triple(psAge, Shacl.datatype, Xsd.integer),
        ]);
        final compiledRdfs = ShapesGraph.compile(sgRdfs);

        final dg = _graph(<Triple>[
          Triple(_ex('worksAt'), Rdfs.domain, _ex('Person')),
          Triple(_ex('alice'), _ex('worksAt'), _ex('Acme')),
          Triple(
            _ex('alice'),
            _ex('age'),
            Literal.typed('twenty', Xsd.integer),
          ),
        ]);
        final originalCount = dg.length;

        // Without strategy or assumedEntailments -> ShaclUnsupportedProfileException(entailment).
        expect(
          () => compiledRdfs.validate(dg),
          throwsA(
            isA<ShaclUnsupportedProfileException>().having(
              (e) => e.profile,
              'profile',
              ShaclExtensionProfile.entailment,
            ),
          ),
        );

        // With assumedEntailments -> strategy bypassed completely (`alice` not typed `Person` in raw dg).
        expect(
          compiledRdfs.conforms(
            dg,
            options: ValidationOptions(
              assumedEntailments: <IriTerm>{ShaclEntailmentRegimes.rdfs},
            ),
          ),
          isTrue,
        );

        // With RdfEntailmentStrategy.standard() -> RDFS infers `(alice, rdf:type, Person)`
        // without mutating `dg`, and `"twenty"^^xsd:integer` reaches `sh:DatatypeConstraintComponent`!
        final stdRep = compiledRdfs.validate(
          dg,
          options: const ValidationOptions(
            entailmentStrategy: RdfEntailmentStrategy.standard(),
          ),
        );
        expect(dg.length, equals(originalCount));
        expect(stdRep.conforms, isFalse);
        expect(
          stdRep.results.single.sourceConstraintComponent,
          equals(Shacl.datatypeConstraintComponent),
        );

        // With RdfEntailmentStrategy.withFullDatatypes() (plus extraDatatypes: [RdfDatatype.json]) ->
        // `"secret-twenty"^^xsd:integer` triggers an RDFS datatype inconsistency witness, which is
        // scrubbed so `"secret-twenty"` NEVER leaks into ShaclEvaluationFailureException!
        final secretDg = _graph(<Triple>[
          Triple(_ex('Employee'), Rdfs.subClassOf, _ex('Person')),
          Triple(_ex('alice'), Rdf.type, _ex('Employee')),
          Triple(
            _ex('alice'),
            _ex('age'),
            Literal.typed('secret-twenty', Xsd.integer),
          ),
        ]);
        expect(
          () => compiledRdfs.validate(
            secretDg,
            options: ValidationOptions(
              entailmentStrategy: RdfEntailmentStrategy.withFullDatatypes(
                extraDatatypes: <RdfDatatype>[RdfDatatype.json],
              ),
            ),
          ),
          throwsA(
            isA<ShaclEvaluationFailureException>().having(
              (e) => e.toString(),
              'scrubbed witness string',
              allOf(
                contains('<redacted-literal^^'),
                isNot(contains('secret-twenty')),
              ),
            ),
          ),
        );

        // Simple entailment is an O(1) passthrough.
        final sgSimple = ShapesGraph.compile(
          _graph(<Triple>[
            Triple(_ex('G'), Shacl.entailment, ShaclEntailmentRegimes.simple),
          ]),
        );
        final appliedSimple = const RdfEntailmentStrategy.standard().apply(
          ShaclEntailmentContext(
            dataGraph: dg,
            shapesGraph: sgSimple,
            entailmentIris: <IriTerm>{ShaclEntailmentRegimes.simple},
            quotas: ShaclQuotas.defaults,
          ),
        );
        expect(identical(appliedSimple, dg), isTrue);

        // Standalone ent:D fails closed with ShaclUnsupportedProfileException(entailment).
        final sgD = ShapesGraph.compile(
          _graph(<Triple>[
            Triple(_ex('G'), Shacl.entailment, ShaclEntailmentRegimes.d),
          ]),
        );
        expect(
          () => sgD.validate(
            dg,
            options: const ValidationOptions(
              entailmentStrategy: RdfEntailmentStrategy.standard(),
            ),
          ),
          throwsA(
            isA<ShaclUnsupportedProfileException>().having(
              (e) => e.profile,
              'profile',
              ShaclExtensionProfile.entailment,
            ),
          ),
        );

        // maxEntailedTriples quota breach translates ReasonerComplexityException -> ShaclQuotaException.
        expect(
          () => compiledRdfs.validate(
            _graph(<Triple>[
              Triple(_ex('C1'), Rdfs.subClassOf, _ex('C2')),
              Triple(_ex('C2'), Rdfs.subClassOf, _ex('C3')),
              Triple(_ex('x'), Rdf.type, _ex('C1')),
            ]),
            options: ValidationOptions(
              entailmentStrategy: const RdfEntailmentStrategy.standard(),
              quotas: ShaclQuotas(maxEntailedTriples: 1),
            ),
          ),
          throwsA(
            isA<ShaclQuotaException>().having(
              (e) => e.kind,
              'kind',
              ShaclQuotaKind.maxEntailedTriples,
            ),
          ),
        );
      });
    },
  );
}
