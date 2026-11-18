import '../datatype.dart';
import '../diagnostics.dart';
import '../float_kernel.dart';
import '../value_key.dart';

/// Codec and descriptor for IEEE-754 floating-point datatypes (`xsd:float` and
/// `xsd:double`).
final class XsdFloatDatatype extends BuiltinXsdDatatype<double> {
  /// Creates an `xsd:float` (`isFloat32: true`) or `xsd:double`
  /// (`isFloat32: false`) datatype descriptor.
  const XsdFloatDatatype({
    required super.iri,
    required super.localName,
    required super.primitiveSpace,
    required this.isFloat32,
  });

  /// Whether this descriptor targets IEEE-754 binary32 (`true`) or binary64
  /// (`false`).
  final bool isFloat32;

  @override
  bool isValidValue(Object? value) {
    if (value is! double) {
      return false;
    }
    if (!isFloat32 || value.isNaN || value.isInfinite) {
      return true;
    }
    if (value.abs() > kFloat32Max) {
      return false;
    }
    return !quantizeDoubleToFloat32(value).isInfinite;
  }

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return scanAndDecodeXsdFloat(
      input,
      start,
      resolvedEnd,
      isFloat32: isFloat32,
      decode: false,
    ).isValid;
  }

  @override
  double? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    final res = scanAndDecodeXsdFloat(
      input,
      start,
      resolvedEnd,
      isFloat32: isFloat32,
      decode: true,
    );
    return res.isValid ? res.value : null;
  }

  @override
  double decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final res = scanAndDecodeXsdFloat(
      encoded,
      start,
      resolvedEnd,
      isFloat32: isFloat32,
      decode: true,
    );
    if (res.isValid) {
      return res.value;
    }
    throwFloatLexicalError(
      datatypeLocalName: localName,
      result: res,
      input: encoded,
      start: start,
      end: resolvedEnd,
    );
  }

  @override
  String encode(double input) {
    final quantized = _validateAndQuantize(input);
    return formatXsdScientific(quantized, isFloat32: isFloat32);
  }

  @override
  XsdValueKey valueKey(double value) {
    final quantized = _validateAndQuantize(value);
    return createXsdFloatValueKey(primitiveSpace, quantized);
  }

  double _validateAndQuantize(double input) {
    if (!isFloat32 || input.isNaN || input.isInfinite) {
      return input;
    }
    if (input.abs() > kFloat32Max) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: 'finite double $input exceeds float32Max ($kFloat32Max)',
      );
    }
    final narrowed = quantizeDoubleToFloat32(input);
    if (narrowed.isInfinite) {
      throw buildValueDomainFormatException(
        datatypeLocalName: localName,
        reason: 'finite double $input overflows IEEE-754 binary32',
      );
    }
    return narrowed;
  }
}
