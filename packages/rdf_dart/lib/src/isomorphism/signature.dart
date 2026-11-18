import 'dart:typed_data';

import '../graph.dart';
import '../model.dart';

/// Deterministic 30-bit integer mixer safe across 64-bit VM/Wasm and 53-bit JS
/// numbers (`dart2js` bitwise ops truncate to 32 signed bits; masking with
/// `0x3fffffff` keeps values non-negative 30-bit ints on all runtimes).
int mix30(int a, int b) {
  var h =
      ((a & 0x3fffffff) * 0x9e37 + (b & 0x3fffffff) + 0x7f4a7c15) & 0x3fffffff;
  h = ((h ^ (h >> 13)) * 0x5bd1) & 0x3fffffff;
  return (h ^ (h >> 15)) & 0x3fffffff;
}

/// Computes a deterministic runtime-independent 30-bit hash of [s].
int hashString30(String s) {
  var h = 0x1505;
  for (var i = 0; i < s.length; i++) {
    h = ((h * 33) ^ s.codeUnitAt(i)) & 0x3fffffff;
  }
  return mix30(h, s.length);
}

int _hashAsciiLower30(String s) {
  var h = 0x1505;
  for (var i = 0; i < s.length; i++) {
    var cu = s.codeUnitAt(i);
    if (cu >= 0x41 && cu <= 0x5A) {
      cu |= 0x20;
    }
    h = ((h * 33) ^ cu) & 0x3fffffff;
  }
  return mix30(h, s.length);
}

/// Computes a deterministic 30-bit hash of a ground [RdfTerm] iteratively in
/// `O(1)` call-stack space without consulting `identityHashCode`.
int hashGroundTerm30(RdfTerm term) {
  var acc = 0x13579bdf;
  var cur = term;
  var depth = 0;
  int leafHash;
  unwrap:
  while (true) {
    switch (cur) {
      case TripleTerm(:final triple):
        // `cur` is ground, so `triple.subject` must be an `IriTerm`.
        final subjIri = (triple.subject as IriTerm).value;
        final stepHash = mix30(
          mix30(0x41 + depth, hashString30(subjIri)),
          hashString30(triple.predicate.value),
        );
        acc = mix30(acc, stepHash);
        cur = triple.object;
        depth++;
      case IriTerm(:final value):
        leafHash = mix30(0x01, hashString30(value));
        break unwrap;
      case Literal(
        :final lexicalForm,
        :final datatype,
        :final language,
        :final baseDirection,
      ):
        leafHash = mix30(
          mix30(0x02, hashString30(lexicalForm)),
          mix30(
            hashString30(datatype.value),
            mix30(
              language != null ? _hashAsciiLower30(language.value) : 0,
              baseDirection != null ? (baseDirection.index + 1) : 0,
            ),
          ),
        );
        break unwrap;
      case BlankNode():
        throw ArgumentError.value(term, 'term', 'Expected ground RdfTerm');
    }
  }
  return mix30(acc, mix30(depth, leafHash));
}

/// Pre-indexed representation of one non-ground [Quad] over dense component or
/// dataset blank-node IDs (`0 .. V - 1`).
final class IndexedQuad {
  /// Original [Quad].
  final Quad quad;

  /// Blank-node ID of `quad.graphName`, or `-1` when `null` or [IriTerm].
  final int graphBnode;

  /// Deterministic ground hash of `quad.graphName` when not a [BlankNode].
  final int graphGroundHash;

  /// Per-depth subject blank-node IDs along the nested [TripleTerm] chain
  /// (`-1` when the subject at depth `d` is an [IriTerm]).
  final Int32List subjBnodes;

  /// Per-depth deterministic hashes combining depth `d`, `predicate_d`, and
  /// `subject_d` (when `subject_d` is an [IriTerm]).
  final Int32List stepGroundHashes;

  /// Blank-node ID of the terminal non-[TripleTerm] object, or `-1` when the
  /// terminal object is ground.
  final int leafObjBnode;

