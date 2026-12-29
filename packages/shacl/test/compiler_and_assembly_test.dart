import 'package:rdf_dart/rdf_dart.dart';
import 'package:shacl/shacl.dart';
import 'package:shacl/src/compiler/node_expression_compiler.dart';
import 'package:shacl/src/compiler/shapes_compiler.dart';
import 'package:shacl/src/model/shacl_ast.dart' show ShapeInternalMetadata;
import 'package:test/test.dart';

IriTerm _ex(String local) => IriTerm.parse('http://example.org/$local');

Graph _graph(Iterable<Triple> triples) => InMemoryGraph(triples);

/// Builds an RDF list `(items[0] items[1] ...)` in [g] and returns its head.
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

void _expectSyntaxError(
  Graph g,
  String expectedRuleId, {
  CompileOptions options = const CompileOptions(),
}) {
  expect(
    () => compileShapesGraph(g, options: options),
    throwsA(
      isA<ShaclIllFormedShapesGraphException>().having(
        (e) => e.syntaxRuleId,
        'syntaxRuleId',
        expectedRuleId,
      ),
    ),
  );
}

void main() {
  group('Core §6.1 / OWL 2 §3.4 shapes-graph assembly', () {
    test(
      'InMemoryShapesGraphLoader snapshots input map, indexes owl:versionIRI, '
      'rejects duplicate owl:versionIRI, and delegates fallbacks strictly on miss',
      () async {
        final ontA = Iri.parse('http://example.org/ontA');
        final verA = Iri.parse('http://example.org/ontA/v1');
        final ontB = Iri.parse('http://example.org/ontB');
        final missIri = Iri.parse('http://example.org/miss');

        final graphA = _graph(<Triple>[
          Triple(IriTerm(ontA), Rdf.type, Owl.ontology),
          Triple(IriTerm(ontA), Owl.versionIri, IriTerm(verA)),
        ]);

        final inputMap = <Iri, Graph>{ontA: graphA};
        final loader = InMemoryShapesGraphLoader(inputMap);
        // Mutating caller map after construction must not affect snapshot.
        inputMap.clear();

        final byPrimary = loader(ontA);
        expect(identical(byPrimary.graph, graphA), isTrue);
        expect(byPrimary.resolvedGraphIri, equals(ontA));

        final byVersion = loader(verA);
        expect(identical(byVersion.graph, graphA), isTrue);
        expect(byVersion.resolvedGraphIri, equals(ontA));

        expect(() => loader(missIri), throwsA(isA<ShaclImportsException>()));
        expect(
          () => offlineSyncShapesGraphLoader(missIri),
          throwsA(isA<ShaclImportsException>()),
        );
        expect(
          () => offlineAsyncShapesGraphLoader(missIri),
          throwsA(isA<ShaclImportsException>()),
        );

        // Duplicate owl:versionIRI across two distinct primary keys throws ArgumentError.
        final graphB = _graph(<Triple>[
          Triple(IriTerm(ontB), Owl.versionIri, IriTerm(verA)),
        ]);
        expect(
          () => InMemoryShapesGraphLoader(<Iri, Graph>{
            ontA: graphA,
            ontB: graphB,
          }),
          throwsArgumentError,
        );

        // Fallbacks are invoked strictly on lookup miss and exceptions propagate uncaught.
        var syncFallbackCalls = 0;
        final fallbackGraph = _graph(const <Triple>[]);
        final withSync = loader.withSyncFallback((iri) {
          syncFallbackCalls++;
          if (iri == missIri) {
            return LoadedShapesGraph(fallbackGraph, resolvedGraphIri: iri);
          }
          throw StateError('boom');
        });
        expect(identical(withSync(ontA).graph, graphA), isTrue);
        expect(syncFallbackCalls, equals(0));
        expect(identical(withSync(missIri).graph, fallbackGraph), isTrue);
        expect(syncFallbackCalls, equals(1));
        expect(
          () => withSync(Iri.parse('http://example.org/boom')),
          throwsStateError,
        );

        var asyncFallbackCalls = 0;
        final withAsync = loader.withAsyncFallback((iri) async {
          asyncFallbackCalls++;
          return LoadedShapesGraph(fallbackGraph, resolvedGraphIri: iri);
        });
        final hitAsync = await withAsync(verA);
        expect(identical(hitAsync.graph, graphA), isTrue);
        expect(asyncFallbackCalls, equals(0));
        final missAsync = await withAsync(missIri);
        expect(identical(missAsync.graph, fallbackGraph), isTrue);
        expect(asyncFallbackCalls, equals(1));
      },
    );

    test('resolves ^owl:versionIRI?/owl:imports (including BlankNode headers), '
        'deduplicates diamonds, preserves root BlankNodes, and standardizes imports apart', () async {
      final rootIri = Iri.parse('http://example.org/root');
      final modBIri = Iri.parse('http://example.org/modB');
      final modBVer = Iri.parse('http://example.org/modB/v1');
      final modCIri = Iri.parse('http://example.org/modC');
      final modDIri = Iri.parse('http://example.org/modD');
      final modDVer = Iri.parse('http://example.org/modD/v1');

      final rootBlankShape = BlankNode('rootShape');
      final sharedLabelInImports = BlankNode('dup');

      final rootGraph = _graph(<Triple>[
        Triple(IriTerm(rootIri), Rdf.type, Owl.ontology),
        Triple(IriTerm(rootIri), Owl.imports, IriTerm(modBVer)),
        Triple(IriTerm(rootIri), Owl.imports, IriTerm(modCIri)),
        Triple(rootBlankShape, Rdf.type, Shacl.classNodeShape),
      ]);

      // modB uses a BlankNode ontology header linked via owl:versionIRI = modBVer,
      // imports modD by ontology IRI, and cycles back to rootIri.
      final bHeader = BlankNode('bOnt');
      final modBGraph = _graph(<Triple>[
        Triple(bHeader, Rdf.type, Owl.ontology),
        Triple(bHeader, Owl.versionIri, IriTerm(modBVer)),
        Triple(bHeader, Owl.imports, IriTerm(modDIri)),
        Triple(bHeader, Owl.imports, IriTerm(rootIri)),
        Triple(sharedLabelInImports, Rdf.type, Shacl.classNodeShape),
      ]);

      // modC also uses an anonymous BlankNode ontology header (coexists with modB!)
      // linked via owl:versionIRI = modCIri and imports modD via modDVer (diamond!).
      final cHeader = BlankNode('cOnt');
      final modCGraph = _graph(<Triple>[
        Triple(cHeader, Rdf.type, Owl.ontology),
        Triple(cHeader, Owl.versionIri, IriTerm(modCIri)),
        Triple(cHeader, Owl.imports, IriTerm(modDVer)),
        Triple(sharedLabelInImports, Rdf.type, Shacl.classNodeShape),
      ]);

      final dBlankShape = BlankNode('dShape');
      final modDGraph = _graph(<Triple>[
        Triple(IriTerm(modDIri), Rdf.type, Owl.ontology),
        Triple(IriTerm(modDIri), Owl.versionIri, IriTerm(modDVer)),
        Triple(dBlankShape, Rdf.type, Shacl.classNodeShape),
      ]);

      final loader = InMemoryShapesGraphLoader(<Iri, Graph>{
        modBIri: modBGraph,
        modCIri: modCGraph,
        modDIri: modDGraph,
      });

      final syncAssembled = assembleShapesGraph(
        rootGraph,
        graphIri: rootIri,
        loader: loader.call,
      );
      final asyncAssembled = await assembleShapesGraphAsync(
        rootGraph,
        graphIri: rootIri,
        loader: loader.call,
      );

      for (final assembled in <Graph>[syncAssembled, asyncAssembled]) {
        // Exact root BlankNode identity is preserved!
        expect(
          assembled.contains(
            Triple(rootBlankShape, Rdf.type, Shacl.classNodeShape),
          ),
          isTrue,
        );
        // Total NodeShape declarations: 1 (root) + 1 (modB) + 1 (modC) + 1 (modD) = 4
        // (root was NOT re-imported, modD was NOT double-merged, and modB/modC's
        // `sharedLabelInImports` blank node was standardized apart into 2 distinct nodes).
        final nodeShapeSubjects = assembled
            .match(predicate: Rdf.type, object: Shacl.classNodeShape)
            .map((t) => t.subject)
            .toSet();
        expect(nodeShapeSubjects.length, equals(4));
        expect(nodeShapeSubjects.contains(rootBlankShape), isTrue);
      }
    });

    test(
      'returns rootShapesGraph without copying when zero external graphs merge '
      '(including cyclic root self-import with graphIri == null)',
      () {
        final rootOnt = Iri.parse('http://example.org/self');
        final rootVer = Iri.parse('http://example.org/self/v1');
        final rootGraph = _graph(<Triple>[
          Triple(IriTerm(rootOnt), Rdf.type, Owl.ontology),
          Triple(IriTerm(rootOnt), Owl.versionIri, IriTerm(rootVer)),
          Triple(IriTerm(rootOnt), Owl.imports, IriTerm(rootOnt)),
          Triple(IriTerm(rootOnt), Owl.imports, IriTerm(rootVer)),
        ]);

        // Even with offlineSyncShapesGraphLoader, pre-seeded root `(O, V)` identities
        // prevent failing or re-importing rootGraph when graphIri is null!
        final assembled = assembleShapesGraph(rootGraph);
        expect(identical(assembled, rootGraph), isTrue);
      },
    );

    test('enforces OWL 2 §3.4 version clashes ((O, V1) vs (O, V2) and (O, V1) vs (O, null)) '
        'and bidirectional owl:incompatibleWith', () {
      final ontX = Iri.parse('http://example.org/ontX');
      final verX1 = Iri.parse('http://example.org/ontX/v1');
      final verX2 = Iri.parse('http://example.org/ontX/v2');
      final docUnversioned = Iri.parse('http://example.org/ontX-unversioned');

      final rootV1 = _graph(<Triple>[
        Triple(IriTerm(ontX), Rdf.type, Owl.ontology),
        Triple(IriTerm(ontX), Owl.versionIri, IriTerm(verX1)),
        Triple(IriTerm(ontX), Owl.imports, IriTerm(verX2)),
      ]);
      final importedV2 = _graph(<Triple>[
        Triple(IriTerm(ontX), Rdf.type, Owl.ontology),
        Triple(IriTerm(ontX), Owl.versionIri, IriTerm(verX2)),
      ]);
      expect(
        () => assembleShapesGraph(
          rootV1,
          loader: InMemoryShapesGraphLoader(<Iri, Graph>{verX2: importedV2})
              .call,
        ),
        throwsA(isA<ShaclImportsException>()),
      );

      // (O, V1) vs (O, null) must also fail!
      final rootVsNull = _graph(<Triple>[
        Triple(IriTerm(ontX), Rdf.type, Owl.ontology),
        Triple(IriTerm(ontX), Owl.versionIri, IriTerm(verX1)),
        Triple(IriTerm(ontX), Owl.imports, IriTerm(docUnversioned)),
      ]);
      final importedUnversioned = _graph(<Triple>[
        Triple(IriTerm(docUnversioned), Owl.imports, IriTerm(ontX)),
        Triple(IriTerm(ontX), Rdf.type, Owl.ontology),
      ]);
      expect(
        () => assembleShapesGraph(
          rootVsNull,
          loader: (iri) =>
              LoadedShapesGraph(importedUnversioned, resolvedGraphIri: ontX),
        ),
        throwsA(isA<ShaclImportsException>()),
      );

      // owl:incompatibleWith declared on imported ontology targeting root ontology.
      final ontRoot = Iri.parse('http://example.org/rootOnt');
      final ontBad = Iri.parse('http://example.org/badOnt');
      final rootCompat = _graph(<Triple>[
        Triple(IriTerm(ontRoot), Rdf.type, Owl.ontology),
        Triple(IriTerm(ontRoot), Owl.imports, IriTerm(ontBad)),
      ]);
      final badImport = _graph(<Triple>[
        Triple(IriTerm(ontBad), Rdf.type, Owl.ontology),
        Triple(IriTerm(ontBad), Owl.incompatibleWith, IriTerm(ontRoot)),
      ]);
      expect(
        () => assembleShapesGraph(
          rootCompat,
          loader: InMemoryShapesGraphLoader(<Iri, Graph>{ontBad: badImport})
              .call,
        ),
        throwsA(isA<ShaclImportsException>()),
      );
    });

    test('handles includeDataGraphShapesGraph warning vs opt-in loading and quotas', () {
      final sgIri = Iri.parse('http://example.org/extra-shapes');
      final dataWithSg = _graph(<Triple>[
        Triple(_ex('data'), Shacl.shapesGraph, IriTerm(sgIri)),
      ]);
      final extraShapes = _graph(<Triple>[
        Triple(_ex('ExtraShape'), Rdf.type, Shacl.classNodeShape),
      ]);
      final root = _graph(<Triple>[
        Triple(_ex('RootShape'), Rdf.type, Shacl.classNodeShape),
      ]);

      final warnings = <ShaclWarning>[];
      final ignored = assembleShapesGraph(
        root,
        dataGraph: dataWithSg,
        onWarning: warnings.add,
      );
      expect(identical(ignored, root), isTrue);
      expect(
        warnings.map((w) => w.code),
        contains(ShaclWarningCode.ignoredDataGraphShapesGraph),
      );

      final merged = assembleShapesGraph(
        root,
        dataGraph: dataWithSg,
        includeDataGraphShapesGraph: true,
        loader: InMemoryShapesGraphLoader(<Iri, Graph>{sgIri: extraShapes})
            .call,
      );
      expect(
        merged.contains(
          Triple(_ex('ExtraShape'), Rdf.type, Shacl.classNodeShape),
        ),
        isTrue,
      );

      // Non-IRI sh:shapesGraph in dataGraph throws ShaclImportsException when opted in.
      final badDataSg = _graph(<Triple>[
        Triple(_ex('data'), Shacl.shapesGraph, Literal.string('not-an-iri')),
      ]);
      expect(
        () => assembleShapesGraph(
          root,
          dataGraph: badDataSg,
          includeDataGraphShapesGraph: true,
        ),
        throwsA(isA<ShaclImportsException>()),
      );

      // Entry and cumulative maxTotalShapesTriples, maxImports, maxImportDepth.
      expect(
        () => assembleShapesGraph(
          _graph(<Triple>[
            Triple(_ex('s1'), Rdf.type, Shacl.classNodeShape),
            Triple(_ex('s2'), Rdf.type, Shacl.classNodeShape),
          ]),
          quotas: ShaclQuotas(maxTotalShapesTriples: 1),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxTotalShapesTriples,
          ),
        ),
      );

      final rootImporting = _graph(<Triple>[
        Triple(_ex('ont'), Owl.imports, IriTerm(sgIri)),
      ]);
      expect(
        () => assembleShapesGraph(
          rootImporting,
          loader: InMemoryShapesGraphLoader(<Iri, Graph>{
            sgIri: _graph(<Triple>[
              Triple(_ex('a'), Rdf.type, Shacl.classNodeShape),
              Triple(_ex('b'), Rdf.type, Shacl.classNodeShape),
            ]),
          }).call,
          quotas: ShaclQuotas(maxTotalShapesTriples: 2),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxTotalShapesTriples,
          ),
        ),
      );

      final hop2 = Iri.parse('http://example.org/hop2');
      expect(
        () => assembleShapesGraph(
          rootImporting,
          loader: InMemoryShapesGraphLoader(<Iri, Graph>{
            sgIri: _graph(<Triple>[
              Triple(IriTerm(sgIri), Owl.imports, IriTerm(hop2)),
            ]),
            hop2: extraShapes,
          }).call,
          quotas: ShaclQuotas(maxImportDepth: 1),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxImportDepth,
          ),
        ),
      );
    });
  });

  group('Core §6.12 syntax rules, reifiers & warnings', () {
    test('enforces fatal graph-level and shape-classification rules', () {
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('g'), Shacl.entailment, Literal.string('bad')),
        ]),
        'entailment-nodeKind',
      );
      _expectSyntaxError(
        _graph(<Triple>[Triple(_ex('g'), Shacl.dataGraph, BlankNode())]),
        'dataGraph-nodeKind',
      );

      final bClassShape = BlankNode();
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(bClassShape, Rdf.type, Shacl.classNodeShape),
          Triple(bClassShape, Rdf.type, Rdfs.rdfsClass),
        ]),
        'implicit-targetClass-nodeKind',
      );

      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('S'), Shacl.path, _ex('p')),
        ]),
        'NodeShape-path-maxCount',
      );
      _expectSyntaxError(
        _graph(<Triple>[Triple(_ex('S'), Rdf.type, Shacl.classPropertyShape)]),
        'PropertyShape-path-minCount',
      );
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classPropertyShape),
          Triple(_ex('S'), Shacl.path, _ex('p1')),
          Triple(_ex('S'), Shacl.path, _ex('p2')),
        ]),
        'path-maxCount',
      );
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('S'), Shacl.deactivated, BlankNode()),
        ]),
        'deactivated-datatype',
      );
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('S'), Shacl.message, Literal.integer(42)),
        ]),
        'message-datatype',
      );
    });

    test('rejects NodeShape-forbidden constraints (including sh:reifierShape, '
        'sh:values, sh:defaultValue) and enforces unconditional multiple-parameters', () {
      for (final (pred, rule) in <(IriTerm, String)>[
        (Shacl.values, 'path-values'),
        (Shacl.defaultValue, 'path-defaultValue'),
        (Shacl.reifierShape, 'reifierShape-node'),
        (Shacl.minCount, 'minCount-scope'),
        (Shacl.maxCount, 'maxCount-scope'),
        (Shacl.uniqueLang, 'uniqueLang-scope'),
        (Shacl.lessThan, 'lessThan-scope'),
        (Shacl.lessThanOrEquals, 'lessThanOrEquals-scope'),
        (Shacl.qualifiedValueShape, 'qualifiedValueShape-scope'),
      ]) {
        final g = _graph(<Triple>[
          Triple(_ex('NS'), Rdf.type, Shacl.classNodeShape),
          Triple(
            _ex('NS'),
            pred,
            pred == Shacl.reifierShape || pred == Shacl.qualifiedValueShape
                ? _ex('Target')
                : (pred == Shacl.minCount || pred == Shacl.maxCount
                      ? Literal.integer(1)
                      : (pred == Shacl.uniqueLang
                            ? Literal.boolean(true)
                            : _ex('p'))),
          ),
        ]);
        _expectSyntaxError(g, rule);
      }

      // Unconditional `multiple-parameters` (`maxCount 1`), even without companion!
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('S'), Shacl.flags, Literal.string('i')),
          Triple(_ex('S'), Shacl.flags, Literal.string('m')),
        ]),
        'multiple-parameters',
      );
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('S'), Shacl.qualifiedMinCount, Literal.integer(1)),
          Triple(_ex('S'), Shacl.qualifiedMinCount, Literal.integer(2)),
        ]),
        'multiple-parameters',
      );
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.path, _ex('p')),
          Triple(_ex('S'), Shacl.reificationRequired, Literal.boolean(true)),
          Triple(_ex('S'), Shacl.reificationRequired, Literal.boolean(false)),
        ]),
        'multiple-parameters',
      );
    });

    test(
      'distinguishes IriTerm vs BlankNode SHACL-list on sh:nodeKind, sh:class, '
      'sh:datatype, sh:rootClass, and sh:uniqueValuesFor',
      () {
        // sh:nodeKind: Rdf.nil is an IriTerm outside the 7 NodeKinds -> nodeKind-in.
        _expectSyntaxError(
          _graph(<Triple>[Triple(_ex('S'), Shacl.nodeKind, Rdf.nil)]),
          'nodeKind-in',
        );

        // sh:nodeKind BlankNode list allows atomic kinds (incl. sh:TripleTerm)
        // and rejects composite sh:BlankNodeOrIRI with nodeKind-in.
        final validNkGraph = _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
        ]);
        final validNkList = _addList(validNkGraph, <RdfTerm>[
          Shacl.nodeKindIri,
          Shacl.nodeKindTripleTerm,
        ]);
        validNkGraph.add(Triple(_ex('S'), Shacl.nodeKind, validNkList));
        expect(compileShapesGraph(validNkGraph).shapes, hasLength(1));

        final invalidNkGraph = _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
        ]);
        final invalidNkList = _addList(invalidNkGraph, <RdfTerm>[
          Shacl.nodeKindBlankNodeOrIri,
        ]);
        invalidNkGraph.add(Triple(_ex('S'), Shacl.nodeKind, invalidNkList));
        _expectSyntaxError(invalidNkGraph, 'nodeKind-in');

        // sh:class / sh:datatype / sh:rootClass treat Rdf.nil as a single IriTerm!
        final nilClassGraph = _graph(<Triple>[
          Triple(_ex('S'), Shacl.class_, Rdf.nil),
          Triple(_ex('S'), Shacl.datatype, Rdf.nil),
          Triple(_ex('S'), Shacl.rootClass, Rdf.nil),
        ]);
        expect(compileShapesGraph(nilClassGraph).shapes, hasLength(1));

        // sh:uniqueValuesFor: Rdf.nil -> 0 properties; BlankNode list -> N properties;
        // IriTerm -> 1 property; Literal -> uniqueValuesFor-node.
        final uvGraph = _graph(<Triple>[
          Triple(_ex('S1'), Shacl.uniqueValuesFor, Rdf.nil),
          Triple(_ex('S2'), Shacl.uniqueValuesFor, _ex('id')),
        ]);
        final uvList = _addList(uvGraph, <RdfTerm>[_ex('p1'), _ex('p2')]);
        uvGraph.add(Triple(_ex('S3'), Shacl.uniqueValuesFor, uvList));
        final uvIr = compileShapesGraph(uvGraph);
        final c1 =
            uvIr.shapesById[_ex('S1')]!.constraints.single
                as UniqueValuesForCoreConstraint;
        final c2 =
            uvIr.shapesById[_ex('S2')]!.constraints.single
                as UniqueValuesForCoreConstraint;
        final c3 =
            uvIr.shapesById[_ex('S3')]!.constraints.single
                as UniqueValuesForCoreConstraint;
        expect(c1.properties, isEmpty);
        expect(c2.properties, equals(<IriTerm>[_ex('id')]));
        expect(c3.properties, equals(<IriTerm>[_ex('p1'), _ex('p2')]));

        _expectSyntaxError(
          _graph(<Triple>[
            Triple(_ex('Bad'), Shacl.uniqueValuesFor, Literal.string('id')),
          ]),
          'uniqueValuesFor-node',
        );
      },
    );

    test('enforces path-* rules (sequence/alternative >= 2, non-recursive, single-triple operator)', () {
      // 1-item sequence path fails path-sequence.
      final seq1 = _graph(<Triple>[
        Triple(_ex('PS'), Rdf.type, Shacl.classPropertyShape),
      ]);
      final seqHead = _addList(seq1, <RdfTerm>[_ex('p')]);
      seq1.add(Triple(_ex('PS'), Shacl.path, seqHead));
      _expectSyntaxError(seq1, 'path-sequence');

      // 1-item alternative path fails path-alternative.
      final alt1 = _graph(<Triple>[
        Triple(_ex('PS'), Rdf.type, Shacl.classPropertyShape),
      ]);
      final altList = _addList(alt1, <RdfTerm>[_ex('p')]);
      final altNode = BlankNode();
      alt1
        ..add(Triple(altNode, Shacl.alternativePath, altList))
        ..add(Triple(_ex('PS'), Shacl.path, altNode));
      _expectSyntaxError(alt1, 'path-alternative');

      // Operator blank node with extra rdfs:comment fails path-inverse.
      final invExtra = BlankNode();
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('PS'), Rdf.type, Shacl.classPropertyShape),
          Triple(_ex('PS'), Shacl.path, invExtra),
          Triple(invExtra, Shacl.inversePath, _ex('p')),
          Triple(invExtra, Rdfs.comment, Literal.string('extra')),
        ]),
        'path-inverse',
      );

      // Cyclic blank-node path fails path-non-recursive.
      final cyc = BlankNode();
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('PS'), Rdf.type, Shacl.classPropertyShape),
          Triple(_ex('PS'), Shacl.path, cyc),
          Triple(cyc, Shacl.zeroOrMorePath, cyc),
        ]),
        'path-non-recursive',
      );
    });

    test('aggregates RDF 1.2 reifiers separately across T_min and T_max and enforces '
        'constraint-wide severity-reifier-maxCount vs per-triple deactivated-reifier-maxCount', () {
      final ps = _ex('PS');
      final qShape = _ex('Q');
      final g = _graph(<Triple>[
        Triple(ps, Shacl.path, _ex('p')),
        Triple(qShape, Rdf.type, Shacl.classNodeShape),
        Triple(ps, Shacl.qualifiedValueShape, qShape),
        Triple(ps, Shacl.qualifiedMinCount, Literal.integer(1)),
        Triple(ps, Shacl.qualifiedMaxCount, Literal.integer(3)),
        Triple(ps, Shacl.pattern, Literal.string('^a')),
        Triple(ps, Shacl.flags, Literal.string('i')),
      ]);

      // Reify qualifiedMinCount with sh:Warning and qualifiedMaxCount with sh:Info:
      // allowed because T_min and T_max instantiate two separate constraints!
      final rMin = BlankNode('rMin');
      final rMax = BlankNode('rMax');
      g
        ..add(
          Triple(
            rMin,
            Rdf.reifies,
            TripleTerm.from(ps, Shacl.qualifiedMinCount, Literal.integer(1)),
          ),
        )
        ..add(Triple(rMin, Shacl.severity, Shacl.severityWarning))
        ..add(
          Triple(
            rMax,
            Rdf.reifies,
            TripleTerm.from(ps, Shacl.qualifiedMaxCount, Literal.integer(3)),
          ),
        )
        ..add(Triple(rMax, Shacl.severity, Shacl.severityInfo));

      // Reify both sh:pattern and sh:flags with separate sh:deactivated values:
      // allowed because deactivated-reifier-maxCount is per-parameter-triple!
      final rPat = BlankNode('rPat');
      final rFlg = BlankNode('rFlg');
      g
        ..add(
          Triple(
            rPat,
            Rdf.reifies,
            TripleTerm.from(ps, Shacl.pattern, Literal.string('^a')),
          ),
        )
        ..add(Triple(rPat, Shacl.deactivated, Literal.boolean(false)))
        ..add(
          Triple(
            rFlg,
            Rdf.reifies,
            TripleTerm.from(ps, Shacl.flags, Literal.string('i')),
          ),
        )
        ..add(Triple(rFlg, Shacl.deactivated, Literal.boolean(true)));

      final ir = compileShapesGraph(g);
      final compiledPs = ir.shapesById[ps]!;
      final qMinC = compiledPs.constraints
          .whereType<QualifiedMinCountCoreConstraint>()
          .single;
      final qMaxC = compiledPs.constraints
          .whereType<QualifiedMaxCountCoreConstraint>()
          .single;
      final patC = compiledPs.constraints
          .whereType<PatternCoreConstraint>()
          .single;
      expect(qMinC.severityOverride, equals(ShaclSeverity.warning));
      expect(qMaxC.severityOverride, equals(ShaclSeverity.info));
      expect(patC.deactivatedOverrides, hasLength(2));

      // Adding a second sh:severity on sh:flags alongside one on sh:pattern
      // violates constraint-wide severity-reifier-maxCount!
      g
        ..add(Triple(rPat, Shacl.severity, Shacl.severityWarning))
        ..add(Triple(rFlg, Shacl.severity, Shacl.severityInfo));
      _expectSyntaxError(g, 'severity-reifier-maxCount');

      // Two reifiers with sh:deactivated on the SAME parameter triple violates
      // deactivated-reifier-maxCount!
      final dupDeactGraph = _graph(<Triple>[
        Triple(_ex('S'), Shacl.datatype, Xsd.string),
        Triple(
          BlankNode('r1'),
          Rdf.reifies,
          TripleTerm.from(_ex('S'), Shacl.datatype, Xsd.string),
        ),
      ]);
      final r1 = dupDeactGraph.subjects.whereType<BlankNode>().single;
      final r2 = BlankNode('r2');
      dupDeactGraph
        ..add(Triple(r1, Shacl.deactivated, Literal.boolean(false)))
        ..add(
          Triple(
            r2,
            Rdf.reifies,
            TripleTerm.from(_ex('S'), Shacl.datatype, Xsd.string),
          ),
        )
        ..add(Triple(r2, Shacl.deactivated, Literal.boolean(true)));
      _expectSyntaxError(dupDeactGraph, 'deactivated-reifier-maxCount');
    });

    test(
      'emits SHOULD recommendedMinListLength and incomplete-parameter warnings '
      'without failing compilation',
      () {
        final g = _graph(<Triple>[
          // Orphan multi-parameter constraint predicates on a NodeShape ("1"^^xsd:boolean).
          Triple(_ex('NS'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('NS'), Shacl.qualifiedMinCount, Literal.integer(1)),
          Triple(
            _ex('NS'),
            Shacl.qualifiedValueShapesDisjoint,
            Literal.typed('1', Xsd.boolean),
          ),
          Triple(_ex('NS'), Shacl.flags, Literal.string('i')),
          Triple(_ex('NS'), Shacl.ignoredProperties, Rdf.nil),
          Triple(_ex('NS'), Shacl.in_, Rdf.nil),
          Triple(_ex('NS'), Shacl.xone, Rdf.nil),
          Triple(_ex('PS'), Shacl.path, _ex('p')),
          Triple(_ex('PS'), Shacl.reificationRequired, Literal.boolean(true)),
        ]);

        final warnings = <ShaclWarning>[];
        final ir = compileShapesGraph(
          g,
          options: CompileOptions(onWarning: warnings.add),
        );

        expect(ir.isCertainlyWellFormed, isTrue);
        expect(
          warnings
              .where((w) => w.code == ShaclWarningCode.recommendedMinListLength)
              .map((w) => w.syntaxRuleId),
          containsAll(<String>['in-minListLength', 'xone-minListLength']),
        );
        expect(
          warnings
              .where(
                (w) =>
                    w.code ==
                    ShaclWarningCode.incompleteConstraintComponentParameters,
              )
              .length,
          equals(4),
        );
      },
    );
  });

  group('Demand-driven shape discovery, extension profiles & topological cycle analysis', () {
    test('ignores unreferenced malformed paths, cyclic data lists, '
        'passive metadata, and offline owl:imports while tracking well-formedness', () {
      // Detached malformed/cyclic sh:*Path blank node + cyclic data list +
      // passive sh:declare/sh:rule/owl:imports + empty blank-node targetNode
      // + untyped sh:targetWhere [] + unknown sh: predicate warning.
      final unusedBadPath = BlankNode('unusedPath');
      final cycListA = _ex('listA');
      final cycListB = _ex('listB');
      final emptyTargetBnode = BlankNode('bob');
      final untypedWhere = BlankNode('whereFilter');

      final g = _graph(<Triple>[
        Triple(_ex('Ont'), Rdf.type, Owl.ontology),
        Triple(_ex('Ont'), Owl.imports, IriTerm.parse(ShaclIris.namespace)),
        Triple(_ex('Ont'), Shacl.declare, BlankNode('prefixDecl')),
        Triple(_ex('Ont'), Shacl.rule, BlankNode('passiveRule')),
        // Unused malformed path (subject of 2 triples + 1-item list).
        Triple(unusedBadPath, Shacl.alternativePath, Rdf.nil),
        Triple(unusedBadPath, Rdfs.comment, Literal.string('detached')),
        // Cyclic data list not referenced by any shape list parameter.
        Triple(cycListA, Rdf.first, Literal.integer(1)),
        Triple(cycListA, Rdf.rest, cycListB),
        Triple(cycListB, Rdf.first, Literal.integer(2)),
        Triple(cycListB, Rdf.rest, cycListA),
        // Active shape with empty blank-node targetNode, object-position sh:sparql,
        // untyped sh:targetWhere [], and unknown sh:foo predicate.
        Triple(_ex('MainShape'), Rdf.type, Shacl.classNodeShape),
        Triple(_ex('MainShape'), Shacl.targetNode, emptyTargetBnode),
        Triple(_ex('MainShape'), Shacl.targetSubjectsOf, Shacl.sparql),
        Triple(_ex('MainShape'), Shacl.targetWhere, untypedWhere),
        Triple(
          _ex('MainShape'),
          IriTerm.parse('${ShaclIris.namespace}unknownAnnotation'),
          Literal.string('ignored'),
        ),
        Triple(untypedWhere, Shacl.datatype, Xsd.string),
      ]);

      final warnings = <ShaclWarning>[];
      final ir = compileShapesGraph(
        g,
        options: CompileOptions(onWarning: warnings.add),
      );

      expect(ir.isCertainlyWellFormed, isFalse);
      expect(ir.shapesById.containsKey(_ex('MainShape')), isTrue);
      expect(ir.shapesById.containsKey(untypedWhere), isTrue);

      final mainTargets = ir.shapesById[_ex('MainShape')]!.targets;
      expect(
        mainTargets.whereType<NodeTarget>().single.expression,
        isA<EmptyNodeExpression>(),
      );
      expect(
        warnings.map((w) => w.code),
        containsAll(<ShaclWarningCode>[
          ShaclWarningCode.emptyBlankNodeExpression,
          ShaclWarningCode.unrecognizedShaclNamespacePredicate,
        ]),
      );
    });

    test('attributes ShaclUnsupportedProfileException to the matching ShaclExtensionProfile', () {
      // 1. sparql (sh:sparql, sh:target, or sh:select blank node)
      expect(
        () => compileShapesGraph(
          _graph(<Triple>[
            Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
            Triple(_ex('S'), Shacl.sparql, BlankNode()),
          ]),
        ),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.sparql,
          ),
        ),
      );

      final selectBnode = BlankNode();
      expect(
        () => compileShapesGraph(
          _graph(<Triple>[
            Triple(_ex('S'), Shacl.targetNode, selectBnode),
            Triple(selectBnode, Shacl.select, Literal.string('SELECT * {}')),
          ]),
        ),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.sparql,
          ),
        ),
      );

      // 2. nodeExpressions (sh:expression, TripleTerm evalExpr, non-empty BlankNode evalExpr)
      expect(
        () => compileShapesGraph(
          _graph(<Triple>[
            Triple(
              _ex('S'),
              Shacl.targetNode,
              TripleTerm.from(_ex('a'), _ex('p'), _ex('b')),
            ),
          ]),
        ),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.nodeExpressions,
          ),
        ),
      );

      final exprBnode = BlankNode();
      expect(
        () => compileShapesGraph(
          _graph(<Triple>[
            Triple(_ex('PS'), Rdf.type, Shacl.classPropertyShape),
            Triple(_ex('PS'), Shacl.path, _ex('p')),
            Triple(_ex('PS'), Shacl.values, exprBnode),
            Triple(
              exprBnode,
              IriTerm.parse('http://www.w3.org/ns/shacl-node-expr#pathValues'),
              _ex('q'),
            ),
          ]),
        ),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.nodeExpressions,
          ),
        ),
      );

      // 3. dynamicShacl (shnex:* or sparql:* blank node in Core constraint parameter)
      final dynParam = BlankNode();
      expect(
        () => compileShapesGraph(
          _graph(<Triple>[
            Triple(_ex('PS'), Shacl.path, _ex('p')),
            Triple(_ex('PS'), Shacl.minCount, dynParam),
            Triple(
              dynParam,
              IriTerm.parse('http://www.w3.org/ns/sparql#add'),
              Rdf.nil,
            ),
          ]),
        ),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.dynamicShacl,
          ),
        ),
      );

      // 4. customConstraintComponent
      final paramNode = BlankNode();
      expect(
        () => compileShapesGraph(
          _graph(<Triple>[
            Triple(_ex('MyCC'), Rdf.type, Shacl.constraintComponent),
            Triple(_ex('MyCC'), Shacl.parameter, paramNode),
            Triple(paramNode, Shacl.path, _ex('customParam')),
            Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
            Triple(_ex('S'), _ex('customParam'), Literal.string('val')),
          ]),
        ),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.customConstraintComponent,
          ),
        ),
      );
    });

    test('pre-extracts sh:closed sh:ByTypes collectProperties across deactivated and '
        'conditioned shapes and computes mayProduceFailure sink peeling accurately', () {
      final baseCls = _ex('BaseClass');
      final subCls = _ex('SubClass');
      final helperShape = _ex('HelperNodeShape');
      final targetingShape = _ex('TargetingShape');
      final ps1 = BlankNode('ps1');
      final ps2 = BlankNode('ps2');
      final ps3 = BlankNode('ps3');
      final cycA = _ex('CycA');
      final cycB = _ex('CycB');
      final intoCycle = _ex('IntoCycle');
      final safeBranch = _ex('SafeBranch');

      final g = _graph(<Triple>[
        // SubClass (ShapeClass) -> subClassOf BaseClass (deactivated!) and sh:node HelperNodeShape.
        Triple(subCls, Rdf.type, Shacl.classShapeClass),
        Triple(subCls, Rdfs.subClassOf, baseCls),
        Triple(subCls, Shacl.node, helperShape),
        Triple(subCls, Shacl.closed, Shacl.byTypes),
        Triple(baseCls, Rdf.type, Rdfs.rdfsClass),
        Triple(baseCls, Rdf.type, Shacl.classNodeShape),
        Triple(baseCls, Shacl.deactivated, Literal.boolean(true)),
        Triple(baseCls, Shacl.property, ps1),
        Triple(ps1, Shacl.path, _ex('baseProp')),
        Triple(helperShape, Rdf.type, Shacl.classNodeShape),
        Triple(helperShape, Shacl.condition, safeBranch),
        Triple(helperShape, Shacl.property, ps2),
        Triple(ps2, Shacl.path, _ex('helperProp')),
        Triple(targetingShape, Rdf.type, Shacl.classNodeShape),
        Triple(targetingShape, Shacl.targetClass, subCls),
        Triple(targetingShape, Shacl.property, ps3),
        Triple(ps3, Shacl.path, _ex('targetedProp')),
        // Cycle graph for mayProduceFailure:
        // intoCycle -> cycA <-> cycB; intoCycle -> safeBranch (sink).
        Triple(cycA, Rdf.type, Shacl.classNodeShape),
        Triple(cycA, Shacl.node, cycB),
        Triple(cycB, Rdf.type, Shacl.classNodeShape),
        Triple(cycB, Shacl.not, cycA),
        Triple(intoCycle, Rdf.type, Shacl.classNodeShape),
        Triple(intoCycle, Shacl.node, cycA),
        Triple(intoCycle, Shacl.node, safeBranch),
        Triple(safeBranch, Rdf.type, Shacl.classNodeShape),
      ]);

      final ir = compileShapesGraph(g);

      expect(
        ir.byTypesAllowedPredicatesByType[subCls],
        equals(<IriTerm>{
          _ex('baseProp'),
          _ex('helperProp'),
          _ex('targetedProp'),
        }),
      );

      expect(ir.shapesById[cycA]!.mayProduceFailure, isTrue);
      expect(ir.shapesById[cycB]!.mayProduceFailure, isTrue);
      expect(ir.shapesById[intoCycle]!.mayProduceFailure, isTrue);
      expect(ir.shapesById[safeBranch]!.mayProduceFailure, isFalse);
      expect(ir.shapesById[subCls]!.mayProduceFailure, isFalse);
    });

    test('compiles >= 2,000-depth shape and property-path chains iteratively in O(1) '
        'call-stack space and enforces maxCompileDepth', () {
      const depth = 2050;
      final deepShapes = _graph(const <Triple>[]);
      for (var i = 0; i < depth; i++) {
        final cur = _ex('S$i');
        final next = _ex('S${i + 1}');
        deepShapes
          ..add(Triple(cur, Rdf.type, Shacl.classNodeShape))
          ..add(Triple(cur, Shacl.node, next));
      }
      deepShapes.add(Triple(_ex('S$depth'), Rdf.type, Shacl.classNodeShape));

      // Default maxCompileDepth (256) rejects it cleanly with ShaclQuotaException.
      expect(
        () => compileShapesGraph(deepShapes),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxCompileDepth,
          ),
        ),
      );

      // Raised maxCompileDepth compiles all 2,051 shapes without StackOverflowError.
      final compiledShapes = compileShapesGraph(
        deepShapes,
        options: CompileOptions(quotas: ShaclQuotas(maxCompileDepth: 2200)),
      );
      expect(compiledShapes.shapes.length, equals(depth + 1));

      // Deep nested unary property path of depth 2,050.
      final deepPathGraph = _graph(<Triple>[
        Triple(_ex('DeepPS'), Rdf.type, Shacl.classPropertyShape),
      ]);
      RdfTerm currentPath = _ex('leafPred');
      for (var i = 0; i < depth; i++) {
        final b = BlankNode();
        deepPathGraph.add(Triple(b, Shacl.inversePath, currentPath));
        currentPath = b;
      }
      deepPathGraph.add(Triple(_ex('DeepPS'), Shacl.path, currentPath));

      expect(
        () => compileShapesGraph(deepPathGraph),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxCompileDepth,
          ),
        ),
      );

      final compiledPathIr = compileShapesGraph(
        deepPathGraph,
        options: CompileOptions(quotas: ShaclQuotas(maxCompileDepth: 2200)),
      );
      expect(compiledPathIr.shapesById[_ex('DeepPS')], isA<PropertyShape>());
    });
  });

  group('Phase 2: Node Expressions compiler, Appendix A syntax rules & Dynamic SHACL', () {
    CompiledShapesGraphIr compileFull(
      Graph g, {
      CompileOptions options = const CompileOptions(),
    }) => compileShapesGraph(
      g,
      options: options,
      expressionDelegate: FullExpressionCompilerDelegate(options),
    );

    void expectFullSyntaxError(
      Graph g,
      String? expectedRuleId, {
      CompileOptions options = const CompileOptions(),
    }) {
      expect(
        () => compileFull(g, options: options),
        throwsA(
          isA<ShaclIllFormedShapesGraphException>().having(
            (e) => e.syntaxRuleId,
            'syntaxRuleId',
            expectedRuleId,
          ),
        ),
      );
    }

    test('gates Dynamic SHACL and preserves Core §6.12 errors on non-expression blank nodes', () {
      const noDyn = CompileOptions(enableDynamicShacl: false);

      // Bogus sparql:add fails with ShaclIllFormedShapesGraphException under FullExpressionCompilerDelegate.
      final bogusSparql = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('PS'), Shacl.path, _ex('p')),
          Triple(_ex('PS'), Shacl.minCount, bogusSparql),
          Triple(
            bogusSparql,
            IriTerm.parse('http://www.w3.org/ns/sparql#add'),
            Rdf.nil,
          ),
        ]),
        'minCount-datatype',
      );

      // Valid SparqlExpr.plus throws ShaclUnsupportedProfileException(dynamicShacl) when enableDynamicShacl: false.
      final validPlus = BlankNode();
      final plusGraph = _graph(<Triple>[
        Triple(_ex('PS'), Shacl.path, _ex('p')),
      ]);
      final plusArgs = _addList(plusGraph, <RdfTerm>[
        Literal.integer(1),
        Literal.integer(2),
      ]);
      plusGraph
        ..add(Triple(_ex('PS'), Shacl.minCount, validPlus))
        ..add(Triple(validPlus, SparqlExpr.plus, plusArgs));

      expect(
        () => compileFull(plusGraph, options: noDyn),
        throwsA(
          isA<ShaclUnsupportedProfileException>().having(
            (e) => e.profile,
            'profile',
            ShaclExtensionProfile.dynamicShacl,
          ),
        ),
      );
      expect(compileFull(plusGraph).shapes, hasLength(1));

      // Non-expression blank nodes (`sh:minCount []` and `sh:minCount [ rdfs:label "bad" ]`)
      // preserve Core §6.12 `minCount-datatype` when enableDynamicShacl is false or CoreOnly!
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('PS'), Shacl.path, _ex('p')),
          Triple(_ex('PS'), Shacl.minCount, BlankNode()),
        ]),
        'minCount-datatype',
        options: noDyn,
      );
      final badBnode = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('PS'), Shacl.path, _ex('p')),
          Triple(_ex('PS'), Shacl.minCount, badBnode),
          Triple(badBnode, Rdfs.label, Literal.string('bad')),
        ]),
        'minCount-datatype',
        options: noDyn,
      );
      _expectSyntaxError(
        _graph(<Triple>[
          Triple(_ex('PS'), Shacl.path, _ex('p')),
          Triple(_ex('PS'), Shacl.minCount, badBnode),
          Triple(badBnode, Rdfs.label, Literal.string('bad')),
        ]),
        'minCount-datatype',
      );
    });

    test('enforces strict {true, false} deactivated-datatype and all Appendix A syntax rules', () {
      // Strict {true, false} on sh:deactivated (rejects "1"^^xsd:boolean and "0"^^xsd:boolean).
      for (final lex in <String>['1', '0', 'not-bool']) {
        _expectSyntaxError(
          _graph(<Triple>[
            Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
            Triple(
              _ex('S'),
              Shacl.deactivated,
              Literal.typed(lex, Xsd.boolean),
            ),
          ]),
          'deactivated-datatype',
        );
        expectFullSyntaxError(
          _graph(<Triple>[
            Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
            Triple(
              _ex('S'),
              Shacl.deactivated,
              Literal.typed(lex, Xsd.boolean),
            ),
          ]),
          'deactivated-datatype',
        );
      }
      // Also rejects IRI, TripleTerm, EmptyNodeExpression, and shnex:ListExpression on sh:deactivated.
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('S'), Shacl.deactivated, _ex('notBool')),
        ]),
        'deactivated-datatype',
      );
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
          Triple(_ex('S'), Shacl.deactivated, BlankNode()),
        ]),
        'deactivated-datatype',
      );
      final deactListGraph = _graph(<Triple>[
        Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
      ]);
      final deactListHead = _addList(deactListGraph, <RdfTerm>[
        Literal.boolean(true),
      ]);
      deactListGraph.add(Triple(_ex('S'), Shacl.deactivated, deactListHead));
      expectFullSyntaxError(deactListGraph, 'deactivated-datatype');

      // 0-match blank node attributes enclosing slot's syntaxRuleId (`expression-scope`, `nodeByExpression-scope`, or `null` at `sh:values`).
      final zeroKey1 = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, zeroKey1),
          Triple(zeroKey1, Rdfs.label, Literal.string('no-key')),
        ]),
        'expression-scope',
      );
      final zeroKey2 = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.nodeByExpression, zeroKey2),
          Triple(zeroKey2, Rdfs.label, Literal.string('no-key')),
        ]),
        'nodeByExpression-scope',
      );
      final zeroKey3 = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('PS'), Rdf.type, Shacl.classPropertyShape),
          Triple(_ex('PS'), Shacl.path, _ex('p')),
          Triple(_ex('PS'), Shacl.values, zeroKey3),
          Triple(zeroKey3, Rdfs.label, Literal.string('no-key')),
        ]),
        null,
      );

      // >= 2-match blank node attributes lexicographically first colliding function IRI!
      // `Shnex.countExpression` (<...#CountExpression>) < `Shnex.distinctExpression` (<...#DistinctExpression>).
      final multiKey = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, multiKey),
          Triple(multiKey, Shnex.distinct, _ex('a')),
          Triple(multiKey, Shnex.count, _ex('b')),
        ]),
        'CountExpression-syntax',
      );

      // Built-in expression syntax rules:
      // 1. ListExpression-syntax (blank-node member forbidden; extra predicate forbidden)
      final badListG = _graph(<Triple>[
        Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
      ]);
      final badListHead = _addList(badListG, <RdfTerm>[BlankNode()]);
      badListG.add(Triple(_ex('S'), Shacl.expression, badListHead));
      expectFullSyntaxError(badListG, 'ListExpression-syntax');

      // 2. VarExpression-syntax (empty string or non-string)
      final badVar = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badVar),
          Triple(badVar, Shnex.var_, Literal.string('')),
        ]),
        'VarExpression-syntax',
      );

      // 3. PathValuesExpression-syntax (invalid path literal)
      final badPv = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badPv),
          Triple(badPv, Shnex.pathValues, Literal.string('not-a-path')),
        ]),
        'PathValuesExpression-syntax',
      );

      // 4. ExistsExpression-syntax (extra predicate)
      final badEx = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badEx),
          Triple(badEx, Shnex.exists, _ex('a')),
          Triple(badEx, Rdfs.comment, Literal.string('x')),
        ]),
        'ExistsExpression-syntax',
      );

      // 5. IfExpression-syntax (missing both shnex:then and shnex:else)
      final badIf = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badIf),
          Triple(badIf, Shnex.if_, Literal.boolean(true)),
        ]),
        'IfExpression-syntax',
      );

      // 6. DistinctExpression-syntax (direct blank-node AST cycle)
      final cycDist = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, cycDist),
          Triple(cycDist, Shnex.distinct, cycDist),
        ]),
        'DistinctExpression-syntax',
      );

      // 7 & 8. IntersectionExpression-syntax & ConcatExpression-syntax (non-list argument)
      final badInter = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badInter),
          Triple(badInter, Shnex.intersection, _ex('notAList')),
        ]),
        'IntersectionExpression-syntax',
      );
      final badConcat = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badConcat),
          Triple(badConcat, Shnex.concat, _ex('notAList')),
        ]),
        'ConcatExpression-syntax',
      );

      // 9. RemoveExpression-syntax (missing shnex:nodes)
      final badRem = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badRem),
          Triple(badRem, Shnex.remove, _ex('a')),
        ]),
        'RemoveExpression-syntax',
      );

      // 10. FilterShapeExpression-syntax (Literal shape argument & missing shnex:nodes)
      final badFs = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badFs),
          Triple(badFs, Shnex.filterShape, Literal.integer(1)),
          Triple(badFs, Shnex.nodes, _ex('a')),
        ]),
        'FilterShapeExpression-syntax',
      );

      // 11 & 12. LimitExpression-syntax & OffsetExpression-syntax (negative integer)
      final badLim = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badLim),
          Triple(badLim, Shnex.limit, Literal.integer(-1)),
          Triple(badLim, Shnex.nodes, _ex('a')),
        ]),
        'LimitExpression-syntax',
      );
      final badOff = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badOff),
          Triple(badOff, Shnex.offset, Literal.integer(-1)),
          Triple(badOff, Shnex.nodes, _ex('a')),
        ]),
        'OffsetExpression-syntax',
      );

      // 13. OrderByExpression-syntax (invalid shnex:desc)
      final badOrd = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badOrd),
          Triple(badOrd, Shnex.orderBy, _ex('a')),
          Triple(badOrd, Shnex.nodes, _ex('b')),
          Triple(badOrd, Shnex.desc, Literal.string('yes')),
        ]),
        'OrderByExpression-syntax',
      );

      // 14. FlatMapExpression-syntax (extra predicate)
      final badFm = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badFm),
          Triple(badFm, Shnex.flatMap, _ex('a')),
          Triple(badFm, Rdfs.comment, Literal.string('bad')),
        ]),
        'FlatMapExpression-syntax',
      );

      // 15, 16, 17. FindFirstExpression-syntax, MatchAllExpression-syntax, NodesMatchingExpression-syntax (Literal shape)
      for (final (pred, rule) in <(IriTerm, String)>[
        (Shnex.findFirst, 'FindFirstExpression-syntax'),
        (Shnex.matchAll, 'MatchAllExpression-syntax'),
        (Shnex.nodesMatching, 'NodesMatchingExpression-syntax'),
      ]) {
        final b = BlankNode();
        expectFullSyntaxError(
          _graph(<Triple>[
            Triple(_ex('S'), Shacl.expression, b),
            Triple(b, pred, Literal.string('not-a-shape')),
          ]),
          rule,
        );
      }

      // 18–22. Count, Min, Max, Sum, InstancesOf (multiple values for key predicate)
      for (final (pred, rule) in <(IriTerm, String)>[
        (Shnex.count, 'CountExpression-syntax'),
        (Shnex.min, 'MinExpression-syntax'),
        (Shnex.max, 'MaxExpression-syntax'),
        (Shnex.sum, 'SumExpression-syntax'),
        (Shnex.instancesOf, 'InstancesOfExpression-syntax'),
      ]) {
        final b = BlankNode();
        expectFullSyntaxError(
          _graph(<Triple>[
            Triple(_ex('S'), Shacl.expression, b),
            Triple(b, pred, _ex('a')),
            Triple(b, pred, _ex('b')),
          ]),
          rule,
        );
      }

      // 23. ArgExpression-syntax (must be IriTerm or xsd:integer)
      final badArg = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badArg),
          Triple(badArg, Shnex.arg, Literal.string('not-int-or-iri')),
        ]),
        'ArgExpression-syntax',
      );

      // 24. ConformsToShapeExpression-syntax (arity != 2)
      final badCts = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badCts),
          Triple(badCts, Shnex.conformsToShape, _ex('onlyOneArg')),
        ]),
        'ConformsToShapeExpression-syntax',
      );

      // 25. sparql-syntax (wrong arity or extra predicate)
      final badSp = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(_ex('S'), Shacl.expression, badSp),
          Triple(badSp, SparqlExpr.now, _ex('unexpectedArg')),
        ]),
        'sparql-syntax',
      );
    });

    test('validates Section 6 custom function headers, key collisions, 0-body tolerance, and call cycles', () {
      // 0-sh:bodyExpression ontology definitions (like shnex.ttl / shnex-sparql.ttl) are ignored cleanly!
      final ontGraph = _graph(<Triple>[
        Triple(Shnex.distinctExpression, Rdf.type, Rdfs.rdfsClass),
        Triple(
          Shnex.distinctExpression,
          Rdfs.subClassOf,
          Shacl.classNamedParameterExpression,
        ),
        Triple(
          SparqlExpr.plus,
          Rdf.type,
          Shacl.classListParameterExpressionFunction,
        ),
        Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
      ]);
      expect(compileFull(ontGraph).customFunctionsByIri, isEmpty);

      // CustomNamedParameterFunction-syntax: missing keyParameter == true ("1"^^xsd:boolean does NOT activate!)
      final p1 = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(
            _ex('BadNamedFn'),
            Rdf.type,
            Shacl.classNamedParameterExpressionFunction,
          ),
          Triple(
            _ex('BadNamedFn'),
            Rdfs.subClassOf,
            Shacl.classNamedParameterExpression,
          ),
          Triple(_ex('BadNamedFn'), Shacl.bodyExpression, Literal.integer(1)),
          Triple(_ex('BadNamedFn'), Shacl.parameter, p1),
          Triple(p1, Shacl.path, _ex('myParam')),
          Triple(p1, Shacl.keyParameter, Literal.typed('1', Xsd.boolean)),
        ]),
        'CustomNamedParameterFunction-syntax',
      );

      // CustomNamedParameterFunction-syntax: keyParameter collides with built-in predicate!
      final pCollide = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(
            _ex('CollideFn'),
            Rdf.type,
            Shacl.classNamedParameterExpressionFunction,
          ),
          Triple(
            _ex('CollideFn'),
            Rdfs.subClassOf,
            Shacl.classNamedParameterExpression,
          ),
          Triple(_ex('CollideFn'), Shacl.bodyExpression, Literal.integer(1)),
          Triple(_ex('CollideFn'), Shacl.parameter, pCollide),
          Triple(pCollide, Shacl.path, Shnex.distinct),
          Triple(pCollide, Shacl.keyParameter, Literal.boolean(true)),
        ]),
        'CustomNamedParameterFunction-syntax',
      );

      // CustomListParameterFunction-syntax: missing subclass of sh:ListParameterExpression
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(
            _ex('BadListFn'),
            Rdf.type,
            Shacl.classListParameterExpressionFunction,
          ),
          Triple(_ex('BadListFn'), Shacl.bodyExpression, Literal.integer(1)),
        ]),
        'CustomListParameterFunction-syntax',
      );

      // CustomNamedParameterExpression-syntax: missing mandatory non-optional parameter
      final pKey = BlankNode('pKey');
      final pReq = BlankNode('pReq');
      final badCall = BlankNode('badCall');
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(
            _ex('MyNamedFn'),
            Rdf.type,
            Shacl.classNamedParameterExpressionFunction,
          ),
          Triple(
            _ex('MyNamedFn'),
            Rdfs.subClassOf,
            Shacl.classNamedParameterExpression,
          ),
          Triple(_ex('MyNamedFn'), Shacl.bodyExpression, Literal.boolean(true)),
          Triple(_ex('MyNamedFn'), Shacl.parameter, pKey),
          Triple(pKey, Shacl.path, _ex('keyP')),
          Triple(pKey, Shacl.keyParameter, Literal.boolean(true)),
          Triple(_ex('MyNamedFn'), Shacl.parameter, pReq),
          Triple(pReq, Shacl.path, _ex('reqP')),
          Triple(_ex('S'), Shacl.expression, badCall),
          Triple(badCall, _ex('keyP'), Literal.integer(1)),
        ]),
        'CustomNamedParameterExpression-syntax',
      );

      // CustomListParameterExpression-syntax: extra predicate on list-function call blank node
      final badListCall = BlankNode();
      expectFullSyntaxError(
        _graph(<Triple>[
          Triple(
            _ex('MyListFn'),
            Rdf.type,
            Shacl.classListParameterExpressionFunction,
          ),
          Triple(
            _ex('MyListFn'),
            Rdfs.subClassOf,
            Shacl.classListParameterExpression,
          ),
          Triple(_ex('MyListFn'), Shacl.bodyExpression, Literal.boolean(true)),
          Triple(_ex('S'), Shacl.expression, badListCall),
          Triple(badListCall, _ex('MyListFn'), Rdf.nil),
          Triple(badListCall, Rdfs.comment, Literal.string('extra')),
        ]),
        'CustomListParameterExpression-syntax',
      );

      // Recursive custom named function marks `mayProduceFailure = true` via call-graph cycle closure!
      final recParam = BlankNode('recP');
      final recBodyCall = BlankNode('recBody');
      final shapeCall = BlankNode('shapeCall');
      final cycFnIr = compileFull(
        _graph(<Triple>[
          Triple(
            _ex('RecFn'),
            Rdf.type,
            Shacl.classNamedParameterExpressionFunction,
          ),
          Triple(
            _ex('RecFn'),
            Rdfs.subClassOf,
            Shacl.classNamedParameterExpression,
          ),
          Triple(_ex('RecFn'), Shacl.parameter, recParam),
          Triple(recParam, Shacl.path, _ex('recKey')),
          Triple(recParam, Shacl.keyParameter, Literal.boolean(true)),
          Triple(_ex('RecFn'), Shacl.bodyExpression, recBodyCall),
          Triple(recBodyCall, _ex('recKey'), Literal.boolean(true)),
          Triple(_ex('CallerShape'), Shacl.expression, shapeCall),
          Triple(shapeCall, _ex('recKey'), Literal.boolean(true)),
        ]),
      );
      expect(
        cycFnIr
            .customFunctionsByIri[_ex('RecFn')]!
            .closedFacts
            .hasLocalFailureOp,
        isTrue,
      );
      expect(cycFnIr.shapesById[_ex('CallerShape')]!.mayProduceFailure, isTrue);
    });

    test(
      'charges sh:expression CBD copies against maxTotalShapesTriples, tracks unvisited '
      'expression blank nodes, and emits ignoredDynamicHasValueBlankNode',
      () {
        // Shared 4-triple blank-node expression attached to 3 sh:expression constraints
        // copies 12 CBD triples on top of base graph triples -> triggers maxTotalShapesTriples!
        final sharedExpr = BlankNode('shared');
        final innerExpr = BlankNode('inner');
        final cbdGraph = _graph(<Triple>[
          Triple(_ex('S1'), Shacl.expression, sharedExpr),
          Triple(_ex('S2'), Shacl.expression, sharedExpr),
          Triple(_ex('S3'), Shacl.expression, sharedExpr),
          Triple(sharedExpr, Shnex.exists, innerExpr),
          Triple(innerExpr, Shnex.distinct, Literal.boolean(true)),
        ]);
        // Base graph has 5 triples; 3 * 2 = 6 copied CBD triples -> total 11 triples.
        expect(
          () => compileFull(
            cbdGraph,
            options: CompileOptions(
              quotas: ShaclQuotas(maxTotalShapesTriples: 8),
            ),
          ),
          throwsA(
            isA<ShaclQuotaException>().having(
              (e) => e.kind,
              'kind',
              ShaclQuotaKind.maxTotalShapesTriples,
            ),
          ),
        );
        expect(
          compileFull(
            cbdGraph,
            options: CompileOptions(
              quotas: ShaclQuotas(maxTotalShapesTriples: 11),
            ),
          ).isCertainlyWellFormed,
          isTrue,
        );

        // Unvisited detached expression blank node downgrades isCertainlyWellFormed to false!
        final detachedExpr = BlankNode('detached');
        final unvisitedIr = compileFull(
          _graph(<Triple>[
            Triple(_ex('S'), Rdf.type, Shacl.classNodeShape),
            Triple(detachedExpr, Shnex.var_, Literal.string('orphan')),
          ]),
        );
        expect(unvisitedIr.isCertainlyWellFormed, isFalse);

        // sh:hasValue with a blank node carrying expression triples stays HasValueCoreConstraint
        // and emits ShaclWarningCode.ignoredDynamicHasValueBlankNode!
        final hvExprNode = BlankNode('hvExpr');
        final warnings = <ShaclWarning>[];
        final hvIr = compileFull(
          _graph(<Triple>[
            Triple(_ex('PS'), Shacl.path, _ex('p')),
            Triple(_ex('PS'), Shacl.hasValue, hvExprNode),
            Triple(hvExprNode, SparqlExpr.now, Rdf.nil),
          ]),
          options: CompileOptions(onWarning: warnings.add),
        );
        expect(
          hvIr.shapesById[_ex('PS')]!.constraints.single,
          isA<HasValueCoreConstraint>(),
        );
        expect(
          warnings.map((w) => w.code),
          contains(ShaclWarningCode.ignoredDynamicHasValueBlankNode),
        );
      },
    );

    test('compiles 28 Dynamic SHACL parameters, demand-compiles filter shapes, and '
        'propagates Stage 11 (conforms, targets) fallibility & determinism', () {
      // 1. Dynamic sh:qualifiedValueShapesDisjoint precomputes siblingShapes and emits
      // separate QualifiedMinCount and QualifiedMaxCount DynamicCoreConstraints.
      final dynDisj = BlankNode('dynDisj');
      final randExpr = BlankNode('randExpr');
      final qParent = _ex('QParent');
      final qProp1 = _ex('QProp1');
      final qProp2 = _ex('QProp2');
      final qVal1 = _ex('QVal1');
      final qVal2 = BlankNode('qVal2Anon');
      final qGraph = _graph(<Triple>[
        Triple(qParent, Rdf.type, Shacl.classNodeShape),
        Triple(qParent, Shacl.property, qProp1),
        Triple(qParent, Shacl.property, qProp2),
        Triple(qProp1, Shacl.path, _ex('p')),
        Triple(qProp1, Shacl.qualifiedValueShape, qVal1),
        Triple(qProp1, Shacl.qualifiedMinCount, Literal.integer(1)),
        Triple(qProp1, Shacl.qualifiedMaxCount, Literal.integer(2)),
        Triple(qProp1, Shacl.qualifiedValueShapesDisjoint, dynDisj),
        Triple(dynDisj, Shnex.exists, Literal.boolean(true)),
        Triple(qProp2, Shacl.path, _ex('p')),
        Triple(qProp2, Shacl.qualifiedValueShape, qVal2),
        Triple(qProp2, Shacl.qualifiedMinCount, Literal.integer(1)),
        Triple(qVal1, Shacl.datatype, Xsd.string),
        // Anonymous BlankNode sibling shape uses sparql:rand -> taints named qProp1 & qParent!
        Triple(qVal2, Shacl.expression, randExpr),
        Triple(randExpr, SparqlExpr.rand, Rdf.nil),
      ]);
      final qIr = compileFull(qGraph);
      final dynConstraints = qIr.shapesById[qProp1]!.constraints
          .whereType<DynamicCoreConstraint>()
          .toList();
      expect(dynConstraints, hasLength(2));
      final minSpec =
          dynConstraints
                  .firstWhere(
                    (c) =>
                        c.constraintComponent ==
                        Shacl.qualifiedMinCountConstraintComponent,
                  )
                  .spec
              as DynamicQualifiedMinCountSpec;
      final maxSpec =
          dynConstraints
                  .firstWhere(
                    (c) =>
                        c.constraintComponent ==
                        Shacl.qualifiedMaxCountConstraintComponent,
                  )
                  .spec
              as DynamicQualifiedMaxCountSpec;
      expect(minSpec.siblingShapes.map((s) => s.id), contains(qVal2));
      expect(maxSpec.siblingShapes.map((s) => s.id), contains(qVal2));
      expect(qIr.shapesById[qProp1]!.isDeterministic, isFalse);
      expect(qIr.shapesById[qParent]!.isDeterministic, isFalse);

      // 2. sh:uniqueValuesFor depends on targets(S): non-deterministic sh:targetNode
      // makes both targetsAreDeterministic and isDeterministic false on S!
      final bnodeTarget = BlankNode('bnodeTarget');
      final uvShape = _ex('UvShape');
      final uvIr = compileFull(
        _graph(<Triple>[
          Triple(uvShape, Shacl.targetNode, bnodeTarget),
          Triple(bnodeTarget, SparqlExpr.bnode, Rdf.nil),
          Triple(uvShape, Shacl.uniqueValuesFor, _ex('email')),
        ]),
      );
      expect(uvIr.shapesById[uvShape]!.targetsAreDeterministic, isFalse);
      expect(uvIr.shapesById[uvShape]!.isDeterministic, isFalse);
      expect(uvIr.shapesById[uvShape]!.mayProduceFailure, isTrue);

      // 3. Two-pass dynamic shape dispatch: deterministic when all named shapes are
      // deterministic, non-deterministic when any named shape is non-deterministic.
      final nbeShape = _ex('NbeShape');
      final allDetIr = compileFull(
        _graph(<Triple>[
          Triple(_ex('CleanNamed'), Shacl.datatype, Xsd.string),
          Triple(nbeShape, Shacl.nodeByExpression, _ex('CleanNamed')),
        ]),
      );
      expect(allDetIr.shapesById[nbeShape]!.isDeterministic, isTrue);

      final randNamed = _ex('RandNamed');
      final randB = BlankNode('randB');
      final taintedDynIr = compileFull(
        _graph(<Triple>[
          Triple(randNamed, Shacl.expression, randB),
          Triple(randB, SparqlExpr.uuid, Rdf.nil),
          Triple(nbeShape, Shacl.nodeByExpression, _ex('CleanNamed')),
        ]),
      );
      expect(taintedDynIr.shapesById[nbeShape]!.isDeterministic, isFalse);

      // 4. Demand-seeded standalone expression compilation on unresolved constrained
      // and unconstrained IRI filter shapes without scanning unrelated triples!
      final baseIr = compileFull(
        _graph(<Triple>[
          Triple(_ex('PreCompiledShape'), Shacl.datatype, Xsd.integer),
        ]),
      );
      final exprGraph = _graph(<Triple>[
        Triple(_ex('AdHocConstrained'), Shacl.minLength, Literal.integer(3)),
      ]);
      // Add 500 unrelated triples while enforcing maxTotalShapesTriples: 20!
      for (var i = 0; i < 500; i++) {
        exprGraph.add(Triple(_ex('noise$i'), _ex('p'), Literal.integer(i)));
      }
      final filterExprNode = BlankNode('filterExpr');
      final innerFilter = BlankNode('innerFilter');
      exprGraph
        ..add(
          Triple(filterExprNode, Shnex.filterShape, _ex('AdHocConstrained')),
        )
        ..add(Triple(filterExprNode, Shnex.nodes, innerFilter))
        ..add(Triple(innerFilter, Shnex.filterShape, _ex('AdHocUnconstrained')))
        ..add(Triple(innerFilter, Shnex.nodes, Literal.string('hello')));

      final standalone = compileStandaloneNodeExpression(
        expressionGraph: exprGraph,
        expressionNode: filterExprNode,
        baseIr: baseIr,
        expressionDelegate: const FullExpressionCompilerDelegate(
          CompileOptions(),
        ),
        quotas: ShaclQuotas(maxTotalShapesTriples: 20),
      );
      expect(standalone.functionIri, equals(Shnex.filterShapeExpression));
      // Base IR remains completely unmutated!
      expect(baseIr.shapesById.containsKey(_ex('AdHocConstrained')), isFalse);
      expect(baseIr.shapesById.containsKey(_ex('AdHocUnconstrained')), isFalse);
    });
  });
}
