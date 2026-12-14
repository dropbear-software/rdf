import '../model.dart';
import 'iris.dart';

/// W3C RDF 1.2 (`http://www.w3.org/1999/02/22-rdf-syntax-ns#`) lazy [IriTerm]
/// vocabulary catalog.
abstract final class Rdf {
  /// `rdf:type`.
  static final IriTerm type = IriTerm.parse(RdfIris.type);

  /// RDF 1.2 `rdf:reifies`.
  static final IriTerm reifies = IriTerm.parse(RdfIris.reifies);

  /// `rdf:subject`.
  static final IriTerm subject = IriTerm.parse(RdfIris.subject);

  /// `rdf:predicate`.
  static final IriTerm predicate = IriTerm.parse(RdfIris.predicate);

  /// `rdf:object`.
  static final IriTerm object = IriTerm.parse(RdfIris.object);

  /// `rdf:first`.
  static final IriTerm first = IriTerm.parse(RdfIris.first);

  /// `rdf:rest`.
  static final IriTerm rest = IriTerm.parse(RdfIris.rest);

  /// `rdf:value`.
  static final IriTerm value = IriTerm.parse(RdfIris.value);

  /// `rdf:nil`.
  static final IriTerm nil = IriTerm.parse(RdfIris.nil);

  /// `rdf:langString`.
  static final IriTerm langString = kRdfLangStringIri;

  /// RDF 1.2 `rdf:dirLangString`.
  static final IriTerm dirLangString = kRdfDirLangStringIri;

  /// RDF 1.2 `rdf:JSON`.
  static final IriTerm json = IriTerm.parse(RdfIris.json);

  /// `rdf:HTML`.
  static final IriTerm html = IriTerm.parse(RdfIris.html);

  /// `rdf:XMLLiteral`.
  static final IriTerm xmlLiteral = IriTerm.parse(RdfIris.xmlLiteral);

  /// `rdf:Property`.
  static final IriTerm property = IriTerm.parse(RdfIris.property);

  /// `rdf:Statement`.
  static final IriTerm statement = IriTerm.parse(RdfIris.statement);

  /// `rdf:List`.
  static final IriTerm list = IriTerm.parse(RdfIris.list);

  /// `rdf:Alt`.
  static final IriTerm alt = IriTerm.parse(RdfIris.alt);

  /// `rdf:Bag`.
  static final IriTerm bag = IriTerm.parse(RdfIris.bag);

  /// `rdf:Seq`.
  static final IriTerm seq = IriTerm.parse(RdfIris.seq);

  /// `[JSON-LD11]` `rdf:CompoundLiteral` (archaic in favor of
  /// `rdf:dirLangString`; retained for JSON-LD compatibility).
  static final IriTerm compoundLiteral = IriTerm.parse(RdfIris.compoundLiteral);

  /// `[JSON-LD11]` `rdf:language` (archaic in favor of `rdf:dirLangString`;
  /// retained for JSON-LD compatibility).
  static final IriTerm language = IriTerm.parse(RdfIris.language);

  /// `[JSON-LD11]` `rdf:direction` (archaic in favor of `rdf:dirLangString`;
  /// retained for JSON-LD compatibility).
  static final IriTerm direction = IriTerm.parse(RdfIris.direction);

  /// `[RDF-PLAIN-LITERAL]` `rdf:PlainLiteral` (only used in OWL 2).
  static final IriTerm plainLiteral = IriTerm.parse(RdfIris.plainLiteral);

  /// `[RDF-PLAIN-LITERAL]` `rdf:langRange` (only used in OWL 2).
  static final IriTerm langRange = IriTerm.parse(RdfIris.langRange);

  /// `[RDF-INTEROP]` `rdf:PropositionForm` (reserved for basic encoding of
  /// propositions).
  static final IriTerm propositionForm = IriTerm.parse(RdfIris.propositionForm);

  /// `[RDF-INTEROP]` `rdf:propositionFormSubject` (reserved for basic encoding
  /// of propositions).
  static final IriTerm propositionFormSubject = IriTerm.parse(
    RdfIris.propositionFormSubject,
  );

  /// `[RDF-INTEROP]` `rdf:propositionFormPredicate` (reserved for basic
  /// encoding of propositions).
  static final IriTerm propositionFormPredicate = IriTerm.parse(
    RdfIris.propositionFormPredicate,
  );

  /// `[RDF-INTEROP]` `rdf:propositionFormObject` (reserved for basic encoding
  /// of propositions).
  static final IriTerm propositionFormObject = IriTerm.parse(
    RdfIris.propositionFormObject,
  );

  /// Returns the container membership property [IriTerm] `rdf:_<index>`.
  ///
  /// Throws [RangeError] if [index] is outside `1..9007199254740991`.
  static IriTerm li(int index) => IriTerm.parse(RdfIris.li(index));

  /// Returns the container membership property [IriTerm] `rdf:_<index>` for
  /// arbitrary-precision positive [index] values (`>= BigInt.one`).
  ///
  /// Throws [RangeError] if `index < BigInt.one`.
  static IriTerm liBigInt(BigInt index) =>
      IriTerm.parse(RdfIris.liBigInt(index));

  /// Returns `true` when [term] is an [IriTerm] matching the W3C RDF 1.2
  /// container membership property pattern `rdf:_nnn` (`nnn >= 1`, no leading
  /// zeros).
  static bool isContainerMembershipProperty(RdfTerm term) =>
      term is IriTerm && RdfIris.isContainerMembershipIri(term.value);

  /// Parses the positive container membership index `nnn` (`>= 1`) when [term]
  /// is a valid `rdf:_nnn` [IriTerm], or returns `null` otherwise.
  static BigInt? tryParseContainerIndex(RdfTerm term) =>
      term is IriTerm ? RdfIris.tryParseContainerIndex(term.value) : null;
}
