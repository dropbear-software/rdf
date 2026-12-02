## 0.2.0

* Upgrade `OxigraphStore` (`oxigraph` `0.5.13`, `features = ["rdf-12"]`) for W3C SPARQL 1.2 Protocol server hosting and bounded multi-isolate execution:
  * Add store-level `baseIri`, `maxResultBytes` (`16 MiB` default), and `maxConcurrentQueries` (`8` default) options to `OxigraphStore.memory(...)`, plus optional per-call `Duration? timeout` across `length`, `select`, `ask`, `construct`, `describe`, `query`, and `update`.
  * Add complete `SparqlQueryDataset` (`default-graph-uri` / `named-graph-uri`) and `SparqlUpdateDataset` (`using-graph-uri` / `using-named-graph-uri`) protocol dataset overrides and pre-execution `USING` / `USING NAMED` / `WITH` conflict detection (`SparqlDatasetConflictException`).
  * Execute updates inside explicit Oxigraph transactions with atomic `OxiCancelToken` pre-commit rollback on per-call `timeout` or `close()`.
  * Cap serialized `.srj` and `N-Triples` buffers in Rust via `BoundedVecWriter` (`SparqlEngineQuotaException` with `observed: null`), stream `N-Triples` graph output through chunked `Utf8Decoder.fuse(ntriples.decoder)`, and bound concurrent read/write permits via `CancellablePermitQueue`.
  * Map all local engine errors to token-free `SparqlEngineException` subtypes (`SparqlSyntaxException`, `SparqlDatasetConflictException`, `SparqlEngineTimeoutException`, `SparqlEngineQuotaException`, `SparqlEngineUnexpectedResultException`, `SparqlEvaluationException`) and re-export core SPARQL contracts from `package:oxigraph/oxigraph.dart`.
  * Verified against all `34 / 34` official W3C SPARQL Protocol conformance tests (`sparql11/protocol/manifest.ttl`) paired with `SparqlHttpHandler`.

## 0.1.0

* Initial `dart:ffi` and `native_toolchain_rust` build-hook foundation wrapping `oxigraph` `0.5.13` (`features = ["rdf-12"]`) with `OxigraphStore.memory()`.
