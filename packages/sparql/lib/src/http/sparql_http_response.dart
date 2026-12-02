import 'dart:async';
import 'dart:collection';

import 'package:http_parser/http_parser.dart' show CaseInsensitiveMap;

/// Immutable HTTP response produced by `SparqlHttpHandler.handle` and
/// `GspHttpHandler.handle`.
final class SparqlHttpResponse {
  /// HTTP status code (e.g., `200`, `201`, `204`, `400`, `404`, `405`, `406`,
  /// `413`, `415`, `500`, `502`, `503`, `504`).
  final int statusCode;

  /// Unmodifiable case-insensitive HTTP headers serialized with lowercase
  /// canonical keys.
  final Map<String, String> headers;

  /// Outbound response body byte stream (empty on `HEAD`, `201`, `204`, `4xx`,
  /// and `5xx` responses).
  final Stream<List<int>> body;

  /// Creates an immutable [SparqlHttpResponse].
  SparqlHttpResponse({
    required this.statusCode,
    Map<String, String> headers = const <String, String>{},
    this.body = const Stream<List<int>>.empty(),
  }) : headers = UnmodifiableMapView<String, String>(
         CaseInsensitiveMap<String>.fromEntries(
           headers.entries.map(
             (e) => MapEntry<String, String>(e.key.toLowerCase(), e.value),
           ),
         ),
       );
}

/// Alias of [SparqlHttpResponse] retained for `GspHttpHandler` callers.
typedef GspResponse = SparqlHttpResponse;
