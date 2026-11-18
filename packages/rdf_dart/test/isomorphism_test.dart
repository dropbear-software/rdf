import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/src/isomorphism/signature.dart'
    show IsomorphismSource, hashGroundTerm30, partitionAndCheckGroundQuads;
import 'package:rdf_dart/src/isomorphism/solver.dart'
    show verifyIsomorphismWitness;
import 'package:test/test.dart';

/// Builds a directed graph over `n` blank nodes from undirected edges `edges`
/// (emitting both `(u, p, v)` and `(v, p, u)` for each undirected edge).
List<Triple> _buildUndirectedRegularTriples(
  int n,
  List<(int, int)> edges,
  IriTerm predicate,
) {
  final nodes = List<BlankNode>.generate(n, (i) => BlankNode('n$i'));
  final triples = <Triple>[];
  for (final (u, v) in edges) {
    triples
      ..add(Triple(nodes[u], predicate, nodes[v]))
      ..add(Triple(nodes[v], predicate, nodes[u]));
  }
  return triples;
}

/// Complete bipartite graph `K_{3,3}` (6 vertices, cubic 3-regular, triangle-free).
List<(int, int)> _k33Edges() => const <(int, int)>[
  (0, 3),
  (0, 4),
  (0, 5),
  (1, 3),
  (1, 4),
  (1, 5),
  (2, 3),
  (2, 4),
  (2, 5),
];

/// Triangular prism `Prism_3 = K_3 □ K_2` (6 vertices, cubic 3-regular, has 2 triangles).
List<(int, int)> _prism3Edges() => const <(int, int)>[
  (0, 1),
  (1, 2),
  (2, 0),
  (3, 4),
  (4, 5),
  (5, 3),
  (0, 3),
  (1, 4),
  (2, 5),
];

/// Builds the complement of a 16-cycle (`\overline{C_16}`): 16 blank nodes,
/// connected, 13-regular (208 directed triples).
Graph _buildComplementC16(IriTerm predicate) {
  final nodes = List<BlankNode>.generate(16, (i) => BlankNode('a$i'));
  final g = Graph();
  for (var i = 0; i < 16; i++) {
    for (var j = 0; j < 16; j++) {
      if (i == j || j == (i + 1) % 16 || j == (i + 15) % 16) {
        continue;
      }
      g.add(Triple(nodes[i], predicate, nodes[j]));
    }
  }
  return g;
}

/// Builds the complement of two disjoint 8-cycles (`\overline{C_8 ⊔ C_8}`):
/// 16 blank nodes, connected, 13-regular (208 directed triples), 1-WL-equivalent
/// to `_buildComplementC16` yet non-isomorphic.
Graph _buildComplementTwoC8(IriTerm predicate) {
  final nodes = List<BlankNode>.generate(16, (i) => BlankNode('b$i'));
  final g = Graph();
  for (var i = 0; i < 16; i++) {
    final base = i < 8 ? 0 : 8;
    final off = i - base;
    final nextInCycle = base + ((off + 1) % 8);
    final prevInCycle = base + ((off + 7) % 8);
    for (var j = 0; j < 16; j++) {
      if (i == j || j == nextInCycle || j == prevInCycle) {
        continue;
      }
      g.add(Triple(nodes[i], predicate, nodes[j]));
    }
  }
  return g;
}

