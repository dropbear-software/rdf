import 'package:http_parser/http_parser.dart';
import 'package:rdf_dart/rdf_dart.dart' show RdfVersionProfile;

import 'rdf_graph_media_codec.dart';

/// Result of resolving an inbound HTTP `Content-Type` header against a list of
/// registered [RdfGraphMediaCodec]s.
sealed class ContentTypeResolution {
  const ContentTypeResolution._();
}

/// No `Content-Type` header was provided (or it was whitespace-only).
final class ContentTypeMissing extends ContentTypeResolution {
  /// Creates a [ContentTypeMissing] result.
  const ContentTypeMissing() : super._();
}

/// `Content-Type` failed RFC 9110 media-type syntax or contained duplicate
/// parameter names (`400 Bad Request`).
final class ContentTypeMalformed extends ContentTypeResolution {
  /// Diagnostic description of the syntax failure.
  final String detail;

  /// Creates a [ContentTypeMalformed] result.
  const ContentTypeMalformed(this.detail) : super._();
}

/// `Content-Type` declared `multipart/form-data` with optional `boundary`
/// parameter.
final class ContentTypeMultipart extends ContentTypeResolution {
  /// Extracted `boundary` parameter value, or `null` if omitted.
  final String? boundary;

  /// Creates a [ContentTypeMultipart] result.
  const ContentTypeMultipart({required this.boundary}) : super._();
}

/// `Content-Type` had valid syntax, but its media type, `charset`, or `version`
/// parameter is unsupported (`415 Unsupported Media Type`).
final class ContentTypeUnsupported extends ContentTypeResolution {
  /// Diagnostic description of why the media type was rejected.
  final String detail;

  /// Lowercase `type/subtype` when `charset` and `version=` were valid and only
  /// the media type itself was unsupported, or `null` when rejected due to an
  /// unsupported `charset` or `version=` parameter.
  final String? mimeType;

  /// Creates a [ContentTypeUnsupported] result.
  const ContentTypeUnsupported(this.detail, {this.mimeType}) : super._();
}

/// `Content-Type` matched [codec] with optional RDF 1.2 [pinnedVersion].
final class ContentTypeMatched extends ContentTypeResolution {
  /// Matched [RdfGraphMediaCodec].
  final RdfGraphMediaCodec codec;

  /// Pinned RDF version profile when `version=` was present (`null` otherwise).
  final RdfVersionProfile? pinnedVersion;

  /// Creates a [ContentTypeMatched] result.
  const ContentTypeMatched({required this.codec, required this.pinnedVersion})
    : super._();
}

/// Result of validating an inbound HTTP `Content-Type` header for W3C SPARQL
/// 1.2 Query Results JSON (`application/sparql-results+json` or legacy
/// `application/json`).
sealed class JsonContentTypeResolution {
  const JsonContentTypeResolution._();
}

/// `Content-Type` matched `application/sparql-results+json` or legacy
/// `application/json` with valid UTF-8 `charset` and optional [version] label.
final class JsonContentTypeValid extends JsonContentTypeResolution {
  /// Validated `version=` media parameter when present (`null` if omitted).
  final RdfVersionProfile? version;

  /// Creates a [JsonContentTypeValid] result.
  const JsonContentTypeValid({this.version}) : super._();
}

/// `Content-Type` was missing, syntactically malformed, carried duplicate
/// parameters, or specified an unsupported `charset` or `version=` label.
final class JsonContentTypeInvalid extends JsonContentTypeResolution {
  /// Diagnostic reason describing the `Content-Type` validation failure.
  final String reason;

  /// Creates a [JsonContentTypeInvalid] result.
  const JsonContentTypeInvalid(this.reason) : super._();
}

/// `Content-Type` had valid RFC 9110 syntax and valid `charset`/`version=`
/// parameters, but its lowercase `type/subtype` ([mimeType]) was neither
/// `application/sparql-results+json` nor `application/json`.
final class JsonContentTypeOtherMime extends JsonContentTypeResolution {
  /// Parsed lowercase `type/subtype` (e.g., `'text/turtle'` or `'text/html'`).
  final String mimeType;

