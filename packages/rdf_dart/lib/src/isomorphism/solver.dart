import 'dart:collection';
import 'dart:typed_data';

import '../dataset.dart';
import '../graph.dart';
import '../model.dart';
import 'signature.dart';

/// Thrown when blank-node isomorphism backtracking exceeds [maxBacktrackSteps]
/// on highly symmetric blank-node topologies (W3C RDF 1.2 Concepts Appendix E).
final class IsomorphismComplexityException implements Exception {
  /// Configured candidate-rejection step bound that was exceeded.
  final int maxBacktrackSteps;

  /// Creates an [IsomorphismComplexityException] for [maxBacktrackSteps].
  const IsomorphismComplexityException(this.maxBacktrackSteps);

  @override
  String toString() =>
      'IsomorphismComplexityException: Blank-node isomorphism search exceeded '
      'maxBacktrackSteps ($maxBacktrackSteps).';
}

/// Returns `true` iff [a] and [b] are blank-node-isomorphic RDF 1.2 graphs
/// (Concepts §3.7).
///
/// Throws [RangeError] if [maxBacktrackSteps] is negative.
/// Throws [IsomorphismComplexityException] if candidate rejections exceed
/// [maxBacktrackSteps].
bool areGraphsIsomorphic(Graph a, Graph b, {int maxBacktrackSteps = 100000}) =>
    findGraphIsomorphism(a, b, maxBacktrackSteps: maxBacktrackSteps) != null;

/// Returns an unmodifiable bijection mapping every [BlankNode] in [a] to its
/// corresponding [BlankNode] in [b], or `null` if [a] and [b] are not
/// isomorphic (Concepts §3.7).
///
/// Throws [RangeError] if [maxBacktrackSteps] is negative.
/// Throws [IsomorphismComplexityException] if candidate rejections exceed
/// [maxBacktrackSteps].
Map<BlankNode, BlankNode>? findGraphIsomorphism(
  Graph a,
  Graph b, {
  int maxBacktrackSteps = 100000,
}) {
  RangeError.checkNotNegative(maxBacktrackSteps, 'maxBacktrackSteps');
  if (identical(a, b)) {
    final adapter = _SingleGraphDatasetAdapter(a);
    return _findIsomorphism(adapter, adapter, maxBacktrackSteps);
  }
  return _findIsomorphism(
    _SingleGraphDatasetAdapter(a),
    _SingleGraphDatasetAdapter(b),
    maxBacktrackSteps,
  );
}

/// Returns `true` iff [a] and [b] are blank-node-isomorphic RDF 1.2 datasets
/// (Concepts §4.1).
///
/// Throws [RangeError] if [maxBacktrackSteps] is negative.
/// Throws [IsomorphismComplexityException] if candidate rejections exceed
/// [maxBacktrackSteps].
bool areDatasetsIsomorphic(
  Dataset a,
  Dataset b, {
  int maxBacktrackSteps = 100000,
}) =>
    findDatasetIsomorphism(a, b, maxBacktrackSteps: maxBacktrackSteps) != null;

/// Returns an unmodifiable bijection mapping every [BlankNode] in [a] (across
/// `defaultGraph`, named-graph triples, nested [TripleTerm]s, and [BlankNode]
/// graph names) to its corresponding [BlankNode] in [b], or `null` if [a] and
/// [b] are not isomorphic (Concepts §4.1).
///
/// Throws [RangeError] if [maxBacktrackSteps] is negative.
/// Throws [IsomorphismComplexityException] if candidate rejections exceed
/// [maxBacktrackSteps].
Map<BlankNode, BlankNode>? findDatasetIsomorphism(
  Dataset a,
  Dataset b, {
  int maxBacktrackSteps = 100000,
}) {
  RangeError.checkNotNegative(maxBacktrackSteps, 'maxBacktrackSteps');
  if (identical(a, b)) {
    final adapter = _DatasetIsomorphismSource(a);
    return _findIsomorphism(adapter, adapter, maxBacktrackSteps);
  }
  return _findIsomorphism(
    _DatasetIsomorphismSource(a),
    _DatasetIsomorphismSource(b),
    maxBacktrackSteps,
  );
}

