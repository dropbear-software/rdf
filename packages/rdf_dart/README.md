# `package:rdf_dart`

W3C Resource Description Framework (RDF) 1.2 in-memory abstract data model, `rdf:` / `rdfs:` / `xsd:` vocabulary catalogs, synchronous indexed `Graph` and `Dataset` collections, and standalone blank-node isomorphism across Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Features

* **Compile-Time-Safe Sealed Term Hierarchy:** Enforces strict W3C RDF 1.2 statement positions (`RdfSubject` = `IriTerm | BlankNode`; `RdfTerm` = `IriTerm | BlankNode | Literal | TripleTerm`) with exhaustive Dart 3 pattern matching and stack-safe iterative `TripleTerm` traversal (`10,000+` levels).
* **RDF 1.2 Directional Language Strings & XSD Value Bridge:** Validates UTF-16 scalar strings on `Literal`, RFC 5646 §2.1 & §2.2.9 well-formed BCP 47 tags on `LanguageTag` (with normative RDF 1.2 ASCII case-insensitive equality), lowercase `BaseDirection` (`ltr` | `rtl`), and datatype-checked conversion via re-exported `package:xsd` (`[XsdDatatypes]`) and `package:iri` (`[Iri]`).
* **Lazy Pattern Indexing & Quad-Consistent Datasets:** `InMemoryGraph` pairs an eager `SPO` index with lazily materialized `POS` and `OSP` secondary indexes across all 8 `(subject?, predicate?, object?)` triple patterns, `O(1)` `isGround` and `RdfVersionProfile` (`minimumProfile`) tracking, 3-state `GraphTarget` quad selectors, auto-pruned empty named graphs, and live `UnmodifiableGraphView` / `UnmodifiableDatasetView` wrappers.
* **Tree-Shakeable Blank-Node Isomorphism (`package:rdf_dart/isomorphism.dart`):** Standalone W3C RDF 1.2 §3.7 Graph and §4.1 Dataset blank-node isomorphism (`areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, `findDatasetIsomorphism`) using 1-WL color refinement, connected-component bucket pairing, and `maxBacktrackSteps` complexity protection.

## Quick Start

```dart
import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/rdf_dart.dart';

void main() {
  final book = IriTerm.parse('https://example.org/books/rdf12');
  final author = BlankNode('author');

  final dataset = Dataset([
    Quad.fromTerms(book, Rdf.type, Rdfs.resource),
    Quad.fromTerms(
      book,
      Rdfs.label,
      Literal.langString('تصميم مواقع الويب', 'ar', BaseDirection.rtl),
    ),
    Quad.fromTerms(
      book,
      IriTerm.parse('https://example.org/vocab#price'),
      Literal.decimal(XsdDecimal.parse('39.95')),
    ),
    Quad.fromTerms(
      author,
      Rdf.reifies,
      TripleTerm.from(book, Rdfs.label, Literal.langString('RDF 1.2', 'en')),
    ),
  ]);

  print(dataset.minimumProfile.label); // 1.2
  print(dataset.matchQuads(subject: book).length); // 3

  final cloned = Dataset()..mergeFromDataset(dataset);
  print(dataset.containsSameQuads(cloned)); // false (freshened BlankNodes)
  print(areDatasetsIsomorphic(dataset, cloned)); // true
}
```

## Three-Level `Graph` and `Dataset` Equality Guide

| Check | API | Complexity | Blank-Node Semantics |
| :--- | :--- | :--- | :--- |
| **Instance Identity** | `g1 == g2` / `d1 == d2` | `O(1)` | `identical(g1, g2)` (safe as `Set` / `Map` keys across mutations) |
| **Exact Set Equality** | `g1.containsSameTriples(g2)` / `d1.containsSameQuads(d2)` | `O(N)` | Requires the exact same `BlankNode` object references |
| **RDF 1.2 Isomorphism** | `areGraphsIsomorphic(g1, g2)` / `areDatasetsIsomorphic(d1, d2)` | `O(N)` ground fast-path; bounded `maxBacktrackSteps` | Finds a 1-to-1 bijection `Map<BlankNode, BlankNode>` across distinct `BlankNode` instances |

## Tree-Shaking & JavaScript (`dart2js` / V8) Memory Notes

* **Tree-Shaking:** Importing `package:rdf_dart/rdf_dart.dart` (including referencing `Xsd.*` `IriTerm` constants) retains zero code from `package:rdf_dart/isomorphism.dart` and zero unreferenced `XsdDatatypes` codecs.
* **V8 `SlicedString` Retention:** When slicing `IriTerm`, `LanguageTag`, or `Literal` strings out of multi-megabyte source document buffers on JavaScript V8 (`dart2js`), pass detached strings or intern parsed terms if storing them in long-lived `Graph` or `Dataset` collections beyond the source buffer's lifetime.
