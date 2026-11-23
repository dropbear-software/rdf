import '../codec/char_classes.dart';
import '../model.dart';

/// W3C RDFC-1.0 Section 4.5 Blank Node Identifier Issuer keyed by dense
/// `0..B-1` blank-node IDs.
///
/// Backed by an insertion-ordered `Map<int, String>` (`LinkedHashMap`) so
/// canonical issuance order is preserved directly by [issuedDenseIds] and
/// cloning temporary `'b'` issuers via [copy] runs in `O(t)` time and memory
/// (where `t` is the number of identifiers issued along the active gossip
/// path, rather than total blank nodes `B` in the dataset).
final class IdentifierIssuer {
  /// Unprefixed identifier stem (`'c14n'` or `'b'`, without leading `'_:'`).
  final String prefix;

  int _counter;
  final Map<int, String> _issued;

  /// Creates an empty [IdentifierIssuer] with [prefix] and counter `0`.
  IdentifierIssuer(this.prefix) : _counter = 0, _issued = <int, String>{};

  IdentifierIssuer._copy(this.prefix, this._counter, this._issued);

  /// Whether [denseId] has already been issued an identifier by this issuer.
  bool hasIssued(int denseId) => _issued.containsKey(denseId);

  /// Returns the identifier previously issued to [denseId], or `null` if
  /// unissued.
  String? lookup(int denseId) => _issued[denseId];

  /// Returns the existing identifier for [denseId] if already issued, or
  /// assigns and records `'$prefix$_counter'` before incrementing `_counter`.
  String issue(int denseId) {
    final existing = _issued[denseId];
    if (existing != null) {
      return existing;
    }
    final assigned = '$prefix${_counter++}';
    _issued[denseId] = assigned;
    return assigned;
  }

  /// Dense blank-node IDs in the exact order their identifiers were issued.
  Iterable<int> get issuedDenseIds => _issued.keys;

  /// Total number of distinct blank nodes issued an identifier by this issuer.
  int get issuedCount => _issued.length;

  /// Returns an independent `O(issuedCount)` clone preserving [prefix],
  /// counter state, and issuance order.
  IdentifierIssuer copy() =>
      IdentifierIssuer._copy(prefix, _counter, Map<int, String>.of(_issued));
}

/// Assigns collision-safe unprefixed W3C `BLANK_NODE_LABEL` input identifiers
/// to [nodesByDenseId] using two passes.
///
/// Pass 1 reserves valid, unclaimed [BlankNode.debugLabel] strings so an
/// explicit `BlankNode('b0')` appearing later in encounter order is never
/// shadowed by an earlier unlabeled `BlankNode()` (from Turtle or TriG `[]`).
/// Pass 2 assigns sequential `'b0'`, `'b1'`, ... fallbacks to remaining blank
/// nodes whose [BlankNode.debugLabel] is `null`, syntactically invalid, or a
/// duplicate of an earlier label.
List<String> buildInputBlankNodeIdentifiers(List<BlankNode> nodesByDenseId) {
  final count = nodesByDenseId.length;
  if (count == 0) {
    return const <String>[];
  }

  final assigned = List<String?>.filled(count, null);
  final used = <String>{};

  for (var id = 0; id < count; id++) {
    final candidate = nodesByDenseId[id].debugLabel;
    if (candidate != null &&
        isValidBlankNodeLabel(candidate) &&
        used.add(candidate)) {
      assigned[id] = candidate;
    }
  }

  var nextFallback = 0;
  for (var id = 0; id < count; id++) {
    if (assigned[id] != null) {
      continue;
    }
    while (true) {
      final fallback = 'b${nextFallback++}';
      if (used.add(fallback)) {
        assigned[id] = fallback;
        break;
      }
    }
  }

  return List<String>.generate(count, (i) => assigned[i]!, growable: false);
}
