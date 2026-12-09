# package:oxigraph

Embedded W3C RDF 1.2 and SPARQL 1.2 quad store for Dart powered by [Oxigraph](https://oxigraph.org/) (`v0.5.13`) over `dart:ffi` and Dart build hooks (`hook/build.dart`), supporting both pure-Rust in-memory datasets (`OxigraphStore.memory`) and persistent on-disk RocksDB storage (`OxigraphStore.open`, `OxigraphStore.openReadOnly`).

Implements `SparqlQueryExecutor`, `SparqlUpdateExecutor`, and `GraphStore` from `package:sparql`, allowing a single `OxigraphStore` instance to back both `SparqlHttpHandler` (`package:sparql/protocol_server.dart`, `/sparql`) and `GspHttpHandler` (`package:sparql/gsp_server.dart`, `/store`).

## Features

* **Persistent RocksDB & In-Memory Storage:** Opens durable RocksDB quad stores on local block storage (`OxigraphStore.open`, bounded `maxOpenFiles = 256` default), live checkpoint backups (`backup`) and read-only snapshot handles (`openReadOnly`), RocksDB `flush` and `optimize` maintenance, non-blocking worker-isolate `close()`, pure-Rust ephemeral stores (`OxigraphStore.memory`), and store-mode inspection properties (`isPersistent`, `isReadOnly`, `isClosed`).
* **Unified SPARQL 1.2 Protocol + Graph Store Protocol (`GraphStore`):** Passes `34 / 34` W3C SPARQL Protocol tests and `14 / 14` W3C Graph Store Protocol scripts across both `memory()` and `open()`, enforcing `O(log N)` single-quad prefix `HEAD` probes, quad-store named-graph pruning, blank-node standardization apart, `maxGraphTriples` (`1,000,000` default), uniform `?query` stripping on store-level `baseIri`, and 3-tier `create(baseIri: ...)` mint-prefix resolution (`per-call baseIri` -> `?query`-stripped store `baseIri` -> `https://sparql.invalid/.well-known/genid/`, rejecting non-hierarchical per-call schemes such as `urn:` with synchronous `ArgumentError`).
* **Native RDF 1.2 Loading, Bulk Loading & Snapshot Export:** Compile-time separated dataset (`RdfDatasetFormat`: `nquads`, `trig`) and single-graph (`RdfGraphFormat`: `ntriples`, `turtle`) I/O with basename extension auto-detection (`tryFromPath` when `format` is omitted on `*File` methods) across MVCC transactional `load` / `loadFile` / `loadGraph` / `loadGraphFile` (`maxTransactionalQuads = 500,000` default), exclusive SST-staged atomic RocksDB `bulkLoadFile` / `bulkLoadGraphFile`, and stateless `dumpBytes` / `dumpFile` / `dumpGraphBytes` / `dumpGraphFile` (with atomic temp-file replacement).
* **Unified Concurrency & Redacted Diagnostics:** Coordinates MVCC concurrent `sharedRead`, serialized transactions (`serializedWrite`), and FIFO-fenced `exclusiveBarrier` bulk loads via `PermitCoordinator`, and maps errors to source-redacted `SparqlEngineException`, coordinate-only `FormatException`, typed `OxigraphStoreStateError` (`closed`, `readOnly`, `notPersistent`), and path-scrubbed `OxigraphStorageException` (`OxigraphStorageErrorCategory`: `lockHeld`, `alreadyExists`, `notFound`, `permissionDenied`, `diskFull`, `tooManyOpenFiles`, `readOnlyFilesystem`, `incompatibleVersion`, `corrupted`, `ioError`).

## Host Build Prerequisites & Pure-Rust Opt-Out

By default (`rocksdb: true`), `hook/build.dart` compiles `oxigraph` with `oxrocksdb-sys` C++ from source across 64-bit Linux, macOS, and Windows (`x86_64` and `aarch64`):

* **Rust toolchain (`rustup`):** Channel `1.96.0`. Note that `native_toolchain_rust` ensures all six desktop/server `rust-std` targets declared in `rust/rust-toolchain.toml` are installed on first build (~1–1.5 GiB download); air-gapped CI images should pre-install them via `rustup target add x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu x86_64-apple-darwin aarch64-apple-darwin x86_64-pc-windows-msvc aarch64-pc-windows-msvc --toolchain 1.96.0`.
* **Linux:** `sudo apt-get install build-essential clang libclang-dev`
* **macOS:** `xcode-select --install` (Xcode Command Line Tools providing `clang++` and `libclang`)
* **Windows:** Visual Studio Build Tools ("Desktop development with C++") and LLVM (`clang` / `LIBCLANG_PATH`), with **Windows Long Paths enabled** (`LongPathsEnabled = 1`) or a short workspace path so nested `.dart_tool/hooks_runner/.../oxrocksdb-sys-...` object paths stay within OS path limits.

*(First cold RocksDB C++ compilation takes ~20–30 minutes and is cached by Cargo across subsequent runs.)*

### Pure-Rust Build Opt-Out (`rocksdb: false`)

Applications or CI jobs that only need `OxigraphStore.memory()` without C++17 / `libclang` toolchains can disable RocksDB in their **root** application or workspace `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    oxigraph:
      rocksdb: false
```

When `rocksdb: false` is set, `OxigraphStore.isRocksDbSupported` returns `false`, all in-memory SPARQL, `GraphStore`, `load*`, and `dump*` APIs remain available, and `OxigraphStore.open` / `OxigraphStore.openReadOnly` throw `UnsupportedError`.

## Shared SPARQL Protocol + Graph Store Protocol Server

```dart
import 'dart:async';

import 'package:oxigraph/oxigraph.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_server.dart';
import 'package:sparql/protocol_server.dart';

Future<void> main() async {
  final sparqlIri = Iri.parse('https://data.example.org/sparql');
  final gspIri = Iri.parse('https://data.example.org/store');

  final store = await OxigraphStore.open(
    '/var/lib/myapp/rdf-db',
    baseIri: sparqlIri,
    maxOpenFiles: 256,
  );

  final sparqlHandler = SparqlHttpHandler(
    endpointIri: sparqlIri,
    queryExecutor: store,
    updateExecutor: store,
    requestTimeout: const Duration(seconds: 15),
  );
  final gspHandler = GspHttpHandler(
    storeIri: gspIri,
    store: store,
    requestTimeout: const Duration(seconds: 15),
  );

  try {
    // Route `/sparql` requests to `sparqlHandler.handle(...)` and
    // `/store` requests to `gspHandler.handle(...)`.
    print('Store quads: ${await store.length()}');
  } finally {
    await store.close();
  }
}
```

> **Large Single-Graph Quota Alignment:** `GraphStore.get` transfers internal N-Triples across FFI bounded by `maxResultBytes` (`16 MiB` default, ~100,000 typical triples) as well as `maxGraphTriples` (`1,000,000` default). Deployments serving single graphs above ~100,000 triples should raise `maxResultBytes` proportionally (e.g., `128 * 1024 * 1024`) or lower `maxGraphTriples` on `GspHttpHandler` and `OxigraphStore` in lockstep.

## Persistent Storage, Backups & Read-Only Snapshots

* **Local Block Storage Only:** Run `OxigraphStore.open` on local POSIX/Windows disks, dedicated single-writer VMs, or Kubernetes `StatefulSet` persistent volumes. Do **not** open RocksDB directories for writing over Cloud Run GCS FUSE or shared multi-writer NFS mounts.
* **Pre-Upgrade Backups:** `OxigraphStore.open` upgrades legacy Oxigraph on-disk `oxversion` encodings irreversibly in place. Always take a `backup(...)` or `dumpFile(...)` snapshot before opening an existing database directory after upgrading `package:oxigraph`.
* **Live Backups & Cross-Process `openReadOnly`:** In-process conflicts between `open` and `openReadOnly` on the same canonical path are rejected automatically with `OxigraphStorageException(category: lockHeld)`. Because RocksDB's `open_read_only` ignores OS `LOCK` files across separate processes (and retains RocksDB's `RLIMIT_NOFILE - 48` file-descriptor ceiling), cross-process read-only workers **must** open an immutable `await rwStore.backup(snapshotDir)` checkpoint or offline directory (and raise `ulimit -n >= 4096` or close snapshot handles promptly).
* **Read-Only HTTP Routing:** When serving an `openReadOnly` store over HTTP, pass `updateExecutor: null` to `SparqlHttpHandler` (so `POST application/sparql-update` returns `415` and form `update=` returns `400` rather than `503`) and filter `PUT`, `POST`, and `DELETE` with `405 Method Not Allowed` in front of `GspHttpHandler`.
* **Maintenance Windows (`optimize` & `length`):** `store.optimize()` compacts all 11 RocksDB column families non-preemptibly in C++ (minutes to hours on large stores) and holds the store's serialized write permit until C++ finishes even if a `timeout` detaches the caller's `Future` early; run during maintenance windows without short request timeouts. Note that `store.length()` performs an `O(N)` snapshot key scan.

