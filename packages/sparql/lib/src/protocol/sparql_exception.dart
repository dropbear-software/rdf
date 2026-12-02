import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

/// Common exception interface shared by `GraphStoreException`,
/// [SparqlProtocolException], and `SparqlEngineException` so callers can catch
/// any SPARQL client or local engine failure with `on SparqlException` while
/// preserving per-hierarchy exhaustive switches.
abstract interface class SparqlException implements Exception {
  /// Bounded, credential-redacted, query-stripped endpoint or target label.
  String get redactedTarget;

  /// Human-readable, log-safe failure description.
  String get message;
}

/// Base sealed exception thrown by W3C SPARQL 1.2 Protocol query and update
/// operations, redacting embedded authority credentials (`//***@` and
/// `%2F%2F***%40`) and escaping Unicode `Bidi_Control` and control characters
/// in diagnostic text.
sealed class SparqlProtocolException implements SparqlException {
  @override
  final String redactedTarget;

  SparqlProtocolException._({required String target})
    : redactedTarget = formatDiagnosticExcerpt(target, maxCodeUnits: 512);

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

  /// HTTP method executed for the failed request (`'GET'` or `'POST'`).
  final String method;

  /// Bounded (`<= 120` input UTF-16 code units), credential-redacted excerpt of
  /// the response body, or `''` when no body was present.
  final String responseExcerpt;

  /// Query-stripped, credential-redacted `Location` header value on `3XX`
  /// redirect responses, or `null` when absent.
  final String? location;

  /// Sanitized `Retry-After` header value on `429` or `503` responses, or
  /// `null` when absent.
  final String? retryAfter;

  /// Creates a [SparqlStatusException] for [method] against [target].
  SparqlStatusException({
    required this.statusCode,
    required this.method,
    required super.target,
    String responseBody = '',
    String? location,
    String? retryAfter,
  }) : responseExcerpt = formatDiagnosticExcerpt(responseBody),
       location = location == null
           ? null
           : formatDiagnosticExcerpt(location, maxCodeUnits: 512),
       retryAfter = retryAfter == null
           ? null
           : formatDiagnosticExcerpt(retryAfter),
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
    if (responseExcerpt.isEmpty) {
      buf.write('.');
    } else {
      buf.write(': "$responseExcerpt"');
    }
    return buf.toString();
  }
}

/// Thrown when a SPARQL Protocol response carries a missing, malformed, or
/// unsupported `Content-Type`, malformed `Content-Length`, invalid UTF-8,
/// invalid `.srj` JSON/schema/cell quota, or invalid RDF graph syntax or
/// `version=` profile.
final class SparqlFormatException extends SparqlProtocolException {
  /// HTTP method or executor operation that encountered the format failure.
  final String method;

  /// Bounded, credential-redacted description of the underlying format error.
  final String causeMessage;

  /// Bounded (`<= 120` input UTF-16 code units), credential-redacted excerpt of
  /// the response body on `200 OK` header/body failures, or `''` when absent.
  final String responseExcerpt;

  /// Creates a [SparqlFormatException] for [method] against [target].
  SparqlFormatException({
    required this.method,
    required super.target,
    required String cause,
    String responseBody = '',
  }) : causeMessage = formatDiagnosticExcerpt(cause),
       responseExcerpt = formatDiagnosticExcerpt(responseBody),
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

  /// Bounded, credential-redacted explanation of the form mismatch.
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
       causeMessage = formatDiagnosticExcerpt(cause),
       super._();

  @override
  String get message =>
      'Unexpected SPARQL result ($actualKind) when expecting $expectedForm for $method $redactedTarget: $causeMessage';
}

/// Thrown when a SPARQL Protocol operation exceeds a configured resource quota
/// (such as `'maxResponseBytes'` on `SparqlQueryHttpClient`).
final class SparqlQuotaException extends SparqlProtocolException {
  /// Name of the exceeded quota parameter (e.g., `'maxResponseBytes'`).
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
  /// HTTP method that timed out (`'GET'` or `'POST'`).
  final String method;

  /// Configured deadline duration that elapsed before completion.
  final Duration timeout;

  /// Bounded, credential-redacted description of the phase that timed out.
  final String causeMessage;

