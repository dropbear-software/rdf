import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:shacl/shacl.dart';

void main() {
  const shapesTurtle = r'''
@prefix ex: <https://example.org/> .
@prefix rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#> .
@prefix sh: <http://www.w3.org/ns/shacl#> .
@prefix xsd: <http://www.w3.org/2001/XMLSchema#> .

ex:ProvenanceReifierShape
  a sh:NodeShape ;
  sh:property [
    sh:path ex:confidence ;
    sh:datatype xsd:decimal ;
    sh:minInclusive 0.5 ;
  ] .

ex:Observation
  a sh:ShapeClass ;
  sh:closed sh:ByTypes ;
  sh:property [
    sh:path ex:reading ;
    sh:datatype xsd:decimal ;
    sh:minCount 1 ;
    sh:reifierShape ex:ProvenanceReifierShape ;
    sh:reificationRequired true ;
  ] ;
  sh:property [
    sh:path ex:tag ;
    sh:pattern "^[a-z0-9-]+$" {|
      sh:severity sh:Warning ;
      sh:message "Observation tag should be lowercase alphanumeric."@en ;
    |} ;
  ] .
''';

  const dataTurtle = '''
@prefix ex: <https://example.org/> .
@prefix xsd: <http://www.w3.org/2001/XMLSchema#> .

ex:obs1
  a ex:Observation ;
  ex:reading 21.5 {| ex:confidence 0.95 |} ;
  ex:tag "sensor-a1" .

ex:obs2
  a ex:Observation ;
  ex:reading 19.2 {| ex:confidence 0.20 |} ;
  ex:tag "BAD_TAG" .
''';

  final shapesGraph = turtle.decode(shapesTurtle);
  final dataGraph = turtle.decode(dataTurtle);

  // Compile once into an immutable, zero-retained-graph ShapesGraph.
  final compiled = ShapesGraph.compile(shapesGraph);

  final report = compiled.validate(
    dataGraph,
    options: const ValidationOptions(
      includeShapeAssignments: true,
      includeShapesGraphWellFormed: true,
    ),
  );

  print('Conforms: ${report.conforms}');
  print('Target assignments: ${report.nodeAssignmentCount}');
  print('Violation/warning count: ${report.results.length}');
  for (final result in report.results) {
    print('  - ${result.diagnosticSummary()}');
  }

  // Materialize interoperable W3C sh:ValidationReport RDF graph.
  final Graph reportGraph = report.toGraph();
  print('\nSerialized sh:ValidationReport Turtle:\n');
  print(turtle.encode(reportGraph));
}
