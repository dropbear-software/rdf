//! Shared C-ABI handles, RAII canonical-path unregistration, byte-buffer
//! transfer descriptors, bounded output writers, and zero-copy input slice
//! helpers.
//!
//! # Maintainer Notes on Rust Ownership & Memory Layout
//!
//! * **RAII (`Drop`) ordering on [`OxiStoreHandle`]:** Rust does not have a
//!   garbage collector; instead, every value runs its [`Drop::drop`]
//!   destructor deterministically as soon as it goes out of scope (Resource
//!   Acquisition Is Initialization, **RAII**). Wrapping `store` inside
//!   `Option<Store>` lets [`OxiStoreHandle::drop`] explicitly destroy the
//!   RocksDB `Store` **first** (releasing its OS `LOCK` file and closing file
//!   descriptors) *before* removing the directory from `OPEN_PATHS` **second**.
//! * **Suppressing automatic `Drop` on [`OxiBuffer`]:** When Rust returns a
//!   variable-length byte buffer to Dart, Rust must *not* free the `Vec<u8>`
//!   when the `extern "C"` function returns. [`OxiBuffer::from_vec`] records
//!   `(ptr, len, cap)` and calls [`std::mem::forget`] so the heap block stays
//!   alive until Dart copies the bytes and calls `oxi_bytes_free`.
//! * **Zero-length slice safety ([`read_utf8_arg`], [`read_bytes_arg`]):** In
//!   Rust, calling [`std::slice::from_raw_parts`] with a null pointer is
//!   Undefined Behavior *even when `len == 0`*. Because Dart's `_allocUtf8Slice`
//!   and `_allocByteSlice` pass `(nullptr, 0)` for empty strings/buffers to
//!   avoid a `calloc(0)` round-trip, both helpers check `len == 0` and return
//!   an empty slice **before** inspecting `ptr`.

use oxigraph::model::{GraphName, NamedNode, NamedOrBlankNode};
use oxigraph::sparql::CancellationToken;
use oxigraph::store::Store;
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::{ptr, slice, str};

/// Opaque heap-allocated wrapper around an embedded [`Store`] and its optional
/// canonical on-disk path registration.
///
/// Dart sees only an uninstantiable `Opaque` pointer (`Pointer<OxiStoreHandle>`)
/// and never reads internal Rust fields. Allocated on the Rust heap by
/// [`crate::oxi_store_new`], [`crate::oxi_store_open`], or
/// [`crate::oxi_store_open_read_only`] and deallocated by
/// [`crate::oxi_store_free`].
pub struct OxiStoreHandle {
    /// Held inside `Option` so [`Drop::drop`] can `take()` and destroy the
    /// underlying RocksDB [`Store`] before unregistering
    /// [`Self::registered_path`].
    store: Option<Store>,

    /// Canonical filesystem directory registered in `crate::storage::OPEN_PATHS`
    /// for persistent `open` / `openReadOnly` handles (`None` for in-memory
    /// stores).
    registered_path: Option<PathBuf>,
}

impl OxiStoreHandle {
    /// Wraps `store` together with an optional canonical `registered_path` to
    /// unregister from `crate::storage::OPEN_PATHS` when this handle drops.
    pub(crate) fn new(store: Store, registered_path: Option<PathBuf>) -> Self {
        Self {
            store: Some(store),
            registered_path,
        }
    }

    /// Borrows the live inner [`Store`].
    ///
    /// Panics only if called after [`Drop::drop`] has already run (which cannot
    /// happen while Dart's `_inFlight` reference count is positive).
    pub(crate) fn store(&self) -> &Store {
        self.store
            .as_ref()
            .expect("OxiStoreHandle accessed after Drop")
    }

    /// Returns the canonical database directory registered when this store was
    /// opened, or `None` for an in-memory store.
    ///
    /// Used by `crate::io::bulk_load_file` to sweep any unfinished
    /// `bulk-<digits>.sst` files left behind on a mid-write I/O failure.
    #[allow(dead_code)]
    pub(crate) fn registered_path(&self) -> Option<&Path> {
        self.registered_path.as_deref()
    }
}

impl Drop for OxiStoreHandle {
    fn drop(&mut self) {
        // CRITICAL ORDERING:
        // 1. `self.store.take()` moves `Store` out of the `Option` and `drop`
        //    destroys it immediately, closing RocksDB SSTables and releasing
        //    the OS `LOCK` file.
        // 2. Only AFTER the OS `LOCK` is released do we remove/decrement the
        //    in-process `OPEN_PATHS` reservation. Reversing this order would
        //    create a race window where a new `OxigraphStore.open(samePath)`
        //    passes `OPEN_PATHS` while the closing thread still holds the OS
        //    `LOCK` file.
        drop(self.store.take());
        if let Some(path) = self.registered_path.take() {
            crate::storage::unregister_open_path(&path);
        }
    }
}

