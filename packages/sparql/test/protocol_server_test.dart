import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:sparql/gsp_server.dart';
import 'package:sparql/protocol_client.dart';
import 'package:sparql/protocol_server.dart';
import 'package:sparql/service_description.dart';
import 'package:test/test.dart';

final class _FakeServerBackend
    implements SparqlQueryExecutor, SparqlUpdateExecutor {
  final List<(String, SparqlQueryDataset?, Duration?)> queryCalls =
      <(String, SparqlQueryDataset?, Duration?)>[];
  final List<(String, SparqlUpdateDataset?, Duration?)> updateCalls =
      <(String, SparqlUpdateDataset?, Duration?)>[];

  Future<SparqlQueryResult> Function(
    String query,
    SparqlQueryDataset? dataset,
    Duration? timeout,
  )?
  onQuery;

  Future<void> Function(
    String update,
    SparqlUpdateDataset? dataset,
    Duration? timeout,
  )?
  onUpdate;

  bool closed = false;

  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    if (timeout != null && timeout <= Duration.zero) {
      throw RangeError.value(timeout.inMicroseconds, 'timeout');
    }
    if (closed) {
      throw StateError('Executor is closed.');
    }
    queryCalls.add((query, dataset, timeout));
    if (onQuery != null) {
      return onQuery!(query, dataset, timeout);
    }
    if (query.trim().isEmpty) {
      throw SparqlSyntaxException(
        operation: 'query',
        target: 'https://data.example.org/sparql',
        cause: 'SPARQL syntax error at line 1, column 1.',
      );
    }
    return SparqlAskResult(true);
  }

  @override
  Future<void> update(
    String update, {
    SparqlUpdateDataset? dataset,
    Duration? timeout,
  }) async {
    if (timeout != null && timeout <= Duration.zero) {
      throw RangeError.value(timeout.inMicroseconds, 'timeout');
    }
    if (closed) {
      throw StateError('Executor is closed.');
    }
    updateCalls.add((update, dataset, timeout));
    if (onUpdate != null) {
      return onUpdate!(update, dataset, timeout);
    }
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
  Future<void> close() async {
    closed = true;
  }
}

Future<Uint8List> _collectBody(SparqlHttpResponse res) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in res.body) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}

