## 0.5.0

* Added standalone tree-shakeable W3C RDF Dataset Canonicalization 1.0 (`RDFC-1.0`) (`package:rdf_dart/canonicalization.dart`, adding internal pure-Dart dependency `crypto: ^3.0.0`):
  * `rdfc10` (`const RdfCanonicalizer()`) and `RdfCanonicalizer extends Converter<Dataset, String>` (`canonicalize`, `convert`, `encodeTo`, and ~32 KB chunked `startChunkedConversion` / `.fuse(utf8.encoder)`) producing order-independent W3C Canonical N-Quads with deterministic `_:c14n*` blank-node identifiers and Unicode scalar code-point collation across all six normative comparison sites.
  * `sealed class RdfHashAlgorithm` (`RdfHashAlgorithm.sha256`, `RdfHashAlgorithm.sha384`, and `RdfHashAlgorithm.custom(RdfDigestFunction)`) isolating `package:crypto` privately so existing entry points retain zero canonicalization or `package:crypto` code, default `sha256` bundles tree-shake 64-bit `Sha384`/`Sha512` classes, and `custom` digests validate `0..255` byte bounds across all Dart runtimes before lowercase hex encoding.
  * `CanonicalizedDataset` exposing `canonicalNQuads`, deduplicated `quadCount`, unmodifiable unprefixed `blankNodeLabels`, two-pass collision-safe `inputBlankNodeIdentifierMap`, canonical-issuance-ordered `issuedIdentifiersMap`, and a credential-safe count-only `toString()`.
  * Single-pass fail-fast RDF 1.1 conformance gate throwing `CanonicalizationProfileException` (with `detectedProfile` and `//***@`-redacted, `Bidi_Control`-escaped quad excerpts) on RDF 1.2 `TripleTerm` or `@lang--dir` constructs, plus `Set<Quad>` deduplication on non-`InMemoryDataset` inputs (including `UnmodifiableDatasetView` wrappers).
  * Stack-safe (`O(1)` native call-stack) iterative frame-stack `Hash N-Degree Quads` engine with in-place `O(k)` distinct multiset permutations (collapsing duplicate cross-graph blank-node mentions), `O(t)` `Map<int, String>` temporary-issuer cloning, pre-filtered `multiBlankNodeQuads`, and deterministic `maxWorkSteps` / `maxRecursionDepth` poison-dataset quotas (`CanonicalizationComplexityException`).
  * Verified against all 86 approved official W3C `rdf-canon` conformance tests (`64` `RDFC10EvalTest` with isomorphic blank-node/order reversal checks, `21` `RDFC10MapTest`, and `1` `RDFC10NegativeEvalTest`, including SHA-384 vectors) across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.
* Exported `formatDiagnosticExcerpt` from `package:rdf_dart/rdf_dart.dart` and extended authority credential redaction to mask case-insensitive percent-encoded `%2F%2F...%40` spans (`%2F%2F***%40`) alongside literal `//***@`.

## 0.4.0

* Added standalone tree-shakeable W3C RDF 1.1 and RDF 1.2 entailment and RDFS reasoning (`package:rdf_dart/reasoner.dart`, bumping dependency `xsd` to `^1.1.0`):
  * `RdfReasoner` (`const RdfReasoner.simple`, `RdfReasoner.d`, `RdfReasoner.rdf`, `RdfReasoner.rdfs`, and full 42-datatype preset `RdfReasoner.rdfsFull`), `EntailmentRegime`, and `sealed class RdfDatatype` (`RdfDatatype.xsd`, `RdfDatatype.langString`, `RdfDatatype.dirLangString`, `RdfDatatype.json`, `RdfDatatype.byIri`) with zero code retention in bundles that do not import `reasoner.dart` (and zero unused XSD or `rdf:JSON` codec retention on minimal presets).
  * W3C RDF 1.2 `rdf:JSON` datatype support (`RdfDatatype.json`) backed by a stack-safe (`O(1)` call-stack) RFC 8259 + RFC 7493 (I-JSON) parser rejecting duplicate decoded object keys (`O(K log K)` bottom-up merge sort), unpaired UTF-16 surrogates, and all 66 Unicode noncharacters, mapping numeric tokens to IEEE 754 binary64 (`xsd:double`), and isolating `rdf:JSON`'s value space from non-`rdf:JSON` datatypes.
  * Consistency checking via `isConsistent(Graph)` and non-throwing `checkConsistency(Graph)` returning `ConsistencyResult` and log-safe `//***@`-redacted `InconsistencyWitness` diagnostics (`IllTypedLiteralWitness`, `DisjointDatatypeClashWitness`, `OutOfRangeLiteralWitness`, `IncompatibleDatatypeSubClassWitness`).
  * Delta-only legal-RDF enrichment via `materialize(Graph) -> Set<Triple>` and exception-atomic `materializeInto(Graph source, Graph target) -> int`, throwing `InconsistentGraphException` on inconsistent graphs without partial mutation, preserving exact `BlankNode` heap identity and input `Literal` lexical forms, and suppressing empty-graph vocabulary tautologies by default (`emitAxiomaticTriples: false`).
  * Full W3C Simple, `D`, RDF, and RDFS `entails(Graph premise, Graph conclusion)` (including single-pass conclusion literal interning, RDF 1.2 `TripleTerm` transparent value equivalence, bounded `Grdfs14` proposition typing, arbitrary-precision `rdf:_n` container axioms, `rdfD1a`/`rdfs14a` existential witnesses, DSU connected-component decomposition, and iterative `O(1)` call-stack MRV blank-node subgraph homomorphism) backed by a private append-only `Int32List` columnar fact store and `maxDerivedTuples` / `maxBacktrackSteps` quotas (`ReasonerComplexityException`).
  * Verified against all 76 active in-scope official W3C RDF 1.2 (`rdf-semantics`, 29 active + 0 skipped) and RDF 1.1 (`rdf-mt`, 47 active + 1 skipped `rdf:XMLLiteral`) conformance tests across `vm`, `chrome:dart2js`, and `chrome:dart2wasm`.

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
