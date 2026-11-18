import 'dart:collection';

import 'graph.dart';
import 'model.dart';

/// Three-state graph selector for [Dataset] quad queries, preventing `null`
/// from colliding between "default graph only" and "wildcard across all
/// graphs".
sealed class GraphTarget {
  /// Creates a [GraphTarget].
  const GraphTarget();

  /// Matches quads across both the default graph and all named graphs.
  static const GraphTarget all = AllGraphsTarget._();

  /// Matches quads strictly in the default graph (`graphName == null`).
  static const GraphTarget defaultGraph = DefaultGraphTarget._();

  /// Matches quads strictly in named graph [graphName].
  const factory GraphTarget.named(RdfGraphName graphName) = NamedGraphTarget;

  /// Maps `null` to [GraphTarget.defaultGraph] and non-null [name] to
  /// `GraphTarget.named(name)`.
  factory GraphTarget.fromGraphName(RdfGraphName? name) =>
      name == null ? GraphTarget.defaultGraph : NamedGraphTarget(name);
}

/// Wildcard [GraphTarget] matching all graphs in a [Dataset].
final class AllGraphsTarget extends GraphTarget {
  const AllGraphsTarget._();

  @override
  String toString() => 'GraphTarget.all';
}

/// [GraphTarget] matching strictly a [Dataset]'s default graph.
final class DefaultGraphTarget extends GraphTarget {
  const DefaultGraphTarget._();

  @override
  String toString() => 'GraphTarget.defaultGraph';
}

/// [GraphTarget] matching strictly the named graph identified by [graphName].
final class NamedGraphTarget extends GraphTarget {
  /// Target named graph key ([IriTerm] or [BlankNode]).
  final RdfGraphName graphName;

  /// Creates a [NamedGraphTarget] for [graphName].
  const NamedGraphTarget(this.graphName);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NamedGraphTarget && graphName == other.graphName);

  @override
  int get hashCode => Object.hash(NamedGraphTarget, graphName);

  @override
  String toString() => 'GraphTarget.named($graphName)';
}

/// Synchronous quad-consistent W3C RDF 1.2 Dataset contract (Concepts §4).
///
/// Automatically prunes named graphs whenever their last triple is removed so
/// quad mutations are invertible and [containsSameQuads] aligns with exact
/// structural dataset equality. Retains [Object] reference identity for [==]
/// and [hashCode]. Use `package:rdf_dart/nquads.dart` or
/// `package:rdf_dart/trig.dart` for W3C N-Quads and TriG parsing and
/// serialization.
abstract interface class Dataset {
  /// Creates a mutable indexed in-memory [Dataset], optionally populated with
  /// [quads].
  factory Dataset([Iterable<Quad>? quads]) = InMemoryDataset;

  /// Total number of distinct quads across [defaultGraph] and all named graphs.
  int get length;

  /// Whether this dataset contains zero quads.
  bool get isEmpty;

  /// Whether this dataset contains at least one quad.
  bool get isNotEmpty;

  /// Whether every quad in [quads] (including each non-empty named graph's
  /// [RdfGraphName]) is ground.
  bool get isGround;

  /// Minimum W3C RDF version profile required to represent all quads in this
  /// dataset.
  RdfVersionProfile get minimumProfile;

  /// Live default [Graph] owned by this dataset (wrapped in
  /// [UnmodifiableGraphView] on read-only dataset views).
  Graph get defaultGraph;

  /// Live unmodifiable [Set] view of currently non-empty named-graph keys.
  Set<RdfGraphName> get namedGraphNames;

  /// Returns a live name-bound [Graph] view for [name]: reads as empty when
  /// [name] is absent, auto-registers [name] in [namedGraphNames] when a triple
  /// is added, and auto-prunes [name] when its last triple is removed while
  /// remaining valid for subsequent reuse.
  Graph namedGraph(RdfGraphName name);

  /// Whether [name] currently identifies a non-empty named graph in this
  /// dataset.
  bool containsNamedGraph(RdfGraphName name);

  /// Live unmodifiable [Set] view over all quads across [defaultGraph] and all
  /// named graphs.
  Set<Quad> get quads;

  /// Whether [quad] is present in this dataset.
  bool containsQuad(Quad quad);

