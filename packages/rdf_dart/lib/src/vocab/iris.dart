/// Maximum container membership index (`rdf:_n`) representable as an exact
/// integer across Native VM, WebAssembly, and JavaScript (`2^53 - 1`).
const int kMaxRdfContainerIndex = 9007199254740991;

/// W3C RDF 1.2 (`http://www.w3.org/1999/02/22-rdf-syntax-ns#`) `const String`
/// IRI constants.
abstract final class RdfIris {
  /// Standard W3C RDF namespace IRI prefix.
  static const String namespace = 'http://www.w3.org/1999/02/22-rdf-syntax-ns#';

  /// IRI for `rdf:type`.
  static const String type = '${namespace}type';

  /// IRI for RDF 1.2 `rdf:reifies`.
  static const String reifies = '${namespace}reifies';

  /// IRI for `rdf:subject`.
  static const String subject = '${namespace}subject';

  /// IRI for `rdf:predicate`.
  static const String predicate = '${namespace}predicate';

  /// IRI for `rdf:object`.
  static const String object = '${namespace}object';

  /// IRI for `rdf:first`.
  static const String first = '${namespace}first';

  /// IRI for `rdf:rest`.
  static const String rest = '${namespace}rest';

  /// IRI for `rdf:value`.
  static const String value = '${namespace}value';

  /// IRI for `rdf:nil`.
  static const String nil = '${namespace}nil';

  /// IRI for `rdf:langString`.
  static const String langString = '${namespace}langString';

  /// IRI for RDF 1.2 `rdf:dirLangString`.
  static const String dirLangString = '${namespace}dirLangString';

  /// IRI for RDF 1.2 `rdf:JSON`.
  static const String json = '${namespace}JSON';

  /// IRI for `rdf:HTML`.
  static const String html = '${namespace}HTML';

  /// IRI for `rdf:XMLLiteral`.
  static const String xmlLiteral = '${namespace}XMLLiteral';

  /// IRI for `rdf:Property`.
  static const String property = '${namespace}Property';

  /// IRI for `rdf:Statement`.
  static const String statement = '${namespace}Statement';

  /// IRI for `rdf:List`.
  static const String list = '${namespace}List';

  /// IRI for `rdf:Alt`.
  static const String alt = '${namespace}Alt';

  /// IRI for `rdf:Bag`.
  static const String bag = '${namespace}Bag';

  /// IRI for `rdf:Seq`.
  static const String seq = '${namespace}Seq';

  /// IRI for `[JSON-LD11]` `rdf:CompoundLiteral` (archaic in favor of
  /// `rdf:dirLangString`; retained for JSON-LD compatibility).
  static const String compoundLiteral = '${namespace}CompoundLiteral';

  /// IRI for `[JSON-LD11]` `rdf:language` (archaic in favor of
  /// `rdf:dirLangString`; retained for JSON-LD compatibility).
  static const String language = '${namespace}language';

  /// IRI for `[JSON-LD11]` `rdf:direction` (archaic in favor of
  /// `rdf:dirLangString`; retained for JSON-LD compatibility).
  static const String direction = '${namespace}direction';

  /// IRI for `[RDF-PLAIN-LITERAL]` `rdf:PlainLiteral` (only used in OWL 2).
  static const String plainLiteral = '${namespace}PlainLiteral';

  /// IRI for `[RDF-PLAIN-LITERAL]` `rdf:langRange` (only used in OWL 2).
  static const String langRange = '${namespace}langRange';

  /// IRI for `[RDF-INTEROP]` `rdf:PropositionForm` (reserved for basic encoding
  /// of propositions).
  static const String propositionForm = '${namespace}PropositionForm';

  /// IRI for `[RDF-INTEROP]` `rdf:propositionFormSubject` (reserved for basic
  /// encoding of propositions).
  static const String propositionFormSubject =
      '${namespace}propositionFormSubject';

  /// IRI for `[RDF-INTEROP]` `rdf:propositionFormPredicate` (reserved for basic
  /// encoding of propositions).
  static const String propositionFormPredicate =
      '${namespace}propositionFormPredicate';

  /// IRI for `[RDF-INTEROP]` `rdf:propositionFormObject` (reserved for basic
  /// encoding of propositions).
  static const String propositionFormObject =
      '${namespace}propositionFormObject';

  /// Returns the container membership property IRI `rdf:_<index>` (for example,
  /// `http://www.w3.org/1999/02/22-rdf-syntax-ns#_1`).
  ///
  /// Throws [RangeError] if [index] is outside `1..9007199254740991`.
  static String li(int index) {
    RangeError.checkValueInInterval(index, 1, kMaxRdfContainerIndex, 'index');
    return '${namespace}_$index';
  }

