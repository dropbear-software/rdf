/// Standalone tree-shakeable W3C RDF 1.1 and RDF 1.2 N-Quads codec
/// (`application/n-quads`).
///
/// Import this library alongside `package:rdf_dart/rdf_dart.dart` to parse and
/// serialize `Dataset` instances in per-statement W3C Canonical N-Quads
/// (`c14n`) format without pulling `NTriplesCodec`,
/// `package:rdf_dart/isomorphism.dart`, or
/// `package:rdf_dart/canonicalization.dart` into compiled JavaScript or
/// WebAssembly bundles.
///
/// Note: `nquads.encode` formats individual lines in `Dataset.quads` iteration
/// order using `BlankNode.debugLabel` or encounter-order labels (`_:b0`,
/// `_:b1`, ...). To compute an order-independent W3C `RDFC-1.0` dataset
/// serialization with deterministic cryptographic `_:c14n*` blank-node labels
/// and globally sorted lines over RDF 1.1 datasets, use `rdfc10` in
/// `package:rdf_dart/canonicalization.dart`.
library;

export 'src/codec/nquads_codec.dart'
    show NQuadsCodec, NQuadsDecoder, NQuadsEncoder, nquads;
