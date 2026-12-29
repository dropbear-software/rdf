/// Delegate contract, static effect summary, and custom-function representation
/// decoupling shapes compilation from the Node Expressions compiler.
///
/// Coupling `shapes_compiler.dart` solely to [NodeExpressionCompilerDelegate]
/// allows SHACL 1.2 Core-only builds (`ShapesGraph.compileCore`) to supply
/// [CoreOnlyExpressionCompilerDelegate] and omit the Node Expressions compiler,
/// SPARQL function vocabulary, and cryptographic digest libraries when compiled
/// to JavaScript or WebAssembly.
library;

import 'package:rdf_dart/rdf_dart.dart';

import '../exception.dart';
import '../model/shacl_ast.dart';
import '../quotas.dart';
import '../vocab/shacl_vocab.dart';

/// Marker interface implemented by all non-constant compiled
/// [ShaclNodeExpression] AST nodes, carrying the opaque [ownerToken] of the
/// owning compiled `ShapesGraph` IR.
abstract interface class OwnedCompiledNodeExpression
    implements ShaclNodeExpression {
  /// Opaque identity token of the `CompiledShapesGraphIr` against which this
  /// expression was compiled.
  Object get ownerToken;
}

/// Static compile-time effect summary recorded for a compiled
/// [ShaclNodeExpression].
///
/// Summarizes whether an expression can raise a three-valued evaluation
/// failure, invoke non-deterministic functions, dispatch dynamically to shapes
/// by IRI, test static filter shapes, or read derived property predicates,
/// closed transitively over custom expression function calls.
final class LocalExpressionFacts {
  /// Creates immutable [LocalExpressionFacts].
  const LocalExpressionFacts({
    this.hasLocalFailureOp = false,
    this.hasLocalNonDetOp = false,
    this.hasDynamicShapeDispatch = false,
    this.referencedShapes = const <Shape>{},
    this.derivedPredicates = const <IriTerm>{},
  });

  /// Empty facts for side-effect-free constant and `EmptyNodeExpression` nodes.
  static const LocalExpressionFacts empty = LocalExpressionFacts();

  /// Whether evaluating the expression can locally produce a 3-valued
  /// `evaluationFailure` (such as any `sparql:*` function, custom
  /// list-parameter function, cyclic custom function, `shnex:instancesOf`,
  /// `shnex:conformsToShape`, `shnex:sum`, `shnex:pathValues` with
  /// `shnex:focusNode`, or implicit-`focusNode` readers).
  final bool hasLocalFailureOp;

  /// Whether evaluating the expression locally invokes `sparql:rand`,
  /// `sparql:uuid`, `sparql:struuid`, or `sparql:bnode`.
  final bool hasLocalNonDetOp;

  /// Whether evaluating the expression invokes `shnex:conformsToShape`
  /// (dispatching to shapes resolved dynamically by IRI at runtime).
  final bool hasDynamicShapeDispatch;

  /// Direct [Shape]s tested by `shnex:filterShape`, `shnex:findFirst`,
  /// `shnex:matchAll`, or `shnex:nodesMatching`.
  final Set<Shape> referencedShapes;

  /// Predicate IRIs `<p>` queried via `shnex:pathValues <p>`.
  final Set<IriTerm> derivedPredicates;

  /// Merges `this` with [other].
  LocalExpressionFacts merge(LocalExpressionFacts other) {
    if (identical(other, empty)) {
      return this;
    }
    if (identical(this, empty)) {
      return other;
    }
    final mergedShapes = referencedShapes.isEmpty
        ? other.referencedShapes
        : (other.referencedShapes.isEmpty
              ? referencedShapes
              : Set<Shape>.unmodifiable(<Shape>{
                  ...referencedShapes,
                  ...other.referencedShapes,
                }));
    final mergedPreds = derivedPredicates.isEmpty
        ? other.derivedPredicates
        : (other.derivedPredicates.isEmpty
              ? derivedPredicates
              : Set<IriTerm>.unmodifiable(<IriTerm>{
                  ...derivedPredicates,
                  ...other.derivedPredicates,
                }));
    return LocalExpressionFacts(
      hasLocalFailureOp: hasLocalFailureOp || other.hasLocalFailureOp,
      hasLocalNonDetOp: hasLocalNonDetOp || other.hasLocalNonDetOp,
      hasDynamicShapeDispatch:
          hasDynamicShapeDispatch || other.hasDynamicShapeDispatch,
      referencedShapes: mergedShapes,
      derivedPredicates: mergedPreds,
    );
  }
}

