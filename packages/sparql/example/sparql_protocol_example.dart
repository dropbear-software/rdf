import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:sparql/protocol_client.dart';
import 'package:sparql/protocol_server.dart';
import 'package:sparql/service_description.dart';

/// Minimal in-memory [SparqlQueryExecutor] + [SparqlUpdateExecutor] used to
/// demonstrate a socket-free loopback round-trip with [SparqlHttpHandler].
final class _DemoMemoryEngine
    implements SparqlQueryExecutor, SparqlUpdateExecutor {
  final List<Triple> _triples = <Triple>[];

  @override
  Future<void> update(
    String update, {
    SparqlUpdateDataset? dataset,
    Duration? timeout,
  }) async {
    final alice = IriTerm.parse('https://example.org/people/alice');
    final greetPred = IriTerm.parse('https://example.org/greet');
    final greeting = Literal.langString('مرحبا', 'ar', BaseDirection.rtl);
    _triples.add(Triple(alice, greetPred, greeting));
  }

  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    if (query.trim().isEmpty) {
      throw SparqlSyntaxException(
        operation: 'query',
        target: 'https://rdf.example.org/sparql',
        cause: 'SPARQL syntax error at line 1, column 1.',
      );
    }
    if (query.startsWith('ASK')) {
      return SparqlAskResult(_triples.isNotEmpty);
    }
    if (query.startsWith('CONSTRUCT')) {
      return SparqlGraphResult(Graph(_triples));
    }
    final first = _triples.first;
    final quotedClaim = TripleTerm(
      Triple(
        first.subject,
        IriTerm.parse('http://xmlns.com/foaf/0.1/name'),
        Literal.string('Alice'),
      ),
    );
    return SparqlSelectResults(
      variables: const <String>['person', 'greeting', 'claim'],
      bindings: <Map<String, RdfTerm>>[
        <String, RdfTerm>{
          'person': first.subject,
          'greeting': first.object,
          'claim': quotedClaim,
        },
      ],
    );
  }

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async =>
      (await this.query(query, dataset: dataset, timeout: timeout))
          as SparqlSelectResults;

  @override
  Future<bool> ask(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => ((await this.query(
    query,
    dataset: dataset,
    timeout: timeout,
  )) as SparqlAskResult).value;

  @override
  Future<Graph> construct(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => ((await this.query(
    query,
    dataset: dataset,
    timeout: timeout,
  )) as SparqlGraphResult).graph;

  @override
  Future<Graph> describe(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => ((await this.query(
    query,
    dataset: dataset,
    timeout: timeout,
  )) as SparqlGraphResult).graph;

  @override
  Future<void> close() async {}
}

/// Self-contained W3C SPARQL 1.2 Protocol client-server example demonstrating
/// [SparqlHttpHandler], [SparqlUpdateHttpClient], [SparqlQueryHttpClient]
/// (`select`, `ask`, `construct`), [encodeSparqlTerm], slot-indexed
/// [SparqlSolution] map pattern matching, and [SparqlServerDiagnostic].
Future<void> main() async {
  final endpointIri = Iri.parse('https://rdf.example.org/sparql');
  final alice = IriTerm.parse('https://example.org/people/alice');
  final greeting = Literal.langString('مرحبا', 'ar', BaseDirection.rtl);

  final engine = _DemoMemoryEngine();
  final serviceDescription = buildSparqlServiceDescription(
    endpointIri: endpointIri,
    supportedLanguages: <IriTerm>[Sd.sparqlQuery, Sd.sparqlUpdate],
    supportedVersions: <IriTerm>[
      SparqlVersions.version11,
      SparqlVersions.version12,
    ],
    features: <IriTerm>[Sd.emptyGraphs],
    resultFormats: <IriTerm>[
      W3cFormats.sparqlResultsJson,
      W3cFormats.turtle,
      W3cFormats.nTriples,
    ],
    inputFormats: <IriTerm>[W3cFormats.turtle, W3cFormats.nTriples],
  );
  final handler = SparqlHttpHandler(
    endpointIri: endpointIri,
    queryExecutor: engine,
    updateExecutor: engine,
    serviceDescription: serviceDescription,
    requestTimeout: const Duration(seconds: 10),
    onDiagnostic: (diag) {
      print(
        'Diagnostic -> HTTP ${diag.statusCode} ${diag.method} '
        '${diag.redactedTarget} [${diag.stage.name}, '
        '${diag.elapsed.inMicroseconds}us]: ${diag.message}',
      );
    },
  );

  // Wire SparqlHttpHandler into a socket-free loopback HTTP transport:
  final transport = MockClient.streaming((request, bodyStream) async {
    final res = await handler.handle(
      request.method,
      request.url,
      request.headers,
      bodyStream,
    );
    return http.StreamedResponse(
      res.body,
      res.statusCode,
      headers: res.headers,
    );
  });

  final queryClient = SparqlQueryHttpClient(
    endpointIri: endpointIri,
    httpClient: transport,
    requestTimeout: const Duration(seconds: 10),
  );
  final updateClient = SparqlUpdateHttpClient(
    endpointIri: endpointIri,
    httpClient: transport,
    requestTimeout: const Duration(seconds: 10),
  );

  try {
    // 0. Discover endpoint capabilities via bare GET Service Description:
    final sdResponse = await transport.get(
      endpointIri.toUri(),
      headers: const <String, String>{'Accept': 'text/turtle'},
    );
    final discoveredSd = turtle.decode(sdResponse.body);
    print(
      'Service Description -> HTTP ${sdResponse.statusCode} '
      '(${discoveredSd.length} triples)',
    );

    // 1. Safe ground-term interpolation (`ECHAR`-strict; rejects BlankNodes):
    final encodedGreeting = encodeSparqlTerm(greeting);
    await updateClient.update(
      'INSERT DATA { ${encodeSparqlTerm(alice)} <https://example.org/greet> $encodedGreeting }',
      dataset: SparqlUpdateDataset(
        usingGraphIris: <Iri>[
          Iri.parse('https://rdf.example.org/graphs/g1#v2'),
        ],
      ),
    );
    print('UPDATE completed cleanly');

    // 2. Execute SELECT over IETF RFC 10008 HTTP QUERY (`queryDirect`) and destructure slot-indexed SparqlSolution rows:
    final selectRes = await queryClient.select(
      'SELECT ?person ?greeting ?claim WHERE { ?person ?p $encodedGreeting }',
      transportMode: SparqlQueryTransportMode.queryDirect,
    );
    for (final row in selectRes.bindings) {
      if (row case {
        'person': IriTerm(:final iri),
        'greeting': Literal(:final lexicalForm, :final baseDirection),
        'claim': TripleTerm(:final triple),
      }) {
        print(
          'SELECT row -> ${iri.value}, "$lexicalForm" (${baseDirection?.value}), '
          'claim object=${triple.object}',
        );
      }
    }

    // 3. Execute boolean ASK query:
    final exists = await queryClient.ask(
      'ASK WHERE { ?s ?p $encodedGreeting }',
    );
    print('ASK result -> $exists');

    // 4. Execute CONSTRUCT query:
    final graph = await queryClient.construct('CONSTRUCT WHERE { ?s ?p ?o }');
    print('CONSTRUCT graph triples -> ${graph.length}');
  } finally {
    await queryClient.close();
    await updateClient.close();
    await engine.close();
    transport.close();
  }
}
