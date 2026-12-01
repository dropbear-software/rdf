import 'dart:convert';

import 'package:iri/iri.dart';
import 'package:rdf_dart/ntriples.dart' show NTriplesDecoder, NTriplesEncoder;
import 'package:rdf_dart/rdf_dart.dart' show Graph;
import 'package:rdf_dart/turtle.dart' show TurtleDecoder, TurtleEncoder;

/// Protocol-neutral HTTP media-type adapter for RDF [Graph] payloads, shared
/// across GSP (`0.1.0`) and future SPARQL Protocol `CONSTRUCT`/`DESCRIBE`
/// (`0.2.0`).
///
/// Implemented as independent `const` subclasses so `dart2js` and `dart2wasm`
/// dead-code elimination tree-shakes unreferenced RDF parsers and serializers
/// when a caller supplies a custom codec list (such as
/// `const [RdfGraphMediaCodec.ntriples]`).
sealed class RdfGraphMediaCodec {
  const RdfGraphMediaCodec._();

  /// W3C RDF 1.1 & 1.2 Turtle (`text/turtle`, `.ttl`).
  static const RdfGraphMediaCodec turtle = _TurtleGraphMediaCodec();

  /// W3C RDF 1.1 & 1.2 N-Triples (`application/n-triples`, `.nt`; also accepts
  /// legacy `text/plain` when decoding inbound payloads).
  static const RdfGraphMediaCodec ntriples = _NTriplesGraphMediaCodec();

  /// Default ordered codec list (`turtle` preferred over `ntriples`).
  static const List<RdfGraphMediaCodec> defaultCodecs = <RdfGraphMediaCodec>[
    turtle,
    ntriples,
  ];

  /// Canonical lowercase HTTP media type (`type/subtype`) advertised in
  /// `Accept` and outbound `Content-Type` headers.
  String get primaryMimeType;

  /// Additional lowercase media types accepted during inbound `Content-Type`
  /// decoding (not matched during outbound `Accept` negotiation).
  List<String> get additionalMimeTypes;

  /// Lowercase filename extensions (including leading `'.'`) recognized when
  /// inferring `multipart/form-data` part media types.
  List<String> get fileExtensions;

  /// Parses [input] directly into [target] using a fresh blank-node scope and
  /// optional [baseIri].
  void decodeInto(String input, Graph target, {Iri? baseIri});

  /// Lazily encodes [graph] on `listen()` as ~32 KB UTF-8 byte chunks without
  /// materializing a contiguous whole-graph [String] or emitting unsolicited
  /// inline `VERSION` directives.
  Stream<List<int>> encodeUtf8Stream(Graph graph);
}

final class _TurtleGraphMediaCodec extends RdfGraphMediaCodec {
  const _TurtleGraphMediaCodec() : super._();

  @override
  String get primaryMimeType => 'text/turtle';

  @override
  List<String> get additionalMimeTypes => const <String>[];

  @override
  List<String> get fileExtensions => const <String>['.ttl'];

  @override
  void decodeInto(String input, Graph target, {Iri? baseIri}) {
    const TurtleDecoder().decodeInto(input, target, baseIri: baseIri);
  }

  @override
  Stream<List<int>> encodeUtf8Stream(Graph graph) =>
      Stream<Graph>.value(graph)
          .transform(const TurtleEncoder().fuse(utf8.encoder));
}

final class _NTriplesGraphMediaCodec extends RdfGraphMediaCodec {
  const _NTriplesGraphMediaCodec() : super._();

  @override
  String get primaryMimeType => 'application/n-triples';

  @override
  List<String> get additionalMimeTypes => const <String>['text/plain'];

  @override
  List<String> get fileExtensions => const <String>['.nt'];

  @override
  void decodeInto(String input, Graph target, {Iri? baseIri}) {
    const NTriplesDecoder().decodeInto(input, target);
  }

  @override
  Stream<List<int>> encodeUtf8Stream(Graph graph) =>
      Stream<Graph>.value(graph)
          .transform(const NTriplesEncoder().fuse(utf8.encoder));
}
