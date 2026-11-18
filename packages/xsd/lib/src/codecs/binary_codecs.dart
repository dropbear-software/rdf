import 'dart:convert';
import 'dart:typed_data';

import '../char_table.dart';
import '../datatype.dart';
import '../diagnostics.dart';
import '../value_key.dart';
import '../values/xsd_bytes.dart';

/// Codec and descriptor for W3C XSD 1.1 `xsd:hexBinary`.
final class XsdHexBinaryDatatype extends BuiltinXsdDatatype<XsdBytes> {
  /// Creates the `xsd:hexBinary` datatype descriptor.
  const XsdHexBinaryDatatype({required super.iri})
    : super(
        localName: 'hexBinary',
        primitiveSpace: XsdPrimitiveSpace.hexBinary,
      );

  @override
  bool isValidValue(Object? value) => value is XsdBytes;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanHex(input, start, resolvedEnd, decode: false).$2 == null;
  }

  @override
  XsdBytes? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanHex(input, start, resolvedEnd, decode: true).$1;
  }

  @override
  XsdBytes decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final res = _scanHex(encoded, start, resolvedEnd, decode: true);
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
  String encode(XsdBytes input) => input.toString();

  @override
  XsdValueKey valueKey(XsdBytes value) =>
      createXsdValueKey(XsdPrimitiveSpace.hexBinary, value);

  static (XsdBytes?, (int, String)?) _scanHex(
    String input,
    int start,
    int end, {
    required bool decode,
  }) {
    final len = end - start;
    if (len == 0) {
      return (decode ? XsdBytes.empty : null, null);
    }

    for (var i = start; i < end; i++) {
      if (decodeHexNibble(input.codeUnitAt(i)) < 0) {
        return (null, (i, 'expected hexadecimal digit [0-9a-fA-F]'));
      }
    }
    if (len.isOdd) {
      return (null, (end - 1, 'hexBinary requires an even number of digits'));
    }

    if (!decode) {
      return (null, null);
    }

    final byteCount = len >> 1;
    final out = Uint8List(byteCount);
    for (var b = 0; b < byteCount; b++) {
      final hi = decodeHexNibble(input.codeUnitAt(start + b * 2));
      final lo = decodeHexNibble(input.codeUnitAt(start + b * 2 + 1));
      out[b] = (hi << 4) | lo;
    }
    return (createOwnedXsdBytes(out), null);
  }
}

/// Codec and descriptor for W3C XSD 1.1 `xsd:base64Binary`.
final class XsdBase64BinaryDatatype extends BuiltinXsdDatatype<XsdBytes> {
  /// Creates the `xsd:base64Binary` datatype descriptor.
  const XsdBase64BinaryDatatype({required super.iri})
    : super(
        localName: 'base64Binary',
        primitiveSpace: XsdPrimitiveSpace.base64Binary,
      );

