# Persistent RocksDB Storage, `GraphStore` Conformance, and Bulk RDF I/O (`package:oxigraph` `0.3.0`)

*   **Author:** mark
*   **Status:** Approved
*   **Date:** 2026-12-08

--------------------------------------------------------------------------------

## Overview

The World Wide Web Consortium (**W3C**) Resource Description Framework (**RDF**) represents linked data as three-part statements called **triples** (subject, predicate, object) grouped into **graphs**. An RDF **dataset** holds one unnamed **default graph** alongside zero or more **named graphs**, each identified by an Internationalized Resource Identifier (**IRI**, IETF RFC 3987—the Unicode superset of an ASCII Uniform Resource Identifier). Storing a triple together with its enclosing graph name produces a four-part statement called a **quad**. RDF 1.2 extends RDF 1.1 with **triple terms** (`<<( s p o )>>`, allowing statements about other statements) and **directional language-tagged literals** (`"hello"@en--ltr`). Single RDF graphs are exchanged in line-oriented **N-Triples** (`.nt`) or compact prefixed **Turtle** (`.ttl`), whereas multi-graph RDF datasets are exchanged in line-oriented **N-Quads** (`.nq`) or compact prefixed **TriG** (`.trig`).

Applications read and mutate RDF datasets over HTTP through two complementary W3C specifications implemented in `package:sparql` ([sparql.dart](../../packages/sparql/lib/sparql.dart)):

