import 'dart:convert';

import 'package:test/test.dart';
import 'package:xsd/xsd.dart';

void main() {
  final boolDt = XsdDatatypes.boolean;
  final decimalDt = XsdDatatypes.decimal;
  final integerDt = XsdDatatypes.integer;
  final longDt = XsdDatatypes.long;
  final intDt = XsdDatatypes.int;
  final shortDt = XsdDatatypes.short;
  final byteDt = XsdDatatypes.byte;
  final nonNegativeIntegerDt = XsdDatatypes.nonNegativeInteger;
  final unsignedLongDt = XsdDatatypes.unsignedLong;
  final unsignedIntDt = XsdDatatypes.unsignedInt;
  final unsignedShortDt = XsdDatatypes.unsignedShort;
  final unsignedByteDt = XsdDatatypes.unsignedByte;
  final positiveIntegerDt = XsdDatatypes.positiveInteger;
  final nonPositiveIntegerDt = XsdDatatypes.nonPositiveInteger;
  final negativeIntegerDt = XsdDatatypes.negativeInteger;
  final doubleDt = XsdDatatypes.double;
  final floatDt = XsdDatatypes.float;

  group('xsd:boolean', () {
    test(
      'decodes, canonicalizes, and computes XsdValueKey for 4 valid forms',
      () {
        expect(boolDt.decode('true'), isTrue);
        expect(boolDt.decode('1'), isTrue);
        expect(boolDt.decode('false'), isFalse);
        expect(boolDt.decode('0'), isFalse);

        expect(boolDt.tryCanonicalize('1'), 'true');
        expect(boolDt.tryCanonicalize('0'), 'false');
        expect(boolDt.encode(true), 'true');
        expect(boolDt.encode(false), 'false');

        expect(boolDt.tryDecodeValueKey('1'), boolDt.tryDecodeValueKey('true'));
        expect(
          boolDt.tryDecodeValueKey('1').hashCode,
          boolDt.tryDecodeValueKey('true').hashCode,
        );
        expect(
          boolDt.tryDecodeValueKey('0'),
          isNot(boolDt.tryDecodeValueKey('1')),
        );

        // Slice parsing without substring allocation.
        expect(boolDt.decode('{"v":1}', 5, 6), isTrue);
        expect(boolDt.isValidLexical('{"v":true}', 5, 9), isTrue);
      },
    );

    test(
      'rejects whitespace, casing variants, and invalid Converter chunking',
      () {
        for (final bad in ['', ' true', 'true ', 'TRUE', 'False', '2', 'yes']) {
          expect(boolDt.isValidLexical(bad), isFalse, reason: bad);
          expect(boolDt.tryDecode(bad), isNull, reason: bad);
          expect(boolDt.tryCanonicalize(bad), isNull, reason: bad);
          expect(boolDt.tryDecodeValueKey(bad), isNull, reason: bad);
          expect(() => boolDt.decode(bad), throwsFormatException);
        }
        expect(boolDt.isValidValue(true), isTrue);
        expect(boolDt.isValidValue(1), isFalse);
        expect(
          () => boolDt.encoder.startChunkedConversion(
            StringConversionSink.withCallback((_) {}),
          ),
          throwsUnsupportedError,
        );
      },
    );
  });

  group('xsd:decimal & XsdDecimal', () {
    test(
      'normalizes zeros, strips trailing zeros, and formats canonical XSD 1.1',
      () {
        final a = decimalDt.decode('025.00');
        final b = decimalDt.decode('+25.');
        final c = decimalDt.decode('25');
        expect(a, equals(b));
        expect(b, equals(c));
        expect(a.hashCode, equals(c.hashCode));
        expect(a.isInteger, isTrue);
        expect(a.scale, 0);
        expect(a.toString(), '25');
        expect(decimalDt.encode(a), '25');

        expect(decimalDt.tryCanonicalize('-00.000'), '0');
        expect(decimalDt.decode('-0.0').isZero, isTrue);
        expect(decimalDt.decode('-0.0'), equals(XsdDecimal.zero));
        expect(decimalDt.tryCanonicalize('.50'), '0.5');
        expect(decimalDt.tryCanonicalize('-.0050'), '-0.005');
      },
    );

    test('rejects exponential notation, empty dots, and whitespace', () {
      for (final bad in [
        '',
        '.',
        '+.',
        '-.',
        '+',
        '-',
        '1e5',
        '1E-2',
        ' 25',
        '25 ',
      ]) {
        expect(decimalDt.isValidLexical(bad), isFalse, reason: bad);
        expect(decimalDt.tryDecode(bad), isNull, reason: bad);
        expect(() => decimalDt.decode(bad), throwsFormatException);
      }
    });

    test(
      'supports Comparable, arithmetic helpers, and runtime-guarded bridges',
      () {
        final neg = XsdDecimal.parse('-12.34');
        final half = XsdDecimal.parse('0.5');
        final two = XsdDecimal.fromUnscaled(BigInt.from(200), 2);
        final twenty = XsdDecimal.fromUnscaled(BigInt.from(2), -1);

        expect(two.toString(), '2');
        expect(twenty.toString(), '20');
        expect(neg < half, isTrue);
        expect(half <= two, isTrue);
        expect(twenty > two, isTrue);
        expect(twenty >= twenty, isTrue);
        expect((-neg).toString(), '12.34');
        expect(neg.abs().toString(), '12.34');
        expect((-XsdDecimal.zero).isZero, isTrue);

        expect(half.toBigIntIfExact(), isNull);
        expect(half.toIntIfExact(), isNull);
        expect(twenty.toBigIntIfExact(), BigInt.from(20));
        expect(twenty.toIntIfExact(), 20);
        expect(half.toDouble(), 0.5);

        // Above 2^53 - 1: exact on 64-bit VM/Wasm, null on dart2js.
        final aboveJsSafe = XsdDecimal.parse('9007199254740993');
        if (identical(1, 1.0)) {
          expect(aboveJsSafe.toIntIfExact(), isNull);
        } else {
          expect(
            BigInt.from(aboveJsSafe.toIntIfExact()!).toString(),
            '9007199254740993',
          );
        }
        final aboveInt64 = XsdDecimal.parse('9223372036854775808');
        expect(aboveInt64.toIntIfExact(), isNull);
      },
    );

    test('enforces 4,096 significant-digit and scale ceilings everywhere', () {
      final ok4096 = '9' * 4096;
      final over4097 = '9' * 4097;
      expect(decimalDt.isValidLexical(ok4096), isTrue);
      expect(decimalDt.decode(ok4096).toString(), ok4096);
      expect(decimalDt.isValidLexical(over4097), isFalse);
      expect(decimalDt.tryDecode(over4097), isNull);

      final fracOk = '0.${'0' * 4095}1';
      final fracOver = '0.${'0' * 4096}1';
      expect(decimalDt.isValidLexical(fracOk), isTrue);
      expect(decimalDt.decode(fracOk).scale, 4096);
      expect(decimalDt.isValidLexical(fracOver), isFalse);
      expect(decimalDt.tryDecode(fracOver), isNull);

      expect(() => XsdDecimal.fromUnscaled(BigInt.one, 4097), throwsRangeError);
      expect(
        () => XsdDecimal.fromUnscaled(BigInt.one, -4096),
        throwsRangeError, // 10^4096 has 4097 digits!
      );
      expect(
        () => XsdDecimal.fromBigInt(BigInt.parse(over4097)),
        throwsRangeError,
      );
    });

    test('rounds XsdDecimal.toFloat32() in a single step without binary64 double-rounding', () {
      expect(XsdDecimal.zero.toFloat32(), 0.0);
      expect(XsdDecimal.zero.toFloat32().isNegative, isFalse);

      for (final sample in [
        '0',
        '0.5',
        '-12.25',
        '0.1',
        '16777205.5',
        '16777206.5',
        '16777207.5',
        // Single-step sticky midpoint: binary64 rounds 16777206.5000000001 to
        // 16777206.5, which two-step Float32 quantization mis-rounds to 16777206.0!
        '16777206.5000000001',
        '-16777206.5000000001',
        '16777206.5${'0' * 4000}1',
        // Subnormal & signed-zero underflow:
        '0.${'0' * 44}8', // 8.0E-46 -> smallest positive binary32 subnormal 2^-149
        '0.${'0' * 45}7', // 7.0E-47 -> +0.0
        '-0.${'0' * 50}1', // negative underflow -> -0.0
        // Exact kFloat32Max = (2 - 2^-23) * 2^127:
        '340282346638528859811704183484516925440',
        // Finite (kFloat32Max, (2 - 2^-24) * 2^127) rounding down to ±kFloat32Max:
        '340282356779733661637539395458142568447',
        '-340282356779733661637539395458142568447',
        // Exact overflow threshold >= (2 - 2^-24) * 2^127 -> ±Infinity:
        '340282356779733661637539395458142568448',
        '-340282356779733661637539395458142568448',
      ]) {
        final dec = XsdDecimal.parse(sample);
        final actual = dec.toFloat32();
        final expected = floatDt.decode(dec.toString());
        expect(actual, equals(expected), reason: sample);
        expect(
          actual.isNegative,
          equals(expected.isNegative),
          reason: '$sample sign',
        );
      }

      // Explicitly verify the midpoint where single-step toFloat32() differs
      // from naive two-step binary64 -> binary32 rounding, and verify finite
      // clamping vs overflow around (2 - 2^-24) * 2^127.
      expect(
        XsdDecimal.parse('16777206.5000000001').toFloat32(),
        equals(16777207.0),
      );
      final belowOverflow = XsdDecimal.parse(
        '340282356779733661637539395458142568447',
      ).toFloat32();
      expect(belowOverflow.isFinite, isTrue);
      expect(belowOverflow, equals(3.4028234663852886e38));

      final atOverflow = XsdDecimal.parse(
        '340282356779733661637539395458142568448',
      ).toFloat32();
      expect(atOverflow, equals(double.infinity));
    });
  });

  group('All 13 Integer Subtypes & W3C Semantics Vectors', () {
    test(
      'rejects untrimmed whitespace per W3C xmlsch-02 and malformed-literal',
      () {
        // W3C xmlsch-02/test002.ttl: " 3 "^^xsd:int is ill-typed.
        expect(intDt.isValidLexical(' 3 '), isFalse);
        expect(intDt.tryDecode(' 3 '), isNull);
        expect(() => intDt.decode(' 3 '), throwsFormatException);

        // W3C rdf12/malformed-literal.ttl & rdf11/datatypes/test002.nt.
        expect(integerDt.isValidLexical('c'), isFalse);
        expect(integerDt.isValidLexical('flargh'), isFalse);

        // W3C canonical-literal vs non-canonical-literal ("042" -> "42").
        expect(integerDt.decode('042'), BigInt.from(42));
        expect(integerDt.tryCanonicalize('+0042'), '42');
        expect(integerDt.tryCanonicalize('-000'), '0');
      },
    );

    test('validates exact [min - 1, min, max, max + 1] boundaries and encode checks', () {
      void checkIntBounds(XsdDatatype<int> dt, int min, int max) {
        expect(dt.decode(min.toString()), min);
        expect(dt.decode(max.toString()), max);
        expect(
          dt.isValidLexical((BigInt.from(min) - BigInt.one).toString()),
          isFalse,
        );
        expect(
          dt.isValidLexical((BigInt.from(max) + BigInt.one).toString()),
          isFalse,
        );
        expect(() => dt.encode(min - 1), throwsFormatException);
        expect(() => dt.encode(max + 1), throwsFormatException);
        expect(() => dt.valueKey(max + 1), throwsFormatException);
      }

      checkIntBounds(intDt, -2147483648, 2147483647);
      checkIntBounds(shortDt, -32768, 32767);
      checkIntBounds(byteDt, -128, 127);
      checkIntBounds(unsignedIntDt, 0, 4294967295);
      checkIntBounds(unsignedShortDt, 0, 65535);
      checkIntBounds(unsignedByteDt, 0, 255);

      // JS -0 normalization on int codecs.
      final negZeroAsInt = (-0.0).toInt();
      expect(intDt.encode(negZeroAsInt), '0');
      expect(intDt.valueKey(negZeroAsInt), integerDt.valueKey(BigInt.zero));

      // 64-bit & sign-restricted BigInt subtypes.
      expect(
        longDt.decode('-9223372036854775808').toString(),
        '-9223372036854775808',
      );
      expect(
        longDt.decode('9223372036854775807').toString(),
        '9223372036854775807',
      );
      expect(longDt.isValidLexical('-9223372036854775809'), isFalse);
      expect(longDt.isValidLexical('9223372036854775808'), isFalse);

      expect(
        unsignedLongDt.decode('18446744073709551615').toString(),
        '18446744073709551615',
      );
      expect(unsignedLongDt.isValidLexical('-1'), isFalse);
      expect(unsignedLongDt.isValidLexical('18446744073709551616'), isFalse);
      expect(
        () => unsignedLongDt.encode(BigInt.from(-1)),
        throwsFormatException,
      );

      expect(nonNegativeIntegerDt.decode('0'), BigInt.zero);
      expect(nonNegativeIntegerDt.isValidLexical('-1'), isFalse);

      expect(positiveIntegerDt.decode('1'), BigInt.one);
      expect(positiveIntegerDt.isValidLexical('0'), isFalse);
      expect(
        () => positiveIntegerDt.encode(BigInt.zero),
        throwsFormatException,
      );

      expect(nonPositiveIntegerDt.decode('0'), BigInt.zero);
      expect(nonPositiveIntegerDt.isValidLexical('1'), isFalse);

      expect(negativeIntegerDt.decode('-1'), -BigInt.one);
      expect(negativeIntegerDt.isValidLexical('0'), isFalse);
      expect(
        () => negativeIntegerDt.encode(BigInt.zero),
        throwsFormatException,
      );
    });

    test('produces equal XsdValueKeys across decimal and all integer subtypes (W3C test005)', () {
      final kDec = decimalDt.tryDecodeValueKey('10.00')!;
      final kInt = intDt.tryDecodeValueKey('10')!;
      final kByte = byteDt.tryDecodeValueKey('+010')!;
      final kUlong = unsignedLongDt.tryDecodeValueKey('10')!;
      final kInteger = integerDt.tryDecodeValueKey('10')!;

      expect(kDec, equals(kInt));
      expect(kInt, equals(kByte));
      expect(kByte, equals(kUlong));
      expect(kUlong, equals(kInteger));
      expect({kDec, kInt, kByte, kUlong, kInteger}, hasLength(1));

      // Disjoint from double/float even on dart2js unified Number runtime!
      final kDouble = doubleDt.valueKey(10.0);
      final kFloat = floatDt.valueKey(10.0);
      expect(kInt, isNot(equals(kDouble)));
      expect(kInt, isNot(equals(kFloat)));
      expect(kDouble, isNot(equals(kFloat)));
    });
  });

  group('xsd:float & xsd:double (IEEE-754 & W3C Vectors)', () {
    test(
      'passes W3C float-zero, double-zero, infinity, and NaN identity rules',
      () {
        // +0.0 vs -0.0 distinct in XSD 1.1 value space and canonical form.
        expect(floatDt.tryCanonicalize('0'), '0.0E0');
        expect(floatDt.tryCanonicalize('-0'), '-0.0E0');
        expect(doubleDt.tryCanonicalize('0'), '0.0E0');
        expect(doubleDt.tryCanonicalize('-0'), '-0.0E0');
        expect(
          floatDt.tryDecodeValueKey('0'),
          isNot(equals(floatDt.tryDecodeValueKey('-0'))),
        );
        expect(
          doubleDt.tryDecodeValueKey('0'),
          isNot(equals(doubleDt.tryDecodeValueKey('-0'))),
        );

        // All-zero mantissa with huge exponent stays ±0.0, not ±INF!
        expect(floatDt.tryCanonicalize('0e9999999999999999999999'), '0.0E0');
        expect(
          doubleDt.tryCanonicalize('-0.0e9999999999999999999999'),
          '-0.0E0',
        );

        // Overflow to +INF: W3C float-e400 == float-e401, double-e400 == double-e401.
        expect(floatDt.tryCanonicalize('1E400'), 'INF');
        expect(
          floatDt.tryDecodeValueKey('1E400'),
          equals(floatDt.tryDecodeValueKey('1E401')),
        );
        expect(
          doubleDt.tryDecodeValueKey('1E400'),
          equals(doubleDt.tryDecodeValueKey('1E401')),
        );
        expect(floatDt.tryCanonicalize('+INF'), 'INF');
        expect(floatDt.tryCanonicalize('-INF'), '-INF');

        // NaN == NaN in XSD 1.1 value space!
        expect(floatDt.decode('NaN').isNaN, isTrue);
        expect(
          floatDt.tryDecodeValueKey('NaN'),
          equals(floatDt.valueKey(double.nan)),
        );
        expect(
          floatDt.tryDecodeValueKey('NaN').hashCode,
          equals(floatDt.valueKey(double.nan).hashCode),
        );

        // Reject Dart-accepted non-XSD tokens.
        for (final bad in [
          'Infinity',
          '-Infinity',
          '+NaN',
          '-NaN',
          '0x1p2',
          ' 1.0',
        ]) {
          expect(floatDt.isValidLexical(bad), isFalse, reason: bad);
          expect(doubleDt.isValidLexical(bad), isFalse, reason: bad);
        }
      },
    );

    test('passes W3C binary32/binary64 midpoint rounding and avoids double-rounding', () {
      // W3C float-16777205-5, float-16777206-5, float-16777207-5:
      expect(
        floatDt.tryDecodeValueKey('16777205.5'),
        equals(floatDt.tryDecodeValueKey('16777206.5')),
      );
      expect(
        floatDt.tryDecodeValueKey('16777206.5'),
        isNot(equals(floatDt.tryDecodeValueKey('16777207.5'))),
      );
      expect(floatDt.tryCanonicalize('16777206.5'), '1.6777206E7');
      expect(floatDt.tryCanonicalize('16777207.5'), '1.6777208E7');

      // Single-step binary32 rounding (two-step double.parse -> Float32List
      // wrongly yields 1.6777206E7!).
      expect(floatDt.tryCanonicalize('16777206.5000000001'), '1.6777207E7');

      // Subnormal boundary at exp10 == -46 ("8.0E-46" > 0.5 * 2^-149 -> 2^-149,
      // whose 1-significant-digit XSD canonical form is "1.0E-45").
      expect(
        floatDt.tryDecodeValueKey('8.0E-46'),
        equals(floatDt.tryDecodeValueKey('1.401298464324817E-45')),
      );
      expect(floatDt.tryCanonicalize('8.0E-46'), '1.0E-45');
      expect(floatDt.tryCanonicalize('-1E-50'), '-0.0E0');

      // W3C double-9007199254740990-5, 991-5, 992-5:
      expect(
        doubleDt.tryDecodeValueKey('9007199254740990.5'),
        isNot(equals(doubleDt.tryDecodeValueKey('9007199254740991.5'))),
      );
      expect(
        doubleDt.tryDecodeValueKey('9007199254740991.5'),
        equals(doubleDt.tryDecodeValueKey('9007199254740992.5')),
      );
    });

    test(
      'quantizes binary64 host doubles on xsd:float encode and valueKey',
      () {
        expect(floatDt.encode(0.1), '1.0E-1');
        expect(doubleDt.encode(0.1), '1.0E-1');
        expect(floatDt.encode(-1.5), '-1.5E0');
        expect(floatDt.valueKey(0.1), equals(floatDt.tryDecodeValueKey('0.1')));
        expect(floatDt.isValidValue('not a double'), isFalse);
        expect(floatDt.isValidValue(double.nan), isTrue);
        expect(floatDt.isValidValue(double.infinity), isTrue);
        expect(floatDt.isValidValue(1e100), isFalse);
        expect(floatDt.isValidValue(-1e100), isFalse);
        // Binary64 value <= kFloat32Max is valid; above kFloat32Max rejected.
        expect(floatDt.isValidValue(3.4028234663852886e38), isTrue);
        expect(() => floatDt.encode(1e100), throwsFormatException);
        expect(() => floatDt.valueKey(-1e100), throwsFormatException);
        expect(() => floatDt.decode('bad'), throwsFormatException);
        expect(() => doubleDt.decode('1e'), throwsFormatException);
        expect(() => doubleDt.decode('1e+'), throwsFormatException);
        expect(() => doubleDt.decode('+'), throwsFormatException);
        expect(() => doubleDt.decode('.'), throwsFormatException);
        expect(() => doubleDt.decode(''), throwsFormatException);

        // Large binary exponents (e >= 0, lower boundary & non-boundary),
        // subnormal binary64, sticky >150-digit float32 & >800-digit float64,
        // subnormal-to-normal float32 promotion, and float32Max overflow!
        expect(
          floatDt.encode(16777216.0),
          '1.6777216E7',
        ); // 2^24 (e = 1, lower boundary)
        expect(
          floatDt.encode(25165824.0),
          '2.5165824E7',
        ); // 1.5 * 2^24 (e = 1, non-boundary)
        expect(
          doubleDt.encode(9007199254740992.0),
          '9.007199254740992E15',
        ); // 2^53 (e = 1)
        expect(
          doubleDt.encode(13510798882111488.0),
          '1.3510798882111488E16',
        ); // 1.5 * 2^53
        expect(doubleDt.encode(5e-324), '5.0E-324'); // binary64 subnormal
        expect(doubleDt.tryCanonicalize('-1e-400'), '-0.0E0');
        expect(doubleDt.tryCanonicalize('1e-400'), '0.0E0');
        expect(floatDt.tryCanonicalize('1e-50'), '0.0E0');
        expect(floatDt.tryCanonicalize('-1e50'), '-INF');
        expect(
          floatDt.tryCanonicalize('3.4028236e38'),
          'INF',
        ); // mInt == 2^24, bumpedE2 > 127
        expect(floatDt.tryCanonicalize('-3.4028236e38'), '-INF');
        // Subnormal rounding up to smallest normal 2^-126 (1.17549435e-38):
        expect(floatDt.tryCanonicalize('1.1754943e-38'), '1.1754944E-38');
        // Sticky-bit folding (>150 digits on float32; >800 digits on float64):
        expect(
          floatDt.decode('1.${'0' * 200}1'),
          equals(floatDt.decode('1.0')),
        );
        expect(floatDt.decode('0.${'0' * 10}1${'0' * 200}9'), isNot(0.0));
        expect(doubleDt.decode('1.${'0' * 900}5'), 1.0);
        expect(doubleDt.decode('-0.${'0' * 850}25'), closeTo(0.0, 1e-300));
        expect(doubleDt.decode('1${'0' * 850}e-850'), 1.0);

        // XsdDecimal & integer codec additional edge branches:
        expect(decimalDt.isValidValue(XsdDecimal.zero), isTrue);
        expect(decimalDt.isValidValue(42), isFalse);
        expect(integerDt.isValidValue(BigInt.zero), isTrue);
        expect(integerDt.isValidValue(42), isFalse);
        expect(intDt.isValidValue(42), isTrue);
        expect(intDt.isValidValue('42'), isFalse);
        expect(() => integerDt.decode('bad'), throwsFormatException);
        expect(
          () => integerDt.valueKey(BigInt.parse('9' * 4097)),
          throwsFormatException,
        );
        expect(
          () => longDt.encode(BigInt.parse('9223372036854775808')),
          throwsFormatException,
        );
        expect(XsdDecimal.fromUnscaled(BigInt.zero, 5), same(XsdDecimal.zero));
        expect(
          XsdDecimal.fromUnscaled(BigInt.parse('2500000000000'), 12).toString(),
          '2.5',
        );
        expect(
          XsdDecimal.parse('1.25').compareTo(XsdDecimal.parse('1.2')),
          greaterThan(0),
        );
        expect(
          XsdDecimal.parse('1.2').compareTo(XsdDecimal.parse('1.25')),
          lessThan(0),
        );
        expect(XsdDecimal.zero.compareTo(XsdDecimal.fromInt(0)), 0);
        expect(decimalDt.encoder.convert(XsdDecimal.fromInt(7)), '7');
        expect(decimalDt.decoder.convert('07.0'), XsdDecimal.fromInt(7));
        expect(
          () => decimalDt.decoder.startChunkedConversion(
            ChunkedConversionSink<XsdDecimal>.withCallback((_) {}),
          ),
          throwsUnsupportedError,
        );
        expect(floatDt.valueKey(0.0).toString(), contains('+0.0'));
        expect(floatDt.valueKey(-0.0).toString(), contains('-0.0'));
        expect(floatDt.valueKey(double.nan).toString(), contains('NaN'));
        expect(
          floatDt.encode(0.3),
          '3.0E-1',
        ); // hits !tc1 && tc2 in Burger-Dybvig
        expect(floatDt.encode(1e23), '1.0E23');
        expect(doubleDt.decode('-1${'0' * 850}e-850'), -1.0);
        expect(doubleDt.decode('-1.23${'0' * 850}'), -1.23);
        expect(doubleDt.decode('0.${'0' * 10}5${'0' * 850}'), 5e-11);
      },
    );
  });

  group('Adversarial 100,000-Character DoS Regression (< 50 ms)', () {
    test(
      'processes 100,000-character numeric and exponent inputs in < 50 ms',
      () {
        final zeroPaddedDec = '${'0' * 50000}25.${'0' * 50000}';
        final zeroPaddedInt = '+${'0' * 100000}42';
        final adversarialNonZero = '9' * 100000;
        final hugeExpFloat = '1.${'0' * 50000}1e${'9' * 50000}';

        // Warm up loops past the VM/V8 OSR threshold (35k iterations) so JIT
        // compilation itself is not measured inside Stopwatch.
        decimalDt.decode('${'0' * 35000}1.${'0' * 35000}');
        decimalDt.isValidLexical('9' * 40000);
        integerDt.decode('+${'0' * 35000}1');
        integerDt.tryDecode('9' * 40000);
        floatDt.decode('1.${'0' * 35000}1e${'9' * 35000}');
        doubleDt.decode('1.${'0' * 35000}1e${'9' * 35000}');

        final sw = Stopwatch()..start();
        expect(decimalDt.decode(zeroPaddedDec).toString(), '25');
        expect(sw.elapsedMilliseconds, lessThan(50));

        sw.reset();
        expect(integerDt.decode(zeroPaddedInt), BigInt.from(42));
        expect(sw.elapsedMilliseconds, lessThan(50));

        sw.reset();
        expect(decimalDt.isValidLexical(adversarialNonZero), isFalse);
        expect(sw.elapsedMilliseconds, lessThan(50));

        sw.reset();
        expect(integerDt.tryDecode(adversarialNonZero), isNull);
        expect(sw.elapsedMilliseconds, lessThan(50));

        sw.reset();
        expect(floatDt.decode(hugeExpFloat), double.infinity);
        expect(sw.elapsedMilliseconds, lessThan(50));

        sw.reset();
        expect(doubleDt.decode(hugeExpFloat), double.infinity);
        expect(sw.elapsedMilliseconds, lessThan(50));
      },
    );
  });
}
