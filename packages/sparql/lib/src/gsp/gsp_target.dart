import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

/// Identifies either the unnamed default graph or an absolute-IRI named graph
/// in a W3C SPARQL 1.2 `GraphStore`.
sealed class GspGraphTarget {
  const GspGraphTarget._();

  /// Targets the unnamed default graph (`?default`).
  static const GspGraphTarget defaultGraph = GspDefaultGraphTarget._();

  /// Targets the named graph identified by [iri].
  ///
  /// Throws [ArgumentError] if `!iri.isAbsoluteIri` (i.e., [iri] carries a
  /// `#fragment`, forbidden by W3C GSP §4.2).
  factory GspGraphTarget.named(Iri iri) = GspNamedGraphTarget;
}

/// [GspGraphTarget] targeting a graph store's unnamed default graph
/// (`?default`).
final class GspDefaultGraphTarget extends GspGraphTarget {
  const GspDefaultGraphTarget._() : super._();

  @override
  String toString() => 'GspGraphTarget.defaultGraph';
}

/// [GspGraphTarget] targeting the named graph identified by [iri].
final class GspNamedGraphTarget extends GspGraphTarget {
  /// Absolute, fragment-free [Iri] identifying the target named graph.
  final Iri iri;

  /// Creates a [GspNamedGraphTarget] for [iri].
  ///
  /// Throws [ArgumentError] if `!iri.isAbsoluteIri`.
  GspNamedGraphTarget(this.iri) : super._() {
    if (!iri.isAbsoluteIri) {
      throw ArgumentError.value(
        iri,
        'iri',
        'GSP named graph IRI must be an absolute IRI without a #fragment.',
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GspNamedGraphTarget && iri == other.iri);

  @override
  int get hashCode => Object.hash(GspNamedGraphTarget, iri);

  @override
  String toString() =>
      'GspGraphTarget.named(${formatDiagnosticExcerpt(iri.value, maxCodeUnits: 512)})';
}
