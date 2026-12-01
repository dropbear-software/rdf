import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show formatDiagnosticExcerpt;

/// Protocol-level dataset override for SPARQL Query (`default-graph-uri`,
/// `named-graph-uri` per W3C SPARQL 1.2 Protocol §2.2.4).
///
/// Overrides inline `FROM` and `FROM NAMED` clauses across the entire query.
/// Accepts any schemed [Iri], including IRIs with `#fragment`s.
final class SparqlQueryDataset {
  /// Unmodifiable ordered default-graph IRIs (`default-graph-uri`).
  final List<Iri> defaultGraphIris;

  /// Unmodifiable ordered named-graph IRIs (`named-graph-uri`).
  final List<Iri> namedGraphIris;

  /// Creates an immutable [SparqlQueryDataset] override.
  SparqlQueryDataset({
    Iterable<Iri> defaultGraphIris = const <Iri>[],
    Iterable<Iri> namedGraphIris = const <Iri>[],
  }) : defaultGraphIris = _freezeIris(defaultGraphIris),
       namedGraphIris = _freezeIris(namedGraphIris);

  /// Whether neither [defaultGraphIris] nor [namedGraphIris] contains any IRIs.
  bool get isEmpty => defaultGraphIris.isEmpty && namedGraphIris.isEmpty;

  /// Whether at least one default or named graph IRI is specified.
  bool get isNotEmpty => !isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SparqlQueryDataset &&
          _iriListsEqual(defaultGraphIris, other.defaultGraphIris) &&
          _iriListsEqual(namedGraphIris, other.namedGraphIris));

  @override
  int get hashCode => Object.hash(
    Object.hashAll(defaultGraphIris),
    Object.hashAll(namedGraphIris),
  );

  @override
  String toString() =>
      'SparqlQueryDataset(defaultGraphIris: ${_formatIris(defaultGraphIris)}, '
      'namedGraphIris: ${_formatIris(namedGraphIris)})';
}

/// Protocol-level `WHERE`-clause dataset override for SPARQL Update
/// (`using-graph-uri`, `using-named-graph-uri` per W3C SPARQL 1.2 Protocol
/// §2.3.3).
///
/// Scopes `WHERE` pattern matching only; has no effect on `INSERT DATA`,
/// `DELETE DATA`, `CLEAR`, or `LOAD`, and triggers a mandatory `4XX` rejection
/// if combined with inline `USING`, `USING NAMED`, or `WITH` clauses. Accepts
/// any schemed [Iri], including IRIs with `#fragment`s.
final class SparqlUpdateDataset {
  /// Unmodifiable ordered default `WHERE`-matching graph IRIs
  /// (`using-graph-uri`).
  final List<Iri> usingGraphIris;

  /// Unmodifiable ordered named `WHERE`-matching graph IRIs
  /// (`using-named-graph-uri`).
  final List<Iri> usingNamedGraphIris;

  /// Creates an immutable [SparqlUpdateDataset] override.
  SparqlUpdateDataset({
    Iterable<Iri> usingGraphIris = const <Iri>[],
    Iterable<Iri> usingNamedGraphIris = const <Iri>[],
  }) : usingGraphIris = _freezeIris(usingGraphIris),
       usingNamedGraphIris = _freezeIris(usingNamedGraphIris);

  /// Whether neither [usingGraphIris] nor [usingNamedGraphIris] contains any
  /// IRIs.
  bool get isEmpty => usingGraphIris.isEmpty && usingNamedGraphIris.isEmpty;

  /// Whether at least one `using-graph-uri` or `using-named-graph-uri` IRI is
  /// specified.
  bool get isNotEmpty => !isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SparqlUpdateDataset &&
          _iriListsEqual(usingGraphIris, other.usingGraphIris) &&
          _iriListsEqual(usingNamedGraphIris, other.usingNamedGraphIris));

  @override
  int get hashCode => Object.hash(
    Object.hashAll(usingGraphIris),
    Object.hashAll(usingNamedGraphIris),
  );

  @override
  String toString() =>
      'SparqlUpdateDataset(usingGraphIris: ${_formatIris(usingGraphIris)}, '
      'usingNamedGraphIris: ${_formatIris(usingNamedGraphIris)})';
}

List<Iri> _freezeIris(Iterable<Iri> iris) {
  if (iris is List<Iri> && iris.isEmpty) {
    return const <Iri>[];
  }
  final copy = List<Iri>.unmodifiable(iris);
  return copy.isEmpty ? const <Iri>[] : copy;
}

bool _iriListsEqual(List<Iri> a, List<Iri> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

String _formatIris(List<Iri> iris) {
  if (iris.isEmpty) {
    return '[]';
  }
  final formatted = iris
      .map((iri) => formatDiagnosticExcerpt(iri.value, maxCodeUnits: 512))
      .join(', ');
  return '[$formatted]';
}
