//! RocksDB persistence lifecycle, in-process canonical-path conflict registry,
//! maintenance entry points, orphaned bulk-SST cleanup, snapshot `len`, and
//! path-scrubbed `-20..-29` storage error classification.
//!
//! # Architectural Background for Dart Maintainers
//!
//! ## 1. Why [`OPEN_PATHS`] Exists Alongside RocksDB's OS `LOCK` File
//! When RocksDB opens a writable store (`Store::open_with_options`), it
//! acquires an OS-level lock on `<dir>/LOCK` (`fcntl` on POSIX, `LockFileEx`
//! on Windows) that blocks concurrent writable opens across separate processes.
//!
//! However, RocksDB's `Store::open_read_only` **completely ignores `<dir>/LOCK`**,
//! and opening a directory via `open_read_only` while an active writer compacts
//! and deletes `.sst` files in that same directory triggers Undefined Behavior
//! and read errors. (Probing POSIX `fcntl` record locks manually inside
//! `openReadOnly` is also unsafe: under POSIX semantics, closing *any* file
//! descriptor for `<dir>/LOCK` releases all `fcntl` locks held on that inode by
//! the current process!)
//!
//! Therefore, [`OPEN_PATHS`] tracks canonicalized (`std::fs::canonicalize`,
//! resolving symlinks and relative segments) directory paths across the
//! current process:
//! * An active [`OpenMode::ReadWrite`] handle blocks any second in-process
//!   `open` or `openReadOnly` on the same canonical path with `-20`
//!   (`lockHeld`), and blocks `backup` onto that path with `-21`
//!   (`alreadyExists`).
//! * An active [`OpenMode::ReadOnly`]`(n)` entry allows additional concurrent
//!   `openReadOnly` handles (`n + 1`) on the same immutable snapshot while
//!   blocking `open` (`ReadWrite`) with `-20` (`lockHeld`).
//! * The [`Mutex`] lock on [`OPEN_PATHS`] is held only for nanoseconds during
//!   in-memory `HashMap` lookup/insert/remove — **never** across blocking
//!   filesystem syscalls (`canonicalize`, `Store::open*`, or `Store` `Drop`).
//!
//! ## 2. Orphaned `bulk-<digits>.sst` Cleanup
//! Oxigraph's RocksDB `BulkLoader` writes temporary staging files named
//! `bulk-<u128_decimal>.sst` directly inside the database directory prior to
//! atomic ingestion, whereas committed RocksDB SSTables use plain 6-digit
//! numbers (`000123.sst`). If the host process is terminated by `SIGKILL` (or
//! hits a mid-write `ENOSPC` before `SstFileWriter::finish()`), those
//! `bulk-*.sst` files remain on disk. [`cleanup_orphan_bulk_ssts`] sweeps
//! direct regular files matching `bulk-<ascii_digits>.sst` immediately after
//! `open_store` acquires `LOCK` (and after any failed `bulk_load_file` run)
//! without following symlinks.
//!
//! ## 3. Path-Scrubbed `-20..-29` Error Classification (Zero `libc` Imports)
//! RocksDB C++ embeds raw host filesystem paths directly inside `ErrorStatus`
//! messages (e.g. `"IO error: While lock file: /secret/customer/LOCK: ..."`),
//! and wraps OS errors inside `StorageError::Other` or `io::Error`. Rust
//! classifies `StorageError` and `io::Error` into ten fixed status codes
//! (`-20..-29`) paired with static, path-free English messages before anything
//! crosses FFI, checking `oxversion` skew (`-27`) and missing-manifest (`-22`)
//! patterns *before* generic `Corruption` (`-28`).

#[cfg(feature = "rocksdb")]
use crate::ffi_buffer::read_utf8_arg;
use crate::ffi_buffer::{OxiBuffer, OxiStoreHandle, write_out_buffer};
#[cfg(feature = "rocksdb")]
use oxigraph::store::StoreOptions;
use oxigraph::store::{StorageError, Store};
use std::collections::HashMap;
use std::io;
use std::path::{Path, PathBuf};
use std::ptr;
use std::sync::{LazyLock, Mutex};

