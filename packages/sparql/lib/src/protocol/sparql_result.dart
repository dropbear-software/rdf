import 'dart:collection';

import 'package:rdf_dart/rdf_dart.dart'
    show
        Graph,
        Literal,
        RdfTerm,
        RdfVersionProfile,
        TripleTerm,
        findUnpairedSurrogateOffset;

/// Maps a W3C RDF 1.2 `version=` media parameter or `.srj` `"head"."version"`
/// string (`'1.1'`, `'1.2-basic'`, or `'1.2'`) to [RdfVersionProfile], or
/// `null` if unknown.
RdfVersionProfile? tryParseRdfVersionLabel(String label) => switch (label) {
  '1.1' => RdfVersionProfile.rdf11,
  '1.2-basic' => RdfVersionProfile.rdf12Basic,
  '1.2' => RdfVersionProfile.rdf12,
  _ => null,
};

RdfVersionProfile _termProfile(RdfTerm term) {
  if (term is TripleTerm) {
    return RdfVersionProfile.rdf12;
  }
  if (term is Literal && term.baseDirection != null) {
    return RdfVersionProfile.rdf12Basic;
  }
  return RdfVersionProfile.rdf11;
}

RdfVersionProfile _versionProfile(String? version) => version == null
    ? RdfVersionProfile.rdf11
    : (tryParseRdfVersionLabel(version) ?? RdfVersionProfile.rdf11);

RdfVersionProfile _maxProfile(RdfVersionProfile a, RdfVersionProfile b) =>
    a.index >= b.index ? a : b;

/// Closed union of query results returned by `SparqlQueryExecutor.query`.
///
/// Either a [SparqlResultsDocument] ([SparqlSelectResults] or
/// [SparqlAskResult]) or a [SparqlGraphResult].
sealed class SparqlQueryResult {
  const SparqlQueryResult._();
}

/// Closed union of W3C SPARQL 1.2 Query Results JSON (`.srj`) document types
/// ([SparqlSelectResults] and [SparqlAskResult]).
sealed class SparqlResultsDocument extends SparqlQueryResult {
  /// Unmodifiable list of metadata link URIs from `"head"."link"` (empty if
  /// omitted).
  final List<String> links;

  /// Optional SPARQL results version string from `"head"."version"`.
  final String? version;

  /// Lowest [RdfVersionProfile] capable of representing all RDF terms and any
  /// recognized [version] label in this document (`O(1)` memoized at
  /// construction).
  final RdfVersionProfile minimumProfile;

  SparqlResultsDocument._({
    required Iterable<String> links,
    required String? version,
  }) : links = _validateAndFreezeLinks(links),
       version = _validateVersion(version),
       minimumProfile = _versionProfile(version),
       super._();

  const SparqlResultsDocument._raw({
    required this.links,
    this.version,
    required this.minimumProfile,
  }) : super._();
}

/// Tabular variable-binding result set returned by a SPARQL `SELECT` query.
final class SparqlSelectResults extends SparqlResultsDocument {
  /// Unmodifiable ordered variable names from `"head"."vars"` (without leading
  /// `'?'` or `'$'` sigils).
  final List<String> variables;

  /// Unmodifiable list of slot-indexed [SparqlSolution] rows.
  final List<SparqlSolution> bindings;

