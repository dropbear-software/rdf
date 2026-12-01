import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show CaseInsensitiveMap;
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

import '../byte_budget_transformer.dart';
import '../protocol/sparql_exception.dart';

/// Validates [iri] as a canonical HTTP/HTTPS endpoint IRI and converts it to a
/// `dart:core` [Uri] with verified path fidelity.
///
/// Shared by both GSP (`validateStoreIri`, with `allowQuery: false`) and SPARQL
/// 1.2 Protocol (`validateProtocolEndpointIri`, with `allowQuery: true`).
///
/// Enforces:
/// 1. Fragment-free absolute IRI (`iri.isAbsoluteIri`).
/// 2. Case-insensitive `http` or `https` scheme and non-empty `host`.
/// 3. Optional rejection of `?query` when [allowQuery] is `false`.
/// 4. Rejection of literal or percent-encoded `.` / `..` dot segments via
///    [containsDotSegment].
/// 5. Path-fidelity verification against [Iri.toUriString] so percent-encoded
///    unreserved octets (such as `%7E` vs. `~`) are not silently rewritten by
///    `dart:core` [Uri] normalization.
Uri validateHttpEndpointBase(
  Iri iri, {
  required String argName,
  required bool allowQuery,
}) {
  if (!iri.isAbsoluteIri) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName must be an absolute IRI without a #fragment.',
    );
  }
  final schemeLower = iri.scheme.toLowerCase();
  if (schemeLower != 'http' && schemeLower != 'https') {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName must use the http or https scheme.',
    );
  }
  final host = iri.host;
  if (host == null || host.isEmpty) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName must have a non-empty host.',
    );
  }
  if (!allowQuery && iri.hasQuery) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName must not contain a ?query component.',
    );
  }
  if (containsDotSegment(iri.path)) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName path must not contain "." or ".." dot segments.',
    );
  }

  final String expectedUriString;
  final Uri uri;
  try {
    expectedUriString = iri.toUriString();
    uri = iri.toUri();
  } on UnsupportedError catch (e) {
    throw ArgumentError.value(iri, argName, e.message);
  } on FormatException catch (e) {
    throw ArgumentError.value(iri, argName, e.message);
  }

  final expectedUriPath = extractUriPathFromValidatedUri(expectedUriString);
  if (uri.path != expectedUriPath) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName path contains percent-encoded unreserved octets normalized by dart:core Uri.',
    );
  }
  return uri;
}

/// Returns `true` if `'/'`-delimited [path] contains any literal or
/// case-insensitive percent-encoded `.` or `..` dot segment (`%2e`, `%2e%2e`,
/// `.%2e`, `%2e.`).
bool containsDotSegment(String path) {
  if (path.isEmpty) {
    return false;
  }
  final len = path.length;
  var segStart = 0;
  while (segStart <= len) {
    var segEnd = path.indexOf('/', segStart);
    if (segEnd < 0) {
      segEnd = len;
    }
    if (_isDotOrDoubleDotSegment(path, segStart, segEnd)) {
      return true;
    }
    if (segEnd == len) {
      break;
    }
    segStart = segEnd + 1;
  }
  return false;
}

/// Checks whether `path[start..end)` decodes exclusively to 1 or 2 `'.'`
/// characters (`0x2E` or `%2E`/`%2e`).
bool _isDotOrDoubleDotSegment(String path, int start, int end) {
  if (start == end) {
    return false;
  }
  var dots = 0;
  var i = start;
  while (i < end) {
    final cu = path.codeUnitAt(i);
    if (cu == 0x2E) {
      dots++;
      i++;
    } else if (i + 2 < end &&
        cu == 0x25 &&
        path.codeUnitAt(i + 1) == 0x32 &&
        (path.codeUnitAt(i + 2) | 0x20) == 0x65) {
      dots++;
      i += 3;
    } else {
      return false;
    }
    if (dots > 2) {
      return false;
    }
  }
  return dots == 1 || dots == 2;
}

/// Extracts the raw URI path slice from an already-validated `http`/`https`
/// [uriString] (`scheme://authority[/path][?query][#fragment]`) without
/// invoking `Uri.parse` normalization.
String extractUriPathFromValidatedUri(String uriString) {
  final schemeColon = uriString.indexOf(':');
  final authStart = schemeColon + 3; // past '://'
  final pathStart = uriString.indexOf('/', authStart);
  var pathEnd = uriString.length;
  for (var i = authStart; i < uriString.length; i++) {
    final cu = uriString.codeUnitAt(i);
    if (cu == 0x3F || cu == 0x23) {
      pathEnd = i;
      break;
    }
  }
  if (pathStart < 0 || pathStart >= pathEnd) {
    return '';
  }
  return uriString.substring(pathStart, pathEnd);
}

