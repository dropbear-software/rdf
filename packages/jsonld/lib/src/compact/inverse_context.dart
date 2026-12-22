/// W3C JSON-LD 1.1 Inverse Context Creation (Section 4.3), Term Selection
/// (Section 4.4), pre-filtered compact-IRI prefix table, and per-invocation
/// reference-identity [ActiveContext.terms] memoization.
///
/// Kept external to [ActiveContext] so `const ActiveContext` remains deeply
/// immutable and `expand`-only / `toRdf`-only web builds dead-code-eliminate
/// compaction data structures.
library;

import 'package:rdf_dart/rdf_dart.dart' show BaseDirection;

import '../collation/code_point_order.dart';
import '../context/active_context.dart';
import '../context/context_stepper.dart';

///Formats [activeContext]'s combined default language and base direction key
/// per W3C JSON-LD 1.1 Recommendation Sections 4.3 and 6.2 (`'_rtl'`,
/// `'en_rtl'`, `'en'`, or `'@none'`).
///
/// When [ActiveContext.defaultBaseDirection] is non-null and
/// [ActiveContext.defaultLanguage] is `null`, emits `'_${dir.value}'` (such as
/// `'_rtl'`) rather than `'@none_rtl'`.
String formatDefaultLanguageDirection(ActiveContext activeContext) {
  final normLang = activeContext.defaultLanguage?.toLowerCase();
  final dir = activeContext.defaultBaseDirection;
  if (dir != null) {
    return '${normLang ?? ''}_${dir.value}';
  }
  return normLang ?? '@none';
}

/// Pre-filtered compact-IRI prefix pair `(term, iriMapping)` where
/// `TermDefinition.prefixFlag` is `true` and `iriMapping` is non-null.
final class CompactIriPrefixEntry {
  /// Term name usable as a `term:suffix` compact-IRI prefix.
  final String term;

  /// Non-null expanded IRI prefix mapped by [term].
  final String iriMapping;

  /// Creates an immutable compact-IRI prefix entry.
  const CompactIriPrefixEntry(this.term, this.iriMapping);
}

/// Immutable W3C JSON-LD 1.1 Section 4.3 inverse lookup table and pre-filtered
/// compact-IRI prefix registry for an [ActiveContext].
final class InverseContext {
  /// Nested lookup trie `varIri -> containerKey -> _TypeLanguageMap`.
  final Map<String, Map<String, _TypeLanguageMap>> _entries;

  /// Pre-filtered terms having `prefixFlag == true && iriMapping != null`
  /// (used across W3C Section 6.2 Step 7 for both `vocab: true` and
  /// `vocab: false`).
  final List<CompactIriPrefixEntry> prefixEntries;

  /// Exact term names present in [prefixEntries], enabling `O(1)` W3C Section
  /// 6.2 Step 9 `IRI confused with prefix` checks.
  final Set<String> prefixTerms;

  const InverseContext._({
    required this._entries,
    required this.prefixEntries,
    required this.prefixTerms,
  });

