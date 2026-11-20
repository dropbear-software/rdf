import 'package:xsd/xsd.dart';

import '../graph.dart';
import '../model.dart';
import 'datatype_descriptor.dart';
import 'homomorphism.dart';
import 'reasoner_types.dart';
import 'saturation.dart';

/// Immutable W3C RDF 1.1 and RDF 1.2 entailment and RDFS reasoning engine
/// supporting consistency checking ([isConsistent], [checkConsistency]),
/// entailment evaluation ([entails]), and delta-only legal-RDF materialization
/// ([materialize], [materializeInto]).
final class RdfReasoner {
  /// Active W3C entailment regime.
  final EntailmentRegime regime;

  /// Unmodifiable set of datatypes recognized (`D`) by this reasoner.
  final Set<RdfDatatype> recognizedDatatypes;

  /// Whether [materialize] and [materializeInto] include empty-graph RDF/RDFS
  /// vocabulary tautologies (`false` by default; axiomatic triples are always
  /// applied internally during saturation).
  final bool emitAxiomaticTriples;

  /// Maximum number of derived internal tuples permitted during rule saturation
  /// before throwing [ReasonerComplexityException].
  final int maxDerivedTuples;

  /// Maximum number of candidate variable assignments permitted during
  /// blank-node subgraph homomorphism before throwing
  /// [ReasonerComplexityException].
  final int maxBacktrackSteps;

  final Map<String, RdfDatatype> _recognizedByIri;

  /// W3C Simple entailment (`D = {}`) evaluating structural blank-node subgraph
  /// homomorphism (including blank nodes nested inside RDF 1.2 [TripleTerm]s).
  const RdfReasoner.simple({this.maxBacktrackSteps = 100000})
    : assert(maxBacktrackSteps >= 0),
      regime = EntailmentRegime.simple,
      recognizedDatatypes = const <RdfDatatype>{},
      _recognizedByIri = const <String, RdfDatatype>{},
      emitAxiomaticTriples = false,
      maxDerivedTuples = 1000000;

  RdfReasoner._(
    this._recognizedByIri, {
    required this.regime,
    required this.recognizedDatatypes,
    required this.emitAxiomaticTriples,
    required this.maxDerivedTuples,
    required this.maxBacktrackSteps,
  });

  /// W3C Simple `D`-entailment over exact [datatypes] without auto-adding
  /// `xsd:string`, `rdf:langString`, or `rdf:dirLangString`, and without
  /// `rdf:*` or `rdfs:*` vocabulary rules.
  ///
  /// Throws [RangeError] if [maxBacktrackSteps] is negative, [ArgumentError] if
  /// two conflicting [RdfDatatype] descriptors share the same IRI, or
  /// [FormatException] if a custom datatype IRI is syntactically invalid.
  factory RdfReasoner.d(
    Iterable<RdfDatatype> datatypes, {
    int maxBacktrackSteps = 100000,
  }) {
    RangeError.checkNotNegative(maxBacktrackSteps, 'maxBacktrackSteps');
    final (dtSet, dtMap) = _buildDatatypeRegistry(
      baseDatatypes: const <RdfDatatype>[],
      extraDatatypes: datatypes,
    );
    return RdfReasoner._(
      dtMap,
      regime: EntailmentRegime.d,
      recognizedDatatypes: dtSet,
      emitAxiomaticTriples: false,
      maxDerivedTuples: 1000000,
      maxBacktrackSteps: maxBacktrackSteps,
    );
  }

