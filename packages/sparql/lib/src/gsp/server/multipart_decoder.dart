import 'dart:convert';
import 'dart:typed_data';

import 'package:http_parser/http_parser.dart';
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show Graph, RdfVersionProfile;

import '../../http/server_framing_utils.dart' show formatRedactedRdfSyntaxError;
import '../../media/bounded_graph.dart';
import '../../media/content_negotiation.dart';
import '../../media/rdf_graph_media_codec.dart';
import '../../sparql_base_exception.dart' show isValidRfc9110Token;

/// Package-internal HTTP status exception thrown during server request
/// validation and `multipart/form-data` decoding (`400`, `413`, `415`).
final class GspHttpStatusException implements Exception {
  /// HTTP status code to return to the caller (`400`, `413`, or `415`).
  final int statusCode;

  /// Internal diagnostic detail describing the rejection reason.
  final String detail;

  /// Creates a [GspHttpStatusException].
  const GspHttpStatusException(this.statusCode, this.detail);

  @override
  String toString() => 'GspHttpStatusException($statusCode: $detail)';
}

/// Validates [boundary] against RFC 2046 §5.1.1 (`1..70` permitted ASCII
/// `bchars`, with final character `!= ' '`).
bool isValidRfc2046Boundary(String boundary) {
  if (boundary.isEmpty || boundary.length > 70) {
    return false;
  }
  if (boundary.codeUnitAt(boundary.length - 1) == 0x20) {
    return false;
  }
  for (var i = 0; i < boundary.length; i++) {
    if (!_isRfc2046Bchar(boundary.codeUnitAt(i))) {
      return false;
    }
  }
  return true;
}

bool _isRfc2046Bchar(int cu) {
  if ((cu >= 0x30 && cu <= 0x39) ||
      (cu >= 0x41 && cu <= 0x5A) ||
      (cu >= 0x61 && cu <= 0x7A)) {
    return true;
  }
  return switch (cu) {
    0x20 || // ' '
    0x27 || // "'"
    0x28 || // '('
    0x29 || // ')'
    0x2B || // '+'
    0x2C || // ','
    0x2D || // '-'
    0x2E || // '.'
    0x2F || // '/'
    0x3A || // ':'
    0x3D || // '='
    0x3F || // '?'
    0x5F => true, // '_'
    _ => false,
  };
}

