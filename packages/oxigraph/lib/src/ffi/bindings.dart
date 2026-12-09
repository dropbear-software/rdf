// ignore_for_file: non_constant_identifier_names

/// Low-level `dart:ffi` declarations matching the C ABI exported by
/// `rust/src/lib.rs`.
///
/// ## Guide for Dart Maintainers (No Prior FFI Experience Assumed)
///
/// ### 1. How `@Native` Connects Dart to Rust (No `DynamicLibrary.open`)
/// When `dart test`, `dart run`, or `dart build` runs, `hook/build.dart`
/// compiles `rust/` into a native shared library (`.so` / `.dylib` / `.dll`)
/// and registers it under this package's asset ID (`src/ffi/bindings.dart`).
/// Each `@Native` annotation binds the `external` Dart function to the C symbol
/// with the exact same `snake_case` name in `rust/src/lib.rs`.
///
/// When downstream consumers opt into pure-Rust builds via
/// `hooks.user_defines.oxigraph.rocksdb: false` (`--no-default-features`),
/// `rust/src/lib.rs` still exports every RocksDB symbol (returning status `-8`)
/// so `@Native` symbol resolution always succeeds across all build modes.
///
/// ### 2. Native Type Mapping (`dart:ffi` <-> Dart <-> Rust)
///
/// | `dart:ffi` Native Type | Dart Type | Rust Type (`lib.rs`) | Notes |
/// | :--- | :--- | :--- | :--- |
/// | [Pointer]`<T>` | [Pointer]`<T>` | `*const T` / `*mut T` | Raw memory address (`nullptr` when `address == 0`). |
/// | [Size] | [int] | `usize` | Pointer-width unsigned integer (`32`-bit or `64`-bit). |
/// | [Uint8] | [int] | `u8` | Unsigned 8-bit byte (`0` / `1` for boolean flags and format tags). |
/// | [Uint32] | [int] | `u32` | Unsigned 32-bit integer (such as `maxOpenFiles`). |
/// | [Int32] / [Int64] | [int] | `i32` / `i64` | Fixed-width signed status codes and quad counts. |
/// | [Void] | `void` | `()` | No return value. |
///
/// Strings never cross FFI as null-terminated C strings (`char*`). Instead,
/// Dart UTF-8-encodes each string into temporary `calloc<Uint8>(len)` memory
/// and passes `(Pointer<Uint8> ptr, int len)` (`(nullptr, 0)` when empty).
///
/// ### 3. Critical `isLeaf: true` vs. Default (`isLeaf: false`) Rule
/// Normally (`isLeaf: false`), calling a native function transitions the OS
/// thread out of the Dart VM execution state so the **Dart Garbage Collector
/// (GC)** knows it does not need to wait for that thread at GC safepoints.
///
/// * **Keep `isLeaf: false` (default)** on any call that opens or closes
///   RocksDB ([oxi_store_open], [oxi_store_open_read_only], [oxi_store_free]),
///   runs maintenance ([oxi_store_backup], [oxi_store_flush],
///   [oxi_store_optimize]), parses SPARQL, evaluates GSP, or streams RDF I/O
///   ([oxi_store_new], [oxi_store_len], [oxi_store_update], [oxi_store_query],
///   `oxi_store_gsp_*`, `oxi_store_load_*`, [oxi_store_bulk_load_file],
///   `oxi_store_dump_*`), and invoke blocking work on a worker isolate
///   (`Isolate.run`).
/// * **Use `isLeaf: true` only** on `O(1)` non-blocking queries, atomic flag
///   writes, and small memory deallocations ([oxi_rocksdb_is_supported],
///   [oxi_cancel_token_new], [oxi_cancel_token_cancel],
///   [oxi_cancel_token_free], [oxi_bytes_free]), which complete in nanoseconds.
///
/// ### 4. Two Separate Heaps — Memory Ownership Rules
/// * **Input slices:** Allocated by Dart via `calloc`, borrowed read-only by
///   Rust during the call, and freed by Dart via `calloc.free` in `finally`.
/// * **Opaque handles ([OxiStoreHandle], [OxiCancelToken]):** Allocated on the
///   Rust heap (`Box::into_raw`) and freed **only** by calling
///   [oxi_store_free] or [oxi_cancel_token_free] (never `calloc.free`).
/// * **Output buffers ([OxiBuffer]):** Dart allocates the 3-field `OxiBuffer`
///   struct shell via `calloc<OxiBuffer>()` and passes its pointer as `outBuf`.
///   Rust fills `outBuf.ref` (`ptr`, `len`, `cap`) with a Rust-allocated
///   `Vec<u8>`. Dart copies those `len` bytes into a GC-managed `Uint8List`,
///   calls [oxi_bytes_free] to free the inner Rust `Vec<u8>`, and calls
///   `calloc.free(outBuf)` to free the outer struct shell.
library;

