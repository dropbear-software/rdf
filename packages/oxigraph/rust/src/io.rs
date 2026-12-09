//! Dataset (`N-Quads`, `TriG`) and single-graph (`N-Triples`, `Turtle`) RDF 1.2
//! loading (`load*`), SST-staged atomic RocksDB bulk loading (`bulkLoad*`),
//! and stateless snapshot export (`dump*`) with atomic temp-file replacement.
//!
//! # Architectural Guide for Dart Maintainers
//!
//! ## 1. Two Distinct RDF Loading Tiers (`load_*` vs. `bulk_load_file`)
//! * **MVCC transactional loading ([`load_bytes`], [`load_file`]):** Works on
//!   both `memory()` and persistent `open()` stores alongside concurrent read
//!   queries (`PermitMode.serializedWrite`). However, `Store::start_transaction`
//!   stages uncommitted index mutations in a RocksDB `WriteBatchWithIndex`
//!   (~`1 KiB` of C++ RAM per quad), so [`run_transactional_reader_load`]
//!   enforces `max_quads` (`maxTransactionalQuads`, `500,000` default -> `-11`)
//!   to prevent unbounded native heap growth.
//! * **SST-staged atomic RocksDB bulk loading ([`bulk_load_file`]):** Bypasses
//!   RocksDB's WAL and memtable by sorting batches across `num_threads`
//!   background threads into temporary `bulk-<u128>.sst` files on disk and
//!   atomically linking all staged `.sst` files on `loader.commit()`.
//!   * **Why `load_ok_quads` instead of `parallel_load_from_file`?** Upstream
//!     `oxrdfio`'s `split_file_for_parallel_parsing` slices files at arbitrary
//!     newline offsets and assigns an independent blank-node table to each
//!     chunk thread — silently splitting co-referenced blank nodes (`_:b0`)
//!     that span chunk boundaries into distinct blank nodes! Streaming one
//!     64 KiB buffered [`CancellableReader`] + [`RdfParser`] into
//!     `BulkLoader::load_ok_quads` preserves file-wide blank-node identity and
//!     cooperative cancellation while still parallelizing term encoding,
//!     sorting, and SSTable generation across `num_threads`.
//!   * **Why call [`crate::storage::cleanup_orphan_bulk_ssts`] after
//!     `drop(loader)` on error?**
//!     In `oxigraph` `0.5.13` (`rocksdb_wrapper.rs`), `Db::new_sst_file()`
//!     creates `bulk-<u128>.sst` on disk immediately, `SstFileWriter::drop`
//!     destroys the C writer *without* unlinking the file, and `sst_files.push`
//!     records the path for cleanup only *after* `sst.finish()` succeeds. If a
//!     mid-write `ENOSPC` / I/O error aborts before `sst.finish()`, `drop(loader)`
//!     unlinks previously finished SSTables while leaving that half-written
//!     `bulk-*.sst` behind; running `cleanup_orphan_bulk_ssts(dir)` immediately
//!     under `PermitMode.exclusiveBarrier` reclaims it right away.
//!
//! ## 2. Cooperative Mid-Read Cancellation ([`CancellableReader`])
//! Upstream `oxrdfio` parsers read byte chunks synchronously from a `std::io::Read`
//! stream without polling `CancellationToken`. Wrapping the input reader in
//! [`CancellableReader`] checks `CancellationToken::is_cancelled` before every
//! `read` call.
//! * It uses `std::cell::Cell<bool>` (zero-cost single-threaded interior
//!   mutability) so the outer error handler can inspect `reader_cancelled.get()`
//!   even while `RdfParser` owns the reader.
//! * On cancellation it returns `io::Error::other("cancelled")` (**never**
//!   `io::ErrorKind::Interrupted`, which Rust `BufReader` loops automatically
//!   ignore and retry!), and all error branches check
//!   `reader_cancelled.get() || cancel_token.is_cancelled()` *before*
//!   classifying storage/I/O errors so cancellation always returns `-6`.
//!
//! ## 3. Cross-Platform Atomic Temp-File Replacement ([`dump_file`])
//! Writing directly to `path` would truncate or corrupt an existing export if a
//! timeout, `close()`, or `ENOSPC` occurred mid-dump. [`dump_file`] instead:
//! 1. Rejects trailing `'/'` / `'\\'` separators and existing directories (`-29`).
//! 2. Creates a sibling `.<64B-prefix>.oxitmp-<pid>-<seq>-<hash>` file in the
//!    same parent directory (`OpenOptions::create_new(true)`) guarded by RAII
//!    [`TempFileUnlinkGuard`] (so any early return or panic automatically
//!    unlinks the temp file).
//! 3. Flushes `BufWriter`, calls `File::sync_all()` (`fsync` /
//!    `FlushFileBuffers`), and **explicitly `drop(file)`s the handle before
//!    `rename`** (Windows rejects `MoveFileEx` renames while an unshared handle
//!    remains open).
//! 4. Re-checks `cancel_token` one final time *before* `std::fs::rename` (with
//!    [`TempFileUnlinkGuard`] still armed) and disarms the guard only after
//!    `rename` succeeds.

