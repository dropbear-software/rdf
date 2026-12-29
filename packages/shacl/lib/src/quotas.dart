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

  /// Maximum distinct external shapes graphs resolved via `owl:imports` /
  /// `sh:shapesGraph`.
  final int maxImports;

  /// Maximum transitive `owl:imports` hop depth.
  final int maxImportDepth;

  /// Maximum total triples across the root and imported shapes graphs
  /// (including cumulative detached `sh:expression` blank-node CBD snapshot
  /// copies during `ShapesGraph.compile`, or demand-visited subgraph triples
  /// during `ShapesGraph.compileExpression`).
  final int maxTotalShapesTriples;

  /// Maximum nesting depth of shape, property-path, and node-expression ASTs
  /// during compilation.
  final int maxCompileDepth;

  /// Maximum Unicode scalar code points permitted in an `sh:pattern`,
  /// `sparql:regex`, or `sparql:replace` regular expression.
  final int maxRegexPatternLength;

  /// Maximum Thompson NFA or capturing PikeVM states permitted per compiled
  /// regular expression (including `+ 2` capture-boundary states per capturing
  /// group in `sparql:replace`).
  final int maxRegexStates;

  /// Maximum Unicode scalar code points permitted in an input string tested by
  /// `sh:pattern`, `sparql:regex`, or `sparql:replace`.
  final int maxRegexInputLength;

  /// Maximum elements permitted in a traversed `SHACL-list`.
  final int maxListLength;

  /// Maximum active evaluation frames permitted on the runtime heap stack.
  final int maxActiveRecursionDepth;

  /// Maximum cumulative evaluation steps per validation or expression run
  /// (target scans, path hops, Thompson NFA / PikeVM state-register steps,
  /// `1 + (inputLength ~/ 64)` read-only string/IRI/hash scans, `1` step per
  /// materialized output UTF-16 code unit on string-building operators, and
  /// sequence/property-pair evaluations).
  final int maxEvaluationSteps;

  /// Maximum emitted or unrolled `ValidationResult` weight (`1 +
  /// cbdTripleCount + sum(detailSubtreeSize)`) and `ShapeAssignment` entries
  /// per validation run.
  final int maxValidationResults;

  /// Maximum inferred delta triples materialized during entailment.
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

  /// Excluded `sh:hasValue` had a `BlankNode` object carrying `shnex:*`,
  /// `sparql:*`, custom-function, `sh:select`, or `sh:sparqlExpr` triples and
  /// was compiled as a literal Core blank-node value check (SHACL 1.2 Node
  /// Expressions §8).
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