  @override
  bool isValidValue(Object? value) => value is XsdBytes;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanBase64(input, start, resolvedEnd, decode: false).$2 == null;
  }

  @override
  XsdBytes? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _scanBase64(input, start, resolvedEnd, decode: true).$1;
  }

  @override
  XsdBytes decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final res = _scanBase64(encoded, start, resolvedEnd, decode: true);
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
  String encode(XsdBytes input) =>
      input.length == 0 ? '' : base64.encode(input.bytes);

  @override
  XsdValueKey valueKey(XsdBytes value) =>
      createXsdValueKey(XsdPrimitiveSpace.base64Binary, value);

  static (XsdBytes?, (int, String)?) _scanBase64(
    String input,
    int start,
    int end, {
    required bool decode,
  }) {
    if (start == end) {
      return (decode ? XsdBytes.empty : null, null);
    }
    if (input.codeUnitAt(start) == 0x20) {
      return (null, (start, 'leading space is not allowed in base64Binary'));
    }
    if (input.codeUnitAt(end - 1) == 0x20) {
      return (null, (end - 1, 'trailing space is not allowed in base64Binary'));
    }

    // First pass: validate exact XSD 1.1 Base64Binary BNF and count bytes so we
    // allocate zero buffers on invalid inputs and exact-sized Uint8List once.
    var i = start;
    var byteLen = 0;

    (int, int, (int, String)?) readToken() {
      if (i >= end) {
        return (-1, end, (end, 'incomplete 4-character Base64 group'));
      }
      final pos = i;
      final cu = input.codeUnitAt(i);
      i++;
      if (i < end && input.codeUnitAt(i) == 0x20) {
        if (i + 1 >= end) {
          return (-1, i, (i, 'trailing space is not allowed in base64Binary'));
        }
        if (input.codeUnitAt(i + 1) == 0x20) {
          return (
            -1,
            i + 1,
            (i + 1, 'contiguous spaces are not allowed in base64Binary'),
          );
        }
        i++;
      }
      return (cu, pos, null);
    }

    while (i < end) {
      final t0 = readToken();
      if (t0.$3 != null) {
        return (null, t0.$3);
      }
      if (!_isB64(t0.$1)) {
        return (null, (t0.$2, 'invalid Base64 character'));
      }

      final t1 = readToken();
      if (t1.$3 != null) {
        return (null, t1.$3);
      }
      if (!_isB64(t1.$1)) {
        return (null, (t1.$2, 'invalid Base64 character'));
      }

      final t2 = readToken();
      if (t2.$3 != null) {
        return (null, t2.$3);
      }

      if (t2.$1 == 0x3D) {
        if (!isBase64B04(t1.$1)) {
          return (
            null,
            (t1.$2, 'non-zero trailing bits before "==" in base64Binary'),
          );
        }
        final t3 = readToken();
        if (t3.$3 != null) {
          return (null, t3.$3);
        }
        if (t3.$1 != 0x3D) {
          return (null, (t3.$2, 'expected second "=" padding character'));
        }
        if (i < end) {
          return (null, (i, 'unexpected characters after "==" padding'));
        }
        byteLen += 1;
        break;
      }

      if (!_isB64(t2.$1)) {
        return (null, (t2.$2, 'invalid Base64 character'));
      }

      final t3 = readToken();
      if (t3.$3 != null) {
        return (null, t3.$3);
      }

      if (t3.$1 == 0x3D) {
        if (!isBase64B16(t2.$1)) {
          return (
            null,
            (t2.$2, 'non-zero trailing bits before "=" in base64Binary'),
          );
        }
        if (i < end) {
          return (null, (i, 'unexpected characters after "=" padding'));
        }
        byteLen += 2;
        break;
      }

      if (!_isB64(t3.$1)) {
        return (null, (t3.$2, 'invalid Base64 character'));
      }
      byteLen += 3;
    }

    if (!decode) {
      return (null, null);
    }

    final out = Uint8List(byteLen);
    var outIdx = 0;
    var p = start;

    int nextChar() {
      var cu = input.codeUnitAt(p++);
      while (cu == 0x20) {
        cu = input.codeUnitAt(p++);
      }
      return cu;
    }

    while (outIdx < byteLen) {
      final s0 = base64Sextets[nextChar()];
      final s1 = base64Sextets[nextChar()];
      final c2 = nextChar();
      final c3 = nextChar();
      out[outIdx++] = (s0 << 2) | (s1 >> 4);
      if (c2 != 0x3D) {
        final s2 = base64Sextets[c2];
        out[outIdx++] = ((s1 & 0x0F) << 4) | (s2 >> 2);
        if (c3 != 0x3D) {
          final s3 = base64Sextets[c3];
          out[outIdx++] = ((s2 & 0x03) << 6) | s3;
        }
      }
    }

    return (createOwnedXsdBytes(out), null);
  }

  @pragma('vm:prefer-inline')
  static bool _isB64(int cu) => cu < 128 && base64Sextets[cu] != 0xFF;
}
