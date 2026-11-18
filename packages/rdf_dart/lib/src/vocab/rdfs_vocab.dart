import '../model.dart';
import 'iris.dart';

/// W3C RDFS 1.2 (`http://www.w3.org/2000/01/rdf-schema#`) lazy [IriTerm]
/// vocabulary catalog.
abstract final class Rdfs {
  /// `rdfs:domain`.
  static final IriTerm domain = IriTerm.parse(RdfsIris.domain);

  /// `rdfs:range`.
  static final IriTerm range = IriTerm.parse(RdfsIris.range);

  /// `rdfs:subClassOf`.
  static final IriTerm subClassOf = IriTerm.parse(RdfsIris.subClassOf);

  /// `rdfs:subPropertyOf`.
  static final IriTerm subPropertyOf = IriTerm.parse(RdfsIris.subPropertyOf);

  /// `rdfs:member`.
  static final IriTerm member = IriTerm.parse(RdfsIris.member);

  /// `rdfs:comment`.
  static final IriTerm comment = IriTerm.parse(RdfsIris.comment);

  /// `rdfs:seeAlso`.
  static final IriTerm seeAlso = IriTerm.parse(RdfsIris.seeAlso);

  /// `rdfs:isDefinedBy`.
  static final IriTerm isDefinedBy = IriTerm.parse(RdfsIris.isDefinedBy);

  /// `rdfs:label`.
  static final IriTerm label = IriTerm.parse(RdfsIris.label);

  /// `rdfs:Resource`.
  static final IriTerm resource = IriTerm.parse(RdfsIris.resource);

  /// `rdfs:Literal`.
  static final IriTerm literal = IriTerm.parse(RdfsIris.literal);

  /// `rdfs:Datatype`.
  static final IriTerm datatype = IriTerm.parse(RdfsIris.datatype);

  /// `rdfs:Class` (named `rdfsClass` to avoid Dart's reserved `class` keyword).
  static final IriTerm rdfsClass = IriTerm.parse(RdfsIris.rdfsClass);

  /// RDFS 1.2 `rdfs:Proposition`.
  static final IriTerm proposition = IriTerm.parse(RdfsIris.proposition);

  /// `rdfs:Container`.
  static final IriTerm container = IriTerm.parse(RdfsIris.container);

  /// `rdfs:ContainerMembershipProperty`.
  static final IriTerm containerMembershipProperty = IriTerm.parse(
    RdfsIris.containerMembershipProperty,
  );
}
