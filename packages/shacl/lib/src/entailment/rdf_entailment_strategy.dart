/// W3C Semantic Web Entailment Regimes and opt-in [RdfReasoner] adapter.
///
/// Isolates `package:rdf_dart/reasoner.dart` behind the opt-in
/// `package:shacl/entailment.dart` entry point:
/// - **Supported regimes:** `{Simple, RDF, RDFS}`. Standalone `ent:D` and OWL/RIF
///   regimes fail closed with [ShaclUnsupportedProfileException] per W3C SHACL
///   1.2 Core §1.4 because SHACL Core does not standardize a datatype-map
///   declaration vocabulary for `D`-entailment.
/// - **Non-mutating zero-delta passthrough:** [RdfEntailmentStrategy.apply]
///   never mutates `context.dataGraph` and returns `context.dataGraph` directly
///   when `Simple` entailment is requested or when saturation derives zero new
///   triples—avoiding unnecessary graph copies and keeping secondary index
///   materialization untouched on caller graphs.
/// - **Zero-PII inconsistency reporting:** Semantic datatype clashes raised as
///   [InconsistentGraphException] by [RdfReasoner] are scrubbed via
///   [scrubDiagnosticTerm] / [scrubDiagnosticIri] before surfacing as
///   [ShaclEvaluationFailureException].
library;

import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart';

import '../diagnostics.dart';
import '../exception.dart';
import '../validator/entailment_contract.dart';

/// W3C Unique URIs for Semantic Web Entailment Regimes
/// (`http://www.w3.org/ns/entailment/`) string constants.
///
/// Prefixed with `Shacl` so callers importing both
/// `package:shacl/entailment.dart` and `package:sparql/service_description.dart`
/// never encounter ambiguous symbol names.
abstract final class ShaclEntailmentRegimeIris {
  /// Base namespace (`http://www.w3.org/ns/entailment/`).
  static const String namespace = 'http://www.w3.org/ns/entailment/';

  /// W3C Simple Entailment (`http://www.w3.org/ns/entailment/Simple`).
  static const String simple = '${namespace}Simple';

  /// W3C RDF Entailment (`http://www.w3.org/ns/entailment/RDF`).
  static const String rdf = '${namespace}RDF';

  /// W3C RDFS Entailment (`http://www.w3.org/ns/entailment/RDFS`).
  static const String rdfs = '${namespace}RDFS';

  /// W3C Datatype (`D`) Entailment (`http://www.w3.org/ns/entailment/D`).
  static const String d = '${namespace}D';

  /// W3C OWL 2 Direct Semantics (`http://www.w3.org/ns/entailment/OWL-Direct`).
  static const String owlDirect = '${namespace}OWL-Direct';

  /// W3C OWL 2 RDF-Based Semantics
  /// (`http://www.w3.org/ns/entailment/OWL-RDF-Based`).
  static const String owlRdfBased = '${namespace}OWL-RDF-Based';

  /// W3C RIF Core Entailment (`http://www.w3.org/ns/entailment/RIF`).
  static const String rif = '${namespace}RIF';
}

/// W3C Semantic Web Entailment Regime lazy [IriTerm] constants corresponding to
/// [ShaclEntailmentRegimeIris].
abstract final class ShaclEntailmentRegimes {
  /// W3C Simple Entailment [IriTerm].
  static final IriTerm simple = IriTerm.parse(ShaclEntailmentRegimeIris.simple);

  /// W3C RDF Entailment [IriTerm].
  static final IriTerm rdf = IriTerm.parse(ShaclEntailmentRegimeIris.rdf);

  /// W3C RDFS Entailment [IriTerm].
  static final IriTerm rdfs = IriTerm.parse(ShaclEntailmentRegimeIris.rdfs);

  /// W3C Datatype (`D`) Entailment [IriTerm].
  static final IriTerm d = IriTerm.parse(ShaclEntailmentRegimeIris.d);

  /// W3C OWL 2 Direct Semantics [IriTerm].
  static final IriTerm owlDirect = IriTerm.parse(
    ShaclEntailmentRegimeIris.owlDirect,
  );

  /// W3C OWL 2 RDF-Based Semantics [IriTerm].
  static final IriTerm owlRdfBased = IriTerm.parse(
    ShaclEntailmentRegimeIris.owlRdfBased,
  );

  /// W3C RIF Core Entailment [IriTerm].
  static final IriTerm rif = IriTerm.parse(ShaclEntailmentRegimeIris.rif);
}

/// Non-mutating [ShaclEntailmentStrategy] adapting `package:rdf_dart/reasoner.dart`
/// [RdfReasoner] for `{Simple, RDF, RDFS}` entailment regimes.
///
/// Fails closed with [ShaclUnsupportedProfileException]
/// (`ShaclExtensionProfile.entailment`) on standalone `ent:D` or any
/// unsupported regime IRI per W3C SHACL 1.2 Core §1.4.
final class RdfEntailmentStrategy implements ShaclEntailmentStrategy {
  /// Creates a strict W3C [RdfEntailmentStrategy] recognizing
  /// `{xsd:string, rdf:langString, rdf:dirLangString}` plus optional
  /// [extraDatatypes] during RDF/RDFS saturation (letting ill-typed numeric or
  /// temporal literals reach `sh:DatatypeConstraintComponent`).
  const RdfEntailmentStrategy.standard({
    Iterable<RdfDatatype> extraDatatypes = const <RdfDatatype>[],
  }) : this._(extraDatatypes, null);

