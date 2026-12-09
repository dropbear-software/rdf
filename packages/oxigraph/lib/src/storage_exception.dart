import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;
import 'package:sparql/sparql.dart'
    show GraphStore, SparqlEngineException, SparqlException;

import 'oxigraph_store.dart';

/// Categorized reason why an [OxigraphStore] operation threw an
/// [OxigraphStoreStateError].
enum OxigraphStoreStateReason {
  /// The [OxigraphStore] has already been closed (or was closed while the
  /// operation was queued or executing).
  closed,

  /// A mutation or maintenance method was called on a store opened via
  /// [OxigraphStore.openReadOnly] (`isReadOnly == true`).
  readOnly,

  /// A RocksDB-only operation ([OxigraphStore.backup], [OxigraphStore.flush],
  /// [OxigraphStore.optimize], [OxigraphStore.bulkLoadFile], or
  /// [OxigraphStore.bulkLoadGraphFile]) was called on an in-memory store
  /// created via [OxigraphStore.memory] (`isPersistent == false`).
  notPersistent,
}

/// Typed [StateError] thrown when an [OxigraphStore] operation violates the
/// store's lifecycle or persistence mode ([reason]).
///
/// Subclasses [StateError] so callers and HTTP handlers catching `on StateError`
/// continue to handle store lifecycle errors while inspecting [reason] to
/// distinguish [OxigraphStoreStateReason.closed],
/// [OxigraphStoreStateReason.readOnly], and
/// [OxigraphStoreStateReason.notPersistent].
final class OxigraphStoreStateError extends StateError {
  /// Specific lifecycle or persistence mode violation that triggered this
  /// [StateError].
  final OxigraphStoreStateReason reason;

  /// Creates an [OxigraphStoreStateError] with [reason] and human-readable
  /// [message].
  OxigraphStoreStateError(this.reason, super.message);
}

/// Categorized storage and filesystem failure modes surfaced by
/// [OxigraphStore].
enum OxigraphStorageErrorCategory {
  /// RocksDB `LOCK` file is held by another process, or the canonical path is
  /// already open in conflicting read/write mode within this process.
  lockHeld,

  /// Target directory (such as [OxigraphStore.backup]) already exists.
  alreadyExists,

  /// Database directory (on [OxigraphStore.openReadOnly]) or input/parent path
  /// does not exist.
  notFound,

  /// Insufficient OS permissions to open, create, or write the target path.
  permissionDenied,

  /// Underlying volume ran out of free disk space (`ENOSPC` / `StorageFull`).
  diskFull,

  /// Process or OS open-file-descriptor limit was exceeded (`EMFILE` /
  /// `ENFILE`).
  tooManyOpenFiles,

  /// Target volume is mounted read-only (`EROFS` / `ReadOnlyFilesystem`).
  readOnlyFilesystem,

  /// On-disk Oxigraph `oxversion` is newer than `0.5.13`, requires read-write
  /// migration before [OxigraphStore.openReadOnly], or uses an unsupported
  /// legacy encoding.
  incompatibleVersion,

  /// Physical RocksDB SSTable, MANIFEST, WAL, or column-family corruption.
  corrupted,

  /// Uncategorized OS or RocksDB storage I/O failure.
  ioError,
}

/// Exception thrown when an [OxigraphStore] storage lifecycle, maintenance,
/// file I/O, query, update, or [GraphStore] operation encounters a storage or
/// filesystem failure.
///
/// Implements [SparqlException] while remaining distinct from
/// [SparqlEngineException]. All fields are sanitized and scrubbed of raw host
/// filesystem paths and URL credentials/query parameters.
final class OxigraphStorageException implements SparqlException {
  /// Sanitized operation name (e.g., `'open'`, `'backup'`, `'query'`).
  final String operation;

  /// Categorized storage or filesystem failure kind.
  final OxigraphStorageErrorCategory category;

  @override
  final String redactedTarget;

  @override
  final String message;

  /// Creates a sanitized, path- and credential-scrubbed
  /// [OxigraphStorageException].
  OxigraphStorageException({
    required String operation,
    required this.category,
    required String message,
    String target = 'oxigraph://disk',
  }) : operation = formatDiagnosticExcerpt(operation, maxCodeUnits: 120),
       redactedTarget = formatDiagnosticExcerpt(
         _stripUrlQueryAndFragment(target),
         maxCodeUnits: 512,
       ),
       message = formatDiagnosticExcerpt(
         _stripQueriesFromEmbeddedHttpUrls(message),
         maxCodeUnits: 512,
       );

  @override
  String toString() => 'OxigraphStorageException(${category.name}): $message';
}