*   **W3C SPARQL 1.2 Protocol** ([online draft](https://www.w3.org/TR/sparql12-protocol/) | [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html)): Executes **SPARQL** (*SPARQL Protocol and RDF Query Language*) read queries (`SELECT` tabular variable bindings serialized in W3C SPARQL 1.2 Query Results JSON Format [`.srj`, `application/sparql-results+json`], `ASK` boolean checks, and `CONSTRUCT` / `DESCRIBE` RDF graphs) and dataset updates (`INSERT DATA`, `DELETE WHERE`, `CLEAR`, `DROP`) against a `/sparql` endpoint, served by `SparqlHttpHandler` ([protocol_server.dart](../../packages/sparql/lib/protocol_server.dart)).
*   **W3C SPARQL 1.2 Graph Store Protocol (GSP)** ([online draft](https://www.w3.org/TR/sparql12-graph-store-protocol/) | [SPARQL 1.2 Graph Store Protocol.html](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html)): Fetches (`GET`), probes (`HEAD`), replaces (`PUT`), merges (`POST` to an existing graph), mints (`POST` to the graph store), and removes (`DELETE`) whole RDF graphs at a `/store` endpoint using Indirect query addressing (`/store?default` or `/store?graph=<encoded_iri>`) or Direct path addressing (`/store/<segment>`), backed by the `GraphStore` interface ([graph_store.dart](../../packages/sparql/lib/src/gsp/graph_store.dart)) and served by `GspHttpHandler` ([gsp_server.dart](../../packages/sparql/lib/gsp_server.dart)).

*(Repository layout note: `./specs/` holds untracked local specification and W3C test-suite copies excluded by [.gitignore](../../.gitignore), so canonical upstream URLs are paired with local workspace paths throughout.)*

In the `egm_rdf` Dart Pub Workspace ([pubspec.yaml](../../pubspec.yaml)), `package:oxigraph` (`0.2.0`, [oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart)) embeds the Rust `oxigraph` (`=0.5.13`) RDF 1.2 and SPARQL 1.2 quad store on the Native Dart Virtual Machine (`vm:kernel`) via Dart's Foreign Function Interface (**FFI**, `dart:ffi`) and Dart **build hooks** ([build.dart](../../packages/oxigraph/hook/build.dart), compiling the Rust wrapper crate [Cargo.toml](../../packages/oxigraph/rust/Cargo.toml) during `dart test` / `dart run` / `dart build`). Blocking Rust calls execute on short-lived Dart **worker isolates** (`Isolate.run`) so the main event-loop isolate remains responsive. Upstream `oxigraph` supports two storage backends: a pure-Rust in-memory index and an on-disk backend backed by **RocksDB** (`oxrocksdb-sys`), an embedded C++ log-structured merge-tree (**LSM-tree**) key-value engine that appends writes to a sequential **write-ahead log (WAL)** and in-memory buffer (**memtable**), flushes and compacts immutable **Sorted String Table (SSTable, `.sst`)** files on local block storage, and provides lock-free **Multi-Version Concurrency Control (MVCC)** point-in-time read snapshots alongside concurrent writes.

Today, `package:oxigraph` `0.2.0` compiles `oxigraph` with `default-features = false, features = ["rdf-12"]`, exposing only ephemeral in-memory stores (`OxigraphStore.memory()`), implementing `SparqlQueryExecutor` and `SparqlUpdateExecutor` without implementing `GraphStore`, and offering no native RDF file or byte loading or snapshot export methods. Predecessor design [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md) (`package:sparql` `0.4.0`) froze `GraphStore` to support persistent quad stores—adding optional `{Duration? timeout}` across all six operations, per-call `{Iri? baseIri}` on `GraphStore.create`, nullable `GraphHeadInfo.minimumProfile` for `O(log N)` prefix-seek `HEAD` probes, synchronous precondition checks, and HTTP status mapping on `GspHttpHandler`.

This document specifies **`package:oxigraph` `0.3.0`**, enabling Dart backend servers, command-line tools, and desktop or single-writer virtual-machine applications to store, load, bulk-load, export, query, and mutate persistent larger-than-RAM RDF 1.2 datasets across both the W3C SPARQL 1.2 Protocol and the W3C SPARQL 1.2 Graph Store Protocol without new Dart package dependencies:

1.  **`OxigraphStore implements GraphStore`:** Implements `get`, `head`, `put`, `merge`, `create`, and `delete` on `OxigraphStore` alongside `SparqlQueryExecutor` and `SparqlUpdateExecutor`, allowing one `OxigraphStore` instance to back both `SparqlHttpHandler` (`/sparql`) and `GspHttpHandler` (`/store`) with `O(log N)` single-quad prefix existence checks, blank-node standardization apart across writes, and bounded memory quotas.
2.  **RocksDB On-Disk Persistence, Lifecycle Safety, and Maintenance:** Enables `oxigraph/rocksdb` by default in [Cargo.toml](../../packages/oxigraph/rust/Cargo.toml) and [build.dart](../../packages/oxigraph/hook/build.dart) (with a `hooks.user_defines.oxigraph.rocksdb: false` pure-Rust build opt-out, unconditional C ABI stubs, `isRocksDbSupported`, and six desktop/server [rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml) targets). Adds asynchronous worker-isolate `OxigraphStore.open` (with bounded `maxOpenFiles`) and `OxigraphStore.openReadOnly` (with Rust RAII in-process canonical-path conflict protection), worker-isolate `close()` teardown, mode properties (`isPersistent`, `isReadOnly`, `isClosed`), RocksDB maintenance (`backup`, `flush`, `optimize`), a unified Read/Write/Exclusive concurrency coordinator, and categorized path-scrubbed `OxigraphStorageException` diagnostics.
3.  **Dataset and Single-Graph RDF 1.2 Loading, Bulk Loading, and Snapshot Export (`load*`, `bulkLoad*`, `dump*`):** Adds compile-time separated dataset (`N-Quads`, `TriG`) and single-graph (`N-Triples`, `Turtle` + `GspGraphTarget`) native Rust RDF 1.2 parsing and serialization. Provides two explicit loading tiers—cancellable MVCC transactional `load*` (for bounded atomic batches on memory or disk stores) and exclusive SST-staged atomic `bulkLoad*` (for larger-than-RAM RocksDB file loading with bounded batch cardinality and threads)—paired with stateless one-shot `dumpFile` / `dumpGraphFile` and `dumpBytes` / `dumpGraphBytes` snapshot exports.

### Impact, Cost, Risks, and Scope

*   **Audience and Impact:** Unblocks Dart services running on dedicated single-writer VMs, Kubernetes `StatefulSet` persistent volumes, desktop workstations, and developer CLI pipelines that process multi-graph RDF datasets larger than available RAM, while giving `SparqlHttpHandler` and `GspHttpHandler` a shared persistent storage engine.
*   **Key Risks (Detailed in `## Risks & Mitigations`):**
    *   *Bulk-load native memory and temporary `~1x` disk staging:* Bounded via `numThreads`, `maxMemoryMegabytes` (noting Oxigraph's ~1 KiB/quad batch heuristic), `maxTransactionalQuads`, and startup removal of `SIGKILL`-orphaned `bulk-*.sst` files.
    *   *RocksDB close latency, non-preemptible compaction, and file-descriptor limits:* Mitigated via worker-isolate `close()`, worker-completion permit ownership on `optimize`/`backup`/`flush`, and bounded `maxOpenFiles` (`256` default).
    *   *`openReadOnly` concurrent-writer undefined behavior and in-place `oxversion` upgrades:* Mitigated in-process via a Rust RAII canonical-path conflict registry, snapshot-only read execution, `backup()`-then-`openReadOnly()` operational guidance for cross-process readers, and distinct `incompatibleVersion` vs. `corrupted` error categories.
    *   *Host C++17 / `libclang` toolchain prerequisites, multi-target `rust-std` download, and Windows path limits:* Mitigated via Cargo artifact caching, OS prerequisite documentation (including Windows `LongPathsEnabled = 1`), and the `hooks.user_defines.oxigraph.rocksdb: false` pure-Rust opt-out.
*   **Resource and Dependency Cost:** Adds no Dart package dependencies to [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) and no Rust crate dependencies beyond activating `oxigraph`'s built-in `rocksdb` feature (`=0.5.13` pinned in [Cargo.lock](../../packages/oxigraph/rust/Cargo.lock)). Modifies no files in frozen `package:sparql` `0.4.0`.
*   **Verification Gates:**
    *   *Per-phase verification gates (note: on Linux hosts where `/tmp` is mounted `noexec`, `dlopen` rejects staged native code assets from `/tmp`, so `dart test` and `dart run` set `TMPDIR` to an executable workspace directory such as `.dart_tool/tmp`):*
        *   **Phase 1 (Build Hook, Six-Target Toolchain, FFI Kernel, Unified Concurrency & RocksDB Lifecycle):** `open` / `openReadOnly` / `close` durability across reopen, lock contention, canonical-path conflict rejection, `backup` / `flush` / `optimize`, `OxigraphStoreStateError` mode guards, path-scrubbed `OxigraphStorageException` categories, and `rocksdb: false` pure-Rust stub verification (`dart analyze --fatal-infos`, `dart doc`, `dart test`).
        *   **Phase 2 (`OxigraphStore implements GraphStore`):** Full `GraphStore` contract test matrix across both `memory()` and `open()` stores, 14/14 official W3C GSP conformance scripts ([manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest.ttl)), and shared `OxigraphStore` integration tests behind concurrent `SparqlHttpHandler` (`/sparql`) and `GspHttpHandler` (`/store`).
        *   **Phase 3 (Dataset & Single-Graph `load*`, `bulkLoad*`, and `dump*`):** Round-trip RDF 1.2 N-Quads, TriG, N-Triples, and Turtle tests (including triple terms, directional literals, cross-chunk blank-node co-references), `maxTransactionalQuads` / `maxResultBytes` quota tests, timeout/`close()` cancellation, and SST-staged atomic rollback tests leaving no partial quads or residual `bulk-*.sst` files.
        *   **Phase 4 (Examples, Release Metadata & Workspace Conformance Gate):** Runnable persistent SPARQL + GSP + bulk-loading example, `0.3.0` package metadata/documentation updates, and multi-package workspace verification.
    *   *Final release conformance gate:* 100% pass rate across all `packages/oxigraph` unit and persistence suites, 34/34 official W3C [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl) tests ([w3c_sparql_protocol_test.dart](../../packages/oxigraph/test/w3c_sparql_protocol_test.dart)), 14/14 official W3C [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest.ttl) scripts ([w3c_gsp_test.dart](../../packages/oxigraph/test/w3c_gsp_test.dart)) against `OxigraphStore` (`memory` and `open`), 100% regression pass rate across sibling workspace packages (`packages/rdf_dart`, `packages/sparql`), and zero errors, warnings, or infos under workspace-wide `dart analyze --fatal-infos`, `dart format --output=none --set-exit-if-changed .`, and `dart doc`.
*   **Timeline and Milestones:** Delivered as a single `package:oxigraph` `0.3.0` release across four sequential, independently buildable and testable implementation phases.

--------------------------------------------------------------------------------

## The Problem

Developers building persistent RDF storage services, CLI pipelines, or combined SPARQL + GSP endpoints with `package:oxigraph` (`0.2.0`) face four concrete architectural blockers:

1.  **Ephemeral In-Memory Storage Caps Dataset Size at Process RAM and Loses All State on Restart:**
    *   In `0.2.0`'s `packages/oxigraph/lib/src/oxigraph_base.dart` (superseded by [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart#L130-L165)), `OxigraphStore.memory()` stores every indexed quad inside process heap memory and discards the entire dataset on `close()` or process exit. Workloads spanning many named graphs or millions of quads must hold the entire dataset in RAM throughout process execution and reload everything on every startup.
    *   Enabling upstream `oxigraph`'s RocksDB backend directly exposes four operational failure modes in a Dart server process:
        *   In `0.2.0`'s `bindings.dart` and `oxigraph_base.dart` (superseded by `isLeaf: false` [bindings.dart](../../packages/oxigraph/lib/src/ffi/bindings.dart#L408-L409) and worker-isolate teardown in [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart#L997-L1022)), `oxi_store_free` was marked `isLeaf: true` and ran synchronously on the calling isolate during `close()`, stalling the Dart main isolate's event loop and blocking VM garbage-collection safepoints while RocksDB joined background threads and closed SSTables.
        *   Without `StoreOptions::with_max_open_files`, Oxigraph configures each RocksDB instance to consume `RLIMIT_NOFILE - 48` file descriptors (976 of 1,024 descriptors on default Linux containers), starving HTTP sockets or multi-store processes with `EMFILE` (`Too many open files`).
        *   Upstream `Store::open_read_only` ignores RocksDB's OS `LOCK` file and rejects `Store::start_transaction()`. Opening a directory via `open_read_only` while an active writer compacts SSTables causes undefined behavior and read failures, while routing read calls through `start_transaction()` fails on read-only handles.
        *   Upstream `Store::open` upgrades legacy on-disk `oxversion` formats irreversibly in place, preventing binary downgrades (`StorageError::Corruption("...too recent version...")`), while `open_read_only` fails on unmigrated or empty directories.

2.  **`OxigraphStore` Does Not Implement `GraphStore`, Blocking Unified `/sparql` + `/store` Endpoints and Quad-Store GSP Parity:**
    *   In `0.2.0`'s `oxigraph_base.dart` (superseded by [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart#L36-L41)), `OxigraphStore` implemented only `SparqlQueryExecutor` and `SparqlUpdateExecutor` for `SparqlHttpHandler`, whereas `GspHttpHandler` requires a `GraphStore` ([graph_store.dart](../../packages/sparql/lib/src/gsp/graph_store.dart#L60)). Applications cannot expose both `/sparql` and `/store` over one shared `OxigraphStore` dataset without implementing custom SPARQL Update translation wrappers that break atomic write-outcome detection (`201 Created` vs. `200 OK`/`204 No Content`), `O(log N)` `HEAD` probes, and blank-node isolation.
    *   Inside Oxigraph's storage engine, named graphs are recorded in a separate `graphs_cf` catalog column family in addition to the quad index column families (`gspo_cf`, etc.). Executing `DELETE DATA { GRAPH <g> { ... } }` or `DELETE WHERE { GRAPH <g> { ?s ?p ?o } }` via `/sparql` deletes the quads from `gspo_cf` without removing `<g>` from `graphs_cf`. Relying on `Store::contains_named_graph` for `GraphStore` existence leaves orphaned empty `graphs_cf` catalog entries returning `200 OK` on `/store` `GET` and `HEAD` in violation of `package:sparql`'s quad-store auto-pruning contract ([gsp_store_test.dart](../../packages/sparql/test/gsp_store_test.dart#L84-L155)).
    *   Serializing Dart `Graph` objects across FFI as N-Triples produces deterministic `_:b0`, `_:b1` blank-node labels per call; parsing those bytes in Rust without blank-node renaming merges unrelated blank nodes across consecutive `GraphStore.merge`, `put`, or `create` calls.

3.  **No Native RDF Loading or Snapshot Export API Forces High-Overhead Dart String / `Graph` Materialization:**
    *   In `0.2.0`, loading an N-Quads, TriG, Turtle, or N-Triples dataset requires either decoding the entire file into Dart `Graph` objects in VM heap memory or formatting multi-megabyte `INSERT DATA` SPARQL strings across FFI. Exporting a dataset requires executing `CONSTRUCT` (which outputs only a single graph, losing named-graph boundaries) within `maxResultBytes` (16 MiB).
    *   Native Rust loading spans two incompatible operational regimes that cannot share a single method contract:
        *   **MVCC transactional loading (`Store::start_transaction`)** works on both in-memory and persistent stores alongside concurrent readers, but buffers all uncommitted index entries in a RocksDB `WriteBatchWithIndex` (~1 KiB of C++ heap per quad) and lacks built-in cancellation in `Transaction::load_from_reader`.
        *   **SST-staged RocksDB bulk loading (`Store::bulk_loader`)** bypasses WAL and memtable amplification to load larger-than-RAM files on disk. However, in `oxigraph` `0.5.13` its unconfigured defaults spawn `available_parallelism()` background threads (`DEFAULT_BULK_LOAD_BATCH_SIZE` = 1,000,000 quads per batch on `load_ok_quads`, and ~2 GiB per parser/encoder thread pair on `parallel_load_from_file`), stage ~1x temporary `bulk-*.sst` files on disk prior to atomic `commit()`, require exclusive mutation access, and split blank-node (`_:b0`) co-references across byte-chunk boundaries when `oxrdfio`'s `parallel_load_from_file` is used.

4.  **Linux-Only Toolchain Pinning, Dual-Queue Concurrency Limits, and Missing Storage Error Taxonomy:**
    *   [rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml) currently lists only `targets = ["x86_64-unknown-linux-gnu"]`, causing `package:native_toolchain_rust` to fail before invoking Cargo on macOS (`aarch64-apple-darwin`, `x86_64-apple-darwin`), Windows (`x86_64-pc-windows-msvc`, `aarch64-pc-windows-msvc`), and Linux ARM64 (`aarch64-unknown-linux-gnu`). Consumers who only use `OxigraphStore.memory()` on machines without C++17 / `libclang` toolchains have no build-hook opt-out once `rocksdb` is enabled by default, and Dart `@Native` bindings fail at symbol lookup if disabled features omit C entry points.
    *   In `0.2.0`'s `oxigraph_base.dart` (superseded by [permit_coordinator.dart](../../packages/oxigraph/lib/src/permit_coordinator.dart) and [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart#L124)), `OxigraphStore` coordinated work with two separate `CancellablePermitQueue` instances (`_readPermits` and `_writePermits`), which cannot fence both readers and writers atomically when an exclusive operation (`bulkLoadFile`) must drain in-flight work without multi-queue deadlocks or partial-permit leaks on timeout or `close()`.
    *   Existing `SparqlEvaluationException` and `SparqlSyntaxException` types ([sparql_engine_exception.dart](../../packages/sparql/lib/src/sparql_engine_exception.dart)) describe SPARQL query and update failures; reusing them for RocksDB lock contention, existing backup directories, disk exhaustion, version skew, or malformed Turtle/N-Quads files mislabels storage and RDF data faults while risking raw host filesystem path leaks in RocksDB error strings.

--------------------------------------------------------------------------------

## Goals

*   **Implement `package:sparql` `0.4.0`'s Frozen `GraphStore` Contract on `OxigraphStore`:**
    *   Implement `GraphStore` (`head`, `get`, `put`, `merge`, `create`, `delete`) alongside `SparqlQueryExecutor` and `SparqlUpdateExecutor`, and re-export `GraphStore`, `GspGraphTarget` (+ subtypes), `GraphHeadInfo`, `GraphWriteOutcome`, `GraphDeleteOutcome`, and `GraphStoreException` (+ subtypes) from [oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart).
    *   Enforce quad-store named-graph existence (`>= 1` quad via an `O(log N)` prefix seek, returning `GraphHeadInfo(minimumProfile: null)` on `head`), purge empty named-graph catalog entries on `delete` and empty `put`, bound `get` by `maxGraphTriples` (1,000,000 default) and `maxResultBytes` (16 MiB default), standardize blank nodes apart across `put`/`merge`/`create`, and honor per-call `create(baseIri: ...)` while preserving `0.2.0` `?query`-bearing store `baseIri` compatibility.
*   **Enable RocksDB Persistence by Default with Six-Target Build Support, Pure-Rust Opt-Out, and Safe Lifecycle Management:**
    *   Enable `oxigraph/rocksdb` by default in [Cargo.toml](../../packages/oxigraph/rust/Cargo.toml) and [build.dart](../../packages/oxigraph/hook/build.dart), support `hooks.user_defines.oxigraph.rocksdb: false` in a consumer's root `pubspec.yaml` with unconditional C ABI stubs and `OxigraphStore.isRocksDbSupported`, and expand [rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml) across 64-bit Linux, macOS, and Windows (`x86_64` and `aarch64`).
    *   Add worker-isolate `OxigraphStore.open` (with bounded `maxOpenFiles` and startup removal of orphaned bulk staging files) and `OxigraphStore.openReadOnly` (with snapshot-only readers and a Rust RAII in-process canonical-path conflict registry), run `close()` teardown off the main isolate, expose `isPersistent`, `isReadOnly`, and `isClosed`, and add RocksDB maintenance methods (`backup`, `flush`, `optimize`) guarded by synchronous `OxigraphStoreStateError` (`closed`, `readOnly`, `notPersistent`).
    *   Replace dual permit queues with a unified Read/Write/Exclusive `PermitCoordinator`, modularize `lib/src/` and `rust/src/` around a single FFI lifecycle kernel, and throw path-scrubbed `OxigraphStorageException` (`implements SparqlException`) uniformly across all storage and file failures.
*   **Add Dataset and Single-Graph RDF 1.2 Loading, Bulk Loading, and Snapshot Export (`load*`, `bulkLoad*`, `dump*`):**
    *   Provide compile-time separated dataset formats (`RdfDatasetFormat`: `nquads`, `trig`) and single-graph formats (`RdfGraphFormat`: `ntriples`, `turtle` + required `GspGraphTarget`) with file-extension inference helpers across:
        *   Cancellable MVCC transactional `load`, `loadFile`, `loadGraph`, and `loadGraphFile` on writable memory and persistent stores, bounded by `maxTransactionalQuads` (500,000 default).
        *   Exclusive SST-staged atomic `bulkLoadFile` and `bulkLoadGraphFile` on writable persistent stores (`isPersistent && !isReadOnly`), preserving file-wide blank-node co-references with bounded `maxMemoryMegabytes` (256 MiB default) and `numThreads` (2 default) and unlinking staged SSTables on parse error, I/O error, timeout, or `close()`.
        *   Stateless one-shot `dumpFile` / `dumpGraphFile` (streaming to disk with atomic temp-file replacement) and `dumpBytes` / `dumpGraphBytes` (bounded by `maxResultBytes`) across `memory`, `open`, and `openReadOnly` stores.
*   **Pass All W3C SPARQL Protocol and W3C GSP Conformance Suites and Workspace Static Quality Gates:**
    *   Pass 34/34 W3C SPARQL Protocol tests, 14/14 W3C GSP conformance scripts against both `OxigraphStore.memory()` and `OxigraphStore.open(...)`, all persistence/concurrency/I/O fault-injection suites, and workspace-wide `dart analyze --fatal-infos`, `dart format --output=none --set-exit-if-changed .`, and `dart doc`.

--------------------------------------------------------------------------------

## Non-Goals

*   **Precompiled Native Binary Downloads in `hook/build.dart`:** `package:oxigraph` `0.3.0` compiles Rust and `oxrocksdb-sys` C++ from source during build-hook execution (requiring `rustup`, a C++17 compiler, and `clang` / `libclang` when `rocksdb` is enabled). Prebuilding and downloading signed platform binaries via `hook/build.dart` is deferred to a future release cycle.
*   **Multi-Instance Shared RocksDB Writes Over Network/FUSE Mounts or `Store::open_secondary`:** Running RocksDB over Cloud Run Google Cloud Storage (**GCS**) FUSE mounts or shared NFS volumes for concurrent writers, as well as RocksDB secondary follower instances (`Store::open_secondary`), are out of scope. Scale-to-zero Cloud Run mutable GSP storage belongs in a separate future pure-Dart GCS `GraphStore` package.
*   **Cross-Isolate `Stream<Uint8List> dump(...)` Cursors or Non-Atomic `.without_atomicity()` Bulk Loading:** Holding native RocksDB snapshot iterators open across asynchronous Dart stream pulls and non-atomic `BulkLoader::without_atomicity()` partial commits (requiring taint-marker files) are excluded in favor of stateless `dumpFile` / `dumpBytes` and SST-staged atomic `bulkLoadFile`.
*   **Separate Pure-Dart GCS or Local Filesystem `GraphStore` Packages:** Standalone pure-Dart `GraphStore` implementations backed by GCS objects or local N-Triples/Turtle directories remain separate future packages outside `package:oxigraph`.
*   **Changes to Frozen `package:sparql` `0.4.0` Interfaces or HTTP Server Handlers:** `SparqlHttpHandler`, `GspHttpHandler`, `GraphStore`, and `package:sparql` public barrels remain untouched at `0.4.0`.

--------------------------------------------------------------------------------

## Open Questions

*   None.

--------------------------------------------------------------------------------

## Critical User Journeys (CUJs)

### CUJ 1: Unified Persistent `OxigraphStore` Backing Both `/sparql` and `/store`

*   **Given**: An `OxigraphStore` opened via `await OxigraphStore.open(dbDir, baseIri: Iri.parse('https://example.org/sparql'))` and passed to both `SparqlHttpHandler(endpointIri: Iri.parse('https://example.org/sparql'), queryExecutor: store, updateExecutor: store)` and `GspHttpHandler(storeIri: Iri.parse('https://example.org/store'), store: store)`.
*   **When**:
    1.  A client sends `POST /store` (`Content-Type: text/turtle`) with a non-empty graph containing blank node `_:b0`.
    2.  A second client sends `POST /store/<minted-id>` (`merge`) containing another `_:b0`, probes `HEAD /store/<minted-id>`, and queries `SELECT (COUNT(*) AS ?c) WHERE { GRAPH <https://example.org/store/<minted-id>> { ?s ?p ?o } }` via `GET /sparql`.
    3.  A client deletes all triples in `<minted-id>` via `POST /sparql` (`DELETE WHERE`) and immediately probes `HEAD /store/<minted-id>`.
    4.  The server restarts (`await store.close()` followed by `await OxigraphStore.open(dbDir)`).
*   **Then**:
    1.  `GspHttpHandler` passes `baseIri: https://example.org/store` to `store.create(...)`, returning `201 Created` with `Location: https://example.org/store/<minted-id>` instead of `/sparql/<minted-id>`.
    2.  `merge` renames incoming blank nodes so both `_:b0` nodes remain distinct (`?c == 2`), and `HEAD` probes `OxigraphStore.head()` (`O(log N)` single-quad prefix seek returning `GraphHeadInfo(minimumProfile: null)`), with `GspHttpHandler` falling back to `store.get()` for RDF 1.2 `version=` negotiation parity and returning `200 OK` with an empty body.
    3.  `HEAD /store/<minted-id>` returns `404 Not Found` because no quads remain in `<minted-id>`.
    4.  `close()` frees the RocksDB handle on a worker isolate without stalling the event loop, and persisted quads remain queryable after reopen.

### CUJ 2: Larger-Than-RAM RocksDB Bulk Loading via `bulkLoadFile` with Bounded Batch Memory and Atomic Rollback

*   **Given**: A persistent writable store opened via `await OxigraphStore.open(dbDir)` on a container with limited RAM and free disk space (`>= 2x` input dataset size) alongside concurrent background `query` readers.
*   **When**:
    1.  The application calls `await store.bulkLoadFile(validNQuadsPath, format: RdfDatasetFormat.nquads)` on a multi-gigabyte N-Quads dump containing cross-file blank-node co-references (`_:person1` appearing at line 10 and line 5,000,000).
    2.  The application subsequently calls `await store.bulkLoadFile(corruptTriGPath)` on a file with a syntax error near EOF (or a deadline `timeout` expires mid-load).
*   **Then**:
    1.  `PermitCoordinator` drains in-flight readers and writers before granting `exclusiveBarrier`, streams a single cancellable buffered RDF parser into `BulkLoader` with bounded memory and threads (preserving `_:person1` identity across the entire file), atomically links the staged SSTable files on commit, and resumes concurrent reads.
    2.  `bulkLoadFile` aborts, unlinks all staged `bulk-*.sst` files without committing any quad from `corruptTriGPath`, releases the `exclusiveBarrier` permit, and throws a coordinate-only `FormatException` (or `SparqlEngineTimeoutException`) leaving the dataset from step 1 intact.

### CUJ 3: Live Backup, Read-Only Snapshot Inspection (`openReadOnly`), and Categorized Storage Diagnostics

*   **Given**: A live writer `rwStore` opened at `/data/primary` via `await OxigraphStore.open('/data/primary')`.
*   **When**:
    1.  In-process code attempts `await OxigraphStore.openReadOnly('/data/primary')` directly against the active writer path (or a second process attempts `OxigraphStore.open('/data/primary')`).
    2.  The operator creates a live snapshot via `await rwStore.backup('/data/snapshots/2026-12-08')` and opens `roStore = await OxigraphStore.openReadOnly('/data/snapshots/2026-12-08')` to run `query`, `get`, `head`, and `dumpFile`.
    3.  A caller invokes `roStore.update(...)`, `roStore.put(...)`, or `roStore.flush()`.
*   **Then**:
    1.  The Rust RAII canonical-path conflict check (in-process) or RocksDB OS `LOCK` check (cross-process on `open`) rejects the conflicting open with a path-scrubbed `OxigraphStorageException` (`category: OxigraphStorageErrorCategory.lockHeld`, containing no raw `/data/primary` path text).
    2.  `roStore` executes `query`, `get`, `head`, and `dumpFile` using snapshot readers without opening transactions.
    3.  Write and maintenance methods on `roStore` (`isReadOnly == true`) throw synchronous `OxigraphStoreStateError` with `reason: OxigraphStoreStateReason.readOnly`.

### CUJ 4: Transactional Dataset & Single-Graph `load` / `loadFile` and Stateless `dumpFile` / `dumpBytes`

*   **Given**: Either an `OxigraphStore.memory()` store (for example, loading a read-only dataset at container startup) or a persistent `OxigraphStore.open(dbDir)` store serving live MVCC read queries.
*   **When**:
    1.  A caller loads a 50,000-triple Turtle file into named graph `https://example.org/graphs/catalog` via `await store.loadGraphFile(ttlPath, target: GspNamedGraphTarget(catalogIri))`.
    2.  A caller attempts to load a 2,000,000-quad N-Quads file via transactional `store.loadFile` exceeding `maxTransactionalQuads` (500,000).
    3.  A caller exports the full dataset to disk via `await store.dumpFile(outNqPath, format: RdfDatasetFormat.nquads)` and exports the single named graph in memory via `await store.dumpGraphBytes(target: GspNamedGraphTarget(catalogIri), format: RdfGraphFormat.turtle)`.
*   **Then**:
    1.  Concurrent `query` calls keep running against their prior MVCC snapshot until the Turtle transaction commits atomically into `<https://example.org/graphs/catalog>`.
    2.  `loadFile` aborts and rolls back the uncommitted transaction with `SparqlEngineQuotaException(limitName: 'maxTransactionalQuads', observed: null)` (`load*` API docs direct larger-than-RAM dataset loads to `bulkLoadFile` on a persistent store).
    3.  `dumpFile` streams the dataset snapshot directly from Rust to disk without `maxResultBytes` truncation (deleting its temporary file on cancellation or I/O failure), while `dumpGraphBytes` returns the serialized UTF-8 Turtle `Uint8List` within `maxResultBytes`.

### CUJ 5: Pure-Rust Build Opt-Out (`rocksdb: false`) and Fail-Fast Ephemeral Mode Guards

*   **Given**: Two consumer setups—(1) a default build (`OxigraphStore.isRocksDbSupported == true`) creating an ephemeral store via `final mem = OxigraphStore.memory()`, and (2) a minimal CI or developer workspace without C++17 / `libclang` configured with `hooks.user_defines.oxigraph.rocksdb: false` in its root `pubspec.yaml` (`OxigraphStore.isRocksDbSupported == false`).
*   **When**: Setup (1) calls `mem.flush()`, `mem.backup(dir)`, `mem.optimize()`, or `mem.bulkLoadFile(path)` on `OxigraphStore.memory()`; and Setup (2) runs `OxigraphStore.memory()` queries, GSP calls, loads, and dumps and then attempts `await OxigraphStore.open(dir)`.
*   **Then**: Setup (1) throws a synchronous `OxigraphStoreStateError` (`notPersistent`) immediately rather than silently succeeding and masking a non-durable configuration; Setup (2) compiles pure Rust without invoking `oxrocksdb-sys`, resolves all `@Native` C ABI symbols without missing-symbol errors, passes all in-memory SPARQL, GSP, `load*`, and `dump*` operations, and throws `UnsupportedError` when `OxigraphStore.open` or `OxigraphStore.openReadOnly` is called.

--------------------------------------------------------------------------------

## Technical Plan

### 1. Package Topology, Internal Module Decomposition, and Single-Barrel `{@canonicalFor}` Ownership

`package:oxigraph` (`0.3.0`) retains its single public barrel ([oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart)) with no added Dart or Rust dependencies, while splitting its `0.2.0` single-file Dart implementation (`packages/oxigraph/lib/src/oxigraph_base.dart`) into [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart), [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart), [permit_coordinator.dart](../../packages/oxigraph/lib/src/permit_coordinator.dart), [storage_exception.dart](../../packages/oxigraph/lib/src/storage_exception.dart), and [rdf_io_format.dart](../../packages/oxigraph/lib/src/rdf_io_format.dart), and splitting its single-file Rust bridge ([lib.rs](../../packages/oxigraph/rust/src/lib.rs)) across [ffi_buffer.rs](../../packages/oxigraph/rust/src/ffi_buffer.rs), [storage.rs](../../packages/oxigraph/rust/src/storage.rs), [sparql.rs](../../packages/oxigraph/rust/src/sparql.rs), [gsp.rs](../../packages/oxigraph/rust/src/gsp.rs), and [io.rs](../../packages/oxigraph/rust/src/io.rs). Concentrating the `Finalizable` native handle, `NativeFinalizer`, in-flight reference tracking, active cancellation-token set, and top-level `Isolate.run` dispatchers inside one internal kernel module prevents pointer-lifetime and VM closure-capture bugs across SPARQL, GSP, bulk I/O, and RocksDB maintenance paths.

```mermaid
flowchart TD
    Barrel["lib/oxigraph.dart (Single Public Barrel)"] --> StoreFacade["lib/src/oxigraph_store.dart (Public OxigraphStore API & Preconditions)"]
    Barrel --> Formats["lib/src/rdf_io_format.dart (RdfDatasetFormat, RdfGraphFormat)"]
    Barrel --> StorageEx["lib/src/storage_exception.dart (OxigraphStorageException, OxigraphStoreStateError)"]
    Barrel --> SparqlReexport["package:sparql/sparql.dart (SPARQL + GraphStore Contracts & Exceptions)"]

    StoreFacade --> Kernel["lib/src/store_kernel.dart (Finalizable Handle, Token & Isolate Dispatch)"]
    StoreFacade --> Formats
    StoreFacade --> StorageEx

    Kernel --> Permits["lib/src/permit_coordinator.dart (SharedRead / SerializedWrite / ExclusiveBarrier)"]
    Kernel --> Bindings["lib/src/ffi/bindings.dart (@Native C ABI Declarations)"]

    Hook["hook/build.dart (userDefines['rocksdb'] -> RustBuilder)"] --> RustLib["rust/src/lib.rs (extern C Entry Points & catch_unwind Boundary)"]
    Bindings -. "dart:ffi C ABI" .-> RustLib

    RustLib --> RustBuf["rust/src/ffi_buffer.rs (OxiStoreHandle RAII, OxiBuffer, BoundedVecWriter, Slice Helpers)"]
    RustLib --> RustStorage["rust/src/storage.rs (Open, ReadOnly, Canonical Path Registry, Backup/Flush/Optimize, Error Mapper)"]
    RustLib --> RustSparql["rust/src/sparql.rs (Query & Transactional Update Evaluators)"]
    RustLib --> RustGsp["rust/src/gsp.rs (Prefix-Seek Head/Get & Transactional Put/Merge/Create/Delete)"]
    RustLib --> RustIo["rust/src/io.rs (Cancellable Load, BulkLoader SST Staging, Atomic Temp-Rename Dump)"]
```

#### Public Barrel Exports and `{@canonicalFor}` Compliance

Because [dartdoc_options.yaml](../../packages/oxigraph/dartdoc_options.yaml) promotes `broken-link`, `missing-from-search-index`, `orphaned-file`, and `unresolved-doc-reference` to fatal errors (and `dart analyze --fatal-infos` treats unused imports as fatal), [oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart) declares explicit per-symbol `{@canonicalFor}` tags and matching `[Symbol]` library doc-comment references incrementally in each phase for every package-owned public symbol while re-exporting `package:sparql/sparql.dart` SPARQL and GSP contracts:

| Category | Symbols Exported by `package:oxigraph/oxigraph.dart` | `{@canonicalFor}` Owner |
| :--- | :--- | :--- |
| Store & Formats *(Owned by `package:oxigraph`)* | `OxigraphStore`, `RdfDatasetFormat`, `RdfGraphFormat` | `oxigraph.dart` (`{@canonicalFor oxigraph_store.OxigraphStore}`, `{@canonicalFor rdf_io_format.RdfDatasetFormat}`, `{@canonicalFor rdf_io_format.RdfGraphFormat}`) |
| Storage & State Errors *(Owned by `package:oxigraph`)* | `OxigraphStorageException`, `OxigraphStorageErrorCategory`, `OxigraphStoreStateError`, `OxigraphStoreStateReason` | `oxigraph.dart` (`{@canonicalFor storage_exception.OxigraphStorageException}`, `{@canonicalFor storage_exception.OxigraphStorageErrorCategory}`, `{@canonicalFor storage_exception.OxigraphStoreStateError}`, `{@canonicalFor storage_exception.OxigraphStoreStateReason}`) |
| SPARQL Contracts & Engine Exceptions *(Re-exported from `package:sparql`)* | `SparqlQueryExecutor`, `SparqlUpdateExecutor`, `SparqlQueryDataset`, `SparqlUpdateDataset`, `SparqlQueryResult`, `SparqlResultsDocument`, `SparqlSelectResults`, `SparqlSolution`, `SparqlAskResult`, `SparqlGraphResult`, `SparqlException`, `SparqlEngineException` (+ 6 subtypes) | `package:sparql/sparql.dart` *(no duplicate `@canonicalFor` in `oxigraph.dart`)* |
| GSP Contracts & Exceptions *(Re-exported from `package:sparql`)* | `GraphStore`, `GspGraphTarget`, `GspDefaultGraphTarget`, `GspNamedGraphTarget`, `GraphHeadInfo`, `GraphWriteOutcome`, `GraphDeleteOutcome`, `GraphStoreException` (+ 5 subtypes) | `package:sparql/sparql.dart` *(no duplicate `@canonicalFor` in `oxigraph.dart`)* |

--------------------------------------------------------------------------------

### 2. Build Hook (`hook/build.dart`), Cargo Feature Forwarding, Six-Target Toolchain, and Unconditional C ABI

1.  **Crate-Level `rocksdb` Feature Forwarding ([Cargo.toml](../../packages/oxigraph/rust/Cargo.toml)):**
    *   `RustBuilder` in `package:native_toolchain_rust` (`^1.1.1`) passes `--no-default-features` and `--features` to the wrapper crate `oxigraph_dart_ffi`, not to transitive dependencies.
    *   `Cargo.toml` keeps `rdf-12` unconditional on `oxigraph` and declares crate-level feature forwarding:
        ```toml
        [package]
        name = "oxigraph_dart_ffi"
        version = "0.3.0"
        edition = "2024"
        publish = false

        [lib]
        crate-type = ["staticlib", "cdylib"]

        [features]
        default = ["rocksdb"]
        rocksdb = ["oxigraph/rocksdb"]

        [dependencies]
        oxigraph = { version = "=0.5.13", default-features = false, features = ["rdf-12"] }
        ```
2.  **User-Defines Feature Toggle ([build.dart](../../packages/oxigraph/hook/build.dart)):**
    *   `hook/build.dart` reads `hooks.user_defines.oxigraph.rocksdb` (`true` by default when omitted, `true` / `'true'` -> `enableDefaultFeatures: true`, `false` / `'false'` -> `enableDefaultFeatures: false`, throwing `ArgumentError.value` on any other value) and passes `enableDefaultFeatures` to `RustBuilder` using only non-`@experimental` API parameters.
    *   Consumers opting into pure-Rust in-memory builds declare the setting in their root application or workspace `pubspec.yaml`:
        ```yaml
        hooks:
          user_defines:
            oxigraph:
              rocksdb: false
        ```
    *   Default `rocksdb: true` builds require `rustup`, a host C++17 compiler, and `clang` / `libclang` (`LIBCLANG_PATH` when non-standard) on Linux (`build-essential`, `clang`, `libclang-dev`), macOS (Xcode Command Line Tools), and Windows (Visual Studio C++ Build Tools + LLVM, with Windows Long Paths `LongPathsEnabled = 1` or a short workspace path).
3.  **Six-Target Desktop/Server Toolchain ([rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml)):**
    *   Expands `targets` to all six supported 64-bit desktop and server targets so `native_toolchain_rust` target validation succeeds across platforms: `["x86_64-unknown-linux-gnu", "aarch64-unknown-linux-gnu", "x86_64-apple-darwin", "aarch64-apple-darwin", "x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc"]`.
4.  **Unconditional `@Native` Symbol Table Parity:**
    *   Every persistence and maintenance C ABI entry point remains exported under `#[cfg(not(feature = "rocksdb"))]`, returning a dedicated unsupported-feature status mapped in Dart to `UnsupportedError`.
    *   Exposes `static bool get OxigraphStore.isRocksDbSupported` backed by a leaf C ABI query returning whether `feature = "rocksdb"` was compiled in.

--------------------------------------------------------------------------------

### 3. Unified Read / Write / Exclusive Concurrency Coordinator (`PermitCoordinator`)

`packages/oxigraph/lib/src/cancellable_permit_queue.dart` is replaced by [permit_coordinator.dart](../../packages/oxigraph/lib/src/permit_coordinator.dart), coordinating all worker-isolate dispatches through one FIFO queue so MVCC reads, serialized transactions, and exclusive RocksDB SSTable bulk loads run without multi-queue deadlocks, head-of-line MVCC starvation, or partial-permit leaks.

| Permit Mode | Concurrency & Queue Scanning Rule | Operations Using Mode |
| :--- | :--- | :--- |
| `PermitMode.sharedRead` | Up to `maxConcurrentQueries` (`1..N`, default `8`) active readers. Allowed **concurrently** with `1` active `serializedWrite` (relying on Oxigraph MVCC snapshots) and granted ahead of any queued non-barrier `serializedWrite` waiter, stopping only at the first queued `exclusiveBarrier` fence. | `query`, `select`, `ask`, `construct`, `describe`, `length`, `get`, `head`, `dumpBytes`, `dumpFile`, `dumpGraphBytes`, `dumpGraphFile` |
| `PermitMode.serializedWrite` | At most `1` active writer at a time. Allowed **concurrently** with active `sharedRead` calls and granted ahead of any queued `sharedRead` waiters when no writer is active, stopping only at the first queued `exclusiveBarrier` fence. | `update`, `put`, `merge`, `create`, `delete`, `load`, `loadFile`, `loadGraph`, `loadGraphFile`, `backup`, `flush`, `optimize` |
| `PermitMode.exclusiveBarrier` | At most `1` active operation with **no** concurrent `sharedRead` or `serializedWrite` calls. While queued, acts as a FIFO fence blocking new grants behind it so continuous read traffic cannot starve `bulkLoadFile`. | `bulkLoadFile`, `bulkLoadGraphFile` |

```mermaid
stateDiagram-v2
    [*] --> Idle: zero active reads, writes, or exclusive loads
    Idle --> MvccActive: sharedRead (1..N) and/or serializedWrite (0..1)
    MvccActive --> MvccActive: release grants compatible waiters ahead of first exclusiveBarrier
    MvccActive --> DrainingForExclusive: exclusiveBarrier arrives and fences subsequent waiters
    DrainingForExclusive --> ExclusiveActive: last active read and write finishes
    DrainingForExclusive --> MvccActive: exclusiveBarrier times out; O(1) unlink wakes fenced waiters
    Idle --> ExclusiveActive: exclusiveBarrier granted immediately
    ExclusiveActive --> Idle: release when queue empty
    ExclusiveActive --> MvccActive: release wakes compatible queued read/write batch
```

#### Atomic Unwind, Worker-Completion Permit Ownership, and Post-`await` Invariants

1.  **Non-Fenced MVCC Scanning & `O(1)` Barrier Timeout Unwind:** Permit acquisition and release scan the waiter queue in FIFO order **up to (and stopping at) the first `PermitMode.exclusiveBarrier` entry**, granting every compatible `sharedRead` and `serializedWrite` waiter ahead of that fence. If a queued `exclusiveBarrier` waiter's deadline expires while waiting for active operations to drain, it unlinks in `O(1)`, rejects with `SparqlEngineTimeoutException`, and immediately wakes compatible waiters behind it.
2.  **Synchronous Post-`await` Re-Verification:** After awaiting a permit, `StoreKernel` synchronously re-checks store closure (throwing `OxigraphStoreStateError(OxigraphStoreStateReason.closed, ...)` and releasing the permit immediately) and remaining wall-clock timeout budget (`SparqlEngineTimeoutException`) before incrementing the in-flight counter or reading the native handle address.
3.  **Worker-Completion Permit Ownership and `cancellable` vs. Non-Cancellable Deadlines:** Once a worker isolate is spawned, **both the in-flight handle reference count and the acquired `PermitMode` remain held until the worker isolate `Future` completes** (`isolateFuture.whenComplete(...)`). On `cancellable: true` calls (`query`, `update`, `get`, `put`, `merge`, `create`, `delete`, `load*`, `bulkLoad*`, `dump*`), deadline expiry signals `OxiCancelToken` and awaits `isolateFuture` so commit linearizability and Rust-side `bulk-*.sst` / `.oxitmp-*` cleanup complete before the caller's `Future` settles. On `cancellable: false` calls (`length`, `head`, `backup`, `flush`, `optimize`), deadline expiry detaches the caller's `Future` early with `SparqlEngineTimeoutException` while `isolateFuture.whenComplete(...)` prevents `close()` or `bulkLoadFile` (`exclusiveBarrier`) from entering native RocksDB until the background C++ thread returns.

--------------------------------------------------------------------------------

### 4. RocksDB Lifecycle (`open`, `openReadOnly`, Worker-Isolate `close`), Rust RAII Path Registry, and Maintenance

#### Store Construction, Configuration Quotas, and Mode Properties

```dart
final class OxigraphStore
    implements Finalizable, SparqlQueryExecutor, SparqlUpdateExecutor, GraphStore {
  static const int defaultMaxResultBytes = 16 * 1024 * 1024; // 16 MiB
  static const int defaultMaxGraphTriples = 1000000;        // 1,000,000 triples
  static const int defaultMaxConcurrentQueries = 8;
  static const int defaultMaxOpenFiles = 256;               // minimum 48
  static const int defaultMaxTransactionalQuads = 500000;   // 500,000 quads
  static const int defaultBulkLoadMaxMemoryMegabytes = 256; // minimum 16
  static const int defaultBulkLoadThreads = 2;              // minimum 1

  static bool get isRocksDbSupported;

  final Iri? baseIri;
  final int maxResultBytes;
  final int maxGraphTriples;
  final int maxConcurrentQueries;
  final int maxTransactionalQuads;

  final bool isPersistent;
  final bool isReadOnly;
  bool get isClosed;

  factory OxigraphStore.memory({
    Iri? baseIri,
    int maxResultBytes = defaultMaxResultBytes,
    int maxGraphTriples = defaultMaxGraphTriples,
    int maxConcurrentQueries = defaultMaxConcurrentQueries,
    int maxTransactionalQuads = defaultMaxTransactionalQuads,
  });

  static Future<OxigraphStore> open(
    String path, {
    Iri? baseIri,
    int maxResultBytes = defaultMaxResultBytes,
    int maxGraphTriples = defaultMaxGraphTriples,
    int maxConcurrentQueries = defaultMaxConcurrentQueries,
    int maxOpenFiles = defaultMaxOpenFiles,
    int maxTransactionalQuads = defaultMaxTransactionalQuads,
    Duration? timeout,
  });

  static Future<OxigraphStore> openReadOnly(
    String path, {
    Iri? baseIri,
    int maxResultBytes = defaultMaxResultBytes,
    int maxGraphTriples = defaultMaxGraphTriples,
    int maxConcurrentQueries = defaultMaxConcurrentQueries,
    Duration? timeout,
  });

  Future<void> backup(String targetDirectoryPath, {Duration? timeout});
  Future<void> flush({Duration? timeout});
  Future<void> optimize({Duration? timeout});
  @override
  Future<void> close();
}
```

#### Lifecycle Invariants and Operational Safeguards

1.  **Non-`async` Outer Wrappers, Synchronous Preconditions, and Path-Free Validation:**
    *   `open`, `openReadOnly`, `backup`, `flush`, and `optimize` (along with all `GraphStore` and `load*`/`bulkLoad*`/`dump*` methods) are **non-`async` outer wrappers** so synchronous precondition errors are thrown immediately at the call site rather than captured into rejected `Future`s.
    *   Quota ranges (`maxResultBytes > 0`, `maxGraphTriples > 0`, `maxConcurrentQueries > 0`, `maxTransactionalQuads > 0`, `maxOpenFiles >= 48` clamped to `0x7fffffff` for 32-bit FFI marshaling), `baseIri` (`isAbsoluteIri && !hasUserInfo` and no `#fragment`), `timeout` (`> Duration.zero`), and filesystem path strings are validated synchronously before spawning any isolate.
    *   Path validation rejects empty or whitespace-only strings (`path.trim().isEmpty`), NUL (`0x00`) code units, and unpaired UTF-16 surrogates with a path-free `ArgumentError` (never echoing raw `path` into `ArgumentError.invalidValue` or `message`), while forwarding the untrimmed `path` string unchanged to the OS.
    *   If `!isRocksDbSupported`, `open` and `openReadOnly` throw `UnsupportedError` synchronously.
    *   At construction, `OxigraphStore` precomputes a `?query`-stripped `Iri?` (`_queryStrippedBaseIri`) from `baseIri`, forwards `_queryStrippedBaseIri` uniformly to `query`, `update`, `load*`, `bulkLoad*`, and Tier-2 `create` fallback (so endpoint query tokens such as `?apikey=...` on `this.baseIri` never enter resolved relative `<>` / `<#frag>` IRIs or persisted quads), and derives `redactedTarget` (`'oxigraph://memory'` on `memory()`, `'oxigraph://disk'` on `open*` when `baseIri == null`, or the sanitized `?query`-stripped `baseIri` excerpt) so raw host directory paths never appear in `SparqlEngineException.redactedTarget` or `OxigraphStorageException.redactedTarget`.
2.  **Rust RAII In-Process Canonical-Path Conflict Registry and `open*` Timeout Cleanup:**
    *   Because upstream `Store::open_read_only` ignores RocksDB's OS `LOCK` file and triggers undefined behavior if an active writer compacts SSTables in the same directory, [storage.rs](../../packages/oxigraph/rust/src/storage.rs) maintains a process-wide `Mutex<HashMap<PathBuf, OpenMode>>` (`ReadWrite` vs. `ReadOnly(usize)`) resolved via `std::fs::canonicalize` on the worker isolate (routing all OS errors through Rust's path-scrubbed error classifier without main-isolate `*Sync` syscalls or `dart:io` `FileSystemException` leaks).
    *   The registered `Option<PathBuf>` is stored inside `OxiStoreHandle` so `Drop for OxiStoreHandle` drops `Store` *first* and unregisters/decrements the canonical path *second*—cleaning up entries identically under explicit `close()`, `NativeFinalizer` garbage collection, and timed-out opens.
    *   An active `ReadWrite` entry rejects concurrent in-process `open` or `openReadOnly` calls on the same canonical path with `OxigraphStorageException(category: OxigraphStorageErrorCategory.lockHeld)` (and `backup` rejects active canonical store paths with `alreadyExists`). An active `ReadOnly(n)` entry allows additional `openReadOnly` handles on the same snapshot directory while rejecting in-process `open` (`ReadWrite`) with `lockHeld`.
    *   If `open` or `openReadOnly` exceeds `{Duration? timeout}` while the non-cancellable C++ open call is still running, the caller's `Future` rejects with `SparqlEngineTimeoutException` while a `.then(...)` continuation on the background open isolate `Future` immediately dispatches worker-isolate `oxi_store_free` if a non-null handle is produced—holding `OPEN_PATHS` and RocksDB's OS `LOCK` until the background C++ open and close calls finish (callers should back off before retrying `open(path)` or deleting `path`).
    *   Cross-process writer-vs.-writer contention on `open` is enforced by RocksDB's OS `LOCK` file (`lockHeld`). Because RocksDB's `open_read_only` does not check `LOCK` across separate OS processes (and probing POSIX `fcntl` locks from `openReadOnly` would release in-process writer locks on descriptor close), `openReadOnly` conflict checks are **in-process only**; cross-process `openReadOnly` callers must target immutable `backup()` directories or offline stores.
3.  **Bounded File Descriptors, Recursive Parent Creation, and Startup Orphaned `bulk-*.sst` Cleanup:**
    *   `OxigraphStore.open` recursively creates missing ancestor directories (`std::fs::create_dir_all`, unlike `backup` and `dumpFile` which require the parent directory to exist) and configures `StoreOptions::default().with_max_open_files(...)` (`256` default) instead of `RLIMIT_NOFILE - 48`. Because upstream `oxigraph` `0.5.13` `Store::open_read_only` does not accept `StoreOptions`, `openReadOnly` retains RocksDB's `RLIMIT_NOFILE - 48` descriptor behavior; operators co-hosting `openReadOnly` snapshots with live writers or HTTP servers should raise `RLIMIT_NOFILE` (`ulimit -n >= 4096`) or close snapshot handles promptly.
    *   Immediately after acquiring RocksDB's exclusive `LOCK` file, `open` inspects direct regular-file entries (`file_type().is_file()`, without following symlinks) in the database directory and removes any `SIGKILL`-orphaned bulk-loader staging files matching `bulk-<non_empty_ascii_digits>.sst` on a best-effort basis, leaving RocksDB's numeric `<000123>.sst` table files untouched.
4.  **Snapshot-Only Read Paths on `openReadOnly` and Worker-Isolate `close()`:**
    *   Every read FFI entry point (`query`, `length`, `head`, `get`, `dumpBytes`, `dumpFile`, `dumpGraphBytes`, `dumpGraphFile`) uses `Store` snapshot readers and never opens a `Transaction`, remaining compatible with `openReadOnly` (`Store::len()` performs a non-cancellable `O(N)` RocksDB key scan across `dspo_cf` and `gspo_cf`).
    *   In [bindings.dart](../../packages/oxigraph/lib/src/ffi/bindings.dart), `oxi_store_free` uses `isLeaf: false`. Explicit `close()` marks the store closed, rejects queued waiters and cancels active tokens with `OxigraphStoreStateError(OxigraphStoreStateReason.closed, ...)`, waits for all in-flight worker isolates to finish, detaches `NativeFinalizer`, and runs `oxi_store_free` on a worker isolate so `rocksdb_close` never stalls the main isolate or Dart VM GC safepoints (`NativeFinalizer` remains a leak-prevention fallback that invokes `oxi_store_free` directly on the VM finalizer thread only if a store is garbage-collected without calling `await store.close()`).
5.  **Typed `OxigraphStoreStateError` Mode Guards and Operational Guidance:**
    *   `final class OxigraphStoreStateError extends StateError` carries `final OxigraphStoreStateReason reason` (`enum OxigraphStoreStateReason { closed, readOnly, notPersistent }`), remaining `isA<StateError>()` while distinguishing shutdown drains from read-only or ephemeral mode violations across all four closed-store rejection sites (synchronous `_checkOpen()`, `PermitCoordinator.close()`, post-`await` closure re-check, and in-flight close cancellation).
    *   Precondition precedence checks `isClosed` (`closed`) **first**, then `!isPersistent` (`notPersistent` on `backup`, `flush`, `optimize`, `bulkLoadFile`, `bulkLoadGraphFile`), then `isReadOnly` (`readOnly` on all write, load, bulk-load, and maintenance methods).
    *   Package documentation instructs operators to: (a) take a `backup()` or `dumpFile()` snapshot prior to opening existing directories after upgrading `package:oxigraph` (because `Store::open` upgrades `oxversion` irreversibly in place), (b) pass `updateExecutor: null` to `SparqlHttpHandler` (which rejects `POST` `application/sparql-update` with `415 Unsupported Media Type` and form `update=` with `400 Bad Request` instead of `503`) and filter `PUT`/`POST`/`DELETE` with `405 Method Not Allowed` in front of `GspHttpHandler` when serving an `openReadOnly` store, and (c) run `optimize()` during maintenance windows without short request timeouts because C++ sequentially compacts all 11 RocksDB column families (minutes to hours on large datasets) and holds `PermitMode.serializedWrite` until compaction exits even if `timeout` detaches the caller's `Future` early.

--------------------------------------------------------------------------------

### 5. `OxigraphStore implements GraphStore` (Quad-Store Existence, Blank-Node Isolation, Quotas, and `create` Minting)

All six `GraphStore` methods on `OxigraphStore` are non-`async` outer wrappers enforcing synchronous preconditions. Write methods (`put`, `merge`, `create`) check `graph.length <= maxGraphTriples` (`O(1)`, returning a rejected `Future` with `SparqlEngineQuotaException(limitName: 'maxGraphTriples', maxAllowed: maxGraphTriples, observed: graph.length, ...)` on overflow before copying triples), synchronously snapshot `graph.triples.toList(growable: false)` on the calling isolate to isolate against subsequent caller mutations, and stream UTF-8 N-Triples serialization through a chunked UTF-8 conversion sink (`BytesBuilder(copy: false)`) on the worker isolate after acquiring `PermitMode.serializedWrite` (avoiding intermediate monolithic Dart `String` allocations).

| `GraphStore` Method | Permit Mode | Oxigraph Execution & Quad-Store Semantics |
| :--- | :--- | :--- |
| `head(target, {timeout})` | `sharedRead` | Returns `const GraphHeadInfo(minimumProfile: null)` for `GspDefaultGraphTarget` (default graph always exists). For `GspNamedGraphTarget(iri)`, performs an `O(log N)` single-quad prefix seek on `gspo_cf`, returning `const GraphHeadInfo(minimumProfile: null)` if at least one quad exists or `null` otherwise (ignoring empty `graphs_cf` catalog entries). |
| `get(target, {timeout})` | `sharedRead` | Streams quads for `target` from a store snapshot with cooperative cancellation, enforcing `maxGraphTriples` (`SparqlEngineQuotaException(limitName: 'maxGraphTriples')`) and `maxResultBytes` (`SparqlEngineQuotaException(limitName: 'maxResultBytes')`, shared with `construct`/`describe` for internal FFI N-Triples transfer—~100,000 typical triples at the 16 MiB default; callers reading single graphs above ~100,000 triples should raise `maxResultBytes` proportionally). Returns `null` when `target` is named and empty; returns an empty unmodifiable `Graph` when `target` is `defaultGraph` and empty; otherwise decodes N-Triples on the worker isolate into an `UnmodifiableGraphView`. |
| `put(target, graph, {timeout})` | `serializedWrite` | Enforces `graph.length <= maxGraphTriples`, snapshots `List<Triple>` synchronously, and streams chunked UTF-8 N-Triples on the worker isolate. Inside a Rust transaction, checks prior named-graph existence via single-quad prefix seek, clears `defaultGraph` or clears/removes the named graph (calling `remove_named_graph` when input is empty so no orphaned `graphs_cf` entry remains), inserts triples with blank-node renaming into `target`, and returns `GraphWriteOutcome.created` (`named && !existed && insertedCount > 0`) or `GraphWriteOutcome.updated`. |
| `merge(target, graph, {timeout})` | `serializedWrite` | Enforces `graph.length <= maxGraphTriples` and snapshots `List<Triple>` synchronously. When empty, still acquires and releases `serializedWrite` (honoring `exclusiveBarrier` fencing) and returns `GraphWriteOutcome.updated`. When non-empty, streams chunked UTF-8 N-Triples on the worker isolate, checks prior named-graph existence via single-quad prefix seek inside a transaction, inserts triples with blank-node renaming so incoming `_:b0` labels never collide with existing blank nodes in `target`, and returns `created` (`named && !existed && insertedCount > 0`) or `updated`. |
| `create(graph, {baseIri, timeout})` | `serializedWrite` | Validates `!graph.isEmpty` and optional per-call `baseIri` synchronously (`ArgumentError`), enforces `graph.length <= maxGraphTriples`, resolves the mint prefix via the 3-tier rule below, snapshots `List<Triple>`, and runs a single worker-isolate invocation that streams chunked UTF-8 N-Triples once and mints a fresh 128-bit CSPRNG 32-hex candidate IRI (`Random.secure()`, falling back to `Random()` on `UnsupportedError`), retrying inside the same acquired `serializedWrite` permit if the candidate collides with `contains_named_graph` or existing quads before committing with blank-node renaming. |
| `delete(target, {timeout})` | `serializedWrite` | Inside a Rust transaction, clears `defaultGraph` and returns `GraphDeleteOutcome.deleted`, or checks prior named-graph quad existence via single-quad prefix seek and unconditionally calls `remove_named_graph` (purging both quads and any empty `graphs_cf` catalog entry), returning `existed ? GraphDeleteOutcome.deleted : GraphDeleteOutcome.notFound`. |

#### Three-Tier `GraphStore.create` Mint-Prefix Resolution

`OxigraphStore` validates mint base IRIs through a single `static String? _tryFormatMintBasePrefix(Iri iri)` helper executing three deterministic checks: (1) require `iri.isAbsoluteIri && !iri.hasUserInfo && !iri.hasQuery && !iri.hasFragment`; (2) require `((iri.host?.isNotEmpty ?? false) || iri.path.startsWith('/'))` (accepting authority IRIs with a non-empty host such as `https://example.org` and path-absolute IRIs such as `file:///`, while rejecting empty-host/empty-path `http://` and non-hierarchical rootless schemes such as `urn:`, an intentional hierarchical constraint noted on `OxigraphStore.create`); and (3) invoke `iri.toUriString()` inside `try / on UnsupportedError` solely to verify ASCII host convertibility, returning `iri.value.endsWith('/') ? iri.value : '${iri.value}/'` so Unicode IRI path segments and existing trailing slashes round-trip directly with `GspHttpHandler`:

1.  **Per-call `baseIri` (`create(graph, baseIri: ...)`):** When non-null, must pass `_tryFormatMintBasePrefix(baseIri)` or throw synchronous `ArgumentError` (used by `GspHttpHandler` to mint `/store/<id>` locations when `/sparql` and `/store` share one `OxigraphStore`).
2.  **Precomputed `?query`-stripped store `baseIri`:** When per-call `baseIri` is `null` and `_queryStrippedBaseIri` passes `_tryFormatMintBasePrefix(...)`, uses that prefix (preserving `0.2.0` compatibility with `?query`-bearing store `baseIri` values while avoiding invalid minting on Unicode IDN or non-hierarchical `urn:` store base IRIs).
3.  **Well-known fallback prefix:** Otherwise uses `'https://sparql.invalid/.well-known/genid/'`.

--------------------------------------------------------------------------------

### 6. Dataset and Single-Graph RDF 1.2 Loading, Bulk Loading, and Snapshot Export (`load*`, `bulkLoad*`, `dump*`)

#### Compile-Time Separated Format Enums and Public I/O Signatures

Separating multi-graph dataset formats from single-graph formats at compile time prevents passing a single-graph format without a target graph or passing a multi-graph format with an ambiguous target graph:

```dart
/// Multi-graph W3C RDF 1.2 dataset serialization formats.
enum RdfDatasetFormat {
  nquads(mediaType: 'application/n-quads', fileExtensions: ['.nq', '.nquads']),
  trig(mediaType: 'application/trig', fileExtensions: ['.trig']);

  final String mediaType;
  final List<String> fileExtensions;
  const RdfDatasetFormat({required this.mediaType, required this.fileExtensions});

  /// Infers [RdfDatasetFormat] from [path]'s case-insensitive basename extension,
  /// or returns `null` if unrecognized.
  static RdfDatasetFormat? tryFromPath(String path);
}

/// Single-graph W3C RDF 1.2 serialization formats.
enum RdfGraphFormat {
  ntriples(mediaType: 'application/n-triples', fileExtensions: ['.nt', '.ntriples']),
  turtle(mediaType: 'text/turtle', fileExtensions: ['.ttl', '.turtle']);

  final String mediaType;
  final List<String> fileExtensions;
  const RdfGraphFormat({required this.mediaType, required this.fileExtensions});

  /// Infers [RdfGraphFormat] from [path]'s case-insensitive basename extension,
  /// or returns `null` if unrecognized.
  static RdfGraphFormat? tryFromPath(String path);
}
```

All ten I/O methods on `OxigraphStore` are non-`async` outer wrappers enforcing synchronous state, path, format, quota, and timeout preconditions:

1.  **MVCC Transactional RDF Loading (`memory` and writable `open`, `PermitMode.serializedWrite`, capped by `maxTransactionalQuads`):**
    *   `Future<void> load(Uint8List bytes, {required RdfDatasetFormat format, Iri? baseIri, Duration? timeout})`
    *   `Future<void> loadFile(String path, {RdfDatasetFormat? format, Iri? baseIri, Duration? timeout})`
    *   `Future<void> loadGraph(Uint8List bytes, {required GspGraphTarget target, required RdfGraphFormat format, Iri? baseIri, Duration? timeout})`
    *   `Future<void> loadGraphFile(String path, {required GspGraphTarget target, RdfGraphFormat? format, Iri? baseIri, Duration? timeout})`
2.  **SST-Staged Atomic RocksDB Bulk Loading (`isPersistent && !isReadOnly` only, `PermitMode.exclusiveBarrier`, bounded batch memory & threads):**
    *   `Future<void> bulkLoadFile(String path, {RdfDatasetFormat? format, Iri? baseIri, bool renameBlankNodes = true, int maxMemoryMegabytes = defaultBulkLoadMaxMemoryMegabytes, int numThreads = defaultBulkLoadThreads, Duration? timeout})`
    *   `Future<void> bulkLoadGraphFile(String path, {required GspGraphTarget target, RdfGraphFormat? format, Iri? baseIri, bool renameBlankNodes = true, int maxMemoryMegabytes = defaultBulkLoadMaxMemoryMegabytes, int numThreads = defaultBulkLoadThreads, Duration? timeout})`
3.  **Stateless One-Shot Snapshot Export (`memory`, `open`, and `openReadOnly`, `PermitMode.sharedRead`):**
    *   `Future<Uint8List> dumpBytes({required RdfDatasetFormat format, Duration? timeout})` *(capped by `maxResultBytes`)*
    *   `Future<void> dumpFile(String path, {RdfDatasetFormat? format, Duration? timeout})` *(unbounded streaming to disk)*
    *   `Future<Uint8List> dumpGraphBytes({required GspGraphTarget target, required RdfGraphFormat format, Duration? timeout})` *(capped by `maxResultBytes`)*
    *   `Future<void> dumpGraphFile(String path, {required GspGraphTarget target, RdfGraphFormat? format, Duration? timeout})` *(unbounded streaming to disk)*

#### Execution and Atomicity Contracts for Loading and Export

*   **Synchronous Buffer Freeze, Format Inference & Credential-Safe Base IRI Resolution:**
    *   `load` and `loadGraph` synchronously capture input `Uint8List` payloads into `TransferableTypedData.fromList(<Uint8List>[bytes])` before awaiting `PermitMode.serializedWrite`, isolating queued calls from caller buffer mutations (callers loading multi-tens-of-megabytes RDF payloads should prefer streaming `loadFile` or `bulkLoadFile` so raw input bytes are not buffered in Dart and native heaps).
    *   All six `*File` methods validate `path` synchronously and resolve omitted `format` arguments via basename-only `tryFromPath(path)` (requiring a non-empty stem before the extension and throwing a path-free `ArgumentError` if unrecognized).
    *   On `load*` and `bulkLoad*`, non-null per-call `baseIri` must satisfy `isAbsoluteIri && !hasUserInfo && !hasQuery && !hasFragment` (`ArgumentError`); when omitted, base resolution falls back to the store's precomputed `?query`-stripped `_queryStrippedBaseIri` (matching `query` and `update`) so endpoint query tokens (`?apikey=...`) on `this.baseIri` never enter resolved `<>` or `<#item>` RDF terms.
*   **Cancellable Streaming RDF Parsing & Blank-Node Co-Reference Integrity:** Both `load*` and `bulkLoad*` stream through a single buffered `CancellableReader` and `oxrdfio::RdfParser` and route single-graph loads exclusively into `target`. Transactional `load*` always enables `rename_blank_nodes()`, while `bulkLoad*` enables `rename_blank_nodes()` by default (`renameBlankNodes: true`, preserving file-wide `_:b0` co-references while standardizing blank nodes apart across loads at `O(distinct_blank_nodes)` parser `HashMap` RAM cost) and allows `renameBlankNodes: false` (`O(1)` parser blank-node memory) for initial loads into empty stores or pre-scoped dumps. Cancellation is checked before any I/O error classification so mid-read timeouts and `close()` calls always surface as `SparqlEngineTimeoutException` or `OxigraphStoreStateError(closed)` rather than storage I/O errors.
*   **Transactional `load*` Ceiling (`maxTransactionalQuads`) vs. SST-Staged Atomic `bulkLoad*`:**
    *   Transactional `load*` aborts and rolls back the uncommitted transaction with `SparqlEngineQuotaException(limitName: 'maxTransactionalQuads', observed: null)` if parsed quads exceed `maxTransactionalQuads`.
    *   `bulkLoadFile` and `bulkLoadGraphFile` validate `numThreads >= 1` and `maxMemoryMegabytes >= 16 && maxMemoryMegabytes >= numThreads` (`RangeError`), stream the single cancellable parser into Oxigraph's `BulkLoader` with `atomic: true` retained (avoiding `parallel_load_from_file`'s cross-chunk blank-node splitting), and atomically link staged SSTables on commit or drop `BulkLoader` and sweep any residual `bulk-<digits>.sst` files in the store directory (catching half-written SSTables left by `SstFileWriter::drop` on mid-write `ENOSPC` / I/O failures) on any syntax error, storage failure, timeout, or `close()`.
*   **Coordinate-Only RDF Syntax Errors (`FormatException`):** Malformed RDF inputs surface as `FormatException` containing only 1-based line/column and 0-based byte-offset coordinates from the syntax error's start position, with no raw RDF tokens or literals.
*   **Cross-Platform Atomic Temp-File Replacement on `dumpFile` / `dumpGraphFile`:** File exports reject directory and trailing-separator (`'/'` / `'\\'`) targets upfront, stream dataset quads (`serialize_quad`) or single-graph triples (`serialize_triple`) into a sibling `.<prefix>.oxitmp-*` temporary file in the destination's parent directory (defaulting empty bare-filename parents to `.` and capping `<prefix>` at 64 UTF-8 bytes for 255-byte `NAME_MAX` safety), flush and `sync_all()`, close the file handle (required before overwriting renames on Windows), re-check `cancel_token` immediately before `std::fs::rename`, and atomically rename onto `path`—unlinking the temporary file via an RAII guard on any error or cancellation so pre-existing files at `path` remain intact. `dumpGraphBytes` and `dumpGraphFile` serialize 0 triples (0 bytes) when a named graph has no quads (matching `Store::dump_graph_to_writer`), whereas `GraphStore.get` returns `null` for absent named graphs per W3C GSP.

--------------------------------------------------------------------------------

### 7. Unified Storage Error Taxonomy (`OxigraphStorageException`) and Path Scrubbing

#### `OxigraphStorageException` Contract

```dart
/// Categorized storage and filesystem failure modes surfaced by [OxigraphStore].
enum OxigraphStorageErrorCategory {
  /// RocksDB `LOCK` file is held by another process, or the canonical path is
  /// already open in conflicting read/write mode within this process.
  lockHeld,

  /// Target directory (such as [OxigraphStore.backup]) already exists.
  alreadyExists,

  /// Database directory (on `openReadOnly`) or input/parent path does not exist.
  notFound,

  /// Insufficient OS permissions to open, create, or write the target path.
  permissionDenied,

  /// Underlying volume ran out of free disk space (`ENOSPC` / `StorageFull`).
  diskFull,

  /// Process or OS open-file-descriptor limit was exceeded (`EMFILE` / `ENFILE`).
  tooManyOpenFiles,

  /// Target volume is mounted read-only (`EROFS` / `ReadOnlyFilesystem`).
  readOnlyFilesystem,

  /// On-disk Oxigraph `oxversion` is newer than `0.5.13`, requires read-write
  /// migration before `openReadOnly`, or uses an unsupported legacy encoding.
  incompatibleVersion,

  /// Physical RocksDB SSTable, MANIFEST, WAL, or column-family corruption.
  corrupted,

  /// Uncategorized OS or RocksDB storage I/O failure.
  ioError,
}

/// Exception thrown when an [OxigraphStore] storage lifecycle, maintenance,
/// file I/O, query, update, or [GraphStore] operation encounters a storage or
/// filesystem failure.
///
/// Implements [SparqlException] while remaining distinct from
/// [SparqlEngineException]. All fields are sanitized and scrubbed of raw host
/// filesystem paths and URL credentials/query parameters.
final class OxigraphStorageException implements SparqlException {
  final String operation;
  final OxigraphStorageErrorCategory category;

  @override
  final String redactedTarget;

  @override
  final String message;

  OxigraphStorageException({
    required String operation,
    required this.category,
    required String message,
    String target = 'oxigraph://disk',
  }); // Sanitizes operation (<=120), strips ?query/#fragment unconditionally on target -> redactedTarget (<=512), and scrubs embedded http(s):// ?query/#fragment tokens in message before formatDiagnosticExcerpt (<=512).

  @override
  String toString() => 'OxigraphStorageException(${category.name}): $message';
}
```

#### Uniform Direct Throwing and Rust-Side Path Scrubbing

*   **Rust-Side Error Classification Before Path Stripping:** RocksDB C++ embeds raw host filesystem paths inside `ErrorStatus` messages and wraps OS failures inside `StorageError::Other` or `io::ErrorKind::Other`. Rust classifies `StorageError` and `io::Error` into ten dedicated negative status codes (`-20..-29`) with fixed, path-free static English descriptions before any string crosses FFI—checking missing-`CURRENT` / not-found patterns and `oxversion` skew patterns *before* generic `Corruption`, matching platform-gated Unix `errno` and Win32 error codes alongside RocksDB `ErrorStatus` substrings, and discarding the raw OS/RocksDB string.
*   **Uniform Direct `OxigraphStorageException` Across All Methods:** Whenever Rust returns a `-20..-29` storage failure, `StoreKernel` throws `OxigraphStorageException` **directly and uniformly** across every `OxigraphStore` method (`open`, `openReadOnly`, `backup`, `flush`, `optimize`, `load*`, `bulkLoad*`, `dump*`, `length`, `query`/`select`/`ask`/`construct`/`describe`, `update`, and `GraphStore` `head`/`get`/`put`/`merge`/`create`/`delete`), passing the store's precomputed `_redactedTarget` (`'oxigraph://memory'`, `'oxigraph://disk'`, or `?query`-stripped `baseIri`). Both frozen `SparqlHttpHandler` and `GspHttpHandler` (`package:sparql` `0.4.0`) already catch `on Object catch (e)`, return HTTP `500`, scrub `e.toString()` via `scrubDiagnosticErrorMessage`, and preserve the typed `OxigraphStorageException` instance as `SparqlServerDiagnostic.cause`.
*   **Caught Native Panics Across `catch_unwind`:** Every exported C ABI function executes inside a `std::panic::catch_unwind` boundary; caught panics surface as `SparqlEvaluationException` on `length`, SPARQL, and `GraphStore` evaluation calls (`0.2.0` parity) and as `OxigraphStorageException(category: OxigraphStorageErrorCategory.ioError, ...)` on `open*`, maintenance, and `load*`/`bulkLoad*`/`dump*` calls.

--------------------------------------------------------------------------------

## Alternatives Considered

### Alternative A: Running RocksDB Over Cloud Run GCS FUSE or Shared Filestore NFS Mounts

*   **Pros**: Would reuse `OxigraphStore.open` on scale-to-zero Cloud Run containers without introducing a separate object-storage backend.
*   **Cons**: Google Cloud Storage FUSE provides object-level eventual semantics without POSIX `flock`/`fcntl` file locking, stages and re-uploads entire WAL/SSTable objects on every `fsync`, and silently corrupts RocksDB manifests if two container instances overlap during cold start or traffic spikes. Google Cloud Filestore NFS supports POSIX locks for single-writer mounts, but requires always-on provisioned VPC storage and connectors that eliminate scale-to-zero cost savings.
*   **Reason for Rejection**: RocksDB requires local POSIX/Windows block storage (`OxigraphStore.open` targets local disks, single-writer VMs, desktop workstations, and Kubernetes `StatefulSet` volumes). Cloud Run read-only SPARQL workloads can load `OxigraphStore.memory()` via `load*` at startup, while scale-to-zero Cloud Run mutable GSP belongs in a dedicated future pure-Dart GCS `GraphStore` (1 named graph = 1 GCS object with `ifGenerationMatch` optimistic concurrency).

### Alternative B: Single `load` Method with a Boolean `bulk` or `atomic` Parameter

*   **Pros**: Reduces the number of loading method names on `OxigraphStore`.
*   **Cons**: Conflates two incompatible execution contracts behind a runtime boolean: MVCC transactional loading works on both `memory()` and `open()` stores concurrently with active readers (`serializedWrite`, bounded by `maxTransactionalQuads`), whereas `Store::bulk_loader()` works only on persistent writable stores, requires exclusive reader/writer draining (`exclusiveBarrier`), stages ~1x temporary `bulk-*.sst` files on disk, and accepts `maxMemoryMegabytes` and `numThreads` tuning parameters that do not apply to MVCC transactions.
*   **Reason for Rejection**: Separate `load` / `loadFile` / `loadGraph` / `loadGraphFile` and `bulkLoadFile` / `bulkLoadGraphFile` entry points make store-mode eligibility, concurrency fencing, and disk-staging requirements explicit at every call site.

### Alternative C: Non-Atomic `BulkLoader::without_atomicity()` Paired with Taint-Marker Sentinel Files

*   **Pros**: Avoids holding all staged `bulk-*.sst` files on disk until end-of-file (~1x temporary disk headroom) by ingesting SSTable batches incrementally during parsing.
*   **Cons**: If a syntax error, I/O error, timeout, or `close()` occurs mid-file, previously ingested SSTable batches remain committed in the live dataset with freshly renamed blank nodes—preventing idempotent retries and requiring custom `.tainted` marker files that lock out subsequent `OxigraphStore.open` calls until an operator deletes and rebuilds the database.
*   **Reason for Rejection**: Retaining `BulkLoader`'s default SST-staged `atomic: true` mode with bounded `maxMemoryMegabytes` (256 MiB) and `numThreads` (2) spills sorted batches to disk while unlinking all staged `bulk-*.sst` files on error or cancellation so the existing dataset remains unmodified.

### Alternative D: Cross-Isolate Pull-Based `Stream<Uint8List> dump(...)` Snapshot Cursors

*   **Pros**: Would let Dart callers consume larger-than-RAM dataset exports incrementally in memory without writing to a local file first.
*   **Cons**: Requires holding a native Rust `QuadIter` / RocksDB `SnapshotReader` alive across asynchronous Dart stream pulls and backpressure pauses—breaking `package:oxigraph`'s stateless one-shot `Isolate.run` FFI architecture, pinning old SSTables against compaction, holding `sharedRead` permits and OS `LOCK` handles indefinitely on paused or abandoned stream subscriptions, and risking `close()` deadlocks.
*   **Reason for Rejection**: `dumpFile` / `dumpGraphFile` stream unbounded larger-than-RAM exports directly to disk inside one cancellable Rust worker-isolate call, while `dumpBytes` / `dumpGraphBytes` cover bounded (`maxResultBytes`) in-memory exports.

### Alternative E: Checking `Store::contains_named_graph` (`graphs_cf`) for `GraphStore` Named-Graph Existence

*   **Pros**: Performs a point lookup on Oxigraph's `graphs_cf` column family instead of a single-quad prefix iterator seek on `gspo_cf`.
*   **Cons**: Executing SPARQL `DELETE DATA { GRAPH <g> { ... } }` or `DELETE WHERE { GRAPH <g> { ?s ?p ?o } }` via `/sparql` deletes all quads in `<g>` from `gspo_cf` while leaving `<g>` registered in `graphs_cf`. Using `contains_named_graph` would cause `GraphStore.head` and `GraphStore.get` (and `GspHttpHandler` `/store`) to report deleted graphs as existing empty graphs (`200 OK`) indefinitely, violating `package:sparql`'s quad-store auto-pruning contract and W3C GSP test expectations.
*   **Reason for Rejection**: Defining `GraphStore` named-graph existence by `>= 1` quad via a single-quad prefix seek (`O(log N)` on RocksDB without scanning the graph) and calling `Transaction::remove_named_graph` on `delete(named)` and empty `put(named, emptyGraph)` preserves shared `/sparql` + `/store` consistency and purges orphaned empty `graphs_cf` catalog entries.

### Alternative F: Reusing or Wrapping Storage Failures Inside `SparqlEvaluationException` and `SparqlSyntaxException`

*   **Pros**: Avoids adding `OxigraphStorageException` to `package:oxigraph`'s public barrel or keeps `query`/`update`/`GraphStore` failures under `SparqlEngineException`.
*   **Cons**: `SparqlSyntaxException` formats `"SPARQL syntax error..."` messages unsuitable for malformed Turtle/TriG/N-Quads files, while frozen `SparqlEvaluationException` (`package:sparql` `0.4.0`) accepts only `required String cause` (no `Object? cause` field)—so wrapping storage failures into `SparqlEvaluationException` erases `OxigraphStorageErrorCategory` (`lockHeld`, `alreadyExists`, `incompatibleVersion`, `diskFull`, `tooManyOpenFiles`) even though both `SparqlHttpHandler` and `GspHttpHandler` already map arbitrary thrown exceptions to HTTP `500` and preserve `cause: e` in `SparqlServerDiagnostic`.
*   **Reason for Rejection**: Throwing `OxigraphStorageException` (`implements SparqlException`) uniformly across all `-20..-29` storage and file failures—and throwing coordinate-only `FormatException` on malformed RDF inputs—preserves typed recovery everywhere with zero modifications to frozen `package:sparql` `0.4.0`.

### Alternative G: Treating `flush()` and `optimize()` as Silent No-Ops on `OxigraphStore.memory()`

*   **Pros**: Allows callers holding an `OxigraphStore` reference to invoke `await store.flush()` unconditionally without checking `store.isPersistent`.
*   **Cons**: Silently succeeding on `flush()` when backed by `OxigraphStore.memory()` masks configuration bugs where an operator believes mutations have been synced to persistent storage when all data will vanish on process exit.
*   **Reason for Rejection**: Exposing `isPersistent`, `isReadOnly`, and `isClosed` alongside synchronous `OxigraphStoreStateError` (`notPersistent` / `readOnly` / `closed`) fails immediately on invalid store-mode assumptions.

### Alternative H: Delegating `bulkLoadFile` Directly to `oxrdfio` `BulkLoader::parallel_load_from_file`

*   **Pros**: Parallelizes N-Triples and N-Quads text parsing across multiple CPU threads in addition to parallel SSTable generation.
*   **Cons**: In `oxigraph` `0.5.13` / `oxrdfio` `0.2.7`, `split_file_for_parallel_parsing` slices files at arbitrary newline byte offsets and assigns an independent blank-node renaming table to each chunk thread—silently severing co-referenced blank nodes (`_:b0`) that span chunk boundaries into distinct blank nodes—and provides no `CancellationToken` hook to abort mid-file on `timeout` or `close()`.
*   **Reason for Rejection**: Streaming quads from a single buffered cancellable `RdfParser` into `BulkLoader::load_ok_quads` preserves file-wide blank-node identity and cooperative cancellation while still offloading term encoding, sorting, and SSTable construction across `numThreads` background threads.

--------------------------------------------------------------------------------

## Risks & Mitigations

*   **Temporary `~1x` Disk Headroom, Large-Literal Batch Heuristic, and Blank-Node Map Memory During `bulkLoadFile`:**
    *   *Risk:* Keeping `BulkLoader` atomic stages all generated `bulk-*.sst` files in the database directory until `commit()` ingests and unlinks them (~1x temporary free disk space, plus half-written SSTables on mid-write I/O errors or `SIGKILL`). Upstream `BulkLoader::with_max_memory_size_in_megabytes` sizes quad batches assuming ~1 KiB/quad (excluding RocksDB internal caches), so multi-kilobyte literals allocate proportionally more RAM per batch; and `RdfParser::rename_blank_nodes()` retains an `O(distinct_blank_nodes)` `HashMap` in Rust heap (~4–5+ GiB at 50M distinct blank nodes) outside `maxMemoryMegabytes`.
    *   *Mitigation:* Documented on `bulkLoadFile` / `bulkLoadGraphFile` and in [README.md](../../packages/oxigraph/README.md) (recommending lowering `maxMemoryMegabytes` proportionally for large-literal datasets and passing `renameBlankNodes: false` for `O(1)` parser blank-node memory on initial loads into empty stores); non-zero `bulk_load_file` exits drop `RocksDbStorageBulkLoader` *and* sweep residual `bulk-<digits>.sst` files in the store directory immediately, `ENOSPC` surfaces as `OxigraphStorageErrorCategory.diskFull`, and `OxigraphStore.open` sweeps `SIGKILL`-orphaned `bulk-<digits>.sst` regular files after acquiring `LOCK`.
*   **Non-Preemptible C++ Compaction, `open*` / `length` Calls, and Write-Permit Hold Duration:**
    *   *Risk:* RocksDB's `rocksdb_compact_range_cf_opt` (`optimize`, compacting all 11 column families sequentially over minutes to hours on huge databases), checkpoint/flush calls, `Store::len()` (`O(N)` full SSTable key scan), and `Store::open*` expose no mid-call C++ cancellation callback. Freeing `Store` or starting `bulkLoadFile` while C++ is active would cause memory corruption, whereas detaching early on `optimize(timeout: ...)` continues holding `PermitMode.serializedWrite` in the background (blocking concurrent writes) and detaching early on `open*` holds `OPEN_PATHS` and RocksDB's OS `LOCK` until background open + `oxi_store_free` finish.
    *   *Mitigation:* `StoreKernel` releases `_inFlight` and `PermitMode` inside `isolateFuture.whenComplete(...)` (and chains `_spawnFreeIsolate` onto timed-out `open*` futures), while dartdoc and [README.md](../../packages/oxigraph/README.md) document `length()`'s `O(N)` scan cost, post-timeout `open*` lock retention, and running `optimize()` only during maintenance windows without short request timeouts.
*   **In-Process-Only `openReadOnly` Conflict Detection and Uncapped `RLIMIT_NOFILE - 48` File Descriptors:**
    *   *Risk:* Upstream `Store::open_read_only` (`oxigraph` `0.5.13`) bypasses RocksDB's OS `LOCK` file (POSIX `fcntl` record locks cannot be probed safely from `openReadOnly` without risking process-wide lock release on descriptor close) and accepts no `StoreOptions::with_max_open_files`, retaining RocksDB's `RLIMIT_NOFILE - 48` ceiling. Cross-process `openReadOnly` against a live writer causes undefined behavior, and co-hosting `openReadOnly` snapshots with `open()` and HTTP sockets on a 1,024-FD container can hit `EMFILE`.
    *   *Mitigation:* Rust's RAII canonical-path registry blocks all **in-process** `open` + `openReadOnly` conflicts (`lockHeld`), and dartdoc / [README.md](../../packages/oxigraph/README.md) require cross-process `openReadOnly` readers to target immutable `backup()` directories or offline stores and advise raising `RLIMIT_NOFILE` (`ulimit -n >= 4096`) or closing snapshot handles promptly.
*   **Default `GspHttpHandler` `maxGraphTriples` (`1,000,000`) vs. `OxigraphStore` `maxResultBytes` (`16 MiB`) Asymmetry on Compact Graphs:**
    *   *Risk:* Under default quotas, a compact 3–5 MiB prefixed Turtle `PUT` or `POST` containing ~100,000–1,000,000 triples passes `GspHttpHandler` (`maxPayloadBytes = 16 MiB`, `maxGraphTriples = 1,000,000`) and `OxigraphStore` (`maxGraphTriples = 1,000,000`), while subsequent `GET` fails with HTTP `500` (`SparqlEngineQuotaException('maxResultBytes')`) when expanded N-Triples across FFI exceed `defaultMaxResultBytes` (`16 MiB`, ~100,000 typical triples).
    *   *Mitigation:* Documented on `OxigraphStore.get` and in [README.md](../../packages/oxigraph/README.md) so deployments accepting graphs above ~100,000 triples scale `OxigraphStore(maxResultBytes: ...)` proportionally (e.g., `>= 128 MiB` for 1,000,000 triples) or lower `maxGraphTriples` on `GspHttpHandler` and `OxigraphStore` in lockstep.
*   **Empty SPARQL `CREATE GRAPH <g>` Visibility Under Quad-Store `GraphStore` Semantics:**
    *   *Risk:* Executing `CREATE GRAPH <g>` via `/sparql` inserts `<g>` into `graphs_cf` with zero quads. Because `GraphStore` defines named-graph existence by `>= 1` quad to satisfy quad-store auto-pruning (`DELETE DATA` / `DELETE WHERE`), `/store` `HEAD` and `GET` treat `<g>` as `404 Not Found` until at least one triple is inserted.
    *   *Mitigation:* Documented on `OxigraphStore` as the intentional quad-store semantics shared with `InMemoryGraphStore` ([gsp_store_test.dart](../../packages/sparql/test/gsp_store_test.dart#L84-L155)).
*   **HTTP `503 Service Unavailable` Mapping When a Read-Only Store Receives Unfiltered Write Traffic:**
    *   *Risk:* Frozen `SparqlHttpHandler` and `GspHttpHandler` (`package:sparql` `0.4.0`) map all `StateError` exceptions to `503 Service Unavailable`; wiring an `openReadOnly` store directly as `SparqlHttpHandler(updateExecutor: roStore)` or exposing unguarded `PUT`/`POST`/`DELETE` on `GspHttpHandler` returns `503`.
    *   *Mitigation:* `OxigraphStoreStateError` attaches `reason: OxigraphStoreStateReason.readOnly` for `onDiagnostic` observability, and dartdoc / [README.md](../../packages/oxigraph/README.md) instruct read-only servers to pass `updateExecutor: null` to `SparqlHttpHandler` (returning `415` on `application/sparql-update` and `400` on form `update=`) and reject `PUT`/`POST`/`DELETE` with `405` in front of `GspHttpHandler`.
*   **Cold `oxrocksdb-sys` C++ Build Time (~20–30 Minutes), Multi-Target `rust-std` Download (~1–1.5 GiB), and Windows `MAX_PATH`:**
    *   *Risk:* First-time compilation of bundled RocksDB C++ sources takes ~20–30 minutes and requires C++17 + `clang`/`libclang`; listing six targets in [rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml) causes `rustup` (invoked by `native_toolchain_rust`) to download all six `rust-std` target components (~1–1.5 GiB) on first setup (failing in air-gapped or read-only-`RUSTUP_HOME` containers unless pre-installed); and nested `.dart_tool/hooks_runner/.../oxrocksdb-sys-...` object paths on Windows can exceed the legacy 260-character `MAX_PATH` limit (`package:hooks` strips `CARGO_TARGET_DIR`).
    *   *Mitigation:* Cargo and `rustup` cache artifacts across subsequent runs; [README.md](../../packages/oxigraph/README.md) documents per-OS package commands, pre-installing the six `rust-std` targets (`rustup target add ... --toolchain 1.96.0`) in air-gapped CI images, and Windows Long Paths (`LongPathsEnabled = 1`) / short workspace paths; and `hooks.user_defines.oxigraph.rocksdb: false` provides a zero-C++ pure-Rust build opt-out for in-memory workflows.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Security & Privacy:**
    *   **Zero Host Filesystem Path & RDF/SPARQL Token Leakage:** Rust classifies RocksDB and OS file errors into fixed `-20..-29` codes and path-free static descriptions before crossing FFI; `OxigraphStorageException` sanitizes `operation`, `redactedTarget` (`'oxigraph://memory'`, `'oxigraph://disk'`, or `?query`/`#fragment`-stripped `baseIri`), and `message` via `formatDiagnosticExcerpt`; synchronous path/extension `ArgumentError`s omit raw filesystem paths; SPARQL and RDF syntax errors emit only numeric `line`, `column`, and `offset` coordinates with no input tokens or literals; and all FFI entry points execute behind a `catch_unwind` FFI boundary.
    *   **Credential-Free Minting, Base Resolution & Input Validation:** `memory`, `open`, `openReadOnly`, `load*`, `bulkLoad*`, and `create` reject `userInfo` and `#fragment` on `baseIri` synchronously (additionally rejecting `?query` on per-call `load*`, `bulkLoad*`, and `create` `baseIri`, while stripping `?query` uniformly from store-level `this.baseIri` across `query`, `update`, `load*`, `bulkLoad*`, and `create` fallbacks so query tokens never enter minted graph IRIs or persisted RDF quads), reject empty/whitespace strings, NUL bytes, and unpaired UTF-16 surrogates in filesystem path inputs, and reject unpaired UTF-16 surrogates in SPARQL text inputs.
*   **Performance, Memory, File-Descriptor & Concurrency Bounds:**
    *   **Bounded Native & Dart Memory:** Enforces `maxResultBytes` (16 MiB default) in Rust across `query`, `GraphStore.get` (internal FFI N-Triples transfer), `dumpBytes`, and `dumpGraphBytes`; `maxGraphTriples` (1,000,000 default) on `GraphStore` `get` (in Rust) and `put`/`merge`/`create` (pre-snapshot `O(1)` check + chunked UTF-8 N-Triples worker encoding); `maxTransactionalQuads` (500,000 default) on MVCC `load*`; and `maxMemoryMegabytes` (256 MiB default, ~1 KiB/quad batch heuristic) + `numThreads` (2 default) + optional `renameBlankNodes: false` (`O(1)` parser blank-node RAM) on `bulkLoad*`.
    *   **`O(log N)` GSP Probes, Descriptor Caps & Non-Blocking Event Loop:** `GraphStore.head` and write-outcome existence checks execute a single-quad prefix seek (`O(log N)`); `OxigraphStore.open` caps RocksDB open files at `maxOpenFiles` (256 default); N-Triples write encoding, `TransferableTypedData` byte transfers, canonical-path resolution, `open*`, `close()`, maintenance, GSP, and bulk I/O all execute off the main isolate coordinated by `PermitCoordinator`.
*   **Portability & Workspace Compatibility:**
    *   **Six-Target Desktop/Server Matrix & Zero New Dependencies:** Supports 64-bit Linux (`x86_64`, `aarch64`), macOS (`x86_64`, `aarch64`), and Windows (`x86_64`, `aarch64`) on `vm:kernel` with no added Dart or Rust dependencies and no breaking changes to `0.2.0` `OxigraphStore.memory()` callers or `package:sparql` `0.4.0`.

--------------------------------------------------------------------------------

## Additional Resources

*   **W3C RDF 1.2 & SPARQL 1.2 Specifications and Test Suites:**
    *   W3C SPARQL 1.2 Graph Store Protocol ([online draft](https://www.w3.org/TR/sparql12-graph-store-protocol/) | [SPARQL 1.2 Graph Store Protocol.html](../../specs/SPARQL%201.2%20Graph%20Store%20Protocol.html)) & Conformance Manifest ([upstream](https://github.com/w3c/rdf-tests/tree/main/sparql/sparql11/graph-store-protocol) | [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest.ttl))
    *   W3C SPARQL 1.2 Protocol ([online draft](https://www.w3.org/TR/sparql12-protocol/) | [SPARQL 1.2 Protocol.html](../../specs/SPARQL%201.2%20Protocol.html)) & Conformance Manifest ([upstream](https://github.com/w3c/rdf-tests/tree/main/sparql/sparql11/protocol) | [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/protocol/manifest.ttl))
    *   W3C RDF 1.2 N-Quads ([online draft](https://www.w3.org/TR/rdf12-n-quads/) | [RDF 1.2 N-Quads.html](../../specs/RDF%201.2%20N-Quads.html)), RDF 1.2 TriG ([online draft](https://www.w3.org/TR/rdf12-trig/) | [RDF 1.2 TriG.html](../../specs/RDF%201.2%20TriG.html)), RDF 1.2 N-Triples ([online draft](https://www.w3.org/TR/rdf12-n-triples/) | [RDF 1.2 N-Triples.html](../../specs/RDF%201.2%20N-Triples.html)), and RDF 1.2 Turtle ([online draft](https://www.w3.org/TR/rdf12-turtle/) | [RDF 1.2 Turtle.html](../../specs/RDF%201.2%20Turtle.html))
*   **Upstream Rust & Dart Native Asset References:**
    *   [`oxigraph` `0.5.13` Crate Documentation (`Store`, `StoreOptions`, `Transaction`, `BulkLoader`)](https://docs.rs/oxigraph/0.5.13/oxigraph/store/index.html) and [`oxrdfio` `0.2.7` (`RdfParser`, `RdfSerializer`)](https://docs.rs/oxrdfio/0.2.7/oxrdfio/index.html)
    *   Dart Native Assets & Build Hooks ([`package:hooks` `^2.2.0`](https://pub.dev/packages/hooks), [`package:code_assets` `^2.2.0`](https://pub.dev/packages/code_assets), [`package:native_toolchain_rust` `^1.1.1`](https://pub.dev/packages/native_toolchain_rust))
*   **Predecessor Workspace Design Documents:**
    *   [sparql_service_description_query_gsp.md](./sparql_service_description_query_gsp.md) (`package:sparql` `0.4.0` frozen `GraphStore` contract)
    *   [sparql_protocol_server.md](./sparql_protocol_server.md) (`package:sparql` `0.3.0` + `package:oxigraph` `0.2.0` initial FFI store)
    *   [sparql_gsp.md](./sparql_gsp.md) (`package:sparql` `0.1.0` GSP foundation)

--------------------------------------------------------------------------------

## Future Improvements

*   **Precompiled Native Asset Downloads in `hook/build.dart`:** Publish CI-built, SHA-256-verified native shared libraries (`.so`, `.dylib`, `.dll`) across all six desktop/server targets (and mobile targets) so downstream `package:oxigraph` consumers skip the 20–30 minute `oxrocksdb-sys` C++ compilation and require neither `rustup` nor `clang` / C++17 toolchains at build time.
*   **Pure-Dart Google Cloud Storage (`GCS`) `GraphStore` Package:** Implement a standalone pure-Dart `GraphStore` mapping each named graph to a GCS object using `ifGenerationMatch` compare-and-swap preconditions so stateless Cloud Run GSP services scale to zero and scale horizontally across concurrent instances without RocksDB lock files.
*   **Pure-Dart Local Filesystem `GraphStore` Package:** Implement a zero-FFI pure-Dart `GraphStore` backed by atomic temp-file-and-rename RDF graph files on disk for CLI and desktop graph collections that do not require full SPARQL query execution.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

### Execution Phases & Buildability Checkpoints

Implementation proceeds across four sequential phases. Every phase updates its corresponding Rust modules, `@Native` bindings, Dart kernel and facade, public barrel exports and doc comments, and unit tests together so `dart analyze --fatal-infos`, `dart doc`, and `TMPDIR`-configured `dart test` pass at every phase boundary:

*   **Phase 1 — Build Hook (`rocksdb` Feature + Stubs), Six-Target Toolchain, Modular Rust/Dart Kernel, Unified `PermitCoordinator`, and RocksDB Lifecycle & Maintenance (Items 1–7, 10–14, 16–21):**
    *   Expands [rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml), enables crate-level `rocksdb = ["oxigraph/rocksdb"]` in [Cargo.toml](../../packages/oxigraph/rust/Cargo.toml), updates [Cargo.lock](../../packages/oxigraph/rust/Cargo.lock), and forwards `enableDefaultFeatures` in [build.dart](../../packages/oxigraph/hook/build.dart).
    *   Splits Rust into [ffi_buffer.rs](../../packages/oxigraph/rust/src/ffi_buffer.rs), [storage.rs](../../packages/oxigraph/rust/src/storage.rs), and [sparql.rs](../../packages/oxigraph/rust/src/sparql.rs) behind [lib.rs](../../packages/oxigraph/rust/src/lib.rs).
    *   Replaces `packages/oxigraph/lib/src/cancellable_permit_queue.dart` and `packages/oxigraph/lib/src/oxigraph_base.dart` with [permit_coordinator.dart](../../packages/oxigraph/lib/src/permit_coordinator.dart), [storage_exception.dart](../../packages/oxigraph/lib/src/storage_exception.dart), [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart), and [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart).
    *   Implements `isRocksDbSupported`, `open`, `openReadOnly`, worker-isolate `close()`, `backup`, `flush`, `optimize`, `OxigraphStorageException`, and `OxigraphStoreStateError`, passing [oxigraph_test.dart](../../packages/oxigraph/test/oxigraph_test.dart) and [oxigraph_persistence_test.dart](../../packages/oxigraph/test/oxigraph_persistence_test.dart).
*   **Phase 2 — `OxigraphStore implements GraphStore` & W3C GSP Conformance (Items 8, 22–25, plus `[Phase 2]` additions in Items 10–11, 16, 18–19):**
    *   Adds [gsp.rs](../../packages/oxigraph/rust/src/gsp.rs) (`oxi_store_gsp_head`, `oxi_store_gsp_get`, `oxi_store_gsp_put`, `oxi_store_gsp_merge`, `oxi_store_gsp_create`, `oxi_store_gsp_delete`).
    *   Implements `GraphStore` on `OxigraphStore` with single-quad prefix existence checks, `remove_named_graph` cleanup, `rename_blank_nodes()`, `maxGraphTriples` and `maxResultBytes` quotas, and 3-tier `create(baseIri: ...)` minting, re-exporting GSP types from [oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart).
    *   Passes [oxigraph_gsp_test.dart](../../packages/oxigraph/test/oxigraph_gsp_test.dart) and 14/14 W3C GSP conformance scripts ([w3c_gsp_test.dart](../../packages/oxigraph/test/w3c_gsp_test.dart)) across both `memory()` and `open()`.
*   **Phase 3 — Dataset & Single-Graph RDF 1.2 Loading, Bulk Loading, and Snapshot Export (Items 9, 15, 26, plus `[Phase 3]` additions in Items 10–11, 16, 18–19):**
    *   Adds [io.rs](../../packages/oxigraph/rust/src/io.rs) and [rdf_io_format.dart](../../packages/oxigraph/lib/src/rdf_io_format.dart) (`RdfDatasetFormat`, `RdfGraphFormat`).
    *   Implements cancellable transactional `load`, `loadFile`, `loadGraph`, and `loadGraphFile` (`maxTransactionalQuads`), SST-staged atomic `bulkLoadFile` and `bulkLoadGraphFile` (`exclusiveBarrier`, bounded memory and threads), and stateless `dumpBytes`, `dumpFile`, `dumpGraphBytes`, and `dumpGraphFile` (atomic temp-file rename), passing [oxigraph_io_test.dart](../../packages/oxigraph/test/oxigraph_io_test.dart).
*   **Phase 4 — Runnable Example, `0.3.0` Release Metadata & Workspace Conformance Gate (Items 27–31):**
    *   Updates [oxigraph_example.dart](../../packages/oxigraph/example/oxigraph_example.dart), bumps [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) to `0.3.0`, updates [CHANGELOG.md](../../packages/oxigraph/CHANGELOG.md), the package [README.md](../../packages/oxigraph/README.md), and root [README.md](../../README.md), and runs full workspace static analysis, formatting, documentation, and multi-package regression suites.

### C ABI Symbol Signatures and Unified `i32` Status Matrix

Every C ABI symbol below is exported from [lib.rs](../../packages/oxigraph/rust/src/lib.rs) inside `std::panic::catch_unwind` and declared in [bindings.dart](../../packages/oxigraph/lib/src/ffi/bindings.dart) with matching scalar and pointer widths:

| Symbol (`rust/src/lib.rs` <-> `lib/src/ffi/bindings.dart`) | Rust Parameters -> Return (`dart:ffi` `@Native` Type) | `isLeaf` | Phase |
| :--- | :--- | :--- | :--- |
| `oxi_rocksdb_is_supported` | `() -> u8` (`Uint8 Function()`) | `true` | 1 |
| `oxi_store_new` | `() -> *mut OxiStoreHandle` (`Pointer<OxiStoreHandle> Function()`) | `false` | 1 |
| `oxi_store_open` | `(path_ptr: *const u8, path_len: usize, max_open_files: u32, out_handle: *mut *mut OxiStoreHandle, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<Uint8>, Size, Uint32, Pointer<Pointer<OxiStoreHandle>>, Pointer<OxiBuffer>)`) | `false` | 1 |
| `oxi_store_open_read_only` | `(path_ptr: *const u8, path_len: usize, out_handle: *mut *mut OxiStoreHandle, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<Uint8>, Size, Pointer<Pointer<OxiStoreHandle>>, Pointer<OxiBuffer>)`) | `false` | 1 |
| `oxi_store_free` | `(handle: *mut OxiStoreHandle)` (`Void Function(Pointer<OxiStoreHandle>)`) | `false` | 1 |
| `oxi_store_backup` | `(handle: *const OxiStoreHandle, path_ptr: *const u8, path_len: usize, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Pointer<Uint8>, Size, Pointer<OxiBuffer>)`) | `false` | 1 |
| `oxi_store_flush` | `(handle: *const OxiStoreHandle, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Pointer<OxiBuffer>)`) | `false` | 1 |
| `oxi_store_optimize` | `(handle: *const OxiStoreHandle, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Pointer<OxiBuffer>)`) | `false` | 1 |
| `oxi_store_len` | `(handle: *const OxiStoreHandle, out_len: *mut i64, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Pointer<Int64>, Pointer<OxiBuffer>)`) | `false` | 1 |
| `oxi_store_query` / `oxi_store_update` | Existing `0.2.0` parameter signatures -> `i32` | `false` | 1 |
| `oxi_cancel_token_new` / `oxi_cancel_token_cancel` / `oxi_cancel_token_free` / `oxi_bytes_free` | Existing `0.2.0` parameter signatures | `true` | 1 |
| `oxi_store_gsp_head` | `(handle: *const OxiStoreHandle, is_named: u8, iri_ptr: *const u8, iri_len: usize, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Pointer<OxiBuffer>)`) | `false` | 2 |
| `oxi_store_gsp_get` | `(handle: *const OxiStoreHandle, is_named: u8, iri_ptr: *const u8, iri_len: usize, max_bytes: usize, max_triples: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Size, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 2 |
| `oxi_store_gsp_put` | `(handle: *const OxiStoreHandle, is_named: u8, iri_ptr: *const u8, iri_len: usize, nt_ptr: *const u8, nt_len: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 2 |
| `oxi_store_gsp_merge` | `(handle: *const OxiStoreHandle, is_named: u8, iri_ptr: *const u8, iri_len: usize, nt_ptr: *const u8, nt_len: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 2 |
| `oxi_store_gsp_create` | `(handle: *const OxiStoreHandle, iri_ptr: *const u8, iri_len: usize, nt_ptr: *const u8, nt_len: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 2 |
| `oxi_store_gsp_delete` | `(handle: *const OxiStoreHandle, is_named: u8, iri_ptr: *const u8, iri_len: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 2 |
| `oxi_store_load_bytes` | `(handle: *const OxiStoreHandle, fmt: u8, data_ptr: *const u8, data_len: usize, base_ptr: *const u8, base_len: usize, is_named_target: u8, target_ptr: *const u8, target_len: usize, max_quads: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Uint8, Pointer<Uint8>, Size, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 3 |
| `oxi_store_load_file` | `(handle: *const OxiStoreHandle, fmt: u8, path_ptr: *const u8, path_len: usize, base_ptr: *const u8, base_len: usize, is_named_target: u8, target_ptr: *const u8, target_len: usize, max_quads: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Uint8, Pointer<Uint8>, Size, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 3 |
| `oxi_store_bulk_load_file` | `(handle: *const OxiStoreHandle, fmt: u8, path_ptr: *const u8, path_len: usize, base_ptr: *const u8, base_len: usize, is_named_target: u8, target_ptr: *const u8, target_len: usize, rename_blank_nodes: u8, max_mem_mb: usize, num_threads: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Uint8, Pointer<Uint8>, Size, Uint8, Size, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 3 |
| `oxi_store_dump_bytes` | `(handle: *const OxiStoreHandle, fmt: u8, has_target: u8, is_named_target: u8, target_ptr: *const u8, target_len: usize, max_bytes: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Uint8, Uint8, Pointer<Uint8>, Size, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 3 |
| `oxi_store_dump_file` | `(handle: *const OxiStoreHandle, fmt: u8, path_ptr: *const u8, path_len: usize, has_target: u8, is_named_target: u8, target_ptr: *const u8, target_len: usize, token: *const OxiCancelToken, out_buf: *mut OxiBuffer) -> i32` (`Int32 Function(Pointer<OxiStoreHandle>, Uint8, Pointer<Uint8>, Size, Uint8, Uint8, Pointer<Uint8>, Size, Pointer<OxiCancelToken>, Pointer<OxiBuffer>)`) | `false` | 3 |

| Status (`i32`) | Meaning | Dart Exception Mapping in `StoreKernel` |
| :--- | :--- | :--- |
| `0` / `1` | Success (`1` = variant outcome: `.nt` graph query, `created`, `absent` / `notFound`, or `create` IRI collision) | Typed return value |
| `-1` | Invalid FFI pointer, UTF-8 slice, format tag, or IRI argument | `ArgumentError` |
| `-2` | SPARQL 1.2 query/update syntax error (1-based line and column only) | `SparqlSyntaxException` |
| `-3` | Non-storage runtime SPARQL evaluation, `i64` quad-count overflow (`store_len`), internal GSP N-Triples parse/serialize failure, or non-quota `dumpBytes`/`dumpGraphBytes` serialization failure | `SparqlEvaluationException` on `length`, SPARQL (`query`/`update`), and `GraphStore` calls; `OxigraphStorageException(category: ioError)` on `dumpBytes`/`dumpGraphBytes` (`KernelPanicDomain.storageOrIo`) |
| `-4` | Caught Rust panic across `catch_unwind` boundary | `SparqlEvaluationException` (with `'Native Oxigraph panic intercepted across FFI.'`) on `length`, SPARQL (`query`/`update`), and `GraphStore` calls; `OxigraphStorageException(category: ioError)` on `open*`, `backup`, `flush`, `optimize`, and `load*`/`bulkLoad*`/`dump*` calls |
| `-5` | Protocol `using-*` dataset conflicts with inline `USING` / `WITH` | `SparqlDatasetConflictException` |
| `-6` | Cooperative cancellation via `OxiCancelToken` (uncommitted work rolled back) | `OxigraphStoreStateError(OxigraphStoreStateReason.closed, ...)` when store is closing/closed; otherwise `SparqlEngineTimeoutException` |
| `-7` | Serialized output exceeded `maxResultBytes` | `SparqlEngineQuotaException(limitName: 'maxResultBytes')` |
| `-8` | Built with `rocksdb` feature disabled (`#[cfg(not(feature = "rocksdb"))]`) | `UnsupportedError` |
| `-9` | RDF 1.2 file or byte parse syntax error (1-based line/column + 0-based byte offset only) | `FormatException` |
| `-10` | `GraphStore.get` triple count exceeded `maxGraphTriples` | `SparqlEngineQuotaException(limitName: 'maxGraphTriples')` |
| `-11` | Transactional `load*` quad count exceeded `maxTransactionalQuads` | `SparqlEngineQuotaException(limitName: 'maxTransactionalQuads')` |
| `-20` .. `-29` | Path-scrubbed storage/file errors (`-20` `lockHeld`, `-21` `alreadyExists`, `-22` `notFound`, `-23` `permissionDenied`, `-24` `diskFull`, `-25` `tooManyOpenFiles`, `-26` `readOnlyFilesystem`, `-27` `incompatibleVersion`, `-28` `corrupted`, `-29` `ioError`) | `OxigraphStorageException` **uniformly across every `OxigraphStore` method** |

### Target Files to Create/Modify/Delete

#### 1. [rust-toolchain.toml](../../packages/oxigraph/rust/rust-toolchain.toml) (`packages/oxigraph/rust/rust-toolchain.toml`, Modify — Phase 1)

*   **Type / Scope**: Rust toolchain target configuration consumed by `package:native_toolchain_rust`.
*   **Rationale**: Unblocks build-hook toolchain target validation on macOS, Windows, and Linux ARM64, which currently fails because `targets` lists only `x86_64-unknown-linux-gnu`.
*   **Proposed Changes**: Keep `channel = "1.96.0"` and set `targets = ["x86_64-unknown-linux-gnu", "aarch64-unknown-linux-gnu", "x86_64-apple-darwin", "aarch64-apple-darwin", "x86_64-pc-windows-msvc", "aarch64-pc-windows-msvc"]`.

#### 2. [Cargo.toml](../../packages/oxigraph/rust/Cargo.toml) (`packages/oxigraph/rust/Cargo.toml`, Modify — Phase 1)

*   **Type / Scope**: Rust FFI wrapper crate manifest (`oxigraph_dart_ffi`).
*   **Rationale**: `RustBuilder` passes `--no-default-features` and `--features` to `oxigraph_dart_ffi` rather than `oxigraph`; declaring a crate-level default `rocksdb` feature forwards `oxigraph/rocksdb` while keeping `rdf-12` unconditional in both build modes.
*   **Proposed Changes**: Bump `version` to `"0.3.0"`, keep `oxigraph = { version = "=0.5.13", default-features = false, features = ["rdf-12"] }`, and add `[features] default = ["rocksdb"]` and `rocksdb = ["oxigraph/rocksdb"]`.

#### 3. [Cargo.lock](../../packages/oxigraph/rust/Cargo.lock) (`packages/oxigraph/rust/Cargo.lock`, Modify — Phase 1)

*   **Type / Scope**: Reproducible Cargo dependency lockfile.
*   **Rationale**: Records deterministic crate versions and checksums for the `rocksdb` dependency subgraph of `oxigraph` `=0.5.13` (`oxrocksdb-sys`, `bindgen`, `clang-sys`, `cc`, `libc`) alongside `oxigraph_dart_ffi` `0.3.0`.
*   **Proposed Changes**: Run `cargo check --manifest-path packages/oxigraph/rust/Cargo.toml` (pinning `prettyplease` to `0.2.37` via `cargo update -p prettyplease:0.3.0 --precise 0.2.37` so `bindgen 0.73.2`'s `syn 2` dependency compiles cleanly) so Cargo appends only the `rocksdb` dependency subgraph for `oxigraph_dart_ffi` `0.3.0` without upgrading pinned `oxigraph` (`=0.5.13`) or `oxrdfio` (`=0.2.7`).

#### 4. [build.dart](../../packages/oxigraph/hook/build.dart) (`packages/oxigraph/hook/build.dart`, Modify — Phase 1)

*   **Type / Scope**: Dart Native Assets build hook (`package:hooks` and `package:native_toolchain_rust`).
*   **Rationale**: Reads `hooks.user_defines.oxigraph.rocksdb` from the consumer's root `pubspec.yaml` so RocksDB builds by default while allowing pure-Rust builds when `rocksdb: false`.
*   **Proposed Changes**: Parse `input.userDefines['rocksdb']` (`null`, `true`, or `'true'` -> `true`; `false` or `'false'` -> `false`; any other value -> `ArgumentError.value`) and pass `enableDefaultFeatures: enableRocksDb` to `RustBuilder(assetName: 'src/ffi/bindings.dart', enableDefaultFeatures: enableRocksDb)` using only non-`@experimental` parameters.

#### 5. [ffi_buffer.rs](../../packages/oxigraph/rust/src/ffi_buffer.rs) (`packages/oxigraph/rust/src/ffi_buffer.rs`, Create — Phase 1)

*   **Type / Scope**: Shared Rust C-ABI buffer, RAII handle, slice-borrowing, and bounded memory writer module.
*   **Rationale**: Centralizes `OxiStoreHandle` (including RAII canonical-path unregistration on `Drop`), `OxiCancelToken`, `#[repr(C)] OxiBuffer`, `BoundedVecWriter`, and null-safe UTF-8 and raw-byte input borrowing across SPARQL, storage, GSP, and I/O modules.
*   **Proposed Changes**:
    *   Define `pub struct OxiStoreHandle { store: Option<Store>, registered_path: Option<PathBuf> }` with `pub(crate) fn store(&self) -> &Store`, `pub(crate) fn registered_path(&self) -> Option<&Path>`, and `impl Drop for OxiStoreHandle` that drops `self.store.take()` **first** (releasing RocksDB's OS `LOCK` and closing file descriptors) and calls `crate::storage::unregister_open_path(&path)` **second**.
    *   Move `pub struct OxiCancelToken(pub(crate) CancellationToken)`, `#[repr(C)] pub struct OxiBuffer` (`empty`, `from_vec`, `from_message`), `pub(crate) struct BoundedVecWriter`, `write_out_buffer`, `read_utf8_arg`, `parse_default_graphs`, and `parse_named_graphs` from [lib.rs](../../packages/oxigraph/rust/src/lib.rs).
    *   Add `#[allow(dead_code)] pub(crate) unsafe fn read_bytes_arg<'a>(ptr: *const u8, len: usize) -> Result<&'a [u8], ()>` (`#[allow(dead_code)]` keeps Phase 1 warning-free until Phase 2/3 modules call it) returning `Ok(&[])` when `len == 0`, returning `Err(())` when `len > 0 && ptr.is_null()`, and calling `std::slice::from_raw_parts(ptr, len)` otherwise (avoiding null-pointer undefined behavior on zero-length `Uint8List` slices).

#### 6. [storage.rs](../../packages/oxigraph/rust/src/storage.rs) (`packages/oxigraph/rust/src/storage.rs`, Create — Phase 1)

*   **Type / Scope**: Rust RocksDB lifecycle, in-process canonical-path conflict registry, maintenance, orphan-SST cleanup, snapshot `len`, and path-scrubbed storage error classification module.
*   **Rationale**: Encapsulates all `#[cfg(feature = "rocksdb")]` calls, `#[cfg(not(feature = "rocksdb"))]` `-8` stubs, `std::fs::canonicalize` RAII path locking, and path-scrubbed `-20..-29` error classification in one module.
*   **Proposed Changes**:
    *   Compile `OPEN_PATHS` (`static OPEN_PATHS: LazyLock<Mutex<HashMap<PathBuf, OpenMode>>>`, `enum OpenMode { ReadWrite, ReadOnly(usize) }`), `pub(crate) fn unregister_open_path(path: &Path)`, `pub(crate) fn cleanup_orphan_bulk_ssts(dir: &Path)`, `classify_storage_error`, `classify_io_error`, and `store_len` unconditionally across both `rocksdb` and `not(feature = "rocksdb")` builds. `OPEN_PATHS.lock()` is held only briefly for map lookup/insert/remove (never across `canonicalize`, `Store::open*`, or `Store` `Drop`), and decrementing `OpenMode::ReadOnly(1)` to `0` removes the `PathBuf` key from `OPEN_PATHS`:
        *   `cleanup_orphan_bulk_ssts(dir: &Path)`: scans direct directory entries of `dir` (`entry.file_type().is_ok_and(|ft| ft.is_file())`, never following symlinks) and best-effort unlinks (`let _ = std::fs::remove_file(...)`) any file whose name matches `bulk-<non_empty_ascii_digits>.sst` while leaving numeric RocksDB `<000123>.sst` files untouched.
        *   On `open_store` (`#[cfg(feature = "rocksdb")]`): run `std::fs::create_dir_all(path)` + `std::fs::canonicalize(path)` (mapping failures via `classify_io_error`), reject if `OPEN_PATHS` already contains `canonical_path` (`-20` `lockHeld`), insert `OpenMode::ReadWrite`, open `Store::open_with_options(path, StoreOptions::default().with_max_open_files(max_open_files))` (removing the `OPEN_PATHS` reservation on open error), call `cleanup_orphan_bulk_ssts(Path::new(path_str))`, and write `Box::into_raw(Box::new(OxiStoreHandle::new(store, Some(canonical_path))))` to `*out_handle`.
        *   On `open_read_only_store(path_str, out_handle, out_buf) -> i32` (`#[cfg(feature = "rocksdb")]`): run `std::fs::canonicalize(path)` (mapping missing paths via `classify_io_error` to `-22` `notFound`), reject if `OPEN_PATHS` holds `OpenMode::ReadWrite` (`-20` `lockHeld`), increment `OpenMode::ReadOnly(n)`, call `Store::open_read_only(path)` (decrementing/removing the key on failure), and write the `OxiStoreHandle` to `*out_handle`.
        *   On `backup_store(store, path_str, out_buf) -> i32` (`#[cfg(feature = "rocksdb")]`): check `OPEN_PATHS` if `std::fs::canonicalize(path)` succeeds (returning `-21` `alreadyExists` if active) and call `store.backup(path)`; implement `flush_store(store, out_buf) -> i32` (`store.flush()`) and `optimize_store(store, out_buf) -> i32` (`store.optimize()`).
    *   Implement `pub(crate) fn classify_storage_error(err: &StorageError) -> (i32, &'static str)` and `pub(crate) fn classify_io_error(err: &io::Error) -> (i32, &'static str)` returning static path-free English explanations in this exact precedence order (with zero external crate imports):
        1.  **Version skew (`-27` `incompatibleVersion`):** messages containing `"too recent version"`, `"outdated encoding version"`, `"upgrade read-only Oxigraph"`, or `"enable the rdf-12 Cargo feature"`.
        2.  **Missing directory or RocksDB manifest (`-22` `notFound`, checked before generic `Corruption`):** `io::ErrorKind::NotFound`, or messages containing `"CURRENT file does not exist"`, `"No such file or directory"`, `"The system cannot find the"`, or starting with `"NotFound:"`.
        3.  **Lock contention (`-20` `lockHeld`):** `io::ErrorKind::WouldBlock`, `#[cfg(windows)]` `raw_os_error()` in `(32, 33)` (`ERROR_SHARING_VIOLATION`, `ERROR_LOCK_VIOLATION`), or messages containing `"While lock file"`, `"Failed to lock file"`, `"Failed to create lock file"`, `"Failed to open lock file"`, `"being used by another process"`, `"lock hold by current process"`, or `"Failed to acquire lock"`.
        4.  **Existing target (`-21` `alreadyExists`):** `io::ErrorKind::AlreadyExists` or messages containing `"Directory exists"`, `"already exists"`, or `"File exists"`.
        5.  **Permission denied (`-23` `permissionDenied`):** `io::ErrorKind::PermissionDenied` or messages containing `"Permission denied"` or `"Access is denied"`.
        6.  **Disk full (`-24` `diskFull`):** `io::ErrorKind::StorageFull`, `#[cfg(any(target_os = "linux", target_os = "macos"))]` `raw_os_error() == Some(28)` (`ENOSPC`), `#[cfg(windows)]` `raw_os_error()` in `(39, 112)` (`ERROR_HANDLE_DISK_FULL`, `ERROR_DISK_FULL`), or messages containing `"No space left on device"` or `"not enough space on the disk"`.
        7.  **Too many open files (`-25` `tooManyOpenFiles`):** `#[cfg(any(target_os = "linux", target_os = "macos"))]` `matches!(raw_os_error(), Some(23 | 24))` (`ENFILE`, `EMFILE`), `#[cfg(windows)]` `raw_os_error() == Some(4)` (`ERROR_TOO_MANY_OPEN_FILES`), or messages containing `"Too many open files"` or `"file descriptors"`.
        8.  **Read-only filesystem (`-26` `readOnlyFilesystem`):** `io::ErrorKind::ReadOnlyFilesystem`, `#[cfg(windows)]` `raw_os_error() == Some(19)` (`ERROR_WRITE_PROTECT`), or messages containing `"Read-only file system"`.
        9.  **Physical corruption (`-28` `corrupted`):** remaining `StorageError::Corruption(_)` or messages starting with `"Corruption:"` or `"Column family "`.
        10. **Fallback (`-29` `ioError`):** all other storage and I/O errors.
    *   Under `#[cfg(not(feature = "rocksdb"))]`: compile `-8` stubs for `open_store`, `open_read_only_store`, `backup_store`, `flush_store`, and `optimize_store` writing `"Compiled without RocksDB support."`.
    *   Implement `store_len(store, out_len, out_buf) -> i32` calling `store.len()` (snapshot-based, safe on `openReadOnly`) and writing the `i64` quad count into `*out_len` (`0` on success, `-3` if `usize` overflows `i64::MAX`, `-20..-29` on storage failure).

#### 7. [sparql.rs](../../packages/oxigraph/rust/src/sparql.rs) (`packages/oxigraph/rust/src/sparql.rs`, Create — Phase 1)

*   **Type / Scope**: Rust W3C SPARQL 1.2 Query and transactional Update execution module.
*   **Rationale**: Separates SPARQL evaluation from C-ABI entry wrappers while routing underlying RocksDB storage errors through `classify_storage_error` instead of collapsing storage faults into `-3`.
*   **Proposed Changes**:
    *   Move query (`prepared.on_store(store)` snapshot evaluation) and transactional update (`store.start_transaction()`) logic plus `format_redacted_syntax_error` (`-2`) from [lib.rs](../../packages/oxigraph/rust/src/lib.rs), preserving dataset overrides, `USING`/`WITH` conflict detection (`-5`), `BoundedVecWriter` `max_result_bytes` enforcement (`-7`), and cancellation checks (`cancel_token.is_cancelled() -> -6`, checked before storage/evaluation error mapping).
    *   Define a shared `classify_query_eval_error(err: &QueryEvaluationError) -> (i32, &'static str)` helper invoked on **both** `prepared.on_store(store).execute()` errors and lazy `QueryResults::Solutions` / `QueryResults::Graph` iterator `Err(e)` branches (after checking `bounded.exceeded -> -7` and cancellation `-> -6`): downcast `QueryEvaluationError::Dataset(boxed)` via `boxed.downcast_ref::<StorageError>()` to `classify_storage_error` (`-20..-29`) and `boxed.downcast_ref::<io::Error>()` to `classify_io_error` (`-20..-29`), match `QueryEvaluationError::UnexpectedDefaultGraph | QueryEvaluationError::InvalidStorageTripleTerm` **unconditionally** (without `#[cfg(feature = "rdf-12")]`, since `oxigraph/rdf-12` is always enabled) to `-28` (`corrupted`), and map remaining evaluation errors to `-3`.
    *   On `oxi_store_update`, map `StorageError` from `store.start_transaction()`, `UpdateEvaluationError::Storage(err)` from `prepared.on_transaction(&mut tx).execute()` (which also captures `WHERE`-clause storage errors converted via `From<QueryEvaluationError>`), and `StorageError` from `tx.commit()` via `classify_storage_error` (`-20..-29`).

#### 8. [gsp.rs](../../packages/oxigraph/rust/src/gsp.rs) (`packages/oxigraph/rust/src/gsp.rs`, Create — Phase 2)

*   **Type / Scope**: Rust W3C Graph Store Protocol (`head`, `get`, `put`, `merge`, `create`, `delete`) FFI implementation module.
*   **Rationale**: Implements `O(log N)` single-quad prefix existence checks, `graphs_cf` cleanup, `RdfParser::rename_blank_nodes()` isolation, and Rust-side `max_graph_triples` and `max_result_bytes` quotas.
*   **Proposed Changes**:
    *   Add helpers `named_graph_has_quads_on_store(store, node) -> Result<bool, StorageError>` and `named_graph_has_quads_on_tx(tx, node) -> Result<bool, StorageError>` evaluating `.quads_for_pattern(None, None, None, Some(GraphNameRef::NamedNode(node))).next().transpose().map(|opt| opt.is_some())`. Across all six GSP entry points, return `-1` on invalid UTF-8 or `NamedNodeRef::new` graph IRI inputs, route all `StorageError` branches (after checking `cancel_token -> -6`) through `classify_storage_error` (`-20..-29`), and return `-3` on any unexpected `RdfParser` error over internal worker-encoded `nt_bytes`.
    *   `gsp_head`: returns `0` immediately when `is_named == 0` (default graph always exists); when `is_named != 0`, returns `0` if `named_graph_has_quads_on_store(store, node)?` is `true` and `1` if `false`.
    *   `gsp_get`: streams `store.quads_for_pattern(None, None, None, Some(graph_ref))` from a snapshot, polling `cancel_token` every 1,024 triples (`-6`), enforcing `count <= max_graph_triples` (`-10`), and serializing each quad as a triple via `serializer.serialize_triple(quad.as_ref())` (`RdfFormat::NTriples`) into `BoundedVecWriter(max_result_bytes)` (`-7`); returns `1` (empty buffer) when `is_named != 0 && count == 0`, and `0` otherwise.
    *   `gsp_put`: opens `store.start_transaction()`; when `is_named == 0`, calls `tx.clear_graph(GraphNameRef::DefaultGraph)` (`existed = true`); when `is_named != 0`, evaluates `existed = named_graph_has_quads_on_tx(&tx, node)?` and calls `tx.remove_named_graph(node)` if `nt_len == 0` else `tx.clear_graph(GraphNameRef::NamedNode(node))`. Parses non-empty `nt_bytes` via `RdfParser::from_format(RdfFormat::NTriples).rename_blank_nodes().without_named_graphs()` (attaching `.with_default_graph(node)` when `is_named != 0`), inserts quads polling `cancel_token` every 1,024 quads and before `tx.commit()` (`-6`), and returns `1` (`created`) strictly when `is_named != 0 && !existed && inserted_count > 0` (returning `0` `updated` otherwise).
    *   `gsp_merge`: opens `store.start_transaction()`, records `existed = if is_named != 0 { named_graph_has_quads_on_tx(&tx, node)? } else { true }`, parses and inserts `nt_bytes` via `RdfParser::from_format(RdfFormat::NTriples).rename_blank_nodes().without_named_graphs()` (with `.with_default_graph(node)` when `is_named != 0`), checks `cancel_token` before `tx.commit()` (`-6`), and returns `1` (`created`) strictly when `is_named != 0 && !existed && inserted_count > 0` (`0` `updated` otherwise).
    *   `gsp_create`: opens `store.start_transaction()`, checks `!tx.contains_named_graph(node)? && !named_graph_has_quads_on_tx(&tx, node)?` (returning `1` without mutating on collision), inserts `nt_bytes` via `RdfParser::from_format(RdfFormat::NTriples).rename_blank_nodes().without_named_graphs().with_default_graph(node)`, checks `cancel_token` before `tx.commit()` (`-6`), and returns `0`.
    *   `gsp_delete`: opens `store.start_transaction()`; when `is_named == 0`, calls `tx.clear_graph(GraphNameRef::DefaultGraph)`, checks `cancel_token`, commits, and returns `0` (`deleted`); when `is_named != 0`, checks `existed = named_graph_has_quads_on_tx(&tx, node)?`, unconditionally calls `tx.remove_named_graph(node)`, checks `cancel_token`, commits, and returns `0` (`deleted`) if `existed` else `1` (`notFound`).

#### 9. [io.rs](../../packages/oxigraph/rust/src/io.rs) (`packages/oxigraph/rust/src/io.rs`, Create — Phase 3)

*   **Type / Scope**: Rust dataset and single-graph RDF 1.2 loading (`load*`, `bulkLoad*`) and snapshot export (`dump*`) module.
*   **Rationale**: Streams RDF 1.2 parsing and serialization in Rust with cooperative cancellation, enforces `maxTransactionalQuads` and bounded `BulkLoader` memory and threads, preserves file-wide blank-node co-references, and writes atomic temp-file dumps without external crate dependencies.
*   **Proposed Changes**:
    *   Map FFI format tags (`0 -> RdfFormat::NQuads`, `1 -> RdfFormat::TriG`, `2 -> RdfFormat::NTriples`, `3 -> RdfFormat::Turtle`, else `-1`) and configure `RdfParser` with `.rename_blank_nodes()` (unconditional on `load_bytes`/`load_file`; gated on `rename_blank_nodes != 0` on `bulk_load_file`), optional `.with_base_iri(base_str)`, and (for tags `2` and `3`) `.without_named_graphs()` + `.with_default_graph(...)`.
    *   Implement `CancellableReader<R: Read>` polling `CancellationToken` on every `read` call—setting `cancelled = true` and returning `io::Error::other("cancelled")` (never `ErrorKind::Interrupted`)—and check `reader_cancelled || cancel_token.is_cancelled() -> -6` **before** invoking `classify_io_error` or `classify_storage_error` across all load and bulk-load error branches.
    *   Implement `format_redacted_rdf_syntax_error(&RdfSyntaxError)` inspecting `err.location()` (`Option<Range<TextPosition>>`) and formatting `range.start.line + 1`, `range.start.column + 1`, and `range.start.offset` with no input tokens (`-9`).
    *   Implement `load_bytes` and `load_file` (64 KiB `BufReader` over `File::open`), inserting quads into `store.start_transaction()`, checking `cancel_token` every 1,024 quads and immediately prior to `tx.commit()` (`-6`), and dropping `tx` with `-11` if parsed quads exceed `max_transactional_quads`.
    *   Implement `bulk_load_file` (`#[cfg(feature = "rocksdb")]`, returning `-8` otherwise): open `File` in a 64 KiB `BufReader` wrapped in `CancellableReader`, configure `store.bulk_loader().with_max_memory_size_in_megabytes(max_mem_mb).with_num_threads(num_threads)` (retaining `atomic: true`), feed a cancellable quad iterator into `loader.load_ok_quads(...)`, re-check `cancel_token` before `loader.commit()`, and on **any non-zero status return**, explicitly `drop(loader)` (joining worker threads and unlinking recorded SSTables) **and** invoke `if let Some(dir) = handle.registered_path() { crate::storage::cleanup_orphan_bulk_ssts(dir); }` so half-written `bulk-<digits>.sst` files left by `SstFileWriter::drop` on mid-write `ENOSPC` / I/O errors are unlinked immediately under `exclusiveBarrier`.
    *   Implement `dump_bytes` (`BoundedVecWriter(max_bytes)` -> `-7`, polling `cancel_token` every 1,024 items -> `-6`, non-quota `RdfSerializer` errors -> `-3`) and `dump_file`:
        *   Use `serializer.serialize_quad(&quad)` when `has_target == 0` (dataset formats `0` and `1`) and `serializer.serialize_triple(quad.as_ref())` when `has_target != 0` (single-graph formats `2` and `3`, avoiding `oxrdfio`'s non-default-graph `serialize_quad` rejection).
        *   In `dump_file`: return `-29` (`OxigraphStorageErrorCategory.ioError`, path-free static message) upfront if `path_str.ends_with('/') || path_str.ends_with('\\') || path.file_name().is_none() || path.is_dir()`; resolve `parent = path.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or_else(|| Path::new("."))`; truncate the destination filename prefix to at most 64 UTF-8 bytes on a char boundary and create a sibling temporary file `.<prefix>.oxitmp-<pid>-<seq>-<hash>` using `std::process::id()`, a `static AtomicU64`, and `std::hash::RandomState` opened with `OpenOptions::new().write(true).create_new(true)` inside an RAII unlink guard; stream through a 64 KiB `BufWriter<File>` polling `cancel_token` every 1,024 items; finalize `serializer.finish()`, `bw.flush()`, `bw.into_inner()` (classifying `into_err.error()` via `classify_io_error` on flush failure), `file.sync_all()`, and `drop(file)` (closing `File` prior to `rename` for Windows compatibility); re-check `if cancel_token.is_cancelled() { return -6; }` (with the RAII unlink guard still armed so buffered Turtle/TriG serializers never overwrite `path` after cancellation); execute `std::fs::rename(&tmp_path, path)` (mapping errors via `classify_io_error`); and disarm the RAII unlink guard.

#### 10. [lib.rs](../../packages/oxigraph/rust/src/lib.rs) (`packages/oxigraph/rust/src/lib.rs`, Modify — Phase 1/2/3)

*   **Type / Scope**: Crate root and `#[unsafe(no_mangle)] pub extern "C"` symbol export table.
*   **Rationale**: Wraps every exported C ABI function in a uniform `std::panic::catch_unwind` (`-4`) FFI boundary matching the `C ABI Symbol Signatures` table above while delegating domain logic to `ffi_buffer`, `storage`, `sparql`, `gsp`, and `io`.
*   **Proposed Changes**:
    *   `[Phase 1]` Declare `mod ffi_buffer; mod sparql; mod storage;` and export `oxi_rocksdb_is_supported`, `oxi_store_new`, `oxi_store_open`, `oxi_store_open_read_only`, `oxi_store_free`, `oxi_store_backup`, `oxi_store_flush`, `oxi_store_optimize`, `oxi_store_len`, `oxi_store_update`, `oxi_store_query`, `oxi_cancel_token_new`, `oxi_cancel_token_cancel`, `oxi_cancel_token_free`, and `oxi_bytes_free`.
    *   `[Phase 2]` Declare `mod gsp;` and export `oxi_store_gsp_head`, `oxi_store_gsp_get`, `oxi_store_gsp_put`, `oxi_store_gsp_merge`, `oxi_store_gsp_create`, and `oxi_store_gsp_delete`.
    *   `[Phase 3]` Declare `mod io;` and export `oxi_store_load_bytes`, `oxi_store_load_file`, `oxi_store_bulk_load_file`, `oxi_store_dump_bytes`, and `oxi_store_dump_file`.

#### 11. [bindings.dart](../../packages/oxigraph/lib/src/ffi/bindings.dart) (`packages/oxigraph/lib/src/ffi/bindings.dart`, Modify — Phase 1/2/3)

*   **Type / Scope**: Low-level `dart:ffi` `@Native` declarations (`package:oxigraph` internal).
*   **Rationale**: Mirrors [lib.rs](../../packages/oxigraph/rust/src/lib.rs) signatures from the `C ABI Symbol Signatures` table and switches `oxi_store_free` to `isLeaf: false` so RocksDB shutdown never blocks Dart VM GC safepoints.
*   **Proposed Changes**:
    *   `[Phase 1]` Update the file-level maintainer guide comment (removing `[oxi_store_free]` from the `isLeaf: true` list and noting `[Uint32]`); change `oxi_store_free` to `@Native<Void Function(Pointer<OxiStoreHandle>)>()` (`isLeaf: false`) and update its doc comment; update `oxi_store_len` to `@Native<Int32 Function(Pointer<OxiStoreHandle>, Pointer<Int64>, Pointer<OxiBuffer>)>()`; add `@Native<Uint8 Function()>(isLeaf: true)` for `oxi_rocksdb_is_supported`; and add `@Native` (`isLeaf: false`) declarations for `oxi_store_open`, `oxi_store_open_read_only`, `oxi_store_backup`, `oxi_store_flush`, and `oxi_store_optimize`.
    *   `[Phase 2]` Add `@Native` (`isLeaf: false`) declarations for `oxi_store_gsp_head`, `oxi_store_gsp_get`, `oxi_store_gsp_put`, `oxi_store_gsp_merge`, `oxi_store_gsp_create`, and `oxi_store_gsp_delete`.
    *   `[Phase 3]` Add `@Native` (`isLeaf: false`) declarations for `oxi_store_load_bytes`, `oxi_store_load_file`, `oxi_store_bulk_load_file`, `oxi_store_dump_bytes`, and `oxi_store_dump_file`.

#### 12. `packages/oxigraph/lib/src/cancellable_permit_queue.dart` (Delete — Phase 1)

*   **Type / Scope**: Legacy single-mode FIFO permit queue (`package:oxigraph` internal).
*   **Rationale**: Two separate `CancellablePermitQueue` instances cannot coordinate exclusive reader and writer draining for `bulkLoadFile` without multi-queue deadlock risks.
*   **Proposed Changes**: Delete file after replacing it with [permit_coordinator.dart](../../packages/oxigraph/lib/src/permit_coordinator.dart) (Item 13).

#### 13. [permit_coordinator.dart](../../packages/oxigraph/lib/src/permit_coordinator.dart) (`packages/oxigraph/lib/src/permit_coordinator.dart`, Create — Phase 1)

*   **Type / Scope**: Unified Read / Write / Exclusive FIFO permit coordinator (`package:oxigraph` internal).
*   **Rationale**: Enforces MVCC concurrent `sharedRead` (`1..maxConcurrentQueries`) and `serializedWrite` (`0..1`) alongside FIFO-fenced `exclusiveBarrier` draining with `O(1)` timeout unwind.
*   **Proposed Changes**:
    *   Define `enum PermitMode { sharedRead, serializedWrite, exclusiveBarrier }` and `final class PermitCoordinator`.
    *   Track `_activeReads`, `_activeWrite`, `_activeExclusive`, `_isClosed`, and a single `LinkedList<_PermitWaiter>`.
    *   Implement `Future<void> acquire(PermitMode mode, {required String operation, required String target, Duration? timeout})` (enqueuing into `_waiters` and calling `_pumpWaiters()` synchronously, returning `Future<void>.value()` immediately when granted on the fast path without arming any `Timer`) and `void release(PermitMode mode)` calling `_pumpWaiters()`.
    *   In `_pumpWaiters()`, return immediately if `_isClosed || _activeExclusive`; otherwise scan `_waiters` in FIFO order **stopping at the first `PermitMode.exclusiveBarrier` entry**: grant `exclusiveBarrier` only when it sits at `_waiters.first` and `_activeReads == 0 && !_activeWrite && !_activeExclusive`; otherwise grant every compatible `sharedRead` (`_activeReads < maxConcurrentQueries`) and `serializedWrite` (`!_activeWrite`) waiter positioned ahead of the first `exclusiveBarrier` fence.
    *   Implement `O(1)` timer expiry unlinking (calling `_pumpWaiters()` so waiters behind a timed-out `exclusiveBarrier` wake immediately) and `void close()` rejecting queued waiters with `OxigraphStoreStateError(OxigraphStoreStateReason.closed, 'OxigraphStore has already been closed.')`.

#### 14. [storage_exception.dart](../../packages/oxigraph/lib/src/storage_exception.dart) (`packages/oxigraph/lib/src/storage_exception.dart`, Create — Phase 1)

*   **Type / Scope**: Public typed state error and categorized storage exception types (`package:oxigraph`).
*   **Rationale**: Distinguishes `closed`, `readOnly`, and `notPersistent` `StateError` causes and maps `-20..-29` Rust storage error codes into path-scrubbed `OxigraphStorageException` categories implementing `SparqlException`.
*   **Proposed Changes**:
    *   Import `SparqlException`, `SparqlEngineException`, and (from `[Phase 2]`) `GraphStore` from `package:sparql/sparql.dart`, `formatDiagnosticExcerpt` from `package:rdf_dart/rdf_dart.dart`, and `'oxigraph_store.dart'` (so `[OxigraphStore]` doc links pass `dart doc`'s `unresolved-doc-reference` gate in Phase 1; never import `package:sparql/src/...`).
    *   Define `enum OxigraphStoreStateReason { closed, readOnly, notPersistent }` and `final class OxigraphStoreStateError extends StateError` (`final OxigraphStoreStateReason reason; OxigraphStoreStateError(this.reason, super.message);`). Use backticked code spans (`` `GraphStore` ``, `` `bulkLoadFile` ``, `` `bulkLoadGraphFile` ``) in `[Phase 1]` doc comments until `[Phase 2]` re-exports and imports `GraphStore` (`[GraphStore]`) and `[Phase 3]` adds `[OxigraphStore.bulkLoadFile]` and `[OxigraphStore.bulkLoadGraphFile]`.
    *   Define `enum OxigraphStorageErrorCategory` (all 10 categories from Technical Plan Section 7) and `final class OxigraphStorageException implements SparqlException` with a non-`const` constructor `{required String operation, required this.category, required String message, String target = 'oxigraph://disk'}` sanitizing `this.operation = formatDiagnosticExcerpt(operation, maxCodeUnits: 120)`, `@override final String redactedTarget` (stripping `?query` and `#fragment` unconditionally across any scheme on `target` before `formatDiagnosticExcerpt(..., maxCodeUnits: 512)`), `@override final String message` (scrubbing `?query` and `#fragment` suffixes on embedded `http(s)://` URL tokens in `message` before `formatDiagnosticExcerpt(..., maxCodeUnits: 512)`), and `@override String toString() => 'OxigraphStorageException(${category.name}): $message';`.
    *   Add package-internal `OxigraphStorageException storageExceptionFromStatus(int status, {required String operation, required String target, required String fallbackDetail})` mapping `-20..-29` (and `-4` native panic on lifecycle, maintenance, and I/O calls).

#### 15. [rdf_io_format.dart](../../packages/oxigraph/lib/src/rdf_io_format.dart) (`packages/oxigraph/lib/src/rdf_io_format.dart`, Create — Phase 3)

*   **Type / Scope**: Public dataset and single-graph RDF 1.2 format enums (`package:oxigraph`).
*   **Rationale**: Prevents invalid `(datasetFormat, graphTarget)` combinations at compile time and provides deterministic file-extension inference for `*File` I/O methods without adding `package:path`.
*   **Proposed Changes**:
    *   Define `enum RdfDatasetFormat` (`nquads`: `mediaType: 'application/n-quads'`, `fileExtensions: ['.nq', '.nquads']`, FFI code `0`; `trig`: `mediaType: 'application/trig'`, `fileExtensions: ['.trig']`, FFI code `1`) with `static RdfDatasetFormat? tryFromPath(String path)`.
    *   Define `enum RdfGraphFormat` (`ntriples`: `mediaType: 'application/n-triples'`, `fileExtensions: ['.nt', '.ntriples']`, FFI code `2`; `turtle`: `mediaType: 'text/turtle'`, `fileExtensions: ['.ttl', '.turtle']`, FFI code `3`) with `static RdfGraphFormat? tryFromPath(String path)`.
    *   Implement `tryFromPath` by extracting the basename substring after the last `'/'` or `'\\'` separator and matching known extensions case-insensitively (`toLowerCase()`) while requiring `basename.length > ext.length` (so stemless dotfiles such as `'.ttl'` return `null`), returning `null` when no known extension matches.

#### 16. [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart) (`packages/oxigraph/lib/src/store_kernel.dart`, Create — Phase 1/2/3)

*   **Type / Scope**: Internal `Finalizable` native handle, token and isolate dispatcher, and FFI marshaling kernel (`package:oxigraph` internal).
*   **Rationale**: Isolates all `Pointer<OxiStoreHandle>`, `NativeFinalizer`, `_inFlight`, `OxiCancelToken`, and top-level `Isolate.run` closure-capture invariants into one file so `OxigraphStore` stays free of pointer lifecycle management.
*   **Proposed Changes**:
    *   `[Phase 1]` Implement `final class StoreKernel implements Finalizable` (attaching `_storeFinalizer` to `Native.addressOf(oxi_store_free)` with `detach: this`):
        *   Static worker-isolate `open` and `openReadOnly` launchers supporting optional `{Duration? timeout}`: if `timeout` expires before the open isolate returns, reject the caller `Future` with `SparqlEngineTimeoutException` and attach `.then(...)` to the background open isolate `Future` to dispatch `_spawnFreeIsolate(handleAddr)` whenever `status == 0 && handleAddr != 0`.
        *   Worker-isolate `close()` waiting for `_inFlight == 0`, swapping `_handle` to `nullptr`, calling `_storeFinalizer.detach(this)`, and awaiting `_spawnFreeIsolate(ptrAddr)`.
        *   Generic `runWithPermit<T>(PermitMode mode, {required bool cancellable, ...})` managing `Stopwatch` budgets, post-`await` closure re-check (`OxigraphStoreStateError(OxigraphStoreStateReason.closed, ...)`), and releasing **both `_inFlight` and `mode` exclusively inside `isolateFuture.whenComplete(...)`**. When `cancellable: true` (`query`, `update`, `gspGet`, `gspPut`, `gspMerge`, `gspCreate`, `gspDelete`, `load*`, `bulkLoad*`, `dump*`), allocate `OxiCancelToken`, signal `oxi_cancel_token_cancel` on deadline expiry, and await `isolateFuture` before translating Phase 1 status codes (`0`, `1`, `-1..-8`, `-20..-29`). When `cancellable: false` (`length`, `backup`, `flush`, `optimize`, `gspHead`), race `isolateFuture` against a remaining-budget `Timer`/`Completer` to reject the caller's `Future` early with `SparqlEngineTimeoutException` while `isolateFuture.whenComplete(...)` holds `_inFlight` and `mode`. Throw `OxigraphStorageException` uniformly on `-20..-29` and `OxigraphStoreStateError(closed)` on `-6` close cancellation.
        *   Top-level worker-isolate spawners for `open`, `openReadOnly`, `free`, `backup`, `flush`, `optimize`, `length`, `query`, and `update`.
    *   `[Phase 2]` Extend status mapping with `-10` (`SparqlEngineQuotaException(limitName: 'maxGraphTriples', observed: null)`) and add worker-isolate spawners and `StoreKernel` entry points for `gspHead`, `gspGet` (decoding UTF-8 N-Triples into `UnmodifiableGraphView(InMemoryGraph)` on the worker isolate), `gspPut` and `gspMerge` (streaming snapshotted `List<Triple>` through `ntriples.encoder.encodeTo` into a chunked `utf8.encoder.startChunkedConversion` sink backed by `BytesBuilder(copy: false)` without allocating a monolithic UTF-16 `String`), `gspCreate` (encoding `List<Triple>` once via the chunked UTF-8 sink and running the 128-bit CSPRNG candidate-IRI collision retry loop via `Random.secure()`—falling back to `Random()` on `UnsupportedError`—on status `1` inside the worker isolate under the single `serializedWrite` permit), and `gspDelete`.
    *   `[Phase 3]` Extend status mapping with `-9` (`FormatException`) and `-11` (`SparqlEngineQuotaException(limitName: 'maxTransactionalQuads', observed: null)`) and add worker-isolate spawners and `StoreKernel` entry points for `loadBytes` (materializing `TransferableTypedData` inside the worker isolate), `loadFile`, `bulkLoadFile` (forwarding `renameBlankNodes`), `dumpBytes` (routing non-quota `-3` fallback errors under `KernelPanicDomain.storageOrIo` to `OxigraphStorageException(category: ioError)`), and `dumpFile`.
    *   Expose a package-internal `translateStatusForTest(...)` helper so unit tests can verify unreachable-from-public-API status branches (`-8 -> UnsupportedError`, `-4` panic routing) deterministically.

#### 17. `packages/oxigraph/lib/src/oxigraph_base.dart` (Delete — Phase 1)

*   **Type / Scope**: `0.2.0` single-file `OxigraphStore` and FFI isolate implementation (`package:oxigraph` internal).
*   **Rationale**: Replaced by [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart) and [store_kernel.dart](../../packages/oxigraph/lib/src/store_kernel.dart).
*   **Proposed Changes**: Delete file in Phase 1 after migrating all `OxigraphStore` APIs to [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart) and updating `{@canonicalFor}` in [oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart).

#### 18. [oxigraph_store.dart](../../packages/oxigraph/lib/src/oxigraph_store.dart) (`packages/oxigraph/lib/src/oxigraph_store.dart`, Create — Phase 1/2/3)

*   **Type / Scope**: Public `OxigraphStore` facade (`package:oxigraph`).
*   **Rationale**: Exposes synchronous precondition checks, store mode properties, SPARQL 1.2 executors, W3C `GraphStore` methods, RocksDB lifecycle and maintenance methods, and RDF 1.2 loading, bulk loading, and snapshot export methods.
*   **Proposed Changes**:
    *   `[Phase 1]` Implement `OxigraphStore.memory`, `OxigraphStore.open` (clamping `maxOpenFiles > 0x7fffffff` to `0x7fffffff` after checking `>= 48`), `OxigraphStore.openReadOnly` (setting `isPersistent = true`, `isReadOnly = true`, and `maxTransactionalQuads = defaultMaxTransactionalQuads`), `isRocksDbSupported`, `final bool isPersistent`, `final bool isReadOnly`, `isClosed`, `baseIri`, precomputed `?query`-stripped `_queryStrippedBaseIri` (forwarded to `query` and `update` as well as used to derive `_redactedTarget`), quota fields and constants (using backticked code spans for Phase 2/3 method names in Phase 1 `///` doc comments), `length`, `query`, `select`, `ask`, `construct`, `describe`, `update`, `backup`, `flush`, `optimize`, and `close` using non-`async` outer wrappers and enforcing `_checkOpen()`, `_checkWritable()`, `_checkPersistentWritable()` (`OxigraphStoreStateError`), `_validateTimeout`, path-free `_validatePath` (`path.trim().isEmpty`, NUL, unpaired surrogates), and `_validateSparqlText` (unpaired surrogates only).
    *   `[Phase 2]` Add `implements GraphStore` (`head`, `get`, `put`, `merge`, `create`, `delete`), pre-snapshot `graph.length <= maxGraphTriples` checks (`SparqlEngineQuotaException` with `observed: graph.length`) and synchronous `graph.triples.toList(growable: false)` snapshotting on `put`/`merge`/`create`, and 3-tier `create` mint-prefix resolution via `_tryFormatMintBasePrefix(Iri)` (`isAbsoluteIri && !hasUserInfo && !hasQuery && !hasFragment`, `((host?.isNotEmpty ?? false) || path.startsWith('/'))`, `toUriString()` ASCII host check, returning `value.endsWith('/') ? value : '$value/'` across Tier 1 per-call `baseIri` -> Tier 2 `_queryStrippedBaseIri` -> Tier 3 `'https://sparql.invalid/.well-known/genid/'`).
    *   `[Phase 3]` Add non-`async` outer wrappers for `load`, `loadGraph` (synchronously capturing `TransferableTypedData.fromList(<Uint8List>[bytes])`), `loadFile`, `loadGraphFile`, `bulkLoadFile`, `bulkLoadGraphFile` (including `{bool renameBlankNodes = true}`), `dumpBytes`, `dumpFile`, `dumpGraphBytes`, and `dumpGraphFile`, enforcing synchronous `_validatePath` and path-free `tryFromPath` resolution on `*File` methods, `_validateTimeout`, per-call `baseIri` validation (`isAbsoluteIri && !hasUserInfo && !hasQuery && !hasFragment`, falling back to `_queryStrippedBaseIri`), and `bulkLoad*` `numThreads >= 1` / `maxMemoryMegabytes >= 16 && >= numThreads` `RangeError` checks.

#### 19. [oxigraph.dart](../../packages/oxigraph/lib/oxigraph.dart) (`packages/oxigraph/lib/oxigraph.dart`, Modify — Phase 1/2/3)

*   **Type / Scope**: Single public package barrel (`package:oxigraph/oxigraph.dart`).
*   **Rationale**: Exposes `OxigraphStore`, storage exceptions, RDF I/O format enums, and re-exported `package:sparql` SPARQL and GSP contracts so `dart analyze --fatal-infos` and `dart doc` pass at every phase checkpoint.
*   **Proposed Changes**:
    *   `[Phase 1]` Update imports, explicit per-symbol `{@canonicalFor}` tags, library `///` `[Symbol]` doc-comment references, and `export` directives for `src/oxigraph_store.dart` (`OxigraphStore`) and `src/storage_exception.dart` (`OxigraphStorageException`, `OxigraphStorageErrorCategory`, `OxigraphStoreStateError`, `OxigraphStoreStateReason`).
    *   `[Phase 2]` Re-export `GraphStore`, `GspGraphTarget`, `GspDefaultGraphTarget`, `GspNamedGraphTarget`, `GraphHeadInfo`, `GraphWriteOutcome`, `GraphDeleteOutcome`, `GraphStoreException`, `GraphStoreFormatException`, `GraphStoreQuotaException`, `GraphStoreStatusException`, `GraphStoreTimeoutException`, and `GraphStoreTransportException` from `package:sparql/sparql.dart`, and reference `GraphStore` in the library `///` doc comment.
    *   `[Phase 3]` Add import, explicit `{@canonicalFor}` tags, library `///` `[RdfDatasetFormat]` and `[RdfGraphFormat]` doc-comment references, and `export` directive for `src/rdf_io_format.dart`.

#### 20. [oxigraph_test.dart](../../packages/oxigraph/test/oxigraph_test.dart) (`packages/oxigraph/test/oxigraph_test.dart`, Modify — Phase 1)

*   **Type / Scope**: Core in-memory SPARQL 1.2 FFI, dataset override, quota, concurrency, and rollback unit test suite.
*   **Rationale**: Verifies existing `0.2.0` `OxigraphStore.memory()` behaviors while asserting `isPersistent`, `isReadOnly`, `isClosed`, and `OxigraphStoreStateError` (`closed` and `notPersistent`) contracts.
*   **Proposed Changes**: Retain all existing `0.2.0` test cases and add assertions verifying `isPersistent == false`, `isReadOnly == false`, `isClosed == false` before `close()` and `isClosed == true` after `close()`, `?query` stripping on store-level `baseIri` during `update('INSERT DATA { <#item> <https://example.org/p> 1 }')` / `ask('ASK { <#item> <https://example.org/p> 1 }')`, synchronous `OxigraphStoreStateError` with `OxigraphStoreStateReason.notPersistent` when calling `backup`, `flush`, or `optimize` on `OxigraphStore.memory()`, and `OxigraphStoreStateError` with `OxigraphStoreStateReason.closed` (`isA<StateError>()`) after `close()`.

#### 21. [oxigraph_persistence_test.dart](../../packages/oxigraph/test/oxigraph_persistence_test.dart) (`packages/oxigraph/test/oxigraph_persistence_test.dart`, Create — Phase 1)

*   **Type / Scope**: RocksDB lifecycle, Rust RAII canonical-path conflict registry, cross-process OS lock, maintenance, and `OxigraphStorageException` test suite.
*   **Rationale**: Validates every Phase 1 persistence invariant, shutdown path, mode guard, and path-scrubbing requirement on disk while remaining runnable under `rocksdb: false`.
*   **Proposed Changes**:
    *   Gate RocksDB-dependent test groups with `skip: OxigraphStore.isRocksDbSupported ? null : 'Compiled without RocksDB support'`.
    *   Test `OxigraphStore.open` creation, write durability across `close()` and reopen, `maxOpenFiles < 48` `RangeError`, and startup removal of injected `bulk-987654321.sst` regular files without modifying or deleting RocksDB `<number>.sst` files.
    *   Test in-process canonical-path conflict checks (including symlinks to the same directory): `open` + `open`, `open` + `openReadOnly`, and `openReadOnly` + `open` all throw `OxigraphStorageException(category: lockHeld)` containing no raw filesystem path text, while two concurrent `openReadOnly` handles on a `backup()` snapshot succeed.
    *   Resolve `packageRoot` dynamically via `(await Isolate.resolvePackageUri(Uri.parse('package:oxigraph/oxigraph.dart')))!.resolve('../').toFilePath()` (working identically whether `dart test` runs from the workspace root or `packages/oxigraph`) and spawn a short-lived OS child process via `Process.start(Platform.resolvedExecutable, const <String>['run', 'test/oxigraph_persistence_test.dart'], workingDirectory: packageRoot, environment: <String, String>{...Platform.environment, 'OXIGRAPH_LOCK_HOLDER_DIR': dbDirPath})` where `Future<void> main() async` handles `'OXIGRAPH_LOCK_HOLDER_DIR'` over a `stdin`/`stdout` handshake and returns before registering any `package:test` groups; verify cross-process `OxigraphStore.open(dir)` throws `OxigraphStorageException(category: lockHeld)` with path-scrubbed `message` and `redactedTarget`.
    *   Test `backup` (succeeding on a new target directory, throwing `alreadyExists` on an existing directory or active store path), `flush`, `optimize`, `openReadOnly` (`query` and `length` succeeding via snapshot readers; missing directory throwing `notFound`), synchronous `OxigraphStoreStateError` precedence (`closed` before `readOnly` and `notPersistent`), and direct unit tests of `StoreKernel.translateStatusForTest` for `-8 -> UnsupportedError` and `-4` panic mapping.

#### 22. [oxigraph_gsp_test.dart](../../packages/oxigraph/test/oxigraph_gsp_test.dart) (`packages/oxigraph/test/oxigraph_gsp_test.dart`, Create — Phase 2)

*   **Type / Scope**: `OxigraphStore` `GraphStore` contract, quad-store existence parity, blank-node isolation, quota, and shared `/sparql` + `/store` integration test suite.
*   **Rationale**: Exercises every `GraphStore` contract edge case across both `OxigraphStore.memory()` and `OxigraphStore.open(tempDir)`.
*   **Proposed Changes**:
    *   Run a parameterized `GraphStore` contract suite over `memory()` and (gated by `OxigraphStore.isRocksDbSupported`) `open()` covering `head`, `get`, `put`, `merge`, `create`, and `delete`, synchronous preconditions (`closed`, `readOnly`, `timeout <= Duration.zero`, empty `create`, invalid `create(baseIri: ...)`), Unicode/opaque store `baseIri` fallback on `create`, and post-call mutation isolation of the caller's input `Graph`.
    *   Verify SPARQL/GSP quad-store parity: emptying a named graph via `store.update('DELETE WHERE { GRAPH <g> { ?s ?p ?o } }')` makes `head(<g>)` and `get(<g>)` return `null`; after `CREATE GRAPH <g>`, `head(<g>)` and `get(<g>)` continue to return `null` until populated; `delete(<g>)` and `put(<g>, InMemoryGraph())` purge `graphs_cf` (`ASK { GRAPH <g> {} }` returns `false`).
    *   Verify standardizing blank nodes apart across sequential `merge`, `put`, and `create` calls while preserving intra-graph blank-node co-references, `maxGraphTriples` `SparqlEngineQuotaException` (`observed: graph.length`) on `put`/`merge`/`create` and `maxResultBytes`/`maxGraphTriples` `SparqlEngineQuotaException` on `get`, and one shared `OxigraphStore` serving both `SparqlHttpHandler` (`/sparql`, store `baseIri` with `?query`) and `GspHttpHandler` (`/store`, per-call `baseIri` minting `/store/<id>` `201 Location` headers, including Unicode IRI path segments).

#### 23. [generate_w3c_gsp_tests.dart](../../packages/oxigraph/tool/generate_w3c_gsp_tests.dart) (`packages/oxigraph/tool/generate_w3c_gsp_tests.dart`, Create — Phase 2)

*   **Type / Scope**: Offline W3C GSP conformance test code generator (`packages/oxigraph/tool/`).
*   **Rationale**: Generates standalone Dart conformance tests without runtime `specs/` dependencies for all 14 official W3C GSP test scripts calling `GspHttpHandler.handle(...)` directly (requiring neither `package:http` nor `package:http_parser` in `packages/oxigraph`).
*   **Proposed Changes**:
    *   Decode [manifest.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest.ttl) (resolving paths relative to the repository root, sharing [w3c_test_codegen.dart](../../packages/rdf_dart/tool/w3c_test_codegen.dart), and following [generate_w3c_gsp_tests.dart](../../packages/sparql/tool/generate_w3c_gsp_tests.dart)'s `mf:include` traversal across [manifest-direct.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest-direct.ttl) and [manifest-indirect.ttl](../../specs/rdf-tests-main/sparql/sparql11/graph-store-protocol/manifest-indirect.ttl) plus discovery of unlinked `mf:GraphStoreProtocolTest` subjects such as `gsp:head_non_existing_direct` sorted by IRI code point, asserting 14 total scripts).
    *   Support `--check` drift verification and generate [w3c_gsp_test.dart](../../packages/oxigraph/test/w3c_gsp_test.dart) executing all 14 W3C scripts via `GspHttpHandler.handle(...)` and `areGraphsIsomorphic` (`package:rdf_dart/isomorphism.dart`) against both `OxigraphStore.memory(baseIri: storeIri)` and (gated by `OxigraphStore.isRocksDbSupported`) `await OxigraphStore.open(tempDir.path, baseIri: storeIri)`.

#### 24. [w3c_gsp_test.dart](../../packages/oxigraph/test/w3c_gsp_test.dart) (`packages/oxigraph/test/w3c_gsp_test.dart`, Create — Phase 2)

*   **Type / Scope**: Generated W3C SPARQL 1.1 / 1.2 Graph Store Protocol conformance test suite (`@TestOn('vm')`).
*   **Rationale**: Verifies 14/14 W3C GSP specification conformance on both in-memory and persistent RocksDB `OxigraphStore` backends (28 total conformance runs).
*   **Proposed Changes**: Generate [w3c_gsp_test.dart](../../packages/oxigraph/test/w3c_gsp_test.dart) via `(cd packages/oxigraph && dart run tool/generate_w3c_gsp_tests.dart)` with the W3C 3-Clause BSD attribution header.

#### 25. [.pubignore](../../packages/oxigraph/.pubignore) (`packages/oxigraph/.pubignore`, Modify — Phase 2)

*   **Type / Scope**: Pub package publish exclusion list.
*   **Rationale**: Matches the existing exclusion of generated W3C test suites (`test/w3c_sparql_protocol_test.dart`) from published tarballs.
*   **Proposed Changes**: Append `test/w3c_gsp_test.dart`.

#### 26. [oxigraph_io_test.dart](../../packages/oxigraph/test/oxigraph_io_test.dart) (`packages/oxigraph/test/oxigraph_io_test.dart`, Create — Phase 3)

*   **Type / Scope**: Dataset and single-graph RDF 1.2 `load*`, `bulkLoad*`, `dump*`, quota, atomic rollback, and `PermitCoordinator` `exclusiveBarrier` test suite.
*   **Rationale**: Verifies lossless RDF 1.2 round-tripping, cross-chunk blank-node co-reference integrity, memory and quad quotas, cancellation, and atomic disk rollback.
*   **Proposed Changes**:
    *   Test `load`, `loadFile`, `loadGraph`, `loadGraphFile`, `dumpBytes`, `dumpFile`, `dumpGraphBytes`, and `dumpGraphFile` across `nquads`, `trig`, `ntriples`, and `turtle` (including RDF 1.2 triple terms, directional literals, `?query`-stripped store `baseIri` fallback, basename extension auto-detection and stemless dotfile `'.ttl'` rejection, bare relative filename `dumpFile('.oxigraph_test_bare_$pid.nq')` unlinked in `addTearDown` without mutating `Directory.current`, trailing-slash directory rejection on `dumpFile`, path-free unknown-extension `ArgumentError`, caller `Uint8List` mutation isolation after calling `load`, and `dumpBytes` on `openReadOnly`), gating RocksDB groups on `OxigraphStore.isRocksDbSupported`.
    *   Test `bulkLoadFile` and `bulkLoadGraphFile` on multi-megabyte inputs (> 64 KiB buffer and batch boundaries) containing co-referenced blank nodes (`_:shared` at line 1 and line 50,000), asserting via SPARQL `ASK` join query that `_:shared` remains a single blank node within one load, that two sequential `bulkLoadFile` runs with default `renameBlankNodes: true` standardize `_:shared` apart, and that `renameBlankNodes: false` preserves verbatim blank-node identifiers on initial empty-store loads.
    *   Test failure and concurrency invariants:
        *   `maxTransactionalQuads` rollback (`SparqlEngineQuotaException`) and `maxResultBytes` on `dumpBytes` (`SparqlEngineQuotaException`).
        *   Coordinate-only `FormatException` (verifying sensitive literal `"SECRET_TOKEN_XYZ"` in malformed Turtle/N-Quads never appears in `FormatException.toString()`).
        *   Atomic `bulkLoadFile` rollback on mid-file syntax error and `timeout` leaving 0 partial quads and 0 `bulk-*.sst` files on disk.
        *   `PermitCoordinator` non-fenced MVCC read-during-write concurrency, `exclusiveBarrier` FIFO fencing, and timeout-unwind wake-up of queued readers.
        *   `dumpFile` temp-file preservation of pre-existing destination files on mid-dump cancellation with no leftover `.oxitmp-*` files.

#### 27. [oxigraph_example.dart](../../packages/oxigraph/example/oxigraph_example.dart) (`packages/oxigraph/example/oxigraph_example.dart`, Modify — Phase 4)

*   **Type / Scope**: Runnable package example (`dart run example/oxigraph_example.dart`).
*   **Rationale**: Demonstrates persistent RocksDB lifecycle (`open`, `backup`, `openReadOnly`, `close`), RDF 1.2 bulk loading and snapshot export (`bulkLoadFile`, `dumpBytes`), and one `OxigraphStore` serving both `SparqlHttpHandler` (`/sparql`) and `GspHttpHandler` (`/store`).
*   **Proposed Changes**: Create a temporary directory (cleaned up in `finally`), open a persistent `OxigraphStore`, wrap it in `SparqlHttpHandler` (`/sparql`) and `GspHttpHandler` (`/store`) configured with explicit `requestTimeout` values, bulk-load RDF 1.2 dataset quads via `bulkLoadFile`, mutate and read a named graph through `GspHttpHandler`, query across `/sparql`, create a `backup` opened via `openReadOnly` for `dumpBytes`, and close both stores.

#### 28. [pubspec.yaml](../../packages/oxigraph/pubspec.yaml) (`packages/oxigraph/pubspec.yaml`, Modify — Phase 4)

*   **Type / Scope**: Dart package manifest (`package:oxigraph`).
*   **Rationale**: Releases `package:oxigraph` `0.3.0` with updated package metadata and no added dependencies.
*   **Proposed Changes**: Bump `version: 0.2.0` to `0.3.0` and update `description` to cover persistent RocksDB storage, W3C SPARQL 1.2 Protocol and Graph Store Protocol (`GraphStore`), and RDF 1.2 dataset and graph loading and export.

#### 29. [CHANGELOG.md](../../packages/oxigraph/CHANGELOG.md) (`packages/oxigraph/CHANGELOG.md`, Modify — Phase 4)

*   **Type / Scope**: Package release changelog.
*   **Rationale**: Documents all `0.3.0` public APIs, build-hook options, operational safeguards, and W3C conformance results.
*   **Proposed Changes**: Prepend a `## 0.3.0` entry summarizing `OxigraphStore implements GraphStore` (14/14 W3C GSP scripts), RocksDB persistence enabled by default (`open`, `openReadOnly`, `backup`, `flush`, `optimize`, `isRocksDbSupported`, `rocksdb: false` opt-out, six-target `rust-toolchain.toml`, worker-isolate `close()`, `OxigraphStorageException`, `OxigraphStoreStateError`), and RDF 1.2 `load*`, `bulkLoad*`, and `dump*` I/O.

#### 30. [README.md](../../packages/oxigraph/README.md) (`packages/oxigraph/README.md`, Modify — Phase 4)

*   **Type / Scope**: Package developer and operations guide.
*   **Rationale**: Documents C++17 / `libclang` and Windows `LongPathsEnabled = 1` host prerequisites, multi-target `rust-std` setup, `hooks.user_defines.oxigraph.rocksdb: false` root `pubspec.yaml` opt-out, persistent vs. in-memory deployment topologies, `load*` vs. `bulkLoadFile` trade-offs (~1x temporary disk staging and ~1 KiB/quad large-literal batch sizing), pre-upgrade `backup()`/`dumpFile()` migration safety, `backup()` + `openReadOnly` cross-process usage, read-only HTTP handler configuration (`updateExecutor: null` `415`/`400` on `/sparql` and `405` verb filtering in front of `/store`), and Linux `noexec` `TMPDIR` test execution.
*   **Proposed Changes**: Expand `Features` and add `Host Build Prerequisites & Pure-Rust Opt-Out`, `Persistent Storage, Backups & Read-Only Snapshots`, `Shared SPARQL Protocol + Graph Store Protocol Server`, and `RDF 1.2 Loading, Bulk Loading & Snapshot Export` sections.

#### 31. [README.md](../../README.md) (`README.md`, Modify — Phase 4)

*   **Type / Scope**: Root workspace overview and design document index.
*   **Rationale**: Keeps the workspace package table and `## Design Documents` index synchronized with `package:oxigraph` `0.3.0`.
*   **Proposed Changes**: Update the `package:oxigraph` row in `## Packages` to note RocksDB persistence, `GraphStore` conformance, and RDF 1.2 `load*` / `bulkLoad*` / `dump*` I/O, and append [oxigraph_persistence_gsp.md](./oxigraph_persistence_gsp.md) under `## Design Documents`.

### Verification Plan

*   **Compilation & Pure-Rust Build-Hook Opt-Out Verification:**
    *   Run the default `rocksdb: true` build via [build.dart](../../packages/oxigraph/hook/build.dart) during `dart test` in `packages/oxigraph` and verify `OxigraphStore.isRocksDbSupported == true`.
    *   Stage a temporary smoke package under `.dart_tool/tmp/pure_rust_smoke` configured with `hooks.user_defines.oxigraph.rocksdb: false` and local `path:` `dependency_overrides` for all five workspace packages (`iri`, `xsd`, `rdf_dart`, `sparql`, `oxigraph`), run `dart pub get --offline` and execute the smoke check with `TMPDIR` verifying pure-Rust compilation without `oxrocksdb-sys`, `OxigraphStore.isRocksDbSupported == false`, working `OxigraphStore.memory()` SPARQL/GSP/I/O, and `UnsupportedError` on `OxigraphStore.open`, and delete `.dart_tool/tmp/pure_rust_smoke` afterward.
*   **Unit, Persistence, Concurrency & Fault-Injection Suites (`vm:kernel`):**
    *   Run `(mkdir -p .dart_tool/tmp && cd packages/oxigraph && TMPDIR="$PWD/../../.dart_tool/tmp" dart test)` and verify 100% pass rate across [oxigraph_test.dart](../../packages/oxigraph/test/oxigraph_test.dart), [oxigraph_persistence_test.dart](../../packages/oxigraph/test/oxigraph_persistence_test.dart), [oxigraph_gsp_test.dart](../../packages/oxigraph/test/oxigraph_gsp_test.dart), and [oxigraph_io_test.dart](../../packages/oxigraph/test/oxigraph_io_test.dart).
*   **W3C Conformance Suites & Codegen Drift Check:**
    *   Run `(cd packages/oxigraph && dart run tool/generate_w3c_sparql_protocol_tests.dart --check)` and verify 34/34 official W3C SPARQL Protocol conformance tests pass in [w3c_sparql_protocol_test.dart](../../packages/oxigraph/test/w3c_sparql_protocol_test.dart).
    *   Run `(cd packages/oxigraph && dart run tool/generate_w3c_gsp_tests.dart --check)` and verify 14/14 official W3C Graph Store Protocol conformance scripts pass across both `OxigraphStore.memory()` and `OxigraphStore.open(...)` in [w3c_gsp_test.dart](../../packages/oxigraph/test/w3c_gsp_test.dart).
    *   Run `(cd packages/sparql && dart test)` and `(cd packages/rdf_dart && dart test)` and verify 100% regression pass rate across sibling packages.
*   **Static Analysis, Formatting, Documentation & Runnable Example Gates:**
    *   Run workspace-wide `dart analyze --fatal-infos` and verify zero errors, warnings, or infos.
    *   Run workspace-wide `dart format --output=none --set-exit-if-changed .` and verify zero unformatted files.
    *   Run `(cd packages/oxigraph && dart doc)` and verify zero `broken-link`, `missing-from-search-index`, `orphaned-file`, or `unresolved-doc-reference` errors under [dartdoc_options.yaml](../../packages/oxigraph/dartdoc_options.yaml).
    *   Run `(mkdir -p .dart_tool/tmp && cd packages/oxigraph && TMPDIR="$PWD/../../.dart_tool/tmp" dart run example/oxigraph_example.dart)` and verify clean exit.

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
