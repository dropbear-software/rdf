// Columnar `Int32List` tuple store and flat array-chained hash indexes for
// semi-naive saturation and subgraph homomorphism queries.
//
// Replacing boxed Dart `(RdfTerm, RdfTerm, RdfTerm)` sets and nested
// `Map<RdfTerm, Set<...>>` indexes with contiguous `Int32List` columns (`_sCol`,
// `_pCol`, `_oCol`) and 1-based bucket chains (`_IntBucketTable`) serves two
// purposes:
// 1. **Append-only semi-naive log:** Row indices `0 .. length - 1` double as the
//    saturation worklist (`[deltaStart, deltaEnd)`), avoiding separate queue
//    allocations.
// 2. **Cross-runtime determinism & compact heap footprint:** Every hash uses
//    30-bit SMI-safe `mix30` arithmetic (`hash30.dart`) and every chain walk
//    re-verifies exact integer column equality, guaranteeing identical
//    iteration order and zero collision aliasing on `vm`, `dart2js`, and
//    `dart2wasm`.

import 'dart:typed_data';

import '../hash30.dart';
import 'reasoner_types.dart';

/// Power-of-two flat array-chained hash table mapping row indices `0 .. length
/// - 1` through 1-based bucket heads.
///
/// Both [_buckets] and [_next] store **1-based** row offsets (`0` = empty
/// sentinel, `row + 1` = 0-based `row`) so newly allocated zero-filled
/// [Int32List] buffers represent empty buckets without an extra `fillRange(-1)`
/// pass. Subtracting `1` in [firstRow] and [nextRow] converts `0` back to `-1`.
///
/// Row capacity ([growRows]) and bucket count ([rehash] at 75% load factor)
/// grow independently because multiple distinct rows can share a key in the
/// non-unique `(p, s)`, `(p, o)`, and `p` secondary indexes.
final class _IntBucketTable {
  Int32List _buckets;
  Int32List _next;
  int _mask;
  int _resizeThreshold;

  _IntBucketTable(int initialBucketPowerOfTwo, int initialRowCapacity)
    : _buckets = Int32List(initialBucketPowerOfTwo),
      _next = Int32List(initialRowCapacity),
      _mask = initialBucketPowerOfTwo - 1,
      _resizeThreshold = (initialBucketPowerOfTwo * 3) >> 2;

  /// Returns the head row index (`>= 0`) for [hash], or `-1` if the bucket is
  /// empty.
  int firstRow(int hash) => _buckets[hash & _mask] - 1;

  /// Returns the next chained row index (`>= 0`) after [row], or `-1` at the
  /// end of the bucket chain.
  int nextRow(int row) => _next[row] - 1;

  /// Prepends [row] to the head of bucket `hash & _mask` in `O(1)`.
  void linkRow(int row, int hash) {
    final b = hash & _mask;
    _next[row] = _buckets[b];
    _buckets[b] = row + 1;
  }

  /// Expands the per-row `_next` link array to [newRowCapacity] when
  /// [FactStore] doubles its row columns, preserving existing links `0 ..
  /// activeLength - 1`.
  void growRows(int newRowCapacity, int activeLength) {
    final next = Int32List(newRowCapacity);
    next.setRange(0, activeLength, _next);
    _next = next;
  }

  /// Returns `true` when [activeLength] exceeds the 75% bucket load threshold.
  bool needsRehash(int activeLength) => activeLength > _resizeThreshold;

  /// Doubles [_buckets] and rebuilds all chains for `0 .. activeLength - 1`
  /// using [hashRow].
  void rehash(int activeLength, int Function(int row) hashRow) {
    final newBucketLen = _buckets.length << 1;
    final newMask = newBucketLen - 1;
    final newBuckets = Int32List(newBucketLen);
    final next = _next;
    for (var r = 0; r < activeLength; r++) {
      final b = hashRow(r) & newMask;
      next[r] = newBuckets[b];
      newBuckets[b] = r + 1;
    }
    _buckets = newBuckets;
    _mask = newMask;
    _resizeThreshold = (newBucketLen * 3) >> 2;
  }
}

/// Returns the smallest power of two `>= max(16, minVal)`.
int _nextPowerOfTwoAtLeast(int minVal) {
  var cap = 16;
  while (cap < minVal) {
    cap <<= 1;
  }
  return cap;
}

/// Append-only columnar `(int s, int p, int o)` tuple store backed by parallel
/// [Int32List] arrays and 30-bit flat array-chained hash indexes.
///
/// Deduplicates `(s, p, o)` tuples and indexes `(p, s)`, `(p, o)`, and `p`
/// chains with exact column-equality verification on every chain walk so 30-bit
/// hash collisions never cross-wire unrelated terms across `vm`, `dart2js`, and
/// `dart2wasm`.
final class FactStore {
  /// Optional cap on derived tuples added with `isDerived: true`.
  final int? maxDerivedTuples;

  final int _hashMask;

  Int32List _sCol;
  Int32List _pCol;
  Int32List _oCol;
  int _length = 0;
  int _derivedCount = 0;

