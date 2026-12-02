//! C Application Binary Interface (**C ABI**) bridge between Dart (`dart:ffi`)
//! and the Rust [`oxigraph`] RDF 1.2 / SPARQL 1.2 quad store.
//!
//! # Guide for Dart Maintainers (No Prior Rust Experience Assumed)
//!
//! Dart cannot call Rust methods or read Rust structs directly because Rust has
//! no stable binary layout across compiler versions. Instead, `hook/build.dart`
//! compiles this crate into a native shared library (`.so` on Linux, `.dylib`
//! on macOS, `.dll` on Windows), and this file exposes plain C-style functions
//! mirroring `lib/src/ffi/bindings.dart`.
//!
//! Keep five core rules in mind when modifying this file:
//!
//! 1. **Symbol export (`#[unsafe(no_mangle)] pub extern "C" fn`):**
//!    * `extern "C"` tells Rust to use the platform C calling convention so
//!      Dart's `@Native` FFI trampolines pass arguments and return values in
//!      the expected CPU registers.
//!    * `#[unsafe(no_mangle)]` disables Rust symbol name mangling so the
//!      compiled library exports the exact function name (`oxi_store_query`,
//!      etc.) that `bindings.dart` looks up. (In Rust 2024 edition, `no_mangle`
//!      is written `#[unsafe(no_mangle)]` because exported C symbol names are
//!      global across a process.)
//!
//! 2. **Two separate heaps — never mix Dart `calloc` and Rust `Box` / `Vec`:**
//!    * **Dart -> Rust inputs (`*const u8` + `usize`):** Dart encodes input
//!      strings as UTF-8 into temporary C-heap memory (`calloc`), passes a
//!      pointer and byte length (not null-terminated C strings), and frees
//!      those input slices in a Dart `finally` block after the FFI call
//!      returns. Rust only borrows input bytes for the duration of the call and
//!      **must never free them**.
//!    * **Rust -> Dart handles and buffers (`OxiStoreHandle`, `OxiCancelToken`,
//!      `OxiBuffer`):** Rust allocates long-lived handles via [`Box::into_raw`]
//!      and variable-length output payloads via [`Vec<u8>`] transferred into
//!      [`OxiBuffer`]. Dart **must not** pass these pointers to `calloc.free`;
//!      Dart must call [`oxi_store_free`], [`oxi_cancel_token_free`], or
//!      [`oxi_bytes_free`] so Rust's own allocator deallocates them with the
//!      exact original size and alignment.
//!
//! 3. **Panic firewall (`catch_unwind`):**
//!    * A Rust `panic!` is similar to an uncaught stack-unwinding exception.
//!      Allowing a Rust panic to unwind across an `extern "C"` boundary into
//!      the Dart VM is **Undefined Behavior (UB)** in Rust and immediately
//!      aborts the Dart process.
//!    * Every `extern "C"` entry point therefore wraps its body in
//!      [`catch_unwind`] (`AssertUnwindSafe`), converting any unexpected panic
//!      into a safe `-4` status code (or a no-op / null pointer on lifecycle
//!      helpers).
//!
//! 4. **Cross-isolate thread safety (`Send` + `Sync`):**
//!    * Dart worker isolates (`Isolate.run`) execute on separate OS threads and
//!      share native handles by passing raw integer memory addresses
//!      (`Pointer.address`).
//!    * This is safe here because [`oxigraph::store::Store`] uses thread-safe
//!      Multi-Version Concurrency Control (**MVCC**, implementing Rust's `Send`
//!      and `Sync` traits so `&Store` supports concurrent readers and atomic
//!      transactions), and [`CancellationToken`] wraps an atomic boolean flag
//!      (`Arc<AtomicBool>`) that the main Dart isolate can flip via
//!      [`oxi_cancel_token_cancel`] while a worker isolate is mid-query.
//!
//! 5. **Zero source-text leakage in error messages:**
//!    * Error strings written to `out_buf` on negative status codes must never
//!      echo raw SPARQL tokens, literals, or IRIs (which may contain secrets or
//!      personally identifiable information). Syntax errors (`-2`) report numeric
//!      `line` and `column` coordinates only; other errors return fixed
//!      category strings.