/// Opaque heap-allocated wrapper around an atomic [`CancellationToken`].
///
/// Allocated per cancellable FFI call by [`crate::oxi_cancel_token_new`],
/// signaled from Dart's main isolate on timeout or `close()` via
/// [`crate::oxi_cancel_token_cancel`], and freed via
/// [`crate::oxi_cancel_token_free`] strictly after the worker isolate exits
/// FFI.
pub struct OxiCancelToken(pub(crate) CancellationToken);

/// C-compatible byte-buffer descriptor transferring ownership of a Rust
/// `Vec<u8>` allocation across the FFI boundary to Dart.
///
/// `#[repr(C)]` forces Rust to lay out [`ptr`](Self::ptr), [`len`](Self::len),
/// and [`cap`](Self::cap) in exact declaration order using platform C ABI
/// alignment so it matches `final class OxiBuffer extends Struct` in
/// `lib/src/ffi/bindings.dart` byte for byte.
///
/// Why all three fields are required:
/// * `ptr`: Start of the Rust heap allocation (or `nullptr` when `cap == 0`).
/// * `len`: Number of initialized payload bytes Dart should copy (`0..=cap`).
/// * `cap`: Total capacity originally reserved by Rust's `Vec<u8>`. Rust's
///   global allocator requires the exact `cap` when [`crate::oxi_bytes_free`]
///   reconstructs `Vec::from_raw_parts(ptr, len, cap)` to deallocate memory.
#[repr(C)]
pub struct OxiBuffer {
    /// Start address of the Rust-allocated byte array (`nullptr` when
    /// `cap == 0`).
    pub ptr: *mut u8,
    /// Number of initialized bytes at `ptr` (`0 <= len <= cap`).
    pub len: usize,
    /// Total byte capacity reserved by `Vec<u8>` (`cap >= len`).
    pub cap: usize,
}

impl OxiBuffer {
    /// Returns a zeroed descriptor (`nullptr`, `0`, `0`) requiring no free
    /// call.
    pub(crate) const fn empty() -> Self {
        Self {
            ptr: ptr::null_mut(),
            len: 0,
            cap: 0,
        }
    }

    /// Transfers heap ownership of `bytes` out of Rust into an [`OxiBuffer`].
    ///
    /// Calling [`std::mem::forget`] suppresses `bytes`'s automatic `Drop`
    /// destructor so the heap allocation remains valid for Dart to copy and
    /// subsequently release via [`crate::oxi_bytes_free`].
    pub(crate) fn from_vec(mut bytes: Vec<u8>) -> Self {
        if bytes.capacity() == 0 {
            return Self::empty();
        }
        let ptr = bytes.as_mut_ptr();
        let len = bytes.len();
        let cap = bytes.capacity();
        std::mem::forget(bytes);
        Self { ptr, len, cap }
    }

    /// Allocates a UTF-8 diagnostic message on the Rust heap as an
    /// [`OxiBuffer`].
    pub(crate) fn from_message(msg: &str) -> Self {
        Self::from_vec(msg.as_bytes().to_vec())
    }
}

/// In-memory [`Write`] sink that enforces a hard `max_bytes` ceiling on
/// serialized outputs (`.srj` JSON, `N-Triples`, `Turtle`, `N-Quads`, `TriG`).
///
/// Why not serialize into a plain `Vec<u8>` and check `vec.len()` afterward?
/// 1. A cross-join query or large dataset dump can generate gigabytes of output
///    and crash the host process with Out-Of-Memory (**OOM**) before
///    serialization finishes.
/// 2. Standard `Vec<u8>` growth doubles capacity when full (for example,
///    jumping from `12 MiB` to `24 MiB`), overshooting a `16 MiB`
///    `maxResultBytes` quota.
/// 3. Oxigraph's serializer APIs wrap `io::Error` inside higher-level error
///    enums, so recording `exceeded = true` directly on this struct lets
///    callers reliably distinguish quota overflow (`-7`) from other
///    serialization failures (`-3`).
pub(crate) struct BoundedVecWriter {
    /// Underlying byte accumulator whose capacity never exceeds `max_bytes`.
    pub(crate) buf: Vec<u8>,
    /// Configured `maxResultBytes` ceiling.
    max_bytes: usize,
    /// Flipped to `true` as soon as a write attempt would exceed `max_bytes`.
    pub(crate) exceeded: bool,
}

