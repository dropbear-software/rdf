/// `O(1)`-stack RFC 8259 JSON writer, `0 KB`-table ECMA-262 number normalizer,
/// W3C Section 8.6 15-fractional-digit `xsd:double` formatter, validated
/// indentation helper, and surrogate-safe chunked [BatchingStringSink] /
/// [SingleValueEncoderSink].
///
/// Kept independent of `package:rdf_dart` and `package:rfc8785` so
/// `JsonLdEncoder` (`fromRdf`), `JsonLdValueEncoder`, and `toRdf` share one
/// cross-runtime JSON and XSD numeric formatting layer.
library;

import 'dart:typed_data' show ByteBuffer, TypedData;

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

/// Validates that optional [indent] contains only RFC 8259 whitespace code
/// units (`0x20` space, `0x09` horizontal tab, `0x0A` line feed, or `0x0D`
/// carriage return).
///
/// Throws [ArgumentError] if [indent] contains any non-whitespace code unit.
void validateJsonIndent(String? indent) {
  if (indent == null) {
    return;
  }
  for (var i = 0; i < indent.length; i++) {
    final cu = indent.codeUnitAt(i);
    if (cu != 0x20 && cu != 0x09 && cu != 0x0A && cu != 0x0D) {
      throw ArgumentError.value(
        indent,
        'indent',
        'Must contain only RFC 8259 whitespace characters (space, tab, LF, CR)',
      );
    }
  }
}

