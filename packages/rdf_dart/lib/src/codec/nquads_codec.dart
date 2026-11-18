import 'dart:convert';

import '../dataset.dart';
import '../graph.dart';
import '../model.dart';
import 'canonical_writer.dart';
import 'line_parser.dart';

/// Default canonical W3C RDF 1.2 N-Quads codec instance.
const NQuadsCodec nquads = NQuadsCodec();

/// Tree-shakeable `dart:convert` [Codec] for W3C RDF 1.1 and RDF 1.2 N-Quads
/// (`application/n-quads`), encoding [Dataset] instances to Canonical N-Quads
/// by default.
final class NQuadsCodec extends Codec<Dataset, String> {
  @override
  final NQuadsEncoder encoder;

  @override
  final NQuadsDecoder decoder;

  /// Creates an [NQuadsCodec] with configurable [encoder] and [decoder].
  const NQuadsCodec({
    this.encoder = const NQuadsEncoder(),
    this.decoder = const NQuadsDecoder(),
  });
}

/// Converts RDF [Dataset] instances into W3C Canonical N-Quads strings.
final class NQuadsEncoder extends Converter<Dataset, String> {
  /// When `true` (default), preserves valid unclaimed [BlankNode.debugLabel]
  /// suffixes per encode session and falls back to sequential `_:b0`, `_:b1`
  /// on unlabeled, syntactically invalid, or colliding blank nodes.
  ///
  /// When `false`, numbers all encountered blank nodes sequentially (`_:b0`,
  /// `_:b1`, ...) in encounter order.
  final bool preserveBlankNodeLabels;

  /// Optional explicit W3C RDF `VERSION` announcement (`VERSION "<label>"\n`)
  /// emitted before statements (non-canonical; default `null` for strict W3C
  /// Canonical N-Quads).
  ///
  /// Callers wanting an automatic header can pass `dataset.minimumProfile`.
  final RdfVersionProfile? version;

  /// Creates an [NQuadsEncoder].
  const NQuadsEncoder({this.preserveBlankNodeLabels = true, this.version});

  @override
  String convert(Dataset input) {
    final buffer = StringBuffer();
    encodeTo(input.quads, buffer);
    return buffer.toString();
  }

  /// Writes [quads] to [out] using a single blank-node label scope without
  /// allocating an intermediate [Dataset].
  void encodeTo(Iterable<Quad> quads, StringSink out) {
    final explicitVersion = version;
    if (explicitVersion != null) {
      writeVersionDirective(out, explicitVersion);
    }
    final labeler = BlankNodeLabeler(preserveLabels: preserveBlankNodeLabels);
    for (final quad in quads) {
      writeCanonicalQuad(out, quad, labeler.resolve);
    }
  }

  /// Starts a single-conversion chunked sink writing ~32 KB batches to [sink].
  ///
  /// Throws [StateError] if `add` is called more than once or after `close`.
  @override
  Sink<Dataset> startChunkedConversion(Sink<String> sink) =>
      _SingleDatasetEncoderSink(this, sink);
}

final class _SingleDatasetEncoderSink implements Sink<Dataset> {
  final NQuadsEncoder _encoder;
  final BatchingStringSink _out;
  bool _hasAdded = false;
  bool _isClosed = false;

  _SingleDatasetEncoderSink(this._encoder, Sink<String> downstream)
    : _out = BatchingStringSink(downstream);

  @override
  void add(Dataset data) {
    if (_isClosed) {
      throw StateError('Sink has already been closed.');
    }
    if (_hasAdded) {
      throw StateError(
        'NQuadsEncoder chunked conversion accepts at most one Dataset per '
        'conversion.',
      );
    }
    _hasAdded = true;
    _encoder.encodeTo(data.quads, _out);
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

/// Parses W3C RDF 1.1 and RDF 1.2 N-Quads documents and streams into [Dataset]
/// collections.
final class NQuadsDecoder extends Converter<String, Dataset> {
  /// Default maximum nested `<<( ... )>>` [TripleTerm] depth (`16,384`).
  static const int defaultMaxTripleTermDepth = 16384;

  /// Default maximum UTF-16 code units permitted per line (`16 MiB`).
  static const int defaultMaxLineLength = 16777216;

  /// Maximum nested `<<( ... )>>` [TripleTerm] depth permitted per statement
  /// (depth `1` is the outermost `<<(`; `0` rejects all triple terms).
  final int maxTripleTermDepth;

  /// Maximum UTF-16 code units permitted in a single line before EOL.
  final int maxLineLength;

  /// Creates an [NQuadsDecoder].
  const NQuadsDecoder({
    this.maxTripleTermDepth = defaultMaxTripleTermDepth,
    this.maxLineLength = defaultMaxLineLength,
  }) : assert(maxTripleTermDepth >= 0),
       assert(maxLineLength > 0);

  void _checkBounds() => validateDecoderBounds(
    maxTripleTermDepth: maxTripleTermDepth,
    maxLineLength: maxLineLength,
  );

  @override
  Dataset convert(String input) => decodeInto(input, InMemoryDataset());

  /// Parses [input] directly into [target] using a fresh blank-node scope for
  /// [input] without allocating an intermediate [InMemoryDataset], returning
  /// [target].
  ///
  /// If [FormatException] is thrown mid-document, quads from preceding valid
  /// lines remain in [target].
  Dataset decodeInto(String input, Dataset target) {
    _checkBounds();
    parseDocumentLines(
      input,
      allowGraphLabel: true,
      maxTripleTermDepth: maxTripleTermDepth,
      maxLineLength: maxLineLength,
      onStatement: (s, p, o, g) => target.addQuad(Quad.fromTerms(s, p, o, g)),
    );
    return target;
  }

  @override
  StringConversionSink startChunkedConversion(Sink<Dataset> sink) {
    _checkBounds();
    final dataset = InMemoryDataset();
    return LineBufferingStringSink(
      allowGraphLabel: true,
      maxTripleTermDepth: maxTripleTermDepth,
      maxLineLength: maxLineLength,
      onStatement: (s, p, o, g) => dataset.addQuad(Quad.fromTerms(s, p, o, g)),
      onDone: () {
        sink
          ..add(dataset)
          ..close();
      },
    );
  }
}