Map<BlankNode, BlankNode>? _findIsomorphism(
  IsomorphismSource a,
  IsomorphismSource b,
  int maxBacktrackSteps,
) {
  if (identical(a, b)) {
    final bnodes = collectAllDatasetBlankNodes(a);
    if (bnodes.isEmpty) {
      return const <BlankNode, BlankNode>{};
    }
    return Map<BlankNode, BlankNode>.unmodifiable({
      for (var i = 0; i < bnodes.length; i++) bnodes[i]: bnodes[i],
    });
  }

  // Stage 1: Fast-path & ground-statement partition check (`O(N)`).
  final groundCheck = partitionAndCheckGroundQuads(a, b);
  if (groundCheck == null) {
    return null;
  }
  final nonGroundA = groundCheck.$1;
  final nonGroundB = groundCheck.$2;
  if (nonGroundA.isEmpty) {
    return const <BlankNode, BlankNode>{};
  }

  // Stage 2: Iterative blank-node extraction & co-occurrence decomposition.
  final partA = buildComponents(nonGroundA);
  final partB = buildComponents(nonGroundB);

  // Stage 3: Joint 1-WL color refinement & component bucket histogram check.
  if (!refineColorsAndCheckHistograms(partA, partB)) {
    return null;
  }

  // Group components into descriptor buckets.
  final bucketsA = <String, List<BlankNodeComponent>>{};
  final bucketsB = <String, List<BlankNodeComponent>>{};
  for (var i = 0; i < partA.components.length; i++) {
    final comp = partA.components[i];
    (bucketsA[comp.bucketDescriptor] ??= <BlankNodeComponent>[]).add(comp);
  }
  for (var i = 0; i < partB.components.length; i++) {
    final comp = partB.components[i];
    (bucketsB[comp.bucketDescriptor] ??= <BlankNodeComponent>[]).add(comp);
  }

  // Process smaller components first so cheap structural mismatches fail fast.
  final sortedDescriptors = bucketsA.keys.toList(growable: false)
    ..sort(
      (d1, d2) => bucketsA[d1]![0].vertexCount - bucketsA[d2]![0].vertexCount,
    );

  // Stage 4: Component bucket pairing & bounded backtracking.
  final budget = _StepBudget(maxBacktrackSteps);
  final fullMapping = <BlankNode, BlankNode>{};

  for (var bi = 0; bi < sortedDescriptors.length; bi++) {
    final desc = sortedDescriptors[bi];
    final listA = bucketsA[desc]!;
    final listB = bucketsB[desc]!;
    final usedB = Uint8List(listB.length);

    for (var i = 0; i < listA.length; i++) {
      final compA = listA[i];
      Map<BlankNode, BlankNode>? matchedBijection;
      for (var j = 0; j < listB.length; j++) {
        if (usedB[j] != 0) {
          continue;
        }
        final attempt = _solveComponent(compA, listB[j], b, budget);
        if (attempt != null) {
          usedB[j] = 1;
          matchedBijection = attempt;
          break;
        }
      }
      if (matchedBijection == null) {
        return null;
      }
      fullMapping.addAll(matchedBijection);
    }
  }

  // Stage 5: Full witness verification (`O(N)`).
  if (!verifyIsomorphismWitness(
    nonGroundA,
    b,
    partA.allNodes.length,
    fullMapping,
  )) {
    return null;
  }
  return Map<BlankNode, BlankNode>.unmodifiable(fullMapping);
}

final class _StepBudget {
  final int maxBacktrackSteps;
  int steps = 0;

  _StepBudget(this.maxBacktrackSteps);

  void recordFailedCandidate() {
    steps++;
    if (steps > maxBacktrackSteps) {
      throw IsomorphismComplexityException(maxBacktrackSteps);
    }
  }
}

