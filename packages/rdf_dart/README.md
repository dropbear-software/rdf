# `package:rdf_dart`

W3C Resource Description Framework (RDF) 1.1 and 1.2 in-memory abstract data model, `rdf:` / `rdfs:` / `xsd:` vocabulary catalogs, synchronous indexed `Graph` and `Dataset` collections, tree-shakeable W3C N-Triples, N-Quads, Turtle, and TriG codecs, W3C `RDFC-1.0` dataset canonicalization, blank-node isomorphism, and Simple, `D`, RDF, and RDFS entailment reasoning across Native Dart VM (`vm`), JavaScript (`dart2js`), and WebAssembly (`dart2wasm`).

## Features

* **Compile-Time-Safe Sealed Term Hierarchy:** Enforces strict W3C RDF 1.2 statement positions (`RdfSubject` = `IriTerm | BlankNode`; `RdfTerm` = `IriTerm | BlankNode | Literal | TripleTerm`) with exhaustive Dart 3 pattern matching and stack-safe iterative `TripleTerm` traversal (`15,000+` levels).
* **RDF 1.2 Directional Language Strings & XSD Value Bridge:** Validates UTF-16 scalar strings on `Literal`, RFC 5646 §2.1 & §2.2.9 well-formed BCP 47 tags on `LanguageTag` (with normative RDF 1.2 ASCII case-insensitive equality), lowercase `BaseDirection` (`ltr` | `rtl`), and datatype-checked conversion via re-exported `package:xsd` (`[XsdDatatypes]`) and `package:iri` (`[Iri]`).
* **Tree-Shakeable W3C Turtle & TriG Codecs (`turtle.dart`, `trig.dart`):** Full W3C RDF 1.1 and 1.2 ingestion (`@prefix`/`PREFIX`, chained `@base`/`BASE`, `{Iri? baseIri}` overrides via `Iri.parse` / `Iri.fromUri`, `@version`/`VERSION`, `[ ... ]`, `( ... )`, `<<( ... )>>`, `<< ... >>`, `{| ... |}`, and TriG `{ ... }` / `GRAPH` blocks) backed by an `O(1)` call-stack heap-stack parser, `maxNestingDepth` / `maxInputLength` / `maxDecodedIriLength` resource quotas, whole-document buffered `utf8.decoder.fuse(...)` stream conversion, and whole-collection encoders.
* **Tree-Shakeable W3C N-Triples & N-Quads Codecs (`ntriples.dart`, `nquads.dart`):** Stateless line-streaming `Codec<Graph, String>` and `Codec<Dataset, String>` entry points emitting W3C Canonical N-Triples and Canonical N-Quads (`c14n`) by default with collision-safe `BlankNode.debugLabel` preservation, `decodeInto` / `encodeTo` zero-copy helpers, and `line:column` + `//***@` / `%2F%2F***%40`-redacted parse diagnostics (with `formatDiagnosticExcerpt`, `findUnpairedSurrogateOffset`, and `writeNTriplesString` also exposed in `rdf_dart.dart`).
* **Lazy Pattern Indexing & Quad-Consistent Datasets:** `InMemoryGraph` pairs an eager `SPO` index with lazily materialized `POS` and `OSP` secondary indexes across all 8 `(subject?, predicate?, object?)` triple patterns, `O(1)` `isGround` and `RdfVersionProfile` (`minimumProfile`) tracking, 3-state `GraphTarget` quad selectors, auto-pruned empty named graphs, and live `UnmodifiableGraphView` / `UnmodifiableDatasetView` wrappers.
* **Tree-Shakeable W3C `RDFC-1.0` Dataset Canonicalization (`package:rdf_dart/canonicalization.dart`):** Synchronous `Converter<Dataset, String>` (`rdfc10`, `RdfCanonicalizer`, `CanonicalizedDataset`, `RdfHashAlgorithm.sha256` / `sha384` / `custom`) producing byte-for-byte identical W3C Canonical N-Quads (`_:c14n*` blank-node identifiers and Unicode scalar code-point line sorting) and unmodifiable identifier maps over RDF 1.1 datasets, guarded by `O(1)` call-stack iterative execution, distinct multiset permutations, and `maxWorkSteps` / `maxRecursionDepth` poison-dataset quotas.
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
| **Canonical Wire Serialization (`c14n`)** | `ntriples.encode(graph)` / `nquads.encode(dataset)` | W3C Canonical N-Triples / N-Quads per-line formatting (`\n`, single spaces, lowercase `@lang`, minimal escapes, collision-safe `_:label` in iteration order) |
| **W3C `RDFC-1.0` Dataset Canonicalization** | `rdfc10.convert(dataset)` / `rdfc10.canonicalize(dataset)` | Order-independent cryptographic `_:c14n*` blank-node labeling and global Unicode code-point line sorting for RDF 1.1 datasets (`package:rdf_dart/canonicalization.dart`) |
| **Exact Set Equality** | `g1.containsSameTriples(g2)` / `d1.containsSameQuads(d2)` | `O(N)` set comparison requiring identical `BlankNode` object references |
| **RDF 1.2 Isomorphism** | `areGraphsIsomorphic(g1, g2)` / `areDatasetsIsomorphic(d1, d2)` | Pairwise blank-node structural equivalence across in-memory RDF 1.1 and 1.2 graphs or datasets (including `TripleTerm` and `@lang--dir`) |
| **Semantic Entailment** | `reasoner.entails(premise, conclusion)` | W3C Simple, `D`, RDF, or RDFS model-theoretic consequence (many-to-one blank-node subgraph homomorphism and datatype value equivalence) |

