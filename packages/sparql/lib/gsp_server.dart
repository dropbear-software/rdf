/// Server-only W3C SPARQL 1.2 Graph Store Protocol HTTP handler
/// ([GspHttpHandler], [GspResponse], [SparqlHttpResponse]),
/// [InMemoryGraphStore], media-type codecs ([RdfGraphMediaCodec]), and
/// [GraphStore] contracts.
///
/// Import `package:sparql/sparql.dart` for pure contracts,
/// `package:sparql/gsp.dart` for transport-free `InMemoryGraphStore`, or
/// `package:sparql/gsp_client.dart` for `GspHttpClient`.
///
/// {@canonicalFor gsp_http_handler.GspHttpHandler}
/// {@canonicalFor sparql_http_response.GspResponse}
library;

import 'src/gsp/graph_store.dart';
import 'src/gsp/in_memory_graph_store.dart';
import 'src/gsp/server/gsp_http_handler.dart';
import 'src/http/sparql_http_response.dart';
import 'src/media/rdf_graph_media_codec.dart';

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
export 'src/gsp/in_memory_graph_store.dart' show InMemoryGraphStore;
export 'src/gsp/server/gsp_http_handler.dart' show GspHttpHandler;
export 'src/http/sparql_http_response.dart'
    show GspResponse, SparqlHttpResponse;
export 'src/http/sparql_server_diagnostic.dart'
    show SparqlDiagnosticStage, SparqlServerDiagnostic;
export 'src/media/rdf_graph_media_codec.dart' show RdfGraphMediaCodec;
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
