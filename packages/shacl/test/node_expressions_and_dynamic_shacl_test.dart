import 'dart:math' show Random;

import 'package:rdf_dart/rdf_dart.dart';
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

final class _ExternalNodeExpression implements ShaclNodeExpression {
  const _ExternalNodeExpression();

  @override
  IriTerm get functionIri => _ex('ExternalExpr');
}

void main() {
  group('Phase 3: ShapesGraph.compile vs compileCore, well-formedness & public APIs', () {
    test('compileCore supports Core propertyValues, rejects TripleTermNodeExpression, '
        'and reports null shapesGraphWellFormed on unvisited expression blank nodes', () {
      final coreShapes = _graph(<Triple>[
        Triple(_ex('PersonShape'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('PersonShape'), Shacl.targetClass, _ex('Person')),
        Triple(_ex('PersonShape'), Shacl.property, _ex('RoleProp')),
        Triple(_ex('PersonShape'), Shacl.property, _ex('FallbackProp')),
        Triple(_ex('RoleProp'), Shacl.path, _ex('role')),
        Triple(_ex('RoleProp'), Shacl.values, _ex('Member')),
        Triple(_ex('FallbackProp'), Shacl.path, _ex('status')),
        Triple(
          _ex('FallbackProp'),
          Shacl.defaultValue,
          Literal.string('active'),
        ),
      ]);

      final coreSg = ShapesGraph.compileCore(coreShapes);
      final data = _graph(<Triple>[
        Triple(_ex('Alice'), Rdf.type, _ex('Person')),
        Triple(_ex('Alice'), _ex('role'), _ex('Admin')),
      ]);

      expect(
        coreSg.propertyValues(data, _ex('Alice'), _ex('role')),
        equals(<RdfTerm>{_ex('Admin'), _ex('Member')}),
      );
      expect(
        coreSg.propertyValues(data, _ex('Alice'), _ex('status')),
        equals(<RdfTerm>{Literal.string('active')}),
      );

      final tt = TripleTerm.from(_ex('a'), _ex('p'), _ex('b'));
      expect(
        () => coreSg.compileExpression(data, tt),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.nodeExpressions,
          ),
        ),
      );
      expect(
        () => coreSg.evaluateExpression(TripleTermNodeExpression(tt), data),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.nodeExpressions,
          ),
        ),
      );

      // Unvisited expression blank node in ShapesGraph.compile sets shapesGraphWellFormed to null.
      final orphanExpr = BlankNode('orphanExpr');
      final sgWithOrphan = ShapesGraph.compile(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(orphanExpr, Shnex.var_, Literal.string('x')),
        ]),
      );
      final rep = sgWithOrphan.validate(
        data,
        options: const ValidationOptions(includeShapesGraphWellFormed: true),
      );
      expect(rep.shapesGraphWellFormed, isNull);
    });

    test('validates compileExpression, evaluateExpression ownership/scope checks, '
        'evaluateNodeExpression §3.4 fallback & entailment, and > 250k-triple focusGraphs', () {
      // Schema with a ShapeClass for sh:closed sh:ByTypes and RDFS entailment.
      final schemaGraph = _graph(<Triple>[
        Triple(_ex('Schema'), Shacl.entailment, ShaclEntailmentRegimes.rdfs),
        Triple(_ex('Employee'), Rdf.type, Shacl.classShapeClass),
        Triple(_ex('Employee'), Rdfs.subClassOf, _ex('Person')),
        Triple(_ex('EmployeeProp'), Shacl.path, _ex('empId')),
        Triple(_ex('Employee'), Shacl.property, _ex('EmployeeProp')),
      ]);
      final sg1 = ShapesGraph.compile(schemaGraph);
      final sg2 = ShapesGraph.compile(_graph(const <Triple>[]));

      // Foreign-ShapesGraph, external ShaclNodeExpression, and reserved scope['focusNode'] ArgumentErrors.
      final varNode = BlankNode('varNode');
      final exprG = _graph(<Triple>[
        Triple(varNode, Shnex.var_, Literal.string('myVar')),
      ]);
      final compiledOn1 = sg1.compileExpression(exprG, varNode);
      final smallData = _graph(<Triple>[
        Triple(_ex('Bob'), Rdf.type, _ex('Employee')),
        Triple(_ex('Employee'), Rdfs.subClassOf, _ex('Staff')),
        Triple(_ex('Bob'), _ex('empId'), Literal.string('E1')),
      ]);

      expect(
        () => sg2.evaluateExpression(compiledOn1, smallData),
        throwsArgumentError,
      );
      expect(
        () =>
            sg2.evaluateExpression(const _ExternalNodeExpression(), smallData),
        throwsArgumentError,
      );
      expect(
        () => sg2.evaluateExpression(
          const EmptyNodeExpression(),
          smallData,
          scope: <String, RdfTerm>{'focusNode': _ex('Bob')},
        ),
        throwsArgumentError,
      );

      // Programmatic constants & EmptyNodeExpression work across any ShapesGraph.
      expect(
        sg2.evaluateExpression(IriNodeExpression(_ex('x')), smallData),
        equals(<RdfTerm>[_ex('x')]),
      );
      expect(
        sg2.evaluateExpression(const EmptyNodeExpression(), smallData),
        isEmpty,
      );

      // Entailment runs across evaluateExpression and evaluateNodeExpression.
      expect(
        sg1.evaluateExpression(
          compiledOn1,
          smallData,
          scope: <String, RdfTerm>{'myVar': Literal.integer(7)},
          options: const ValidationOptions(
            entailmentStrategy: RdfEntailmentStrategy.standard(),
          ),
        ),
        equals(<RdfTerm>[Literal.integer(7)]),
      );

      final instExpr = BlankNode('instExpr');
      final instG = _graph(<Triple>[
        Triple(instExpr, Shnex.instancesOf, _ex('Staff')),
      ]);
      final entailedInstances = ShapesGraph.evaluateNodeExpression(
        smallData,
        instExpr,
        expressionGraph: instG,
        shapesGraph: sg1,
        validationOptions: const ValidationOptions(
          entailmentStrategy: RdfEntailmentStrategy.standard(),
        ),
      );
      expect(entailedInstances, equals(<RdfTerm>[_ex('Bob')]));

      // Also verify subClassOfInShapesGraph: true on shnex:instancesOf!
      final instShapesSub = BlankNode('instShapesSub');
      instG.add(Triple(instShapesSub, Shnex.instancesOf, _ex('Person')));
      expect(
        ShapesGraph.evaluateNodeExpression(
          smallData,
          instShapesSub,
          expressionGraph: instG,
          shapesGraph: sg1,
          validationOptions: const ValidationOptions(
            subClassOfInShapesGraph: true,
            entailmentStrategy: RdfEntailmentStrategy.standard(),
          ),
        ),
        equals(<RdfTerm>[_ex('Bob')]),
      );

      // W3C §3.4 fallback compiles focusGraph when shapesGraph is omitted.
      final selfContained = _graph(<Triple>[
        Triple(_ex('PShape'), Rdf.type, Shacl.classPropertyShape),
        Triple(_ex('PShape'), Shacl.targetNode, _ex('Alice')),
        Triple(_ex('PShape'), Shacl.path, _ex('nick')),
        Triple(_ex('PShape'), Shacl.values, Literal.string('Ali')),
      ]);
      final pvNode = BlankNode('pv');
      selfContained.add(Triple(pvNode, Shnex.pathValues, _ex('nick')));
      expect(
        ShapesGraph.evaluateNodeExpression(
          selfContained,
          pvNode,
          focusNode: _ex('Alice'),
        ),
        equals(<RdfTerm>[Literal.string('Ali')]),
      );

      // Inline [ sh:closed true ] and [ sh:closed sh:ByTypes ] blank-node filter shapes,
      // plus unresolved constrained and unconstrained IRI filter shapes in compileExpression!
      final filterRoot = BlankNode('filterRoot');
      final inlineClosedTrue = BlankNode('inlineClosedTrue');
      final inlineClosedProp = BlankNode('inlineClosedProp');
      final inlineClosedByTypes = BlankNode('inlineClosedByTypes');
      final byTypesFilterExpr = BlankNode('byTypesFilterExpr');
      final adHocIriFilterExpr = BlankNode('adHocIriFilterExpr');
      final unconstrainedIriFilterExpr = BlankNode(
        'unconstrainedIriFilterExpr',
      );
      final filterExprGraph = _graph(<Triple>[
        Triple(inlineClosedTrue, Shacl.closed, Literal.boolean(true)),
        Triple(inlineClosedTrue, Shacl.property, inlineClosedProp),
        Triple(inlineClosedProp, Shacl.path, _ex('allowedOnly')),
        Triple(inlineClosedByTypes, Shacl.closed, Shacl.byTypes),
        Triple(_ex('AdHocShape'), Shacl.nodeKind, Shacl.nodeKindIri),
        Triple(filterRoot, Shnex.filterShape, inlineClosedTrue),
        Triple(filterRoot, Shnex.nodes, _ex('CleanNode')),
        Triple(byTypesFilterExpr, Shnex.filterShape, inlineClosedByTypes),
        Triple(byTypesFilterExpr, Shnex.nodes, _ex('Bob')),
        Triple(adHocIriFilterExpr, Shnex.filterShape, _ex('AdHocShape')),
        Triple(adHocIriFilterExpr, Shnex.nodes, _ex('UnconstrainedNode')),
        Triple(
          unconstrainedIriFilterExpr,
          Shnex.filterShape,
          _ex('CompletelyUnknownShape'),
        ),
        Triple(
          unconstrainedIriFilterExpr,
          Shnex.nodes,
          Literal.string('anything-passes'),
        ),
      ]);
      final closedData = _graph(<Triple>[
        Triple(_ex('CleanNode'), _ex('allowedOnly'), Literal.integer(1)),
        Triple(_ex('Bob'), Rdf.type, _ex('Employee')),
        Triple(_ex('Bob'), _ex('empId'), Literal.string('E1')),
      ]);
      final cTrueExpr = sg1.compileExpression(filterExprGraph, filterRoot);
      final cByTypesExpr = sg1.compileExpression(
        filterExprGraph,
        byTypesFilterExpr,
      );
      final cAdHocExpr = sg2.compileExpression(
        filterExprGraph,
        adHocIriFilterExpr,
      );
      final cUnconstrainedExpr = sg2.compileExpression(
        filterExprGraph,
        unconstrainedIriFilterExpr,
      );
      const assumedRdfs = ValidationOptions(
        assumedEntailments: <IriTerm>{},
        entailmentStrategy: RdfEntailmentStrategy.standard(),
      );
      // Note: RDFS entailment adds rdfs:Resource rdf:type triples on CleanNode,
      // so test closedTrue on sg2 (no entailment) and closedByTypes on sg1 (allows rdf:type)!
      final cTrueOn2 = sg2.compileExpression(filterExprGraph, filterRoot);
      expect(
        sg2.evaluateExpression(cTrueOn2, closedData),
        equals(<RdfTerm>[_ex('CleanNode')]),
      );
      expect(cTrueExpr, isNotNull);
      expect(
        sg1.evaluateExpression(cByTypesExpr, closedData, options: assumedRdfs),
        equals(<RdfTerm>[_ex('Bob')]),
      );
      expect(
        sg2.evaluateExpression(cAdHocExpr, closedData),
        equals(<RdfTerm>[_ex('UnconstrainedNode')]),
      );
      expect(
        sg2.evaluateExpression(cUnconstrainedExpr, closedData),
        equals(<RdfTerm>[Literal.string('anything-passes')]),
      );

      // > 250,000-triple focusGraph with ShaclQuotas.untrusted (maxTotalShapesTriples = 50,000)
      // succeeds in compileExpression because only demand-visited triples are metered!
      final pTerm = _ex('bulkP');
      final target42 = _ex('n42');
      final largeFocusGraph = _graph(<Triple>[
        Triple(target42, pTerm, Literal.integer(42)),
      ]);
      final sharedVal = Literal.integer(0);
      for (var i = 0; i < 250100; i++) {
        largeFocusGraph.add(Triple(BlankNode(), pTerm, sharedVal));
      }
      expect(largeFocusGraph.length, greaterThan(250000));
      final queryBnode = BlankNode('q250k');
      largeFocusGraph.add(Triple(queryBnode, Shnex.pathValues, pTerm));
      final compiledLarge = sg2.compileExpression(
        largeFocusGraph,
        queryBnode,
        quotas: ShaclQuotas.untrusted,
      );
      expect(
        sg2.evaluateExpression(
          compiledLarge,
          largeFocusGraph,
          focusNode: target42,
          options: const ValidationOptions(quotas: ShaclQuotas.untrusted),
        ),
        equals(<RdfTerm>[Literal.integer(42)]),
      );
    });
  });

  group('Phase 3: All 25 shnex:* functions, Section 6 custom functions & 6-key cycles', () {
    test('evaluates all 25 shnex:* functions (including flatMap, "1"^^xsd:boolean '
        'shnex:if / shnex:desc, sum derived integers & overflow, and nodesMatching)', () {
      final g = _graph(<Triple>[
        Triple(_ex('IntShape'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('IntShape'), Shacl.datatype, Xsd.integer),
        Triple(_ex('a'), _ex('score'), Literal.integer(30)),
        Triple(_ex('b'), _ex('score'), Literal.integer(10)),
        Triple(_ex('c'), _ex('score'), Literal.integer(10)),
        // `d` has no ex:score (unbound key -> first in asc, last in desc!)
        Triple(_ex('d'), _ex('tag'), Literal.string('unscored')),
      ]);
      final sg = ShapesGraph.compile(g);

      List<RdfTerm> eval(
        void Function(Graph eg, BlankNode root) build, {
        RdfTerm? focus,
        Map<String, RdfTerm> scope = const <String, RdfTerm>{},
      }) {
        final eg = _graph(const <Triple>[]);
        final root = BlankNode();
        build(eg, root);
        return sg.evaluateExpression(
          sg.compileExpression(eg, root),
          g,
          focusNode: focus,
          scope: scope,
        );
      }

      // 1. shnex:if treats "1"^^xsd:boolean and (true true) as NOT equal to Literal.boolean(true)!
      expect(
        eval((eg, r) {
          eg
            ..add(Triple(r, Shnex.if_, Literal.typed('1', Xsd.boolean)))
            ..add(Triple(r, Shnex.then, Literal.string('yes')))
            ..add(Triple(r, Shnex.else_, Literal.string('no')));
        }),
        equals(<RdfTerm>[Literal.string('no')]),
      );
      expect(
        eval((eg, r) {
          final twoTrues = _addList(eg, <RdfTerm>[
            Literal.boolean(true),
            Literal.boolean(true),
          ]);
          eg
            ..add(Triple(r, Shnex.if_, twoTrues))
            ..add(Triple(r, Shnex.then, Literal.string('yes')))
            ..add(Triple(r, Shnex.else_, Literal.string('no')));
        }),
        equals(<RdfTerm>[Literal.string('no')]),
      );

      // 2. distinct, intersection (including ()), concat, remove, limit, offset
      expect(
        eval((eg, r) {
          final list = _addList(eg, <RdfTerm>[
            Literal.integer(2),
            Literal.integer(1),
            Literal.integer(2),
            Literal.integer(3),
          ]);
          eg.add(Triple(r, Shnex.distinct, list));
        }),
        equals(<RdfTerm>[
          Literal.integer(2),
          Literal.integer(1),
          Literal.integer(3),
        ]),
      );
      expect(
        eval((eg, r) => eg.add(Triple(r, Shnex.intersection, Rdf.nil))),
        isEmpty,
      );
      expect(
        eval((eg, r) {
          final l1 = _addList(eg, <RdfTerm>[
            Literal.integer(3),
            Literal.integer(1),
            Literal.integer(3),
            Literal.integer(2),
          ]);
          final l2 = _addList(eg, <RdfTerm>[
            Literal.integer(2),
            Literal.integer(3),
          ]);
          final args = _addList(eg, <RdfTerm>[l1, l2]);
          eg.add(Triple(r, Shnex.intersection, args));
        }),
        equals(<RdfTerm>[Literal.integer(3), Literal.integer(2)]),
      );
      expect(
        eval((eg, r) {
          final l1 = _addList(eg, <RdfTerm>[
            Literal.integer(1),
            Literal.integer(2),
            Literal.integer(1),
          ]);
          eg
            ..add(Triple(r, Shnex.remove, Literal.integer(1)))
            ..add(Triple(r, Shnex.nodes, l1));
        }),
        equals(<RdfTerm>[Literal.integer(2)]),
      );
      expect(
        eval((eg, r) {
          final base = _addList(eg, <RdfTerm>[
            Literal.integer(10),
            Literal.integer(20),
            Literal.integer(30),
            Literal.integer(40),
          ]);
          final off = BlankNode();
          eg
            ..add(Triple(off, Shnex.offset, Literal.integer(1)))
            ..add(Triple(off, Shnex.nodes, base))
            ..add(Triple(r, Shnex.limit, Literal.integer(2)))
            ..add(Triple(r, Shnex.nodes, off));
        }),
        equals(<RdfTerm>[Literal.integer(20), Literal.integer(30)]),
      );

      // 3. orderBy: "1"^^xsd:boolean on shnex:desc stays ASCENDING (unbound first, stable ties),
      // while Literal.boolean(true) sorts DESCENDING (unbound moves to end, stable ties)!
      List<RdfTerm> runOrder(Literal descLit) => eval((eg, r) {
        final items = _addList(eg, <RdfTerm>[
          _ex('a'),
          _ex('b'),
          _ex('c'),
          _ex('d'),
        ]);
        final key = BlankNode();
        eg
          ..add(Triple(key, Shnex.pathValues, _ex('score')))
          ..add(Triple(r, Shnex.nodes, items))
          ..add(Triple(r, Shnex.orderBy, key))
          ..add(Triple(r, Shnex.desc, descLit));
      });

      expect(
        runOrder(Literal.typed('1', Xsd.boolean)),
        equals(<RdfTerm>[_ex('d'), _ex('b'), _ex('c'), _ex('a')]),
      );
      expect(
        runOrder(Literal.boolean(true)),
        equals(<RdfTerm>[_ex('a'), _ex('b'), _ex('c'), _ex('d')]),
      );

      // 4. flatMap, findFirst, matchAll, filterShape, nodesMatching, conformsToShape
      expect(
        eval((eg, r) {
          final items = _addList(eg, <RdfTerm>[_ex('a'), _ex('b')]);
          final body = BlankNode();
          eg
            ..add(Triple(body, Shnex.pathValues, _ex('score')))
            ..add(Triple(r, Shnex.nodes, items))
            ..add(Triple(r, Shnex.flatMap, body));
        }),
        equals(<RdfTerm>[Literal.integer(30), Literal.integer(10)]),
      );
      expect(
        eval((eg, r) {
          final items = _addList(eg, <RdfTerm>[
            Literal.string('skip'),
            Literal.integer(5),
            Literal.integer(9),
          ]);
          eg
            ..add(Triple(r, Shnex.findFirst, _ex('IntShape')))
            ..add(Triple(r, Shnex.nodes, items));
        }),
        equals(<RdfTerm>[Literal.integer(5)]),
      );
      expect(
        eval((eg, r) {
          final items = _addList(eg, <RdfTerm>[
            Literal.integer(5),
            Literal.string('bad'),
          ]);
          eg
            ..add(Triple(r, Shnex.matchAll, _ex('IntShape')))
            ..add(Triple(r, Shnex.nodes, items));
        }),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        eval((eg, r) => eg.add(Triple(r, Shnex.nodesMatching, _ex('IntShape'))))
            .toSet(),
        equals(<RdfTerm>{Literal.integer(30), Literal.integer(10)}),
      );
      expect(
        eval((eg, r) {
          final args = _addList(eg, <RdfTerm>[
            Literal.integer(42),
            _ex('IntShape'),
          ]);
          eg.add(Triple(r, Shnex.conformsToShape, args));
        }),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );

      // 5. count, min, max, sum (empty -> 0, derived xsd:byte + xsd:decimal, > 4096-digit overflow -> failure)
      expect(
        eval((eg, r) => eg.add(Triple(r, Shnex.sum, BlankNode()))),
        equals(<RdfTerm>[Literal.integer(0)]),
      );
      expect(
        eval((eg, r) {
          final nums = _addList(eg, <RdfTerm>[
            Literal.typed('5', Xsd.byte),
            Literal.typed('2.5', Xsd.decimal),
          ]);
          final c = BlankNode('c');
          final mi = BlankNode('mi');
          final ma = BlankNode('ma');
          final su = BlankNode('su');
          eg
            ..add(Triple(c, Shnex.count, nums))
            ..add(Triple(mi, Shnex.min, nums))
            ..add(Triple(ma, Shnex.max, nums))
            ..add(Triple(su, Shnex.sum, nums))
            ..add(
              Triple(r, Shnex.concat, _addList(eg, <RdfTerm>[c, mi, ma, su])),
            );
        }),
        equals(<RdfTerm>[
          Literal.integer(2),
          Literal.typed('2.5', Xsd.decimal),
          Literal.typed('5', Xsd.byte),
          Literal.typed('7.5', Xsd.decimal),
        ]),
      );

      // > 4,096-digit integer overflow in shnex:sum throws ShaclEvaluationFailureException.
      final huge = '9' * 4096;
      expect(
        () => eval((eg, r) {
          final nums = _addList(eg, <RdfTerm>[
            Literal.typed(huge, Xsd.integer),
            Literal.integer(10),
          ]);
          eg.add(Triple(r, Shnex.sum, nums));
        }),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
    });

    test('executes Section 6 custom named/list functions (empty scope on shnex:arg, '
        'distinct optional slots, >= 2,000-depth progressing recursion, and 6-key cycles)', () {
      // 1. Named custom function: [ shnex:arg <iri> ] ignores outer `scope` variables
      // AND shared blank-node argument bound to optA vs optB does NOT falsely cycle!
      final pKey = BlankNode('pKey');
      final pOptA = BlankNode('pOptA');
      final pOptB = BlankNode('pOptB');
      final bodyConcat = BlankNode('bodyConcat');
      final readKey = BlankNode('readKey');
      final readOptA = BlankNode('readOptA');
      final readOptB = BlankNode('readOptB');
      final recurseWithOptB = BlankNode('recOptB');
      final condHasOptA = BlankNode('condHasOptA');
      final ifSwitch = BlankNode('ifSwitch');

      final fnGraph = _graph(<Triple>[
        Triple(
          _ex('SwitchOptFn'),
          Rdf.type,
          Shacl.classNamedParameterExpressionFunction,
        ),
        Triple(
          _ex('SwitchOptFn'),
          Rdfs.subClassOf,
          Shacl.classNamedParameterExpression,
        ),
        Triple(_ex('SwitchOptFn'), Shacl.parameter, pKey),
        Triple(pKey, Shacl.path, _ex('swKey')),
        Triple(pKey, Shacl.keyParameter, Literal.boolean(true)),
        Triple(_ex('SwitchOptFn'), Shacl.parameter, pOptA),
        Triple(pOptA, Shacl.path, _ex('optA')),
        Triple(pOptA, Shacl.optional, Literal.boolean(true)),
        Triple(_ex('SwitchOptFn'), Shacl.parameter, pOptB),
        Triple(pOptB, Shacl.path, _ex('optB')),
        Triple(pOptB, Shacl.optional, Literal.boolean(true)),
        Triple(readKey, Shnex.arg, _ex('swKey')),
        Triple(readOptA, Shnex.arg, _ex('optA')),
        Triple(readOptB, Shnex.arg, _ex('optB')),
        // If optA is present, call SwitchOptFn again moving [shnex:arg optA] into optB!
        //Wait: inside body, calling SwitchOptFn with swKey: Literal(1) and optB: Literal(99):
        Triple(condHasOptA, Shnex.exists, readOptA),
        Triple(ifSwitch, Shnex.if_, condHasOptA),
        Triple(ifSwitch, Shnex.then, recurseWithOptB),
        Triple(ifSwitch, Shnex.else_, bodyConcat),
        Triple(recurseWithOptB, _ex('swKey'), Literal.integer(1)),
        Triple(recurseWithOptB, _ex('optB'), Literal.integer(99)),
      ]);
      final concatList = _addList(fnGraph, <RdfTerm>[
        readKey,
        readOptA,
        readOptB,
      ]);
      fnGraph
        ..add(Triple(bodyConcat, Shnex.concat, concatList))
        ..add(Triple(_ex('SwitchOptFn'), Shacl.bodyExpression, ifSwitch));

      final sgNamed = ShapesGraph.compile(fnGraph);

      // Call with swKey = [ shnex:var "outerSecret" ] while passing scope: {'outerSecret': 'LEAK'}:
      // Because [ shnex:arg ex:swKey ] evaluates in ExpressionScope.empty {}, "outerSecret" MUST be unbound ()!
      final callGraph = _graph(const <Triple>[]);
      final callRoot = BlankNode('callRoot');
      final outerVarAttempt = BlankNode('outerVarAttempt');
      callGraph
        ..add(
          Triple(outerVarAttempt, Shnex.var_, Literal.string('outerSecret')),
        )
        ..add(Triple(callRoot, _ex('swKey'), outerVarAttempt));
      expect(
        sgNamed.evaluateExpression(
          sgNamed.compileExpression(callGraph, callRoot),
          callGraph,
          scope: <String, RdfTerm>{'outerSecret': Literal.string('LEAK')},
        ),
        isEmpty,
      );

      // Also test shared blank-node AST passed first to optA and in body to optB across two calls:
      final sharedConst = Literal.integer(1);
      final callWithA = BlankNode('callWithA');
      callGraph
        ..add(Triple(callWithA, _ex('swKey'), sharedConst))
        ..add(Triple(callWithA, _ex('optA'), sharedConst));
      expect(
        sgNamed.evaluateExpression(
          sgNamed.compileExpression(callGraph, callWithA),
          callGraph,
        ),
        equals(<RdfTerm>[Literal.integer(1), Literal.integer(99)]),
      );

      // 2. >= 2,000-depth progressing recursion on a custom list-parameter function in O(1) Dart stack!
      // Linked chain n0 -> n1 -> ... -> n2050 in dataGraph; custom function `ex:walkLeaf(node)`:
      // if exists([ shnex:pathValues ex:next ; shnex:focusNode [ shnex:arg 0 ] ])
      //   then ex:walkLeaf([ shnex:pathValues ex:next ; shnex:focusNode [ shnex:arg 0 ] ])
      //   else [ shnex:arg 0 ]
      const chainDepth = 2050;
      final walkShapes = _graph(<Triple>[
        Triple(
          _ex('walkLeaf'),
          Rdf.type,
          Shacl.classListParameterExpressionFunction,
        ),
        Triple(
          _ex('walkLeaf'),
          Rdfs.subClassOf,
          Shacl.classListParameterExpression,
        ),
      ]);
      final arg0 = BlankNode('arg0');
      final stepNext = BlankNode('stepNext');
      final hasNext = BlankNode('hasNext');
      final recCall = BlankNode('recCall');
      final walkIf = BlankNode('walkIf');
      walkShapes
        ..add(Triple(arg0, Shnex.arg, Literal.integer(0)))
        ..add(Triple(stepNext, Shnex.pathValues, _ex('next')))
        ..add(Triple(stepNext, Shnex.focusNode, arg0))
        ..add(Triple(hasNext, Shnex.exists, stepNext))
        ..add(Triple(recCall, _ex('walkLeaf'), stepNext))
        ..add(Triple(walkIf, Shnex.if_, hasNext))
        ..add(Triple(walkIf, Shnex.then, recCall))
        ..add(Triple(walkIf, Shnex.else_, arg0))
        ..add(Triple(_ex('walkLeaf'), Shacl.bodyExpression, walkIf));

      final walkSg = ShapesGraph.compile(walkShapes);
      final chainData = _graph(const <Triple>[]);
      for (var i = 0; i < chainDepth; i++) {
        chainData.add(
          Triple(
            IriTerm.parse('http://example.org/step$i'),
            _ex('next'),
            IriTerm.parse('http://example.org/step${i + 1}'),
          ),
        );
      }
      final startCall = BlankNode('startCall');
      chainData.add(
        Triple(
          startCall,
          _ex('walkLeaf'),
          IriTerm.parse('http://example.org/step0'),
        ),
      );
      final walkExpr = walkSg.compileExpression(chainData, startCall);
      expect(
        walkSg.evaluateExpression(
          walkExpr,
          chainData,
          options: ValidationOptions(
            quotas: ShaclQuotas(
              maxActiveRecursionDepth: 2500,
              maxEvaluationSteps: 2000000,
            ),
          ),
        ),
        equals(<RdfTerm>[IriTerm.parse('http://example.org/step$chainDepth')]),
      );

      // List-function error-precedes-unbound & >= 2-node body failure:
      final multiBodyShapes = _graph(<Triple>[
        Triple(
          _ex('multiOutFn'),
          Rdf.type,
          Shacl.classListParameterExpressionFunction,
        ),
        Triple(
          _ex('multiOutFn'),
          Rdfs.subClassOf,
          Shacl.classListParameterExpression,
        ),
      ]);
      final twoItems = _addList(multiBodyShapes, <RdfTerm>[
        Literal.integer(1),
        Literal.integer(2),
      ]);
      multiBodyShapes.add(
        Triple(_ex('multiOutFn'), Shacl.bodyExpression, twoItems),
      );
      final multiSg = ShapesGraph.compile(multiBodyShapes);

      // Unbound argument returns () without invoking the >= 2-node body!
      final unboundCallG = _graph(const <Triple>[]);
      final unboundCall = BlankNode();
      unboundCallG.add(Triple(unboundCall, _ex('multiOutFn'), BlankNode()));
      expect(
        multiSg.evaluateExpression(
          multiSg.compileExpression(unboundCallG, unboundCall),
          unboundCallG,
        ),
        isEmpty,
      );

      // Unbound arg 0 + multi-value arg 1 -> error precedes unbound!
      final errPrecedesG = _graph(const <Triple>[]);
      final errPrecedesCall = BlankNode();
      final twoArgVals = _addList(errPrecedesG, <RdfTerm>[
        Literal.integer(1),
        Literal.integer(2),
      ]);
      final callArgsList = _addList(errPrecedesG, <RdfTerm>[
        BlankNode(),
        twoArgVals,
      ]);
      errPrecedesG.add(
        Triple(errPrecedesCall, _ex('multiOutFn'), callArgsList),
      );
      expect(
        () => multiSg.evaluateExpression(
          multiSg.compileExpression(errPrecedesG, errPrecedesCall),
          errPrecedesG,
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // Bound argument invokes body -> >= 2-node body produces failure!
      final boundFailG = _graph(const <Triple>[]);
      final boundFailCall = BlankNode();
      boundFailG.add(
        Triple(boundFailCall, _ex('multiOutFn'), Literal.integer(1)),
      );
      expect(
        () => multiSg.evaluateExpression(
          multiSg.compileExpression(boundFailG, boundFailCall),
          boundFailG,
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // 3. Cyclic custom named-parameter function inside sh:values maintains
      // conforms() vs validate() ShaclEvaluationFailureException parity!
      final cycP = BlankNode('cycP');
      final cycBody = BlankNode('cycBody');
      final cycCall = BlankNode('cycCall');
      final cycParitySg = ShapesGraph.compile(
        _graph(<Triple>[
          Triple(
            _ex('CycFn'),
            Rdf.type,
            Shacl.classNamedParameterExpressionFunction,
          ),
          Triple(
            _ex('CycFn'),
            Rdfs.subClassOf,
            Shacl.classNamedParameterExpression,
          ),
          Triple(_ex('CycFn'), Shacl.parameter, cycP),
          Triple(cycP, Shacl.path, _ex('cycKey')),
          Triple(cycP, Shacl.keyParameter, Literal.boolean(true)),
          Triple(_ex('CycFn'), Shacl.bodyExpression, cycBody),
          Triple(cycBody, _ex('cycKey'), Literal.integer(1)),
          Triple(_ex('S1'), Shacl.targetNode, _ex('n1')),
          Triple(_ex('S1'), Shacl.datatype, Xsd.integer),
          Triple(_ex('S2'), Rdf.type, Shacl.classPropertyShape),
          Triple(_ex('S2'), Shacl.targetNode, _ex('n1')),
          Triple(_ex('S2'), Shacl.path, _ex('p')),
          Triple(_ex('S2'), Shacl.values, cycCall),
          Triple(cycCall, _ex('cycKey'), Literal.integer(1)),
        ]),
      );
      final failData = _graph(<Triple>[
        Triple(_ex('n1'), _ex('other'), Literal.string('violates S1 first')),
      ]);
      expect(
        () => cycParitySg.validate(failData),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      expect(
        () => cycParitySg.conforms(failData),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
    });
  });

  group('Phase 3: Derived-property chaining, dynamic sh:targetNode & 4-site dynamic sh:deactivated', () {
    test('separates (P.id, focusNode, isDefaultValue) across cross-shape sh:values '
        'and memoizes pure-shnex:sum diamond derived-property chains', () {
      // Two PropertyShapes on ex:tag targeting ex:Item:
      // P1 has sh:defaultValue "fallback" and sh:minCount 1;
      // P2 has sh:values "derived".
      // Node Expressions §4.1.4: propertyValues(item, ex:tag) unions asserted + P2.values
      // = {"derived"} (non-empty -> skips P1.defaultValue!).
      // Core §6.9.4.2: validating P1 directly sees pathMapping={} U P1.values={} -> falls back to P1.defaultValue={"fallback"}!
      final p1 = _ex('TagDefaultShape');
      final p2 = _ex('TagValuesShape');
      final splitSg = ShapesGraph.compile(
        _graph(<Triple>[
          Triple(_ex('Holder'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('Holder'), Shacl.targetClass, _ex('Item')),
          Triple(_ex('Holder'), Shacl.property, p1),
          Triple(_ex('Holder'), Shacl.property, p2),
          Triple(p1, Shacl.path, _ex('tag')),
          Triple(p1, Shacl.defaultValue, Literal.string('fallback')),
          Triple(p1, Shacl.hasValue, Literal.string('fallback')),
          Triple(p2, Shacl.path, _ex('tag')),
          Triple(p2, Shacl.values, Literal.string('derived')),
        ]),
      );
      final itemData = _graph(<Triple>[
        Triple(_ex('i1'), Rdf.type, _ex('Item')),
      ]);
      expect(
        splitSg.propertyValues(itemData, _ex('i1'), _ex('tag')),
        equals(<RdfTerm>{Literal.string('derived')}),
      );
      expect(splitSg.conforms(itemData), isTrue);

      // Diamond derived-property chain: ex:base -> ex:left, ex:right -> ex:total (via shnex:sum)
      final pBase = _ex('PBase');
      final pLeft = _ex('PLeft');
      final pRight = _ex('PRight');
      final pTotal = _ex('PTotal');
      final diamondClean = _graph(<Triple>[
        Triple(_ex('OrderShape'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('OrderShape'), Shacl.targetClass, _ex('Order')),
        Triple(_ex('OrderShape'), Shacl.property, pBase),
        Triple(_ex('OrderShape'), Shacl.property, pLeft),
        Triple(_ex('OrderShape'), Shacl.property, pRight),
        Triple(_ex('OrderShape'), Shacl.property, pTotal),
        Triple(pBase, Shacl.path, _ex('base')),
        Triple(pBase, Shacl.values, Literal.integer(10)),
        Triple(pLeft, Shacl.path, _ex('left')),
        Triple(pRight, Shacl.path, _ex('right')),
        Triple(pTotal, Shacl.path, _ex('total')),
        Triple(pTotal, Shacl.hasValue, Literal.integer(20)),
      ]);
      final pv1 = BlankNode('pv1');
      final pv2 = BlankNode('pv2');
      final pvL = BlankNode('pvL');
      final pvR = BlankNode('pvR');
      final concatLR = BlankNode('concatLR');
      final sumTotal = BlankNode('sumTotal');
      final lrList = _addList(diamondClean, <RdfTerm>[pvL, pvR]);
      diamondClean
        ..add(Triple(pv1, Shnex.pathValues, _ex('base')))
        ..add(Triple(pLeft, Shacl.values, pv1))
        ..add(Triple(pv2, Shnex.pathValues, _ex('base')))
        ..add(Triple(pRight, Shacl.values, pv2))
        ..add(Triple(pvL, Shnex.pathValues, _ex('left')))
        ..add(Triple(pvR, Shnex.pathValues, _ex('right')))
        ..add(Triple(concatLR, Shnex.concat, lrList))
        ..add(Triple(sumTotal, Shnex.sum, concatLR))
        ..add(Triple(pTotal, Shacl.values, sumTotal));

      final diamondSg = ShapesGraph.compile(diamondClean);
      final orderData = _graph(<Triple>[
        Triple(_ex('ord1'), Rdf.type, _ex('Order')),
      ]);
      expect(
        diamondSg.propertyValues(orderData, _ex('ord1'), _ex('total')),
        equals(<RdfTerm>{Literal.integer(20)}),
      );
      expect(diamondSg.conforms(orderData), isTrue);
    });

    test('evaluates dynamic sh:targetNode (focusNode = shape.id), isolates cycle-tainted '
        'target caches, and enforces strict {true, false} dynamic sh:deactivated across all 4 sites', () {
      // Dynamic sh:targetNode evaluates with focusNode = shape.id!
      // Dynamic shape-level sh:deactivated runs BEFORE ShapeAssignment recording across
      // whole-graph targets AND explicit-shape validateNode, plus nested shapes and reifiers!
      final targetExpr = BlankNode('targetExpr');
      final shapeDeactExpr = BlankNode('shapeDeactExpr');
      final nestedDeactExpr = BlankNode('nestedDeactExpr');
      final reifierDeactExpr = BlankNode('reifierDeactExpr');
      final reifierNode = BlankNode('reifierNode');
      final mainShape = _ex('MainDynamicShape');
      final nestedShape = _ex('NestedDynamicShape');

      final dynGraph = _graph(<Triple>[
        Triple(mainShape, Rdf.type, Shacl.classNodeShape),
        Triple(mainShape, Shacl.targetNode, targetExpr),
        Triple(targetExpr, Shnex.pathValues, _ex('configuredTarget')),
        Triple(mainShape, Shacl.deactivated, shapeDeactExpr),
        Triple(mainShape, Shacl.node, nestedShape),
        Triple(mainShape, Shacl.datatype, Xsd.integer),
        Triple(nestedShape, Rdf.type, Shacl.classNodeShape),
        Triple(nestedShape, Shacl.deactivated, nestedDeactExpr),
        Triple(nestedShape, Shacl.datatype, Xsd.integer),
        Triple(
          reifierNode,
          Rdf.reifies,
          TripleTerm.from(mainShape, Shacl.datatype, Xsd.integer),
        ),
        Triple(reifierNode, Shacl.deactivated, reifierDeactExpr),
      ]);
      final pvSkipMain = BlankNode('s1');
      final pvSkipNested = BlankNode('s2');
      final pvSkipReifier = BlankNode('s3');
      dynGraph
        ..add(Triple(pvSkipMain, Shnex.pathValues, _ex('skipMain')))
        ..add(Triple(shapeDeactExpr, Shnex.exists, pvSkipMain))
        ..add(Triple(pvSkipNested, Shnex.pathValues, _ex('skipNested')))
        ..add(Triple(nestedDeactExpr, Shnex.exists, pvSkipNested))
        ..add(Triple(pvSkipReifier, Shnex.pathValues, _ex('skipReifier')))
        ..add(Triple(reifierDeactExpr, Shnex.exists, pvSkipReifier));

      final sg = ShapesGraph.compile(dynGraph);

      final data = _graph(<Triple>[
        // Configure targets on mainShape inside dataGraph!
        Triple(mainShape, _ex('configuredTarget'), _ex('SkippedNode')),
        Triple(mainShape, _ex('configuredTarget'), _ex('ActiveExemptNode')),
        Triple(mainShape, _ex('configuredTarget'), _ex('ActiveFailingNode')),
        // SkippedNode dynamically deactivates mainShape -> 0 assignments, 0 results!
        Triple(_ex('SkippedNode'), _ex('skipMain'), Literal.boolean(true)),
        // ActiveExemptNode activates mainShape, but dynamically deactivates nestedShape AND reifier!
        Triple(
          _ex('ActiveExemptNode'),
          _ex('skipNested'),
          Literal.boolean(true),
        ),
        Triple(
          _ex('ActiveExemptNode'),
          _ex('skipReifier'),
          Literal.boolean(true),
        ),
        // ActiveFailingNode deactivates nestedShape, leaves reifier active -> 1 datatype violation!
        Triple(
          _ex('ActiveFailingNode'),
          _ex('skipNested'),
          Literal.boolean(true),
        ),
      ]);

      final report = sg.validate(
        data,
        options: const ValidationOptions(includeShapeAssignments: true),
      );
      expect(report.conforms, isFalse);
      expect(report.results, hasLength(1));
      expect(report.results.single.focusNode, equals(_ex('ActiveFailingNode')));
      // SkippedNode was dynamically deactivated BEFORE recordAssignment!
      expect(
        report.assignments!.map((a) => a.focusNode).toSet(),
        equals(<RdfTerm>{_ex('ActiveExemptNode'), _ex('ActiveFailingNode')}),
      );

      // Explicit-shape validateNode on SkippedNode ALSO suppresses assignment!
      final singleRep = sg.validateNode(
        data,
        _ex('SkippedNode'),
        shapeId: mainShape,
        options: const ValidationOptions(includeShapeAssignments: true),
      );
      expect(singleRep.conforms, isTrue);
      expect(singleRep.assignments, isEmpty);

      // Dynamic sh:deactivated returning "1"^^xsd:boolean raises ShaclEvaluationFailureException!
      final badDeactExpr = BlankNode('badDeact');
      final badDeactSg = ShapesGraph.compile(
        _graph(<Triple>[
          Triple(_ex('BadDeactS'), Shacl.targetNode, _ex('x')),
          Triple(_ex('BadDeactS'), Shacl.deactivated, badDeactExpr),
          Triple(badDeactExpr, Shnex.pathValues, _ex('flag')),
        ]),
      );
      expect(
        () => badDeactSg.validate(
          _graph(<Triple>[
            Triple(_ex('x'), _ex('flag'), Literal.typed('1', Xsd.boolean)),
          ]),
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // TargetResolutionKey direct self-cycle (`S sh:targetNode [ shnex:pathValues ex:p ]`
      // where `P` on `ex:p` has parent `S`) aborts cleanly with ShaclEvaluationFailureException!
      final cycTargetExpr = BlankNode('cycT');
      final cycProp = _ex('CycProp');
      final cycTargetSg = ShapesGraph.compile(
        _graph(<Triple>[
          Triple(_ex('CycS'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('CycS'), Shacl.targetNode, cycTargetExpr),
          Triple(cycTargetExpr, Shnex.pathValues, _ex('derivedTarget')),
          Triple(_ex('CycS'), Shacl.property, cycProp),
          Triple(cycProp, Shacl.path, _ex('derivedTarget')),
          Triple(cycProp, Shacl.values, _ex('n1')),
        ]),
      );
      expect(
        () => cycTargetSg.validate(_graph(const <Triple>[])),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // Cycle-contingent `_targetNodesCache` & `_uniqueValuesIndexCache` isolation:
      // OuterShape has `sh:targetWhere InnerUvShape`.
      // InnerUvShape has `sh:targetNode ex:u1`, `sh:targetWhere SomeValBridge`, and `sh:uniqueValuesFor ex:k`.
      // SomeValBridge has `sh:path ex:cand ; sh:someValue OuterShape`:
      // While resolving `targetNodes(OuterShape)` (OuterShape's TargetResolutionKey open at depth 0!):
      //   cand1 (`ex:u2`) has `ex:cand -> ex:bad` (re-enters OuterShape? No: `SomeValBridge` tests `sh:node` / `sh:targetWhere`):
      //   When `InnerUvShape` resolves `targetNodes(InnerUvShape)` *inside* `OuterShape(u2)` (`ShapeConformanceKey(OuterShape, u2)` open at depth 0):
      //     `SomeValBridge` on `u2` has values `[u2, u1]` against `OuterShape`:
      //     - `(OuterShape, u2)` hits `ShapeConformanceKey(OuterShape, u2)` cycle (taint = 0!),
      //     - `(OuterShape, u1)` conforms (absorbing the sibling failure via `sh:someValue`, but keeping `minCycleDepth = 0`!).
      //   So `targetNodes(InnerUvShape)` inside `(OuterShape, u2)` includes `u2` ONLY under `minCycleDepth = 0`
      //   and MUST NOT poison `_targetNodesCache[InnerUvShape]` or `_uniqueValuesIndexCache` for top-level `InnerUvShape`!
      final outerS = _ex('OuterCycS');
      final gateShape = _ex('MustCheckInnerGate');
      final innerUv = _ex('InnerUvS');
      final bridgeProp = _ex('BridgeProp');
      final taintIsolationSg = ShapesGraph.compile(
        _graph(<Triple>[
          Triple(gateShape, Rdf.type, Shacl.classPropertyShape),
          Triple(gateShape, Shacl.path, _ex('checkInner')),
          Triple(gateShape, Shacl.hasValue, Literal.boolean(true)),
          Triple(outerS, Rdf.type, Shacl.classNodeShape),
          Triple(outerS, Shacl.targetNode, _ex('u2')),
          Triple(outerS, Shacl.condition, gateShape),
          Triple(outerS, Shacl.node, innerUv),
          Triple(innerUv, Rdf.type, Shacl.classNodeShape),
          Triple(innerUv, Shacl.targetNode, _ex('u1')),
          Triple(innerUv, Shacl.targetWhere, bridgeProp),
          Triple(innerUv, Shacl.uniqueValuesFor, _ex('k')),
          Triple(bridgeProp, Rdf.type, Shacl.classPropertyShape),
          Triple(bridgeProp, Shacl.path, _ex('cand')),
          Triple(bridgeProp, Shacl.someValue, outerS),
        ]),
      );
      final taintData = _graph(<Triple>[
        Triple(_ex('u1'), _ex('k'), Literal.string('same')),
        Triple(_ex('u2'), _ex('k'), Literal.string('same')),
        Triple(_ex('u2'), _ex('checkInner'), Literal.boolean(true)),
        // u2 has cand -> u2 (hits OuterCycS cycle!) and cand -> u3 (skips InnerUvS via sh:condition gateShape!)
        Triple(_ex('u2'), _ex('cand'), _ex('u2')),
        Triple(_ex('u2'), _ex('cand'), _ex('u3')),
      ]);
      final taintReport = taintIsolationSg.validate(taintData);
      expect(taintReport.conforms, isFalse);
      expect(
        taintReport.results.map((r) => r.focusNode).toSet(),
        equals(<RdfTerm>{_ex('u1'), _ex('u2')}),
      );
    });
  });

  group('Phase 4: All 77 sparql:* functions, quotas, memo isolation & Dynamic SHACL', () {
    test('evaluates all 77 sparql:* functions (5 special forms + 72 strict scalar '
        'operators, NaN, substr BigInt/IEEE-754 bounds, lazy regex/replace, '
        'dates, and crypto hashes)', () {
      final sg = ShapesGraph.compile(_graph(const <Triple>[]));
      final emptyData = _graph(const <Triple>[]);
      final pinnedNow = XsdDatatypes.dateTime.decode(
        '2026-11-16T09:15:30.5-05:00',
      );
      final baseIri = Iri.parse('https://example.org/dir/doc.ttl');

      List<RdfTerm> evalSparql(
        IriTerm fn,
        List<RdfTerm> Function(Graph eg) buildArgs, {
        RdfTerm? focus,
        Map<String, RdfTerm> scope = const <String, RdfTerm>{},
        Iri? customBase = const Object() is Iri ? null : null,
        bool withBase = true,
        int seed = 7,
      }) {
        final eg = _graph(const <Triple>[]);
        final root = BlankNode();
        final argTerms = buildArgs(eg);
        eg.add(Triple(root, fn, _addList(eg, argTerms)));
        return sg.evaluateExpression(
          sg.compileExpression(eg, root),
          emptyData,
          focusNode: focus,
          scope: scope,
          options: ValidationOptions(
            baseIri: withBase ? (customBase ?? baseIri) : null,
            now: pinnedNow,
            random: Random(seed),
          ),
        );
      }

      BlankNode sparqlCall(Graph eg, IriTerm fn, List<RdfTerm> args) {
        final b = BlankNode();
        eg.add(Triple(b, fn, _addList(eg, args)));
        return b;
      }

      BlankNode varRef(Graph eg, String name) {
        final b = BlankNode();
        eg.add(Triple(b, Shnex.var_, Literal.string(name)));
        return b;
      }

      // 1. Special forms (5): bound, coalesce, if, logical-and, logical-or + error precedes unbound.
      expect(
        evalSparql(SparqlExpr.bound, (eg) => <RdfTerm>[varRef(eg, 'missing')]),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        evalSparql(
          SparqlExpr.bound,
          (eg) => <RdfTerm>[varRef(eg, 'x')],
          scope: <String, RdfTerm>{'x': Literal.integer(1)},
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(SparqlExpr.coalesce, (eg) {
          final multi = _addList(eg, <RdfTerm>[
            Literal.integer(1),
            Literal.integer(2),
          ]);
          return <RdfTerm>[
            varRef(eg, 'missing'),
            sparqlCall(eg, SparqlExpr.divide, <RdfTerm>[
              Literal.integer(1),
              Literal.integer(0),
            ]),
            multi,
            Literal.string('winner'),
            // Never evaluated (would throw regexBackreference quota if reached!):
            sparqlCall(eg, SparqlExpr.regex, <RdfTerm>[
              Literal.string('aa'),
              Literal.string(r'(a)\1'),
            ]),
          ];
        }),
        equals(<RdfTerm>[Literal.string('winner')]),
      );
      expect(
        () => evalSparql(SparqlExpr.coalesce, (_) => const <RdfTerm>[]),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      // sparql:if skips unchosen branch (even with invalid regex / backreference)
      // and fails if the chosen branch returns 0 nodes!
      expect(
        evalSparql(
          SparqlExpr.if_,
          (eg) => <RdfTerm>[
            Literal.integer(42), // EBV == true
            Literal.string('thenVal'),
            sparqlCall(eg, SparqlExpr.regex, <RdfTerm>[
              Literal.string('aa'),
              Literal.string(r'(a)\1'),
            ]),
          ],
        ),
        equals(<RdfTerm>[Literal.string('thenVal')]),
      );
      expect(
        () => evalSparql(
          SparqlExpr.if_,
          (eg) => <RdfTerm>[
            Literal.boolean(false),
            Literal.string('ok'),
            varRef(eg, 'unboundElse'),
          ],
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      // logical-and & logical-or 3-valued truth tables:
      expect(
        evalSparql(
          SparqlExpr.logicalAnd,
          (eg) => <RdfTerm>[Literal.boolean(false), varRef(eg, 'unbound')],
        ),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        evalSparql(
          SparqlExpr.logicalAnd,
          (eg) => <RdfTerm>[
            sparqlCall(eg, SparqlExpr.abs, <RdfTerm>[Literal.string('err')]),
            Literal.integer(0), // EBV == false
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        () => evalSparql(
          SparqlExpr.logicalAnd,
          (eg) => <RdfTerm>[Literal.boolean(true), varRef(eg, 'unbound')],
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      expect(
        evalSparql(
          SparqlExpr.logicalOr,
          (eg) => <RdfTerm>[
            varRef(eg, 'unbound'),
            Literal.string('nonEmptyTrue'),
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        () => evalSparql(
          SparqlExpr.logicalOr,
          (eg) => <RdfTerm>[Literal.boolean(false), varRef(eg, 'unbound')],
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      // Strict scalar precedence: error precedes unbound in both positions!
      expect(
        () => evalSparql(
          SparqlExpr.plus,
          (eg) => <RdfTerm>[
            varRef(eg, 'unbound'),
            sparqlCall(eg, SparqlExpr.abs, <RdfTerm>[Literal.string('err')]),
          ],
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      expect(
        () => evalSparql(
          SparqlExpr.plus,
          (eg) => <RdfTerm>[
            sparqlCall(eg, SparqlExpr.abs, <RdfTerm>[Literal.string('err')]),
            varRef(eg, 'unbound'),
          ],
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      expect(
        evalSparql(
          SparqlExpr.plus,
          (eg) => <RdfTerm>[Literal.integer(5), varRef(eg, 'unbound')],
        ),
        isEmpty,
      );

      // 2. Numeric & Algebraic (11): plus, subtract, multiply, divide, unary-minus,
      // unary-plus, abs, round, ceil, floor, rand.
      expect(
        evalSparql(
          SparqlExpr.plus,
          (_) => <RdfTerm>[Literal.typed('38', Xsd.byte), Literal.integer(4)],
        ),
        equals(<RdfTerm>[Literal.integer(42)]),
      );
      expect(
        evalSparql(
          SparqlExpr.subtract,
          (_) => <RdfTerm>[Literal.integer(50), Literal.integer(8)],
        ),
        equals(<RdfTerm>[Literal.integer(42)]),
      );
      expect(
        evalSparql(
          SparqlExpr.multiply,
          (_) => <RdfTerm>[Literal.integer(6), Literal.integer(7)],
        ),
        equals(<RdfTerm>[Literal.integer(42)]),
      );
      expect(
        evalSparql(
          SparqlExpr.divide,
          (_) => <RdfTerm>[Literal.integer(84), Literal.integer(2)],
        ),
        equals(<RdfTerm>[Literal.typed('42', Xsd.decimal)]),
      );
      expect(
        evalSparql(
          SparqlExpr.divide,
          (_) => <RdfTerm>[Literal.integer(1), Literal.integer(3)],
        ),
        equals(<RdfTerm>[
          Literal.typed('0.3333333333333333333333333333333333', Xsd.decimal),
        ]),
      );
      expect(
        evalSparql(SparqlExpr.unaryMinus, (_) => <RdfTerm>[Literal.integer(5)]),
        equals(<RdfTerm>[Literal.integer(-5)]),
      );
      expect(
        evalSparql(
          SparqlExpr.unaryPlus,
          (_) => <RdfTerm>[Literal.typed('005', Xsd.short)],
        ),
        equals(<RdfTerm>[Literal.integer(5)]),
      );
      expect(
        evalSparql(
          SparqlExpr.abs,
          (_) => <RdfTerm>[Literal.typed('-4.50', Xsd.decimal)],
        ),
        equals(<RdfTerm>[Literal.typed('4.5', Xsd.decimal)]),
      );
      expect(
        evalSparql(
          SparqlExpr.round,
          (_) => <RdfTerm>[Literal.typed('-2.5', Xsd.decimal)],
        ),
        equals(<RdfTerm>[Literal.typed('-2', Xsd.decimal)]),
      );
      expect(
        evalSparql(SparqlExpr.round, (_) => <RdfTerm>[Literal.double(-0.5)]),
        equals(<RdfTerm>[Literal.double(-0.0)]),
      );
      expect(
        evalSparql(
          SparqlExpr.ceil,
          (_) => <RdfTerm>[Literal.typed('-2.5', Xsd.decimal)],
        ),
        equals(<RdfTerm>[Literal.typed('-2', Xsd.decimal)]),
      );
      expect(
        evalSparql(
          SparqlExpr.floor,
          (_) => <RdfTerm>[Literal.typed('-2.5', Xsd.decimal)],
        ),
        equals(<RdfTerm>[Literal.typed('-3', Xsd.decimal)]),
      );
      final rand1 = evalSparql(
        SparqlExpr.rand,
        (_) => const <RdfTerm>[],
        seed: 99,
      );
      final rand2 = evalSparql(
        SparqlExpr.rand,
        (_) => const <RdfTerm>[],
        seed: 99,
      );
      expect(rand1, equals(rand2));
      expect((rand1.single as Literal).datatype, equals(Xsd.double));

      // 3. Relational, Equality, & Logical (9):
      final nanD = Literal.double(double.nan);
      expect(
        evalSparql(SparqlExpr.logicalNot, (_) => <RdfTerm>[Literal.string('')]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(SparqlExpr.equals, (_) => <RdfTerm>[nanD, nanD]),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        evalSparql(SparqlExpr.notEquals, (_) => <RdfTerm>[nanD, nanD]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(SparqlExpr.sameValue, (_) => <RdfTerm>[nanD, nanD]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(
          SparqlExpr.sameTerm,
          (_) => <RdfTerm>[
            Literal.typed('01', Xsd.integer),
            Literal.integer(1),
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      for (final relOp in <IriTerm>[
        SparqlExpr.lessThan,
        SparqlExpr.lessThanOrEqual,
        SparqlExpr.greaterThan,
        SparqlExpr.greaterThanOrEqual,
      ]) {
        // NaN vs numeric returns false (NOT evaluationFailure!).
        expect(
          evalSparql(relOp, (_) => <RdfTerm>[nanD, Literal.integer(0)]),
          equals(<RdfTerm>[Literal.boolean(false)]),
        );
        // NaN vs non-numeric raises evaluationFailure!
        expect(
          () => evalSparql(relOp, (_) => <RdfTerm>[nanD, Literal.string('a')]),
          throwsA(isA<ShaclEvaluationFailureException>()),
        );
      }
      expect(
        evalSparql(
          SparqlExpr.lessThan,
          (_) => <RdfTerm>[Literal.integer(2), Literal.double(3.0)],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(
          SparqlExpr.greaterThanOrEqual,
          (_) => <RdfTerm>[
            Literal.integer(3),
            Literal.typed('3.0', Xsd.decimal),
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );

      // 4. RDF Terms & Triple Terms (24):
      final dirLit = Literal.langString('shalom', 'he', BaseDirection.rtl);
      final langLit = Literal.langString('bonjour', 'fr');
      expect(
        evalSparql(SparqlExpr.isIri, (_) => <RdfTerm>[_ex('a')]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(SparqlExpr.isUri, (_) => <RdfTerm>[_ex('a')]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(
          SparqlExpr.isBlank,
          (eg) => <RdfTerm>[
            sparqlCall(eg, SparqlExpr.bnode, const <RdfTerm>[]),
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(SparqlExpr.isLiteral, (_) => <RdfTerm>[dirLit]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(
          SparqlExpr.isNumeric,
          (_) => <RdfTerm>[Literal.typed('bad', Xsd.integer)],
        ),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        evalSparql(SparqlExpr.str, (_) => <RdfTerm>[_ex('res')]),
        equals(<RdfTerm>[Literal.string('http://example.org/res')]),
      );
      expect(
        evalSparql(SparqlExpr.lang, (_) => <RdfTerm>[dirLit]),
        equals(<RdfTerm>[Literal.string('he')]),
      );
      expect(
        evalSparql(SparqlExpr.langdir, (_) => <RdfTerm>[dirLit]),
        equals(<RdfTerm>[Literal.string('rtl')]),
      );
      expect(
        evalSparql(SparqlExpr.langdir, (_) => <RdfTerm>[langLit]),
        equals(<RdfTerm>[Literal.string('')]),
      );
      expect(
        evalSparql(SparqlExpr.hasLang, (_) => <RdfTerm>[_ex('notLit')]),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        evalSparql(SparqlExpr.hasLang, (_) => <RdfTerm>[langLit]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(SparqlExpr.hasLangdir, (_) => <RdfTerm>[langLit]),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        evalSparql(SparqlExpr.hasLangdir, (_) => <RdfTerm>[dirLit]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(SparqlExpr.datatype, (_) => <RdfTerm>[dirLit]),
        equals(<RdfTerm>[Rdf.dirLangString]),
      );
      // iri / uri: IriTerm passthrough, schemed string, relative string with & without baseIri!
      expect(
        evalSparql(SparqlExpr.iri, (_) => <RdfTerm>[_ex('keep')]),
        equals(<RdfTerm>[_ex('keep')]),
      );
      expect(
        evalSparql(
          SparqlExpr.uri,
          (_) => <RdfTerm>[Literal.string('../sub/item#frag')],
        ),
        equals(<RdfTerm>[IriTerm.parse('https://example.org/sub/item#frag')]),
      );
      expect(
        () => evalSparql(
          SparqlExpr.iri,
          (_) => <RdfTerm>[Literal.string('rel/path')],
          withBase: false,
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      // bnode: 0-arg fresh vs 1-arg shared within activationFrame and fresh per flatMap element!
      expect(
        evalSparql(
          SparqlExpr.sameTerm,
          (eg) => <RdfTerm>[
            sparqlCall(eg, SparqlExpr.bnode, const <RdfTerm>[]),
            sparqlCall(eg, SparqlExpr.bnode, const <RdfTerm>[]),
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(false)]),
      );
      expect(
        evalSparql(
          SparqlExpr.sameTerm,
          (eg) => <RdfTerm>[
            sparqlCall(eg, SparqlExpr.bnode, <RdfTerm>[Literal.string('k')]),
            sparqlCall(eg, SparqlExpr.bnode, <RdfTerm>[Literal.string('k')]),
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      final fmGraph = _graph(const <Triple>[]);
      final fmRoot = BlankNode();
      fmGraph
        ..add(
          Triple(
            fmRoot,
            Shnex.flatMap,
            sparqlCall(fmGraph, SparqlExpr.bnode, <RdfTerm>[
              Literal.string('k'),
            ]),
          ),
        )
        ..add(
          Triple(
            fmRoot,
            Shnex.nodes,
            _addList(fmGraph, <RdfTerm>[_ex('e1'), _ex('e2')]),
          ),
        );
      final fmBnodes = sg.evaluateExpression(
        sg.compileExpression(fmGraph, fmRoot),
        emptyData,
      );
      expect(fmBnodes, hasLength(2));
      expect(fmBnodes[0], isA<BlankNode>());
      expect(fmBnodes[0], isNot(equals(fmBnodes[1])));

      // strdt, strlang, strlangdir:
      expect(
        evalSparql(
          SparqlExpr.strdt,
          (_) => <RdfTerm>[Literal.string('42'), Xsd.integer],
        ),
        equals(<RdfTerm>[Literal.integer(42)]),
      );
      expect(
        () => evalSparql(
          SparqlExpr.strdt,
          (_) => <RdfTerm>[Literal.string('hi'), Rdf.langString],
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      expect(
        evalSparql(
          SparqlExpr.strlang,
          (_) => <RdfTerm>[Literal.string('hi'), Literal.string('en-US')],
        ),
        equals(<RdfTerm>[Literal.langString('hi', 'en-US')]),
      );
      // Rejects language-tagged arguments on strlang and strlangdir!
      expect(
        () => evalSparql(
          SparqlExpr.strlang,
          (_) => <RdfTerm>[langLit, Literal.string('en')],
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      expect(
        evalSparql(
          SparqlExpr.strlangdir,
          (_) => <RdfTerm>[
            Literal.string('hi'),
            Literal.string('en'),
            Literal.string('ltr'),
          ],
        ),
        equals(<RdfTerm>[Literal.langString('hi', 'en', BaseDirection.ltr)]),
      );
      expect(
        () => evalSparql(
          SparqlExpr.strlangdir,
          (_) => <RdfTerm>[
            Literal.string('hi'),
            Literal.string('en'),
            Literal.langString('ltr', 'en'),
          ],
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      final uuidTerm = evalSparql(
        SparqlExpr.uuid,
        (_) => const <RdfTerm>[],
      ).single;
      final strUuidTerm = evalSparql(
        SparqlExpr.struuid,
        (_) => const <RdfTerm>[],
      ).single;
      expect(uuidTerm, isA<IriTerm>());
      expect(
        (uuidTerm as IriTerm).value,
        matches(
          RegExp(
            r'^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      expect((strUuidTerm as Literal).datatype, equals(Xsd.string));

      final builtTt = evalSparql(
        SparqlExpr.triple,
        (_) => <RdfTerm>[_ex('s'), _ex('p'), Literal.integer(9)],
      ).single;
      expect(
        builtTt,
        equals(TripleTerm.from(_ex('s'), _ex('p'), Literal.integer(9))),
      );
      expect(
        evalSparql(SparqlExpr.isTriple, (_) => <RdfTerm>[builtTt]),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(SparqlExpr.subject, (_) => <RdfTerm>[builtTt]),
        equals(<RdfTerm>[_ex('s')]),
      );
      expect(
        evalSparql(SparqlExpr.predicate, (_) => <RdfTerm>[builtTt]),
        equals(<RdfTerm>[_ex('p')]),
      );
      expect(
        evalSparql(SparqlExpr.object, (_) => <RdfTerm>[builtTt]),
        equals(<RdfTerm>[Literal.integer(9)]),
      );

      // 5. Strings & Regex (14):
      final astralDir = Literal.langString('😀abc', 'en', BaseDirection.ltr);
      expect(
        evalSparql(SparqlExpr.strlen, (_) => <RdfTerm>[astralDir]),
        equals(<RdfTerm>[Literal.integer(4)]),
      );
      // substr: astral scalar indexing, (0, 3) -> first 2 code points, NaN, ±INF, and > 2^53 BigInt!
      expect(
        evalSparql(
          SparqlExpr.substr,
          (_) => <RdfTerm>[astralDir, Literal.integer(0), Literal.integer(3)],
        ),
        equals(<RdfTerm>[Literal.langString('😀a', 'en', BaseDirection.ltr)]),
      );
      expect(
        evalSparql(
          SparqlExpr.substr,
          (_) => <RdfTerm>[astralDir, Literal.double(double.negativeInfinity)],
        ),
        equals(<RdfTerm>[astralDir]),
      );
      expect(
        evalSparql(
          SparqlExpr.substr,
          (_) => <RdfTerm>[
            astralDir,
            Literal.double(double.negativeInfinity),
            Literal.double(double.infinity),
          ],
        ),
        equals(<RdfTerm>[Literal.langString('', 'en', BaseDirection.ltr)]),
      );
      expect(
        evalSparql(
          SparqlExpr.substr,
          (_) => <RdfTerm>[astralDir, nanD, Literal.integer(2)],
        ),
        equals(<RdfTerm>[Literal.langString('', 'en', BaseDirection.ltr)]),
      );
      final hugeNeg = Literal.bigInt(-BigInt.parse('100000000000000000000'));
      final hugePosPlus3 = Literal.bigInt(
        BigInt.parse('100000000000000000003'),
      );
      expect(
        evalSparql(
          SparqlExpr.substr,
          (_) => <RdfTerm>[Literal.string('12345'), hugeNeg, hugePosPlus3],
        ),
        equals(<RdfTerm>[Literal.string('12')]),
      );
      expect(
        evalSparql(SparqlExpr.ucase, (_) => <RdfTerm>[astralDir]),
        equals(<RdfTerm>[Literal.langString('😀ABC', 'en', BaseDirection.ltr)]),
      );
      expect(
        evalSparql(
          SparqlExpr.lcase,
          (_) => <RdfTerm>[Literal.langString('HI', 'en')],
        ),
        equals(<RdfTerm>[Literal.langString('hi', 'en')]),
      );
      expect(
        evalSparql(
          SparqlExpr.strstarts,
          (_) => <RdfTerm>[astralDir, Literal.string('😀')],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(
          SparqlExpr.strends,
          (_) => <RdfTerm>[astralDir, Literal.langString('bc', 'en')],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(
          SparqlExpr.contains,
          (_) => <RdfTerm>[
            astralDir,
            Literal.langString('ab', 'en', BaseDirection.ltr),
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(
          SparqlExpr.strbefore,
          (_) => <RdfTerm>[astralDir, Literal.string('b')],
        ),
        equals(<RdfTerm>[Literal.langString('😀a', 'en', BaseDirection.ltr)]),
      );
      expect(
        evalSparql(
          SparqlExpr.strbefore,
          (_) => <RdfTerm>[astralDir, Literal.string('zzz')],
        ),
        equals(<RdfTerm>[Literal.string('')]),
      );
      expect(
        evalSparql(
          SparqlExpr.strafter,
          (_) => <RdfTerm>[astralDir, Literal.string('a')],
        ),
        equals(<RdfTerm>[Literal.langString('bc', 'en', BaseDirection.ltr)]),
      );
      expect(
        evalSparql(
          SparqlExpr.concat,
          (_) => <RdfTerm>[
            Literal.langString('a', 'en', BaseDirection.ltr),
            Literal.langString('b', 'en', BaseDirection.ltr),
          ],
        ),
        equals(<RdfTerm>[Literal.langString('ab', 'en', BaseDirection.ltr)]),
      );
      expect(
        evalSparql(
          SparqlExpr.concat,
          (_) => <RdfTerm>[
            Literal.langString('a', 'en', BaseDirection.ltr),
            Literal.langString('b', 'en'),
          ],
        ),
        equals(<RdfTerm>[Literal.string('ab')]),
      );
      expect(
        evalSparql(
          SparqlExpr.langMatches,
          (_) => <RdfTerm>[Literal.string('en-GB'), Literal.string('*')],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      expect(
        evalSparql(
          SparqlExpr.encodeForUri,
          (_) => <RdfTerm>[
            Literal.langString('a 😀~', 'en', BaseDirection.ltr),
          ],
        ),
        equals(<RdfTerm>[Literal.string('a%20%F0%9F%98%80~')]),
      );
      expect(
        evalSparql(
          SparqlExpr.regex,
          (_) => <RdfTerm>[
            astralDir,
            Literal.string('^😀ABC\$'),
            Literal.string('i'),
          ],
        ),
        equals(<RdfTerm>[Literal.boolean(true)]),
      );
      // replace: $05 -> "", $100 -> group 1 + "00", 'q'/'qi' literal mode, and language preservation!
      expect(
        evalSparql(
          SparqlExpr.replace,
          (_) => <RdfTerm>[
            Literal.langString('x9y', 'en', BaseDirection.ltr),
            Literal.string('([0-9])'),
            Literal.string(r'[$05|$100]'),
          ],
        ),
        equals(<RdfTerm>[
          Literal.langString('x[|900]y', 'en', BaseDirection.ltr),
        ]),
      );
      expect(
        evalSparql(
          SparqlExpr.replace,
          (_) => <RdfTerm>[
            Literal.string('A.B.c'),
            Literal.string('.b.'),
            Literal.string(r'$1\raw'),
            Literal.string('qi'),
          ],
        ),
        equals(<RdfTerm>[Literal.string(r'A$1\rawc')]),
      );
      // FORX0001-FORX0004 are caught by sparql:coalesce, whereas \1 regexBackreference throws ShaclQuotaException!
      expect(
        evalSparql(
          SparqlExpr.coalesce,
          (eg) => <RdfTerm>[
            sparqlCall(eg, SparqlExpr.replace, <RdfTerm>[
              Literal.string('abc'),
              Literal.string('a*'), // FORX0003 matches ""
              Literal.string('x'),
            ]),
            sparqlCall(eg, SparqlExpr.replace, <RdfTerm>[
              Literal.string('abc'),
              Literal.string('a'),
              Literal.string(r'$x'), // FORX0004 bad $
            ]),
            Literal.string('caught-forx'),
          ],
        ),
        equals(<RdfTerm>[Literal.string('caught-forx')]),
      );
      expect(
        () => evalSparql(
          SparqlExpr.coalesce,
          (eg) => <RdfTerm>[
            sparqlCall(eg, SparqlExpr.replace, <RdfTerm>[
              Literal.string('aba'),
              Literal.string(r'(a)b\1'),
              Literal.string('x'),
            ]),
            Literal.string('unreachable'),
          ],
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.regexBackreference,
          ),
        ),
      );

      // 6. Date/Time (9): now, year, month, day (including xsd:date!), hours, minutes, seconds, timezone, tz.
      expect(
        evalSparql(SparqlExpr.now, (_) => const <RdfTerm>[]),
        equals(<RdfTerm>[Literal.fromXsd(pinnedNow, XsdDatatypes.dateTime)]),
      );
      final dateOnly = Literal.typed('2026-07-04Z', Xsd.date);
      expect(
        evalSparql(SparqlExpr.year, (_) => <RdfTerm>[dateOnly]),
        equals(<RdfTerm>[Literal.integer(2026)]),
      );
      expect(
        evalSparql(SparqlExpr.month, (_) => <RdfTerm>[dateOnly]),
        equals(<RdfTerm>[Literal.integer(7)]),
      );
      expect(
        evalSparql(SparqlExpr.day, (_) => <RdfTerm>[dateOnly]),
        equals(<RdfTerm>[Literal.integer(4)]),
      );
      expect(
        () => evalSparql(SparqlExpr.hours, (_) => <RdfTerm>[dateOnly]),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      final dtLit = Literal.fromXsd(pinnedNow, XsdDatatypes.dateTime);
      expect(
        evalSparql(SparqlExpr.hours, (_) => <RdfTerm>[dtLit]),
        equals(<RdfTerm>[Literal.integer(9)]),
      );
      expect(
        evalSparql(SparqlExpr.minutes, (_) => <RdfTerm>[dtLit]),
        equals(<RdfTerm>[Literal.integer(15)]),
      );
      expect(
        evalSparql(SparqlExpr.seconds, (_) => <RdfTerm>[dtLit]),
        equals(<RdfTerm>[Literal.typed('30.5', Xsd.decimal)]),
      );
      expect(
        evalSparql(SparqlExpr.timezone, (_) => <RdfTerm>[dtLit]),
        equals(<RdfTerm>[Literal.typed('-PT5H', Xsd.dayTimeDuration)]),
      );
      expect(
        evalSparql(SparqlExpr.tz, (_) => <RdfTerm>[dtLit]),
        equals(<RdfTerm>[Literal.string('-05:00')]),
      );

      // 7. Crypto Hashes (5): md5, sha1, sha256, sha384, sha512.
      expect(
        evalSparql(SparqlExpr.md5, (_) => <RdfTerm>[Literal.string('abc')]),
        equals(<RdfTerm>[Literal.string('900150983cd24fb0d6963f7d28e17f72')]),
      );
      expect(
        evalSparql(SparqlExpr.sha1, (_) => <RdfTerm>[Literal.string('abc')]),
        equals(<RdfTerm>[
          Literal.string('a9993e364706816aba3e25717850c26c9cd0d89d'),
        ]),
      );
      expect(
        evalSparql(SparqlExpr.sha256, (_) => <RdfTerm>[Literal.string('abc')]),
        equals(<RdfTerm>[
          Literal.string(
            'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
          ),
        ]),
      );
      expect(
        evalSparql(SparqlExpr.sha384, (_) => <RdfTerm>[Literal.string('abc')]),
        equals(<RdfTerm>[
          Literal.string(
            'cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed'
            '8086072ba1e7cc2358baeca134c825a7',
          ),
        ]),
      );
      expect(
        evalSparql(SparqlExpr.sha512, (_) => <RdfTerm>[Literal.string('abc')]),
        equals(<RdfTerm>[
          Literal.string(
            'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a'
            '2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f',
          ),
        ]),
      );
      expect(
        () => evalSparql(SparqlExpr.sha256, (_) => <RdfTerm>[langLit]),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
    });

    test('evaluates ex:AverageExpression diamond chain, enforces non-deterministic '
        '& coalesce minCycleDepth cache isolation, and aborts 2^30 string doubling '
        'and 1+cbdTripleCount report bursts via ShaclQuotaException', () {
      // 1. Custom named-parameter `ex:AverageExpression` (`sparql:divide` over `shnex:sum` and `shnex:count`)
      // chained across a diamond derived-property graph!
      final avgFunc = _ex('AverageExpression');
      final avgParam = BlankNode('avgParam');
      final avgBody = BlankNode('avgBody');
      final avgSum = BlankNode('avgSum');
      final avgCnt = BlankNode('avgCnt');
      final avgArg = BlankNode('avgArg');
      final scoreAProp = _ex('ScoreAProp');
      final scoreBProp = _ex('ScoreBProp');
      final meanProp = _ex('MeanProp');
      final sumAExpr = BlankNode('sumA');
      final pvRawA = BlankNode('pvRawA');
      final sumBExpr = BlankNode('sumB');
      final pvRawB = BlankNode('pvRawB');
      final callAvg = BlankNode('callAvg');
      final concatScores = BlankNode('concatScores');
      final pvA = BlankNode('pvA');
      final pvB = BlankNode('pvB');

      final emptyData = _graph(const <Triple>[]);
      final diamondShapes = _graph(<Triple>[
        Triple(avgFunc, Rdf.type, Shacl.classNamedParameterExpressionFunction),
        Triple(avgFunc, Rdfs.subClassOf, Shacl.classNamedParameterExpression),
        Triple(avgFunc, Shacl.parameter, avgParam),
        Triple(avgParam, Shacl.path, _ex('avgOf')),
        Triple(avgParam, Shacl.keyParameter, Literal.boolean(true)),
        Triple(avgFunc, Shacl.bodyExpression, avgBody),
        Triple(avgArg, Shnex.arg, _ex('avgOf')),
        Triple(avgSum, Shnex.sum, avgArg),
        Triple(avgCnt, Shnex.count, avgArg),
        Triple(
          avgBody,
          SparqlExpr.divide,
          _addList(_graph(const <Triple>[]), const <RdfTerm>[]),
        ),
      ]);
      diamondShapes.remove(Triple(avgBody, SparqlExpr.divide, Rdf.nil));
      diamondShapes
        ..add(
          Triple(
            avgBody,
            SparqlExpr.divide,
            _addList(diamondShapes, <RdfTerm>[avgSum, avgCnt]),
          ),
        )
        ..add(Triple(_ex('StudentShape'), Rdf.type, Shacl.classNodeShape))
        ..add(Triple(_ex('StudentShape'), Shacl.targetClass, _ex('Student')))
        ..add(Triple(_ex('StudentShape'), Shacl.property, scoreAProp))
        ..add(Triple(_ex('StudentShape'), Shacl.property, scoreBProp))
        ..add(Triple(_ex('StudentShape'), Shacl.property, meanProp))
        ..add(Triple(scoreAProp, Shacl.path, _ex('scoreA')))
        ..add(Triple(scoreAProp, Shacl.values, sumAExpr))
        ..add(Triple(pvRawA, Shnex.pathValues, _ex('rawA')))
        ..add(Triple(sumAExpr, Shnex.sum, pvRawA))
        ..add(Triple(scoreBProp, Shacl.path, _ex('scoreB')))
        ..add(Triple(scoreBProp, Shacl.values, sumBExpr))
        ..add(Triple(pvRawB, Shnex.pathValues, _ex('rawB')))
        ..add(Triple(sumBExpr, Shnex.sum, pvRawB))
        ..add(Triple(meanProp, Shacl.path, _ex('meanScore')))
        ..add(Triple(meanProp, Shacl.values, callAvg))
        ..add(Triple(callAvg, _ex('avgOf'), concatScores))
        ..add(Triple(pvA, Shnex.pathValues, _ex('scoreA')))
        ..add(Triple(pvB, Shnex.pathValues, _ex('scoreB')))
        ..add(
          Triple(
            concatScores,
            Shnex.concat,
            _addList(diamondShapes, <RdfTerm>[pvA, pvB]),
          ),
        );

      final diamondSg = ShapesGraph.compile(diamondShapes);
      final studentData = _graph(<Triple>[
        Triple(_ex('Stu1'), Rdf.type, _ex('Student')),
        Triple(_ex('Stu1'), _ex('rawA'), Literal.integer(10)),
        Triple(_ex('Stu1'), _ex('rawA'), Literal.integer(20)),
        Triple(_ex('Stu1'), _ex('rawB'), Literal.integer(45)),
      ]);
      expect(
        diamondSg.propertyValues(studentData, _ex('Stu1'), _ex('meanScore')),
        equals(<RdfTerm>{Literal.typed('37.5', Xsd.decimal)}),
      );

      // 2. Non-deterministic (`sparql:rand`) cache isolation: `RandGateShape`
      // uses `sparql:less-than ( [ sparql:rand () ] 0.5 )` inside `sh:expression`,
      // checked TWICE against the same node `ex:item` inside one run via two
      // sibling `sh:node` shapes: `_conformanceMemo` MUST NOT freeze the first draw!
      final randCall = BlankNode('randCall');
      final ltHalf = BlankNode('ltHalf');
      final nonDetShapes = _graph(<Triple>[
        Triple(_ex('RandShape'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('RandShape'), Shacl.expression, ltHalf),
        Triple(randCall, SparqlExpr.rand, Rdf.nil),
        Triple(_ex('Check1'), Shacl.targetNode, _ex('item')),
        Triple(_ex('Check1'), Shacl.node, _ex('RandShape')),
        Triple(_ex('Check2'), Shacl.targetNode, _ex('item')),
        Triple(_ex('Check2'), Shacl.node, _ex('RandShape')),
      ]);
      nonDetShapes.add(
        Triple(
          ltHalf,
          SparqlExpr.lessThan,
          _addList(nonDetShapes, <RdfTerm>[randCall, Literal.double(0.5)]),
        ),
      );
      final nonDetSg = ShapesGraph.compile(nonDetShapes);
      // Seed 1: first two `nextDouble()` draws in Dart VM/JS/Wasm straddle or
      // test across seeds until one seed yields 1 pass + 1 fail in the same run!
      var sawSplitOutcomeInSingleRun = false;
      for (var seed = 0; seed < 32; seed++) {
        final rngProbe = Random(seed);
        final d1 = rngProbe.nextDouble() < 0.5;
        final d2 = rngProbe.nextDouble() < 0.5;
        if (d1 != d2) {
          final rep = nonDetSg.validate(
            _graph(const <Triple>[]),
            options: ValidationOptions(random: Random(seed)),
          );
          expect(rep.results, hasLength(1));
          sawSplitOutcomeInSingleRun = true;
          break;
        }
      }
      expect(sawSplitOutcomeInSingleRun, isTrue);

      // 3. `sparql:coalesce` `minCycleDepth` `_derivedValuesMemo` isolation:
      // P1 (`ex:p1`) -> `[ sparql:plus ( [ shnex:pathValues ex:p2 ] 1 ) ]`
      // P2 (`ex:p2`) -> `[ sparql:coalesce ( [ shnex:pathValues ex:p1 ] 10 ) ]`
      // Evaluating `ex:p1` opens `P1` at depth 0 -> `P2` at depth 1 -> `P1` cycle (depth 0)
      // absorbed by `coalesce` in `P2` yielding `10` (with `minCycleDepth = 0 < P2's depth 1`!),
      // so `P1` yields `11` AND `P2` MUST NOT cache `10`! When `ex:p2` is subsequently queried
      // directly in the SAME run (e.g. via `shnex:concat ( [pathValues p1] [pathValues p2] )`),
      // `P2` opens at depth 0 -> `P1` at depth 1 -> `P2` cycle -> `P1` fails -> `coalesce`
      // falls back to `10` cleanly; even stronger, if `P2` instead computes `10` on fallback and
      // `P1` adds `1` (`11`), then querying `P2` directly when `P1` is NOT open evaluates
      // `P1` -> `11` so `P2` yields `11` (whereas poisoned cache on `P2` would wrongly return `10`!).
      final p1Shape = _ex('CoalesceP1');
      final p2Shape = _ex('CoalesceP2');
      final p1Expr = BlankNode('p1Expr');
      final p1ReadP2 = BlankNode('p1ReadP2');
      final p1Coalesce = BlankNode('p1Coalesce');
      final p2Expr = BlankNode('p2Expr');
      final p2ReadP1 = BlankNode('p2ReadP1');
      final bothQuery = BlankNode('bothQuery');
      final qP1 = BlankNode('qP1');
      final qP2 = BlankNode('qP2');
      final coalesceCycleG = _graph(<Triple>[
        Triple(p1Shape, Rdf.type, Shacl.classPropertyShape),
        Triple(p1Shape, Shacl.targetNode, _ex('n')),
        Triple(p1Shape, Shacl.path, _ex('p1')),
        Triple(p1Shape, Shacl.values, p1Expr),
        Triple(p1ReadP2, Shnex.pathValues, _ex('p2')),
        Triple(p2Shape, Rdf.type, Shacl.classPropertyShape),
        Triple(p2Shape, Shacl.targetNode, _ex('n')),
        Triple(p2Shape, Shacl.path, _ex('p2')),
        Triple(p2Shape, Shacl.values, p2Expr),
        Triple(p2ReadP1, Shnex.pathValues, _ex('p1')),
        Triple(qP1, Shnex.pathValues, _ex('p1')),
        Triple(qP2, Shnex.pathValues, _ex('p2')),
      ]);
      // P1 = plus(coalesce(p2, 5), 1); P2 = coalesce(p1, 100)
      // 1) Query p1 first: P1(d=0) -> P2(d=1) -> p1 cycle(d=0)! P2 absorbs cycle (minCycleDepth=0 < 1, NOT cached!) and returns 100 -> P1 returns 101 (minCycleDepth=0 >= 0, cached!).
      // 2) Query p2 second in the SAME run: P2 reads P1 (= 101!) -> P2 returns 101! (If P2 had cached 100 during step 1, step 2 would return 100 instead of 101!)
      coalesceCycleG
        ..add(
          Triple(
            p1Coalesce,
            SparqlExpr.coalesce,
            _addList(coalesceCycleG, <RdfTerm>[p1ReadP2, Literal.integer(5)]),
          ),
        )
        ..add(
          Triple(
            p1Expr,
            SparqlExpr.plus,
            _addList(coalesceCycleG, <RdfTerm>[p1Coalesce, Literal.integer(1)]),
          ),
        )
        ..add(
          Triple(
            p2Expr,
            SparqlExpr.coalesce,
            _addList(coalesceCycleG, <RdfTerm>[p2ReadP1, Literal.integer(100)]),
          ),
        )
        ..add(
          Triple(
            bothQuery,
            Shnex.concat,
            _addList(coalesceCycleG, <RdfTerm>[qP1, qP2]),
          ),
        );
      final coalesceSg = ShapesGraph.compile(coalesceCycleG);
      expect(
        coalesceSg.evaluateExpression(
          coalesceSg.compileExpression(coalesceCycleG, bothQuery),
          _graph(const <Triple>[]),
          focusNode: _ex('n'),
        ),
        equals(<RdfTerm>[Literal.integer(101), Literal.integer(101)]),
      );

      // 4. Exponential `2^30`-code-unit `sparql:concat` & `sparql:replace`
      // doubling chains abort via `ShaclQuotaException(kind: maxEvaluationSteps)`!
      final dblFunc = _ex('doubleStr');
      final dblBody = BlankNode('dblBody');
      final dblArg0 = BlankNode('dblArg0');
      final repFunc = _ex('repDoubleStr');
      final repBody = BlankNode('repBody');
      final bombGraph = _graph(<Triple>[
        Triple(dblFunc, Rdf.type, Shacl.classListParameterExpressionFunction),
        Triple(dblFunc, Rdfs.subClassOf, Shacl.classListParameterExpression),
        Triple(dblFunc, Shacl.bodyExpression, dblBody),
        Triple(dblArg0, Shnex.arg, Literal.integer(0)),
        Triple(repFunc, Rdf.type, Shacl.classListParameterExpressionFunction),
        Triple(repFunc, Rdfs.subClassOf, Shacl.classListParameterExpression),
        Triple(repFunc, Shacl.bodyExpression, repBody),
      ]);
      bombGraph
        ..add(
          Triple(
            dblBody,
            SparqlExpr.concat,
            _addList(bombGraph, <RdfTerm>[dblArg0, dblArg0]),
          ),
        )
        ..add(
          Triple(
            repBody,
            SparqlExpr.replace,
            _addList(bombGraph, <RdfTerm>[
              dblArg0,
              Literal.string('.'),
              Literal.string('xx'),
            ]),
          ),
        );
      RdfTerm concatChain = Literal.string('abcd');
      RdfTerm replaceChain = Literal.string('xxxx');
      for (var i = 0; i < 28; i++) {
        final cNext = BlankNode();
        bombGraph.add(Triple(cNext, dblFunc, concatChain));
        concatChain = cNext;
        final rNext = BlankNode();
        bombGraph.add(Triple(rNext, repFunc, replaceChain));
        replaceChain = rNext;
      }
      final bombSg = ShapesGraph.compile(bombGraph);
      expect(
        () => bombSg.evaluateExpression(
          bombSg.compileExpression(bombGraph, concatChain),
          emptyData,
          options: const ValidationOptions(quotas: ShaclQuotas.untrusted),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxEvaluationSteps,
          ),
        ),
      );
      expect(
        () => bombSg.evaluateExpression(
          bombSg.compileExpression(bombGraph, replaceChain),
          emptyData,
          options: const ValidationOptions(quotas: ShaclQuotas.untrusted),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxEvaluationSteps,
          ),
        ),
      );

      // 5. `1 + cbdTripleCount` `maxValidationResults` enforcement on `sh:expression`!
      final exprBnode = BlankNode('cbdRoot');
      final varVal = BlankNode('cbdVar');
      final cbdShapes = _graph(<Triple>[
        Triple(_ex('CbdShape'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('CbdShape'), Shacl.targetClass, _ex('CbdTarget')),
        Triple(_ex('CbdShape'), Shacl.expression, exprBnode),
        Triple(varVal, Shnex.var_, Literal.string('value')),
      ]);
      cbdShapes.add(
        Triple(
          exprBnode,
          SparqlExpr.equals,
          _addList(cbdShapes, <RdfTerm>[varVal, _ex('never')]),
        ),
      );
      final cbdSg = ShapesGraph.compile(cbdShapes);
      final cbdData = _graph(<Triple>[
        for (var i = 0; i < 5; i++)
          Triple(_ex('t$i'), Rdf.type, _ex('CbdTarget')),
      ]);
      // Each failing result weighs `1 + 6 = 7` (> 1), so 5 violations (weight 35)
      // exceed `maxValidationResults: 15` even though `5 <= 15`!
      expect(
        () => cbdSg.validate(
          cbdData,
          options: ValidationOptions(
            quotas: ShaclQuotas(maxValidationResults: 15),
          ),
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

    test('validates Section 7 (sh:expression, sh:nodeByExpression) and all 28 '
        'Section 8 Dynamic SHACL parameters (including "1"^^xsd:boolean inactive '
        'flags, companion-parameter failure precedence, and fallible-target '
        'sh:uniqueValuesFor)', () {
      // 1. Section 7: `sh:expression` ($value scope + fresh per-call CBD blank-node
      // remapping in `ValidationReport.toGraph()`) & `sh:nodeByExpression`
      // (multi-shape sequence order, `ShapeSourceConstraint`, `includeDetails: true`,
      // and unknown-shape failure).
      final exprNode = BlankNode('sec7Expr');
      final vVar = BlankNode('vVar');
      final allowedPv = BlankNode('allowedPv');
      final interNode = BlankNode('interNode');
      final byExprNode = BlankNode('byExpr');
      final sec7Shapes = _graph(<Triple>[
        Triple(_ex('ReqA'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('ReqA'), Shacl.nodeKind, Shacl.nodeKindIri),
        Triple(_ex('HolderS'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('HolderS'), Shacl.targetNode, _ex('Holder1')),
        Triple(_ex('HolderS'), Shacl.property, _ex('HolderValP')),
        Triple(_ex('HolderValP'), Shacl.path, _ex('val')),
        Triple(_ex('HolderValP'), Shacl.expression, exprNode),
        Triple(_ex('HolderValP'), Shacl.nodeByExpression, byExprNode),
        Triple(vVar, Shnex.var_, Literal.string('value')),
        Triple(allowedPv, Shnex.pathValues, _ex('allowed')),
        Triple(exprNode, Shnex.exists, interNode),
        Triple(byExprNode, Shnex.pathValues, _ex('checkShapes')),
      ]);
      sec7Shapes.add(
        Triple(
          interNode,
          Shnex.intersection,
          _addList(sec7Shapes, <RdfTerm>[vVar, allowedPv]),
        ),
      );
      final sec7Sg = ShapesGraph.compile(sec7Shapes);
      final sec7Data = _graph(<Triple>[
        Triple(_ex('Holder1'), _ex('allowed'), Literal.string('good')),
        Triple(_ex('Holder1'), _ex('val'), Literal.string('bad')),
        // Note: sh:nodeByExpression evaluates at focusNode = v ("bad" cannot have outgoing triples,
        // so also test an IRI value node with two non-conforming shapes!):
        Triple(_ex('Holder1'), _ex('val'), _ex('NodeVal')),
        Triple(_ex('NodeVal'), _ex('checkShapes'), _ex('MustHaveLabel')),
      ]);
      // Add MustHaveLabel to shapes graph:
      sec7Shapes
        ..add(Triple(_ex('MustHaveLabel'), Rdf.type, Shacl.classNodeShape))
        ..add(Triple(_ex('MustHaveLabel'), Shacl.property, _ex('LblP')))
        ..add(Triple(_ex('LblP'), Shacl.path, Rdfs.label))
        ..add(Triple(_ex('LblP'), Shacl.minCount, Literal.integer(1)));
      final sec7SgFull = ShapesGraph.compile(sec7Shapes);

      final rep7 = sec7SgFull.validate(
        sec7Data,
        options: const ValidationOptions(includeDetails: true),
      );
      expect(rep7.conforms, isFalse);
      final exprResults = rep7.results
          .where(
            (r) =>
                r.sourceConstraintComponent ==
                Shacl.expressionConstraintComponent,
          )
          .toList();
      final byExprResults = rep7.results
          .where(
            (r) =>
                r.sourceConstraintComponent ==
                Shacl.nodeByExpressionConstraintComponent,
          )
          .toList();
      expect(exprResults, hasLength(2));
      expect(byExprResults, hasLength(1));
      expect(
        byExprResults.single.sourceConstraint,
        equals(ShapeSourceConstraint(_ex('MustHaveLabel'))),
      );
      expect(byExprResults.single.details, hasLength(1));
      // Two calls to `toGraph()` mint disjoint blank nodes for `ExpressionSourceConstraint`!
      final gA = rep7.toGraph();
      final gB = rep7.toGraph();
      final scBlankA = gA
          .match(predicate: Shacl.sourceConstraint)
          .map((t) => t.object)
          .whereType<BlankNode>()
          .toSet();
      final scBlankB = gB
          .match(predicate: Shacl.sourceConstraint)
          .map((t) => t.object)
          .whereType<BlankNode>()
          .toSet();
      expect(scBlankA, hasLength(2));
      expect(scBlankA.intersection(scBlankB), isEmpty);

      // Unknown shape IRI in `sh:nodeByExpression` produces `ShaclEvaluationFailureException`!
      expect(
        () => sec7Sg.validate(
          _graph(<Triple>[
            Triple(_ex('Holder1'), _ex('allowed'), _ex('NodeVal')),
            Triple(_ex('Holder1'), _ex('val'), _ex('NodeVal')),
            Triple(
              _ex('NodeVal'),
              _ex('checkShapes'),
              _ex('DoesNotExistShape'),
            ),
          ]),
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // 2. All 28 Section 8 Dynamic SHACL parameters (20 scalar + 8 list-accepting):
      BlankNode pv(Graph g, String localPred) {
        final b = BlankNode();
        g.add(Triple(b, Shnex.pathValues, _ex(localPred)));
        return b;
      }

      BlankNode pvOnFocus(Graph g, String localPred) {
        // For PropertyShapes, focusNode of dynamic constraint parameter IS the PropertyShape's focusNode!
        return pv(g, localPred);
      }

      final dynG = _graph(<Triple>[
        Triple(_ex('SubCls'), Rdfs.subClassOf, _ex('BaseCls')),
        Triple(_ex('TagShapeA'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('TagShapeA'), Shacl.hasValue, Literal.string('A')),
        Triple(_ex('TagShapeB'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('TagShapeB'), Shacl.hasValue, Literal.string('A')),
        Triple(_ex('ReifS'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('ReifS'), Shacl.property, _ex('ReifTagP')),
        Triple(_ex('ReifTagP'), Shacl.path, _ex('source')),
        Triple(_ex('ReifTagP'), Shacl.minCount, Literal.integer(1)),
      ]);

      final hostS = _ex('DynHostShape');
      final pVal = _ex('DynValProp');
      final pStr = _ex('DynStrProp');
      final pLang = _ex('DynLangProp');
      final pList = _ex('DynListProp');
      final pQualA = _ex('DynQualA');
      final pQualB = _ex('DynQualB');
      final pReif = _ex('DynReifProp');
      final pRoot = _ex('DynRootProp');
      dynG
        ..add(Triple(hostS, Rdf.type, Shacl.classNodeShape))
        ..add(Triple(hostS, Shacl.targetClass, _ex('DynRecord')))
        // NodeShape dynamic closed + ignoredProperties + uniqueValuesFor:
        ..add(Triple(hostS, Shacl.closed, pv(dynG, 'cfgClosed')))
        ..add(Triple(hostS, Shacl.ignoredProperties, pv(dynG, 'cfgIgnored')))
        ..add(Triple(hostS, Shacl.uniqueValuesFor, pv(dynG, 'cfgUniqueKeys')))
        ..add(Triple(hostS, Shacl.property, pVal))
        ..add(Triple(hostS, Shacl.property, pStr))
        ..add(Triple(hostS, Shacl.property, pLang))
        ..add(Triple(hostS, Shacl.property, pList))
        ..add(Triple(hostS, Shacl.property, pQualA))
        ..add(Triple(hostS, Shacl.property, pQualB))
        ..add(Triple(hostS, Shacl.property, pReif))
        ..add(Triple(hostS, Shacl.property, pRoot))
        // pVal: class, minCount, maxCount, nodeKind, in
        ..add(Triple(pVal, Shacl.path, _ex('objVal')))
        ..add(Triple(pVal, Shacl.class_, pvOnFocus(dynG, 'cfgClass')))
        ..add(Triple(pVal, Shacl.minCount, pvOnFocus(dynG, 'cfgMinCount')))
        ..add(Triple(pVal, Shacl.maxCount, pvOnFocus(dynG, 'cfgMaxCount')))
        ..add(Triple(pVal, Shacl.nodeKind, pvOnFocus(dynG, 'cfgNodeKind')))
        ..add(Triple(pVal, Shacl.in_, pvOnFocus(dynG, 'cfgIn')))
        // pStr: datatype, minExclusive, minInclusive, maxInclusive, maxExclusive,
        // minLength, maxLength, pattern, flags, singleLine
        ..add(Triple(pStr, Shacl.path, _ex('numOrStr')))
        ..add(Triple(pStr, Shacl.datatype, pvOnFocus(dynG, 'cfgDatatype')))
        ..add(Triple(pStr, Shacl.minExclusive, pvOnFocus(dynG, 'cfgMinEx')))
        ..add(Triple(pStr, Shacl.minInclusive, pvOnFocus(dynG, 'cfgMinIn')))
        ..add(Triple(pStr, Shacl.maxInclusive, pvOnFocus(dynG, 'cfgMaxIn')))
        ..add(Triple(pStr, Shacl.maxExclusive, pvOnFocus(dynG, 'cfgMaxEx')))
        ..add(Triple(pStr, Shacl.minLength, pvOnFocus(dynG, 'cfgMinLen')))
        ..add(Triple(pStr, Shacl.maxLength, pvOnFocus(dynG, 'cfgMaxLen')))
        ..add(Triple(pStr, Shacl.pattern, pvOnFocus(dynG, 'cfgPattern')))
        ..add(Triple(pStr, Shacl.flags, pvOnFocus(dynG, 'cfgFlags')))
        ..add(Triple(pStr, Shacl.singleLine, pvOnFocus(dynG, 'cfgSingleLine')))
        // pLang: languageIn, uniqueLang
        ..add(Triple(pLang, Shacl.path, _ex('labelVal')))
        ..add(Triple(pLang, Shacl.languageIn, pvOnFocus(dynG, 'cfgLangIn')))
        ..add(Triple(pLang, Shacl.uniqueLang, pvOnFocus(dynG, 'cfgUniqueLang')))
        // pList: minListLength, maxListLength, uniqueMembers
        ..add(Triple(pList, Shacl.path, _ex('listVal')))
        ..add(Triple(pList, Shacl.minListLength, pvOnFocus(dynG, 'cfgMinList')))
        ..add(Triple(pList, Shacl.maxListLength, pvOnFocus(dynG, 'cfgMaxList')))
        ..add(
          Triple(
            pList,
            Shacl.uniqueMembers,
            pvOnFocus(dynG, 'cfgUniqueMembers'),
          ),
        )
        // pQualA & pQualB: qualifiedMinCount, qualifiedMaxCount, qualifiedValueShapesDisjoint
        ..add(Triple(pQualA, Shacl.path, _ex('qTag')))
        ..add(Triple(pQualA, Shacl.qualifiedValueShape, _ex('TagShapeA')))
        ..add(
          Triple(pQualA, Shacl.qualifiedMinCount, pvOnFocus(dynG, 'cfgQMin')),
        )
        ..add(
          Triple(pQualA, Shacl.qualifiedMaxCount, pvOnFocus(dynG, 'cfgQMax')),
        )
        ..add(
          Triple(
            pQualA,
            Shacl.qualifiedValueShapesDisjoint,
            pvOnFocus(dynG, 'cfgQDisjoint'),
          ),
        )
        ..add(Triple(pQualB, Shacl.path, _ex('qTag')))
        ..add(Triple(pQualB, Shacl.qualifiedValueShape, _ex('TagShapeB')))
        ..add(Triple(pQualB, Shacl.qualifiedMinCount, Literal.integer(0)))
        // pReif: reificationRequired
        ..add(Triple(pReif, Shacl.path, _ex('claim')))
        ..add(Triple(pReif, Shacl.reifierShape, _ex('ReifS')))
        ..add(
          Triple(
            pReif,
            Shacl.reificationRequired,
            pvOnFocus(dynG, 'cfgReifReq'),
          ),
        )
        // pRoot: rootClass
        ..add(Triple(pRoot, Shacl.path, _ex('clsRef')))
        ..add(Triple(pRoot, Shacl.rootClass, pvOnFocus(dynG, 'cfgRootCls')));

      final dynSg = ShapesGraph.compile(dynG);

      // Build a conforming focus node exercising all 28 dynamic parameters,
      // including `"1"^^xsd:boolean` as a valid INACTIVE boolean flag (`uniqueLang`,
      // `singleLine`, `qualifiedValueShapesDisjoint`, `reificationRequired`)!
      final rec = _ex('Rec1');
      final dynData = _graph(<Triple>[
        Triple(_ex('SubCls'), Rdfs.subClassOf, _ex('BaseCls')),
        Triple(rec, Rdf.type, _ex('DynRecord')),
        Triple(_ex('inst1'), Rdf.type, _ex('SubCls')),
        Triple(rec, _ex('objVal'), _ex('inst1')),
        Triple(rec, _ex('numOrStr'), Literal.integer(50)),
        Triple(rec, _ex('labelVal'), Literal.langString('one', 'en')),
        Triple(rec, _ex('labelVal'), Literal.langString('two', 'en')),
        Triple(rec, _ex('qTag'), Literal.string('A')),
        Triple(rec, _ex('claim'), Literal.string('unreified-ok-when-1')),
        Triple(rec, _ex('clsRef'), _ex('SubCls')),
        Triple(rec, _ex('sku'), Literal.string('SKU-1')),
        // Dynamic config triples (all ignored by sh:closed via cfgIgnored!):
        Triple(rec, _ex('cfgClosed'), Literal.boolean(true)),
        Triple(rec, _ex('cfgUniqueKeys'), _ex('sku')),
        Triple(rec, _ex('cfgClass'), _ex('BaseCls')),
        Triple(rec, _ex('cfgMinCount'), Literal.integer(1)),
        Triple(rec, _ex('cfgMaxCount'), Literal.integer(2)),
        Triple(rec, _ex('cfgNodeKind'), Shacl.nodeKindBlankNodeOrIri),
        Triple(rec, _ex('cfgIn'), _ex('inst1')),
        Triple(rec, _ex('cfgDatatype'), Xsd.integer),
        Triple(rec, _ex('cfgMinEx'), Literal.integer(10)),
        Triple(rec, _ex('cfgMinIn'), Literal.integer(50)),
        Triple(rec, _ex('cfgMaxIn'), Literal.integer(50)),
        Triple(rec, _ex('cfgMaxEx'), Literal.integer(90)),
        Triple(rec, _ex('cfgMinLen'), Literal.integer(2)),
        Triple(rec, _ex('cfgMaxLen'), Literal.integer(2)),
        Triple(rec, _ex('cfgPattern'), Literal.string('^50\$')),
        Triple(rec, _ex('cfgFlags'), Literal.string('i')),
        Triple(rec, _ex('cfgSingleLine'), Literal.typed('1', Xsd.boolean)),
        Triple(rec, _ex('cfgLangIn'), Literal.string('en')),
        Triple(rec, _ex('cfgUniqueLang'), Literal.typed('1', Xsd.boolean)),
        Triple(rec, _ex('cfgMinList'), Literal.integer(2)),
        Triple(rec, _ex('cfgMaxList'), Literal.integer(2)),
        Triple(rec, _ex('cfgUniqueMembers'), Literal.boolean(true)),
        Triple(rec, _ex('cfgQMin'), Literal.integer(1)),
        Triple(rec, _ex('cfgQMax'), Literal.integer(1)),
        Triple(rec, _ex('cfgQDisjoint'), Literal.typed('1', Xsd.boolean)),
        Triple(rec, _ex('cfgReifReq'), Literal.typed('1', Xsd.boolean)),
        Triple(rec, _ex('cfgRootCls'), _ex('BaseCls')),
      ]);
      final listHead = _addList(dynData, <RdfTerm>[
        Literal.integer(1),
        Literal.integer(2),
      ]);
      dynData.add(Triple(rec, _ex('listVal'), listHead));
      for (final cfgPred in <String>[
        'sku',
        'cfgClosed',
        'cfgIgnored',
        'cfgUniqueKeys',
        'cfgClass',
        'cfgMinCount',
        'cfgMaxCount',
        'cfgNodeKind',
        'cfgIn',
        'cfgDatatype',
        'cfgMinEx',
        'cfgMinIn',
        'cfgMaxIn',
        'cfgMaxEx',
        'cfgMinLen',
        'cfgMaxLen',
        'cfgPattern',
        'cfgFlags',
        'cfgSingleLine',
        'cfgLangIn',
        'cfgUniqueLang',
        'cfgMinList',
        'cfgMaxList',
        'cfgUniqueMembers',
        'cfgQMin',
        'cfgQMax',
        'cfgQDisjoint',
        'cfgReifReq',
        'cfgRootCls',
      ]) {
        dynData.add(Triple(rec, _ex('cfgIgnored'), _ex(cfgPred)));
      }
      dynData.add(Triple(rec, _ex('cfgIgnored'), Rdf.type));

      final dynRep = dynSg.validate(dynData);
      expect(dynRep.conforms, isTrue, reason: '${dynRep.results}');

      // Companion-parameter failure precedence: even when dynamic `sh:closed`
      // evaluates to `false`, a non-IRI in dynamic `sh:ignoredProperties`
      // MUST still raise `ShaclEvaluationFailureException`!
      final companionFailSg = ShapesGraph.compile(
        _graph(<Triple>[
          Triple(_ex('CompS'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('CompS'), Shacl.targetNode, _ex('c1')),
          Triple(_ex('CompS'), Shacl.closed, pv(dynG, 'cFlag')),
          Triple(_ex('CompS'), Shacl.ignoredProperties, pv(dynG, 'cIgn')),
        ])..addAll(dynG.triples.where((t) => t.subject is BlankNode)),
      );
      expect(
        () => companionFailSg.validate(
          _graph(<Triple>[
            Triple(_ex('c1'), _ex('cFlag'), Literal.boolean(false)),
            Triple(_ex('c1'), _ex('cIgn'), Literal.string('not-an-iri')),
          ]),
        ),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );

      // Fallible-target `sh:uniqueValuesFor` parity between `conforms()` and `validate()`:
      final badTargetExpr = BlankNode('badT');
      final uvFallibleSg = ShapesGraph.compile(
        _graph(<Triple>[
          Triple(_ex('EarlyFailS'), Shacl.targetNode, _ex('early')),
          Triple(_ex('EarlyFailS'), Shacl.datatype, Xsd.integer),
          Triple(_ex('UvFailTargetS'), Shacl.targetNode, _ex('u1')),
          Triple(_ex('UvFailTargetS'), Shacl.targetNode, badTargetExpr),
          Triple(_ex('UvFailTargetS'), Shacl.uniqueValuesFor, _ex('k')),
          Triple(badTargetExpr, Shnex.instancesOf, Literal.integer(99)),
        ]),
      );
      final uvFailData = _graph(<Triple>[
        Triple(_ex('early'), _ex('p'), Literal.string('x')),
        Triple(_ex('u1'), _ex('k'), Literal.string('v')),
      ]);
      expect(
        () => uvFallibleSg.validate(uvFailData),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
      expect(
        () => uvFallibleSg.conforms(uvFailData),
        throwsA(isA<ShaclEvaluationFailureException>()),
      );
    });
  });
}
