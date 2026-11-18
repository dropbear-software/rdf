import '../char_table.dart';
import '../datatype.dart';
import '../diagnostics.dart';
import '../value_key.dart';

/// Lexical restriction flavor for `String`-backed XSD 1.1 datatypes.
enum XsdStringKind {
  /// `xsd:string` or `xsd:anyURI`: XML 1.1 `[2] Char*`.
  xmlChar,

  /// `xsd:normalizedString`: XML 1.1 `Char*` without `#x9`, `#xA`, `#xD`.
  normalizedString,

  /// `xsd:token`: `normalizedString` without leading/trailing `#x20` or
  /// `#x20#x20`.
  token,

  /// `xsd:language`: `[a-zA-Z]{1,8}(-[a-zA-Z0-9]{1,8})*`.
  language,

  /// `xsd:NMTOKEN`: XML 1.1 `NameChar+`.
  nmToken,

  /// `xsd:Name`: XML 1.1 `NameStartChar NameChar*`.
  name,

  /// `xsd:NCName`: XML 1.1 `Name` without `':'`.
  ncName,
}

/// Codec and descriptor for all 7 `xsd:string`-family datatypes and
/// `xsd:anyURI`.
///
/// Note on JavaScript (`dart2js` / V8): Decoding slices out of multi-megabyte
/// document buffers via `decode(buffer, start, end)` calls
/// `buffer.substring(start, end)`, which on V8 may allocate a `SlicedString`
/// retaining the parent `buffer`. Downstream graph pools retaining decoded
/// strings beyond the source buffer's lifetime should materialize detached
/// string copies.
final class XsdStringDatatype extends BuiltinXsdDatatype<String> {
  /// Creates a `String`-backed XSD datatype descriptor.
  const XsdStringDatatype({
    required super.iri,
    required super.localName,
    required super.primitiveSpace,
    super.baseDatatype,
    super.setMetadata,
    required this.kind,
  });

  /// Lexical restriction rule enforced by this descriptor.
  final XsdStringKind kind;

