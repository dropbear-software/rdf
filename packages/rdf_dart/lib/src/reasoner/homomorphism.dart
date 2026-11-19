// Blank-node subgraph homomorphism solver for W3C RDF 1.1 and RDF 1.2
// entailment (`Simple`, `D`, `RDF`, and `RDFS` interpolation lemmas).
//
// ## Problem Definition
//
// Once a premise graph `S` is consistent and saturated into a closure `Cl(S)`
// (represented as canonical `valueClassId` tuples in `FactStore`), `S` entails
// a conclusion graph `E` iff there exists a mapping `μ` from the blank nodes
// occurring in `E` to terms in `Cl(S)` such that every triple `t ∈ E` becomes
// a tuple `μ(t) ∈ Cl(S)`.
//
// Unlike graph isomorphism (`solver.dart`), `μ` is *many-to-one* (two distinct
// blank nodes in `E` may map to the same term in `Cl(S)`), and blank nodes in
// `E` are existential variables that must be standardized apart from `S` even
// if the caller reused the same `BlankNode` Dart object in both graphs.
//
// ## Pipeline Overview
//
// 1. **Ground Fast-Fail (`O(1)` per statement):** Ground statements in `E`
//    require no variable search and are probed directly in `FactStore`.
// 2. **Iterative Spine Compilation (`_compileAndFastCheckConstraint`):** In
//    legal W3C RDF 1.2 syntax, `TripleTerm`s can only nest in `.object`
//    position (`subject` is `IriTerm | BlankNode` and `predicate` is
//    `IriTerm`). Every arbitrarily deep non-ground statement therefore unrolls
//    iteratively into a flat linear "spine" (`_PatternConstraint`) in `O(1)`
//    Dart call-stack space, while rejecting absent predicates or absent
//    `(predicate, groundTerm)` pairs upfront.
// 3. **Component Decomposition (`_buildComponents`):** Blank nodes that never
//    co-occur in a constraint cannot constrain one another because `μ` has no
//    injectivity requirement. An `Int32List` Disjoint-Set Union (DSU) splits
//    `E` into independent connected components, turning multiplicative
//    `O(N^(V1 + V2))` search into additive `O(N^V1 + N^V2)` subproblems.
// 4. **Frontier-MRV Heap-Stack Search (`_solveComponent`):** Each component
//    precomputes sorted `Int32List` static candidate domains from unary and
//    `TripleTerm` spine constraints, then searches iteratively on an explicit
//    `_SearchFrame` stack using Minimum-Remaining-Values (MRV) ordering over
//    the active neighbor frontier (`boundNeighborCount`).

import 'dart:typed_data';

import '../graph.dart';
import '../model.dart';
import 'fact_store.dart';
import 'reasoner_types.dart';
import 'term_dict.dart';

/// Compiled non-ground conclusion statement constraint over global (`0 ..
/// totalVars - 1`) or component-local (`0 .. varCount - 1`) variable IDs.
///
/// Represents two statement shapes:
/// * **`depth == 0` (flat triple):** The top-level object is a `BlankNode`,
///   `IriTerm`, `Literal`, or a *ground* `TripleTerm` (for example,
///   `_:s :p :o`, `:s :p _:o`, or `_:s :p <<( :a :q :b )>>`). Only `topSubj*`
///   and `topObj*` are used.
/// * **`depth >= 1` (nested non-ground `TripleTerm` spine):** The top-level
///   object is a chain of `depth` non-ground `TripleTerm`s down `.object`,
///   terminating at `leafObjGroundVal` or `leafObjVar` (for example,
///   `_:s :p <<( :a :q <<( _:b :r :c )>> )>>` has `depth == 2`).
final class _PatternConstraint {
  /// Canonical `valueClassId` of the top-level predicate (`IriTerm`).
  final int topPredicateVal;

  /// `>= 0` when top-level subject is ground (`IriTerm`), else `-1`.
  final int topSubjGroundVal;

  /// `>= 0` when top-level subject is a conclusion `BlankNode`, else `-1`.
  final int topSubjVar;

  /// Nesting depth of non-ground [TripleTerm]s down `.object` (`0` when the
  /// top-level object is not a non-ground [TripleTerm]).
  final int depth;

  /// Used when `depth == 0`: `>= 0` when top-level object is ground, else `-1`.
  final int topObjGroundVal;

  /// Used when `depth == 0`: `>= 0` when top-level object is a `BlankNode`,
  /// else `-1`.
  final int topObjVar;

  /// Length `depth`: nested `TripleTerm` predicate `valueClassId`s from outer
  /// (`0`) to innermost (`depth - 1`).
  final Int32List nestedPredVals;

  /// Length `depth`: nested `TripleTerm` ground subject `valueClassId`s (`-1`
  /// when blank).
  final Int32List nestedSubjGroundVals;

  /// Length `depth`: nested `TripleTerm` subject variable indices (`-1` when
  /// ground).
  final Int32List nestedSubjVars;

  /// Used when `depth >= 1`: terminal non-`TripleTerm` (or ground `TripleTerm`)
  /// object `valueClassId` (`-1` when blank).
  final int leafObjGroundVal;

  /// Used when `depth >= 1`: terminal object variable index (`-1` when ground).
  final int leafObjVar;

  /// Deduplicated variable indices occurring anywhere in this constraint.
  final Int32List distinctVars;

