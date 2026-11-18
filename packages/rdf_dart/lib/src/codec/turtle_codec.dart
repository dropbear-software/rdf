import 'dart:convert';

import 'package:iri/iri.dart';

import '../graph.dart';
import '../model.dart';
import 'block_parser.dart';
import 'canonical_writer.dart';

/// Default W3C RDF 1.2 Turtle codec instance.
const TurtleCodec turtle = TurtleCodec();

/// Tree-shakeable `dart:convert` [Codec] for W3C RDF 1.1 and RDF 1.2 Turtle
/// (`text/turtle`).
final class TurtleCodec extends Codec<Graph, String> {
  @override
  final TurtleEncoder encoder;

  @override
  final TurtleDecoder decoder;

  /// Creates a [TurtleCodec] with configurable [encoder] and [decoder].
  const TurtleCodec({
    this.encoder = const TurtleEncoder(),
    this.decoder = const TurtleDecoder(),
  });

  /// Decodes [encoded] into a new [Graph], resolving relative IRI references
  /// against `baseIri ?? decoder.baseIri`.
  @override
  Graph decode(String encoded, {Iri? baseIri}) =>
      decoder.decodeInto(encoded, InMemoryGraph(), baseIri: baseIri);
}

/// Converts RDF [Graph] instances into valid W3C RDF 1.2 Turtle strings.
final class TurtleEncoder extends Converter<Graph, String> {
  /// When `true` (default), preserves valid unclaimed [BlankNode.debugLabel]
  /// suffixes per encode session and falls back to sequential `_:b0`, `_:b1`
  /// on unlabeled, syntactically invalid, or colliding blank nodes.
  ///
  /// When `false`, numbers all encountered blank nodes sequentially (`_:b0`,
  /// `_:b1`, ...) in encounter order.
  final bool preserveBlankNodeLabels;

  /// Optional explicit W3C RDF `VERSION` directive (`VERSION "<label>"\n`)
  /// emitted before statements (default `null`).
  ///
  /// Callers wanting an automatic header can pass `graph.minimumProfile`.
  final RdfVersionProfile? version;

  /// Creates a [TurtleEncoder].
  const TurtleEncoder({this.preserveBlankNodeLabels = true, this.version});

  @override
  String convert(Graph input) {
    final buffer = StringBuffer();
    encodeTo(input, buffer);
    return buffer.toString();
  }

  /// Writes [input] to [out] using a single blank-node label scope without
  /// building a full-document [String] in memory.
  ///
  /// Typed on [Graph] (rather than `Iterable<Triple>`) so future
  /// pretty-printing extensions retain indexed graph access.
  void encodeTo(Graph input, StringSink out) {
    final explicitVersion = version;
    if (explicitVersion != null) {
      writeVersionDirective(out, explicitVersion);
    }
    final labeler = BlankNodeLabeler(preserveLabels: preserveBlankNodeLabels);
    for (final triple in input.triples) {
      writeCanonicalTriple(out, triple, labeler.resolve);
    }
  }

  /// Starts a single-conversion chunked sink writing `32,768`-code-unit
  /// batches to [sink].
  ///
  /// Throws [StateError] if `add` is called more than once or after `close`.
  @override
  Sink<Graph> startChunkedConversion(Sink<String> sink) =>
      SingleValueEncoderSink<Graph>(
        sink,
        encodeTo,
        encoderName: 'TurtleEncoder',
        valueTypeName: 'Graph',
      );
}

/// Parses W3C RDF 1.1 and RDF 1.2 Turtle documents and streams into [Graph]
/// collections.
final class TurtleDecoder extends Converter<String, Graph> {
  /// Default maximum open syntactic container depth (`16,384`).
  static const int defaultMaxNestingDepth = 16384;

  /// Default maximum UTF-16 code units permitted per document (`134,217,728`).
  static const int defaultMaxInputLength = 134217728;

  /// Default maximum UTF-16 code units permitted per decoded IRI (`32,768`).
  static const int defaultMaxDecodedIriLength = 32768;

  /// Optional initial base IRI used to resolve relative `<IRIREF>`s before any
  /// in-document `@base` or `BASE` directive.
  final Iri? baseIri;

  /// Maximum open syntactic container depth (`[`, `(`, `<<`, `<<(`, `{|`;
  /// `1` permits outermost containers without nesting; `0` rejects all
  /// non-empty container expressions, permitting only atomic `[]` and `()`).
  final int maxNestingDepth;

  /// Maximum UTF-16 code units permitted in a decoded document or stream.
  final int maxInputLength;

  /// Maximum UTF-16 code units permitted in any expanded `PrefixedName` or
  /// resolved `<IRIREF>` string.
  final int maxDecodedIriLength;

  /// Creates a [TurtleDecoder].
  const TurtleDecoder({
    this.baseIri,
    this.maxNestingDepth = defaultMaxNestingDepth,
    this.maxInputLength = defaultMaxInputLength,
    this.maxDecodedIriLength = defaultMaxDecodedIriLength,
  }) : assert(maxNestingDepth >= 0),
       assert(maxInputLength > 0),
       assert(maxDecodedIriLength > 0);

  void _checkBounds() => validateBlockDecoderBounds(
    maxNestingDepth: maxNestingDepth,
    maxInputLength: maxInputLength,
    maxDecodedIriLength: maxDecodedIriLength,
  );

  @override
  Graph convert(String input) => decodeInto(input, InMemoryGraph());

  /// Parses [input] directly into [target] using `baseIri ?? this.baseIri` and
  /// a fresh blank-node scope without allocating an intermediate
  /// [InMemoryGraph], returning [target].
  ///
  /// If [FormatException] is thrown mid-document, statements emitted prior to
  /// the failure remain in [target].
  Graph decodeInto(String input, Graph target, {Iri? baseIri}) {
    _checkBounds();
    parseTurtleOrTrigDocument(
      input,
      allowGraphBlocks: false,
      initialBaseIri: baseIri ?? this.baseIri,
      maxNestingDepth: maxNestingDepth,
      maxInputLength: maxInputLength,
      maxDecodedIriLength: maxDecodedIriLength,
      onStatement: (s, p, o, _) => target.add(Triple(s, p, o)),
    );
    return target;
  }

  /// Buffers UTF-16 chunks up to [maxInputLength] and parses the accumulated
  /// document on stream close using [baseIri].
  @override
  StringConversionSink startChunkedConversion(Sink<Graph> sink) {
    _checkBounds();
    return DocumentBufferingStringSink(
      maxInputLength: maxInputLength,
      onComplete: (document) {
        final graph = decodeInto(document, InMemoryGraph());
        sink
          ..add(graph)
          ..close();
      },
    );
  }
}
