/// Options configuring W3C JSON-LD 1.1 Serialize RDF as JSON-LD (`fromRdf`,
/// Section 8.4).
///
/// Imports only `quotas.dart` so `fromRdf` and `JsonLdEncoder` remain
/// independent of Context Processing, Expansion, `toRdf`, document loaders, and
/// `package:rfc8785`.
library;

import '../quotas.dart';

/// Options for `fromRdf`.
final class JsonLdFromRdfOptions {
  /// Whether `xsd:boolean`, finite `xsd:integer`, and finite `xsd:double`
  /// literals convert to native JSON booleans and numbers (`false` by default).
  final bool useNativeTypes;

  /// Whether `rdf:type` triples serialize as explicit `rdf:type` property
  /// entries rather than `@type` arrays (`false` by default).
  final bool useRdfType;

  /// Whether output maps and subject lists sort keys in Unicode scalar
  /// code-point order (`false` by default).
  final bool ordered;

  /// Optional W3C JSON-LD 1.1 directional string decoding mode (`i18n-datatype`
  /// or `compound-literal`).
  final RdfDirectionMode? rdfDirection;

  /// Whether `rdf:JSON` literals permit the 66 Unicode noncharacters (`false`
  /// by default, enforcing strict RFC 7493 I-JSON parity with `package:rdf_dart`
  /// `RdfDatatype.json`).
  final bool allowJsonNoncharacters;

  /// Whether valid, unclaimed `BlankNode.debugLabel` suffixes are preserved in
  /// encounter order (`true` by default; `false` numbers all blank nodes
  /// sequentially as `_:b0`, `_:b1`, ...).
  final bool preserveBlankNodeLabels;

  /// Resource quotas bounding input statement count and `rdf:JSON` parsing.
  final JsonLdQuotas quotas;

  /// Creates an immutable `fromRdf` configuration.
  const JsonLdFromRdfOptions({
    this.useNativeTypes = false,
    this.useRdfType = false,
    this.ordered = false,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.preserveBlankNodeLabels = true,
    this.quotas = const JsonLdQuotas(),
  });
}
