/// W3C JSON-LD 1.1 keyword table, blank-node identifier suffix grammar, and
/// RFC 3987 / RFC 3986 IRI resolution utilities.
///
/// Per W3C JSON-LD 1.1 Section 5.2, IRI Expansion permits general IRI
/// references containing non-RFC-3987 characters (such as `<`, `>`, and spaces
/// in `#tli12`, `#twf01`–`#twf04`, and `#twf07`) until Section 8.1 `toRdf`
/// omits statements containing non-well-formed RDF 1.1 IRIs via
/// `IriTerm.tryParse`. This library fast-paths valid RFC 3987 IRIs through
/// `package:iri` and falls back to non-throwing RFC 3986 Section 5.2 component
/// resolution over raw strings.
library;

import 'dart:typed_data';

import 'package:iri/iri.dart';

/// W3C Internationalization (`i18n:`) datatype namespace prefix used by
/// `RdfDirectionMode.i18nDatatype`.
const String kI18nNamespace = 'https://www.w3.org/ns/i18n#';

/// Closed set of all `33` W3C JSON-LD 1.1 syntax (`23`), API (`@preserve`),
/// and Framing (`9`) keywords.
const Set<String> _kJsonLdKeywords = <String>{
  // 23 W3C JSON-LD 1.1 syntax keywords:
  '@base',
  '@container',
  '@context',
  '@direction',
  '@graph',
  '@id',
  '@import',
  '@included',
  '@index',
  '@json',
  '@language',
  '@list',
  '@nest',
  '@none',
  '@prefix',
  '@propagate',
  '@protected',
  '@reverse',
  '@set',
  '@type',
  '@value',
  '@version',
  '@vocab',
  // 1 W3C JSON-LD 1.1 API / Framing preservation keyword:
  '@preserve',
  // 9 W3C JSON-LD 1.1 Framing keywords:
  '@always',
  '@default',
  '@embed',
  '@explicit',
  '@never',
  '@null',
  '@omitDefault',
  '@once',
  '@requireAll',
};

/// Returns `true` when [value] is one of the `33` recognized W3C JSON-LD 1.1
/// syntax, API, or Framing keywords.
bool isJsonLdKeyword(String value) => _kJsonLdKeywords.contains(value);

/// Returns `true` when [value] matches the W3C JSON-LD 1.1 ABNF keyword-like
/// rule `"@"1*ALPHA` (whether or not it is a recognized keyword).
bool hasKeywordForm(String value) {
  if (value.length < 2 || value.codeUnitAt(0) != 0x40) {
    return false;
  }
  for (var i = 1; i < value.length; i++) {
    final cu = value.codeUnitAt(i);
    final isAlpha = (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A);
    if (!isAlpha) {
      return false;
    }
  }
  return true;
}

/// Returns `true` when [value] begins with a valid RFC 3986 scheme
/// (`ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"`).
bool hasIriScheme(String value) {
  if (value.length < 2) {
    return false;
  }
  final c0 = value.codeUnitAt(0);
  if (!((c0 >= 0x41 && c0 <= 0x5A) || (c0 >= 0x61 && c0 <= 0x7A))) {
    return false;
  }
  for (var i = 1; i < value.length; i++) {
    final cu = value.codeUnitAt(i);
    if (cu == 0x3A) {
      return true;
    }
    final ok =
        (cu >= 0x41 && cu <= 0x5A) ||
        (cu >= 0x61 && cu <= 0x7A) ||
        (cu >= 0x30 && cu <= 0x39) ||
        cu == 0x2B ||
        cu == 0x2D ||
        cu == 0x2E;
    if (!ok) {
      return false;
    }
  }
  return false;
}

/// Returns `true` when [value] contains any ASCII control or whitespace
/// character (`<= 0x20`).
bool containsIriWhitespaceOrControl(String value) {
  for (var i = 0; i < value.length; i++) {
    if (value.codeUnitAt(i) <= 0x20) {
      return true;
    }
  }
  return false;
}