Map<BlankNode, BlankNode>? _solveComponent(
  BlankNodeComponent compA,
  BlankNodeComponent compB,
  IsomorphismSource targetDatasetB,
  _StepBudget budget,
) {
  final vCount = compA.vertexCount;
  final mapAtoB = Int32List(vCount)..fillRange(0, vCount, -1);
  final usedB = Uint8List(vCount);

  // Group local vertices in compA and compB by stabilized 1-WL color.
  final colorMembersA = <int, List<int>>{};
  final colorMembersB = <int, List<int>>{};
  for (var u = 0; u < vCount; u++) {
    (colorMembersA[compA.colors[u]] ??= <int>[]).add(u);
    (colorMembersB[compB.colors[u]] ??= <int>[]).add(u);
  }

  var mappedCount = 0;
  // Bind all singleton color classes `[u] <-> [v]` directly in `O(1)`.
  for (final entry in colorMembersA.entries) {
    final membersA = entry.value;
    if (membersA.length == 1) {
      final u = membersA[0];
      final v = colorMembersB[entry.key]![0];
      mapAtoB[u] = v;
      usedB[v] = 1;
      mappedCount++;
    }
  }

  // Verify all quads in compA that are already 100% mapped by singletons.
  if (mappedCount > 0) {
    for (var qi = 0; qi < compA.quads.length; qi++) {
      final iq = compA.quads[qi];
      if (_isIndexedQuadFullyMapped(iq, mapAtoB) &&
          !targetDatasetB.containsQuad(
            _instantiateMappedQuad(iq.quad, compA, compB, mapAtoB),
          )) {
        return null;
      }
    }
  }

  if (mappedCount < vCount) {
    final solved = _backtrackComponent(
      compA: compA,
      compB: compB,
      colorMembersA: colorMembersA,
      colorMembersB: colorMembersB,
      targetDatasetB: targetDatasetB,
      mapAtoB: mapAtoB,
      usedB: usedB,
      remaining: vCount - mappedCount,
      budget: budget,
    );
    if (!solved) {
      return null;
    }
  }

  final result = <BlankNode, BlankNode>{};
  for (var u = 0; u < vCount; u++) {
    result[compA.nodes[u]] = compB.nodes[mapAtoB[u]];
  }
  return result;
}

bool _backtrackComponent({
  required BlankNodeComponent compA,
  required BlankNodeComponent compB,
  required Map<int, List<int>> colorMembersA,
  required Map<int, List<int>> colorMembersB,
  required IsomorphismSource targetDatasetB,
  required Int32List mapAtoB,
  required Uint8List usedB,
  required int remaining,
  required _StepBudget budget,
}) {
  if (remaining == 0) {
    return true;
  }

  // Choose an unmapped vertex `bestU` from the smallest remaining ambiguous
  // color class, breaking ties by most already-mapped incident quads.
  var bestU = -1;
  var bestClassRemaining = 0x7fffffff;
  var bestMappedIncident = -1;

  for (final membersA in colorMembersA.values) {
    if (membersA.length <= 1) {
      continue;
    }
    var unmappedInClass = 0;
    for (var i = 0; i < membersA.length; i++) {
      if (mapAtoB[membersA[i]] < 0) {
        unmappedInClass++;
      }
    }
    if (unmappedInClass == 0 || unmappedInClass > bestClassRemaining) {
      continue;
    }
    for (var i = 0; i < membersA.length; i++) {
      final u = membersA[i];
      if (mapAtoB[u] >= 0) {
        continue;
      }
      final mappedInc = _countNearlyMappedIncidentQuads(compA, u, mapAtoB);
      if (unmappedInClass < bestClassRemaining ||
          mappedInc > bestMappedIncident) {
        bestClassRemaining = unmappedInClass;
        bestMappedIncident = mappedInc;
        bestU = u;
      }
    }
  }

  final color = compA.colors[bestU];
  final candidatesB = colorMembersB[color]!;
  final incA = compA.incidentQuadIndices[bestU];

  for (var ci = 0; ci < candidatesB.length; ci++) {
    final v = candidatesB[ci];
    if (usedB[v] != 0) {
      continue;
    }

    // Immediate neighborhood degree sanity check (`compB` incident count ==
    // `compA` incident count is guaranteed by 1-WL, and we verify every
    // newly-completed incident quad in `O(1)` against `targetDatasetB`).
    mapAtoB[bestU] = v;
    usedB[v] = 1;

    var consistent = true;
    for (var k = 0; k < incA.length; k++) {
      final iq = compA.quads[incA[k]];
      if (_isIndexedQuadFullyMapped(iq, mapAtoB)) {
        final mappedQuad = _instantiateMappedQuad(
          iq.quad,
          compA,
          compB,
          mapAtoB,
        );
        if (!targetDatasetB.containsQuad(mappedQuad)) {
          consistent = false;
          break;
        }
      }
    }

    if (consistent &&
        _checkNeighborhoodColorCompatibility(
          compA,
          compB,
          bestU,
          v,
          mapAtoB,
          usedB,
        )) {
      if (_backtrackComponent(
        compA: compA,
        compB: compB,
        colorMembersA: colorMembersA,
        colorMembersB: colorMembersB,
        targetDatasetB: targetDatasetB,
        mapAtoB: mapAtoB,
        usedB: usedB,
        remaining: remaining - 1,
        budget: budget,
      )) {
        return true;
      }
    }

    mapAtoB[bestU] = -1;
    usedB[v] = 0;
    budget.recordFailedCandidate();
  }

  return false;
}

