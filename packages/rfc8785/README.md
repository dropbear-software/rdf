# package:rfc8785

Zero-dependency IETF [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785) (*JSON Canonicalization Scheme* / JCS) raw JSON post-processor and deterministic Dart value encoder across the Native Dart VM (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).

## Features

* **Zero Runtime Dependencies & `0 KB` Static Lookup Tables:** Pure Dart (`sdk: ^3.14.0`) with zero external runtime packages and zero bundled floating-point power-of-5 or Unicode Character Database tables.
* **Verified Multi-Runtime ECMA-262 §7.1.12.1 Number Serialization:** Formats IEEE-754 binary64 numbers identically across VM, `dart2js`, and `dart2wasm` (`-0.0` -> `"0"`, rejecting `NaN` and `±Infinity`), verified against all RFC 8785 Appendix B bit patterns and the `100,000`- and `1,000,000`-line deterministic SHA-256 ES6 number-oracle checksums.
* **Exact RFC 8785 String Escaping & UTF-16 Key Ordering:** Escapes strings per §3.2.2.2 without Unicode NFC normalization, rejects unpaired UTF-16 surrogates (`U+D800..U+DFFF`), rejects duplicate decoded object keys and leading UTF-8/`U+FEFF` byte-order marks, and sorts object keys by unsigned UTF-16 code units (§3.2.3) via an iterative `O(K log K)` stable merge sort.
* **Standard JCS (`jcs`) and Strict I-JSON / W3C `rdf:JSON` (`jcsIJson`) Presets:** Allows the 66 Unicode noncharacters by default (`jcs`) for standalone JCS interoperability, while `jcsIJson` (`allowNoncharacters: false`) rejects noncharacters for strict RFC 7493 I-JSON and W3C JSON-LD 1.1 / RDF 1.2 `rdf:JSON` pipelines.
* **`O(1)` Call-Stack Iterative Execution, Resource Quotas & Secret-Free Diagnostics:** Handles `>= 10,000` nesting depth without recursion, enforces optional `maxDepth` and `maxOutputBytes` quotas (including Pass-1 raw parsing and `O(2^D)` shared-DAG expansion), and throws value-redacted `JcsException` (`implements FormatException`, `source: null`) so private JWK fields and PII never leak into logs.

## Installation

```yaml
dependencies:
  rfc8785: ^1.0.0
```

## Quickstart

```dart
import 'dart:convert';
import 'package:rfc8785/rfc8785.dart';

void main() {
  // Raw JSON wire text or UTF-8 byte post-processing:
  final bytes = jcs.canonicalizeUtf8('{"b": -0.0, "a": "A\\u030a"}');
  print(utf8.decode(bytes)); // {"a":"Å","b":0}

  // Programmatic Dart value encoding:
  final jwkThumbprintInput = jcs.encodeUtf8(<String, Object?>{
    'kty': 'OKP',
    'crv': 'Ed25519',
    'x': '11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo',
  });
  print(jwkThumbprintInput.length);

  // Strict RFC 7493 I-JSON / W3C JSON-LD 1.1 `@type: @json` (`rdf:JSON`):
  final rdfJsonLexical = jcsIJson.encode(<Object?>[true, 1e30, null]);
  print(rdfJsonLexical); // [true,1e+30,null]
}
```

## Symmetric 12-Method (`3 x 4`) API Matrix

`JcsCanonicalizer` separates raw JSON wire inputs from in-memory Dart values by method prefix so raw JSON strings are never accidentally double-quoted and `Uint8List` buffers are never serialized as integer arrays:

| Input Domain | `String` Output | `Uint8List` (UTF-8) Output | Non-Throwing `String?` | Non-Throwing `Uint8List?` |
| :--- | :--- | :--- | :--- | :--- |
| Dart `Object?` value | `encode(v)` | `encodeUtf8(v)` | `tryEncode(v)` | `tryEncodeUtf8(v)` |
| Raw JSON `String` (`[start, end]`) | `canonicalize(s, ...)` | `canonicalizeUtf8(s, ...)` | `tryCanonicalize(s, ...)` | `tryCanonicalizeUtf8(s, ...)` |
| Raw UTF-8 `List<int>` (`[start, end]`) | `canonicalizeBytes(b, ...)` | `canonicalizeBytesUtf8(b, ...)` | `tryCanonicalizeBytes(b, ...)` | `tryCanonicalizeBytesUtf8(b, ...)` |

## Cross-Runtime Numbers, `BigInt`, and `jsonDecode` Guidance

* **Pass wire JSON directly to `canonicalize*` or `canonicalizeBytes*`:** `dart:convert`'s `jsonDecode` silently overwrites duplicate object keys, strips leading UTF-8 BOMs in `utf8.decode`, and decodes integers outside `±(2^53 - 1)` as 64-bit `int` on VM/Wasm versus IEEE-754 `double` on `dart2js`. Always pass raw wire JSON text or UTF-8 slices to `canonicalize*` / `canonicalizeBytes*`.
* **In-memory `encode*` number contract:** `encode*` accepts all finite `double` values (such as `1e30` and `9007199254740992.0`) across all three targets and restricts non-`double` 64-bit `int` values (on VM and `dart2wasm`) to the contiguous RFC 7493 §2.2 safe-integer interval `[-9007199254740991, 9007199254740991]`. On `dart2js`, JavaScript unifies `int` and `double` into binary64 `Number`. Serialize 64-bit identifiers outside `±(2^53 - 1)` and `BigInt` values explicitly as JSON strings per RFC 8785 Appendix D.
* **No `.toJson()` or `TypedData` coercion:** `encode*` rejects `BigInt`, `TypedData` (`Uint8List`, etc.), `ByteBuffer`, `Set`, and custom domain objects without invoking `.toJson()`.

## Resource Quotas and Error Handling

When reading untrusted network or file streams, bound the raw stream byte count before buffering into memory (and bound `end - start` on `canonicalizeBytes*` slices, which decode `[start, end)` into a transient `String` before Pass-1 checks), and configure `maxDepth` and `maxOutputBytes`:

```dart
import 'package:rfc8785/rfc8785.dart';

const verifierJcs = JcsCanonicalizer(
  maxDepth: 64,
  maxOutputBytes: 262144,
);

int classifyFailure(String untrustedJson) {
  try {
    verifierJcs.canonicalizeUtf8(untrustedJson);
    return 200;
  } on JcsException catch (e) {
    // `e.source` is always `null` and `e.message` omits raw payload values.
    return e.reason == JcsErrorReason.quotaExceeded ? 413 : 400;
  }
}
```

Invalid `[start, end]` slice bounds and invalid quota configurations (`maxDepth < 0`, `maxOutputBytes <= 0`) throw `RangeError` across both throwing and `try*` methods.

## W3C JSON-LD 1.1 and RDF 1.2 `rdf:JSON` Interoperability

Use `jcsIJson` (`allowNoncharacters: false`) when serializing JSON-LD 1.1 `@type: @json` literals into `rdf:JSON` lexical strings so Unicode noncharacters are rejected consistently with strict RFC 7493 and W3C RDF 1.2 `rdf:JSON`. Do not rewrite existing arbitrary persisted `rdf:JSON` literals in RDF datasets through JCS: W3C RDF 1.2 `rdf:JSON` semantic value equivalence distinguishes `-0.0` from `+0.0` and maps `1E400` to `+INF`, whereas RFC 8785 normalizes `-0.0` to `"0"` and rejects `1E400`.
