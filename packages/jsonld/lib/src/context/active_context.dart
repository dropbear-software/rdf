/// Immutable W3C JSON-LD 1.1 active-context model ([ActiveContext],
/// [TermDefinition], [TriState]) and synchronous W3C Section 5.2 IRI Expansion.
library;

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show BaseDirection;

import '../exception.dart';
import '../iri/lax_iri_resolver.dart';
import '../json/value_normalizer.dart';
import '../quotas.dart';

/// Three-state optional setting distinguishing *unset (inherit active-context
/// default)*, *explicit `null` (clear active-context default)*, and *explicit
/// non-null value [T]*.
final class TriState<T extends Object> {
  /// Whether an explicit value or explicit `null` was configured.
  final bool _isSet;

  /// Configured value when [_isSet] is `true`, or `null`.
  final T? _value;

  /// Unset state (`!isSet`, inherits default from [ActiveContext]).
  const TriState.unset() : _isSet = false, _value = null;

  /// Explicit `null` state (`isSet && value == null`, suppresses default).
  const TriState.explicitNull() : _isSet = true, _value = null;

  /// Explicit value state (`isSet && value != null`).
  const TriState.value(T value) : _isSet = true, _value = value;

  /// Whether an explicit value or explicit `null` was configured.
  bool get isSet => _isSet;

  /// Configured value when [isSet] is `true`, or `null`.
  T? get value => _value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TriState<T> &&
          _isSet == other._isSet &&
          _value == other._value);

  @override
  int get hashCode => Object.hash(_isSet, _value);
}

/// Deeply immutable W3C JSON-LD 1.1 term definition entry stored in
/// [ActiveContext.terms].
final class TermDefinition {
  /// Expanded IRI, blank-node identifier, keyword alias, or `null` (when
  /// explicitly disabled via `"term": null` / `{"@id": null}`).
  final String? iriMapping;

  /// Whether this term may act as a compact-IRI `prefix:` during IRI expansion.
  final bool prefixFlag;

  /// Whether incompatible redefinitions are rejected unless
  /// `overrideProtected` is `true`.
  final bool protectedFlag;

  /// Whether this term defines a `@reverse` property.
  final bool reverseProperty;

  /// Base URL captured for resolving relative scoped contexts; populated
  /// strictly when [hasLocalContext] is `true` and `null` otherwise (W3C Section
  /// 4.2 Step 21.4).
  final Iri? baseUrl;

  /// Whether the term definition explicitly included a `@context` entry
  /// (including `"@context": null`).
  final bool hasLocalContext;

  /// Scoped `@context` value when [hasLocalContext] is `true`.
  final Object? localContext;

  /// Unmodifiable set of `@container` keywords (`@graph`, `@id`, `@index`,
  /// `@language`, `@list`, `@set`, `@type`).
  final Set<String> containerMapping;

  /// Optional `@type` mapping (`@id`, `@vocab`, `@json`, `@none`, or expanded
  /// datatype IRI).
  final String? typeMapping;

  /// Three-state `@language` mapping.
  final TriState<String> languageMapping;

  /// Three-state `@direction` mapping.
  final TriState<BaseDirection> directionMapping;

  /// Optional `@nest` property name.
  final String? nestValue;

  /// Optional property-based `@index` term or IRI (`#tpi06`–`#tpi11`).
  final String? indexMapping;

  /// Creates a deeply immutable [TermDefinition].
  const TermDefinition({
    required this.iriMapping,
    this.prefixFlag = false,
    this.protectedFlag = false,
    this.reverseProperty = false,
    this.baseUrl,
    this.hasLocalContext = false,
    this.localContext,
    this.containerMapping = const <String>{},
    this.typeMapping,
    this.languageMapping = const TriState<String>.unset(),
    this.directionMapping = const TriState<BaseDirection>.unset(),
    this.nestValue,
    this.indexMapping,
  });