/// Strips `userInfo`, `?query`, and `#fragment` from a validated `http`/`https`
/// [endpointIri] via direct string slicing, returning the clean base [Iri] used
/// to resolve relative IRIs in `CONSTRUCT` / `DESCRIBE` responses without
/// leaking endpoint credentials or API keys into decoded RDF graph terms.
///
/// Note: Direct pre-`'?'`/`'#'` slicing is used instead of `Uri.replace`,
/// because `Uri.replace(query: '')` leaves a trailing `'?'` while
/// `Uri.replace(query: null)` is a no-op that retains the existing query.
Iri stripUriUserInfoQueryAndFragment(Iri endpointIri) {
  final raw = endpointIri.value;
  final schemeColon = raw.indexOf(':');
  final authStart = schemeColon + 3; // past '://'

  var authEnd = raw.length;
  var pathEnd = raw.length;
  for (var i = authStart; i < raw.length; i++) {
    final cu = raw.codeUnitAt(i);
    if (cu == 0x2F && authEnd == raw.length) {
      // First '/' terminates authority, but path continues until '?' or '#'.
      authEnd = i;
    } else if (cu == 0x3F || cu == 0x23) {
      if (authEnd == raw.length) {
        authEnd = i;
      }
      pathEnd = i;
      break;
    }
  }

  var atIdx = -1;
  for (var i = authStart; i < authEnd; i++) {
    if (raw.codeUnitAt(i) == 0x40) {
      atIdx = i;
    }
  }

  if (atIdx < 0 && pathEnd == raw.length) {
    return endpointIri;
  }
  if (atIdx < 0) {
    return Iri.parse(raw.substring(0, pathEnd));
  }
  return Iri.parse(
    '${raw.substring(0, authStart)}${raw.substring(atIdx + 1, pathEnd)}',
  );
}

/// Formats [uri] as a query- and fragment-stripped, credential-redacted
/// diagnostic endpoint target (`scheme://[***@]host[:port]/path`).
String formatRedactedEndpointTarget(Uri uri) {
  final stripped = _stripQueryAndFragment(uri.toString());
  return formatDiagnosticExcerpt(stripped, maxCodeUnits: 512);
}

/// Sanitizes an inbound HTTP `Location` redirect header by stripping `?query`
/// and `#fragment` parameters (which may contain forwarded API keys or SPARQL
/// query/dataset strings) and redacting authority credentials.
///
/// Returns `null` when [rawLocation] is `null` or whitespace-only.
String? formatRedactedLocationHeader(String? rawLocation) {
  if (rawLocation == null) {
    return null;
  }
  final trimmed = rawLocation.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final stripped = _stripQueryAndFragment(trimmed);
  return stripped.isEmpty
      ? null
      : formatDiagnosticExcerpt(stripped, maxCodeUnits: 512);
}

/// Extracts and scrubs a human-readable transport failure message from [error],
/// ignoring `http.ClientException.uri` (which may hold unredacted `?query=` and
/// `?apikey=` parameters) and stripping `?query` / `#fragment` suffixes from
/// any `http://` or `https://` URLs embedded inside the message text.
String scrubTransportErrorMessage(Object error) {
  final raw = error is http.ClientException ? error.message : error.toString();
  final scrubbedUrls = _stripQueriesFromEmbeddedHttpUrls(raw);
  return formatDiagnosticExcerpt(scrubbedUrls, maxCodeUnits: 512);
}

String _stripQueryAndFragment(String input) {
  for (var i = 0; i < input.length; i++) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x3F || cu == 0x23) {
      return input.substring(0, i);
    }
  }
  return input;
}

