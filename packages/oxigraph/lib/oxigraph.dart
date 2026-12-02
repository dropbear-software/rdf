/// Embedded W3C RDF 1.2 and SPARQL 1.2 quad store ([OxigraphStore]) for Dart
/// powered by Oxigraph (`v0.5.13`) via `dart:ffi` and Dart build hooks,
/// alongside re-exported [SparqlQueryExecutor], [SparqlUpdateExecutor],
/// dataset, result, and [SparqlEngineException] contracts.
///
/// {@canonicalFor oxigraph_base.OxigraphStore}
library;

import 'package:sparql/sparql.dart';

import 'src/oxigraph_base.dart';

export 'package:sparql/sparql.dart'
    show
        SparqlAskResult,
        SparqlDatasetConflictException,
        SparqlEngineException,
        SparqlEngineQuotaException,
        SparqlEngineTimeoutException,
        SparqlEngineUnexpectedResultException,
        SparqlEvaluationException,
        SparqlException,
        SparqlGraphResult,
        SparqlQueryDataset,
        SparqlQueryExecutor,
        SparqlQueryResult,
        SparqlResultsDocument,
        SparqlSelectResults,
        SparqlSolution,
        SparqlSyntaxException,
        SparqlUpdateDataset,
        SparqlUpdateExecutor;

export 'src/oxigraph_base.dart' show OxigraphStore;
