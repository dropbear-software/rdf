import 'package:xsd/xsd.dart';

import '../diagnostics.dart';
import '../hash30.dart';

const int _kTagNull = 0x05a17001;
const int _kTagFalse = 0x05a17002;
const int _kTagTrue = 0x05a17003;
const int _kTagNumber = 0x05a17004;
const int _kTagString = 0x05a17005;
const int _kTagArray = 6;
const int _kTagObject = 7;

/// Precomputed `mix30(_kTagArray, 0)` for `const` [_kEmptyJsonArrayKey].
const int _kEmptyArrayHash = 0x0d5e2032;

/// Precomputed `mix30(_kTagObject, 0)` for `const` [_kEmptyJsonObjectKey].
const int _kEmptyObjectHash = 0x17d1b443;

const _JsonNullKey _kJsonNullKey = _JsonNullKey();
const _JsonBoolKey _kJsonFalseKey = _JsonBoolKey(false, _kTagFalse);
const _JsonBoolKey _kJsonTrueKey = _JsonBoolKey(true, _kTagTrue);
const _JsonArrayKey _kEmptyJsonArrayKey = _JsonArrayKey(
  <JsonValueKey>[],
  _kEmptyArrayHash,
);
const _JsonObjectKey _kEmptyJsonObjectKey = _JsonObjectKey(
  <String>[],
  <JsonValueKey>[],
  _kEmptyObjectHash,
);

/// Structural semantic value key for W3C RDF 1.2 `rdf:JSON` literals.
///
/// Represents decoded JSON values—including internal container elements
/// (`_JsonNumberKey`, `_JsonStringKey`, `_JsonNullKey`, `_JsonBoolKey`),
/// ordered arrays, and key-sorted objects—while [tryDecodeJsonSemanticValueKey]
/// projects top-level JSON numbers and XML-1.1-compatible JSON strings to
/// shared `package:xsd` [XsdValueKey] instances in `TermDict`.
///
/// Precomputes a deterministic 30-bit [hashCode] bottom-up during parsing and
/// evaluates [operator ==] iteratively on an explicit heap worklist in `O(1)`
/// Dart call-stack space regardless of container nesting depth.
sealed class JsonValueKey {
  final int _hash;

  const JsonValueKey._(this._hash);

  @override
  int get hashCode => _hash;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! JsonValueKey ||
        _hash != other._hash ||
        !_matchNodeHeader(this, other)) {
      return false;
    }
    if (this is! _JsonArrayKey && this is! _JsonObjectKey) {
      return true;
    }

    List<JsonValueKey>? worklist;
    var a = this;
    var b = other;
    while (true) {
      if (a is _JsonArrayKey) {
        final bArr = b as _JsonArrayKey;
        final aElems = a.elements;
        final bElems = bArr.elements;
        for (var i = 0; i < aElems.length; i++) {
          final ca = aElems[i];
          final cb = bElems[i];
          if (identical(ca, cb)) {
            continue;
          }
          if (ca._hash != cb._hash || !_matchNodeHeader(ca, cb)) {
            return false;
          }
          if (ca is _JsonArrayKey || ca is _JsonObjectKey) {
            (worklist ??= <JsonValueKey>[])
              ..add(ca)
              ..add(cb);
          }
        }
      } else {
        final aObj = a as _JsonObjectKey;
        final bObj = b as _JsonObjectKey;
        final aVals = aObj.values;
        final bVals = bObj.values;
        for (var i = 0; i < aVals.length; i++) {
          final ca = aVals[i];
          final cb = bVals[i];
          if (identical(ca, cb)) {
            continue;
          }
          if (ca._hash != cb._hash || !_matchNodeHeader(ca, cb)) {
            return false;
          }
          if (ca is _JsonArrayKey || ca is _JsonObjectKey) {
            (worklist ??= <JsonValueKey>[])
              ..add(ca)
              ..add(cb);
          }
        }
      }
      if (worklist == null || worklist.isEmpty) {
        return true;
      }
      b = worklist.removeLast();
      a = worklist.removeLast();
    }
  }
}