  /// Creates a [JsonContentTypeOtherMime] result.
  const JsonContentTypeOtherMime(this.mimeType) : super._();
}

/// Result of negotiating an outbound HTTP `Accept` header against a graph's
/// [RdfVersionProfile] and registered [RdfGraphMediaCodec]s.
sealed class AcceptResolution {
  const AcceptResolution._();
}

/// `Accept` failed RFC 9110 media-range or `q=` weight syntax (`400 Bad Request`).
final class AcceptMalformed extends AcceptResolution {
  /// Diagnostic description of the `Accept` syntax error.
  final String detail;

  /// Creates an [AcceptMalformed] result.
  const AcceptMalformed(this.detail) : super._();
}

/// `Accept` was syntactically valid, but no registered [RdfGraphMediaCodec]
/// satisfied the requested media ranges and RDF `version=` constraints
/// (`406 Not Acceptable`).
final class AcceptNotAcceptable extends AcceptResolution {
  /// Diagnostic description of why no codec matched.
  final String detail;

  /// Creates an [AcceptNotAcceptable] result.
  const AcceptNotAcceptable(this.detail) : super._();
}

/// `Accept` selected [codec] and formatted [contentTypeHeader].
final class AcceptMatched extends AcceptResolution {
  /// Selected outbound [RdfGraphMediaCodec].
  final RdfGraphMediaCodec codec;

  /// Formatted response `Content-Type` header value (`'$mime; charset=utf-8'`
  /// or `'$mime; charset=utf-8; version=$label'`).
  final String contentTypeHeader;

  /// Creates an [AcceptMatched] result.
  const AcceptMatched({required this.codec, required this.contentTypeHeader})
    : super._();
}

/// Maps a W3C RDF 1.2 `version=` media parameter string (`'1.1'`,
/// `'1.2-basic'`, or `'1.2'`) to [RdfVersionProfile], or `null` if unknown.
RdfVersionProfile? tryParseRdfVersionLabel(String label) => switch (label) {
  '1.1' => RdfVersionProfile.rdf11,
  '1.2-basic' => RdfVersionProfile.rdf12Basic,
  '1.2' => RdfVersionProfile.rdf12,
  _ => null,
};

/// Resolves an inbound HTTP `Content-Type` header against [codecs].
///
/// When [allowAdditionalMimeTypes] is `false` (used on generic `query()` where
/// `text/plain` may represent plain-text error messages rather than N-Triples),
/// only `codec.primaryMimeType` matches are accepted.
ContentTypeResolution resolveInboundContentType(
  String? headerValue,
  List<RdfGraphMediaCodec> codecs, {
  bool allowAdditionalMimeTypes = true,
}) {
  if (headerValue == null || headerValue.trim().isEmpty) {
    return const ContentTypeMissing();
  }
  final parsedOrError = _tryParseStrictContentType(headerValue);
  switch (parsedOrError) {
    case _ParsedContentTypeError(:final detail):
      return ContentTypeMalformed(detail);
    case _ParsedContentTypeOk(:final mediaType):
      final mime = mediaType.mimeType;
      if (mime == 'multipart/form-data') {
        final charset = mediaType.parameters['charset'];
        if (charset != null && charset.toLowerCase() != 'utf-8') {
          return ContentTypeUnsupported(
            'Unsupported multipart charset "$charset".',
          );
        }
        return ContentTypeMultipart(boundary: mediaType.parameters['boundary']);
      }

      final charset = mediaType.parameters['charset'];
      if (charset != null && charset.toLowerCase() != 'utf-8') {
        return ContentTypeUnsupported(
          'Unsupported charset "$charset" (only utf-8 is supported).',
        );
      }

      RdfVersionProfile? pinnedVersion;
      final rawVersion = mediaType.parameters['version'];
      if (rawVersion != null) {
        pinnedVersion = tryParseRdfVersionLabel(rawVersion);
        if (pinnedVersion == null) {
          return ContentTypeUnsupported(
            'Unsupported RDF version "$rawVersion".',
          );
        }
      }

      for (final codec in codecs) {
        if (codec.primaryMimeType == mime) {
          return ContentTypeMatched(codec: codec, pinnedVersion: pinnedVersion);
        }
      }
      if (allowAdditionalMimeTypes) {
        for (final codec in codecs) {
          if (codec.additionalMimeTypes.contains(mime)) {
            return ContentTypeMatched(
              codec: codec,
              pinnedVersion: pinnedVersion,
            );
          }
        }
      }

      return ContentTypeUnsupported(
        'Unsupported media type "$mime".',
        mimeType: mime,
      );
  }
}

