import 'dart:convert';

import 'components.dart';
import 'validator.dart';

const String _hexDigits = '0123456789ABCDEF';

/// Converts a validated IRI or relative IRI reference [value] (with
/// [hasScheme]) to an ASCII RFC 3986 URI reference string per RFC 3987
/// Section 3.1 Step 2.
String convertIriToUriString(
  String value, {
  required bool hasScheme,
  String Function(String regName)? hostEncoder,
}) {
  // Fast path when the entire IRI reference is already ASCII:
  var allAscii = true;
  for (var i = 0; i < value.length; i++) {
    if (value.codeUnitAt(i) >= 0x80) {
      allAscii = false;
      break;
    }
  }
  if (allAscii) {
    return value;
  }

  final spans = parseInternalSpans(value, hasScheme: hasScheme);
  final buf = StringBuffer();

  if (spans.hasScheme) {
    buf
      ..write(value.substring(0, spans.schemeEnd))
      ..write(':');
  }

  if (spans.hasAuthority) {
    buf.write('//');
    if (spans.userInfoStart >= 0) {
      _writeUtf8PercentEncoded(
        buf,
        value,
        spans.userInfoStart,
        spans.userInfoEnd,
      );
      buf.write('@');
    }

    final hStart = spans.hostStart;
    final hEnd = spans.hostEnd;
    if (hStart < hEnd && value.codeUnitAt(hStart) == 0x5B) {
      // IP-literal is already ASCII.
      buf.write(value.substring(hStart, hEnd));
    } else if (_rangeHasNonAscii(value, hStart, hEnd)) {
      if (hostEncoder == null) {
        throw UnsupportedError(
          'Cannot convert non-ASCII IRI host to URI without an IDNA hostEncoder callback.',
        );
      }
      final rawHost = value.substring(hStart, hEnd);
      final encodedHost = hostEncoder(rawHost);
      if (!isValidAsciiRegName(encodedHost)) {
        throw FormatException(
          'hostEncoder returned a string that is not a valid ASCII reg-name',
          encodedHost,
        );
      }
      buf.write(encodedHost);
    } else {
      buf.write(value.substring(hStart, hEnd));
    }

    if (spans.portStart >= 0) {
      buf
        ..write(':')
        ..write(value.substring(spans.portStart, spans.portEnd));
    }
  }

  _writeUtf8PercentEncoded(buf, value, spans.pathStart, spans.pathEnd);

  if (spans.hasQuery) {
    buf.write('?');
    _writeUtf8PercentEncoded(buf, value, spans.queryStart, spans.queryEnd);
  }

  if (spans.hasFragment) {
    buf.write('#');
    _writeUtf8PercentEncoded(
      buf,
      value,
      spans.fragmentStart,
      spans.fragmentEnd,
    );
  }

  return buf.toString();
}

/// Converts a validated IRI or relative IRI reference [value] (with
/// [hasScheme]) to a `dart:core` [Uri], throwing [UnsupportedError] on
/// constructs rejected or misparsed by `dart:core` `Uri` (`IPvFuture`, RFC 6874
/// `%25` zone IDs, non-empty ports outside `0..65535`, and non-ASCII hosts
/// without [hostEncoder]).
Uri convertIriToDartUri(
  String value, {
  required bool hasScheme,
  String Function(String regName)? hostEncoder,
}) {
  final spans = parseInternalSpans(value, hasScheme: hasScheme);

  if (spans.hostStart >= 0 &&
      spans.hostStart < spans.hostEnd &&
      value.codeUnitAt(spans.hostStart) == 0x5B) {
    final firstInside = value.codeUnitAt(spans.hostStart + 1);
    if (firstInside == 0x76 || firstInside == 0x56) {
      throw UnsupportedError(
        'dart:core Uri does not support RFC 3986 IPvFuture host literals.',
      );
    }
    for (var i = spans.hostStart + 1; i < spans.hostEnd - 1; i++) {
      if (value.codeUnitAt(i) == 0x25) {
        throw UnsupportedError(
          'dart:core Uri does not support RFC 6874 IPv6 zone identifiers (%25).',
        );
      }
    }
  }

  if (spans.portStart >= 0 &&
      spans.portStart < spans.portEnd &&
      parseSafePortRange(value, spans.portStart, spans.portEnd) == null) {
    throw UnsupportedError(
      'dart:core Uri does not support port numbers outside 0..65535.',
    );
  }

  final uriString = convertIriToUriString(
    value,
    hasScheme: hasScheme,
    hostEncoder: hostEncoder,
  );
  return Uri.parse(uriString);
}

bool _rangeHasNonAscii(String s, int start, int end) {
  for (var i = start; i < end; i++) {
    if (s.codeUnitAt(i) >= 0x80) {
      return true;
    }
  }
  return false;
}

void _writeUtf8PercentEncoded(StringBuffer buf, String s, int start, int end) {
  var i = start;
  while (i < end) {
    final asciiRunStart = i;
    while (i < end && s.codeUnitAt(i) < 0x80) {
      i++;
    }
    if (i > asciiRunStart) {
      buf.write(s.substring(asciiRunStart, i));
    }
    if (i < end) {
      final nonAsciiStart = i;
      while (i < end && s.codeUnitAt(i) >= 0x80) {
        i++;
      }
      final utf8Bytes = utf8.encode(s.substring(nonAsciiStart, i));
      for (final byte in utf8Bytes) {
        buf
          ..writeCharCode(0x25) // %
          ..writeCharCode(_hexDigits.codeUnitAt(byte >> 4))
          ..writeCharCode(_hexDigits.codeUnitAt(byte & 0x0F));
      }
    }
  }
}