  const _PatternConstraint({
    required this.topPredicateVal,
    required this.topSubjGroundVal,
    required this.topSubjVar,
    required this.depth,
    required this.topObjGroundVal,
    required this.topObjVar,
    required this.nestedPredVals,
    required this.nestedSubjGroundVals,
    required this.nestedSubjVars,
    required this.leafObjGroundVal,
    required this.leafObjVar,
    required this.distinctVars,
  });

  /// Returns a copy of this constraint with every global variable ID rewritten
  /// to its dense component-local index (`0 .. component.varCount - 1`) via
  /// `globalToLocal[globalVar]`.
  _PatternConstraint remapToLocal(Int32List globalToLocal) {
    final remappedNestedVars = Int32List(depth);
    for (var d = 0; d < depth; d++) {
      final v = nestedSubjVars[d];
      remappedNestedVars[d] = v >= 0 ? globalToLocal[v] : -1;
    }
    final remappedDistinct = Int32List(distinctVars.length);
    for (var i = 0; i < distinctVars.length; i++) {
      remappedDistinct[i] = globalToLocal[distinctVars[i]];
    }
    return _PatternConstraint(
      topPredicateVal: topPredicateVal,
      topSubjGroundVal: topSubjGroundVal,
      topSubjVar: topSubjVar >= 0 ? globalToLocal[topSubjVar] : -1,
      depth: depth,
      topObjGroundVal: topObjGroundVal,
      topObjVar: topObjVar >= 0 ? globalToLocal[topObjVar] : -1,
      nestedPredVals: nestedPredVals,
      nestedSubjGroundVals: nestedSubjGroundVals,
      nestedSubjVars: remappedNestedVars,
      leafObjGroundVal: leafObjGroundVal,
      leafObjVar: leafObjVar >= 0 ? globalToLocal[leafObjVar] : -1,
      distinctVars: remappedDistinct,
    );
  }
}

/// Independent connected co-occurrence component of conclusion pattern
/// variables (`0 .. varCount - 1`) and their remapped [_PatternConstraint]s.
final class _HomomorphismComponent {
  /// Number of distinct conclusion blank-node variables in this component.
  final int varCount;

  /// Component-local constraints covering all edges of this component.
  final List<_PatternConstraint> constraints;

  /// Per-variable list of indices into [constraints] in which `v` occurs.
  final List<Int32List> incidentConstraintIndices;

  /// Per-variable deduplicated list of *other* local variables (`u != v`) that
  /// co-occur with `v` in at least one constraint.
  ///
  /// Used to increment/decrement `boundNeighborCount` in `O(degree(v))` during
  /// search without self-loop drift.
  final List<Int32List> varNeighbors;

  const _HomomorphismComponent({
    required this.varCount,
    required this.constraints,
    required this.incidentConstraintIndices,
    required this.varNeighbors,
  });
}

/// Explicit heap-stack activation record for iterative backtracking search in
/// [_solveComponent] (`O(1)` Dart call-stack frames regardless of chain length).
///
/// When a frame is revisited at the top of the stack while [isCurrentlyBound]
/// is `true`, the solver knows the deeper search branch failed and first undoes
/// `binding[varIndex]` (and its neighbor frontier counts) before advancing
/// [nextCandidateIdx] to try the next candidate `valueClassId`.
final class _SearchFrame {
  /// Component-local variable index (`0 .. component.varCount - 1`).
  final int varIndex;

  /// Sorted, deduplicated candidate `valueClassId`s for [varIndex] at this
  /// search depth.
  final Int32List candidates;

  /// Cursor into [candidates] pointing to the next untried candidate.
  int nextCandidateIdx = 0;

  /// Whether `binding[varIndex]` and `boundNeighborCount` currently reflect an
  /// active tentative assignment from this frame that must be rolled back
  /// before trying the next candidate or popping the frame.
  bool isCurrentlyBound = false;

  _SearchFrame(this.varIndex, this.candidates);
}

final Int32List _kEmptyInt32 = Int32List(0);

/// Evaluates whether [conclusion] has a many-to-one blank-node subgraph
/// homomorphism into the saturated `valueClassId` [store], standardizing
/// [conclusion] blank nodes apart from the premise.
///
/// Checks ground statements in `O(1)` per statement, partitions non-ground
/// statements into connected co-occurrence components via an [Int32List]
/// Disjoint-Set Union (DSU), and searches each component iteratively on an
/// explicit heap-allocated frame stack (`O(1)` Dart call-stack frames) using
/// minimum-remaining-values (MRV) variable ordering bounded by
/// [maxBacktrackSteps].
bool matchesConclusionHomomorphism({
  required Graph conclusion,
  required TermDict termDict,
  required FactStore store,
  required int maxBacktrackSteps,
}) {
  // 1. O(1) ground statement fast-fail.
  final nonGroundTriples = <Triple>[];
  for (final triple in conclusion.triples) {
    if (triple.isGround) {
      final sVal = termDict.internValueClass(triple.subject);
      final pVal = termDict.internValueClass(triple.predicate);
      final oVal = termDict.internValueClass(triple.object);
      if (!store.contains(sVal, pVal, oVal)) {
        return false;
      }
    } else {
      nonGroundTriples.add(triple);
    }
  }

  if (nonGroundTriples.isEmpty) {
    return true;
  }

  // 2. Standardize conclusion BlankNodes apart into pattern variables 0..B-1
  // and compile non-ground triples iteratively.
  final bnodeToGlobalVar = <BlankNode, int>{};
  var totalVars = 0;
  int internVar(BlankNode bn) =>
      bnodeToGlobalVar.putIfAbsent(bn, () => totalVars++);

  final globalConstraints = <_PatternConstraint>[];
  for (var i = 0; i < nonGroundTriples.length; i++) {
    final compiled = _compileAndFastCheckConstraint(
      nonGroundTriples[i],
      termDict,
      store,
      internVar,
    );
    if (compiled == null) {
      return false;
    }
    globalConstraints.add(compiled);
  }

  // 3. Partition variables and constraints into independent DSU components.
  final components = _buildComponents(totalVars, globalConstraints);

  // 4. Solve each connected component independently while sharing the global
  // `steps` budget across the `entails` invocation.
  var stepsUsed = 0;
  for (var ci = 0; ci < components.length; ci++) {
    final (matched, updatedSteps) = _solveComponent(
      component: components[ci],
      termDict: termDict,
      store: store,
      initialSteps: stepsUsed,
      maxBacktrackSteps: maxBacktrackSteps,
    );
    stepsUsed = updatedSteps;
    if (!matched) {
      return false;
    }
  }
  return true;
}