## RDF 1.2 Loading, Bulk Loading & Snapshot Export

* **Transactional `load*` (`memory` & writable `open`):** `load`, `loadFile`, `loadGraph`, and `loadGraphFile` run inside an MVCC transaction alongside concurrent readers (`maxTransactionalQuads = 500,000` default, inferring `format` via basename `tryFromPath` when omitted on `*File` calls). Prefer `loadFile` / `loadGraphFile` over in-memory `Uint8List` `load` / `loadGraph` for multi-megabyte inputs.
* **SST-Staged Atomic `bulkLoad*` (persistent writable `open` only):** `bulkLoadFile` and `bulkLoadGraphFile` acquire an exclusive reader/writer fence, stream a single cancellable RDF 1.2 parser into RocksDB SSTable staging (`~1x` temporary free disk space in the store directory until atomic commit; unlinked automatically on error or cancellation), and bound batch memory via `maxMemoryMegabytes` (`256 MiB` default, sized using Oxigraph's ~1 KiB/quad heuristic — lower proportionally for datasets with multi-kilobyte literals) and `numThreads` (`2` default). Pass `renameBlankNodes: false` (`O(1)` parser blank-node RAM instead of `O(distinct_blank_nodes)`) when loading an initial dataset into an empty store.
* **Stateless Snapshot Export (`dump*`):** `dumpFile` and `dumpGraphFile` stream snapshots of any size directly from Rust to a sibling temporary file with `sync_all()` and atomic rename, while `dumpBytes` and `dumpGraphBytes` return `Uint8List` snapshots within `maxResultBytes`.

## Running Tests

```sh
mkdir -p .dart_tool/tmp
(cd packages/oxigraph && TMPDIR="$PWD/../../.dart_tool/tmp" dart test)
```

> **Linux `TMPDIR` Note:** On Linux hosts where `/tmp` is mounted `noexec`, `dlopen` blocks loading staged native code assets from `/tmp`. Pointing `TMPDIR` at an executable workspace directory (`../../.dart_tool/tmp`) allows the Dart test runner to load `liboxigraph_dart_ffi.so`.