final class _JsonNullKey extends JsonValueKey {
  const _JsonNullKey() : super._(_kTagNull);
}

final class _JsonBoolKey extends JsonValueKey {
  final bool value;

  const _JsonBoolKey(this.value, int hash) : super._(hash);
}

final class _JsonNumberKey extends JsonValueKey {
  final XsdValueKey xsdKey;

  _JsonNumberKey(this.xsdKey) : super._(mix30(_kTagNumber, xsdKey.hashCode));
}

final class _JsonStringKey extends JsonValueKey {
  final String value;

  _JsonStringKey(this.value) : super._(mix30(_kTagString, hashString30(value)));
}

final class _JsonArrayKey extends JsonValueKey {
  final List<JsonValueKey> elements;

  const _JsonArrayKey(this.elements, int hash) : super._(hash);
}

final class _JsonObjectKey extends JsonValueKey {
  final List<String> sortedKeys;
  final List<JsonValueKey> values;

  const _JsonObjectKey(this.sortedKeys, this.values, int hash) : super._(hash);
}

/// Checks shallow type, scalar payload, or container header (`length` /
/// `sortedKeys`) equality for non-identical [a] and [b].
bool _matchNodeHeader(JsonValueKey a, JsonValueKey b) => switch (a) {
  // `_kJsonNullKey`, `_kJsonFalseKey`, and `_kJsonTrueKey` are exhaustive
  // singletons; any non-`identical` pair cannot match.
  _JsonNullKey() || _JsonBoolKey() => false,
  _JsonNumberKey(:final xsdKey) => b is _JsonNumberKey && xsdKey == b.xsdKey,
  _JsonStringKey(:final value) => b is _JsonStringKey && value == b.value,
  _JsonArrayKey(:final elements) =>
    b is _JsonArrayKey && elements.length == b.elements.length,
  _JsonObjectKey(:final sortedKeys) =>
    b is _JsonObjectKey && _sameStrings(sortedKeys, b.sortedKeys),
};

