# egm_rdf

Dart Pub Workspace dedicated to W3C Resource Description Framework (RDF) 1.1 and 1.2 and Linked Data specifications across the Native Dart VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Packages

| Package | Description |
| :--- | :--- |
| [`package:iri`](./packages/iri/README.md) | Zero-dependency RFC 3987 / W3C RDF 1.2 Internationalized Resource Identifier (IRI) validation, exact code-point comparison, Unicode code-point ordering, forward relative resolution, and conservative inverse relativization. |
| [`package:xsd`](./packages/xsd/README.md) | Zero-dependency W3C XSD 1.1 built-in datatype validation, canonicalization, Dart `Codec<T, String>` value mapping, `XsdValueKey` D-entailment identity and `containsValueKey` cross-datatype membership, W3C XSD 1.1 partial/timeline ordering (`XsdOrdering`, `compareTimelineTo`, `partialCompareTo`) and single-step `XsdDecimal.toFloat32()` (`1.2.0`), and RDFS set-theoretic datatype relations across all 39 RDF-compatible datatypes. |
| [`package:rfc8785`](./packages/rfc8785/README.md) | Zero-dependency IETF RFC 8785 JSON Canonicalization Scheme (JCS) raw JSON post-processor and deterministic Dart value encoder (`jcs`, strict I-JSON `jcsIJson`, `maxDepth` / `maxOutputBytes` quotas, and secret-redacted `JcsException` diagnostics) across VM, JavaScript, and WebAssembly. |
| [`package:rdf_dart`](./packages/rdf_dart/README.md) | W3C RDF 1.1 and 1.2 data model (`RdfTerm`, directional language strings, `TripleTerm`), `rdf:`/`rdfs:`/`xsd:` vocabularies, indexed `Graph` and `Dataset` collections, tree-shakeable W3C N-Triples, N-Quads, Turtle, and TriG codecs, W3C `RDFC-1.0` dataset canonicalization, blank-node isomorphism, and W3C RDF 1.1/1.2 Simple, `D`, RDF, and RDFS entailment reasoning. |
| [`package:jsonld`](./packages/jsonld/README.md) | Pure-Dart W3C JSON-LD 1.1 processor (Context Processing, `expand`/`expandAsync`, `compact`/`compactAsync`, `compactFromRdf`/`compactFromRdfAsync`, `flatten`/`flattenAsync`, `flattenCompacted`/`flattenCompactedAsync`, `frame`/`frameAsync`, `frameFromRdf`/`frameFromRdfAsync`, `toRdf`/`toRdfAsync`, `fromRdf`; `1,250` W3C 1.1 tests), tree-shakeable `JsonLdCodec` and `JsonLdValueEncoder`, offline-by-default `InMemoryDocumentLoader`, opt-in `package:jsonld/http_loader.dart` (`HttpDocumentLoader`), configurable `JsonLdQuotas`, and secret-redacted `JsonLdException` diagnostics across VM, JavaScript, and WebAssembly. |
| [`package:sparql`](./packages/sparql/README.md) | Eight-barrel W3C SPARQL 1.2 Protocol (including IETF RFC 10008 HTTP `QUERY`) HTTP clients (`SparqlQueryHttpClient`, `SparqlUpdateHttpClient`) and framework-neutral server handler (`SparqlHttpHandler`), W3C SPARQL 1.2 Service Description vocabularies and graph builder (`package:sparql/service_description.dart`), W3C SPARQL 1.2 Query Results JSON (`.srj`) codec (`SparqlJsonResultsCodec`), W3C SPARQL 1.2 Graph Store Protocol (`GraphStore`, `InMemoryGraphStore`, `GspHttpClient`, `GspHttpHandler`), and transport-free executor contracts and `encodeSparqlTerm` escaping. |
| [`package:shacl`](./packages/shacl/README.md) | Pure-Dart W3C SHACL 1.2 Core, Node Expressions, and Dynamic SHACL engine (`0.2.0`; `39` Core + `2` Node Expressions constraint components, `105` built-in expression functions + custom functions + `28`-parameter Dynamic SHACL, `458 / 458` W3C `sht:Core` + `sht:NodeExpr` tests), `ShapesGraph.compileCore` zero-crypto web DCE, `compileExpression` / `evaluateExpression` / `evaluateNodeExpression` / `propertyValues`, offline-by-default `assembleShapesGraph*` `owl:imports` assembly, opt-in `package:shacl/entailment.dart`, linear-time Thompson NFA / PikeVM XPath 3.1 regex & `replace` engine, `ShaclQuotas`, and PII-scrubbed `ShaclException` diagnostics across VM, JavaScript, and WebAssembly. |
| [`package:oxigraph`](./packages/oxigraph/README.md) | Embedded W3C RDF 1.2 and SPARQL 1.2 quad store (`OxigraphStore` `0.3.0`) wrapping Rust Oxigraph (`0.5.13`) over `dart:ffi` and Dart build hooks, with persistent RocksDB storage (`open`, `openReadOnly`, `backup`, `flush`, `optimize`, plus `rocksdb: false` pure-Rust opt-out), W3C Graph Store Protocol conformance (`OxigraphStore implements GraphStore`), and dataset/single-graph RDF 1.2 `load*`, `bulkLoad*`, and `dump*` I/O. |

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

Run multi-runtime unit tests inside `packages/iri`, `packages/xsd`, `packages/rfc8785`, `packages/rdf_dart`, `packages/jsonld`, `packages/sparql`, or `packages/shacl` across Native VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`):

```sh
cd packages/iri
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm

