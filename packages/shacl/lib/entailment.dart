/// Opt-in W3C Simple, RDF, and RDFS entailment adapter for [ShapesGraph]
/// backed by `package:rdf_dart/reasoner.dart`.
///
/// Separated from `package:shacl/shacl.dart` so applications that do not
/// require runtime RDFS/RDF materialization dead-code-eliminate `RdfReasoner`
/// in JavaScript (`dart2js`) and WebAssembly (`dart2wasm`) builds.
///
/// Pass [RdfEntailmentStrategy.standard] or
/// [RdfEntailmentStrategy.withFullDatatypes] via `ValidationOptions` when
/// validating shapes graphs that declare [ShaclEntailmentRegimes].
///
/// @docImport 'src/entailment/rdf_entailment_strategy.dart';
/// @docImport 'src/validator/validation_engine.dart';
library;

export 'src/entailment/rdf_entailment_strategy.dart'
    show
        RdfEntailmentStrategy,
        ShaclEntailmentRegimeIris,
        ShaclEntailmentRegimes;
