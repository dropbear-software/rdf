import 'dart:async';
import 'dart:typed_data';

/// Package-internal exception emitted when a byte stream exceeds [maxAllowed].
final class ByteBudgetExceededException implements Exception {
  /// Maximum permitted byte count.
  final int maxAllowed;

  /// Cumulative byte count observed when [maxAllowed] was exceeded.
  final int observed;

  /// Creates a [ByteBudgetExceededException].
  const ByteBudgetExceededException(this.maxAllowed, this.observed);

  @override
  String toString() =>
      'ByteBudgetExceededException(maxAllowed: $maxAllowed, observed: $observed)';
}

/// Result of validating an optional HTTP `Content-Length` header against a byte
/// budget.
sealed class ContentLengthCheck {
  const ContentLengthCheck._();
}

/// No `Content-Length` header was present.
final class ContentLengthAbsent extends ContentLengthCheck {
  /// Creates a [ContentLengthAbsent] result.
  const ContentLengthAbsent() : super._();
}

/// `Content-Length` carried non-digit characters, negative signs, or empty
/// whitespace (`400 Bad Request` / format failure).
final class ContentLengthMalformed extends ContentLengthCheck {
  /// Creates a [ContentLengthMalformed] result.
  const ContentLengthMalformed() : super._();
}

/// `Content-Length` was valid `1*DIGIT` but exceeded the configured byte cap
/// (including `> 64`-bit integers where `int.tryParse` returns `null`).
final class ContentLengthExceedsLimit extends ContentLengthCheck {
  /// Parsed byte count, or `maxBytes + 1` when `Content-Length` overflowed
  /// 64-bit `int`.
  final int observed;

  /// Creates a [ContentLengthExceedsLimit] result.
  const ContentLengthExceedsLimit(this.observed) : super._();
}

/// `Content-Length` was valid `1*DIGIT` within `0..maxBytes`.
final class ContentLengthOk extends ContentLengthCheck {
  /// Validated `Content-Length` value in bytes.
  final int length;

  /// Creates a [ContentLengthOk] result.
  const ContentLengthOk(this.length) : super._();
}

/// Validates an optional HTTP `Content-Length` header strictly as RFC 9110
/// `1*DIGIT` and compares it against [maxBytes].
ContentLengthCheck inspectContentLength(String? rawHeader, int maxBytes) {
  if (rawHeader == null) {
    return const ContentLengthAbsent();
  }
  final trimmed = rawHeader.trim();
  if (trimmed.isEmpty) {
    return const ContentLengthMalformed();
  }
  for (var i = 0; i < trimmed.length; i++) {
    final cu = trimmed.codeUnitAt(i);
    if (cu < 0x30 || cu > 0x39) {
      return const ContentLengthMalformed();
    }
  }
  final parsed = int.tryParse(trimmed);
  if (parsed == null) {
    return ContentLengthExceedsLimit(maxBytes + 1);
  }
  if (parsed > maxBytes) {
    return ContentLengthExceedsLimit(parsed);
  }
  return ContentLengthOk(parsed);
}

/// Single-subscription stream transformer enforcing a cumulative [maxBytes]
/// cap and immediately cancelling the upstream subscription on overflow.
final class ByteBudgetTransformer
    extends StreamTransformerBase<List<int>, List<int>> {
  /// Maximum total bytes permitted across all chunks.
  final int maxBytes;

  /// Creates a [ByteBudgetTransformer] enforcing [maxBytes] (`>= 0`).
  ByteBudgetTransformer(this.maxBytes) {
    RangeError.checkNotNegative(maxBytes, 'maxBytes');
  }

  @override
  Stream<List<int>> bind(Stream<List<int>> stream) {
    late final StreamController<List<int>> controller;
    StreamSubscription<List<int>>? subscription;
    var observed = 0;
    var exceeded = false;

    controller = StreamController<List<int>>(
      sync: true,
      onListen: () {
        subscription = stream.listen(
          (chunk) {
            if (exceeded) {
              return;
            }
            observed += chunk.length;
            if (observed > maxBytes) {
              exceeded = true;
              final sub = subscription;
              subscription = null;
              if (sub != null) {
                unawaited(sub.cancel().catchError((Object _) {}));
              }
              controller
                ..addError(ByteBudgetExceededException(maxBytes, observed))
                ..close();
              return;
            }
            controller.add(chunk);
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!exceeded) {
              controller.addError(error, stackTrace);
            }
          },
          onDone: () {
            if (!exceeded) {
              controller.close();
            }
          },
        );
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () {
        final sub = subscription;
        subscription = null;
        return sub?.cancel();
      },
    );

    return controller.stream;
  }
}

/// Collects all bytes from [stream] into a single [Uint8List], throwing
/// [ByteBudgetExceededException] (and cancelling [stream] immediately) if the
/// cumulative payload exceeds [maxBytes].
Future<Uint8List> readBoundedBytes(
  Stream<List<int>> stream,
  int maxBytes,
) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream.transform(ByteBudgetTransformer(maxBytes))) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}
