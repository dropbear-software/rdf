import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show calloc;
import 'package:iri/iri.dart';
import 'package:rdf_dart/ntriples.dart' show ntriples;
import 'package:rdf_dart/rdf_dart.dart'
    show Graph, InMemoryGraph, Triple, UnmodifiableGraphView;
import 'package:sparql/results_json.dart' show sparqlJsonResults;
import 'package:sparql/sparql.dart';

import 'ffi/bindings.dart';
import 'permit_coordinator.dart';
import 'storage_exception.dart';

// ---------------------------------------------------------------------------
// Maintainer Architecture Overview: Dart <-> Worker Isolate <-> Rust FFI
// ---------------------------------------------------------------------------
//
// `StoreKernel` concentrates all `dart:ffi` pointer lifetimes, worker-isolate
// dispatching, cooperative cancellation tokens, and C status-code translation
// in one module so `OxigraphStore` stays purely focused on public API contracts.
// Keep these five invariants intact whenever modifying this file:
//
// 1. Native Handle Ownership, `_inFlight` Draining & Worker-Isolate Shutdown:
//    - `_handle` points to a Rust-allocated `OxiStoreHandle` (`Box::into_raw`).
//    - `StoreKernel` implements `Finalizable` and attaches `_storeFinalizer`
//      (`oxi_store_free`) as a backup GC safety net if an `OxigraphStore` is
//      dropped without calling `await store.close()`.
//    - Explicit `close()` sets `_isClosed = true`, closes `_permits` (rejecting
//      queued waiters), cancels all `_activeTokens`, awaits `_inFlight == 0`
//      so every worker isolate exits FFI, detaches `_storeFinalizer`, and runs
//      `oxi_store_free` on a worker isolate (`_spawnFreeIsolate`) so RocksDB
//      background thread joins never block Dart's main event loop or GC.
//
// 2. Synchronous Post-`await` State & Deadline Re-Verification:
//    - In Dart, execution can interleave across every `await` suspension point.
//    - Immediately after `await _permits.acquire(...)` resumes in
//      `runWithPermit`, we synchronously re-check `_isClosed` AND verify that
//      `remaining = timeout - stopwatch.elapsed > Duration.zero` BEFORE
//      touching `_handle.address` or spawning an isolate.
//
// 3. Permit & Handle Ownership Tied to Worker Completion (`whenComplete`):
//    - Both `_permits.release(mode)` and `_decrementInFlight()` run inside
//      `isolateFuture.whenComplete(...)` (never inside a timeout `Timer`
//      callback).
//    - For non-preemptible operations (`cancellable: false`: `length`,
//      `backup`, `flush`, `optimize`, `gspHead`), a caller timeout rejects the
//      caller's `raceCompleter` immediately while the background worker isolate
//      retains its permit and `_inFlight` count until native C++/Rust work
//      actually finishes — preventing concurrent writers or premature
//      `oxi_store_free` use-after-free.
//    - Similarly, if `_openOnWorker` times out while RocksDB is still opening,
//      a late worker success immediately dispatches `_spawnFreeIsolate` so
//      neither `OxiStoreHandle` nor `OPEN_PATHS` leaks.
//
// 4. Avoiding Illegal `Finalizable` Closure Captures Across `Isolate.run`:
//    - Dart VM closures compile a single shared `Context` frame per lexical
//      scope. If `Isolate.run(() => ...)` were written directly inside an
//      instance method of `Finalizable` `StoreKernel`, the closure context
//      would capture `this`, causing `Isolate.run` to throw `ArgumentError:
//      Illegal argument in isolate message: object is a Finalizable`.
//    - Therefore, `StoreKernel` extracts `_handle.address` (a plain 64-bit
//      `int`) and delegates to top-level `_spawn*Isolate(...)` functions below
//      that have zero lexical access to `this`.
//
// 5. Cancellation Token & Dual-Heap Buffer Lifetimes:
//    - Each `cancellable: true` call allocates an `OxiCancelToken` on the main
//      isolate, registers it in `_activeTokens`, passes `tokenPtr.address` to
//      the worker isolate, and frees it via `oxi_cancel_token_free` ONLY inside
//      `isolateFuture.whenComplete(...)` after the worker isolate returns.
//    - Inside worker isolates, `_takeRustBuffer` copies Rust's `Vec<u8>` bytes
//      into a Dart `Uint8List` and frees the Rust heap allocation via
//      `oxi_bytes_free`, while `finally` frees Dart's `calloc` input slices and
//      outer `OxiBuffer` struct shell via `calloc.free`.
// ---------------------------------------------------------------------------

// Backup GC finalizer attached to every live `StoreKernel`.
// Invoked directly on the Dart VM finalizer thread only if an `OxigraphStore`
// becomes unreachable without calling `await store.close()`.
final NativeFinalizer _storeFinalizer = NativeFinalizer(
  Native.addressOf<NativeFunction<Void Function(Pointer<OxiStoreHandle>)>>(
    oxi_store_free,
  ).cast(),
);

/// Domain classification controlling how caught Rust panics (`-4`) map to Dart
/// exceptions across FFI.
enum KernelPanicDomain {
  /// SPARQL (`query`/`update`), `length`, and `GraphStore` evaluation calls:
  /// maps `-4` to [SparqlEvaluationException].
  sparqlOrGsp,

  /// Lifecycle (`open*`), RocksDB maintenance (`backup`/`flush`/`optimize`),
  /// and RDF file/byte I/O (`load*`/`bulkLoad*`/`dump*`) calls: maps `-4` to
  /// [OxigraphStorageException] ([OxigraphStorageErrorCategory.ioError]).
  storageOrIo,
}

/// Internal `Finalizable` native handle, cancellation-token registry, worker
/// isolate dispatcher, and FFI status translator for `OxigraphStore`.
///
/// Concentrating `Pointer<OxiStoreHandle>`, `NativeFinalizer`, `_inFlight`
/// reference counting, `_activeTokens`, and top-level `Isolate.run` spawners
/// in one module prevents pointer-lifetime and Dart VM closure-capture bugs.
final class StoreKernel implements Finalizable {
  /// Sanitized diagnostic target (`'oxigraph://memory'`, `'oxigraph://disk'`,
  /// or `?query`-stripped `baseIri`).
  final String redactedTarget;

  /// Maximum serialized byte output allowed per query or byte export (`> 0`).
  final int maxResultBytes;

  /// Maximum triple count allowed per `GraphStore` read or write (`> 0`).
  final int maxGraphTriples;

  /// Maximum quad count allowed per transactional `load*` call (`> 0`).
  final int maxTransactionalQuads;

  final PermitCoordinator _permits;
  final Set<Pointer<OxiCancelToken>> _activeTokens =
      <Pointer<OxiCancelToken>>{};

  Pointer<OxiStoreHandle> _handle;
  int _inFlight = 0;
  Completer<void>? _drainCompleter;
  Future<void>? _closeFuture;
  bool _isClosed = false;

  StoreKernel._(
    this._handle, {
    required this.redactedTarget,
    required this.maxResultBytes,
    required this.maxGraphTriples,
    required this.maxTransactionalQuads,
    required int maxConcurrentQueries,
  }) : _permits = PermitCoordinator(maxConcurrentQueries) {
    _storeFinalizer.attach(this, _handle.cast(), detach: this);
  }

  /// Whether [close] has been initiated on this kernel.
  bool get isClosed => _isClosed;

