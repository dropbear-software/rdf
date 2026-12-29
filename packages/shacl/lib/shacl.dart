/// W3C Shapes Constraint Language (SHACL) 1.2 validation and node-expression
/// evaluation for RDF 1.1 and RDF 1.2 graphs.
///
/// Implements the [W3C SHACL 1.2 Core](https://www.w3.org/TR/shacl12-core/) and
/// [W3C SHACL 1.2 Node Expressions](https://www.w3.org/TR/shacl12-node-expr/)
/// specifications across the Dart VM, JavaScript (`dart2js`), and WebAssembly
/// (`dart2wasm`).
///
/// ## Core Workflows
///
/// * **Assemble external imports (optional):** Resolve `owl:imports` and
///   `sh:shapesGraph` closures offline via [assembleShapesGraph] or
///   [assembleShapesGraphAsync] with [InMemoryShapesGraphLoader].
/// * **Compile once, validate many times:** Compile a shapes `Graph` into an
///   immutable [ShapesGraph] with [ShapesGraph.compile] (or
///   [ShapesGraph.compileCore] when only SHACL 1.2 Core constraints are needed
///   and smaller web bundles are desired), then validate data graphs via
///   [ShapesGraph.validate], [ShapesGraph.conforms],
///   [ShapesGraph.validateNode], or [ShapesGraph.conformsNode].
/// * **Evaluate derived properties and node expressions:** Compute asserted and
///   derived `sh:values` / `sh:defaultValue` sets via
///   [ShapesGraph.propertyValues], or evaluate standalone `shnex:*`,
///   `sparql:*`, and custom expression functions via
///   [ShapesGraph.compileExpression], [ShapesGraph.evaluateExpression], and
///   [ShapesGraph.evaluateNodeExpression].
/// * **Serialize validation reports:** Convert any [ValidationReport] back into
///   a standard `sh:ValidationReport` RDF `Graph` with
///   [ValidationReport.toGraph], or log literal-redacted summaries with
///   [ValidationResult.diagnosticSummary].
///
/// ```dart
/// final shapes = ShapesGraph.compile(shapesGraph);
/// final report = shapes.validate(dataGraph);
/// if (!report.conforms) {
///   for (final result in report.disallowedResults) {
///     print(result.diagnosticSummary());
///   }
/// }
/// ```
///
/// This library excludes RDF text parsers, HTTP clients, and RDFS reasoning so
/// unused infrastructure is eliminated when compiling to JavaScript or
/// WebAssembly. For opt-in Simple, RDF, and RDFS entailment, import
/// `package:shacl/entailment.dart`.
///
/// @docImport 'src/assembly/shapes_graph_loader.dart';
/// @docImport 'src/model/validation_report.dart';
/// @docImport 'src/validator/validation_engine.dart';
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
