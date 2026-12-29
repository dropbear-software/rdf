/// Immutable W3C SHACL 1.2 Core §6.9 validation report models
/// ([ValidationReport], [ValidationResult], and [ShapeAssignment]) and RDF
/// graph serialization ([ValidationReport.toGraph]).
///
/// Two invariants govern report construction and serialization:
///
/// * **Constant-time detail and `sh:sourceConstraint` weight metering:** Nested
///   conformance memoization can share a single [ValidationResult] list across
///   both branches of an acyclic shape diamond (`S_i -> sh:and (S_{i+1}
///   S_{i+1})`), which tree-unrolls into `2^D` blank nodes during
///   [ValidationReport.toGraph]. Each [ValidationResult] caches its exact
///   unrolled weight (`1 + sourceConstraintTriples + sum(d._subtreeSize)`,
///   read via [validationResultSubtreeSize]) so `ValidationOptions.quotas`
///   aborts exponential detail or blank-node `sh:expression` blowups in `O(1)`
///   per result before serialization.
/// * **Blank-node provenance and deep copy:** [ValidationReport.toGraph]
///   preserves root shapes-graph [BlankNode] references in `sh:sourceShape`
///   verbatim, while minting a fresh [BlankNode] per [ValidationResult]
///   occurrence and freshly materializing composite `sh:resultPath` and
///   blank-node `sh:sourceConstraint` subgraphs via [ShaclPath.materializeInto]
///   and [ShaclSourceConstraint.materializeInto].
library;

import 'package:rdf_dart/rdf_dart.dart';

import '../diagnostics.dart';
import '../vocab/shacl_vocab.dart';
import 'shacl_ast.dart';

/// Deduplicated `(focusNode, sourceShape)` target assignment recorded when
/// `ValidationOptions.includeShapeAssignments` is `true` (SHACL 1.2 Core
/// §6.9.1.5 & §6.9.3).
final class ShapeAssignment {
  /// Creates a [ShapeAssignment] pairing [focusNode] with [sourceShape].
  const ShapeAssignment({required this.focusNode, required this.sourceShape});

  /// Targeted RDF node (`sh:focusNode`).
  final RdfTerm focusNode;

  /// Active target-bearing shape (`sh:sourceShape`).
  final RdfSubject sourceShape;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ShapeAssignment &&
          focusNode == other.focusNode &&
          sourceShape == other.sourceShape);

  @override
  int get hashCode => Object.hash(focusNode, sourceShape);

  @override
  String toString() =>
      'ShapeAssignment(focusNode: ${scrubDiagnosticTerm(focusNode)}, '
      'sourceShape: ${scrubDiagnosticTerm(sourceShape)})';
}

/// Immutable SHACL 1.2 Core §6.9.2 validation result (`sh:ValidationResult`).
final class ValidationResult {
  ValidationResult._(
    this._subtreeSize, {
    required this.focusNode,
    required this.resultPath,
    required this.value,
    required this.sourceShape,
    required this.sourceConstraintComponent,
    required this.sourceConstraint,
    required this.resultSeverity,
    required List<Literal> resultMessages,
    required List<ValidationResult> details,
  }) : resultMessages = List<Literal>.unmodifiable(resultMessages),
       details = List<ValidationResult>.unmodifiable(details);

  /// Focus node that was validated (`sh:focusNode`).
  final RdfTerm focusNode;

  /// Property path associated with this violation (`sh:resultPath`), or `null`
  /// for node-level violations.
  final ShaclPath? resultPath;

  /// Specific offending value node (`sh:value`), or `null` for set/count-level
  /// constraint violations (`sh:minCount`, `sh:maxCount`, `sh:someValue`,
  /// `sh:qualified*`, `sh:uniqueLang`, `sh:uniqueValuesFor`).
  final RdfTerm? value;

  /// Shape that produced this result (`sh:sourceShape`).
  final RdfSubject? sourceShape;

