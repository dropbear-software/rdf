import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show Graph, findUnpairedSurrogateOffset, formatDiagnosticExcerpt;
import 'package:sparql/sparql.dart';

import 'ffi/bindings.dart' show oxi_rocksdb_is_supported;
import 'rdf_io_format.dart';
import 'storage_exception.dart';
import 'store_kernel.dart';

/// Embedded W3C RDF 1.2 and SPARQL 1.2 quad store backed by Oxigraph
/// (`v0.5.13`) over `dart:ffi`, supporting both pure-Rust in-memory datasets
/// ([OxigraphStore.memory]) and persistent RocksDB on-disk storage
/// ([OxigraphStore.open], [OxigraphStore.openReadOnly]).
///
/// Implements [SparqlQueryExecutor], [SparqlUpdateExecutor], and [GraphStore]
/// with bounded concurrent read isolates ([maxConcurrentQueries]), serialized
/// transactional updates and GSP writes with pre-commit cancellation rollback,
/// `O(log N)` single-quad prefix existence seeks, blank-node standardization
/// apart, bounded serialized result buffers ([maxResultBytes]) and per-graph
/// triple ceilings ([maxGraphTriples]), protocol dataset overrides,
/// path-scrubbed [OxigraphStorageException] diagnostics, and typed
/// [OxigraphStoreStateError] mode guards.
///
/// **Quad-store named-graph existence note:** Under [GraphStore] quad-store
/// semantics, a named graph exists if and only if it contains at least one
/// quad. Emptying a named graph via SPARQL `DELETE DATA` / `DELETE WHERE` or
/// `put(target, emptyGraph)` automatically makes [head] and [get] treat that
/// graph as absent (`null` / HTTP `404`), and an empty `CREATE GRAPH <g>`
/// remains absent on [head] / [get] until at least one triple is inserted.
final class OxigraphStore
    implements
        Finalizable,
        SparqlQueryExecutor,
        SparqlUpdateExecutor,
        GraphStore {
  /// Default maximum serialized `.srj` or RDF byte output per query or in-memory
  /// byte export (`16 MiB`).
  static const int defaultMaxResultBytes = 16 * 1024 * 1024;

  /// Default maximum triple count allowed per single-graph `GraphStore` read or
  /// write (`1,000,000` triples).
  static const int defaultMaxGraphTriples = 1000000;

  /// Default maximum concurrent read operations executing across worker
  /// isolates (`8`).
  static const int defaultMaxConcurrentQueries = 8;

  /// Default maximum open RocksDB file descriptors configured on
  /// [OxigraphStore.open] (`256`, minimum `48`).
  static const int defaultMaxOpenFiles = 256;

  /// Default maximum quad count allowed per MVCC transactional `load*` call
  /// (`500,000` quads).
  static const int defaultMaxTransactionalQuads = 500000;

  /// Default maximum memory target in megabytes for SST-staged `bulkLoad*`
  /// batches (`256 MiB`, minimum `16`).
  static const int defaultBulkLoadMaxMemoryMegabytes = 256;

  /// Default background SSTable encoder thread count for `bulkLoad*` (`2`,
  /// minimum `1`).
  static const int defaultBulkLoadThreads = 2;

  /// Whether this binary was compiled with RocksDB on-disk persistence enabled
  /// (`true` by default; `false` when built with
  /// `hooks.user_defines.oxigraph.rocksdb: false`).
  static bool get isRocksDbSupported => oxi_rocksdb_is_supported() != 0;

  /// Optional fragment- and credential-free service base [Iri] configured at
  /// store construction.
  ///
  /// Any `?query` component on [baseIri] is stripped before forwarding base
  /// resolution to SPARQL `query`, `update`, RDF `load*`/`bulkLoad*`, or
  /// `GraphStore.create` fallback so query tokens never enter persisted quads
  /// or diagnostic targets.
  final Iri? baseIri;

  /// Maximum serialized byte output allowed per query or byte export (`> 0`).
  final int maxResultBytes;

  /// Maximum triple count allowed per `GraphStore` operation (`> 0`).
  final int maxGraphTriples;

  /// Maximum concurrent read isolate permits (`> 0`).
  final int maxConcurrentQueries;

  /// Maximum quad count allowed per MVCC transactional `load*` call (`> 0`).
  final int maxTransactionalQuads;

  /// Whether this store is backed by an on-disk RocksDB directory (`true` for
  /// [OxigraphStore.open] and [OxigraphStore.openReadOnly]; `false` for
  /// [OxigraphStore.memory]).
  final bool isPersistent;

  /// Whether this store was opened in read-only snapshot mode via
  /// [OxigraphStore.openReadOnly].
  final bool isReadOnly;

  final Iri? _queryStrippedBaseIri;
  final StoreKernel _kernel;

  OxigraphStore._(
    this._kernel,
    this._queryStrippedBaseIri, {
    required this.baseIri,
    required this.maxResultBytes,
    required this.maxGraphTriples,
    required this.maxConcurrentQueries,
    required this.maxTransactionalQuads,
    required this.isPersistent,
    required this.isReadOnly,
  });

  /// Whether [close] has been called on this store.
  bool get isClosed => _kernel.isClosed;

  /// Creates a pure-Rust MVCC in-memory [OxigraphStore]
  /// (`isPersistent == false`, `isReadOnly == false`).
  ///
  /// Throws [RangeError] if [maxResultBytes], [maxGraphTriples],
  /// [maxConcurrentQueries], or [maxTransactionalQuads] is `<= 0`. Throws
  /// [ArgumentError] if [baseIri] carries a `#fragment` or authority
  /// `userInfo`.
  factory OxigraphStore.memory({
    Iri? baseIri,
    int maxResultBytes = defaultMaxResultBytes,
    int maxGraphTriples = defaultMaxGraphTriples,
    int maxConcurrentQueries = defaultMaxConcurrentQueries,
    int maxTransactionalQuads = defaultMaxTransactionalQuads,
  }) {
    _validateCommonQuotas(
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxConcurrentQueries: maxConcurrentQueries,
      maxTransactionalQuads: maxTransactionalQuads,
    );
    final (strippedBaseIri, redactedTarget) = _resolveStoreBaseIri(
      baseIri,
      defaultTarget: 'oxigraph://memory',
    );
    final kernel = StoreKernel.memory(
      redactedTarget: redactedTarget,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxTransactionalQuads: maxTransactionalQuads,
      maxConcurrentQueries: maxConcurrentQueries,
    );
    return OxigraphStore._(
      kernel,
      strippedBaseIri,
      baseIri: baseIri,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxConcurrentQueries: maxConcurrentQueries,
      maxTransactionalQuads: maxTransactionalQuads,
      isPersistent: false,
      isReadOnly: false,
    );
  }

  /// Opens or creates a persistent writable RocksDB-backed [OxigraphStore] at
  /// [path] on a worker isolate (`isPersistent == true`,
  /// `isReadOnly == false`).
  ///
  /// Missing ancestor directories of [path] are created automatically, RocksDB
  /// open file descriptors are bounded by [maxOpenFiles] (`>= 48`), and any
  /// `SIGKILL`-orphaned `bulk-<digits>.sst` staging files directly inside
  /// [path] are removed after acquiring RocksDB's exclusive `LOCK` file.
  ///
  /// **Upgrade note:** Opening an existing store created by an older Oxigraph
  /// format upgrades `oxversion` irreversibly in place; take a [backup] or
  /// `dumpFile` snapshot prior to opening existing directories after upgrading
  /// `package:oxigraph`.
  ///
  /// Throws synchronously:
  /// * [UnsupportedError] when `!isRocksDbSupported`.
  /// * [ArgumentError] (path-scrubbed) if [path] is empty/whitespace-only,
  ///   contains NUL (`U+0000`), or contains unpaired UTF-16 surrogates, or if
  ///   [baseIri] carries `#fragment` or `userInfo`.
  /// * [RangeError] if quota parameters are out of range (`maxOpenFiles < 48`,
  ///   other quotas `<= 0`, or non-null [timeout] `<= Duration.zero`).
  ///
  /// Rejects asynchronously with [OxigraphStorageException] (for example,
  /// [OxigraphStorageErrorCategory.lockHeld] on in-process or cross-process
  /// lock contention) or [SparqlEngineTimeoutException] (retaining the path
  /// lock in the background until the underlying C++ open and automatic close
  /// finish; back off before retrying [open] on [path]).
  static Future<OxigraphStore> open(
    String path, {
    Iri? baseIri,
    int maxResultBytes = defaultMaxResultBytes,
    int maxGraphTriples = defaultMaxGraphTriples,
    int maxConcurrentQueries = defaultMaxConcurrentQueries,
    int maxOpenFiles = defaultMaxOpenFiles,
    int maxTransactionalQuads = defaultMaxTransactionalQuads,
    Duration? timeout,
  }) {
    if (!isRocksDbSupported) {
      throw UnsupportedError(
        'RocksDB persistence is disabled in this build '
        '(hooks.user_defines.oxigraph.rocksdb: false).',
      );
    }
    _validatePath(path, 'path');
    _validateCommonQuotas(
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxConcurrentQueries: maxConcurrentQueries,
      maxTransactionalQuads: maxTransactionalQuads,
    );
    if (maxOpenFiles < 48) {
      throw RangeError.value(
        maxOpenFiles,
        'maxOpenFiles',
        'maxOpenFiles must be at least 48.',
      );
    }
    _validateTimeout(timeout);
    final (strippedBaseIri, redactedTarget) = _resolveStoreBaseIri(
      baseIri,
      defaultTarget: 'oxigraph://disk',
    );
    final clampedMaxOpenFiles = maxOpenFiles > 0x7fffffff
        ? 0x7fffffff
        : maxOpenFiles;
    return _openAsync(
      path: path,
      baseIri: baseIri,
      strippedBaseIri: strippedBaseIri,
      redactedTarget: redactedTarget,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxConcurrentQueries: maxConcurrentQueries,
      maxOpenFiles: clampedMaxOpenFiles,
      maxTransactionalQuads: maxTransactionalQuads,
      timeout: timeout,
    );
  }

  static Future<OxigraphStore> _openAsync({
    required String path,
    required Iri? baseIri,
    required Iri? strippedBaseIri,
    required String redactedTarget,
    required int maxResultBytes,
    required int maxGraphTriples,
    required int maxConcurrentQueries,
    required int maxOpenFiles,
    required int maxTransactionalQuads,
    required Duration? timeout,
  }) async {
    final kernel = await StoreKernel.open(
      path: path,
      maxOpenFiles: maxOpenFiles,
      redactedTarget: redactedTarget,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxTransactionalQuads: maxTransactionalQuads,
      maxConcurrentQueries: maxConcurrentQueries,
      timeout: timeout,
    );
    return OxigraphStore._(
      kernel,
      strippedBaseIri,
      baseIri: baseIri,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxConcurrentQueries: maxConcurrentQueries,
      maxTransactionalQuads: maxTransactionalQuads,
      isPersistent: true,
      isReadOnly: false,
    );
  }

  /// Opens an existing RocksDB-backed [OxigraphStore] at [path] in read-only
  /// snapshot mode on a worker isolate (`isPersistent == true`,
  /// `isReadOnly == true`).
  ///
  /// **Operational requirements:**
  /// * In-process conflicts against an active [OxigraphStore.open] writer on
  ///   the same canonical directory are rejected with
  ///   [OxigraphStorageException] ([OxigraphStorageErrorCategory.lockHeld]).
  ///   Because RocksDB's `open_read_only` ignores OS `LOCK` files across
  ///   separate processes, cross-process readers **must** open immutable
  ///   [backup] directories or offline stores (never a directory actively
  ///   written by another process).
  /// * Upstream `Store::open_read_only` retains RocksDB's `RLIMIT_NOFILE - 48`
  ///   descriptor ceiling; raise `RLIMIT_NOFILE` (`ulimit -n >= 4096`) or close
  ///   snapshot handles promptly when co-hosting with HTTP servers.
  /// * When serving a read-only store over HTTP, pass `updateExecutor: null` to
  ///   `SparqlHttpHandler` and reject `PUT`/`POST`/`DELETE` with `405` in front
  ///   of `GspHttpHandler`.
  static Future<OxigraphStore> openReadOnly(
    String path, {
    Iri? baseIri,
    int maxResultBytes = defaultMaxResultBytes,
    int maxGraphTriples = defaultMaxGraphTriples,
    int maxConcurrentQueries = defaultMaxConcurrentQueries,
    Duration? timeout,
  }) {
    if (!isRocksDbSupported) {
      throw UnsupportedError(
        'RocksDB persistence is disabled in this build '
        '(hooks.user_defines.oxigraph.rocksdb: false).',
      );
    }
    _validatePath(path, 'path');
    _validateCommonQuotas(
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxConcurrentQueries: maxConcurrentQueries,
      maxTransactionalQuads: defaultMaxTransactionalQuads,
    );
    _validateTimeout(timeout);
    final (strippedBaseIri, redactedTarget) = _resolveStoreBaseIri(
      baseIri,
      defaultTarget: 'oxigraph://disk',
    );
    return _openReadOnlyAsync(
      path: path,
      baseIri: baseIri,
      strippedBaseIri: strippedBaseIri,
      redactedTarget: redactedTarget,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxConcurrentQueries: maxConcurrentQueries,
      timeout: timeout,
    );
  }

  static Future<OxigraphStore> _openReadOnlyAsync({
    required String path,
    required Iri? baseIri,
    required Iri? strippedBaseIri,
    required String redactedTarget,
    required int maxResultBytes,
    required int maxGraphTriples,
    required int maxConcurrentQueries,
    required Duration? timeout,
  }) async {
    final kernel = await StoreKernel.openReadOnly(
      path: path,
      redactedTarget: redactedTarget,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxTransactionalQuads: defaultMaxTransactionalQuads,
      maxConcurrentQueries: maxConcurrentQueries,
      timeout: timeout,
    );
    return OxigraphStore._(
      kernel,
      strippedBaseIri,
      baseIri: baseIri,
      maxResultBytes: maxResultBytes,
      maxGraphTriples: maxGraphTriples,
      maxConcurrentQueries: maxConcurrentQueries,
      maxTransactionalQuads: defaultMaxTransactionalQuads,
      isPersistent: true,
      isReadOnly: true,
    );
  }

  /// Creates a consistent live RocksDB checkpoint backup of this persistent
  /// writable store at [targetDirectoryPath] (which must not already exist,
  /// while its parent directory must exist).
  ///
  /// Throws [OxigraphStoreStateError] synchronously if closed
  /// ([OxigraphStoreStateReason.closed]), in-memory
  /// ([OxigraphStoreStateReason.notPersistent]), or read-only
  /// ([OxigraphStoreStateReason.readOnly]).
  Future<void> backup(String targetDirectoryPath, {Duration? timeout}) {
    _checkPersistentWritable('backup');
    _validatePath(targetDirectoryPath, 'targetDirectoryPath');
    _validateTimeout(timeout);
    return _kernel.backup(targetDirectoryPath, timeout: timeout);
  }

  /// Flushes RocksDB memtables and write-ahead logs to disk.
  ///
  /// Throws [OxigraphStoreStateError] synchronously if closed
  /// ([OxigraphStoreStateReason.closed]), in-memory
  /// ([OxigraphStoreStateReason.notPersistent]), or read-only
  /// ([OxigraphStoreStateReason.readOnly]).
  Future<void> flush({Duration? timeout}) {
    _checkPersistentWritable('flush');
    _validateTimeout(timeout);
    return _kernel.flush(timeout: timeout);
  }

  /// Compacts all RocksDB column families on disk.
  ///
  /// **Maintenance note:** Compaction runs non-preemptibly in C++ across all 11
  /// RocksDB column families (taking minutes to hours on large stores) and
  /// retains the store's serialized write permit until compaction returns even
  /// if [timeout] detaches the returned [Future] early. Run during maintenance
  /// windows without short request timeouts.
  ///
  /// Throws [OxigraphStoreStateError] synchronously if closed
  /// ([OxigraphStoreStateReason.closed]), in-memory
  /// ([OxigraphStoreStateReason.notPersistent]), or read-only
  /// ([OxigraphStoreStateReason.readOnly]).
  Future<void> optimize({Duration? timeout}) {
    _checkPersistentWritable('optimize');
    _validateTimeout(timeout);
    return _kernel.optimize(timeout: timeout);
  }

  /// Returns the current number of quads stored across all graphs (`O(N)`
  /// non-cancellable snapshot key scan).
  ///
  /// Throws [OxigraphStoreStateError] synchronously if closed, or [RangeError]
  /// synchronously if non-null [timeout] `<= Duration.zero`.
  Future<int> length({Duration? timeout}) {
    _checkOpen();
    _validateTimeout(timeout);
    return _kernel.length(timeout: timeout);
  }

  @override
  Future<void> update(
    String update, {
    SparqlUpdateDataset? dataset,
    Duration? timeout,
  }) {
    _checkWritable('update');
    _validateTimeout(timeout);
    _validateSparqlText(update, 'update');
    return _kernel.update(
      sparql: update,
      baseIriStr: _queryStrippedBaseIri?.value ?? '',
      dataset: dataset,
      timeout: timeout,
    );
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
    return _kernel.query(
      sparql: query,
      baseIriStr: _queryStrippedBaseIri?.value ?? '',
      dataset: dataset,
      timeout: timeout,
    );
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
        target: _kernel.redactedTarget,
        cause: 'Query returned a boolean ASK result instead of SELECT rows.',
      ),
      SparqlGraphResult() => throw SparqlEngineUnexpectedResultException(
        operation: 'SELECT',
        expectedForm: 'SELECT',
        actualKind: 'GRAPH',
        target: _kernel.redactedTarget,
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
        target: _kernel.redactedTarget,
        cause:
            'Query returned SELECT bindings instead of a boolean ASK result.',
      ),
      SparqlGraphResult() => throw SparqlEngineUnexpectedResultException(
        operation: 'ASK',
        expectedForm: 'ASK',
        actualKind: 'GRAPH',
        target: _kernel.redactedTarget,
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
        target: _kernel.redactedTarget,
        cause: 'Query returned SELECT bindings instead of an RDF graph.',
      ),
      SparqlAskResult() => throw SparqlEngineUnexpectedResultException(
        operation: form,
        expectedForm: form,
        actualKind: 'ASK',
        target: _kernel.redactedTarget,
        cause: 'Query returned a boolean ASK result instead of an RDF graph.',
      ),
    };
  }

  @override
  Future<GraphHeadInfo?> head(GspGraphTarget target, {Duration? timeout}) {
    _checkOpen();
    _validateTimeout(timeout);
    return _kernel.gspHead(target, timeout: timeout);
  }

  /// Returns an unmodifiable detached snapshot of [target], or `null` when
  /// [target] is an absent [GspNamedGraphTarget].
  ///
  /// Bounded by both [maxGraphTriples] (`SparqlEngineQuotaException` with
  /// `limitName: 'maxGraphTriples'`) and [maxResultBytes]
  /// (`SparqlEngineQuotaException` with `limitName: 'maxResultBytes'`, shared
  /// with `CONSTRUCT` / `DESCRIBE` for internal FFI N-Triples transfer —
  /// roughly ~100,000 typical triples at the `16 MiB` default; raise
  /// [maxResultBytes] proportionally when serving larger single graphs).
  @override
  Future<Graph?> get(GspGraphTarget target, {Duration? timeout}) {
    _checkOpen();
    _validateTimeout(timeout);
    return _kernel.gspGet(target, timeout: timeout);
  }

  @override
  Future<GraphWriteOutcome> put(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) {
    _checkWritable('put');
    _validateTimeout(timeout);
    final tripleCount = graph.length;
    if (tripleCount > maxGraphTriples) {
      return Future<GraphWriteOutcome>.error(
        SparqlEngineQuotaException(
          limitName: 'maxGraphTriples',
          maxAllowed: maxGraphTriples,
          observed: tripleCount,
          target: _kernel.redactedTarget,
        ),
      );
    }
    final snapshot = graph.triples.toList(growable: false);
    return _kernel.gspPut(target, snapshot, timeout: timeout);
  }

  @override
  Future<GraphWriteOutcome> merge(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) {
    _checkWritable('merge');
    _validateTimeout(timeout);
    final tripleCount = graph.length;
    if (tripleCount > maxGraphTriples) {
      return Future<GraphWriteOutcome>.error(
        SparqlEngineQuotaException(
          limitName: 'maxGraphTriples',
          maxAllowed: maxGraphTriples,
          observed: tripleCount,
          target: _kernel.redactedTarget,
        ),
      );
    }
    final snapshot = graph.triples.toList(growable: false);
    return _kernel.gspMerge(target, snapshot, timeout: timeout);
  }

  /// Mints a fresh 128-bit CSPRNG named graph IRI containing a snapshot of
  /// non-empty [graph] (with blank nodes standardized apart).
  ///
  /// Mint prefix resolution follows three tiers:
  /// 1. Explicit per-call [baseIri] (must be a hierarchical absolute IRI with a
  ///    non-empty `host` or `'/'`-prefixed `path`, no `userInfo`, `?query`, or
  ///    `#fragment`, and an ASCII-convertible host via [Iri.toUriString];
  ///    non-hierarchical schemes such as `urn:` throw synchronous
  ///    [ArgumentError]).
  /// 2. Store-level `?query`-stripped [OxigraphStore.baseIri] when it satisfies
  ///    the same hierarchical mint-prefix rules.
  /// 3. Fallback `'https://sparql.invalid/.well-known/genid/'`.
  @override
  Future<Iri> create(Graph graph, {Iri? baseIri, Duration? timeout}) {
    _checkWritable('create');
    _validateTimeout(timeout);
    if (graph.isEmpty) {
      throw ArgumentError(
        'GraphStore.create requires a non-empty Graph under quad-store semantics.',
        'graph',
      );
    }
    final String mintPrefix;
    if (baseIri != null) {
      final formatted = _tryFormatMintBasePrefix(baseIri);
      if (formatted == null) {
        throw ArgumentError.value(
          baseIri,
          'baseIri',
          'baseIri must be a hierarchical absolute IRI without userInfo, '
              '?query, or #fragment and convertible via Iri.toUriString().',
        );
      }
      mintPrefix = formatted;
    } else {
      final storeBase = _queryStrippedBaseIri;
      mintPrefix =
          (storeBase != null ? _tryFormatMintBasePrefix(storeBase) : null) ??
          'https://sparql.invalid/.well-known/genid/';
    }
    final tripleCount = graph.length;
    if (tripleCount > maxGraphTriples) {
      return Future<Iri>.error(
        SparqlEngineQuotaException(
          limitName: 'maxGraphTriples',
          maxAllowed: maxGraphTriples,
          observed: tripleCount,
          target: _kernel.redactedTarget,
        ),
      );
    }
    final snapshot = graph.triples.toList(growable: false);
    return _kernel.gspCreate(mintPrefix, snapshot, timeout: timeout);
  }

  @override
  Future<GraphDeleteOutcome> delete(
    GspGraphTarget target, {
    Duration? timeout,
  }) {
    _checkWritable('delete');
    _validateTimeout(timeout);
    return _kernel.gspDelete(target, timeout: timeout);
  }

  /// Loads W3C RDF 1.2 dataset [bytes] (`N-Quads` or `TriG`) inside a
  /// cancellable MVCC transaction (capped by [maxTransactionalQuads], with
  /// blank nodes standardized apart).
  ///
  /// For multi-tens-of-megabytes or larger-than-RAM datasets, prefer streaming
  /// [loadFile] or (on persistent writable stores) [bulkLoadFile].
  Future<void> load(
    Uint8List bytes, {
    required RdfDatasetFormat format,
    Iri? baseIri,
    Duration? timeout,
  }) {
    _checkWritable('load');
    _validateTimeout(timeout);
    final effectiveBase = _resolvePerCallLoadBaseIri(baseIri);
    final frozen = TransferableTypedData.fromList(<Uint8List>[bytes]);
    return _kernel.loadBytes(
      operation: 'load',
      formatCode: rdfDatasetFormatCode(format),
      payload: frozen,
      baseIriStr: effectiveBase,
      target: null,
      timeout: timeout,
    );
  }

  /// Streams a W3C RDF 1.2 dataset file at [path] (`N-Quads` or `TriG`) inside
  /// a cancellable MVCC transaction (capped by [maxTransactionalQuads], with
  /// blank nodes standardized apart).
  ///
  /// When [format] is omitted, infers it via [RdfDatasetFormat.tryFromPath]
  /// (throwing a path-scrubbed [ArgumentError] if unrecognized). For datasets
  /// exceeding [maxTransactionalQuads], use [bulkLoadFile] on a persistent
  /// writable store.
  Future<void> loadFile(
    String path, {
    RdfDatasetFormat? format,
    Iri? baseIri,
    Duration? timeout,
  }) {
    _checkWritable('loadFile');
    _validatePath(path, 'path');
    final resolvedFormat = format ?? RdfDatasetFormat.tryFromPath(path);
    if (resolvedFormat == null) {
      throw ArgumentError(
        'Could not infer RdfDatasetFormat from file extension; '
            'specify format explicitly.',
        'format',
      );
    }
    _validateTimeout(timeout);
    final effectiveBase = _resolvePerCallLoadBaseIri(baseIri);
    return _kernel.loadFile(
      operation: 'loadFile',
      formatCode: rdfDatasetFormatCode(resolvedFormat),
      path: path,
      baseIriStr: effectiveBase,
      target: null,
      timeout: timeout,
    );
  }

  /// Loads W3C RDF 1.2 single-graph [bytes] (`N-Triples` or `Turtle`) into
  /// [target] inside a cancellable MVCC transaction (capped by
  /// [maxTransactionalQuads], with blank nodes standardized apart).
  Future<void> loadGraph(
    Uint8List bytes, {
    required GspGraphTarget target,
    required RdfGraphFormat format,
    Iri? baseIri,
    Duration? timeout,
  }) {
    _checkWritable('loadGraph');
    _validateTimeout(timeout);
    final effectiveBase = _resolvePerCallLoadBaseIri(baseIri);
    final frozen = TransferableTypedData.fromList(<Uint8List>[bytes]);
    return _kernel.loadBytes(
      operation: 'loadGraph',
      formatCode: rdfGraphFormatCode(format),
      payload: frozen,
      baseIriStr: effectiveBase,
      target: target,
      timeout: timeout,
    );
  }

  /// Streams a W3C RDF 1.2 single-graph file at [path] (`N-Triples` or
  /// `Turtle`) into [target] inside a cancellable MVCC transaction (capped by
  /// [maxTransactionalQuads], with blank nodes standardized apart).
  Future<void> loadGraphFile(
    String path, {
    required GspGraphTarget target,
    RdfGraphFormat? format,
    Iri? baseIri,
    Duration? timeout,
  }) {
    _checkWritable('loadGraphFile');
    _validatePath(path, 'path');
    final resolvedFormat = format ?? RdfGraphFormat.tryFromPath(path);
    if (resolvedFormat == null) {
      throw ArgumentError(
        'Could not infer RdfGraphFormat from file extension; '
            'specify format explicitly.',
        'format',
      );
    }
    _validateTimeout(timeout);
    final effectiveBase = _resolvePerCallLoadBaseIri(baseIri);
    return _kernel.loadFile(
      operation: 'loadGraphFile',
      formatCode: rdfGraphFormatCode(resolvedFormat),
      path: path,
      baseIriStr: effectiveBase,
      target: target,
      timeout: timeout,
    );
  }

  /// Loads a larger-than-RAM W3C RDF 1.2 dataset file at [path] (`N-Quads` or
  /// `TriG`) into a persistent writable RocksDB store using SSTable staging
  /// under an exclusive reader/writer fence.
  ///
  /// **Staging & memory characteristics:**
  /// * Requires ~`1x` temporary free disk headroom in the store directory for
  ///   staged `bulk-*.sst` files prior to atomic commit (all staged files are
  ///   unlinked automatically on syntax error, I/O failure, timeout, or
  ///   [close]).
  /// * [maxMemoryMegabytes] (`>= 16 && >= numThreads`, default `256`) sizes
  ///   batches assuming ~`1 KiB` per quad; lower [maxMemoryMegabytes]
  ///   proportionally for datasets with multi-kilobyte literals.
  /// * [renameBlankNodes] (`true` by default) preserves file-wide blank-node
  ///   co-references while standardizing blank nodes apart across loads at
  ///   `O(distinct_blank_nodes)` parser `HashMap` RAM cost; set
  ///   `renameBlankNodes: false` (`O(1)` parser blank-node RAM) for initial
  ///   loads into an empty store or pre-scoped dumps.
  ///
  /// Throws [OxigraphStoreStateError] synchronously if closed (`closed`),
  /// in-memory (`notPersistent`), or read-only (`readOnly`).
  Future<void> bulkLoadFile(
    String path, {
    RdfDatasetFormat? format,
    Iri? baseIri,
    bool renameBlankNodes = true,
    int maxMemoryMegabytes = defaultBulkLoadMaxMemoryMegabytes,
    int numThreads = defaultBulkLoadThreads,
    Duration? timeout,
  }) {
    _checkPersistentWritable('bulkLoadFile');
    _validatePath(path, 'path');
    final resolvedFormat = format ?? RdfDatasetFormat.tryFromPath(path);
    if (resolvedFormat == null) {
      throw ArgumentError(
        'Could not infer RdfDatasetFormat from file extension; '
            'specify format explicitly.',
        'format',
      );
    }
    _validateBulkLoadBounds(
      maxMemoryMegabytes: maxMemoryMegabytes,
      numThreads: numThreads,
    );
    _validateTimeout(timeout);
    final effectiveBase = _resolvePerCallLoadBaseIri(baseIri);
    return _kernel.bulkLoadFile(
      operation: 'bulkLoadFile',
      formatCode: rdfDatasetFormatCode(resolvedFormat),
      path: path,
      baseIriStr: effectiveBase,
      target: null,
      renameBlankNodes: renameBlankNodes,
      maxMemoryMegabytes: maxMemoryMegabytes,
      numThreads: numThreads,
      timeout: timeout,
    );
  }

  /// Loads a larger-than-RAM W3C RDF 1.2 single-graph file at [path]
  /// (`N-Triples` or `Turtle`) into [target] on a persistent writable RocksDB
  /// store using SSTable staging under an exclusive reader/writer fence.
  ///
  /// See [bulkLoadFile] for temporary disk staging, [maxMemoryMegabytes], and
  /// [renameBlankNodes] operational guidance.
  Future<void> bulkLoadGraphFile(
    String path, {
    required GspGraphTarget target,
    RdfGraphFormat? format,
    Iri? baseIri,
    bool renameBlankNodes = true,
    int maxMemoryMegabytes = defaultBulkLoadMaxMemoryMegabytes,
    int numThreads = defaultBulkLoadThreads,
    Duration? timeout,
  }) {
    _checkPersistentWritable('bulkLoadGraphFile');
    _validatePath(path, 'path');
    final resolvedFormat = format ?? RdfGraphFormat.tryFromPath(path);
    if (resolvedFormat == null) {
      throw ArgumentError(
        'Could not infer RdfGraphFormat from file extension; '
            'specify format explicitly.',
        'format',
      );
    }
    _validateBulkLoadBounds(
      maxMemoryMegabytes: maxMemoryMegabytes,
      numThreads: numThreads,
    );
    _validateTimeout(timeout);
    final effectiveBase = _resolvePerCallLoadBaseIri(baseIri);
    return _kernel.bulkLoadFile(
      operation: 'bulkLoadGraphFile',
      formatCode: rdfGraphFormatCode(resolvedFormat),
      path: path,
      baseIriStr: effectiveBase,
      target: target,
      renameBlankNodes: renameBlankNodes,
      maxMemoryMegabytes: maxMemoryMegabytes,
      numThreads: numThreads,
      timeout: timeout,
    );
  }

  /// Exports a consistent snapshot of all dataset quads in [format] as UTF-8
  /// bytes (bounded by [maxResultBytes]; use [dumpFile] for larger-than-RAM
  /// exports).
  Future<Uint8List> dumpBytes({
    required RdfDatasetFormat format,
    Duration? timeout,
  }) {
    _checkOpen();
    _validateTimeout(timeout);
    return _kernel.dumpBytes(
      operation: 'dumpBytes',
      formatCode: rdfDatasetFormatCode(format),
      target: null,
      timeout: timeout,
    );
  }

  /// Streams a consistent snapshot of all dataset quads to [path] using a
  /// sibling temporary file and atomic rename (unbounded by [maxResultBytes]).
  Future<void> dumpFile(
    String path, {
    RdfDatasetFormat? format,
    Duration? timeout,
  }) {
    _checkOpen();
    _validatePath(path, 'path');
    final resolvedFormat = format ?? RdfDatasetFormat.tryFromPath(path);
    if (resolvedFormat == null) {
      throw ArgumentError(
        'Could not infer RdfDatasetFormat from file extension; '
            'specify format explicitly.',
        'format',
      );
    }
    _validateTimeout(timeout);
    return _kernel.dumpFile(
      operation: 'dumpFile',
      formatCode: rdfDatasetFormatCode(resolvedFormat),
      path: path,
      target: null,
      timeout: timeout,
    );
  }

  /// Exports a consistent snapshot of [target] in [format] as UTF-8 bytes
  /// (bounded by [maxResultBytes]; serializes 0 triples / 0 bytes when a named
  /// graph contains no quads).
  Future<Uint8List> dumpGraphBytes({
    required GspGraphTarget target,
    required RdfGraphFormat format,
    Duration? timeout,
  }) {
    _checkOpen();
    _validateTimeout(timeout);
    return _kernel.dumpBytes(
      operation: 'dumpGraphBytes',
      formatCode: rdfGraphFormatCode(format),
      target: target,
      timeout: timeout,
    );
  }

  /// Streams a consistent snapshot of [target] to [path] using a sibling
  /// temporary file and atomic rename (unbounded by [maxResultBytes]).
  Future<void> dumpGraphFile(
    String path, {
    required GspGraphTarget target,
    RdfGraphFormat? format,
    Duration? timeout,
  }) {
    _checkOpen();
    _validatePath(path, 'path');
    final resolvedFormat = format ?? RdfGraphFormat.tryFromPath(path);
    if (resolvedFormat == null) {
      throw ArgumentError(
        'Could not infer RdfGraphFormat from file extension; '
            'specify format explicitly.',
        'format',
      );
    }
    _validateTimeout(timeout);
    return _kernel.dumpFile(
      operation: 'dumpGraphFile',
      formatCode: rdfGraphFormatCode(resolvedFormat),
      path: path,
      target: target,
      timeout: timeout,
    );
  }

  String _resolvePerCallLoadBaseIri(Iri? baseIri) {
    if (baseIri == null) {
      return _queryStrippedBaseIri?.value ?? '';
    }
    if (!baseIri.isAbsoluteIri || baseIri.hasFragment) {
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
    if (baseIri.hasQuery) {
      throw ArgumentError.value(
        baseIri,
        'baseIri',
        'Per-call load baseIri must not contain a ?query component.',
      );
    }
    return baseIri.value;
  }

  static void _validateBulkLoadBounds({
    required int maxMemoryMegabytes,
    required int numThreads,
  }) {
    if (numThreads < 1) {
      throw RangeError.value(
        numThreads,
        'numThreads',
        'numThreads must be at least 1.',
      );
    }
    if (maxMemoryMegabytes < 16 || maxMemoryMegabytes < numThreads) {
      throw RangeError.value(
        maxMemoryMegabytes,
        'maxMemoryMegabytes',
        'maxMemoryMegabytes must be at least 16 and >= numThreads.',
      );
    }
  }

  static String? _tryFormatMintBasePrefix(Iri iri) {
    if (!iri.isAbsoluteIri ||
        iri.hasUserInfo ||
        iri.hasQuery ||
        iri.hasFragment) {
      return null;
    }
    final hasNonEmptyHost = iri.host?.isNotEmpty ?? false;
    if (!hasNonEmptyHost && !iri.path.startsWith('/')) {
      return null;
    }
    try {
      iri.toUriString();
    } on UnsupportedError {
      return null;
    }
    final val = iri.value;
    return val.endsWith('/') ? val : '$val/';
  }

  @override
  Future<void> close() => _kernel.close();

  void _checkOpen() {
    if (_kernel.isClosed) {
      throw OxigraphStoreStateError(
        OxigraphStoreStateReason.closed,
        'OxigraphStore has already been closed.',
      );
    }
  }

  void _checkWritable(String operation) {
    _checkOpen();
    if (isReadOnly) {
      throw OxigraphStoreStateError(
        OxigraphStoreStateReason.readOnly,
        'Cannot execute $operation on a read-only OxigraphStore.',
      );
    }
  }

  void _checkPersistentWritable(String operation) {
    _checkOpen();
    if (!isPersistent) {
      throw OxigraphStoreStateError(
        OxigraphStoreStateReason.notPersistent,
        'Cannot execute $operation on an in-memory OxigraphStore.',
      );
    }
    if (isReadOnly) {
      throw OxigraphStoreStateError(
        OxigraphStoreStateReason.readOnly,
        'Cannot execute $operation on a read-only OxigraphStore.',
      );
    }
  }

  static void _validateCommonQuotas({
    required int maxResultBytes,
    required int maxGraphTriples,
    required int maxConcurrentQueries,
    required int maxTransactionalQuads,
  }) {
    if (maxResultBytes <= 0) {
      throw RangeError.value(
        maxResultBytes,
        'maxResultBytes',
        'maxResultBytes must be greater than zero.',
      );
    }
    if (maxGraphTriples <= 0) {
      throw RangeError.value(
        maxGraphTriples,
        'maxGraphTriples',
        'maxGraphTriples must be greater than zero.',
      );
    }
    if (maxConcurrentQueries <= 0) {
      throw RangeError.value(
        maxConcurrentQueries,
        'maxConcurrentQueries',
        'maxConcurrentQueries must be greater than zero.',
      );
    }
    if (maxTransactionalQuads <= 0) {
      throw RangeError.value(
        maxTransactionalQuads,
        'maxTransactionalQuads',
        'maxTransactionalQuads must be greater than zero.',
      );
    }
  }

  static (Iri?, String) _resolveStoreBaseIri(
    Iri? baseIri, {
    required String defaultTarget,
  }) {
    if (baseIri == null) {
      return (null, defaultTarget);
    }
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
    final raw = baseIri.value;
    final qIdx = raw.indexOf('?');
    final strippedIri = qIdx < 0 ? baseIri : Iri.parse(raw.substring(0, qIdx));
    final redacted = formatDiagnosticExcerpt(
      strippedIri.value,
      maxCodeUnits: 512,
    );
    return (strippedIri, redacted);
  }

  static void _validatePath(String path, String argName) {
    if (path.trim().isEmpty) {
      throw ArgumentError(
        'Filesystem path must not be empty or whitespace-only.',
        argName,
      );
    }
    for (var i = 0; i < path.length; i++) {
      if (path.codeUnitAt(i) == 0) {
        throw ArgumentError(
          'Filesystem path must not contain NUL (U+0000) characters.',
          argName,
        );
      }
    }
    if (findUnpairedSurrogateOffset(path) >= 0) {
      throw ArgumentError(
        'Filesystem path contains an unpaired UTF-16 surrogate.',
        argName,
      );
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
}