/// Resolves [reference] against an optional schemed [baseIri] per RFC 3986
/// Section 5.2, fast-pathing valid RFC 3987 IRIs through `package:iri` while
/// falling back to non-throwing lax string component resolution (preserving
/// `<`, `>`, and spaces for W3C JSON-LD 1.1 `#tli12`, `#twf01`–`#twf04`, and
/// `#twf07`).
///
/// If [baseIri] is `null` or lacks a scheme, returns [reference] with dot
/// segments removed only when [reference] itself carries a scheme, or returns
/// [reference] unchanged otherwise.
String resolveLaxIri(String? baseIri, String reference) {
  if (baseIri == null || !hasIriScheme(baseIri)) {
    if (hasIriScheme(reference)) {
      final strict = Iri.tryParse(reference);
      if (strict != null) {
        return strict.resolve(strict).value;
      }
      final refSpans = _splitLaxIri(reference);
      return _recomposeLaxIri(
        scheme: refSpans.scheme!,
        authority: refSpans.authority,
        path: removeLaxDotSegments(refSpans.path),
        query: refSpans.query,
        fragment: refSpans.fragment,
      );
    }
    return reference;
  }

  final strictBase = Iri.tryParse(baseIri);
  if (strictBase != null) {
    try {
      return strictBase.resolveString(reference).value;
    } on FormatException {
      // Fall through to lax RFC 3986 §5.2 component resolution.
    }
  }

  final refSpans = _splitLaxIri(reference);
  if (refSpans.scheme != null) {
    return _recomposeLaxIri(
      scheme: refSpans.scheme!,
      authority: refSpans.authority,
      path: removeLaxDotSegments(refSpans.path),
      query: refSpans.query,
      fragment: refSpans.fragment,
    );
  }

  final baseSpans = _splitLaxIri(baseIri);
  final targetScheme = baseSpans.scheme!;
  final targetFragment = refSpans.fragment;

  if (refSpans.authority != null) {
    return _recomposeLaxIri(
      scheme: targetScheme,
      authority: refSpans.authority,
      path: removeLaxDotSegments(refSpans.path),
      query: refSpans.query,
      fragment: targetFragment,
    );
  }

  final targetAuthority = baseSpans.authority;
  final String targetPath;
  final String? targetQuery;
  if (refSpans.path.isEmpty) {
    targetPath = baseSpans.path;
    targetQuery = refSpans.query ?? baseSpans.query;
  } else {
    if (refSpans.path.codeUnitAt(0) == 0x2F) {
      targetPath = removeLaxDotSegments(refSpans.path);
    } else {
      targetPath = removeLaxDotSegments(
        _mergeLaxPaths(
          baseSpans.authority != null,
          baseSpans.path,
          refSpans.path,
        ),
      );
    }
    targetQuery = refSpans.query;
  }

  return _recomposeLaxIri(
    scheme: targetScheme,
    authority: targetAuthority,
    path: targetPath,
    query: targetQuery,
    fragment: targetFragment,
  );
}