impl BoundedVecWriter {
    /// Creates an empty [`BoundedVecWriter`] capped at `max_bytes`.
    pub(crate) const fn new(max_bytes: usize) -> Self {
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
        // `checked_add` guards against `usize` integer overflow before
        // comparing against `self.max_bytes`.
        let new_len = match self.buf.len().checked_add(chunk.len()) {
            Some(n) if n <= self.max_bytes => n,
            _ => {
                self.exceeded = true;
                return Err(io::Error::other("max_result_bytes exceeded"));
            }
        };
        // Grow exponentially (x2) for amortized O(1) appends, but clamp the
        // reservation via `.min(self.max_bytes)` and `reserve_exact` so buffer
        // capacity never overshoots `self.max_bytes`.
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
/// Uses [`ptr::write`] rather than `*out_buf = value` because `*out_buf` is
/// raw C-heap memory (`calloc<OxiBuffer>()` in Dart) rather than an
/// initialized Rust variable.
///
/// # Safety
/// If `out_buf` is non-null, it must be properly aligned and writable for one
/// [`OxiBuffer`], and any previous heap payload in `*out_buf` must not be
/// leaked (entry points pre-zero `*out_buf` before running).
pub(crate) unsafe fn write_out_buffer(out_buf: *mut OxiBuffer, value: OxiBuffer) {
    if !out_buf.is_null() {
        unsafe {
            ptr::write(out_buf, value);
        }
    }
}

/// Borrows a `(ptr, len)` byte buffer passed from Dart as a validated UTF-8
/// `&str` slice without copying.
///
/// Checks `len == 0` **before** touching `ptr` because
/// [`slice::from_raw_parts`] requires a non-null aligned pointer even for
/// zero-length slices, whereas Dart passes `(nullptr, 0)` for `""`.
///
/// # Safety
/// When `len > 0` and `ptr` is non-null, `ptr` must point to `len` initialized,
/// immutable bytes valid for lifetime `'a`.
pub(crate) unsafe fn read_utf8_arg<'a>(ptr: *const u8, len: usize) -> Result<&'a str, ()> {
    if len == 0 {
        return Ok("");
    }
    if ptr.is_null() {
        return Err(());
    }
    let bytes = unsafe { slice::from_raw_parts(ptr, len) };
    str::from_utf8(bytes).map_err(|_| ())
}

/// Borrows a `(ptr, len)` raw byte buffer passed from Dart as `&[u8]` without
/// copying, returning `Ok(&[])` when `len == 0` even if `ptr` is null.
///
/// # Safety
/// When `len > 0` and `ptr` is non-null, `ptr` must point to `len` initialized,
/// immutable bytes valid for lifetime `'a`.
#[allow(dead_code)]
pub(crate) unsafe fn read_bytes_arg<'a>(ptr: *const u8, len: usize) -> Result<&'a [u8], ()> {
    if len == 0 {
        return Ok(&[]);
    }
    if ptr.is_null() {
        return Err(());
    }
    Ok(unsafe { slice::from_raw_parts(ptr, len) })
}

/// Parses a `\n`-delimited UTF-8 list of IRI strings into Oxigraph
/// default-graph names (`Vec<GraphName>`).
///
/// Passing multiple IRIs as a single newline-joined UTF-8 slice avoids
/// marshaling nested `Pointer<Pointer<Uint8>>` pointer arrays across FFI.
/// Because RFC 3987 forbids `\n` (`0x0A`) in valid IRIs, `\n` is an
/// unambiguous delimiter. An empty input string (`""`) yields an empty `Vec`
/// (representing an empty graph set when `has_dataset != 0`).
///
/// # Safety
/// Same requirements as [`read_utf8_arg`].
pub(crate) unsafe fn parse_default_graphs(
    ptr: *const u8,
    len: usize,
) -> Result<Vec<GraphName>, ()> {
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

/// Parses a `\n`-delimited UTF-8 list of IRI strings into Oxigraph named-graph
/// identifiers (`Vec<NamedOrBlankNode>`).
///
/// # Safety
/// Same requirements as [`read_utf8_arg`].
pub(crate) unsafe fn parse_named_graphs(
    ptr: *const u8,
    len: usize,
) -> Result<Vec<NamedOrBlankNode>, ()> {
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