  /// Creates an in-memory [StoreKernel] synchronously via [oxi_store_new].
  factory StoreKernel.memory({
    required String redactedTarget,
    required int maxResultBytes,
    required int maxGraphTriples,
    required int maxTransactionalQuads,
    required int maxConcurrentQueries,
  }) {
    final handle = oxi_store_new();
    if (handle == nullptr) {
      throw StateError('Failed to initialize in-memory Oxigraph store.');
    }
    return StoreKernel._(
      handle,
      redactedTarget: redactedTarget,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxTransactionalQuads: maxTransactionalQuads,
      maxConcurrentQueries: maxConcurrentQueries,
    );
  }

  /// Opens or creates a persistent RocksDB [StoreKernel] on a worker isolate.
  static Future<StoreKernel> open({
    required String path,
    required int maxOpenFiles,
    required String redactedTarget,
    required int maxResultBytes,
    required int maxGraphTriples,
    required int maxTransactionalQuads,
    required int maxConcurrentQueries,
    required Duration? timeout,
  }) => _openOnWorker(
    operation: 'open',
    redactedTarget: redactedTarget,
    maxResultBytes: maxResultBytes,
    maxGraphTriples: maxGraphTriples,
    maxTransactionalQuads: maxTransactionalQuads,
    maxConcurrentQueries: maxConcurrentQueries,
    timeout: timeout,
    isolateFuture: _spawnOpenIsolate(path, maxOpenFiles),
  );

  /// Opens an existing RocksDB [StoreKernel] in read-only mode on a worker
  /// isolate.
  static Future<StoreKernel> openReadOnly({
    required String path,
    required String redactedTarget,
    required int maxResultBytes,
    required int maxGraphTriples,
    required int maxTransactionalQuads,
    required int maxConcurrentQueries,
    required Duration? timeout,
  }) => _openOnWorker(
    operation: 'openReadOnly',
    redactedTarget: redactedTarget,
    maxResultBytes: maxResultBytes,
    maxGraphTriples: maxGraphTriples,
    maxTransactionalQuads: maxTransactionalQuads,
    maxConcurrentQueries: maxConcurrentQueries,
    timeout: timeout,
    isolateFuture: _spawnOpenReadOnlyIsolate(path),
  );

