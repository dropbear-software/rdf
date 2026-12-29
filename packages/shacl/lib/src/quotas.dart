/// Resource ceilings ([ShaclQuotas]) and non-fatal scrubbed diagnostic warnings
/// ([ShaclWarning], [ShaclWarningCode], and [ShaclWarningCallback]).
///
/// [ShaclQuotas] groups twelve positive compile-time and runtime ceilings across
/// five execution stages:
///
/// 1. **Pre-compile graph assembly:** [ShaclQuotas.maxImports],
///    [ShaclQuotas.maxImportDepth], and [ShaclQuotas.maxTotalShapesTriples].
/// 2. **Shapes-graph & AST compilation:** [ShaclQuotas.maxTotalShapesTriples],
///    [ShaclQuotas.maxCompileDepth], and [ShaclQuotas.maxListLength].
/// 3. **XPath 3.1 Thompson NFA regex engine:**
///    [ShaclQuotas.maxRegexPatternLength], [ShaclQuotas.maxRegexStates], and
///    [ShaclQuotas.maxRegexInputLength].
/// 4. **Synchronous validation engine:**
///    [ShaclQuotas.maxActiveRecursionDepth], [ShaclQuotas.maxEvaluationSteps],
///    [ShaclQuotas.maxListLength], and [ShaclQuotas.maxValidationResults].
/// 5. **Opt-in entailment saturation:** [ShaclQuotas.maxEntailedTriples].
library;

import 'package:rdf_dart/rdf_dart.dart';

import 'diagnostics.dart';

/// Immutable compile-time and runtime resource ceilings protecting SHACL 1.2
/// graph assembly, compilation, XPath 3.1 regular-expression execution,
/// validation, and entailment against denial-of-service inputs.
final class ShaclQuotas {
  /// Creates validated positive [ShaclQuotas].
  ///
  /// Throws [RangeError] if any ceiling is `<= 0`.
  ShaclQuotas({
    int maxImports = 64,
    int maxImportDepth = 16,
    int maxTotalShapesTriples = 250000,
    int maxCompileDepth = 256,
    int maxRegexPatternLength = 1024,
    int maxRegexStates = 4096,
    int maxRegexInputLength = 65536,
    int maxListLength = 10000,
    int maxActiveRecursionDepth = 512,
    int maxEvaluationSteps = 2000000,
    int maxValidationResults = 100000,
    int maxEntailedTriples = 250000,
  }) : maxImports = _checkPositive(maxImports, 'maxImports'),
       maxImportDepth = _checkPositive(maxImportDepth, 'maxImportDepth'),
       maxTotalShapesTriples = _checkPositive(
         maxTotalShapesTriples,
         'maxTotalShapesTriples',
       ),
       maxCompileDepth = _checkPositive(maxCompileDepth, 'maxCompileDepth'),
       maxRegexPatternLength = _checkPositive(
         maxRegexPatternLength,
         'maxRegexPatternLength',
       ),
       maxRegexStates = _checkPositive(maxRegexStates, 'maxRegexStates'),
       maxRegexInputLength = _checkPositive(
         maxRegexInputLength,
         'maxRegexInputLength',
       ),
       maxListLength = _checkPositive(maxListLength, 'maxListLength'),
       maxActiveRecursionDepth = _checkPositive(
         maxActiveRecursionDepth,
         'maxActiveRecursionDepth',
       ),
       maxEvaluationSteps = _checkPositive(
         maxEvaluationSteps,
         'maxEvaluationSteps',
       ),
       maxValidationResults = _checkPositive(
         maxValidationResults,
         'maxValidationResults',
       ),
       maxEntailedTriples = _checkPositive(
         maxEntailedTriples,
         'maxEntailedTriples',
       );

  const ShaclQuotas._({
    required this.maxImports,
    required this.maxImportDepth,
    required this.maxTotalShapesTriples,
    required this.maxCompileDepth,
    required this.maxRegexPatternLength,
    required this.maxRegexStates,
    required this.maxRegexInputLength,
    required this.maxListLength,
    required this.maxActiveRecursionDepth,
    required this.maxEvaluationSteps,
    required this.maxValidationResults,
    required this.maxEntailedTriples,
  });

  /// Balanced default quotas suitable for standard application workloads.
  static const ShaclQuotas defaults = ShaclQuotas._(
    maxImports: 64,
    maxImportDepth: 16,
    maxTotalShapesTriples: 250000,
    maxCompileDepth: 256,
    maxRegexPatternLength: 1024,
    maxRegexStates: 4096,
    maxRegexInputLength: 65536,
    maxListLength: 10000,
    maxActiveRecursionDepth: 512,
    maxEvaluationSteps: 2000000,
    maxValidationResults: 100000,
    maxEntailedTriples: 250000,
  );

