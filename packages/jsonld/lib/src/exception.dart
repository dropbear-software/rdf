/// W3C JSON-LD 1.1 error codes, closed [JsonLdException] hierarchy, and eager
/// diagnostic redaction utilities.
///
/// Every exception and warning in `package:jsonld` scrubs credentials
/// (`//userinfo@`), query and fragment parameters (`?query`, `#fragment`),
/// Unicode `Bidi_Control` characters, and raw JSON/RDF literal payloads at
/// construction time so sensitive Verifiable Credential scalars and bearer
/// tokens never reach logs or crash reporters.
library;

import 'package:rdf_dart/rdf_dart.dart';

/// Maximum UTF-16 code units retained in a scrubbed free-form [JsonLdException]
/// or `JsonLdWarning` message.
const int _kMaxDiagnosticMessageUnits = 240;

/// Maximum UTF-16 code units retained in a single scrubbed IRI, term, or RFC
/// 6901 JSON Pointer segment.
const int _kMaxDiagnosticSegmentUnits = 120;

/// Maximum number of segments retained in [JsonLdProcessingException.jsonPointer]
/// or [JsonLdProcessingException.redactedContextChain] before middle `'...'`
/// elision applies.
const int _kMaxChainOrPointerSegments = 64;

/// Number of leading segments preserved before `'...'` when eliding a deep
/// pointer or context chain (`32 + 1 + 31 == 64`).
const int _kElidedPrefixSegments = 32;

/// Number of trailing segments preserved after `'...'` when eliding a deep
/// pointer or context chain.
const int _kElidedSuffixSegments = 31;

/// Soft character budget for iterative RDF quad excerpt formatting before
/// appending a trailing `'...'` marker.
const int _kMaxQuadFormattingChars = 200;

/// Normative W3C JSON-LD 1.1 Processing Algorithms and API and W3C JSON-LD 1.1
/// Framing error codes.
///
/// Error codes for unsupported W3C features (`"invalid script element"` for
/// HTML `<script>` extraction and `"processing mode conflict"` for
/// `json-ld-1.0` processing mode) are omitted. Compaction and Framing error
/// codes are included upfront so exhaustive `switch` expressions over
/// [JsonLdErrorCode] remain forward-compatible as additional JSON-LD 1.1
/// operations are added.
enum JsonLdErrorCode {
  /// Two properties expand to the same keyword (`"colliding keywords"`).
  collidingKeywords('colliding keywords'),

  /// Multiple conflicting `@index` values were discovered for the same node
  /// (`"conflicting indexes"`).
  conflictingIndexes('conflicting indexes'),

  /// Maximum remote context inclusion chain length exceeded
  /// (`"context overflow"`).
  contextOverflow('context overflow'),

  /// Cyclic IRI mapping detected during term definition creation
  /// (`"cyclic IRI mapping"`).
  cyclicIriMapping('cyclic IRI mapping'),

  /// Invalid `@id` value (`"invalid @id value"`).
  invalidIdValue('invalid @id value'),

  /// Invalid `@import` value (`"invalid @import value"`).
  invalidImportValue('invalid @import value'),

  /// Invalid `@included` value (`"invalid @included value"`).
  invalidIncludedValue('invalid @included value'),

  /// Invalid `@index` value (`"invalid @index value"`).
  invalidIndexValue('invalid @index value'),

  /// Invalid `@nest` value (`"invalid @nest value"`).
  invalidNestValue('invalid @nest value'),

  /// Invalid `@prefix` value (`"invalid @prefix value"`).
  invalidPrefixValue('invalid @prefix value'),

  /// Invalid `@propagate` value (`"invalid @propagate value"`).
  invalidPropagateValue('invalid @propagate value'),

  /// Invalid `@protected` value (`"invalid @protected value"`).
  invalidProtectedValue('invalid @protected value'),

