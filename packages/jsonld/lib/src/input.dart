import 'package:iri/iri.dart';

import 'loader/document_loader.dart';

/// Disambiguated document input source for `expand`, `expandAsync`, `toRdf`,
/// and `toRdfAsync`, preventing `String`-as-JSON vs. `String`-as-IRI and
/// `Uint8List`-as-`List<Object?>` overload hazards across `0.1.0`–`0.3.0`.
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

/// Disambiguated external context input for `expandContext` (and `0.2.0`
/// `compact` / `flatten` context parameters).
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

final class _JsonLdJsonInput implements JsonLdInput {
  final String json;
  final int start;
  final int? end;

  const _JsonLdJsonInput(this.json, [this.start = 0, this.end]);
}

final class _JsonLdUtf8Input implements JsonLdInput {
  final List<int> utf8Bytes;
  final int start;
  final int? end;

  const _JsonLdUtf8Input(this.utf8Bytes, [this.start = 0, this.end]);
}

final class _JsonLdParsedInput implements JsonLdInput {
  final Object? value;

  const _JsonLdParsedInput(this.value);
}

final class _JsonLdIriInput implements JsonLdInput {
  final Iri url;

  const _JsonLdIriInput(this.url);
}

final class _JsonLdRemoteInput implements JsonLdInput {
  final RemoteDocument document;

  const _JsonLdRemoteInput(this.document);
}

final class _JsonLdContextJsonInput implements JsonLdContextInput {
  final String json;
  final int start;
  final int? end;

  const _JsonLdContextJsonInput(this.json, [this.start = 0, this.end]);
}

final class _JsonLdContextUtf8Input implements JsonLdContextInput {
  final List<int> utf8Bytes;
  final int start;
  final int? end;

  const _JsonLdContextUtf8Input(this.utf8Bytes, [this.start = 0, this.end]);
}

final class _JsonLdContextParsedInput implements JsonLdContextInput {
  final Object? context;

  const _JsonLdContextParsedInput(this.context);
}

final class _JsonLdContextIriInput implements JsonLdContextInput {
  final Iri url;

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