use crate::ffi_buffer::{
    BoundedVecWriter, OxiBuffer, OxiCancelToken, OxiStoreHandle, read_bytes_arg, read_utf8_arg,
    write_out_buffer,
};
#[cfg(feature = "rocksdb")]
use crate::storage::cleanup_orphan_bulk_ssts;
use crate::storage::{classify_io_error, classify_storage_error};
use oxigraph::io::{RdfFormat, RdfParseError, RdfParser, RdfSerializer, RdfSyntaxError};
use oxigraph::model::{GraphNameRef, NamedNodeRef};
use oxigraph::sparql::CancellationToken;
#[cfg(feature = "rocksdb")]
use oxigraph::store::StorageError;
use oxigraph::store::Store;
use std::cell::Cell;
use std::fs::{File, OpenOptions};
use std::hash::{BuildHasher, RandomState};
use std::io::{self, BufReader, BufWriter, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

/// Monotonic process-wide counter ensuring sibling `.oxitmp-*` filenames never
/// collide across concurrent worker-isolate `dumpFile` calls.
static TMP_FILE_SEQ: AtomicU64 = AtomicU64::new(1);

/// [`Read`] adapter that polls an optional [`CancellationToken`] prior to each
/// chunk read, recording cancellation in a shared [`Cell<bool>`].
struct CancellableReader<'a, R: Read> {
    inner: R,
    cancel_token: Option<&'a CancellationToken>,
    cancelled: &'a Cell<bool>,
}

impl<'a, R: Read> CancellableReader<'a, R> {
    const fn new(
        inner: R,
        cancel_token: Option<&'a CancellationToken>,
        cancelled: &'a Cell<bool>,
    ) -> Self {
        Self {
            inner,
            cancel_token,
            cancelled,
        }
    }
}

impl<R: Read> Read for CancellableReader<'_, R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if self
            .cancel_token
            .is_some_and(CancellationToken::is_cancelled)
        {
            self.cancelled.set(true);
            // Return `ErrorKind::Other` (not `ErrorKind::Interrupted`, which
            // standard buffered readers silently retry).
            return Err(io::Error::other("cancelled"));
        }
        self.inner.read(buf)
    }
}

/// RAII guard that best-effort unlinks a temporary `.oxitmp-*` file on scope
/// exit unless explicitly [`disarm`](Self::disarm)ed after a successful
/// `std::fs::rename`.
struct TempFileUnlinkGuard {
    path: Option<PathBuf>,
}

impl TempFileUnlinkGuard {
    /// Arms an unlink guard for `path`.
    const fn armed(path: PathBuf) -> Self {
        Self { path: Some(path) }
    }

    /// Disarms this guard after `path` has been atomically renamed onto its
    /// final destination.
    fn disarm(&mut self) {
        self.path = None;
    }
}

impl Drop for TempFileUnlinkGuard {
    fn drop(&mut self) {
        if let Some(p) = self.path.take() {
            let _ = std::fs::remove_file(p);
        }
    }
}

/// Maps FFI format tags (`0..=3` from `lib/src/rdf_io_format.dart`) into
/// `(RdfFormat, is_dataset_format)`.
fn decode_rdf_format(fmt: u8) -> Option<(RdfFormat, bool)> {
    match fmt {
        0 => Some((RdfFormat::NQuads, true)),
        1 => Some((RdfFormat::TriG, true)),
        2 => Some((RdfFormat::NTriples, false)),
        3 => Some((RdfFormat::Turtle, false)),
        _ => None,
    }
}