/// Removes `.` and `..` path segments from [path] per RFC 3986 Section 5.2.4
/// in `O(N)` time.
String removeLaxDotSegments(String path) {
  final len = path.length;
  if (len == 0) {
    return path;
  }

  // Fast-path: return [path] unchanged without allocating an `Int32List` or
  // `StringBuffer` when no `.` or `..` path segment is present.
  if (!_hasLaxDotSegment(path)) {
    return path;
  }

  // Flat `(start, end)` pair stack recording retained slices of [path] so
  // `..` pops take `O(1)` time without intermediate string allocations.
  var stack = Int32List(len < 256 ? (len + 1) * 2 : 512);
  var top = 0;
  var i = 0;

  void pushSegment(int start, int end) {
    if (top + 2 > stack.length) {
      final grown = Int32List(stack.length * 2)..setRange(0, top, stack);
      stack = grown;
    }
    stack[top++] = start;
    stack[top++] = end;
  }

  while (i < len) {
    final c0 = path.codeUnitAt(i);
    // RFC 3986 §5.2.4 Step 2A & 2D: strip leading `.`, `..`, `./`, or `../`.
    if (c0 == 0x2E) {
      if (i + 1 == len) {
        break;
      }
      final c1 = path.codeUnitAt(i + 1);
      if (c1 == 0x2F) {
        i += 2;
        continue;
      }
      if (c1 == 0x2E) {
        if (i + 2 == len) {
          break;
        }
        if (path.codeUnitAt(i + 2) == 0x2F) {
          i += 3;
          continue;
        }
      }
    }

    // RFC 3986 §5.2.4 Step 2B (`/.` or `/./`) and Step 2C (`/..` or `/../`).
    if (c0 == 0x2F && i + 1 < len && path.codeUnitAt(i + 1) == 0x2E) {
      if (i + 2 == len) {
        pushSegment(i, i + 1);
        break;
      }
      final c2 = path.codeUnitAt(i + 2);
      if (c2 == 0x2F) {
        i += 2;
        continue;
      }
      if (c2 == 0x2E) {
        if (i + 3 == len) {
          if (top > 0) {
            top -= 2;
          }
          pushSegment(i, i + 1);
          break;
        }
        if (path.codeUnitAt(i + 3) == 0x2F) {
          if (top > 0) {
            top -= 2;
          }
          i += 3;
          continue;
        }
      }
    }

    // RFC 3986 §5.2.4 Step 2E: move the first normal path segment (including
    // any leading `/`) onto the output segment stack.
    final segStart = i;
    if (c0 == 0x2F) {
      i++;
    }
    while (i < len && path.codeUnitAt(i) != 0x2F) {
      i++;
    }
    pushSegment(segStart, i);
  }

  if (top == 0) {
    return '';
  }
  // Coalesce adjacent `(start, end)` slices before copying into [out].
  final out = StringBuffer();
  var k = 0;
  while (k < top) {
    final runStart = stack[k];
    var runEnd = stack[k + 1];
    k += 2;
    while (k < top && stack[k] == runEnd) {
      runEnd = stack[k + 1];
      k += 2;
    }
    out.write(path.substring(runStart, runEnd));
  }
  return out.toString();
}

