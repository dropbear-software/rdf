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

/// Runtime options controlling synchronous SHACL 1.2 Core validation on
/// [ShapesGraph].
final class ValidationOptions {
  /// Creates [ValidationOptions].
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

  /// Severities that cause `ValidationReport.conforms` / `ShapesGraph.conforms`
  /// to evaluate to `false`, or `null` to use
  /// [ShaclSeverity.defaultDisallowed].
  final Set<ShaclSeverity>? conformanceDisallows;

  /// Whether `rdfs:subClassOf*` queries for class targets, `sh:class`,
  /// `sh:rootClass`, and `shnex:instancesOf` also traverse `rdfs:subClassOf`
  /// triples declared in the shapes graph (SHACL 1.2 Core §6.4; `false` by
  /// default).
  final bool subClassOfInShapesGraph;

  /// Optional strategy invoked when [ShapesGraph.entailmentRegimes] contains
  /// regimes not listed in [assumedEntailments].
  final ShaclEntailmentStrategy? entailmentStrategy;

  /// Entailment regime IRIs already pre-materialized in the caller's data
  /// graph, bypassing [entailmentStrategy] for those regimes.
  final Set<IriTerm> assumedEntailments;

  /// Whether nested `sh:detail` child results are populated on composite
  /// validation results.
  final bool includeDetails;

  /// Whether `ValidationReport.assignments` and
  /// `ValidationReport.nodeAssignmentCount` are recorded (SHACL 1.2 Core
  /// §6.9.1.5 & §6.9.3).
  final bool includeShapeAssignments;

  /// Whether `ValidationReport.shapesGraphWellFormed` is populated (`true` when
  /// full well-formedness certainty holds; `null` otherwise per Core §6.9.1.4).
  final bool includeShapesGraphWellFormed;

  /// Whether `ValidationReport.toGraph()` synthesizes a zero-PII fallback
  /// `sh:resultMessage` literal when a constraint declares no `sh:message`.
  final bool includeDefaultMessages;

  /// Runtime resource ceilings enforced during validation.
  final ShaclQuotas quotas;

  /// Optional base [Iri] used by `sparql:iri` / `sparql:uri` when resolving
  /// relative IRI references (`null` causes relative IRI strings to produce an
  /// evaluation failure).
  final Iri? baseIri;

  /// Optional deterministic `sparql:now` timestamp pinned across an entire
  /// validation or expression-evaluation run (preserving explicit XSD timezone
  /// offsets for `sparql:timezone` and `sparql:tz`; defaults to UTC wall clock
  /// at run start when `null`).
  final XsdDateTime? now;

  /// Optional deterministic random number generator backing `sparql:rand`,
  /// `sparql:uuid`, and `sparql:struuid` across a run (`Random()` per run when
  /// `null`).
  final Random? random;
}