  /// Returns `true` when [other] defines an identical term mapping ignoring
  /// [protectedFlag] (W3C Section 4.2 Step 26.1).
  bool equalsModuloProtected(TermDefinition other) {
    if (identical(this, other)) {
      return true;
    }
    return iriMapping == other.iriMapping &&
        prefixFlag == other.prefixFlag &&
        reverseProperty == other.reverseProperty &&
        baseUrl == other.baseUrl &&
        hasLocalContext == other.hasLocalContext &&
        typeMapping == other.typeMapping &&
        languageMapping == other.languageMapping &&
        directionMapping == other.directionMapping &&
        nestValue == other.nestValue &&
        indexMapping == other.indexMapping &&
        _stringSetEquals(containerMapping, other.containerMapping) &&
        (!hasLocalContext ||
            jsonStructuralEquals(localContext, other.localContext));
  }
}

/// Records how an [ActiveContext]'s `@base` IRI was established during context
/// evaluation.
enum ContextBaseDisposition {
  /// Neither `@context: null` nor an inline `@base` directive modified the
  /// initial base IRI.
  untouched,

  /// `@context: null` reset the active context without a subsequent inline
  /// `@base` directive.
  resetByNull,

  /// A non-remote inline `@base` directive explicitly set or cleared the active
  /// base IRI.
  setExplicitly,
}

/// Deeply immutable W3C JSON-LD 1.1 active context state.
final class ActiveContext {
  /// Current base IRI string (stored as `String?` to preserve lax `@base`
  /// values such as `"http://invalid/<>/"` in `#tli12`).
  final String? baseIri;

  /// Original document or API base IRI restored on `@context: null` resets.
  final Iri? originalBaseIri;

  /// Optional `@vocab` IRI or blank-node prefix mapping.
  final String? vocabMapping;

  /// Optional default `@language` tag string.
  final String? defaultLanguage;

  /// Optional default `@direction` (`ltr` or `rtl`).
  final BaseDirection? defaultBaseDirection;

  /// Optional rollback context captured when evaluating a non-propagated
  /// (`@propagate: false` or type-scoped) context.
  final ActiveContext? previousContext;

  /// Unmodifiable term-definition lookup table.
  final Map<String, TermDefinition> terms;

  /// Whether at least one entry in [terms] has `protectedFlag == true`.
  final bool hasProtectedTerms;

  /// How [baseIri] was established relative to the initial context seed.
  final ContextBaseDisposition baseDisposition;

  /// Creates an immutable [ActiveContext].
  const ActiveContext({
    required this.baseIri,
    required this.originalBaseIri,
    this.vocabMapping,
    this.defaultLanguage,
    this.defaultBaseDirection,
    this.previousContext,
    this.terms = const <String, TermDefinition>{},
    this.hasProtectedTerms = false,
    this.baseDisposition = ContextBaseDisposition.untouched,
  });

  /// Creates the initial root [ActiveContext] for an operation (W3C `expand()`
  /// Section 9.1 Steps 2–5).
  factory ActiveContext.initial({Iri? baseIri, Iri? originalBaseIri}) =>
      ActiveContext(
        baseIri: (baseIri ?? originalBaseIri)?.value,
        originalBaseIri: originalBaseIri ?? baseIri,
      );

  /// Resets this active context on `@context: null` (W3C Section 4.1 Step 5.1),
  /// restoring [originalBase] as [baseIri].
  ActiveContext resetForNull({
    required Iri? originalBase,
    required ActiveContext? preservedPreviousContext,
  }) => ActiveContext(
    baseIri: originalBase?.value,
    originalBaseIri: originalBase,
    previousContext: preservedPreviousContext,
    baseDisposition: ContextBaseDisposition.resetByNull,
  );

