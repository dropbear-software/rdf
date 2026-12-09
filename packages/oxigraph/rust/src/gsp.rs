//! W3C SPARQL 1.2 Graph Store Protocol (`head`, `get`, `put`, `merge`,
//! `create`, `delete`) FFI operations with `O(log N)` single-quad prefix
//! existence seeks, `graphs_cf` catalog pruning, blank-node standardization
//! apart, and bounded memory quotas.
//!
//! # Key Oxigraph Storage Subtlety for Dart Maintainers
//!
//! ## 1. `graphs_cf` vs. `gspo_cf` and Quad-Store Auto-Pruning
//! Inside Oxigraph's storage engine, named graphs are recorded in **two**
//! places:
//! 1. `graphs_cf`: A separate catalog column family listing registered named
//!    graphs (queried by `Store::contains_named_graph`).
//! 2. `gspo_cf` (plus `gpos_cf`, `gosp_cf`): The actual quad index column
//!    families ordered with the graph name `g` as the leading key prefix.
//!
//! When a client deletes all triples in `<g>` via `/sparql` using
//! `DELETE DATA { GRAPH <g> { ... } }` or `DELETE WHERE { GRAPH <g> { ?s ?p ?o } }`,
//! Oxigraph removes the quads from `gspo_cf` **without** removing `<g>` from
//! `graphs_cf`. If `GraphStore.head` or `GraphStore.get` checked
//! `Store::contains_named_graph`, `/store` would continue returning `200 OK`
//! (an empty graph) for deleted graphs indefinitely, breaking W3C GSP and
//! `package:sparql`'s quad-store auto-pruning contract.
//!
//! Instead:
//! * **Existence = `>= 1` quad in `gspo_cf`:** [`named_graph_has_quads_on_store`]
//!   and [`named_graph_has_quads_on_tx`] pull just `.next()` from
//!   `quads_for_pattern(None, None, None, Some(NamedNode(node)))`, which
//!   executes a single `O(log N)` RocksDB prefix seek without scanning the
//!   rest of the graph.
//! * **Catalog hygiene:** [`gsp_delete`] and empty [`gsp_put`] (`nt_len == 0`)
//!   call `tx.remove_named_graph(node)` so orphaned empty `graphs_cf` entries
//!   are purged as well. Meanwhile, [`gsp_create`] checks *both*
//!   `!tx.contains_named_graph(node)?` and `!named_graph_has_quads_on_tx(&tx, node)?`
//!   so a minted graph IRI never collides with an empty `CREATE GRAPH <g>`
//!   catalog entry either.
//!
//! ## 2. Blank-Node Standardization Apart (`rename_blank_nodes`)
//! Dart worker isolates serialize `Graph` objects across FFI as Canonical
//! `N-Triples`, which numbers blank nodes deterministically (`_:b0`, `_:b1`,
//! ...) on every call. All three write entry points ([`gsp_put`], [`gsp_merge`],
//! [`gsp_create`]) enable [`RdfParser::rename_blank_nodes`] so each write call
//! maps `_:b0` to a fresh globally unique Oxigraph blank-node ID while
//! preserving co-references to `_:b0` within that same graph payload.

use crate::ffi_buffer::{
    BoundedVecWriter, OxiBuffer, OxiCancelToken, read_bytes_arg, read_utf8_arg, write_out_buffer,
};
use crate::storage::classify_storage_error;
use oxigraph::io::{RdfFormat, RdfParser, RdfSerializer};
use oxigraph::model::{GraphNameRef, NamedNodeRef};
use oxigraph::sparql::CancellationToken;
use oxigraph::store::{StorageError, Store, Transaction};

/// Performs an `O(log N)` single-quad prefix seek on an MVCC read snapshot of
/// `store` to check whether named graph `node` contains at least one quad.
fn named_graph_has_quads_on_store(
    store: &Store,
    node: NamedNodeRef<'_>,
) -> Result<bool, StorageError> {
    store
        .quads_for_pattern(None, None, None, Some(GraphNameRef::NamedNode(node)))
        .next()
        .transpose()
        .map(|opt| opt.is_some())
}

