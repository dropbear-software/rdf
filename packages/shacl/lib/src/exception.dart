/// Closed `sealed` exception hierarchy ([ShaclException]), extension-profile
/// identifiers ([ShaclExtensionProfile]), quota-breach identifiers
/// ([ShaclQuotaKind]), and scrubbed cycle-trace frames
/// ([ShaclEvaluationFrame]).
///
/// All diagnostic payloads are scrubbed at construction time via
/// [scrubDiagnosticIri], [scrubDiagnosticTerm], [scrubDiagnosticPath], and
/// [formatDiagnosticExcerpt]. Resource-ceiling breaches ([ShaclQuotaException])
/// remain distinct from 3-valued SHACL evaluation failures
/// ([ShaclEvaluationFailureException]) so existential combinators such as
/// `sh:someValue` can never swallow a denial-of-service abort.
///
/// @docImport 'quotas.dart';
library;

import 'package:rdf_dart/rdf_dart.dart';

import 'diagnostics.dart';
import 'model/shacl_ast.dart';

/// Maximum number of evaluation frames retained in a
/// [ShaclEvaluationFailureException] cycle trace (`32` head + `32` tail).
const int kMaxEvaluationTraceFrames = 64;

/// Companion W3C SHACL 1.2 extension profiles that fail closed when active in a
/// Core-only validation run.
enum ShaclExtensionProfile {
  /// W3C SHACL 1.2 Node Expressions (`sh:expression`, `sh:nodeByExpression`,
  /// `sh:TripleTermExpression`, or non-empty blank-node `evalExpr`).
  nodeExpressions,

  /// Dynamic SHACL expression-valued constraint parameters (`shnex:*` or
  /// `sparql:*` blank-node expressions inside Core constraint parameter slots).
  dynamicShacl,

  /// W3C SHACL 1.2 SPARQL-Related Features (`sh:sparql`, `sh:target`,
  /// `sh:select`, or `sh:sparqlExpr`).
  sparql,

  /// Unmet `sh:entailment` regime without a supporting
  /// `ShaclEntailmentStrategy` or `assumedEntailments` entry.
  entailment,

  /// Non-Core user-defined `sh:ConstraintComponent` parameter predicates.
  customConstraintComponent,
}

/// Resource ceiling identifier carried by [ShaclQuotaException].
enum ShaclQuotaKind {
  /// Exceeded `ShaclQuotas.maxImports`.
  maxImports,

  /// Exceeded `ShaclQuotas.maxImportDepth`.
  maxImportDepth,

  /// Exceeded `ShaclQuotas.maxTotalShapesTriples`.
  maxTotalShapesTriples,

  /// Exceeded `ShaclQuotas.maxCompileDepth`.
  maxCompileDepth,

  /// Exceeded `ShaclQuotas.maxRegexPatternLength`.
  maxRegexPatternLength,

  /// Exceeded `ShaclQuotas.maxRegexStates`.
  maxRegexStates,

  /// Exceeded `ShaclQuotas.maxRegexInputLength`.
  maxRegexInputLength,

  /// Encountered a valid closed-group XPath backreference (`\1`–`\9` or
  /// `\10+`), disallowed (`limit: 0`) by the linear-time Thompson NFA engine.
  regexBackreference,

  /// Exceeded `ShaclQuotas.maxListLength`.
  maxListLength,

  /// Exceeded `ShaclQuotas.maxActiveRecursionDepth`.
  maxActiveRecursionDepth,

  /// Exceeded `ShaclQuotas.maxEvaluationSteps`.
  maxEvaluationSteps,

  /// Exceeded `ShaclQuotas.maxValidationResults`.
  maxValidationResults,

  /// Exceeded `ShaclQuotas.maxEntailedTriples`.
  maxEntailedTriples,
}

