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
  /// Minimum W3C RDF version profile required to represent all triples in the
  /// target graph (`RdfVersionProfile.rdf11` when empty).
  final RdfVersionProfile minimumProfile;

  /// Creates [GraphHeadInfo] advertising [minimumProfile].
  const GraphHeadInfo({this.minimumProfile = RdfVersionProfile.rdf11});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GraphHeadInfo && minimumProfile == other.minimumProfile);

  @override
  int get hashCode => minimumProfile.hashCode;

  @override
  String toString() => 'GraphHeadInfo(minimumProfile: ${minimumProfile.label})';
}

/// Asynchronous W3C SPARQL 1.2 Graph Store contract with snapshot isolation
/// and quad-store named-graph semantics.
abstract interface class GraphStore {
  /// Returns an unmodifiable detached snapshot of [target], or `null` when
  /// [target] is an absent [GspNamedGraphTarget].
  Future<Graph?> get(GspGraphTarget target);

  /// Returns metadata for [target] without transferring triples, or `null`
  /// when [target] is an absent [GspNamedGraphTarget].
  Future<GraphHeadInfo?> head(GspGraphTarget target);

  /// Replaces [target] with a snapshot of [graph] (`DROP SILENT` +
  /// `INSERT DATA`).
  Future<GraphWriteOutcome> put(GspGraphTarget target, Graph graph);

  /// Performs an RDF Merge (blank nodes standardized apart) of [graph] into
  /// [target].
  Future<GraphWriteOutcome> merge(GspGraphTarget target, Graph graph);

  /// Mints a named graph IRI containing a snapshot of non-empty [graph].
  ///
  /// Throws [ArgumentError] if `graph.isEmpty`.
  Future<Iri> create(Graph graph);

  /// Clears [GspGraphTarget.defaultGraph] or deletes a named graph.
  Future<GraphDeleteOutcome> delete(GspGraphTarget target);

  /// Idempotently releases underlying network clients or storage handles.
  Future<void> close();
}
