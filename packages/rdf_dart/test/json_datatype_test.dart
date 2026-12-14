import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart';
import 'package:rdf_dart/src/hash30.dart';
import 'package:rdf_dart/src/reasoner/datatype_descriptor.dart';
import 'package:rdf_dart/src/reasoner/json_datatype.dart';
import 'package:test/test.dart';

void main() {
  group('tryDecodeJsonValueKey — RFC 8259 lexical rejection', () {
    test('rejects empty, whitespace-only, non-RFC-8259 whitespace, comments, and trailing tokens', () {
      const invalidInputs = <String>[
        '',
        ' ',
        '\t\r\n ',
        '\uFEFF{}',
        '{}\uFEFF',
        '\v{}',
        '\f{}',
        '\u00A0{}',
        '// comment\n{}',
        '/* comment */ {}',
        '{} {}',
        'true false',
        'null 0',
        '"a" "b"',
        '123abc',
        '0x10',
        'nul',
        'nulX',
        'tru',
        'truX',
        'fals',
        'falsX',
        'undefined',
      ];
      for (final input in invalidInputs) {
        expect(
          tryDecodeJsonValueKey(input),
          isNull,
          reason: 'Expected null for invalid JSON input: $input',
        );
      }
    });

    test('rejects invalid RFC 8259 numbers', () {
      const invalidNumbers = <String>[
        '-',
        '+1',
        '+0',
        '01',
        '00',
        '-00',
        '-01',
        '.5',
        '-.5',
        '1.',
        '-1.',
        '1.e2',
        '1.E+2',
        '1e',
        '1E',
        '1e+',
        '1e-',
        '1E+',
        '1.2.3',
        'INF',
        '+INF',
        '-INF',
        'Infinity',
        '-Infinity',
        'NaN',
      ];
      for (final numStr in invalidNumbers) {
        expect(
          tryDecodeJsonValueKey(numStr),
          isNull,
          reason: 'Expected null for invalid JSON number: $numStr',
        );
      }
    });

    test('rejects malformed arrays, objects, trailing commas, and unterminated containers', () {
      const invalidContainers = <String>[
        '[',
        ']',
        '[,]',
        '[1,]',
        '[1, ]',
        '[1 2]',
        '[1, 2',
        '{',
        '}',
        '{,}',
        '{"a"}',
        '{"a":}',
        '{"a": 1,}',
        '{"a": 1, }',
        '{"a": 1 "b": 2}',
        '{1: 2}',
        '{true: 1}',
        "{'a': 1}",
        '{"a": 1',
        '{"a": [1, 2}',
        '[{"a": 1]}',
      ];
      for (final input in invalidContainers) {
        expect(
          tryDecodeJsonValueKey(input),
          isNull,
          reason: 'Expected null for invalid container: $input',
        );
      }
    });

    test('rejects unescaped controls, unterminated strings, and invalid escape sequences', () {
      for (var cp = 0x00; cp <= 0x1F; cp++) {
        final s = '"${String.fromCharCode(cp)}"';
        expect(
          tryDecodeJsonValueKey(s),
          isNull,
          reason: 'Unescaped control U+${cp.toRadixString(16)} must fail',
        );
        final escapedPrefixThenRawControl = '"\\n${String.fromCharCode(cp)}"';
        expect(
          tryDecodeJsonValueKey(escapedPrefixThenRawControl),
          isNull,
          reason:
              'Unescaped control U+${cp.toRadixString(16)} in escaped string must fail',
        );
      }

      const invalidStrings = <String>[
        '"',
        '"unterminated',
        '"trailingbackslash\\',
        r'"\a"',
        r'"\v"',
        r'"\0"',
        '"\\\'"',
        r'"\x41"',
        r'"\u"',
        r'"\u1"',
        r'"\u12"',
        r'"\u123"',
        r'"\u123G"',
        r'"\u{41}"',
        r'{"unterminated',
        r'{"a": 1, "unterminated',
        r'{"\x41": 1}',
        r'{"a": 1, "\x41": 2}',
      ];
      for (final s in invalidStrings) {
        expect(
          tryDecodeJsonValueKey(s),
          isNull,
          reason: 'Expected null for invalid string: $s',
        );
      }
    });
  });

  group('tryDecodeJsonValueKey — RFC 7493 (I-JSON) MUST NOT rejection', () {
    test('rejects duplicate object keys raw, ASCII-escaped, surrogate-escaped, and nested', () {
      const duplicateKeyInputs = <String>[
        '{"a": 1, "a": 2}',
        '{"b": 1, "a": 2, "b": 3}',
        r'{"a": 1, "\u0061": 2}',
        r'{"\u002F": 1, "\/": 2}',
        r'{"/": 1, "\/": 2}',
        '{"\\uD83D\\uDE00": 1, "\u{1F600}": 2}',
        '{"\\ud83d\\ude00": 1, "\\uD83D\\uDE00": 2}',
        '{"outer": {"k": true, "k": false}}',
        '[{"x": 1, "y": 2, "x": 3}]',
      ];
      for (final input in duplicateKeyInputs) {
        expect(
          tryDecodeJsonValueKey(input),
          isNull,
          reason: 'Expected null for duplicate object key: $input',
        );
      }
    });

    test('rejects unpaired UTF-16 surrogates (escaped and raw) in strings and object keys', () {
      final rawHigh = String.fromCharCode(0xD800);
      final rawLow = String.fromCharCode(0xDC00);
      final surrogateInputs = <String>[
        r'"\uD800"',
        r'"\uDBFF"',
        r'"\uDC00"',
        r'"\uDFFF"',
        r'"\uDC00\uD800"',
        r'"\uD800\u0041"',
        r'"\uD800\uD800"',
        r'"\uD800\"',
        r'"\uD800\n"',
        r'"\uD800\u12"',
        r'"\uD800\uZZZZ"',
        r'{"\uD800": 1}',
        r'{"a": 1, "\uDC00": 2}',
        '"$rawHigh"',
        '"${rawHigh}A"',
        '"$rawLow"',
        '"\\n$rawHigh"',
        '"\\n${rawHigh}A"',
        '"\\n$rawLow"',
        '{"$rawHigh": 1}',
      ];
      for (final input in surrogateInputs) {
        expect(
          tryDecodeJsonValueKey(input),
          isNull,
          reason: 'Expected null for lone surrogate input',
        );
      }
    });

    test('rejects all 66 Unicode noncharacters (both raw and \\uXXXX-escaped) in keys and values', () {
      // 1. All 32 contiguous BMP noncharacters U+FDD0..U+FDEF.
      for (var cp = 0xFDD0; cp <= 0xFDEF; cp++) {
        final hex = cp.toRadixString(16).toUpperCase().padLeft(4, '0');
        final rawChar = String.fromCharCode(cp);
        expect(tryDecodeJsonValueKey('"\\u$hex"'), isNull);
        expect(tryDecodeJsonValueKey('"$rawChar"'), isNull);
        expect(tryDecodeJsonValueKey('"\\n$rawChar"'), isNull);
        expect(tryDecodeJsonValueKey('{"\\u$hex": 1}'), isNull);
        expect(tryDecodeJsonValueKey('{"$rawChar": 1}'), isNull);
      }

      // 2. All 34 plane-ending noncharacters U+FFFE, U+FFFF .. U+10FFFE, U+10FFFF.
      for (var plane = 0; plane <= 16; plane++) {
        for (final lowBits in const <int>[0xFFFE, 0xFFFF]) {
          final cp = (plane << 16) | lowBits;
          final rawStr = String.fromCharCode(cp);
          expect(
            tryDecodeJsonValueKey('"$rawStr"'),
            isNull,
            reason: 'Raw noncharacter U+${cp.toRadixString(16)} must fail',
          );
          expect(
            tryDecodeJsonValueKey('"\\n$rawStr"'),
            isNull,
            reason:
                'Raw noncharacter U+${cp.toRadixString(16)} in escaped string must fail',
          );
          expect(
            tryDecodeJsonValueKey('{"$rawStr": 1}'),
            isNull,
            reason: 'Raw noncharacter key U+${cp.toRadixString(16)} must fail',
          );

          if (cp <= 0xFFFF) {
            final hex = cp.toRadixString(16).toUpperCase().padLeft(4, '0');
            expect(tryDecodeJsonValueKey('"\\u$hex"'), isNull);
            expect(tryDecodeJsonValueKey('{"\\u$hex": 1}'), isNull);
          } else {
            final offset = cp - 0x10000;
            final high = 0xD800 + (offset >> 10);
            final low = 0xDC00 + (offset & 0x3FF);
            final hHex = high.toRadixString(16).toUpperCase();
            final lHex = low.toRadixString(16).toUpperCase();
            expect(
              tryDecodeJsonValueKey('"\\u$hHex\\u$lHex"'),
              isNull,
              reason:
                  'Escaped supplementary noncharacter U+${cp.toRadixString(16)} must fail',
            );
            expect(
              tryDecodeJsonValueKey('{"\\u$hHex\\u$lHex": 1}'),
              isNull,
              reason:
                  'Escaped supplementary noncharacter key U+${cp.toRadixString(16)} must fail',
            );
          }
        }
      }
    });
  });

  group('JsonValueKey — W3C RDF 1.2 value equivalence, binary64 numbers & 30-bit hashing', () {
    test('evaluates primitive, escape, surrogate-pair, and empty-singleton equivalence and 30-bit hashes', () {
      final kNull1 = tryDecodeJsonValueKey('null')!;
      final kNull2 = tryDecodeJsonValueKey(' \n\t null \r ')!;
      final kTrue = tryDecodeJsonValueKey('true')!;
      final kFalse = tryDecodeJsonValueKey('false')!;
      final kEmptyArr = tryDecodeJsonValueKey('[]')!;
      final kEmptyArrWs = tryDecodeJsonValueKey('[ \n\t ]')!;
      final kEmptyObj = tryDecodeJsonValueKey('{}')!;
      final kEmptyObjWs = tryDecodeJsonValueKey('{ \r\n }')!;

      expect(identical(kNull1, kNull2), isTrue);
      expect(identical(kEmptyArr, kEmptyArrWs), isTrue);
      expect(identical(kEmptyObj, kEmptyObjWs), isTrue);

      // Verify precomputed `const` empty container hashes match `mix30(tag, 0)`.
      expect(kEmptyArr.hashCode, mix30(6, 0));
      expect(kEmptyObj.hashCode, mix30(7, 0));

      for (final v in <JsonValueKey>[
        kNull1,
        kTrue,
        kFalse,
        kEmptyArr,
        kEmptyObj,
        tryDecodeJsonValueKey('42')!,
        tryDecodeJsonValueKey('"abc"')!,
        tryDecodeJsonValueKey('[1, 2]')!,
        tryDecodeJsonValueKey('{"a": 1}')!,
      ]) {
        expect(v.hashCode, inInclusiveRange(0, 0x3fffffff));
      }

      expect(kNull1, isNot(equals(kTrue)));
      expect(kTrue, isNot(equals(kFalse)));
      expect(kEmptyArr, isNot(equals(kEmptyObj)));
      // ignore: unrelated_type_equality_checks
      expect(kNull1 == 'null', isFalse);

      // Escapes, `\u0000`, case-insensitive hex, and supplementary characters.
      final allEscapes = tryDecodeJsonValueKey(
        r'"\"\\\/\b\f\n\r\t\u0000\u004a\u004A"',
      )!;
      final expectedDecoded = tryDecodeJsonValueKey(
        '"\\"\\\\/\\b\\f\\n\\r\\t\\u0000JJ"',
      )!;
      expect(allEscapes, equals(expectedDecoded));
      expect(allEscapes.hashCode, expectedDecoded.hashCode);

      expect(
        tryDecodeJsonValueKey(r'"\/"')!,
        equals(tryDecodeJsonValueKey('"/"')!),
      );
      expect(
        tryDecodeJsonValueKey(r'"\uD83D\uDE00"')!,
        equals(tryDecodeJsonValueKey('"\u{1F600}"')!),
      );
      expect(
        tryDecodeJsonValueKey(r'"\n\uD83D\uDE00"')!,
        equals(tryDecodeJsonValueKey('"\\n\u{1F600}"')!),
      );
    });

    test('evaluates IEEE 754 binary64 numeric semantics (-0.0 vs +0.0, rounding, ±INF overflow, underflow, >800 digits)', () {
      final posZero = tryDecodeJsonValueKey('0')!;
      final posZeroFrac = tryDecodeJsonValueKey('0.000e+10')!;
      final negZero = tryDecodeJsonValueKey('-0')!;
      final negZeroFrac = tryDecodeJsonValueKey('-0.0e-5')!;

      expect(posZero, equals(posZeroFrac));
      expect(posZero.hashCode, posZeroFrac.hashCode);
      expect(negZero, equals(negZeroFrac));
      expect(negZero.hashCode, negZeroFrac.hashCode);
      expect(posZero, isNot(equals(negZero)));

      // Overflow to +INF and -INF.
      final posInf1 = tryDecodeJsonValueKey('1e400')!;
      final posInf2 = tryDecodeJsonValueKey('1E500')!;
      final negInf1 = tryDecodeJsonValueKey('-1e400')!;
      final negInf2 = tryDecodeJsonValueKey('-9.9e999')!;
      expect(posInf1, equals(posInf2));
      expect(posInf1.hashCode, posInf2.hashCode);
      expect(negInf1, equals(negInf2));
      expect(posInf1, isNot(equals(negInf1)));

      // Underflow to +0.0 and -0.0.
      expect(tryDecodeJsonValueKey('1e-400')!, equals(posZero));
      expect(tryDecodeJsonValueKey('-1e-400')!, equals(negZero));

      // Binary64 round-ties-to-even at 2^53 + 1 (`trs:json-round-same` &
      // `trs:json-round-different`).
      expect(
        tryDecodeJsonValueKey('9007199254740993')!,
        equals(tryDecodeJsonValueKey('9007199254740992')!),
      );
      expect(
        tryDecodeJsonValueKey('9007199254740994')!,
        isNot(equals(tryDecodeJsonValueKey('9007199254740993')!)),
      );

      // >800-character decimal literal exercising `package:xsd` sticky-bit path.
      final zeros850 = '0' * 850;
      final longOne = tryDecodeJsonValueKey('1.${zeros850}0')!;
      final shortOne = tryDecodeJsonValueKey('1')!;
      expect(longOne, equals(shortOne));
      expect(longOne.hashCode, shortOne.hashCode);
    });

    test('evaluates ordered arrays, order-independent objects, and exact 30-bit hash collision fallbacks', () {
      final obj1 = tryDecodeJsonValueKey(
        '{"c": [1, {"y": true, "x": null}], "a": "hi", "b": -0.0}',
      )!;
      final obj2 = tryDecodeJsonValueKey(
        '{"a": "hi", "b": -0, "c": [1.0, {"x": null, "y": true}]}',
      )!;
      expect(obj1, equals(obj2));
      expect(obj1.hashCode, obj2.hashCode);

      // Single-member object equality and hash consistency.
      final single1 = tryDecodeJsonValueKey('{"only": [1, 2]}')!;
      final single2 = tryDecodeJsonValueKey('{ "only" : [ 1.0 , 2.0 ] }')!;
      expect(single1, equals(single2));
      expect(single1.hashCode, single2.hashCode);

      // Negative branches: differing array order, differing lengths, differing
      // keys, and differing nested values.
      expect(
        tryDecodeJsonValueKey('[1, 2]')!,
        isNot(equals(tryDecodeJsonValueKey('[2, 1]')!)),
      );
      expect(
        tryDecodeJsonValueKey('[1, 2]')!,
        isNot(equals(tryDecodeJsonValueKey('[1, 2, 3]')!)),
      );
      expect(
        tryDecodeJsonValueKey('{"a": 1, "b": 2}')!,
        isNot(equals(tryDecodeJsonValueKey('{"a": 1, "c": 2}')!)),
      );
      expect(
        tryDecodeJsonValueKey('{"a": [1, 2]}')!,
        isNot(equals(tryDecodeJsonValueKey('{"a": [1, 3]}')!)),
      );
      expect(
        tryDecodeJsonValueKey('{"a": {"k": 1}}')!,
        isNot(equals(tryDecodeJsonValueKey('{"a": {"k": 2}}')!)),
      );

      // Exact algebraic 30-bit `hashString30` collision: `"eB"` and `"dc"`
      // produce identical 30-bit hashes (`0x596e42` before `mix30(_, 2)`),
      // exercising post-hash equality checks on strings, arrays, object keys,
      // and object values!
      expect(hashString30('eB'), hashString30('dc'));
      final strCollA = tryDecodeJsonValueKey('"eB"')!;
      final strCollB = tryDecodeJsonValueKey('"dc"')!;
      expect(strCollA.hashCode, strCollB.hashCode);
      expect(strCollA, isNot(equals(strCollB)));

      final arrCollA = tryDecodeJsonValueKey('["eB"]')!;
      final arrCollB = tryDecodeJsonValueKey('["dc"]')!;
      expect(arrCollA.hashCode, arrCollB.hashCode);
      expect(arrCollA, isNot(equals(arrCollB)));

      final objKeyCollA = tryDecodeJsonValueKey('{"eB": 1}')!;
      final objKeyCollB = tryDecodeJsonValueKey('{"dc": 1}')!;
      expect(objKeyCollA.hashCode, objKeyCollB.hashCode);
      expect(objKeyCollA, isNot(equals(objKeyCollB)));

      final objValCollA = tryDecodeJsonValueKey('{"k": "eB"}')!;
      final objValCollB = tryDecodeJsonValueKey('{"k": "dc"}')!;
      expect(objValCollA.hashCode, objValCollB.hashCode);
      expect(objValCollA, isNot(equals(objValCollB)));
    });
  });

  group(
    'RdfDatatype.json — metadata, membership & 42-datatype set-relation matrix',
    () {
      test('isolates rdf:JSON from all 41 non-rdf:JSON built-in datatypes', () {
        final allBuiltIns = <RdfDatatype>[
          RdfDatatype.langString,
          RdfDatatype.dirLangString,
          RdfDatatype.json,
          for (final xsdDt in XsdDatatypes.values) RdfDatatype.xsd(xsdDt),
        ];
        expect(allBuiltIns, hasLength(42));

        expect(RdfDatatype.json.iri, RdfIris.json);
        expect(RdfDatatype.json.iriTerm, Rdf.json);
        expect(RdfDatatype.byIri(RdfIris.json), same(RdfDatatype.json));
        expect(RdfDatatype.json.toString(), 'RdfDatatype(<${RdfIris.json}>)');

        const jsonCompatibleIris = <String>{
          XsdIris.string,
          XsdIris.normalizedString,
          XsdIris.token,
          XsdIris.language,
          XsdIris.nmToken,
          XsdIris.name,
          XsdIris.ncName,
          XsdIris.double,
        };

        final jsonOnlyValueKeys = <Object>[
          for (final lex in const <String>[
            'null',
            'true',
            'false',
            '"\\u0000"',
            '[1, 2]',
            '{"a": 1}',
          ])
            RdfDatatype.json.tryDecodeValueKey(Literal.typed(lex, Rdf.json))!,
        ];
        final unifiedStringVk = RdfDatatype.json.tryDecodeValueKey(
          Literal.typed('"hello"', Rdf.json),
        )!;
        final unifiedNumberVk = RdfDatatype.json.tryDecodeValueKey(
          Literal.typed('1', Rdf.json),
        )!;
        expect(
          unifiedStringVk,
          equals(
            RdfDatatype.xsd(XsdDatatypes.string)
                .tryDecodeValueKey(Literal.string('hello')),
          ),
        );
        expect(
          unifiedNumberVk,
          equals(
            RdfDatatype.xsd(XsdDatatypes.double)
                .tryDecodeValueKey(Literal.double(1.0)),
          ),
        );

        for (final dt in allBuiltIns) {
          if (identical(dt, RdfDatatype.json)) {
            expect(RdfDatatype.json.hasSameImplementationAs(dt), isTrue);
            expect(RdfDatatype.json.isValueSpaceSubsetOf(dt), isTrue);
            expect(dt.isValueSpaceSubsetOf(RdfDatatype.json), isTrue);
            expect(RdfDatatype.json.isValueSpaceDisjointWith(dt), isFalse);
            expect(dt.isValueSpaceDisjointWith(RdfDatatype.json), isFalse);
            for (final vk in <Object>[
              ...jsonOnlyValueKeys,
              unifiedStringVk,
              unifiedNumberVk,
            ]) {
              expect(dt.containsValueKey(vk), isTrue);
            }
          } else if (jsonCompatibleIris.contains(dt.iri)) {
            // W3C RDF 1.2 Appendix A.3: `xsd:string` (+ derived subtypes) and
            // `xsd:double` are strict value-space subsets of `rdf:JSON`.
            expect(RdfDatatype.json.hasSameImplementationAs(dt), isFalse);
            expect(dt.hasSameImplementationAs(RdfDatatype.json), isFalse);
            expect(RdfDatatype.json.isValueSpaceSubsetOf(dt), isFalse);
            expect(
              dt.isValueSpaceSubsetOf(RdfDatatype.json),
              isTrue,
              reason: '${dt.iri} must be a value-space subset of rdf:JSON',
            );
            expect(RdfDatatype.json.isValueSpaceDisjointWith(dt), isFalse);
            expect(dt.isValueSpaceDisjointWith(RdfDatatype.json), isFalse);
            for (final vk in jsonOnlyValueKeys) {
              expect(
                dt.containsValueKey(vk),
                isFalse,
                reason: '${dt.iri} must not contain JSON-only value keys',
              );
            }
          } else {
            expect(RdfDatatype.json.hasSameImplementationAs(dt), isFalse);
            expect(dt.hasSameImplementationAs(RdfDatatype.json), isFalse);
            expect(RdfDatatype.json.isValueSpaceSubsetOf(dt), isFalse);
            expect(dt.isValueSpaceSubsetOf(RdfDatatype.json), isFalse);
            expect(
              RdfDatatype.json.isValueSpaceDisjointWith(dt),
              isTrue,
              reason: '${dt.iri} must be disjoint with rdf:JSON',
            );
            expect(
              dt.isValueSpaceDisjointWith(RdfDatatype.json),
              isTrue,
              reason: 'rdf:JSON must be disjoint with ${dt.iri}',
            );
            for (final vk in <Object>[
              ...jsonOnlyValueKeys,
              unifiedStringVk,
              unifiedNumberVk,
            ]) {
              expect(
                dt.containsValueKey(vk),
                isFalse,
                reason: '${dt.iri} must not contain rdf:JSON value key',
              );
            }
          }
        }

        // Non-JSON compatible XSD & language-tagged keys remain rejected by
        // `RdfDatatype.json.containsValueKey`, while XML-1.1-compatible
        // strings and doubles (including `NaN`) belong to `rdf:JSON`.
        for (final compatibleVk in <Object>[
          RdfDatatype.xsd(XsdDatatypes.string)
              .tryDecodeValueKey(Literal.string('hello'))!,
          RdfDatatype.xsd(XsdDatatypes.ncName)
              .tryDecodeValueKey(Literal.typed('item', Xsd.ncName))!,
          RdfDatatype.xsd(XsdDatatypes.double)
              .tryDecodeValueKey(Literal.double(1.0))!,
          RdfDatatype.xsd(XsdDatatypes.double)
              .tryDecodeValueKey(Literal.double(double.nan))!,
        ]) {
          expect(RdfDatatype.json.containsValueKey(compatibleVk), isTrue);
        }

        for (final incompatibleVk in <Object>[
          RdfDatatype.xsd(XsdDatatypes.boolean)
              .tryDecodeValueKey(Literal.boolean(true))!,
          RdfDatatype.xsd(XsdDatatypes.integer)
              .tryDecodeValueKey(Literal.integer(1))!,
          RdfDatatype.xsd(XsdDatatypes.anyUri).tryDecodeValueKey(
            Literal.typed('https://example.org/', Xsd.anyUri),
          )!,
          RdfDatatype.xsd(XsdDatatypes.float)
              .tryDecodeValueKey(Literal.typed('1.0', Xsd.float))!,
          RdfDatatype.langString.tryDecodeValueKey(
            Literal.langString('hello', 'en'),
          )!,
          RdfDatatype.dirLangString.tryDecodeValueKey(
            Literal.langString('hello', 'en', BaseDirection.ltr),
          )!,
        ]) {
          expect(RdfDatatype.json.containsValueKey(incompatibleVk), isFalse);
        }
      });
    },
  );

  group('RdfReasoner integration with RdfDatatype.json', () {
    test('evaluates D, RDF, RDFS, and rdfsFull entailment, TripleTerms, witnesses, and lexical preservation', () {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final payload = IriTerm.parse('https://example.org/payload');

      final premiseLit = Literal.typed(
        '{"b": 1.0, "a": [1e400, -0, 9007199254740993]}',
        Rdf.json,
      );
      final conclusionLit = Literal.typed(
        '{"a": [1e500, -0.0, 9007199254740992], "b": 1}',
        Rdf.json,
      );
      final negZeroFlipLit = Literal.typed(
        '{"a": [1e500, 0, 9007199254740992], "b": 1}',
        Rdf.json,
      );
      final negOrderLit = Literal.typed(
        '{"a": [-0.0, 1e500, 9007199254740992], "b": 1}',
        Rdf.json,
      );

      final premise = Graph()..add(Triple(s, p, premiseLit));
      final conclusion = Graph()..add(Triple(s, p, conclusionLit));
      final negZeroConclusion = Graph()..add(Triple(s, p, negZeroFlipLit));
      final negOrderConclusion = Graph()..add(Triple(s, p, negOrderLit));

      // Nested TripleTerm JSON equivalence.
      final ttPremise = Graph()
        ..add(Triple(s, p, TripleTerm(Triple(s, payload, premiseLit))));
      final ttConclusion = Graph()
        ..add(Triple(s, p, TripleTerm(Triple(s, payload, conclusionLit))));

      for (final reasoner in <RdfReasoner>[
        RdfReasoner.d(<RdfDatatype>[RdfDatatype.json]),
        RdfReasoner.rdf(datatypes: <RdfDatatype>[RdfDatatype.json]),
        RdfReasoner.rdfs(datatypes: <RdfDatatype>[RdfDatatype.json]),
        RdfReasoner.rdfsFull(),
      ]) {
        expect(reasoner.isConsistent(premise), isTrue);
        expect(reasoner.entails(premise, conclusion), isTrue);
        expect(reasoner.entails(premise, negZeroConclusion), isFalse);
        expect(reasoner.entails(premise, negOrderConclusion), isFalse);
        expect(reasoner.entails(ttPremise, ttConclusion), isTrue);

        // Ill-typed conclusion literal (both direct and inside TripleTerm)
        // returns `false` on a consistent premise via single-pass interning.
        final badJsonLit = Literal.typed('{"dup": 1, "dup": 2}', Rdf.json);
        expect(
          reasoner.entails(premise, Graph()..add(Triple(s, p, badJsonLit))),
          isFalse,
        );
        expect(
          reasoner.entails(
            premise,
            Graph()
              ..add(Triple(s, p, TripleTerm(Triple(s, payload, badJsonLit)))),
          ),
          isFalse,
        );
      }

      // Minimal `rdf()` and `rdfs()` keep `rdf:JSON` unrecognized per W3C RDF 1.2 §8.
      final illTypedGraph = Graph()
        ..add(Triple(s, p, Literal.typed('{bad json', Rdf.json)));
      expect(RdfReasoner.rdf().isConsistent(illTypedGraph), isTrue);
      expect(RdfReasoner.rdfs().isConsistent(illTypedGraph), isTrue);
      expect(RdfReasoner.rdfs().entails(premise, conclusion), isFalse);

      // `checkConsistency` emits `IllTypedLiteralWitness` for duplicate keys,
      // unpaired surrogates, and Unicode noncharacters (direct and TripleTerm).
      final rdfsFull = RdfReasoner.rdfsFull();
      for (final badLex in const <String>[
        '{"\\uD83D\\uDE00": 1, "\u{1F600}": 2}',
        r'"\uD800"',
        r'"\uFFFE"',
      ]) {
        final badLit = Literal.typed(badLex, Rdf.json);
        final directTriple = Triple(s, p, badLit);
        final directRes = rdfsFull.checkConsistency(Graph()..add(directTriple));
        expect(directRes.isConsistent, isFalse);
        expect(directRes.witnesses, <InconsistencyWitness>[
          IllTypedLiteralWitness(badLit, RdfDatatype.json, directTriple),
        ]);

        final nestedTriple = Triple(
          s,
          p,
          TripleTerm(Triple(s, payload, badLit)),
        );
        final nestedRes = rdfsFull.checkConsistency(Graph()..add(nestedTriple));
        expect(nestedRes.isConsistent, isFalse);
        expect(nestedRes.witnesses, <InconsistencyWitness>[
          IllTypedLiteralWitness(badLit, RdfDatatype.json, nestedTriple),
        ]);
      }

      // W3C RDF 1.2 Concepts Appendix A.3 value-space unification:
      // 1. `xsd:string` (+ derived subtypes) and `xsd:double` satisfy
      //    `rdfs:range rdf:JSON` and `rdfs:subClassOf rdf:JSON` without clash,
      //    and cross-entail bidirectionally with top-level JSON strings and
      //    numbers (both direct and nested in RDF 1.2 `TripleTerm`s).
      final dJsonStrDbl = RdfReasoner.d(<RdfDatatype>[
        RdfDatatype.json,
        RdfDatatype.xsd(XsdDatatypes.string),
        RdfDatatype.xsd(XsdDatatypes.ncName),
        RdfDatatype.xsd(XsdDatatypes.double),
        RdfDatatype.xsd(XsdDatatypes.boolean),
      ]);
      for (final reasoner in <RdfReasoner>[dJsonStrDbl, rdfsFull]) {
        final jsonStr = Literal.typed('"hello"', Rdf.json);
        final xsdStr = Literal.string('hello');
        final xsdNcName = Literal.typed('hello', Xsd.ncName);
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, jsonStr)),
            Graph()..add(Triple(s, p, xsdStr)),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, xsdStr)),
            Graph()..add(Triple(s, p, jsonStr)),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, jsonStr)),
            Graph()..add(Triple(s, p, xsdNcName)),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, TripleTerm(Triple(s, payload, jsonStr)))),
            Graph()..add(Triple(s, p, TripleTerm(Triple(s, payload, xsdStr)))),
          ),
          isTrue,
        );

        final jsonOne = Literal.typed('1', Rdf.json);
        final xsdOne = Literal.double(1.0);
        final jsonNegZero = Literal.typed('-0', Rdf.json);
        final xsdNegZero = Literal.typed('-0.0E0', Xsd.double);
        final xsdPosZero = Literal.double(0.0);
        final jsonInf = Literal.typed('1e400', Rdf.json);
        final xsdInf = Literal.double(double.infinity);
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, jsonOne)),
            Graph()..add(Triple(s, p, xsdOne)),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, xsdOne)),
            Graph()..add(Triple(s, p, jsonOne)),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, jsonNegZero)),
            Graph()..add(Triple(s, p, xsdNegZero)),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, jsonNegZero)),
            Graph()..add(Triple(s, p, xsdPosZero)),
          ),
          isFalse,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, jsonInf)),
            Graph()..add(Triple(s, p, xsdInf)),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, TripleTerm(Triple(s, payload, jsonOne)))),
            Graph()..add(Triple(s, p, TripleTerm(Triple(s, payload, xsdOne)))),
          ),
          isTrue,
        );

        // `[INFRA]` booleans remain distinct from `xsd:boolean`, and container
        // elements keep numbers vs strings distinct (`[1]` vs `["1"]`).
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, Literal.typed('true', Rdf.json))),
            Graph()..add(Triple(s, p, Literal.boolean(true))),
          ),
          isFalse,
        );
        expect(
          reasoner.entails(
            Graph()..add(Triple(s, p, Literal.typed('[1]', Rdf.json))),
            Graph()..add(Triple(s, p, Literal.typed('["1"]', Rdf.json))),
          ),
          isFalse,
        );
      }

      // `U+0000` JSON strings belong to `rdf:JSON` outside `xsd:string`;
      // `U+FDD0` XML Char strings belong to `xsd:string` and `rdf:JSON`.
      final nulJson = Literal.typed(r'"\u0000"', Rdf.json);
      expect(
        rdfsFull.entails(
          Graph()..add(Triple(s, p, nulJson)),
          Graph()..add(Triple(s, p, Literal.string('\u0000'))),
        ),
        isFalse,
      );
      expect(
        rdfsFull.entails(
          Graph()..add(Triple(s, p, Literal.string('\uFDD0'))),
          Graph()..add(Triple(BlankNode('x'), Rdf.type, Rdf.json)),
        ),
        isTrue,
      );

      // Satisfiable `rdfs:range rdf:JSON` and `rdfs:subClassOf rdf:JSON` cases.
      expect(
        rdfsFull
            .checkConsistency(
              Graph()
                ..add(Triple(payload, Rdfs.range, Rdf.json))
                ..add(Triple(s, payload, Literal.string('plain string'))),
            )
            .isConsistent,
        isTrue,
      );
      expect(
        rdfsFull
            .checkConsistency(
              Graph()
                ..add(Triple(payload, Rdfs.range, Rdf.json))
                ..add(Triple(s, payload, Literal.double(1.0))),
            )
            .isConsistent,
        isTrue,
      );
      expect(
        rdfsFull
            .checkConsistency(
              Graph()
                ..add(Triple(Xsd.string, Rdfs.subClassOf, Rdf.json))
                ..add(Triple(Xsd.double, Rdfs.subClassOf, Rdf.json)),
            )
            .isConsistent,
        isTrue,
      );

      // Incompatible narrowing & disjoint clashes still report exact witnesses.
      expect(
        rdfsFull
            .checkConsistency(
              Graph()..add(Triple(Rdf.json, Rdfs.subClassOf, Xsd.string)),
            )
            .witnesses,
        <InconsistencyWitness>[
          IncompatibleDatatypeSubClassWitness(
            RdfDatatype.json,
            RdfDatatype.xsd(XsdDatatypes.string),
          ),
        ],
      );
      expect(
        rdfsFull
            .checkConsistency(
              Graph()
                ..add(Triple(payload, Rdfs.range, Xsd.string))
                ..add(Triple(s, payload, nulJson)),
            )
            .witnesses,
        <InconsistencyWitness>[
          OutOfRangeLiteralWitness(
            nulJson,
            RdfDatatype.xsd(XsdDatatypes.string),
          ),
        ],
      );
      final narrowNumRes = rdfsFull.checkConsistency(
        Graph()
          ..add(Triple(payload, Rdfs.range, Xsd.string))
          ..add(Triple(s, payload, Literal.typed('123', Rdf.json))),
      );
      expect(narrowNumRes.isConsistent, isFalse);
      expect(
        narrowNumRes.witnesses,
        contains(
          OutOfRangeLiteralWitness(
            Literal.typed('123', Rdf.json),
            RdfDatatype.xsd(XsdDatatypes.string),
          ),
        ),
      );
      for (final clashLit in <Literal>[
        Literal.integer(1),
        Literal.boolean(true),
        Literal.langString('hi', 'en'),
      ]) {
        final clashRes = rdfsFull.checkConsistency(
          Graph()
            ..add(Triple(payload, Rdfs.range, Rdf.json))
            ..add(Triple(s, payload, clashLit)),
        );
        expect(clashRes.isConsistent, isFalse);
        expect(
          clashRes.witnesses,
          everyElement(isA<DisjointDatatypeClashWitness>()),
        );
      }

      // `materialize` preserves original JSON lexical strings verbatim.
      final matGraph = Graph()
        ..add(
          Triple(
            payload,
            Rdfs.domain,
            IriTerm.parse('https://example.org/Event'),
          ),
        )
        ..add(Triple(s, payload, premiseLit));
      final delta = rdfsFull.materialize(matGraph);
      matGraph.addAll(delta);
      expect(
        matGraph.match(subject: s, predicate: payload).single.object,
        same(premiseLit),
      );
    });
  });

  group('Stack safety (>= 10,000 nesting depth) & wide-object (>= 2,000 keys) stress tests', () {
    test('handles 10,500-level nested JSON arrays and objects in O(1) call-stack space', () {
      const depth = 10500;
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final reasoner = RdfReasoner.d(<RdfDatatype>[RdfDatatype.json]);

      final openBrackets = '[' * depth;
      final closeBrackets = ']' * depth;
      final deepArrPos0 = Literal.typed(
        '${openBrackets}0$closeBrackets',
        Rdf.json,
      );
      final deepArrPos0Float = Literal.typed(
        '${openBrackets}0.0$closeBrackets',
        Rdf.json,
      );
      final deepArrNeg0 = Literal.typed(
        '$openBrackets-0.0$closeBrackets',
        Rdf.json,
      );

      final gArr1 = Graph()..add(Triple(s, p, deepArrPos0));
      final gArr2 = Graph()..add(Triple(s, p, deepArrPos0Float));
      final gArrNeg = Graph()..add(Triple(s, p, deepArrNeg0));

      expect(reasoner.isConsistent(gArr1), isTrue);
      expect(reasoner.checkConsistency(gArr1).isConsistent, isTrue);
      expect(reasoner.entails(gArr1, gArr2), isTrue);
      expect(reasoner.entails(gArr1, gArrNeg), isFalse);

      final objPrefix = '{"a":' * depth;
      final objSuffix = '}' * depth;
      final deepObj1 = Literal.typed('${objPrefix}1$objSuffix', Rdf.json);
      final deepObj1Float = Literal.typed(
        '${objPrefix}1.0$objSuffix',
        Rdf.json,
      );
      final deepObj2 = Literal.typed('${objPrefix}2$objSuffix', Rdf.json);

      final gObj1 = Graph()..add(Triple(s, p, deepObj1));
      final gObj1Float = Graph()..add(Triple(s, p, deepObj1Float));
      final gObj2 = Graph()..add(Triple(s, p, deepObj2));

      expect(reasoner.isConsistent(gObj1), isTrue);
      expect(reasoner.checkConsistency(gObj1).isConsistent, isTrue);
      expect(reasoner.entails(gObj1, gObj1Float), isTrue);
      expect(reasoner.entails(gObj1, gObj2), isFalse);
    });

    test('canonicalizes >= 2,500-key objects in O(K log K) time and rejects escaped duplicates', () {
      const keyCount = 2500;
      final forwardBuf = StringBuffer('{');
      final reverseBuf = StringBuffer('{');
      for (var i = 0; i < keyCount; i++) {
        if (i > 0) {
          forwardBuf.write(',');
          reverseBuf.write(',');
        }
        forwardBuf.write('"k$i":$i');
        final rev = keyCount - 1 - i;
        reverseBuf.write('"k$rev":$rev.0');
      }
      forwardBuf.write('}');
      reverseBuf.write('}');

      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final reasoner = RdfReasoner.d(<RdfDatatype>[RdfDatatype.json]);

      final gForward = Graph()
        ..add(Triple(s, p, Literal.typed(forwardBuf.toString(), Rdf.json)));
      final gReverse = Graph()
        ..add(Triple(s, p, Literal.typed(reverseBuf.toString(), Rdf.json)));
      expect(reasoner.entails(gForward, gReverse), isTrue);

      // Append an escaped duplicate of `"k1234"` (`"\u006B1234"`).
      final dupStr =
          '${forwardBuf.toString().substring(0, forwardBuf.length - 1)},'
          r'"\u006B1234":999}';
      final gDup = Graph()..add(Triple(s, p, Literal.typed(dupStr, Rdf.json)));
      expect(reasoner.isConsistent(gDup), isFalse);
    });
  });
}
