// ignore_for_file: non_constant_identifier_names

import 'dart:ffi';

/// Opaque native handle to an embedded Rust `oxigraph::store::Store`.
final class OxiStoreHandle extends Opaque {}

/// Opaque native handle to an atomic `oxigraph::sparql::CancellationToken`.
final class OxiCancelToken extends Opaque {}

/// Owned byte buffer (`Vec<u8>`) returned across the C ABI boundary.
final class OxiBuffer extends Struct {
  /// Pointer to heap-allocated UTF-8 / binary payload bytes, or `nullptr`.
  external Pointer<Uint8> ptr;

  /// Initialized payload byte count.
  @Size()
  external int len;

  /// Underlying Rust `Vec<u8>` capacity required to deallocate via
  /// [oxi_bytes_free].
  @Size()
  external int cap;
}

/// Allocates a new pure-Rust MVCC in-memory Oxigraph store.
@Native<Pointer<OxiStoreHandle> Function()>()
external Pointer<OxiStoreHandle> oxi_store_new();

/// Allocates a new atomic cancellation token (`isLeaf: true`).
@Native<Pointer<OxiCancelToken> Function()>(isLeaf: true)
external Pointer<OxiCancelToken> oxi_cancel_token_new();

/// Signals cancellation on [token] (`isLeaf: true`).
@Native<Void Function(Pointer<OxiCancelToken>)>(isLeaf: true)
external void oxi_cancel_token_cancel(Pointer<OxiCancelToken> token);

/// Releases an [OxiCancelToken] allocated by [oxi_cancel_token_new]
/// (`isLeaf: true`).
@Native<Void Function(Pointer<OxiCancelToken>)>(isLeaf: true)
external void oxi_cancel_token_free(Pointer<OxiCancelToken> token);

/// Returns the total quad count in [handle], or `-1` on failure.
@Native<Int64 Function(Pointer<OxiStoreHandle>)>()
external int oxi_store_len(Pointer<OxiStoreHandle> handle);

/// Executes a UTF-8 SPARQL 1.2 Update inside an atomic store transaction.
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

/// Executes a UTF-8 SPARQL 1.2 Query with bounded output serialization.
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

/// Releases heap memory owned by an [OxiBuffer] (`isLeaf: true`).
@Native<Void Function(Pointer<Uint8>, Size, Size)>(isLeaf: true)
external void oxi_bytes_free(Pointer<Uint8> ptr, int len, int cap);

/// Releases an [OxiStoreHandle] allocated by [oxi_store_new] (`isLeaf: true`).
@Native<Void Function(Pointer<OxiStoreHandle>)>(isLeaf: true)
external void oxi_store_free(Pointer<OxiStoreHandle> handle);