/// Decodes a bounded RFC 7578 `multipart/form-data` payload [bytes] into a
/// staged [Graph] using independent blank-node scopes per part and a cumulative
/// [maxGraphTriples] distinct-triple bound.
///
/// Throws [GspHttpStatusException] with status `400` (malformed boundary,
/// framing, headers, `Content-Disposition`, UTF-8, RDF syntax, or `version=`
/// violation), `413` (`partCount > maxMultipartParts` or distinct triples
/// exceeding [maxGraphTriples]), or `415` (unsupported part `Content-Type` or
/// unmatched `application/octet-stream`).
Graph decodeMultipartBytes({
  required Uint8List bytes,
  required String boundary,
  required List<RdfGraphMediaCodec> codecs,
  required int maxMultipartParts,
  required int maxGraphTriples,
  required Iri baseIri,
}) {
  if (!isValidRfc2046Boundary(boundary)) {
    throw const GspHttpStatusException(
      400,
      'Invalid RFC 2046 multipart boundary parameter.',
    );
  }
  if (bytes.isEmpty) {
    throw const GspHttpStatusException(
      400,
      'Empty multipart/form-data payload.',
    );
  }

  // Build `--<boundary>` ASCII byte pattern.
  final dashBoundary = Uint8List(boundary.length + 2);
  dashBoundary[0] = 0x2D; // '-'
  dashBoundary[1] = 0x2D; // '-'
  for (var i = 0; i < boundary.length; i++) {
    dashBoundary[i + 2] = boundary.codeUnitAt(i);
  }

  // Locate initial `--boundary` at offset 0 or after an RFC 2046 preamble CRLF.
  final firstDelim = _findInitialDelimiter(bytes, dashBoundary);
  if (firstDelim == null) {
    throw const GspHttpStatusException(
      400,
      'Missing initial multipart boundary delimiter.',
    );
  }
  if (firstDelim.isClosing) {
    throw const GspHttpStatusException(
      400,
      'Multipart payload contained zero parts.',
    );
  }

  final stagedGraph = BoundedGraph(maxTriples: maxGraphTriples);
  var partCount = 0;
  var rdfPartCount = 0;
  var pos = firstDelim.nextOffset;

  while (true) {
    partCount++;
    if (partCount > maxMultipartParts) {
      throw GspHttpStatusException(
        413,
        'Multipart upload exceeds maxMultipartParts ($maxMultipartParts).',
      );
    }

    // Parse `\r\n`-delimited UTF-8 part headers until blank `\r\n`.
    String? rawContentDisposition;
    String? rawContentType;
    int bodyStart;

    while (true) {
      final lineEnd = _scanHeaderLineCrlf(bytes, pos);
      if (lineEnd == pos) {
        bodyStart = lineEnd + 2;
        break;
      }
      final String headerLine;
      try {
        headerLine = const Utf8Decoder(allowMalformed: false)
            .convert(Uint8List.sublistView(bytes, pos, lineEnd));
      } on FormatException {
        throw const GspHttpStatusException(
          400,
          'Invalid UTF-8 in multipart part header.',
        );
      }
      if (_containsC1Control(headerLine)) {
        throw const GspHttpStatusException(
          400,
          'Invalid control character in multipart header.',
        );
      }
      pos = lineEnd + 2;

      final colon = headerLine.indexOf(':');
      if (colon <= 0) {
        throw const GspHttpStatusException(
          400,
          'Malformed multipart part header line.',
        );
      }
      final rawName = headerLine.substring(0, colon);
      if (!isValidRfc9110Token(rawName)) {
        throw const GspHttpStatusException(
          400,
          'Invalid field-name in multipart part header.',
        );
      }
      final nameLower = rawName.toLowerCase();
      final fieldValue = headerLine.substring(colon + 1).trim();

      if (nameLower == 'content-disposition') {
        if (rawContentDisposition != null) {
          throw const GspHttpStatusException(
            400,
            'Duplicate Content-Disposition header in multipart part.',
          );
        }
        rawContentDisposition = fieldValue;
      } else if (nameLower == 'content-type') {
        if (rawContentType != null) {
          throw const GspHttpStatusException(
            400,
            'Duplicate Content-Type header in multipart part.',
          );
        }
        if (_containsNonAscii(fieldValue)) {
          throw const GspHttpStatusException(
            400,
            'Non-ASCII character in multipart Content-Type header.',
          );
        }
        rawContentType = fieldValue;
      }
    }

    // Locate `\r\n--boundary` terminating this part's body.
    final nextDelim = _findNextCrlfDelimiter(bytes, bodyStart, dashBoundary);
    if (nextDelim == null) {
      throw const GspHttpStatusException(
        400,
        'Unclosed multipart part (missing closing boundary delimiter).',
      );
    }

    final bodyEnd = nextDelim.bodyEnd;
    final disposition = _parseFormDataDisposition(rawContentDisposition);
    final resolvedPart = _resolvePartCodec(
      rawContentType: rawContentType,
      filename: disposition.filename,
      name: disposition.name,
      codecs: codecs,
    );

    if (resolvedPart != null) {
      rdfPartCount++;
      final partBytes = Uint8List.sublistView(bytes, bodyStart, bodyEnd);
      final String partText;
      try {
        partText = const Utf8Decoder(allowMalformed: false).convert(partBytes);
      } on FormatException catch (e) {
        throw GspHttpStatusException(
          400,
          'Invalid UTF-8 in multipart part: ${e.message}',
        );
      }

      stagedGraph.maxProfile = resolvedPart.pinnedVersion;
      try {
        resolvedPart.codec.decodeInto(partText, stagedGraph, baseIri: baseIri);
      } on GraphTripleQuotaExceededException {
        throw GspHttpStatusException(
          413,
          'Multipart upload exceeds maxGraphTriples ($maxGraphTriples).',
        );
      } on FormatException catch (e) {
        throw GspHttpStatusException(400, formatRedactedRdfSyntaxError(e));
      }
    }

    if (nextDelim.isClosing) {
      break;
    }
    pos = nextDelim.nextOffset;
  }

  if (rdfPartCount == 0) {
    throw const GspHttpStatusException(
      400,
      'Multipart form-data payload contained no RDF document parts.',
    );
  }

  return stagedGraph.takeInner();
}

final class _DelimiterMatch {
  final int bodyEnd;
  final int nextOffset;
  final bool isClosing;

  const _DelimiterMatch({
    required this.bodyEnd,
    required this.nextOffset,
    required this.isClosing,
  });
}

