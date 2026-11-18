import '../datatype.dart';
import '../diagnostics.dart';
import '../value_key.dart';

/// Codec and descriptor for W3C XSD 1.1 `xsd:boolean`.
final class XsdBooleanDatatype extends BuiltinXsdDatatype<bool> {
  /// Creates the `xsd:boolean` datatype descriptor.
  const XsdBooleanDatatype({required super.iri})
    : super(localName: 'boolean', primitiveSpace: XsdPrimitiveSpace.boolean);

  @override
  bool isValidValue(Object? value) => value is bool;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _tryParseBool(input, start, resolvedEnd) != null;
  }

  @override
  bool? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _tryParseBool(input, start, resolvedEnd);
  }

  @override
  bool decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final parsed = _tryParseBool(encoded, start, resolvedEnd);
    if (parsed != null) {
      return parsed;
    }
    throw buildLexicalFormatException(
      datatypeLocalName: localName,
      reason: 'expected "true", "false", "1", or "0"',
      input: encoded,
      start: start,
      end: resolvedEnd,
      failureOffset: start,
    );
  }

  @override
  String encode(bool input) => input ? 'true' : 'false';

  @override
  XsdValueKey valueKey(bool value) =>
      createXsdValueKey(XsdPrimitiveSpace.boolean, value);

  static bool? _tryParseBool(String input, int start, int end) {
    final len = end - start;
    if (len == 1) {
      final c = input.codeUnitAt(start);
      if (c == 0x31) {
        return true;
      }
      if (c == 0x30) {
        return false;
      }
      return null;
    }
    if (len == 4) {
      return input.codeUnitAt(start) == 0x74 &&
              input.codeUnitAt(start + 1) == 0x72 &&
              input.codeUnitAt(start + 2) == 0x75 &&
              input.codeUnitAt(start + 3) == 0x65
          ? true
          : null;
    }
    if (len == 5) {
      return input.codeUnitAt(start) == 0x66 &&
              input.codeUnitAt(start + 1) == 0x61 &&
              input.codeUnitAt(start + 2) == 0x6C &&
              input.codeUnitAt(start + 3) == 0x73 &&
              input.codeUnitAt(start + 4) == 0x65
          ? false
          : null;
    }
    return null;
  }
}