/// In-process access mode recorded in [`OPEN_PATHS`] for an active canonical
/// database directory.
#[allow(dead_code)]
enum OpenMode {
    /// Exclusively open via `OxigraphStore.open` (blocks both `open` and
    /// `openReadOnly` on the same canonical path).
    ReadWrite,
    /// Open via one or more `OxigraphStore.openReadOnly` handles (allows
    /// additional `openReadOnly` handles; blocks `open`).
    ReadOnly(usize),
}

/// Process-wide canonical-path conflict registry initialized lazily on first
/// access (`LazyLock`) and synchronized via [`Mutex`].
static OPEN_PATHS: LazyLock<Mutex<HashMap<PathBuf, OpenMode>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// Removes a [`OpenMode::ReadWrite`] reservation or decrements a
/// [`OpenMode::ReadOnly`] reference count (removing the map entry when the
/// count reaches `0`).
///
/// Invoked by [`OxiStoreHandle::drop`] strictly *after* the underlying `Store`
/// has finished dropping, as well as on error rollback when `Store::open*`
/// fails after reserving a path.
pub(crate) fn unregister_open_path(path: &Path) {
    // `unwrap_or_else(|e| e.into_inner())` recovers the inner `HashMap` even if
    // another thread previously panicked while holding the mutex.
    let mut guard = OPEN_PATHS.lock().unwrap_or_else(|e| e.into_inner());
    match guard.get_mut(path) {
        Some(OpenMode::ReadWrite) => {
            guard.remove(path);
        }
        Some(OpenMode::ReadOnly(count)) => {
            if *count <= 1 {
                guard.remove(path);
            } else {
                *count -= 1;
            }
        }
        None => {}
    }
}

/// Returns `true` if `name` has the exact shape `bulk-<1+_ascii_digits>.sst`
/// generated by Oxigraph's `Db::new_sst_file()`.
///
/// Rejects committed numeric RocksDB table files (`000123.sst`), non-digit
/// names (`bulk-keep.sst`), and empty middle segments (`bulk-.sst`).
fn is_orphan_bulk_sst_name(name: &str) -> bool {
    if let Some(mid) = name
        .strip_prefix("bulk-")
        .and_then(|s| s.strip_suffix(".sst"))
    {
        !mid.is_empty() && mid.bytes().all(|b| b.is_ascii_digit())
    } else {
        false
    }
}

