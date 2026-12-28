/// Synchronous W3C SHACL 1.2 Core §6.12 shapes-graph compiler and zero-graph IR.
///
/// This library serves two roles:
/// 1. **Immutable Intermediate Representation:** Defines [CompiledShapesGraphIr]
///    and the closed 39-variant [CompiledCoreConstraint] hierarchy implementing
///    [ShaclConstraint]. Every RDF list, range bound, regular expression,
///    disjoint qualified sibling set, `rdfs:subClassOf` edge, and `sh:closed`
///    allowed-predicate table is pre-extracted at compile time so the compiled
///    IR retains **zero** references to the source [Graph].
/// 2. **`O(1)`-Call-Stack Multi-Pass Compiler:** [compileShapesGraph] delegates
///    to [_ShapesCompiler.compile], which transforms an assembled [Graph] in 12
///    deterministic synchronous passes without recursive Dart calls:
///    - *Stages 1–2 (Entry gates):* Enforces [ShaclQuotas.maxTotalShapesTriples]
///      plus graph-wide `entailment-nodeKind` and `dataGraph-nodeKind`.
///    - *Stage 3 (`rdfs:subClassOf` index):* Extracts direct superclass edges
///      and injects SHACL 1.2's built-in `sh:ShapeClass` axioms.
///    - *Stage 4 (Custom component pre-index):* Collects parameter predicates
///      declared via `sh:ConstraintComponent / sh:parameter / sh:path` so
///      custom components trigger shape discovery before failing closed.
///    - *Stage 5 (Demand-driven Core §3.1 discovery):* Breadth-first discovery
///      from shape-class instances, target subjects, and constraint/condition
///      subjects along shape-expecting edges—deliberately ignoring unreferenced
///      malformed `sh:*Path` subgraphs and data-only cyclic RDF lists.
///    - *Stage 6 (Pass 1 shell allocation & paths):* Classifies each discovered
///      subject into a [NodeShape] or [PropertyShape] shell and compiles
///      `sh:path` iteratively using post-order [_PathCompileFrame]s.
///    - *Stage 7 (Static qualified siblings):* Precomputes `siblingShapes(Q)`
///      across all `(P, sh:property, Q)` parents per Core §6.10.8.4.
///    - *Stage 8 (Pass 2 targets, conditions, constraints & sealing):* Enforces
///      Core §6.12 syntax rules, non-Core extension profile detection, Core
///      §1.2 `"true"^^xsd:boolean` flag semantics, and RDF 1.2 `rdf:reifies`
///      override aggregation, then freezes each shell via [sealCompiledShape].
///    - *Stages 9–10 (Raw-graph `sh:closed` & condition ancestors):* Extracts
///      `sh:closed sh:ByTypes` `collectProperties(T)` tables over raw triples
///      and Core §3.1.7 class-shape superclass condition ancestors.
///    - *Stages 11–12 (Topological peeling & well-formedness):* Runs `O(|V|+|E|)`
///      forward source peeling (bounding acyclic chain depth) and reverse sink
///      peeling (computing [CompiledShapesGraphIr.mayProduceFailureByShapeId]),
///      then records [CompiledShapesGraphIr.isCertainlyWellFormed].
library;

import 'dart:collection';

import 'package:rdf_dart/rdf_dart.dart';

import '../exception.dart';
import '../kernel/sparql_term_algebra.dart';
import '../kernel/xpath_regex.dart';
import '../model/shacl_ast.dart';
import '../quotas.dart';
import '../vocab/shacl_iris.dart';
import '../vocab/shacl_vocab.dart';

/// Namespace prefix for SHACL 1.2 Node Expressions (`shnex:`) predicates used
/// to detect Dynamic SHACL blank-node constraint parameters.
const String _kShnexNamespace = 'http://www.w3.org/ns/shacl-node-expr#';

/// Namespace prefix for SPARQL function (`sparql:`) node-expression predicates
/// used to detect Dynamic SHACL blank-node constraint parameters.
const String _kSparqlFuncNamespace = 'http://www.w3.org/ns/sparql#';

/// Mode of a compiled `sh:closed` constraint (`false`, `true`, or `sh:ByTypes`).
enum ClosedConstraintMode {
  /// `sh:closed false` (no-op).
  disabled,

  /// `sh:closed true` (allows pre-extracted direct `sh:property/sh:path` IRIs
  /// unioned with `sh:ignoredProperties`; `rdf:type` is not auto-allowed).
  direct,

  /// SHACL 1.2 `sh:closed sh:ByTypes` (allows `rdf:type`,
  /// `sh:ignoredProperties`, and `collectProperties(T)` for every direct
  /// `(v, rdf:type, T)` in `dataGraph`).
  byTypes,
}

/// Package-internal immutable compiled SHACL 1.2 Core shapes-graph intermediate
/// representation (retaining **zero** raw [Graph] references).
final class CompiledShapesGraphIr {
  /// Creates an immutable [CompiledShapesGraphIr].
  CompiledShapesGraphIr({
    required List<Shape> shapes,
    required Map<RdfSubject, Shape> shapesById,
    required Set<IriTerm> entailmentRegimes,
    required this.isCertainlyWellFormed,
    required Map<RdfSubject, bool> mayProduceFailureByShapeId,
    required Map<RdfTerm, Set<RdfTerm>> shapesGraphSuperClasses,
    required Map<RdfSubject, List<Shape>> expandedConditionAncestorsByShapeId,
    required Map<RdfSubject, Set<IriTerm>> directClosedPredicatesByShapeId,
    required Map<RdfTerm, Set<IriTerm>> byTypesAllowedPredicatesByType,
  }) : shapes = List<Shape>.unmodifiable(shapes),
       shapesById = Map<RdfSubject, Shape>.unmodifiable(shapesById),
       entailmentRegimes = Set<IriTerm>.unmodifiable(entailmentRegimes),
       mayProduceFailureByShapeId = Map<RdfSubject, bool>.unmodifiable(
         mayProduceFailureByShapeId,
       ),
       shapesGraphSuperClasses = Map<RdfTerm, Set<RdfTerm>>.unmodifiable(
         shapesGraphSuperClasses,
       ),
       expandedConditionAncestorsByShapeId =
           Map<RdfSubject, List<Shape>>.unmodifiable(
             expandedConditionAncestorsByShapeId,
           ),
       directClosedPredicatesByShapeId =
           Map<RdfSubject, Set<IriTerm>>.unmodifiable(
             directClosedPredicatesByShapeId,
           ),
       byTypesAllowedPredicatesByType = Map<RdfTerm, Set<IriTerm>>.unmodifiable(
         byTypesAllowedPredicatesByType,
       );

  /// All discovered shapes in deterministic discovery order.
  final List<Shape> shapes;

  /// `O(1)` lookup table from shape identifier to compiled [Shape].
  final Map<RdfSubject, Shape> shapesById;

  /// Distinct `sh:entailment` regime IRIs declared anywhere in the shapes graph.
  final Set<IriTerm> entailmentRegimes;

  /// Whether compilation confirmed zero unreferenced `sh:*Path` triples and
  /// zero `EmptyNodeExpression` blank-node fallbacks.
  final bool isCertainlyWellFormed;

  /// Reverse cycle-reachability flag per shape (`false` when the forward
  /// dependency subgraph from the shape is guaranteed cycle-free).
  final Map<RdfSubject, bool> mayProduceFailureByShapeId;

  /// Direct `sub -> {super}` `rdfs:subClassOf` adjacency map extracted from the
  /// shapes graph (including `sh:ShapeClass -> {rdfs:Class, sh:NodeShape}`).
  final Map<RdfTerm, Set<RdfTerm>> shapesGraphSuperClasses;

  /// Precomputed Core §3.1.7 class-shape superclass condition shapes for any
  /// compiled condition shape `C` that is an instance of both `sh:NodeShape`
  /// and `rdfs:Class` in the shapes graph.
  final Map<RdfSubject, List<Shape>> expandedConditionAncestorsByShapeId;

  /// Pre-extracted direct `(S, sh:property, ?ps) + (?ps, sh:path, ?predIri)`
  /// predicate IRIs per shape `S` declaring `sh:closed true`.
  final Map<RdfSubject, Set<IriTerm>> directClosedPredicatesByShapeId;

  /// Pre-extracted `collectProperties(T)` allowed predicate IRIs per type `T`
  /// in the shapes graph when `sh:closed sh:ByTypes` is used.
  final Map<RdfTerm, Set<IriTerm>> byTypesAllowedPredicatesByType;
}

// ============================================================================
// Sealed Package-Internal 39-Variant CompiledCoreConstraint Hierarchy
// ============================================================================

/// Closed package-internal hierarchy of all `39` W3C SHACL 1.2 Core constraint
/// components.
///
/// The validation engine dispatches exhaustively over these `39` subtypes: `27`
/// local constraints evaluated directly in `constraint_validators.dart` and
/// `12` shape-delegating or focus-level constraints driven by the iterative task
/// stack in `validation_engine.dart`.
sealed class CompiledCoreConstraint implements ShaclConstraint {
  /// Creates a [CompiledCoreConstraint].
  CompiledCoreConstraint({
    required this.constraintComponent,
    required this.severityOverride,
    required List<Literal> messageOverrides,
    required List<ShaclNodeExpression> deactivatedOverrides,
  }) : messageOverrides = List<Literal>.unmodifiable(messageOverrides),
       deactivatedOverrides = List<ShaclNodeExpression>.unmodifiable(
         deactivatedOverrides,
       );

  @override
  final IriTerm constraintComponent;

  @override
  final ShaclSeverity? severityOverride;

  @override
  final List<Literal> messageOverrides;

  @override
  final List<ShaclNodeExpression> deactivatedOverrides;
}

/// Compiled `sh:ClassConstraintComponent` (Core §6.10.1.1).
///
/// Supports both single class IRIs (including `rdf:nil` as a class IRI) and
/// SHACL 1.2 blank-node `SHACL-list`s of class IRIs evaluated with `OR` union
/// semantics.
final class ClassCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [ClassCoreConstraint].
  ClassCoreConstraint({
    required List<IriTerm> classes,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : classes = List<IriTerm>.unmodifiable(classes),
       super(constraintComponent: Shacl.classConstraintComponent);

  /// Allowed `sh:class` target class IRIs (`OR` union when multiple in list).
  final List<IriTerm> classes;
}

/// Compiled `sh:DatatypeConstraintComponent` (Core §6.10.1.2).
///
/// Supports both single datatype IRIs and SHACL 1.2 blank-node `SHACL-list`s of
/// datatype IRIs evaluated with `OR` union semantics alongside ill-typed XSD
/// literal rejection.
final class DatatypeCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [DatatypeCoreConstraint].
  DatatypeCoreConstraint({
    required List<IriTerm> datatypes,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : datatypes = List<IriTerm>.unmodifiable(datatypes),
       super(constraintComponent: Shacl.datatypeConstraintComponent);

  /// Allowed `sh:datatype` IRIs (`OR` union when multiple in list).
  final List<IriTerm> datatypes;
}

/// Compiled `sh:NodeKindConstraintComponent` (Core §6.10.1.3).
///
/// Composite kinds (`sh:BlankNodeOrIRI`, `sh:BlankNodeOrLiteral`,
/// `sh:IRIOrLiteral`) and SHACL 1.2 `SHACL-list`s of atomic kinds are
/// normalized at compile time into [allowedAtomicKinds] over the 4 atomic RDF
/// 1.2 kinds (`sh:BlankNode`, `sh:IRI`, `sh:Literal`, `sh:TripleTerm`).
final class NodeKindCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [NodeKindCoreConstraint].
  NodeKindCoreConstraint({
    required Set<IriTerm> allowedAtomicKinds,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : allowedAtomicKinds = Set<IriTerm>.unmodifiable(allowedAtomicKinds),
       super(constraintComponent: Shacl.nodeKindConstraintComponent);

  /// Expanded set of allowed atomic `sh:NodeKind` IRIs.
  final Set<IriTerm> allowedAtomicKinds;
}

/// Compiled `sh:MinCountConstraintComponent`.
final class MinCountCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MinCountCoreConstraint].
  MinCountCoreConstraint({
    required this.minCount,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.minCountConstraintComponent);

  /// Minimum distinct value-node count.
  final BigInt minCount;
}

/// Compiled `sh:MaxCountConstraintComponent`.
final class MaxCountCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MaxCountCoreConstraint].
  MaxCountCoreConstraint({
    required this.maxCount,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.maxCountConstraintComponent);

  /// Maximum distinct value-node count.
  final BigInt maxCount;
}

/// Compiled `sh:MinExclusiveConstraintComponent`.
final class MinExclusiveCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MinExclusiveCoreConstraint].
  MinExclusiveCoreConstraint({
    required this.bound,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.minExclusiveConstraintComponent);

  /// Pre-decoded exclusive lower bound.
  final CompiledRangeBound bound;
}

/// Compiled `sh:MinInclusiveConstraintComponent`.
final class MinInclusiveCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MinInclusiveCoreConstraint].
  MinInclusiveCoreConstraint({
    required this.bound,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.minInclusiveConstraintComponent);

  /// Pre-decoded inclusive lower bound.
  final CompiledRangeBound bound;
}

/// Compiled `sh:MaxExclusiveConstraintComponent`.
final class MaxExclusiveCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MaxExclusiveCoreConstraint].
  MaxExclusiveCoreConstraint({
    required this.bound,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.maxExclusiveConstraintComponent);

  /// Pre-decoded exclusive upper bound.
  final CompiledRangeBound bound;
}

/// Compiled `sh:MaxInclusiveConstraintComponent`.
final class MaxInclusiveCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MaxInclusiveCoreConstraint].
  MaxInclusiveCoreConstraint({
    required this.bound,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.maxInclusiveConstraintComponent);

  /// Pre-decoded inclusive upper bound.
  final CompiledRangeBound bound;
}

/// Compiled `sh:MinLengthConstraintComponent`.
final class MinLengthCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MinLengthCoreConstraint].
  MinLengthCoreConstraint({
    required this.minLength,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.minLengthConstraintComponent);

  /// Minimum SPARQL `STRLEN` Unicode code-point length.
  final BigInt minLength;
}

/// Compiled `sh:MaxLengthConstraintComponent`.
final class MaxLengthCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MaxLengthCoreConstraint].
  MaxLengthCoreConstraint({
    required this.maxLength,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.maxLengthConstraintComponent);

  /// Maximum SPARQL `STRLEN` Unicode code-point length.
  final BigInt maxLength;
}

/// Compiled `sh:PatternConstraintComponent`.
final class PatternCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [PatternCoreConstraint].
  PatternCoreConstraint({
    required this.regex,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.patternConstraintComponent);

  /// Pre-compiled XPath 3.1 regular expression matcher.
  final CompiledXPathRegex regex;
}

/// Compiled `sh:SingleLineConstraintComponent`.
final class SingleLineCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [SingleLineCoreConstraint].
  SingleLineCoreConstraint({
    required this.singleLine,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.singleLineConstraintComponent);

  /// Whether multi-line literal values are forbidden.
  final bool singleLine;
}

/// Compiled `sh:LanguageInConstraintComponent`.
final class LanguageInCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [LanguageInCoreConstraint].
  LanguageInCoreConstraint({
    required List<String> ranges,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : ranges = List<String>.unmodifiable(ranges),
       super(constraintComponent: Shacl.languageInConstraintComponent);

  /// Allowed BCP-47 language prefix ranges.
  final List<String> ranges;
}

/// Compiled `sh:UniqueLangConstraintComponent`.
final class UniqueLangCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [UniqueLangCoreConstraint].
  UniqueLangCoreConstraint({
    required this.uniqueLang,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.uniqueLangConstraintComponent);

  /// Whether duplicate `(LanguageTag, BaseDirection?)` tags are forbidden.
  final bool uniqueLang;
}

/// Compiled `sh:MemberShapeConstraintComponent`.
final class MemberShapeCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MemberShapeCoreConstraint].
  MemberShapeCoreConstraint({
    required this.memberShape,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.memberShapeConstraintComponent);

  /// Node shape validated against each list member.
  final NodeShape memberShape;
}

/// Compiled `sh:MinListLengthConstraintComponent`.
final class MinListLengthCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MinListLengthCoreConstraint].
  MinListLengthCoreConstraint({
    required this.minListLength,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.minListLengthConstraintComponent);

  /// Minimum `SHACL-list` member count (`>= 0`).
  final BigInt minListLength;
}

/// Compiled `sh:MaxListLengthConstraintComponent`.
final class MaxListLengthCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [MaxListLengthCoreConstraint].
  MaxListLengthCoreConstraint({
    required this.maxListLength,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.maxListLengthConstraintComponent);

  /// Maximum `SHACL-list` member count (`>= 0`).
  final BigInt maxListLength;
}