/// Compiled W3C SHACL 1.2 Node Expressions §6 custom expression function IR.
sealed class CompiledCustomFunctionIr {
  /// Creates a [CompiledCustomFunctionIr] shell whose [bodyExpression] and
  /// [closedFacts] are sealed once all custom function bodies are compiled.
  CompiledCustomFunctionIr({
    required this.functionIri,
    required this.rawBodyNode,
  });

  /// IRI identifier of this custom expression function.
  final IriTerm functionIri;

  /// Raw `sh:bodyExpression` object recorded during custom-function header
  /// discovery.
  ///
  /// Cleared to `null` once [sealBody] attaches the compiled [bodyExpression]
  /// so no raw shapes-graph terms remain retained.
  RdfTerm? rawBodyNode;

  /// Compiled `sh:bodyExpression` AST assigned by [sealBody].
  late ShaclNodeExpression _bodyExpression;

  /// Transitively closed static effect summary assigned by [sealBody].
  LocalExpressionFacts _closedFacts = LocalExpressionFacts.empty;

  /// Compiled `sh:bodyExpression` AST.
  ShaclNodeExpression get bodyExpression => _bodyExpression;

  /// Transitively closed [LocalExpressionFacts] across the custom-function call
  /// graph.
  LocalExpressionFacts get closedFacts => _closedFacts;

  /// Seals the compiled [body] and closed [facts] onto this custom function IR.
  void sealBody(ShaclNodeExpression body, LocalExpressionFacts facts) {
    _bodyExpression = body;
    _closedFacts = facts;
    rawBodyNode = null;
  }
}

/// Compiled `sh:NamedParameterExpressionFunction` (§6.1).
final class NamedCustomFunctionIr extends CompiledCustomFunctionIr {
  /// Creates a [NamedCustomFunctionIr].
  NamedCustomFunctionIr({
    required super.functionIri,
    required super.rawBodyNode,
    required List<IriTerm> sortedParameterIris,
    required Set<IriTerm> keyParameterIris,
    required Set<IriTerm> optionalParameterIris,
  }) : sortedParameterIris = List<IriTerm>.unmodifiable(sortedParameterIris),
       keyParameterIris = Set<IriTerm>.unmodifiable(keyParameterIris),
       optionalParameterIris = Set<IriTerm>.unmodifiable(optionalParameterIris);

  /// All declared `sh:parameter / sh:path` IRIs sorted canonically by Unicode
  /// code points (backing fixed-length `CustomNamedCallKey` tuples).
  final List<IriTerm> sortedParameterIris;

  /// Subset of [sortedParameterIris] declaring `sh:keyParameter true`.
  final Set<IriTerm> keyParameterIris;

  /// Subset of [sortedParameterIris] declaring `sh:optional true`.
  final Set<IriTerm> optionalParameterIris;
}

/// Compiled `sh:ListParameterExpressionFunction` (§6.2).
final class ListCustomFunctionIr extends CompiledCustomFunctionIr {
  /// Creates a [ListCustomFunctionIr].
  ListCustomFunctionIr({
    required super.functionIri,
    required super.rawBodyNode,
  });
}

/// Paired compiled [ShaclNodeExpression] and static [LocalExpressionFacts].
final class CompiledExpressionResult {
  /// Creates a [CompiledExpressionResult].
  const CompiledExpressionResult(this.expression, this.facts);

  /// Compiled node expression AST.
  final ShaclNodeExpression expression;

  /// Static effect summary of [expression].
  final LocalExpressionFacts facts;
}

/// Compiled `sh:expression` result pairing [expression], its detached
/// [sourceConstraint], and static [facts].
final class CompiledExpressionConstraintResult {
  /// Creates a [CompiledExpressionConstraintResult].
  const CompiledExpressionConstraintResult(
    this.expression,
    this.sourceConstraint,
    this.facts,
  );

  /// Compiled node expression AST.
  final ShaclNodeExpression expression;

