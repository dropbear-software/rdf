import 'package:test/test.dart';
import 'package:xsd/xsd.dart';

void main() {
  group('XsdIris & XsdDatatypes 39-Type Registry', () {
    test(
      'exposes an unmodifiable 39-datatype catalog with slice-aware lookups',
      () {
        expect(XsdDatatypes.values, hasLength(39));
        expect(
          () => XsdDatatypes.values.add(XsdDatatypes.string),
          throwsUnsupportedError,
        );

        for (final dt in XsdDatatypes.values) {
          expect(dt.iri, '${XsdIris.namespace}${dt.localName}');
          expect(XsdDatatypes.byIri(dt.iri), same(dt));
          expect(XsdDatatypes.byLocalName(dt.localName), same(dt));

          // Buffer-slice lookup without allocating substrings.
          final turtleBuf = '_:s _:p "v"^^<${dt.iri}> .';
          final iriStart = turtleBuf.indexOf('<') + 1;
          final iriEnd = turtleBuf.indexOf('>');
          expect(XsdDatatypes.byIri(turtleBuf, iriStart, iriEnd), same(dt));

          final prefixedBuf = '_:s _:p "v"^^xsd:${dt.localName} .';
          final localStart = prefixedBuf.indexOf('xsd:') + 4;
          final localEnd = prefixedBuf.length - 2;
          expect(
            XsdDatatypes.byLocalName(prefixedBuf, localStart, localEnd),
            same(dt),
          );
        }

        // Exact XSD casing for NMTOKEN, Name, NCName, anyURI mapped to lowerCamelCase fields.
        expect(XsdDatatypes.byLocalName('NMTOKEN'), same(XsdDatatypes.nmToken));
        expect(XsdDatatypes.byLocalName('Name'), same(XsdDatatypes.name));
        expect(XsdDatatypes.byLocalName('NCName'), same(XsdDatatypes.ncName));
        expect(XsdDatatypes.byLocalName('anyURI'), same(XsdDatatypes.anyUri));
        expect(XsdDatatypes.byLocalName('nmtoken'), isNull);
        expect(XsdDatatypes.byLocalName('anyUri'), isNull);

        // Excluded XML-only / list datatypes must return null per RDF 1.2 §5.1.
        for (final excluded in [
          'QName',
          'ENTITY',
          'ID',
          'IDREF',
          'NOTATION',
          'IDREFS',
          'ENTITIES',
          'NMTOKENS',
          'anySimpleType',
          'anyAtomicType',
        ]) {
          expect(XsdDatatypes.byLocalName(excluded), isNull, reason: excluded);
          expect(
            XsdDatatypes.byIri('${XsdIris.namespace}$excluded'),
            isNull,
            reason: excluded,
          );
        }
      },
    );
  });

  group('39 × 39 (1,521-Pair) RDFS Set-Relation & Derivation Matrix', () {
    test('verifies primitiveDatatype, reflexive isDerivedFrom, subset, and disjointness across all 1,521 pairs', () {
      const stringOrder = <String>[
        'language',
        'NCName',
        'Name',
        'NMTOKEN',
        'token',
        'normalizedString',
        'string',
      ];

      final intBounds = <String, (BigInt?, BigInt?)>{
        'integer': (null, null),
        'long': (
          BigInt.parse('-9223372036854775808'),
          BigInt.parse('9223372036854775807'),
        ),
        'int': (BigInt.from(-2147483648), BigInt.from(2147483647)),
        'short': (BigInt.from(-32768), BigInt.from(32767)),
        'byte': (BigInt.from(-128), BigInt.from(127)),
        'nonNegativeInteger': (BigInt.zero, null),
        'unsignedLong': (BigInt.zero, BigInt.parse('18446744073709551615')),
        'unsignedInt': (BigInt.zero, BigInt.from(4294967295)),
        'unsignedShort': (BigInt.zero, BigInt.from(65535)),
        'unsignedByte': (BigInt.zero, BigInt.from(255)),
        'positiveInteger': (BigInt.one, null),
        'nonPositiveInteger': (null, BigInt.zero),
        'negativeInteger': (null, -BigInt.one),
      };

      bool expectedSubset(XsdDatatype<Object> a, XsdDatatype<Object> b) {
        if (a.primitiveSpace != b.primitiveSpace) {
          return false;
        }
        if (identical(a, b)) {
          return true;
        }
        switch (a.primitiveSpace) {
          case XsdPrimitiveSpace.string:
            return stringOrder.indexOf(a.localName) <=
                stringOrder.indexOf(b.localName);
          case XsdPrimitiveSpace.decimal:
            if (b.localName == 'decimal') {
              return true;
            }
            if (a.localName == 'decimal') {
              return false;
            }
            final (minA, maxA) = intBounds[a.localName]!;
            final (minB, maxB) = intBounds[b.localName]!;
            final minOk = minB == null || (minA != null && minA >= minB);
            final maxOk = maxB == null || (maxA != null && maxA <= maxB);
            return minOk && maxOk;
          case XsdPrimitiveSpace.duration:
            return b.localName == 'duration';
          case XsdPrimitiveSpace.dateTime:
            return b.localName == 'dateTime';
          default:
            return true;
        }
      }

      bool expectedDisjoint(XsdDatatype<Object> a, XsdDatatype<Object> b) {
        if (a.primitiveSpace != b.primitiveSpace) {
          return true;
        }
        if (a.primitiveSpace == XsdPrimitiveSpace.decimal &&
            a.localName != 'decimal' &&
            b.localName != 'decimal') {
          final (minA, maxA) = intBounds[a.localName]!;
          final (minB, maxB) = intBounds[b.localName]!;
          if (maxA != null && minB != null && maxA < minB) {
            return true;
          }
          if (maxB != null && minA != null && maxB < minA) {
            return true;
          }
        }
        return false;
      }

      var pairCount = 0;
      for (final a in XsdDatatypes.values) {
        // Reflexivity & primitiveDatatype root invariant.
        expect(a.isDerivedFrom(a), isTrue, reason: a.localName);
        expect(a.primitiveDatatype.baseDatatype, isNull, reason: a.localName);
        expect(a.isDerivedFrom(a.primitiveDatatype), isTrue);

        for (final b in XsdDatatypes.values) {
          pairCount++;
          final sub = a.isValueSpaceSubsetOf(b);
          final disj = a.isValueSpaceDisjointWith(b);

          expect(
            sub,
            expectedSubset(a, b),
            reason: '${a.localName}.isValueSpaceSubsetOf(${b.localName})',
          );
          expect(
            disj,
            expectedDisjoint(a, b),
            reason: '${a.localName}.isValueSpaceDisjointWith(${b.localName})',
          );
          // Disjointness must always be symmetric, and since every XSD 1.1
          // datatype value space is non-empty, A ⊆ B implies ¬(A ∩ B = ∅).
          expect(disj, b.isValueSpaceDisjointWith(a));
          if (sub) {
            expect(disj, isFalse);
          }
          // XSD derivation implies value-space inclusion.
          if (a.isDerivedFrom(b)) {
            expect(sub, isTrue);
          }
        }
      }
      expect(pairCount, 39 * 39);

      // Explicit spotlight checks from W3C RDF/RDFS 1.2 tests:
      expect(
        XsdDatatypes.unsignedByte.isValueSpaceSubsetOf(XsdDatatypes.short),
        isTrue,
      );
      expect(
        XsdDatatypes.unsignedByte.isDerivedFrom(XsdDatatypes.short),
        isFalse,
      );
      expect(
        XsdDatatypes.language.isValueSpaceSubsetOf(XsdDatatypes.ncName),
        isTrue,
      );
      expect(
        XsdDatatypes.positiveInteger.isValueSpaceDisjointWith(
          XsdDatatypes.nonPositiveInteger,
        ),
        isTrue,
      );
      // W3C az-tests/same-as-one001.ttl: nonNegativeInteger ∩ nonPositiveInteger = {0}!
      expect(
        XsdDatatypes.nonNegativeInteger.isValueSpaceDisjointWith(
          XsdDatatypes.nonPositiveInteger,
        ),
        isFalse,
      );
      expect(
        XsdDatatypes.yearMonthDuration.isValueSpaceDisjointWith(
          XsdDatatypes.dayTimeDuration,
        ),
        isFalse,
      );

      final customInt = _CustomEvenIntDatatype();
      expect(customInt.isValueSpaceSubsetOf(XsdDatatypes.decimal), isTrue);
      expect(customInt.isValueSpaceSubsetOf(XsdDatatypes.int), isTrue);
      expect(
        customInt.isValueSpaceSubsetOf(XsdDatatypes.negativeInteger),
        isFalse,
      );
      expect(XsdDatatypes.byte.isValueSpaceSubsetOf(customInt), isFalse);
      expect(customInt.isValueSpaceDisjointWith(XsdDatatypes.string), isTrue);
      expect(customInt.isValueSpaceDisjointWith(XsdDatatypes.int), isFalse);
    });
  });

  group('XsdDatatype.containsValueKey cross-datatype value membership', () {
    test('evaluates membership across all 17 primitive spaces, facets, and custom subclasses', () {
      // Sample representative keys across all 17 primitive spaces.
      final spaceSamples = <XsdPrimitiveSpace, XsdValueKey>{
        XsdPrimitiveSpace.string: XsdDatatypes.string.tryDecodeValueKey(
          'en-US',
        )!,
        XsdPrimitiveSpace.boolean: XsdDatatypes.boolean.tryDecodeValueKey('1')!,
        XsdPrimitiveSpace.decimal: XsdDatatypes.decimal.tryDecodeValueKey(
          '25.0',
        )!,
        XsdPrimitiveSpace.float: XsdDatatypes.float.tryDecodeValueKey('-0.0')!,
        XsdPrimitiveSpace.double: XsdDatatypes.double.tryDecodeValueKey(
          '-0.0',
        )!,
        XsdPrimitiveSpace.duration: XsdDatatypes.duration.tryDecodeValueKey(
          'PT0S',
        )!,
        XsdPrimitiveSpace.dateTime: XsdDatatypes.dateTime.tryDecodeValueKey(
          '2026-11-19T12:00:00Z',
        )!,
        XsdPrimitiveSpace.time: XsdDatatypes.time.tryDecodeValueKey(
          '12:00:00Z',
        )!,
        XsdPrimitiveSpace.date: XsdDatatypes.date.tryDecodeValueKey(
          '2026-11-19',
        )!,
        XsdPrimitiveSpace.gYearMonth: XsdDatatypes.gYearMonth.tryDecodeValueKey(
          '2026-11',
        )!,
        XsdPrimitiveSpace.gYear: XsdDatatypes.gYear.tryDecodeValueKey('2026')!,
        XsdPrimitiveSpace.gMonthDay: XsdDatatypes.gMonthDay.tryDecodeValueKey(
          '--11-19',
        )!,
        XsdPrimitiveSpace.gDay: XsdDatatypes.gDay.tryDecodeValueKey('---19')!,
        XsdPrimitiveSpace.gMonth: XsdDatatypes.gMonth.tryDecodeValueKey(
          '--11',
        )!,
        XsdPrimitiveSpace.hexBinary: XsdDatatypes.hexBinary.tryDecodeValueKey(
          '0FB7',
        )!,
        XsdPrimitiveSpace.base64Binary: XsdDatatypes.base64Binary
            .tryDecodeValueKey('AQID')!,
        XsdPrimitiveSpace.anyUri: XsdDatatypes.anyUri.tryDecodeValueKey(
          'https://example.org/a',
        )!,
      };
      expect(spaceSamples, hasLength(XsdPrimitiveSpace.values.length));

      // Disjoint primitive spaces must never accept each other's keys.
      for (final dt in XsdDatatypes.values) {
        for (final entry in spaceSamples.entries) {
          if (dt.primitiveSpace != entry.key) {
            expect(
              dt.containsValueKey(entry.value),
              isFalse,
              reason: '${dt.localName} vs ${entry.key.name}',
            );
          } else if (dt.baseDatatype == null) {
            expect(
              dt.containsValueKey(entry.value),
              isTrue,
              reason: '${dt.localName} should contain sample ${entry.value}',
            );
          }
        }
      }

      // Decimal / integer interval boundaries.
      final dec25 = XsdDatatypes.decimal.tryDecodeValueKey('25.0')!;
      final int200 = XsdDatatypes.integer.tryDecodeValueKey('200')!;
      final intNeg5 = XsdDatatypes.integer.tryDecodeValueKey('-5')!;
      final decFrac = XsdDatatypes.decimal.tryDecodeValueKey('1.5')!;
      expect(XsdDatatypes.byte.containsValueKey(dec25), isTrue);
      expect(XsdDatatypes.unsignedByte.containsValueKey(dec25), isTrue);
      expect(XsdDatatypes.byte.containsValueKey(int200), isFalse);
      expect(XsdDatatypes.unsignedByte.containsValueKey(int200), isTrue);
      expect(XsdDatatypes.byte.containsValueKey(intNeg5), isTrue);
      expect(XsdDatatypes.unsignedByte.containsValueKey(intNeg5), isFalse);
      expect(XsdDatatypes.integer.containsValueKey(decFrac), isFalse);
      expect(XsdDatatypes.decimal.containsValueKey(decFrac), isTrue);

      // Duration overlap at zero (`P0Y` == `PT0S`) vs non-zero components.
      final zeroYm = XsdDatatypes.yearMonthDuration.tryDecodeValueKey('P0Y')!;
      final nonZeroYm = XsdDatatypes.yearMonthDuration.tryDecodeValueKey(
        'P1Y',
      )!;
      final nonZeroDt = XsdDatatypes.dayTimeDuration.tryDecodeValueKey('PT5S')!;
      final mixedDur = XsdDatatypes.duration.tryDecodeValueKey('P1YT5S')!;
      expect(XsdDatatypes.dayTimeDuration.containsValueKey(zeroYm), isTrue);
      expect(XsdDatatypes.yearMonthDuration.containsValueKey(zeroYm), isTrue);
      expect(XsdDatatypes.dayTimeDuration.containsValueKey(nonZeroYm), isFalse);
      expect(
        XsdDatatypes.yearMonthDuration.containsValueKey(nonZeroDt),
        isFalse,
      );
      expect(XsdDatatypes.duration.containsValueKey(mixedDur), isTrue);
      expect(
        XsdDatatypes.yearMonthDuration.containsValueKey(mixedDur),
        isFalse,
      );
      expect(XsdDatatypes.dayTimeDuration.containsValueKey(mixedDur), isFalse);

      // DateTime zoned vs unzoned against dateTimeStamp.
      final unzonedDt = XsdDatatypes.dateTime.tryDecodeValueKey(
        '2026-11-19T12:00:00',
      )!;
      final zonedDt = XsdDatatypes.dateTime.tryDecodeValueKey(
        '2026-11-19T12:00:00+02:00',
      )!;
      expect(XsdDatatypes.dateTime.containsValueKey(unzonedDt), isTrue);
      expect(XsdDatatypes.dateTimeStamp.containsValueKey(unzonedDt), isFalse);
      expect(XsdDatatypes.dateTimeStamp.containsValueKey(zonedDt), isTrue);

      // String inclusion chain (`xsd:string` -> `xsd:NCName` / `xsd:language`).
      final strWithTab = XsdDatatypes.string.tryDecodeValueKey('a\tb')!;
      final strColonName = XsdDatatypes.string.tryDecodeValueKey('ex:item')!;
      final strNcName = XsdDatatypes.string.tryDecodeValueKey('item_1')!;
      expect(
        XsdDatatypes.normalizedString.containsValueKey(strWithTab),
        isFalse,
      );
      expect(XsdDatatypes.name.containsValueKey(strColonName), isTrue);
      expect(XsdDatatypes.ncName.containsValueKey(strColonName), isFalse);
      expect(XsdDatatypes.ncName.containsValueKey(strNcName), isTrue);
      expect(XsdDatatypes.language.containsValueKey(strNcName), isFalse);

      // Float / double special values (+0.0, -0.0, NaN) and custom subclasses.
      final posZeroDbl = XsdDatatypes.double.tryDecodeValueKey('0.0')!;
      final negZeroDbl = XsdDatatypes.double.tryDecodeValueKey('-0.0')!;
      final nanDbl = XsdDatatypes.double.tryDecodeValueKey('NaN')!;
      final finiteDbl = XsdDatatypes.double.tryDecodeValueKey('3.5')!;
      expect(XsdDatatypes.double.containsValueKey(posZeroDbl), isTrue);
      expect(XsdDatatypes.double.containsValueKey(negZeroDbl), isTrue);
      expect(XsdDatatypes.double.containsValueKey(nanDbl), isTrue);
      expect(XsdDatatypes.float.containsValueKey(negZeroDbl), isFalse);

      final customEven = _CustomEvenIntDatatype();
      expect(
        customEven.containsValueKey(
          XsdDatatypes.decimal.tryDecodeValueKey('24.0')!,
        ),
        isTrue,
      );
      expect(
        customEven.containsValueKey(
          XsdDatatypes.integer.tryDecodeValueKey('25')!,
        ),
        isFalse,
      );
      expect(
        customEven.containsValueKey(
          XsdDatatypes.decimal.tryDecodeValueKey('24.5')!,
        ),
        isFalse,
      );
      expect(customEven.containsValueKey(posZeroDbl), isFalse);

      final customNonNegDouble = _CustomNonNegativeDoubleDatatype();
      expect(customNonNegDouble.containsValueKey(posZeroDbl), isTrue);
      expect(customNonNegDouble.containsValueKey(negZeroDbl), isFalse);
      expect(customNonNegDouble.containsValueKey(nanDbl), isFalse);
      expect(customNonNegDouble.containsValueKey(finiteDbl), isTrue);

      final customUpperAscii = _CustomUpperAsciiDatatype();
      expect(
        customUpperAscii.containsValueKey(
          XsdDatatypes.string.tryDecodeValueKey('ABC')!,
        ),
        isTrue,
      );
      expect(
        customUpperAscii.containsValueKey(
          XsdDatatypes.string.tryDecodeValueKey('Abc')!,
        ),
        isFalse,
      );
    });
  });
}

