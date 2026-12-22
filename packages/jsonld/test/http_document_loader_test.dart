import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jsonld/http_loader.dart';
import 'package:jsonld/jsonld.dart';
import 'package:jsonld/src/json/json_parser.dart' show parseJsonStringSlice;
import 'package:rdf_dart/rdf_dart.dart' show Iri;
import 'package:test/test.dart';

import 'w3c_fixtures.dart';
import 'w3c_jsonld_comparator.dart';

final class _StreamedResponseWithUrl extends http.StreamedResponse
    implements http.BaseResponseWithUrl {
  @override
  final Uri url;

  _StreamedResponseWithUrl(
    super.stream,
    super.statusCode, {
    required this.url,
    super.headers,
  });
}

final class _CustomUrlClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;
  bool wasClosed = false;

  _CustomUrlClient(this._handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);

  @override
  void close() {
    wasClosed = true;
    super.close();
  }
}

void main() {
  group('HttpDocumentLoader W3C remote-doc conformance (15 non-HTML scenarios)', () {
    Future<void> verifyPositiveRemoteDoc({
      required String inputSuffix,
      required String expectSuffix,
      String? contentType,
      int? redirectStatus,
      String? redirectToSuffix,
      List<String> linkHeaders = const <String>[],
    }) async {
      const basePrefix = 'https://w3c.github.io/json-ld-api/tests/';
      final inputIri = Iri.parse('$basePrefix$inputSuffix');
      final redirectTarget = redirectToSuffix == null
          ? null
          : '$basePrefix$redirectToSuffix';

      final client = MockClient((request) async {
        final reqUrl = request.url.toString();
        if (redirectStatus != null && reqUrl == inputIri.value) {
          return http.Response(
            '',
            redirectStatus,
            headers: <String, String>{'Location': redirectTarget!},
          );
        }
        final fixtureBody = w3cJsonLdFixtures[reqUrl];
        if (fixtureBody == null) {
          return http.Response('Not found', 404);
        }
        final String effectiveCt;
        if (contentType != null && reqUrl == inputIri.value) {
          effectiveCt = contentType;
        } else if (reqUrl.endsWith('.jsonld')) {
          effectiveCt = 'application/ld+json';
        } else if (reqUrl.endsWith('.json')) {
          effectiveCt = 'application/json';
        } else if (reqUrl.endsWith('.html')) {
          effectiveCt = 'text/html';
        } else {
          effectiveCt = 'application/octet-stream';
        }

        final headers = <String, String>{'Content-Type': effectiveCt};
        if (linkHeaders.isNotEmpty && reqUrl == inputIri.value) {
          headers['Link'] = linkHeaders.join(', ');
        }
        return http.Response.bytes(
          utf8.encode(fixtureBody),
          200,
          headers: headers,
        );
      });

      final loader = HttpDocumentLoader(httpClient: client);
      final actual = await expandAsync(
        JsonLdInput.iri(inputIri),
        documentLoader: loader.call,
      );
      final expected = parseJsonStringSlice(
        w3cJsonLdFixtures['$basePrefix$expectSuffix']!,
        allowNoncharacters: true,
      );
      expect(jsonLdEquals(actual, expected, ordered: false), isTrue);
    }

    test(
      'passes positive remote-doc scenarios (#t0001..#tla04) and 302/308 hops',
      () async {
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/0001-in.jsonld',
          expectSuffix: 'remote-doc/0001-out.jsonld',
        );
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/0002-in.json',
          expectSuffix: 'remote-doc/0002-out.jsonld',
        );
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/0003-in.jldt',
          expectSuffix: 'remote-doc/0003-out.jsonld',
          contentType: 'application/jldTest+json',
        );
        for (final code in <int>[301, 302, 303, 307, 308]) {
          await verifyPositiveRemoteDoc(
            inputSuffix: 'remote-doc/0005-in.jsonld',
            expectSuffix: 'remote-doc/0001-out.jsonld',
            redirectStatus: code,
            redirectToSuffix: 'remote-doc/0001-in.jsonld',
          );
        }
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/0009-in.jsonld',
          expectSuffix: 'remote-doc/0009-out.jsonld',
          linkHeaders: <String>[
            '<0009-context.jsonld>; rel="http://www.w3.org/ns/json-ld#context"',
          ],
        );
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/0010-in.json',
          expectSuffix: 'remote-doc/0010-out.jsonld',
          linkHeaders: <String>[
            '<0010-context.jsonld>; rel="http://www.w3.org/ns/json-ld#context"',
          ],
        );
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/0011-in.jldt',
          expectSuffix: 'remote-doc/0011-out.jsonld',
          contentType: 'application/jldTest+json',
          linkHeaders: <String>[
            '<0011-context.jsonld>; rel="http://www.w3.org/ns/json-ld#context"',
          ],
        );
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/la01-in.html',
          expectSuffix: 'remote-doc/la01-out.jsonld',
          linkHeaders: <String>[
            '<la01-alternate.jsonld>; rel="alternate"; type="application/ld+json"',
          ],
        );
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/la03-in.json',
          expectSuffix: 'remote-doc/la03-out.jsonld',
          linkHeaders: <String>[
            '<la03-alternate.json>; rel="alternate"; type="application/json"',
          ],
        );
        await verifyPositiveRemoteDoc(
          inputSuffix: 'remote-doc/la04-in.json',
          expectSuffix: 'remote-doc/la04-out.jsonld',
          linkHeaders: <String>[
            '<la04-alternate.jsonld>; rel="alternate"; type="application/ld+json"',
          ],
        );
      },
    );

    test('enforces negative remote-doc scenarios (#t0004 pre-stream cancel, #t0008 404, #t0012 multipleContextLinkHeaders, and 500)', () async {
      // #t0004: non-JSON response cancels stream immediately before reading body!
      var pulledBodyChunks = 0;
      final nonJsonStreamClient = MockClient.streaming((request, body) async {
        final stream = Stream<List<int>>.multi((controller) {
          controller.onListen = () {
            // Only emit after microtask if uncancelled; track pulls:
            scheduleMicrotask(() {
              if (!controller.isClosed) {
                pulledBodyChunks++;
                controller.add(utf8.encode('NOT JSON AT ALL'));
                controller.close();
              }
            });
          };
        });
        return http.StreamedResponse(
          stream,
          200,
          headers: <String, String>{'Content-Type': 'application/jldTest'},
        );
      });
      final loader0004 = HttpDocumentLoader(httpClient: nonJsonStreamClient);
      await expectLater(
        () => expandAsync(
          JsonLdInput.iri(
            Iri.parse(
              'https://w3c.github.io/json-ld-api/tests/remote-doc/0004-in.jldte',
            ),
          ),
          documentLoader: loader0004.call,
        ),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingDocumentFailed,
          ),
        ),
      );
      expect(pulledBodyChunks, 0);

      // #t0008 (404) and 500 preserve httpStatusCode:
      for (final status in <int>[404, 500]) {
        final statusClient = MockClient(
          (_) async => http.Response('err', status),
        );
        final statusLoader = HttpDocumentLoader(httpClient: statusClient);
        await expectLater(
          () => expandAsync(
            JsonLdInput.iri(Iri.parse('https://example.org/missing.jsonld')),
            documentLoader: statusLoader.call,
          ),
          throwsA(
            isA<JsonLdProcessingException>()
                .having(
                  (e) => e.code,
                  'code',
                  JsonLdErrorCode.loadingDocumentFailed,
                )
                .having((e) => e.httpStatusCode, 'httpStatusCode', status),
          ),
        );
      }

      // #t0012: comma-coalesced multiple #context Link headers -> multipleContextLinkHeaders (Errata 5768 guard):
      final multiCtxClient = MockClient(
        (_) async => http.Response(
          '{"name": "Ada"}',
          200,
          headers: <String, String>{
            'Content-Type': 'application/json',
            'Link':
                '<0012-context1.jsonld>; rel="http://www.w3.org/ns/json-ld#context", '
                '<0012-context2.jsonld>; rel="HTTP://WWW.W3.ORG/NS/JSON-LD#CONTEXT"',
          },
        ),
      );
      final loader0012 = HttpDocumentLoader(httpClient: multiCtxClient);
      await expectLater(
        () => expandAsync(
          JsonLdInput.iri(
            Iri.parse(
              'https://w3c.github.io/json-ld-api/tests/remote-doc/0012-in.json',
            ),
          ),
          documentLoader: loader0012.call,
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having(
                (e) => e.code,
                'code',
                JsonLdErrorCode.multipleContextLinkHeaders,
              )
              .having((e) => e.httpStatusCode, 'httpStatusCode', 200),
        ),
      );
    });
  });

  group('HttpDocumentLoader Accept negotiation, User-Agent validation & mixed-case headers', () {
    test('formats deduplicated Accept headers, rejects malformed profiles, and validates constructor parameters', () async {
      expect(
        () => HttpDocumentLoader(timeout: Duration.zero),
        throwsRangeError,
      );
      expect(
        () => HttpDocumentLoader(timeout: const Duration(milliseconds: -1)),
        throwsRangeError,
      );
      expect(() => HttpDocumentLoader(maxResponseBytes: 0), throwsRangeError);
      expect(() => HttpDocumentLoader(maxRedirects: -1), throwsRangeError);
      for (final badUa in <String>[
        '',
        ' leading',
        'trailing ',
        '\tleading',
        'trailing\t',
        'bad\r\nheader',
        'non-ascii-é',
      ]) {
        expect(() => HttpDocumentLoader(userAgent: badUa), throwsArgumentError);
      }

      late Map<String, String> seenHeaders;
      final client = MockClient((req) async {
        seenHeaders = req.headers;
        return http.Response(
          '{"@id":"https://example.org/n"}',
          200,
          headers: <String, String>{
            'Content-Type':
                'Application/LD+JSON; profile="https://example.org/p1"',
          },
        );
      });

      final defaultLoader = HttpDocumentLoader(httpClient: client);
      final doc1 = await defaultLoader(Iri.parse('https://example.org/a'));
      expect(
        seenHeaders['Accept'],
        'application/ld+json, application/json;q=0.9, */*;q=0.1',
      );
      expect(seenHeaders.containsKey('User-Agent'), isFalse);
      expect(doc1.profile, 'https://example.org/p1');

      final uaLoader = HttpDocumentLoader(
        httpClient: client,
        userAgent: 'egm-jsonld/0.2.0 (+https://example.org)',
      );
      await uaLoader(
        Iri.parse('https://example.org/a'),
        options: const LoadDocumentOptions(
          profile: 'http://www.w3.org/ns/json-ld#context',
          requestProfiles: <String>[
            'http://www.w3.org/ns/json-ld#context',
            'https://example.org/custom',
          ],
        ),
      );
      expect(
        seenHeaders['Accept'],
        'application/ld+json;profile="http://www.w3.org/ns/json-ld#context", '
        'application/ld+json;profile="https://example.org/custom", '
        'application/ld+json;q=0.95, application/json;q=0.9, */*;q=0.1',
      );
      expect(
        seenHeaders['User-Agent'],
        'egm-jsonld/0.2.0 (+https://example.org)',
      );

      for (final badProfile in <String>[
        '',
        'has space',
        'has"quote',
        r'has\backslash',
        'ctl\nchar',
        'unicode-é',
      ]) {
        await expectLater(
          () => defaultLoader(
            Iri.parse('https://example.org/a'),
            options: LoadDocumentOptions(profile: badProfile),
          ),
          throwsA(
            isA<JsonLdProcessingException>().having(
              (e) => e.code,
              'code',
              JsonLdErrorCode.loadingDocumentFailed,
            ),
          ),
        );
      }
    });
  });

  group('RFC 8288 Link grammar, #fragment handling & BaseResponseWithUrl', () {
    test('handles comma-bearing <tag:...>, quoted commas, malformed segment recovery, first-param-wins, anchor matching & #fragment rules', () async {
      final client = _CustomUrlClient((req) async {
        final path = req.url.path;
        if (path == '/tag-ctx.json') {
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode('{"a": 1}')),
            200,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Link':
                  ', , malformed-junk; foo="x, y", '
                  '<bad> extra, '
                  '<other.jsonld>; rel="stylesheet"; rel="http://www.w3.org/ns/json-ld#context", '
                  '<ignored.jsonld>; rel="http://www.w3.org/ns/json-ld#context"; anchor="/different", '
                  '<tag:example,2026:ctx#frag1>; title="a, b"; rel="http://www.w3.org/ns/json-ld#context"; rel="ignored"',
            },
          );
        }
        if (path == '/caf%C3%A9/doc.json') {
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode('{"a": 1}')),
            200,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Link':
                  '</caf%C3%A9/ctx.jsonld#v2>; '
                  'rel="http://www.w3.org/ns/json-ld#context"; '
                  'anchor="https://example.org/caf%C3%A9/doc.json#section"',
            },
          );
        }
        if (path == '/first-type.html') {
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode('<html/>')),
            200,
            headers: <String, String>{
              'Content-Type': 'text/html',
              // First `type` is `text/plain`, so second `type="application/ld+json"` must be ignored:
              'Link': '<alt.jsonld>; rel="alternate"; type="text/plain"; type="application/ld+json"',
            },
          );
        }
        if (path == '/frag-cycle') {
          return http.StreamedResponse(
            Stream<List<int>>.value(const <int>[]),
            302,
            headers: <String, String>{
              'Location': 'https://example.org/frag-cycle#2',
            },
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode('{}')),
          404,
        );
      });

      final loader = HttpDocumentLoader(httpClient: client);

      // Comma-bearing `<tag:example,2026:ctx#frag1>` + `#fragment` preserved on `contextUrl`,
      // while `#fragment` on request URL is stripped from `documentUrl`:
      final tagDoc = await loader(
        Iri.parse('https://example.org/tag-ctx.json#me'),
      );
      expect(tagDoc.documentUrl, Iri.parse('https://example.org/tag-ctx.json'));
      expect(tagDoc.contextUrl, Iri.parse('tag:example,2026:ctx#frag1'));

      // Non-ASCII `currentUrl` matches RFC 8288 §6 ASCII-encoded `anchor` and decodes `%C3%A9` in `<href>`:
      final cafeDoc = await loader(
        Iri.parse('https://example.org/café/doc.json'),
      );
      expect(
        cafeDoc.documentUrl,
        Iri.parse('https://example.org/café/doc.json'),
      );
      expect(
        cafeDoc.contextUrl,
        Iri.parse('https://example.org/café/ctx.jsonld#v2'),
      );

      // First-param-wins on `type` rejects `type="text/plain"; type="application/ld+json"`:
      await expectLater(
        () => loader(Iri.parse('https://example.org/first-type.html')),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingDocumentFailed,
          ),
        ),
      );

      // Fragment-only self-redirect `a#1 -> a#2` is caught as a redirect cycle:
      await expectLater(
        () => loader(Iri.parse('https://example.org/frag-cycle#1')),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingDocumentFailed,
          ),
        ),
      );

      // Link header caps (> 64 KiB and > 256 link-values), malformed matched <href> vs ignored unmatched <href>,
      // and mixed-case header keys (`lOcAtIoN`, `cOnTeNt-TyPe`, `lInK`, `cOnTeNt-LeNgTh`, `cOnTeNt-EnCoDiNg`):
      final edgeClient = _CustomUrlClient((req) async {
        switch (req.url.path) {
          case '/64k-links':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{}')),
              200,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'lInK': '<https://example.org/${'a' * 66000}>; rel="preload"',
              },
            );
          case '/257-links':
            final many = List<String>.generate(
              257,
              (i) => '<https://example.org/$i>; rel="preload"',
            ).join(', ');
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{}')),
              200,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'Link': many,
              },
            );
          case '/bad-matched-href':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{}')),
              200,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'Link': '<http://[::invalid>; rel="http://www.w3.org/ns/json-ld#context"',
              },
            );
          case '/mixed-case-start':
            return http.StreamedResponse(
              Stream<List<int>>.value(const <int>[]),
              302,
              headers: <String, String>{'lOcAtIoN': '/mixed-case-end'},
            );
          case '/mixed-case-end':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{"ok":1}')),
              200,
              headers: <String, String>{
                'cOnTeNt-TyPe': 'application/json',
                'cOnTeNt-EnCoDiNg': 'GZIP',
                'cOnTeNt-LeNgTh': '2',
                'lInK':
                    '<http://[::invalid>; rel="preload", '
                    '<https://example.org/ctx.jsonld>; rel="http://www.w3.org/ns/json-ld#context"',
              },
            );
          default:
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{}')),
              404,
            );
        }
      });
      final edgeLoader = HttpDocumentLoader(httpClient: edgeClient);
      for (final failPath in <String>[
        '/64k-links',
        '/257-links',
        '/bad-matched-href',
      ]) {
        await expectLater(
          () => edgeLoader(Iri.parse('https://example.org$failPath')),
          throwsA(
            isA<JsonLdProcessingException>().having(
              (e) => e.code,
              'code',
              JsonLdErrorCode.loadingDocumentFailed,
            ),
          ),
        );
      }
      final mixedDoc = await edgeLoader(
        Iri.parse('https://example.org/mixed-case-start'),
      );
      expect(
        mixedDoc.documentUrl,
        Iri.parse('https://example.org/mixed-case-end'),
      );
      expect(mixedDoc.contextUrl, Iri.parse('https://example.org/ctx.jsonld'));
    });

    test('preserves WHATWG-wire-equivalent BaseResponseWithUrl IRIs at maxRedirects: 0 and enforces policy/budget on redirected BaseResponseWithUrl', () async {
      Uri? nextReportedUrl;
      final client = _CustomUrlClient((req) async {
        return _StreamedResponseWithUrl(
          Stream<List<int>>.value(utf8.encode('{"@context":{}}')),
          200,
          url: nextReportedUrl!,
          headers: <String, String>{'Content-Type': 'application/ld+json'},
        );
      });

      final zeroHopLoader = HttpDocumentLoader(
        httpClient: client,
        maxRedirects: 0,
      );

      // 1. Authority-only `https://schema.org` vs `https://schema.org/` under maxRedirects: 0:
      nextReportedUrl = Uri.parse('https://schema.org/');
      final schemaDoc = await zeroHopLoader(Iri.parse('https://schema.org'));
      expect(schemaDoc.documentUrl, Iri.parse('https://schema.org'));

      // 2. Unicode IRI + dot segments + `'` vs `%27` in query preserved verbatim:
      nextReportedUrl = Uri.parse(
        'https://example.org/caf%c3%a9/b/ctx.jsonld?q=%27ok%27',
      );
      final unicodeDoc = await zeroHopLoader(
        Iri.parse("https://example.org/café/a/../b/ctx.jsonld?q='ok'#frag"),
      );
      expect(
        unicodeDoc.documentUrl,
        Iri.parse("https://example.org/café/a/../b/ctx.jsonld?q='ok'"),
      );

      // 3. ServiceWorker empty `response.url` preserved verbatim:
      nextReportedUrl = Uri.parse('');
      final swDoc = await zeroHopLoader(
        Iri.parse('https://example.org/sw.jsonld'),
      );
      expect(swDoc.documentUrl, Iri.parse('https://example.org/sw.jsonld'));

      // 4. Actual redirect under `maxRedirects: 0` fails hop budget:
      nextReportedUrl = Uri.parse('https://cdn.example.org/ctx.jsonld');
      await expectLater(
        () => zeroHopLoader(Iri.parse('https://example.org/start.jsonld')),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingDocumentFailed,
          ),
        ),
      );

      // 5. Actual redirect under `maxRedirects: 2` decodes `%HH` to Unicode Iri and strips `#fragment`,
      // while blocking `https -> http` downgrades and private-network redirects:
      final redirectLoader = HttpDocumentLoader(
        httpClient: client,
        maxRedirects: 2,
        allowInsecureHttp: true,
      );
      nextReportedUrl = Uri.parse(
        'https://cdn.example.org/caf%C3%A9/final.jsonld#sec',
      );
      final redirectedDoc = await redirectLoader(
        Iri.parse('https://example.org/start.jsonld'),
      );
      expect(
        redirectedDoc.documentUrl,
        Iri.parse('https://cdn.example.org/café/final.jsonld'),
      );

      // Downgrade `https -> http` rejected even when `allowInsecureHttp: true`:
      nextReportedUrl = Uri.parse('http://cdn.example.org/final.jsonld');
      await expectLater(
        () => redirectLoader(Iri.parse('https://example.org/start.jsonld')),
        throwsA(
          isA<JsonLdProcessingException>()
              .having(
                (e) => e.code,
                'code',
                JsonLdErrorCode.loadingDocumentFailed,
              )
              .having(
                (e) => e.message,
                'names allowInsecureHttp',
                contains('allowInsecureHttp'),
              ),
        ),
      );

      // Redirect to private network rejected:
      nextReportedUrl = Uri.parse('https://127.0.0.1/secret.jsonld');
      await expectLater(
        () => redirectLoader(Iri.parse('https://example.org/start.jsonld')),
        throwsA(
          isA<JsonLdProcessingException>()
              .having(
                (e) => e.code,
                'code',
                JsonLdErrorCode.loadingDocumentFailed,
              )
              .having(
                (e) => e.message,
                'names allowPrivateNetworkLiterals',
                contains('allowPrivateNetworkLiterals'),
              ),
        ),
      );
    });
  });

  group('Outbound URL security policy, SSRF host/IP canonicalization & IDN barriers', () {
    test('blocks userInfo, http downgrades, private/special IPv4/IPv6/numeric literals, and translates Iri.toUri UnsupportedError', () async {
      var networkHits = 0;
      final client = MockClient((req) async {
        networkHits++;
        return http.Response(
          '{"@context": {}}',
          200,
          headers: <String, String>{'Content-Type': 'application/ld+json'},
        );
      });

      final loader = HttpDocumentLoader(httpClient: client);

      final blockedUrls = <String>[
        'http://example.org/ctx.jsonld',
        'ftp://example.org/ctx.jsonld',
        'https://@example.org/ctx.jsonld',
        'https://user:pass@example.org/ctx.jsonld',
        'https://169.254.169.%32%35%34/latest/meta-data/',
        'https://%6c%6f%63%61%6c%68%6f%73%74/ctx',
        'https://0177.0.0.1/ctx',
        'https://012.0.0.1/ctx',
        'https://./ctx',
        'https://0.0.0.0/ctx',
        'https://127.0.0.1/ctx',
        'https://10.0.0.1/ctx',
        'https://100.64.0.1/ctx',
        'https://172.16.0.1/ctx',
        'https://192.168.1.1/ctx',
        'https://169.254.169.254/ctx',
        'https://192.0.2.1/ctx',
        'https://198.18.0.1/ctx',
        'https://198.51.100.1/ctx',
        'https://203.0.113.1/ctx',
        'https://224.0.0.1/ctx',
        'https://255.255.255.255/ctx',
        'https://localhost/ctx',
        'https://localhost./ctx',
        'https://api.localhost/ctx',
        'https://2130706433/ctx',
        'https://0x7f.1/ctx',
        'https://127.1/ctx',
        'https://[::]/ctx',
        'https://[::1]/ctx',
        'https://[::ffff:169.254.169.254]/ctx',
        'https://[::ffff:0:169.254.169.254]/ctx',
        'https://[64:ff9b::169.254.169.254]/ctx',
        'https://[64:ff9b:1::a9fe:a9fe]/ctx',
        'https://[64:ff9b:1:a9fe:00a9:fe00:0101:0101]/ctx',
        'https://[2002:a9fe:a9fe::1]/ctx',
        'https://[2001:0000:0808:0808:0000:0000:80ff:fffe]/ctx',
        'https://[100::1]/ctx',
        'https://[2001:2::1]/ctx',
        'https://[2001:db8::1]/ctx',
        'https://[fd00::1]/ctx',
        'https://[fe80::1]/ctx',
        'https://[ff02::1]/ctx',
        // IDN host and out-of-range port trigger `Iri.toUri()` `UnsupportedError`,
        // which must be translated into `JsonLdProcessingException(loadingDocumentFailed)`:
        'https://bücher.example/ctx.jsonld',
        'https://example.org:99999/ctx.jsonld',
      ];

      for (final raw in blockedUrls) {
        await expectLater(
          () => loader(Iri.parse(raw)),
          throwsA(
            isA<JsonLdProcessingException>().having(
              (e) => e.code,
              'code',
              JsonLdErrorCode.loadingDocumentFailed,
            ),
          ),
          reason: 'Expected URL to fail policy/URI validation: $raw',
        );
      }
      expect(networkHits, 0);

      // Unconditional scheme and `%`-host checks still reject when both policy
      // toggles are enabled, without blaming `allowInsecureHttp` or
      // `allowPrivateNetworkLiterals`:
      final permissiveLoader = HttpDocumentLoader(
        httpClient: client,
        allowInsecureHttp: true,
        allowPrivateNetworkLiterals: true,
      );
      await expectLater(
        () => permissiveLoader(Iri.parse('ftp://example.org/ctx.jsonld')),
        throwsA(
          isA<JsonLdProcessingException>()
              .having(
                (e) => e.code,
                'code',
                JsonLdErrorCode.loadingDocumentFailed,
              )
              .having(
                (e) => e.message,
                'no misleading allowInsecureHttp hint',
                isNot(contains('allowInsecureHttp')),
              ),
        ),
      );
      await expectLater(
        () => permissiveLoader(
          Iri.parse('https://169.254.169.%32%35%34/latest/meta-data/'),
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having(
                (e) => e.code,
                'code',
                JsonLdErrorCode.loadingDocumentFailed,
              )
              .having(
                (e) => e.message,
                'no misleading allowPrivateNetworkLiterals hint',
                isNot(contains('allowPrivateNetworkLiterals')),
              ),
        ),
      );
      expect(networkHits, 0);

      // Public IPv4 and public IPv6 literals are permitted, while custom `allowUrl` can block:
      final allowDoc1 = await loader(
        Iri.parse('https://93.184.216.34/ctx.jsonld'),
      );
      expect(
        allowDoc1.documentUrl,
        Iri.parse('https://93.184.216.34/ctx.jsonld'),
      );
      final allowDoc2 = await loader(
        Iri.parse('https://[2606:2800:220:1:248:1893:25c8:1946]/ctx.jsonld'),
      );
      expect(
        allowDoc2.documentUrl,
        Iri.parse('https://[2606:2800:220:1:248:1893:25c8:1946]/ctx.jsonld'),
      );

      final customPolicyLoader = HttpDocumentLoader(
        httpClient: client,
        allowUrl: (url) => url.host == 'trusted.example',
      );
      await expectLater(
        () => customPolicyLoader(Iri.parse('https://untrusted.example/ctx')),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.message,
            'names allowUrl',
            contains('allowUrl'),
          ),
        ),
      );

      // W3C §4.2 Step 21.3 barrier: an IDN remote context inside a term's scoped
      // `@context` translates `UnsupportedError` -> `loadingDocumentFailed` ->
      // `loadingRemoteContextFailed` -> `invalidScopedContext`!
      const scopedIdnDoc = '''
      {
        "@context": {
          "@version": 1.1,
          "term": {
            "@id": "https://example.org/term",
            "@context": "https://bücher.example/scoped.jsonld"
          }
        },
        "term": "val"
      }
      ''';
      await expectLater(
        () => expandAsync(
          const JsonLdInput.json(scopedIdnDoc),
          documentLoader: loader.call,
        ),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.invalidScopedContext,
          ),
        ),
      );
    });
  });

  group('Content-Length clamping, Content-Encoding, streaming quotas, timeouts, close() & redaction', () {
    test('enforces clamped Content-Length, gzip tolerance, streaming maxResponseBytes, timeout, close() StateError, and secret scrubbing', () async {
      final client = _CustomUrlClient((req) async {
        switch (req.url.path) {
          case '/folded-ok':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{"ok":true}')),
              200,
              headers: <String, String>{
                'Content-Type': 'application/ld+json',
                'Content-Length': '011, 11',
              },
            );
          case '/folded-conflict':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{"ok":true}')),
              200,
              headers: <String, String>{
                'Content-Type': 'application/ld+json',
                'Content-Length': '11, 99',
              },
            );
          case '/gzip-mismatch':
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode('{"decompressed":"much-longer-than-wire-5"}'),
              ),
              200,
              headers: <String, String>{
                'Content-Type': 'application/ld+json',
                'Content-Encoding': 'identity, gzip',
                'Content-Length': '5',
              },
            );
          case '/huge-20digit':
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{}')),
              200,
              headers: <String, String>{
                'Content-Type': 'application/ld+json',
                'Content-Length': '99999999999999999999999',
              },
            );
          case '/mid-stream-overflow':
            return http.StreamedResponse(
              Stream<List<int>>.fromIterable(<List<int>>[
                List<int>.filled(32, 0x20),
                List<int>.filled(64, 0x20),
              ]),
              200,
              headers: <String, String>{'Content-Type': 'application/ld+json'},
            );
          case '/stalled':
            final never = Completer<List<int>>();
            return http.StreamedResponse(
              never.future.asStream(),
              200,
              headers: <String, String>{'Content-Type': 'application/ld+json'},
            );
          case '/secret-err':
            throw http.ClientException(
              'Upstream proxy failed for https://u:SECRET_PW@example.org/p?api_key=TOP_SECRET_1#FRAG_SEC',
              Uri.parse(
                'https://u:URI_PW@example.org/p?api_key=URI_SECRET_2#URI_FRAG',
              ),
            );
          default:
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('{}')),
              200,
              headers: <String, String>{'Content-Type': 'application/ld+json'},
            );
        }
      });

      final loader = HttpDocumentLoader(
        httpClient: client,
        maxResponseBytes: 64,
        timeout: const Duration(milliseconds: 60),
      );
      expect(loader.closeInnerClient, isFalse);

      // Comma-folded matching `011, 11` succeeds:
      final okDoc = await loader(Iri.parse('https://example.org/folded-ok'));
      expect(okDoc.contentType, 'application/ld+json');

      // Conflicting `11, 99` fails with `loadingDocumentFailed`:
      await expectLater(
        () => loader(Iri.parse('https://example.org/folded-conflict')),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingDocumentFailed,
          ),
        ),
      );

      // `Content-Encoding: identity, gzip` tolerates wire vs decompressed length difference:
      final gzipDoc = await loader(
        Iri.parse('https://example.org/gzip-mismatch'),
      );
      expect(gzipDoc.contentType, 'application/ld+json');

      // 20+-digit `Content-Length` throws `JsonLdQuotaException(maxInputBytes)` without 64-bit wraparound:
      await expectLater(
        () => loader(Iri.parse('https://example.org/huge-20digit')),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxInputBytes,
          ),
        ),
      );

      // With `maxResponseBytes: null`, 20+-digit `Content-Length` fails with `loadingDocumentFailed`:
      final uncappedBytesLoader = HttpDocumentLoader(
        httpClient: client,
        maxResponseBytes: null,
      );
      await expectLater(
        () =>
            uncappedBytesLoader(Iri.parse('https://example.org/huge-20digit')),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingDocumentFailed,
          ),
        ),
      );

      // Mid-stream overflow throws `JsonLdQuotaException(maxInputBytes)`:
      await expectLater(
        () => loader(Iri.parse('https://example.org/mid-stream-overflow')),
        throwsA(
          isA<JsonLdQuotaException>()
              .having((e) => e.quota, 'quota', JsonLdQuotaKind.maxInputBytes)
              .having((e) => e.maxAllowed, 'maxAllowed', 64)
              .having((e) => e.observed, 'observed', 96),
        ),
      );

      // End-to-end deadline aborts stalled body stream:
      await expectLater(
        () => loader(Iri.parse('https://example.org/stalled')),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingDocumentFailed,
          ),
        ),
      );

      // `http.ClientException` scrubs embedded URL secrets and ignores `.uri`:
      await expectLater(
        () => loader(
          Iri.parse('https://example.org/secret-err?token=CALLER_SECRET'),
        ),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.toString(),
            'scrubbed',
            allOf(
              isNot(contains('SECRET_PW')),
              isNot(contains('TOP_SECRET_1')),
              isNot(contains('FRAG_SEC')),
              isNot(contains('URI_PW')),
              isNot(contains('URI_SECRET_2')),
              isNot(contains('URI_FRAG')),
              isNot(contains('CALLER_SECRET')),
            ),
          ),
        ),
      );

      // `close()` with `closeInnerClient: false` leaves injected client open,
      // is idempotent, and throws unwrapped `StateError` even through `expandAsync`!
      loader.close();
      loader.close();
      expect(client.wasClosed, isFalse);
      await expectLater(
        () => expandAsync(
          JsonLdInput.iri(Iri.parse('https://example.org/folded-ok')),
          documentLoader: loader.call,
        ),
        throwsStateError,
      );

      final ownedClientLoader = HttpDocumentLoader(
        httpClient: client,
        closeInnerClient: true,
      );
      expect(ownedClientLoader.closeInnerClient, isTrue);
      ownedClientLoader.close();
      expect(client.wasClosed, isTrue);
    });
  });
}
