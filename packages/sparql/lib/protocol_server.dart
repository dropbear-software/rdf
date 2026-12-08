/// Server-only W3C SPARQL 1.2 Protocol HTTP handler ([SparqlHttpHandler],
/// [SparqlHttpResponse], [SparqlServerDiagnostic], [SparqlDiagnosticStage]),
/// outbound media codecs ([RdfGraphMediaCodec], [SparqlJsonResultsCodec],
/// [SparqlJsonResultsEncoder], [sparqlJsonResults]), and transport-free SPARQL
/// query/update contracts ([SparqlQueryExecutor], [SparqlUpdateExecutor]),
/// dataset descriptors, result models, [encodeSparqlTerm], and
/// [SparqlException] / [SparqlEngineException] / [SparqlProtocolException]
/// hierarchies.
///
/// Excludes `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`,
/// `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset`, and inbound
/// RDF/JSON decoders (`SparqlJsonResultsDecoder`, `TurtleDecoder`,
/// `NTriplesDecoder`). Passing `graphCodecs: const []` to [SparqlHttpHandler]
/// also eliminates `TurtleEncoder` and `NTriplesEncoder` in
/// `SELECT`/`ASK`/Update-only bundles.
///
/// {@canonicalFor sparql_http_handler.SparqlHttpHandler}
/// {@canonicalFor sparql_http_response.SparqlHttpResponse}
/// {@canonicalFor sparql_server_diagnostic.SparqlDiagnosticStage}
/// {@canonicalFor sparql_server_diagnostic.SparqlServerDiagnostic}
library;

import 'src/http/sparql_http_response.dart';
import 'src/http/sparql_server_diagnostic.dart';
import 'src/media/rdf_graph_media_codec.dart';
import 'src/protocol/server/sparql_http_handler.dart';
import 'src/protocol/sparql_exception.dart';
import 'src/protocol/sparql_executor.dart';
import 'src/protocol/sparql_term_encoder.dart';
import 'src/results_json/sparql_json_results_codec.dart';
import 'src/sparql_base_exception.dart';
import 'src/sparql_engine_exception.dart';

export 'src/http/sparql_http_response.dart' show SparqlHttpResponse;
export 'src/http/sparql_server_diagnostic.dart'
    show SparqlDiagnosticStage, SparqlServerDiagnostic;
export 'src/media/rdf_graph_media_codec.dart' show RdfGraphMediaCodec;
export 'src/protocol/server/sparql_http_handler.dart' show SparqlHttpHandler;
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
export 'src/results_json/sparql_json_results_codec.dart'
    show SparqlJsonResultsCodec, SparqlJsonResultsEncoder, sparqlJsonResults;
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