  /// Creates an [RdfEntailmentStrategy] recognizing all `42` built-in datatypes
  /// (`39` XSD 1.1 codecs, `rdf:langString`, `rdf:dirLangString`, and
  /// `rdf:JSON`) plus optional [extraDatatypes] across both `RDF` and `RDFS`
  /// regimes.
  factory RdfEntailmentStrategy.withFullDatatypes({
    Iterable<RdfDatatype> extraDatatypes = const <RdfDatatype>[],
  }) {
    final fullDatatypes = RdfReasoner.rdfsFull(datatypes: extraDatatypes)
        .recognizedDatatypes;
    return RdfEntailmentStrategy._(extraDatatypes, fullDatatypes);
  }

  const RdfEntailmentStrategy._(this._extraDatatypes, this._fullDatatypes);

  /// Additional user-supplied datatype codecs passed through to [RdfReasoner].
  final Iterable<RdfDatatype> _extraDatatypes;

  /// Precomputed 42+ built-in datatype set when constructed via
  /// [RdfEntailmentStrategy.withFullDatatypes], or `null` in
  /// [RdfEntailmentStrategy.standard] mode.
  final Set<RdfDatatype>? _fullDatatypes;

  @override
  Graph apply(ShaclEntailmentContext context) {
    var needsRdf = false;
    var needsRdfs = false;

    for (final regime in context.entailmentIris) {
      if (regime == ShaclEntailmentRegimes.simple) {
        continue;
      } else if (regime == ShaclEntailmentRegimes.rdf) {
        needsRdf = true;
      } else if (regime == ShaclEntailmentRegimes.rdfs) {
        needsRdfs = true;
      } else {
        throw ShaclUnsupportedProfileException(
          'Unsupported sh:entailment regime in RdfEntailmentStrategy.',
          profile: ShaclExtensionProfile.entailment,
          predicate: regime.iri,
        );
      }
    }

    // W3C Simple Entailment (`D = {}`) or empty set is an O(1) passthrough.
    if (!needsRdf && !needsRdfs) {
      return context.dataGraph;
    }

    final maxDerived = context.quotas.maxEntailedTriples;
    final RdfReasoner reasoner;
    if (needsRdfs) {
      reasoner = _fullDatatypes != null
          ? RdfReasoner.rdfsFull(
              datatypes: _extraDatatypes,
              maxDerivedTuples: maxDerived,
            )
          : RdfReasoner.rdfs(
              datatypes: _extraDatatypes,
              maxDerivedTuples: maxDerived,
            );
    } else {
      reasoner = RdfReasoner.rdf(
        datatypes: _fullDatatypes ?? _extraDatatypes,
        maxDerivedTuples: maxDerived,
      );
    }

    final Set<Triple> delta;
    try {
      delta = reasoner.materialize(context.dataGraph);
    } on InconsistentGraphException catch (e) {
      throw ShaclEvaluationFailureException(
        _scrubInconsistencyWitnesses(e.result.witnesses),
      );
    } on ReasonerComplexityException catch (e) {
      throw ShaclQuotaException(
        'Entailment saturation exceeded maxEntailedTriples '
        '(${context.quotas.maxEntailedTriples}).',
        kind: ShaclQuotaKind.maxEntailedTriples,
        limit: context.quotas.maxEntailedTriples,
        observed: e.observed,
      );
    }

    if (delta.isEmpty) {
      return context.dataGraph;
    }
    return InMemoryGraph(context.dataGraph.triples)..addAll(delta);
  }

  /// Formats a non-empty list of [InconsistencyWitness]es into a redacted,
  /// bounded diagnostic summary for [ShaclEvaluationFailureException].
  static String _scrubInconsistencyWitnesses(
    List<InconsistencyWitness> witnesses,
  ) {
    if (witnesses.isEmpty) {
      return 'Entailed data graph is semantically inconsistent.';
    }
    final first = _scrubWitness(witnesses.first);
    final suffix = witnesses.length > 1
        ? ' (+${witnesses.length - 1} more)'
        : '';
    return 'Entailed data graph is semantically inconsistent: $first$suffix';
  }

  /// Redacts all literal lexical forms and IRIs inside a single
  /// [InconsistencyWitness].
  static String _scrubWitness(InconsistencyWitness witness) =>
      switch (witness) {
        IllTypedLiteralWitness(:final literal, :final datatype) =>
          'Ill-typed literal ${scrubDiagnosticTerm(literal)} for datatype '
              '<${scrubDiagnosticIri(Iri.parse(datatype.iri))}>',
        DisjointDatatypeClashWitness(
          :final term,
          :final firstDatatype,
          :final secondDatatype,
        ) =>
          'Disjoint datatype clash on ${scrubDiagnosticTerm(term)} between '
              '<${scrubDiagnosticIri(Iri.parse(firstDatatype.iri))}> and '
              '<${scrubDiagnosticIri(Iri.parse(secondDatatype.iri))}>',
        OutOfRangeLiteralWitness(:final literal, :final requiredDatatype) =>
          'Out-of-range literal ${scrubDiagnosticTerm(literal)} for '
              '<${scrubDiagnosticIri(Iri.parse(requiredDatatype.iri))}>',
        IncompatibleDatatypeSubClassWitness(
          :final subDatatype,
          :final superDatatype,
        ) =>
          'Incompatible datatype rdfs:subClassOf between '
              '<${scrubDiagnosticIri(Iri.parse(subDatatype.iri))}> and '
              '<${scrubDiagnosticIri(Iri.parse(superDatatype.iri))}>',
      };
}
