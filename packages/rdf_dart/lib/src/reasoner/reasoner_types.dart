import '../diagnostics.dart';
import '../model.dart';
import 'datatype_descriptor.dart';

/// Normative W3C RDF 1.1 and RDF 1.2 entailment regimes supported by
/// `RdfReasoner`.
enum EntailmentRegime {
  /// Structural subgraph entailment treating blank nodes as existential
  /// variables with an empty datatype map (`D = {}`).
  simple,

  /// Simple datatype (`D`) entailment interpreting recognized literal datatypes
  /// without `rdf:*` or `rdfs:*` vocabulary axioms or inference rules.
  d,

  /// RDF entailment adding `rdf:type`, `rdf:Property`, `rdf:_n` container
  /// property axioms, literal datatype typing, and datatype clash detection.
  rdf,

  /// RDFS entailment adding class and property hierarchies, `rdfs:domain`,
  /// `rdfs:range`, `rdfs:Resource`, `rdfs:Proposition`, and intensional
  /// datatype `rdfs:subClassOf` checks.
  rdfs,
}

/// Structured explanation of why an RDF `Graph` is semantically inconsistent
/// (unsatisfiable) under an [EntailmentRegime] and recognized [RdfDatatype]
/// map.
sealed class InconsistencyWitness {
  /// Creates an [InconsistencyWitness].
  const InconsistencyWitness();

  /// Bounded, log-safe diagnostic description with control and `Bidi_Control`
  /// characters escaped and `//userinfo@` authority credentials masked as
  /// `//***@`.
  String get message;

  @override
  String toString() => message;
}

/// Witness emitted when an RDF [literal] (asserted directly or nested inside a
/// quoted [TripleTerm]) has a lexical form outside the lexical space of its
/// recognized [datatype].
final class IllTypedLiteralWitness extends InconsistencyWitness {
  /// Malformed [Literal] term.
  final Literal literal;

  /// Recognized [RdfDatatype] whose lexical grammar rejected [literal].
  final RdfDatatype datatype;

  /// Top-level asserted [Triple] containing [literal] (directly or inside a
  /// nested [TripleTerm]).
  final Triple enclosingTriple;

  /// Creates an [IllTypedLiteralWitness].
  const IllTypedLiteralWitness(
    this.literal,
    this.datatype,
    this.enclosingTriple,
  );

  @override
  String get message =>
      'Ill-typed literal ${formatDiagnosticExcerpt(literal.toString())} '
      'for datatype <${formatDiagnosticExcerpt(datatype.iri)}> '
      'in triple ${formatDiagnosticExcerpt(enclosingTriple.toString())}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is IllTypedLiteralWitness &&
          literal == other.literal &&
          datatype == other.datatype &&
          enclosingTriple == other.enclosingTriple);

  @override
  int get hashCode => Object.hash(literal, datatype, enclosingTriple);
}

/// Witness emitted when a resource or literal [term] is inferred to have
/// `rdf:type` in two recognized datatypes ([firstDatatype] and
/// [secondDatatype]) whose value spaces are disjoint.
final class DisjointDatatypeClashWitness extends InconsistencyWitness {
  /// Term (or diagnostic class IRI for existential datatype/proposition
  /// witnesses) typed into disjoint value spaces.
  final RdfTerm term;

  /// First recognized [RdfDatatype].
  final RdfDatatype firstDatatype;

  /// Second recognized [RdfDatatype] disjoint from [firstDatatype].
  final RdfDatatype secondDatatype;

  /// Creates a [DisjointDatatypeClashWitness].
  const DisjointDatatypeClashWitness(
    this.term,
    this.firstDatatype,
    this.secondDatatype,
  );

  @override
  String get message =>
      'Disjoint datatype clash on ${formatDiagnosticExcerpt(term.toString())}: '
      '<${formatDiagnosticExcerpt(firstDatatype.iri)}> is disjoint with '
      '<${formatDiagnosticExcerpt(secondDatatype.iri)}>';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DisjointDatatypeClashWitness &&
          term == other.term &&
          firstDatatype == other.firstDatatype &&
          secondDatatype == other.secondDatatype);

  @override
  int get hashCode => Object.hash(term, firstDatatype, secondDatatype);
}

/// Witness emitted when a well-typed [literal] acquires an `rdf:type` assertion
/// for a non-disjoint [requiredDatatype] whose narrower value space excludes
/// [literal]'s value (for example, `"200"^^xsd:integer` typed as `xsd:byte`).
final class OutOfRangeLiteralWitness extends InconsistencyWitness {
  /// Well-typed [Literal] whose value violates [requiredDatatype].
  final Literal literal;

  /// Recognized [RdfDatatype] whose value space excludes [literal].
  final RdfDatatype requiredDatatype;