  static Future<StoreKernel> _openOnWorker({
    required String operation,
    required String redactedTarget,
    required int maxResultBytes,
    required int maxGraphTriples,
    required int maxTransactionalQuads,
    required int maxConcurrentQueries,
    required Duration? timeout,
    required Future<(int, int, String)> isolateFuture,
  }) async {
    final (int status, int handleAddr, String errorMessage) result;
    if (timeout == null) {
      result = await isolateFuture;
    } else {
      var timedOut = false;
      final raceCompleter = Completer<(int, int, String)>();
      final timer = Timer(timeout, () {
        if (!raceCompleter.isCompleted) {
          timedOut = true;
          raceCompleter.completeError(
            SparqlEngineTimeoutException(
              operation: operation,
              timeout: timeout,
              target: redactedTarget,
              cause: 'Timed out waiting for RocksDB store open.',
            ),
          );
        }
      });
      unawaited(
        isolateFuture.then(
          (openResult) {
            timer.cancel();
            final (openStatus, openAddr, _) = openResult;
            if (timedOut) {
              if (openStatus == 0 && openAddr != 0) {
                unawaited(_spawnFreeIsolate(openAddr));
              }
              return;
            }
            if (!raceCompleter.isCompleted) {
              raceCompleter.complete(openResult);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            timer.cancel();
            if (!timedOut && !raceCompleter.isCompleted) {
              raceCompleter.completeError(error, stackTrace);
            }
          },
        ),
      );
      result = await raceCompleter.future;
    }

    final (status, handleAddr, errorMessage) = result;
    if (status == 0 && handleAddr != 0) {
      return StoreKernel._(
        Pointer<OxiStoreHandle>.fromAddress(handleAddr),
        redactedTarget: redactedTarget,
        maxResultBytes: maxResultBytes,
        maxGraphTriples: maxGraphTriples,
        maxTransactionalQuads: maxTransactionalQuads,
        maxConcurrentQueries: maxConcurrentQueries,
      );
    }
    translateStatusForTest(
      operation: operation,
      status: status == 0 ? -29 : status,
      errorMessage: errorMessage,
      targetLabel: redactedTarget,
      maxAllowedBytes: maxResultBytes,
      maxAllowedGraphTriples: maxGraphTriples,
      maxAllowedTransactionalQuads: maxTransactionalQuads,
      timeout: timeout,
      timedOutByDeadline: false,
      panicDomain: KernelPanicDomain.storageOrIo,
    );
  }

  /// Counts total quads across all graphs on a worker isolate.
  Future<int> length({Duration? timeout}) => runWithPermit<int>(
    PermitMode.sharedRead,
    operation: 'length',
    cancellable: false,
    timeout: timeout,
    panicDomain: KernelPanicDomain.sparqlOrGsp,
    spawn: (handleAddr, _) => _spawnLengthIsolate(handleAddr),
  );

  /// Creates a live RocksDB checkpoint backup at [targetDirectoryPath].
  Future<void> backup(String targetDirectoryPath, {Duration? timeout}) =>
      runWithPermit<Null>(
        PermitMode.serializedWrite,
        operation: 'backup',
        cancellable: false,
        timeout: timeout,
        panicDomain: KernelPanicDomain.storageOrIo,
        spawn: (handleAddr, _) =>
            _spawnBackupIsolate(handleAddr, targetDirectoryPath),
      );

  /// Flushes RocksDB memtables and WAL buffers to disk.
  Future<void> flush({Duration? timeout}) => runWithPermit<Null>(
    PermitMode.serializedWrite,
    operation: 'flush',
    cancellable: false,
    timeout: timeout,
    panicDomain: KernelPanicDomain.storageOrIo,
    spawn: (handleAddr, _) => _spawnFlushIsolate(handleAddr),
  );

  /// Compacts all RocksDB column families on a worker isolate.
  Future<void> optimize({Duration? timeout}) => runWithPermit<Null>(
    PermitMode.serializedWrite,
    operation: 'optimize',
    cancellable: false,
    timeout: timeout,
    panicDomain: KernelPanicDomain.storageOrIo,
    spawn: (handleAddr, _) => _spawnOptimizeIsolate(handleAddr),
  );

  /// Executes a W3C SPARQL 1.2 Query on a worker isolate.
  Future<SparqlQueryResult> query({
    required String sparql,
    required String baseIriStr,
    required SparqlQueryDataset? dataset,
    required Duration? timeout,
  }) {
    final maxBytes = maxResultBytes;
    final hasDataset = dataset != null && dataset.isNotEmpty;
    final defaultGraphsJoined = hasDataset
        ? dataset.defaultGraphIris.map((e) => e.value).join('\n')
        : '';
    final namedGraphsJoined = hasDataset
        ? dataset.namedGraphIris.map((e) => e.value).join('\n')
        : '';
    return runWithPermit<SparqlQueryResult>(
      PermitMode.sharedRead,
      operation: 'query',
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.sparqlOrGsp,
      spawn: (handleAddr, tokenAddr) => _spawnQueryIsolate(
        handleAddr,
        sparql,
        baseIriStr,
        hasDataset,
        defaultGraphsJoined,
        namedGraphsJoined,
        maxBytes,
        tokenAddr,
      ),
    );
  }

  /// Executes a transactional W3C SPARQL 1.2 Update on a worker isolate.
  Future<void> update({
    required String sparql,
    required String baseIriStr,
    required SparqlUpdateDataset? dataset,
    required Duration? timeout,
  }) {
    final hasDataset = dataset != null && dataset.isNotEmpty;
    final usingGraphsJoined = hasDataset
        ? dataset.usingGraphIris.map((e) => e.value).join('\n')
        : '';
    final usingNamedGraphsJoined = hasDataset
        ? dataset.usingNamedGraphIris.map((e) => e.value).join('\n')
        : '';
    return runWithPermit<Null>(
      PermitMode.serializedWrite,
      operation: 'update',
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.sparqlOrGsp,
      spawn: (handleAddr, tokenAddr) => _spawnUpdateIsolate(
        handleAddr,
        sparql,
        baseIriStr,
        hasDataset,
        usingGraphsJoined,
        usingNamedGraphsJoined,
        tokenAddr,
      ),
    );
  }

  /// Probes graph existence for [GraphStore.head] on a worker isolate.
  Future<GraphHeadInfo?> gspHead(GspGraphTarget target, {Duration? timeout}) {
    final (isNamed, iriStr) = _splitGspTarget(target);
    return runWithPermit<GraphHeadInfo?>(
      PermitMode.sharedRead,
      operation: 'head',
      cancellable: false,
      timeout: timeout,
      panicDomain: KernelPanicDomain.sparqlOrGsp,
      spawn: (handleAddr, _) =>
          _spawnGspHeadIsolate(handleAddr, isNamed, iriStr),
    );
  }

  /// Reads an unmodifiable snapshot of [target] for [GraphStore.get] on a
  /// worker isolate.
  Future<Graph?> gspGet(GspGraphTarget target, {Duration? timeout}) {
    final (isNamed, iriStr) = _splitGspTarget(target);
    final maxBytes = maxResultBytes;
    final maxTriples = maxGraphTriples;
    return runWithPermit<Graph?>(
      PermitMode.sharedRead,
      operation: 'get',
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.sparqlOrGsp,
      spawn: (handleAddr, tokenAddr) => _spawnGspGetIsolate(
        handleAddr,
        isNamed,
        iriStr,
        maxBytes,
        maxTriples,
        tokenAddr,
      ),
    );
  }

  /// Replaces [target] with [triples] for [GraphStore.put] on a worker isolate.
  Future<GraphWriteOutcome> gspPut(
    GspGraphTarget target,
    List<Triple> triples, {
    Duration? timeout,
  }) {
    final (isNamed, iriStr) = _splitGspTarget(target);
    return runWithPermit<GraphWriteOutcome>(
      PermitMode.serializedWrite,
      operation: 'put',
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.sparqlOrGsp,
      spawn: (handleAddr, tokenAddr) =>
          _spawnGspPutIsolate(handleAddr, isNamed, iriStr, triples, tokenAddr),
    );
  }

  /// Merges [triples] (with blank-node renaming) into [target] for
  /// [GraphStore.merge] on a worker isolate.
  Future<GraphWriteOutcome> gspMerge(
    GspGraphTarget target,
    List<Triple> triples, {
    Duration? timeout,
  }) {
    final (isNamed, iriStr) = _splitGspTarget(target);
    return runWithPermit<GraphWriteOutcome>(
      PermitMode.serializedWrite,
      operation: 'merge',
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.sparqlOrGsp,
      spawn: (handleAddr, tokenAddr) => _spawnGspMergeIsolate(
        handleAddr,
        isNamed,
        iriStr,
        triples,
        tokenAddr,
      ),
    );
  }

  /// Mints a fresh 128-bit named graph IRI under [mintPrefix] containing
  /// [triples] for [GraphStore.create] on a worker isolate.
  Future<Iri> gspCreate(
    String mintPrefix,
    List<Triple> triples, {
    Duration? timeout,
  }) => runWithPermit<Iri>(
    PermitMode.serializedWrite,
    operation: 'create',
    cancellable: true,
    timeout: timeout,
    panicDomain: KernelPanicDomain.sparqlOrGsp,
    spawn: (handleAddr, tokenAddr) =>
        _spawnGspCreateIsolate(handleAddr, mintPrefix, triples, tokenAddr),
  );

  /// Clears or deletes [target] for [GraphStore.delete] on a worker isolate.
  Future<GraphDeleteOutcome> gspDelete(
    GspGraphTarget target, {
    Duration? timeout,
  }) {
    final (isNamed, iriStr) = _splitGspTarget(target);
    return runWithPermit<GraphDeleteOutcome>(
      PermitMode.serializedWrite,
      operation: 'delete',
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.sparqlOrGsp,
      spawn: (handleAddr, tokenAddr) =>
          _spawnGspDeleteIsolate(handleAddr, isNamed, iriStr, tokenAddr),
    );
  }

  /// Transactional MVCC RDF 1.2 load from frozen [payload] bytes.
  Future<void> loadBytes({
    required String operation,
    required int formatCode,
    required TransferableTypedData payload,
    required String baseIriStr,
    required GspGraphTarget? target,
    required Duration? timeout,
  }) {
    final (isNamedTarget, targetIriStr) = target == null
        ? (false, '')
        : _splitGspTarget(target);
    final maxQuads = maxTransactionalQuads;
    return runWithPermit<Null>(
      PermitMode.serializedWrite,
      operation: operation,
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.storageOrIo,
      spawn: (handleAddr, tokenAddr) => _spawnLoadBytesIsolate(
        handleAddr,
        formatCode,
        payload,
        baseIriStr,
        isNamedTarget,
        targetIriStr,
        maxQuads,
        tokenAddr,
      ),
    );
  }

  /// Transactional MVCC RDF 1.2 load streamed from [path].
  Future<void> loadFile({
    required String operation,
    required int formatCode,
    required String path,
    required String baseIriStr,
    required GspGraphTarget? target,
    required Duration? timeout,
  }) {
    final (isNamedTarget, targetIriStr) = target == null
        ? (false, '')
        : _splitGspTarget(target);
    final maxQuads = maxTransactionalQuads;
    return runWithPermit<Null>(
      PermitMode.serializedWrite,
      operation: operation,
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.storageOrIo,
      spawn: (handleAddr, tokenAddr) => _spawnLoadFileIsolate(
        handleAddr,
        formatCode,
        path,
        baseIriStr,
        isNamedTarget,
        targetIriStr,
        maxQuads,
        tokenAddr,
      ),
    );
  }

  /// Exclusive SST-staged atomic RocksDB bulk load streamed from [path].
  Future<void> bulkLoadFile({
    required String operation,
    required int formatCode,
    required String path,
    required String baseIriStr,
    required GspGraphTarget? target,
    required bool renameBlankNodes,
    required int maxMemoryMegabytes,
    required int numThreads,
    required Duration? timeout,
  }) {
    final (isNamedTarget, targetIriStr) = target == null
        ? (false, '')
        : _splitGspTarget(target);
    return runWithPermit<Null>(
      PermitMode.exclusiveBarrier,
      operation: operation,
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.storageOrIo,
      spawn: (handleAddr, tokenAddr) => _spawnBulkLoadFileIsolate(
        handleAddr,
        formatCode,
        path,
        baseIriStr,
        isNamedTarget,
        targetIriStr,
        renameBlankNodes,
        maxMemoryMegabytes,
        numThreads,
        tokenAddr,
      ),
    );
  }

  /// Exports a stateless snapshot of the dataset or [target] graph as UTF-8
  /// bytes bounded by [maxResultBytes].
  Future<Uint8List> dumpBytes({
    required String operation,
    required int formatCode,
    required GspGraphTarget? target,
    required Duration? timeout,
  }) {
    final hasTarget = target != null;
    final (isNamedTarget, targetIriStr) = target == null
        ? (false, '')
        : _splitGspTarget(target);
    final maxBytes = maxResultBytes;
    return runWithPermit<Uint8List>(
      PermitMode.sharedRead,
      operation: operation,
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.storageOrIo,
      spawn: (handleAddr, tokenAddr) => _spawnDumpBytesIsolate(
        handleAddr,
        formatCode,
        hasTarget,
        isNamedTarget,
        targetIriStr,
        maxBytes,
        tokenAddr,
      ),
    );
  }

  /// Streams a stateless snapshot of the dataset or [target] graph to [path]
  /// with atomic temp-file replacement.
  Future<void> dumpFile({
    required String operation,
    required int formatCode,
    required String path,
    required GspGraphTarget? target,
    required Duration? timeout,
  }) {
    final hasTarget = target != null;
    final (isNamedTarget, targetIriStr) = target == null
        ? (false, '')
        : _splitGspTarget(target);
    return runWithPermit<Null>(
      PermitMode.sharedRead,
      operation: operation,
      cancellable: true,
      timeout: timeout,
      panicDomain: KernelPanicDomain.storageOrIo,
      spawn: (handleAddr, tokenAddr) => _spawnDumpFileIsolate(
        handleAddr,
        formatCode,
        path,
        hasTarget,
        isNamedTarget,
        targetIriStr,
        tokenAddr,
      ),
    );
  }

  static (bool, String) _splitGspTarget(GspGraphTarget target) =>
      switch (target) {
        GspDefaultGraphTarget() => (false, ''),
        GspNamedGraphTarget(:final iri) => (true, iri.value),
      };

  /// Executes a native worker-isolate operation under [mode], enforcing
  /// post-`await` closure and deadline checks and holding both `_inFlight` and
  /// [mode] until the worker isolate exits FFI.
  Future<T> runWithPermit<T>(
    PermitMode mode, {
    required String operation,
    required bool cancellable,
    required Duration? timeout,
    required KernelPanicDomain panicDomain,
    required Future<(int, T?, String)> Function(int handleAddr, int tokenAddr)
    spawn,
  }) async {
    final stopwatch = timeout == null ? null : (Stopwatch()..start());
    await _permits.acquire(
      mode,
      operation: operation,
      target: redactedTarget,
      timeout: timeout,
    );

    if (_isClosed) {
      _permits.release(mode);
      throw OxigraphStoreStateError(
        OxigraphStoreStateReason.closed,
        'OxigraphStore has already been closed.',
      );
    }
    Duration? remaining;
    if (stopwatch != null) {
      remaining = timeout! - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        _permits.release(mode);
        throw SparqlEngineTimeoutException(
          operation: operation,
          timeout: timeout,
          target: redactedTarget,
          cause:
              'Deadline expired immediately after acquiring execution permit.',
        );
      }
    }

    final handleAddr = _handle.address;
    final targetLabel = redactedTarget;
    final maxBytes = maxResultBytes;
    final maxTriples = maxGraphTriples;
    final maxQuads = maxTransactionalQuads;

    if (cancellable) {
      final tokenPtr = oxi_cancel_token_new();
      if (tokenPtr == nullptr) {
        _permits.release(mode);
        if (panicDomain == KernelPanicDomain.storageOrIo) {
          throw OxigraphStorageException(
            operation: operation,
            category: OxigraphStorageErrorCategory.ioError,
            target: targetLabel,
            message: 'Failed to allocate native cancellation token.',
          );
        }
        throw SparqlEvaluationException(
          operation: operation,
          target: targetLabel,
          cause: 'Failed to allocate native cancellation token.',
        );
      }

      _inFlight++;
      _activeTokens.add(tokenPtr);
      var timedOutByDeadline = false;
      Timer? deadlineTimer;
      if (remaining != null) {
        deadlineTimer = Timer(remaining, () {
          timedOutByDeadline = true;
          oxi_cancel_token_cancel(tokenPtr);
        });
      }

      late final Future<(int, T?, String)> isolateFuture;
      try {
        isolateFuture = spawn(handleAddr, tokenPtr.address);
      } catch (_) {
        deadlineTimer?.cancel();
        _activeTokens.remove(tokenPtr);
        oxi_cancel_token_free(tokenPtr);
        _permits.release(mode);
        _decrementInFlight();
        rethrow;
      }

      final (status, decodedResult, errorMessage) = await isolateFuture
          .whenComplete(() {
            deadlineTimer?.cancel();
            _activeTokens.remove(tokenPtr);
            oxi_cancel_token_free(tokenPtr);
            _permits.release(mode);
            _decrementInFlight();
          });

      if (status >= 0) {
        return decodedResult as T;
      }
      translateStatusForTest(
        operation: operation,
        status: status,
        errorMessage: errorMessage,
        targetLabel: targetLabel,
        maxAllowedBytes: maxBytes,
        maxAllowedGraphTriples: maxTriples,
        maxAllowedTransactionalQuads: maxQuads,
        timeout: timeout,
        timedOutByDeadline: timedOutByDeadline,
        panicDomain: panicDomain,
      );
    }

    // Non-cancellable path (`length`, `backup`, `flush`, `optimize`, `gspHead`):
    _inFlight++;
    late final Future<(int, T?, String)> isolateFuture;
    try {
      isolateFuture = spawn(handleAddr, 0);
    } catch (_) {
      _permits.release(mode);
      _decrementInFlight();
      rethrow;
    }

    final trackedFuture = isolateFuture.whenComplete(() {
      _permits.release(mode);
      _decrementInFlight();
    });

    final (int status, T? decodedResult, String errorMessage) result;
    if (remaining == null) {
      result = await trackedFuture;
    } else {
      final raceCompleter = Completer<(int, T?, String)>();
      final deadlineTimer = Timer(remaining, () {
        if (!raceCompleter.isCompleted) {
          raceCompleter.completeError(
            SparqlEngineTimeoutException(
              operation: operation,
              timeout: timeout!,
              target: targetLabel,
              cause: 'Timed out waiting for non-preemptible storage operation.',
            ),
          );
        }
      });
      unawaited(
        trackedFuture.then(
          (value) {
            deadlineTimer.cancel();
            if (!raceCompleter.isCompleted) {
              raceCompleter.complete(value);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            deadlineTimer.cancel();
            if (!raceCompleter.isCompleted) {
              raceCompleter.completeError(error, stackTrace);
            }
          },
        ),
      );
      result = await raceCompleter.future;
    }

    final (status, decodedResult, errorMessage) = result;
    if (status >= 0) {
      return decodedResult as T;
    }
    translateStatusForTest(
      operation: operation,
      status: status,
      errorMessage: errorMessage,
      targetLabel: targetLabel,
      maxAllowedBytes: maxBytes,
      maxAllowedGraphTriples: maxTriples,
      maxAllowedTransactionalQuads: maxQuads,
      timeout: timeout,
      timedOutByDeadline: false,
      panicDomain: panicDomain,
    );
  }

  /// Translates negative C ABI status codes into typed Dart exceptions.
  ///
  /// Exposed within `package:oxigraph` so unit tests can deterministically
  /// verify unreachable-from-public-API status branches (`-8`, `-4`,
  /// `-20..-29`).
  static Never translateStatusForTest({
    required String operation,
    required int status,
    required String errorMessage,
    required String targetLabel,
    required int maxAllowedBytes,
    int maxAllowedGraphTriples = 1000000,
    int maxAllowedTransactionalQuads = 500000,
    required Duration? timeout,
    required bool timedOutByDeadline,
    KernelPanicDomain panicDomain = KernelPanicDomain.sparqlOrGsp,
  }) {
    if (status <= -20 && status >= -29) {
      throw storageExceptionFromStatus(
        status,
        operation: operation,
        target: targetLabel,
        fallbackDetail: errorMessage,
      );
    }
    switch (status) {
      case -1:
        throw ArgumentError(
          errorMessage.isEmpty ? 'Invalid native FFI argument.' : errorMessage,
        );
      case -2:
        throw SparqlSyntaxException(
          operation: operation,
          target: targetLabel,
          cause: errorMessage,
        );
      case -4:
        if (panicDomain == KernelPanicDomain.storageOrIo) {
          throw storageExceptionFromStatus(
            -4,
            operation: operation,
            target: targetLabel,
            fallbackDetail: 'Native Oxigraph panic intercepted across FFI.',
          );
        }
        throw SparqlEvaluationException(
          operation: operation,
          target: targetLabel,
          cause: 'Native Oxigraph panic intercepted across FFI.',
        );
      case -5:
        throw SparqlDatasetConflictException(
          operation: operation,
          target: targetLabel,
          cause: errorMessage,
        );
      case -6:
        if (timedOutByDeadline && timeout != null) {
          throw SparqlEngineTimeoutException(
            operation: operation,
            timeout: timeout,
            target: targetLabel,
            cause: errorMessage.isEmpty
                ? 'Operation cancelled after timeout.'
                : errorMessage,
          );
        }
        throw OxigraphStoreStateError(
          OxigraphStoreStateReason.closed,
          'OxigraphStore was closed while executing $operation.',
        );
      case -7:
        throw SparqlEngineQuotaException(
          limitName: 'maxResultBytes',
          maxAllowed: maxAllowedBytes,
          target: targetLabel,
        );
      case -8:
        throw UnsupportedError(
          errorMessage.isEmpty
              ? 'Compiled without RocksDB support.'
              : errorMessage,
        );
      case -9:
        throw FormatException(
          errorMessage.isEmpty ? 'RDF syntax error.' : errorMessage,
        );
      case -10:
        throw SparqlEngineQuotaException(
          limitName: 'maxGraphTriples',
          maxAllowed: maxAllowedGraphTriples,
          target: targetLabel,
        );
      case -11:
        throw SparqlEngineQuotaException(
          limitName: 'maxTransactionalQuads',
          maxAllowed: maxAllowedTransactionalQuads,
          target: targetLabel,
        );
      default:
        if (panicDomain == KernelPanicDomain.storageOrIo) {
          throw storageExceptionFromStatus(
            -29,
            operation: operation,
            target: targetLabel,
            fallbackDetail: errorMessage,
          );
        }
        throw SparqlEvaluationException(
          operation: operation,
          target: targetLabel,
          cause: errorMessage.isEmpty
              ? 'Internal SPARQL evaluation failure.'
              : errorMessage,
        );
    }
  }

  void _decrementInFlight() {
    _inFlight--;
    if (_inFlight == 0) {
      final drain = _drainCompleter;
      _drainCompleter = null;
      drain?.complete();
    }
  }

  /// Idempotently closes this kernel, rejecting queued waiters, cancelling
  /// active tokens, draining in-flight worker isolates, detaching
  /// `_storeFinalizer`, and freeing the native store handle on a worker
  /// isolate.
  Future<void> close() {
    if (_closeFuture != null) {
      return _closeFuture!;
    }
    _isClosed = true;
    _permits.close();
    for (final tokenPtr in _activeTokens) {
      oxi_cancel_token_cancel(tokenPtr);
    }
    return _closeFuture = _performClose();
  }

  Future<void> _performClose() async {
    while (_inFlight > 0) {
      final completer = Completer<void>();
      _drainCompleter = completer;
      await completer.future;
    }
    final ptr = _handle;
    if (ptr != nullptr) {
      final ptrAddr = ptr.address;
      _handle = nullptr;
      _storeFinalizer.detach(this);
      await _spawnFreeIsolate(ptrAddr);
    }
  }
}

// ---------------------------------------------------------------------------
// Top-Level Worker-Isolate Spawners & C-Heap / Rust-Buffer Marshaling Helpers
// ---------------------------------------------------------------------------
//
// IMPORTANT: Keep all `Isolate.run(...)` calls in top-level functions outside
// `StoreKernel` so Dart VM closure contexts never capture `Finalizable` `this`.
// ---------------------------------------------------------------------------

const String _hexDigits = '0123456789abcdef';

// Batches `ntriples.encoder` string chunks in 32 KiB UTF-16 buffers before
// streaming them through `utf8.encoder` into a `BytesBuilder`, avoiding
// materializing one monolithic multi-megabyte Dart `String` when serializing
// large `Graph` payloads for `GraphStore.put` / `merge` / `create`.
final class _ChunkedUtf8StringSink implements StringSink {
  final StringConversionSink _utf8Sink;
  final StringBuffer _batch = StringBuffer();