  /// Deterministic hash of the terminal object when ground (`0` when blank).
  final int leafObjGroundHash;

  /// Deduplicated blank-node IDs appearing anywhere in [quad].
  final Int32List distinctBnodes;

  /// Creates an [IndexedQuad].
  IndexedQuad({
    required this.quad,
    required this.graphBnode,
    required this.graphGroundHash,
    required this.subjBnodes,
    required this.stepGroundHashes,
    required this.leafObjBnode,
    required this.leafObjGroundHash,
    required this.distinctBnodes,
  });

  /// Returns a copy of this [IndexedQuad] with all blank-node IDs remapped via
  /// `globalToLocal[globalId]`.
  IndexedQuad remapToComponentLocal(Int32List globalToLocal) {
    final remappedSubj = Int32List(subjBnodes.length);
    for (var i = 0; i < subjBnodes.length; i++) {
      final s = subjBnodes[i];
      remappedSubj[i] = s >= 0 ? globalToLocal[s] : -1;
    }
    final remappedDistinct = Int32List(distinctBnodes.length);
    for (var i = 0; i < distinctBnodes.length; i++) {
      remappedDistinct[i] = globalToLocal[distinctBnodes[i]];
    }
    return IndexedQuad(
      quad: quad,
      graphBnode: graphBnode >= 0 ? globalToLocal[graphBnode] : -1,
      graphGroundHash: graphGroundHash,
      subjBnodes: remappedSubj,
      stepGroundHashes: stepGroundHashes,
      leafObjBnode: leafObjBnode >= 0 ? globalToLocal[leafObjBnode] : -1,
      leafObjGroundHash: leafObjGroundHash,
      distinctBnodes: remappedDistinct,
    );
  }

  /// Computes a deterministic 30-bit structural signature of this quad from the
  /// perspective of [focusNode], using `_kSelfSlotMarker` at every slot
  /// occupied by [focusNode] and `colors[other]` at sibling blank-node slots.
  int computeFocusSignature(int focusNode, Int32List colors) {
    const selfMarker = 0x3fffffdd;
    var h = graphBnode >= 0
        ? mix30(0x11, graphBnode == focusNode ? selfMarker : colors[graphBnode])
        : graphGroundHash;

    final depthLen = subjBnodes.length;
    for (var d = 0; d < depthLen; d++) {
      h = mix30(h, stepGroundHashes[d]);
      final sb = subjBnodes[d];
      if (sb >= 0) {
        final slotColor = sb == focusNode ? selfMarker : colors[sb];
        h = mix30(h, mix30(0x100 + d, slotColor));
      }
    }

    if (leafObjBnode >= 0) {
      final leafColor = leafObjBnode == focusNode
          ? selfMarker
          : colors[leafObjBnode];
      h = mix30(h, mix30(0x200 + depthLen, leafColor));
    } else {
      h = mix30(h, leafObjGroundHash);
    }
    return h;
  }
}

/// Connected blank-node co-occurrence component with local vertex indices
/// `0 .. nodes.length - 1`.
final class BlankNodeComponent {
  /// Component blank nodes (`0 .. vertexCount - 1`).
  final List<BlankNode> nodes;

  /// Non-ground quads belonging to this component (with local blank-node IDs).
  final List<IndexedQuad> quads;

  /// Per-vertex incident quad indices into [quads].
  final List<Int32List> incidentQuadIndices;

  /// Stabilized canonical 1-WL color ID (`0 .. numGlobalColors - 1`) per local
  /// vertex.
  late Int32List colors;

  /// Canonical bucket key `'<vertexCount>:<quadCount>:<c0>=<n0>,...'` used to
  /// group equisignature components across `a` and `b`.
  late String bucketDescriptor;

  /// Creates a [BlankNodeComponent].
  BlankNodeComponent({
    required this.nodes,
    required this.quads,
    required this.incidentQuadIndices,
  });

  /// Number of blank nodes in this component.
  int get vertexCount => nodes.length;
}

