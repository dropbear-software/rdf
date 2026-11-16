import 'dart:typed_data';

import 'components.dart';
import 'diagnostics.dart';
import 'validator.dart';

/// Returns `true` if `source[pathStart..pathEnd)` contains any `.` or `..`
/// complete path segment.
bool containsDotSegments(String source, int pathStart, int pathEnd) {
  var segStart = pathStart;
  for (var i = pathStart; i <= pathEnd; i++) {
    if (i == pathEnd || source.codeUnitAt(i) == 0x2F) {
      final segLen = i - segStart;
      if (segLen == 1 && source.codeUnitAt(segStart) == 0x2E) {
        return true;
      }
      if (segLen == 2 &&
          source.codeUnitAt(segStart) == 0x2E &&
          source.codeUnitAt(segStart + 1) == 0x2E) {
        return true;
      }
      segStart = i + 1;
    }
  }
  return false;
}

/// Removes `.` and `..` segments from [path] in $O(N)$ worst-case time and
/// $O(N)$ auxiliary space per RFC 3986 Section 5.2.4.
String removeDotSegments(String path) {
  final len = path.length;
  if (len == 0) {
    return path;
  }

  // Single-pass check for the first '.' or '..' segment so dot-free paths exit
  // with zero heap allocation and without scanning the prefix twice.
  var hasDot = false;
  var segStartCheck = 0;
  for (var idx = 0; idx <= len; idx++) {
    final cu = idx < len ? path.codeUnitAt(idx) : 0x2F;
    if (cu == 0x2F) {
      final segLen = idx - segStartCheck;
      if (segLen == 1 && path.codeUnitAt(segStartCheck) == 0x2E) {
        hasDot = true;
        break;
      }
      if (segLen == 2 &&
          path.codeUnitAt(segStartCheck) == 0x2E &&
          path.codeUnitAt(segStartCheck + 1) == 0x2E) {
        hasDot = true;
        break;
      }
      segStartCheck = idx + 1;
    }
  }
  if (!hasDot) {
    return path;
  }

  // Each pushed segment uses 2 ints: [segStart, segEnd]. A path of length `len`
  // can push at most `len + 1` segments (`(len + 1) * 2` ints).
  var stack = Int32List(len < 256 ? (len + 1) * 2 : 512);
  var top = 0;
  var i = 0;

  void pushSegment(int start, int end) {
    if (top + 2 > stack.length) {
      final grown = Int32List(stack.length * 2);
      grown.setRange(0, top, stack);
      stack = grown;
    }
    stack[top++] = start;
    stack[top++] = end;
  }

  while (i < len) {
    final c0 = path.codeUnitAt(i);

    // Rule 2A: If input begins with "../" or "./", remove that prefix.
    // Rule 2D: If input consists only of "." or "..", remove it.
    if (c0 == 0x2E) {
      if (i + 1 == len) {
        // "." (Rule 2D)
        break;
      }
      final c1 = path.codeUnitAt(i + 1);
      if (c1 == 0x2F) {
        // "./" (Rule 2A)
        i += 2;
        continue;
      }
      if (c1 == 0x2E) {
        if (i + 2 == len) {
          // ".." (Rule 2D)
          break;
        }
        if (path.codeUnitAt(i + 2) == 0x2F) {
          // "../" (Rule 2A)
          i += 3;
          continue;
        }
      }
    }

    // Rule 2B & Rule 2C: "/./", "/.", "/../", "/.."
    if (c0 == 0x2F && i + 1 < len && path.codeUnitAt(i + 1) == 0x2E) {
      if (i + 2 == len) {
        // Trailing "/." (Rule 2B -> becomes "/", then Rule 2E moves "/")
        pushSegment(i, i + 1);
        break;
      }
      final c2 = path.codeUnitAt(i + 2);
      if (c2 == 0x2F) {
        // "/./" (Rule 2B -> replace with "/" at i + 2)
        i += 2;
        continue;
      }
      if (c2 == 0x2E) {
        if (i + 3 == len) {
          // Trailing "/.." (Rule 2C -> pop last segment, push "/")
          if (top > 0) {
            top -= 2;
          }
          pushSegment(i, i + 1);
          break;
        }
        if (path.codeUnitAt(i + 3) == 0x2F) {
          // "/../" (Rule 2C -> pop last segment, replace with "/" at i + 3)
          if (top > 0) {
            top -= 2;
          }
          i += 3;
          continue;
        }
      }
    }

    // Rule 2E: Move first path segment (including initial "/" if any) up to
    // (but not including) the next "/" or end of input.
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

/// Resolves a validated IRI reference [refValue] (with [refHasScheme]) against
/// a validated schemed [baseValue] per RFC 3986 Section 5.2.2 and Section 5.3
/// (including the RFC 3986 §3/§3.3 `/.` path-recomposition guard).
///
/// Returns `null` only when [refHasScheme] is `true` and [refValue] already has
/// zero dot segments in its path (signaling the caller can return an existing
/// `Iri` wrapper directly without string allocation).
String? resolveValidatedComponents(
  String baseValue,
  String refValue, {
  required bool refHasScheme,
}) {
  final refSpans = parseInternalSpans(refValue, hasScheme: refHasScheme);

  if (refHasScheme) {
    if (!containsDotSegments(refValue, refSpans.pathStart, refSpans.pathEnd)) {
      return null;
    }
    return _recompose(
      scheme: refSpans.scheme!,
      authority: refSpans.authority,
      path: removeDotSegments(refSpans.path),
      query: refSpans.query,
      fragment: refSpans.fragment,
    );
  }

  final baseSpans = parseInternalSpans(baseValue, hasScheme: true);
  final targetScheme = baseSpans.scheme!;
  final targetFragment = refSpans.fragment;

  if (refSpans.hasAuthority) {
    return _recompose(
      scheme: targetScheme,
      authority: refSpans.authority,
      path: removeDotSegments(refSpans.path),
      query: refSpans.query,
      fragment: targetFragment,
    );
  }

  final targetAuthority = baseSpans.authority;
  late final String targetPath;
  late final String? targetQuery;

  if (refSpans.pathStart == refSpans.pathEnd) {
    // R.path == "": copy Base.path verbatim without running remove_dot_segments.
    targetPath = baseSpans.path;
    targetQuery = refSpans.hasQuery ? refSpans.query : baseSpans.query;
  } else {
    final rPath = refSpans.path;
    if (rPath.codeUnitAt(0) == 0x2F) {
      targetPath = removeDotSegments(rPath);
    } else {
      targetPath = removeDotSegments(_mergePaths(baseSpans, rPath));
    }
    targetQuery = refSpans.query;
  }

  return _recompose(
    scheme: targetScheme,
    authority: targetAuthority,
    path: targetPath,
    query: targetQuery,
    fragment: targetFragment,
  );
}

/// Validates `input[start..end)` and resolves it against [baseValue] in one
/// call without allocating an intermediate `RelativeIriReference`.
String resolveStringSlice(String baseValue, String input, int start, int end) {
  final status = validateIriSlice(input, start, end, requireScheme: false);
  if (status >= 0) {
    throw buildIriFormatException(input, start, end, status);
  }
  final refSlice = (start == 0 && end == input.length)
      ? input
      : input.substring(start, end);
  final refHasScheme = status == kValidIri;
  final resolved = resolveValidatedComponents(
    baseValue,
    refSlice,
    refHasScheme: refHasScheme,
  );
  return resolved ?? refSlice;
}

String _mergePaths(InternalIriSpans baseSpans, String rPath) {
  final bStart = baseSpans.pathStart;
  final bEnd = baseSpans.pathEnd;
  if (baseSpans.hasAuthority && bStart == bEnd) {
    return '/$rPath';
  }
  var lastSlash = -1;
  for (var i = bEnd - 1; i >= bStart; i--) {
    if (baseSpans.source.codeUnitAt(i) == 0x2F) {
      lastSlash = i;
      break;
    }
  }
  if (lastSlash < 0) {
    return rPath;
  }
  return '${baseSpans.source.substring(bStart, lastSlash + 1)}$rPath';
}

String _recompose({
  required String scheme,
  required String? authority,
  required String path,
  required String? query,
  required String? fragment,
}) {
  final buf = StringBuffer()
    ..write(scheme)
    ..write(':');
  if (authority != null) {
    buf
      ..write('//')
      ..write(authority);
  } else if (path.startsWith('//')) {
    // RFC 3986 Section 3 / Section 3.3 `/.` path-recomposition guard
    // (matching WHATWG URL Standard §4.5 and Rust's `oxiri`).
    buf.write('/.');
  }
  buf.write(path);
  if (query != null) {
    buf
      ..write('?')
      ..write(query);
  }
  if (fragment != null) {
    buf
      ..write('#')
      ..write(fragment);
  }
  return buf.toString();
}
