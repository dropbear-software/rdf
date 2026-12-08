import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

import 'sparql_base_exception.dart';

/// Base sealed exception thrown by local SPARQL 1.2 evaluation and storage
/// engines (such as `OxigraphStore` or custom in-process executors), disjoint
/// from HTTP client/wire `SparqlProtocolException` and `GraphStoreException`.
///
/// All string fields strip `?query` and `#fragment` suffixes from
/// [redactedTarget] and embedded `http(s)://` URLs, redact authority
/// credentials (`//***@` and `%2F%2F***%40`), and escape control and Unicode
/// `Bidi_Control` characters.
sealed class SparqlEngineException implements SparqlException {
  @override
  final String redactedTarget;

  SparqlEngineException._({required String target})
    : redactedTarget = formatDiagnosticExcerpt(
        stripUrlQueryAndFragment(target),
        maxCodeUnits: 512,
      );

  @override
  String get message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Thrown when a SPARQL 1.2 query or update string fails lexical or grammar
/// parsing (mapped to HTTP `400 Bad Request` by `SparqlHttpHandler` and
/// `GspHttpHandler`).
final class SparqlSyntaxException extends SparqlEngineException {
  /// Sanitized engine operation name (e.g., `'query'` or `'update'`).
  final String operation;

  /// Bounded, credential-redacted, query-scrubbed syntax failure description.
  final String causeMessage;

  /// Creates a [SparqlSyntaxException] for [operation] against [target].
  SparqlSyntaxException({
    required String operation,
    required super.target,
    required String cause,
  }) : operation = formatDiagnosticExcerpt(operation, maxCodeUnits: 120),
       causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
         maxCodeUnits: 512,
       ),
       super._();

  @override
  String get message =>
      'SPARQL syntax error during $operation on $redactedTarget: $causeMessage';
}

/// Thrown when a SPARQL Update combines a non-empty protocol
/// `SparqlUpdateDataset` (`using-graph-uri` / `using-named-graph-uri`) with
/// inline `USING`, `USING NAMED`, or `WITH` clauses per W3C SPARQL 1.2 Protocol
/// §2.3.3 (mapped to HTTP `400 Bad Request` by `SparqlHttpHandler` and
/// `GspHttpHandler`).
final class SparqlDatasetConflictException extends SparqlEngineException {
  /// Sanitized engine operation name (typically `'update'`).
  final String operation;

  /// Bounded, credential-redacted, query-scrubbed conflict explanation.
  final String causeMessage;

  /// Creates a [SparqlDatasetConflictException] for [operation] against
  /// [target].
  SparqlDatasetConflictException({
    required String operation,
    required super.target,
    required String cause,
  }) : operation = formatDiagnosticExcerpt(operation, maxCodeUnits: 120),
       causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
         maxCodeUnits: 512,
       ),
       super._();

  @override
  String get message =>
      'SPARQL dataset conflict during $operation on $redactedTarget: $causeMessage';
}

/// Thrown when a local SPARQL or storage operation exceeds its permit-queue
/// wait or execution [timeout] (mapped to HTTP `503 Service Unavailable` by
/// `SparqlHttpHandler` and `GspHttpHandler`).
final class SparqlEngineTimeoutException extends SparqlEngineException {
  /// Sanitized engine operation name (e.g., `'query'`, `'update'`, or
  /// `'length'`).
  final String operation;

  /// Configured deadline duration that elapsed before completion.
  final Duration timeout;

  /// Bounded, credential-redacted, query-scrubbed description of the phase that
  /// timed out.
  final String causeMessage;

  /// Creates a [SparqlEngineTimeoutException] for [operation] against [target].
  SparqlEngineTimeoutException({
    required String operation,
    required this.timeout,
    required super.target,
    required String cause,
  }) : operation = formatDiagnosticExcerpt(operation, maxCodeUnits: 120),
       causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
         maxCodeUnits: 512,
       ),
       super._();

  @override
  String get message =>
      'SPARQL engine timed out after ${timeout.inMilliseconds}ms during $operation on $redactedTarget: $causeMessage';
}

