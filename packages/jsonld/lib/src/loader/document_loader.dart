/// W3C JSON-LD 1.1 document-loader contracts, stateless [RemoteDocument]
/// envelopes, Section 9.4.1 media-type and HTTP `Link`-context rules, and
/// per-call [SessionContextCache] deduplication.
///
/// [RemoteDocument] keeps its backing payload private and unparsed until
/// [consumeValidatedRemoteDocument] verifies the media type essence
/// (`application/ld+json`, `application/json`, or `*/*+json`), guaranteeing
/// that non-JSON responses fail with normative `loadingDocumentFailed` or
/// `loadingRemoteContextFailed` rather than JSON syntax exceptions.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:iri/iri.dart';

import '../exception.dart';
import '../json/json_parser.dart';
import '../json/value_normalizer.dart';
import '../quotas.dart';

/// Options passed to [SyncDocumentLoader] and [AsyncDocumentLoader].
final class LoadDocumentOptions {
  /// Optional media-type `profile` URI requested for dereferencing.
  final String? profile;

  /// Ordered media-type `profile` URIs advertised in HTTP `Accept` headers.
  final List<String> requestProfiles;

  /// Creates immutable document-loader options.
  const LoadDocumentOptions({
    this.profile,
    this.requestProfiles = const <String>[],
  });

  /// Standard options passed when dereferencing remote `@context` and `@import`
  /// IRIs.
  static const LoadDocumentOptions contextOptions = LoadDocumentOptions(
    profile: JsonLdProfiles.context,
    requestProfiles: <String>[JsonLdProfiles.context],
  );

  /// Standard options passed when dereferencing remote JSON-LD frame IRIs.
  static const LoadDocumentOptions frameOptions = LoadDocumentOptions(
    profile: JsonLdProfiles.frame,
    requestProfiles: <String>[JsonLdProfiles.frame],
  );
}

/// Internal tag identifying which private payload slot a [RemoteDocument] holds.
enum _RemotePayloadKind {
  /// Raw UTF-16 JSON string stored in [RemoteDocument._jsonText].
  jsonText,

  /// Defensively copied UTF-8 byte sequence stored in [RemoteDocument._utf8Bytes].
  utf8Bytes,

  /// Identity-memoized unmodifiable tree snapshot stored in
  /// [RemoteDocument._parsedSnapshot].
  parsedSnapshot,
}

/// Dereferenced JSON-LD or JSON document descriptor constructed via
/// domain-explicit factories so raw JSON text and pre-parsed Dart trees are
/// never confused. Payload storage remains package-private and stateless
/// across calls.
final class RemoteDocument {
  /// Final post-redirect document IRI used as base IRI.
  final Iri documentUrl;

  /// ASCII-lowercased media type essence (`type/subtype` without parameters).
  final String contentType;

  /// Optional context IRI from an HTTP RFC 8288 `Link` header (resolved
  /// against [documentUrl] by the loader before construction).
  final Iri? contextUrl;

  /// Optional media-type `profile` parameter.
  final String? profile;

  /// Discriminator selecting which private payload field is populated.
  final _RemotePayloadKind _kind;

  /// Raw UTF-16 JSON text when [_kind] is [_RemotePayloadKind.jsonText].
  final String? _jsonText;

  /// Defensive UTF-8 byte copy when [_kind] is [_RemotePayloadKind.utf8Bytes].
  final List<int>? _utf8Bytes;

  /// Unmodifiable cycle-checked snapshot when [_kind] is
  /// [_RemotePayloadKind.parsedSnapshot].
  final Object? _parsedSnapshot;

  /// Creates an opaque [RemoteDocument] with normalized [contentType] essence.
  const RemoteDocument._({
    required this.documentUrl,
    required this.contentType,
    required this.contextUrl,
    required this.profile,
    required this._kind,
    this._jsonText,
    this._utf8Bytes,
    this._parsedSnapshot,
  });

  /// Creates a [RemoteDocument] backed by raw UTF-16 JSON text (parsed after
  /// media-type validation).
  factory RemoteDocument.json(
    String json, {
    required Iri documentUrl,
    String contentType = 'application/ld+json',
    Iri? contextUrl,
    String? profile,
  }) {
    final (essence, extractedProfile) = parseMediaTypeHeader(contentType);
    return RemoteDocument._(
      documentUrl: documentUrl,
      contentType: essence,
      contextUrl: contextUrl,
      profile: profile ?? extractedProfile,
      kind: _RemotePayloadKind.jsonText,
      jsonText: json,
    );
  }

