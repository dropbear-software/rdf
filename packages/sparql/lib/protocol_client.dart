/// Client-only W3C SPARQL 1.2 Protocol HTTP clients ([SparqlQueryHttpClient],
/// [SparqlUpdateHttpClient]), transport-mode enums ([SparqlQueryTransportMode],
/// [SparqlUpdateTransportMode]), media codecs ([RdfGraphMediaCodec],
/// [SparqlJsonResultsCodec]), and transport-free SPARQL query/update contracts,
/// dataset descriptors, result models, [encodeSparqlTerm], and
/// [SparqlException] / [SparqlProtocolException] hierarchies.
///
/// Excludes `GspHttpHandler`, `InMemoryGraphStore`, and `InMemoryDataset`.
/// Passing `graphCodecs: const []` to [SparqlQueryHttpClient] also tree-shakes
/// `TurtleDecoder` and `NTriplesDecoder` in `SELECT`/`ASK`-only web builds.
///
/// {@canonicalFor sparql_query_http_client.SparqlQueryHttpClient}
/// {@canonicalFor sparql_query_http_client.SparqlQueryTransportMode}
/// {@canonicalFor sparql_update_http_client.SparqlUpdateHttpClient}
/// {@canonicalFor sparql_update_http_client.SparqlUpdateTransportMode}
library;

import 'src/media/rdf_graph_media_codec.dart';
import 'src/protocol/sparql_exception.dart';
import 'src/protocol/sparql_query_http_client.dart';
import 'src/protocol/sparql_term_encoder.dart';
import 'src/protocol/sparql_update_http_client.dart';
import 'src/results_json/sparql_json_results_codec.dart';

export 'src/media/rdf_graph_media_codec.dart' show RdfGraphMediaCodec;
export 'src/protocol/sparql_dataset.dart'
    show SparqlQueryDataset, SparqlUpdateDataset;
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
export 'src/protocol/sparql_query_http_client.dart'
    show SparqlQueryHttpClient, SparqlQueryTransportMode;
export 'src/protocol/sparql_result.dart'
    show
        SparqlAskResult,
        SparqlGraphResult,
        SparqlQueryResult,
        SparqlResultsDocument,
        SparqlSelectResults,
        SparqlSolution;
export 'src/protocol/sparql_term_encoder.dart' show encodeSparqlTerm;
export 'src/protocol/sparql_update_http_client.dart'
    show SparqlUpdateHttpClient, SparqlUpdateTransportMode;
export 'src/results_json/sparql_json_results_codec.dart'
    show
        SparqlJsonResultsCodec,
        SparqlJsonResultsDecoder,
        SparqlJsonResultsEncoder,
        sparqlJsonResults;