  /// Yields all quads matching `(subject?, predicate?, object?)` within
  /// [graph] (`GraphTarget.all` by default).
  Iterable<Quad> matchQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  });

  /// Inserts [quad] into this dataset, returning `true` if [quad] was not
  /// already present.
  bool addQuad(Quad quad);

  /// Inserts all [quads] into this dataset (RDF Dataset Union, preserving
  /// [BlankNode] instances).
  void addAllQuads(Iterable<Quad> quads);

  /// RDF Dataset Merge (W3C RDF 1.2 Semantics §10): copies [other]'s quads into
  /// this dataset while replacing every [BlankNode] in [other] (across
  /// [defaultGraph], named-graph triples, nested [TripleTerm]s, and [BlankNode]
  /// graph names) with a fresh [BlankNode], returning the applied remapping.
  Map<BlankNode, BlankNode> mergeFromDataset(Dataset other);

  /// Removes [quad] from this dataset, returning `true` if it was present
  /// (auto-pruning `quad.graphName` if its last triple was removed).
  bool removeQuad(Quad quad);

  /// Removes all quads matching `(subject?, predicate?, object?)` within
  /// [graph] and returns the number of removed quads.
  int removeMatchingQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  });

  /// Removes all triples from named graph [name] (auto-pruning [name]),
  /// returning `true` if [name] was non-empty.
  bool removeNamedGraph(RdfGraphName name);

  /// Removes all quads from [defaultGraph] and all named graphs.
  void clear();

  /// Exact `O(N)` quad-set equality (requires identical [BlankNode] instances).
  bool containsSameQuads(Dataset other);

  /// Returns a zero-copy live read-only view wrapping [defaultGraph] and every
  /// [namedGraph] in [UnmodifiableGraphView] (returning `this` if already an
  /// [UnmodifiableDatasetView]).
  Dataset asUnmodifiable();
}

/// Indexed in-memory implementation of [Dataset] owning a default
/// [InMemoryGraph] and auto-pruned named [InMemoryGraph]s.
final class InMemoryDataset implements Dataset {
  late final InMemoryGraph _defaultGraph = createDatasetOwnedGraph(
    _onDefaultGraphDelta,
  );

  final LinkedHashMap<RdfGraphName, InMemoryGraph> _namedGraphs =
      LinkedHashMap<RdfGraphName, InMemoryGraph>();

  int _totalQuads = 0;
  int _nonGroundTripleCount = 0;
  int _blankGraphNameCount = 0;
  int _dirLangTripleCount = 0;
  int _tripleTermTripleCount = 0;
  int _modificationCount = 0;

  late final Set<RdfGraphName> _namedGraphNamesView = _NamedGraphNamesSetView(
    this,
  );
  late final Set<Quad> _quadsView = _DatasetQuadsSetView(this);

  /// Creates a mutable [InMemoryDataset], optionally populated with [quads].
  InMemoryDataset([Iterable<Quad>? quads]) {
    if (quads != null) {
      addAllQuads(quads);
    }
  }

  void _onDefaultGraphDelta({
    required int quadDelta,
    required int nonGroundTripleDelta,
    required int dirLangTripleDelta,
    required int tripleTermTripleDelta,
  }) {
    _totalQuads += quadDelta;
    _nonGroundTripleCount += nonGroundTripleDelta;
    _dirLangTripleCount += dirLangTripleDelta;
    _tripleTermTripleCount += tripleTermTripleDelta;
    _modificationCount++;
  }

  void _onNamedGraphDelta(
    RdfGraphName name,
    InMemoryGraph graph, {
    required int quadDelta,
    required int nonGroundTripleDelta,
    required int dirLangTripleDelta,
    required int tripleTermTripleDelta,
  }) {
    if (graph.isNotEmpty) {
      if (!_namedGraphs.containsKey(name)) {
        _namedGraphs[name] = graph;
        if (name is BlankNode) {
          _blankGraphNameCount++;
        }
      }
    } else if (_namedGraphs.remove(name) != null) {
      if (name is BlankNode) {
        _blankGraphNameCount--;
      }
    }

    _totalQuads += quadDelta;
    _nonGroundTripleCount += nonGroundTripleDelta;
    _dirLangTripleCount += dirLangTripleDelta;
    _tripleTermTripleCount += tripleTermTripleDelta;
    _modificationCount++;
  }

