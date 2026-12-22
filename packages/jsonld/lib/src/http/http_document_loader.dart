/// Opt-in W3C JSON-LD 1.1 Section 9.4.1 HTTP/HTTPS document loader with
/// outbound SSRF host/IP filtering, manual and `BaseResponseWithUrl` redirect
/// tracking, stateful RFC 8288 `Link` parsing, monotonic deadlines, and
/// pre-buffer streaming byte caps.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:iri/iri.dart';

import '../exception.dart';
import '../json/json_parser.dart' show kMaxSafeJsonInt;
import '../loader/document_loader.dart';
import '../quotas.dart';
import 'http_url_policy.dart';
import 'rfc8288_link_parser.dart';

/// W3C JSON-LD 1.1 Section 9.4.1 HTTP/HTTPS document loader isolated to
/// `package:jsonld/http_loader.dart` ([AsyncDocumentLoader]-compatible via
/// [call]).
///
/// ### Security & Deployment Boundaries
///
/// * **HTTPS-Only & Private-Literal Blocking by Default:** Out of the box,
///   [HttpDocumentLoader] permits only `https://` URLs ([allowInsecureHttp] is
///   `false`, and `https -> http` downgrades across redirects or
///   `rel="alternate"` links are always rejected), rejects URL `userInfo`
///   credentials, and blocks syntactic loopback, RFC 1918 private, link-local,
///   CGNAT, unique-local, `localhost`, IPv4-mapped/NAT64/6to4/Teredo IPv6, and
///   numeric/octal/hex IPv4 `reg-name` hosts ([allowPrivateNetworkLiterals] is
///   `false`).
/// * **Syntactic Host Filtering vs. DNS Rebinding:** Because `package:http`'s
///   cross-platform `http.Client` interface does not expose resolved DNS
///   records, [allowPrivateNetworkLiterals] inspects URL host syntax only and
///   cannot prevent public domain names or DNS-rebinding records from resolving
///   to internal IP addresses. Multi-tenant services processing untrusted
///   `@context` URLs should pin known contexts in [InMemoryDocumentLoader]
///   (`withAsyncFallback`), restrict hosts via [allowUrl], or enforce
///   socket-level DNS/egress filtering in an injected `http.Client`.
/// * **Credential-Free Multi-Origin Requests:** [HttpDocumentLoader] never
///   attaches ambient authentication headers (avoiding credential leakage to
///   third-party `@context` origins on initial requests or cross-origin
///   redirects) and omits `User-Agent` by default so browser `window.fetch`
///   requests remain CORS-safelisted. Origin-scoped credentials can be attached
///   inside an injected `http.BaseClient` wrapper.
/// * **Browser `window.fetch` (`BrowserClient`) Semantics:** On JavaScript and
///   WebAssembly runtimes, `BrowserClient` delegates `3xx` redirects natively
///   to `window.fetch` when `maxRedirects > 0` (`redirect: 'error'` when
///   `maxRedirects == 0`), reports the final post-redirect URL via
///   `http.BaseResponseWithUrl` for policy and hop-budget validation, and only
///   exposes cross-origin `Link` headers listed in the server's
///   `Access-Control-Expose-Headers` response header.
final class HttpDocumentLoader {
  /// Default end-to-end deadline (`15` seconds) spanning all redirect and
  /// `rel="alternate"` hops plus response body streaming.
  static const Duration defaultTimeout = Duration(seconds: 15);

  /// Default per-response decompressed payload ceiling (`16 MiB`, matching
  /// [JsonLdQuotas.defaultMaxInputBytes]).
  static const int defaultMaxResponseBytes = JsonLdQuotas.defaultMaxInputBytes;

  /// Default maximum combined `3xx` redirect and RFC 8288 `rel="alternate"`
  /// hops per [call] invocation (`8`).
  static const int defaultMaxRedirects = 8;

  /// Underlying HTTP transport client.
  final http.Client _client;

  /// Whether [close] has been invoked on this loader.
  bool _isClosed = false;

  /// Whether [close] closes the underlying `http.Client` (`true` by default
  /// when [HttpDocumentLoader] allocates its own client; `false` when
  /// `httpClient` is injected).
  final bool closeInnerClient;

  /// End-to-end deadline spanning all redirect/`alternate` hops and body
  /// streaming (`15s` default; `null` disables the deadline; values
  /// `<= Duration.zero` throw [RangeError] at construction).
  final Duration? timeout;

  /// Maximum decompressed bytes permitted for a single final JSON/JSON-LD
  /// response (`16 MiB` default; `null` disables the byte limit; values `<= 0`
  /// throw [RangeError] at construction).
  final int? maxResponseBytes;

