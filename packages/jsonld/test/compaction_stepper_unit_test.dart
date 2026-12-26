import 'package:iri/iri.dart';
import 'package:jsonld/src/compact/compact_options.dart';
import 'package:jsonld/src/compact/compaction_stepper.dart';
import 'package:jsonld/src/compact/inverse_context.dart';
import 'package:jsonld/src/context/active_context.dart';
import 'package:jsonld/src/context/context_stepper.dart';
import 'package:jsonld/src/exception.dart';
import 'package:jsonld/src/expand/expansion_stepper.dart';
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

  group('Frame Expansion (expandFrameWithMetadata*) & LoadDocumentOptions.frameOptions', () {
    ExpandedFrameMetadata expandFrameSync(
      JsonLdInput frameInput, {
      Iri? baseIri,
      bool allowJsonNoncharacters = false,
      JsonLdQuotas quotas = const JsonLdQuotas(),
      JsonLdWarningCallback? onWarning,
      SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
    }) => expandFrameWithMetadataSync(
      frameInput,
      baseIri: baseIri,
      allowJsonNoncharacters: allowJsonNoncharacters,
      quotas: quotas,
      onWarning: onWarning,
      documentLoader: documentLoader,
      byteBudget: InputByteBudget(quotas.maxInputBytes),
      sessionCache: SessionContextCache(
        maxRemoteContextLoads: quotas.maxRemoteContextLoads,
      ),
      evaluationBudget: ContextEvaluationBudget(quotas.maxContextEvaluations),
    );

    Future<ExpandedFrameMetadata> expandFrameAsync(
      JsonLdInput frameInput, {
      Iri? baseIri,
      SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
    }) => expandFrameWithMetadataAsync(
      frameInput,
      baseIri: baseIri,
      allowJsonNoncharacters: false,
      quotas: const JsonLdQuotas(),
      onWarning: null,
      documentLoader: documentLoader,
      byteBudget: InputByteBudget(null),
      sessionCache: SessionContextCache(),
      evaluationBudget: ContextEvaluationBudget(null),
    );

    test('advertises LoadDocumentOptions.frameOptions, detects pre-unwrap hadTopLevelGraph, rejects non-Map frames, and composes extractedContext', () async {
      expect(LoadDocumentOptions.frameOptions.profile, JsonLdProfiles.frame);
      expect(
        LoadDocumentOptions.frameOptions.requestProfiles,
        equals(const <String>[JsonLdProfiles.frame]),
      );

      final frameUrl = Iri.parse('https://frames.example.org/v1/f.json');
      final linkCtxUrl = Iri.parse('https://frames.example.org/ctx.jsonld');
      LoadDocumentOptions? capturedOptions;

      RemoteDocument loader(
        Iri url, {
        LoadDocumentOptions options = const LoadDocumentOptions(),
      }) {
        if (url == frameUrl) {
          capturedOptions = options;
          return RemoteDocument.json(
            '{"@context": {"ex": "http://example.org/"}, "@graph": {"ex:p": {}}}',
            documentUrl: frameUrl,
            contentType: 'application/json',
            contextUrl: linkCtxUrl,
          );
        }
        if (url == linkCtxUrl) {
          return RemoteDocument.json(
            '{"@context": {"@version": 1.1}}',
            documentUrl: linkCtxUrl,
          );
        }
        throw StateError('Unexpected IRI: $url');
      }

      final syncMeta = expandFrameSync(
        JsonLdInput.iri(frameUrl),
        documentLoader: loader,
      );
      expect(capturedOptions?.profile, JsonLdProfiles.frame);
      expect(
        capturedOptions?.requestProfiles,
        equals(const <String>[JsonLdProfiles.frame]),
      );
      expect(syncMeta.remoteFrameUrl, frameUrl);
      expect(syncMeta.hadTopLevelGraph, isTrue);
      expect(
        syncMeta.extractedContext,
        equals(<Object?>[
          linkCtxUrl.value,
          <String, Object?>{'ex': 'http://example.org/'},
        ]),
      );
      expect(
        syncMeta.expanded,
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'http://example.org/p': <Object?>[<String, Object?>{}],
          },
        ]),
      );

      final asyncMeta = await expandFrameAsync(
        JsonLdInput.iri(frameUrl),
        documentLoader: loader,
      );
      expect(asyncMeta.hadTopLevelGraph, isTrue);
      expect(asyncMeta.extractedContext, equals(syncMeta.extractedContext));
      expect(asyncMeta.expanded, equals(syncMeta.expanded));

      // Absent `@context` defaults `extractedContext` to empty map `{}` and
      // retains `{}` at root:
      final emptyMeta = expandFrameSync(const JsonLdInput.json('{}'));
      expect(emptyMeta.hadTopLevelGraph, isFalse);
      expect(emptyMeta.extractedContext, equals(const <String, Object?>{}));
      expect(
        emptyMeta.expanded,
        equals(<Map<String, Object?>>[<String, Object?>{}]),
      );

      // Non-Map root values throw `invalidFrame`:
      for (final raw in const <String>['[]', 'null', 'true', '42', '"str"']) {
        expect(
          () => expandFrameSync(JsonLdInput.json(raw)),
          throwsA(
            isA<JsonLdProcessingException>().having(
              (e) => e.code,
              'code',
              JsonLdErrorCode.invalidFrame,
            ),
          ),
        );
      }
    });

    test('validates @id/@type blank-node rejection, @embed aliases without keywordFormIgnored warnings, string boolean flags, and unpermitted keyword drops', () {
      final warnings = <JsonLdWarning>[];
      expect(
        () => expandFrameSync(
          const JsonLdInput.json('{"@id": "_:b0"}'),
          onWarning: warnings.add,
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having((e) => e.code, 'code', JsonLdErrorCode.invalidFrame)
              .having((e) => e.jsonPointer, 'jsonPointer', '/@id'),
        ),
      );
      expect(
        () => expandFrameSync(
          const JsonLdInput.json('{"@type": ["http://example.org/T", "_:b0"]}'),
          onWarning: warnings.add,
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having((e) => e.code, 'code', JsonLdErrorCode.invalidFrame)
              .having((e) => e.jsonPointer, 'jsonPointer', '/@type'),
        ),
      );
      expect(
        () => expandFrameSync(
          const JsonLdInput.json('{"@type": {"@default": "_:b0"}}'),
          onWarning: warnings.add,
        ),
        throwsA(
          isA<JsonLdProcessingException>()
              .having((e) => e.code, 'code', JsonLdErrorCode.invalidFrame)
              .having((e) => e.jsonPointer, 'jsonPointer', '/@type'),
        ),
      );
      for (final badEmbed in const <String>[
        '"@sometimes"',
        '"@first"',
        '"@last"',
        '"true"',
        '123',
        '[]',
      ]) {
        expect(
          () => expandFrameSync(
            JsonLdInput.json('{"@embed": $badEmbed}'),
            onWarning: warnings.add,
          ),
          throwsA(
            isA<JsonLdProcessingException>()
                .having(
                  (e) => e.code,
                  'code',
                  JsonLdErrorCode.invalidEmbedValue,
                )
                .having((e) => e.jsonPointer, 'jsonPointer', '/@embed'),
          ),
        );
      }
      // Invalid `@`-tokens under `@embed` must not emit `keywordFormIgnored`!
      expect(warnings, isEmpty);

      final expanded = expandFrameSync(
        const JsonLdInput.json('''
        {
          "@context": {
            "@version": 1.1,
            "ex": "http://example.org/",
            "alwaysAlias": "@always",
            "nestBox": "@nest",
            "byId": {"@id": "ex:byId", "@container": "@id"}
          },
          "@preserve": "dropped",
          "@vocab": "http://dropped.example/",
          "@embed": "alwaysAlias",
          "@explicit": "true",
          "@omitDefault": ["false"],
          "@requireAll": true,
          "@type": {"@default": "ex:FallbackType"},
          "nestBox": {
            "ex:info": {"@value": {}, "@type": "@json"},
            "ex:val": {
              "@value": ["a", "b"],
              "@type": [],
              "@language": {},
              "@default": "@null",
              "@omitDefault": "true"
            },
            "ex:list": {
              "@list": [{}],
              "@default": ["@null", "item"],
              "@omitDefault": false
            }
          },
          "byId": {
            "http://example.org/n1": {"@embed": false}
          }
        }
        '''),
      ).expanded.single;

      expect(expanded.containsKey('@preserve'), isFalse);
      expect(expanded.containsKey('@vocab'), isFalse);
      expect(expanded['@embed'], equals(<Object?>['@always']));
      expect(expanded['@explicit'], equals(<Object?>[true]));
      expect(expanded['@omitDefault'], equals(<Object?>[false]));
      expect(expanded['@requireAll'], equals(<Object?>[true]));
      expect(
        expanded['@type'],
        equals(<Object?>[
          <String, Object?>{
            '@default': <String>['http://example.org/FallbackType'],
          },
        ]),
      );
      expect(
        expanded['http://example.org/info'],
        equals(<Object?>[
          <String, Object?>{
            '@value': <String, Object?>{},
            '@type': <Object?>['@json'],
          },
        ]),
      );
      expect(
        expanded['http://example.org/val'],
        equals(<Object?>[
          <String, Object?>{
            '@value': <Object?>['a', 'b'],
            '@type': <Object?>[],
            '@language': <Object?>[<String, Object?>{}],
            '@default': <Object?>['@null'],
            '@omitDefault': <Object?>[true],
          },
        ]),
      );
      expect(
        expanded['http://example.org/list'],
        equals(<Object?>[
          <String, Object?>{
            '@list': <Object?>[<String, Object?>{}],
            '@default': <Object?>[
              '@null',
              <String, Object?>{'@value': 'item'},
            ],
            '@omitDefault': <Object?>[false],
          },
        ]),
      );
      expect(
        expanded['http://example.org/byId'],
        equals(<Object?>[
          <String, Object?>{
            '@id': 'http://example.org/n1',
            '@embed': <Object?>['@never'],
          },
        ]),
      );
    });

    test('preserves bare @null under active @language and applies enclosing-property @type/@id/scoped-context coercion on @default values without double context evaluation', () {
      final expanded = expandFrameSync(
        JsonLdInput.json('''
        {
          "@context": {
            "@version": 1.1,
            "@language": "en",
            "ex": "http://example.org/",
            "nullAlias": "@null",
            "homepage": {"@id": "ex:homepage", "@type": "@id"},
            "age": {"@id": "ex:age", "@type": "ex:int"},
            "scoped": {
              "@id": "ex:scoped",
              "@context": {
                "@base": "sub/",
                "@propagate": false,
                "inner": {"@id": "ex:inner", "@type": "@id"}
              }
            }
          },
          "ex:title": {"@default": "@null"},
          "ex:tags": {"@default": ["nullAlias", "hello"]},
          "homepage": {"@default": "about"},
          "age": {"@default": "42"},
          "scoped": {"@default": {"inner": "leaf"}}
        }
        '''),
        baseIri: Iri.parse('https://data.example.org/root/doc.jsonld'),
      ).expanded.single;

      expect(
        expanded['http://example.org/title'],
        equals(<Object?>[
          <String, Object?>{
            '@default': <Object?>['@null'],
          },
        ]),
      );
      expect(
        expanded['http://example.org/tags'],
        equals(<Object?>[
          <String, Object?>{
            '@default': <Object?>[
              '@null',
              <String, Object?>{'@value': 'hello', '@language': 'en'},
            ],
          },
        ]),
      );
      expect(
        expanded['http://example.org/homepage'],
        equals(<Object?>[
          <String, Object?>{
            '@default': <Object?>[
              <String, Object?>{'@id': 'https://data.example.org/root/about'},
            ],
          },
        ]),
      );
      expect(
        expanded['http://example.org/age'],
        equals(<Object?>[
          <String, Object?>{
            '@default': <Object?>[
              <String, Object?>{
                '@value': '42',
                '@type': 'http://example.org/int',
              },
            ],
          },
        ]),
      );
      // Verify relative `@base: "sub/"` inside property-scoped context ran once
      // (`.../root/sub/leaf`, NOT `.../root/sub/sub/leaf`):
      expect(
        expanded['http://example.org/scoped'],
        equals(<Object?>[
          <String, Object?>{
            '@default': <Object?>[
              <String, Object?>{
                'http://example.org/inner': <Object?>[
                  <String, Object?>{
                    '@id': 'https://data.example.org/root/sub/leaf',
                  },
                ],
              },
            ],
          },
        ]),
      );
    });
  });

  group('runRawCompaction*, @preserve containers, opaqueJsonContainers & ActiveContext.baseDisposition', () {
    RawCompactionOutcome rawCompactSync(
      Object? expandedInput,
      Object? unwrappedContext, {
      Iri? contextBaseUrl,
      Iri? documentBaseIri,
      JsonLdCompactOptions options = const JsonLdCompactOptions(),
      SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
      Set<Object>? opaqueJsonContainers,
    }) => runRawCompactionSync(
      expandedInput: expandedInput,
      unwrappedContext: unwrappedContext,
      contextBaseUrl: contextBaseUrl,
      documentBaseIri: documentBaseIri,
      options: options,
      documentLoader: documentLoader,
      byteBudget: InputByteBudget(options.quotas.maxInputBytes),
      sessionCache: SessionContextCache(
        maxRemoteContextLoads: options.quotas.maxRemoteContextLoads,
      ),
      evaluationBudget: ContextEvaluationBudget(
        options.quotas.maxContextEvaluations,
      ),
      opaqueJsonContainers: opaqueJsonContainers,
    );

    test('normalizes omitted sentinel to null, reports compactedGraphKey, and records dual-site opaqueJsonContainers', () async {
      final omitted = rawCompactSync(null, <String, Object?>{
        'items': '@graph',
      });
      expect(omitted.rawCompacted, isNull);
      expect(omitted.compactedGraphKey, 'items');

      final asyncOmitted = await runRawCompactionAsync(
        expandedInput: null,
        unwrappedContext: <String, Object?>{'items': '@graph'},
        contextBaseUrl: null,
        documentBaseIri: null,
        options: const JsonLdCompactOptions(),
        documentLoader: offlineAsyncDocumentLoader,
        byteBudget: InputByteBudget(null),
        sessionCache: SessionContextCache(),
        evaluationBudget: ContextEvaluationBudget(null),
      );
      expect(asyncOmitted.rawCompacted, isNull);
      expect(asyncOmitted.compactedGraphKey, 'items');

      final opaque = Set<Object>.identity();
      final out =
          rawCompactSync(
                <Object?>[
                  <String, Object?>{
                    'https://example.org/coerced': <Object?>[
                      <String, Object?>{
                        '@value': <String, Object?>{'@preserve': '@null'},
                        '@type': '@json',
                      },
                    ],
                    'https://example.org/uncoerced': <Object?>[
                      <String, Object?>{
                        '@value': <Object?>['@null'],
                        '@type': '@json',
                      },
                    ],
                  },
                ],
                <String, Object?>{
                  '@version': 1.1,
                  'coerced': <String, Object?>{
                    '@id': 'https://example.org/coerced',
                    '@type': '@json',
                  },
                  'val': '@value',
                  'typ': '@type',
                  'js': '@json',
                },
                opaqueJsonContainers: opaque,
              ).rawCompacted
              as Map<String, Object?>;

      final coercedPayload = out['coerced']!;
      final uncoercedVal =
          (out['https://example.org/uncoerced']
              as Map<String, Object?>)['val']!;
      expect(opaque.contains(coercedPayload), isTrue);
      expect(opaque.contains(uncoercedVal), isTrue);
    });

    test('compacts @preserve @null, {}, [], mixed ["@null", "foo"], and non-null defaults across @type-scoped and all @container modes', () {
      final ctx = <String, Object?>{
        '@version': 1.1,
        'ex': 'https://example.org/',
        'Typed': <String, Object?>{
          '@id': 'ex:Typed',
          '@context': <String, Object?>{
            'scopedUrl': <String, Object?>{'@id': 'ex:url', '@type': 'ex:URL'},
          },
        },
        'pSet': <String, Object?>{'@id': 'ex:pSet', '@container': '@set'},
        'pLang': <String, Object?>{
          '@id': 'ex:pLang',
          '@container': '@language',
        },
        'pList': <String, Object?>{'@id': 'ex:pList', '@container': '@list'},
        'pIdx': <String, Object?>{'@id': 'ex:pIdx', '@container': '@index'},
        'pId': <String, Object?>{'@id': 'ex:pId', '@container': '@id'},
        'pType': <String, Object?>{'@id': 'ex:pType', '@container': '@type'},
        'pGraph': <String, Object?>{'@id': 'ex:pGraph', '@container': '@graph'},
        'pEmpty': 'ex:pEmpty',
        'pMixed': 'ex:pMixed',
      };

      // 1. `@null` defaults select every container/scoped term and bypass
      // Step 12.8.9 container-map `@none` bucketing:
      final nullDefaults =
          rawCompactSync(<Object?>[
                <String, Object?>{
                  '@type': <Object?>['https://example.org/Typed'],
                  'https://example.org/url': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>['@null'],
                    },
                  ],
                  'https://example.org/pSet': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>['@null'],
                    },
                  ],
                  'https://example.org/pLang': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>['@null'],
                    },
                  ],
                  'https://example.org/pList': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>['@null'],
                    },
                  ],
                  'https://example.org/pIdx': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>['@null'],
                    },
                  ],
                  'https://example.org/pId': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>['@null'],
                    },
                  ],
                  'https://example.org/pType': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>['@null'],
                    },
                  ],
                  'https://example.org/pGraph': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>['@null'],
                    },
                  ],
                  'https://example.org/pEmpty': <Object?>[
                    <String, Object?>{'@preserve': <Object?>[]},
                  ],
                  'https://example.org/pMixed': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>[
                        '@null',
                        <String, Object?>{'@value': 'foo'},
                      ],
                    },
                  ],
                },
              ], ctx).rawCompacted
              as Map<String, Object?>;

      expect(nullDefaults['@type'], 'Typed');
      expect(
        nullDefaults['scopedUrl'],
        equals(<String, Object?>{'@preserve': '@null'}),
      );
      expect(
        nullDefaults['pSet'],
        equals(<Object?>[
          <String, Object?>{
            '@preserve': <Object?>['@null'],
          },
        ]),
      );
      expect(
        nullDefaults['pLang'],
        equals(<String, Object?>{'@preserve': '@null'}),
      );
      expect(
        nullDefaults['pList'],
        equals(<String, Object?>{
          '@preserve': <Object?>['@null'],
        }),
      );
      expect(
        nullDefaults['pIdx'],
        equals(<String, Object?>{'@preserve': '@null'}),
      );
      expect(
        nullDefaults['pId'],
        equals(<String, Object?>{'@preserve': '@null'}),
      );
      expect(
        nullDefaults['pType'],
        equals(<String, Object?>{'@preserve': '@null'}),
      );
      expect(
        nullDefaults['pGraph'],
        equals(<String, Object?>{'@preserve': '@null'}),
      );
      expect(nullDefaults['pEmpty'], equals(<Object?>[]));
      expect(
        nullDefaults['pMixed'],
        equals(<Object?>[
          <String, Object?>{'@preserve': '@null'},
          'foo',
        ]),
      );

      // 2. Empty `{}` defaults select terms and bypass Step 12.8.9 bucketing,
      // while non-null defaults splice pre-Step-12.7 and compact natively:
      final nonNullAndEmptyObj =
          rawCompactSync(<Object?>[
                <String, Object?>{
                  '@type': <Object?>['https://example.org/Typed'],
                  'https://example.org/url': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>[
                        <String, Object?>{
                          '@value': 'https://example.com',
                          '@type': 'https://example.org/URL',
                        },
                      ],
                    },
                  ],
                  'https://example.org/pLang': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>[
                        <String, Object?>{'@value': 'hello', '@language': 'en'},
                      ],
                    },
                  ],
                  'https://example.org/pIdx': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>[<String, Object?>{}],
                    },
                  ],
                  'https://example.org/pList': <Object?>[
                    <String, Object?>{
                      '@preserve': <Object?>[
                        <String, Object?>{
                          '@list': <Object?>[
                            <String, Object?>{'@value': 'a'},
                            <String, Object?>{'@value': 'b'},
                          ],
                        },
                      ],
                    },
                  ],
                },
              ], ctx).rawCompacted
              as Map<String, Object?>;

      expect(nonNullAndEmptyObj['scopedUrl'], 'https://example.com');
      expect(
        nonNullAndEmptyObj['pLang'],
        equals(<String, Object?>{'en': 'hello'}),
      );
      expect(
        nonNullAndEmptyObj['pIdx'],
        equals(<String, Object?>{'@preserve': <String, Object?>{}}),
      );
      expect(nonNullAndEmptyObj['pList'], equals(<Object?>['a', 'b']));
    });

    test('separates contextBaseUrl from documentBaseIri across relative @base, null resets, remote null resets, @propagate: false, and Step 21.3 isolation', () {
      final frameBase = Iri.parse('https://frames.example.net/v1/item.jsonld');
      final dataBase = Iri.parse('https://data.example.org/records/doc.jsonld');
      final optBase = Iri.parse('https://override.example.com/api/root');
      final remoteNullUrl = Iri.parse(
        'https://frames.example.net/ctx/reset.jsonld',
      );
      final remoteTermsUrl = Iri.parse(
        'https://frames.example.net/ctx/terms.jsonld',
      );

      final loader = InMemoryDocumentLoader.fromJsonMap(<String, String>{
        remoteNullUrl.value: '{"@context": null}',
        remoteTermsUrl.value: '{"@context": {"@base": "https://ignored.remote/", "name": "http://schema.org/name"}}',
      });

      final sampleNode = <Object?>[
        <String, Object?>{
          '@id': 'https://data.example.org/records/42',
          'http://schema.org/name': <Object?>[
            <String, Object?>{'@value': 'Widget'},
          ],
          'http://schema.org/child': <Object?>[
            <String, Object?>{
              '@id': 'https://data.example.org/records/child-1',
            },
          ],
        },
      ];

      // 1. Untouched `@base` + relative remote `@context` (`../ctx/terms.jsonld`)
      // + speculative Step 21.3 term-scoped `"@context": {"@base": ...}` &
      // `"@context": null` (which must NOT pollute root `baseDisposition`):
      final untouchedOut =
          rawCompactSync(
                sampleNode,
                <Object?>[
                  '../ctx/terms.jsonld',
                  <String, Object?>{
                    '@version': 1.1,
                    'scopedWithBase': <String, Object?>{
                      '@id': 'http://schema.org/unused1',
                      '@context': <String, Object?>{
                        '@base': 'https://scoped.example.org/',
                      },
                    },
                    'scopedWithNull': <String, Object?>{
                      '@id': 'http://schema.org/unused2',
                      '@context': null,
                    },
                  },
                ],
                contextBaseUrl: frameBase,
                documentBaseIri: dataBase,
                documentLoader: loader.call,
              ).rawCompacted
              as Map<String, Object?>;
      expect(untouchedOut['@id'], '42');
      expect(untouchedOut['name'], 'Widget');

      // 2. Relative inline `@base: "sub/"` resolves against `frameBase` even
      // when `documentBaseIri` is `null` (Dataset / inline data input):
      final relInlineBaseOut =
          rawCompactSync(
                <Object?>[
                  <String, Object?>{
                    '@id': 'https://frames.example.net/v1/sub/node9',
                  },
                ],
                <String, Object?>{'@base': 'sub/'},
                contextBaseUrl: frameBase,
                documentBaseIri: null,
              ).rawCompacted
              as Map<String, Object?>;
      expect(relInlineBaseOut['@id'], 'node9');

      // 3. `[null, {"@base": "sub/"}]` resets to `frameBase` during context
      // evaluation and resolves `"sub/"` against `frameBase`:
      final nullThenRelBaseOut =
          rawCompactSync(
                <Object?>[
                  <String, Object?>{
                    '@id': 'https://frames.example.net/v1/sub/node9',
                  },
                ],
                <Object?>[
                  null,
                  <String, Object?>{'@base': 'sub/'},
                ],
                contextBaseUrl: frameBase,
                documentBaseIri: dataBase,
                options: JsonLdCompactOptions(baseIri: optBase),
              ).rawCompacted
              as Map<String, Object?>;
      expect(nullThenRelBaseOut['@id'], 'node9');

      // 4. Direct `"@context": null` and remote `"@context": null` reset to
      // `documentBaseIri ?? options.baseIri` (`dataBase`, NOT `frameBase` or
      // `optBase`; and `null` when both `documentBaseIri` and `baseIri` are null):
      for (final resetCtx in <Object?>[null, '../ctx/reset.jsonld']) {
        final resetToDoc =
            rawCompactSync(
                  <Object?>[
                    <String, Object?>{
                      '@id': 'https://data.example.org/records/42',
                    },
                  ],
                  resetCtx,
                  contextBaseUrl: frameBase,
                  documentBaseIri: dataBase,
                  options: JsonLdCompactOptions(baseIri: optBase),
                  documentLoader: loader.call,
                ).rawCompacted
                as Map<String, Object?>;
        expect(resetToDoc['@id'], '42');

        final resetToNullOnDataset =
            rawCompactSync(
                  <Object?>[
                    <String, Object?>{
                      '@id': 'https://frames.example.net/v1/42',
                    },
                  ],
                  resetCtx,
                  contextBaseUrl: frameBase,
                  documentBaseIri: null,
                  documentLoader: loader.call,
                ).rawCompacted
                as Map<String, Object?>;
        expect(resetToNullOnDataset['@id'], 'https://frames.example.net/v1/42');
      }

      // 5. Non-propagated `"@propagate": false` with inline `@base`: a 1-key
      // `{'@id': ...}` reference skips Step 5 rollback and uses the explicit
      // frame `@base`, whereas a multi-key node triggers Step 5 rollback to
      // `previousContext` whose untouched base was restored to `dataBase`
      // (never `frameBase`!):
      final nonPropCtx = <String, Object?>{
        '@version': 1.1,
        '@propagate': false,
        '@base': 'custom/',
        'child': 'http://schema.org/child',
      };
      final nonPropSingleId =
          rawCompactSync(
                <Object?>[
                  <String, Object?>{
                    '@id': 'https://frames.example.net/v1/custom/ref',
                  },
                ],
                nonPropCtx,
                contextBaseUrl: frameBase,
                documentBaseIri: dataBase,
              ).rawCompacted
              as Map<String, Object?>;
      expect(nonPropSingleId['@id'], 'ref');

      final nonPropRolledBackNode =
          rawCompactSync(
                <Object?>[
                  <String, Object?>{
                    '@id': 'https://frames.example.net/v1/42',
                    'http://schema.org/child': <Object?>[
                      <String, Object?>{
                        '@id': 'https://data.example.org/records/child-1',
                        'http://schema.org/name': <Object?>[
                          <String, Object?>{'@value': 'Leaf'},
                        ],
                      },
                    ],
                  },
                ],
                nonPropCtx,
                contextBaseUrl: frameBase,
                documentBaseIri: dataBase,
              ).rawCompacted
              as Map<String, Object?>;
      expect(nonPropRolledBackNode['@id'], 'https://frames.example.net/v1/42');
      expect(
        (nonPropRolledBackNode['http://schema.org/child']
            as Map<String, Object?>)['@id'],
        'child-1',
      );
    });
  });
}
