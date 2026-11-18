import 'package:rdf_dart/isomorphism.dart';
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

  // 2. Inspect minimum W3C RDF version profile and query across GraphTargets.
  print('Dataset quads: ${catalog.length}');
  print('Minimum RDF profile: ${catalog.minimumProfile.label}');

  for (final quad in catalog.matchQuads(
    subject: book,
    graph: GraphTarget.named(sourceGraph),
  )) {
    print('Catalog quad: $quad');
  }

  // 3. Expose a zero-copy read-only view and verify RDF Merge + isomorphism.
  final readOnlyCatalog = catalog.asUnmodifiable();
  final mergedCopy = Dataset()..mergeFromDataset(readOnlyCatalog);

  print('Same BlankNode instances: ${catalog.containsSameQuads(mergedCopy)}');
  final witness = findDatasetIsomorphism(catalog, mergedCopy);
  print(
    'Blank-node isomorphic: ${witness != null} (mapped ${witness?.length})',
  );
}
