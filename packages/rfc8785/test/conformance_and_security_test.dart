import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rfc8785/rfc8785.dart';
import 'package:test/test.dart';

Uint8List _parseHexBytes(String hexWithWhitespace) {
  final cleaned = hexWithWhitespace.replaceAll(RegExp(r'\s+'), '');
  final out = Uint8List(cleaned.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

final class _CanaryObject {
  final String secret;

  const _CanaryObject(this.secret);

  Map<String, Object?> toJson() => <String, Object?>{'secret': secret};

  @override
  String toString() => 'CanaryObject($secret)';
}

void _assertAllSixMethods({
  required String name,
  required String rawJson,
  required Object? dartValue,
  required String expectedCanonical,
  Uint8List? expectedUtf8Hex,
  JcsCanonicalizer instance = jcs,
}) {
  final expectedBytes = expectedUtf8Hex ?? utf8.encode(expectedCanonical);
  final rawBytes = utf8.encode(rawJson);

  expect(
    instance.canonicalize(rawJson),
    equals(expectedCanonical),
    reason: name,
  );
  expect(
    instance.canonicalizeUtf8(rawJson),
    equals(expectedBytes),
    reason: name,
  );
  expect(
    instance.canonicalizeBytes(rawBytes),
    equals(expectedCanonical),
    reason: name,
  );
  expect(
    instance.canonicalizeBytesUtf8(rawBytes),
    equals(expectedBytes),
    reason: name,
  );
  expect(instance.encode(dartValue), equals(expectedCanonical), reason: name);
  expect(instance.encodeUtf8(dartValue), equals(expectedBytes), reason: name);
}

void main() {
  group('RFC 8785 Appendix I testdata/ and Sections 3.2.3-3.2.4 vectors', () {
    test('matches all 6 cyberphone/json-canonicalization vector sets byte-for-byte', () {
      const vectors = <(String, String, Object?, String, String)>[
        (
          'arrays',
          '[\n  56,\n  {\n    "d": true,\n    "10": null,\n    "1": [ ]\n  }\n]\n',
          <Object?>[
            56,
            <String, Object?>{'d': true, '10': null, '1': <Object?>[]},
          ],
          '[56,{"1":[],"10":null,"d":true}]',
          '5b 35 36 2c 7b 22 31 22 3a 5b 5d 2c 22 31 30 22 3a 6e 75 6c 6c 2c '
              '22 64 22 3a 74 72 75 65 7d 5d',
        ),
        (
          'french',
          '{\n'
              '  "peach": "This sorting order",\n'
              '  "péché": "is wrong according to French",\n'
              '  "pêche": "but canonicalization MUST",\n'
              '  "sin":   "ignore locale"\n'
              '}\n',
          <String, Object?>{
            'peach': 'This sorting order',
            'péché': 'is wrong according to French',
            'pêche': 'but canonicalization MUST',
            'sin': 'ignore locale',
          },
          '{"peach":"This sorting order","péché":"is wrong according to French",'
              '"pêche":"but canonicalization MUST","sin":"ignore locale"}',
          '7b 22 70 65 61 63 68 22 3a 22 54 68 69 73 20 73 6f 72 74 69 6e 67 '
              '20 6f 72 64 65 72 22 2c 22 70 c3 a9 63 68 c3 a9 22 3a 22 69 73 '
              '20 77 72 6f 6e 67 20 61 63 63 6f 72 64 69 6e 67 20 74 6f 20 46 '
              '72 65 6e 63 68 22 2c 22 70 c3 aa 63 68 65 22 3a 22 62 75 74 20 '
              '63 61 6e 6f 6e 69 63 61 6c 69 7a 61 74 69 6f 6e 20 4d 55 53 54 '
              '22 2c 22 73 69 6e 22 3a 22 69 67 6e 6f 72 65 20 6c 6f 63 61 6c '
              '65 22 7d',
        ),
        (
          'structures',
          '{\n'
              '  "1": {"f": {"f": "hi","F": 5} ,"\\n": 56.0},\n'
              '  "10": { },\n'
              '  "": "empty",\n'
              '  "a": { },\n'
              '  "111": [ {"e": "yes","E": "no" } ],\n'
              '  "A": { }\n'
              '}',
          <String, Object?>{
            '1': <String, Object?>{
              'f': <String, Object?>{'f': 'hi', 'F': 5},
              '\n': 56.0,
            },
            '10': <String, Object?>{},
            '': 'empty',
            'a': <String, Object?>{},
            '111': <Object?>[
              <String, Object?>{'e': 'yes', 'E': 'no'},
            ],
            'A': <String, Object?>{},
          },
          r'{"":"empty","1":{"\n":56,"f":{"F":5,"f":"hi"}},"10":{},'
              '"111":[{"E":"no","e":"yes"}],"A":{},"a":{}}',
          '7b 22 22 3a 22 65 6d 70 74 79 22 2c 22 31 22 3a 7b 22 5c 6e 22 3a '
              '35 36 2c 22 66 22 3a 7b 22 46 22 3a 35 2c 22 66 22 3a 22 68 69 '
              '22 7d 7d 2c 22 31 30 22 3a 7b 7d 2c 22 31 31 31 22 3a 5b 7b 22 '
              '45 22 3a 22 6e 6f 22 2c 22 65 22 3a 22 79 65 73 22 7d 5d 2c 22 '
              '41 22 3a 7b 7d 2c 22 61 22 3a 7b 7d 7d',
        ),
        (
          'unicode',
          '{\n  "Unnormalized Unicode":"A\\u030a"\n}\n',
          <String, Object?>{'Unnormalized Unicode': 'A\u030a'},
          '{"Unnormalized Unicode":"A\u030a"}',
          '7b 22 55 6e 6e 6f 72 6d 61 6c 69 7a 65 64 20 55 6e 69 63 6f 64 65 '
              '22 3a 22 41 cc 8a 22 7d',
        ),
        (
          'values',
          '{\n'
              '  "numbers": [333333333.33333329, 1E30, 4.50, 2e-3, 0.000000000000000000000000001],\n'
              '  "string": "\\u20ac\$\\u000F\\u000aA\'\\u0042\\u0022\\u005c\\\\\\"\\/",\n'
              '  "literals": [null, true, false]\n'
              '}',
          <String, Object?>{
            'numbers': <Object?>[
              333333333.33333329,
              1e30,
              4.50,
              2e-3,
              0.000000000000000000000000001,
            ],
            'string': '\u20ac\$\u000F\u000aA\'B"\\\\"/',
            'literals': <Object?>[null, true, false],
          },
          '{"literals":[null,true,false],'
              '"numbers":[333333333.3333333,1e+30,4.5,0.002,1e-27],'
              r'"string":"€$\u000f\nA'
              "'"
              r'B\"\\\\\"/"}',
          '7b 22 6c 69 74 65 72 61 6c 73 22 3a 5b 6e 75 6c 6c 2c 74 72 75 65 '
              '2c 66 61 6c 73 65 5d 2c 22 6e 75 6d 62 65 72 73 22 3a 5b 33 33 '
              '33 33 33 33 33 33 33 2e 33 33 33 33 33 33 33 2c 31 65 2b 33 30 '
              '2c 34 2e 35 2c 30 2e 30 30 32 2c 31 65 2d 32 37 5d 2c 22 73 74 '
              '72 69 6e 67 22 3a 22 e2 82 ac 24 5c 75 30 30 30 66 5c 6e 41 27 '
              '42 5c 22 5c 5c 5c 5c 5c 22 2f 22 7d',
        ),
        (
          'weird',
          '{\n'
              '  "\\u20ac": "Euro Sign",\n'
              '  "\\r": "Carriage Return",\n'
              '  "\\u000a": "Newline",\n'
              '  "1": "One",\n'
              '  "\\u0080": "Control\\u007f",\n'
              '  "\\ud83d\\ude02": "Smiley",\n'
              '  "\\u00f6": "Latin Small Letter O With Diaeresis",\n'
              '  "\\ufb33": "Hebrew Letter Dalet With Dagesh",\n'
              '  "</script>": "Browser Challenge"\n'
              '}\n',
          <String, Object?>{
            '\u20ac': 'Euro Sign',
            '\r': 'Carriage Return',
            '\n': 'Newline',
            '1': 'One',
            '\u0080': 'Control\u007f',
            '\u{1F602}': 'Smiley',
            '\u00f6': 'Latin Small Letter O With Diaeresis',
            '\ufb33': 'Hebrew Letter Dalet With Dagesh',
            '</script>': 'Browser Challenge',
          },
          r'{"\n":"Newline","\r":"Carriage Return","1":"One",'
              '"</script>":"Browser Challenge","\u0080":"Control\u007f",'
              '"ö":"Latin Small Letter O With Diaeresis","€":"Euro Sign",'
              '"😂":"Smiley","דּ":"Hebrew Letter Dalet With Dagesh"}',
          '7b 22 5c 6e 22 3a 22 4e 65 77 6c 69 6e 65 22 2c 22 5c 72 22 3a 22 '
              '43 61 72 72 69 61 67 65 20 52 65 74 75 72 6e 22 2c 22 31 22 3a '
              '22 4f 6e 65 22 2c 22 3c 2f 73 63 72 69 70 74 3e 22 3a 22 42 72 '
              '6f 77 73 65 72 20 43 68 61 6c 6c 65 6e 67 65 22 2c 22 c2 80 22 '
              '3a 22 43 6f 6e 74 72 6f 6c 7f 22 2c 22 c3 b6 22 3a 22 4c 61 74 '
              '69 6e 20 53 6d 61 6c 6c 20 4c 65 74 74 65 72 20 4f 20 57 69 74 '
              '68 20 44 69 61 65 72 65 73 69 73 22 2c 22 e2 82 ac 22 3a 22 45 '
              '75 72 6f 20 53 69 67 6e 22 2c 22 f0 9f 98 82 22 3a 22 53 6d 69 '
              '6c 65 79 22 2c 22 ef ac b3 22 3a 22 48 65 62 72 65 77 20 4c 65 '
              '74 74 65 72 20 44 61 6c 65 74 20 57 69 74 68 20 44 61 67 65 73 '
              '68 22 7d',
        ),
      ];

      for (final (name, raw, dartVal, expectedStr, expectedHex) in vectors) {
        final expectedBytes = _parseHexBytes(expectedHex);
        _assertAllSixMethods(
          name: name,
          rawJson: raw,
          dartValue: dartVal,
          expectedCanonical: expectedStr,
          expectedUtf8Hex: expectedBytes,
        );
      }
    });

    test('matches RFC 8785 Section 3.2.3 property-sorting and Section 3.2.4 UTF-8 hex vectors', () {
      const rfc323Raw =
          '{\n'
          '  "\\u20ac": "Euro Sign",\n'
          '  "\\r": "Carriage Return",\n'
          '  "\\ufb33": "Hebrew Letter Dalet With Dagesh",\n'
          '  "1": "One",\n'
          '  "\\ud83d\\ude00": "Emoji: Grinning Face",\n'
          '  "\\u0080": "Control",\n'
          '  "\\u00f6": "Latin Small Letter O With Diaeresis"\n'
          '}';
      const rfc323Dart = <String, Object?>{
        '\u20ac': 'Euro Sign',
        '\r': 'Carriage Return',
        '\ufb33': 'Hebrew Letter Dalet With Dagesh',
        '1': 'One',
        '\u{1F600}': 'Emoji: Grinning Face',
        '\u0080': 'Control',
        '\u00f6': 'Latin Small Letter O With Diaeresis',
      };
      const rfc323Expected =
          r'{"\r":"Carriage Return","1":"One",'
          '"\u0080":"Control","ö":"Latin Small Letter O With Diaeresis",'
          '"€":"Euro Sign","😀":"Emoji: Grinning Face",'
          '"דּ":"Hebrew Letter Dalet With Dagesh"}';
      _assertAllSixMethods(
        name: 'RFC 8785 Section 3.2.3',
        rawJson: rfc323Raw,
        dartValue: rfc323Dart,
        expectedCanonical: rfc323Expected,
      );

      // Section 3.2.4 UTF-8 hex vector:
      final rfc324Bytes = _parseHexBytes(
        '7b 22 6c 69 74 65 72 61 6c 73 22 3a 5b 6e 75 6c 6c 2c 74 72 '
        '75 65 2c 66 61 6c 73 65 5d 2c 22 6e 75 6d 62 65 72 73 22 3a '
        '5b 33 33 33 33 33 33 33 33 33 2e 33 33 33 33 33 33 33 2c 31 '
        '65 2b 33 30 2c 34 2e 35 2c 30 2e 30 30 32 2c 31 65 2d 32 37 '
        '5d 2c 22 73 74 72 69 6e 67 22 3a 22 e2 82 ac 24 5c 75 30 30 '
        '30 66 5c 6e 41 27 42 5c 22 5c 5c 5c 5c 5c 22 2f 22 7d',
      );
      expect(
        jcs.canonicalizeUtf8(
          '{"numbers":[333333333.33333329,1E30,4.50,2e-3,0.000000000000000000000000001],'
          '"string":"\\u20ac\$\\u000F\\u000aA\'\\u0042\\u0022\\u005c\\\\\\"\\/",'
          '"literals":[null,true,false]}',
        ),
        equals(rfc324Bytes),
      );
    });
  });

  group(
    'W3C JSON-LD 1.1 toRdf #tjs01-#tjs23 @type: @json conformance suite',
    () {
      test('serializes all 23 W3C #tjs01-#tjs23 payloads identically under jcs and jcsIJson', () {
        const tjsVectors = <(String, String, Object?, String)>[
          ('#tjs01', 'true', true, 'true'),
          ('#tjs02', 'false', false, 'false'),
          ('#tjs03', '1.23', 1.23, '1.23'),
          ('#tjs04', '0.0e0', 0.0e0, '0'),
          ('#tjs05', '123', 123, '123'),
          (
            '#tjs06',
            '{"foo": "bar"}',
            <String, Object?>{'foo': 'bar'},
            '{"foo":"bar"}',
          ),
          (
            '#tjs07',
            '[{"foo": "bar"}]',
            <Object?>[
              <String, Object?>{'foo': 'bar'},
            ],
            '[{"foo":"bar"}]',
          ),
          (
            '#tjs08',
            '[\n    56,\n    {\n      "d": true,\n      "10": null,\n      "1": [ ]\n    }\n  ]',
            <Object?>[
              56,
              <String, Object?>{'d': true, '10': null, '1': <Object?>[]},
            ],
            '[56,{"1":[],"10":null,"d":true}]',
          ),
          (
            '#tjs09',
            '{\n'
                '    "peach": "This sorting order",\n'
                '    "péché": "is wrong according to French",\n'
                '    "pêche": "but canonicalization MUST",\n'
                '    "sin":   "ignore locale"\n'
                '  }',
            <String, Object?>{
              'peach': 'This sorting order',
              'péché': 'is wrong according to French',
              'pêche': 'but canonicalization MUST',
              'sin': 'ignore locale',
            },
            '{"peach":"This sorting order","péché":"is wrong according to French",'
                '"pêche":"but canonicalization MUST","sin":"ignore locale"}',
          ),
          (
            '#tjs10',
            '{\n'
                '    "1": {"f": {"f": "hi","F": 5} ," ": 56.0},\n'
                '    "10": { },\n'
                '    "": "empty",\n'
                '    "a": { },\n'
                '    "111": [ {"e": "yes","E": "no" } ],\n'
                '    "A": { }\n'
                '  }',
            <String, Object?>{
              '1': <String, Object?>{
                'f': <String, Object?>{'f': 'hi', 'F': 5},
                ' ': 56.0,
              },
              '10': <String, Object?>{},
              '': 'empty',
              'a': <String, Object?>{},
              '111': <Object?>[
                <String, Object?>{'e': 'yes', 'E': 'no'},
              ],
              'A': <String, Object?>{},
            },
            '{"":"empty","1":{" ":56,"f":{"F":5,"f":"hi"}},"10":{},'
                '"111":[{"E":"no","e":"yes"}],"A":{},"a":{}}',
          ),
          (
            '#tjs11',
            '{\n    "Unnormalized Unicode":"A\\u030a"\n  }',
            <String, Object?>{'Unnormalized Unicode': 'A\u030a'},
            '{"Unnormalized Unicode":"A\u030a"}',
          ),
          (
            '#tjs12',
            '{\n'
                '    "numbers": [333333333.33333329, 1E30, 4.50, 2e-3, 0.000000000000000000000000001],\n'
                '    "string": "\\u20ac\$\\u000F\\u000aA\'\\u0042\\u0022\\u005c\\\\\\"\\/",\n'
                '    "literals": [null, true, false]\n'
                '  }',
            <String, Object?>{
              'numbers': <Object?>[
                333333333.33333329,
                1e30,
                4.50,
                2e-3,
                0.000000000000000000000000001,
              ],
              'string': '\u20ac\$\u000F\u000aA\'B"\\\\"/',
              'literals': <Object?>[null, true, false],
            },
            '{"literals":[null,true,false],'
                '"numbers":[333333333.3333333,1e+30,4.5,0.002,1e-27],'
                r'"string":"€$\u000f\nA'
                "'"
                r'B\"\\\\\"/"}',
          ),
          (
            '#tjs13',
            '{\n'
                '    "\\u20ac": "Euro Sign",\n'
                '    "\\r": "Carriage Return",\n'
                '    "\\u000a": "Newline",\n'
                '    "1": "One",\n'
                '    "\\u0080": "Control\\u007f",\n'
                '    "\\ud83d\\ude02": "Smiley",\n'
                '    "\\u00f6": "Latin Small Letter O With Diaeresis",\n'
                '    "</script>": "Browser Challenge"\n'
                '  }',
            <String, Object?>{
              '\u20ac': 'Euro Sign',
              '\r': 'Carriage Return',
              '\n': 'Newline',
              '1': 'One',
              '\u0080': 'Control\u007f',
              '\u{1F602}': 'Smiley',
              '\u00f6': 'Latin Small Letter O With Diaeresis',
              '</script>': 'Browser Challenge',
            },
            r'{"\n":"Newline","\r":"Carriage Return","1":"One",'
                '"</script>":"Browser Challenge","\u0080":"Control\u007f",'
                '"ö":"Latin Small Letter O With Diaeresis","€":"Euro Sign",'
                '"😂":"Smiley"}',
          ),
          (
            '#tjs14',
            '[{"e": "bar"}]',
            <Object?>[
              <String, Object?>{'e': 'bar'},
            ],
            '[{"e":"bar"}]',
          ),
          (
            '#tjs15',
            '{"foo": "bar"}',
            <String, Object?>{'foo': 'bar'},
            '{"foo":"bar"}',
          ),
          (
            '#tjs16',
            '{"foo": "bar"}',
            <String, Object?>{'foo': 'bar'},
            '{"foo":"bar"}',
          ),
          ('#tjs17', '"string"', 'string', '"string"'),
          ('#tjs18', 'null', null, 'null'),
          (
            '#tjs19',
            '{\n      "test": 1\n    }',
            <String, Object?>{'test': 1},
            '{"test":1}',
          ),
          (
            '#tjs20',
            '{\n      "test": 1\n    }',
            <String, Object?>{'test': 1},
            '{"test":1}',
          ),
          (
            '#tjs21',
            '{\n    "@context": "ex:not:a:context",\n    "test": 1\n  }',
            <String, Object?>{'@context': 'ex:not:a:context', 'test': 1},
            '{"@context":"ex:not:a:context","test":1}',
          ),
          ('#tjs22', 'null', null, 'null'),
          ('#tjs23', '[]', <Object?>[], '[]'),
        ];

        expect(tjsVectors.length, equals(23));
        for (final (id, raw, dartVal, expected) in tjsVectors) {
          _assertAllSixMethods(
            name: '$id (jcs)',
            rawJson: raw,
            dartValue: dartVal,
            expectedCanonical: expected,
            instance: jcs,
          );
          _assertAllSixMethods(
            name: '$id (jcsIJson)',
            rawJson: raw,
            dartValue: dartVal,
            expectedCanonical: expected,
            instance: jcsIJson,
          );
        }
      });
    },
  );

  group(
    'Adversarial 10,000-depth linear-time execution and secret redaction',
    () {
      test('canonicalizes 10,000-level nested arrays and objects in O(1) stack and linear time (< 2s)', () {
        const depth = 10000;

        final deepArrayStr = '${'[' * depth}0${']' * depth}';
        final deepArrayBytes = utf8.encode(deepArrayStr);
        Object? deepArrayVal = 0;
        for (var i = 0; i < depth; i++) {
          deepArrayVal = <Object?>[deepArrayVal];
        }

        final swArr = Stopwatch()..start();
        expect(jcs.canonicalize(deepArrayStr), equals(deepArrayStr));
        expect(
          jcs.canonicalizeBytesUtf8(deepArrayBytes),
          equals(deepArrayBytes),
        );
        expect(jcs.encode(deepArrayVal), equals(deepArrayStr));
        swArr.stop();
        expect(swArr.elapsedMilliseconds, lessThan(2000));

        final deepObjStr = '${'{"a":' * depth}0${'}' * depth}';
        final deepObjBytes = utf8.encode(deepObjStr);
        Object? deepObjVal = 0;
        for (var i = 0; i < depth; i++) {
          deepObjVal = <String, Object?>{'a': deepObjVal};
        }

        final swObj = Stopwatch()..start();
        expect(jcs.canonicalize(deepObjStr), equals(deepObjStr));
        expect(jcs.canonicalizeBytesUtf8(deepObjBytes), equals(deepObjBytes));
        expect(jcs.encode(deepObjVal), equals(deepObjStr));
        swObj.stop();
        expect(swObj.elapsedMilliseconds, lessThan(2000));
      });

      test(
        'redacts secret JWK and PII canaries across all JcsErrorReason paths',
        () {
          const jwkCanary = 'PRIVATE_JWK_D_CANARY_9918';
          const piiCanary = 'PII_KEY_CANARY_7742';

          final observedReasons = <JcsErrorReason>{};

          void assertRedacted(void Function() action, JcsErrorReason expected) {
            late JcsException caught;
            expect(
              action,
              throwsA(
                isA<JcsException>().having(
                  (e) {
                    caught = e;
                    return e.reason;
                  },
                  'reason',
                  expected,
                ),
              ),
            );
            observedReasons.add(caught.reason);
            expect(caught.source, isNull, reason: expected.name);
            expect(
              caught.message,
              isNot(contains(jwkCanary)),
              reason: expected.name,
            );
            expect(
              caught.message,
              isNot(contains(piiCanary)),
              reason: expected.name,
            );
            expect(
              caught.toString(),
              isNot(contains(jwkCanary)),
              reason: expected.name,
            );
            expect(
              caught.toString(),
              isNot(contains(piiCanary)),
              reason: expected.name,
            );
          }

          // 1. syntaxError
          assertRedacted(
            () => jcs.canonicalize('{"$piiCanary":"$jwkCanary",}'),
            JcsErrorReason.syntaxError,
          );

          // 2. invalidUtf8
          assertRedacted(
            () => jcs.canonicalizeBytes(<int>[
              ...utf8.encode('{"$piiCanary":"$jwkCanary'),
              0xFF,
              0x22,
              0x7D,
            ]),
            JcsErrorReason.invalidUtf8,
          );

          // 3. leadingBom
          assertRedacted(
            () => jcs.canonicalize('\uFEFF{"$piiCanary":"$jwkCanary"}'),
            JcsErrorReason.leadingBom,
          );

          // 4. duplicateObjectKey
          assertRedacted(
            () => jcs.canonicalize(
              '{"$piiCanary":"$jwkCanary","$piiCanary":"$jwkCanary"}',
            ),
            JcsErrorReason.duplicateObjectKey,
          );
          final dupMap = LinkedHashMap<String, Object?>(
            equals: identical,
            hashCode: identityHashCode,
          );
          dupMap[String.fromCharCodes(piiCanary.codeUnits)] = jwkCanary;
          dupMap[String.fromCharCodes(piiCanary.codeUnits)] = jwkCanary;
          if (dupMap.length == 2) {
            assertRedacted(
              () => jcs.encode(dupMap),
              JcsErrorReason.duplicateObjectKey,
            );
          }

          // 5. loneSurrogate
          assertRedacted(
            () => jcs.encode(<String, Object?>{
              piiCanary: '$jwkCanary${String.fromCharCode(0xD800)}',
            }),
            JcsErrorReason.loneSurrogate,
          );

          // 6. disallowedNoncharacter
          assertRedacted(
            () => jcsIJson.encode(<String, Object?>{
              piiCanary: '$jwkCanary\uFFFE',
            }),
            JcsErrorReason.disallowedNoncharacter,
          );

          // 7. nonFiniteNumber
          assertRedacted(
            () => jcs.canonicalize('{"$piiCanary":"$jwkCanary","n":1e400}'),
            JcsErrorReason.nonFiniteNumber,
          );
          assertRedacted(
            () => jcs.encode(<String, Object?>{
              piiCanary: jwkCanary,
              'n': double.nan,
            }),
            JcsErrorReason.nonFiniteNumber,
          );

          // 8. unsafeInteger (on 64-bit int targets: VM and dart2wasm)
          if (!identical(1, 1.0)) {
            var safeMax = 9007199254740991;
            if (safeMax < 0) {
              safeMax = 0;
            }
            assertRedacted(
              () => jcs.encode(<String, Object?>{
                piiCanary: jwkCanary,
                'id': safeMax + 2,
              }),
              JcsErrorReason.unsafeInteger,
            );
          }

          // 9. nonStringMapKey
          assertRedacted(
            () => jcs.encode(<Object?, Object?>{
              piiCanary: jwkCanary,
              const _CanaryObject(jwkCanary): piiCanary,
            }),
            JcsErrorReason.nonStringMapKey,
          );

          // 10. unsupportedObjectType
          assertRedacted(
            () => jcs.encode(<String, Object?>{
              piiCanary: const _CanaryObject(jwkCanary),
            }),
            JcsErrorReason.unsupportedObjectType,
          );

          // 11. cyclicReference
          final cyclic = <String, Object?>{piiCanary: jwkCanary};
          cyclic['self'] = cyclic;
          assertRedacted(
            () => jcs.encode(cyclic),
            JcsErrorReason.cyclicReference,
          );

          // 12. quotaExceeded
          const tiny = JcsCanonicalizer(maxDepth: 2, maxOutputBytes: 16);
          assertRedacted(
            () => tiny.canonicalize('{"$piiCanary":"$jwkCanary"}'),
            JcsErrorReason.quotaExceeded,
          );

          final expectedReasons = JcsErrorReason.values.toSet();
          if (identical(1, 1.0)) {
            expectedReasons.remove(JcsErrorReason.unsafeInteger);
          }
          expect(observedReasons, equals(expectedReasons));
        },
      );
    },
  );
}
