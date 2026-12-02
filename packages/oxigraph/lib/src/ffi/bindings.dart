// ignore_for_file: non_constant_identifier_names

/// Low-level `dart:ffi` declarations matching the C ABI exported by
/// `rust/src/lib.rs`.
///
/// ## Guide for Dart Maintainers (No Prior FFI Experience Assumed)
///
/// ### 1. How `@Native` Connects Dart to Rust (No `DynamicLibrary.open`)
/// When `dart test`, `dart run`, or `flutter build` runs, `hook/build.dart`
/// compiles `rust/` into a native shared library (`.so` / `.dylib` / `.dll`)
/// and registers it under this package's default asset ID. Each `@Native`
/// annotation tells the Dart VM to bind the `external` Dart function to the C
/// symbol with the **exact same snake_case name** in `rust/src/lib.rs` (which
/// is why `non_constant_identifier_names` is ignored at the top of this file).
///
/// ### 2. Native Type Mapping (`dart:ffi` <-> Dart <-> Rust)
/// Every `@Native<NativeSignature>` annotation specifies the **C ABI types**
/// inside `<...>`, while the `external` function below it uses the
/// corresponding **Dart types**:
///
/// | `dart:ffi` Native Type | Dart Type | Rust Type (`lib.rs`) | Notes |
/// | :--- | :--- | :--- | :--- |
/// | [Pointer]`<T>` | [Pointer]`<T>` | `*const T` / `*mut T` | Raw memory address (`nullptr` when `address == 0`). |
/// | [Size] | [int] | `usize` | Pointer-width unsigned integer (`32`-bit or `64`-bit). |
/// | [Uint8] | [int] | `u8` | Unsigned 8-bit byte (`0` / `1` for boolean flags). |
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
/// Setting `isLeaf: true` skips that transition for lower call overhead, which
/// means **the Dart VM cannot run Garbage Collection across the isolate group
/// until the C function returns** (and the C function must never call back into
/// Dart):
/// * **Keep `isLeaf: false` (default)** on any call that parses SPARQL, scans
///   quads, acquires locks, or performs unbounded work ([oxi_store_new],
///   [oxi_store_len], [oxi_store_update], [oxi_store_query]), and invoke those
///   on a worker isolate (`Isolate.run`). Marking a long query `isLeaf: true`
///   would freeze Dart GC across all isolates until the query finished.
/// * **Use `isLeaf: true` only** on `O(1)` non-blocking atomic writes and memory
///   deallocations ([oxi_cancel_token_new], [oxi_cancel_token_cancel],
///   [oxi_cancel_token_free], [oxi_bytes_free], [oxi_store_free]), which
///   complete in nanoseconds and can safely run directly on the main isolate.
///
/// ### 4. Two Separate Heaps — Memory Ownership Rules
/// * **Input slices (`sparqlPtr`, `basePtr`, graph IRI slices):** Allocated by
///   Dart via `calloc`, borrowed read-only by Rust during the call, and freed
///   by Dart via `calloc.free` in `finally`.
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
/// (`oxigraph::store::Store`).
///
/// Extending [Opaque] prevents Dart code from instantiating this class or
/// dereferencing its internal Rust fields; Dart only holds
/// `Pointer<OxiStoreHandle>` handles returned by [oxi_store_new] and releases
/// them via [oxi_store_free] (or `NativeFinalizer`).
final class OxiStoreHandle extends Opaque {}

/// Opaque marker type representing an atomic Rust `OxiCancelToken`
/// (`oxigraph::sparql::CancellationToken`).
///
/// Allocated per operation via [oxi_cancel_token_new], signaled from Dart's
/// main isolate via [oxi_cancel_token_cancel] when a deadline `Timer` fires or
/// `OxigraphStore.close()` is called, and freed via [oxi_cancel_token_free]
/// only after the worker isolate has exited [oxi_store_query] or
/// [oxi_store_update].
final class OxiCancelToken extends Opaque {}