  /// Invalid `@reverse` value (`"invalid @reverse value"`).
  invalidReverseValue('invalid @reverse value'),

  /// Invalid `@version` value (`"invalid @version value"`).
  invalidVersionValue('invalid @version value'),

  /// Invalid base direction (`"invalid base direction"`).
  invalidBaseDirection('invalid base direction'),

  /// Invalid `@base` IRI (`"invalid base IRI"`).
  invalidBaseIri('invalid base IRI'),

  /// Invalid `@container` mapping (`"invalid container mapping"`).
  invalidContainerMapping('invalid container mapping'),

  /// Invalid context entry (`"invalid context entry"`).
  invalidContextEntry('invalid context entry'),

  /// Attempt to nullify an active context containing `@protected` terms
  /// (`"invalid context nullification"`).
  invalidContextNullification('invalid context nullification'),

  /// Invalid default `@language` in context (`"invalid default language"`).
  invalidDefaultLanguage('invalid default language'),

  /// Invalid term IRI mapping (`"invalid IRI mapping"`).
  invalidIriMapping('invalid IRI mapping'),

  /// Invalid `@type: @json` or `rdf:JSON` literal (`"invalid JSON literal"`).
  invalidJsonLiteral('invalid JSON literal'),

  /// Invalid keyword alias (`"invalid keyword alias"`).
  invalidKeywordAlias('invalid keyword alias'),

  /// Invalid entry in a `@container: @language` map
  /// (`"invalid language map value"`).
  invalidLanguageMapValue('invalid language map value'),

  /// Invalid `@language` mapping in a term definition
  /// (`"invalid language mapping"`).
  invalidLanguageMapping('invalid language mapping'),

  /// Invalid language-tagged string (`"invalid language-tagged string"`).
  invalidLanguageTaggedString('invalid language-tagged string'),

  /// Value object with `@language` has a non-string `@value`
  /// (`"invalid language-tagged value"`).
  invalidLanguageTaggedValue('invalid language-tagged value'),

  /// Invalid local `@context` value (`"invalid local context"`).
  invalidLocalContext('invalid local context'),

  /// Dereferenced remote context document lacks a valid `@context` entry
  /// (`"invalid remote context"`).
  invalidRemoteContext('invalid remote context'),

  /// Invalid `@reverse` property map (`"invalid reverse property map"`).
  invalidReversePropertyMap('invalid reverse property map'),

  /// Invalid value for a reverse property
  /// (`"invalid reverse property value"`).
  invalidReversePropertyValue('invalid reverse property value'),

  /// Invalid reverse property definition (`"invalid reverse property"`).
  invalidReverseProperty('invalid reverse property'),

  /// Invalid scoped `@context` inside a term definition
  /// (`"invalid scoped context"`).
  invalidScopedContext('invalid scoped context'),

  /// Invalid `@set` or `@list` object (`"invalid set or list object"`).
  invalidSetOrListObject('invalid set or list object'),

  /// Invalid term definition in a context (`"invalid term definition"`).
  invalidTermDefinition('invalid term definition'),

  /// Invalid `@type` mapping in a term definition (`"invalid type mapping"`).
  invalidTypeMapping('invalid type mapping'),

  /// Invalid `@type` value on a node or value object (`"invalid type value"`).
  invalidTypeValue('invalid type value'),

  /// Value object carries an invalid `@type` (`"invalid typed value"`).
  invalidTypedValue('invalid typed value'),

  /// Invalid `@value` entry in a value object (`"invalid value object value"`).
  invalidValueObjectValue('invalid value object value'),

  /// Invalid value object (`"invalid value object"`).
  invalidValueObject('invalid value object'),

  /// Invalid `@vocab` mapping (`"invalid vocab mapping"`).
  invalidVocabMapping('invalid vocab mapping'),

  /// Compact IRI expansion collides with a prefix during JSON-LD 1.1 Compaction
  /// (`"IRI confused with prefix"`).
  iriConfusedWithPrefix('IRI confused with prefix'),