  /// Creates an immutable [SparqlSelectResults] table.
  ///
  /// Allows `0` projected [variables] (`[]`), while requiring every variable
  /// name to be non-empty, unique, free of leading `'?'` or `'$'` sigils, and
  /// free of unpaired UTF-16 surrogates ([ArgumentError]). Rejects any binding
  /// key not declared in [variables] per W3C SRJ §3.2.1.
  factory SparqlSelectResults({
    required Iterable<String> variables,
    Iterable<Map<String, RdfTerm>> bindings = const <Map<String, RdfTerm>>[],
    Iterable<String> links = const <String>[],
    String? version,
  }) {
    final frozenLinks = _validateAndFreezeLinks(links);
    final validatedVersion = _validateVersion(version);

    final varList = <String>[];
    final columnIndex = <String, int>{};
    for (final variable in variables) {
      if (variable.isEmpty) {
        throw ArgumentError.value(
          variable,
          'variables',
          'SPARQL variable name must not be empty.',
        );
      }
      _checkNoVariableSigil(variable, 'variables');
      if (findUnpairedSurrogateOffset(variable) >= 0) {
        throw ArgumentError.value(
          variable,
          'variables',
          'SPARQL variable name contains an unpaired UTF-16 surrogate.',
        );
      }
      if (columnIndex.containsKey(variable)) {
        throw ArgumentError.value(
          variable,
          'variables',
          'Duplicate SPARQL variable name "$variable" in head.vars.',
        );
      }
      columnIndex[variable] = varList.length;
      varList.add(variable);
    }

    final frozenVars = varList.isEmpty
        ? const <String>[]
        : List<String>.unmodifiable(varList);
    final columnCount = frozenVars.length;
    final emptySolution = SparqlSolution._(columnIndex, const <RdfTerm?>[], 0);

    final rowList = <SparqlSolution>[];
    var maxTermProfile = RdfVersionProfile.rdf11;
    for (final row in bindings) {
      if (row.isEmpty) {
        rowList.add(emptySolution);
        continue;
      }
      List<RdfTerm?>? slots;
      var boundCount = 0;
      var hadOverwrite = false;
      for (final entry in row.entries) {
        final key = entry.key;
        _checkNoVariableSigil(key, 'bindings');
        final slot = columnIndex[key];
        if (slot == null) {
          throw ArgumentError.value(
            key,
            'bindings',
            'Binding variable "$key" is not declared in head.vars.',
          );
        }
        final targetSlots = slots ??= List<RdfTerm?>.filled(columnCount, null);
        if (targetSlots[slot] == null) {
          boundCount++;
        } else {
          hadOverwrite = true;
        }
        final term = entry.value;
        targetSlots[slot] = term;
        if (!hadOverwrite && maxTermProfile != RdfVersionProfile.rdf12) {
          maxTermProfile = _maxProfile(maxTermProfile, _termProfile(term));
        }
      }
      if (boundCount == 0 || slots == null) {
        rowList.add(emptySolution);
      } else {
        if (hadOverwrite && maxTermProfile != RdfVersionProfile.rdf12) {
          for (final term in slots) {
            if (term != null) {
              maxTermProfile = _maxProfile(maxTermProfile, _termProfile(term));
              if (maxTermProfile == RdfVersionProfile.rdf12) {
                break;
              }
            }
          }
        }
        rowList.add(SparqlSolution._(columnIndex, slots, boundCount));
      }
    }

    final frozenBindings = rowList.isEmpty
        ? const <SparqlSolution>[]
        : List<SparqlSolution>.unmodifiable(rowList);

    return SparqlSelectResults._raw(
      variables: frozenVars,
      bindings: frozenBindings,
      links: frozenLinks,
      version: validatedVersion,
      minimumProfile: _maxProfile(
        maxTermProfile,
        _versionProfile(validatedVersion),
      ),
    );
  }

  const SparqlSelectResults._raw({
    required this.variables,
    required this.bindings,
    required super.links,
    super.version,
    required super.minimumProfile,
  }) : super._raw();

  /// Whether [bindings] contains zero solution rows.
  bool get isEmpty => bindings.isEmpty;

  /// Whether [bindings] contains at least one solution row.
  bool get isNotEmpty => bindings.isNotEmpty;

  /// Number of solution rows in [bindings].
  int get length => bindings.length;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SparqlSelectResults &&
          version == other.version &&
          _listEquals(variables, other.variables) &&
          _listEquals(links, other.links) &&
          _listEquals(bindings, other.bindings));

  @override
  int get hashCode => Object.hash(
    Object.hashAll(variables),
    Object.hashAll(bindings),
    Object.hashAll(links),
    version,
  );

  @override
  String toString() =>
      'SparqlSelectResults(variables: $variables, rows: ${bindings.length})';
}

/// Boolean result document returned by a SPARQL `ASK` query.
final class SparqlAskResult extends SparqlResultsDocument {
  /// Boolean answer from `"boolean"`.
  final bool value;

  /// Creates an immutable [SparqlAskResult].
  ///
  /// Throws [ArgumentError] if [links] or [version] contains an unpaired UTF-16
  /// surrogate.
  SparqlAskResult(this.value, {super.links = const <String>[], super.version})
    : super._();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SparqlAskResult &&
          value == other.value &&
          version == other.version &&
          _listEquals(links, other.links));

  @override
  int get hashCode => Object.hash(value, Object.hashAll(links), version);

  @override
  String toString() =>
      'SparqlAskResult($value, links: $links, version: $version)';
}

