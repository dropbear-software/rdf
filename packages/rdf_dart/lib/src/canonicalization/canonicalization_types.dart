import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto show sha256, sha384;

import '../graph.dart';
import '../model.dart';

const String _kLowerHexDigits = '0123456789abcdef';

/// Synchronous byte-level digest callback accepting UTF-8 input bytes and
/// returning raw digest bytes (each in `0..255`, non-empty).
typedef RdfDigestFunction = List<int> Function(Uint8List utf8Bytes);

/// Cryptographic hash strategy for W3C RDFC-1.0 digest computation.
///
/// Built-in [sha256] and [sha384] presets are implemented as independent
/// `const` subclasses rather than an `enum` `switch`, allowing `dart2js` and
/// `dart2wasm` dead-code elimination to strip 64-bit `Sha384`/`Sha512` state
/// when only default [sha256] is referenced (and to strip `package:crypto`
/// entirely when only [RdfHashAlgorithm.custom] is referenced).
sealed class RdfHashAlgorithm {
  const RdfHashAlgorithm._();

  /// Normative default W3C RDFC-1.0 hash algorithm (`SHA-256`).
  static const RdfHashAlgorithm sha256 = _Sha256HashAlgorithm();

  /// Optional W3C RDFC-1.0 hash algorithm (`SHA-384`).
  static const RdfHashAlgorithm sha384 = _Sha384HashAlgorithm();

  /// Custom synchronous byte-level digest strategy.
  ///
  /// On each hash invocation, `RdfCanonicalizer` encodes the input string as
  /// UTF-8 ([Uint8List]), invokes [digest], validates that the returned byte
  /// list is non-empty and every element lies in `0..255` (throwing
  /// [FormatException] otherwise), and formats the digest as lowercase ASCII
  /// hexadecimal (`[0-9a-f]`).
  const factory RdfHashAlgorithm.custom(RdfDigestFunction digest) =
      _CustomHashAlgorithm;

  /// Computes the lowercase ASCII hexadecimal digest of UTF-8 encoded [input].
  String hashUtf8(String input);
}

final class _Sha256HashAlgorithm extends RdfHashAlgorithm {
  const _Sha256HashAlgorithm() : super._();

  @override
  String hashUtf8(String input) =>
      crypto.sha256.convert(utf8.encode(input)).toString();
}

final class _Sha384HashAlgorithm extends RdfHashAlgorithm {
  const _Sha384HashAlgorithm() : super._();

  @override
  String hashUtf8(String input) =>
      crypto.sha384.convert(utf8.encode(input)).toString();
}

final class _CustomHashAlgorithm extends RdfHashAlgorithm {
  final RdfDigestFunction _digest;

  const _CustomHashAlgorithm(this._digest) : super._();

  @override
  String hashUtf8(String input) {
    final bytes = _digest(utf8.encode(input));
    final len = bytes.length;
    if (len == 0) {
      throw const FormatException(
        'Custom RdfDigestFunction returned an empty byte list.',
      );
    }
    final hexUnits = Uint8List(len * 2);
    if (bytes is Uint8List) {
      for (var i = 0; i < len; i++) {
        final byte = bytes[i];
        hexUnits[i * 2] = _kLowerHexDigits.codeUnitAt(byte >>> 4);
        hexUnits[i * 2 + 1] = _kLowerHexDigits.codeUnitAt(byte & 0x0F);
      }
    } else {
      for (var i = 0; i < len; i++) {
        final byte = bytes[i];
        if (byte < 0 || byte > 0xFF) {
          throw FormatException(
            'Custom RdfDigestFunction returned out-of-range byte value at '
            'index $i (expected 0..255).',
          );
        }
        hexUnits[i * 2] = _kLowerHexDigits.codeUnitAt((byte >> 4) & 0x0F);
        hexUnits[i * 2 + 1] = _kLowerHexDigits.codeUnitAt(byte & 0x0F);
      }
    }
    return String.fromCharCodes(hexUnits);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _CustomHashAlgorithm && _digest == other._digest);

  @override
  int get hashCode => Object.hash(_CustomHashAlgorithm, _digest);
}

/// Immutable result of W3C RDFC-1.0 dataset canonicalization (§4.4 Step 7).
///
/// All three blank-node maps store unprefixed W3C `BLANK_NODE_LABEL` strings
/// (`'e0'`, `'b0'`, `'c14n0'`, without leading `'_:'`). Because canonicalizing
/// a `Dataset` never clones or mutates caller graphs, [blankNodeLabels] and
/// [inputBlankNodeIdentifierMap] can be queried directly using caller-held
/// [BlankNode] references.
final class CanonicalizedDataset {
  /// Globally Unicode-code-point-sorted W3C Canonical N-Quads representation.
  final String canonicalNQuads;

