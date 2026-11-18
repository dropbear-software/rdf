import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/nquads.dart';
import 'package:rdf_dart/ntriples.dart';
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final ex = Iri.parse('https://example.org/vocab#');
  final book = IriTerm(ex.resolveString('/books/rdf-12'));
  final pricePred = IriTerm(ex.resolveString('price'));
  final sourceGraph = IriTerm(ex.resolveString('/graphs/catalog'));
  final assertionNode = BlankNode('assertion');

  // 1. Build a quad-consistent RDF 1.2 Dataset with directional strings,
  // canonical XSD values, and quoted TripleTerm provenance.
  final catalog = Dataset([
    Quad.fromTerms(book, Rdf.type, Rdfs.resource, sourceGraph),
    Quad.fromTerms(
      book,
      Rdfs.label,
      Literal.langString('تصميم الويب الدلالي', 'ar', BaseDirection.rtl),
      sourceGraph,
    ),
    Quad.fromTerms(
      book,
      pricePred,
      Literal.decimal(XsdDecimal.parse('49.50')),
      sourceGraph,
    ),
    Quad.fromTerms(
      assertionNode,
      Rdf.reifies,
      TripleTerm.from(
        book,
        pricePred,
        Literal.decimal(XsdDecimal.parse('49.50')),
      ),
    ),
  ]);

  // 2. Serialize to W3C Canonical N-Quads and N-Triples, then round-trip back.
  final canonicalNQuads = nquads.encode(catalog);
  print(
    'Canonical N-Quads (${catalog.minimumProfile.label}):\n$canonicalNQuads',
  );

  final defaultGraphNTriples = ntriples.encode(catalog.defaultGraph);
  print('Default graph N-Triples:\n$defaultGraphNTriples');

  final decodedCatalog = nquads.decode(canonicalNQuads);
  print(
    'Same BlankNode instances: ${catalog.containsSameQuads(decodedCatalog)}',
  );
  final witness = findDatasetIsomorphism(catalog, decodedCatalog);
  print(
    'Blank-node isomorphic after round-trip: '
    '${witness != null} (mapped ${witness?.length})',
  );
}