  final _IntBucketTable _spoTable;
  final _IntBucketTable _psTable;
  final _IntBucketTable _poTable;
  final _IntBucketTable _pTable;

  /// Creates an empty [FactStore] with optional [maxDerivedTuples] ceiling.
  ///
  /// [hashMask] defaults to `0x3fffffff` (full 30-bit hash range) and can be
  /// narrowed in tests (for example, `0x3`) to force deterministic multi-way
  /// hash collisions across all index tables and rehashes.
  FactStore({
    this.maxDerivedTuples,
    int initialCapacity = 64,
    int hashMask = 0x3fffffff,
  }) : assert(initialCapacity > 0),
       _hashMask = hashMask & 0x3fffffff,
       _sCol = Int32List(initialCapacity),
       _pCol = Int32List(initialCapacity),
       _oCol = Int32List(initialCapacity),
       _spoTable = _IntBucketTable(
         _nextPowerOfTwoAtLeast(initialCapacity * 2),
         initialCapacity,
       ),
       _psTable = _IntBucketTable(
         _nextPowerOfTwoAtLeast(initialCapacity * 2),
         initialCapacity,
       ),
       _poTable = _IntBucketTable(
         _nextPowerOfTwoAtLeast(initialCapacity * 2),
         initialCapacity,
       ),
       _pTable = _IntBucketTable(
         _nextPowerOfTwoAtLeast(initialCapacity),
         initialCapacity,
       );

  /// Total number of distinct `(s, p, o)` tuples stored (`0 .. length - 1`).
  int get length => _length;

  /// Number of distinct tuples inserted with `isDerived: true`.
  int get derivedCount => _derivedCount;

  /// Subject ID at [row] (`0 <= row < length`).
  int subjectAt(int row) => _sCol[row];

  /// Predicate ID at [row] (`0 <= row < length`).
  int predicateAt(int row) => _pCol[row];

  /// Object ID at [row] (`0 <= row < length`).
  int objectAt(int row) => _oCol[row];

  int _hashSpo(int s, int p, int o) => mix30(s, mix30(p, o)) & _hashMask;

  int _hashPs(int p, int s) => mix30(p, s) & _hashMask;

  int _hashPo(int p, int o) => mix30(p, o) & _hashMask;

  int _hashP(int p) => mix30(0x27d4eb2f, p) & _hashMask;

  /// Returns `true` if `(s, p, o)` is present in this store.
  bool contains(int s, int p, int o) =>
      _containsWithHash(s, p, o, _hashSpo(s, p, o));

  /// Walks the `_spoTable` bucket chain for precomputed [spoHash] and verifies
  /// exact `(s, p, o)` column equality so colliding 30-bit hashes never alias.
  bool _containsWithHash(int s, int p, int o, int spoHash) {
    var row = _spoTable.firstRow(spoHash);
    while (row >= 0) {
      if (_sCol[row] == s && _pCol[row] == p && _oCol[row] == o) {
        return true;
      }
      row = _spoTable.nextRow(row);
    }
    return false;
  }

  /// Inserts `(s, p, o)` as a seeded (non-derived) tuple without incrementing
  /// [derivedCount]. Returns `true` if newly added.
  bool addSeed(int s, int p, int o) => add(s, p, o, isDerived: false);

  /// Inserts `(s, p, o)`, returning `true` if newly added or `false` if already
  /// present.
  ///
  /// When [isDerived] is `true` and `(s, p, o)` is not yet present, increments
  /// [derivedCount] and throws [ReasonerComplexityException] (without mutating
  /// the store) if [maxDerivedTuples] would be exceeded.
  bool add(int s, int p, int o, {bool isDerived = true}) {
    final spoHash = _hashSpo(s, p, o);
    if (_containsWithHash(s, p, o, spoHash)) {
      return false;
    }

    if (isDerived) {
      final nextDerived = _derivedCount + 1;
      final limit = maxDerivedTuples;
      if (limit != null && nextDerived > limit) {
        throw ReasonerComplexityException(
          'maxDerivedTuples',
          limit,
          nextDerived,
        );
      }
      _derivedCount = nextDerived;
    }

    final row = _length;
    if (row == _sCol.length) {
      _growRowColumns(row << 1);
    }

    _sCol[row] = s;
    _pCol[row] = p;
    _oCol[row] = o;
    final newLen = row + 1;
    _length = newLen;

    if (_spoTable.needsRehash(newLen)) {
      _spoTable.rehash(row, (r) => _hashSpo(_sCol[r], _pCol[r], _oCol[r]));
    }
    _spoTable.linkRow(row, spoHash);

    final psHash = _hashPs(p, s);
    if (_psTable.needsRehash(newLen)) {
      _psTable.rehash(row, (r) => _hashPs(_pCol[r], _sCol[r]));
    }
    _psTable.linkRow(row, psHash);

    final poHash = _hashPo(p, o);
    if (_poTable.needsRehash(newLen)) {
      _poTable.rehash(row, (r) => _hashPo(_pCol[r], _oCol[r]));
    }
    _poTable.linkRow(row, poHash);

    final pHash = _hashP(p);
    if (_pTable.needsRehash(newLen)) {
      _pTable.rehash(row, (r) => _hashP(_pCol[r]));
    }
    _pTable.linkRow(row, pHash);

    return true;
  }