  _ChunkedUtf8StringSink(this._utf8Sink);

  void _flushIfNeeded() {
    if (_batch.length >= 32768) {
      _utf8Sink.add(_batch.toString());
      _batch.clear();
    }
  }

  @override
  void write(Object? object) {
    _batch.write(object);
    _flushIfNeeded();
  }

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {
    _batch.writeAll(objects, separator);
    _flushIfNeeded();
  }

  @override
  void writeCharCode(int charCode) {
    _batch.writeCharCode(charCode);
    _flushIfNeeded();
  }

  @override
  void writeln([Object? object = '']) {
    _batch.writeln(object);
    _flushIfNeeded();
  }

  void close() {
    if (_batch.isNotEmpty) {
      _utf8Sink.add(_batch.toString());
      _batch.clear();
    }
    _utf8Sink.close();
  }
}

Uint8List _encodeTriplesUtf8(List<Triple> triples) {
  if (triples.isEmpty) {
    return Uint8List(0);
  }
  final builder = BytesBuilder(copy: false);
  final utf8Sink = utf8.encoder.startChunkedConversion(
    ByteConversionSink.withCallback(builder.add),
  );
  final sink = _ChunkedUtf8StringSink(utf8Sink);
  ntriples.encoder.encodeTo(triples, sink);
  sink.close();
  return builder.takeBytes();
}

Random _createCsprng() {
  try {
    return Random.secure();
  } on UnsupportedError {
    return Random();
  }
}

String _randomHex32(Random rng) {
  final buf = StringBuffer();
  for (var i = 0; i < 16; i++) {
    final byte = rng.nextInt(256);
    buf
      ..writeCharCode(_hexDigits.codeUnitAt(byte >> 4))
      ..writeCharCode(_hexDigits.codeUnitAt(byte & 0x0F));
  }
  return buf.toString();
}

Future<void> _spawnFreeIsolate(int handleAddr) =>
    Isolate.run(() => _executeFreeIsolate(handleAddr));

Future<(int, int, String)> _spawnOpenIsolate(String path, int maxOpenFiles) =>
    Isolate.run(() => _executeOpenIsolate(path, maxOpenFiles));

Future<(int, int, String)> _spawnOpenReadOnlyIsolate(String path) =>
    Isolate.run(() => _executeOpenReadOnlyIsolate(path));

Future<(int, Null, String)> _spawnBackupIsolate(
  int handleAddr,
  String targetDirectoryPath,
) => Isolate.run(() => _executeBackupIsolate(handleAddr, targetDirectoryPath));

Future<(int, Null, String)> _spawnFlushIsolate(int handleAddr) =>
    Isolate.run(() => _executeFlushIsolate(handleAddr));

Future<(int, Null, String)> _spawnOptimizeIsolate(int handleAddr) =>
    Isolate.run(() => _executeOptimizeIsolate(handleAddr));

Future<(int, int?, String)> _spawnLengthIsolate(int handleAddr) =>
    Isolate.run(() => _executeLengthIsolate(handleAddr));

Future<(int, SparqlQueryResult?, String)> _spawnQueryIsolate(
  int handleAddr,
  String sparql,
  String baseStr,
  bool hasDataset,
  String defaultGraphsJoined,
  String namedGraphsJoined,
  int maxBytes,
  int tokenAddr,
) => Isolate.run(
  () => _executeQueryIsolate(
    handleAddr,
    sparql,
    baseStr,
    hasDataset,
    defaultGraphsJoined,
    namedGraphsJoined,
    maxBytes,
    tokenAddr,
  ),
);

Future<(int, Null, String)> _spawnUpdateIsolate(
  int handleAddr,
  String sparql,
  String baseStr,
  bool hasDataset,
  String usingGraphsJoined,
  String usingNamedGraphsJoined,
  int tokenAddr,
) => Isolate.run(
  () => _executeUpdateIsolate(
    handleAddr,
    sparql,
    baseStr,
    hasDataset,
    usingGraphsJoined,
    usingNamedGraphsJoined,
    tokenAddr,
  ),
);

Future<(int, GraphHeadInfo?, String)> _spawnGspHeadIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
) => Isolate.run(() => _executeGspHeadIsolate(handleAddr, isNamed, iriStr));

