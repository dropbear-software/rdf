# shacl

Pure-Dart [W3C Shapes Constraint Language (SHACL) 1.2 Core](https://www.w3.org/TR/shacl12-core/) (`17 December 2026` Working Draft) and [W3C SHACL 1.2 Node Expressions & Dynamic SHACL](https://www.w3.org/TR/shacl12-node-expr/) (`WD-shacl12-node-expr-20261116`, `16 November 2026` Working Draft) validation and expression engine for RDF 1.1 and RDF 1.2 graphs across the Native Dart VM (`vm:kernel`), JavaScript (`chrome:dart2js`), and WebAssembly (`chrome:dart2wasm`).

Passes **`458 / 458`** official W3C SHACL 1.2 conformance tests (**`174 / 174`** `sht:Core` + **`284 / 284`** `sht:NodeExpr`: `447` `sht:approved` + `11` `sht:proposed`) identically across all three Dart runtimes.

## Features

* **Complete W3C SHACL 1.2 Core Coverage (`39` Constraint Components):**
  * All **`39` Core constraint components** (`29` SHACL 1.0 Core components plus all `10` SHACL 1.2 Core additions: `sh:singleLine`, `sh:memberShape`, `sh:minListLength`, `sh:maxListLength`, `sh:uniqueMembers`, `sh:subsetOf`, `sh:someValue`, `sh:reifierShape` / `sh:reificationRequired`, `sh:rootClass`, and `sh:uniqueValuesFor`, plus `sh:closed sh:ByTypes`, path-valued property-pair constraints, and union lists on `sh:class` / `sh:datatype` / `sh:nodeKind` / `sh:rootClass`);
  * All **`7` target mechanisms** (`sh:targetNode` including dynamic `evalExpr`, `sh:targetClass`, implicit class targets including `sh:ShapeClass`, `sh:targetSubjectsOf`, `sh:targetObjectsOf`, `sh:targetWhere`, and data-graph `sh:shape`);
  * All **`7` property-path operators** and **RDF 1.2 reification support** (`sh:TripleTerm`, `sh:reifierShape` + `sh:reificationRequired`, and reifier-level `sh:severity`, `sh:message`, and static/dynamic `sh:deactivated` overrides).
* **Complete W3C SHACL 1.2 Node Expressions & Section 8 Dynamic SHACL:**
  * All **`105` built-in expression functions** (`3` constants `IriNodeExpression`, `LiteralNodeExpression`, `TripleTermNodeExpression` + `25` `shnex:*` functions including `shnex:flatMap`, `shnex:orderBy`, `shnex:pathValues`, `shnex:filterShape`, `shnex:nodesMatching`, `shnex:conformsToShape` + all **`77` `sparql:*` functions** across 3-valued special forms, arbitrary-precision `BigInt`/`XsdDecimal` arithmetic with `>= 34`-significant-digit half-to-even division, RDF 1.2 `TripleTerm` constructors/accessors, strings, linear-time PikeVM `sparql:replace`, date/time, and `md5`/`sha1`/`sha256`/`sha384`/`sha512`);
  * **Section 6 custom expression functions** (`sh:NamedParameterExpressionFunction` and `sh:ListParameterExpressionFunction` declared via `sh:bodyExpression`, supporting progressing recursion and 6-key cycle detection);
  * **Section 7 expression constraint components** (`sh:expression` with detached blank-node CBD `sh:sourceConstraint` deep-copy remapping via `ExpressionSourceConstraint`, and `sh:nodeByExpression` with `ShapeSourceConstraint`);
  * **Section 8 Dynamic SHACL** across all **`28` eligible Core constraint parameters** (`20` scalar + `8` list-accepting; disable via `CompileOptions(enableDynamicShacl: false)`);
  * **Derived-property & standalone expression APIs:** `compiled.propertyValues(dataGraph, focusNode, predicate)`, `compiled.compileExpression(...)`, `compiled.evaluateExpression(...)`, and `ShapesGraph.evaluateNodeExpression(...)`, plus `ValidationOptions(baseIri, now, random)` context hooks and `Shnex` / `SparqlExpr` vocabulary catalogs.
* **Web Dead-Code Elimination (`ShapesGraph.compileCore` & Two-Barrel Layout):**
  * `ShapesGraph.compileCore(shapesGraph)` compiles Core-only schemas while linking **`0` bytes** of `package:crypto`, `SparqlExpr`, `FullExpressionKernel`, or the PikeVM replacer under `dart compile js -O1`.
  * `package:shacl/shacl.dart` never links RDF text codecs (`TurtleDecoder`, `NTriplesDecoder`), `RdfReasoner`, HTTP clients, `Hmac`, or non-SPARQL Gregorian/mixed-duration XSD comparators; opt-in `package:shacl/entailment.dart` provides non-mutating Simple, RDF, and RDFS entailment (`RdfEntailmentStrategy`, `ShaclEntailmentRegimes`).
* **`O(1)`-Stack Execution, Quotas, Linear-Time Thompson NFA / PikeVM Regexes & Scrubbed Diagnostics:**
  * Executes compilation, `SHACL-list` traversal, mutual shape/target/`sh:deactivated`/`shnex:pathValues`/custom-function evaluation, and report serialization exclusively on heap-allocated stacks (`>= 2,000`-depth chains run without `StackOverflowError` on VM, JS, and Wasm).
  * Evaluates `sh:pattern` / `sparql:regex` on a zero-capture Thompson NFA and `sparql:replace` on a demand-sized PikeVM / `'q'`-mode KMP replacer in linear time, pre-charges `dart2js`-safe step quotas (`~/ 64` on scans and `1` step per materialized output UTF-16 code unit before buffer writes), meters `sh:expression` CBDs against `maxTotalShapesTriples` and `maxValidationResults`, and scrubs all `ShaclException`, `ShaclWarning`, `ShaclEvaluationFrame`, and `diagnosticSummary()` outputs per Core §6.15.

## Quickstart

```dart
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:shacl/shacl.dart';

void main() {
  final shapesGraph = turtle.decode(r'''
    @prefix ex:     <https://example.org/> .
    @prefix sh:     <http://www.w3.org/ns/shacl#> .
    @prefix shnex:  <http://www.w3.org/ns/shacl-node-expr#> .
    @prefix sparql: <http://www.w3.org/ns/sparql#> .
    @prefix xsd:    <http://www.w3.org/2001/XMLSchema#> .

    ex:Product
      a sh:ShapeClass ;
      sh:property [
        sh:path ex:price ;
        sh:datatype xsd:decimal ;
        sh:minInclusive [
          sparql:coalesce ( [ shnex:pathValues ex:floorPrice ] 0.0 )
        ] ;
      ] ;
      sh:property [
        sh:path ex:displayLabel ;
        sh:values [
          sparql:concat ( [ shnex:pathValues ex:sku ] ": " [ shnex:pathValues ex:title ] )
        ] ;
      ] .
  ''');

  final dataGraph = turtle.decode('''
    @prefix ex: <https://example.org/> .

    ex:p1 a ex:Product ;
      ex:sku "A-100" ;
      ex:title "Widget" ;
      ex:floorPrice 10.0 ;
      ex:price 7.50 .
  ''');

  final compiled = ShapesGraph.compile(shapesGraph);
  final report = compiled.validate(dataGraph);

  print(report.conforms); // false
  print(
    compiled.propertyValues(
      dataGraph,
      IriTerm.parse('https://example.org/p1'),
      IriTerm.parse('https://example.org/displayLabel'),
    ),
  ); // {"A-100: Widget"}
}
```

## Core-Only Web Tree-Shaking (`ShapesGraph.compileCore`) & Opt-In Entailment

* Call `ShapesGraph.compileCore(shapesGraph)` when targeting SHACL 1.2 Core without Node Expressions or Dynamic SHACL so `dart compile js` / `dart compile wasm` eliminates `package:crypto`, all `102` non-constant expression evaluators, and the capturing PikeVM replacer.
* Import `package:shacl/entailment.dart` and pass `ValidationOptions(entailmentStrategy: RdfEntailmentStrategy.standard())` (or `RdfEntailmentStrategy.withFullDatatypes()`) to enable non-mutating W3C Simple, RDF, and RDFS entailment.
* Pass `ValidationOptions(baseIri: ..., now: ..., random: ...)` to pin relative `sparql:iri`/`sparql:uri` resolution, `sparql:now`, and `sparql:rand`/`uuid`/`struuid` deterministically.
