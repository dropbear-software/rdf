import 'package:rdf_dart/rdf_dart.dart'
    show
        BlankNode,
        Graph,
        InMemoryGraph,
        IriTerm,
        RdfSubject,
        RdfTerm,
        RdfVersionProfile,
        Triple;

import '../sparql_iri_utils.dart' show rdfTermProfile;

/// Default maximum distinct asserted RDF triples decoded per HTTP graph payload
/// (`1,000,000`).
const int defaultMaxGraphTriples = 1000000;

/// Thrown by [BoundedGraph.add] when inserting a new distinct [Triple] would
/// exceed [maxAllowed].
final class GraphTripleQuotaExceededException implements Exception {
  /// Maximum distinct asserted triples permitted by the active quota.
  final int maxAllowed;

  /// Distinct triple count (`maxAllowed + 1`) at the point decoding aborted.
  final int observed;

  /// Creates a [GraphTripleQuotaExceededException].
  const GraphTripleQuotaExceededException({
    required this.maxAllowed,
    required this.observed,
  });

  @override
  String toString() =>
      'GraphTripleQuotaExceededException: maxGraphTriples ($maxAllowed) '
      'exceeded (observed: $observed).';
}

/// Parse-time staging [Graph] adapter that enforces a distinct-triple cap
/// ([maxTriples]) and an optional in-place RDF version floor ([maxProfile])
/// while decoding RDF payloads into a private [InMemoryGraph].
///
/// Unwrap the populated [InMemoryGraph] via [takeInner] once decoding finishes.
final class BoundedGraph implements Graph {
  /// Maximum distinct asserted triples accepted into the backing graph (`> 0`).
  final int maxTriples;

  /// Optional maximum [RdfVersionProfile] permitted on inserted triples (may be
  /// updated per part during `multipart/form-data` decoding).
  RdfVersionProfile? maxProfile;

  final InMemoryGraph _inner = InMemoryGraph();

  /// Creates a [BoundedGraph] capping distinct asserted triples at [maxTriples]
  /// (`> 0`) and optionally enforcing [maxProfile].
  BoundedGraph({required this.maxTriples, this.maxProfile}) {
    if (maxTriples <= 0) {
      throw RangeError.value(
        maxTriples,
        'maxTriples',
        'maxTriples must be greater than zero.',
      );
    }
  }

  /// Unwraps the populated backing [InMemoryGraph].
  InMemoryGraph takeInner() => _inner;

  @override
  int get length => _inner.length;

  @override
  bool get isEmpty => _inner.isEmpty;

  @override
  bool get isNotEmpty => _inner.isNotEmpty;

  @override
  bool get isGround => _inner.isGround;

  @override
  RdfVersionProfile get minimumProfile => _inner.minimumProfile;

  @override
  Set<Triple> get triples => _inner.triples;

  @override
  Iterable<RdfSubject> get subjects => _inner.subjects;

  @override
  Iterable<IriTerm> get predicates => _inner.predicates;

  @override
  Iterable<RdfTerm> get objects => _inner.objects;

  @override
  bool contains(Triple triple) => _inner.contains(triple);

  @override
  Iterable<Triple> match({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) => _inner.match(subject: subject, predicate: predicate, object: object);

  @override
  Iterable<RdfTerm> objectsOf(RdfSubject subject, IriTerm predicate) =>
      _inner.objectsOf(subject, predicate);

  @override
  bool add(Triple triple) {
    final pinnedProfile = maxProfile;
    if (pinnedProfile != null) {
      final profile = rdfTermProfile(triple.object);
      if (profile.index > pinnedProfile.index) {
        throw FormatException(
          'RDF term requires profile ${profile.label}, exceeding pinned '
          'version=${pinnedProfile.label}.',
        );
      }
    }
    if (_inner.contains(triple)) {
      return false;
    }
    if (_inner.length >= maxTriples) {
      throw GraphTripleQuotaExceededException(
        maxAllowed: maxTriples,
        observed: maxTriples + 1,
      );
    }
    return _inner.add(triple);
  }

  @override
  void addAll(Iterable<Triple> triples) {
    for (final triple in triples) {
      add(triple);
    }
  }

  @override
  Map<BlankNode, BlankNode> mergeFrom(Graph other) => throw UnsupportedError(
    'BoundedGraph does not support mergeFrom; unwrap takeInner() first.',
  );

  @override
  bool remove(Triple triple) => _inner.remove(triple);

  @override
  int removeMatching({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) => _inner.removeMatching(
    subject: subject,
    predicate: predicate,
    object: object,
  );

  @override
  void clear() => _inner.clear();

  @override
  bool containsSameTriples(Graph other) => _inner.containsSameTriples(other);

  @override
  Graph asUnmodifiable() => _inner.asUnmodifiable();
}
