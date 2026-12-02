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
  final CancellablePermitQueue _readPermits;
  final CancellablePermitQueue _writePermits = CancellablePermitQueue(1);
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

    final tokenPtr = oxi_cancel_token_new();
    if (tokenPtr == nullptr) {
      _readPermits.release();
      throw SparqlEvaluationException(
        operation: 'query',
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
    _isClosed = true;
    _readPermits.close();
    _writePermits.close();
    for (final tokenPtr in _activeTokens) {
      oxi_cancel_token_cancel(tokenPtr);
    }
    return _closeFuture = _performClose();
  }

  Future<void> _performClose() async {
    if (_inFlight > 0) {
      final completer = Completer<void>();
      _drainCompleter = completer;
      await completer.future;
    }
    final ptr = _handle;
    if (ptr != nullptr) {
      _handle = nullptr;
      _storeFinalizer.detach(this);
      oxi_store_free(ptr);
    }
  }
}

// Top-level Isolate.run spawners keep the closure Context completely outside
// OxigraphStore instance methods (Dart VM shares a single Context across all
// closures in a method, which would otherwise capture `this` Finalizable when
// sibling `.whenComplete` or `Timer` closures reference instance fields).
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

(Pointer<Uint8>, int) _allocUtf8Slice(String s) {
  if (s.isEmpty) {
    return (nullptr, 0);
  }
  final bytes = utf8.encode(s);
  final ptr = calloc<Uint8>(bytes.length);
  ptr.asTypedList(bytes.length).setAll(0, bytes);
  return (ptr, bytes.length);
}

void _freeSlice(Pointer<Uint8> ptr) {
  if (ptr != nullptr) {
    calloc.free(ptr);
  }
}

(int, String) _executeUpdateIsolate(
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
      return (0, '');
    }
    return (status, utf8.decode(payload, allowMalformed: true));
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