_DelimiterMatch? _findInitialDelimiter(
  Uint8List bytes,
  Uint8List dashBoundary,
) {
  final atZero = _tryMatchDashBoundaryAt(bytes, 0, dashBoundary, bodyEnd: 0);
  if (atZero != null) {
    return atZero;
  }
  return _findNextCrlfDelimiter(bytes, 0, dashBoundary);
}

_DelimiterMatch? _findNextCrlfDelimiter(
  Uint8List bytes,
  int searchStart,
  Uint8List dashBoundary,
) {
  final maxCrPos = bytes.length - 2 - dashBoundary.length;
  for (var i = searchStart; i <= maxCrPos; i++) {
    if (bytes[i] == 0x0D && bytes[i + 1] == 0x0A) {
      final match = _tryMatchDashBoundaryAt(
        bytes,
        i + 2,
        dashBoundary,
        bodyEnd: i,
      );
      if (match != null) {
        return match;
      }
    }
  }
  return null;
}

_DelimiterMatch? _tryMatchDashBoundaryAt(
  Uint8List bytes,
  int offset,
  Uint8List dashBoundary, {
  required int bodyEnd,
}) {
  if (offset + dashBoundary.length > bytes.length) {
    return null;
  }
  for (var j = 0; j < dashBoundary.length; j++) {
    if (bytes[offset + j] != dashBoundary[j]) {
      return null;
    }
  }

  var cursor = offset + dashBoundary.length;
  // Check for closing `--` suffix (`--boundary--[ \t]*(?:\r\n|$)`).
  if (cursor + 1 < bytes.length &&
      bytes[cursor] == 0x2D &&
      bytes[cursor + 1] == 0x2D) {
    cursor += 2;
    while (cursor < bytes.length &&
        (bytes[cursor] == 0x20 || bytes[cursor] == 0x09)) {
      cursor++;
    }
    if (cursor == bytes.length) {
      return _DelimiterMatch(
        bodyEnd: bodyEnd,
        nextOffset: cursor,
        isClosing: true,
      );
    }
    if (cursor + 1 < bytes.length &&
        bytes[cursor] == 0x0D &&
        bytes[cursor + 1] == 0x0A) {
      return _DelimiterMatch(
        bodyEnd: bodyEnd,
        nextOffset: cursor + 2,
        isClosing: true,
      );
    }
    return null;
  }

  // Opening/intermediate delimiter: `--boundary[ \t]*\r\n`.
  while (cursor < bytes.length &&
      (bytes[cursor] == 0x20 || bytes[cursor] == 0x09)) {
    cursor++;
  }
  if (cursor + 1 < bytes.length &&
      bytes[cursor] == 0x0D &&
      bytes[cursor + 1] == 0x0A) {
    return _DelimiterMatch(
      bodyEnd: bodyEnd,
      nextOffset: cursor + 2,
      isClosing: false,
    );
  }
  return null;
}

int _scanHeaderLineCrlf(Uint8List bytes, int start) {
  for (var i = start; i < bytes.length; i++) {
    final b = bytes[i];
    if (b == 0x0D) {
      if (i + 1 < bytes.length && bytes[i + 1] == 0x0A) {
        return i;
      }
      throw const GspHttpStatusException(
        400,
        'Bare CR without LF in multipart header.',
      );
    }
    if (b == 0x0A) {
      throw const GspHttpStatusException(
        400,
        'Bare LF without CR in multipart header.',
      );
    }
    if (b == 0x7F || (b < 0x20 && b != 0x09)) {
      throw const GspHttpStatusException(
        400,
        'Invalid control byte in multipart header.',
      );
    }
  }
  throw const GspHttpStatusException(
    400,
    'Truncated multipart part headers (missing CRLF).',
  );
}

bool _containsC1Control(String value) {
  for (var i = 0; i < value.length; i++) {
    final cu = value.codeUnitAt(i);
    if (cu >= 0x80 && cu <= 0x9F) {
      return true;
    }
  }
  return false;
}

bool _containsNonAscii(String value) {
  for (var i = 0; i < value.length; i++) {
    if (value.codeUnitAt(i) >= 0x80) {
      return true;
    }
  }
  return false;
}

bool _isHttpOws(int cu) => cu == 0x20 || cu == 0x09;

final class _ParsedDisposition {
  final String name;
  final String? filename;

  const _ParsedDisposition({required this.name, required this.filename});
}