/// Best-effort sweep removing `SIGKILL`- or mid-write-orphaned
/// `bulk-<digits>.sst` regular files directly inside `dir`.
///
/// Uses `entry.file_type()` (which inspects directory entry / `lstat` metadata
/// without following symlinks) so symlinks and subdirectories are never
/// traversed or unlinked.
#[allow(dead_code)]
pub(crate) fn cleanup_orphan_bulk_ssts(dir: &Path) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        if !entry.file_type().is_ok_and(|ft| ft.is_file()) {
            continue;
        }
        let file_name = entry.file_name();
        if let Some(name) = file_name.to_str()
            && is_orphan_bulk_sst_name(name)
        {
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

/// Matches Win32 file-sharing / lock-violation error codes
/// (`ERROR_SHARING_VIOLATION = 32`, `ERROR_LOCK_VIOLATION = 33`).
fn is_lock_held_os_err(raw_os_err: Option<i32>) -> bool {
    #[cfg(windows)]
    {
        matches!(raw_os_err, Some(32 | 33))
    }
    #[cfg(not(windows))]
    {
        let _ = raw_os_err;
        false
    }
}

/// Matches platform OS out-of-disk-space codes (`ENOSPC = 28` on Linux and
/// macOS; `ERROR_HANDLE_DISK_FULL = 39` and `ERROR_DISK_FULL = 112` on
/// Windows).
fn is_disk_full_os_err(raw_os_err: Option<i32>) -> bool {
    #[cfg(any(target_os = "linux", target_os = "macos"))]
    {
        raw_os_err == Some(28)
    }
    #[cfg(windows)]
    {
        matches!(raw_os_err, Some(39 | 112))
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos", windows)))]
    {
        let _ = raw_os_err;
        false
    }
}

/// Matches platform OS file-descriptor exhaustion codes (`ENFILE = 23` and
/// `EMFILE = 24` on Linux and macOS; `ERROR_TOO_MANY_OPEN_FILES = 4` on
/// Windows).
fn is_too_many_files_os_err(raw_os_err: Option<i32>) -> bool {
    #[cfg(any(target_os = "linux", target_os = "macos"))]
    {
        matches!(raw_os_err, Some(23 | 24))
    }
    #[cfg(windows)]
    {
        raw_os_err == Some(4)
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos", windows)))]
    {
        let _ = raw_os_err;
        false
    }
}

/// Matches Win32 write-protected volume code (`ERROR_WRITE_PROTECT = 19`).
fn is_read_only_fs_os_err(raw_os_err: Option<i32>) -> bool {
    #[cfg(windows)]
    {
        raw_os_err == Some(19)
    }
    #[cfg(not(windows))]
    {
        let _ = raw_os_err;
        false
    }
}

/// Core 10-tier precedence classifier mapping `(io::ErrorKind, raw_os_error,
/// message, is_corruption)` into `(-20..-29, static_redacted_message)`.
///
/// The raw `msg` is inspected purely in Rust memory and discarded so raw host
/// directory paths embedded by RocksDB or OS error formatters never cross FFI.
fn classify_raw(
    io_kind: Option<io::ErrorKind>,
    raw_os_err: Option<i32>,
    msg: &str,
    is_corruption: bool,
) -> (i32, &'static str) {
    // 1. Version skew (-27 incompatibleVersion): checked BEFORE generic
    //    `StorageError::Corruption` because Oxigraph reports `oxversion`
    //    mismatches using `CorruptionError`.
    if msg.contains("too recent version")
        || msg.contains("outdated encoding version")
        || msg.contains("upgrade read-only Oxigraph")
        || msg.contains("enable the rdf-12 Cargo feature")
    {
        return (
            -27,
            "On-disk Oxigraph store format version is incompatible with this engine build.",
        );
    }

    // 2. Missing directory or RocksDB manifest (-22 notFound): checked BEFORE
    //    `Corruption` because opening an empty/uninitialized directory via
    //    `open_read_only` produces `"CURRENT file does not exist"`.
    if io_kind == Some(io::ErrorKind::NotFound)
        || msg.contains("CURRENT file does not exist")
        || msg.contains("No such file or directory")
        || msg.contains("The system cannot find the")
        || msg.starts_with("NotFound:")
    {
        return (-22, "Target storage directory or file was not found.");
    }

    // 3. Lock contention (-20 lockHeld): POSIX `fcntl` / RocksDB `LOCK`
    //    messages and Windows `LockFileEx` sharing violations.
    if io_kind == Some(io::ErrorKind::WouldBlock)
        || is_lock_held_os_err(raw_os_err)
        || msg.contains("While lock file")
        || msg.contains("Failed to lock file")
        || msg.contains("Failed to create lock file")
        || msg.contains("Failed to open lock file")
        || msg.contains("being used by another process")
        || msg.contains("lock hold by current process")
        || msg.contains("Failed to acquire lock")
    {
        return (
            -20,
            "Storage directory lock is already held by an active store handle or process.",
        );
    }

    // 4. Existing target (-21 alreadyExists): e.g. `Store::backup` when target
    //    directory already exists.
    if io_kind == Some(io::ErrorKind::AlreadyExists)
        || msg.contains("Directory exists")
        || msg.contains("already exists")
        || msg.contains("File exists")
    {
        return (-21, "Target storage directory or file already exists.");
    }

    // 5. Permission denied (-23 permissionDenied)
    if io_kind == Some(io::ErrorKind::PermissionDenied)
        || msg.contains("Permission denied")
        || msg.contains("Access is denied")
    {
        return (-23, "Insufficient OS permissions for storage operation.");
    }

    // 6. Disk full (-24 diskFull)
    if io_kind == Some(io::ErrorKind::StorageFull)
        || is_disk_full_os_err(raw_os_err)
        || msg.contains("No space left on device")
        || msg.contains("not enough space on the disk")
    {
        return (
            -24,
            "Insufficient free disk space on target storage volume.",
        );
    }

    // 7. Too many open files (-25 tooManyOpenFiles)
    if is_too_many_files_os_err(raw_os_err)
        || msg.contains("Too many open files")
        || msg.contains("file descriptors")
    {
        return (
            -25,
            "Open file descriptor limit was exceeded during storage operation.",
        );
    }

    // 8. Read-only filesystem (-26 readOnlyFilesystem)
    if io_kind == Some(io::ErrorKind::ReadOnlyFilesystem)
        || is_read_only_fs_os_err(raw_os_err)
        || msg.contains("Read-only file system")
    {
        return (-26, "Target storage volume is mounted read-only.");
    }

    // 9. Physical corruption (-28 corrupted)
    if is_corruption || msg.starts_with("Corruption:") || msg.starts_with("Column family ") {
        return (
            -28,
            "On-disk Oxigraph storage files or column families are corrupted.",
        );
    }

    // 10. Uncategorized storage/OS I/O fallback (-29 ioError)
    (-29, "Storage I/O operation failed.")
}

/// Classifies an Oxigraph [`StorageError`] into a fixed `-20..-29` status code
/// and a path-free static English description.
pub(crate) fn classify_storage_error(err: &StorageError) -> (i32, &'static str) {
    let msg = err.to_string();
    match err {
        StorageError::Io(io_err) => {
            classify_raw(Some(io_err.kind()), io_err.raw_os_error(), &msg, false)
        }
        StorageError::Corruption(_) => classify_raw(None, None, &msg, true),
        StorageError::Other(boxed) => {
            // Downcast boxed `io::Error` when present so `ErrorKind` and
            // `raw_os_error()` remain available alongside string matching.
            if let Some(io_err) = boxed.downcast_ref::<io::Error>() {
                classify_raw(Some(io_err.kind()), io_err.raw_os_error(), &msg, false)
            } else {
                classify_raw(None, None, &msg, false)
            }
        }
        _ => classify_raw(None, None, &msg, false),
    }
}

/// Classifies a standard library [`io::Error`] into a fixed `-20..-29` status
/// code and a path-free static English description.
#[allow(dead_code)]
pub(crate) fn classify_io_error(err: &io::Error) -> (i32, &'static str) {
    classify_raw(
        Some(err.kind()),
        err.raw_os_error(),
        &err.to_string(),
        false,
    )
}

/// Implementation of [`crate::oxi_store_open`] when compiled with the
/// `rocksdb` Cargo feature enabled.
///
/// # Execution Steps
/// 1. Validates UTF-8 path and `max_open_files >= 48` (`-1`).
/// 2. Creates missing ancestor directories (`create_dir_all`) and resolves
///    symlinks via `std::fs::canonicalize`.
/// 3. Atomically checks and inserts [`OpenMode::ReadWrite`] in [`OPEN_PATHS`]
///    (`-20` `lockHeld` if already open in-process).
/// 4. Opens RocksDB via `Store::open_with_options` (rolling back the
///    [`OPEN_PATHS`] reservation on failure), sweeps orphaned
///    `bulk-<digits>.sst` files, and writes the boxed [`OxiStoreHandle`] into
///    `*out_handle`.
///
/// # Safety
/// Caller (`lib.rs`) must guarantee `out_handle` and `out_buf` are valid
/// writable pointers and `(path_ptr, path_len)` is valid for borrowing.
#[cfg(feature = "rocksdb")]
pub(crate) unsafe fn open_store(
    path_ptr: *const u8,
    path_len: usize,
    max_open_files: u32,
    out_handle: *mut *mut OxiStoreHandle,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let Ok(path_str) = (unsafe { read_utf8_arg(path_ptr, path_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid storage directory path argument."),
            );
        }
        return -1;
    };
    if path_str.trim().is_empty() || max_open_files < 48 {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid storage open parameters."),
            );
        }
        return -1;
    }

    let path = Path::new(path_str);
    if let Err(err) = std::fs::create_dir_all(path) {
        let (code, msg) = classify_io_error(&err);
        unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
        return code;
    }
    let canonical_path = match std::fs::canonicalize(path) {
        Ok(p) => p,
        Err(err) => {
            let (code, msg) = classify_io_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };

    // Hold `OPEN_PATHS` mutex only for the in-memory HashMap check + insert,
    // releasing `guard` before `Store::open_with_options` performs disk I/O.
    {
        let mut guard = OPEN_PATHS.lock().unwrap_or_else(|e| e.into_inner());
        if guard.contains_key(&canonical_path) {
            drop(guard);
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message(
                        "Storage directory lock is already held by an active store handle or process.",
                    ),
                );
            }
            return -20;
        }
        guard.insert(canonical_path.clone(), OpenMode::ReadWrite);
    }

    let options = StoreOptions::default().with_max_open_files(max_open_files);
    match Store::open_with_options(path, options) {
        Ok(store) => {
            // Safe to sweep orphaned `bulk-<digits>.sst` files now that this
            // handle holds RocksDB's exclusive OS `LOCK` file.
            cleanup_orphan_bulk_ssts(path);
            let handle = Box::into_raw(Box::new(OxiStoreHandle::new(store, Some(canonical_path))));
            unsafe { ptr::write(out_handle, handle) };
            0
        }
        Err(err) => {
            unregister_open_path(&canonical_path);
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Pure-Rust `-8` stub for [`crate::oxi_store_open`] when compiled with
/// `--no-default-features` (`rocksdb: false`).
#[cfg(not(feature = "rocksdb"))]
pub(crate) unsafe fn open_store(
    _path_ptr: *const u8,
    _path_len: usize,
    _max_open_files: u32,
    _out_handle: *mut *mut OxiStoreHandle,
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

/// Implementation of [`crate::oxi_store_open_read_only`] when compiled with
/// the `rocksdb` Cargo feature enabled.
///
/// Unlike [`open_store`], does **not** create missing directories (missing
/// paths fail `canonicalize` with `-22` `notFound`), rejects active in-process
/// [`OpenMode::ReadWrite`] paths with `-20` `lockHeld`, and reference-counts
/// concurrent [`OpenMode::ReadOnly`] handles on the same directory.
///
/// # Safety
/// Caller (`lib.rs`) must guarantee `out_handle` and `out_buf` are valid
/// writable pointers and `(path_ptr, path_len)` is valid for borrowing.
#[cfg(feature = "rocksdb")]
pub(crate) unsafe fn open_read_only_store(
    path_ptr: *const u8,
    path_len: usize,
    out_handle: *mut *mut OxiStoreHandle,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let Ok(path_str) = (unsafe { read_utf8_arg(path_ptr, path_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid storage directory path argument."),
            );
        }
        return -1;
    };
    if path_str.trim().is_empty() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid storage directory path argument."),
            );
        }
        return -1;
    }

    let path = Path::new(path_str);
    let canonical_path = match std::fs::canonicalize(path) {
        Ok(p) => p,
        Err(err) => {
            let (code, msg) = classify_io_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            return code;
        }
    };

    {
        let mut guard = OPEN_PATHS.lock().unwrap_or_else(|e| e.into_inner());
        match guard.get_mut(&canonical_path) {
            Some(OpenMode::ReadWrite) => {
                drop(guard);
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message(
                            "Storage directory lock is already held by an active store handle or process.",
                        ),
                    );
                }
                return -20;
            }
            Some(OpenMode::ReadOnly(count)) => {
                *count += 1;
            }
            None => {
                guard.insert(canonical_path.clone(), OpenMode::ReadOnly(1));
            }
        }
    }

    match Store::open_read_only(path) {
        Ok(store) => {
            let handle = Box::into_raw(Box::new(OxiStoreHandle::new(store, Some(canonical_path))));
            unsafe { ptr::write(out_handle, handle) };
            0
        }
        Err(err) => {
            unregister_open_path(&canonical_path);
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Pure-Rust `-8` stub for [`crate::oxi_store_open_read_only`] when compiled
/// with `--no-default-features` (`rocksdb: false`).
#[cfg(not(feature = "rocksdb"))]
pub(crate) unsafe fn open_read_only_store(
    _path_ptr: *const u8,
    _path_len: usize,
    _out_handle: *mut *mut OxiStoreHandle,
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

/// Implementation of [`crate::oxi_store_backup`] when compiled with `rocksdb`.
///
/// Verifies that the target directory does not resolve to an active open store
/// in [`OPEN_PATHS`] (`-21` `alreadyExists`) before delegating to
/// `Store::backup` (RocksDB `BackupEngine` / checkpoint hard-linking).
///
/// # Safety
/// `out_buf` must be a valid writable pointer and `(path_ptr, path_len)` valid
/// for borrowing.
#[cfg(feature = "rocksdb")]
pub(crate) unsafe fn backup_store(
    store: &Store,
    path_ptr: *const u8,
    path_len: usize,
    out_buf: *mut OxiBuffer,
) -> i32 {
    let Ok(path_str) = (unsafe { read_utf8_arg(path_ptr, path_len) }) else {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid backup target directory path."),
            );
        }
        return -1;
    };
    if path_str.trim().is_empty() {
        unsafe {
            write_out_buffer(
                out_buf,
                OxiBuffer::from_message("Invalid backup target directory path."),
            );
        }
        return -1;
    }

    let path = Path::new(path_str);
    if let Ok(canonical_target) = std::fs::canonicalize(path) {
        let is_active = OPEN_PATHS
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .contains_key(&canonical_target);
        if is_active {
            unsafe {
                write_out_buffer(
                    out_buf,
                    OxiBuffer::from_message("Target storage directory or file already exists."),
                );
            }
            return -21;
        }
    }

    match store.backup(path) {
        Ok(()) => 0,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Pure-Rust `-8` stub for [`crate::oxi_store_backup`].
#[cfg(not(feature = "rocksdb"))]
pub(crate) unsafe fn backup_store(
    _store: &Store,
    _path_ptr: *const u8,
    _path_len: usize,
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

/// Implementation of [`crate::oxi_store_flush`] when compiled with `rocksdb`.
///
/// # Safety
/// `out_buf` must be a valid writable pointer.
#[cfg(feature = "rocksdb")]
pub(crate) unsafe fn flush_store(store: &Store, out_buf: *mut OxiBuffer) -> i32 {
    match store.flush() {
        Ok(()) => 0,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Pure-Rust `-8` stub for [`crate::oxi_store_flush`].
#[cfg(not(feature = "rocksdb"))]
pub(crate) unsafe fn flush_store(_store: &Store, out_buf: *mut OxiBuffer) -> i32 {
    unsafe {
        write_out_buffer(
            out_buf,
            OxiBuffer::from_message("Compiled without RocksDB support."),
        );
    }
    -8
}

/// Implementation of [`crate::oxi_store_optimize`] when compiled with
/// `rocksdb`.
///
/// # Safety
/// `out_buf` must be a valid writable pointer.
#[cfg(feature = "rocksdb")]
pub(crate) unsafe fn optimize_store(store: &Store, out_buf: *mut OxiBuffer) -> i32 {
    match store.optimize() {
        Ok(()) => 0,
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}

/// Pure-Rust `-8` stub for [`crate::oxi_store_optimize`].
#[cfg(not(feature = "rocksdb"))]
pub(crate) unsafe fn optimize_store(_store: &Store, out_buf: *mut OxiBuffer) -> i32 {
    unsafe {
        write_out_buffer(
            out_buf,
            OxiBuffer::from_message("Compiled without RocksDB support."),
        );
    }
    -8
}

/// Counts total quads across all graphs using a read snapshot (`store.len()`),
/// writing the `i64` count into `*out_len` (`0` on success, `-20..-29` on
/// storage failure).
///
/// # Safety
/// `out_len` and `out_buf` must be valid writable pointers.
pub(crate) unsafe fn store_len(store: &Store, out_len: *mut i64, out_buf: *mut OxiBuffer) -> i32 {
    match store.len() {
        Ok(n) => match i64::try_from(n) {
            Ok(v) => {
                unsafe { ptr::write(out_len, v) };
                0
            }
            Err(_) => {
                unsafe {
                    write_out_buffer(
                        out_buf,
                        OxiBuffer::from_message("Store quad count overflowed i64."),
                    );
                }
                -3
            }
        },
        Err(err) => {
            let (code, msg) = classify_storage_error(&err);
            unsafe { write_out_buffer(out_buf, OxiBuffer::from_message(msg)) };
            code
        }
    }
}
