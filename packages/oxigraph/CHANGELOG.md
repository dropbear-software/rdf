## 0.3.0

* **W3C SPARQL 1.2 Graph Store Protocol (`OxigraphStore implements GraphStore`):**
  * Implement `GraphStore` (`head`, `get`, `put`, `merge`, `create`, `delete`) on `OxigraphStore` alongside `SparqlQueryExecutor` and `SparqlUpdateExecutor` so one `OxigraphStore` instance can serve both `SparqlHttpHandler` (`/sparql`) and `GspHttpHandler` (`/store`).
  * Enforce quad-store named-graph existence (`>= 1` quad via `O(log N)` single-quad prefix seeks, returning `GraphHeadInfo(minimumProfile: null)` on `head`), purge empty `graphs_cf` catalog entries on `delete` and empty `put`, standardize blank nodes apart across writes, enforce `maxGraphTriples` (`1,000,000` default) and `maxResultBytes` (`16 MiB` default), and resolve `create(baseIri: ...)` across per-call `baseIri`, `?query`-stripped store `baseIri`, and fallback `https://sparql.invalid/.well-known/genid/`.
  * Re-export `GraphStore`, `GspGraphTarget` (+ subtypes), `GraphHeadInfo`, `GraphWriteOutcome`, `GraphDeleteOutcome`, and `GraphStoreException` (+ subtypes) from `package:oxigraph/oxigraph.dart`.
  * Verified against `14 / 14` official W3C Graph Store Protocol conformance scripts (`sparql11/graph-store-protocol/manifest.ttl`) across both `OxigraphStore.memory()` and `OxigraphStore.open(...)` (`28 / 28` runs).
* **RocksDB On-Disk Persistence, Six-Target Toolchain, Concurrency & Diagnostics:**
  * Enable `oxigraph/rocksdb` by default in `Cargo.toml` and `hook/build.dart`, with pure-Rust opt-out support via `hooks.user_defines.oxigraph.rocksdb: false` in the consumer's root `pubspec.yaml`, unconditional C ABI `-8` stubs, `OxigraphStore.isRocksDbSupported`, and six 64-bit desktop/server `rust-toolchain.toml` targets (`Linux`, `macOS`, and `Windows` on `x86_64` and `aarch64`).
  * Add worker-isolate `OxigraphStore.open` (bounded `maxOpenFiles = 256` default, minimum `48`, and startup cleanup of `SIGKILL`-orphaned `bulk-<digits>.sst` files) and `OxigraphStore.openReadOnly` (snapshot-only read execution and Rust RAII in-process canonical-path conflict protection), move `close()` `oxi_store_free` teardown onto a worker isolate, expose `isPersistent`, `isReadOnly`, and `isClosed`, and add RocksDB `backup`, `flush`, and `optimize` maintenance methods.
  * Replace dual permit queues with a unified Read / Write / Exclusive `PermitCoordinator` (`sharedRead`, `serializedWrite`, `exclusiveBarrier`), strip `?query` uniformly from store-level `baseIri` before SPARQL/RDF base resolution, and add categorized path-scrubbed `OxigraphStorageException` (`OxigraphStorageErrorCategory`, `implements SparqlException`) alongside typed `OxigraphStoreStateError` (`OxigraphStoreStateReason`: `closed`, `readOnly`, `notPersistent`).
* **Dataset & Single-Graph RDF 1.2 Loading, Bulk Loading, and Snapshot Export (`load*`, `bulkLoad*`, `dump*`):**
  * Add compile-time separated `RdfDatasetFormat` (`nquads`, `trig`) and `RdfGraphFormat` (`ntriples`, `turtle`) enums with basename `tryFromPath` extension inference.
  * Add cancellable MVCC transactional `load`, `loadFile`, `loadGraph`, and `loadGraphFile` (`maxTransactionalQuads = 500,000` default), SST-staged atomic RocksDB `bulkLoadFile` and `bulkLoadGraphFile` (`PermitMode.exclusiveBarrier`, bounded `maxMemoryMegabytes = 256` and `numThreads = 2`, optional `renameBlankNodes = true`, and immediate orphan-SST cleanup on error or cancellation), coordinate-only `FormatException` (`1`-based line/column and `0`-based byte offset with zero source-token leakage) on malformed RDF 1.2 inputs, and stateless snapshot `dumpBytes`, `dumpFile`, `dumpGraphBytes`, and `dumpGraphFile` (with sibling temporary file + `sync_all` + atomic rename).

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
