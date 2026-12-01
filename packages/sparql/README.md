# package:sparql

W3C [SPARQL 1.2 Graph Store Protocol (GSP)](https://www.w3.org/TR/sparql12-graph-store-protocol/) HTTP client, framework-neutral HTTP server handler, and asynchronous `GraphStore` contracts for Dart across the Native Dart VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Entry-Point Barrels

`package:sparql` partitions its exports across four barrels so web and mobile applications only bundle the layers they use:

| Barrel | Contents | Excluded From Bundle |
| :--- | :--- | :--- |
| `package:sparql/sparql.dart` | `GraphStore`, `GspGraphTarget`, `GraphWriteOutcome`, `GraphDeleteOutcome`, `GraphHeadInfo`, `GraphStoreException` subtypes | `InMemoryDataset`, `package:http`, RDF syntax codecs |
| `package:sparql/gsp.dart` | Everything in `sparql.dart` + `InMemoryGraphStore` | `package:http`, `GspHttpClient`, `GspHttpHandler`, RDF syntax codecs |
| `package:sparql/gsp_client.dart` | `GspHttpClient`, `GspAddressingMode`, `RdfGraphMediaCodec`, `sparql.dart` contracts | `GspHttpHandler`, `InMemoryGraphStore`, `InMemoryDataset` (plus unused codecs when `codecs:` is narrowed) |
| `package:sparql/gsp_server.dart` | `GspHttpHandler`, `GspResponse`, `InMemoryGraphStore`, `RdfGraphMediaCodec`, `sparql.dart` contracts | `GspHttpClient` |

## Client Usage (`package:sparql/gsp_client.dart`)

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

### Indirect vs. Direct Addressing

* **Indirect (`GspAddressingMode.indirect`, default):** Sends requests to `<storeIri>?default` or `<storeIri>?graph=<percent-encoded-iri>`. Works with any absolute fragment-free named graph IRI, including third-party domains, IRIs containing `?query` or `+`, double-encoded `%25XX` octets, and internationalized domain names (`https://bücher.example/...`).
* **Direct (`GspAddressingMode.direct`):** Sends named-graph requests directly to `<storeIri>/<relative-path>` (decoding non-ASCII UTF-8 `ucschar` path octets per RFC 3987 §3.2 while routing `defaultGraph` to `<storeIri>?default` and `create` to `POST <storeIri>`).

## Server Usage (`package:sparql/gsp_server.dart`)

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

## Quad-Store Lifecycle & Security Quotas

* **Quad-Store Named-Graph Semantics:** `GspGraphTarget.defaultGraph` always exists (`GET` returns an empty `Graph` when empty; `DELETE` clears and returns `204 No Content`). Named graphs exist if and only if they contain at least one triple (`PUT` with zero triples clears/prunes and returns `204 No Content`; `DELETE` on an absent named graph returns `404 Not Found`; `POST` with an empty or comment-only payload returns `204 No Content` without minting a `Location`).
* **Snapshot Isolation:** `InMemoryGraphStore.get` returns detached `UnmodifiableGraphView` snapshots so concurrent `PUT`/`POST`/`DELETE` mutations never interrupt in-flight chunked `GET` streams with `ConcurrentModificationError`.
* **Quotas & Redacted Diagnostics:** `GspHttpHandler` enforces `maxPayloadBytes` (`16 MiB` default -> `413 Content Too Large`) and `maxMultipartParts` (`64` default -> `413`) prior to RDF parsing; `GspHttpClient` enforces `maxResponseBytes` (`16 MiB` default -> `GraphStoreQuotaException`); and all `GraphStoreException` messages redact `//***@` and `%2F%2F***%40` credentials and escape Unicode `Bidi_Control` characters.
