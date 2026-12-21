import 'canonical_writer.dart';
import 'es6_number.dart';
import 'exception.dart';
import 'property_sort.dart';

typedef _ObjectMember = (String key, _JcsNode value, int keyOffset);

sealed class _JcsNode {
  const _JcsNode();
}

final class _LiteralNode extends _JcsNode {
  final String token;

  const _LiteralNode(this.token);
}

const _LiteralNode _kNullNode = _LiteralNode('null');
const _LiteralNode _kTrueNode = _LiteralNode('true');
const _LiteralNode _kFalseNode = _LiteralNode('false');

final class _NumberNode extends _JcsNode {
  final String canonical;

  const _NumberNode(this.canonical);
}

final class _StringNode extends _JcsNode {
  final String decoded;

  const _StringNode(this.decoded);
}

final class _ArrayNode extends _JcsNode {
  final List<_JcsNode> elements;

  const _ArrayNode(this.elements);
}

final class _ObjectNode extends _JcsNode {
  final List<_ObjectMember> members;

  const _ObjectNode(this.members);
}

sealed class _ParseFrame {}

final class _ParseArrayFrame extends _ParseFrame {
  final List<_JcsNode> elements = <_JcsNode>[];
}

final class _ParseObjectFrame extends _ParseFrame {
  final List<_ObjectMember> members = <_ObjectMember>[];
  String? pendingKey;
  int pendingKeyOffset = 0;
}

enum _ParseMode {
  expectValue,
  afterValue,
  expectObjectKeyOrClose,
  expectObjectKeyAfterComma,
}

final class _StringScanResult {
  final String? decoded;
  final int nextPos;
  final int outputBytes;
  final JcsFailure? failure;

  const _StringScanResult.ok(
    String this.decoded,
    this.nextPos,
    this.outputBytes,
  ) : failure = null;

  const _StringScanResult.err(JcsFailure this.failure)
    : decoded = null,
      nextPos = -1,
      outputBytes = 0;
}

sealed class _EmitFrame {}

final class _EmitArrayFrame extends _EmitFrame {
  final List<_JcsNode> elements;
  int nextIndex = 0;

  _EmitArrayFrame(this.elements);
}

final class _EmitObjectFrame extends _EmitFrame {
  final List<_ObjectMember> members;
  int nextIndex = 0;

  _EmitObjectFrame(this.members);
}

/// Outcome of two-pass RFC 8259 parsing and RFC 8785 canonicalization over a
/// raw JSON [String] slice.
final class RawJsonCanonicalizeResult {
  /// Completed canonical JSON string when parsing and validation succeed.
  final String? canonical;

  /// Failure descriptor when lexical, grammar, duplicate-key, or quota
  /// validation fails.
  final JcsFailure? failure;

  /// Creates a successful raw JSON canonicalization outcome.
  const RawJsonCanonicalizeResult.ok(String this.canonical) : failure = null;

  /// Creates a failed raw JSON canonicalization outcome.
  const RawJsonCanonicalizeResult.err(JcsFailure this.failure)
    : canonical = null;
}

