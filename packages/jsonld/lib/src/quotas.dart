/// W3C JSON-LD 1.1 media-type profiles, `rdfDirection` modes, resource quotas,
/// and redacted non-fatal warnings shared across all five JSON-LD 1.1 operation
/// families (`expand`, `compact`, `flatten`, `frame`, and `toRdf` / `fromRdf`).
///
/// Keeping these configuration types in a leaf module allows `fromRdf` and
/// `JsonLdEncoder` to remain independent of `JsonLdInput`, `RemoteDocument`,
/// document loaders, and `package:rfc8785`.
library;

import 'exception.dart';

/// Standard W3C JSON-LD 1.1 IANA media-type `profile` parameter IRIs.
abstract final class JsonLdProfiles {
  /// Expanded JSON-LD document form (`http://www.w3.org/ns/json-ld#expanded`).
  static const String expanded = 'http://www.w3.org/ns/json-ld#expanded';

  /// Compacted JSON-LD document form
  /// (`http://www.w3.org/ns/json-ld#compacted`).
  static const String compacted = 'http://www.w3.org/ns/json-ld#compacted';

  /// Flattened JSON-LD document form
  /// (`http://www.w3.org/ns/json-ld#flattened`).
  static const String flattened = 'http://www.w3.org/ns/json-ld#flattened';

  /// JSON-LD context document (`http://www.w3.org/ns/json-ld#context`).
  static const String context = 'http://www.w3.org/ns/json-ld#context';

  /// JSON-LD frame document (`http://www.w3.org/ns/json-ld#frame`).
  static const String frame = 'http://www.w3.org/ns/json-ld#frame';

  /// Framed JSON-LD document form (`http://www.w3.org/ns/json-ld#framed`).
  static const String framed = 'http://www.w3.org/ns/json-ld#framed';
}

/// W3C JSON-LD 1.1 RDF 1.1 base-direction encoding mode (`rdfDirection`).
enum RdfDirectionMode {
  /// Encodes directional literals via `https://www.w3.org/ns/i18n#<lang>_<dir>`.
  i18nDatatype,

  /// Encodes directional literals as blank nodes with `rdf:value`,
  /// `rdf:direction`, and optional `rdf:language`.
  compoundLiteral,
}

/// Resource bounds protecting untrusted JSON-LD expansion, compaction,
/// flattening, framing, and RDF conversions against stack, memory, and CPU
/// amplification.
///
/// Set any field to `null` to uncap that limit for trusted batch workloads.
final class JsonLdQuotas {
  /// Default maximum per-chain remote `@context` / `@import` inclusions (`32`,
  /// raising normative `JsonLdErrorCode.contextOverflow`).
  static const int defaultMaxRemoteContexts = 32;

  /// Default maximum distinct uncached remote context dereferences per call
  /// (`64`).
  static const int defaultMaxRemoteContextLoads = 64;

  /// Default maximum term-weighted context evaluation credits per call
  /// (`32768`).
  static const int defaultMaxContextEvaluations = 32768;

  /// Default maximum JSON container and context/expansion nesting depth (`512`).
  static const int defaultMaxNestingDepth = 512;

  /// Default maximum expanded output objects or per-input JSON containers
  /// (`500000`).
  static const int defaultMaxExpandedNodes = 500000;

  /// Default maximum expanded IRI length in UTF-16 code units (`32768`).
  static const int defaultMaxExpandedIriLength = 32768;

  /// Default maximum attempted RDF quads in `toRdf` or input quads in
  /// `fromRdf` (`1000000`).
  static const int defaultMaxQuads = 1000000;

  /// Default maximum cumulative wire or synthetic UTF-8 input bytes (`16 MiB`).
  static const int defaultMaxInputBytes = 16777216;

  /// Per-chain remote context inclusion limit (`null` uncaps).
  final int? maxRemoteContexts;

  /// Per-call distinct remote context load limit (`null` uncaps).
  final int? maxRemoteContextLoads;

  /// Per-call term-weighted context evaluation credit limit (`null` uncaps).
  final int? maxContextEvaluations;

  /// Maximum JSON container, context/expansion, framing, and scoped compaction
  /// `@context` nesting depth (`0` permits root primitives only; `null`
  /// uncaps).
  ///
  /// Enforced per stage across JSON parsing and normalization, context
  /// evaluation, expansion, iterative frame validation, frame matching, list
  /// pattern matching, cursor-indexed framing depth, and delegated scoped
  /// compaction `@context` evaluation.
  final int? maxNestingDepth;

  /// Maximum per-stage expanded output maps, input JSON containers, or
  /// `FramingEngine` match-probe and output amplification units (`null`
  /// uncaps).
  ///
  /// During `frame`, `frameAsync`, `frameFromRdf`, and `frameFromRdfAsync`,
  /// `FramingEngine` enforces two independent `baselineGraphUnits +
  /// maxExpandedNodes` ceilings above the pre-merge input graph baseline: one
  /// bounding uncached frame-matching probes and one bounding emitted framing
  /// maps, `@type` and property/list item slots, and per-emission
  /// `@type: @json` and `@default` subtree weights.
  final int? maxExpandedNodes;

