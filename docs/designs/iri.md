# Foundational IRI Primitive Package (`package:iri`) for RDF 1.1 & 1.2

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-11-16

--------------------------------------------------------------------------------

## Overview

> [!NOTE]
> `package:iri` remains at `1.0.0` with zero runtime dependencies (subsequently extended with RFC 3987 §3.2 URI-to-IRI conversion methods `Iri.tryParseUri`, `IriReference.tryParseUriReference`, and `IriReference.tryDecodeUriPath` per [sparql_gsp.md](./sparql_gsp.md)). Workspace root [pubspec.yaml](../../pubspec.yaml) and [README.md](../../README.md) subsequently expanded to register sibling packages `packages/xsd` ([xsd.md](./xsd.md)), `packages/rdf_dart` (`0.1.0`–`0.5.0`, including `turtle.dart`, `trig.dart`, `reasoner.dart`, and `canonicalization.dart`; see [rdf_dart.md](./rdf_dart.md), [rdf_dart_ntriples_nquads.md](./rdf_dart_ntriples_nquads.md), [rdf_dart_turtle_trig.md](./rdf_dart_turtle_trig.md), [rdf_dart_reasoner.md](./rdf_dart_reasoner.md), [rdf_dart_json_datatype.md](./rdf_dart_json_datatype.md), and [rdf_dart_canonicalization.md](./rdf_dart_canonicalization.md)), `packages/sparql` (`0.1.0`–`0.4.0`; see [sparql_gsp.md](./sparql_gsp.md), [sparql_protocol.md](./sparql_protocol.md), [sparql_protocol_server.md](./sparql_protocol_server.md), and [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md)), and `packages/oxigraph` (`0.1.0`–`0.3.0`; see [sparql_protocol_server.md](./sparql_protocol_server.md) and [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md)).

This document specifies `package:iri` (`1.0.0`), the first package in a new Dart Pub Workspace (`/home/mark/Code/egm_rdf`) dedicated to W3C Resource Description Framework (RDF) 1.1 and 1.2 and Linked Data specifications. An Internationalized Resource Identifier (IRI, defined by IETF RFC 3987) generalizes ASCII Uniform Resource Identifiers (URIs, defined by RFC 3986) so web and graph identifiers can contain Unicode characters directly without percent-encoding them into ASCII hex triplets.

`package:iri` replaces the author's experimental `0.2.x` `iri` package (which has zero published `pub.dev` dependents) with a zero-dependency `1.0.0` library that runs identically on the Native Dart VM, JavaScript (`dart2js` / `ddc`), and WebAssembly (`dart2wasm`). It provides ABNF syntax validation, exact code-point equality, Unicode code-point sorting, forward relative resolution, and inverse relativization primitives required by downstream workspace packages (`rdf_dart` and parsers/serializers for N-Triples, N-Quads, Turtle, TriG, JSON-LD, and SPARQL).

## The Problem

