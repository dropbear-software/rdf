import 'dart:collection';
import 'dart:typed_data';

import 'package:rdf_dart/rdf_dart.dart' show findUnpairedSurrogateOffset;

import '../exception.dart';
import 'json_parser.dart';

/// Captures an `O(1)`-stack, `O(|V| + |E|)` defensive unmodifiable snapshot of
/// [root] for `RemoteDocument.parsed` construction.
///
/// Memoizes visited `List` (excluding [TypedData]) and `Map` containers in an
/// identity map so shared non-cyclic DAG subtrees snapshot in linear time and
/// space without unrolling, while active-ancestor reference cycles fail
/// immediately with [JsonLdSyntaxException]. Full JSON value-domain and quota
/// validation is deferred to post-media-type [normalizeParsedJsonValue].
Object? freezeParsedDocumentSnapshot(Object? root, {String? documentUrl}) {
  if (!_isSnapshottableContainer(root)) {
    return root;
  }

  final memo = Map<Object, Object>.identity();
  final activeAncestors = Set<Object>.identity();
  final stack = <_SnapshotFrame>[];

  void pushContainer(Object container) {
    if (!activeAncestors.add(container)) {
      throw JsonLdSyntaxException(
        'Reference cycle detected in parsed JSON document',
        documentUrl: documentUrl,
      );
    }
    if (container is List) {
      stack.add(_SnapshotListFrame(container));
    } else if (container is Map) {
      stack.add(_SnapshotMapFrame(container));
    }
  }

  pushContainer(root!);

  while (stack.isNotEmpty) {
    final top = stack.last;
    if (top is _SnapshotListFrame) {
      if (top.index < top.source.length) {
        final Object? elem = top.source[top.index];
        if (_isSnapshottableContainer(elem)) {
          final containerElem = elem as Object;
          final cached = memo[containerElem];
          if (cached != null) {
            top.out.add(cached);
            top.index++;
          } else {
            pushContainer(containerElem);
          }
        } else {
          top.out.add(elem);
          top.index++;
        }
      } else {
        stack.removeLast();
        activeAncestors.remove(top.source);
        final frozen = List<Object?>.unmodifiable(top.out);
        memo[top.source] = frozen;
        if (stack.isNotEmpty) {
          _deliverSnapshotChild(stack.last, frozen);
        }
      }
    } else if (top is _SnapshotMapFrame) {
      if (top.pendingEntry != null) {
        final Object? val = top.pendingEntry!.value;
        if (_isSnapshottableContainer(val)) {
          final containerVal = val as Object;
          final cached = memo[containerVal];
          if (cached != null) {
            top.recordEntry(top.pendingEntry!.key, cached);
            top.pendingEntry = null;
          } else {
            pushContainer(containerVal);
          }
        } else {
          top.recordEntry(top.pendingEntry!.key, val);
          top.pendingEntry = null;
        }
        continue;
      }
      if (top.iterator.moveNext()) {
        top.pendingEntry = top.iterator.current;
        continue;
      }
      stack.removeLast();
      activeAncestors.remove(top.source);
      final Object frozen = top.hasNonStandardKeys
          ? _FrozenRawMapEntries(
              List<(Object?, Object?)>.unmodifiable(top.rawEntries!),
            )
          : Map<String, Object?>.unmodifiable(top.stringMap);
      memo[top.source] = frozen;
      if (stack.isNotEmpty) {
        _deliverSnapshotChild(stack.last, frozen);
      }
    }
  }

  return memo[root];
}

