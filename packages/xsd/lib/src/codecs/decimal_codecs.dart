import '../datatype.dart';
import '../diagnostics.dart';
import '../value_key.dart';
import '../values/xsd_decimal.dart';

/// Maximum base-10 significant digits permitted on unbounded `BigInt` codecs.
const int _kMaxIntSignificantDigits = 4096;

/// Upper bit-length guard for `4,096` base-10 digits.
const int _kMaxIntBitLength = 13610;

/// Codec and descriptor for W3C XSD 1.1 `xsd:decimal`.
final class XsdDecimalDatatype extends BuiltinXsdDatatype<XsdDecimal> {
  /// Creates the `xsd:decimal` datatype descriptor.
  const XsdDecimalDatatype({required super.iri})
    : super(
        localName: 'decimal',
        primitiveSpace: XsdPrimitiveSpace.decimal,
        setMetadata: const XsdSetMetadata(subKind: XsdSetSubKind.decimalRoot),
      );

  @override
  bool isValidValue(Object? value) => value is XsdDecimal;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanXsdDecimal(input, start, resolvedEnd, decode: false).isValid;
  }

  @override
  XsdDecimal? tryDecode(String input, [int start = 0, int? end]) =>
      XsdDecimal.tryParse(input, start, end);

  @override
  XsdDecimal decode(String encoded, [int start = 0, int? end]) =>
      XsdDecimal.parse(encoded, start, end);

  @override
  String encode(XsdDecimal input) => input.toString();

  @override
  XsdValueKey valueKey(XsdDecimal value) =>
      createXsdValueKey(XsdPrimitiveSpace.decimal, value);
}

/// Codec and descriptor for `BigInt`-backed XSD 1.1 integer datatypes
/// (`integer`, `long`, `nonNegativeInteger`, `unsignedLong`, `positiveInteger`,
/// `nonPositiveInteger`, `negativeInteger`).
final class XsdBigIntDatatype extends BuiltinXsdDatatype<BigInt> {
  /// Creates a `BigInt`-backed integer datatype descriptor.
  XsdBigIntDatatype({
    required super.iri,
    required super.localName,
    required super.baseDatatype,
    BigInt? minInclusive,
    BigInt? maxInclusive,
    this.minAbsDecimalDigits,
    this.maxDecimalDigits,
  }) : _minInclusive = minInclusive,
       _maxInclusive = maxInclusive,
       super(
         primitiveSpace: XsdPrimitiveSpace.decimal,
         setMetadata: XsdSetMetadata(
           subKind: XsdSetSubKind.integerInterval,
           minInt: minInclusive,
           maxInt: maxInclusive,
         ),
       );

  final BigInt? _minInclusive;
  final BigInt? _maxInclusive;

  /// Exact decimal magnitude string of `|_minInclusive|` when negative-bounded
  /// (`"9223372036854775808"` for `long`), used for zero-allocation lexical
  /// bound checks.
  final String? minAbsDecimalDigits;

  /// Exact decimal magnitude string of `_maxInclusive` when positive-bounded
  /// (`"9223372036854775807"` for `long`, `"18446744073709551615"` for
  /// `unsignedLong`).
  final String? maxDecimalDigits;