/// Performs an `O(log N)` single-quad prefix seek inside an active
/// [`Transaction`] `tx` to check whether named graph `node` contains at least
/// one quad prior to mutation.
fn named_graph_has_quads_on_tx(
    tx: &Transaction<'_>,
    node: NamedNodeRef<'_>,
) -> Result<bool, StorageError> {
    tx.quads_for_pattern(None, None, None, Some(GraphNameRef::NamedNode(node)))
        .next()
        .transpose()
        .map(|opt| opt.is_some())
}

/// Decodes and validates an optional named-graph IRI slice (`None` when
/// `is_named == 0`; `Some(NamedNodeRef)` when `is_named != 0`), writing a
/// diagnostic into `*out_buf` and returning `Err(-1)` if invalid.
///
/// # Safety
/// `out_buf` must be writable and `(iri_ptr, iri_len)` valid for borrowing
/// when `is_named != 0 && iri_len > 0`.
unsafe fn parse_optional_named_graph<'a>(
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    out_buf: *mut OxiBuffer,
) -> Result<Option<NamedNodeRef<'a>>, i32> {
    if is_named == 0 {
        return Ok(None);
    }
    let Ok(iri_str) = (unsafe { read_utf8_arg(iri_ptr, iri_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid UTF-8 named graph IRI."),
            );
        }
        return Err(-1);
    };
    if iri_str.is_empty() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Named graph IRI must not be empty."),
            );
        }
        return Err(-1);
    }
    match NamedNodeRef::new(iri_str) {
        Ok(node) => Ok(Some(node)),
        Err(_) => {
            unsafe {
                write_out_buffer(out_buf, OxiBuffer::from_message("Invalid named graph IRI."));
            }
            Err(-1)
        }
    }
}

/// Implementation of [`crate::oxi_store_gsp_head`] (`GraphStore.head`).
///
/// Returns `0` immediately for the default graph (`is_named == 0`, which always
/// exists per W3C GSP); for a named graph, returns `0` if at least one quad
/// exists or `1` if absent.
///
/// # Safety
/// `out_buf` must be writable and `(iri_ptr, iri_len)` valid for borrowing.
pub(crate) unsafe fn gsp_head(
    store: &Store,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let node_opt = match unsafe { parse_optional_named_graph(is_named, iri_ptr, iri_len, out_buf) }
    {
        Ok(n) => n,
        Err(code) => return code,
    };
    let Some(node) = node_opt else {
        return 0;
    };
    match named_graph_has_quads_on_store(store, node) {
        Ok(true) => 0,
        Ok(false) => 1,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Implementation of [`crate::oxi_store_gsp_get`] (`GraphStore.get`).
///
/// Streams quads for the target graph from an MVCC snapshot, polling
/// `cancel_token` every `1,024` triples (`-6`), enforcing `count <= max_triples`
/// (`-10`) and `BoundedVecWriter(max_bytes)` (`-7`), and serializing each quad
/// via `serializer.serialize_triple(quad.as_ref())` (`N-Triples` is a
/// single-graph format, so `oxrdfio`'s `serialize_quad` would reject named
/// graphs). Returns `1` (empty buffer) when `is_named != 0 && count == 0`, and
/// `0` otherwise.
///
/// # Safety
/// `out_buf` must be writable, `(iri_ptr, iri_len)` valid for borrowing, and
/// `cancel_token` (if non-null) live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn gsp_get(
    store: &Store,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    max_bytes: usize,
    max_triples: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let node_opt = match unsafe { parse_optional_named_graph(is_named, iri_ptr, iri_len, out_buf) }
    {
        Ok(n) => n,
        Err(code) => return code,
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.get cancelled."),
            );
        }
        return -6;
    }

    let graph_ref = match node_opt {
        Some(node) => GraphNameRef::NamedNode(node),
        None => GraphNameRef::DefaultGraph,
    };

    let mut bounded = BoundedVecWriter::new(max_bytes);
    let mut serializer = RdfSerializer::from_format(RdfFormat::NTriples).for_writer(&mut bounded);
    let mut count: usize = 0;

    for item in store.quads_for_pattern(None, None, None, Some(graph_ref)) {
        // Bitwise `(count & 1023) == 0` polls the atomic cancellation flag once
        // every 1,024 triples without modulo division overhead.
        if (count & 1023) == 0 && cancel_ref.is_some_and(CancellationToken::is_cancelled) {
            drop(serializer);
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("GraphStore.get cancelled."),
                );
            }
            return -6;
        }
        let quad = match item {
            Ok(q) => q,
            Err(err) => {
                drop(serializer);
                if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("GraphStore.get cancelled."),
                        );
                    }
                    return -6;
                }
                let (code, msg) = classify_storage_error(&err);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                return code;
            }
        };
        count += 1;
        if count > max_triples {
            drop(serializer);
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("Graph triple count exceeded maxGraphTriples."),
                );
            }
            return -10;
        }
        if serializer.serialize_triple(quad.as_ref()).is_err() {
            drop(serializer);
            if bounded.exceeded {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Serialized graph output exceeded maxResultBytes."),
                    );
                }
                return -7;
            }
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("Graph serialization failed."),
                );
            }
            return -3;
        }
    }

    if serializer.finish().is_err() {
        if bounded.exceeded {
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("Serialized graph output exceeded maxResultBytes."),
                );
            }
            return -7;
        }
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Graph serialization failed."),
            );
        }
        return -3;
    }

    if is_named != 0 && count == 0 {
        return 1;
    }

    unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bounded.buf)) };
    0
}