  InMemoryGraph _getOrCreateNamedGraph(RdfGraphName name) {
    final existing = _namedGraphs[name];
    if (existing != null) {
      return existing;
    }
    late final InMemoryGraph created;
    created = createDatasetOwnedGraph(
      ({
        required quadDelta,
        required nonGroundTripleDelta,
        required dirLangTripleDelta,
        required tripleTermTripleDelta,
      }) => _onNamedGraphDelta(
        name,
        created,
        quadDelta: quadDelta,
        nonGroundTripleDelta: nonGroundTripleDelta,
        dirLangTripleDelta: dirLangTripleDelta,
        tripleTermTripleDelta: tripleTermTripleDelta,
      ),
    );
    return created;
  }

  @override
  int get length => _totalQuads;

  @override
  bool get isEmpty => _totalQuads == 0;

  @override
  bool get isNotEmpty => _totalQuads > 0;

  @override
  bool get isGround => _nonGroundTripleCount == 0 && _blankGraphNameCount == 0;

  @override
  RdfVersionProfile get minimumProfile {
    if (_tripleTermTripleCount > 0) {
      return RdfVersionProfile.rdf12;
    }
    if (_dirLangTripleCount > 0) {
      return RdfVersionProfile.rdf12Basic;
    }
    return RdfVersionProfile.rdf11;
  }

  @override
  Graph get defaultGraph => _defaultGraph;

  @override
  Set<RdfGraphName> get namedGraphNames => _namedGraphNamesView;

  @override
  Graph namedGraph(RdfGraphName name) => _DatasetNamedGraphView(this, name);

  @override
  bool containsNamedGraph(RdfGraphName name) => _namedGraphs.containsKey(name);

  @override
  Set<Quad> get quads => _quadsView;

  @override
  bool containsQuad(Quad quad) {
    final g = quad.graphName;
    if (g == null) {
      return _defaultGraph.contains(quad.triple);
    }
    final named = _namedGraphs[g];
    return named != null && named.contains(quad.triple);
  }

  @override
  Iterable<Quad> matchQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  }) => switch (graph) {
    DefaultGraphTarget() => ModCheckedIterable<Quad>(
      owner: this,
      readModCount: () => _modificationCount,
      buildIterator: () => _iterGraphQuads(
        _defaultGraph,
        null,
        subject: subject,
        predicate: predicate,
        object: object,
      ).iterator,
    ),
    NamedGraphTarget(:final graphName) => ModCheckedIterable<Quad>(
      owner: this,
      readModCount: () => _modificationCount,
      buildIterator: () {
        final target = _namedGraphs[graphName];
        if (target == null) {
          return const <Quad>[].iterator;
        }
        return _iterGraphQuads(
          target,
          graphName,
          subject: subject,
          predicate: predicate,
          object: object,
        ).iterator;
      },
    ),
    AllGraphsTarget() => ModCheckedIterable<Quad>(
      owner: this,
      readModCount: () => _modificationCount,
      buildIterator: () => _iterAllQuads(
        subject: subject,
        predicate: predicate,
        object: object,
      ).iterator,
    ),
  };

  Iterable<Quad> _iterGraphQuads(
    InMemoryGraph g,
    RdfGraphName? graphName, {
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) sync* {
    for (final triple in g.match(
      subject: subject,
      predicate: predicate,
      object: object,
    )) {
      yield Quad(triple, graphName);
    }
  }

  Iterable<Quad> _iterAllQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) sync* {
    yield* _iterGraphQuads(
      _defaultGraph,
      null,
      subject: subject,
      predicate: predicate,
      object: object,
    );
    for (final entry in _namedGraphs.entries) {
      yield* _iterGraphQuads(
        entry.value,
        entry.key,
        subject: subject,
        predicate: predicate,
        object: object,
      );
    }
  }

  @override
  bool addQuad(Quad quad) {
    final g = quad.graphName;
    if (g == null) {
      return _defaultGraph.add(quad.triple);
    }
    return _getOrCreateNamedGraph(g).add(quad.triple);
  }

  @override
  void addAllQuads(Iterable<Quad> quads) {
    for (final quad in quads) {
      addQuad(quad);
    }
  }

  @override
  Map<BlankNode, BlankNode> mergeFromDataset(Dataset other) {
    final Iterable<Quad> source = identical(this, _unwrapDataset(other))
        ? other.quads.toList(growable: false)
        : other.quads;
    final mapping = <BlankNode, BlankNode>{};
    for (final quad in source) {
      final g = quad.graphName;
      final RdfGraphName? mappedGraph = g is BlankNode
          ? mapping.putIfAbsent(g, () => BlankNode(g.debugLabel))
          : g;
      final mappedTriple = remapTripleBlankNodes(quad.triple, mapping);
      addQuad(Quad(mappedTriple, mappedGraph));
    }
    return mapping;
  }

  @override
  bool removeQuad(Quad quad) {
    final g = quad.graphName;
    if (g == null) {
      return _defaultGraph.remove(quad.triple);
    }
    final named = _namedGraphs[g];
    if (named == null) {
      return false;
    }
    return named.remove(quad.triple);
  }

  @override
  int removeMatchingQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  }) {
    if (subject == null &&
        predicate == null &&
        object == null &&
        graph is AllGraphsTarget) {
      final removed = _totalQuads;
      clear();
      return removed;
    }
    final toRemove = matchQuads(
      subject: subject,
      predicate: predicate,
      object: object,
      graph: graph,
    ).toList(growable: false);
    var count = 0;
    for (var i = 0; i < toRemove.length; i++) {
      if (removeQuad(toRemove[i])) {
        count++;
      }
    }
    return count;
  }

  @override
  bool removeNamedGraph(RdfGraphName name) {
    final existing = _namedGraphs[name];
    if (existing == null) {
      return false;
    }
    existing.clear();
    return true;
  }

  @override
  void clear() {
    if (_totalQuads == 0) {
      return;
    }
    _defaultGraph.clear();
    final activeGraphs = _namedGraphs.values.toList(growable: false);
    for (var i = 0; i < activeGraphs.length; i++) {
      activeGraphs[i].clear();
    }
  }

  @override
  bool containsSameQuads(Dataset other) {
    if (identical(this, other)) {
      return true;
    }
    if (length != other.length ||
        isGround != other.isGround ||
        minimumProfile != other.minimumProfile ||
        namedGraphNames.length != other.namedGraphNames.length) {
      return false;
    }
    if (!_defaultGraph.containsSameTriples(other.defaultGraph)) {
      return false;
    }
    for (final entry in _namedGraphs.entries) {
      if (!other.containsNamedGraph(entry.key) ||
          !entry.value.containsSameTriples(other.namedGraph(entry.key))) {
        return false;
      }
    }
    return true;
  }

  @override
  Dataset asUnmodifiable() => UnmodifiableDatasetView(this);

  @override
  String toString() =>
      'Dataset(quads: $length, namedGraphs: ${_namedGraphs.length})';
}