  @override
  bool isValidValue(Object? value) {
    if (value is! BigInt) {
      return false;
    }
    return _isValidBigInt(value) == null;
  }

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanIntegerSlice(input, start, resolvedEnd, decode: false).$2 ==
        null;
  }

  @override
  BigInt? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanIntegerSlice(input, start, resolvedEnd, decode: true).$1;
  }

  @override
  BigInt decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final res = _scanIntegerSlice(encoded, start, resolvedEnd, decode: true);
    if (res.$2 != null) {
      throw buildLexicalFormatException(
        datatypeLocalName: localName,
        reason: res.$2!.$2,
        input: encoded,
        start: start,
        end: resolvedEnd,
        failureOffset: res.$2!.$1,
      );
    }
    return res.$1!;
  }

  @override
  String encode(BigInt input) {
    final reason = _isValidBigInt(input);
    if (reason != null) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: reason,
      );
    }
    return input == BigInt.zero ? '0' : input.toString();
  }

  @override
  XsdValueKey valueKey(BigInt value) {
    final reason = _isValidBigInt(value);
    if (reason != null) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: reason,
      );
    }
    return createXsdValueKey(
      XsdPrimitiveSpace.decimal,
      XsdDecimal.fromBigInt(value),
    );
  }

  String? _isValidBigInt(BigInt value) {
    final min = _minInclusive;
    if (min != null && value < min) {
      return 'value $value is less than minimum $min';
    }
    final max = _maxInclusive;
    if (max != null && value > max) {
      return 'value $value exceeds maximum $max';
    }
    final absVal = value.abs();
    if (absVal.bitLength > _kMaxIntBitLength ||
        absVal.toString().length > _kMaxIntSignificantDigits) {
      return 'integer exceeds $_kMaxIntSignificantDigits significant digits';
    }
    return null;
  }

  (BigInt?, (int, String)?) _scanIntegerSlice(
    String input,
    int start,
    int end, {
    required bool decode,
  }) {
    final scan = _scanRawIntegerDigits(input, start, end);
    if (scan.err != null) {
      return (null, scan.err);
    }

    final sigStart = scan.sigStart;
    final sigLen = end - sigStart;

    if (sigLen == 0) {
      // Value is 0.
      if ((_minInclusive != null && _minInclusive > BigInt.zero) ||
          (_maxInclusive != null && _maxInclusive < BigInt.zero)) {
        return (null, (start, '0 is outside allowed integer bounds'));
      }
      return (decode ? BigInt.zero : null, null);
    }

    if (scan.isNeg) {
      if (_minInclusive != null && _minInclusive >= BigInt.zero) {
        return (null, (start, 'negative value is outside allowed bounds'));
      }
      final negBound = minAbsDecimalDigits;
      if (negBound != null &&
          !_lessOrEqualMagnitude(input, sigStart, sigLen, negBound)) {
        return (null, (start, 'integer is less than minimum $_minInclusive'));
      }
    } else {
      if (_maxInclusive != null && _maxInclusive <= BigInt.zero) {
        return (null, (start, 'positive value is outside allowed bounds'));
      }
      final posBound = maxDecimalDigits;
      if (posBound != null &&
          !_lessOrEqualMagnitude(input, sigStart, sigLen, posBound)) {
        return (null, (start, 'integer exceeds maximum $_maxInclusive'));
      }
    }

    if (sigLen > _kMaxIntSignificantDigits) {
      return (
        null,
        (
          start,
          'integer exceeds $_kMaxIntSignificantDigits significant digits',
        ),
      );
    }

    if (!decode) {
      return (null, null);
    }

    final mag = BigInt.parse(input.substring(sigStart, end));
    return (scan.isNeg ? -mag : mag, null);
  }
}

/// Codec and descriptor for `<= 32`-bit `int`-backed XSD 1.1 integer datatypes
/// (`int`, `short`, `byte`, `unsignedInt`, `unsignedShort`, `unsignedByte`).
final class XsdIntDatatype extends BuiltinXsdDatatype<int> {
  /// Creates an `int`-backed integer datatype descriptor.
  XsdIntDatatype({
    required super.iri,
    required super.localName,
    required super.baseDatatype,
    required this.minInclusive,
    required this.maxInclusive,
  }) : _minAbsStr = minInclusive < 0 ? (-minInclusive).toString() : null,
       _maxStr = maxInclusive.toString(),
       super(
         primitiveSpace: XsdPrimitiveSpace.decimal,
         setMetadata: XsdSetMetadata(
           subKind: XsdSetSubKind.integerInterval,
           minInt: BigInt.from(minInclusive),
           maxInt: BigInt.from(maxInclusive),
         ),
       );

  /// Inclusive minimum value for this subtype.
  final int minInclusive;

  /// Inclusive maximum value for this subtype.
  final int maxInclusive;

  final String? _minAbsStr;
  final String _maxStr;