  /// Creates a [RemoteDocument] backed by a defensively copied UTF-8 byte list
  /// (decoded and parsed after media-type validation).
  factory RemoteDocument.utf8(
    List<int> utf8Bytes, {
    required Iri documentUrl,
    String contentType = 'application/ld+json',
    Iri? contextUrl,
    String? profile,
  }) {
    final (essence, extractedProfile) = parseMediaTypeHeader(contentType);
    final List<int> defensiveBytes = utf8Bytes is Uint8List
        ? Uint8List.fromList(utf8Bytes)
        : List<int>.unmodifiable(utf8Bytes);
    return RemoteDocument._(
      documentUrl: documentUrl,
      contentType: essence,
      contextUrl: contextUrl,
      profile: profile ?? extractedProfile,
      kind: _RemotePayloadKind.utf8Bytes,
      utf8Bytes: defensiveBytes,
    );
  }

  /// Creates a [RemoteDocument] taking direct ownership of [ownedUtf8Bytes]
  /// without allocating an extra defensive copy.
  factory RemoteDocument._ownedUtf8(
    Uint8List ownedUtf8Bytes, {
    required Iri documentUrl,
    String contentType = 'application/ld+json',
    Iri? contextUrl,
    String? profile,
  }) {
    final (essence, extractedProfile) = parseMediaTypeHeader(contentType);
    return RemoteDocument._(
      documentUrl: documentUrl,
      contentType: essence,
      contextUrl: contextUrl,
      profile: profile ?? extractedProfile,
      kind: _RemotePayloadKind.utf8Bytes,
      utf8Bytes: ownedUtf8Bytes,
    );
  }

  /// Creates a [RemoteDocument] backed by an `O(|V| + |E|)` cycle-checked
  /// unmodifiable snapshot of [document] (normalized under active quotas after
  /// media-type validation).
  factory RemoteDocument.parsed(
    Object? document, {
    required Iri documentUrl,
    String contentType = 'application/ld+json',
    Iri? contextUrl,
    String? profile,
  }) {
    final (essence, extractedProfile) = parseMediaTypeHeader(contentType);
    final snapshot = freezeParsedDocumentSnapshot(
      document,
      documentUrl: documentUrl.value,
    );
    return RemoteDocument._(
      documentUrl: documentUrl,
      contentType: essence,
      contextUrl: contextUrl,
      profile: profile ?? extractedProfile,
      kind: _RemotePayloadKind.parsedSnapshot,
      parsedSnapshot: snapshot,
    );
  }
}

/// Package-internal zero-copy [RemoteDocument] constructor wrapping a freshly
/// allocated [ownedUtf8Bytes] buffer that will never be mutated by the caller.
RemoteDocument createOwnedUtf8RemoteDocument({
  required Iri documentUrl,
  required Uint8List ownedUtf8Bytes,
  String contentType = 'application/ld+json',
  Iri? contextUrl,
  String? profile,
}) => RemoteDocument._ownedUtf8(
  ownedUtf8Bytes,
  documentUrl: documentUrl,
  contentType: contentType,
  contextUrl: contextUrl,
  profile: profile,
);

/// Synchronous document loader signature.
typedef SyncDocumentLoader = RemoteDocument Function(
  Iri url, {
  LoadDocumentOptions options,
});

/// Asynchronous document loader signature (`SyncDocumentLoader` is directly
/// assignable without wrapper classes because `RemoteDocument` subtypes
/// `FutureOr<RemoteDocument>`).
typedef AsyncDocumentLoader = FutureOr<RemoteDocument> Function(
  Iri url, {
  LoadDocumentOptions options,
});

/// Default offline [SyncDocumentLoader] rejecting all external IRI loads.
RemoteDocument offlineSyncDocumentLoader(
  Iri url, {
  LoadDocumentOptions options = const LoadDocumentOptions(),
}) {
  throw JsonLdProcessingException(
    code: JsonLdErrorCode.loadingDocumentFailed,
    message:
        'Offline document loader rejected external request '
        '(configure InMemoryDocumentLoader or a custom DocumentLoader)',
    documentUrl: url.value,
  );
}

