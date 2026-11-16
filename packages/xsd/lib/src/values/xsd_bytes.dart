import 'dart:typed_data';

import '../char_table.dart';

/// Immutable, value-equatable byte sequence representing the value spaces of
/// `xsd:hexBinary` and `xsd:base64Binary`.
///
/// Because [XsdBytes] backs both hexadecimal and Base64 XSD binary primitives,
/// string parsing and encoding live on `XsdDatatypes.hexBinary` and
/// `XsdDatatypes.base64Binary`.
final class XsdBytes {
  const XsdBytes._owned(this._bytes, this._hash);

  /// Singleton empty [XsdBytes] instance (`0` bytes).
  static final XsdBytes empty = XsdBytes._owned(Uint8List(0), 0);

  /// Creates an [XsdBytes] by validating that every element in [bytes] lies in
  /// `0..255` and defensively copying into an internal `Uint8List`.
  factory XsdBytes.fromBytes(List<int> bytes) {
    if (bytes.isEmpty) {
      return empty;
    }
    final copy = Uint8List(bytes.length);
    var hash = 0;
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      RangeError.checkValueInInterval(b, 0, 255, 'bytes[$i]');
      copy[i] = b;
      hash = ((hash * 31) + b) & 0x1fffffff;
    }
    return XsdBytes._owned(copy, hash);
  }

  final Uint8List _bytes;
  final int _hash;

  /// Unmodifiable `Uint8List` view over the underlying byte sequence.
  Uint8List get bytes => _bytes.asUnmodifiableView();

  /// Number of octets in this binary value.
  int get length => _bytes.length;

  /// Returns the octet (`0..255`) at [index].
  int operator [](int index) => _bytes[index];

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! XsdBytes ||
        _hash != other._hash ||
        _bytes.length != other._bytes.length) {
      return false;
    }
    for (var i = 0; i < _bytes.length; i++) {
      if (_bytes[i] != other._bytes[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => _hash;

  /// Formats the canonical uppercase hexadecimal representation (`[0-9A-F]*`).
  @override
  String toString() {
    if (_bytes.isEmpty) {
      return '';
    }
    final out = Uint8List(_bytes.length * 2);
    for (var i = 0; i < _bytes.length; i++) {
      final b = _bytes[i];
      out[i * 2] = upperHexCodeUnit(b >> 4);
      out[i * 2 + 1] = upperHexCodeUnit(b & 0x0F);
    }
    return String.fromCharCodes(out);
  }
}

/// Package-internal zero-copy constructor wrapping a freshly allocated
/// [ownedBytes] buffer decoded by `binary_codecs.dart`.
XsdBytes createOwnedXsdBytes(Uint8List ownedBytes) {
  if (ownedBytes.isEmpty) {
    return XsdBytes.empty;
  }
  var hash = 0;
  for (var i = 0; i < ownedBytes.length; i++) {
    hash = ((hash * 31) + ownedBytes[i]) & 0x1fffffff;
  }
  return XsdBytes._owned(ownedBytes, hash);
}
