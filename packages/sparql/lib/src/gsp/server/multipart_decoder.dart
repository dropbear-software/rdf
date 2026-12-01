import 'dart:convert';
import 'dart:typed_data';

import 'package:http_parser/http_parser.dart';
import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show Graph, InMemoryGraph, RdfVersionProfile;

import '../../media/content_negotiation.dart';
import '../../media/rdf_graph_media_codec.dart';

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
/// staged [Graph] using independent blank-node scopes per part.
///
/// Throws [GspHttpStatusException] with status `400` (malformed boundary,
/// framing, headers, `Content-Disposition`, UTF-8, RDF syntax, or `version=`
/// violation), `413` (`partCount > maxMultipartParts`), or `415` (unsupported
/// part `Content-Type` or unmatched `application/octet-stream`).
Graph decodeMultipartBytes({
  required Uint8List bytes,
  required String boundary,
  required List<RdfGraphMediaCodec> codecs,
  required int maxMultipartParts,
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

  final stagedGraph = InMemoryGraph();
  var partCount = 0;
  var pos = firstDelim.nextOffset;

  while (true) {
    partCount++;
    if (partCount > maxMultipartParts) {
      throw GspHttpStatusException(
        413,
        'Multipart upload exceeds maxMultipartParts ($maxMultipartParts).',
      );
    }

    // Parse `\r\n`-delimited ASCII part headers until blank `\r\n`.
    String? rawContentDisposition;
    String? rawContentType;
    int bodyStart;

    while (true) {
      final lineEnd = _scanHeaderLineCrlf(bytes, pos);
      if (lineEnd == pos) {
        bodyStart = lineEnd + 2;
        break;
      }
      final headerLine = String.fromCharCodes(bytes, pos, lineEnd);
      pos = lineEnd + 2;

      final colon = headerLine.indexOf(':');
      if (colon <= 0) {
        throw const GspHttpStatusException(
          400,
          'Malformed multipart part header line.',
        );
      }
      final rawName = headerLine.substring(0, colon);
      if (!_isValidHttpToken(rawName)) {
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

    final pinned = resolvedPart.pinnedVersion;
    if (pinned != null && pinned != RdfVersionProfile.rdf12) {
      final tempGraph = InMemoryGraph();
      try {
        resolvedPart.codec.decodeInto(partText, tempGraph, baseIri: baseIri);
      } on FormatException catch (e) {
        throw GspHttpStatusException(400, e.message);
      }
      if (tempGraph.minimumProfile.index > pinned.index) {
        throw GspHttpStatusException(
          400,
          'Multipart part requires RDF ${tempGraph.minimumProfile.label}, '
          'exceeding pinned version=${pinned.label}.',
        );
      }
      stagedGraph.addAll(tempGraph.triples);
    } else {
      try {
        resolvedPart.codec.decodeInto(partText, stagedGraph, baseIri: baseIri);
      } on FormatException catch (e) {
        throw GspHttpStatusException(400, e.message);
      }
    }

    if (nextDelim.isClosing) {
      break;
    }
    pos = nextDelim.nextOffset;
  }

  return stagedGraph;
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
    if (b >= 0x7F || (b < 0x20 && b != 0x09)) {
      throw const GspHttpStatusException(
        400,
        'Invalid control or non-ASCII byte in multipart header.',
      );
    }
  }
  throw const GspHttpStatusException(
    400,
    'Truncated multipart part headers (missing CRLF).',
  );
}

final class _ParsedDisposition {
  final String? name;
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
  if (dispType.isEmpty || dispType.contains('/')) {
    throw const GspHttpStatusException(
      400,
      'Invalid Content-Disposition type in multipart part.',
    );
  }

  // Check duplicate parameter names outside quotes before MediaType.parse.
  if (!_hasUniqueSemicolonParams(rawDisposition)) {
    throw const GspHttpStatusException(
      400,
      'Malformed or duplicate parameters in Content-Disposition.',
    );
  }

  final MediaType parsed;
  try {
    parsed = MediaType.parse('application/$rawDisposition');
  } on FormatException {
    throw const GspHttpStatusException(
      400,
      'Malformed Content-Disposition syntax in multipart part.',
    );
  }

  if (parsed.subtype != 'form-data') {
    throw const GspHttpStatusException(
      400,
      'Multipart Content-Disposition must be form-data.',
    );
  }

  return _ParsedDisposition(
    name: parsed.parameters['name'],
    filename: parsed.parameters['filename'],
  );
}

final class _ResolvedPartCodec {
  final RdfGraphMediaCodec codec;
  final RdfVersionProfile? pinnedVersion;

  const _ResolvedPartCodec({required this.codec, required this.pinnedVersion});
}

_ResolvedPartCodec _resolvePartCodec({
  required String? rawContentType,
  required String? filename,
  required String? name,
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

  final fallback = _matchCodecByExtension(filename ?? name, codecs);
  if (fallback == null) {
    throw const GspHttpStatusException(
      400,
      'Missing part Content-Type and no recognized RDF file extension on filename/name.',
    );
  }
  return _ResolvedPartCodec(codec: fallback, pinnedVersion: null);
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

bool _isValidHttpToken(String s) {
  if (s.isEmpty) {
    return false;
  }
  for (var i = 0; i < s.length; i++) {
    final cu = s.codeUnitAt(i);
    if (!_isTchar(cu)) {
      return false;
    }
  }
  return true;
}

bool _isTchar(int cu) {
  if ((cu >= 0x30 && cu <= 0x39) ||
      (cu >= 0x41 && cu <= 0x5A) ||
      (cu >= 0x61 && cu <= 0x7A)) {
    return true;
  }
  return switch (cu) {
    0x21 || // !
    0x23 || // #
    0x24 || // $
    0x25 || // %
    0x26 || // &
    0x27 || // '
    0x2A || // *
    0x2B || // +
    0x2D || // -
    0x2E || // .
    0x5E || // ^
    0x5F || // _
    0x60 || // `
    0x7C || // |
    0x7E => true, // ~
    _ => false,
  };
}
