/// Structural and blank-node-isomorphic JSON-LD comparator for W3C JSON-LD 1.1
/// conformance test suites (`expand`, `fromRdf`, `remote-doc`, `compact`, and
/// `flatten`).
library;

enum _ValueSlot { regular, id, type, language, propertyKey }

/// Compares [actual] against [expected] under W3C JSON-LD 1.1 test-suite rules.
///
/// - Numeric scalars (`int` / `double`) compare by mathematical IEEE-754 value.
/// - `@language` string values outside `@type: @json` compare ASCII
///   case-insensitively.
/// - Inside `{"@type": "@json", "@value": ...}`, `@value` compares as raw JSON
///   (exact array order, exact string casing, and literal `"_:..."` strings).
/// - Outside `@type: @json`, arrays compare in exact index order when
///   [ordered] is `true`, inside `@context`, or when the array is the direct
///   value of `@list`, and order-independently otherwise.
/// - When [allowBlankNodeBijection] is `true` (`fromRdf`), `"_:..."` identifiers
///   in `@id`, `@type`, and non-keyword property-key slots outside
///   `@type: @json` match up to a consistent document-wide 1-to-1 bijection
///   using continuation-passing backtracking.
bool jsonLdEquals(
  Object? actual,
  Object? expected, {
  required bool ordered,
  bool allowBlankNodeBijection = false,
}) {
  final state = _MatchState(
    ordered: ordered,
    allowBlankNodeBijection: allowBlankNodeBijection,
  );
  return _matchValue(
    actual,
    expected,
    state: state,
    slot: _ValueSlot.regular,
    inJsonLiteral: false,
    inContext: false,
    forceOrderedArray: false,
    next: _alwaysTrue,
  );
}

bool _alwaysTrue() => true;

final class _MatchState {
  final bool ordered;
  final bool allowBlankNodeBijection;
  final Map<String, String> forwardBnodes = <String, String>{};
  final Map<String, String> reverseBnodes = <String, String>{};

  _MatchState({required this.ordered, required this.allowBlankNodeBijection});
}

bool _matchValue(
  Object? a,
  Object? b, {
  required _MatchState state,
  required _ValueSlot slot,
  required bool inJsonLiteral,
  required bool inContext,
  required bool forceOrderedArray,
  required bool Function() next,
}) {
  if (a == null || b == null) {
    return a == null && b == null && next();
  }
  if (a is bool || b is bool) {
    return a is bool && b is bool && a == b && next();
  }
  if (a is num || b is num) {
    if (a is! num || b is! num) {
      return false;
    }
    if (a.isNaN || b.isNaN) {
      return false;
    }
    return a == b && next();
  }
  if (a is String || b is String) {
    if (a is! String || b is! String) {
      return false;
    }
    return _matchString(
      a,
      b,
      state: state,
      slot: slot,
      inJsonLiteral: inJsonLiteral,
      next: next,
    );
  }
  if (a is List || b is List) {
    if (a is! List<Object?> || b is! List<Object?>) {
      return false;
    }
    if (a.length != b.length) {
      return false;
    }
    final elementSlot = (!inJsonLiteral && slot == _ValueSlot.type)
        ? _ValueSlot.type
        : _ValueSlot.regular;
    if (inJsonLiteral || inContext || state.ordered || forceOrderedArray) {
      return _matchOrderedList(
        a,
        b,
        index: 0,
        state: state,
        elementSlot: elementSlot,
        inJsonLiteral: inJsonLiteral,
        inContext: inContext,
        next: next,
      );
    }
    return _matchUnorderedList(
      a,
      b,
      state: state,
      elementSlot: elementSlot,
      next: next,
    );
  }
  if (a is Map || b is Map) {
    if (a is! Map<String, Object?> || b is! Map<String, Object?>) {
      return false;
    }
    if (a.length != b.length) {
      return false;
    }
    return _matchMap(
      a,
      b,
      state: state,
      inJsonLiteral: inJsonLiteral,
      inContext: inContext,
      next: next,
    );
  }
  return false;
}

bool _matchString(
  String a,
  String b, {
  required _MatchState state,
  required _ValueSlot slot,
  required bool inJsonLiteral,
  required bool Function() next,
}) {
  if (!inJsonLiteral && slot == _ValueSlot.language) {
    return _asciiLower(a) == _asciiLower(b) && next();
  }

  if (!inJsonLiteral &&
      state.allowBlankNodeBijection &&
      (slot == _ValueSlot.id ||
          slot == _ValueSlot.type ||
          slot == _ValueSlot.propertyKey)) {
    final aIsBnode = a.startsWith('_:');
    final bIsBnode = b.startsWith('_:');
    if (aIsBnode != bIsBnode) {
      return false;
    }
    if (aIsBnode) {
      final existingForward = state.forwardBnodes[a];
      final existingReverse = state.reverseBnodes[b];
      if (existingForward != null || existingReverse != null) {
        return existingForward == b && existingReverse == a && next();
      }
      state.forwardBnodes[a] = b;
      state.reverseBnodes[b] = a;
      if (next()) {
        return true;
      }
      state.forwardBnodes.remove(a);
      state.reverseBnodes.remove(b);
      return false;
    }
  }

  return a == b && next();
}