/// Formats an [`RdfSyntaxError`] using strictly numeric 1-based `line` and
/// `column` and 0-based byte `offset` coordinates from `err.location()`,
/// omitting all raw RDF tokens and literals.
fn format_redacted_rdf_syntax_error(err: &RdfSyntaxError) -> String {
    if let Some(range) = err.location() {
        // `oxrdfio::TextPosition` uses 0-based `line` and `column` indices;
        // add 1 (`saturating_add`) for standard 1-based human diagnostics.
        let line = range.start.line.saturating_add(1);
        let column = range.start.column.saturating_add(1);
        let offset = range.start.offset;
        format!("RDF syntax error at line {line}, column {column} (byte offset {offset}).")
    } else {
        "RDF syntax error.".to_owned()
    }
}

/// Validates format tag, optional base IRI, and target-graph routing parameters
/// across `load_bytes`, `load_file`, and `bulk_load_file`, returning a
/// configured [`RdfParser`] or `Err(-1)`.
///
/// For single-graph formats (`N-Triples`, `Turtle`), calls
/// [`RdfParser::without_named_graphs`] and routes triples into the requested
/// default or named target graph.
///
/// # Safety
/// `out_buf` must be writable and `(base_ptr, base_len)` /
/// `(target_ptr, target_len)` valid for borrowing.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `load_*`.
#[allow(clippy::too_many_arguments)]
unsafe fn configure_load_parser(
    fmt: u8,
    base_ptr: *const u8,
    base_len: usize,
    is_named_target: u8,
    target_ptr: *const u8,
    target_len: usize,
    rename_blank_nodes: bool,
    out_buf: *mut OxiBuffer,
) -> Result<RdfParser, i32> {
    let Some((rdf_format, is_dataset)) = decode_rdf_format(fmt) else {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("Invalid RDF format tag."));
        }
        return Err(-1);
    };
    let Ok(base_str) = (unsafe { read_utf8_arg(base_ptr, base_len) }) else {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("Invalid base IRI input."));
        }
        return Err(-1);
    };

    let mut parser = RdfParser::from_format(rdf_format);
    if rename_blank_nodes {
        parser = parser.rename_blank_nodes();
    }
    if !base_str.is_empty() {
        parser = match parser.with_base_iri(base_str) {
            Ok(p) => p,
            Err(_) => {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Invalid base IRI argument."),
                    );
                }
                return Err(-1);
            }
        };
    }

    if !is_dataset {
        parser = parser.without_named_graphs();
        if is_named_target != 0 {
            let Ok(target_str) = (unsafe { read_utf8_arg(target_ptr, target_len) }) else {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Invalid target graph IRI."),
                    );
                }
                return Err(-1);
            };
            if target_str.is_empty() {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Target named graph IRI must not be empty."),
                    );
                }
                return Err(-1);
            }
            let Ok(node) = NamedNodeRef::new(target_str) else {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Invalid target named graph IRI."),
                    );
                }
                return Err(-1);
            };
            parser = parser.with_default_graph(node);
        }
    } else if is_named_target != 0 || target_len > 0 {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message(
                    "Dataset RDF formats must not specify a single target graph.",
                ),
            );
        }
        return Err(-1);
    }

    Ok(parser)
}