/// Partitioned non-ground isomorphism state for one [Dataset].
final class PartitionedDataset {
  /// All distinct blank nodes in the dataset.
  final List<BlankNode> allNodes;

  /// All non-ground [Quad]s in the dataset.
  final List<Quad> nonGroundQuads;

  /// Connected blank-node co-occurrence components.
  final List<BlankNodeComponent> components;

  /// Creates a [PartitionedDataset].
  PartitionedDataset({
    required this.allNodes,
    required this.nonGroundQuads,
    required this.components,
  });
}

/// Minimal read-only query contract required by the isomorphism pipeline over
/// either a full `Dataset` or a zero-copy single-`Graph` adapter.
abstract interface class IsomorphismSource {
  /// Total number of statements (`quads` or `triples`).
  int get length;

  /// Number of triples in the default graph.
  int get defaultGraphLength;

  /// Active named graph names (`empty` for a single-graph adapter).
  Set<RdfGraphName> get namedGraphNames;

  /// Whether all statements and graph names are ground.
  bool get isGround;

  /// Minimum RDF version profile required by this source.
  RdfVersionProfile get minimumProfile;

  /// Lazy sequence of all quads in this source.
  Iterable<Quad> get quads;

  /// Returns `true` if [quad] is present in this source.
  bool containsQuad(Quad quad);

  /// Returns the active named [Graph] for [name], or `null` if absent.
  Graph? lookupActiveNamedGraph(RdfGraphName name);
}

/// Collects every [BlankNode] appearing in [source] (used for the
/// `identical(a, b)` identity bijection fast path).
List<BlankNode> collectAllDatasetBlankNodes(IsomorphismSource source) {
  final seen = <BlankNode>{};
  for (final quad in source.quads) {
    if (quad.isGround) {
      continue;
    }
    final g = quad.graphName;
    if (g is BlankNode) {
      seen.add(g);
    }
    var cur = quad.triple;
    while (true) {
      final s = cur.subject;
      if (s is BlankNode) {
        seen.add(s);
      }
      final obj = cur.object;
      if (obj is BlankNode) {
        seen.add(obj);
        break;
      }
      if (obj is TripleTerm && !obj.isGround) {
        cur = obj.triple;
        continue;
      }
      break;
    }
  }
  return seen.toList(growable: false);
}

/// Runs Stage 1 ground-statement & IRI-named-graph pre-checks (`O(N)`),
/// returning `(nonGroundA, nonGroundB)` when compatible or `null` when [a] and
/// [b] cannot be isomorphic.
(List<Quad>, List<Quad>)? partitionAndCheckGroundQuads(
  IsomorphismSource a,
  IsomorphismSource b,
) {
  if (a.length != b.length ||
      a.defaultGraphLength != b.defaultGraphLength ||
      a.namedGraphNames.length != b.namedGraphNames.length ||
      a.isGround != b.isGround ||
      a.minimumProfile != b.minimumProfile) {
    return null;
  }

  var blankNamedGraphsA = 0;
  for (final name in a.namedGraphNames) {
    if (name is BlankNode) {
      blankNamedGraphsA++;
    } else {
      final gb = b.lookupActiveNamedGraph(name);
      if (gb == null) {
        return null;
      }
      final ga = a.lookupActiveNamedGraph(name)!;
      if (ga.length != gb.length ||
          ga.isGround != gb.isGround ||
          ga.minimumProfile != gb.minimumProfile) {
        return null;
      }
    }
  }

  var blankNamedGraphsB = 0;
  for (final name in b.namedGraphNames) {
    if (name is BlankNode) {
      blankNamedGraphsB++;
    }
  }
  if (blankNamedGraphsA != blankNamedGraphsB) {
    return null;
  }

  final nonGroundA = <Quad>[];
  var groundCountA = 0;
  for (final q in a.quads) {
    if (q.isGround) {
      groundCountA++;
      if (!b.containsQuad(q)) {
        return null;
      }
    } else {
      nonGroundA.add(q);
    }
  }

  final nonGroundB = <Quad>[];
  var groundCountB = 0;
  for (final q in b.quads) {
    if (q.isGround) {
      groundCountB++;
    } else {
      nonGroundB.add(q);
    }
  }

  if (groundCountA != groundCountB) {
    return null;
  }
  return (nonGroundA, nonGroundB);
}