/// Compiled `sh:UniqueMembersConstraintComponent`.
final class UniqueMembersCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [UniqueMembersCoreConstraint].
  UniqueMembersCoreConstraint({
    required this.uniqueMembers,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.uniqueMembersConstraintComponent);

  /// Whether duplicate RDF list members are forbidden.
  final bool uniqueMembers;
}

/// Compiled `sh:EqualsConstraintComponent`.
final class EqualsCoreConstraint extends CompiledCoreConstraint {
  /// Creates an [EqualsCoreConstraint].
  EqualsCoreConstraint({
    required this.otherPath,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.equalsConstraintComponent);

  /// Comparison property path evaluated from the focus node.
  final ShaclPath otherPath;
}

/// Compiled `sh:DisjointConstraintComponent`.
final class DisjointCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [DisjointCoreConstraint].
  DisjointCoreConstraint({
    required this.otherPath,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.disjointConstraintComponent);

  /// Disjoint property path evaluated from the focus node.
  final ShaclPath otherPath;
}

/// Compiled `sh:SubsetOfConstraintComponent`.
final class SubsetOfCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [SubsetOfCoreConstraint].
  SubsetOfCoreConstraint({
    required this.otherPath,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.subsetOfConstraintComponent);

  /// Superset property path evaluated from the focus node.
  final ShaclPath otherPath;
}

/// Compiled `sh:LessThanConstraintComponent`.
final class LessThanCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [LessThanCoreConstraint].
  LessThanCoreConstraint({
    required this.otherPath,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.lessThanConstraintComponent);

  /// Upper-bound property path evaluated from the focus node.
  final ShaclPath otherPath;
}

/// Compiled `sh:LessThanOrEqualsConstraintComponent`.
final class LessThanOrEqualsCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [LessThanOrEqualsCoreConstraint].
  LessThanOrEqualsCoreConstraint({
    required this.otherPath,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.lessThanOrEqualsConstraintComponent);

  /// Inclusive upper-bound property path evaluated from the focus node.
  final ShaclPath otherPath;
}

/// Compiled `sh:NotConstraintComponent`.
final class NotCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [NotCoreConstraint].
  NotCoreConstraint({
    required this.shape,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.notConstraintComponent);

  /// Negated target shape.
  final Shape shape;
}

/// Compiled `sh:AndConstraintComponent`.
final class AndCoreConstraint extends CompiledCoreConstraint {
  /// Creates an [AndCoreConstraint].
  AndCoreConstraint({
    required List<Shape> shapes,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : shapes = List<Shape>.unmodifiable(shapes),
       super(constraintComponent: Shacl.andConstraintComponent);

  /// Conjunction member shapes.
  final List<Shape> shapes;
}

/// Compiled `sh:OrConstraintComponent`.
final class OrCoreConstraint extends CompiledCoreConstraint {
  /// Creates an [OrCoreConstraint].
  OrCoreConstraint({
    required List<Shape> shapes,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : shapes = List<Shape>.unmodifiable(shapes),
       super(constraintComponent: Shacl.orConstraintComponent);

  /// Disjunction member shapes.
  final List<Shape> shapes;
}

/// Compiled `sh:XoneConstraintComponent`.
final class XoneCoreConstraint extends CompiledCoreConstraint {
  /// Creates an [XoneCoreConstraint].
  XoneCoreConstraint({
    required List<Shape> shapes,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : shapes = List<Shape>.unmodifiable(shapes),
       super(constraintComponent: Shacl.xoneConstraintComponent);

  /// Exclusive-disjunction member shapes.
  final List<Shape> shapes;
}

/// Compiled `sh:NodeConstraintComponent`.
final class NodeCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [NodeCoreConstraint].
  NodeCoreConstraint({
    required this.shape,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.nodeConstraintComponent);

  /// Required [NodeShape] for each value node.
  final NodeShape shape;
}

/// Compiled `sh:PropertyConstraintComponent`.
final class PropertyCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [PropertyCoreConstraint].
  PropertyCoreConstraint({
    required this.shape,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.propertyConstraintComponent);

  /// Referenced [PropertyShape] evaluated from each value node.
  final PropertyShape shape;
}

/// Compiled `sh:SomeValueConstraintComponent`.
final class SomeValueCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [SomeValueCoreConstraint].
  SomeValueCoreConstraint({
    required this.shape,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.someValueConstraintComponent);

  /// Shape that at least one value node must satisfy.
  final Shape shape;
}

/// Compiled `sh:QualifiedMinCountConstraintComponent`.
final class QualifiedMinCountCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [QualifiedMinCountCoreConstraint].
  QualifiedMinCountCoreConstraint({
    required this.valueShape,
    required this.minCount,
    required this.disjoint,
    required List<Shape> siblingShapes,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : siblingShapes = List<Shape>.unmodifiable(siblingShapes),
       super(constraintComponent: Shacl.qualifiedMinCountConstraintComponent);

  /// Shape qualifying counted value nodes.
  final Shape valueShape;

  /// Minimum count of qualifying value nodes.
  final BigInt minCount;

  /// Whether qualifying value nodes must not conform to [siblingShapes].
  final bool disjoint;

  /// Precomputed static disjoint sibling shapes (`empty` when `!disjoint`).
  final List<Shape> siblingShapes;
}

/// Compiled `sh:QualifiedMaxCountConstraintComponent`.
final class QualifiedMaxCountCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [QualifiedMaxCountCoreConstraint].
  QualifiedMaxCountCoreConstraint({
    required this.valueShape,
    required this.maxCount,
    required this.disjoint,
    required List<Shape> siblingShapes,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : siblingShapes = List<Shape>.unmodifiable(siblingShapes),
       super(constraintComponent: Shacl.qualifiedMaxCountConstraintComponent);

  /// Shape qualifying counted value nodes.
  final Shape valueShape;

  /// Maximum count of qualifying value nodes.
  final BigInt maxCount;

  /// Whether qualifying value nodes must not conform to [siblingShapes].
  final bool disjoint;

  /// Precomputed static disjoint sibling shapes (`empty` when `!disjoint`).
  final List<Shape> siblingShapes;
}

/// Compiled `sh:ReifierShapeConstraintComponent`.
final class ReifierShapeCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [ReifierShapeCoreConstraint].
  ReifierShapeCoreConstraint({
    required this.reifierShape,
    required this.reificationRequired,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.reifierShapeConstraintComponent);

  /// Node shape validated against each RDF 1.2 reifier of `(focus, path, v)`.
  final NodeShape reifierShape;

  /// Whether at least one `rdf:reifies` reifier is required per value node.
  final bool reificationRequired;
}

/// Compiled `sh:ClosedConstraintComponent`.
final class ClosedCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [ClosedCoreConstraint].
  ClosedCoreConstraint({
    required this.mode,
    required Set<IriTerm> ignoredProperties,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : ignoredProperties = Set<IriTerm>.unmodifiable(ignoredProperties),
       super(constraintComponent: Shacl.closedConstraintComponent);

  /// Closure mode (`disabled`, `direct`, or `byTypes`).
  final ClosedConstraintMode mode;

  /// Additional allowed predicate IRIs from `sh:ignoredProperties`.
  final Set<IriTerm> ignoredProperties;
}

/// Compiled `sh:HasValueConstraintComponent`.
final class HasValueCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [HasValueCoreConstraint].
  HasValueCoreConstraint({
    required this.expectedValue,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.hasValueConstraintComponent);

  /// Required RDF term that must appear among the value nodes.
  final RdfTerm expectedValue;
}

/// Compiled `sh:InConstraintComponent`.
final class InCoreConstraint extends CompiledCoreConstraint {
  /// Creates an [InCoreConstraint].
  InCoreConstraint({
    required Set<RdfTerm> allowedValues,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : allowedValues = Set<RdfTerm>.unmodifiable(allowedValues),
       super(constraintComponent: Shacl.inConstraintComponent);

  /// Closed set of allowed RDF terms for every value node.
  final Set<RdfTerm> allowedValues;
}

/// Compiled `sh:RootClassConstraintComponent`.
final class RootClassCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [RootClassCoreConstraint].
  RootClassCoreConstraint({
    required List<IriTerm> rootClasses,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : rootClasses = List<IriTerm>.unmodifiable(rootClasses),
       super(constraintComponent: Shacl.rootClassConstraintComponent);

  /// Allowed `rdfs:subClassOf*` root class IRIs (`OR` union when multiple).
  final List<IriTerm> rootClasses;
}

/// Compiled `sh:UniqueValuesForConstraintComponent`.
final class UniqueValuesForCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [UniqueValuesForCoreConstraint].
  UniqueValuesForCoreConstraint({
    required List<IriTerm> properties,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : properties = List<IriTerm>.unmodifiable(properties),
       super(constraintComponent: Shacl.uniqueValuesForConstraintComponent);

  /// Ordered composite-key property IRIs.
  final List<IriTerm> properties;
}

// ============================================================================
// Purely Synchronous O(1)-Stack Core §6.12 Compiler Entry Point
// ============================================================================

/// Compiles [shapesGraph] synchronously into an immutable, zero-retained-graph
/// [CompiledShapesGraphIr].
CompiledShapesGraphIr compileShapesGraph(
  Graph shapesGraph, {
  CompileOptions options = const CompileOptions(),
}) => _ShapesCompiler(shapesGraph, options).compile();

/// Built-in W3C SHACL 1.2 Core and official extension `sh:ConstraintComponent`
/// IRIs excluded when indexing user-defined custom constraint components.
final Set<IriTerm> _kBuiltInConstraintComponents = <IriTerm>{
  Shacl.andConstraintComponent,
  Shacl.classConstraintComponent,
  Shacl.closedConstraintComponent,
  Shacl.datatypeConstraintComponent,
  Shacl.disjointConstraintComponent,
  Shacl.equalsConstraintComponent,
  Shacl.expressionConstraintComponent,
  Shacl.hasValueConstraintComponent,
  Shacl.inConstraintComponent,
  Shacl.languageInConstraintComponent,
  Shacl.lessThanConstraintComponent,
  Shacl.lessThanOrEqualsConstraintComponent,
  Shacl.maxCountConstraintComponent,
  Shacl.maxExclusiveConstraintComponent,
  Shacl.maxInclusiveConstraintComponent,
  Shacl.maxLengthConstraintComponent,
  Shacl.maxListLengthConstraintComponent,
  Shacl.memberShapeConstraintComponent,
  Shacl.minCountConstraintComponent,
  Shacl.minExclusiveConstraintComponent,
  Shacl.minInclusiveConstraintComponent,
  Shacl.minLengthConstraintComponent,
  Shacl.minListLengthConstraintComponent,
  Shacl.nodeByExpressionConstraintComponent,
  Shacl.nodeConstraintComponent,
  Shacl.nodeKindConstraintComponent,
  Shacl.notConstraintComponent,
  Shacl.orConstraintComponent,
  Shacl.patternConstraintComponent,
  Shacl.propertyConstraintComponent,
  Shacl.qualifiedMaxCountConstraintComponent,
  Shacl.qualifiedMinCountConstraintComponent,
  Shacl.reifierShapeConstraintComponent,
  Shacl.rootClassConstraintComponent,
  Shacl.singleLineConstraintComponent,
  Shacl.someValueConstraintComponent,
  Shacl.sparqlConstraintComponent,
  Shacl.subsetOfConstraintComponent,
  Shacl.uniqueLangConstraintComponent,
  Shacl.uniqueMembersConstraintComponent,
  Shacl.uniqueValuesForConstraintComponent,
  Shacl.xoneConstraintComponent,
};

/// Shape-target predicates whose subjects are discovered as shapes under Core
/// §3.1 rule (b).
final Set<IriTerm> _kTargetPredicates = <IriTerm>{
  Shacl.targetNode,
  Shacl.targetClass,
  Shacl.targetSubjectsOf,
  Shacl.targetObjectsOf,
  Shacl.targetWhere,
  Shacl.target,
};

/// All `44` W3C SHACL 1.2 Core constraint parameter predicates whose subjects
/// are discovered as shapes under Core §3.1 rule (c).
final Set<IriTerm> _kCoreParameterPredicates = <IriTerm>{
  Shacl.class_,
  Shacl.datatype,
  Shacl.nodeKind,
  Shacl.minCount,
  Shacl.maxCount,
  Shacl.minExclusive,
  Shacl.minInclusive,
  Shacl.maxExclusive,
  Shacl.maxInclusive,
  Shacl.minLength,
  Shacl.maxLength,
  Shacl.pattern,
  Shacl.flags,
  Shacl.singleLine,
  Shacl.languageIn,
  Shacl.uniqueLang,
  Shacl.memberShape,
  Shacl.minListLength,
  Shacl.maxListLength,
  Shacl.uniqueMembers,
  Shacl.equals,
  Shacl.disjoint,
  Shacl.subsetOf,
  Shacl.lessThan,
  Shacl.lessThanOrEquals,
  Shacl.not,
  Shacl.and,
  Shacl.or,
  Shacl.xone,
  Shacl.node,
  Shacl.property,
  Shacl.someValue,
  Shacl.qualifiedValueShape,
  Shacl.qualifiedMinCount,
  Shacl.qualifiedMaxCount,
  Shacl.qualifiedValueShapesDisjoint,
  Shacl.reifierShape,
  Shacl.reificationRequired,
  Shacl.closed,
  Shacl.ignoredProperties,
  Shacl.hasValue,
  Shacl.in_,
  Shacl.rootClass,
  Shacl.uniqueValuesFor,
};

/// The `10` parameter predicates belonging to multi-parameter Core constraint
/// components (`sh:pattern`/`sh:flags`, `sh:closed`/`sh:ignoredProperties`,
/// `sh:qualifiedValueShape`/`sh:qualifiedMinCount`/`sh:qualifiedMaxCount`/
/// `sh:qualifiedValueShapesDisjoint`, and
/// `sh:reifierShape`/`sh:reificationRequired`), each restricted to at most one
/// value per shape by Core §3.1.1 (`multiple-parameters`).
final Set<IriTerm> _kMultiParamComponentPredicates = <IriTerm>{
  Shacl.pattern,
  Shacl.flags,
  Shacl.closed,
  Shacl.ignoredProperties,
  Shacl.qualifiedValueShape,
  Shacl.qualifiedMinCount,
  Shacl.qualifiedMaxCount,
  Shacl.qualifiedValueShapesDisjoint,
  Shacl.reifierShape,
  Shacl.reificationRequired,
};

/// All `7` valid `sh:NodeKind` IRIs accepted as a direct IRI object of
/// `sh:nodeKind` (4 atomic kinds + 3 pairwise union kinds).
final Set<IriTerm> _kAllSevenNodeKinds = <IriTerm>{
  Shacl.nodeKindBlankNode,
  Shacl.nodeKindIri,
  Shacl.nodeKindLiteral,
  Shacl.nodeKindBlankNodeOrIri,
  Shacl.nodeKindBlankNodeOrLiteral,
  Shacl.nodeKindIriOrLiteral,
  Shacl.nodeKindTripleTerm,
};

/// The `4` atomic RDF 1.2 `sh:NodeKind` IRIs permitted inside a blank-node
/// `SHACL-list` object of `sh:nodeKind`.
final Set<IriTerm> _kFourAtomicNodeKinds = <IriTerm>{
  Shacl.nodeKindBlankNode,
  Shacl.nodeKindIri,
  Shacl.nodeKindLiteral,
  Shacl.nodeKindTripleTerm,
};

/// The `5` SHACL property-path operator predicates (`sh:alternativePath`,
/// `sh:inversePath`, `sh:zeroOrMorePath`, `sh:oneOrMorePath`,
/// `sh:zeroOrOnePath`).
final Set<IriTerm> _kPathOperatorPredicates = <IriTerm>{
  Shacl.alternativePath,
  Shacl.inversePath,
  Shacl.zeroOrMorePath,
  Shacl.oneOrMorePath,
  Shacl.zeroOrOnePath,
};

/// Aggregated RDF 1.2 `rdf:reifies` constraint-level overrides resolved across
/// a constraint instance's parameter-triple set `T`.
final class _ReifierOverrides {
  const _ReifierOverrides({
    required this.severity,
    required this.messages,
    required this.deactivated,
  });

  /// Optional single `sh:severity` override across all reifiers of `T`
  /// (`severity-reifier-maxCount`).
  final ShaclSeverity? severity;

  /// Union of all `sh:message` literals across all reifiers of `T`.
  final List<Literal> messages;

  /// All `sh:deactivated` expressions attached to reifiers of `T` (at most one
  /// per parameter triple in `T` per `deactivated-reifier-maxCount`).
  final List<ShaclNodeExpression> deactivated;
}

/// Stateful single-invocation Core §6.12 compiler transforming a raw shapes
/// [Graph] [g] into an immutable [CompiledShapesGraphIr].
///
/// The [_ShapesCompiler] instance itself is discarded as soon as [compile]
/// returns so that neither [g] nor temporary discovery caches remain reachable.
final class _ShapesCompiler {
  _ShapesCompiler(this.g, this.options)
    : quotas = options.quotas,
      onWarning = options.onWarning,
      _rdfNilClean =
          g.objectsOf(Rdf.nil, Rdf.first).isEmpty &&
          g.objectsOf(Rdf.nil, Rdf.rest).isEmpty;

  /// Assembled source shapes graph read during compilation and released on exit.
  final Graph g;

  /// Caller-supplied compilation options (quotas and optional warning sink).
  final CompileOptions options;

  /// Active compile-time quota configuration (`options.quotas`).
  final ShaclQuotas quotas;

  /// Optional non-fatal warning sink (`options.onWarning`).
  final ShaclWarningCallback? onWarning;

  /// Whether `rdf:nil` is free of illegal `rdf:first` and `rdf:rest` outgoing
  /// triples in [g] (precomputed once in `O(1)` for `SHACL-list` checks).
  final bool _rdfNilClean;

  /// Direct `sub -> {super}` `rdfs:subClassOf` adjacency map extracted from [g].
  final Map<RdfTerm, Set<RdfTerm>> _superClasses = <RdfTerm, Set<RdfTerm>>{};

  /// Memoized reflexive-transitive `rdfs:subClassOf*` subclass sets keyed by
  /// target superclass IRI.
  final Map<IriTerm, Set<RdfTerm>> _subClassesCache = <IriTerm, Set<RdfTerm>>{};

  /// Parameter predicate IRIs declared on non-built-in `sh:ConstraintComponent`
  /// instances in [g].
  final Set<IriTerm> _customComponentPredicates = <IriTerm>{};

  /// Ordered set of shape subjects discovered during Core §3.1 demand-driven
  /// shape discovery.
  final Set<RdfSubject> _discoveredShapeIds = <RdfSubject>{};

  /// Pass 1 shape shells (`NodeShape` or `PropertyShape`) keyed by shape ID,
  /// allowing cyclic shape references to link prior to Pass 2 sealing.
  final Map<RdfSubject, Shape> _shells = <RdfSubject, Shape>{};

  /// Memoized compiled [ShaclPath] nodes keyed by blank-node subject so shared
  /// diamond path DAGs compile once without tripping cycle detection.
  final Map<BlankNode, ShaclPath> _compiledBlankPaths =
      <BlankNode, ShaclPath>{};

  /// Blank-node and list-cell subjects touched during property-path compilation,
  /// compared against all `sh:*Path` triples in Stage 12 to compute
  /// [CompiledShapesGraphIr.isCertainlyWellFormed].
  final Set<RdfSubject> _compiledPathSubjects = <RdfSubject>{};

  /// Whether any zero-outgoing-triple blank node fell back to
  /// [EmptyNodeExpression] (which lowers [CompiledShapesGraphIr.isCertainlyWellFormed]
  /// to `false`).
  bool _usedEmptyBlankNodeFallback = false;

  /// Executes all 12 synchronous compilation stages over [g] and returns the
  /// frozen [CompiledShapesGraphIr].
  CompiledShapesGraphIr compile() {
    // 1. Entry quota check.
    if (g.length > quotas.maxTotalShapesTriples) {
      throw ShaclQuotaException(
        'Shapes graph length (${g.length}) exceeds '
        'maxTotalShapesTriples (${quotas.maxTotalShapesTriples}).',
        kind: ShaclQuotaKind.maxTotalShapesTriples,
        limit: quotas.maxTotalShapesTriples,
        observed: g.length,
      );
    }

    // 2. Graph-level `entailment-nodeKind` and `dataGraph-nodeKind`.
    final entailmentRegimes = <IriTerm>{};
    for (final t in g.match(predicate: Shacl.entailment)) {
      final obj = t.object;
      if (obj is! IriTerm) {
        _illFormed(
          'sh:entailment value must be an IRI.',
          rule: 'entailment-nodeKind',
          subject: t.subject,
          predicate: Shacl.entailment,
        );
      }
      entailmentRegimes.add(obj);
    }
    for (final t in g.match(predicate: Shacl.dataGraph)) {
      if (t.object is! IriTerm) {
        _illFormed(
          'sh:dataGraph value must be an IRI.',
          rule: 'dataGraph-nodeKind',
          subject: t.subject,
          predicate: Shacl.dataGraph,
        );
      }
    }

    // 3. Pre-extract shapes-graph `rdfs:subClassOf` adjacency map (including
    // SHACL 1.2 built-in `sh:ShapeClass rdfs:subClassOf rdfs:Class, sh:NodeShape`).
    for (final t in g.match(predicate: Rdfs.subClassOf)) {
      (_superClasses[t.subject] ??= <RdfTerm>{}).add(t.object);
    }
    (_superClasses[Shacl.classShapeClass] ??= <RdfTerm>{})
      ..add(Rdfs.rdfsClass)
      ..add(Shacl.classNodeShape);

    final frozenSuperClasses = <RdfTerm, Set<RdfTerm>>{
      for (final e in _superClasses.entries)
        e.key: Set<RdfTerm>.unmodifiable(e.value),
    };

    // 4. Pre-index custom `sh:ConstraintComponent` parameter predicates.
    _indexCustomConstraintComponents();

    // 5. Demand-driven Core §3.1 / §6.12 shape discovery.
    _discoverShapes();

    // 6. Pass 1: Classify shapes (`NodeShape` vs `PropertyShape`), validate
    // shape-level metadata & `sh:path`, and create shells.
    for (final id in _discoveredShapeIds) {
      _shells[id] = _compileShapeShell(id);
    }

    // 7. Precompute static `siblingShapes(Q)` for `sh:qualifiedValueShapesDisjoint`.
    final siblingShapeIdsByPropShape = _computeStaticQualifiedSiblingIds();

    // 8. Pass 2: Compile targets, conditions, extension-hook checks, and all
    // 39 Core constraint components, then seal immutable collections.
    var usesByTypesClosed = false;
    final directClosedPredicates = <RdfSubject, Set<IriTerm>>{};

    for (final entry in _shells.entries) {
      final id = entry.key;
      final shell = entry.value;
      _checkActiveExtensionHooksAndUnknownPredicates(id);

      final targets = _compileShapeTargets(id);
      final conditions = _compileShapeConditions(id);
      final constraints = _compileShapeConstraints(
        id,
        shell,
        siblingShapeIdsByPropShape,
        onClosedMode: (mode) {
          if (mode == ClosedConstraintMode.direct) {
            directClosedPredicates[id] = _extractRawDirectPropertyIris(id);
          } else if (mode == ClosedConstraintMode.byTypes) {
            usesByTypesClosed = true;
          }
        },
      );

      sealCompiledShape(
        shell,
        targets: targets,
        conditions: conditions,
        constraints: constraints,
      );
    }

    // 9. Pre-extract `sh:closed sh:ByTypes` `collectProperties(T)` over raw
    // shapes-graph triples (independent of `sh:deactivated` and `sh:condition`).
    final byTypesMap = usesByTypesClosed
        ? _extractAllByTypesAllowedProperties()
        : const <RdfTerm, Set<IriTerm>>{};

    // 10. Precompute Core §3.1.7 class-shape superclass condition ancestors.
    final expandedConditionAncestors = _computeExpandedConditionAncestors();

    // 11. Compute `mayProduceFailure` via O(|V| + |E|) reverse out-degree-0
    // sink peeling.
    final mayProduceFailure = _computeMayProduceFailure(
      expandedConditionAncestors,
    );

    // 12. Check O(1) `shapesGraphWellFormed` certainty (no uncompiled
    // `sh:*Path` triples and no `EmptyNodeExpression` fallbacks).
    var hasUncompiledPathTriples = false;
    for (final pathPred in _kPathOperatorPredicates) {
      for (final t in g.match(predicate: pathPred)) {
        if (!_compiledPathSubjects.contains(t.subject)) {
          hasUncompiledPathTriples = true;
          break;
        }
      }
      if (hasUncompiledPathTriples) {
        break;
      }
    }

    final orderedShapes = _shells.values.toList(growable: false);
    return CompiledShapesGraphIr(
      shapes: orderedShapes,
      shapesById: _shells,
      entailmentRegimes: entailmentRegimes,
      isCertainlyWellFormed:
          !hasUncompiledPathTriples && !_usedEmptyBlankNodeFallback,
      mayProduceFailureByShapeId: mayProduceFailure,
      shapesGraphSuperClasses: frozenSuperClasses,
      expandedConditionAncestorsByShapeId: expandedConditionAncestors,
      directClosedPredicatesByShapeId: directClosedPredicates,
      byTypesAllowedPredicatesByType: byTypesMap,
    );
  }

  /// Indexes non-Core parameter predicates declared on custom
  /// `sh:ConstraintComponent` instances via `sh:parameter / sh:path`.
  ///
  /// Passive custom component definitions in an imported ontology are permitted
  /// when unused; indexing their parameter predicates ensures any shape that
  /// *uses* a custom parameter is discovered in [_discoverShapes] and rejected
  /// in [_checkActiveExtensionHooksAndUnknownPredicates] with
  /// [ShaclExtensionProfile.customConstraintComponent].
  void _indexCustomConstraintComponents() {
    final ccSubClasses = _subClassesOf(Shacl.constraintComponent);
    for (final cls in ccSubClasses) {
      if (cls is! RdfSubject) {
        continue;
      }
      for (final t in g.match(predicate: Rdf.type, object: cls)) {
        final cc = t.subject;
        if (cc is IriTerm && _kBuiltInConstraintComponents.contains(cc)) {
          continue;
        }
        for (final paramObj in g.objectsOf(cc, Shacl.parameter)) {
          if (paramObj is RdfSubject) {
            for (final pathObj in g.objectsOf(paramObj, Shacl.path)) {
              if (pathObj is IriTerm &&
                  !_kCoreParameterPredicates.contains(pathObj) &&
                  pathObj != Shacl.expression &&
                  pathObj != Shacl.nodeByExpression &&
                  pathObj != Shacl.sparql) {
                _customComponentPredicates.add(pathObj);
              }
            }
          }
        }
      }
    }
  }

  /// Computes and caches `{c | c rdfs:subClassOf* targetClass}` over
  /// [_superClasses] via iterative reverse BFS.
  Set<RdfTerm> _subClassesOf(IriTerm targetClass) {
    final cached = _subClassesCache[targetClass];
    if (cached != null) {
      return cached;
    }
    // Reverse walk over `_superClasses` to find all `c` with `c subClassOf* targetClass`.
    final rev = <RdfTerm, Set<RdfTerm>>{};
    for (final e in _superClasses.entries) {
      for (final sup in e.value) {
        (rev[sup] ??= <RdfTerm>{}).add(e.key);
      }
    }
    final result = <RdfTerm>{targetClass};
    final queue = Queue<RdfTerm>()..add(targetClass);
    while (queue.isNotEmpty) {
      final cur = queue.removeFirst();
      final subs = rev[cur];
      if (subs != null) {
        for (final sub in subs) {
          if (result.add(sub)) {
            queue.add(sub);
          }
        }
      }
    }
    return _subClassesCache[targetClass] = result;
  }

  /// Checks whether [node] is a SHACL instance of [targetClass] in [g]
  /// (`(?node, rdf:type/rdfs:subClassOf*, targetClass)`).
  bool _isShapesGraphInstanceOf(RdfSubject node, IriTerm targetClass) {
    final validTypes = _subClassesOf(targetClass);
    for (final t in g.objectsOf(node, Rdf.type)) {
      if (validTypes.contains(t)) {
        return true;
      }
    }
    return false;
  }

  /// Discovers all active shapes in [g] using W3C SHACL 1.2 Core §3.1
  /// demand-driven rules (a)–(d), bounded by [ShaclQuotas.maxCompileDepth].
  ///
  /// Demand-driven discovery guarantees that unreferenced malformed `sh:*Path`
  /// fragments and arbitrary cyclic RDF lists used solely as data are not
  /// spuriously treated as shapes.
  void _discoverShapes() {
    final queue = Queue<(RdfSubject, int)>();

    void seed(RdfSubject s, int depth) {
      if (depth > quotas.maxCompileDepth) {
        throw ShaclQuotaException(
          'Shape AST nesting depth ($depth) exceeds '
          'maxCompileDepth (${quotas.maxCompileDepth}).',
          kind: ShaclQuotaKind.maxCompileDepth,
          limit: quotas.maxCompileDepth,
          observed: depth,
        );
      }
      if (_discoveredShapeIds.add(s)) {
        queue.addLast((s, depth));
      }
    }

    // (a) SHACL instances of `sh:NodeShape`, `sh:PropertyShape`, or `sh:ShapeClass`.
    final shapeClasses = <RdfTerm>{
      ..._subClassesOf(Shacl.classNodeShape),
      ..._subClassesOf(Shacl.classPropertyShape),
      ..._subClassesOf(Shacl.classShapeClass),
    };
    for (final cls in shapeClasses) {
      for (final t in g.match(predicate: Rdf.type, object: cls)) {
        seed(t.subject, 1);
      }
    }

    // (b) Subjects of target predicates.
    for (final pred in _kTargetPredicates) {
      for (final t in g.match(predicate: pred)) {
        seed(t.subject, 1);
      }
    }

    // (c) Subjects of Core or extension constraint parameter predicates,
    // plus `sh:condition`.
    final rootParamPredicates = <IriTerm>{
      ..._kCoreParameterPredicates,
      ..._customComponentPredicates,
      Shacl.expression,
      Shacl.nodeByExpression,
      Shacl.sparql,
      Shacl.condition,
    };
    for (final pred in rootParamPredicates) {
      for (final t in g.match(predicate: pred)) {
        seed(t.subject, 1);
      }
    }

    // (d) Iterative demand-driven expansion along shape-expecting edges.
    final directShapeEdges = <(IriTerm, String)>[
      (Shacl.targetWhere, 'targetWhere-node'),
      (Shacl.condition, 'condition-node'),
      (Shacl.node, 'node-node'),
      (Shacl.not, 'not-node'),
      (Shacl.property, 'property-node'),
      (Shacl.someValue, 'someValue-shape'),
      (Shacl.qualifiedValueShape, 'qualifiedValueShape-node'),
      (Shacl.memberShape, 'memberShape-node'),
      (Shacl.reifierShape, 'reifierShape-node'),
    ];
    final listShapeEdges = <(IriTerm, String, String)>[
      (Shacl.and, 'and-node', 'and-members-node'),
      (Shacl.or, 'or-node', 'or-members-node'),
      (Shacl.xone, 'xone-node', 'xone-members-node'),
    ];

    while (queue.isNotEmpty) {
      final (s, depth) = queue.removeFirst();

      for (final (pred, ruleId) in directShapeEdges) {
        for (final obj in g.objectsOf(s, pred)) {
          if (obj is! RdfSubject) {
            _illFormed(
              'Expected IRI or blank-node shape for ${pred.value}.',
              rule: ruleId,
              subject: s,
              predicate: pred,
            );
          }
          seed(obj, depth + 1);
        }
      }

      for (final (pred, listRuleId, memberRuleId) in listShapeEdges) {
        for (final listHead in g.objectsOf(s, pred)) {
          final members = _readShaclList(
            listHead,
            ownerSubject: s,
            ownerPredicate: pred,
            listRuleId: listRuleId,
          );
          for (final m in members) {
            if (m is! RdfSubject) {
              _illFormed(
                'Shape-list member for ${pred.value} must be an IRI or blank node.',
                rule: memberRuleId,
                subject: s,
                predicate: pred,
              );
            }
            seed(m, depth + 1);
          }
        }
      }
    }
  }

  /// Validates shape-kind classification, `sh:path`, and shape-level metadata
  /// (`sh:severity`, `sh:message`, `sh:deactivated`, `sh:values`,
  /// `sh:defaultValue`) for [id], returning an unsealed Pass 1 [Shape] shell.
  Shape _compileShapeShell(RdfSubject id) {
    final isNodeInst = _isShapesGraphInstanceOf(id, Shacl.classNodeShape);
    final isPropInst = _isShapesGraphInstanceOf(id, Shacl.classPropertyShape);
    final isClassInst = _isShapesGraphInstanceOf(id, Rdfs.rdfsClass);

    // Core §6.12 Row 7: `implicit-targetClass-nodeKind`.
    if ((isNodeInst || isPropInst) && isClassInst && id is! IriTerm) {
      _illFormed(
        'Blank-node shape cannot also be a SHACL instance of rdfs:Class.',
        rule: 'implicit-targetClass-nodeKind',
        subject: id,
        predicate: Rdf.type,
      );
    }

    final pathValues = g.objectsOf(id, Shacl.path).toList();
    if (isNodeInst && pathValues.isNotEmpty) {
      _illFormed(
        'SHACL instance of sh:NodeShape cannot declare sh:path.',
        rule: 'NodeShape-path-maxCount',
        subject: id,
        predicate: Shacl.path,
      );
    }
    if (pathValues.length > 1) {
      _illFormed(
        'Shape cannot declare more than one sh:path.',
        rule: 'path-maxCount',
        subject: id,
        predicate: Shacl.path,
      );
    }
    if (isPropInst && pathValues.isEmpty) {
      _illFormed(
        'SHACL instance of sh:PropertyShape must declare sh:path.',
        rule: 'PropertyShape-path-minCount',
        subject: id,
        predicate: Shacl.path,
      );
    }

    // Shape-level `sh:severity` (`severity-maxCount`, `severity-nodeKind`).
    final sevObjs = g.objectsOf(id, Shacl.severity).toList();
    if (sevObjs.length > 1) {
      _illFormed(
        'Shape cannot declare more than one sh:severity.',
        rule: 'severity-maxCount',
        subject: id,
        predicate: Shacl.severity,
      );
    }
    var severity = ShaclSeverity.violation;
    if (sevObjs.length == 1) {
      final sevObj = sevObjs.single;
      if (sevObj is! IriTerm) {
        _illFormed(
          'sh:severity value must be an IRI.',
          rule: 'severity-nodeKind',
          subject: id,
          predicate: Shacl.severity,
        );
      }
      severity = resolveShaclSeverity(sevObj);
    }

    // Shape-level `sh:message` (`message-datatype`).
    final messages = <Literal>[];
    for (final msgObj in g.objectsOf(id, Shacl.message)) {
      messages.add(_validateMessageLiteral(msgObj, id, Shacl.message));
    }

    // Shape-level `sh:deactivated` (`deactivated-maxCount`, `deactivated-datatype`).
    final deactObjs = g.objectsOf(id, Shacl.deactivated).toList();
    if (deactObjs.length > 1) {
      _illFormed(
        'Shape cannot declare more than one sh:deactivated.',
        rule: 'deactivated-maxCount',
        subject: id,
        predicate: Shacl.deactivated,
      );
    }
    ShaclNodeExpression? deactivated;
    if (deactObjs.length == 1) {
      deactivated = _compileDeactivatedExpression(
        deactObjs.single,
        ownerSubject: id,
        predicate: Shacl.deactivated,
      );
    }

    if (pathValues.isEmpty) {
      // NodeShape: forbid `sh:values` and `sh:defaultValue`.
      if (g.objectsOf(id, Shacl.values).isNotEmpty) {
        _illFormed(
          'NodeShape cannot declare sh:values.',
          rule: 'path-values',
          subject: id,
          predicate: Shacl.values,
        );
      }
      if (g.objectsOf(id, Shacl.defaultValue).isNotEmpty) {
        _illFormed(
          'NodeShape cannot declare sh:defaultValue.',
          rule: 'path-defaultValue',
          subject: id,
          predicate: Shacl.defaultValue,
        );
      }
      return createNodeShapeShell(
        id: id,
        severity: severity,
        messages: messages,
        deactivated: deactivated,
      );
    }

    // PropertyShape: compile `sh:path`, `sh:values`, and `sh:defaultValue`.
    final compiledPath = _compilePropertyPath(
      pathValues.single,
      ownerSubject: id,
      ownerPredicate: Shacl.path,
      nonSubjectRuleId: 'path-node',
    );

    final valObjs = g.objectsOf(id, Shacl.values).toList();
    if (valObjs.length > 1) {
      _illFormed(
        'PropertyShape cannot declare more than one sh:values.',
        rule: 'path-values',
        subject: id,
        predicate: Shacl.values,
      );
    }
    ShaclNodeExpression? valuesExpr;
    if (valObjs.length == 1) {
      if (compiledPath is! PredicatePath) {
        _illFormed(
          'sh:values requires sh:path to be a single predicate IRI.',
          rule: 'path-values-iri',
          subject: id,
          predicate: Shacl.values,
        );
      }
      valuesExpr = _compileNodeExpression(
        valObjs.single,
        ownerSubject: id,
        predicate: Shacl.values,
        syntaxRuleId: 'path-values',
        allowEmptyBlankNode: true,
      );
    }

    final defObjs = g.objectsOf(id, Shacl.defaultValue).toList();
    if (defObjs.length > 1) {
      _illFormed(
        'PropertyShape cannot declare more than one sh:defaultValue.',
        rule: 'path-defaultValue',
        subject: id,
        predicate: Shacl.defaultValue,
      );
    }
    ShaclNodeExpression? defaultValueExpr;
    if (defObjs.length == 1) {
      if (compiledPath is! PredicatePath) {
        _illFormed(
          'sh:defaultValue requires sh:path to be a single predicate IRI.',
          rule: 'path-values-iri',
          subject: id,
          predicate: Shacl.defaultValue,
        );
      }
      defaultValueExpr = _compileNodeExpression(
        defObjs.single,
        ownerSubject: id,
        predicate: Shacl.defaultValue,
        syntaxRuleId: 'path-defaultValue',
        allowEmptyBlankNode: true,
      );
    }

    return createPropertyShapeShell(
      id: id,
      path: compiledPath,
      values: valuesExpr,
      defaultValue: defaultValueExpr,
      severity: severity,
      messages: messages,
      deactivated: deactivated,
    );
  }

  /// Rejects active out-of-profile extension predicates (`sh:sparql`,
  /// `sh:target`, `sh:expression`, `sh:nodeByExpression`, and custom component
  /// parameters) on [shapeId] and warns on unknown `sh:*` predicates.
  void _checkActiveExtensionHooksAndUnknownPredicates(RdfSubject shapeId) {
    final seenPreds = <IriTerm>{};
    for (final t in g.match(subject: shapeId)) {
      final pred = t.predicate;
      if (!seenPreds.add(pred)) {
        continue;
      }
      if (pred == Shacl.sparql || pred == Shacl.target) {
        throw ShaclUnsupportedProfileException(
          'Active ${pred.value} hook requires SHACL 1.2 SPARQL profile.',
          profile: ShaclExtensionProfile.sparql,
          subject: shapeId,
          predicate: pred.iri,
        );
      }
      if (pred == Shacl.expression || pred == Shacl.nodeByExpression) {
        throw ShaclUnsupportedProfileException(
          'Active ${pred.value} hook requires SHACL 1.2 Node Expressions '
          'profile.',
          profile: ShaclExtensionProfile.nodeExpressions,
          subject: shapeId,
          predicate: pred.iri,
        );
      }
      if (_customComponentPredicates.contains(pred)) {
        throw ShaclUnsupportedProfileException(
          'Custom constraint component parameter ${pred.value} is not '
          'supported in SHACL 1.2 Core.',
          profile: ShaclExtensionProfile.customConstraintComponent,
          subject: shapeId,
          predicate: pred.iri,
        );
      }
      if (onWarning != null &&
          pred.value.startsWith(ShaclIris.namespace) &&
          !kKnownShaclTermIris.contains(pred.value)) {
        onWarning!(
          ShaclWarning(
            code: ShaclWarningCode.unrecognizedShaclNamespacePredicate,
            message: 'Unrecognized predicate in sh: namespace on shape.',
            subject: shapeId,
            predicate: pred.iri,
          ),
        );
      }
    }
  }

  /// Compiles implicit class targets and explicit `sh:target*` declarations on
  /// [shapeId] into [ShaclTarget] AST nodes.
  List<ShaclTarget> _compileShapeTargets(RdfSubject shapeId) {
    final targets = <ShaclTarget>[];

    // 1. Implicit class target (`rdfs:Class` or `sh:ShapeClass` on IRI shape).
    if (shapeId is IriTerm &&
        _isShapesGraphInstanceOf(shapeId, Rdfs.rdfsClass)) {
      targets.add(ClassTarget(shapeId, isImplicit: true));
    }

    // 2. `sh:targetClass` (`targetClass-nodeKind`).
    for (final obj in g.objectsOf(shapeId, Shacl.targetClass)) {
      if (obj is! IriTerm) {
        _illFormed(
          'sh:targetClass value must be an IRI.',
          rule: 'targetClass-nodeKind',
          subject: shapeId,
          predicate: Shacl.targetClass,
        );
      }
      targets.add(ClassTarget(obj, isImplicit: false));
    }

    // 3. `sh:targetNode` (`targetNode-nodeKind`).
    for (final obj in g.objectsOf(shapeId, Shacl.targetNode)) {
      final expr = _compileNodeExpression(
        obj,
        ownerSubject: shapeId,
        predicate: Shacl.targetNode,
        syntaxRuleId: 'targetNode-nodeKind',
        allowEmptyBlankNode: true,
      );
      targets.add(NodeTarget(expr));
    }

    // 4. `sh:targetSubjectsOf` (`targetSubjectsOf-nodeKind`).
    for (final obj in g.objectsOf(shapeId, Shacl.targetSubjectsOf)) {
      if (obj is! IriTerm) {
        _illFormed(
          'sh:targetSubjectsOf value must be an IRI.',
          rule: 'targetSubjectsOf-nodeKind',
          subject: shapeId,
          predicate: Shacl.targetSubjectsOf,
        );
      }
      targets.add(SubjectsOfTarget(obj));
    }

    // 5. `sh:targetObjectsOf` (`targetObjectsOf-nodeKind`).
    for (final obj in g.objectsOf(shapeId, Shacl.targetObjectsOf)) {
      if (obj is! IriTerm) {
        _illFormed(
          'sh:targetObjectsOf value must be an IRI.',
          rule: 'targetObjectsOf-nodeKind',
          subject: shapeId,
          predicate: Shacl.targetObjectsOf,
        );
      }
      targets.add(ObjectsOfTarget(obj));
    }

    // 6. `sh:targetWhere` (`targetWhere-node`).
    for (final obj in g.objectsOf(shapeId, Shacl.targetWhere)) {
      final filterShape = _shells[obj as RdfSubject]!;
      targets.add(WhereTarget(filterShape));
    }

    return targets;
  }

  /// Links all `sh:condition` values on [shapeId] to their Pass 1 [Shape]
  /// shells.
  List<Shape> _compileShapeConditions(RdfSubject shapeId) {
    final conditions = <Shape>[];
    for (final obj in g.objectsOf(shapeId, Shacl.condition)) {
      conditions.add(_shells[obj as RdfSubject]!);
    }
    return conditions;
  }

  /// Precomputes static disjoint sibling shape IDs (`siblingShapes(Q)`) for
  /// every discovered property shape declaring
  /// `sh:qualifiedValueShapesDisjoint "true"^^xsd:boolean` (Core §6.10.8.4).
  Map<RdfSubject, List<RdfSubject>> _computeStaticQualifiedSiblingIds() {
    // Core §6.10.8.4: for every PropertyShape Q with
    // `sh:qualifiedValueShapesDisjoint true`, across all `(P, sh:property, Q)`
    // in `shapesGraph`, collect every `(P, sh:property, S) -> (S, sh:qualifiedValueShape, V)`
    // minus Q's own `sh:qualifiedValueShape`.
    final parentsByChild = <RdfSubject, Set<RdfSubject>>{};
    for (final t in g.match(predicate: Shacl.property)) {
      final obj = t.object;
      if (obj is RdfSubject) {
        (parentsByChild[obj] ??= <RdfSubject>{}).add(t.subject);
      }
    }

    final result = <RdfSubject, List<RdfSubject>>{};
    for (final qId in _discoveredShapeIds) {
      final qvsObjs = g.objectsOf(qId, Shacl.qualifiedValueShape).toList();
      final disjObjs = g
          .objectsOf(qId, Shacl.qualifiedValueShapesDisjoint)
          .toList();
      if (qvsObjs.length != 1 || disjObjs.length != 1) {
        continue;
      }
      final qvs = qvsObjs.single;
      final disjLit = disjObjs.single;
      if (qvs is! RdfSubject ||
          disjLit is! Literal ||
          disjLit.datatype != Xsd.boolean ||
          XsdDatatypes.boolean.tryDecode(disjLit.lexicalForm) == null ||
          disjLit != Literal.boolean(true)) {
        continue;
      }
      final parents = parentsByChild[qId];
      if (parents == null || parents.isEmpty) {
        result[qId] = const <RdfSubject>[];
        continue;
      }
      final siblings = <RdfSubject>{};
      for (final p in parents) {
        for (final sObj in g.objectsOf(p, Shacl.property)) {
          if (sObj is RdfSubject) {
            for (final vObj in g.objectsOf(sObj, Shacl.qualifiedValueShape)) {
              if (vObj is RdfSubject &&
                  vObj != qvs &&
                  _shells.containsKey(vObj)) {
                siblings.add(vObj);
              }
            }
          }
        }
      }
      result[qId] = siblings.toList(growable: false);
    }
    return result;
  }

  /// Compiles all `39` W3C SHACL 1.2 Core constraint components declared on
  /// [id] into [CompiledCoreConstraint] instances, reporting any `sh:closed`
  /// mode to [onClosedMode].
  List<CompiledCoreConstraint> _compileShapeConstraints(
    RdfSubject id,
    Shape shell,
    Map<RdfSubject, List<RdfSubject>> siblingShapeIdsByPropShape, {
    required void Function(ClosedConstraintMode mode) onClosedMode,
  }) {
    final isProp = shell is PropertyShape;
    final out = <CompiledCoreConstraint>[];

    // Enforce Core §3.1.1 `multiple-parameters` (`maxCount 1`) unconditionally
    // across all 10 parameters of multi-parameter Core components.
    for (final mpPred in _kMultiParamComponentPredicates) {
      if (g.objectsOf(id, mpPred).length > 1) {
        _illFormed(
          'Shape cannot declare multiple values for multi-parameter component '
          'predicate ${mpPred.value}.',
          rule: 'multiple-parameters',
          subject: id,
          predicate: mpPred,
        );
      }
    }

    // Check NodeShape-forbidden constraint scopes upfront.
    if (!isProp) {
      final scopeChecks = <(IriTerm, String)>[
        (Shacl.minCount, 'minCount-scope'),
        (Shacl.maxCount, 'maxCount-scope'),
        (Shacl.uniqueLang, 'uniqueLang-scope'),
        (Shacl.lessThan, 'lessThan-scope'),
        (Shacl.lessThanOrEquals, 'lessThanOrEquals-scope'),
        (Shacl.qualifiedValueShape, 'qualifiedValueShape-scope'),
        (Shacl.reifierShape, 'reifierShape-node'),
      ];
      for (final (pred, ruleId) in scopeChecks) {
        if (g.objectsOf(id, pred).isNotEmpty) {
          _illFormed(
            'NodeShape cannot declare ${pred.value}.',
            rule: ruleId,
            subject: id,
            predicate: pred,
          );
        }
      }
    }

    // Helper for single-triple reifier resolution.
    _ReifierOverrides singleReifier(IriTerm pred, RdfTerm obj) =>
        _resolveReifierOverrides(<Triple>[Triple(id, pred, obj)], id);

    // 1. `sh:class` (multi-valued; IRI first, BlankNode SHACL-list second).
    for (final obj in g.objectsOf(id, Shacl.class_)) {
      final classes = _parseIriOrBlankNodeIriList(
        obj,
        ownerSubject: id,
        predicate: Shacl.class_,
        ruleId: 'class-nodeKind',
      );
      final ov = singleReifier(Shacl.class_, obj);
      out.add(
        ClassCoreConstraint(
          classes: classes,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 2. `sh:datatype` (`datatype-maxCount`, `datatype-nodeKind`).
    final dtObj = _optionalSingle(id, Shacl.datatype, 'datatype-maxCount');
    if (dtObj != null) {
      final datatypes = _parseIriOrBlankNodeIriList(
        dtObj,
        ownerSubject: id,
        predicate: Shacl.datatype,
        ruleId: 'datatype-nodeKind',
      );
      final ov = singleReifier(Shacl.datatype, dtObj);
      out.add(
        DatatypeCoreConstraint(
          datatypes: datatypes,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 3. `sh:nodeKind` (`nodeKind-maxCount`, `nodeKind-nodeKind`, `nodeKind-in`).
    final nkObj = _optionalSingle(id, Shacl.nodeKind, 'nodeKind-maxCount');
    if (nkObj != null) {
      final atomicKinds = _parseNodeKindParameter(nkObj, id);
      final ov = singleReifier(Shacl.nodeKind, nkObj);
      out.add(
        NodeKindCoreConstraint(
          allowedAtomicKinds: atomicKinds,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 4 & 5. `sh:minCount` & `sh:maxCount` (PropertyShape only).
    if (isProp) {
      final minCObj = _optionalSingle(id, Shacl.minCount, 'minCount-maxCount');
      if (minCObj != null) {
        final v = _parseStrictInteger(
          minCObj,
          id,
          Shacl.minCount,
          'minCount-datatype',
        );
        final ov = singleReifier(Shacl.minCount, minCObj);
        out.add(
          MinCountCoreConstraint(
            minCount: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }

      final maxCObj = _optionalSingle(id, Shacl.maxCount, 'maxCount-maxCount');
      if (maxCObj != null) {
        final v = _parseStrictInteger(
          maxCObj,
          id,
          Shacl.maxCount,
          'maxCount-datatype',
        );
        final ov = singleReifier(Shacl.maxCount, maxCObj);
        out.add(
          MaxCountCoreConstraint(
            maxCount: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 6–9. Value-range constraints (`minExclusive`, `minInclusive`, `maxExclusive`, `maxInclusive`).
    final minExObj = _optionalSingle(
      id,
      Shacl.minExclusive,
      'minExclusive-maxCount',
    );
    if (minExObj != null) {
      _requireLiteral(
        minExObj,
        id,
        Shacl.minExclusive,
        'minExclusive-nodeKind',
      );
      final ov = singleReifier(Shacl.minExclusive, minExObj);
      out.add(
        MinExclusiveCoreConstraint(
          bound: CompiledRangeBound.fromTerm(minExObj),
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    final minInObj = _optionalSingle(
      id,
      Shacl.minInclusive,
      'minInclusive-maxCount',
    );
    if (minInObj != null) {
      _requireLiteral(
        minInObj,
        id,
        Shacl.minInclusive,
        'minInclusive-nodeKind',
      );
      final ov = singleReifier(Shacl.minInclusive, minInObj);
      out.add(
        MinInclusiveCoreConstraint(
          bound: CompiledRangeBound.fromTerm(minInObj),
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    final maxExObj = _optionalSingle(
      id,
      Shacl.maxExclusive,
      'maxExclusive-maxCount',
    );
    if (maxExObj != null) {
      _requireLiteral(
        maxExObj,
        id,
        Shacl.maxExclusive,
        'maxExclusive-nodeKind',
      );
      final ov = singleReifier(Shacl.maxExclusive, maxExObj);
      out.add(
        MaxExclusiveCoreConstraint(
          bound: CompiledRangeBound.fromTerm(maxExObj),
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    final maxInObj = _optionalSingle(
      id,
      Shacl.maxInclusive,
      'maxInclusive-maxCount',
    );
    if (maxInObj != null) {
      _requireLiteral(
        maxInObj,
        id,
        Shacl.maxInclusive,
        'maxInclusive-nodeKind',
      );
      final ov = singleReifier(Shacl.maxInclusive, maxInObj);
      out.add(
        MaxInclusiveCoreConstraint(
          bound: CompiledRangeBound.fromTerm(maxInObj),
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 10 & 11. `sh:minLength` & `sh:maxLength`.
    final minLenObj = _optionalSingle(
      id,
      Shacl.minLength,
      'minLength-maxCount',
    );
    if (minLenObj != null) {
      final v = _parseStrictInteger(
        minLenObj,
        id,
        Shacl.minLength,
        'minLength-datatype',
      );
      final ov = singleReifier(Shacl.minLength, minLenObj);
      out.add(
        MinLengthCoreConstraint(
          minLength: v,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    final maxLenObj = _optionalSingle(
      id,
      Shacl.maxLength,
      'maxLength-maxCount',
    );
    if (maxLenObj != null) {
      final v = _parseStrictInteger(
        maxLenObj,
        id,
        Shacl.maxLength,
        'maxLength-datatype',
      );
      final ov = singleReifier(Shacl.maxLength, maxLenObj);
      out.add(
        MaxLengthCoreConstraint(
          maxLength: v,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 12. `sh:pattern` + optional `sh:flags`.
    final patObj = _optionalSingle(id, Shacl.pattern, 'multiple-parameters');
    final flagsObj = _optionalSingle(id, Shacl.flags, 'multiple-parameters');
    String? flagsStr;
    if (flagsObj != null) {
      flagsStr = _parseStrictString(
        flagsObj,
        id,
        Shacl.flags,
        'flags-datatype',
      );
    }
    if (patObj != null) {
      final patStr = _parseStrictString(
        patObj,
        id,
        Shacl.pattern,
        'pattern-datatype',
      );
      final compiledRx = CompiledXPathRegex.compile(
        patStr,
        flags: flagsStr ?? '',
        quotas: quotas,
        subject: id,
        predicate: Shacl.pattern.iri,
      );
      final triples = <Triple>[
        Triple(id, Shacl.pattern, patObj),
        if (flagsObj != null) Triple(id, Shacl.flags, flagsObj),
      ];
      final ov = _resolveReifierOverrides(triples, id);
      out.add(
        PatternCoreConstraint(
          regex: compiledRx,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    } else if (flagsObj != null) {
      _warnIncomplete(id, Shacl.flags, 'sh:flags ignored without sh:pattern.');
    }

    // 13. `sh:singleLine`.
    final slObj = _optionalSingle(id, Shacl.singleLine, 'singleLine-maxCount');
    if (slObj != null) {
      final v = _parseStrictBoolean(
        slObj,
        id,
        Shacl.singleLine,
        'singleLine-datatype',
      );
      final ov = singleReifier(Shacl.singleLine, slObj);
      out.add(
        SingleLineCoreConstraint(
          singleLine: v,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 14. `sh:languageIn`.
    final langInObj = _optionalSingle(
      id,
      Shacl.languageIn,
      'languageIn-maxCount',
    );
    if (langInObj != null) {
      _checkDynamicBlankNodeHook(langInObj, id, Shacl.languageIn);
      final members = _readShaclList(
        langInObj,
        ownerSubject: id,
        ownerPredicate: Shacl.languageIn,
        listRuleId: 'languageIn-node',
      );
      final ranges = <String>[];
      for (final m in members) {
        ranges.add(
          _parseStrictString(
            m,
            id,
            Shacl.languageIn,
            'languageIn-members-datatype',
          ),
        );
      }
      final ov = singleReifier(Shacl.languageIn, langInObj);
      out.add(
        LanguageInCoreConstraint(
          ranges: ranges,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 15. `sh:uniqueLang` (PropertyShape only).
    if (isProp) {
      final ulObj = _optionalSingle(
        id,
        Shacl.uniqueLang,
        'uniqueLang-maxCount',
      );
      if (ulObj != null) {
        final v = _parseStrictBoolean(
          ulObj,
          id,
          Shacl.uniqueLang,
          'uniqueLang-datatype',
        );
        final ov = singleReifier(Shacl.uniqueLang, ulObj);
        out.add(
          UniqueLangCoreConstraint(
            uniqueLang: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 16–19. List constraints (`memberShape`, `minListLength`, `maxListLength`, `uniqueMembers`).
    for (final msObj in g.objectsOf(id, Shacl.memberShape)) {
      final targetShape = _shells[msObj as RdfSubject]!;
      if (targetShape is! NodeShape) {
        _illFormed(
          'sh:memberShape target must be a NodeShape (cannot declare sh:path).',
          rule: 'memberShape-node',
          subject: id,
          predicate: Shacl.memberShape,
        );
      }
      final ov = singleReifier(Shacl.memberShape, msObj);
      out.add(
        MemberShapeCoreConstraint(
          memberShape: targetShape,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    final minListObj = _optionalSingle(
      id,
      Shacl.minListLength,
      'minListLength-maxCount',
    );
    if (minListObj != null) {
      final v = _parseStrictInteger(
        minListObj,
        id,
        Shacl.minListLength,
        'minListLength-datatype',
      );
      if (v < BigInt.zero) {
        _illFormed(
          'sh:minListLength must be >= 0.',
          rule: 'minListLength-minInclusive',
          subject: id,
          predicate: Shacl.minListLength,
        );
      }
      final ov = singleReifier(Shacl.minListLength, minListObj);
      out.add(
        MinListLengthCoreConstraint(
          minListLength: v,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    final maxListObj = _optionalSingle(
      id,
      Shacl.maxListLength,
      'maxListLength-maxCount',
    );
    if (maxListObj != null) {
      final v = _parseStrictInteger(
        maxListObj,
        id,
        Shacl.maxListLength,
        'maxListLength-datatype',
      );
      if (v < BigInt.zero) {
        _illFormed(
          'sh:maxListLength must be >= 0.',
          rule: 'maxListLength-minInclusive',
          subject: id,
          predicate: Shacl.maxListLength,
        );
      }
      final ov = singleReifier(Shacl.maxListLength, maxListObj);
      out.add(
        MaxListLengthCoreConstraint(
          maxListLength: v,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    final umObj = _optionalSingle(
      id,
      Shacl.uniqueMembers,
      'uniqueMembers-maxCount',
    );
    if (umObj != null) {
      final v = _parseStrictBoolean(
        umObj,
        id,
        Shacl.uniqueMembers,
        'uniqueMembers-datatype',
      );
      final ov = singleReifier(Shacl.uniqueMembers, umObj);
      out.add(
        UniqueMembersCoreConstraint(
          uniqueMembers: v,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 20–24. Property-pair constraints (`equals`, `disjoint`, `subsetOf`, `lessThan`, `lessThanOrEquals`).
    for (final eqObj in g.objectsOf(id, Shacl.equals)) {
      final p = _compilePropertyPath(
        eqObj,
        ownerSubject: id,
        ownerPredicate: Shacl.equals,
        nonSubjectRuleId: 'equals-nodeKind',
      );
      final ov = singleReifier(Shacl.equals, eqObj);
      out.add(
        EqualsCoreConstraint(
          otherPath: p,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    for (final djObj in g.objectsOf(id, Shacl.disjoint)) {
      final p = _compilePropertyPath(
        djObj,
        ownerSubject: id,
        ownerPredicate: Shacl.disjoint,
        nonSubjectRuleId: 'disjoint-nodeKind',
      );
      final ov = singleReifier(Shacl.disjoint, djObj);
      out.add(
        DisjointCoreConstraint(
          otherPath: p,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    for (final subObj in g.objectsOf(id, Shacl.subsetOf)) {
      final p = _compilePropertyPath(
        subObj,
        ownerSubject: id,
        ownerPredicate: Shacl.subsetOf,
        nonSubjectRuleId: 'subsetOf-nodeKind',
      );
      final ov = singleReifier(Shacl.subsetOf, subObj);
      out.add(
        SubsetOfCoreConstraint(
          otherPath: p,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    if (isProp) {
      for (final ltObj in g.objectsOf(id, Shacl.lessThan)) {
        final p = _compilePropertyPath(
          ltObj,
          ownerSubject: id,
          ownerPredicate: Shacl.lessThan,
          nonSubjectRuleId: 'lessThan-nodeKind',
        );
        final ov = singleReifier(Shacl.lessThan, ltObj);
        out.add(
          LessThanCoreConstraint(
            otherPath: p,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }

      for (final lteObj in g.objectsOf(id, Shacl.lessThanOrEquals)) {
        final p = _compilePropertyPath(
          lteObj,
          ownerSubject: id,
          ownerPredicate: Shacl.lessThanOrEquals,
          nonSubjectRuleId: 'lessThanOrEquals-nodeKind',
        );
        final ov = singleReifier(Shacl.lessThanOrEquals, lteObj);
        out.add(
          LessThanOrEqualsCoreConstraint(
            otherPath: p,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 25–28. Logical constraints (`not`, `and`, `or`, `xone`).
    for (final notObj in g.objectsOf(id, Shacl.not)) {
      final ov = singleReifier(Shacl.not, notObj);
      out.add(
        NotCoreConstraint(
          shape: _shells[notObj as RdfSubject]!,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    for (final andObj in g.objectsOf(id, Shacl.and)) {
      final members = _readShaclList(
        andObj,
        ownerSubject: id,
        ownerPredicate: Shacl.and,
        listRuleId: 'and-node',
      );
      final shapes = <Shape>[
        for (final m in members) _shells[m as RdfSubject]!,
      ];
      final ov = singleReifier(Shacl.and, andObj);
      out.add(
        AndCoreConstraint(
          shapes: shapes,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    for (final orObj in g.objectsOf(id, Shacl.or)) {
      final members = _readShaclList(
        orObj,
        ownerSubject: id,
        ownerPredicate: Shacl.or,
        listRuleId: 'or-node',
      );
      final shapes = <Shape>[
        for (final m in members) _shells[m as RdfSubject]!,
      ];
      final ov = singleReifier(Shacl.or, orObj);
      out.add(
        OrCoreConstraint(
          shapes: shapes,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    for (final xoneObj in g.objectsOf(id, Shacl.xone)) {
      final members = _readShaclList(
        xoneObj,
        ownerSubject: id,
        ownerPredicate: Shacl.xone,
        listRuleId: 'xone-node',
      );
      if (members.isEmpty && onWarning != null) {
        onWarning!(
          ShaclWarning(
            code: ShaclWarningCode.recommendedMinListLength,
            syntaxRuleId: 'xone-minListLength',
            message: 'sh:xone list SHOULD contain at least one member.',
            subject: id,
            predicate: Shacl.xone.iri,
          ),
        );
      }
      final shapes = <Shape>[
        for (final m in members) _shells[m as RdfSubject]!,
      ];
      final ov = singleReifier(Shacl.xone, xoneObj);
      out.add(
        XoneCoreConstraint(
          shapes: shapes,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 29–31. Shape-based (`node`, `property`, `someValue`).
    for (final nodeObj in g.objectsOf(id, Shacl.node)) {
      final targetShape = _shells[nodeObj as RdfSubject]!;
      if (targetShape is! NodeShape) {
        _illFormed(
          'sh:node value must be a NodeShape (cannot declare sh:path).',
          rule: 'node-node',
          subject: id,
          predicate: Shacl.node,
        );
      }
      final ov = singleReifier(Shacl.node, nodeObj);
      out.add(
        NodeCoreConstraint(
          shape: targetShape,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    for (final propObj in g.objectsOf(id, Shacl.property)) {
      final targetShape = _shells[propObj as RdfSubject]!;
      if (targetShape is! PropertyShape) {
        _illFormed(
          'sh:property value must be a PropertyShape (must declare sh:path).',
          rule: 'property-node',
          subject: id,
          predicate: Shacl.property,
        );
      }
      final ov = singleReifier(Shacl.property, propObj);
      out.add(
        PropertyCoreConstraint(
          shape: targetShape,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    for (final svObj in g.objectsOf(id, Shacl.someValue)) {
      final ov = singleReifier(Shacl.someValue, svObj);
      out.add(
        SomeValueCoreConstraint(
          shape: _shells[svObj as RdfSubject]!,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 32 & 33. `sh:qualifiedMinCount` & `sh:qualifiedMaxCount`.
    final qvsObj = _optionalSingle(
      id,
      Shacl.qualifiedValueShape,
      'multiple-parameters',
    );
    final qMinObj = _optionalSingle(
      id,
      Shacl.qualifiedMinCount,
      'multiple-parameters',
    );
    final qMaxObj = _optionalSingle(
      id,
      Shacl.qualifiedMaxCount,
      'multiple-parameters',
    );
    final qDisjObj = _optionalSingle(
      id,
      Shacl.qualifiedValueShapesDisjoint,
      'multiple-parameters',
    );

    BigInt? qMin;
    if (qMinObj != null) {
      qMin = _parseStrictInteger(
        qMinObj,
        id,
        Shacl.qualifiedMinCount,
        'qualifiedMinCount-datatype',
      );
    }
    BigInt? qMax;
    if (qMaxObj != null) {
      qMax = _parseStrictInteger(
        qMaxObj,
        id,
        Shacl.qualifiedMaxCount,
        'qualifiedMaxCount-datatype',
      );
    }
    var qDisj = false;
    if (qDisjObj != null) {
      qDisj = _parseStrictBoolean(
        qDisjObj,
        id,
        Shacl.qualifiedValueShapesDisjoint,
        'qualifiedValueShapesDisjoint-datatype',
      );
    }

    if (qvsObj != null) {
      final qShape = _shells[qvsObj as RdfSubject]!;
      final siblingIds = qDisj
          ? (siblingShapeIdsByPropShape[id] ?? const <RdfSubject>[])
          : const <RdfSubject>[];
      final siblings = <Shape>[for (final sibId in siblingIds) _shells[sibId]!];

      if (qMin == null && qMax == null) {
        _warnIncomplete(
          id,
          Shacl.qualifiedValueShape,
          'sh:qualifiedValueShape ignored without sh:qualifiedMinCount or '
          'sh:qualifiedMaxCount.',
        );
      }
      if (qMin != null) {
        final tMin = <Triple>[
          Triple(id, Shacl.qualifiedValueShape, qvsObj),
          Triple(id, Shacl.qualifiedMinCount, qMinObj!),
          if (qDisjObj != null)
            Triple(id, Shacl.qualifiedValueShapesDisjoint, qDisjObj),
        ];
        final ov = _resolveReifierOverrides(tMin, id);
        out.add(
          QualifiedMinCountCoreConstraint(
            valueShape: qShape,
            minCount: qMin,
            disjoint: qDisj,
            siblingShapes: siblings,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
      if (qMax != null) {
        final tMax = <Triple>[
          Triple(id, Shacl.qualifiedValueShape, qvsObj),
          Triple(id, Shacl.qualifiedMaxCount, qMaxObj!),
          if (qDisjObj != null)
            Triple(id, Shacl.qualifiedValueShapesDisjoint, qDisjObj),
        ];
        final ov = _resolveReifierOverrides(tMax, id);
        out.add(
          QualifiedMaxCountCoreConstraint(
            valueShape: qShape,
            maxCount: qMax,
            disjoint: qDisj,
            siblingShapes: siblings,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    } else if (qMinObj != null || qMaxObj != null || qDisjObj != null) {
      final orphanPred = qMinObj != null
          ? Shacl.qualifiedMinCount
          : (qMaxObj != null
                ? Shacl.qualifiedMaxCount
                : Shacl.qualifiedValueShapesDisjoint);
      _warnIncomplete(
        id,
        orphanPred,
        'Qualified count/disjoint parameter ignored without '
        'sh:qualifiedValueShape.',
      );
    }

    // 34. `sh:reifierShape` + optional `sh:reificationRequired`.
    final reifShapeObj = _optionalSingle(
      id,
      Shacl.reifierShape,
      'multiple-parameters',
    );
    final reifReqObj = _optionalSingle(
      id,
      Shacl.reificationRequired,
      'multiple-parameters',
    );
    var reifRequired = false;
    if (reifReqObj != null) {
      reifRequired = _parseStrictBoolean(
        reifReqObj,
        id,
        Shacl.reificationRequired,
        'reificationRequired-datatype',
      );
    }
    if (reifShapeObj != null) {
      final propShell = shell as PropertyShape;
      if (propShell.path is! PredicatePath) {
        _illFormed(
          'sh:reifierShape requires sh:path to be a predicate IRI.',
          rule: 'reifierShape-node',
          subject: id,
          predicate: Shacl.reifierShape,
        );
      }
      final targetShape = _shells[reifShapeObj as RdfSubject]!;
      if (targetShape is! NodeShape) {
        _illFormed(
          'sh:reifierShape value must be a NodeShape.',
          rule: 'reifierShape-node',
          subject: id,
          predicate: Shacl.reifierShape,
        );
      }
      final triples = <Triple>[
        Triple(id, Shacl.reifierShape, reifShapeObj),
        if (reifReqObj != null)
          Triple(id, Shacl.reificationRequired, reifReqObj),
      ];
      final ov = _resolveReifierOverrides(triples, id);
      out.add(
        ReifierShapeCoreConstraint(
          reifierShape: targetShape,
          reificationRequired: reifRequired,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    } else if (reifReqObj != null) {
      _warnIncomplete(
        id,
        Shacl.reificationRequired,
        'sh:reificationRequired ignored without sh:reifierShape.',
      );
    }

    // 35. `sh:closed` + optional `sh:ignoredProperties`.
    final closedObj = _optionalSingle(id, Shacl.closed, 'multiple-parameters');
    final ignObj = _optionalSingle(
      id,
      Shacl.ignoredProperties,
      'multiple-parameters',
    );
    final ignoredSet = <IriTerm>{};
    if (ignObj != null) {
      _checkDynamicBlankNodeHook(ignObj, id, Shacl.ignoredProperties);
      final members = _readShaclList(
        ignObj,
        ownerSubject: id,
        ownerPredicate: Shacl.ignoredProperties,
        listRuleId: 'ignoredProperties-node',
      );
      for (final m in members) {
        if (m is! IriTerm) {
          _illFormed(
            'sh:ignoredProperties list member must be an IRI.',
            rule: 'ignoredProperties-members-nodeKind',
            subject: id,
            predicate: Shacl.ignoredProperties,
          );
        }
        ignoredSet.add(m);
      }
    }
    if (closedObj != null) {
      ClosedConstraintMode mode;
      if (closedObj == Shacl.byTypes) {
        mode = ClosedConstraintMode.byTypes;
      } else {
        final b = _parseStrictBoolean(
          closedObj,
          id,
          Shacl.closed,
          'closed-datatype',
        );
        mode = b ? ClosedConstraintMode.direct : ClosedConstraintMode.disabled;
      }
      onClosedMode(mode);
      final triples = <Triple>[
        Triple(id, Shacl.closed, closedObj),
        if (ignObj != null) Triple(id, Shacl.ignoredProperties, ignObj),
      ];
      final ov = _resolveReifierOverrides(triples, id);
      out.add(
        ClosedCoreConstraint(
          mode: mode,
          ignoredProperties: ignoredSet,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    } else if (ignObj != null) {
      _warnIncomplete(
        id,
        Shacl.ignoredProperties,
        'sh:ignoredProperties ignored without sh:closed.',
      );
    }

    // 36. `sh:hasValue`.
    for (final hvObj in g.objectsOf(id, Shacl.hasValue)) {
      final ov = singleReifier(Shacl.hasValue, hvObj);
      out.add(
        HasValueCoreConstraint(
          expectedValue: hvObj,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 37. `sh:in` (`in-node`, `in-maxCount`, `in-minListLength` SHOULD warning).
    final inObj = _optionalSingle(id, Shacl.in_, 'in-maxCount');
    if (inObj != null) {
      _checkDynamicBlankNodeHook(inObj, id, Shacl.in_);
      final members = _readShaclList(
        inObj,
        ownerSubject: id,
        ownerPredicate: Shacl.in_,
        listRuleId: 'in-node',
      );
      if (members.isEmpty && onWarning != null) {
        onWarning!(
          ShaclWarning(
            code: ShaclWarningCode.recommendedMinListLength,
            syntaxRuleId: 'in-minListLength',
            message: 'sh:in list SHOULD contain at least one member.',
            subject: id,
            predicate: Shacl.in_.iri,
          ),
        );
      }
      final ov = singleReifier(Shacl.in_, inObj);
      out.add(
        InCoreConstraint(
          allowedValues: members.toSet(),
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 38. `sh:rootClass` (IRI first, BlankNode SHACL-list second).
    for (final rcObj in g.objectsOf(id, Shacl.rootClass)) {
      final classes = _parseIriOrBlankNodeIriList(
        rcObj,
        ownerSubject: id,
        predicate: Shacl.rootClass,
        ruleId: 'rootClass-nodeKind',
      );
      final ov = singleReifier(Shacl.rootClass, rcObj);
      out.add(
        RootClassCoreConstraint(
          rootClasses: classes,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 39. `sh:uniqueValuesFor` (`uniqueValuesFor-node`: `Rdf.nil` or BlankNode
    // SHACL-list first, non-list IriTerm second).
    for (final uvObj in g.objectsOf(id, Shacl.uniqueValuesFor)) {
      List<IriTerm> props;
      if (uvObj == Rdf.nil || uvObj is BlankNode) {
        if (uvObj is BlankNode) {
          _checkDynamicBlankNodeHook(uvObj, id, Shacl.uniqueValuesFor);
        }
        final members = _readShaclList(
          uvObj,
          ownerSubject: id,
          ownerPredicate: Shacl.uniqueValuesFor,
          listRuleId: 'uniqueValuesFor-node',
        );
        props = <IriTerm>[];
        for (final m in members) {
          if (m is! IriTerm) {
            _illFormed(
              'sh:uniqueValuesFor list member must be an IRI.',
              rule: 'uniqueValuesFor-node',
              subject: id,
              predicate: Shacl.uniqueValuesFor,
            );
          }
          props.add(m);
        }
      } else if (uvObj is IriTerm) {
        props = <IriTerm>[uvObj];
      } else {
        _illFormed(
          'sh:uniqueValuesFor value must be an IRI or SHACL list of IRIs.',
          rule: 'uniqueValuesFor-node',
          subject: id,
          predicate: Shacl.uniqueValuesFor,
        );
      }
      final ov = singleReifier(Shacl.uniqueValuesFor, uvObj);
      out.add(
        UniqueValuesForCoreConstraint(
          properties: props,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    return out;
  }

  /// Resolves RDF 1.2 `rdf:reifies` constraint-level overrides (`sh:severity`,
  /// `sh:message`, `sh:deactivated`) across [parameterTriples] on [shapeId].
  ///
  /// Enforces Core §6.12 `severity-reifier-maxCount` (at most one `sh:severity`
  /// across the entire parameter-triple set `T`), unions all `sh:message`
  /// literals across reifiers of `T`, and enforces `deactivated-reifier-maxCount`
  /// (at most one reifier declaring a single `sh:deactivated` per parameter
  /// triple in `T`).
  _ReifierOverrides _resolveReifierOverrides(
    List<Triple> parameterTriples,
    RdfSubject shapeId,
  ) {
    ShaclSeverity? constraintSeverity;
    final messages = <Literal>[];
    final deactivatedList = <ShaclNodeExpression>[];

    for (final pt in parameterTriples) {
      final tt = TripleTerm.from(pt.subject, pt.predicate, pt.object);
      var hasDeactivatedOnThisTriple = false;

      for (final reifTriple in g.match(predicate: Rdf.reifies, object: tt)) {
        final reifier = reifTriple.subject;

        // 1. Constraint-wide `severity-reifier-maxCount` + `severity-nodeKind`.
        final sevVals = g.objectsOf(reifier, Shacl.severity).toList();
        if (sevVals.isNotEmpty) {
          if (sevVals.length > 1 || constraintSeverity != null) {
            _illFormed(
              'Constraint parameter triples can specify at most one reifier '
              'sh:severity value.',
              rule: 'severity-reifier-maxCount',
              subject: reifier,
              predicate: Shacl.severity,
            );
          }
          final sevVal = sevVals.single;
          if (sevVal is! IriTerm) {
            _illFormed(
              'Reifier sh:severity must be an IRI.',
              rule: 'severity-nodeKind',
              subject: reifier,
              predicate: Shacl.severity,
            );
          }
          constraintSeverity = resolveShaclSeverity(sevVal);
        }

        // 2. Union of `sh:message` (`message-datatype`).
        for (final msgVal in g.objectsOf(reifier, Shacl.message)) {
          messages.add(_validateMessageLiteral(msgVal, reifier, Shacl.message));
        }

        // 3. Per-parameter-triple `deactivated-reifier-maxCount` +
        // `deactivated-datatype`.
        final deactVals = g.objectsOf(reifier, Shacl.deactivated).toList();
        if (deactVals.isNotEmpty) {
          if (deactVals.length > 1 || hasDeactivatedOnThisTriple) {
            _illFormed(
              'A constraint parameter triple can have at most one reifier '
              'with a single sh:deactivated value.',
              rule: 'deactivated-reifier-maxCount',
              subject: reifier,
              predicate: Shacl.deactivated,
            );
          }
          hasDeactivatedOnThisTriple = true;
          deactivatedList.add(
            _compileDeactivatedExpression(
              deactVals.single,
              ownerSubject: reifier,
              predicate: Shacl.deactivated,
            ),
          );
        }
      }
    }

    return _ReifierOverrides(
      severity: constraintSeverity,
      messages: messages,
      deactivated: deactivatedList,
    );
  }

  /// Extracts direct `(shapeId, sh:property, ?ps) + (?ps, sh:path, ?predIri)`
  /// predicate IRIs from raw triples in [g] for `sh:closed true`.
  ///
  /// Raw-triple extraction is required by Core §6.10.9.1 so that deactivated or
  /// conditional property shapes still contribute their declared predicate IRIs
  /// to the closed shape's allowed-property set.
  Set<IriTerm> _extractRawDirectPropertyIris(RdfSubject shapeId) {
    final allowed = <IriTerm>{};
    for (final ps in g.objectsOf(shapeId, Shacl.property)) {
      if (ps is RdfSubject) {
        for (final p in g.objectsOf(ps, Shacl.path)) {
          if (p is IriTerm) {
            allowed.add(p);
          }
        }
      }
    }
    return Set<IriTerm>.unmodifiable(allowed);
  }

  /// Precomputes `collectProperties(T)` allowed-predicate sets for every
  /// candidate class or node shape `T` in [g] to back `sh:closed sh:ByTypes`
  /// (Core §6.10.9.1) without retaining [g] at validation time.
  Map<RdfTerm, Set<IriTerm>> _extractAllByTypesAllowedProperties() {
    // Index `(?ts, sh:targetClass, C)` in raw `shapesGraph`.
    final targetClassShapes = <RdfTerm, Set<RdfSubject>>{};
    for (final t in g.match(predicate: Shacl.targetClass)) {
      (targetClassShapes[t.object] ??= <RdfSubject>{}).add(t.subject);
    }

    // Collect every candidate type/shape node mentioned in `shapesGraph`.
    final candidates = <RdfSubject>{
      ...g.subjects,
      ...targetClassShapes.keys.whereType<RdfSubject>(),
    };
    for (final sups in _superClasses.values) {
      candidates.addAll(sups.whereType<RdfSubject>());
    }

    final memo = <RdfTerm, Set<IriTerm>>{};
    for (final start in candidates) {
      final collected = <IriTerm>{};
      final visited = <RdfSubject>{start};
      final stack = <RdfSubject>[start];

      while (stack.isNotEmpty) {
        final s = stack.removeLast();
        // (1) Direct `(s, sh:property, ?ps) + (?ps, sh:path, ?predIri)`.
        for (final ps in g.objectsOf(s, Shacl.property)) {
          if (ps is RdfSubject) {
            for (final p in g.objectsOf(ps, Shacl.path)) {
              if (p is IriTerm) {
                collected.add(p);
              }
            }
          }
        }
        // (2) When `s` is a SHACL instance of `rdfs:Class` (incl. `sh:ShapeClass`):
        // walk `(s, rdfs:subClassOf, ?sup)` and `(?ts, sh:targetClass, s)`.
        if (_isShapesGraphInstanceOf(s, Rdfs.rdfsClass)) {
          final sups = _superClasses[s];
          if (sups != null) {
            for (final sup in sups) {
              if (sup is RdfSubject && visited.add(sup)) {
                stack.add(sup);
              }
            }
          }
          final targeting = targetClassShapes[s];
          if (targeting != null) {
            for (final ts in targeting) {
              if (visited.add(ts)) {
                stack.add(ts);
              }
            }
          }
        }
        // (3) When `s` is a SHACL instance of `sh:NodeShape` (incl. `sh:ShapeClass`):
        // walk `(s, sh:node, ?ns)`.
        if (_isShapesGraphInstanceOf(s, Shacl.classNodeShape)) {
          for (final ns in g.objectsOf(s, Shacl.node)) {
            if (ns is RdfSubject && visited.add(ns)) {
              stack.add(ns);
            }
          }
        }
      }

      if (collected.isNotEmpty) {
        memo[start] = Set<IriTerm>.unmodifiable(collected);
      }
    }
    return memo;
  }

  /// Precomputes transitive `rdfs:subClassOf+` ancestor shapes for every
  /// discovered shape that is simultaneously a SHACL instance of `sh:NodeShape`
  /// and `rdfs:Class` (required by Core §3.1.7 `sh:condition` inheritance).
  Map<RdfSubject, List<Shape>> _computeExpandedConditionAncestors() {
    final out = <RdfSubject, List<Shape>>{};
    for (final cId in _discoveredShapeIds) {
      if (!_isShapesGraphInstanceOf(cId, Shacl.classNodeShape) ||
          !_isShapesGraphInstanceOf(cId, Rdfs.rdfsClass)) {
        continue;
      }
      final ancestors = <Shape>[];
      final visited = <RdfTerm>{cId};
      final queue = Queue<RdfTerm>()..add(cId);
      while (queue.isNotEmpty) {
        final cur = queue.removeFirst();
        final sups = _superClasses[cur];
        if (sups == null) {
          continue;
        }
        for (final sup in sups) {
          if (!visited.add(sup)) {
            continue;
          }
          queue.add(sup);
          if (sup is RdfSubject) {
            final supShape = _shells[sup];
            if (supShape != null &&
                _isShapesGraphInstanceOf(sup, Shacl.classNodeShape) &&
                _isShapesGraphInstanceOf(sup, Rdfs.rdfsClass)) {
              ancestors.add(supShape);
            }
          }
        }
      }
      if (ancestors.isNotEmpty) {
        out[cId] = List<Shape>.unmodifiable(ancestors);
      }
    }
    return out;
  }

  /// Runs paired `O(|V| + |E|)` Kahn topological peelings over the compiled
  /// shape-dependency graph to enforce [ShaclQuotas.maxCompileDepth] and
  /// compute [CompiledShapesGraphIr.mayProduceFailureByShapeId].
  ///
  /// Two directional passes are required:
  /// 1. **Forward in-degree-0 source peeling** measures acyclic chain depth
  ///    leading *into* a static recursion cycle (which reverse sink peeling
  ///    never visits because cycle nodes prevent upstream out-degrees from
  ///    reaching `0`), without rejecting legal SHACL 1.2 recursive shapes.
  /// 2. **Reverse out-degree-0 sink peeling** identifies every shape whose
  ///    entire reachable forward dependency subgraph is guaranteed cycle-free
  ///    (`mayProduceFailure == false`), enabling `O(1)` runtime short-circuits
  ///    in `validation_engine.dart`.
  Map<RdfSubject, bool> _computeMayProduceFailure(
    Map<RdfSubject, List<Shape>> expandedConditionAncestors,
  ) {
    final outEdges = <RdfSubject, Set<RdfSubject>>{};
    final revEdges = <RdfSubject, Set<RdfSubject>>{};

    for (final s in _shells.values) {
      final deps = <RdfSubject>{};
      for (final t in s.targets) {
        if (t is WhereTarget) {
          deps.add(t.shape.id);
        }
      }
      for (final c in s.conditions) {
        deps.add(c.id);
        final extra = expandedConditionAncestors[c.id];
        if (extra != null) {
          for (final anc in extra) {
            deps.add(anc.id);
          }
        }
      }
      for (final rawC in s.constraints) {
        final c = rawC as CompiledCoreConstraint;
        switch (c) {
          case MemberShapeCoreConstraint(:final memberShape):
            deps.add(memberShape.id);
          case NotCoreConstraint(:final shape):
          case SomeValueCoreConstraint(:final shape):
            deps.add(shape.id);
          case NodeCoreConstraint(:final shape):
            deps.add(shape.id);
          case PropertyCoreConstraint(:final shape):
            deps.add(shape.id);
          case AndCoreConstraint(:final shapes):
          case OrCoreConstraint(:final shapes):
          case XoneCoreConstraint(:final shapes):
            for (final m in shapes) {
              deps.add(m.id);
            }
          case QualifiedMinCountCoreConstraint(
            :final valueShape,
            :final siblingShapes,
          ):
          case QualifiedMaxCountCoreConstraint(
            :final valueShape,
            :final siblingShapes,
          ):
            deps.add(valueShape.id);
            for (final sib in siblingShapes) {
              deps.add(sib.id);
            }
          case ReifierShapeCoreConstraint(:final reifierShape):
            deps.add(reifierShape.id);
          default:
            break;
        }
      }
      outEdges[s.id] = deps;
      for (final dep in deps) {
        (revEdges[dep] ??= <RdfSubject>{}).add(s.id);
      }
    }

    // Forward in-degree-0 source peeling to bound acyclic shape-chain depth
    // (including chains feeding into a static recursion cycle) against
    // `quotas.maxCompileDepth`, without rejecting valid static cycles.
    final remainingInDeg = <RdfSubject, int>{
      for (final id in _shells.keys) id: (revEdges[id]?.length ?? 0),
    };
    final srcDepth = <RdfSubject, int>{};
    final sources = Queue<RdfSubject>();
    for (final e in remainingInDeg.entries) {
      if (e.value == 0) {
        srcDepth[e.key] = 1;
        sources.addLast(e.key);
      }
    }
    while (sources.isNotEmpty) {
      final u = sources.removeFirst();
      final d = srcDepth[u]!;
      if (d > quotas.maxCompileDepth) {
        throw ShaclQuotaException(
          'Shape dependency chain depth ($d) exceeds '
          'maxCompileDepth (${quotas.maxCompileDepth}).',
          kind: ShaclQuotaKind.maxCompileDepth,
          limit: quotas.maxCompileDepth,
          observed: d,
        );
      }
      final children = outEdges[u];
      if (children != null) {
        for (final v in children) {
          final cand = d + 1;
          final prev = srcDepth[v];
          if (prev == null || cand > prev) {
            srcDepth[v] = cand;
          }
          final nextIn = remainingInDeg[v]! - 1;
          remainingInDeg[v] = nextIn;
          if (nextIn == 0) {
            sources.addLast(v);
          }
        }
      }
    }

    final remainingOutDeg = <RdfSubject, int>{
      for (final e in outEdges.entries) e.key: e.value.length,
    };
    final sinkDepth = <RdfSubject, int>{};
    final sinks = Queue<RdfSubject>();
    for (final e in remainingOutDeg.entries) {
      if (e.value == 0) {
        sinkDepth[e.key] = 1;
        sinks.addLast(e.key);
      }
    }

    final cycleFree = <RdfSubject>{};
    while (sinks.isNotEmpty) {
      final v = sinks.removeFirst();
      final d = sinkDepth[v]!;
      if (d > quotas.maxCompileDepth) {
        throw ShaclQuotaException(
          'Shape dependency chain depth ($d) exceeds '
          'maxCompileDepth (${quotas.maxCompileDepth}).',
          kind: ShaclQuotaKind.maxCompileDepth,
          limit: quotas.maxCompileDepth,
          observed: d,
        );
      }
      cycleFree.add(v);
      final parents = revEdges[v];
      if (parents != null) {
        for (final u in parents) {
          final cand = d + 1;
          final prev = sinkDepth[u];
          if (prev == null || cand > prev) {
            sinkDepth[u] = cand;
          }
          final nextDeg = remainingOutDeg[u]! - 1;
          remainingOutDeg[u] = nextDeg;
          if (nextDeg == 0) {
            sinks.addLast(u);
          }
        }
      }
    }

    return <RdfSubject, bool>{
      for (final id in _shells.keys) id: !cycleFree.contains(id),
    };
  }

  // ==========================================================================
  // Iterative Property-Path, SHACL-List, Node-Expression & Literal Helpers
  // ==========================================================================

  /// Compiles a W3C SHACL 1.2 Core §3.3.1 property-path subgraph rooted at
  /// [rootNode] into an immutable [ShaclPath] using an explicit post-order
  /// enter/exit stack ([_PathCompileFrame]).
  ///
  /// Tracks `openAncestors` on the active DFS spine to reject cyclic blank-node
  /// paths (`path-non-recursive`), while caching completed blank-node subgraphs
  /// in [_compiledBlankPaths] so shared diamond path DAGs compile in linear
  /// time. Child list members are pushed in reverse order (`n - 1` down to `0`)
  /// so the LIFO frame stack evaluates them left-to-right and leaves their
  /// compiled [ShaclPath]s in forward order on `valueStack`.
  ShaclPath _compilePropertyPath(
    RdfTerm rootNode, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String nonSubjectRuleId,
  }) {
    if (rootNode is IriTerm) {
      return PredicatePath(rootNode);
    }
    if (rootNode is! BlankNode) {
      _illFormed(
        'Property path must be an IRI or blank node.',
        rule: nonSubjectRuleId,
        subject: ownerSubject,
        predicate: ownerPredicate,
      );
    }
    final cachedRoot = _compiledBlankPaths[rootNode];
    if (cachedRoot != null) {
      return cachedRoot;
    }

    final openAncestors = <BlankNode>{};
    final stack = <_PathCompileFrame>[_PathCompileFrame.enter(rootNode, 1)];
    final valueStack = <ShaclPath>[];

    while (stack.isNotEmpty) {
      final frame = stack.removeLast();
      if (!frame.isEnter) {
        final built = frame.assemble!(valueStack);
        if (frame.recordCache) {
          openAncestors.remove(frame.node);
          _compiledBlankPaths[frame.node] = built;
        }
        valueStack.add(built);
        continue;
      }

      final node = frame.node;
      final existing = _compiledBlankPaths[node];
      if (existing != null) {
        valueStack.add(existing);
        continue;
      }
      if (openAncestors.contains(node)) {
        _illFormed(
          'Recursive blank-node property path.',
          rule: 'path-non-recursive',
          subject: node,
          predicate: ownerPredicate,
        );
      }
      if (frame.depth > quotas.maxCompileDepth) {
        throw ShaclQuotaException(
          'Property-path nesting depth (${frame.depth}) exceeds '
          'maxCompileDepth (${quotas.maxCompileDepth}).',
          kind: ShaclQuotaKind.maxCompileDepth,
          limit: quotas.maxCompileDepth,
          observed: frame.depth,
        );
      }

      openAncestors.add(node);
      _compiledPathSubjects.add(node);

      final outgoing = g.match(subject: node).toList();
      if (outgoing.length == 1 &&
          _kPathOperatorPredicates.contains(outgoing.single.predicate)) {
        final single = outgoing.single;
        final opPred = single.predicate;
        final opObj = single.object;

        if (opPred == Shacl.alternativePath) {
          final members = _readShaclList(
            opObj,
            ownerSubject: node,
            ownerPredicate: opPred,
            listRuleId: 'path-alternative',
            recordCellsInPathSet: true,
          );
          if (members.length < 2) {
            _illFormed(
              'sh:alternativePath list requires at least 2 members.',
              rule: 'path-alternative',
              subject: node,
              predicate: opPred,
            );
          }
          final arity = members.length;
          stack.add(
            _PathCompileFrame.exit(node, (vals) {
              final start = vals.length - arity;
              final slice = vals.sublist(start);
              vals.removeRange(start, vals.length);
              return AlternativePath(slice);
            }),
          );
          for (var i = members.length - 1; i >= 0; i--) {
            _pushChildPathOrFail(
              members[i],
              frame.depth + 1,
              stack,
              valueStack,
              openAncestors,
              ownerNode: node,
              ownerPred: opPred,
              ruleId: 'path-alternative',
            );
          }
        } else {
          final ruleId = _unaryPathRuleId(opPred);
          stack.add(
            _PathCompileFrame.exit(node, (vals) {
              final child = vals.removeLast();
              if (opPred == Shacl.inversePath) {
                return InversePath(child);
              }
              if (opPred == Shacl.zeroOrMorePath) {
                return ZeroOrMorePath(child);
              }
              if (opPred == Shacl.oneOrMorePath) {
                return OneOrMorePath(child);
              }
              return ZeroOrOnePath(child);
            }),
          );
          _pushChildPathOrFail(
            opObj,
            frame.depth + 1,
            stack,
            valueStack,
            openAncestors,
            ownerNode: node,
            ownerPred: opPred,
            ruleId: ruleId,
          );
        }
        continue;
      }

      // Check if `node` carries any `sh:*Path` predicate (which had > 1 triple
      // or conflicted with list triples).
      for (final t in outgoing) {
        if (_kPathOperatorPredicates.contains(t.predicate)) {
          _illFormed(
            'Blank-node operator path must be the subject of exactly one '
            'triple in the shapes graph.',
            rule: _unaryOrAltPathRuleId(t.predicate),
            subject: node,
            predicate: t.predicate,
          );
        }
      }

      // Otherwise `node` must be a sequence path (`SHACL-list` with >= 2 members).
      if (outgoing.any(
        (t) => t.predicate == Rdf.first || t.predicate == Rdf.rest,
      )) {
        final members = _readShaclList(
          node,
          ownerSubject: node,
          ownerPredicate: ownerPredicate,
          listRuleId: 'path-sequence',
          recordCellsInPathSet: true,
        );
        if (members.length < 2) {
          _illFormed(
            'Sequence path list requires at least 2 members.',
            rule: 'path-sequence',
            subject: node,
            predicate: ownerPredicate,
          );
        }
        final arity = members.length;
        stack.add(
          _PathCompileFrame.exit(node, (vals) {
            final start = vals.length - arity;
            final slice = vals.sublist(start);
            vals.removeRange(start, vals.length);
            return SequencePath(slice);
          }),
        );
        for (var i = members.length - 1; i >= 0; i--) {
          _pushChildPathOrFail(
            members[i],
            frame.depth + 1,
            stack,
            valueStack,
            openAncestors,
            ownerNode: node,
            ownerPred: ownerPredicate,
            ruleId: 'path-sequence',
          );
        }
        continue;
      }

      _illFormed(
        'Blank node is not a valid SHACL property path.',
        rule: 'path-metarule',
        subject: node,
        predicate: ownerPredicate,
      );
    }

    return valueStack.single;
  }

  /// Pushes either an immediate [PredicatePath] exit frame (for an [IriTerm]
  /// [child]) or a recursive blank-node enter frame onto [stack], rejecting
  /// literals/triple terms and back-edges into [openAncestors].
  void _pushChildPathOrFail(
    RdfTerm child,
    int childDepth,
    List<_PathCompileFrame> stack,
    List<ShaclPath> valueStack,
    Set<BlankNode> openAncestors, {
    required RdfSubject ownerNode,
    required IriTerm ownerPred,
    required String ruleId,
  }) {
    if (child is IriTerm) {
      stack.add(
        _PathCompileFrame.exit(
          BlankNode(),
          (_) => PredicatePath(child),
          recordCache: false,
        ),
      );
      return;
    }
    if (child is! BlankNode) {
      _illFormed(
        'Path element must be an IRI or blank node.',
        rule: ruleId,
        subject: ownerNode,
        predicate: ownerPred,
      );
    }
    if (openAncestors.contains(child)) {
      _illFormed(
        'Recursive blank-node property path.',
        rule: 'path-non-recursive',
        subject: child,
        predicate: ownerPred,
      );
    }
    stack.add(_PathCompileFrame.enter(child, childDepth));
  }

  /// Maps a unary `sh:*Path` operator predicate [pred] to its Core §6.12 syntax
  /// rule identifier.
  static String _unaryPathRuleId(IriTerm pred) {
    if (pred == Shacl.inversePath) {
      return 'path-inverse';
    }
    if (pred == Shacl.zeroOrMorePath) {
      return 'path-zero-or-more';
    }
    if (pred == Shacl.oneOrMorePath) {
      return 'path-one-or-more';
    }
    return 'path-zero-or-one';
  }

  /// Maps any `sh:*Path` operator predicate [pred] (including
  /// `sh:alternativePath`) to its Core §6.12 syntax rule identifier.
  static String _unaryOrAltPathRuleId(IriTerm pred) =>
      pred == Shacl.alternativePath
      ? 'path-alternative'
      : _unaryPathRuleId(pred);

  /// Traverses and validates a `SHACL-list` (`rdf:nil` or acyclic `rdf:first` /
  /// `rdf:rest` chain) starting at [head], enforcing [ShaclQuotas.maxListLength].
  ///
  /// When [recordCellsInPathSet] is `true`, every visited list cell is recorded
  /// in [_compiledPathSubjects] for Stage 12 well-formedness tracking.
  List<RdfTerm> _readShaclList(
    RdfTerm head, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String listRuleId,
    bool recordCellsInPathSet = false,
  }) {
    if (head is! RdfSubject) {
      _illFormed(
        'Expected SHACL list (IRI or blank node).',
        rule: listRuleId,
        subject: ownerSubject,
        predicate: ownerPredicate,
      );
    }
    if (!_rdfNilClean) {
      _illFormed(
        'rdf:nil must not carry rdf:first or rdf:rest triples (SHACL-list).',
        rule: 'SHACL-list',
        subject: Rdf.nil,
        predicate: ownerPredicate,
      );
    }
    if (head == Rdf.nil) {
      return const <RdfTerm>[];
    }

    final items = <RdfTerm>[];
    final visited = <RdfSubject>{};
    var current = head;

    while (current != Rdf.nil) {
      if (!visited.add(current)) {
        _illFormed(
          'Cyclic rdf:rest+ chain in SHACL list.',
          rule: listRuleId,
          subject: current,
          predicate: Rdf.rest,
        );
      }
      if (recordCellsInPathSet) {
        _compiledPathSubjects.add(current);
      }
      final firsts = g.objectsOf(current, Rdf.first).toList();
      final rests = g.objectsOf(current, Rdf.rest).toList();
      if (firsts.length != 1 || rests.length != 1) {
        _illFormed(
          'Malformed SHACL list node (requires exactly one rdf:first and one '
          'rdf:rest).',
          rule: listRuleId,
          subject: current,
          predicate: ownerPredicate,
        );
      }
      items.add(firsts.single);
      if (items.length > quotas.maxListLength) {
        throw ShaclQuotaException(
          'SHACL list length (${items.length}) exceeds '
          'maxListLength (${quotas.maxListLength}).',
          kind: ShaclQuotaKind.maxListLength,
          limit: quotas.maxListLength,
          observed: items.length,
        );
      }
      final next = rests.single;
      if (next is! RdfSubject) {
        _illFormed(
          'rdf:rest object in SHACL list must be an IRI or blank node.',
          rule: listRuleId,
          subject: current,
          predicate: Rdf.rest,
        );
      }
      current = next;
    }

    return items;
  }

  /// Compiles a Core node-expression position (`sh:targetNode`, `sh:values`,
  /// `sh:defaultValue`, or `sh:deactivated`) at [exprNode].
  ///
  /// Zero-outgoing-triple blank nodes compile to [EmptyNodeExpression] (with a
  /// warning) when [allowEmptyBlankNode] is `true`, or fail with [syntaxRuleId]
  /// when a boolean result is required (`sh:deactivated`). Non-empty blank
  /// nodes and RDF 1.2 [TripleTerm]s fail closed with
  /// [ShaclUnsupportedProfileException].
  ShaclNodeExpression _compileNodeExpression(
    RdfTerm exprNode, {
    required RdfSubject ownerSubject,
    required IriTerm predicate,
    required String syntaxRuleId,
    required bool allowEmptyBlankNode,
  }) {
    if (exprNode is IriTerm) {
      return IriNodeExpression(exprNode);
    }
    if (exprNode is Literal) {
      return LiteralNodeExpression(exprNode);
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
    final outgoing = g.match(subject: bnode).toList();
    if (outgoing.isEmpty) {
      if (allowEmptyBlankNode) {
        _usedEmptyBlankNodeFallback = true;
        if (onWarning != null) {
          onWarning!(
            ShaclWarning(
              code: ShaclWarningCode.emptyBlankNodeExpression,
              message:
                  'Zero-outgoing-triple blank node compiled as '
                  'EmptyNodeExpression.',
              subject: ownerSubject,
              predicate: predicate.iri,
            ),
          );
        }
        return const EmptyNodeExpression();
      }
      _illFormed(
        'Empty blank-node expression does not evaluate to a single boolean.',
        rule: syntaxRuleId,
        subject: ownerSubject,
        predicate: predicate,
      );
    }

    for (final t in outgoing) {
      if (t.predicate == Shacl.select ||
          t.predicate == Shacl.sparqlExpr ||
          (t.predicate == Rdf.type &&
              (t.object == Shacl.selectExpression ||
                  t.object == Shacl.sparqlExprExpression))) {
        throw ShaclUnsupportedProfileException(
          'SPARQL node expression requires SHACL 1.2 SPARQL profile.',
          profile: ShaclExtensionProfile.sparql,
          subject: ownerSubject,
          predicate: predicate.iri,
        );
      }
    }

    throw ShaclUnsupportedProfileException(
      'Non-empty blank-node expression requires SHACL 1.2 Node Expressions '
      'profile.',
      profile: ShaclExtensionProfile.nodeExpressions,
      subject: ownerSubject,
      predicate: predicate.iri,
    );
  }

  /// Compiles [exprNode] as a `sh:deactivated` node expression and verifies
  /// that it is a lexically valid `xsd:boolean` [LiteralNodeExpression]
  /// (`deactivated-datatype`).
  ShaclNodeExpression _compileDeactivatedExpression(
    RdfTerm exprNode, {
    required RdfSubject ownerSubject,
    required IriTerm predicate,
  }) {
    final expr = _compileNodeExpression(
      exprNode,
      ownerSubject: ownerSubject,
      predicate: predicate,
      syntaxRuleId: 'deactivated-datatype',
      allowEmptyBlankNode: false,
    );
    if (expr is! LiteralNodeExpression ||
        expr.literal.datatype != Xsd.boolean ||
        !XsdDatatypes.boolean.isValidLexical(expr.literal.lexicalForm)) {
      _illFormed(
        'sh:deactivated must be a valid xsd:boolean literal expression.',
        rule: 'deactivated-datatype',
        subject: ownerSubject,
        predicate: predicate,
      );
    }
    return expr;
  }

  /// Checks whether a blank-node constraint parameter [value] carries SPARQL
  /// (`sh:select`, `sh:sparqlExpr`) or Dynamic SHACL (`shnex:*`, `sparql:*`)
  /// expression triples before attempting `SHACL-list` or literal validation.
  ///
  /// Running this check prior to Core datatype/list checks ensures dynamic
  /// expression-valued constraint parameters fail with
  /// [ShaclUnsupportedProfileException] rather than a misleading Core syntax
  /// error.
  void _checkDynamicBlankNodeHook(
    RdfTerm value,
    RdfSubject ownerSubject,
    IriTerm predicate,
  ) {
    if (value is! BlankNode) {
      return;
    }
    var hasDynamic = false;
    for (final t in g.match(subject: value)) {
      final pVal = t.predicate.value;
      if (t.predicate == Shacl.select ||
          t.predicate == Shacl.sparqlExpr ||
          (t.predicate == Rdf.type &&
              (t.object == Shacl.selectExpression ||
                  t.object == Shacl.sparqlExprExpression))) {
        throw ShaclUnsupportedProfileException(
          'SPARQL expression in constraint parameter requires SHACL 1.2 '
          'SPARQL profile.',
          profile: ShaclExtensionProfile.sparql,
          subject: ownerSubject,
          predicate: predicate.iri,
        );
      }
      if (pVal.startsWith(_kShnexNamespace) ||
          pVal.startsWith(_kSparqlFuncNamespace)) {
        hasDynamic = true;
      }
    }
    if (hasDynamic) {
      throw ShaclUnsupportedProfileException(
        'Dynamic expression-valued constraint parameter requires Dynamic '
        'SHACL profile.',
        profile: ShaclExtensionProfile.dynamicShacl,
        subject: ownerSubject,
        predicate: predicate.iri,
      );
    }
  }

  /// Parses [obj] as either a single [IriTerm] (checked first so `rdf:nil` `()`
  /// denotes the IRI `rdf:nil` rather than an empty list) or a blank-node
  /// `SHACL-list` of [IriTerm]s.
  List<IriTerm> _parseIriOrBlankNodeIriList(
    RdfTerm obj, {
    required RdfSubject ownerSubject,
    required IriTerm predicate,
    required String ruleId,
  }) {
    // Check `obj is IriTerm` first so `Rdf.nil` `()` takes the single-IRI branch.
    if (obj is IriTerm) {
      return <IriTerm>[obj];
    }
    if (obj is BlankNode) {
      _checkDynamicBlankNodeHook(obj, ownerSubject, predicate);
      final members = _readShaclList(
        obj,
        ownerSubject: ownerSubject,
        ownerPredicate: predicate,
        listRuleId: ruleId,
      );
      final iris = <IriTerm>[];
      for (final m in members) {
        if (m is! IriTerm) {
          _illFormed(
            'List member for ${predicate.value} must be an IRI.',
            rule: ruleId,
            subject: ownerSubject,
            predicate: predicate,
          );
        }
        iris.add(m);
      }
      return iris;
    }
    _illFormed(
      '${predicate.value} must be an IRI or blank-node SHACL list of IRIs.',
      rule: ruleId,
      subject: ownerSubject,
      predicate: predicate,
    );
  }

  /// Parses `sh:nodeKind` value [nkObj] on [shapeId] into a normalized set of
  /// the 4 atomic RDF 1.2 node-kind IRIs (`nodeKind-nodeKind`, `nodeKind-in`).
  Set<IriTerm> _parseNodeKindParameter(RdfTerm nkObj, RdfSubject shapeId) {
    if (nkObj is IriTerm) {
      if (!_kAllSevenNodeKinds.contains(nkObj)) {
        _illFormed(
          'Invalid sh:NodeKind IRI.',
          rule: 'nodeKind-in',
          subject: shapeId,
          predicate: Shacl.nodeKind,
        );
      }
      return _expandNodeKindIri(nkObj);
    }
    if (nkObj is BlankNode) {
      _checkDynamicBlankNodeHook(nkObj, shapeId, Shacl.nodeKind);
      final members = _readShaclList(
        nkObj,
        ownerSubject: shapeId,
        ownerPredicate: Shacl.nodeKind,
        listRuleId: 'nodeKind-nodeKind',
      );
      final kinds = <IriTerm>{};
      for (final m in members) {
        if (m is! IriTerm) {
          _illFormed(
            'sh:nodeKind list member must be an IRI.',
            rule: 'nodeKind-nodeKind',
            subject: shapeId,
            predicate: Shacl.nodeKind,
          );
        }
        if (!_kFourAtomicNodeKinds.contains(m)) {
          _illFormed(
            'sh:nodeKind list member must be one of the 4 atomic kinds '
            '(sh:BlankNode, sh:IRI, sh:Literal, sh:TripleTerm).',
            rule: 'nodeKind-in',
            subject: shapeId,
            predicate: Shacl.nodeKind,
          );
        }
        kinds.add(m);
      }
      return kinds;
    }
    _illFormed(
      'sh:nodeKind must be an IRI or blank-node SHACL list.',
      rule: 'nodeKind-nodeKind',
      subject: shapeId,
      predicate: Shacl.nodeKind,
    );
  }

  /// Expands one of the 7 valid `sh:NodeKind` IRIs [nk] into its underlying
  /// atomic node-kind IRI set.
  static Set<IriTerm> _expandNodeKindIri(IriTerm nk) {
    if (nk == Shacl.nodeKindBlankNodeOrIri) {
      return <IriTerm>{Shacl.nodeKindBlankNode, Shacl.nodeKindIri};
    }
    if (nk == Shacl.nodeKindBlankNodeOrLiteral) {
      return <IriTerm>{Shacl.nodeKindBlankNode, Shacl.nodeKindLiteral};
    }
    if (nk == Shacl.nodeKindIriOrLiteral) {
      return <IriTerm>{Shacl.nodeKindIri, Shacl.nodeKindLiteral};
    }
    return <IriTerm>{nk};
  }

  /// Returns the single object of `([shapeId], [predicate], ?o)` in [g], `null`
  /// when absent, or throws [maxCountRuleId] when multiple objects exist.
  RdfTerm? _optionalSingle(
    RdfSubject shapeId,
    IriTerm predicate,
    String maxCountRuleId,
  ) {
    final vals = g.objectsOf(shapeId, predicate).toList();
    if (vals.isEmpty) {
      return null;
    }
    if (vals.length > 1) {
      _illFormed(
        'Shape cannot declare multiple values for ${predicate.value}.',
        rule: maxCountRuleId,
        subject: shapeId,
        predicate: predicate,
      );
    }
    return vals.single;
  }

  /// Verifies that [term] is a [Literal] (after checking for dynamic blank-node
  /// hooks), throwing [ruleId] otherwise.
  Literal _requireLiteral(
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String ruleId,
  ) {
    _checkDynamicBlankNodeHook(term, shapeId, predicate);
    if (term is! Literal) {
      _illFormed(
        '${predicate.value} value must be an RDF literal.',
        rule: ruleId,
        subject: shapeId,
        predicate: predicate,
      );
    }
    return term;
  }

  /// Decodes [term] as a lexically valid `xsd:integer` [BigInt], throwing
  /// [ruleId] if [term] is not an `xsd:integer` literal or has an invalid
  /// lexical form.
  BigInt _parseStrictInteger(
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String ruleId,
  ) {
    _checkDynamicBlankNodeHook(term, shapeId, predicate);
    if (term is Literal && term.datatype == Xsd.integer) {
      final decoded = XsdDatatypes.integer.tryDecode(term.lexicalForm);
      if (decoded != null) {
        return decoded;
      }
    }
    _illFormed(
      '${predicate.value} value must be a valid xsd:integer literal.',
      rule: ruleId,
      subject: shapeId,
      predicate: predicate,
    );
  }

  /// Validates [term] as a lexically valid `xsd:boolean` literal and returns
  /// whether it equals `"true"^^xsd:boolean` per W3C SHACL 1.2 Core §1.2.
  bool _parseStrictBoolean(
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String ruleId,
  ) {
    _checkDynamicBlankNodeHook(term, shapeId, predicate);
    if (term is Literal &&
        term.datatype == Xsd.boolean &&
        XsdDatatypes.boolean.tryDecode(term.lexicalForm) != null) {
      // W3C SHACL 1.2 Core §1.2 defines boolean flag activation as the exact
      // RDF term `"true"^^xsd:boolean`, while `"1"` and `"0"` remain
      // syntactically valid `xsd:boolean` literals that evaluate to inactive.
      return term == Literal.boolean(true);
    }
    _illFormed(
      '${predicate.value} value must be a valid xsd:boolean literal.',
      rule: ruleId,
      subject: shapeId,
      predicate: predicate,
    );
  }

  /// Validates [term] as a lexically valid XML 1.0 `xsd:string` literal and
  /// returns its lexical form.
  String _parseStrictString(
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String ruleId,
  ) {
    _checkDynamicBlankNodeHook(term, shapeId, predicate);
    if (term is Literal &&
        term.datatype == Xsd.string &&
        XsdDatatypes.string.isValidLexical(term.lexicalForm)) {
      return term.lexicalForm;
    }
    _illFormed(
      '${predicate.value} value must be a valid xsd:string literal.',
      rule: ruleId,
      subject: shapeId,
      predicate: predicate,
    );
  }

  /// Validates [term] against Core §6.12 `message-datatype` (`xsd:string`,
  /// `rdf:langString`, `rdf:dirLangString`, or `rdf:HTML`).
  Literal _validateMessageLiteral(
    RdfTerm term,
    RdfSubject owner,
    IriTerm predicate,
  ) {
    if (term is Literal) {
      final dt = term.datatype;
      if ((dt == Xsd.string &&
              XsdDatatypes.string.isValidLexical(term.lexicalForm)) ||
          dt == Rdf.langString ||
          dt == Rdf.dirLangString ||
          dt == Rdf.html) {
        return term;
      }
    }
    _illFormed(
      'sh:message must be an xsd:string, rdf:langString, rdf:dirLangString, '
      'or rdf:HTML literal.',
      rule: 'message-datatype',
      subject: owner,
      predicate: predicate,
    );
  }

  /// Emits a [ShaclWarningCode.incompleteConstraintComponentParameters] warning
  /// when an optional multi-parameter predicate (such as `sh:flags` or
  /// `sh:ignoredProperties`) appears without its required primary parameter.
  void _warnIncomplete(RdfSubject shapeId, IriTerm predicate, String msg) {
    if (onWarning != null) {
      onWarning!(
        ShaclWarning(
          code: ShaclWarningCode.incompleteConstraintComponentParameters,
          message: msg,
          subject: shapeId,
          predicate: predicate.iri,
        ),
      );
    }
  }

  /// Throws a [ShaclIllFormedShapesGraphException] for Core §6.12 syntax rule
  /// [rule] on `([subject], [predicate])`.
  Never _illFormed(
    String msg, {
    required String rule,
    required RdfSubject subject,
    required IriTerm predicate,
  }) {
    throw ShaclIllFormedShapesGraphException(
      msg,
      syntaxRuleId: rule,
      subject: subject,
      predicate: predicate.iri,
    );
  }
}

/// Explicit enter/exit work-stack frame driving iterative post-order compilation
/// of blank-node SHACL property paths in [_ShapesCompiler._compilePropertyPath].
final class _PathCompileFrame {
  const _PathCompileFrame._({
    required this.node,
    required this.depth,
    required this.isEnter,
    required this.recordCache,
    this.assemble,
  });

  /// Creates an entry frame to inspect blank-node path [node] at nesting
  /// [depth].
  factory _PathCompileFrame.enter(BlankNode node, int depth) =>
      _PathCompileFrame._(
        node: node,
        depth: depth,
        isEnter: true,
        recordCache: true,
      );

  /// Creates a post-order exit frame that pops compiled child paths from the
  /// value stack via [assemble] and optionally caches the result under [node].
  factory _PathCompileFrame.exit(
    BlankNode node,
    ShaclPath Function(List<ShaclPath>) assemble, {
    bool recordCache = true,
  }) => _PathCompileFrame._(
    node: node,
    depth: 0,
    isEnter: false,
    recordCache: recordCache,
    assemble: assemble,
  );

  /// Blank-node path subject associated with this frame (or a placeholder when
  /// [recordCache] is `false` for inline IRI children).
  final BlankNode node;

  /// 1-based property-path AST depth checked against
  /// [ShaclQuotas.maxCompileDepth] on entry frames.
  final int depth;

  /// Whether this frame is the initial downward visit (`true`) or the upward
  /// post-order assembly step (`false`).
  final bool isEnter;

  /// Whether exiting this frame removes [node] from `openAncestors` and caches
  /// the assembled [ShaclPath] in [_ShapesCompiler._compiledBlankPaths].
  final bool recordCache;

  /// Post-order reducer consuming compiled child [ShaclPath]s from the value
  /// stack (`non-null` iff [isEnter] is `false`).
  final ShaclPath Function(List<ShaclPath>)? assemble;
}
