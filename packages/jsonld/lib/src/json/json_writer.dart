/// `O(1)`-stack RFC 8259 JSON writer, `0 KB`-table ECMA-262 number normalizer,
/// W3C Section 8.6 15-fractional-digit `xsd:double` formatter, and
/// surrogate-safe chunked [BatchingStringSink].
///
/// Kept independent of `package:rdf_dart` and `package:rfc8785` so both
/// `JsonLdEncoder` (`fromRdf`) and `toRdf` share one cross-runtime JSON and
/// XSD numeric formatting layer.
library;

import '../exception.dart';

/// Lowercase hexadecimal digit table used for `\u00xx` control-character
/// escapes.
const String _kLowerHex = '0123456789abcdef';

/// Formats finite [value] according to ECMA-262 Section 7.1.12.1
/// (`Number::toString`) and RFC 8785 Section 3.2.2.3 (`-0.0` -> `'0'`), using
/// `0 KB` of static lookup tables across VM, WebAssembly, and JavaScript.
///
/// Throws [JsonLdSyntaxException] if [value] is `NaN` or `±Infinity`.
String formatEs6Number(double value) {
  if (!value.isFinite) {
    throw JsonLdSyntaxException(
      'Non-finite double cannot be serialized as JSON',
    );
  }
  if (value == 0.0) {
    return '0';
  }
  final absVal = value.abs();
  if (value.truncateToDouble() == value && absVal <= 9007199254740991.0) {
    return value.toInt().toString();
  }

  // Dart's `double.toString()` already produces the shortest round-trip
  // base-10 significand across VM, Wasm, and JS, but differs from ECMA-262 on
  // trailing `.0` (`1e20` -> `100000000000000000000.0` on VM/Wasm) and exponent
  // cutoffs. Extract `(sig, k, n)` such that `|value| == int(sig) * 10^(n - k)`
  // with `10^(k - 1) <= int(sig) < 10^k`, then format per ECMA-262 §7.1.12.1.
  final raw = absVal.toString();
  final rawLen = raw.length;

  var eIdx = -1;
  var dotIdx = -1;
  for (var idx = 0; idx < rawLen; idx++) {
    final cu = raw.codeUnitAt(idx);
    if (cu == 0x2E) {
      dotIdx = idx;
    } else if (cu == 0x65 || cu == 0x45) {
      eIdx = idx;
      break;
    }
  }

  final mantEnd = eIdx < 0 ? rawLen : eIdx;
  var exp = 0;
  if (eIdx >= 0) {
    var p = eIdx + 1;
    var expNeg = false;
    if (p < rawLen) {
      final sign = raw.codeUnitAt(p);
      if (sign == 0x2B || sign == 0x2D) {
        expNeg = sign == 0x2D;
        p++;
      }
    }
    while (p < rawLen) {
      exp = exp * 10 + (raw.codeUnitAt(p) ^ 0x30);
      p++;
    }
    if (expNeg) {
      exp = -exp;
    }
  }

  var n = (dotIdx < 0 ? mantEnd : dotIdx) + exp;
  final sig = <int>[];
  var seenNonZero = false;
  for (var idx = 0; idx < mantEnd; idx++) {
    final cu = raw.codeUnitAt(idx);
    if (cu == 0x2E) {
      continue;
    }
    if (!seenNonZero) {
      if (cu == 0x30) {
        n--;
        continue;
      }
      seenNonZero = true;
    }
    sig.add(cu);
  }
  while (sig.length > 1 && sig.last == 0x30) {
    sig.removeLast();
  }

  final k = sig.length;
  final buf = StringBuffer();
  if (value < 0) {
    buf.writeCharCode(0x2D);
  }

  if (k <= n && n <= 21) {
    // ECMA-262 Case 1 (`k <= n <= 21`): integer digits followed by `n - k`
    // trailing zeros, with no decimal point.
    for (var idx = 0; idx < k; idx++) {
      buf.writeCharCode(sig[idx]);
    }
    for (var z = n - k; z > 0; z--) {
      buf.writeCharCode(0x30);
    }
  } else if (0 < n && n < k) {
    // ECMA-262 Case 2 (`0 < n < k`): fixed-point decimal with decimal point
    // after the first `n` digits.
    for (var idx = 0; idx < n; idx++) {
      buf.writeCharCode(sig[idx]);
    }
    buf.writeCharCode(0x2E);
    for (var idx = n; idx < k; idx++) {
      buf.writeCharCode(sig[idx]);
    }
  } else if (-6 < n && n <= 0) {
    // ECMA-262 Case 3 (`-6 < n <= 0`): `0.` followed by `-n` leading fractional
    // zeros and all `k` significant digits.
    buf.write('0.');
    for (var z = -n; z > 0; z--) {
      buf.writeCharCode(0x30);
    }
    for (var idx = 0; idx < k; idx++) {
      buf.writeCharCode(sig[idx]);
    }
  } else {
    // ECMA-262 Case 4 (`n <= -6` or `n > 21`): scientific notation `d.ddde±p`
    // where `p == n - 1`.
    buf.writeCharCode(sig[0]);
    if (k > 1) {
      buf.writeCharCode(0x2E);
      for (var idx = 1; idx < k; idx++) {
        buf.writeCharCode(sig[idx]);
      }
    }
    final expVal = n - 1;
    if (expVal >= 0) {
      buf
        ..write('e+')
        ..write(expVal);
    } else {
      buf
        ..write('e-')
        ..write(-expVal);
    }
  }

  return buf.toString();
}