  /// Maximum combined `3xx` redirect and RFC 8288 `rel="alternate"` hops per
  /// [call] (`8` default; values `< 0` throw [RangeError] at construction).
  final int maxRedirects;

  /// Whether `http://` URLs are permitted (`false` by default; `https -> http`
  /// redirect and `rel="alternate"` downgrades are always rejected even when
  /// `true`).
  final bool allowInsecureHttp;

  /// Whether loopback, RFC 1918 private, link-local, unique local (`fc00::/7`),
  /// Carrier-Grade Network Address Translation (CGNAT, `100.64.0.0/10`),
  /// special-purpose IPv4/IPv6, `localhost` / `*.localhost`,
  /// IPv4-mapped/NAT64/6to4/Teredo IPv6, and numeric/octal/hex IPv4 `reg-name`
  /// literals are permitted (`false` by default).
  ///
  /// Inspects URL hosts syntactically only (does not intercept DNS resolution).
  final bool allowPrivateNetworkLiterals;

  /// Optional custom outbound URL policy predicate evaluated on the initial
  /// request, every manual `3xx` redirect hop, post-fetch `BrowserClient`
  /// `BaseResponseWithUrl.url`, and every `rel="alternate"` target.
  final bool Function(Iri url)? allowUrl;

  /// Optional RFC 9110-validated `User-Agent` header (`null` by default so
  /// browser `window.fetch` calls remain CORS-safelisted).
  final String? userAgent;

  /// Creates an HTTP/HTTPS JSON-LD document loader.
  ///
  /// Throws [RangeError] if [timeout] is non-null and `<= Duration.zero`,
  /// [maxResponseBytes] is non-null and `<= 0`, or [maxRedirects] is `< 0`.
  /// Throws [ArgumentError] if [userAgent] is non-null and is empty, has
  /// leading or trailing `SP`/`HTAB` whitespace, or contains code units outside
  /// RFC 9110 `field-content` (`0x09`, `0x20..0x7E`).
  HttpDocumentLoader({
    http.Client? httpClient,
    bool? closeInnerClient,
    this.timeout = defaultTimeout,
    this.maxResponseBytes = defaultMaxResponseBytes,
    this.maxRedirects = defaultMaxRedirects,
    this.allowInsecureHttp = false,
    this.allowPrivateNetworkLiterals = false,
    this.allowUrl,
    this.userAgent,
  }) : closeInnerClient = closeInnerClient ?? (httpClient == null),
       _client = _initValidatedClient(
         httpClient: httpClient,
         timeout: timeout,
         maxResponseBytes: maxResponseBytes,
         maxRedirects: maxRedirects,
         userAgent: userAgent,
       );

  static http.Client _initValidatedClient({
    required http.Client? httpClient,
    required Duration? timeout,
    required int? maxResponseBytes,
    required int maxRedirects,
    required String? userAgent,
  }) {
    if (timeout != null && timeout <= Duration.zero) {
      throw RangeError('timeout ($timeout) must be > Duration.zero or null');
    }
    if (maxResponseBytes != null && maxResponseBytes <= 0) {
      throw RangeError.value(
        maxResponseBytes,
        'maxResponseBytes',
        'Must be greater than 0 or null',
      );
    }
    if (maxRedirects < 0) {
      throw RangeError.value(maxRedirects, 'maxRedirects', 'Must be >= 0');
    }
    if (userAgent != null) {
      _validateUserAgent(userAgent);
    }
    return httpClient ?? http.Client();
  }

