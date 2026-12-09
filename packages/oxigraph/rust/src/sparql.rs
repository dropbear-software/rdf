//! W3C SPARQL 1.2 Query (MVCC snapshot) and transactional Update evaluation
//! with source-redacted syntax coordinates and `-20..-29` storage error
//! propagation.
//!
//! # Execution & Isolation Model for Dart Maintainers
//!
//! * **Snapshot read queries ([`execute_query`]):** Evaluates `SELECT`, `ASK`,
//!   `CONSTRUCT`, and `DESCRIBE` via `prepared.on_store(store)`. This reads a
//!   lock-free point-in-time MVCC snapshot without opening a write
//!   `Transaction`, so up to `maxConcurrentQueries` worker isolates can run
//!   concurrently alongside an active writer — and `openReadOnly` handles work
//!   without error.
//! * **Transactional updates ([`execute_update`]):** Evaluates SPARQL Update
//!   requests inside `store.start_transaction()`. In Rust, dropping a
//!   `Transaction` (`drop(tx)`) without calling `tx.commit()` discards its
//!   uncommitted `WriteBatchWithIndex` in memory. Re-checking
//!   [`CancellationToken::is_cancelled`] *immediately before* `tx.commit()`
//!   ensures that even ground operations like `INSERT DATA` or `CLEAR` (which
//!   do not poll `CancellationToken` mid-statement) roll back atomically if a
//!   Dart deadline `Timer` or `close()` fired during execution.
//! * **Storage error surfacing (`-20..-29`):** Oxigraph's `spareval` query
//!   engine boxes underlying RocksDB [`StorageError`] failures inside
//!   [`QueryEvaluationError::Dataset`] and surfaces them lazily as rows or
//!   triples are pulled from [`QueryResults::Solutions`] /
//!   [`QueryResults::Graph`]. [`classify_query_eval_error`] downcasts those
//!   boxed errors (and matches corrupted storage term variants) on *both*
//!   initial `.execute()` and lazy iterator steps so RocksDB storage faults
//!   surface in Dart as typed `OxigraphStorageException` rather than generic
//!   `SparqlEvaluationException` (`-3`).

use crate::ffi_buffer::{
    BoundedVecWriter, OxiBuffer, OxiCancelToken, parse_default_graphs, parse_named_graphs,
    read_utf8_arg, write_out_buffer,
};
use crate::storage::{classify_io_error, classify_storage_error};
use oxigraph::io::{RdfFormat, RdfSerializer};
use oxigraph::sparql::results::{QueryResultsFormat, QueryResultsSerializer};
use oxigraph::sparql::{
    CancellationToken, QueryEvaluationError, QueryResults, SparqlEvaluator, SparqlSyntaxError,
    UpdateEvaluationError,
};
use oxigraph::store::{StorageError, Store};
use std::io;

/// Extracts only numeric 1-based `line` and `column` coordinates from
/// [`SparqlSyntaxError`] so raw query tokens, literals, and IRIs never cross
/// the FFI boundary into Dart exceptions or HTTP server logs.
///
/// Oxigraph's `spargebra` parser formats syntax errors with a leading
/// `"error at <line>:<col>: expected ..."` prefix. Both coordinate substrings
/// are verified to contain strictly ASCII digits (`0..=9`), and all trailing
/// token text after the second colon is discarded.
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

/// Maps a non-cancelled [`QueryEvaluationError`] into a `-20..-29` storage
/// code when caused by an underlying [`StorageError`], [`io::Error`], or
/// corrupted on-disk term encoding, or `-3` for pure SPARQL evaluation errors.
///
/// Note: `QueryEvaluationError::InvalidStorageTripleTerm` is matched
/// unconditionally (without `#[cfg(feature = "rdf-12")]`) because this crate
/// always compiles `oxigraph` with `features = ["rdf-12"]`.
fn classify_query_eval_error(err: &QueryEvaluationError) -> (i32, &'static str) {
    match err {
        QueryEvaluationError::Dataset(boxed) => {
            if let Some(storage_err) = boxed.downcast_ref::<StorageError>() {
                classify_storage_error(storage_err)
            } else if let Some(io_err) = boxed.downcast_ref::<io::Error>() {
                classify_io_error(io_err)
            } else {
                (-3, "SPARQL query evaluation failed.")
            }
        }
        QueryEvaluationError::UnexpectedDefaultGraph
        | QueryEvaluationError::InvalidStorageTripleTerm => (
            -28,
            "On-disk Oxigraph storage files or column families are corrupted.",
        ),
        _ => (-3, "SPARQL query evaluation failed."),
    }
}