bool _matchOrderedList(
  List<Object?> a,
  List<Object?> b, {
  required int index,
  required _MatchState state,
  required _ValueSlot elementSlot,
  required bool inJsonLiteral,
  required bool inContext,
  required bool Function() next,
}) {
  if (index >= a.length) {
    return next();
  }
  return _matchValue(
    a[index],
    b[index],
    state: state,
    slot: elementSlot,
    inJsonLiteral: inJsonLiteral,
    inContext: inContext,
    forceOrderedArray: false,
    next: () => _matchOrderedList(
      a,
      b,
      index: index + 1,
      state: state,
      elementSlot: elementSlot,
      inJsonLiteral: inJsonLiteral,
      inContext: inContext,
      next: next,
    ),
  );
}

bool _matchUnorderedList(
  List<Object?> a,
  List<Object?> b, {
  required _MatchState state,
  required _ValueSlot elementSlot,
  required bool Function() next,
}) {
  final n = a.length;
  if (n == 0) {
    return next();
  }

  if (!state.allowBlankNodeBijection) {
    // Pure context-free bipartite matching when blank-node labels are fixed.
    final compat = List<List<int>>.generate(n, (i) {
      final row = <int>[];
      for (var j = 0; j < n; j++) {
        if (_matchValue(
          a[i],
          b[j],
          state: state,
          slot: elementSlot,
          inJsonLiteral: false,
          inContext: false,
          forceOrderedArray: false,
          next: _alwaysTrue,
        )) {
          row.add(j);
        }
      }
      return row;
    }, growable: false);

    for (final row in compat) {
      if (row.isEmpty) {
        return false;
      }
    }

    // Order rows from fewest candidates to most candidates.
    final order = List<int>.generate(n, (i) => i)
      ..sort((i, j) => compat[i].length.compareTo(compat[j].length));
    final usedB = List<bool>.filled(n, false);

    bool assign(int step) {
      if (step >= n) {
        return true;
      }
      final ai = order[step];
      for (final bj in compat[ai]) {
        if (!usedB[bj]) {
          usedB[bj] = true;
          if (assign(step + 1)) {
            return true;
          }
          usedB[bj] = false;
        }
      }
      return false;
    }

    return assign(0) && next();
  }

  // With blank-node bijection enabled, match ground elements first so
  // backtracking only branches across blank-node-bearing items.
  final order = List<int>.generate(n, (i) => i)
    ..sort((i, j) {
      final aHasBnode = _containsBlankNodeToken(a[i]) ? 1 : 0;
      final bHasBnode = _containsBlankNodeToken(a[j]) ? 1 : 0;
      return aHasBnode.compareTo(bHasBnode);
    });
  final usedB = List<bool>.filled(n, false);

  bool search(int step) {
    if (step >= n) {
      return next();
    }
    final ai = order[step];
    for (var bj = 0; bj < n; bj++) {
      if (usedB[bj]) {
        continue;
      }
      usedB[bj] = true;
      final matched = _matchValue(
        a[ai],
        b[bj],
        state: state,
        slot: elementSlot,
        inJsonLiteral: false,
        inContext: false,
        forceOrderedArray: false,
        next: () => search(step + 1),
      );
      usedB[bj] = false;
      if (matched) {
        return true;
      }
    }
    return false;
  }

  return search(0);
}

