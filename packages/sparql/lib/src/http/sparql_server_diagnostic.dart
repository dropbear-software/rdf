import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

import '../sparql_base_exception.dart';

/// Processing lifecycle stage at which a `SparqlHttpHandler` or
/// `GspHttpHandler` request produced a diagnostic `4xx` or `5xx` response.
enum SparqlDiagnosticStage {
  /// Pre-dispatch HTTP method, URI, header, parameter, media-type, or payload
  /// syntax/quota validation.
  wireValidation,

  /// Handler-owned inbound request body stream reading, timeout, or `0`-byte
  /// probing.
  inboundStream,

  /// Bare `GET` or `HEAD` W3C Service Description `Accept` negotiation.
  serviceDescription,

  /// SPARQL Query dispatch, deadline check, or outbound query result framing.
  query,

  /// SPARQL Update dispatch or deadline check.
  update,

  /// GSP `get` or `head` store dispatch, deadline check, or outbound `Accept`
  /// negotiation.
  gspRead,

  /// GSP `put`, `merge`, or `create` store dispatch, deadline check, or minted
  /// IRI validation.
  gspWrite,

  /// GSP `delete` store dispatch or deadline check.
  gspDelete,
}

/// Structured, credential- and query-scrubbed telemetry event emitted via
/// `SparqlHttpHandler.onDiagnostic` or `GspHttpHandler.onDiagnostic` whenever a
/// matched request produces an HTTP `4xx` or `5xx` response.
///
/// Never emitted on `404 Not Found` route misses or absent GSP named-graph
/// `404` responses so multi-handler fallthrough routing and normal GSP probes
/// stay silent. Invoked synchronously inside the caller's active `Zone` of
/// `handle(...)`.
final class SparqlServerDiagnostic {
  /// HTTP `4xx` or `5xx` status code returned to the caller.
  final int statusCode;

  /// Sanitized HTTP method token (`<= 120` UTF-16 code units).
  final String method;

  /// Query- and fragment-stripped, credential-redacted canonical endpoint label
  /// (`scheme://[***@]host[:port]/path`).
  final String redactedTarget;

  /// Lifecycle stage at which the `4xx` or `5xx` response was produced.
  final SparqlDiagnosticStage stage;

  /// Elapsed wall-clock request duration at diagnostic emission.
  final Duration elapsed;

  /// Bounded (`<= 512` UTF-16 code units), credential-redacted,
  /// URL-query-scrubbed diagnostic message containing no raw SPARQL query/update
  /// text or uploaded RDF tokens.
  final String message;

  /// Optional underlying `SparqlEngineException`, `SparqlProtocolException`,
  /// `GraphStoreException`, or runtime error from a backing executor or store
  /// (`null` on pre-dispatch wire, stream, and payload `4xx` rejections).
  final Object? cause;

  /// Creates a sanitized [SparqlServerDiagnostic].
  SparqlServerDiagnostic({
    required this.statusCode,
    required String method,
    required String redactedTarget,
    required this.stage,
    required this.elapsed,
    required String message,
    this.cause,
  }) : method = formatDiagnosticExcerpt(method, maxCodeUnits: 120),
       redactedTarget = formatDiagnosticExcerpt(
         stripUrlQueryAndFragment(redactedTarget),
         maxCodeUnits: 512,
       ),
       message = formatDiagnosticExcerpt(
         stripQueriesFromEmbeddedHttpUrls(message),
         maxCodeUnits: 512,
       );

  @override
  String toString() =>
      'SparqlServerDiagnostic($statusCode $method $redactedTarget '
      '[${stage.name}, ${elapsed.inMicroseconds}us]: $message)';
}