  /// Detached `sh:sourceConstraint` descriptor holding a deep-copied blank-node
  /// subgraph snapshot when the expression root is a blank node.
  final ExpressionSourceConstraint sourceConstraint;

  /// Static effect summary of [expression].
  final LocalExpressionFacts facts;
}

/// Host callbacks provided by `shapes_compiler.dart` during expression
/// discovery and compilation.
final class ExpressionCompilerContext {
  /// Creates an [ExpressionCompilerContext].
  const ExpressionCompilerContext({
    required this.graph,
    required this.ownerToken,
    required this.quotas,
    required this.onWarning,
    required this.isNodeExpressionPredicate,
    required this.isShapesGraphInstanceOf,
    required this.isShapesGraphSubClassOf,
    required this.readShaclList,
    required this.compilePath,
    required this.resolveShape,
    required this.recordVisitedExpressionBlankNode,
    required this.chargeCopiedCbdTriple,
    required this.markUsedCoreEmptyBlankNodeFallback,
    required this.customFunctionsByIri,
  });

  /// Active shapes or expression [Graph].
  final Graph graph;

  /// Opaque identity token of the owning `CompiledShapesGraphIr`.
  final Object ownerToken;

  /// Active compile-time resource ceilings.
  final ShaclQuotas quotas;

  /// Optional non-fatal warning callback.
  final ShaclWarningCallback? onWarning;

  /// Tests whether `predicate` belongs to `shnex:*`, `sparql:*`, or a custom
  /// expression function or parameter declared in [graph].
  final bool Function(IriTerm predicate) isNodeExpressionPredicate;

  /// Tests whether `node` is a SHACL instance of `targetClass` in [graph] via
  /// `rdf:type / rdfs:subClassOf*`.
  final bool Function(RdfSubject node, IriTerm targetClass)
  isShapesGraphInstanceOf;

  /// Tests whether `subClass` is a subtype of `superClass` in [graph] via
  /// `rdfs:subClassOf*`.
  final bool Function(RdfSubject subClass, IriTerm superClass)
  isShapesGraphSubClassOf;

  /// Traverses and validates a `SHACL-list` starting at `head`.
  final List<RdfTerm> Function(
    RdfTerm head, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String listRuleId,
    void Function(RdfSubject cell)? onCellVisited,
  })
  readShaclList;

  /// Compiles a W3C SHACL 1.2 Core §6.3 property path rooted at `rootNode`.
  final ShaclPath Function(
    RdfTerm rootNode, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String nonSubjectRuleId,
  })
  compilePath;

  /// Resolves or demand-compiles a shape argument referenced by
  /// `shnex:filterShape`, `shnex:findFirst`, `shnex:matchAll`, or
  /// `shnex:nodesMatching`.
  final Shape Function(
    RdfTerm shapeNode, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String syntaxRuleId,
  })
  resolveShape;

  /// Marks an expression [BlankNode] as visited so unreferenced blank-node
  /// expressions in [graph] can be detected after shape compilation.
  final void Function(BlankNode visited) recordVisitedExpressionBlankNode;

  /// Charges one copied `sh:expression` blank-node subgraph triple against
  /// [ShaclQuotas.maxTotalShapesTriples].
  final void Function() chargeCopiedCbdTriple;

  /// Records that Core-only compilation accepted an empty blank node `[]` as an
  /// [EmptyNodeExpression] placeholder.
  final void Function() markUsedCoreEmptyBlankNodeFallback;

  /// Discovered custom expression functions keyed by function IRI.
  final Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri;
}

/// Strategy interface decoupling `shapes_compiler.dart` from W3C SHACL 1.2 Node
/// Expressions and Dynamic SHACL compilation.
abstract interface class NodeExpressionCompilerDelegate {
  /// Whether this delegate restricts compilation to W3C SHACL 1.2 Core.
  bool get isCoreOnly;

  /// Discovers custom expression function headers (`sh:bodyExpression`) in
  /// [ctx] before shape discovery begins.
  Map<IriTerm, CompiledCustomFunctionIr> discoverCustomFunctions(
    ExpressionCompilerContext ctx,
  );

