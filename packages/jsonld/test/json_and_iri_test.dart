import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:jsonld/src/codec/jsonld_value_encoder.dart';
import 'package:jsonld/src/collation/code_point_order.dart';
import 'package:jsonld/src/exception.dart';
import 'package:jsonld/src/input.dart';
import 'package:jsonld/src/iri/lax_iri_resolver.dart';
import 'package:jsonld/src/json/json_parser.dart';
import 'package:jsonld/src/json/json_writer.dart';
import 'package:jsonld/src/json/value_normalizer.dart';
import 'package:jsonld/src/loader/document_loader.dart';
import 'package:jsonld/src/quotas.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:test/test.dart';

void main() {
  group('RFC 8259 JSON parser & UTF-8 pre-validator', () {
    test('rejects leading UTF-8 BOM and unquoted U+FEFF BOM', () {
      final utf8Bom = <int>[0xEF, 0xBB, 0xBF, 0x7B, 0x7D];
      expect(
        () => parseJsonUtf8Slice(utf8Bom),
        throwsA(
          isA<JsonLdSyntaxException>()
              .having((e) => e.offset, 'offset', 0)
              .having((e) => e.line, 'line', 1)
              .having((e) => e.column, 'column', 1)
              .having((e) => e.source, 'source', isNull),
        ),
      );
      expect(
        () => parseJsonStringSlice('\uFEFF{}'),
        throwsA(
          isA<JsonLdSyntaxException>()
              .having((e) => e.offset, 'offset', 0)
              .having((e) => e.source, 'source', isNull),
        ),
      );
    });

    test(
      'computes exact byte offset and line/column on UTF-8 slice errors',
      () {
        final prefix = <int>[0xFF, 0xFF];
        final validBody = utf8.encode('{\n  "a": 1,\n  "b": ]');
        final buf = <int>[...prefix, ...validBody];
        expect(
          () => parseJsonUtf8Slice(buf, start: 2, end: buf.length),
          throwsA(
            isA<JsonLdSyntaxException>()
                .having((e) => e.line, 'line', 3)
                .having((e) => e.column, 'column', 8)
                .having((e) => e.offset, 'offset', 2 + validBody.length - 1),
          ),
        );

        // Out-of-range non-Uint8List integer element:
        expect(
          () => parseJsonUtf8Slice(<int>[0x7B, 256, 0x7D]),
          throwsA(
            isA<JsonLdSyntaxException>().having((e) => e.offset, 'offset', 1),
          ),
        );

        // Malformed UTF-8 sequence:
        expect(
          () => parseJsonUtf8Slice(
            Uint8List.fromList(<int>[0x22, 0xC0, 0x80, 0x22]),
          ),
          throwsA(
            isA<JsonLdSyntaxException>().having((e) => e.offset, 'offset', 1),
          ),
        );
      },
    );

    test(
      'enforces identical single-charge maxInputBytes for .json and .utf8',
      () {
        const sample = '{"emoji":"😀","escaped":"\\u0041"}';
        final encoded = utf8.encode(sample);

        final budgetJsonOk = InputByteBudget(encoded.length);
        expect(
          parseJsonStringSlice(sample, byteBudget: budgetJsonOk),
          equals(<String, Object?>{'emoji': '😀', 'escaped': 'A'}),
        );
        expect(budgetJsonOk.usedBytes, encoded.length);

        final budgetUtf8Ok = InputByteBudget(encoded.length);
        expect(
          parseJsonUtf8Slice(encoded, byteBudget: budgetUtf8Ok),
          equals(<String, Object?>{'emoji': '😀', 'escaped': 'A'}),
        );
        expect(budgetUtf8Ok.usedBytes, encoded.length);

        expect(
          () => parseJsonStringSlice(
            sample,
            byteBudget: InputByteBudget(encoded.length - 1),
          ),
          throwsA(
            isA<JsonLdQuotaException>().having(
              (e) => e.quota,
              'quota',
              JsonLdQuotaKind.maxInputBytes,
            ),
          ),
        );
        expect(
          () => parseJsonUtf8Slice(
            encoded,
            byteBudget: InputByteBudget(encoded.length - 1),
          ),
          throwsA(
            isA<JsonLdQuotaException>().having(
              (e) => e.quota,
              'quota',
              JsonLdQuotaKind.maxInputBytes,
            ),
          ),
        );
      },
    );

    test(
      'preserves LinkedHashMap encounter order and rejects duplicate keys',
      () {
        final parsed = parseJsonStringSlice(
          '{"z": 1, "a": 2, "m": 3}',
        ) as Map<String, Object?>;
        expect(parsed.keys.toList(), equals(<String>['z', 'a', 'm']));

        expect(
          () => parseJsonStringSlice('{"a": 1, "\\u0061": 2}'),
          throwsA(
            isA<JsonLdSyntaxException>().having((e) => e.offset, 'offset', 9),
          ),
        );
      },
    );

    test('rejects lone surrogates and toggles allowNoncharacters', () {
      expect(
        () => parseJsonStringSlice(r'"\uD800"'),
        throwsA(isA<JsonLdSyntaxException>()),
      );
      expect(
        () => parseJsonStringSlice(r'"\uDC00"'),
        throwsA(isA<JsonLdSyntaxException>()),
      );
      expect(
        parseJsonStringSlice(r'"\uFFFE"', allowNoncharacters: true),
        equals('\uFFFE'),
      );
      expect(
        () => parseJsonStringSlice(r'"\uFFFE"', allowNoncharacters: false),
        throwsA(isA<JsonLdSyntaxException>()),
      );
      expect(
        () =>
            parseJsonStringSlice(r'"\uD83F\uDFFE"', allowNoncharacters: false),
        throwsA(isA<JsonLdSyntaxException>()),
      );
    });

    test('enforces independent per-input maxContainers ceiling', () {
      expect(parseJsonStringSlice('[{}, {}]', maxContainers: 3), hasLength(2));
      expect(
        () => parseJsonStringSlice('[{}, {}, {}]', maxContainers: 3),
        throwsA(
          isA<JsonLdQuotaException>()
              .having((e) => e.quota, 'quota', JsonLdQuotaKind.maxExpandedNodes)
              .having((e) => e.maxAllowed, 'maxAllowed', 3)
              .having((e) => e.observed, 'observed', 4),
        ),
      );
    });

    test('handles 5,000-level nesting without stack overflow', () {
      const depth = 5000;
      final nested = '${'[' * depth}1${']' * depth}';
      final parsed = parseJsonStringSlice(nested, maxNestingDepth: depth);
      final roundTripped = encodeJsonString(parsed);
      expect(roundTripped.length, nested.length);
      expect(
        jsonStructuralEquals(parsed, parseJsonStringSlice(roundTripped)),
        isTrue,
      );
      expect(jsonStructuralHash(parsed), isNonZero);
    });
  });

  group('Numeric normalization & W3C §8.6 / ECMA-262 formatting', () {
    test('normalizes ±0.0, safe integers, [2^53, 10^21), and overflow', () {
      expect(parseJsonStringSlice('-0.0'), equals(0));
      expect(parseJsonStringSlice('1.0'), equals(1));
      expect(
        parseJsonStringSlice('9007199254740991'),
        equals(9007199254740991),
      );
      final bigFloat = parseJsonStringSlice('1e20') as num;
      expect(
        BigInt.from(bigFloat.toDouble()).toString(),
        '100000000000000000000',
      );
      expect(formatEs6Number(1e20), '100000000000000000000');
      expect(formatEs6Number(1e21), '1e+21');
      expect(formatEs6Number(-0.0), '0');

      expect(formatJsonLdDouble15(0.0), '0.0E0');
      expect(formatJsonLdDouble15(-0.0), '0.0E0');
      expect(formatJsonLdDouble15(1.0), '1.0E0');
      expect(formatJsonLdDouble15(5.3), '5.3E0');
      expect(formatJsonLdDouble15(9.9), '9.9E0');
      expect(formatJsonLdDouble15(1e21), '1.0E21');
      expect(formatJsonLdDouble15(0.05), '5.0E-2');

      expect(
        () => parseJsonStringSlice('1e400'),
        throwsA(isA<JsonLdSyntaxException>()),
      );
    });

    test('BatchingStringSink never splits UTF-16 surrogate pairs', () {
      final chunks = <String>[];
      final sink = StructCollectingSink(chunks);
      final batching = BatchingStringSink(sink, batchCodeUnits: 4);
      // 'abc' (3 units) + '😀' (2 units: high surrogate sits at index 3!)
      batching
        ..write('abc😀def')
        ..close();
      for (final chunk in chunks) {
        expect(findUnpairedSurrogateOffset(chunk), -1);
      }
      expect(chunks.join(), 'abc😀def');
    });
  });

  group('Pre-parsed JSON value normalizer & O(|V|+|E|) snapshotter', () {
    test('rejects Uint8List, BigInt, cycles, custom objects, and duplicate Map keys', () {
      expect(
        () => normalizeParsedJsonValue(Uint8List(4)),
        throwsA(isA<JsonLdSyntaxException>()),
      );
      expect(
        () => normalizeParsedJsonValue(BigInt.one),
        throwsA(isA<JsonLdSyntaxException>()),
      );
      expect(
        () => normalizeParsedJsonValue(double.nan),
        throwsA(isA<JsonLdSyntaxException>()),
      );
      expect(
        () => normalizeParsedJsonValue(Object()),
        throwsA(isA<JsonLdSyntaxException>()),
      );

      final cyc = <Object?>[];
      cyc.add(cyc);
      expect(
        () => freezeParsedDocumentSnapshot(cyc),
        throwsA(isA<JsonLdSyntaxException>()),
      );
      expect(
        () => normalizeParsedJsonValue(cyc),
        throwsA(isA<JsonLdSyntaxException>()),
      );

      // Custom identity-equality Map with two distinct equal String keys:
      final dupMap = LinkedHashMap<String, Object?>.identity();
      final k1 = String.fromCharCodes(<int>[0x61, 0x62]);
      final k2 = String.fromCharCodes(<int>[0x61, 0x62]);
      dupMap[k1] = 1;
      dupMap[k2] = 2;
      if (dupMap.length == 2) {
        expect(
          () => normalizeParsedJsonValue(dupMap),
          throwsA(isA<JsonLdSyntaxException>()),
        );
        final snap = freezeParsedDocumentSnapshot(dupMap);
        expect(
          () => normalizeParsedJsonValue(snap),
          throwsA(isA<JsonLdSyntaxException>()),
        );
      }
    });

    test('snapshots 32-level diamond DAG in O(|V|+|E|) and aborts on normalization quota', () {
      Object node = <String, Object?>{'leaf': 1};
      for (var i = 0; i < 32; i++) {
        node = <Object?>[node, node];
      }
      final frozen = freezeParsedDocumentSnapshot(node);
      expect(frozen, isA<List<Object?>>());
      expect(
        () => normalizeParsedJsonValue(
          frozen,
          maxContainers: 1024,
          byteBudget: InputByteBudget(65536),
        ),
        throwsA(isA<JsonLdQuotaException>()),
      );

      // Within-quota small shared DAG succeeds and detaches copies:
      final sharedLeaf = <String, Object?>{'k': 1.0};
      final smallDag = <Object?>[sharedLeaf, sharedLeaf];
      final normalized = normalizeParsedJsonValue(smallDag) as List<Object?>;
      expect(
        normalized,
        equals(<Object?>[
          <String, Object?>{'k': 1},
          <String, Object?>{'k': 1},
        ]),
      );
      expect(identical(normalized[0], normalized[1]), isFalse);
    });
  });

  group(
    'Unicode code-point collation, IRI resolution, keywords & redaction',
    () {
      test(
        'compareCodePoints sorts U+E000..U+FFFF before U+10000..U+10FFFF',
        () {
          final list = <String>['\u{10000}', '\uFFFF', '\uE000', '\uD7FF'];
          list.sort(compareCodePoints);
          expect(
            list,
            equals(<String>['\uD7FF', '\uE000', '\uFFFF', '\u{10000}']),
          );
        },
      );

      test('recognizes 33 keywords, @"1*ALPHA forms, blank node suffixes, and lax IRIs', () {
        expect(isJsonLdKeyword('@context'), isTrue);
        expect(isJsonLdKeyword('@included'), isTrue);
        expect(isJsonLdKeyword('@preserve'), isTrue);
        expect(isJsonLdKeyword('@omitDefault'), isTrue);
        expect(isJsonLdKeyword('@unknown'), isFalse);

        expect(hasKeywordForm('@unknown'), isTrue);
        expect(hasKeywordForm('@'), isFalse);
        expect(hasKeywordForm('@foo-bar'), isFalse);

        expect(isValidBlankNodeLabel('z0'), isTrue);
        expect(isValidBlankNodeLabel('a.b'), isTrue);
        expect(isValidBlankNodeLabel('a.'), isFalse);
        expect(isValidBlankNodeLabel('_:z0'), isFalse);

        expect(
          resolveLaxIri('http://invalid/<>/', 'test'),
          'http://invalid/<>/test',
        );
        expect(
          resolveLaxIri('http://example.org/a/b/c', '../d z'),
          'http://example.org/a/d z',
        );
      });

      test('scrubs credentials, query/fragment secrets, Bidi_Control, and >64 pointer segments', () {
        final procErr = JsonLdProcessingException(
          code: JsonLdErrorCode.loadingRemoteContextFailed,
          message:
              'Failed loading https://user:SECRET_PASS@ctx.example/v1.jsonld?api_key=SECRET_99#frag_secret '
              'and v1.jsonld?api_key=REL_SECRET_88\u202E',
          jsonPointer:
              '/https:~1~1user:SECRET_PASS@host.example~1prop?tok=SEC_77',
          offendingTerm: 'v1.jsonld?api_key=TERM_SECRET_66#frag',
          documentUrl: 'https://admin:TOP_SECRET@doc.example/a?jwt=JWT_55#f',
          contextChain: List<String>.generate(
            70,
            (i) => 'https://u:PASS_$i@ctx.example/$i?k=KEY_$i',
          ),
        );

        final rendered =
            '${procErr.message} ${procErr.toString()} '
            '${procErr.jsonPointer} ${procErr.offendingTerm} '
            '${procErr.redactedDocumentUrl} ${procErr.redactedContextChain}';
        expect(rendered, isNot(contains('SECRET')));
        expect(rendered, isNot(contains('JWT_55')));
        expect(rendered, isNot(contains('PASS_')));
        expect(rendered, isNot(contains('KEY_')));
        expect(rendered, isNot(contains('\u202E')));
        expect(procErr.jsonPointer, '/https:~1~1***@host.example~1prop');
        expect(procErr.redactedContextChain, hasLength(64));
        expect(procErr.redactedContextChain[32], '...');
        expect(procErr.source, isNull);

        final longPointerErr = buildProcessingExceptionFromRawPointer(
          code: JsonLdErrorCode.invalidIdValue,
          rawPointerSegments: List<String>.generate(
            70,
            (i) => 'seg$i?k=SECRET',
          ),
        );
        expect(longPointerErr.jsonPointer!.split('/').length - 1, 64);
        expect(longPointerErr.jsonPointer, isNot(contains('SECRET')));

        final secretTriple = Triple(
          IriTerm.parse('https://user:PASS@example.org/s?tok=SEC_1#f'),
          IriTerm.parse('https://example.org/p?tok=SEC_2'),
          Literal.langString('PRIVATE_LITERAL_999', 'en', BaseDirection.rtl),
        );
        final excerpt = formatRedactedQuadExcerpt(secretTriple);
        expect(excerpt, contains('<redacted-literal>@en--rtl'));
        expect(excerpt, isNot(contains('PRIVATE_LITERAL_999')));
        expect(excerpt, isNot(contains('PASS')));
        expect(excerpt, isNot(contains('SEC_')));

        final profileErr = JsonLdProfileException(
          detectedProfile: RdfVersionProfile.rdf12Basic,
          offendingQuadExcerpt: excerpt,
        );
        expect(profileErr.toString(), contains('RDF 1.2-basic'));
        expect(profileErr.toString(), isNot(contains('PRIVATE_LITERAL_999')));

        final warning = buildStructuredRefWarning(
          kind: JsonLdWarningKind.malformedIriDropped,
          prefix: 'Dropped relative IRI',
          rawReference: 'v1.jsonld?api_key=WARN_SECRET#frag',
        );
        expect(warning.toString(), isNot(contains('WARN_SECRET')));
        expect(warning.toString(), isNot(contains('frag')));

        expect(
          () => validateQuotas(const JsonLdQuotas(maxNestingDepth: -1)),
          throwsRangeError,
        );
        expect(
          () => validateQuotas(const JsonLdQuotas(maxQuads: 0)),
          throwsRangeError,
        );
      });
    },
  );

  group('JsonLdValueEncoder totality, indentation & atomic pre-flight', () {
    test(
      'serializes deep/wide trees, noncharacters, shared DAGs & ES6 floats',
      () {
        final shared = <String, Object?>{
          'url': 'https://example.org/a/b',
          'bigFloat': 1e20,
          'negZero': -0.0,
          'nonchar': '\uFFFE\uFFFF\uFDD0',
          'emptyList': <Object?>[],
          'emptyMap': <String, Object?>{},
        };
        final dag = <String, Object?>{'left': shared, 'right': shared};

        final compactOut = jsonLdValueEncoder.convert(dag);
        expect(compactOut, contains('"https://example.org/a/b"'));
        expect(compactOut, isNot(contains(r'\/')));
        expect(compactOut, contains('100000000000000000000'));
        expect(compactOut, contains('"negZero":0'));
        expect(compactOut, contains('\uFFFE\uFFFF\uFDD0'));

        // 5,000-level nested list succeeds in O(1) call-stack space with no
        // artificial output depth ceiling:
        Object deep = 'leaf';
        for (var i = 0; i < 5000; i++) {
          deep = <Object?>[deep];
        }
        final deepJson = jsonLdValueEncoder.convert(deep);
        expect(deepJson.startsWith('[' * 5000), isTrue);
        expect(deepJson.endsWith('"leaf"${']' * 5000}'), isTrue);
      },
    );

    test('formats valid indents (including empty and >16-unit whitespace) and rejects non-whitespace', () {
      const value = <String, Object?>{
        'a': <Object?>[1, 2],
        'b': <String, Object?>{},
        'c': <Object?>[],
      };

      expect(
        const JsonLdValueEncoder(indent: '  ').convert(value),
        '{\n  "a": [\n    1,\n    2\n  ],\n  "b": {},\n  "c": []\n}',
      );
      expect(
        const JsonLdValueEncoder(indent: '').convert(value),
        '{\n"a": [\n1,\n2\n],\n"b": {},\n"c": []\n}',
      );
      final wideIndent = ' ' * 24;
      expect(
        JsonLdValueEncoder(indent: wideIndent)
            .convert(<String, Object?>{'x': 1}),
        '{\n$wideIndent"x": 1\n}',
      );
      expect(
        const JsonLdValueEncoder(indent: '\t\r\n ').convert(<Object?>[true]),
        '[\n\t\r\n true\n]',
      );

      for (final bad in <String>['x', '  .', '--', '\u00A0']) {
        final badEnc = JsonLdValueEncoder(indent: bad);
        expect(() => badEnc.convert(1), throwsArgumentError);
        expect(() => badEnc.encodeTo(1, StringBuffer()), throwsArgumentError);
        expect(
          () => badEnc.startChunkedConversion(StructCollectingSink(<String>[])),
          throwsArgumentError,
        );
      }
    });

    test('aborts atomically with zero characters emitted on invalid trees', () {
      final cycleList = <Object?>['valid-prefix'];
      cycleList.add(cycleList);

      final cycleMap = <String, Object?>{'ok': 'first'};
      cycleMap['self'] = cycleMap;

      final dupMap = LinkedHashMap<String, Object?>.identity();
      dupMap[String.fromCharCodes(<int>[0x6B])] = 1;
      dupMap[String.fromCharCodes(<int>[0x6B])] = 2;

      final invalidInputs = <Object?>[
        cycleList,
        cycleMap,
        <String, Object?>{'ok': 1, 'bytesEmpty': Uint8List(0)},
        <String, Object?>{
          'ok': 1,
          'bytes': Uint8List.fromList(<int>[1, 2]),
        },
        <String, Object?>{'ok': 1, 'buf': Uint8List(2).buffer},
        <String, Object?>{'ok': 1, 'loneHi': 'prefix\uD800'},
        <String, Object?>{'\uDC00badKey': 1},
        <String, Object?>{'ok': 1, 'nan': double.nan},
        <String, Object?>{'ok': 1, 'inf': double.infinity},
        <String, Object?>{'ok': 1, 'custom': Object()},
        <Object?, Object?>{123: 'non-string-key'},
        if (dupMap.length == 2) dupMap,
      ];

      // On 64-bit VM/Wasm runtimes, `1 << 53` + 1 is a distinct `int` outside
      // ±(2^53 - 1) (`9007199254740993 is! double`).
      const unsafeIntCandidate = 9007199254740992;
      if ((unsafeIntCandidate as Object) is! double) {
        invalidInputs.add(<String, Object?>{'unsafeInt': unsafeIntCandidate});
      }

      for (final bad in invalidInputs) {
        expect(
          () => jsonLdValueEncoder.convert(bad),
          throwsA(isA<JsonLdSyntaxException>()),
        );

        final buf = StringBuffer();
        expect(
          () => jsonLdValueEncoder.encodeTo(bad, buf),
          throwsA(isA<JsonLdSyntaxException>()),
        );
        expect(buf.isEmpty, isTrue);

        final chunks = <String>[];
        final chunkSink = jsonLdValueEncoder.startChunkedConversion(
          StructCollectingSink(chunks),
        );
        expect(() => chunkSink.add(bad), throwsA(isA<JsonLdSyntaxException>()));
        expect(chunks, isEmpty);
      }

      // Single-value chunked contract:
      final okChunks = <String>[];
      final okSink = const JsonLdValueEncoder(indent: '  ')
          .startChunkedConversion(StructCollectingSink(okChunks));
      okSink.add(<String, Object?>{'hello': 'world'});
      expect(() => okSink.add(1), throwsStateError);
      okSink.close();
      expect(() => okSink.add(1), throwsStateError);
      expect(okChunks.join(), '{\n  "hello": "world"\n}');
    });
  });

  group('W3C §6.2 Step 10 compactRelativeLaxIri', () {
    test('relativizes authority-only, ancestor, self, keyword-like & double-slash IRIs with round-trip verification', () {
      const cases = <(String, String, String)>[
        // Authority-only empty base path:
        ('https://example.org', 'https://example.org', ''),
        ('https://example.org', 'https://example.org#me', '#me'),
        ('https://example.org', 'https://example.org?q=1', '?q=1'),
        ('https://example.org', 'https://example.org/a', 'a'),
        ('https://example.org#frag', 'https://example.org/a/b', 'a/b'),
        // Self non-slash vs slash vs query (#t0076):
        (
          'http://example.com/api/things/1',
          'http://example.com/api/things/1',
          '1',
        ),
        (
          'http://example.com/api/things/',
          'http://example.com/api/things/',
          '',
        ),
        (
          'http://example.com/api/things/1?x=1',
          'http://example.com/api/things/1?x=1',
          '',
        ),
        (
          'http://example.com/api/things/1?x=1',
          'http://example.com/api/things/1',
          '1',
        ),
        (
          'http://example.com/api/things/?x=1',
          'http://example.com/api/things/',
          './',
        ),
        // Ancestor climbing (#t0045, #t0066):
        (
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld',
          'https://w3c.github.io/json-ld-api/tests/compact/link',
          'link',
        ),
        (
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld',
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld#fragment-works',
          '#fragment-works',
        ),
        (
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld',
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld?query=works',
          '?query=works',
        ),
        (
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld',
          'https://w3c.github.io/json-ld-api/tests/compact/',
          './',
        ),
        (
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld',
          'https://w3c.github.io/json-ld-api/tests/',
          '../',
        ),
        (
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld',
          'https://w3c.github.io/json-ld-api/',
          '../../',
        ),
        (
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld',
          'https://w3c.github.io/json-ld-api/parent#fragment',
          '../../parent#fragment',
        ),
        (
          'https://w3c.github.io/json-ld-api/tests/compact/0066-in.jsonld',
          'https://w3c.github.io/parent-parent-eq-root',
          '../../../parent-parent-eq-root',
        ),
        // Keyword-like (@"1*ALPHA, #t0111), colon segment, and double-slash `a//b`:
        ('http://localhost/', 'http://localhost/@special', './@special'),
        ('http://localhost/dir/doc', 'http://localhost/dir/a:b', './a:b'),
        ('https://example.org/a/x', 'https://example.org/a//b', './/b'),
        // Non-matching scheme/authority or raw dot segment on target IRI:
        (
          'https://example.org/a',
          'http://example.org/a',
          'http://example.org/a',
        ),
        ('https://example.org/a', 'https://other.org/a', 'https://other.org/a'),
        (
          'https://example.org/a/b',
          'https://example.org/a/../b',
          'https://example.org/a/../b',
        ),
        (
          'https://example.org/a/b',
          'https://example.org',
          'https://example.org',
        ),
      ];

      for (final (base, target, expected) in cases) {
        final actual = compactRelativeLaxIri(base, target);
        expect(actual, expected, reason: 'base=$base target=$target');
        expect(
          actual.startsWith('/'),
          isFalse,
          reason: 'must never emit root-relative /...',
        );
        if (actual != target) {
          expect(
            resolveLaxIri(base, actual),
            target,
            reason: 'round-trip base=$base rel=$actual',
          );
        }
      }

      expect(
        compactRelativeLaxIri(null, 'https://example.org/a'),
        'https://example.org/a',
      );
    });
  });

  group('Shared addJsonLdValue, InMemoryDocumentLoader fallbacks & Error propagation', () {
    test('addJsonLdValue preserves null values and initializes empty asArray lists', () {
      final map = <String, Object?>{};
      addJsonLdValue(map, 'nullProp', null);
      expect(map.containsKey('nullProp'), isTrue);
      expect(map['nullProp'], isNull);

      addJsonLdValue(map, 'nullProp', 'second');
      expect(map['nullProp'], equals(<Object?>[null, 'second']));

      addJsonLdValue(map, 'emptyArr', const <Object?>[], asArray: true);
      expect(map['emptyArr'], equals(const <Object?>[]));

      addJsonLdValue(map, 'droppedEmpty', const <Object?>[], asArray: false);
      expect(map.containsKey('droppedEmpty'), isFalse);
    });

    test('InMemoryDocumentLoader lookup, sync/async fallbacks & unwrapped StateError', () async {
      final pinnedIri = Iri.parse('https://example.org/ctx');
      final pinnedWithFrag = Iri.parse('https://example.org/ctx#v1');
      final fallbackIri = Iri.parse('https://example.org/other');

      final catalog = InMemoryDocumentLoader.fromJsonMap(<String, String>{
        pinnedIri.value: '{"@context": {"name": "https://schema.org/name"}}',
      });

      expect(catalog.lookup(pinnedIri), isNotNull);
      // Exact IRI equality: `#v1` misses fragmentless `ctx`:
      expect(catalog.lookup(pinnedWithFrag), isNull);

      var syncFallbackCalls = 0;
      final syncComposed = catalog.withSyncFallback((
        url, {
        options = const LoadDocumentOptions(),
      }) {
        syncFallbackCalls++;
        return RemoteDocument.json('{"@context": {}}', documentUrl: url);
      });
      expect(syncComposed(pinnedIri).documentUrl, pinnedIri);
      expect(syncFallbackCalls, 0);
      expect(syncComposed(fallbackIri).documentUrl, fallbackIri);
      expect(syncFallbackCalls, 1);

      var asyncFallbackCalls = 0;
      final asyncComposed = catalog.withAsyncFallback((
        url, {
        options = const LoadDocumentOptions(),
      }) async {
        asyncFallbackCalls++;
        return RemoteDocument.json('{"@context": {}}', documentUrl: url);
      });
      expect((await asyncComposed(pinnedIri)).documentUrl, pinnedIri);
      expect(asyncFallbackCalls, 0);
      expect((await asyncComposed(fallbackIri)).documentUrl, fallbackIri);
      expect(asyncFallbackCalls, 1);

      // Non-Exception `Error` (e.g. post-close `StateError`) propagates unwrapped:
      expect(
        () => loadAndConsumeSync(
          (url, {options = const LoadDocumentOptions()}) =>
              throw StateError('Loader is closed'),
          fallbackIri,
          options: const LoadDocumentOptions(),
          isRemoteContext: false,
          quotas: const JsonLdQuotas(),
          byteBudget: InputByteBudget(null),
        ),
        throwsStateError,
      );
      await expectLater(
        () => loadAndConsumeAsync(
          (url, {options = const LoadDocumentOptions()}) =>
              Future<RemoteDocument>.error(StateError('Loader is closed')),
          fallbackIri,
          options: const LoadDocumentOptions(),
          isRemoteContext: true,
          quotas: const JsonLdQuotas(),
          byteBudget: InputByteBudget(null),
        ),
        throwsStateError,
      );
    });
  });
}

final class StructCollectingSink implements Sink<String> {
  final List<String> chunks;
  StructCollectingSink(this.chunks);

  @override
  void add(String data) => chunks.add(data);

  @override
  void close() {}
}
