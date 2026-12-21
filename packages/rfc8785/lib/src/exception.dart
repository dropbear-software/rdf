/// Closed RFC 8785, RFC 8259, and RFC 7493 validation and quota failure
/// categories reported by [JcsException].
enum JcsErrorReason {
  /// Input violates RFC 8259 JSON lexical or grammar production rules.
  syntaxError,

  /// Byte slice contains an out-of-range integer or an ill-formed RFC 3629
  /// UTF-8 sequence.
  invalidUtf8,

  /// Input begins with an unquoted UTF-8 or UTF-16 byte-order mark (`U+FEFF`).
  leadingBom,

  /// An object or `Map` contains two or more identical decoded property names.
  duplicateObjectKey,

  /// A string or object key contains an unpaired UTF-16 surrogate code unit
  /// (`U+D800..U+DFFF`).
  loneSurrogate,

  /// A string or object key contains one of the 66 Unicode noncharacters when
  /// strict I-JSON mode is active (`allowNoncharacters: false`).
  disallowedNoncharacter,

  /// A floating-point value is `NaN` or `±Infinity`, or a raw JSON number
  /// overflows finite IEEE-754 binary64 range.
  nonFiniteNumber,

  /// A non-`double` 64-bit `int` falls outside the RFC 7493 safe-integer range
  /// `[-9007199254740991, 9007199254740991]`.
  unsafeInteger,

  /// An in-memory `Map` contains a runtime key that is not a [String].
  nonStringMapKey,

  /// An in-memory value is an unsupported runtime type (such as [BigInt],
  /// `TypedData`, `ByteBuffer`, [Set], or a custom domain class).
  unsupportedObjectType,

  /// An in-memory container graph contains an active ancestor reference cycle.
  cyclicReference,

  /// Input exceeds a configured `maxDepth` or `maxOutputBytes` resource quota.
  quotaExceeded,
}

/// Value-redacted exception thrown by `JcsCanonicalizer` on malformed JSON,
/// unsupported in-memory Dart values, reference cycles, or quota breaches.
///
/// Implements [FormatException] so general `on FormatException catch` handlers
/// intercept JCS failures, while always returning `null` from [source] and
/// omitting raw JSON excerpts, property keys, and scalar values so
/// cryptographic secrets and personally identifiable information never leak
/// into logs.
final class JcsException implements FormatException {
  /// Structured validation or quota failure category.
  final JcsErrorReason reason;

  /// Value-redacted structural description of the failure.
  @override
  final String message;

  /// Exact index in the caller's original input container (`UTF-16` code-unit
  /// index for [String] inputs; byte index for `List<int>` inputs) on raw
  /// failures, or `null` for in-memory `encode*` failures.
  @override
  final int? offset;

  const JcsException._({
    required this.reason,
    required this.message,
    this.offset,
  });

  /// Always `null` to prevent input buffers or rejected objects from being
  /// retained or logged.
  @override
  Object? get source => null;

  @override
  String toString() {
    final currentOffset = offset;
    if (currentOffset != null) {
      return 'JcsException(${reason.name}, offset: $currentOffset): $message';
    }
    return 'JcsException(${reason.name}): $message';
  }
}

/// Internal classification for [JcsErrorReason.unsupportedObjectType]
/// remediation hints without matching target-dependent `runtimeType` names.
enum UnsupportedObjectKind {
  /// A [BigInt] instance requiring RFC 8785 Appendix D string serialization.
  bigInt,

  /// A `dart:typed_data` `TypedData` view or `ByteBuffer` requiring explicit
  /// string encoding.
  byteBuffer,

  /// Any other unsupported Dart object (dynamic `.toJson()` is not invoked).
  other,
}

/// Internal classification for [JcsErrorReason.quotaExceeded] diagnostics.
enum JcsQuotaKind {
  /// Structural container nesting exceeded `maxDepth`.
  maxDepth,

  /// Canonical UTF-8 output exceeded `maxOutputBytes`.
  maxOutputBytes,
}

/// Internal zero-retention failure carrier used by raw parsers and the
/// in-memory value encoder so negative `try*` paths return `null` without
/// constructing [JcsException] or formatting diagnostic strings.
final class JcsFailure {
  /// Validation or quota failure category.
  final JcsErrorReason reason;

  /// Raw container failure index (`UTF-16` code-unit index or byte index), or
  /// `null` for in-memory failures.
  final int? offset;

  /// Whether this failure originated from a raw JSON input rather than an
  /// in-memory Dart value.
  final bool isRaw;

  /// Structural container depth for in-memory `encode*` failures.
  final int? depth;

  /// Zero-based `List` element index when the enclosing container is a `List`.
  final int? listIndex;

  /// Runtime [Type] of a rejected in-memory object or non-[String] map key.
  final Type? rejectedType;

  /// Remediation sub-kind for [JcsErrorReason.unsupportedObjectType].
  final UnsupportedObjectKind? unsupportedKind;

  /// Breached quota dimension when [reason] is [JcsErrorReason.quotaExceeded].
  final JcsQuotaKind? quotaKind;

  /// Configured quota threshold when [reason] is [JcsErrorReason.quotaExceeded].
  final int? quotaLimit;

  /// Optional constant structural detail for raw [JcsErrorReason.syntaxError]
  /// failures (must never contain caller input content).
  final String? detail;

  /// Creates a failure descriptor for a raw JSON [String] or `List<int>` input.
  const JcsFailure.raw(
    this.reason,
    int this.offset, {
    this.quotaKind,
    this.quotaLimit,
    this.detail,
  }) : isRaw = true,
       depth = null,
       listIndex = null,
       rejectedType = null,
       unsupportedKind = null;