/// Compiles a non-ground conclusion [triple] into a [_PatternConstraint] in
/// `O(1)` call-stack space, or returns `null` immediately if [store]'s indexes
/// prove the pattern has zero matching tuples in the closure.
_PatternConstraint? _compileAndFastCheckConstraint(
  Triple triple,
  TermDict termDict,
  FactStore store,
  int Function(BlankNode) internVar,
) {
  final topPVal = termDict.internValueClass(triple.predicate);
  if (store.firstRowWithPredicate(topPVal) < 0) {
    return null; // Predicate absent from closure -> unsatisfiable pattern.
  }

  final distinctSet = <int>{};
  int topSubjGroundVal = -1;
  int topSubjVar = -1;
  final topSubj = triple.subject;
  if (topSubj is BlankNode) {
    topSubjVar = internVar(topSubj);
    distinctSet.add(topSubjVar);
  } else {
    topSubjGroundVal = termDict.internValueClass(topSubj);
    if (store.firstRowWithPredicateSubject(topPVal, topSubjGroundVal) < 0) {
      // Ground subject has zero rows for `topPVal` in the closure.
      return null;
    }
  }

  final topObj = triple.object;
  // Note: if `topObj` is a *ground* `TripleTerm` (for example, inside
  // `_:s :p <<( :a :q :b )>>`), it already has a single canonical
  // `valueClassId` and can use the fast `depth == 0` `(p, o)` index path
  // instead of walking a nested spine.
  if (topObj is! TripleTerm || topObj.isGround) {
    int topObjGroundVal = -1;
    int topObjVar = -1;
    if (topObj is BlankNode) {
      topObjVar = internVar(topObj);
      distinctSet.add(topObjVar);
    } else {
      topObjGroundVal = termDict.internValueClass(topObj);
      if (store.firstRowWithPredicateObject(topPVal, topObjGroundVal) < 0) {
        return null;
      }
    }
    return _PatternConstraint(
      topPredicateVal: topPVal,
      topSubjGroundVal: topSubjGroundVal,
      topSubjVar: topSubjVar,
      depth: 0,
      topObjGroundVal: topObjGroundVal,
      topObjVar: topObjVar,
      nestedPredVals: _kEmptyInt32,
      nestedSubjGroundVals: _kEmptyInt32,
      nestedSubjVars: _kEmptyInt32,
      leafObjGroundVal: -1,
      leafObjVar: -1,
      distinctVars: Int32List.fromList(distinctSet.toList(growable: false)),
    );
  }

  // Non-ground nested `TripleTerm` spine (`depth >= 1`): unroll along `.object`
  // until reaching a non-`TripleTerm` leaf or a ground inner `TripleTerm`.
  final nestedPreds = <int>[];
  final nestedSubjGrounds = <int>[];
  final nestedSubjVars = <int>[];
  TripleTerm curTt = topObj;
  int leafObjGroundVal = -1;
  int leafObjVar = -1;

  while (true) {
    nestedPreds.add(termDict.internValueClass(curTt.predicate));
    final s = curTt.subject;
    if (s is BlankNode) {
      final sv = internVar(s);
      nestedSubjVars.add(sv);
      nestedSubjGrounds.add(-1);
      distinctSet.add(sv);
    } else {
      nestedSubjVars.add(-1);
      nestedSubjGrounds.add(termDict.internValueClass(s));
    }

    final innerObj = curTt.object;
    if (innerObj is TripleTerm && !innerObj.isGround) {
      curTt = innerObj;
      continue;
    }
    if (innerObj is BlankNode) {
      leafObjVar = internVar(innerObj);
      distinctSet.add(leafObjVar);
    } else {
      leafObjGroundVal = termDict.internValueClass(innerObj);
    }
    break;
  }

  return _PatternConstraint(
    topPredicateVal: topPVal,
    topSubjGroundVal: topSubjGroundVal,
    topSubjVar: topSubjVar,
    depth: nestedPreds.length,
    topObjGroundVal: -1,
    topObjVar: -1,
    nestedPredVals: Int32List.fromList(nestedPreds),
    nestedSubjGroundVals: Int32List.fromList(nestedSubjGrounds),
    nestedSubjVars: Int32List.fromList(nestedSubjVars),
    leafObjGroundVal: leafObjGroundVal,
    leafObjVar: leafObjVar,
    distinctVars: Int32List.fromList(distinctSet.toList(growable: false)),
  );
}

