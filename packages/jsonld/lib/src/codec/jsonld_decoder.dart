/// Tier 1B `dart:convert` [Converter] deserializing JSON-LD 1.1 strings and
/// chunked UTF-16 streams into RDF 1.1 [Dataset] collections.
library;

import 'dart:convert';

import 'package:rdf_dart/rdf_dart.dart';

import '../exception.dart';
import '../expand/expand_options.dart';
import '../input.dart';
import '../loader/document_loader.dart';
import '../quotas.dart';
import '../to_rdf/to_rdf_processor.dart';

/// Converts JSON-LD 1.1 strings and streams into RDF 1.1 [Dataset] collections.
///
/// Per W3C JSON-LD 1.1 `toRdf`, triples containing unresolved relative IRIs
/// (when neither [baseIri] nor inline `@base` is set) or ill-formed IRIs /
/// datatypes / language tags are omitted rather than throwing
/// [FormatException]; configure [onWarning] to observe or throw on dropped
/// statements.
final class JsonLdDecoder extends Converter<String, Dataset> {
  /// Optional base IRI for resolving relative document IRIs.
  final Iri? baseIri;

  /// Optional external context applied before expanding input documents.
  final JsonLdContextInput? expandContext;

  /// Optional W3C JSON-LD 1.1 RDF 1.1 base-direction mode.
  final RdfDirectionMode? rdfDirection;

  /// Whether `@type: @json` literals permit the 66 Unicode noncharacters
  /// (`false` by default).
  final bool allowJsonNoncharacters;

  /// Synchronous document loader used to resolve external context IRIs
  /// ([offlineSyncDocumentLoader] by default).
  final SyncDocumentLoader documentLoader;

  /// Resource quotas protecting against context bombs, deep nesting, and
  /// memory/quad amplification.
  final JsonLdQuotas quotas;

  /// Optional callback notified on dropped non-well-formed statements or
  /// keyword-like tokens.
  final JsonLdWarningCallback? onWarning;

  /// Creates a stateless JSON-LD 1.1 string-to-[Dataset] decoder.
  const JsonLdDecoder({
    this.baseIri,
    this.expandContext,
    this.rdfDirection,
    this.allowJsonNoncharacters = false,
    this.documentLoader = offlineSyncDocumentLoader,
    this.quotas = const JsonLdQuotas(),
    this.onWarning,
  });

  /// Builds a [JsonLdToRdfOptions] snapshot substituting [overrideBase] when
  /// provided by [decodeInto] or `JsonLdCodec.decode`.
  JsonLdToRdfOptions _optionsWithBase(Iri? overrideBase) => JsonLdToRdfOptions(
    baseIri: overrideBase ?? baseIri,
    expandContext: expandContext,
    rdfDirection: rdfDirection,
    allowJsonNoncharacters: allowJsonNoncharacters,
    quotas: quotas,
    onWarning: onWarning,
  );

  @override
  Dataset convert(String input) => deserializeJsonLdToRdfSync(
    JsonLdInput.json(input),
    target: null,
    options: _optionsWithBase(null),
    documentLoader: documentLoader,
  );

  /// Deserializes [input] directly into [target] (`baseIri ?? this.baseIri`).
  Dataset decodeInto(String input, Dataset target, {Iri? baseIri}) =>
      deserializeJsonLdToRdfSync(
        JsonLdInput.json(input),
        target: target,
        options: _optionsWithBase(baseIri),
        documentLoader: documentLoader,
      );

  @override
  StringConversionSink startChunkedConversion(Sink<Dataset> sink) {
    validateQuotas(quotas);
    return _QuotaGuardedJsonLdStringSink(this, sink);
  }
}

/// Quota-enforcing chunked [StringConversionSink] for [JsonLdDecoder].
///
/// Tracks exact UTF-8 byte length incrementally across arbitrary UTF-16 chunk
/// boundaries (including surrogate pairs split across `addSlice` calls) so
/// `JsonLdQuotas.maxInputBytes` aborts mid-stream before [_buffer] can grow
/// unbounded, then passes `preDebitedRootJson: true` on [close] to avoid
/// double-charging the buffered root document.
final class _QuotaGuardedJsonLdStringSink extends StringConversionSinkBase {
  /// Owning decoder configuration.
  final JsonLdDecoder _decoder;