  /// Attempt to redefine a JSON-LD keyword (`"keyword redefinition"`).
  keywordRedefinition('keyword redefinition'),

  /// Loading or parsing a remote document failed
  /// (`"loading document failed"`).
  loadingDocumentFailed('loading document failed'),

  /// Dereferencing or parsing a remote `@context` or `@import` failed
  /// (`"loading remote context failed"`).
  loadingRemoteContextFailed('loading remote context failed'),

  /// Multiple `http://www.w3.org/ns/json-ld#context` `Link` headers found on a
  /// JSON response (`"multiple context link headers"`).
  multipleContextLinkHeaders('multiple context link headers'),

  /// Incompatible redefinition of a `@protected` term
  /// (`"protected term redefinition"`).
  protectedTermRedefinition('protected term redefinition'),

  /// Invalid JSON-LD 1.1 frame (`"invalid frame"`, W3C JSON-LD 1.1 Framing).
  invalidFrame('invalid frame'),

  /// Invalid JSON-LD 1.1 `@embed` value (`"invalid @embed value"`, W3C JSON-LD
  /// 1.1 Framing).
  invalidEmbedValue('invalid @embed value');

  /// Exact normative W3C JSON-LD 1.1 error code string.
  final String code;

  const JsonLdErrorCode(this.code);
}

/// Local resource quota categories enforced by `JsonLdQuotas`.
enum JsonLdQuotaKind {
  /// Maximum distinct uncached remote `@context` / `@import` loads per call.
  maxRemoteContextLoads,

  /// Maximum term-weighted context evaluations per call.
  maxContextEvaluations,

  /// Maximum per-stage JSON container, context/expansion, iterative frame
  /// validation/matching/framing, and scoped compaction `@context` nesting
  /// depth.
  maxNestingDepth,

  /// Maximum per-stage expanded output objects, input JSON containers, or
  /// framing match-probe and output amplification units above the input graph
  /// baseline.
  maxExpandedNodes,

  /// Maximum expanded IRI string length in UTF-16 code units.
  maxExpandedIriLength,

  /// Maximum attempted RDF quads in `toRdf` or input quads in `fromRdf`.
  maxQuads,

  /// Maximum cumulative wire or synthetic UTF-8 input bytes per call.
  maxInputBytes,
}

/// Closed hierarchy of all exceptions thrown by `package:jsonld` processors
/// and codecs (excluding programming-error [RangeError] and [StateError]).
///
/// Every subtype scrubs credentials (`//***@`, `%2F%2F***%40`), query and
/// fragment components (`?query`, `#fragment`), Unicode `Bidi_Control`
/// characters, and raw scalar values on construction.
sealed class JsonLdException implements Exception {
  /// Creates a base [JsonLdException].
  const JsonLdException();

  /// Redacted, bounded human-readable diagnostic message.
  String get message;

  /// Redacted document URL associated with the failure, or `null`.
  String? get redactedDocumentUrl;

  /// Whether this failure represents a breached local resource quota or a
  /// normative W3C `JsonLdErrorCode.contextOverflow` limit.
  bool get isQuotaExceeded;
}

