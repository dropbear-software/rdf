part of '../model.dart';

/// Asserted W3C RDF 1.2 statement `(subject, predicate, object)` (Concepts
/// §3.1).
final class Triple {
  /// Statement subject ([IriTerm] or [BlankNode]).
  final RdfSubject subject;

  /// Statement predicate ([IriTerm]).
  final IriTerm predicate;

  /// Statement object ([IriTerm], [BlankNode], [Literal], or [TripleTerm]).
  final RdfTerm object;

  /// Creates an asserted [Triple].
  const Triple(this.subject, this.predicate, this.object);

  /// Whether neither [subject] nor [object] contains a [BlankNode]
  /// ([predicate] is always an [IriTerm], and [TripleTerm] memoizes `isGround`
  /// in `O(1)`).
  bool get isGround => subject.isGround && object.isGround;

  /// Wraps this statement as an object-position RDF 1.2 [TripleTerm].
  TripleTerm toTerm() => TripleTerm(this);

  /// Wraps this statement as a Dataset [Quad] in [graphName] (`null` = default
  /// graph).
  Quad inGraph([RdfGraphName? graphName]) => Quad(this, graphName);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Triple && _triplesEqualIterative(this, other));

  @override
  core.int get hashCode => Object.hash(subject, predicate, object) & 0x3fffffff;

  /// Returns a Trojan-Source-hardened human debug representation using
  /// isolate-global blank-node IDs.
  ///
  /// For W3C N-Triples or Turtle wire serialization, use
  /// `package:rdf_dart/ntriples.dart` or `package:rdf_dart/turtle.dart`
  /// instead.
  @override
  String toString() {
    final buf = StringBuffer();
    _writeSubject(buf, subject);
    buf.writeCharCode(0x20);
    writeNTriplesIri(buf, predicate.value);
    buf.writeCharCode(0x20);
    _writeTermIterative(buf, object);
    buf.write(' .');
    return buf.toString();
  }
}

/// W3C RDF 1.2 Dataset statement pairing a [Triple] with an optional
/// [RdfGraphName] (Concepts §4.3).
final class Quad {
  /// Underlying [Triple] `(subject, predicate, object)`.
  final Triple triple;

  /// Named graph identifier, or `null` when this quad belongs to the Dataset's
  /// default graph.
  final RdfGraphName? graphName;

  /// Creates a [Quad] from [triple] and optional [graphName] (`null` = default
  /// graph).
  const Quad(this.triple, [this.graphName]);

  /// Convenience constructor creating `Quad(Triple(subject, predicate, object), graphName)`.
  Quad.fromTerms(
    RdfSubject subject,
    IriTerm predicate,
    RdfTerm object, [
    this.graphName,
  ]) : triple = Triple(subject, predicate, object);

  /// Statement subject (`triple.subject`).
  RdfSubject get subject => triple.subject;

  /// Statement predicate (`triple.predicate`).
  IriTerm get predicate => triple.predicate;

  /// Statement object (`triple.object`).
  RdfTerm get object => triple.object;

  /// Whether this quad belongs to the default graph (`graphName == null`).
  bool get isDefaultGraph => graphName == null;

  /// Whether neither [graphName] nor [triple] contains a [BlankNode].
  bool get isGround => (graphName?.isGround ?? true) && triple.isGround;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Quad && graphName == other.graphName && triple == other.triple);

  @override
  core.int get hashCode => Object.hash(triple, graphName) & 0x3fffffff;

  /// Returns a Trojan-Source-hardened human debug representation using
  /// isolate-global blank-node IDs.
  ///
  /// For W3C N-Quads or TriG wire serialization, use
  /// `package:rdf_dart/nquads.dart` or `package:rdf_dart/trig.dart` instead.
  @override
  String toString() {
    final buf = StringBuffer();
    _writeSubject(buf, triple.subject);
    buf.writeCharCode(0x20);
    writeNTriplesIri(buf, triple.predicate.value);
    buf.writeCharCode(0x20);
    _writeTermIterative(buf, triple.object);
    final g = graphName;
    if (g != null) {
      buf.writeCharCode(0x20);
      _writeSubject(buf, g);
    }
    buf.write(' .');
    return buf.toString();
  }
}

bool _triplesEqualIterative(Triple a, Triple b) {
  var curA = a;
  var curB = b;
  while (true) {
    if (identical(curA, curB)) {
      return true;
    }
    if (curA.subject != curB.subject || curA.predicate != curB.predicate) {
      return false;
    }
    final objA = curA.object;
    final objB = curB.object;
    if (identical(objA, objB)) {
      return true;
    }
    if (objA is TripleTerm && objB is TripleTerm) {
      if (objA.hashCode != objB.hashCode || objA.isGround != objB.isGround) {
        return false;
      }
      curA = objA.triple;
      curB = objB.triple;
      continue;
    }
    return objA == objB;
  }
}

void _writeSubject(StringBuffer buf, RdfSubject subject) {
  switch (subject) {
    case IriTerm(:final value):
      writeNTriplesIri(buf, value);
    case BlankNode():
      buf.write(subject.toString());
  }
}

void _writeTermIterative(StringBuffer buf, RdfTerm term) {
  var current = term;
  var depth = 0;
  unwrap:
  while (true) {
    switch (current) {
      case TripleTerm(:final triple):
        buf.write('<<( ');
        _writeSubject(buf, triple.subject);
        buf.writeCharCode(0x20);
        writeNTriplesIri(buf, triple.predicate.value);
        buf.writeCharCode(0x20);
        current = triple.object;
        depth++;
      case IriTerm(:final value):
        writeNTriplesIri(buf, value);
        break unwrap;
      case BlankNode():
        buf.write(current.toString());
        break unwrap;
      case Literal():
        current._writeTo(buf);
        break unwrap;
    }
  }
  for (var i = 0; i < depth; i++) {
    buf.write(' )>>');
  }
}
