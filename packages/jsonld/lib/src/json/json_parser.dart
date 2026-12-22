/// Tier 0 `O(1)`-stack encounter-order RFC 8259 JSON parser, UTF-8 slice
/// pre-validator, and single-charge input byte budget tracker.
///
/// Unlike `dart:convert` `jsonDecode`, this parser preserves exact IEEE-754
/// binary64 number semantics across VM, JavaScript, and WebAssembly, rejects
/// duplicate decoded object keys immediately via `LinkedHashMap.containsKey`,
/// rejects leading UTF-8/`U+FEFF` byte-order marks and unpaired UTF-16
/// surrogates, and enforces [InputByteBudget], `maxNestingDepth`, and
/// per-input container ceilings before materializing unbounded ASTs.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:xsd/xsd.dart' show XsdDatatypes;

import '../exception.dart';

/// Maximum integer magnitude (`2^53 - 1`) representable without precision loss
/// in IEEE-754 binary64 across VM, WebAssembly, and JavaScript.
const int kMaxSafeJsonInt = 9007199254740991;

/// Tracks cumulative wire or synthetic UTF-8 input bytes across a single
/// JSON-LD processor or `fromRdf` operation against `JsonLdQuotas.maxInputBytes`.
final class InputByteBudget {
  /// Maximum permitted cumulative bytes, or `null` when uncapped.
  final int? maxBytes;

  /// Cumulative bytes charged against this budget so far.
  int _usedBytes;

  /// Creates a byte budget seeded with optional [initialDebitedBytes].
  InputByteBudget(this.maxBytes, {int initialDebitedBytes = 0})
    : _usedBytes = initialDebitedBytes;

  /// Cumulative bytes debited so far.
  int get usedBytes => _usedBytes;

  /// Remaining byte capacity, or `null` when [maxBytes] is uncapped.
  int? get remaining => maxBytes == null ? null : maxBytes! - _usedBytes;

  /// Debits [bytes] against [maxBytes], throwing [JsonLdQuotaException] on
  /// breach.
  void debit(int bytes, {String? documentUrl}) {
    final next = _usedBytes + bytes;
    final limit = maxBytes;
    if (limit != null && next > limit) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxInputBytes,
        maxAllowed: limit,
        observed: next,
        documentUrl: documentUrl,
      );
    }
    _usedBytes = next;
  }
}

/// Normalizes a finite IEEE-754 binary64 [value] to `0` (`int`) for `±0.0`,
/// `value.toInt()` (`int`) when integral within `±(2^53 - 1)`, or `value`
/// (`double`) otherwise.
Object normalizeJsonNumber(double value) {
  if (value == 0.0) {
    return 0;
  }
  if (value.truncateToDouble() == value && value.abs() <= 9007199254740991.0) {
    return value.toInt();
  }
  return value;
}

/// Computes the UTF-8 byte length of `input[start..actualEnd)` (counting `4`
/// bytes per valid UTF-16 surrogate pair and `3` bytes for any lone surrogate).
int utf8ByteLengthSlice(String input, [int start = 0, int? end]) {
  final actualEnd = end ?? input.length;
  var count = 0;
  var i = start;
  while (i < actualEnd) {
    final cu = input.codeUnitAt(i);
    if (cu < 0x80) {
      count += 1;
      i += 1;
    } else if (cu < 0x800) {
      count += 2;
      i += 1;
    } else if (cu >= 0xD800 && cu <= 0xDBFF && i + 1 < actualEnd) {
      final low = input.codeUnitAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        count += 4;
        i += 2;
        continue;
      }
      count += 3;
      i += 1;
    } else {
      count += 3;
      i += 1;
    }
  }
  return count;
}

/// Returns `true` when Unicode scalar value [scalar] is one of the 66 Unicode
/// noncharacters (`U+FDD0..U+FDEF` or `U+xFFFE`/`U+xFFFF` across planes
/// `0..16`).
bool isUnicodeNoncharacterScalar(int scalar) =>
    (scalar >= 0xFDD0 && scalar <= 0xFDEF) ||
    (scalar <= 0x10FFFF && (scalar & 0xFFFE) == 0xFFFE);