/// Partitions [totalVars] (`0 .. totalVars - 1`) and [globalConstraints] into
/// connected co-occurrence components using an [Int32List] Disjoint-Set Union
/// with iterative path compression, remapping each component's variables to
/// dense local indices `0 .. component.varCount - 1`.
List<_HomomorphismComponent> _buildComponents(
  int totalVars,
  List<_PatternConstraint> globalConstraints,
) {
  final dsuParent = Int32List(totalVars);
  for (var i = 0; i < totalVars; i++) {
    dsuParent[i] = i;
  }

  int findRoot(int x) {
    var root = x;
    while (dsuParent[root] != root) {
      root = dsuParent[root];
    }
    // Two-pass iterative path compression flattens trees without recursion.
    var cur = x;
    while (cur != root) {
      final next = dsuParent[cur];
      dsuParent[cur] = root;
      cur = next;
    }
    return root;
  }

  void unionVars(int a, int b) {
    final ra = findRoot(a);
    final rb = findRoot(b);
    if (ra != rb) {
      dsuParent[rb] = ra;
    }
  }

  // Union all variables that co-occur within the same statement constraint.
  for (var ci = 0; ci < globalConstraints.length; ci++) {
    final vars = globalConstraints[ci].distinctVars;
    final first = vars[0];
    for (var k = 1; k < vars.length; k++) {
      unionVars(first, vars[k]);
    }
  }

  final rootToCompIdx = <int, int>{};
  final compGlobalVars = <List<int>>[];
  final compRawConstraints = <List<_PatternConstraint>>[];

  for (var v = 0; v < totalVars; v++) {
    final r = findRoot(v);
    final idx = rootToCompIdx.putIfAbsent(r, () {
      final next = compGlobalVars.length;
      compGlobalVars.add(<int>[]);
      compRawConstraints.add(<_PatternConstraint>[]);
      return next;
    });
    compGlobalVars[idx].add(v);
  }

  for (var ci = 0; ci < globalConstraints.length; ci++) {
    final c = globalConstraints[ci];
    final idx = rootToCompIdx[findRoot(c.distinctVars[0])]!;
    compRawConstraints[idx].add(c);
  }

  final globalToLocal = Int32List(totalVars);
  final result = <_HomomorphismComponent>[];

  for (var compIdx = 0; compIdx < compGlobalVars.length; compIdx++) {
    final gVars = compGlobalVars[compIdx];
    final localCount = gVars.length;
    for (var li = 0; li < localCount; li++) {
      globalToLocal[gVars[li]] = li;
    }

    final rawList = compRawConstraints[compIdx];
    final localConstraints = <_PatternConstraint>[];
    final incidentLists = List<List<int>>.generate(
      localCount,
      (_) => <int>[],
      growable: false,
    );
    final neighborSets = List<Set<int>>.generate(
      localCount,
      (_) => <int>{},
      growable: false,
    );

    for (var lci = 0; lci < rawList.length; lci++) {
      final remapped = rawList[lci].remapToLocal(globalToLocal);
      localConstraints.add(remapped);
      final dv = remapped.distinctVars;
      for (var i = 0; i < dv.length; i++) {
        final u = dv[i];
        incidentLists[u].add(lci);
        for (var j = 0; j < dv.length; j++) {
          if (i != j) {
            neighborSets[u].add(dv[j]);
          }
        }
      }
    }

    result.add(
      _HomomorphismComponent(
        varCount: localCount,
        constraints: localConstraints,
        incidentConstraintIndices: List<Int32List>.generate(
          localCount,
          (v) => Int32List.fromList(incidentLists[v]),
          growable: false,
        ),
        varNeighbors: List<Int32List>.generate(
          localCount,
          (v) => Int32List.fromList(neighborSets[v].toList(growable: false)),
          growable: false,
        ),
      ),
    );
  }

  // Solve smaller components first so obvious mismatches fail immediately.
  result.sort((a, b) => a.varCount.compareTo(b.varCount));
  return result;
}

