// Semi-naive generalized RDF 1.2 saturation, contradiction detection, and
// delta-only legal-RDF materialization (W3C RDF 1.2 Semantics §§5–9 & App. A).
//
// ## Generalized Tuples vs Legal RDF Output
//
// W3C RDF 1.2 entailment rules operate internally over *generalized* RDF
// triples where literals and quoted `TripleTerm`s may appear in subject
// position and blank nodes may appear in predicate position—for example:
//   `"42"^^xsd:integer rdf:type xsd:integer` (`GrdfD1`)
//   `xsd:integer rdfs:subClassOf rdfs:Literal` (`rdfs1` + `rdfs13`)
//   `=> "42"^^xsd:integer rdf:type rdfs:Literal` (`rdfs9`)
// If generalized intermediate subjects were discarded eagerly, downstream legal
// consequences (or datatype range clashes on literals) would be lost. Instead,
// `FactStore` retains all generalized integer tuples during saturation, and
// `materializeGraphDelta` filters back to legal W3C RDF 1.2 triples at export
// time via `TermDict.tryExportLegalTriple`.
//
// ## Dual ID Modes (`useValueClassIds`)
//
// * **`useValueClassIds: true` (`isConsistent`, `checkConsistency`, `entails`):**
//   `FactStore` stores canonical `valueClassId`s directly so semantically equal
//   literals (`"01"^^xsd:integer` and `"1"^^xsd:integer`) and transparent
//   quoted `TripleTerm`s (`<<( :a :b "01"^^xsd:integer )>>` and
//   `<<( :a :b "1"^^xsd:integer )>>`) unify automatically.
// * **`useValueClassIds: false` (`materialize`, `materializeInto`):**
//   `FactStore` stores syntactic `termId`s and propagates subject properties
//   across sibling `termId`s sharing a `valueClassId`, preserving exact caller
//   `BlankNode` instances and original `Literal` lexical forms in the delta.
//
// ## Non-Exportable Existential Witnesses (`rdfD1a` & `rdfs14a`)
//
// Every recognized datatype has a non-empty semantic value space (`rdfD1a`),
// and `rdfs:Proposition` is non-empty in every RDF 1.2 interpretation
// (`rdfs14a`). Seeding one non-exportable witness ID per datatype and one for
// `rdfs:Proposition` allows schema-only contradictions on empty instance graphs
// (such as `rdfs:Proposition rdfs:subClassOf xsd:integer` combined with
// `rdfs:Proposition rdfs:subClassOf xsd:string`) to trigger standard `rdfs9`
// clash detection without ever leaking synthetic blank nodes into `materialize`.

import 'package:xsd/xsd.dart' show XsdPrimitiveSpace;

import '../graph.dart';
import '../model.dart';
import '../vocab/iris.dart';
import '../vocab/rdf_vocab.dart';
import '../vocab/rdfs_vocab.dart';
import 'datatype_descriptor.dart';
import 'fact_store.dart';
import 'reasoner_types.dart';
import 'term_dict.dart';

/// Tracks semantic contradictions detected during lexical scanning and
/// semi-naive rule saturation, keyed by canonical `valueClassId`.
///
/// Deduplicates repeated derivations and suppresses cascading supertype/subtype
/// echoes so `checkConsistency` reports minimal root-cause witnesses in a
/// deterministic order independent of hash-bucket layout.
final class ContradictionSink {
  /// Term and value-class dictionary for the active saturation run.
  final TermDict termDict;

  /// Active entailment regime.
  final EntailmentRegime regime;

  /// When `true`, saturation halts immediately after recording the first
  /// contradiction (`isConsistent` and `entails` premise check).
  final bool shortCircuit;

  /// Chronological list of raw witnesses prior to post-saturation `rdfD1a`
  /// echo filtering.
  final List<InconsistencyWitness> _rawWitnesses = <InconsistencyWitness>[];

  /// Maps index `i` in [_rawWitnesses] to the synthetic `rdfD1a` datatype list
  /// whenever `_rawWitnesses[i]` was triggered on a synthetic witness ID.
  final Map<int, List<RdfDatatype>> _rawWitnessSyntheticDtByIndex =
      <int, List<RdfDatatype>>{};

  // Deduplication sets keyed by syntactic `termId`, `valueClassId`, or IRI.
  final Set<(int, Triple)> _illTypedSeen = <(int, Triple)>{};
  final Set<(String, String)> _incompatibleSubClassPairs = <(String, String)>{};
  final List<(RdfDatatype, RdfDatatype)> _incompatibleSubClassList =
      <(RdfDatatype, RdfDatatype)>[];
  final Set<(int, String)> _outOfRangeSeen = <(int, String)>{};
  final Set<(int, String, String)> _disjointClashSeen =
      <(int, String, String)>{};
  final Map<int, List<(RdfDatatype, RdfDatatype)>> _recordedClashesByVal =
      <int, List<(RdfDatatype, RdfDatatype)>>{};
  final Map<int, List<RdfDatatype>> _inferredDatatypesByVal =
      <int, List<RdfDatatype>>{};

  /// Synthetic `rdfD1a` / intersection witness
  /// `valueClassId -> List<RdfDatatype>` map used to suppress duplicate
  /// disjoint clashes already explained by
  /// [IncompatibleDatatypeSubClassWitness].
  final Map<int, List<RdfDatatype>> rdfD1aWitnessDatatypes =
      <int, List<RdfDatatype>>{};

  /// Creates a [ContradictionSink].
  ContradictionSink({
    required this.termDict,
    required this.regime,
    required this.shortCircuit,
  });

  /// Whether at least one contradiction has been recorded.
  bool get hasContradiction => _rawWitnesses.isNotEmpty;

  /// Whether saturation should terminate early.
  bool get shouldStop => shortCircuit && _rawWitnesses.isNotEmpty;

  /// Records an [IllTypedLiteralWitness] for syntactic [literalTermId] inside
  /// [enclosingTriple].
  void recordIllTypedLiteral(
    int literalTermId,
    Literal literal,
    RdfDatatype datatype,
    Triple enclosingTriple,
  ) {
    if (_illTypedSeen.add((literalTermId, enclosingTriple))) {
      _rawWitnesses.add(
        IllTypedLiteralWitness(literal, datatype, enclosingTriple),
      );
    }
  }

  /// Evaluates intensional `d1 rdfs:subClassOf d2` consistency for recognized
  /// datatypes (`EntailmentRegime.rdfs` only).
  void checkSubClassOf(RdfDatatype subDt, RdfDatatype superDt) {
    if (regime != EntailmentRegime.rdfs) {
      return;
    }
    if (!subDt.isValueSpaceSubsetOf(superDt)) {
      if (_incompatibleSubClassPairs.add((subDt.iri, superDt.iri))) {
        _incompatibleSubClassList.add((subDt, superDt));
        _rawWitnesses.add(IncompatibleDatatypeSubClassWitness(subDt, superDt));
      }
    }
  }

