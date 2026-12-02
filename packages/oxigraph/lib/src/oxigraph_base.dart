import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show calloc;
import 'package:iri/iri.dart';
import 'package:rdf_dart/ntriples.dart' show ntriples;
import 'package:rdf_dart/rdf_dart.dart'
    show Graph, findUnpairedSurrogateOffset, formatDiagnosticExcerpt;
import 'package:sparql/results_json.dart' show sparqlJsonResults;
import 'package:sparql/sparql.dart';

import 'cancellable_permit_queue.dart';
import 'ffi/bindings.dart';

// ---------------------------------------------------------------------------
// Maintainer Architecture Overview: Dart <-> Worker Isolate <-> Rust FFI
// ---------------------------------------------------------------------------
//
// `OxigraphStore` bridges asynchronous Dart callers on the main isolate to a
// synchronous Rust `oxigraph::store::Store` across `dart:ffi`. Maintainers
// modifying this file should be aware of four interacting invariants:
//
// 1. Native handle lifetime (`Finalizable` + `NativeFinalizer` + `_inFlight`):
//    - `OxigraphStore` implements `Finalizable` so the Dart VM compiler keeps
//      `this` alive across synchronous scopes where `_handle` is read, preventing
//      premature garbage collection (GC) from running `_storeFinalizer` while a
//      call is being set up.
//    - `_storeFinalizer` is a last-resort GC fallback if a caller forgets to
//      call `await store.close()`. Explicit `close()` detaches `_storeFinalizer`
//      *before* calling `oxi_store_free` so the pointer is never double-freed.
//    - `_inFlight` counts active worker isolates currently inside FFI. `close()`
//      signals all `_activeTokens` and awaits `_drainCompleter` until
//      `_inFlight == 0` before freeing `_handle`.
//
// 2. Synchronous post-`await` race guard (after `await _*Permits.acquire`):
//    - In Dart, resuming after `await` happens in a later microtask turn.
//      `store.close()` (or the per-call deadline) may have fired while a caller
//      was parked on `acquire(...)` or in the microtask gap between `release()`
//      and resumption.
//    - Every `_run*` method therefore re-checks `_isClosed` and `remaining <= 0`
//      synchronously *before* incrementing `_inFlight` or reading
//      `_handle.address`, guaranteeing a closed `_handle` (`nullptr`) is never
//      dereferenced.
//
// 3. Passing pointers across `Isolate.run` (`int` addresses & top-level spawners):
//    - Instances implementing `Finalizable` cannot be sent across `Isolate.run`.
//    - Furthermore, the Dart VM compiles all closures inside a single method
//      to share one heap `Context` object. If `Isolate.run(() => ...)` lived
//      inside `_runQuery` alongside `.whenComplete(() => _readPermits.release())`,
//      that shared `Context` would capture `this` (`OxigraphStore`) and throw
//      `Illegal argument in isolate message: object is unsendable`.
//    - Therefore, methods extract plain `int` pointer addresses
//      (`_handle.address`, `tokenPtr.address`) and strings, and delegate
//      `Isolate.run` to top-level `_spawn*Isolate` functions at the bottom of
//      this file.
//
// 4. Cooperative cancellation token lifetime (`OxiCancelToken`):
//    - Every `query` and `update` allocates an `OxiCancelToken` (even when
//      `timeout == null`) so `store.close()` can cancel untimed operations.
//    - The deadline `Timer` and `close()` only *signal* the token via
//      `oxi_cancel_token_cancel` (`isLeaf: true`); the token is *freed* via
//      `oxi_cancel_token_free` strictly inside `isolateFuture.whenComplete(...)`
//      once the worker isolate has exited Rust.
// ---------------------------------------------------------------------------

// Backup GC finalizer attached to every live `OxigraphStore`.
// `Native.addressOf` resolves the C function pointer for `oxi_store_free` so
// the Dart VM can invoke it directly on a background finalizer thread without
// entering Dart code if an `OxigraphStore` becomes unreachable without `close()`.
final NativeFinalizer _storeFinalizer = NativeFinalizer(
  Native.addressOf<NativeFunction<Void Function(Pointer<OxiStoreHandle>)>>(
    oxi_store_free,
  ).cast(),
);

