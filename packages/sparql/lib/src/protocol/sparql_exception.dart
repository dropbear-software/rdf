import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

import '../sparql_base_exception.dart';

/// Base sealed exception thrown by W3C SPARQL 1.2 Protocol query and update
/// operations, stripping `?query` and `#fragment` suffixes, redacting embedded
/// authority credentials (`//***@` and `%2F%2F***%40`), and escaping Unicode
/// `Bidi_Control` and control characters in diagnostic text.
sealed class SparqlProtocolException implements SparqlException {
  @override
  final String redactedTarget;

  SparqlProtocolException._({required String target})
    : redactedTarget = formatDiagnosticExcerpt(
        stripUrlQueryAndFragment(target),
        maxCodeUnits: 512,
      );

  @override
  String get message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Thrown when a SPARQL Protocol operation receives an unexpected HTTP status
/// code (non-`200` on queries, non-`2XX` on updates, or any unfollowed `3XX`
/// redirect when status headers are surfaced).
final class SparqlStatusException extends SparqlProtocolException {
  /// Unexpected HTTP status code returned by the remote endpoint.
  final int statusCode;

  /// HTTP method executed for the failed request (`'GET'`, `'POST'`, or
  /// `'QUERY'`).
  final String method;

  /// Bounded (`<= 120` input UTF-16 code units), credential-redacted,
  /// query-scrubbed excerpt of the response body, or `''` when no body was
  /// present.
  final String responseExcerpt;

  /// Query-stripped, credential-redacted `Location` header value on `3XX`
  /// redirect responses, or `null` when absent.
  final String? location;

  /// Sanitized `Retry-After` header value on `429` or `503` responses, or
  /// `null` when absent.
  final String? retryAfter;

  /// Sanitized RFC 9110 `Allow` header value on `405` responses, or `null`
  /// when absent or malformed.
  final String? allow;

  /// Creates a [SparqlStatusException] for [method] against [target].
  SparqlStatusException({
    required this.statusCode,
    required this.method,
    required super.target,
    String responseBody = '',
    String? location,
    String? retryAfter,
    String? allow,
  }) : responseExcerpt = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(responseBody),
       ),
       location = formatRedactedLocationHeader(location),
       retryAfter = sanitizeInboundRetryAfterField(retryAfter),
       allow = sanitizeInboundAllowHeader(allow),
       super._();

  @override
  String get message {
    final buf = StringBuffer('HTTP $statusCode for $method $redactedTarget');
    final loc = location;
    if (loc != null && loc.isNotEmpty) {
      buf.write(' (Location: $loc)');
    }
    final retry = retryAfter;
    if (retry != null && retry.isNotEmpty) {
      buf.write(' (Retry-After: $retry)');
    }
    final allowed = allow;
    if (allowed != null && allowed.isNotEmpty) {
      buf.write(' (Allow: $allowed)');
    }
    if (responseExcerpt.isEmpty) {
      buf.write('.');
    } else {
      buf.write(': "$responseExcerpt"');
    }
    return buf.toString();
  }
}

/// Thrown when a SPARQL Protocol response carries a missing, malformed, or
/// unsupported `Content-Type`, malformed or overrun `Content-Length`, invalid
/// UTF-8, invalid `.srj` JSON/schema/cell quota, or invalid RDF graph syntax or
/// `version=` profile.
final class SparqlFormatException extends SparqlProtocolException {
  /// HTTP method or executor operation that encountered the format failure.
  final String method;

  /// Bounded, credential-redacted, query-scrubbed description of the underlying
  /// format error.
  final String causeMessage;

  /// Bounded (`<= 120` input UTF-16 code units), credential-redacted,
  /// query-scrubbed excerpt of the response body on `200 OK` header/body
  /// failures, or `''` when absent.
  final String responseExcerpt;

  /// Creates a [SparqlFormatException] for [method] against [target].
  SparqlFormatException({
    required this.method,
    required super.target,
    required String cause,
    String responseBody = '',
  }) : causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
       ),
       responseExcerpt = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(responseBody),
       ),
       super._();

  @override
  String get message => responseExcerpt.isEmpty
      ? 'Invalid SPARQL response for $method $redactedTarget: $causeMessage'
      : 'Invalid SPARQL response for $method $redactedTarget: $causeMessage ("$responseExcerpt")';
}