/// Validates and parses `bytes[start..end)` as shortest-form RFC 3629 UTF-8
/// and strict encounter-order RFC 8259 JSON in `O(1)` native call-stack space.
///
/// Rejects leading `0xEF 0xBB 0xBF` BOMs, out-of-range non-[Uint8List]
/// integers, malformed UTF-8, duplicate decoded object keys, unpaired
/// surrogates, binary64 number overflow, and (when [allowNoncharacters] is
/// `false`) all 66 Unicode noncharacters. Debits `actualEnd - start` once
/// against [byteBudget] prior to UTF-8 decoding.
Object? parseJsonUtf8Slice(
  List<int> bytes, {
  int start = 0,
  int? end,
  bool allowNoncharacters = true,
  int? maxNestingDepth,
  int? maxContainers,
  InputByteBudget? byteBudget,
  String? documentUrl,
}) {
  final actualEnd = RangeError.checkValidRange(start, end, bytes.length);
  final sliceLen = actualEnd - start;
  byteBudget?.debit(sliceLen, documentUrl: documentUrl);

  final Uint8List normBytes;
  final int sliceStart;
  final int sliceEnd;
  if (bytes is Uint8List) {
    normBytes = bytes;
    sliceStart = start;
    sliceEnd = actualEnd;
  } else {
    final copy = Uint8List(sliceLen);
    for (var i = 0; i < sliceLen; i++) {
      final b = bytes[start + i];
      if (b < 0 || b > 0xFF) {
        final coords = _computeUtf8LineCol(copy, 0, i);
        throw JsonLdSyntaxException(
          'Byte value outside 0..255 in UTF-8 JSON input',
          offset: start + i,
          line: coords.$1,
          column: coords.$2,
          documentUrl: documentUrl,
        );
      }
      copy[i] = b;
    }
    normBytes = copy;
    sliceStart = 0;
    sliceEnd = sliceLen;
  }

  if (sliceEnd - sliceStart >= 3 &&
      normBytes[sliceStart] == 0xEF &&
      normBytes[sliceStart + 1] == 0xBB &&
      normBytes[sliceStart + 2] == 0xBF) {
    throw JsonLdSyntaxException(
      'Leading UTF-8 byte-order mark (BOM) is not permitted in JSON',
      offset: start,
      line: 1,
      column: 1,
      documentUrl: documentUrl,
    );
  }

  final String decoded;
  try {
    decoded = const Utf8Decoder(allowMalformed: false)
        .convert(normBytes, sliceStart, sliceEnd);
  } on FormatException {
    final badSliceIdx =
        _findFirstInvalidUtf8LeadOffset(normBytes, sliceStart, sliceEnd) ??
        sliceStart;
    final coords = _computeUtf8LineCol(normBytes, sliceStart, badSliceIdx);
    throw JsonLdSyntaxException(
      'Malformed UTF-8 byte sequence in JSON input',
      offset: start + (badSliceIdx - sliceStart),
      line: coords.$1,
      column: coords.$2,
      documentUrl: documentUrl,
    );
  }

  return _parseJsonStringCore(
    decoded,
    0,
    decoded.length,
    allowNoncharacters: allowNoncharacters,
    maxNestingDepth: maxNestingDepth,
    maxContainers: maxContainers,
    documentUrl: documentUrl,
    utf8Source: _Utf8ErrorMappingSource(
      bytes: normBytes,
      sliceStart: sliceStart,
      sliceEnd: sliceEnd,
      originalStart: start,
    ),
  );
}

/// Parses `input[start..end)` as strict encounter-order RFC 8259 JSON in
/// `O(1)` native call-stack space.
///
/// Rejects leading `U+FEFF` BOMs, duplicate decoded object keys, unpaired
/// UTF-16 surrogates, binary64 number overflow, and (when [allowNoncharacters]
/// is `false`) all 66 Unicode noncharacters. When [preDebitedBytes] is `false`,
/// charges the exact UTF-8 byte length of `input[start..end)` against
/// [byteBudget].
Object? parseJsonStringSlice(
  String input, {
  int start = 0,
  int? end,
  bool allowNoncharacters = true,
  bool preDebitedBytes = false,
  int? maxNestingDepth,
  int? maxContainers,
  InputByteBudget? byteBudget,
  String? documentUrl,
}) {
  final actualEnd = RangeError.checkValidRange(start, end, input.length);
  if (!preDebitedBytes && byteBudget != null) {
    final rem = byteBudget.remaining;
    // Fast-fail in `O(1)` when even 1 byte per UTF-16 code unit would breach
    // the remaining budget, avoiding scanning multi-megabyte strings.
    if (rem != null && actualEnd - start > rem) {
      byteBudget.debit(actualEnd - start, documentUrl: documentUrl);
    }
    var i = start;
    var acc = 0;
    while (i < actualEnd) {
      final cu = input.codeUnitAt(i);
      int stepBytes;
      if (cu < 0x80) {
        stepBytes = 1;
        i += 1;
      } else if (cu < 0x800) {
        stepBytes = 2;
        i += 1;
      } else if (cu >= 0xD800 && cu <= 0xDBFF && i + 1 < actualEnd) {
        final low = input.codeUnitAt(i + 1);
        if (low >= 0xDC00 && low <= 0xDFFF) {
          stepBytes = 4;
          i += 2;
        } else {
          stepBytes = 3;
          i += 1;
        }
      } else {
        stepBytes = 3;
        i += 1;
      }
      acc += stepBytes;
      if (rem != null && acc > rem) {
        byteBudget.debit(acc, documentUrl: documentUrl);
      }
    }
    byteBudget.debit(acc, documentUrl: documentUrl);
  }

  return _parseJsonStringCore(
    input,
    start,
    actualEnd,
    allowNoncharacters: allowNoncharacters,
    maxNestingDepth: maxNestingDepth,
    maxContainers: maxContainers,
    documentUrl: documentUrl,
  );
}