/// Shared MVCC transactional streaming loader used by both [`load_bytes`] and
/// [`load_file`].
///
/// Wraps `reader` in [`CancellableReader`], opens `store.start_transaction()`,
/// polls cancellation every `1,024` quads and prior to `tx.commit()` (`-6`),
/// aborts and rolls back if parsed quads exceed `max_quads` (`-11`), and maps
/// syntax errors to `-9` and I/O or storage failures to `-20..-29`.
///
/// # Safety
/// `out_buf` must be a valid writable pointer.
unsafe fn run_transactional_reader_load<R: Read>(
    store: &Store,
    parser: RdfParser,
    reader: R,
    max_quads: usize,
    cancel_ref: Option<&CancellationToken>,
    out_buf: *mut OxiBuffer,
) -> i32 {
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("RDF load cancelled."));
        }
        return -6;
    }

    let reader_cancelled = Cell::new(false);
    let cancellable = CancellableReader::new(reader, cancel_ref, &reader_cancelled);

    let mut tx = match store.start_transaction() {
        Ok(tx) => tx,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };

    let mut count: usize = 0;
    for item in parser.for_reader(cancellable) {
        if (count & 1023) == 0
            && (reader_cancelled.get() || cancel_ref.is_some_and(CancellationToken::is_cancelled))
        {
            drop(tx);
            unsafe {
                write_out_buffer(out_buf, OxiBuffer::from_message("RDF load cancelled."));
            }
            return -6;
        }
        match item {
            Ok(quad) => {
                count += 1;
                if count > max_quads {
                    drop(tx);
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message(
                                "Transactional RDF load exceeded maxTransactionalQuads.",
                            ),
                        );
                    }
                    return -11;
                }
                tx.insert(quad.as_ref());
            }
            Err(parse_err) => {
                drop(tx);
                // Always check cancellation BEFORE syntax/I/O classification so
                // `CancellableReader`'s synthetic `"cancelled"` error returns -6.
                if reader_cancelled.get() || cancel_ref.is_some_and(CancellationToken::is_cancelled)
                {
                    unsafe {
                        write_out_buffer(out_buf, OxiBuffer::from_message("RDF load cancelled."));
                    }
                    return -6;
                }
                match parse_err {
                    RdfParseError::Syntax(syn) => {
                        let msg = format_redacted_rdf_syntax_error(&syn);
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(&msg)) };
                        return -9;
                    }
                    RdfParseError::Io(io_err) => {
                        let (code, msg) = classify_io_error(&io_err);
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                        return code;
                    }
                }
            }
        }
    }

    if reader_cancelled.get() || cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        drop(tx);
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("RDF load cancelled before commit."),
            );
        }
        return -6;
    }

    match tx.commit() {
        Ok(()) => 0,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Implementation of [`crate::oxi_store_load_bytes`] (`load` / `loadGraph`).
///
/// # Safety
/// `out_buf` must be writable, non-empty slices valid for borrowing, and
/// `cancel_token` (if non-null) live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn load_bytes(
    store: &Store,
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
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let Ok(bytes) = (unsafe { read_bytes_arg(data_ptr, data_len) }) else {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("Null FFI RDF byte slice."));
        }
        return -1;
    };
    let parser = match unsafe {
        configure_load_parser(
            fmt,
            base_ptr,
            base_len,
            is_named_target,
            target_ptr,
            target_len,
            true,
            out_buf,
        )
    } {
        Ok(p) => p,
        Err(code) => return code,
    };

    unsafe { run_transactional_reader_load(store, parser, bytes, max_quads, cancel_ref, out_buf) }
}