/// Validates an inbound HTTP `Content-Type` header for W3C SPARQL 1.2 Query
/// Results JSON (`application/sparql-results+json` or legacy
/// `application/json`).
///
/// Enforces RFC 9110 syntax, duplicate-parameter detection, `charset` (`null`
/// or `utf-8`), and optional `version=` label syntax (`'1.1'`, `'1.2-basic'`,
/// `'1.2'`) **before** classifying non-JSON media types via
/// [JsonContentTypeOtherMime]. Note that `version=` on `.srj` validates
/// recognized label syntax only and does not scan decoded `.srj` rows.
JsonContentTypeResolution validateInboundJsonResultsContentType(
  String? headerValue,
) {
  if (headerValue == null || headerValue.trim().isEmpty) {
    return const JsonContentTypeInvalid(
      '200 OK response missing Content-Type header.',
    );
  }
  final parsedOrError = _tryParseStrictContentType(headerValue);
  switch (parsedOrError) {
    case _ParsedContentTypeError(:final detail):
      return JsonContentTypeInvalid(detail);
    case _ParsedContentTypeOk(:final mediaType):
      final charset = mediaType.parameters['charset'];
      if (charset != null && charset.toLowerCase() != 'utf-8') {
        return JsonContentTypeInvalid(
          'Unsupported charset "$charset" (only utf-8 is supported).',
        );
      }
      RdfVersionProfile? version;
      final rawVersion = mediaType.parameters['version'];
      if (rawVersion != null) {
        version = tryParseRdfVersionLabel(rawVersion);
        if (version == null) {
          return JsonContentTypeInvalid(
            'Unsupported RDF version "$rawVersion".',
          );
        }
      }
      final mime = mediaType.mimeType;
      if (mime == 'application/sparql-results+json' ||
          mime == 'application/json') {
        return JsonContentTypeValid(version: version);
      }
      return JsonContentTypeOtherMime(mime);
  }
}

sealed class _ParsedContentTypeResult {
  const _ParsedContentTypeResult();
}

final class _ParsedContentTypeOk extends _ParsedContentTypeResult {
  final MediaType mediaType;
  const _ParsedContentTypeOk(this.mediaType);
}

final class _ParsedContentTypeError extends _ParsedContentTypeResult {
  final String detail;
  const _ParsedContentTypeError(this.detail);
}

/// Parses [headerValue] as an RFC 9110 `media-type`, rejecting forbidden header
/// bytes, unclosed quotes, and duplicate parameter names (which
/// `MediaType.parse` would otherwise silently overwrite).
_ParsedContentTypeResult _tryParseStrictContentType(String headerValue) {
  if (_containsForbiddenHeaderChars(headerValue)) {
    return const _ParsedContentTypeError(
      'Content-Type contains invalid characters.',
    );
  }
  final semiParts = _splitOutsideQuotes(headerValue, 0x3B); // ';'
  if (semiParts == null) {
    return const _ParsedContentTypeError(
      'Unclosed quoted-string in Content-Type.',
    );
  }
  final MediaType mediaType;
  try {
    mediaType = MediaType.parse(headerValue);
  } on FormatException catch (e) {
    return _ParsedContentTypeError(e.message);
  }

  if (semiParts.length > 2) {
    final seenParams = <String>{};
    for (var i = 1; i < semiParts.length; i++) {
      final rawParam = semiParts[i].trim();
      final eq = rawParam.indexOf('=');
      if (eq <= 0) {
        return const _ParsedContentTypeError(
          'Malformed Content-Type parameter.',
        );
      }
      final nameLower = rawParam.substring(0, eq).trim().toLowerCase();
      if (!seenParams.add(nameLower)) {
        return _ParsedContentTypeError(
          'Duplicate Content-Type parameter "$nameLower".',
        );
      }
    }
  }
  return _ParsedContentTypeOk(mediaType);
}

