/// Standalone W3C RDF 1.1 and RDF 1.2 Simple, Datatype (`D`), RDF, and RDFS
/// entailment, consistency checking, and delta-only graph materialization.
///
/// Isolated from `package:rdf_dart/rdf_dart.dart` so web (`dart2js`) and
/// WebAssembly (`dart2wasm`) applications that do not import this library
/// retain zero reasoner or unused `package:xsd` codec code in compiled output.
///
/// ## Presets and Datatype Recognition
///
/// * [RdfReasoner.simple] — structural blank-node subgraph entailment (`D = {}`).
/// * [RdfReasoner.d] — datatype entailment over an explicit `Iterable<RdfDatatype>`
///   without `rdf:*` or `rdfs:*` rules.
/// * [RdfReasoner.rdf] and [RdfReasoner.rdfs] — strict W3C RDF / RDFS regimes
///   recognizing `{xsd:string, rdf:langString, rdf:dirLangString}` plus any
///   caller-supplied datatypes such as [RdfDatatype.json] (keeping unused XSD
///   and JSON codecs tree-shakeable).
/// * [RdfReasoner.rdfsFull] — full built-in preset recognizing all 42 built-in
///   datatypes (all 39 `XsdDatatypes`, `rdf:langString`, `rdf:dirLangString`,
///   and `rdf:JSON`) plus optional caller-supplied datatypes.
///
/// ## Pipeline Materialization & Blank-Node Identity
///
/// [RdfReasoner.materialize] returns a `Set<Triple>` (`inferred \ source`)
/// preserving input `BlankNode` heap references and `Literal` lexical forms, and
/// [RdfReasoner.materialize] / [RdfReasoner.materializeInto] throw
/// [InconsistentGraphException] (carrying structured [InconsistencyWitness]
/// records) rather than returning partial derivations on inconsistent inputs.
/// Attach inferred deltas via `graph.addAll(delta)` (or
/// `reasoner.materializeInto(graph, graph)`) rather than `Graph.mergeFrom`,
/// which freshens blank nodes. Empty-graph RDF/RDFS vocabulary tautologies are
/// suppressed unless `emitAxiomaticTriples: true` is enabled.
library;

export 'src/reasoner/datatype_descriptor.dart' show RdfDatatype;
export 'src/reasoner/reasoner.dart' show RdfReasoner;
export 'src/reasoner/reasoner_types.dart'
    show
        ConsistencyResult,
        DisjointDatatypeClashWitness,
        EntailmentRegime,
        IllTypedLiteralWitness,
        IncompatibleDatatypeSubClassWitness,
        InconsistencyWitness,
        InconsistentGraphException,
        OutOfRangeLiteralWitness,
        ReasonerComplexityException;
