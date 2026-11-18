part of '../model.dart';

/// Maximum characters kept from a sanitized [BlankNode.debugLabel] suffix.
const core.int _kMaxBlankNodeDebugLabelLength = 32;

core.int _nextBlankNodeDebugId = 0;

/// Anonymous local RDF blank node (W3C RDF 1.2 Concepts §3.5) with opaque
/// object-reference identity.
///
/// Equality ([==]) and [hashCode] use inherited [Object] reference identity
/// (`identical` and [identityHashCode]), so two separately constructed
/// [BlankNode] instances never merge even when given the same [debugLabel].
final class BlankNode extends RdfSubject {
  /// Optional non-semantic hint used for human-readable debug [toString] output
  /// and preserved by default when unclaimed during serialization in
  /// `package:rdf_dart/ntriples.dart`, `package:rdf_dart/nquads.dart`,
  /// `package:rdf_dart/turtle.dart`, and `package:rdf_dart/trig.dart`;
  /// ignored by [==] and [hashCode].
  final String? debugLabel;

  final core.int _debugId;

  /// Allocates a fresh anonymous [BlankNode] with optional [debugLabel].
  BlankNode([this.debugLabel]) : _debugId = ++_nextBlankNodeDebugId;

  @override
  bool get isGround => false;

  @override
  String toString() {
    final raw = debugLabel;
    if (raw == null || raw.isEmpty) {
      return '_:b$_debugId';
    }
    final sanitized = _sanitizeDebugLabel(raw);
    if (sanitized.isEmpty) {
      return '_:b$_debugId';
    }
    return '_:b${_debugId}_$sanitized';
  }
}

String _sanitizeDebugLabel(String raw) {
  final buf = StringBuffer();
  var written = 0;
  for (
    var i = 0;
    i < raw.length && written < _kMaxBlankNodeDebugLabelLength;
    i++
  ) {
    final cu = raw.codeUnitAt(i);
    final isAlphaNum =
        (cu >= 0x30 && cu <= 0x39) ||
        (cu >= 0x41 && cu <= 0x5A) ||
        (cu >= 0x61 && cu <= 0x7A);
    if (isAlphaNum) {
      buf.writeCharCode(cu);
      written++;
    }
  }
  return buf.toString();
}
