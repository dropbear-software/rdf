import 'package:rdf_dart/rdf_dart.dart' show Graph;

import 'sparql_dataset.dart';
import 'sparql_result.dart';

/// Asynchronous, transport-free read-only W3C SPARQL 1.2 query executor
/// contract.
///
/// Implemented by `SparqlQueryHttpClient` over HTTP as well as test doubles and
/// future embedded query engines.
abstract interface class SparqlQueryExecutor {
  /// Executes a SPARQL `SELECT` [query] and returns its variable-binding table.
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
  });

  /// Executes a SPARQL `ASK` [query] and returns its boolean answer.
  Future<bool> ask(String query, {SparqlQueryDataset? dataset});

  /// Executes a SPARQL `CONSTRUCT` [query] and returns an unmodifiable RDF
  /// [Graph].
  Future<Graph> construct(String query, {SparqlQueryDataset? dataset});

  /// Executes a SPARQL `DESCRIBE` [query] and returns an unmodifiable RDF
  /// [Graph].
  Future<Graph> describe(String query, {SparqlQueryDataset? dataset});

  /// Executes an arbitrary SPARQL [query] (`SELECT`, `ASK`, `CONSTRUCT`, or
  /// `DESCRIBE`) and returns the typed [SparqlQueryResult] variant.
  Future<SparqlQueryResult> query(String query, {SparqlQueryDataset? dataset});

  /// Idempotently releases underlying network clients or engine handles.
  Future<void> close();
}

/// Asynchronous, transport-free write-only W3C SPARQL 1.2 update executor
/// contract.
///
/// Implemented by `SparqlUpdateHttpClient` over HTTP as well as test doubles
/// and future embedded update engines.
abstract interface class SparqlUpdateExecutor {
  /// Executes a SPARQL 1.2 [update] request against the target dataset.
  Future<void> update(String update, {SparqlUpdateDataset? dataset});

  /// Idempotently releases underlying network clients or engine handles.
  Future<void> close();
}