  /// Doubles `_sCol`, `_pCol`, `_oCol`, and every index table's `_next` array
  /// to [newCap] when `_length == _sCol.length`.
  void _growRowColumns(int newCap) {
    final len = _length;
    final nextS = Int32List(newCap)..setRange(0, len, _sCol);
    final nextP = Int32List(newCap)..setRange(0, len, _pCol);
    final nextO = Int32List(newCap)..setRange(0, len, _oCol);
    _sCol = nextS;
    _pCol = nextP;
    _oCol = nextO;
    _spoTable.growRows(newCap, len);
    _psTable.growRows(newCap, len);
    _poTable.growRows(newCap, len);
    _pTable.growRows(newCap, len);
  }

  /// First row index with predicate [p], or `-1` if none exists.
  ///
  /// Valid while no mutating [add] call occurs on this store.
  int firstRowWithPredicate(int p) =>
      _advancePredicate(_pTable.firstRow(_hashP(p)), p);

  /// Next row index with predicate [p] after [currentRow], or `-1` at chain
  /// end.
  ///
  /// Valid while no mutating [add] call occurs on this store.
  int nextRowWithPredicate(int currentRow, int p) =>
      _advancePredicate(_pTable.nextRow(currentRow), p);

  /// Advances along `_pTable` from [startRow] until finding a row whose
  /// `_pCol[row] == p` (skipping rows that collided into the same bucket).
  int _advancePredicate(int startRow, int p) {
    var row = startRow;
    while (row >= 0) {
      if (_pCol[row] == p) {
        return row;
      }
      row = _pTable.nextRow(row);
    }
    return -1;
  }

  /// First row index matching `(p, s)`, or `-1` if none exists.
  ///
  /// Valid while no mutating [add] call occurs on this store.
  int firstRowWithPredicateSubject(int p, int s) =>
      _advancePs(_psTable.firstRow(_hashPs(p, s)), p, s);

  /// Next row index matching `(p, s)` after [currentRow], or `-1` at chain end.
  ///
  /// Valid while no mutating [add] call occurs on this store.
  int nextRowWithPredicateSubject(int currentRow, int p, int s) =>
      _advancePs(_psTable.nextRow(currentRow), p, s);

  /// Advances along `_psTable` from [startRow] until finding a row with exact
  /// `(_pCol[row] == p && _sCol[row] == s)`.
  int _advancePs(int startRow, int p, int s) {
    var row = startRow;
    while (row >= 0) {
      if (_pCol[row] == p && _sCol[row] == s) {
        return row;
      }
      row = _psTable.nextRow(row);
    }
    return -1;
  }

  /// First row index matching `(p, o)`, or `-1` if none exists.
  ///
  /// Valid while no mutating [add] call occurs on this store.
  int firstRowWithPredicateObject(int p, int o) =>
      _advancePo(_poTable.firstRow(_hashPo(p, o)), p, o);

  /// Next row index matching `(p, o)` after [currentRow], or `-1` at chain end.
  ///
  /// Valid while no mutating [add] call occurs on this store.
  int nextRowWithPredicateObject(int currentRow, int p, int o) =>
      _advancePo(_poTable.nextRow(currentRow), p, o);

  /// Advances along `_poTable` from [startRow] until finding a row with exact
  /// `(_pCol[row] == p && _oCol[row] == o)`.
  int _advancePo(int startRow, int p, int o) {
    var row = startRow;
    while (row >= 0) {
      if (_pCol[row] == p && _oCol[row] == o) {
        return row;
      }
      row = _poTable.nextRow(row);
    }
    return -1;
  }

  /// Appends all row indices with predicate [p] to [out] (safe to iterate while
  /// mutating this store).
  void collectRowsWithPredicate(int p, List<int> out) {
    var row = firstRowWithPredicate(p);
    while (row >= 0) {
      out.add(row);
      row = nextRowWithPredicate(row, p);
    }
  }

  /// Appends all object IDs `o` where `(s, p, o)` is present to [out] (safe to
  /// iterate while mutating this store).
  void collectObjects(int p, int s, List<int> out) {
    var row = firstRowWithPredicateSubject(p, s);
    while (row >= 0) {
      out.add(_oCol[row]);
      row = nextRowWithPredicateSubject(row, p, s);
    }
  }

  /// Appends all subject IDs `s` where `(s, p, o)` is present to [out] (safe to
  /// iterate while mutating this store).
  void collectSubjects(int p, int o, List<int> out) {
    var row = firstRowWithPredicateObject(p, o);
    while (row >= 0) {
      out.add(_sCol[row]);
      row = nextRowWithPredicateObject(row, p, o);
    }
  }
}