bool _sameStrings(List<String> a, List<String> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

enum _ParserState {
  expectValue,
  expectArrayFirstOrEnd,
  expectArrayCommaOrEnd,
  expectObjectKeyOrEnd,
  expectObjectKey,
  expectObjectColon,
  expectObjectCommaOrEnd,
  expectEof,
}

sealed class _ParseFrame {
  const _ParseFrame();
}

final class _ArrayFrame extends _ParseFrame {
  final List<JsonValueKey> elements = <JsonValueKey>[];
}

final class _ObjectFrame extends _ParseFrame {
  final List<String> keys = <String>[];
  final List<JsonValueKey> values = <JsonValueKey>[];
}

/// Validates [input] per RFC 8259 / RFC 7493 (I-JSON) and projects top-level
/// decoded values to canonical `TermDict` semantic value keys per W3C RDF 1.2
/// Concepts Appendix A.3 (`rdf:JSON`), or returns `null` if [input] is
/// ill-typed.
///
/// Maps top-level JSON numbers to `XsdDatatypes.double` ([XsdValueKey] in
/// [XsdPrimitiveSpace.double]) and top-level XML-1.1-compatible JSON strings to
/// `XsdDatatypes.string` ([XsdValueKey] in [XsdPrimitiveSpace.string]), while
/// preserving `U+0000`-bearing JSON strings, WHATWG `[INFRA]` booleans
/// (`true`, `false`), `null`, arrays, and objects as [JsonValueKey] instances.
Object? tryDecodeJsonSemanticValueKey(String input) {
  final key = tryDecodeJsonValueKey(input);
  return switch (key) {
    null => null,
    _JsonNumberKey(:final xsdKey) => xsdKey,
    _JsonStringKey(:final value) =>
      XsdDatatypes.string.tryDecodeValueKey(value) ?? key,
    _JsonNullKey() ||
    _JsonBoolKey() ||
    _JsonArrayKey() ||
    _JsonObjectKey() => key,
  };
}

/// Validates [input] against RFC 8259 constrained by RFC 7493 (I-JSON) and
/// decodes it into a canonical [JsonValueKey] per W3C RDF 1.2 Concepts
/// Appendix A.3 (`rdf:JSON`), or returns `null` if [input] is ill-typed.
///
/// Enforces:
/// * RFC 8259 grammar and whitespace (`0x20`, `0x09`, `0x0A`, `0x0D` only).
/// * RFC 7493 §2.1 rejection of unpaired UTF-16 surrogates and all 66 Unicode
///   noncharacters (`U+FDD0..U+FDEF` and `U+xFFFE` / `U+xFFFF` across planes
///   `0..16`, both raw and `\uXXXX`-escaped).
/// * RFC 7493 §2.3 rejection of duplicate object member names after escape
///   decoding via iterative `O(K log K)` bottom-up merge sort.
/// * IEEE 754 binary64 (`xsd:double`) number mapping via
///   `XsdDatatypes.double.tryDecodeValueKey` (`-0.0 != +0.0`,
///   round-ties-to-even, and `±INF` overflow).
/// * `O(1)` Dart call-stack execution via an explicit heap container stack.
JsonValueKey? tryDecodeJsonValueKey(String input) {
  final len = input.length;
  var pos = 0;
  var state = _ParserState.expectValue;
  List<_ParseFrame>? stack;
  JsonValueKey? rootValue;

  void deliverValue(JsonValueKey value) {
    if (stack == null || stack.isEmpty) {
      rootValue = value;
      state = _ParserState.expectEof;
      return;
    }
    final top = stack.last;
    if (top is _ArrayFrame) {
      top.elements.add(value);
      state = _ParserState.expectArrayCommaOrEnd;
    } else {
      final objFrame = top as _ObjectFrame;
      objFrame.values.add(value);
      state = _ParserState.expectObjectCommaOrEnd;
    }
  }

  while (true) {
    pos = _skipJsonWhitespace(input, pos, len);

    if (pos >= len) {
      return state == _ParserState.expectEof ? rootValue : null;
    }

    final cu = input.codeUnitAt(pos);

    switch (state) {
      case _ParserState.expectArrayFirstOrEnd:
        if (cu == 0x5D) {
          // ']' closing empty array.
          pos++;
          stack!.removeLast();
          deliverValue(_kEmptyJsonArrayKey);
          continue;
        }
        state = _ParserState.expectValue;
        continue;

      case _ParserState.expectArrayCommaOrEnd:
        if (cu == 0x2C) {
          // ',' followed by required value (`]` is rejected in `expectValue`).
          pos++;
          state = _ParserState.expectValue;
          continue;
        }
        if (cu == 0x5D) {
          // ']' closing non-empty array.
          pos++;
          final frame = stack!.removeLast() as _ArrayFrame;
          deliverValue(_closeArrayFrame(frame.elements));
          continue;
        }
        return null;

      case _ParserState.expectObjectKeyOrEnd:
        if (cu == 0x7D) {
          // '}' closing empty object.
          pos++;
          stack!.removeLast();
          deliverValue(_kEmptyJsonObjectKey);
          continue;
        }
        if (cu != 0x22) {
          return null;
        }
        final parsedKey = _parseJsonString(input, pos + 1, len);
        if (parsedKey == null) {
          return null;
        }
        (stack!.last as _ObjectFrame).keys.add(parsedKey.$1);
        pos = parsedKey.$2;
        state = _ParserState.expectObjectColon;
        continue;

      case _ParserState.expectObjectKey:
        if (cu != 0x22) {
          return null;
        }
        final parsedKey = _parseJsonString(input, pos + 1, len);
        if (parsedKey == null) {
          return null;
        }
        (stack!.last as _ObjectFrame).keys.add(parsedKey.$1);
        pos = parsedKey.$2;
        state = _ParserState.expectObjectColon;
        continue;

      case _ParserState.expectObjectColon:
        if (cu != 0x3A) {
          return null;
        }
        pos++;
        state = _ParserState.expectValue;
        continue;

      case _ParserState.expectObjectCommaOrEnd:
        if (cu == 0x2C) {
          // ',' transitions to `expectObjectKey`, rejecting trailing commas.
          pos++;
          state = _ParserState.expectObjectKey;
          continue;
        }
        if (cu == 0x7D) {
          // '}' closing non-empty object.
          pos++;
          final frame = stack!.removeLast() as _ObjectFrame;
          final closedObj = _closeObjectFrame(frame.keys, frame.values);
          if (closedObj == null) {
            return null;
          }
          deliverValue(closedObj);
          continue;
        }
        return null;

      case _ParserState.expectValue:
        switch (cu) {
          case 0x7B: // '{'
            pos++;
            (stack ??= <_ParseFrame>[]).add(_ObjectFrame());
            state = _ParserState.expectObjectKeyOrEnd;
          case 0x5B: // '['
            pos++;
            (stack ??= <_ParseFrame>[]).add(_ArrayFrame());
            state = _ParserState.expectArrayFirstOrEnd;
          case 0x22: // '"'
            final parsedStr = _parseJsonString(input, pos + 1, len);
            if (parsedStr == null) {
              return null;
            }
            pos = parsedStr.$2;
            deliverValue(_JsonStringKey(parsedStr.$1));
          case 0x6E: // 'n' -> 'null'
            if (pos + 4 <= len &&
                input.codeUnitAt(pos + 1) == 0x75 &&
                input.codeUnitAt(pos + 2) == 0x6C &&
                input.codeUnitAt(pos + 3) == 0x6C) {
              pos += 4;
              deliverValue(_kJsonNullKey);
            } else {
              return null;
            }
          case 0x74: // 't' -> 'true'
            if (pos + 4 <= len &&
                input.codeUnitAt(pos + 1) == 0x72 &&
                input.codeUnitAt(pos + 2) == 0x75 &&
                input.codeUnitAt(pos + 3) == 0x65) {
              pos += 4;
              deliverValue(_kJsonTrueKey);
            } else {
              return null;
            }
          case 0x66: // 'f' -> 'false'
            if (pos + 5 <= len &&
                input.codeUnitAt(pos + 1) == 0x61 &&
                input.codeUnitAt(pos + 2) == 0x6C &&
                input.codeUnitAt(pos + 3) == 0x73 &&
                input.codeUnitAt(pos + 4) == 0x65) {
              pos += 5;
              deliverValue(_kJsonFalseKey);
            } else {
              return null;
            }
          default:
            if (cu == 0x2D || _isAsciiDigit(cu)) {
              final numEnd = _scanJsonNumberEnd(input, pos, len);
              if (numEnd < 0) {
                return null;
              }
              final xsdKey = XsdDatatypes.double.tryDecodeValueKey(
                input,
                pos,
                numEnd,
              );
              if (xsdKey == null) {
                return null;
              }
              pos = numEnd;
              deliverValue(_JsonNumberKey(xsdKey));
            } else {
              return null;
            }
        }

      case _ParserState.expectEof:
        return null;
    }
  }
}

int _skipJsonWhitespace(String input, int pos, int len) {
  while (pos < len) {
    final cu = input.codeUnitAt(pos);
    if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D) {
      pos++;
    } else {
      break;
    }
  }
  return pos;
}