/// Thrown when a local SPARQL or storage operation exceeds a configured
/// resource quota such as `'maxResultBytes'` (mapped to HTTP
/// `500 Internal Server Error` by `SparqlHttpHandler` and `GspHttpHandler`).
final class SparqlEngineQuotaException extends SparqlEngineException {
  /// Sanitized name of the exceeded quota parameter (e.g., `'maxResultBytes'`).
  final String limitName;

  /// Maximum permitted count for [limitName].
  final int maxAllowed;

  /// Exact count observed when [maxAllowed] was exceeded, or `null` when
  /// streaming serialization aborted upon overflow without computing the full
  /// unbounded size.
  final int? observed;

  /// Creates a [SparqlEngineQuotaException] for [limitName] against [target].
  SparqlEngineQuotaException({
    required String limitName,
    required this.maxAllowed,
    this.observed,
    required super.target,
  }) : limitName = formatDiagnosticExcerpt(limitName, maxCodeUnits: 120),
       super._();

  @override
  String get message => observed == null
      ? 'Engine quota $limitName ($maxAllowed) exceeded on $redactedTarget.'
      : 'Engine quota $limitName ($maxAllowed) exceeded (observed: $observed) on $redactedTarget.';
}

/// Thrown when a typed local executor method (`select`, `ask`, `construct`, or
/// `describe`) receives a valid SPARQL result variant that does not match
/// [expectedForm] (mapped to HTTP `500 Internal Server Error` by
/// `SparqlHttpHandler` and `GspHttpHandler`).
final class SparqlEngineUnexpectedResultException
    extends SparqlEngineException {
  /// Sanitized engine operation name (`'SELECT'`, `'ASK'`, `'CONSTRUCT'`, or
  /// `'DESCRIBE'`).
  final String operation;

  /// Expected SPARQL query form.
  final String expectedForm;

  /// Observed result variant kind (`'SELECT'`, `'ASK'`, or `'GRAPH'`).
  final String actualKind;

  /// Bounded, credential-redacted, query-scrubbed explanation of the mismatch.
  final String causeMessage;

  /// Creates a [SparqlEngineUnexpectedResultException] for [operation] against
  /// [target].
  SparqlEngineUnexpectedResultException({
    required String operation,
    required String expectedForm,
    required String actualKind,
    required super.target,
    required String cause,
  }) : operation = formatDiagnosticExcerpt(operation, maxCodeUnits: 120),
       expectedForm = formatDiagnosticExcerpt(expectedForm, maxCodeUnits: 120),
       actualKind = formatDiagnosticExcerpt(actualKind, maxCodeUnits: 120),
       causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
         maxCodeUnits: 512,
       ),
       super._();

  @override
  String get message =>
      'Unexpected SPARQL engine result ($actualKind) when expecting $expectedForm during $operation on $redactedTarget: $causeMessage';
}

/// Thrown when a local SPARQL or storage engine encounters an evaluation
/// failure, storage error, internal decode error, or caught native panic
/// (mapped to HTTP `500 Internal Server Error` by `SparqlHttpHandler` and
/// `GspHttpHandler`).
final class SparqlEvaluationException extends SparqlEngineException {
  /// Sanitized engine operation name (e.g., `'query'` or `'update'`).
  final String operation;

  /// Bounded, credential-redacted, query-scrubbed evaluation failure message.
  final String causeMessage;

  /// Creates a [SparqlEvaluationException] for [operation] against [target].
  SparqlEvaluationException({
    required String operation,
    required super.target,
    required String cause,
  }) : operation = formatDiagnosticExcerpt(operation, maxCodeUnits: 120),
       causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
         maxCodeUnits: 512,
       ),
       super._();

  @override
  String get message =>
      'SPARQL evaluation failure during $operation on $redactedTarget: $causeMessage';
}
