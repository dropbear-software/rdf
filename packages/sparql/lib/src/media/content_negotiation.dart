import 'package:http_parser/http_parser.dart';
import 'package:rdf_dart/rdf_dart.dart' show RdfVersionProfile;

import '../sparql_iri_utils.dart' show tryParseRdfVersionLabel;
import 'rdf_graph_media_codec.dart';

export '../sparql_iri_utils.dart' show tryParseRdfVersionLabel;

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

/// Result of negotiating an outbound HTTP `Accept` header for W3C SPARQL 1.2
/// Query Results JSON (`application/sparql-results+json` and explicit
/// `application/json` compatibility alias).
sealed class ResultsJsonAcceptResolution {
  const ResultsJsonAcceptResolution._();
}

/// `Accept` failed RFC 9110 media-range or `q=` weight syntax (`400 Bad Request`).
final class ResultsJsonAcceptMalformed extends ResultsJsonAcceptResolution {
  /// Diagnostic description of the `Accept` syntax error.
  final String detail;

  /// Creates a [ResultsJsonAcceptMalformed] result.
  const ResultsJsonAcceptMalformed(this.detail) : super._();
}

/// `Accept` was syntactically valid, but `.srj` could not satisfy the requested
/// media ranges and RDF `version=` constraints (`406 Not Acceptable`).
final class ResultsJsonAcceptNotAcceptable extends ResultsJsonAcceptResolution {
  /// Diagnostic description of why `.srj` was rejected.
  final String detail;

  /// Creates a [ResultsJsonAcceptNotAcceptable] result.
  const ResultsJsonAcceptNotAcceptable(this.detail) : super._();
}

/// `Accept` matched `.srj` and formatted [contentTypeHeader]
/// (`'application/sparql-results+json'` or
/// `'application/sparql-results+json; version=$label'`, omitting unregistered
/// `; charset=utf-8` per W3C SRJ §6 and RFC 6839 §3.1).
final class ResultsJsonAcceptMatched extends ResultsJsonAcceptResolution {
  /// Canonical outbound `.srj` `Content-Type` header value.
  final String contentTypeHeader;

  /// Creates a [ResultsJsonAcceptMatched] result.
  const ResultsJsonAcceptMatched(this.contentTypeHeader) : super._();
}

/// Result of resolving an inbound HTTP `Content-Type` header on a W3C SPARQL
/// 1.2 Protocol `POST` request (`application/x-www-form-urlencoded`,
/// `application/sparql-query`, or `application/sparql-update`).
sealed class ProtocolRequestContentType {
  const ProtocolRequestContentType._();
}

/// `Content-Type` was absent or whitespace-only (`415 Unsupported Media Type`).
final class ProtocolContentTypeMissing extends ProtocolRequestContentType {
  /// Creates a [ProtocolContentTypeMissing] result.
  const ProtocolContentTypeMissing() : super._();
}

/// `Content-Type` failed RFC 9110 media-type syntax or contained duplicate
/// parameter names (`400 Bad Request`).
final class ProtocolContentTypeMalformed extends ProtocolRequestContentType {
  /// Diagnostic description of the syntax error.
  final String detail;

  /// Creates a [ProtocolContentTypeMalformed] result.
  const ProtocolContentTypeMalformed(this.detail) : super._();
}

/// `Content-Type` had valid syntax, but its media type, `charset`, `version=`,
/// or unrecognized media parameter is unsupported (`415 Unsupported Media Type`).
final class ProtocolContentTypeUnsupported extends ProtocolRequestContentType {
  /// Diagnostic description of why the media type was rejected.
  final String detail;

  /// Creates a [ProtocolContentTypeUnsupported] result.
  const ProtocolContentTypeUnsupported(this.detail) : super._();
}

/// `Content-Type` matched `application/x-www-form-urlencoded` (with optional
/// `charset=utf-8` and no `version=` parameter).
final class ProtocolContentTypeFormUrlEncoded
    extends ProtocolRequestContentType {
  /// Creates a [ProtocolContentTypeFormUrlEncoded] result.
  const ProtocolContentTypeFormUrlEncoded() : super._();
}

/// `Content-Type` matched `application/sparql-query` with optional [version].
final class ProtocolContentTypeDirectQuery extends ProtocolRequestContentType {
  /// Validated `version=` media parameter when present (`null` otherwise).
  final RdfVersionProfile? version;

  /// Creates a [ProtocolContentTypeDirectQuery] result.
  const ProtocolContentTypeDirectQuery({this.version}) : super._();
}

/// `Content-Type` matched `application/sparql-update` with optional [version].
final class ProtocolContentTypeDirectUpdate extends ProtocolRequestContentType {
  /// Validated `version=` media parameter when present (`null` otherwise).
  final RdfVersionProfile? version;