  /// Dereferences [url] under W3C JSON-LD 1.1 Section 9.4.1 rules.
  ///
  /// Throws [StateError] if invoked after [close].
  Future<RemoteDocument> call(
    Iri url, {
    LoadDocumentOptions options = const LoadDocumentOptions(),
  }) async {
    if (_isClosed) {
      throw StateError('HttpDocumentLoader has been closed.');
    }

    var currentUrl = stripIriFragment(url);
    final acceptHeader = _buildValidatedAcceptHeader(options, currentUrl);
    var sawHttps = currentUrl.scheme.toLowerCase() == 'https';
    var wireUri = validateAndConvertHttpRequestUrl(
      currentUrl,
      allowInsecureHttp: allowInsecureHttp,
      disallowHttpForDowngrade: false,
      allowPrivateNetworkLiterals: allowPrivateNetworkLiterals,
      allowUrl: allowUrl,
    );

    final visitedUrls = <Iri>{currentUrl};
    var hopsUsed = 0;
    final deadline = _LoaderDeadlineSession(
      timeout: timeout,
      initialUrl: currentUrl,
    );

    try {
      while (true) {
        if (_isClosed) {
          throw StateError('HttpDocumentLoader has been closed.');
        }

        final followInBrowser =
            const bool.fromEnvironment('dart.library.js_interop') &&
            (hopsUsed < maxRedirects);
        final response = await deadline.sendRequest(
          client: _client,
          uri: wireUri,
          followRedirects: followInBrowser,
          acceptHeader: acceptHeader,
          userAgent: userAgent,
        );

        final status = response.statusCode;

        // 1. Manual 301 / 302 / 303 / 307 / 308 redirect handling:
        if (_isRedirectStatus(status)) {
          final rawLocation = _firstHeaderValue(response.headers, 'location');
          final trimmedLocation = rawLocation == null
              ? null
              : trimOws(rawLocation, 0, rawLocation.length);
          if (trimmedLocation != null && trimmedLocation.isNotEmpty) {
            _discardStream(response.stream);
            hopsUsed++;
            if (hopsUsed > maxRedirects) {
              throw JsonLdProcessingException(
                code: JsonLdErrorCode.loadingDocumentFailed,
                message:
                    'Exceeded maxRedirects ($maxRedirects) while following '
                    'HTTP redirect',
                documentUrl: currentUrl.value,
                httpStatusCode: status,
              );
            }
            final locRef = parseHttpHeaderIriReference(trimmedLocation);
            if (locRef == null) {
              throw JsonLdProcessingException(
                code: JsonLdErrorCode.loadingDocumentFailed,
                message: 'Malformed HTTP redirect Location header',
                documentUrl: currentUrl.value,
                httpStatusCode: status,
              );
            }
            final nextUrl = stripIriFragment(currentUrl.resolve(locRef));
            if (!visitedUrls.add(nextUrl)) {
              throw JsonLdProcessingException(
                code: JsonLdErrorCode.loadingDocumentFailed,
                message: 'HTTP redirect cycle detected',
                documentUrl: nextUrl.value,
                httpStatusCode: status,
              );
            }
            wireUri = validateAndConvertHttpRequestUrl(
              nextUrl,
              allowInsecureHttp: allowInsecureHttp,
              disallowHttpForDowngrade: sawHttps,
              allowPrivateNetworkLiterals: allowPrivateNetworkLiterals,
              allowUrl: allowUrl,
              httpStatusCode: status,
            );
            currentUrl = nextUrl;
            deadline.currentUrl = currentUrl;
            if (currentUrl.scheme.toLowerCase() == 'https') {
              sawHttps = true;
            }
            continue;
          }
        }

        // 2. Native Fetch / custom `BaseResponseWithUrl` redirect synchronization
        // (evaluated across all runtimes without gating on `followRedirects`):
        if (response case http.BaseResponseWithUrl(url: final reportedUri)) {
          final reportedRaw = reportedUri.toString();
          if (reportedRaw.isNotEmpty) {
            final reportedStrippedUri = reportedUri.hasFragment
                ? reportedUri.removeFragment()
                : reportedUri;
            if (!_isWhatwgWireEquivalent(wireUri, reportedStrippedUri)) {
              hopsUsed++;
              if (hopsUsed > maxRedirects) {
                _discardStream(response.stream);
                throw JsonLdProcessingException(
                  code: JsonLdErrorCode.loadingDocumentFailed,
                  message:
                      'Exceeded maxRedirects ($maxRedirects) on redirected '
                      'HTTP response',
                  documentUrl: currentUrl.value,
                  httpStatusCode: status,
                );
              }
              final reportedStr = reportedStrippedUri.toString();
              final parsedRedirect =
                  Iri.tryParseUri(reportedStr) ?? Iri.tryParse(reportedStr);
              if (parsedRedirect == null) {
                _discardStream(response.stream);
                throw JsonLdProcessingException(
                  code: JsonLdErrorCode.loadingDocumentFailed,
                  message: 'Redirected response URL is not a valid IRI',
                  documentUrl: currentUrl.value,
                  httpStatusCode: status,
                );
              }
              final nextUrl = stripIriFragment(parsedRedirect);
              if (!visitedUrls.add(nextUrl)) {
                _discardStream(response.stream);
                throw JsonLdProcessingException(
                  code: JsonLdErrorCode.loadingDocumentFailed,
                  message: 'HTTP redirect cycle detected on response URL',
                  documentUrl: nextUrl.value,
                  httpStatusCode: status,
                );
              }
              try {
                wireUri = validateAndConvertHttpRequestUrl(
                  nextUrl,
                  allowInsecureHttp: allowInsecureHttp,
                  disallowHttpForDowngrade: sawHttps,
                  allowPrivateNetworkLiterals: allowPrivateNetworkLiterals,
                  allowUrl: allowUrl,
                  httpStatusCode: status,
                );
              } on Object {
                _discardStream(response.stream);
                rethrow;
              }
              currentUrl = nextUrl;
              deadline.currentUrl = currentUrl;
              if (currentUrl.scheme.toLowerCase() == 'https') {
                sawHttps = true;
              }
            }
          }
        }

        // 3. Require a 2xx success status:
        if (status < 200 || status >= 300) {
          _discardStream(response.stream);
          throw JsonLdProcessingException(
            code: JsonLdErrorCode.loadingDocumentFailed,
            message: 'HTTP request failed with status $status',
            documentUrl: currentUrl.value,
            httpStatusCode: status,
          );
        }

        // 4. Parse Content-Type and stateful RFC 8288 Link headers:
        final rawContentType = _firstHeaderValue(
          response.headers,
          'content-type',
        );
        final (essence, mediaProfile) = rawContentType == null
            ? ('', null)
            : parseMediaTypeHeader(rawContentType);
        final isJsonLd = essence == 'application/ld+json';
        final isOtherJson =
            !isJsonLd &&
            (essence == 'application/json' || essence.endsWith('+json'));
        final isAnyJson = isJsonLd || isOtherJson;

        final List<ScannedHttpLink> scannedLinks;
        try {
          scannedLinks = scanRfc8288LinkHeaders(
            response.headers,
            currentUrl: currentUrl,
            httpStatusCode: status,
          );
        } on Object {
          _discardStream(response.stream);
          rethrow;
        }

        if (!isAnyJson) {
          // W3C JSON-LD 1.1 §9.4.1 Step 4: on non-JSON responses, follow the
          // first `Link` with `rel="alternate"` and `type="application/ld+json"`.
          ScannedHttpLink? alternateLink;
          for (var i = 0; i < scannedLinks.length; i++) {
            if (scannedLinks[i].hasAlternateLdJson) {
              alternateLink = scannedLinks[i];
              break;
            }
          }
          _discardStream(response.stream);

          if (alternateLink == null) {
            throw JsonLdProcessingException(
              code: JsonLdErrorCode.loadingDocumentFailed,
              message:
                  'Unsupported non-JSON Content-Type'
                  '${essence.isEmpty ? '' : ' ($essence)'} without Link '
                  'rel="alternate" type="application/ld+json"',
              documentUrl: currentUrl.value,
              httpStatusCode: status,
            );
          }

          hopsUsed++;
          if (hopsUsed > maxRedirects) {
            throw JsonLdProcessingException(
              code: JsonLdErrorCode.loadingDocumentFailed,
              message:
                  'Exceeded maxRedirects ($maxRedirects) while following '
                  'Link rel="alternate"',
              documentUrl: currentUrl.value,
              httpStatusCode: status,
            );
          }

          final resolvedAlt = resolveMatchedLinkHref(
            alternateLink.rawHref,
            currentUrl: currentUrl,
            httpStatusCode: status,
          );
          final nextUrl = stripIriFragment(resolvedAlt);
          if (!visitedUrls.add(nextUrl)) {
            throw JsonLdProcessingException(
              code: JsonLdErrorCode.loadingDocumentFailed,
              message: 'Cycle detected while following Link rel="alternate"',
              documentUrl: nextUrl.value,
              httpStatusCode: status,
            );
          }

          wireUri = validateAndConvertHttpRequestUrl(
            nextUrl,
            allowInsecureHttp: allowInsecureHttp,
            disallowHttpForDowngrade: sawHttps,
            allowPrivateNetworkLiterals: allowPrivateNetworkLiterals,
            allowUrl: allowUrl,
            httpStatusCode: status,
          );
          currentUrl = nextUrl;
          deadline.currentUrl = currentUrl;
          if (currentUrl.scheme.toLowerCase() == 'https') {
            sawHttps = true;
          }
          continue;
        }

        // W3C JSON-LD 1.1 §9.4.1 Step 5: on ordinary JSON (`application/json`
        // or non-`ld+json` `*/*+json`), extract at most one `#context` `Link`
        // header (preserving any `#fragment` on `RemoteDocument.contextUrl`).
        // On `application/ld+json`, `#context` `Link` headers are ignored.
        Iri? resolvedContextUrl;
        if (isOtherJson) {
          ScannedHttpLink? singleContextLink;
          var contextLinkCount = 0;
          for (var i = 0; i < scannedLinks.length; i++) {
            if (scannedLinks[i].hasContextRel) {
              contextLinkCount++;
              singleContextLink ??= scannedLinks[i];
            }
          }
          if (contextLinkCount > 1) {
            _discardStream(response.stream);
            throw JsonLdProcessingException(
              code: JsonLdErrorCode.multipleContextLinkHeaders,
              message:
                  'Multiple HTTP Link headers with '
                  'rel="${JsonLdProfiles.context}" on JSON response',
              documentUrl: currentUrl.value,
              httpStatusCode: status,
            );
          }
          if (singleContextLink != null) {
            try {
              resolvedContextUrl = resolveMatchedLinkHref(
                singleContextLink.rawHref,
                currentUrl: currentUrl,
                httpStatusCode: status,
              );
            } on Object {
              _discardStream(response.stream);
              rethrow;
            }
          }
        }

        // 5. Validate Content-Encoding & clamped Content-Length, then stream
        // bounded response bytes:
        final hasNonIdentityEncoding = _hasNonIdentityContentEncoding(
          response.headers,
        );
        final int? contentLength;
        try {
          contentLength = _parseClampedContentLength(
            response.headers,
            currentUrl: currentUrl,
            httpStatusCode: status,
          );
        } on Object {
          _discardStream(response.stream);
          rethrow;
        }

        if (contentLength != null) {
          if (maxResponseBytes != null &&
              !hasNonIdentityEncoding &&
              contentLength > maxResponseBytes!) {
            _discardStream(response.stream);
            throw JsonLdQuotaException(
              quota: JsonLdQuotaKind.maxInputBytes,
              maxAllowed: maxResponseBytes!,
              observed: contentLength,
              documentUrl: currentUrl.value,
            );
          }
          if (contentLength > kMaxSafeJsonInt) {
            _discardStream(response.stream);
            throw JsonLdProcessingException(
              code: JsonLdErrorCode.loadingDocumentFailed,
              message: 'HTTP Content-Length exceeds safe integer range',
              documentUrl: currentUrl.value,
              httpStatusCode: status,
            );
          }
        }

        final ownedBytes = await deadline.readBoundedBody(
          response.stream,
          maxBytes: maxResponseBytes,
          httpStatusCode: status,
        );

        if (contentLength != null &&
            !const bool.fromEnvironment('dart.library.js_interop') &&
            !hasNonIdentityEncoding &&
            ownedBytes.length != contentLength) {
          throw JsonLdProcessingException(
            code: JsonLdErrorCode.loadingDocumentFailed,
            message: ownedBytes.length < contentLength
                ? 'Premature EOF on HTTP response: expected $contentLength '
                      'bytes from Content-Length, received ${ownedBytes.length}'
                : 'HTTP response body (${ownedBytes.length} bytes) exceeded '
                      'declared Content-Length ($contentLength)',
            documentUrl: currentUrl.value,
            httpStatusCode: status,
          );
        }

        return createOwnedUtf8RemoteDocument(
          documentUrl: currentUrl,
          ownedUtf8Bytes: ownedBytes,
          contentType: essence,
          contextUrl: resolvedContextUrl,
          profile: mediaProfile,
        );
      }
    } finally {
      deadline.dispose();
    }
  }

