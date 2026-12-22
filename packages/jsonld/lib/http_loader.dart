/// Opt-in W3C JSON-LD 1.1 Section 9.4.1 HTTP/HTTPS document loader
/// (`package:jsonld/http_loader.dart`).
///
/// Importing `package:jsonld/jsonld.dart` alone never pulls `package:http`
/// into offline or context-free builds; import this library alongside
/// `package:jsonld/jsonld.dart` when dereferencing live HTTP/HTTPS JSON-LD
/// documents or remote `@context` definitions via [HttpDocumentLoader]:
///
/// ```dart
/// import 'package:iri/iri.dart';
/// import 'package:jsonld/http_loader.dart';
/// import 'package:jsonld/jsonld.dart';
///
/// Future<void> run() async {
///   final pinned = InMemoryDocumentLoader.fromJsonMap({
///     'https://schema.org': '{"@context":{"@vocab":"https://schema.org/"}}',
///   });
///   final network = HttpDocumentLoader();
///   try {
///     final expanded = await expandAsync(
///       JsonLdInput.iri(Iri.parse('https://example.org/profile.jsonld')),
///       documentLoader: pinned.withAsyncFallback(network.call),
///     );
///     print(expanded);
///   } finally {
///     network.close();
///   }
/// }
/// ```
///
/// ### Security, Authentication, & Browser CORS Boundaries
///
/// * **Pinned Catalogs & DNS-Rebinding Defense:** [HttpDocumentLoader] blocks
///   `http://` URLs (`allowInsecureHttp: false`), `https -> http` downgrades,
///   URL `userInfo` credentials, and syntactic private/loopback IPv4, IPv6,
///   `localhost`, and numeric/octal/hex IPv4 `reg-name` literals
///   (`allowPrivateNetworkLiterals: false`) by default. Because `package:http`
///   cannot inspect resolved DNS answers, multi-tenant backend services
///   processing untrusted `@context` URLs should combine
///   [InMemoryDocumentLoader.withAsyncFallback] pinned context catalogs with
///   [HttpDocumentLoader.allowUrl] host allowlists or socket/proxy-level DNS
///   egress filtering.
/// * **Origin-Scoped Credentials:** [HttpDocumentLoader] sends zero ambient
///   authentication headers so multi-origin `@context` loads never leak bearer
///   tokens or cookies on initial requests or cross-origin redirects. Inject a
///   custom `http.BaseClient` when origin-scoped authentication is required.
/// * **Browser `window.fetch` (`BrowserClient`):** By leaving
///   [HttpDocumentLoader.userAgent] `null` by default, browser requests send
///   only CORS-safelisted `Accept` headers without unsolicited preflight
///   requests. Cross-origin RFC 8288 `Link` headers are visible in browsers
///   only when listed in the server's `Access-Control-Expose-Headers` header.
///
/// @docImport 'jsonld.dart';
/// @docImport 'src/http/http_document_loader.dart';
library;

export 'src/http/http_document_loader.dart' show HttpDocumentLoader;