/// Builds connected blank-node co-occurrence components (`Stage 2`) from
/// [nonGroundQuads].
PartitionedDataset buildComponents(List<Quad> nonGroundQuads) {
  final indexOf = <BlankNode, int>{};
  final nodes = <BlankNode>[];

  int internBnode(BlankNode bn) => indexOf.putIfAbsent(bn, () {
    final idx = nodes.length;
    nodes.add(bn);
    return idx;
  });

  final indexedQuads = <IndexedQuad>[];
  for (var qi = 0; qi < nonGroundQuads.length; qi++) {
    indexedQuads.add(_indexNonGroundQuad(nonGroundQuads[qi], internBnode));
  }

  final vCount = nodes.length;
  final dsuParent = Int32List(vCount);
  for (var i = 0; i < vCount; i++) {
    dsuParent[i] = i;
  }

  int findRoot(int x) {
    var root = x;
    while (dsuParent[root] != root) {
      root = dsuParent[root];
    }
    var cur = x;
    while (cur != root) {
      final next = dsuParent[cur];
      dsuParent[cur] = root;
      cur = next;
    }
    return root;
  }

  void unionNodes(int a, int b) {
    final ra = findRoot(a);
    final rb = findRoot(b);
    if (ra != rb) {
      dsuParent[rb] = ra;
    }
  }

  for (var qi = 0; qi < indexedQuads.length; qi++) {
    final bns = indexedQuads[qi].distinctBnodes;
    final first = bns[0];
    for (var k = 1; k < bns.length; k++) {
      unionNodes(first, bns[k]);
    }
  }

  // Group vertices and quads by DSU root.
  final rootToCompIndex = <int, int>{};
  final compVertices = <List<int>>[];
  final compQuadsGlobal = <List<IndexedQuad>>[];

  for (var u = 0; u < vCount; u++) {
    final r = findRoot(u);
    final ci = rootToCompIndex.putIfAbsent(r, () {
      final idx = compVertices.length;
      compVertices.add(<int>[]);
      compQuadsGlobal.add(<IndexedQuad>[]);
      return idx;
    });
    compVertices[ci].add(u);
  }

  for (var qi = 0; qi < indexedQuads.length; qi++) {
    final iq = indexedQuads[qi];
    final ci = rootToCompIndex[findRoot(iq.distinctBnodes[0])]!;
    compQuadsGlobal[ci].add(iq);
  }

  final globalToLocal = Int32List(vCount);
  final components = <BlankNodeComponent>[];

  for (var ci = 0; ci < compVertices.length; ci++) {
    final globalVerts = compVertices[ci];
    final localNodes = <BlankNode>[];
    for (var li = 0; li < globalVerts.length; li++) {
      final gId = globalVerts[li];
      globalToLocal[gId] = li;
      localNodes.add(nodes[gId]);
    }

    final rawQuads = compQuadsGlobal[ci];
    final localQuads = <IndexedQuad>[];
    final incidentLists = List<List<int>>.generate(
      localNodes.length,
      (_) => <int>[],
      growable: false,
    );

    for (var lqi = 0; lqi < rawQuads.length; lqi++) {
      final remapped = rawQuads[lqi].remapToComponentLocal(globalToLocal);
      localQuads.add(remapped);
      final bns = remapped.distinctBnodes;
      for (var k = 0; k < bns.length; k++) {
        incidentLists[bns[k]].add(lqi);
      }
    }

    final incidentTyped = List<Int32List>.generate(
      localNodes.length,
      (li) => Int32List.fromList(incidentLists[li]),
      growable: false,
    );

    components.add(
      BlankNodeComponent(
        nodes: localNodes,
        quads: localQuads,
        incidentQuadIndices: incidentTyped,
      ),
    );
  }

  return PartitionedDataset(
    allNodes: nodes,
    nonGroundQuads: nonGroundQuads,
    components: components,
  );
}