_ParsedDisposition _parseFormDataDisposition(String? rawDisposition) {
  if (rawDisposition == null || rawDisposition.isEmpty) {
    throw const GspHttpStatusException(
      400,
      'Missing Content-Disposition header in multipart part.',
    );
  }

  final semi = rawDisposition.indexOf(';');
  final dispType =
      (semi < 0 ? rawDisposition : rawDisposition.substring(0, semi)).trim();
  if (!isValidRfc9110Token(dispType)) {
    throw const GspHttpStatusException(
      400,
      'Invalid Content-Disposition type in multipart part.',
    );
  }
  if (dispType.toLowerCase() != 'form-data') {
    throw const GspHttpStatusException(
      400,
      'Multipart Content-Disposition must be form-data.',
    );
  }

  final params = <String, String>{};
  if (semi >= 0) {
    var cursor = semi + 1;
    final len = rawDisposition.length;
    while (true) {
      while (cursor < len && _isHttpOws(rawDisposition.codeUnitAt(cursor))) {
        cursor++;
      }
      if (cursor >= len) {
        throw const GspHttpStatusException(
          400,
          'Malformed trailing semicolon in Content-Disposition.',
        );
      }

      // Scan `<attr>=<val>`.
      final eq = rawDisposition.indexOf('=', cursor);
      if (eq < 0) {
        throw const GspHttpStatusException(
          400,
          'Malformed parameter in Content-Disposition.',
        );
      }
      final attr = rawDisposition.substring(cursor, eq).trim();
      if (!isValidRfc9110Token(attr)) {
        throw const GspHttpStatusException(
          400,
          'Invalid parameter name in Content-Disposition.',
        );
      }
      final attrLower = attr.toLowerCase();
      if (params.containsKey(attrLower)) {
        throw const GspHttpStatusException(
          400,
          'Malformed or duplicate parameters in Content-Disposition.',
        );
      }

      cursor = eq + 1;
      while (cursor < len && _isHttpOws(rawDisposition.codeUnitAt(cursor))) {
        cursor++;
      }
      if (cursor >= len) {
        throw const GspHttpStatusException(
          400,
          'Missing parameter value in Content-Disposition.',
        );
      }

      final String value;
      if (rawDisposition.codeUnitAt(cursor) == 0x22) {
        // Quoted-string parameter value (RFC 7578 §5.1.2 permits UTF-8).
        cursor++;
        final buf = StringBuffer();
        var closed = false;
        while (cursor < len) {
          final cu = rawDisposition.codeUnitAt(cursor);
          if (cu == 0x5C) {
            if (cursor + 1 >= len) {
              throw const GspHttpStatusException(
                400,
                'Malformed escape in Content-Disposition parameter.',
              );
            }
            buf.writeCharCode(rawDisposition.codeUnitAt(cursor + 1));
            cursor += 2;
            continue;
          }
          if (cu == 0x22) {
            cursor++;
            closed = true;
            break;
          }
          buf.writeCharCode(cu);
          cursor++;
        }
        if (!closed) {
          throw const GspHttpStatusException(
            400,
            'Unclosed quoted string in Content-Disposition.',
          );
        }
        value = buf.toString();
        while (cursor < len && _isHttpOws(rawDisposition.codeUnitAt(cursor))) {
          cursor++;
        }
      } else {
        final nextSemi = rawDisposition.indexOf(';', cursor);
        final rawTokenEnd = nextSemi < 0 ? len : nextSemi;
        final token = rawDisposition.substring(cursor, rawTokenEnd).trim();
        if (!isValidRfc9110Token(token)) {
          throw const GspHttpStatusException(
            400,
            'Invalid unquoted parameter value in Content-Disposition.',
          );
        }
        value = token;
        cursor = rawTokenEnd;
      }

      params[attrLower] = value;

      if (cursor >= len) {
        break;
      }
      if (rawDisposition.codeUnitAt(cursor) != 0x3B) {
        throw const GspHttpStatusException(
          400,
          'Malformed Content-Disposition parameter separator.',
        );
      }
      cursor++;
    }
  }

  final name = params['name'];
  if (name == null) {
    throw const GspHttpStatusException(
      400,
      'Missing required name parameter in multipart Content-Disposition.',
    );
  }

  return _ParsedDisposition(name: name, filename: params['filename']);
}

final class _ResolvedPartCodec {
  final RdfGraphMediaCodec codec;
  final RdfVersionProfile? pinnedVersion;