/// Cold-path UTF-8 byte-slice metadata used to translate UTF-16 character
/// positions back into exact byte offsets and 1-based `(line, column)`
/// coordinates when [parseJsonUtf8Slice] encounters a JSON syntax error.
final class _Utf8ErrorMappingSource {
  /// Validated UTF-8 byte buffer containing `bytes[sliceStart..sliceEnd)`.
  final Uint8List bytes;

  /// Start index of the decoded slice inside [bytes].
  final int sliceStart;

  /// Exclusive end index of the decoded slice inside [bytes].
  final int sliceEnd;

  /// Caller-supplied `start` offset in the original `List<int>` argument.
  final int originalStart;

  /// Creates an immutable UTF-8 error-coordinate mapping descriptor.
  const _Utf8ErrorMappingSource({
    required this.bytes,
    required this.sliceStart,
    required this.sliceEnd,
    required this.originalStart,
  });
}

/// Base class for heap-allocated JSON container frames in [_parseJsonStringCore].
sealed class _JsonParseFrame {}

/// Heap frame accumulating elements of an open `[...]` JSON array.
final class _JsonArrayFrame extends _JsonParseFrame {
  /// Parsed array elements collected in encounter order.
  final List<Object?> elements = <Object?>[];
}

/// Heap frame accumulating entries of an open `{...}` JSON object.
final class _JsonObjectFrame extends _JsonParseFrame {
  /// Encounter-order object map (`LinkedHashMap`) checked for duplicate keys.
  final Map<String, Object?> map = <String, Object?>{};

  /// Decoded property name awaiting its colon-separated value.
  String? pendingKey;
}

/// Lexical expectation states of the iterative [_parseJsonStringCore] loop.
enum _JsonParseMode {
  /// Expects any JSON value (`{`, `[`, `"`, `true`, `false`, `null`, or number).
  expectValue,

  /// Incorporates `completedValue` into the enclosing frame or finishes at root.
  afterValue,

  /// Expects either the first quoted property name or `}` in a fresh `{...}`.
  expectObjectKeyOrClose,

  /// Expects a mandatory quoted property name after `,` inside `{...}` (trailing
  /// commas before `}` are rejected per RFC 8259).
  expectObjectKeyAfterComma,
}

