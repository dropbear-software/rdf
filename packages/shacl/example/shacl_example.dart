/// Demonstrates compiling a W3C SHACL 1.2 shapes graph with RDF 1.2 reifier
/// constraints, dynamic constraint parameters, and derived properties.
library;

import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:shacl/shacl.dart';

void main() {
  const shapesTurtle = r'''
@prefix ex:     <https://example.org/> .
@prefix rdf:    <http://www.w3.org/1999/02/22-rdf-syntax-ns#> .
@prefix sh:     <http://www.w3.org/ns/shacl#> .
@prefix shnex:  <http://www.w3.org/ns/shacl-node-expr#> .
@prefix sparql: <http://www.w3.org/ns/sparql#> .
@prefix xsd:    <http://www.w3.org/2001/XMLSchema#> .

# Require sensor reading provenance annotations to have confidence >= 0.5.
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
    sh:path ex:minSafeReading ;
    sh:datatype xsd:decimal ;
  ] ;
  sh:property [
    sh:path ex:reading ;
    sh:datatype xsd:decimal ;
    sh:minCount 1 ;
    # Compute the minimum allowed reading per observation, defaulting to 0.0.
    sh:minInclusive [
      sparql:coalesce (
        [ shnex:pathValues ex:minSafeReading ]
        0.0
      )
    ] ;
    sh:reifierShape ex:ProvenanceReifierShape ;
    sh:reificationRequired true ;
  ] ;
  # Derive Fahrenheit readings from asserted Celsius readings (`C * 1.8 + 32`).
  sh:property [
    sh:path ex:readingFahrenheit ;
    sh:values [
      shnex:nodes [ shnex:pathValues ex:reading ] ;
      shnex:flatMap [
        sparql:plus (
          [ sparql:multiply ( [ shnex:var "focusNode" ] 1.8 ) ]
          32.0
        )
      ] ;
    ] ;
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
  ex:minSafeReading 15.0 ;
  ex:reading 20.0 {| ex:confidence 0.95 |} ;
  ex:tag "sensor-a1" .

ex:obs2
  a ex:Observation ;
  ex:minSafeReading 25.0 ;
  ex:reading 19.2 {| ex:confidence 0.20 |} ;
  ex:tag "BAD_TAG" .
''';

  final shapesGraph = turtle.decode(shapesTurtle);
  final dataGraph = turtle.decode(dataTurtle);

  // Compile the shapes graph once into an immutable, reusable validator.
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

  // Query derived property values computed via `sh:values`.
  final exObs1 = IriTerm.parse('https://example.org/obs1');
  final exReadingF = IriTerm.parse('https://example.org/readingFahrenheit');
  final fahrenheit = compiled.propertyValues(dataGraph, exObs1, exReadingF);
  print('\nDerived ex:readingFahrenheit for ex:obs1: $fahrenheit');

  // Evaluate an ad hoc node expression against the data graph.
  final exprGraph = turtle.decode('''
@prefix ex:     <https://example.org/> .
@prefix shnex:  <http://www.w3.org/ns/shacl-node-expr#> .
@prefix sparql: <http://www.w3.org/ns/sparql#> .

_:q sparql:ucase ( [ shnex:pathValues ex:tag ] ) .
''');
  final queryRoot = exprGraph.match(predicate: SparqlExpr.ucase).single.subject;
  final upperTags = ShapesGraph.evaluateNodeExpression(
    dataGraph,
    queryRoot,
    expressionGraph: exprGraph,
    shapesGraph: compiled,
    focusNode: exObs1,
  );
  print('Standalone sparql:ucase(ex:tag) for ex:obs1: $upperTags');

  // Serialize the validation report back to an RDF graph.
  final Graph reportGraph = report.toGraph();
  print('\nSerialized sh:ValidationReport Turtle:\n');
  print(turtle.encode(reportGraph));
}
