# package:oxigraph

Embedded W3C RDF 1.2 and SPARQL 1.2 triplestore for Dart powered by [Oxigraph](https://oxigraph.org/) (`v0.5.13`) via `dart:ffi` and Dart build hooks (`hook/build.dart`).

## Status

Experimental initial FFI + `native_toolchain_rust` build-hook foundation (`OxigraphStore.memory()` implementing `SparqlQueryExecutor` and `SparqlUpdateExecutor` over Oxigraph's pure-Rust MVCC in-memory store with `rdf-12` support).

## Running Tests

```sh
cd packages/oxigraph
dart test
```

> **Note:** On Linux hosts where `/tmp` is mounted `noexec`, point `TMPDIR` at an executable directory when running `dart test` (for example, `TMPDIR=../../.dart_tool/tmp dart test`) so the Dart test runner can `dlopen` staged native code assets.