/// Zero-copy live read-only view over a backing [Dataset], wrapping
/// [defaultGraph] and every [namedGraph] in [UnmodifiableGraphView].
final class UnmodifiableDatasetView implements Dataset {
  final Dataset _source;

  /// Wraps [source] in a deep read-only [UnmodifiableDatasetView].
  UnmodifiableDatasetView(Dataset source)
    : _source = source is UnmodifiableDatasetView ? source._source : source;

  @override
  int get length => _source.length;

  @override
  bool get isEmpty => _source.isEmpty;

  @override
  bool get isNotEmpty => _source.isNotEmpty;

  @override
  bool get isGround => _source.isGround;

  @override
  RdfVersionProfile get minimumProfile => _source.minimumProfile;

  @override
  Graph get defaultGraph => _source.defaultGraph.asUnmodifiable();

  @override
  Set<RdfGraphName> get namedGraphNames => _source.namedGraphNames;

  @override
  Graph namedGraph(RdfGraphName name) =>
      _source.namedGraph(name).asUnmodifiable();

  @override
  bool containsNamedGraph(RdfGraphName name) =>
      _source.containsNamedGraph(name);

  @override
  Set<Quad> get quads => _source.quads;

  @override
  bool containsQuad(Quad quad) => _source.containsQuad(quad);

