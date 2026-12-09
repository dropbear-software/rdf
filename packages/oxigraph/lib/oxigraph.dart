/// Embedded W3C RDF 1.2 and SPARQL 1.2 quad store ([OxigraphStore]) for Dart
/// powered by Oxigraph (`v0.5.13`) via `dart:ffi` and Dart build hooks,
/// supporting in-memory and persistent RocksDB storage, native dataset
/// ([RdfDatasetFormat]) and single-graph ([RdfGraphFormat]) RDF 1.2 loading,
/// SST-staged atomic bulk loading, and snapshot export, categorized
/// [OxigraphStorageException] ([OxigraphStorageErrorCategory]) and typed
/// [OxigraphStoreStateError] ([OxigraphStoreStateReason]) diagnostics, and
/// re-exported [SparqlQueryExecutor], [SparqlUpdateExecutor], [GraphStore]
/// ([GspGraphTarget], [GraphHeadInfo], [GraphWriteOutcome],
/// [GraphDeleteOutcome], [GraphStoreException]), dataset, result, and
/// [SparqlEngineException] contracts.
///
/// {@canonicalFor oxigraph_store.OxigraphStore}
/// {@canonicalFor rdf_io_format.RdfDatasetFormat}
/// {@canonicalFor rdf_io_format.RdfGraphFormat}
/// {@canonicalFor storage_exception.OxigraphStorageException}
/// {@canonicalFor storage_exception.OxigraphStorageErrorCategory}
/// {@canonicalFor storage_exception.OxigraphStoreStateError}
/// {@canonicalFor storage_exception.OxigraphStoreStateReason}
library;

import 'package:sparql/sparql.dart';

import 'src/oxigraph_store.dart';
import 'src/rdf_io_format.dart';
import 'src/storage_exception.dart';

export 'package:sparql/sparql.dart'
    show
        GraphDeleteOutcome,
        GraphHeadInfo,
        GraphStore,
        GraphStoreException,
        GraphStoreFormatException,
        GraphStoreQuotaException,
        GraphStoreStatusException,
        GraphStoreTimeoutException,
        GraphStoreTransportException,
        GraphWriteOutcome,
        GspDefaultGraphTarget,
        GspGraphTarget,
        GspNamedGraphTarget,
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

export 'src/oxigraph_store.dart' show OxigraphStore;
export 'src/rdf_io_format.dart' show RdfDatasetFormat, RdfGraphFormat;
export 'src/storage_exception.dart'
    show
        OxigraphStorageErrorCategory,
        OxigraphStorageException,
        OxigraphStoreStateError,
        OxigraphStoreStateReason;