  /// Number of distinct quads serialized into [canonicalNQuads].
  final int quadCount;

  /// Unmodifiable map from each input [BlankNode] to its unprefixed canonical
  /// identifier (`'c14n0'`, `'c14n1'`, ...).
  final Map<BlankNode, String> blankNodeLabels;

  /// Unmodifiable map from each input [BlankNode] to its collision-safe
  /// unprefixed input identifier (`'e0'`, `'b0'`, ...).
  final Map<BlankNode, String> inputBlankNodeIdentifierMap;

  /// Unmodifiable map from unprefixed input blank-node identifier to
  /// unprefixed canonical identifier (`'c14n0'`, `'c14n1'`, ...), iterating
  /// entries in canonical issuance order (W3C RDFC-1.0 §4.4 Step 6).
  final Map<String, String> issuedIdentifiersMap;

  CanonicalizedDataset._({
    required this.canonicalNQuads,
    required this.quadCount,
    required this.blankNodeLabels,
    required this.inputBlankNodeIdentifierMap,
    required this.issuedIdentifiersMap,
  });

  /// Returns a fixed-size diagnostic summary omitting statement payloads and
  /// IRI credentials.
  @override
  String toString() =>
      'CanonicalizedDataset(quadCount: $quadCount, '
      'issuedBlankNodes: ${issuedIdentifiersMap.length})';
}

/// Package-internal constructor helper wrapping blank-node maps in
/// [Map.unmodifiable] views.
CanonicalizedDataset createCanonicalizedDataset({
  required String canonicalNQuads,
  required int quadCount,
  required Map<BlankNode, String> blankNodeLabels,
  required Map<BlankNode, String> inputBlankNodeIdentifierMap,
  required Map<String, String> issuedIdentifiersMap,
}) => CanonicalizedDataset._(
  canonicalNQuads: canonicalNQuads,
  quadCount: quadCount,
  blankNodeLabels: Map<BlankNode, String>.unmodifiable(blankNodeLabels),
  inputBlankNodeIdentifierMap: Map<BlankNode, String>.unmodifiable(
    inputBlankNodeIdentifierMap,
  ),
  issuedIdentifiersMap: Map<String, String>.unmodifiable(issuedIdentifiersMap),
);

/// Exception thrown when an input `Dataset` contains an RDF 1.2 (`1.2-basic`
/// or `1.2`) construct unsupported by W3C RDFC-1.0.
///
/// W3C RDFC-1.0 is defined strictly over RDF 1.1 datasets and leaves blank
/// nodes nested inside quoted `TripleTerm`s and `@lang--dir` directional
/// language tags undefined. Implements [Exception] (rather than `Error`) so
/// ingestion pipelines decoding external RDF 1.2 documents can catch and route
/// rejected datasets via `on Exception catch`.
final class CanonicalizationProfileException implements Exception {
  /// RDF version profile (`rdf12Basic` or `rdf12`) of the first offending quad
  /// encountered during dataset scanning.
  final RdfVersionProfile detectedProfile;

  /// Bounded, `Bidi_Control`-escaped, `//***@`-credential-redacted excerpt of
  /// the offending quad.
  final String offendingQuadExcerpt;

  /// Creates a [CanonicalizationProfileException].
  const CanonicalizationProfileException(
    this.detectedProfile,
    this.offendingQuadExcerpt,
  );

  /// Human-readable diagnostic message describing the rejected profile and
  /// redacted quad excerpt.
  String get message =>
      'RDFC-1.0 canonicalization supports only RDF 1.1 datasets '
      '(detected ${detectedProfile.label} construct in quad: '
      '$offendingQuadExcerpt).';

  @override
  String toString() => 'CanonicalizationProfileException: $message';
}

/// Exception thrown when W3C RDFC-1.0 `Hash N-Degree Quads` exceeds configured
/// `maxWorkSteps` or `maxRecursionDepth` complexity bounds.
final class CanonicalizationComplexityException implements Exception {
  /// Name of the breached quota (`'maxWorkSteps'` or `'maxRecursionDepth'`).
  final String limitName;

  /// Maximum configured budget for [limitName].
  final int maxAllowed;

  /// Observed count that breached [maxAllowed].
  final int observed;

  /// Creates a [CanonicalizationComplexityException].
  const CanonicalizationComplexityException(
    this.limitName,
    this.maxAllowed,
    this.observed,
  );

  @override
  String toString() =>
      'CanonicalizationComplexityException: RDFC-1.0 canonicalization exceeded '
      '$limitName ($observed > $maxAllowed).';
}