bool _isAsciiDigit(int cu) => cu >= 0x30 && cu <= 0x39;

/// Returns `true` when Unicode scalar or BMP code unit [cp] (`0..0x10FFFF`) is
/// one of the 66 Unicode noncharacters (`U+FDD0..U+FDEF` or `U+xFFFE` /
/// `U+xFFFF` across planes `0..16`).
bool _isUnicodeNoncharacter(int cp) =>
    (cp >= 0xFDD0 && cp <= 0xFDEF) || (cp & 0xFFFE) == 0xFFFE;

/// Scans a JSON string starting immediately after the opening `"` at [start],
/// returning `(decodedString, nextPosAfterClosingQuote)` or `null` if invalid.
(String, int)? _parseJsonString(String input, int start, int len) {
  var i = start;
  while (i < len) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x22) {
      return (input.substring(start, i), i + 1);
    }
    if (cu == 0x5C) {
      return _parseJsonStringEscaped(input, start, i, len);
    }
    if (cu <= 0x1F) {
      return null;
    }
    if (cu >= 0xD800) {
      if (cu <= 0xDBFF) {
        if (i + 1 >= len) {
          return null;
        }
        final low = input.codeUnitAt(i + 1);
        if (!isLowSurrogate(low)) {
          return null;
        }
        if (_isUnicodeNoncharacter(combineSurrogates(cu, low))) {
          return null;
        }
        i += 2;
        continue;
      }
      if (cu <= 0xDFFF || _isUnicodeNoncharacter(cu)) {
        return null;
      }
    }
    i++;
  }
  return null;
}

