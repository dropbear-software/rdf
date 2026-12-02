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

/// Opaque handle wrapping an embedded [`Store`].
pub struct OxiStoreHandle(Store);

/// Opaque handle wrapping an atomic SPARQL [`CancellationToken`].
pub struct OxiCancelToken(CancellationToken);

/// Owned byte buffer transferred across the C ABI boundary.
#[repr(C)]
pub struct OxiBuffer {
    pub ptr: *mut u8,
    pub len: usize,
    pub cap: usize,
}

impl OxiBuffer {
    const fn empty() -> Self {
        Self {
            ptr: ptr::null_mut(),
            len: 0,
            cap: 0,
        }
    }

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

    fn from_message(msg: &str) -> Self {
        Self::from_vec(msg.as_bytes().to_vec())
    }
}

/// In-memory `Write` sink whose capacity never grows past `max_bytes`.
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
        let new_len = match self.buf.len().checked_add(chunk.len()) {
            Some(n) if n <= self.max_bytes => n,
            _ => {
                self.exceeded = true;
                return Err(io::Error::other("max_result_bytes exceeded"));
            }
        };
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

unsafe fn write_out_buffer(out_buf: *mut OxiBuffer, value: OxiBuffer) {
    if !out_buf.is_null() {
        unsafe {
            ptr::write(out_buf, value);
        }
    }
}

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

/// Extracts only numeric `line:col` coordinates from [`SparqlSyntaxError`] so
/// raw query tokens and embedded IRIs never cross the FFI boundary.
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

/// Allocates a new pure-Rust MVCC in-memory Oxigraph [`Store`].
#[unsafe(no_mangle)]
pub extern "C" fn oxi_store_new() -> *mut OxiStoreHandle {
    catch_unwind(|| match Store::new() {
        Ok(store) => Box::into_raw(Box::new(OxiStoreHandle(store))),
        Err(_) => ptr::null_mut(),
    })
    .unwrap_or(ptr::null_mut())
}

/// Allocates a new atomic [`OxiCancelToken`].
#[unsafe(no_mangle)]
pub extern "C" fn oxi_cancel_token_new() -> *mut OxiCancelToken {
    catch_unwind(|| Box::into_raw(Box::new(OxiCancelToken(CancellationToken::new()))))
        .unwrap_or(ptr::null_mut())
}

/// Signals cancellation on `token` (`isLeaf: true` non-blocking atomic write).
///
/// # Safety
/// `token` must be null or a valid live pointer returned by [`oxi_cancel_token_new`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_cancel_token_cancel(token: *const OxiCancelToken) {
    if !token.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            (*token).0.cancel();
        }));
    }
}

/// Frees an [`OxiCancelToken`] allocated by [`oxi_cancel_token_new`].
///
/// # Safety
/// `token` must be null or a live pointer returned by [`oxi_cancel_token_new`]
/// that is no longer referenced by any in-flight FFI call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_cancel_token_free(token: *mut OxiCancelToken) {
    if !token.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            drop(Box::from_raw(token));
        }));
    }
}

/// Returns the total quad count in `handle`, or `-1` on error/null handle.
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

/// Executes a W3C SPARQL 1.2 Update string inside an atomic [`Store`]
/// transaction.
///
/// Status codes:
/// * `0`: Transaction committed cleanly.
/// * `-1`: Null pointer, invalid UTF-8, or invalid IRI argument.
/// * `-2`: SPARQL syntax error (line/column only in `out_buf`).
/// * `-3`: Update evaluation or storage transaction error.
/// * `-4`: Caught Rust panic.
/// * `-5`: Non-empty protocol dataset conflicts with inline `USING` / `WITH`.
/// * `-6`: Cancelled via `cancel_token` (transaction rolled back).
///
/// # Safety
/// Pointer/length pairs, `handle`, `cancel_token` (if non-null), and `out_buf`
/// must remain valid for the duration of this call.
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
            let Ok(using_graphs) = (unsafe { parse_default_graphs(using_graphs_ptr, using_graphs_len) }) else {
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

/// Executes a W3C SPARQL 1.2 Query against `handle` with bounded output memory.
///
/// Status codes:
/// * `0`: `out_buf` holds `.srj` UTF-8 bytes (`SELECT` or `ASK`).
/// * `1`: `out_buf` holds `N-Triples` UTF-8 bytes (`CONSTRUCT` or `DESCRIBE`).
/// * `-1`: Null pointer, invalid UTF-8, or invalid IRI argument.
/// * `-2`: SPARQL syntax error (line/column only in `out_buf`).
/// * `-3`: Query evaluation or serialization error.
/// * `-4`: Caught Rust panic.
/// * `-6`: Cancelled via `cancel_token`.
/// * `-7`: Serialized output exceeded `max_result_bytes`.
///
/// # Safety
/// Pointer/length pairs, `handle`, `cancel_token` (if non-null), and `out_buf`
/// must remain valid for the duration of this call.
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

/// Frees an [`OxiBuffer`]'s heap allocation previously returned by this crate.
///
/// # Safety
/// `ptr`, `len`, and `cap` must match an [`OxiBuffer`] produced by this crate
/// and must not be freed more than once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_bytes_free(ptr: *mut u8, len: usize, cap: usize) {
    if !ptr.is_null() && cap > 0 {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            drop(Vec::from_raw_parts(ptr, len, cap));
        }));
    }
}

/// Frees an [`OxiStoreHandle`] allocated by [`oxi_store_new`].
///
/// # Safety
/// `handle` must be null or a live pointer returned by [`oxi_store_new`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_free(handle: *mut OxiStoreHandle) {
    if !handle.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            drop(Box::from_raw(handle));
        }));
    }
}
