## 0.1.0

* Initial release of `package:rdf_dart`:
  * Sealed W3C RDF 1.2 term hierarchy (`RdfTerm`, `RdfSubject`, `RdfGraphName`, `IriTerm`, `BlankNode`, `Literal`, `TripleTerm`) and statements (`Triple`, `Quad`) with stack-safe iterative `TripleTerm` operations.
  * Zero-dependency RFC 5646 §2.1 & §2.2.9 `LanguageTag` and RDF 1.2 `BaseDirection` (`ltr` | `rtl`).
  * Complete W3C RDF 1.2 (`RdfIris` / `Rdf`), RDFS 1.2 (`RdfsIris` / `Rdfs`), and 39 XSD 1.1 (`XsdIris` / `Xsd`) vocabulary catalogs, plus re-exports of `package:iri/iri.dart` and `package:xsd/xsd.dart`.
  * Synchronous `Graph` and `Dataset` interfaces with `InMemoryGraph`, `InMemoryDataset`, `UnmodifiableGraphView`, `UnmodifiableDatasetView`, 3-state `GraphTarget` quad selectors, `RdfVersionProfile` (`minimumProfile`), and eager `SPO` + lazy `POS`/`OSP` pattern indexing.
  * Standalone `package:rdf_dart/isomorphism.dart` entry point providing bounded 1-WL blank-node graph and dataset isomorphism (`areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, `findDatasetIsomorphism`, `IsomorphismComplexityException`).