/// Core iterative `O(1)`-stack RFC 8259 parser operating over
/// `input[start..actualEnd)`.
///
/// When [utf8Source] is provided, syntax error offsets are mapped back to byte
/// positions in the original UTF-8 input slice; otherwise UTF-16 code-unit
/// offsets in [input] are reported.
Object? _parseJsonStringCore(
  String input,
  int start,
  int actualEnd, {
  required bool allowNoncharacters,
  required int? maxNestingDepth,
  required int? maxContainers,
  required String? documentUrl,
  _Utf8ErrorMappingSource? utf8Source,
}) {
  Never failSyntax(String message, int u16Pos) {
    if (utf8Source != null) {
      final byteIdx = _mapUtf16ToSliceByteIndex(
        utf8Source.bytes,
        utf8Source.sliceStart,
        utf8Source.sliceEnd,
        u16Pos,
      );
      final coords = _computeUtf8LineCol(
        utf8Source.bytes,
        utf8Source.sliceStart,
        byteIdx,
      );
      throw JsonLdSyntaxException(
        message,
        offset: utf8Source.originalStart + (byteIdx - utf8Source.sliceStart),
        line: coords.$1,
        column: coords.$2,
        documentUrl: documentUrl,
      );
    }
    final coords = _computeUtf16LineCol(input, start, u16Pos);
    throw JsonLdSyntaxException(
      message,
      offset: u16Pos,
      line: coords.$1,
      column: coords.$2,
      documentUrl: documentUrl,
    );
  }

  if (start == actualEnd) {
    failSyntax('Empty JSON input', actualEnd);
  }
  if (input.codeUnitAt(start) == 0xFEFF) {
    failSyntax(
      'Leading U+FEFF byte-order mark (BOM) is not permitted in JSON',
      start,
    );
  }

  final stack = <_JsonParseFrame>[];
  var containerCount = 0;
  var pos = start;
  var mode = _JsonParseMode.expectValue;
  Object? completedValue;

  void debitContainerAndDepth() {
    final nextDepth = stack.length + 1;
    if (maxNestingDepth != null && nextDepth > maxNestingDepth) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxNestingDepth,
        maxAllowed: maxNestingDepth,
        observed: nextDepth,
        documentUrl: documentUrl,
      );
    }
    containerCount++;
    if (maxContainers != null && containerCount > maxContainers) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxExpandedNodes,
        maxAllowed: maxContainers,
        observed: containerCount,
        documentUrl: documentUrl,
      );
    }
  }

  while (true) {
    switch (mode) {
      case _JsonParseMode.expectValue:
        pos = _skipJsonWs(input, pos, actualEnd);
        if (pos >= actualEnd) {
          failSyntax('Unexpected end of JSON input', actualEnd);
        }
        final cu = input.codeUnitAt(pos);
        if (cu == 0x7B) {
          debitContainerAndDepth();
          stack.add(_JsonObjectFrame());
          pos++;
          mode = _JsonParseMode.expectObjectKeyOrClose;
        } else if (cu == 0x5B) {
          debitContainerAndDepth();
          pos++;
          pos = _skipJsonWs(input, pos, actualEnd);
          if (pos >= actualEnd) {
            failSyntax('Unterminated JSON array', actualEnd);
          }
          if (input.codeUnitAt(pos) == 0x5D) {
            pos++;
            completedValue = <Object?>[];
            mode = _JsonParseMode.afterValue;
          } else {
            stack.add(_JsonArrayFrame());
            mode = _JsonParseMode.expectValue;
          }
        } else if (cu == 0x22) {
          final (decoded, nextPos) = _scanString(
            input,
            pos,
            actualEnd,
            allowNoncharacters: allowNoncharacters,
            failSyntax: failSyntax,
          );
          pos = nextPos;
          completedValue = decoded;
          mode = _JsonParseMode.afterValue;
        } else if (cu == 0x74) {
          _expectLiteral(input, pos, actualEnd, 'true', failSyntax);
          pos += 4;
          completedValue = true;
          mode = _JsonParseMode.afterValue;
        } else if (cu == 0x66) {
          _expectLiteral(input, pos, actualEnd, 'false', failSyntax);
          pos += 5;
          completedValue = false;
          mode = _JsonParseMode.afterValue;
        } else if (cu == 0x6E) {
          _expectLiteral(input, pos, actualEnd, 'null', failSyntax);
          pos += 4;
          completedValue = null;
          mode = _JsonParseMode.afterValue;
        } else if (cu == 0x2D || (cu >= 0x30 && cu <= 0x39)) {
          final (numVal, nextPos) = _scanNumber(
            input,
            pos,
            actualEnd,
            failSyntax,
          );
          pos = nextPos;
          completedValue = numVal;
          mode = _JsonParseMode.afterValue;
        } else {
          failSyntax('Unexpected token in JSON input', pos);
        }

      case _JsonParseMode.expectObjectKeyOrClose:
      case _JsonParseMode.expectObjectKeyAfterComma:
        pos = _skipJsonWs(input, pos, actualEnd);
        if (pos >= actualEnd) {
          failSyntax('Unterminated JSON object', actualEnd);
        }
        final cu = input.codeUnitAt(pos);
        if (mode == _JsonParseMode.expectObjectKeyOrClose && cu == 0x7D) {
          final objFrame = stack.removeLast() as _JsonObjectFrame;
          pos++;
          completedValue = objFrame.map;
          mode = _JsonParseMode.afterValue;
        } else if (cu == 0x22) {
          final keyOffset = pos;
          final (decodedKey, nextPos) = _scanString(
            input,
            keyOffset,
            actualEnd,
            allowNoncharacters: allowNoncharacters,
            failSyntax: failSyntax,
          );
          final objFrame = stack.last as _JsonObjectFrame;
          if (objFrame.map.containsKey(decodedKey)) {
            failSyntax(
              'Duplicate object property name in JSON object',
              keyOffset,
            );
          }
          pos = _skipJsonWs(input, nextPos, actualEnd);
          if (pos >= actualEnd || input.codeUnitAt(pos) != 0x3A) {
            failSyntax('Expected colon after JSON object property name', pos);
          }
          pos++;
          objFrame.pendingKey = decodedKey;
          mode = _JsonParseMode.expectValue;
        } else {
          failSyntax('Expected quoted property name in JSON object', pos);
        }

      case _JsonParseMode.afterValue:
        if (stack.isEmpty) {
          pos = _skipJsonWs(input, pos, actualEnd);
          if (pos < actualEnd) {
            failSyntax('Unexpected trailing token after root JSON value', pos);
          }
          return completedValue;
        }

        final top = stack.last;
        if (top is _JsonArrayFrame) {
          top.elements.add(completedValue);
          pos = _skipJsonWs(input, pos, actualEnd);
          if (pos >= actualEnd) {
            failSyntax('Unterminated JSON array', actualEnd);
          }
          final cu = input.codeUnitAt(pos);
          if (cu == 0x2C) {
            pos++;
            mode = _JsonParseMode.expectValue;
          } else if (cu == 0x5D) {
            stack.removeLast();
            pos++;
            completedValue = top.elements;
            mode = _JsonParseMode.afterValue;
          } else {
            failSyntax('Expected comma or closing bracket in JSON array', pos);
          }
        } else if (top is _JsonObjectFrame) {
          final key = top.pendingKey!;
          top.pendingKey = null;
          top.map[key] = completedValue;
          pos = _skipJsonWs(input, pos, actualEnd);
          if (pos >= actualEnd) {
            failSyntax('Unterminated JSON object', actualEnd);
          }
          final cu = input.codeUnitAt(pos);
          if (cu == 0x2C) {
            pos++;
            mode = _JsonParseMode.expectObjectKeyAfterComma;
          } else if (cu == 0x7D) {
            stack.removeLast();
            pos++;
            completedValue = top.map;
            mode = _JsonParseMode.afterValue;
          } else {
            failSyntax('Expected comma or closing brace in JSON object', pos);
          }
        }
    }
  }
}

