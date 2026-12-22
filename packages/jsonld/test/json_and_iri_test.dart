import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:jsonld/src/collation/code_point_order.dart';
import 'package:jsonld/src/exception.dart';
import 'package:jsonld/src/iri/lax_iri_resolver.dart';
import 'package:jsonld/src/json/json_parser.dart';
import 'package:jsonld/src/json/json_writer.dart';
import 'package:jsonld/src/json/value_normalizer.dart';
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
}

final class StructCollectingSink implements Sink<String> {
  final List<String> chunks;
  StructCollectingSink(this.chunks);

  @override
  void add(String data) => chunks.add(data);

  @override
  void close() {}
}
