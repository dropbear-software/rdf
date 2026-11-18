import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/nquads.dart';
import 'package:rdf_dart/ntriples.dart';
import 'package:rdf_dart/rdf_dart.dart';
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
}