/// Default offline [AsyncDocumentLoader] rejecting all external IRI loads.
FutureOr<RemoteDocument> offlineAsyncDocumentLoader(
  Iri url, {
  LoadDocumentOptions options = const LoadDocumentOptions(),
}) => offlineSyncDocumentLoader(url, options: options);

/// Immutable in-memory registry of pre-bundled contexts and fixture documents
/// usable directly as either a [SyncDocumentLoader] or [AsyncDocumentLoader].
final class InMemoryDocumentLoader {
  /// Unmodifiable registry mapping canonical document [Iri]s to
  /// [RemoteDocument] descriptors.
  final Map<Iri, RemoteDocument> _documents;

  /// Creates an empty offline loader rejecting all lookups.
  const InMemoryDocumentLoader.empty()
    : _documents = const <Iri, RemoteDocument>{};

  /// Creates an immutable loader from pre-built [RemoteDocument] entries.
  factory InMemoryDocumentLoader(Map<Iri, RemoteDocument> documents) =>
      InMemoryDocumentLoader._(
        Map<Iri, RemoteDocument>.unmodifiable(documents),
      );

  /// Creates an immutable loader parsing each key via [Iri.parse] and wrapping
  /// each value via [RemoteDocument.json] (`contentType: 'application/ld+json'`).
  factory InMemoryDocumentLoader.fromJsonMap(Map<String, String> jsonByIri) {
    final map = <Iri, RemoteDocument>{};
    for (final entry in jsonByIri.entries) {
      final iri = Iri.parse(entry.key);
      map[iri] = RemoteDocument.json(entry.value, documentUrl: iri);
    }
    return InMemoryDocumentLoader._(Map<Iri, RemoteDocument>.unmodifiable(map));
  }

  /// Wraps an already unmodifiable [_documents] lookup map.
  const InMemoryDocumentLoader._(this._documents);

  /// Looks up [url] by exact [Iri] equality without `#fragment` stripping,
  /// returning `null` when unregistered.
  RemoteDocument? lookup(Iri url) => _documents[url];

  /// Returns a [SyncDocumentLoader] resolving registered [Iri] entries in
  /// memory and delegating to [fallback] only when [lookup] returns `null`.
  SyncDocumentLoader withSyncFallback(SyncDocumentLoader fallback) =>
      (url, {options = const LoadDocumentOptions()}) =>
          lookup(url) ?? fallback(url, options: options);

  /// Returns an [AsyncDocumentLoader] resolving registered [Iri] entries in
  /// memory and delegating to [fallback] only when [lookup] returns `null`.
  AsyncDocumentLoader withAsyncFallback(AsyncDocumentLoader fallback) =>
      (url, {options = const LoadDocumentOptions()}) =>
          lookup(url) ?? fallback(url, options: options);

  /// Looks up [url] in this registry or throws [JsonLdProcessingException]
  /// (`code: JsonLdErrorCode.loadingDocumentFailed`).
  RemoteDocument call(
    Iri url, {
    LoadDocumentOptions options = const LoadDocumentOptions(),
  }) {
    final doc = lookup(url);
    if (doc == null) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.loadingDocumentFailed,
        message: 'Document IRI is not registered in InMemoryDocumentLoader',
        documentUrl: url.value,
      );
    }
    return doc;
  }
}

/// Validated, parsed payload extracted from a [RemoteDocument].
final class ConsumedRemoteDocument {
  /// Final post-redirect document base IRI.
  final Iri documentUrl;

  /// Parsed/normalized mutable JSON value tree.
  final Object? document;

  /// Effective HTTP `Link` context IRI (non-null strictly on non-`application/ld+json`
  /// JSON responses per W3C Section 9.4.1 Step 5).
  final Iri? effectiveContextUrl;

  /// Optional media-type `profile` parameter.
  final String? profile;

  /// Creates a validated remote-document consumption result.
  const ConsumedRemoteDocument({
    required this.documentUrl,
    required this.document,
    required this.effectiveContextUrl,
    required this.profile,
  });
}