Future<(int, Graph?, String)> _spawnGspGetIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
  int maxBytes,
  int maxTriples,
  int tokenAddr,
) => Isolate.run(
  () => _executeGspGetIsolate(
    handleAddr,
    isNamed,
    iriStr,
    maxBytes,
    maxTriples,
    tokenAddr,
  ),
);

Future<(int, GraphWriteOutcome?, String)> _spawnGspPutIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
  List<Triple> triples,
  int tokenAddr,
) => Isolate.run(
  () => _executeGspPutIsolate(handleAddr, isNamed, iriStr, triples, tokenAddr),
);

Future<(int, GraphWriteOutcome?, String)> _spawnGspMergeIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
  List<Triple> triples,
  int tokenAddr,
) => Isolate.run(
  () =>
      _executeGspMergeIsolate(handleAddr, isNamed, iriStr, triples, tokenAddr),
);

Future<(int, Iri?, String)> _spawnGspCreateIsolate(
  int handleAddr,
  String mintPrefix,
  List<Triple> triples,
  int tokenAddr,
) => Isolate.run(
  () => _executeGspCreateIsolate(handleAddr, mintPrefix, triples, tokenAddr),
);

Future<(int, GraphDeleteOutcome?, String)> _spawnGspDeleteIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
  int tokenAddr,
) => Isolate.run(
  () => _executeGspDeleteIsolate(handleAddr, isNamed, iriStr, tokenAddr),
);

