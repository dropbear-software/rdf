import 'package:jsonld/src/codec/jsonld_encoder.dart';
import 'package:jsonld/src/exception.dart';
import 'package:jsonld/src/from_rdf/from_rdf_options.dart';
import 'package:jsonld/src/from_rdf/from_rdf_processor.dart';
import 'package:jsonld/src/json/json_parser.dart';
import 'package:jsonld/src/quotas.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:test/test.dart';

void main() {
  group('Tier 1A fromRdf & JsonLdEncoder RDF 1.2 profile guard', () {
    test('fast-fails on TripleTerm and @lang--dir without writing to sink and redacts literals', () {
      final s = IriTerm.parse('https://user:SECRET_PW@example.org/s?tok=SEC_1');
      final p = IriTerm.parse('https://example.org/p?tok=SEC_2');

      final rdf12Dataset = Dataset(<Quad>[
        Quad(
          Triple(
            s,
            p,
            TripleTerm.from(s, p, Literal.string('SECRET_TRIPLE_TERM_PAYLOAD')),
          ),
        ),
      ]);

      final outBuf1 = StringBuffer();
      expect(
        () => const JsonLdEncoder().encodeTo(rdf12Dataset, outBuf1),
        throwsA(
          isA<JsonLdProfileException>()
              .having(
                (e) => e.detectedProfile,
                'detectedProfile',
                RdfVersionProfile.rdf12,
              )
              .having(
                (e) => e.toString(),
                'redacted',
                allOf(
                  contains('<redacted-literal>'),
                  isNot(contains('SECRET_TRIPLE_TERM_PAYLOAD')),
                  isNot(contains('SECRET_PW')),
                  isNot(contains('SEC_')),
                ),
              ),
        ),
      );
      expect(outBuf1.isEmpty, isTrue);

      final dirLangDataset = Dataset(<Quad>[
        Quad(
          Triple(
            s,
            p,
            Literal.langString('SECRET_DIR_TEXT', 'en', BaseDirection.rtl),
          ),
        ),
      ]);

      final outBuf2 = StringBuffer();
      expect(
        () => const JsonLdEncoder().encodeTo(dirLangDataset, outBuf2),
        throwsA(
          isA<JsonLdProfileException>()
              .having(
                (e) => e.detectedProfile,
                'detectedProfile',
                RdfVersionProfile.rdf12Basic,
              )
              .having(
                (e) => e.message,
                'mentions RdfDirectionMode',
                contains('RdfDirectionMode'),
              )
              .having(
                (e) => e.toString(),
                'redacted',
                allOf(
                  isNot(contains('SECRET_DIR_TEXT')),
                  isNot(contains('SECRET_PW')),
                ),
              ),
        ),
      );
      expect(outBuf2.isEmpty, isTrue);
    });
  });

  group('Tier 1A maxQuads, BlankNode collision safety & deduplication', () {
    test(
      'enforces maxQuads on InMemoryDataset and custom Dataset wrappers',
      () {
        final s = IriTerm.parse('https://example.org/s');
        final p = IriTerm.parse('https://example.org/p');
        final ds = Dataset(<Quad>[
          Quad(Triple(s, p, Literal.string('1'))),
          Quad(Triple(s, p, Literal.string('2'))),
        ]);

        expect(
          () => fromRdf(
            ds,
            options: const JsonLdFromRdfOptions(
              quotas: JsonLdQuotas(maxQuads: 1),
            ),
          ),
          throwsA(
            isA<JsonLdQuotaException>().having(
              (e) => e.quota,
              'quota',
              JsonLdQuotaKind.maxQuads,
            ),
          ),
        );

        final customView = UnmodifiableDatasetView(ds);
        expect(
          () => fromRdf(
            customView,
            options: const JsonLdFromRdfOptions(
              quotas: JsonLdQuotas(maxQuads: 1),
            ),
          ),
          throwsA(
            isA<JsonLdQuotaException>().having(
              (e) => e.quota,
              'quota',
              JsonLdQuotaKind.maxQuads,
            ),
          ),
        );
      },
    );

    test('avoids BlankNode("b0") vs anonymous BlankNode() collisions in both encounter orders', () {
      final p = IriTerm.parse('https://example.org/p');
      final anon = BlankNode();
      final explicitB0 = BlankNode('b0');

      // Order 1: anonymous first -> claims _:b0, explicitB0 falls back to _:b1.
      final ds1 = Dataset(<Quad>[
        Quad(Triple(anon, p, Literal.string('first'))),
        Quad(Triple(explicitB0, p, Literal.string('second'))),
      ]);
      final res1 = fromRdf(ds1);
      expect(
        res1.map((n) => n['@id']).toList(),
        equals(<String>['_:b0', '_:b1']),
      );

      // Order 2: explicitB0 first -> claims _:b0, anonymous advances to _:b1.
      final ds2 = Dataset(<Quad>[
        Quad(Triple(explicitB0, p, Literal.string('first'))),
        Quad(Triple(anon, p, Literal.string('second'))),
      ]);
      final res2 = fromRdf(ds2);
      expect(
        res2.map((n) => n['@id']).toList(),
        equals(<String>['_:b0', '_:b1']),
      );

      // preserveBlankNodeLabels: false ignores debugLabel('z9') and numbers sequentially:
      final z9 = BlankNode('z9');
      final ds3 = Dataset(<Quad>[Quad(Triple(z9, p, Literal.string('v')))]);
      expect(
        fromRdf(
          ds3,
          options: const JsonLdFromRdfOptions(preserveBlankNodeLabels: false),
        ).single['@id'],
        '_:b0',
      );
    });

    test('deduplicates 50,000 high-fanout predicate values and structurally equal rdf:JSON literals in linear time', () {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final triples = <Triple>[
        for (var i = 0; i < 50000; i++) Triple(s, p, Literal.string('v$i')),
        Triple(s, p, Literal.typed('{"a":1,"b":2}', Rdf.json)),
        Triple(s, p, Literal.typed('{"b": 2, "a": 1}', Rdf.json)),
      ];
      final ds = Dataset();
      ds.defaultGraph.addAll(triples);

      final out = fromRdf(ds);
      final vals = out.single[p.value] as List<Object?>;
      // 50,000 distinct string values + 1 deduplicated rdf:JSON value object:
      expect(vals, hasLength(50001));
    });
  });

  group(
    'Tier 1A useNativeTypes, rdf:JSON, direction folding & chunked sink',
    () {
      test('converts XSD "+1", ".5", "2." with useNativeTypes, deduplicates "1.", and preserves overflow/INF', () {
        final s = IriTerm.parse('https://example.org/s');
        final p = IriTerm.parse('https://example.org/p');
        final ds = Dataset(<Quad>[
          Quad(Triple(s, p, Literal.typed('+1', Xsd.integer))),
          Quad(Triple(s, p, Literal.typed('1.', Xsd.double))),
          Quad(Triple(s, p, Literal.typed('.5', Xsd.double))),
          Quad(Triple(s, p, Literal.typed('2.', Xsd.double))),
          Quad(Triple(s, p, Literal.typed('0.1e999999999999999', Xsd.double))),
          Quad(Triple(s, p, Literal.typed('+INF', Xsd.double))),
          Quad(Triple(s, p, Literal.typed('True', Xsd.boolean))),
        ]);

        final res = fromRdf(
          ds,
          options: const JsonLdFromRdfOptions(useNativeTypes: true),
        );
        final vals = res.single[p.value] as List<Object?>;
        expect(
          vals,
          equals(<Object?>[
            <String, Object?>{'@value': 1},
            <String, Object?>{'@value': 0.5},
            <String, Object?>{'@value': 2},
            <String, Object?>{
              '@value': '0.1e999999999999999',
              '@type': XsdIris.double,
            },
            <String, Object?>{'@value': '+INF', '@type': XsdIris.double},
            <String, Object?>{'@value': 'True', '@type': XsdIris.boolean},
          ]),
        );
      });

      test('handles 5,000-deep rdf:JSON stack-safely and toggles allowJsonNoncharacters', () {
        const depth = 5000;
        final deepJson = '${'[' * depth}42${']' * depth}';
        final s = IriTerm.parse('https://example.org/s');
        final p = IriTerm.parse('https://example.org/p');
        final dsDeep = Dataset(<Quad>[
          Quad(Triple(s, p, Literal.typed(deepJson, Rdf.json))),
        ]);
        final res = fromRdf(
          dsDeep,
          options: const JsonLdFromRdfOptions(
            quotas: JsonLdQuotas(maxNestingDepth: depth),
          ),
        );
        expect(res, hasLength(1));

        final dsNonchar = Dataset(<Quad>[
          Quad(Triple(s, p, Literal.typed('"\uFFFE"', Rdf.json))),
        ]);
        expect(
          () => fromRdf(dsNonchar),
          throwsA(
            isA<JsonLdProcessingException>().having(
              (e) => e.code,
              'code',
              JsonLdErrorCode.invalidJsonLiteral,
            ),
          ),
        );
        expect(
          fromRdf(
            dsNonchar,
            options: const JsonLdFromRdfOptions(allowJsonNoncharacters: true),
          ),
          hasLength(1),
        );
      });

      test('handles i18n-datatype underscore check, compound-literal folding, and nested @list chains', () {
        final s = IriTerm.parse('https://example.org/s');
        final p = IriTerm.parse('https://example.org/p');

        // Underscore-less i18n datatype IRI stays a regular typed literal:
        final noUnderscore = IriTerm.parse('https://www.w3.org/ns/i18n#rtl');
        final withUnderscore = IriTerm.parse('https://www.w3.org/ns/i18n#_rtl');
        final dsI18n = Dataset(<Quad>[
          Quad(Triple(s, p, Literal.typed('a', noUnderscore))),
          Quad(Triple(s, p, Literal.typed('b', withUnderscore))),
        ]);
        final i18nOut = fromRdf(
          dsI18n,
          options: const JsonLdFromRdfOptions(
            rdfDirection: RdfDirectionMode.i18nDatatype,
          ),
        );
        expect(
          i18nOut.single[p.value],
          equals(<Object?>[
            <String, Object?>{
              '@value': 'a',
              '@type': 'https://www.w3.org/ns/i18n#rtl',
            },
            <String, Object?>{'@value': 'b', '@direction': 'rtl'},
          ]),
        );

        // Compound literal folding + invalid direction rejection:
        final clGood = BlankNode('cl1');
        final dsCl = Dataset(<Quad>[
          Quad(Triple(s, p, clGood)),
          Quad(Triple(clGood, Rdf.value, Literal.string('hello'))),
          Quad(Triple(clGood, Rdf.language, Literal.string('en'))),
          Quad(Triple(clGood, Rdf.direction, Literal.string('rtl'))),
          Quad(Triple(clGood, Rdf.type, Rdf.compoundLiteral)),
        ]);
        final clOut = fromRdf(
          dsCl,
          options: const JsonLdFromRdfOptions(
            rdfDirection: RdfDirectionMode.compoundLiteral,
          ),
        );
        expect(clOut, hasLength(1));
        expect(
          clOut.single[p.value],
          equals(<Object?>[
            <String, Object?>{
              '@value': 'hello',
              '@language': 'en',
              '@direction': 'rtl',
            },
          ]),
        );
        final clEncoded = const JsonLdEncoder(
          ordered: true,
          rdfDirection: RdfDirectionMode.compoundLiteral,
        ).convert(dsCl);
        expect(
          clEncoded,
          contains('{"@direction":"rtl","@language":"en","@value":"hello"}'),
        );

        // `ordered: true` sorts `@type`/`@value` on `rdf:JSON` value objects
        // while preserving parsed `@value` JSON map key encounter order:
        final dsJsonOrder = Dataset(<Quad>[
          Quad(Triple(s, p, Literal.typed('{"z":1,"a":2}', Rdf.json))),
        ]);
        expect(
          const JsonLdEncoder(ordered: true).convert(dsJsonOrder),
          contains('{"@type":"@json","@value":{"z":1,"a":2}}'),
        );

        final clBadDir = BlankNode('clBad');
        final dsBadDir = Dataset(<Quad>[
          Quad(Triple(s, p, clBadDir)),
          Quad(Triple(clBadDir, Rdf.value, Literal.string('hello'))),
          Quad(Triple(clBadDir, Rdf.direction, Literal.string('upwards'))),
        ]);
        expect(
          () => fromRdf(
            dsBadDir,
            options: const JsonLdFromRdfOptions(
              rdfDirection: RdfDirectionMode.compoundLiteral,
            ),
          ),
          throwsA(
            isA<JsonLdProcessingException>().having(
              (e) => e.code,
              'code',
              JsonLdErrorCode.invalidBaseDirection,
            ),
          ),
        );

        // Nested @list chain:
        final outer = BlankNode('outer');
        final inner = BlankNode('inner');
        final dsList = Dataset(<Quad>[
          Quad(Triple(s, p, outer)),
          Quad(Triple(outer, Rdf.first, inner)),
          Quad(Triple(outer, Rdf.rest, Rdf.nil)),
          Quad(Triple(inner, Rdf.first, Literal.string('item'))),
          Quad(Triple(inner, Rdf.rest, Rdf.nil)),
        ]);
        final encoded = const JsonLdEncoder(ordered: true).convert(dsList);
        expect(
          parseJsonStringSlice(encoded),
          equals(<Object?>[
            <String, Object?>{
              '@id': 'https://example.org/s',
              'https://example.org/p': <Object?>[
                <String, Object?>{
                  '@list': <Object?>[
                    <String, Object?>{
                      '@list': <Object?>[
                        <String, Object?>{'@value': 'item'},
                      ],
                    },
                  ],
                },
              ],
            },
          ]),
        );
      });

      test('JsonLdEncoder.startChunkedConversion enforces single-dataset sink contract', () {
        const encoder = JsonLdEncoder();

        // 0 datasets -> closes cleanly with 0 chunks emitted:
        final chunks0 = <String>[];
        encoder.startChunkedConversion(_ListStringSink(chunks0)).close();
        expect(chunks0, isEmpty);

        // 1 dataset -> emits valid JSON; 2nd add or add-after-close throws StateError:
        final chunks1 = <String>[];
        final sink1 = encoder.startChunkedConversion(_ListStringSink(chunks1));
        final ds = Dataset(<Quad>[
          Quad(
            Triple(
              IriTerm.parse('https://example.org/s'),
              IriTerm.parse('https://example.org/p'),
              Literal.string('ok'),
            ),
          ),
        ]);
        sink1.add(ds);
        expect(() => sink1.add(ds), throwsStateError);
        sink1.close();
        expect(() => sink1.add(ds), throwsStateError);
        expect(parseJsonStringSlice(chunks1.join()), hasLength(1));
      });
    },
  );
}

final class _ListStringSink implements Sink<String> {
  final List<String> chunks;
  _ListStringSink(this.chunks);

  @override
  void add(String data) => chunks.add(data);

  @override
  void close() {}
}
