# `package:iri`

Zero-dependency Internationalized Resource Identifier (IRI) validation, exact Unicode code-point comparison, Unicode code-point ordering, forward relative resolution, and conservative inverse relativization for W3C RDF 1.1 and 1.2 across Native Dart VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Why Not `dart:core` `Uri` for RDF?

Under W3C RDF 1.1 and RDF 1.2 Concepts Section 3.3, two IRIs denote the same RDF graph node if and only if they contain the **exact same sequence of Unicode code points** (RFC 3987 Section 5.3.1 *Simple String Comparison*). `dart:core` `Uri` normalizes inputs on parse—lowercasing schemes and hosts, stripping default ports such as `:80`, collapsing `/./` and `/../` dot segments, percent-encoding non-ASCII characters into UTF-8 `%HH` bytes, and rejecting RFC 6874 IPv6 zone identifiers (`%25`).

`package:iri` preserves validated strings verbatim in a single-field sealed type hierarchy (`IriReference` -> `Iri` | `RelativeIriReference`).

## Quick Start

```dart
import 'package:iri/iri.dart';

void main() {
  // 1. Validate IRIs without mutating case, ports, dot segments, or Unicode:
  final upper = Iri.parse('HTTP://Example.ORG:80/館');
  final lower = Iri.parse('http://example.org/館');
  print(upper == lower); // false (distinct RDF nodes)

  // 2. Narrow IRI-references via exhaustive Dart 3 pattern matching:
  final ref = IriReference.parse('../other/item?lang=ja#sec1');
  switch (ref) {
    case Iri(:final scheme):
      print('Schemed IRI ($scheme): $ref');
    case RelativeIriReference(:final path):
      print('Relative reference: $path');
  }

  // 3. Non-normalizing RFC 3986 §5.2 forward resolution:
  final base = Iri.parse('https://example.org/Directory/doc.ttl');
  final resolved = base.resolve(ref);
  print(resolved); // https://example.org/other/item?lang=ja#sec1

  // 4. Conservative Apache Jena IRIx-style inverse relativization:
  final target = Iri.parse('https://example.org/Directory/sub/42');
  final shortened = base.tryRelativize(target);
  print(shortened); // sub/42 (guarantees base.resolve(shortened!) == target)

  // 5. Guarded conversion to dart:core Uri at HTTP I/O boundaries:
  final uri = resolved.toUri();
  print(uri); // https://example.org/other/item?lang=ja#sec1
}
```

## Standards Conformance Matrix (`1.0.0`)

| Specification / Feature | Status in `package:iri` `1.0.0` | Notes |
| :--- | :--- | :--- |
| W3C RDF 1.2 Appendix G Consolidated ABNF | Supported | Full single-pass validation over `IRI` and `IRI-reference` (`ucschar`, `iquery`-only `iprivate`, `IPv6address`, `IPvFuture`). |
| RFC 6874 IPv6 Zone Identifiers (`%25`) | Supported | Validated in `IP-literal` (`[fe80::1%25eth0]`); `toUriString()` preserves `%25`, while `toUri()` throws `UnsupportedError`. |
| RFC 3987 §5.3.1 Simple String Comparison | Supported | `==` and `hashCode` compare exact Unicode code points; `compareTo` sorts by Unicode scalar value (`U+E000..U+FFEF` before `U+10000+`). |
| RFC 3986 §5.2 Relative Resolution & §3.3 `/.` Guard | Supported | $O(N)$ `remove_dot_segments`, verbatim `Base.path` copy when `R.path == ""`, and `/.` prefix guard when `T.authority == null && T.path.startsWith('//')`. |
| Inverse Relativization (`tryRelativize`) | Supported | Conservative Jena `IRIx` model (same-or-child directory on query/fragment-free hierarchical bases, with `.` and `./` guards). |
| RFC 3987 §3.1 Step 2 IRI-to-URI Encoding | Supported | `toUriString` / `toUri` UTF-8 `%HH` encodes `userInfo`, `path`, `query`, and `fragment`; non-ASCII `reg-name` hosts require a `hostEncoder` callback. |
| RFC 3987 §3.2 URI-to-IRI Conversion | Supported | `Iri.tryParseUri`, `IriReference.tryParseUriReference`, and `IriReference.tryDecodeUriPath` decode valid shortest-form UTF-8 `%80..%FF` `ucschar` (and `iquery` `iprivate`) sequences while preserving ASCII `%00..%7F`, `IP-literal` `%25` zone IDs, and `Bidi_Control` triplets. |
| RFC 3987 §5.3.2.2 Unicode NFC & Syntax Normalization | Deferred (`iri_unicode`) | Omitted from `package:iri` to exclude ~50–120 KB of Unicode Character Database tables from JS/Wasm bundles. |
| IDNA2008 / UTS #46 Punycode Host Encoding | Deferred (`iri_idna`) | Plugs into `toUri(hostEncoder: ...)` / `toUriString(hostEncoder: ...)`. |
| RFC 3987 §4.1 / §4.2 & Unicode `Bidi_Control` Linting | Deferred (`iri_unicode`) | Appendix G permits Bidi formatting characters in `ucschar`; `FormatException` messages escape all 12 Unicode `Bidi_Control` characters. |

## Terminology & `dart:core` `Uri` Differences

* **`Iri` vs. `IriReference.isAbsoluteIri` vs. `Uri.isAbsolute`:** Every `Iri` has a non-empty `scheme` and is valid in an RDF graph (whether or not it has a `#fragment`). `isAbsoluteIri` implements the RFC 3987 `absolute-IRI` rule (`hasScheme && !hasFragment`). `.isAbsolute` is intentionally omitted to avoid confusion with `dart:core` `Uri.isAbsolute`, which returns `false` whenever a fragment is present.
* **Delimiter-Presence Predicates (`hasAuthority`, `hasUserInfo`, `hasPort`, `hasQuery`, `hasFragment`):** Unlike `dart:core` `Uri` (which returns `false` on empty components), `package:iri`'s `has*` getters test delimiter presence (`component != null`), returning `true` on `file:///path` (`authority == ""`), `http://x?` (`query == ""`), and `http://example.org/ns#` (`fragment == ""`).

## Parser Memory Guidance on JavaScript (`dart2js` / V8)

When parsing IRIs directly out of multi-megabyte RDF document buffers via `Iri.parse(buffer, start, end)` or `base.resolveString(buffer, start, end)`, V8's `String.prototype.substring` may allocate a `SlicedString` that retains a reference to the parent `buffer`. If parsed `Iri` instances are stored in long-lived in-memory graph collections beyond the lifetime of the source document buffer, downstream graph builders or string-interning pools should materialize detached string copies for retained IRIs.
