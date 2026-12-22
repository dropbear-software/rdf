/// Domain-explicit document and context input descriptors ([JsonLdInput] and
/// [JsonLdContextInput]) backed by disjoint library-private `const` wrappers.
///
/// Keeping the nine concrete wrapper classes private behind `const factory`
/// constructors prevents callers from coupling to internal wrapper subtypes
/// while ensuring `(JsonLdContextInput.json('{}') as Object) is JsonLdInput`
/// evaluates to `false`. Sibling `lib/src/` modules inspect inputs exclusively
/// through [dispatchJsonLdInput] and [dispatchJsonLdContextInput].
library;

import 'package:iri/iri.dart';

import 'loader/document_loader.dart';

/// Disambiguated document input source for `expand`, `expandAsync`, `toRdf`,
/// and `toRdfAsync`, preventing `String`-as-JSON vs. `String`-as-IRI and
/// `Uint8List`-as-`List<Object?>` overload ambiguity across JSON-LD 1.1
/// processor operations.
abstract final class JsonLdInput {
  /// Wraps a raw UTF-16 JSON `String` (or `[start, end)` slice).
  const factory JsonLdInput.json(String json, [int start, int? end]) =
      _JsonLdJsonInput;

  /// Wraps a raw UTF-8 JSON `List<int>` byte buffer (or `[start, end)` slice).
  const factory JsonLdInput.utf8(List<int> utf8Bytes, [int start, int? end]) =
      _JsonLdUtf8Input;

  /// Wraps an in-memory JSON value tree; do not feed `dart:convert`
  /// `jsonDecode` output here (use [JsonLdInput.json] or [JsonLdInput.utf8]
  /// for wire JSON to preserve duplicate-key rejection and `> 2^53` fidelity).
  const factory JsonLdInput.parsed(Object? value) = _JsonLdParsedInput;

  /// Dereferences [url] via the active `SyncDocumentLoader` or
  /// `AsyncDocumentLoader`.
  const factory JsonLdInput.iri(Iri url) = _JsonLdIriInput;

  /// Consumes a pre-fetched [RemoteDocument] applying W3C media-type and
  /// `contextUrl` rules.
  const factory JsonLdInput.remote(RemoteDocument document) =
      _JsonLdRemoteInput;
}

/// Disambiguated external context input for `expandContext` and JSON-LD 1.1
/// context parameters.
abstract final class JsonLdContextInput {
  /// Wraps a raw UTF-16 JSON context `String` (or `[start, end)` slice).
  const factory JsonLdContextInput.json(String json, [int start, int? end]) =
      _JsonLdContextJsonInput;

  /// Wraps a raw UTF-8 JSON context `List<int>` byte buffer (or `[start, end)`
  /// slice).
  const factory JsonLdContextInput.utf8(
    List<int> utf8Bytes, [
    int start,
    int? end,
  ]) = _JsonLdContextUtf8Input;

  /// Wraps an in-memory context map/array/IRI; do not pass `dart:convert`
  /// `jsonDecode` output (use [JsonLdContextInput.json] or
  /// [JsonLdContextInput.utf8] for wire JSON contexts).
  const factory JsonLdContextInput.parsed(Object? context) =
      _JsonLdContextParsedInput;

  /// Dereferences context [url] via the active document loader.
  const factory JsonLdContextInput.iri(Iri url) = _JsonLdContextIriInput;
}

/// Private `const` [JsonLdInput] wrapper holding a UTF-16 JSON string slice.
final class _JsonLdJsonInput implements JsonLdInput {
  /// Raw UTF-16 JSON text buffer.
  final String json;

  /// Inclusive start index within [json].
  final int start;

  /// Optional exclusive end index within [json] (`null` means `json.length`).
  final int? end;

  /// Creates a string-slice document input descriptor.
  const _JsonLdJsonInput(this.json, [this.start = 0, this.end]);
}

/// Private `const` [JsonLdInput] wrapper holding a UTF-8 JSON byte slice.
final class _JsonLdUtf8Input implements JsonLdInput {
  /// Raw UTF-8 byte sequence.
  final List<int> utf8Bytes;

  /// Inclusive start byte offset within [utf8Bytes].
  final int start;

  /// Optional exclusive end byte offset within [utf8Bytes].
  final int? end;

  /// Creates a UTF-8 byte-slice document input descriptor.
  const _JsonLdUtf8Input(this.utf8Bytes, [this.start = 0, this.end]);
}

/// Private `const` [JsonLdInput] wrapper holding a pre-parsed Dart JSON tree.
final class _JsonLdParsedInput implements JsonLdInput {
  /// In-memory Dart JSON value tree validated by `normalizeParsedJsonValue`.
  final Object? value;