Future<(int, Null, String)> _spawnLoadBytesIsolate(
  int handleAddr,
  int formatCode,
  TransferableTypedData payload,
  String baseIriStr,
  bool isNamedTarget,
  String targetIriStr,
  int maxQuads,
  int tokenAddr,
) => Isolate.run(
  () => _executeLoadBytesIsolate(
    handleAddr,
    formatCode,
    payload,
    baseIriStr,
    isNamedTarget,
    targetIriStr,
    maxQuads,
    tokenAddr,
  ),
);

Future<(int, Null, String)> _spawnLoadFileIsolate(
  int handleAddr,
  int formatCode,
  String path,
  String baseIriStr,
  bool isNamedTarget,
  String targetIriStr,
  int maxQuads,
  int tokenAddr,
) => Isolate.run(
  () => _executeLoadFileIsolate(
    handleAddr,
    formatCode,
    path,
    baseIriStr,
    isNamedTarget,
    targetIriStr,
    maxQuads,
    tokenAddr,
  ),
);

Future<(int, Null, String)> _spawnBulkLoadFileIsolate(
  int handleAddr,
  int formatCode,
  String path,
  String baseIriStr,
  bool isNamedTarget,
  String targetIriStr,
  bool renameBlankNodes,
  int maxMemoryMegabytes,
  int numThreads,
  int tokenAddr,
) => Isolate.run(
  () => _executeBulkLoadFileIsolate(
    handleAddr,
    formatCode,
    path,
    baseIriStr,
    isNamedTarget,
    targetIriStr,
    renameBlankNodes,
    maxMemoryMegabytes,
    numThreads,
    tokenAddr,
  ),
);

Future<(int, Uint8List?, String)> _spawnDumpBytesIsolate(
  int handleAddr,
  int formatCode,
  bool hasTarget,
  bool isNamedTarget,
  String targetIriStr,
  int maxBytes,
  int tokenAddr,
) => Isolate.run(
  () => _executeDumpBytesIsolate(
    handleAddr,
    formatCode,
    hasTarget,
    isNamedTarget,
    targetIriStr,
    maxBytes,
    tokenAddr,
  ),
);

Future<(int, Null, String)> _spawnDumpFileIsolate(
  int handleAddr,
  int formatCode,
  String path,
  bool hasTarget,
  bool isNamedTarget,
  String targetIriStr,
  int tokenAddr,
) => Isolate.run(
  () => _executeDumpFileIsolate(
    handleAddr,
    formatCode,
    path,
    hasTarget,
    isNamedTarget,
    targetIriStr,
    tokenAddr,
  ),
);

void _executeFreeIsolate(int handleAddr) {
  oxi_store_free(Pointer<OxiStoreHandle>.fromAddress(handleAddr));
}

(int, int, String) _executeOpenIsolate(String path, int maxOpenFiles) {
  final (pathPtr, pathLen) = _allocUtf8Slice(path);
  final outHandle = calloc<Pointer<OxiStoreHandle>>();
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_open(
      pathPtr,
      pathLen,
      maxOpenFiles,
      outHandle,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, outHandle.value.address, '');
    }
    return (status, 0, utf8.decode(payload, allowMalformed: true));
  } finally {
    _freeSlice(pathPtr);
    calloc.free(outHandle);
    calloc.free(outBuf);
  }
}

(int, int, String) _executeOpenReadOnlyIsolate(String path) {
  final (pathPtr, pathLen) = _allocUtf8Slice(path);
  final outHandle = calloc<Pointer<OxiStoreHandle>>();
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_open_read_only(
      pathPtr,
      pathLen,
      outHandle,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, outHandle.value.address, '');
    }
    return (status, 0, utf8.decode(payload, allowMalformed: true));
  } finally {
    _freeSlice(pathPtr);
    calloc.free(outHandle);
    calloc.free(outBuf);
  }
}

(int, Null, String) _executeBackupIsolate(
  int handleAddr,
  String targetDirectoryPath,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final (pathPtr, pathLen) = _allocUtf8Slice(targetDirectoryPath);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_backup(handle, pathPtr, pathLen, outBuf);
    final payload = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, null, '');
    }
    return (status, null, utf8.decode(payload, allowMalformed: true));
  } finally {
    _freeSlice(pathPtr);
    calloc.free(outBuf);
  }
}

(int, Null, String) _executeFlushIsolate(int handleAddr) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_flush(handle, outBuf);
    final payload = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, null, '');
    }
    return (status, null, utf8.decode(payload, allowMalformed: true));
  } finally {
    calloc.free(outBuf);
  }
}

(int, Null, String) _executeOptimizeIsolate(int handleAddr) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_optimize(handle, outBuf);
    final payload = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, null, '');
    }
    return (status, null, utf8.decode(payload, allowMalformed: true));
  } finally {
    calloc.free(outBuf);
  }
}