/// Searches for a satisfying assignment `binding[0 .. varCount - 1]` (`localVar
/// -> valueClassId`) for a single connected [component], returning `(matched,
/// totalStepsUsed)`.
///
/// Throws [ReasonerComplexityException] if total candidate assignments across
/// the `entails` call exceed [maxBacktrackSteps].
(bool, int) _solveComponent({
  required _HomomorphismComponent component,
  required TermDict termDict,
  required FactStore store,
  required int initialSteps,
  required int maxBacktrackSteps,
}) {
  final varCount = component.varCount;
  final constraints = component.constraints;
  final binding = Int32List(varCount)..fillRange(0, varCount, -1);
  final scratchSpineVars = Int32List(varCount)..fillRange(0, varCount, -1);

  // Phase 1: Precompute static candidate domains (`staticDomains[v]`).
  //
  // * Unary `depth == 0` constraints (`:s :p _:x`, `_:x :p :o`, or reflexive
  //   `_:x :p _:x`) directly pin `v` to a sorted set of `valueClassId`s.
  // * Multi-slot `depth >= 1` `TripleTerm` spine constraints scan matching
  //   top-level rows once up front and project valid candidate `valueClassId`s
  //   for every variable appearing anywhere along the spine.
  //
  // Intersecting all static domains eagerly detects domain-clash dead ends
  // before any backtracking begins. Binary `depth == 0` constraints (`_:x :p
  // _:y`) leave `staticDomains` `null` and refine candidates dynamically as
  // neighbors become bound.
  final staticDomains = List<Int32List?>.filled(varCount, null);

  for (var ci = 0; ci < constraints.length; ci++) {
    final c = constraints[ci];
    if (c.depth == 0 && c.distinctVars.length == 1) {
      final v = c.distinctVars[0];
      final extracted = _extractDepthZeroUnaryCandidates(c, store);
      final merged = _intersectSorted(staticDomains[v], extracted);
      if (merged.isEmpty) {
        return (false, initialSteps);
      }
      staticDomains[v] = merged;
    } else if (c.depth >= 1) {
      final perVarSets = <int, List<int>>{
        for (var k = 0; k < c.distinctVars.length; k++)
          c.distinctVars[k]: <int>[],
      };
      var matchedAnyRow = false;
      if (c.topSubjGroundVal >= 0) {
        var r = store.firstRowWithPredicateSubject(
          c.topPredicateVal,
          c.topSubjGroundVal,
        );
        while (r >= 0) {
          if (_tryMatchSpineRow(
            c,
            r,
            termDict,
            store,
            binding,
            scratchSpineVars,
          )) {
            matchedAnyRow = true;
            for (var k = 0; k < c.distinctVars.length; k++) {
              final v = c.distinctVars[k];
              perVarSets[v]!.add(scratchSpineVars[v]);
            }
          }
          r = store.nextRowWithPredicateSubject(
            r,
            c.topPredicateVal,
            c.topSubjGroundVal,
          );
        }
      } else {
        var r = store.firstRowWithPredicate(c.topPredicateVal);
        while (r >= 0) {
          if (_tryMatchSpineRow(
            c,
            r,
            termDict,
            store,
            binding,
            scratchSpineVars,
          )) {
            matchedAnyRow = true;
            for (var k = 0; k < c.distinctVars.length; k++) {
              final v = c.distinctVars[k];
              perVarSets[v]!.add(scratchSpineVars[v]);
            }
          }
          r = store.nextRowWithPredicate(r, c.topPredicateVal);
        }
      }
      if (!matchedAnyRow) {
        return (false, initialSteps);
      }
      for (var k = 0; k < c.distinctVars.length; k++) {
        final v = c.distinctVars[k];
        final sorted = _sortAndDeduplicate(perVarSets[v]!);
        final merged = _intersectSorted(staticDomains[v], sorted);
        if (merged.isEmpty) {
          return (false, initialSteps);
        }
        staticDomains[v] = merged;
      }
    }
  }

  // Phase 2: Iterative heap-stack MRV backtracking search.
  //
  // `boundNeighborCount[u]` tracks how many adjacent variables of `u` currently
  // hold a tentative assignment in `binding`, allowing `_selectNextVariableMrv`
  // to ignore unconstrained interior chain variables until the search frontier
  // reaches them.
  final boundNeighborCount = Int32List(varCount);
  var steps = initialSteps;

  final firstPick = _selectNextVariableMrv(
    component: component,
    termDict: termDict,
    store: store,
    binding: binding,
    staticDomains: staticDomains,
    boundNeighborCount: boundNeighborCount,
    scratchSpineVars: scratchSpineVars,
  );
  if (firstPick.$2.isEmpty) {
    return (false, steps);
  }

  final stack = <_SearchFrame>[_SearchFrame(firstPick.$1, firstPick.$2)];

  while (stack.isNotEmpty) {
    final frame = stack.last;
    final v = frame.varIndex;

    // If we returned to `frame` after a failed deeper branch (or failed
    // forward-check), roll back `v`'s previous tentative binding first.
    if (frame.isCurrentlyBound) {
      binding[v] = -1;
      final neighbors = component.varNeighbors[v];
      for (var i = 0; i < neighbors.length; i++) {
        boundNeighborCount[neighbors[i]]--;
      }
      frame.isCurrentlyBound = false;
    }

    // All candidates for `v` at this branch are exhausted -> backtrack to parent.
    if (frame.nextCandidateIdx >= frame.candidates.length) {
      stack.removeLast();
      continue;
    }

    steps++;
    if (steps > maxBacktrackSteps) {
      throw ReasonerComplexityException(
        'maxBacktrackSteps',
        maxBacktrackSteps,
        steps,
      );
    }

    // Tentatively bind `v = candidateVal` and mark its neighbors as frontier-active.
    final candidateVal = frame.candidates[frame.nextCandidateIdx++];
    binding[v] = candidateVal;
    frame.isCurrentlyBound = true;
    final neighbors = component.varNeighbors[v];
    for (var i = 0; i < neighbors.length; i++) {
      boundNeighborCount[neighbors[i]]++;
    }

    // Verify every constraint incident to `v` whose variables are now all bound.
    if (!_areIncidentBoundConstraintsSatisfied(
      v,
      component,
      termDict,
      store,
      binding,
    )) {
      continue;
    }

    // Every local variable in the connected component is bound and verified!
    if (stack.length == varCount) {
      return (true, steps);
    }

    // Pick the most constrained remaining variable (also acts as 1-step
    // forward checking by returning `_kEmptyInt32` if any frontier variable's
    // candidate domain collapsed to `{}`).
    final nextPick = _selectNextVariableMrv(
      component: component,
      termDict: termDict,
      store: store,
      binding: binding,
      staticDomains: staticDomains,
      boundNeighborCount: boundNeighborCount,
      scratchSpineVars: scratchSpineVars,
    );
    if (nextPick.$2.isEmpty) {
      // Forward-checking dead-end: next loop iteration unbinds `v` and advances
      // `frame.nextCandidateIdx`.
      continue;
    }

    stack.add(_SearchFrame(nextPick.$1, nextPick.$2));
  }

  return (false, steps);
}