  /// W3C RDF entailment recognizing `{xsd:string, rdf:langString,
  /// rdf:dirLangString} ∪ datatypes` per W3C RDF 1.2 Semantics §8 (preserving
  /// dead-code elimination of unreferenced `XsdDatatypes` codecs and
  /// [RdfDatatype.json] unless passed in [datatypes]).
  ///
  /// Throws [RangeError] if `maxDerivedTuples <= 0` or `maxBacktrackSteps < 0`,
  /// [ArgumentError] if conflicting [RdfDatatype] descriptors share an IRI, or
  /// [FormatException] if a custom datatype IRI is syntactically invalid.
  factory RdfReasoner.rdf({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    bool emitAxiomaticTriples = false,
    int maxDerivedTuples = 1000000,
    int maxBacktrackSteps = 100000,
  }) {
    _validatePositiveAndNonNegative(maxDerivedTuples, maxBacktrackSteps);
    final (dtSet, dtMap) = _buildDatatypeRegistry(
      baseDatatypes: <RdfDatatype>[
        RdfDatatype.xsd(XsdDatatypes.string),
        RdfDatatype.langString,
        RdfDatatype.dirLangString,
      ],
      extraDatatypes: datatypes,
    );
    return RdfReasoner._(
      dtMap,
      regime: EntailmentRegime.rdf,
      recognizedDatatypes: dtSet,
      emitAxiomaticTriples: emitAxiomaticTriples,
      maxDerivedTuples: maxDerivedTuples,
      maxBacktrackSteps: maxBacktrackSteps,
    );
  }

  /// Strict W3C RDFS entailment recognizing `{xsd:string, rdf:langString,
  /// rdf:dirLangString} ∪ datatypes` per W3C RDF 1.2 Semantics §8 (preserving
  /// dead-code elimination of unreferenced `XsdDatatypes` codecs and
  /// [RdfDatatype.json] unless passed in [datatypes]).
  ///
  /// Throws [RangeError] if `maxDerivedTuples <= 0` or `maxBacktrackSteps < 0`,
  /// [ArgumentError] if conflicting [RdfDatatype] descriptors share an IRI, or
  /// [FormatException] if a custom datatype IRI is syntactically invalid.
  factory RdfReasoner.rdfs({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    bool emitAxiomaticTriples = false,
    int maxDerivedTuples = 1000000,
    int maxBacktrackSteps = 100000,
  }) {
    _validatePositiveAndNonNegative(maxDerivedTuples, maxBacktrackSteps);
    final (dtSet, dtMap) = _buildDatatypeRegistry(
      baseDatatypes: <RdfDatatype>[
        RdfDatatype.xsd(XsdDatatypes.string),
        RdfDatatype.langString,
        RdfDatatype.dirLangString,
      ],
      extraDatatypes: datatypes,
    );
    return RdfReasoner._(
      dtMap,
      regime: EntailmentRegime.rdfs,
      recognizedDatatypes: dtSet,
      emitAxiomaticTriples: emitAxiomaticTriples,
      maxDerivedTuples: maxDerivedTuples,
      maxBacktrackSteps: maxBacktrackSteps,
    );
  }

  /// Full built-in RDFS + datatype preset recognizing all 42 built-in
  /// datatypes (all 39 `XsdDatatypes`, `rdf:langString`, `rdf:dirLangString`,
  /// and `rdf:JSON` via [RdfDatatype.json]) unioned with optional
  /// caller-supplied [datatypes].
  ///
  /// Post-`1.0.0` evolution note: adding new optional built-in datatypes to
  /// this preset will be gated to a major version bump because recognizing an
  /// additional datatype can turn previously consistent graphs containing
  /// ill-typed literals of that datatype into inconsistent graphs.
  ///
  /// Throws [RangeError] if `maxDerivedTuples <= 0` or `maxBacktrackSteps < 0`,
  /// [ArgumentError] if two conflicting [RdfDatatype] descriptors share the
  /// same IRI, or [FormatException] if a custom datatype IRI is syntactically
  /// invalid.
  factory RdfReasoner.rdfsFull({
    Iterable<RdfDatatype> datatypes = const <RdfDatatype>[],
    bool emitAxiomaticTriples = false,
    int maxDerivedTuples = 1000000,
    int maxBacktrackSteps = 100000,
  }) {
    _validatePositiveAndNonNegative(maxDerivedTuples, maxBacktrackSteps);
    final (dtSet, dtMap) = _buildDatatypeRegistry(
      baseDatatypes: <RdfDatatype>[
        RdfDatatype.langString,
        RdfDatatype.dirLangString,
        RdfDatatype.json,
        for (final xsdDt in XsdDatatypes.values) RdfDatatype.xsd(xsdDt),
      ],
      extraDatatypes: datatypes,
    );
    return RdfReasoner._(
      dtMap,
      regime: EntailmentRegime.rdfs,
      recognizedDatatypes: dtSet,
      emitAxiomaticTriples: emitAxiomaticTriples,
      maxDerivedTuples: maxDerivedTuples,
      maxBacktrackSteps: maxBacktrackSteps,
    );
  }