use oxigraph::io::{RdfFormat, RdfSerializer};
use oxigraph::model::{GraphName, NamedNode, NamedOrBlankNode};
use oxigraph::sparql::results::{QueryResultsFormat, QueryResultsSerializer};
use oxigraph::sparql::{
    CancellationToken, QueryEvaluationError, QueryResults, SparqlEvaluator, SparqlSyntaxError,
};
use oxigraph::store::Store;
use std::io::{self, Write};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::{ptr, slice, str};

/// Opaque heap-allocated wrapper around an embedded [`Store`].
///
/// Dart sees only an uninstantiable `Opaque` pointer (`Pointer<OxiStoreHandle>`)
/// and never inspects the internal Rust fields of [`Store`]. Allocated on the
/// Rust heap by [`oxi_store_new`] and deallocated by [`oxi_store_free`].
pub struct OxiStoreHandle(Store);

/// Opaque heap-allocated wrapper around an atomic SPARQL [`CancellationToken`].
///
/// Allocated per `query` or `update` call by [`oxi_cancel_token_new`], signaled
/// from Dart's main isolate on timeout or `close()` via
/// [`oxi_cancel_token_cancel`], and freed via [`oxi_cancel_token_free`] strictly
/// after the worker isolate exits [`oxi_store_query`] or [`oxi_store_update`].
pub struct OxiCancelToken(CancellationToken);

/// C-compatible byte-buffer descriptor transferring ownership of a Rust
/// `Vec<u8>` allocation across the FFI boundary to Dart.
///
/// `#[repr(C)]` forces Rust to lay out `ptr`, `len`, and `cap` in exact
/// declaration order using platform C ABI alignment so it matches
/// `final class OxiBuffer extends Struct` in `lib/src/ffi/bindings.dart` byte
/// for byte.
///
/// Why all three fields are required:
/// * `ptr`: Start of the Rust heap allocation (or `nullptr` when `cap == 0`).
/// * `len`: Number of initialized payload bytes Dart should copy (`0..=cap`).
/// * `cap`: Total bytes originally reserved by Rust's `Vec<u8>`. Rust's memory
///   allocator requires the exact `cap` when [`oxi_bytes_free`] reconstructs
///   `Vec::from_raw_parts(ptr, len, cap)` to free the buffer.
#[repr(C)]
pub struct OxiBuffer {
    pub ptr: *mut u8,
    pub len: usize,
    pub cap: usize,
}

impl OxiBuffer {
    /// Returns a zeroed descriptor (`nullptr`, `0`, `0`) requiring no free call.
    const fn empty() -> Self {
        Self {
            ptr: ptr::null_mut(),
            len: 0,
            cap: 0,
        }
    }

    /// Transfers heap ownership of `bytes` out of Rust into an [`OxiBuffer`].
    ///
    /// Normally, Rust automatically frees local variables (`Drop`) when a
    /// function returns. Calling [`std::mem::forget`] suppresses `bytes`'s
    /// destructor so the heap memory stays alive for Dart to copy and later
    /// release via [`oxi_bytes_free`].
    fn from_vec(mut bytes: Vec<u8>) -> Self {
        if bytes.capacity() == 0 {
            return Self::empty();
        }
        let ptr = bytes.as_mut_ptr();
        let len = bytes.len();
        let cap = bytes.capacity();
        std::mem::forget(bytes);
        Self { ptr, len, cap }
    }

    /// Allocates a UTF-8 diagnostic message on the Rust heap as an [`OxiBuffer`].
    fn from_message(msg: &str) -> Self {
        Self::from_vec(msg.as_bytes().to_vec())
    }
}