/// Advances past RFC 8259 insignificant whitespace (`0x20`, `0x09`, `0x0A`,
/// `0x0D`) starting at [start] up to [end], returning the next non-whitespace
/// UTF-16 offset.
int _skipJsonWs(String input, int start, int end) {
  var i = start;
  while (i < end) {
    final cu = input.codeUnitAt(i);
    if (cu != 0x20 && cu != 0x09 && cu != 0x0A && cu != 0x0D) {
      break;
    }
    i++;
  }
  return i;
}

/// Verifies that `input[start..)` matches [literal] (`'true'`, `'false'`, or
/// `'null'`) from character index `1` onward, invoking [failSyntax] on mismatch.
void _expectLiteral(
  String input,
  int start,
  int actualEnd,
  String literal,
  Never Function(String message, int u16Pos) failSyntax,
) {
  for (var k = 1; k < literal.length; k++) {
    final idx = start + k;
    if (idx >= actualEnd) {
      failSyntax('Unexpected end of JSON literal', actualEnd);
    }
    if (input.codeUnitAt(idx) != literal.codeUnitAt(k)) {
      failSyntax('Invalid JSON literal token', idx);
    }
  }
}

/// Scans and unescapes a double-quoted JSON string starting at [openQuotePos],
/// returning `(decodedString, nextOffsetAfterCloseQuote)`.
///
/// Uses a zero-`StringBuffer` `substring` fast path whenever the string
/// contains no `\` escapes, validates paired `\uD800..\uDBFF\uDC00..\uDFFF`
/// surrogate escapes and raw UTF-16 surrogate pairs, and enforces
/// [allowNoncharacters].
(String, int) _scanString(
  String input,
  int openQuotePos,
  int actualEnd, {
  required bool allowNoncharacters,
  required Never Function(String message, int u16Pos) failSyntax,
}) {
  var i = openQuotePos + 1;
  var chunkStart = i;
  StringBuffer? sb;

  while (i < actualEnd) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x22) {
      final String decoded;
      if (sb == null) {
        // Zero-escape fast path: slice directly without `StringBuffer` copying.
        decoded = input.substring(openQuotePos + 1, i);
      } else {
        if (chunkStart < i) {
          sb.write(input.substring(chunkStart, i));
        }
        decoded = sb.toString();
      }
      return (decoded, i + 1);
    }

    if (cu < 0x20) {
      failSyntax('Unescaped ASCII control character in JSON string', i);
    }

    if (cu == 0x5C) {
      final escStart = i;
      final buffer = sb ??= StringBuffer();
      if (chunkStart < i) {
        buffer.write(input.substring(chunkStart, i));
      }
      i++;
      if (i >= actualEnd) {
        failSyntax('Truncated backslash escape in JSON string', escStart);
      }
      final esc = input.codeUnitAt(i);
      if (esc != 0x75) {
        final int decodedCu = switch (esc) {
          0x22 => 0x22,
          0x5C => 0x5C,
          0x2F => 0x2F,
          0x62 => 0x08,
          0x66 => 0x0C,
          0x6E => 0x0A,
          0x72 => 0x0D,
          0x74 => 0x09,
          _ => failSyntax('Invalid backslash escape in JSON string', escStart),
        };
        buffer.writeCharCode(decodedCu);
        i++;
        chunkStart = i;
        continue;
      }

      final hexVal = _parseHex4(input, i + 1, actualEnd);
      if (hexVal < 0) {
        failSyntax(
          r'Invalid \uXXXX hexadecimal escape in JSON string',
          escStart,
        );
      }
      i += 5;

      if (hexVal >= 0xDC00 && hexVal <= 0xDFFF) {
        failSyntax(
          'Unpaired low UTF-16 surrogate escape in JSON string',
          escStart,
        );
      }
      // High surrogate `\uD800..\uDBFF` must be immediately followed by a
      // matching low surrogate `\uDC00..\uDFFF` escape sequence.
      if (hexVal >= 0xD800 && hexVal <= 0xDBFF) {
        if (i >= actualEnd || input.codeUnitAt(i) != 0x5C) {
          failSyntax(
            'Unpaired high UTF-16 surrogate escape in JSON string',
            escStart,
          );
        }
        final secondEscStart = i;
        if (i + 1 >= actualEnd) {
          failSyntax(
            'Truncated backslash escape in JSON string',
            secondEscStart,
          );
        }
        final secondEsc = input.codeUnitAt(i + 1);
        if (secondEsc != 0x75) {
          if (_isSingleCharEscape(secondEsc)) {
            failSyntax(
              'Unpaired high UTF-16 surrogate escape in JSON string',
              escStart,
            );
          }
          failSyntax('Invalid backslash escape in JSON string', secondEscStart);
        }
        final lowHex = _parseHex4(input, i + 2, actualEnd);
        if (lowHex < 0) {
          failSyntax(
            r'Invalid \uXXXX hexadecimal escape in JSON string',
            secondEscStart,
          );
        }
        if (lowHex < 0xDC00 || lowHex > 0xDFFF) {
          failSyntax(
            'Unpaired high UTF-16 surrogate escape in JSON string',
            escStart,
          );
        }
        i += 6;
        final scalar = 0x10000 + ((hexVal - 0xD800) << 10) + (lowHex - 0xDC00);
        if (!allowNoncharacters && isUnicodeNoncharacterScalar(scalar)) {
          failSyntax(
            'Unicode noncharacter is not permitted in I-JSON / rdf:JSON string',
            escStart,
          );
        }
        buffer
          ..writeCharCode(hexVal)
          ..writeCharCode(lowHex);
        chunkStart = i;
        continue;
      }

      if (!allowNoncharacters && isUnicodeNoncharacterScalar(hexVal)) {
        failSyntax(
          'Unicode noncharacter is not permitted in I-JSON / rdf:JSON string',
          escStart,
        );
      }
      buffer.writeCharCode(hexVal);
      chunkStart = i;
      continue;
    }

    if (cu >= 0xD800 && cu <= 0xDBFF) {
      if (i + 1 >= actualEnd) {
        failSyntax('Unpaired high UTF-16 surrogate in JSON string', i);
      }
      final low = input.codeUnitAt(i + 1);
      if (low < 0xDC00 || low > 0xDFFF) {
        failSyntax('Unpaired high UTF-16 surrogate in JSON string', i);
      }
      final scalar = 0x10000 + ((cu - 0xD800) << 10) + (low - 0xDC00);
      if (!allowNoncharacters && isUnicodeNoncharacterScalar(scalar)) {
        failSyntax(
          'Unicode noncharacter is not permitted in I-JSON / rdf:JSON string',
          i,
        );
      }
      i += 2;
      continue;
    }

    if (cu >= 0xDC00 && cu <= 0xDFFF) {
      failSyntax('Unpaired low UTF-16 surrogate in JSON string', i);
    }

    if (!allowNoncharacters && isUnicodeNoncharacterScalar(cu)) {
      failSyntax(
        'Unicode noncharacter is not permitted in I-JSON / rdf:JSON string',
        i,
      );
    }
    i++;
  }

  failSyntax('Unterminated JSON string', actualEnd);
}

