import 'dart:convert';
import 'dart:typed_data';

import 'canonical_writer.dart';
import 'exception.dart';
import 'json_parser.dart';
import 'utf8_prevalidator.dart';
import 'value_encoder.dart';

/// Default RFC 8785 JSON Canonicalization Scheme (JCS) canonicalizer preset
/// (`allowNoncharacters: true`, unbounded depth and output-byte quotas).
const JcsCanonicalizer jcs = JcsCanonicalizer();

/// Strict RFC 7493 I-JSON and W3C RDF 1.2 `rdf:JSON` canonicalizer preset
/// (`allowNoncharacters: false`, unbounded depth and output-byte quotas).
const JcsCanonicalizer jcsIJson = JcsCanonicalizer.iJson();

/// Configurable, stateless IETF RFC 8785 (JCS) canonicalizer and Dart value
/// encoder.
///
/// Callers reading untrusted network or file streams should bound raw stream
/// byte length before buffering into memory (and bound `end - start` on
/// [canonicalizeBytes], [canonicalizeBytesUtf8], [tryCanonicalizeBytes], and
/// [tryCanonicalizeBytesUtf8] slices, which decode `[start, end)` into a
/// transient [String] prior to Pass-1 quota checks), alongside configuring
/// [maxDepth] and [maxOutputBytes] to cap structural nesting and canonical
/// UTF-8 expansion.
final class JcsCanonicalizer {
  /// Whether the 66 Unicode noncharacters (`U+FDD0..U+FDEF` and
  /// `U+xFFFE`/`U+xFFFF` across planes `0..16`) are permitted in strings and
  /// object property names.
  final bool allowNoncharacters;

  /// Optional maximum container nesting depth (`0` permits only root scalars).
  final int? maxDepth;

  /// Optional maximum canonical UTF-8 output byte length.
  final int? maxOutputBytes;

  /// Creates a stateless RFC 8785 canonicalizer with optional resource quotas.
  const JcsCanonicalizer({
    this.allowNoncharacters = true,
    this.maxDepth,
    this.maxOutputBytes,
  });

  /// Creates a strict RFC 7493 I-JSON / W3C RDF 1.2 `rdf:JSON` canonicalizer
  /// that rejects all 66 Unicode noncharacters.
  const JcsCanonicalizer.iJson({this.maxDepth, this.maxOutputBytes})
    : allowNoncharacters = false;

  void _checkQuotaPreconditions() {
    final depth = maxDepth;
    if (depth != null && depth < 0) {
      throw RangeError.value(depth, 'maxDepth', 'Must be non-negative');
    }
    final outBytes = maxOutputBytes;
    if (outBytes != null && outBytes <= 0) {
      throw RangeError.value(outBytes, 'maxOutputBytes', 'Must be positive');
    }
  }

  /// Serializes an in-memory Dart [value] into its canonical RFC 8785 JSON
  /// [String].
  ///
  /// Accepts `null`, [bool], finite [double], non-[double] [int] within
  /// `[-9007199254740991, 9007199254740991]`, [String] without unpaired UTF-16
  /// surrogates, [List] (excluding `TypedData`), and [Map] whose runtime keys
  /// are all [String]. Shared non-cyclic DAG subtrees are permitted; active
  /// ancestor cycles and custom objects (without invoking `.toJson()`) are
  /// rejected with [JcsException].
  ///
  /// On JavaScript (`dart2js`), Dart unifies [int] and [double] into IEEE-754
  /// binary64 `Number`, so integer values outside `±(2^53 - 1)` cannot be
  /// distinguished from [double] at runtime; pass wire JSON directly to
  /// [canonicalize] or [canonicalizeBytes] rather than piping `jsonDecode`
  /// output into [encode].
  ///
  /// Throws [RangeError] if [maxDepth] is negative or [maxOutputBytes] is
  /// non-positive, and [JcsException] on invalid values, cycles, or quota
  /// breaches.
  String encode(Object? value) {
    _checkQuotaPreconditions();
    final writer = CanonicalWriter(
      allowNoncharacters: allowNoncharacters,
      maxOutputBytes: maxOutputBytes,
    );
    final failure = encodeDartValue(value, writer, maxDepth: maxDepth);
    if (failure != null) {
      throw failure.toException();
    }
    return writer.finish();
  }