  /// Maximum expanded IRI string length in UTF-16 code units (`null` uncaps).
  final int? maxExpandedIriLength;

  /// Maximum attempted RDF quads (`null` uncaps).
  final int? maxQuads;

  /// Maximum cumulative wire or synthetic UTF-8 input bytes (`null` uncaps).
  final int? maxInputBytes;

  /// Creates an immutable quota configuration.
  const JsonLdQuotas({
    this.maxRemoteContexts = defaultMaxRemoteContexts,
    this.maxRemoteContextLoads = defaultMaxRemoteContextLoads,
    this.maxContextEvaluations = defaultMaxContextEvaluations,
    this.maxNestingDepth = defaultMaxNestingDepth,
    this.maxExpandedNodes = defaultMaxExpandedNodes,
    this.maxExpandedIriLength = defaultMaxExpandedIriLength,
    this.maxQuads = defaultMaxQuads,
    this.maxInputBytes = defaultMaxInputBytes,
  });
}

/// Non-fatal W3C JSON-LD 1.1 silent-drop warning categories.
enum JsonLdWarningKind {
  /// Statement or graph omitted because an IRI remained relative or ill-formed
  /// per RFC 3987.
  malformedIriDropped,

  /// Literal omitted because `@language` failed RFC 5646 validation.
  malformedLanguageTagDropped,

  /// Value omitted because explicit `@type` was ill-formed or reserved
  /// (`rdf:langString` / `rdf:dirLangString`).
  malformedDatatypeDropped,

  /// Statement omitted because predicate expanded to a blank node under
  /// standard W3C RDF 1.1 (`produceGeneralizedRdf: false`).
  blankNodePredicateDropped,

  /// Unrecognized `"@"1*ALPHA` keyword-like term or value ignored per W3C
  /// JSON-LD 1.1 forward-compatibility rules.
  keywordFormIgnored,
}

/// Redacted diagnostic payload emitted when W3C JSON-LD 1.1 rules omit an
/// ill-formed term, `@`-keyword-like token, or statement.
///
/// Structured dropped IRI/reference arguments strip `?query` and `#fragment`
/// unconditionally, and the constructor scrubs [message] spans (`<...>`,
/// `scheme:\S+`, `//\S+`) before passing through `formatDiagnosticExcerpt`.
/// Callers requiring fail-fast strict behavior may throw directly from
/// [JsonLdWarningCallback]; processor steppers never catch or wrap exceptions
/// thrown by `onWarning`.
final class JsonLdWarning {
  /// Warning category.
  final JsonLdWarningKind kind;

  /// Credential- and query-redacted diagnostic message.
  final String message;

  /// Creates a credential- and query-redacted [JsonLdWarning].
  JsonLdWarning({required this.kind, required String message})
    : message = scrubFreeFormDiagnosticMessage(message);

  /// Creates a [JsonLdWarning] from a pre-scrubbed [message] without running
  /// a second redaction pass.
  const JsonLdWarning._preScrubbed(this.kind, this.message);

  @override
  String toString() => 'JsonLdWarning(${kind.name}: $message)';
}

/// Callback notified whenever W3C JSON-LD 1.1 processing ignores a
/// keyword-like token or omits a non-well-formed RDF statement.
typedef JsonLdWarningCallback = void Function(JsonLdWarning warning);

/// Validates [quotas] at operation entry, throwing [RangeError] identically in
/// debug and release builds if `maxNestingDepth < 0` or any other non-null
/// quota is `<= 0`.
void validateQuotas(JsonLdQuotas quotas) {
  _checkPositiveQuota(quotas.maxRemoteContexts, 'maxRemoteContexts');
  _checkPositiveQuota(quotas.maxRemoteContextLoads, 'maxRemoteContextLoads');
  _checkPositiveQuota(quotas.maxContextEvaluations, 'maxContextEvaluations');
  final depth = quotas.maxNestingDepth;
  if (depth != null && depth < 0) {
    throw RangeError.value(depth, 'maxNestingDepth', 'Must be non-negative');
  }
  _checkPositiveQuota(quotas.maxExpandedNodes, 'maxExpandedNodes');
  _checkPositiveQuota(quotas.maxExpandedIriLength, 'maxExpandedIriLength');
  _checkPositiveQuota(quotas.maxQuads, 'maxQuads');
  _checkPositiveQuota(quotas.maxInputBytes, 'maxInputBytes');
}

/// Throws [RangeError] if non-null [value] is zero or negative.
void _checkPositiveQuota(int? value, String name) {
  if (value != null && value <= 0) {
    throw RangeError.value(value, name, 'Must be positive');
  }
}

/// Builds a [JsonLdWarning] whose structured [rawReference] is unconditionally
/// stripped of `?query` and `#fragment` and scrubbed via
/// [scrubStructuredDiagnosticRef].
JsonLdWarning buildStructuredRefWarning({
  required JsonLdWarningKind kind,
  required String prefix,
  required String rawReference,
}) {
  final scrubbedRef = scrubStructuredDiagnosticRef(rawReference);
  return JsonLdWarning._preScrubbed(
    kind,
    scrubFreeFormDiagnosticMessage('$prefix: $scrubbedRef'),
  );
}