  /// Constraint component IRI that produced this result
  /// (`sh:sourceConstraintComponent`).
  final IriTerm sourceConstraintComponent;

  /// Optional source constraint serialized into `sh:sourceConstraint` (such as
  /// [ExpressionSourceConstraint] for `sh:expression` or
  /// [ShapeSourceConstraint] for `sh:nodeByExpression`).
  final ShaclSourceConstraint? sourceConstraint;

  /// Effective severity of this result (`sh:resultSeverity`).
  final ShaclSeverity resultSeverity;

  /// Declared `sh:message` literals (from reifier override or shape default).
  final List<Literal> resultMessages;

  /// Nested `sh:detail` validation results populated when
  /// `ValidationOptions.includeDetails` is `true`.
  final List<ValidationResult> details;

  /// Cached unrolled report weight (`1` plus any blank-node
  /// `sh:sourceConstraint` triples and nested [details] weights) checked
  /// against `ShaclQuotas.maxValidationResults`.
  final int _subtreeSize;

  /// Formats a single-line PII-scrubbed diagnostic summary of this result
  /// (redacting all literal values, credentials, query tokens, and
  /// `Bidi_Control` characters per SHACL 1.2 Core §6.15).
  String diagnosticSummary() {
    final buf = StringBuffer('ValidationResult(')
      ..write('severity: <${scrubDiagnosticIri(resultSeverity.iri.iri)}>')
      ..write(
        ', component: <${scrubDiagnosticIri(sourceConstraintComponent.iri)}>',
      )
      ..write(', focusNode: ${scrubDiagnosticTerm(focusNode)}');
    if (sourceShape != null) {
      buf.write(', sourceShape: ${scrubDiagnosticTerm(sourceShape!)}');
    }
    if (resultPath != null) {
      buf.write(', path: ${scrubDiagnosticPath(resultPath!)}');
    }
    if (value != null) {
      buf.write(', value: ${scrubDiagnosticTerm(value!)}');
    }
    if (sourceConstraint != null) {
      buf.write(
        ', sourceConstraint: '
        '${formatDiagnosticExcerpt(sourceConstraint.toString(), maxCodeUnits: 256)}',
      );
    }
    if (details.isNotEmpty) {
      buf.write(', details: ${details.length}');
    }
    buf.write(')');
    return buf.toString();
  }

  @override
  String toString() => diagnosticSummary();
}

/// Constructs a [ValidationResult] and computes its unrolled report weight when
/// [subtreeSize] is omitted.
ValidationResult createValidationResult({
  required RdfTerm focusNode,
  ShaclPath? resultPath,
  RdfTerm? value,
  RdfSubject? sourceShape,
  required IriTerm sourceConstraintComponent,
  ShaclSourceConstraint? sourceConstraint,
  required ShaclSeverity resultSeverity,
  List<Literal> resultMessages = const <Literal>[],
  List<ValidationResult> details = const <ValidationResult>[],
  int? subtreeSize,
}) {
  var resolvedSubtreeSize = subtreeSize;
  if (resolvedSubtreeSize == null) {
    var sum = 1 + sourceConstraintCbdTripleCount(sourceConstraint);
    for (final d in details) {
      sum += d._subtreeSize;
    }
    resolvedSubtreeSize = sum;
  }
  return ValidationResult._(
    resolvedSubtreeSize,
    focusNode: focusNode,
    resultPath: resultPath,
    value: value,
    sourceShape: sourceShape,
    sourceConstraintComponent: sourceConstraintComponent,
    sourceConstraint: sourceConstraint,
    resultSeverity: resultSeverity,
    resultMessages: resultMessages,
    details: details,
  );
}

/// The cached unrolled report weight of [result], including any detached
/// blank-node `sh:sourceConstraint` triples and nested `sh:detail` results.
int validationResultSubtreeSize(ValidationResult result) => result._subtreeSize;