## Dataset Canonicalization (`package:rdf_dart/canonicalization.dart`)

Import `package:rdf_dart/canonicalization.dart` to convert RDF 1.1 `Dataset` instances into deterministic W3C `RDFC-1.0` Canonical N-Quads strings, UTF-8 byte streams, or `CanonicalizedDataset` identifier maps:

```dart
import 'dart:convert';

import 'package:rdf_dart/canonicalization.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/trig.dart';

Future<void> main() async {
  final d1 = trig.decode('''
    @prefix : <https://example.org/> .
    :g { _:alice :knows _:bob ; :label "Chat"@FR . }
  ''');
  final d2 = trig.decode('''
    @prefix : <https://example.org/> .
    :g { _:x :label "Chat"@fr ; :knows _:y . }
  ''');

  // 1. One-shot Canonical N-Quads string (skips building blank-node maps):
  final c14n = rdfc10.convert(d1);
  assert(c14n == rdfc10.convert(d2));

  // 2. Inspect unprefixed blank-node identifier mappings (`'alice' -> 'c14n*'`):
  final result = rdfc10.canonicalize(d1);
  print(result.issuedIdentifiersMap); // {alice: c14n1, bob: c14n0}

  // 3. Stream canonical UTF-8 bytes or select SHA-384 / custom digest:
  final utf8Chunks = await Stream<Dataset>.value(d1)
      .transform(rdfc10.fuse(utf8.encoder))
      .toList();
  final sha384NQuads = const RdfCanonicalizer(
    hashAlgorithm: RdfHashAlgorithm.sha384,
  ).convert(d1);
  assert(utf8Chunks.isNotEmpty && sha384NQuads.isNotEmpty);
}
```

