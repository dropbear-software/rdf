import 'package:jsonld/src/compact/compact_options.dart';
import 'package:jsonld/src/compact/compaction_stepper.dart';
import 'package:jsonld/src/context/context_stepper.dart';
import 'package:jsonld/src/exception.dart';
import 'package:jsonld/src/frame/frame_options.dart';
import 'package:jsonld/src/frame/framing_engine.dart';
import 'package:jsonld/src/json/json_parser.dart';
import 'package:jsonld/src/loader/document_loader.dart';
import 'package:jsonld/src/node_map/node_map_generator.dart';
import 'package:jsonld/src/quotas.dart';
import 'package:test/test.dart';

FramingEngine _buildEngine(
  Map<String, Map<String, Map<String, Object?>>> graphMap, {
  String initialGraphName = '@merged',
  JsonLdEmbed embed = JsonLdEmbed.once,
  bool explicit = false,
  bool omitDefault = false,
  bool omitGraph = true,
  bool requireAll = false,
  bool ordered = false,
  JsonLdQuotas quotas = const JsonLdQuotas(),
  String? frameDocumentUrl,
  String? inputDocumentUrl,
}) {
  final baseline = quotas.maxExpandedNodes == null
      ? 0
      : computeBaselineGraphUnits(graphMap);
  if (initialGraphName == '@merged' && !graphMap.containsKey('@merged')) {
    graphMap['@merged'] = mergeNodeMaps(graphMap, ordered: ordered);
  }
  return FramingEngine(
    graphMap: graphMap,
    initialGraphName: initialGraphName,
    embed: embed,
    explicit: explicit,
    omitDefault: omitDefault,
    omitGraph: omitGraph,
    requireAll: requireAll,
    ordered: ordered,
    quotas: quotas,
    baselineGraphUnits: baseline,
    frameDocumentUrl: frameDocumentUrl,
    inputDocumentUrl: inputDocumentUrl,
  );
}

