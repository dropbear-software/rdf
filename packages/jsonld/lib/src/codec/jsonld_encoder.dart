import 'dart:convert';

import 'package:rdf_dart/rdf_dart.dart';

import '../from_rdf/from_rdf_options.dart';
import '../from_rdf/from_rdf_processor.dart';
import '../json/json_writer.dart';
import '../quotas.dart';

/// Serializes RDF 1.1 [Dataset] instances into W3C Expanded JSON-LD strings.
///
/// Emits context-free Expanded JSON-LD so [JsonLdEncoder] never links Context
/// Processing, Compaction, Expansion, Document Loaders, or `package:rfc8785`
/// into web bundles.
final class JsonLdEncoder extends Converter<Dataset, String> {
  /// Whether `xsd:boolean`, finite `xsd:integer`, and finite `xsd:double`
  /// literals convert to native JSON booleans and numbers.
  final bool useNativeTypes;

  /// Whether `rdf:type` triples serialize as explicit `rdf:type` property
  /// entries rather than `@type` arrays.
  final bool useRdfType;

  /// Whether output maps and subject lists sort keys in Unicode scalar
  /// code-point order.
  final bool ordered;

  /// Optional W3C JSON-LD 1.1 directional string decoding mode.
  final RdfDirectionMode? rdfDirection;

  /// Whether `rdf:JSON` literals permit the 66 Unicode noncharacters (`false`
  /// by default).
  final bool allowJsonNoncharacters;

  /// Whether valid, unclaimed `BlankNode.debugLabel` suffixes are preserved in
  /// encounter order (`true` by default).
  final bool preserveBlankNodeLabels;

  /// Resource quotas bounding input statement count and `rdf:JSON` parsing.
  final JsonLdQuotas quotas;

  /// Creates a stateless RDF 1.1 [Dataset] to Expanded JSON-LD encoder.
  const JsonLdEncoder({
    this.useNativeTypes = false,
    this.useRdfType = false,
    this.ordered = false,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.preserveBlankNodeLabels = true,
    this.quotas = const JsonLdQuotas(),
  });

  JsonLdFromRdfOptions get _options => JsonLdFromRdfOptions(
    useNativeTypes: useNativeTypes,
    useRdfType: useRdfType,
    ordered: ordered,
    rdfDirection: rdfDirection,
    allowJsonNoncharacters: allowJsonNoncharacters,
    preserveBlankNodeLabels: preserveBlankNodeLabels,
    quotas: quotas,
  );

  @override
  String convert(Dataset input) {
    final buf = StringBuffer();
    encodeTo(input, buf);
    return buf.toString();
  }

  /// Validates and serializes [input] into [out] atomically (writing zero
  /// characters to [out] if profile, quota, or `rdf:JSON` validation fails).
  void encodeTo(Dataset input, StringSink out) {
    final expanded = fromRdf(input, options: _options);
    writeJsonValue(expanded, out);
  }

  /// Single-dataset chunked sink (`32,768`-code-unit surrogate-safe batches);
  /// throws [StateError] if `add` is called more than once or after `close()`,
  /// and closes without emitting chunks if `0` datasets were added.
  @override
  Sink<Dataset> startChunkedConversion(Sink<String> sink) {
    validateQuotas(quotas);
    return _SingleDatasetEncoderSink(this, sink);
  }
}

final class _SingleDatasetEncoderSink implements Sink<Dataset> {
  final JsonLdEncoder _encoder;
  final BatchingStringSink _batchingSink;
  bool _hasAdded = false;
  bool _isClosed = false;

  _SingleDatasetEncoderSink(this._encoder, Sink<String> downstream)
    : _batchingSink = BatchingStringSink(downstream);

  @override
  void add(Dataset data) {
    if (_isClosed) {
      throw StateError('Cannot add Dataset after sink is closed');
    }
    if (_hasAdded) {
      throw StateError(
        'JsonLdEncoder chunked sink accepts at most one Dataset',
      );
    }
    _hasAdded = true;
    _encoder.encodeTo(data, _batchingSink);
    _batchingSink.flushRemaining();
  }

  @override
  void close() {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    _batchingSink.close();
  }
}