/// Raw JSON, UTF-8, or `.parsed(Object?)` value-domain failure; implements
/// [FormatException] (`source => null`) with zero raw value excerpts.
final class JsonLdSyntaxException extends JsonLdException
    implements FormatException {
  @override
  final String message;

  @override
  final int? offset;

  /// 1-based line number in raw JSON text or UTF-8 input, or `null`.
  final int? line;

  /// 1-based Unicode scalar column in raw JSON text or UTF-8 input, or `null`.
  final int? column;

  @override
  final String? redactedDocumentUrl;

  /// Creates a credential- and query-redacted [JsonLdSyntaxException].
  JsonLdSyntaxException(
    String message, {
    this.offset,
    this.line,
    this.column,
    String? documentUrl,
  }) : message = scrubFreeFormDiagnosticMessage(message),
       redactedDocumentUrl = documentUrl == null
           ? null
           : scrubStructuredDiagnosticRef(documentUrl);

  @override
  Object? get source => null;

  @override
  bool get isQuotaExceeded => false;

  @override
  String toString() {
    final buf = StringBuffer('JsonLdSyntaxException(')..write(message);
    if (line != null && column != null) {
      buf.write(', line $line, column $column');
    }
    if (offset != null) {
      buf.write(', offset $offset');
    }
    if (redactedDocumentUrl != null) {
      buf.write(', url: $redactedDocumentUrl');
    }
    buf.write(')');
    return buf.toString();
  }
}

/// Normative W3C JSON-LD 1.1 processing failure; implements [FormatException]
/// (`source => null`) so generic `Codec.decode` callers catching
/// `on FormatException` handle invalid JSON-LD documents uniformly.
final class JsonLdProcessingException extends JsonLdException
    implements FormatException {
  /// Normative W3C JSON-LD 1.1 error code.
  final JsonLdErrorCode code;

  @override
  final String message;

  /// Optional scrubbed RFC 6901 JSON Pointer (`<= 64` segments) locating the
  /// offending element.
  final String? jsonPointer;

  /// Optional scrubbed term or IRI associated with the failure.
  final String? offendingTerm;

  @override
  final String? redactedDocumentUrl;

  /// Unmodifiable list (`<= 64` entries) of scrubbed context IRIs in the active
  /// inclusion chain.
  final List<String> redactedContextChain;

  /// Optional HTTP status code populated by HTTP `AsyncDocumentLoader`
  /// implementations and preserved when processor load sites rethrow or wrap
  /// loader failures.
  final int? httpStatusCode;

  /// Optional underlying scrubbed [JsonLdException] cause (raw third-party
  /// exception objects are never retained here).
  final JsonLdException? cause;

  /// Creates a credential- and query-redacted [JsonLdProcessingException].
  JsonLdProcessingException({
    required this.code,
    String? message,
    String? jsonPointer,
    String? offendingTerm,
    String? documentUrl,
    Iterable<String> contextChain = const <String>[],
    this.httpStatusCode,
    this.cause,
  }) : message = message == null
           ? code.code
           : scrubFreeFormDiagnosticMessage(message),
       jsonPointer = jsonPointer == null
           ? null
           : _scrubPublicJsonPointer(jsonPointer),
       offendingTerm = offendingTerm == null
           ? null
           : scrubStructuredDiagnosticRef(offendingTerm),
       redactedDocumentUrl = documentUrl == null
           ? null
           : scrubStructuredDiagnosticRef(documentUrl),
       redactedContextChain = _scrubContextChain(contextChain);

  /// Internal constructor accepting a single-pass pre-scrubbed [jsonPointer]
  /// built by [buildScrubbedJsonPointerFromRawSegments] on cold stepper error
  /// paths.
  JsonLdProcessingException._preScrubbedPointer({
    required this.code,
    required String? message,
    required this.jsonPointer,
    required String? offendingTerm,
    required String? documentUrl,
    required Iterable<String> contextChain,
    required this.httpStatusCode,
    required this.cause,
  }) : message = message == null
           ? code.code
           : scrubFreeFormDiagnosticMessage(message),
       offendingTerm = offendingTerm == null
           ? null
           : scrubStructuredDiagnosticRef(offendingTerm),
       redactedDocumentUrl = documentUrl == null
           ? null
           : scrubStructuredDiagnosticRef(documentUrl),
       redactedContextChain = _scrubContextChain(contextChain);

  @override
  int? get offset => null;

  @override
  Object? get source => null;

  @override
  bool get isQuotaExceeded => code == JsonLdErrorCode.contextOverflow;

  @override
  String toString() {
    final buf = StringBuffer('JsonLdProcessingException(')
      ..write(code.code)
      ..write(': ')
      ..write(message);
    if (jsonPointer != null && jsonPointer!.isNotEmpty) {
      buf.write(', pointer: $jsonPointer');
    }
    if (offendingTerm != null) {
      buf.write(', term: $offendingTerm');
    }
    if (redactedDocumentUrl != null) {
      buf.write(', url: $redactedDocumentUrl');
    }
    if (httpStatusCode != null) {
      buf.write(', httpStatus: $httpStatusCode');
    }
    buf.write(')');
    return buf.toString();
  }
}