In RDF 1.1 and RDF 1.2, every global node, edge predicate, literal datatype, and named graph is identified by an IRI. Under W3C RDF 1.2 Concepts Section 3.3 ([RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html#L2744-L2766)), RDF treats IRIs under invariants that existing Dart libraries violate:

1.  **Exact Unicode Code-Point Equality:** Two IRIs in an RDF graph represent the same node if and only if they contain the exact same sequence of Unicode code points (*Simple String Comparison*, [rfc3987.txt](../../specs/rfc3987.txt#L1272-L1324)). `http://EXAMPLE.org/~alice`, `http://example.org/~alice`, and `http://example.org/%7Ealice` are three distinct nodes in an RDF graph.
2.  **`dart:core` `Uri` Mutates Inputs and Rejects Valid RDF IRIs:** Dart's built-in `Uri` class implements RFC 3986 ASCII URIs. During parsing and resolution, `Uri` lowercases schemes and hosts, strips default ports such as `:80`, collapses `/./` and `/../` dot segments, percent-encodes non-ASCII characters into UTF-8 `%HH` bytes, and throws `FormatException` on RFC 6874 IPv6 zone identifiers (`%25`). Using `Uri` to store or resolve RDF IRIs silently merges distinct graph nodes, alters Unicode identifiers, and fails official W3C RDF 1.1 and 1.2 conformance test suites.
3.  **Existing `pub.dev` Options Violate Spec Equality and Bundle Unicode Lookup Tables:** Legacy `package:iri` (`0.2.x`) wraps `dart:core` `Uri`, pulls in external Unicode (`unorm_dart`) and Punycode (`punycoder`) dependencies, and mutates input strings using Unicode Compatibility Composition (NFKC)—breaking RDF code-point equality while bundling ~50–120 KB of lookup tables into JavaScript and WebAssembly builds. Other RDF libraries on `pub.dev` couple IRI types directly into combined graph and codec packages rather than exposing an independent leaf primitive.
4.  **Missing Non-Normalizing Resolution and Relativization:** Concrete RDF syntaxes (such as Turtle, TriG, and JSON-LD) rely on `@base` directives in both directions: parsers resolve relative IRI references (`<../item>`) into full IRIs without altering case or non-ASCII characters, and serializers shorten full IRIs back into relative IRI references (`tryRelativize`) that resolve back to the exact original IRI (`base.resolve(rel) == target`). Neither capability exists in the Dart SDK.

`package:iri` solves this by providing immutable, single-string-backed IRI types validated at construction against the W3C RDF 1.2 consolidated Augmented Backus-Naur Form (ABNF) grammar ([iri-grammar.abnf](../../specs/iri-grammar.abnf)), paired with non-normalizing forward resolution, round-trip-safe inverse relativization, lossless on-demand component slicing, and guarded conversion to `dart:core` `Uri` at HTTP/file I/O boundaries.

## Goals

*   **Zero-Dependency Multi-Runtime Workspace Foundation:** Establish a Dart Pub Workspace (`sdk: ^3.14.0`, pinned intentionally to target the current latest Dart SDK and `dart2wasm` toolchain) hosting `packages/iri` (`package:iri` `1.0.0`) with zero external runtime dependencies, passing identical test suites across Native Dart VM (`vm`), JavaScript (`chrome` / `dart2js`), and WebAssembly (`chrome` / `dart2wasm`).
*   **W3C RDF 1.1 & 1.2 Syntax Conformance:** Validate both resolved IRIs (with a scheme) and relative IRI references against [iri-grammar.abnf](../../specs/iri-grammar.abnf) (incorporating RFC 3986, RFC 3987, and RFC 6874 IPv6 zone identifiers), achieving 100% pass rates on IRI syntax and resolution test cases derived from RFC 3986, RFC 3987, and W3C RDF test suites.
*   **RDF-Compliant Equality, Ordering, and Compact Memory Footprint:** Store only a single validated `String` per IRI instance (with zero cached-offset fields on graph IRIs), enforce exact Unicode code-point equality (`==` and `hashCode`), and implement Unicode code-point ordering (`Comparable`) required by SPARQL `ORDER BY` and W3C RDF Dataset Canonicalization (`RDF-CANON`).
*   **Verbatim Forward Resolution (`resolve`, `resolveString`):** Resolve relative and scheme-qualified IRI references against a base `Iri` per RFC 3986 Section 5.2 (including the RFC 3986 Section 3 / Section 3.3 `/.` path-recomposition guard preventing leading `//` path segments from being reinterpreted as authorities) in $O(N)$ worst-case time, preserving ASCII case and Unicode characters verbatim and supporting direct `[start, end]` buffer-slice resolution without intermediate wrapper allocation.
*   **Round-Trip-Safe Inverse Relativization (`tryRelativize`):** Compute compact relative IRI references from a target `Iri` against a base `Iri` for downstream Turtle, TriG, and JSON-LD serializers, guaranteeing that `base.resolve(relativized) == target` holds for every non-null output.
*   **Lossless Component Slicing, Guarded `Uri` Interop, and Safe Diagnostics:** Provide on-demand component slicing that distinguishes absent delimiters (`null`) from empty components (`""`), guarded conversion to and from `dart:core` `Uri` (with an optional `hostEncoder` callback for future internationalized domain name packages), allocation-free `tryParse` failure handling, and standard `dart:core` `FormatException` diagnostics that mask `userinfo` credentials and escape control, surrogate, noncharacter, and bidirectional formatting code points.

## Non-Goals

*   **Unicode Normalization Lookup Tables (NFC / NFKC):** Implementing Unicode Normalization Form C (RFC 3987 Section 5.3.2.2) or standalone syntax normalization (RFC 3987 Section 5.3.2) inside `package:iri` `1.0.0` is excluded to keep ~50–120 KB of Unicode Character Database tables out of core JS/Wasm bundles; normalization belongs in a future sibling workspace package (`iri_unicode`).
*   **IDNA2008 / UTS #46 / Punycode Lookup Tables:** Built-in domain-label Punycode encoding (`RFC 5890`–`5893`) and symmetric `Codec<Iri, Uri>` implementations are excluded from `package:iri` `1.0.0`; non-ASCII host encoding plugs into `toUri` / `toUriString` via a caller-supplied `hostEncoder` callback from a future sibling IDNA package (`iri_idna`).
*   **Bidirectional Formatting and Directionality Linting (RFC 3987 §4.1 / §4.2 & Unicode `Bidi_Control`):** Rejecting RFC 3987 Section 4.1 formatting characters, Unicode 6.3+ `Bidi_Control` isolates (`U+061C`, `U+2066..U+2069`), or RFC 3987 Section 4.2 component `Bidi_Class` mixing during parsing is out of scope for `1.0.0` (W3C RDF 1.2 Appendix G allows Bidi formatting characters in `ucschar`; Bidi security linting belongs in `iri_unicode`, while `package:iri` escapes all 12 `Bidi_Control` characters in `FormatException` messages).
*   **Concrete RDF Syntax Escape and `@prefix` Processing:** Decoding Turtle, N-Triples, JSON-LD, or SPARQL lexical escapes (`\uXXXX`, `\UXXXXXXXX`), stripping `<...>` brackets, and expanding `@prefix` compact IRIs are the responsibility of concrete syntax lexers and `rdf_dart`.
*   **Scheme-Specific Validation and HTML Form Query Maps:** Enforcing HTTP-specific host rules (non-normative Section 3.3.1 of [RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html#L2799-L2888)) or `application/x-www-form-urlencoded` query parameter maps (`+` to space) is out of scope.

## Open Questions

*   None currently open.

## Critical User Journeys (CUJs)

### CUJ 1: Validating and Storing IRIs in an RDF Graph Without Normalization

*   **Given**: A downstream N-Triples parser or `rdf_dart` caller holds raw IRI substrings inside a document buffer—including mixed-case hosts (`HTTP://Example.ORG/館`), undecoded `%7E` vs. `~` paths, `iprivate` characters in queries, and malformed inputs (such as lone UTF-16 surrogates, unescaped spaces, or `iprivate` characters in `#fragment`).
*   **When**: The caller invokes `Iri.parse(buffer, start, end)` (or `Iri.tryParse(buffer, start, end)`) and inserts valid `Iri` instances into a `Set<Iri>` or sorts them with `Comparable`.
*   **Then**: Valid IRIs are accepted in a single pass and preserve their exact input string (`HTTP://Example.ORG/館` != `http://example.org/館`); `Comparable` orders supplementary Unicode code points (`U+10000+`) after Basic Multilingual Plane code points (`U+E000..U+FFEF`); `tryParse` returns `null` on invalid inputs without allocating substrings or exceptions; and `parse` throws a `dart:core` `FormatException` whose `offset` pinpoints the exact UTF-16 index in `buffer` while masking credentials and escaping control/`Bidi_Control` characters in `message`.

### CUJ 2: Resolving Relative IRI References Against `@base` in RDF Parsers

*   **Given**: A Turtle, TriG, or JSON-LD parser has parsed `@base <https://example.org/dir/doc.ttl>` into an `Iri` `base` (or an authority-less base such as `urn:/catalog/v1`) and encounters relative tokens (`<#section>`, `<../other/item>`, `<.//a:b:c>`) and scheme-qualified tokens containing dot segments (`<https://example.org/a/../b>`).
*   **When**: The parser calls `base.resolveString(buffer, start, end)` (or `base.resolve(reference)`).
*   **Then**: Each token is validated and resolved in $O(N)$ time into a syntactically valid `Iri` with dot segments removed (`https://example.org/other/item`, `https://example.org/b`), Unicode characters and case preserved verbatim, and authority-less `.//` paths guarded as `urn:/.//a:b:c` per RFC 3986 Section 3.3 so leading `//` path segments are not reinterpreted as an authority component during recomposition.

### CUJ 3: Relativizing Graph IRIs Against `@base` in RDF Serializers

*   **Given**: A Turtle, TriG, or JSON-LD serializer holds a query- and fragment-free `base` `Iri` (`https://example.org/data/items/index` or empty-path `https://example.org`) and is serializing graph `Iri` nodes—including same-or-child directory paths (`https://example.org/data/items/42`), colon-bearing segments (`https://example.org/data/items/foo:bar`), sibling subtrees (`https://example.org/other/1`), and IRIs containing dot segments (`https://example.org/data/items/../raw`).
*   **When**: The serializer calls `base.tryRelativize(targetIri)` and falls back to `targetIri` when the result is `null`.
*   **Then**: Same-or-child directory targets produce a `RelativeIriReference` (`42`, `./foo:bar` prefixed so `foo:` is not parsed as a scheme), out-of-directory or dot-segment-bearing targets return `null`, and every non-null `RelativeIriReference` satisfies `base.resolve(result) == targetIri`.

### CUJ 4: Bridging an IRI to `dart:core` `Uri` for HTTP Dereferencing

*   **Given**: A SPARQL client or JSON-LD remote context loader holds an `Iri` (`https://example.org/SPARQL?query=館` or an internationalized domain `https://bücher.example/context.jsonld`) and needs a `dart:core` `Uri` to pass to `package:http`.
*   **When**: The caller invokes `iri.toUri()` (without an IDNA encoder, or with a `hostEncoder` callback from a future IDNA package).
*   **Then**: For ASCII-host IRIs, non-ASCII path/query/fragment characters are UTF-8 `%HH` encoded per RFC 3987 Section 3.1 Step 2 into a valid `Uri`; for non-ASCII hosts without a `hostEncoder`, `toUri()` throws an `UnsupportedError` indicating that an IDNA `hostEncoder` callback is required rather than percent-encoding the hostname.

## Technical Plan (Architecture)

### 1. Workspace and Package Structure

The repository root (`/home/mark/Code/egm_rdf`) is configured as a native Dart Pub Workspace (`sdk: ^3.14.0`, `publish_to: none`) with shared static analysis (`implementation_imports: error`, `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true`). Local reference specifications reside in git-ignored `specs/` (`rfc3987.txt`, `iri-grammar.abnf`, `RDF 1.2 Concepts and Abstract Data Model.html`), while `packages/iri` (`package:iri` `1.0.0`) exposes a single public barrel ([iri.dart](../../packages/iri/lib/iri.dart)) exporting `IriReference`, `Iri`, and `RelativeIriReference` over an acyclic `lib/src/` module graph in which leaf modules operate on raw `String` and integer slice bounds below `iri_reference.dart`.

```mermaid
flowchart TD
    subgraph Workspace["Dart Pub Workspace (/home/mark/Code/egm_rdf)"]
        Specs["specs/ (RFC 3987, RDF 1.2 HTML, iri-grammar.abnf)"]
        subgraph PkgIri["packages/iri (Zero External Dependencies)"]
            Barrel["lib/iri.dart (Exports IriReference, Iri, RelativeIriReference)"]
            Model["lib/src/iri_reference.dart (Core Sealed Hierarchy)"]
            Validator["lib/src/validator.dart (Single-Pass ABNF Scanner)"]
            AsciiTable["lib/src/ascii_table.dart (128-Byte ASCII Flags & Unicode Ranges)"]
            Diagnostics["lib/src/diagnostics.dart (Redacted & Escaped FormatException Builder)"]
            Components["lib/src/components.dart (Uncached Component Slicing & Internal Spans)"]
            Resolver["lib/src/resolver.dart (RFC 3986 §5.2 + §3.3 /. Recomposition Guard)"]
            Relativizer["lib/src/relativizer.dart (Jena IRIx-Style Conservative Relativizer)"]
            UriInterop["lib/src/uri_interop.dart (RFC 3987 §3.1/§3.2 + hostEncoder Hook)"]
            Barrel --> Model
            Model --> Validator
            Model --> Components
            Model --> Resolver
            Model --> Relativizer
            Model --> UriInterop
            Model --> Diagnostics
            Resolver --> Validator
            Resolver --> Components
            Resolver --> Diagnostics
            Relativizer --> Components
            Relativizer --> Resolver
            UriInterop --> AsciiTable
            UriInterop --> Validator
            UriInterop --> Components
            Validator --> AsciiTable
            Validator --> Diagnostics
            Diagnostics --> AsciiTable
        end
        FutureRdf["Downstream Workspace Packages (package:rdf_dart, package:sparql, package:oxigraph, plus future rdf_jsonld, iri_idna, iri_unicode)"]
        FutureRdf --> Barrel
    end
```

### 2. Core Type Hierarchy and Memory Layout

To reflect `IRI-reference = IRI / irelative-ref` ([iri-grammar.abnf](../../specs/iri-grammar.abnf#L8)) without duplicating APIs or breaking `Object.==` symmetry, all IRI types live in one sealed hierarchy inside [iri_reference.dart](../../packages/iri/lib/src/iri_reference.dart):

*   **`sealed class IriReference implements Comparable<IriReference>`**:
    *   Holds a single field: `final String value`. Contains zero `late` or mutable cache fields and exposes **no `const` generative constructor** (mirroring `dart:core` `Uri` so every `IriReference` instance is validated at construction; downstream RDF vocabularies declare `static final` lazy singletons).
    *   `IriReference.parse(String input, [int start = 0, int? end])` and `IriReference.tryParse(String input, [int start = 0, int? end])` return an **`Iri` instance** whenever a `scheme` is matched and a **`RelativeIriReference` instance** when `scheme` is absent. Callers narrow schemed references via `if (ref is Iri)` with zero re-validation or wrapper allocation.
    *   `operator ==` evaluates `other is IriReference && value == other.value`; `hashCode` delegates to `value.hashCode`; `toString()` returns `value`.
    *   `compareTo(IriReference other)` implements **Unicode code-point order** rather than Dart's UTF-16 `String.compareTo`. On the first differing UTF-16 code unit where either unit is `>= 0xD800`, surrogate units (`0xD800..0xDFFF`) are biased above BMP units (`0xE000..0xFFFF`), sorting `U+E000..U+FFEF` before supplementary planes `U+10000..U+10FFFD` in $O(N)$ worst-case time and $O(1)$ auxiliary space.
*   **`final class Iri extends IriReference`**:
    *   Represents a resolved IRI with a guaranteed non-empty scheme (`@override String get scheme`), legal in an RDF 1.1 or 1.2 abstract graph, and provides `resolve`, `resolveString`, and `tryRelativize`.
*   **`final class RelativeIriReference extends IriReference`**:
    *   Represents a scheme-less relative reference (`@override Null get scheme => null`). Exposes only a package-private constructor and is produced via `IriReference.parse` / `tryParse` / `tryParseUriReference` / `fromUri` (when no scheme is present) and `Iri.tryRelativize`.

### 3. Public API Signatures and Component Slicing Contract

[iri.dart](../../packages/iri/lib/iri.dart) exports exclusively the three sealed hierarchy classes below:

```dart
sealed class IriReference implements Comparable<IriReference> {
  final String value;

  static IriReference parse(String input, [int start = 0, int? end]);
  static IriReference? tryParse(String input, [int start = 0, int? end]);
  static IriReference? tryParseUriReference(String uriString);
  static IriReference fromUri(Uri uri);
  static String? tryDecodeUriPath(String asciiPath);

  String? get scheme;
  String? get authority;
  String? get userInfo;
  String? get host;
  String? get port;
  int? get portValue;
  String get path;
  String? get query;
  String? get fragment;

  bool get hasScheme;
  bool get isRelative;
  bool get hasAuthority;
  bool get hasUserInfo;
  bool get hasPort;
  bool get hasQuery;
  bool get hasFragment;
  bool get isAbsoluteIri;

  String toUriString({String Function(String regName)? hostEncoder});
  Uri toUri({String Function(String regName)? hostEncoder});

  @override
  int compareTo(IriReference other);
  @override
  bool operator ==(Object other);
  @override
  int get hashCode;
  @override
  String toString();
}

final class Iri extends IriReference {
  static Iri parse(String input, [int start = 0, int? end]);
  static Iri? tryParse(String input, [int start = 0, int? end]);
  static Iri? tryParseUri(String uriString);
  static Iri fromUri(Uri uri);

  @override
  String get scheme;

  Iri resolve(IriReference reference);
  Iri resolveString(String input, [int start = 0, int? end]);
  RelativeIriReference? tryRelativize(Iri target);
}

final class RelativeIriReference extends IriReference {
  @override
  Null get scheme;
}
```

Uncached component getters on `IriReference` slice substrings on demand:

| Member | Type on `IriReference` | Type on `Iri` | Semantics |
| :--- | :--- | :--- | :--- |
| `value` | `String` | `String` | Exact validated IRI / relative IRI reference string (`toString()` returns `value`). |
| `scheme` | `String?` | `String` | `null` on `RelativeIriReference`; raw scheme without `:` on `Iri` (case preserved). |
| `authority` | `String?` | `String?` | `null` when `//` is absent (`urn:x`); `""` when present and empty (`file:///x`). |
| `userInfo` | `String?` | `String?` | `null` when `@` is absent in authority; `""` on `http://@example.org`. |
| `host` | `String?` | `String?` | `null` iff `authority == null`; `""` on `file:///x`; retains `[` and `]` brackets on `IP-literal` (`[::1]`). |
| `port` | `String?` | `String?` | `null` when port `:` is absent; `""` on `http://x:/`; preserves leading zeros (`080`) and arbitrary-length `*DIGIT` verbatim without default-port synthesis. |
| `portValue` | `int?` | `int?` | Non-negative integer in `0..65535` accumulated digit-by-digit when `port` is non-empty and `<= 65535` (identical across VM, JS, and Wasm); `null` when `port` is `null`, `""`, or `> 65535`. |
| `path` | `String` | `String` | Always non-null (`""` for `ipath-empty`); raw undecoded slice. |
| `query` | `String?` | `String?` | `null` when `?` is absent; `""` on `http://x?`. |
| `fragment` | `String?` | `String?` | `null` when `#` is absent; `""` on `http://example.org/ns#`. |

Additional contract rules:

*   **Slice-bound validation:** `parse`, `tryParse`, and `resolveString` validate `[start, end]` via `RangeError.checkValidRange(start, end, input.length)` before scanning (throwing `RangeError` on invalid slice indices, matching `dart:core` `Uri.parse` and `Uri.tryParse`).
*   **Component and form predicates:** `hasScheme`, `isRelative` (`!hasScheme`), `hasAuthority`, `hasUserInfo`, `hasPort`, `hasQuery`, and `hasFragment` test **delimiter presence** (`component != null`, returning `true` on empty components such as `file:///x`, `http://x?`, and `http://example.org/ns#`—unlike `dart:core` `Uri`, whose `has*` getters return `false` on empty strings). `isAbsoluteIri` evaluates `hasScheme && !hasFragment` (matching ABNF `absolute-IRI`); `.isAbsolute` is omitted to avoid ambiguity with `dart:core` `Uri.isAbsolute`, which implements RFC 3986 `absolute-URI` and returns `false` when a fragment is present.

### 4. Single-Pass ABNF Validation and Diagnostic Formatting

Validation scans `input` from `start` to `end` in a single left-to-right pass per [iri-grammar.abnf](../../specs/iri-grammar.abnf) using a 128-byte ASCII classification table (`Uint8List(128)`):

1.  **Zero-Allocation `tryParse` and Cross-Runtime Integer Safety:** `tryParse` returns `null` with zero exception or substring allocation on invalid input; only on success does `input.substring(start, end)` materialize a slice (or reuse `input` directly when `start == 0 && end == input.length`). Internal status encoding uses integer arithmetic rather than 32-bit bitwise shifts on string offsets so behavior stays identical across 64-bit VM/Wasm and `dart2js`.
2.  **UTF-16 Surrogate Assembly and Component-Scoped Unicode Rules:** Code units `< 0x80` consult the 128-byte ASCII table in $O(1)$. Code units `0x80..0x9F` fail immediately (C1 controls). BMP and supplementary code points (`0xA0..0x10FFFF`, assembled from valid UTF-16 surrogate pairs strictly inside `[start, end)`, rejecting lone high or low surrogates) enforce all `ucschar` and `iprivate` productions in [iri-grammar.abnf](../../specs/iri-grammar.abnf#L81-L89)—rejecting noncharacters (`0xFDD0..0xFDEF` and `(cp & 0xFFFE) == 0xFFFE` across all planes), `U+FFFD` (`0xFFF0..0xFFFF`), and the Plane 14 tag range (`0xE0000..0xE0FFF`), while permitting `iprivate` (`0xE000..0xF8FF`, `0xF0000..0xFFFFD`, `0x100000..0x10FFFD`) solely in `iquery`.
3.  **Linear-Time `iauthority`, `IP-literal`, and Path Disambiguation:**
    *   In `iauthority`, `_validateAuthority` locates the authority end delimiter (`/`, `?`, `#`, or `end`) and first `@` in $O(N)$ time with $O(1)$ space, then validates `iuserinfo` (when `@` is present, forbidding `[`, `]`, and subsequent `@` characters) and `ihost[:port]` so `http://a:b:c/`, `http://[::1]@x/`, and `http://u1@u2@x/` are rejected with exact error offsets.
    *   Inside `[...]` (`IP-literal`), only ASCII is permitted per [iri-grammar.abnf](../../specs/iri-grammar.abnf#L25-L58): `IPvFuture` accepts `'v'` or `'V'` + `1*HEXDIG "." 1*(unreserved / sub-delims / ":")`; `IPv6address` enforces `1*4HEXDIG` per `h16` group, exact 8 16-bit groups when uncompressed or at most 7 16-bit groups with `::` compression, strict `dec-octet` (`0..255`, no leading zeros) `IPv4address` in trailing `ls32`, and optional RFC 6874 `"%25"` + `1*(unreserved / pct-encoded)` `ZoneID`.
    *   Outside `[...]`, `ihost` accepts `ireg-name` directly (every valid `IPv4address` is a grammatical subset of `ireg-name`, so valid `ireg-name` hosts like `999.999.999.999` are accepted).
    *   In `irelative-ref` without `//`, `ipath-noscheme` rejects `:` prior to the first `/`, `?`, or `#`.
    *   `pct-encoded` validates `%` followed by two ASCII `HEXDIG` characters without UTF-8 decoding.
4.  **Redacted and Escaped `dart:core` `FormatException` Diagnostics:** On failure, `parse`, `fromUri`, and `resolveString` throw `FormatException(formattedMessage, null, failureOffset)`, where `offset` is the exact UTF-16 code-unit failure index in `input` and `source` is `null` (preserving `FormatException`'s `source[offset]` invariant and avoiding retention of multi-megabyte parser buffers). `formattedMessage` embeds a `<= 120`-code-unit excerpt clamped to `[start, end)` that masks any candidate `//...@` `userinfo` span as `//***@` and escapes ASCII/C1 controls, lone surrogates, noncharacters, and all **12** Unicode `Bidi_Control` code points (`U+061C`, `U+200E..U+200F`, `U+202A..U+202E`, `U+2066..U+2069`) as `\uXXXX` / `\u{XXXXXX}`.

### 5. Forward Resolution (`resolve`, `resolveString`)

`Iri` provides `Iri resolve(IriReference reference)` and `Iri resolveString(String input, [int start = 0, int? end])` (`resolveString` validates `input[start..end)` via `validator.dart` first and resolves slices directly without allocating an intermediate `RelativeIriReference`):

*   **RFC 3986 Section 5.2.2 Transform:**
    *   Across **all** branches, `T.fragment = R.fragment` (`Base.fragment` is never inherited, even when `R` is empty `""`).
    *   If `R.scheme` is defined: `T = (R.scheme, R.authority, remove_dot_segments(R.path), R.query, R.fragment)` (returns `reference` directly as `Iri` with zero string allocation when `reference` is already an `Iri` whose path contains no `.` or `..` segments).
    *   If `R.scheme` is undefined and `R.authority` is defined: `T = (Base.scheme, R.authority, remove_dot_segments(R.path), R.query, R.fragment)`.
    *   If `R.scheme` and `R.authority` are undefined and `R.path == ""`: `T.path = Base.path` **verbatim** (never running `remove_dot_segments` on `Base.path`), with `T.query = R.query ?? Base.query`.
    *   Otherwise: `T.path = remove_dot_segments( R.path.startsWith('/') ? R.path : merge(Base, R.path) )` and `T.query = R.query`.
*   **$O(N)$ `remove_dot_segments`:** Uses an integer segment-span stack inside [resolver.dart](../../packages/iri/lib/src/resolver.dart) rather than repeated prefix string replacement, preventing quadratic $O(N^2)$ behavior on deep `/../` inputs.
*   **RFC 3986 Section 3 / Section 3.3 `/.` Path-Recomposition Guard:** During Section 5.3 recomposition (matching WHATWG URL Standard §4.5 and Rust's `oxiri`), if `T.authority == null` and `T.path.startsWith('//')`, `"/."` is prepended before `T.path` (`urn:/foo` + `.//a:b:c` → `urn:/.//a:b:c`), preventing leading `//` path segments from being reinterpreted as an authority component and preserving `Iri` grammatical validity.

### 6. Conservative Inverse Relativization (`tryRelativize` — Jena `IRIx` Model)

`dart:core` `Uri` provides no `relativize` method, and `package:path`'s `p.url.relative` treats URLs without trailing slashes as directories rather than RFC 3986 segments while ignoring queries, fragments, and colon-bearing segments. Following Apache Jena's conservative `IRIx.relativize` model, `Iri.tryRelativize(Iri target)` returns `RelativeIriReference?`:

1.  **Guard Preconditions (return `null` when any check fails):**
    *   `base.hasQuery || base.hasFragment` (`base` must omit `?query` and `#fragment` components).
    *   `!base.hasAuthority && !base.path.startsWith('/')` (`base` is rootless, such as `urn:isbn:...`, and cannot relativize hierarchical paths).
    *   `base.scheme != target.scheme` or `base.authority != target.authority` (exact code-point match; never emits network-path `//host` references).
    *   `target.path` contains `.` or `..` dot segments (`/.`, `/..`, trailing `/.` or `/..`, or standalone `.`/`..`), because `base.resolve(...)` would strip them and violate `base.resolve(rel) == target`.
2.  **Same-Path Shortening (`target.path == base.path`):**
    *   If `!target.hasQuery`: returns `#${target.fragment}` when `target.hasFragment`, or `""` when `!target.hasFragment`.
    *   If `target.hasQuery`: returns `?${target.query}` (plus `#${target.fragment}` if present).
3.  **Same-or-Child Directory Shortening (no `../` parent climbing):**
    *   Compute `baseDir`: if `base.path` contains `/`, `baseDir = base.path.substring(0, lastSlash + 1)`; otherwise (`base.hasAuthority && base.path.isEmpty`, such as `http://example.org`), `baseDir = "/"`.
    *   Require `target.path.startsWith(baseDir)` (if not, `target` is in a parent/sibling subtree or has an empty path against a slash-bearing base—return `null`).
    *   Let `relPath = target.path.substring(baseDir.length)`.
    *   **Empty `relPath` guard:** If `relPath.isEmpty` (for example, `base` is `http://example.org/dir/index.html` and `target` is `http://example.org/dir/` or `http://example.org/dir/?page=2`, or `base` is `http://example.org` and `target` is `http://example.org/`), substitute `relPath = "."`.
    *   **Leading-slash or colon guard:** If `relPath.startsWith('/')` (e.g., `target` has `//` at the slice boundary) or the first segment of `relPath` (before any `/`) contains `:`, prepend `"./"` (`./foo:bar` or `.//sub`) so the output satisfies `ipath-noscheme` and cannot be parsed as a scheme or authority.
    *   Append `?${target.query}` and `#${target.fragment}` if present.
4.  **Round-Trip Invariant Verification:** Wrap the resulting string in `RelativeIriReference` and verify `assert(base.resolve(result) == target)` in debug mode (and across unit and property-based test suites), avoiding redundant `Iri` allocation in release builds.

### 7. Guarded `dart:core` `Uri` Interoperability

*   **`Iri.fromUri(Uri uri)` and `IriReference.fromUri(Uri uri)`:** Validate `uri.toString()` through the single-pass validator (`Iri.fromUri` throws `FormatException` when `uri` has no scheme or contains code points outside [iri-grammar.abnf](../../specs/iri-grammar.abnf), such as `U+FFFD`).
*   **`String toUriString({String Function(String regName)? hostEncoder})` and `Uri toUri({String Function(String regName)? hostEncoder})` (on `IriReference`):**
    *   Implements RFC 3987 Section 3.1 Step 2 without lookup tables: preserves ASCII characters and existing `%HH` triplets while encoding `ucschar` and `iprivate` code points in `userInfo`, `path`, `query`, and `fragment` as uppercase UTF-8 `%HH` sequences via `dart:convert` (`utf8`).
    *   For unbracketed `host` (`reg-name`) containing any code unit `>= 0x80`: if `hostEncoder == null`, throws `UnsupportedError` explaining that non-ASCII domain conversion requires supplying an IDNA `hostEncoder` (preventing `dart:core` `Uri.parse` from percent-encoding domain names); otherwise calls `hostEncoder(rawHost)` and verifies that the returned string matches ASCII `reg-name` (`*( unreserved / pct-encoded / sub-delims )`), throwing `FormatException` if invalid.
    *   In `toUri(...)`: throws `UnsupportedError` when the reference contains an RFC 6874 `%25` IPv6 zone identifier, an `IPvFuture` literal (`[v...]` / `[V...]`), or a non-empty `port` outside `0..65535` (`portValue == null`), because `dart:core` `Uri.parse` rejects or misparses those constructs (`toUriString()` still succeeds; note that strict RFC 3986-only consumers also reject `%25` zone IDs unless RFC 6874 is supported).
*   **RFC 3987 §3.2 URI-to-IRI Conversion (`Iri.tryParseUri`, `IriReference.tryParseUriReference`, `IriReference.tryDecodeUriPath`):**
    *   `tryParseUriReference(String uriString)` and `tryParseUri(String uriString)` validate that `uriString` is an all-ASCII RFC 3986 URI reference / schemed URI, preserve bracketed `IP-literal` hosts (including RFC 6874 `%25` `ZoneID`s) and ASCII `%00..%7F` triplets verbatim, and decode maximal valid shortest-form `%80..%FF` UTF-8 sequences only when permitted in the enclosing component (`isUcschar && !isBidiControl` in `iuserinfo`, `ihost`, `ipath`, and `ifragment`; `(isUcschar || isIprivate) && !isBidiControl` in `iquery`), leaving ill-formed UTF-8, `C1` controls, `Bidi_Control`, and disallowed code points percent-encoded.
    *   `tryDecodeUriPath(String asciiPath)` validates an isolated ASCII RFC 3986 path (`pchar` / `'/'` and `%HH` triplets) without scheme or authority parsing—so paths such as `urn:item:1`, `1a:b`, or `//x` are never misparsed—and decodes valid non-ASCII UTF-8 `ucschar` sequences (`!isBidiControl`).

## Alternatives Considered

### Alternative 1: Delegating to `dart:core` `Uri` and `package:path` (`p.url.relative`)

*   **Pros**: Zero custom parser or resolution logic to maintain; ships with the Dart SDK and standard tooling.
*   **Cons**: `dart:core` `Uri` lowercases schemes and hosts, strips default ports (`:80`), collapses dot segments on parse, percent-encodes non-ASCII characters into UTF-8 `%HH` bytes, and throws `FormatException` on RFC 6874 IPv6 zone identifiers (`%25`). `package:path`'s `p.url.relative` treats non-trailing-slash URLs as directories rather than RFC 3986 path segments and ignores queries, fragments, and colon-bearing relative segments.
*   **Reason for Rejection**: Violates RDF 1.1 and RDF 1.2 Simple String Comparison equality, alters Unicode identifiers, breaks round-trip relative resolution, and fails official W3C conformance test suites.

### Alternative 2: Retaining Legacy `package:iri` `0.2.x` or Publishing Under `package:rfc3987`

*   **Pros**: Keeping `0.2.x` preserves existing signatures; naming a new package `rfc3987` signals the primary IETF specification number.
*   **Cons**: `package:iri` `0.2.x` wraps `dart:core` `Uri`, depends on `unorm_dart` and `punycoder`, and mutates inputs via NFKC compatibility normalization. Naming a new package `rfc3987` misstates its spec boundary—the grammar includes RFC 6874 IPv6 zone IDs (`%25`) from RDF 1.2 Appendix G while deferring RFC 3987 IDNA, NFC, and Bidi tables—and clashes with domain-named workspace siblings (`xsd`, `rdf_dart`).
*   **Reason for Rejection**: The author owns `package:iri` and `0.2.x` has zero published `pub.dev` dependents, allowing a breaking `1.0.0` release whose package and type names parallel `dart:core` `Uri`.

### Alternative 3: Bundling a `package:punycoder` `Codec<Iri, Uri>` and Unicode NFC `.normalize()` in `1.0.0`

*   **Pros**: Offers single-package RFC 3987 Section 5.3 character normalization and automatic internationalized domain conversion.
*   **Cons**: Raw RFC 3492 Bootstring (`punycoder`) lacks IDNA2008 (`RFC 5890`–`5893`) label splitting (`。`, `．`, `｡`), NFC normalization, and label validation; RFC 3987 Section 3.1/3.2 URI-to-IRI conversions are asymmetric; and `dart:core` provides no Unicode NFC API, requiring ~50–120 KB of pure-Dart Unicode lookup tables (or introducing browser-vs-VM Unicode version skew).
*   **Reason for Rejection**: W3C RDF 1.1 and 1.2 concrete syntaxes are UTF-8 encoded and convert IRIs to Punycode only at HTTP I/O boundaries. Deferring NFC and IDNA tables to sibling workspace packages keeps `package:iri` zero-dependency and excludes ~50–120 KB of lookup tables from JS/Wasm bundles, while `hostEncoder` provides an explicit IDNA extension hook.

### Alternative 4: Starting Directly with `rdf_dart` Without a Standalone IRI Package

*   **Pros**: Reaches `Triple`, `Quad`, and `Dataset` classes one milestone sooner with one fewer workspace package.
*   **Cons**: Mixes ~1,500 lines of character-flag tables, UTF-16 surrogate validation, IPv6/RFC 6874 state machines, and RFC 3986 resolution logic into the RDF graph model; prevents testing IRI grammar and resolution conformance in isolation before writing N-Triples and Turtle parsers.
*   **Reason for Rejection**: W3C RDF 1.1 and 1.2 syntax test suites immediately exercise [iri-grammar.abnf](../../specs/iri-grammar.abnf) boundaries and non-normalizing relative resolution; isolating `package:iri` matches the package boundary between `oxiri` and `oxrdf` in the Rust Oxigraph ecosystem.

### Alternative 5: Dart `extension type` Over `String` or Unchecked `const` Constructors

*   **Pros**: `extension type const Iri._(String value)` eliminates wrapper heap allocation inside `rdf_dart`'s `IriTerm` and enables compile-time `const` vocabulary terms (`Rdf.type`).
*   **Cons**: Dart erases `extension type` to `String` at runtime, causing `('not an iri' as Object) is Iri` to return `true`, letting `dynamic` casts bypass validation, and causing `Iri` instances to collide with plain `String`s inside `Set<Object>` and `Map<Object, dynamic>`. Similarly, Dart `const` constructors cannot run validation loops, so any public `const` constructor on `final class Iri` allows invalid IRIs in memory.
*   **Reason for Rejection**: Runtime type safety and constructor-enforced grammar validation take priority; `static final` lazy vocabulary constants match `dart:core` `Uri` conventions, and `resolveString` avoids temporary wrapper allocation during parsing.

### Alternative 6: Disjoint `final class` Types, Cached Offsets on `Iri`, or Premature Public Wrapper Structs (`BaseIri`, `IriComponents`)

*   **Pros**: Disjoint classes avoid inheritance; caching component offsets inside `Iri` or exporting dedicated `BaseIri` / `IriComponents` span structs avoids re-scanning short delimiter offsets.
*   **Cons**: Disjoint classes contradict `IRI-reference = IRI / irelative-ref`, complicate `resolve`, and force wrapper re-allocation when narrowing schemed references. Adding a nullable cache field to `Iri` adds one field slot per instance even when components are never accessed and introduces mutable state on shared value objects, while exporting `BaseIri`, `IriComponents`, or `IriErrorKind` before downstream workspace packages exist duplicates resolution APIs and locks internal span/error layouts into `1.0.0` SemVer.
*   **Reason for Rejection**: `sealed class IriReference` (`Iri` and `RelativeIriReference`) provides zero-allocation `is Iri` promotion and symmetric `==` with a three-class public surface; span and offset helpers remain internal in `lib/src/` until downstream parser benchmarks or sibling packages justify promoting them in a minor `1.x` release.

### Alternative 7: Cutting Authority Sub-Components (`userInfo`, `host`, `port`) or Adding Section 4.1 Bidi Parse Flags in `1.0.0`

*   **Pros**: Omitting `userInfo`, `host`, and `port` trims ~40 lines of slicing logic; adding a `disallowBidiControls` parse parameter blocks RFC 3987 Section 4.1's 7 formatting characters during parsing.
*   **Cons**: Omitting `host` and `portValue` forces HTTP and IDNA callers to re-parse authority strings. Conversely, adding a named `disallowBidiControls` flag to `parse`/`tryParse`/`resolveString` conflicts with Dart's optional positional `[int start = 0, int? end]` parameter syntax (breaking `dart:core` `Uri.parse` parity), diverges from W3C RDF 1.2 Appendix G if enabled, and still misses the 5 Unicode 6.3+ `Bidi_Control` isolates (`U+061C`, `U+2066..U+2069`).
*   **Reason for Rejection**: Uncached authority getters cost zero memory on `Iri`, while deferring full Bidi security linting (RFC 3987 §4.1/§4.2 + Unicode 6.3+ isolates) to `iri_unicode` preserves `Uri.parse` parameter parity and W3C test conformance (with all 12 `Bidi_Control` characters escaped in `FormatException` messages).

### Alternative 8: Parent-Traversing (`../`) and Network-Path (`//authority`) or Multi-Flag Inverse Relativization

*   **Pros**: Shortens IRIs across sibling parent directories (`../../../other`) and cross-host network paths (`//other-host/path`), or exposes boolean flags for every traversal mode.
*   **Cons**: Emitting `//authority` or deep `../../../` chains degrades human readability in serialized Turtle and JSON-LD documents and expands the edge-case matrix, while multi-flag configuration adds speculative API surface before workspace serializers exist.
*   **Reason for Rejection**: Apache Jena's conservative `IRIx.relativize` model (same-or-child directory shortening on query- and fragment-free base IRIs, returning `RelativeIriReference?`) prioritizes predictable output and round-trip safety; optional flags can be added non-breakingly inside the monorepo later if a serializer requires parent traversal.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **V8 / `dart2js` `SlicedString` Parent-Buffer Retention:** Calling `input.substring(start, end)` on JavaScript V8 (`chrome` / `node`) can allocate a `SlicedString` referencing the underlying multi-megabyte RDF document string if the resulting `Iri` is stored in a long-lived graph `Set<Iri>`. *Mitigation:* Documented in `README.md` and `parse`/`resolveString` doc comments so downstream `rdf_dart` graph builders and IRI interning pools materialize detached string copies when retaining parsed IRIs beyond the input buffer's lifetime.
*   **Unnormalized Unicode (NFC vs. NFD) and IDN Homograph Node Aliasing:** Because `1.0.0` implements RDF Simple String Comparison without bundling Unicode NFC or UTS #36 / IDNA tables, canonically equivalent sequences (`U+00E9` vs. `e` + `U+0301`) and visually confusable domain labels represent distinct RDF graph nodes. *Mitigation:* Matches normative W3C RDF 1.1 and 1.2 Section 3.3 equality; optional NFC canonicalization and Bidi/confusable linting are isolated for `iri_unicode` and `iri_idna`, and `FormatException` messages escape all 12 Unicode `Bidi_Control` characters to prevent terminal/log spoofing.
*   **`dart:core` `Uri` Conversion Boundaries:** Valid IRIs containing non-ASCII domain names (without `hostEncoder`), RFC 6874 `%25` IPv6 zone IDs, `IPvFuture` literals, or non-empty ports `> 65535` cannot be represented in `dart:core` `Uri`. *Mitigation:* `toUri()` throws `UnsupportedError` deterministically across VM, JS, and Wasm rather than silently percent-encoding hostnames or rounding ports on JS, while `toUriString()` still produces the RFC 3987 §3.1 Step 2 string form.
*   **Authority Reinterpretation During Authority-Less Resolution:** Resolving `.//host:80` against an authority-less base (`urn:/foo`) produces a path beginning with `//` that naive RFC 3986 recomposition reinterprets as an authority component. *Mitigation:* `resolver.dart` enforces the RFC 3986 Section 3 / Section 3.3 `/.` path-recomposition guard (`urn:/.//host:80`) whenever `T.authority == null && T.path.startsWith('//')`.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Privacy:**
    *   **Authority-Injection Prevention:** Forward resolution enforces the RFC 3986 Section 3 / Section 3.3 `/.` path-recomposition guard (per WHATWG URL §4.5 / `oxiri`) when `T.authority == null && T.path.startsWith('//')` so untrusted relative references cannot inject an authority on authority-less base IRIs.
    *   **Denial-of-Service Resilience:** Validation, code-point comparison, and `remove_dot_segments` execute in $O(N)$ worst-case time and at most $O(N)$ auxiliary space ($O(1)$ auxiliary space for validation and comparison), preventing quadratic CPU or allocation stalls on adversarial `/../` chains.
    *   **Safe Diagnostics:** `FormatException` messages clamp excerpts to `[start, end)` (`<= 120` code units), mask candidate `//...@` `userinfo` spans as `//***@`, and escape all ASCII/C1 controls, lone surrogates, noncharacters, and all 12 Unicode `Bidi_Control` characters as `\uXXXX` / `\u{XXXXXX}`.
*   **Performance & Memory Footprint:**
    *   `Iri` and `RelativeIriReference` store a single `String` reference with zero extra instance fields.
    *   `tryParse` allocates zero heap objects (no exceptions, no substrings) on invalid input.
    *   Core `package:iri` ships zero Unicode Character Database or IDNA lookup tables beyond the 128-byte ASCII classification table.
*   **Rollout & Backward Compatibility:**
    *   Published inside the monorepo as `package:iri` `1.0.0` (major SemVer bump replacing experimental `0.2.x`, which has zero published `pub.dev` dependents), alongside `CHANGELOG.md` and `README.md` conformance documentation covering RFC 3986, RFC 3987, RFC 6874, and W3C RDF 1.2 Appendix G.

--------------------------------------------------------------------------------

## Additional Resources

*   [iri-grammar.abnf](../../specs/iri-grammar.abnf) — Consolidated IRI ABNF grammar from W3C RDF 1.2 Concepts Appendix G (local git-ignored copy in `./specs/`).
*   [rfc3987.txt](../../specs/rfc3987.txt) — IETF RFC 3987: Internationalized Resource Identifiers (IRIs) (local git-ignored copy in `./specs/`).
*   [RDF 1.2 Concepts and Abstract Data Model.html](../../specs/RDF%201.2%20Concepts%20and%20Abstract%20Data%20Model.html) — W3C RDF 1.2 Concepts Section 3.3 (IRIs) and Appendix G (local git-ignored copy in `./specs/`).
*   IETF RFC 3986 (URI Generic Syntax §3.3 & §5.2), WHATWG URL Standard §4.5 (URL serializing `/.` guard), and RFC 6874 / RFC 9844 (IPv6 Zone Identifiers).

--------------------------------------------------------------------------------

## Future Improvements

*   **Sibling Unicode, Normalization & Bidi Linting Package (`iri_unicode`):** Pure-Dart Unicode Normalization Form C (NFC), RFC 3987 Section 5.3.2 syntax/character normalization, and RFC 3987 §4.1/§4.2 + Unicode 6.3+ `Bidi_Control` linting exposed as extensions over `Iri` and `IriReference`.
*   **Sibling IDNA2008 Package (`iri_idna`):** `RFC 5890`–`5893` / UTS #46 domain label encoder plugging into `IriReference.toUri(hostEncoder: ...)`.
*   **Profile-Guided `BaseIri` Wrapper & Extended Relativization Modes:** Optional `BaseIri` pre-sliced offset wrapper if downstream `package:rdf_dart/turtle.dart` or future `rdf_jsonld` benchmarks demonstrate measurable gains on long `@base` IRIs, plus optional `../` parent-directory traversal on `tryRelativize` if downstream serializers require cross-directory shortening.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is divided into four sequential phases, each verified by an explicit CLI checkpoint before the next phase begins. All `./...` paths below are relative to the workspace root (`/home/mark/Code/egm_rdf`).

### Target Files to Create/Modify

#### Phase 1: Workspace Scaffolding & Package Skeleton
*Phase 1 Checkpoint: `dart pub get` and `dart analyze --fatal-infos` exit `0` across the workspace.*

##### 1. [`./pubspec.yaml`](../../pubspec.yaml) (Create)
*   **Type / Scope**: Dart Pub Workspace Root Manifest
*   **Rationale & Proposed Changes**: Establishes the monorepo root (`name: egm_rdf_workspace`, `publish_to: none`, `environment: { sdk: ^3.14.0 }`, `workspace: [packages/iri]` — subsequently extended with `packages/xsd`, `packages/rdf_dart`, `packages/sparql`, and `packages/oxigraph` — `dev_dependencies: { lints: ^6.1.0 }`) so all current and future RDF packages resolve dependencies in a single shared lockfile.

##### 2. [`./analysis_options.yaml`](../../analysis_options.yaml) (Create)
*   **Type / Scope**: Shared Static Analysis & Linter Configuration
*   **Rationale & Proposed Changes**: Enforces workspace-wide static safety (`include: package:lints/recommended.yaml`; `language` flags `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true`; `errors: { implementation_imports: error }`; plus `public_member_api_docs` and `prefer_final_locals`) so importing `package:iri/src/...` from sibling packages fails static analysis.

##### 3. [`./.gitignore`](../../.gitignore) (Verify / Existing)
*   **Type / Scope**: Git Ignore Configuration
*   **Rationale & Proposed Changes**: Created during git initialization; excludes `.dart_tool/`, `pubspec.lock`, `coverage/`, `build/`, `doc/api/`, local `/.dev/` scratch artifacts, local `/specs/` reference specifications, and IDE/OS metadata from version control.

##### 4. [`./README.md`](../../README.md) (Create)
*   **Type / Scope**: Workspace Root Documentation
*   **Rationale & Proposed Changes**: Documents the Linked Data / RDF 1.1 & 1.2 workspace layout, links to member package documentation ([README.md](../../packages/iri/README.md), later joined by [README.md](../../packages/xsd/README.md), [README.md](../../packages/rdf_dart/README.md), [README.md](../../packages/sparql/README.md), and [README.md](../../packages/oxigraph/README.md)), and lists workspace-wide analysis and per-package multi-runtime test commands (`dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm`).

##### 5. `./specs/` (Verify / Existing Local Reference Directory)
*   **Type / Scope**: Local Git-Ignored Normative Reference Specifications
*   **Rationale & Proposed Changes**: Holds `./specs/iri-grammar.abnf`, `./specs/rfc3987.txt`, and `./specs/RDF 1.2 Concepts and Abstract Data Model.html` locally outside version control for validation/test verification during development.

##### 6. [`./packages/iri/pubspec.yaml`](../../packages/iri/pubspec.yaml) (Create)
*   **Type / Scope**: Package Manifest (`package:iri`)
*   **Rationale & Proposed Changes**: Configures `name: iri`, `version: 1.0.0`, `description: "RFC 3987 Internationalized Resource Identifier (IRI) validation, code-point comparison, and relative resolution for W3C RDF 1.1 and 1.2."`, `topics: [iri, uri, rdf, rfc3987, linked-data]`, `repository: https://github.com/dropbear-software/iri`, `issue_tracker: https://github.com/dropbear-software/iri/issues`, `resolution: workspace`, `environment: { sdk: ^3.14.0 }`, zero runtime `dependencies`, and `dev_dependencies: { lints: ^6.1.0, test: ^1.32.0 }`.

##### 7. [`./packages/iri/analysis_options.yaml`](../../packages/iri/analysis_options.yaml) (Create)
*   **Type / Scope**: Package Analyzer Configuration
*   **Rationale & Proposed Changes**: Contains `include: ../../analysis_options.yaml` so running `dart analyze` inside `./packages/iri` enforces identical rules to the workspace root.

##### 8. [`./packages/iri/LICENSE`](../../packages/iri/LICENSE) (Create)
*   **Type / Scope**: Package License
*   **Rationale & Proposed Changes**: Adds the standard MIT License text with `Copyright (c) 2025-2026 Dropbear Software`, matching the `dropbear-software/iri` repository license.

##### 9. [`./packages/iri/lib/iri.dart`](../../packages/iri/lib/iri.dart) (Create)
*   **Type / Scope**: Public Library Barrel (Initial Skeleton)
*   **Rationale & Proposed Changes**: Creates a documented `library;` entry point with zero `src/` exports initially so `dart analyze --fatal-infos` exits `0` at the Phase 1 checkpoint before Phase 2 modules are added.

#### Phase 2: ASCII Flag Table, Diagnostics, Single-Pass Validator & Core Sealed Hierarchy
*Phase 2 Checkpoint: `dart analyze --fatal-infos` and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` exit `0` across all Phase 2 modules and unit tests.*

##### 10. [`./packages/iri/lib/src/ascii_table.dart`](../../packages/iri/lib/src/ascii_table.dart) (Create)
*   **Type / Scope**: Dart Library Module (Character Classification)
*   **Rationale & Proposed Changes**: Defines the `Uint8List(128)` ASCII bitflag table using 8-bit constants (identical across 64-bit VM/Wasm and 32-bit JS bitwise operations) plus stateless scalar predicates for the 17 `ucschar` intervals, 3 `iprivate` intervals, noncharacter code points, and all 12 Unicode `Bidi_Control` code points (`U+061C`, `U+200E..U+200F`, `U+202A..U+202E`, `U+2066..U+2069`).

##### 11. [`./packages/iri/lib/src/diagnostics.dart`](../../packages/iri/lib/src/diagnostics.dart) (Create)
*   **Type / Scope**: Dart Library Module (`FormatException` Formatting)
*   **Rationale & Proposed Changes**: Implements internal `FormatException` construction (`FormatException(formattedMessage, null, failureOffset)`) with `<= 120`-code-unit excerpts clamped to `[start, end)`, masking candidate `//...@` `userinfo` spans as `//***@` and escaping ASCII/C1 controls, lone surrogates, noncharacters, and all 12 Unicode `Bidi_Control` code points as `\uXXXX` / `\u{XXXXXX}`.

##### 12. [`./packages/iri/lib/src/validator.dart`](../../packages/iri/lib/src/validator.dart) (Create)
*   **Type / Scope**: Dart Library Module (ABNF Scanner)
*   **Rationale & Proposed Changes**: Implements zero-allocation linear-time validation over `(String input, int start, int end, {required bool requireScheme})` per `./specs/iri-grammar.abnf`. Uses arithmetic status encoding (`failureOffset * 16 + errorCode` for failures, negative sentinels `-1`/`-2` for valid schemed vs. scheme-less inputs, avoiding 32-bit JS bitwise shift truncation) so `tryParse` allocates nothing on failure while `parse` delegates failure codes and offsets to `diagnostics.dart`. Enforces surrogate-pair assembly within `[start, end)`, Plane 14 `%xE0000..E0FFF` and `U+FFFD` exclusions, `iquery`-only `iprivate`, `O(N)` `O(1)`-space `iauthority` delimiter/`@` splitting (`_validateUserInfo` + `_validateHostAndPort`), `IP-literal` (`1*4HEXDIG` `h16` width, exact 8 uncompressed / `<= 7` `::`-compressed `IPv6address` groups, `%25` `ZoneID`, `v`/`V` `IPvFuture`), `ihost` `ireg-name` superset vs. strict bracketed `ls32` `IPv4address`, `ipath-noscheme` colon rejection, and `%HH` hex validation.

##### 13. [`./packages/iri/lib/src/components.dart`](../../packages/iri/lib/src/components.dart) (Create)
*   **Type / Scope**: Dart Library Module (On-Demand Slicing & Internal Spans)
*   **Rationale & Proposed Changes**: Implements internal component-span and host-kind helpers (`isIpLiteralHost`, `isIpFutureHost`, `hasIpZoneId`) over `String` plus uncached on-demand component slicing (`scheme`, `authority`, `userInfo`, `host`, `port`, manual digit-accumulated `0..65535` `portValue`, `path`, `query`, `fragment`) distinguishing `null` (absent delimiter) from `""` (empty component).

##### 14. [`./packages/iri/lib/src/iri_reference.dart`](../../packages/iri/lib/src/iri_reference.dart) (Create)
*   **Type / Scope**: Dart Library Module (Core Sealed Hierarchy — Phase 2 Surface)
*   **Rationale & Proposed Changes**: Declares `sealed class IriReference implements Comparable<IriReference>`, `final class Iri extends IriReference`, and `final class RelativeIriReference extends IriReference` backed by `final String value` with no `const` constructor. Implements `RangeError.checkValidRange`-guarded `parse`/`tryParse`, `fromUri`, exact `==`/`hashCode`/`toString`, surrogate-biased Unicode code-point `compareTo`, uncached component getters, and delimiter-presence predicates (`hasScheme`, `isRelative`, `hasAuthority`, `hasUserInfo`, `hasPort`, `hasQuery`, `hasFragment`, `isAbsoluteIri`).

##### 15. [`./packages/iri/lib/iri.dart`](../../packages/iri/lib/iri.dart) (Modify)
*   **Type / Scope**: Public Library Barrel
*   **Rationale & Proposed Changes**: Exports `IriReference`, `Iri`, and `RelativeIriReference` from `src/iri_reference.dart` while keeping all `lib/src/` modules private.

##### 16. [`./packages/iri/test/grammar_validation_test.dart`](../../packages/iri/test/grammar_validation_test.dart) (Create)
*   **Type / Scope**: Unit Test Suite (ABNF Grammar & Diagnostics)
*   **Rationale & Proposed Changes**: Verifies boundary values (`cp - 1`, `cp`, `cp + 1`) across all 17 `ucschar` and 3 `iprivate` ranges, lone high/low surrogates at `[start, end)` boundaries, C1 controls (`0x80..0x9F`), `U+FFFD`, Plane 14 `%xE0000..E0FFF`, `IPv6addrz` (`%25`), `IPvFuture` (`v`/`V`), `h16` digit width (`[00001::1]`) and `::` group counts (`[1:2:3:4:5:6:7:8::]`), multi-`@` and bracketed-`userinfo` rejection in `iauthority`, `999.999.999.999` in `ihost` vs. `[::999.0.0.1]`, `:foo` in `ipath-noscheme`, non-UTF-8 `%FC` triplets, `[start, end]` `RangeError` checks, and `FormatException` `offset`, `//***@` credential masking, and 12-character `Bidi_Control` escaping.

##### 17. [`./packages/iri/test/equality_and_components_test.dart`](../../packages/iri/test/equality_and_components_test.dart) (Create)
*   **Type / Scope**: Unit Test Suite (Hierarchy, Equality, Sorting & Components)
*   **Rationale & Proposed Changes**: Verifies subtype-dispatching `IriReference.parse` (`is Iri` vs. `is RelativeIriReference`), `fromUri` (`U+FFFD` and scheme-less rejection on `Iri.fromUri`), symmetric `==`/`hashCode` preserving case/ports/percent-encoding, surrogate-biased code-point `compareTo` (`U+E000..U+FFEF` sorting before `U+10000..U+10FFFD`), `null` vs. `""` component slicing, `has*` delimiter-presence predicates (`file:///x`, `http://x?`, `http://example.org/ns#`), and cross-runtime `portValue` bounds (`0`, `65535`, `65536` → `null`, and `>64-bit` `*DIGIT` strings → `null` across `vm`, `dart2js`, and `dart2wasm`).

#### Phase 3: Forward Resolution, Conservative Relativization & Guarded `Uri` Interop
*Phase 3 Checkpoint: `dart analyze --fatal-infos` and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` exit `0` across all Phase 2 and Phase 3 suites.*

##### 18. [`./packages/iri/lib/src/resolver.dart`](../../packages/iri/lib/src/resolver.dart) (Create)
*   **Type / Scope**: Dart Library Module (RFC 3986 §5.2 Resolution)
*   **Rationale & Proposed Changes**: Implements RFC 3986 Section 5.2.2 `resolve`, slice-validating `resolveString` (delegating grammar validation to `validator.dart`), and $O(N)$ segment-offset-stack `removeDotSegments` over `String` slices. Preserves `Base.path` verbatim when `R.path` is empty, sets `T.fragment = R.fragment` across all branches, strips dot segments when `R.scheme` is present, and prepends `/.` per RFC 3986 Section 3 / Section 3.3 (WHATWG URL §4.5 / `oxiri`) when `T.authority == null && T.path.startsWith('//')`.

##### 19. [`./packages/iri/lib/src/relativizer.dart`](../../packages/iri/lib/src/relativizer.dart) (Create)
*   **Type / Scope**: Dart Library Module (Conservative Inverse Relativization)
*   **Rationale & Proposed Changes**: Implements Jena `IRIx`-style conservative relativization over `String` slices: rejects bases with queries/fragments or rootless paths, requires matching scheme/authority, rejects targets containing `.` or `..` dot segments, sets `baseDir = "/"` for empty-path authority bases (`http://example.org`), substitutes `relPath = "."` unconditionally when `relPath.isEmpty` in Step 3, applies `./` leading-slash/colon guards, and verifies round-trip identity via debug `assert`.

##### 20. [`./packages/iri/lib/src/uri_interop.dart`](../../packages/iri/lib/src/uri_interop.dart) (Create)
*   **Type / Scope**: Dart Library Module (`dart:core` `Uri` & RFC 3987 §3.1/§3.2 Bridge)
*   **Rationale & Proposed Changes**: Implements `toUriString({String Function(String regName)? hostEncoder})` and `toUri({String Function(String regName)? hostEncoder})` via RFC 3987 Section 3.1 Step 2 uppercase UTF-8 `%HH` encoding, validating `hostEncoder` output against ASCII `reg-name` (throwing `FormatException` if invalid), throwing `UnsupportedError` on non-ASCII `reg-name` hosts without `hostEncoder`, and throwing `UnsupportedError` in `toUri()` on RFC 6874 `%25` zone IDs, `IPvFuture` hosts, and non-empty ports outside `0..65535` (subsequently extended with RFC 3987 §3.2 `convertUriReferenceToIriString` and `decodeAsciiUriPathToIriPath` per [sparql_gsp.md](./sparql_gsp.md)).

##### 21. [`./packages/iri/lib/src/iri_reference.dart`](../../packages/iri/lib/src/iri_reference.dart) (Modify)
*   **Type / Scope**: Dart Library Module (Wire Resolution, Relativization & `Uri` Interop)
*   **Rationale & Proposed Changes**: Adds `Iri.resolve(IriReference)`, `Iri.resolveString(String, [int start = 0, int? end])`, `Iri.tryRelativize(Iri)`, `IriReference.toUriString({hostEncoder})`, and `IriReference.toUri({hostEncoder})` (plus RFC 3987 §3.2 `IriReference.tryParseUriReference`, `IriReference.tryDecodeUriPath`, and `Iri.tryParseUri` per [sparql_gsp.md](./sparql_gsp.md)) delegating to `resolver.dart`, `relativizer.dart`, and `uri_interop.dart`.

##### 22. [`./packages/iri/test/resolution_test.dart`](../../packages/iri/test/resolution_test.dart) (Create)
*   **Type / Scope**: Unit & Regression Test Suite (RFC 3986/3987 Resolution)
*   **Rationale & Proposed Changes**: Covers all RFC 3986 Section 5.4.1 (Normal) and Section 5.4.2 (Abnormal) test vectors, Unicode IRI resolution equivalents, fragment-bearing base stripping (`@base <http://example.org/doc#frag>` + `""`), W3C Turtle IRI-resolution edge cases (`https://example/path/../data`), the RFC 3986 §3.3 `/.` path-recomposition guard (`urn:/foo` + `.//a:b:c` → `urn:/.//a:b:c`), `resolve` vs. `resolveString` slice parity, and a 50,000-segment `/../` path-resolution latency regression test (`< 100 ms`).

##### 23. [`./packages/iri/test/relativize_and_uri_interop_test.dart`](../../packages/iri/test/relativize_and_uri_interop_test.dart) (Create)
*   **Type / Scope**: Unit Test Suite (`tryRelativize` & `Uri` Interop)
*   **Rationale & Proposed Changes**: Covers `tryRelativize` across identical IRIs (`""`), fragments (`#f`), queries (`?q`), child subpaths, empty-path authority bases (`http://example.org` → `http://example.org/foo` = `"foo"` and `http://example.org/` = `"."`), file-base parent directory queries (`http://example.org/dir/index.html` → `http://example.org/dir/?q=1` = `".?q=1"`), colon-bearing segments (`"./foo:bar"`), double-slash boundaries (`".//sub"`), `null` returns on sibling subtrees, bases with queries/fragments or rootless paths, and dot-segment targets, round-trip `base.resolve(rel) == target` checks, `toUriString` / `toUri` (including relative references, `hostEncoder` callbacks, `FormatException` on invalid `hostEncoder` output, and `UnsupportedError` on unencoded non-ASCII hosts, `%25` zone IDs, `IPvFuture` literals, and ports `> 65535`), and RFC 3987 §3.2 `tryParseUri` / `tryParseUriReference` / `tryDecodeUriPath` vectors per [sparql_gsp.md](./sparql_gsp.md).

#### Phase 4: Package Documentation, Examples & Release Readiness
*Phase 4 Checkpoint: `dart doc --dry-run`, `dart format --output=none --set-exit-if-changed .`, `dart analyze --fatal-infos`, and `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` all exit `0`.*

##### 24. [`./packages/iri/dartdoc_options.yaml`](../../packages/iri/dartdoc_options.yaml) (Create)
*   **Type / Scope**: API Documentation Analyzer Configuration
*   **Rationale & Proposed Changes**: Configures `dartdoc` to promote `unresolved-doc-reference` and broken link warnings to errors so `dart doc --dry-run` fails on documentation defects without writing untracked HTML files.

##### 25. [`./packages/iri/README.md`](../../packages/iri/README.md) (Create)
*   **Type / Scope**: Package Documentation
*   **Rationale & Proposed Changes**: Documents `package:iri` `1.0.0` usage, a Standards Conformance Matrix (RFC 3986, RFC 3987, RFC 6874, W3C RDF 1.2 Appendix G, and deferred NFC/IDNA/Bidi scope), a terminology guide (`Iri` vs. `isAbsoluteIri` vs. `dart:core` `Uri` and `has*` delimiter-presence semantics), and V8 `SlicedString` parser memory guidance.

##### 26. [`./packages/iri/CHANGELOG.md`](../../packages/iri/CHANGELOG.md) (Create)
*   **Type / Scope**: Release Changelog
*   **Rationale & Proposed Changes**: Documents the `1.0.0` public API (`IriReference`, `Iri`, `RelativeIriReference`) and notes that `1.0.0` is a ground-up replacement of experimental `0.2.x`.

##### 27. [`./packages/iri/example/iri_example.dart`](../../packages/iri/example/iri_example.dart) (Create)
*   **Type / Scope**: Executable Package Example
*   **Rationale & Proposed Changes**: Provides a self-contained runnable example demonstrating `Iri.parse`, RDF code-point equality, `Iri.resolveString`, `tryRelativize`, and `toUri` with a custom `hostEncoder`.

### Verification Plan

*   **Workspace Resolution & Build**: `dart pub get` at `/home/mark/Code/egm_rdf` resolves the workspace with zero external runtime dependencies in [pubspec.yaml](../../packages/iri/pubspec.yaml).
*   **Static Analysis & Formatting**: `dart analyze --fatal-infos` and `dart format --output=none --set-exit-if-changed .` pass with zero warnings or formatting diffs.
*   **Multi-Runtime Unit Tests**: `dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm` inside `./packages/iri` passes 100% of grammar, equality, code-point sorting, RFC 3986/3987 resolution, Jena-style relativization, and `Uri` interop test suites across all three compilation targets.
*   **Test Coverage Requirement**: `dart test --branch-coverage --coverage-path=coverage/lcov.info` inside `./packages/iri` achieves `>= 95%` line (`LH / LF >= 0.95`) and branch (`BRH / BRF >= 0.95`) coverage across all `SF:lib/src/...` records in `coverage/lcov.info`.
*   **Path-Resolution Latency Regression**: The 50,000-segment `/../` regression test completes in `< 100 ms` across `vm`, `dart2js`, and `dart2wasm`.
*   **API Documentation Check**: `dart doc --dry-run` inside `./packages/iri` (with [dartdoc_options.yaml](../../packages/iri/dartdoc_options.yaml) promoting warnings to errors) exits `0` with zero broken references or warnings.

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