void main() {
  final exP = IriTerm.parse('http://example.org/p');
  final exQ = IriTerm.parse('http://example.org/q');
  final exS = IriTerm.parse('http://example.org/s');
  final exO = IriTerm.parse('http://example.org/o');
  final exG = IriTerm.parse('http://example.org/G');

  group('Stage 1 Fast Paths & Ground / Count Pre-Checks', () {
    test('handles identical references, ground graphs, and asymmetric ground counts', () {
      expect(
        () => areGraphsIsomorphic(Graph(), Graph(), maxBacktrackSteps: -1),
        throwsRangeError,
      );
      expect(
        () =>
            findDatasetIsomorphism(Dataset(), Dataset(), maxBacktrackSteps: -5),
        throwsRangeError,
      );

      final b = BlankNode('self');
      final gSelf = Graph([Triple(b, exP, exO)]);
      expect(findGraphIsomorphism(gSelf, gSelf), {b: b});

      final dSelf = Dataset([Quad(Triple(b, exP, exO), b)]);
      expect(findDatasetIsomorphism(dSelf, dSelf), {b: b});
      expect(findDatasetIsomorphism(Dataset(), Dataset()), isEmpty);

      final ground1 = Graph([Triple(exS, exP, exO)]);
      final ground2 = Graph([Triple(exS, exP, exO)]);
      final groundDiff = Graph([Triple(exS, exQ, exO)]);
      expect(findGraphIsomorphism(ground1, ground2), isEmpty);
      expect(areGraphsIsomorphic(ground1, groundDiff), isFalse);

      // Asymmetric ground vs non-ground counts with equal total length (2 == 2):
      // `a` has 0 ground + 2 non-ground (1 bnode), `b` has 1 ground + 1 non-ground (1 bnode).
      final bA = BlankNode('a');
      final bB = BlankNode('b');
      final asymA = Graph([Triple(bA, exP, exO), Triple(bA, exQ, exO)]);
      final asymB = Graph([Triple(exS, exP, exO), Triple(bB, exQ, exO)]);
      expect(asymA.length, asymB.length);
      expect(areGraphsIsomorphic(asymA, asymB), isFalse);
      expect(areGraphsIsomorphic(asymB, asymA), isFalse);
    });
  });

  group('Cyclic, Automorphic & Disconnected 1-WL-Equivalent Components', () {
    test('solves cyclic triangles, K_{3,3} automorphisms, and case-varied literals', () {
      // Directed 3-cycle in opposite insertion orders with case-varied @FR/@fr literals.
      final a0 = BlankNode('a0');
      final a1 = BlankNode('a1');
      final a2 = BlankNode('a2');
      final g1 = Graph([
        Triple(a0, exP, a1),
        Triple(a1, exP, a2),
        Triple(a2, exP, a0),
        Triple(a0, exQ, Literal.langString('chat', 'FR')),
      ]);

      final b0 = BlankNode('b0');
      final b1 = BlankNode('b1');
      final b2 = BlankNode('b2');
      final g2 = Graph([
        Triple(b2, exP, b0),
        Triple(b1, exP, b2),
        Triple(b0, exP, b1),
        Triple(b1, exQ, Literal.langString('chat', 'fr')),
      ]);

      final witness = findGraphIsomorphism(g1, g2);
      expect(witness, isNotNull);
      expect(witness![a0], same(b1));
      expect(witness[a1], same(b2));
      expect(witness[a2], same(b0));
      expect(() => witness[a0] = b0, throwsUnsupportedError);

      // Single K_{3,3} vs Prism_3 (both 6-vertex cubic 3-regular, same 1-WL
      // histogram) -> NOT isomorphic!
      final k33 = Graph(_buildUndirectedRegularTriples(6, _k33Edges(), exP));
      final prism = Graph(
        _buildUndirectedRegularTriples(6, _prism3Edges(), exP),
      );
      expect(areGraphsIsomorphic(k33, prism), isFalse);

      // Disconnected equisignature 1-WL-equivalent components in opposite order:
      // `G_a = K_{3,3} ⊔ Prism_3` vs `G_b = Prism_3 ⊔ K_{3,3}` MUST be isomorphic!
      final ga = Graph()
        ..addAll(_buildUndirectedRegularTriples(6, _k33Edges(), exP))
        ..addAll(_buildUndirectedRegularTriples(6, _prism3Edges(), exP));
      final gb = Graph()
        ..addAll(_buildUndirectedRegularTriples(6, _prism3Edges(), exP))
        ..addAll(_buildUndirectedRegularTriples(6, _k33Edges(), exP));

      final compWitness = findGraphIsomorphism(ga, gb);
      expect(compWitness, isNotNull);
      expect(compWitness, hasLength(12));

      // Whereas `K_{3,3} ⊔ K_{3,3}` vs `K_{3,3} ⊔ Prism_3` MUST be false!
      final gc = Graph()
        ..addAll(_buildUndirectedRegularTriples(6, _k33Edges(), exP))
        ..addAll(_buildUndirectedRegularTriples(6, _k33Edges(), exP));
      expect(areGraphsIsomorphic(gc, ga), isFalse);
    });
  });

  group('W3C RDF 1.2 TripleTerm & Dataset Blank-Node Vectors', () {
    test(
      'verifies W3C test002sbr/sor, test004sr/fr, and trig12-eval-bnode-1/2',
      () {
        final a1 = IriTerm.parse('http://example.com/ns#a1');
        final p1 = IriTerm.parse('http://example.com/ns#p1');
        final bPred = IriTerm.parse('http://example.com/ns#b');
        final cObj = IriTerm.parse('http://example.com/ns#c');
        final labelPred = IriTerm.parse('http://example.com/ns#label');

        // W3C `test002sbr.ttl`: `:a1 :p1 <<( _:x :b _:x )>> .`
        // vs relabeled `:a1 :p1 <<( _:u :b _:u )>> .` -> isomorphic!
        final x1 = BlankNode('x');
        final u1 = BlankNode('u');
        final sbr1 = Graph([Triple(a1, p1, TripleTerm.from(x1, bPred, x1))]);
        final sbr2 = Graph([Triple(a1, p1, TripleTerm.from(u1, bPred, u1))]);
        expect(findGraphIsomorphism(sbr1, sbr2), {x1: u1});

        // vs W3C `test002sor.ttl`: `:a1 :p1 <<( _:x :b _:y )>> .` -> non-isomorphic!
        final x2 = BlankNode('x');
        final y2 = BlankNode('y');
        final sor = Graph([Triple(a1, p1, TripleTerm.from(x2, bPred, y2))]);
        expect(areGraphsIsomorphic(sbr1, sor), isFalse);

        // Even with equal blank-node counts (`2` each):
        // `{ <<(_:x :b _:x)>>, <<(_:y :b _:y)>> }` vs `{ <<(_:x :b _:y)>>, <<(_:y :b _:x)>> }`!
        final d1 = BlankNode('d1');
        final d2 = BlankNode('d2');
        final diagPair = Graph([
          Triple(a1, p1, TripleTerm.from(d1, bPred, d1)),
          Triple(a1, p1, TripleTerm.from(d2, bPred, d2)),
        ]);

        final cross1 = BlankNode('c1');
        final cross2 = BlankNode('c2');
        final crossPair = Graph([
          Triple(a1, p1, TripleTerm.from(cross1, bPred, cross2)),
          Triple(a1, p1, TripleTerm.from(cross2, bPred, cross1)),
        ]);
        expect(areGraphsIsomorphic(diagPair, crossPair), isFalse);

        // W3C `test004sr.ttl` vs relabeled `test004sr` (isomorphic) and `test004fr.ttl` (non-isomorphic).
        final srX = BlankNode('x');
        final srGraph1 = Graph([
          Triple(a1, p1, TripleTerm.from(srX, bPred, cObj)),
          Triple(srX, labelPred, Literal.string('A')),
        ]);
        final srU = BlankNode('u');
        final srGraph2 = Graph([
          Triple(srU, labelPred, Literal.string('A')),
          Triple(a1, p1, TripleTerm.from(srU, bPred, cObj)),
        ]);
        final frX = BlankNode('x');
        final frGraph = Graph([
          Triple(a1, p1, TripleTerm.from(frX, bPred, cObj)),
          Triple(frX, labelPred, Literal.string('C')),
        ]);
        expect(findGraphIsomorphism(srGraph1, srGraph2), {srX: srU});
        expect(areGraphsIsomorphic(srGraph1, frGraph), isFalse);

        // W3C TriG 1.2 `trig12-eval-bnode-1.nq` & `trig12-eval-bnode-2.nq`!
        Dataset makeTrig12Bnode1() {
          final b9 = BlankNode('b9');
          final anon = BlankNode('anon');
          final p = IriTerm.parse('http://example/p');
          final o = IriTerm.parse('http://example/o');
          final q = IriTerm.parse('http://example/q');
          final z = IriTerm.parse('http://example/z');
          final g = IriTerm.parse('http://example/G');
          return Dataset([
            Quad.fromTerms(b9, p, o, g),
            Quad.fromTerms(anon, q, z, g),
            Quad.fromTerms(anon, Rdf.reifies, TripleTerm.from(b9, p, o), g),
          ]);
        }

        Dataset makeTrig12Bnode2() {
          final label1 = BlankNode('label1');
          final a0 = BlankNode('a0');
          final a1Bn = BlankNode('a1');
          final p1Iri = IriTerm.parse('http://example/p1');
          final p2Iri = IriTerm.parse('http://example/p2');
          final qIri = IriTerm.parse('http://example/q');
          final oIri = IriTerm.parse('http://example/o');
          final gIri = IriTerm.parse('http://example/G');
          return Dataset([
            Quad.fromTerms(label1, p1Iri, label1, gIri),
            Quad.fromTerms(
              a0,
              Rdf.reifies,
              TripleTerm.from(label1, p1Iri, label1),
              gIri,
            ),
            Quad.fromTerms(a0, qIri, a1Bn, gIri),
            Quad.fromTerms(
              a1Bn,
              Rdf.reifies,
              TripleTerm.from(label1, p2Iri, oIri),
              gIri,
            ),
          ]);
        }

        expect(
          areDatasetsIsomorphic(makeTrig12Bnode1(), makeTrig12Bnode1()),
          isTrue,
        );
        expect(
          areDatasetsIsomorphic(makeTrig12Bnode2(), makeTrig12Bnode2()),
          isTrue,
        );
        expect(
          areDatasetsIsomorphic(makeTrig12Bnode1(), makeTrig12Bnode2()),
          isFalse,
        );
      },
    );

    test('verifies W3C alternating_bnode_graphs, labeled_blank_node_graph, and cross-graph BlankNode co-reference', () {
      // W3C `labeled_blank_node_graph.nq`:
      // `<http://a.example/s> <http://a.example/p> <http://a.example/o> _:b1 .`
      Dataset makeLabeled(String hint) {
        final b1 = BlankNode(hint);
        return Dataset([
          Quad.fromTerms(
            IriTerm.parse('http://a.example/s'),
            IriTerm.parse('http://a.example/p'),
            IriTerm.parse('http://a.example/o'),
            b1,
          ),
        ]);
      }

      final lb1 = makeLabeled('b1');
      final lb2 = makeLabeled('other');
      expect(areDatasetsIsomorphic(lb1, lb2), isTrue);

      // Two distinct BlankNode-named graphs vs one BlankNode-named graph:
      final lbWrong = Dataset([
        Quad.fromTerms(
          IriTerm.parse('http://a.example/s'),
          IriTerm.parse('http://a.example/p'),
          IriTerm.parse('http://a.example/o'),
          IriTerm.parse('http://a.example/g'),
        ),
      ]);
      expect(areDatasetsIsomorphic(lb1, lbWrong), isFalse);

      // W3C `alternating_bnode_graphs.nq`: both quads in `_:G` share the SAME
      // blank-node graph name (not two distinct blank-node graph names!).
      final aIri = IriTerm.parse('http://example/a');
      final bIri = IriTerm.parse('http://example/b');
      final cIri = IriTerm.parse('http://example/c');
      final dIri = IriTerm.parse('http://example/d');
      final eIri = IriTerm.parse('http://example/e');
      final fIri = IriTerm.parse('http://example/f');

      final sharedG1 = BlankNode('G');
      final alt1 = Dataset([
        Quad.fromTerms(aIri, bIri, cIri),
        Quad.fromTerms(aIri, bIri, dIri, sharedG1),
        Quad.fromTerms(aIri, bIri, eIri),
        Quad.fromTerms(aIri, bIri, fIri, sharedG1),
      ]);

      final sharedG2 = BlankNode('H');
      final alt2 = Dataset([
        Quad.fromTerms(aIri, bIri, fIri, sharedG2),
        Quad.fromTerms(aIri, bIri, eIri),
        Quad.fromTerms(aIri, bIri, dIri, sharedG2),
        Quad.fromTerms(aIri, bIri, cIri),
      ]);

      final splitG1 = BlankNode('G1');
      final splitG2 = BlankNode('G2');
      final altSplit = Dataset([
        Quad.fromTerms(aIri, bIri, cIri),
        Quad.fromTerms(aIri, bIri, dIri, splitG1),
        Quad.fromTerms(aIri, bIri, eIri),
        Quad.fromTerms(aIri, bIri, fIri, splitG2),
      ]);

      expect(findDatasetIsomorphism(alt1, alt2), {sharedG1: sharedG2});
      expect(areDatasetsIsomorphic(alt1, altSplit), isFalse);

      // Synthetic cross-graph co-reference: BlankNode graph name `gBn` is
      // also described inside `defaultGraph` and another named graph `exG`!
      Dataset makeCrossGraph({required bool matchSameGraphNode}) {
        final gBn = BlankNode('graphMeta');
        final otherBn = BlankNode('other');
        return Dataset([
          Quad.fromTerms(gBn, Rdf.type, Rdfs.resource),
          Quad.fromTerms(matchSameGraphNode ? gBn : otherBn, exP, exO, exG),
          Quad.fromTerms(exS, exQ, exO, gBn),
        ]);
      }

      expect(
        areDatasetsIsomorphic(
          makeCrossGraph(matchSameGraphNode: true),
          makeCrossGraph(matchSameGraphNode: true),
        ),
        isTrue,
      );
      expect(
        areDatasetsIsomorphic(
          makeCrossGraph(matchSameGraphNode: true),
          makeCrossGraph(matchSameGraphNode: false),
        ),
        isFalse,
      );
    });

    test('handles synthetic depth-5,000 nested TripleTerm blank-node chains without stack overflow', () {
      Graph makeDeepChain(BlankNode leaf) {
        RdfTerm cur = leaf;
        for (var i = 0; i < 5000; i++) {
          cur = TripleTerm.from(exS, exP, cur);
        }
        return Graph([Triple(exS, Rdf.reifies, cur), Triple(leaf, exQ, exO)]);
      }

      final leaf1 = BlankNode('l1');
      final leaf2 = BlankNode('l2');
      final deep1 = makeDeepChain(leaf1);
      final deep2 = makeDeepChain(leaf2);

      expect(findGraphIsomorphism(deep1, deep2), {leaf1: leaf2});
    });
  });

  group('Adversarial Backtracking Bound (IsomorphismComplexityException)', () {
    test('throws IsomorphismComplexityException when maxBacktrackSteps: 50 is exceeded on 13-regular 16-bnode pair', () {
      final compC16 = _buildComplementC16(exP);
      final compTwoC8 = _buildComplementTwoC8(exP);

      expect(
        () => areGraphsIsomorphic(compC16, compTwoC8, maxBacktrackSteps: 50),
        throwsA(
          isA<IsomorphismComplexityException>()
              .having((e) => e.maxBacktrackSteps, 'maxBacktrackSteps', 50)
              .having(
                (e) => e.toString(),
                'toString',
                contains('maxBacktrackSteps (50)'),
              ),
        ),
      );
    });
  });

  group('Stage 1–4 Partition, Ground TripleTerm & Multi-Bucket Edge Cases', () {
    test('covers identical Dataset fast paths, ground TripleTerm hashing, IRI-named-graph pre-checks, and multi-bucket component matching', () {
      expect(() => hashGroundTerm30(BlankNode()), throwsArgumentError);

      // Identical ground Dataset fast path (`bnodes.isEmpty`):
      final groundDs = Dataset([Quad.fromTerms(exS, exP, exO, exG)]);
      expect(findDatasetIsomorphism(groundDs, groundDs), isEmpty);

      // Identical mixed Dataset fast path collecting bnodes from graphName,
      // subject, direct object, and nested non-ground TripleTerm object:
      final bnG = BlankNode('g');
      final bnS = BlankNode('s');
      final bnO = BlankNode('o');
      final bnNested = BlankNode('nested');
      final mixedSelf = Dataset([
        Quad.fromTerms(exS, exP, exO),
        Quad.fromTerms(bnS, exP, bnO, bnG),
        Quad.fromTerms(exS, Rdf.reifies, TripleTerm.from(bnNested, exQ, exO)),
      ]);
      expect(findDatasetIsomorphism(mixedSelf, mixedSelf), {
        bnG: bnG,
        bnS: bnS,
        bnO: bnO,
        bnNested: bnNested,
      });

      // Non-ground triple whose object is a ground TripleTerm containing a
      // directional language literal (`hashGroundTerm30` unwrapping):
      final groundTt = TripleTerm.from(
        exS,
        exP,
        Literal.langString('hello', 'en', BaseDirection.ltr),
      );
      final gTt1 = Graph([Triple(BlankNode('x'), Rdf.reifies, groundTt)]);
      final gTt2 = Graph([Triple(BlankNode('y'), Rdf.reifies, groundTt)]);
      expect(areGraphsIsomorphic(gTt1, gTt2), isTrue);

      // Stage 1 IRI-named-graph pre-check rejections:
      final exG2 = IriTerm.parse('http://example.org/g2');
      final iriMismatchA = Dataset([
        Quad.fromTerms(BlankNode(), exP, exO, exG),
      ]);
      final iriMismatchB = Dataset([
        Quad.fromTerms(BlankNode(), exP, exO, exG2),
      ]);
      expect(areDatasetsIsomorphic(iriMismatchA, iriMismatchB), isFalse);

      // Same IRI graph name `<exG>` and `<exG2>` across A and B, same total
      // length/groundness/profile, different per-graph lengths:
      final perGraphA = Dataset([
        Quad.fromTerms(BlankNode(), exP, exO, exG),
        Quad.fromTerms(BlankNode(), exQ, exO, exG),
        Quad.fromTerms(exS, exP, exO, exG2),
      ]);
      final perGraphB = Dataset([
        Quad.fromTerms(BlankNode(), exP, exO, exG),
        Quad.fromTerms(BlankNode(), exQ, exO, exG2),
        Quad.fromTerms(exS, exP, exO, exG2),
      ]);
      expect(areDatasetsIsomorphic(perGraphA, perGraphB), isFalse);

      // `blankNamedGraphsA != blankNamedGraphsB` when A has only BlankNode
      // graph names (`{_:g1, _:g2}`) and B has `{<exG>, _:g3}`:
      final twoBlankGraphs = Dataset([
        Quad.fromTerms(exS, exP, exO, BlankNode('g1')),
        Quad.fromTerms(exS, exQ, exO, BlankNode('g2')),
      ]);
      final oneIriOneBlank = Dataset([
        Quad.fromTerms(exS, exP, exO, exG),
        Quad.fromTerms(exS, exQ, exO, BlankNode('g3')),
      ]);
      expect(areDatasetsIsomorphic(twoBlankGraphs, oneIriOneBlank), isFalse);

      // Stage 3 identical global 1-WL color histogram (8 2-regular vertices,
      // 2 components) with different component bucket descriptors:
      // `C_4 + C_4` vs `C_3 + C_5`!
      Graph makeDirectedCycle(int len, String tag) {
        final v = List<BlankNode>.generate(len, (i) => BlankNode('$tag$i'));
        return Graph([
          for (var i = 0; i < len; i++) Triple(v[i], exP, v[(i + 1) % len]),
        ]);
      }

      final c4PlusC4 = Graph()
        ..mergeFrom(makeDirectedCycle(4, 'a'))
        ..mergeFrom(makeDirectedCycle(4, 'b'));
      final c3PlusC5 = Graph()
        ..mergeFrom(makeDirectedCycle(3, 'c'))
        ..mergeFrom(makeDirectedCycle(5, 'd'));
      expect(areGraphsIsomorphic(c4PlusC4, c3PlusC5), isFalse);

      // Multi-bucket isomorphic graphs (`C_2 + C_3 + C_3`, exercising
      // `sortedDescriptors.sort` and `rem > 1` bucket counts):
      final multiA = Graph()
        ..mergeFrom(makeDirectedCycle(3, 'x'))
        ..mergeFrom(makeDirectedCycle(2, 'y'))
        ..mergeFrom(makeDirectedCycle(3, 'z'));
      final multiB = Graph()
        ..mergeFrom(makeDirectedCycle(2, 'u'))
        ..mergeFrom(makeDirectedCycle(3, 'v'))
        ..mergeFrom(makeDirectedCycle(3, 'w'));
      expect(areGraphsIsomorphic(multiA, multiB), isTrue);

      // Single component mixing a singleton color class (`root`), a size-2
      // ambiguous color class (`mid0`, `mid1`), a size-4 ambiguous color class
      // (`leaf0..3`), and 3-bnode TripleTerm hyperedges exercising
      // `_checkNeighborhoodColorCompatibility`:
      Graph makeLayeredHypergraph({required bool crossWire}) {
        final root = BlankNode('root');
        final mid = [BlankNode('m0'), BlankNode('m1')];
        final leaf = List<BlankNode>.generate(4, (i) => BlankNode('l$i'));
        final g = Graph([
          Triple(root, Rdf.type, Rdfs.resource),
          Triple(root, exP, mid[0]),
          Triple(root, exP, mid[1]),
        ]);
        if (!crossWire) {
          g.addAll([
            Triple(mid[0], exQ, TripleTerm.from(leaf[0], exP, leaf[1])),
            Triple(mid[0], exQ, TripleTerm.from(leaf[1], exP, leaf[0])),
            Triple(mid[1], exQ, TripleTerm.from(leaf[2], exP, leaf[3])),
            Triple(mid[1], exQ, TripleTerm.from(leaf[3], exP, leaf[2])),
            Triple(leaf[0], exP, leaf[1]),
            Triple(leaf[1], exP, leaf[0]),
            Triple(leaf[2], exP, leaf[3]),
            Triple(leaf[3], exP, leaf[2]),
          ]);
        } else {
          g.addAll([
            Triple(mid[0], exQ, TripleTerm.from(leaf[0], exP, leaf[1])),
            Triple(mid[0], exQ, TripleTerm.from(leaf[1], exP, leaf[0])),
            Triple(mid[1], exQ, TripleTerm.from(leaf[2], exP, leaf[3])),
            Triple(mid[1], exQ, TripleTerm.from(leaf[3], exP, leaf[2])),
            Triple(leaf[0], exP, leaf[2]),
            Triple(leaf[2], exP, leaf[1]),
            Triple(leaf[1], exP, leaf[3]),
            Triple(leaf[3], exP, leaf[0]),
          ]);
        }
        return g;
      }

      expect(
        areGraphsIsomorphic(
          makeLayeredHypergraph(crossWire: false),
          makeLayeredHypergraph(crossWire: false),
        ),
        isTrue,
      );
      expect(
        areGraphsIsomorphic(
          makeLayeredHypergraph(crossWire: false),
          makeLayeredHypergraph(crossWire: true),
        ),
        isFalse,
      );

      // Stage 5 `verifyIsomorphismWitness` defensive checks (cardinality,
      // injectivity, and image membership):
      final wA1 = BlankNode('wa1');
      final wA2 = BlankNode('wa2');
      final wB1 = BlankNode('wb1');
      final wB2 = BlankNode('wb2');
      final wQuadsA = [
        Quad.fromTerms(wA1, exP, exO),
        Quad.fromTerms(wA2, exQ, exO),
      ];
      final wDsB = Dataset([
        Quad.fromTerms(wB1, exP, exO),
        Quad.fromTerms(wB2, exQ, exO),
      ]);
      final srcB = partitionAndCheckGroundQuads(
        _TestDatasetSource(wDsB),
        _TestDatasetSource(wDsB),
      );
      expect(srcB, isNotNull);
      final targetB = _TestDatasetSource(wDsB);
      expect(
        verifyIsomorphismWitness(wQuadsA, targetB, 2, {wA1: wB1}),
        isFalse,
      );
      expect(
        verifyIsomorphismWitness(wQuadsA, targetB, 2, {wA1: wB1, wA2: wB1}),
        isFalse,
      );
      expect(
        verifyIsomorphismWitness(wQuadsA, targetB, 2, {wA1: wB2, wA2: wB1}),
        isFalse,
      );
      expect(
        verifyIsomorphismWitness(wQuadsA, targetB, 2, {wA1: wB1, wA2: wB2}),
        isTrue,
      );
    });
  });
}

final class _TestDatasetSource implements IsomorphismSource {
  final Dataset _ds;
  const _TestDatasetSource(this._ds);

  @override
  int get length => _ds.length;
  @override
  int get defaultGraphLength => _ds.defaultGraph.length;
  @override
  Set<RdfGraphName> get namedGraphNames => _ds.namedGraphNames;
  @override
  bool get isGround => _ds.isGround;
  @override
  RdfVersionProfile get minimumProfile => _ds.minimumProfile;
  @override
  Iterable<Quad> get quads => _ds.quads;
  @override
  bool containsQuad(Quad quad) => _ds.containsQuad(quad);
  @override
  Graph? lookupActiveNamedGraph(RdfGraphName name) =>
      _ds.containsNamedGraph(name) ? _ds.namedGraph(name) : null;
}