  /// Returns the container membership property IRI `rdf:_<index>` for
  /// arbitrary-precision positive [index] values (including indices exceeding
  /// `2^53 - 1` on JavaScript).
  ///
  /// Throws [RangeError] if `index < BigInt.one`.
  static String liBigInt(BigInt index) {
    if (index < BigInt.one) {
      throw RangeError('Container membership index must be >= 1: $index');
    }
    return '${namespace}_$index';
  }

  /// Returns `true` when [iri] matches W3C RDF 1.2 Schema §7.1.5 / §8.2
  /// container membership property syntax
  /// (`http://www.w3.org/1999/02/22-rdf-syntax-ns#_[1-9][0-9]*`).
  ///
  /// Rejects `rdf:_0` and leading-zero forms such as `rdf:_01`, and supports
  /// arbitrary-precision decimal indices exceeding `2^53 - 1` identically
  /// across Native VM, WebAssembly, and JavaScript.
  static bool isContainerMembershipIri(String iri) =>
      isRdfContainerMembershipIri(iri);

  /// Parses the positive container membership index `nnn` (`>= 1`) from [iri]
  /// when [isContainerMembershipIri] holds, or returns `null` otherwise without
  /// throwing.
  static BigInt? tryParseContainerIndex(String iri) {
    if (!isRdfContainerMembershipIri(iri)) {
      return null;
    }
    return BigInt.parse(iri.substring(_kRdfContainerMembershipPrefix.length));
  }
}

/// W3C RDFS 1.2 (`http://www.w3.org/2000/01/rdf-schema#`) `const String` IRI
/// constants.
abstract final class RdfsIris {
  /// Standard W3C RDFS namespace IRI prefix.
  static const String namespace = 'http://www.w3.org/2000/01/rdf-schema#';

  /// IRI for `rdfs:domain`.
  static const String domain = '${namespace}domain';

  /// IRI for `rdfs:range`.
  static const String range = '${namespace}range';

  /// IRI for `rdfs:subClassOf`.
  static const String subClassOf = '${namespace}subClassOf';

  /// IRI for `rdfs:subPropertyOf`.
  static const String subPropertyOf = '${namespace}subPropertyOf';

  /// IRI for `rdfs:member`.
  static const String member = '${namespace}member';

  /// IRI for `rdfs:comment`.
  static const String comment = '${namespace}comment';

  /// IRI for `rdfs:seeAlso`.
  static const String seeAlso = '${namespace}seeAlso';

  /// IRI for `rdfs:isDefinedBy`.
  static const String isDefinedBy = '${namespace}isDefinedBy';

  /// IRI for `rdfs:label`.
  static const String label = '${namespace}label';

  /// IRI for `rdfs:Resource`.
  static const String resource = '${namespace}Resource';

  /// IRI for `rdfs:Literal`.
  static const String literal = '${namespace}Literal';

  /// IRI for `rdfs:Datatype`.
  static const String datatype = '${namespace}Datatype';

  /// IRI for `rdfs:Class` (named `rdfsClass` to avoid Dart's reserved `class`
  /// keyword).
  static const String rdfsClass = '${namespace}Class';

  /// IRI for RDFS 1.2 `rdfs:Proposition`.
  static const String proposition = '${namespace}Proposition';

  /// IRI for `rdfs:Container`.
  static const String container = '${namespace}Container';

  /// IRI for `rdfs:ContainerMembershipProperty`.
  static const String containerMembershipProperty =
      '${namespace}ContainerMembershipProperty';
}

const String _kRdfContainerMembershipPrefix = '${RdfIris.namespace}_';

/// Returns `true` when [iri] matches the W3C RDF container membership property
/// pattern `http://www.w3.org/1999/02/22-rdf-syntax-ns#_[1-9][0-9]*`.
///
/// Scans ASCII digits directly without `int.parse`, rejecting `rdf:_0` and
/// leading-zero forms such as `rdf:_01` while supporting arbitrary-precision
/// indices exceeding `2^53 - 1` identically across VM, Wasm, and JavaScript.
bool isRdfContainerMembershipIri(String iri) {
  const prefixLen = _kRdfContainerMembershipPrefix.length; // 44
  if (iri.length <= prefixLen ||
      !iri.startsWith(_kRdfContainerMembershipPrefix)) {
    return false;
  }
  final firstDigit = iri.codeUnitAt(prefixLen);
  if (firstDigit < 0x31 || firstDigit > 0x39) {
    return false;
  }
  for (var i = prefixLen + 1; i < iri.length; i++) {
    final cu = iri.codeUnitAt(i);
    if (cu < 0x30 || cu > 0x39) {
      return false;
    }
  }
  return true;
}
