import 'dart:convert';
import 'dart:typed_data';

import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/canonicalization.dart';
import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart';
import 'package:rfc8785/rfc8785.dart';
import 'package:test/test.dart';

void main() {
  group('Public API sync/async parity, JsonLdCodec & chunked streaming', () {
    test('parity across all 5 JsonLdInput and 4 JsonLdContextInput constructors', () async {
      expect(
        (const JsonLdContextInput.json('{}') as Object) is JsonLdInput,
        isFalse,
      );

      const rawDoc =
          '{"@id":"alice","name":"Alice","score":1e20,"zero":-0.0,"big":1e21,"claim":{"b":[1,56.0],"a":"A\\u030a"}}';
      const rawCtx =
          '{"@context":{"@version":1.1,"name":"https://schema.org/name","score":"https://example.org/score","zero":"https://example.org/zero","big":"https://example.org/big","claim":{"@id":"https://example.org/claim","@type":"@json"}}}';

      final docIri = Iri.parse('https://example.org/users/doc.jsonld');
      final ctxIri = Iri.parse('https://example.org/ctx.jsonld');
      final remoteDoc = RemoteDocument.json(
        rawDoc,
        documentUrl: docIri,
        contentType: 'application/json',
        contextUrl: ctxIri,
      );
      final loader = InMemoryDocumentLoader(<Iri, RemoteDocument>{
        docIri: remoteDoc,
        ctxIri: RemoteDocument.json(rawCtx, documentUrl: ctxIri),
      });

      final inputs = <JsonLdInput>[
        const JsonLdInput.json('XX${rawDoc}YY', 2, 2 + rawDoc.length),
        JsonLdInput.utf8(utf8.encode(rawDoc)),
        const JsonLdInput.parsed(<String, Object?>{
          '@id': 'alice',
          'name': 'Alice',
          'score': 1e20,
          'zero': -0.0,
          'big': 1e21,
          'claim': <String, Object?>{
            'b': <Object?>[1, 56.0],
            'a': 'A\u030a',
          },
        }),
      ];

      final ctxInputs = <JsonLdContextInput>[
        const JsonLdContextInput.json(rawCtx),
        JsonLdContextInput.utf8(Uint8List.fromList(utf8.encode(rawCtx))),
        const JsonLdContextInput.parsed(<String, Object?>{
          '@context': <String, Object?>{
            '@version': 1.1,
            'name': 'https://schema.org/name',
            'score': 'https://example.org/score',
            'zero': 'https://example.org/zero',
            'big': 'https://example.org/big',
            'claim': <String, Object?>{
              '@id': 'https://example.org/claim',
              '@type': '@json',
            },
          },
        }),
        JsonLdContextInput.iri(ctxIri),
      ];

      final baselineDataset = toRdf(
        JsonLdInput.iri(docIri),
        documentLoader: loader.call,
      );
      final baselineCanon = rdfc10.convert(baselineDataset);
      expect(baselineCanon, contains('<https://example.org/users/alice>'));
      expect(
        baselineCanon,
        contains(
          '"100000000000000000000"^^<http://www.w3.org/2001/XMLSchema#integer>',
        ),
      );
      expect(
        baselineCanon,
        contains('"0"^^<http://www.w3.org/2001/XMLSchema#integer>'),
      );
      expect(
        baselineCanon,
        contains('"1.0E21"^^<http://www.w3.org/2001/XMLSchema#double>'),
      );
      expect(
        RdfReasoner.rdfsFull().isConsistent(baselineDataset.defaultGraph),
        isTrue,
      );

      final asyncRemoteDs = await toRdfAsync(
        JsonLdInput.remote(remoteDoc),
        documentLoader: loader.call,
      );
      expect(rdfc10.convert(asyncRemoteDs), baselineCanon);

      for (final inp in inputs) {
        for (final ctxIn in ctxInputs) {
          final opts = JsonLdToRdfOptions(
            baseIri: docIri,
            expandContext: ctxIn,
          );
          final syncDs = toRdf(inp, options: opts, documentLoader: loader.call);
          final asyncDs = await toRdfAsync(
            inp,
            options: opts,
            documentLoader: loader.call,
          );
          expect(rdfc10.convert(syncDs), baselineCanon);
          expect(rdfc10.convert(asyncDs), baselineCanon);
        }
      }

      // Codec round-trip (`Dataset -> jsonld.encode -> jsonld.decode -> isomorphic`):
      final encodedExpanded = jsonld.encode(baselineDataset);
      final roundTripped = jsonld.decode(encodedExpanded);
      expect(areDatasetsIsomorphic(baselineDataset, roundTripped), isTrue);
    });

    test('utf8.decoder.fuse(jsonld.decoder) streams surrogate pairs and aborts mid-stream on maxInputBytes', () {
      const payload =
          '{"@id":"https://example.org/s","https://example.org/p":"😀"}';
      final rawUtf8 = utf8.encode(payload);

      // Split right inside the 4-byte UTF-8 emoji sequence AND across UTF-16 chunks:
      final streamedOut = <Dataset>[];
      final byteSink = utf8.decoder
          .fuse(
            JsonLdDecoder(quotas: JsonLdQuotas(maxInputBytes: rawUtf8.length)),
          )
          .startChunkedConversion(_DatasetCollectingSink(streamedOut));
      for (var i = 0; i < rawUtf8.length; i++) {
        byteSink.add(rawUtf8.sublist(i, i + 1));
      }
      byteSink.close();
      expect(streamedOut.single.length, 1);

      // Split a UTF-16 surrogate pair explicitly across two `String` slices:
      final strOut = <Dataset>[];
      final strSink = JsonLdDecoder(
        quotas: JsonLdQuotas(maxInputBytes: rawUtf8.length),
      ).startChunkedConversion(_DatasetCollectingSink(strOut));
      final emojiPos = payload.indexOf('😀');
      strSink
        ..addSlice(payload, 0, emojiPos + 1, false)
        ..addSlice(payload, emojiPos + 1, payload.length, true);
      expect(strOut.single.length, 1);

      // Mid-stream abort before buffering unbounded tail:
      final abortSink = const JsonLdDecoder(
        quotas: JsonLdQuotas(maxInputBytes: 16),
      ).startChunkedConversion(_DatasetCollectingSink(<Dataset>[]));
      abortSink.add('{"a":"12345"');
      expect(
        () => abortSink.add(',"b":"67890"}'),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxInputBytes,
          ),
        ),
      );
    });

    test('handles Step 4.2 scalar property-scoped context, @id: null child preservation, and reserved rdf:langString @type drop', () {
      // Step 4.2 scalar property-scoped context overriding @protected term & @base:
      final expandedScalarScope = expand(
        const JsonLdInput.json('''
{
  "@context": {
    "@version": 1.1,
    "@protected": true,
    "Foo": "https://example.org/old#Foo",
    "prop": {
      "@id": "https://example.org/prop",
      "@type": "@vocab",
      "@context": {
        "Foo": "https://example.org/new#Foo"
      }
    }
  },
  "prop": "Foo"
}
'''),
      );
      expect(
        expandedScalarScope,
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'https://example.org/prop': <Object?>[
              <String, Object?>{'@id': 'https://example.org/new#Foo'},
            ],
          },
        ]),
      );

      // Explicit `@id: null` (`@ignoreMe`) preserves valid embedded child nodes
      // while omitting null-subject edges:
      final dsNullId = toRdf(
        const JsonLdInput.json('''
{
  "@id": "@ignoreMe",
  "https://example.org/child": {
    "@id": "https://example.org/validChild",
    "https://example.org/label": "kept"
  }
}
'''),
      );
      expect(dsNullId.length, 1);
      expect(
        dsNullId.defaultGraph.triples.single.subject,
        IriTerm.parse('https://example.org/validChild'),
      );

      // Explicit `@type: rdf:langString` and `rdf:dirLangString` without
      // `@language` are omitted cleanly without crashing `Literal.typed`:
      final warnings = <JsonLdWarning>[];
      final dsReservedDt = toRdf(
        const JsonLdInput.json('''
{
  "@id": "https://example.org/s",
  "https://example.org/p1": {
    "@value": "SECRET_LANGSTRING_LEXICAL",
    "@type": "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString"
  },
  "https://example.org/p2": {
    "@value": "SECRET_DIRLANG_LEXICAL",
    "@type": "http://www.w3.org/1999/02/22-rdf-syntax-ns#dirLangString"
  }
}
'''),
        options: JsonLdToRdfOptions(onWarning: warnings.add),
      );
      expect(dsReservedDt.isEmpty, isTrue);
      expect(
        warnings.map((w) => w.kind),
        equals(<JsonLdWarningKind>[
          JsonLdWarningKind.malformedDatatypeDropped,
          JsonLdWarningKind.malformedDatatypeDropped,
        ]),
      );
    });
  });

  group('Stack safety, DoS quotas & @type: @json totality', () {
    test('5,000-level nested node and @list expansion/toRdf run in O(1) call stack', () {
      const depth = 5000;
      final sb = StringBuffer(
        '{"@context":{"p":{"@id":"https://example.org/p"}}',
      );
      for (var i = 0; i < depth; i++) {
        sb.write(',"p":{"@id":"https://example.org/n$i"');
      }
      sb.write('}' * (depth + 1));

      final quotas = const JsonLdQuotas(
        maxNestingDepth: depth + 16,
        maxExpandedNodes: depth + 16,
        maxQuads: depth + 16,
      );
      final ds = toRdf(
        JsonLdInput.json(sb.toString()),
        options: JsonLdToRdfOptions(quotas: quotas),
      );
      expect(ds.length, depth);

      // 5,000-level nested `@list` (`[[...["leaf"]...]]`) under JSON-LD 1.1:
      final listSb = StringBuffer(
        '{"@context":{"@version":1.1,"p":{"@id":"https://example.org/p","@container":"@list"}},'
        '"@id":"https://example.org/root","p":',
      );
      listSb
        ..write('[' * depth)
        ..write('"leaf"')
        ..write(']' * depth)
        ..write('}');

      final listQuotas = const JsonLdQuotas(
        maxNestingDepth: depth * 2 + 32,
        maxExpandedNodes: depth * 2 + 32,
        maxQuads: depth * 2 + 32,
      );
      final listDs = toRdf(
        JsonLdInput.json(listSb.toString()),
        options: JsonLdToRdfOptions(quotas: listQuotas),
      );
      expect(listDs.length, 1 + depth * 2);

      // Verify `JsonLdEncoder(ordered: true)` folds and serializes the
      // 5,000-deep `rdf:List` chain in `O(1)` call stack as well:
      final encodedList = JsonLdEncoder(
        ordered: true,
        quotas: listQuotas,
      ).convert(listDs);
      expect(encodedList, contains('"@value":"leaf"'));
    });

    test('aborts diamond DAGs, container bombs, scoped-context bombs, sibling loads, IRI prefix bombs, and pre-drop #twf* maxQuads', () {
      // 32-level numeric-leaf `.parsed` diamond DAG:
      Object numDag = 42;
      for (var i = 0; i < 32; i++) {
        numDag = <Object?>[numDag, numDag];
      }
      expect(
        () => expand(JsonLdInput.parsed(numDag)),
        throwsA(isA<JsonLdQuotaException>()),
      );

      // High-density `[{},{},...]` `@type: @json` container bomb:
      final manyEmptyObjs = '[${List<String>.filled(200, '{}').join(',')}]';
      expect(
        () => expand(
          JsonLdInput.json(
            '{"https://example.org/j":{"@value":$manyEmptyObjs,"@type":"@json"}}',
          ),
          options: const JsonLdExpandOptions(
            quotas: JsonLdQuotas(maxExpandedNodes: 100),
          ),
        ),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxExpandedNodes,
          ),
        ),
      );

      // Inline `@propagate: false` scoped-context bomb:
      final bomb = <String, Object?>{
        '@context': <String, Object?>{
          '@version': 1.1,
          'a': <String, Object?>{
            '@id': 'https://example.org/a',
            '@context': <String, Object?>{
              '@propagate': false,
              'b': 'https://example.org/b',
            },
          },
        },
        'a': List<Object?>.generate(60, (_) => <String, Object?>{'b': 'v'}),
      };
      expect(
        () => expand(
          JsonLdInput.parsed(bomb),
          options: const JsonLdExpandOptions(
            quotas: JsonLdQuotas(maxContextEvaluations: 20),
          ),
        ),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxContextEvaluations,
          ),
        ),
      );

      // 1,000-sibling distinct remote-context fan-out aborted before 1,000 loads:
      var loadCalls = 0;
      RemoteDocument fanoutLoader(
        Iri url, {
        LoadDocumentOptions options = const LoadDocumentOptions(),
      }) {
        loadCalls++;
        return RemoteDocument.json('{"@context":{}}', documentUrl: url);
      }

      final siblings = <Object?>[
        for (var i = 0; i < 1000; i++)
          <String, Object?>{'@context': 'https://example.org/c$i.jsonld'},
      ];
      expect(
        () => expand(
          JsonLdInput.parsed(siblings),
          documentLoader: fanoutLoader,
          options: const JsonLdExpandOptions(
            quotas: JsonLdQuotas(maxRemoteContextLoads: 10),
          ),
        ),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxRemoteContextLoads,
          ),
        ),
      );
      expect(loadCalls, 10);

      // `maxExpandedIriLength` prefix bomb:
      expect(
        () => expand(
          JsonLdInput.parsed(<String, Object?>{
            '@context': <String, Object?>{
              'p': 'https://example.org/${'a' * 200}/',
            },
            'p:item': 'x',
          }),
          options: const JsonLdExpandOptions(
            quotas: JsonLdQuotas(maxExpandedIriLength: 100),
          ),
        ),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxExpandedIriLength,
          ),
        ),
      );

      // Pre-drop `#twf*` `maxQuads` enforcement (dropped relative statements still charge `maxQuads`):
      expect(
        () => toRdf(
          JsonLdInput.parsed(<String, Object?>{
            '@id': 'relative-dropped-subject',
            'https://example.org/p': <Object?>['1', '2', '3', '4', '5'],
          }),
          options: const JsonLdToRdfOptions(quotas: JsonLdQuotas(maxQuads: 3)),
        ),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxQuads,
          ),
        ),
      );
    });

    test('enforces uniform allowJsonNoncharacters totality and control-escaped JCS expansion across expand, toRdf, and fromRdf', () {
      const noncharDoc =
          '{"https://example.org/j":{"@value":{"k":"\\uFFFE"},"@type":"@json"}}';

      expect(
        () => expand(const JsonLdInput.json(noncharDoc)),
        throwsA(
          isA<JsonLdProcessingException>()
              .having((e) => e.code, 'code', JsonLdErrorCode.invalidJsonLiteral)
              .having(
                (e) => e.message,
                'mentions allowJsonNoncharacters',
                contains('allowJsonNoncharacters: true'),
              ),
        ),
      );
      expect(
        () => toRdf(const JsonLdInput.json(noncharDoc)),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.invalidJsonLiteral,
          ),
        ),
      );

      final expandedPermissive = expand(
        const JsonLdInput.json(noncharDoc),
        options: const JsonLdExpandOptions(allowJsonNoncharacters: true),
      );
      final dsPermissive = toRdf(
        JsonLdInput.parsed(expandedPermissive),
        options: const JsonLdToRdfOptions(allowJsonNoncharacters: true),
      );
      expect(dsPermissive.length, 1);

      // Control-escaped `\u0000`-heavy `@type: @json` (expanding 6x in canonical
      // JCS output) succeeds and never leaks raw `JcsException`:
      final controlHeavy = <String, Object?>{
        'https://example.org/j': <String, Object?>{
          '@value': '\u0000' * 128,
          '@type': '@json',
        },
      };
      final dsCtrl = toRdf(JsonLdInput.parsed(controlHeavy));
      expect(dsCtrl.length, 1);
      expect(
        () => jcsIJson.encode(expand(JsonLdInput.parsed(controlHeavy))),
        returnsNormally,
      );
    });
  });

  group('Secret-redaction canary suite across all exception & warning paths', () {
    test('leaks zero private JWK scalars, credentials, query tokens, fragments, or Bidi_Control chars', () {
      const secretScalar = 'PRIVATE_JWK_CANARY_441';
      const secretPass = 'USER_PASS_CANARY_552';
      const secretQuery = 'SECRET_TOKEN_992';
      const secretFrag = 'FRAG_CANARY_331';

      void assertScrubbed(Object errOrWarn) {
        final dump = errOrWarn.toString();
        expect(dump, isNot(contains(secretScalar)));
        expect(dump, isNot(contains(secretPass)));
        expect(dump, isNot(contains(secretQuery)));
        expect(dump, isNot(contains(secretFrag)));
        expect(dump, isNot(contains('\u202E')));
        if (errOrWarn is FormatException) {
          expect(errOrWarn.source, isNull);
        }
      }

      // 1. Syntax failure inside document carrying private JWK scalar:
      try {
        jsonld.decode('{"privateKeyMultibase":"$secretScalar", "broken": ]');
        fail('Expected JsonLdSyntaxException');
      } on JsonLdException catch (e) {
        assertScrubbed(e);
      }

      // 2. Processing failure with credentialed RFC 6901 JSON pointer + query/fragment URLs:
      try {
        expand(
          const JsonLdInput.json('''
{
  "https://admin:$secretPass@vc.example/prop?api_key=$secretQuery#$secretFrag": {
    "@id": 12345,
    "secret": "$secretScalar"
  }
}
'''),
          options: JsonLdExpandOptions(
            baseIri: Iri.parse(
              'https://user:$secretPass@vc.example/doc?\u202Eapi_key=$secretQuery#$secretFrag',
            ),
          ),
        );
        fail('Expected JsonLdProcessingException');
      } on JsonLdProcessingException catch (e) {
        assertScrubbed(e);
        expect(e.jsonPointer, contains('https:~1~1***@vc.example~1prop'));
      }

      // 3. Relative context reference with `?api_key=...` failing offline loader:
      try {
        toRdf(
          const JsonLdInput.json(
            '{"@context":"v1.jsonld?api_key=$secretQuery#$secretFrag","secret":"$secretScalar"}',
          ),
          options: JsonLdToRdfOptions(
            baseIri: Iri.parse('https://vc.example/credentials/1'),
          ),
        );
        fail('Expected JsonLdProcessingException');
      } on JsonLdProcessingException catch (e) {
        assertScrubbed(e);
      }

      // 4. Exhaustive `switch` over all 4 `sealed class JsonLdException` branches:
      String classify(JsonLdException e) => switch (e) {
        JsonLdSyntaxException() => 'syntax',
        JsonLdProcessingException() => 'processing:${e.code.code}',
        JsonLdQuotaException() => 'quota:${e.quota.name}',
        JsonLdProfileException() => 'profile:${e.detectedProfile.label}',
      };
      expect(classify(JsonLdSyntaxException('bad')), 'syntax');

      // 5. Silent-drop `JsonLdWarning` redaction on relative & credentialed IRIs:
      final capturedWarnings = <JsonLdWarning>[];
      toRdf(
        const JsonLdInput.json(
          '{"@id":"relative?api_key=$secretQuery#$secretFrag","https://u:$secretPass@ex.org/a b?k=$secretQuery":"$secretScalar"}',
        ),
        options: JsonLdToRdfOptions(onWarning: capturedWarnings.add),
      );
      expect(capturedWarnings, isNotEmpty);
      for (final w in capturedWarnings) {
        assertScrubbed(w);
      }
    });
  });
}

final class _DatasetCollectingSink implements Sink<Dataset> {
  final List<Dataset> out;
  _DatasetCollectingSink(this.out);

  @override
  void add(Dataset data) => out.add(data);

  @override
  void close() {}
}