int _countNearlyMappedIncidentQuads(
  BlankNodeComponent compA,
  int u,
  Int32List mapAtoB,
) {
  var score = 0;
  final inc = compA.incidentQuadIndices[u];
  for (var k = 0; k < inc.length; k++) {
    final bns = compA.quads[inc[k]].distinctBnodes;
    var mappedPeers = 0;
    for (var i = 0; i < bns.length; i++) {
      if (mapAtoB[bns[i]] >= 0) {
        mappedPeers++;
      }
    }
    if (mappedPeers == bns.length - 1) {
      score += 4; // Assigning `u` completes this quad immediately!
    } else {
      score += mappedPeers;
    }
  }
  return score;
}

/// Checks local neighborhood constraint propagation between `u` (in [compA])
/// and `v` (in [compB]): the number of incident quads of `u` referencing any
/// already-mapped peer `u2 -> v2` must not exceed the number of incident quads
/// of `v` referencing `v2`.
bool _checkNeighborhoodColorCompatibility(
  BlankNodeComponent compA,
  BlankNodeComponent compB,
  int u,
  int v,
  Int32List mapAtoB,
  Uint8List usedB,
) {
  final incA = compA.incidentQuadIndices[u];
  final incB = compB.incidentQuadIndices[v];

  // Count how many incident quads of `u` co-occur with each already-mapped
  // target vertex `vPeer = mapAtoB[uPeer]`.
  Map<int, int>? requiredPeerCounts;
  for (var k = 0; k < incA.length; k++) {
    final bns = compA.quads[incA[k]].distinctBnodes;
    for (var i = 0; i < bns.length; i++) {
      final peerA = bns[i];
      if (peerA == u) {
        continue;
      }
      final peerB = mapAtoB[peerA];
      if (peerB >= 0) {
        (requiredPeerCounts ??= <int, int>{})[peerB] =
            (requiredPeerCounts[peerB] ?? 0) + 1;
      }
    }
  }
  if (requiredPeerCounts == null) {
    return true;
  }

  for (var k = 0; k < incB.length; k++) {
    final bnsB = compB.quads[incB[k]].distinctBnodes;
    for (var i = 0; i < bnsB.length; i++) {
      final peerB = bnsB[i];
      if (peerB == v || usedB[peerB] == 0) {
        continue;
      }
      final rem = requiredPeerCounts[peerB];
      if (rem != null) {
        requiredPeerCounts[peerB] = rem - 1;
      }
    }
  }

  for (final count in requiredPeerCounts.values) {
    if (count != 0) {
      return false;
    }
  }
  return true;
}

bool _isIndexedQuadFullyMapped(IndexedQuad iq, Int32List mapAtoB) {
  final bns = iq.distinctBnodes;
  for (var i = 0; i < bns.length; i++) {
    if (mapAtoB[bns[i]] < 0) {
      return false;
    }
  }
  return true;
}

Quad _instantiateMappedQuad(
  Quad quad,
  BlankNodeComponent compA,
  BlankNodeComponent compB,
  Int32List mapAtoB,
) {
  BlankNode resolve(BlankNode bn) {
    final last = compA.nodes.length - 1;
    for (var i = 0; i < last; i++) {
      if (identical(compA.nodes[i], bn)) {
        return compB.nodes[mapAtoB[i]];
      }
    }
    return compB.nodes[mapAtoB[last]];
  }

  return _applyBlankNodeFnToQuad(quad, resolve);
}