/// Parses `input[start..actualEnd)` via a two-pass heap-iterative RFC 8259
/// pushdown automaton and emits canonical RFC 8785 JSON text in `O(1)` native
/// call-stack space.
RawJsonCanonicalizeResult canonicalizeRawJsonString(
  String input,
  int start,
  int actualEnd, {
  required bool allowNoncharacters,
  int? maxDepth,
  int? maxOutputBytes,
}) {
  if (start == actualEnd) {
    return RawJsonCanonicalizeResult.err(
      JcsFailure.raw(
        JcsErrorReason.syntaxError,
        actualEnd,
        detail: 'Empty JSON input',
      ),
    );
  }

  if (input.codeUnitAt(start) == 0xFEFF) {
    return RawJsonCanonicalizeResult.err(
      JcsFailure.raw(JcsErrorReason.leadingBom, start),
    );
  }

  JcsFailure quotaBytesFailure(int offset) => JcsFailure.raw(
    JcsErrorReason.quotaExceeded,
    offset,
    quotaKind: JcsQuotaKind.maxOutputBytes,
    quotaLimit: maxOutputBytes,
  );

  JcsFailure quotaDepthFailure(int offset) => JcsFailure.raw(
    JcsErrorReason.quotaExceeded,
    offset,
    quotaKind: JcsQuotaKind.maxDepth,
    quotaLimit: maxDepth,
  );

  final stack = <_ParseFrame>[];
  var outputBytes = 0;
  var pos = start;
  var mode = _ParseMode.expectValue;
  _JcsNode? completedNode;

  while (true) {
    switch (mode) {
      case _ParseMode.expectValue:
        pos = _skipWhitespace(input, pos, actualEnd);
        if (pos >= actualEnd) {
          return RawJsonCanonicalizeResult.err(
            JcsFailure.raw(
              JcsErrorReason.syntaxError,
              actualEnd,
              detail: 'Unexpected end of JSON input',
            ),
          );
        }

        final cu = input.codeUnitAt(pos);
        if (cu == 0x7B) {
          final nextDepth = stack.length + 1;
          if (maxDepth != null && nextDepth > maxDepth) {
            return RawJsonCanonicalizeResult.err(quotaDepthFailure(pos));
          }
          if (maxOutputBytes != null && outputBytes + 2 > maxOutputBytes) {
            return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
          }
          outputBytes += 2;
          stack.add(_ParseObjectFrame());
          pos++;
          mode = _ParseMode.expectObjectKeyOrClose;
        } else if (cu == 0x5B) {
          final nextDepth = stack.length + 1;
          if (maxDepth != null && nextDepth > maxDepth) {
            return RawJsonCanonicalizeResult.err(quotaDepthFailure(pos));
          }
          if (maxOutputBytes != null && outputBytes + 2 > maxOutputBytes) {
            return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
          }
          outputBytes += 2;
          pos++;
          pos = _skipWhitespace(input, pos, actualEnd);
          if (pos >= actualEnd) {
            return RawJsonCanonicalizeResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                actualEnd,
                detail: 'Unterminated JSON array',
              ),
            );
          }
          if (input.codeUnitAt(pos) == 0x5D) {
            pos++;
            completedNode = const _ArrayNode(<_JcsNode>[]);
            mode = _ParseMode.afterValue;
          } else {
            stack.add(_ParseArrayFrame());
            mode = _ParseMode.expectValue;
          }
        } else if (cu == 0x22) {
          final strRes = _scanJsonString(
            input,
            pos,
            actualEnd,
            allowNoncharacters: allowNoncharacters,
            initialOutputBytes: outputBytes,
            maxOutputBytes: maxOutputBytes,
          );
          if (strRes.failure != null) {
            return RawJsonCanonicalizeResult.err(strRes.failure!);
          }
          outputBytes = strRes.outputBytes;
          pos = strRes.nextPos;
          completedNode = _StringNode(strRes.decoded!);
          mode = _ParseMode.afterValue;
        } else if (cu == 0x74) {
          final kwErr = _matchKeyword(input, pos, actualEnd, 'true');
          if (kwErr != null) {
            return RawJsonCanonicalizeResult.err(kwErr);
          }
          if (maxOutputBytes != null && outputBytes + 4 > maxOutputBytes) {
            return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
          }
          outputBytes += 4;
          pos += 4;
          completedNode = _kTrueNode;
          mode = _ParseMode.afterValue;
        } else if (cu == 0x66) {
          final kwErr = _matchKeyword(input, pos, actualEnd, 'false');
          if (kwErr != null) {
            return RawJsonCanonicalizeResult.err(kwErr);
          }
          if (maxOutputBytes != null && outputBytes + 5 > maxOutputBytes) {
            return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
          }
          outputBytes += 5;
          pos += 5;
          completedNode = _kFalseNode;
          mode = _ParseMode.afterValue;
        } else if (cu == 0x6E) {
          final kwErr = _matchKeyword(input, pos, actualEnd, 'null');
          if (kwErr != null) {
            return RawJsonCanonicalizeResult.err(kwErr);
          }
          if (maxOutputBytes != null && outputBytes + 4 > maxOutputBytes) {
            return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
          }
          outputBytes += 4;
          pos += 4;
          completedNode = _kNullNode;
          mode = _ParseMode.afterValue;
        } else if (cu == 0x2D || (cu >= 0x30 && cu <= 0x39)) {
          final numRes = scanAndFormatJsonNumber(input, pos, actualEnd);
          if (numRes.failure != null) {
            return RawJsonCanonicalizeResult.err(numRes.failure!);
          }
          final formatted = numRes.canonical!;
          if (maxOutputBytes != null &&
              outputBytes + formatted.length > maxOutputBytes) {
            return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
          }
          outputBytes += formatted.length;
          pos = numRes.tokenEnd;
          completedNode = _NumberNode(formatted);
          mode = _ParseMode.afterValue;
        } else {
          return RawJsonCanonicalizeResult.err(
            JcsFailure.raw(
              JcsErrorReason.syntaxError,
              pos,
              detail: 'Unexpected token in JSON input',
            ),
          );
        }

      case _ParseMode.expectObjectKeyOrClose:
      case _ParseMode.expectObjectKeyAfterComma:
        pos = _skipWhitespace(input, pos, actualEnd);
        if (pos >= actualEnd) {
          return RawJsonCanonicalizeResult.err(
            JcsFailure.raw(
              JcsErrorReason.syntaxError,
              actualEnd,
              detail: 'Unterminated JSON object',
            ),
          );
        }
        final cu = input.codeUnitAt(pos);
        if (mode == _ParseMode.expectObjectKeyOrClose && cu == 0x7D) {
          stack.removeLast();
          pos++;
          completedNode = const _ObjectNode(<_ObjectMember>[]);
          mode = _ParseMode.afterValue;
        } else if (cu == 0x22) {
          final keyOffset = pos;
          final keyRes = _scanJsonString(
            input,
            keyOffset,
            actualEnd,
            allowNoncharacters: allowNoncharacters,
            initialOutputBytes: outputBytes,
            maxOutputBytes: maxOutputBytes,
          );
          if (keyRes.failure != null) {
            return RawJsonCanonicalizeResult.err(keyRes.failure!);
          }
          outputBytes = keyRes.outputBytes;
          pos = _skipWhitespace(input, keyRes.nextPos, actualEnd);
          if (pos >= actualEnd) {
            return RawJsonCanonicalizeResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                actualEnd,
                detail: 'Expected colon after JSON object property name',
              ),
            );
          }
          if (input.codeUnitAt(pos) != 0x3A) {
            return RawJsonCanonicalizeResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                pos,
                detail: 'Expected colon after JSON object property name',
              ),
            );
          }
          if (maxOutputBytes != null && outputBytes + 1 > maxOutputBytes) {
            return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
          }
          outputBytes += 1;
          pos++;
          final objFrame = stack.last as _ParseObjectFrame;
          objFrame.pendingKey = keyRes.decoded;
          objFrame.pendingKeyOffset = keyOffset;
          mode = _ParseMode.expectValue;
        } else {
          return RawJsonCanonicalizeResult.err(
            JcsFailure.raw(
              JcsErrorReason.syntaxError,
              pos,
              detail: 'Expected quoted property name in JSON object',
            ),
          );
        }

      case _ParseMode.afterValue:
        if (stack.isEmpty) {
          pos = _skipWhitespace(input, pos, actualEnd);
          if (pos < actualEnd) {
            return RawJsonCanonicalizeResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                pos,
                detail: 'Unexpected trailing token after root JSON value',
              ),
            );
          }
          final writer = CanonicalWriter(
            allowNoncharacters: allowNoncharacters,
          );
          _emitCanonicalTree(completedNode!, writer);
          return RawJsonCanonicalizeResult.ok(writer.finish());
        }

        final top = stack.last;
        if (top is _ParseArrayFrame) {
          top.elements.add(completedNode!);
          pos = _skipWhitespace(input, pos, actualEnd);
          if (pos >= actualEnd) {
            return RawJsonCanonicalizeResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                actualEnd,
                detail: 'Unterminated JSON array',
              ),
            );
          }
          final cu = input.codeUnitAt(pos);
          if (cu == 0x2C) {
            if (maxOutputBytes != null && outputBytes + 1 > maxOutputBytes) {
              return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
            }
            outputBytes += 1;
            pos++;
            mode = _ParseMode.expectValue;
          } else if (cu == 0x5D) {
            stack.removeLast();
            pos++;
            completedNode = _ArrayNode(top.elements);
            mode = _ParseMode.afterValue;
          } else {
            return RawJsonCanonicalizeResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                pos,
                detail: 'Expected comma or closing bracket in JSON array',
              ),
            );
          }
        } else if (top is _ParseObjectFrame) {
          top.members.add((
            top.pendingKey!,
            completedNode!,
            top.pendingKeyOffset,
          ));
          top.pendingKey = null;
          pos = _skipWhitespace(input, pos, actualEnd);
          if (pos >= actualEnd) {
            return RawJsonCanonicalizeResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                actualEnd,
                detail: 'Unterminated JSON object',
              ),
            );
          }
          final cu = input.codeUnitAt(pos);
          if (cu == 0x2C) {
            if (maxOutputBytes != null && outputBytes + 1 > maxOutputBytes) {
              return RawJsonCanonicalizeResult.err(quotaBytesFailure(pos));
            }
            outputBytes += 1;
            pos++;
            mode = _ParseMode.expectObjectKeyAfterComma;
          } else if (cu == 0x7D) {
            final members = top.members;
            sortPropertiesByUtf16<_ObjectMember>(members, (m) => m.$1);
            int? earliestDupOffset;
            for (var i = 1; i < members.length; i++) {
              if (members[i].$1 == members[i - 1].$1) {
                final dupOffset = members[i].$3;
                if (earliestDupOffset == null ||
                    dupOffset < earliestDupOffset) {
                  earliestDupOffset = dupOffset;
                }
              }
            }
            if (earliestDupOffset != null) {
              return RawJsonCanonicalizeResult.err(
                JcsFailure.raw(
                  JcsErrorReason.duplicateObjectKey,
                  earliestDupOffset,
                ),
              );
            }
            stack.removeLast();
            pos++;
            completedNode = _ObjectNode(members);
            mode = _ParseMode.afterValue;
          } else {
            return RawJsonCanonicalizeResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                pos,
                detail: 'Expected comma or closing brace in JSON object',
              ),
            );
          }
        }
    }
  }
}

