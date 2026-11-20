# `package:rdf_dart`

W3C Resource Description Framework (RDF) 1.2 in-memory abstract data model, `rdf:` / `rdfs:` / `xsd:` vocabulary catalogs, synchronous indexed `Graph` and `Dataset` collections, tree-shakeable W3C N-Triples, N-Quads, Turtle, and TriG codecs, blank-node isomorphism, and Simple, `D`, RDF, and RDFS entailment reasoning across Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Features

* **Compile-Time-Safe Sealed Term Hierarchy:** Enforces strict W3C RDF 1.2 statement positions (`RdfSubject` = `IriTerm | BlankNode`; `RdfTerm` = `IriTerm | BlankNode | Literal | TripleTerm`) with exhaustive Dart 3 pattern matching and stack-safe iterative `TripleTerm` traversal (`15,000+` levels).
* **RDF 1.2 Directional Language Strings & XSD Value Bridge:** Validates UTF-16 scalar strings on `Literal`, RFC 5646 §2.1 & §2.2.9 well-formed BCP 47 tags on `LanguageTag` (with normative RDF 1.2 ASCII case-insensitive equality), lowercase `BaseDirection` (`ltr` | `rtl`), and datatype-checked conversion via re-exported `package:xsd` (`[XsdDatatypes]`) and `package:iri` (`[Iri]`).
* **Tree-Shakeable W3C Turtle & TriG Codecs (`turtle.dart`, `trig.dart`):** Full W3C RDF 1.1 and 1.2 ingestion (`@prefix`/`PREFIX`, chained `@base`/`BASE`, `{Iri? baseIri}` overrides via `Iri.parse` / `Iri.fromUri`, `@version`/`VERSION`, `[ ... ]`, `( ... )`, `<<( ... )>>`, `<< ... >>`, `{| ... |}`, and TriG `{ ... }` / `GRAPH` blocks) backed by an `O(1)` call-stack heap-stack parser, `maxNestingDepth` / `maxInputLength` / `maxDecodedIriLength` resource quotas, whole-document buffered `utf8.decoder.fuse(...)` stream conversion, and whole-collection encoders.
* **Tree-Shakeable W3C N-Triples & N-Quads Codecs (`ntriples.dart`, `nquads.dart`):** Stateless line-streaming `Codec<Graph, String>` and `Codec<Dataset, String>` entry points emitting W3C Canonical N-Triples and Canonical N-Quads (`c14n`) by default with collision-safe `BlankNode.debugLabel` preservation, `decodeInto` / `encodeTo` zero-copy helpers, and `line:column` + `//***@`-redacted parse diagnostics.
* **Lazy Pattern Indexing & Quad-Consistent Datasets:** `InMemoryGraph` pairs an eager `SPO` index with lazily materialized `POS` and `OSP` secondary indexes across all 8 `(subject?, predicate?, object?)` triple patterns, `O(1)` `isGround` and `RdfVersionProfile` (`minimumProfile`) tracking, 3-state `GraphTarget` quad selectors, auto-pruned empty named graphs, and live `UnmodifiableGraphView` / `UnmodifiableDatasetView` wrappers.
* **Tree-Shakeable Blank-Node Isomorphism (`package:rdf_dart/isomorphism.dart`):** Standalone W3C RDF 1.2 §3.7 Graph and §4.1 Dataset blank-node isomorphism (`areGraphsIsomorphic`, `findGraphIsomorphism`, `areDatasetsIsomorphic`, `findDatasetIsomorphism`) using 1-WL color refinement, connected-component bucket pairing, and `maxBacktrackSteps` complexity protection.
* **Tree-Shakeable Entailment & RDFS Reasoning (`package:rdf_dart/reasoner.dart`):** Standalone W3C RDF 1.1 and 1.2 `RdfReasoner` (`simple`, `d`, `rdf`, `rdfs`, `rdfsFull`) and `RdfDatatype` (`xsd`, `langString`, `dirLangString`, `json`, `byIri`) supporting consistency checking with structured conflict witnesses (`isConsistent`, `checkConsistency`), entailment testing (`entails`, including RDF 1.2 `TripleTerm`s and `rdf:JSON`), and delta-only legal-RDF materialization (`materialize`, `materializeInto`).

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
| **Semantic Entailment** | `reasoner.entails(premise, conclusion)` | W3C Simple, `D`, RDF, or RDFS model-theoretic consequence (many-to-one blank-node subgraph homomorphism and datatype value equivalence) |

## Reasoning & Entailment (`package:rdf_dart/reasoner.dart`)

Import `package:rdf_dart/reasoner.dart` to validate graph satisfiability, enrich pipeline graphs with inferred RDFS triples, or evaluate W3C entailment:

