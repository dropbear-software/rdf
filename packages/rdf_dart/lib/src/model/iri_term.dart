part of '../model.dart';

/// RDF IRI term (W3C RDF 1.2 Concepts §3.3) wrapping a validated `package:iri`
/// [Iri].
///
/// Note on JavaScript runtimes (`dart2js` / V8): slicing small substrings out
/// of multi-megabyte source buffers via non-zero `start`/`end` in [parse] or
/// [tryParse] can retain a V8 `SlicedString` reference to the parent buffer if
/// stored in long-lived graph collections; pass detached strings or intern
/// parsed IRIs when retaining beyond the source buffer's lifetime.
final class IriTerm extends RdfSubject implements Comparable<IriTerm> {
  /// Underlying validated [Iri].
  final Iri iri;

  /// Wraps an already-validated [Iri] as an RDF [IriTerm].
  const IriTerm(this.iri);

  /// Validates `input[start..end)` as an RFC 3987 / RDF 1.2 IRI with a scheme.
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  /// Throws [FormatException] if `input[start..end)` is not a valid IRI.
  factory IriTerm.parse(String input, [core.int start = 0, core.int? end]) =>
      IriTerm(Iri.parse(input, start, end));

  /// Validates `input[start..end)` as an IRI, or returns `null` when invalid.
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  static IriTerm? tryParse(String input, [core.int start = 0, core.int? end]) {
    final parsed = Iri.tryParse(input, start, end);
    return parsed != null ? IriTerm(parsed) : null;
  }

  /// Creates an [IriTerm] from a schemed `dart:core` [Uri].
  ///
  /// Throws [FormatException] if [uri] has no scheme or fails IRI validation.
  factory IriTerm.fromUri(Uri uri) => IriTerm(Iri.fromUri(uri));

  /// Exact validated IRI string (`iri.value`).
  String get value => iri.value;

  @override
  bool get isGround => true;

  /// Delegates to [Iri.compareTo] (Unicode scalar code-point order).
  @override
  core.int compareTo(IriTerm other) => iri.compareTo(other.iri);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is IriTerm && iri == other.iri);

  @override
  core.int get hashCode => iri.hashCode;

  @override
  String toString() => formatNTriplesIri(iri.value);
}
