import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart'
    show CaseInsensitiveMap, parseHttpDate;
import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

import '../byte_budget_transformer.dart';
import '../sparql_base_exception.dart';

export '../sparql_base_exception.dart'
    show
        formatRedactedLocationHeader,
        isValidRfc9110Token,
        sanitizeInboundAllowHeader,
        sanitizeInboundRetryAfterField,
        stripQueriesFromEmbeddedHttpUrls,
        stripUrlQueryAndFragment;
export '../sparql_iri_utils.dart'
    show
        containsDotSegment,
        extractUriPathFromValidatedUri,
        stripUriUserInfoQueryAndFragment,
        validateHttpEndpointBase;

/// Formats [uri] as a query- and fragment-stripped, credential-redacted
/// diagnostic endpoint target (`scheme://[***@]host[:port]/path`).
String formatRedactedEndpointTarget(Uri uri) {
  final stripped = stripUrlQueryAndFragment(uri.toString());
  return formatDiagnosticExcerpt(stripped, maxCodeUnits: 512);
}

/// Returns `true` when [raw] declares an HTTP `Content-Encoding` coding other
/// than `'identity'`.
bool hasNonIdentityContentEncoding(String? raw) =>
    raw != null &&
    raw.trim().isNotEmpty &&
    raw.trim().toLowerCase() != 'identity';

/// Extracts and scrubs a human-readable transport failure message from [error],
/// ignoring `http.ClientException.uri` (which may hold unredacted `?query=` and
/// `?apikey=` parameters) and stripping `?query` / `#fragment` suffixes from
/// any `http://` or `https://` URLs embedded inside the message text.
String scrubTransportErrorMessage(Object error) {
  final raw = error is http.ClientException ? error.message : error.toString();
  final scrubbedUrls = stripQueriesFromEmbeddedHttpUrls(raw);
  return formatDiagnosticExcerpt(scrubbedUrls, maxCodeUnits: 512);
}

/// Extracts and scrubs a diagnostic error message from [error] for server
/// telemetry, reading `.message` directly on [http.ClientException] and
/// [FormatException] (so `ClientException.uri` and `FormatException.source`
/// never leak query text or API keys) and scrubbing embedded `http(s)://` URLs.
String scrubDiagnosticErrorMessage(Object error) {
  final raw = switch (error) {
    http.ClientException(:final message) => message,
    FormatException(:final message) => message,
    _ => error.toString(),
  };
  final scrubbedUrls = stripQueriesFromEmbeddedHttpUrls(raw);
  return formatDiagnosticExcerpt(scrubbedUrls, maxCodeUnits: 512);
}

/// Validates and trims an upstream `Retry-After` header value before forwarding
/// it on an outbound HTTP `503` response per RFC 9110 §10.2.3.
///
/// Returns trimmed [rawRetryAfter] only when non-empty, free of forbidden
/// header characters, and matching either ASCII `1*DIGIT` (`delay-seconds`) or
/// a canonical 29-character RFC 9110 §5.6.7 `IMF-fixdate` ending in `' GMT'`;
/// otherwise returns `null`.
String? sanitizeOutboundRetryAfter(String? rawRetryAfter) {
  if (rawRetryAfter == null) {
    return null;
  }
  final trimmed = rawRetryAfter.trim();
  if (trimmed.isEmpty || !_isValidHeaderFieldValue(trimmed)) {
    return null;
  }
  if (_isAsciiDigits(trimmed)) {
    return trimmed;
  }
  if (_isImfFixdateSyntax(trimmed)) {
    try {
      parseHttpDate(trimmed);
      return trimmed;
    } on FormatException {
      return null;
    }
  }
  return null;
}

bool _isAsciiDigits(String s) {
  for (var i = 0; i < s.length; i++) {
    final cu = s.codeUnitAt(i);
    if (cu < 0x30 || cu > 0x39) {
      return false;
    }
  }
  return s.isNotEmpty;
}

/// Checks strict 29-character RFC 9110 §5.6.7 `IMF-fixdate` structure
/// (`day-name "," SP 2DIGIT SP month SP 4DIGIT SP 2DIGIT ":" 2DIGIT ":" 2DIGIT SP "GMT"`),
/// rejecting obsolete RFC 850 and `asctime()` formats that `parseHttpDate`
/// otherwise accepts.
bool _isImfFixdateSyntax(String s) {
  if (s.length != 29 || !s.endsWith(' GMT')) {
    return false;
  }
  final dayName = s.substring(0, 3);
  const validDays = <String>{'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'};
  if (!validDays.contains(dayName)) {
    return false;
  }
  if (s.codeUnitAt(3) != 0x2C || // ','
      s.codeUnitAt(4) != 0x20 || // ' '
      !_isDigitAt(s, 5) ||
      !_isDigitAt(s, 6) ||
      s.codeUnitAt(7) != 0x20) {
    return false;
  }
  final month = s.substring(8, 11);
  const validMonths = <String>{
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  };
  if (!validMonths.contains(month)) {
    return false;
  }
  return s.codeUnitAt(11) == 0x20 &&
      _isDigitAt(s, 12) &&
      _isDigitAt(s, 13) &&
      _isDigitAt(s, 14) &&
      _isDigitAt(s, 15) &&
      s.codeUnitAt(16) == 0x20 &&
      _isDigitAt(s, 17) &&
      _isDigitAt(s, 18) &&
      s.codeUnitAt(19) == 0x3A && // ':'
      _isDigitAt(s, 20) &&
      _isDigitAt(s, 21) &&
      s.codeUnitAt(22) == 0x3A && // ':'
      _isDigitAt(s, 23) &&
      _isDigitAt(s, 24);
}