  /// Seeds shape subjects referenced inside reachable node expressions
  /// (`shnex:filterShape`, `shnex:findFirst`, `shnex:matchAll`, and
  /// `shnex:nodesMatching`) into the shape discovery fixpoint via [seedShape].
  void seedReferencedShapes({
    required Graph graph,
    required Iterable<RdfSubject> newlyDiscoveredShapes,
    required bool includeCustomFunctionBodies,
    required Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
    required void Function(RdfSubject shapeSubject, int depth) seedShape,
    required ShaclQuotas quotas,
  });

  /// Compiles `sh:bodyExpression` ASTs and computes transitively closed
  /// [LocalExpressionFacts] across all discovered [customFunctionsByIri].
  void compileCustomFunctionBodies(
    ExpressionCompilerContext ctx,
    Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
  );

  /// Compiles a shape or reifier expression slot (`sh:targetNode`,
  /// `sh:deactivated`, `sh:values`, or `sh:defaultValue`).
  CompiledExpressionResult compileExpressionSlot(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject ownerSubject,
    required IriTerm predicate,
    required bool isDeactivatedSlot,
  });

  /// Compiles a W3C SHACL 1.2 Node Expressions §7.1 `sh:expression` constraint
  /// value.
  CompiledExpressionConstraintResult compileExpressionConstraint(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject shapeId,
  });

  /// Compiles a W3C SHACL 1.2 Node Expressions §7.2 `sh:nodeByExpression`
  /// constraint value.
  CompiledExpressionResult compileNodeByExpressionConstraint(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject shapeId,
  });

  /// Classifies and compiles a W3C SHACL 1.2 Node Expressions §8 Dynamic SHACL
  /// blank-node constraint parameter [blankNode].
  ///
  /// Returns `null` when [blankNode] should instead be validated under W3C
  /// SHACL 1.2 Core static parameter rules.
  CompiledExpressionResult? tryCompileDynamicParameter(
    ExpressionCompilerContext ctx,
    BlankNode blankNode, {
    required RdfSubject shapeId,
    required IriTerm predicate,
    required String coreSyntaxRuleId,
  });

  /// Compiles a standalone [expressionNode] from [expressionGraph] for
  /// `ShapesGraph.compileExpression`.
  ShaclNodeExpression compileStandaloneExpression({
    required Graph expressionGraph,
    required RdfTerm expressionNode,
    required Object ownerToken,
    required Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
    required bool Function(IriTerm predicate) isNodeExpressionPredicate,
    required Shape Function(
      RdfTerm shapeNode, {
      required RdfSubject ownerSubject,
      required IriTerm ownerPredicate,
      required String syntaxRuleId,
    })
    resolveOrCompileShape,
    required ShaclPath Function(
      RdfTerm rootNode, {
      required RdfSubject ownerSubject,
      required IriTerm ownerPredicate,
      required String nonSubjectRuleId,
    })
    compilePath,
    required List<RdfTerm> Function(
      RdfTerm head, {
      required RdfSubject ownerSubject,
      required IriTerm ownerPredicate,
      required String listRuleId,
      void Function(RdfSubject cell)? onCellVisited,
    })
    readShaclList,
    required void Function(BlankNode visited) onExpressionBlankNodeVisited,
    required ShaclQuotas quotas,
    required ShaclWarningCallback? onWarning,
  });
}