/// Compacts [iri] into a relative IRI reference against [baseIri] per W3C
/// JSON-LD 1.1 Processing Algorithms and API Section 6.2 Step 10 (inverting
/// RFC 3986 Section 5.2), or returns [iri] unchanged when relativization is not
/// applicable or does not round-trip under [resolveLaxIri].
String compactRelativeLaxIri(String? baseIri, String iri) {
  if (baseIri == null || !hasIriScheme(baseIri) || !hasIriScheme(iri)) {
    return iri;
  }

  final baseSpans = _splitLaxIri(baseIri);
  final iriSpans = _splitLaxIri(iri);
  if (baseSpans.scheme != iriSpans.scheme ||
      (baseSpans.authority == null) != (iriSpans.authority == null) ||
      baseSpans.authority != iriSpans.authority) {
    return iri;
  }

  final iriPath = iriSpans.path;
  if (_hasLaxDotSegment(iriPath)) {
    return iri;
  }
  if (baseSpans.authority != null &&
      iriPath.isNotEmpty &&
      iriPath.codeUnitAt(0) != 0x2F) {
    return iri;
  }

  final querySuffix = iriSpans.query != null ? '?${iriSpans.query}' : '';
  final fragmentSuffix = iriSpans.fragment != null
      ? '#${iriSpans.fragment}'
      : '';

  // 1. Evaluate empty-path relative reference cases against raw (un-normalized)
  // `baseSpans.path` so authority-only bases like `https://example.org`
  // preserve empty paths on `https://example.org#me` and
  // `https://example.org?q=1`.
  String candidate;
  if (iriPath == baseSpans.path && iriSpans.query == baseSpans.query) {
    if (iriSpans.fragment != null) {
      candidate = '#${iriSpans.fragment}';
    } else if (iriSpans.query != null ||
        iriPath.isEmpty ||
        iriPath.codeUnitAt(iriPath.length - 1) == 0x2F) {
      candidate = '';
    } else {
      final lastSlash = iriPath.lastIndexOf('/');
      final finalSeg = lastSlash >= 0
          ? iriPath.substring(lastSlash + 1)
          : iriPath;
      candidate = _disambiguateRelativeReference(finalSeg);
    }
  } else if (iriPath == baseSpans.path && iriSpans.query != null) {
    candidate = '$querySuffix$fragmentSuffix';
  } else {
    // 2. Remaining cases either drop `baseIri`'s `?query` or differ in path.
    // An authority-bearing target with an empty path cannot be produced by any
    // non-empty relative path (which RFC 3986 §5.2.3 merges onto `/`).
    if (baseSpans.authority != null && iriPath.isEmpty) {
      return iri;
    }

    var normBasePath = baseSpans.authority != null && baseSpans.path.isEmpty
        ? '/'
        : removeLaxDotSegments(baseSpans.path);
    if (baseSpans.authority != null && normBasePath.isEmpty) {
      normBasePath = '/';
    }

    final baseSlashRooted =
        normBasePath.isNotEmpty && normBasePath.codeUnitAt(0) == 0x2F;
    final iriSlashRooted = iriPath.isNotEmpty && iriPath.codeUnitAt(0) == 0x2F;
    if (baseSlashRooted != iriSlashRooted) {
      return iri;
    }

    final String relPath;
    if (iriPath == normBasePath) {
      if (iriPath.isEmpty || iriPath.codeUnitAt(iriPath.length - 1) == 0x2F) {
        relPath = './';
      } else {
        final lastSlash = iriPath.lastIndexOf('/');
        relPath = lastSlash >= 0 ? iriPath.substring(lastSlash + 1) : iriPath;
      }
    } else {
      final baseLastSlash = normBasePath.lastIndexOf('/');
      final iriLastSlash = iriPath.lastIndexOf('/');
      if (baseLastSlash < 0 && iriLastSlash < 0) {
        if (iriPath.isEmpty) {
          return iri;
        }
        relPath = iriPath;
      } else {
        final baseDirSegments = _extractDirectorySegments(
          normBasePath,
          baseLastSlash,
        );
        final iriDirSegments = _extractDirectorySegments(iriPath, iriLastSlash);
        final iriLeaf = iriLastSlash >= 0
            ? iriPath.substring(iriLastSlash + 1)
            : iriPath;

        var common = 0;
        while (common < baseDirSegments.length &&
            common < iriDirSegments.length &&
            baseDirSegments[common] == iriDirSegments[common]) {
          common++;
        }

        final climbs = baseDirSegments.length - common;
        final remainingDirs = iriDirSegments.length - common;
        if (climbs == 0 && remainingDirs == 0 && iriLeaf.isEmpty) {
          relPath = './';
        } else {
          final buf = StringBuffer();
          for (var c = 0; c < climbs; c++) {
            buf.write('../');
          }
          for (var d = common; d < iriDirSegments.length; d++) {
            buf
              ..write(iriDirSegments[d])
              ..writeCharCode(0x2F);
          }
          buf.write(iriLeaf);
          relPath = buf.toString();
        }
      }
    }

    candidate = _disambiguateRelativeReference(
      '$relPath$querySuffix$fragmentSuffix',
    );
  }

  if (resolveLaxIri(baseIri, candidate) != iri) {
    return iri;
  }
  return candidate;
}

/// Whether [path] contains any raw `.` or `..` slash-delimited segment.
bool _hasLaxDotSegment(String path) {
  final len = path.length;
  if (len == 0) {
    return false;
  }
  var segStart = 0;
  for (var idx = 0; idx <= len; idx++) {
    final cu = idx < len ? path.codeUnitAt(idx) : 0x2F;
    if (cu == 0x2F) {
      final segLen = idx - segStart;
      if (segLen == 1 && path.codeUnitAt(segStart) == 0x2E) {
        return true;
      }
      if (segLen == 2 &&
          path.codeUnitAt(segStart) == 0x2E &&
          path.codeUnitAt(segStart + 1) == 0x2E) {
        return true;
      }
      segStart = idx + 1;
    }
  }
  return false;
}

/// Extracts directory segments preceding [lastSlash] in [path] (stripping a
/// leading `'/'` on rooted paths so `"/a/b/c"` yields `['a', 'b']` and `"/c"`
/// yields `const []`).
List<String> _extractDirectorySegments(String path, int lastSlash) {
  if (lastSlash <= 0) {
    return const <String>[];
  }
  final start = path.codeUnitAt(0) == 0x2F ? 1 : 0;
  if (lastSlash <= start) {
    return const <String>[];
  }
  return path.substring(start, lastSlash).split('/');
}

