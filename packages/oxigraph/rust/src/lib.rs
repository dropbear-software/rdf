use oxigraph::io::{RdfFormat, RdfSerializer};
use oxigraph::sparql::results::{QueryResultsFormat, QueryResultsSerializer};
use oxigraph::sparql::{QueryResults, SparqlEvaluator};
use oxigraph::store::Store;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::{ptr, slice, str};

/// Opaque handle wrapping an embedded [`Store`].
pub struct OxiStoreHandle(Store);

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

    fn from_message(msg: impl ToString) -> Self {
        Self::from_vec(msg.to_string().into_bytes())
    }
}

unsafe fn write_out_buffer(out_buf: *mut OxiBuffer, value: OxiBuffer) {
    if !out_buf.is_null() {
        unsafe {
            ptr::write(out_buf, value);
        }
    }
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
        store.len().and_then(|n| i64::try_from(n).map_err(|_| unreachable!())).unwrap_or(-1)
    }))
    .unwrap_or(-1)
}

/// Executes a W3C SPARQL 1.2 Update string against `handle`.
///
/// Returns `0` on success, `-1` on invalid arguments/UTF-8, `-2` on SPARQL
/// syntax error, `-3` on update evaluation error, or `-4` on caught panic.
/// On non-zero return, `out_buf` receives the UTF-8 error description.
///
/// # Safety
/// `handle`, `sparql_ptr` (`sparql_len` bytes), and `out_buf` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_update(
    handle: *const OxiStoreHandle,
    sparql_ptr: *const u8,
    sparql_len: usize,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || (sparql_ptr.is_null() && sparql_len > 0) || out_buf.is_null() {
        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message("Null pointer argument.")) };
        return -1;
    }

    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { &(*handle).0 };
        let raw_bytes = if sparql_len == 0 {
            &[][..]
        } else {
            unsafe { slice::from_raw_parts(sparql_ptr, sparql_len) }
        };
        let update_str = match str::from_utf8(raw_bytes) {
            Ok(s) => s,
            Err(e) => {
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                return -1;
            }
        };

        let prepared = match SparqlEvaluator::new().parse_update(update_str) {
            Ok(p) => p,
            Err(e) => {
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                return -2;
            }
        };

        match prepared.on_store(store).execute() {
            Ok(()) => 0,
            Err(e) => {
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                -3
            }
        }
    }))
    .unwrap_or_else(|_| {
        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message("Rust panic in oxi_store_update.")) };
        -4
    })
}

/// Executes a W3C SPARQL 1.2 Query against `handle`.
///
/// * Returns `0` when `out_buf` contains `.srj` (`SELECT` or `ASK` JSON bytes).
/// * Returns `1` when `out_buf` contains `N-Triples` (`CONSTRUCT` or `DESCRIBE` UTF-8 bytes).
/// * Returns `< 0` (`-1` invalid arg, `-2` syntax error, `-3` evaluation error,
///   `-4` panic) with the UTF-8 diagnostic written to `out_buf`.
///
/// # Safety
/// `handle`, `sparql_ptr` (`sparql_len` bytes), and `out_buf` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn oxi_store_query(
    handle: *const OxiStoreHandle,
    sparql_ptr: *const u8,
    sparql_len: usize,
    out_buf: *mut OxiBuffer,
) -> i32 {
    unsafe { write_out_buffer(out_buf, OxiBuffer::empty()) };
    if handle.is_null() || (sparql_ptr.is_null() && sparql_len > 0) || out_buf.is_null() {
        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message("Null pointer argument.")) };
        return -1;
    }

    catch_unwind(AssertUnwindSafe(|| {
        let store = unsafe { &(*handle).0 };
        let raw_bytes = if sparql_len == 0 {
            &[][..]
        } else {
            unsafe { slice::from_raw_parts(sparql_ptr, sparql_len) }
        };
        let query_str = match str::from_utf8(raw_bytes) {
            Ok(s) => s,
            Err(e) => {
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                return -1;
            }
        };

        let prepared = match SparqlEvaluator::new().parse_query(query_str) {
            Ok(p) => p,
            Err(e) => {
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                return -2;
            }
        };

        let results = match prepared.on_store(store).execute() {
            Ok(r) => r,
            Err(e) => {
                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                return -3;
            }
        };

        match results {
            QueryResults::Solutions(solutions) => {
                let serializer = QueryResultsSerializer::from_format(QueryResultsFormat::Json);
                let mut writer = match serializer
                    .serialize_solutions_to_writer(Vec::new(), solutions.variables().to_vec())
                {
                    Ok(w) => w,
                    Err(e) => {
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                        return -3;
                    }
                };
                for row in solutions {
                    match row {
                        Ok(sol) => {
                            if let Err(e) = writer.serialize(&sol) {
                                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                                return -3;
                            }
                        }
                        Err(e) => {
                            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                            return -3;
                        }
                    }
                }
                match writer.finish() {
                    Ok(bytes) => {
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bytes)) };
                        0
                    }
                    Err(e) => {
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                        -3
                    }
                }
            }
            QueryResults::Boolean(flag) => {
                let serializer = QueryResultsSerializer::from_format(QueryResultsFormat::Json);
                match serializer.serialize_boolean_to_writer(Vec::new(), flag) {
                    Ok(bytes) => {
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bytes)) };
                        0
                    }
                    Err(e) => {
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                        -3
                    }
                }
            }
            QueryResults::Graph(triples) => {
                let mut serializer =
                    RdfSerializer::from_format(RdfFormat::NTriples).for_writer(Vec::new());
                for triple in triples {
                    match triple {
                        Ok(t) => {
                            if let Err(e) = serializer.serialize_triple(&t) {
                                unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                                return -3;
                            }
                        }
                        Err(e) => {
                            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                            return -3;
                        }
                    }
                }
                match serializer.finish() {
                    Ok(bytes) => {
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_vec(bytes)) };
                        1
                    }
                    Err(e) => {
                        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(e)) };
                        -3
                    }
                }
            }
        }
    }))
    .unwrap_or_else(|_| {
        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message("Rust panic in oxi_store_query.")) };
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