/// Local resource-quota abort protecting against DoS amplification.
final class JsonLdQuotaException extends JsonLdException {
  /// Breached quota category.
  final JsonLdQuotaKind quota;

  /// Configured maximum allowed value for [quota].
  final int maxAllowed;

  /// Observed value that breached [maxAllowed].
  final int observed;

  @override
  final String message;

  @override
  final String? redactedDocumentUrl;

  /// Creates a credential- and query-redacted [JsonLdQuotaException].
  JsonLdQuotaException({
    required this.quota,
    required this.maxAllowed,
    required this.observed,
    String? message,
    String? documentUrl,
  }) : message = message == null
           ? '${quota.name} quota exceeded ($observed > $maxAllowed)'
           : scrubFreeFormDiagnosticMessage(message),
       redactedDocumentUrl = documentUrl == null
           ? null
           : scrubStructuredDiagnosticRef(documentUrl);

  @override
  bool get isQuotaExceeded => true;

  @override
  String toString() {
    final buf = StringBuffer('JsonLdQuotaException(')
      ..write(quota.name)
      ..write(': observed ')
      ..write(observed)
      ..write(' > max ')
      ..write(maxAllowed)
      ..write(' - ')
      ..write(message);
    if (redactedDocumentUrl != null) {
      buf.write(', url: $redactedDocumentUrl');
    }
    buf.write(')');
    return buf.toString();
  }
}

/// Thrown by `fromRdf`, `compactFromRdf`, `compactFromRdfAsync`,
/// `frameFromRdf`, `frameFromRdfAsync`, and `JsonLdEncoder` when a [Dataset]
/// requires an RDF profile above RDF 1.1 ([TripleTerm] or `@lang--dir`
/// `rdf:dirLangString`).
final class JsonLdProfileException extends JsonLdException {
  /// Detected minimum W3C RDF version profile exceeding RDF 1.1.
  final RdfVersionProfile detectedProfile;

  /// Redacted structural quad excerpt with literal values replaced by
  /// `<redacted-literal>` and IRIs stripped of `?query` and `#fragment`.
  final String offendingQuadExcerpt;

  @override
  final String message;

  /// Creates a literal-, credential-, and query-redacted
  /// [JsonLdProfileException].
  JsonLdProfileException({
    required this.detectedProfile,
    required String offendingQuadExcerpt,
    String? message,
  }) : offendingQuadExcerpt = _scrubProfileText(offendingQuadExcerpt),
       message = message == null
           ? 'Dataset requires RDF ${detectedProfile.label}; '
                 'JSON-LD 1.1 fromRdf accepts only RDF 1.1'
           : _scrubProfileText(message);

  @override
  String? get redactedDocumentUrl => null;

  @override
  bool get isQuotaExceeded => false;

  @override
  String toString() =>
      'JsonLdProfileException(RDF ${detectedProfile.label}: '
      '$message [$offendingQuadExcerpt])';
}