/// Validates [doc]'s media type per W3C JSON-LD 1.1 API Section 9.4.1 Step 5
/// and parses/normalizes its payload under [quotas] and [byteBudget].
ConsumedRemoteDocument consumeValidatedRemoteDocument(
  RemoteDocument doc, {
  required bool isRemoteContext,
  required JsonLdQuotas quotas,
  required InputByteBudget byteBudget,
  Iterable<String> contextChain = const <String>[],
}) {
  final failureCode = isRemoteContext
      ? JsonLdErrorCode.loadingRemoteContextFailed
      : JsonLdErrorCode.loadingDocumentFailed;

  final ct = doc.contentType;
  final isJsonLd = ct == 'application/ld+json';
  final isOtherJson =
      !isJsonLd && (ct == 'application/json' || ct.endsWith('+json'));

  if (!isJsonLd && !isOtherJson) {
    throw JsonLdProcessingException(
      code: failureCode,
      message: 'Unsupported remote document media type: $ct',
      documentUrl: doc.documentUrl.value,
      contextChain: contextChain,
    );
  }

  final effectiveContextUrl = isOtherJson ? doc.contextUrl : null;

  final Object? parsed;
  try {
    parsed = switch (doc._kind) {
      _RemotePayloadKind.jsonText => parseJsonStringSlice(
        doc._jsonText!,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: doc.documentUrl.value,
      ),
      _RemotePayloadKind.utf8Bytes => parseJsonUtf8Slice(
        doc._utf8Bytes!,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: doc.documentUrl.value,
      ),
      _RemotePayloadKind.parsedSnapshot => normalizeParsedJsonValue(
        doc._parsedSnapshot,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: doc.documentUrl.value,
      ),
    };
  } on JsonLdQuotaException {
    rethrow;
  } on Exception catch (err) {
    throw _wrapLoaderFailure(
      err,
      failureCode: failureCode,
      targetUrl: doc.documentUrl,
      contextChain: contextChain,
    );
  }

  return ConsumedRemoteDocument(
    documentUrl: doc.documentUrl,
    document: parsed,
    effectiveContextUrl: effectiveContextUrl,
    profile: doc.profile,
  );
}

/// Invokes synchronous [loader] for [url] and validates/parses the resulting
/// [RemoteDocument], preserving `httpStatusCode`, `JsonLdException` causes,
/// `JsonLdQuotaException`, and top-level `multipleContextLinkHeaders`.
ConsumedRemoteDocument loadAndConsumeSync(
  SyncDocumentLoader loader,
  Iri url, {
  required LoadDocumentOptions options,
  required bool isRemoteContext,
  required JsonLdQuotas quotas,
  required InputByteBudget byteBudget,
  Iterable<String> contextChain = const <String>[],
}) {
  final failureCode = isRemoteContext
      ? JsonLdErrorCode.loadingRemoteContextFailed
      : JsonLdErrorCode.loadingDocumentFailed;
  final RemoteDocument remote;
  try {
    remote = loader(url, options: options);
  } on JsonLdQuotaException {
    rethrow;
  } on JsonLdProcessingException catch (e) {
    if (!isRemoteContext &&
        e.code == JsonLdErrorCode.multipleContextLinkHeaders) {
      rethrow;
    }
    if (e.code == failureCode && contextChain.isEmpty) {
      rethrow;
    }
    throw _wrapLoaderFailure(
      e,
      failureCode: failureCode,
      targetUrl: url,
      contextChain: contextChain,
    );
  } on Exception catch (err) {
    throw _wrapLoaderFailure(
      err,
      failureCode: failureCode,
      targetUrl: url,
      contextChain: contextChain,
    );
  }

  return consumeValidatedRemoteDocument(
    remote,
    isRemoteContext: isRemoteContext,
    quotas: quotas,
    byteBudget: byteBudget,
    contextChain: contextChain,
  );
}

