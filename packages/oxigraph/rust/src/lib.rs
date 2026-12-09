//! C Application Binary Interface (**C ABI**) bridge between Dart (`dart:ffi`)
//! and the Rust [`oxigraph`] (`v0.5.13`) RDF 1.2 / SPARQL 1.2 quad store.
//!
//! # Guide for Dart Maintainers (No Prior Rust Experience Assumed)
//!
//! Dart cannot call Rust methods or inspect Rust structs directly because the
//! Rust compiler does not guarantee a stable in-memory layout across versions.
//! Instead, `hook/build.dart` compiles this crate into a native shared library
//! (`.so` on Linux, `.dylib` on macOS, `.dll` on Windows), and this file
//! exports plain C-callable functions mirroring `lib/src/ffi/bindings.dart`.
//!
//! ## Crate Module Map
//!
//! * `lib.rs` (this file): Thin `#[unsafe(no_mangle)] pub extern "C" fn` symbol
//!   table. Every exported entry point validates top-level output pointers,
//!   zeros output descriptors, and wraps domain execution inside a
//!   [`std::panic::catch_unwind`] panic firewall.
//! * `ffi_buffer`: Heap-allocated opaque handles ([`OxiStoreHandle`],
//!   [`OxiCancelToken`]), the C-layout [`OxiBuffer`] byte-transfer struct,
//!   `BoundedVecWriter` (`maxResultBytes` enforcement), and null-safe input
//!   slice helpers.
//! * `storage`: RocksDB on-disk store lifecycle (`open`, `openReadOnly`),
//!   process-wide canonical-path conflict registry (`OPEN_PATHS`), live
//!   checkpoint `backup`, `flush`, `optimize`, startup/post-failure cleanup of
//!   orphaned `bulk-*.sst` files, snapshot `len`, and path-scrubbed `-20..-29`
//!   error classification (plus `--no-default-features` `-8` stubs).
//! * `sparql`: W3C SPARQL 1.2 snapshot Query (`SELECT`, `ASK`, `CONSTRUCT`,
//!   `DESCRIBE`) and transactional Update evaluation with protocol dataset
//!   overrides, pre-commit cancellation rollback, and storage-error surfacing.
//! * `gsp`: W3C SPARQL 1.2 Graph Store Protocol (`head`, `get`, `put`,
//!   `merge`, `create`, `delete`) with `O(log N)` single-quad prefix existence
//!   seeks, `graphs_cf` catalog pruning, and blank-node standardization apart.
//! * `io`: W3C RDF 1.2 dataset (`N-Quads`, `TriG`) and single-graph
//!   (`N-Triples`, `Turtle`) transactional loading (`load*`), exclusive
//!   SST-staged atomic RocksDB bulk loading (`bulkLoad*`), and stateless
//!   snapshot export (`dump*`) with sibling temp-file atomic rename.
//!
//! ## Six Core FFI Rules
//!
//! 1. **Symbol export & unconditional C ABI parity (`#[unsafe(no_mangle)]`):**
//!    * `extern "C"` selects the platform C calling convention so Dart's
//!      `@Native` FFI trampolines pass arguments and return values in the
//!      expected CPU registers.
//!    * `#[unsafe(no_mangle)]` disables Rust symbol name mangling so the
//!      compiled library exports exact function names (`oxi_store_query`, etc.).
//!      (In Rust 2024 edition, `no_mangle` is wrapped in `#[unsafe(...)]`
//!      because C symbol names share a single process-wide namespace.)
//!    * When consumers opt into pure-Rust builds via
//!      `hooks.user_defines.oxigraph.rocksdb: false` (`--no-default-features`),
//!      every RocksDB entry point **remains exported** and returns status `-8`
//!      so Dart `@Native` symbol resolution never fails with a missing-symbol
//!      error.
//!
//! 2. **Two separate heaps — never mix Dart `calloc` and Rust `Box` / `Vec`:**
//!    * **Dart -> Rust inputs (`*const u8` + `usize`):** Dart encodes strings
//!      or byte buffers into temporary C-heap memory (`calloc<Uint8>`), passes
//!      `(ptr, len)` (never null-terminated C strings), and frees those input
//!      buffers in a Dart `finally` block after FFI returns. Rust borrows input
//!      slices read-only for the duration of the call and **must never free
//!      them**.
//!    * **Rust -> Dart handles and buffers ([`OxiStoreHandle`],
//!      [`OxiCancelToken`], [`OxiBuffer`]):** Rust allocates long-lived handles
//!      via [`Box::into_raw`] and variable-length output payloads via
//!      [`Vec<u8>`] transferred into [`OxiBuffer`]. Dart **must not** pass
//!      these pointers to `calloc.free`; Dart must call [`oxi_store_free`],
//!      [`oxi_cancel_token_free`], or [`oxi_bytes_free`] so Rust's allocator
//!      deallocates them with the exact original size, capacity, and alignment.
//!
//! 3. **Panic firewall ([`catch_unwind`]):**
//!    * A Rust `panic!` is an unwinding runtime failure (such as an out-of-bounds
//!      index or internal assertion). Allowing a Rust panic to unwind across an
//!      `extern "C"` boundary into the Dart VM is **Undefined Behavior (UB)**
//!      in Rust and immediately aborts the Dart process.
//!    * Every `extern "C"` entry point wraps its body in [`catch_unwind`]
//!      ([`AssertUnwindSafe`]), converting any unexpected panic into status
//!      `-4` (or `nullptr` / no-op on lifecycle helpers).
//!
//! 4. **Cross-isolate thread safety (`Send` + `Sync`) & concurrency fencing:**
//!    * Dart worker isolates (`Isolate.run`) execute on separate OS threads and
//!      share native handles by passing raw integer memory addresses
//!      (`Pointer.address`).
//!    * [`oxigraph::store::Store`] implements Rust's `Send` and `Sync` traits
//!      using Multi-Version Concurrency Control (**MVCC**), allowing concurrent
//!      snapshot readers alongside one serialized transaction. Exclusive
//!      SSTable bulk loads (`oxi_store_bulk_load_file`) are fenced on the Dart
//!      side by `PermitCoordinator` (`PermitMode.exclusiveBarrier`) so zero
//!      concurrent readers or writers run during SSTable ingestion.
//!    * [`CancellationToken`] wraps an atomic boolean (`Arc<AtomicBool>`) that
//!      Dart's main isolate flips via [`oxi_cancel_token_cancel`] (`isLeaf:
//!      true`) when a deadline `Timer` fires or `OxigraphStore.close()` runs.
//!
//! 5. **Non-blocking RocksDB shutdown (`oxi_store_free` is `isLeaf: false`):**
//!    * Dropping a persistent RocksDB `Store` joins background flush/compaction
//!      threads and closes SSTable descriptors. `bindings.dart` declares
//!      [`oxi_store_free`] with `isLeaf: false` and `StoreKernel.close()` runs
//!      it on a worker isolate so RocksDB teardown never stalls Dart's main
//!      event loop or blocks Dart VM garbage-collection safepoints.
//!
//! 6. **Zero source-text & host-path leakage across FFI:**
//!    * Error messages written into `out_buf` on negative status codes never
//!      echo raw SPARQL tokens, RDF literals, IRIs, or host filesystem paths.
//!      SPARQL (`-2`) and RDF (`-9`) syntax errors report numeric `line`,
//!      `column`, and byte `offset` coordinates only; storage and OS file
//!      errors (`-20..-29`) emit fixed, path-free static English explanations.
//!
//! ## Unified `i32` Return Status Matrix
//!
//! | Status | Meaning | Dart Mapping in `StoreKernel` |
//! | :---: | :--- | :--- |
//! | `0` / `1` | Success (`1` = variant outcome: `.nt` graph query, GSP `created`, `absent` / `notFound`, or `create` candidate IRI collision) | Typed Dart return value |
//! | `-1` | Null FFI pointer, invalid UTF-8 slice, unknown format tag, or invalid IRI argument | `ArgumentError` |
//! | `-2` | SPARQL 1.2 query/update syntax error (1-based line & column only) | `SparqlSyntaxException` |
//! | `-3` | Non-storage SPARQL evaluation failure or internal GSP N-Triples error | `SparqlEvaluationException` |
//! | `-4` | Caught Rust panic across `catch_unwind` boundary | `SparqlEvaluationException` (SPARQL/GSP/`length`) or `OxigraphStorageException(ioError)` (lifecycle/maintenance/I/O) |
//! | `-5` | Protocol `using-*` dataset conflicts with inline `USING` / `WITH` | `SparqlDatasetConflictException` |
//! | `-6` | Cooperative cancellation via [`OxiCancelToken`] (uncommitted work rolled back) | `OxigraphStoreStateError(closed)` on `close()`, else `SparqlEngineTimeoutException` |
//! | `-7` | Serialized in-memory output exceeded `maxResultBytes` | `SparqlEngineQuotaException('maxResultBytes')` |
//! | `-8` | Built with `rocksdb` feature disabled (`--no-default-features`) | `UnsupportedError` |
//! | `-9` | RDF 1.2 syntax error (1-based line/column + 0-based byte offset only) | `FormatException` |
//! | `-10` | `GraphStore.get` triple count exceeded `maxGraphTriples` | `SparqlEngineQuotaException('maxGraphTriples')` |
//! | `-11` | Transactional `load*` quad count exceeded `maxTransactionalQuads` | `SparqlEngineQuotaException('maxTransactionalQuads')` |
//! | `-20..-29` | Categorized, path-scrubbed storage/file failure (`-20` `lockHeld`, `-21` `alreadyExists`, `-22` `notFound`, `-23` `permissionDenied`, `-24` `diskFull`, `-25` `tooManyOpenFiles`, `-26` `readOnlyFilesystem`, `-27` `incompatibleVersion`, `-28` `corrupted`, `-29` `ioError`) | `OxigraphStorageException` uniformly across all methods |