void main() {
  final endpointIri = Iri.parse('https://data.example.org/sparql');
  final sIri = IriTerm.parse('https://example.org/s');
  final pIri = IriTerm.parse('https://example.org/p');

  group('Constructor invariants, path routing, 404 chaining, and 405 precedence', () {
    test('validates endpointIri, executor presence, and positive numeric/duration bounds', () {
      final backend = _FakeServerBackend();

      for (final badIri in <String>[
        'urn:example:sparql',
        'ftp://example.org/sparql',
        'https://example.org/sparql?ns=prod',
        'https://example.org/sparql#frag',
        'https://example.org/sparql/.',
        'https://example.org/sparql/..',
      ]) {
        expect(
          () => SparqlHttpHandler(
            endpointIri: Iri.parse(badIri),
            queryExecutor: backend,
          ),
          throwsArgumentError,
          reason: 'Expected ArgumentError for $badIri',
        );
      }

      expect(
        () => SparqlHttpHandler(endpointIri: endpointIri),
        throwsArgumentError,
      );
      expect(
        () => SparqlHttpHandler(
          endpointIri: endpointIri,
          queryExecutor: backend,
          maxPayloadBytes: 0,
        ),
        throwsRangeError,
      );
      expect(
        () => SparqlHttpHandler(
          endpointIri: endpointIri,
          queryExecutor: backend,
          maxDatasetIris: 0,
        ),
        throwsRangeError,
      );
      expect(
        () => SparqlHttpHandler(
          endpointIri: endpointIri,
          queryExecutor: backend,
          requestTimeout: Duration.zero,
        ),
        throwsRangeError,
      );
      expect(
        () => SparqlHttpHandler(
          endpointIri: endpointIri,
          queryExecutor: backend,
          requestTimeout: const Duration(milliseconds: -5),
        ),
        throwsRangeError,
      );

      final sourceCodecs = <RdfGraphMediaCodec>[RdfGraphMediaCodec.turtle];
      final handler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        graphCodecs: sourceCodecs,
      );
      sourceCodecs.clear();
      expect(handler.graphCodecs, hasLength(1));
      expect(
        () => handler.graphCodecs.add(RdfGraphMediaCodec.ntriples),
        throwsUnsupportedError,
      );
    });

    test('chains 404 path misses into GspHttpHandler without listening to body or firing onDiagnostic, and matches internationalized/root paths', () async {
      final diagnostics = <SparqlServerDiagnostic>[];
      final backend = _FakeServerBackend();
      final sparqlHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
        onDiagnostic: diagnostics.add,
      );
      final gspStore = InMemoryGraphStore(
        baseIri: Iri.parse('https://data.example.org/store'),
      );
      addTearDown(gspStore.close);
      final gspHandler = GspHttpHandler(
        store: gspStore,
        storeIri: Iri.parse('https://data.example.org/store'),
      );

      Future<SparqlHttpResponse> router(
        String method,
        Uri uri,
        Map<String, String> headers,
        Stream<List<int>> body,
      ) async {
        final first = await sparqlHandler.handle(method, uri, headers, body);
        if (first.statusCode != 404) {
          return first;
        }
        return gspHandler.handle(method, uri, headers, body);
      }

      // 1. Trailing-slash mismatch `/sparql/` returns 404 without listening:
      var slashListened = false;
      final slashCtrl = StreamController<List<int>>(
        onListen: () => slashListened = true,
      )..add(utf8.encode('untouched'));
      unawaited(slashCtrl.close());

      final slashMiss = await sparqlHandler.handle(
        'POST',
        Uri.parse('https://data.example.org/sparql/'),
        const <String, String>{'content-type': 'application/sparql-update'},
        slashCtrl.stream,
      );
      expect(slashMiss.statusCode, 404);
      expect(slashListened, isFalse);
      expect(diagnostics, isEmpty);

      // 2. Chained POST /store?graph=... falls through sparqlHandler untouched into gspHandler:
      final newGraphIri = Iri.parse('https://data.example.org/graphs/g1');
      final turtleStream = StreamController<List<int>>()
        ..add(
          utf8.encode('<https://example.org/s> <https://example.org/p> "ok" .'),
        );
      unawaited(turtleStream.close());

      final chained = await router(
        'POST',
        Uri.parse(
          'https://data.example.org/store?graph=${Uri.encodeComponent(newGraphIri.value)}',
        ),
        const <String, String>{'content-type': 'text/turtle'},
        turtleStream.stream,
      );
      expect(chained.statusCode, 201);
      expect(diagnostics, isEmpty);
      expect(
        (await gspStore.get(GspGraphTarget.named(newGraphIri)))!.length,
        1,
      );

      // 3. Internationalized endpointIri (`/café/sparql`) and root endpointIri (`https://example.org`):
      final intlHandler = SparqlHttpHandler(
        endpointIri: Iri.parse('https://example.org/café/sparql'),
        queryExecutor: backend,
      );
      final intlRes = await intlHandler.handle(
        'GET',
        Uri.parse('/caf%C3%A9/sparql?query=ASK%20%7B%7D'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(intlRes.statusCode, 200);

      final rootHandler = SparqlHttpHandler(
        endpointIri: Iri.parse('https://example.org'),
        queryExecutor: backend,
      );
      final rootRes = await rootHandler.handle(
        'GET',
        Uri.parse('http://127.0.0.1:8080?query=ASK%20%7B%7D'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(rootRes.statusCode, 200);
    });

    test('enforces 405 Method Not Allowed + Allow before inspecting #fragment, query params, or headers', () async {
      final diagnostics = <SparqlServerDiagnostic>[];
      final backend = _FakeServerBackend();
      final unifiedHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
        onDiagnostic: diagnostics.add,
      );
      final updateOnlyHandler = SparqlHttpHandler(
        endpointIri: Iri.parse('https://data.example.org/update'),
        updateExecutor: backend,
      );

      for (final disallowed in <String>['PUT', 'DELETE', 'PATCH']) {
        final res = await unifiedHandler.handle(
          disallowed,
          Uri.parse('https://data.example.org/sparql?unknown=1#frag'),
          const <String, String>{'content-length': 'not-a-number'},
          const Stream<List<int>>.empty(),
        );
        expect(res.statusCode, 405, reason: 'Method $disallowed');
        expect(res.headers['allow'], 'GET, HEAD, POST, QUERY');
        expect(await _collectBody(res), isEmpty);
      }
      expect(diagnostics.length, 3);
      expect(diagnostics.first.statusCode, 405);
      expect(diagnostics.first.method, 'PUT');

      for (final disallowed in <String>['GET', 'HEAD', 'PUT', 'QUERY']) {
        final res = await updateOnlyHandler.handle(
          disallowed,
          Uri.parse('https://data.example.org/update?query=ASK%20%7B%7D'),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(res.statusCode, 405);
        expect(res.headers['allow'], 'POST');
      }
    });
  });

  group(
    'URI framing, header folding, GET/HEAD stream probes, and POST framing',
    () {
      test('supports origin-form URIs and rejects #fragments, trailing ?/#, malformed params, duplicate CT/CL, and non-empty GET/HEAD bodies', () async {
        final backend = _FakeServerBackend();
        final handler = SparqlHttpHandler(
          endpointIri: endpointIri,
          queryExecutor: backend,
          updateExecutor: backend,
        );

        // Origin-form URI with default-graph-uri:
        final originOk = await handler.handle(
          'GET',
          Uri.parse(
            '/sparql?query=ASK%20%7B%7D&default-graph-uri=http%3A%2F%2Fexample.org%2Fg%23v1',
          ),
          const <String, String>{
            'Accept': 'text/html;q=0.5',
            'accept': 'application/sparql-results+json;q=0.9',
          },
          const Stream<List<int>>.empty(),
        );
        expect(originOk.statusCode, 200);
        expect(backend.queryCalls.single.$2!.defaultGraphIris, <Iri>[
          Iri.parse('http://example.org/g#v1'),
        ]);

        for (final badUri in <String>[
          '/sparql?query=ASK%20%7B%7D#frag',
          '/sparql#',
          '/sparql?',
          '/sparql?query=ASK%20%7B%7D&',
          '/sparql?&query=ASK%20%7B%7D',
          '/sparql?=ASK%20%7B%7D',
          '/sparql?query',
          '/sparql?foo=1',
          '/sparql?query=%FF',
          '/sparql?query=%C0%AF',
          '/sparql?query=%ED%A0%80',
          '/sparql?update=CLEAR%20ALL',
          '/sparql?query=ASK%20%7B%7D&using-graph-uri=http%3A%2F%2Fexample.org%2Fg',
          '/sparql?query=ASK%20%7B%7D&query=SELECT%20*%20%7B%7D',
          '/sparql?query=ASK%20%7B%7D&version=9.9',
          '/sparql?query=ASK%20%7B%7D&version=1.1&version=1.2',
          '/sparql?query=ASK%20%7B%7D&default-graph-uri=relative/graph',
        ]) {
          final res = await handler.handle(
            'GET',
            Uri.parse(badUri),
            const <String, String>{},
            const Stream<List<int>>.empty(),
          );
          expect(res.statusCode, 400, reason: 'Expected 400 for $badUri');
        }

        // Duplicate Content-Length / Content-Type headers rejected (case-insensitive):
        final dupCl = await handler.handle(
          'GET',
          Uri.parse('/sparql?query=ASK%20%7B%7D'),
          const <String, String>{'Content-Length': '0', 'content-length': '0'},
          const Stream<List<int>>.empty(),
        );
        expect(dupCl.statusCode, 400);

        final dupCt = await handler.handle(
          'POST',
          Uri.parse('/sparql'),
          const <String, String>{
            'Content-Type': 'application/sparql-query',
            'CONTENT-TYPE': 'application/sparql-query',
          },
          Stream<List<int>>.value(utf8.encode('ASK {}')),
        );
        expect(dupCt.statusCode, 400);

        // GET/HEAD synchronous param & Accept checks reject BEFORE awaiting stalled body stream:
        var stalledCancelled = false;
        final stalledParamCtrl = StreamController<List<int>>(
          onCancel: () => stalledCancelled = true,
        );
        final fastParamFail = await handler.handle(
          'GET',
          Uri.parse('/sparql'),
          const <String, String>{},
          stalledParamCtrl.stream,
        );
        expect(fastParamFail.statusCode, 400);
        expect(stalledCancelled, isTrue);

        var stalledAcceptCancelled = false;
        final stalledAcceptCtrl = StreamController<List<int>>(
          onCancel: () => stalledAcceptCancelled = true,
        );
        final fastAcceptFail = await handler.handle(
          'HEAD',
          Uri.parse('/sparql?query=ASK%20%7B%7D'),
          const <String, String>{'Accept': 'image/png'},
          stalledAcceptCtrl.stream,
        );
        expect(fastAcceptFail.statusCode, 406);
        expect(fastAcceptFail.headers['vary'], 'Accept');
        expect(stalledAcceptCancelled, isTrue);

        // GET with Content-Length > 0 or 1-byte body -> 400:
        final getNonZeroCl = await handler.handle(
          'GET',
          Uri.parse('/sparql?query=ASK%20%7B%7D'),
          const <String, String>{'Content-Length': '5'},
          const Stream<List<int>>.empty(),
        );
        expect(getNonZeroCl.statusCode, 400);

        final getOneByte = await handler.handle(
          'GET',
          Uri.parse('/sparql?query=ASK%20%7B%7D'),
          const <String, String>{},
          Stream<List<int>>.value(const <int>[0x20]),
        );
        expect(getOneByte.statusCode, 400);
      });

      test('rejects truncated POST bodies (bytes.length < Content-Length) before executing updates, and enforces Phase-1 stream timeouts', () async {
        final backend = _FakeServerBackend();
        final handler = SparqlHttpHandler(
          endpointIri: endpointIri,
          queryExecutor: backend,
          updateExecutor: backend,
          requestTimeout: const Duration(milliseconds: 40),
        );

        // Premature EOF with Content-Length: 80 on "DROP ALL" -> 400 with zero updates executed:
        final truncated = await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type': 'application/sparql-update',
            'Content-Length': '80',
          },
          Stream<List<int>>.value(utf8.encode('DROP ALL')),
        );
        expect(truncated.statusCode, 400);
        expect(backend.updateCalls, isEmpty);

        // Body exceeding declared Content-Length -> 400:
        final overDeclared = await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type': 'application/sparql-update',
            'Content-Length': '2',
          },
          Stream<List<int>>.value(utf8.encode('CLEAR ALL')),
        );
        expect(overDeclared.statusCode, 400);
        expect(backend.updateCalls, isEmpty);

        // Invalid UTF-8 in POST body -> 400:
        final badUtf8 = await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-query'},
          Stream<List<int>>.value(const <int>[0xFF, 0xFE]),
        );
        expect(badUtf8.statusCode, 400);

        // Stalled GET 0-byte probe and stalled POST stream -> 503 Service Unavailable:
        var getProbeCancelled = false;
        final hungGetBody = StreamController<List<int>>(
          onCancel: () => getProbeCancelled = true,
        );
        final hungGetRes = await handler.handle(
          'GET',
          Uri.parse('https://data.example.org/sparql?query=ASK%20%7B%7D'),
          const <String, String>{},
          hungGetBody.stream,
        );
        expect(hungGetRes.statusCode, 503);
        expect(getProbeCancelled, isTrue);

        var postCancelled = false;
        final hungPostBody = StreamController<List<int>>(
          onCancel: () => postCancelled = true,
        );
        final hungPostRes = await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-update'},
          hungPostBody.stream,
        );
        expect(hungPostRes.statusCode, 503);
        expect(postCancelled, isTrue);
      });
    },
  );

  group('POST Content-Type, three-binding parameter rules, + vs %20, and quotas', () {
    test('classifies 415 vs 400 vs 413 across missing/wrong Content-Type, bindings, + decoding, dataset merging, and quotas', () async {
      final backend = _FakeServerBackend();
      final handler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
        maxPayloadBytes: 64,
        maxDatasetIris: 3,
      );
      final queryOnlyHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
      );
      final updateOnlyHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        updateExecutor: backend,
      );

      // Missing Content-Type on 0-byte and non-empty POST -> 415:
      expect(
        (await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        )).statusCode,
        415,
      );
      expect(
        (await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{},
          Stream<List<int>>.value(utf8.encode('query=ASK%20%7B%7D')),
        )).statusCode,
        415,
      );

      // Non-UTF-8 charset, unknown version=, version= on form, wrong media type -> 415:
      for (final ct415 in <String>[
        'application/sparql-query; charset=UTF-16',
        'application/sparql-update; charset=iso-8859-1',
        'application/sparql-query; version=9.9',
        'application/x-www-form-urlencoded; version=1.2',
        'text/turtle',
        'application/json',
      ]) {
        final res = await handler.handle(
          'POST',
          endpointIri.toUri(),
          <String, String>{'Content-Type': ct415},
          Stream<List<int>>.value(utf8.encode('ASK {}')),
        );
        expect(res.statusCode, 415, reason: 'Expected 415 for $ct415');
      }

      // Direct query on update-only -> 415; direct update on query-only -> 415;
      // Form query on update-only -> 400; form update on query-only -> 400:
      expect(
        (await updateOnlyHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-query'},
          Stream<List<int>>.value(utf8.encode('ASK {}')),
        )).statusCode,
        415,
      );
      expect(
        (await queryOnlyHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-update'},
          Stream<List<int>>.value(utf8.encode('CLEAR ALL')),
        )).statusCode,
        415,
      );
      expect(
        (await updateOnlyHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          Stream<List<int>>.value(utf8.encode('query=ASK%20%7B%7D')),
        )).statusCode,
        400,
      );
      expect(
        (await queryOnlyHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          Stream<List<int>>.value(utf8.encode('update=CLEAR%20ALL')),
        )).statusCode,
        400,
      );

      // Malformed / duplicate Content-Type parameter -> 400:
      expect(
        (await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type':
                'application/sparql-query; version=1.1; VERSION=1.2',
          },
          Stream<List<int>>.value(utf8.encode('ASK {}')),
        )).statusCode,
        400,
      );

      // Invalid POST parameter combinations -> 400:
      for (final (uriStr, ct, body) in <(String, String, String)>[
        ('/sparql?query=ASK%20%7B%7D', 'application/sparql-query', 'ASK {}'),
        ('/sparql?version=1.2', 'application/sparql-query', 'ASK {}'),
        (
          '/sparql?using-graph-uri=http%3A%2F%2Fx%2Fg',
          'application/sparql-query',
          'ASK {}',
        ),
        (
          '/sparql?default-graph-uri=http%3A%2F%2Fx%2Fg',
          'application/sparql-update',
          'CLEAR ALL',
        ),
        (
          '/sparql?query=ASK%20%7B%7D',
          'application/x-www-form-urlencoded',
          'query=ASK%20%7B%7D',
        ),
        ('/sparql', 'application/x-www-form-urlencoded', ''),
        (
          '/sparql',
          'application/x-www-form-urlencoded',
          'query=ASK%20%7B%7D&update=CLEAR%20ALL',
        ),
        (
          '/sparql',
          'application/x-www-form-urlencoded',
          'update=CLEAR%20ALL&update=DROP%20ALL',
        ),
        (
          '/sparql',
          'application/x-www-form-urlencoded',
          'query=ASK%20%7B%7D&using-graph-uri=http%3A%2F%2Fx%2Fg',
        ),
        (
          '/sparql',
          'application/x-www-form-urlencoded',
          'update=CLEAR%20ALL&default-graph-uri=http%3A%2F%2Fx%2Fg',
        ),
        (
          '/sparql',
          'application/x-www-form-urlencoded',
          'query=ASK%20%7B%7D&version=9.9',
        ),
        (
          '/sparql',
          'application/x-www-form-urlencoded',
          'update=CLEAR%20ALL&using-graph-uri=relative',
        ),
      ]) {
        final res = await handler.handle(
          'POST',
          Uri.parse(uriStr),
          <String, String>{'Content-Type': ct},
          Stream<List<int>>.value(utf8.encode(body)),
        );
        expect(
          res.statusCode,
          400,
          reason: 'Expected 400 for $uriStr ($ct) "$body"',
        );
      }

      // URL '+' stays '+' while form '+' decodes to ' ', and URL + form datasets merge in order:
      backend.queryCalls.clear();
      final getPlus = await handler.handle(
        'GET',
        Uri.parse('/sparql?query=SELECT%20(1+2%20AS%20%3Fx)%20%7B%7D'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(getPlus.statusCode, 200);
      expect(backend.queryCalls.single.$1, 'SELECT (1+2 AS ?x) {}');

      final wideHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
      );
      backend.queryCalls.clear();
      final mergedForm = await wideHandler.handle(
        'POST',
        Uri.parse('/sparql?default-graph-uri=http%3A%2F%2Fx%2Fg1'),
        const <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        Stream<List<int>>.value(
          utf8.encode(
            'query=ASK+WHERE+%7B%2B%7D&default-graph-uri=http%3A%2F%2Fx%2Fg2&named-graph-uri=http%3A%2F%2Fx%2Fn1%23f',
          ),
        ),
      );
      expect(mergedForm.statusCode, 200);
      expect(backend.queryCalls.single.$1, 'ASK WHERE {+}');
      expect(backend.queryCalls.single.$2!.defaultGraphIris, <Iri>[
        Iri.parse('http://x/g1'),
        Iri.parse('http://x/g2'),
      ]);
      expect(backend.queryCalls.single.$2!.namedGraphIris, <Iri>[
        Iri.parse('http://x/n1#f'),
      ]);

      // Empty "" update succeeds (204), while empty "" query delegates to queryExecutor (400):
      expect(
        (await wideHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-update'},
          const Stream<List<int>>.empty(),
        )).statusCode,
        204,
      );
      expect(
        (await wideHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          Stream<List<int>>.value(utf8.encode('update=')),
        )).statusCode,
        204,
      );
      expect(
        (await wideHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-query'},
          const Stream<List<int>>.empty(),
        )).statusCode,
        400,
      );

      // maxPayloadBytes -> 413 (Content-Length & chunked) and maxDatasetIris -> 413:
      expect(
        (await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type': 'application/sparql-update',
            'Content-Length': '65',
          },
          const Stream<List<int>>.empty(),
        )).statusCode,
        413,
      );
      expect(
        (await handler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-update'},
          Stream<List<int>>.value(List<int>.filled(65, 0x20)),
        )).statusCode,
        413,
      );
      expect(
        (await handler.handle(
          'GET',
          Uri.parse(
            '/sparql?query=ASK%20%7B%7D'
            '&default-graph-uri=http%3A%2F%2Fx%2F1'
            '&default-graph-uri=http%3A%2F%2Fx%2F2'
            '&default-graph-uri=http%3A%2F%2Fx%2F3'
            '&named-graph-uri=http%3A%2F%2Fx%2F4',
          ),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        )).statusCode,
        413,
      );
    });
  });

  group('Negotiation, two-phase deadlines, exception mapping, diagnostics, and loopback', () {
    test('handles RDF 1.2 profile negotiation, HEAD, graphCodecs: const [], and eager .srj encode overflow', () async {
      final backend = _FakeServerBackend();
      final handler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        resultsCodec: const SparqlJsonResultsCodec(maxTripleTermDepth: 1),
      );

      // Pre-execution 406 short-circuits before calling queryExecutor:
      backend.queryCalls.clear();
      final pre406 = await handler.handle(
        'POST',
        endpointIri.toUri(),
        const <String, String>{
          'Content-Type': 'application/sparql-query',
          'Accept': 'application/rdf+xml',
        },
        Stream<List<int>>.value(utf8.encode('ASK {}')),
      );
      expect(pre406.statusCode, 406);
      expect(pre406.headers['vary'], 'Accept');
      expect(backend.queryCalls, isEmpty);

      // RDF 1.1 ASK with `version=1.2;q=0` succeeds (`application/sparql-results+json`, no charset):
      final ask11 = await handler.handle(
        'GET',
        Uri.parse('/sparql?query=ASK%20%7B%7D'),
        const <String, String>{
          'Accept': 'application/sparql-results+json;version=1.2;q=0, application/sparql-results+json',
        },
        const Stream<List<int>>.empty(),
      );
      expect(ask11.statusCode, 200);
      expect(ask11.headers['content-type'], 'application/sparql-results+json');

      // RDF 1.2 TripleTerm result:
      final singleTriple = TripleTerm.from(sIri, pIri, Literal.integer(1));
      backend.onQuery = (_, _, _) async => SparqlSelectResults(
        variables: const <String>['t'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'t': singleTriple},
        ],
      );

      expect(
        (await handler.handle(
          'GET',
          Uri.parse('/sparql?query=SELECT%20%3Ft%20%7B%7D'),
          const <String, String>{
            'Accept': 'application/sparql-results+json;version=1.1, application/json;q=0.8',
          },
          const Stream<List<int>>.empty(),
        )).statusCode,
        406,
      );
      expect(
        (await handler.handle(
          'GET',
          Uri.parse('/sparql?query=SELECT%20%3Ft%20%7B%7D'),
          const <String, String>{
            'Accept': 'application/json, application/sparql-results+json;q=0',
          },
          const Stream<List<int>>.empty(),
        )).statusCode,
        406,
      );

      // Accept: application/json on HEAD and GET emits canonical Content-Type without `; charset=utf-8`:
      final head12 = await handler.handle(
        'HEAD',
        Uri.parse('/sparql?query=SELECT%20%3Ft%20%7B%7D'),
        const <String, String>{'Accept': 'application/json'},
        const Stream<List<int>>.empty(),
      );
      expect(head12.statusCode, 200);
      expect(
        head12.headers['content-type'],
        'application/sparql-results+json; version=1.2',
      );
      expect(head12.headers['vary'], 'Accept');
      expect(await _collectBody(head12), isEmpty);

      final get12 = await handler.handle(
        'GET',
        Uri.parse('/sparql?query=SELECT%20%3Ft%20%7B%7D'),
        const <String, String>{'Accept': 'application/json'},
        const Stream<List<int>>.empty(),
      );
      expect(get12.statusCode, 200);
      expect(
        get12.headers['content-type'],
        'application/sparql-results+json; version=1.2',
      );
      expect(await _collectBody(get12), isNotEmpty);

      // Eager .srj encode overflow (`maxTripleTermDepth: 1` on 2-deep TripleTerm) -> 500:
      backend.onQuery = (_, _, _) async => SparqlSelectResults(
        variables: const <String>['t'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'t': TripleTerm.from(sIri, pIri, singleTriple)},
        ],
      );
      final overflow500 = await handler.handle(
        'GET',
        Uri.parse('/sparql?query=SELECT%20%3Ft%20%7B%7D'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(overflow500.statusCode, 500);
      expect(await _collectBody(overflow500), isEmpty);

      // `graphCodecs: const []` returns 200 on ASK and 406 on CONSTRUCT:
      final noGraphHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        graphCodecs: const <RdfGraphMediaCodec>[],
      );
      backend.onQuery = (_, _, _) async => SparqlGraphResult(
        Graph(<Triple>[Triple(sIri, pIri, Literal.string('v'))]),
      );
      final construct406 = await noGraphHandler.handle(
        'GET',
        Uri.parse('/sparql?query=CONSTRUCT%20WHERE%20%7B%7D'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(construct406.statusCode, 406);
      expect(construct406.headers['vary'], 'Accept');
    });

    test('delegates Phase-2 deadlines to executors (504 proxy vs 503 engine/exhausted) and maps all exceptions with scrubbed diagnostics', () async {
      final diagnostics = <SparqlServerDiagnostic>[];
      final backend = _FakeServerBackend();
      final handler = SparqlHttpHandler(
        endpointIri: Iri.parse(
          'https://svc:top_secret@data.example.org/sparql',
        ),
        queryExecutor: backend,
        updateExecutor: backend,
        requestTimeout: const Duration(milliseconds: 250),
        onDiagnostic: (d) {
          diagnostics.add(d);
          if (d.statusCode == 502) {
            throw StateError('Simulated buggy telemetry observer');
          }
        },
      );

      // 1. Phase-2 delegates remainingTimeout directly to executor without outer 503 timer race,
      // so downstream proxy SparqlTimeoutException deterministically maps to 504:
      Duration? observedTimeout;
      backend.onQuery = (_, _, timeout) async {
        observedTimeout = timeout;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        throw SparqlTimeoutException(
          method: 'GET',
          timeout: timeout!,
          target: 'https://upstream.example/sparql',
          cause: 'Upstream gateway timed out.',
        );
      };
      final proxy504 = await handler.handle(
        'GET',
        Uri.parse('/sparql?query=ASK%20%7B%7D'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(proxy504.statusCode, 504);
      expect(observedTimeout, isNotNull);
      expect(observedTimeout! > Duration.zero, isTrue);

      // 2. Phase-1 consumes entire budget before Phase 2 -> returns 503 without calling executor:
      final tightHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        updateExecutor: backend,
        requestTimeout: const Duration(milliseconds: 30),
      );
      backend.updateCalls.clear();
      final slowBodyCtrl = StreamController<List<int>>();
      Timer(const Duration(milliseconds: 15), () {
        slowBodyCtrl.add(utf8.encode('CLEAR '));
      });
      Timer(const Duration(milliseconds: 35), () {
        if (!slowBodyCtrl.isClosed) {
          slowBodyCtrl.add(utf8.encode('ALL'));
          unawaited(slowBodyCtrl.close());
        }
      });
      final exhausted503 = await tightHandler.handle(
        'POST',
        endpointIri.toUri(),
        const <String, String>{'Content-Type': 'application/sparql-update'},
        slowBodyCtrl.stream,
      );
      expect(exhausted503.statusCode, 503);
      expect(backend.updateCalls, isEmpty);

      // 3. Closed executor StateError -> 503:
      backend.closed = true;
      final closed503 = await handler.handle(
        'GET',
        Uri.parse('/sparql?query=ASK%20%7B%7D'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(closed503.statusCode, 503);
      backend.closed = false;

      // 4. All 6 SparqlEngineException subtypes + SparqlProtocolException proxy statuses + uncaught FormatException:
      final cases = <(Object, int, String?)>[
        (
          SparqlSyntaxException(
            operation: 'query',
            target: 'oxigraph://memory',
            cause: 'Line 1 col 5',
          ),
          400,
          null,
        ),
        (
          SparqlDatasetConflictException(
            operation: 'update',
            target: 'oxigraph://memory',
            cause: 'USING conflict',
          ),
          400,
          null,
        ),
        (
          SparqlEngineTimeoutException(
            operation: 'query',
            timeout: const Duration(milliseconds: 100),
            target: 'oxigraph://memory',
            cause: 'Cancelled',
          ),
          503,
          null,
        ),
        (
          SparqlEngineQuotaException(
            limitName: 'maxResultBytes',
            maxAllowed: 1024,
            target: 'oxigraph://memory',
          ),
          500,
          null,
        ),
        (
          SparqlEngineUnexpectedResultException(
            operation: 'SELECT',
            expectedForm: 'SELECT',
            actualKind: 'ASK',
            target: 'oxigraph://memory',
            cause: 'Mismatch',
          ),
          500,
          null,
        ),
        (
          SparqlEvaluationException(
            operation: 'query',
            target: 'oxigraph://memory',
            cause: 'Storage failure',
          ),
          500,
          null,
        ),
        (
          SparqlStatusException(
            statusCode: 400,
            method: 'POST',
            target: 'https://up.example/sparql',
          ),
          400,
          null,
        ),
        (
          SparqlStatusException(
            statusCode: 429,
            method: 'POST',
            target: 'https://up.example/sparql',
            retryAfter: '45',
          ),
          503,
          '45',
        ),
        (
          SparqlStatusException(
            statusCode: 503,
            method: 'POST',
            target: 'https://up.example/sparql',
            retryAfter: 'invalid-retry',
          ),
          503,
          null,
        ),
        (
          SparqlStatusException(
            statusCode: 504,
            method: 'POST',
            target: 'https://up.example/sparql',
          ),
          504,
          null,
        ),
        (
          SparqlStatusException(
            statusCode: 500,
            method: 'POST',
            target: 'https://up.example/sparql',
          ),
          502,
          null,
        ),
        (
          SparqlTransportException(
            method: 'GET',
            target: 'https://up.example/sparql',
            cause: 'Reset',
          ),
          502,
          null,
        ),
        (
          SparqlFormatException(
            method: 'GET',
            target: 'https://up.example/sparql',
            cause: 'Bad JSON',
          ),
          502,
          null,
        ),
        (
          SparqlQuotaException(
            limitName: 'maxResponseBytes',
            maxAllowed: 64,
            observed: 128,
            target: 'https://up.example/sparql',
          ),
          502,
          null,
        ),
        (
          SparqlUnexpectedResultException(
            method: 'GET',
            expectedForm: 'SELECT',
            actualKind: 'text/turtle',
            target: 'https://up.example/sparql',
            cause: 'Wrong family',
          ),
          502,
          null,
        ),
        (
          const FormatException(
            'Internal failure at https://u:pw@x.example/p?apikey=SECRET_KEY',
            'SELECT * WHERE { ?s ?p "SSN_999" }',
          ),
          500,
          null,
        ),
      ];

      diagnostics.clear();
      for (final (err, expectedStatus, expectedRetry) in cases) {
        backend.onQuery = (_, _, _) async => throw err;
        final res = await handler.handle(
          'GET',
          Uri.parse('/sparql?query=ASK%20%7B%7D'),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(
          res.statusCode,
          expectedStatus,
          reason: 'For ${err.runtimeType}',
        );
        expect(res.headers['retry-after'], expectedRetry);
        expect(await _collectBody(res), isEmpty);
      }

      expect(diagnostics.length, cases.length);
      expect(
        diagnostics.last.redactedTarget,
        'https://***@data.example.org/sparql',
      );
      expect(diagnostics.last.stage, SparqlDiagnosticStage.query);
      expect(diagnostics.last.elapsed >= Duration.zero, isTrue);
      expect(
        diagnostics.last.toString(),
        contains('[query, ${diagnostics.last.elapsed.inMicroseconds}us]:'),
      );
      expect(diagnostics.last.message, isNot(contains('top_secret')));
      expect(diagnostics.last.message, isNot(contains('pw')));
      expect(diagnostics.last.message, isNot(contains('SECRET_KEY')));
      expect(diagnostics.last.message, isNot(contains('SSN_999')));

      // Verify stage, elapsed (even when requestTimeout == null), cause == null
      // on pre-dispatch 4xx stream errors, and synchronous caller-Zone delivery:
      final stageEvents = <(SparqlServerDiagnostic, Object?)>[];
      final noTimeoutHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
        onDiagnostic: (d) {
          stageEvents.add((d, Zone.current[#requestId]));
        },
      );
      backend.onQuery = null;
      backend.onUpdate = (_, _, _) async {
        throw SparqlSyntaxException(
          operation: 'update',
          target: 'https://data.example.org/sparql',
          cause: 'Bad update syntax.',
        );
      };

      await runZoned(() async {
        await noTimeoutHandler.handle(
          'PUT',
          endpointIri.toUri(),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        await noTimeoutHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-query'},
          Stream<List<int>>.error(StateError('Client socket reset')),
        );
        await noTimeoutHandler.handle(
          'GET',
          Uri.parse('/sparql?query=ASK%20%7B%7D'),
          const <String, String>{},
          Stream<List<int>>.error(StateError('GET stream error')),
        );
        await noTimeoutHandler.handle(
          'POST',
          endpointIri.toUri(),
          const <String, String>{'Content-Type': 'application/sparql-update'},
          Stream<List<int>>.value(utf8.encode('BAD UPDATE')),
        );
      }, zoneValues: const <Object?, Object?>{#requestId: 'trace-phase1'});

      expect(stageEvents, hasLength(4));
      for (final (diag, traceId) in stageEvents) {
        expect(traceId, 'trace-phase1');
        expect(diag.elapsed >= Duration.zero, isTrue);
      }
      expect(stageEvents[0].$1.stage, SparqlDiagnosticStage.wireValidation);
      expect(stageEvents[0].$1.cause, isNull);
      expect(stageEvents[1].$1.stage, SparqlDiagnosticStage.inboundStream);
      expect(stageEvents[1].$1.statusCode, 400);
      expect(stageEvents[1].$1.cause, isNull);
      expect(stageEvents[2].$1.stage, SparqlDiagnosticStage.inboundStream);
      expect(stageEvents[2].$1.statusCode, 400);
      expect(stageEvents[2].$1.cause, isNull);
      expect(stageEvents[3].$1.stage, SparqlDiagnosticStage.update);
      expect(stageEvents[3].$1.statusCode, 400);
      expect(stageEvents[3].$1.cause, isA<SparqlSyntaxException>());
    });

    test('round-trips SparqlQueryHttpClient and SparqlUpdateHttpClient against SparqlHttpHandler across all transport modes', () async {
      final storedTriples = <Triple>{};
      final backend = _FakeServerBackend()
        ..onUpdate = (sparql, dataset, _) async {
          storedTriples.add(
            Triple(
              sIri,
              pIri,
              Literal.string(
                '$sparql|${dataset?.usingGraphIris.map((e) => e.value).join(",") ?? ""}',
              ),
            ),
          );
        }
        ..onQuery = (sparql, dataset, _) async {
          if (sparql.startsWith('ASK')) {
            return SparqlAskResult(storedTriples.isNotEmpty);
          }
          if (sparql.startsWith('CONSTRUCT') || sparql.startsWith('DESCRIBE')) {
            return SparqlGraphResult(Graph(storedTriples));
          }
          return SparqlSelectResults(
            variables: const <String>['s', 'o', 'ds'],
            bindings: <Map<String, RdfTerm>>[
              for (final t in storedTriples)
                <String, RdfTerm>{
                  's': t.subject,
                  'o': t.object,
                  'ds': Literal.string(
                    dataset?.defaultGraphIris.map((e) => e.value).join(',') ??
                        '',
                  ),
                },
            ],
          );
        };

      final handler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
      );
      final mockClient = MockClient.streaming((req, bodyStream) async {
        final res = await handler.handle(
          req.method,
          req.url,
          req.headers,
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
        httpClient: mockClient,
      );
      final updateClient = SparqlUpdateHttpClient(
        endpointIri: endpointIri,
        httpClient: mockClient,
      );
      addTearDown(() async {
        await queryClient.close();
        await updateClient.close();
      });

      for (final uMode in SparqlUpdateTransportMode.values) {
        await updateClient.update(
          'INSERT DATA { <x:1> <x:2> "${uMode.name}" }',
          dataset: SparqlUpdateDataset(
            usingGraphIris: <Iri>[Iri.parse('https://example.org/u#1')],
          ),
          transportMode: uMode,
        );
      }
      expect(storedTriples, hasLength(3));

      for (final qMode in SparqlQueryTransportMode.values) {
        final askVal = await queryClient.ask(
          'ASK WHERE { ?s ?p ?o }',
          transportMode: qMode,
        );
        expect(askVal, isTrue);

        final sel = await queryClient.select(
          'SELECT ?s ?o ?ds WHERE { ?s ?p ?o }',
          dataset: SparqlQueryDataset(
            defaultGraphIris: <Iri>[Iri.parse('https://example.org/d#1')],
          ),
          transportMode: qMode,
        );
        expect(sel.length, 3);
        expect(
          sel.bindings.first['ds'],
          Literal.string('https://example.org/d#1'),
        );

        final constructed = await queryClient.construct(
          'CONSTRUCT WHERE { ?s ?p ?o }',
          transportMode: qMode,
        );
        expect(areGraphsIsomorphic(constructed, Graph(storedTriples)), isTrue);
      }
    });
  });

  group('IETF RFC 10008 HTTP QUERY, Content-Encoding rejection, pre-body screening, and bare Service Description routing', () {
    test('supports direct and form HTTP QUERY (SELECT, ASK, CONSTRUCT), enforces read-only invariants, rejects Content-Encoding, and short-circuits pre-body URL/Accept errors', () async {
      final diagnostics = <SparqlServerDiagnostic>[];
      final backend = _FakeServerBackend()
        ..onQuery = (sparql, dataset, _) async {
          if (sparql.startsWith('ASK')) {
            return SparqlAskResult(true);
          }
          if (sparql.startsWith('CONSTRUCT')) {
            return SparqlGraphResult(
              Graph(<Triple>[Triple(sIri, pIri, Literal.string('q'))]),
            );
          }
          return SparqlSelectResults(
            variables: const <String>['ds'],
            bindings: <Map<String, RdfTerm>>[
              <String, RdfTerm>{
                'ds': Literal.string(
                  '${dataset?.defaultGraphIris.map((e) => e.value).join(",") ?? ""}'
                  '|${dataset?.namedGraphIris.map((e) => e.value).join(",") ?? ""}',
                ),
              },
            ],
          );
        };

      final unifiedHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
        maxDatasetIris: 2,
        onDiagnostic: diagnostics.add,
      );
      final updateOnlyHandler = SparqlHttpHandler(
        endpointIri: Iri.parse('https://data.example.org/update'),
        updateExecutor: backend,
        onDiagnostic: diagnostics.add,
      );

      // 1. Direct application/sparql-query QUERY across ASK, SELECT, and CONSTRUCT:
      final askRes = await unifiedHandler.handle(
        'QUERY',
        endpointIri.toUri(),
        const <String, String>{'Content-Type': 'application/sparql-query'},
        Stream<List<int>>.value(utf8.encode('ASK WHERE { ?s ?p ?o }')),
      );
      expect(askRes.statusCode, 200);
      expect(
        utf8.decode(await _collectBody(askRes)),
        contains('"boolean":true'),
      );

      final constructRes = await unifiedHandler.handle(
        'QUERY',
        endpointIri.toUri(),
        const <String, String>{
          'Content-Type': 'application/sparql-query; version=1.2',
          'Accept': 'application/n-triples',
        },
        Stream<List<int>>.value(utf8.encode('CONSTRUCT WHERE { ?s ?p ?o }')),
      );
      expect(constructRes.statusCode, 200);
      expect(
        constructRes.headers['content-type'],
        'application/n-triples; charset=utf-8',
      );
      expect(
        utf8.decode(await _collectBody(constructRes)),
        contains('<https://example.org/s>'),
      );

      // 2. Form application/x-www-form-urlencoded QUERY merges URL + form datasets and decodes '+' as space:
      final formSelectRes = await unifiedHandler.handle(
        'QUERY',
        Uri.parse('/sparql?default-graph-uri=https%3A%2F%2Fexample.org%2Fg1'),
        const <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        Stream<List<int>>.value(
          utf8.encode(
            'query=SELECT+*+WHERE+%7B%7D'
            '&named-graph-uri=https%3A%2F%2Fexample.org%2Fn1',
          ),
        ),
      );
      expect(formSelectRes.statusCode, 200);
      expect(backend.queryCalls.last.$1, 'SELECT * WHERE {}');
      expect(
        utf8.decode(await _collectBody(formSelectRes)),
        contains('https://example.org/g1|https://example.org/n1'),
      );

      // 3. Content-Encoding: gzip -> 415 at wireValidation across both POST and QUERY (identity is allowed):
      final identityOk = await unifiedHandler.handle(
        'QUERY',
        endpointIri.toUri(),
        const <String, String>{
          'Content-Type': 'application/sparql-query',
          'Content-Encoding': 'IDENTITY',
        },
        Stream<List<int>>.value(utf8.encode('ASK {}')),
      );
      expect(identityOk.statusCode, 200);

      for (final method in const <String>['POST', 'QUERY']) {
        diagnostics.clear();
        final ce415 = await unifiedHandler.handle(
          method,
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type': 'application/sparql-query',
            'Content-Encoding': 'gzip',
          },
          Stream<List<int>>.value(utf8.encode('ASK {}')),
        );
        expect(ce415.statusCode, 415);
        expect(diagnostics.single.stage, SparqlDiagnosticStage.wireValidation);
        expect(diagnostics.single.cause, isNull);
        expect(diagnostics.single.message, contains(method));
      }

      // 4. Read-only enforcement on HTTP QUERY even when updateExecutor != null:
      diagnostics.clear();
      final queryDirectUpdate415 = await unifiedHandler.handle(
        'QUERY',
        endpointIri.toUri(),
        const <String, String>{'Content-Type': 'application/sparql-update'},
        Stream<List<int>>.value(utf8.encode('CLEAR ALL')),
      );
      expect(queryDirectUpdate415.statusCode, 415);
      expect(diagnostics.single.stage, SparqlDiagnosticStage.wireValidation);
      expect(backend.updateCalls, isEmpty);

      for (final badFormBody in const <String>[
        'update=CLEAR%20ALL',
        'query=ASK%20%7B%7D&update=CLEAR%20ALL',
        'query=ASK%20%7B%7D&using-graph-uri=https%3A%2F%2Fexample.org%2Fg',
        'query=ASK%20%7B%7D&using-named-graph-uri=https%3A%2F%2Fexample.org%2Fg',
      ]) {
        final badRes = await unifiedHandler.handle(
          'QUERY',
          endpointIri.toUri(),
          const <String, String>{
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          Stream<List<int>>.value(utf8.encode(badFormBody)),
        );
        expect(badRes.statusCode, 400, reason: 'For "$badFormBody"');
      }
      expect(backend.updateCalls, isEmpty);

      // Missing query= on form QUERY emits a QUERY-accurate diagnostic (not mentioning "update") and interpolates QUERY on missing Content-Type:
      diagnostics.clear();
      final missingFormQuery = await unifiedHandler.handle(
        'QUERY',
        endpointIri.toUri(),
        const <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        Stream<List<int>>.value(utf8.encode('version=1.2')),
      );
      expect(missingFormQuery.statusCode, 400);
      expect(diagnostics.single.method, 'QUERY');
      expect(diagnostics.single.message, contains('QUERY'));
      expect(diagnostics.single.message, isNot(contains('"update"')));

      diagnostics.clear();
      final missingCtQuery = await unifiedHandler.handle(
        'QUERY',
        endpointIri.toUri(),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(missingCtQuery.statusCode, 415);
      expect(diagnostics.single.message, contains('QUERY request is missing'));

      // Update-only endpoint rejects QUERY with 405:
      final updateOnlyQuery405 = await updateOnlyHandler.handle(
        'QUERY',
        Uri.parse('https://data.example.org/update'),
        const <String, String>{'Content-Type': 'application/sparql-query'},
        Stream<List<int>>.value(utf8.encode('ASK {}')),
      );
      expect(updateOnlyQuery405.statusCode, 405);
      expect(updateOnlyQuery405.headers['allow'], 'POST');

      // 5. Single-pass pre-body URL dataset (400/413) & Accept (400/406) screening rejects BEFORE reading stalled body:
      Future<void> expectPreBodyReject({
        required SparqlHttpHandler targetHandler,
        required String method,
        required String uriStr,
        required Map<String, String> headers,
        required int expectedStatus,
        String? expectedVary,
      }) async {
        var cancelled = false;
        var chunkRead = false;
        late StreamController<List<int>> ctrl;
        ctrl = StreamController<List<int>>(
          onListen: () {
            // If readServerRequestStreamBounded subscribed to read payload, we would hang unless cancelled by discardStream!
          },
          onCancel: () {
            cancelled = true;
          },
        );
        // Never emit EOF so any attempt to read body bytes without a timeout would hang forever!
        diagnostics.clear();
        final res = await targetHandler.handle(
          method,
          Uri.parse(uriStr),
          headers,
          ctrl.stream.map((chunk) {
            chunkRead = true;
            return chunk;
          }),
        );
        expect(res.statusCode, expectedStatus, reason: '$method $uriStr');
        expect(res.headers['vary'], expectedVary);
        expect(chunkRead, isFalse);
        expect(cancelled, isTrue);
        expect(diagnostics.single.stage, SparqlDiagnosticStage.wireValidation);
        expect(diagnostics.single.cause, isNull);
      }

      // Bad URL dataset IRI (400) & maxDatasetIris overflow (413) on POST & QUERY before reading body:
      await expectPreBodyReject(
        targetHandler: unifiedHandler,
        method: 'QUERY',
        uriStr: '/sparql?default-graph-uri=relative/iri',
        headers: const <String, String>{
          'Content-Type': 'application/sparql-query',
        },
        expectedStatus: 400,
      );
      await expectPreBodyReject(
        targetHandler: unifiedHandler,
        method: 'POST',
        uriStr:
            '/sparql?default-graph-uri=https%3A%2F%2Fx%2F1'
            '&default-graph-uri=https%3A%2F%2Fx%2F2'
            '&named-graph-uri=https%3A%2F%2Fx%2F3',
        headers: const <String, String>{
          'Content-Type': 'application/sparql-query',
        },
        expectedStatus: 413,
      );
      await expectPreBodyReject(
        targetHandler: unifiedHandler,
        method: 'QUERY',
        uriStr: '/sparql?using-graph-uri=https%3A%2F%2Fx%2F1',
        headers: const <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        expectedStatus: 400,
      );

      // Unacceptable Accept (406 + Vary: Accept) and malformed Accept (400) on Direct POST, Direct QUERY, Form QUERY, and query-only Form POST before reading body:
      await expectPreBodyReject(
        targetHandler: unifiedHandler,
        method: 'POST',
        uriStr: '/sparql',
        headers: const <String, String>{
          'Content-Type': 'application/sparql-query',
          'Accept': 'image/png',
        },
        expectedStatus: 406,
        expectedVary: 'Accept',
      );
      await expectPreBodyReject(
        targetHandler: unifiedHandler,
        method: 'QUERY',
        uriStr: '/sparql',
        headers: const <String, String>{
          'Content-Type': 'application/sparql-query',
          'Accept': 'image/png',
        },
        expectedStatus: 406,
        expectedVary: 'Accept',
      );
      await expectPreBodyReject(
        targetHandler: unifiedHandler,
        method: 'QUERY',
        uriStr: '/sparql',
        headers: const <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
          'Accept': 'not-a-valid-media-range',
        },
        expectedStatus: 400,
      );
      final queryOnlyHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        onDiagnostic: diagnostics.add,
      );
      await expectPreBodyReject(
        targetHandler: queryOnlyHandler,
        method: 'POST',
        uriStr: '/sparql',
        headers: const <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
          'Accept': 'image/png',
        },
        expectedStatus: 406,
        expectedVary: 'Accept',
      );
    });

    test('enforces bare vs ?-parameterized GET/HEAD Service Description matrix across query-only, update-only, and unified handlers', () async {
      final diagnostics = <SparqlServerDiagnostic>[];
      final backend = _FakeServerBackend();
      final updateIri = Iri.parse('https://data.example.org/update');

      // 1. Private-by-default (serviceDescription: null) returns 400 across all 4 matrix URIs:
      final privateHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
        onDiagnostic: diagnostics.add,
      );
      for (final uriStr in const <String>[
        '/sparql',
        '/sparql?',
        '/sparql?query=',
        '/sparql?default-graph-uri=https%3A%2F%2Fexample.org%2Fg',
      ]) {
        final res = await privateHandler.handle(
          'GET',
          Uri.parse(uriStr),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(res.statusCode, 400, reason: 'Private handler on $uriStr');
        expect(await _collectBody(res), isEmpty);
      }

      // 2. Opt-in serviceDescription across query-only, update-only, and unified endpoints:
      final sparqlSd = buildSparqlServiceDescription(
        endpointIri: endpointIri,
        supportedLanguages: <IriTerm>[Sd.sparqlQuery, Sd.sparqlUpdate],
      );
      final updateSd = buildSparqlServiceDescription(
        endpointIri: updateIri,
        supportedLanguages: <IriTerm>[Sd.sparqlUpdate],
      );

      final queryOnlySdHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        serviceDescription: sparqlSd,
        onDiagnostic: diagnostics.add,
      );
      final unifiedSdHandler = SparqlHttpHandler(
        endpointIri: endpointIri,
        queryExecutor: backend,
        updateExecutor: backend,
        serviceDescription: sparqlSd,
        onDiagnostic: diagnostics.add,
      );
      final updateOnlySdHandler = SparqlHttpHandler(
        endpointIri: updateIri,
        updateExecutor: backend,
        serviceDescription: updateSd,
        onDiagnostic: diagnostics.add,
      );

      for (final (h, barePath) in <(SparqlHttpHandler, String)>[
        (queryOnlySdHandler, '/sparql'),
        (unifiedSdHandler, '/sparql'),
        (updateOnlySdHandler, '/update'),
      ]) {
        final getRes = await h.handle(
          'GET',
          Uri.parse(barePath),
          const <String, String>{'Accept': 'text/turtle'},
          const Stream<List<int>>.empty(),
        );
        expect(getRes.statusCode, 200);
        expect(getRes.headers['content-type'], 'text/turtle; charset=utf-8');
        expect(getRes.headers['vary'], 'Accept');
        final decoded = turtle.decode(utf8.decode(await _collectBody(getRes)));
        expect(decoded.length, greaterThanOrEqualTo(2));

        final headRes = await h.handle(
          'HEAD',
          Uri.parse(barePath),
          const <String, String>{'Accept': 'application/n-triples'},
          const Stream<List<int>>.empty(),
        );
        expect(headRes.statusCode, 200);
        expect(
          headRes.headers['content-type'],
          'application/n-triples; charset=utf-8',
        );
        expect(headRes.headers['vary'], 'Accept');
        expect(await _collectBody(headRes), isEmpty);
      }

      // Update-only handler with serviceDescription allows GET, HEAD, POST -> 405 Allow: GET, HEAD, POST on PUT and QUERY:
      for (final disallowed in const <String>['PUT', 'DELETE', 'QUERY']) {
        final res405 = await updateOnlySdHandler.handle(
          disallowed,
          Uri.parse('/update'),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(res405.statusCode, 405);
        expect(res405.headers['allow'], 'GET, HEAD, POST');
      }

      // Update-only handler with serviceDescription rejects ALL ?-parameterized GET/HEAD with 400 (wireValidation):
      for (final (method, uriStr) in const <(String, String)>[
        ('GET', '/update?'),
        ('GET', '/update?update=CLEAR%20ALL'),
        ('GET', '/update?query=ASK%20%7B%7D'),
        ('HEAD', '/update?query=ASK%20%7B%7D'),
      ]) {
        diagnostics.clear();
        final badUpdateGet = await updateOnlySdHandler.handle(
          method,
          Uri.parse(uriStr),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(badUpdateGet.statusCode, 400, reason: '$method $uriStr');
        expect(diagnostics.single.stage, SparqlDiagnosticStage.wireValidation);
        expect(diagnostics.single.cause, isNull);
      }

      // Unified handler with serviceDescription: `/sparql?` and `/sparql?default-graph-uri=...` -> 400 (wireValidation);
      // `/sparql?query=` -> 400 (query stage, SparqlSyntaxException);
      // non-zero Content-Length -> 400 (wireValidation);
      // non-empty GET body -> 400 (inboundStream, cause == null);
      // `Accept: application/sparql-results+json` on bare GET -> 406 + Vary: Accept (serviceDescription stage):
      for (final uriStr in const <String>[
        '/sparql?',
        '/sparql?default-graph-uri=https%3A%2F%2Fexample.org%2Fg',
      ]) {
        diagnostics.clear();
        final res = await unifiedSdHandler.handle(
          'GET',
          Uri.parse(uriStr),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(res.statusCode, 400);
        expect(diagnostics.single.stage, SparqlDiagnosticStage.wireValidation);
        expect(diagnostics.single.cause, isNull);
      }

      diagnostics.clear();
      final emptyQueryRes = await unifiedSdHandler.handle(
        'GET',
        Uri.parse('/sparql?query='),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(emptyQueryRes.statusCode, 400);
      expect(diagnostics.single.stage, SparqlDiagnosticStage.query);
      expect(diagnostics.single.cause, isA<SparqlSyntaxException>());

      diagnostics.clear();
      final nonZeroClBareGet = await unifiedSdHandler.handle(
        'GET',
        Uri.parse('/sparql'),
        const <String, String>{'Content-Length': '3'},
        const Stream<List<int>>.empty(),
      );
      expect(nonZeroClBareGet.statusCode, 400);
      expect(diagnostics.single.stage, SparqlDiagnosticStage.wireValidation);

      diagnostics.clear();
      final nonEmptyBareGet = await unifiedSdHandler.handle(
        'GET',
        Uri.parse('/sparql'),
        const <String, String>{},
        Stream<List<int>>.value(const <int>[0x20]),
      );
      expect(nonEmptyBareGet.statusCode, 400);
      expect(diagnostics.single.stage, SparqlDiagnosticStage.inboundStream);
      expect(diagnostics.single.cause, isNull);

      diagnostics.clear();
      final sd406 = await unifiedSdHandler.handle(
        'GET',
        Uri.parse('/sparql'),
        const <String, String>{'Accept': 'application/sparql-results+json'},
        const Stream<List<int>>.empty(),
      );
      expect(sd406.statusCode, 406);
      expect(sd406.headers['vary'], 'Accept');
      expect(
        diagnostics.single.stage,
        SparqlDiagnosticStage.serviceDescription,
      );

      diagnostics.clear();
      final sd400Accept = await unifiedSdHandler.handle(
        'GET',
        Uri.parse('/sparql'),
        const <String, String>{'Accept': 'bad-media-range'},
        const Stream<List<int>>.empty(),
      );
      expect(sd400Accept.statusCode, 400);
      expect(
        diagnostics.single.stage,
        SparqlDiagnosticStage.serviceDescription,
      );
    });
  });
}
