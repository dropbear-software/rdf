import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

import '../sparql_base_exception.dart';

/// Base sealed exception thrown by `GraphStore` operations, stripping `?query`
/// and `#fragment` suffixes, redacting embedded authority credentials (`//***@`
/// and `%2F%2F***%40`), and escaping Unicode `Bidi_Control` and control
/// characters in diagnostic text.
sealed class GraphStoreException implements SparqlException {
  /// Bounded, credential-redacted, query-stripped representation of the target
  /// endpoint or graph IRI.
  @override
  final String redactedTarget;

  GraphStoreException._({required String target})
    : redactedTarget = formatDiagnosticExcerpt(
        stripUrlQueryAndFragment(target),
        maxCodeUnits: 512,
      );

  /// Human-readable, log-safe description of the failure.
  @override
  String get message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Thrown when a `GraphStore` operation receives an unexpected HTTP status
/// code (including `404` on the unnamed default graph or unfollowed `3XX`
/// redirects).
final class GraphStoreStatusException extends GraphStoreException {
  /// Unexpected HTTP status code returned by the remote endpoint.
  final int statusCode;

  /// HTTP method executed for the failed request (e.g., `'GET'`, `'PUT'`).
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

  /// Creates a [GraphStoreStatusException] for [method] against [target].
  GraphStoreStatusException({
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

/// Thrown when a `GraphStore` response carries a missing, malformed, or
/// unsupported `Content-Type`, malformed or overrun `Content-Length`, invalid
/// UTF-8 or RDF syntax, an incompatible RDF `version=` profile, or an invalid
/// `Location` header.
final class GraphStoreFormatException extends GraphStoreException {
  /// HTTP method or store operation that encountered the format failure.
  final String method;

  /// Bounded, credential-redacted, query-scrubbed description of the underlying
  /// format error.
  final String causeMessage;

  /// Bounded (`<= 120` input UTF-16 code units), credential-redacted,
  /// query-scrubbed excerpt of the response body on body decode failures, or
  /// `''` when absent.
  final String responseExcerpt;

  /// Creates a [GraphStoreFormatException] for [method] against [target].
  GraphStoreFormatException({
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
      ? 'Invalid GSP response for $method $redactedTarget: $causeMessage'
      : 'Invalid GSP response for $method $redactedTarget: $causeMessage ("$responseExcerpt")';
}

/// Thrown when a `GraphStore` operation exceeds a configured resource quota
/// (such as `'maxResponseBytes'` or `'maxGraphTriples'` on `GspHttpClient`).
final class GraphStoreQuotaException extends GraphStoreException {
  /// Name of the exceeded quota parameter (e.g., `'maxResponseBytes'` or
  /// `'maxGraphTriples'`).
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

/// Thrown when a `GraphStore` request or response stream exceeds the active
/// `requestTimeout` or per-call `timeout`.
final class GraphStoreTimeoutException extends GraphStoreException {
  /// HTTP method or store operation that timed out.
  final String method;

  /// Configured deadline duration that elapsed before completion.
  final Duration timeout;

  /// Bounded, credential-redacted, query-scrubbed description of the phase that
  /// timed out.
  final String causeMessage;

  /// Creates a [GraphStoreTimeoutException] for [method] against [target].
  GraphStoreTimeoutException({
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
      'GSP request timed out after ${timeout.inMilliseconds}ms for $method $redactedTarget: $causeMessage';
}

/// Thrown when an underlying network or HTTP client transport failure (including
/// premature `200 OK` `Content-Length` truncation or browser redirect errors)
/// prevents completing a `GraphStore` operation.
final class GraphStoreTransportException extends GraphStoreException {
  /// HTTP method that failed in transport.
  final String method;

  /// Bounded, credential-redacted, query-scrubbed description of the transport
  /// error.
  final String causeMessage;

  /// Creates a [GraphStoreTransportException] for [method] against [target].
  GraphStoreTransportException({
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