  /// Returns `true` if [graph] is satisfiable under [regime] and
  /// [recognizedDatatypes], halting saturation on the first detected
  /// contradiction.
  ///
  /// Throws [ReasonerComplexityException] if rule saturation exceeds
  /// [maxDerivedTuples].
  bool isConsistent(Graph graph) {
    _checkBounds();
    if (regime == EntailmentRegime.simple) {
      return true;
    }
    if (regime == EntailmentRegime.d) {
      return !containsIllTypedRecognizedLiteral(graph, _recognizedByIri);
    }
    final state = saturateGraph(
      graph: graph,
      regime: regime,
      recognizedDatatypes: recognizedDatatypes,
      recognizedByIri: _recognizedByIri,
      useValueClassIds: true,
      shortCircuitOnContradiction: true,
      maxDerivedTuples: maxDerivedTuples,
    );
    return !state.contradictions.hasContradiction;
  }

  /// Evaluates satisfiability of [graph] without throwing on contradictions,
  /// returning a [ConsistencyResult] populated with structured
  /// [InconsistencyWitness] diagnostics when inconsistent.
  ///
  /// Throws [ReasonerComplexityException] if rule saturation exceeds
  /// [maxDerivedTuples].
  ConsistencyResult checkConsistency(Graph graph) {
    _checkBounds();
    if (regime == EntailmentRegime.simple) {
      return const ConsistencyResult.consistent();
    }
    final state = saturateGraph(
      graph: graph,
      regime: regime,
      recognizedDatatypes: recognizedDatatypes,
      recognizedByIri: _recognizedByIri,
      useValueClassIds: true,
      shortCircuitOnContradiction: false,
      maxDerivedTuples: regime == EntailmentRegime.d ? null : maxDerivedTuples,
    );
    if (!state.contradictions.hasContradiction) {
      return const ConsistencyResult.consistent();
    }
    return ConsistencyResult.inconsistent(
      state.contradictions.buildFinalWitnesses(),
    );
  }

  /// Returns `true` if [premise] entails [conclusion] under [regime] and
  /// [recognizedDatatypes] per W3C RDF 1.2 Semantics.
  ///
  /// Returns `true` immediately if [premise] is inconsistent (*ex falso
  /// quodlibet*) or [conclusion] is empty, and returns `false` if [premise] is
  /// consistent while [conclusion] contains an ill-typed literal for a
  /// recognized datatype. Standardizes [conclusion] blank nodes apart from
  /// [premise].
  ///
  /// Throws [ReasonerComplexityException] if rule saturation exceeds
  /// [maxDerivedTuples] or blank-node homomorphism search exceeds
  /// [maxBacktrackSteps].
  bool entails(Graph premise, Graph conclusion) {
    _checkBounds();
    final state = saturateGraph(
      graph: premise,
      regime: regime,
      recognizedDatatypes: recognizedDatatypes,
      recognizedByIri: _recognizedByIri,
      useValueClassIds: true,
      shortCircuitOnContradiction: true,
      maxDerivedTuples:
          (regime == EntailmentRegime.simple || regime == EntailmentRegime.d)
          ? null
          : maxDerivedTuples,
    );
    if (state.contradictions.hasContradiction) {
      return true;
    }
    if (conclusion.isEmpty) {
      return true;
    }
    if (containsIllTypedRecognizedLiteral(
      conclusion,
      _recognizedByIri,
      termDict: state.termDict,
    )) {
      return false;
    }

    state.appendConclusionGroundSeeds(conclusion);

    return matchesConclusionHomomorphism(
      conclusion: conclusion,
      termDict: state.termDict,
      store: state.store,
      maxBacktrackSteps: maxBacktrackSteps,
    );
  }