mod ffi_buffer;
mod gsp;
mod io;
mod sparql;
mod storage;

use ffi_buffer::write_out_buffer;
pub use ffi_buffer::{OxiBuffer, OxiCancelToken, OxiStoreHandle};
use oxigraph::sparql::CancellationToken;
use oxigraph::store::Store;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;

/// Queries whether this native library was compiled with the `rocksdb` Cargo
/// feature enabled (`isLeaf: true` in `bindings.dart`).
///
/// Evaluates `cfg!(feature = "rocksdb")` at compile time, returning `1` when
/// persistent RocksDB storage is compiled in (the default) or `0` when built in
/// pure-Rust mode (`hooks.user_defines.oxigraph.rocksdb: false`).
#[unsafe(no_mangle)]
pub extern "C" fn oxi_rocksdb_is_supported() -> u8 {
    if cfg!(feature = "rocksdb") { 1 } else { 0 }
}

/// Allocates a new pure-Rust MVCC in-memory Oxigraph [`Store`] and returns an
/// owned opaque pointer (or `nullptr` if initialization fails or panics).
///
/// Ownership of a non-null pointer transfers to Dart, which must eventually
/// release it via [`oxi_store_free`] (either explicitly in
/// `OxigraphStore.close()` or via Dart's backup `NativeFinalizer`).
#[unsafe(no_mangle)]
pub extern "C" fn oxi_store_new() -> *mut OxiStoreHandle {
    catch_unwind(|| match Store::new() {
        // `Box::new` allocates on the Rust heap; `Box::into_raw` relinquishes
        // Rust's automatic scope cleanup and hands the raw pointer to Dart.
        Ok(store) => Box::into_raw(Box::new(OxiStoreHandle::new(store, None))),
        Err(_) => ptr::null_mut(),
    })
    .unwrap_or(ptr::null_mut())
}