/// Embedded W3C RDF 1.2 and SPARQL 1.2 quad store backed by Oxigraph
/// (`v0.5.13`) over `dart:ffi`.
///
/// Implements [SparqlQueryExecutor] and [SparqlUpdateExecutor] with bounded
/// concurrent read isolates ([maxConcurrentQueries]), serialized transactional
/// updates with pre-commit cancellation rollback, bounded serialized result
/// buffers ([maxResultBytes]), protocol dataset overrides, and source-free
/// [SparqlEngineException] diagnostics.
final class OxigraphStore
    implements Finalizable, SparqlQueryExecutor, SparqlUpdateExecutor {
  /// Default maximum serialized `.srj` or `N-Triples` byte output per query
  /// (`16 MiB`).
  static const int defaultMaxResultBytes = 16 * 1024 * 1024;

  /// Default maximum concurrent read operations (`query` and `length`)
  /// executing across worker isolates (`8`).
  static const int defaultMaxConcurrentQueries = 8;

  /// Optional fragment- and credential-free service base [Iri] used to resolve
  /// relative IRIs in SPARQL queries and updates when no inline `BASE`
  /// declaration is present.
  final Iri? baseIri;

  /// Maximum serialized byte output allowed per query (`> 0`).
  final int maxResultBytes;

  /// Maximum concurrent read isolate permits (`> 0`).
  final int maxConcurrentQueries;

  final String _baseIriString;
  final String _redactedTarget;

  // Read operations (`query`, `length`) share up to `maxConcurrentQueries`
  // worker-isolate permits; write operations (`update`) serialize through a
  // single-permit queue (`1`) so Rust transactions never contend on write locks.
  final CancellablePermitQueue _readPermits;
  final CancellablePermitQueue _writePermits = CancellablePermitQueue(1);

  // Live cancellation tokens for currently executing `query` / `update` calls,
  // allowing `close()` to signal every in-flight worker isolate synchronously.
  final Set<Pointer<OxiCancelToken>> _activeTokens =
      <Pointer<OxiCancelToken>>{};

  Pointer<OxiStoreHandle> _handle;
  int _inFlight = 0;
  Completer<void>? _drainCompleter;
  Future<void>? _closeFuture;
  bool _isClosed = false;

  OxigraphStore._(
    this._handle,
    this._baseIriString,
    this._redactedTarget, {
    required this.baseIri,
    required this.maxResultBytes,
    required this.maxConcurrentQueries,
  }) : _readPermits = CancellablePermitQueue(maxConcurrentQueries) {
    // Pass `detach: this` so `_performClose()` can disarm this finalizer via
    // `_storeFinalizer.detach(this)` before manually calling `oxi_store_free`.
    _storeFinalizer.attach(this, _handle.cast(), detach: this);
  }

  /// Creates a pure-Rust MVCC in-memory [OxigraphStore].
  ///
  /// Throws [RangeError] if [maxResultBytes] `<= 0` or [maxConcurrentQueries]
  /// `<= 0`. Throws [ArgumentError] if [baseIri] carries a `#fragment`
  /// (`!baseIri.isAbsoluteIri`) or authority `userInfo` (`baseIri.hasUserInfo`).
  factory OxigraphStore.memory({
    Iri? baseIri,
    int maxResultBytes = defaultMaxResultBytes,
    int maxConcurrentQueries = defaultMaxConcurrentQueries,
  }) {
    if (maxResultBytes <= 0) {
      throw RangeError.value(
        maxResultBytes,
        'maxResultBytes',
        'maxResultBytes must be greater than zero.',
      );
    }
    if (maxConcurrentQueries <= 0) {
      throw RangeError.value(
        maxConcurrentQueries,
        'maxConcurrentQueries',
        'maxConcurrentQueries must be greater than zero.',
      );
    }
    var baseIriString = '';
    var redactedTarget = 'oxigraph://memory';
    if (baseIri != null) {
      if (!baseIri.isAbsoluteIri) {
        throw ArgumentError.value(
          baseIri,
          'baseIri',
          'baseIri must be an absolute IRI without a #fragment.',
        );
      }
      if (baseIri.hasUserInfo) {
        throw ArgumentError.value(
          baseIri,
          'baseIri',
          'baseIri must not contain authority userInfo credentials.',
        );
      }
      baseIriString = baseIri.value;
      // Strip any `?query` suffix from `_redactedTarget` so diagnostic labels
      // never leak query parameters if a caller includes `?` in `baseIri`.
      final qIdx = baseIriString.indexOf('?');
      final stripped = qIdx < 0
          ? baseIriString
          : baseIriString.substring(0, qIdx);
      redactedTarget = formatDiagnosticExcerpt(stripped, maxCodeUnits: 512);
    }

    final handle = oxi_store_new();
    if (handle == nullptr) {
      throw StateError('Failed to initialize in-memory Oxigraph store.');
    }
    return OxigraphStore._(
      handle,
      baseIriString,
      redactedTarget,
      baseIri: baseIri,
      maxResultBytes: maxResultBytes,
      maxConcurrentQueries: maxConcurrentQueries,
    );
  }

  // Note on public entry points (`length`, `update`, `query`, `select`, `ask`,
  // `construct`, `describe`): all public methods below are intentionally
  // non-`async` wrappers that validate `_checkOpen()`, `_validateTimeout(...)`,
  // and `_validateSparqlText(...)` before calling private `async` helpers. In
  // Dart, marking a method `async` turns synchronous `throw`s into rejected
  // `Future`s, which would violate the synchronous precondition contracts on
  // `SparqlQueryExecutor` and `SparqlUpdateExecutor`.

  /// Returns the current number of quads stored across all graphs.
  ///
  /// Throws [StateError] synchronously if closed, or [RangeError] synchronously
  /// if non-null [timeout] `<= Duration.zero`.
  Future<int> length({Duration? timeout}) {
    _checkOpen();
    _validateTimeout(timeout);
    return _runLength(timeout: timeout);
  }

  @override
  Future<void> update(
    String update, {
    SparqlUpdateDataset? dataset,
    Duration? timeout,
  }) {
    _checkOpen();
    _validateTimeout(timeout);
    _validateSparqlText(update, 'update');
    return _runUpdate(sparql: update, dataset: dataset, timeout: timeout);
  }

  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) {
    _checkOpen();
    _validateTimeout(timeout);
    _validateSparqlText(query, 'query');
    return _runQuery(sparql: query, dataset: dataset, timeout: timeout);
  }

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) {
    _checkOpen();
    _validateTimeout(timeout);
    _validateSparqlText(query, 'query');
    return _selectAsync(query, dataset: dataset, timeout: timeout);
  }

  Future<SparqlSelectResults> _selectAsync(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    final res = await this.query(query, dataset: dataset, timeout: timeout);
    return switch (res) {
      final SparqlSelectResults s => s,
      SparqlAskResult() => throw SparqlEngineUnexpectedResultException(
        operation: 'SELECT',
        expectedForm: 'SELECT',
        actualKind: 'ASK',
        target: _redactedTarget,
        cause: 'Query returned a boolean ASK result instead of SELECT rows.',
      ),
      SparqlGraphResult() => throw SparqlEngineUnexpectedResultException(
        operation: 'SELECT',
        expectedForm: 'SELECT',
        actualKind: 'GRAPH',
        target: _redactedTarget,
        cause: 'Query returned an RDF graph instead of SELECT rows.',
      ),
    };
  }

  @override
  Future<bool> ask(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) {
    _checkOpen();
    _validateTimeout(timeout);
    _validateSparqlText(query, 'query');
    return _askAsync(query, dataset: dataset, timeout: timeout);
  }

  Future<bool> _askAsync(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    final res = await this.query(query, dataset: dataset, timeout: timeout);
    return switch (res) {
      SparqlAskResult(:final value) => value,
      SparqlSelectResults() => throw SparqlEngineUnexpectedResultException(
        operation: 'ASK',
        expectedForm: 'ASK',
        actualKind: 'SELECT',
        target: _redactedTarget,
        cause:
            'Query returned SELECT bindings instead of a boolean ASK result.',
      ),
      SparqlGraphResult() => throw SparqlEngineUnexpectedResultException(
        operation: 'ASK',
        expectedForm: 'ASK',
        actualKind: 'GRAPH',
        target: _redactedTarget,
        cause: 'Query returned an RDF graph instead of a boolean ASK result.',
      ),
    };
  }

  @override
  Future<Graph> construct(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) {
    _checkOpen();
    _validateTimeout(timeout);
    _validateSparqlText(query, 'query');
    return _expectGraphResult(
      'CONSTRUCT',
      query,
      dataset: dataset,
      timeout: timeout,
    );
  }

  @override
  Future<Graph> describe(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) {
    _checkOpen();
    _validateTimeout(timeout);
    _validateSparqlText(query, 'query');
    return _expectGraphResult(
      'DESCRIBE',
      query,
      dataset: dataset,
      timeout: timeout,
    );
  }

  Future<Graph> _expectGraphResult(
    String form,
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    final res = await this.query(query, dataset: dataset, timeout: timeout);
    return switch (res) {
      SparqlGraphResult(:final graph) => graph,
      SparqlSelectResults() => throw SparqlEngineUnexpectedResultException(
        operation: form,
        expectedForm: form,
        actualKind: 'SELECT',
        target: _redactedTarget,
        cause: 'Query returned SELECT bindings instead of an RDF graph.',
      ),
      SparqlAskResult() => throw SparqlEngineUnexpectedResultException(
        operation: form,
        expectedForm: form,
        actualKind: 'ASK',
        target: _redactedTarget,
        cause: 'Query returned a boolean ASK result instead of an RDF graph.',
      ),
    };
  }

  Future<int> _runLength({required Duration? timeout}) async {
    final stopwatch = timeout == null ? null : (Stopwatch()..start());
    await _readPermits.acquire(
      operation: 'length',
      target: _redactedTarget,
      timeout: timeout,
    );

    // Synchronously re-check `_isClosed` and remaining deadline immediately
    // upon waking from `acquire(...)` BEFORE incrementing `_inFlight` or
    // reading `_handle.address` (prevents racing with `close()`).
    if (_isClosed) {
      _readPermits.release();
      throw StateError('OxigraphStore has already been closed.');
    }
    if (stopwatch != null) {
      final remaining = timeout! - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        _readPermits.release();
        throw SparqlEngineTimeoutException(
          operation: 'length',
          timeout: timeout,
          target: _redactedTarget,
          cause: 'Deadline expired immediately after acquiring read permit.',
        );
      }
    }

    final handleAddr = _handle.address;
    final targetLabel = _redactedTarget;
    _inFlight++;
    try {
      final count = await _spawnLengthIsolate(handleAddr);
      if (count < 0) {
        throw SparqlEvaluationException(
          operation: 'length',
          target: targetLabel,
          cause: 'Failed to read Oxigraph store quad count.',
        );
      }
      return count;
    } finally {
      _readPermits.release();
      _decrementInFlight();
    }
  }

  Future<SparqlQueryResult> _runQuery({
    required String sparql,
    required SparqlQueryDataset? dataset,
    required Duration? timeout,
  }) async {
    final stopwatch = timeout == null ? null : (Stopwatch()..start());
    await _readPermits.acquire(
      operation: 'query',
      target: _redactedTarget,
      timeout: timeout,
    );

    // Synchronous post-`acquire` race guard (see file header note #2).
    if (_isClosed) {
      _readPermits.release();
      throw StateError('OxigraphStore has already been closed.');
    }
    Duration? remaining;
    if (stopwatch != null) {
      remaining = timeout! - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        _readPermits.release();
        throw SparqlEngineTimeoutException(
          operation: 'query',
          timeout: timeout,
          target: _redactedTarget,
          cause: 'Deadline expired immediately after acquiring read permit.',
        );
      }
    }

    // Allocate a native cancellation token unconditionally (even when
    // `timeout == null`) so `store.close()` can abort untimed queries.
    final tokenPtr = oxi_cancel_token_new();
    if (tokenPtr == nullptr) {
      _readPermits.release();
      throw SparqlEvaluationException(
        operation: 'query',
        target: _redactedTarget,
        cause: 'Failed to allocate native cancellation token.',
      );
    }

    // Extract plain scalar/String values into locals so worker-isolate spawning
    // never references `this` (`Finalizable`). Dataset IRI lists are joined
    // with `\n` (which RFC 3987 forbids inside valid IRIs) with no trailing
    // newline so Rust splits them in one pass without nested pointer arrays.
    final handleAddr = _handle.address;
    final tokenAddr = tokenPtr.address;
    final baseStr = _baseIriString;
    final maxBytes = maxResultBytes;
    final targetLabel = _redactedTarget;
    final hasDataset = dataset != null && dataset.isNotEmpty;
    final defaultGraphsJoined = hasDataset
        ? dataset.defaultGraphIris.map((e) => e.value).join('\n')
        : '';
    final namedGraphsJoined = hasDataset
        ? dataset.namedGraphIris.map((e) => e.value).join('\n')
        : '';

    _inFlight++;
    _activeTokens.add(tokenPtr);
    var timedOutByDeadline = false;
    Timer? deadlineTimer;
    if (remaining != null) {
      deadlineTimer = Timer(remaining, () {
        // Record `timedOutByDeadline = true` BEFORE signaling `tokenPtr` so a
        // `-6` cancellation status from Rust is classified as
        // `SparqlEngineTimeoutException` rather than a `close()` `StateError`.
        timedOutByDeadline = true;
        oxi_cancel_token_cancel(tokenPtr);
      });
    }

    final (status, decodedResult, errorMessage) =
        await _spawnQueryIsolate(
          handleAddr,
          sparql,
          baseStr,
          hasDataset,
          defaultGraphsJoined,
          namedGraphsJoined,
          maxBytes,
          tokenAddr,
        ).whenComplete(() {
          // Safe cleanup point: the worker isolate has now exited `oxi_store_query`,
          // so no Rust thread can read `tokenPtr` anymore.
          deadlineTimer?.cancel();
          _activeTokens.remove(tokenPtr);
          oxi_cancel_token_free(tokenPtr);
          _readPermits.release();
          _decrementInFlight();
        });

    if (status >= 0 && decodedResult != null) {
      return decodedResult;
    }
    _throwMappedEngineError(
      operation: 'query',
      status: status,
      errorMessage: errorMessage,
      targetLabel: targetLabel,
      maxAllowedBytes: maxBytes,
      timeout: timeout,
      timedOutByDeadline: timedOutByDeadline,
    );
  }

  Future<void> _runUpdate({
    required String sparql,
    required SparqlUpdateDataset? dataset,
    required Duration? timeout,
  }) async {
    final stopwatch = timeout == null ? null : (Stopwatch()..start());
    await _writePermits.acquire(
      operation: 'update',
      target: _redactedTarget,
      timeout: timeout,
    );

    // Synchronous post-`acquire` race guard (see file header note #2).
    if (_isClosed) {
      _writePermits.release();
      throw StateError('OxigraphStore has already been closed.');
    }
    Duration? remaining;
    if (stopwatch != null) {
      remaining = timeout! - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        _writePermits.release();
        throw SparqlEngineTimeoutException(
          operation: 'update',
          timeout: timeout,
          target: _redactedTarget,
          cause: 'Deadline expired immediately after acquiring write permit.',
        );
      }
    }

    final tokenPtr = oxi_cancel_token_new();
    if (tokenPtr == nullptr) {
      _writePermits.release();
      throw SparqlEvaluationException(
        operation: 'update',
        target: _redactedTarget,
        cause: 'Failed to allocate native cancellation token.',
      );
    }

    final handleAddr = _handle.address;
    final tokenAddr = tokenPtr.address;
    final baseStr = _baseIriString;
    final maxBytes = maxResultBytes;
    final targetLabel = _redactedTarget;
    final hasDataset = dataset != null && dataset.isNotEmpty;
    final usingGraphsJoined = hasDataset
        ? dataset.usingGraphIris.map((e) => e.value).join('\n')
        : '';
    final usingNamedGraphsJoined = hasDataset
        ? dataset.usingNamedGraphIris.map((e) => e.value).join('\n')
        : '';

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

    final (status, errorMessage) =
        await _spawnUpdateIsolate(
          handleAddr,
          sparql,
          baseStr,
          hasDataset,
          usingGraphsJoined,
          usingNamedGraphsJoined,
          tokenAddr,
        ).whenComplete(() {
          deadlineTimer?.cancel();
          _activeTokens.remove(tokenPtr);
          oxi_cancel_token_free(tokenPtr);
          _writePermits.release();
          _decrementInFlight();
        });

    // Note: if `deadlineTimer` fired *after* `tx.commit()` already succeeded in
    // Rust, `status` is `0` and we return normally here — guaranteeing a
    // committed transaction never falsely throws `SparqlEngineTimeoutException`.
    if (status == 0) {
      return;
    }
    _throwMappedEngineError(
      operation: 'update',
      status: status,
      errorMessage: errorMessage,
      targetLabel: targetLabel,
      maxAllowedBytes: maxBytes,
      timeout: timeout,
      timedOutByDeadline: timedOutByDeadline,
    );
  }

  /// Translates negative C ABI status codes from `rust/src/lib.rs` into the
  /// corresponding redacted [SparqlEngineException] (or [StateError] on
  /// `close()` cancellation).
  Never _throwMappedEngineError({
    required String operation,
    required int status,
    required String errorMessage,
    required String targetLabel,
    required int maxAllowedBytes,
    required Duration? timeout,
    required bool timedOutByDeadline,
  }) {
    switch (status) {
      case -2:
        throw SparqlSyntaxException(
          operation: operation,
          target: targetLabel,
          cause: errorMessage,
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
            cause: errorMessage,
          );
        }
        throw StateError(
          'OxigraphStore was closed while executing $operation.',
        );
      case -7:
        throw SparqlEngineQuotaException(
          limitName: 'maxResultBytes',
          maxAllowed: maxAllowedBytes,
          target: targetLabel,
        );
      default:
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

  void _checkOpen() {
    if (_isClosed) {
      throw StateError('OxigraphStore has already been closed.');
    }
  }

  static void _validateTimeout(Duration? timeout) {
    if (timeout != null && timeout <= Duration.zero) {
      throw RangeError.value(
        timeout.inMicroseconds,
        'timeout',
        'timeout must be > Duration.zero.',
      );
    }
  }

  static void _validateSparqlText(String sparql, String argName) {
    if (findUnpairedSurrogateOffset(sparql) >= 0) {
      throw ArgumentError.value(
        sparql,
        argName,
        'SPARQL $argName string contains an unpaired UTF-16 surrogate.',
      );
    }
  }

  @override
  Future<void> close() {
    if (_closeFuture != null) {
      return _closeFuture!;
    }
    // Flip `_isClosed`, reject queued waiters, and signal all active Rust
    // cancellation tokens synchronously before awaiting `_performClose()`.
    _isClosed = true;
    _readPermits.close();
    _writePermits.close();
    for (final tokenPtr in _activeTokens) {
      oxi_cancel_token_cancel(tokenPtr);
    }
    return _closeFuture = _performClose();
  }

  Future<void> _performClose() async {
    // Wait until every running worker isolate has exited FFI (`_inFlight == 0`)
    // before freeing the underlying Rust `Store`.
    if (_inFlight > 0) {
      final completer = Completer<void>();
      _drainCompleter = completer;
      await completer.future;
    }
    final ptr = _handle;
    if (ptr != nullptr) {
      _handle = nullptr;
      // Detach `_storeFinalizer` FIRST so subsequent GC of `this` cannot
      // invoke `oxi_store_free(ptr)` a second time.
      _storeFinalizer.detach(this);
      oxi_store_free(ptr);
    }
  }
}

