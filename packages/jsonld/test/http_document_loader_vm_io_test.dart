@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:jsonld/http_loader.dart';
import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/rdf_dart.dart' show Iri;
import 'package:test/test.dart';

void main() {
  group('HttpDocumentLoader VM loopback HttpServer integration', () {
    late HttpServer server;
    late int port;
    var serverRequestCount = 0;
    var htmlStreamCompletedToEof = false;

    setUp(() async {
      serverRequestCount = 0;
      htmlStreamCompletedToEof = false;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;

      server.listen((HttpRequest req) async {
        serverRequestCount++;
        final path = req.uri.path;
        final res = req.response;

        switch (path) {
          case '/redirect-301':
            res.statusCode = 301;
            res.headers.set('Location', '/dir/target.jsonld');
            await res.close();
          case '/redirect-303':
            res.statusCode = 303;
            res.headers.set('Location', '/dir/target.jsonld#me');
            await res.close();
          case '/redirect-307':
            res.statusCode = 307;
            res.headers.set('Location', '/dir/target.jsonld');
            await res.close();
          case '/dir/target.jsonld':
            res.statusCode = 200;
            res.headers.set('Content-Type', 'application/ld+json');
            res.write(
              '{"@context":{"@vocab":"https://example.org/"},"@id":"rel-node","name":"Ada"}',
            );
            await res.close();
          case '/page.html':
            res.statusCode = 200;
            res.headers.set('Content-Type', 'text/html');
            res.headers.set(
              'Link',
              '</dir/target.jsonld>; rel="alternate"; type="application/ld+json"',
            );
            res.bufferOutput = false;
            res.add(utf8.encode('<html><body>initial chunk'));
            await res.flush();
            // Wait briefly; client should cancel before trailing body completes:
            await Future<void>.delayed(const Duration(milliseconds: 120));
            try {
              res.add(List<int>.filled(65536, 0x41));
              await res.flush();
              htmlStreamCompletedToEof = true;
              await res.close();
            } on Object {
              // Socket closed early by client cancellation.
            }
          case '/non-json.txt':
            res.statusCode = 200;
            res.headers.set('Content-Type', 'text/plain');
            res.bufferOutput = false;
            res.add(utf8.encode('plain text head'));
            await res.flush();
            await Future<void>.delayed(const Duration(milliseconds: 120));
            try {
              res.add(List<int>.filled(65536, 0x42));
              await res.close();
            } on Object {
              // Socket closed early by client cancellation.
            }
          case '/slow-hang':
            res.statusCode = 200;
            res.headers.set('Content-Type', 'application/ld+json');
            res.bufferOutput = false;
            res.add(utf8.encode('{"partial":'));
            await res.flush();
            await Future<void>.delayed(const Duration(seconds: 2));
            try {
              await res.close();
            } on Object {
              // Aborted by client deadline.
            }
          default:
            res.statusCode = 404;
            await res.close();
        }
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('blocks loopback HTTP by default when allowInsecureHttp or allowPrivateNetworkLiterals is false', () async {
      final defaultLoader = HttpDocumentLoader();
      final httpOnlyLoader = HttpDocumentLoader(allowInsecureHttp: true);
      final privateOnlyLoader = HttpDocumentLoader(
        allowPrivateNetworkLiterals: true,
      );
      try {
        final target = Iri.parse('http://127.0.0.1:$port/dir/target.jsonld');
        for (final l in <HttpDocumentLoader>[
          defaultLoader,
          httpOnlyLoader,
          privateOnlyLoader,
        ]) {
          await expectLater(
            () => l(target),
            throwsA(
              isA<JsonLdProcessingException>().having(
                (e) => e.code,
                'code',
                JsonLdErrorCode.loadingDocumentFailed,
              ),
            ),
          );
        }
        expect(serverRequestCount, 0);
      } finally {
        defaultLoader.close();
        httpOnlyLoader.close();
        privateOnlyLoader.close();
      }
    });

    test('follows live IOClient 301/303/307 redirects and HTML rel="alternate" while canceling unconsumed streams', () async {
      final loader = HttpDocumentLoader(
        allowInsecureHttp: true,
        allowPrivateNetworkLiterals: true,
      );
      try {
        for (final hopPath in <String>[
          '/redirect-301',
          '/redirect-303',
          '/redirect-307',
          '/page.html',
        ]) {
          final expanded = await expandAsync(
            JsonLdInput.iri(Iri.parse('http://127.0.0.1:$port$hopPath')),
            documentLoader: loader.call,
          );
          expect(expanded.single['@id'], 'http://127.0.0.1:$port/dir/rel-node');
        }
        expect(htmlStreamCompletedToEof, isFalse);

        // Non-JSON 200 OK without `rel="alternate"` aborts pre-stream:
        final sw = Stopwatch()..start();
        await expectLater(
          () => loader(Iri.parse('http://127.0.0.1:$port/non-json.txt')),
          throwsA(
            isA<JsonLdProcessingException>().having(
              (e) => e.code,
              'code',
              JsonLdErrorCode.loadingDocumentFailed,
            ),
          ),
        );
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(110));
      } finally {
        loader.close();
      }
    });

    test('detects premature-EOF Content-Length truncation and aborts real TCP sockets on timeout without unhandled Zone errors', () async {
      // Raw TCP server sending truncated HTTP/1.1 body (`Content-Length: 200`, 7 bytes sent):
      final rawServer = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => rawServer.close());
      rawServer.listen((Socket sock) async {
        // Drain request headers before writing response:
        late StreamSubscription<List<int>> sub;
        sub = sock.listen((_) async {
          await sub.cancel();
          sock.write(
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: application/ld+json\r\n'
            'Content-Length: 200\r\n'
            'Connection: close\r\n'
            '\r\n'
            '{"a":1}',
          );
          await sock.flush();
          await sock.close();
        });
      });

      final loader = HttpDocumentLoader(
        allowInsecureHttp: true,
        allowPrivateNetworkLiterals: true,
        timeout: const Duration(milliseconds: 90),
      );
      try {
        await expectLater(
          () => loader(
            Iri.parse('http://127.0.0.1:${rawServer.port}/truncated.jsonld'),
          ),
          throwsA(
            isA<JsonLdProcessingException>().having(
              (e) => e.code,
              'code',
              JsonLdErrorCode.loadingDocumentFailed,
            ),
          ),
        );

        final zoneErrors = <Object>[];
        await runZonedGuarded(
          () async {
            await expectLater(
              () => loader(Iri.parse('http://127.0.0.1:$port/slow-hang')),
              throwsA(
                isA<JsonLdProcessingException>().having(
                  (e) => e.code,
                  'code',
                  JsonLdErrorCode.loadingDocumentFailed,
                ),
              ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 40));
          },
          (error, _) {
            zoneErrors.add(error);
          },
        );
        expect(zoneErrors, isEmpty);
      } finally {
        loader.close();
      }
    });
  });
}
