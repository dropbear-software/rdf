/// Transport-free W3C SPARQL 1.2 Graph Store Protocol (`GraphStore`) domain
/// contracts, target selectors, outcome types, and credential-redacted
/// exception hierarchy.
///
/// Import `package:sparql/gsp.dart` for `InMemoryGraphStore`,
/// `package:sparql/gsp_client.dart` for `GspHttpClient`, or
/// `package:sparql/gsp_server.dart` for `GspHttpHandler`.
library;

export 'src/gsp/graph_store.dart'
    show GraphDeleteOutcome, GraphHeadInfo, GraphStore, GraphWriteOutcome;
export 'src/gsp/gsp_exception.dart'
    show
        GraphStoreException,
        GraphStoreFormatException,
        GraphStoreQuotaException,
        GraphStoreStatusException,
        GraphStoreTransportException;
export 'src/gsp/gsp_target.dart'
    show GspDefaultGraphTarget, GspGraphTarget, GspNamedGraphTarget;
