import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/src/graph.dart'
    show
        debugHasOspIndex,
        debugHasPosIndex,
        debugOspOuterCount,
        debugPosOuterCount,
        debugSpoOuterCount;
import 'package:test/test.dart';

void main() {
  final exS1 = IriTerm.parse('http://example.org/s1');
  final exS2 = IriTerm.parse('http://example.org/s2');
  final exP1 = IriTerm.parse('http://example.org/p1');
  final exP2 = IriTerm.parse('http://example.org/p2');
  final exO1 = Literal.string('o1');
  final exO2 = Literal.integer(2);
  final exG1 = IriTerm.parse('http://example.org/g1');
  final exG2 = IriTerm.parse('http://example.org/g2');

  group('InMemoryGraph: 8-Pattern Routing, Lazy Indexing & Cascade Pruning', () {
    test('routes all 8 patterns identically to an unindexed oracle and materializes POS/OSP lazily', () {
      final b1 = BlankNode('b1');
      final seed = <Triple>[
        Triple(exS1, exP1, exO1),
        Triple(exS1, exP1, exO2),
        Triple(exS1, exP2, exO1),
        Triple(exS2, exP1, exO2),
        Triple(b1, exP2, exO2),
      ];
      final graph = InMemoryGraph(seed);

      expect(graph.length, 5);
      expect(graph.isEmpty, isFalse);
      expect(graph.isNotEmpty, isTrue);
      expect(graph.toString(), 'Graph(length: 5)');
      expect(debugHasPosIndex(graph), isFalse);
      expect(debugHasOspIndex(graph), isFalse);

      // `subjects`, `predicates`, `objects`, `objectsOf`, `(null, null, null)`,
      // `(S, P, O)`, `(S, P, null)`, and `(S, null, null)` must NOT
      // materialize POS or OSP.
      expect(graph.subjects.toSet(), {exS1, exS2, b1});
      expect(graph.predicates.toSet(), {exP1, exP2});
      expect(graph.objects.toSet(), {exO1, exO2});
      expect(graph.objectsOf(exS1, exP1).toList(), [exO1, exO2]);
      expect(graph.objectsOf(exS2, exP2), isEmpty);

      expect(graph.match().toList(), seed);
      expect(
        graph.match(subject: exS1, predicate: exP1, object: exO1).toList(),
        [Triple(exS1, exP1, exO1)],
      );
      expect(
        graph.match(subject: exS1, predicate: exP2, object: exO2),
        isEmpty,
      );
      expect(graph.match(subject: exS1, predicate: exP1).toList(), [
        Triple(exS1, exP1, exO1),
        Triple(exS1, exP1, exO2),
      ]);
      expect(graph.match(subject: exS1).toList(), [
        Triple(exS1, exP1, exO1),
        Triple(exS1, exP1, exO2),
        Triple(exS1, exP2, exO1),
      ]);

      expect(debugHasPosIndex(graph), isFalse);
      expect(debugHasOspIndex(graph), isFalse);

      // `(S, null, O)` materializes OSP (leaving POS unmaterialized).
      expect(graph.match(subject: exS1, object: exO1).toSet(), {
        Triple(exS1, exP1, exO1),
        Triple(exS1, exP2, exO1),
      });
      expect(debugHasOspIndex(graph), isTrue);
      expect(debugHasPosIndex(graph), isFalse);

      // `(null, P, null)` materializes POS.
      expect(graph.match(predicate: exP2).toSet(), {
        Triple(exS1, exP2, exO1),
        Triple(b1, exP2, exO2),
      });
      expect(debugHasPosIndex(graph), isTrue);

      // Now verify all 8 pattern shapes against a filter oracle, including
      // after incremental `add` and `remove`.
      final added = Triple(exS2, exP2, exO1);
      expect(graph.add(added), isTrue);
      expect(graph.add(added), isFalse);
      expect(graph.remove(Triple(exS1, exP1, exO2)), isTrue);
      expect(graph.remove(Triple(exS1, exP1, exO2)), isFalse);

      final expectedNow = graph.triples.toList();
      expect(graph.predicates.toSet(), {exP1, exP2});
      expect(graph.objects.toSet(), {exO1, exO2});

      final sCandidates = <RdfSubject?>[null, exS1, exS2, b1, BlankNode('u')];
      final pCandidates = <IriTerm?>[
        null,
        exP1,
        exP2,
        IriTerm.parse('http://example.org/pu'),
      ];
      final oCandidates = <RdfTerm?>[null, exO1, exO2, Literal.string('ou')];

      for (final s in sCandidates) {
        for (final p in pCandidates) {
          for (final o in oCandidates) {
            final oracle = expectedNow
                .where(
                  (t) =>
                      (s == null || t.subject == s) &&
                      (p == null || t.predicate == p) &&
                      (o == null || t.object == o),
                )
                .toSet();
            expect(
              graph.match(subject: s, predicate: p, object: o).toSet(),
              equals(oracle),
              reason: 'pattern ($s, $p, $o)',
            );
          }
        }
      }

      // Remove all triples one by one and verify empty nested maps are pruned.
      for (final t in expectedNow) {
        expect(graph.remove(t), isTrue);
      }
      expect(graph.isEmpty, isTrue);
      expect(debugSpoOuterCount(graph), 0);
      expect(debugPosOuterCount(graph), 0);
      expect(debugOspOuterCount(graph), 0);

      // `clear()` drops materialized secondary indexes.
      graph.add(Triple(exS1, exP1, exO1));
      expect(debugHasPosIndex(graph), isTrue);
      graph.clear();
      expect(debugHasPosIndex(graph), isFalse);
      expect(debugHasOspIndex(graph), isFalse);
    });

    test('preserves deduplicated Triple instance on case-insensitive language tags', () {
      final g = Graph();
      final first = Triple(exS1, exP1, Literal.langString('chat', 'FR'));
      final duplicateLower = Triple(
        exS1,
        exP1,
        Literal.langString('chat', 'fr'),
      );

      expect(g.add(first), isTrue);
      expect(g.add(duplicateLower), isFalse);
      expect(g.contains(duplicateLower), isTrue);
      expect(identical(g.match(subject: exS1).single, first), isTrue);
      expect(
        identical(
          g
              .match(
                subject: exS1,
                predicate: exP1,
                object: duplicateLower.object,
              )
              .single,
          first,
        ),
        isTrue,
      );
    });

    test('maintains O(1) isGround and RdfVersionProfile transitions', () {
      final g = Graph();
      expect(g.isGround, isTrue);
      expect(g.minimumProfile, RdfVersionProfile.rdf11);
      expect(RdfVersionProfile.rdf11.label, '1.1');
      expect(RdfVersionProfile.rdf12Basic.label, '1.2-basic');
      expect(RdfVersionProfile.rdf12.label, '1.2');

      final t11 = Triple(exS1, exP1, Literal.langString('hi', 'en'));
      final tDir = Triple(
        exS1,
        exP1,
        Literal.langString('hi', 'ar', BaseDirection.rtl),
      );
      final b = BlankNode('b');
      final tReified = Triple(
        exS1,
        Rdf.reifies,
        Triple(b, exP2, exO1).toTerm(),
      );

      g.add(t11);
      expect(g.isGround, isTrue);
      expect(g.minimumProfile, RdfVersionProfile.rdf11);

      g.add(tDir);
      expect(g.isGround, isTrue);
      expect(g.minimumProfile, RdfVersionProfile.rdf12Basic);

      g.add(tReified);
      expect(g.isGround, isFalse);
      expect(g.minimumProfile, RdfVersionProfile.rdf12);

      g.remove(tReified);
      expect(g.isGround, isTrue);
      expect(g.minimumProfile, RdfVersionProfile.rdf12Basic);

      g.remove(tDir);
      expect(g.minimumProfile, RdfVersionProfile.rdf11);
    });
  });

  group('Dataset, GraphTarget & Live NamedGraph Proxy', () {
    test(
      'disambiguates GraphTarget selectors and implements value equality',
      () {
        final tDef = Triple(exS1, exP1, exO1);
        final tG1 = Triple(exS1, exP1, exO2);
        final tG2 = Triple(exS2, exP2, exO1);
        final ds = Dataset([Quad(tDef), Quad(tG1, exG1), Quad(tG2, exG2)]);

        expect(ds.length, 3);
        expect(ds.isEmpty, isFalse);
        expect(ds.isNotEmpty, isTrue);
        expect(ds.toString(), 'Dataset(quads: 3, namedGraphs: 2)');
        expect(
          GraphTarget.named(IriTerm.parse('http://example.org/g1')),
          equals(GraphTarget.fromGraphName(exG1)),
        );
        expect(
          GraphTarget.named(exG1).hashCode,
          equals(GraphTarget.fromGraphName(exG1).hashCode),
        );
        expect(GraphTarget.fromGraphName(null), same(GraphTarget.defaultGraph));
        expect(GraphTarget.all.toString(), 'GraphTarget.all');
        expect(GraphTarget.defaultGraph.toString(), 'GraphTarget.defaultGraph');
        expect(
          GraphTarget.named(exG1).toString(),
          'GraphTarget.named(<http://example.org/g1>)',
        );

        expect(ds.matchQuads(graph: GraphTarget.defaultGraph).toList(), [
          Quad(tDef),
        ]);
        expect(ds.matchQuads(graph: GraphTarget.named(exG1)).toList(), [
          Quad(tG1, exG1),
        ]);
        expect(
          ds.matchQuads(
            graph: GraphTarget.named(
              IriTerm.parse('http://example.org/absent'),
            ),
          ),
          isEmpty,
        );
        expect(ds.matchQuads(predicate: exP1).toSet(), {
          Quad(tDef),
          Quad(tG1, exG1),
        });

        expect(ds.removeMatchingQuads(graph: GraphTarget.defaultGraph), 1);
        expect(ds.defaultGraph.isEmpty, isTrue);
        expect(ds.length, 2);
      },
    );

    test('keeps dataset.namedGraph(name) live across pre-insertion handles, auto-pruning, and re-insertion', () {
      final ds = Dataset();
      // Acquire two handles BEFORE `exG1` exists.
      final handle1 = ds.namedGraph(exG1);
      final handle2 = ds.namedGraph(exG1);

      expect(ds.containsNamedGraph(exG1), isFalse);
      expect(ds.namedGraphNames, isEmpty);
      expect(handle1.isEmpty, isTrue);
      expect(handle1.length, 0);
      expect(handle1.isGround, isTrue);
      expect(handle1.minimumProfile, RdfVersionProfile.rdf11);
      expect(handle1.match(), isEmpty);
      expect(handle1.objectsOf(exS1, exP1), isEmpty);
      expect(handle1.containsSameTriples(Graph()), isTrue);

      // Empty mergeFrom or addAll does not register an empty named graph.
      expect(handle1.mergeFrom(Graph()), isEmpty);
      handle1.addAll(const <Triple>[]);
      expect(ds.containsNamedGraph(exG1), isFalse);

      // Mutate through handle1 and handle2 -> both see unified state!
      final t1 = Triple(exS1, exP1, exO1);
      final t2 = Triple(exS2, exP2, exO2);
      expect(handle1.add(t1), isTrue);
      expect(ds.containsNamedGraph(exG1), isTrue);
      expect(ds.namedGraphNames, {exG1});
      expect(handle2.add(t2), isTrue);

      expect(ds.length, 2);
      expect(handle1.length, 2);
      expect(handle2.length, 2);
      expect(handle1.triples.lookup(t1), same(t1));
      expect(ds.quads.lookup(Quad(t1, exG1)), Quad(t1, exG1));

      // Prune via `removeNamedGraph` then re-insert via `addQuad`:
      // both existing handles automatically observe the newly created graph!
      expect(ds.removeNamedGraph(exG1), isTrue);
      expect(ds.removeNamedGraph(exG1), isFalse);
      expect(ds.containsNamedGraph(exG1), isFalse);
      expect(handle1.isEmpty, isTrue);

      final t3 = Triple(exS1, exP2, exO1);
      expect(ds.addQuad(Quad(t3, exG1)), isTrue);
      expect(handle1.contains(t3), isTrue);
      expect(handle2.triples.toList(), [t3]);

      // Removing the last triple via `handle2.remove` auto-prunes `exG1`.
      expect(handle2.remove(t3), isTrue);
      expect(ds.containsNamedGraph(exG1), isFalse);
      expect(ds.isEmpty, isTrue);
    });

    test('tracks Dataset.isGround and minimumProfile across BlankNode graph names', () {
      final ds = Dataset();
      final bGraph = BlankNode('graph');
      final groundTriple = Triple(exS1, exP1, exO1);

      // Ground triple inside a BlankNode-named graph makes `namedGraph.isGround`
      // true, while `Dataset.isGround` MUST be false!
      ds.addQuad(Quad(groundTriple, bGraph));
      expect(ds.namedGraph(bGraph).isGround, isTrue);
      expect(ds.isGround, isFalse);

      // Removing the quad auto-prunes `bGraph` and restores `isGround == true`.
      ds.removeQuad(Quad(groundTriple, bGraph));
      expect(ds.isGround, isTrue);

      // Verify Dataset `minimumProfile` across named graphs and `clear()`.
      final dirTriple = Triple(
        exS1,
        exP1,
        Literal.langString('مرحبا', 'ar', BaseDirection.rtl),
      );
      final ttTriple = Triple(
        exS1,
        Rdf.reifies,
        Triple(exS2, exP2, exO2).toTerm(),
      );
      ds.namedGraph(exG1).add(dirTriple);
      expect(ds.minimumProfile, RdfVersionProfile.rdf12Basic);
      ds.namedGraph(exG2).add(ttTriple);
      expect(ds.minimumProfile, RdfVersionProfile.rdf12);
      ds.removeNamedGraph(exG2);
      expect(ds.minimumProfile, RdfVersionProfile.rdf12Basic);
      ds.clear();
      expect(ds.minimumProfile, RdfVersionProfile.rdf11);
      expect(ds.isEmpty, isTrue);
    });
  });

  group('Union, RDF Merge (Including Self-Merge), Equality & Views', () {
    test('addAll preserves BlankNodes while mergeFrom and mergeFromDataset freshen BlankNodes consistently', () {
      final bSubj = BlankNode('s');
      final bNested = BlankNode('nested');
      final bGraph = BlankNode('g');

      final srcGraph = Graph([
        Triple(bSubj, exP1, Triple(bNested, exP2, bSubj).toTerm()),
      ]);

      // RDF Union (`addAll`) preserves BlankNode identity.
      final unionTarget = Graph()..addAll(srcGraph.triples);
      expect(unionTarget.containsSameTriples(srcGraph), isTrue);

      // RDF Merge (`mergeFrom`) freshens all BlankNodes consistently.
      final mergeTarget = Graph();
      final map1 = mergeTarget.mergeFrom(srcGraph);
      expect(map1.keys.toSet(), {bSubj, bNested});
      expect(map1[bSubj], isNot(same(bSubj)));
      expect(map1[bNested], isNot(same(bNested)));
      expect(mergeTarget.containsSameTriples(srcGraph), isFalse);

      // Self-merge (`g.mergeFrom(g)` and `g.mergeFrom(g.asUnmodifiable())`)
      // stages inputs without ConcurrentModificationError!
      final selfMap = mergeTarget.mergeFrom(mergeTarget.asUnmodifiable());
      expect(selfMap, hasLength(2));
      expect(mergeTarget.length, 2);

      // Dataset merge freshens shared BlankNodes across defaultGraph,
      // namedGraph triples, nested TripleTerms, and BlankNode graph names.
      final srcDs = Dataset([
        Quad(
          Triple(bGraph, exP1, exO1),
        ), // `bGraph` used as subject in defaultGraph
        Quad(
          Triple(bSubj, exP2, Triple(bGraph, exP1, bNested).toTerm()),
          bGraph,
        ),
      ]);
      final dstDs = Dataset();
      final dsMap = dstDs.mergeFromDataset(srcDs);
      expect(dsMap.keys.toSet(), {bGraph, bSubj, bNested});
      final freshGraphName = dsMap[bGraph]!;
      expect(dstDs.containsNamedGraph(freshGraphName), isTrue);
      expect(
        dstDs.defaultGraph.contains(Triple(freshGraphName, exP1, exO1)),
        isTrue,
      );

      // Self-merge on Dataset (`dstDs.mergeFromDataset(dstDs)`).
      final selfDsMap = dstDs.mergeFromDataset(dstDs);
      expect(selfDsMap, hasLength(3));
      expect(dstDs.length, 4);
    });

    test('retains Object identity on == and enforces deep Unmodifiable*View and ConcurrentModificationError contracts', () {
      final g1 = Graph([Triple(exS1, exP1, exO1)]);
      final g2 = Graph([Triple(exS1, exP1, exO1)]);
      expect(g1 == g2, isFalse);
      expect(g1.containsSameTriples(g2), isTrue);

      final graphSet = <Graph>{g1};
      g1.add(Triple(exS2, exP2, exO2));
      expect(graphSet.contains(g1), isTrue);
      expect(g1.containsSameTriples(g2), isFalse);

      final d1 = Dataset([Quad(Triple(exS1, exP1, exO1), exG1)]);
      final d2 = Dataset([Quad(Triple(exS1, exP1, exO1), exG1)]);
      expect(d1 == d2, isFalse);
      expect(d1.containsSameQuads(d2), isTrue);

      // Unmodifiable views.
      final roG = g1.asUnmodifiable();
      expect(roG.asUnmodifiable(), same(roG));
      expect(() => roG.add(Triple(exS1, exP2, exO1)), throwsUnsupportedError);
      expect(() => roG.addAll(const <Triple>[]), throwsUnsupportedError);
      expect(() => roG.mergeFrom(g2), throwsUnsupportedError);
      expect(
        () => roG.remove(Triple(exS1, exP1, exO1)),
        throwsUnsupportedError,
      );
      expect(() => roG.removeMatching(), throwsUnsupportedError);
      expect(roG.clear, throwsUnsupportedError);
      expect(
        () => g1.triples.add(Triple(exS1, exP2, exO1)),
        throwsUnsupportedError,
      );

      final roD = d1.asUnmodifiable();
      expect(roD.asUnmodifiable(), same(roD));
      expect(
        () => roD.addQuad(Quad(Triple(exS2, exP2, exO2))),
        throwsUnsupportedError,
      );
      expect(() => roD.addAllQuads(const <Quad>[]), throwsUnsupportedError);
      expect(() => roD.mergeFromDataset(d2), throwsUnsupportedError);
      expect(
        () => roD.removeQuad(Quad(Triple(exS1, exP1, exO1), exG1)),
        throwsUnsupportedError,
      );
      expect(() => roD.removeMatchingQuads(), throwsUnsupportedError);
      expect(() => roD.removeNamedGraph(exG1), throwsUnsupportedError);
      expect(roD.clear, throwsUnsupportedError);
      expect(
        () => roD.defaultGraph.add(Triple(exS1, exP1, exO1)),
        throwsUnsupportedError,
      );
      expect(
        () => roD.namedGraph(exG1).add(Triple(exS2, exP2, exO2)),
        throwsUnsupportedError,
      );
      expect(() => d1.namedGraphNames.add(exG2), throwsUnsupportedError);
      expect(
        () => d1.quads.add(Quad(Triple(exS2, exP2, exO2))),
        throwsUnsupportedError,
      );

      // ConcurrentModificationError on active iterators (including via
      // Unmodifiable*View when owner mutates backing store!).
      final matchIter = roG.match(subject: exS1).iterator;
      expect(matchIter.moveNext(), isTrue);
      g1.add(Triple(exS2, exP1, exO1)); // Different subject still invalidates!
      expect(() => matchIter.moveNext(), throwsConcurrentModificationError);

      final quadsIter = roD.quads.iterator;
      expect(quadsIter.moveNext(), isTrue);
      d1.addQuad(Quad(Triple(exS2, exP2, exO2)));
      expect(() => quadsIter.moveNext(), throwsConcurrentModificationError);

      final namesIter = d1.namedGraphNames.iterator;
      expect(namesIter.moveNext(), isTrue);
      d1.addQuad(Quad(Triple(exS2, exP2, exO2), exG2));
      expect(() => namesIter.moveNext(), throwsConcurrentModificationError);

      // `removeMatching` and `removeMatchingQuads` do NOT throw CME on self!
      expect(g1.removeMatching(subject: exS2), 2);
      expect(g1.removeMatching(), 1);
      expect(g1.isEmpty, isTrue);
      expect(d1.removeMatchingQuads(), 3);
      expect(d1.isEmpty, isTrue);
      d1.clear(); // No-op on already-empty Dataset.
      expect(d1.removeQuad(Quad(Triple(exS1, exP1, exO1), exG1)), isFalse);
    });

    test('covers UnmodifiableGraphView, UnmodifiableDatasetView, _DatasetNamedGraphView, and SetBase view delegates', () {
      const Object nonMatch = 'not a match';
      final bGraph = BlankNode('bg');
      final bSubj = BlankNode('bs');
      final baseG = Graph([
        Triple(exS1, exP1, exO1),
        Triple(
          bSubj,
          exP2,
          Literal.langString('مرحبا', 'ar', BaseDirection.rtl),
        ),
      ]);
      expect(baseG.containsSameTriples(baseG), isTrue);

      final roG = UnmodifiableGraphView(baseG);
      final roG2 = UnmodifiableGraphView(roG);
      expect(roG2.length, 2);
      expect(roG2.isEmpty, isFalse);
      expect(roG2.isNotEmpty, isTrue);
      expect(roG2.isGround, isFalse);
      expect(roG2.minimumProfile, RdfVersionProfile.rdf12Basic);
      expect(roG2.subjects.toSet(), {exS1, bSubj});
      expect(roG2.predicates.toSet(), {exP1, exP2});
      expect(roG2.objects, hasLength(2));
      expect(roG2.contains(Triple(exS1, exP1, exO1)), isTrue);
      expect(roG2.objectsOf(exS1, exP1).toList(), [exO1]);
      expect(roG2.containsSameTriples(baseG), isTrue);
      expect(roG2.toString(), 'Graph(length: 2)');

      final ds = Dataset([
        Quad(Triple(exS1, exP1, exO1)),
        Quad(Triple(exS1, exP2, exO2), exG1),
        Quad(Triple(bSubj, exP1, exO1), bGraph),
      ]);
      expect(ds.containsSameQuads(ds), isTrue);
      expect(ds.toString(), 'Dataset(quads: 3, namedGraphs: 2)');

      // `containsSameQuads` negative branches:
      final diffDefault = Dataset([
        Quad(Triple(exS2, exP1, exO1)),
        Quad(Triple(exS1, exP2, exO2), exG1),
        Quad(Triple(exS1, exP1, exO1), exG2),
      ]);
      final diffGroundDefault = Dataset([
        Quad(Triple(exS2, exP1, exO1)),
        Quad(Triple(exS1, exP2, exO2), exG1),
        Quad(Triple(bSubj, exP1, exO1), bGraph),
      ]);
      expect(ds.containsSameQuads(diffDefault), isFalse);
      expect(ds.containsSameQuads(diffGroundDefault), isFalse);

      final dsIriA = Dataset([Quad(Triple(exS1, exP1, exO1), exG1)]);
      final dsIriB = Dataset([Quad(Triple(exS1, exP1, exO1), exG2)]);
      final dsIriC = Dataset([Quad(Triple(exS2, exP1, exO1), exG1)]);
      expect(dsIriA.containsSameQuads(dsIriB), isFalse);
      expect(dsIriA.containsSameQuads(dsIriC), isFalse);

      // `mergeFromDataset` with BlankNode graph names:
      final mergedDs = Dataset();
      final dsMap = mergedDs.mergeFromDataset(ds);
      expect(dsMap.keys, containsAll([bGraph, bSubj]));
      expect(mergedDs.length, 3);

      // `UnmodifiableDatasetView` read delegates & double-wrap unwrapping:
      final roD = UnmodifiableDatasetView(ds);
      final roD2 = UnmodifiableDatasetView(roD);
      expect(roD2.length, 3);
      expect(roD2.isEmpty, isFalse);
      expect(roD2.isNotEmpty, isTrue);
      expect(roD2.isGround, isFalse);
      expect(roD2.minimumProfile, RdfVersionProfile.rdf11);
      expect(roD2.namedGraphNames, containsAll([exG1, bGraph]));
      expect(roD2.containsNamedGraph(exG1), isTrue);
      expect(roD2.containsQuad(Quad(Triple(exS1, exP1, exO1))), isTrue);
      expect(roD2.matchQuads(graph: GraphTarget.defaultGraph), hasLength(1));
      expect(roD2.containsSameQuads(ds), isTrue);
      expect(roD2.toString(), ds.toString());

      // `_DatasetNamedGraphView` in BOTH unmaterialized (`exG2`) and
      // materialized (`exG1`) states:
      final ngEmpty = ds.namedGraph(exG2);
      expect(ngEmpty.isNotEmpty, isFalse);
      expect(ngEmpty.isGround, isTrue);
      expect(ngEmpty.minimumProfile, RdfVersionProfile.rdf11);
      expect(ngEmpty.subjects, isEmpty);
      expect(ngEmpty.predicates, isEmpty);
      expect(ngEmpty.objects, isEmpty);
      expect(ngEmpty.match(), isEmpty);
      expect(ngEmpty.objectsOf(exS1, exP1), isEmpty);
      expect(ngEmpty.remove(Triple(exS1, exP1, exO1)), isFalse);
      expect(ngEmpty.removeMatching(), 0);
      ngEmpty.clear();
      expect(ngEmpty.containsSameTriples(ngEmpty), isTrue);
      expect(ngEmpty.containsSameTriples(Graph()), isTrue);
      expect(ngEmpty.mergeFrom(Graph()), isEmpty);
      expect(ngEmpty.toString(), 'Graph(length: 0)');
      expect(ngEmpty.triples.lookup(nonMatch), isNull);
      expect(ngEmpty.triples.lookup(Triple(exS1, exP1, exO1)), isNull);
      expect(ngEmpty.triples.toSet(), isEmpty);

      // Materialize `ngEmpty` via `addAll` & test materialized proxy methods:
      ngEmpty.addAll([Triple(bSubj, exP1, exO1)]);
      expect(ngEmpty.isNotEmpty, isTrue);
      expect(ngEmpty.isGround, isFalse);
      expect(ngEmpty.subjects.toList(), [bSubj]);
      expect(ngEmpty.predicates.toList(), [exP1]);
      expect(ngEmpty.objects.toList(), [exO1]);
      expect(ngEmpty.match(subject: bSubj), hasLength(1));
      expect(ngEmpty.objectsOf(bSubj, exP1).toList(), [exO1]);
      expect(
        ngEmpty.containsSameTriples(Graph([Triple(bSubj, exP1, exO1)])),
        isTrue,
      );

      // Self-aliased `mergeFrom` through `_DatasetNamedGraphView` &
      // `UnmodifiableGraphView` (`GraphViewUnwrapper` unwrapping):
      final selfMap = ngEmpty.mergeFrom(ngEmpty.asUnmodifiable());
      expect(selfMap, hasLength(1));
      expect(ngEmpty.length, 2);

      // `_DatasetNamedGraphTriplesSetView` methods:
      final ngTriples = ngEmpty.triples;
      expect(ngTriples.contains(nonMatch), isFalse);
      expect(ngTriples.contains(Triple(bSubj, exP1, exO1)), isTrue);
      expect(
        ngTriples.lookup(Triple(bSubj, exP1, exO1)),
        Triple(bSubj, exP1, exO1),
      );
      expect(ngTriples.toSet(), hasLength(2));
      expect(
        () => ngTriples.add(Triple(exS1, exP1, exO1)),
        throwsUnsupportedError,
      );
      expect(
        () => ngTriples.remove(Triple(bSubj, exP1, exO1)),
        throwsUnsupportedError,
      );
      expect(ngTriples.clear, throwsUnsupportedError);

      expect(ngEmpty.removeMatching(predicate: exP1), 2);
      expect(ds.containsNamedGraph(exG2), isFalse);

      // `_NamedGraphNamesSetView` & `_DatasetQuadsSetView` methods:
      final namesView = ds.namedGraphNames;
      expect(namesView.contains(nonMatch), isFalse);
      expect(namesView.contains(exG1), isTrue);
      expect(namesView.lookup(nonMatch), isNull);
      expect(namesView.lookup(exG2), isNull);
      expect(namesView.lookup(exG1), exG1);
      expect(namesView.toSet(), {exG1, bGraph});
      expect(() => namesView.remove(exG1), throwsUnsupportedError);
      expect(namesView.clear, throwsUnsupportedError);

      final quadsView = ds.quads;
      expect(quadsView.contains(nonMatch), isFalse);
      expect(quadsView.contains(Quad(Triple(exS1, exP1, exO1))), isTrue);
      expect(quadsView.lookup(nonMatch), isNull);
      expect(
        quadsView.lookup(Quad(Triple(exS1, exP1, exO1))),
        Quad(Triple(exS1, exP1, exO1)),
      );
      expect(quadsView.lookup(Quad(Triple(exS2, exP1, exO1))), isNull);
      expect(quadsView.lookup(Quad(Triple(exS1, exP1, exO1), exG2)), isNull);
      expect(
        quadsView.lookup(Quad(Triple(exS1, exP2, exO2), exG1)),
        Quad(Triple(exS1, exP2, exO2), exG1),
      );
      expect(quadsView.lookup(Quad(Triple(exS2, exP2, exO2), exG1)), isNull);
      expect(quadsView.toSet(), hasLength(3));
      expect(
        () => quadsView.remove(Quad(Triple(exS1, exP1, exO1))),
        throwsUnsupportedError,
      );
      expect(quadsView.clear, throwsUnsupportedError);
    });
  });
}
