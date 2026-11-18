import 'dart:convert';

import '../graph.dart';
import '../model.dart';
import 'canonical_writer.dart';
import 'line_parser.dart';

/// Default canonical W3C RDF 1.2 N-Triples codec instance.
const NTriplesCodec ntriples = NTriplesCodec();

/// Tree-shakeable `dart:convert` [Codec] for W3C RDF 1.1 and RDF 1.2
/// N-Triples (`application/n-triples`), encoding [Graph] instances to
/// Canonical N-Triples by default.
final class NTriplesCodec extends Codec<Graph, String> {
  @override
  final NTriplesEncoder encoder;

  @override
  final NTriplesDecoder decoder;

  /// Creates an [NTriplesCodec] with configurable [encoder] and [decoder].
  const NTriplesCodec({
    this.encoder = const NTriplesEncoder(),
    this.decoder = const NTriplesDecoder(),
  });
}

/// Converts RDF [Graph] instances into W3C Canonical N-Triples strings.
final class NTriplesEncoder extends Converter<Graph, String> {
  /// When `true` (default), preserves valid unclaimed [BlankNode.debugLabel]
  /// suffixes per encode session and falls back to sequential `_:b0`, `_:b1`
  /// on unlabeled, syntactically invalid, or colliding blank nodes.
  ///
  /// When `false`, numbers all encountered blank nodes sequentially (`_:b0`,
  /// `_:b1`, ...) in encounter order.
  final bool preserveBlankNodeLabels;

  /// Optional explicit W3C RDF `VERSION` announcement (`VERSION "<label>"\n`)
  /// emitted before statements (non-canonical; default `null` for strict W3C
  /// Canonical N-Triples).
  ///
  /// Callers wanting an automatic header can pass `graph.minimumProfile`.
  final RdfVersionProfile? version;

  /// Creates an [NTriplesEncoder].
  const NTriplesEncoder({this.preserveBlankNodeLabels = true, this.version});

  @override
  String convert(Graph input) {
    final buffer = StringBuffer();
    encodeTo(input.triples, buffer);
    return buffer.toString();
  }

  /// Writes [triples] to [out] using a single blank-node label scope without
  /// allocating an intermediate [Graph].
  void encodeTo(Iterable<Triple> triples, StringSink out) {
    final explicitVersion = version;
    if (explicitVersion != null) {
      writeVersionDirective(out, explicitVersion);
    }
    final labeler = BlankNodeLabeler(preserveLabels: preserveBlankNodeLabels);
    for (final triple in triples) {
      writeCanonicalTriple(out, triple, labeler.resolve);
    }
  }

  /// Starts a single-conversion chunked sink writing ~32 KB batches to [sink].
  ///
  /// Throws [StateError] if `add` is called more than once or after `close`.
  @override
  Sink<Graph> startChunkedConversion(Sink<String> sink) =>
      _SingleGraphEncoderSink(this, sink);
}

final class _SingleGraphEncoderSink implements Sink<Graph> {
  final NTriplesEncoder _encoder;
  final BatchingStringSink _out;
  bool _hasAdded = false;
  bool _isClosed = false;

  _SingleGraphEncoderSink(this._encoder, Sink<String> downstream)
    : _out = BatchingStringSink(downstream);

  @override
  void add(Graph data) {
    if (_isClosed) {
      throw StateError('Sink has already been closed.');
    }
    if (_hasAdded) {
      throw StateError(
        'NTriplesEncoder chunked conversion accepts at most one Graph per '
        'conversion.',
      );
    }
    _hasAdded = true;
    _encoder.encodeTo(data.triples, _out);
    _out.flush();
  }

  @override
  void close() {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    _out.close();
  }
}

/// Parses W3C RDF 1.1 and RDF 1.2 N-Triples documents and streams into [Graph]
/// collections.
final class NTriplesDecoder extends Converter<String, Graph> {
  /// Default maximum nested `<<( ... )>>` [TripleTerm] depth (`16,384`).
  static const int defaultMaxTripleTermDepth = 16384;

  /// Default maximum UTF-16 code units permitted per line (`16 MiB`).
  static const int defaultMaxLineLength = 16777216;

  /// Maximum nested `<<( ... )>>` [TripleTerm] depth permitted per statement
  /// (depth `1` is the outermost `<<(`; `0` rejects all triple terms).
  final int maxTripleTermDepth;

  /// Maximum UTF-16 code units permitted in a single line before EOL.
  final int maxLineLength;

  /// Creates an [NTriplesDecoder].
  const NTriplesDecoder({
    this.maxTripleTermDepth = defaultMaxTripleTermDepth,
    this.maxLineLength = defaultMaxLineLength,
  }) : assert(maxTripleTermDepth >= 0),
       assert(maxLineLength > 0);

  void _checkBounds() => validateDecoderBounds(
    maxTripleTermDepth: maxTripleTermDepth,
    maxLineLength: maxLineLength,
  );

  @override
  Graph convert(String input) => decodeInto(input, InMemoryGraph());

  /// Parses [input] directly into [target] using a fresh blank-node scope for
  /// [input] without allocating an intermediate [InMemoryGraph], returning
  /// [target].
  ///
  /// If [FormatException] is thrown mid-document, triples from preceding valid
  /// lines remain in [target].
  Graph decodeInto(String input, Graph target) {
    _checkBounds();
    parseDocumentLines(
      input,
      allowGraphLabel: false,
      maxTripleTermDepth: maxTripleTermDepth,
      maxLineLength: maxLineLength,
      onStatement: (s, p, o, _) => target.add(Triple(s, p, o)),
    );
    return target;
  }

  @override
  StringConversionSink startChunkedConversion(Sink<Graph> sink) {
    _checkBounds();
    final graph = InMemoryGraph();
    return LineBufferingStringSink(
      allowGraphLabel: false,
      maxTripleTermDepth: maxTripleTermDepth,
      maxLineLength: maxLineLength,
      onStatement: (s, p, o, _) => graph.add(Triple(s, p, o)),
      onDone: () {
        sink
          ..add(graph)
          ..close();
      },
    );
  }
}