/// RDF graph result returned by a SPARQL `CONSTRUCT` or `DESCRIBE` query via
/// `SparqlQueryExecutor.query`.
final class SparqlGraphResult extends SparqlQueryResult {
  /// Unmodifiable snapshot graph produced by `CONSTRUCT` or `DESCRIBE`.
  final Graph graph;

  /// Wraps [graph] as an unmodifiable [SparqlGraphResult].
  SparqlGraphResult(Graph graph) : graph = graph.asUnmodifiable(), super._();

  @override
  String toString() => 'SparqlGraphResult(triples: ${graph.length})';
}

/// Immutable, slot-indexed variable-binding row within a [SparqlSelectResults]
/// table.
///
/// Implements `Map<String, RdfTerm>` via [UnmodifiableMapBase] so callers can
/// perform `O(1)` variable lookups (`row['s']`) and Dart 3 map pattern matching
/// (`case {'s': IriTerm(:final iri)}`) without per-row `LinkedHashMap`
/// allocations.
///
/// Variable names omit leading SPARQL `'?'` and `'$'` sigils; passing a key
/// starting with `'?'` or `'$'` to [operator []], [containsKey], or [isBound]
/// throws [ArgumentError].
final class SparqlSolution extends UnmodifiableMapBase<String, RdfTerm> {
  /// Shared `LinkedHashMap<String, int>` populated in `"head"."vars"` order,
  /// serving both `O(1)` variable-to-slot lookup and ordered `keys`/`entries`
  /// iteration without duplicating the variable list per row.
  final Map<String, int> _columnIndex;

  /// Dense slot array aligned with [_columnIndex] (`null` = unbound), or
  /// `const <RdfTerm?>[]` when [_boundCount] is `0`.
  final List<RdfTerm?> _slots;

  final int _boundCount;

  const SparqlSolution._(this._columnIndex, this._slots, this._boundCount);

  @override
  int get length => _boundCount;

  @override
  bool get isEmpty => _boundCount == 0;

  @override
  bool get isNotEmpty => _boundCount != 0;

  @override
  RdfTerm? operator [](Object? key) {
    if (key is! String) {
      return null;
    }
    // Check leading '?'/'$' sigils BEFORE the `_boundCount == 0` fast path so
    // caller bugs like `row['?s']` fail consistently even on empty rows.
    _checkNoVariableSigil(key, 'key');
    if (_boundCount == 0) {
      return null;
    }
    final slot = _columnIndex[key];
    return slot == null ? null : _slots[slot];
  }

  @override
  bool containsKey(Object? key) {
    if (key is! String) {
      return false;
    }
    _checkNoVariableSigil(key, 'key');
    if (_boundCount == 0) {
      return false;
    }
    final slot = _columnIndex[key];
    return slot != null && _slots[slot] != null;
  }

  /// Returns `true` when [variable] is bound to an [RdfTerm] in this row.
  ///
  /// Throws [ArgumentError] if [variable] starts with `'?'` or `'$'`.
  bool isBound(String variable) {
    _checkNoVariableSigil(variable, 'variable');
    if (_boundCount == 0) {
      return false;
    }
    final slot = _columnIndex[variable];
    return slot != null && _slots[slot] != null;
  }

  @override
  Iterable<String> get keys {
    if (_boundCount == 0) {
      return const <String>[];
    }
    return _boundKeys();
  }

  Iterable<String> _boundKeys() sync* {
    for (final entry in _columnIndex.entries) {
      if (_slots[entry.value] != null) {
        yield entry.key;
      }
    }
  }

  @override
  Iterable<MapEntry<String, RdfTerm>> get entries {
    if (_boundCount == 0) {
      return const <MapEntry<String, RdfTerm>>[];
    }
    return _boundEntries();
  }

  Iterable<MapEntry<String, RdfTerm>> _boundEntries() sync* {
    for (final entry in _columnIndex.entries) {
      final term = _slots[entry.value];
      if (term != null) {
        yield MapEntry<String, RdfTerm>(entry.key, term);
      }
    }
  }

