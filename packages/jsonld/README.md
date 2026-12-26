# package:jsonld

Pure-Dart W3C [JSON-LD 1.1](https://www.w3.org/TR/json-ld11/), [JSON-LD 1.1 Processing Algorithms and API](https://www.w3.org/TR/json-ld11-api/), and [JSON-LD 1.1 Framing](https://www.w3.org/TR/json-ld11-framing/) processor (Context Processing, Expansion, Compaction, Flattening, Framing, `toRdf`, `fromRdf`, `compactFromRdf`, `frameFromRdf`, `JsonLdValueEncoder`, and opt-in `package:jsonld/http_loader.dart`) and W3C RDF 1.1 `Dataset` codec (`package:rdf_dart`) across the Native Dart VM (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).

## Features

* **W3C JSON-LD 1.1 Conformance (`1,250` Offline Multi-Runtime Tests):** Passes all `371` Expansion, `234` Compaction, `55` Flattening (`54` uncompacted + `#t0044` compacted), `73` Framing, `449` `toRdf` (including `@type: @json` `#tjs01`–`#tjs23` backed by `package:rfc8785`), `53` `fromRdf`, and `15` non-HTML-extraction `remote-doc` W3C JSON-LD 1.1 conformance tests identically across VM, `dart2js`, and `dart2wasm`.
* **Zero-`Future` Synchronous Hot Path & Asynchronous Document Dereferencing:** Composable `O(1)`-native-call-stack heap steppers and `FramingEngine` drive synchronous `expand`, `compact`, `compactFromRdf`, `flatten`, `flattenCompacted`, `frame`, `frameFromRdf`, `toRdf`, `fromRdf`, `JsonLdValueEncoder`, and `JsonLdCodec` (`0` `Future` allocations) alongside `expandAsync`, `compactAsync`, `compactFromRdfAsync`, `flattenAsync`, `flattenCompactedAsync`, `frameAsync`, `frameFromRdfAsync`, and `toRdfAsync` over pluggable `AsyncDocumentLoader` callbacks.
* **Offline-by-Default Core Barrel + Opt-In `package:jsonld/http_loader.dart`:** `package:jsonld/jsonld.dart` performs zero implicit network I/O (`offlineSyncDocumentLoader` and `offlineAsyncDocumentLoader`) and carries zero `package:http` imports. `InMemoryDocumentLoader` provides exact-key `lookup`, `withSyncFallback`, and `withAsyncFallback` composition with `HttpDocumentLoader` (`package:jsonld/http_loader.dart`, advertising `LoadDocumentOptions.frameOptions` / `JsonLdProfiles.frame` on remote frame loads).
* **Strict Cross-Runtime RFC 8259, ECMA-262 & IEEE-754 Fidelity:** Encounter-order RFC 8259 JSON parser and `O(1)`-stack `JsonLdValueEncoder` (`const jsonLdValueEncoder`) reject duplicate decoded object keys, leading UTF-8/`U+FEFF` BOMs, reference cycles, `TypedData`/`ByteBuffer`, and unpaired UTF-16 surrogates, and format finite numbers via ECMA-262 rules across VM, `dart2js`, and `dart2wasm`.
* **W3C Context Limits, Resource Quotas & Secret-Redacted Diagnostics:** Enforces normative W3C `maxRemoteContexts` (`"context overflow"`) alongside configurable `JsonLdQuotas` (`maxRemoteContextLoads`, term-weighted `maxContextEvaluations`, `maxNestingDepth`, `maxInputBytes`, `maxExpandedNodes`, `maxExpandedIriLength`, `maxQuads`)—including `O((|V| + |E|) * |F|)` cycle-taint-safe memoized `Frame Matching` and `baselineGraphUnits + maxExpandedNodes` match-probe and output-amplification ceilings—and scrubs scalar values, literal strings, `//userinfo@` credentials, `?query`, `#fragment`, and `Bidi_Control` code points across `sealed class JsonLdException` and `JsonLdWarning`.
* **Six-Profile Web Dead-Code Elimination:** Acyclic internal modules let `dart compile js` and `dart2wasm` eliminate unused subsystems across context-free encode-only, decode-only, expansion-free `compactFromRdf*`-only, offline `compact*`/`flatten*`, pure JSON-LD `frame*`, and `frameFromRdf*` build profiles.

## Scope Boundaries

* **JSON-LD 1.1 Only:** `@version` accepts strictly numeric `1.1`; legacy `json-ld-1.0` processing mode is excluded.
* **Standard W3C RDF 1.1 Only:** `toRdf` follows `produceGeneralizedRdf: false` (omitting blank-node predicates). `fromRdf`, `compactFromRdf`, `compactFromRdfAsync`, `frameFromRdf`, `frameFromRdfAsync`, and `JsonLdEncoder` accept strictly RDF 1.1 datasets (`RdfVersionProfile.rdf11`) and fail fast with `JsonLdProfileException` on RDF 1.2 `TripleTerm`s or native `rdf:dirLangString` (`@lang--dir`) literals.
* **No HTML `<script>` Extraction:** HTML5 DOM parsing is excluded (`HttpDocumentLoader` discovers JSON-LD representations from HTML endpoints via RFC 8288 `Link: <...>; rel="alternate"; type="application/ld+json"` headers).

## Installation

```yaml
dependencies:
  jsonld: ^0.3.0
  rdf_dart: ^0.5.0
```

## Quickstart (`JsonLdCodec`, Compaction, Flattening, Framing & `JsonLdValueEncoder`)

```dart
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/canonicalization.dart';

void main() {
  final loader = InMemoryDocumentLoader.fromJsonMap({
    'https://example.org/ctx.jsonld':
        '{"@context":{"@version":1.1,"name":"https://schema.org/name"}}',
  });

  final codec = JsonLdCodec(
    decoder: JsonLdDecoder(documentLoader: loader.call),
  );

  final dataset = codec.decode(
    '{"@context":"https://example.org/ctx.jsonld","@id":"https://example.org/alice","name":"Alice"}',
  );
  print(rdfc10.convert(dataset));

  // `JsonLdEncoder` (`codec.encode` / `jsonld.encode`) emits context-free
  // Expanded JSON-LD:
  print(jsonld.encode(dataset));

  // `frameFromRdf` shapes an RDF 1.1 Dataset directly against a JSON-LD 1.1
  // Frame (`omitGraph: false` guarantees a uniform `@graph` list across 0, 1,
  // and N matches), and `JsonLdValueEncoder` serializes any JSON-LD tree:
  const queryFrame = JsonLdInput.json(
    '{"@context":{"@version":1.1,"name":"https://schema.org/name"},"name":{}}',
  );
  final framed = frameFromRdf(
    dataset,
    queryFrame,
    options: const JsonLdFrameFromRdfOptions(omitGraph: false, ordered: true),
  );
  print(const JsonLdValueEncoder(indent: '  ').convert(framed));
}
```

### Processor Operations & `JsonLdValueEncoder`

| Operation | Synchronous (`0` `Future`s) | Asynchronous (`AsyncDocumentLoader`) | Return Type |
| :--- | :--- | :--- | :--- |
| Expansion | `expand(input, ...)` | `expandAsync(input, ...)` | `List<Map<String, Object?>>` |
| Compaction | `compact(input, context, ...)` | `compactAsync(input, context, ...)` | `Map<String, Object?>` |
| Dataset -> Compacted | `compactFromRdf(dataset, context, ...)` | `compactFromRdfAsync(dataset, context, ...)` | `Map<String, Object?>` |
| Flattening (Expanded) | `flatten(input, ...)` | `flattenAsync(input, ...)` | `List<Map<String, Object?>>` |
| Flattening + Compaction | `flattenCompacted(input, context, ...)` | `flattenCompactedAsync(input, context, ...)` | `Map<String, Object?>` |
| Framing | `frame(input, frame, ...)` | `frameAsync(input, frame, ...)` | `Map<String, Object?>` |
| Dataset -> Framed | `frameFromRdf(dataset, frame, ...)` | `frameFromRdfAsync(dataset, frame, ...)` | `Map<String, Object?>` |
| JSON-LD -> RDF 1.1 | `toRdf(input, ...)` | `toRdfAsync(input, ...)` | `Dataset` |
| RDF 1.1 -> Expanded | `fromRdf(dataset, ...)` | — | `List<Map<String, Object?>>` |

* **`omitGraph: false` Uniform Query Guidance for `frame*` & `frameFromRdf*`:** Under W3C JSON-LD 1.1's default `omitGraph: true` (with default `compactArrays: true`), `0` matches return `{'@context': ...}` (or `{}`), `1` match places the matched node's properties directly onto the root map, and `>= 2` matches wrap nodes inside `result[graphKey] = [...]`. Callers treating framing as a multi-row graph query should pass `omitGraph: false` so `result[graphKey]` is always a `List<Object?>` and `0` matches (`[]`) remain distinguishable from `1` single-reference blank-node match pruned to `[{}]`.
* **`const JsonLdValueEncoder({this.indent})` / `const jsonLdValueEncoder`:** Serializes any valid JSON-LD AST (`expand`, `fromRdf`, `compact`, `compactFromRdf`, `flatten`, `flattenCompacted`, `frame`, `frameFromRdf`) in `O(1)` native call-stack space (`convert`, atomic pre-flight-validated `encodeTo`, and `32 KiB` surrogate-safe `startChunkedConversion`). `indent` accepts `null` or RFC 8259 whitespace (`0x20`, `0x09`, `0x0A`, `0x0D`). `JsonLdValueEncoder` is total over every valid processor output (including non-`@json` strings containing Unicode noncharacters); callers requiring strict whole-tree RFC 7493 I-JSON serialization should use `jcsIJson` from `package:rfc8785`.
* **Relative IRI Omission vs. `onWarning` in `toRdf`:** Per W3C JSON-LD 1.1 `toRdf`, statements containing unresolved relative IRIs (when neither `baseIri` nor inline `@base` is set), ill-formed IRIs, or malformed language tags are omitted rather than throwing `FormatException`. Pass `baseIri` when decoding relative documents, or supply `onWarning` (including throwing from `onWarning` for fail-fast strict mode).

## Domain-Explicit Inputs (`JsonLdInput` & `JsonLdContextInput`)

Processor functions take `JsonLdInput` and `JsonLdContextInput` (a disjoint type without `.remote`) so raw JSON text is never confused with an in-memory JSON string scalar:

* **Document & frame inputs (`JsonLdInput`):** `.json(String, [start, end])`, `.utf8(List<int>, [start, end])`, `.parsed(Object?)`, `.iri(Iri)`, `.remote(RemoteDocument)`
* **Context inputs (`JsonLdContextInput`):** `.json(String, [start, end])`, `.utf8(List<int>, [start, end])`, `.parsed(Object?)`, `.iri(Iri)`

> **Do not pipe `dart:convert` `jsonDecode` into `JsonLdInput.parsed`:** Browser `JSON.parse` on `dart2js` silently drops duplicate keys, `utf8.decode` strips leading UTF-8 BOMs, and VM/`dart2wasm` decode integers outside `±(2^53 - 1)` into 64-bit `int` values that diverge from `dart2js` floats. Always pass wire JSON strings or UTF-8 buffers directly to `.json` or `.utf8`.

## Opt-In HTTP Document Loader (`package:jsonld/http_loader.dart`)

Import `package:jsonld/http_loader.dart` when dereferencing live HTTP/HTTPS JSON-LD documents, remote frames, or remote `@context` URLs under W3C JSON-LD 1.1 §9.4.1 and RFC 8288 `Link` rules (`rel="http://www.w3.org/ns/json-ld#context"`, `multiple context link headers`, and non-JSON `rel="alternate"` with `type="application/ld+json"`):

```dart
import 'package:jsonld/http_loader.dart';
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart' show Iri;

Future<void> run() async {
  // Exact-key pinned catalog (`#fragment`-suffixed URLs miss fragmentless keys
  // unless registered explicitly or normalized by a caller wrapper):
  final pinned = InMemoryDocumentLoader.fromJsonMap({
    'https://www.w3.org/ns/credentials/v2': '{"@context":{"@version":1.1}}',
  });
  final httpLoader = HttpDocumentLoader(
    allowUrl: (url) => url.host == 'example.org',
  );
  try {
    final compacted = await compactAsync(
      JsonLdInput.iri(Iri.parse('https://example.org/credential.jsonld')),
      const JsonLdContextInput.json('{"@context":{"@version":1.1}}'),
      documentLoader: pinned.withAsyncFallback(httpLoader.call),
    );
    print(jsonLdValueEncoder.convert(compacted));
  } finally {
    httpLoader.close();
  }
}
```

### `HttpDocumentLoader` Security, Quotas & Browser CORS Notes

* **Defaults & Per-Response vs. Per-Call Byte Caps:** Defaults to `timeout: Duration(seconds: 15)` (monotonic across all redirect/`alternate` hops + body streaming), `maxRedirects: 8` (shared across `301`/`302`/`303`/`307`/`308` and `rel="alternate"` hops with fragment-stripped cycle detection), `maxResponseBytes: 16 MiB` (per HTTP response, enforced against clamped `Content-Length` and mid-stream chunks), `allowInsecureHttp: false` (`https -> http` downgrades are always rejected), and `allowPrivateNetworkLiterals: false`. `JsonLdQuotas.maxInputBytes` independently enforces the cumulative byte budget across all inputs and uncached remote loads in a single processor call.
* **Syntactic Host Filtering vs. DNS Rebinding:** `allowPrivateNetworkLiterals: false` blocks syntactic loopback, RFC 1918 private, link-local (`169.254.0.0/16`, `fe80::/10`), CGNAT, unique-local (`fc00::/7`), `localhost` / `*.localhost`, percent-encoded unbracketed hosts, IPv4-mapped/SIIT/NAT64/6to4/Teredo IPv6, and numeric/octal/hex IPv4 `reg-name` literals. Because `package:http` does not expose DNS resolution answers, multi-tenant backend services processing untrusted `@context` URLs should combine `InMemoryDocumentLoader` pinned catalogs, `allowUrl` host allowlists, and socket- or proxy-level DNS egress filtering.
* **Origin-Scoped Authentication & Browser `window.fetch`:** `HttpDocumentLoader` accepts no ambient credential headers (preventing multi-origin `@context` credential leakage) and leaves `userAgent: null` by default so `BrowserClient` sends only CORS-safelisted `Accept` headers without unsolicited preflights while tracking post-redirect URLs via `BaseResponseWithUrl`. Inject a custom `http.BaseClient` wrapper when origin-scoped authentication or custom transport telemetry is needed.

## `@type: @json` Noncharacters, Quotas, Error Taxonomy & Six-Profile Web Tree-Shaking

* **`allowJsonNoncharacters: false` (default):** Enforces strict RFC 7493 I-JSON (`jcsIJson`) on `@type: @json` and `rdf:JSON` literals; set `allowJsonNoncharacters: true` for permissive RFC 8785 `jcs`.
* **Exhaustive `sealed class JsonLdException`:** `JsonLdSyntaxException`, `JsonLdProcessingException` (`e.code.code`, `httpStatusCode`, `jsonPointer`, `offendingTerm`, `redactedContextChain`), `JsonLdQuotaException` (`JsonLdQuotaKind`), and `JsonLdProfileException`. (`Error` subclasses such as post-`close()` `StateError` propagate unwrapped.)
* **Six Web Tree-Shaking Profiles (`dart compile js -O1` & `dart2wasm`):**
  1. *Encode-only (`fromRdf`, `const JsonLdEncoder()`, `jsonld.encode`, `JsonLdValueEncoder`):* Eliminates Context Processing, Expansion, Compaction, Flattening, Framing, `NodeMapGenerator`, `toRdf`, `package:rfc8785`, and `package:http`.
  2. *Decode-only (`expand`, `toRdf`, `JsonLdDecoder`):* Eliminates `CompactionStepper`, `InverseContext`, `FramingEngine`, `flatten*`, `compactFromRdf*`, `frame*`, and `package:http`.
  3. *`compactFromRdf*`-only (`Dataset -> Compacted JSON-LD`):* Eliminates `ExpansionStepper`, `NodeMapGenerator`, `FramingEngine`, `toRdf`, `package:rfc8785`, and `package:http`.
  4. *Offline `compact` / `flatten` / `flattenCompacted`:* Eliminates `FramingEngine` and `package:http`.
  5. *Pure JSON-LD `frame` / `frameAsync`:* Eliminates `fromRdf` (`fromRdfInternal`), `toRdf`, `package:rfc8785`, and `package:http`.
  6. *`frameFromRdf` / `frameFromRdfAsync` (`Dataset -> Framed JSON-LD`):* Eliminates `toRdf`, `package:rfc8785`, and `package:http`.
