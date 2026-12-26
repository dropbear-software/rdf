/// Public embedding policy enum ([JsonLdEmbed]) and configuration options
/// ([JsonLdFrameOptions] and [JsonLdFrameFromRdfOptions]) for W3C JSON-LD 1.1
/// Framing.
library;

import 'package:iri/iri.dart';

import '../input.dart';
import '../quotas.dart';

/// Object-embedding policies for W3C JSON-LD 1.1 Framing (`@embed`).
enum JsonLdEmbed {
  /// Always embeds matching node objects inline unless doing so creates a
  /// circular ancestor reference within the same graph (`'@always'`).
  always('@always'),

  /// Embeds only the first encountered reference to each node per non-embedded
  /// top-level subject pass, emitting node references (`{'@id': ...}`) on
  /// subsequent encounters within that pass (`'@once'`, W3C 1.1 default).
  once('@once'),

  /// Never embeds referenced node objects inline, always emitting node
  /// references (`'@never'`).
  never('@never');

  /// Canonical W3C JSON-LD 1.1 keyword token (`'@always'`, `'@once'`, or
  /// `'@never'`).
  final String keyword;

  const JsonLdEmbed(this.keyword);
}

/// Options for `frame` and `frameAsync` (W3C JSON-LD 1.1 Framing Section
/// 5.3.2).
///
/// Under W3C JSON-LD 1.1's default [omitGraph] setting (`true`, with default
/// [compactArrays] `true`), top-level output cardinality depends on the number
/// of matched root subjects (`results.length`), where `graphKey` is the
/// compacted `@graph` keyword or alias in the frame's `@context` and
/// `'@context'` is prepended only when the effective context is non-empty:
///
/// - `0` matches: `{'@context': ...}` (or `{}`) when [omitGraph] is `true`;
///   `{'@context': ..., graphKey: <Object?>[]}` when [omitGraph] is `false`.
/// - `1` match (`node`, including `{}` after single-reference blank-node `@id`
///   pruning): `{'@context': ..., ...node}` when [omitGraph] and
///   [compactArrays] are `true` (or `{graphKey: [node]}` when [compactArrays]
///   is `false`); `{'@context': ..., graphKey: <Object?>[node]}` when
///   [omitGraph] is `false`.
/// - `>= 2` matches (`node1, node2, ...`):
///   `{'@context': ..., graphKey: <Object?>[node1, node2, ...]}` regardless of
///   [omitGraph].
///
/// Callers treating framing as a multi-row graph query should pass
/// `omitGraph: false` so `result[graphKey]` is always a `List<Object?>` and
/// `0` matches (`[]`) remain distinguishable from `1` pruned blank-node match
/// (`[{}]`).
final class JsonLdFrameOptions {
  /// Optional base IRI overriding `input`'s document URL during data expansion,
  /// serving as the fallback base for `frame` expansion and context loading
  /// when `frame` has no `RemoteDocument.documentUrl`, and serving as the
  /// fallback compaction base when `frame`'s `@context` neither defines nor
  /// nullifies `@base`.
  final Iri? baseIri;

  /// Optional external context applied only when expanding `input` (never
  /// applied to `frame` expansion or emitted in output `'@context'`).
  final JsonLdContextInput? expandContext;

  /// Default object-embedding policy ([JsonLdEmbed.once] by default;
  /// overridable per frame or subframe via `@embed`).
  final JsonLdEmbed embed;

  /// Whether unframed node properties are omitted from output by default
  /// (`false` by default; overridable per frame or subframe via `@explicit`).
  final bool explicit;

  /// Whether absent properties mentioned in a frame omit default synthesis by
  /// default (`false` by default; when `false`, absent framed properties
  /// synthesize `@default` or `null` in output; overridable via
  /// `@omitDefault`).
  final bool omitDefault;

  /// Whether top-level `@graph` wrapping is omitted unless at least two nodes
  /// match (`true` by default in W3C JSON-LD 1.1; pass `false` to obtain a
  /// uniform top-level `@graph` list across `0`, `1`, and `N` matches).
  ///
  /// Under default [compactArrays] (`true`), `0` matches emit
  /// `{'@context': ...}` (or `{}`) when `true` versus
  /// `{'@context': ..., graphKey: []}` when `false`; `1` match (`node`,
  /// including `{}` after blank-node `@id` pruning) emits
  /// `{'@context': ..., ...node}` when `true` versus
  /// `{'@context': ..., graphKey: [node]}` when `false`; and `>= 2` matches
  /// always wrap under `graphKey`.
  final bool omitGraph;

  /// Whether every non-`@id`/`@type` property in a frame must match (or carry a
  /// `@default` value) by default (`false` by default; when `false`, any single
  /// property match suffices once `@id`, `@type`, and `match none` constraints
  /// pass; overridable via `@requireAll`).
  final bool requireAll;

  /// Whether top-level framing queries only the `@default` graph rather than
  /// the merged graph across all named graphs (`false` by default; also forced
  /// to `true` whenever the top-level frame contains a property expanding to
  /// `@graph`).
  final bool frameDefault;

  /// Whether single-element compacted arrays collapse to scalar or object
  /// values when unconstrained by `@set`, `@list`, or `@graph` (`true` by
  /// default).
  final bool compactArrays;

  /// Whether output IRIs compact relative to the active base IRI (`true` by
  /// default).
  final bool compactToRelative;