/// Maps negative Rust storage status codes (`-20..-29`, plus `-4` native panics
/// on lifecycle/maintenance/I/O entry points) to [OxigraphStorageException].
OxigraphStorageException storageExceptionFromStatus(
  int status, {
  required String operation,
  required String target,
  required String fallbackDetail,
}) {
  final (category, defaultDetail) = switch (status) {
    -20 => (
      OxigraphStorageErrorCategory.lockHeld,
      'Storage directory lock is already held by an active store handle or process.',
    ),
    -21 => (
      OxigraphStorageErrorCategory.alreadyExists,
      'Target storage directory or file already exists.',
    ),
    -22 => (
      OxigraphStorageErrorCategory.notFound,
      'Target storage directory or file was not found.',
    ),
    -23 => (
      OxigraphStorageErrorCategory.permissionDenied,
      'Insufficient OS permissions for storage operation.',
    ),
    -24 => (
      OxigraphStorageErrorCategory.diskFull,
      'Insufficient free disk space on target storage volume.',
    ),
    -25 => (
      OxigraphStorageErrorCategory.tooManyOpenFiles,
      'Open file descriptor limit was exceeded during storage operation.',
    ),
    -26 => (
      OxigraphStorageErrorCategory.readOnlyFilesystem,
      'Target storage volume is mounted read-only.',
    ),
    -27 => (
      OxigraphStorageErrorCategory.incompatibleVersion,
      'On-disk Oxigraph store format version is incompatible with this engine build.',
    ),
    -28 => (
      OxigraphStorageErrorCategory.corrupted,
      'On-disk Oxigraph storage files or column families are corrupted.',
    ),
    _ => (
      OxigraphStorageErrorCategory.ioError,
      'Storage I/O operation failed.',
    ),
  };
  final detail = fallbackDetail.isEmpty ? defaultDetail : fallbackDetail;
  final cleanTarget = formatDiagnosticExcerpt(
    _stripUrlQueryAndFragment(target),
    maxCodeUnits: 512,
  );
  final cleanOp = formatDiagnosticExcerpt(operation, maxCodeUnits: 120);
  return OxigraphStorageException(
    operation: cleanOp,
    category: category,
    target: cleanTarget,
    message: 'Storage error during $cleanOp on $cleanTarget: $detail',
  );
}

String _stripUrlQueryAndFragment(String input) {
  for (var i = 0; i < input.length; i++) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x3F || cu == 0x23) {
      return input.substring(0, i);
    }
  }
  return input;
}

String _stripQueriesFromEmbeddedHttpUrls(String text) {
  if (!text.contains('?') && !text.contains('#')) {
    return text;
  }
  final buf = StringBuffer();
  final len = text.length;
  var i = 0;
  while (i < len) {
    final schemeLen = _matchHttpSchemeAt(text, i, len);
    if (schemeLen == 0) {
      buf.writeCharCode(text.codeUnitAt(i));
      i++;
      continue;
    }
    final urlEnd = i + schemeLen;
    buf.write(text.substring(i, urlEnd));
    i = urlEnd;
    while (i < len && !_isUrlTokenTerminator(text.codeUnitAt(i))) {
      final cu = text.codeUnitAt(i);
      if (cu == 0x3F || cu == 0x23) {
        while (i < len && !_isUrlTokenTerminator(text.codeUnitAt(i))) {
          i++;
        }
        break;
      }
      buf.writeCharCode(cu);
      i++;
    }
  }
  return buf.toString();
}

int _matchHttpSchemeAt(String s, int pos, int len) {
  if (pos + 7 > len) {
    return 0;
  }
  if ((s.codeUnitAt(pos) | 0x20) != 0x68 ||
      (s.codeUnitAt(pos + 1) | 0x20) != 0x74 ||
      (s.codeUnitAt(pos + 2) | 0x20) != 0x74 ||
      (s.codeUnitAt(pos + 3) | 0x20) != 0x70) {
    return 0;
  }
  var idx = pos + 4;
  if ((s.codeUnitAt(idx) | 0x20) == 0x73) {
    idx++;
    if (idx + 3 > len) {
      return 0;
    }
  }
  if (s.codeUnitAt(idx) == 0x3A &&
      s.codeUnitAt(idx + 1) == 0x2F &&
      s.codeUnitAt(idx + 2) == 0x2F) {
    return (idx + 3) - pos;
  }
  return 0;
}

bool _isUrlTokenTerminator(int cu) =>
    cu <= 0x20 ||
    cu == 0x22 ||
    cu == 0x27 ||
    cu == 0x29 ||
    cu == 0x3C ||
    cu == 0x3E ||
    cu == 0x5D;
