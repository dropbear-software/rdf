/// Transport-free W3C SPARQL 1.2 Query Results JSON
/// (`application/sparql-results+json`, `.srj`) codec ([SparqlJsonResultsCodec],
/// [SparqlJsonResultsDecoder], [SparqlJsonResultsEncoder], [sparqlJsonResults])
/// and result models ([SparqlResultsDocument], [SparqlSelectResults],
/// [SparqlAskResult], [SparqlSolution]).
///
/// Contains zero `package:http` or RDF graph parser (`TurtleDecoder` /
/// `NTriplesDecoder`) dependencies. Import `package:sparql/protocol_client.dart`
/// for `SparqlQueryHttpClient` and `SparqlUpdateHttpClient`.
///
/// {@canonicalFor sparql_json_results_codec.SparqlJsonResultsCodec}
/// {@canonicalFor sparql_json_results_codec.SparqlJsonResultsDecoder}
/// {@canonicalFor sparql_json_results_codec.SparqlJsonResultsEncoder}
/// {@canonicalFor sparql_json_results_codec.sparqlJsonResults}
library;

import 'src/protocol/sparql_result.dart';
import 'src/results_json/sparql_json_results_codec.dart';

export 'src/protocol/sparql_result.dart'
    show
        SparqlAskResult,
        SparqlResultsDocument,
        SparqlSelectResults,
        SparqlSolution;
export 'src/results_json/sparql_json_results_codec.dart'
    show
        SparqlJsonResultsCodec,
        SparqlJsonResultsDecoder,
        SparqlJsonResultsEncoder,
        sparqlJsonResults;