/// Opens or creates a persistent writable RocksDB-backed Oxigraph [`Store`] at
/// `path_ptr[..path_len]` with open file descriptors capped at
/// `max_open_files`.
///
/// Recursively creates missing parent directories, registers the canonicalized
/// directory path in the process-wide conflict table (`OPEN_PATHS`), opens
/// RocksDB, and sweeps any `SIGKILL`-orphaned `bulk-<digits>.sst` staging
/// files.
///
/// # Return Status Codes (`i32`)
/// * `0`: Store opened; `*out_handle` holds a live `*mut OxiStoreHandle`.
/// * `-1`: Null output pointer, invalid UTF-8/empty path, or `max_open_files < 48`.
/// * `-4`: Caught Rust panic.
/// * `-8`: Compiled without the `rocksdb` feature.
/// * `-20..-29`: Categorized, path-scrubbed storage/OS failure (e.g. `-20`
///   `lockHeld`).
///
/// # Safety
/// * `out_handle` and `out_buf` must be valid writable pointers.
/// * If `path_len > 0`, `path_ptr` must point to `path_len` immutable bytes
///   for the duration of this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_open(
    path_ptr: *const u8,
    path_len: usize,
    max_open_files: u32,
    out_handle: *mut *mut OxiStoreHandle,
    out_buf: *mut OxiBuffer,
) -> i32 {
    // Initialize outputs to empty/null upfront so Dart always reads a valid
    // zeroed `OxiBuffer` and null handle even on early validation exits.
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if !out_handle.is_null() {
        unsafe { ptr::write(out_handle, ptr::null_mut()) };
    }
    if out_handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("Null FFI output pointer."));
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| unsafe {
        storage::open_store(path_ptr, path_len, max_open_files, out_handle, out_buf)
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic while opening persistent store."),
            );
        }
        -4
    })
}

/// Opens an existing RocksDB-backed Oxigraph [`Store`] at
/// `path_ptr[..path_len]` in read-only snapshot mode.
///
/// Rejects in-process conflicts against any active writable handle on the same
/// canonical path (`-20` `lockHeld`) while allowing multiple concurrent
/// read-only handles on the same snapshot directory.
///
/// # Return Status Codes (`i32`)
/// * `0`: Store opened; `*out_handle` holds a live `*mut OxiStoreHandle`.
/// * `-1`: Null output pointer or invalid UTF-8/empty path.
/// * `-4`: Caught Rust panic.
/// * `-8`: Compiled without the `rocksdb` feature.
/// * `-20..-29`: Categorized, path-scrubbed storage/OS failure (e.g. `-20`
///   `lockHeld`, `-22` `notFound`, `-27` `incompatibleVersion`).
///
/// # Safety
/// * `out_handle` and `out_buf` must be valid writable pointers.
/// * If `path_len > 0`, `path_ptr` must point to `path_len` immutable bytes
///   for the duration of this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_open_read_only(
    path_ptr: *const u8,
    path_len: usize,
    out_handle: *mut *mut OxiStoreHandle,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if !out_handle.is_null() {
        unsafe { ptr::write(out_handle, ptr::null_mut()) };
    }
    if out_handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("Null FFI output pointer."));
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| unsafe {
        storage::open_read_only_store(path_ptr, path_len, out_handle, out_buf)
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic while opening read-only store."),
            );
        }
        -4
    })
}