/// Package-internal constructor helper building a [JsonLdProcessingException]
/// from raw unescaped JSON Pointer segments so cold-path stepper errors scrub
/// each segment once without double truncation.
JsonLdProcessingException buildProcessingExceptionFromRawPointer({
  required JsonLdErrorCode code,
  String? message,
  List<String>? rawPointerSegments,
  String? offendingTerm,
  String? documentUrl,
  Iterable<String> contextChain = const <String>[],
  int? httpStatusCode,
  JsonLdException? cause,
}) => JsonLdProcessingException._preScrubbedPointer(
  code: code,
  message: message,
  jsonPointer: rawPointerSegments == null
      ? null
      : buildScrubbedJsonPointerFromRawSegments(rawPointerSegments),
  offendingTerm: offendingTerm,
  documentUrl: documentUrl,
  contextChain: contextChain,
  httpStatusCode: httpStatusCode,
  cause: cause,
);

/// Strips `?query` and `#fragment` unconditionally from a structured URL,
/// relative reference, or term parameter and formats a redacted excerpt.
String scrubStructuredDiagnosticRef(
  String rawRef, {
  int maxCodeUnits = _kMaxDiagnosticSegmentUnits,
}) {
  final stripped = stripQueryAndFragment(rawRef);
  return formatDiagnosticExcerpt(stripped, maxCodeUnits: maxCodeUnits);
}

/// Returns the prefix of [input] prior to the first `?` or `#`.
String stripQueryAndFragment(String input) {
  for (var i = 0; i < input.length; i++) {
    final cu = input.codeUnitAt(i);
    if (cu == 0x3F || cu == 0x23) {
      return input.substring(0, i);
    }
  }
  return input;
}

/// Scrubs `<...>`, `scheme:\S+`, `//\S+`, and relative `?query`/`#fragment`
/// tokens inside free-form [message] text before passing through
/// [formatDiagnosticExcerpt].
String scrubFreeFormDiagnosticMessage(String message) =>
    formatDiagnosticExcerpt(
      _scrubUriSpansInText(message),
      maxCodeUnits: _kMaxDiagnosticMessageUnits,
    );

/// Builds a single-pass scrubbed RFC 6901 JSON Pointer (`<= 64` segments, with
/// middle `'...'` elision) from raw unescaped JSON key/index segments.
String buildScrubbedJsonPointerFromRawSegments(List<String> rawSegments) {
  if (rawSegments.isEmpty) {
    return '';
  }
  final bounded = _elideMiddleSegments(rawSegments, isPreElided: true);
  final buf = StringBuffer();
  for (var i = 0; i < bounded.length; i++) {
    buf.writeCharCode(0x2F); // '/'
    final seg = bounded[i];
    final scrubbed =
        (bounded.length == _kMaxChainOrPointerSegments &&
            rawSegments.length > _kMaxChainOrPointerSegments &&
            i == _kElidedPrefixSegments)
        ? '...'
        : scrubStructuredDiagnosticRef(seg);
    _writeRfc6901Escaped(buf, scrubbed);
  }
  return buf.toString();
}