/// PII-scrubbed evaluation stack frame recorded in
/// [ShaclEvaluationFailureException.redactedTrace].
final class ShaclEvaluationFrame {
  /// Creates a [ShaclEvaluationFrame], scrubbing any supplied [shape],
  /// [focusNode], [path], [functionIri], and [predicate] at construction time.
  ShaclEvaluationFrame({
    RdfSubject? shape,
    RdfTerm? focusNode,
    ShaclPath? path,
    Iri? functionIri,
    Iri? predicate,
  }) : redactedShape = shape == null ? null : scrubDiagnosticTerm(shape),
       redactedFocusNode = focusNode == null
           ? null
           : scrubDiagnosticTerm(focusNode),
       redactedPath = path == null ? null : scrubDiagnosticPath(path),
       redactedFunctionIri = functionIri == null
           ? null
           : scrubDiagnosticIri(functionIri),
       redactedPredicate = predicate == null
           ? null
           : scrubDiagnosticIri(predicate);

  /// Scrubbed shape identifier (`<= 256` UTF-16 code units), if inside a shape.
  final String? redactedShape;

  /// Scrubbed focus-node representation (`<= 256` UTF-16 code units), if bound.
  final String? redactedFocusNode;

  /// Scrubbed SPARQL-syntax property path (`<= 256` UTF-16 code units), if
  /// evaluating a property shape or path expression.
  final String? redactedPath;

  /// Scrubbed expression function IRI (`<= 256` UTF-16 code units), if
  /// evaluating an expression operator or custom function.
  final String? redactedFunctionIri;

  /// Scrubbed slot or parameter predicate IRI (`<= 256` UTF-16 code units), if
  /// evaluating a shape/constraint expression slot or derived predicate.
  final String? redactedPredicate;

  @override
  String toString() {
    if (redactedShape != null &&
        redactedFocusNode != null &&
        redactedFunctionIri == null &&
        redactedPredicate == null) {
      return redactedPath == null
          ? '($redactedShape, $redactedFocusNode)'
          : '($redactedShape, $redactedFocusNode, path: $redactedPath)';
    }
    final parts = <String>[
      if (redactedShape != null) 'shape: $redactedShape',
      if (redactedFocusNode != null) 'focusNode: $redactedFocusNode',
      if (redactedPath != null) 'path: $redactedPath',
      if (redactedFunctionIri != null) 'function: <$redactedFunctionIri>',
      if (redactedPredicate != null) 'predicate: <$redactedPredicate>',
    ];
    return '(${parts.join(', ')})';
  }
}

/// Closed root exception hierarchy for all SHACL 1.2 assembly, compilation,
/// evaluation, and quota failures.
sealed class ShaclException implements Exception {
  /// Scrubbed human-readable diagnostic summary.
  String get message;
}

/// Exception thrown when a shapes graph violates a W3C SHACL 1.2 Core §6.12 or
/// Node Expressions syntax rule.
final class ShaclIllFormedShapesGraphException extends ShaclException {
  /// Creates a [ShaclIllFormedShapesGraphException] with a scrubbed [message].
  ///
  /// Any supplied [subject] and [predicate] are redacted at construction time.
  ShaclIllFormedShapesGraphException(
    String message, {
    this.syntaxRuleId,
    RdfTerm? subject,
    Iri? predicate,
  }) : message = formatDiagnosticExcerpt(message, maxCodeUnits: 256),
       redactedSubject = subject == null ? null : scrubDiagnosticTerm(subject),
       redactedPredicate = predicate == null
           ? null
           : scrubDiagnosticIri(predicate);

  /// The W3C SHACL 1.2 syntax rule identifier violated by the shapes graph, if
  /// applicable.
  ///
  /// Examples include `'minCount-datatype'`, `'path-non-recursive'`,
  /// `'pattern-regex'`, and `'IfExpression-syntax'`.
  final String? syntaxRuleId;

  /// Scrubbed offending shapes-graph subject or node, if available.
  final String? redactedSubject;

  /// Scrubbed offending predicate IRI, if available.
  final String? redactedPredicate;

  @override
  final String message;