/// Whether [cu] is one of RFC 8259's eight single-character escape suffixes
/// (`"`, `\`, `/`, `b`, `f`, `n`, `r`, `t`).
bool _isSingleCharEscape(int cu) =>
    cu == 0x22 ||
    cu == 0x5C ||
    cu == 0x2F ||
    cu == 0x62 ||
    cu == 0x66 ||
    cu == 0x6E ||
    cu == 0x72 ||
    cu == 0x74;

/// Parses four hexadecimal digits at `input[pos..pos+4)`, returning the 16-bit
/// unsigned integer value or `-1` if truncated or non-hexadecimal.
int _parseHex4(String input, int pos, int actualEnd) {
  if (pos + 4 > actualEnd) {
    return -1;
  }
  var acc = 0;
  for (var k = 0; k < 4; k++) {
    final cu = input.codeUnitAt(pos + k);
    final int digit;
    if (cu >= 0x30 && cu <= 0x39) {
      digit = cu - 0x30;
    } else if (cu >= 0x41 && cu <= 0x46) {
      digit = cu - 0x41 + 10;
    } else if (cu >= 0x61 && cu <= 0x66) {
      digit = cu - 0x61 + 10;
    } else {
      return -1;
    }
    acc = (acc << 4) | digit;
  }
  return acc;
}

