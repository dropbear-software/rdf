import 'dart:math';

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show
        Dataset,
        Graph,
        InMemoryDataset,
        InMemoryGraph,
        IriTerm,
        UnmodifiableGraphView;

import '../sparql_iri_utils.dart' show validateMintBaseIri;
import 'graph_store.dart';
import 'gsp_target.dart';

/// Snapshot-isolated in-memory [GraphStore] backed by a private
/// [InMemoryDataset] with quad-store named-graph lifecycle semantics and
/// synchronous precondition checks.
final class InMemoryGraphStore implements GraphStore {
  static final Iri _defaultBaseIri = Iri.parse(
    'https://sparql.invalid/.well-known/genid',
  );
  static const String _hexDigits = '0123456789abcdef';

  final InMemoryDataset _dataset = InMemoryDataset();
  final String _mintPrefix;
  final Random _rng = _createRandom();
  bool _isClosed = false;

  /// Creates an in-memory graph store optionally seeded from [initialDataset]
  /// (ignoring any `BlankNode`-named graphs) and minting [create] IRIs under
  /// [baseIri] (defaulting to `https://sparql.invalid/.well-known/genid`).
  ///
  /// Throws [ArgumentError] if [baseIri] is not an absolute IRI without
  /// `userInfo`, `?query`, or `#fragment` components, or cannot be converted to
  /// an ASCII URI string via [Iri.toUriString].
  InMemoryGraphStore({Dataset? initialDataset, Iri? baseIri})
    : _mintPrefix = validateMintBaseIri(baseIri ?? _defaultBaseIri) {
    if (initialDataset != null) {
      if (initialDataset.defaultGraph.isNotEmpty) {
        _dataset.defaultGraph.addAll(initialDataset.defaultGraph.triples);
      }
      for (final name in initialDataset.namedGraphNames.whereType<IriTerm>()) {
        _dataset
            .namedGraph(name)
            .addAll(initialDataset.namedGraph(name).triples);
      }
    }
  }

  static Random _createRandom() {
    try {
      return Random.secure();
    } on UnsupportedError {
      return Random();
    }
  }

  void _checkOpen() {
    if (_isClosed) {
      throw StateError('GraphStore has already been closed.');
    }
  }

  void _checkTimeout(Duration? timeout) {
    if (timeout != null && timeout <= Duration.zero) {
      throw RangeError.value(
        timeout.inMicroseconds,
        'timeout',
        'timeout must be greater than Duration.zero.',
      );
    }
  }

  // Note: Public methods are intentionally non-`async` outer wrappers so
  // `_checkOpen()`, `_checkTimeout(timeout)`, `graph.isEmpty`, and `baseIri`
  // preconditions throw synchronously at the call site.

  @override
  Future<Graph?> get(GspGraphTarget target, {Duration? timeout}) {
    _checkOpen();
    _checkTimeout(timeout);
    switch (target) {
      case GspDefaultGraphTarget():
        return Future<Graph?>.value(
          UnmodifiableGraphView(InMemoryGraph(_dataset.defaultGraph.triples)),
        );
      case GspNamedGraphTarget(:final iri):
        final term = IriTerm(iri);
        if (!_dataset.containsNamedGraph(term)) {
          return Future<Graph?>.value(null);
        }
        return Future<Graph?>.value(
          UnmodifiableGraphView(
            InMemoryGraph(_dataset.namedGraph(term).triples),
          ),
        );
    }
  }

  @override
  Future<GraphHeadInfo?> head(GspGraphTarget target, {Duration? timeout}) {
    _checkOpen();
    _checkTimeout(timeout);
    switch (target) {
      case GspDefaultGraphTarget():
        return Future<GraphHeadInfo?>.value(
          GraphHeadInfo(minimumProfile: _dataset.defaultGraph.minimumProfile),
        );
      case GspNamedGraphTarget(:final iri):
        final term = IriTerm(iri);
        if (!_dataset.containsNamedGraph(term)) {
          return Future<GraphHeadInfo?>.value(null);
        }
        return Future<GraphHeadInfo?>.value(
          GraphHeadInfo(
            minimumProfile: _dataset.namedGraph(term).minimumProfile,
          ),
        );
    }
  }

