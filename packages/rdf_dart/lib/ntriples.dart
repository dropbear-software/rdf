/// Standalone tree-shakeable W3C RDF 1.1 and RDF 1.2 N-Triples codec
/// (`application/n-triples`).
///
/// Import this library alongside `package:rdf_dart/rdf_dart.dart` to parse and
/// serialize `Graph` instances in W3C Canonical N-Triples (`c14n`) format
/// without pulling `Dataset`, `NQuadsCodec`, or `package:rdf_dart/isomorphism.dart`
/// into compiled JavaScript or WebAssembly bundles.
library;

export 'src/codec/ntriples_codec.dart'
    show NTriplesCodec, NTriplesDecoder, NTriplesEncoder, ntriples;
