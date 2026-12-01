import 'package:iri/iri.dart';

import 'gsp_target.dart';

/// Pre-validated canonical GSP endpoint metadata shared by `GspHttpClient` and
/// `GspHttpHandler`.
final class ValidatedStoreEndpoint {
  /// Canonical absolute HTTP/HTTPS endpoint [Iri] without query, fragment, or
  /// dot segments.
  final Iri storeIri;

  /// Converted `dart:core` [Uri] for [storeIri] with verified path fidelity.
  final Uri storeUri;

  /// Canonical IRI prefix guaranteed to end with `'/'` (e.g.,
  /// `'https://example.org/gsp/'` or `'https://example.org/'`).
  final String storePrefix;

  /// Normalized URI path of [storeUri] (`'/'` when [storeUri] has an empty
  /// path).
  final String storePath;

  /// Normalized URI path prefix guaranteed to end with `'/'` for Direct
  /// child-path matching.
  final String storePathPrefix;

  const ValidatedStoreEndpoint._({
    required this.storeIri,
    required this.storeUri,
    required this.storePrefix,
    required this.storePath,
    required this.storePathPrefix,
  });
}

/// Validates [storeIri] as a canonical HTTP/HTTPS GSP endpoint IRI and
/// precomputes normalized URI and IRI prefixes.
///
/// Throws [ArgumentError] if [storeIri] is not an absolute `http` or `https`
/// IRI with a non-empty `host`, carries a `?query` or `#fragment`, contains
/// literal or percent-encoded `.` / `..` dot segments, cannot convert to a
/// `dart:core` [Uri], or undergoes path normalization under [Iri.toUri].
ValidatedStoreEndpoint validateStoreIri(Iri storeIri) {
  if (!storeIri.isAbsoluteIri) {
    throw ArgumentError.value(
      storeIri,
      'storeIri',
      'storeIri must be an absolute IRI without a #fragment.',
    );
  }
  final schemeLower = storeIri.scheme.toLowerCase();
  if (schemeLower != 'http' && schemeLower != 'https') {
    throw ArgumentError.value(
      storeIri,
      'storeIri',
      'storeIri must use the http or https scheme.',
    );
  }
  final host = storeIri.host;
  if (host == null || host.isEmpty) {
    throw ArgumentError.value(
      storeIri,
      'storeIri',
      'storeIri must have a non-empty host.',
    );
  }
  if (storeIri.hasQuery) {
    throw ArgumentError.value(
      storeIri,
      'storeIri',
      'storeIri must not contain a ?query component.',
    );
  }
  if (containsDotSegment(storeIri.path)) {
    throw ArgumentError.value(
      storeIri,
      'storeIri',
      'storeIri path must not contain "." or ".." dot segments.',
    );
  }

  final String expectedUriString;
  final Uri storeUri;
  try {
    expectedUriString = storeIri.toUriString();
    storeUri = storeIri.toUri();
  } on UnsupportedError catch (e) {
    throw ArgumentError.value(storeIri, 'storeIri', e.message);
  } on FormatException catch (e) {
    throw ArgumentError.value(storeIri, 'storeIri', e.message);
  }

  final expectedUriPath = _extractUriPathFromValidatedUri(expectedUriString);
  if (storeUri.path != expectedUriPath) {
    throw ArgumentError.value(
      storeIri,
      'storeIri',
      'storeIri path contains percent-encoded unreserved octets normalized by dart:core Uri.',
    );
  }

  final storePrefix = storeIri.value.endsWith('/')
      ? storeIri.value
      : '${storeIri.value}/';
  final storePath = storeUri.path.isEmpty ? '/' : storeUri.path;
  final storePathPrefix = storePath.endsWith('/') ? storePath : '$storePath/';

  return ValidatedStoreEndpoint._(
    storeIri: storeIri,
    storeUri: storeUri,
    storePrefix: storePrefix,
    storePath: storePath,
    storePathPrefix: storePathPrefix,
  );
}