/// Validates and normalizes an in-memory `.parsed(Object?)` value tree in
/// `O(1)` native call-stack space, returning detached mutable
/// `List<Object?>` and `Map<String, Object?>` copies.
///
/// Tests `v is double` before `v is int` across all runtimes, rejects
/// non-`double` 64-bit `int` values outside `±(2^53 - 1)`, rejects
/// [TypedData], [ByteBuffer], [BigInt], custom objects, unpaired UTF-16
/// surrogates, duplicate `String` keys on custom-equality `Map`s, and active
/// ancestor cycles, while enforcing [maxNestingDepth], an independent
/// per-normalization [maxContainers] ceiling, and synthetic [byteBudget]
/// debits.
Object? normalizeParsedJsonValue(
  Object? root, {
  int? maxNestingDepth,
  int? maxContainers,
  InputByteBudget? byteBudget,
  String? documentUrl,
}) {
  var containerCount = 0;

  Object? normalizePrimitive(Object? v) {
    if (v == null || v is bool) {
      byteBudget?.debit(4, documentUrl: documentUrl);
      return v;
    }
    if (v is double) {
      if (!v.isFinite) {
        throw JsonLdSyntaxException(
          'Non-finite double value is not permitted in JSON-LD',
          documentUrl: documentUrl,
        );
      }
      byteBudget?.debit(8, documentUrl: documentUrl);
      return normalizeJsonNumber(v);
    }
    if (v is int) {
      if (v < -kMaxSafeJsonInt || v > kMaxSafeJsonInt) {
        throw JsonLdSyntaxException(
          '64-bit integer exceeds IEEE-754 safe integer range ±(2^53 - 1); '
          'pass wire JSON text to JsonLdInput.json/utf8 or encode as an '
          'xsd:integer string value object',
          documentUrl: documentUrl,
        );
      }
      byteBudget?.debit(8, documentUrl: documentUrl);
      return v;
    }
    if (v is String) {
      if (findUnpairedSurrogateOffset(v) >= 0) {
        throw JsonLdSyntaxException(
          'Unpaired UTF-16 surrogate in JSON string',
          documentUrl: documentUrl,
        );
      }
      byteBudget?.debit(2 + utf8ByteLengthSlice(v), documentUrl: documentUrl);
      return v;
    }
    if (v is TypedData || v is ByteBuffer) {
      throw JsonLdSyntaxException(
        'TypedData and ByteBuffer are not JSON arrays; '
        'use JsonLdInput.utf8 for UTF-8 byte buffers',
        documentUrl: documentUrl,
      );
    }
    if (v is BigInt) {
      throw JsonLdSyntaxException(
        'BigInt is not a JSON value; encode arbitrary-precision integers '
        'as xsd:integer typed value objects',
        documentUrl: documentUrl,
      );
    }
    throw JsonLdSyntaxException(
      'Unsupported Dart object in parsed JSON input '
      '(custom objects and .toJson() are not accepted)',
      documentUrl: documentUrl,
    );
  }

  if (!_isContainerOrFrozenEntries(root)) {
    return normalizePrimitive(root);
  }

  final activeAncestors = Set<Object>.identity();
  final stack = <_NormFrame>[];
  Object? rootResult;

  void pushContainer(Object container) {
    if (!activeAncestors.add(container)) {
      throw JsonLdSyntaxException(
        'Reference cycle detected in parsed JSON input',
        documentUrl: documentUrl,
      );
    }
    final nextDepth = stack.length + 1;
    if (maxNestingDepth != null && nextDepth > maxNestingDepth) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxNestingDepth,
        maxAllowed: maxNestingDepth,
        observed: nextDepth,
        documentUrl: documentUrl,
      );
    }
    containerCount++;
    if (maxContainers != null && containerCount > maxContainers) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxExpandedNodes,
        maxAllowed: maxContainers,
        observed: containerCount,
        documentUrl: documentUrl,
      );
    }
    byteBudget?.debit(2, documentUrl: documentUrl);

    if (container is List) {
      stack.add(_NormListFrame(container));
    } else if (container is Map) {
      stack.add(_NormMapFrame.fromMap(container));
    } else if (container is _FrozenRawMapEntries) {
      stack.add(_NormMapFrame.fromFrozen(container));
    }
  }

  pushContainer(root!);

  while (stack.isNotEmpty) {
    final top = stack.last;
    if (top is _NormListFrame) {
      if (top.index < top.source.length) {
        byteBudget?.debit(2, documentUrl: documentUrl);
        final Object? rawElem = top.source[top.index++];
        if (_isContainerOrFrozenEntries(rawElem)) {
          pushContainer(rawElem as Object);
        } else {
          top.out.add(normalizePrimitive(rawElem));
        }
      } else {
        stack.removeLast();
        activeAncestors.remove(top.source);
        if (stack.isEmpty) {
          rootResult = top.out;
        } else {
          _deliverNormalizedChild(stack.last, top.out);
        }
      }
    } else if (top is _NormMapFrame) {
      if (!top.moveNext()) {
        stack.removeLast();
        activeAncestors.remove(top.identityKey);
        if (stack.isEmpty) {
          rootResult = top.out;
        } else {
          _deliverNormalizedChild(stack.last, top.out);
        }
        continue;
      }
      final rawKey = top.currentKey;
      if (rawKey is! String) {
        throw JsonLdSyntaxException(
          'JSON object keys must be String values',
          documentUrl: documentUrl,
        );
      }
      if (findUnpairedSurrogateOffset(rawKey) >= 0) {
        throw JsonLdSyntaxException(
          'Unpaired UTF-16 surrogate in JSON object key',
          documentUrl: documentUrl,
        );
      }
      if (top.out.containsKey(rawKey)) {
        throw JsonLdSyntaxException(
          'Duplicate object property name in JSON map',
          documentUrl: documentUrl,
        );
      }
      byteBudget?.debit(
        4 + utf8ByteLengthSlice(rawKey),
        documentUrl: documentUrl,
      );
      final rawVal = top.currentValue;
      if (_isContainerOrFrozenEntries(rawVal)) {
        top.pendingKey = rawKey;
        pushContainer(rawVal!);
      } else {
        top.out[rawKey] = normalizePrimitive(rawVal);
      }
    }
  }

  return rootResult;
}