/// Implementation of [`crate::oxi_store_load_file`] (`loadFile` /
/// `loadGraphFile`), streaming through a 64 KiB [`BufReader`].
///
/// # Safety
/// `out_buf` must be writable, non-empty slices valid for borrowing, and
/// `cancel_token` (if non-null) live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn load_file(
    store: &Store,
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
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let Ok(path_str) = (unsafe { read_utf8_arg(path_ptr, path_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid RDF file path argument."),
            );
        }
        return -1;
    };
    if path_str.trim().is_empty() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid RDF file path argument."),
            );
        }
        return -1;
    }
    let parser = match unsafe {
        configure_load_parser(
            fmt,
            base_ptr,
            base_len,
            is_named_target,
            target_ptr,
            target_len,
            true,
            out_buf,
        )
    } {
        Ok(p) => p,
        Err(code) => return code,
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("RDF file load cancelled."));
        }
        return -6;
    }

    let file = match File::open(Path::new(path_str)) {
        Ok(f) => f,
        Err(io_err) => {
            let (code, msg) = classify_io_error(&io_err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };
    let buf_reader = BufReader::with_capacity(65536, file);
    unsafe {
        run_transactional_reader_load(store, parser, buf_reader, max_quads, cancel_ref, out_buf)
    }
}

/// Internal error union fed into `BulkLoader::load_ok_quads` so cooperative
/// cancellation, RDF syntax/read failures, and RocksDB SSTable write errors
/// unwind cleanly without losing their original variant type.
#[cfg(feature = "rocksdb")]
enum BulkLoadFailure {
    /// Signaled via [`OxiCancelToken`] mid-parse.
    Cancelled,
    /// Syntax or input-file [`RdfParseError`].
    Parse(RdfParseError),
    /// RocksDB SSTable staging [`StorageError`].
    Storage(StorageError),
}

#[cfg(feature = "rocksdb")]
impl From<StorageError> for BulkLoadFailure {
    fn from(err: StorageError) -> Self {
        Self::Storage(err)
    }
}

/// Implementation of [`crate::oxi_store_bulk_load_file`] (`bulkLoadFile` /
/// `bulkLoadGraphFile`) when compiled with the `rocksdb` feature enabled.
///
/// Streams a single 64 KiB buffered [`CancellableReader`] + [`RdfParser`] into
/// `Store::bulk_loader()` (`atomic: true` retained) with bounded
/// `max_mem_mb` and `num_threads`. On **any** non-zero exit, explicitly drops
/// `loader` (joining background threads and unlinking recorded `.sst` files)
/// *and* sweeps [`cleanup_orphan_bulk_ssts`] on `handle.registered_path()` to
/// remove any unfinished `bulk-<digits>.sst` file left by `SstFileWriter::drop`.
///
/// # Safety
/// `out_buf` must be writable, non-empty slices valid for borrowing, and
/// `cancel_token` (if non-null) live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[cfg(feature = "rocksdb")]
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn bulk_load_file(
    handle: &OxiStoreHandle,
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
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    if num_threads == 0 || max_mem_mb < 16 || max_mem_mb < num_threads {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid bulkLoadFile memory or thread parameters."),
            );
        }
        return -1;
    }
    let Ok(path_str) = (unsafe { read_utf8_arg(path_ptr, path_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid RDF file path argument."),
            );
        }
        return -1;
    };
    if path_str.trim().is_empty() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid RDF file path argument."),
            );
        }
        return -1;
    }
    let parser = match unsafe {
        configure_load_parser(
            fmt,
            base_ptr,
            base_len,
            is_named_target,
            target_ptr,
            target_len,
            rename_blank_nodes != 0,
            out_buf,
        )
    } {
        Ok(p) => p,
        Err(code) => return code,
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("RDF bulk load cancelled."));
        }
        return -6;
    }

    let file = match File::open(Path::new(path_str)) {
        Ok(f) => f,
        Err(io_err) => {
            let (code, msg) = classify_io_error(&io_err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };
    let buf_reader = BufReader::with_capacity(65536, file);
    let reader_cancelled = Cell::new(false);
    let cancellable = CancellableReader::new(buf_reader, cancel_ref, &reader_cancelled);

    let mut loader = handle
        .store()
        .bulk_loader()
        .with_max_memory_size_in_megabytes(max_mem_mb)
        .with_num_threads(num_threads);

    let mut count: usize = 0;
    let quad_iter = parser.for_reader(cancellable).map(|res| {
        if (count & 1023) == 0 && cancel_ref.is_some_and(CancellationToken::is_cancelled) {
            return Err(BulkLoadFailure::Cancelled);
        }
        count += 1;
        res.map_err(BulkLoadFailure::Parse)
    });

    if let Err(failure) = loader.load_ok_quads::<BulkLoadFailure, BulkLoadFailure>(quad_iter) {
        // 1. `drop(loader)` joins background SST encoder threads and unlinks
        //    all finished SSTables recorded in `loader`'s staging list.
        // 2. `cleanup_orphan_bulk_ssts` unlinks any unfinished `bulk-<digits>.sst`
        //    file that failed mid-write before being recorded in `sst_files`.
        drop(loader);
        if let Some(dir) = handle.registered_path() {
            cleanup_orphan_bulk_ssts(dir);
        }
        if matches!(failure, BulkLoadFailure::Cancelled)
            || reader_cancelled.get()
            || cancel_ref.is_some_and(CancellationToken::is_cancelled)
        {
            unsafe {
                write_out_buffer(out_buf, OxiBuffer::from_message("RDF bulk load cancelled."));
            }
            return -6;
        }
        return match failure {
            BulkLoadFailure::Cancelled => -6,
            BulkLoadFailure::Parse(RdfParseError::Syntax(syn)) => {
                let msg = format_redacted_rdf_syntax_error(&syn);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(&msg)) };
                -9
            }
            BulkLoadFailure::Parse(RdfParseError::Io(io_err)) => {
                let (code, msg) = classify_io_error(&io_err);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                code
            }
            BulkLoadFailure::Storage(st_err) => {
                let (code, msg) = classify_storage_error(&st_err);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                code
            }
        };
    }

    if reader_cancelled.get() || cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        drop(loader);
        if let Some(dir) = handle.registered_path() {
            cleanup_orphan_bulk_ssts(dir);
        }
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("RDF bulk load cancelled before commit."),
            );
        }
        return -6;
    }

    match loader.commit() {
        Ok(()) => 0,
        Err(st_err) => {
            if let Some(dir) = handle.registered_path() {
                cleanup_orphan_bulk_ssts(dir);
            }
            let (code, msg) = classify_storage_error(&st_err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Pure-Rust `-8` stub for [`crate::oxi_store_bulk_load_file`] when compiled
/// with `--no-default-features` (`rocksdb: false`).
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[cfg(not(feature = "rocksdb"))]
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn bulk_load_file(
    _handle: &OxiStoreHandle,
    _fmt: u8,
    _path_ptr: *const u8,
    _path_len: usize,
    _base_ptr: *const u8,
    _base_len: usize,
    _is_named_target: u8,
    _target_ptr: *const u8,
    _target_len: usize,
    _rename_blank_nodes: u8,
    _max_mem_mb: usize,
    _num_threads: usize,
    _cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe {
        write_out_buffer(
            out_buf,
            OxiBuffer::from_message("Compiled without RocksDB support."),
        );
    }
    -8
}

/// Validates export format tag and optional single-graph target IRI for
/// [`dump_bytes`] and [`dump_file`].
///
/// Ensures dataset formats (`N-Quads`, `TriG`) have `has_target == 0` (`None`)
/// and single-graph formats (`N-Triples`, `Turtle`) have `has_target != 0`
/// (`Some(GraphNameRef)`).
///
/// # Safety
/// `out_buf` must be writable and `(target_ptr, target_len)` valid for
/// borrowing.
unsafe fn parse_dump_arguments<'a>(
    fmt: u8,
    has_target: u8,
    is_named_target: u8,
    target_ptr: *const u8,
    target_len: usize,
    out_buf: *mut OxiBuffer,
) -> Result<(RdfFormat, Option<GraphNameRef<'a>>), i32> {
    let Some((rdf_format, is_dataset)) = decode_rdf_format(fmt) else {
        unsafe {
            write_out_buffer(out_buf, OxiBuffer::from_message("Invalid RDF format tag."));
        }
        return Err(-1);
    };

    if is_dataset {
        if has_target != 0 {
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("Dataset export format cannot target a single graph."),
                );
            }
            return Err(-1);
        }
        return Ok((rdf_format, None));
    }

    if has_target == 0 {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Single-graph export format requires a target graph."),
            );
        }
        return Err(-1);
    }
    if is_named_target == 0 {
        return Ok((rdf_format, Some(GraphNameRef::DefaultGraph)));
    }
    let Ok(target_str) = (unsafe { read_utf8_arg(target_ptr, target_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid target graph IRI."),
            );
        }
        return Err(-1);
    };
    if target_str.is_empty() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Target named graph IRI must not be empty."),
            );
        }
        return Err(-1);
    }
    let Ok(node) = NamedNodeRef::new(target_str) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid target named graph IRI."),
            );
        }
        return Err(-1);
    };
    Ok((rdf_format, Some(GraphNameRef::NamedNode(node))))
}

