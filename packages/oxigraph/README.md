# package:oxigraph

Embedded W3C RDF 1.2 and SPARQL 1.2 quad store for Dart powered by [Oxigraph](https://oxigraph.org/) (`v0.5.13`, `features = ["rdf-12"]`) via `dart:ffi` and Dart build hooks (`hook/build.dart`).

Implements `SparqlQueryExecutor` and `SparqlUpdateExecutor` from `package:sparql`, pairing directly with `SparqlHttpHandler` (`package:sparql/protocol_server.dart`) to host W3C SPARQL 1.2 Protocol `/query`, `/update`, and `/sparql` HTTP endpoints.

## Features

* **Store-Level `baseIri` & Protocol Datasets:** Resolves relative query/update IRIs against optional `baseIri`, applies `SparqlQueryDataset` and `SparqlUpdateDataset` overrides, and rejects conflicting `using-*` + inline `USING` / `USING NAMED` / `WITH` updates before mutating state (`SparqlDatasetConflictException`).
* **Bounded Concurrency & Output Memory:** Bounds concurrent worker-isolate reads via `maxConcurrentQueries` (`8` default) with `O(1)` timeout waiter unlinking, serializes updates through a `1`-permit FIFO queue, and caps serialized `.srj` and `N-Triples` output at `maxResultBytes` (`16 MiB` default, throwing `SparqlEngineQuotaException`).
* **Cancellable Transactional Updates:** Signals native `OxiCancelToken` handles on per-call `timeout` (`SparqlEngineTimeoutException`) or `close()` (`StateError`), aborting and rolling back uncommitted multi-statement updates inside an explicit Oxigraph `Transaction`.
* **Token-Free `SparqlEngineException` Mapping:** Emits source-free syntax coordinates (`SparqlSyntaxException`) and evaluation errors (`SparqlEvaluationException`) across the FFI boundary so raw SPARQL text and query literals never leak into diagnostics.

## Usage

```dart
import 'dart:async';

import 'package:iri/iri.dart';
import 'package:oxigraph/oxigraph.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_server.dart';

Future<void> main() async {
  final endpointIri = Iri.parse('https://data.example.org/sparql');
  final store = OxigraphStore.memory(
    baseIri: endpointIri,
    maxResultBytes: 16 * 1024 * 1024,
    maxConcurrentQueries: 8,
  );
  final handler = SparqlHttpHandler(
    endpointIri: endpointIri,
    queryExecutor: store,
    updateExecutor: store,
    requestTimeout: const Duration(seconds: 15),
  );

  try {
    await store.update(
      'INSERT DATA { <#alice> <https://example.org/greeting> "مرحبا"@ar--rtl }',
      timeout: const Duration(seconds: 5),
    );

    final rows = await store.select(
      'SELECT ?who ?msg WHERE { ?who <https://example.org/greeting> ?msg }',
      timeout: const Duration(seconds: 5),
    );
    for (final row in rows.bindings) {
      if (row case {'who': IriTerm(:final iri), 'msg': final Literal msg}) {
        print('${iri.value}: ${msg.lexicalForm}');
      }
    }

    final response = await handler.handle(
      'GET',
      Uri.parse('/sparql?query=ASK%20WHERE%20%7B%20%3C%23alice%3E%20%3Fp%20%3Fo%20%7D'),
      const <String, String>{},
      const Stream<List<int>>.empty(),
    );
    print('HTTP status: ${response.statusCode}');
  } finally {
    await store.close();
  }
}
```

## Running Tests

```sh
mkdir -p .dart_tool/tmp
(cd packages/oxigraph && TMPDIR="$PWD/../../.dart_tool/tmp" dart test)
```

> **Linux `TMPDIR` Note:** On Linux hosts where `/tmp` is mounted `noexec`, `dlopen` blocks loading staged native code assets from `/tmp`. Pointing `TMPDIR` at an executable workspace directory (`../../.dart_tool/tmp`) allows the Dart test runner to load `liboxigraph_dart_ffi.so`.