bool _isDigitAt(String s, int index) {
  final cu = s.codeUnitAt(index);
  return cu >= 0x30 && cu <= 0x39;
}

/// Validates every header name and value in [headers] against RFC 9110 §5.1
/// (`token = 1*tchar`) and §5.5 (`field-content` bytes: `HTAB`, `SP`, `VCHAR`).
///
/// Throws [ArgumentError] on empty header names, non-`tchar` characters in
/// header names, or control/CR/LF/non-ASCII characters in header values.
void validateHttpHeaders(Map<String, String> headers, String argName) {
  for (final entry in headers.entries) {
    final name = entry.key;
    final value = entry.value;
    if (!isValidRfc9110Token(name)) {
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

/// Validates [headers] against RFC 9110 syntax and returns an unmodifiable
/// copy (or `const <String, String>{}` when `null` or empty).
Map<String, String> freezeValidatedHttpHeaders(
  Map<String, String>? headers,
  String argName,
) {
  if (headers == null || headers.isEmpty) {
    return const <String, String>{};
  }
  validateHttpHeaders(headers, argName);
  return UnmodifiableMapView<String, String>(Map<String, String>.of(headers));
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

/// Protocol-neutral request-scoped deadline and cancellation coordinator shared
/// across SPARQL Protocol and GSP HTTP clients.
///
/// Coordinates three cross-client behaviors:
/// 1. **`IOClient` & `BrowserClient` network cancellation:** Constructs an
///    [http.AbortableRequest] wired to [_abortCompleter] with
///    `followRedirects = false`; when the deadline expires, completing
///    [_abortCompleter] aborts in-flight `window.fetch` / `HttpClientRequest`
///    connections.
/// 2. **`RequestAbortedException` classification precedence:** `package:http`'s
///    [http.RequestAbortedException] subclasses [http.ClientException]. Setting
///    [_timedOut] `= true` **before** completing [_abortCompleter] ensures any
///    resulting `RequestAbortedException` maps via [onTimeout] rather than
///    [onTransport].
/// 3. **`MockClient.streaming` / custom client hang immunity:** Racing both
///    `send()` and stream reads against [_timeoutRace] ensures deadlines fire
///    deterministically even when custom clients ignore `abortTrigger`, while
///    discarding late response streams that resolve after timeout.
final class HttpAbortableOperation {
  /// Outbound HTTP method token (for example `'GET'`, `'POST'`, `'QUERY'`, or
  /// `'PUT'`).
  final String method;

  /// Request target [Uri].
  final Uri uri;

  /// Optional total request+body deadline (`> Duration.zero` when non-null).
  final Duration? timeout;

  /// Callback constructing the typed timeout exception for a phase description.
  final Exception Function(String phaseDescription) onTimeout;

  /// Callback constructing the typed quota exception for an exceeded limit.
  final Exception Function(String limitName, int maxAllowed, int observed)
  onQuota;

  /// Callback constructing the typed transport exception for a scrubbed cause.
  final Exception Function(String scrubbedCause) onTransport;

  final Completer<void> _abortCompleter = Completer<void>();
  Completer<Never>? _timeoutRace;
  Timer? _timer;
  StreamSubscription<List<int>>? _activeSubscription;
  bool _timedOut = false;
  Exception? _timeoutException;
  String _currentPhase = 'awaiting HTTP response headers';

  /// Outbound [http.AbortableRequest] pre-configured with
  /// `followRedirects = false`.
  late final http.AbortableRequest request = http.AbortableRequest(
    method,
    uri,
    abortTrigger: _abortCompleter.future,
  )..followRedirects = false;

  /// Creates an abortable HTTP operation context for [method] and [uri].
  HttpAbortableOperation({
    required this.method,
    required this.uri,
    required this.timeout,
    required this.onTimeout,
    required this.onQuota,
    required this.onTransport,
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
        final err = _buildTimeoutException();
        _timeoutException = err;
        if (!_abortCompleter.isCompleted) {
          _abortCompleter.complete();
        }
        final sub = _activeSubscription;
        _activeSubscription = null;
        if (sub != null) {
          unawaited(sub.cancel().catchError((Object _) {}));
        }
        if (!race.isCompleted) {
          race.completeError(err);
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
    } on Object catch (e) {
      if (identical(e, _timeoutException)) {
        rethrow;
      }
      if (_timedOut) {
        throw _timeoutException ?? _buildTimeoutException();
      }
      throw onTransport(scrubTransportErrorMessage(e));
    }
  }

  /// Reads [stream] within this operation's active deadline and [maxBytes] cap.
  ///
  /// * When [throwOnOverflow] is `true`, delegates to [readBoundedStream] with
  ///   quota enforcement (mapping [ByteBudgetExceededException] via [onQuota]
  ///   and non-timeout stream errors via [onTransport]).
  /// * When [throwOnOverflow] is `false` (used for `1,024`-byte error excerpts
  ///   and `4,096`-byte `2XX`/`404` keep-alive drains), slices up to [maxBytes],
  ///   cancels the remainder of the stream, and swallows non-timeout mid-stream
  ///   errors while still honoring [timeout].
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
    } on ByteBudgetExceededException catch (e) {
      if (_timedOut) {
        throw _timeoutException ?? _buildTimeoutException();
      }
      throw onQuota(quotaLimitName, e.maxAllowed, e.observed);
    } on Object catch (e) {
      if (identical(e, _timeoutException)) {
        rethrow;
      }
      if (_timedOut) {
        throw _timeoutException ?? _buildTimeoutException();
      }
      throw onTransport(scrubTransportErrorMessage(e));
    } finally {
      _activeSubscription = null;
    }
  }

  /// Validates `Content-Length` against [maxResponseBytes], reads the `200 OK`
  /// response [stream] under the active deadline, and enforces exact
  /// `Content-Length` byte completeness on non-browser uncompressed sockets.
  ///
  /// On browser runtimes (`dart.library.js_interop`), WHATWG `fetch()` verifies
  /// wire framing prior to decompression even when CORS strips
  /// `Content-Encoding`, so only `maxResponseBytes` header and stream caps are
  /// enforced in Dart.
  Future<Uint8List> readVerified200Body(
    Stream<List<int>> stream, {
    required CaseInsensitiveMap<String> responseHeaders,
    required int maxResponseBytes,
    required String phaseDescription,
    required Exception Function(String reason) onFormat,
  }) async {
    int? expectedLength;
    switch (inspectContentLength(
      responseHeaders['content-length'],
      maxResponseBytes,
    )) {
      case ContentLengthAbsent():
        expectedLength = null;
      case ContentLengthOk(:final length):
        expectedLength = length;
      case ContentLengthExceedsLimit(:final observed):
        discardStream(stream);
        throw onQuota('maxResponseBytes', maxResponseBytes, observed);
      case ContentLengthMalformed():
        discardStream(stream);
        throw onFormat('Malformed Content-Length header on 200 OK response.');
    }

    final verifyExactLength =
        expectedLength != null &&
        !const bool.fromEnvironment('dart.library.js_interop') &&
        !hasNonIdentityContentEncoding(responseHeaders['content-encoding']);

    if (verifyExactLength) {
      _currentPhase = phaseDescription;
      if (_timedOut) {
        discardStream(stream);
        throw _buildTimeoutException();
      }

      final readFuture = readBoundedStream(
        stream,
        maxBytes: expectedLength,
        throwOnOverflow: true,
        onSubscriptionChanged: (sub) {
          _activeSubscription = sub;
        },
      );

      final Uint8List bytes;
      try {
        final race = _timeoutRace;
        bytes = race == null
            ? await readFuture
            : await Future.any<Uint8List>(<Future<Uint8List>>[
                readFuture,
                race.future,
              ]);
      } on ByteBudgetExceededException {
        if (_timedOut) {
          throw _timeoutException ?? _buildTimeoutException();
        }
        throw onFormat(
          '200 OK response body exceeded declared Content-Length ($expectedLength).',
        );
      } on Object catch (e) {
        if (identical(e, _timeoutException)) {
          rethrow;
        }
        if (_timedOut) {
          throw _timeoutException ?? _buildTimeoutException();
        }
        throw onTransport(scrubTransportErrorMessage(e));
      } finally {
        _activeSubscription = null;
      }

      if (bytes.length < expectedLength) {
        throw onTransport(
          'Premature EOF on 200 OK response: expected $expectedLength bytes '
          'from Content-Length, received ${bytes.length}.',
        );
      }
      return bytes;
    }

    return readStream(
      stream,
      maxBytes: maxResponseBytes,
      throwOnOverflow: true,
      phaseDescription: phaseDescription,
    );
  }

  /// Cancels the deadline timer once the request lifecycle completes.
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _activeSubscription = null;
  }

  Exception _buildTimeoutException() => onTimeout(_currentPhase);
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
/// errors emitted during `listen()` or `cancel()`.
void discardStream(Stream<List<int>> stream) {
  try {
    unawaited(
      stream
          .listen(null, onError: (Object _) {})
          .cancel()
          .catchError((Object _) {}),
    );
  } on StateError {
    // Stream was already listened to.
  }
}