/// Minimal [NodeExpressionCompilerDelegate] for W3C SHACL 1.2 Core-only builds
/// (`ShapesGraph.compileCore`).
///
/// Compiles constant IRI, literal, and empty blank-node expressions while
/// throwing [ShaclUnsupportedProfileException] on complex node expressions,
/// dynamic constraint parameters, or SPARQL extension hooks without linking
/// the Node Expressions compiler or vocabulary catalogs.
final class CoreOnlyExpressionCompilerDelegate
    implements NodeExpressionCompilerDelegate {
  /// Creates a `const` [CoreOnlyExpressionCompilerDelegate].
  const CoreOnlyExpressionCompilerDelegate();

  /// Canonical `"true"^^xsd:boolean` literal accepted on `sh:deactivated`.
  static final Literal _kTrueBoolean = Literal.boolean(true);

  /// Canonical `"false"^^xsd:boolean` literal accepted on `sh:deactivated`.
  static final Literal _kFalseBoolean = Literal.boolean(false);

  @override
  bool get isCoreOnly => true;

  @override
  Map<IriTerm, CompiledCustomFunctionIr> discoverCustomFunctions(
    ExpressionCompilerContext ctx,
  ) => const <IriTerm, CompiledCustomFunctionIr>{};

  @override
  void seedReferencedShapes({
    required Graph graph,
    required Iterable<RdfSubject> newlyDiscoveredShapes,
    required bool includeCustomFunctionBodies,
    required Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
    required void Function(RdfSubject shapeSubject, int depth) seedShape,
    required ShaclQuotas quotas,
  }) {
    // Intentional no-op in Core-only builds (`0` Shnex references retained).
  }

  @override
  void compileCustomFunctionBodies(
    ExpressionCompilerContext ctx,
    Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
  ) {}

  @override
  CompiledExpressionResult compileExpressionSlot(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject ownerSubject,
    required IriTerm predicate,
    required bool isDeactivatedSlot,
  }) {
    if (exprNode is IriTerm) {
      if (isDeactivatedSlot) {
        throw ShaclIllFormedShapesGraphException(
          'sh:deactivated must evaluate to true or false.',
          syntaxRuleId: 'deactivated-datatype',
          subject: ownerSubject,
          predicate: predicate.iri,
        );
      }
      return CompiledExpressionResult(
        IriNodeExpression(exprNode),
        LocalExpressionFacts.empty,
      );
    }
    if (exprNode is Literal) {
      if (isDeactivatedSlot &&
          exprNode != _kTrueBoolean &&
          exprNode != _kFalseBoolean) {
        throw ShaclIllFormedShapesGraphException(
          'sh:deactivated literal must be "true"^^xsd:boolean or '
          '"false"^^xsd:boolean.',
          syntaxRuleId: 'deactivated-datatype',
          subject: ownerSubject,
          predicate: predicate.iri,
        );
      }
      return CompiledExpressionResult(
        LiteralNodeExpression(exprNode),
        LocalExpressionFacts.empty,
      );
    }
    if (exprNode is TripleTerm) {
      throw ShaclUnsupportedProfileException(
        'RDF 1.2 TripleTerm node expressions require SHACL 1.2 Node '
        'Expressions profile.',
        profile: ShaclExtensionProfile.nodeExpressions,
        subject: ownerSubject,
        predicate: predicate.iri,
      );
    }

    final bnode = exprNode as BlankNode;
    final outgoing = ctx.graph.match(subject: bnode).toList();
    if (outgoing.isEmpty) {
      if (isDeactivatedSlot) {
        throw ShaclIllFormedShapesGraphException(
          'Empty blank-node expression cannot satisfy sh:deactivated.',
          syntaxRuleId: 'deactivated-datatype',
          subject: ownerSubject,
          predicate: predicate.iri,
        );
      }
      ctx.markUsedCoreEmptyBlankNodeFallback();
      ctx.onWarning?.call(
        ShaclWarning(
          code: ShaclWarningCode.emptyBlankNodeExpression,
          message:
              'Zero-outgoing-triple blank node compiled as '
              'EmptyNodeExpression.',
          subject: ownerSubject,
          predicate: predicate.iri,
        ),
      );
      return const CompiledExpressionResult(
        EmptyNodeExpression(),
        LocalExpressionFacts.empty,
      );
    }

    _checkUnenabledQueryHooks(outgoing, ownerSubject, predicate);
    throw ShaclUnsupportedProfileException(
      'Non-empty blank-node expression requires SHACL 1.2 Node Expressions '
      'profile.',
      profile: ShaclExtensionProfile.nodeExpressions,
      subject: ownerSubject,
      predicate: predicate.iri,
    );
  }

  @override
  CompiledExpressionConstraintResult compileExpressionConstraint(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject shapeId,
  }) {
    throw ShaclUnsupportedProfileException(
      'Active sh:expression constraint requires SHACL 1.2 Node Expressions '
      'profile.',
      profile: ShaclExtensionProfile.nodeExpressions,
      subject: shapeId,
      predicate: Shacl.expression.iri,
    );
  }

  @override
  CompiledExpressionResult compileNodeByExpressionConstraint(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject shapeId,
  }) {
    throw ShaclUnsupportedProfileException(
      'Active sh:nodeByExpression constraint requires SHACL 1.2 Node '
      'Expressions profile.',
      profile: ShaclExtensionProfile.nodeExpressions,
      subject: shapeId,
      predicate: Shacl.nodeByExpression.iri,
    );
  }

  @override
  CompiledExpressionResult? tryCompileDynamicParameter(
    ExpressionCompilerContext ctx,
    BlankNode blankNode, {
    required RdfSubject shapeId,
    required IriTerm predicate,
    required String coreSyntaxRuleId,
  }) {
    final outgoing = ctx.graph.match(subject: blankNode).toList();
    _checkUnenabledQueryHooks(outgoing, shapeId, predicate);
    for (final t in outgoing) {
      if (ctx.isNodeExpressionPredicate(t.predicate)) {
        throw ShaclUnsupportedProfileException(
          'Dynamic expression-valued constraint parameter requires Dynamic '
          'SHACL profile.',
          profile: ShaclExtensionProfile.dynamicShacl,
          subject: shapeId,
          predicate: predicate.iri,
        );
      }
    }
    return null;
  }

  @override
  ShaclNodeExpression compileStandaloneExpression({
    required Graph expressionGraph,
    required RdfTerm expressionNode,
    required Object ownerToken,
    required Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
    required bool Function(IriTerm predicate) isNodeExpressionPredicate,
    required Shape Function(
      RdfTerm shapeNode, {
      required RdfSubject ownerSubject,
      required IriTerm ownerPredicate,
      required String syntaxRuleId,
    })
    resolveOrCompileShape,
    required ShaclPath Function(
      RdfTerm rootNode, {
      required RdfSubject ownerSubject,
      required IriTerm ownerPredicate,
      required String nonSubjectRuleId,
    })
    compilePath,
    required List<RdfTerm> Function(
      RdfTerm head, {
      required RdfSubject ownerSubject,
      required IriTerm ownerPredicate,
      required String listRuleId,
      void Function(RdfSubject cell)? onCellVisited,
    })
    readShaclList,
    required void Function(BlankNode visited) onExpressionBlankNodeVisited,
    required ShaclQuotas quotas,
    required ShaclWarningCallback? onWarning,
  }) {
    if (expressionNode is IriTerm) {
      return IriNodeExpression(expressionNode);
    }
    if (expressionNode is Literal) {
      return LiteralNodeExpression(expressionNode);
    }
    if (expressionNode is TripleTerm) {
      throw ShaclUnsupportedProfileException(
        'RDF 1.2 TripleTerm node expressions require SHACL 1.2 Node '
        'Expressions profile.',
        profile: ShaclExtensionProfile.nodeExpressions,
        subject: expressionNode,
      );
    }
    final bnode = expressionNode as BlankNode;
    final outgoing = expressionGraph.match(subject: bnode).toList();
    if (outgoing.isEmpty) {
      onExpressionBlankNodeVisited(bnode);
      onWarning?.call(
        ShaclWarning(
          code: ShaclWarningCode.emptyBlankNodeExpression,
          message:
              'Zero-outgoing-triple blank node compiled as '
              'EmptyNodeExpression.',
          subject: bnode,
        ),
      );
      return const EmptyNodeExpression();
    }
    _checkUnenabledQueryHooks(outgoing, bnode, null);
    throw ShaclUnsupportedProfileException(
      'Non-empty blank-node expression requires SHACL 1.2 Node Expressions '
      'profile.',
      profile: ShaclExtensionProfile.nodeExpressions,
      subject: bnode,
    );
  }

  /// Throws a [ShaclUnsupportedProfileException] for the SHACL SPARQL profile
  /// if [outgoing] declares `sh:select` or `sh:sparqlExpr` query hooks.
  static void _checkUnenabledQueryHooks(
    List<Triple> outgoing,
    RdfTerm subject,
    IriTerm? predicate,
  ) {
    for (final t in outgoing) {
      if (t.predicate == Shacl.select ||
          t.predicate == Shacl.sparqlExpr ||
          (t.predicate == Rdf.type &&
              (t.object == Shacl.selectExpression ||
                  t.object == Shacl.sparqlExprExpression))) {
        throw ShaclUnsupportedProfileException(
          'SPARQL expression requires SHACL 1.2 SPARQL profile.',
          profile: ShaclExtensionProfile.sparql,
          subject: subject,
          predicate: predicate?.iri ?? t.predicate.iri,
        );
      }
    }
  }
}