/// Evaluates a UTF-8 W3C SPARQL 1.2 Update request inside an atomic [`Store`]
/// transaction (`oxi_store_update`).
///
/// # Execution & Rollback Pipeline
/// 1. Parses `sparql_ptr[..sparql_len]` against optional `?query`-stripped
///    `base_ptr[..base_len]` (`-2` on syntax error, coordinates only).
/// 2. When `has_dataset != 0`, enforces W3C SPARQL 1.2 Protocol §2.3.3
///    **before** starting a transaction: if *any* `DELETE/INSERT` statement in
///    the parsed request carries inline `USING`, `USING NAMED`, or `WITH`
///    (`!ds.is_default_dataset()`), aborts immediately with `-5` so earlier
///    statements in a multi-statement update never partially mutate the store.
///    Otherwise overrides both the default and available named graphs on each
///    operation's `WHERE` pattern dataset (leaving `INSERT DATA`,
///    `DELETE DATA`, `LOAD`, and `CLEAR` targets untouched per W3C §2.3.3).
/// 3. Starts `store.start_transaction()`, executes all operations on `&mut tx`
///    (propagating `UpdateEvaluationError::Storage` as `-20..-29`), re-checks
///    `cancel_token` immediately before `tx.commit()` (`-6` rollback), and
///    commits (`0`).
///
/// # Safety
/// * `out_buf` must be a valid writable pointer.
/// * Every `(ptr, len)` slice with `len > 0` must point to `len` valid,
///   immutable bytes for the duration of this call.
/// * If `cancel_token` is non-null, it must remain live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn execute_update(
    store: &Store,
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
            write_out_buffer(out_buf, OxiBuffer::from_message("SPARQL update cancelled."));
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

    if let Err(err) = prepared.on_transaction(&mut tx).execute() {
        // Dropping `tx` without calling `tx.commit()` discards all staged quad
        // insertions and deletions in this transaction.
        drop(tx);
        if cancel_ref.is_some_and(CancellationToken::is_cancelled) {
            unsafe {
                write_out_buffer(out_buf, OxiBuffer::from_message("SPARQL update cancelled."));
            }
            return -6;
        }
        // `From<QueryEvaluationError> for UpdateEvaluationError` in Oxigraph
        // already converts `WHERE`-clause storage/corruption errors into
        // `UpdateEvaluationError::Storage`.
        if let UpdateEvaluationError::Storage(storage_err) = &err {
            let (code, msg) = classify_storage_error(storage_err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("SPARQL update evaluation failed."),
            );
        }
        return -3;
    }

    // Final pre-commit cancellation gate: catches timeouts or `close()` signals
    // that arrived during ground operations (`INSERT DATA`, `CLEAR`, etc.).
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
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Evaluates a UTF-8 W3C SPARQL 1.2 Query (`SELECT`, `ASK`, `CONSTRUCT`, or
/// `DESCRIBE`) against a read snapshot of `store` (`oxi_store_query`).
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
///   through [`BoundedVecWriter`] capped at `max_result_bytes` (`-7`).
///
/// # Safety
/// * `out_buf` must be a valid writable pointer.
/// * Every `(ptr, len)` slice with `len > 0` must point to `len` valid,
///   immutable bytes for the duration of this call.
/// * If `cancel_token` is non-null, it must remain live until return.
// Mirrors flattened `(ptr, len)` C ABI parameters forwarded from `lib.rs`.
#[allow(clippy::too_many_arguments)]
pub(crate) unsafe fn execute_query(
    store: &Store,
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
        let Ok(named_graphs) = (unsafe { parse_named_graphs(named_graphs_ptr, named_graphs_len) })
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
                    write_out_buffer(out_buf, OxiBuffer::from_message("SPARQL query cancelled."));
                }
                return -6;
            }
            let (code, msg) = classify_query_eval_error(&e);
            unsafe {
                write_out_buffer(out_buf, OxiBuffer::from_message(msg));
            }
            return code;
        }
    };

    // Note: `prepared.on_store(store).execute()` returns lazy iterators for
    // `Solutions` and `Graph`, so most index scans, cancellation checks,
    // storage errors, and `max_result_bytes` checks happen as rows or triples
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
        } else if let Some(e) = eval_err {
            let (code, msg) = classify_query_eval_error(e);
            unsafe {
                write_out_buffer(out_buf, OxiBuffer::from_message(msg));
            }
            code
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
            if writer_finish_graph(serializer).is_err() {
                return classify_io_or_eval_err(bounded.exceeded, None);
            }
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bounded.buf)) };
            1
        }
    }
}

/// Flushes and finalizes an `N-Triples` serializer writing into a
/// [`BoundedVecWriter`].
#[inline]
fn writer_finish_graph<W: io::Write>(
    serializer: oxigraph::io::WriterQuadSerializer<W>,
) -> io::Result<W> {
    serializer.finish()
}