  /// Builds the W3C Section 4.3 [InverseContext] for [activeContext].
  factory InverseContext.build(ActiveContext activeContext) {
    final entries = <String, Map<String, _TypeLanguageMap>>{};
    final prefixes = <CompactIriPrefixEntry>[];
    final prefixNames = <String>{};

    final terms = activeContext.terms;
    if (terms.isEmpty) {
      return const InverseContext._(
        entries: <String, Map<String, _TypeLanguageMap>>{},
        prefixEntries: <CompactIriPrefixEntry>[],
        prefixTerms: <String>{},
      );
    }

    final defaultLangDir = formatDefaultLanguageDirection(activeContext);

    // W3C §4.3 Step 3: order terms shortest-first, breaking ties in Unicode
    // scalar code-point order so the first term inserted into any leaf slot
    // wins tie-breaking automatically via `putIfAbsent`.
    final sortedTerms = terms.keys.toList(growable: false)
      ..sort((a, b) {
        final lenCmp = a.length.compareTo(b.length);
        return lenCmp != 0 ? lenCmp : compareCodePoints(a, b);
      });

    for (var i = 0; i < sortedTerms.length; i++) {
      final term = sortedTerms[i];
      final termDef = terms[term];
      // W3C §4.3 Step 3.1 (`#t0003`, `#t0017`): decoupled terms (`"term": null`
      // or `{"@id": null}`) have `iriMapping == null` and cannot be selected.
      if (termDef == null || termDef.iriMapping == null) {
        continue;
      }

      final varIri = termDef.iriMapping!;
      if (termDef.prefixFlag) {
        prefixes.add(CompactIriPrefixEntry(term, varIri));
        prefixNames.add(term);
      }

      // W3C §4.3 Step 3.2: normalize container mapping key.
      final containers = termDef.containerMapping;
      final String containerKey;
      if (containers.isEmpty) {
        containerKey = '@none';
      } else if (containers.length == 1) {
        containerKey = containers.first;
      } else {
        final sortedContainers = containers.toList(growable: false)
          ..sort(compareCodePoints);
        containerKey = sortedContainers.join();
      }

      // W3C §4.3 Steps 3.4–3.9: initialize `containerMap` and `typeLangMap`
      // (`@any['@none']` defaults to the first shortest/lexicographically least
      // term matching `(varIri, containerKey)`).
      final containerMap = entries.putIfAbsent(
        varIri,
        () => <String, _TypeLanguageMap>{},
      );
      final typeLangMap = containerMap.putIfAbsent(
        containerKey,
        () => _TypeLanguageMap(term),
      );
      final typeMap = typeLangMap.typeMap;
      final languageMap = typeLangMap.languageMap;

      // W3C §4.3 Steps 3.10–3.17: populate `@type` and `@language` slots.
      if (termDef.reverseProperty) {
        typeMap.putIfAbsent('@reverse', () => term);
      } else if (termDef.typeMapping == '@none') {
        languageMap.putIfAbsent('@any', () => term);
        typeMap.putIfAbsent('@any', () => term);
      } else if (termDef.typeMapping != null) {
        typeMap.putIfAbsent(termDef.typeMapping!, () => term);
      } else if (termDef.languageMapping.isSet &&
          termDef.directionMapping.isSet) {
        final lang = termDef.languageMapping.value;
        final dir = termDef.directionMapping.value;
        final String langDir;
        if (lang != null && dir != null) {
          langDir = '${lang.toLowerCase()}_${dir.value}';
        } else if (lang != null) {
          langDir = lang.toLowerCase();
        } else if (dir != null) {
          langDir = '_${dir.value}';
        } else {
          langDir = '@null';
        }
        languageMap.putIfAbsent(langDir, () => term);
      } else if (termDef.languageMapping.isSet) {
        final lang = termDef.languageMapping.value;
        final key = lang == null ? '@null' : lang.toLowerCase();
        languageMap.putIfAbsent(key, () => term);
      } else if (termDef.directionMapping.isSet) {
        final dir = termDef.directionMapping.value;
        final key = dir == null ? '@none' : '_${dir.value}';
        languageMap.putIfAbsent(key, () => term);
      } else {
        languageMap.putIfAbsent(defaultLangDir, () => term);
        languageMap.putIfAbsent('@none', () => term);
        typeMap.putIfAbsent('@none', () => term);
      }
    }

    return InverseContext._(
      entries: entries,
      prefixEntries: prefixes,
      prefixTerms: prefixNames,
    );
  }

  /// Whether [varIri] has at least one term entry in this inverse context.
  bool containsVar(String varIri) => _entries.containsKey(varIri);

  /// Executes W3C JSON-LD 1.1 Section 4.4 Term Selection synchronously.
  ///
  /// Searches [containers] in preference order and returns the first matching
  /// term in [typeLanguage] (`'@language'`, `'@type'`, or `'@any'`) across
  /// [preferredValues], or `null` if no term matches.
  String? selectTerm({
    required String varIri,
    required List<String> containers,
    required String typeLanguage,
    required List<String> preferredValues,
  }) {
    final containerMap = _entries[varIri];
    if (containerMap == null) {
      return null;
    }

    for (var i = 0; i < containers.length; i++) {
      final typeLangMap = containerMap[containers[i]];
      if (typeLangMap == null) {
        continue;
      }
      final Map<String, String> valueMap = switch (typeLanguage) {
        '@language' => typeLangMap.languageMap,
        '@type' => typeLangMap.typeMap,
        '@any' => typeLangMap.anyMap,
        _ => const <String, String>{},
      };
      for (var j = 0; j < preferredValues.length; j++) {
        final match = valueMap[preferredValues[j]];
        if (match != null) {
          return match;
        }
      }
    }
    return null;
  }
}

