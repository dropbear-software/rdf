## 0.3.0

* Added tree-shakeable W3C RDF 1.1 and RDF 1.2 Turtle and TriG codecs:
  * `package:rdf_dart/turtle.dart` (`turtle`, `TurtleCodec`, `TurtleEncoder`, `TurtleDecoder`) implementing `Codec<Graph, String>` with zero `Dataset`, `TrigCodec`, `NTriplesCodec`, `NQuadsCodec`, `isomorphism`, or `XsdDatatypes` bundle coupling.
  * `package:rdf_dart/trig.dart` (`trig`, `TrigCodec`, `TrigEncoder`, `TrigDecoder`) implementing `Codec<Dataset, String>` with `{ ... }`, `<g> { ... }`, `_:b { ... }`, `[] { ... }`, and `GRAPH <g> { ... }` named-graph blocks.
  * Shared `O(1)` call-stack iterative heap-stack parser supporting `@prefix` / `PREFIX`, chained `@base` / `BASE` and `{Iri? baseIri}` overrides (with relative-only IRI resolution preserving dot segments on already-schemed IRIs), `@version` / `VERSION`, `[ ... ]` blank-node property lists, `( ... )` collections, `<<( ... )>>` triple terms, `<< ... >>` reified triples, `{| ... |}` annotations, whole-document buffered `utf8.decoder.fuse(...)` stream conversion, and `maxNestingDepth` / `maxInputLength` / per-IRI `maxDecodedIriLength` + cumulative IRI-expansion resource quotas.
  * Minimal whole-collection `TurtleEncoder` and `TrigEncoder` (`encodeTo(Graph, StringSink)` and `encodeTo(Dataset, StringSink)`) preserving indexed collection signatures for future pretty-printing, plus window-bounded (`±32,768` UTF-16 code units) `//***@` authority redaction across multi-line and minified diagnostics.
  * Verified against all 843 official W3C RDF 1.1 and RDF 1.2 Turtle (`422`) and TriG (`421`) `PositiveSyntax`, `NegativeSyntax`, and `Eval` (`346` evaluation + round-trip isomorphism) conformance tests across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

## 0.2.0

* Added tree-shakeable W3C RDF 1.1 and RDF 1.2 wire serialization codecs:
  * `package:rdf_dart/ntriples.dart` (`ntriples`, `NTriplesCodec`, `NTriplesEncoder`, `NTriplesDecoder`) implementing `Codec<Graph, String>` with zero `Dataset` or `NQuadsCodec` bundle coupling.
  * `package:rdf_dart/nquads.dart` (`nquads`, `NQuadsCodec`, `NQuadsEncoder`, `NQuadsDecoder`) implementing `Codec<Dataset, String>`.
  * Default W3C Canonical N-Triples and Canonical N-Quads (`c14n`) output with single-pass per-call collision-safe `BlankNode.debugLabel` preservation (`preserveBlankNodeLabels`), optional explicit `RdfVersionProfile` `VERSION` headers, `decodeInto` / `encodeTo` collection helpers, and chunked stream conversion (`utf8.decoder.fuse(...)`).
  * Stack-safe iterative `TripleTerm` parsing and formatting (`maxTripleTermDepth = 16384`), `maxLineLength` stream bounds, role-scoped predicate/datatype/graph-name IRI interning with JavaScript V8 slice detachment, and unified 1-based `(line, column, offset)` diagnostics with `//***@` authority credential redaction.
  * Verified against all 304 official W3C RDF 1.1 and RDF 1.2 N-Triples (`145`) and N-Quads (`159`) `syntax` and `c14n` (`82`) conformance tests across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

## 0.1.0

* Initial release of `package:rdf_dart`:
  * Sealed W3C RDF 1.2 term hierarchy (`RdfTerm`, `RdfSubject`, `RdfGraphName`, `IriTerm`, `BlankNode`, `Literal`, `TripleTerm`) and statements (`Triple`, `Quad`) with stack-safe iterative `TripleTerm` operations.
  * Zero-dependency RFC 5646 §2.1 & §2.2.9 `LanguageTag` and RDF 1.2 `BaseDirection` (`ltr` | `rtl`).
  * Complete W3C RDF 1.2 (`RdfIris` / `Rdf`), RDFS 1.2 (`RdfsIris` / `Rdfs`), and 39 XSD 1.1 (`XsdIris` / `Xsd`) vocabulary catalogs, plus re-exports of `package:iri/iri.dart` and `package:xsd/xsd.dart`.
  * Synchronous `Graph` and `Dataset` interfaces with `InMemoryGraph`, `InMemoryDataset`, `UnmodifiableGraphView`, `UnmodifiableDatasetView`, 3-state `GraphTarget` quad selectors, `RdfVersionProfile` (`minimumProfile`), and eager `SPO` + lazy `POS`/`OSP` pattern indexing.
  * Standalone `package:rdf_dart/isomorphism.dart` entry point providing bounded 1-WL blank-node graph and dataset isomorphism (`areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, `findDatasetIsomorphism`, `IsomorphismComplexityException`).