  @override
  Iterable<Quad> matchQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  }) => _source.matchQuads(
    subject: subject,
    predicate: predicate,
    object: object,
    graph: graph,
  );

  @override
  bool addQuad(Quad quad) =>
      throw UnsupportedError('Cannot modify an unmodifiable Dataset view.');

  @override
  void addAllQuads(Iterable<Quad> quads) =>
      throw UnsupportedError('Cannot modify an unmodifiable Dataset view.');

  @override
  Map<BlankNode, BlankNode> mergeFromDataset(Dataset other) =>
      throw UnsupportedError('Cannot modify an unmodifiable Dataset view.');

  @override
  bool removeQuad(Quad quad) =>
      throw UnsupportedError('Cannot modify an unmodifiable Dataset view.');

  @override
  int removeMatchingQuads({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
    GraphTarget graph = GraphTarget.all,
  }) => throw UnsupportedError('Cannot modify an unmodifiable Dataset view.');

  @override
  bool removeNamedGraph(RdfGraphName name) =>
      throw UnsupportedError('Cannot modify an unmodifiable Dataset view.');

  @override
  void clear() =>
      throw UnsupportedError('Cannot modify an unmodifiable Dataset view.');

  @override
  bool containsSameQuads(Dataset other) => _source.containsSameQuads(other);

  @override
  Dataset asUnmodifiable() => this;

  @override
  String toString() => _source.toString();
}

Dataset _unwrapDataset(Dataset d) =>
    d is UnmodifiableDatasetView ? d._source : d;

/// Dynamic name-bound [Graph] proxy returned by [InMemoryDataset.namedGraph].
///
/// Resolves `_dataset._namedGraphs[_name]` on every operation so multiple
/// handles acquired before insertion or retained across prune/re-insert cycles
/// remain synchronized without split-brain [InMemoryGraph] instances.
final class _DatasetNamedGraphView implements Graph, GraphViewUnwrapper {
  final InMemoryDataset _dataset;
  final RdfGraphName _name;
  late final Set<Triple> _triplesView = _DatasetNamedGraphTriplesSetView(this);

  _DatasetNamedGraphView(this._dataset, this._name);

  InMemoryGraph? get _backing => _dataset._namedGraphs[_name];

  @override
  Graph? get unwrappedMutableTarget => _backing;

  @override
  int get length => _backing?.length ?? 0;

  @override
  bool get isEmpty => _backing?.isEmpty ?? true;

  @override
  bool get isNotEmpty => _backing?.isNotEmpty ?? false;

  @override
  bool get isGround => _backing?.isGround ?? true;

  @override
  RdfVersionProfile get minimumProfile =>
      _backing?.minimumProfile ?? RdfVersionProfile.rdf11;

  @override
  Set<Triple> get triples => _triplesView;

  @override
  Iterable<RdfSubject> get subjects => ModCheckedIterable<RdfSubject>(
    owner: this,
    readModCount: () => _dataset._modificationCount,
    buildIterator: () => (_backing?.subjects ?? const <RdfSubject>[]).iterator,
  );

  @override
  Iterable<IriTerm> get predicates => ModCheckedIterable<IriTerm>(
    owner: this,
    readModCount: () => _dataset._modificationCount,
    buildIterator: () => (_backing?.predicates ?? const <IriTerm>[]).iterator,
  );

  @override
  Iterable<RdfTerm> get objects => ModCheckedIterable<RdfTerm>(
    owner: this,
    readModCount: () => _dataset._modificationCount,
    buildIterator: () => (_backing?.objects ?? const <RdfTerm>[]).iterator,
  );

  @override
  bool contains(Triple triple) => _backing?.contains(triple) ?? false;

