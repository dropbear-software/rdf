import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rfc8785/rfc8785.dart';
import 'package:test/test.dart';

final class _SpyDomainObject {
  int toJsonCalls = 0;
  int toStringCalls = 0;

  Map<String, Object?> toJson() {
    toJsonCalls++;
    return <String, Object?>{'leaked': true};
  }

  @override
  String toString() {
    toStringCalls++;
    return 'SECRET_SPY_TOSTRING';
  }
}

List<int> _all66Noncharacters() => <int>[
  for (var cp = 0xFDD0; cp <= 0xFDEF; cp++) cp,
  for (var plane = 0; plane <= 16; plane++) ...<int>[
    (plane * 0x10000) + 0xFFFE,
    (plane * 0x10000) + 0xFFFF,
  ],
];

void _expectValidEncode(
  Object? input,
  String expected, {
  JcsCanonicalizer instance = jcs,
}) {
  final expectedBytes = utf8.encode(expected);
  expect(instance.encode(input), equals(expected));
  expect(instance.encodeUtf8(input), equals(expectedBytes));
  expect(instance.tryEncode(input), equals(expected));
  expect(instance.tryEncodeUtf8(input), equals(expectedBytes));
}

JcsException _expectInvalidEncode(
  Object? input,
  JcsErrorReason expectedReason, {
  JcsCanonicalizer instance = jcs,
}) {
  expect(instance.tryEncode(input), isNull);
  expect(instance.tryEncodeUtf8(input), isNull);

  late JcsException caught;
  expect(
    () => instance.encode(input),
    throwsA(
      isA<JcsException>().having(
        (e) {
          caught = e;
          return e.reason;
        },
        'reason',
        expectedReason,
      ),
    ),
  );
  expect(
    () => instance.encodeUtf8(input),
    throwsA(
      isA<FormatException>().having(
        (e) => (e as JcsException).reason,
        'reason',
        expectedReason,
      ),
    ),
  );
  expect(caught.offset, isNull);
  expect(caught.source, isNull);
  return caught;
}

