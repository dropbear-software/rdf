import 'dart:async';
import 'dart:typed_data';

import '../sparql_engine_exception.dart';
import 'http_transport_utils.dart' show discardStream, readBoundedStream;
import 'sparql_server_diagnostic.dart';

final RegExp _rdfCoordinatePattern = RegExp(
  r'\((?:line \d+, column \d+(?:, offset \d+)?|at offset \d+)\)',
);

/// Folds inbound HTTP server request [headers] in a single case-insensitive
/// pass.
///
/// Rejects duplicate `Content-Length` or `Content-Type` header entries (an
/// RFC 9112 §6.3 request-smuggling hazard) by populating
/// `duplicateHeaderError`, while comma-joining multiple `Content-Encoding` and
/// `Accept` entries per RFC 9110 §5.3.
({
  String? contentLength,
  String? contentType,
  String? contentEncoding,
  String? accept,
  String? duplicateHeaderError,
})
foldServerRequestHeaders(Map<String, String> headers) {
  var seenContentLength = false;
  String? contentLength;
  var seenContentType = false;
  String? contentType;
  String? contentEncoding;
  String? accept;

  for (final entry in headers.entries) {
    final keyLower = entry.key.toLowerCase();
    if (keyLower == 'content-length') {
      if (seenContentLength) {
        return (
          contentLength: null,
          contentType: null,
          contentEncoding: null,
          accept: null,
          duplicateHeaderError: 'Duplicate Content-Length header.',
        );
      }
      seenContentLength = true;
      contentLength = entry.value;
    } else if (keyLower == 'content-type') {
      if (seenContentType) {
        return (
          contentLength: null,
          contentType: null,
          contentEncoding: null,
          accept: null,
          duplicateHeaderError: 'Duplicate Content-Type header.',
        );
      }
      seenContentType = true;
      contentType = entry.value;
    } else if (keyLower == 'content-encoding') {
      final current = contentEncoding;
      contentEncoding = current == null
          ? entry.value
          : '$current, ${entry.value}';
    } else if (keyLower == 'accept') {
      final current = accept;
      accept = current == null ? entry.value : '$current, ${entry.value}';
    }
  }

  return (
    contentLength: contentLength,
    contentType: contentType,
    contentEncoding: contentEncoding,
    accept: accept,
    duplicateHeaderError: null,
  );
}

/// Thrown when an inbound HTTP server request body stream exceeds the remaining
/// handler `requestTimeout` budget.
final class ServerStreamTimeoutException implements Exception {
  /// Creates a [ServerStreamTimeoutException].
  const ServerStreamTimeoutException();
}

/// Reads at most [maxBytes] from an inbound server request [stream], enforcing
/// any remaining [requestTimeout] measured against [stopwatch].
///
/// Cancels the stream subscription and throws [ServerStreamTimeoutException]
/// when [requestTimeout] expires before EOF.
Future<Uint8List> readServerRequestStreamBounded(
  Stream<List<int>> stream, {
  required int maxBytes,
  required Duration? requestTimeout,
  required Stopwatch stopwatch,
}) async {
  if (requestTimeout == null) {
    return readBoundedStream(stream, maxBytes: maxBytes, throwOnOverflow: true);
  }

  final remaining = requestTimeout - stopwatch.elapsed;
  if (remaining <= Duration.zero) {
    discardStream(stream);
    throw const ServerStreamTimeoutException();
  }

  StreamSubscription<List<int>>? activeSub;
  var timedOut = false;
  final timeoutRace = Completer<Never>();
  timeoutRace.future.ignore();
  final timer = Timer(remaining, () {
    timedOut = true;
    final sub = activeSub;
    activeSub = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    if (!timeoutRace.isCompleted) {
      timeoutRace.completeError(const ServerStreamTimeoutException());
    }
  });

  final readFuture = readBoundedStream(
    stream,
    maxBytes: maxBytes,
    throwOnOverflow: true,
    onSubscriptionChanged: (sub) {
      activeSub = sub;
    },
  );
  unawaited(readFuture.then((_) {}, onError: (Object _) {}));

  try {
    return await Future.any<Uint8List>(<Future<Uint8List>>[
      readFuture,
      timeoutRace.future,
    ]);
  } on ServerStreamTimeoutException {
    rethrow;
  } on Object {
    if (timedOut) {
      throw const ServerStreamTimeoutException();
    }
    rethrow;
  } finally {
    timer.cancel();
    activeSub = null;
  }
}

/// Formats an RDF decoder [FormatException] into an allowlisted coordinate-only
/// diagnostic summary so uploaded tokens, prefixes, IRIs, and literals never
/// enter server telemetry logs.
String formatRedactedRdfSyntaxError(FormatException error) {
  final match = _rdfCoordinatePattern.firstMatch(error.message);
  final coords =
      match?.group(0) ??
      (error.offset != null ? '(at offset ${error.offset})' : '');
  return 'Invalid RDF payload syntax${coords.isEmpty ? '.' : ' $coords.'}';
}

/// Maps a local [SparqlEngineException] to its W3C HTTP server status code.
int sparqlEngineExceptionStatusCode(SparqlEngineException error) =>
    switch (error) {
      SparqlSyntaxException() || SparqlDatasetConflictException() => 400,
      SparqlEngineTimeoutException() => 503,
      SparqlEngineQuotaException() ||
      SparqlEngineUnexpectedResultException() ||
      SparqlEvaluationException() => 500,
    };

/// Delivers [diagnostic] synchronously in the caller's active `Zone` while
/// isolating any exception thrown by [onDiagnostic].
void emitServerDiagnostic(
  void Function(SparqlServerDiagnostic)? onDiagnostic,
  SparqlServerDiagnostic diagnostic,
) {
  if (onDiagnostic == null) {
    return;
  }
  try {
    onDiagnostic(diagnostic);
  } on Object {
    // Isolate telemetry observer errors so HTTP error responses always settle
    // cleanly.
  }
}