  /// Idempotently marks this loader closed and closes the inner `http.Client`
  /// when [closeInnerClient] is `true`.
  void close() {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    if (closeInnerClient) {
      _client.close();
    }
  }
}

/// Validates constructor-time `User-Agent` syntax against RFC 9110 §5.5
/// `field-content` (`0x09`, `0x20..0x7E`), disallowing empty strings and
/// leading or trailing `SP`/`HTAB` whitespace.
void _validateUserAgent(String ua) {
  if (ua.isEmpty) {
    throw ArgumentError.value(
      ua,
      'userAgent',
      'Must not be empty; pass null to omit User-Agent',
    );
  }
  final first = ua.codeUnitAt(0);
  final last = ua.codeUnitAt(ua.length - 1);
  if (first == 0x20 || first == 0x09 || last == 0x20 || last == 0x09) {
    throw ArgumentError.value(
      ua,
      'userAgent',
      'Must not contain leading or trailing whitespace',
    );
  }
  for (var i = 0; i < ua.length; i++) {
    final cu = ua.codeUnitAt(i);
    if (cu >= 0x7F || (cu < 0x20 && cu != 0x09)) {
      throw ArgumentError.value(
        ua,
        'userAgent',
        'Contains control or non-ASCII characters outside RFC 9110 field-content',
      );
    }
  }
}

