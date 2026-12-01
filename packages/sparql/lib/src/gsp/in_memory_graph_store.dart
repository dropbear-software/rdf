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

import 'graph_store.dart';
import 'gsp_target.dart';

/// Snapshot-isolated in-memory [GraphStore] backed by a private
/// [InMemoryDataset] with quad-store named-graph lifecycle semantics.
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
  /// Throws [ArgumentError] if [baseIri] is not an absolute IRI without query
  /// parameters or cannot be converted to an ASCII URI string via
  /// [Iri.toUriString].
  InMemoryGraphStore({Dataset? initialDataset, Iri? baseIri})
    : _mintPrefix = _validateAndNormalizeMintPrefix(baseIri) {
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

  static String _validateAndNormalizeMintPrefix(Iri? baseIri) {
    final effective = baseIri ?? _defaultBaseIri;
    if (!effective.isAbsoluteIri || effective.hasQuery) {
      throw ArgumentError.value(
        baseIri,
        'baseIri',
        'baseIri must be an absolute IRI without query or fragment components.',
      );
    }
    try {
      effective.toUriString();
    } on UnsupportedError catch (e) {
      throw ArgumentError.value(baseIri, 'baseIri', e.message);
    }
    return effective.path.endsWith('/')
        ? effective.value
        : '${effective.value}/';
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

  @override
  Future<Graph?> get(GspGraphTarget target) async {
    _checkOpen();
    switch (target) {
      case GspDefaultGraphTarget():
        return UnmodifiableGraphView(
          InMemoryGraph(_dataset.defaultGraph.triples),
        );
      case GspNamedGraphTarget(:final iri):
        final term = IriTerm(iri);
        if (!_dataset.containsNamedGraph(term)) {
          return null;
        }
        return UnmodifiableGraphView(
          InMemoryGraph(_dataset.namedGraph(term).triples),
        );
    }
  }

  @override
  Future<GraphHeadInfo?> head(GspGraphTarget target) async {
    _checkOpen();
    switch (target) {
      case GspDefaultGraphTarget():
        return GraphHeadInfo(
          minimumProfile: _dataset.defaultGraph.minimumProfile,
        );
      case GspNamedGraphTarget(:final iri):
        final term = IriTerm(iri);
        if (!_dataset.containsNamedGraph(term)) {
          return null;
        }
        return GraphHeadInfo(
          minimumProfile: _dataset.namedGraph(term).minimumProfile,
        );
    }
  }

  @override
  Future<GraphWriteOutcome> put(GspGraphTarget target, Graph graph) async {
    _checkOpen();
    final copied = graph.triples.toList(growable: false);
    switch (target) {
      case GspDefaultGraphTarget():
        _dataset.defaultGraph
          ..clear()
          ..addAll(copied);
        return GraphWriteOutcome.updated;
      case GspNamedGraphTarget(:final iri):
        final term = IriTerm(iri);
        final existed = _dataset.containsNamedGraph(term);
        if (copied.isEmpty) {
          _dataset.removeNamedGraph(term);
          return GraphWriteOutcome.updated;
        }
        _dataset.namedGraph(term)
          ..clear()
          ..addAll(copied);
        return existed ? GraphWriteOutcome.updated : GraphWriteOutcome.created;
    }
  }

  @override
  Future<GraphWriteOutcome> merge(GspGraphTarget target, Graph graph) async {
    _checkOpen();
    switch (target) {
      case GspDefaultGraphTarget():
        if (graph.isNotEmpty) {
          _dataset.defaultGraph.mergeFrom(graph);
        }
        return GraphWriteOutcome.updated;
      case GspNamedGraphTarget(:final iri):
        if (graph.isEmpty) {
          return GraphWriteOutcome.updated;
        }
        final term = IriTerm(iri);
        final existed = _dataset.containsNamedGraph(term);
        _dataset.namedGraph(term).mergeFrom(graph);
        return existed ? GraphWriteOutcome.updated : GraphWriteOutcome.created;
    }
  }

  @override
  Future<Iri> create(Graph graph) async {
    _checkOpen();
    if (graph.isEmpty) {
      throw ArgumentError.value(
        graph,
        'graph',
        'GraphStore.create requires a non-empty Graph under quad-store semantics.',
      );
    }
    final copied = graph.triples.toList(growable: false);
    while (true) {
      final minted = Iri.parse('$_mintPrefix${_randomHex32()}');
      final term = IriTerm(minted);
      if (!_dataset.containsNamedGraph(term)) {
        _dataset.namedGraph(term).addAll(copied);
        return minted;
      }
    }
  }

  @override
  Future<GraphDeleteOutcome> delete(GspGraphTarget target) async {
    _checkOpen();
    switch (target) {
      case GspDefaultGraphTarget():
        _dataset.defaultGraph.clear();
        return GraphDeleteOutcome.deleted;
      case GspNamedGraphTarget(:final iri):
        return _dataset.removeNamedGraph(IriTerm(iri))
            ? GraphDeleteOutcome.deleted
            : GraphDeleteOutcome.notFound;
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