final class _CustomEvenIntDatatype extends XsdDatatype<int> {
  _CustomEvenIntDatatype()
    : super(
        iri: 'https://example.org/datatypes#evenInt',
        localName: 'evenInt',
        primitiveSpace: XsdPrimitiveSpace.decimal,
        baseDatatype: XsdDatatypes.int,
      );

  @override
  bool isValidValue(Object? value) => value is int && value.isEven;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) =>
      tryDecode(input, start, end) != null;

  @override
  int? tryDecode(String input, [int start = 0, int? end]) {
    final decoded = XsdDatatypes.int.tryDecode(input, start, end);
    return (decoded != null && decoded.isEven) ? decoded : null;
  }

  @override
  int decode(String encoded, [int start = 0, int? end]) {
    final decoded = XsdDatatypes.int.decode(encoded, start, end);
    if (!decoded.isEven) {
      throw const FormatException('Expected even integer');
    }
    return decoded;
  }

  @override
  String encode(int input) {
    if (!input.isEven) {
      throw const FormatException('Expected even integer');
    }
    return XsdDatatypes.int.encode(input);
  }

  @override
  XsdValueKey valueKey(int value) {
    if (!value.isEven) {
      throw const FormatException('Expected even integer');
    }
    return XsdDatatypes.int.valueKey(value);
  }
}

