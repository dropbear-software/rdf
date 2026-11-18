import 'dart:core';
import 'dart:core' as core;

import 'package:iri/iri.dart';
import 'package:xsd/xsd.dart';

import 'diagnostics.dart';
import 'language_tag.dart';
import 'vocab/iris.dart';

part 'model/blank_node.dart';
part 'model/iri_term.dart';
part 'model/literal.dart';
part 'model/statement.dart';
part 'model/triple_term.dart';

/// Root of the closed W3C RDF 1.2 term hierarchy (Concepts §3.2).
///
/// Every [RdfTerm] is an [IriTerm], [BlankNode], [Literal], or [TripleTerm],
/// and is valid in the object slot of every [Triple] and [Quad].
sealed class RdfTerm {
  /// Creates an [RdfTerm].
  const RdfTerm();

  /// Whether no [BlankNode] appears in this term (or recursively inside a
  /// [TripleTerm]).
  bool get isGround;
}

/// Closed union of RDF terms permitted as [Triple] subjects and [Dataset] graph
/// names ([IriTerm] | [BlankNode]) under W3C RDF 1.2 Concepts §3.1 and §4.
sealed class RdfSubject extends RdfTerm {
  /// Creates an [RdfSubject].
  const RdfSubject();
}

/// Alias for RDF terms valid as `Dataset` and [Quad] graph names (§4).
typedef RdfGraphName = RdfSubject;

/// Shared lazy `IriTerm` singleton for `rdf:langString`.
final IriTerm kRdfLangStringIri = IriTerm.parse(RdfIris.langString);

/// Shared lazy `IriTerm` singleton for `rdf:dirLangString`.
final IriTerm kRdfDirLangStringIri = IriTerm.parse(RdfIris.dirLangString);

/// Shared lazy `IriTerm` singleton for `xsd:string`.
final IriTerm kXsdStringIri = IriTerm.parse(XsdIris.string);

/// Shared lazy `IriTerm` singleton for `xsd:integer`.
final IriTerm kXsdIntegerIri = IriTerm.parse(XsdIris.integer);