  /// Evaluates `rdf:type` membership of canonical [subjectValId] in recognized
  /// datatype [datatype] (`EntailmentRegime.rdf` and `EntailmentRegime.rdfs`).
  void checkDatatypeMembership(int subjectValId, RdfDatatype datatype) {
    if (regime != EntailmentRegime.rdf && regime != EntailmentRegime.rdfs) {
      return;
    }

    final vk = termDict.valueKeyOfValueClass(subjectValId);
    final declaredDt = termDict.declaredDatatypeOfValueClass(subjectValId);
    if (vk != null && declaredDt != null) {
      // Out-of-range check fires only when declared datatype and required
      // datatype have overlapping value spaces (`!isValueSpaceDisjointWith`),
      // leaving disjoint primitive spaces to `DisjointDatatypeClashWitness`.
      if (!declaredDt.isValueSpaceDisjointWith(datatype) &&
          !datatype.containsValueKey(vk)) {
        if (_outOfRangeSeen.add((subjectValId, datatype.iri))) {
          final repLit = termDict.representativeLiteralOfValueClass(
            subjectValId,
          )!;
          _rawWitnesses.add(OutOfRangeLiteralWitness(repLit, datatype));
          if (shouldStop) {
            return;
          }
        }
      }
    }

    final existingTypes = _inferredDatatypesByVal[subjectValId] ??=
        <RdfDatatype>[];
    for (var i = 0; i < existingTypes.length; i++) {
      if (existingTypes[i].iri == datatype.iri) {
        return; // Already processed `(subjectValId, datatype)`.
      }
    }

    for (var i = 0; i < existingTypes.length; i++) {
      final prevDt = existingTypes[i];
      if (!prevDt.isValueSpaceDisjointWith(datatype)) {
        continue;
      }

      // Prefer the literal's declared datatype first when ordering the witness;
      // otherwise order canonically by IRI so non-literal clashes are
      // independent of assertion or bucket-chain order.
      final RdfDatatype firstDt;
      final RdfDatatype secondDt;
      if (declaredDt != null && datatype.iri == declaredDt.iri) {
        firstDt = datatype;
        secondDt = prevDt;
      } else if (declaredDt != null && prevDt.iri == declaredDt.iri) {
        firstDt = prevDt;
        secondDt = datatype;
      } else if (prevDt.iri.compareTo(datatype.iri) <= 0) {
        firstDt = prevDt;
        secondDt = datatype;
      } else {
        firstDt = datatype;
        secondDt = prevDt;
      }

      final pairKey = _orderedPair(firstDt.iri, secondDt.iri);
      if (_disjointClashSeen.contains((subjectValId, pairKey.$1, pairKey.$2))) {
        continue;
      }

      // Suppress pure supertype echoes of an already-recorded narrower clash
      // on the same `subjectValId` (for example, `xsd:short` vs `xsd:string`
      // after `xsd:byte` vs `xsd:string`).
      final priorClashes = _recordedClashesByVal[subjectValId];
      if (priorClashes != null &&
          _isSupertypeEchoOfPriorClash(priorClashes, firstDt, secondDt)) {
        continue;
      }

      _disjointClashSeen.add((subjectValId, pairKey.$1, pairKey.$2));
      (_recordedClashesByVal[subjectValId] ??= <(RdfDatatype, RdfDatatype)>[])
          .add((firstDt, secondDt));
      final diagTerm = termDict.diagnosticTermOfValueClass(subjectValId);
      final witnessIndex = _rawWitnesses.length;
      final syntheticDts = rdfD1aWitnessDatatypes[subjectValId];
      if (syntheticDts != null) {
        _rawWitnessSyntheticDtByIndex[witnessIndex] = syntheticDts;
      }
      _rawWitnesses.add(
        DisjointDatatypeClashWitness(diagTerm, firstDt, secondDt),
      );
      if (shouldStop) {
        existingTypes.add(datatype);
        return;
      }
    }

    existingTypes.add(datatype);
  }

  /// Returns finalized, order-independent [InconsistencyWitness] entries,
  /// filtering out synthetic `rdfD1a` disjoint clashes that are consequences of
  /// a recorded [IncompatibleDatatypeSubClassWitness].
  List<InconsistencyWitness> buildFinalWitnesses() {
    if (_rawWitnesses.isEmpty || _incompatibleSubClassPairs.isEmpty) {
      return List<InconsistencyWitness>.unmodifiable(_rawWitnesses);
    }

    final filtered = <InconsistencyWitness>[];
    for (var i = 0; i < _rawWitnesses.length; i++) {
      final w = _rawWitnesses[i];
      final syntheticDts = _rawWitnessSyntheticDtByIndex[i];
      if (w is DisjointDatatypeClashWitness &&
          syntheticDts != null &&
          _isSuppressedSyntheticRdfD1aClash(w, syntheticDts)) {
        continue;
      }
      filtered.add(w);
    }
    // Guarantee non-empty witness list if every raw witness would somehow have
    // been filtered (defensive invariant).
    return List<InconsistencyWitness>.unmodifiable(
      filtered.isEmpty ? _rawWitnesses : filtered,
    );
  }