  /// Serializes an in-memory Dart [value] into canonical RFC 8785 UTF-8 bytes.
  ///
  /// Throws [RangeError] if [maxDepth] is negative or [maxOutputBytes] is
  /// non-positive, and [JcsException] on invalid values, cycles, or quota
  /// breaches.
  Uint8List encodeUtf8(Object? value) => utf8.encode(encode(value));

  /// Serializes an in-memory Dart [value] into its canonical RFC 8785 JSON
  /// [String], or returns `null` if validation, cycle detection, or quota
  /// enforcement fails.
  ///
  /// Throws [RangeError] if [maxDepth] is negative or [maxOutputBytes] is
  /// non-positive.
  String? tryEncode(Object? value) {
    _checkQuotaPreconditions();
    final writer = CanonicalWriter(
      allowNoncharacters: allowNoncharacters,
      maxOutputBytes: maxOutputBytes,
    );
    final failure = encodeDartValue(value, writer, maxDepth: maxDepth);
    if (failure != null) {
      return null;
    }
    return writer.finish();
  }

  /// Serializes an in-memory Dart [value] into canonical RFC 8785 UTF-8 bytes,
  /// or returns `null` if validation, cycle detection, or quota enforcement
  /// fails.
  ///
  /// Throws [RangeError] if [maxDepth] is negative or [maxOutputBytes] is
  /// non-positive.
  Uint8List? tryEncodeUtf8(Object? value) {
    final canonical = tryEncode(value);
    return canonical == null ? null : utf8.encode(canonical);
  }

  /// Parses `json[start..end)` as raw RFC 8259 JSON text and returns its
  /// canonical RFC 8785 JSON [String].
  ///
  /// Throws [RangeError] on invalid `[start, end]` slice bounds or invalid
  /// quota configuration, and [JcsException] (with exact UTF-16 `offset`) on
  /// malformed JSON, leading `U+FEFF` BOM, duplicate object keys, unpaired
  /// surrogates, disallowed noncharacters, binary64 overflow, or quota
  /// breaches.
  String canonicalize(String json, [int start = 0, int? end]) {
    _checkQuotaPreconditions();
    final actualEnd = RangeError.checkValidRange(start, end, json.length);
    final res = canonicalizeRawJsonString(
      json,
      start,
      actualEnd,
      allowNoncharacters: allowNoncharacters,
      maxDepth: maxDepth,
      maxOutputBytes: maxOutputBytes,
    );
    if (res.failure != null) {
      throw res.failure!.toException();
    }
    return res.canonical!;
  }

  /// Parses `json[start..end)` as raw RFC 8259 JSON text and returns its
  /// canonical RFC 8785 UTF-8 bytes.
  ///
  /// Throws [RangeError] on invalid `[start, end]` slice bounds or invalid
  /// quota configuration, and [JcsException] on validation or quota failure.
  Uint8List canonicalizeUtf8(String json, [int start = 0, int? end]) =>
      utf8.encode(canonicalize(json, start, end));

  /// Parses `json[start..end)` as raw RFC 8259 JSON text and returns its
  /// canonical RFC 8785 JSON [String], or `null` if validation or quota
  /// enforcement fails.
  ///
  /// Throws [RangeError] on invalid `[start, end]` slice bounds or invalid
  /// quota configuration.
  String? tryCanonicalize(String json, [int start = 0, int? end]) {
    _checkQuotaPreconditions();
    final actualEnd = RangeError.checkValidRange(start, end, json.length);
    return canonicalizeRawJsonString(
      json,
      start,
      actualEnd,
      allowNoncharacters: allowNoncharacters,
      maxDepth: maxDepth,
      maxOutputBytes: maxOutputBytes,
    ).canonical;
  }

  /// Parses `json[start..end)` as raw RFC 8259 JSON text and returns its
  /// canonical RFC 8785 UTF-8 bytes, or `null` if validation or quota
  /// enforcement fails.
  ///
  /// Throws [RangeError] on invalid `[start, end]` slice bounds or invalid
  /// quota configuration.
  Uint8List? tryCanonicalizeUtf8(String json, [int start = 0, int? end]) {
    final canonical = tryCanonicalize(json, start, end);
    return canonical == null ? null : utf8.encode(canonical);
  }

