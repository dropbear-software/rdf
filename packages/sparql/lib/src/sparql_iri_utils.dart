import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show Literal, RdfTerm, RdfVersionProfile, TripleTerm;

/// Validates [iri] as a canonical HTTP/HTTPS endpoint IRI and converts it to a
/// `dart:core` [Uri] with verified path fidelity.
///
/// Shared across GSP (`validateStoreIri`, with `allowQuery: false`), SPARQL 1.2
/// Protocol (`validateProtocolEndpointIri`, with `allowQuery: true`), and W3C
/// Service Description (`buildSparqlServiceDescription`, with
/// `allowQuery: false`).
///
/// Enforces:
/// 1. Fragment-free absolute IRI (`iri.isAbsoluteIri`).
/// 2. Case-insensitive `http` or `https` scheme and non-empty `host`.
/// 3. Optional rejection of `?query` when [allowQuery] is `false`.
/// 4. Rejection of literal or percent-encoded `.` / `..` dot segments via
///    [containsDotSegment].
/// 5. Path-fidelity verification against [Iri.toUriString] so percent-encoded
///    unreserved octets (such as `%7E` vs. `~`) are not silently rewritten by
///    `dart:core` [Uri] normalization.
Uri validateHttpEndpointBase(
  Iri iri, {
  required String argName,
  required bool allowQuery,
}) {
  if (!iri.isAbsoluteIri) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName must be an absolute IRI without a #fragment.',
    );
  }
  final schemeLower = iri.scheme.toLowerCase();
  if (schemeLower != 'http' && schemeLower != 'https') {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName must use the http or https scheme.',
    );
  }
  final host = iri.host;
  if (host == null || host.isEmpty) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName must have a non-empty host.',
    );
  }
  if (!allowQuery && iri.hasQuery) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName must not contain a ?query component.',
    );
  }
  if (containsDotSegment(iri.path)) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName path must not contain "." or ".." dot segments.',
    );
  }

  final String expectedUriString;
  final Uri uri;
  try {
    expectedUriString = iri.toUriString();
    uri = iri.toUri();
  } on UnsupportedError catch (e) {
    throw ArgumentError.value(iri, argName, e.message);
  } on FormatException catch (e) {
    throw ArgumentError.value(iri, argName, e.message);
  }

  final expectedUriPath = extractUriPathFromValidatedUri(expectedUriString);
  if (uri.path != expectedUriPath) {
    throw ArgumentError.value(
      iri,
      argName,
      '$argName path contains percent-encoded unreserved octets normalized by dart:core Uri.',
    );
  }
  return uri;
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

/// Checks whether `path[start..end)` decodes exclusively to 1 or 2 `'.'`
/// characters (`0x2E` or `%2E`/`%2e`).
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

/// Extracts the raw URI path slice from an already-validated `http`/`https`
/// [uriString] (`scheme://authority[/path][?query][#fragment]`) without
/// invoking `Uri.parse` normalization.
String extractUriPathFromValidatedUri(String uriString) {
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

/// Strips `userInfo`, `?query`, and `#fragment` from a validated `http`/`https`
/// [endpointIri] via direct string slicing, returning the clean base [Iri] used
/// to resolve relative IRIs without leaking endpoint credentials or API keys
/// into decoded or minted RDF graph terms.
///
/// Note: Direct pre-`'?'`/`'#'` slicing is used instead of `Uri.replace`,
/// because `Uri.replace(query: '')` leaves a trailing `'?'` while
/// `Uri.replace(query: null)` is a no-op that retains the existing query.
Iri stripUriUserInfoQueryAndFragment(Iri endpointIri) {
  final raw = endpointIri.value;
  final schemeColon = raw.indexOf(':');
  final authStart = schemeColon + 3; // past '://'

  var authEnd = raw.length;
  var pathEnd = raw.length;
  for (var i = authStart; i < raw.length; i++) {
    final cu = raw.codeUnitAt(i);
    if (cu == 0x2F && authEnd == raw.length) {
      // First '/' terminates authority, but path continues until '?' or '#'.
      authEnd = i;
    } else if (cu == 0x3F || cu == 0x23) {
      if (authEnd == raw.length) {
        authEnd = i;
      }
      pathEnd = i;
      break;
    }
  }

  var atIdx = -1;
  for (var i = authStart; i < authEnd; i++) {
    if (raw.codeUnitAt(i) == 0x40) {
      atIdx = i;
    }
  }

  if (atIdx < 0 && pathEnd == raw.length) {
    return endpointIri;
  }
  if (atIdx < 0) {
    return Iri.parse(raw.substring(0, pathEnd));
  }
  return Iri.parse(
    '${raw.substring(0, authStart)}${raw.substring(atIdx + 1, pathEnd)}',
  );
}

/// Validates [baseIri] as a credential-, query-, and fragment-free absolute IRI
/// convertible to an ASCII URI string, returning a `'/'`-terminated prefix for
/// minting child named-graph IRIs.
///
/// Throws [ArgumentError] if [baseIri] is not an absolute IRI, contains
/// authority `userInfo`, `?query`, or `#fragment` components, or fails
/// [Iri.toUriString] conversion.
String validateMintBaseIri(Iri baseIri, {String argName = 'baseIri'}) {
  if (!baseIri.isAbsoluteIri || baseIri.hasFragment) {
    throw ArgumentError.value(
      baseIri,
      argName,
      '$argName must be an absolute IRI without a #fragment.',
    );
  }
  if (baseIri.hasUserInfo) {
    throw ArgumentError.value(
      baseIri,
      argName,
      '$argName must not contain authority userInfo credentials.',
    );
  }
  if (baseIri.hasQuery) {
    throw ArgumentError.value(
      baseIri,
      argName,
      '$argName must not contain a ?query component.',
    );
  }
  try {
    baseIri.toUriString();
  } on UnsupportedError catch (e) {
    throw ArgumentError.value(baseIri, argName, e.message);
  }

  final raw = baseIri.value;
  var end = raw.length;
  while (end > 0 && raw.codeUnitAt(end - 1) == 0x2F) {
    end--;
  }
  if (end >= 1 && raw.codeUnitAt(end - 1) == 0x3A) {
    return '$raw/';
  }
  return '${raw.substring(0, end)}/';
}

/// Maps a W3C RDF 1.2 `version=` media parameter or `.srj` `"head"."version"`
/// string (`'1.1'`, `'1.2-basic'`, or `'1.2'`) to [RdfVersionProfile], or
/// `null` if unknown.
RdfVersionProfile? tryParseRdfVersionLabel(String label) => switch (label) {
  '1.1' => RdfVersionProfile.rdf11,
  '1.2-basic' => RdfVersionProfile.rdf12Basic,
  '1.2' => RdfVersionProfile.rdf12,
  _ => null,
};

/// Returns the minimum [RdfVersionProfile] required to represent [term].
RdfVersionProfile rdfTermProfile(RdfTerm term) {
  if (term is TripleTerm) {
    return RdfVersionProfile.rdf12;
  }
  if (term is Literal && term.baseDirection != null) {
    return RdfVersionProfile.rdf12Basic;
  }
  return RdfVersionProfile.rdf11;
}