/// Returns `true` if `'/'`-delimited [path] contains any literal or
/// case-insensitive percent-encoded `.` or `..` dot segment (`%2e`, `%2e%2e`,
/// `.%2e`, `%2e.`).
bool containsDotSegment(String path) {
  if (path.isEmpty) {
    return false;
  }
  final len = path.length;
  var segStart = 0;
  while (segStart <= len) {
    var segEnd = path.indexOf('/', segStart);
    if (segEnd < 0) {
      segEnd = len;
    }
    if (_isDotOrDoubleDotSegment(path, segStart, segEnd)) {
      return true;
    }
    if (segEnd == len) {
      break;
    }
    segStart = segEnd + 1;
  }
  return false;
}

bool _isDotOrDoubleDotSegment(String path, int start, int end) {
  if (start == end) {
    return false;
  }
  var dots = 0;
  var i = start;
  while (i < end) {
    final cu = path.codeUnitAt(i);
    if (cu == 0x2E) {
      dots++;
      i++;
    } else if (i + 2 < end &&
        cu == 0x25 &&
        path.codeUnitAt(i + 1) == 0x32 &&
        (path.codeUnitAt(i + 2) | 0x20) == 0x65) {
      dots++;
      i += 3;
    } else {
      return false;
    }
    if (dots > 2) {
      return false;
    }
  }
  return dots == 1 || dots == 2;
}

/// Constructs an outbound Indirect GSP request [Uri] (`<storeUri>?default` or
/// `<storeUri>?graph=<percent-encoded-iri>`) without invoking `iri.toUri()`.
Uri buildIndirectTargetUri(
  ValidatedStoreEndpoint endpoint,
  GspGraphTarget target,
) => switch (target) {
  GspDefaultGraphTarget() => endpoint.storeUri.replace(query: 'default'),
  GspNamedGraphTarget(:final iri) => endpoint.storeUri.replace(
    query: 'graph=${Uri.encodeComponent(iri.value)}',
  ),
};

/// Constructs an outbound Direct GSP request [Uri] for [target], verifying that
/// `target.iri` is a query-free, dot-free child path under
/// [ValidatedStoreEndpoint.storePrefix] whose RFC 3987 §3.1/§3.2 URI path
/// round-trips without `dart:core` [Uri] normalization drift.
///
/// Throws [ArgumentError] when [target] requires Indirect GSP addressing.
Uri buildDirectTargetUri(
  ValidatedStoreEndpoint endpoint,
  GspNamedGraphTarget target,
) {
  final iri = target.iri;
  if (iri.hasQuery) {
    throw ArgumentError.value(
      target,
      'target',
      'Direct GSP addressing does not support named graph IRIs with ?query; '
          'use GspAddressingMode.indirect.',
    );
  }
  if (!iri.value.startsWith(endpoint.storePrefix)) {
    throw ArgumentError.value(
      target,
      'target',
      'Direct GSP addressing requires target IRI to reside beneath '
          '${endpoint.storePrefix}.',
    );
  }
  final relIriPath = iri.value.substring(endpoint.storePrefix.length);
  if (relIriPath.isEmpty) {
    throw ArgumentError.value(
      target,
      'target',
      'Direct GSP addressing requires a non-empty child path beneath '
          '${endpoint.storePrefix}.',
    );
  }
  if (containsDotSegment(relIriPath)) {
    throw ArgumentError.value(
      target,
      'target',
      'Direct GSP addressing forbids "." and ".." dot segments in graph IRIs.',
    );
  }

  final String expectedUriString;
  final Uri uri;
  try {
    expectedUriString = iri.toUriString();
    uri = iri.toUri();
  } on UnsupportedError catch (e) {
    throw ArgumentError.value(target, 'target', e.message);
  } on FormatException catch (e) {
    throw ArgumentError.value(target, 'target', e.message);
  }

  final expectedUriPath = _extractUriPathFromValidatedUri(expectedUriString);
  if (uri.path != expectedUriPath ||
      !uri.path.startsWith(endpoint.storePathPrefix)) {
    throw ArgumentError.value(
      target,
      'target',
      'Target IRI contains percent-encoded unreserved octets normalized by '
          'dart:core Uri; use GspAddressingMode.indirect.',
    );
  }

  final relUriPath = uri.path.substring(endpoint.storePathPrefix.length);
  if (IriReference.tryDecodeUriPath(relUriPath) != relIriPath) {
    throw ArgumentError.value(
      target,
      'target',
      'Target IRI contains pre-escaped UTF-8 octets that collide under '
          'RFC 3987 §3.2 Direct path decoding; use GspAddressingMode.indirect.',
    );
  }

  return uri;
}

