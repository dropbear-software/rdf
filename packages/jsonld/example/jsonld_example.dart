import 'dart:convert';

import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/canonicalization.dart';
import 'package:rdf_dart/rdf_dart.dart' show Iri;

Future<void> main() async {
  // 1. Register offline bundled contexts with `InMemoryDocumentLoader` and
  // compose a fallback loader via `withAsyncFallback`.
  final pinnedCatalog = InMemoryDocumentLoader.fromJsonMap(<String, String>{
    'https://example.org/contexts/vc-v1.jsonld': '''
{
  "@context": {
    "@version": 1.1,
    "@protected": true,
    "VerifiableCredential": "https://www.w3.org/2018/credentials#VerifiableCredential",
    "issuer": {"@id": "https://www.w3.org/2018/credentials#issuer", "@type": "@id"},
    "credentialSubject": "https://www.w3.org/2018/credentials#credentialSubject",
    "name": "https://schema.org/name",
    "label": {
      "@id": "https://www.w3.org/2000/01/rdf-schema#label",
      "@language": "ar",
      "@direction": "rtl"
    },
    "claims": {
      "@id": "https://example.org/vocab#claims",
      "@type": "@json"
    }
  }
}
''',
  });
  final asyncLoaderWithFallback = pinnedCatalog.withAsyncFallback(
    offlineAsyncDocumentLoader,
  );

  const credentialJson = '''
{
  "@context": "https://example.org/contexts/vc-v1.jsonld",
  "@id": "https://example.edu/credentials/3732",
  "@type": "VerifiableCredential",
  "issuer": "https://example.edu/issuers/14",
  "credentialSubject": {
    "@id": "did:example:ebfeb1f712ebc6f1c276e12ec21",
    "name": "Jayden Doe",
    "label": "طالبة",
    "claims": {"active": true, "graduationYear": 2026}
  }
}
''';

  // 2. Deserialize JSON-LD to an RDF 1.1 `Dataset` and canonicalize via RDFC-1.0.
  final codec = JsonLdCodec(
    decoder: JsonLdDecoder(
      documentLoader: pinnedCatalog.call,
      rdfDirection: RdfDirectionMode.i18nDatatype,
    ),
    encoder: const JsonLdEncoder(
      useNativeTypes: true,
      rdfDirection: RdfDirectionMode.i18nDatatype,
      ordered: true,
    ),
  );

  final dataset = codec.decode(credentialJson);
  final canonicalNQuads = rdfc10.convert(dataset);
  print('--- Canonical RDFC-1.0 N-Quads (${dataset.length} quads) ---');
  print(canonicalNQuads.trimRight());

  // 3. Synchronous and asynchronous Expansion over typed `JsonLdInput`.
  final expandedSync = expand(
    const JsonLdInput.json(credentialJson),
    documentLoader: pinnedCatalog.call,
  );
  final expandedAsync = await expandAsync(
    JsonLdInput.utf8(utf8.encode(credentialJson)),
    documentLoader: asyncLoaderWithFallback,
  );
  assert(expandedSync.length == expandedAsync.length);

  // 4. Compact and Flatten JSON-LD documents and RDF 1.1 Datasets, formatted
  // deterministically via `JsonLdValueEncoder(indent: '  ')`.
  const targetContext = JsonLdContextInput.json('''
{
  "@context": {
    "@version": 1.1,
    "vc": "https://www.w3.org/2018/credentials#",
    "schema": "https://schema.org/",
    "rdfs": "http://www.w3.org/2000/01/rdf-schema#",
    "ex": "https://example.org/vocab#",
    "issuer": {"@id": "vc:issuer", "@type": "@id"},
    "subject": {"@id": "vc:credentialSubject", "@type": "@id"},
    "name": "schema:name",
    "claims": {"@id": "ex:claims", "@type": "@json"}
  }
}
''');
  const prettyEncoder = JsonLdValueEncoder(indent: '  ');

  final compacted = compact(
    const JsonLdInput.json(credentialJson),
    targetContext,
    options: const JsonLdCompactOptions(ordered: true),
    documentLoader: pinnedCatalog.call,
  );
  print('\n--- Compacted JSON-LD ---');
  print(prettyEncoder.convert(compacted));

  final flattenedNodes = flatten(
    const JsonLdInput.json(credentialJson),
    options: const JsonLdFlattenOptions(ordered: true),
    documentLoader: pinnedCatalog.call,
  );
  final flattenedCompacted = flattenCompacted(
    const JsonLdInput.json(credentialJson),
    targetContext,
    options: const JsonLdCompactOptions(ordered: true),
    documentLoader: pinnedCatalog.call,
  );
  print(
    '\n--- Flattened (${flattenedNodes.length} top-level node(s)) & Compacted ---',
  );
  print(prettyEncoder.convert(flattenedCompacted));

  final compactedFromDataset = compactFromRdf(
    dataset,
    targetContext,
    options: const JsonLdCompactFromRdfOptions(
      useNativeTypes: true,
      rdfDirection: RdfDirectionMode.i18nDatatype,
      ordered: true,
    ),
  );
  print('\n--- Expansion-Free compactFromRdf ---');
  print(prettyEncoder.convert(compactedFromDataset));

  // 5. Frame JSON-LD documents and RDF 1.1 Datasets into shaped projections
  // (`omitGraph: false` guarantees a uniform `@graph` list across 0, 1, and N
  // matches).
  const credentialFrame = JsonLdInput.json('''
{
  "@context": {
    "@version": 1.1,
    "vc": "https://www.w3.org/2018/credentials#",
    "schema": "https://schema.org/",
    "ex": "https://example.org/vocab#",
    "VerifiableCredential": "vc:VerifiableCredential",
    "credentialSubject": "vc:credentialSubject",
    "name": "schema:name",
    "status": "ex:status"
  },
  "@type": "VerifiableCredential",
  "status": {"@default": "active"},
  "credentialSubject": {
    "@embed": "@always",
    "@explicit": true,
    "name": {}
  }
}
''');

  final framedJson = frame(
    const JsonLdInput.json(credentialJson),
    credentialFrame,
    options: const JsonLdFrameOptions(
      omitGraph: false,
      explicit: true,
      ordered: true,
    ),
    documentLoader: pinnedCatalog.call,
  );
  final framedDataset = frameFromRdf(
    dataset,
    credentialFrame,
    options: const JsonLdFrameFromRdfOptions(
      omitGraph: false,
      explicit: true,
      useNativeTypes: true,
      rdfDirection: RdfDirectionMode.i18nDatatype,
      ordered: true,
    ),
  );
  assert(
    prettyEncoder.convert(framedJson) == prettyEncoder.convert(framedDataset),
  );
  print('\n--- Framed Projection (frame & frameFromRdf) ---');
  print(prettyEncoder.convert(framedDataset));

  // 6. Monitor or fail fast on W3C `toRdf` dropped relative IRIs via `onWarning`.
  final warnings = <JsonLdWarning>[];
  final partial = toRdf(
    const JsonLdInput.json(
      '{"@id": "relative-subject", "https://example.org/p": "ok"}',
    ),
    options: JsonLdToRdfOptions(
      baseIri: Iri.parse('https://example.org/base/'),
      onWarning: warnings.add,
    ),
  );
  print(
    '\n--- Resolved relative IRI with baseIri (${partial.length} quad, ${warnings.length} warnings) ---',
  );

  // 7. Exhaustive error classification over `sealed class JsonLdException`.
  try {
    await compactAsync(
      const JsonLdInput.json(
        '{"@context": "https://unregistered.example/ctx?token=secret"}',
      ),
      targetContext,
      documentLoader: asyncLoaderWithFallback,
    );
  } on JsonLdException catch (e) {
    final summary = switch (e) {
      JsonLdSyntaxException(:final offset) => 'Syntax error at byte $offset',
      JsonLdProcessingException(:final code, :final redactedDocumentUrl) =>
        'W3C processing error "${code.code}" on $redactedDocumentUrl',
      JsonLdQuotaException(:final quota, :final maxAllowed) =>
        'Quota ${quota.name} exceeded (max $maxAllowed)',
      JsonLdProfileException(:final detectedProfile) =>
        'Unsupported RDF profile ${detectedProfile.label}',
    };
    print('\n--- Redacted exception handling ---');
    print(summary);
  }
}