/// Selects the next unbound variable `(varIndex, sortedCandidates)` using
/// Minimum-Remaining-Values (MRV) ordering with highest-incident-degree
/// tie-breaking.
///
/// Only inspects variables on the active frontier (`staticDomains[v] != null`
/// or `boundNeighborCount[v] > 0`) whenever at least one such variable exists,
/// and short-circuits immediately when `cands.length <= 1`. On a 5,000-node
/// blank-node path `_:b0 :p _:b1 ... :p :end`, `:end` anchors `_:b4999` with a
/// singleton static domain and each step activates a single neighbor, keeping
/// variable selection `O(1)` per step (`O(N)` total instead of `O(N^2)`).
(int, Int32List) _selectNextVariableMrv({
  required _HomomorphismComponent component,
  required TermDict termDict,
  required FactStore store,
  required Int32List binding,
  required List<Int32List?> staticDomains,
  required Int32List boundNeighborCount,
  required Int32List scratchSpineVars,
}) {
  final varCount = component.varCount;
  var bestVar = -1;
  Int32List? bestCandidates;
  var bestDegree = -1;

  for (var v = 0; v < varCount; v++) {
    if (binding[v] >= 0) {
      continue;
    }
    if (staticDomains[v] == null && boundNeighborCount[v] == 0) {
      continue;
    }
    final cands = _computeDynamicCandidatesForVar(
      v: v,
      component: component,
      termDict: termDict,
      store: store,
      binding: binding,
      staticDomains: staticDomains,
      scratchSpineVars: scratchSpineVars,
    );
    if (cands.isEmpty) {
      // Wipeout on frontier variable `v` -> current partial assignment is dead.
      return (v, _kEmptyInt32);
    }
    final deg = component.incidentConstraintIndices[v].length;
    if (bestCandidates == null ||
        cands.length < bestCandidates.length ||
        (cands.length == bestCandidates.length && deg > bestDegree)) {
      bestVar = v;
      bestCandidates = cands;
      bestDegree = deg;
      if (cands.length == 1) {
        return (bestVar, bestCandidates);
      }
    }
  }

  if (bestCandidates != null) {
    return (bestVar, bestCandidates);
  }

  // Unconstrained component root fallback: executes only when *zero* variables
  // in the component are bound and *zero* variables have unary/spine static
  // domains (for example, a pure blank-node cycle `_:x :p _:y . _:y :p _:x`).
  // Pick the highest-degree variable to branch on first; once bound, the
  // connectedness of the component guarantees `boundNeighborCount > 0` for
  // subsequent steps.
  var fallbackVar = 0;
  var fallbackDegree = component.incidentConstraintIndices[0].length;
  for (var v = 1; v < varCount; v++) {
    final deg = component.incidentConstraintIndices[v].length;
    if (deg > fallbackDegree) {
      fallbackVar = v;
      fallbackDegree = deg;
    }
  }

  final cands = _computeDynamicCandidatesForVar(
    v: fallbackVar,
    component: component,
    termDict: termDict,
    store: store,
    binding: binding,
    staticDomains: staticDomains,
    scratchSpineVars: scratchSpineVars,
  );
  return (fallbackVar, cands);
}