final class _CustomNonNegativeDoubleDatatype extends XsdDatatype<double> {
  _CustomNonNegativeDoubleDatatype()
    : super(
        iri: 'https://example.org/datatypes#nonNegDouble',
        localName: 'nonNegDouble',
        primitiveSpace: XsdPrimitiveSpace.double,
        baseDatatype: XsdDatatypes.double,
      );

  @override
  bool isValidValue(Object? value) =>
      value is double && !value.isNaN && !value.isNegative;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) =>
      tryDecode(input, start, end) != null;

  @override
  double? tryDecode(String input, [int start = 0, int? end]) {
    final decoded = XsdDatatypes.double.tryDecode(input, start, end);
    return (decoded != null && isValidValue(decoded)) ? decoded : null;
  }

  @override
  double decode(String encoded, [int start = 0, int? end]) {
    final decoded = XsdDatatypes.double.decode(encoded, start, end);
    if (!isValidValue(decoded)) {
      throw const FormatException('Expected non-negative non-NaN double');
    }
    return decoded;
  }

  @override
  String encode(double input) {
    if (!isValidValue(input)) {
      throw const FormatException('Expected non-negative non-NaN double');
    }
    return XsdDatatypes.double.encode(input);
  }

  @override
  XsdValueKey valueKey(double value) {
    if (!isValidValue(value)) {
      throw const FormatException('Expected non-negative non-NaN double');
    }
    return XsdDatatypes.double.valueKey(value);
  }
}

