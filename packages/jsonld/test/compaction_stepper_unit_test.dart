import 'package:iri/iri.dart';
import 'package:jsonld/src/compact/compact_options.dart';
import 'package:jsonld/src/compact/compaction_stepper.dart';
import 'package:jsonld/src/compact/inverse_context.dart';
import 'package:jsonld/src/context/active_context.dart';
import 'package:jsonld/src/context/context_stepper.dart';
import 'package:jsonld/src/exception.dart';
import 'package:jsonld/src/input.dart';
import 'package:jsonld/src/json/json_parser.dart';
import 'package:jsonld/src/loader/document_loader.dart';
import 'package:jsonld/src/quotas.dart';
import 'package:rdf_dart/rdf_dart.dart' show BaseDirection;
import 'package:test/test.dart';

Map<String, Object?> _runSync(
  List<Map<String, Object?>> expanded,
  Object? rawContext, {
  JsonLdCompactOptions options = const JsonLdCompactOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
  Iri? remoteDocumentUrl,
}) => compactExpandedSync(
  expandedInput: expanded,
  context: JsonLdContextInput.parsed(rawContext),
  options: options,
  documentLoader: documentLoader,
  remoteDocumentUrl: remoteDocumentUrl,
  byteBudget: InputByteBudget(options.quotas.maxInputBytes),
  sessionCache: SessionContextCache(
    maxRemoteContextLoads: options.quotas.maxRemoteContextLoads,
  ),
  evaluationBudget: ContextEvaluationBudget(
    options.quotas.maxContextEvaluations,
  ),
);

ActiveContext _evalCtx(Object? localContext, {Iri? baseUrl}) =>
    ContextProcessingStepper.runSync(
      activeContext: ActiveContext.initial(baseIri: baseUrl),
      localContext: localContext,
      baseUrl: baseUrl,
      documentLoader: offlineSyncDocumentLoader,
      quotas: const JsonLdQuotas(),
      byteBudget: InputByteBudget(null),
      sessionCache: SessionContextCache(),
      evaluationBudget: ContextEvaluationBudget(null),
    );