* **RDF 1.1 Dataset Scope (`CanonicalizationProfileException`):** W3C `RDFC-1.0` is defined strictly over RDF 1.1 datasets. Datasets containing RDF 1.2 `TripleTerm`s (`RdfVersionProfile.rdf12`) or directional `@lang--dir` literals (`RdfVersionProfile.rdf12Basic`) fail fast during dataset scanning and throw `CanonicalizationProfileException` (an `Exception` carrying `detectedProfile` and a `//***@` / `%2F%2F***%40`-redacted, `Bidi_Control`-escaped quad excerpt).
* **Canonical Language-Tag Normalization:** Per W3C `RDFC-1.0` §4.6 and §5, language tags are normalized to lowercase ASCII (`"Chat"@FR` -> `"Chat"@fr`) during both first-degree quad hashing and final Canonical N-Quads serialization.
* **Hash Strategies (`RdfHashAlgorithm`):** Defaults to `RdfHashAlgorithm.sha256`, with optional `RdfHashAlgorithm.sha384` and `RdfHashAlgorithm.custom(RdfDigestFunction)` (accepting UTF-8 `Uint8List` bytes and validating returned `0..255` digest bytes across all runtimes before lowercase hex encoding).
* **Identifier Maps (`CanonicalizedDataset`):** Exposes unmodifiable `blankNodeLabels` (`BlankNode -> 'c14n*'`), two-pass collision-safe `inputBlankNodeIdentifierMap` (`BlankNode -> inputId`, preserving explicit `_:b0` labels even when preceded by anonymous `[]` nodes), and canonical-issuance-ordered `issuedIdentifiersMap` (`inputId -> 'c14n*'`), plus a count-only `toString()` that never logs dataset statements.
* **Poison-Dataset Quotas (`CanonicalizationComplexityException`):** Executes `Hash N-Degree Quads` on a heap-allocated frame stack (`O(1)` native call stack) with in-place distinct multiset permutations (`O(k)` memory, collapsing repeated cross-graph blank-node mentions) and dataset-wide bounds `maxWorkSteps` (`100,000` default) and `maxRecursionDepth` (`512` default). Callers processing large trusted homogeneous RDF Collections (`@list` ladders `> 512` nodes) or tens of thousands of symmetric blank-node records can raise `maxWorkSteps` and `maxRecursionDepth` on `RdfCanonicalizer(...)`.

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
* **W3C RDF 1.2 `rdf:JSON` Datatype (`RdfDatatype.json`):** Construct JSON literals syntactically via `Literal.typed(rawJson, Rdf.json)` and recognize them via `RdfReasoner.rdfsFull()` or opt-in `datatypes: [RdfDatatype.json]` on `d()`, `rdf()`, and `rdfs()`. Enforces RFC 8259 + RFC 7493 (I-JSON) lexical rules (rejecting duplicate object keys after escape decoding, unpaired UTF-16 surrogates, and all 66 Unicode noncharacters), maps JSON numbers to IEEE 754 binary64 (`xsd:double`: `-0.0 != +0.0`, round-ties-to-even, `±INF` overflow), and follows W3C RDF 1.2 Concepts Appendix A.3 value-space semantics (`xsd:string` + subtypes and `xsd:double` are strict subsets of `rdf:JSON`, while `U+0000` JSON strings, WHATWG `[INFRA]` booleans `true`/`false`, `null`, arrays, and objects remain distinct from non-`rdf:JSON` datatypes). `rdf:JSON` carries opaque JSON literals (not JSON-LD 1.1 graph expansion), `materialize()` preserves original JSON lexical strings without RFC 8785 (JCS) canonicalization, and pipelines ingesting untrusted graphs should enforce upstream document/literal byte limits at codec boundaries before reasoning.
* **Fail-Fast Inconsistency & Complexity Guardrails:** `materialize()` and `materializeInto()` throw `InconsistentGraphException` (carrying `ConsistencyResult`) without mutating target graphs when an input graph contains ill-typed literals, out-of-range values, disjoint datatype memberships, or incompatible datatype `rdfs:subClassOf` assertions. Configurable `maxDerivedTuples` (`1,000,000` default) and `maxBacktrackSteps` (`100,000` default) bound worst-case compute via `ReasonerComplexityException`.

## Tree-Shaking, Streaming & Resource Quotas

* **Entry-Point Isolation:**
  * `package:rdf_dart/rdf_dart.dart` retains zero code from `ntriples.dart`, `nquads.dart`, `turtle.dart`, `trig.dart`, `canonicalization.dart`, `package:crypto`, `isomorphism.dart`, `reasoner.dart`, or unreferenced `XsdDatatypes` codecs.
  * `package:rdf_dart/turtle.dart` and `package:rdf_dart/ntriples.dart` retain zero code from `Dataset`, `trig.dart`, `nquads.dart`, `canonicalization.dart`, `package:crypto`, `isomorphism.dart`, or `reasoner.dart`.
  * `package:rdf_dart/canonicalization.dart` with default `RdfHashAlgorithm.sha256` tree-shakes `package:crypto`'s 64-bit `Sha384`/`Sha512` implementation alongside all codec, isomorphism, and reasoner barrels (and `RdfHashAlgorithm.custom` tree-shakes `package:crypto` completely).
  * `package:rdf_dart/reasoner.dart` with `RdfReasoner.simple()`, `RdfReasoner.rdf()`, or `RdfReasoner.rdfs()` (without `RdfDatatype.json`) retains zero `Dataset`, codec, `canonicalization.dart`, `package:crypto`, `isomorphism.dart`, `RdfDatatype.json`, or unreferenced XSD float/calendar/binary codec code.
* **Buffered vs. Line-Streaming Codecs:** `NTriplesDecoder` and `NQuadsDecoder` stream line-by-line (`maxLineLength`), whereas `TurtleDecoder` and `TrigDecoder` buffer UTF-16 chunks up to `maxInputLength` (`134,217,728` code units default) before parsing while enforcing `maxNestingDepth` (`16,384` default) and `maxDecodedIriLength` (`32,768` code units default).
* **V8 `SlicedString` Protection:** All four decoders intern repeated predicate, datatype, and graph-name IRIs and language tags and detach substrings sliced from large buffers on `dart2js`. When calling low-level `IriTerm.parse` or `Literal` constructors directly over multi-megabyte buffers on JS, pass detached strings if retaining terms long-term.