  @override
  String toString() {
    final buf = StringBuffer('ShaclIllFormedShapesGraphException');
    final meta = <String>[
      if (syntaxRuleId != null) 'rule: $syntaxRuleId',
      if (redactedSubject != null) 'subject: $redactedSubject',
      if (redactedPredicate != null) 'predicate: <$redactedPredicate>',
    ];
    if (meta.isNotEmpty) {
      buf.write('(${meta.join(', ')})');
    }
    buf.write(': $message');
    return buf.toString();
  }
}

/// Thrown when an active unenabled SHACL 1.2 extension hook or unhandled
/// `sh:entailment` regime is encountered (failing closed rather than returning
/// false-positive conformance).
final class ShaclUnsupportedProfileException extends ShaclException {
  /// Creates a [ShaclUnsupportedProfileException], scrubbing [message],
  /// [subject], and [predicate] at construction time.
  ShaclUnsupportedProfileException(
    String message, {
    required this.profile,
    RdfTerm? subject,
    Iri? predicate,
  }) : message = formatDiagnosticExcerpt(message, maxCodeUnits: 256),
       redactedSubject = subject == null ? null : scrubDiagnosticTerm(subject),
       redactedPredicate = predicate == null
           ? null
           : scrubDiagnosticIri(predicate);

  /// Companion SHACL 1.2 profile required to evaluate the construct.
  final ShaclExtensionProfile profile;

  /// Scrubbed subject or shape carrying the extension hook, if available.
  final String? redactedSubject;

  /// Scrubbed extension predicate or regime IRI, if available.
  final String? redactedPredicate;

  @override
  final String message;

  @override
  String toString() {
    final meta = <String>[
      'profile: ${profile.name}',
      if (redactedSubject != null) 'subject: $redactedSubject',
      if (redactedPredicate != null) 'predicate: <$redactedPredicate>',
    ];
    return 'ShaclUnsupportedProfileException(${meta.join(', ')}): $message';
  }
}

/// Thrown during `assembleShapesGraph` / `assembleShapesGraphAsync` on
/// unresolved `owl:imports` / `sh:shapesGraph` IRIs, malformed ontology header
/// triples, `owl:incompatibleWith` clashes, or named-series `owl:versionIRI`
/// conflicts.
final class ShaclImportsException extends ShaclException {
  /// Creates a [ShaclImportsException], scrubbing [message], [importIri], and
  /// optional [conflictingIri] at construction time.
  ShaclImportsException(
    String message, {
    required Iri importIri,
    Iri? conflictingIri,
  }) : message = formatDiagnosticExcerpt(message, maxCodeUnits: 256),
       redactedImportIri = scrubDiagnosticIri(importIri),
       redactedConflictingIri = conflictingIri == null
           ? null
           : scrubDiagnosticIri(conflictingIri);

  /// Scrubbed import or ontology IRI that failed assembly.
  final String redactedImportIri;

  /// Scrubbed conflicting ontology or version IRI, if caused by an OWL 2 §3.4
  /// version or incompatibility clash.
  final String? redactedConflictingIri;

  @override
  final String message;

  @override
  String toString() {
    final conflict = redactedConflictingIri == null
        ? ''
        : ', conflict: <$redactedConflictingIri>';
    return 'ShaclImportsException(import: <$redactedImportIri>$conflict): '
        '$message';
  }
}

/// Exception thrown when validation or node-expression evaluation produces an
/// unsuppressed SHACL 1.2 evaluation failure.
///
/// Evaluation failures arise from unguarded recursion cycles, runtime type or
/// cardinality errors in node expressions and dynamic constraint parameters,
/// invalid dynamic `sh:deactivated` results, or inconsistent entailed data
/// graphs.
final class ShaclEvaluationFailureException extends ShaclException {
  /// Creates a [ShaclEvaluationFailureException], middle-eliding [trace] to at
  /// most `64` unmodifiable frames (`32` head + `32` tail).
  ShaclEvaluationFailureException(
    String message, {
    Iterable<ShaclEvaluationFrame> trace = const <ShaclEvaluationFrame>[],
  }) : message = formatDiagnosticExcerpt(message, maxCodeUnits: 256),
       redactedTrace = _elideConstructedFrames(trace);