void main() {
  group('FramingEngine O(1) stack safety & cursor-indexed nesting bounds', () {
    test('frames >= 5,000-depth linear node chain, deep node-pattern matching, and >= 5,000-depth nested @list-of-@lists with maxNestingDepth: null', () {
      const depth = 5050;
      const uncapped = JsonLdQuotas(maxNestingDepth: null);

      // 1. 5,050-depth linear node chain + 60-level deep node pattern:
      final subjects = <String, Map<String, Object?>>{};
      for (var i = 0; i < depth; i++) {
        final id = 'https://example.org/n$i';
        subjects[id] = <String, Object?>{
          '@id': id,
          if (i + 1 < depth)
            'https://example.org/next': <Object?>[
              <String, Object?>{'@id': 'https://example.org/n${i + 1}'},
            ]
          else
            'https://example.org/leaf': <Object?>[
              <String, Object?>{'@value': 'done'},
            ],
        };
      }

      Map<String, Object?> deepPattern = <String, Object?>{
        'https://example.org/next': <Object?>[<String, Object?>{}],
      };
      for (var i = 0; i < 60; i++) {
        deepPattern = <String, Object?>{
          'https://example.org/next': <Object?>[deepPattern],
        };
      }
      deepPattern['@id'] = <Object?>['https://example.org/n0'];

      final chainEngine = _buildEngine(
        <String, Map<String, Map<String, Object?>>>{'@default': subjects},
        quotas: uncapped,
      );
      final chainOut = chainEngine.frame(<Map<String, Object?>>[deepPattern]);
      expect(chainOut.hadMatchedNodes, isTrue);
      expect(chainOut.results.length, 1);

      var cursor = chainOut.results.single as Map<String, Object?>;
      var hops = 0;
      while (cursor.containsKey('https://example.org/next')) {
        cursor =
            (cursor['https://example.org/next'] as List<Object?>).single
                as Map<String, Object?>;
        hops++;
      }
      expect(hops, depth - 1);
      expect(
        cursor['https://example.org/leaf'],
        equals(<Object?>[
          <String, Object?>{'@value': 'done'},
        ]),
      );

      // 2. 5,050-depth nested `@list`-of-`@list`s:
      Map<String, Object?> nestedList = <String, Object?>{
        '@list': <Object?>[
          <String, Object?>{'@value': 'innermost'},
        ],
      };
      for (var i = 0; i < depth; i++) {
        nestedList = <String, Object?>{
          '@list': <Object?>[nestedList],
        };
      }

      final listGraph = <String, Map<String, Map<String, Object?>>>{
        '@default': <String, Map<String, Object?>>{
          'https://example.org/holder': <String, Object?>{
            '@id': 'https://example.org/holder',
            'https://example.org/lists': <Object?>[nestedList],
          },
        },
      };
      final listEngine = _buildEngine(listGraph, quotas: uncapped);
      final listOut = listEngine.frame(const <Map<String, Object?>>[]);
      expect(listOut.results.length, 1);

      var listWalk =
          ((listOut.results.single
                      as Map<String, Object?>)['https://example.org/lists']
                  as List<Object?>)
              .single;
      var listLevels = 0;
      while (listWalk is Map<String, Object?> &&
          listWalk.containsKey('@list')) {
        final inner = listWalk['@list'] as List<Object?>;
        listWalk = inner.single;
        listLevels++;
      }
      expect(listLevels, depth + 1);
      expect(listWalk, equals(<String, Object?>{'@value': 'innermost'}));
    });

    test('permits > 600 flat sibling subjects under default maxNestingDepth = 512 while blocking > 512 tree depth', () {
      final flatSubjects = <String, Map<String, Object?>>{
        for (var i = 0; i < 650; i++)
          'https://example.org/s$i': <String, Object?>{
            '@id': 'https://example.org/s$i',
            'https://example.org/v': <Object?>[
              <String, Object?>{'@value': i},
            ],
          },
      };

      final engine = _buildEngine(<String, Map<String, Map<String, Object?>>>{
        '@default': flatSubjects,
      });
      final outcome = engine.frame(const <Map<String, Object?>>[]);
      expect(outcome.results.length, 650);

      // Conversely, a 10-deep node chain exceeds `maxNestingDepth: 5`:
      final smallChain = <String, Map<String, Object?>>{
        for (var i = 0; i < 10; i++)
          'https://example.org/c$i': <String, Object?>{
            '@id': 'https://example.org/c$i',
            if (i + 1 < 10)
              'https://example.org/next': <Object?>[
                <String, Object?>{'@id': 'https://example.org/c${i + 1}'},
              ],
          },
      };
      final shallowEngine = _buildEngine(
        <String, Map<String, Map<String, Object?>>>{'@default': smallChain},
        quotas: const JsonLdQuotas(maxNestingDepth: 5),
      );
      expect(
        () => shallowEngine.frame(<Map<String, Object?>>[
          <String, Object?>{
            '@id': <Object?>['https://example.org/c0'],
          },
        ]),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxNestingDepth,
          ),
        ),
      );
    });
  });

  group('Polynomial memoized Frame Matching, cycle taint, activeGraphs & DoS quotas', () {
    test('completes 82-node diamond DAG against 40-level failing node pattern in O((|V|+|E|)*|F|) time and reuses full-graph @included slices', () {
      // 41-layer diamond DAG (`2 * 41 = 82` nodes) where naive recursion would
      // run `2^40 > 10^12` operations on a 40-level failing pattern:
      final subjects = <String, Map<String, Object?>>{};
      for (var layer = 0; layer < 41; layer++) {
        for (var branch = 0; branch < 2; branch++) {
          final id = 'https://example.org/L${layer}_$branch';
          subjects[id] = <String, Object?>{
            '@id': id,
            if (layer + 1 < 41)
              'https://example.org/edge': <Object?>[
                <String, Object?>{'@id': 'https://example.org/L${layer + 1}_0'},
                <String, Object?>{'@id': 'https://example.org/L${layer + 1}_1'},
              ],
          };
        }
      }

      Map<String, Object?> pattern = <String, Object?>{
        'https://example.org/nonExistentLeaf': <Object?>[<String, Object?>{}],
      };
      for (var i = 0; i < 40; i++) {
        pattern = <String, Object?>{
          'https://example.org/edge': <Object?>[pattern],
        };
      }

      // Attach 500 identical `@included` references sharing the same subframe
      // reference so `_fullGraphSliceCache` avoids O(|V|^2) rescans:
      final sharedIncludedSubframe = <String, Object?>{
        'https://example.org/missing': <Object?>[<String, Object?>{}],
      };
      final rootWithIncluded = <String, Object?>{
        '@id': <Object?>['https://example.org/L0_0'],
        '@included': List<Object?>.filled(500, sharedIncludedSubframe),
      };

      final sw = Stopwatch()..start();
      final failOut = _buildEngine(<String, Map<String, Map<String, Object?>>>{
        '@default': subjects,
      }).frame(<Map<String, Object?>>[pattern]);
      final incOut = _buildEngine(<String, Map<String, Map<String, Object?>>>{
        '@default': subjects,
      }).frame(<Map<String, Object?>>[rootWithIncluded]);
      sw.stop();

      expect(failOut.results, isEmpty);
      expect(incOut.results.length, 1);
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });

    test('propagates hitCycle taint without poisoning memoized unmatched states and terminates <g> <p> "v" <g> self-describing named graphs', () {
      // Cyclic graph exercising three-state (`inProgress`, `matched`,
      // `unmatched`) cycle-taint propagation:
      // - `A` has `p1 -> B` and `p2 -> Win` (where `Win` has `win: true`).
      // - `B` has `p1 -> A` (and no `p2`).
      // - `Entry` has `p1 -> B`.
      // Evaluating recursive pattern `P = {@requireAll: false, p1: [P],
      // p2: [{win: {}}]}` starting at `A` marks `P(A)` as `inProgress` and
      // probes `P(B)` via `p1`. `P(B)` hits `P(A)` (`inProgress` -> cycle edge
      // returns `(matched: false, hitCycle: true)`) and fails `p2`. Because
      // `P(B)`'s failure depended on an `inProgress` cycle, `P(B)` is NOT
      // cached as `unmatched`. `P(A)` then succeeds via `p2 -> Win` (`matched`),
      // allowing subsequent top-level evaluations of `B` and `Entry` against
      // `P` to succeed via `p1 -> B -> A`.
      final taintGraph = <String, Map<String, Map<String, Object?>>>{
        '@default': <String, Map<String, Object?>>{
          'https://example.org/A': <String, Object?>{
            '@id': 'https://example.org/A',
            'https://example.org/p1': <Object?>[
              <String, Object?>{'@id': 'https://example.org/B'},
            ],
            'https://example.org/p2': <Object?>[
              <String, Object?>{'@id': 'https://example.org/Win'},
            ],
          },
          'https://example.org/B': <String, Object?>{
            '@id': 'https://example.org/B',
            'https://example.org/p1': <Object?>[
              <String, Object?>{'@id': 'https://example.org/A'},
            ],
          },
          'https://example.org/Entry': <String, Object?>{
            '@id': 'https://example.org/Entry',
            'https://example.org/p1': <Object?>[
              <String, Object?>{'@id': 'https://example.org/B'},
            ],
          },
          'https://example.org/Win': <String, Object?>{
            '@id': 'https://example.org/Win',
            'https://example.org/win': <Object?>[
              <String, Object?>{'@value': true},
            ],
          },
        },
      };

      final cyclicSubframe = <String, Object?>{
        '@embed': <Object?>['@never'],
        '@requireAll': <Object?>[false],
        'https://example.org/p2': <Object?>[
          <String, Object?>{
            'https://example.org/win': <Object?>[<String, Object?>{}],
          },
        ],
      };
      cyclicSubframe['https://example.org/p1'] = <Object?>[cyclicSubframe];

      final directCycleOut = _buildEngine(
        taintGraph,
        quotas: const JsonLdQuotas(maxNestingDepth: null),
      ).frame(<Map<String, Object?>>[cyclicSubframe]);
      expect(
        directCycleOut.results
            .map((r) => (r as Map<String, Object?>)['@id'])
            .toList(),
        equals(<String>[
          'https://example.org/A',
          'https://example.org/B',
          'https://example.org/Entry',
        ]),
      );

      // Finite 3-hop tree frame over the same cyclic data graph:
      final treeFrameForCycle = <Map<String, Object?>>[
        <String, Object?>{
          '@requireAll': <Object?>[false],
          'https://example.org/p1': <Object?>[
            <String, Object?>{
              '@requireAll': <Object?>[false],
              'https://example.org/p1': <Object?>[
                <String, Object?>{
                  'https://example.org/p2': <Object?>[
                    <String, Object?>{
                      'https://example.org/win': <Object?>[<String, Object?>{}],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ];
      final cyclicMatchOut = _buildEngine(
        taintGraph,
        embed: JsonLdEmbed.always,
      ).frame(treeFrameForCycle);
      final matchedTopIds = <Object?>[
        for (final r in cyclicMatchOut.results)
          (r as Map<String, Object?>)['@id'],
      ];
      expect(
        matchedTopIds,
        containsAll(<String>[
          'https://example.org/A',
          'https://example.org/Entry',
        ]),
      );

      // Self-describing named graph `<g> <p> "v" <g>`:
      const gId = 'https://example.org/selfGraph';
      final selfDescribingGraphMap =
          <String, Map<String, Map<String, Object?>>>{
            '@default': <String, Map<String, Object?>>{
              gId: <String, Object?>{'@id': gId},
            },
            gId: <String, Map<String, Object?>>{
              gId: <String, Object?>{
                '@id': gId,
                'https://example.org/p': <Object?>[
                  <String, Object?>{'@value': 'v'},
                ],
              },
            },
          };
      final selfGraphOut =
          _buildEngine(
            selfDescribingGraphMap,
            initialGraphName: '@default',
          ).frame(<Map<String, Object?>>[
            <String, Object?>{
              '@graph': <Object?>[<String, Object?>{}],
            },
          ]);
      expect(selfGraphOut.results.length, 1);
      final outerG = selfGraphOut.results.single as Map<String, Object?>;
      expect(outerG['@id'], gId);
      final innerGraphList = outerG['@graph'] as List<Object?>;
      expect(innerGraphList.length, 1);
      final innerG = innerGraphList.single as Map<String, Object?>;
      expect(innerG['@id'], gId);
      // Inner self-reference omits `@graph` instead of recursing infinitely:
      expect(innerG.containsKey('@graph'), isFalse);
      expect(
        innerG['https://example.org/p'],
        equals(<Object?>[
          <String, Object?>{'@value': 'v'},
        ]),
      );
    });

    test('enforces |V| * |F| match-probe ceiling and @embed: @always node, @type-slot, value-slot, @type: @json, and @default amplification ceilings', () {
      // 1. `|V| * |F|` zero-output match-probe ceiling:
      // 60 subjects * 30 `@included` failing subframes = 1,800 probes >
      // baseline (60) + maxExpandedNodes (200) = 260:
      final probeSubjects = <String, Map<String, Object?>>{
        for (var i = 0; i < 60; i++)
          'https://example.org/s$i': <String, Object?>{
            '@id': 'https://example.org/s$i',
          },
      };
      final probeFrame = <String, Object?>{
        '@id': <Object?>['https://example.org/s0'],
        '@included': List<Object?>.generate(
          30,
          (i) => <String, Object?>{
            'https://example.org/absent$i': <Object?>[<String, Object?>{}],
          },
        ),
      };
      expect(
        () => _buildEngine(
          <String, Map<String, Map<String, Object?>>>{
            '@default': probeSubjects,
          },
          quotas: const JsonLdQuotas(maxExpandedNodes: 200),
          inputDocumentUrl: 'https://data.example.org/in?token=SECRET',
        ).frame(<Map<String, Object?>>[probeFrame]),
        throwsA(
          isA<JsonLdQuotaException>()
              .having((e) => e.quota, 'quota', JsonLdQuotaKind.maxExpandedNodes)
              .having((e) => e.message, 'message', contains('match-probe'))
              .having(
                (e) => e.redactedDocumentUrl,
                'redactedDocumentUrl',
                'https://data.example.org/in',
              ),
        ),
      );

      // Build a small 12-layer diamond DAG (`24` nodes -> `2^11 = 2,048` leaf
      // visits under `@embed: @always`) to test every output amplification
      // vector under `maxExpandedNodes: 500`:
      Map<String, Map<String, Object?>> makeDiamond({
        required Map<String, Object?> leafExtra,
      }) {
        final map = <String, Map<String, Object?>>{};
        for (var l = 0; l < 11; l++) {
          for (var b = 0; b < 2; b++) {
            final id = 'https://example.org/d${l}_$b';
            map[id] = <String, Object?>{
              '@id': id,
              'https://example.org/next': <Object?>[
                if (l < 10) ...<Object?>[
                  <String, Object?>{'@id': 'https://example.org/d${l + 1}_0'},
                  <String, Object?>{'@id': 'https://example.org/d${l + 1}_1'},
                ] else
                  <String, Object?>{'@id': 'https://example.org/leaf'},
              ],
            };
          }
        }
        map['https://example.org/leaf'] = <String, Object?>{
          '@id': 'https://example.org/leaf',
          ...leafExtra,
        };
        return map;
      }

      final alwaysRootFrame = <Map<String, Object?>>[
        <String, Object?>{
          '@id': <Object?>['https://example.org/d0_0'],
          '@embed': <Object?>['@always'],
        },
      ];

      // 2a. Node amplification (`2,048` emitted leaf maps > `500` quota):
      expect(
        () => _buildEngine(
          <String, Map<String, Map<String, Object?>>>{
            '@default': makeDiamond(leafExtra: const <String, Object?>{}),
          },
          quotas: const JsonLdQuotas(maxExpandedNodes: 500),
        ).frame(alwaysRootFrame),
        throwsA(
          isA<JsonLdQuotaException>()
              .having((e) => e.quota, 'quota', JsonLdQuotaKind.maxExpandedNodes)
              .having(
                (e) => e.message,
                'message',
                contains('output amplification'),
              ),
        ),
      );

      // 2b. Shared leaf with heavy `@type` array (`200` types * `20` embeds =
      // `4,000` slots > `500` quota):
      Map<String, Map<String, Object?>> makeFanout(
        int fanout,
        Map<String, Object?> leafExtra,
      ) => <String, Map<String, Object?>>{
        'https://example.org/root': <String, Object?>{
          '@id': 'https://example.org/root',
          for (var p = 0; p < fanout; p++)
            'https://example.org/p$p': <Object?>[
              <String, Object?>{'@id': 'https://example.org/leaf'},
            ],
        },
        'https://example.org/leaf': <String, Object?>{
          '@id': 'https://example.org/leaf',
          ...leafExtra,
        },
      };

      final fanoutAlwaysFrame = <Map<String, Object?>>[
        <String, Object?>{
          '@id': <Object?>['https://example.org/root'],
          '@embed': <Object?>['@always'],
        },
      ];

      // 50,000 `@type` array-slot and 50,000 string-literal value-slot
      // amplification under default `JsonLdQuotas()` (`maxExpandedNodes =
      // 500,000`):
      expect(
        () => _buildEngine(<String, Map<String, Map<String, Object?>>>{
          '@default': makeFanout(12, <String, Object?>{
            '@type': List<Object?>.generate(
              50000,
              (i) => 'https://example.org/T$i',
            ),
          }),
        }).frame(fanoutAlwaysFrame),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxExpandedNodes,
          ),
        ),
      );
      expect(
        () => _buildEngine(<String, Map<String, Map<String, Object?>>>{
          '@default': makeFanout(12, <String, Object?>{
            'https://example.org/lit': List<Object?>.generate(
              50000,
              (i) => <String, Object?>{'@value': 'v$i'},
            ),
          }),
        }).frame(fanoutAlwaysFrame),
        throwsA(
          isA<JsonLdQuotaException>().having(
            (e) => e.quota,
            'quota',
            JsonLdQuotaKind.maxExpandedNodes,
          ),
        ),
      );

      // `@type` array slot amplification (compact quota):
      expect(
        () => _buildEngine(
          <String, Map<String, Map<String, Object?>>>{
            '@default': makeFanout(20, <String, Object?>{
              '@type': List<Object?>.generate(
                200,
                (i) => 'https://example.org/T$i',
              ),
            }),
          },
          quotas: const JsonLdQuotas(maxExpandedNodes: 500),
        ).frame(fanoutAlwaysFrame),
        throwsA(isA<JsonLdQuotaException>()),
      );

      // Literal value-slot amplification:
      expect(
        () => _buildEngine(
          <String, Map<String, Map<String, Object?>>>{
            '@default': makeFanout(20, <String, Object?>{
              'https://example.org/lit': List<Object?>.generate(
                200,
                (i) => <String, Object?>{'@value': 'v$i'},
              ),
            }),
          },
          quotas: const JsonLdQuotas(maxExpandedNodes: 500),
        ).frame(fanoutAlwaysFrame),
        throwsA(isA<JsonLdQuotaException>()),
      );

      // `@type: @json` container subtree amplification:
      expect(
        () => _buildEngine(
          <String, Map<String, Map<String, Object?>>>{
            '@default': makeFanout(20, <String, Object?>{
              'https://example.org/json': <Object?>[
                <String, Object?>{
                  '@type': '@json',
                  '@value': List<Object?>.generate(
                    100,
                    (i) => <String, Object?>{'k': i},
                  ),
                },
              ],
            }),
          },
          quotas: const JsonLdQuotas(maxExpandedNodes: 500),
        ).frame(fanoutAlwaysFrame),
        throwsA(isA<JsonLdQuotaException>()),
      );

      // Injected `@default` subtree amplification across 25 matched subjects:
      final twentyFiveSubjects = <String, Map<String, Object?>>{
        for (var i = 0; i < 25; i++)
          'https://example.org/n$i': <String, Object?>{
            '@id': 'https://example.org/n$i',
          },
      };
      final heavyDefaultFrame = <Map<String, Object?>>[
        <String, Object?>{
          '@id': <Object?>[<String, Object?>{}],
          'https://example.org/defProp': <Object?>[
            <String, Object?>{
              '@default': List<Object?>.generate(
                40,
                (i) => <String, Object?>{'@value': 'd$i'},
              ),
            },
          ],
        },
      ];
      expect(
        () => _buildEngine(
          <String, Map<String, Map<String, Object?>>>{
            '@default': twentyFiveSubjects,
          },
          quotas: const JsonLdQuotas(maxExpandedNodes: 500),
        ).frame(heavyDefaultFrame),
        throwsA(isA<JsonLdQuotaException>()),
      );
    });

    test('symmetric pre-merge baselineGraphUnits preserves 1:1 multi-graph, rdf:type, and IRI-edge totality under tight maxExpandedNodes: 5', () {
      final multiGraph = <String, Map<String, Map<String, Object?>>>{
        '@default': <String, Map<String, Object?>>{
          'https://example.org/g1': <String, Object?>{
            '@id': 'https://example.org/g1',
          },
          'https://example.org/s1': <String, Object?>{
            '@id': 'https://example.org/s1',
            '@type': <Object?>['https://example.org/T1'],
            'https://example.org/link': <Object?>[
              <String, Object?>{'@id': 'https://example.org/s2'},
            ],
          },
          'https://example.org/s2': <String, Object?>{
            '@id': 'https://example.org/s2',
            'https://example.org/val': <Object?>[
              <String, Object?>{'@value': 'ok'},
            ],
          },
        },
        'https://example.org/g1': <String, Map<String, Object?>>{
          'https://example.org/s1': <String, Object?>{
            '@id': 'https://example.org/s1',
            '@type': <Object?>['https://example.org/T2'],
          },
        },
      };

      final out = _buildEngine(
        multiGraph,
        embed: JsonLdEmbed.never,
        quotas: const JsonLdQuotas(maxExpandedNodes: 5),
      ).frame(const <Map<String, Object?>>[]);
      expect(out.results.length, 3);
    });
  });

  group('Errata coverage: uniqueEmbeds scoping, @list patterns, scalar slots, @reverse, bnode pruning & post-compaction cleanup', () {
    test('handles Step 4.2 uniqueEmbeds across @included vs root top-level, @list node-ref omission (#t0057) & nested lists, scalar @id/metadata slots, and non-filtering @type @default', () {
      final subjects = <String, Map<String, Object?>>{
        'https://example.org/n1': <String, Object?>{
          '@id': 'https://example.org/n1',
          '@type': <Object?>['https://example.org/Root'],
          'https://example.org/ref': <Object?>[
            <String, Object?>{'@id': 'https://example.org/shared'},
          ],
          'https://example.org/mixedList': <Object?>[
            <String, Object?>{
              '@list': <Object?>[
                <String, Object?>{
                  '@value': 'T',
                  '@type': 'https://example.org/dt',
                },
                <String, Object?>{'@id': 'https://example.org/shared'},
              ],
            },
          ],
        },
        'https://example.org/shared': <String, Object?>{
          '@id': 'https://example.org/shared',
          'https://example.org/label': <Object?>[
            <String, Object?>{
              '@value': 'Shared',
              '@language': 'EN',
              '@direction': 'ltr',
            },
          ],
        },
      };

      // Scalar `@id` on subframe, scalar `@language`/`@direction` on value
      // pattern, non-filtering `@type: {'@default': ...}` under `requireAll:
      // false`, and explicit value-`@list` omitting node reference `shared`:
      final frame = <Map<String, Object?>>[
        <String, Object?>{
          '@requireAll': <Object?>[false],
          '@type': <Object?>[
            <String, Object?>{
              '@default': <String>['https://example.org/InjectedType'],
            },
          ],
          'https://example.org/mixedList': <Object?>[
            <String, Object?>{
              '@list': <Object?>[
                <String, Object?>{
                  '@value': <Object?>['T'],
                  '@type': 'https://example.org/dt',
                },
              ],
            },
          ],
          '@included': <Object?>[
            <String, Object?>{
              '@id': 'https://example.org/shared',
              '@type': <Object?>[
                <String, Object?>{
                  '@default': <String>['https://example.org/InjectedType'],
                },
              ],
              'https://example.org/label': <Object?>[
                <String, Object?>{
                  '@value': <String, Object?>{},
                  '@language': 'en',
                  '@direction': 'ltr',
                },
              ],
            },
          ],
        },
      ];

      final out = _buildEngine(<String, Map<String, Map<String, Object?>>>{
        '@default': subjects,
      }).frame(frame);

      // Only `n1` matches root (`@type: {'@default': ...}` did NOT falsely match
      // `shared`!). `shared` was embedded in `@included` first, so `n1.ref`
      // became an `{'@id': 'shared'}` stub under `@once`, and `n1.mixedList`
      // omitted the node reference because the `@list` pattern held a value
      // pattern!
      expect(out.results.length, 1);
      final n1 = out.results.single as Map<String, Object?>;
      expect(n1['@id'], 'https://example.org/n1');
      expect(
        (n1['@included'] as List<Object?>).single,
        equals(<String, Object?>{
          '@id': 'https://example.org/shared',
          '@type': <Object?>['https://example.org/InjectedType'],
          'https://example.org/label': <Object?>[
            <String, Object?>{
              '@value': 'Shared',
              '@language': 'EN',
              '@direction': 'ltr',
            },
          ],
        }),
      );
      expect(
        n1['https://example.org/ref'],
        equals(<Object?>[
          <String, Object?>{'@id': 'https://example.org/shared'},
        ]),
      );
      expect(
        n1['https://example.org/mixedList'],
        equals(<Object?>[
          <String, Object?>{
            '@list': <Object?>[
              <String, Object?>{
                '@value': 'T',
                '@type': 'https://example.org/dt',
              },
            ],
          },
        ]),
      );
    });

    test('lazy @reverse sorts reverse subjects under ordered: true, ignores @list references, and omits empty @reverse maps', () {
      final subjects = <String, Map<String, Object?>>{
        'https://example.org/target': <String, Object?>{
          '@id': 'https://example.org/target',
        },
        'https://example.org/b': <String, Object?>{
          '@id': 'https://example.org/b',
          'https://example.org/parent': <Object?>[
            <String, Object?>{'@id': 'https://example.org/target'},
          ],
        },
        'https://example.org/a': <String, Object?>{
          '@id': 'https://example.org/a',
          'https://example.org/parent': <Object?>[
            <String, Object?>{'@id': 'https://example.org/target'},
          ],
        },
        'https://example.org/listOnly': <String, Object?>{
          '@id': 'https://example.org/listOnly',
          'https://example.org/parent': <Object?>[
            <String, Object?>{
              '@list': <Object?>[
                <String, Object?>{'@id': 'https://example.org/target'},
              ],
            },
          ],
        },
      };

      final revOut =
          _buildEngine(<String, Map<String, Map<String, Object?>>>{
            '@default': subjects,
          }, ordered: true).frame(<Map<String, Object?>>[
            <String, Object?>{
              '@id': <Object?>['https://example.org/target'],
              '@reverse': <String, Object?>{
                'https://example.org/parent': <Object?>[<String, Object?>{}],
                'https://example.org/none': <Object?>[<String, Object?>{}],
              },
            },
          ]);

      final targetOut = revOut.results.single as Map<String, Object?>;
      final revMap = targetOut['@reverse'] as Map<String, Object?>;
      expect(revMap.containsKey('https://example.org/none'), isFalse);
      final revParents = revMap['https://example.org/parent'] as List<Object?>;
      expect(
        revParents.map((e) => (e as Map<String, Object?>)['@id']).toList(),
        equals(<String>['https://example.org/a', 'https://example.org/b']),
      );

      // Empty `[]` reverse subframe matches 0 subjects and omits `@reverse`:
      final emptyRevOut =
          _buildEngine(<String, Map<String, Map<String, Object?>>>{
            '@default': subjects,
          }).frame(<Map<String, Object?>>[
            <String, Object?>{
              '@id': <Object?>['https://example.org/target'],
              '@reverse': <String, Object?>{
                'https://example.org/parent': <Object?>[],
              },
            },
          ]);
      expect(
        (emptyRevOut.results.single as Map<String, Object?>).containsKey(
          '@reverse',
        ),
        isFalse,
      );
    });

    test('prunes single-reference blank nodes without colliding with literal "_:b0" or shared @default templates, and cleans @preserve safely around user "@null" and @type: @json', () {
      // Expand data graph via `NodeMapGenerator` so blank node is `_:b0`:
      final graphMap = NodeMapGenerator(BlankNodeIdIssuer())
          .generate(<Map<String, Object?>>[
            <String, Object?>{
              '@id': '_:b0',
              'https://example.org/literalBnode': <Object?>[
                <String, Object?>{'@value': '_:b0'},
              ],
              'https://example.org/userNullStr': <Object?>[
                <String, Object?>{'@value': '@null'},
              ],
              'https://example.org/coercedJson': <Object?>[
                <String, Object?>{
                  '@type': '@json',
                  '@value': <String, Object?>{
                    '@preserve': '@null',
                    'arr': <Object?>[null],
                  },
                },
              ],
              'https://example.org/uncoercedJson': <Object?>[
                <String, Object?>{
                  '@type': '@json',
                  '@value': <Object?>['@null', null],
                },
              ],
            },
          ]);

      // Shared read-only `@default` template also contains `'@id': '_:b0'` and
      // multi-element property lists (which bypass frame-pattern cardinality
      // and blank-node checks), and must neither increment data `_:b0`'s count
      // nor be mutated!
      final sharedDefaultNode = <String, Object?>{
        '@id': '_:b0',
        'https://example.org/label': <Object?>[
          <String, Object?>{'@value': 'template1'},
          <String, Object?>{'@value': 'template2'},
        ],
      };

      expect(isWildcardNodeFrame(const <String, Object?>{}), isTrue);
      expect(
        isWildcardNodeFrame(<String, Object?>{
          '@embed': <Object?>['@always'],
          '@explicit': <Object?>[true],
          '@omitDefault': <Object?>[false],
          '@requireAll': <Object?>[true],
          '@default': <Object?>[sharedDefaultNode],
        }),
        isTrue,
      );
      expect(
        isWildcardNodeFrame(<String, Object?>{'@id': <String, Object?>{}}),
        isFalse,
      );
      expect(
        isWildcardNodeFrame(<String, Object?>{'@type': <String, Object?>{}}),
        isFalse,
      );

      // `@id`-only real-match counting under `requireAll: true` (`#t0060`) and
      // named-graph Step 4.2 `uniqueEmbeds` deduplication (`#tg010`):
      final idRealMatchGraph = <String, Map<String, Map<String, Object?>>>{
        '@default': <String, Map<String, Object?>>{
          'https://example.org/g': <String, Object?>{
            '@id': 'https://example.org/g',
          },
        },
        'https://example.org/g': <String, Map<String, Object?>>{
          'https://example.org/a': <String, Object?>{
            '@id': 'https://example.org/a',
            'https://example.org/child': <Object?>[
              <String, Object?>{'@id': 'https://example.org/b'},
            ],
          },
          'https://example.org/b': <String, Object?>{
            '@id': 'https://example.org/b',
          },
        },
      };
      final namedGraphDedupOut =
          _buildEngine(
            idRealMatchGraph,
            initialGraphName: '@default',
            requireAll: true,
          ).frame(<Map<String, Object?>>[
            <String, Object?>{
              '@id': <Object?>['https://example.org/g'],
              'https://example.org/absent': <Object?>[
                <String, Object?>{
                  '@default': <Object?>[
                    <String, Object?>{'@value': 'synthesized'},
                  ],
                },
              ],
              '@graph': <Object?>[
                <String, Object?>{
                  '@requireAll': <Object?>[false],
                },
              ],
            },
          ]);
      expect(namedGraphDedupOut.results.length, 1);
      final gFramed =
          (namedGraphDedupOut.results.single as Map<String, Object?>)['@graph']
              as List<Object?>;
      // `b` was embedded inside `a.child`, so Step 4.2 skips `b` as a second
      // top-level subject inside named graph `g`:
      expect(gFramed.length, 1);
      expect(
        (gFramed.single as Map<String, Object?>)['@id'],
        'https://example.org/a',
      );

      final frame = <Map<String, Object?>>[
        <String, Object?>{
          '@id': <Object?>[<String, Object?>{}],
          'https://example.org/defaultNode': <Object?>[
            <String, Object?>{
              '@default': <Object?>[sharedDefaultNode],
            },
          ],
          'https://example.org/mixedDefault': <Object?>[
            <String, Object?>{
              '@default': <Object?>[
                '@null',
                <String, Object?>{'@value': 'foo'},
              ],
            },
          ],
          'https://example.org/setNullDefault': <Object?>[
            <String, Object?>{
              '@default': <Object?>['@null'],
            },
          ],
          'https://example.org/scalarNullDefault': <Object?>[
            <String, Object?>{},
          ],
        },
      ];

      final frameOut = _buildEngine(graphMap).frame(frame);
      expect(frameOut.hadMatchedNodes, isTrue);
      expect(frameOut.hasPreserveWrapper, isTrue);
      // Data node's single-reference `_:b0` was pruned, while `sharedDefaultNode`
      // was NOT mutated!
      expect(
        (frameOut.results.single as Map<String, Object?>).containsKey('@id'),
        isFalse,
      );
      expect(sharedDefaultNode['@id'], '_:b0');

      final ctx = <String, Object?>{
        '@version': 1.1,
        'ex': 'https://example.org/',
        'coercedJson': <String, Object?>{
          '@id': 'ex:coercedJson',
          '@type': '@json',
        },
        'setNullDefault': <String, Object?>{
          '@id': 'ex:setNullDefault',
          '@container': '@set',
        },
        'valAlias': '@value',
        'typeAlias': '@type',
        'jsonAlias': '@json',
        'nullAlias': '@null',
      };

      final opaque = Set<Object>.identity();
      final rawCompacted = runRawCompactionSync(
        expandedInput: frameOut.results,
        unwrappedContext: ctx,
        contextBaseUrl: null,
        documentBaseIri: null,
        options: const JsonLdCompactOptions(),
        documentLoader: offlineSyncDocumentLoader,
        byteBudget: InputByteBudget(null),
        sessionCache: SessionContextCache(),
        evaluationBudget: ContextEvaluationBudget(null),
        opaqueJsonContainers: opaque,
      );

      final finalized = FramingEngine.finalizeCompactedRoot(
        rawCompacted: rawCompacted.rawCompacted,
        hadMatchedNodes: frameOut.hadMatchedNodes,
        hasPreserveWrapper: frameOut.hasPreserveWrapper,
        compactedGraphKey: rawCompacted.compactedGraphKey,
        extractedContext: ctx,
        opaqueJsonContainers: opaque,
        omitGraph: false,
        ordered: false,
      );

      // Context `"nullAlias": "@null"` was not corrupted to `null`:
      expect(
        (finalized['@context'] as Map<String, Object?>)['nullAlias'],
        '@null',
      );
      final graphList = finalized['@graph'] as List<Object?>;
      expect(graphList.length, 1);
      final node = graphList.single as Map<String, Object?>;

      expect(node.containsKey('@id'), isFalse);
      // User `"@null"` string literal was preserved:
      expect(node['ex:userNullStr'], '@null');
      expect(node['ex:literalBnode'], '_:b0');
      // Coerced and aliased-uncoerced `@type: @json` payloads were untouched:
      expect(
        node['coercedJson'],
        equals(<String, Object?>{
          '@preserve': '@null',
          'arr': <Object?>[null],
        }),
      );
      expect(
        node['ex:uncoercedJson'],
        equals(<String, Object?>{
          'valAlias': <Object?>['@null', null],
          'typeAlias': 'jsonAlias',
        }),
      );
      // `@preserve` defaults cleaned properly:
      expect(node['ex:mixedDefault'], equals(<Object?>[null, 'foo']));
      expect(node['setNullDefault'], equals(const <Object?>[]));
      expect(node.containsKey('ex:scalarNullDefault'), isTrue);
      expect(node['ex:scalarNullDefault'], isNull);
    });
  });
}
