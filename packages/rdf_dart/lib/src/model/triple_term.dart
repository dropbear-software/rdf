part of '../model.dart';

const core.int _kTripleTermHashSeed = 0x27d4eb2d;

/// Quoted W3C RDF 1.2 triple term (Concepts §3.6), valid exclusively in the
/// object slot of [Triple] and [Quad].
///
/// Memoizes [isGround] and [hashCode] in `O(1)` at construction and compares
/// ([==]) and formats ([toString]) nested [TripleTerm] chains iteratively so
/// deep reification chains (`10,000+` levels) run in `O(1)` call-stack space.
final class TripleTerm extends RdfTerm {
  /// Underlying quoted [Triple].
  final Triple triple;

  @override
  final bool isGround;

  @override
  final core.int hashCode;

  const TripleTerm._(this.triple, this.isGround, this.hashCode);

  /// Wraps [triple] as an object-position RDF 1.2 [TripleTerm].
  factory TripleTerm(Triple triple) => TripleTerm._(
    triple,
    triple.isGround,
    Object.hash(
          _kTripleTermHashSeed,
          triple.subject,
          triple.predicate,
          triple.object,
        ) &
        0x3fffffff,
  );

  /// Convenience constructor creating `TripleTerm(Triple(subject, predicate, object))`.
  factory TripleTerm.from(
    RdfSubject subject,
    IriTerm predicate,
    RdfTerm object,
  ) => TripleTerm(Triple(subject, predicate, object));

  /// Quoted triple's subject.
  RdfSubject get subject => triple.subject;

  /// Quoted triple's predicate.
  IriTerm get predicate => triple.predicate;

  /// Quoted triple's object.
  RdfTerm get object => triple.object;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! TripleTerm ||
        hashCode != other.hashCode ||
        isGround != other.isGround) {
      return false;
    }
    return _triplesEqualIterative(triple, other.triple);
  }

  @override
  String toString() {
    final buf = StringBuffer();
    _writeTermIterative(buf, this);
    return buf.toString();
  }
}
