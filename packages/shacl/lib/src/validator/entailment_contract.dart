/// Pluggable entailment strategy interface and runtime [ValidationOptions].
///
/// Defining [ShaclEntailmentContext], [ShaclEntailmentStrategy], and
/// [ValidationOptions] in a reasoner-free module—without importing
/// `package:rdf_dart/reasoner.dart`—decouples the core validator
/// (`package:shacl/shacl.dart`) from the opt-in `RdfReasoner` adapter
/// (`package:shacl/entailment.dart`). Applications that do not import
/// `package:shacl/entailment.dart` pay zero JavaScript or WebAssembly bundle
/// cost for Datalog entailment rule tables.
library;

import 'dart:math' show Random;

import 'package:rdf_dart/rdf_dart.dart';

import '../model/shacl_ast.dart';
import '../quotas.dart';
import 'validation_engine.dart';

/// Immutable invocation context passed to [ShaclEntailmentStrategy.apply] when a
/// [ShapesGraph] declares unmet `sh:entailment` regime IRIs.
final class ShaclEntailmentContext {
  /// Creates a [ShaclEntailmentContext] for [dataGraph], [shapesGraph], unmet
  /// [entailmentIris], and [quotas].
  const ShaclEntailmentContext({
    required this.dataGraph,
    required this.shapesGraph,
    required this.entailmentIris,
    required this.quotas,
  });

  /// Input data graph being validated (must never be mutated by a strategy).
  final Graph dataGraph;

  /// Compiled [ShapesGraph] invoking entailment.
  final ShapesGraph shapesGraph;

  /// Non-empty unmodifiable set of `sh:entailment` regime IRIs required by
  /// [shapesGraph] and not already covered by
  /// [ValidationOptions.assumedEntailments].
  final Set<IriTerm> entailmentIris;

  /// Active resource ceilings (`quotas.maxEntailedTriples`).
  final ShaclQuotas quotas;
}

/// Strategy contract for materializing entailed triples prior to SHACL 1.2 Core
/// validation without mutating [ShaclEntailmentContext.dataGraph].
///
/// For W3C Simple, RDF, and RDFS entailment backed by `RdfReasoner`, import
/// `RdfEntailmentStrategy` from `package:shacl/entailment.dart`.
abstract interface class ShaclEntailmentStrategy {
  /// Returns an effective [Graph] satisfying [context]'s
  /// [ShaclEntailmentContext.entailmentIris] (or
  /// [ShaclEntailmentContext.dataGraph] directly when zero new triples are
  /// entailed) without mutating [ShaclEntailmentContext.dataGraph].
  Graph apply(ShaclEntailmentContext context);
}

/// Runtime options controlling SHACL 1.2 validation and node-expression
/// evaluation on [ShapesGraph].
final class ValidationOptions {
  /// Creates runtime options for [ShapesGraph] validation and expression
  /// evaluation.
  ///
  /// When [conformanceDisallows] is `null`, conformance defaults to
  /// [ShaclSeverity.defaultDisallowed] (`{sh:Violation, sh:Warning, sh:Info}`)
  /// per W3C SHACL 1.2 Core §6.9.1.2.
  const ValidationOptions({
    this.conformanceDisallows,
    this.subClassOfInShapesGraph = false,
    this.entailmentStrategy,
    this.assumedEntailments = const <IriTerm>{},
    this.includeDetails = false,
    this.includeShapeAssignments = false,
    this.includeShapesGraphWellFormed = false,
    this.includeDefaultMessages = false,
    this.quotas = ShaclQuotas.defaults,
    this.baseIri,
    this.now,
    this.random,
  });

  /// The severities that cause `ValidationReport.conforms` and
  /// [ShapesGraph.conforms] to evaluate to `false`, or `null` to use
  /// [ShaclSeverity.defaultDisallowed].
  final Set<ShaclSeverity>? conformanceDisallows;

  /// Whether `rdfs:subClassOf` hierarchies declared in the shapes graph are
  /// consulted alongside those in the data graph.
  ///
  /// Applies to class targets, `sh:class`, `sh:rootClass`, and
  /// `shnex:instancesOf` (W3C SHACL 1.2 Core §6.4; defaults to `false`).
  final bool subClassOfInShapesGraph;

  /// An optional strategy invoked to materialize entailed triples when
  /// [ShapesGraph.entailmentRegimes] contains regimes not covered by
  /// [assumedEntailments].
  final ShaclEntailmentStrategy? entailmentStrategy;

  /// The entailment regime IRIs already materialized in the caller's data
  /// graph, bypassing [entailmentStrategy] for those regimes.
  final Set<IriTerm> assumedEntailments;

  /// Whether nested `sh:detail` child results are attached to composite
  /// validation results.
  final bool includeDetails;

  /// Whether target-node assignments (`sh:nodeAssignmentCount` and
  /// `sh:assignment`) are recorded in the returned report.
  final bool includeShapeAssignments;

  /// Whether `sh:shapesGraphWellFormed` is populated on the returned report
  /// when full compile-time well-formedness certainty holds.
  final bool includeShapesGraphWellFormed;

  /// Whether `ValidationReport.toGraph` synthesizes a generic, literal-free
  /// `sh:resultMessage` when a violated constraint declares no `sh:message`.
  final bool includeDefaultMessages;

  /// The runtime resource ceilings enforced during validation and expression
  /// evaluation.
  final ShaclQuotas quotas;

  /// An optional base [Iri] used by `sparql:iri` and `sparql:uri` to resolve
  /// relative IRI references.
  ///
  /// When `null`, relative IRI strings passed to `sparql:iri` or `sparql:uri`
  /// produce an evaluation failure.
  final Iri? baseIri;

  /// An optional timestamp pinned as the result of `sparql:now` for the
  /// duration of a run.
  ///
  /// Using [XsdDateTime] preserves explicit timezone offsets (such as
  /// `"-05:00"`) queried by `sparql:timezone` and `sparql:tz`. When `null`, the
  /// current UTC wall-clock time is captured once at the start of the run.
  final XsdDateTime? now;

  /// An optional random number generator used by `sparql:rand`, `sparql:uuid`,
  /// and `sparql:struuid` across a run.
  ///
  /// When `null`, a fresh [Random] instance is created at the start of the run.
  final Random? random;
}