  /// Creates a failure descriptor for an in-memory `encode*` input.
  const JcsFailure.value(
    this.reason, {
    required int this.depth,
    this.listIndex,
    this.rejectedType,
    this.unsupportedKind,
    this.quotaKind,
    this.quotaLimit,
  }) : isRaw = false,
       offset = null,
       detail = null;

  /// Materializes a value-redacted [JcsException] on throwing code paths.
  ///
  /// When throwing `canonicalizeBytes*` translates a Pass-1 UTF-16 offset back
  /// to the original UTF-8 byte index, pass [overrideOffset] and set
  /// [isByteOffset] to `true`.
  JcsException toException({int? overrideOffset, bool isByteOffset = false}) {
    final resolvedOffset = overrideOffset ?? offset;
    return JcsException._(
      reason: reason,
      message: isRaw
          ? _buildRawMessage(isByteOffset: isByteOffset)
          : _buildValueMessage(),
      offset: resolvedOffset,
    );
  }

  String _buildRawMessage({required bool isByteOffset}) {
    final unit = isByteOffset ? 'UTF-8 byte offset' : 'UTF-16 code-unit offset';
    switch (reason) {
      case JcsErrorReason.quotaExceeded:
        if (quotaKind == JcsQuotaKind.maxDepth) {
          return 'Maximum container nesting depth (maxDepth: $quotaLimit) '
              'exceeded ($unit).';
        }
        return 'Maximum canonical UTF-8 output length '
            '(maxOutputBytes: $quotaLimit) exceeded ($unit).';
      case JcsErrorReason.leadingBom:
        return 'Leading byte-order mark (U+FEFF) is not permitted by RFC 8259 '
            'JSON grammar ($unit).';
      case JcsErrorReason.invalidUtf8:
        return 'Input is not a valid shortest-form RFC 3629 UTF-8 byte '
            'sequence ($unit).';
      case JcsErrorReason.duplicateObjectKey:
        return 'JSON object contains duplicate decoded property names ($unit).';
      case JcsErrorReason.loneSurrogate:
        return 'JSON string contains an unpaired UTF-16 surrogate code unit '
            '($unit).';
      case JcsErrorReason.disallowedNoncharacter:
        return 'JSON string contains a Unicode noncharacter disallowed under '
            'strict I-JSON mode ($unit).';
      case JcsErrorReason.nonFiniteNumber:
        return 'JSON number overflows finite IEEE-754 binary64 range ($unit).';
      case JcsErrorReason.syntaxError:
      case JcsErrorReason.unsafeInteger:
      case JcsErrorReason.nonStringMapKey:
      case JcsErrorReason.unsupportedObjectType:
      case JcsErrorReason.cyclicReference:
        final prefix = detail ?? 'Invalid RFC 8259 JSON syntax';
        return '$prefix ($unit).';
    }
  }

  String _buildValueMessage() {
    final location = listIndex != null
        ? 'at depth $depth, list index $listIndex'
        : 'at depth $depth';
    switch (reason) {
      case JcsErrorReason.quotaExceeded:
        if (quotaKind == JcsQuotaKind.maxDepth) {
          return 'Maximum container nesting depth (maxDepth: $quotaLimit) '
              'exceeded $location.';
        }
        return 'Maximum canonical UTF-8 output length '
            '(maxOutputBytes: $quotaLimit) exceeded $location.';
      case JcsErrorReason.nonFiniteNumber:
        return 'Non-finite IEEE-754 floating-point value (NaN or Infinity) '
            '$location; RFC 8785 requires finite numbers.';
      case JcsErrorReason.unsafeInteger:
        return '64-bit integer outside RFC 7493 safe-integer bounds '
            '[-9007199254740991, 9007199254740991] $location; serialize '
            'integers outside +/-(2^53 - 1) as JSON strings per RFC 8785 '
            'Appendix D.';
      case JcsErrorReason.loneSurrogate:
        return 'Dart String contains an unpaired UTF-16 surrogate code unit '
            '$location.';
      case JcsErrorReason.disallowedNoncharacter:
        return 'Dart String contains a Unicode noncharacter disallowed under '
            'strict I-JSON mode $location.';
      case JcsErrorReason.duplicateObjectKey:
        return 'Dart Map contains duplicate String keys $location.';
      case JcsErrorReason.nonStringMapKey:
        return 'Dart Map contains a non-String key of runtime type '
            '$rejectedType $location; all Map keys must be String.';
      case JcsErrorReason.cyclicReference:
        return 'Active ancestor container reference cycle detected $location.';
      case JcsErrorReason.unsupportedObjectType:
        switch (unsupportedKind) {
          case UnsupportedObjectKind.bigInt:
            return 'Unsupported value of runtime type $rejectedType $location; '
                'serialize integers outside +/-(2^53 - 1) as JSON strings per '
                'RFC 8785 Appendix D.';
          case UnsupportedObjectKind.byteBuffer:
            return 'Unsupported byte buffer of runtime type $rejectedType '
                '$location; binary byte buffers must be explicitly '
                'string-encoded before JCS encoding.';
          case UnsupportedObjectKind.other:
          case null:
            return 'Unsupported object of runtime type $rejectedType '
                '$location; dynamic .toJson() is not invoked—convert domain '
                'objects to JSON primitives, Lists, or String-keyed Maps '
                'first.';
        }
      case JcsErrorReason.syntaxError:
      case JcsErrorReason.invalidUtf8:
      case JcsErrorReason.leadingBom:
        return 'Invalid JCS value $location.';
    }
  }
}