/// Negotiates an outbound [RdfGraphMediaCodec] and response `Content-Type`
/// header for [acceptHeader] and [minimumProfile] per RFC 9110 §12.5.1 and
/// W3C SPARQL 1.2 GSP.
AcceptResolution negotiateOutboundCodec(
  String? acceptHeader,
  List<RdfGraphMediaCodec> codecs,
  RdfVersionProfile minimumProfile,
) {
  if (acceptHeader == null || acceptHeader.trim().isEmpty) {
    final codec = codecs.first;
    return AcceptMatched(
      codec: codec,
      contentTypeHeader: _formatOutboundContentType(
        codec.primaryMimeType,
        minimumProfile: minimumProfile,
        pinnedVersion: null,
      ),
    );
  }

  if (_containsForbiddenHeaderChars(acceptHeader)) {
    return const AcceptMalformed(
      'Accept header contains non-ASCII or control characters.',
    );
  }

  final rawRanges = _splitOutsideQuotes(acceptHeader, 0x2C); // ','
  if (rawRanges == null) {
    return const AcceptMalformed('Unclosed quoted-string in Accept header.');
  }

  final parsedRanges = <_ParsedAcceptRange>[];
  for (final rawRange in rawRanges) {
    final trimmedRange = rawRange.trim();
    if (trimmedRange.isEmpty) {
      return const AcceptMalformed('Empty media-range in Accept header.');
    }
    final range = _tryParseAcceptRange(trimmedRange);
    if (range == null) {
      return const AcceptMalformed('Invalid media-range syntax in Accept.');
    }
    parsedRanges.add(range);
  }

  RdfGraphMediaCodec? bestCodec;
  var bestQMillis = -1;
  var bestSpecificity = -1;
  RdfVersionProfile? bestPinnedVersion;

  for (var codecIndex = 0; codecIndex < codecs.length; codecIndex++) {
    final codec = codecs[codecIndex];
    final slash = codec.primaryMimeType.indexOf('/');
    final codecType = codec.primaryMimeType.substring(0, slash);
    final codecSubtype = codec.primaryMimeType.substring(slash + 1);

    var codecWinSpecificity = -1;
    var codecWinQMillis = -1;
    RdfVersionProfile? codecWinVersion;

    for (final range in parsedRanges) {
      if (!range.isCompatibleMediaRange) {
        continue;
      }
      final int baseSpec;
      if (range.type == '*' && range.subtype == '*') {
        baseSpec = 1;
      } else if (range.type == codecType && range.subtype == '*') {
        baseSpec = 2;
      } else if (range.type == codecType && range.subtype == codecSubtype) {
        baseSpec = 3;
      } else {
        continue;
      }

      if (range.pinnedVersion != null &&
          range.pinnedVersion!.index < minimumProfile.index) {
        continue;
      }

      final specificity = baseSpec * 4 + range.matchedParamCount;
      if (specificity > codecWinSpecificity ||
          (specificity == codecWinSpecificity &&
              range.qMillis > codecWinQMillis)) {
        codecWinSpecificity = specificity;
        codecWinQMillis = range.qMillis;
        codecWinVersion = range.pinnedVersion;
      }
    }

    if (codecWinSpecificity < 0 || codecWinQMillis <= 0) {
      continue;
    }

    if (codecWinQMillis > bestQMillis ||
        (codecWinQMillis == bestQMillis &&
            codecWinSpecificity > bestSpecificity)) {
      bestCodec = codec;
      bestQMillis = codecWinQMillis;
      bestSpecificity = codecWinSpecificity;
      bestPinnedVersion = codecWinVersion;
    }
  }

  if (bestCodec == null) {
    return const AcceptNotAcceptable(
      'No supported RDF media type matched the Accept header.',
    );
  }

  return AcceptMatched(
    codec: bestCodec,
    contentTypeHeader: _formatOutboundContentType(
      bestCodec.primaryMimeType,
      minimumProfile: minimumProfile,
      pinnedVersion: bestPinnedVersion,
    ),
  );
}

