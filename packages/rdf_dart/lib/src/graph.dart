import 'dart:collection';

import 'model.dart';

/// Callback notified in `O(1)` whenever an `InMemoryDataset`-owned
/// [InMemoryGraph] mutates its asserted triple set.
typedef DatasetGraphDeltaCallback = void Function({
  required int quadDelta,
  required int nonGroundTripleDelta,
  required int dirLangTripleDelta,
  required int tripleTermTripleDelta,
});

/// Minimum W3C RDF 1.2 Concepts (§1.10 & §2.1) version label required to
/// announce a [Graph] or `Dataset` in concrete syntax `VERSION` directives
/// (`package:rdf_dart/ntriples.dart`, `package:rdf_dart/nquads.dart`,
/// `package:rdf_dart/turtle.dart`, and `package:rdf_dart/trig.dart`) or HTTP
/// `Content-Type` `version=` parameters prior to streaming statements.
enum RdfVersionProfile {
  /// Uses neither `rdf:dirLangString` nor [TripleTerm] (compatible with RDF
  /// 1.1).
  rdf11('1.1'),

  /// Uses `rdf:dirLangString` without any [TripleTerm] (`'1.2-basic'`).
  rdf12Basic('1.2-basic'),

  /// Uses at least one [TripleTerm] (`'1.2'`).
  rdf12('1.2');

  /// Standard W3C RDF 1.2 Concepts §2.1 version label string.
  final String label;

  const RdfVersionProfile(this.label);
}

/// Synchronous W3C RDF 1.2 Graph contract (Concepts §3).
///
/// Retains [Object] reference identity for [==] and [hashCode] so mutable
/// [Graph] instances never corrupt `Set` or `Map` buckets; use
/// [containsSameTriples] for `O(N)` triple-set equality,
/// `areGraphsIsomorphic` (`package:rdf_dart/isomorphism.dart`) for blank-node
/// isomorphism, and `package:rdf_dart/ntriples.dart` or
/// `package:rdf_dart/turtle.dart` for W3C N-Triples and Turtle parsing and
/// serialization.
abstract interface class Graph {
  /// Creates a mutable indexed in-memory [Graph], optionally populated with
  /// [triples].
  factory Graph([Iterable<Triple>? triples]) = InMemoryGraph;

  /// Number of distinct asserted [Triple]s in this graph.
  int get length;

  /// Whether this graph contains zero asserted triples.
  bool get isEmpty;

  /// Whether this graph contains at least one asserted triple.
  bool get isNotEmpty;

  /// Whether every asserted triple in this graph is ground (`triple.isGround`).
  bool get isGround;

  /// Minimum W3C RDF version profile required to represent all asserted triples
  /// in this graph.
  RdfVersionProfile get minimumProfile;

  /// Live unmodifiable [Set] view over asserted triples in deterministic
  /// insertion order.
  Set<Triple> get triples;

  /// Distinct subjects appearing across asserted triples.
  Iterable<RdfSubject> get subjects;

  /// Distinct predicates appearing across asserted triples.
  Iterable<IriTerm> get predicates;

  /// Distinct objects appearing across asserted triples.
  Iterable<RdfTerm> get objects;

  /// Whether [triple] is asserted in this graph.
  bool contains(Triple triple);

  /// Yields all asserted triples matching the 8 `(subject?, predicate?,
  /// object?)` pattern combinations (`null` = wildcard).
  Iterable<Triple> match({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  });

  /// Convenience projection yielding `t.object` for every asserted triple
  /// `(subject, predicate, o)`.
  Iterable<RdfTerm> objectsOf(RdfSubject subject, IriTerm predicate);

  /// Inserts [triple] into this graph, returning `true` if [triple] was not
  /// already present.
  bool add(Triple triple);

  /// Inserts all [triples] into this graph (RDF Union, preserving [BlankNode]
  /// instances).
  void addAll(Iterable<Triple> triples);

