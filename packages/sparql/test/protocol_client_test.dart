import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_client.dart';
import 'package:test/test.dart';

final class _TrackingClient extends http.BaseClient {
  final http.Client _inner;
  int closeCount = 0;

  _TrackingClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    closeCount++;
    _inner.close();
  }
}

http.StreamedResponse _jsonResponse(
  String body, {
  int statusCode = 200,
  String contentType = 'application/sparql-results+json',
  Map<String, String>? extraHeaders,
}) {
  final bytes = utf8.encode(body);
  return http.StreamedResponse(
    Stream<List<int>>.value(bytes),
    statusCode,
    headers: <String, String>{'content-type': contentType, ...?extraHeaders},
  );
}

const String _kSampleSelectSrj =
    '{"head":{"vars":["s"]},"results":{"bindings":[{"s":{"type":"uri","value":"https://example.org/s"}}]}}';
const String _kSampleAskSrj = '{"head":{},"boolean":true}';

void main() {
  group('Endpoint validation, base query preservation, and 2,048-byte auto bindings', () {
    test('rejects invalid endpoints, reserved protocol keys (literal and percent-encoded), empty query segments, and unpaired surrogates', () {
      for (final badEndpoint in <String>[
        'ftp://example.org/sparql',
        'https://example.org/sparql#frag',
        'https://example.org/./sparql',
        'https://example.org/%2e%2e/sparql',
        'https://example.org/sparql?',
        'https://example.org/sparql?a=1&',
        'https://example.org/sparql?a=1&&b=2',
        'https://example.org/sparql?=val',
        'https://example.org/sparql?query=SELECT',
        'https://example.org/sparql?%71uery=SELECT',
        'https://example.org/sparql?update=CLEAR',
        'https://example.org/sparql?version=1.2',
        'https://example.org/sparql?default-graph-uri=x:1',
        'https://example.org/sparql?default%2Dgraph%2Duri=x:1',
        'https://example.org/sparql?named-graph-uri=x:1',
        'https://example.org/sparql?using-graph-uri=x:1',
        'https://example.org/sparql?using-named-graph-uri=x:1',
        'https://example.org/sparql?ns=%C3%28',
      ]) {
        final iri = Iri.parse(badEndpoint);
        expect(
          () => SparqlQueryHttpClient(endpointIri: iri),
          throwsArgumentError,
          reason: 'Expected query client to reject $badEndpoint',
        );
        expect(
          () => SparqlUpdateHttpClient(endpointIri: iri),
          throwsArgumentError,
          reason: 'Expected update client to reject $badEndpoint',
        );
      }

      // Unpaired UTF-16 surrogates throw synchronously before any HTTP I/O:
      var sendCalled = false;
      final mock = MockClient.streaming((request, bodyStream) async {
        sendCalled = true;
        return _jsonResponse(_kSampleAskSrj);
      });
      final qClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: mock,
      );
      final uClient = SparqlUpdateHttpClient(
        endpointIri: Iri.parse('https://example.org/update'),
        httpClient: mock,
      );
      final badText = 'SELECT * WHERE { "${String.fromCharCode(0xD800)}" }';

      for (final mode in SparqlQueryTransportMode.values) {
        expect(
          () => qClient.select(badText, transportMode: mode),
          throwsArgumentError,
        );
      }
      for (final mode in SparqlUpdateTransportMode.values) {
        expect(
          () => uClient.update(badText, transportMode: mode),
          throwsArgumentError,
        );
      }
      expect(sendCalled, isFalse);
    });

    test('preserves pre-encoded base query params and valueless flags on URL only, encodes %20/#fragment, and places opt-in version per mode', () async {
      late http.BaseRequest captured;
      late Uint8List capturedBody;
      final mock = MockClient.streaming((request, bodyStream) async {
        captured = request;
        capturedBody = await bodyStream.toBytes();
        if (request.url.path.endsWith('/update')) {
          return http.StreamedResponse(const Stream<List<int>>.empty(), 204);
        }
        return _jsonResponse(_kSampleSelectSrj);
      });

      final endpoint = Iri.parse(
        'https://rdf.example.org/sparql?namespace=prod%2Fmain&readonly',
      );
      final dataset = SparqlQueryDataset(
        defaultGraphIris: <Iri>[Iri.parse('https://rdf.example.org/g1#v2')],
        namedGraphIris: <Iri>[Iri.parse('https://rdf.example.org/g2#part')],
      );
      final client = SparqlQueryHttpClient(
        endpointIri: endpoint,
        httpClient: mock,
        version: RdfVersionProfile.rdf12,
      );

      // 1. GET mode: base query verbatim + %20 query + version + #fragment (%23) dataset IRIs:
      await client.select(
        'SELECT ?s WHERE { }',
        dataset: dataset,
        transportMode: SparqlQueryTransportMode.get,
      );
      expect(captured.method, 'GET');
      expect(captured.followRedirects, isFalse);
      expect(
        captured.url.query,
        'namespace=prod%2Fmain&readonly'
        '&query=SELECT%20%3Fs%20WHERE%20%7B%20%7D'
        '&version=1.2'
        '&default-graph-uri=https%3A%2F%2Frdf.example.org%2Fg1%23v2'
        '&named-graph-uri=https%3A%2F%2Frdf.example.org%2Fg2%23part',
      );
      expect(captured.url.query, isNot(contains('+')));
      expect(capturedBody, isEmpty);

      // 2. postUrlEncoded mode: base query stays strictly on URL; body holds protocol params without '; charset=utf-8':
      await client.select(
        'SELECT ?s WHERE { }',
        dataset: dataset,
        transportMode: SparqlQueryTransportMode.postUrlEncoded,
      );
      expect(captured.method, 'POST');
      expect(captured.followRedirects, isFalse);
      expect(captured.url.query, 'namespace=prod%2Fmain&readonly');
      expect(
        captured.headers['content-type'],
        'application/x-www-form-urlencoded',
      );
      final formStr = utf8.decode(capturedBody);
      expect(formStr, isNot(contains('namespace=')));
      expect(formStr, isNot(contains('readonly')));
      expect(
        formStr,
        'query=SELECT%20%3Fs%20WHERE%20%7B%20%7D'
        '&version=1.2'
        '&default-graph-uri=https%3A%2F%2Frdf.example.org%2Fg1%23v2'
        '&named-graph-uri=https%3A%2F%2Frdf.example.org%2Fg2%23part',
      );

      // 3. postDirect mode: dataset IRIs on URL, version strictly in Content-Type (never URL), raw UTF-8 query in body:
      await client.select(
        'SELECT ?s WHERE { }',
        dataset: dataset,
        transportMode: SparqlQueryTransportMode.postDirect,
      );
      expect(captured.method, 'POST');
      expect(captured.followRedirects, isFalse);
      expect(
        captured.url.query,
        'namespace=prod%2Fmain&readonly'
        '&default-graph-uri=https%3A%2F%2Frdf.example.org%2Fg1%23v2'
        '&named-graph-uri=https%3A%2F%2Frdf.example.org%2Fg2%23part',
      );
      expect(captured.url.query, isNot(contains('version=')));
      expect(
        captured.headers['content-type'],
        'application/sparql-query; version=1.2',
      );
      expect(utf8.decode(capturedBody), 'SELECT ?s WHERE { }');

      // 3b. queryDirect mode: HTTP QUERY method, dataset IRIs on URL, version strictly in Content-Type (never URL), raw UTF-8 query in body:
      await client.select(
        'SELECT ?s WHERE { }',
        dataset: dataset,
        transportMode: SparqlQueryTransportMode.queryDirect,
      );
      expect(captured.method, 'QUERY');
      expect(captured.followRedirects, isFalse);
      expect(
        captured.url.query,
        'namespace=prod%2Fmain&readonly'
        '&default-graph-uri=https%3A%2F%2Frdf.example.org%2Fg1%23v2'
        '&named-graph-uri=https%3A%2F%2Frdf.example.org%2Fg2%23part',
      );
      expect(captured.url.query, isNot(contains('version=')));
      expect(
        captured.headers['content-type'],
        'application/sparql-query; version=1.2',
      );
      expect(utf8.decode(capturedBody), 'SELECT ?s WHERE { }');

      // 4. Default version == null omits version everywhere (both postDirect and queryDirect):
      final noVersionClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://rdf.example.org/sparql'),
        httpClient: mock,
      );
      await noVersionClient.select(
        'SELECT ?s',
        transportMode: SparqlQueryTransportMode.postDirect,
      );
      expect(captured.headers['content-type'], 'application/sparql-query');
      expect(captured.url.query, isEmpty);

      await noVersionClient.select(
        'SELECT ?s',
        transportMode: SparqlQueryTransportMode.queryDirect,
      );
      expect(captured.method, 'QUERY');
      expect(captured.headers['content-type'], 'application/sparql-query');
      expect(captured.url.query, isEmpty);

      // 5. Update postDirect & postUrlEncoded with opt-in version=1.2-basic:
      final updateClient = SparqlUpdateHttpClient(
        endpointIri: Iri.parse('https://rdf.example.org/update?ns=u1'),
        httpClient: mock,
        version: RdfVersionProfile.rdf12Basic,
      );
      final updateDs = SparqlUpdateDataset(
        usingGraphIris: <Iri>[Iri.parse('https://rdf.example.org/ug#1')],
        usingNamedGraphIris: <Iri>[Iri.parse('https://rdf.example.org/ung#2')],
      );

      await updateClient.update(
        'CLEAR DEFAULT',
        dataset: updateDs,
        transportMode: SparqlUpdateTransportMode.postDirect,
      );
      expect(captured.method, 'POST');
      expect(
        captured.url.query,
        'ns=u1'
        '&using-graph-uri=https%3A%2F%2Frdf.example.org%2Fug%231'
        '&using-named-graph-uri=https%3A%2F%2Frdf.example.org%2Fung%232',
      );
      expect(
        captured.headers['content-type'],
        'application/sparql-update; version=1.2-basic',
      );
      expect(utf8.decode(capturedBody), 'CLEAR DEFAULT');

      await updateClient.update(
        'CLEAR DEFAULT',
        dataset: updateDs,
        transportMode: SparqlUpdateTransportMode.postUrlEncoded,
      );
      expect(captured.url.query, 'ns=u1');
      expect(
        captured.headers['content-type'],
        'application/x-www-form-urlencoded',
      );
      expect(
        utf8.decode(capturedBody),
        'update=CLEAR%20DEFAULT'
        '&version=1.2-basic'
        '&using-graph-uri=https%3A%2F%2Frdf.example.org%2Fug%231'
        '&using-named-graph-uri=https%3A%2F%2Frdf.example.org%2Fung%232',
      );
    });

    test('switches auto mode cleanly at exact 2,048-byte URI boundary for both Query and Update', () async {
      late http.BaseRequest captured;
      final mock = MockClient.streaming((request, bodyStream) async {
        captured = request;
        await bodyStream.drain<void>();
        if (request.url.path.endsWith('/update')) {
          return http.StreamedResponse(const Stream<List<int>>.empty(), 204);
        }
        return _jsonResponse(_kSampleAskSrj);
      });

      const base = 'https://example.org/sparql'; // 26 chars
      // Candidate GET URL is `https://example.org/sparql?query=<Q>` (33 + Q.length)
      // when Q contains only unreserved ASCII characters ('a').
      final qClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse(base),
        httpClient: mock,
      );

      final qExact2048 = 'a' * (2048 - 33);
      await qClient.ask(qExact2048);
      expect(captured.method, 'GET');
      expect(captured.url.toString().length, 2048);

      final q2049 = 'a' * (2049 - 33);
      await qClient.ask(q2049);
      expect(captured.method, 'POST');
      expect(
        captured.headers['content-type'],
        'application/x-www-form-urlencoded',
      );
      expect(captured.url.toString(), base);

      // Update auto mode: stays on postDirect when dataset is empty EVEN on > 2,048-byte pre-signed URLs:
      final longPresigned = 'https://example.org/update?sig=${'x' * 2200}';
      final presignedUpdateClient = SparqlUpdateHttpClient(
        endpointIri: Iri.parse(longPresigned),
        httpClient: mock,
      );
      await presignedUpdateClient.update('INSERT DATA { <x:s> <x:p> <x:o> }');
      expect(captured.method, 'POST');
      expect(captured.headers['content-type'], 'application/sparql-update');
      expect(captured.url.toString(), longPresigned);

      // Update auto mode with non-empty dataset switches from postDirect to postUrlEncoded above 2,048 URL bytes:
      final uClient = SparqlUpdateHttpClient(
        endpointIri: Iri.parse('https://example.org/update'),
        httpClient: mock,
      );
      await uClient.update(
        'DELETE WHERE { ?s ?p ?o }',
        dataset: SparqlUpdateDataset(
          usingGraphIris: <Iri>[Iri.parse('https://example.org/g1')],
        ),
      );
      expect(captured.headers['content-type'], 'application/sparql-update');

      final manyGraphs = List<Iri>.generate(
        50,
        (i) => Iri.parse('https://example.org/very/long/graph/identifier/$i'),
      );
      await uClient.update(
        'DELETE WHERE { ?s ?p ?o }',
        dataset: SparqlUpdateDataset(usingGraphIris: manyGraphs),
      );
      expect(
        captured.headers['content-type'],
        'application/x-www-form-urlencoded',
      );
      expect(captured.url.query, isEmpty);
    });
  });

  group('Per-form Accept negotiation, header precedence, graphCodecs: const [], and result dispatch', () {
    test('narrows Accept per query form, enforces protocol-owned headers over caller headers, and decodes all result variants', () async {
      final seenAccepts = <String?>[];
      late Map<String, String> lastHeaders;
      var responseContentType = 'application/sparql-results+json';
      var responseBody = _kSampleSelectSrj;

      final mock = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        seenAccepts.add(request.headers['accept']);
        lastHeaders = Map<String, String>.of(request.headers);
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(responseBody)),
          200,
          headers: <String, String>{'content-type': responseContentType},
        );
      });

      final client = SparqlQueryHttpClient(
        endpointIri: Iri.parse(
          'https://svc:s3cr3t@rdf.example.org/ds/sparql?apikey=live_99',
        ),
        httpClient: mock,
        defaultHeaders: const <String, String>{
          'Authorization': 'Bearer default_tok',
          'Accept': 'text/html',
          'X-Trace': '1',
        },
      );

      // 1. select() overrides caller Accept/Content-Type while merging per-call Authorization case-insensitively:
      final sel = await client.select(
        'SELECT ?s WHERE {}',
        headers: const <String, String>{
          'authorization': 'Bearer override_tok',
          'accept': '*/*',
          'content-type': 'text/plain',
        },
        transportMode: SparqlQueryTransportMode.postDirect,
      );
      expect(sel.bindings.single['s'], IriTerm.parse('https://example.org/s'));
      expect(lastHeaders['accept'], 'application/sparql-results+json');
      expect(lastHeaders['content-type'], 'application/sparql-query');
      expect(lastHeaders['authorization'], 'Bearer override_tok');
      expect(lastHeaders['X-Trace'], '1');
      // Case-insensitive merge must not leave duplicate Authorization keys:
      expect(
        lastHeaders.keys
            .where((k) => k.toLowerCase() == 'authorization')
            .length,
        1,
      );

      // 2. ask() with legacy application/json Content-Type:
      responseContentType = 'application/json; charset=utf-8';
      responseBody = _kSampleAskSrj;
      expect(await client.ask('ASK {}'), isTrue);
      expect(seenAccepts.last, 'application/sparql-results+json');

      // 3. construct() resolves relative IRIs against credential- and query-stripped endpointBaseIri:
      responseContentType = 'text/turtle; charset=utf-8';
      responseBody = '<rel> <https://example.org/p> "val" .';
      final constructed = await client.construct('CONSTRUCT WHERE {}');
      expect(seenAccepts.last, 'text/turtle, application/n-triples;q=0.9');
      expect(
        () => constructed.add(
          Triple(
            IriTerm.parse('https://example.org/a'),
            IriTerm.parse('https://example.org/b'),
            Literal.string('c'),
          ),
        ),
        throwsUnsupportedError,
      );
      final subjectIri =
          (constructed.triples.single.subject as IriTerm).iri.value;
      expect(subjectIri, 'https://rdf.example.org/ds/rel');
      expect(subjectIri, isNot(contains('s3cr3t')));
      expect(subjectIri, isNot(contains('apikey')));

      // 4. describe() accepts legacy text/plain N-Triples fallback:
      responseContentType = 'text/plain';
      responseBody = '<https://example.org/s> <https://example.org/p> "nt" .\n';
      final described = await client.describe(
        'DESCRIBE <https://example.org/s>',
      );
      expect(seenAccepts.last, 'text/turtle, application/n-triples;q=0.9');
      expect(described.length, 1);

      // 5. query() sends combined Accept and dispatches .srj vs RDF graph (while rejecting text/plain!):
      responseContentType = 'text/turtle';
      responseBody = '<https://example.org/s> <https://example.org/p> "g" .';
      final genericGraph = await client.query('CONSTRUCT WHERE {}');
      expect(
        seenAccepts.last,
        'application/sparql-results+json, text/turtle, application/n-triples;q=0.9',
      );
      expect(genericGraph, isA<SparqlGraphResult>());

      responseContentType = 'text/plain';
      responseBody = 'Server error text masquerading as 200 OK';
      await expectLater(
        client.query('SELECT * WHERE {}'),
        throwsA(
          isA<SparqlFormatException>().having(
            (e) => e.responseExcerpt,
            'responseExcerpt',
            contains('Server error text'),
          ),
        ),
      );
    });

    test('fails synchronously with StateError on construct/describe when graphCodecs is empty and classifies cross-family media types accurately', () async {
      var httpInvoked = false;
      var responseContentType = 'text/turtle';
      var responseBody =
          '<https://example.org/s> <https://example.org/p> "v" .';

      final mock = MockClient.streaming((request, bodyStream) async {
        httpInvoked = true;
        await bodyStream.drain<void>();
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(responseBody)),
          200,
          headers: <String, String>{'content-type': responseContentType},
        );
      });

      final selectOnlyClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: mock,
        graphCodecs: const <RdfGraphMediaCodec>[],
      );

      // Synchronous StateError at call site (before returning a Future or invoking HTTP):
      expect(
        () => selectOnlyClient.construct('CONSTRUCT WHERE {}'),
        throwsStateError,
      );
      expect(
        () => selectOnlyClient.describe('DESCRIBE <x:1>'),
        throwsStateError,
      );
      expect(httpInvoked, isFalse);

      // Even with graphCodecs: const [], receiving text/turtle or application/ld+json on select() throws SparqlUnexpectedResultException:
      await expectLater(
        selectOnlyClient.select('SELECT * WHERE {}'),
        throwsA(
          isA<SparqlUnexpectedResultException>()
              .having((e) => e.expectedForm, 'expectedForm', 'SELECT')
              .having((e) => e.actualKind, 'actualKind', 'text/turtle'),
        ),
      );
      responseContentType = 'application/ld+json';
      await expectLater(
        selectOnlyClient.ask('ASK {}'),
        throwsA(
          isA<SparqlUnexpectedResultException>()
              .having((e) => e.expectedForm, 'expectedForm', 'ASK')
              .having((e) => e.actualKind, 'actualKind', 'application/ld+json'),
        ),
      );

      // Unsupported tabular formats (.srx, CSV, TSV) on select/ask/query throw SparqlFormatException (not UnexpectedResult):
      for (final unsupportedTabular in <String>[
        'application/sparql-results+xml',
        'text/csv',
        'text/tab-separated-values',
      ]) {
        responseContentType = unsupportedTabular;
        responseBody = 'raw-tabular-payload';
        await expectLater(
          selectOnlyClient.select('SELECT * WHERE {}'),
          throwsA(
            isA<SparqlFormatException>().having(
              (e) => e.responseExcerpt,
              'responseExcerpt',
              'raw-tabular-payload',
            ),
          ),
        );
      }

      // Cross-family W3C SPARQL results media type on construct() throws SparqlUnexpectedResultException:
      final fullClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: mock,
      );
      responseContentType = 'application/sparql-results+json';
      responseBody = _kSampleSelectSrj;
      await expectLater(
        fullClient.construct('CONSTRUCT WHERE {}'),
        throwsA(
          isA<SparqlUnexpectedResultException>()
              .having((e) => e.expectedForm, 'expectedForm', 'CONSTRUCT')
              .having(
                (e) => e.actualKind,
                'actualKind',
                'application/sparql-results+json',
              ),
        ),
      );

      // JSON document mismatch: ASK boolean on select() & SELECT bindings on ask():
      responseContentType = 'application/sparql-results+json';
      responseBody = _kSampleAskSrj;
      await expectLater(
        fullClient.select('SELECT * WHERE {}'),
        throwsA(
          isA<SparqlUnexpectedResultException>()
              .having((e) => e.expectedForm, 'expectedForm', 'SELECT')
              .having((e) => e.actualKind, 'actualKind', 'SparqlAskResult'),
        ),
      );

      responseBody = _kSampleSelectSrj;
      await expectLater(
        fullClient.ask('ASK {}'),
        throwsA(
          isA<SparqlUnexpectedResultException>()
              .having((e) => e.expectedForm, 'expectedForm', 'ASK')
              .having((e) => e.actualKind, 'actualKind', 'SparqlSelectResults'),
        ),
      );

      // Malformed/duplicate/non-utf8/bad-version Content-Type & version=1.1 RDF 1.2 profile violation:
      for (final badCt in <String>[
        '',
        'text/turtle; charset=iso-8859-1',
        'application/sparql-results+json; charset=utf-8; charset=utf-8',
        'application/sparql-results+json; version=9.9',
      ]) {
        responseContentType = badCt;
        responseBody = 'bad-header-excerpt';
        await expectLater(
          fullClient.select('SELECT * WHERE {}'),
          throwsA(
            isA<SparqlFormatException>().having(
              (e) => e.responseExcerpt,
              'responseExcerpt',
              'bad-header-excerpt',
            ),
          ),
        );
      }

      responseContentType = 'text/turtle; version=1.1';
      responseBody = 'VERSION "1.2"\n<https://example.org/s> <https://example.org/p> <<( <https://example.org/a> <https://example.org/b> "c" )>> .';
      await expectLater(
        fullClient.construct('CONSTRUCT WHERE {}'),
        throwsA(isA<SparqlFormatException>()),
      );
    });
  });

  group('Redirects, quotas, abortable timeouts, 4 KiB update draining, headers, and redaction', () {
    test('blocks all 301/302/303/307/308 redirects with query-stripped location and scrubs BrowserClient redirect errors', () async {
      var statusToReturn = 301;
      final mock = MockClient.streaming((request, bodyStream) async {
        expect(request.followRedirects, isFalse);
        await bodyStream.drain<void>();
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode('Redirecting')),
          statusToReturn,
          headers: const <String, String>{
            'location': 'https://user:pw@new.example.org/sparql?apikey=secret&query=SELECT#frag',
          },
        );
      });

      final qClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse(
          'http://svc:s3cr3t@old.example.org/sparql?apikey=tok_live',
        ),
        httpClient: mock,
      );
      final uClient = SparqlUpdateHttpClient(
        endpointIri: Iri.parse(
          'http://svc:s3cr3t@old.example.org/update?apikey=tok_live',
        ),
        httpClient: mock,
      );

      for (final redirectCode in const <int>[301, 302, 303, 307, 308]) {
        statusToReturn = redirectCode;
        await expectLater(
          qClient.select('SELECT * WHERE {}'),
          throwsA(
            isA<SparqlStatusException>()
                .having((e) => e.statusCode, 'statusCode', redirectCode)
                .having(
                  (e) => e.redactedTarget,
                  'redactedTarget',
                  'http://***@old.example.org/sparql',
                )
                .having(
                  (e) => e.location,
                  'location',
                  'https://***@new.example.org/sparql',
                ),
          ),
        );
        await expectLater(
          uClient.update('CLEAR DEFAULT'),
          throwsA(
            isA<SparqlStatusException>()
                .having((e) => e.statusCode, 'statusCode', redirectCode)
                .having(
                  (e) => e.location,
                  'location',
                  'https://***@new.example.org/sparql',
                ),
          ),
        );
      }

      // Simulate BrowserClient WHATWG Fetch `redirect: 'error'` throwing ClientException with embedded URL:
      final fetchErrorMock = MockClient.streaming((request, bodyStream) async {
        throw http.ClientException(
          'Failed to fetch (redirected to https://u:p@new.example.org/sparql?apikey=leak&query=PII)',
          request.url,
        );
      });
      final browserSimClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse(
          'https://svc:s3cr3t@old.example.org/sparql?apikey=tok_live',
        ),
        httpClient: fetchErrorMock,
      );

      await expectLater(
        browserSimClient.ask('ASK { FILTER(?email = "alice@example.org") }'),
        throwsA(
          isA<SparqlTransportException>()
              .having(
                (e) => e.redactedTarget,
                'redactedTarget',
                'https://***@old.example.org/sparql',
              )
              .having(
                (e) => e.causeMessage,
                'causeMessage',
                allOf(
                  contains('https://***@new.example.org/sparql'),
                  isNot(contains('apikey')),
                  isNot(contains('PII')),
                  isNot(contains('tok_live')),
                ),
              ),
        ),
      );
    });

    test('captures Retry-After on 429/503 and enforces Content-Length and streaming maxResponseBytes quotas', () async {
      var mode = '429';
      var streamCancelled = false;

      final mock = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        switch (mode) {
          case '429':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('Too Many Requests')),
              429,
              headers: const <String, String>{'Retry-After': '60'},
            );
          case '503':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('Maintenance')),
              503,
              headers: const <String, String>{'retry-after': '120'},
            );
          case 'cl-overflow':
            return http.StreamedResponse(
              Stream<List<int>>.error(
                StateError(
                  'Stream must not be read on Content-Length fast-fail',
                ),
              ),
              200,
              headers: const <String, String>{
                'content-type': 'application/sparql-results+json',
                'content-length': '2048',
              },
            );
          default:
            final controller = StreamController<List<int>>(
              onCancel: () {
                streamCancelled = true;
              },
            );
            Future<void>.microtask(() {
              controller
                ..add(List<int>.filled(600, 0x20))
                ..add(List<int>.filled(600, 0x20));
            });
            return http.StreamedResponse(
              controller.stream,
              200,
              headers: const <String, String>{
                'content-type': 'application/sparql-results+json',
              },
            );
        }
      });

      final client = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: mock,
        maxResponseBytes: 1024,
      );

      await expectLater(
        client.ask('ASK {}'),
        throwsA(
          isA<SparqlStatusException>()
              .having((e) => e.statusCode, 'statusCode', 429)
              .having((e) => e.retryAfter, 'retryAfter', '60'),
        ),
      );

      mode = '503';
      await expectLater(
        client.ask('ASK {}'),
        throwsA(
          isA<SparqlStatusException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.retryAfter, 'retryAfter', '120'),
        ),
      );

      mode = 'cl-overflow';
      await expectLater(
        client.select('SELECT * WHERE {}'),
        throwsA(
          isA<SparqlQuotaException>()
              .having((e) => e.maxAllowed, 'maxAllowed', 1024)
              .having((e) => e.observed, 'observed', 2048),
        ),
      );

      mode = 'stream-overflow';
      await expectLater(
        client.select('SELECT * WHERE {}'),
        throwsA(
          isA<SparqlQuotaException>()
              .having((e) => e.maxAllowed, 'maxAllowed', 1024)
              .having((e) => e.observed, 'observed', 1200),
        ),
      );
      expect(streamCancelled, isTrue);
    });

    test('triggers AbortableRequest on pre-header, RequestAbortedException, mid-stream, and update-drain hangs', () async {
      // 1. Pre-header hang where mock ignores abortTrigger (verifying abortTrigger completed AND raced timeout fires):
      var abortTriggered = false;
      final neverRespondingMock = MockClient.streaming((
        request,
        bodyStream,
      ) async {
        expect(request, isA<http.Abortable>());
        final abortable = request as http.Abortable;
        expect(abortable.abortTrigger, isNotNull);
        unawaited(
          abortable.abortTrigger!.then((_) {
            abortTriggered = true;
          }),
        );
        return Completer<http.StreamedResponse>().future;
      });

      final preHeaderClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: neverRespondingMock,
        requestTimeout: const Duration(milliseconds: 30),
      );
      await expectLater(
        preHeaderClient.ask('ASK {}'),
        throwsA(isA<SparqlTimeoutException>()),
      );
      expect(abortTriggered, isTrue);

      // 2. IOClient/BrowserClient style: completing abortTrigger rejects send() with RequestAbortedException (must map to SparqlTimeoutException, NOT SparqlTransportException!):
      final abortAwareMock = MockClient.streaming((request, bodyStream) async {
        final abortable = request as http.Abortable;
        await abortable.abortTrigger;
        throw http.RequestAbortedException(request.url);
      });
      final abortAwareClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: abortAwareMock,
      );
      await expectLater(
        abortAwareClient.select(
          'SELECT * WHERE {}',
          timeout: const Duration(milliseconds: 30),
        ),
        throwsA(isA<SparqlTimeoutException>()),
      );

      // 3. Mid-stream hang after 200 OK headers cancels active StreamSubscription:
      var midStreamCancelled = false;
      final midStreamHangMock = MockClient.streaming((
        request,
        bodyStream,
      ) async {
        final controller = StreamController<List<int>>(
          onCancel: () {
            midStreamCancelled = true;
          },
        );
        controller.add(utf8.encode('{"head":'));
        return http.StreamedResponse(
          controller.stream,
          200,
          headers: const <String, String>{
            'content-type': 'application/sparql-results+json',
          },
        );
      });
      final midStreamClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: midStreamHangMock,
        requestTimeout: const Duration(milliseconds: 30),
      );
      await expectLater(
        midStreamClient.select('SELECT * WHERE {}'),
        throwsA(isA<SparqlTimeoutException>()),
      );
      expect(midStreamCancelled, isTrue);

      // 4. Hung 200 OK update confirmation body times out cleanly with SparqlTimeoutException:
      var drainCancelled = false;
      final hungDrainMock = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        final controller = StreamController<List<int>>(
          onCancel: () {
            drainCancelled = true;
          },
        );
        return http.StreamedResponse(controller.stream, 200);
      });
      final hungUpdateClient = SparqlUpdateHttpClient(
        endpointIri: Iri.parse('https://example.org/update'),
        httpClient: hungDrainMock,
        requestTimeout: const Duration(milliseconds: 30),
      );
      await expectLater(
        hungUpdateClient.update('CLEAR DEFAULT'),
        throwsA(isA<SparqlTimeoutException>()),
      );
      expect(drainCancelled, isTrue);
    });

    test('drains short <= 4 KiB 2XX update bodies to completion and cancels oversized > 4 KiB bodies at 4,096 bytes', () async {
      var mode = 'short';
      var shortCompletedNaturally = false;
      var largeChunksYielded = 0;
      var largeCompletedNaturally = false;

      Stream<List<int>> shortBody() async* {
        yield utf8.encode('Update succeeded\n');
        shortCompletedNaturally = true;
      }

      Stream<List<int>> largeBody() async* {
        for (var i = 0; i < 8; i++) {
          largeChunksYielded++;
          yield List<int>.filled(2048, 0x61);
        }
        largeCompletedNaturally = true;
      }

      final mock = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        if (mode == 'short') {
          return http.StreamedResponse(shortBody(), 200);
        }
        return http.StreamedResponse(largeBody(), 202);
      });

      final updateClient = SparqlUpdateHttpClient(
        endpointIri: Iri.parse('https://example.org/update'),
        httpClient: mock,
      );

      await updateClient.update('INSERT DATA { <x:1> <x:2> <x:3> }');
      // Short 17-byte Fuseki confirmation drained all the way through EOF:
      expect(shortCompletedNaturally, isTrue);

      mode = 'large';
      await updateClient.update('INSERT DATA { <x:1> <x:2> <x:3> }');
      // Cancelled immediately upon reaching 4,096 bytes (2 * 2,048-byte chunks):
      expect(largeChunksYielded, 2);
      expect(largeCompletedNaturally, isFalse);
    });

    test('validates RFC 9110 headers, timeout/byte bounds, closeInnerClient ownership, and post-close StateError', () async {
      final ep = Iri.parse('https://example.org/sparql');

      // Invalid constructor bounds & headers:
      expect(
        () => SparqlQueryHttpClient(endpointIri: ep, maxResponseBytes: 0),
        throwsRangeError,
      );
      expect(
        () => SparqlQueryHttpClient(endpointIri: ep, maxGraphTriples: 0),
        throwsRangeError,
      );
      expect(
        () => SparqlQueryHttpClient(
          endpointIri: ep,
          requestTimeout: Duration.zero,
        ),
        throwsRangeError,
      );
      expect(
        () => SparqlUpdateHttpClient(
          endpointIri: ep,
          requestTimeout: const Duration(milliseconds: -5),
        ),
        throwsRangeError,
      );
      expect(
        () => SparqlQueryHttpClient(
          endpointIri: ep,
          defaultHeaders: const <String, String>{'Bad Header': 'v'},
        ),
        throwsArgumentError,
      );
      expect(
        () => SparqlUpdateHttpClient(
          endpointIri: ep,
          defaultHeaders: const <String, String>{'X-Test': 'line1\r\nline2'},
        ),
        throwsArgumentError,
      );

      final inner = _TrackingClient(
        MockClient.streaming(
          (req, stream) async => _jsonResponse(_kSampleAskSrj),
        ),
      );

      // Shared injected httpClient defaults closeInnerClient to false:
      final qClient = SparqlQueryHttpClient(endpointIri: ep, httpClient: inner);
      final uClient = SparqlUpdateHttpClient(
        endpointIri: ep,
        httpClient: inner,
      );
      expect(qClient.closeInnerClient, isFalse);
      expect(uClient.closeInnerClient, isFalse);

      // Synchronous per-call header and timeout validation:
      expect(
        () => qClient.ask('ASK {}', headers: const <String, String>{'': 'x'}),
        throwsArgumentError,
      );
      expect(
        () => qClient.ask(
          'ASK {}',
          headers: const <String, String>{'X-Bad': 'non-ascii-é'},
        ),
        throwsArgumentError,
      );
      expect(
        () => qClient.ask('ASK {}', timeout: Duration.zero),
        throwsRangeError,
      );
      expect(
        () => uClient.update('CLEAR DEFAULT', timeout: Duration.zero),
        throwsRangeError,
      );

      await qClient.close();
      await qClient.close(); // idempotent
      await uClient.close();
      expect(inner.closeCount, 0);

      // Synchronous StateError after close():
      expect(() => qClient.ask('ASK {}'), throwsStateError);
      expect(() => uClient.update('CLEAR DEFAULT'), throwsStateError);

      // Explicit closeInnerClient: true closes injected client once:
      final ownedClient = SparqlQueryHttpClient(
        endpointIri: ep,
        httpClient: inner,
        closeInnerClient: true,
      );
      await ownedClient.close();
      await ownedClient.close();
      expect(inner.closeCount, 1);
    });

    test('captures sanitized 405 Allow headers and enforces maxGraphTriples on CONSTRUCT/DESCRIBE/query()', () async {
      var mode = '405-valid';
      final mock = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        switch (mode) {
          case '405-valid':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('Method Not Allowed')),
              405,
              headers: const <String, String>{
                'Allow': '  GET, , HEAD, POST, QUERY  ',
              },
            );
          case '405-injected':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('Method Not Allowed')),
              405,
              headers: const <String, String>{
                'allow': 'GET, POST\r\nX-Evil: 1',
              },
            );
          case 'two-unique-with-dup':
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  '<https://example.org/s> <https://example.org/p> "1" .\n'
                  '<https://example.org/s> <https://example.org/p> "2" .\n'
                  '<https://example.org/s> <https://example.org/p> "1" .\n',
                ),
              ),
              200,
              headers: const <String, String>{'content-type': 'text/turtle'},
            );
          default:
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  '<https://example.org/s> <https://example.org/p> "1" .\n'
                  '<https://example.org/s> <https://example.org/p> "2" .\n'
                  '<https://example.org/s> <https://example.org/p> "3" .\n',
                ),
              ),
              200,
              headers: const <String, String>{'content-type': 'text/turtle'},
            );
        }
      });

      final qClient = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: mock,
        maxGraphTriples: 2,
      );
      final uClient = SparqlUpdateHttpClient(
        endpointIri: Iri.parse('https://example.org/update'),
        httpClient: mock,
      );
      addTearDown(() async {
        await qClient.close();
        await uClient.close();
      });

      await expectLater(
        qClient.ask(
          'ASK {}',
          transportMode: SparqlQueryTransportMode.queryDirect,
        ),
        throwsA(
          isA<SparqlStatusException>()
              .having((e) => e.statusCode, 'statusCode', 405)
              .having((e) => e.method, 'method', 'QUERY')
              .having((e) => e.allow, 'allow', 'GET, HEAD, POST, QUERY'),
        ),
      );
      await expectLater(
        uClient.update('CLEAR DEFAULT'),
        throwsA(
          isA<SparqlStatusException>()
              .having((e) => e.statusCode, 'statusCode', 405)
              .having((e) => e.allow, 'allow', 'GET, HEAD, POST, QUERY'),
        ),
      );

      mode = '405-injected';
      await expectLater(
        qClient.ask('ASK {}'),
        throwsA(
          isA<SparqlStatusException>()
              .having((e) => e.statusCode, 'statusCode', 405)
              .having((e) => e.allow, 'allow', isNull),
        ),
      );
      await expectLater(
        uClient.update('CLEAR DEFAULT'),
        throwsA(
          isA<SparqlStatusException>()
              .having((e) => e.statusCode, 'statusCode', 405)
              .having((e) => e.allow, 'allow', isNull),
        ),
      );

      // Duplicate re-assertion of an existing triple does not consume triple budget:
      mode = 'two-unique-with-dup';
      final okGraph = await qClient.construct('CONSTRUCT WHERE {}');
      expect(okGraph.length, 2);

      // Third distinct triple aborts with SparqlQuotaException(maxGraphTriples):
      mode = 'three-unique';
      for (final op in <Future<Object?> Function()>[
        () => qClient.construct('CONSTRUCT WHERE {}'),
        () => qClient.describe('DESCRIBE <https://example.org/s>'),
        () => qClient.query('CONSTRUCT WHERE {}'),
      ]) {
        await expectLater(
          op(),
          throwsA(
            isA<SparqlQuotaException>()
                .having((e) => e.limitName, 'limitName', 'maxGraphTriples')
                .having((e) => e.maxAllowed, 'maxAllowed', 2)
                .having((e) => e.observed, 'observed', 3),
          ),
        );
      }
    });

    test('detects 200 OK Content-Length premature EOF and overrun on VM across .srj and Turtle while bypassing Content-Encoding: gzip', () async {
      var mode = 'srj-shortfall';
      final srjBytes = utf8.encode(_kSampleAskSrj);
      final turtleBytes = utf8.encode(
        '<https://example.org/s> <https://example.org/p> "ok" .\n',
      );
      final mock = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        switch (mode) {
          case 'srj-shortfall':
            return http.StreamedResponse(
              Stream<List<int>>.value(srjBytes),
              200,
              headers: <String, String>{
                'content-type': 'application/sparql-results+json',
                'content-length': '${srjBytes.length + 16}',
              },
            );
          case 'srj-overrun':
            return http.StreamedResponse(
              Stream<List<int>>.value(srjBytes),
              200,
              headers: const <String, String>{
                'content-type': 'application/sparql-results+json',
                'content-length': '4',
              },
            );
          case 'srj-gzip':
            return http.StreamedResponse(
              Stream<List<int>>.value(srjBytes),
              200,
              headers: const <String, String>{
                'content-type': 'application/sparql-results+json',
                'content-encoding': 'gzip',
                'content-length': '8',
              },
            );
          case 'ttl-shortfall':
            return http.StreamedResponse(
              Stream<List<int>>.value(turtleBytes),
              200,
              headers: <String, String>{
                'content-type': 'text/turtle',
                'content-length': '${turtleBytes.length + 20}',
              },
            );
          case 'ttl-overrun':
            return http.StreamedResponse(
              Stream<List<int>>.value(turtleBytes),
              200,
              headers: const <String, String>{
                'content-type': 'text/turtle',
                'content-length': '6',
              },
            );
          default:
            return http.StreamedResponse(
              Stream<List<int>>.value(turtleBytes),
              200,
              headers: const <String, String>{
                'content-type': 'text/turtle',
                'content-encoding': 'gzip',
                'content-length': '10',
              },
            );
        }
      });

      final client = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: mock,
      );
      addTearDown(client.close);

      await expectLater(
        client.ask('ASK {}'),
        throwsA(isA<SparqlTransportException>()),
      );

      mode = 'srj-overrun';
      await expectLater(
        client.ask('ASK {}'),
        throwsA(isA<SparqlFormatException>()),
      );

      mode = 'srj-gzip';
      expect(await client.ask('ASK {}'), isTrue);

      mode = 'ttl-shortfall';
      await expectLater(
        client.construct('CONSTRUCT WHERE {}'),
        throwsA(isA<SparqlTransportException>()),
      );

      mode = 'ttl-overrun';
      await expectLater(
        client.construct('CONSTRUCT WHERE {}'),
        throwsA(isA<SparqlFormatException>()),
      );

      mode = 'ttl-gzip';
      expect((await client.construct('CONSTRUCT WHERE {}')).length, 1);
    }, testOn: 'vm');

    test('decodes Browser CORS compressed 200 OK .srj and Turtle responses where Content-Length is smaller than decompressed bytes without Content-Encoding', () async {
      var mode = 'srj';
      final srjBytes = utf8.encode(_kSampleSelectSrj);
      final turtleBytes = utf8.encode(
        '<https://example.org/s> <https://example.org/p> "browser-cors-ok" .\n',
      );
      final mock = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        if (mode == 'srj') {
          return http.StreamedResponse(
            Stream<List<int>>.value(srjBytes),
            200,
            headers: const <String, String>{
              'content-type': 'application/sparql-results+json',
              'content-length': '12',
            },
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(turtleBytes),
          200,
          headers: const <String, String>{
            'content-type': 'text/turtle',
            'content-length': '12',
          },
        );
      });
      final client = SparqlQueryHttpClient(
        endpointIri: Iri.parse('https://example.org/sparql'),
        httpClient: mock,
      );
      addTearDown(client.close);

      final sel = await client.select('SELECT ?s WHERE {}');
      expect(sel.length, 1);

      mode = 'ttl';
      final g = await client.construct('CONSTRUCT WHERE {}');
      expect(g.length, 1);
    }, testOn: 'browser');
  });
}