  @override
  bool isValidValue(Object? value) =>
      value is String && _validateRange(value, 0, value.length) == null;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    return _validateRange(input, start, resolvedEnd) == null;
  }

  @override
  String? tryDecode(String input, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, input.length);
    if (_validateRange(input, start, resolvedEnd) != null) {
      return null;
    }
    return (start == 0 && resolvedEnd == input.length)
        ? input
        : input.substring(start, resolvedEnd);
  }

  @override
  String decode(String encoded, [int start = 0, int? end]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, encoded.length);
    final err = _validateRange(encoded, start, resolvedEnd);
    if (err != null) {
      throw buildLexicalFormatException(
        datatypeLocalName: localName,
        reason: err.$2,
        input: encoded,
        start: start,
        end: resolvedEnd,
        failureOffset: err.$1,
      );
    }
    return (start == 0 && resolvedEnd == encoded.length)
        ? encoded
        : encoded.substring(start, resolvedEnd);
  }

  @override
  String encode(String input) {
    final err = _validateRange(input, 0, input.length);
    if (err != null) {
      throw buildLexicalFormatException(
        datatypeLocalName: localName,
        reason: err.$2,
        input: input,
        start: 0,
        end: input.length,
        failureOffset: err.$1,
      );
    }
    return input;
  }

  @override
  XsdValueKey valueKey(String value) {
    final err = _validateRange(value, 0, value.length);
    if (err != null) {
      throw buildLexicalFormatException(
        datatypeLocalName: localName,
        reason: err.$2,
        input: value,
        start: 0,
        end: value.length,
        failureOffset: err.$1,
      );
    }
    return createXsdValueKey(primitiveSpace, value);
  }

  (int, String)? _validateRange(String input, int start, int end) =>
      switch (kind) {
        XsdStringKind.xmlChar => _validateXmlChar(
          input,
          start,
          end,
          forbidTabCrLf: false,
          collapseSpaces: false,
        ),
        XsdStringKind.normalizedString => _validateXmlChar(
          input,
          start,
          end,
          forbidTabCrLf: true,
          collapseSpaces: false,
        ),
        XsdStringKind.token => _validateXmlChar(
          input,
          start,
          end,
          forbidTabCrLf: true,
          collapseSpaces: true,
        ),
        XsdStringKind.language => _validateLanguage(input, start, end),
        XsdStringKind.nmToken => _validateNameTokens(
          input,
          start,
          end,
          requireStartChar: false,
          forbidColon: false,
        ),
        XsdStringKind.name => _validateNameTokens(
          input,
          start,
          end,
          requireStartChar: true,
          forbidColon: false,
        ),
        XsdStringKind.ncName => _validateNameTokens(
          input,
          start,
          end,
          requireStartChar: true,
          forbidColon: true,
        ),
      };

  static (int, String)? _validateXmlChar(
    String input,
    int start,
    int end, {
    required bool forbidTabCrLf,
    required bool collapseSpaces,
  }) {
    if (collapseSpaces && start < end) {
      if (input.codeUnitAt(start) == 0x20) {
        return (start, 'leading space is not allowed in xsd:token');
      }
    }

    var prevWasSpace = false;
    var i = start;
    while (i < end) {
      final cu = input.codeUnitAt(i);
      if (forbidTabCrLf && (cu == 0x09 || cu == 0x0A || cu == 0x0D)) {
        return (i, 'CR, LF, and TAB are not allowed');
      }
      if (collapseSpaces) {
        if (cu == 0x20) {
          if (prevWasSpace) {
            return (i, 'contiguous spaces are not allowed in xsd:token');
          }
          prevWasSpace = true;
          i++;
          continue;
        }
        prevWasSpace = false;
      }

      if (isBmpXml11Char(cu)) {
        i++;
        continue;
      }
      if (isHighSurrogate(cu)) {
        if (i + 1 < end && isLowSurrogate(input.codeUnitAt(i + 1))) {
          i += 2;
          continue;
        }
        return (i, 'unpaired UTF-16 high surrogate');
      }
      if (isLowSurrogate(cu)) {
        return (i, 'unpaired UTF-16 low surrogate');
      }
      return (i, 'code point is outside XML 1.1 Char');
    }

    if (collapseSpaces && start < end && input.codeUnitAt(end - 1) == 0x20) {
      return (end - 1, 'trailing space is not allowed in xsd:token');
    }
    return null;
  }

  static (int, String)? _validateLanguage(String input, int start, int end) {
    if (start >= end) {
      return (start, 'empty xsd:language tag');
    }
    var i = start;
    var subLen = 0;
    var isFirstSubtag = true;

    while (i < end) {
      final cu = input.codeUnitAt(i);
      if (cu == 0x2D) {
        if (subLen == 0) {
          return (i, 'empty subtag in xsd:language');
        }
        isFirstSubtag = false;
        subLen = 0;
        i++;
        if (i >= end) {
          return (i - 1, 'trailing hyphen in xsd:language');
        }
        continue;
      }

      final validChar = isFirstSubtag ? isAsciiAlpha(cu) : isAsciiAlphaNum(cu);
      if (!validChar) {
        return (i, 'invalid character in xsd:language subtag');
      }
      subLen++;
      if (subLen > 8) {
        return (i, 'xsd:language subtag exceeds 8 characters');
      }
      i++;
    }
    return null;
  }

  static (int, String)? _validateNameTokens(
    String input,
    int start,
    int end, {
    required bool requireStartChar,
    required bool forbidColon,
  }) {
    if (start >= end) {
      return (start, 'empty XML Name token');
    }

    var i = start;
    var isFirst = true;
    while (i < end) {
      final cu = input.codeUnitAt(i);
      if (forbidColon && cu == 0x3A) {
        return (i, 'colon ":" is not allowed in xsd:NCName');
      }

      final int cp;
      final int step;
      if (isHighSurrogate(cu)) {
        if (i + 1 >= end || !isLowSurrogate(input.codeUnitAt(i + 1))) {
          return (i, 'unpaired UTF-16 high surrogate');
        }
        cp = combineSurrogates(cu, input.codeUnitAt(i + 1));
        step = 2;
      } else if (isLowSurrogate(cu)) {
        return (i, 'unpaired UTF-16 low surrogate');
      } else {
        cp = cu;
        step = 1;
      }

      final ok = (isFirst && requireStartChar)
          ? isXmlNameStartChar(cp)
          : isXmlNameChar(cp);
      if (!ok) {
        return (
          i,
          isFirst && requireStartChar
              ? 'invalid XML NameStartChar'
              : 'invalid XML NameChar',
        );
      }
      isFirst = false;
      i += step;
    }
    return null;
  }
}