/// In-memory [`Write`] sink that enforces a hard `max_bytes` ceiling on
/// serialized SPARQL query results (`.srj` JSON or `N-Triples`).
///
/// Why not serialize into a plain `Vec<u8>` and check `vec.len()` afterward?
/// 1. A cross-join query can generate gigabytes of output and crash the host
///    process with Out-Of-Memory (**OOM**) before serialization finishes.
/// 2. Standard `Vec<u8>` growth doubles capacity when full (e.g., jumping from
///    `12 MiB` to `24 MiB`), overshooting a `16 MiB` `maxResultBytes` quota.
/// 3. Oxigraph's serializer APIs wrap `io::Error` inside `QueryEvaluationError`
///    or `io::Error`, so recording `exceeded = true` directly on this struct
///    lets [`oxi_store_query`] reliably distinguish quota overflow (`-7`) from
///    other serialization errors (`-3`).
struct BoundedVecWriter {
    buf: Vec<u8>,
    max_bytes: usize,
    exceeded: bool,
}

impl BoundedVecWriter {
    const fn new(max_bytes: usize) -> Self {
        Self {
            buf: Vec::new(),
            max_bytes,
            exceeded: false,
        }
    }
}

impl Write for BoundedVecWriter {
    fn write(&mut self, chunk: &[u8]) -> io::Result<usize> {
        if chunk.is_empty() {
            return Ok(0);
        }
        // `checked_add` guards against `usize` integer overflow before comparing
        // against `self.max_bytes`.
        let new_len = match self.buf.len().checked_add(chunk.len()) {
            Some(n) if n <= self.max_bytes => n,
            _ => {
                self.exceeded = true;
                return Err(io::Error::other("max_result_bytes exceeded"));
            }
        };
        // Grow exponentially (x2) for amortized O(1) appends, but clamp the
        // reservation via `.min(self.max_bytes)` and `reserve_exact` so buffer
        // capacity never exceeds `self.max_bytes`.
        let available_cap = self.buf.capacity() - self.buf.len();
        if available_cap < chunk.len() {
            let doubled = self.buf.capacity().max(64).saturating_mul(2);
            let desired_total = doubled.max(new_len).min(self.max_bytes);
            self.buf.reserve_exact(desired_total - self.buf.len());
        }
        self.buf.extend_from_slice(chunk);
        Ok(chunk.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

/// Writes `value` into caller-allocated `*out_buf` when `out_buf` is non-null.
///
/// Uses [`ptr::write`] rather than `*out_buf = value` because `*out_buf` starts
/// as uninitialized/zeroed C memory (`calloc<OxiBuffer>()` in Dart); assigning
/// with `=` in Rust would attempt to run `Drop` on the old value first.
unsafe fn write_out_buffer(out_buf: *mut OxiBuffer, value: OxiBuffer) {
    if !out_buf.is_null() {
        unsafe {
            ptr::write(out_buf, value);
        }
    }
}

/// Borrows a `(ptr, len)` byte buffer passed from Dart as a validated UTF-8
/// `&str` slice without copying.
///
/// **Rust FFI subtlety:** Calling [`slice::from_raw_parts`] with a null pointer
/// is Undefined Behavior in Rust *even when `len == 0`*. Because Dart passes
/// `(nullptr, 0)` for empty strings (`_allocUtf8Slice`), we must check
/// `len == 0` and return `Ok("")` **before** touching `ptr`.
unsafe fn read_utf8_arg<'a>(ptr: *const u8, len: usize) -> Result<&'a str, ()> {
    if len == 0 {
        return Ok("");
    }
    if ptr.is_null() {
        return Err(());
    }
    let bytes = unsafe { slice::from_raw_parts(ptr, len) };
    str::from_utf8(bytes).map_err(|_| ())
}

/// Parses a `\n`-delimited list of IRI strings into Oxigraph default-graph
/// names (`Vec<GraphName>`).
///
/// Passing multiple IRIs as a single newline-joined UTF-8 buffer avoids
/// marshaling nested `Pointer<Pointer<Uint8>>` arrays across FFI. Because RFC
/// 3987 forbids `\n` (`0x0A`) in valid IRIs, `\n` is an unambiguous separator.
/// An empty string (`""`) yields an empty `Vec` (representing an empty graph
/// set when `has_dataset != 0`).
unsafe fn parse_default_graphs(ptr: *const u8, len: usize) -> Result<Vec<GraphName>, ()> {
    let raw = unsafe { read_utf8_arg(ptr, len)? };
    if raw.is_empty() {
        return Ok(Vec::new());
    }
    let mut graphs = Vec::new();
    for line in raw.split('\n') {
        let node = NamedNode::new(line).map_err(|_| ())?;
        graphs.push(GraphName::NamedNode(node));
    }
    Ok(graphs)
}

/// Parses a `\n`-delimited list of IRI strings into Oxigraph named-graph
/// identifiers (`Vec<NamedOrBlankNode>`).
unsafe fn parse_named_graphs(ptr: *const u8, len: usize) -> Result<Vec<NamedOrBlankNode>, ()> {
    let raw = unsafe { read_utf8_arg(ptr, len)? };
    if raw.is_empty() {
        return Ok(Vec::new());
    }
    let mut graphs = Vec::new();
    for line in raw.split('\n') {
        let node = NamedNode::new(line).map_err(|_| ())?;
        graphs.push(NamedOrBlankNode::NamedNode(node));
    }
    Ok(graphs)
}

/// Extracts only numeric `line` and `column` coordinates from
/// [`SparqlSyntaxError`] so raw query tokens, literals, and IRIs never cross
/// the FFI boundary into Dart exceptions or server logs.
///
/// Oxigraph's `spargebra` parser formats syntax errors with a leading
/// `"error at <line>:<col>: expected ..."` prefix. We verify both fields
/// contain strictly ASCII digits (`0-9`) and discard everything after the
/// second colon.
fn format_redacted_syntax_error(err: &SparqlSyntaxError) -> String {
    let raw = err.to_string();
    if let Some(rest) = raw.strip_prefix("error at ")
        && let Some((line_str, after_line)) = rest.split_once(':')
        && let Some((col_str, _)) = after_line.split_once(':')
        && !line_str.is_empty()
        && !col_str.is_empty()
        && line_str.bytes().all(|b| b.is_ascii_digit())
        && col_str.bytes().all(|b| b.is_ascii_digit())
    {
        return format!("SPARQL syntax error at line {line_str}, column {col_str}.");
    }
    "SPARQL syntax error.".to_owned()
}

/// Allocates a new pure-Rust MVCC in-memory Oxigraph [`Store`] and returns an
/// owned opaque pointer (or `nullptr` if initialization fails or panics).
///
/// Ownership of the returned pointer transfers to Dart, which must eventually
/// release it via [`oxi_store_free`] (either in `OxigraphStore.close()` or via
/// Dart's `NativeFinalizer`).
#[unsafe(no_mangle)]
pub extern "C" fn oxi_store_new() -> *mut OxiStoreHandle {
    catch_unwind(|| match Store::new() {
        // `Box::new` allocates on the Rust heap; `Box::into_raw` relinquishes
        // Rust's automatic cleanup and returns a raw pointer for Dart to hold.
        Ok(store) => Box::into_raw(Box::new(OxiStoreHandle(store))),
        Err(_) => ptr::null_mut(),
    })
    .unwrap_or(ptr::null_mut())
}

/// Allocates a new atomic [`OxiCancelToken`] (returning `nullptr` on failure).
///
/// Marked `isLeaf: true` in `bindings.dart` because allocating a single atomic
/// boolean takes nanoseconds and never blocks or calls back into Dart.
/// Must be paired with [`oxi_cancel_token_free`] after the worker isolate using
/// the token has returned from FFI.
#[unsafe(no_mangle)]
pub extern "C" fn oxi_cancel_token_new() -> *mut OxiCancelToken {
    catch_unwind(|| Box::into_raw(Box::new(OxiCancelToken(CancellationToken::new()))))
        .unwrap_or(ptr::null_mut())
}

/// Signals cooperative cancellation on `token` (`isLeaf: true` O(1) atomic
/// store).
///
/// Safe to call from Dart's main isolate (e.g., inside a deadline `Timer` or
/// `OxigraphStore.close()`) while a worker isolate is concurrently executing
/// [`oxi_store_query`] or [`oxi_store_update`] with the same `token`. Oxigraph
/// polls the underlying atomic flag between evaluation steps and aborts with
/// [`QueryEvaluationError::Cancelled`].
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

/// Frees an [`OxiCancelToken`] previously allocated by [`oxi_cancel_token_new`].
///
/// # Safety
/// `token` must be null (no-op) or a live pointer returned by
/// [`oxi_cancel_token_new`] that is **no longer referenced by any running
/// worker isolate** (always call inside `isolateFuture.whenComplete(...)` in
/// Dart, never inside the timeout `Timer` callback itself).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_cancel_token_free(token: *mut OxiCancelToken) {
    if !token.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            // `Box::from_raw` reclaims ownership of the heap allocation so
            // `drop` frees it cleanly on Rust's allocator.
            drop(Box::from_raw(token));
        }));
    }
}