/// Implementation of [`crate::oxi_store_dump_bytes`] (`dumpBytes` /
/// `dumpGraphBytes`).
///
/// Serializes dataset quads via `serialize_quad` or single-graph triples via
/// `serialize_triple` from an MVCC snapshot into [`BoundedVecWriter`] capped at
/// `max_bytes` (`-7`), polling `cancel_token` every `1,024` items (`-6`).
///
/// # Safety
/// `out_buf` must be writable, `(target_ptr, target_len)` valid for borrowing,
/// and `cancel_token` (if non-null) live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn dump_bytes(
    store: &Store,
    fmt: u8,
    has_target: u8,
    is_named_target: u8,
    target_ptr: *const u8,
    target_len: usize,
    max_bytes: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let (rdf_format, target_opt) = match unsafe {
        parse_dump_arguments(
            fmt,
            has_target,
            is_named_target,
            target_ptr,
            target_len,
            out_buf,
        )
    } {
        Ok(v) => v,
        Err(code) => return code,
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("RDF byte export cancelled."),
            );
        }
        return -6;
    }

    let mut bounded = BoundedVecWriter::new(max_bytes);
    let mut serializer = RdfSerializer::from_format(rdf_format).for_writer(&mut bounded);
    let mut count: usize = 0;

    match target_opt {
        None => {
            for item in store {
                if (count & 1023) == 0 && cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                    drop(serializer);
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("RDF byte export cancelled."),
                        );
                    }
                    return -6;
                }
                count += 1;
                let quad = match item {
                    Ok(q) => q,
                    Err(err) => {
                        drop(serializer);
                        if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                            unsafe {
                                write_out_buffer(
                                    out_buf,
                                    OxiBuffer::from_message("RDF byte export cancelled."),
                                );
                            }
                            return -6;
                        }
                        let (code, msg) = classify_storage_error(&err);
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                        return code;
                    }
                };
                if serializer.serialize_quad(&quad).is_err() {
                    drop(serializer);
                    if bounded.exceeded {
                        unsafe {
                            write_out_buffer(
                                out_buf,
                                OxiBuffer::from_message(
                                    "Serialized RDF export exceeded maxResultBytes.",
                                ),
                            );
                        }
                        return -7;
                    }
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("RDF byte export serialization failed."),
                        );
                    }
                    return -3;
                }
            }
        }
        Some(graph_ref) => {
            for item in store.quads_for_pattern(None, None, None, Some(graph_ref)) {
                if (count & 1023) == 0 && cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                    drop(serializer);
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("RDF byte export cancelled."),
                        );
                    }
                    return -6;
                }
                count += 1;
                let quad = match item {
                    Ok(q) => q,
                    Err(err) => {
                        drop(serializer);
                        if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                            unsafe {
                                write_out_buffer(
                                    out_buf,
                                    OxiBuffer::from_message("RDF byte export cancelled."),
                                );
                            }
                            return -6;
                        }
                        let (code, msg) = classify_storage_error(&err);
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                        return code;
                    }
                };
                if serializer.serialize_triple(quad.as_ref()).is_err() {
                    drop(serializer);
                    if bounded.exceeded {
                        unsafe {
                            write_out_buffer(
                                out_buf,
                                OxiBuffer::from_message(
                                    "Serialized RDF export exceeded maxResultBytes.",
                                ),
                            );
                        }
                        return -7;
                    }
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("RDF byte export serialization failed."),
                        );
                    }
                    return -3;
                }
            }
        }
    }

    if serializer.finish().is_err() {
        if bounded.exceeded {
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("Serialized RDF export exceeded maxResultBytes."),
                );
            }
            return -7;
        }
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("RDF byte export serialization failed."),
            );
        }
        return -3;
    }

    unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bounded.buf)) };
    0
}

