import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/nquads.dart';
import 'package:rdf_dart/ntriples.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart';
import 'package:rdf_dart/trig.dart';
import 'package:rdf_dart/turtle.dart';

void main() {
  // 1. Parse an RDF 1.2 TriG dataset with prefixes, relative IRIs, collections,
  // directional language tags, reified triples, annotations, and named graphs.
  const trigDoc = '''
VERSION "1.2"
@prefix : <#> .
@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .

:catalog {
  <books/rdf-12> a rdfs:Resource ;
    rdfs:label "تصميم الويب الدلالي"@ar--rtl ;
    :topics ( :LinkedData :Ontologies ) ;
    :price 49.50 ~ :priceClaim {| :currency "USD" |} .
}

<< <books/rdf-12> :edition 2 >> :verifiedBy [ :name "Editorial Team" ] .
''';

  final catalog = trig.decode(
    trigDoc,
    baseIri: Iri.parse('https://example.org/store/index.trig'),
  );

  // 2. Load an additional Turtle ontology shard directly into the default graph.
  turtle.decoder.decodeInto(
    '@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .\n'
    '<#LinkedData> rdfs:label "Linked Data"@en .\n',
    catalog.defaultGraph,
    baseIri: Iri.parse('https://example.org/store/index.trig'),
  );

  // 3. Serialize across TriG, Canonical N-Quads, and Canonical N-Triples, then
  // verify blank-node isomorphism after round-tripping.
  final trigWire = trig.encode(catalog);
  print('TriG (${catalog.minimumProfile.label}):\n$trigWire');

  final canonicalNQuads = nquads.encode(catalog);
  print('Canonical N-Quads:\n$canonicalNQuads');

  final defaultGraphNTriples = ntriples.encode(catalog.defaultGraph);
  print('Default graph N-Triples:\n$defaultGraphNTriples');

  final witness = findDatasetIsomorphism(catalog, trig.decode(trigWire));
  print(
    'Blank-node isomorphic after TriG round-trip: '
    '${witness != null} (mapped ${witness?.length})',
  );

  // 4. Validate consistency, materialize RDFS + XSD inferences, and test
  // entailment over RDF 1.2 triple terms.
  final batch = turtle.decode('''
@prefix : <https://example.org/schema#> .
@prefix rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#> .
@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .
@prefix xsd: <http://www.w3.org/2001/XMLSchema#> .

:author rdfs:domain :Agent .
:PublishedWork rdfs:subClassOf :CreativeWork .
:pages rdfs:range xsd:positiveInteger .

_:alice :author :book1 .
:book1 a :PublishedWork ;
       :pages "0320"^^xsd:integer .
:claim1 rdf:reifies <<( _:alice :author :book1 )>> .
''');

  final reasoner = RdfReasoner.rdfsWithXsd();
  final consistency = reasoner.checkConsistency(batch);
  print('Batch consistent: ${consistency.isConsistent}');

  final delta = reasoner.materialize(batch);
  batch.addAll(delta); // Preserves _:alice BlankNode identity.
  print('Materialized ${delta.length} inferred triples into batch.');

  final expectedConclusion = turtle.decode('''
@prefix : <https://example.org/schema#> .
@prefix rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#> .
@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .
@prefix xsd: <http://www.w3.org/2001/XMLSchema#> .

_:who a :Agent ; :author :book1 .
:book1 a :CreativeWork ; :pages "320"^^xsd:positiveInteger .
:claim1 a rdfs:Resource ; rdf:reifies _:prop .
_:prop a rdfs:Proposition .
''');
  print('Entails conclusion: ${reasoner.entails(batch, expectedConclusion)}');
}