/// Validates [options] `profile` / `requestProfiles` values and formats the
/// RFC 9110 `Accept` request header per W3C JSON-LD 1.1 §9.4.1 Step 2.
String _buildValidatedAcceptHeader(LoadDocumentOptions options, Iri targetUrl) {
  final profiles = <String>[];
  void addProfile(String p) {
    if (p.isEmpty) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.loadingDocumentFailed,
        message: 'LoadDocumentOptions profile must not be empty',
        documentUrl: targetUrl.value,
      );
    }
    for (var i = 0; i < p.length; i++) {
      final cu = p.codeUnitAt(i);
      if (cu < 0x21 || cu > 0x7E || cu == 0x22 || cu == 0x5C) {
        throw JsonLdProcessingException(
          code: JsonLdErrorCode.loadingDocumentFailed,
          message:
              'LoadDocumentOptions profile contains invalid characters for '
              'HTTP Accept parameter',
          documentUrl: targetUrl.value,
        );
      }
    }
    if (!profiles.contains(p)) {
      profiles.add(p);
    }
  }

  if (options.profile != null) {
    addProfile(options.profile!);
  }
  for (var i = 0; i < options.requestProfiles.length; i++) {
    addProfile(options.requestProfiles[i]);
  }

  if (profiles.isEmpty) {
    return 'application/ld+json, application/json;q=0.9, */*;q=0.1';
  }
  final buf = StringBuffer();
  for (var i = 0; i < profiles.length; i++) {
    buf
      ..write('application/ld+json;profile="')
      ..write(profiles[i])
      ..write('", ');
  }
  buf.write('application/ld+json;q=0.95, application/json;q=0.9, */*;q=0.1');
  return buf.toString();
}