/// Computes an `O(1)`-stack structural hash code over normalized JSON values
/// (`null`, `bool`, `num`, `String`, order-sensitive `List`, and
/// order-independent `Map`).
int jsonStructuralHash(Object? root) {
  if (root is! List && root is! Map) {
    return _primitiveHash(root);
  }

  final stack = <_HashFrame>[];
  void push(Object container) {
    if (container is List) {
      stack.add(_ListHashFrame(container));
    } else if (container is Map) {
      stack.add(_MapHashFrame(container.entries.iterator, container.length));
    }
  }

  push(root!);
  var lastHash = 0;

  while (stack.isNotEmpty) {
    final top = stack.last;
    if (top is _ListHashFrame) {
      if (top.waitingForChild) {
        top.waitingForChild = false;
        top.acc = _mixHash(top.acc, lastHash);
      }
      var pushed = false;
      while (top.index < top.list.length) {
        final Object? elem = top.list[top.index++];
        if (elem is List || elem is Map) {
          top.waitingForChild = true;
          push(elem as Object);
          pushed = true;
          break;
        }
        top.acc = _mixHash(top.acc, _primitiveHash(elem));
      }
      if (!pushed) {
        stack.removeLast();
        lastHash = _mixHash(top.acc, top.list.length ^ 0x13579bdf);
      }
    } else if (top is _MapHashFrame) {
      if (top.waitingForChild) {
        top.waitingForChild = false;
        top.foldEntry(top.pendingKeyHash, lastHash);
      }
      var pushed = false;
      while (top.iterator.moveNext()) {
        final entry = top.iterator.current;
        final kHash = _primitiveHash(entry.key);
        final Object? v = entry.value;
        if (v is List || v is Map) {
          top.pendingKeyHash = kHash;
          top.waitingForChild = true;
          push(v as Object);
          pushed = true;
          break;
        }
        top.foldEntry(kHash, _primitiveHash(v));
      }
      if (!pushed) {
        stack.removeLast();
        lastHash = _mixHash(
          top.xorAcc ^ ((top.sumAcc * 31) & 0x3fffffff),
          top.length ^ 0x2468ace0,
        );
      }
    }
  }

  return lastHash;
}

/// Tests deep JSON structural equality between [rootA] and [rootB] in `O(1)`
/// native call-stack space (order-sensitive on `List`, order-independent on
/// `Map`, and numeric-value-consistent across VM, WebAssembly, and JavaScript).
bool jsonStructuralEquals(Object? rootA, Object? rootB) {
  if (identical(rootA, rootB)) {
    return true;
  }
  if (rootA is! List && rootA is! Map) {
    return _primitiveEquals(rootA, rootB);
  }
  if (rootB is! List && rootB is! Map) {
    return false;
  }

  final worklist = <(Object?, Object?)>[(rootA, rootB)];
  while (worklist.isNotEmpty) {
    final (a, b) = worklist.removeLast();
    if (identical(a, b)) {
      continue;
    }
    if (a is List) {
      if (b is! List || a.length != b.length) {
        return false;
      }
      for (var i = 0; i < a.length; i++) {
        worklist.add((a[i], b[i]));
      }
    } else if (a is Map) {
      if (b is! Map || a.length != b.length) {
        return false;
      }
      for (final entry in a.entries) {
        final key = entry.key;
        if (!b.containsKey(key)) {
          return false;
        }
        worklist.add((entry.value, b[key]));
      }
    } else if (!_primitiveEquals(a, b)) {
      return false;
    }
  }
  return true;
}

