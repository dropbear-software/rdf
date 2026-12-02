/// Server-only W3C SPARQL 1.2 Protocol HTTP handler ([SparqlHttpHandler],
/// [SparqlHttpResponse], [SparqlServerDiagnostic]), outbound media codecs
/// ([RdfGraphMediaCodec], [SparqlJsonResultsCodec], [SparqlJsonResultsEncoder],
/// [sparqlJsonResults]), and transport-free SPARQL query/update contracts
/// ([SparqlQueryExecutor], [SparqlUpdateExecutor]), dataset descriptors, result
/// models, [encodeSparqlTerm], and [SparqlException] /
/// [SparqlEngineException] / [SparqlProtocolException] hierarchies.
///
/// Excludes `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`,
/// `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset`, and inbound
/// RDF/JSON decoders (`SparqlJsonResultsDecoder`, `TurtleDecoder`,
/// `NTriplesDecoder`). Passing `graphCodecs: const []` to [SparqlHttpHandler]
/// also eliminates `TurtleEncoder` and `NTriplesEncoder` in
/// `SELECT`/`ASK`/Update-only bundles.
///
/// {@canonicalFor sparql_http_handler.SparqlHttpHandler}
/// {@canonicalFor sparql_http_handler.SparqlServerDiagnostic}
/// {@canonicalFor sparql_http_response.SparqlHttpResponse}
library;

import 'src/http/sparql_http_response.dart';
import 'src/media/rdf_graph_media_codec.dart';
import 'src/protocol/server/sparql_http_handler.dart';
import 'src/protocol/sparql_engine_exception.dart';
import 'src/protocol/sparql_exception.dart';
import 'src/protocol/sparql_executor.dart';
import 'src/protocol/sparql_term_encoder.dart';
import 'src/results_json/sparql_json_results_codec.dart';

export 'src/http/sparql_http_response.dart' show SparqlHttpResponse;
export 'src/media/rdf_graph_media_codec.dart' show RdfGraphMediaCodec;
export 'src/protocol/server/sparql_http_handler.dart'
    show SparqlHttpHandler, SparqlServerDiagnostic;
export 'src/protocol/sparql_dataset.dart'
    show SparqlQueryDataset, SparqlUpdateDataset;
export 'src/protocol/sparql_engine_exception.dart'
    show
        SparqlDatasetConflictException,
        SparqlEngineException,
        SparqlEngineQuotaException,
        SparqlEngineTimeoutException,
        SparqlEngineUnexpectedResultException,
        SparqlEvaluationException,
        SparqlSyntaxException;
export 'src/protocol/sparql_exception.dart'
    show
        SparqlException,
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