(String, int)? _parseJsonStringEscaped(
  String input,
  int start,
  int firstBackslash,
  int len,
) {
  final buf = StringBuffer();
  if (firstBackslash > start) {
    buf.write(input.substring(start, firstBackslash));
  }
  var i = firstBackslash;
  while (i < len) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x22) {
      return (buf.toString(), i + 1);
    }
    if (cu == 0x5C) {
      if (i + 1 >= len) {
        return null;
      }
      final esc = input.codeUnitAt(i + 1);
      switch (esc) {
        case 0x22: // '"'
        case 0x5C: // '\'
        case 0x2F: // '/'
          buf.writeCharCode(esc);
          i += 2;
        case 0x62: // 'b'
          buf.writeCharCode(0x08);
          i += 2;
        case 0x66: // 'f'
          buf.writeCharCode(0x0C);
          i += 2;
        case 0x6E: // 'n'
          buf.writeCharCode(0x0A);
          i += 2;
        case 0x72: // 'r'
          buf.writeCharCode(0x0D);
          i += 2;
        case 0x74: // 't'
          buf.writeCharCode(0x09);
          i += 2;
        case 0x75: // 'u'
          if (i + 6 > len) {
            return null;
          }
          final unit = _parseHex4(input, i + 2);
          if (unit < 0) {
            return null;
          }
          if (isHighSurrogate(unit)) {
            if (i + 12 > len ||
                input.codeUnitAt(i + 6) != 0x5C ||
                input.codeUnitAt(i + 7) != 0x75) {
              return null;
            }
            final low = _parseHex4(input, i + 8);
            if (low < 0 || !isLowSurrogate(low)) {
              return null;
            }
            if (_isUnicodeNoncharacter(combineSurrogates(unit, low))) {
              return null;
            }
            buf
              ..writeCharCode(unit)
              ..writeCharCode(low);
            i += 12;
          } else if (isLowSurrogate(unit) || _isUnicodeNoncharacter(unit)) {
            return null;
          } else {
            buf.writeCharCode(unit);
            i += 6;
          }
        default:
          return null;
      }
      continue;
    }
    if (cu <= 0x1F) {
      return null;
    }
    if (cu >= 0xD800) {
      if (cu <= 0xDBFF) {
        if (i + 1 >= len) {
          return null;
        }
        final low = input.codeUnitAt(i + 1);
        if (!isLowSurrogate(low)) {
          return null;
        }
        if (_isUnicodeNoncharacter(combineSurrogates(cu, low))) {
          return null;
        }
        buf
          ..writeCharCode(cu)
          ..writeCharCode(low);
        i += 2;
        continue;
      }
      if (cu <= 0xDFFF || _isUnicodeNoncharacter(cu)) {
        return null;
      }
    }
    buf.writeCharCode(cu);
    i++;
  }
  return null;
}

int _parseHex4(String input, int offset) {
  var result = 0;
  for (var j = 0; j < 4; j++) {
    final c = input.codeUnitAt(offset + j);
    final int digit;
    if (c >= 0x30 && c <= 0x39) {
      digit = c - 0x30;
    } else if (c >= 0x41 && c <= 0x46) {
      digit = c - 0x41 + 10;
    } else if (c >= 0x61 && c <= 0x66) {
      digit = c - 0x61 + 10;
    } else {
      return -1;
    }
    result = (result << 4) | digit;
  }
  return result;
}

