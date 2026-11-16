import 'components.dart';
import 'resolver.dart';

/// Computes a conservative Apache Jena `IRIx`-style relative IRI reference
/// string from [targetValue] against [baseValue], or returns `null` when
/// conservative same-or-child directory relativization is inapplicable.
///
/// Every non-null result satisfies
/// `resolveStringSlice(baseValue, result, 0, result.length) == targetValue`.
String? tryRelativizeStrings(String baseValue, String targetValue) {
  final baseSpans = parseInternalSpans(baseValue, hasScheme: true);

  // 1. Guard preconditions:
  // - Base must omit ?query and #fragment.
  if (baseSpans.hasQuery || baseSpans.hasFragment) {
    return null;
  }
  // - Base must not be rootless (`!hasAuthority && !path.startsWith('/')`).
  final basePathLen = baseSpans.pathEnd - baseSpans.pathStart;
  if (!baseSpans.hasAuthority &&
      (basePathLen == 0 || baseValue.codeUnitAt(baseSpans.pathStart) != 0x2F)) {
    return null;
  }

  final targetSpans = parseInternalSpans(targetValue, hasScheme: true);

  // - Exact code-point match on scheme and authority.
  if (baseSpans.scheme != targetSpans.scheme ||
      baseSpans.authority != targetSpans.authority) {
    return null;
  }

  // - Target path must not contain '.' or '..' dot segments.
  if (containsDotSegments(
    targetValue,
    targetSpans.pathStart,
    targetSpans.pathEnd,
  )) {
    return null;
  }

  final basePath = baseSpans.path;
  final targetPath = targetSpans.path;

  late final String candidate;

  // 2. Same-path shortening (`target.path == base.path`):
  if (targetPath == basePath) {
    if (!targetSpans.hasQuery) {
      candidate = targetSpans.hasFragment ? '#${targetSpans.fragment}' : '';
    } else {
      candidate = targetSpans.hasFragment
          ? '?${targetSpans.query}#${targetSpans.fragment}'
          : '?${targetSpans.query}';
    }
  } else {
    // 3. Same-or-child directory shortening (no `../` parent climbing):
    final lastSlash = basePath.lastIndexOf('/');
    final baseDir = lastSlash >= 0 ? basePath.substring(0, lastSlash + 1) : '/';

    if (!targetPath.startsWith(baseDir)) {
      return null;
    }

    var relPath = targetPath.substring(baseDir.length);
    if (relPath.isEmpty) {
      relPath = '.';
    } else if (_needsDotSlashPrefix(relPath)) {
      relPath = './$relPath';
    }

    final buf = StringBuffer(relPath);
    if (targetSpans.hasQuery) {
      buf
        ..write('?')
        ..write(targetSpans.query);
    }
    if (targetSpans.hasFragment) {
      buf
        ..write('#')
        ..write(targetSpans.fragment);
    }
    candidate = buf.toString();
  }

  // 4. Round-trip invariant verification in debug builds:
  assert(
    resolveStringSlice(baseValue, candidate, 0, candidate.length) ==
        targetValue,
    'Relativization invariant violated: base=<$baseValue>, target=<$targetValue>, candidate=<$candidate>',
  );
  return candidate;
}

bool _needsDotSlashPrefix(String relPath) {
  if (relPath.codeUnitAt(0) == 0x2F) {
    return true;
  }
  for (var i = 0; i < relPath.length; i++) {
    final cu = relPath.codeUnitAt(i);
    if (cu == 0x2F) {
      return false;
    }
    if (cu == 0x3A) {
      return true;
    }
  }
  return false;
}
