/// Transport-free W3C SPARQL 1.2 Graph Store Protocol contracts and
/// snapshot-isolated [InMemoryGraphStore].
///
/// Import `package:sparql/sparql.dart` for pure contracts without
/// [InMemoryGraphStore], `package:sparql/gsp_client.dart` for `GspHttpClient`,
/// or `package:sparql/gsp_server.dart` for `GspHttpHandler`.
library;

import 'src/gsp/in_memory_graph_store.dart';

export 'sparql.dart';
export 'src/gsp/in_memory_graph_store.dart' show InMemoryGraphStore;
