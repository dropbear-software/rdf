## 0.1.0

* Initial release of `package:shacl` implementing the W3C Shapes Constraint Language (SHACL) 1.2 Core Working Draft (`17 December 2026`, `174 / 174` W3C `sht:Core` conformance tests across `vm:kernel`, `chrome:dart2js`, and `chrome:dart2wasm`):
  * All `39` Core constraint components, `7` target mechanisms, `7` property-path operators, RDF 1.2 `sh:TripleTerm` / `sh:reifierShape` / `sh:reificationRequired` and reifier-level `sh:severity`, `sh:message`, and `sh:deactivated` annotations, `sh:condition`, `sh:values`, `sh:defaultValue`, `sh:closed sh:ByTypes`, `sh:conformanceDisallows`, and `subClassOfInShapesGraph`.
  * Collision-free `253`-term `Shacl` / `ShaclIris` and `Owl` / `OwlIris` vocabulary catalogs.
  * Offline-by-default `assembleShapesGraph` and `assembleShapesGraphAsync` (`^owl:versionIRI?/owl:imports`, OWL 2 §3.4 conflict checking, `InMemoryShapesGraphLoader`) decoupled from synchronous zero-retained-graph `ShapesGraph.compile`.
  * `O(1)`-stack 3-valued validation engine with `mayProduceFailure` cycle-reachability short-circuiting, diamond-DAG conformance memoization, `O(1)` per-node `subtreeSize` detail quota protection, `ShaclQuotas`, pure-Dart linear-time Thompson NFA XPath 3.1 `REGEX` execution, and Core §6.15 fragment-preserving PII-scrubbed diagnostics.
  * Two-barrel tree-shaking layout isolating non-mutating Simple/RDF/RDFS reasoning (`RdfEntailmentStrategy`, `ShaclEntailmentRegimes`) in opt-in `package:shacl/entailment.dart`.