/// Verifies in `O(N)` that [mapping] is an injective bijection of cardinality
/// [expectedBnodeCount] mapping every quad in [nonGroundA] into [b].
bool verifyIsomorphismWitness(
  List<Quad> nonGroundA,
  IsomorphismSource b,
  int expectedBnodeCount,
  Map<BlankNode, BlankNode> mapping,
) {
  if (mapping.length != expectedBnodeCount) {
    return false;
  }
  final distinctTargets = HashSet<BlankNode>.identity()..addAll(mapping.values);
  if (distinctTargets.length != expectedBnodeCount) {
    return false;
  }
  for (var i = 0; i < nonGroundA.length; i++) {
    final mapped = _applyBlankNodeFnToQuad(nonGroundA[i], (bn) => mapping[bn]!);
    if (!b.containsQuad(mapped)) {
      return false;
    }
  }
  return true;
}

Quad _applyBlankNodeFnToQuad(
  Quad quad,
  BlankNode Function(BlankNode) mapBlankNode,
) {
  final g = quad.graphName;
  final RdfGraphName? mappedG = g is BlankNode ? mapBlankNode(g) : g;
  final mappedTriple = _applyBlankNodeFnToTriple(quad.triple, mapBlankNode);
  return Quad(mappedTriple, mappedG);
}

Triple _applyBlankNodeFnToTriple(
  Triple root,
  BlankNode Function(BlankNode) mapBlankNode,
) {
  if (root.isGround) {
    return root;
  }
  final subjects = <RdfSubject>[];
  final predicates = <IriTerm>[];
  var cur = root;
  while (true) {
    subjects.add(cur.subject);
    predicates.add(cur.predicate);
    final obj = cur.object;
    if (obj is TripleTerm && !obj.isGround) {
      cur = obj.triple;
      continue;
    }
    break;
  }

  final leafObj = cur.object;
  RdfTerm rebuiltObj = leafObj is BlankNode ? mapBlankNode(leafObj) : leafObj;
  for (var i = subjects.length - 1; i > 0; i--) {
    final s = subjects[i];
    final RdfSubject mappedS = s is BlankNode ? mapBlankNode(s) : s;
    rebuiltObj = TripleTerm(Triple(mappedS, predicates[i], rebuiltObj));
  }
  final s0 = subjects[0];
  final RdfSubject mappedS0 = s0 is BlankNode ? mapBlankNode(s0) : s0;
  return Triple(mappedS0, predicates[0], rebuiltObj);
}

final class _DatasetIsomorphismSource implements IsomorphismSource {
  final Dataset _dataset;

  const _DatasetIsomorphismSource(this._dataset);

  @override
  int get length => _dataset.length;

  @override
  int get defaultGraphLength => _dataset.defaultGraph.length;

  @override
  Set<RdfGraphName> get namedGraphNames => _dataset.namedGraphNames;

  @override
  bool get isGround => _dataset.isGround;

  @override
  RdfVersionProfile get minimumProfile => _dataset.minimumProfile;

  @override
  Iterable<Quad> get quads => _dataset.quads;

  @override
  bool containsQuad(Quad quad) => _dataset.containsQuad(quad);

  @override
  Graph? lookupActiveNamedGraph(RdfGraphName name) =>
      _dataset.containsNamedGraph(name) ? _dataset.namedGraph(name) : null;
}

/// Zero-copy read-only [IsomorphismSource] adapter wrapping a single [Graph] as
/// its default graph without copying triples.
final class _SingleGraphDatasetAdapter implements IsomorphismSource {
  final Graph _graph;

  const _SingleGraphDatasetAdapter(this._graph);

  @override
  int get length => _graph.length;

  @override
  int get defaultGraphLength => _graph.length;

  @override
  Set<RdfGraphName> get namedGraphNames => const <RdfGraphName>{};

  @override
  bool get isGround => _graph.isGround;

  @override
  RdfVersionProfile get minimumProfile => _graph.minimumProfile;

  @override
  Iterable<Quad> get quads => _graph.triples.map(Quad.new);

  @override
  bool containsQuad(Quad quad) =>
      quad.graphName == null && _graph.contains(quad.triple);

  @override
  Graph? lookupActiveNamedGraph(RdfGraphName name) => null;
}