/// Invokes asynchronous [loader] for [url] and validates/parses the resulting
/// [RemoteDocument], preserving `httpStatusCode`, `JsonLdException` causes,
/// `JsonLdQuotaException`, and top-level `multipleContextLinkHeaders`.
Future<ConsumedRemoteDocument> loadAndConsumeAsync(
  AsyncDocumentLoader loader,
  Iri url, {
  required LoadDocumentOptions options,
  required bool isRemoteContext,
  required JsonLdQuotas quotas,
  required InputByteBudget byteBudget,
  Iterable<String> contextChain = const <String>[],
}) async {
  final failureCode = isRemoteContext
      ? JsonLdErrorCode.loadingRemoteContextFailed
      : JsonLdErrorCode.loadingDocumentFailed;
  final RemoteDocument remote;
  try {
    remote = await loader(url, options: options);
  } on JsonLdQuotaException {
    rethrow;
  } on JsonLdProcessingException catch (e) {
    if (!isRemoteContext &&
        e.code == JsonLdErrorCode.multipleContextLinkHeaders) {
      rethrow;
    }
    if (e.code == failureCode && contextChain.isEmpty) {
      rethrow;
    }
    throw _wrapLoaderFailure(
      e,
      failureCode: failureCode,
      targetUrl: url,
      contextChain: contextChain,
    );
  } on Exception catch (err) {
    throw _wrapLoaderFailure(
      err,
      failureCode: failureCode,
      targetUrl: url,
      contextChain: contextChain,
    );
  }

  return consumeValidatedRemoteDocument(
    remote,
    isRemoteContext: isRemoteContext,
    quotas: quotas,
    byteBudget: byteBudget,
    contextChain: contextChain,
  );
}

/// Cached entry stored by [SessionContextCache] for a dereferenced remote
/// context or `@import` IRI.
final class CachedRemoteContext {
  /// Parsed JSON document tree (never mutated by `ContextProcessingStepper`).
  final Object? parsedDocument;

  /// Post-redirect `RemoteDocument.documentUrl` used as base URL for relative
  /// context and `@import` references inside [parsedDocument].
  final Iri redirectedDocumentUrl;

  /// Creates a cached remote context entry.
  const CachedRemoteContext({
    required this.parsedDocument,
    required this.redirectedDocumentUrl,
  });
}

/// Per-call session cache deduplicating remote `@context` (Step 5.2) and
/// `@import` (Step 5.6) dereferences and enforcing
/// `JsonLdQuotas.maxRemoteContextLoads` on cache misses prior to invoking the
/// document loader.
final class SessionContextCache {
  /// Optional per-call ceiling on distinct uncached remote context loads.
  final int? _maxRemoteContextLoads;

  /// Memoized `(url, profile)` remote context payloads for this processor call.
  final Map<(Iri, String?), CachedRemoteContext> _entries =
      <(Iri, String?), CachedRemoteContext>{};

  /// Running count of distinct uncached remote context loads attempted so far.
  int _distinctLoadAttempts = 0;

  /// Creates a per-call session context cache bounded by
  /// [maxRemoteContextLoads].
  SessionContextCache({this._maxRemoteContextLoads});

  /// Number of distinct uncached remote context loads attempted in this call.
  int get distinctLoadAttempts => _distinctLoadAttempts;

  /// Returns a previously dereferenced entry for `(url, profile)`, or `null`
  /// on a session-cache miss.
  CachedRemoteContext? lookup(Iri url, String? profile) =>
      _entries[(url, profile)];

  /// Charges one uncached remote-context load against
  /// `JsonLdQuotas.maxRemoteContextLoads` *before* consulting the document
  /// loader.
  void debitCacheMissLoad(Iri url) {
    _distinctLoadAttempts++;
    final limit = _maxRemoteContextLoads;
    if (limit != null && _distinctLoadAttempts > limit) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxRemoteContextLoads,
        maxAllowed: limit,
        observed: _distinctLoadAttempts,
        documentUrl: url.value,
      );
    }
  }

  /// Stores a dereferenced remote context document for `(url, profile)`.
  void put(Iri url, String? profile, CachedRemoteContext entry) {
    _entries[(url, profile)] = entry;
  }
}