import 'dart:ffi';

/// Opaque marker type representing an embedded Rust `OxiStoreHandle`
/// (`oxigraph::store::Store` plus optional RAII canonical-path registration).
///
/// Extending [Opaque] guarantees Dart code can hold `Pointer<OxiStoreHandle>`
/// handles without ever reading or instantiating Rust's internal struct layout.
final class OxiStoreHandle extends Opaque {}

/// Opaque marker type representing an atomic Rust `OxiCancelToken`
/// (`oxigraph::sparql::CancellationToken`).
final class OxiCancelToken extends Opaque {}

/// C-layout descriptor (`#[repr(C)]` in `rust/src/ffi_buffer.rs`) transferring
/// ownership of a Rust-allocated `Vec<u8>` byte buffer back to Dart.
final class OxiBuffer extends Struct {
  /// Pointer to the Rust heap byte array, or `nullptr` when [cap] is `0`.
  external Pointer<Uint8> ptr;

  /// Number of initialized payload bytes at [ptr] (`0 <= len <= cap`).
  @Size()
  external int len;

  /// Total capacity reserved by Rust's `Vec<u8>` allocator (`cap >= len`).
  ///
  /// Must be forwarded verbatim to [oxi_bytes_free] alongside [ptr] and [len].
  @Size()
  external int cap;
}

/// Returns `1` when compiled with the `rocksdb` Cargo feature enabled, or `0`
/// when compiled in pure-Rust mode (`isLeaf: true`).
@Native<Uint8 Function()>(isLeaf: true)
external int oxi_rocksdb_is_supported();

/// Allocates a new pure-Rust MVCC in-memory Oxigraph store.
///
/// Returns `nullptr` if store creation fails or panics. Ownership of a non-null
/// handle transfers to the caller, which must eventually pass it to
/// [oxi_store_free].
@Native<Pointer<OxiStoreHandle> Function()>()
external Pointer<OxiStoreHandle> oxi_store_new();

