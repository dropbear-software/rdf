# shacl

Pure-Dart [W3C Shapes Constraint Language (SHACL) 1.2 Core](https://www.w3.org/TR/shacl12-core/) (`17 December 2026` Working Draft) validation engine for RDF 1.1 and RDF 1.2 graphs across the Native Dart VM (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).

Passes **`174 / 174`** official W3C `sht:Core` conformance tests (`163` `sht:approved` + `11` `sht:proposed`) identically across all three Dart runtimes with **zero third-party runtime dependencies** (`package:iri`, `package:xsd`, and `package:rdf_dart`).

## Features

* **Complete W3C SHACL 1.2 Core Coverage:**
  * All **`39` Core constraint components** (all `29` SHACL 1.0 Core components plus all `10` SHACL 1.2 Core additions: `sh:singleLine`, `sh:memberShape`, `sh:minListLength`, `sh:maxListLength`, `sh:uniqueMembers`, `sh:subsetOf`, `sh:someValue`, `sh:reifierShape` / `sh:reificationRequired`, `sh:rootClass`, and `sh:uniqueValuesFor`, plus `sh:closed sh:ByTypes`, path-valued property-pair constraints, and union lists on `sh:class` / `sh:datatype` / `sh:nodeKind` / `sh:rootClass`);
  * All **`7` target mechanisms** (`sh:targetNode` including constant `evalExpr`, `sh:targetClass`, implicit class targets including `sh:ShapeClass`, `sh:targetSubjectsOf`, `sh:targetObjectsOf`, `sh:targetWhere`, and data-graph `sh:shape`);
  * All **`7` property-path operators** (`PredicatePath`, `SequencePath`, `AlternativePath`, `InversePath`, `ZeroOrMorePath`, `OneOrMorePath`, `ZeroOrOnePath`);
  * **RDF 1.2 reification support:** `sh:TripleTerm` node kind, `sh:reifierShape` + `sh:reificationRequired`, and reifier-level `sh:severity` (`sh:Violation`, `sh:Warning`, `sh:Info`, `sh:Debug`, `sh:Trace`, and custom IRIs), `sh:message`, and `sh:deactivated` overrides;
  * **`sh:condition`**, **`sh:values`** & **`sh:defaultValue`**, **`sh:conformanceDisallows`**, **`subClassOfInShapesGraph`**, **`includeShapeAssignments`** (`sh:nodeAssignmentCount` / `sh:ShapeAssignment`), and demand-driven **Core §6.12 shapes-graph well-formedness checking**.
* **Two-Barrel Tree-Shaking Layout:**
  * `package:shacl/shacl.dart` compiles and validates decoded `Graph`s without linking RDF text codecs (`TurtleDecoder`, `NTriplesDecoder`), `RdfReasoner`, HTTP clients, or non-SPARQL Gregorian/mixed-duration XSD comparators under `dart compile js -O1`.
  * `package:shacl/entailment.dart` provides opt-in non-mutating W3C Simple, RDF, and RDFS entailment (`RdfEntailmentStrategy` and `ShaclEntailmentRegimes`) backed by `package:rdf_dart/reasoner.dart`.
* **Offline-by-Default Graph Assembly & Zero-Retained-Graph Compilation:**
  * `assembleShapesGraph` and `assembleShapesGraphAsync` resolve Core §6.1 `^owl:versionIRI?/owl:imports` closures, OWL 2 §3.4 `owl:incompatibleWith` / version clashes, and opt-in `sh:shapesGraph` links via fail-closed `InMemoryShapesGraphLoader` or custom `Graph` loaders while preserving root `BlankNode` identity.
  * `ShapesGraph.compile` is purely synchronous and pre-extracts all schema structures so compiled `ShapesGraph` instances retain **zero** live references to input `Graph`s.
* **`O(1)`-Stack Execution, Quotas, Linear-Time Thompson NFA Regexes & Scrubbed Diagnostics:**
  * Executes compilation, `SHACL-list` traversal, property paths, and 3-valued shape validation on explicit heap stacks (`>= 2,000`-depth shapes and lists run without `StackOverflowError` on VM, JS, and Wasm).
  * Evaluates backreference-free W3C XPath 3.1 `sh:pattern` regular expressions on a pure-Dart Thompson NFA simulator in `O(|states| * |input|)` worst-case time (preventing synchronous ReDoS backtracking) and enforces configurable `ShaclQuotas`.
  * Scrubs all `ShaclException`, `ShaclWarning`, `ShaclEvaluationFrame`, and `toString()` / `diagnosticSummary()` outputs per Core §6.15 (redacting literal values, masking `//userinfo@`, stripping `?query` while preserving `#LocalName` fragments on overlong IRIs, escaping `Bidi_Control`, and capping composite excerpts to `<= 256` UTF-16 code units).

## Quickstart

```dart
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:shacl/shacl.dart';

void main() {
  final shapesGraph = turtle.decode('''
    @prefix ex: <https://example.org/> .
    @prefix sh: <http://www.w3.org/ns/shacl#> .
    @prefix xsd: <http://www.w3.org/2001/XMLSchema#> .

    ex:User
      a sh:ShapeClass ;
      sh:closed sh:ByTypes ;
      sh:property [
        sh:path ex:email ;
        sh:datatype xsd:string ;
        sh:minCount 1 ;
        sh:pattern "^[^@]+@[^@]+\\\\.[^@]+\$" ;
      ] .
  ''');

  final dataGraph = turtle.decode('''
    @prefix ex: <https://example.org/> .

    ex:u1 a ex:User ;
      ex:email "not-an-email" .
  ''');

  final compiled = ShapesGraph.compile(shapesGraph);
  final report = compiled.validate(dataGraph);

  print(report.conforms); // false
  print(report.results.single.diagnosticSummary());
  final Graph reportGraph = report.toGraph();
  print(turtle.encode(reportGraph));
}
```

## Opt-In RDFS / RDF Entailment (`package:shacl/entailment.dart`)

```dart
import 'package:rdf_dart/rdf_dart.dart';
import 'package:shacl/entailment.dart';
import 'package:shacl/shacl.dart';

ValidationReport validateWithRdfs(ShapesGraph compiled, Graph dataGraph) =>
    compiled.validate(
      dataGraph,
      options: const ValidationOptions(
        entailmentStrategy: RdfEntailmentStrategy.standard(),
      ),
    );
```

* `RdfEntailmentStrategy.standard()` uses strict W3C RDF/RDFS datatype recognition (`{xsd:string, rdf:langString, rdf:dirLangString}` plus optional `extraDatatypes`) so ill-typed numeric or temporal literals reach `sh:DatatypeConstraintComponent` without aborting RDFS saturation.
* `RdfEntailmentStrategy.withFullDatatypes()` recognizes all `42` built-in RDF 1.2 / XSD 1.1 datatypes during saturation and translates semantic inconsistencies into literal-redacted `ShaclEvaluationFailureException`s.
* Pass `ValidationOptions(subClassOfInShapesGraph: true)` when class hierarchies (`rdfs:subClassOf`) reside in `shapesGraph` rather than `dataGraph`, or `ValidationOptions(conformanceDisallows: ShaclSeverity.violationsOnly)` for SHACL 1.0-style `sh:Violation`-only conformance.

## Forward-Compatible `0.2.0+` Extension Seams

`package:shacl` `0.1.0` seals only closed Core grammars (`Shape` and 7-operator `ShaclPath`), leaves `ShaclConstraint`, `ShaclTarget`, and `ShaclNodeExpression` unsealed for `0.2.0+` (`SHACL 1.2 Node Expressions`, `Dynamic SHACL`, `SHACL 1.2 Inference Rules`, and `SHACL 1.2 SPARQL-Related Features`), and fails closed with `ShaclUnsupportedProfileException` whenever an unenabled extension hook is active on a discovered shape while ignoring passive annotations and vocabulary metadata.
