# `package:rdf_dart`

W3C Resource Description Framework (RDF) 1.2 in-memory abstract data model, `rdf:` / `rdfs:` / `xsd:` vocabulary catalogs, synchronous indexed `Graph` and `Dataset` collections, tree-shakeable W3C N-Triples and N-Quads codecs, and standalone blank-node isomorphism across Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Features

* **Compile-Time-Safe Sealed Term Hierarchy:** Enforces strict W3C RDF 1.2 statement positions (`RdfSubject` = `IriTerm | BlankNode`; `RdfTerm` = `IriTerm | BlankNode | Literal | TripleTerm`) with exhaustive Dart 3 pattern matching and stack-safe iterative `TripleTerm` traversal (`15,000+` levels).
* **RDF 1.2 Directional Language Strings & XSD Value Bridge:** Validates UTF-16 scalar strings on `Literal`, RFC 5646 §2.1 & §2.2.9 well-formed BCP 47 tags on `LanguageTag` (with normative RDF 1.2 ASCII case-insensitive equality), lowercase `BaseDirection` (`ltr` | `rtl`), and datatype-checked conversion via re-exported `package:xsd` (`[XsdDatatypes]`) and `package:iri` (`[Iri]`).
* **Tree-Shakeable W3C N-Triples & N-Quads Codecs (`ntriples.dart`, `nquads.dart`):** Standard `dart:convert` `Codec<Graph, String>` and `Codec<Dataset, String>` entry points emitting W3C Canonical N-Triples and Canonical N-Quads (`c14n`) by default with collision-safe `BlankNode.debugLabel` preservation, `utf8.decoder.fuse(...)` stream conversion, `decodeInto` / `encodeTo` zero-copy helpers, and `line:column` + `//***@`-redacted parse diagnostics.
* **Lazy Pattern Indexing & Quad-Consistent Datasets:** `InMemoryGraph` pairs an eager `SPO` index with lazily materialized `POS` and `OSP` secondary indexes across all 8 `(subject?, predicate?, object?)` triple patterns, `O(1)` `isGround` and `RdfVersionProfile` (`minimumProfile`) tracking, 3-state `GraphTarget` quad selectors, auto-pruned empty named graphs, and live `UnmodifiableGraphView` / `UnmodifiableDatasetView` wrappers.
* **Tree-Shakeable Blank-Node Isomorphism (`package:rdf_dart/isomorphism.dart`):** Standalone W3C RDF 1.2 §3.7 Graph and §4.1 Dataset blank-node isomorphism (`areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, `findDatasetIsomorphism`) using 1-WL color refinement, connected-component bucket pairing, and `maxBacktrackSteps` complexity protection.

## Quick Start

```dart
import 'dart:convert';

import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/nquads.dart';
import 'package:rdf_dart/ntriples.dart';
import 'package:rdf_dart/rdf_dart.dart';

Future<void> main() async {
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
      author,
      Rdf.reifies,
      TripleTerm.from(book, Rdfs.label, Literal.langString('RDF 1.2', 'en')),
    ),
  ]);

  // Serialize to W3C Canonical N-Quads (`c14n`) and stream back over UTF-8:
  final wireText = nquads.encode(dataset);
  final byteStream = Stream<List<int>>.value(utf8.encode(wireText));
  final decoded = await byteStream
      .transform(utf8.decoder.fuse(nquads.decoder))
      .single;

  // Load an N-Triples shard directly into an existing named graph:
  final shardGraph = decoded.namedGraph(
    IriTerm.parse('https://example.org/graphs/shard1'),
  );
  ntriples.decoder.decodeInto(
    '<https://example.org/books/rdf12> <http://www.w3.org/2000/01/rdf-schema#comment> "Loaded directly" .\n',
    shardGraph,
  );

  print(areGraphsIsomorphic(dataset.defaultGraph, decoded.defaultGraph)); // true
}
```

## Serialization vs. Debug `toString()` vs. Equivalence

| Capability | API | Purpose |
| :--- | :--- | :--- |
| **Debug Formatting** | `term.toString()`, `triple.toString()`, `quad.toString()` | Trojan-Source-escaped human diagnostics (`Bidi_Control` escaped, isolate-global `_:b42_label` IDs) |
| **Canonical Wire Serialization (`c14n`)** | `ntriples.encode(graph)` / `nquads.encode(dataset)` | W3C Canonical N-Triples / N-Quads per-line formatting (`\n`, single spaces, lowercase `@lang`, minimal escapes, collision-safe `_:label`) |
| **Exact Set Equality** | `g1.containsSameTriples(g2)` / `d1.containsSameQuads(d2)` | `O(N)` set comparison requiring identical `BlankNode` object references |
| **RDF 1.2 Isomorphism** | `areGraphsIsomorphic(g1, g2)` / `areDatasetsIsomorphic(d1, d2)` | Structural blank-node equivalence across separately decoded graphs or datasets (distinct from future SHA-256 `RDF-C 1.0` dataset canonicalization) |

## Tree-Shaking & JavaScript (`dart2js` / V8) Memory Notes

* **Entry-Point Isolation:**
  * `package:rdf_dart/rdf_dart.dart` retains zero code from `ntriples.dart`, `nquads.dart`, `isomorphism.dart`, or unreferenced `XsdDatatypes` codecs.
  * `package:rdf_dart/ntriples.dart` retains zero code from `Dataset`, `nquads.dart`, or `isomorphism.dart`.
* **V8 `SlicedString` Protection:** `NTriplesDecoder` and `NQuadsDecoder` automatically intern repeated predicate, datatype, and graph-name IRIs and language tags and detach substrings sliced from large buffers on `dart2js`. When calling low-level `IriTerm.parse` or `Literal` constructors directly over multi-megabyte buffers on JS, pass detached strings if retaining terms long-term.