IndexedQuad _indexNonGroundQuad(
  Quad quad,
  int Function(BlankNode) internBnode,
) {
  final distinctSet = <int>{};
  int graphBnode = -1;
  int graphGroundHash = 0;
  final g = quad.graphName;
  if (g == null) {
    graphGroundHash = 0x05;
  } else if (g is BlankNode) {
    graphBnode = internBnode(g);
    distinctSet.add(graphBnode);
  } else if (g is IriTerm) {
    graphGroundHash = mix30(0x06, hashString30(g.value));
  }

  final subjBnodesList = <int>[];
  final stepHashesList = <int>[];
  var cur = quad.triple;
  var depth = 0;
  while (true) {
    final s = cur.subject;
    var stepHash = mix30(0x30 + depth, hashString30(cur.predicate.value));
    if (s is BlankNode) {
      final sb = internBnode(s);
      subjBnodesList.add(sb);
      distinctSet.add(sb);
    } else if (s is IriTerm) {
      subjBnodesList.add(-1);
      stepHash = mix30(stepHash, hashString30(s.value));
    }
    stepHashesList.add(stepHash);

    final obj = cur.object;
    if (obj is TripleTerm && !obj.isGround) {
      cur = obj.triple;
      depth++;
      continue;
    }
    break;
  }

  final leafObj = cur.object;
  int leafObjBnode = -1;
  int leafObjGroundHash = 0;
  if (leafObj is BlankNode) {
    leafObjBnode = internBnode(leafObj);
    distinctSet.add(leafObjBnode);
  } else {
    leafObjGroundHash = hashGroundTerm30(leafObj);
  }

  return IndexedQuad(
    quad: quad,
    graphBnode: graphBnode,
    graphGroundHash: graphGroundHash,
    subjBnodes: Int32List.fromList(subjBnodesList),
    stepGroundHashes: Int32List.fromList(stepHashesList),
    leafObjBnode: leafObjBnode,
    leafObjGroundHash: leafObjGroundHash,
    distinctBnodes: Int32List.fromList(distinctSet.toList(growable: false)),
  );
}

/// Runs joint deterministic 1-WL color refinement (`Stage 3`) across [partA]
/// and [partB], populating canonical component colors and bucket descriptors.
///
/// Returns `false` immediately if global color histograms or component bucket
/// cardinalities diverge between [partA] and [partB].
bool refineColorsAndCheckHistograms(
  PartitionedDataset partA,
  PartitionedDataset partB,
) {
  if (partA.allNodes.length != partB.allNodes.length ||
      partA.components.length != partB.components.length) {
    return false;
  }

  final allComponents = <BlankNodeComponent>[
    ...partA.components,
    ...partB.components,
  ];
  for (var i = 0; i < allComponents.length; i++) {
    final comp = allComponents[i];
    comp.colors = Int32List(comp.vertexCount); // Initial uniform color `0`.
  }

  var prevNumColors = 1;
  final maxRounds = partA.allNodes.length + 1;

  for (var round = 0; round < maxRounds; round++) {
    // Collect `(prevColor, sortedIncidentQuadSignatures)` for every vertex
    // across both `partA` and `partB` and assign canonical dense color IDs
    // `0 .. K - 1` via exact tuple comparison (zero hash-collision risk!).
    final records = <_VertexColorTuple>[];
    for (var ci = 0; ci < partA.components.length; ci++) {
      _collectComponentTuples(partA.components[ci], true, ci, records);
    }
    for (var ci = 0; ci < partB.components.length; ci++) {
      _collectComponentTuples(partB.components[ci], false, ci, records);
    }

    records.sort(_VertexColorTuple.compare);

    var nextColorId = -1;
    _VertexColorTuple? prevTuple;
    var countInA = 0;
    var countInB = 0;

    for (var idx = 0; idx < records.length; idx++) {
      final rec = records[idx];
      if (prevTuple == null || _VertexColorTuple.compare(prevTuple, rec) != 0) {
        if (countInA != countInB) {
          return false; // Color histogram diverged between A and B!
        }
        nextColorId++;
        prevTuple = rec;
        countInA = 0;
        countInB = 0;
      }
      if (rec.isDatasetA) {
        countInA++;
        partA.components[rec.compIndex].colors[rec.localVertex] = nextColorId;
      } else {
        countInB++;
        partB.components[rec.compIndex].colors[rec.localVertex] = nextColorId;
      }
    }

    final numColors = nextColorId + 1;
    if (round > 0 && numColors == prevNumColors) {
      break; // Stabilized!
    }
    prevNumColors = numColors;
    if (numColors == partA.allNodes.length) {
      break; // Discrete partition reached!
    }
  }

  // Compute canonical `(vertexCount, quadCount, sortedColorHistogram)` bucket
  // descriptors for every component and verify identical bucket counts!
  final bucketCounts = <String, int>{};
  for (var ci = 0; ci < partA.components.length; ci++) {
    final desc = _computeBucketDescriptor(partA.components[ci]);
    partA.components[ci].bucketDescriptor = desc;
    bucketCounts[desc] = (bucketCounts[desc] ?? 0) + 1;
  }
  for (var ci = 0; ci < partB.components.length; ci++) {
    final desc = _computeBucketDescriptor(partB.components[ci]);
    partB.components[ci].bucketDescriptor = desc;
    final rem = bucketCounts[desc];
    if (rem == null) {
      return false;
    }
    if (rem == 1) {
      bucketCounts.remove(desc);
    } else {
      bucketCounts[desc] = rem - 1;
    }
  }
  return bucketCounts.isEmpty;
}