/// Computes the sorted, deduplicated candidate `valueClassId` list for unbound
/// variable [v] under the current partial [binding].
///
/// Intersects `staticDomains[v]` with index lookups from every incident
/// constraint that has at least one bound sibling variable. If [v] is an
/// unconstrained component root (`current == null` after scanning incident
/// constraints), projects and intersects the active subjects/objects of all
/// incident binary predicates.
Int32List _computeDynamicCandidatesForVar({
  required int v,
  required _HomomorphismComponent component,
  required TermDict termDict,
  required FactStore store,
  required Int32List binding,
  required List<Int32List?> staticDomains,
  required Int32List scratchSpineVars,
}) {
  var current = staticDomains[v];
  final inc = component.incidentConstraintIndices[v];
  final rawBuf = <int>[];

  for (var i = 0; i < inc.length; i++) {
    final c = component.constraints[inc[i]];
    if (c.depth == 0) {
      if (c.distinctVars.length < 2) {
        continue; // Unary constraint is already folded into `staticDomains[v]`.
      }
      final otherVar = c.topSubjVar == v ? c.topObjVar : c.topSubjVar;
      final otherVal = binding[otherVar];
      if (otherVal < 0) {
        continue; // Neighbor still unbound.
      }
      rawBuf.clear();
      if (c.topSubjVar == v) {
        store.collectSubjects(c.topPredicateVal, otherVal, rawBuf);
      } else {
        store.collectObjects(c.topPredicateVal, otherVal, rawBuf);
      }
      if (rawBuf.isEmpty) {
        return _kEmptyInt32;
      }
      current = _intersectSorted(current, _sortAndDeduplicate(rawBuf));
      if (current.isEmpty) {
        return _kEmptyInt32;
      }
    } else {
      // `depth >= 1` with multiple variables: if at least one sibling variable
      // in `c` is bound, refine `v`'s candidates against the bound spine slots.
      var anySiblingBound = false;
      for (var k = 0; k < c.distinctVars.length; k++) {
        final sv = c.distinctVars[k];
        if (sv != v && binding[sv] >= 0) {
          anySiblingBound = true;
          break;
        }
      }
      if (!anySiblingBound) {
        continue;
      }
      rawBuf.clear();
      // Use the narrower `(p, s)` chain whenever the top-level subject is
      // ground OR bound to a *different* variable (`c.topSubjVar != v`); when
      // `v` itself is the unbound top-level subject, scan the `p` chain.
      final fixedTopS = c.topSubjGroundVal >= 0
          ? c.topSubjGroundVal
          : (c.topSubjVar >= 0 && c.topSubjVar != v
                ? binding[c.topSubjVar]
                : -1);
      if (fixedTopS >= 0) {
        var r = store.firstRowWithPredicateSubject(
          c.topPredicateVal,
          fixedTopS,
        );
        while (r >= 0) {
          if (_tryMatchSpineRow(
            c,
            r,
            termDict,
            store,
            binding,
            scratchSpineVars,
          )) {
            rawBuf.add(scratchSpineVars[v]);
          }
          r = store.nextRowWithPredicateSubject(
            r,
            c.topPredicateVal,
            fixedTopS,
          );
        }
      } else {
        var r = store.firstRowWithPredicate(c.topPredicateVal);
        while (r >= 0) {
          if (_tryMatchSpineRow(
            c,
            r,
            termDict,
            store,
            binding,
            scratchSpineVars,
          )) {
            rawBuf.add(scratchSpineVars[v]);
          }
          r = store.nextRowWithPredicate(r, c.topPredicateVal);
        }
      }
      if (rawBuf.isEmpty) {
        return _kEmptyInt32;
      }
      current = _intersectSorted(current, _sortAndDeduplicate(rawBuf));
      if (current.isEmpty) {
        return _kEmptyInt32;
      }
    }
  }

  if (current != null) {
    return current;
  }

  // Unconstrained component root: every incident constraint has `depth == 0`
  // and at least one matching row in `store` (verified during compilation).
  // Project subjects or objects of each incident predicate and intersect.
  for (var i = 0; i < inc.length; i++) {
    final c = component.constraints[inc[i]];
    rawBuf.clear();
    var r = store.firstRowWithPredicate(c.topPredicateVal);
    if (c.topSubjVar == v) {
      while (r >= 0) {
        rawBuf.add(store.subjectAt(r));
        r = store.nextRowWithPredicate(r, c.topPredicateVal);
      }
    } else {
      while (r >= 0) {
        rawBuf.add(store.objectAt(r));
        r = store.nextRowWithPredicate(r, c.topPredicateVal);
      }
    }
    current = _intersectSorted(current, _sortAndDeduplicate(rawBuf));
    if (current.isEmpty) {
      return _kEmptyInt32;
    }
  }

  return current!;
}

/// Checks every constraint incident to newly bound [boundVar] whose variables
/// are now 100% bound (`binding[u] >= 0` for all `u` in `c.distinctVars`).
///
/// Constraints that still contain at least one unbound variable are skipped and
/// will be checked once their final unbound variable receives a binding.
bool _areIncidentBoundConstraintsSatisfied(
  int boundVar,
  _HomomorphismComponent component,
  TermDict termDict,
  FactStore store,
  Int32List binding,
) {
  final inc = component.incidentConstraintIndices[boundVar];
  outer:
  for (var i = 0; i < inc.length; i++) {
    final c = component.constraints[inc[i]];
    final dv = c.distinctVars;
    for (var k = 0; k < dv.length; k++) {
      if (binding[dv[k]] < 0) {
        continue outer;
      }
    }
    if (!_isFullyBoundConstraintSatisfied(c, termDict, store, binding)) {
      return false;
    }
  }
  return true;
}

/// Evaluates whether a fully bound [_PatternConstraint] [c] exists in [store]
/// without allocating [Triple] or [TripleTerm] instances.
///
/// For `depth >= 1` spines, resolves canonical `TripleTerm` `valueClassId`s
/// bottom-up (`d = depth - 1` up to `0`) via
/// [TermDict.lookupTripleTermValueClass]; if any inner `(sVal, pVal, oVal)`
/// triple term was never interned in [termDict], it cannot appear in [store]
/// and immediately fails with `false`.
bool _isFullyBoundConstraintSatisfied(
  _PatternConstraint c,
  TermDict termDict,
  FactStore store,
  Int32List binding,
) {
  final s0 = c.topSubjVar >= 0 ? binding[c.topSubjVar] : c.topSubjGroundVal;
  if (c.depth == 0) {
    final o0 = c.topObjVar >= 0 ? binding[c.topObjVar] : c.topObjGroundVal;
    return store.contains(s0, c.topPredicateVal, o0);
  }

  var oVal = c.leafObjVar >= 0 ? binding[c.leafObjVar] : c.leafObjGroundVal;
  for (var d = c.depth - 1; d >= 0; d--) {
    final sVal = c.nestedSubjVars[d] >= 0
        ? binding[c.nestedSubjVars[d]]
        : c.nestedSubjGroundVals[d];
    oVal = termDict.lookupTripleTermValueClass(sVal, c.nestedPredVals[d], oVal);
    if (oVal < 0) {
      return false;
    }
  }
  return store.contains(s0, c.topPredicateVal, oVal);
}