/// Truncates UTF-8 string `s` to at most `max_bytes` bytes on a valid Unicode
/// character boundary so `.oxitmp-*` filenames never exceed 255-byte
/// filesystem `NAME_MAX` limits even when destination filenames are long.
fn truncate_utf8_prefix(s: &str, max_bytes: usize) -> &str {
    if s.len() <= max_bytes {
        return s;
    }
    let mut end = max_bytes;
    while end > 0 && !s.is_char_boundary(end) {
        end -= 1;
    }
    &s[..end]
}

/// Creates a brand-new sibling temporary file
/// `.<prefix>.oxitmp-<pid>-<seq>-<hash>` inside `parent` using `O_EXCL` /
/// `CREATE_NEW` (`OpenOptions::create_new(true)`), preventing symlink-clobber
/// attacks and concurrent temp-file collisions.
fn create_sibling_temp_file(parent: &Path, prefix: &str) -> io::Result<(File, PathBuf)> {
    let pid = std::process::id();
    for _ in 0..16 {
        let seq = TMP_FILE_SEQ.fetch_add(1, Ordering::Relaxed);
        let hash = RandomState::new().hash_one(seq);
        let tmp_name = format!(".{prefix}.oxitmp-{pid}-{seq}-{hash:016x}");
        let tmp_path = parent.join(tmp_name);
        match OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&tmp_path)
        {
            Ok(f) => return Ok((f, tmp_path)),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(e),
        }
    }
    Err(io::Error::new(
        io::ErrorKind::AlreadyExists,
        "Unable to allocate unique sibling temporary file.",
    ))
}