/// Immutable SHACL 1.2 Core §6.9.1 validation report (`sh:ValidationReport`).
final class ValidationReport {
  ValidationReport._(
    this._includeDefaultMessages, {
    required this.conforms,
    required Set<ShaclSeverity> conformanceDisallows,
    required List<ValidationResult> results,
    required this.shapesGraphWellFormed,
    required this.nodeAssignmentCount,
    required List<ShapeAssignment>? assignments,
  }) : conformanceDisallows = Set<ShaclSeverity>.unmodifiable(
         conformanceDisallows,
       ),
       isDefaultConformanceDisallows =
           conformanceDisallows.length ==
               ShaclSeverity.defaultDisallowed.length &&
           conformanceDisallows.containsAll(ShaclSeverity.defaultDisallowed),
       results = List<ValidationResult>.unmodifiable(results),
       assignments = assignments == null
           ? null
           : List<ShapeAssignment>.unmodifiable(assignments);

  /// Whether the validated data graph conforms (`true` iff zero top-level
  /// [results] have a severity present in [conformanceDisallows]).
  final bool conforms;

  /// Unmodifiable set of severities that cause [conforms] to become `false`.
  final Set<ShaclSeverity> conformanceDisallows;

  /// Whether [conformanceDisallows] equals [ShaclSeverity.defaultDisallowed]
  /// (`{sh:Violation, sh:Warning, sh:Info}`).
  final bool isDefaultConformanceDisallows;

  /// Unmodifiable top-level validation results emitted during validation.
  final List<ValidationResult> results;

  /// Top-level [results] whose [ValidationResult.resultSeverity] belongs to
  /// [conformanceDisallows].
  Iterable<ValidationResult> get disallowedResults =>
      results.where((r) => conformanceDisallows.contains(r.resultSeverity));

  /// Optional well-formedness indicator (`true` when
  /// `ValidationOptions.includeShapesGraphWellFormed` was requested and full
  /// well-formedness certainty holds; `null` otherwise per Core §6.9.1.4).
  final bool? shapesGraphWellFormed;

  /// Total deduplicated `(focusNode, sourceShape)` assignments when
  /// `ValidationOptions.includeShapeAssignments` was `true`, or `null`
  /// otherwise.
  final int? nodeAssignmentCount;

  /// Unmodifiable target assignments when
  /// `ValidationOptions.includeShapeAssignments` was `true`, or `null`
  /// otherwise.
  final List<ShapeAssignment>? assignments;

  /// Whether [toGraph] synthesizes a fallback PII-free `sh:resultMessage`
  /// literal when [ValidationResult.resultMessages] is empty.
  final bool _includeDefaultMessages;