/// Creates a `LinkedHashSet<Object?>` using [jsonStructuralEquals] and
/// [jsonStructuralHash] for `O(1)` amortized structural JSON deduplication.
Set<Object?> createJsonStructuralSet() => LinkedHashSet<Object?>(
  equals: jsonStructuralEquals,
  hashCode: jsonStructuralHash,
  isValidKey: (_) => true,
);

/// Scans [jsonTree] in `O(1)` native call-stack space and returns `true` if any
/// `String` value or `Map` key contains one of the 66 Unicode noncharacters.
bool containsUnicodeNoncharacter(Object? jsonTree) {
  if (jsonTree is String) {
    return _stringHasNoncharacter(jsonTree);
  }
  if (jsonTree is! List && jsonTree is! Map) {
    return false;
  }

  final stack = <Object>[jsonTree!];
  while (stack.isNotEmpty) {
    final current = stack.removeLast();
    if (current is List) {
      for (var i = 0; i < current.length; i++) {
        final Object? elem = current[i];
        if (elem is String) {
          if (_stringHasNoncharacter(elem)) {
            return true;
          }
        } else if (elem is List || elem is Map) {
          stack.add(elem as Object);
        }
      }
    } else if (current is Map) {
      for (final entry in current.entries) {
        final Object? k = entry.key;
        if (k is String && _stringHasNoncharacter(k)) {
          return true;
        }
        final Object? v = entry.value;
        if (v is String) {
          if (_stringHasNoncharacter(v)) {
            return true;
          }
        } else if (v is List || v is Map) {
          stack.add(v as Object);
        }
      }
    }
  }
  return false;
}

bool _stringHasNoncharacter(String s) {
  var i = 0;
  final len = s.length;
  while (i < len) {
    final cu = s.codeUnitAt(i);
    if (cu < 0xD800) {
      i++;
      continue;
    }
    if (cu <= 0xDBFF && i + 1 < len) {
      final low = s.codeUnitAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        final cp = 0x10000 + ((cu - 0xD800) << 10) + (low - 0xDC00);
        if ((cp & 0xFFFE) == 0xFFFE) {
          return true;
        }
        i += 2;
        continue;
      }
    }
    if ((cu >= 0xFDD0 && cu <= 0xFDEF) || (cu & 0xFFFE) == 0xFFFE) {
      return true;
    }
    i++;
  }
  return false;
}

bool _isSnapshottableContainer(Object? v) =>
    (v is List && v is! TypedData) || v is Map;

bool _isContainerOrFrozenEntries(Object? v) =>
    (v is List && v is! TypedData) || v is Map || v is _FrozenRawMapEntries;

final class _FrozenRawMapEntries {
  final List<(Object?, Object?)> entries;

  const _FrozenRawMapEntries(this.entries);
}

sealed class _SnapshotFrame {}

final class _SnapshotListFrame extends _SnapshotFrame {
  final List<dynamic> source;
  final List<Object?> out = <Object?>[];
  int index = 0;

  _SnapshotListFrame(this.source);
}

final class _SnapshotMapFrame extends _SnapshotFrame {
  final Map<dynamic, dynamic> source;
  final Iterator<MapEntry<dynamic, dynamic>> iterator;
  final Map<String, Object?> stringMap = <String, Object?>{};
  List<(Object?, Object?)>? rawEntries;
  MapEntry<dynamic, dynamic>? pendingEntry;

  _SnapshotMapFrame(this.source) : iterator = source.entries.iterator;

  bool get hasNonStandardKeys => rawEntries != null;