/// Decodes a single raw percent-encoded Indirect `?graph=<rawVal>` query value
/// in one strict UTF-8 pass via [Uri.decodeComponent] (preserving literal `'+'`
/// and double-encoded `%25XX` octets) and validates that the decoded string is
/// an absolute, fragment-free [Iri].
///
/// Returns `null` on empty input, invalid `%HH` or UTF-8 sequences, relative
/// IRI references, or `#fragment`-bearing IRIs.
Iri? tryDecodeIndirectGraphParam(String rawPercentEncodedValue) {
  if (rawPercentEncodedValue.isEmpty) {
    return null;
  }
  final String decoded;
  try {
    decoded = Uri.decodeComponent(rawPercentEncodedValue);
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
  final parsed = Iri.tryParse(decoded);
  if (parsed == null || !parsed.isAbsoluteIri) {
    return null;
  }
  return parsed;
}

/// Parses a raw HTTP query string (when `requestUri.hasQuery` is `true`) into
/// an Indirect [GspGraphTarget] per W3C GSP §4.2.
///
/// Accepts strictly `'default'` (with no `'='`) or a single `'graph=<rawVal>'`
/// parameter; returns `null` on empty `?`, `?default=...`, `?default&graph=...`,
/// duplicate parameters, or unknown query keys.
GspGraphTarget? tryResolveIndirectQuery(String rawQuery) {
  if (rawQuery.isEmpty || rawQuery.contains('&')) {
    return null;
  }
  if (rawQuery == 'default') {
    return GspGraphTarget.defaultGraph;
  }
  if (rawQuery.startsWith('graph=') && rawQuery.length > 6) {
    final iri = tryDecodeIndirectGraphParam(rawQuery.substring(6));
    if (iri != null) {
      return GspGraphTarget.named(iri);
    }
  }
  return null;
}

/// Resolves a non-empty Direct child relative URI path [relEncodedPath] beneath
/// [endpoint] into its canonical named-graph [Iri] per W3C GSP §4.1 and
/// RFC 3987 §3.2.
///
/// Returns `null` if [relEncodedPath] is empty, contains literal or
/// percent-encoded `.` / `..` dot segments, violates RFC 3986 path syntax, or
/// fails absolute IRI validation when combined with
/// [ValidatedStoreEndpoint.storePrefix].
Iri? tryResolveDirectRelativePath(
  ValidatedStoreEndpoint endpoint,
  String relEncodedPath,
) {
  if (relEncodedPath.isEmpty || containsDotSegment(relEncodedPath)) {
    return null;
  }
  final decodedRelPath = IriReference.tryDecodeUriPath(relEncodedPath);
  if (decodedRelPath == null) {
    return null;
  }
  final candidate = Iri.tryParse('${endpoint.storePrefix}$decodedRelPath');
  if (candidate == null || !candidate.isAbsoluteIri) {
    return null;
  }
  return candidate;
}

String _extractUriPathFromValidatedUri(String uriString) {
  final schemeColon = uriString.indexOf(':');
  final authStart = schemeColon + 3; // past '://'
  final pathStart = uriString.indexOf('/', authStart);
  var pathEnd = uriString.length;
  for (var i = authStart; i < uriString.length; i++) {
    final cu = uriString.codeUnitAt(i);
    if (cu == 0x3F || cu == 0x23) {
      pathEnd = i;
      break;
    }
  }
  if (pathStart < 0 || pathStart >= pathEnd) {
    return '';
  }
  return uriString.substring(pathStart, pathEnd);
}
