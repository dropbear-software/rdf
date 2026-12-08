/// Transport-free W3C SPARQL 1.2 Graph Store Protocol contracts ([GraphStore],
/// [GspGraphTarget], [SparqlException], [GraphStoreException]) and
/// snapshot-isolated [InMemoryGraphStore].
///
/// Import `package:sparql/sparql.dart` for pure contracts without
/// [InMemoryGraphStore], `package:sparql/gsp_client.dart` for `GspHttpClient`,
/// or `package:sparql/gsp_server.dart` for `GspHttpHandler`.
///
/// {@canonicalFor in_memory_graph_store.InMemoryGraphStore}
library;

import 'src/gsp/graph_store.dart';
import 'src/gsp/gsp_exception.dart';
import 'src/gsp/gsp_target.dart';
import 'src/gsp/in_memory_graph_store.dart';
import 'src/sparql_base_exception.dart';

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
export 'src/sparql_base_exception.dart' show SparqlException;
