/// Standalone tree-shakeable W3C RDF 1.1 and RDF 1.2 N-Quads codec
/// (`application/n-quads`).
///
/// Import this library alongside `package:rdf_dart/rdf_dart.dart` to parse and
/// serialize `Dataset` instances in W3C Canonical N-Quads (`c14n`) format
/// without pulling `NTriplesCodec` or `package:rdf_dart/isomorphism.dart` into
/// compiled JavaScript or WebAssembly bundles.
library;

export 'src/codec/nquads_codec.dart'
    show NQuadsCodec, NQuadsDecoder, NQuadsEncoder, nquads;