  void recordEntry(Object? key, Object? value) {
    if (rawEntries != null) {
      rawEntries!.add((key, value));
      return;
    }
    if (key is! String || stringMap.containsKey(key)) {
      rawEntries = <(Object?, Object?)>[
        for (final e in stringMap.entries) (e.key, e.value),
        (key, value),
      ];
      stringMap.clear();
      return;
    }
    stringMap[key] = value;
  }
}

void _deliverSnapshotChild(_SnapshotFrame parent, Object child) {
  if (parent is _SnapshotListFrame) {
    parent.out.add(child);
    parent.index++;
  } else if (parent is _SnapshotMapFrame) {
    parent.recordEntry(parent.pendingEntry!.key, child);
    parent.pendingEntry = null;
  }
}

sealed class _NormFrame {}

final class _NormListFrame extends _NormFrame {
  final List<dynamic> source;
  final List<Object?> out = <Object?>[];
  int index = 0;

  _NormListFrame(this.source);
}

final class _NormMapFrame extends _NormFrame {
  final Object identityKey;
  final Iterator<MapEntry<dynamic, dynamic>>? _mapIterator;
  final List<(Object?, Object?)>? _frozenEntries;
  int _frozenIndex = -1;
  final Map<String, Object?> out = <String, Object?>{};
  String? pendingKey;

  _NormMapFrame.fromMap(Map<dynamic, dynamic> source)
    : identityKey = source,
      _mapIterator = source.entries.iterator,
      _frozenEntries = null;

  _NormMapFrame.fromFrozen(_FrozenRawMapEntries frozen)
    : identityKey = frozen,
      _mapIterator = null,
      _frozenEntries = frozen.entries;

  bool moveNext() {
    if (_mapIterator != null) {
      return _mapIterator.moveNext();
    }
    _frozenIndex++;
    return _frozenIndex < _frozenEntries!.length;
  }

  Object? get currentKey => _mapIterator != null
      ? _mapIterator.current.key
      : _frozenEntries![_frozenIndex].$1;

  Object? get currentValue => _mapIterator != null
      ? _mapIterator.current.value
      : _frozenEntries![_frozenIndex].$2;
}

void _deliverNormalizedChild(_NormFrame parent, Object child) {
  if (parent is _NormListFrame) {
    parent.out.add(child);
  } else if (parent is _NormMapFrame) {
    parent.out[parent.pendingKey!] = child;
    parent.pendingKey = null;
  }
}

sealed class _HashFrame {}

final class _ListHashFrame extends _HashFrame {
  final List<dynamic> list;
  int index = 0;
  int acc = 0x051f3a9d;
  bool waitingForChild = false;

  _ListHashFrame(this.list);
}

final class _MapHashFrame extends _HashFrame {
  final Iterator<MapEntry<dynamic, dynamic>> iterator;
  final int length;
  int xorAcc = 0;
  int sumAcc = 0;
  int pendingKeyHash = 0;
  bool waitingForChild = false;

  _MapHashFrame(this.iterator, this.length);

  void foldEntry(int keyHash, int valHash) {
    final entryHash = _mixHash(keyHash ^ 0x1b873593, valHash);
    xorAcc ^= entryHash;
    sumAcc = (sumAcc + entryHash) & 0x3fffffff;
  }
}

int _mixHash(int h1, int h2) {
  var h = ((h1 * 31) + h2) & 0x3fffffff;
  h = ((h ^ (h >>> 15)) * 0x119de1f3) & 0x3fffffff;
  return h ^ (h >>> 13);
}

int _primitiveHash(Object? v) {
  if (v == null) {
    return 0x1010101;
  }
  if (v is bool) {
    return v ? 0x1234567 : 0x7654321;
  }
  if (v is num) {
    if (v == 0) {
      return 0;
    }
    if (v is double &&
        v.truncateToDouble() == v &&
        v.abs() <= 9007199254740991.0) {
      return v.toInt().hashCode & 0x3fffffff;
    }
    return v.hashCode & 0x3fffffff;
  }
  return v.hashCode & 0x3fffffff;
}

bool _primitiveEquals(Object? a, Object? b) {
  if (identical(a, b)) {
    return true;
  }
  if (a == null || b == null) {
    return false;
  }
  if (a is num && b is num) {
    return a == b;
  }
  return a == b;
}
