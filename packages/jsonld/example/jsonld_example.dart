import 'dart:convert';

import 'package:jsonld/jsonld.dart';
import 'package:rdf_dart/canonicalization.dart';

Future<void> main() async {
  // 1. Register offline bundled contexts with `InMemoryDocumentLoader`.
  final loader = InMemoryDocumentLoader.fromJsonMap(<String, String>{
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
      documentLoader: loader.call,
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
    documentLoader: loader.call,
  );
  final expandedAsync = await expandAsync(
    JsonLdInput.utf8(utf8.encode(credentialJson)),
    documentLoader: (url, {options = const LoadDocumentOptions()}) async =>
        loader(url, options: options),
  );
  assert(expandedSync.length == expandedAsync.length);

  // 4. Serialize RDF 1.1 `Dataset` back to deterministic Expanded JSON-LD.
  final expandedObjects = fromRdf(
    dataset,
    options: const JsonLdFromRdfOptions(
      useNativeTypes: true,
      rdfDirection: RdfDirectionMode.i18nDatatype,
      ordered: true,
    ),
  );
  print(
    '\n--- Expanded JSON-LD from RDF (${expandedObjects.length} top-level node(s)) ---',
  );
  print(codec.encode(dataset));

  // 5. Monitor or fail fast on W3C `toRdf` dropped relative IRIs via `onWarning`.
  final warnings = <JsonLdWarning>[];
  final partial = toRdf(
    const JsonLdInput.json(
      '{"@id": "relative-subject", "https://example.org/p": "ok"}',
    ),
    options: JsonLdToRdfOptions(onWarning: warnings.add),
  );
  print('\n--- Relative IRI without baseIri ---');
  print('Emitted quads: ${partial.length}, warnings: ${warnings.single}');

  // 6. Exhaustive error classification over `sealed class JsonLdException`.
  try {
    toRdf(
      const JsonLdInput.json(
        '{"@context": "https://unregistered.example/ctx?token=secret"}',
      ),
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