(int, int?, String) _executeLengthIsolate(int handleAddr) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final outLen = calloc<Int64>();
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_len(handle, outLen, outBuf);
    final payload = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, outLen.value, '');
    }
    return (status, null, utf8.decode(payload, allowMalformed: true));
  } finally {
    calloc.free(outLen);
    calloc.free(outBuf);
  }
}

(int, Null, String) _executeUpdateIsolate(
  int handleAddr,
  String sparql,
  String baseIriStr,
  bool hasDataset,
  String usingGraphsJoined,
  String usingNamedGraphsJoined,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (sparqlPtr, sparqlLen) = _allocUtf8Slice(sparql);
  final (basePtr, baseLen) = _allocUtf8Slice(baseIriStr);
  final (usingPtr, usingLen) = _allocUtf8Slice(usingGraphsJoined);
  final (usingNamedPtr, usingNamedLen) = _allocUtf8Slice(
    usingNamedGraphsJoined,
  );
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_update(
      handle,
      sparqlPtr,
      sparqlLen,
      basePtr,
      baseLen,
      hasDataset ? 1 : 0,
      usingPtr,
      usingLen,
      usingNamedPtr,
      usingNamedLen,
      token,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, null, '');
    }
    return (status, null, utf8.decode(payload, allowMalformed: true));
  } finally {
    _freeSlice(sparqlPtr);
    _freeSlice(basePtr);
    _freeSlice(usingPtr);
    _freeSlice(usingNamedPtr);
    calloc.free(outBuf);
  }
}

(int, SparqlQueryResult?, String) _executeQueryIsolate(
  int handleAddr,
  String sparql,
  String baseIriStr,
  bool hasDataset,
  String defaultGraphsJoined,
  String namedGraphsJoined,
  int maxResultBytes,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (sparqlPtr, sparqlLen) = _allocUtf8Slice(sparql);
  final (basePtr, baseLen) = _allocUtf8Slice(baseIriStr);
  final (defaultPtr, defaultLen) = _allocUtf8Slice(defaultGraphsJoined);
  final (namedPtr, namedLen) = _allocUtf8Slice(namedGraphsJoined);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_query(
      handle,
      sparqlPtr,
      sparqlLen,
      basePtr,
      baseLen,
      hasDataset ? 1 : 0,
      defaultPtr,
      defaultLen,
      namedPtr,
      namedLen,
      maxResultBytes,
      token,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status < 0) {
      return (status, null, utf8.decode(payload, allowMalformed: true));
    }
    if (status == 0) {
      try {
        final doc = sparqlJsonResults.decodeUtf8(payload);
        return (0, doc, '');
      } on FormatException {
        return (-3, null, 'Internal .srj query result decode failure.');
      }
    }
    try {
      final graph = const Utf8Decoder(allowMalformed: false)
          .fuse(ntriples.decoder)
          .convert(payload);
      return (1, SparqlGraphResult(UnmodifiableGraphView(graph)), '');
    } on FormatException {
      return (-3, null, 'Internal N-Triples graph decode failure.');
    }
  } finally {
    _freeSlice(sparqlPtr);
    _freeSlice(basePtr);
    _freeSlice(defaultPtr);
    _freeSlice(namedPtr);
    calloc.free(outBuf);
  }
}

(int, GraphHeadInfo?, String) _executeGspHeadIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final (iriPtr, iriLen) = _allocUtf8Slice(iriStr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_gsp_head(
      handle,
      isNamed ? 1 : 0,
      iriPtr,
      iriLen,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status < 0) {
      return (status, null, utf8.decode(payload, allowMalformed: true));
    }
    if (status == 1) {
      return (1, null, '');
    }
    return (0, const GraphHeadInfo(minimumProfile: null), '');
  } finally {
    _freeSlice(iriPtr);
    calloc.free(outBuf);
  }
}

(int, Graph?, String) _executeGspGetIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
  int maxBytes,
  int maxTriples,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (iriPtr, iriLen) = _allocUtf8Slice(iriStr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_gsp_get(
      handle,
      isNamed ? 1 : 0,
      iriPtr,
      iriLen,
      maxBytes,
      maxTriples,
      token,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status < 0) {
      return (status, null, utf8.decode(payload, allowMalformed: true));
    }
    if (status == 1) {
      return (1, null, '');
    }
    if (payload.isEmpty) {
      return (0, UnmodifiableGraphView(InMemoryGraph()), '');
    }
    try {
      final decoded = const Utf8Decoder(allowMalformed: false)
          .fuse(ntriples.decoder)
          .convert(payload);
      return (0, UnmodifiableGraphView(decoded), '');
    } on FormatException {
      return (-3, null, 'Internal N-Triples graph decode failure.');
    }
  } finally {
    _freeSlice(iriPtr);
    calloc.free(outBuf);
  }
}

(int, GraphWriteOutcome?, String) _executeGspPutIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
  List<Triple> triples,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final ntBytes = _encodeTriplesUtf8(triples);
  final (iriPtr, iriLen) = _allocUtf8Slice(iriStr);
  final (ntPtr, ntLen) = _allocByteSlice(ntBytes);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_gsp_put(
      handle,
      isNamed ? 1 : 0,
      iriPtr,
      iriLen,
      ntPtr,
      ntLen,
      token,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status < 0) {
      return (status, null, utf8.decode(payload, allowMalformed: true));
    }
    return (
      status,
      status == 1 ? GraphWriteOutcome.created : GraphWriteOutcome.updated,
      '',
    );
  } finally {
    _freeSlice(iriPtr);
    _freeSlice(ntPtr);
    calloc.free(outBuf);
  }
}

(int, GraphWriteOutcome?, String) _executeGspMergeIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
  List<Triple> triples,
  int tokenAddr,
) {
  if (triples.isEmpty) {
    return (0, GraphWriteOutcome.updated, '');
  }
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final ntBytes = _encodeTriplesUtf8(triples);
  final (iriPtr, iriLen) = _allocUtf8Slice(iriStr);
  final (ntPtr, ntLen) = _allocByteSlice(ntBytes);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_gsp_merge(
      handle,
      isNamed ? 1 : 0,
      iriPtr,
      iriLen,
      ntPtr,
      ntLen,
      token,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status < 0) {
      return (status, null, utf8.decode(payload, allowMalformed: true));
    }
    return (
      status,
      status == 1 ? GraphWriteOutcome.created : GraphWriteOutcome.updated,
      '',
    );
  } finally {
    _freeSlice(iriPtr);
    _freeSlice(ntPtr);
    calloc.free(outBuf);
  }
}

(int, Iri?, String) _executeGspCreateIsolate(
  int handleAddr,
  String mintPrefix,
  List<Triple> triples,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final ntBytes = _encodeTriplesUtf8(triples);
  final (ntPtr, ntLen) = _allocByteSlice(ntBytes);
  final outBuf = calloc<OxiBuffer>();
  final rng = _createCsprng();
  try {
    while (true) {
      final candidateStr = '$mintPrefix${_randomHex32(rng)}';
      final (iriPtr, iriLen) = _allocUtf8Slice(candidateStr);
      try {
        final status = oxi_store_gsp_create(
          handle,
          iriPtr,
          iriLen,
          ntPtr,
          ntLen,
          token,
          outBuf,
        );
        final payload = _takeRustBuffer(outBuf);
        if (status == 0) {
          return (0, Iri.parse(candidateStr), '');
        }
        if (status == 1) {
          // Candidate IRI collided in catalog or quad index; retry inside the
          // same serializedWrite permit.
          continue;
        }
        return (status, null, utf8.decode(payload, allowMalformed: true));
      } finally {
        _freeSlice(iriPtr);
      }
    }
  } finally {
    _freeSlice(ntPtr);
    calloc.free(outBuf);
  }
}