/// Implementation of [`crate::oxi_store_gsp_put`] (`GraphStore.put`).
///
/// Inside a transaction, checks prior named-graph quad existence, removes the
/// `graphs_cf` entry when `nt_bytes` is empty (or clears existing quads when
/// non-empty), inserts `nt_bytes` with blank-node renaming, re-checks
/// `cancel_token` before `tx.commit()`, and returns `1` (`created`) strictly
/// when `is_named != 0 && !existed && inserted_count > 0` (`0` `updated`
/// otherwise).
///
/// # Safety
/// `out_buf` must be writable, `(iri_ptr, iri_len)` and `(nt_ptr, nt_len)`
/// valid for borrowing, and `cancel_token` (if non-null) live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn gsp_put(
    store: &Store,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    nt_ptr: *const u8,
    nt_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let node_opt = match unsafe { parse_optional_named_graph(is_named, iri_ptr, iri_len, out_buf) }
    {
        Ok(n) => n,
        Err(code) => return code,
    };
    let Ok(nt_bytes) = (unsafe { read_bytes_arg(nt_ptr, nt_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI N-Triples buffer."),
            );
        }
        return -1;
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.put cancelled."),
            );
        }
        return -6;
    }

    let mut tx = match store.start_transaction() {
        Ok(tx) => tx,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };

    let existed = match node_opt {
        None => {
            if let Err(err) = tx.clear_graph(GraphNameRef::DefaultGraph) {
                drop(tx);
                let (code, msg) = classify_storage_error(&err);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                return code;
            }
            true
        }
        Some(node) => {
            let prior = match named_graph_has_quads_on_tx(&tx, node) {
                Ok(flag) => flag,
                Err(err) => {
                    drop(tx);
                    let (code, msg) = classify_storage_error(&err);
                    unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                    return code;
                }
            };
            // Purge the `graphs_cf` catalog entry completely when replacing a
            // named graph with an empty graph (`nt_bytes.is_empty()`).
            let clear_res = if nt_bytes.is_empty() {
                tx.remove_named_graph(node)
            } else {
                tx.clear_graph(GraphNameRef::NamedNode(node))
            };
            if let Err(err) = clear_res {
                drop(tx);
                let (code, msg) = classify_storage_error(&err);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                return code;
            }
            prior
        }
    };

    let mut inserted_count: usize = 0;
    if !nt_bytes.is_empty() {
        let mut parser = RdfParser::from_format(RdfFormat::NTriples)
            .rename_blank_nodes()
            .without_named_graphs();
        if let Some(node) = node_opt {
            parser = parser.with_default_graph(node);
        }
        for item in parser.for_slice(nt_bytes) {
            if (inserted_count & 1023) == 0
                && cancel_ref.is_some_and(CancellationToken::is_cancelled)
            {
                drop(tx);
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("GraphStore.put cancelled."),
                    );
                }
                return -6;
            }
            match item {
                Ok(quad) => {
                    tx.insert(quad.as_ref());
                    inserted_count += 1;
                }
                Err(_) => {
                    drop(tx);
                    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                        unsafe {
                            write_out_buffer(
                                out_buf,
                                OxiBuffer::from_message("GraphStore.put cancelled."),
                            );
                        }
                        return -6;
                    }
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message(
                                "Internal N-Triples parse failure during GraphStore.put.",
                            ),
                        );
                    }
                    return -3;
                }
            }
        }
    }

    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        drop(tx);
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.put cancelled before commit."),
            );
        }
        return -6;
    }

    match tx.commit() {
        Ok(()) => {
            if is_named != 0 && !existed && inserted_count > 0 {
                1
            } else {
                0
            }
        }
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Implementation of [`crate::oxi_store_gsp_merge`] (`GraphStore.merge`).
///
/// Performs an RDF Merge into the target graph inside an atomic transaction:
/// `RdfParser::rename_blank_nodes()` assigns fresh internal blank-node IDs so
/// incoming `_:b0` labels never collide with blank nodes already stored in the
/// target graph. Returns `1` (`created`) strictly when
/// `is_named != 0 && !existed && inserted_count > 0` (`0` `updated` otherwise).
///
/// # Safety
/// `out_buf` must be writable, `(iri_ptr, iri_len)` and `(nt_ptr, nt_len)`
/// valid for borrowing, and `cancel_token` (if non-null) live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn gsp_merge(
    store: &Store,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    nt_ptr: *const u8,
    nt_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let node_opt = match unsafe { parse_optional_named_graph(is_named, iri_ptr, iri_len, out_buf) }
    {
        Ok(n) => n,
        Err(code) => return code,
    };
    let Ok(nt_bytes) = (unsafe { read_bytes_arg(nt_ptr, nt_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI N-Triples buffer."),
            );
        }
        return -1;
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.merge cancelled."),
            );
        }
        return -6;
    }

    let mut tx = match store.start_transaction() {
        Ok(tx) => tx,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };

    let existed = match node_opt {
        None => true,
        Some(node) => match named_graph_has_quads_on_tx(&tx, node) {
            Ok(flag) => flag,
            Err(err) => {
                drop(tx);
                let (code, msg) = classify_storage_error(&err);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                return code;
            }
        },
    };

    let mut inserted_count: usize = 0;
    if !nt_bytes.is_empty() {
        let mut parser = RdfParser::from_format(RdfFormat::NTriples)
            .rename_blank_nodes()
            .without_named_graphs();
        if let Some(node) = node_opt {
            parser = parser.with_default_graph(node);
        }
        for item in parser.for_slice(nt_bytes) {
            if (inserted_count & 1023) == 0
                && cancel_ref.is_some_and(CancellationToken::is_cancelled)
            {
                drop(tx);
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("GraphStore.merge cancelled."),
                    );
                }
                return -6;
            }
            match item {
                Ok(quad) => {
                    tx.insert(quad.as_ref());
                    inserted_count += 1;
                }
                Err(_) => {
                    drop(tx);
                    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                        unsafe {
                            write_out_buffer(
                                out_buf,
                                OxiBuffer::from_message("GraphStore.merge cancelled."),
                            );
                        }
                        return -6;
                    }
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message(
                                "Internal N-Triples parse failure during GraphStore.merge.",
                            ),
                        );
                    }
                    return -3;
                }
            }
        }
    }

    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        drop(tx);
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.merge cancelled before commit."),
            );
        }
        return -6;
    }

    match tx.commit() {
        Ok(()) => {
            if is_named != 0 && !existed && inserted_count > 0 {
                1
            } else {
                0
            }
        }
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Implementation of [`crate::oxi_store_gsp_create`] (`GraphStore.create`).
///
/// Opens a transaction, verifies that candidate named graph `iri_ptr[..iri_len]`
/// is absent from *both* `graphs_cf` (`contains_named_graph`) and `gspo_cf`
/// (`named_graph_has_quads_on_tx`), returns `1` without mutating on collision,
/// and otherwise inserts `nt_bytes` with blank-node renaming and commits (`0`).
///
/// # Safety
/// `out_buf` must be writable, `(iri_ptr, iri_len)` and `(nt_ptr, nt_len)`
/// valid for borrowing, and `cancel_token` (if non-null) live until return.
pub(crate) unsafe fn gsp_create(
    store: &Store,
    iri_ptr: *const u8,
    iri_len: usize,
    nt_ptr: *const u8,
    nt_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let Some(node) = (match unsafe { parse_optional_named_graph(1, iri_ptr, iri_len, out_buf) } {
        Ok(n) => n,
        Err(code) => return code,
    }) else {
        return -1;
    };
    let Ok(nt_bytes) = (unsafe { read_bytes_arg(nt_ptr, nt_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Null FFI N-Triples buffer."),
            );
        }
        return -1;
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.create cancelled."),
            );
        }
        return -6;
    }

    let mut tx = match store.start_transaction() {
        Ok(tx) => tx,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };

    let catalog_exists = match tx.contains_named_graph(node) {
        Ok(flag) => flag,
        Err(err) => {
            drop(tx);
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };
    if catalog_exists {
        drop(tx);
        return 1;
    }
    let quad_exists = match named_graph_has_quads_on_tx(&tx, node) {
        Ok(flag) => flag,
        Err(err) => {
            drop(tx);
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };
    if quad_exists {
        drop(tx);
        return 1;
    }

    let parser = RdfParser::from_format(RdfFormat::NTriples)
        .rename_blank_nodes()
        .without_named_graphs()
        .with_default_graph(node);
    let mut inserted_count: usize = 0;
    for item in parser.for_slice(nt_bytes) {
        if (inserted_count & 1023) == 0 && cancel_ref.is_some_and(CancellationToken::is_cancelled) {
            drop(tx);
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("GraphStore.create cancelled."),
                );
            }
            return -6;
        }
        match item {
            Ok(quad) => {
                tx.insert(quad.as_ref());
                inserted_count += 1;
            }
            Err(_) => {
                drop(tx);
                if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
                    unsafe {
                        write_out_buffer(
                            out_buf,
                            OxiBuffer::from_message("GraphStore.create cancelled."),
                        );
                    }
                    return -6;
                }
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message(
                            "Internal N-Triples parse failure during GraphStore.create.",
                        ),
                    );
                }
                return -3;
            }
        }
    }

    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        drop(tx);
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.create cancelled before commit."),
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