/// Scans an RFC 8259 §6 number token starting at [start], returning the
/// exclusive end offset or `-1` if lexically invalid.
int _scanJsonNumberEnd(String input, int start, int len) {
  var i = start;
  if (input.codeUnitAt(i) == 0x2D) {
    i++;
    if (i >= len) {
      return -1;
    }
  }

  final firstInt = input.codeUnitAt(i);
  if (firstInt == 0x30) {
    i++;
    if (i < len && _isAsciiDigit(input.codeUnitAt(i))) {
      return -1;
    }
  } else if (firstInt >= 0x31 && firstInt <= 0x39) {
    i++;
    while (i < len && _isAsciiDigit(input.codeUnitAt(i))) {
      i++;
    }
  } else {
    return -1;
  }

  if (i < len && input.codeUnitAt(i) == 0x2E) {
    i++;
    if (i >= len || !_isAsciiDigit(input.codeUnitAt(i))) {
      return -1;
    }
    i++;
    while (i < len && _isAsciiDigit(input.codeUnitAt(i))) {
      i++;
    }
  }

  if (i < len) {
    final expChar = input.codeUnitAt(i);
    if (expChar == 0x65 || expChar == 0x45) {
      i++;
      if (i < len) {
        final sign = input.codeUnitAt(i);
        if (sign == 0x2B || sign == 0x2D) {
          i++;
        }
      }
      if (i >= len || !_isAsciiDigit(input.codeUnitAt(i))) {
        return -1;
      }
      i++;
      while (i < len && _isAsciiDigit(input.codeUnitAt(i))) {
        i++;
      }
    }
  }

  return i;
}

_JsonArrayKey _closeArrayFrame(List<JsonValueKey> elements) {
  final count = elements.length;
  var h = _kTagArray;
  for (var i = 0; i < count; i++) {
    h = mix30(h, elements[i]._hash);
  }
  h = mix30(h, count);
  return _JsonArrayKey(elements, h);
}

/// Canonicalizes a non-empty object's `(keys, values)` via iterative `O(K log K)`
/// bottom-up merge sort on UTF-16 code-unit order (`String.compareTo`),
/// rejecting duplicate decoded keys (`null`) and folding the 30-bit hash.
_JsonObjectKey? _closeObjectFrame(
  List<String> keys,
  List<JsonValueKey> values,
) {
  final count = keys.length;
  if (count == 1) {
    var h = _kTagObject;
    h = mix30(mix30(h, hashString30(keys[0])), values[0]._hash);
    h = mix30(h, 1);
    return _JsonObjectKey(keys, values, h);
  }

  var srcKeys = keys;
  var srcValues = values;
  var dstKeys = List<String>.filled(count, '');
  var dstValues = List<JsonValueKey>.filled(count, _kJsonNullKey);

  for (var width = 1; width < count; width += width) {
    final step = width + width;
    for (var left = 0; left < count; left += step) {
      final mid = left + width < count ? left + width : count;
      final right = left + step < count ? left + step : count;
      var p = left;
      var q = mid;
      var out = left;
      while (p < mid && q < right) {
        if (srcKeys[p].compareTo(srcKeys[q]) <= 0) {
          dstKeys[out] = srcKeys[p];
          dstValues[out] = srcValues[p];
          p++;
        } else {
          dstKeys[out] = srcKeys[q];
          dstValues[out] = srcValues[q];
          q++;
        }
        out++;
      }
      while (p < mid) {
        dstKeys[out] = srcKeys[p];
        dstValues[out] = srcValues[p];
        p++;
        out++;
      }
      while (q < right) {
        dstKeys[out] = srcKeys[q];
        dstValues[out] = srcValues[q];
        q++;
        out++;
      }
    }
    final tmpK = srcKeys;
    srcKeys = dstKeys;
    dstKeys = tmpK;
    final tmpV = srcValues;
    srcValues = dstValues;
    dstValues = tmpV;
  }

  var h = _kTagObject;
  h = mix30(mix30(h, hashString30(srcKeys[0])), srcValues[0]._hash);
  for (var i = 1; i < count; i++) {
    final k = srcKeys[i];
    if (k == srcKeys[i - 1]) {
      return null;
    }
    h = mix30(mix30(h, hashString30(k)), srcValues[i]._hash);
  }
  h = mix30(h, count);
  return _JsonObjectKey(srcKeys, srcValues, h);
}