  /// Creates a pre-parsed document input descriptor.
  const _JsonLdParsedInput(this.value);
}

/// Private `const` [JsonLdInput] wrapper holding a document [Iri] to
/// dereference via the active document loader.
final class _JsonLdIriInput implements JsonLdInput {
  /// Target document IRI.
  final Iri url;

  /// Creates a remote-IRI document input descriptor.
  const _JsonLdIriInput(this.url);
}

/// Private `const` [JsonLdInput] wrapper holding a pre-fetched [RemoteDocument].
final class _JsonLdRemoteInput implements JsonLdInput {
  /// Pre-fetched remote document descriptor.
  final RemoteDocument document;

  /// Creates a pre-fetched remote document input descriptor.
  const _JsonLdRemoteInput(this.document);
}

/// Private `const` [JsonLdContextInput] wrapper holding a UTF-16 JSON context
/// string slice.
final class _JsonLdContextJsonInput implements JsonLdContextInput {
  /// Raw UTF-16 JSON context text.
  final String json;

  /// Inclusive start index within [json].
  final int start;

  /// Optional exclusive end index within [json].
  final int? end;

  /// Creates a string-slice context input descriptor.
  const _JsonLdContextJsonInput(this.json, [this.start = 0, this.end]);
}

/// Private `const` [JsonLdContextInput] wrapper holding a UTF-8 JSON context
/// byte slice.
final class _JsonLdContextUtf8Input implements JsonLdContextInput {
  /// Raw UTF-8 JSON context byte sequence.
  final List<int> utf8Bytes;

  /// Inclusive start byte offset within [utf8Bytes].
  final int start;

  /// Optional exclusive end byte offset within [utf8Bytes].
  final int? end;

  /// Creates a UTF-8 byte-slice context input descriptor.
  const _JsonLdContextUtf8Input(this.utf8Bytes, [this.start = 0, this.end]);
}

/// Private `const` [JsonLdContextInput] wrapper holding an in-memory context
/// map, array, or IRI string.
final class _JsonLdContextParsedInput implements JsonLdContextInput {
  /// In-memory context value validated by `normalizeParsedJsonValue`.
  final Object? context;

  /// Creates a pre-parsed context input descriptor.
  const _JsonLdContextParsedInput(this.context);
}

/// Private `const` [JsonLdContextInput] wrapper holding an external context
/// [Iri] to dereference via the active document loader.
final class _JsonLdContextIriInput implements JsonLdContextInput {
  /// External context IRI.
  final Iri url;

  /// Creates a remote-IRI context input descriptor.
  const _JsonLdContextIriInput(this.url);
}

/// Package-internal visitor dispatching over the five private [JsonLdInput]
/// representations.
R dispatchJsonLdInput<R>(
  JsonLdInput input, {
  required R Function(String json, int start, int? end) onJson,
  required R Function(List<int> utf8Bytes, int start, int? end) onUtf8,
  required R Function(Object? value) onParsed,
  required R Function(Iri url) onIri,
  required R Function(RemoteDocument document) onRemote,
}) {
  if (input is _JsonLdJsonInput) {
    return onJson(input.json, input.start, input.end);
  }
  if (input is _JsonLdUtf8Input) {
    return onUtf8(input.utf8Bytes, input.start, input.end);
  }
  if (input is _JsonLdParsedInput) {
    return onParsed(input.value);
  }
  if (input is _JsonLdIriInput) {
    return onIri(input.url);
  }
  if (input is _JsonLdRemoteInput) {
    return onRemote(input.document);
  }
  throw StateError('Unrecognized JsonLdInput variant');
}

/// Package-internal visitor dispatching over the four private
/// [JsonLdContextInput] representations.
R dispatchJsonLdContextInput<R>(
  JsonLdContextInput input, {
  required R Function(String json, int start, int? end) onJson,
  required R Function(List<int> utf8Bytes, int start, int? end) onUtf8,
  required R Function(Object? context) onParsed,
  required R Function(Iri url) onIri,
}) {
  if (input is _JsonLdContextJsonInput) {
    return onJson(input.json, input.start, input.end);
  }
  if (input is _JsonLdContextUtf8Input) {
    return onUtf8(input.utf8Bytes, input.start, input.end);
  }
  if (input is _JsonLdContextParsedInput) {
    return onParsed(input.context);
  }
  if (input is _JsonLdContextIriInput) {
    return onIri(input.url);
  }
  throw StateError('Unrecognized JsonLdContextInput variant');
}
