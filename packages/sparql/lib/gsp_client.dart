/// Client-only W3C SPARQL 1.2 Graph Store Protocol HTTP client
/// ([GspHttpClient]), media-type codecs ([RdfGraphMediaCodec]), and
/// [GraphStore] contracts without server handlers or `InMemoryDataset` bundle
/// dependencies.
///
/// Import `package:sparql/sparql.dart` for pure contracts,
/// `package:sparql/gsp.dart` for `InMemoryGraphStore`, or
/// `package:sparql/gsp_server.dart` for `GspHttpHandler`.
///
/// {@canonicalFor gsp_http_client.GspAddressingMode}
/// {@canonicalFor gsp_http_client.GspHttpClient}
/// {@canonicalFor rdf_graph_media_codec.RdfGraphMediaCodec}
library;

import 'src/gsp/client/gsp_http_client.dart';
import 'src/gsp/graph_store.dart';
import 'src/media/rdf_graph_media_codec.dart';

export 'src/gsp/client/gsp_http_client.dart'
    show GspAddressingMode, GspHttpClient;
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
export 'src/media/rdf_graph_media_codec.dart' show RdfGraphMediaCodec;
export 'src/sparql_base_exception.dart' show SparqlException;