  /// RDF Graph Merge (W3C RDF 1.2 Semantics §4.1): copies [other]'s triples
  /// into this graph while replacing every [BlankNode] in [other] (including
  /// inside nested [TripleTerm]s) with a fresh [BlankNode], returning the
  /// applied remapping.
  Map<BlankNode, BlankNode> mergeFrom(Graph other);

  /// Removes [triple] from this graph, returning `true` if it was present.
  bool remove(Triple triple);

  /// Removes all asserted triples matching `(subject?, predicate?, object?)`
  /// and returns the number of removed triples.
  int removeMatching({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  });

  /// Removes all asserted triples from this graph.
  void clear();

  /// Exact `O(N)` asserted-triple set equality (requires identical [BlankNode]
  /// instances).
  bool containsSameTriples(Graph other);

  /// Returns a zero-copy live read-only view of this graph (returning `this` if
  /// already an [UnmodifiableGraphView]).
  Graph asUnmodifiable();
}

/// Indexed in-memory implementation of [Graph] backed by an eager `SPO` index
/// and lazily materialized `POS` and `OSP` secondary indexes.
final class InMemoryGraph implements Graph {
  final LinkedHashSet<Triple> _triples = LinkedHashSet<Triple>();
  final LinkedHashMap<
    RdfSubject,
    LinkedHashMap<IriTerm, LinkedHashMap<RdfTerm, Triple>>
  >
  _spo =
      LinkedHashMap<
        RdfSubject,
        LinkedHashMap<IriTerm, LinkedHashMap<RdfTerm, Triple>>
      >();

  LinkedHashMap<
    IriTerm,
    LinkedHashMap<RdfTerm, LinkedHashMap<RdfSubject, Triple>>
  >?
  _pos;

  LinkedHashMap<
    RdfTerm,
    LinkedHashMap<RdfSubject, LinkedHashMap<IriTerm, Triple>>
  >?
  _osp;

  int _nonGroundCount = 0;
  int _dirLangCount = 0;
  int _tripleTermCount = 0;
  int _modificationCount = 0;
  final DatasetGraphDeltaCallback? _datasetHook;

  late final Set<Triple> _triplesView = UnmodifiableSetView<Triple>(_triples);

  /// Creates a mutable [InMemoryGraph], optionally populated with [triples].
  InMemoryGraph([Iterable<Triple>? triples]) : _datasetHook = null {
    if (triples != null) {
      addAll(triples);
    }
  }

  InMemoryGraph._withHook(this._datasetHook);

  @override
  int get length => _triples.length;

  @override
  bool get isEmpty => _triples.isEmpty;

  @override
  bool get isNotEmpty => _triples.isNotEmpty;

  @override
  bool get isGround => _nonGroundCount == 0;

  @override
  RdfVersionProfile get minimumProfile {
    if (_tripleTermCount > 0) {
      return RdfVersionProfile.rdf12;
    }
    if (_dirLangCount > 0) {
      return RdfVersionProfile.rdf12Basic;
    }
    return RdfVersionProfile.rdf11;
  }

  @override
  Set<Triple> get triples => _triplesView;

  @override
  Iterable<RdfSubject> get subjects => ModCheckedIterable<RdfSubject>(
    owner: this,
    readModCount: () => _modificationCount,
    buildIterator: () => _spo.keys.iterator,
  );

  @override
  Iterable<IriTerm> get predicates => ModCheckedIterable<IriTerm>(
    owner: this,
    readModCount: () => _modificationCount,
    buildIterator: () {
      final pos = _pos;
      if (pos != null) {
        return pos.keys.iterator;
      }
      return _distinctPredicatesScan().iterator;
    },
  );

  Iterable<IriTerm> _distinctPredicatesScan() sync* {
    final seen = HashSet<IriTerm>();
    for (final t in _triples) {
      if (seen.add(t.predicate)) {
        yield t.predicate;
      }
    }
  }

  @override
  Iterable<RdfTerm> get objects => ModCheckedIterable<RdfTerm>(
    owner: this,
    readModCount: () => _modificationCount,
    buildIterator: () {
      final osp = _osp;
      if (osp != null) {
        return osp.keys.iterator;
      }
      return _distinctObjectsScan().iterator;
    },
  );