/// Thrown when a response `Content-Type` or decoded `SparqlQueryResult` variant
/// belongs to a valid SPARQL/RDF family that does not match the typed executor
/// method (`select`, `ask`, `construct`, or `describe`).
final class SparqlUnexpectedResultException extends SparqlProtocolException {
  /// HTTP method or executor operation that received the mismatched result.
  final String method;

  /// Expected SPARQL query form (`'SELECT'`, `'ASK'`, `'CONSTRUCT'`, or
  /// `'DESCRIBE'`).
  final String expectedForm;

  /// Observed response media type or decoded result variant name.
  final String actualKind;

  /// Bounded, credential-redacted, query-scrubbed explanation of the form
  /// mismatch.
  final String causeMessage;

  /// Creates a [SparqlUnexpectedResultException] for [method] against [target].
  SparqlUnexpectedResultException({
    required this.method,
    required String expectedForm,
    required String actualKind,
    required super.target,
    required String cause,
  }) : expectedForm = formatDiagnosticExcerpt(expectedForm),
       actualKind = formatDiagnosticExcerpt(actualKind),
       causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
       ),
       super._();

  @override
  String get message =>
      'Unexpected SPARQL result ($actualKind) when expecting $expectedForm for $method $redactedTarget: $causeMessage';
}

/// Thrown when a SPARQL Protocol operation exceeds a configured resource quota
/// (such as `'maxResponseBytes'` or `'maxGraphTriples'` on
/// `SparqlQueryHttpClient`).
final class SparqlQuotaException extends SparqlProtocolException {
  /// Name of the exceeded quota parameter (e.g., `'maxResponseBytes'` or
  /// `'maxGraphTriples'`).
  final String limitName;

  /// Maximum permitted count for [limitName].
  final int maxAllowed;

  /// Observed count at the point [maxAllowed] was exceeded.
  final int observed;

  /// Creates a [SparqlQuotaException] for [limitName] against [target].
  SparqlQuotaException({
    required this.limitName,
    required this.maxAllowed,
    required this.observed,
    required super.target,
  }) : super._();

  @override
  String get message =>
      'Quota $limitName ($maxAllowed) exceeded (observed: $observed) for $redactedTarget.';
}

/// Thrown when a SPARQL Protocol request or response stream exceeds the active
/// `requestTimeout` or per-call `timeout`.
final class SparqlTimeoutException extends SparqlProtocolException {
  /// HTTP method that timed out (`'GET'`, `'POST'`, or `'QUERY'`).
  final String method;

  /// Configured deadline duration that elapsed before completion.
  final Duration timeout;

  /// Bounded, credential-redacted, query-scrubbed description of the phase that
  /// timed out.
  final String causeMessage;

  /// Creates a [SparqlTimeoutException] for [method] against [target].
  SparqlTimeoutException({
    required this.method,
    required this.timeout,
    required super.target,
    required String cause,
  }) : causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
         maxCodeUnits: 512,
       ),
       super._();

  @override
  String get message =>
      'SPARQL request timed out after ${timeout.inMilliseconds}ms for $method $redactedTarget: $causeMessage';
}

/// Thrown when an underlying network or HTTP client transport failure (including
/// premature `200 OK` `Content-Length` truncation or `BrowserClient` WHATWG
/// Fetch `redirect: 'error'` rejections) prevents completing a SPARQL Protocol
/// operation.
final class SparqlTransportException extends SparqlProtocolException {
  /// HTTP method that failed in transport (`'GET'`, `'POST'`, or `'QUERY'`).
  final String method;

  /// Bounded, credential-redacted, query-scrubbed description of the transport
  /// error.
  final String causeMessage;

  /// Creates a [SparqlTransportException] for [method] against [target].
  SparqlTransportException({
    required this.method,
    required super.target,
    required String cause,
  }) : causeMessage = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(cause),
         maxCodeUnits: 512,
       ),
       super._();

  @override
  String get message =>
      'Transport failure for $method $redactedTarget: $causeMessage';
}