/// Formats an outbound `Accept` header from [codecs] (producing
/// `'text/turtle, application/n-triples;q=0.9'` for
/// [RdfGraphMediaCodec.defaultCodecs]).
String buildAcceptHeader(List<RdfGraphMediaCodec> codecs) {
  if (codecs.length == 1) {
    return codecs.first.primaryMimeType;
  }
  final buf = StringBuffer(codecs.first.primaryMimeType);
  for (var i = 1; i < codecs.length; i++) {
    final tenths = (10 - i).clamp(1, 9);
    buf.write(', ${codecs[i].primaryMimeType};q=0.$tenths');
  }
  return buf.toString();
}

String _formatOutboundContentType(
  String primaryMimeType, {
  required RdfVersionProfile minimumProfile,
  required RdfVersionProfile? pinnedVersion,
}) {
  final effectiveProfile =
      (pinnedVersion != null && pinnedVersion.index > minimumProfile.index)
      ? pinnedVersion
      : minimumProfile;
  final emitVersion =
      minimumProfile != RdfVersionProfile.rdf11 || pinnedVersion != null;
  return emitVersion
      ? '$primaryMimeType; charset=utf-8; version=${effectiveProfile.label}'
      : '$primaryMimeType; charset=utf-8';
}

final class _ParsedAcceptRange {
  final String type;
  final String subtype;
  final int qMillis;
  final int matchedParamCount;
  final RdfVersionProfile? pinnedVersion;
  final bool isCompatibleMediaRange;

  const _ParsedAcceptRange({
    required this.type,
    required this.subtype,
    required this.qMillis,
    required this.matchedParamCount,
    required this.pinnedVersion,
    required this.isCompatibleMediaRange,
  });
}

_ParsedAcceptRange? _tryParseAcceptRange(String rawRange) {
  final semiParts = _splitOutsideQuotes(rawRange, 0x3B); // ';'
  if (semiParts == null || semiParts.isEmpty) {
    return null;
  }

  final typePart = semiParts.first.trim();
  if (typePart.isEmpty) {
    return null;
  }
  final MediaType baseMt;
  try {
    baseMt = MediaType.parse(typePart);
  } on FormatException {
    return null;
  }
  if (baseMt.parameters.isNotEmpty) {
    return null;
  }
  if (baseMt.type == '*' && baseMt.subtype != '*') {
    return null;
  }

  var seenQ = false;
  var qMillis = 1000;
  var isCompatible = true;
  var matchedParamCount = 0;
  RdfVersionProfile? pinnedVersion;
  final seenMediaParams = <String>{};

  for (var i = 1; i < semiParts.length; i++) {
    final paramRaw = semiParts[i].trim();
    if (paramRaw.isEmpty) {
      return null;
    }

    if (!seenQ) {
      final eq = paramRaw.indexOf('=');
      if (eq <= 0) {
        return null;
      }
      final rawName = paramRaw.substring(0, eq).trim();
      final nameLower = rawName.toLowerCase();
      final rawVal = paramRaw.substring(eq + 1).trim();

      if (nameLower == 'q') {
        // Validate `q` token name (`rawName == 'q' || rawName == 'Q'`) and
        // unquoted RFC 9110 `qvalue`.
        if (rawName != 'q' && rawName != 'Q') {
          return null;
        }
        final parsedQ = _tryParseQMillis(rawVal);
        if (parsedQ == null) {
          return null;
        }
        qMillis = parsedQ;
        seenQ = true;
        continue;
      }

      if (!seenMediaParams.add(nameLower)) {
        return null;
      }
      final MediaType paramMt;
      try {
        paramMt = MediaType.parse('x/y; $paramRaw');
      } on FormatException {
        return null;
      }
      if (paramMt.parameters.length != 1) {
        return null;
      }
      final val = paramMt.parameters.values.first;
      if (nameLower == 'charset') {
        if (val.toLowerCase() == 'utf-8') {
          matchedParamCount++;
        } else {
          isCompatible = false;
        }
      } else if (nameLower == 'version') {
        final parsedProfile = tryParseRdfVersionLabel(val);
        if (parsedProfile != null) {
          pinnedVersion = parsedProfile;
          matchedParamCount++;
        } else {
          isCompatible = false;
        }
      } else {
        // Unrecognized media parameter prior to `;q=` cannot match our codecs.
        isCompatible = false;
      }
    } else {
      // RFC 9110 `accept-ext = OWS ";" OWS token [ "=" ( token / quoted-string ) ]`.
      final eq = paramRaw.indexOf('=');
      if (eq < 0) {
        if (paramRaw.toLowerCase() == 'q') {
          return null;
        }
        try {
          final extMt = MediaType.parse('x/y; $paramRaw=1');
          if (extMt.parameters.length != 1) {
            return null;
          }
        } on FormatException {
          return null;
        }
      } else {
        if (eq == 0) {
          return null;
        }
        final extNameLower = paramRaw.substring(0, eq).trim().toLowerCase();
        if (extNameLower == 'q') {
          return null;
        }
        try {
          final extMt = MediaType.parse('x/y; $paramRaw');
          if (extMt.parameters.length != 1) {
            return null;
          }
        } on FormatException {
          return null;
        }
      }
    }
  }

  return _ParsedAcceptRange(
    type: baseMt.type,
    subtype: baseMt.subtype,
    qMillis: qMillis,
    matchedParamCount: matchedParamCount,
    pinnedVersion: pinnedVersion,
    isCompatibleMediaRange: isCompatible,
  );
}