void main() {
  group('InverseContext (§4.3), Term Selection (§4.4) & Memoization', () {
    test('skips decoupled null terms, handles TriState explicit null vs unset, and formats direction-only _rtl key', () {
      final ctx = _evalCtx(<String, Object?>{
        '@version': 1.1,
        '@direction': 'rtl',
        'disabled': null,
        'plain': <String, Object?>{
          '@id': 'https://example.org/p',
          '@direction': null,
        },
        'dirDefault': 'https://example.org/p',
        'langNull': <String, Object?>{
          '@id': 'https://example.org/q',
          '@language': null,
          '@direction': null,
        },
      });

      expect(formatDefaultLanguageDirection(ctx), '_rtl');
      final inv = InverseContext.build(ctx);

      // Decoupled `disabled: null` is absent; `_rtl` selects `dirDefault`,
      // while directionless `@none` selects `plain` (`#tdi01`, `#tdi06`):
      expect(
        inv.selectTerm(
          varIri: 'https://example.org/p',
          containers: const <String>['@none'],
          typeLanguage: '@language',
          preferredValues: const <String>['_rtl'],
        ),
        'dirDefault',
      );
      expect(
        inv.selectTerm(
          varIri: 'https://example.org/p',
          containers: const <String>['@none'],
          typeLanguage: '@language',
          preferredValues: const <String>['@null', '@none'],
        ),
        'plain',
      );
      expect(
        inv.selectTerm(
          varIri: 'https://example.org/q',
          containers: const <String>['@none'],
          typeLanguage: '@language',
          preferredValues: const <String>['@null'],
        ),
        'langNull',
      );

      final ctxEnRtl = ActiveContext(
        baseIri: null,
        originalBaseIri: null,
        defaultLanguage: 'EN',
        defaultBaseDirection: BaseDirection.rtl,
      );
      expect(formatDefaultLanguageDirection(ctxEnRtl), 'en_rtl');
    });

    test('breaks equal-length compact-IRI ties in code-point order (aa:/b vs z:a/b)', () {
      final compacted = _runSync(
        <Map<String, Object?>>[
          <String, Object?>{'@id': 'http://example.org/a/b'},
        ],
        <String, Object?>{
          '@version': 1.1,
          'z': 'http://example.org/',
          'aa': <String, Object?>{
            '@id': 'http://example.org/a',
            '@prefix': true,
          },
        },
      );
      // Both `"aa:/b"` (length 5) and `"z:a/b"` (length 5) are length 5;
      // `'a'` < `'z'` in code-point order, so `"aa:/b"` wins:
      expect(compacted['@id'], 'aa:/b');
    });

    test('memoizes InverseContext by ActiveContext.terms reference identity across 32,000 empty-@context nodes', () {
      const nodeCount = 32000;
      final nodes = List<Map<String, Object?>>.generate(
        nodeCount,
        (i) => <String, Object?>{
          '@id': 'https://example.org/item/$i',
          'https://example.org/box': <Object?>[
            <String, Object?>{
              'https://example.org/name': <Object?>[
                <String, Object?>{'@value': 'v$i'},
              ],
            },
          ],
        },
        growable: false,
      );

      final rootCtx = _evalCtx(<String, Object?>{
        '@version': 1.1,
        'box': <String, Object?>{
          '@id': 'https://example.org/box',
          '@context': <String, Object?>{},
        },
        'name': 'https://example.org/name',
      });

      final evalBudget = ContextEvaluationBudget(nodeCount + 100);
      final cache = InverseContextCache(evalBudget);
      final stepper = CompactionStepper(
        initialContext: rootCtx,
        rootElement: nodes,
        baseUrl: null,
        options: const JsonLdCompactOptions(),
        sessionCache: SessionContextCache(),
        evaluationBudget: evalBudget,
        inverseContextCache: cache,
      );

      final res = stepper.step();
      expect(res, isA<CompactionStepDone>());
      // Empty `"@context": {}` preserves `ActiveContext.terms` identity, so
      // `InverseContext` builds strictly once across all 32,000 nodes!
      expect(cache.buildCount, 1);
    });
  });

  group('CompactionStepper stack safety, errata & diagnostics', () {
    test('compacts 5,000-level deep node chain in O(1) native stack space', () {
      const depth = 5000;
      Map<String, Object?> current = <String, Object?>{
        '@id': 'https://example.org/leaf',
      };
      for (var i = 0; i < depth; i++) {
        current = <String, Object?>{
          'https://example.org/child': <Object?>[current],
        };
      }

      final out = _runSync(
        <Map<String, Object?>>[current],
        <String, Object?>{'child': 'https://example.org/child'},
      );
      expect(out.keys.first, '@context');

      Object? walk = out;
      var hops = 0;
      while (walk is Map<String, Object?> && walk.containsKey('child')) {
        walk = walk['child'];
        hops++;
      }
      expect(hops, depth);
      expect(
        walk,
        equals(<String, Object?>{'@id': 'https://example.org/leaf'}),
      );
    });

    test('enforces Step 5 rollback, pre-Step-5 activeProperty lookup (#tc013/#tc019), and post-Step-6 typeScopedContext', () {
      final out = _runSync(
        <Map<String, Object?>>[
          <String, Object?>{
            '@type': <Object?>['http://example/Foo'],
            'http://example/bar': <Object?>[
              <String, Object?>{
                '@type': <Object?>['http://example/InnerType'],
                'http://example/baz': <Object?>[
                  <String, Object?>{'@id': 'http://example/buzz'},
                ],
              },
            ],
          },
        ],
        <String, Object?>{
          '@version': 1.1,
          '@vocab': 'http://example/',
          'Foo': <String, Object?>{
            '@context': <String, Object?>{
              'bar': <String, Object?>{
                '@context': <String, Object?>{
                  'InnerType': 'http://example/InnerType',
                  'baz': <String, Object?>{'@type': '@vocab'},
                },
              },
            },
          },
        },
      );

      expect(out['@type'], 'Foo');
      expect(
        out['bar'],
        equals(<String, Object?>{'@type': 'InnerType', 'baz': 'buzz'}),
      );
    });

    test('preserves null-reset document-relative @vocab under compactToRelative: false and round-trips relative IRIs safely', () {
      final base = Iri.parse('https://example.org/dir/doc.jsonld');
      final outNoRel = _runSync(
        <Map<String, Object?>>[
          <String, Object?>{
            '@id': 'https://example.org/dir/item',
            'https://example.org/dir/ns#prop': <Object?>[
              <String, Object?>{'@value': 'ok'},
            ],
          },
        ],
        <Object?>[
          null,
          <String, Object?>{'@vocab': 'ns#'},
        ],
        options: const JsonLdCompactOptions(compactToRelative: false),
        remoteDocumentUrl: base,
      );
      expect(outNoRel['@id'], 'https://example.org/dir/item');
      expect(outNoRel['prop'], 'ok');

      // Keyword-alias collision (`"id": "@id"`) prepends `./id`, while
      // `?next=https://...` falls back to full IRI rather than mis-expanding:
      final outRelEdge = _runSync(
        <Map<String, Object?>>[
          <String, Object?>{
            '@id': 'https://example.org/dir/id',
            'https://example.org/link': <Object?>[
              <String, Object?>{
                '@id': 'https://example.org/dir/doc.jsonld?next=https://evil.example',
              },
            ],
          },
        ],
        <String, Object?>{
          'id': '@id',
          'link': <String, Object?>{
            '@id': 'https://example.org/link',
            '@type': '@id',
          },
        },
        remoteDocumentUrl: base,
      );
      expect(outRelEdge['id'], './id');
      expect(
        outRelEdge['link'],
        'https://example.org/dir/doc.jsonld?next=https://evil.example',
      );
    });

    test('handles @type: @json null/Map/uncoerced alias (#tjs06/#tjs09/#tjs11), scalar value @type, @index preservation, and {@id: null}', () {
      final jsonCoerced = _runSync(
        <Map<String, Object?>>[
          <String, Object?>{
            'https://example.org/nullJson': <Object?>[
              <String, Object?>{'@value': null, '@type': '@json'},
            ],
            'https://example.org/objJson': <Object?>[
              <String, Object?>{
                '@value': <String, Object?>{'https://example.org/nullJson': 1},
                '@type': '@json',
              },
            ],
          },
        ],
        <String, Object?>{
          '@version': 1.1,
          'nullJson': <String, Object?>{
            '@id': 'https://example.org/nullJson',
            '@type': '@json',
          },
          'objJson': <String, Object?>{
            '@id': 'https://example.org/objJson',
            '@type': '@json',
          },
        },
      );
      expect(jsonCoerced.containsKey('nullJson'), isTrue);
      expect(jsonCoerced['nullJson'], isNull);
      expect(
        jsonCoerced['objJson'],
        equals(<String, Object?>{'https://example.org/nullJson': 1}),
      );

      // Uncoerced `@type: @json` with aliased keywords (`#tjs09`) + scalar
      // value `@type` under `"@type": {"@container": "@set"}`:
      final uncoercedAndTyped = _runSync(
        <Map<String, Object?>>[
          <String, Object?>{
            '@type': <Object?>['https://example.org/Node'],
            'https://example.org/rawJson': <Object?>[
              <String, Object?>{
                '@value': <String, Object?>{'foo': 'bar'},
                '@type': '@json',
              },
            ],
            'https://example.org/typedVal': <Object?>[
              <String, Object?>{
                '@value': '42',
                '@type': 'https://example.org/dt',
                '@index': 'keepMe',
              },
            ],
            'https://example.org/nullIdRef': <Object?>[
              <String, Object?>{'@id': null},
            ],
          },
        ],
        <String, Object?>{
          '@version': 1.1,
          'value': '@value',
          'type': <String, Object?>{'@id': '@type', '@container': '@set'},
          'json': '@json',
        },
      );
      // First key is `@context`; node `@type` is an array due to `@set`,
      // while value-object `@type` stays a scalar string!
      expect(uncoercedAndTyped.keys.first, '@context');
      expect(
        uncoercedAndTyped['type'],
        equals(<Object?>['https://example.org/Node']),
      );
      expect(
        uncoercedAndTyped['https://example.org/rawJson'],
        equals(<String, Object?>{
          'value': <String, Object?>{'foo': 'bar'},
          'type': 'json',
        }),
      );
      expect(
        uncoercedAndTyped['https://example.org/typedVal'],
        equals(<String, Object?>{
          'value': '42',
          'type': 'https://example.org/dt',
          '@index': 'keepMe',
        }),
      );
      expect(
        uncoercedAndTyped['https://example.org/nullIdRef'],
        equals(<String, Object?>{'@id': null}),
      );
    });

    test('reconstructs cold-path Expanded-input jsonPointer and offendingTerm on iriConfusedWithPrefix and invalidNestValue', () {
      expect(
        () => _runSync(
          <Map<String, Object?>>[
            <String, Object?>{
              'tag:champin.net,2019:prop': <Object?>[
                <String, Object?>{'@value': 'hello'},
              ],
            },
          ],
          <String, Object?>{'tag': 'http://example.org/ns/tag/'},
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having(
                (e) => e.code,
                'code',
                JsonLdErrorCode.iriConfusedWithPrefix,
              )
              .having((e) => e.offendingTerm, 'offendingTerm', 'tag')
              .having(
                (e) => e.jsonPointer,
                'jsonPointer',
                '/0/tag:champin.net,2019:prop/0',
              ),
        ),
      );

      expect(
        () => _runSync(
          <Map<String, Object?>>[
            <String, Object?>{
              'http://example/foo': <Object?>[
                <String, Object?>{'@value': 'bar'},
              ],
            },
          ],
          <String, Object?>{
            '@version': 1.1,
            'term': <String, Object?>{
              '@id': 'http://example/foo',
              '@nest': 'unknown',
            },
          },
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having((e) => e.code, 'code', JsonLdErrorCode.invalidNestValue)
              .having((e) => e.offendingTerm, 'offendingTerm', 'unknown')
              .having(
                (e) => e.jsonPointer,
                'jsonPointer',
                '/0/http:~1~1example~1foo/0',
              ),
        ),
      );
    });
  });
}
