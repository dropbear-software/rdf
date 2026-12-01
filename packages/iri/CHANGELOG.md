## 1.0.0

* Ground-up `1.0.0` replacement of experimental `0.2.x` with zero external runtime dependencies across Native Dart VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).
* Added sealed `IriReference` hierarchy (`Iri` and `RelativeIriReference`) backed by a single validated `String` field without case, port, path-segment, or NFKC normalization.
* Added single-pass validation against W3C RDF 1.2 Concepts Appendix G (`iri-grammar.abnf`), covering RFC 3986, RFC 3987, and RFC 6874 IPv6 zone identifiers (`%25`), with credential-redacted and control/`Bidi_Control`-escaped `FormatException` diagnostics.
* Added Unicode code-point equality (`==`, `hashCode`) and surrogate-adjusted Unicode scalar ordering (`Comparable<IriReference>`).
* Added non-normalizing RFC 3986 Section 5.2 forward resolution (`Iri.resolve`, `Iri.resolveString`) with $O(N)$ `remove_dot_segments` and the RFC 3986 Section 3.3 `/.` path-recomposition guard.
* Added conservative Apache Jena `IRIx`-style inverse relativization (`Iri.tryRelativize`).
* Added uncached on-demand component slicing (`scheme`, `authority`, `userInfo`, `host`, `port`, `portValue`, `path`, `query`, `fragment`), guarded `dart:core` `Uri` interoperability (`fromUri`, `toUriString`, `toUri` with optional `hostEncoder`), and RFC 3987 Section 3.2 URI-to-IRI conversion (`Iri.tryParseUri`, `IriReference.tryParseUriReference`, `IriReference.tryDecodeUriPath`).
