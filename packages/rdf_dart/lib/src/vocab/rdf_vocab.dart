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

  /// RDF 1.2 `rdf:CompoundLiteral`.
  static final IriTerm compoundLiteral = IriTerm.parse(RdfIris.compoundLiteral);

  /// RDF 1.2 `rdf:language`.
  static final IriTerm language = IriTerm.parse(RdfIris.language);

  /// RDF 1.2 `rdf:direction`.
  static final IriTerm direction = IriTerm.parse(RdfIris.direction);

  /// Returns the container membership property [IriTerm] `rdf:_<index>`.
  ///
  /// Throws [RangeError] if [index] is outside `1..9007199254740991`.
  static IriTerm li(int index) => IriTerm.parse(RdfIris.li(index));
}
