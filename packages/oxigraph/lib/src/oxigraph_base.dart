import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show calloc;
import 'package:rdf_dart/ntriples.dart' show ntriples;
import 'package:rdf_dart/rdf_dart.dart' show Graph;
import 'package:sparql/results_json.dart' show sparqlJsonResults;
import 'package:sparql/sparql.dart';

import 'ffi/bindings.dart';

final NativeFinalizer _storeFinalizer = NativeFinalizer(
  Native.addressOf<NativeFunction<Void Function(Pointer<OxiStoreHandle>)>>(
    oxi_store_free,
  ).cast(),
);

/// Embedded W3C RDF 1.2 and SPARQL 1.2 store backed by Oxigraph (`v0.5.13`)
/// over `dart:ffi`.
final class OxigraphStore
    implements Finalizable, SparqlQueryExecutor, SparqlUpdateExecutor {
  Pointer<OxiStoreHandle> _handle;
  int _inFlight = 0;
  Completer<void>? _drainCompleter;
  Future<void>? _closeFuture;
  bool _isClosed = false;

  OxigraphStore._(this._handle) {
    _storeFinalizer.attach(this, _handle.cast(), detach: this);
  }

  /// Creates a pure-Rust MVCC in-memory [OxigraphStore].
  factory OxigraphStore.memory() {
    final handle = oxi_store_new();
    if (handle == nullptr) {
      throw StateError('Failed to initialize in-memory Oxigraph store.');
    }
    return OxigraphStore._(handle);
  }

  /// Returns the current number of quads stored across all graphs.
  Future<int> length() => _withHandleAddress(_executeLengthIsolate);

  @override
  Future<void> update(
    String update, {
    SparqlUpdateDataset? dataset,
    Duration? timeout,
  }) {
    _validateTimeout(timeout);
    if (dataset != null && dataset.isNotEmpty) {
      throw UnsupportedError(
        'SparqlUpdateDataset overrides are not yet wired in this smoke test.',
      );
    }
    return _withHandleAddress((addr) => _executeUpdateIsolate(addr, update));
  }

  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) {
    _validateTimeout(timeout);
    if (dataset != null && dataset.isNotEmpty) {
      throw UnsupportedError(
        'SparqlQueryDataset overrides are not yet wired in this smoke test.',
      );
    }
    return _withHandleAddress((addr) => _executeQueryIsolate(addr, query));
  }

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) {
    _validateTimeout(timeout);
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
      SparqlAskResult() => throw SparqlUnexpectedResultException(
        method: 'SELECT',
        expectedForm: 'SELECT',
        actualKind: 'ASK',
        target: 'oxigraph://memory',
        cause: 'Query returned a boolean ASK result instead of SELECT rows.',
      ),
      SparqlGraphResult() => throw SparqlUnexpectedResultException(
        method: 'SELECT',
        expectedForm: 'SELECT',
        actualKind: 'GRAPH',
        target: 'oxigraph://memory',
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
    _validateTimeout(timeout);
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
      SparqlSelectResults() => throw SparqlUnexpectedResultException(
        method: 'ASK',
        expectedForm: 'ASK',
        actualKind: 'SELECT',
        target: 'oxigraph://memory',
        cause:
            'Query returned SELECT bindings instead of a boolean ASK result.',
      ),
      SparqlGraphResult() => throw SparqlUnexpectedResultException(
        method: 'ASK',
        expectedForm: 'ASK',
        actualKind: 'GRAPH',
        target: 'oxigraph://memory',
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
    _validateTimeout(timeout);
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
    _validateTimeout(timeout);
    return _expectGraphResult(
      'DESCRIBE',
      query,
      dataset: dataset,
      timeout: timeout,
    );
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

  Future<Graph> _expectGraphResult(
    String form,
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    final res = await this.query(query, dataset: dataset, timeout: timeout);
    return switch (res) {
      SparqlGraphResult(:final graph) => graph,
      SparqlSelectResults() => throw SparqlUnexpectedResultException(
        method: form,
        expectedForm: form,
        actualKind: 'SELECT',
        target: 'oxigraph://memory',
        cause: 'Query returned SELECT bindings instead of an RDF graph.',
      ),
      SparqlAskResult() => throw SparqlUnexpectedResultException(
        method: form,
        expectedForm: form,
        actualKind: 'ASK',
        target: 'oxigraph://memory',
        cause: 'Query returned a boolean ASK result instead of an RDF graph.',
      ),
    };
  }

  Future<T> _withHandleAddress<T>(T Function(int address) action) async {
    if (_isClosed) {
      throw StateError('OxigraphStore has already been closed.');
    }
    final address = _handle.address;
    _inFlight++;
    try {
      return await Isolate.run(() => action(address));
    } finally {
      _inFlight--;
      if (_inFlight == 0) {
        _drainCompleter?.complete();
      }
    }
  }

  @override
  Future<void> close() {
    if (_closeFuture != null) {
      return _closeFuture!;
    }
    _isClosed = true;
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

int _executeLengthIsolate(int handleAddr) {
  final count = oxi_store_len(Pointer<OxiStoreHandle>.fromAddress(handleAddr));
  if (count < 0) {
    throw StateError('Failed to read Oxigraph store quad count.');
  }
  return count;
}

void _executeUpdateIsolate(int handleAddr, String sparql) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final utf8Bytes = utf8.encode(sparql);
  final inPtr = calloc<Uint8>(utf8Bytes.isEmpty ? 1 : utf8Bytes.length);
  final outBuf = calloc<OxiBuffer>();
  try {
    if (utf8Bytes.isNotEmpty) {
      inPtr.asTypedList(utf8Bytes.length).setAll(0, utf8Bytes);
    }
    final status = oxi_store_update(handle, inPtr, utf8Bytes.length, outBuf);
    final payload = _takeRustBuffer(outBuf);
    if (status != 0) {
      throw FormatException(utf8.decode(payload, allowMalformed: true), sparql);
    }
  } finally {
    calloc.free(inPtr);
    calloc.free(outBuf);
  }
}

SparqlQueryResult _executeQueryIsolate(int handleAddr, String sparql) {
  final handle = Pointer<OxiStoreHandle>.fromAddress(handleAddr);
  final utf8Bytes = utf8.encode(sparql);
  final inPtr = calloc<Uint8>(utf8Bytes.isEmpty ? 1 : utf8Bytes.length);
  final outBuf = calloc<OxiBuffer>();
  try {
    if (utf8Bytes.isNotEmpty) {
      inPtr.asTypedList(utf8Bytes.length).setAll(0, utf8Bytes);
    }
    final status = oxi_store_query(handle, inPtr, utf8Bytes.length, outBuf);
    final payload = _takeRustBuffer(outBuf);
    if (status < 0) {
      throw FormatException(utf8.decode(payload, allowMalformed: true), sparql);
    }
    if (status == 0) {
      return sparqlJsonResults.decodeUtf8(payload);
    }
    final graph = ntriples.decode(const Utf8Decoder().convert(payload));
    return SparqlGraphResult(graph);
  } finally {
    calloc.free(inPtr);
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
