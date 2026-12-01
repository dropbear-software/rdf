// ignore_for_file: non_constant_identifier_names

import 'dart:ffi';

/// Opaque native handle to an embedded Rust `oxigraph::store::Store`.
final class OxiStoreHandle extends Opaque {}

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

/// Returns the total quad count in [handle], or `-1` on failure.
@Native<Int64 Function(Pointer<OxiStoreHandle>)>()
external int oxi_store_len(Pointer<OxiStoreHandle> handle);

/// Executes a UTF-8 SPARQL 1.2 Update against [handle].
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Pointer<Uint8>,
    Size,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_update(
  Pointer<OxiStoreHandle> handle,
  Pointer<Uint8> sparqlPtr,
  int sparqlLen,
  Pointer<OxiBuffer> outBuf,
);

/// Executes a UTF-8 SPARQL 1.2 Query against [handle].
@Native<
  Int32 Function(
    Pointer<OxiStoreHandle>,
    Pointer<Uint8>,
    Size,
    Pointer<OxiBuffer>,
  )
>()
external int oxi_store_query(
  Pointer<OxiStoreHandle> handle,
  Pointer<Uint8> sparqlPtr,
  int sparqlLen,
  Pointer<OxiBuffer> outBuf,
);

/// Releases heap memory owned by an [OxiBuffer].
@Native<Void Function(Pointer<Uint8>, Size, Size)>()
external void oxi_bytes_free(Pointer<Uint8> ptr, int len, int cap);

/// Releases an [OxiStoreHandle] allocated by [oxi_store_new].
@Native<Void Function(Pointer<OxiStoreHandle>)>()
external void oxi_store_free(Pointer<OxiStoreHandle> handle);