bool _isRedirectStatus(int status) =>
    status == 301 ||
    status == 302 ||
    status == 303 ||
    status == 307 ||
    status == 308;

/// Returns the first header value in [headers] matching [lowercaseName]
/// ASCII case-insensitively, or `null` when absent.
String? _firstHeaderValue(Map<String, String> headers, String lowercaseName) {
  for (final entry in headers.entries) {
    if (equalsIgnoreAsciiCase(entry.key, lowercaseName)) {
      return entry.value;
    }
  }
  return null;
}

/// Returns `true` when any ASCII case-insensitive `'content-encoding'` header
/// contains a comma-separated coding token other than `'identity'`.
bool _hasNonIdentityContentEncoding(Map<String, String> headers) {
  for (final entry in headers.entries) {
    if (!equalsIgnoreAsciiCase(entry.key, 'content-encoding')) {
      continue;
    }
    final parts = entry.value.split(',');
    for (var i = 0; i < parts.length; i++) {
      final token = trimOws(parts[i], 0, parts[i].length);
      if (token.isEmpty) {
        continue;
      }
      if (!equalsIgnoreAsciiCase(token, 'identity')) {
        return true;
      }
    }
  }
  return false;
}

/// Parses and validates all ASCII case-insensitive `'content-length'` headers,
/// requiring matching leading-zero-normalized `1*DIGIT` comma-folded values
/// while clamping digit accumulation at `kMaxSafeJsonInt + 1` to prevent
/// 64-bit integer wraparound.
int? _parseClampedContentLength(
  Map<String, String> headers, {
  required Iri currentUrl,
  required int httpStatusCode,
}) {
  String? canonicalDigits;
  int? clampedResult;

  for (final entry in headers.entries) {
    if (!equalsIgnoreAsciiCase(entry.key, 'content-length')) {
      continue;
    }
    final segments = entry.value.split(',');
    for (var i = 0; i < segments.length; i++) {
      final seg = trimOws(segments[i], 0, segments[i].length);
      if (seg.isEmpty) {
        throw JsonLdProcessingException(
          code: JsonLdErrorCode.loadingDocumentFailed,
          message: 'Malformed empty Content-Length header segment',
          documentUrl: currentUrl.value,
          httpStatusCode: httpStatusCode,
        );
      }

      var acc = 0;
      var firstNonZero = -1;
      for (var j = 0; j < seg.length; j++) {
        final cu = seg.codeUnitAt(j);
        if (cu < 0x30 || cu > 0x39) {
          throw JsonLdProcessingException(
            code: JsonLdErrorCode.loadingDocumentFailed,
            message: 'Malformed non-numeric Content-Length header',
            documentUrl: currentUrl.value,
            httpStatusCode: httpStatusCode,
          );
        }
        final digit = cu - 0x30;
        if (firstNonZero < 0 && digit != 0) {
          firstNonZero = j;
        }
        if (acc <= kMaxSafeJsonInt) {
          acc = acc * 10 + digit;
          if (acc > kMaxSafeJsonInt) {
            acc = kMaxSafeJsonInt + 1;
          }
        }
      }

      final normalized = firstNonZero < 0 ? '0' : seg.substring(firstNonZero);
      if (canonicalDigits == null) {
        canonicalDigits = normalized;
        clampedResult = acc;
      } else if (canonicalDigits != normalized) {
        throw JsonLdProcessingException(
          code: JsonLdErrorCode.loadingDocumentFailed,
          message: 'Conflicting duplicate Content-Length header values',
          documentUrl: currentUrl.value,
          httpStatusCode: httpStatusCode,
        );
      }
    }
  }

  return clampedResult;
}