  /// Compares bound `(variable, RdfTerm)` pairs across [SparqlSolution]
  /// instances regardless of projected column order.
  ///
  /// Requires `other is SparqlSolution` (rather than arbitrary `Map`) to
  /// preserve `Object.==` symmetry against Dart's `LinkedHashMap` (whose `==`
  /// is identity-based), and uses direct `_columnIndex` lookups so comparisons
  /// like `row == {'?s': term}` return `false` without throwing.
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! SparqlSolution || _boundCount != other._boundCount) {
      return false;
    }
    if (_boundCount == 0) {
      return true;
    }
    // Fast path when comparing two rows from the same SparqlSelectResults.
    if (identical(_columnIndex, other._columnIndex)) {
      for (var i = 0; i < _slots.length; i++) {
        if (_slots[i] != other._slots[i]) {
          return false;
        }
      }
      return true;
    }
    for (final entry in _columnIndex.entries) {
      final term = _slots[entry.value];
      if (term == null) {
        continue;
      }
      final otherSlot = other._columnIndex[entry.key];
      if (otherSlot == null || other._slots[otherSlot] != term) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode {
    if (_boundCount == 0) {
      return Object.hashAllUnordered(const <int>[]);
    }
    return Object.hashAllUnordered(_boundHashes());
  }

  Iterable<int> _boundHashes() sync* {
    for (final entry in _columnIndex.entries) {
      final term = _slots[entry.value];
      if (term != null) {
        yield Object.hash(entry.key, term);
      }
    }
  }
}

/// Package-internal zero-copy [SparqlSolution] factory used by
/// `SparqlJsonResultsDecoder`.
SparqlSolution createSlotIndexedSolution(
  Map<String, int> columnIndex,
  List<RdfTerm?> slots,
  int boundCount,
) => SparqlSolution._(columnIndex, slots, boundCount);

/// Package-internal zero-copy [SparqlSelectResults] factory used by
/// `SparqlJsonResultsDecoder` after validating [variables], [bindings],
/// [links], and [version].
SparqlSelectResults createSlotIndexedSelectResults({
  required List<String> variables,
  required List<SparqlSolution> bindings,
  List<String> links = const <String>[],
  String? version,
  RdfVersionProfile? precomputedTermProfile,
}) {
  final termProfile = precomputedTermProfile ?? _scanSolutionsProfile(bindings);
  return SparqlSelectResults._raw(
    variables: variables.isEmpty
        ? const <String>[]
        : List<String>.unmodifiable(variables),
    bindings: bindings.isEmpty
        ? const <SparqlSolution>[]
        : List<SparqlSolution>.unmodifiable(bindings),
    links: links.isEmpty ? const <String>[] : List<String>.unmodifiable(links),
    version: version,
    minimumProfile: _maxProfile(termProfile, _versionProfile(version)),
  );
}

RdfVersionProfile _scanSolutionsProfile(List<SparqlSolution> bindings) {
  var maxProfile = RdfVersionProfile.rdf11;
  for (final row in bindings) {
    if (row._boundCount == 0) {
      continue;
    }
    for (final term in row._slots) {
      if (term != null) {
        maxProfile = _maxProfile(maxProfile, _termProfile(term));
        if (maxProfile == RdfVersionProfile.rdf12) {
          return RdfVersionProfile.rdf12;
        }
      }
    }
  }
  return maxProfile;
}

void _checkNoVariableSigil(String name, String argName) {
  if (name.isNotEmpty) {
    final first = name.codeUnitAt(0);
    if (first == 0x3F || first == 0x24) {
      throw ArgumentError.value(
        name,
        argName,
        'SPARQL variable names omit leading "?" or "\$" sigils '
        '(use "${name.substring(1)}" instead).',
      );
    }
  }
}

List<String> _validateAndFreezeLinks(Iterable<String> links) {
  if (links is List<String> && links.isEmpty) {
    return const <String>[];
  }
  final list = <String>[];
  for (final link in links) {
    if (findUnpairedSurrogateOffset(link) >= 0) {
      throw ArgumentError.value(
        link,
        'links',
        'SPARQL head link string contains an unpaired UTF-16 surrogate.',
      );
    }
    list.add(link);
  }
  return list.isEmpty ? const <String>[] : List<String>.unmodifiable(list);
}

String? _validateVersion(String? version) {
  if (version != null && findUnpairedSurrogateOffset(version) >= 0) {
    throw ArgumentError.value(
      version,
      'version',
      'SPARQL head version string contains an unpaired UTF-16 surrogate.',
    );
  }
  return version;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
