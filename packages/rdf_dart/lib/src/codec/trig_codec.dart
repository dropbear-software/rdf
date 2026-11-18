import 'dart:convert';

import 'package:iri/iri.dart';

import '../dataset.dart';
import '../graph.dart';
import '../model.dart';
import 'block_parser.dart';
import 'canonical_writer.dart';

/// Default W3C RDF 1.2 TriG codec instance.
const TrigCodec trig = TrigCodec();

/// Tree-shakeable `dart:convert` [Codec] for W3C RDF 1.1 and RDF 1.2 TriG
/// (`application/trig`).
final class TrigCodec extends Codec<Dataset, String> {
  @override
  final TrigEncoder encoder;

  @override
  final TrigDecoder decoder;

  /// Creates a [TrigCodec] with configurable [encoder] and [decoder].
  const TrigCodec({
    this.encoder = const TrigEncoder(),
    this.decoder = const TrigDecoder(),
  });

  /// Decodes [encoded] into a new [Dataset], resolving relative IRI references
  /// against `baseIri ?? decoder.baseIri`.
  @override
  Dataset decode(String encoded, {Iri? baseIri}) =>
      decoder.decodeInto(encoded, InMemoryDataset(), baseIri: baseIri);
}

/// Converts RDF [Dataset] instances into valid W3C RDF 1.2 TriG strings.
final class TrigEncoder extends Converter<Dataset, String> {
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
  /// Callers wanting an automatic header can pass `dataset.minimumProfile`.
  final RdfVersionProfile? version;

  /// Creates a [TrigEncoder].
  const TrigEncoder({this.preserveBlankNodeLabels = true, this.version});

  @override
  String convert(Dataset input) {
    final buffer = StringBuffer();
    encodeTo(input, buffer);
    return buffer.toString();
  }

  /// Writes [input] to [out] using one dataset-wide blank-node label scope
  /// without building a full-document [String] in memory.
  ///
  /// Typed on [Dataset] (rather than `Iterable<Quad>`) so future
  /// pretty-printing extensions retain indexed dataset access.
  void encodeTo(Dataset input, StringSink out) {
    final explicitVersion = version;
    if (explicitVersion != null) {
      writeVersionDirective(out, explicitVersion);
    }
    final labeler = BlankNodeLabeler(preserveLabels: preserveBlankNodeLabels);
    for (final triple in input.defaultGraph.triples) {
      writeCanonicalTriple(out, triple, labeler.resolve);
    }
    for (final graphName in input.namedGraphNames) {
      writeCanonicalSubject(out, graphName, labeler.resolve);
      out.write(' {\n');
      for (final triple in input.namedGraph(graphName).triples) {
        out.write('  ');
        writeCanonicalTriple(out, triple, labeler.resolve);
      }
      out.write('}\n');
    }
  }

  /// Starts a single-conversion chunked sink writing `32,768`-code-unit
  /// batches to [sink].
  ///
  /// Throws [StateError] if `add` is called more than once or after `close`.
  @override
  Sink<Dataset> startChunkedConversion(Sink<String> sink) =>
      SingleValueEncoderSink<Dataset>(
        sink,
        encodeTo,
        encoderName: 'TrigEncoder',
        valueTypeName: 'Dataset',
      );
}

/// Parses W3C RDF 1.1 and RDF 1.2 TriG documents and streams into [Dataset]
/// collections.
final class TrigDecoder extends Converter<String, Dataset> {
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

  /// Creates a [TrigDecoder].
  const TrigDecoder({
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
  Dataset convert(String input) => decodeInto(input, InMemoryDataset());

  /// Parses [input] directly into [target] using `baseIri ?? this.baseIri` and
  /// a fresh document-wide blank-node scope without allocating an intermediate
  /// [InMemoryDataset], returning [target].
  ///
  /// If [FormatException] is thrown mid-document, quads emitted prior to the
  /// failure remain in [target].
  Dataset decodeInto(String input, Dataset target, {Iri? baseIri}) {
    _checkBounds();
    parseTurtleOrTrigDocument(
      input,
      allowGraphBlocks: true,
      initialBaseIri: baseIri ?? this.baseIri,
      maxNestingDepth: maxNestingDepth,
      maxInputLength: maxInputLength,
      maxDecodedIriLength: maxDecodedIriLength,
      onStatement: (s, p, o, g) => target.addQuad(Quad.fromTerms(s, p, o, g)),
    );
    return target;
  }

  /// Buffers UTF-16 chunks up to [maxInputLength] and parses the accumulated
  /// document on stream close using [baseIri].
  @override
  StringConversionSink startChunkedConversion(Sink<Dataset> sink) {
    _checkBounds();
    return DocumentBufferingStringSink(
      maxInputLength: maxInputLength,
      onComplete: (document) {
        final dataset = decodeInto(document, InMemoryDataset());
        sink
          ..add(dataset)
          ..close();
      },
    );
  }
}
