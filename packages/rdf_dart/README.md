# `package:rdf_dart`

W3C Resource Description Framework (RDF) 1.2 in-memory abstract data model, `rdf:` / `rdfs:` / `xsd:` vocabulary catalogs, synchronous indexed `Graph` and `Dataset` collections, tree-shakeable W3C N-Triples, N-Quads, Turtle, and TriG codecs, and standalone blank-node isomorphism across Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Features

* **Compile-Time-Safe Sealed Term Hierarchy:** Enforces strict W3C RDF 1.2 statement positions (`RdfSubject` = `IriTerm | BlankNode`; `RdfTerm` = `IriTerm | BlankNode | Literal | TripleTerm`) with exhaustive Dart 3 pattern matching and stack-safe iterative `TripleTerm` traversal (`15,000+` levels).
* **RDF 1.2 Directional Language Strings & XSD Value Bridge:** Validates UTF-16 scalar strings on `Literal`, RFC 5646 §2.1 & §2.2.9 well-formed BCP 47 tags on `LanguageTag` (with normative RDF 1.2 ASCII case-insensitive equality), lowercase `BaseDirection` (`ltr` | `rtl`), and datatype-checked conversion via re-exported `package:xsd` (`[XsdDatatypes]`) and `package:iri` (`[Iri]`).
* **Tree-Shakeable W3C Turtle & TriG Codecs (`turtle.dart`, `trig.dart`):** Full W3C RDF 1.1 and 1.2 ingestion (`@prefix`/`PREFIX`, chained `@base`/`BASE`, `{Iri? baseIri}` overrides via `Iri.parse` / `Iri.fromUri`, `@version`/`VERSION`, `[ ... ]`, `( ... )`, `<<( ... )>>`, `<< ... >>`, `{| ... |}`, and TriG `{ ... }` / `GRAPH` blocks) backed by an `O(1)` call-stack heap-stack parser, `maxNestingDepth` / `maxInputLength` / `maxDecodedIriLength` resource quotas, whole-document buffered `utf8.decoder.fuse(...)` stream conversion, and whole-collection encoders.
* **Tree-Shakeable W3C N-Triples & N-Quads Codecs (`ntriples.dart`, `nquads.dart`):** Stateless line-streaming `Codec<Graph, String>` and `Codec<Dataset, String>` entry points emitting W3C Canonical N-Triples and Canonical N-Quads (`c14n`) by default with collision-safe `BlankNode.debugLabel` preservation, `decodeInto` / `encodeTo` zero-copy helpers, and `line:column` + `//***@`-redacted parse diagnostics.
* **Lazy Pattern Indexing & Quad-Consistent Datasets:** `InMemoryGraph` pairs an eager `SPO` index with lazily materialized `POS` and `OSP` secondary indexes across all 8 `(subject?, predicate?, object?)` triple patterns, `O(1)` `isGround` and `RdfVersionProfile` (`minimumProfile`) tracking, 3-state `GraphTarget` quad selectors, auto-pruned empty named graphs, and live `UnmodifiableGraphView` / `UnmodifiableDatasetView` wrappers.
* **Tree-Shakeable Blank-Node Isomorphism (`package:rdf_dart/isomorphism.dart`):** Standalone W3C RDF 1.2 §3.7 Graph and §4.1 Dataset blank-node isomorphism (`areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, `findDatasetIsomorphism`) using 1-WL color refinement, connected-component bucket pairing, and `maxBacktrackSteps` complexity protection.

## Quick Start

```dart
import 'dart:convert';

import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/nquads.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/trig.dart';
import 'package:rdf_dart/turtle.dart';

Future<void> main() async {
  const ontologyTtl = '''
@prefix : <#> .
@prefix owl: <http://www.w3.org/2002/07/owl#> .
@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .

<> a owl:Ontology ;
   rdfs:label "تصميم مواقع الويب"@ar--rtl .
:Book a owl:Class ;
   :formats ( :Hardcover :Ebook ) ~ :fmtClaim {| :source "catalog" |} .
''';

  final base = Iri.fromUri(Uri.parse('https://example.org/ontology.ttl'));
  final graph = turtle.decode(ontologyTtl, baseIri: base);

  // Merge into a Dataset and stream TriG over UTF-8:
  final dataset = Dataset()..defaultGraph.addAll(graph.triples);
  final trigBytes = utf8.encode(trig.encode(dataset));
  final decoded = await Stream<List<int>>.value(trigBytes)
      .transform(utf8.decoder.fuse(trig.decoder))
      .single;

  // Canonical wire dump when deterministic line-oriented output is needed:
  final wireNQuads = nquads.encode(decoded);
  print(wireNQuads.isNotEmpty); // true
  print(areDatasetsIsomorphic(dataset, decoded)); // true
}
```

## Serialization vs. Debug `toString()` vs. Equivalence

| Capability | API | Purpose |
| :--- | :--- | :--- |
| **Debug Formatting** | `term.toString()`, `triple.toString()`, `quad.toString()` | Trojan-Source-escaped human diagnostics (`Bidi_Control` escaped, isolate-global `_:b42_label` IDs) |
| **Turtle / TriG Serialization (`0.3.0`)** | `turtle.encode(graph)` / `trig.encode(dataset)` | Valid W3C RDF 1.2 Turtle statements and TriG `<g> { ... }` / `_:b0 { ... }` graph blocks under a single collision-safe blank-node scope (minimal flat layout in `0.3.0`; `@prefix` compaction and structural folding deferred) |
| **Canonical Wire Serialization (`c14n`)** | `ntriples.encode(graph)` / `nquads.encode(dataset)` | W3C Canonical N-Triples / N-Quads per-line formatting (`\n`, single spaces, lowercase `@lang`, minimal escapes, collision-safe `_:label`) |
| **Exact Set Equality** | `g1.containsSameTriples(g2)` / `d1.containsSameQuads(d2)` | `O(N)` set comparison requiring identical `BlankNode` object references |
| **RDF 1.2 Isomorphism** | `areGraphsIsomorphic(g1, g2)` / `areDatasetsIsomorphic(d1, d2)` | Structural blank-node equivalence across separately decoded graphs or datasets (distinct from future SHA-256 `RDF-C 1.0` dataset canonicalization) |

## Tree-Shaking, Streaming & Resource Quotas

* **Entry-Point Isolation:**
  * `package:rdf_dart/rdf_dart.dart` retains zero code from `ntriples.dart`, `nquads.dart`, `turtle.dart`, `trig.dart`, `isomorphism.dart`, or unreferenced `XsdDatatypes` codecs.
  * `package:rdf_dart/turtle.dart` and `package:rdf_dart/ntriples.dart` retain zero code from `Dataset`, `trig.dart`, `nquads.dart`, or `isomorphism.dart`.
* **Buffered vs. Line-Streaming Codecs:** `NTriplesDecoder` and `NQuadsDecoder` stream line-by-line (`maxLineLength`), whereas `TurtleDecoder` and `TrigDecoder` buffer UTF-16 chunks up to `maxInputLength` (`134,217,728` code units default) before parsing while enforcing `maxNestingDepth` (`16,384` default) and `maxDecodedIriLength` (`32,768` code units default).
* **V8 `SlicedString` Protection:** All four decoders intern repeated predicate, datatype, and graph-name IRIs and language tags and detach substrings sliced from large buffers on `dart2js`. When calling low-level `IriTerm.parse` or `Literal` constructors directly over multi-megabyte buffers on JS, pass detached strings if retaining terms long-term.