  /// Downstream sink receiving the single decoded [Dataset] on [close].
  final Sink<Dataset> _downstream;

  /// Accumulator buffering validated input slices until [close].
  final StringBuffer _buffer = StringBuffer();

  /// Cumulative UTF-8 bytes charged across all chunks received so far.
  int _streamedUtf8Bytes = 0;

  /// Whether the previous chunk ended with an unpaired UTF-16 high surrogate
  /// (`0xD800..0xDBFF`, provisionally charged 3 UTF-8 bytes).
  bool _pendingHighSurrogate = false;

  /// Whether [close] has already completed.
  bool _isClosed = false;

  /// Creates a chunked JSON-LD string sink for [_decoder] and [_downstream].
  _QuotaGuardedJsonLdStringSink(this._decoder, this._downstream);

  @override
  void addSlice(String str, int start, int end, bool isLast) {
    if (_isClosed) {
      throw StateError('Cannot add slice after JsonLdDecoder sink is closed');
    }
    final actualEnd = RangeError.checkValidRange(start, end, str.length);
    if (start < actualEnd) {
      final maxBytes = _decoder.quotas.maxInputBytes;
      var i = start;
      var chunkBytes = 0;

      // Pair any trailing high surrogate carried over from the previous chunk
      // so split UTF-16 surrogate pairs charge 4 UTF-8 bytes rather than 6.
      if (_pendingHighSurrogate) {
        _pendingHighSurrogate = false;
        final firstCu = str.codeUnitAt(i);
        if (firstCu >= 0xDC00 && firstCu <= 0xDFFF) {
          // Previous chunk already charged 3 bytes for the held high surrogate;
          // add +1 byte so the paired supplementary scalar totals 4 bytes.
          chunkBytes += 1;
          i++;
        }
      }

      while (i < actualEnd) {
        final cu = str.codeUnitAt(i);
        if (cu < 0x80) {
          chunkBytes += 1;
          i++;
        } else if (cu < 0x800) {
          chunkBytes += 2;
          i++;
        } else if (cu >= 0xD800 && cu <= 0xDBFF) {
          if (i + 1 < actualEnd) {
            final low = str.codeUnitAt(i + 1);
            if (low >= 0xDC00 && low <= 0xDFFF) {
              chunkBytes += 4;
              i += 2;
              continue;
            }
            chunkBytes += 3;
            i++;
          } else {
            _pendingHighSurrogate = true;
            chunkBytes += 3;
            i++;
          }
        } else {
          chunkBytes += 3;
          i++;
        }

        if (maxBytes != null && _streamedUtf8Bytes + chunkBytes > maxBytes) {
          throw JsonLdQuotaException(
            quota: JsonLdQuotaKind.maxInputBytes,
            maxAllowed: maxBytes,
            observed: _streamedUtf8Bytes + chunkBytes,
            documentUrl: _decoder.baseIri?.value,
          );
        }
      }

      _streamedUtf8Bytes += chunkBytes;
      if (maxBytes != null && _streamedUtf8Bytes > maxBytes) {
        throw JsonLdQuotaException(
          quota: JsonLdQuotaKind.maxInputBytes,
          maxAllowed: maxBytes,
          observed: _streamedUtf8Bytes,
          documentUrl: _decoder.baseIri?.value,
        );
      }

      _buffer.write(
        start == 0 && actualEnd == str.length
            ? str
            : str.substring(start, actualEnd),
      );
    }

    if (isLast) {
      close();
    }
  }

  @override
  void close() {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    final fullJson = _buffer.toString();
    _buffer.clear();
    final dataset = deserializeJsonLdToRdfSync(
      JsonLdInput.json(fullJson),
      target: null,
      options: _decoder._optionsWithBase(null),
      documentLoader: _decoder.documentLoader,
      initialDebitedBytes: _streamedUtf8Bytes,
      preDebitedRootJson: true,
    );
    _downstream
      ..add(dataset)
      ..close();
  }
}
