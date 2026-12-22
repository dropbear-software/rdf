/// Tree-shakeable `dart:convert` [Codec] pairing [JsonLdEncoder] and
/// [JsonLdDecoder].
library;

import 'dart:convert';

import 'package:rdf_dart/rdf_dart.dart';

import 'jsonld_decoder.dart';
import 'jsonld_encoder.dart';

/// Default W3C JSON-LD 1.1 Dataset codec (`application/ld+json`).
const JsonLdCodec jsonld = JsonLdCodec();

/// Tree-shakeable `dart:convert` [Codec] between RDF 1.1 [Dataset] instances
/// and W3C JSON-LD 1.1 strings (`application/ld+json`).
///
/// [encode] emits context-free Expanded JSON-LD (`fromRdf`), while [decode]
/// follows W3C JSON-LD 1.1 `toRdf` (omitting statements with unresolved
/// relative IRIs when `baseIri` and `@base` are absent). Uses computed
/// [encoder] and [decoder] getters so calling `jsonld.encode(dataset)` never
/// instantiates or retains [JsonLdDecoder]. Web callers passing polymorphic
/// converters for serialization only should pass `const JsonLdEncoder()` rather
/// than [jsonld].
final class JsonLdCodec extends Codec<Dataset, String> {
  /// Custom encoder override, or `null` to return `const JsonLdEncoder()` on
  /// demand without storing a default [JsonLdDecoder] reference on `const jsonld`.
  final JsonLdEncoder? _encoder;

  /// Custom decoder override, or `null` to return `const JsonLdDecoder()` only
  /// when [decoder] or [decode] is actually called.
  final JsonLdDecoder? _decoder;

  /// Creates a W3C JSON-LD 1.1 [Dataset] codec with optional custom [encoder]
  /// and [decoder] configurations.
  const JsonLdCodec({this._encoder, this._decoder});

  @override
  JsonLdEncoder get encoder => _encoder ?? const JsonLdEncoder();

  @override
  JsonLdDecoder get decoder => _decoder ?? const JsonLdDecoder();

  @override
  String encode(Dataset input) => encoder.convert(input);

  @override
  Dataset decode(String encoded, {Iri? baseIri}) {
    if (baseIri == null) {
      return decoder.convert(encoded);
    }
    return decoder.decodeInto(encoded, InMemoryDataset(), baseIri: baseIri);
  }
}