/// Per-compaction-call memoization table caching [InverseContext] instances by
/// `ActiveContext.terms` map reference identity, lowercased default language,
/// and default base direction.
///
/// Reuses cached [InverseContext] tables in `O(1)` time across `@base`,
/// `@vocab`, `previousContext` rollback, and empty `"@context": {}` scoped
/// transitions whenever `ContextProcessingStepper` preserves the
/// [ActiveContext.terms] map reference.
final class InverseContextCache {
  /// Shared per-operation context evaluation credit counter.
  final ContextEvaluationBudget _evaluationBudget;

  /// Memoized inverse contexts keyed by reference-identity `terms` + language +
  /// direction.
  final Map<_InverseContextKey, InverseContext> _cache =
      <_InverseContextKey, InverseContext>{};

  /// Number of distinct [InverseContext] builds performed on cache misses.
  int _buildCount = 0;

  /// Creates a per-invocation [InverseContext] memoization cache debiting
  /// [_evaluationBudget] on cache misses.
  InverseContextCache(this._evaluationBudget);

  /// Total number of distinct [InverseContext] builds executed so far.
  int get buildCount => _buildCount;

  /// Returns the memoized [InverseContext] for [activeContext], building and
  /// charging `1 + (activeContext.terms.length >> 6)` credits on a cache miss.
  InverseContext getOrCreate(
    ActiveContext activeContext, {
    String? documentUrl,
  }) {
    final key = _InverseContextKey(
      activeContext.terms,
      activeContext.defaultLanguage?.toLowerCase(),
      activeContext.defaultBaseDirection,
    );
    final cached = _cache[key];
    if (cached != null) {
      return cached;
    }

    _evaluationBudget.debitEvaluation(
      clonedTermCount: activeContext.terms.length,
      definedTermCount: 0,
      documentUrl: documentUrl,
    );
    _buildCount++;
    final built = InverseContext.build(activeContext);
    _cache[key] = built;
    return built;
  }
}

/// Internal slot bundle storing `@language`, `@type`, and `@any` maps for a
/// `(varIri, containerKey)` pair inside [InverseContext].
final class _TypeLanguageMap {
  /// `@language` preference lookup table.
  final Map<String, String> languageMap = <String, String>{};

  /// `@type` preference lookup table.
  final Map<String, String> typeMap = <String, String>{};

  /// `@any` fallback lookup table initialized with `{'@none': firstTerm}`.
  final Map<String, String> anyMap;

  /// Creates a slot bundle seeded with [initialAnyTerm] for `@any['@none']`.
  _TypeLanguageMap(String initialAnyTerm)
    : anyMap = <String, String>{'@none': initialAnyTerm};
}

/// Composite memoization key comparing [terms] by Dart object reference
/// identity (`identical`) alongside [normalizedDefaultLanguage] and
/// [defaultBaseDirection].
final class _InverseContextKey {
  /// Unmodifiable term-definition table compared by reference identity.
  final Map<String, TermDefinition> terms;

  /// Lowercased default language tag, or `null`.
  final String? normalizedDefaultLanguage;

  /// Default base direction (`ltr` or `rtl`), or `null`.
  final BaseDirection? defaultBaseDirection;

  const _InverseContextKey(
    this.terms,
    this.normalizedDefaultLanguage,
    this.defaultBaseDirection,
  );

  @override
  bool operator ==(Object other) =>
      other is _InverseContextKey &&
      identical(terms, other.terms) &&
      normalizedDefaultLanguage == other.normalizedDefaultLanguage &&
      defaultBaseDirection == other.defaultBaseDirection;

  @override
  int get hashCode => Object.hash(
    identityHashCode(terms),
    normalizedDefaultLanguage,
    defaultBaseDirection,
  );
}