/// Compares fragment-stripped [wireRequestUri] and [reportedResponseUri] for
/// WHATWG Fetch HTTP wire equivalence (normalizing dot segments via
/// [Uri.normalizePath], authority-only empty paths `""` to `"/"`, `%HH` hex
/// casing, and `'` vs. `%27` in `query`).
bool _isWhatwgWireEquivalent(Uri wireRequestUri, Uri reportedResponseUri) {
  final a = wireRequestUri.normalizePath();
  final b = reportedResponseUri.normalizePath();
  if (!equalsIgnoreAsciiCase(a.scheme, b.scheme) ||
      a.userInfo != b.userInfo ||
      !equalsIgnoreAsciiCase(a.host, b.host) ||
      a.port != b.port ||
      a.hasQuery != b.hasQuery) {
    return false;
  }
  final pathA = (a.hasAuthority && a.path.isEmpty) ? '/' : a.path;
  final pathB = (b.hasAuthority && b.path.isEmpty) ? '/' : b.path;
  if (_uppercasePercentTriplets(pathA) != _uppercasePercentTriplets(pathB)) {
    return false;
  }
  if (a.hasQuery) {
    final queryA = _uppercasePercentTriplets(a.query.replaceAll("'", '%27'));
    final queryB = _uppercasePercentTriplets(b.query.replaceAll("'", '%27'));
    if (queryA != queryB) {
      return false;
    }
  }
  return true;
}

String _uppercasePercentTriplets(String s) {
  if (!s.contains('%')) {
    return s;
  }
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final cu = s.codeUnitAt(i);
    if (cu == 0x25 &&
        i + 2 < s.length &&
        _isHex(s.codeUnitAt(i + 1)) &&
        _isHex(s.codeUnitAt(i + 2))) {
      buf
        ..writeCharCode(0x25)
        ..writeCharCode(_toUpperHex(s.codeUnitAt(i + 1)))
        ..writeCharCode(_toUpperHex(s.codeUnitAt(i + 2)));
      i += 2;
    } else {
      buf.writeCharCode(cu);
    }
  }
  return buf.toString();
}

bool _isHex(int cu) =>
    (cu >= 0x30 && cu <= 0x39) ||
    (cu >= 0x41 && cu <= 0x46) ||
    (cu >= 0x61 && cu <= 0x66);

int _toUpperHex(int cu) => (cu >= 0x61 && cu <= 0x66) ? (cu - 0x20) : cu;