  @override
  Future<GraphWriteOutcome> put(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) {
    _checkOpen();
    _checkTimeout(timeout);
    final copied = graph.triples.toList(growable: false);
    switch (target) {
      case GspDefaultGraphTarget():
        _dataset.defaultGraph
          ..clear()
          ..addAll(copied);
        return Future<GraphWriteOutcome>.value(GraphWriteOutcome.updated);
      case GspNamedGraphTarget(:final iri):
        final term = IriTerm(iri);
        final existed = _dataset.containsNamedGraph(term);
        if (copied.isEmpty) {
          _dataset.removeNamedGraph(term);
          return Future<GraphWriteOutcome>.value(GraphWriteOutcome.updated);
        }
        _dataset.namedGraph(term)
          ..clear()
          ..addAll(copied);
        return Future<GraphWriteOutcome>.value(
          existed ? GraphWriteOutcome.updated : GraphWriteOutcome.created,
        );
    }
  }

  @override
  Future<GraphWriteOutcome> merge(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) {
    _checkOpen();
    _checkTimeout(timeout);
    switch (target) {
      case GspDefaultGraphTarget():
        if (graph.isNotEmpty) {
          _dataset.defaultGraph.mergeFrom(graph);
        }
        return Future<GraphWriteOutcome>.value(GraphWriteOutcome.updated);
      case GspNamedGraphTarget(:final iri):
        if (graph.isEmpty) {
          return Future<GraphWriteOutcome>.value(GraphWriteOutcome.updated);
        }
        final term = IriTerm(iri);
        final existed = _dataset.containsNamedGraph(term);
        _dataset.namedGraph(term).mergeFrom(graph);
        return Future<GraphWriteOutcome>.value(
          existed ? GraphWriteOutcome.updated : GraphWriteOutcome.created,
        );
    }
  }

  @override
  Future<Iri> create(Graph graph, {Iri? baseIri, Duration? timeout}) {
    _checkOpen();
    _checkTimeout(timeout);
    if (graph.isEmpty) {
      throw ArgumentError.value(
        graph,
        'graph',
        'GraphStore.create requires a non-empty Graph under quad-store semantics.',
      );
    }
    final prefix = baseIri == null ? _mintPrefix : validateMintBaseIri(baseIri);
    final copied = graph.triples.toList(growable: false);
    while (true) {
      final minted = Iri.parse('$prefix${_randomHex32()}');
      final term = IriTerm(minted);
      if (!_dataset.containsNamedGraph(term)) {
        _dataset.namedGraph(term).addAll(copied);
        return Future<Iri>.value(minted);
      }
    }
  }

  @override
  Future<GraphDeleteOutcome> delete(
    GspGraphTarget target, {
    Duration? timeout,
  }) {
    _checkOpen();
    _checkTimeout(timeout);
    switch (target) {
      case GspDefaultGraphTarget():
        _dataset.defaultGraph.clear();
        return Future<GraphDeleteOutcome>.value(GraphDeleteOutcome.deleted);
      case GspNamedGraphTarget(:final iri):
        return Future<GraphDeleteOutcome>.value(
          _dataset.removeNamedGraph(IriTerm(iri))
              ? GraphDeleteOutcome.deleted
              : GraphDeleteOutcome.notFound,
        );
    }
  }

  @override
  Future<void> close() async {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    _dataset.clear();
  }

  String _randomHex32() {
    final buf = StringBuffer();
    for (var i = 0; i < 16; i++) {
      final byte = _rng.nextInt(256);
      buf
        ..writeCharCode(_hexDigits.codeUnitAt(byte >> 4))
        ..writeCharCode(_hexDigits.codeUnitAt(byte & 0x0F));
    }
    return buf.toString();
  }
}