/// Creates a consistent live RocksDB checkpoint backup of `handle` at
/// `path_ptr[..path_len]` (using hard links when on the same filesystem).
///
/// # Return Status Codes (`i32`)
/// * `0`: Checkpoint backup created.
/// * `-1`: Null pointer or invalid UTF-8/empty target path.
/// * `-4`: Caught Rust panic.
/// * `-8`: Compiled without the `rocksdb` feature.
/// * `-20..-29`: Categorized storage error (`-21` `alreadyExists` if target
///   directory already exists or resolves to an active open store).
///
/// # Safety
/// * `handle` must be a valid live [`OxiStoreHandle`] and `out_buf` writable.
/// * If `path_len > 0`, `path_ptr` must point to `path_len` immutable bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_backup(
    handle: *const OxiStoreHandle,
    path_ptr: *const u8,
    path_len: usize,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe { storage::backup_store(store, path_ptr, path_len, out_buf) }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during store backup."),
            );
        }
        -4
    })
}

/// Flushes RocksDB in-memory memtables and write-ahead log buffers for
/// `handle` to persistent storage.
///
/// # Return Status Codes (`i32`)
/// * `0`: Flush succeeded.
/// * `-1` / `-4` / `-8` / `-20..-29`: Invalid pointer, panic, RocksDB disabled,
///   or categorized storage failure.
///
/// # Safety
/// `handle` must be a valid live [`OxiStoreHandle`] and `out_buf` writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_flush(
    handle: *const OxiStoreHandle,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe { storage::flush_store(store, out_buf) }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during store flush."),
            );
        }
        -4
    })
}

/// Compacts all 11 RocksDB column families for `handle` on disk.
///
/// Runs non-preemptibly inside RocksDB C++ (`rocksdb_compact_range_cf_opt`).
///
/// # Return Status Codes (`i32`)
/// * `0`: Compaction succeeded.
/// * `-1` / `-4` / `-8` / `-20..-29`: Invalid pointer, panic, RocksDB disabled,
///   or categorized storage failure.
///
/// # Safety
/// `handle` must be a valid live [`OxiStoreHandle`] and `out_buf` writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_optimize(
    handle: *const OxiStoreHandle,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe { storage::optimize_store(store, out_buf) }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during store compaction."),
            );
        }
        -4
    })
}

/// Allocates a new atomic [`OxiCancelToken`] on the Rust heap (returning
/// `nullptr` on failure).
///
/// Marked `isLeaf: true` in `bindings.dart` because allocating an atomic
/// boolean flag completes in nanoseconds without blocking. Must be paired with
/// [`oxi_cancel_token_free`] strictly after the worker isolate using the token
/// exits FFI.
#[unsafe(no_mangle)]
pub extern "C" fn oxi_cancel_token_new() -> *mut OxiCancelToken {
    catch_unwind(|| Box::into_raw(Box::new(OxiCancelToken(CancellationToken::new()))))
        .unwrap_or(ptr::null_mut())
}

/// Signals cooperative cancellation on `token` (`isLeaf: true` `O(1)` atomic
/// store).
///
/// Safe to call from Dart's main isolate (inside a deadline `Timer` or
/// `OxigraphStore.close()`) while a worker isolate is concurrently polling the
/// same `token` inside SPARQL, GSP, or RDF I/O execution.
///
/// # Safety
/// `token` must be null (no-op) or a live pointer returned by
/// [`oxi_cancel_token_new`] that has not yet been passed to
/// [`oxi_cancel_token_free`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_cancel_token_cancel(token: *const OxiCancelToken) {
    if !token.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            (*token).0.cancel();
        }));
    }
}

/// Frees an [`OxiCancelToken`] previously allocated by
/// [`oxi_cancel_token_new`] (`isLeaf: true`).
///
/// # Safety
/// `token` must be null (no-op) or a live pointer returned by
/// [`oxi_cancel_token_new`] that is **no longer referenced by any running
/// worker isolate** (always invoke inside `isolateFuture.whenComplete(...)` in
/// Dart, never inside the timeout `Timer` callback itself).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_cancel_token_free(token: *mut OxiCancelToken) {
    if !token.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            // `Box::from_raw` reclaims heap ownership so `drop` releases the
            // allocation through Rust's allocator.
            drop(Box::from_raw(token));
        }));
    }
}