  /// Creates an [OutOfRangeLiteralWitness].
  const OutOfRangeLiteralWitness(this.literal, this.requiredDatatype);

  @override
  String get message =>
      'Literal ${formatDiagnosticExcerpt(literal.toString())} is outside '
      'the value space of <${formatDiagnosticExcerpt(requiredDatatype.iri)}>';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OutOfRangeLiteralWitness &&
          literal == other.literal &&
          requiredDatatype == other.requiredDatatype);

  @override
  int get hashCode => Object.hash(literal, requiredDatatype);
}

/// Witness emitted under RDFS entailment when `subDatatype rdfs:subClassOf
/// superDatatype` holds for recognized datatypes whose value spaces do not
/// satisfy `V(subDatatype) ⊆ V(superDatatype)`.
final class IncompatibleDatatypeSubClassWitness extends InconsistencyWitness {
  /// Subclass [RdfDatatype] in the invalid `rdfs:subClassOf` relation.
  final RdfDatatype subDatatype;

  /// Superclass [RdfDatatype] whose value space does not contain all values of
  /// [subDatatype].
  final RdfDatatype superDatatype;

  /// Creates an [IncompatibleDatatypeSubClassWitness].
  const IncompatibleDatatypeSubClassWitness(
    this.subDatatype,
    this.superDatatype,
  );

  @override
  String get message =>
      'Incompatible datatype rdfs:subClassOf assertion: value space of '
      '<${formatDiagnosticExcerpt(subDatatype.iri)}> is not a subset of '
      '<${formatDiagnosticExcerpt(superDatatype.iri)}>';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is IncompatibleDatatypeSubClassWitness &&
          subDatatype == other.subDatatype &&
          superDatatype == other.superDatatype);

  @override
  int get hashCode => Object.hash(subDatatype, superDatatype);
}

/// Result of evaluating consistency (`RdfReasoner.checkConsistency`) on an RDF
/// `Graph`.
final class ConsistencyResult {
  /// Whether the evaluated graph is satisfiable (`witnesses.isEmpty`).
  final bool isConsistent;

  /// Unmodifiable list of detected semantic contradictions (empty when
  /// [isConsistent] is `true`).
  final List<InconsistencyWitness> witnesses;

  /// Creates a satisfiable [ConsistencyResult] with zero witnesses.
  const ConsistencyResult.consistent()
    : isConsistent = true,
      witnesses = const <InconsistencyWitness>[];

  /// Creates an unsatisfiable [ConsistencyResult] wrapping [witnesses] in an
  /// unmodifiable list.
  ///
  /// Throws [ArgumentError] if [witnesses] is empty.
  ConsistencyResult.inconsistent(Iterable<InconsistencyWitness> witnesses)
    : isConsistent = false,
      witnesses = List<InconsistencyWitness>.unmodifiable(witnesses) {
    if (this.witnesses.isEmpty) {
      throw ArgumentError.value(
        witnesses,
        'witnesses',
        'Inconsistent ConsistencyResult requires at least one witness',
      );
    }
  }

  @override
  String toString() =>
      'ConsistencyResult(isConsistent: $isConsistent, '
      'witnesses: ${witnesses.length})';
}

/// Exception thrown by `RdfReasoner.materialize` and
/// `RdfReasoner.materializeInto` when the input graph is semantically
/// inconsistent.
final class InconsistentGraphException implements Exception {
  /// Structured consistency report containing the triggering
  /// [InconsistencyWitness] entries.
  final ConsistencyResult result;

  /// Creates an [InconsistentGraphException] carrying [result].
  const InconsistentGraphException(this.result);

  @override
  String toString() {
    final count = result.witnesses.length;
    if (count == 0) {
      return 'InconsistentGraphException: RDF graph is inconsistent.';
    }
    final first = result.witnesses.first.message;
    final more = count > 1 ? ' (+${count - 1} more)' : '';
    return 'InconsistentGraphException: $first$more';
  }
}

/// Exception thrown when rule saturation or blank-node subgraph homomorphism
/// exceeds configured complexity bounds.
final class ReasonerComplexityException implements Exception {
  /// Name of the breached quota (`'maxDerivedTuples'` or
  /// `'maxBacktrackSteps'`).
  final String limitName;

  /// Maximum configured budget for [limitName].
  final int maxAllowed;

  /// Observed count that breached [maxAllowed].
  final int observed;

  /// Creates a [ReasonerComplexityException].
  const ReasonerComplexityException(
    this.limitName,
    this.maxAllowed,
    this.observed,
  );

  @override
  String toString() =>
      'ReasonerComplexityException: Reasoner exceeded $limitName '
      '($observed > $maxAllowed).';
}