int? _tryParseQMillis(String rawVal) {
  if (rawVal.isEmpty) {
    return null;
  }
  final first = rawVal.codeUnitAt(0);
  if (first == 0x30) {
    // '0' [ '.' 0*3DIGIT ]
    if (rawVal.length == 1) {
      return 0;
    }
    if (rawVal.codeUnitAt(1) != 0x2E || rawVal.length > 5) {
      return null;
    }
    var acc = 0;
    var scale = 100;
    for (var i = 2; i < rawVal.length; i++) {
      final cu = rawVal.codeUnitAt(i);
      if (cu < 0x30 || cu > 0x39) {
        return null;
      }
      acc += (cu - 0x30) * scale;
      scale ~/= 10;
    }
    return acc;
  }
  if (first == 0x31) {
    // '1' [ '.' 0*3('0') ]
    if (rawVal.length == 1) {
      return 1000;
    }
    if (rawVal.codeUnitAt(1) != 0x2E || rawVal.length > 5) {
      return null;
    }
    for (var i = 2; i < rawVal.length; i++) {
      if (rawVal.codeUnitAt(i) != 0x30) {
        return null;
      }
    }
    return 1000;
  }
  return null;
}

bool _containsForbiddenHeaderChars(String value) {
  for (var i = 0; i < value.length; i++) {
    final cu = value.codeUnitAt(i);
    // HTTP field-content allows HTAB (0x09), SP (0x20), and VCHAR (0x21..0x7E).
    if (cu >= 0x7F || (cu < 0x20 && cu != 0x09)) {
      return true;
    }
  }
  return false;
}

List<String>? _splitOutsideQuotes(String input, int delimiterCodeUnit) {
  final parts = <String>[];
  var start = 0;
  var inQuotes = false;
  var i = 0;
  while (i < input.length) {
    final cu = input.codeUnitAt(i);
    if (inQuotes) {
      if (cu == 0x5C) {
        // Backslash escape in quoted-string (`\"`, `\\`).
        if (i + 1 >= input.length) {
          return null;
        }
        i += 2;
        continue;
      }
      if (cu == 0x22) {
        inQuotes = false;
      }
      i++;
      continue;
    }
    if (cu == 0x22) {
      inQuotes = true;
      i++;
      continue;
    }
    if (cu == delimiterCodeUnit) {
      parts.add(input.substring(start, i));
      start = i + 1;
    }
    i++;
  }
  if (inQuotes) {
    return null;
  }
  parts.add(input.substring(start));
  return parts;
}
