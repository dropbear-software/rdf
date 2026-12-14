import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_client.dart';
import 'package:sparql/gsp_server.dart';
import 'package:test/test.dart';

Uint8List _crlfBytes(List<String> lines) =>
    Uint8List.fromList(utf8.encode(lines.join('\r\n')));

void main() {
  final exS = IriTerm.parse('https://example.org/s');
  final exP = IriTerm.parse('https://example.org/p');

  group('POST multipart/form-data Ingestion & Atomicity', () {
    test('merges multi-file .ttl + .nt parts with isolated _:b0 scopes, filename fallback, and store-root Location minting', () async {
      final storeIri = Iri.parse('https://public.example.org/rdf/store');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final handler = GspHttpHandler(store: store, storeIri: storeIri);

      const boundary = 'gc0p4Jq0M2Yt08jU534c0p';
      // Part 1: explicit text/turtle, relative `<>` and `_:b0`.
      // Part 2: application/octet-stream + filename="part2.nt" fallback, also `_:b0`.
      // Part 3: omitted Content-Type + name="part3.ttl" fallback (no filename).
      final multipartBody = _crlfBytes(<String>[
        'Optional RFC 2046 preamble text ignored before first boundary',
        '--$boundary',
        'Content-Disposition: form-data; name="p1"; filename="part1.ttl"',
        'Content-Type: text/turtle; charset=utf-8',
        '',
        '<> <https://example.org/p> _:b0 .',
        '_:b0 <https://example.org/p> "from-ttl" .',
        '--$boundary\t ',
        'Content-Disposition: form-data; name="p2"; filename="part2.nt"',
        'Content-Type: application/octet-stream',
        '',
        '_:b0 <https://example.org/p> "from-nt" .',
        '--$boundary',
        'Content-Disposition: form-data; name="part3.ttl"',
        '',
        '<#extra> <https://example.org/p> "from-name-ext" .',
        '--$boundary--  ',
        'Optional RFC 2046 epilogue ignored after close delimiter',
      ]);

      final res = await handler.handle(
        'POST',
        Uri.parse('http://127.0.0.1:8080/rdf/store'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=$boundary',
        },
        Stream<List<int>>.value(multipartBody),
      );
      expect(res.statusCode, 201);
      final loc = res.headers['location'];
      expect(loc, isNotNull);
      expect(loc, startsWith('https://public.example.org/rdf/store/'));

      final committed = (await store.get(
        GspGraphTarget.named(Iri.parse(loc!)),
      ))!;
      expect(committed.length, 4);

      final b1 = BlankNode('1');
      final b2 = BlankNode('2');
      final expected = Graph([
        Triple(IriTerm(storeIri), exP, b1),
        Triple(b1, exP, Literal.string('from-ttl')),
        Triple(b2, exP, Literal.string('from-nt')),
        Triple(
          IriTerm.parse('https://public.example.org/rdf/store#extra'),
          exP,
          Literal.string('from-name-ext'),
        ),
      ]);
      expect(areGraphsIsomorphic(committed, expected), isTrue);
    });

    test('enforces per-part RDF 1.2 version= pins and preserves target graph atomically on mid-multipart error', () async {
      final storeIri = Iri.parse('https://example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final handler = GspHttpHandler(store: store, storeIri: storeIri);

      final targetIri = Iri.parse('https://example.org/gsp/target');
      final initial = Graph([Triple(exS, exP, Literal.string('original'))]);
      await store.put(GspGraphTarget.named(targetIri), initial);

      const bnd = 'bnd123';
      // Valid mixed version=1.2 + version=1.1 parts:
      final validMixed = _crlfBytes(<String>[
        '--$bnd',
        'Content-Disposition: form-data; name="a.ttl"',
        'Content-Type: text/turtle; version=1.2',
        '',
        '<https://example.org/s> <https://example.org/p> <<( <https://example.org/s> <https://example.org/p> "q" )>> .',
        '--$bnd',
        'Content-Disposition: form-data; name="b.ttl"',
        'Content-Type: text/turtle; version=1.1',
        '',
        '<https://example.org/s> <https://example.org/p> "plain11" .',
        '--$bnd--',
        '',
      ]);
      final okRes = await handler.handle(
        'POST',
        Uri.parse('https://example.org/gsp/target'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=$bnd',
        },
        Stream<List<int>>.value(validMixed),
      );
      expect(okRes.statusCode, 204);
      expect((await store.get(GspGraphTarget.named(targetIri)))!.length, 3);

      // Part 2 pins version=1.1 while carrying RDF 1.2 triple term -> 400 & atomic rollback:
      final versionViolation = _crlfBytes(<String>[
        '--$bnd',
        'Content-Disposition: form-data; name="a.ttl"',
        'Content-Type: text/turtle',
        '',
        '<https://example.org/s> <https://example.org/p> "staged-but-aborted" .',
        '--$bnd',
        'Content-Disposition: form-data; name="b.ttl"',
        'Content-Type: text/turtle; version=1.1',
        '',
        '<https://example.org/s> <https://example.org/p> <<( <https://example.org/s> <https://example.org/p> "illegal" )>> .',
        '--$bnd--',
        '',
      ]);
      final vErrRes = await handler.handle(
        'POST',
        Uri.parse('https://example.org/gsp/target'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=$bnd',
        },
        Stream<List<int>>.value(versionViolation),
      );
      expect(vErrRes.statusCode, 400);
      expect((await store.get(GspGraphTarget.named(targetIri)))!.length, 3);

      // Part 3 contains Turtle syntax error -> 400 & target graph untouched:
      final syntaxFailure = _crlfBytes(<String>[
        '--$bnd',
        'Content-Disposition: form-data; name="1.ttl"',
        'Content-Type: text/turtle',
        '',
        '<https://example.org/s> <https://example.org/p> "uncommitted-1" .',
        '--$bnd',
        'Content-Disposition: form-data; name="2.nt"',
        'Content-Type: application/n-triples',
        '',
        '<https://example.org/s> <https://example.org/p> "uncommitted-2" .',
        '--$bnd',
        'Content-Disposition: form-data; name="3.ttl"',
        'Content-Type: text/turtle',
        '',
        r'<https://example.org/s> BROKEN TURTLE $$$',
        '--$bnd--',
        '',
      ]);
      final synRes = await handler.handle(
        'POST',
        Uri.parse('https://example.org/gsp/target'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=$bnd',
        },
        Stream<List<int>>.value(syntaxFailure),
      );
      expect(synRes.statusCode, 400);
      final intact = (await store.get(GspGraphTarget.named(targetIri)))!;
      expect(intact.length, 3);
      expect(
        intact.contains(Triple(exS, exP, Literal.string('uncommitted-1'))),
        isFalse,
      );
    });

    test('handles empty/comment-only POST as 204 No Content without minting Location and rejects malformed multipart framing', () async {
      final storeIri = Iri.parse('https://example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final handler = GspHttpHandler(store: store, storeIri: storeIri);
      final storeUri = Uri.parse('https://example.org/gsp');

      // 0-byte POST without Content-Type -> 204 No Content (GSP §5.5):
      final emptyNoCt = await handler.handle(
        'POST',
        storeUri,
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(emptyNoCt.statusCode, 204);
      expect(emptyNoCt.headers.containsKey('location'), isFalse);

      // Non-empty POST without Content-Type -> 415 Unsupported Media Type:
      final nonEmptyNoCt = await handler.handle(
        'POST',
        storeUri,
        const <String, String>{},
        Stream<List<int>>.value(utf8.encode('# comment\n')),
      );
      expect(nonEmptyNoCt.statusCode, 415);

      // 0-byte POST with unsupported Content-Type -> 415 BEFORE 0-byte check:
      final emptyUnsupportedCt = await handler.handle(
        'POST',
        storeUri,
        const <String, String>{'Content-Type': 'application/ld+json'},
        const Stream<List<int>>.empty(),
      );
      expect(emptyUnsupportedCt.statusCode, 415);

      // Comment-only Turtle POST on store root -> staged.isEmpty -> 204 without Location:
      final commentOnlyPost = await handler.handle(
        'POST',
        storeUri,
        const <String, String>{'Content-Type': 'text/turtle'},
        Stream<List<int>>.value(utf8.encode('# zero triples\n')),
      );
      expect(commentOnlyPost.statusCode, 204);
      expect(commentOnlyPost.headers.containsKey('location'), isFalse);

      // PUT with multipart/form-data -> 415 Unsupported Media Type:
      final putMultipart = await handler.handle(
        'PUT',
        Uri.parse('https://example.org/gsp?default'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=abc',
        },
        const Stream<List<int>>.empty(),
      );
      expect(putMultipart.statusCode, 415);

      // 0-byte multipart/form-data POST -> 400 Bad Request:
      final zeroByteMultipart = await handler.handle(
        'POST',
        storeUri,
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=abc',
        },
        const Stream<List<int>>.empty(),
      );
      expect(zeroByteMultipart.statusCode, 400);

      // Boundary validation: missing, empty, trailing space, and 71 chars -> 400:
      for (final badCt in <String>[
        'multipart/form-data',
        'multipart/form-data; boundary=""',
        'multipart/form-data; boundary="abc "',
        'multipart/form-data; boundary=${'a' * 71}',
      ]) {
        final r = await handler.handle('POST', storeUri, <String, String>{
          'Content-Type': badCt,
        }, Stream<List<int>>.value(utf8.encode('--a--\r\n')));
        expect(r.statusCode, 400, reason: 'Expected 400 for $badCt');
      }

      // Malformed multipart bodies -> 400 / 415:
      const b = 'b';
      final malformedPayloads = <(Uint8List, int, String)>[
        // Zero parts (`--b--\r\n`):
        (_crlfBytes(<String>['--$b--', '']), 400, 'zero parts'),
        // Bare CR in header:
        (
          Uint8List.fromList(
            utf8.encode(
              '--$b\r\nContent-Disposition: form-data\rBadLine\r\n\r\n--$b--\r\n',
            ),
          ),
          400,
          'bare CR in header',
        ),
        // Bare LF in header:
        (
          Uint8List.fromList(
            utf8.encode('--$b\r\nContent-Disposition: form-data\n\n--$b--\r\n'),
          ),
          400,
          'bare LF in header',
        ),
        // Non-ASCII byte in header:
        (
          Uint8List.fromList(<int>[
            ...utf8.encode('--$b\r\nX-Test: '),
            0xFF,
            ...utf8.encode('\r\n\r\n--$b--\r\n'),
          ]),
          400,
          'non-ASCII header byte',
        ),
        // Duplicate Content-Disposition:
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form-data; name="a.ttl"',
            'Content-Disposition: form-data; name="b.ttl"',
            '',
            '',
            '--$b--',
          ]),
          400,
          'duplicate Content-Disposition',
        ),
        // Non-form-data disposition (`attachment`):
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: attachment; filename="a.ttl"',
            'Content-Type: text/turtle',
            '',
            '',
            '--$b--',
          ]),
          400,
          'attachment disposition',
        ),
        // Slash in disposition type (`form/data`):
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form/data; filename="a.ttl"',
            '',
            '',
            '--$b--',
          ]),
          400,
          'slash in disposition',
        ),
        // Omitted Content-Type with unrecognized extension (.json) -> 400:
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form-data; name="file"; filename="a.json"',
            '',
            '{}',
            '--$b--',
          ]),
          400,
          'omitted Content-Type + .json',
        ),
        // application/octet-stream with unrecognized extension (.json) -> 415:
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form-data; name="file"; filename="a.json"',
            'Content-Type: application/octet-stream',
            '',
            '{}',
            '--$b--',
          ]),
          415,
          'octet-stream + .json',
        ),
        // Explicit unsupported part Content-Type -> 415:
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form-data; name="file"; filename="a.ttl"',
            'Content-Type: application/ld+json',
            '',
            '{}',
            '--$b--',
          ]),
          415,
          'explicit unsupported part Content-Type',
        ),
        // Missing required name parameter in Content-Disposition -> 400 (RFC 7578 §4.2):
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form-data; filename="a.ttl"',
            'Content-Type: text/turtle',
            '',
            '<https://example.org/s> <https://example.org/p> "x" .',
            '--$b--',
          ]),
          400,
          'missing name parameter in Content-Disposition',
        ),
        // Malformed UTF-8 sequence in multipart header -> 400:
        (
          Uint8List.fromList(<int>[
            ...utf8.encode(
              '--$b\r\nContent-Disposition: form-data; name="f"; filename="',
            ),
            0xC3,
            0x28,
            ...utf8.encode('.ttl"\r\n\r\n--$b--\r\n'),
          ]),
          400,
          'malformed UTF-8 in Content-Disposition',
        ),
        // Unicode C1 control in multipart header -> 400:
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form-data; name="f"; filename="bad\u0085.ttl"',
            'Content-Type: text/turtle',
            '',
            '',
            '--$b--',
          ]),
          400,
          'C1 control in Content-Disposition',
        ),
        // Non-ASCII character in Content-Type header -> 400:
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form-data; name="f"; filename="a.ttl"',
            'Content-Type: text/turtle; version="1.2é"',
            '',
            '',
            '--$b--',
          ]),
          400,
          'non-ASCII in part Content-Type',
        ),
        // Multipart submission containing only non-file form fields -> 400:
        (
          _crlfBytes(<String>[
            '--$b',
            'Content-Disposition: form-data; name="submit"',
            '',
            'Upload',
            '--$b--',
          ]),
          400,
          'non-file form field only without any RDF part',
        ),
      ];

      for (final (payload, expectedStatus, label) in malformedPayloads) {
        final r = await handler.handle('POST', storeUri, const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=$b',
        }, Stream<List<int>>.value(payload));
        expect(r.statusCode, expectedStatus, reason: label);
      }
    });

    test('accepts UTF-8 filenames/names per RFC 7578 §5.1.2 and ignores accompanying HTML form controls', () async {
      final storeIri = Iri.parse('https://example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final handler = GspHttpHandler(store: store, storeIri: storeIri);

      const boundary = 'rfc7578utf8boundary';
      final body = _crlfBytes(<String>[
        '--$boundary',
        'Content-Disposition: form-data; name="csrf_token"',
        '',
        'abc123',
        '--$boundary',
        r'Content-Disposition: form-data; name="upload"; filename="données \"1\".ttl"',
        '',
        '<https://example.org/s> <https://example.org/p> "utf8-ttl" .',
        '--$boundary',
        'Content-Disposition: form-data; name="上传"; filename="グラフ_🎉.nt"',
        'Content-Type: application/octet-stream',
        '',
        '<https://example.org/s> <https://example.org/p> "utf8-nt" .',
        '--$boundary',
        'Content-Disposition: form-data; name="submit"',
        '',
        'Upload',
        '--$boundary--',
        '',
      ]);

      final res = await handler.handle(
        'POST',
        Uri.parse('https://example.org/gsp'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=$boundary',
        },
        Stream<List<int>>.value(body),
      );
      expect(res.statusCode, 201);
      final loc = res.headers['location']!;
      final stored = (await store.get(GspGraphTarget.named(Iri.parse(loc))))!;
      expect(stored.length, 2);
      expect(
        stored.contains(Triple(exS, exP, Literal.string('utf8-ttl'))),
        isTrue,
      );
      expect(
        stored.contains(Triple(exS, exP, Literal.string('utf8-nt'))),
        isTrue,
      );
    });
  });

  group('Payload/Part Quotas, Stream Cancellation, & GSP §5.1 Precedence', () {
    test('enforces maxPayloadBytes and maxMultipartParts with immediate stream cancellation (413)', () async {
      final storeIri = Iri.parse('https://example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final handler = GspHttpHandler(
        store: store,
        storeIri: storeIri,
        maxPayloadBytes: 256,
        maxMultipartParts: 2,
      );

      // 1. Header-flood / chunked stream without Content-Length cancels upstream immediately on overflow:
      var streamCancelled = false;
      var emittedChunks = 0;
      late final StreamController<List<int>> floodCtrl;
      floodCtrl = StreamController<List<int>>(
        onListen: () async {
          for (var i = 0; i < 10; i++) {
            if (floodCtrl.isClosed) {
              return;
            }
            emittedChunks++;
            floodCtrl.add(List<int>.filled(100, 0x41));
            await Future<void>.delayed(Duration.zero);
          }
        },
        onCancel: () {
          streamCancelled = true;
        },
      );

      final floodRes = await handler.handle(
        'POST',
        Uri.parse('https://example.org/gsp'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=abc',
        },
        floodCtrl.stream,
      );
      expect(floodRes.statusCode, 413);
      expect(streamCancelled, isTrue);
      expect(emittedChunks, 3); // 3 * 100 = 300 > 256 -> cancelled immediately!

      // 2. Content-Length fast-fail (> maxPayloadBytes, > 64-bit, and malformed negative):
      var clBodyCancelled = false;
      final clCtrl = StreamController<List<int>>(
        onCancel: () => clBodyCancelled = true,
      );
      final clOverRes = await handler.handle(
        'PUT',
        Uri.parse('https://example.org/gsp?default'),
        const <String, String>{
          'Content-Type': 'text/turtle',
          'Content-Length': '999999999999999999999999999',
        },
        clCtrl.stream,
      );
      expect(clOverRes.statusCode, 413);
      expect(clBodyCancelled, isTrue);

      final clMalformed = await handler.handle(
        'PUT',
        Uri.parse('https://example.org/gsp?default'),
        const <String, String>{
          'Content-Type': 'text/turtle',
          'Content-Length': '-5',
        },
        const Stream<List<int>>.empty(),
      );
      expect(clMalformed.statusCode, 400);

      // 3. Exceeding maxMultipartParts (3 parts > 2, while total bytes <= 256) -> 413:
      final threeTinyParts = _crlfBytes(<String>[
        '--p',
        'Content-Disposition: form-data; name="1.ttl"',
        '',
        '',
        '--p',
        'Content-Disposition: form-data; name="2.ttl"',
        '',
        '',
        '--p',
        'Content-Disposition: form-data; name="3.ttl"',
        '',
        '',
        '--p--',
      ]);
      expect(threeTinyParts.length, lessThanOrEqualTo(256));
      final partsOverRes = await handler.handle(
        'POST',
        Uri.parse('https://example.org/gsp'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=p',
        },
        Stream<List<int>>.value(threeTinyParts),
      );
      expect(partsOverRes.statusCode, 413);
    });

    test('enforces GSP §5.1 HTTP method precedence, path boundaries, fragment rejection, and 406 Vary: Accept', () async {
      var storeQueried = false;
      final backing = InMemoryGraphStore();
      addTearDown(backing.close);

      final storeIri = Iri.parse('https://example.org/gsp');
      final handler = GspHttpHandler(store: backing, storeIri: storeIri);

      // Path boundary mismatches -> 404 (even with unsupported verb):
      for (final outside in <String>[
        'https://example.org/',
        'https://example.org/gsp/',
        'https://example.org/gsp-other',
      ]) {
        final r = await handler.handle(
          'PATCH',
          Uri.parse(outside),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(r.statusCode, 404, reason: outside);
      }

      // PATCH with invalid ?graph= returns 405 + Allow BEFORE 400 query check:
      final patchBadQuery = await handler.handle(
        'PATCH',
        Uri.parse('https://example.org/gsp?graph=not a valid iri'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(patchBadQuery.statusCode, 405);
      expect(patchBadQuery.headers['allow'], 'GET, HEAD, PUT, POST, DELETE');

      // PATCH on bare store root with #fragment returns 405 + Allow: POST BEFORE 400 fragment check:
      final patchFrag = await handler.handle(
        'PATCH',
        Uri.parse('https://example.org/gsp#frag'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(patchFrag.statusCode, 405);
      expect(patchFrag.headers['allow'], 'POST');

      // Non-POST methods on bare store root -> 405 + Allow: POST:
      for (final verb in <String>['GET', 'HEAD', 'PUT', 'DELETE']) {
        final r = await handler.handle(
          verb,
          Uri.parse('https://example.org/gsp'),
          const <String, String>{},
          const Stream<List<int>>.empty(),
        );
        expect(r.statusCode, 405, reason: verb);
        expect(r.headers['allow'], 'POST');
      }

      // Fragment on valid method -> 400:
      final getFrag = await handler.handle(
        'GET',
        Uri.parse('https://example.org/gsp/doc#frag'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(getFrag.statusCode, 400);

      // Direct path with query string -> 400:
      final directWithQuery = await handler.handle(
        'GET',
        Uri.parse('https://example.org/gsp/doc?default'),
        const <String, String>{},
        const Stream<List<int>>.empty(),
      );
      expect(directWithQuery.statusCode, 400);

      // Verify malformed Accept returns 400 BEFORE querying GraphStore:
      final spyStore = _SpyGraphStore(
        backing,
        onQuery: () => storeQueried = true,
      );
      final spyHandler = GspHttpHandler(store: spyStore, storeIri: storeIri);
      final badAcceptRes = await spyHandler.handle(
        'GET',
        Uri.parse('https://example.org/gsp?default'),
        const <String, String>{'Accept': '*/turtle'},
        const Stream<List<int>>.empty(),
      );
      expect(badAcceptRes.statusCode, 400);
      expect(storeQueried, isFalse);

      // 406 Not Acceptable with Vary: Accept when Accept pins version=1.1 on RDF 1.2 graph:
      await backing.put(
        GspGraphTarget.defaultGraph,
        Graph([
          Triple(
            exS,
            Rdf.reifies,
            TripleTerm(Triple(exS, exP, Literal.integer(1))),
          ),
        ]),
      );
      for (final verb in <String>['GET', 'HEAD']) {
        final notAcc = await handler.handle(
          verb,
          Uri.parse('https://example.org/gsp?default'),
          const <String, String>{'Accept': 'text/turtle; version=1.1'},
          const Stream<List<int>>.empty(),
        );
        expect(notAcc.statusCode, 406, reason: verb);
        expect(notAcc.headers['vary'], 'Accept');
      }
    });

    test('enforces maxGraphTriples (single-part, multipart cumulative, duplicate non-charging, and client), 256 nesting depth, trailing ?/#, Content-Encoding 415, stream framing, and coordinate-only diagnostics', () async {
      final storeIri = Iri.parse('https://example.org/gsp');
      final store = InMemoryGraphStore(baseIri: storeIri);
      addTearDown(store.close);
      final diagnostics = <SparqlServerDiagnostic>[];

      final handler = GspHttpHandler(
        store: store,
        storeIri: storeIri,
        maxGraphTriples: 3,
        requestTimeout: const Duration(milliseconds: 50),
        onDiagnostic: diagnostics.add,
      );

      // 1. Single-part maxGraphTriples overflow -> 413:
      final fourTriples = utf8.encode(
        '<https://example.org/s> <https://example.org/p> 1, 2, 3, 4 .\n',
      );
      final single413 = await handler.handle(
        'PUT',
        Uri.parse('https://example.org/gsp?default'),
        const <String, String>{'Content-Type': 'text/turtle'},
        Stream<List<int>>.value(fourTriples),
      );
      expect(single413.statusCode, 413);
      expect((await store.get(GspGraphTarget.defaultGraph))!.isEmpty, isTrue);

      // 2. Cumulative multipart maxGraphTriples overflow -> 413, while repeating
      // duplicate ground triples in a version=1.1 part at capacity succeeds (201):
      const bnd = 'quota_bnd';
      final multiOverflow = _crlfBytes(<String>[
        '--$bnd',
        'Content-Disposition: form-data; name="1.ttl"',
        'Content-Type: text/turtle',
        '',
        '<https://example.org/s> <https://example.org/p> 1, 2 .',
        '--$bnd',
        'Content-Disposition: form-data; name="2.ttl"',
        'Content-Type: text/turtle; version=1.1',
        '',
        '<https://example.org/s> <https://example.org/p> 3, 4 .',
        '--$bnd--',
      ]);
      expect(
        (await handler.handle(
          'POST',
          Uri.parse('https://example.org/gsp'),
          const <String, String>{
            'Content-Type': 'multipart/form-data; boundary=$bnd',
          },
          Stream<List<int>>.value(multiOverflow),
        )).statusCode,
        413,
      );

      final multiDedupAtLimit = _crlfBytes(<String>[
        '--$bnd',
        'Content-Disposition: form-data; name="1.ttl"',
        'Content-Type: text/turtle',
        '',
        '<https://example.org/s> <https://example.org/p> 1, 2, 3 .',
        '--$bnd',
        'Content-Disposition: form-data; name="2.ttl"',
        'Content-Type: text/turtle; version=1.1',
        '',
        '<https://example.org/s> <https://example.org/p> 1, 2, 3 .',
        '--$bnd--',
      ]);
      final dedupOk = await handler.handle(
        'POST',
        Uri.parse('https://example.org/gsp'),
        const <String, String>{
          'Content-Type': 'multipart/form-data; boundary=$bnd',
        },
        Stream<List<int>>.value(multiDedupAtLimit),
      );
      expect(dedupOk.statusCode, 201);

      // Client maxGraphTriples overflow -> GraphStoreQuotaException(limitName: 'maxGraphTriples'):
      final cappedClient = GspHttpClient(
        storeIri: storeIri,
        maxGraphTriples: 2,
        httpClient: MockClient.streaming((_, body) async {
          await body.drain<void>();
          return http.StreamedResponse(
            Stream<List<int>>.value(fourTriples),
            200,
            headers: const <String, String>{'content-type': 'text/turtle'},
          );
        }),
      );
      addTearDown(cappedClient.close);
      await expectLater(
        cappedClient.get(GspGraphTarget.defaultGraph),
        throwsA(
          isA<GraphStoreQuotaException>().having(
            (e) => e.limitName,
            'limitName',
            'maxGraphTriples',
          ),
        ),
      );

      // 3. 256-deep vs 257-deep TripleTerm and Turtle collection nesting bounds:
      final wideHandler = GspHttpHandler(
        store: store,
        storeIri: storeIri,
        onDiagnostic: diagnostics.add,
      );
      String buildNestedTripleTermNt(int depth) {
        final open =
            '<<( <https://example.org/s> <https://example.org/p> ' * depth;
        final close = ' )>>' * depth;
        return '<https://example.org/s> <https://example.org/p> $open"leaf"$close .\n';
      }

      String buildNestedCollectionTtl(int depth) =>
          '<https://example.org/s> <https://example.org/p> '
          '${'(' * depth}1${')' * depth} .\n';

      expect(
        (await wideHandler.handle(
          'PUT',
          Uri.parse('https://example.org/gsp?default'),
          const <String, String>{'Content-Type': 'application/n-triples'},
          Stream<List<int>>.value(utf8.encode(buildNestedTripleTermNt(256))),
        )).statusCode,
        204,
      );
      expect(
        (await wideHandler.handle(
          'PUT',
          Uri.parse('https://example.org/gsp?default'),
          const <String, String>{'Content-Type': 'application/n-triples'},
          Stream<List<int>>.value(utf8.encode(buildNestedTripleTermNt(257))),
        )).statusCode,
        400,
      );
      expect(
        (await wideHandler.handle(
          'PUT',
          Uri.parse('https://example.org/gsp?default'),
          const <String, String>{'Content-Type': 'text/turtle'},
          Stream<List<int>>.value(utf8.encode(buildNestedCollectionTtl(256))),
        )).statusCode,
        204,
      );
      expect(
        (await wideHandler.handle(
          'PUT',
          Uri.parse('https://example.org/gsp?default'),
          const <String, String>{'Content-Type': 'text/turtle'},
          Stream<List<int>>.value(utf8.encode(buildNestedCollectionTtl(257))),
        )).statusCode,
        400,
      );

      // 4. Trailing `/gsp?` & `/gsp#` return 400 (never 201 or 405), while PATCH /gsp? -> 405:
      for (final (verb, rawUrl, expected) in <(String, String, int)>[
        ('POST', 'https://example.org/gsp?', 400),
        ('POST', 'https://example.org/gsp#', 400),
        ('GET', 'https://example.org/gsp?', 400),
        ('GET', 'https://example.org/gsp#', 400),
        ('PATCH', 'https://example.org/gsp?', 405),
      ]) {
        final r = await wideHandler.handle(
          verb,
          Uri.parse(rawUrl),
          const <String, String>{'Content-Type': 'text/turtle'},
          Stream<List<int>>.value(
            utf8.encode('<https://example.org/s> <https://example.org/p> 1 .'),
          ),
        );
        expect(r.statusCode, expected, reason: '$verb $rawUrl');
        expect(r.headers.containsKey('location'), isFalse);
      }

      // 5. Non-identity Content-Encoding: gzip -> 415 at wireValidation without wiping existing default graph:
      await store.put(
        GspGraphTarget.defaultGraph,
        Graph([Triple(exS, exP, Literal.string('keep-me'))]),
      );
      diagnostics.clear();
      for (final (verb, url) in <(String, String)>[
        ('PUT', 'https://example.org/gsp?default'),
        ('POST', 'https://example.org/gsp'),
      ]) {
        final ceRes = await wideHandler.handle(
          verb,
          Uri.parse(url),
          const <String, String>{
            'Content-Type': 'text/turtle',
            'Content-Encoding': 'gzip',
            'Content-Length': '0',
          },
          const Stream<List<int>>.empty(),
        );
        expect(ceRes.statusCode, 415);
      }
      expect(diagnostics, hasLength(2));
      expect(diagnostics.first.stage, SparqlDiagnosticStage.wireValidation);
      expect(diagnostics.first.cause, isNull);
      expect((await store.get(GspGraphTarget.defaultGraph))!.length, 1);

      // 6. Duplicate Content-Length/Content-Type (400), non-empty GET/HEAD/DELETE body (400),
      // stream error (400, cause == null), stalled stream (503), and truncated PUT/POST (400, never 204):
      expect(
        (await wideHandler.handle(
          'GET',
          Uri.parse('https://example.org/gsp?default'),
          const <String, String>{'Content-Length': '0', 'content-length': '0'},
          const Stream<List<int>>.empty(),
        )).statusCode,
        400,
      );
      expect(
        (await wideHandler.handle(
          'PUT',
          Uri.parse('https://example.org/gsp?default'),
          const <String, String>{
            'Content-Type': 'text/turtle',
            'CONTENT-TYPE': 'text/turtle',
          },
          const Stream<List<int>>.empty(),
        )).statusCode,
        400,
      );
      for (final verb in <String>['GET', 'HEAD', 'DELETE']) {
        expect(
          (await wideHandler.handle(
            verb,
            Uri.parse('https://example.org/gsp?default'),
            const <String, String>{},
            Stream<List<int>>.value(const <int>[0x20]),
          )).statusCode,
          400,
          reason: '$verb with unexpected body',
        );
      }

      diagnostics.clear();
      final streamErrRes = await wideHandler.handle(
        'PUT',
        Uri.parse('https://example.org/gsp?default'),
        const <String, String>{'Content-Type': 'text/turtle'},
        Stream<List<int>>.error(StateError('Socket reset mid-upload')),
      );
      expect(streamErrRes.statusCode, 400);
      expect(diagnostics.single.stage, SparqlDiagnosticStage.inboundStream);
      expect(diagnostics.single.cause, isNull);

      diagnostics.clear();
      final stalledCtrl = StreamController<List<int>>();
      addTearDown(stalledCtrl.close);
      final stalled503 = await handler.handle(
        'PUT',
        Uri.parse('https://example.org/gsp?default'),
        const <String, String>{'Content-Type': 'text/turtle'},
        stalledCtrl.stream,
      );
      expect(stalled503.statusCode, 503);
      expect(diagnostics.single.stage, SparqlDiagnosticStage.inboundStream);

      for (final (verb, url) in <(String, String)>[
        ('PUT', 'https://example.org/gsp?default'),
        ('POST', 'https://example.org/gsp'),
      ]) {
        final truncRes = await wideHandler.handle(
          verb,
          Uri.parse(url),
          const <String, String>{
            'Content-Type': 'text/turtle',
            'Content-Length': '100',
          },
          const Stream<List<int>>.empty(),
        );
        expect(truncRes.statusCode, 400, reason: 'Truncated $verb');
      }
      expect((await store.get(GspGraphTarget.defaultGraph))!.length, 1);

      // 7. Malformed RDF payload with PII literal & undeclared prefix emits coordinate-only diagnostic with cause == null:
      diagnostics.clear();
      final piiMalformed = utf8.encode(
        'secret_tenant:alice <https://example.org/ssn> "SSN-123-45-6789" .\n',
      );
      final piiRes = await wideHandler.handle(
        'PUT',
        Uri.parse('https://example.org/gsp?default'),
        const <String, String>{'Content-Type': 'text/turtle'},
        Stream<List<int>>.value(piiMalformed),
      );
      expect(piiRes.statusCode, 400);
      expect(diagnostics.single.stage, SparqlDiagnosticStage.wireValidation);
      expect(diagnostics.single.cause, isNull);
      expect(diagnostics.single.message, isNot(contains('SSN-123-45-6789')));
      expect(diagnostics.single.message, isNot(contains('secret_tenant')));
      expect(diagnostics.single.message, isNot(contains('alice')));
      expect(
        diagnostics.single.message,
        matches(
          RegExp(
            r'^Invalid RDF payload syntax \((?:line \d+, column \d+(?:, offset \d+)?|at offset \d+)\)\.$',
          ),
        ),
      );
    });
  });
}

final class _SpyGraphStore implements GraphStore {
  final GraphStore _inner;
  final void Function() onQuery;

  _SpyGraphStore(this._inner, {required this.onQuery});

  @override
  Future<Graph?> get(GspGraphTarget target, {Duration? timeout}) {
    onQuery();
    return _inner.get(target, timeout: timeout);
  }

  @override
  Future<GraphHeadInfo?> head(GspGraphTarget target, {Duration? timeout}) {
    onQuery();
    return _inner.head(target, timeout: timeout);
  }

  @override
  Future<GraphWriteOutcome> put(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) => _inner.put(target, graph, timeout: timeout);

  @override
  Future<GraphWriteOutcome> merge(
    GspGraphTarget target,
    Graph graph, {
    Duration? timeout,
  }) => _inner.merge(target, graph, timeout: timeout);

  @override
  Future<Iri> create(Graph graph, {Iri? baseIri, Duration? timeout}) =>
      _inner.create(graph, baseIri: baseIri, timeout: timeout);

  @override
  Future<GraphDeleteOutcome> delete(
    GspGraphTarget target, {
    Duration? timeout,
  }) => _inner.delete(target, timeout: timeout);

  @override
  Future<void> close() => _inner.close();
}