cd ../xsd
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm

cd ../rfc8785
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm

cd ../rdf_dart
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm

cd ../jsonld
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm

cd ../sparql
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm

cd ../shacl
dart test -p vm,chrome -c vm:kernel,chrome:dart2js,chrome:dart2wasm
```

Run native FFI, RocksDB persistence, RDF 1.2 I/O, and W3C SPARQL Protocol & Graph Store Protocol conformance tests in `packages/oxigraph` (`vm:kernel`; `TMPDIR` points to an executable workspace directory so Linux hosts with `/tmp` mounted `noexec` allow `dlopen` on staged native code assets):

```sh
(mkdir -p .dart_tool/tmp && cd packages/oxigraph && TMPDIR="$PWD/../../.dart_tool/tmp" dart test)
```

## Design Documents

* [`docs/designs/iri.md`](./docs/designs/iri.md) — Architecture and implementation specification for `package:iri` `1.0.0`.
* [`docs/designs/xsd.md`](./docs/designs/xsd.md) — Architecture and implementation specification for `package:xsd` `1.0.0`.
* [`docs/designs/rdf_dart.md`](./docs/designs/rdf_dart.md) — Architecture and implementation specification for `package:rdf_dart` `0.1.0`.
* [`docs/designs/rdf_dart_ntriples_nquads.md`](./docs/designs/rdf_dart_ntriples_nquads.md) — Architecture and implementation specification for `package:rdf_dart` `0.2.0` W3C N-Triples and N-Quads codecs.
* [`docs/designs/rdf_dart_turtle_trig.md`](./docs/designs/rdf_dart_turtle_trig.md) — Architecture and implementation specification for `package:rdf_dart` `0.3.0` W3C Turtle and TriG codecs.
* [`docs/designs/rdf_dart_reasoner.md`](./docs/designs/rdf_dart_reasoner.md) — Architecture and implementation specification for `package:rdf_dart` `0.4.0` W3C RDF 1.1 and 1.2 entailment and RDFS reasoning engine.
* [`docs/designs/rdf_dart_json_datatype.md`](./docs/designs/rdf_dart_json_datatype.md) — Architecture and implementation specification for W3C RDF 1.2 `rdf:JSON` datatype support (`RdfDatatype.json`) and `RdfReasoner.rdfsFull` in `package:rdf_dart` `0.4.0`.
* [`docs/designs/rdf_dart_canonicalization.md`](./docs/designs/rdf_dart_canonicalization.md) — Architecture and implementation specification for W3C RDF Dataset Canonicalization 1.0 (`RDFC-1.0`, `package:rdf_dart/canonicalization.dart`) in `package:rdf_dart` `0.5.0`.
* [`docs/designs/sparql_gsp.md`](./docs/designs/sparql_gsp.md) — Architecture and implementation specification for W3C SPARQL 1.2 Graph Store Protocol (`package:sparql` `0.1.0`).
* [`docs/designs/sparql_protocol.md`](./docs/designs/sparql_protocol.md) — Architecture and implementation specification for W3C SPARQL 1.2 Protocol HTTP clients and Query Results JSON codec (`package:sparql` `0.2.0`).
* [`docs/designs/sparql_protocol_server.md`](./docs/designs/sparql_protocol_server.md) — Architecture and implementation specification for W3C SPARQL 1.2 Protocol HTTP server (`package:sparql` `0.3.0`) and `OxigraphStore` (`package:oxigraph` `0.2.0`).
* [`docs/designs/sparql_service_description_query_gsp.md`](./docs/designs/sparql_service_description_query_gsp.md) — Architecture and implementation specification for W3C SPARQL 1.2 Service Description, RFC 10008 HTTP `QUERY`, and GSP hardening parity (`package:sparql` `0.4.0`).
* [`docs/designs/oxigraph_persistence_gsp.md`](./docs/designs/oxigraph_persistence_gsp.md) — Architecture and implementation specification for persistent RocksDB storage, `GraphStore` conformance, and bulk RDF 1.2 I/O (`package:oxigraph` `0.3.0`).
* [`docs/designs/rfc8785.md`](./docs/designs/rfc8785.md) — Architecture and implementation specification for `package:rfc8785` `1.0.0`.
* [`docs/designs/jsonld.md`](./docs/designs/jsonld.md) — Architecture and implementation specification for `package:jsonld` `0.1.0`.
* [`docs/designs/jsonld_compaction_flattening_http.md`](./docs/designs/jsonld_compaction_flattening_http.md) — Architecture and implementation specification for `package:jsonld` `0.2.0` (Compaction, Flattening, and opt-in HTTP document loader).
* [`docs/designs/jsonld_framing.md`](./docs/designs/jsonld_framing.md) — Architecture and implementation specification for `package:jsonld` `0.3.0` (W3C JSON-LD 1.1 Framing).
* [`docs/designs/shacl.md`](./docs/designs/shacl.md) — Architecture and implementation specification for W3C SHACL 1.2 Core (`package:shacl` `0.1.0`) and W3C XSD 1.1 partial/timeline ordering (`package:xsd` `1.2.0`).
* [`docs/designs/shacl_node_expressions.md`](./docs/designs/shacl_node_expressions.md) — Architecture and implementation specification for W3C SHACL 1.2 Node Expressions and Dynamic SHACL (`package:shacl` `0.2.0`).