void _collectComponentTuples(
  BlankNodeComponent comp,
  bool isDatasetA,
  int compIndex,
  List<_VertexColorTuple> out,
) {
  final colors = comp.colors;
  final quads = comp.quads;
  for (var u = 0; u < comp.vertexCount; u++) {
    final inc = comp.incidentQuadIndices[u];
    final sigs = Int32List(inc.length);
    for (var k = 0; k < inc.length; k++) {
      sigs[k] = quads[inc[k]].computeFocusSignature(u, colors);
    }
    sigs.sort();
    out.add(
      _VertexColorTuple(
        prevColor: colors[u],
        sortedIncidentSigs: sigs,
        isDatasetA: isDatasetA,
        compIndex: compIndex,
        localVertex: u,
      ),
    );
  }
}

String _computeBucketDescriptor(BlankNodeComponent comp) {
  final sortedColors = Int32List.fromList(comp.colors)..sort();
  final buf = StringBuffer()
    ..write(comp.vertexCount)
    ..write(':')
    ..write(comp.quads.length)
    ..write(':');
  var i = 0;
  while (i < sortedColors.length) {
    final c = sortedColors[i];
    var run = 1;
    while (i + run < sortedColors.length && sortedColors[i + run] == c) {
      run++;
    }
    if (i > 0) {
      buf.write(',');
    }
    buf
      ..write(c)
      ..write('=')
      ..write(run);
    i += run;
  }
  return buf.toString();
}

final class _VertexColorTuple {
  final int prevColor;
  final Int32List sortedIncidentSigs;
  final bool isDatasetA;
  final int compIndex;
  final int localVertex;

  const _VertexColorTuple({
    required this.prevColor,
    required this.sortedIncidentSigs,
    required this.isDatasetA,
    required this.compIndex,
    required this.localVertex,
  });

  static int compare(_VertexColorTuple a, _VertexColorTuple b) {
    if (a.prevColor != b.prevColor) {
      return a.prevColor - b.prevColor;
    }
    final sa = a.sortedIncidentSigs;
    final sb = b.sortedIncidentSigs;
    if (sa.length != sb.length) {
      return sa.length - sb.length;
    }
    for (var i = 0; i < sa.length; i++) {
      if (sa[i] != sb[i]) {
        return sa[i] - sb[i];
      }
    }
    return 0;
  }
}