final class _CustomUpperAsciiDatatype extends XsdDatatype<String> {
  _CustomUpperAsciiDatatype()
    : super(
        iri: 'https://example.org/datatypes#upperAscii',
        localName: 'upperAscii',
        primitiveSpace: XsdPrimitiveSpace.string,
        baseDatatype: XsdDatatypes.string,
      );

  @override
  bool isValidValue(Object? value) =>
      value is String &&
      value.isNotEmpty &&
      value.codeUnits.every((c) => c >= 0x41 && c <= 0x5A);

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) =>
      tryDecode(input, start, end) != null;

  @override
  String? tryDecode(String input, [int start = 0, int? end]) {
    final decoded = XsdDatatypes.string.tryDecode(input, start, end);
    return (decoded != null && isValidValue(decoded)) ? decoded : null;
  }

  @override
  String decode(String encoded, [int start = 0, int? end]) {
    final decoded = XsdDatatypes.string.decode(encoded, start, end);
    if (!isValidValue(decoded)) {
      throw const FormatException('Expected uppercase ASCII');
    }
    return decoded;
  }

  @override
  String encode(String input) {
    if (!isValidValue(input)) {
      throw const FormatException('Expected uppercase ASCII');
    }
    return input;
  }

  @override
  XsdValueKey valueKey(String value) {
    if (!isValidValue(value)) {
      throw const FormatException('Expected uppercase ASCII');
    }
    return XsdDatatypes.string.valueKey(value);
  }
}
