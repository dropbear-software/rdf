# egm_rdf

Dart Pub Workspace dedicated to W3C Resource Description Framework (RDF) 1.1 and 1.2 and Linked Data specifications across the Native Dart VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Packages

| Package | Description |
| :--- | :--- |
| [`package:iri`](./packages/iri/README.md) | Zero-dependency RFC 3987 / W3C RDF 1.2 Internationalized Resource Identifier (IRI) validation, exact code-point comparison, Unicode code-point ordering, forward relative resolution, and conservative inverse relativization. |
| [`package:xsd`](./packages/xsd/README.md) | Zero-dependency W3C XSD 1.1 built-in datatype validation, canonicalization, Dart `Codec<T, String>` value mapping, `XsdValueKey` D-entailment identity, and RDFS set-theoretic datatype relations across all 39 RDF-compatible datatypes. |

## Development Commands

Resolve workspace dependencies from the repository root:

```sh
dart pub get
```

Run workspace static analysis and formatting checks:

```sh
dart analyze --fatal-infos
dart format --output=none --set-exit-if-changed .
```

Run multi-runtime unit tests inside `packages/iri` or `packages/xsd` across Native VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`):

```sh
cd packages/iri
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm

cd ../xsd
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm
```

## Design Documents

* [`docs/designs/iri.md`](./docs/designs/iri.md) — Architecture and implementation specification for `package:iri` `1.0.0`.
* [`docs/designs/xsd.md`](./docs/designs/xsd.md) — Architecture and implementation specification for `package:xsd` `1.0.0`.