/// Returns the total number of quads across all graphs in `handle`, or `-1` on
/// null handle / storage error.
///
/// Kept `isLeaf: false` in `bindings.dart` and invoked on a worker isolate
/// because `Store::len()` scans internal MVCC quad tables (`O(N)`).
///
/// # Safety
/// `handle` must be null or a valid live pointer returned by [`oxi_store_new`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_len(handle: *const OxiStoreHandle) -> i64 {
    if handle.is_null() {
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { &(*handle).0 };
        store
            .len()
            .and_then(|n| i64::try_from(n).map_err(|_| unreachable!()))
            .unwrap_or(-1)
    }))
    .unwrap_or(-1)
}

/// Executes a UTF-8 W3C SPARQL 1.2 Update request inside an atomic [`Store`]
/// transaction with pre-commit cancellation rollback.
///
/// # Execution & Rollback Pipeline
/// 1. Parses `sparql_ptr[..sparql_len]` against optional `base_ptr[..base_len]`
///    (`-2` on syntax error, emitting line/column coordinates only).
/// 2. When `has_dataset != 0`, validates W3C SPARQL 1.2 Protocol §2.3.3
///    **before** opening a transaction: if any `DELETE/INSERT` operation in the
///    parsed request already specifies inline `USING`, `USING NAMED`, or
///    `WITH` (`!ds.is_default_dataset()`), aborts immediately with `-5` so
///    earlier statements in a multi-statement update never partially mutate the
///    store. Otherwise overrides both default and available named graphs on
///    each operation's `WHERE` pattern dataset (leaving `INSERT DATA`,
///    `DELETE DATA`, `LOAD`, and `CLEAR` targets untouched per W3C §2.3.3).
/// 3. Opens `store.start_transaction()`, evaluates all update operations
///    against `&mut tx`, and re-checks `cancel_token` **immediately before
///    `tx.commit()`**. Even if a ground `INSERT DATA` statement finished before
///    the cancellation flag was observed, dropping `tx` discards all staged
///    mutations in memory (`-6`) so the store remains completely unchanged.
///
/// # Return Status Codes (`i32`)
/// * `0`: Transaction committed cleanly (`out_buf` is empty).
/// * `-1`: Null pointer, invalid UTF-8 input, or invalid IRI argument.
/// * `-2`: SPARQL 1.2 syntax error (line/column message in `out_buf`).
/// * `-3`: Runtime update evaluation or storage transaction error.
/// * `-4`: Caught Rust panic.
/// * `-5`: Protocol `using-*` dataset conflicts with inline `USING` / `WITH`.
/// * `-6`: Cancelled via `cancel_token` prior to commit (rolled back).
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Every `(ptr, len)` byte slice with `len > 0` must point to `len` valid,
///   immutable bytes for the duration of this call.
/// * If `cancel_token` is non-null, it must remain live (unfreed) until this
///   function returns.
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
    // Always initialize `*out_buf` to empty first so Dart's `_takeRustBuffer`
    // sees deterministic `(nullptr, 0, 0)` even if an early branch exits.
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
        let store = unsafe { &(*handle).0 };
        let cancel_ref = if cancel_token.is_null() {
            None
        } else {
            Some(unsafe { &(*cancel_token).0 })
        };

        let Ok(update_str) = (unsafe { read_utf8_arg(sparql_ptr, sparql_len) }) else {
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("Invalid UTF-8 SPARQL update input."),
                );
            }
            return -1;
        };
        let Ok(base_str) = (unsafe { read_utf8_arg(base_ptr, base_len) }) else {
            unsafe {
                write_out_buffer(out_buf, OxiBuffer::from_message("Invalid base IRI input."));
            }
            return -1;
        };

        let mut evaluator = SparqlEvaluator::new();
        if !base_str.is_empty() {
            evaluator = match evaluator.with_base_iri(base_str) {
                Ok(ev) => ev,
                Err(_) => {
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("Invalid base IRI argument."),
                        );
                    }
                    return -1;
                }
            };
        }
        if let Some(token) = cancel_ref {
            evaluator = evaluator.with_cancellation_token(token.clone());
        }

        let mut prepared = match evaluator.parse_update(update_str) {
            Ok(p) => p,
            Err(e) => {
                let msg = format_redacted_syntax_error(&e);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(&msg)) };
                return -2;
            }
        };

        if has_dataset != 0 {
            let Ok(using_graphs) =
                (unsafe { parse_default_graphs(using_graphs_ptr, using_graphs_len) })
            else {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Invalid using-graph-uri IRI."),
                    );
                }
                return -1;
            };
            let Ok(using_named_graphs) =
                (unsafe { parse_named_graphs(using_named_graphs_ptr, using_named_graphs_len) })
            else {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Invalid using-named-graph-uri IRI."),
                    );
                }
                return -1;
            };

            // W3C SPARQL 1.2 Protocol §2.3.3: reject protocol `using-*` dataset
            // parameters if ANY statement in the update carries inline `USING`,
            // `USING NAMED`, or `WITH`, before starting a transaction.
            for ds in prepared.using_datasets_mut() {
                if !ds.is_default_dataset() {
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message(
                                "Protocol dataset parameters conflict with inline USING or WITH clause.",
                            ),
                        );
                    }
                    return -5;
                }
            }
            for ds in prepared.using_datasets_mut() {
                ds.set_default_graph(using_graphs.clone());
                ds.set_available_named_graphs(using_named_graphs.clone());
            }
        }

        if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("SPARQL update cancelled."),
                );
            }
            return -6;
        }

        let mut tx = match store.start_transaction() {
            Ok(tx) => tx,
            Err(_) => {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Failed to start Oxigraph store transaction."),
                    );
                }
                return -3;
            }
        };

        if prepared.on_transaction(&mut tx).execute().is_err() {
            // Dropping `tx` without calling `tx.commit()` discards all staged
            // quad insertions/deletions in this transaction.
            drop(tx);
            if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("SPARQL update cancelled."),
                    );
                }
                return -6;
            }
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("SPARQL update evaluation failed."),
                );
            }
            return -3;
        }

        // Final pre-commit cancellation gate: catches timeouts or `close()`
        // signals that arrived during ground operations (such as `INSERT DATA`
        // or `CLEAR`) that do not poll `CancellationToken` mid-statement.
        if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
            drop(tx);
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("SPARQL update cancelled before commit."),
                );
            }
            return -6;
        }

        match tx.commit() {
            Ok(()) => 0,
            Err(_) => {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Failed to commit Oxigraph store transaction."),
                    );
                }
                -3
            }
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
/// `DESCRIBE`) against `handle` with bounded output serialization.
///
/// # Dataset & Serialization Semantics
/// * **Protocol dataset override (`has_dataset != 0`):** Per W3C SPARQL 1.2
///   Protocol §2.2.4, replaces **both** the default graph set and the available
///   named graph set on `prepared.dataset_mut()`. Replacing both together
///   ensures inline `FROM` / `FROM NAMED` clauses and unrequested named graphs
///   in the store never leak when a protocol dataset specifies only
///   `default-graph-uri` or only `named-graph-uri`.
/// * **Wire formats across FFI:** `SELECT` and `ASK` serialize as W3C SPARQL
///   1.2 Query Results JSON (`.srj`, status `0`), while `CONSTRUCT` and
///   `DESCRIBE` serialize as W3C RDF 1.2 `N-Triples` (status `1`), both written
///   through `BoundedVecWriter` capped at `max_result_bytes`.
///
/// # Return Status Codes (`i32`)
/// * `0`: Succeeded (`SELECT` or `ASK`); `out_buf` holds UTF-8 `.srj` JSON.
/// * `1`: Succeeded (`CONSTRUCT` or `DESCRIBE`); `out_buf` holds UTF-8
///   `N-Triples`.
/// * `-1`: Null pointer, invalid UTF-8 input, or invalid IRI argument.
/// * `-2`: SPARQL 1.2 syntax error (line/column message in `out_buf`).
/// * `-3`: Runtime query evaluation or serialization error.
/// * `-4`: Caught Rust panic.
/// * `-6`: Cancelled via `cancel_token`.
/// * `-7`: Serialized output exceeded `max_result_bytes`.
///
/// # Safety
/// * `handle` and `out_buf` must be valid live pointers (`out_buf` writable).
/// * Every `(ptr, len)` byte slice with `len > 0` must point to `len` valid,
///   immutable bytes for the duration of this call.
/// * If `cancel_token` is non-null, it must remain live (unfreed) until this
///   function returns; if `*out_buf` receives a non-null buffer, Dart must
///   eventually pass `(ptr, len, cap)` to [`oxi_bytes_free`].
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
        let store = unsafe { &(*handle).0 };
        let cancel_ref = if cancel_token.is_null() {
            None
        } else {
            Some(unsafe { &(*cancel_token).0 })
        };

        let Ok(query_str) = (unsafe { read_utf8_arg(sparql_ptr, sparql_len) }) else {
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("Invalid UTF-8 SPARQL query input."),
                );
            }
            return -1;
        };
        let Ok(base_str) = (unsafe { read_utf8_arg(base_ptr, base_len) }) else {
            unsafe {
                write_out_buffer(out_buf, OxiBuffer::from_message("Invalid base IRI input."));
            }
            return -1;
        };

        let mut evaluator = SparqlEvaluator::new();
        if !base_str.is_empty() {
            evaluator = match evaluator.with_base_iri(base_str) {
                Ok(ev) => ev,
                Err(_) => {
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("Invalid base IRI argument."),
                        );
                    }
                    return -1;
                }
            };
        }
        if let Some(token) = cancel_ref {
            evaluator = evaluator.with_cancellation_token(token.clone());
        }

        let mut prepared = match evaluator.parse_query(query_str) {
            Ok(p) => p,
            Err(e) => {
                let msg = format_redacted_syntax_error(&e);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(&msg)) };
                return -2;
            }
        };

        if has_dataset != 0 {
            let Ok(default_graphs) =
                (unsafe { parse_default_graphs(default_graphs_ptr, default_graphs_len) })
            else {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Invalid default-graph-uri IRI."),
                    );
                }
                return -1;
            };
            let Ok(named_graphs) =
                (unsafe { parse_named_graphs(named_graphs_ptr, named_graphs_len) })
            else {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Invalid named-graph-uri IRI."),
                    );
                }
                return -1;
            };

            prepared.dataset_mut().set_default_graph(default_graphs);
            prepared
                .dataset_mut()
                .set_available_named_graphs(named_graphs);
        }

        let results = match prepared.on_store(store).execute() {
            Ok(r) => r,
            Err(e) => {
                if matches!(e, QueryEvaluationError::Cancelled)
                    || cancel_ref.is_some_and(CancellationToken::is_cancelled)
                {
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("SPARQL query cancelled."),
                        );
                    }
                    return -6;
                }
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("SPARQL query evaluation failed."),
                    );
                }
                return -3;
            }
        };

        // Note: `prepared.on_store(store).execute()` returns lazy iterators for
        // `Solutions` and `Graph`, so most query evaluation work and
        // cancellation / `max_result_bytes` checks happen as rows or triples
        // are pulled into `bounded` below.
        let mut bounded = BoundedVecWriter::new(max_result_bytes);
        let classify_io_or_eval_err = |exceeded: bool, eval_err: Option<&QueryEvaluationError>| {
            if exceeded {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message(
                            "Serialized SPARQL query output exceeded maxResultBytes.",
                        ),
                    );
                }
                -7
            } else if eval_err.is_some_and(|e| matches!(e, QueryEvaluationError::Cancelled))
                || cancel_ref.is_some_and(CancellationToken::is_cancelled)
            {
                unsafe {
                    write_out_buffer(out_buf, OxiBuffer::from_message("SPARQL query cancelled."));
                }
                -6
            } else {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("SPARQL query evaluation failed."),
                    );
                }
                -3
            }
        };

        match results {
            QueryResults::Solutions(solutions) => {
                let serializer = QueryResultsSerializer::from_format(QueryResultsFormat::Json);
                let mut writer = match serializer
                    .serialize_solutions_to_writer(&mut bounded, solutions.variables().to_vec())
                {
                    Ok(w) => w,
                    Err(_) => return classify_io_or_eval_err(bounded.exceeded, None),
                };
                for row in solutions {
                    match row {
                        Ok(sol) => {
                            if writer.serialize(&sol).is_err() {
                                return classify_io_or_eval_err(bounded.exceeded, None);
                            }
                        }
                        Err(e) => {
                            return classify_io_or_eval_err(bounded.exceeded, Some(&e));
                        }
                    }
                }
                if writer.finish().is_err() {
                    return classify_io_or_eval_err(bounded.exceeded, None);
                }
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bounded.buf)) };
                0
            }
            QueryResults::Boolean(flag) => {
                let serializer = QueryResultsSerializer::from_format(QueryResultsFormat::Json);
                if serializer
                    .serialize_boolean_to_writer(&mut bounded, flag)
                    .is_err()
                {
                    return classify_io_or_eval_err(bounded.exceeded, None);
                }
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bounded.buf)) };
                0
            }
            QueryResults::Graph(triples) => {
                let mut serializer =
                    RdfSerializer::from_format(RdfFormat::NTriples).for_writer(&mut bounded);
                for triple in triples {
                    match triple {
                        Ok(t) => {
                            if serializer.serialize_triple(&t).is_err() {
                                return classify_io_or_eval_err(bounded.exceeded, None);
                            }
                        }
                        Err(e) => {
                            return classify_io_or_eval_err(bounded.exceeded, Some(&e));
                        }
                    }
                }
                if serializer.finish().is_err() {
                    return classify_io_or_eval_err(bounded.exceeded, None);
                }
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bounded.buf)) };
                1
            }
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
/// [`OxiBuffer`].
///
/// Reconstructs the original `Vec<u8>` from `(ptr, len, cap)` and immediately
/// drops it so Rust's allocator releases the exact `cap`-sized heap block.
///
/// # Safety
/// `(ptr, len, cap)` must come from an [`OxiBuffer`] returned by this crate
/// and must be freed **at most once** (null `ptr` or `cap == 0` is a safe
/// no-op).
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_bytes_free(ptr: *mut u8, len: usize, cap: usize) {
    if !ptr.is_null() && cap > 0 {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            drop(Vec::from_raw_parts(ptr, len, cap));
        }));
    }
}

/// Frees an [`OxiStoreHandle`] previously allocated by [`oxi_store_new`].
///
/// Invoked either explicitly by `OxigraphStore.close()` (after draining all
/// in-flight worker isolates) or automatically by Dart's `NativeFinalizer`
/// when an unclosed `OxigraphStore` is garbage-collected.
///
/// # Safety
/// `handle` must be null (no-op) or a live pointer returned by
/// [`oxi_store_new`] with zero concurrent FFI calls still executing against it,
/// and must not be freed more than once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_free(handle: *mut OxiStoreHandle) {
    if !handle.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            drop(Box::from_raw(handle));
        }));
    }
}