  /// Computes newly inferred legal RDF 1.2 statements (`inferred \ graph`),
  /// preserving exact [BlankNode] object identity and input [Literal] lexical
  /// forms so callers can enrich [graph] via `graph.addAll(delta)` without
  /// blank-node renaming.
  ///
  /// Throws [InconsistentGraphException] (carrying [ConsistencyResult]) if
  /// [graph] is inconsistent under [regime] and [recognizedDatatypes], or
  /// [ReasonerComplexityException] if derivations exceed [maxDerivedTuples].
  Set<Triple> materialize(Graph graph) {
    _checkBounds();
    return materializeGraphDelta(
      source: graph,
      regime: regime,
      recognizedDatatypes: recognizedDatatypes,
      recognizedByIri: _recognizedByIri,
      emitAxiomaticTriples: emitAxiomaticTriples,
      maxDerivedTuples: maxDerivedTuples,
    );
  }

  /// Computes `materialize(source)` and inserts every inferred [Triple] into
  /// [target] (supporting `identical(source, target)`), returning the number of
  /// newly added statements in [target].
  ///
  /// Exception-atomic: if [source] is inconsistent or exceeds
  /// [maxDerivedTuples], throws [InconsistentGraphException] or
  /// [ReasonerComplexityException] without mutating [target].
  int materializeInto(Graph source, Graph target) {
    final delta = materialize(source);
    var added = 0;
    for (final triple in delta) {
      if (target.add(triple)) {
        added++;
      }
    }
    return added;
  }

  /// Runtime guard for [maxBacktrackSteps] on entrypoints.
  ///
  /// Non-`const` factories validate both bounds eagerly via
  /// [_validatePositiveAndNonNegative], whereas `const RdfReasoner.simple(...)`
  /// can only run an `assert` at construction time—this check ensures negative
  /// `maxBacktrackSteps` still throws [RangeError] in release / `dart2js`
  /// builds where assertions are disabled.
  void _checkBounds() {
    RangeError.checkNotNegative(maxBacktrackSteps, 'maxBacktrackSteps');
  }

  /// Validates `maxDerivedTuples > 0` and `maxBacktrackSteps >= 0` eagerly in
  /// factory constructors.
  static void _validatePositiveAndNonNegative(
    int maxDerivedTuples,
    int maxBacktrackSteps,
  ) {
    if (maxDerivedTuples <= 0) {
      throw RangeError.value(
        maxDerivedTuples,
        'maxDerivedTuples',
        'Must be strictly positive',
      );
    }
    RangeError.checkNotNegative(maxBacktrackSteps, 'maxBacktrackSteps');
  }

  /// Merges [baseDatatypes] and caller-supplied [extraDatatypes] into an
  /// unmodifiable `(Set<RdfDatatype>, Map<String, RdfDatatype>)` pair.
  ///
  /// Eagerly parses each datatype's IRI (throwing [FormatException] on invalid
  /// custom IRIs), idempotently deduplicates descriptors backed by the same
  /// codec implementation, and throws [ArgumentError] if two distinct codec
  /// implementations claim the same datatype IRI.
  static (Set<RdfDatatype>, Map<String, RdfDatatype>) _buildDatatypeRegistry({
    required Iterable<RdfDatatype> baseDatatypes,
    required Iterable<RdfDatatype> extraDatatypes,
  }) {
    final byIri = <String, RdfDatatype>{};
    final ordered = <RdfDatatype>{};

    void register(RdfDatatype dt) {
      // Eagerly validate IRI syntax via `dt.iriTerm`.
      dt.iriTerm;
      final existing = byIri[dt.iri];
      if (existing != null) {
        if (!existing.hasSameImplementationAs(dt)) {
          throw ArgumentError.value(
            dt,
            'datatypes',
            'Conflicting RdfDatatype descriptor registered for IRI <${dt.iri}>',
          );
        }
        return;
      }
      byIri[dt.iri] = dt;
      ordered.add(dt);
    }

    for (final dt in baseDatatypes) {
      register(dt);
    }
    for (final dt in extraDatatypes) {
      register(dt);
    }

    return (
      Set<RdfDatatype>.unmodifiable(ordered),
      Map<String, RdfDatatype>.unmodifiable(byIri),
    );
  }
}
