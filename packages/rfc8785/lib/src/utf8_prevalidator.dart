import 'dart:convert';
import 'dart:typed_data';

import 'exception.dart';

/// Outcome of normalizing and UTF-8-decoding a `List<int>` JSON byte slice.
final class Utf8SliceDecodeResult {
  /// Decoded UTF-16 JSON string when pre-validation and UTF-8 decoding succeed.
  final String? decoded;

  /// Normalized [Uint8List] backing the decoded slice (either the caller's
  /// [Uint8List] or a private snapshot of a non-[Uint8List] `List<int>`).
  final Uint8List? normalizedBytes;

  /// Inclusive start index within [normalizedBytes].
  final int sliceStart;

  /// Exclusive end index within [normalizedBytes].
  final int sliceEnd;

  /// Failure descriptor when `0..255` range, leading-BOM, or UTF-8 validation
  /// fails.
  final JcsFailure? failure;

  /// Creates a successful UTF-8 slice decode result.
  const Utf8SliceDecodeResult.ok(
    String this.decoded,
    Uint8List this.normalizedBytes,
    this.sliceStart,
    this.sliceEnd,
  ) : failure = null;

  /// Creates a failed UTF-8 slice decode result.
  const Utf8SliceDecodeResult.err(JcsFailure this.failure)
    : decoded = null,
      normalizedBytes = null,
      sliceStart = 0,
      sliceEnd = 0;
}

/// Normalizes `utf8Json[start..actualEnd)`, rejects leading UTF-8 BOMs, and
/// decodes shortest-form RFC 3629 UTF-8 into a [String].
///
/// When [computeErrorOffset] is `false` (for `tryCanonicalizeBytes*`), invalid
/// UTF-8 caught by [Utf8Decoder] returns immediately without running the
/// cold-path lead-byte offset scanner.
Utf8SliceDecodeResult decodeUtf8JsonSlice(
  List<int> utf8Json,
  int start,
  int actualEnd, {
  required bool computeErrorOffset,
}) {
  Uint8List bytes;
  int sliceStart;
  int sliceEnd;

  if (utf8Json is Uint8List) {
    bytes = utf8Json;
    sliceStart = start;
    sliceEnd = actualEnd;
  } else {
    final len = actualEnd - start;
    final snapshot = Uint8List(len);
    for (var i = 0; i < len; i++) {
      final byte = utf8Json[start + i];
      if (byte < 0 || byte > 0xFF) {
        return Utf8SliceDecodeResult.err(
          JcsFailure.raw(JcsErrorReason.invalidUtf8, start + i),
        );
      }
      snapshot[i] = byte;
    }
    bytes = snapshot;
    sliceStart = 0;
    sliceEnd = len;
  }

  if (sliceEnd - sliceStart >= 3 &&
      bytes[sliceStart] == 0xEF &&
      bytes[sliceStart + 1] == 0xBB &&
      bytes[sliceStart + 2] == 0xBF) {
    return Utf8SliceDecodeResult.err(
      JcsFailure.raw(JcsErrorReason.leadingBom, start),
    );
  }

  final String decoded;
  try {
    decoded = const Utf8Decoder(allowMalformed: false)
        .convert(bytes, sliceStart, sliceEnd);
  } on FormatException {
    if (!computeErrorOffset) {
      return Utf8SliceDecodeResult.err(
        JcsFailure.raw(JcsErrorReason.invalidUtf8, start),
      );
    }
    final badIndex = findFirstInvalidUtf8LeadOffset(
      bytes,
      sliceStart,
      sliceEnd,
    );
    final badOffset = badIndex != null
        ? start + (badIndex - sliceStart)
        : start;
    return Utf8SliceDecodeResult.err(
      JcsFailure.raw(JcsErrorReason.invalidUtf8, badOffset),
    );
  }

  return Utf8SliceDecodeResult.ok(decoded, bytes, sliceStart, sliceEnd);
}