  @override
  Iterable<Triple> match({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) => ModCheckedIterable<Triple>(
    owner: this,
    readModCount: () => _dataset._modificationCount,
    buildIterator: () {
      final b = _backing;
      if (b == null) {
        return const <Triple>[].iterator;
      }
      return b
          .match(subject: subject, predicate: predicate, object: object)
          .iterator;
    },
  );

  @override
  Iterable<RdfTerm> objectsOf(RdfSubject subject, IriTerm predicate) =>
      ModCheckedIterable<RdfTerm>(
        owner: this,
        readModCount: () => _dataset._modificationCount,
        buildIterator: () {
          final b = _backing;
          if (b == null) {
            return const <RdfTerm>[].iterator;
          }
          return b.objectsOf(subject, predicate).iterator;
        },
      );

  @override
  bool add(Triple triple) => _dataset._getOrCreateNamedGraph(_name).add(triple);

  @override
  void addAll(Iterable<Triple> triples) {
    for (final triple in triples) {
      add(triple);
    }
  }

  @override
  Map<BlankNode, BlankNode> mergeFrom(Graph other) {
    if (other.isEmpty) {
      return <BlankNode, BlankNode>{};
    }
    return _dataset._getOrCreateNamedGraph(_name).mergeFrom(other);
  }

  @override
  bool remove(Triple triple) => _backing?.remove(triple) ?? false;

  @override
  int removeMatching({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) =>
      _backing?.removeMatching(
        subject: subject,
        predicate: predicate,
        object: object,
      ) ??
      0;

  @override
  void clear() => _backing?.clear();

  @override
  bool containsSameTriples(Graph other) {
    if (identical(this, other)) {
      return true;
    }
    final b = _backing;
    if (b == null) {
      return other.isEmpty;
    }
    return b.containsSameTriples(other);
  }

  @override
  Graph asUnmodifiable() => UnmodifiableGraphView(this);

  @override
  String toString() => 'Graph(length: $length)';
}

final class _DatasetNamedGraphTriplesSetView extends SetBase<Triple> {
  final _DatasetNamedGraphView _view;

  _DatasetNamedGraphTriplesSetView(this._view);

  @override
  int get length => _view.length;

  @override
  bool contains(Object? element) =>
      element is Triple && _view.contains(element);

  @override
  Triple? lookup(Object? element) =>
      element is Triple ? _view._backing?.triples.lookup(element) : null;

  @override
  Iterator<Triple> get iterator => ModCheckedIterable<Triple>(
    owner: _view,
    readModCount: () => _view._dataset._modificationCount,
    buildIterator: () => (_view._backing?.triples ?? const <Triple>{}).iterator,
  ).iterator;

  @override
  Set<Triple> toSet() => Set<Triple>.of(this);

  @override
  bool add(Triple value) =>
      throw UnsupportedError('Cannot modify unmodifiable Graph.triples view.');

  @override
  bool remove(Object? value) =>
      throw UnsupportedError('Cannot modify unmodifiable Graph.triples view.');

  @override
  void clear() =>
      throw UnsupportedError('Cannot modify unmodifiable Graph.triples view.');
}

final class _NamedGraphNamesSetView extends SetBase<RdfGraphName> {
  final InMemoryDataset _dataset;

  _NamedGraphNamesSetView(this._dataset);

  @override
  int get length => _dataset._namedGraphs.length;

  @override
  bool contains(Object? element) =>
      element is RdfGraphName && _dataset._namedGraphs.containsKey(element);

  @override
  RdfGraphName? lookup(Object? element) =>
      (element is RdfGraphName && _dataset._namedGraphs.containsKey(element))
      ? element
      : null;

  @override
  Iterator<RdfGraphName> get iterator => ModCheckedIterable<RdfGraphName>(
    owner: _dataset,
    readModCount: () => _dataset._modificationCount,
    buildIterator: () => _dataset._namedGraphs.keys.iterator,
  ).iterator;

  @override
  Set<RdfGraphName> toSet() => Set<RdfGraphName>.of(this);

  @override
  bool add(RdfGraphName value) => throw UnsupportedError(
    'Cannot modify unmodifiable Dataset.namedGraphNames view.',
  );

  @override
  bool remove(Object? value) => throw UnsupportedError(
    'Cannot modify unmodifiable Dataset.namedGraphNames view.',
  );

  @override
  void clear() => throw UnsupportedError(
    'Cannot modify unmodifiable Dataset.namedGraphNames view.',
  );
}

final class _DatasetQuadsSetView extends SetBase<Quad> {
  final InMemoryDataset _dataset;

  _DatasetQuadsSetView(this._dataset);

  @override
  int get length => _dataset.length;

  @override
  bool contains(Object? element) =>
      element is Quad && _dataset.containsQuad(element);

  @override
  Quad? lookup(Object? element) {
    if (element is! Quad) {
      return null;
    }
    final g = element.graphName;
    if (g == null) {
      final stored = _dataset._defaultGraph.triples.lookup(element.triple);
      return stored != null ? Quad(stored) : null;
    }
    final named = _dataset._namedGraphs[g];
    if (named == null) {
      return null;
    }
    final stored = named.triples.lookup(element.triple);
    return stored != null ? Quad(stored, g) : null;
  }

  @override
  Iterator<Quad> get iterator => _dataset.matchQuads().iterator;

  @override
  Set<Quad> toSet() => Set<Quad>.of(this);

  @override
  bool add(Quad value) =>
      throw UnsupportedError('Cannot modify unmodifiable Dataset.quads view.');

  @override
  bool remove(Object? value) =>
      throw UnsupportedError('Cannot modify unmodifiable Dataset.quads view.');

  @override
  void clear() =>
      throw UnsupportedError('Cannot modify unmodifiable Dataset.quads view.');
}