/// Formats finite [value] using W3C JSON-LD 1.1 API Section 8.6 canonical
/// 15-fractional-digit `xsd:double` notation (`0.0E0` for `±0.0`, otherwise
/// `toExponential(15)` with trailing fractional zeros stripped down to at least
/// one fractional digit and `e+` / `e` normalized to `E`).
String formatJsonLdDouble15(double value) {
  if (!value.isFinite) {
    throw JsonLdSyntaxException(
      'Non-finite double cannot be formatted as JSON-LD xsd:double',
    );
  }
  if (value == 0.0) {
    return '0.0E0';
  }
  final raw = value.toStringAsExponential(15);
  var dotIdx = -1;
  var eIdx = -1;
  for (var i = 0; i < raw.length; i++) {
    final cu = raw.codeUnitAt(i);
    if (cu == 0x2E) {
      dotIdx = i;
    } else if (cu == 0x65 || cu == 0x45) {
      eIdx = i;
      break;
    }
  }
  // Strip trailing fractional zeros while retaining at least one digit after
  // `.` (`1e21` -> `1.0E21`, matching W3C JSON-LD 1.1 API §8.6 `#trt01`).
  var mantEnd = eIdx;
  while (mantEnd - 1 > dotIdx + 1 && raw.codeUnitAt(mantEnd - 1) == 0x30) {
    mantEnd--;
  }
  final buf = StringBuffer()
    ..write(raw.substring(0, mantEnd))
    ..writeCharCode(0x45); // 'E'
  // Omit leading `+` on non-negative exponents (`e+21` -> `E21`).
  var expStart = eIdx + 1;
  if (expStart < raw.length && raw.codeUnitAt(expStart) == 0x2B) {
    expStart++;
  }
  buf.write(raw.substring(expStart));
  return buf.toString();
}

/// Serializes a normalized JSON value tree (`null`, `bool`, `double`, safe
/// `int`, `String`, `List`, `Map<String, Object?>`) into [out] in `O(1)` native
/// call-stack space.
///
/// Escapes strings per RFC 8259 and W3C JSON-LD 1.1 API Section 8.6 without
/// escaping `/` as `\/`.
void writeJsonValue(Object? root, StringSink out) {
  if (root is! List && root is! Map) {
    _writeScalar(root, out);
    return;
  }

  final stack = <_JsonWriteFrame>[];
  void pushContainer(Object container) {
    if (container is List) {
      if (container.isEmpty) {
        out.write('[]');
        return;
      }
      out.writeCharCode(0x5B);
      stack.add(_JsonArrayWriteFrame(container));
    } else if (container is Map) {
      if (container.isEmpty) {
        out.write('{}');
        return;
      }
      out.writeCharCode(0x7B);
      stack.add(_JsonMapWriteFrame(container.entries.iterator));
    } else {
      throw JsonLdSyntaxException('Unsupported JSON container value');
    }
  }

  if (root is List) {
    pushContainer(root);
  } else if (root is Map) {
    pushContainer(root);
  }
  while (stack.isNotEmpty) {
    final top = stack.last;
    if (top is _JsonArrayWriteFrame) {
      if (top.index >= top.list.length) {
        stack.removeLast();
        out.writeCharCode(0x5D);
        continue;
      }
      if (top.index > 0) {
        out.writeCharCode(0x2C);
      }
      final Object? elem = top.list[top.index++];
      if (elem is List || elem is Map) {
        pushContainer(elem as Object);
      } else {
        _writeScalar(elem, out);
      }
    } else if (top is _JsonMapWriteFrame) {
      if (!top.iterator.moveNext()) {
        stack.removeLast();
        out.writeCharCode(0x7D);
        continue;
      }
      if (!top.isFirst) {
        out.writeCharCode(0x2C);
      }
      top.isFirst = false;
      final entry = top.iterator.current;
      final key = entry.key;
      if (key is! String) {
        throw JsonLdSyntaxException('JSON object keys must be String values');
      }
      _writeQuotedString(key, out);
      out.writeCharCode(0x3A);
      final Object? val = entry.value;
      if (val is List || val is Map) {
        pushContainer(val as Object);
      } else {
        _writeScalar(val, out);
      }
    }
  }
}

