import 'package:rdf_dart/rdf_dart.dart' show Graph;

import 'sparql_dataset.dart';
import 'sparql_result.dart';

/// Asynchronous, transport-free read-only W3C SPARQL 1.2 query executor
/// contract.
///
/// Implemented by `SparqlQueryHttpClient` over HTTP, `OxigraphStore` over local
/// FFI, and custom decorators or test doubles.
///
/// Every query method accepts an optional [Duration] `timeout` (`> Duration.zero`
/// when non-null; non-positive values throw [RangeError] synchronously). When
/// hosted behind a server handler such as `SparqlHttpHandler` with an active
/// `requestTimeout`, Phase 2 execution deadline enforcement is delegated
/// directly to `timeout` rather than raced against an outer handler timer so
/// underlying engines and HTTP proxies linearize cancellation cleanly.
abstract interface class SparqlQueryExecutor {
  /// Executes a SPARQL `SELECT` [query] and returns its variable-binding table.
  ///
  /// Throws [RangeError] synchronously if [timeout] is non-null and
  /// `<= Duration.zero`.
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  });

  /// Executes a SPARQL `ASK` [query] and returns its boolean answer.
  ///
  /// Throws [RangeError] synchronously if [timeout] is non-null and
  /// `<= Duration.zero`.
  Future<bool> ask(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  });

  /// Executes a SPARQL `CONSTRUCT` [query] and returns an unmodifiable RDF
  /// [Graph].
  ///
  /// Throws [RangeError] synchronously if [timeout] is non-null and
  /// `<= Duration.zero`.
  Future<Graph> construct(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  });

  /// Executes a SPARQL `DESCRIBE` [query] and returns an unmodifiable RDF
  /// [Graph].
  ///
  /// Throws [RangeError] synchronously if [timeout] is non-null and
  /// `<= Duration.zero`.
  Future<Graph> describe(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  });

  /// Executes an arbitrary SPARQL [query] (`SELECT`, `ASK`, `CONSTRUCT`, or
  /// `DESCRIBE`) and returns the typed [SparqlQueryResult] variant.
  ///
  /// Throws [RangeError] synchronously if [timeout] is non-null and
  /// `<= Duration.zero`.
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  });

  /// Idempotently releases underlying network clients or engine handles.
  Future<void> close();
}

/// Asynchronous, transport-free write-only W3C SPARQL 1.2 update executor
/// contract.
///
/// Implemented by `SparqlUpdateHttpClient` over HTTP, `OxigraphStore` over
/// local FFI, and custom decorators or test doubles.
///
/// [update] accepts an optional [Duration] `timeout` (`> Duration.zero` when
/// non-null; non-positive values throw [RangeError] synchronously). When hosted
/// behind a server handler such as `SparqlHttpHandler` with an active
/// `requestTimeout`, Phase 2 execution deadline enforcement is delegated
/// directly to `timeout` rather than raced against an outer handler timer so
/// transactional engines can abort and roll back deterministically before
/// commit.
abstract interface class SparqlUpdateExecutor {
  /// Executes a SPARQL 1.2 [update] request against the target dataset.
  ///
  /// Throws [RangeError] synchronously if [timeout] is non-null and
  /// `<= Duration.zero`.
  Future<void> update(
    String update, {
    SparqlUpdateDataset? dataset,
    Duration? timeout,
  });

  /// Idempotently releases underlying network clients or engine handles.
  Future<void> close();
}