int _skipWhitespace(String input, int start, int end) {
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

JcsFailure? _matchKeyword(
  String input,
  int start,
  int actualEnd,
  String keyword,
) {
  for (var k = 1; k < keyword.length; k++) {
    final idx = start + k;
    if (idx >= actualEnd) {
      return JcsFailure.raw(
        JcsErrorReason.syntaxError,
        actualEnd,
        detail: 'Unexpected end of JSON literal',
      );
    }
    if (input.codeUnitAt(idx) != keyword.codeUnitAt(k)) {
      return JcsFailure.raw(
        JcsErrorReason.syntaxError,
        idx,
        detail: 'Invalid JSON literal',
      );
    }
  }
  return null;
}

_StringScanResult _scanJsonString(
  String input,
  int openQuotePos,
  int actualEnd, {
  required bool allowNoncharacters,
  required int initialOutputBytes,
  required int? maxOutputBytes,
}) {
  var outputBytes = initialOutputBytes;
  if (maxOutputBytes != null && outputBytes + 2 > maxOutputBytes) {
    return _StringScanResult.err(
      JcsFailure.raw(
        JcsErrorReason.quotaExceeded,
        openQuotePos,
        quotaKind: JcsQuotaKind.maxOutputBytes,
        quotaLimit: maxOutputBytes,
      ),
    );
  }
  outputBytes += 2;

  var i = openQuotePos + 1;
  var chunkStart = i;
  StringBuffer? sb;

  while (i < actualEnd) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x22) {
      final String decoded;
      if (sb == null) {
        decoded = input.substring(openQuotePos + 1, i);
      } else {
        if (chunkStart < i) {
          sb.write(input.substring(chunkStart, i));
        }
        decoded = sb.toString();
      }
      return _StringScanResult.ok(decoded, i + 1, outputBytes);
    }

    if (cu < 0x20) {
      return _StringScanResult.err(
        JcsFailure.raw(
          JcsErrorReason.syntaxError,
          i,
          detail: 'Unescaped ASCII control character in JSON string',
        ),
      );
    }

    if (cu == 0x5C) {
      final escStart = i;
      final buffer = sb ??= StringBuffer();
      if (chunkStart < i) {
        buffer.write(input.substring(chunkStart, i));
      }
      i++;
      if (i >= actualEnd) {
        return _StringScanResult.err(
          JcsFailure.raw(
            JcsErrorReason.syntaxError,
            escStart,
            detail: 'Truncated backslash escape in JSON string',
          ),
        );
      }

      final esc = input.codeUnitAt(i);
      if (esc != 0x75) {
        final int decodedCu;
        switch (esc) {
          case 0x22:
            decodedCu = 0x22;
          case 0x5C:
            decodedCu = 0x5C;
          case 0x2F:
            decodedCu = 0x2F;
          case 0x62:
            decodedCu = 0x08;
          case 0x66:
            decodedCu = 0x0C;
          case 0x6E:
            decodedCu = 0x0A;
          case 0x72:
            decodedCu = 0x0D;
          case 0x74:
            decodedCu = 0x09;
          default:
            return _StringScanResult.err(
              JcsFailure.raw(
                JcsErrorReason.syntaxError,
                escStart,
                detail: 'Invalid backslash escape in JSON string',
              ),
            );
        }
        final cost = canonicalScalarUtf8ByteLength(decodedCu);
        if (maxOutputBytes != null && outputBytes + cost > maxOutputBytes) {
          return _StringScanResult.err(
            JcsFailure.raw(
              JcsErrorReason.quotaExceeded,
              openQuotePos,
              quotaKind: JcsQuotaKind.maxOutputBytes,
              quotaLimit: maxOutputBytes,
            ),
          );
        }
        outputBytes += cost;
        buffer.writeCharCode(decodedCu);
        i++;
        chunkStart = i;
        continue;
      }

      // `\uXXXX` escape:
      final hexVal = _parseHex4(input, i + 1, actualEnd);
      if (hexVal < 0) {
        return _StringScanResult.err(
          JcsFailure.raw(
            JcsErrorReason.syntaxError,
            escStart,
            detail: 'Invalid \\uXXXX hexadecimal escape in JSON string',
          ),
        );
      }
      i += 5;

      if (isLowSurrogate(hexVal)) {
        return _StringScanResult.err(
          JcsFailure.raw(JcsErrorReason.loneSurrogate, escStart),
        );
      }

      if (isHighSurrogate(hexVal)) {
        if (i >= actualEnd || input.codeUnitAt(i) != 0x5C) {
          return _StringScanResult.err(
            JcsFailure.raw(JcsErrorReason.loneSurrogate, escStart),
          );
        }
        final secondEscStart = i;
        if (i + 1 >= actualEnd) {
          return _StringScanResult.err(
            JcsFailure.raw(
              JcsErrorReason.syntaxError,
              secondEscStart,
              detail: 'Truncated backslash escape in JSON string',
            ),
          );
        }
        final secondEsc = input.codeUnitAt(i + 1);
        if (secondEsc != 0x75) {
          if (_isSingleCharJsonEscape(secondEsc)) {
            return _StringScanResult.err(
              JcsFailure.raw(JcsErrorReason.loneSurrogate, escStart),
            );
          }
          return _StringScanResult.err(
            JcsFailure.raw(
              JcsErrorReason.syntaxError,
              secondEscStart,
              detail: 'Invalid backslash escape in JSON string',
            ),
          );
        }
        final lowHex = _parseHex4(input, i + 2, actualEnd);
        if (lowHex < 0) {
          return _StringScanResult.err(
            JcsFailure.raw(
              JcsErrorReason.syntaxError,
              secondEscStart,
              detail: 'Invalid \\uXXXX hexadecimal escape in JSON string',
            ),
          );
        }
        if (!isLowSurrogate(lowHex)) {
          return _StringScanResult.err(
            JcsFailure.raw(JcsErrorReason.loneSurrogate, escStart),
          );
        }
        i += 6;
        final scalar = combineSurrogatePair(hexVal, lowHex);
        if (!allowNoncharacters && isUnicodeNoncharacter(scalar)) {
          return _StringScanResult.err(
            JcsFailure.raw(JcsErrorReason.disallowedNoncharacter, escStart),
          );
        }
        if (maxOutputBytes != null && outputBytes + 4 > maxOutputBytes) {
          return _StringScanResult.err(
            JcsFailure.raw(
              JcsErrorReason.quotaExceeded,
              openQuotePos,
              quotaKind: JcsQuotaKind.maxOutputBytes,
              quotaLimit: maxOutputBytes,
            ),
          );
        }
        outputBytes += 4;
        buffer.writeCharCode(hexVal);
        buffer.writeCharCode(lowHex);
        chunkStart = i;
        continue;
      }

      if (!allowNoncharacters && isUnicodeNoncharacter(hexVal)) {
        return _StringScanResult.err(
          JcsFailure.raw(JcsErrorReason.disallowedNoncharacter, escStart),
        );
      }
      final cost = canonicalScalarUtf8ByteLength(hexVal);
      if (maxOutputBytes != null && outputBytes + cost > maxOutputBytes) {
        return _StringScanResult.err(
          JcsFailure.raw(
            JcsErrorReason.quotaExceeded,
            openQuotePos,
            quotaKind: JcsQuotaKind.maxOutputBytes,
            quotaLimit: maxOutputBytes,
          ),
        );
      }
      outputBytes += cost;
      buffer.writeCharCode(hexVal);
      chunkStart = i;
      continue;
    }

    if (cu < 0x80) {
      if (maxOutputBytes != null && outputBytes + 1 > maxOutputBytes) {
        return _StringScanResult.err(
          JcsFailure.raw(
            JcsErrorReason.quotaExceeded,
            openQuotePos,
            quotaKind: JcsQuotaKind.maxOutputBytes,
            quotaLimit: maxOutputBytes,
          ),
        );
      }
      outputBytes += 1;
      i++;
      continue;
    }

    if (isHighSurrogate(cu)) {
      if (i + 1 >= actualEnd || !isLowSurrogate(input.codeUnitAt(i + 1))) {
        return _StringScanResult.err(
          JcsFailure.raw(JcsErrorReason.loneSurrogate, i),
        );
      }
      final low = input.codeUnitAt(i + 1);
      if (!allowNoncharacters &&
          isUnicodeNoncharacter(combineSurrogatePair(cu, low))) {
        return _StringScanResult.err(
          JcsFailure.raw(JcsErrorReason.disallowedNoncharacter, i),
        );
      }
      if (maxOutputBytes != null && outputBytes + 4 > maxOutputBytes) {
        return _StringScanResult.err(
          JcsFailure.raw(
            JcsErrorReason.quotaExceeded,
            openQuotePos,
            quotaKind: JcsQuotaKind.maxOutputBytes,
            quotaLimit: maxOutputBytes,
          ),
        );
      }
      outputBytes += 4;
      i += 2;
      continue;
    }

    if (isLowSurrogate(cu)) {
      return _StringScanResult.err(
        JcsFailure.raw(JcsErrorReason.loneSurrogate, i),
      );
    }

    if (!allowNoncharacters && isUnicodeNoncharacter(cu)) {
      return _StringScanResult.err(
        JcsFailure.raw(JcsErrorReason.disallowedNoncharacter, i),
      );
    }
    final cost = cu <= 0x7FF ? 2 : 3;
    if (maxOutputBytes != null && outputBytes + cost > maxOutputBytes) {
      return _StringScanResult.err(
        JcsFailure.raw(
          JcsErrorReason.quotaExceeded,
          openQuotePos,
          quotaKind: JcsQuotaKind.maxOutputBytes,
          quotaLimit: maxOutputBytes,
        ),
      );
    }
    outputBytes += cost;
    i++;
  }

  return _StringScanResult.err(
    JcsFailure.raw(
      JcsErrorReason.syntaxError,
      actualEnd,
      detail: 'Unterminated JSON string literal',
    ),
  );
}