/// Serializes [value] into a compact RFC 8259 JSON [String] in `O(1)` native
/// call-stack space.
String encodeJsonString(Object? value) {
  final buf = StringBuffer();
  writeJsonValue(value, buf);
  return buf.toString();
}

/// Surrogate-safe chunked [StringSink] forwarding batches of approximately
/// [batchCodeUnits] UTF-16 code units (`32,768` default) to a downstream
/// `Sink<String>` while holding back any trailing UTF-16 high surrogate
/// (`0xD800..0xDBFF`) across chunk boundaries.
final class BatchingStringSink implements StringSink {
  /// Default batch flush threshold in UTF-16 code units (`32,768`).
  static const int defaultBatchCodeUnits = 32768;

  /// Downstream string chunk consumer receiving flushed batches.
  final Sink<String> _downstream;

  /// Approximate flush threshold in UTF-16 code units.
  final int batchCodeUnits;

  /// Internal accumulator holding unflushed UTF-16 code units.
  final StringBuffer _buffer = StringBuffer();

  /// Creates a surrogate-safe batching sink wrapping [_downstream].
  BatchingStringSink(
    this._downstream, {
    this.batchCodeUnits = defaultBatchCodeUnits,
  }) {
    if (batchCodeUnits < 2) {
      throw RangeError.value(
        batchCodeUnits,
        'batchCodeUnits',
        'Must be at least 2 UTF-16 code units',
      );
    }
  }

  @override
  void write(Object? object) {
    final s = object.toString();
    if (s.isEmpty) {
      return;
    }
    var start = 0;
    final end = s.length;
    while (start < end) {
      final space = batchCodeUnits - _buffer.length;
      final rem = end - start;
      if (rem < space) {
        _buffer.write(start == 0 ? s : s.substring(start, end));
        return;
      }
      final takeEnd = start + space;
      _buffer.write(
        start == 0 && takeEnd == end ? s : s.substring(start, takeEnd),
      );
      start = takeEnd;
      _flushNonFinal();
    }
  }

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {
    var first = true;
    for (final obj in objects) {
      if (!first && separator.isNotEmpty) {
        write(separator);
      }
      first = false;
      write(obj);
    }
  }

  @override
  void writeCharCode(int charCode) {
    _buffer.writeCharCode(charCode);
    if (_buffer.length >= batchCodeUnits) {
      _flushNonFinal();
    }
  }

  @override
  void writeln([Object? object = '']) {
    if (object != '') {
      write(object);
    }
    writeCharCode(0x0A);
  }

  /// Flushes any remaining buffered output without closing the downstream sink.
  void flushRemaining() {
    if (_buffer.isNotEmpty) {
      final remaining = _buffer.toString();
      _buffer.clear();
      _downstream.add(remaining);
    }
  }

  /// Flushes any remaining buffered output and closes the downstream sink.
  void close() {
    flushRemaining();
    _downstream.close();
  }

  /// Emits the buffered chunk to [_downstream], holding back a trailing high
  /// surrogate (`0xD800..0xDBFF`) in [_buffer] so downstream UTF-8 encoders
  /// never see a split surrogate pair at an intermediate chunk boundary.
  void _flushNonFinal() {
    if (_buffer.isEmpty) {
      return;
    }
    final chunk = _buffer.toString();
    _buffer.clear();
    final lastCu = chunk.codeUnitAt(chunk.length - 1);
    if (lastCu >= 0xD800 && lastCu <= 0xDBFF) {
      if (chunk.length > 1) {
        _downstream.add(chunk.substring(0, chunk.length - 1));
      }
      _buffer.writeCharCode(lastCu);
    } else {
      _downstream.add(chunk);
    }
  }
}

