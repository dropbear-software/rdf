# package:sparql

W3C [SPARQL 1.2 Protocol](https://www.w3.org/TR/sparql12-protocol/) query and update HTTP clients, [SPARQL 1.2 Query Results JSON (`.srj`)](https://www.w3.org/TR/sparql12-results-json/) codec, [SPARQL 1.2 Graph Store Protocol (GSP)](https://www.w3.org/TR/sparql12-graph-store-protocol/) HTTP client and framework-neutral server handler, and transport-free executor contracts for Dart across the Native Dart VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Entry-Point Barrels

`package:sparql` partitions its exports across six barrels so web and mobile applications only bundle the layers they use:

| Barrel | Contents | Excluded From Bundle |
| :--- | :--- | :--- |
| `package:sparql/sparql.dart` | `GraphStore`, `SparqlQueryExecutor`, `SparqlUpdateExecutor`, `SparqlQueryDataset`, `SparqlUpdateDataset`, `SparqlQueryResult` (`SparqlSelectResults`, `SparqlAskResult`, `SparqlGraphResult`, `SparqlSolution`), `encodeSparqlTerm`, `SparqlException` / `GraphStoreException` / `SparqlProtocolException` | `InMemoryDataset`, `InMemoryGraphStore`, `package:http`, `.srj` and RDF graph codecs |
| `package:sparql/results_json.dart` | `SparqlJsonResultsCodec`, `SparqlJsonResultsDecoder`, `SparqlJsonResultsEncoder`, `sparqlJsonResults`, `SparqlResultsDocument`, `SparqlSelectResults`, `SparqlAskResult`, `SparqlSolution` | `package:http`, HTTP clients/handlers, `TurtleDecoder` / `NTriplesDecoder` |
| `package:sparql/protocol_client.dart` | `SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `SparqlQueryTransportMode`, `SparqlUpdateTransportMode`, `RdfGraphMediaCodec`, `SparqlJsonResultsCodec`, SPARQL query/update contracts, models, and `encodeSparqlTerm` | `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset` (plus `TurtleDecoder` / `NTriplesDecoder` when `graphCodecs: const []` or using `SparqlUpdateHttpClient` alone) |
| `package:sparql/gsp.dart` | GSP contracts (`GraphStore`, `GspGraphTarget`, outcomes, `SparqlException`, `GraphStoreException`) + `InMemoryGraphStore` | `package:http`, HTTP clients/handlers, SPARQL query/update types, RDF syntax codecs |
| `package:sparql/gsp_client.dart` | `GspHttpClient`, `GspAddressingMode`, `RdfGraphMediaCodec`, GSP contracts, `SparqlException` | `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset` (plus unused codecs when `codecs:` is narrowed) |
| `package:sparql/gsp_server.dart` | `GspHttpHandler`, `GspResponse`, `InMemoryGraphStore`, `RdfGraphMediaCodec`, GSP contracts, `SparqlException` | `GspHttpClient`, `SparqlQueryHttpClient`, `SparqlUpdateHttpClient` |

## SPARQL 1.2 Protocol Query & Update (`package:sparql/protocol_client.dart`)

```dart
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_client.dart';

Future<void> main() async {
  final queryClient = SparqlQueryHttpClient(
    endpointIri: Iri.parse('https://rdf.example.org/sparql?namespace=prod'),
    // Optional: pass `graphCodecs: const []` on web to tree-shake Turtle/N-Triples
    // when running only SELECT and ASK queries.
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

    final rows = await queryClient.select('''
      PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
      SELECT ?entity ?claim WHERE {
        ?entity rdfs:label $targetLabel .
        OPTIONAL { ?reifier <http://www.w3.org/1999/02/22-rdf-syntax-ns#reifies> ?claim }
      }
    ''');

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
    maxResponseBytes: 16 * 1024 * 1024,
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

    await client.put(target, graph);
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

`GspHttpHandler` accepts plain HTTP primitives `(method, requestUri, headers, body)` anchored to an explicit public `storeIri` so reverse-proxy internal URLs (`http://127.0.0.1:8080/...`) never corrupt graph keys or `Location` headers.

### Adapting to `dart:io` `HttpServer`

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

* **Redirect Write-Loss Protection (`followRedirects = false`):** `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` block HTTP redirects uniformly across `GET` and `POST`, preventing `301`/`302`/`303` `POST -> GET` silent update write loss and stale `CONSTRUCT` base IRIs.
* **Bounded `.srj` & Stream Quotas:** `SparqlJsonResultsCodec` enforces `maxJsonDepth` (`1,024`), `maxTripleTermDepth` (`256`), and `maxSelectCells` (`2,097,152`); `SparqlQueryHttpClient` and `GspHttpClient` enforce `maxResponseBytes` (`16 MiB` default); `SparqlQueryHttpClient` and `SparqlUpdateHttpClient` abort hung requests via `http.AbortableRequest`; and `GspHttpHandler` enforces `maxPayloadBytes` (`16 MiB`) and `maxMultipartParts` (`64`).
* **Credential & Query Redaction:** `SparqlException` (`GraphStoreException` and `SparqlProtocolException`) masks `//***@` and `%2F%2F***%40` credentials, strips query/fragment parameters from `SparqlProtocolException` targets and redirect `Location`s, and escapes Unicode `Bidi_Control` characters.

## Runnable Examples

* [`example/sparql_protocol_example.dart`](./example/sparql_protocol_example.dart) — Offline W3C SPARQL 1.2 Protocol (`SparqlQueryHttpClient`, `SparqlUpdateHttpClient`, `encodeSparqlTerm`) and Query Results JSON (`sparqlJsonResults`).
* [`example/gsp_example.dart`](./example/gsp_example.dart) — Offline W3C SPARQL 1.2 Graph Store Protocol (`GspHttpClient`, `GspHttpHandler`, `InMemoryGraphStore`).
* [`example/wikidata_live_example.dart`](./example/wikidata_live_example.dart) — Live HTTPS query against the public Wikidata Query Service (`https://query.wikidata.org/sparql`, no API key required).