(int, GraphDeleteOutcome?, String) _executeGspDeleteIsolate(
  int handleAddr,
  bool isNamed,
  String iriStr,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (iriPtr, iriLen) = _allocUtf8Slice(iriStr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_gsp_delete(
      handle,
      isNamed ? 1 : 0,
      iriPtr,
      iriLen,
      token,
      outBuf,
    );
    final payload = _takeRustBuffer(outBuf);
    if (status < 0) {
      return (status, null, utf8.decode(payload, allowMalformed: true));
    }
    return (
      status,
      status == 1 ? GraphDeleteOutcome.notFound : GraphDeleteOutcome.deleted,
      '',
    );
  } finally {
    _freeSlice(iriPtr);
    calloc.free(outBuf);
  }
}

(int, Null, String) _executeLoadBytesIsolate(
  int handleAddr,
  int formatCode,
  TransferableTypedData payload,
  String baseIriStr,
  bool isNamedTarget,
  String targetIriStr,
  int maxQuads,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final bytes = payload.materialize().asUint8List();
  final (dataPtr, dataLen) = _allocByteSlice(bytes);
  final (basePtr, baseLen) = _allocUtf8Slice(baseIriStr);
  final (targetPtr, targetLen) = _allocUtf8Slice(targetIriStr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_load_bytes(
      handle,
      formatCode,
      dataPtr,
      dataLen,
      basePtr,
      baseLen,
      isNamedTarget ? 1 : 0,
      targetPtr,
      targetLen,
      maxQuads,
      token,
      outBuf,
    );
    final out = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, null, '');
    }
    return (status, null, utf8.decode(out, allowMalformed: true));
  } finally {
    _freeSlice(dataPtr);
    _freeSlice(basePtr);
    _freeSlice(targetPtr);
    calloc.free(outBuf);
  }
}

(int, Null, String) _executeLoadFileIsolate(
  int handleAddr,
  int formatCode,
  String path,
  String baseIriStr,
  bool isNamedTarget,
  String targetIriStr,
  int maxQuads,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (pathPtr, pathLen) = _allocUtf8Slice(path);
  final (basePtr, baseLen) = _allocUtf8Slice(baseIriStr);
  final (targetPtr, targetLen) = _allocUtf8Slice(targetIriStr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_load_file(
      handle,
      formatCode,
      pathPtr,
      pathLen,
      basePtr,
      baseLen,
      isNamedTarget ? 1 : 0,
      targetPtr,
      targetLen,
      maxQuads,
      token,
      outBuf,
    );
    final out = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, null, '');
    }
    return (status, null, utf8.decode(out, allowMalformed: true));
  } finally {
    _freeSlice(pathPtr);
    _freeSlice(basePtr);
    _freeSlice(targetPtr);
    calloc.free(outBuf);
  }
}

(int, Null, String) _executeBulkLoadFileIsolate(
  int handleAddr,
  int formatCode,
  String path,
  String baseIriStr,
  bool isNamedTarget,
  String targetIriStr,
  bool renameBlankNodes,
  int maxMemoryMegabytes,
  int numThreads,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (pathPtr, pathLen) = _allocUtf8Slice(path);
  final (basePtr, baseLen) = _allocUtf8Slice(baseIriStr);
  final (targetPtr, targetLen) = _allocUtf8Slice(targetIriStr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_bulk_load_file(
      handle,
      formatCode,
      pathPtr,
      pathLen,
      basePtr,
      baseLen,
      isNamedTarget ? 1 : 0,
      targetPtr,
      targetLen,
      renameBlankNodes ? 1 : 0,
      maxMemoryMegabytes,
      numThreads,
      token,
      outBuf,
    );
    final out = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, null, '');
    }
    return (status, null, utf8.decode(out, allowMalformed: true));
  } finally {
    _freeSlice(pathPtr);
    _freeSlice(basePtr);
    _freeSlice(targetPtr);
    calloc.free(outBuf);
  }
}

(int, Uint8List?, String) _executeDumpBytesIsolate(
  int handleAddr,
  int formatCode,
  bool hasTarget,
  bool isNamedTarget,
  String targetIriStr,
  int maxBytes,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (targetPtr, targetLen) = _allocUtf8Slice(targetIriStr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_dump_bytes(
      handle,
      formatCode,
      hasTarget ? 1 : 0,
      isNamedTarget ? 1 : 0,
      targetPtr,
      targetLen,
      maxBytes,
      token,
      outBuf,
    );
    final out = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, out, '');
    }
    return (status, null, utf8.decode(out, allowMalformed: true));
  } finally {
    _freeSlice(targetPtr);
    calloc.free(outBuf);
  }
}

(int, Null, String) _executeDumpFileIsolate(
  int handleAddr,
  int formatCode,
  String path,
  bool hasTarget,
  bool isNamedTarget,
  String targetIriStr,
  int tokenAddr,
) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (pathPtr, pathLen) = _allocUtf8Slice(path);
  final (targetPtr, targetLen) = _allocUtf8Slice(targetIriStr);
  final outBuf = calloc<OxiBuffer>();
  try {
    final status = oxi_store_dump_file(
      handle,
      formatCode,
      pathPtr,
      pathLen,
      hasTarget ? 1 : 0,
      isNamedTarget ? 1 : 0,
      targetPtr,
      targetLen,
      token,
      outBuf,
    );
    final out = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, null, '');
    }
    return (status, null, utf8.decode(out, allowMalformed: true));
  } finally {
    _freeSlice(pathPtr);
    _freeSlice(targetPtr);
    calloc.free(outBuf);
  }
}

// Encodes a Dart `String` as a temporary C-heap UTF-8 byte slice `(ptr, len)`
// (never null-terminated). Empty strings return `(nullptr, 0)` without heap
// allocation; non-null pointers must be paired with `_freeSlice` in `finally`.
(Pointer<Uint8>, int) _allocUtf8Slice(String s) {
  if (s.isEmpty) {
    return (nullptr, 0);
  }
  return _allocByteSlice(utf8.encode(s));
}

// Copies `bytes` into a temporary C-heap `calloc<Uint8>` slice `(ptr, len)`.
(Pointer<Uint8>, int) _allocByteSlice(Uint8List bytes) {
  if (bytes.isEmpty) {
    return (nullptr, 0);
  }
  final ptr = calloc<Uint8>(bytes.length);
  ptr.asTypedList(bytes.length).setAll(0, bytes);
  return (ptr, bytes.length);
}

void _freeSlice(Pointer<Uint8> ptr) {
  if (ptr != nullptr) {
    calloc.free(ptr);
  }
}

// Copies the Rust-owned `Vec<u8>` bytes referenced by `outBuf` into a
// Dart-managed `Uint8List` and immediately frees the inner Rust allocation via
// `oxi_bytes_free`. Caller remains responsible for `calloc.free(outBuf)`.
Uint8List _takeRustBuffer(Pointer<OxiBuffer> outBuf) {
  final ptr = outBuf.ref.ptr;
  final len = outBuf.ref.len;
  final cap = outBuf.ref.cap;
  if (ptr == nullptr || cap == 0) {
    return Uint8List(0);
  }
  try {
    if (len == 0) {
      return Uint8List(0);
    }
    return Uint8List.fromList(ptr.asTypedList(len));
  } finally {
    oxi_bytes_free(ptr, len, cap);
  }
}
