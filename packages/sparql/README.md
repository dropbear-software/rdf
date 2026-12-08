# package:sparql

W3C [SPARQL 1.2 Protocol](https://www.w3.org/TR/sparql12-protocol/) (including IETF [RFC 10008 HTTP `QUERY`](https://www.rfc-editor.org/rfc/rfc10008)) query and update HTTP clients and framework-neutral server handler, [SPARQL 1.2 Service Description](https://www.w3.org/TR/sparql12-service-description/) vocabularies and graph builder, [SPARQL 1.2 Query Results JSON (`.srj`)](https://www.w3.org/TR/sparql12-results-json/) codec, [SPARQL 1.2 Graph Store Protocol (GSP)](https://www.w3.org/TR/sparql12-graph-store-protocol/) HTTP client and server handler, and transport-free executor contracts for Dart across the Native Dart VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Entry-Point Barrels

`package:sparql` partitions its exports across eight barrels so web, server, and mobile applications only bundle the layers they use:

| Barrel | Contents | Excluded From Bundle |
| :--- | :--- | :--- |
| `package:sparql/sparql.dart` | `GraphStore`, `SparqlQueryExecutor`, `SparqlUpdateExecutor`, `SparqlQueryDataset`, `SparqlUpdateDataset`, `SparqlQueryResult` (`SparqlSelectResults`, `SparqlAskResult`, `SparqlGraphResult`, `SparqlSolution`), `encodeSparqlTerm`, `SparqlException` / `GraphStoreException` (`GraphStoreTimeoutException`) / `SparqlProtocolException` / `SparqlEngineException` | `InMemoryDataset`, `InMemoryGraphStore`, `package:http`, Service Description vocabularies, `.srj` and RDF graph codecs |
| `package:sparql/results_json.dart` | `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, `sparqlJsonResults`, `SparqlResultsDocument`, `SparqlSelectResults`, `SparqlAskResult`, `SparqlSolution` | `package:http`, HTTP clients/handlers, `TurtleDecoder` / `NTriplesDecoder` |
| `package:sparql/service_description.dart` | `SdIris` / `Sd`, `SparqlVersionIris` / `SparqlVersions`, `W3cFormatIris` / `W3cFormats`, `W3cEntailmentRegimeIris` / `W3cEntailmentRegimes`, `Owl2ProfileIris` / `Owl2Profiles`, `buildSparqlServiceDescription` | `package:http`, `package:http_parser`, HTTP clients/handlers, `.srj`, `Turtle*` / `NTriples*`, `InMemoryDataset` |
| `package:sparql/protocol_client.dart` | `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `SparqlQueryTransportMode` (including `queryDirect`), `SparqlUpdateTransportMode`, `RdfGraphMediaCodec`, `SparqlJsonResultsCodec`, SPARQL query/update contracts, models, `encodeSparqlTerm`, and `SparqlException` / `SparqlProtocolException` | `SparqlHttpHandler`, `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset`, Service Description vocabularies (plus `TurtleDecoder` / `NTriplesDecoder` when `graphCodecs: const []` or using `SparqlUpdateHttpClient` alone) |
| `package:sparql/protocol_server.dart` | `SparqlHttpHandler`, `SparqlHttpResponse`, `SparqlServerDiagnostic`, `SparqlDiagnosticStage`, `RdfGraphMediaCodec`, `SparqlJsonResultsCodec` / `SparqlJsonResultsEncoder`, SPARQL query/update contracts, models, `encodeSparqlTerm`, and `SparqlException` / `SparqlEngineException` / `SparqlProtocolException` | `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset`, Service Description vocabularies, `SparqlJsonResultsDecoder`, `TurtleDecoder`, `NTriplesDecoder` (plus `TurtleEncoder` / `NTriplesEncoder` when `graphCodecs: const []`) |
| `package:sparql/gsp.dart` | GSP contracts (`GraphStore`, `GspGraphTarget`, `GraphHeadInfo`, outcomes, `SparqlException`, `GraphStoreException`) + `InMemoryGraphStore` | `package:http`, HTTP clients/handlers, SPARQL query/update types, Service Description, RDF syntax codecs |
| `package:sparql/gsp_client.dart` | `GspHttpClient`, `GspAddressingMode`, `RdfGraphMediaCodec`, GSP contracts, `SparqlException` / `GraphStoreException` | `GspHttpHandler`, `SparqlHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset` (plus unused codecs when `codecs:` is narrowed) |
| `package:sparql/gsp_server.dart` | `GspHttpHandler`, `GspResponse`, `SparqlHttpResponse`, `SparqlServerDiagnostic`, `SparqlDiagnosticStage`, `SparqlEngineException`, `InMemoryGraphStore`, `RdfGraphMediaCodec`, GSP contracts, `SparqlException` / `GraphStoreException` | `GspHttpClient`, `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `SparqlHttpHandler`, `.srj`, Service Description |

## SPARQL 1.2 Protocol Query, HTTP `QUERY`, & Update (`package:sparql/protocol_client.dart`)

`SparqlQueryHttpClient` defaults to `SparqlQueryTransportMode.auto` (`GET` up to `2,048` URL bytes, falling back to `POST application/x-www-form-urlencoded`). Callers targeting servers and proxies that support IETF RFC 10008 can opt into `SparqlQueryTransportMode.queryDirect` (HTTP `QUERY` with `Content-Type: application/sparql-query`) — and inspect `SparqlStatusException.allow` on `405 Method Not Allowed` responses to detect legacy endpoints:

```dart
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_client.dart';

Future<void> main() async {
  final queryClient = SparqlQueryHttpClient(
    endpointIri: Iri.parse('https://rdf.example.org/sparql?namespace=prod'),
    // Optional: pass `graphCodecs: const []` on web to tree-shake Turtle/N-Triples
    // when running only SELECT and ASK queries.
    maxGraphTriples: 500000,
    requestTimeout: const Duration(seconds: 15),
  );
  final updateClient = SparqlUpdateHttpClient(
    endpointIri: Iri.parse('https://rdf.example.org/update?namespace=prod'),
    requestTimeout: const Duration(seconds: 15),
  );

  try {
    // Ground-term escaping (`ECHAR`-strict; rejects BlankNodes in O(1)):
    final targetLabel = encodeSparqlTerm(
      Literal.langString('مرحبا', 'ar', BaseDirection.rtl),
    );

    final sparql = '''
      PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
      SELECT ?entity ?claim WHERE {
        ?entity rdfs:label $targetLabel .
        OPTIONAL { ?reifier <http://www.w3.org/1999/02/22-rdf-syntax-ns#reifies> ?claim }
      }
    ''';

    SparqlSelectResults rows;
    try {
      rows = await queryClient.select(
        sparql,
        transportMode: SparqlQueryTransportMode.queryDirect,
      );
    } on SparqlStatusException catch (e) {
      if (e.statusCode == 405 && !(e.allow?.contains('QUERY') ?? false)) {
        rows = await queryClient.select(sparql); // Fallback to GET / POST
      } else {
        rethrow;
      }
    }

    for (final row in rows.bindings) {
      if (row case {'entity': IriTerm(:final iri)}) {
        print('Matched entity: ${iri.value} (claim bound: ${row.isBound("claim")})');
      }
    }

    final exists = await queryClient.ask('ASK WHERE { ?s ?p $targetLabel }');
    print('Exists: $exists');

    await updateClient.update('''
      INSERT DATA {
        GRAPH <https://rdf.example.org/graphs/audit> {
          <https://rdf.example.org/events/1> <https://rdf.example.org/vocab#label> $targetLabel .
        }
      }
    ''');
  } finally {
    await queryClient.close();
    await updateClient.close();
  }
}
```

## W3C SPARQL 1.2 Service Description (`package:sparql/service_description.dart`)

`SparqlHttpHandler` is **private-by-default**: `serviceDescription` defaults to `null` (returning `400 Bad Request` with an empty body on bare `GET /sparql` so private or multi-tenant endpoints never disclose capabilities or graph topology unprompted).

Public endpoints can opt in by passing any `Graph` (`<= 1,000,000` triples) containing at least one `(_, sd:endpoint, <endpointBaseIri>)` triple — either built programmatically with `buildSparqlServiceDescription(...)` or decoded from a static `.ttl` document:

```dart
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/service_description.dart';

Graph createEndpointDescription(Iri publicEndpointIri) {
  final serviceNode = BlankNode();
  final datasetNode = BlankNode();
  final defaultGraphNode = BlankNode();

  return buildSparqlServiceDescription(
    endpointIri: publicEndpointIri,
    serviceNode: serviceNode,
    supportedLanguages: <IriTerm>[Sd.sparqlQuery, Sd.sparqlUpdate],
    supportedVersions: <IriTerm>[
      SparqlVersions.version11,
      SparqlVersions.version12,
    ],
    features: <IriTerm>[Sd.emptyGraphs, Sd.basicFederatedQuery],
    resultFormats: <IriTerm>[
      W3cFormats.sparqlResultsJson,
      W3cFormats.turtle,
      W3cFormats.nTriples,
    ],
    inputFormats: <IriTerm>[W3cFormats.turtle, W3cFormats.nTriples],
    defaultEntailmentRegime: W3cEntailmentRegimes.simple,
    additionalTriples: <Triple>[
      Triple(serviceNode, Sd.defaultDataset, datasetNode),
      Triple(datasetNode, Rdf.type, Sd.dataset),
      Triple(datasetNode, Sd.defaultGraph, defaultGraphNode),
      Triple(defaultGraphNode, Rdf.type, Sd.graphClass),
    ],
  );
}
```

## SPARQL 1.2 Protocol Server (`package:sparql/protocol_server.dart`)

`SparqlHttpHandler` serves `/query`, `/update`, or unified `/sparql` endpoints over `GET`, `HEAD`, `POST`, and RFC 10008 HTTP `QUERY` (read-only) backed by any `SparqlQueryExecutor` and/or `SparqlUpdateExecutor` (such as `OxigraphStore` from `package:oxigraph` or downstream `SparqlQueryHttpClient` / `SparqlUpdateHttpClient` proxies).

Both `SparqlHttpHandler` and `GspHttpHandler` return shared `SparqlHttpResponse` values, invoke `onDiagnostic` synchronously in the caller's active `Zone` with `stage` (`SparqlDiagnosticStage`) and `elapsed` (`Duration`), and leave unconsumed single-subscription `body` streams untouched on `404 Not Found` path misses so combined `/sparql` + `/store` routers can chain handlers directly:

```dart
import 'dart:async';
import 'dart:io';

import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_server.dart';
import 'package:sparql/protocol_server.dart';
import 'package:sparql/service_description.dart';

Future<void> serveSparqlAndGsp(
  HttpServer server, {
  required SparqlQueryExecutor queryEngine,
  required SparqlUpdateExecutor updateEngine,
  required GraphStore gspStore,
}) async {
  final endpointIri = Iri.parse('https://data.example.org/sparql');
  final storeIri = Iri.parse('https://data.example.org/store');

  void logDiagnostic(SparqlServerDiagnostic diag) {
    final traceId = Zone.current[#traceId] ?? '-';
    stderr.writeln(
      '[trace=$traceId] HTTP ${diag.statusCode} ${diag.method} '
      '${diag.redactedTarget} [${diag.stage.name}, '
      '${diag.elapsed.inMicroseconds}us]: ${diag.message}',
    );
  }

  final sparqlHandler = SparqlHttpHandler(
    endpointIri: endpointIri,
    queryExecutor: queryEngine,
    updateExecutor: updateEngine,
    // Omit `serviceDescription` on private endpoints to keep bare GET disabled (400).
    serviceDescription: buildSparqlServiceDescription(
      endpointIri: endpointIri,
      supportedLanguages: <IriTerm>[Sd.sparqlQuery, Sd.sparqlUpdate],
      supportedVersions: <IriTerm>[SparqlVersions.version12],
    ),
    requestTimeout: const Duration(seconds: 15),
    onDiagnostic: logDiagnostic,
  );
  final gspHandler = GspHttpHandler(
    store: gspStore,
    storeIri: storeIri,
    requestTimeout: const Duration(seconds: 15),
    onDiagnostic: logDiagnostic,
  );

  await for (final HttpRequest req in server) {
    final headers = <String, String>{};
    req.headers.forEach((name, values) => headers[name] = values.join(', '));
    final traceId = req.headers.value('x-request-id') ?? 'local';

    final res = await runZoned(
      () async {
        final first = await sparqlHandler.handle(req.method, req.uri, headers, req);
        if (first.statusCode != 404) return first;
        return gspHandler.handle(req.method, req.uri, headers, req);
      },
      zoneValues: <Object?, Object?>{#traceId: traceId},
    );

    req.response.statusCode = res.statusCode;
    res.headers.forEach(req.response.headers.set);
    await req.response.addStream(res.body);
    await req.response.close();
  }
}
```

> **URL `+` vs. Form `+` Encoding Note:** Per RFC 3986 and W3C SPARQL 1.2 Protocol, `'+'` in URL query strings (`GET /sparql?query=...`) is a literal plus sign (`%20` encodes a space), whereas `'+'` in `POST` or `QUERY` `application/x-www-form-urlencoded` bodies decodes to `' '`. Avoid building raw `GET` SPARQL URLs with `Uri.http(..., queryParameters)` (which encodes spaces as `'+'`); use `SparqlQueryHttpClient` or `Uri.encodeComponent` instead.

## Standalone `.srj` Decoding & Encoding (`package:sparql/results_json.dart`)

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/results_json.dart';

void main() {
  const payload = '''
  {
    "head": { "vars": ["s", "dirLabel"] },
    "results": {
      "bindings": [
        {
          "s": { "type": "bnode", "value": "b0" },
          "dirLabel": { "type": "literal", "value": "مرحبا", "xml:lang": "ar", "its:dir": "rtl" }
        }
      ]
    }
  }
  ''';

  final doc = sparqlJsonResults.decodeUtf8(
    Uint8List.fromList(utf8.encode(payload)),
  );
  if (doc case SparqlSelectResults(:final bindings)) {
    final first = bindings.single;
    final label = first['dirLabel']! as Literal;
    print('${label.lexicalForm} (${label.language}@${label.baseDirection})');
  }

  final reencoded = sparqlJsonResults.encode(doc);
  print(reencoded);
}
```

## Graph Store Protocol Client Usage (`package:sparql/gsp_client.dart`)

```dart
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_client.dart';

Future<void> main() async {
  final storeIri = Iri.parse('https://data.example.org/gsp');
  final client = GspHttpClient(
    storeIri: storeIri,
    // Optional: GspAddressingMode.direct for child named graphs under storeIri.
    addressingMode: GspAddressingMode.indirect,
    // Optional: pass `const [RdfGraphMediaCodec.ntriples]` on web to tree-shake Turtle.
    codecs: RdfGraphMediaCodec.defaultCodecs,
    defaultHeaders: const <String, String>{'Authorization': 'Bearer token'},
    maxResponseBytes: 16 * 1024 * 1024,
    maxGraphTriples: 1000000,
    requestTimeout: const Duration(seconds: 15),
  );

  try {
    final target = GspGraphTarget.named(
      Iri.parse('https://bücher.example/catalog'),
    );
    final graph = Graph([
      Triple(
        IriTerm.parse('https://bücher.example/book/1'),
        Rdf.type,
        Rdfs.resource,
      ),
    ]);

    await client.put(
      target,
      graph,
      timeout: const Duration(seconds: 5),
      headers: const <String, String>{'X-Request-Id': 'put-1'},
    );
    final headInfo = await client.head(target);
    print('HEAD profile: ${headInfo?.minimumProfile?.label ?? "unparameterized"}');

    final snapshot = await client.get(target);
    print('Triples: ${snapshot?.length}');
  } finally {
    await client.close();
  }
}
```

### Indirect vs. Direct GSP Addressing

* **Indirect (`GspAddressingMode.indirect`, default):** Sends requests to `<storeIri>?default` or `<storeIri>?graph=<percent-encoded-iri>`. Works with any absolute fragment-free named graph IRI, including third-party domains, IRIs containing `?query` or `+`, double-encoded `%25XX` octets, and internationalized domain names (`https://bücher.example/...`).
* **Direct (`GspAddressingMode.direct`):** Sends named-graph requests directly to `<storeIri>/<relative-path>` (decoding non-ASCII UTF-8 `ucschar` path octets per RFC 3987 §3.2 while routing `defaultGraph` to `<storeIri>?default` and `create` to `POST <storeIri>`).

## Graph Store Protocol Server Usage (`package:sparql/gsp_server.dart`)

`GspHttpHandler` accepts plain HTTP primitives `(method, requestUri, headers, body)` anchored to an explicit public `storeIri` so reverse-proxy internal URLs (`http://127.0.0.1:8080/...`) and authority credentials never corrupt graph keys, relative `<IRIREF>` resolution, or `201 Created` `Location` headers.

```dart
import 'dart:io';

import 'package:iri/iri.dart';
import 'package:sparql/gsp_server.dart';

Future<void> serveGsp(HttpServer server, Iri publicStoreIri) async {
  final store = InMemoryGraphStore(baseIri: publicStoreIri);
  final handler = GspHttpHandler(
    store: store,
    storeIri: publicStoreIri,
    maxPayloadBytes: 16 * 1024 * 1024,
    maxMultipartParts: 64,
    maxGraphTriples: 1000000,
    requestTimeout: const Duration(seconds: 15),
    onDiagnostic: (diag) {
      stderr.writeln(
        '[GSP ${diag.statusCode}] ${diag.method} ${diag.redactedTarget} '
        '[${diag.stage.name}, ${diag.elapsed.inMicroseconds}us]: ${diag.message}',
      );
    },
  );

  await for (final HttpRequest req in server) {
    final headers = <String, String>{};
    req.headers.forEach((name, values) => headers[name] = values.join(', '));
    final gspRes = await handler.handle(req.method, req.uri, headers, req);
    req.response.statusCode = gspRes.statusCode;
    gspRes.headers.forEach(req.response.headers.set);
    await req.response.addStream(gspRes.body);
    await req.response.close();
  }
}
```

### Adapting to `package:shelf`

```dart
// shelf.Handler gspShelfAdapter(GspHttpHandler handler) =>
//     (shelf.Request req) async {
//       final res = await handler.handle(
//         req.method,
//         req.requestedUri,
//         req.headers,
//         req.read(),
//       );
//       return shelf.Response(res.statusCode, body: res.body, headers: res.headers);
//     };
```

## Protocol Safety, Quotas, & Redacted Diagnostics

* **Redirect Write-Loss Protection (`followRedirects = false`):** `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, and `GspHttpClient` block HTTP redirects uniformly across all verbs, preventing `301`/`302`/`303` `POST -> GET` silent write loss and stale `CONSTRUCT` / GSP base IRIs.
* **Two-Axis RDF Graph & `.srj` Quotas (`maxGraphTriples` & Heap Sizing):**
  * `RdfGraphMediaCodec` enforces `defaultMaxNestingDepth = 256` on Turtle collections, blank-node property lists, and RDF 1.2 `TripleTerm`s, while `SparqlQueryHttpClient`, `GspHttpClient`, and `GspHttpHandler` enforce `maxGraphTriples` (`1,000,000` distinct triples by default, independent of `maxPayloadBytes` / `maxResponseBytes` since compact Turtle collection syntax `(1 1 1 ...)` can amplify `16 MiB` into `~16.7M` triples). In Dart, `1,000,000` indexed `InMemoryGraph` triples occupy roughly `350–450 MiB` of isolate heap; tune `maxGraphTriples` lower (for example `100,000`–`250,000`) on memory-constrained serverless containers or concurrent request handlers.
  * `SparqlJsonResultsCodec` enforces `maxJsonDepth` (`1,024`), `maxTripleTermDepth` (`256`), and `maxSelectCells` (`2,097,152`); `SparqlHttpHandler` enforces `maxPayloadBytes` (`16 MiB`) and `maxDatasetIris` (`1,024`); and `GspHttpHandler` enforces `maxPayloadBytes` (`16 MiB`) and `maxMultipartParts` (`64`).
* **End-to-End Request Deadlines (`requestTimeout`):** Both `SparqlHttpHandler` and `GspHttpHandler` enforce `requestTimeout` in two phases (Phase 1 bounds handler-owned inbound stream reads and `0`-byte probes, returning `503` on stalls; Phase 2 passes the remaining budget directly to the store/executor `timeout` parameter). Always configure a positive `requestTimeout` (e.g., `const Duration(seconds: 15)`) in internet-facing deployments to defend against Slowloris stream stalls.
* **Credential, Query, & Payload Redaction:** `SparqlException` (`GraphStoreException`, `SparqlProtocolException`, and `SparqlEngineException`) and `SparqlServerDiagnostic` strip `?query` / `#fragment` components at construction time, mask `//***@` and `%2F%2F***%40` authority credentials, report only numeric `(line L, column C, offset O)` coordinates on inbound server RDF syntax failures (`cause: null`), and escape Unicode `Bidi_Control` characters.

## Runnable Examples

* [`example/sparql_protocol_example.dart`](./example/sparql_protocol_example.dart) — Loopback W3C SPARQL 1.2 Protocol client-server round-trip demonstrating opt-in W3C Service Description discovery, RFC 10008 HTTP `QUERY` (`queryDirect`), `SparqlUpdateHttpClient`, `encodeSparqlTerm`, and `SparqlServerDiagnostic` (`stage` + `elapsed`).
* [`example/gsp_example.dart`](./example/gsp_example.dart) — Offline W3C SPARQL 1.2 Graph Store Protocol (`GspHttpClient`, `GspHttpHandler`, `InMemoryGraphStore`, `requestTimeout`, and nullable `GraphHeadInfo.minimumProfile`).
* [`example/wikidata_live_example.dart`](./example/wikidata_live_example.dart) — Live HTTPS query against the public Wikidata Query Service (`https://query.wikidata.org/sparql`, no API key required).
