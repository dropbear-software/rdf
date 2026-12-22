# package:jsonld

Pure-Dart W3C [JSON-LD 1.1](https://www.w3.org/TR/json-ld11/) and [JSON-LD 1.1 Processing Algorithms and API](https://www.w3.org/TR/json-ld11-api/) processor (Context Processing, Expansion, `toRdf`, and `fromRdf`) and W3C RDF 1.1 `Dataset` codec (`package:rdf_dart`) across the Native Dart VM (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).

## Features

* **W3C JSON-LD 1.1 Conformance (`888` Offline Multi-Runtime Tests):** Passes all `371` Expansion, `449` `toRdf` (including `@type: @json` `#tjs01`–`#tjs23` backed by `package:rfc8785`), `53` `fromRdf`, and `15` non-HTML-extraction `remote-doc` W3C JSON-LD 1.1 conformance tests identically across VM, `dart2js`, and `dart2wasm`.
* **Zero-`Future` Synchronous Hot Path & Asynchronous Document Dereferencing:** Composable `O(1)`-native-call-stack heap steppers drive synchronous `expand`, `toRdf`, `fromRdf`, and `JsonLdCodec` (`0` `Future` allocations) alongside `expandAsync` and `toRdfAsync` over pluggable `AsyncDocumentLoader` callbacks.
* **Offline-by-Default Document Loading:** Zero implicit network I/O (`offlineSyncDocumentLoader` and `offlineAsyncDocumentLoader` reject uncached remote contexts deterministically with `"loading remote context failed"`), paired with immutable `InMemoryDocumentLoader` registries for bundled contexts and zero `package:http` runtime dependency in `0.1.0`.
* **Strict Cross-Runtime RFC 8259 & IEEE-754 Numeric Fidelity:** Dedicated Tier 0 encounter-order parser and writer reject duplicate decoded object keys, leading UTF-8/`U+FEFF` BOMs, and unpaired UTF-16 surrogates, and preserve exact IEEE-754 binary64 / W3C §8.6 15-fractional-digit `xsd:double` and `[2^53, 10^21)` `xsd:integer` semantics across VM, `dart2js`, and `dart2wasm`.
* **Two-Tier DoS Quotas & Secret-Redacted Diagnostics:** Enforces normative W3C `maxRemoteContexts` (`"context overflow"`) alongside local `JsonLdQuotas` (`maxRemoteContextLoads`, term-weighted `maxContextEvaluations`, `maxNestingDepth`, `maxInputBytes`, `maxExpandedNodes`, `maxExpandedIriLength`, `maxQuads`) and scrubs scalar values, literal strings, `//userinfo@` credentials, `?query`, `#fragment`, and `Bidi_Control` code points across `sealed class JsonLdException` and `JsonLdWarning`.
* **Encode-Only Web Tree-Shaking:** Acyclic internal modules let `dart compile js` and `dart2wasm` bundles calling only `fromRdf`, `const JsonLdEncoder()`, or `jsonld.encode(dataset)` dead-code-eliminate Context Processing, Expansion, `NodeMapGenerator`, `toRdf`, `InMemoryDocumentLoader`, and `package:rfc8785`.

## Scope Boundaries (`0.1.0`)

* **JSON-LD 1.1 Only:** `@version` accepts strictly numeric `1.1`; legacy `json-ld-1.0` processing mode is excluded.
* **Standard W3C RDF 1.1 Only:** `toRdf` follows `produceGeneralizedRdf: false` (omitting blank-node predicates). `fromRdf` and `JsonLdEncoder` accept strictly RDF 1.1 datasets (`RdfVersionProfile.rdf11`) and fail fast with `JsonLdProfileException` on RDF 1.2 `TripleTerm`s or native `rdf:dirLangString` (`@lang--dir`) literals.
* **No HTML `<script>` Extraction:** HTML5 DOM parsing is excluded. Compaction, Flattening, `package:jsonld/http_loader.dart` (`0.2.0`), and Framing (`0.3.0`) are scheduled for subsequent milestones.

## Installation

```yaml
dependencies:
  jsonld: ^0.1.0
  rdf_dart: ^0.5.0
```

## Quickstart (`JsonLdCodec` & Verifiable Credential Canonicalization)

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
  // Expanded JSON-LD that round-trips losslessly back to an isomorphic Dataset:
  final expandedJson = jsonld.encode(dataset);
  print(expandedJson);
}
```

### Important `JsonLdCodec` & `toRdf` Behavior on Relative IRIs

1. **Expanded JSON-LD Output:** In `0.1.0`, `JsonLdEncoder` (`jsonld.encode`) emits context-free Expanded JSON-LD (`fromRdf`).
2. **Relative IRI Omission vs. `onWarning`:** Per W3C JSON-LD 1.1 `toRdf`, statements containing unresolved relative IRIs (when neither `baseIri` nor inline `@base` is set), ill-formed IRIs, or malformed language tags are omitted rather than throwing `FormatException`. Pass `baseIri` when decoding relative documents, or supply `onWarning` (including throwing from `onWarning` for fail-fast strict mode):

```dart
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart'; // Re-exports Iri from package:iri

