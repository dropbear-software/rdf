/// Pure-Dart W3C Shapes Constraint Language (SHACL) 1.2 Core validation engine
/// for RDF 1.1 and RDF 1.2 graphs across Dart VM, JavaScript (`dart2js`), and
/// WebAssembly (`dart2wasm`).
///
/// This primary barrel excludes RDF text codecs, HTTP clients, and RDFS
/// reasoning so browser and WebAssembly builds dead-code-eliminate unused
/// infrastructure. For opt-in Simple, RDF, and RDFS entailment support, import
/// `package:shacl/entailment.dart`.
library;

export 'src/assembly/shapes_graph_loader.dart'
    show
        AsyncShapesGraphLoader,
        InMemoryShapesGraphLoader,
        LoadedShapesGraph,
        SyncShapesGraphLoader,
        assembleShapesGraph,
        assembleShapesGraphAsync,
        offlineAsyncShapesGraphLoader,
        offlineSyncShapesGraphLoader;
export 'src/exception.dart'
    show
        ShaclEvaluationFailureException,
        ShaclEvaluationFrame,
        ShaclException,
        ShaclExtensionProfile,
        ShaclIllFormedShapesGraphException,
        ShaclImportsException,
        ShaclQuotaException,
        ShaclQuotaKind,
        ShaclUnsupportedProfileException;
export 'src/model/shacl_ast.dart'
    show
        AlternativePath,
        ClassTarget,
        CompileOptions,
        EmptyNodeExpression,
        ExpressionSourceConstraint,
        InversePath,
        IriNodeExpression,
        LiteralNodeExpression,
        NodeShape,
        NodeTarget,
        ObjectsOfTarget,
        OneOrMorePath,
        PredicatePath,
        PropertyShape,
        SequencePath,
        ShaclConstraint,
        ShaclNodeExpression,
        ShaclPath,
        ShaclSeverity,
        ShaclSourceConstraint,
        ShaclTarget,
        Shape,
        ShapeSourceConstraint,
        SubjectsOfTarget,
        TripleTermNodeExpression,
        WhereTarget,
        ZeroOrMorePath,
        ZeroOrOnePath;
export 'src/model/validation_report.dart'
    show ShapeAssignment, ValidationReport, ValidationResult;
export 'src/quotas.dart'
    show ShaclQuotas, ShaclWarning, ShaclWarningCallback, ShaclWarningCode;
export 'src/validator/entailment_contract.dart'
    show ShaclEntailmentContext, ShaclEntailmentStrategy, ValidationOptions;
export 'src/validator/validation_engine.dart' show ShapesGraph;
export 'src/vocab/shacl_iris.dart' show OwlIris, ShaclIris;
export 'src/vocab/shacl_vocab.dart' show Owl, Shacl;
export 'src/vocab/shnex_iris.dart' show ShnexIris;
export 'src/vocab/shnex_vocab.dart' show Shnex;
export 'src/vocab/sparql_expr_iris.dart' show SparqlExprIris;
export 'src/vocab/sparql_expr_vocab.dart' show SparqlExpr;