  /// Returns a copy of this context with [previousContext] set to [prev] when
  /// [previousContext] is currently `null`.
  ActiveContext withPreviousContextIfAbsent(ActiveContext prev) {
    if (previousContext != null) {
      return this;
    }
    return ActiveContext(
      baseIri: baseIri,
      originalBaseIri: originalBaseIri,
      vocabMapping: vocabMapping,
      defaultLanguage: defaultLanguage,
      defaultBaseDirection: defaultBaseDirection,
      previousContext: prev,
      terms: terms,
      hasProtectedTerms: hasProtectedTerms,
      baseDisposition: baseDisposition,
    );
  }

  /// Restores data-document base IRIs across `this` and any non-propagated
  /// [previousContext] chain after evaluating a dual-base compaction context.
  ///
  /// Updates [originalBaseIri] to `documentBaseIri ?? optionsBaseIri` and sets
  /// [baseIri] according to each context node's [baseDisposition]:
  /// - [ContextBaseDisposition.untouched]: `(optionsBaseIri ?? documentBaseIri)?.value`
  /// - [ContextBaseDisposition.resetByNull]: `(documentBaseIri ?? optionsBaseIri)?.value`
  /// - [ContextBaseDisposition.setExplicitly]: preserves [baseIri] unchanged.
  ActiveContext restoreDocumentBase({
    required Iri? documentBaseIri,
    required Iri? optionsBaseIri,
  }) {
    final targetOriginalBase = documentBaseIri ?? optionsBaseIri;
    String? resolveFor(ActiveContext ctx) => switch (ctx.baseDisposition) {
      ContextBaseDisposition.untouched =>
        (optionsBaseIri ?? documentBaseIri)?.value,
      ContextBaseDisposition.resetByNull =>
        (documentBaseIri ?? optionsBaseIri)?.value,
      ContextBaseDisposition.setExplicitly => ctx.baseIri,
    };

    if (previousContext == null) {
      final targetBase = resolveFor(this);
      if (baseIri == targetBase && originalBaseIri == targetOriginalBase) {
        return this;
      }
      return ActiveContext(
        baseIri: targetBase,
        originalBaseIri: targetOriginalBase,
        vocabMapping: vocabMapping,
        defaultLanguage: defaultLanguage,
        defaultBaseDirection: defaultBaseDirection,
        terms: terms,
        hasProtectedTerms: hasProtectedTerms,
        baseDisposition: baseDisposition,
      );
    }

    final chain = <ActiveContext>[];
    ActiveContext? cursor = this;
    while (cursor != null) {
      chain.add(cursor);
      cursor = cursor.previousContext;
    }

    ActiveContext? rebuiltPrev;
    for (var i = chain.length - 1; i >= 0; i--) {
      final node = chain[i];
      rebuiltPrev = ActiveContext(
        baseIri: resolveFor(node),
        originalBaseIri: targetOriginalBase,
        vocabMapping: node.vocabMapping,
        defaultLanguage: node.defaultLanguage,
        defaultBaseDirection: node.defaultBaseDirection,
        previousContext: rebuiltPrev,
        terms: node.terms,
        hasProtectedTerms: node.hasProtectedTerms,
        baseDisposition: node.baseDisposition,
      );
    }
    return rebuiltPrev!;
  }

  /// Synchronously executes W3C IRI Expansion (Section 5.2) when all term
  /// dependencies are already present in [terms] (`localContext == null` or
  /// pre-populated by `ContextProcessingStepper`).
  ///
  /// Enforces [maxExpandedIriLength] on every non-null, non-keyword expanded
  /// IRI result and notifies [onWarning] on ignored `"@"1*ALPHA` keyword-like
  /// values.
  String? expandIriSync(
    String? value, {
    bool documentRelative = false,
    bool vocab = false,
    int? maxExpandedIriLength,
    JsonLdWarningCallback? onWarning,
    String? documentUrl,
  }) => expandIriWithTerms(
    value,
    terms: terms,
    baseIri: baseIri,
    vocabMapping: vocabMapping,
    documentRelative: documentRelative,
    vocab: vocab,
    maxExpandedIriLength: maxExpandedIriLength,
    onWarning: onWarning,
    documentUrl: documentUrl,
  );
}