/// C-layout descriptor (`#[repr(C)]` in `rust/src/lib.rs`) transferring
/// ownership of a Rust-allocated `Vec<u8>` byte buffer back to Dart.
///
/// Subclassing [Struct] instructs `dart:ffi` to lay out [ptr], [len], and [cap]
/// in exact C struct field order without Dart object headers. Native integer
/// fields in a [Struct] require size annotations (`@Size()`) so `dart:ffi`
/// knows whether the Dart [int] maps to a 32-bit or 64-bit native field.
final class OxiBuffer extends Struct {
  /// Pointer to the Rust heap byte array, or `nullptr` when [cap] is `0`.
  ///
  /// Must be released via [oxi_bytes_free] (never `calloc.free`).
  external Pointer<Uint8> ptr;

  /// Number of initialized UTF-8 payload bytes at [ptr] (`0 <= len <= cap`).
  @Size()
  external int len;

  /// Total capacity reserved by Rust's `Vec<u8>` allocator (`cap >= len`).
  ///
  /// Preserved alongside [len] because Rust's `Vec::from_raw_parts(ptr, len, cap)`
  /// inside [oxi_bytes_free] requires the exact original allocation capacity to
  /// deallocate memory safely.
  @Size()
  external int cap;
}

/// Allocates a new pure-Rust MVCC in-memory Oxigraph store.
///
/// Returns `nullptr` if store creation fails or panics. Ownership of a non-null
/// handle transfers to the caller, which must eventually pass it to
/// [oxi_store_free].
@Native<Pointer<OxiStoreHandle> Function()>()
external Pointer<OxiStoreHandle> oxi_store_new();

/// Allocates a new atomic cancellation token on the Rust heap (`isLeaf: true`).
///
/// Returns `nullptr` on allocation failure. Must be paired with
/// [oxi_cancel_token_free] once no in-flight FFI call references the token.
@Native<Pointer<OxiCancelToken> Function()>(isLeaf: true)
external Pointer<OxiCancelToken> oxi_cancel_token_new();

/// Signals cooperative cancellation on [token] (`isLeaf: true`).
///
/// Performs a lock-free atomic store (`Ordering::Relaxed` inside Oxigraph), so
/// it is safe to call from Dart's main isolate while a worker isolate is
/// concurrently running [oxi_store_query] or [oxi_store_update] with [token].
/// Passing `nullptr` is a safe no-op.
@Native<Void Function(Pointer<OxiCancelToken>)>(isLeaf: true)
external void oxi_cancel_token_cancel(Pointer<OxiCancelToken> token);

/// Releases an [OxiCancelToken] allocated by [oxi_cancel_token_new]
/// (`isLeaf: true`).
///
/// **Lifetime requirement:** Must only be called *after* the worker isolate
/// using [token] has returned from [oxi_store_query] or [oxi_store_update];
/// freeing a token while Rust is still polling it is a use-after-free bug.
@Native<Void Function(Pointer<OxiCancelToken>)>(isLeaf: true)
external void oxi_cancel_token_free(Pointer<OxiCancelToken> token);

/// Returns the total quad count across all graphs in [handle], or `-1` on
/// failure (`isLeaf: false` — run on a worker isolate so Dart GC is not blocked
/// during table scans).
@Native<Int64 Function(Pointer<OxiStoreHandle>)>()
external int oxi_store_len(Pointer<OxiStoreHandle> handle);

