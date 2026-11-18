/// Standalone tree-shakeable W3C RDF 1.1 and RDF 1.2 Turtle codec
/// (`text/turtle`).
///
/// Import this library alongside `package:rdf_dart/rdf_dart.dart` to parse and
/// serialize `Graph` instances in W3C RDF 1.2 Turtle format—supporting
/// `@prefix` / `PREFIX`, `@base` / `BASE` (plus external `baseIri` via
/// `Iri.parse` / `Iri.fromUri`), `@version` / `VERSION`, `[ ... ]` property
/// lists, `( ... )` collections, `<<( ... )>>` triple terms, `<< ... >>`
/// reified triples, `{| ... |}` annotations, and whole-document buffered
/// `utf8.decoder.fuse(turtle.decoder)` stream conversion—without pulling
/// `Dataset`, `TrigCodec`, `NTriplesCodec`, `NQuadsCodec`, or
/// `package:rdf_dart/isomorphism.dart` into compiled JavaScript or WebAssembly
/// bundles.
library;

export 'src/codec/turtle_codec.dart'
    show TurtleCodec, TurtleDecoder, TurtleEncoder, turtle;