/// Scans `bytes[sliceStart..sliceEnd)` on cold error paths to locate the exact
/// lead byte index of the first ill-formed RFC 3629 UTF-8 sequence.
int? findFirstInvalidUtf8LeadOffset(
  Uint8List bytes,
  int sliceStart,
  int sliceEnd,
) {
  var i = sliceStart;
  while (i < sliceEnd) {
    final b0 = bytes[i];
    if (b0 < 0x80) {
      i++;
      continue;
    }
    if (b0 >= 0xC2 && b0 <= 0xDF) {
      if (i + 1 >= sliceEnd || !_isContinuation(bytes[i + 1])) {
        return i;
      }
      i += 2;
      continue;
    }
    if (b0 == 0xE0) {
      if (i + 2 >= sliceEnd) {
        return i;
      }
      final b1 = bytes[i + 1];
      if (b1 < 0xA0 || b1 > 0xBF || !_isContinuation(bytes[i + 2])) {
        return i;
      }
      i += 3;
      continue;
    }
    if ((b0 >= 0xE1 && b0 <= 0xEC) || (b0 >= 0xEE && b0 <= 0xEF)) {
      if (i + 2 >= sliceEnd ||
          !_isContinuation(bytes[i + 1]) ||
          !_isContinuation(bytes[i + 2])) {
        return i;
      }
      i += 3;
      continue;
    }
    if (b0 == 0xED) {
      if (i + 2 >= sliceEnd) {
        return i;
      }
      final b1 = bytes[i + 1];
      if (b1 < 0x80 || b1 > 0x9F || !_isContinuation(bytes[i + 2])) {
        return i;
      }
      i += 3;
      continue;
    }
    if (b0 == 0xF0) {
      if (i + 3 >= sliceEnd) {
        return i;
      }
      final b1 = bytes[i + 1];
      if (b1 < 0x90 ||
          b1 > 0xBF ||
          !_isContinuation(bytes[i + 2]) ||
          !_isContinuation(bytes[i + 3])) {
        return i;
      }
      i += 4;
      continue;
    }
    if (b0 >= 0xF1 && b0 <= 0xF3) {
      if (i + 3 >= sliceEnd ||
          !_isContinuation(bytes[i + 1]) ||
          !_isContinuation(bytes[i + 2]) ||
          !_isContinuation(bytes[i + 3])) {
        return i;
      }
      i += 4;
      continue;
    }
    if (b0 == 0xF4) {
      if (i + 3 >= sliceEnd) {
        return i;
      }
      final b1 = bytes[i + 1];
      if (b1 < 0x80 ||
          b1 > 0x8F ||
          !_isContinuation(bytes[i + 2]) ||
          !_isContinuation(bytes[i + 3])) {
        return i;
      }
      i += 4;
      continue;
    }
    return i;
  }
  return null;
}

/// Translates a scalar-aligned UTF-16 code-unit offset [targetUtf16Offset] in
/// the decoded JSON string back to the exact byte offset in the caller's
/// original `List<int>` input starting at [originalStart].
int mapUtf16OffsetToByteOffset(
  Uint8List bytes,
  int sliceStart,
  int sliceEnd,
  int originalStart,
  int targetUtf16Offset,
) {
  var bytePos = sliceStart;
  var utf16Pos = 0;
  while (bytePos < sliceEnd && utf16Pos < targetUtf16Offset) {
    final b0 = bytes[bytePos];
    int byteStep;
    int utf16Step;
    if (b0 < 0x80) {
      byteStep = 1;
      utf16Step = 1;
    } else if (b0 < 0xE0) {
      byteStep = 2;
      utf16Step = 1;
    } else if (b0 < 0xF0) {
      byteStep = 3;
      utf16Step = 1;
    } else {
      byteStep = 4;
      utf16Step = 2;
    }
    if (utf16Pos + utf16Step > targetUtf16Offset ||
        bytePos + byteStep > sliceEnd) {
      break;
    }
    bytePos += byteStep;
    utf16Pos += utf16Step;
  }
  return originalStart + (bytePos - sliceStart);
}

bool _isContinuation(int byte) => byte >= 0x80 && byte <= 0xBF;