  /// Materializes this validation report into a fresh W3C SHACL 1.2 RDF [Graph]
  /// on an `O(1)` iterative heap stack.
  ///
  /// Preserves root shapes-graph [BlankNode] references in `sh:sourceShape`,
  /// mints a distinct [BlankNode] per [ValidationResult] occurrence across
  /// `sh:result` and `sh:detail`, and freshly unrolls composite `sh:resultPath`
  /// structures via [ShaclPath.materializeInto].
  Graph toGraph() {
    final g = InMemoryGraph();
    final reportNode = BlankNode();
    g
      ..add(Triple(reportNode, Rdf.type, Shacl.classValidationReport))
      ..add(Triple(reportNode, Shacl.conforms, Literal.boolean(conforms)));

    if (!isDefaultConformanceDisallows) {
      for (final sev in conformanceDisallows) {
        g.add(Triple(reportNode, Shacl.conformanceDisallows, sev.iri));
      }
    }

    if (shapesGraphWellFormed != null) {
      g.add(
        Triple(
          reportNode,
          Shacl.shapesGraphWellFormed,
          Literal.boolean(shapesGraphWellFormed!),
        ),
      );
    }

    if (nodeAssignmentCount != null) {
      g.add(
        Triple(
          reportNode,
          Shacl.nodeAssignmentCount,
          Literal.bigInt(BigInt.from(nodeAssignmentCount!)),
        ),
      );
    }

    final recordedAssignments = assignments;
    if (recordedAssignments != null) {
      for (final a in recordedAssignments) {
        final assignNode = BlankNode();
        g
          ..add(Triple(reportNode, Shacl.assignment, assignNode))
          ..add(Triple(assignNode, Rdf.type, Shacl.classShapeAssignment))
          ..add(Triple(assignNode, Shacl.focusNode, a.focusNode))
          ..add(Triple(assignNode, Shacl.sourceShape, a.sourceShape));
      }
    }

    final stack = <(RdfSubject, IriTerm, ValidationResult)>[];
    for (var i = results.length - 1; i >= 0; i--) {
      stack.add((reportNode, Shacl.result, results[i]));
    }

    while (stack.isNotEmpty) {
      final (parentNode, linkPred, current) = stack.removeLast();
      final resNode = BlankNode();
      g
        ..add(Triple(parentNode, linkPred, resNode))
        ..add(Triple(resNode, Rdf.type, Shacl.classValidationResult))
        ..add(Triple(resNode, Shacl.focusNode, current.focusNode))
        ..add(Triple(resNode, Shacl.resultSeverity, current.resultSeverity.iri))
        ..add(
          Triple(
            resNode,
            Shacl.sourceConstraintComponent,
            current.sourceConstraintComponent,
          ),
        );

      if (current.sourceShape != null) {
        g.add(Triple(resNode, Shacl.sourceShape, current.sourceShape!));
      }
      if (current.resultPath != null) {
        final pathNode = current.resultPath!.materializeInto(g);
        g.add(Triple(resNode, Shacl.resultPath, pathNode));
      }
      if (current.value != null) {
        g.add(Triple(resNode, Shacl.value, current.value!));
      }
      if (current.sourceConstraint != null) {
        g.add(
          Triple(
            resNode,
            Shacl.sourceConstraint,
            current.sourceConstraint!.materializeInto(g),
          ),
        );
      }

      if (current.resultMessages.isNotEmpty) {
        for (final msg in current.resultMessages) {
          g.add(Triple(resNode, Shacl.resultMessage, msg));
        }
      } else if (_includeDefaultMessages) {
        g.add(
          Triple(
            resNode,
            Shacl.resultMessage,
            Literal.string(
              'Constraint violated (${current.sourceConstraintComponent.value})',
            ),
          ),
        );
      }

      final childDetails = current.details;
      for (var i = childDetails.length - 1; i >= 0; i--) {
        stack.add((resNode, Shacl.detail, childDetails[i]));
      }
    }

    return g;
  }

  @override
  String toString() {
    final buf = StringBuffer('ValidationReport(')
      ..write('conforms: $conforms, results: ${results.length}');
    if (nodeAssignmentCount != null) {
      buf.write(', nodeAssignmentCount: $nodeAssignmentCount');
    }
    if (shapesGraphWellFormed != null) {
      buf.write(', shapesGraphWellFormed: $shapesGraphWellFormed');
    }
    buf.write(')');
    return buf.toString();
  }
}

/// Creates an immutable [ValidationReport] computing
/// [ValidationReport.conforms] from [results] and [conformanceDisallows].
ValidationReport createValidationReport({
  required Set<ShaclSeverity> conformanceDisallows,
  required List<ValidationResult> results,
  bool? shapesGraphWellFormed,
  List<ShapeAssignment>? assignments,
  bool includeDefaultMessages = false,
}) {
  var conforms = true;
  for (final r in results) {
    if (conformanceDisallows.contains(r.resultSeverity)) {
      conforms = false;
      break;
    }
  }
  return ValidationReport._(
    includeDefaultMessages,
    conforms: conforms,
    conformanceDisallows: conformanceDisallows,
    results: results,
    shapesGraphWellFormed: shapesGraphWellFormed,
    nodeAssignmentCount: assignments?.length,
    assignments: assignments,
  );
}