  /// Creates a [SparqlTimeoutException] for [method] against [target].
  SparqlTimeoutException({
    required this.method,
    required this.timeout,
    required super.target,
    required String cause,
  }) : causeMessage = formatDiagnosticExcerpt(cause, maxCodeUnits: 512),
       super._();

  @override
  String get message =>
      'SPARQL request timed out after ${timeout.inMilliseconds}ms for $method $redactedTarget: $causeMessage';
}

/// Thrown when an underlying network or HTTP client transport failure (including
/// `BrowserClient` WHATWG Fetch `redirect: 'error'` rejections) prevents
/// completing a SPARQL Protocol operation.
final class SparqlTransportException extends SparqlProtocolException {
  /// HTTP method that failed in transport (`'GET'` or `'POST'`).
  final String method;

  /// Bounded, credential-redacted, query-scrubbed description of the transport
  /// error.
  final String causeMessage;

  /// Creates a [SparqlTransportException] for [method] against [target].
  SparqlTransportException({
    required this.method,
    required super.target,
    required String cause,
  }) : causeMessage = formatDiagnosticExcerpt(cause, maxCodeUnits: 512),
       super._();

  @override
  String get message =>
      'Transport failure for $method $redactedTarget: $causeMessage';
}

/// Package-internal helper that removes any `?query` or `#fragment` suffix from
/// [input] without allocating a `Uri` or importing `package:http`.
String stripUrlQueryAndFragment(String input) {
  for (var i = 0; i < input.length; i++) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x3F || cu == 0x23) {
      return input.substring(0, i);
    }
  }
  return input;
}

/// Package-internal helper that scans [text] for case-insensitive `http://` and
/// `https://` URL tokens and removes any `?query` or `#fragment` portion up to
/// the end of that URL token (delimited by whitespace, quotes, angle brackets,
/// or closing `)` / `]`).
String stripQueriesFromEmbeddedHttpUrls(String text) {
  if (!text.contains('?') && !text.contains('#')) {
    return text;
  }
  final buf = StringBuffer();
  final len = text.length;
  var i = 0;
  while (i < len) {
    final schemeLen = _matchHttpSchemeAt(text, i, len);
    if (schemeLen == 0) {
      buf.writeCharCode(text.codeUnitAt(i));
      i++;
      continue;
    }
    // Copy `http://` or `https://` and its authority/path up to `?`, `#`, or
    // token end delimiter.
    final urlEnd = i + schemeLen;
    buf.write(text.substring(i, urlEnd));
    i = urlEnd;
    while (i < len && !_isUrlTokenTerminator(text.codeUnitAt(i))) {
      final cu = text.codeUnitAt(i);
      if (cu == 0x3F || cu == 0x23) {
        // Skip `?query` and `#fragment` until the URL token ends.
        while (i < len && !_isUrlTokenTerminator(text.codeUnitAt(i))) {
          i++;
        }
        break;
      }
      buf.writeCharCode(cu);
      i++;
    }
  }
  return buf.toString();
}

/// Returns `7` for case-insensitive `'http://'`, `8` for `'https://'`, or `0`.
int _matchHttpSchemeAt(String s, int pos, int len) {
  if (pos + 7 > len) {
    return 0;
  }
  if ((s.codeUnitAt(pos) | 0x20) != 0x68 || // 'h'
      (s.codeUnitAt(pos + 1) | 0x20) != 0x74 || // 't'
      (s.codeUnitAt(pos + 2) | 0x20) != 0x74 || // 't'
      (s.codeUnitAt(pos + 3) | 0x20) != 0x70) {
    // 'p'
    return 0;
  }
  var idx = pos + 4;
  if ((s.codeUnitAt(idx) | 0x20) == 0x73) {
    // 's'
    idx++;
    if (idx + 3 > len) {
      return 0;
    }
  }
  if (s.codeUnitAt(idx) == 0x3A &&
      s.codeUnitAt(idx + 1) == 0x2F &&
      s.codeUnitAt(idx + 2) == 0x2F) {
    return (idx + 3) - pos;
  }
  return 0;
}

bool _isUrlTokenTerminator(int cu) =>
    cu <= 0x20 ||
    cu == 0x22 || // '"'
    cu == 0x27 || // "'"
    cu == 0x29 || // ')'
    cu == 0x3C || // '<'
    cu == 0x3E || // '>'
    cu == 0x5D; // ']'