/// Executes synchronous W3C IRI Expansion (Section 5.2) against [terms],
/// [baseIri], and [vocabMapping] once any local-context dependencies have been
/// resolved.
String? expandIriWithTerms(
  String? value, {
  required Map<String, TermDefinition> terms,
  required String? baseIri,
  required String? vocabMapping,
  bool documentRelative = false,
  bool vocab = false,
  int? maxExpandedIriLength,
  JsonLdWarningCallback? onWarning,
  String? documentUrl,
}) {
  // Step 1: keyword or null -> return as-is.
  if (value == null || isJsonLdKeyword(value)) {
    return value;
  }

  // Step 2: unrecognized `"@"1*ALPHA` keyword form -> warn and return null.
  if (hasKeywordForm(value)) {
    onWarning?.call(
      buildStructuredRefWarning(
        kind: JsonLdWarningKind.keywordFormIgnored,
        prefix: 'Ignored unrecognized keyword-like value',
        rawReference: value,
      ),
    );
    return null;
  }

  final directDef = terms[value];
  // Step 4: keyword alias in active context -> return keyword regardless of `vocab`.
  if (directDef != null &&
      directDef.iriMapping != null &&
      isJsonLdKeyword(directDef.iriMapping!)) {
    return directDef.iriMapping;
  }

  // Step 5: `vocab == true` and term definition exists -> return `iriMapping`
  // (which may be `null` when explicitly unmapped).
  if (vocab && directDef != null) {
    final mapped = directDef.iriMapping;
    if (mapped != null) {
      checkExpandedIriLength(
        mapped,
        maxExpandedIriLength,
        documentUrl: documentUrl,
      );
    }
    return mapped;
  }

  String result = value;
  var resolvedViaCompactOrAbsolute = false;

  // Step 6: value contains ':' anywhere after the first character (`colonIdx >= 1`).
  final colonIdx = value.indexOf(':');
  if (colonIdx >= 1) {
    final prefix = value.substring(0, colonIdx);
    final suffix = value.substring(colonIdx + 1);
    if (prefix == '_' || suffix.startsWith('//')) {
      result = value;
      resolvedViaCompactOrAbsolute = true;
    } else {
      final prefixDef = terms[prefix];
      if (prefixDef != null &&
          prefixDef.iriMapping != null &&
          prefixDef.prefixFlag) {
        result = '${prefixDef.iriMapping!}$suffix';
        resolvedViaCompactOrAbsolute = true;
      } else if (hasIriScheme(value)) {
        result = value;
        resolvedViaCompactOrAbsolute = true;
      }
    }
  }

  if (!resolvedViaCompactOrAbsolute) {
    // Step 7: `vocab == true` and active context has vocabulary mapping.
    if (vocab && vocabMapping != null) {
      result = '$vocabMapping$value';
    } else if (documentRelative) {
      // Step 8: resolve relative IRI reference against `baseIri` (RFC 3986 §5.2).
      result = resolveLaxIri(baseIri, value);
    }
  }

  if (!isJsonLdKeyword(result)) {
    checkExpandedIriLength(
      result,
      maxExpandedIriLength,
      documentUrl: documentUrl,
    );
  }
  return result;
}

/// Checks [iri] against [maxExpandedIriLength], throwing [JsonLdQuotaException]
/// when exceeded.
void checkExpandedIriLength(
  String iri,
  int? maxExpandedIriLength, {
  String? documentUrl,
}) {
  if (maxExpandedIriLength != null && iri.length > maxExpandedIriLength) {
    throw JsonLdQuotaException(
      quota: JsonLdQuotaKind.maxExpandedIriLength,
      maxAllowed: maxExpandedIriLength,
      observed: iri.length,
      documentUrl: documentUrl,
    );
  }
}

/// Whether [a] and [b] contain the exact same string elements.
bool _stringSetEquals(Set<String> a, Set<String> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  return a.containsAll(b);
}