void main() {
  group('JcsCanonicalizer.encode* valid primitives and containers', () {
    test('encodes root primitives, numbers, strings, lists, and dynamic maps', () {
      _expectValidEncode(null, 'null');
      _expectValidEncode(true, 'true');
      _expectValidEncode(false, 'false');
      _expectValidEncode(0, '0');
      _expectValidEncode(-0.0, '0');
      _expectValidEncode(42, '42');
      _expectValidEncode(-9007199254740991, '-9007199254740991');
      _expectValidEncode(9007199254740991, '9007199254740991');
      _expectValidEncode(4.50, '4.5');
      _expectValidEncode(1e20, '100000000000000000000');
      _expectValidEncode(1e21, '1e+21');
      _expectValidEncode(1e-6, '0.000001');
      _expectValidEncode(1e-7, '1e-7');
      _expectValidEncode(1e30, '1e+30');
      _expectValidEncode(9007199254740992.0, '9007199254740992');

      // Preserves unnormalized combining sequence A + U+030A without NFC -> Å.
      _expectValidEncode('A\u030a', '"A\u030a"');

      // Control and special character escaping per RFC 8785 Section 3.2.2.2.
      _expectValidEncode(
        '\x00\x08\x09\x0a\x0c\x0d\x0f\x1f"\\/\x7f€😀',
        r'"\u0000\b\t\n\f\r\u000f\u001f\"\\/'
            '\x7f€😀"',
      );

      // Dynamic map with UTF-16 sorting (supplementary U+1F602 before BMP U+FB33).
      final dynamicMap = <dynamic, dynamic>{
        '\uFB33': 2,
        '\u{1F602}': 1,
        'a': <Object?>[true, null, -0.0],
      };
      _expectValidEncode(
        dynamicMap,
        '{"a":[true,null,0],"\u{1F602}":1,"\uFB33":2}',
      );
    });
  });

  group('JcsCanonicalizer.encode* numeric, string, key, and type rejections', () {
    test('enforces contiguous +/-(2^53 - 1) safe-integer bounds on 64-bit int targets', () {
      var safeMax = 9007199254740991;
      // Prevent compile-time constant folding so runtime values are tested.
      if (safeMax < 0) {
        safeMax = 0;
      }
      final two53 = safeMax + 1; // 9007199254740992
      final two53Plus1 = two53 + 1; // 9007199254740993
      final two62 = two53 * 512; // 2^62
      final int64Max = (two62 - 1) + two62; // 9223372036854775807
      final int64Min = -two62 - two62; // -9223372036854775808

      if (!identical(1, 1.0)) {
        // VM and dart2wasm have distinct 64-bit `int`.
        for (final unsafe in <int>[
          two53,
          -two53,
          two53Plus1,
          -two53Plus1,
          int64Max,
          int64Min,
        ]) {
          final ex = _expectInvalidEncode(unsafe, JcsErrorReason.unsafeInteger);
          expect(ex.message, contains('RFC 8785 Appendix D'));
        }
      } else {
        // On dart2js, unified JS Number values are `double` instances.
        _expectValidEncode(two53, '9007199254740992');
        _expectValidEncode(int64Max, '9223372036854776000');
        _expectValidEncode(int64Min, '-9223372036854776000');
      }
    });

    test('rejects NaN and +/-Infinity', () {
      _expectInvalidEncode(double.nan, JcsErrorReason.nonFiniteNumber);
      _expectInvalidEncode(double.infinity, JcsErrorReason.nonFiniteNumber);
      _expectInvalidEncode(
        double.negativeInfinity,
        JcsErrorReason.nonFiniteNumber,
      );
    });

    test(
      'rejects lone surrogates and handles all 66 Unicode noncharacters',
      () {
        final loneHigh = String.fromCharCode(0xD800);
        final loneLow = String.fromCharCode(0xDC00);
        final highPlusAscii = '${String.fromCharCode(0xD83D)}a';

        for (final bad in <String>[loneHigh, loneLow, highPlusAscii]) {
          _expectInvalidEncode(bad, JcsErrorReason.loneSurrogate);
          _expectInvalidEncode(<String, Object?>{
            bad: 1,
          }, JcsErrorReason.loneSurrogate);
        }

        final nonchars = _all66Noncharacters();
        expect(nonchars.length, equals(66));
        for (final cp in nonchars) {
          final s = String.fromCharCode(cp);
          _expectValidEncode(s, '"$s"', instance: jcs);
          _expectValidEncode(
            <String, Object?>{s: 1},
            '{"$s":1}',
            instance: jcs,
          );
          _expectInvalidEncode(
            s,
            JcsErrorReason.disallowedNoncharacter,
            instance: jcsIJson,
          );
          _expectInvalidEncode(
            <String, Object?>{s: 1},
            JcsErrorReason.disallowedNoncharacter,
            instance: jcsIJson,
          );
        }
      },
    );

    test(
      'rejects duplicate keys on custom-equality Maps and non-String Map keys',
      () {
        final identityMap = LinkedHashMap<String, Object?>(
          equals: identical,
          hashCode: identityHashCode,
        );
        final k1 = String.fromCharCodes(const <int>[0x6B, 0x65, 0x79]);
        final k2 = String.fromCharCodes(const <int>[0x6B, 0x65, 0x79]);
        identityMap[k1] = 1;
        identityMap[k2] = 2;
        if (identityMap.length == 2) {
          _expectInvalidEncode(identityMap, JcsErrorReason.duplicateObjectKey);
        }

        const badKey = 123;
        final keyTypeName = '${badKey.runtimeType}';
        expect(keyTypeName, isNotEmpty);
        final nonStringEx = _expectInvalidEncode(<Object?, Object?>{
          badKey: 'a',
        }, JcsErrorReason.nonStringMapKey);
        expect(nonStringEx.message, contains('of runtime type $keyTypeName'));
        expect(nonStringEx.message, contains('at depth 1'));
        expect(nonStringEx.message, isNot(contains('123')));
      },
    );

    test('rejects TypedData, ByteBuffer, BigInt, Set, and custom objects without calling .toJson() or .toString()', () {
      final bytes = Uint8List.fromList(const <int>[1, 2, 3]);
      final floats = Float64List.fromList(const <double>[1.0]);
      final byteData = ByteData(4);
      final byteBuffer = bytes.buffer;

      for (final buf in <Object>[bytes, floats, byteData, byteBuffer]) {
        final bufTypeName = '${buf.runtimeType}';
        expect(bufTypeName, isNotEmpty);
        final ex = _expectInvalidEncode(
          buf,
          JcsErrorReason.unsupportedObjectType,
        );
        expect(ex.message, contains('of runtime type $bufTypeName'));
        expect(ex.message, contains('string-encoded'));
      }

      final big = BigInt.from(999);
      final bigTypeName = '${big.runtimeType}';
      expect(bigTypeName, isNotEmpty);
      final bigEx = _expectInvalidEncode(
        big,
        JcsErrorReason.unsupportedObjectType,
      );
      expect(bigEx.message, contains('of runtime type $bigTypeName'));
      expect(bigEx.message, contains('RFC 8785 Appendix D'));
      expect(bigEx.message, isNot(contains('999')));

      final setVal = <String>{'a'};
      final setTypeName = '${setVal.runtimeType}';
      expect(setTypeName, isNotEmpty);
      final setEx = _expectInvalidEncode(
        setVal,
        JcsErrorReason.unsupportedObjectType,
      );
      expect(setEx.message, contains('of runtime type $setTypeName'));

      final spy = _SpyDomainObject();
      final spyTypeName = '${spy.runtimeType}';
      expect(spyTypeName, isNotEmpty);
      final spyEx = _expectInvalidEncode(
        spy,
        JcsErrorReason.unsupportedObjectType,
      );
      expect(spy.toJsonCalls, equals(0));
      expect(spy.toStringCalls, equals(0));
      expect(spyEx.message, contains('of runtime type $spyTypeName'));
      expect(spyEx.message, contains('.toJson() is not invoked'));
      expect(spyEx.message, isNot(contains('SECRET_SPY_TOSTRING')));
    });
  });

  group('JcsCanonicalizer.encode* DAGs, cycles, quotas, and diagnostics', () {
    test('permits shared DAG subtrees while rejecting direct and deep ancestor cycles', () {
      final sharedLeaf = <String, Object?>{'x': 1, 'a': true};
      final sharedList = <Object?>[sharedLeaf, sharedLeaf];
      _expectValidEncode(
        <String, Object?>{'second': sharedList, 'first': sharedList},
        '{"first":[{"a":true,"x":1},{"a":true,"x":1}],'
        '"second":[{"a":true,"x":1},{"a":true,"x":1}]}',
      );

      final selfList = <Object?>[];
      selfList.add(selfList);
      _expectInvalidEncode(selfList, JcsErrorReason.cyclicReference);

      final selfMap = <String, Object?>{};
      selfMap['self'] = selfMap;
      _expectInvalidEncode(selfMap, JcsErrorReason.cyclicReference);

      // Deep cycle at depth > 20.
      final root = <String, Object?>{};
      var cursor = root;
      for (var d = 0; d < 25; d++) {
        final next = <String, Object?>{};
        cursor['next'] = next;
        cursor = next;
      }
      cursor['back'] = root;
      final deepEx = _expectInvalidEncode(root, JcsErrorReason.cyclicReference);
      expect(deepEx.message, contains('at depth 26'));
    });

    test(
      'enforces maxDepth and maxOutputBytes boundaries including diamond DAGs',
      () {
        const zeroDepth = JcsCanonicalizer(maxDepth: 0);
        _expectValidEncode(42, '42', instance: zeroDepth);
        _expectValidEncode('ok', '"ok"', instance: zeroDepth);
        final rootArrDepthEx = _expectInvalidEncode(
          <Object?>[],
          JcsErrorReason.quotaExceeded,
          instance: zeroDepth,
        );
        expect(rootArrDepthEx.message, contains('maxDepth: 0'));
        expect(rootArrDepthEx.message, contains('at depth 0'));

        const depthTwo = JcsCanonicalizer(maxDepth: 2);
        _expectValidEncode(
          <Object?>[
            <String, Object?>{'a': 1},
          ],
          '[{"a":1}]',
          instance: depthTwo,
        );
        final nestedDepthEx = _expectInvalidEncode(
          <Object?>[
            <String, Object?>{
              'a': <Object?>[1],
            },
          ],
          JcsErrorReason.quotaExceeded,
          instance: depthTwo,
        );
        expect(nestedDepthEx.message, contains('at depth 2'));
        expect(nestedDepthEx.message, isNot(contains('list index')));

        // Exact Map lower-bound boundary (`{"":0}` = 6 bytes; `{"a":0}` = 7 bytes).
        const max6 = JcsCanonicalizer(maxOutputBytes: 6);
        const max5 = JcsCanonicalizer(maxOutputBytes: 5);
        const max7 = JcsCanonicalizer(maxOutputBytes: 7);
        _expectValidEncode(<String, Object?>{'': 0}, '{"":0}', instance: max6);
        _expectInvalidEncode(
          <String, Object?>{'': 0},
          JcsErrorReason.quotaExceeded,
          instance: max5,
        );
        _expectInvalidEncode(
          <String, Object?>{'a': 0},
          JcsErrorReason.quotaExceeded,
          instance: max6,
        );
        _expectValidEncode(
          <String, Object?>{'a': 0},
          '{"a":0}',
          instance: max7,
        );

        // O(1) `s.length + 2` pre-check precedes intra-string loneSurrogate on oversized strings.
        const max16 = JcsCanonicalizer(maxOutputBytes: 16);
        final oversizedWithSurrogate =
            '${String.fromCharCode(0xD800)}${'a' * 40}';
        _expectInvalidEncode(
          oversizedWithSurrogate,
          JcsErrorReason.quotaExceeded,
          instance: max16,
        );

        // 6x `\u0000` control-escape expansion (`"\u0000"` = 8 UTF-8 bytes).
        const max8 = JcsCanonicalizer(maxOutputBytes: 8);
        _expectValidEncode('\x00', r'"\u0000"', instance: max8);
        _expectInvalidEncode(
          '\x00',
          JcsErrorReason.quotaExceeded,
          instance: max7,
        );

        // Nested `[prefix, map]` accounts for open ancestor closing bracket.
        // `["x",{"":0}]` = 12 bytes.
        const max11 = JcsCanonicalizer(maxOutputBytes: 11);
        const max12 = JcsCanonicalizer(maxOutputBytes: 12);
        _expectValidEncode(
          <Object?>[
            'x',
            <String, Object?>{'': 0},
          ],
          '["x",{"":0}]',
          instance: max12,
        );
        _expectInvalidEncode(
          <Object?>[
            'x',
            <String, Object?>{'': 0},
          ],
          JcsErrorReason.quotaExceeded,
          instance: max11,
        );

        // Multi-megabyte string and 32-level diamond DAG (> 4 GiB logical expansion).
        const bounded = JcsCanonicalizer(maxDepth: 64, maxOutputBytes: 4096);
        _expectInvalidEncode(
          'a' * (2 * 1024 * 1024),
          JcsErrorReason.quotaExceeded,
          instance: bounded,
        );

        Object? dag = <Object?>[1];
        for (var level = 0; level < 32; level++) {
          dag = <Object?>[dag, dag];
        }
        _expectInvalidEncode(
          dag,
          JcsErrorReason.quotaExceeded,
          instance: bounded,
        );
      },
    );

    test('reports pre-open vs. post-open Map (depth, index) context and checks quota RangeErrors', () {
      // Pre-open failure on a Map inside a List reports parent List `(depth 1, list index 0)`.
      const depthOne = JcsCanonicalizer(maxDepth: 1);
      final preOpenEx = _expectInvalidEncode(
        <Object?>[
          <String, Object?>{'a': 1},
        ],
        JcsErrorReason.quotaExceeded,
        instance: depthOne,
      );
      expect(preOpenEx.message, contains('at depth 1, list index 0'));

      // Post-open failure while snapshotting a Map inside a List reports `(depth 2)` without list index.
      final postOpenEx = _expectInvalidEncode(<Object?>[
        <Object?, Object?>{99: 1},
      ], JcsErrorReason.nonStringMapKey);
      expect(postOpenEx.message, contains('at depth 2'));
      expect(postOpenEx.message, isNot(contains('list index')));

      // Invalid constructor quotas throw RangeError across throwing and try* methods.
      for (final bad in const <JcsCanonicalizer>[
        JcsCanonicalizer(maxDepth: -1),
        JcsCanonicalizer(maxOutputBytes: 0),
        JcsCanonicalizer.iJson(maxOutputBytes: -10),
      ]) {
        expect(() => bad.encode(0), throwsRangeError);
        expect(() => bad.encodeUtf8(0), throwsRangeError);
        expect(() => bad.tryEncode(0), throwsRangeError);
        expect(() => bad.tryEncodeUtf8(0), throwsRangeError);
      }
    });
  });
}