  /// Creates a [ProtocolContentTypeDirectUpdate] result.
  const ProtocolContentTypeDirectUpdate({this.version}) : super._();
}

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

/// Resolves an inbound HTTP `Content-Type` header for a W3C SPARQL 1.2 Protocol
/// `POST` request (`§2.2.2`, `§2.2.3`, `§2.3.1`, `§2.3.2`).
ProtocolRequestContentType resolveProtocolRequestContentType(
  String? headerValue,
) {
  if (headerValue == null || headerValue.trim().isEmpty) {
    return const ProtocolContentTypeMissing();
  }
  final parsedOrError = _tryParseStrictContentType(headerValue);
  switch (parsedOrError) {
    case _ParsedContentTypeError(:final detail):
      return ProtocolContentTypeMalformed(detail);
    case _ParsedContentTypeOk(:final mediaType):
      final mime = mediaType.mimeType;
      if (mime != 'application/x-www-form-urlencoded' &&
          mime != 'application/sparql-query' &&
          mime != 'application/sparql-update') {
        return ProtocolContentTypeUnsupported(
          'Unsupported SPARQL Protocol Content-Type "$mime".',
        );
      }
      RdfVersionProfile? version;
      for (final entry in mediaType.parameters.entries) {
        final paramName = entry.key.toLowerCase();
        final paramValue = entry.value;
        if (paramName == 'charset') {
          if (paramValue.toLowerCase() != 'utf-8') {
            return ProtocolContentTypeUnsupported(
              'Unsupported charset "$paramValue" (only utf-8 is supported).',
            );
          }
        } else if (paramName == 'version') {
          if (mime == 'application/x-www-form-urlencoded') {
            return const ProtocolContentTypeUnsupported(
              'Parameter "version" is not supported on application/x-www-form-urlencoded.',
            );
          }
          final parsed = tryParseRdfVersionLabel(paramValue);
          if (parsed == null) {
            return ProtocolContentTypeUnsupported(
              'Unsupported RDF version "$paramValue".',
            );
          }
          version = parsed;
        } else {
          return ProtocolContentTypeUnsupported(
            'Unsupported Content-Type parameter "$paramName" on $mime.',
          );
        }
      }
      return switch (mime) {
        'application/x-www-form-urlencoded' =>
          const ProtocolContentTypeFormUrlEncoded(),
        'application/sparql-query' => ProtocolContentTypeDirectQuery(
          version: version,
        ),
        _ => ProtocolContentTypeDirectUpdate(version: version),
      };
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
/// header for [acceptHeader] and optional [minimumProfile] per RFC 9110
/// §12.5.1, W3C SPARQL 1.2 GSP, and W3C SPARQL 1.2 Protocol.
///
/// When [minimumProfile] is `null` (such as an unindexed `GraphStore.head`
/// existence probe), all [RdfVersionProfile] candidates are eligible and
/// `; version=<label>` is emitted only when the winning `Accept` range pinned
/// `version=`.
AcceptResolution negotiateOutboundCodec(
  String? acceptHeader,
  List<RdfGraphMediaCodec> codecs,
  RdfVersionProfile? minimumProfile,
) {
  final effectiveFloor = minimumProfile ?? RdfVersionProfile.rdf11;
  final hasAccept = acceptHeader != null && acceptHeader.trim().isNotEmpty;
  List<_ParsedAcceptRange>? parsedRanges;
  if (hasAccept) {
    final (ranges, errorDetail) = _parseAcceptRanges(acceptHeader);
    if (errorDetail != null) {
      return AcceptMalformed(errorDetail);
    }
    parsedRanges = ranges;
  }

  if (codecs.isEmpty) {
    return const AcceptNotAcceptable(
      'No supported RDF media type is configured.',
    );
  }

  if (parsedRanges == null) {
    final codec = codecs.first;
    return AcceptMatched(
      codec: codec,
      contentTypeHeader: _formatGraphContentType(
        codec.primaryMimeType,
        outputProfile: effectiveFloor,
        emitVersion: effectiveFloor != RdfVersionProfile.rdf11,
      ),
    );
  }

  RdfGraphMediaCodec? bestCodec;
  var bestQMillis = -1;
  var bestSpecificity = -1;
  var bestOutputProfile = effectiveFloor;
  var bestRangePinnedVersion = false;

  for (var codecIndex = 0; codecIndex < codecs.length; codecIndex++) {
    final codec = codecs[codecIndex];
    final slash = codec.primaryMimeType.indexOf('/');
    final codecType = codec.primaryMimeType.substring(0, slash);
    final codecSubtype = codec.primaryMimeType.substring(slash + 1);

    for (final candidateProfile in RdfVersionProfile.values) {
      if (candidateProfile.index < effectiveFloor.index) {
        continue;
      }
      final match = _scoreCandidateMediaProfile(
        parsedRanges,
        targetType: codecType,
        targetSubtype: codecSubtype,
        candidateProfile: candidateProfile,
        allowWildcards: true,
      );
      if (match == null || match.qMillis <= 0) {
        continue;
      }
      if (match.qMillis > bestQMillis ||
          (match.qMillis == bestQMillis &&
              match.specificity > bestSpecificity)) {
        bestCodec = codec;
        bestQMillis = match.qMillis;
        bestSpecificity = match.specificity;
        bestOutputProfile = candidateProfile;
        bestRangePinnedVersion = match.pinnedVersion;
      }
    }
  }

  if (bestCodec == null) {
    return const AcceptNotAcceptable(
      'No supported RDF media type matched the Accept header.',
    );
  }

  return AcceptMatched(
    codec: bestCodec,
    contentTypeHeader: _formatGraphContentType(
      bestCodec.primaryMimeType,
      outputProfile: bestOutputProfile,
      emitVersion:
          effectiveFloor != RdfVersionProfile.rdf11 || bestRangePinnedVersion,
    ),
  );
}

/// Negotiates an outbound `.srj` `Content-Type` header
/// (`application/sparql-results+json` or
/// `application/sparql-results+json; version=<label>`) for [acceptHeader] and
/// [minimumProfile] per RFC 9110 §12.5.1 and W3C SRJ §6.
ResultsJsonAcceptResolution negotiateResultsJsonAccept(
  String? acceptHeader,
  RdfVersionProfile minimumProfile,
) {
  if (acceptHeader == null || acceptHeader.trim().isEmpty) {
    return ResultsJsonAcceptMatched(
      _formatResultsJsonContentType(
        outputProfile: minimumProfile,
        emitVersion: minimumProfile != RdfVersionProfile.rdf11,
      ),
    );
  }

  final (parsedRanges, errorDetail) = _parseAcceptRanges(acceptHeader);
  if (errorDetail != null) {
    return ResultsJsonAcceptMalformed(errorDetail);
  }
  final ranges = parsedRanges!;

  var bestQMillis = -1;
  var bestSpecificity = -1;
  var bestOutputProfile = minimumProfile;
  var bestRangePinnedVersion = false;

  // 1. Evaluate canonical `application/sparql-results+json` first across
  // candidate profiles so canonical matches win ties over `application/json`.
  final canonicalMatches = <RdfVersionProfile, _CandidateScore?>{};
  for (final candidateProfile in RdfVersionProfile.values) {
    if (candidateProfile.index < minimumProfile.index) {
      continue;
    }
    final match = _scoreCandidateMediaProfile(
      ranges,
      targetType: 'application',
      targetSubtype: 'sparql-results+json',
      candidateProfile: candidateProfile,
      allowWildcards: true,
    );
    canonicalMatches[candidateProfile] = match;
    if (match != null && match.qMillis > 0) {
      if (match.qMillis > bestQMillis ||
          (match.qMillis == bestQMillis &&
              match.specificity > bestSpecificity)) {
        bestQMillis = match.qMillis;
        bestSpecificity = match.specificity;
        bestOutputProfile = candidateProfile;
        bestRangePinnedVersion = match.pinnedVersion;
      }
    }
  }

  // 2. Evaluate explicit-only `application/json` compatibility alias per
  // candidate profile, blocking `application/json` whenever an explicit
  // `application/sparql-results+json` range excluded `P` (`q=0`) or restricted
  // `application/sparql-results+json` to incompatible parameters without any
  // positive canonical match for `P`.
  for (final candidateProfile in RdfVersionProfile.values) {
    if (candidateProfile.index < minimumProfile.index) {
      continue;
    }
    final canonicalMatch = canonicalMatches[candidateProfile];
    if (_isJsonAliasBlockedForProfile(
      ranges,
      candidateProfile: candidateProfile,
      canonicalMatch: canonicalMatch,
    )) {
      continue;
    }
    final aliasMatch = _scoreCandidateMediaProfile(
      ranges,
      targetType: 'application',
      targetSubtype: 'json',
      candidateProfile: candidateProfile,
      allowWildcards: false,
    );
    if (aliasMatch != null && aliasMatch.qMillis > 0) {
      if (aliasMatch.qMillis > bestQMillis ||
          (aliasMatch.qMillis == bestQMillis &&
              aliasMatch.specificity > bestSpecificity)) {
        bestQMillis = aliasMatch.qMillis;
        bestSpecificity = aliasMatch.specificity;
        bestOutputProfile = candidateProfile;
        bestRangePinnedVersion = aliasMatch.pinnedVersion;
      }
    }
  }

  if (bestQMillis <= 0) {
    return const ResultsJsonAcceptNotAcceptable(
      'Accept header does not permit application/sparql-results+json for the required RDF version profile.',
    );
  }

  return ResultsJsonAcceptMatched(
    _formatResultsJsonContentType(
      outputProfile: bestOutputProfile,
      emitVersion:
          minimumProfile != RdfVersionProfile.rdf11 || bestRangePinnedVersion,
    ),
  );
}

bool _isJsonAliasBlockedForProfile(
  List<_ParsedAcceptRange> ranges, {
  required RdfVersionProfile candidateProfile,
  required _CandidateScore? canonicalMatch,
}) {
  if (canonicalMatch != null && canonicalMatch.qMillis == 0) {
    return true;
  }
  final hasPositiveCanonical =
      canonicalMatch != null && canonicalMatch.qMillis > 0;
  for (final range in ranges) {
    if (range.type != 'application' || range.subtype != 'sparql-results+json') {
      continue;
    }
    if (range.qMillis == 0) {
      if (range.isCompatibleMediaRange &&
          (range.pinnedVersion == null ||
              range.pinnedVersion == candidateProfile)) {
        return true;
      }
      continue;
    }
    final matchesCandidate =
        range.isCompatibleMediaRange &&
        (range.pinnedVersion == null ||
            range.pinnedVersion == candidateProfile);
    if (!matchesCandidate && !hasPositiveCanonical) {
      return true;
    }
  }
  return false;
}

final class _CandidateScore {
  final int qMillis;
  final int specificity;
  final bool pinnedVersion;

  const _CandidateScore({
    required this.qMillis,
    required this.specificity,
    required this.pinnedVersion,
  });
}

_CandidateScore? _scoreCandidateMediaProfile(
  List<_ParsedAcceptRange> ranges, {
  required String targetType,
  required String targetSubtype,
  required RdfVersionProfile candidateProfile,
  required bool allowWildcards,
}) {
  var winSpecificity = -1;
  var winQMillis = -1;
  var winPinnedVersion = false;

  for (final range in ranges) {
    if (!range.isCompatibleMediaRange) {
      continue;
    }
    final int baseSpec;
    if (allowWildcards && range.type == '*' && range.subtype == '*') {
      baseSpec = 1;
    } else if (allowWildcards &&
        range.type == targetType &&
        range.subtype == '*') {
      baseSpec = 2;
    } else if (range.type == targetType && range.subtype == targetSubtype) {
      baseSpec = 3;
    } else {
      continue;
    }

    if (range.pinnedVersion != null &&
        range.pinnedVersion != candidateProfile) {
      continue;
    }

    final specificity = baseSpec * 4 + range.matchedParamCount;
    if (specificity > winSpecificity ||
        (specificity == winSpecificity && range.qMillis > winQMillis)) {
      winSpecificity = specificity;
      winQMillis = range.qMillis;
      winPinnedVersion = range.pinnedVersion != null;
    }
  }

  if (winSpecificity < 0) {
    return null;
  }
  return _CandidateScore(
    qMillis: winQMillis,
    specificity: winSpecificity,
    pinnedVersion: winPinnedVersion,
  );
}

(List<_ParsedAcceptRange>?, String?) _parseAcceptRanges(String acceptHeader) {
  if (_containsForbiddenHeaderChars(acceptHeader)) {
    return (null, 'Accept header contains non-ASCII or control characters.');
  }
  final rawRanges = _splitOutsideQuotes(acceptHeader, 0x2C); // ','
  if (rawRanges == null) {
    return (null, 'Unclosed quoted-string in Accept header.');
  }
  final parsedRanges = <_ParsedAcceptRange>[];
  for (final rawRange in rawRanges) {
    final trimmedRange = rawRange.trim();
    if (trimmedRange.isEmpty) {
      return (null, 'Empty media-range in Accept header.');
    }
    final range = _tryParseAcceptRange(trimmedRange);
    if (range == null) {
      return (null, 'Invalid media-range syntax in Accept.');
    }
    parsedRanges.add(range);
  }
  return (parsedRanges, null);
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

String _formatGraphContentType(
  String primaryMimeType, {
  required RdfVersionProfile outputProfile,
  required bool emitVersion,
}) => emitVersion
    ? '$primaryMimeType; charset=utf-8; version=${outputProfile.label}'
    : '$primaryMimeType; charset=utf-8';

String _formatResultsJsonContentType({
  required RdfVersionProfile outputProfile,
  required bool emitVersion,
}) => emitVersion
    ? 'application/sparql-results+json; version=${outputProfile.label}'
    : 'application/sparql-results+json';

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