/// Validates and optionally serializes a JSON value tree (`null`, `bool`,
/// finite `double`, safe `int`, `String`, `List`, `Map<String, Object?>`) into
/// [out] in `O(1)` native call-stack space.
///
/// When [out] is `null`, executes a buffer-free pre-flight validation pass with
/// zero output character allocations. When [validateInput] is `true`, enforces
/// active-ancestor reference cycle checks and duplicate custom-equality `Map`
/// key rejection; when `false` (used over freshly constructed acyclic `fromRdf`
/// output), skips per-container cycle and duplicate-key set allocations.
///
/// Escapes strings per RFC 8259 and W3C JSON-LD 1.1 API Section 8.6 without
/// escaping `/` as `\/`. When [indent] is non-null, emits multi-line formatted
/// JSON while keeping empty `[]` and `{}` containers compact.
void writeJsonValue(
  Object? root,
  StringSink? out, {
  String? indent,
  bool validateInput = false,
}) {
  if (indent != null) {
    validateJsonIndent(indent);
  }

  if (!_isJsonContainer(root)) {
    _processScalar(root, out);
    return;
  }

  final Set<Object>? activeAncestors = validateInput
      ? Set<Object>.identity()
      : null;
  final stack = <_JsonWriteFrame>[];

  void writeNewlineAndIndent(int depth) {
    if (indent == null || out == null) {
      return;
    }
    out.writeCharCode(0x0A);
    if (indent.isNotEmpty) {
      for (var d = 0; d < depth; d++) {
        out.write(indent);
      }
    }
  }

  void pushContainer(Object container) {
    if (container is List) {
      if (container.isEmpty) {
        out?.write('[]');
        return;
      }
      if (activeAncestors != null && !activeAncestors.add(container)) {
        throw JsonLdSyntaxException(
          'Reference cycle detected in JSON value tree',
        );
      }
      out?.writeCharCode(0x5B);
      stack.add(_JsonArrayWriteFrame(container));
    } else if (container is Map) {
      final iterator = container.entries.iterator;
      if (!iterator.moveNext()) {
        out?.write('{}');
        return;
      }
      if (activeAncestors != null && !activeAncestors.add(container)) {
        throw JsonLdSyntaxException(
          'Reference cycle detected in JSON value tree',
        );
      }
      out?.writeCharCode(0x7B);
      stack.add(
        _JsonMapWriteFrame(container, iterator, validateKeys: validateInput),
      );
    } else {
      throw JsonLdSyntaxException('Unsupported JSON container value');
    }
  }

  pushContainer(root!);

  while (stack.isNotEmpty) {
    final top = stack.last;
    if (top is _JsonArrayWriteFrame) {
      if (top.index >= top.list.length) {
        stack.removeLast();
        activeAncestors?.remove(top.list);
        writeNewlineAndIndent(stack.length);
        out?.writeCharCode(0x5D);
        continue;
      }
      if (top.index > 0) {
        out?.writeCharCode(0x2C);
      }
      writeNewlineAndIndent(stack.length);
      final Object? elem = top.list[top.index++];
      if (_isJsonContainer(elem)) {
        pushContainer(elem!);
      } else {
        _processScalar(elem, out);
      }
    } else if (top is _JsonMapWriteFrame) {
      if (!top.hasCurrent) {
        stack.removeLast();
        activeAncestors?.remove(top.source);
        writeNewlineAndIndent(stack.length);
        out?.writeCharCode(0x7D);
        continue;
      }
      if (!top.isFirst) {
        out?.writeCharCode(0x2C);
      }
      top.isFirst = false;
      writeNewlineAndIndent(stack.length);

      final entry = top.iterator.current;
      top.hasCurrent = top.iterator.moveNext();
      final key = entry.key;
      if (key is! String) {
        throw JsonLdSyntaxException('JSON object keys must be String values');
      }
      if (top.seenKeys != null && !top.seenKeys!.add(key)) {
        throw JsonLdSyntaxException(
          'Duplicate object property name in JSON map',
        );
      }
      _processQuotedString(key, out);
      if (out != null) {
        if (indent != null) {
          out.write(': ');
        } else {
          out.writeCharCode(0x3A);
        }
      }
      final Object? val = entry.value;
      if (_isJsonContainer(val)) {
        pushContainer(val!);
      } else {
        _processScalar(val, out);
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

/// Generic single-value chunked `Sink<T>` adapter forwarding `32,768`-code-unit
/// surrogate-safe batches through a [BatchingStringSink].
///
/// Shared across `JsonLdEncoder` and `JsonLdValueEncoder`. Rejects multiple
/// [add] calls or [add] after [close] with [StateError], and closes cleanly
/// with zero emitted chunks if [add] was never called.
final class SingleValueEncoderSink<T> implements Sink<T> {
  /// Callback writing a validated value into the batching sink.
  final void Function(T value, StringSink out) _encodeTo;

  /// Surrogate-safe chunk buffer forwarding `32,768`-unit batches downstream.
  final BatchingStringSink _batchingSink;

  /// Whether [add] has already been invoked once on this sink.
  bool _hasAdded = false;

  /// Whether [close] has already completed.
  bool _isClosed = false;

  /// Creates a single-value chunked sink forwarding to [downstream].
  SingleValueEncoderSink(Sink<String> downstream, this._encodeTo)
    : _batchingSink = BatchingStringSink(downstream);

  @override
  void add(T data) {
    if (_isClosed) {
      throw StateError('Cannot add value after sink is closed');
    }
    if (_hasAdded) {
      throw StateError(
        'Chunked JSON-LD encoder sink accepts at most one value',
      );
    }
    _hasAdded = true;
    _encodeTo(data, _batchingSink);
    _batchingSink.flushRemaining();
  }

  @override
  void close() {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    _batchingSink.close();
  }
}

/// Whether [value] is a JSON array (`List` excluding [TypedData]) or JSON
/// object (`Map`).
bool _isJsonContainer(Object? value) =>
    (value is List && value is! TypedData) || value is Map;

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
  /// Source map registered in `activeAncestors` when cycle validation is on.
  final Map<dynamic, dynamic> source;

  /// Entry iterator over [source], pre-advanced to its first element.
  final Iterator<MapEntry<dynamic, dynamic>> iterator;

  /// Optional per-map key set detecting duplicate `String` keys on
  /// custom-equality `Map` instances.
  final Set<String>? seenKeys;

  /// Whether [iterator.current] currently holds an unprocessed entry.
  bool hasCurrent = true;

  /// Whether no entries have been emitted yet (suppressing the leading `,`).
  bool isFirst = true;

  /// Creates a map serialization frame over [source] and pre-advanced [iterator].
  _JsonMapWriteFrame(this.source, this.iterator, {required bool validateKeys})
    : seenKeys = validateKeys ? <String>{} : null;
}

/// Validates and optionally writes a JSON primitive (`null`, `bool`, finite
/// `double`, safe `int`, or `String`) to [out].
///
/// Checks `value is double` before `value is int` so JavaScript floats outside
/// `±(2^53 - 1)` format via [formatEs6Number] rather than failing the 64-bit
/// safe-integer guard, and rejects [TypedData] and [ByteBuffer] explicitly.
void _processScalar(Object? value, StringSink? out) {
  if (value == null) {
    out?.write('null');
  } else if (value is bool) {
    out?.write(value ? 'true' : 'false');
  } else if (value is double) {
    if (!value.isFinite) {
      throw JsonLdSyntaxException(
        'Non-finite double cannot be serialized as JSON',
      );
    }
    if (out != null) {
      out.write(formatEs6Number(value));
    }
  } else if (value is int) {
    if (value < -9007199254740991 || value > 9007199254740991) {
      throw JsonLdSyntaxException(
        '64-bit integer exceeds IEEE-754 safe integer range ±(2^53 - 1)',
      );
    }
    if (out != null) {
      out.write(value == 0 ? '0' : value.toString());
    }
  } else if (value is String) {
    _processQuotedString(value, out);
  } else if (value is TypedData || value is ByteBuffer) {
    throw JsonLdSyntaxException(
      'TypedData and ByteBuffer cannot be serialized as JSON arrays',
    );
  } else {
    throw JsonLdSyntaxException('Unsupported JSON scalar value');
  }
}

/// Validates [value] for unpaired UTF-16 surrogates and, when [out] is
/// non-null, writes [value] enclosed in `"` quotes with RFC 8259 minimal
/// escaping (`\b`, `\t`, `\n`, `\f`, `\r`, `\"`, `\\`, and lowercase `\u00xx`
/// for remaining `U+0000..U+001F` controls) without escaping `/`.
void _processQuotedString(String value, StringSink? out) {
  final len = value.length;
  if (out == null) {
    var i = 0;
    while (i < len) {
      final cu = value.codeUnitAt(i);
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
    return;
  }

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