/// Base class for heap-allocated container serialization frames in
/// [writeJsonValue].
sealed class _JsonWriteFrame {}

/// Heap frame tracking the next element index while serializing a non-empty
/// JSON array.
final class _JsonArrayWriteFrame extends _JsonWriteFrame {
  /// Source list being serialized.
  final List<dynamic> list;

  /// Index of the next element to emit.
  int index = 0;

  /// Creates an array serialization frame for [list].
  _JsonArrayWriteFrame(this.list);
}

/// Heap frame tracking entry iteration while serializing a non-empty JSON
/// object.
final class _JsonMapWriteFrame extends _JsonWriteFrame {
  /// Entry iterator over the source map.
  final Iterator<MapEntry<dynamic, dynamic>> iterator;

  /// Whether no entries have been emitted yet (suppressing the leading `,`).
  bool isFirst = true;

  /// Creates a map serialization frame advancing [iterator].
  _JsonMapWriteFrame(this.iterator);
}

/// Writes a normalized JSON primitive (`null`, `bool`, `double`, safe `int`, or
/// `String`) to [out].
///
/// Checks `value is double` before `value is int` so JavaScript floats outside
/// `±(2^53 - 1)` format via [formatEs6Number] rather than failing the 64-bit
/// safe-integer guard.
void _writeScalar(Object? value, StringSink out) {
  if (value == null) {
    out.write('null');
  } else if (value is bool) {
    out.write(value ? 'true' : 'false');
  } else if (value is double) {
    out.write(formatEs6Number(value));
  } else if (value is int) {
    if (value < -9007199254740991 || value > 9007199254740991) {
      throw JsonLdSyntaxException(
        '64-bit integer exceeds IEEE-754 safe integer range ±(2^53 - 1)',
      );
    }
    out.write(value == 0 ? '0' : value.toString());
  } else if (value is String) {
    _writeQuotedString(value, out);
  } else {
    throw JsonLdSyntaxException('Unsupported JSON scalar value');
  }
}

/// Writes [value] enclosed in `"` quotes with RFC 8259 minimal escaping (`\b`,
/// `\t`, `\n`, `\f`, `\r`, `\"`, `\\`, and lowercase `\u00xx` for remaining
/// `U+0000..U+001F` controls), rejecting any unpaired UTF-16 surrogate.
void _writeQuotedString(String value, StringSink out) {
  final len = value.length;
  out.writeCharCode(0x22);
  var chunkStart = 0;
  var i = 0;
  while (i < len) {
    final cu = value.codeUnitAt(i);
    if (cu < 0x20 || cu == 0x22 || cu == 0x5C) {
      if (chunkStart < i) {
        out.write(value.substring(chunkStart, i));
      }
      switch (cu) {
        case 0x08:
          out.write(r'\b');
        case 0x09:
          out.write(r'\t');
        case 0x0A:
          out.write(r'\n');
        case 0x0C:
          out.write(r'\f');
        case 0x0D:
          out.write(r'\r');
        case 0x22:
          out.write(r'\"');
        case 0x5C:
          out.write(r'\\');
        default:
          final hi = _kLowerHex.codeUnitAt((cu >>> 4) & 0xF);
          final lo = _kLowerHex.codeUnitAt(cu & 0xF);
          out
            ..write(r'\u00')
            ..writeCharCode(hi)
            ..writeCharCode(lo);
      }
      i++;
      chunkStart = i;
      continue;
    }
    if (cu >= 0xD800 && cu <= 0xDFFF) {
      if (cu <= 0xDBFF && i + 1 < len) {
        final low = value.codeUnitAt(i + 1);
        if (low >= 0xDC00 && low <= 0xDFFF) {
          i += 2;
          continue;
        }
      }
      throw JsonLdSyntaxException('Unpaired UTF-16 surrogate in JSON string');
    }
    i++;
  }
  if (chunkStart < len) {
    out.write(chunkStart == 0 ? value : value.substring(chunkStart, len));
  }
  out.writeCharCode(0x22);
}