  Iterable<RdfTerm> _distinctObjectsScan() sync* {
    final seen = HashSet<RdfTerm>();
    for (final t in _triples) {
      if (seen.add(t.object)) {
        yield t.object;
      }
    }
  }

  @override
  bool contains(Triple triple) => _triples.contains(triple);

  @override
  Iterable<Triple> match({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) {
    if (subject != null) {
      if (predicate != null) {
        if (object != null) {
          // (S, P, O) -> O(1) lookup in `_triples`.
          return ModCheckedIterable<Triple>(
            owner: this,
            readModCount: () => _modificationCount,
            buildIterator: () =>
                _singleLookup(Triple(subject, predicate, object)).iterator,
          );
        }
        // (S, P, null) -> `_spo[S]?[P]?.values`.
        return ModCheckedIterable<Triple>(
          owner: this,
          readModCount: () => _modificationCount,
          buildIterator: () =>
              (_spo[subject]?[predicate]?.values ?? const <Triple>[]).iterator,
        );
      }
      if (object != null) {
        // (S, null, O) -> lazy `_osp[O]?[S]?.values`.
        final osp = _ensureOsp();
        return ModCheckedIterable<Triple>(
          owner: this,
          readModCount: () => _modificationCount,
          buildIterator: () =>
              (osp[object]?[subject]?.values ?? const <Triple>[]).iterator,
        );
      }
      // (S, null, null) -> `_spo[S]`.
      return ModCheckedIterable<Triple>(
        owner: this,
        readModCount: () => _modificationCount,
        buildIterator: () => _iterSpoSubject(subject).iterator,
      );
    }

    if (predicate != null) {
      final pos = _ensurePos();
      if (object != null) {
        // (null, P, O) -> lazy `_pos[P]?[O]?.values`.
        return ModCheckedIterable<Triple>(
          owner: this,
          readModCount: () => _modificationCount,
          buildIterator: () =>
              (pos[predicate]?[object]?.values ?? const <Triple>[]).iterator,
        );
      }
      // (null, P, null) -> lazy `_pos[P]`.
      return ModCheckedIterable<Triple>(
        owner: this,
        readModCount: () => _modificationCount,
        buildIterator: () => _iterPosPredicate(pos, predicate).iterator,
      );
    }

    if (object != null) {
      // (null, null, O) -> lazy `_osp[O]`.
      final osp = _ensureOsp();
      return ModCheckedIterable<Triple>(
        owner: this,
        readModCount: () => _modificationCount,
        buildIterator: () => _iterOspObject(osp, object).iterator,
      );
    }

    // (null, null, null) -> primary `_triples` insertion order.
    return ModCheckedIterable<Triple>(
      owner: this,
      readModCount: () => _modificationCount,
      buildIterator: () => _triples.iterator,
    );
  }

  Iterable<Triple> _singleLookup(Triple probe) sync* {
    final existing = _triples.lookup(probe);
    if (existing != null) {
      yield existing;
    }
  }

  Iterable<Triple> _iterSpoSubject(RdfSubject subject) sync* {
    final pMap = _spo[subject];
    if (pMap == null) {
      return;
    }
    for (final oMap in pMap.values) {
      yield* oMap.values;
    }
  }

  Iterable<Triple> _iterPosPredicate(
    LinkedHashMap<
      IriTerm,
      LinkedHashMap<RdfTerm, LinkedHashMap<RdfSubject, Triple>>
    >
    pos,
    IriTerm predicate,
  ) sync* {
    final oMap = pos[predicate];
    if (oMap == null) {
      return;
    }
    for (final sMap in oMap.values) {
      yield* sMap.values;
    }
  }

  Iterable<Triple> _iterOspObject(
    LinkedHashMap<
      RdfTerm,
      LinkedHashMap<RdfSubject, LinkedHashMap<IriTerm, Triple>>
    >
    osp,
    RdfTerm object,
  ) sync* {
    final sMap = osp[object];
    if (sMap == null) {
      return;
    }
    for (final pMap in sMap.values) {
      yield* pMap.values;
    }
  }

  @override
  Iterable<RdfTerm> objectsOf(RdfSubject subject, IriTerm predicate) =>
      ModCheckedIterable<RdfTerm>(
        owner: this,
        readModCount: () => _modificationCount,
        buildIterator: () =>
            (_spo[subject]?[predicate]?.keys ?? const <RdfTerm>[]).iterator,
      );

  @override
  bool add(Triple triple) {
    if (!_triples.add(triple)) {
      return false;
    }
    _insertSpo(triple);
    final pos = _pos;
    if (pos != null) {
      _insertPos(pos, triple);
    }
    final osp = _osp;
    if (osp != null) {
      _insertOsp(osp, triple);
    }

    final nonGroundDelta = triple.isGround ? 0 : 1;
    final obj = triple.object;
    final tripleTermDelta = obj is TripleTerm ? 1 : 0;
    final dirLangDelta = (obj is Literal && obj.baseDirection != null) ? 1 : 0;

    _nonGroundCount += nonGroundDelta;
    _tripleTermCount += tripleTermDelta;
    _dirLangCount += dirLangDelta;
    _modificationCount++;

    _datasetHook?.call(
      quadDelta: 1,
      nonGroundTripleDelta: nonGroundDelta,
      dirLangTripleDelta: dirLangDelta,
      tripleTermTripleDelta: tripleTermDelta,
    );
    return true;
  }

  @override
  void addAll(Iterable<Triple> triples) {
    for (final triple in triples) {
      add(triple);
    }
  }

  @override
  Map<BlankNode, BlankNode> mergeFrom(Graph other) {
    final Iterable<Triple> source = identical(this, unwrapGraphTarget(other))
        ? other.triples.toList(growable: false)
        : other.triples;
    final mapping = <BlankNode, BlankNode>{};
    for (final triple in source) {
      add(remapTripleBlankNodes(triple, mapping));
    }
    return mapping;
  }

  @override
  bool remove(Triple triple) {
    if (!_triples.remove(triple)) {
      return false;
    }
    _removeSpo(triple);
    final pos = _pos;
    if (pos != null) {
      _removePos(pos, triple);
    }
    final osp = _osp;
    if (osp != null) {
      _removeOsp(osp, triple);
    }

    final nonGroundDelta = triple.isGround ? 0 : -1;
    final obj = triple.object;
    final tripleTermDelta = obj is TripleTerm ? -1 : 0;
    final dirLangDelta = (obj is Literal && obj.baseDirection != null) ? -1 : 0;

    _nonGroundCount += nonGroundDelta;
    _tripleTermCount += tripleTermDelta;
    _dirLangCount += dirLangDelta;
    _modificationCount++;

    _datasetHook?.call(
      quadDelta: -1,
      nonGroundTripleDelta: nonGroundDelta,
      dirLangTripleDelta: dirLangDelta,
      tripleTermTripleDelta: tripleTermDelta,
    );
    return true;
  }

  @override
  int removeMatching({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) {
    if (subject == null && predicate == null && object == null) {
      final removed = _triples.length;
      clear();
      return removed;
    }
    final toRemove = match(
      subject: subject,
      predicate: predicate,
      object: object,
    ).toList(growable: false);
    var count = 0;
    for (var i = 0; i < toRemove.length; i++) {
      if (remove(toRemove[i])) {
        count++;
      }
    }
    return count;
  }

  @override
  void clear() {
    if (_triples.isEmpty) {
      _pos = null;
      _osp = null;
      return;
    }
    final oldLen = _triples.length;
    final oldNonGround = _nonGroundCount;
    final oldDirLang = _dirLangCount;
    final oldTripleTerm = _tripleTermCount;

    _triples.clear();
    _spo.clear();
    _pos = null;
    _osp = null;
    _nonGroundCount = 0;
    _dirLangCount = 0;
    _tripleTermCount = 0;
    _modificationCount++;

    _datasetHook?.call(
      quadDelta: -oldLen,
      nonGroundTripleDelta: -oldNonGround,
      dirLangTripleDelta: -oldDirLang,
      tripleTermTripleDelta: -oldTripleTerm,
    );
  }

  @override
  bool containsSameTriples(Graph other) {
    if (identical(this, other)) {
      return true;
    }
    if (length != other.length ||
        isGround != other.isGround ||
        minimumProfile != other.minimumProfile) {
      return false;
    }
    for (final triple in _triples) {
      if (!other.contains(triple)) {
        return false;
      }
    }
    return true;
  }

  @override
  Graph asUnmodifiable() => UnmodifiableGraphView(this);

  @override
  String toString() => 'Graph(length: $length)';

  LinkedHashMap<
    IriTerm,
    LinkedHashMap<RdfTerm, LinkedHashMap<RdfSubject, Triple>>
  >
  _ensurePos() {
    final existing = _pos;
    if (existing != null) {
      return existing;
    }
    final LinkedHashMap<
      IriTerm,
      LinkedHashMap<RdfTerm, LinkedHashMap<RdfSubject, Triple>>
    >
    built = LinkedHashMap();
    for (final triple in _triples) {
      _insertPos(built, triple);
    }
    _pos = built;
    return built;
  }

  LinkedHashMap<
    RdfTerm,
    LinkedHashMap<RdfSubject, LinkedHashMap<IriTerm, Triple>>
  >
  _ensureOsp() {
    final existing = _osp;
    if (existing != null) {
      return existing;
    }
    final LinkedHashMap<
      RdfTerm,
      LinkedHashMap<RdfSubject, LinkedHashMap<IriTerm, Triple>>
    >
    built = LinkedHashMap();
    for (final triple in _triples) {
      _insertOsp(built, triple);
    }
    _osp = built;
    return built;
  }

  void _insertSpo(Triple triple) {
    final pMap = _spo.putIfAbsent(
      triple.subject,
      LinkedHashMap<IriTerm, LinkedHashMap<RdfTerm, Triple>>.new,
    );
    final oMap = pMap.putIfAbsent(
      triple.predicate,
      LinkedHashMap<RdfTerm, Triple>.new,
    );
    oMap[triple.object] = triple;
  }

  static void _insertPos(
    LinkedHashMap<
      IriTerm,
      LinkedHashMap<RdfTerm, LinkedHashMap<RdfSubject, Triple>>
    >
    pos,
    Triple triple,
  ) {
    final oMap = pos.putIfAbsent(
      triple.predicate,
      LinkedHashMap<RdfTerm, LinkedHashMap<RdfSubject, Triple>>.new,
    );
    final sMap = oMap.putIfAbsent(
      triple.object,
      LinkedHashMap<RdfSubject, Triple>.new,
    );
    sMap[triple.subject] = triple;
  }

  static void _insertOsp(
    LinkedHashMap<
      RdfTerm,
      LinkedHashMap<RdfSubject, LinkedHashMap<IriTerm, Triple>>
    >
    osp,
    Triple triple,
  ) {
    final sMap = osp.putIfAbsent(
      triple.object,
      LinkedHashMap<RdfSubject, LinkedHashMap<IriTerm, Triple>>.new,
    );
    final pMap = sMap.putIfAbsent(
      triple.subject,
      LinkedHashMap<IriTerm, Triple>.new,
    );
    pMap[triple.predicate] = triple;
  }

  void _removeSpo(Triple triple) {
    final pMap = _spo[triple.subject];
    if (pMap == null) {
      return;
    }
    final oMap = pMap[triple.predicate];
    if (oMap != null) {
      oMap.remove(triple.object);
      if (oMap.isEmpty) {
        pMap.remove(triple.predicate);
      }
    }
    if (pMap.isEmpty) {
      _spo.remove(triple.subject);
    }
  }

  static void _removePos(
    LinkedHashMap<
      IriTerm,
      LinkedHashMap<RdfTerm, LinkedHashMap<RdfSubject, Triple>>
    >
    pos,
    Triple triple,
  ) {
    final oMap = pos[triple.predicate];
    if (oMap == null) {
      return;
    }
    final sMap = oMap[triple.object];
    if (sMap != null) {
      sMap.remove(triple.subject);
      if (sMap.isEmpty) {
        oMap.remove(triple.object);
      }
    }
    if (oMap.isEmpty) {
      pos.remove(triple.predicate);
    }
  }

  static void _removeOsp(
    LinkedHashMap<
      RdfTerm,
      LinkedHashMap<RdfSubject, LinkedHashMap<IriTerm, Triple>>
    >
    osp,
    Triple triple,
  ) {
    final sMap = osp[triple.object];
    if (sMap == null) {
      return;
    }
    final pMap = sMap[triple.subject];
    if (pMap != null) {
      pMap.remove(triple.predicate);
      if (pMap.isEmpty) {
        sMap.remove(triple.subject);
      }
    }
    if (sMap.isEmpty) {
      osp.remove(triple.object);
    }
  }
}

/// Zero-copy live read-only view over a backing [Graph].
///
/// Delegates all reads to the backing [Graph] (including live
/// `ConcurrentModificationError` detection when the owner mutates the backing
/// store) and throws [UnsupportedError] on every mutating method.
final class UnmodifiableGraphView implements Graph {
  final Graph _source;

  /// Wraps [source] in a read-only [UnmodifiableGraphView].
  UnmodifiableGraphView(Graph source)
    : _source = source is UnmodifiableGraphView ? source._source : source;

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
  Set<Triple> get triples => _source.triples;

  @override
  Iterable<RdfSubject> get subjects => _source.subjects;

  @override
  Iterable<IriTerm> get predicates => _source.predicates;

  @override
  Iterable<RdfTerm> get objects => _source.objects;

  @override
  bool contains(Triple triple) => _source.contains(triple);

  @override
  Iterable<Triple> match({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) => _source.match(subject: subject, predicate: predicate, object: object);

  @override
  Iterable<RdfTerm> objectsOf(RdfSubject subject, IriTerm predicate) =>
      _source.objectsOf(subject, predicate);

  @override
  bool add(Triple triple) =>
      throw UnsupportedError('Cannot modify an unmodifiable Graph view.');

  @override
  void addAll(Iterable<Triple> triples) =>
      throw UnsupportedError('Cannot modify an unmodifiable Graph view.');

  @override
  Map<BlankNode, BlankNode> mergeFrom(Graph other) =>
      throw UnsupportedError('Cannot modify an unmodifiable Graph view.');

  @override
  bool remove(Triple triple) =>
      throw UnsupportedError('Cannot modify an unmodifiable Graph view.');

  @override
  int removeMatching({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) => throw UnsupportedError('Cannot modify an unmodifiable Graph view.');

  @override
  void clear() =>
      throw UnsupportedError('Cannot modify an unmodifiable Graph view.');

  @override
  bool containsSameTriples(Graph other) => _source.containsSameTriples(other);

  @override
  Graph asUnmodifiable() => this;

  @override
  String toString() => _source.toString();
}

/// Package-internal interface implemented by dynamic `Graph` views so
/// `mergeFrom` can unwrap view chains for self-aliasing detection.
abstract interface class GraphViewUnwrapper {
  /// Returns the underlying mutable [Graph] target, or `null` if currently
  /// unmaterialized.
  Graph? get unwrappedMutableTarget;
}

/// Resolves [graph] through any [UnmodifiableGraphView] or [GraphViewUnwrapper]
/// wrappers for self-aliasing checks.
Graph? unwrapGraphTarget(Graph graph) {
  Graph? current = graph;
  while (true) {
    if (current case final UnmodifiableGraphView ro) {
      current = ro._source;
    } else if (current case final GraphViewUnwrapper view) {
      current = view.unwrappedMutableTarget;
    } else {
      return current;
    }
  }
}

/// Package-internal factory creating an [InMemoryGraph] wired to [onDelta].
InMemoryGraph createDatasetOwnedGraph(DatasetGraphDeltaCallback onDelta) =>
    InMemoryGraph._withHook(onDelta);

/// Package-internal inspection helper returning whether [graph]'s `POS` index
/// is currently materialized.
bool debugHasPosIndex(InMemoryGraph graph) => graph._pos != null;

/// Package-internal inspection helper returning whether [graph]'s `OSP` index
/// is currently materialized.
bool debugHasOspIndex(InMemoryGraph graph) => graph._osp != null;

/// Package-internal inspection helper returning the outer key count of
/// [graph]'s `SPO` index.
int debugSpoOuterCount(InMemoryGraph graph) => graph._spo.length;

/// Package-internal inspection helper returning the outer key count of
/// [graph]'s `POS` index (`0` when unmaterialized).
int debugPosOuterCount(InMemoryGraph graph) => graph._pos?.length ?? 0;

/// Package-internal inspection helper returning the outer key count of
/// [graph]'s `OSP` index (`0` when unmaterialized).
int debugOspOuterCount(InMemoryGraph graph) => graph._osp?.length ?? 0;

/// Iteratively replaces every [BlankNode] in [root] (including inside nested
/// [TripleTerm] chains) using [mapping], minting fresh [BlankNode]s on first
/// encounter in `O(1)` call-stack space.
Triple remapTripleBlankNodes(Triple root, Map<BlankNode, BlankNode> mapping) {
  if (root.isGround) {
    return root;
  }

  final subjects = <RdfSubject>[];
  final predicates = <IriTerm>[];
  var cur = root;
  while (true) {
    subjects.add(cur.subject);
    predicates.add(cur.predicate);
    final obj = cur.object;
    if (obj is TripleTerm && !obj.isGround) {
      cur = obj.triple;
      continue;
    }
    break;
  }

  final leafObj = cur.object;
  RdfTerm rebuiltObj = leafObj is BlankNode
      ? mapping.putIfAbsent(leafObj, () => BlankNode(leafObj.debugLabel))
      : leafObj;

  for (var i = subjects.length - 1; i > 0; i--) {
    final s = subjects[i];
    final mappedS = s is BlankNode
        ? mapping.putIfAbsent(s, () => BlankNode(s.debugLabel))
        : s;
    rebuiltObj = TripleTerm(Triple(mappedS, predicates[i], rebuiltObj));
  }
  final s0 = subjects[0];
  final mappedS0 = s0 is BlankNode
      ? mapping.putIfAbsent(s0, () => BlankNode(s0.debugLabel))
      : s0;
  return Triple(mappedS0, predicates[0], rebuiltObj);
}

/// Package-internal lazy [Iterable] checking [readModCount] on every
/// `moveNext()` step and throwing [ConcurrentModificationError] on mutation.
final class ModCheckedIterable<T> extends Iterable<T> {
  /// Collection reported on [ConcurrentModificationError].
  final Object owner;

  /// Callback returning the current modification counter.
  final int Function() readModCount;

  /// Callback constructing the underlying [Iterator].
  final Iterator<T> Function() buildIterator;

  /// Creates a modification-checked lazy [Iterable].
  const ModCheckedIterable({
    required this.owner,
    required this.readModCount,
    required this.buildIterator,
  });

  @override
  Iterator<T> get iterator => _ModCheckedIterator<T>(
    owner: owner,
    expectedModCount: readModCount(),
    readModCount: readModCount,
    inner: buildIterator(),
  );
}

final class _ModCheckedIterator<T> implements Iterator<T> {
  final Object owner;
  final int expectedModCount;
  final int Function() readModCount;
  final Iterator<T> inner;

  _ModCheckedIterator({
    required this.owner,
    required this.expectedModCount,
    required this.readModCount,
    required this.inner,
  });

  @override
  T get current => inner.current;

  @override
  bool moveNext() {
    if (readModCount() != expectedModCount) {
      throw ConcurrentModificationError(owner);
    }
    final hasNext = inner.moveNext();
    if (readModCount() != expectedModCount) {
      throw ConcurrentModificationError(owner);
    }
    return hasNext;
  }
}