/// Counts total quads across the default and all named graphs in `handle`
/// using an MVCC read snapshot (`Store::len`), writing the 64-bit count into
/// `*out_len`.
///
/// Safe on both read-write and `openReadOnly` handles because `Store::len`
/// never opens a write transaction. Kept `isLeaf: false` and dispatched on a
/// worker isolate because `Store::len` performs an `O(N)` table key scan.
///
/// # Return Status Codes (`i32`)
/// * `0`: Succeeded; `*out_len` contains the non-negative quad count.
/// * `-1`: Null handle or output pointer.
/// * `-3`: Quad count overflowed `i64::MAX`.
/// * `-4`: Caught Rust panic.
/// * `-20..-29`: Categorized storage error.
///
/// # Safety
/// `handle`, `out_len`, and `out_buf` must be valid live pointers (`out_len`
/// and `out_buf` writable).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_len(
    handle: *const OxiStoreHandle,
    out_len: *mut i64,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if !out_len.is_null() {
        unsafe { ptr::write(out_len, 0) };
    }
    if handle.is_null() || out_len.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output pointer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe { storage::store_len(store, out_len, out_buf) }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic while reading store quad count."),
            );
        }
        -4
    })
}

/// Executes a UTF-8 W3C SPARQL 1.2 Update request inside an atomic [`Store`]
/// transaction with pre-commit cancellation rollback.
///
/// # Return Status Codes (`i32`)
/// * `0`: Transaction committed cleanly (`out_buf` is empty).
/// * `-1`: Null pointer, invalid UTF-8 input, or invalid IRI argument.
/// * `-2`: SPARQL 1.2 syntax error (1-based line/column coordinates only).
/// * `-3`: Non-storage runtime update evaluation failure.
/// * `-4`: Caught Rust panic.
/// * `-5`: Protocol `using-*` dataset conflicts with inline `USING` / `WITH`.
/// * `-6`: Cancelled via `cancel_token` prior to commit (rolled back).
/// * `-20..-29`: Categorized storage error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Every `(ptr, len)` byte slice with `len > 0` must point to `len` valid,
///   immutable bytes for the duration of this call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_update(
    handle: *const OxiStoreHandle,
    sparql_ptr: *const u8,
    sparql_len: usize,
    base_ptr: *const u8,
    base_len: usize,
    has_dataset: u8,
    using_graphs_ptr: *const u8,
    using_graphs_len: usize,
    using_named_graphs_ptr: *const u8,
    using_named_graphs_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            sparql::execute_update(
                store,
                sparql_ptr,
                sparql_len,
                base_ptr,
                base_len,
                has_dataset,
                using_graphs_ptr,
                using_graphs_len,
                using_named_graphs_ptr,
                using_named_graphs_len,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during SPARQL update evaluation."),
            );
        }
        -4
    })
}

/// Executes a UTF-8 W3C SPARQL 1.2 Query (`SELECT`, `ASK`, `CONSTRUCT`, or
/// `DESCRIBE`) against an MVCC read snapshot of `handle` with bounded output
/// serialization.
///
/// # Return Status Codes (`i32`)
/// * `0`: Succeeded (`SELECT` or `ASK`); `out_buf` holds UTF-8 `.srj` JSON.
/// * `1`: Succeeded (`CONSTRUCT` or `DESCRIBE`); `out_buf` holds UTF-8
///   `N-Triples`.
/// * `-1`: Null pointer, invalid UTF-8 input, or invalid IRI argument.
/// * `-2`: SPARQL 1.2 syntax error (1-based line/column coordinates only).
/// * `-3`: Non-storage query evaluation or serialization failure.
/// * `-4`: Caught Rust panic.
/// * `-6`: Cancelled via `cancel_token`.
/// * `-7`: Serialized output exceeded `max_result_bytes`.
/// * `-20..-29`: Categorized storage error (including corrupted storage terms).
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Every `(ptr, len)` byte slice with `len > 0` must point to `len` valid,
///   immutable bytes for the duration of this call.
/// * If `cancel_token` is non-null, it must remain live until return; any
///   non-null buffer written to `*out_buf` must be freed via [`oxi_bytes_free`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_query(
    handle: *const OxiStoreHandle,
    sparql_ptr: *const u8,
    sparql_len: usize,
    base_ptr: *const u8,
    base_len: usize,
    has_dataset: u8,
    default_graphs_ptr: *const u8,
    default_graphs_len: usize,
    named_graphs_ptr: *const u8,
    named_graphs_len: usize,
    max_result_bytes: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            sparql::execute_query(
                store,
                sparql_ptr,
                sparql_len,
                base_ptr,
                base_len,
                has_dataset,
                default_graphs_ptr,
                default_graphs_len,
                named_graphs_ptr,
                named_graphs_len,
                max_result_bytes,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during SPARQL query evaluation."),
            );
        }
        -4
    })
}