  /// Returns `true` when [w] was emitted on a synthetic `rdfD1a` or
  /// intersection witness typed by [syntheticDts] solely as a downstream
  /// consequence of an already-recorded `subDt rdfs:subClassOf superDt`
  /// [IncompatibleDatatypeSubClassWitness].
  ///
  /// For example, asserting `xsd:integer rdfs:subClassOf xsd:string` under
  /// `rdfsFull` causes every XSD integer subtype witness (`_:w_byte`,
  /// `_:w_int`, ..., `_:w_integer`, and shared witnesses for `-1`, `0`, `1`) to
  /// acquire `xsd:integer` via extensional subset propagation and then
  /// `xsd:string` via `rdfs9`. Checking `syntheticDt.isValueSpaceSubsetOf(subDt)`
  /// for each `syntheticDt` in [syntheticDts] suppresses all redundant synthetic
  /// clashes in favor of the single schema witness.
  bool _isSuppressedSyntheticRdfD1aClash(
    DisjointDatatypeClashWitness w,
    List<RdfDatatype> syntheticDts,
  ) {
    for (var i = 0; i < _incompatibleSubClassList.length; i++) {
      final (subDt, superDt) = _incompatibleSubClassList[i];
      if (!superDt.isValueSpaceSubsetOf(w.firstDatatype) &&
          !superDt.isValueSpaceSubsetOf(w.secondDatatype)) {
        continue;
      }
      for (var j = 0; j < syntheticDts.length; j++) {
        if (syntheticDts[j].isValueSpaceSubsetOf(subDt)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Returns `(a, b)` sorted lexicographically for unordered pair deduplication.
  static (String, String) _orderedPair(String a, String b) =>
      a.compareTo(b) <= 0 ? (a, b) : (b, a);

  /// Returns `true` if `(candA, candB)` is a pure value-space supertype
  /// relaxation of an already-recorded disjoint clash `(pA, pB)` on the same
  /// term (`V(pA) ⊆ V(candA)` and `V(pB) ⊆ V(candB)` in either orientation).
  ///
  /// Prevents a single clash on `"1"^^xsd:byte` vs `xsd:string` from also
  /// emitting redundant clashes on `xsd:short`, `xsd:int`, `xsd:long`,
  /// `xsd:integer`, and `xsd:decimal` as extensional supertype rules fire.
  static bool _isSupertypeEchoOfPriorClash(
    List<(RdfDatatype, RdfDatatype)> prior,
    RdfDatatype candA,
    RdfDatatype candB,
  ) {
    for (var i = 0; i < prior.length; i++) {
      final (pA, pB) = prior[i];
      final directCover =
          pA.isValueSpaceSubsetOf(candA) && pB.isValueSpaceSubsetOf(candB);
      final swappedCover =
          pA.isValueSpaceSubsetOf(candB) && pB.isValueSpaceSubsetOf(candA);
      if (directCover || swappedCover) {
        return true;
      }
    }
    return false;
  }
}

/// Completed state of a premise (and optional conclusion-seed) saturation run.
final class SaturationState {
  /// Term and value-class dictionary.
  final TermDict termDict;

  /// Saturated columnar tuple store (`valueClassId`s when [useValueClassIds] is
  /// `true`; syntactic `termId`s when `false`).
  final FactStore store;

  /// Contradiction collector for the premise graph.
  final ContradictionSink contradictions;

  /// Observed container membership property IRIs (`rdf:_n`) seeded during
  /// saturation.
  final Set<String> observedContainerIris;

  /// Whether [store] stores canonical `valueClassId`s (`true`) or syntactic
  /// `termId`s (`false`).
  final bool useValueClassIds;

  final _SaturationRunner _runner;

  SaturationState._(
    this._runner, {
    required this.termDict,
    required this.store,
    required this.contradictions,
    required this.observedContainerIris,
    required this.useValueClassIds,
  });

  /// Appends conclusion [conclusion]'s ground vocabulary seeds (`rdf:_n`,
  /// `GrdfD1` and `rdfs4` on `IriTerm`s and well-typed recognized `Literal`s,
  /// and bottom-up 3-antecedent `Grdfs14` on ground [TripleTerm]s whose
  /// subject, predicate, and object satisfy `rdfs:Resource`, `rdf:Property`,
  /// and `rdfs:Resource` respectively) onto [store] and runs incremental
  /// semi-naive continuation (`[N_S .. N_SE)`).
  void appendConclusionGroundSeeds(Graph conclusion) {
    _runner.appendConclusionGroundSeeds(conclusion);
  }
}

/// Scans [graph] (including nested [TripleTerm]s) iteratively in `O(1)`
/// call-stack space, returning `true` if any appearing [Literal] has a
/// recognized datatype in [recognizedByIri] whose lexical form is ill-typed.
///
/// When [termDict] is provided (as in `RdfReasoner.entails`), recognized
/// literals are interned once into [termDict] so subsequent conclusion seeding
/// and homomorphism steps hit the cached leaf entry in `O(1)` without
/// re-parsing.
bool containsIllTypedRecognizedLiteral(
  Graph graph,
  Map<String, RdfDatatype> recognizedByIri, {
  TermDict? termDict,
}) {
  if (recognizedByIri.isEmpty) {
    return false;
  }
  for (final triple in graph.triples) {
    var cur = triple;
    while (true) {
      final obj = cur.object;
      if (obj is Literal) {
        if (termDict != null) {
          if (recognizedByIri.containsKey(obj.datatype.value)) {
            final termId = termDict.internTerm(obj);
            if (termDict.isIllTypedTerm(termId)) {
              return true;
            }
          }
        } else {
          final dt = recognizedByIri[obj.datatype.value];
          if (dt != null && dt.tryDecodeValueKey(obj) == null) {
            return true;
          }
        }
        break;
      }
      if (obj is TripleTerm) {
        cur = obj.triple;
        continue;
      }
      break;
    }
  }
  return false;
}

/// Runs axiom seeding, iterative premise "appears-in" scanning, and bounded
/// semi-naive saturation on [graph].
SaturationState saturateGraph({
  required Graph graph,
  required EntailmentRegime regime,
  required Set<RdfDatatype> recognizedDatatypes,
  required Map<String, RdfDatatype> recognizedByIri,
  required bool useValueClassIds,
  required bool shortCircuitOnContradiction,
  int? maxDerivedTuples,
  Set<String>? forcedContainerIris,
}) {
  final termDict = TermDict(recognizedByIri);
  final store = FactStore(maxDerivedTuples: maxDerivedTuples);
  final contradictions = ContradictionSink(
    termDict: termDict,
    regime: regime,
    shortCircuit: shortCircuitOnContradiction,
  );
  final runner = _SaturationRunner(
    regime: regime,
    recognizedDatatypes: recognizedDatatypes,
    recognizedByIri: recognizedByIri,
    termDict: termDict,
    store: store,
    contradictions: contradictions,
    useValueClassIds: useValueClassIds,
  );
  runner.saturatePremise(graph, forcedContainerIris: forcedContainerIris);
  termDict.freezePremiseValueClasses();
  return SaturationState._(
    runner,
    termDict: termDict,
    store: store,
    contradictions: contradictions,
    observedContainerIris: runner.observedContainerIris,
    useValueClassIds: useValueClassIds,
  );
}

/// Computes newly inferred legal W3C RDF 1.2 triples (`inferred \ source`)
/// under [regime] and [recognizedDatatypes], throwing
/// [InconsistentGraphException] if [source] is inconsistent or
/// [ReasonerComplexityException] if [maxDerivedTuples] is exceeded.
Set<Triple> materializeGraphDelta({
  required Graph source,
  required EntailmentRegime regime,
  required Set<RdfDatatype> recognizedDatatypes,
  required Map<String, RdfDatatype> recognizedByIri,
  required bool emitAxiomaticTriples,
  required int maxDerivedTuples,
}) {
  final state = saturateGraph(
    graph: source,
    regime: regime,
    recognizedDatatypes: recognizedDatatypes,
    recognizedByIri: recognizedByIri,
    useValueClassIds: false,
    shortCircuitOnContradiction: false,
    maxDerivedTuples: maxDerivedTuples,
  );

  if (state.contradictions.hasContradiction) {
    final witnesses = state.contradictions.buildFinalWitnesses();
    throw InconsistentGraphException(ConsistencyResult.inconsistent(witnesses));
  }

  if (regime == EntailmentRegime.simple || regime == EntailmentRegime.d) {
    return <Triple>{};
  }

  Set<Triple>? emptyTautologies;
  if (!emitAxiomaticTriples) {
    emptyTautologies = _computeEmptyGraphTautologies(
      regime: regime,
      recognizedDatatypes: recognizedDatatypes,
      recognizedByIri: recognizedByIri,
      observedContainerIris: state.observedContainerIris,
      maxDerivedTuples: maxDerivedTuples,
    );
  }

  final delta = <Triple>{};
  final store = state.store;
  final termDict = state.termDict;
  for (var r = 0; r < store.length; r++) {
    final triple = termDict.tryExportLegalTriple(
      store.subjectAt(r),
      store.predicateAt(r),
      store.objectAt(r),
    );
    if (triple == null) {
      continue;
    }
    if (source.contains(triple)) {
      continue;
    }
    if (emptyTautologies != null && emptyTautologies.contains(triple)) {
      continue;
    }
    delta.add(triple);
  }
  return delta;
}

/// Computes the exact set of legal RDF 1.2 triples entailed by an empty graph
/// under [regime], [recognizedDatatypes], and [observedContainerIris].
///
/// Subtracting this set in [materializeGraphDelta] when `emitAxiomaticTriples`
/// is `false` strips built-in RDF/RDFS vocabulary noise (`rdf:type rdf:type
/// rdf:Property`, datatype `rdfs:subClassOf` hierarchies, etc.) while keeping
/// user-triggered vocabulary consequences (such as `:x rdf:reifies :y` deriving
/// `:y rdf:type rdfs:Proposition` via `rdfs:range`).
Set<Triple> _computeEmptyGraphTautologies({
  required EntailmentRegime regime,
  required Set<RdfDatatype> recognizedDatatypes,
  required Map<String, RdfDatatype> recognizedByIri,
  required Set<String> observedContainerIris,
  required int maxDerivedTuples,
}) {
  final emptyGraph = Graph();
  final emptyState = saturateGraph(
    graph: emptyGraph,
    regime: regime,
    recognizedDatatypes: recognizedDatatypes,
    recognizedByIri: recognizedByIri,
    useValueClassIds: false,
    shortCircuitOnContradiction: false,
    maxDerivedTuples: maxDerivedTuples,
    forcedContainerIris: observedContainerIris,
  );
  final tautologies = <Triple>{};
  final store = emptyState.store;
  final dict = emptyState.termDict;
  for (var r = 0; r < store.length; r++) {
    final triple = dict.tryExportLegalTriple(
      store.subjectAt(r),
      store.predicateAt(r),
      store.objectAt(r),
    );
    if (triple != null) {
      tautologies.add(triple);
    }
  }
  return tautologies;
}

/// Stateful per-invocation saturation driver coordinating vocabulary IDs,
/// axiom/witness seeding, iterative graph scanning, and the semi-naive fixpoint
/// loop over [store].
final class _SaturationRunner {
  final EntailmentRegime regime;
  final Set<RdfDatatype> recognizedDatatypes;
  final Map<String, RdfDatatype> recognizedByIri;
  final TermDict termDict;
  final FactStore store;
  final ContradictionSink contradictions;
  final bool useValueClassIds;

  final Set<String> observedContainerIris = <String>{};

  // Core RDF/RDFS vocabulary store IDs (`-1` when unused under `simple`/`d`).
  late final int _rdfTypeId;
  late final int _rdfPropertyId;
  late final int _rdfsDomainId;
  late final int _rdfsRangeId;
  late final int _rdfsResourceId;
  late final int _rdfsLiteralId;
  late final int _rdfsDatatypeId;
  late final int _rdfsClassId;
  late final int _rdfsSubClassOfId;
  late final int _rdfsSubPropertyOfId;
  late final int _rdfsPropositionId;
  late final int _rdfsMemberId;
  late final int _rdfsContainerMembershipPropertyId;

  // Datatype store-ID & valueClassId lookup tables (`rdf` and `rdfs`).
  final Map<int, RdfDatatype> _datatypeByValId = <int, RdfDatatype>{};
  final Map<int, RdfDatatype> _datatypeByStoreId = <int, RdfDatatype>{};
  final Map<RdfDatatype, int> _storeIdByDatatype = <RdfDatatype, int>{};

  /// Precomputed value-space supertypes (`V(d1) ⊆ V(d2)`, `d1 != d2`) mapped to
  /// their store IDs so extensional datatype propagation (`x rdf:type d1 => x
  /// rdf:type d2`) runs without repeated `isValueSpaceSubsetOf` checks.
  final Map<RdfDatatype, List<int>> _strictSuperDatatypeStoreIds =
      <RdfDatatype, List<int>>{};

  /// Reusable scratch buffer for `FactStore.collect*` calls inside
  /// [_runFixpoint]. Copying index chains into [_scratch] before calling
  /// `store.add` prevents iterator invalidation if `store.add` triggers a
  /// bucket rehash mid-rule.
  final List<int> _scratch = <int>[];

  _SaturationRunner({
    required this.regime,
    required this.recognizedDatatypes,
    required this.recognizedByIri,
    required this.termDict,
    required this.store,
    required this.contradictions,
    required this.useValueClassIds,
  }) {
    _initVocabularyAndDatatypes();
  }

  /// Interns [term] into the active store ID space (`valueClassId` or syntactic
  /// `termId`).
  int _idOf(RdfTerm term) => useValueClassIds
      ? termDict.internValueClass(term)
      : termDict.internTerm(term);

  /// Maps an ID stored in [store] to its canonical `valueClassId`.
  int _valOfStoreId(int storeId) =>
      useValueClassIds ? storeId : termDict.valueClassOfTerm(storeId);

  /// Pre-interns core `rdf:*` / `rdfs:*` vocabulary IRIs and builds datatype
  /// value-space subset adjacency lists for `rdf` and `rdfs` regimes.
  void _initVocabularyAndDatatypes() {
    if (regime == EntailmentRegime.simple || regime == EntailmentRegime.d) {
      _rdfTypeId = -1;
      _rdfPropertyId = -1;
      _rdfsDomainId = -1;
      _rdfsRangeId = -1;
      _rdfsResourceId = -1;
      _rdfsLiteralId = -1;
      _rdfsDatatypeId = -1;
      _rdfsClassId = -1;
      _rdfsSubClassOfId = -1;
      _rdfsSubPropertyOfId = -1;
      _rdfsPropositionId = -1;
      _rdfsMemberId = -1;
      _rdfsContainerMembershipPropertyId = -1;
      return;
    }

    _rdfTypeId = _idOf(Rdf.type);
    _rdfPropertyId = _idOf(Rdf.property);

    if (regime == EntailmentRegime.rdfs) {
      _rdfsDomainId = _idOf(Rdfs.domain);
      _rdfsRangeId = _idOf(Rdfs.range);
      _rdfsResourceId = _idOf(Rdfs.resource);
      _rdfsLiteralId = _idOf(Rdfs.literal);
      _rdfsDatatypeId = _idOf(Rdfs.datatype);
      _rdfsClassId = _idOf(Rdfs.rdfsClass);
      _rdfsSubClassOfId = _idOf(Rdfs.subClassOf);
      _rdfsSubPropertyOfId = _idOf(Rdfs.subPropertyOf);
      _rdfsPropositionId = _idOf(Rdfs.proposition);
      _rdfsMemberId = _idOf(Rdfs.member);
      _rdfsContainerMembershipPropertyId = _idOf(
        Rdfs.containerMembershipProperty,
      );
    } else {
      _rdfsDomainId = -1;
      _rdfsRangeId = -1;
      _rdfsResourceId = -1;
      _rdfsLiteralId = -1;
      _rdfsDatatypeId = -1;
      _rdfsClassId = -1;
      _rdfsSubClassOfId = -1;
      _rdfsSubPropertyOfId = -1;
      _rdfsPropositionId = -1;
      _rdfsMemberId = -1;
      _rdfsContainerMembershipPropertyId = -1;
    }

    final dtList = recognizedDatatypes.toList(growable: false);
    for (var i = 0; i < dtList.length; i++) {
      final dt = dtList[i];
      final iriTerm = dt.iriTerm;
      final tId = termDict.internTerm(iriTerm);
      final vId = termDict.valueClassOfTerm(tId);
      final sId = useValueClassIds ? vId : tId;
      _datatypeByValId[vId] = dt;
      _datatypeByStoreId[sId] = dt;
      _storeIdByDatatype[dt] = sId;
    }

    for (var i = 0; i < dtList.length; i++) {
      final d1 = dtList[i];
      final supers = <int>[];
      for (var j = 0; j < dtList.length; j++) {
        if (i == j) {
          continue;
        }
        final d2 = dtList[j];
        if (d1.isValueSpaceSubsetOf(d2)) {
          supers.add(_storeIdByDatatype[d2]!);
        }
      }
      _strictSuperDatatypeStoreIds[d1] = supers;
    }
  }

  /// Seeds vocabulary axioms, scans [graph] for asserted triples and appearing
  /// subterms, and saturates [store] to fixpoint.
  void saturatePremise(Graph graph, {Set<String>? forcedContainerIris}) {
    if (regime == EntailmentRegime.rdf || regime == EntailmentRegime.rdfs) {
      _seedStaticAxiomsAndWitnesses();
    }

    if (forcedContainerIris != null) {
      for (final iriStr in forcedContainerIris) {
        _seedContainerMembershipIri(IriTerm.parse(iriStr));
      }
    }

    _scanAndSeedPremiseGraph(graph);
    if (contradictions.shouldStop) {
      return;
    }

    // Under RDFS, when neither the graph nor forcedContainerIris contained any
    // `rdf:_n` IRI, fall back to `rdf:_1` per W3C RDF 1.2 Semantics Appendix A
    // step 3 so `rdfs:ContainerMembershipProperty` is non-empty.
    if (regime == EntailmentRegime.rdfs && observedContainerIris.isEmpty) {
      _seedContainerMembershipIri(Rdf.li(1));
    }

    _runFixpoint(0, checkContradictions: true);
  }

  /// Seeds the finite static RDF/RDFS axiomatic triple tables and non-exportable
  /// existential witnesses (`rdfD1a` and `rdfs14a`) with `isDerived: false` so
  /// baseline vocabulary axioms do not consume caller `maxDerivedTuples` quota.
  void _seedStaticAxiomsAndWitnesses() {
    // 1. 9 normative §8 RDF axiomatic triples (excluding `rdf:_n` family).
    for (final (s, p, o) in _kRdfStaticAxioms) {
      store.addSeed(_idOf(s), _idOf(p), _idOf(o));
    }

    // 2. Non-exportable `rdfD1a` existential witnesses: `(_:w_d, rdf:type, d)`.
    final decimalDts = <RdfDatatype>[];
    final durationDts = <RdfDatatype>[];
    for (final dt in recognizedDatatypes) {
      final (wTermId, wValId) = termDict.allocateWitness(dt.iriTerm);
      contradictions.rdfD1aWitnessDatatypes[wValId] = <RdfDatatype>[dt];
      final wStoreId = useValueClassIds ? wValId : wTermId;
      store.addSeed(wStoreId, _rdfTypeId, _storeIdByDatatype[dt]!);

      switch (dt.xsdPrimitiveSpace) {
        case XsdPrimitiveSpace.decimal:
          decimalDts.add(dt);
        case XsdPrimitiveSpace.duration:
          durationDts.add(dt);
        case null || _:
          break;
      }
    }

    // 2b. Non-exportable existential intersection witnesses for overlapping
    // non-subset datatype families (`decimal` intervals via `{-1, 0, 1}` and
    // `duration` subtypes via `PT0S`), decoded via `recognizedDatatypes`
    // without importing `XsdDatatypes.*` so tree-shaking is preserved.
    if (decimalDts.length >= 2) {
      decimalDts.sort((a, b) => a.iri.compareTo(b.iri));
      _seedCanonicalIntersectionProbes(decimalDts, const <String>[
        '-1',
        '0',
        '1',
      ]);
    }
    if (durationDts.length >= 2) {
      durationDts.sort((a, b) => a.iri.compareTo(b.iri));
      _seedFirstMatchingIntersectionProbe(durationDts, const <String>[
        'P0M',
        'PT0S',
      ]);
    }

    if (regime == EntailmentRegime.rdfs) {
      // 3. 41 normative §9 RDFS axiomatic triples (excluding `rdf:_n` family
      // and informative legacy `rdf:XMLLiteral` / `rdf:HTML` triples).
      for (final (s, p, o) in _kRdfsStaticAxioms) {
        store.addSeed(_idOf(s), _idOf(p), _idOf(o));
      }

      // 4. `rdfs1`: `(d, rdf:type, rdfs:Datatype)` for each `d ∈ D`.
      for (final dt in recognizedDatatypes) {
        store.addSeed(_storeIdByDatatype[dt]!, _rdfTypeId, _rdfsDatatypeId);
      }

      // 5. Non-exportable `rdfs14a` existential proposition witness:
      // `(_:w_prop, rdf:type, rdfs:Proposition)`.
      final (wPropTermId, wPropValId) = termDict.allocateWitness(
        Rdfs.proposition,
      );
      final wPropStoreId = useValueClassIds ? wPropValId : wPropTermId;
      store.addSeed(wPropStoreId, _rdfTypeId, _rdfsPropositionId);
    }
  }

  /// Seeds one non-exportable witness per lexical probe in [probes] shared by
  /// `>= 2` descriptors in [familyDts].
  void _seedCanonicalIntersectionProbes(
    List<RdfDatatype> familyDts,
    List<String> probes,
  ) {
    for (var i = 0; i < probes.length; i++) {
      _seedSingleIntersectionProbe(familyDts, probes[i]);
    }
  }

  /// Seeds at most one shared witness for the first probe in [probes] decoded
  /// cleanly within [familyDts] (stopping once one zero-duration witness exists).
  void _seedFirstMatchingIntersectionProbe(
    List<RdfDatatype> familyDts,
    List<String> probes,
  ) {
    for (var i = 0; i < probes.length; i++) {
      if (_seedSingleIntersectionProbe(familyDts, probes[i])) {
        return;
      }
    }
  }

  bool _seedSingleIntersectionProbe(List<RdfDatatype> familyDts, String probe) {
    Object? vk;
    for (var i = 0; i < familyDts.length; i++) {
      vk = familyDts[i].tryDecodeLexicalValueKey(probe);
      if (vk != null) {
        break;
      }
    }
    if (vk == null) {
      return false;
    }

    final matching = <RdfDatatype>[];
    for (var i = 0; i < familyDts.length; i++) {
      final dt = familyDts[i];
      if (dt.containsValueKey(vk)) {
        matching.add(dt);
      }
    }
    if (matching.length < 2) {
      return false;
    }

    final (wTermId, wValId) = termDict.allocateWitness(matching.first.iriTerm);
    contradictions.rdfD1aWitnessDatatypes[wValId] = matching;
    final wStoreId = useValueClassIds ? wValId : wTermId;
    for (var i = 0; i < matching.length; i++) {
      store.addSeed(wStoreId, _rdfTypeId, _storeIdByDatatype[matching[i]]!);
    }
    return true;
  }

  /// Seeds the finite slice of the infinite `rdf:_1, rdf:_2, ...` axiomatic
  /// family for a single observed [containerIri] (`rdf:Property` under RDF;
  /// plus `rdfs:ContainerMembershipProperty`, `rdfs:domain`, and `rdfs:range`
  /// under RDFS).
  void _seedContainerMembershipIri(IriTerm containerIri) {
    if (!observedContainerIris.add(containerIri.value)) {
      return;
    }
    final cId = _idOf(containerIri);
    if (regime == EntailmentRegime.rdf || regime == EntailmentRegime.rdfs) {
      store.addSeed(cId, _rdfTypeId, _rdfPropertyId);
    }
    if (regime == EntailmentRegime.rdfs) {
      store.addSeed(cId, _rdfTypeId, _rdfsContainerMembershipPropertyId);
      store.addSeed(cId, _rdfsDomainId, _rdfsResourceId);
      store.addSeed(cId, _rdfsRangeId, _rdfsResourceId);
    }
  }

  /// Seeds container membership axioms if [term] is an `rdf:_n` (`n >= 1`) IRI.
  void _maybeSeedContainerTerm(RdfTerm term) {
    if (term is IriTerm && isRdfContainerMembershipIri(term.value)) {
      _seedContainerMembershipIri(term);
    }
  }

  /// Scans every asserted triple in [graph] AND every subterm appearing inside
  /// nested quoted [TripleTerm]s iteratively (`O(1)` call-stack space).
  ///
  /// Per W3C RDF 1.2 Semantics §§5, 7, 8, 9, and Appendix A, "appears-in" rules
  /// (`rdf:_n` axiom slicing, ill-typed literal checks, `GrdfD1`, `rdfD2`,
  /// `rdfs4a`/`rdfs4b`, and bounded `Grdfs14`) apply even to unasserted terms
  /// nested inside quoted [TripleTerm] objects—whereas domain/range/subProperty
  /// rules in [_runFixpoint] fire only on asserted/derived top-level tuples.
  void _scanAndSeedPremiseGraph(Graph graph) {
    final isRdfOrRdfs =
        regime == EntailmentRegime.rdf || regime == EntailmentRegime.rdfs;
    final isRdfs = regime == EntailmentRegime.rdfs;

    for (final enclosingTriple in graph.triples) {
      // Seed the asserted top-level triple (`isDerived: false`).
      final topS = _idOf(enclosingTriple.subject);
      final topP = _idOf(enclosingTriple.predicate);
      final topO = _idOf(enclosingTriple.object);
      store.addSeed(topS, topP, topO);

      // Walk the asserted triple and any nested TripleTerms iteratively along
      // `.object` (`subject` is `RdfSubject` and `predicate` is `IriTerm`).
      var current = enclosingTriple;
      while (true) {
        final s = current.subject;
        final p = current.predicate;
        final o = current.object;

        if (isRdfOrRdfs) {
          _maybeSeedContainerTerm(s);
          _maybeSeedContainerTerm(p);
          _maybeSeedContainerTerm(o);
        }

        // Check literal lexical validity across ALL regimes (`simple` has
        // `recognizedByIri.isEmpty`).
        var objectIsIllTyped = false;
        if (o is Literal && recognizedByIri.isNotEmpty) {
          final dt = recognizedByIri[o.datatype.value];
          if (dt != null) {
            final litTermId = termDict.internTerm(o);
            if (termDict.isIllTypedTerm(litTermId)) {
              objectIsIllTyped = true;
              contradictions.recordIllTypedLiteral(
                litTermId,
                o,
                dt,
                enclosingTriple,
              );
              if (contradictions.shouldStop) {
                return;
              }
            } else if (isRdfOrRdfs) {
              // `GrdfD1`: assert `(lit, rdf:type, d)` + all `d2` containing `vk`.
              final litValId = termDict.valueClassOfTerm(litTermId);
              final litStoreId = useValueClassIds ? litValId : litTermId;
              final vk = termDict.valueKeyOfValueClass(litValId)!;
              store.add(litStoreId, _rdfTypeId, _storeIdByDatatype[dt]!);
              for (final d2 in recognizedDatatypes) {
                if (!identical(d2, dt) &&
                    d2.iri != dt.iri &&
                    d2.containsValueKey(vk)) {
                  store.add(litStoreId, _rdfTypeId, _storeIdByDatatype[d2]!);
                }
              }
            }
          }
        }

        if (isRdfOrRdfs) {
          // `rdfD2`: `(p, rdf:type, rdf:Property)` for appearing predicate `p`.
          store.add(_idOf(p), _rdfTypeId, _rdfPropertyId);
        }

        if (isRdfs) {
          // `rdfs4a` & `rdfs4b`: `(x, rdf:type, rdfs:Resource)`.
          store.add(_idOf(s), _rdfTypeId, _rdfsResourceId);
          store.add(_idOf(p), _rdfTypeId, _rdfsResourceId);
          if (!objectIsIllTyped) {
            store.add(_idOf(o), _rdfTypeId, _rdfsResourceId);
          }

          // Bounded `Grdfs14`: occurring `TripleTerm` is typed `rdfs:Proposition`.
          if (o is TripleTerm) {
            store.add(_idOf(o), _rdfTypeId, _rdfsPropositionId);
          }
        }

        if (o is TripleTerm) {
          current = o.triple;
          continue;
        }
        break;
      }
    }
  }

  /// Extends an already-saturated premise closure with vocabulary consequences
  /// for ground terms mentioned in [conclusion] (`E`) that did not appear in the
  /// premise (`S`).
  ///
  /// For example, `{}` RDFS-entails `:unseen rdf:type rdfs:Resource`,
  /// `rdf:_99 rdfs:subPropertyOf rdfs:member`, and `"42"^^xsd:integer rdf:type
  /// rdfs:Literal` even though none of those terms occurred in `{}`.
  ///
  /// Three deliberate omissions preserve soundness:
  /// 1. `rdfD2` (`p rdf:type rdf:Property`) is **never** asserted on predicates
  ///    from `E`, because appearing as a predicate in the query does not make
  ///    an arbitrary IRI a property in models of `S`.
  /// 2. `rdfs4` is **never** asserted on `BlankNode`s from `E`, because query
  ///    blank nodes are existential variables matched by `homomorphism.dart`.
  /// 3. `rdfs4` is **never** asserted on unrecognized `Literal`s from `E`,
  ///    because `IL` in W3C RDF 1.2 Semantics §5 is a partial mapping on
  ///    literals, so unseen unrecognized literals in `E` need not denote in
  ///    models of `S` (preserving §3 monotonicity across `D ⊂ D'`).
  void appendConclusionGroundSeeds(Graph conclusion) {
    if (regime != EntailmentRegime.rdf && regime != EntailmentRegime.rdfs) {
      return;
    }
    final isRdfs = regime == EntailmentRegime.rdfs;
    final deltaStart = store.length;
    final groundTripleTermsInE = <TripleTerm>[];

    for (final triple in conclusion.triples) {
      var current = triple;
      while (true) {
        final s = current.subject;
        final p = current.predicate;
        final o = current.object;

        _maybeSeedContainerTerm(s);
        _maybeSeedContainerTerm(p);
        _maybeSeedContainerTerm(o);

        // `rdfs4` on ground `IriTerm`s in `E` (never `BlankNode`s, never
        // unrecognized `Literal`s, and never `rdfD2` on `E` predicates!).
        if (isRdfs) {
          if (s is IriTerm) {
            store.add(_idOf(s), _rdfTypeId, _rdfsResourceId);
          }
          store.add(_idOf(p), _rdfTypeId, _rdfsResourceId);
          if (o is IriTerm) {
            store.add(_idOf(o), _rdfTypeId, _rdfsResourceId);
          }
        }

        // `GrdfD1` (and `rdfs4` when RDFS) on well-typed recognized `Literal`s
        // in `E`.
        if (o is Literal && recognizedByIri.isNotEmpty) {
          final dt = recognizedByIri[o.datatype.value];
          if (dt != null) {
            final litTermId = termDict.internTerm(o);
            if (!termDict.isIllTypedTerm(litTermId)) {
              final litValId = termDict.valueClassOfTerm(litTermId);
              final litStoreId = useValueClassIds ? litValId : litTermId;
              final vk = termDict.valueKeyOfValueClass(litValId)!;
              if (isRdfs) {
                store.add(litStoreId, _rdfTypeId, _rdfsResourceId);
              }
              store.add(litStoreId, _rdfTypeId, _storeIdByDatatype[dt]!);
              for (final d2 in recognizedDatatypes) {
                if (!identical(d2, dt) &&
                    d2.iri != dt.iri &&
                    d2.containsValueKey(vk)) {
                  store.add(litStoreId, _rdfTypeId, _storeIdByDatatype[d2]!);
                }
              }
            }
          }
        }

        if (o is TripleTerm) {
          if (isRdfs && o.isGround) {
            groundTripleTermsInE.add(o);
          }
          current = o.triple;
          continue;
        }
        break;
      }
    }

    // Run fixpoint on container/literal/resource seeds first (so newly seeded
    // `rdf:_n` container properties acquire all RDFS consequences), then apply
    // bounded `Grdfs14` bottom-up across ground TripleTerms in `E` (inner
    // TripleTerms are appended after outer ones and therefore evaluated first)
    // requiring all three antecedents: `(s, rdf:type, rdfs:Resource)`,
    // `(p, rdf:type, rdf:Property)`, and `(o, rdf:type, rdfs:Resource)`.
    if (store.length > deltaStart) {
      _runFixpoint(deltaStart, checkContradictions: false);
    }

    if (isRdfs && groundTripleTermsInE.isNotEmpty) {
      final propDeltaStart = store.length;
      for (var i = groundTripleTermsInE.length - 1; i >= 0; i--) {
        final tt = groundTripleTermsInE[i];
        final sId = _idOf(tt.subject);
        final pId = _idOf(tt.predicate);
        final oId = _idOf(tt.object);
        if (store.contains(sId, _rdfTypeId, _rdfsResourceId) &&
            store.contains(pId, _rdfTypeId, _rdfPropertyId) &&
            store.contains(oId, _rdfTypeId, _rdfsResourceId)) {
          final ttId = _idOf(tt);
          store.add(ttId, _rdfTypeId, _rdfsPropositionId);
          store.add(ttId, _rdfTypeId, _rdfsResourceId);
        }
      }
      if (store.length > propDeltaStart) {
        _runFixpoint(propDeltaStart, checkContradictions: false);
      }
    }
  }

  /// Runs semi-naive forward-chaining saturation over [store] starting at row
  /// [initialDeltaStart] until no new generalized tuples are derived.
  ///
  /// Because [FactStore] is an append-only log (`0 .. store.length - 1`), each
  /// iteration processes the half-open frontier `[deltaStart, deltaEnd)` and
  /// appends newly derived tuples at `>= deltaEnd`, which become the next
  /// iteration's frontier—requiring zero separate worklist allocations.
  ///
  /// Binary schema joins (`rdfs2`, `rdfs3`, `rdfs5`, `rdfs7`, `rdfs9`,
  /// `rdfs11`) fire symmetrically on both sides of the join (when an instance
  /// tuple `(s, p, o)` arrives AND when a schema tuple `(p, rdfs:domain, c)`
  /// arrives), ensuring derivation order independence.
  void _runFixpoint(
    int initialDeltaStart, {
    required bool checkContradictions,
  }) {
    if (regime == EntailmentRegime.simple || regime == EntailmentRegime.d) {
      return;
    }

    final isRdfs = regime == EntailmentRegime.rdfs;
    var deltaStart = initialDeltaStart;

    while (deltaStart < store.length) {
      final deltaEnd = store.length;
      for (var row = deltaStart; row < deltaEnd; row++) {
        final s = store.subjectAt(row);
        final p = store.predicateAt(row);
        final o = store.objectAt(row);

        // 1. Contradiction evaluation keyed by canonical `valueClassId`.
        if (checkContradictions) {
          if (p == _rdfTypeId) {
            final dt = _datatypeByValId[_valOfStoreId(o)];
            if (dt != null) {
              contradictions.checkDatatypeMembership(_valOfStoreId(s), dt);
              if (contradictions.shouldStop) {
                return;
              }
            }
          } else if (isRdfs && p == _rdfsSubClassOfId) {
            final subDt = _datatypeByValId[_valOfStoreId(s)];
            final superDt = _datatypeByValId[_valOfStoreId(o)];
            if (subDt != null && superDt != null) {
              contradictions.checkSubClassOf(subDt, superDt);
              if (contradictions.shouldStop) {
                return;
              }
            }
          }
        }

        // 2. Syntactic sibling subject propagation (`materialize` mode):
        // When `useValueClassIds` is `false`, if `"01"^^xsd:integer` and
        // `"1"^^xsd:integer` (or two transparent `TripleTerm`s wrapping them)
        // both appear in the graph, any property derived for one syntactic
        // representation holds for its value-equivalent siblings as well.
        if (!useValueClassIds) {
          final sVal = termDict.valueClassOfTerm(s);
          final siblings = termDict.memberTermIdsOfValueClass(sVal);
          if (siblings.length > 1) {
            for (var i = 0; i < siblings.length; i++) {
              final sib = siblings[i];
              if (sib != s) {
                store.add(sib, p, o);
              }
            }
          }
        }

        // 3. Extensional datatype value-space subset propagation (`rdf` &
        // `rdfs`): `s rdf:type d1` and `V(d1) ⊆ V(d2)` => `s rdf:type d2`
        // (for example, `_:x rdf:type xsd:byte` => `_:x rdf:type xsd:integer`).
        if (p == _rdfTypeId) {
          final d1 = _datatypeByStoreId[o];
          if (d1 != null) {
            final supers = _strictSuperDatatypeStoreIds[d1]!;
            for (var i = 0; i < supers.length; i++) {
              store.add(s, _rdfTypeId, supers[i]);
            }
          }
        }

        if (!isRdfs) {
          continue;
        }

        // 4. W3C RDF 1.2 Semantics §9.2.1 RDFS entailment patterns.
        //
        // 4a. Instance-side join triggers for `(s, p, o)` against existing
        // schema triples on predicate `p`:
        // * `rdfs2`: `(p, rdfs:domain, c)` + `(s, p, o)` => `(s, rdf:type, c)`
        _scratch.clear();
        store.collectObjects(_rdfsDomainId, p, _scratch);
        for (var i = 0; i < _scratch.length; i++) {
          store.add(s, _rdfTypeId, _scratch[i]);
        }

        // * `rdfs3`: `(p, rdfs:range, c)` + `(s, p, o)` => `(o, rdf:type, c)`
        _scratch.clear();
        store.collectObjects(_rdfsRangeId, p, _scratch);
        for (var i = 0; i < _scratch.length; i++) {
          store.add(o, _rdfTypeId, _scratch[i]);
        }

        // * `rdfs7`: `(p, rdfs:subPropertyOf, q)` + `(s, p, o)` => `(s, q, o)`
        _scratch.clear();
        store.collectObjects(_rdfsSubPropertyOfId, p, _scratch);
        for (var i = 0; i < _scratch.length; i++) {
          final superProp = _scratch[i];
          if (superProp != p) {
            store.add(s, superProp, o);
          }
        }

        // 4b. Schema-side join & unary triggers when `p` itself is an RDFS
        // schema predicate:
        if (p == _rdfsDomainId) {
          // `rdfs2` (schema side): `(s, rdfs:domain, o)` + `(u, s, v)` =>
          // `(u, rdf:type, o)`
          _scratch.clear();
          store.collectRowsWithPredicate(s, _scratch);
          for (var i = 0; i < _scratch.length; i++) {
            store.add(store.subjectAt(_scratch[i]), _rdfTypeId, o);
          }
        } else if (p == _rdfsRangeId) {
          // `rdfs3` (schema side): `(s, rdfs:range, o)` + `(u, s, v)` =>
          // `(v, rdf:type, o)`
          _scratch.clear();
          store.collectRowsWithPredicate(s, _scratch);
          for (var i = 0; i < _scratch.length; i++) {
            store.add(store.objectAt(_scratch[i]), _rdfTypeId, o);
          }
        } else if (p == _rdfsSubPropertyOfId) {
          // `rdfs5` (right & left transitivity):
          // `(s, subPropertyOf, o)` + `(o, subPropertyOf, x)` => `(s, subPropertyOf, x)`
          // `(x, subPropertyOf, s)` + `(s, subPropertyOf, o)` => `(x, subPropertyOf, o)`
          _scratch.clear();
          store.collectObjects(_rdfsSubPropertyOfId, o, _scratch);
          for (var i = 0; i < _scratch.length; i++) {
            store.add(s, _rdfsSubPropertyOfId, _scratch[i]);
          }

          _scratch.clear();
          store.collectSubjects(_rdfsSubPropertyOfId, s, _scratch);
          for (var i = 0; i < _scratch.length; i++) {
            store.add(_scratch[i], _rdfsSubPropertyOfId, o);
          }

          // `rdfs7` (schema side): `(s, rdfs:subPropertyOf, o)` + `(u, s, v)`
          // => `(u, o, v)`
          if (s != o) {
            _scratch.clear();
            store.collectRowsWithPredicate(s, _scratch);
            for (var i = 0; i < _scratch.length; i++) {
              final r = _scratch[i];
              store.add(store.subjectAt(r), o, store.objectAt(r));
            }
          }
        } else if (p == _rdfsSubClassOfId) {
          // `rdfs9` (schema side): `(s, rdfs:subClassOf, o)` + `(v, rdf:type, s)`
          // => `(v, rdf:type, o)`
          if (s != o) {
            _scratch.clear();
            store.collectSubjects(_rdfTypeId, s, _scratch);
            for (var i = 0; i < _scratch.length; i++) {
              store.add(_scratch[i], _rdfTypeId, o);
            }
          }

          // `rdfs11` (right & left transitivity):
          // `(s, subClassOf, o)` + `(o, subClassOf, x)` => `(s, subClassOf, x)`
          // `(x, subClassOf, s)` + `(s, subClassOf, o)` => `(x, subClassOf, o)`
          _scratch.clear();
          store.collectObjects(_rdfsSubClassOfId, o, _scratch);
          for (var i = 0; i < _scratch.length; i++) {
            store.add(s, _rdfsSubClassOfId, _scratch[i]);
          }

          _scratch.clear();
          store.collectSubjects(_rdfsSubClassOfId, s, _scratch);
          for (var i = 0; i < _scratch.length; i++) {
            store.add(_scratch[i], _rdfsSubClassOfId, o);
          }
        } else if (p == _rdfTypeId) {
          // `rdfs9` (instance side): `(s, rdf:type, o)` + `(o, rdfs:subClassOf, x)`
          // => `(s, rdf:type, x)`
          _scratch.clear();
          store.collectObjects(_rdfsSubClassOfId, o, _scratch);
          for (var i = 0; i < _scratch.length; i++) {
            store.add(s, _rdfTypeId, _scratch[i]);
          }

          // Unary `rdf:type` RDFS rules:
          // * `rdfs6`: `(s, rdf:type, rdf:Property)` => `(s, rdfs:subPropertyOf, s)`
          // * `rdfs8`: `(s, rdf:type, rdfs:Class)` => `(s, rdfs:subClassOf, rdfs:Resource)`
          // * `rdfs10`: `(s, rdf:type, rdfs:Class)` => `(s, rdfs:subClassOf, s)`
          // * `rdfs12`: `(s, rdf:type, rdfs:ContainerMembershipProperty)` =>
          //             `(s, rdfs:subPropertyOf, rdfs:member)`
          // * `rdfs13`: `(s, rdf:type, rdfs:Datatype)` => `(s, rdfs:subClassOf, rdfs:Literal)`
          if (o == _rdfPropertyId) {
            store.add(s, _rdfsSubPropertyOfId, s);
          } else if (o == _rdfsClassId) {
            store.add(s, _rdfsSubClassOfId, _rdfsResourceId);
            store.add(s, _rdfsSubClassOfId, s);
          } else if (o == _rdfsContainerMembershipPropertyId) {
            store.add(s, _rdfsSubPropertyOfId, _rdfsMemberId);
          } else if (o == _rdfsDatatypeId) {
            store.add(s, _rdfsSubClassOfId, _rdfsLiteralId);
          }
        }
      }

      deltaStart = deltaEnd;
    }
  }
}

/// Exact 9 non-container axiomatic triples from W3C RDF 1.2 Semantics §8.
final List<(IriTerm, IriTerm, IriTerm)> kRdfStaticAxiomaticTriples =
    _kRdfStaticAxioms;

final List<(IriTerm, IriTerm, IriTerm)> _kRdfStaticAxioms =
    <(IriTerm, IriTerm, IriTerm)>[
      (Rdf.type, Rdf.type, Rdf.property),
      (Rdf.subject, Rdf.type, Rdf.property),
      (Rdf.predicate, Rdf.type, Rdf.property),
      (Rdf.object, Rdf.type, Rdf.property),
      (Rdf.reifies, Rdf.type, Rdf.property),
      (Rdf.first, Rdf.type, Rdf.property),
      (Rdf.rest, Rdf.type, Rdf.property),
      (Rdf.value, Rdf.type, Rdf.property),
      (Rdf.nil, Rdf.type, Rdf.list),
    ];

/// Exact 41 non-container axiomatic triples from W3C RDF 1.2 Semantics §9
/// (excluding informative legacy `rdf:XMLLiteral` / `rdf:HTML` triples).
final List<(IriTerm, IriTerm, IriTerm)> kRdfsStaticAxiomaticTriples =
    _kRdfsStaticAxioms;

final List<(IriTerm, IriTerm, IriTerm)> _kRdfsStaticAxioms =
    <(IriTerm, IriTerm, IriTerm)>[
      // 17 rdfs:domain axioms
      (Rdf.type, Rdfs.domain, Rdfs.resource),
      (Rdf.reifies, Rdfs.domain, Rdfs.resource),
      (Rdfs.domain, Rdfs.domain, Rdf.property),
      (Rdfs.range, Rdfs.domain, Rdf.property),
      (Rdfs.subPropertyOf, Rdfs.domain, Rdf.property),
      (Rdfs.subClassOf, Rdfs.domain, Rdfs.rdfsClass),
      (Rdf.subject, Rdfs.domain, Rdf.statement),
      (Rdf.predicate, Rdfs.domain, Rdf.statement),
      (Rdf.object, Rdfs.domain, Rdf.statement),
      (Rdfs.member, Rdfs.domain, Rdfs.resource),
      (Rdf.first, Rdfs.domain, Rdf.list),
      (Rdf.rest, Rdfs.domain, Rdf.list),
      (Rdfs.seeAlso, Rdfs.domain, Rdfs.resource),
      (Rdfs.isDefinedBy, Rdfs.domain, Rdfs.resource),
      (Rdfs.comment, Rdfs.domain, Rdfs.resource),
      (Rdfs.label, Rdfs.domain, Rdfs.resource),
      (Rdf.value, Rdfs.domain, Rdfs.resource),
      // 17 rdfs:range axioms
      (Rdf.type, Rdfs.range, Rdfs.rdfsClass),
      (Rdf.reifies, Rdfs.range, Rdfs.proposition),
      (Rdfs.domain, Rdfs.range, Rdfs.rdfsClass),
      (Rdfs.range, Rdfs.range, Rdfs.rdfsClass),
      (Rdfs.subPropertyOf, Rdfs.range, Rdf.property),
      (Rdfs.subClassOf, Rdfs.range, Rdfs.rdfsClass),
      (Rdf.subject, Rdfs.range, Rdfs.resource),
      (Rdf.predicate, Rdfs.range, Rdfs.resource),
      (Rdf.object, Rdfs.range, Rdfs.resource),
      (Rdfs.member, Rdfs.range, Rdfs.resource),
      (Rdf.first, Rdfs.range, Rdfs.resource),
      (Rdf.rest, Rdfs.range, Rdf.list),
      (Rdfs.seeAlso, Rdfs.range, Rdfs.resource),
      (Rdfs.isDefinedBy, Rdfs.range, Rdfs.resource),
      (Rdfs.comment, Rdfs.range, Rdfs.literal),
      (Rdfs.label, Rdfs.range, Rdfs.literal),
      (Rdf.value, Rdfs.range, Rdfs.resource),
      // 6 rdfs:subClassOf axioms
      (Rdf.alt, Rdfs.subClassOf, Rdfs.container),
      (Rdf.bag, Rdfs.subClassOf, Rdfs.container),
      (Rdf.seq, Rdfs.subClassOf, Rdfs.container),
      (Rdfs.containerMembershipProperty, Rdfs.subClassOf, Rdf.property),
      (Rdfs.proposition, Rdfs.subClassOf, Rdfs.resource),
      (Rdfs.datatype, Rdfs.subClassOf, Rdfs.rdfsClass),
      // 1 rdfs:subPropertyOf axiom
      (Rdfs.isDefinedBy, Rdfs.subPropertyOf, Rdfs.seeAlso),
    ];