/// Executes a UTF-8 W3C SPARQL 1.2 Update inside an atomic store transaction
/// (`isLeaf: false` — run on a worker isolate).
///
/// Parameters:
/// * [handle]: Live store pointer from [oxi_store_new].
/// * [sparqlPtr] / [sparqlLen]: UTF-8 SPARQL Update bytes (`nullptr, 0` if `""`).
/// * [basePtr] / [baseLen]: Optional UTF-8 base IRI (`nullptr, 0` when unset).
/// * [hasDataset]: `1` to apply protocol `using-*` dataset overrides, `0`
///   otherwise.
/// * [usingGraphsPtr] / [usingGraphsLen]: `\n`-joined `using-graph-uri` IRIs.
/// * [usingNamedGraphsPtr] / [usingNamedGraphsLen]: `\n`-joined
///   `using-named-graph-uri` IRIs.
/// * [cancelToken]: Live [OxiCancelToken] (or `nullptr`) polled during
///   evaluation and re-checked immediately prior to transaction commit.
/// * [outBuf]: Caller-allocated `Pointer<OxiBuffer>` receiving any redacted
///   diagnostic message on non-zero error codes (free inner bytes via
///   [oxi_bytes_free]).
///
/// Return status codes:
/// * `0`: Transaction committed cleanly.
/// * `-1`: Null pointer, invalid UTF-8 input, or invalid IRI argument.
/// * `-2`: SPARQL 1.2 syntax error (line/column coordinates in [outBuf]).
/// * `-3`: Runtime update evaluation or transaction error.
/// * `-4`: Caught Rust panic.
/// * `-5`: Non-empty protocol dataset conflicts with inline `USING` / `WITH`
///   (checked before opening a transaction so zero mutations occur).
/// * `-6`: Cancelled via [cancelToken] before commit (transaction rolled back).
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
/// * [handle]: Live store pointer from [oxi_store_new].
/// * [sparqlPtr] / [sparqlLen]: UTF-8 SPARQL Query bytes (`nullptr, 0` if `""`).
/// * [basePtr] / [baseLen]: Optional UTF-8 base IRI (`nullptr, 0` when unset).
/// * [hasDataset]: `1` to replace both default and available named graphs on
///   the query dataset, `0` otherwise.
/// * [defaultGraphsPtr] / [defaultGraphsLen]: `\n`-joined `default-graph-uri`
///   IRIs.
/// * [namedGraphsPtr] / [namedGraphsLen]: `\n`-joined `named-graph-uri` IRIs.
/// * [maxResultBytes]: Hard upper bound (`> 0`) on serialized output bytes in
///   Rust before aborting with `-7`.
/// * [cancelToken]: Live [OxiCancelToken] (or `nullptr`) polled during query
///   evaluation and row/triple serialization.
/// * [outBuf]: Caller-allocated `Pointer<OxiBuffer>` receiving UTF-8 `.srj`
///   JSON (`0`), UTF-8 `N-Triples` (`1`), or a redacted error string (`< 0`).
///   Always release non-empty inner bytes via [oxi_bytes_free].
///
/// Return status codes:
/// * `0`: Succeeded (`SELECT` or `ASK`); [outBuf] contains `.srj` UTF-8 bytes.
/// * `1`: Succeeded (`CONSTRUCT` or `DESCRIBE`); [outBuf] contains `N-Triples`
///   UTF-8 bytes.
/// * `-1`: Null pointer, invalid UTF-8 input, or invalid IRI argument.
/// * `-2`: SPARQL 1.2 syntax error (line/column coordinates in [outBuf]).
/// * `-3`: Runtime query evaluation or serialization error.
/// * `-4`: Caught Rust panic.
/// * `-6`: Cancelled via [cancelToken].
/// * `-7`: Serialized output exceeded [maxResultBytes].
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
/// Pass `outBuf.ref.ptr`, `outBuf.ref.len`, and `outBuf.ref.cap` from an
/// [OxiBuffer] populated by Rust (passing `nullptr` or `cap == 0` is a safe
/// no-op). Must be called at most once per buffer, and does **not** free the
/// outer `Pointer<OxiBuffer>` struct shell allocated by Dart's `calloc`.
@Native<Void Function(Pointer<Uint8>, Size, Size)>(isLeaf: true)
external void oxi_bytes_free(Pointer<Uint8> ptr, int len, int cap);

/// Releases an [OxiStoreHandle] allocated by [oxi_store_new] (`isLeaf: true`).
///
/// Must only be called once all worker isolates using [handle] have completed
/// (passing `nullptr` is a safe no-op). Also referenced via `Native.addressOf`
/// to attach `OxigraphStore`'s `NativeFinalizer`.
@Native<Void Function(Pointer<OxiStoreHandle>)>(isLeaf: true)
external void oxi_store_free(Pointer<OxiStoreHandle> handle);