  /// Whether matched subject iterations, reverse-subject lists, and compacted
  /// map keys use Unicode scalar code-point order (`false` by default).
  final bool ordered;

  /// Whether `@type: @json` literals in `input` and `frame` permit the 66
  /// Unicode noncharacters (`false` by default).
  final bool allowJsonNoncharacters;

  /// Cumulative and per-stage resource bounds.
  final JsonLdQuotas quotas;

  /// Optional callback notified on non-fatal W3C JSON-LD 1.1 warnings during
  /// `input` expansion, `frame` expansion, and output compaction.
  final JsonLdWarningCallback? onWarning;

  /// Creates immutable options for `frame` and `frameAsync`.
  const JsonLdFrameOptions({
    this.baseIri,
    this.expandContext,
    this.embed = JsonLdEmbed.once,
    this.explicit = false,
    this.omitDefault = false,
    this.omitGraph = true,
    this.requireAll = false,
    this.frameDefault = false,
    this.compactArrays = true,
    this.compactToRelative = true,
    this.ordered = false,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Options for `frameFromRdf` and `frameFromRdfAsync`, combining RDF 1.1
/// `Dataset` conversion settings with W3C JSON-LD 1.1 Framing settings.
///
/// Intentionally omits `expandContext` (`dataset` is already expanded RDF) and
/// `preserveBlankNodeLabels` (W3C JSON-LD 1.1 Framing runs `NodeMapGenerator`,
/// which canonicalizes multi-reference blank nodes to `_:b0`, `_:b1`, ... and
/// prunes single-reference blank-node `@id` entries).
///
/// See [JsonLdFrameOptions] and [omitGraph] for the `0` / `1` / `>= 2`
/// top-level return-shape cardinality table; query-style callers should pass
/// `omitGraph: false` for a uniform `List<Object?>` under `graphKey`.
final class JsonLdFrameFromRdfOptions {
  /// Optional fallback base IRI used when expanding inline frames without a
  /// `RemoteDocument.documentUrl` and when compacting output IRIs if `frame`'s
  /// `@context` neither defines nor nullifies `@base`.
  final Iri? baseIri;

  /// Default object-embedding policy ([JsonLdEmbed.once] by default;
  /// overridable per frame or subframe via `@embed`).
  final JsonLdEmbed embed;

  /// Whether unframed node properties are omitted from output by default
  /// (`false` by default; overridable via `@explicit`).
  final bool explicit;

  /// Whether absent framed properties omit `@default` / `null` synthesis by
  /// default (`false` by default; overridable via `@omitDefault`).
  final bool omitDefault;

  /// Whether top-level `@graph` wrapping is omitted unless at least two nodes
  /// match (`true` by default in W3C JSON-LD 1.1; pass `false` to obtain a
  /// uniform top-level `@graph` list across `0`, `1`, and `N` matches,
  /// distinguishing `0` matches `[]` from `1` pruned blank-node match `[{}]`).
  final bool omitGraph;

  /// Whether every non-`@id`/`@type` property in a frame must match (or carry a
  /// `@default` value) by default (`false` by default; overridable via
  /// `@requireAll`).
  final bool requireAll;

  /// Whether top-level framing queries only the `@default` graph rather than
  /// the merged graph across all named graphs (`false` by default; also
  /// promoted to `true` whenever the top-level frame contains a property
  /// expanding to `@graph`).
  final bool frameDefault;

  /// Whether single-element compacted arrays collapse to scalar or object
  /// values when unconstrained by `@set`, `@list`, or `@graph` (`true` by
  /// default).
  final bool compactArrays;

  /// Whether output IRIs compact relative to the active base IRI (`true` by
  /// default).
  final bool compactToRelative;

  /// Whether `xsd:boolean`, `xsd:integer`, and finite `xsd:double` RDF literals
  /// convert to native JSON `bool` / `num` scalars (`false` by default).
  final bool useNativeTypes;

  /// Whether `rdf:type` quads serialize as explicit `rdf:type` properties
  /// rather than JSON-LD `@type` arrays (`false` by default).
  final bool useRdfType;

  /// Whether matched subject iterations, reverse-subject lists, and compacted
  /// map keys use Unicode scalar code-point order (`false` by default).
  final bool ordered;

  /// Optional W3C JSON-LD 1.1 base-direction decoding mode
  /// ([RdfDirectionMode.i18nDatatype] or [RdfDirectionMode.compoundLiteral];
  /// `null` treats directional RDF constructs as ordinary literals or triples).
  final RdfDirectionMode? rdfDirection;

  /// Whether `rdf:JSON` literals in `dataset` and `@type: @json` literals in
  /// `frame` permit the 66 Unicode noncharacters (`false` by default).
  final bool allowJsonNoncharacters;

  /// Cumulative and per-stage resource bounds.
  final JsonLdQuotas quotas;

  /// Optional callback notified on non-fatal W3C JSON-LD 1.1 warnings during
  /// `frame` expansion and output compaction.
  final JsonLdWarningCallback? onWarning;

  /// Creates immutable options for `frameFromRdf` and `frameFromRdfAsync`.
  const JsonLdFrameFromRdfOptions({
    this.baseIri,
    this.embed = JsonLdEmbed.once,
    this.explicit = false,
    this.omitDefault = false,
    this.omitGraph = true,
    this.requireAll = false,
    this.frameDefault = false,
    this.compactArrays = true,
    this.compactToRelative = true,
    this.useNativeTypes = false,
    this.useRdfType = false,
    this.ordered = false,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}