/// Scans [text] for case-insensitive `http://` and `https://` URL tokens and
/// removes any `?query` or `#fragment` portion up to the end of that URL token
/// (delimited by whitespace, quotes, angle brackets, or closing `)` / `]`).
String _stripQueriesFromEmbeddedHttpUrls(String text) {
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

/// Validates every header name and value in [headers] against RFC 9110 §5.1
/// (`token = 1*tchar`) and §5.5 (`field-content` bytes: `HTAB`, `SP`, `VCHAR`).
///
/// Throws [ArgumentError] on empty header names, non-`tchar` characters in
/// header names, or control/CR/LF/non-ASCII characters in header values.
void validateHttpHeaders(Map<String, String> headers, String argName) {
  for (final entry in headers.entries) {
    final name = entry.key;
    final value = entry.value;
    if (name.isEmpty || !_isValidHeaderToken(name)) {
      throw ArgumentError.value(
        name,
        argName,
        'Invalid RFC 9110 HTTP header name.',
      );
    }
    if (!_isValidHeaderFieldValue(value)) {
      throw ArgumentError.value(
        value,
        '$argName[$name]',
        'HTTP header value contains forbidden control or non-ASCII characters.',
      );
    }
  }
}

/// Validates [perCall] (assuming [defaults] was already validated at client
/// construction) and merges both into a fresh [CaseInsensitiveMap] where
/// [perCall] entries override matching [defaults] entries regardless of casing.
CaseInsensitiveMap<String> mergeAndValidateHeaders(
  Map<String, String> defaults,
  Map<String, String>? perCall,
) {
  if (perCall != null && perCall.isNotEmpty) {
    validateHttpHeaders(perCall, 'headers');
  }
  final merged = CaseInsensitiveMap<String>();
  if (defaults.isNotEmpty) {
    merged.addAll(defaults);
  }
  if (perCall != null && perCall.isNotEmpty) {
    merged.addAll(perCall);
  }
  return merged;
}

bool _isValidHeaderToken(String name) {
  for (var i = 0; i < name.length; i++) {
    if (!_isRfc9110Tchar(name.codeUnitAt(i))) {
      return false;
    }
  }
  return true;
}

bool _isRfc9110Tchar(int cu) {
  if ((cu >= 0x30 && cu <= 0x39) ||
      (cu >= 0x41 && cu <= 0x5A) ||
      (cu >= 0x61 && cu <= 0x7A)) {
    return true;
  }
  return switch (cu) {
    0x21 || // '!'
    0x23 || // '#'
    0x24 || // '$'
    0x25 || // '%'
    0x26 || // '&'
    0x27 || // "'"
    0x2A || // '*'
    0x2B || // '+'
    0x2D || // '-'
    0x2E || // '.'
    0x5E || // '^'
    0x5F || // '_'
    0x60 || // '`'
    0x7C || // '|'
    0x7E => true, // '~'
    _ => false,
  };
}

bool _isValidHeaderFieldValue(String value) {
  for (var i = 0; i < value.length; i++) {
    final cu = value.codeUnitAt(i);
    // RFC 9110 §5.5 allows HTAB (0x09), SP (0x20), and visible ASCII (0x21..0x7E).
    if (cu >= 0x7F || (cu < 0x20 && cu != 0x09)) {
      return false;
    }
  }
  return true;
}

/// Active request-scoped deadline coordinator spanning `client.send(request)`,
/// `200 OK` body reads, `4 KiB` `2XX` update drains, and `1 KiB` error-excerpt
/// reads.
///
/// Coordinates three subtle cross-client behaviors:
/// 1. **`IOClient` & `BrowserClient` true network cancellation:** Constructs an
///    [http.AbortableRequest] wired to [_abortCompleter]; when the deadline
///    expires, completing [_abortCompleter] aborts in-flight `window.fetch` /
///    `HttpClientRequest` connections so hung queries do not exhaust browser
///    per-origin connection pools.
/// 2. **`RequestAbortedException` classification precedence:** `package:http`'s
///    [http.RequestAbortedException] subclasses [http.ClientException]. Setting
///    [_timedOut] `= true` **before** completing [_abortCompleter] guarantees
///    any resulting `RequestAbortedException` is mapped to
///    [SparqlTimeoutException] rather than [SparqlTransportException].
/// 3. **`MockClient.streaming` / custom client hang immunity:** Mock and custom
///    `http.Client` implementations may ignore `Abortable.abortTrigger` or
///    stall inside `StreamSubscription.cancel()`. Racing both `send()` and
///    stream reads against [_timeoutRace] ensures deadlines fire
///    deterministically without hanging, while attaching a late-response
///    cleanup listener discards any response stream that resolves after timeout.
final class SparqlAbortableOperation {
  /// HTTP method (`'GET'` or `'POST'`).
  final String method;

  /// Request target [Uri].
  final Uri uri;

  /// Pre-redacted diagnostic endpoint target (`scheme://[***@]host/path`).
  final String redactedTarget;

  /// Optional total request+body deadline (`> Duration.zero` when non-null).
  final Duration? timeout;

  final Completer<void> _abortCompleter = Completer<void>();
  Completer<Never>? _timeoutRace;
  Timer? _timer;
  StreamSubscription<List<int>>? _activeSubscription;
  bool _timedOut = false;
  String _currentPhase = 'awaiting HTTP response headers';

  /// Outbound [http.AbortableRequest] pre-configured with
  /// `followRedirects = false`.
  late final http.AbortableRequest request = http.AbortableRequest(
    method,
    uri,
    abortTrigger: _abortCompleter.future,
  )..followRedirects = false;

  /// Creates an abortable operation context for [method] and [uri].
  SparqlAbortableOperation({
    required this.method,
    required this.uri,
    required this.redactedTarget,
    required this.timeout,
  });

  /// Whether the configured [timeout] has already fired.
  bool get isTimedOut => _timedOut;

  /// Starts the deadline timer (if [timeout] is non-null) and sends [request]
  /// through [client].
  Future<http.StreamedResponse> send(http.Client client) async {
    final duration = timeout;
    if (duration != null && _timer == null) {
      final race = Completer<Never>();
      // Prevent unhandled async error reporting if the operation finishes via
      // another error branch in the same microtask turn as timer expiry.
      race.future.ignore();
      _timeoutRace = race;
      _timer = Timer(duration, () {
        _timedOut = true;
        if (!_abortCompleter.isCompleted) {
          _abortCompleter.complete();
        }
        final sub = _activeSubscription;
        _activeSubscription = null;
        if (sub != null) {
          unawaited(sub.cancel().catchError((Object _) {}));
        }
        if (!race.isCompleted) {
          race.completeError(_buildTimeoutException());
        }
      });
    }

    final sendFuture = client.send(request);
    // If a client ignores `abortTrigger` and resolves `sendFuture` after the
    // deadline already fired, discard its stream immediately to avoid leaks.
    unawaited(
      sendFuture.then((lateResponse) {
        if (_timedOut) {
          discardStream(lateResponse.stream);
        }
      }, onError: (Object _) {}),
    );

    try {
      final race = _timeoutRace;
      if (race == null) {
        return await sendFuture;
      }
      return await Future.any<http.StreamedResponse>(
        <Future<http.StreamedResponse>>[sendFuture, race.future],
      );
    } on SparqlTimeoutException {
      rethrow;
    } on Object catch (e) {
      if (_timedOut) {
        throw _buildTimeoutException();
      }
      throw SparqlTransportException(
        method: method,
        target: redactedTarget,
        cause: scrubTransportErrorMessage(e),
      );
    }
  }

  /// Reads [stream] within this operation's active deadline and [maxBytes] cap.
  ///
  /// * When [throwOnOverflow] is `true`, delegates to [readBoundedStream] with
  ///   quota enforcement (mapping [ByteBudgetExceededException] to
  ///   [SparqlQuotaException] and non-timeout stream errors to
  ///   [SparqlTransportException]).
  /// * When [throwOnOverflow] is `false` (used for `1,024`-byte error excerpts
  ///   and `4,096`-byte `2XX` update keep-alive drains), slices up to
  ///   [maxBytes], cancels the remainder of the stream, and swallows
  ///   non-timeout mid-stream errors while still honoring [timeout].
  Future<Uint8List> readStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    required bool throwOnOverflow,
    required String phaseDescription,
    String quotaLimitName = 'maxResponseBytes',
  }) async {
    _currentPhase = phaseDescription;
    if (_timedOut) {
      discardStream(stream);
      throw _buildTimeoutException();
    }

    final readFuture = readBoundedStream(
      stream,
      maxBytes: maxBytes,
      throwOnOverflow: throwOnOverflow,
      onSubscriptionChanged: (sub) {
        _activeSubscription = sub;
      },
    );

    try {
      final race = _timeoutRace;
      if (race == null) {
        return await readFuture;
      }
      return await Future.any<Uint8List>(<Future<Uint8List>>[
        readFuture,
        race.future,
      ]);
    } on SparqlTimeoutException {
      rethrow;
    } on ByteBudgetExceededException catch (e) {
      if (_timedOut) {
        throw _buildTimeoutException();
      }
      throw SparqlQuotaException(
        limitName: quotaLimitName,
        maxAllowed: e.maxAllowed,
        observed: e.observed,
        target: redactedTarget,
      );
    } on Object catch (e) {
      if (_timedOut) {
        throw _buildTimeoutException();
      }
      throw SparqlTransportException(
        method: method,
        target: redactedTarget,
        cause: scrubTransportErrorMessage(e),
      );
    } finally {
      _activeSubscription = null;
    }
  }

  /// Cancels the deadline timer once the request lifecycle completes.
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _activeSubscription = null;
  }

  SparqlTimeoutException _buildTimeoutException() => SparqlTimeoutException(
    method: method,
    timeout: timeout!,
    target: redactedTarget,
    cause: 'Timed out while $_currentPhase.',
  );
}

