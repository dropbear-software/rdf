import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show Graph, RdfVersionProfile;

import 'gsp_target.dart';

/// Whether a [GraphStore.put] or [GraphStore.merge] operation created a new
/// named graph (`201 Created`) or updated/cleared an existing target
/// (`200 OK` / `204 No Content`).
enum GraphWriteOutcome {
  /// Target named graph did not previously exist and was created with at least
  /// one triple (`201 Created`).
  created,

  /// Target graph already existed, is the default graph, or remained absent
  /// after an empty write (`200 OK` / `204 No Content`).
  updated,
}

/// Whether [GraphStore.delete] removed/cleared an existing graph
/// (`204 No Content`) or targeted an absent named graph (`404 Not Found`).
enum GraphDeleteOutcome {
  /// Target graph was cleared (`defaultGraph`) or removed (`204 No Content`).
  deleted,

  /// Target named graph was absent (`404 Not Found`).
  notFound,
}

/// Metadata returned by [GraphStore.head] without materializing or transferring
/// graph triples.
final class GraphHeadInfo {
  /// Minimum W3C RDF version profile required by the target graph, or `null`
  /// when the backing store or remote HTTP `HEAD` response confirms graph
  /// existence without pre-indexed or explicit `version=` profile metadata.
  final RdfVersionProfile? minimumProfile;

  /// Creates [GraphHeadInfo] advertising optional [minimumProfile].
  const GraphHeadInfo({this.minimumProfile});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GraphHeadInfo && minimumProfile == other.minimumProfile);

  @override
  int get hashCode => minimumProfile.hashCode;

  @override
  String toString() =>
      'GraphHeadInfo(minimumProfile: ${minimumProfile?.label})';
}

/// Asynchronous W3C SPARQL 1.2 Graph Store contract with snapshot isolation,
/// per-operation deadlines, and quad-store named-graph semantics.
///
/// Implementations validate closed state ([StateError]), positive [Duration]
/// deadlines (`timeout != null && timeout <= Duration.zero` -> [RangeError]),
/// and operation argument invariants ([ArgumentError]) synchronously before
/// performing asynchronous work.
abstract interface class GraphStore {
  /// Returns an unmodifiable detached snapshot of [target], or `null` when
  /// [target] is an absent [GspNamedGraphTarget].
  ///
  /// Throws [StateError] synchronously if closed, or [RangeError] synchronously
  /// if non-null [timeout] `<= Duration.zero`.
  Future<Graph?> get(GspGraphTarget target, {Duration? timeout});

  /// Returns metadata for [target] without transferring triples, or `null`
  /// when [target] is an absent [GspNamedGraphTarget].
  ///
  /// Stores without a per-graph RDF 1.2 feature summary (or remote HTTP `HEAD`
  /// responses omitting `version=`) may return `GraphHeadInfo(minimumProfile: null)`
  /// to avoid `O(N)` triple scans.
  ///
  /// Throws [StateError] synchronously if closed, or [RangeError] synchronously
  /// if non-null [timeout] `<= Duration.zero`.
  Future<GraphHeadInfo?> head(GspGraphTarget target, {Duration? timeout});

  /// Replaces [target] with a snapshot of [graph] (`DROP SILENT` +
  /// `INSERT DATA`).
  ///
  /// Throws [StateError] synchronously if closed, or [RangeError] synchronously
  /// if non-null [timeout] `<= Duration.zero`.
  Future<GraphWriteOutcome> put(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  });

  /// Performs an RDF Merge (blank nodes standardized apart) of [graph] into
  /// [target].
  ///
  /// Throws [StateError] synchronously if closed, or [RangeError] synchronously
  /// if non-null [timeout] `<= Duration.zero`.
  Future<GraphWriteOutcome> merge(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  });

  /// Mints a named graph IRI containing a snapshot of non-empty [graph].
  ///
  /// When [baseIri] is provided, local stores mint the child graph IRI beneath
  /// [baseIri] instead of the store's default mint prefix (enabling a single
  /// store instance to serve both `/sparql` and `/store`).
  ///
  /// Throws [StateError] synchronously if closed, [RangeError] synchronously if
  /// non-null [timeout] `<= Duration.zero`, or [ArgumentError] synchronously if
  /// `graph.isEmpty` or non-null [baseIri] is not a credential-, query-, and
  /// fragment-free absolute IRI convertible via [Iri.toUriString].
  Future<Iri> create(Graph graph, {Iri? baseIri, Duration? timeout});

  /// Clears [GspGraphTarget.defaultGraph] or deletes a named graph.
  ///
  /// Throws [StateError] synchronously if closed, or [RangeError] synchronously
  /// if non-null [timeout] `<= Duration.zero`.
  Future<GraphDeleteOutcome> delete(GspGraphTarget target, {Duration? timeout});

  /// Idempotently releases underlying network clients or storage handles.
  Future<void> close();
}