// ---------------------------------------------------------------------------
// Top-Level Worker-Isolate Spawners & C-Heap / Rust-Buffer Marshaling Helpers
// ---------------------------------------------------------------------------
//
// IMPORTANT: Keep `_spawn*Isolate` and `_execute*Isolate` as top-level
// functions (never move `Isolate.run` into an `OxigraphStore` instance method).
// Dart VM shares a single closure `Context` across all closures declared in the
// same method; if `Isolate.run(() => ...)` were declared inside `_runQuery`
// alongside `.whenComplete(...)`, that shared `Context` would capture `this`
// (`OxigraphStore implements Finalizable`), causing `Isolate.run` to fail with
// `Illegal argument in isolate message: object is unsendable`.
// ---------------------------------------------------------------------------

Future<int> _spawnLengthIsolate(int handleAddr) =>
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

Future<(int, String)> _spawnUpdateIsolate(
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

int _executeLengthIsolate(int handleAddr) =>
    oxi_store_len(Pointer<OxiStoreHandle>.fromAddress(handleAddr));

/// Encodes [s] as UTF-8 into a temporary C-heap buffer (`calloc<Uint8>`) for
/// the duration of a single FFI call, returning `(nullptr, 0)` when [s] is
/// empty so zero-byte strings skip native allocation altogether.
///
/// Must always be paired with [_freeSlice] inside a `finally` block.
(Pointer<Uint8>, int) _allocUtf8Slice(String s) {
  if (s.isEmpty) {
    return (nullptr, 0);
  }
  final bytes = utf8.encode(s);
  final ptr = calloc<Uint8>(bytes.length);
  ptr.asTypedList(bytes.length).setAll(0, bytes);
  return (ptr, bytes.length);
}

/// Releases a temporary C-heap input buffer allocated by [_allocUtf8Slice]
/// (no-op when [ptr] is `nullptr`).
void _freeSlice(Pointer<Uint8> ptr) {
  if (ptr != nullptr) {
    calloc.free(ptr);
  }
}

/// Worker-isolate body for `OxigraphStore.update`: marshals UTF-8 slices onto
/// the C heap, invokes `oxi_store_update`, copies any error message out of
/// `outBuf`, and frees all C-heap and Rust-heap buffers before returning.
(int, String) _executeUpdateIsolate(
  int handleAddr,
  String sparql,
  String baseIriStr,
  bool hasDataset,
  String usingGraphsJoined,
  String usingNamedGraphsJoined,
  int tokenAddr,
) {
  // Reconstruct typed `dart:ffi` pointers from the raw integer addresses sent
  // from the main isolate.
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final token = Pointer<OxiCancelToken>.fromAddress(tokenAddr);
  final (sparqlPtr, sparqlLen) = _allocUtf8Slice(sparql);
  final (basePtr, baseLen) = _allocUtf8Slice(baseIriStr);
  final (usingPtr, usingLen) = _allocUtf8Slice(usingGraphsJoined);
  final (usingNamedPtr, usingNamedLen) = _allocUtf8Slice(
    usingNamedGraphsJoined,
  );
  // Allocate the 3-field `OxiBuffer` struct shell on the C heap (`calloc`);
  // Rust writes `(ptr, len, cap)` for its `Vec<u8>` output into `outBuf.ref`.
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
    // `_takeRustBuffer` copies `outBuf`'s inner bytes into Dart memory and
    // frees the inner Rust `Vec<u8>` via `oxi_bytes_free`.
    final payload = _takeRustBuffer(outBuf);
    if (status == 0) {
      return (0, '');
    }
    return (status, utf8.decode(payload, allowMalformed: true));
  } finally {
    // Free all Dart-allocated C-heap input slices and the outer `OxiBuffer`
    // struct shell regardless of how the FFI call exited.
    _freeSlice(sparqlPtr);
    _freeSlice(basePtr);
    _freeSlice(usingPtr);
    _freeSlice(usingNamedPtr);
    calloc.free(outBuf);
  }
}

/// Worker-isolate body for `OxigraphStore.query`: runs `oxi_store_query` and
/// decodes `.srj` JSON (`status == 0`) or `N-Triples` (`status == 1`) directly
/// on the worker isolate so CPU-heavy result parsing never blocks the main
/// isolate's event loop.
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
      // Fuse `Utf8Decoder` directly into `ntriples.decoder` so `CONSTRUCT` /
      // `DESCRIBE` graphs parse in chunks without allocating an intermediate
      // multi-megabyte full-document `String`.
      final graph = const Utf8Decoder(allowMalformed: false)
          .fuse(ntriples.decoder)
          .convert(payload);
      return (1, SparqlGraphResult(graph), '');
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

/// Copies the initialized payload of a Rust-allocated [OxiBuffer] into a
/// Dart-managed [Uint8List] and immediately releases the Rust `Vec<u8>` heap
/// allocation via [oxi_bytes_free].
///
/// Why `Uint8List.fromList(ptr.asTypedList(len))` is required:
/// `ptr.asTypedList(len)` creates an uncopied view directly over Rust's heap
/// memory, which becomes dangling as soon as `oxi_bytes_free` runs in `finally`.
/// `Uint8List.fromList` copies those `len` bytes onto the Dart heap first.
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