/// Formats an offending [triple] (and optional [graphName]) for
/// [JsonLdProfileException.offendingQuadExcerpt] in `O(1)` call-stack space
/// and bounded output size, replacing every [Literal] lexical value with
/// `<redacted-literal>` and stripping `?` and `#` from every [IriTerm].
String formatRedactedQuadExcerpt(Triple triple, [RdfGraphName? graphName]) {
  final buf = StringBuffer();
  // Push quad components in reverse emission order so LIFO stack popping writes
  // `subject predicate object [graphName]` in `O(1)` native call-stack space,
  // even when RDF 1.2 `TripleTerm`s nest arbitrarily deep.
  final stack = <Object>[
    if (graphName != null) ...<Object>[graphName, ' '],
    triple.object,
    ' ',
    triple.predicate,
    ' ',
    triple.subject,
  ];

  while (stack.isNotEmpty) {
    if (buf.length >= _kMaxQuadFormattingChars) {
      buf.write('...');
      break;
    }
    final item = stack.removeLast();
    if (item is String) {
      buf.write(item);
    } else if (item is IriTerm) {
      buf
        ..writeCharCode(0x3C)
        ..write(scrubStructuredDiagnosticRef(item.value))
        ..writeCharCode(0x3E);
    } else if (item is BlankNode) {
      buf.write(item.toString());
    } else if (item is Literal) {
      // Never include `item.lexicalForm` in diagnostics; preserve only language,
      // base direction, or datatype structural metadata explaining why RDF 1.1
      // rejected the quad.
      buf.write('<redacted-literal>');
      final lang = item.language;
      if (lang != null) {
        buf
          ..writeCharCode(0x40)
          ..write(lang.value);
        final dir = item.baseDirection;
        if (dir != null) {
          buf
            ..write('--')
            ..write(dir.value);
        }
      } else if (item.datatype.value != XsdIris.string) {
        buf
          ..write('^^<')
          ..write(scrubStructuredDiagnosticRef(item.datatype.value))
          ..writeCharCode(0x3E);
      }
    } else if (item is TripleTerm) {
      final inner = item.triple;
      stack
        ..add(' )>>')
        ..add(inner.object)
        ..add(' ')
        ..add(inner.predicate)
        ..add(' ')
        ..add(inner.subject)
        ..add('<<( ');
    }
  }

  return formatDiagnosticExcerpt(
    buf.toString(),
    maxCodeUnits: _kMaxDiagnosticMessageUnits,
  );
}

/// Scrubs and bounds [chain] to at most [_kMaxChainOrPointerSegments] entries
/// (eliding excess middle entries to `'...'`), returning an unmodifiable list.
List<String> _scrubContextChain(Iterable<String> chain) {
  final raw = chain is List<String> ? chain : chain.toList(growable: false);
  if (raw.isEmpty) {
    return const <String>[];
  }
  final out = <String>[];
  if (raw.length <= _kMaxChainOrPointerSegments) {
    for (final item in raw) {
      out.add(scrubStructuredDiagnosticRef(item));
    }
  } else {
    for (var i = 0; i < _kElidedPrefixSegments; i++) {
      out.add(scrubStructuredDiagnosticRef(raw[i]));
    }
    out.add('...');
    for (var i = raw.length - _kElidedSuffixSegments; i < raw.length; i++) {
      out.add(scrubStructuredDiagnosticRef(raw[i]));
    }
  }
  return List<String>.unmodifiable(out);
}

/// Unescapes, scrubs, bounds, and re-escapes a caller-supplied RFC 6901
/// [pointer].
///
/// Unescaping each `/`-delimited segment before calling
/// [buildScrubbedJsonPointerFromRawSegments] ensures that credentials encoded
/// as `~1~1user:pass@host` decode to `//user:pass@host`, scrub to `//***@host`,
/// and re-escape cleanly to `~1~1***@host`.
String _scrubPublicJsonPointer(String pointer) {
  if (pointer.isEmpty) {
    return '';
  }
  final withoutLeadingSlash = pointer.startsWith('/')
      ? pointer.substring(1)
      : pointer;
  final escapedSegments = withoutLeadingSlash.split('/');
  final rawSegments = <String>[
    for (final seg in escapedSegments) _unescapeRfc6901(seg),
  ];
  return buildScrubbedJsonPointerFromRawSegments(rawSegments);
}

/// Caps [segments] at [_kMaxChainOrPointerSegments] entries when [isPreElided]
/// is `true`, replacing interior excess segments with a single `'...'` marker.
List<String> _elideMiddleSegments(
  List<String> segments, {
  required bool isPreElided,
}) {
  if (!isPreElided || segments.length <= _kMaxChainOrPointerSegments) {
    return segments;
  }
  return <String>[
    ...segments.sublist(0, _kElidedPrefixSegments),
    '...',
    ...segments.sublist(segments.length - _kElidedSuffixSegments),
  ];
}