/// Implementation of [`crate::oxi_store_gsp_delete`] (`GraphStore.delete`).
///
/// Clears the default graph (`0` `deleted`) or checks prior named-graph quad
/// existence via [`named_graph_has_quads_on_tx`], unconditionally invokes
/// `tx.remove_named_graph(node)` (purging both quads and any empty `graphs_cf`
/// catalog entry), and returns `0` (`deleted`) if `existed` else `1`
/// (`notFound`).
///
/// # Safety
/// `out_buf` must be writable, `(iri_ptr, iri_len)` valid for borrowing, and
/// `cancel_token` (if non-null) live until return.
pub(crate) unsafe fn gsp_delete(
    store: &Store,
    is_named: u8,
    iri_ptr: *const u8,
    iri_len: usize,
    cancel_token: *const OxiCancelToken,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let cancel_ref = if cancel_token.is_null() {
        None
    } else {
        Some(unsafe { &(*cancel_token).0 })
    };
    let node_opt = match unsafe { parse_optional_named_graph(is_named, iri_ptr, iri_len, out_buf) }
    {
        Ok(n) => n,
        Err(code) => return code,
    };
    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.delete cancelled."),
            );
        }
        return -6;
    }

    let mut tx = match store.start_transaction() {
        Ok(tx) => tx,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };

    let existed = match node_opt {
        None => {
            if let Err(err) = tx.clear_graph(GraphNameRef::DefaultGraph) {
                drop(tx);
                let (code, msg) = classify_storage_error(&err);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                return code;
            }
            true
        }
        Some(node) => {
            let prior = match named_graph_has_quads_on_tx(&tx, node) {
                Ok(flag) => flag,
                Err(err) => {
                    drop(tx);
                    let (code, msg) = classify_storage_error(&err);
                    unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                    return code;
                }
            };
            if let Err(err) = tx.remove_named_graph(node) {
                drop(tx);
                let (code, msg) = classify_storage_error(&err);
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
                return code;
            }
            prior
        }
    };

    if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
        drop(tx);
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("GraphStore.delete cancelled before commit."),
            );
        }
        return -6;
    }

    match tx.commit() {
        Ok(()) => {
            if existed {
                0
            } else {
                1
            }
        }
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}