bool _isSingleCharJsonEscape(int cu) =>
    cu == 0x22 ||
    cu == 0x5C ||
    cu == 0x2F ||
    cu == 0x62 ||
    cu == 0x66 ||
    cu == 0x6E ||
    cu == 0x72 ||
    cu == 0x74;

int _parseHex4(String input, int start, int actualEnd) {
  if (start + 4 > actualEnd) {
    return -1;
  }
  var acc = 0;
  for (var k = 0; k < 4; k++) {
    final cu = input.codeUnitAt(start + k);
    int digit;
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

void _emitCanonicalTree(_JcsNode root, CanonicalWriter writer) {
  final emitStack = <_EmitFrame>[];

  void emitOrPush(_JcsNode node) {
    switch (node) {
      case _LiteralNode(:final token):
        writer.writeTrustedRaw(token);
      case _NumberNode(:final canonical):
        writer.writeTrustedRaw(canonical);
      case _StringNode(:final decoded):
        writer.writeTrustedQuotedString(decoded);
      case _ArrayNode(:final elements):
        writer.writeTrustedChar(0x5B);
        if (elements.isEmpty) {
          writer.writeTrustedChar(0x5D);
        } else {
          emitStack.add(_EmitArrayFrame(elements));
        }
      case _ObjectNode(:final members):
        writer.writeTrustedChar(0x7B);
        if (members.isEmpty) {
          writer.writeTrustedChar(0x7D);
        } else {
          emitStack.add(_EmitObjectFrame(members));
        }
    }
  }

  emitOrPush(root);
  while (emitStack.isNotEmpty) {
    final top = emitStack.last;
    if (top is _EmitArrayFrame) {
      final idx = top.nextIndex;
      if (idx >= top.elements.length) {
        writer.writeTrustedChar(0x5D);
        emitStack.removeLast();
        continue;
      }
      if (idx > 0) {
        writer.writeTrustedChar(0x2C);
      }
      top.nextIndex = idx + 1;
      emitOrPush(top.elements[idx]);
    } else if (top is _EmitObjectFrame) {
      final idx = top.nextIndex;
      if (idx >= top.members.length) {
        writer.writeTrustedChar(0x7D);
        emitStack.removeLast();
        continue;
      }
      if (idx > 0) {
        writer.writeTrustedChar(0x2C);
      }
      final member = top.members[idx];
      top.nextIndex = idx + 1;
      writer.writeTrustedQuotedString(member.$1);
      writer.writeTrustedChar(0x3A);
      emitOrPush(member.$2);
    }
  }
}