/// Decodes RFC 6901 escape sequences (`~1` -> `/`, `~0` -> `~`) in [segment].
String _unescapeRfc6901(String segment) {
  if (!segment.contains('~')) {
    return segment;
  }
  final buf = StringBuffer();
  var i = 0;
  while (i < segment.length) {
    final cu = segment.codeUnitAt(i);
    if (cu == 0x7E && i + 1 < segment.length) {
      final next = segment.codeUnitAt(i + 1);
      if (next == 0x30) {
        buf.writeCharCode(0x7E); // '~'
        i += 2;
        continue;
      }
      if (next == 0x31) {
        buf.writeCharCode(0x2F); // '/'
        i += 2;
        continue;
      }
    }
    buf.writeCharCode(cu);
    i++;
  }
  return buf.toString();
}

/// Appends [segment] to [buf] with RFC 6901 escaping (`~` -> `~0`, `/` -> `~1`).
void _writeRfc6901Escaped(StringBuffer buf, String segment) {
  for (var i = 0; i < segment.length; i++) {
    final cu = segment.codeUnitAt(i);
    if (cu == 0x7E) {
      buf.write('~0');
    } else if (cu == 0x2F) {
      buf.write('~1');
    } else {
      buf.writeCharCode(cu);
    }
  }
}

/// Matches double-quoted RDF/JSON string literal spans (including `\"` escapes)
/// so caller-constructed [JsonLdProfileException] excerpts redact raw values.
final RegExp _kQuotedLiteralSpanPattern = RegExp(r'"(?:\\.|[^"\\])*"');

/// Matches angle-bracketed `<...>` IRIs, schemed URIs, network-path `//...`
/// references, and scheme-less relative references carrying `?query` or
/// `#fragment` suffixes inside free-form diagnostic strings.
final RegExp _kUriOrQuerySpanPattern = RegExp(
  r'<[^>]*>'
  r'|(?:[A-Za-z][A-Za-z0-9+.-]*:(?://[^\s"<>)\]]+|[^\s"<>)\]]+))'
  r'|(?://[^\s"<>)\]]+)'
  r'|(?:[A-Za-z0-9_./~%-]+(?:\?[^\s"<>)\]]*)?(?:#[^\s"<>)\]]*)'
  r'|[A-Za-z0-9_./~%-]+\?[^\s"<>)\]]*)',
);

/// Redacts quoted string literals, URI credentials, `?query`/`#fragment`
/// tokens, and `Bidi_Control` characters in [JsonLdProfileException] text.
String _scrubProfileText(String text) {
  final literalsRedacted = text.replaceAll(
    _kQuotedLiteralSpanPattern,
    '<redacted-literal>',
  );
  return formatDiagnosticExcerpt(
    _scrubUriSpansInText(literalsRedacted),
    maxCodeUnits: _kMaxDiagnosticMessageUnits,
  );
}

/// Replaces URI-like and query/fragment-bearing spans in [text] with
/// `?`/`#`-stripped, credential-masked equivalents while preserving `<redacted-literal>`
/// placeholders and trailing sentence punctuation.
String _scrubUriSpansInText(String text) =>
    text.replaceAllMapped(_kUriOrQuerySpanPattern, (match) {
      final span = match.group(0)!;
      if (span == '<redacted-literal>') {
        return span;
      }
      if (span.startsWith('<') && span.endsWith('>')) {
        final inner = span.substring(1, span.length - 1);
        return '<${scrubStructuredDiagnosticRef(inner)}>';
      }
      // Preserve trailing punctuation ',', ';', '.' attached to bare tokens.
      var end = span.length;
      while (end > 0) {
        final tail = span.codeUnitAt(end - 1);
        if (tail == 0x2C || tail == 0x3B || tail == 0x2E) {
          end--;
        } else {
          break;
        }
      }
      if (end == 0) {
        return span;
      }
      final coreSpan = span.substring(0, end);
      final suffix = span.substring(end);
      return '${scrubStructuredDiagnosticRef(coreSpan)}$suffix';
    });
