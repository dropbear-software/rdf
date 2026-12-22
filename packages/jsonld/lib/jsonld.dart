/// Pure-Dart W3C JSON-LD 1.1 processor (Context Processing, Expansion, `toRdf`,
/// `fromRdf`) and W3C RDF 1.1 `Dataset` codec (`application/ld+json`) across
/// Native VM, JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).
///
/// ## Quickstart
///
/// ```dart
/// import 'package:jsonld/jsonld.dart';
/// import 'package:rdf_dart/canonicalization.dart';
///
/// void main() {
///   final loader = InMemoryDocumentLoader.fromJsonMap({
///     'https://example.org/ctx.jsonld':
///         '{"@context":{"@version":1.1,"name":"https://schema.org/name"}}',
///   });
///   final codec = JsonLdCodec(
///     decoder: JsonLdDecoder(documentLoader: loader.call),
///   );
///   final dataset = codec.decode(
///     '{"@context":"https://example.org/ctx.jsonld",'
///     '"@id":"https://example.org/alice","name":"Alice"}',
///   );
///   print(rdfc10.convert(dataset));
/// }
/// ```
///
/// ## Choosing Entry Points
///
/// * **String / Stream `Dataset` Serialization:** Use [jsonld] ([JsonLdCodec]),
///   [JsonLdDecoder], or [JsonLdEncoder] to decode JSON-LD strings into
///   `package:rdf_dart` `Dataset` instances (`toRdf`) and serialize RDF 1.1
///   `Dataset` instances into context-free W3C Expanded JSON-LD (`fromRdf`).
/// * **Disambiguated Processor Operations:** Use [expand], [expandAsync],
///   [toRdf], [toRdfAsync], and [fromRdf] with [JsonLdInput] (`.json`, `.utf8`,
///   `.parsed`, `.iri`, `.remote`) and [JsonLdContextInput]. Pass wire JSON
///   directly to [JsonLdInput.json] or [JsonLdInput.utf8] rather than piping
///   `dart:convert` `jsonDecode` trees into [JsonLdInput.parsed] (which cannot
///   recover duplicate keys erased by `JSON.parse` or `> 2^53` integers).
///
/// ## Scope, Silent Drops, and Offline-by-Default Security
///
/// * **JSON-LD 1.1 & Standard W3C RDF 1.1 Only:** `@version` accepts strictly
///   numeric `1.1`; `toRdf` enforces `produceGeneralizedRdf: false` (omitting
///   blank-node predicates); and [fromRdf] / [JsonLdEncoder] fast-fail with
///   [JsonLdProfileException] when a `Dataset` contains RDF 1.2 `TripleTerm`s
///   or directional `@lang--dir` `rdf:dirLangString` literals (use
///   [RdfDirectionMode.i18nDatatype] or [RdfDirectionMode.compoundLiteral] for
///   JSON-LD 1.1 base direction).
/// * **Relative-IRI Omission & `onWarning`:** Unlike `trig.decode` in
///   `package:rdf_dart`, W3C JSON-LD 1.1 `toRdf` silently omits statements with
///   unresolved relative IRIs when neither `baseIri` nor `@base` is configured.
///   Configure [JsonLdToRdfOptions.onWarning] / [JsonLdDecoder.onWarning] to
///   log [JsonLdWarning] events or throw directly inside the callback for
///   fail-fast strict validation.
/// * **Offline-by-Default Loaders & Quotas:** External context dereferencing
///   defaults to [offlineSyncDocumentLoader] / [offlineAsyncDocumentLoader].
///   Supply an [InMemoryDocumentLoader] for bundled context catalogs or a
///   custom [SyncDocumentLoader] / [AsyncDocumentLoader], and tune
///   [JsonLdQuotas] or `allowJsonNoncharacters` (`false` I-JSON default) as
///   needed.
/// * **Web Bundle Tree-Shaking:** Calling [fromRdf], `const JsonLdEncoder()`,
///   or `jsonld.encode(dataset)` directly allows `dart compile js` and
///   `dart2wasm` to dead-code-eliminate Context Processing, Expansion, `toRdf`,
///   and `package:rfc8785`. Pass `const JsonLdEncoder()` rather than [jsonld]
///   when passing a polymorphic converter for serialization only.
///
/// @docImport 'src/codec/jsonld_codec.dart';
/// @docImport 'src/codec/jsonld_decoder.dart';
/// @docImport 'src/codec/jsonld_encoder.dart';
/// @docImport 'src/exception.dart';
/// @docImport 'src/expand/expand_options.dart';
/// @docImport 'src/expand/expansion_stepper.dart';
/// @docImport 'src/from_rdf/from_rdf_options.dart';
/// @docImport 'src/from_rdf/from_rdf_processor.dart';
/// @docImport 'src/input.dart';
/// @docImport 'src/loader/document_loader.dart';
/// @docImport 'src/quotas.dart';
/// @docImport 'src/to_rdf/to_rdf_processor.dart';
library;

export 'src/codec/jsonld_codec.dart' show JsonLdCodec, jsonld;
export 'src/codec/jsonld_decoder.dart' show JsonLdDecoder;
export 'src/codec/jsonld_encoder.dart' show JsonLdEncoder;
export 'src/exception.dart'
    show
        JsonLdErrorCode,
        JsonLdException,
        JsonLdProcessingException,
        JsonLdProfileException,
        JsonLdQuotaException,
        JsonLdQuotaKind,
        JsonLdSyntaxException;
export 'src/expand/expand_options.dart'
    show JsonLdExpandOptions, JsonLdToRdfOptions;
export 'src/expand/expansion_stepper.dart' show expand, expandAsync;
export 'src/from_rdf/from_rdf_options.dart' show JsonLdFromRdfOptions;
export 'src/from_rdf/from_rdf_processor.dart' show fromRdf;
export 'src/input.dart' show JsonLdContextInput, JsonLdInput;
export 'src/loader/document_loader.dart'
    show
        AsyncDocumentLoader,
        InMemoryDocumentLoader,
        LoadDocumentOptions,
        RemoteDocument,
        SyncDocumentLoader,
        offlineAsyncDocumentLoader,
        offlineSyncDocumentLoader;
export 'src/quotas.dart'
    show
        JsonLdProfiles,
        JsonLdQuotas,
        JsonLdWarning,
        JsonLdWarningCallback,
        JsonLdWarningKind,
        RdfDirectionMode;
export 'src/to_rdf/to_rdf_processor.dart' show toRdf, toRdfAsync;
