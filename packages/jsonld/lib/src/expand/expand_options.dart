/// Tier 1B immutable configuration options for W3C JSON-LD 1.1 Expansion
/// (`expand`, `expandAsync`) and RDF 1.1 deserialization (`toRdf`,
/// `toRdfAsync`).
library;

import 'package:iri/iri.dart';

import '../input.dart';
import '../quotas.dart';

/// Options for `expand` and `expandAsync`.
final class JsonLdExpandOptions {
  /// Optional base IRI overriding the document's physical base IRI (`null` by
  /// default).
  final Iri? baseIri;

  /// Optional external context applied prior to expanding the input document.
  final JsonLdContextInput? expandContext;

  /// Whether map keys are processed and emitted in Unicode scalar code-point
  /// order (`false` by default).
  final bool ordered;

  /// Whether `@type: @json` values permit the 66 Unicode noncharacters (`false`
  /// by default, enforcing strict RFC 7493 I-JSON totality with `toRdf` and
  /// `package:rdf_dart` `RdfDatatype.json`).
  final bool allowJsonNoncharacters;

  /// Resource quotas protecting against context bombs, deep nesting, and
  /// container amplification.
  final JsonLdQuotas quotas;

  /// Optional callback notified on non-fatal W3C JSON-LD 1.1 keyword-like ignores
  /// or malformed language tags.
  final JsonLdWarningCallback? onWarning;

  /// Creates an immutable `expand` / `expandAsync` configuration.
  const JsonLdExpandOptions({
    this.baseIri,
    this.expandContext,
    this.ordered = false,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}

/// Options for `toRdf` and `toRdfAsync`.
final class JsonLdToRdfOptions {
  /// Optional base IRI overriding the document's physical base IRI (`null` by
  /// default).
  final Iri? baseIri;

  /// Optional external context applied prior to expanding the input document.
  final JsonLdContextInput? expandContext;

  /// Optional W3C JSON-LD 1.1 RDF 1.1 base-direction serialization mode
  /// (`i18n-datatype` or `compound-literal`; `null` ignores `@direction`).
  final RdfDirectionMode? rdfDirection;

  /// Whether `@type: @json` values permit the 66 Unicode noncharacters (`false`
  /// by default, selecting `jcsIJson` in `package:rfc8785`).
  final bool allowJsonNoncharacters;

  /// Resource quotas protecting against context bombs, deep nesting, and quad
  /// amplification.
  final JsonLdQuotas quotas;

  /// Optional callback notified whenever W3C JSON-LD 1.1 rules omit an
  /// unresolved relative IRI, malformed IRI/tag/datatype, or blank-node
  /// predicate.
  final JsonLdWarningCallback? onWarning;

  /// Creates an immutable `toRdf` / `toRdfAsync` configuration.
  const JsonLdToRdfOptions({
    this.baseIri,
    this.expandContext,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });
}