/// Prepends `'./'` when [candidate] matches `"@"1*ALPHA` ([hasKeywordForm]),
/// begins with `'/'` (including `'//'`), or carries `':'` before its first
/// `'/'`, `'?'`, or `'#'` delimiter (RFC 3986 Section 4.2 `path-noscheme`).
String _disambiguateRelativeReference(String candidate) {
  if (candidate.isEmpty) {
    return candidate;
  }
  if (hasKeywordForm(candidate) || candidate.codeUnitAt(0) == 0x2F) {
    return './$candidate';
  }
  for (var i = 0; i < candidate.length; i++) {
    final cu = candidate.codeUnitAt(i);
    if (cu == 0x2F || cu == 0x3F || cu == 0x23) {
      break;
    }
    if (cu == 0x3A) {
      return './$candidate';
    }
  }
  return candidate;
}

/// Returns `true` when unprefixed [label] (without leading `_:`) satisfies the
/// W3C `BLANK_NODE_LABEL` suffix grammar
/// `(PN_CHARS_U | [0-9]) ((PN_CHARS | '.')* PN_CHARS)?` with valid UTF-16
/// scalar values.
bool isValidBlankNodeLabel(String label) {
  final len = label.length;
  if (len == 0 || label.codeUnitAt(len - 1) == 0x2E) {
    return false;
  }

  var i = 0;
  final firstCu = label.codeUnitAt(0);
  final int firstCp;
  if (firstCu >= 0xD800 && firstCu <= 0xDBFF) {
    if (len < 2) {
      return false;
    }
    final low = label.codeUnitAt(1);
    if (low < 0xDC00 || low > 0xDFFF) {
      return false;
    }
    firstCp = 0x10000 + ((firstCu - 0xD800) << 10) + (low - 0xDC00);
    i = 2;
  } else if (firstCu >= 0xDC00 && firstCu <= 0xDFFF) {
    return false;
  } else {
    firstCp = firstCu;
    i = 1;
  }

  if (!_isPnCharsU(firstCp) && !(firstCp >= 0x30 && firstCp <= 0x39)) {
    return false;
  }

  while (i < len) {
    final cu = label.codeUnitAt(i);
    final int cp;
    if (cu >= 0xD800 && cu <= 0xDBFF) {
      if (i + 1 >= len) {
        return false;
      }
      final low = label.codeUnitAt(i + 1);
      if (low < 0xDC00 || low > 0xDFFF) {
        return false;
      }
      cp = 0x10000 + ((cu - 0xD800) << 10) + (low - 0xDC00);
      i += 2;
    } else if (cu >= 0xDC00 && cu <= 0xDFFF) {
      return false;
    } else {
      cp = cu;
      i += 1;
    }

    if (cp != 0x2E && !_isPnChars(cp)) {
      return false;
    }
  }
  return true;
}

/// Whether Unicode scalar [cp] matches the W3C Turtle/N-Quads `PN_CHARS_BASE`
/// production.
bool _isPnCharsBase(int cp) =>
    (cp >= 0x41 && cp <= 0x5A) ||
    (cp >= 0x61 && cp <= 0x7A) ||
    (cp >= 0x00C0 && cp <= 0x00D6) ||
    (cp >= 0x00D8 && cp <= 0x00F6) ||
    (cp >= 0x00F8 && cp <= 0x02FF) ||
    (cp >= 0x0370 && cp <= 0x037D) ||
    (cp >= 0x037F && cp <= 0x1FFF) ||
    (cp >= 0x200C && cp <= 0x200D) ||
    (cp >= 0x2070 && cp <= 0x218F) ||
    (cp >= 0x2C00 && cp <= 0x2FEF) ||
    (cp >= 0x3001 && cp <= 0xD7FF) ||
    (cp >= 0xF900 && cp <= 0xFDCF) ||
    (cp >= 0xFDF0 && cp <= 0xFFFD) ||
    (cp >= 0x10000 && cp <= 0xEFFFF);

/// Whether Unicode scalar [cp] matches `PN_CHARS_U` (`'_'` or [_isPnCharsBase]).
bool _isPnCharsU(int cp) => cp == 0x5F || _isPnCharsBase(cp);