```dart
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart';
import 'package:rdf_dart/turtle.dart';

void main() {
  // Use `RdfReasoner.rdfsFull()` to validate all 42 built-in datatypes (39 XSD
  // datatypes + `rdf:langString` + `rdf:dirLangString` + `rdf:JSON`) in data
  // pipelines, or `RdfReasoner.rdfs()` for minimal W3C RDFS (`xsd:string`,
  // `rdf:langString`, `rdf:dirLangString` plus opt-in `datatypes` such as
  // `RdfDatatype.json`, tree-shaking unused codecs).
  final reasoner = RdfReasoner.rdfsFull();

  final graph = turtle.decode('''
@prefix : <https://example.org/> .
@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .
@prefix xsd: <http://www.w3.org/2001/XMLSchema#> .

:author rdfs:domain :Person .
:age rdfs:range xsd:byte .
_:p1 :author :book1 ; :age "042"^^xsd:integer .
''');

  // 1. Non-throwing consistency triage with structured conflict witnesses:
  final report = reasoner.checkConsistency(graph);
  if (!report.isConsistent) {
    for (final witness in report.witnesses) {
      print(witness.message);
    }
    return;
  }

  // 2. Delta-only materialization (`inferred \ graph`):
  // Attach via `graph.addAll(delta)` (or `reasoner.materializeInto(graph, graph)`)
  // to preserve `BlankNode` identity. Avoid `graph.mergeFrom(...)`, which
  // implements W3C RDF Merge by renaming blank nodes.
  final delta = reasoner.materialize(graph);
  graph.addAll(delta);

  // 3. Model-theoretic entailment (including RDF 1.2 TripleTerms):
  final query = turtle.decode('''
@prefix : <https://example.org/> .
@prefix xsd: <http://www.w3.org/2001/XMLSchema#> .
_:someone a :Person ; :age "42"^^xsd:byte .
''');
  print(reasoner.entails(graph, query)); // true
}
```

* **Axiomatic Triples (`emitAxiomaticTriples: false` default):** RDF and RDFS axiomatic triples are always applied internally during saturation (so `rdf:reifies`, `rdf:first`, and `rdf:_n` domain/range rules fire), while empty-graph `rdf:`/`rdfs:` tautologies are excluded from `materialize()` deltas unless `emitAxiomaticTriples: true` is passed.
* **W3C RDF 1.2 `rdf:JSON` Datatype (`RdfDatatype.json`):** Construct JSON literals syntactically via `Literal.typed(rawJson, Rdf.json)` and recognize them via `RdfReasoner.rdfsFull()` or opt-in `datatypes: [RdfDatatype.json]` on `d()`, `rdf()`, and `rdfs()`. Enforces RFC 8259 + RFC 7493 (I-JSON) lexical rules (rejecting duplicate object keys after escape decoding, unpaired UTF-16 surrogates, and all 66 Unicode noncharacters), maps JSON numbers to IEEE 754 binary64 (`xsd:double`: `-0.0 != +0.0`, round-ties-to-even, `±INF` overflow), and treats `rdf:JSON`'s value space as disjoint from all non-`rdf:JSON` datatypes (including `xsd:string` and `xsd:double`). `rdf:JSON` carries opaque JSON literals (not JSON-LD 1.1 graph expansion), `materialize()` preserves original JSON lexical strings without RFC 8785 (JCS) canonicalization, and pipelines ingesting untrusted graphs should enforce upstream document/literal byte limits at codec boundaries before reasoning.
* **Fail-Fast Inconsistency & Complexity Guardrails:** `materialize()` and `materializeInto()` throw `InconsistentGraphException` (carrying `ConsistencyResult`) without mutating target graphs when an input graph contains ill-typed literals, out-of-range values, disjoint datatype memberships, or incompatible datatype `rdfs:subClassOf` assertions. Configurable `maxDerivedTuples` (`1,000,000` default) and `maxBacktrackSteps` (`100,000` default) bound worst-case compute via `ReasonerComplexityException`.

## Tree-Shaking, Streaming & Resource Quotas

* **Entry-Point Isolation:**
  * `package:rdf_dart/rdf_dart.dart` retains zero code from `ntriples.dart`, `nquads.dart`, `turtle.dart`, `trig.dart`, `isomorphism.dart`, `reasoner.dart`, or unreferenced `XsdDatatypes` codecs.
  * `package:rdf_dart/turtle.dart` and `package:rdf_dart/ntriples.dart` retain zero code from `Dataset`, `trig.dart`, `nquads.dart`, `isomorphism.dart`, or `reasoner.dart`.
  * `package:rdf_dart/reasoner.dart` with `RdfReasoner.simple()`, `RdfReasoner.rdf()`, or `RdfReasoner.rdfs()` (without `RdfDatatype.json`) retains zero `Dataset`, codec, `isomorphism.dart`, `RdfDatatype.json`, or unreferenced XSD float/calendar/binary codec code.
* **Buffered vs. Line-Streaming Codecs:** `NTriplesDecoder` and `NQuadsDecoder` stream line-by-line (`maxLineLength`), whereas `TurtleDecoder` and `TrigDecoder` buffer UTF-16 chunks up to `maxInputLength` (`134,217,728` code units default) before parsing while enforcing `maxNestingDepth` (`16,384` default) and `maxDecodedIriLength` (`32,768` code units default).
* **V8 `SlicedString` Protection:** All four decoders intern repeated predicate, datatype, and graph-name IRIs and language tags and detach substrings sliced from large buffers on `dart2js`. When calling low-level `IriTerm.parse` or `Literal` constructors directly over multi-megabyte buffers on JS, pass detached strings if retaining terms long-term.
