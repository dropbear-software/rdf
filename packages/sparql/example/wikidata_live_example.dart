import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/protocol_client.dart';

/// Live network example querying the public Wikidata Query Service
/// (`https://query.wikidata.org/sparql` — no authentication or API key
/// required).
///
/// Run manually from the workspace root when online:
/// ```sh
/// dart run packages/sparql/example/wikidata_live_example.dart
/// ```
Future<void> main() async {
  // Note: Wikimedia's User-Agent policy requires non-browser CLI/server clients
  // to send a descriptive `User-Agent` header (otherwise the CDN returns
  // `403 Forbidden` to generic `dart:io` clients). In browser/Wasm apps, omit
  // `User-Agent` because the browser supplies its own automatically.
  final client = SparqlQueryHttpClient(
    endpointIri: Iri.parse('https://query.wikidata.org/sparql'),
    graphCodecs: const <RdfGraphMediaCodec>[],
    requestTimeout: const Duration(seconds: 15),
    defaultHeaders: const <String, String>{
      'User-Agent': 'egm_rdf-sparql-example/0.2.0 (https://github.com/dropbear-software/rdf_dart)',
    },
  );

  try {
    // Wikidata IRIs: Q406009 = Dart, Q9143 = programming language, Q95 = Google
    final dartEntity = IriTerm.parse('http://www.wikidata.org/entity/Q406009');
    final progLangClass = IriTerm.parse('http://www.wikidata.org/entity/Q9143');
    final googleEntity = IriTerm.parse('http://www.wikidata.org/entity/Q95');

    // 1. Live ASK query using `encodeSparqlTerm`:
    final isProgrammingLanguage = await client.ask('''
      PREFIX wdt: <http://www.wikidata.org/prop/direct/>
      ASK {
        ${encodeSparqlTerm(dartEntity)} wdt:P31/wdt:P279* ${encodeSparqlTerm(progLangClass)} .
      }
    ''');
    print('Is Dart a programming language on Wikidata? $isProgrammingLanguage');

    // 2. Live SELECT query: programming languages (including subclasses such as
    // object-oriented languages) developed by Google (wd:Q95):
    final results = await client.select('''
      PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
      PREFIX wdt: <http://www.wikidata.org/prop/direct/>
      SELECT DISTINCT ?lang ?label ?website WHERE {
        ?lang wdt:P178 ${encodeSparqlTerm(googleEntity)} ;
              wdt:P31/wdt:P279* ${encodeSparqlTerm(progLangClass)} ;
              rdfs:label ?label .
        FILTER(LANG(?label) = "en")
        OPTIONAL { ?lang wdt:P856 ?website }
      }
      ORDER BY ?label
      LIMIT 15
    ''');

    print(
      '\nProgramming languages developed by Google (${results.length} rows):',
    );
    for (final row in results.bindings) {
      if (row case {
        'lang': IriTerm(:final iri),
        'label': Literal(:final lexicalForm),
      }) {
        final site = switch (row['website']) {
          IriTerm(iri: final siteIri) => ' -> ${siteIri.value}',
          _ => '',
        };
        print('  • $lexicalForm (${iri.value})$site');
      }
    }
  } finally {
    await client.close();
  }
}