/// Whether Unicode scalar [cp] matches `PN_CHARS` ([_isPnCharsU], `'-'`, ASCII
/// digits, `U+00B7`, `U+0300..U+036F`, or `U+203F..U+2040`).
bool _isPnChars(int cp) =>
    _isPnCharsU(cp) ||
    cp == 0x2D ||
    (cp >= 0x30 && cp <= 0x39) ||
    cp == 0x00B7 ||
    (cp >= 0x0300 && cp <= 0x036F) ||
    (cp >= 0x203F && cp <= 0x2040);

/// Decomposed RFC 3986 Section 3 component substrings extracted by
/// [_splitLaxIri] without character-set validation.
final class _LaxIriSpans {
  /// Optional URI scheme without trailing `:` (for example, `'http'`).
  final String? scheme;

  /// Optional authority component without leading `//`, or `null` when absent.
  final String? authority;

  /// Path component (possibly empty, never `null`).
  final String path;

  /// Optional query component without leading `?`, or `null` when absent.
  final String? query;

  /// Optional fragment component without leading `#`, or `null` when absent.
  final String? fragment;

  /// Creates an immutable decomposed component view.
  const _LaxIriSpans({
    required this.scheme,
    required this.authority,
    required this.path,
    required this.query,
    required this.fragment,
  });
}

/// Splits [value] into RFC 3986 Appendix B `(scheme, authority, path, query,
/// fragment)` components while tolerating raw spaces and `<`/`>` characters.
_LaxIriSpans _splitLaxIri(String value) {
  final len = value.length;
  String? scheme;
  var pos = 0;
  if (hasIriScheme(value)) {
    final colon = value.indexOf(':');
    scheme = value.substring(0, colon);
    pos = colon + 1;
  }

  String? authority;
  if (pos + 1 < len &&
      value.codeUnitAt(pos) == 0x2F &&
      value.codeUnitAt(pos + 1) == 0x2F) {
    final authStart = pos + 2;
    var scan = authStart;
    while (scan < len) {
      final cu = value.codeUnitAt(scan);
      if (cu == 0x2F || cu == 0x3F || cu == 0x23) {
        break;
      }
      scan++;
    }
    authority = value.substring(authStart, scan);
    pos = scan;
  }

  final pathStart = pos;
  var qPos = -1;
  var fPos = -1;
  while (pos < len) {
    final cu = value.codeUnitAt(pos);
    if (cu == 0x3F && qPos < 0) {
      qPos = pos;
    } else if (cu == 0x23) {
      fPos = pos;
      break;
    }
    pos++;
  }

  final pathEnd = qPos >= 0 ? qPos : (fPos >= 0 ? fPos : len);
  final path = value.substring(pathStart, pathEnd);
  final query = qPos >= 0
      ? value.substring(qPos + 1, fPos >= 0 ? fPos : len)
      : null;
  final fragment = fPos >= 0 ? value.substring(fPos + 1) : null;

  return _LaxIriSpans(
    scheme: scheme,
    authority: authority,
    path: path,
    query: query,
    fragment: fragment,
  );
}

/// Merges a relative [refPath] onto [basePath] per RFC 3986 Section 5.2.3.
String _mergeLaxPaths(bool baseHasAuthority, String basePath, String refPath) {
  if (baseHasAuthority && basePath.isEmpty) {
    return '/$refPath';
  }
  final lastSlash = basePath.lastIndexOf('/');
  if (lastSlash < 0) {
    return refPath;
  }
  return '${basePath.substring(0, lastSlash + 1)}$refPath';
}

/// Recomposes resolved RFC 3986 Section 5.3 components into a single string.
String _recomposeLaxIri({
  required String scheme,
  required String? authority,
  required String path,
  required String? query,
  required String? fragment,
}) {
  final buf = StringBuffer()
    ..write(scheme)
    ..writeCharCode(0x3A);
  if (authority != null) {
    buf
      ..write('//')
      ..write(authority);
  } else if (path.startsWith('//')) {
    // Prevent an authority-less `//seg` path from re-parsing `seg` as an
    // authority component (`scheme:/.//seg` preserves the path unambiguously).
    buf.write('/.');
  }
  buf.write(path);
  if (query != null) {
    buf
      ..writeCharCode(0x3F)
      ..write(query);
  }
  if (fragment != null) {
    buf
      ..writeCharCode(0x23)
      ..write(fragment);
  }
  return buf.toString();
}
