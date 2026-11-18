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
