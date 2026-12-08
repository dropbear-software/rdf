import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_parser/http_parser.dart' show CaseInsensitiveMap;
import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp_client.dart';
import 'package:sparql/src/gsp/gsp_iri_coding.dart';
import 'package:sparql/src/http/http_transport_utils.dart';
import 'package:sparql/src/media/content_negotiation.dart';
import 'package:sparql/src/protocol/sparql_protocol_coding.dart';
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

void main() {
  group('Endpoint Validation & Indirect / Direct GSP IRI Coding', () {
    test('validates canonical storeIri and rejects invalid schemes, queries, fragments, dot segments, and normalized %HH', () {
      final sub = validateStoreIri(Iri.parse('https://example.org/rdf/gsp'));
      expect(sub.storePrefix, 'https://example.org/rdf/gsp/');
      expect(sub.storePath, '/rdf/gsp');
      expect(sub.storePathPrefix, '/rdf/gsp/');

      final rootNoSlash = validateStoreIri(Iri.parse('HTTP://example.org'));
      expect(rootNoSlash.storePrefix, 'HTTP://example.org/');
      expect(rootNoSlash.storePath, '/');
      expect(rootNoSlash.storePathPrefix, '/');

      final uniStore = validateStoreIri(Iri.parse('https://example.org/館'));
      expect(uniStore.storePrefix, 'https://example.org/館/');
      expect(uniStore.storePath, '/%E9%A4%A8');
      expect(uniStore.storePathPrefix, '/%E9%A4%A8/');

      for (final bad in <String>[
        'urn:example:gsp',
        'ftp://example.org/gsp',
        'http:///gsp',
        'https://example.org/gsp?default',
        'https://example.org/gsp#frag',
        'https://example.org/gsp/.',
        'https://example.org/gsp/..',
        'https://example.org/gsp/%2e/sub',
        'https://example.org/gsp/.%2E/sub',
        'https://bücher.example/gsp',
        'http://[fe80::1%25eth0]/gsp',
        'https://example.org/gsp%31',
      ]) {
        expect(
          () => validateStoreIri(Iri.parse(bad)),
          throwsArgumentError,
          reason: 'Expected ArgumentError for $bad',
        );
      }
    });

    test('preserves literal + and single-pass %2531 in Indirect ?graph= and round-trips IDN graph IRIs', () {
      final endpoint = validateStoreIri(Iri.parse('https://store.example/gsp'));

      // `?default` vs invalid Indirect query forms:
      expect(
        tryResolveIndirectQuery('default'),
        same(GspGraphTarget.defaultGraph),
      );
      for (final badQuery in <String>[
        '',
        'default=',
        'default=true',
        'default&graph=https%3A%2F%2Fexample.org%2Fg',
        'graph=',
        'graph=https%3A%2F%2Fexample.org%2Fg&graph=https%3A%2F%2Fexample.org%2Fg2',
        'graph=https%3A%2F%2Fexample.org%2Fg&extra=1',
        'other=1',
        'graph=relative/path',
        'graph=https%3A%2F%2Fexample.org%2Fg%23frag',
        'graph=https%3A%2F%2Fexample.org%2F%GG',
        'graph=https%3A%2F%2Fexample.org%2F%2',
        'graph=https%3A%2F%2Fexample.org%2F%FF',
        'graph=https%3A%2F%2Fexample.org%2F%C0%AF',
      ]) {
        expect(
          tryResolveIndirectQuery(badQuery),
          isNull,
          reason: 'Expected null for ?$badQuery',
        );
      }

      // Literal '+' in raw query stays '+' (never decoded as form space):
      expect(
        tryResolveIndirectQuery('graph=https%3A%2F%2Fexample.org%2Fa+b'),
        GspGraphTarget.named(Iri.parse('https://example.org/a+b')),
      );

      // Double-encoded `%2531` decodes ONCE to `%31` (never collapsed to `1`):
      expect(
        tryResolveIndirectQuery('graph=http%3A%2F%2Fwww.example%2F%2531'),
        GspGraphTarget.named(Iri.parse('http://www.example/%31')),
      );

      // Client outbound -> Server inbound round-trip for tricky IRIs:
      for (final iriStr in <String>[
        'https://example.org/a+b?x=1&y=2',
        'http://www.example/%31',
        'https://data.example.org/gsp/館',
        'https://bücher.example/catalog/1',
      ]) {
        final target = GspGraphTarget.named(Iri.parse(iriStr));
        final uri = buildIndirectTargetUri(endpoint, target);
        expect(tryResolveIndirectQuery(uri.query), equals(target));
      }
    });

    test('decodes Direct child paths via RFC 3987 §3.2 and enforces round-trip path fidelity on client', () {
      final endpoint = validateStoreIri(Iri.parse('http://www.example/gsp'));

      expect(
        tryResolveDirectRelativePath(endpoint, '%E9%A4%A8/sub'),
        Iri.parse('http://www.example/gsp/館/sub'),
      );
      expect(
        tryResolveDirectRelativePath(
          endpoint,
          'urn:item:1/1a:b//x/%20/%2F/%FF/%C2%80/%EE%80%80/%E2%80%AE',
        ),
        Iri.parse(
          'http://www.example/gsp/urn:item:1/1a:b//x/%20/%2F/%FF/%C2%80/%EE%80%80/%E2%80%AE',
        ),
      );

      for (final badRel in <String>[
        '',
        '.',
        '..',
        'a/./b',
        'a/../b',
        '%2e',
        '%2E%2e',
        '.%2e',
        '%2e.',
        '館',
        'a?b',
        'a#b',
      ]) {
        expect(
          tryResolveDirectRelativePath(endpoint, badRel),
          isNull,
          reason: 'Expected null for Direct relPath="$badRel"',
        );
      }

      // Direct client URI construction succeeds for clean ASCII and Unicode child paths:
      final directUni = buildDirectTargetUri(
        endpoint,
        GspNamedGraphTarget(Iri.parse('http://www.example/gsp/館')),
      );
      expect(directUni.toString(), 'http://www.example/gsp/%E9%A4%A8');

      // Direct client rejects non-child, query-bearing, dot-segment, `%31`, and pre-escaped `%E9%A4%A8`:
      for (final indirectOnly in <String>[
        'http://other.example/gsp/g1',
        'http://www.example/gsp',
        'http://www.example/gsp/',
        'http://www.example/gsp-other/g1',
        'http://www.example/gsp/g1?v=1',
        'http://www.example/gsp/a/../b',
        'http://www.example/gsp/%2e/b',
        'http://www.example/gsp/%31',
        'http://www.example/gsp/%E9%A4%A8',
      ]) {
        expect(
          () => buildDirectTargetUri(
            endpoint,
            GspNamedGraphTarget(Iri.parse(indirectOnly)),
          ),
          throwsArgumentError,
          reason: 'Expected Direct rejection for $indirectOnly',
        );
      }
    });
  });

  group('RdfGraphMediaCodec & RFC 9110 / RDF 1.2 Content Negotiation', () {
    test('resolves inbound Content-Type headers across Turtle, N-Triples, text/plain, multipart, and errors', () {
      const codecs = RdfGraphMediaCodec.defaultCodecs;

      expect(
        resolveInboundContentType(null, codecs),
        isA<ContentTypeMissing>(),
      );
      expect(
        resolveInboundContentType('   ', codecs),
        isA<ContentTypeMissing>(),
      );

      for (final malformed in <String>[
        'not-a-mime-type',
        'text/turtle; charset="unclosed',
        'text/turtle; version=1.1; VERSION=1.2',
        'text/turtle; title=館',
      ]) {
        expect(
          resolveInboundContentType(malformed, codecs),
          isA<ContentTypeMalformed>(),
          reason: 'Expected malformed for $malformed',
        );
      }

      final mp = resolveInboundContentType(
        'multipart/form-data; boundary="gc0p4Jq0M2Yt08jU534c0p"',
        codecs,
      );
      expect(
        mp,
        isA<ContentTypeMultipart>().having(
          (m) => m.boundary,
          'boundary',
          'gc0p4Jq0M2Yt08jU534c0p',
        ),
      );

      for (final unsupported in <String>[
        'application/ld+json',
        'text/turtle; charset=iso-8859-1',
        'text/turtle; version=2.0',
        'text/turtle; version=1.2-FULL',
      ]) {
        expect(
          resolveInboundContentType(unsupported, codecs),
          isA<ContentTypeUnsupported>(),
          reason: 'Expected unsupported for $unsupported',
        );
      }

      final ttl12 = resolveInboundContentType(
        'TEXT/TURTLE; charset="UTF-8"; version=1.2-basic',
        codecs,
      ) as ContentTypeMatched;
      expect(ttl12.codec, same(RdfGraphMediaCodec.turtle));
      expect(ttl12.pinnedVersion, RdfVersionProfile.rdf12Basic);

      final plainNt =
          resolveInboundContentType('text/plain', codecs) as ContentTypeMatched;
      expect(plainNt.codec, same(RdfGraphMediaCodec.ntriples));
      expect(plainNt.pinnedVersion, isNull);
    });

    test('negotiates outbound Accept with q= weights, q=0 exclusion, accept-ext, and conditional RDF 1.2 version=', () {
      const codecs = RdfGraphMediaCodec.defaultCodecs;
      expect(
        buildAcceptHeader(codecs),
        'text/turtle, application/n-triples;q=0.9',
      );
      expect(
        buildAcceptHeader(const <RdfGraphMediaCodec>[
          RdfGraphMediaCodec.ntriples,
        ]),
        'application/n-triples',
      );

      // Default / missing Accept omits version= on rdf11 and emits version= on rdf12Basic/rdf12:
      final def11 = negotiateOutboundCodec(
        null,
        codecs,
        RdfVersionProfile.rdf11,
      ) as AcceptMatched;
      expect(def11.codec, same(RdfGraphMediaCodec.turtle));
      expect(def11.contentTypeHeader, 'text/turtle; charset=utf-8');

      final def12Basic = negotiateOutboundCodec(
        '',
        codecs,
        RdfVersionProfile.rdf12Basic,
      ) as AcceptMatched;
      expect(
        def12Basic.contentTypeHeader,
        'text/turtle; charset=utf-8; version=1.2-basic',
      );

      final def12 = negotiateOutboundCodec(
        '*/*',
        codecs,
        RdfVersionProfile.rdf12,
      ) as AcceptMatched;
      expect(
        def12.contentTypeHeader,
        'text/turtle; charset=utf-8; version=1.2',
      );

      // Explicit version= on rdf11 graph echoes effective requested version:
      final explicit11 = negotiateOutboundCodec(
        'text/turtle; version=1.1',
        codecs,
        RdfVersionProfile.rdf11,
      ) as AcceptMatched;
      expect(
        explicit11.contentTypeHeader,
        'text/turtle; charset=utf-8; version=1.1',
      );

      final upgraded12 = negotiateOutboundCodec(
        'text/turtle; version=1.2; q=0.9; ext=foo; flag',
        codecs,
        RdfVersionProfile.rdf11,
      ) as AcceptMatched;
      expect(
        upgraded12.contentTypeHeader,
        'text/turtle; charset=utf-8; version=1.2',
      );

      // q=0 specific exclusion with wildcard fallback (`text/turtle;q=0, */*;q=0.8`):
      final excludedTurtle = negotiateOutboundCodec(
        'text/turtle;q=0, */*;q=0.8',
        codecs,
        RdfVersionProfile.rdf11,
      ) as AcceptMatched;
      expect(excludedTurtle.codec, same(RdfGraphMediaCodec.ntriples));
      expect(
        excludedTurtle.contentTypeHeader,
        'application/n-triples; charset=utf-8',
      );

      // Unrecognized media parameter before ;q= is skipped in favor of fallback:
      final unrecognizedParam = negotiateOutboundCodec(
        'text/turtle; profile="custom"; q=1.0, application/n-triples; q=0.5',
        codecs,
        RdfVersionProfile.rdf11,
      ) as AcceptMatched;
      expect(unrecognizedParam.codec, same(RdfGraphMediaCodec.ntriples));

      // Version downgrade rejection & multi-range version fallback:
      expect(
        negotiateOutboundCodec(
          'text/turtle; version=1.1',
          codecs,
          RdfVersionProfile.rdf12,
        ),
        isA<AcceptNotAcceptable>(),
      );
      expect(
        negotiateOutboundCodec(
          'text/turtle; version=1.2-basic',
          codecs,
          RdfVersionProfile.rdf12,
        ),
        isA<AcceptNotAcceptable>(),
      );
      final fallback12 = negotiateOutboundCodec(
        'text/turtle; version=1.1; q=1.0, text/turtle; version=1.2; q=0.7',
        codecs,
        RdfVersionProfile.rdf12,
      ) as AcceptMatched;
      expect(
        fallback12.contentTypeHeader,
        'text/turtle; charset=utf-8; version=1.2',
      );

      // `text/plain` is inbound-only (rejected on outbound Accept):
      expect(
        negotiateOutboundCodec('text/plain', codecs, RdfVersionProfile.rdf11),
        isA<AcceptNotAcceptable>(),
      );
      expect(
        negotiateOutboundCodec('*/*;q=0', codecs, RdfVersionProfile.rdf11),
        isA<AcceptNotAcceptable>(),
      );

      // Malformed Accept headers -> 400:
      for (final badAccept in <String>[
        '*/turtle',
        'text/turtle;q="0.8"',
        'text/turtle;q=1.5',
        'text/turtle;q=0.1234',
        'text/turtle;q=-0.1',
        'text/turtle;q=0.8;q=0.5',
        'text/turtle, ',
        ', text/turtle',
        'text/turtle; param="unclosed',
        'text/turtle; note=館',
        'text/turtle;q=0.8;',
      ]) {
        expect(
          negotiateOutboundCodec(badAccept, codecs, RdfVersionProfile.rdf11),
          isA<AcceptMalformed>(),
          reason: 'Expected AcceptMalformed for "$badAccept"',
        );
      }

      // Empty codecs list: malformed Accept still returns 400 (AcceptMalformed),
      // while absent or valid Accept returns 406 (AcceptNotAcceptable) without
      // reading codecs.first:
      expect(
        negotiateOutboundCodec(
          '*/turtle',
          const <RdfGraphMediaCodec>[],
          RdfVersionProfile.rdf11,
        ),
        isA<AcceptMalformed>(),
      );
      expect(
        negotiateOutboundCodec(
          null,
          const <RdfGraphMediaCodec>[],
          RdfVersionProfile.rdf11,
        ),
        isA<AcceptNotAcceptable>(),
      );
      expect(
        negotiateOutboundCodec(
          '*/*',
          const <RdfGraphMediaCodec>[],
          RdfVersionProfile.rdf11,
        ),
        isA<AcceptNotAcceptable>(),
      );

      // Candidate-profile exclusion: `text/turtle;version=1.2;q=0, text/turtle`
      // excludes only rdf12 while matching rdf11:
      final turtleNo12On11 = negotiateOutboundCodec(
        'text/turtle;version=1.2;q=0, text/turtle',
        codecs,
        RdfVersionProfile.rdf11,
      ) as AcceptMatched;
      expect(turtleNo12On11.codec, same(RdfGraphMediaCodec.turtle));
      expect(turtleNo12On11.contentTypeHeader, 'text/turtle; charset=utf-8');
      // Nullable minimumProfile (unindexed HEAD existence probe):
      expect(
        (negotiateOutboundCodec(
          null,
          codecs,
          null,
        ) as AcceptMatched).contentTypeHeader,
        'text/turtle; charset=utf-8',
      );
      expect(
        (negotiateOutboundCodec(
          'text/turtle',
          codecs,
          null,
        ) as AcceptMatched).contentTypeHeader,
        'text/turtle; charset=utf-8',
      );
      expect(
        (negotiateOutboundCodec(
          'text/turtle; version=1.1',
          codecs,
          null,
        ) as AcceptMatched).contentTypeHeader,
        'text/turtle; charset=utf-8; version=1.1',
      );
      expect(
        (negotiateOutboundCodec(
          'text/turtle; version=1.2',
          codecs,
          null,
        ) as AcceptMatched).contentTypeHeader,
        'text/turtle; charset=utf-8; version=1.2',
      );
    });

    test('negotiates .srj Accept without ; charset=utf-8, enforces candidate-profile exclusions, and validates SPARQL POST Content-Type, Retry-After, and strict params', () {
      // Absent / wildcard / alias .srj negotiation omits `; charset=utf-8`:
      for (final accept in <String?>[
        null,
        '   ',
        '*/*',
        'application/*',
        'application/sparql-results+json',
        'application/json',
      ]) {
        final matched11 = negotiateResultsJsonAccept(
          accept,
          RdfVersionProfile.rdf11,
        ) as ResultsJsonAcceptMatched;
        expect(matched11.contentTypeHeader, 'application/sparql-results+json');

        final matched12 = negotiateResultsJsonAccept(
          accept,
          RdfVersionProfile.rdf12,
        ) as ResultsJsonAcceptMatched;
        expect(
          matched12.contentTypeHeader,
          'application/sparql-results+json; version=1.2',
        );
      }

      // `version=1.2;q=0` excludes rdf12 while allowing rdf11:
      final srjNo12On11 = negotiateResultsJsonAccept(
        'application/sparql-results+json;version=1.2;q=0, application/sparql-results+json',
        RdfVersionProfile.rdf11,
      ) as ResultsJsonAcceptMatched;
      expect(srjNo12On11.contentTypeHeader, 'application/sparql-results+json');
      expect(
        negotiateResultsJsonAccept(
          'application/sparql-results+json;version=1.2;q=0, application/sparql-results+json',
          RdfVersionProfile.rdf12,
        ),
        isA<ResultsJsonAcceptNotAcceptable>(),
      );

      // `application/json` compatibility alias cannot bypass explicit canonical
      // `version=1.1` cap or `application/sparql-results+json;q=0` exclusion:
      expect(
        negotiateResultsJsonAccept(
          'application/sparql-results+json;version=1.1, application/json;q=0.8',
          RdfVersionProfile.rdf12,
        ),
        isA<ResultsJsonAcceptNotAcceptable>(),
      );
      final srjPinned11 = negotiateResultsJsonAccept(
        'application/sparql-results+json;version=1.1, application/json;q=0.8',
        RdfVersionProfile.rdf11,
      ) as ResultsJsonAcceptMatched;
      expect(
        srjPinned11.contentTypeHeader,
        'application/sparql-results+json; version=1.1',
      );
      expect(
        negotiateResultsJsonAccept(
          'application/json, application/sparql-results+json;q=0',
          RdfVersionProfile.rdf11,
        ),
        isA<ResultsJsonAcceptNotAcceptable>(),
      );
      expect(
        negotiateResultsJsonAccept('*/json', RdfVersionProfile.rdf11),
        isA<ResultsJsonAcceptMalformed>(),
      );

      // Inbound SPARQL Protocol POST Content-Type classification:
      expect(
        resolveProtocolRequestContentType(null),
        isA<ProtocolContentTypeMissing>(),
      );
      expect(
        resolveProtocolRequestContentType(
          'application/sparql-query; a="unclosed',
        ),
        isA<ProtocolContentTypeMalformed>(),
      );
      expect(
        resolveProtocolRequestContentType(
          'application/sparql-query; version=1.1; VERSION=1.2',
        ),
        isA<ProtocolContentTypeMalformed>(),
      );
      for (final unsupported in <String>[
        'text/plain',
        'application/sparql-query; charset=utf-16',
        'application/sparql-update; charset=iso-8859-1',
        'application/sparql-query; version=9.9',
        'application/x-www-form-urlencoded; version=1.2',
        'application/sparql-query; extra=1',
      ]) {
        expect(
          resolveProtocolRequestContentType(unsupported),
          isA<ProtocolContentTypeUnsupported>(),
          reason: 'Expected unsupported for $unsupported',
        );
      }
      expect(
        resolveProtocolRequestContentType(
          'application/x-www-form-urlencoded; charset=UTF-8',
        ),
        isA<ProtocolContentTypeFormUrlEncoded>(),
      );
      expect(
        resolveProtocolRequestContentType(
          'application/sparql-query; charset=utf-8; version=1.2',
        ),
        isA<ProtocolContentTypeDirectQuery>().having(
          (c) => c.version,
          'version',
          RdfVersionProfile.rdf12,
        ),
      );
      expect(
        resolveProtocolRequestContentType(
          'application/sparql-update; version=1.2-basic',
        ),
        isA<ProtocolContentTypeDirectUpdate>().having(
          (c) => c.version,
          'version',
          RdfVersionProfile.rdf12Basic,
        ),
      );

      // Outbound proxy Retry-After sanitization (1*DIGIT and RFC 9110 IMF-fixdate):
      expect(sanitizeOutboundRetryAfter('30'), '30');
      expect(sanitizeOutboundRetryAfter(' 0 '), '0');
      expect(
        sanitizeOutboundRetryAfter('Sun, 06 Nov 1994 08:49:37 GMT'),
        'Sun, 06 Nov 1994 08:49:37 GMT',
      );
      for (final badRetry in <String?>[
        null,
        '',
        '   ',
        '-5',
        '+10',
        '1.5',
        '30s',
        '30\r\nX-Injected: 1',
        'Sunday, 06-Nov-94 08:49:37 GMT', // obsolete RFC 850
        'Sun Nov  6 08:49:37 1994', // obsolete ANSI C asctime()
        'Sun, 06 Nov 1994 08:49:37 PST',
        'Sun, 99 Nov 1994 08:49:37 GMT',
      ]) {
        expect(
          sanitizeOutboundRetryAfter(badRetry),
          isNull,
          reason: 'Expected null for Retry-After "$badRetry"',
        );
      }

      // Diagnostic error scrubbing omits FormatException.source & ClientException.uri:
      expect(
        scrubDiagnosticErrorMessage(
          const FormatException('Unexpected token', 'SELECT * { "ssn-123" }'),
        ),
        isNot(contains('ssn-123')),
      );
      expect(
        scrubDiagnosticErrorMessage(
          http.ClientException(
            'Upstream reset https://u:pw@up.example/sparql?apikey=xyz#f',
            Uri.parse('https://up.example/sparql?query=SECRET'),
          ),
        ),
        allOf(
          contains('https://***@up.example/sparql'),
          isNot(contains('pw')),
          isNot(contains('apikey')),
          isNot(contains('SECRET')),
        ),
      );

      // Strict SPARQL parameter decoding (`plusAsSpace: false` vs `true`):
      expect(tryDecodeStrictSparqlParams('', plusAsSpace: true), isEmpty);
      expect(
        tryDecodeStrictSparqlParams(
          'query=ASK%20%7B%2B%7D+1',
          plusAsSpace: false,
        ),
        const <(String, String)>[('query', 'ASK {+}+1')],
      );
      expect(
        tryDecodeStrictSparqlParams(
          'update=INSERT+DATA+%7B%2B%7D',
          plusAsSpace: true,
        ),
        const <(String, String)>[('update', 'INSERT DATA {+}')],
      );
      for (final badRaw in <String>[
        '&query=ASK{}',
        'query=ASK{}&',
        'query=ASK{}&&version=1.2',
        '=ASK{}',
        'query',
        'unknown=1',
        'query=%ZZ',
        'query=%ED%A0%80',
      ]) {
        expect(
          tryDecodeStrictSparqlParams(badRaw, plusAsSpace: true),
          isNull,
          reason: 'Expected null for "$badRaw"',
        );
      }
    });
  });

  group('GspHttpClient Operations, Quotas, Lifecycle, & Diagnostics', () {
    final exS = IriTerm.parse('https://example.org/s');
    final exP = IriTerm.parse('https://example.org/p');

    test('executes Indirect & Direct CRUD, RDF 1.2 version= headers, Location resolution, and baseIri resolution', () async {
      final storeIri = Iri.parse('https://data.example.org/gsp');
      final recorded = <(String, Uri, Map<String, String>)>[];

      final mock = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        recorded.add((
          request.method,
          request.url,
          Map<String, String>.of(request.headers),
        ));

        if (request.method == 'GET' && request.url.query == 'default') {
          final bytes = utf8.encode(
            '<#self> <https://example.org/p> "def" .\n',
          );
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            headers: <String, String>{
              'Content-Type': 'text/turtle; charset=utf-8',
            },
          );
        }
        if (request.method == 'GET' && request.url.path == '/gsp/%E9%A4%A8') {
          final bytes = utf8.encode(
            '<> <https://example.org/p> <<( <https://example.org/s> <https://example.org/p> "12" )>> .\n',
          );
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            headers: <String, String>{
              'content-type': 'text/turtle; charset=utf-8; version=1.2',
            },
          );
        }
        if (request.method == 'HEAD') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            200,
            headers: <String, String>{
              'Content-Type': 'text/turtle; charset=utf-8; version=1.2-basic',
            },
          );
        }
        if (request.method == 'PUT') {
          return http.StreamedResponse(const Stream<List<int>>.empty(), 201);
        }
        if (request.method == 'POST' &&
            !request.url.hasQuery &&
            request.url.path == '/gsp') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            201,
            headers: <String, String>{'Location': '/gsp/minted-%E9%A4%A8'},
          );
        }
        if (request.method == 'POST') {
          return http.StreamedResponse(const Stream<List<int>>.empty(), 204);
        }
        if (request.method == 'DELETE') {
          return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
        }
        return http.StreamedResponse(const Stream<List<int>>.empty(), 500);
      });

      final directClient = GspHttpClient(
        storeIri: storeIri,
        httpClient: mock,
        addressingMode: GspAddressingMode.direct,
        defaultHeaders: const <String, String>{'X-Custom': '1'},
      );

      // Direct mode still uses `?default` for defaultGraph and `POST /gsp` for create:
      final defGraph = (await directClient.get(GspGraphTarget.defaultGraph))!;
      expect(
        defGraph.contains(
          Triple(
            IriTerm.parse('https://data.example.org/gsp#self'),
            exP,
            Literal.string('def'),
          ),
        ),
        isTrue,
      );

      final uniTarget = GspGraphTarget.named(
        Iri.parse('https://data.example.org/gsp/館'),
      );
      final namedGraph = (await directClient.get(uniTarget))!;
      expect(namedGraph.minimumProfile, RdfVersionProfile.rdf12);
      expect(
        namedGraph.subjects.single,
        IriTerm.parse('https://data.example.org/gsp/館'),
      );

      expect(
        await directClient.head(uniTarget),
        const GraphHeadInfo(minimumProfile: RdfVersionProfile.rdf12Basic),
      );
      expect(
        await directClient.put(uniTarget, namedGraph),
        GraphWriteOutcome.created,
      );
      // Verify RDF 1.2 write Content-Type includes `; version=1.2` and preserves X-Custom:
      final putRecord = recorded.firstWhere((r) => r.$1 == 'PUT');
      expect(
        putRecord.$3['content-type'],
        'text/turtle; charset=utf-8; version=1.2',
      );
      expect(putRecord.$3['X-Custom'], '1');

      expect(
        await directClient.merge(
          uniTarget,
          Graph([Triple(exS, exP, Literal.string('v11'))]),
        ),
        GraphWriteOutcome.updated,
      );
      final postMergeRecord = recorded.lastWhere((r) => r.$1 == 'POST');
      expect(postMergeRecord.$3['content-type'], 'text/turtle; charset=utf-8');

      final minted = await directClient.create(
        Graph([Triple(exS, exP, Literal.string('created'))]),
      );
      expect(minted, Iri.parse('https://data.example.org/gsp/minted-館'));

      expect(await directClient.delete(uniTarget), GraphDeleteOutcome.notFound);
      expect(() => directClient.create(Graph()), throwsArgumentError);
      await directClient.close();
    });

    test('honors closeInnerClient ownership defaults and throws StateError synchronously after close()', () async {
      final storeIri = Iri.parse('https://example.org/gsp');
      final noopMock = MockClient.streaming((_, body) async {
        await body.drain<void>();
        return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
      });

      // Injected client defaults closeInnerClient to false:
      final trackedShared = _TrackingClient(noopMock);
      final sharedGsp = GspHttpClient(
        storeIri: storeIri,
        httpClient: trackedShared,
      );
      expect(sharedGsp.closeInnerClient, isFalse);
      await sharedGsp.close();
      await sharedGsp.close(); // idempotent
      expect(trackedShared.closeCount, 0);
      expect(
        () => sharedGsp.get(GspGraphTarget.defaultGraph),
        throwsStateError,
      );

      // Explicit closeInnerClient: true closes injected client once:
      final trackedOwned = _TrackingClient(noopMock);
      final ownedGsp = GspHttpClient(
        storeIri: storeIri,
        httpClient: trackedOwned,
        closeInnerClient: true,
      );
      expect(ownedGsp.closeInnerClient, isTrue);
      await ownedGsp.close();
      await ownedGsp.close();
      expect(trackedOwned.closeCount, 1);

      // Default internal client sets closeInnerClient: true:
      final autoClient = GspHttpClient(storeIri: storeIri);
      expect(autoClient.closeInnerClient, isTrue);
      await autoClient.close();
    });

    test('enforces maxResponseBytes via Content-Length fast-fail and streaming cancellation, and cleans up response streams across error paths', () async {
      final storeIri = Iri.parse(
        'https://svc_user:s3cr3t@internal.example.org/gsp',
      );
      var streamCancelledCount = 0;
      var mode = '';

      Stream<List<int>> trackedStream(
        List<List<int>> chunks, {
        bool closeAtEnd = true,
      }) {
        late final StreamController<List<int>> ctrl;
        ctrl = StreamController<List<int>>(
          onListen: () async {
            for (final c in chunks) {
              if (ctrl.isClosed) {
                return;
              }
              ctrl.add(c);
              await Future<void>.delayed(Duration.zero);
            }
            if (closeAtEnd && !ctrl.isClosed) {
              await ctrl.close();
            }
          },
          onCancel: () {
            streamCancelledCount++;
          },
        );
        return ctrl.stream;
      }

      final mock = MockClient.streaming((request, body) async {
        await body.drain<void>();
        switch (mode) {
          case 'cl-overflow':
            return http.StreamedResponse(
              trackedStream(<List<int>>[
                utf8.encode('never-read'),
              ], closeAtEnd: false),
              200,
              headers: <String, String>{
                'content-type': 'text/turtle',
                'content-length': '999999999999999999999999999',
              },
            );
          case 'stream-overflow':
            return http.StreamedResponse(
              trackedStream(<List<int>>[
                List<int>.filled(40, 0x20),
                List<int>.filled(40, 0x20),
                List<int>.filled(40, 0x20),
              ], closeAtEnd: false),
              200,
              headers: <String, String>{'content-type': 'text/turtle'},
            );
          case 'missing-ct':
            return http.StreamedResponse(
              trackedStream(<List<int>>[
                utf8.encode('ignored'),
              ], closeAtEnd: false),
              200,
            );
          case 'bad-utf8':
            return http.StreamedResponse(
              Stream<List<int>>.value(const <int>[0xFF, 0xFE]),
              200,
              headers: <String, String>{'content-type': 'text/turtle'},
            );
          case 'version-mismatch':
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode('@base <http://x/> . <s> <p> <<(<s> <p> 1)>> .\n'),
              ),
              200,
              headers: <String, String>{
                'content-type': 'text/turtle; version=1.1',
              },
            );
          case 'bad-location-self':
            return http.StreamedResponse(
              trackedStream(const <List<int>>[], closeAtEnd: false),
              201,
              headers: <String, String>{
                'location': 'https://svc_user:s3cr3t@internal.example.org/gsp',
              },
            );
          case 'bad-location-frag':
            return http.StreamedResponse(
              trackedStream(const <List<int>>[], closeAtEnd: false),
              201,
              headers: <String, String>{'location': '/gsp/g1#frag'},
            );
          case 'huge-500':
            final secretErr =
                'Failure calling https://db_admin:top_secret@db.internal/q '
                '${'x' * 2048}';
            return http.StreamedResponse(
              trackedStream(<List<int>>[
                utf8.encode(secretErr),
                List<int>.filled(2048, 0x41),
              ], closeAtEnd: false),
              500,
            );
          case 'transport-err':
            throw http.ClientException(
              'Failed connecting to https://svc_user:s3cr3t@internal.example.org/gsp',
              request.url,
            );
          default:
            return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
        }
      });

      final client = GspHttpClient(
        storeIri: storeIri,
        httpClient: mock,
        maxResponseBytes: 64,
      );
      addTearDown(client.close);

      final innerCredTarget = GspGraphTarget.named(
        Iri.parse('https://usr:pw2@other.example.org/g1'),
      );

      mode = 'cl-overflow';
      streamCancelledCount = 0;
      await expectLater(
        client.get(innerCredTarget),
        throwsA(
          isA<GraphStoreQuotaException>()
              .having((e) => e.limitName, 'limitName', 'maxResponseBytes')
              .having(
                (e) => e.redactedTarget,
                'redactedTarget',
                isNot(contains('s3cr3t')),
              )
              .having(
                (e) => e.redactedTarget,
                'redactedTarget',
                isNot(contains('pw2')),
              ),
        ),
      );
      expect(streamCancelledCount, 1);

      mode = 'stream-overflow';
      streamCancelledCount = 0;
      await expectLater(
        client.get(GspGraphTarget.defaultGraph),
        throwsA(
          isA<GraphStoreQuotaException>().having(
            (e) => e.observed,
            'observed',
            80,
          ),
        ),
      );
      expect(streamCancelledCount, 1);

      mode = 'missing-ct';
      streamCancelledCount = 0;
      await expectLater(
        client.get(GspGraphTarget.defaultGraph),
        throwsA(isA<GraphStoreFormatException>()),
      );
      expect(streamCancelledCount, 1);

      mode = 'bad-utf8';
      await expectLater(
        client.get(GspGraphTarget.defaultGraph),
        throwsA(isA<GraphStoreFormatException>()),
      );

      mode = 'version-mismatch';
      await expectLater(
        client.get(GspGraphTarget.defaultGraph),
        throwsA(isA<GraphStoreFormatException>()),
      );

      final nonEmpty = Graph([Triple(exS, exP, Literal.string('v'))]);
      mode = 'bad-location-self';
      streamCancelledCount = 0;
      await expectLater(
        client.create(nonEmpty),
        throwsA(isA<GraphStoreFormatException>()),
      );
      expect(streamCancelledCount, 1);

      mode = 'bad-location-frag';
      await expectLater(
        client.create(nonEmpty),
        throwsA(isA<GraphStoreFormatException>()),
      );

      mode = 'huge-500';
      streamCancelledCount = 0;
      await expectLater(
        client.get(innerCredTarget),
        throwsA(
          isA<GraphStoreStatusException>()
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.message, 'no s3cr3t', isNot(contains('s3cr3t')))
              .having((e) => e.message, 'no pw2', isNot(contains('pw2')))
              .having(
                (e) => e.message,
                'no top_secret',
                isNot(contains('top_secret')),
              ),
        ),
      );
      expect(streamCancelledCount, 1);

      mode = 'transport-err';
      await expectLater(
        client.get(innerCredTarget),
        throwsA(
          isA<GraphStoreTransportException>()
              .having((e) => e.message, 'no s3cr3t', isNot(contains('s3cr3t')))
              .having((e) => e.message, 'no pw2', isNot(contains('pw2'))),
        ),
      );
    });

    test('isolates storeBaseIri credentials, rejects 404 on defaultGraph, handles nullable HEAD profile, blocks redirects, enforces timeouts/headers/draining/405 Allow', () async {
      final credStoreIri = Iri.parse(
        'https://svc_user:s3cr3t@internal.example.org/gsp',
      );
      Uri? lastOutboundUrl;
      Map<String, String>? lastOutboundHeaders;
      bool? lastFollowRedirects;
      var drainedBytes = 0;
      var mode = 'cred-default-get';

      final mock = MockClient.streaming((request, body) async {
        await body.drain<void>();
        lastOutboundUrl = request.url;
        lastOutboundHeaders = CaseInsensitiveMap<String>.from(request.headers);
        lastFollowRedirects = request.followRedirects;

        switch (mode) {
          case 'cred-default-get':
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode('<#item> <https://example.org/p> "v" .\n'),
              ),
              200,
              headers: const <String, String>{'content-type': 'text/turtle'},
            );
          case 'cred-create-rel':
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              201,
              headers: const <String, String>{'location': '/gsp/g1'},
            );
          case 'cred-create-self-stripped':
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              201,
              headers: const <String, String>{
                'location': 'https://internal.example.org/gsp',
              },
            );
          case 'head-no-version':
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              200,
              headers: const <String, String>{'content-type': 'text/turtle'},
            );
          case '404':
            return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
          case '302':
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              302,
              headers: const <String, String>{
                'location': 'https://u:pw@next.example/gsp?token=SECRET#f',
              },
            );
          case '405':
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              405,
              headers: const <String, String>{'allow': ' POST , GET '},
            );
          case 'drain-8k':
            drainedBytes = 0;
            late final StreamController<List<int>> ctrl;
            ctrl = StreamController<List<int>>(
              onListen: () async {
                for (var i = 0; i < 8; i++) {
                  if (ctrl.isClosed) {
                    return;
                  }
                  drainedBytes += 1024;
                  ctrl.add(List<int>.filled(1024, 0x41));
                  await Future<void>.delayed(Duration.zero);
                }
                if (!ctrl.isClosed) {
                  await ctrl.close();
                }
              },
            );
            return http.StreamedResponse(ctrl.stream, 204);
          case 'hang':
            return Completer<http.StreamedResponse>().future;
          default:
            return http.StreamedResponse(const Stream<List<int>>.empty(), 204);
        }
      });

      // Constructor bounds & header validation:
      expect(
        () => GspHttpClient(storeIri: credStoreIri, maxGraphTriples: 0),
        throwsRangeError,
      );
      expect(
        () => GspHttpClient(
          storeIri: credStoreIri,
          requestTimeout: Duration.zero,
        ),
        throwsRangeError,
      );
      expect(
        () => GspHttpClient(
          storeIri: credStoreIri,
          defaultHeaders: const <String, String>{'Bad Header': '1'},
        ),
        throwsArgumentError,
      );

      final directCredClient = GspHttpClient(
        storeIri: credStoreIri,
        httpClient: mock,
        addressingMode: GspAddressingMode.direct,
        defaultHeaders: const <String, String>{
          'X-Tenant': 'alpha',
          'Accept': 'text/html',
        },
      );
      addTearDown(directCredClient.close);

      // 1. Default graph GET resolves relative <#item> without userInfo:
      final defG = (await directCredClient.get(
        GspGraphTarget.defaultGraph,
        headers: const <String, String>{
          'X-Tenant': 'beta',
          'accept': 'image/png',
        },
      ))!;
      expect(lastFollowRedirects, isFalse);
      expect(lastOutboundHeaders!['x-tenant'], 'beta');
      expect(
        lastOutboundHeaders!['accept'],
        'text/turtle, application/n-triples;q=0.9',
      );
      expect(
        defG.subjects.single,
        IriTerm.parse('https://internal.example.org/gsp#item'),
      );

      // 2. Direct addressing matches credential-free graph IRI while preserving wire userInfo:
      mode = 'ok';
      final g1 = Graph([Triple(exS, exP, Literal.string('v'))]);
      await directCredClient.put(
        GspGraphTarget.named(
          Iri.parse('https://internal.example.org/gsp/child'),
        ),
        g1,
        headers: const <String, String>{'content-type': 'text/html'},
      );
      expect(lastOutboundUrl!.userInfo, 'svc_user:s3cr3t');
      expect(lastOutboundUrl!.path, '/gsp/child');
      expect(
        lastOutboundHeaders!['content-type'],
        'text/turtle; charset=utf-8',
      );

      // 3. create() resolves relative Location without userInfo and rejects stripped storeBaseIri:
      mode = 'cred-create-rel';
      final minted = await directCredClient.create(g1);
      expect(minted, Iri.parse('https://internal.example.org/gsp/g1'));
      expect(minted.hasUserInfo, isFalse);

      mode = 'cred-create-self-stripped';
      await expectLater(
        directCredClient.create(g1),
        throwsA(isA<GraphStoreFormatException>()),
      );

      // 4. HEAD without version= returns GraphHeadInfo(minimumProfile: null):
      mode = 'head-no-version';
      final headNoVer = await directCredClient.head(
        GspGraphTarget.named(
          Iri.parse('https://internal.example.org/gsp/child'),
        ),
      );
      expect(headNoVer, const GraphHeadInfo());
      expect(headNoVer!.minimumProfile, isNull);

      // 5. 404 on defaultGraph throws GraphStoreStatusException(404), while namedGraph returns null / notFound:
      mode = '404';
      final namedTarget = GspGraphTarget.named(
        Iri.parse('https://internal.example.org/gsp/missing'),
      );
      expect(await directCredClient.get(namedTarget), isNull);
      expect(await directCredClient.head(namedTarget), isNull);
      expect(
        await directCredClient.delete(namedTarget),
        GraphDeleteOutcome.notFound,
      );
      for (final op in <Future<Object?> Function()>[
        () => directCredClient.get(GspGraphTarget.defaultGraph),
        () => directCredClient.head(GspGraphTarget.defaultGraph),
        () => directCredClient.delete(GspGraphTarget.defaultGraph),
      ]) {
        await expectLater(
          op(),
          throwsA(
            isA<GraphStoreStatusException>().having(
              (e) => e.statusCode,
              'statusCode',
              404,
            ),
          ),
        );
      }

      // 6. Redirect 302 blocked + sanitized Location; 405 captures sanitized Allow; 4 KiB bounded drain:
      mode = '302';
      await expectLater(
        directCredClient.get(namedTarget),
        throwsA(
          isA<GraphStoreStatusException>()
              .having((e) => e.statusCode, 'statusCode', 302)
              .having(
                (e) => e.location,
                'location',
                'https://***@next.example/gsp',
              ),
        ),
      );

      mode = '405';
      await expectLater(
        directCredClient.delete(namedTarget),
        throwsA(
          isA<GraphStoreStatusException>()
              .having((e) => e.statusCode, 'statusCode', 405)
              .having((e) => e.allow, 'allow', 'POST, GET'),
        ),
      );

      mode = 'drain-8k';
      await directCredClient.put(namedTarget, g1);
      expect(drainedBytes, lessThanOrEqualTo(5120));

      // 7. Synchronous RangeError / ArgumentError & abortable GraphStoreTimeoutException:
      expect(
        () => directCredClient.get(namedTarget, timeout: Duration.zero),
        throwsRangeError,
      );
      expect(
        () => directCredClient.get(
          namedTarget,
          headers: const <String, String>{'X-Bad': 'a\r\nb'},
        ),
        throwsArgumentError,
      );
      expect(
        () => directCredClient.create(
          g1,
          baseIri: Iri.parse('https://u:pw@example.org/store'),
        ),
        throwsArgumentError,
      );
      mode = 'hang';
      await expectLater(
        directCredClient.get(
          namedTarget,
          timeout: const Duration(milliseconds: 25),
        ),
        throwsA(isA<GraphStoreTimeoutException>()),
      );
    });

    test('detects 200 OK Content-Length premature EOF and overrun on VM while bypassing Content-Encoding: gzip', () async {
      var mode = 'shortfall';
      final turtleBytes = utf8.encode(
        '<https://example.org/s> <https://example.org/p> "ok" .\n',
      );
      final mock = MockClient.streaming((request, body) async {
        await body.drain<void>();
        switch (mode) {
          case 'shortfall':
            return http.StreamedResponse(
              Stream<List<int>>.value(turtleBytes),
              200,
              headers: <String, String>{
                'content-type': 'text/turtle',
                'content-length': '${turtleBytes.length + 32}',
              },
            );
          case 'overrun':
            return http.StreamedResponse(
              Stream<List<int>>.value(turtleBytes),
              200,
              headers: const <String, String>{
                'content-type': 'text/turtle',
                'content-length': '8',
              },
            );
          default:
            return http.StreamedResponse(
              Stream<List<int>>.value(turtleBytes),
              200,
              headers: const <String, String>{
                'content-type': 'text/turtle',
                'content-encoding': 'gzip',
                'content-length': '12',
              },
            );
        }
      });

      final client = GspHttpClient(
        storeIri: Iri.parse('https://example.org/gsp'),
        httpClient: mock,
      );
      addTearDown(client.close);

      await expectLater(
        client.get(GspGraphTarget.defaultGraph),
        throwsA(isA<GraphStoreTransportException>()),
      );

      mode = 'overrun';
      await expectLater(
        client.get(GspGraphTarget.defaultGraph),
        throwsA(isA<GraphStoreFormatException>()),
      );

      mode = 'gzip';
      final g = await client.get(GspGraphTarget.defaultGraph);
      expect(g!.length, 1);
    }, testOn: 'vm');

    test('decodes Browser CORS compressed 200 OK response where Content-Length is smaller than decompressed bytes without Content-Encoding', () async {
      final turtleBytes = utf8.encode(
        '<https://example.org/s> <https://example.org/p> "browser-cors-ok" .\n',
      );
      final mock = MockClient.streaming((request, body) async {
        await body.drain<void>();
        return http.StreamedResponse(
          Stream<List<int>>.value(turtleBytes),
          200,
          headers: const <String, String>{
            'content-type': 'text/turtle',
            'content-length': '12',
          },
        );
      });
      final client = GspHttpClient(
        storeIri: Iri.parse('https://example.org/gsp'),
        httpClient: mock,
      );
      addTearDown(client.close);
      final g = await client.get(GspGraphTarget.defaultGraph);
      expect(g!.length, 1);
    }, testOn: 'browser');
  });
}
