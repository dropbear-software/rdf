import 'dart:typed_data';

import 'canonical_writer.dart';
import 'es6_number.dart';
import 'exception.dart';
import 'property_sort.dart';

/// Minimum RFC 7493 Section 2.2 safe integer (`-(2^53 - 1)`).
const int _kMinSafeInteger = -9007199254740991;

/// Maximum RFC 7493 Section 2.2 safe integer (`2^53 - 1`).
const int _kMaxSafeInteger = 9007199254740991;

sealed class _EncoderFrame {
  final int depth;

  _EncoderFrame(this.depth);
}

final class _ListEncoderFrame extends _EncoderFrame {
  final List<Object?> list;
  int nextIndex = 0;

  _ListEncoderFrame(this.list, super.depth);
}

final class _MapEncoderFrame extends _EncoderFrame {
  final Map<Object?, Object?> sourceMap;
  final List<(String, Object?)> entries;
  int nextIndex = 0;

  _MapEncoderFrame(this.sourceMap, this.entries, super.depth);
}

/// Validates and serializes an in-memory Dart [root] value graph iteratively
/// into [writer] in `O(1)` native call-stack space.
///
/// Returns `null` on success or a zero-retention [JcsFailure] descriptor on
/// validation, cycle, or quota failure.
JcsFailure? encodeDartValue(
  Object? root,
  CanonicalWriter writer, {
  int? maxDepth,
}) {
  final stack = <_EncoderFrame>[];
  Set<Object>? activeContainers;

  JcsFailure quotaBytesFailure(int depth, int? listIndex) => JcsFailure.value(
    JcsErrorReason.quotaExceeded,
    depth: depth,
    listIndex: listIndex,
    quotaKind: JcsQuotaKind.maxOutputBytes,
    quotaLimit: writer.maxOutputBytes,
  );

  JcsFailure? dispatchValue(Object? value, int parentDepth, int? parentIndex) {
    if (value == null) {
      if (!writer.writeAsciiToken('null')) {
        return quotaBytesFailure(parentDepth, parentIndex);
      }
      return null;
    }

    if (value is bool) {
      if (!writer.writeAsciiToken(value ? 'true' : 'false')) {
        return quotaBytesFailure(parentDepth, parentIndex);
      }
      return null;
    }

    // `is double` MUST precede `is int` so finite binary64 floats outside
    // +/-(2^53 - 1) (`1e30`, `9007199254740992.0`) behave identically on
    // `chrome:dart2js` (where `(1e30 as Object) is int` is `true`) as on
    // `vm:kernel` and `chrome:dart2wasm`.
    if (value is double) {
      final formatted = formatEs6Number(value);
      if (formatted == null) {
        return JcsFailure.value(
          JcsErrorReason.nonFiniteNumber,
          depth: parentDepth,
          listIndex: parentIndex,
        );
      }
      if (!writer.writeAsciiToken(formatted)) {
        return quotaBytesFailure(parentDepth, parentIndex);
      }
      return null;
    }

    if (value is int) {
      if (value < _kMinSafeInteger || value > _kMaxSafeInteger) {
        return JcsFailure.value(
          JcsErrorReason.unsafeInteger,
          depth: parentDepth,
          listIndex: parentIndex,
        );
      }
      final formatted = value == 0 ? '0' : value.toString();
      if (!writer.writeAsciiToken(formatted)) {
        return quotaBytesFailure(parentDepth, parentIndex);
      }
      return null;
    }

    if (value is String) {
      final err = writer.writeValidatedQuotedString(value);
      if (err != null) {
        if (err == JcsErrorReason.quotaExceeded) {
          return quotaBytesFailure(parentDepth, parentIndex);
        }
        return JcsFailure.value(
          err,
          depth: parentDepth,
          listIndex: parentIndex,
        );
      }
      return null;
    }

    // `is TypedData` MUST precede `is List` because `Uint8List` and sibling
    // typed-data views implement `List<int>` / `List<double>`.
    if (value is TypedData) {
      return JcsFailure.value(
        JcsErrorReason.unsupportedObjectType,
        depth: parentDepth,
        listIndex: parentIndex,
        rejectedType: value.runtimeType,
        unsupportedKind: UnsupportedObjectKind.byteBuffer,
      );
    }

    if (value is List<Object?>) {
      final childDepth = parentDepth + 1;
      if (maxDepth != null && childDepth > maxDepth) {
        return JcsFailure.value(
          JcsErrorReason.quotaExceeded,
          depth: parentDepth,
          listIndex: parentIndex,
          quotaKind: JcsQuotaKind.maxDepth,
          quotaLimit: maxDepth,
        );
      }
      final active = activeContainers ??= Set<Object>.identity();
      if (!active.add(value)) {
        return JcsFailure.value(
          JcsErrorReason.cyclicReference,
          depth: parentDepth,
          listIndex: parentIndex,
        );
      }
      if (!writer.writeContainerOpen(0x5B)) {
        return quotaBytesFailure(parentDepth, parentIndex);
      }
      stack.add(_ListEncoderFrame(value, childDepth));
      return null;
    }

    if (value is Map<Object?, Object?>) {
      final childDepth = parentDepth + 1;
      if (maxDepth != null && childDepth > maxDepth) {
        return JcsFailure.value(
          JcsErrorReason.quotaExceeded,
          depth: parentDepth,
          listIndex: parentIndex,
          quotaKind: JcsQuotaKind.maxDepth,
          quotaLimit: maxDepth,
        );
      }
      final active = activeContainers ??= Set<Object>.identity();
      if (!active.add(value)) {
        return JcsFailure.value(
          JcsErrorReason.cyclicReference,
          depth: parentDepth,
          listIndex: parentIndex,
        );
      }
      if (!writer.writeContainerOpen(0x7B)) {
        return quotaBytesFailure(parentDepth, parentIndex);
      }

      final entries = <(String, Object?)>[];
      final limit = writer.maxOutputBytes;
      var lowerBoundBytes = 0;
      var entryIdx = 0;
      for (final entry in value.entries) {
        final rawKey = entry.key;
        if (rawKey is! String) {
          return JcsFailure.value(
            JcsErrorReason.nonStringMapKey,
            depth: childDepth,
            rejectedType: rawKey.runtimeType,
          );
        }
        lowerBoundBytes += rawKey.length + (entryIdx == 0 ? 4 : 5);
        if (limit != null && writer.utf8Bytes + lowerBoundBytes > limit) {
          return JcsFailure.value(
            JcsErrorReason.quotaExceeded,
            depth: childDepth,
            quotaKind: JcsQuotaKind.maxOutputBytes,
            quotaLimit: limit,
          );
        }
        entries.add((rawKey, entry.value));
        entryIdx++;
      }

      sortPropertiesByUtf16<(String, Object?)>(entries, (e) => e.$1);
      for (var i = 1; i < entries.length; i++) {
        if (entries[i].$1 == entries[i - 1].$1) {
          return JcsFailure.value(
            JcsErrorReason.duplicateObjectKey,
            depth: childDepth,
          );
        }
      }

      stack.add(_MapEncoderFrame(value, entries, childDepth));
      return null;
    }

    final kind = value is BigInt
        ? UnsupportedObjectKind.bigInt
        : (value is ByteBuffer
              ? UnsupportedObjectKind.byteBuffer
              : UnsupportedObjectKind.other);
    return JcsFailure.value(
      JcsErrorReason.unsupportedObjectType,
      depth: parentDepth,
      listIndex: parentIndex,
      rejectedType: value.runtimeType,
      unsupportedKind: kind,
    );
  }

  final rootErr = dispatchValue(root, 0, null);
  if (rootErr != null) {
    return rootErr;
  }

  while (stack.isNotEmpty) {
    final top = stack.last;
    if (top is _ListEncoderFrame) {
      final idx = top.nextIndex;
      if (idx >= top.list.length) {
        writer.writeContainerClose(0x5D);
        activeContainers?.remove(top.list);
        stack.removeLast();
        continue;
      }
      if (idx > 0 && !writer.writeSingleAscii(0x2C)) {
        return quotaBytesFailure(top.depth, idx);
      }
      final element = top.list[idx];
      top.nextIndex = idx + 1;
      final err = dispatchValue(element, top.depth, idx);
      if (err != null) {
        return err;
      }
    } else if (top is _MapEncoderFrame) {
      final idx = top.nextIndex;
      if (idx >= top.entries.length) {
        writer.writeContainerClose(0x7D);
        activeContainers?.remove(top.sourceMap);
        stack.removeLast();
        continue;
      }
      if (idx > 0 && !writer.writeSingleAscii(0x2C)) {
        return quotaBytesFailure(top.depth, null);
      }
      final (key, memberValue) = top.entries[idx];
      final keyErr = writer.writeValidatedQuotedString(key);
      if (keyErr != null) {
        if (keyErr == JcsErrorReason.quotaExceeded) {
          return quotaBytesFailure(top.depth, null);
        }
        return JcsFailure.value(keyErr, depth: top.depth);
      }
      if (!writer.writeSingleAscii(0x3A)) {
        return quotaBytesFailure(top.depth, null);
      }
      top.nextIndex = idx + 1;
      final valErr = dispatchValue(memberValue, top.depth, null);
      if (valErr != null) {
        return valErr;
      }
    }
  }

  return null;
}
