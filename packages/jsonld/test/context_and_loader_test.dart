import 'dart:typed_data';

import 'package:iri/iri.dart';
import 'package:jsonld/src/context/active_context.dart';
import 'package:jsonld/src/context/context_stepper.dart';
import 'package:jsonld/src/exception.dart';
import 'package:jsonld/src/input.dart';
import 'package:jsonld/src/json/json_parser.dart';
import 'package:jsonld/src/loader/document_loader.dart';
import 'package:jsonld/src/quotas.dart';
import 'package:test/test.dart';

void main() {
  group('Tier 1B JsonLdInput, RemoteDocument & DocumentLoader contracts', () {
    test('JsonLdInput and JsonLdContextInput wrappers are disjoint', () {
      const ctxIn = JsonLdContextInput.json('{}');
      expect((ctxIn as Object) is JsonLdInput, isFalse);
      const docIn = JsonLdInput.json('{}');
      expect((docIn as Object) is JsonLdContextInput, isFalse);
    });

    test('quote-aware RemoteDocument contentType parsing extracts essence and profile', () {
      final docUrl = Iri.parse('https://example.org/doc.jsonld');
      final doc = RemoteDocument.json(
        '{}',
        documentUrl: docUrl,
        contentType:
            '  Application/LD+JSON ; ext="a;profile=ignored" ; '
            'Profile="http://www.w3.org/ns/json-ld#expanded" ',
      );
      expect(doc.contentType, 'application/ld+json');
      expect(doc.profile, JsonLdProfiles.expanded);
    });

    test('RemoteDocument.utf8 and .parsed enforce defensive immutability and post-media-type validation', () {
      final docUrl = Iri.parse('https://example.org/doc');

      // Uint8List defensive copy:
      final rawBytes = Uint8List.fromList(r'{"a":1}'.codeUnits);
      final docUtf8 = RemoteDocument.utf8(rawBytes, documentUrl: docUrl);
      rawBytes[0] = 0x5B; // mutate caller buffer after construction!
      final consumed = consumeValidatedRemoteDocument(
        docUtf8,
        isRemoteContext: false,
        quotas: const JsonLdQuotas(),
        byteBudget: InputByteBudget(1024),
      );
      expect(consumed.document, equals(<String, Object?>{'a': 1}));

      // Non-Uint8List out-of-range byte (< 0 || > 255) preserved until post-media-type validation:
      final htmlOutOfRange = RemoteDocument.utf8(
        <int>[999],
        documentUrl: docUrl,
        contentType: 'text/html',
      );
      expect(
        () => consumeValidatedRemoteDocument(
          htmlOutOfRange,
          isRemoteContext: false,
          quotas: const JsonLdQuotas(),
          byteBudget: InputByteBudget(1024),
        ),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingDocumentFailed,
          ),
        ),
      );

      final jsonOutOfRange = RemoteDocument.utf8(<int>[
        999,
      ], documentUrl: docUrl);
      expect(
        () => consumeValidatedRemoteDocument(
          jsonOutOfRange,
          isRemoteContext: true,
          quotas: const JsonLdQuotas(),
          byteBudget: InputByteBudget(1024),
        ),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.loadingRemoteContextFailed,
          ),
        ),
      );

      // 32-level diamond DAG constructs in O(|V|+|E|) and aborts on consumption quota:
      Object dag = <String, Object?>{'leaf': 1};
      for (var i = 0; i < 32; i++) {
        dag = <Object?>[dag, dag];
      }
      final dagDoc = RemoteDocument.parsed(dag, documentUrl: docUrl);
      expect(
        () => consumeValidatedRemoteDocument(
          dagDoc,
          isRemoteContext: false,
          quotas: const JsonLdQuotas(maxExpandedNodes: 512),
          byteBudget: InputByteBudget(65536),
        ),
        throwsA(isA<JsonLdQuotaException>()),
      );
    });

    test('preserves custom-loader httpStatusCode and strips third-party exception cause', () {
      final target = Iri.parse('https://example.org/ctx.jsonld');

      RemoteDocument statusLoader(
        Iri url, {
        LoadDocumentOptions options = const LoadDocumentOptions(),
      }) {
        throw JsonLdProcessingException(
          code: JsonLdErrorCode.loadingRemoteContextFailed,
          httpStatusCode: 503,
          documentUrl: url.value,
        );
      }

      expect(
        () => loadAndConsumeSync(
          statusLoader,
          target,
          options: LoadDocumentOptions.contextOptions,
          isRemoteContext: true,
          quotas: const JsonLdQuotas(),
          byteBudget: InputByteBudget(1024),
        ),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.httpStatusCode,
            'httpStatusCode',
            503,
          ),
        ),
      );

      RemoteDocument thirdPartyLoader(
        Iri url, {
        LoadDocumentOptions options = const LoadDocumentOptions(),
      }) {
        throw const FormatException('RAW_SECRET_THIRD_PARTY_BUFFER');
      }

      expect(
        () => loadAndConsumeSync(
          thirdPartyLoader,
          target,
          options: LoadDocumentOptions.contextOptions,
          isRemoteContext: true,
          quotas: const JsonLdQuotas(),
          byteBudget: InputByteBudget(1024),
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having((e) => e.cause, 'cause', isNull)
              .having(
                (e) => e.toString(),
                'no third-party leak',
                isNot(contains('RAW_SECRET_THIRD_PARTY_BUFFER')),
              ),
        ),
      );
    });
  });

  group('Tier 1B ContextProcessingStepper & immutable ActiveContext', () {
    ActiveContext evalSync(
      Object? localContext, {
      ActiveContext? initial,
      Iri? baseUrl,
      SyncDocumentLoader loader = offlineSyncDocumentLoader,
      JsonLdQuotas quotas = const JsonLdQuotas(),
      JsonLdWarningCallback? onWarning,
    }) => ContextProcessingStepper.runSync(
      activeContext: initial ?? ActiveContext.initial(baseIri: baseUrl),
      localContext: localContext,
      baseUrl: baseUrl,
      documentLoader: loader,
      quotas: quotas,
      byteBudget: InputByteBudget(quotas.maxInputBytes),
      sessionCache: SessionContextCache(
        maxRemoteContextLoads: quotas.maxRemoteContextLoads,
      ),
      evaluationBudget: ContextEvaluationBudget(quotas.maxContextEvaluations),
      onWarning: onWarning,
    );

    test('deduplicates remote @context and @import per session and resolves against redirected documentUrl', () async {
      var fetchCount = 0;
      final base = Iri.parse('https://example.org/app/doc.jsonld');
      final origCtxIri = Iri.parse('https://example.org/app/ctx.jsonld');
      final redirectedCtxIri = Iri.parse(
        'https://cdn.example.org/v2/ctx.jsonld',
      );
      final importedIri = Iri.parse('https://cdn.example.org/v2/shared.jsonld');

      RemoteDocument countingLoader(
        Iri url, {
        LoadDocumentOptions options = const LoadDocumentOptions(),
      }) {
        fetchCount++;
        if (url == origCtxIri) {
          return RemoteDocument.json(
            '{"@context":{"@version":1.1,"@import":"shared.jsonld","name":"ex:name"}}',
            documentUrl: redirectedCtxIri,
          );
        }
        if (url == importedIri) {
          return RemoteDocument.json(
            '{"@context":{"ex":"https://example.org/ns#"}}',
            documentUrl: importedIri,
          );
        }
        throw JsonLdProcessingException(
          code: JsonLdErrorCode.loadingRemoteContextFailed,
          documentUrl: url.value,
        );
      }

      final sessionCache = SessionContextCache();
      final ctx = await ContextProcessingStepper.runAsync(
        activeContext: ActiveContext.initial(baseIri: base),
        localContext: <Object?>['ctx.jsonld', 'ctx.jsonld'],
        baseUrl: base,
        documentLoader: countingLoader,
        quotas: const JsonLdQuotas(),
        byteBudget: InputByteBudget(65536),
        sessionCache: sessionCache,
        evaluationBudget: ContextEvaluationBudget(1024),
      );

      // `ctx.jsonld` was referenced twice in the array, yet fetched only once (+ 1 `@import`).
      expect(fetchCount, 2);
      expect(ctx.terms['name']?.iriMapping, 'https://example.org/ns#name');
    });

    test('enforces nullification check on running result and error precedence on @propagate/@version', () {
      expect(
        () => evalSync(<Object?>[
          <String, Object?>{
            '@version': 1.1,
            '@protected': true,
            'a': 'https://example.org/a',
          },
          null,
        ]),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.invalidContextNullification,
          ),
        ),
      );

      // `[123, {"@propagate": "bad"}]` must fail on `123` (`invalidLocalContext`) first:
      expect(
        () => evalSync(<Object?>[
          123,
          <String, Object?>{'@propagate': 'bad'},
        ]),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.invalidLocalContext,
          ),
        ),
      );

      // `{"@version": 1.0, "@propagate": "bad"}` must fail on `@version` (`invalidVersionValue`) first:
      expect(
        () => evalSync(<String, Object?>{'@version': 1.0, '@propagate': 'bad'}),
        throwsA(
          isA<JsonLdProcessingException>().having(
            (e) => e.code,
            'code',
            JsonLdErrorCode.invalidVersionValue,
          ),
        ),
      );
    });

    test('supports @vocab chaining, [null, {"@import": "C.jsonld"}] scoped resets, and cyclic scoped @import termination', () {
      final base = Iri.parse('https://example.org/dir/doc.jsonld');
      final chained = evalSync(<Object?>[
        <String, Object?>{
          '@version': 1.1,
          '@vocab': 'http://example.com/vocabulary/',
        },
        <String, Object?>{'@vocab': './rel2#'},
      ], baseUrl: base);
      expect(chained.vocabMapping, 'http://example.com/vocabulary/./rel2#');

      // Scoped reset `[null, {"@import": "c.jsonld", ...}]` inside `c.jsonld`,
      // plus cyclic self-import termination even when `maxContextEvaluations: null`:
      final cIri = Iri.parse('https://example.org/dir/c.jsonld');
      final loader = InMemoryDocumentLoader(<Iri, RemoteDocument>{
        cIri: RemoteDocument.json(
          '{"@context":{'
          '"@version":1.1,'
          '"@vocab":"https://example.org/v#",'
          '"resetTerm":{"@id":"https://example.org/v#reset","@context":[null,{"@import":"c.jsonld","extra":"https://example.org/v#extra"}]}'
          '}}',
          documentUrl: cIri,
        ),
      });

      final evaluated = evalSync(
        'c.jsonld',
        baseUrl: base,
        loader: loader.call,
        quotas: const JsonLdQuotas(maxContextEvaluations: null),
      );
      expect(
        evaluated.terms['resetTerm']?.iriMapping,
        'https://example.org/v#reset',
      );
    });

    test('propagates caller exceptions from onWarning unwrapped inside Step 21.3 scoped validation', () {
      expect(
        () => evalSync(<String, Object?>{
          '@version': 1.1,
          'outer': <String, Object?>{
            '@id': 'https://example.org/outer',
            '@context': <String, Object?>{
              '@unknownFutureKw': 'https://example.org/x',
            },
          },
        }, onWarning: (w) => throw StateError('STRICT_WARNING:${w.kind.name}')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'STRICT_WARNING:keywordFormIgnored',
          ),
        ),
      );
    });

    test('enforces contextOverflow, maxRemoteContextLoads, maxContextEvaluations, and cross-URL @protected equivalence', () {
      final base = Iri.parse('https://example.org/doc.jsonld');
      final cycIri = Iri.parse('https://example.org/cyc.jsonld');
      final cycLoader = InMemoryDocumentLoader.fromJsonMap(<String, String>{
        cycIri.value: '{"@context":"cyc.jsonld"}',
      });

      expect(
        () => evalSync(
          'cyc.jsonld',
          baseUrl: base,
          loader: cycLoader.call,
          quotas: const JsonLdQuotas(maxRemoteContexts: 4),
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having((e) => e.code, 'code', JsonLdErrorCode.contextOverflow)
              .having((e) => e.isQuotaExceeded, 'isQuotaExceeded', isTrue),
        ),
      );

      // `maxRemoteContextLoads` aborts before consulting loader on N+1 distinct sibling loads:
      expect(
        () => evalSync(
          <Object?>['c1.jsonld', 'c2.jsonld', 'c3.jsonld'],
          baseUrl: base,
          loader: InMemoryDocumentLoader.fromJsonMap(<String, String>{
            'https://example.org/c1.jsonld': '{"@context":{}}',
            'https://example.org/c2.jsonld': '{"@context":{}}',
            'https://example.org/c3.jsonld': '{"@context":{}}',
          }).call,
          quotas: const JsonLdQuotas(maxRemoteContextLoads: 2),
        ),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxRemoteContextLoads,
          ),
        ),
      );

      // Non-scoped `@protected` terms defined across two distinct remote context URLs compare equal (`baseUrl == null` on non-scoped terms):
      final eqCtx = evalSync(
        <Object?>[
          'https://a.example/ctx.jsonld',
          'https://b.example/ctx.jsonld',
        ],
        baseUrl: base,
        loader: InMemoryDocumentLoader.fromJsonMap(<String, String>{
          'https://a.example/ctx.jsonld': '{"@context":{"@version":1.1,"@protected":true,"name":"https://schema.org/name"}}',
          'https://b.example/ctx.jsonld': '{"@context":{"@version":1.1,"@protected":true,"name":"https://schema.org/name"}}',
        }).call,
      );
      expect(eqCtx.terms['name']?.iriMapping, 'https://schema.org/name');
      expect(eqCtx.terms['name']?.baseUrl, isNull);
    });
  });
}