  /// Decodes `utf8Json[start..end)` as shortest-form RFC 3629 UTF-8 JSON and
  /// returns its canonical RFC 8785 JSON [String].
  ///
  /// Throws [RangeError] on invalid `[start, end]` slice bounds or invalid
  /// quota configuration, and [JcsException] (with exact byte `offset` in
  /// [utf8Json]) on out-of-range byte integers, ill-formed UTF-8, leading
  /// `0xEF 0xBB 0xBF` BOM, malformed JSON, duplicate object keys, unpaired
  /// surrogates, disallowed noncharacters, binary64 overflow, or quota
  /// breaches.
  String canonicalizeBytes(List<int> utf8Json, [int start = 0, int? end]) {
    _checkQuotaPreconditions();
    final actualEnd = RangeError.checkValidRange(start, end, utf8Json.length);
    final utf8Res = decodeUtf8JsonSlice(
      utf8Json,
      start,
      actualEnd,
      computeErrorOffset: true,
    );
    if (utf8Res.failure != null) {
      throw utf8Res.failure!.toException(isByteOffset: true);
    }

    final decoded = utf8Res.decoded!;
    final parseRes = canonicalizeRawJsonString(
      decoded,
      0,
      decoded.length,
      allowNoncharacters: allowNoncharacters,
      maxDepth: maxDepth,
      maxOutputBytes: maxOutputBytes,
    );
    if (parseRes.failure != null) {
      final byteOffset = mapUtf16OffsetToByteOffset(
        utf8Res.normalizedBytes!,
        utf8Res.sliceStart,
        utf8Res.sliceEnd,
        start,
        parseRes.failure!.offset!,
      );
      throw parseRes.failure!.toException(
        overrideOffset: byteOffset,
        isByteOffset: true,
      );
    }
    return parseRes.canonical!;
  }

  /// Decodes `utf8Json[start..end)` as shortest-form RFC 3629 UTF-8 JSON and
  /// returns its canonical RFC 8785 UTF-8 bytes.
  ///
  /// Throws [RangeError] on invalid `[start, end]` slice bounds or invalid
  /// quota configuration, and [JcsException] on validation or quota failure.
  Uint8List canonicalizeBytesUtf8(
    List<int> utf8Json, [
    int start = 0,
    int? end,
  ]) => utf8.encode(canonicalizeBytes(utf8Json, start, end));

  /// Decodes `utf8Json[start..end)` as shortest-form RFC 3629 UTF-8 JSON and
  /// returns its canonical RFC 8785 JSON [String], or `null` if UTF-8, JSON,
  /// or quota validation fails.
  ///
  /// Throws [RangeError] on invalid `[start, end]` slice bounds or invalid
  /// quota configuration.
  String? tryCanonicalizeBytes(List<int> utf8Json, [int start = 0, int? end]) {
    _checkQuotaPreconditions();
    final actualEnd = RangeError.checkValidRange(start, end, utf8Json.length);
    final utf8Res = decodeUtf8JsonSlice(
      utf8Json,
      start,
      actualEnd,
      computeErrorOffset: false,
    );
    if (utf8Res.failure != null) {
      return null;
    }
    final decoded = utf8Res.decoded!;
    return canonicalizeRawJsonString(
      decoded,
      0,
      decoded.length,
      allowNoncharacters: allowNoncharacters,
      maxDepth: maxDepth,
      maxOutputBytes: maxOutputBytes,
    ).canonical;
  }

  /// Decodes `utf8Json[start..end)` as shortest-form RFC 3629 UTF-8 JSON and
  /// returns its canonical RFC 8785 UTF-8 bytes, or `null` if UTF-8, JSON, or
  /// quota validation fails.
  ///
  /// Throws [RangeError] on invalid `[start, end]` slice bounds or invalid
  /// quota configuration.
  Uint8List? tryCanonicalizeBytesUtf8(
    List<int> utf8Json, [
    int start = 0,
    int? end,
  ]) {
    final canonical = tryCanonicalizeBytes(utf8Json, start, end);
    return canonical == null ? null : utf8.encode(canonical);
  }
}