  @override
  bool isValidValue(Object? value) =>
      value is int && value >= minInclusive && value <= maxInclusive;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanAndDecodeInt(input, start, resolvedEnd).$2 == null;
  }

  @override
  int? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanAndDecodeInt(input, start, resolvedEnd).$1;
  }

  @override
  int decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final res = _scanAndDecodeInt(encoded, start, resolvedEnd);
    if (res.$2 != null) {
      throw buildLexicalFormatException(
        datatypeLocalName: localName,
        reason: res.$2!.$2,
        input: encoded,
        start: start,
        end: resolvedEnd,
        failureOffset: res.$2!.$1,
      );
    }
    return res.$1!;
  }

  @override
  String encode(int input) {
    final normalized = input == 0 ? 0 : input;
    if (normalized < minInclusive || normalized > maxInclusive) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: 'value $normalized is outside [$minInclusive, $maxInclusive]',
      );
    }
    return normalized.toString();
  }

  @override
  XsdValueKey valueKey(int value) {
    final normalized = value == 0 ? 0 : value;
    if (normalized < minInclusive || normalized > maxInclusive) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: 'value $normalized is outside [$minInclusive, $maxInclusive]',
      );
    }
    return createXsdValueKey(
      XsdPrimitiveSpace.decimal,
      XsdDecimal.fromInt(normalized),
    );
  }

  (int?, (int, String)?) _scanAndDecodeInt(String input, int start, int end) {
    final scan = _scanRawIntegerDigits(input, start, end);
    if (scan.err != null) {
      return (null, scan.err);
    }

    final sigStart = scan.sigStart;
    final sigLen = end - sigStart;
    if (sigLen == 0) {
      return (0, null);
    }

    if (scan.isNeg) {
      final negBound = _minAbsStr;
      if (negBound == null ||
          !_lessOrEqualMagnitude(input, sigStart, sigLen, negBound)) {
        return (
          null,
          (start, 'integer is outside [$minInclusive, $maxInclusive]'),
        );
      }
    } else {
      if (!_lessOrEqualMagnitude(input, sigStart, sigLen, _maxStr)) {
        return (
          null,
          (start, 'integer is outside [$minInclusive, $maxInclusive]'),
        );
      }
    }

    var mag = 0;
    for (var i = sigStart; i < end; i++) {
      mag = mag * 10 + (input.codeUnitAt(i) - 0x30);
    }
    return (scan.isNeg ? -mag : mag, null);
  }
}

final class _RawIntScan {
  const _RawIntScan({
    required this.isNeg,
    required this.sigStart,
    required this.err,
  });

  final bool isNeg;
  final int sigStart;
  final (int, String)? err;
}

_RawIntScan _scanRawIntegerDigits(String input, int start, int end) {
  if (start >= end) {
    return _RawIntScan(
      isNeg: false,
      sigStart: start,
      err: (start, 'empty integer literal'),
    );
  }

  var i = start;
  var isNeg = false;
  final firstCu = input.codeUnitAt(i);
  if (firstCu == 0x2B || firstCu == 0x2D) {
    isNeg = firstCu == 0x2D;
    i++;
    if (i >= end) {
      return _RawIntScan(
        isNeg: isNeg,
        sigStart: i,
        err: (i, 'expected digits after sign'),
      );
    }
  }

  while (i < end && input.codeUnitAt(i) == 0x30) {
    i++;
  }
  final sigStart = i;
  while (i < end) {
    if ((input.codeUnitAt(i) ^ 0x30) > 9) {
      return _RawIntScan(
        isNeg: isNeg,
        sigStart: sigStart,
        err: (i, 'unexpected non-digit character in integer'),
      );
    }
    i++;
  }

  return _RawIntScan(isNeg: isNeg, sigStart: sigStart, err: null);
}

bool _lessOrEqualMagnitude(
  String input,
  int sigStart,
  int sigLen,
  String boundDigits,
) {
  if (sigLen != boundDigits.length) {
    return sigLen < boundDigits.length;
  }
  for (var k = 0; k < sigLen; k++) {
    final a = input.codeUnitAt(sigStart + k);
    final b = boundDigits.codeUnitAt(k);
    if (a != b) {
      return a < b;
    }
  }
  return true;
}