/// Scans an RFC 8259 Section 6 number token starting at [tokenStart], decodes
/// it to IEEE-754 binary64 via [XsdDatatypes.double], and normalizes the result
/// via [normalizeJsonNumber].
///
/// Rejects leading `+`, leading zeros (`01`), missing integer/fractional
/// digits (`1.`, `.5`), and numbers overflowing finite binary64 (`±Infinity`).
(Object, int) _scanNumber(
  String input,
  int tokenStart,
  int actualEnd,
  Never Function(String message, int u16Pos) failSyntax,
) {
  var i = tokenStart;
  if (input.codeUnitAt(i) == 0x2D) {
    i++;
    if (i >= actualEnd) {
      failSyntax('Expected digit after minus sign in JSON number', actualEnd);
    }
  }
  final firstDigit = input.codeUnitAt(i);
  if (firstDigit == 0x30) {
    // RFC 8259 §6 forbids leading zeros such as `01`; any immediately following
    // digit will fail the terminator check below.
    i++;
  } else if (firstDigit >= 0x31 && firstDigit <= 0x39) {
    i++;
    // `(cu ^ 0x30) <= 9` tests ASCII `'0'..'9'` (`0x30..0x39`) in one unsigned
    // comparison.
    while (i < actualEnd && (input.codeUnitAt(i) ^ 0x30) <= 9) {
      i++;
    }
  } else {
    failSyntax('Invalid leading character in JSON number', i);
  }

  if (i < actualEnd && input.codeUnitAt(i) == 0x2E) {
    i++;
    if (i >= actualEnd || (input.codeUnitAt(i) ^ 0x30) > 9) {
      failSyntax('Expected fractional digit after decimal point', i);
    }
    while (i < actualEnd && (input.codeUnitAt(i) ^ 0x30) <= 9) {
      i++;
    }
  }

  if (i < actualEnd) {
    final expCu = input.codeUnitAt(i);
    if (expCu == 0x65 || expCu == 0x45) {
      i++;
      if (i < actualEnd) {
        final signCu = input.codeUnitAt(i);
        if (signCu == 0x2B || signCu == 0x2D) {
          i++;
        }
      }
      if (i >= actualEnd || (input.codeUnitAt(i) ^ 0x30) > 9) {
        failSyntax('Expected exponent digits in JSON number', i);
      }
      while (i < actualEnd && (input.codeUnitAt(i) ^ 0x30) <= 9) {
        i++;
      }
    }
  }

  final tokenEnd = i;
  if (tokenEnd < actualEnd &&
      !_isNumberTerminator(input.codeUnitAt(tokenEnd))) {
    failSyntax('Unexpected character in JSON number', tokenEnd);
  }

  final decoded = XsdDatatypes.double.tryDecode(input, tokenStart, tokenEnd);
  if (decoded == null || !decoded.isFinite) {
    failSyntax('JSON number overflows IEEE-754 binary64', tokenStart);
  }
  return (normalizeJsonNumber(decoded), tokenEnd);
}

/// Whether [cu] is a legal delimiter immediately following a JSON number token
/// (RFC 8259 whitespace, `,`, `]`, or `}`).
bool _isNumberTerminator(int cu) =>
    cu == 0x20 ||
    cu == 0x09 ||
    cu == 0x0A ||
    cu == 0x0D ||
    cu == 0x2C ||
    cu == 0x5D ||
    cu == 0x7D;