/// Reads at most [maxBytes] from [stream], registering the underlying
/// [StreamSubscription] via [onSubscriptionChanged] so an active deadline timer
/// can cancel stalled streams immediately.
///
/// Why two distinct strategies are used depending on [throwOnOverflow]:
/// * **`throwOnOverflow: true`:** Binds [ByteBudgetTransformer], which cancels
///   upstream and throws [ByteBudgetExceededException] the instant cumulative
///   bytes exceed [maxBytes] (without copying an oversized chunk).
/// * **`throwOnOverflow: false`:** Performs direct chunk-prefix slicing
///   (`chunk.sublist(0, remaining)`) and cancels the subscription as soon as
///   `builder.length >= maxBytes`, swallowing mid-stream transport errors.
///   Layering `throwOnOverflow: false` over [ByteBudgetTransformer] would drop
///   the entire first chunk (`0` bytes captured) whenever an HTTP error body
///   arrives in a single socket buffer larger than `1,024` bytes.
Future<Uint8List> readBoundedStream(
  Stream<List<int>> stream, {
  required int maxBytes,
  required bool throwOnOverflow,
  void Function(StreamSubscription<List<int>>? subscription)?
  onSubscriptionChanged,
}) async {
  final builder = BytesBuilder(copy: false);
  final completer = Completer<Uint8List>();

  if (throwOnOverflow) {
    final bounded = stream.transform(ByteBudgetTransformer(maxBytes));
    StreamSubscription<List<int>>? sub;
    sub = bounded.listen(
      builder.add,
      onError: (Object error, StackTrace stackTrace) {
        onSubscriptionChanged?.call(null);
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
      onDone: () {
        onSubscriptionChanged?.call(null);
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      cancelOnError: true,
    );
    onSubscriptionChanged?.call(sub);
    return completer.future;
  }

  if (maxBytes <= 0) {
    discardStream(stream);
    return Uint8List(0);
  }

  StreamSubscription<List<int>>? sub;
  sub = stream.listen(
    (chunk) {
      final remaining = maxBytes - builder.length;
      if (remaining > 0) {
        if (chunk.length <= remaining) {
          builder.add(chunk);
        } else {
          builder.add(chunk.sublist(0, remaining));
        }
      }
      if (builder.length >= maxBytes && !completer.isCompleted) {
        final active = sub;
        sub = null;
        onSubscriptionChanged?.call(null);
        if (active != null) {
          unawaited(active.cancel().catchError((Object _) {}));
        }
        completer.complete(builder.takeBytes());
      }
    },
    onError: (Object _) {
      // Best-effort excerpt/drain reads swallow non-timeout stream errors so
      // status/format exceptions still surface with whatever prefix arrived.
      onSubscriptionChanged?.call(null);
      if (!completer.isCompleted) {
        completer.complete(builder.takeBytes());
      }
    },
    onDone: () {
      onSubscriptionChanged?.call(null);
      if (!completer.isCompleted) {
        completer.complete(builder.takeBytes());
      }
    },
    cancelOnError: true,
  );
  onSubscriptionChanged?.call(sub);
  return completer.future;
}

/// Safely cancels an unconsumed single-subscription HTTP response [stream],
/// ignoring [StateError] if [stream] was already listened to and ignoring
/// errors returned by `cancel()`.
void discardStream(Stream<List<int>> stream) {
  try {
    unawaited(stream.listen(null).cancel().catchError((Object _) {}));
  } on StateError {
    // Stream was already listened to.
  }
}
