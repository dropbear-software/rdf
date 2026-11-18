/// Standalone tree-shakeable W3C RDF 1.1 and RDF 1.2 TriG codec
/// (`application/trig`).
///
/// Import this library alongside `package:rdf_dart/rdf_dart.dart` to parse and
/// serialize `Dataset` instances in W3C RDF 1.2 TriG format—supporting Turtle
/// statement syntax plus `{ ... }` default-graph blocks, `<g> { ... }`,
/// `_:b { ... }`, `[] { ... }`, and `GRAPH <g> { ... }` named-graph blocks,
/// external `baseIri` overrides, and whole-document buffered
/// `utf8.decoder.fuse(trig.decoder)` stream conversion—without pulling
/// `TurtleCodec`, `NTriplesCodec`, `NQuadsCodec`, or
/// `package:rdf_dart/isomorphism.dart` into compiled JavaScript or WebAssembly
/// bundles.
library;

export 'src/codec/trig_codec.dart'
    show TrigCodec, TrigDecoder, TrigEncoder, trig;
