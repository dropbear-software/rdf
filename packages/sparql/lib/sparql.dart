/// Transport-free W3C SPARQL 1.2 contracts ([GraphStore],
/// [SparqlQueryExecutor], [SparqlUpdateExecutor]), target and dataset
/// descriptors ([GspGraphTarget], [SparqlQueryDataset], [SparqlUpdateDataset]),
/// result models ([SparqlQueryResult], [SparqlSelectResults],
/// [SparqlAskResult], [SparqlGraphResult], [SparqlSolution]), ground-term
/// escaping ([encodeSparqlTerm]), and credential-redacted [SparqlException]
/// hierarchies ([GraphStoreException], [SparqlProtocolException],
/// [SparqlEngineException]).
///
/// Import `package:sparql/gsp.dart` for `InMemoryGraphStore`,
/// `package:sparql/gsp_client.dart` for `GspHttpClient`,
/// `package:sparql/gsp_server.dart` for `GspHttpHandler`,
/// `package:sparql/results_json.dart` for `SparqlJsonResultsCodec`,
/// `package:sparql/service_description.dart` for W3C Service Description
/// vocabularies and `buildSparqlServiceDescription`,
/// `package:sparql/protocol_client.dart` for `SparqlQueryHttpClient` and
/// `SparqlUpdateHttpClient`, or `package:sparql/protocol_server.dart` for
/// `SparqlHttpHandler`.
///
/// {@canonicalFor graph_store.GraphDeleteOutcome}
/// {@canonicalFor graph_store.GraphHeadInfo}
/// {@canonicalFor graph_store.GraphStore}
/// {@canonicalFor graph_store.GraphWriteOutcome}
/// {@canonicalFor gsp_exception.GraphStoreException}
/// {@canonicalFor gsp_exception.GraphStoreFormatException}
/// {@canonicalFor gsp_exception.GraphStoreQuotaException}
/// {@canonicalFor gsp_exception.GraphStoreStatusException}
/// {@canonicalFor gsp_exception.GraphStoreTimeoutException}
/// {@canonicalFor gsp_exception.GraphStoreTransportException}
/// {@canonicalFor gsp_target.GspDefaultGraphTarget}
/// {@canonicalFor gsp_target.GspGraphTarget}
/// {@canonicalFor gsp_target.GspNamedGraphTarget}
/// {@canonicalFor sparql_base_exception.SparqlException}
/// {@canonicalFor sparql_dataset.SparqlQueryDataset}
/// {@canonicalFor sparql_dataset.SparqlUpdateDataset}
/// {@canonicalFor sparql_engine_exception.SparqlDatasetConflictException}
/// {@canonicalFor sparql_engine_exception.SparqlEngineException}
/// {@canonicalFor sparql_engine_exception.SparqlEngineQuotaException}
/// {@canonicalFor sparql_engine_exception.SparqlEngineTimeoutException}
/// {@canonicalFor sparql_engine_exception.SparqlEngineUnexpectedResultException}
/// {@canonicalFor sparql_engine_exception.SparqlEvaluationException}
/// {@canonicalFor sparql_engine_exception.SparqlSyntaxException}
/// {@canonicalFor sparql_exception.SparqlFormatException}
/// {@canonicalFor sparql_exception.SparqlProtocolException}
/// {@canonicalFor sparql_exception.SparqlQuotaException}
/// {@canonicalFor sparql_exception.SparqlStatusException}
/// {@canonicalFor sparql_exception.SparqlTimeoutException}
/// {@canonicalFor sparql_exception.SparqlTransportException}
/// {@canonicalFor sparql_exception.SparqlUnexpectedResultException}
/// {@canonicalFor sparql_executor.SparqlQueryExecutor}
/// {@canonicalFor sparql_executor.SparqlUpdateExecutor}
/// {@canonicalFor sparql_result.SparqlAskResult}
/// {@canonicalFor sparql_result.SparqlGraphResult}
/// {@canonicalFor sparql_result.SparqlQueryResult}
/// {@canonicalFor sparql_result.SparqlResultsDocument}
/// {@canonicalFor sparql_result.SparqlSelectResults}
/// {@canonicalFor sparql_result.SparqlSolution}
/// {@canonicalFor sparql_term_encoder.encodeSparqlTerm}
library;

import 'src/gsp/graph_store.dart';
import 'src/gsp/gsp_exception.dart';
import 'src/gsp/gsp_target.dart';
import 'src/protocol/sparql_dataset.dart';
import 'src/protocol/sparql_exception.dart';
import 'src/protocol/sparql_executor.dart';
import 'src/protocol/sparql_result.dart';
import 'src/protocol/sparql_term_encoder.dart';
import 'src/sparql_base_exception.dart';
import 'src/sparql_engine_exception.dart';

export 'src/gsp/graph_store.dart'
    show GraphDeleteOutcome, GraphHeadInfo, GraphStore, GraphWriteOutcome;
export 'src/gsp/gsp_exception.dart'
    show
        GraphStoreException,
        GraphStoreFormatException,
        GraphStoreQuotaException,
        GraphStoreStatusException,
        GraphStoreTimeoutException,
        GraphStoreTransportException;
export 'src/gsp/gsp_target.dart'
    show GspDefaultGraphTarget, GspGraphTarget, GspNamedGraphTarget;
export 'src/protocol/sparql_dataset.dart'
    show SparqlQueryDataset, SparqlUpdateDataset;
export 'src/protocol/sparql_exception.dart'
    show
        SparqlFormatException,
        SparqlProtocolException,
        SparqlQuotaException,
        SparqlStatusException,
        SparqlTimeoutException,
        SparqlTransportException,
        SparqlUnexpectedResultException;
export 'src/protocol/sparql_executor.dart'
    show SparqlQueryExecutor, SparqlUpdateExecutor;
export 'src/protocol/sparql_result.dart'
    show
        SparqlAskResult,
        SparqlGraphResult,
        SparqlQueryResult,
        SparqlResultsDocument,
        SparqlSelectResults,
        SparqlSolution;
export 'src/protocol/sparql_term_encoder.dart' show encodeSparqlTerm;
export 'src/sparql_base_exception.dart' show SparqlException;
export 'src/sparql_engine_exception.dart'
    show
        SparqlDatasetConflictException,
        SparqlEngineException,
        SparqlEngineQuotaException,
        SparqlEngineTimeoutException,
        SparqlEngineUnexpectedResultException,
        SparqlEvaluationException,
        SparqlSyntaxException;