/// Translates a loader or payload-parse error [err] into a normative W3C
/// [JsonLdProcessingException] with [failureCode].
///
/// Preserves [JsonLdProcessingException.httpStatusCode] and retains [err] as
/// `cause` strictly when [err] is already a scrubbed [JsonLdException]—dropping
/// raw third-party exception objects so unredacted `Uri` credentials or
/// `FormatException.source` buffers are never attached to the public exception.
JsonLdProcessingException _wrapLoaderFailure(
  Exception err, {
  required JsonLdErrorCode failureCode,
  required Iri targetUrl,
  required Iterable<String> contextChain,
}) {
  final int? statusCode = err is JsonLdProcessingException
      ? err.httpStatusCode
      : null;
  final JsonLdException? scrubbedCause = err is JsonLdException ? err : null;
  final String detail;
  if (err is JsonLdException) {
    final prefix = '${failureCode.code}: ';
    detail = err.message.startsWith(prefix) || err.message == failureCode.code
        ? err.message
        : '$prefix${err.message}';
  } else {
    detail = failureCode.code;
  }
  return JsonLdProcessingException(
    code: failureCode,
    message: detail,
    documentUrl: targetUrl.value,
    contextChain: contextChain,
    httpStatusCode: statusCode,
    cause: scrubbedCause,
  );
}

/// Parses an HTTP `Content-Type` header per RFC 9110 Section 8.3 into
/// `(lowercasedEssence, firstNonEmptyProfileParameter)`.
///
/// Handles quoted-string parameter values containing semicolons and `\"`
/// backslash escapes so `application/ld+json; profile="a b"; charset=utf-8`
/// extracts both the bare essence and the `profile` parameter accurately.
(String, String?) parseMediaTypeHeader(String rawContentType) {
  final len = rawContentType.length;
  var firstSemi = len;
  for (var i = 0; i < len; i++) {
    if (rawContentType.codeUnitAt(i) == 0x3B) {
      firstSemi = i;
      break;
    }
  }
  final essence = trimOws(rawContentType, 0, firstSemi).toLowerCase();
  if (firstSemi >= len) {
    return (essence, null);
  }

  String? extractedProfile;
  var p = firstSemi + 1;
  while (p < len) {
    p = skipOws(rawContentType, p, len);
    if (p >= len) {
      break;
    }
    if (rawContentType.codeUnitAt(p) == 0x3B) {
      p++;
      continue;
    }

    final nameStart = p;
    while (p < len) {
      final cu = rawContentType.codeUnitAt(p);
      if (cu == 0x3D || cu == 0x3B) {
        break;
      }
      p++;
    }
    final paramName = trimOws(rawContentType, nameStart, p).toLowerCase();
    if (p >= len || rawContentType.codeUnitAt(p) == 0x3B) {
      if (p < len) {
        p++;
      }
      continue;
    }
    p++; // skip '='
    p = skipOws(rawContentType, p, len);

    String paramValue;
    if (p < len && rawContentType.codeUnitAt(p) == 0x22) {
      p++; // skip opening '"'
      final buf = StringBuffer();
      while (p < len) {
        final cu = rawContentType.codeUnitAt(p);
        if (cu == 0x22) {
          p++;
          break;
        }
        if (cu == 0x5C && p + 1 < len) {
          p++;
          buf.writeCharCode(rawContentType.codeUnitAt(p));
          p++;
          continue;
        }
        buf.writeCharCode(cu);
        p++;
      }
      paramValue = trimOws(buf.toString(), 0, buf.length);
      while (p < len && rawContentType.codeUnitAt(p) != 0x3B) {
        p++;
      }
      if (p < len) {
        p++;
      }
    } else {
      final valStart = p;
      while (p < len && rawContentType.codeUnitAt(p) != 0x3B) {
        p++;
      }
      paramValue = trimOws(rawContentType, valStart, p);
      if (p < len) {
        p++;
      }
    }

    if (extractedProfile == null &&
        paramName == 'profile' &&
        paramValue.isNotEmpty) {
      extractedProfile = paramValue;
    }
  }

  return (essence, extractedProfile);
}

/// Advances past RFC 9110 optional whitespace (`SP` `0x20` and `HTAB` `0x09`)
/// in `s[start..end)`.
int skipOws(String s, int start, int end) {
  var i = start;
  while (i < end) {
    final cu = s.codeUnitAt(i);
    if (cu != 0x20 && cu != 0x09) {
      break;
    }
    i++;
  }
  return i;
}

/// Returns `s[start..end)` stripped of leading and trailing RFC 9110 optional
/// whitespace (`SP` and `HTAB`).
String trimOws(String s, int start, int end) {
  final left = skipOws(s, start, end);
  var right = end;
  while (right > left) {
    final cu = s.codeUnitAt(right - 1);
    if (cu != 0x20 && cu != 0x09) {
      break;
    }
    right--;
  }
  return s.substring(left, right);
}