  const _ResolvedPartCodec({required this.codec, required this.pinnedVersion});
}

_ResolvedPartCodec? _resolvePartCodec({
  required String? rawContentType,
  required String? filename,
  required String name,
  required List<RdfGraphMediaCodec> codecs,
}) {
  if (rawContentType != null && rawContentType.isNotEmpty) {
    if (!_hasUniqueSemicolonParams(rawContentType)) {
      throw const GspHttpStatusException(
        400,
        'Malformed or duplicate parameters in part Content-Type.',
      );
    }
    final MediaType mt;
    try {
      mt = MediaType.parse(rawContentType);
    } on FormatException {
      throw const GspHttpStatusException(
        400,
        'Malformed Content-Type header in multipart part.',
      );
    }

    if (mt.mimeType == 'application/octet-stream') {
      final charset = mt.parameters['charset'];
      if (charset != null && charset.toLowerCase() != 'utf-8') {
        throw const GspHttpStatusException(
          415,
          'Unsupported charset on application/octet-stream part.',
        );
      }
      RdfVersionProfile? pinnedVersion;
      final rawVersion = mt.parameters['version'];
      if (rawVersion != null) {
        pinnedVersion = tryParseRdfVersionLabel(rawVersion);
        if (pinnedVersion == null) {
          throw const GspHttpStatusException(
            415,
            'Unsupported RDF version parameter on multipart part.',
          );
        }
      }
      final fallback = _matchCodecByExtension(filename ?? name, codecs);
      if (fallback == null) {
        throw const GspHttpStatusException(
          415,
          'Cannot infer RDF media type for application/octet-stream part.',
        );
      }
      return _ResolvedPartCodec(codec: fallback, pinnedVersion: pinnedVersion);
    }

    return switch (resolveInboundContentType(rawContentType, codecs)) {
      ContentTypeMatched(:final codec, :final pinnedVersion) =>
        _ResolvedPartCodec(codec: codec, pinnedVersion: pinnedVersion),
      ContentTypeMalformed(:final detail) => throw GspHttpStatusException(
        400,
        detail,
      ),
      ContentTypeMissing() ||
      ContentTypeMultipart() ||
      ContentTypeUnsupported() => throw const GspHttpStatusException(
        415,
        'Unsupported Content-Type in multipart part.',
      ),
    };
  }

  if (filename != null) {
    final fallback = _matchCodecByExtension(filename, codecs);
    if (fallback == null) {
      throw const GspHttpStatusException(
        400,
        'Missing part Content-Type and no recognized RDF file extension on filename.',
      );
    }
    return _ResolvedPartCodec(codec: fallback, pinnedVersion: null);
  }

  final byName = _matchCodecByExtension(name, codecs);
  if (byName != null) {
    return _ResolvedPartCodec(codec: byName, pinnedVersion: null);
  }
  return null;
}

RdfGraphMediaCodec? _matchCodecByExtension(
  String? candidateName,
  List<RdfGraphMediaCodec> codecs,
) {
  if (candidateName == null || candidateName.isEmpty) {
    return null;
  }
  final lower = candidateName.toLowerCase();
  for (final codec in codecs) {
    for (final ext in codec.fileExtensions) {
      if (lower.endsWith(ext)) {
        return codec;
      }
    }
  }
  return null;
}

bool _hasUniqueSemicolonParams(String input) {
  final seen = <String>{};
  var inQuotes = false;
  var segStart = 0;
  var segIndex = 0;
  for (var i = 0; i <= input.length; i++) {
    final atEnd = i == input.length;
    final cu = atEnd ? 0x3B : input.codeUnitAt(i);
    if (!atEnd && inQuotes) {
      if (cu == 0x5C) {
        if (i + 1 >= input.length) {
          return false;
        }
        i++;
        continue;
      }
      if (cu == 0x22) {
        inQuotes = false;
      }
      continue;
    }
    if (!atEnd && cu == 0x22) {
      inQuotes = true;
      continue;
    }
    if (cu == 0x3B) {
      if (segIndex > 0) {
        final rawParam = input.substring(segStart, i).trim();
        final eq = rawParam.indexOf('=');
        if (eq <= 0) {
          return false;
        }
        final attrLower = rawParam.substring(0, eq).trim().toLowerCase();
        if (!seen.add(attrLower)) {
          return false;
        }
      }
      segStart = i + 1;
      segIndex++;
    }
  }
  return !inQuotes;
}