final strictDecoder = JsonLdDecoder(
  baseIri: Iri.parse('https://example.org/docs/'),
  onWarning: (warning) => throw FormatException(warning.toString()),
);
```

## Domain-Explicit Inputs (`JsonLdInput` & `JsonLdContextInput`)

Processor functions (`expand`, `expandAsync`, `toRdf`, `toRdfAsync`) take `JsonLdInput` (and optional `expandContext: JsonLdContextInput`, a disjoint type without `.remote`) so raw JSON text is never confused with an in-memory JSON string scalar:

* **Document inputs (`JsonLdInput`):**
  * `JsonLdInput.json(String json, [int start = 0, int? end])`
  * `JsonLdInput.utf8(List<int> utf8Bytes, [int start = 0, int? end])`
  * `JsonLdInput.parsed(Object? value)`
  * `JsonLdInput.iri(Iri url)`
  * `JsonLdInput.remote(RemoteDocument document)`
* **External context inputs (`JsonLdContextInput`):**
  * `JsonLdContextInput.json(String json, [int start = 0, int? end])`
  * `JsonLdContextInput.utf8(List<int> utf8Bytes, [int start = 0, int? end])`
  * `JsonLdContextInput.parsed(Object? context)`
  * `JsonLdContextInput.iri(Iri url)`

> **Do not pipe `dart:convert` `jsonDecode` into `JsonLdInput.parsed`:** Browser `JSON.parse` on `dart2js` silently drops duplicate keys, `utf8.decode` strips leading UTF-8 BOMs, and VM/`dart2wasm` decode integers outside `±(2^53 - 1)` into 64-bit `int` values that diverge from `dart2js` floats. Always pass wire JSON strings or UTF-8 buffers directly to `JsonLdInput.json` or `JsonLdInput.utf8`. `JsonLdInput.parsed` accepts finite `double`s, safe integers within `[-9007199254740991, 9007199254740991]`, `bool`, `String` (without unpaired surrogates), `null`, `List`, and `Map<String, ...>`, and rejects `TypedData`, `BigInt`, cycles, and custom objects.

## Offline & Custom `AsyncDocumentLoader` Integration

By default, `expand`, `expandAsync`, `toRdf`, and `toRdfAsync` run offline. Bundle static contexts with `InMemoryDocumentLoader`, or supply a custom `AsyncDocumentLoader` returning `RemoteDocument.json`, `RemoteDocument.utf8`, or `RemoteDocument.parsed`:

```dart
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart'; // Re-exports Iri from package:iri

Future<RemoteDocument> customHttpLoader(
  Iri url, {
  LoadDocumentOptions options = const LoadDocumentOptions(),
}) async {
  // Enforce HTTPS / allowlists, redirects, Link headers, and status checks:
  throw JsonLdProcessingException(
    code: JsonLdErrorCode.loadingDocumentFailed,
    httpStatusCode: 404,
    documentUrl: url.value,
  );
}
```

## `@type: @json` Noncharacters (`jcsIJson` vs. `jcs`)

By default (`allowJsonNoncharacters: false`), `expand`, `toRdf`, and `fromRdf` enforce strict RFC 7493 I-JSON / W3C RDF 1.2 `RdfDatatype.json` rules (`package:rfc8785`'s `jcsIJson`), rejecting the 66 Unicode noncharacters inside `@type: @json` and `rdf:JSON` literals with `JsonLdErrorCode.invalidJsonLiteral` so every `Dataset` emitted by `toRdf` is consistent under `RdfReasoner.rdfsFull()`. Set `allowJsonNoncharacters: true` to switch `@type: @json` and `rdf:JSON` handling to permissive RFC 8785 `jcs`. Regular non-`@json` JSON-LD strings allow noncharacters by default.

## DoS Quotas, Error Taxonomy & Web Tree-Shaking

Configure `JsonLdQuotas` on options or codecs to tighten limits for untrusted inputs (or pass `null` on individual quota fields for trusted batch pipelines), and match exhaustively on `sealed class JsonLdException`:

* `JsonLdSyntaxException` (`implements FormatException`) — malformed UTF-8, BOM, duplicate JSON keys, trailing tokens, or invalid `.parsed` values.
* `JsonLdProcessingException` (`implements FormatException`) — normative W3C `JsonLdErrorCode` (`e.code.code`), optional `httpStatusCode`, RFC 6901 `jsonPointer`, and `redactedContextChain`.
* `JsonLdQuotaException` — local `JsonLdQuotaKind` resource ceiling breached.
* `JsonLdProfileException` — non-RDF-1.1 `Dataset` passed to `fromRdf` or `JsonLdEncoder`.

For web applications that only serialize `Dataset`s to JSON-LD and pass converters polymorphically, pass `const JsonLdEncoder()` directly (rather than passing the two-way `jsonld` codec object) so `dart2js` and `dart2wasm` tree-shake the entire decoder, context/expansion engine, and `package:rfc8785`.
