/// `O(1)`-stack RFC 8259 JSON serializer for in-memory JSON-LD value trees
/// with cross-runtime ECMA-262 number formatting across Native VM, JavaScript,
/// and WebAssembly.
///
/// Imports only `dart:convert` and `../json/json_writer.dart` so callers using
/// [JsonLdValueEncoder] never pull Context Processing, Expansion, Compaction,
/// `toRdf`, `fromRdf`, `package:rfc8785`, or `package:http` into web bundles.
///
/// @docImport '../exception.dart';
library;

import 'dart:convert';

import '../json/json_writer.dart';

/// Default compact cross-runtime `O(1)`-stack JSON-LD value tree serializer.
const JsonLdValueEncoder jsonLdValueEncoder = JsonLdValueEncoder();

/// `O(1)`-stack RFC 8259 JSON serializer for in-memory JSON-LD trees
/// (`expand`, `fromRdf`, `compact`, `compactFromRdf`, `flatten`, and
/// `flattenCompacted`) with ECMA-262 number formatting across VM, JavaScript,
/// and WebAssembly.
///
/// Enforces active-ancestor reference cycle rejection, `TypedData` /
/// `ByteBuffer` rejection, `String` and duplicate custom-equality map-key
/// checks, finite IEEE-754 binary64 and `±(2^53 - 1)` safe-integer bounds, and
/// unpaired UTF-16 surrogate rejection without imposing artificial output depth,
/// container-count, or Unicode noncharacter restrictions (callers needing strict
/// whole-tree RFC 7493 I-JSON serialization can use `jcsIJson` in
/// `package:rfc8785`).
final class JsonLdValueEncoder extends Converter<Object?, String> {
  /// Optional per-level indentation string consisting only of RFC 8259
  /// whitespace code units (`0x20`, `0x09`, `0x0A`, `0x0D`); `null` emits
  /// compact single-line JSON, and `''` emits newline-separated lines with zero
  /// leading spaces.
  final String? indent;

  /// Creates a stateless JSON-LD value tree serializer with optional [indent].
  const JsonLdValueEncoder({this.indent});

  /// Serializes [input] into an RFC 8259 JSON string in a single `O(1)`-stack
  /// pass.
  ///
  /// Throws [ArgumentError] if [indent] contains non-whitespace characters, and
  /// [JsonLdSyntaxException] if [input] contains a reference cycle or an
  /// out-of-domain Dart value.
  @override
  String convert(Object? input) {
    validateJsonIndent(indent);
    final buffer = StringBuffer();
    writeJsonValue(input, buffer, indent: indent, validateInput: true);
    return buffer.toString();
  }

  /// Atomically validates [input] in `O(1)` stack space before writing the
  /// first character to [out].
  ///
  /// Throws [ArgumentError] if [indent] contains non-whitespace characters, and
  /// [JsonLdSyntaxException] if [input] contains a reference cycle or an
  /// out-of-domain Dart value (leaving [out] untouched with zero partial
  /// characters written).
  void encodeTo(Object? input, StringSink out) {
    validateJsonIndent(indent);
    writeJsonValue(input, null, indent: indent, validateInput: true);
    writeJsonValue(input, out, indent: indent, validateInput: false);
  }

  /// Starts a single-value chunked conversion flushing `32,768`-code-unit
  /// surrogate-safe string batches to [sink].
  ///
  /// Validates [indent] immediately (`ArgumentError` on non-whitespace) and
  /// runs buffer-free pre-flight validation inside `Sink.add` before emitting
  /// the first chunk to [sink].
  @override
  Sink<Object?> startChunkedConversion(Sink<String> sink) {
    validateJsonIndent(indent);
    return SingleValueEncoderSink<Object?>(sink, encodeTo);
  }
}