/// Locates the index in `bytes[sliceStart..sliceEnd)` of the lead byte of the
/// first ill-formed RFC 3629 UTF-8 sequence (Unicode Standard Table 3-7).
///
/// Invoked only on the cold error path after [Utf8Decoder] throws
/// [FormatException] so exact byte offsets and line/column numbers are reported.
int? _findFirstInvalidUtf8LeadOffset(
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
    // 2-byte sequence (`U+0080..U+07FF`): `0xC0..0xC1` are overlong and fall
    // through to `return i` at the bottom.
    if (b0 >= 0xC2 && b0 <= 0xDF) {
      if (i + 1 >= sliceEnd || !_isUtf8Cont(bytes[i + 1])) {
        return i;
      }
      i += 2;
      continue;
    }
    // 3-byte sequence starting with `0xE0` (`U+0800..U+0FFF`): `b1 < 0xA0`
    // would encode an overlong scalar `< U+0800`.
    if (b0 == 0xE0) {
      if (i + 2 >= sliceEnd) {
        return i;
      }
      final b1 = bytes[i + 1];
      if (b1 < 0xA0 || b1 > 0xBF || !_isUtf8Cont(bytes[i + 2])) {
        return i;
      }
      i += 3;
      continue;
    }
    if ((b0 >= 0xE1 && b0 <= 0xEC) || (b0 >= 0xEE && b0 <= 0xEF)) {
      if (i + 2 >= sliceEnd ||
          !_isUtf8Cont(bytes[i + 1]) ||
          !_isUtf8Cont(bytes[i + 2])) {
        return i;
      }
      i += 3;
      continue;
    }
    // 3-byte sequence starting with `0xED` (`U+D000..U+D7FF`): `b1 > 0x9F`
    // would encode UTF-16 surrogates (`U+D800..U+DFFF`).
    if (b0 == 0xED) {
      if (i + 2 >= sliceEnd) {
        return i;
      }
      final b1 = bytes[i + 1];
      if (b1 < 0x80 || b1 > 0x9F || !_isUtf8Cont(bytes[i + 2])) {
        return i;
      }
      i += 3;
      continue;
    }
    // 4-byte sequence starting with `0xF0` (`U+10000..U+3FFFF`): `b1 < 0x90`
    // would encode an overlong BMP scalar.
    if (b0 == 0xF0) {
      if (i + 3 >= sliceEnd) {
        return i;
      }
      final b1 = bytes[i + 1];
      if (b1 < 0x90 ||
          b1 > 0xBF ||
          !_isUtf8Cont(bytes[i + 2]) ||
          !_isUtf8Cont(bytes[i + 3])) {
        return i;
      }
      i += 4;
      continue;
    }
    if (b0 >= 0xF1 && b0 <= 0xF3) {
      if (i + 3 >= sliceEnd ||
          !_isUtf8Cont(bytes[i + 1]) ||
          !_isUtf8Cont(bytes[i + 2]) ||
          !_isUtf8Cont(bytes[i + 3])) {
        return i;
      }
      i += 4;
      continue;
    }
    // 4-byte sequence starting with `0xF4` (`U+100000..U+10FFFF`): `b1 > 0x8F`
    // exceeds the maximum Unicode scalar `U+10FFFF`.
    if (b0 == 0xF4) {
      if (i + 3 >= sliceEnd) {
        return i;
      }
      final b1 = bytes[i + 1];
      if (b1 < 0x80 ||
          b1 > 0x8F ||
          !_isUtf8Cont(bytes[i + 2]) ||
          !_isUtf8Cont(bytes[i + 3])) {
        return i;
      }
      i += 4;
      continue;
    }
    return i;
  }
  return null;
}

/// Whether [byte] is a UTF-8 continuation byte (`10xxxxxx`, `0x80..0xBF`).
bool _isUtf8Cont(int byte) => byte >= 0x80 && byte <= 0xBF;

/// Translates [targetUtf16Offset] in the decoded string back to its
/// corresponding byte index within well-formed `bytes[sliceStart..sliceEnd)`.
int _mapUtf16ToSliceByteIndex(
  Uint8List bytes,
  int sliceStart,
  int sliceEnd,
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
      // 4-byte UTF-8 supplementary scalar decodes to a 2-unit UTF-16 surrogate
      // pair.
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
  return bytePos;
}

/// Computes 1-based `(line, column)` Unicode scalar coordinates at [targetByte]
/// within `bytes[sliceStart..targetByte)`, treating `\r\n` as a single line
/// break.
(int, int) _computeUtf8LineCol(
  Uint8List bytes,
  int sliceStart,
  int targetByte,
) {
  var line = 1;
  var col = 1;
  var i = sliceStart;
  while (i < targetByte) {
    final b0 = bytes[i];
    if (b0 == 0x0A) {
      line++;
      col = 1;
      i++;
    } else if (b0 == 0x0D) {
      line++;
      col = 1;
      i += (i + 1 < targetByte && bytes[i + 1] == 0x0A) ? 2 : 1;
    } else if (b0 < 0x80) {
      col++;
      i++;
    } else if (b0 < 0xE0) {
      col++;
      i += 2;
    } else if (b0 < 0xF0) {
      col++;
      i += 3;
    } else {
      col++;
      i += 4;
    }
  }
  return (line, col);
}

/// Computes 1-based `(line, column)` Unicode scalar coordinates at [targetU16]
/// within `input[start..targetU16)`, counting each valid surrogate pair as one
/// column and `\r\n` as one line break.
(int, int) _computeUtf16LineCol(String input, int start, int targetU16) {
  var line = 1;
  var col = 1;
  var i = start;
  while (i < targetU16) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x0A) {
      line++;
      col = 1;
      i++;
    } else if (cu == 0x0D) {
      line++;
      col = 1;
      i += (i + 1 < targetU16 && input.codeUnitAt(i + 1) == 0x0A) ? 2 : 1;
    } else if (cu >= 0xD800 &&
        cu <= 0xDBFF &&
        i + 1 < targetU16 &&
        input.codeUnitAt(i + 1) >= 0xDC00 &&
        input.codeUnitAt(i + 1) <= 0xDFFF) {
      col++;
      i += 2;
    } else {
      col++;
      i++;
    }
  }
  return (line, col);
}