/// Safely cancels an unconsumed single-subscription HTTP response [stream],
/// attaching an error-swallowing `onError` listener first so synchronous
/// `RequestAbortedException` / socket-abort errors never escape as unhandled
/// `Zone` errors.
void _discardStream(Stream<List<int>> stream) {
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

/// Coordinates a single monotonic end-to-end deadline across all HTTP hops and
/// body streaming within one [HttpDocumentLoader.call] invocation.
final class _LoaderDeadlineSession {
  final Duration? timeout;
  Iri currentUrl;

  Timer? _timer;
  Completer<Never>? _timeoutRace;
  Completer<void>? _activeAbortCompleter;
  StreamSubscription<List<int>>? _activeSubscription;
  bool _timedOut = false;
  JsonLdProcessingException? _timeoutException;

  _LoaderDeadlineSession({required this.timeout, required Iri initialUrl})
    : currentUrl = initialUrl {
    final duration = timeout;
    if (duration != null) {
      final race = Completer<Never>();
      race.future.ignore();
      _timeoutRace = race;
      _timer = Timer(duration, () {
        _timedOut = true;
        final err = _buildTimeoutException();
        _timeoutException = err;
        final abort = _activeAbortCompleter;
        _activeAbortCompleter = null;
        if (abort != null && !abort.isCompleted) {
          abort.complete();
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
  }

  /// Sends a single `GET` request under this session's monotonic deadline.
  Future<http.StreamedResponse> sendRequest({
    required http.Client client,
    required Uri uri,
    required bool followRedirects,
    required String acceptHeader,
    required String? userAgent,
  }) async {
    if (_timedOut) {
      throw _timeoutException ?? _buildTimeoutException();
    }

    final abortCompleter = Completer<void>();
    _activeAbortCompleter = abortCompleter;
    final request =
        http.AbortableRequest('GET', uri, abortTrigger: abortCompleter.future)
          ..followRedirects = followRedirects
          ..headers['Accept'] = acceptHeader;
    if (userAgent != null) {
      request.headers['User-Agent'] = userAgent;
    }

    final sendFuture = client.send(request);
    unawaited(
      sendFuture.then((lateResponse) {
        if (_timedOut) {
          _discardStream(lateResponse.stream);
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
    } on Exception catch (e) {
      if (identical(e, _timeoutException)) {
        rethrow;
      }
      if (_timedOut) {
        throw _timeoutException ?? _buildTimeoutException();
      }
      throw _mapTransportException(e);
    } finally {
      if (identical(_activeAbortCompleter, abortCompleter)) {
        _activeAbortCompleter = null;
      }
    }
  }

  /// Streams [stream] into an owned [Uint8List] while enforcing [maxBytes]
  /// incrementally per chunk and racing against this session's deadline.
  Future<Uint8List> readBoundedBody(
    Stream<List<int>> stream, {
    required int? maxBytes,
    required int httpStatusCode,
  }) async {
    if (_timedOut) {
      _discardStream(stream);
      throw _timeoutException ?? _buildTimeoutException();
    }

    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List>();
    var observedBytes = 0;

    StreamSubscription<List<int>>? sub;
    sub = stream.listen(
      (chunk) {
        observedBytes += chunk.length;
        if (maxBytes != null && observedBytes > maxBytes) {
          final active = sub;
          sub = null;
          _activeSubscription = null;
          if (active != null) {
            unawaited(active.cancel().catchError((Object _) {}));
          }
          if (!completer.isCompleted) {
            completer.completeError(
              JsonLdQuotaException(
                quota: JsonLdQuotaKind.maxInputBytes,
                maxAllowed: maxBytes,
                observed: observedBytes,
                documentUrl: currentUrl.value,
              ),
            );
          }
          return;
        }
        builder.add(chunk);
      },
      onError: (Object error, StackTrace stackTrace) {
        _activeSubscription = null;
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
      onDone: () {
        _activeSubscription = null;
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      cancelOnError: true,
    );
    _activeSubscription = sub;

    try {
      final race = _timeoutRace;
      if (race == null) {
        return await completer.future;
      }
      return await Future.any<Uint8List>(<Future<Uint8List>>[
        completer.future,
        race.future,
      ]);
    } on JsonLdQuotaException {
      if (_timedOut) {
        throw _timeoutException ?? _buildTimeoutException();
      }
      rethrow;
    } on Exception catch (e) {
      if (identical(e, _timeoutException)) {
        rethrow;
      }
      if (_timedOut) {
        throw _timeoutException ?? _buildTimeoutException();
      }
      throw _mapTransportException(e, httpStatusCode: httpStatusCode);
    } finally {
      _activeSubscription = null;
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _activeAbortCompleter = null;
    _activeSubscription = null;
  }

  JsonLdProcessingException _buildTimeoutException() =>
      JsonLdProcessingException(
        code: JsonLdErrorCode.loadingDocumentFailed,
        message:
            'HTTP document request timed out after '
            '${timeout!.inMilliseconds} ms',
        documentUrl: currentUrl.value,
      );

  /// Translates [e] into a scrubbed [JsonLdProcessingException], reading only
  /// `http.ClientException.message` (never unredacted `.uri` or `.toString()`).
  JsonLdProcessingException _mapTransportException(
    Exception e, {
    int? httpStatusCode,
  }) {
    final detail = switch (e) {
      http.ClientException(:final message) => message,
      FormatException(:final message) => message,
      _ => 'HTTP transport error',
    };
    return JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message: detail.isEmpty
          ? 'HTTP transport error'
          : 'HTTP transport error: $detail',
      documentUrl: currentUrl.value,
      httpStatusCode: httpStatusCode,
    );
  }
}