  /// Tighter resource ceilings recommended for untrusted multi-tenant inputs.
  static const ShaclQuotas untrusted = ShaclQuotas._(
    maxImports: 16,
    maxImportDepth: 8,
    maxTotalShapesTriples: 50000,
    maxCompileDepth: 128,
    maxRegexPatternLength: 256,
    maxRegexStates: 1024,
    maxRegexInputLength: 16384,
    maxListLength: 2000,
    maxActiveRecursionDepth: 128,
    maxEvaluationSteps: 250000,
    maxValidationResults: 10000,
    maxEntailedTriples: 50000,
  );

  /// The maximum number of external shapes graphs resolved via `owl:imports` or
  /// `sh:shapesGraph`.
  final int maxImports;

  /// The maximum transitive `owl:imports` hop depth from the root shapes graph.
  final int maxImportDepth;

  /// The maximum number of shapes-graph triples processed during compilation.
  ///
  /// During whole-graph compilation, this bounds the root and imported shapes
  /// triples plus any blank-node expression subgraphs copied for
  /// `sh:expression` report serialization. During standalone expression
  /// compilation, only triples in the visited expression and filter-shape
  /// subgraph count toward this limit.
  final int maxTotalShapesTriples;

  /// The maximum nesting depth of shape, property-path, and node-expression
  /// syntax trees during compilation.
  final int maxCompileDepth;

  /// The maximum length, in Unicode scalar code points, of a regular expression
  /// pattern in `sh:pattern`, `sparql:regex`, or `sparql:replace`.
  final int maxRegexPatternLength;

  /// The maximum number of automaton states permitted in a compiled regular
  /// expression.
  ///
  /// Capturing groups in `sparql:replace` contribute two additional boundary
  /// states per group toward this budget.
  final int maxRegexStates;

  /// The maximum length, in Unicode scalar code points, of an input string
  /// evaluated against `sh:pattern`, `sparql:regex`, or `sparql:replace`.
  final int maxRegexInputLength;

  /// The maximum number of elements permitted in a traversed `SHACL-list`.
  final int maxListLength;

  /// The maximum number of active evaluation frames permitted on the runtime
  /// recursion spine.
  final int maxActiveRecursionDepth;

  /// The maximum cumulative abstract work units permitted in a single
  /// validation or expression-evaluation run.
  ///
  /// Work units cover target scans, property-path hops, regular-expression
  /// state transitions, read-only string and hash scans (`1` unit per `64`
  /// input code units or bytes), materialized string output (`1` unit per
  /// output UTF-16 code unit), and sequence or constraint evaluations.
  final int maxEvaluationSteps;

  /// The maximum cumulative result and shape-assignment weight permitted in a
  /// single validation report.
  ///
  /// Each result contributes `1` plus the triple count of any copied blank-node
  /// `sh:sourceConstraint` subgraph and the unrolled weights of its nested
  /// `sh:detail` results.
  final int maxValidationResults;

  /// The maximum number of inferred triples materialized during entailment.
  final int maxEntailedTriples;

  /// Returns a copy of this configuration with the specified fields replaced.
  ///
  /// Throws [RangeError] if any overridden ceiling is `<= 0`.
  ShaclQuotas copyWith({
    int? maxImports,
    int? maxImportDepth,
    int? maxTotalShapesTriples,
    int? maxCompileDepth,
    int? maxRegexPatternLength,
    int? maxRegexStates,
    int? maxRegexInputLength,
    int? maxListLength,
    int? maxActiveRecursionDepth,
    int? maxEvaluationSteps,
    int? maxValidationResults,
    int? maxEntailedTriples,
  }) => ShaclQuotas(
    maxImports: maxImports ?? this.maxImports,
    maxImportDepth: maxImportDepth ?? this.maxImportDepth,
    maxTotalShapesTriples: maxTotalShapesTriples ?? this.maxTotalShapesTriples,
    maxCompileDepth: maxCompileDepth ?? this.maxCompileDepth,
    maxRegexPatternLength: maxRegexPatternLength ?? this.maxRegexPatternLength,
    maxRegexStates: maxRegexStates ?? this.maxRegexStates,
    maxRegexInputLength: maxRegexInputLength ?? this.maxRegexInputLength,
    maxListLength: maxListLength ?? this.maxListLength,
    maxActiveRecursionDepth:
        maxActiveRecursionDepth ?? this.maxActiveRecursionDepth,
    maxEvaluationSteps: maxEvaluationSteps ?? this.maxEvaluationSteps,
    maxValidationResults: maxValidationResults ?? this.maxValidationResults,
    maxEntailedTriples: maxEntailedTriples ?? this.maxEntailedTriples,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ShaclQuotas &&
          maxImports == other.maxImports &&
          maxImportDepth == other.maxImportDepth &&
          maxTotalShapesTriples == other.maxTotalShapesTriples &&
          maxCompileDepth == other.maxCompileDepth &&
          maxRegexPatternLength == other.maxRegexPatternLength &&
          maxRegexStates == other.maxRegexStates &&
          maxRegexInputLength == other.maxRegexInputLength &&
          maxListLength == other.maxListLength &&
          maxActiveRecursionDepth == other.maxActiveRecursionDepth &&
          maxEvaluationSteps == other.maxEvaluationSteps &&
          maxValidationResults == other.maxValidationResults &&
          maxEntailedTriples == other.maxEntailedTriples);