bool _matchMap(
  Map<String, Object?> a,
  Map<String, Object?> b, {
  required _MatchState state,
  required bool inJsonLiteral,
  required bool inContext,
  required bool Function() next,
}) {
  if (inJsonLiteral) {
    for (final k in a.keys) {
      if (!b.containsKey(k)) {
        return false;
      }
    }
    final keys = a.keys.toList(growable: false);
    bool matchJsonEntries(int idx) {
      if (idx >= keys.length) {
        return next();
      }
      final k = keys[idx];
      return _matchValue(
        a[k],
        b[k],
        state: state,
        slot: _ValueSlot.regular,
        inJsonLiteral: true,
        inContext: false,
        forceOrderedArray: true,
        next: () => matchJsonEntries(idx + 1),
      );
    }

    return matchJsonEntries(0);
  }

  final isJsonValueObjA = _isJsonLiteralValueObject(a);
  final isJsonValueObjB = _isJsonLiteralValueObject(b);
  if (isJsonValueObjA != isJsonValueObjB) {
    return false;
  }

  final fixedKeys = <String>[];
  final bnodeKeysA = <String>[];
  for (final k in a.keys) {
    if (state.allowBlankNodeBijection && k.startsWith('_:')) {
      bnodeKeysA.add(k);
    } else {
      if (!b.containsKey(k)) {
        return false;
      }
      fixedKeys.add(k);
    }
  }

  final bnodeKeysB = <String>[];
  if (state.allowBlankNodeBijection) {
    for (final k in b.keys) {
      if (k.startsWith('_:')) {
        bnodeKeysB.add(k);
      }
    }
    if (bnodeKeysA.length != bnodeKeysB.length) {
      return false;
    }
  }

  // Order fixed keys so `@id` and `@type` bind blank-node identifiers first.
  fixedKeys.sort((x, y) => _keyPriority(x).compareTo(_keyPriority(y)));

  bool matchBnodeEntries(int idx, List<bool> usedBKeys) {
    if (idx >= bnodeKeysA.length) {
      return next();
    }
    final ka = bnodeKeysA[idx];
    for (var j = 0; j < bnodeKeysB.length; j++) {
      if (usedBKeys[j]) {
        continue;
      }
      final kb = bnodeKeysB[j];
      usedBKeys[j] = true;
      final ok = _matchString(
        ka,
        kb,
        state: state,
        slot: _ValueSlot.propertyKey,
        inJsonLiteral: false,
        next: () => _matchValue(
          a[ka],
          b[kb],
          state: state,
          slot: _ValueSlot.regular,
          inJsonLiteral: false,
          inContext: inContext,
          forceOrderedArray: false,
          next: () => matchBnodeEntries(idx + 1, usedBKeys),
        ),
      );
      usedBKeys[j] = false;
      if (ok) {
        return true;
      }
    }
    return false;
  }

  bool matchFixedEntries(int idx) {
    if (idx >= fixedKeys.length) {
      if (bnodeKeysA.isEmpty) {
        return next();
      }
      return matchBnodeEntries(0, List<bool>.filled(bnodeKeysB.length, false));
    }
    final k = fixedKeys[idx];
    final childInJson = isJsonValueObjA && k == '@value';
    final childInContext = !childInJson && (inContext || k == '@context');
    final childSlot = childInContext
        ? _ValueSlot.regular
        : switch (k) {
            '@id' => _ValueSlot.id,
            '@type' => _ValueSlot.type,
            '@language' => _ValueSlot.language,
            _ => _ValueSlot.regular,
          };
    return _matchValue(
      a[k],
      b[k],
      state: state,
      slot: childSlot,
      inJsonLiteral: childInJson,
      inContext: childInContext,
      forceOrderedArray: k == '@list' || childInJson || childInContext,
      next: () => matchFixedEntries(idx + 1),
    );
  }

  return matchFixedEntries(0);
}

int _keyPriority(String key) => switch (key) {
  '@id' => 0,
  '@type' => 1,
  _ => 2,
};

bool _isJsonLiteralValueObject(Map<String, Object?> map) {
  if (!map.containsKey('@value')) {
    return false;
  }
  final t = map['@type'];
  if (t == '@json') {
    return true;
  }
  return t is List<Object?> && t.length == 1 && t.single == '@json';
}

bool _containsBlankNodeToken(Object? root) {
  final stack = <Object?>[root];
  while (stack.isNotEmpty) {
    final cur = stack.removeLast();
    if (cur is String) {
      if (cur.startsWith('_:')) {
        return true;
      }
    } else if (cur is List<Object?>) {
      stack.addAll(cur);
    } else if (cur is Map<String, Object?>) {
      final isJsonObj = _isJsonLiteralValueObject(cur);
      for (final entry in cur.entries) {
        if (entry.key.startsWith('_:')) {
          return true;
        }
        if (isJsonObj && entry.key == '@value') {
          continue;
        }
        stack.add(entry.value);
      }
    }
  }
  return false;
}

String _asciiLower(String s) {
  StringBuffer? buf;
  for (var i = 0; i < s.length; i++) {
    final cu = s.codeUnitAt(i);
    if (cu >= 0x41 && cu <= 0x5A) {
      buf ??= StringBuffer()..write(s.substring(0, i));
      buf.writeCharCode(cu + 0x20);
    } else {
      buf?.writeCharCode(cu);
    }
  }
  return buf?.toString() ?? s;
}
