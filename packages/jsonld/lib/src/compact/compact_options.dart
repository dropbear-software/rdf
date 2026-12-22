/// Configuration options for W3C JSON-LD 1.1 Compaction, Flattening, and
/// expansion-free RDF 1.1 `Dataset` compaction.
library;

import 'package:iri/iri.dart';

import '../expand/expand_options.dart';
import '../input.dart';
import '../quotas.dart';

/// Options for `compact`, `compactAsync`, `flattenCompacted`, and
/// `flattenCompactedAsync`.
final class JsonLdCompactOptions {
  /// Optional base IRI overriding the input document's `documentUrl` during
  /// expansion and serving as the fallback compaction base when the target
  /// context neither defines nor nullifies `@base`.
  final Iri? baseIri;

  /// Optional external context applied when expanding the input document
  /// (inline `@context` declarations layer on top; not used as the target
  /// compaction context or emitted in the output `@context`).
  final JsonLdContextInput? expandContext;

  /// Whether single-element arrays collapse to scalar or object values when not
  /// constrained by `@container: @list`, `@container: @set`, `@graph`, or
  /// `@set` (`true` by default per W3C JSON-LD 1.1 API Section 9.3).
  final bool compactArrays;

  /// Whether document and node IRIs compact relative to the active base IRI
  /// when no term or compact-IRI prefix matches (`true` by default).
  final bool compactToRelative;

  /// Whether map keys (and flattened node tables in `flattenCompacted`) are
  /// processed and emitted in Unicode scalar code-point order (`false` by
  /// default).
  final bool ordered;

  /// Whether `@type: @json` subtrees permit the 66 Unicode noncharacters
  /// (`false` by default, matching [JsonLdExpandOptions]).
  final bool allowJsonNoncharacters;

  /// Cumulative and ingress resource bounds.
  final JsonLdQuotas quotas;

  /// Optional callback notified on non-fatal W3C JSON-LD 1.1 keyword-like
  /// ignores or malformed language tags.
  final JsonLdWarningCallback? onWarning;

  /// Creates immutable compaction options.
  const JsonLdCompactOptions({
    this.baseIri,
    this.expandContext,
    this.compactArrays = true,
    this.compactToRelative = true,
    this.ordered = false,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Options alias for uncompacted `flatten` and `flattenAsync` (identical fields
/// and defaults to [JsonLdExpandOptions]).
typedef JsonLdFlattenOptions = JsonLdExpandOptions;

/// Options for `compactFromRdf` and `compactFromRdfAsync`, combining
/// RDF-to-JSON-LD serialization settings (`JsonLdFromRdfOptions`) with
/// compaction settings.
final class JsonLdCompactFromRdfOptions {
  /// Optional fallback base IRI for compaction when the target context does not
  /// define or explicitly nullify `@base`.
  final Iri? baseIri;

  /// Whether single-element arrays collapse to scalar or object values (`true`
  /// by default per W3C JSON-LD 1.1 API Section 9.3).
  final bool compactArrays;

  /// Whether document and node IRIs compact relative to the active base IRI
  /// (`true` by default).
  final bool compactToRelative;

  /// Whether `xsd:boolean`, `xsd:integer`, and `xsd:double` literals serialize
  /// as native JSON scalars during `fromRdf` (`false` by default).
  final bool useNativeTypes;

  /// Whether `rdf:type` quads serialize as full IRI predicates rather than
  /// `@type` during `fromRdf` (`false` by default).
  final bool useRdfType;

  /// Whether `fromRdf` graph/subject ordering and compacted output map keys use
  /// Unicode scalar code-point order (`false` by default).
  final bool ordered;

  /// Optional W3C JSON-LD 1.1 RDF 1.1 base-direction decoding mode
  /// (`i18n-datatype` or `compound-literal`; `null` ignores base direction).
  final RdfDirectionMode? rdfDirection;

  /// Whether `rdf:JSON` literals permit the 66 Unicode noncharacters during
  /// `fromRdf` (`false` by default).
  final bool allowJsonNoncharacters;

  /// Whether `fromRdf` preserves valid, unclaimed `BlankNode.debugLabel`
  /// suffixes (`true` by default) rather than relabeling all blank nodes to
  /// encounter-order `_:b0`, `_:b1`, ... identifiers.
  final bool preserveBlankNodeLabels;

  /// Cumulative resource bounds across `fromRdf` and compaction.
  final JsonLdQuotas quotas;

  /// Optional callback notified on non-fatal W3C JSON-LD 1.1 context-processing
  /// warnings during compaction.
  final JsonLdWarningCallback? onWarning;

  /// Creates immutable RDF-to-compacted-JSON-LD options.
  const JsonLdCompactFromRdfOptions({
    this.baseIri,
    this.compactArrays = true,
    this.compactToRelative = true,
    this.useNativeTypes = false,
    this.useRdfType = false,
    this.ordered = false,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.preserveBlankNodeLabels = true,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}