/// Frees a Rust `Vec<u8>` buffer previously transferred to Dart via
/// [`OxiBuffer`] (`isLeaf: true`).
///
/// Reconstructs the original `Vec<u8>` from `(ptr, len, cap)` and drops it
/// immediately so Rust's allocator releases the exact `cap`-sized heap block.
///
/// # Safety
/// `(ptr, len, cap)` must originate from an [`OxiBuffer`] populated by this
/// crate and must be freed **at most once** (`ptr.is_null()` or `cap == 0` is
/// a safe no-op).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_bytes_free(ptr: *mut u8, len: usize, cap: usize) {
    if !ptr.is_null() && cap > 0 {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            drop(Vec::from_raw_parts(ptr, len, cap));
        }));
    }
}

/// Frees an [`OxiStoreHandle`] previously allocated by [`oxi_store_new`],
/// [`oxi_store_open`], or [`oxi_store_open_read_only`].
///
/// Declared `isLeaf: false` in `bindings.dart` and dispatched on a worker
/// isolate by `StoreKernel.close()` because dropping a persistent RocksDB
/// `Store` joins background flush/compaction threads and closes SSTables.
/// Dropping [`OxiStoreHandle`] automatically drops `Store` *first* and removes
/// any canonical path reservation from `OPEN_PATHS` *second*.
///
/// # Safety
/// `handle` must be null (no-op) or a live pointer with zero concurrent FFI
/// calls executing against it, and must not be freed more than once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_free(handle: *mut OxiStoreHandle) {
    if !handle.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            drop(Box::from_raw(handle));
        }));
    }
}

/// Probes W3C Graph Store Protocol graph existence via an `O(log N)`
/// single-quad prefix seek (`GraphStore.head`).
///
/// # Return Status Codes (`i32`)
/// * `0`: Graph exists (always `0` for the default graph; `>= 1` quad for a
///   named graph).
/// * `1`: Named graph is absent (`0` quads in `gspo_cf`).
/// * `-1` / `-4` / `-20..-29`: Invalid IRI/pointer, panic, or storage error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * If `iri_len > 0`, `iri_ptr` must point to `iri_len` immutable bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_gsp_head(
    handle: *const OxiStoreHandle,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe { gsp::gsp_head(store, is_named, iri_ptr, iri_len, out_buf) }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during GraphStore.head."),
            );
        }
        -4
    })
}

/// Serializes a single target graph snapshot as UTF-8 `N-Triples`
/// (`GraphStore.get`), enforcing both `max_triples` (`-10`) and `max_bytes`
/// (`-7`).
///
/// # Return Status Codes (`i32`)
/// * `0`: Graph serialized into `*out_buf` (may be empty for an empty default
///   graph).
/// * `1`: Target named graph is absent (`0` quads; `*out_buf` is empty).
/// * `-1` / `-3` / `-4` / `-6` / `-7` / `-10` / `-20..-29`: Invalid argument,
///   serialization error, panic, cancelled, `maxResultBytes` exceeded,
///   `maxGraphTriples` exceeded, or storage error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * If `iri_len > 0`, `iri_ptr` must point to `iri_len` immutable bytes.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_gsp_get(
    handle: *const OxiStoreHandle,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    max_bytes: usize,
    max_triples: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            gsp::gsp_get(
                store,
                is_named,
                iri_ptr,
                iri_len,
                max_bytes,
                max_triples,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during GraphStore.get."),
            );
        }
        -4
    })
}

/// Atomically replaces a target graph with worker-encoded `N-Triples` bytes
/// (`GraphStore.put`), standardizing blank nodes apart and pruning `graphs_cf`
/// when `nt_len == 0`.
///
/// # Return Status Codes (`i32`)
/// * `0`: `GraphWriteOutcome.updated` (default graph, pre-existing named
///   graph, or empty replacement).
/// * `1`: `GraphWriteOutcome.created` (named graph had `0` prior quads and
///   `>= 1` quad was inserted).
/// * `-1` / `-3` / `-4` / `-6` / `-20..-29`: Invalid argument, unexpected
///   internal N-Triples parse error, panic, cancelled (rolled back), or
///   storage error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Non-empty `(iri_ptr, iri_len)` and `(nt_ptr, nt_len)` slices must be
///   immutable and readable for the duration of the call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_gsp_put(
    handle: *const OxiStoreHandle,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    nt_ptr: *const u8,
    nt_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            gsp::gsp_put(
                store,
                is_named,
                iri_ptr,
                iri_len,
                nt_ptr,
                nt_len,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during GraphStore.put."),
            );
        }
        -4
    })
}

