import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

import '../protocol/sparql_exception.dart';

/// Base sealed exception thrown by `GraphStore` operations, redacting embedded
/// authority credentials (`//***@` and `%2F%2F***%40`) and escaping Unicode
/// `Bidi_Control` and control characters in diagnostic text.
sealed class GraphStoreException implements SparqlException {
  /// Bounded, credential-redacted representation of the target endpoint or
  /// graph IRI.
  @override
  final String redactedTarget;

  GraphStoreException._({required String target})
    : redactedTarget = formatDiagnosticExcerpt(target, maxCodeUnits: 512);

  /// Human-readable, log-safe description of the failure.
  @override
  String get message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Thrown when a `GraphStore` operation receives an unexpected HTTP status
/// code.
final class GraphStoreStatusException extends GraphStoreException {
  /// Unexpected HTTP status code returned by the remote endpoint.
  final int statusCode;

  /// HTTP method executed for the failed request (e.g., `'GET'`, `'PUT'`).
  final String method;

  /// Bounded (`<= 120` input UTF-16 code units), credential-redacted excerpt of
  /// the response body, or `''` when no body was present.
  final String responseExcerpt;

  /// Creates a [GraphStoreStatusException] for [method] against [target].
  GraphStoreStatusException({
    required this.statusCode,
    required this.method,
    required super.target,
    String responseBody = '',
  }) : responseExcerpt = formatDiagnosticExcerpt(responseBody),
       super._();

  @override
  String get message => responseExcerpt.isEmpty
      ? 'HTTP $statusCode for $method $redactedTarget.'
      : 'HTTP $statusCode for $method $redactedTarget: "$responseExcerpt"';
}

/// Thrown when a `GraphStore` response carries a missing, malformed, or
/// unsupported `Content-Type`, invalid UTF-8 or RDF syntax, an incompatible
/// RDF `version=` profile, or an invalid `Location` header.
final class GraphStoreFormatException extends GraphStoreException {
  /// HTTP method or store operation that encountered the format failure.
  final String method;

  /// Bounded, credential-redacted description of the underlying format error.
  final String causeMessage;

  /// Creates a [GraphStoreFormatException] for [method] against [target].
  GraphStoreFormatException({
    required this.method,
    required super.target,
    required String cause,
  }) : causeMessage = formatDiagnosticExcerpt(cause),
       super._();

  @override
  String get message =>
      'Invalid GSP response for $method $redactedTarget: $causeMessage';
}

/// Thrown when a `GraphStore` operation exceeds a configured resource quota
/// (such as `'maxResponseBytes'` on `GspHttpClient`).
final class GraphStoreQuotaException extends GraphStoreException {
  /// Name of the exceeded quota parameter (e.g., `'maxResponseBytes'`).
  final String limitName;

  /// Maximum permitted count for [limitName].
  final int maxAllowed;

  /// Observed count at the point [maxAllowed] was exceeded.
  final int observed;

  /// Creates a [GraphStoreQuotaException] for [limitName] against [target].
  GraphStoreQuotaException({
    required this.limitName,
    required this.maxAllowed,
    required this.observed,
    required super.target,
  }) : super._();

  @override
  String get message =>
      'Quota $limitName ($maxAllowed) exceeded (observed: $observed) for $redactedTarget.';
}

/// Thrown when an underlying network or HTTP client transport failure prevents
/// completing a `GraphStore` operation.
final class GraphStoreTransportException extends GraphStoreException {
  /// HTTP method that failed in transport.
  final String method;

  /// Bounded, credential-redacted description of the transport error.
  final String causeMessage;

  /// Creates a [GraphStoreTransportException] for [method] against [target].
  GraphStoreTransportException({
    required this.method,
    required super.target,
    required String cause,
  }) : causeMessage = formatDiagnosticExcerpt(cause, maxCodeUnits: 512),
       super._();

  @override
  String get message =>
      'Transport failure for $method $redactedTarget: $causeMessage';
}