/// Implementation of [`crate::oxi_store_dump_file`] (`dumpFile` /
/// `dumpGraphFile`).
///
/// Streams an unbounded MVCC snapshot through a 64 KiB [`BufWriter<File>`] into
/// a sibling `.oxitmp-*` file, flushes and `sync_all()`s to disk, closes the
/// file descriptor, re-checks `cancel_token` prior to `std::fs::rename`, and
/// atomically replaces `path`.
///
/// # Safety
/// `out_buf` must be writable, non-empty slices valid for borrowing, and
/// `cancel_token` (if non-null) live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn dump_file(
    store: &Store,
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
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let Ok(path_str) = (unsafe { read_utf8_arg(path_ptr, path_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid export file path argument."),
            );
        }
        return -1;
    };
    if path_str.trim().is_empty() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid export file path argument."),
            );
        }
        return -1;
    }
    let (rdf_format, target_opt) = match unsafe {
        parse_dump_arguments(
            fmt,
            has_target,
            is_named_target,
            target_ptr,
            target_len,
            out_buf,
        )
    } {
        Ok(v) => v,
        Err(code) => return code,
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("RDF file export cancelled."),
            );
        }
        return -6;
    }

    // Reject directory paths and trailing path separators upfront with `-29`
    // (`ioError`) before creating any sibling temporary file.
    let path = Path::new(path_str);
    if path_str.ends_with('/')
        || path_str.ends_with('\\')
        || path.file_name().is_none()
        || path.is_dir()
    {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Storage I/O operation failed."),
            );
        }
        return -29;
    }

    // Normalize bare relative filenames (e.g. `"export.nq"`, where
    // `path.parent()` is `Some("")`) to current directory `"."`.
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    let raw_name = path
        .file_name()
        .map(|n| n.to_string_lossy())
        .unwrap_or_default();
    let prefix = truncate_utf8_prefix(&raw_name, 64);

    let (temp_file, tmp_path) = match create_sibling_temp_file(parent, prefix) {
        Ok(pair) => pair,
        Err(io_err) => {
            let (code, msg) = classify_io_error(&io_err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };
    let mut unlink_guard = TempFileUnlinkGuard::armed(tmp_path.clone());

    let buf_writer = BufWriter::with_capacity(65536, temp_file);
    let mut serializer = RdfSerializer::from_format(rdf_format).for_writer(buf_writer);
    let mut count: usize = 0;

    match target_opt {
        None => {
            for item in store {
                if (count & 1023) == 0 && cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                    drop(serializer);
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("RDF file export cancelled."),
                        );
                    }
                    return -6;
                }
                count += 1;
                let quad = match item {
                    Ok(q) => q,
                    Err(err) => {
                        drop(serializer);
                        if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                            unsafe {
                                write_out_buffer(
                                    out_buf,
                                    OxiBuffer::from_message("RDF file export cancelled."),
                                );
                            }
                            return -6;
                        }
                        let (code, msg) = classify_storage_error(&err);
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                        return code;
                    }
                };
                if let Err(io_err) = serializer.serialize_quad(&quad) {
                    drop(serializer);
                    let (code, msg) = classify_io_error(&io_err);
                    unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                    return code;
                }
            }
        }
        Some(graph_ref) => {
            for item in store.quads_for_pattern(None, None, None, Some(graph_ref)) {
                if (count & 1023) == 0 && cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                    drop(serializer);
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("RDF file export cancelled."),
                        );
                    }
                    return -6;
                }
                count += 1;
                let quad = match item {
                    Ok(q) => q,
                    Err(err) => {
                        drop(serializer);
                        if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                            unsafe {
                                write_out_buffer(
                                    out_buf,
                                    OxiBuffer::from_message("RDF file export cancelled."),
                                );
                            }
                            return -6;
                        }
                        let (code, msg) = classify_storage_error(&err);
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                        return code;
                    }
                };
                if let Err(io_err) = serializer.serialize_triple(quad.as_ref()) {
                    drop(serializer);
                    let (code, msg) = classify_io_error(&io_err);
                    unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                    return code;
                }
            }
        }
    }

    // `serializer.finish()` emits any buffered Turtle/TriG subject-block
    // suffixes and returns the inner `BufWriter<File>`.
    let mut bw = match serializer.finish() {
        Ok(bw) => bw,
        Err(io_err) => {
            let (code, msg) = classify_io_error(&io_err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };
    if let Err(io_err) = bw.flush() {
        let (code, msg) = classify_io_error(&io_err);
        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
        return code;
    }
    let file = match bw.into_inner() {
        Ok(f) => f,
        Err(into_err) => {
            let (code, msg) = classify_io_error(into_err.error());
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };
    if let Err(io_err) = file.sync_all() {
        drop(file);
        let (code, msg) = classify_io_error(&io_err);
        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
        return code;
    }
    // Close the OS file descriptor BEFORE `std::fs::rename` so overwriting an
    // existing destination file succeeds on Windows as well as POSIX.
    drop(file);

    // Final pre-rename cancellation gate while `unlink_guard` is still armed:
    // prevents overwriting an existing file at `path` if a deadline expired
    // during `serializer.finish()` or `sync_all()`.
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("RDF file export cancelled before rename."),
            );
        }
        return -6;
    }

    if let Err(io_err) = std::fs::rename(&tmp_path, path) {
        let (code, msg) = classify_io_error(&io_err);
        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
        return code;
    }
    unlink_guard.disarm();
    0
}