  @override
  int get hashCode => Object.hash(
    maxImports,
    maxImportDepth,
    maxTotalShapesTriples,
    maxCompileDepth,
    maxRegexPatternLength,
    maxRegexStates,
    maxRegexInputLength,
    maxListLength,
    maxActiveRecursionDepth,
    maxEvaluationSteps,
    maxValidationResults,
    maxEntailedTriples,
  );

  /// Validates that [value] (named [name]) is strictly positive (`> 0`),
  /// throwing a [RangeError] otherwise.
  static int _checkPositive(int value, String name) {
    if (value <= 0) {
      throw RangeError.value(value, name, 'Quota ceiling must be > 0');
    }
    return value;
  }
}

/// Classification codes for non-fatal diagnostics surfaced during pre-compile
/// shapes-graph assembly and SHACL 1.2 Core §6.12 compilation.
enum ShaclWarningCode {
  /// Optional companion parameters (such as `sh:qualifiedMinCount` without
  /// `sh:qualifiedValueShape`, `sh:flags` without `sh:pattern`,
  /// `sh:ignoredProperties` without `sh:closed`, or `sh:reificationRequired`
  /// without `sh:reifierShape`) appeared without their mandatory parameter.
  incompleteConstraintComponentParameters,

  /// A zero-outgoing-triple blank node (`[]`) appeared in an expression slot
  /// (`sh:targetNode`, `sh:values`, or `sh:defaultValue`) and was compiled as
  /// an empty node expression producing zero nodes.
  emptyBlankNodeExpression,

  /// A predicate in the `http://www.w3.org/ns/shacl#` namespace on a discovered
  /// shape is outside the known SHACL 1.2 vocabulary catalog.
  unrecognizedShaclNamespacePredicate,

  /// `dataGraph` contained `sh:shapesGraph` triples while
  /// `includeDataGraphShapesGraph` was `false`.
  ignoredDataGraphShapesGraph,

  /// An empty list `()` was supplied where Core §6.12 recommends a non-empty
  /// list (`in-minListLength` or `xone-minListLength`).
  recommendedMinListLength,

  /// A blank node carrying node-expression or SPARQL predicates was supplied to
  /// `sh:hasValue`.
  ///
  /// Because `sh:hasValue` accepts arbitrary blank nodes as expected RDF terms
  /// in SHACL 1.2 Core, Dynamic SHACL compiles `sh:hasValue` as a literal value
  /// comparison rather than evaluating the blank node as a node expression.
  ignoredDynamicHasValueBlankNode,
}

/// Callback invoked synchronously with scrubbed [ShaclWarning] diagnostics
/// during pre-compile assembly or `ShapesGraph.compile`.
typedef ShaclWarningCallback = void Function(ShaclWarning warning);

/// Non-fatal diagnostic warning with PII-scrubbed subject, predicate, and
/// message excerpts.
final class ShaclWarning {
  /// Creates a [ShaclWarning], scrubbing [message], [subject], and [predicate]
  /// at construction time.
  ShaclWarning({
    required this.code,
    required String message,
    this.syntaxRuleId,
    RdfTerm? subject,
    Iri? predicate,
  }) : message = formatDiagnosticExcerpt(message, maxCodeUnits: 256),
       redactedSubject = subject == null ? null : scrubDiagnosticTerm(subject),
       redactedPredicate = predicate == null
           ? null
           : scrubDiagnosticIri(predicate);

  /// Structured category of this warning.
  final ShaclWarningCode code;

  /// Optional W3C SHACL 1.2 Core §6.12 syntax rule identifier (such as
  /// `'in-minListLength'` or `'xone-minListLength'`).
  final String? syntaxRuleId;

  /// Scrubbed subject excerpt (`<= 256` UTF-16 code units), if associated with
  /// an RDF subject or term.
  final String? redactedSubject;

  /// Scrubbed predicate IRI excerpt, if associated with a predicate.
  final String? redactedPredicate;

  /// Sanitized diagnostic message (`<= 256` input UTF-16 code units).
  final String message;

  @override
  String toString() {
    final buf = StringBuffer('ShaclWarning(${code.name}');
    if (syntaxRuleId != null) {
      buf.write(', rule: $syntaxRuleId');
    }
    if (redactedSubject != null) {
      buf.write(', subject: $redactedSubject');
    }
    if (redactedPredicate != null) {
      buf.write(', predicate: <$redactedPredicate>');
    }
    buf.write('): $message');
    return buf.toString();
  }
}