/// Atomically merges worker-encoded `N-Triples` bytes (with blank nodes
/// standardized apart via `RdfParser::rename_blank_nodes`) into a target graph
/// (`GraphStore.merge`).
///
/// # Return Status Codes (`i32`)
/// * `0`: `GraphWriteOutcome.updated`.
/// * `1`: `GraphWriteOutcome.created` (named graph had `0` prior quads and
///   `>= 1` quad was inserted).
/// * `-1` / `-3` / `-4` / `-6` / `-20..-29`: Invalid argument, internal parse
///   error, panic, cancelled (rolled back), or storage error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Non-empty `(iri_ptr, iri_len)` and `(nt_ptr, nt_len)` slices must be
///   immutable and readable for the duration of the call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_gsp_merge(
    handle: *const OxiStoreHandle,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    nt_ptr: *const u8,
    nt_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            gsp::gsp_merge(
                store,
                is_named,
                iri_ptr,
                iri_len,
                nt_ptr,
                nt_len,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during GraphStore.merge."),
            );
        }
        -4
    })
}

/// Atomically creates a newly minted named graph `iri_ptr[..iri_len]`
/// containing `nt_ptr[..nt_len]` if and only if that graph IRI is unoccupied
/// in both `graphs_cf` and `gspo_cf` (`GraphStore.create`).
///
/// # Return Status Codes (`i32`)
/// * `0`: Candidate IRI was unoccupied and transaction committed.
/// * `1`: Candidate IRI collided with an existing catalog entry or quad (no
///   mutation performed; Dart worker mints a fresh 128-bit candidate and
///   retries inside the same write permit).
/// * `-1` / `-3` / `-4` / `-6` / `-20..-29`: Invalid argument, internal parse
///   error, panic, cancelled (rolled back), or storage error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Non-empty `(iri_ptr, iri_len)` and `(nt_ptr, nt_len)` slices must be
///   immutable and readable for the duration of the call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_gsp_create(
    handle: *const OxiStoreHandle,
    iri_ptr: *const u8,
    iri_len: usize,
    nt_ptr: *const u8,
    nt_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            gsp::gsp_create(
                store,
                iri_ptr,
                iri_len,
                nt_ptr,
                nt_len,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during GraphStore.create."),
            );
        }
        -4
    })
}

/// Atomically clears the default graph or removes a named graph and its
/// `graphs_cf` catalog entry (`GraphStore.delete`).
///
/// # Return Status Codes (`i32`)
/// * `0`: `GraphDeleteOutcome.deleted` (default graph cleared, or named graph
///   had `>= 1` quad and was removed).
/// * `1`: `GraphDeleteOutcome.notFound` (named graph had `0` quads; any empty
///   orphaned `graphs_cf` catalog entry is still purged).
/// * `-1` / `-4` / `-6` / `-20..-29`: Invalid argument, panic, cancelled
///   (rolled back), or storage error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * If `iri_len > 0`, `iri_ptr` must point to `iri_len` immutable bytes.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_gsp_delete(
    handle: *const OxiStoreHandle,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe { gsp::gsp_delete(store, is_named, iri_ptr, iri_len, cancel_token, out_buf) }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during GraphStore.delete."),
            );
        }
        -4
    })
}

/// Loads W3C RDF 1.2 dataset (`0` N-Quads, `1` TriG) or single-graph (`2`
/// N-Triples, `3` Turtle) bytes from `data_ptr[..data_len]` inside an atomic,
/// cancellable MVCC transaction capped at `max_quads`.
///
/// # Return Status Codes (`i32`)
/// * `0`: Transaction committed cleanly.
/// * `-1`: Invalid pointer, format tag, base IRI, or target graph IRI.
/// * `-4`: Caught Rust panic.
/// * `-6`: Cancelled via `cancel_token` (rolled back).
/// * `-9`: Coordinate-only RDF syntax error (`line`, `column`, byte `offset`).
/// * `-11`: Parsed quad count exceeded `max_quads` (rolled back).
/// * `-20..-29`: Categorized storage or I/O error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Non-empty input slices must be immutable and readable for the call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_load_bytes(
    handle: *const OxiStoreHandle,
    fmt: u8,
    data_ptr: *const u8,
    data_len: usize,
    base_ptr: *const u8,
    base_len: usize,
    is_named_target: u8,
    target_ptr: *const u8,
    target_len: usize,
    max_quads: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            io::load_bytes(
                store,
                fmt,
                data_ptr,
                data_len,
                base_ptr,
                base_len,
                is_named_target,
                target_ptr,
                target_len,
                max_quads,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during RDF byte load."),
            );
        }
        -4
    })
}

/// Streams a W3C RDF 1.2 dataset or single-graph file from
/// `path_ptr[..path_len]` through a 64 KiB buffered reader inside an atomic,
/// cancellable MVCC transaction capped at `max_quads`.
///
/// # Return Status Codes (`i32`)
/// * `0`: Transaction committed cleanly.
/// * `-1` / `-4` / `-6` / `-9` / `-11` / `-20..-29`: Same as
///   [`oxi_store_load_bytes`] (with missing files mapped to `-22` `notFound`).
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Non-empty input slices must be immutable and readable for the call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_load_file(
    handle: *const OxiStoreHandle,
    fmt: u8,
    path_ptr: *const u8,
    path_len: usize,
    base_ptr: *const u8,
    base_len: usize,
    is_named_target: u8,
    target_ptr: *const u8,
    target_len: usize,
    max_quads: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            io::load_file(
                store,
                fmt,
                path_ptr,
                path_len,
                base_ptr,
                base_len,
                is_named_target,
                target_ptr,
                target_len,
                max_quads,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during RDF file load."),
            );
        }
        -4
    })
}