  /// Middle-elided (`<= 64` frames: `32` head + `32` tail) unmodifiable
  /// evaluation trace.
  final List<ShaclEvaluationFrame> redactedTrace;

  @override
  final String message;

  /// Copies [frames] into an unmodifiable list, middle-eliding traces longer
  /// than [kMaxEvaluationTraceFrames] to the first `32` and last `32` frames.
  static List<ShaclEvaluationFrame> _elideConstructedFrames(
    Iterable<ShaclEvaluationFrame> frames,
  ) {
    final list = frames is List<ShaclEvaluationFrame>
        ? frames
        : frames.toList();
    if (list.length <= kMaxEvaluationTraceFrames) {
      return List<ShaclEvaluationFrame>.unmodifiable(list);
    }
    const half = kMaxEvaluationTraceFrames ~/ 2;
    return List<ShaclEvaluationFrame>.unmodifiable(<ShaclEvaluationFrame>[
      ...list.sublist(0, half),
      ...list.sublist(list.length - half),
    ]);
  }

  @override
  String toString() {
    if (redactedTrace.isEmpty) {
      return 'ShaclEvaluationFailureException: $message';
    }
    return 'ShaclEvaluationFailureException(frames: ${redactedTrace.length}): '
        '$message [${redactedTrace.join(' -> ')}]';
  }
}

/// Unscrubbed evaluation-frame fields collected on the active evaluation spine
/// before middle-elision and diagnostic redaction.
typedef RawEvaluationFrame = ({
  RdfSubject? shape,
  RdfTerm? focusNode,
  ShaclPath? path,
  Iri? functionIri,
  Iri? predicate,
});

/// Middle-elides [rawFrames] to at most [kMaxEvaluationTraceFrames] entries
/// (`32` head + `32` tail) and scrubs the retained frames into an unmodifiable
/// list of [ShaclEvaluationFrame]s.
List<ShaclEvaluationFrame> buildElidedEvaluationFrames(
  List<RawEvaluationFrame> rawFrames,
) {
  if (rawFrames.isEmpty) {
    return const <ShaclEvaluationFrame>[];
  }
  const half = kMaxEvaluationTraceFrames ~/ 2;
  final Iterable<RawEvaluationFrame> selected =
      rawFrames.length <= kMaxEvaluationTraceFrames
      ? rawFrames
      : <RawEvaluationFrame>[
          ...rawFrames.sublist(0, half),
          ...rawFrames.sublist(rawFrames.length - half),
        ];
  return List<ShaclEvaluationFrame>.unmodifiable(
    selected.map(
      (entry) => ShaclEvaluationFrame(
        shape: entry.shape,
        focusNode: entry.focusNode,
        path: entry.path,
        functionIri: entry.functionIri,
        predicate: entry.predicate,
      ),
    ),
  );
}

/// Thrown uncaught whenever a compile-time or runtime [ShaclQuotas] ceiling (or
/// the `limit: 0` XPath backreference restriction) is breached.
final class ShaclQuotaException extends ShaclException {
  /// Creates a [ShaclQuotaException] recording [kind], [limit], and [observed].
  ShaclQuotaException(
    String message, {
    required this.kind,
    required this.limit,
    required this.observed,
  }) : message = formatDiagnosticExcerpt(message, maxCodeUnits: 256);

  /// Specific quota ceiling that was breached.
  final ShaclQuotaKind kind;

  /// Configured ceiling (`0` for [ShaclQuotaKind.regexBackreference]).
  final int limit;

  /// Observed value (or 1-based capture-group number for
  /// [ShaclQuotaKind.regexBackreference]) that triggered the breach.
  final int observed;

  @override
  final String message;

  @override
  String toString() =>
      'ShaclQuotaException(${kind.name}, limit: $limit, observed: $observed): '
      '$message';
}