/// Opens or creates a persistent RocksDB-backed Oxigraph store at
/// `pathPtr[..pathLen]` configured with [maxOpenFiles] (`isLeaf: false` — run
/// on a worker isolate).
///
/// Parameters:
/// * [pathPtr] / [pathLen]: Non-empty UTF-8 filesystem directory path.
/// * [maxOpenFiles]: RocksDB open file descriptor cap (`>= 48`).
/// * [outHandle]: Output slot receiving the live `Pointer<OxiStoreHandle>` on
///   status `0` (`nullptr` on error).
/// * [outBuf]: Output slot populated with a path-scrubbed UTF-8 error message
///   on negative status codes (free inner bytes via [oxi_bytes_free]).
///
/// Return status codes:
/// * `0`: Opened; `outHandle.value` owns a live [OxiStoreHandle].
/// * `-1`: Null pointer, invalid UTF-8/empty path, or `maxOpenFiles < 48`.
/// * `-4`: Caught Rust panic across FFI.
/// * `-8`: Compiled without the `rocksdb` Cargo feature.
/// * `-20..-29`: Categorized storage failure (e.g. `-20` `lockHeld`).
@Native<
  Int32 Function(
    Pointer<Uint8>,
    Size,
    Uint32,
    Pointer<Pointer<OxiStoreHandle>>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_open(
  Pointer<Uint8> pathPtr,
  int pathLen,
  int maxOpenFiles,
  Pointer<Pointer<OxiStoreHandle>> outHandle,
  Pointer<OxiBuffer> outBuf,
);

/// Opens an existing RocksDB-backed Oxigraph store at `pathPtr[..pathLen]` in
/// read-only snapshot mode (`isLeaf: false` — run on a worker isolate).
///
/// Parameters:
/// * [pathPtr] / [pathLen]: Non-empty UTF-8 path to an existing store directory.
/// * [outHandle]: Output slot receiving the live `Pointer<OxiStoreHandle>` on
///   status `0` (`nullptr` on error).
/// * [outBuf]: Output slot populated with a path-scrubbed UTF-8 error message
///   on negative status codes (free inner bytes via [oxi_bytes_free]).
///
/// Return status codes:
/// * `0`: Opened; `outHandle.value` owns a live read-only [OxiStoreHandle].
/// * `-1` / `-4` / `-8` / `-20..-29`: Invalid argument, panic, RocksDB
///   disabled, or categorized storage error (`-20` `lockHeld`, `-22`
///   `notFound`, `-27` `incompatibleVersion`).
@Native<
  Int32 Function(
    Pointer<Uint8>,
    Size,
    Pointer<Pointer<OxiStoreHandle>>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_open_read_only(
  Pointer<Uint8> pathPtr,
  int pathLen,
  Pointer<Pointer<OxiStoreHandle>> outHandle,
  Pointer<OxiBuffer> outBuf,
);

/// Creates a live RocksDB checkpoint backup of [handle] at
/// `pathPtr[..pathLen]` (`isLeaf: false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Non-null persistent RocksDB [OxiStoreHandle].
/// * [pathPtr] / [pathLen]: Non-empty UTF-8 destination directory path (must
///   not already exist or resolve to an active open store).
/// * [outBuf]: Output slot populated with a path-scrubbed UTF-8 error message
///   on negative status codes.
///
/// Return status codes:
/// * `0`: Checkpoint backup created cleanly.
/// * `-1` / `-4` / `-8` / `-20..-29`: Invalid argument, panic, RocksDB
///   disabled, or categorized storage failure (`-21` `alreadyExists`).
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Pointer<Uint8>,
    Size,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_backup(
  Pointer<OxiStoreHandle> handle,
  Pointer<Uint8> pathPtr,
  int pathLen,
  Pointer<OxiBuffer> outBuf,
);

/// Flushes RocksDB memtables and WAL buffers for [handle] to disk
/// (`isLeaf: false` — run on a worker isolate).
///
/// Return status codes:
/// * `0`: Flush succeeded.
/// * `-1` / `-4` / `-8` / `-20..-29`: Invalid pointer, panic, RocksDB disabled,
///   or categorized storage failure.
@Native<Int32 Function(Pointer<OxiStoreHandle>, Pointer<OxiBuffer>)>()
external int oxi_store_flush(
  Pointer<OxiStoreHandle> handle,
  Pointer<OxiBuffer> outBuf,
);

/// Compacts all 11 RocksDB column families for [handle] (`isLeaf: false` — run
/// on a worker isolate).
///
/// Return status codes:
/// * `0`: Compaction succeeded.
/// * `-1` / `-4` / `-8` / `-20..-29`: Invalid pointer, panic, RocksDB disabled,
///   or categorized storage failure.
@Native<Int32 Function(Pointer<OxiStoreHandle>, Pointer<OxiBuffer>)>()
external int oxi_store_optimize(
  Pointer<OxiStoreHandle> handle,
  Pointer<OxiBuffer> outBuf,
);

/// Allocates a new atomic cancellation token on the Rust heap (`isLeaf: true`).
///
/// Returns `nullptr` if allocation fails. Ownership of a non-null handle
/// transfers to the caller, which must release it via [oxi_cancel_token_free]
/// only after the worker isolate referencing it has completed.
@Native<Pointer<OxiCancelToken> Function()>(isLeaf: true)
external Pointer<OxiCancelToken> oxi_cancel_token_new();

/// Signals cooperative cancellation on [token] (`isLeaf: true`).
///
/// Safe to invoke from the main Dart isolate while a worker isolate is
/// concurrently polling [token] inside SPARQL, GSP, or RDF I/O execution.
@Native<Void Function(Pointer<OxiCancelToken>)>(isLeaf: true)
external void oxi_cancel_token_cancel(Pointer<OxiCancelToken> token);

/// Releases an [OxiCancelToken] allocated by [oxi_cancel_token_new]
/// (`isLeaf: true`).
///
/// Passing `nullptr` is a safe no-op. Must only be called once no worker
/// isolate holds a reference to [token].
@Native<Void Function(Pointer<OxiCancelToken>)>(isLeaf: true)
external void oxi_cancel_token_free(Pointer<OxiCancelToken> token);

/// Counts total quads across all graphs in [handle] using a snapshot reader,
/// writing the 64-bit count into [outLen] (`isLeaf: false` — run on a worker
/// isolate).
///
/// Safe on both read-write and `openReadOnly` stores (`Store::len` never opens
/// a write transaction).
///
/// Return status codes:
/// * `0`: Succeeded; `outLen.value` holds the non-negative quad count.
/// * `-1` / `-3` / `-4` / `-20..-29`: Null pointer, `i64` overflow, panic, or
///   categorized storage error.
@Native<
  Int32 Function(Pointer<OxiStoreHandle>, Pointer<Int64>, Pointer<OxiBuffer>)
>()
external int oxi_store_len(
  Pointer<OxiStoreHandle> handle,
  Pointer<Int64> outLen,
  Pointer<OxiBuffer> outBuf,
);

/// Executes a UTF-8 W3C SPARQL 1.2 Update inside an atomic store transaction
/// (`isLeaf: false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Non-null store handle from [oxi_store_new] or [oxi_store_open].
/// * [sparqlPtr] / [sparqlLen]: UTF-8 SPARQL 1.2 Update string bytes.
/// * [basePtr] / [baseLen]: Optional UTF-8 base IRI (`0` length when omitted).
/// * [hasDataset]: `1` when a protocol `SparqlUpdateDataset` override was
///   supplied, `0` otherwise.
/// * [usingGraphsPtr] / [usingGraphsLen]: Newline-delimited (`\n`) UTF-8 list
///   of `using-graph-uri` IRIs (`0` length when empty).
/// * [usingNamedGraphsPtr] / [usingNamedGraphsLen]: Newline-delimited (`\n`)
///   UTF-8 list of `using-named-graph-uri` IRIs (`0` length when empty).
/// * [cancelToken]: Optional cancellation token (`nullptr` when unused).
/// * [outBuf]: Output descriptor populated with UTF-8 diagnostic text when the
///   return code is negative (must be released via [oxi_bytes_free]).
///
/// Return status codes:
/// * `0`: Update committed cleanly ([outBuf] is empty).
/// * `-1`: Null pointer, invalid UTF-8 input, or invalid IRI argument.
/// * `-2`: SPARQL syntax error (1-based line/column coordinates only).
/// * `-3`: Non-storage runtime evaluation failure.
/// * `-4`: Caught Rust panic across FFI.
/// * `-5`: Protocol dataset conflicts with inline `USING` / `WITH` clause.
/// * `-6`: Cancelled via [cancelToken] prior to commit (rolled back).
/// * `-20..-29`: Categorized storage failure.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_update(
  Pointer<OxiStoreHandle> handle,
  Pointer<Uint8> sparqlPtr,
  int sparqlLen,
  Pointer<Uint8> basePtr,
  int baseLen,
  int hasDataset,
  Pointer<Uint8> usingGraphsPtr,
  int usingGraphsLen,
  Pointer<Uint8> usingNamedGraphsPtr,
  int usingNamedGraphsLen,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Executes a UTF-8 W3C SPARQL 1.2 Query with bounded output serialization
/// (`isLeaf: false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Non-null store handle.
/// * [sparqlPtr] / [sparqlLen]: UTF-8 SPARQL 1.2 Query string bytes.
/// * [basePtr] / [baseLen]: Optional UTF-8 base IRI (`0` length when omitted).
/// * [hasDataset]: `1` when a protocol `SparqlQueryDataset` override was
///   supplied, `0` otherwise.
/// * [defaultGraphsPtr] / [defaultGraphsLen]: Newline-delimited (`\n`) UTF-8
///   list of `default-graph-uri` IRIs (`0` length when empty).
/// * [namedGraphsPtr] / [namedGraphsLen]: Newline-delimited (`\n`) UTF-8 list
///   of `named-graph-uri` IRIs (`0` length when empty).
/// * [maxResultBytes]: Maximum serialized byte size permitted in [outBuf].
/// * [cancelToken]: Optional cancellation token (`nullptr` when unused).
/// * [outBuf]: Output descriptor populated with serialized result bytes on
///   `0` / `1` or UTF-8 diagnostic text on `< 0` (free via [oxi_bytes_free]).
///
/// Return status codes:
/// * `0`: `SELECT` or `ASK` succeeded; [outBuf] contains `.srj` UTF-8 JSON.
/// * `1`: `CONSTRUCT` or `DESCRIBE` succeeded; [outBuf] contains UTF-8
///   N-Triples.
/// * `-1`: Null pointer, invalid UTF-8 input, or invalid IRI argument.
/// * `-2`: SPARQL syntax error (1-based line/column coordinates only).
/// * `-3`: Non-storage runtime evaluation or serialization error.
/// * `-4`: Caught Rust panic across FFI.
/// * `-6`: Cancelled via [cancelToken].
/// * `-7`: Serialized output exceeded [maxResultBytes].
/// * `-20..-29`: Categorized storage failure.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_query(
  Pointer<OxiStoreHandle> handle,
  Pointer<Uint8> sparqlPtr,
  int sparqlLen,
  Pointer<Uint8> basePtr,
  int baseLen,
  int hasDataset,
  Pointer<Uint8> defaultGraphsPtr,
  int defaultGraphsLen,
  Pointer<Uint8> namedGraphsPtr,
  int namedGraphsLen,
  int maxResultBytes,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Releases the Rust `Vec<u8>` heap allocation inside an [OxiBuffer]
/// (`isLeaf: true`).
///
/// Passing `nullptr` or `cap == 0` is a safe no-op. Note that this frees only
/// the inner Rust byte array (`ptr`), not a `calloc`-allocated outer
/// `Pointer<OxiBuffer>` struct shell.
@Native<Void Function(Pointer<Uint8>, Size, Size)>(isLeaf: true)
external void oxi_bytes_free(Pointer<Uint8> ptr, int len, int cap);

/// Releases an [OxiStoreHandle] allocated by [oxi_store_new], [oxi_store_open],
/// or [oxi_store_open_read_only] (`isLeaf: false` so RocksDB background thread
/// teardown never blocks Dart VM GC safepoints).
///
/// Must only be called once all worker isolates using [handle] have completed
/// (passing `nullptr` is a safe no-op). Also referenced via `Native.addressOf`
/// to attach `StoreKernel`'s `NativeFinalizer`.
@Native<Void Function(Pointer<OxiStoreHandle>)>()
external void oxi_store_free(Pointer<OxiStoreHandle> handle);

/// Probes W3C Graph Store Protocol graph existence via an `O(log N)` single-quad
/// prefix seek (`isLeaf: false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Non-null store handle.
/// * [isNamed]: `0` for the default graph, `1` for the named graph at
///   `iriPtr[..iriLen]`.
/// * [iriPtr] / [iriLen]: UTF-8 named-graph IRI when `isNamed == 1`.
/// * [outBuf]: Output slot populated with UTF-8 diagnostic text on `< 0`.
///
/// Return status codes:
/// * `0`: Graph exists (always `0` for the default graph; `>= 1` quad for a
///   named graph).
/// * `1`: Named graph is absent (`0` quads).
/// * `-1` / `-4` / `-20..-29`: Invalid IRI/pointer, panic, or storage error.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_gsp_head(
  Pointer<OxiStoreHandle> handle,
  int isNamed,
  Pointer<Uint8> iriPtr,
  int iriLen,
  Pointer<OxiBuffer> outBuf,
);

/// Serializes a single target graph snapshot as UTF-8 N-Triples (`isLeaf:
/// false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Non-null store handle.
/// * [isNamed]: `0` for the default graph, `1` for the named graph at
///   `iriPtr[..iriLen]`.
/// * [iriPtr] / [iriLen]: UTF-8 named-graph IRI when `isNamed == 1`.
/// * [maxBytes]: Maximum serialized N-Triples byte size (`-7` when exceeded).
/// * [maxTriples]: Maximum triple count (`-10` when exceeded).
/// * [cancelToken]: Optional cooperative cancellation token.
/// * [outBuf]: Output slot receiving UTF-8 N-Triples on `0` or diagnostic text
///   on `< 0` (free via [oxi_bytes_free]).
///
/// Return status codes:
/// * `0`: Graph serialized into [outBuf] (may be empty for an empty default
///   graph).
/// * `1`: Named graph is absent (`0` quads; [outBuf] is empty).
/// * `-1` / `-3` / `-4` / `-6` / `-7` / `-10` / `-20..-29`: Invalid argument,
///   serialization error, panic, cancelled, `maxResultBytes` exceeded,
///   `maxGraphTriples` exceeded, or storage error.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Size,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_gsp_get(
  Pointer<OxiStoreHandle> handle,
  int isNamed,
  Pointer<Uint8> iriPtr,
  int iriLen,
  int maxBytes,
  int maxTriples,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Atomically replaces a target graph with UTF-8 N-Triples bytes (`isLeaf:
/// false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Non-null writable store handle.
/// * [isNamed] / [iriPtr] / [iriLen]: Target graph selector.
/// * [ntPtr] / [ntLen]: Pre-encoded UTF-8 N-Triples payload (`0` length clears
///   the default graph or removes an existing named graph).
/// * [cancelToken]: Optional cooperative cancellation token.
/// * [outBuf]: Output slot populated with UTF-8 diagnostic text on `< 0`.
///
/// Return status codes:
/// * `0`: Replaced an existing graph (`GraphWriteOutcome.updated`).
/// * `1`: Created a previously absent named graph (`GraphWriteOutcome.created`).
/// * `-1` / `-3` / `-4` / `-6` / `-20..-29`: Invalid argument, N-Triples error,
///   panic, cancelled (rolled back), or storage error.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_gsp_put(
  Pointer<OxiStoreHandle> handle,
  int isNamed,
  Pointer<Uint8> iriPtr,
  int iriLen,
  Pointer<Uint8> ntPtr,
  int ntLen,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Atomically merges UTF-8 N-Triples bytes (with blank-node renaming) into a
/// target graph (`isLeaf: false` — run on a worker isolate).
///
/// Return status codes:
/// * `0`: Merged into an existing graph (`GraphWriteOutcome.updated`).
/// * `1`: Created a previously absent named graph (`GraphWriteOutcome.created`).
/// * `-1` / `-3` / `-4` / `-6` / `-20..-29`: Invalid argument, N-Triples error,
///   panic, cancelled (rolled back), or storage error.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_gsp_merge(
  Pointer<OxiStoreHandle> handle,
  int isNamed,
  Pointer<Uint8> iriPtr,
  int iriLen,
  Pointer<Uint8> ntPtr,
  int ntLen,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Atomically creates a freshly minted named graph at `iriPtr[..iriLen]` if
/// unoccupied in both `graphs_cf` and `gspo_cf` (`isLeaf: false` — run on a
/// worker isolate).
///
/// Return status codes:
/// * `0`: Candidate IRI was unoccupied and quads were committed.
/// * `1`: Candidate IRI collided with an existing graph entry or quad (zero
///   mutations committed; caller should mint a fresh candidate IRI and retry).
/// * `-1` / `-3` / `-4` / `-6` / `-20..-29`: Invalid argument, N-Triples error,
///   panic, cancelled (rolled back), or storage error.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_gsp_create(
  Pointer<OxiStoreHandle> handle,
  Pointer<Uint8> iriPtr,
  int iriLen,
  Pointer<Uint8> ntPtr,
  int ntLen,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Atomically clears the default graph or removes a named graph and its
/// `graphs_cf` catalog entry (`isLeaf: false` — run on a worker isolate).
///
/// Return status codes:
/// * `0`: Deleted (`GraphDeleteOutcome.deleted`).
/// * `1`: Named graph was absent (`GraphDeleteOutcome.notFound`).
/// * `-1` / `-4` / `-6` / `-20..-29`: Invalid argument, panic, cancelled
///   (rolled back), or storage error.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_gsp_delete(
  Pointer<OxiStoreHandle> handle,
  int isNamed,
  Pointer<Uint8> iriPtr,
  int iriLen,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Transactional MVCC RDF 1.2 dataset or single-graph load from an in-memory
/// byte slice (`isLeaf: false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Non-null writable store handle.
/// * [fmt]: Wire format tag (`0` N-Quads, `1` TriG, `2` N-Triples, `3` Turtle).
/// * [dataPtr] / [dataLen]: Encoded RDF 1.2 bytes.
/// * [basePtr] / [baseLen]: Optional UTF-8 base IRI (`0` length when omitted).
/// * [isNamedTarget] / [targetPtr] / [targetLen]: Target graph selector for
///   single-graph formats (`fmt == 2 || fmt == 3`); ignored for dataset formats.
/// * [maxQuads]: Transactional quad cap (`-11` when exceeded).
/// * [cancelToken]: Optional cooperative cancellation token.
/// * [outBuf]: Output slot populated with UTF-8 diagnostic text on `< 0`.
///
/// Return status codes:
/// * `0`: Transaction committed cleanly (blank nodes renamed apart).
/// * `-1` / `-4` / `-6` / `-9` / `-11` / `-20..-29`: Invalid argument, panic,
///   cancelled (rolled back), RDF syntax error (numeric coordinates only),
///   `maxTransactionalQuads` exceeded, or categorized storage failure.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Uint8,
    Pointer<Uint8>,
    Size,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_load_bytes(
  Pointer<OxiStoreHandle> handle,
  int fmt,
  Pointer<Uint8> dataPtr,
  int dataLen,
  Pointer<Uint8> basePtr,
  int baseLen,
  int isNamedTarget,
  Pointer<Uint8> targetPtr,
  int targetLen,
  int maxQuads,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Transactional MVCC RDF 1.2 dataset or single-graph load streamed from a
/// filesystem path (`isLeaf: false` — run on a worker isolate).
///
/// Parameters and return status codes match [oxi_store_load_bytes], except
/// input bytes stream from `pathPtr[..pathLen]` (mapping file-open/read OS
/// errors to `-20..-29`).
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Uint8,
    Pointer<Uint8>,
    Size,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_load_file(
  Pointer<OxiStoreHandle> handle,
  int fmt,
  Pointer<Uint8> pathPtr,
  int pathLen,
  Pointer<Uint8> basePtr,
  int baseLen,
  int isNamedTarget,
  Pointer<Uint8> targetPtr,
  int targetLen,
  int maxQuads,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Exclusive SST-staged atomic RocksDB bulk load streamed from a filesystem
/// path (`isLeaf: false` — run on a worker isolate under
/// `PermitMode.exclusiveBarrier`).
///
/// Parameters:
/// * [handle]: Non-null persistent writable RocksDB store handle.
/// * [fmt]: Wire format tag (`0` N-Quads, `1` TriG, `2` N-Triples, `3` Turtle).
/// * [pathPtr] / [pathLen]: Non-empty UTF-8 input file path.
/// * [basePtr] / [baseLen]: Optional UTF-8 base IRI (`0` length when omitted).
/// * [isNamedTarget] / [targetPtr] / [targetLen]: Target graph selector for
///   single-graph formats (`fmt == 2 || fmt == 3`).
/// * [renameBlankNodes]: `1` to standardize file blank-node labels apart, `0`
///   to preserve raw blank-node labels on initial empty-store or pre-scoped
///   loads.
/// * [maxMemMb]: Batch memory budget in MiB (`>= 16 && >= numThreads`).
/// * [numThreads]: Background SSTable encoder thread count (`>= 1`).
/// * [cancelToken]: Optional cooperative cancellation token.
/// * [outBuf]: Output slot populated with UTF-8 diagnostic text on `< 0`.
///
/// Return status codes:
/// * `0`: All staged SSTables atomically ingested into RocksDB.
/// * `-1` / `-4` / `-6` / `-8` / `-9` / `-20..-29`: Invalid argument, panic,
///   cancelled before ingestion (staged SSTs swept), compiled without
///   `rocksdb`, RDF syntax error (staged SSTs swept), or categorized
///   storage/file failure (staged SSTs swept).
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Uint8,
    Pointer<Uint8>,
    Size,
    Uint8,
    Size,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_bulk_load_file(
  Pointer<OxiStoreHandle> handle,
  int fmt,
  Pointer<Uint8> pathPtr,
  int pathLen,
  Pointer<Uint8> basePtr,
  int baseLen,
  int isNamedTarget,
  Pointer<Uint8> targetPtr,
  int targetLen,
  int renameBlankNodes,
  int maxMemMb,
  int numThreads,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Stateless snapshot export of the full dataset or a single graph into a
/// bounded Rust byte buffer (`isLeaf: false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Non-null store handle.
/// * [fmt]: Wire format tag (`0`..`1` when `hasTarget == 0`; `2`..`3` when
///   `hasTarget == 1`).
/// * [hasTarget]: `0` for full dataset export, `1` for single-graph export.
/// * [isNamedTarget] / [targetPtr] / [targetLen]: Graph selector when
///   `hasTarget == 1`.
/// * [maxBytes]: Maximum serialized output size (`-7` when exceeded).
/// * [cancelToken]: Optional cooperative cancellation token.
/// * [outBuf]: Output slot receiving serialized UTF-8 RDF bytes on `0` or
///   diagnostic text on `< 0` (free via [oxi_bytes_free]).
///
/// Return status codes:
/// * `0`: Snapshot serialized into [outBuf].
/// * `-1` / `-3` / `-4` / `-6` / `-7` / `-20..-29`: Invalid argument,
///   serialization error, panic, cancelled, `maxResultBytes` exceeded, or
///   storage error.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Uint8,
    Uint8,
    Pointer<Uint8>,
    Size,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_dump_bytes(
  Pointer<OxiStoreHandle> handle,
  int fmt,
  int hasTarget,
  int isNamedTarget,
  Pointer<Uint8> targetPtr,
  int targetLen,
  int maxBytes,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);

/// Stateless snapshot export of the full dataset or a single graph streamed to
/// disk with atomic sibling temp-file replacement (`isLeaf: false` — run on a
/// worker isolate).
///
/// Return status codes:
/// * `0`: Temp file flushed, synced, and atomically renamed over
///   `pathPtr[..pathLen]`.
/// * `-1` / `-4` / `-6` / `-20..-29`: Invalid argument, panic, cancelled (temp
///   file unlinked without clobbering any pre-existing target file), or
///   categorized storage/OS file failure.
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Uint8,
    Pointer<Uint8>,
    Size,
    Uint8,
    Uint8,
    Pointer<Uint8>,
    Size,
    Pointer<OxiCancelToken>,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_dump_file(
  Pointer<OxiStoreHandle> handle,
  int fmt,
  Pointer<Uint8> pathPtr,
  int pathLen,
  int hasTarget,
  int isNamedTarget,
  Pointer<Uint8> targetPtr,
  int targetLen,
  Pointer<OxiCancelToken> cancelToken,
  Pointer<OxiBuffer> outBuf,
);