/// Streams a larger-than-RAM W3C RDF 1.2 dataset or single-graph file from
/// `path_ptr[..path_len]` into RocksDB SSTable staging (`Store::bulk_loader`)
/// with bounded batch memory (`max_mem_mb`) and threads (`num_threads`),
/// preserving file-wide blank-node co-references and unlinking all staged
/// `bulk-*.sst` files on any failure or cancellation.
///
/// Must be invoked under `PermitMode.exclusiveBarrier` on a persistent
/// writable RocksDB handle.
///
/// # Return Status Codes (`i32`)
/// * `0`: All staged SSTables ingested atomically.
/// * `-1`: Invalid pointer, format tag, IRI, or memory/thread bounds.
/// * `-4`: Caught Rust panic.
/// * `-6`: Cancelled via `cancel_token` (staged SSTables unlinked).
/// * `-8`: Compiled without the `rocksdb` feature.
/// * `-9`: Coordinate-only RDF syntax error (staged SSTables unlinked).
/// * `-20..-29`: Categorized storage or file I/O error (staged SSTables
///   unlinked).
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Non-empty input slices must be immutable and readable for the call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_bulk_load_file(
    handle: *const OxiStoreHandle,
    fmt: u8,
    path_ptr: *const u8,
    path_len: usize,
    base_ptr: *const u8,
    base_len: usize,
    is_named_target: u8,
    target_ptr: *const u8,
    target_len: usize,
    rename_blank_nodes: u8,
    max_mem_mb: usize,
    num_threads: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let handle_ref = unsafe { &*handle };
        unsafe {
            io::bulk_load_file(
                handle_ref,
                fmt,
                path_ptr,
                path_len,
                base_ptr,
                base_len,
                is_named_target,
                target_ptr,
                target_len,
                rename_blank_nodes,
                max_mem_mb,
                num_threads,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during RDF bulk load."),
            );
        }
        -4
    })
}

/// Serializes an MVCC snapshot of the full dataset (`has_target == 0`) or a
/// single target graph (`has_target != 0`) into `*out_buf` capped at
/// `max_bytes`.
///
/// # Return Status Codes (`i32`)
/// * `0`: Serialized UTF-8 RDF bytes written into `*out_buf`.
/// * `-1` / `-3` / `-4` / `-6` / `-7` / `-20..-29`: Invalid argument,
///   serialization error, panic, cancelled, `maxResultBytes` exceeded, or
///   storage error.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Non-empty input slices must be immutable and readable for the call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_dump_bytes(
    handle: *const OxiStoreHandle,
    fmt: u8,
    has_target: u8,
    is_named_target: u8,
    target_ptr: *const u8,
    target_len: usize,
    max_bytes: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            io::dump_bytes(
                store,
                fmt,
                has_target,
                is_named_target,
                target_ptr,
                target_len,
                max_bytes,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during RDF byte export."),
            );
        }
        -4
    })
}

/// Streams an MVCC snapshot of the full dataset (`has_target == 0`) or a
/// single target graph (`has_target != 0`) directly to a sibling temporary
/// file on disk (`sync_all` + handle close + pre-rename cancellation check +
/// atomic `std::fs::rename` onto `path_ptr[..path_len]`).
///
/// Unbounded by `maxResultBytes`. Any error or cancellation unlinks the
/// sibling `.oxitmp-*` file automatically via an RAII guard, leaving any
/// pre-existing file at `path_ptr[..path_len]` intact.
///
/// # Return Status Codes (`i32`)
/// * `0`: Snapshot flushed, synced, and atomically renamed onto destination.
/// * `-1` / `-4` / `-6` / `-20..-29`: Invalid argument, panic, cancelled
///   (temp file unlinked), or storage/filesystem error (temp file unlinked).
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Non-empty input slices must be immutable and readable for the call.
/// * If `cancel_token` is non-null, it must remain live until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_dump_file(
    handle: *const OxiStoreHandle,
    fmt: u8,
    path_ptr: *const u8,
    path_len: usize,
    has_target: u8,
    is_named_target: u8,
    target_ptr: *const u8,
    target_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || out_buf.is_null() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI handle or output buffer."),
            );
        }
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { (*handle).store() };
        unsafe {
            io::dump_file(
                store,
                fmt,
                path_ptr,
                path_len,
                has_target,
                is_named_target,
                target_ptr,
                target_len,
                cancel_token,
                out_buf,
            )
        }
    }))
    .unwrap_or_else(|_| {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Internal panic during RDF file export."),
            );
        }
        -4
    })
}