/// Extracts sorted, deduplicated candidate `valueClassId`s for a `depth == 0`
/// constraint containing exactly one distinct variable (`_:x :p _:x`,
/// `_:x :p :o`, or `:s :p _:x`).
Int32List _extractDepthZeroUnaryCandidates(
  _PatternConstraint c,
  FactStore store,
) {
  final buf = <int>[];
  if (c.topSubjVar >= 0 && c.topObjVar >= 0) {
    // Reflexive self-loop `_:x :p _:x` (`topSubjVar == topObjVar`): scan `p`
    // and retain rows where subject and object share the same `valueClassId`.
    var r = store.firstRowWithPredicate(c.topPredicateVal);
    while (r >= 0) {
      final s = store.subjectAt(r);
      if (s == store.objectAt(r)) {
        buf.add(s);
      }
      r = store.nextRowWithPredicate(r, c.topPredicateVal);
    }
  } else if (c.topSubjVar >= 0) {
    store.collectSubjects(c.topPredicateVal, c.topObjGroundVal, buf);
  } else {
    store.collectObjects(c.topPredicateVal, c.topSubjGroundVal, buf);
  }
  return _sortAndDeduplicate(buf);
}

/// Attempts to unify `store` [row] against `depth >= 1` spine constraint [c]
/// under partial [binding], writing per-slot matched `valueClassId`s into
/// [scratchVarBinding] on success.
///
/// Enforces three consistency invariants as it walks down the nested
/// `TripleTerm` object chain (`d = 0 .. depth - 1`) and terminal leaf:
/// 1. Ground predicates, ground subjects, and ground leaf objects must equal
///    the corresponding `valueClassId` in [c].
/// 2. Any variable slot `v` already bound in [binding] (`binding[v] >= 0`) must
///    equal `binding[v]`.
/// 3. Any variable `v` occurring multiple times within [c] itself (for example,
///    `_:x :p <<( _:x :q _:y )>>` or `:s :p <<( _:x :q _:x )>>`) must bind to
///    the same `valueClassId` across all occurrences via `scratchVarBinding[v]`.
///
/// Note: callers that have a fixed top-level subject (`c.topSubjGroundVal >= 0`
/// or a bound sibling `c.topSubjVar`) already iterate
/// `FactStore.firstRowWithPredicateSubject`, so `store.subjectAt(row)` is
/// guaranteed to match that fixed subject on entry.
bool _tryMatchSpineRow(
  _PatternConstraint c,
  int row,
  TermDict termDict,
  FactStore store,
  Int32List binding,
  Int32List scratchVarBinding,
) {
  final dv = c.distinctVars;
  for (var i = 0; i < dv.length; i++) {
    scratchVarBinding[dv[i]] = -1;
  }

  if (c.topSubjVar >= 0) {
    scratchVarBinding[c.topSubjVar] = store.subjectAt(row);
  }

  var curObjVal = store.objectAt(row);
  for (var d = 0; d < c.depth; d++) {
    if (!termDict.isTripleTermValueClass(curObjVal)) {
      return false;
    }
    if (termDict.tripleTermPredicateVal(curObjVal) != c.nestedPredVals[d]) {
      return false;
    }
    final candSubj = termDict.tripleTermSubjectVal(curObjVal);
    final gSubj = c.nestedSubjGroundVals[d];
    if (gSubj >= 0) {
      if (candSubj != gSubj) {
        return false;
      }
    } else {
      final v = c.nestedSubjVars[d];
      if (binding[v] >= 0 && binding[v] != candSubj) {
        return false;
      }
      if (scratchVarBinding[v] >= 0 && scratchVarBinding[v] != candSubj) {
        return false;
      }
      scratchVarBinding[v] = candSubj;
    }
    curObjVal = termDict.tripleTermObjectVal(curObjVal);
  }

  if (c.leafObjGroundVal >= 0) {
    if (curObjVal != c.leafObjGroundVal) {
      return false;
    }
  } else {
    final v = c.leafObjVar;
    if (binding[v] >= 0 && binding[v] != curObjVal) {
      return false;
    }
    if (scratchVarBinding[v] >= 0 && scratchVarBinding[v] != curObjVal) {
      return false;
    }
    scratchVarBinding[v] = curObjVal;
  }

  return true;
}

/// Copies [values] into an [Int32List], sorts in ascending order, and compacts
/// duplicates in place so candidate domains can be intersected via linear
/// two-pointer scans without allocating `Set<int>` hash tables.
Int32List _sortAndDeduplicate(List<int> values) {
  if (values.isEmpty) {
    return _kEmptyInt32;
  }
  final tmp = Int32List.fromList(values)..sort();
  var write = 1;
  for (var read = 1; read < tmp.length; read++) {
    if (tmp[read] != tmp[write - 1]) {
      tmp[write++] = tmp[read];
    }
  }
  return write == tmp.length ? tmp : Int32List.sublistView(tmp, 0, write);
}

/// Computes the sorted set intersection of strictly increasing [Int32List]s [a]
/// and [b] in `O(|a| + |b|)` time, treating a `null` [a] as the universal
/// domain (returning [b] directly).
Int32List _intersectSorted(Int32List? a, Int32List b) {
  if (a == null) {
    return b;
  }
  if (a.isEmpty || b.isEmpty) {
    return _kEmptyInt32;
  }
  final maxOut = a.length < b.length ? a.length : b.length;
  final out = Int32List(maxOut);
  var ia = 0;
  var ib = 0;
  var write = 0;
  while (ia < a.length && ib < b.length) {
    final va = a[ia];
    final vb = b[ib];
    if (va == vb) {
      out[write++] = va;
      ia++;
      ib++;
    } else if (va < vb) {
      ia++;
    } else {
      ib++;
    }
  }
  if (write == 0) {
    return _kEmptyInt32;
  }
  return write == out.length ? out : Int32List.sublistView(out, 0, write);
}
