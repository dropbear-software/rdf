/// Multi-pass W3C SHACL 1.2 Core, Node Expressions, and Dynamic SHACL
/// shapes-graph compiler and immutable intermediate representation.
///
/// This library serves two roles:
///
/// 1. **Immutable intermediate representation:** Defines
///    [CompiledShapesGraphIr], [DerivedPropertyBinding], and the sealed
///    [CompiledCoreConstraint] hierarchy implementing [ShaclConstraint] across
///    all `39` Core constraint components, W3C SHACL 1.2 Node Expressions §7
///    `sh:expression` and `sh:nodeByExpression`, and §8
///    [DynamicCoreConstraint]s, retaining zero references to the input shapes
///    [Graph].
/// 2. **Iterative 12-stage compiler:** [compileShapesGraph] delegates to
///    [_ShapesCompiler.compile] parameterized by
///    [NodeExpressionCompilerDelegate] ([CoreOnlyExpressionCompilerDelegate]
///    for `ShapesGraph.compileCore` and `FullExpressionCompilerDelegate` for
///    `ShapesGraph.compile`), validating all Core §6.12 syntax rules in `O(1)`
///    native call-stack space.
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
import '../vocab/shnex_iris.dart';
import '../vocab/sparql_expr_iris.dart';
import 'expression_compiler_contract.dart';

/// Canonical `"true"^^xsd:boolean` literal used for W3C SHACL 1.2 boolean flag
/// activation checks.
final Literal _kTrueBooleanLiteral = Literal.boolean(true);

/// Whether [predicate] belongs to `shnex:*`, `sparql:*`, or a pre-indexed
/// custom expression function or parameter IRI in [customExpressionPredicates].
bool isNodeExpressionPredicate(
  IriTerm predicate, [
  Set<IriTerm> customExpressionPredicates = const <IriTerm>{},
]) {
  final v = predicate.value;
  return v.startsWith(ShnexIris.namespace) ||
      v.startsWith(SparqlExprIris.namespace) ||
      customExpressionPredicates.contains(predicate);
}

/// Pre-indexes custom function subject IRIs and declared `sh:parameter / sh:path`
/// IRIs across all `sh:bodyExpression` declarations in [g].
Set<IriTerm> extractCustomExpressionPredicates(Graph g) {
  final bodyTriples = g.match(predicate: Shacl.bodyExpression);
  if (bodyTriples.isEmpty) {
    return const <IriTerm>{};
  }
  final out = <IriTerm>{};
  for (final t in bodyTriples) {
    final s = t.subject;
    if (s is IriTerm) {
      out.add(s);
    }
    for (final paramObj in g.objectsOf(s, Shacl.parameter)) {
      if (paramObj is RdfSubject) {
        for (final pathObj in g.objectsOf(paramObj, Shacl.path)) {
          if (pathObj is IriTerm) {
            out.add(pathObj);
          }
        }
      }
    }
  }
  return out.isEmpty ? const <IriTerm>{} : Set<IriTerm>.unmodifiable(out);
}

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

/// Direct `(parentShape, sh:property, propertyShape)` link sharing its compiled
/// [PropertyCoreConstraint] instance for runtime `DeactivatedKey` tracking.
final class DerivedParentShapeLink {
  /// Creates a [DerivedParentShapeLink].
  const DerivedParentShapeLink({
    required this.parentShape,
    required this.propertyConstraint,
  });

  /// Parent [Shape] declaring `sh:property`.
  final Shape parentShape;

  /// Compiled `sh:property` constraint carrying any reifier
  /// `deactivatedOverrides`.
  final PropertyCoreConstraint propertyConstraint;
}

/// Pre-indexed derived/default property rule binding for a [PropertyShape]
/// declaring `sh:path == PredicatePath(predicate)` and non-null `values` or
/// `defaultValue` (SHACL 1.2 Core §6.9.3.1 & Node Expressions §4.1.4).
final class DerivedPropertyBinding {
  /// Creates a [DerivedPropertyBinding].
  DerivedPropertyBinding({
    required this.propertyShape,
    required List<DerivedParentShapeLink> parentLinks,
  }) : parentLinks = List<DerivedParentShapeLink>.unmodifiable(parentLinks);

  /// Applicable [PropertyShape] (`path is PredicatePath`).
  final PropertyShape propertyShape;

  /// Direct `(parentShape, sh:property, propertyShape)` links in the compiled
  /// shapes graph.
  final List<DerivedParentShapeLink> parentLinks;
}

/// Immutable compiled SHACL 1.2 shapes-graph intermediate representation.
///
/// Retains pre-indexed [Shape] ASTs, `rdfs:subClassOf` relations,
/// `sh:closed sh:ByTypes` property sets, custom expression functions, and
/// derived-property bindings without holding a reference to the source shapes
/// [Graph].
final class CompiledShapesGraphIr {
  /// Creates an immutable [CompiledShapesGraphIr].
  CompiledShapesGraphIr({
    required this.ownerToken,
    required List<Shape> shapes,
    required Map<RdfSubject, Shape> shapesById,
    required Set<IriTerm> entailmentRegimes,
    required this.isCertainlyWellFormed,
    required Map<RdfTerm, Set<RdfTerm>> shapesGraphSuperClasses,
    required Map<RdfSubject, List<Shape>> expandedConditionAncestorsByShapeId,
    required Map<RdfTerm, Set<IriTerm>> byTypesAllowedPredicatesByType,
    required Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
    required Set<IriTerm> customExpressionPredicates,
    required Map<IriTerm, List<DerivedPropertyBinding>>
    derivedBindingsByPredicate,
  }) : shapes = List<Shape>.unmodifiable(shapes),
       shapesById = Map<RdfSubject, Shape>.unmodifiable(shapesById),
       entailmentRegimes = Set<IriTerm>.unmodifiable(entailmentRegimes),
       shapesGraphSuperClasses = Map<RdfTerm, Set<RdfTerm>>.unmodifiable(
         shapesGraphSuperClasses,
       ),
       expandedConditionAncestorsByShapeId =
           Map<RdfSubject, List<Shape>>.unmodifiable(
             expandedConditionAncestorsByShapeId,
           ),
       byTypesAllowedPredicatesByType = Map<RdfTerm, Set<IriTerm>>.unmodifiable(
         byTypesAllowedPredicatesByType,
       ),
       customFunctionsByIri =
           Map<IriTerm, CompiledCustomFunctionIr>.unmodifiable(
             customFunctionsByIri,
           ),
       customExpressionPredicates = Set<IriTerm>.unmodifiable(
         customExpressionPredicates,
       ),
       derivedBindingsByPredicate =
           Map<IriTerm, List<DerivedPropertyBinding>>.unmodifiable(
             derivedBindingsByPredicate,
           );

  /// Opaque identity token stamped onto compiled node expressions owned by this
  /// `ShapesGraph`.
  final Object ownerToken;

  /// All discovered shapes in deterministic discovery order.
  final List<Shape> shapes;

  /// `O(1)` lookup table from shape identifier to compiled [Shape].
  final Map<RdfSubject, Shape> shapesById;

  /// Distinct `sh:entailment` regime IRIs declared anywhere in the shapes graph.
  final Set<IriTerm> entailmentRegimes;

  /// Whether compilation confirmed zero unreferenced `sh:*Path` triples, zero
  /// unvisited expression blank nodes, and zero Core-only `[]` fallbacks.
  final bool isCertainlyWellFormed;

  /// Direct `sub -> {super}` `rdfs:subClassOf` adjacency map extracted from the
  /// shapes graph (including `sh:ShapeClass -> {rdfs:Class, sh:NodeShape}`).
  final Map<RdfTerm, Set<RdfTerm>> shapesGraphSuperClasses;

  /// Precomputed Core §3.1.7 class-shape superclass condition shapes for any
  /// compiled condition shape `C` that is an instance of both `sh:NodeShape`
  /// and `rdfs:Class` in the shapes graph.
  final Map<RdfSubject, List<Shape>> expandedConditionAncestorsByShapeId;

  /// Pre-extracted `collectProperties(T)` allowed predicate IRIs per type `T`
  /// in the shapes graph for `sh:closed sh:ByTypes`.
  final Map<RdfTerm, Set<IriTerm>> byTypesAllowedPredicatesByType;

  /// Discovered Section 6 custom expression functions keyed by function IRI.
  final Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri;

  /// Pre-indexed custom function and parameter IRIs for [isNodeExpressionPredicate].
  final Set<IriTerm> customExpressionPredicates;

  /// Pre-indexed derived/default `PropertyShape` bindings keyed by direct
  /// `sh:path` predicate IRI.
  final Map<IriTerm, List<DerivedPropertyBinding>> derivedBindingsByPredicate;
}

// ============================================================================
// Non-Throwing Core Parameter Decoders (Shared With Dynamic SHACL Runtime)
// ============================================================================

/// All `7` valid `sh:NodeKind` IRIs accepted as a single `sh:nodeKind` value.
final Set<IriTerm> kAllSevenNodeKinds = <IriTerm>{
  Shacl.nodeKindBlankNode,
  Shacl.nodeKindIri,
  Shacl.nodeKindLiteral,
  Shacl.nodeKindBlankNodeOrIri,
  Shacl.nodeKindBlankNodeOrLiteral,
  Shacl.nodeKindIriOrLiteral,
  Shacl.nodeKindTripleTerm,
};

/// The `4` atomic RDF 1.2 `sh:NodeKind` IRIs permitted in multi-element
/// `sh:nodeKind` lists.
final Set<IriTerm> kFourAtomicNodeKinds = <IriTerm>{
  Shacl.nodeKindBlankNode,
  Shacl.nodeKindIri,
  Shacl.nodeKindLiteral,
  Shacl.nodeKindTripleTerm,
};

/// Expands one of the `7` valid `sh:NodeKind` IRIs [nk] into its underlying
/// atomic node-kind IRI set.
Set<IriTerm> expandNodeKindIri(IriTerm nk) {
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

/// Decodes [term] as a lexically valid `xsd:integer` [BigInt], or returns `null`.
BigInt? tryDecodeShaclIntegerParameter(RdfTerm term) =>
    (term is Literal && term.datatype == Xsd.integer)
    ? XsdDatatypes.integer.tryDecode(term.lexicalForm)
    : null;

/// Decodes [term] as a lexically valid `xsd:integer >= 0` (`minListLength` /
/// `maxListLength`), or returns `null`.
BigInt? tryDecodeShaclNonNegativeIntegerParameter(RdfTerm term) {
  final v = tryDecodeShaclIntegerParameter(term);
  return (v != null && v >= BigInt.zero) ? v : null;
}

/// Decodes [term] as a range-bound [Literal], or returns `null` if non-literal.
CompiledRangeBound? tryDecodeShaclRangeBoundParameter(RdfTerm term) =>
    term is Literal ? CompiledRangeBound.fromTerm(term) : null;

/// Decodes [term] as a lexically valid XML 1.0 `xsd:string`, or returns `null`.
String? tryDecodeShaclStringParameter(RdfTerm term) =>
    (term is Literal &&
        term.datatype == Xsd.string &&
        XsdDatatypes.string.isValidLexical(term.lexicalForm))
    ? term.lexicalForm
    : null;

/// Validates [term] as a lexically valid `xsd:boolean` literal (where `"1"` and
/// `"0"` are valid) and returns `true` iff `term == Literal.boolean(true)` per
/// W3C SHACL 1.2 Core §1.2, or `null` if [term] is not a valid `xsd:boolean`.
bool? tryDecodeShaclBooleanFlagParameter(RdfTerm term) {
  if (term is Literal &&
      term.datatype == Xsd.boolean &&
      XsdDatatypes.boolean.isValidLexical(term.lexicalForm)) {
    return term == _kTrueBooleanLiteral;
  }
  return null;
}

/// Decodes [term] as a `sh:closed` mode (`sh:ByTypes` or lexically valid
/// `xsd:boolean`), or returns `null`.
ClosedConstraintMode? tryDecodeShaclClosedModeParameter(RdfTerm term) {
  if (term == Shacl.byTypes) {
    return ClosedConstraintMode.byTypes;
  }
  final b = tryDecodeShaclBooleanFlagParameter(term);
  if (b == null) {
    return null;
  }
  return b ? ClosedConstraintMode.direct : ClosedConstraintMode.disabled;
}

/// Decodes a dynamic sequence of [terms] into `List<IriTerm>` (`0` nodes ->
/// `const []`), or returns `null` if any element is not an [IriTerm].
List<IriTerm>? tryDecodeShaclIriSequenceParameter(List<RdfTerm> terms) {
  if (terms.isEmpty) {
    return const <IriTerm>[];
  }
  final out = <IriTerm>[];
  for (final t in terms) {
    if (t is! IriTerm) {
      return null;
    }
    out.add(t);
  }
  return out;
}

/// Decodes a dynamic sequence of [terms] into `Set<IriTerm>` (`0` nodes ->
/// `const {}`), or returns `null` if any element is not an [IriTerm].
Set<IriTerm>? tryDecodeShaclIriSetParameter(List<RdfTerm> terms) {
  if (terms.isEmpty) {
    return const <IriTerm>{};
  }
  final out = <IriTerm>{};
  for (final t in terms) {
    if (t is! IriTerm) {
      return null;
    }
    out.add(t);
  }
  return out;
}

/// Decodes a dynamic `sh:languageIn` sequence of [terms] into `List<String>`
/// (`0` nodes -> `const []`), validating lexical `xsd:string` per Core
/// §6.10.4.5 without rejecting non-BCP47 strings.
List<String>? tryDecodeShaclLanguageInSequenceParameter(List<RdfTerm> terms) {
  if (terms.isEmpty) {
    return const <String>[];
  }
  final out = <String>[];
  for (final t in terms) {
    final s = tryDecodeShaclStringParameter(t);
    if (s == null) {
      return null;
    }
    out.add(s);
  }
  return out;
}

/// Decodes a dynamic `sh:nodeKind` output sequence [terms] (`0` nodes ->
/// `const {}`; `1` node -> any of the `7` `sh:NodeKind` IRIs; `>= 2` nodes ->
/// only the `4` atomic `sh:NodeKind` IRIs).
Set<IriTerm>? tryDecodeShaclDynamicNodeKindParameter(List<RdfTerm> terms) {
  if (terms.isEmpty) {
    return const <IriTerm>{};
  }
  if (terms.length == 1) {
    final single = terms.single;
    if (single is! IriTerm || !kAllSevenNodeKinds.contains(single)) {
      return null;
    }
    return expandNodeKindIri(single);
  }
  final out = <IriTerm>{};
  for (final m in terms) {
    if (m is! IriTerm || !kFourAtomicNodeKinds.contains(m)) {
      return null;
    }
    out.add(m);
  }
  return out;
}

// ============================================================================
// Compiled Constraint Component Hierarchy
// ============================================================================

/// Base class for all compiled SHACL 1.2 constraint components.
///
/// Covers all `39` Core constraint components, `sh:expression`,
/// `sh:nodeByExpression`, and [DynamicCoreConstraint].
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

  /// Whether evaluating this constraint can produce a three-valued evaluation
  /// failure.
  ///
  /// Sealed during post-compilation effect analysis across reifier
  /// [deactivatedOverrides], node expressions, dynamic parameters, referenced
  /// sub-shapes, and `sh:uniqueValuesFor` target resolution.
  bool mayFail = true;
}

/// Compiled `sh:ClassConstraintComponent` (Core §6.10.1.1).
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

/// Compiled W3C SHACL 1.2 Node Expressions §7.1
/// `sh:ExpressionConstraintComponent` (`sh:expression`).
final class ExpressionCoreConstraint extends CompiledCoreConstraint {
  /// Creates an [ExpressionCoreConstraint].
  ExpressionCoreConstraint({
    required this.expression,
    required this.sourceConstraint,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.expressionConstraintComponent);

  /// Node expression evaluated per value node `v` with `value -> v`.
  final ShaclNodeExpression expression;

  /// Detached `sh:sourceConstraint` descriptor holding a deep-copied blank-node
  /// subgraph snapshot when blank-node-rooted.
  final ExpressionSourceConstraint sourceConstraint;
}

/// Compiled W3C SHACL 1.2 Node Expressions §7.2
/// `sh:NodeByExpressionConstraintComponent` (`sh:nodeByExpression`).
final class NodeByExpressionCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [NodeByExpressionCoreConstraint].
  NodeByExpressionCoreConstraint({
    required this.expression,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  }) : super(constraintComponent: Shacl.nodeByExpressionConstraintComponent);

  /// Node expression evaluated with `focusNode = v` yielding target shape IRIs.
  final ShaclNodeExpression expression;
}

/// Compiled W3C SHACL 1.2 Node Expressions §8 Dynamic SHACL constraint instance
/// carrying at least one expression-valued parameter.
final class DynamicCoreConstraint extends CompiledCoreConstraint {
  /// Creates a [DynamicCoreConstraint].
  DynamicCoreConstraint({
    required super.constraintComponent,
    required this.spec,
    required super.severityOverride,
    required super.messageOverrides,
    required super.deactivatedOverrides,
  });

  /// Component-specific dynamic parameter specification.
  final DynamicConstraintSpec spec;
}

/// Sealed specification hierarchy for all `25` Dynamic SHACL constraint
/// component variants covering the `28` expression-eligible Core parameters.
sealed class DynamicConstraintSpec {
  const DynamicConstraintSpec();
}

/// Dynamic `sh:class` specification.
final class DynamicClassSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicClassSpec].
  const DynamicClassSpec(this.expression);

  /// Expression yielding class IRIs.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:datatype` specification.
final class DynamicDatatypeSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicDatatypeSpec].
  const DynamicDatatypeSpec(this.expression);

  /// Expression yielding datatype IRIs.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:nodeKind` specification.
final class DynamicNodeKindSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicNodeKindSpec].
  const DynamicNodeKindSpec(this.expression);

  /// Expression yielding `sh:NodeKind` IRIs.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:minCount` specification.
final class DynamicMinCountSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMinCountSpec].
  const DynamicMinCountSpec(this.expression);

  /// Expression yielding one `xsd:integer`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:maxCount` specification.
final class DynamicMaxCountSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMaxCountSpec].
  const DynamicMaxCountSpec(this.expression);

  /// Expression yielding one `xsd:integer`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:minExclusive` specification.
final class DynamicMinExclusiveSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMinExclusiveSpec].
  const DynamicMinExclusiveSpec(this.expression);

  /// Expression yielding one [Literal].
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:minInclusive` specification.
final class DynamicMinInclusiveSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMinInclusiveSpec].
  const DynamicMinInclusiveSpec(this.expression);

  /// Expression yielding one [Literal].
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:maxExclusive` specification.
final class DynamicMaxExclusiveSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMaxExclusiveSpec].
  const DynamicMaxExclusiveSpec(this.expression);

  /// Expression yielding one [Literal].
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:maxInclusive` specification.
final class DynamicMaxInclusiveSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMaxInclusiveSpec].
  const DynamicMaxInclusiveSpec(this.expression);

  /// Expression yielding one [Literal].
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:minLength` specification.
final class DynamicMinLengthSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMinLengthSpec].
  const DynamicMinLengthSpec(this.expression);

  /// Expression yielding one `xsd:integer`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:maxLength` specification.
final class DynamicMaxLengthSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMaxLengthSpec].
  const DynamicMaxLengthSpec(this.expression);

  /// Expression yielding one `xsd:integer`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:pattern` and/or `sh:flags` specification.
final class DynamicPatternSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicPatternSpec].
  const DynamicPatternSpec({
    this.patternExpr,
    this.staticPattern,
    this.flagsExpr,
    this.staticFlags,
  });

  /// Dynamic `sh:pattern` expression (`null` when [staticPattern] is used).
  final ShaclNodeExpression? patternExpr;

  /// Static `sh:pattern` string (`null` when [patternExpr] is used).
  final String? staticPattern;

  /// Optional dynamic `sh:flags` expression.
  final ShaclNodeExpression? flagsExpr;

  /// Optional static `sh:flags` string.
  final String? staticFlags;
}

/// Dynamic `sh:singleLine` specification.
final class DynamicSingleLineSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicSingleLineSpec].
  const DynamicSingleLineSpec(this.expression);

  /// Expression yielding one `xsd:boolean`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:languageIn` specification.
final class DynamicLanguageInSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicLanguageInSpec].
  const DynamicLanguageInSpec(this.expression);

  /// Expression yielding `xsd:string` language ranges.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:uniqueLang` specification.
final class DynamicUniqueLangSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicUniqueLangSpec].
  const DynamicUniqueLangSpec(this.expression);

  /// Expression yielding one `xsd:boolean`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:minListLength` specification.
final class DynamicMinListLengthSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMinListLengthSpec].
  const DynamicMinListLengthSpec(this.expression);

  /// Expression yielding one `xsd:integer >= 0`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:maxListLength` specification.
final class DynamicMaxListLengthSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicMaxListLengthSpec].
  const DynamicMaxListLengthSpec(this.expression);

  /// Expression yielding one `xsd:integer >= 0`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:uniqueMembers` specification.
final class DynamicUniqueMembersSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicUniqueMembersSpec].
  const DynamicUniqueMembersSpec(this.expression);

  /// Expression yielding one `xsd:boolean`.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:qualifiedMinCount` and/or `sh:qualifiedValueShapesDisjoint`
/// specification paired with static [valueShape].
final class DynamicQualifiedMinCountSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicQualifiedMinCountSpec].
  DynamicQualifiedMinCountSpec({
    required this.valueShape,
    this.minCountExpr,
    this.staticMinCount,
    this.disjointExpr,
    required this.staticDisjoint,
    required List<Shape> siblingShapes,
  }) : siblingShapes = List<Shape>.unmodifiable(siblingShapes);

  /// Static `sh:qualifiedValueShape`.
  final Shape valueShape;

  /// Dynamic `sh:qualifiedMinCount` expression (`null` when [staticMinCount] is
  /// used).
  final ShaclNodeExpression? minCountExpr;

  /// Static `sh:qualifiedMinCount` (`null` when [minCountExpr] is used).
  final BigInt? staticMinCount;

  /// Optional dynamic `sh:qualifiedValueShapesDisjoint` expression.
  final ShaclNodeExpression? disjointExpr;

  /// Static `sh:qualifiedValueShapesDisjoint` flag when [disjointExpr] is `null`.
  final bool staticDisjoint;

  /// Precomputed candidate disjoint sibling shapes.
  final List<Shape> siblingShapes;
}

/// Dynamic `sh:qualifiedMaxCount` and/or `sh:qualifiedValueShapesDisjoint`
/// specification paired with static [valueShape].
final class DynamicQualifiedMaxCountSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicQualifiedMaxCountSpec].
  DynamicQualifiedMaxCountSpec({
    required this.valueShape,
    this.maxCountExpr,
    this.staticMaxCount,
    this.disjointExpr,
    required this.staticDisjoint,
    required List<Shape> siblingShapes,
  }) : siblingShapes = List<Shape>.unmodifiable(siblingShapes);

  /// Static `sh:qualifiedValueShape`.
  final Shape valueShape;

  /// Dynamic `sh:qualifiedMaxCount` expression (`null` when [staticMaxCount] is
  /// used).
  final ShaclNodeExpression? maxCountExpr;

  /// Static `sh:qualifiedMaxCount` (`null` when [maxCountExpr] is used).
  final BigInt? staticMaxCount;

  /// Optional dynamic `sh:qualifiedValueShapesDisjoint` expression.
  final ShaclNodeExpression? disjointExpr;

  /// Static `sh:qualifiedValueShapesDisjoint` flag when [disjointExpr] is `null`.
  final bool staticDisjoint;

  /// Precomputed candidate disjoint sibling shapes.
  final List<Shape> siblingShapes;
}

/// Dynamic `sh:reificationRequired` specification paired with static
/// [reifierShape].
final class DynamicReifierShapeSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicReifierShapeSpec].
  const DynamicReifierShapeSpec({
    required this.reifierShape,
    required this.reificationRequiredExpr,
  });

  /// Static `sh:reifierShape` [NodeShape].
  final NodeShape reifierShape;

  /// Dynamic `sh:reificationRequired` expression yielding one `xsd:boolean`.
  final ShaclNodeExpression reificationRequiredExpr;
}

/// Dynamic `sh:closed` and/or `sh:ignoredProperties` specification.
final class DynamicClosedSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicClosedSpec].
  DynamicClosedSpec({
    this.closedExpr,
    this.staticMode,
    this.ignoredPropertiesExpr,
    Set<IriTerm> staticIgnoredProperties = const <IriTerm>{},
  }) : staticIgnoredProperties = Set<IriTerm>.unmodifiable(
         staticIgnoredProperties,
       );

  /// Dynamic `sh:closed` expression (`null` when [staticMode] is used).
  final ShaclNodeExpression? closedExpr;

  /// Static `sh:closed` mode (`null` when [closedExpr] is used).
  final ClosedConstraintMode? staticMode;

  /// Optional dynamic `sh:ignoredProperties` expression.
  final ShaclNodeExpression? ignoredPropertiesExpr;

  /// Static `sh:ignoredProperties` set when [ignoredPropertiesExpr] is `null`.
  final Set<IriTerm> staticIgnoredProperties;
}

/// Dynamic `sh:in` specification.
final class DynamicInSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicInSpec].
  const DynamicInSpec(this.expression);

  /// Expression yielding allowed RDF terms.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:rootClass` specification.
final class DynamicRootClassSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicRootClassSpec].
  const DynamicRootClassSpec(this.expression);

  /// Expression yielding root class IRIs.
  final ShaclNodeExpression expression;
}

/// Dynamic `sh:uniqueValuesFor` specification.
final class DynamicUniqueValuesForSpec extends DynamicConstraintSpec {
  /// Creates a [DynamicUniqueValuesForSpec].
  const DynamicUniqueValuesForSpec(this.expression);

  /// Expression yielding key property IRIs.
  final ShaclNodeExpression expression;
}

// ============================================================================
// Purely Synchronous O(1)-Stack Compiler Entry Points
// ============================================================================

/// Compiles [shapesGraph] synchronously into an immutable, zero-retained-graph
/// [CompiledShapesGraphIr].
CompiledShapesGraphIr compileShapesGraph(
  Graph shapesGraph, {
  CompileOptions options = const CompileOptions(),
  NodeExpressionCompilerDelegate expressionDelegate =
      const CoreOnlyExpressionCompilerDelegate(),
}) => _ShapesCompiler(
  shapesGraph,
  options,
  expressionDelegate: expressionDelegate,
).compile();

/// Demand-compiles [seedShapeId] from [expressionGraph] against [baseIr].
///
/// Returns `baseIr.shapesById[seedShapeId]` immediately when [seedShapeId] was
/// already compiled into [baseIr]; otherwise compiles only the reachable shape
/// subgraph in [expressionGraph], metering visited triples against
/// [ShaclQuotas.maxTotalShapesTriples] on [quotas].
Shape compileInlineShapeSubgraph({
  required Graph expressionGraph,
  required RdfSubject seedShapeId,
  required CompiledShapesGraphIr baseIr,
  required NodeExpressionCompilerDelegate expressionDelegate,
  required ShaclQuotas quotas,
  ShaclWarningCallback? onWarning,
  void Function(int delta)? onVisitedTriples,
}) {
  final precompiled = baseIr.shapesById[seedShapeId];
  if (precompiled != null) {
    return precompiled;
  }
  final compiler = _ShapesCompiler(
    expressionGraph,
    CompileOptions(quotas: quotas, onWarning: onWarning),
    expressionDelegate: expressionDelegate,
    baseIr: baseIr,
    externalTripleCharger: onVisitedTriples,
  );
  return compiler.compileDemandSubgraph(seedShapeId);
}

/// Compiles a standalone [expressionNode] from [expressionGraph] against
/// [baseIr] for `ShapesGraph.compileExpression`.
///
/// Demand-compiles any filter-shape subjects referenced inside [expressionGraph]
/// that are absent from [baseIr], metering only visited subgraph triples
/// against [ShaclQuotas.maxTotalShapesTriples] on [quotas].
ShaclNodeExpression compileStandaloneNodeExpression({
  required Graph expressionGraph,
  required RdfTerm expressionNode,
  required CompiledShapesGraphIr baseIr,
  required NodeExpressionCompilerDelegate expressionDelegate,
  required ShaclQuotas quotas,
  ShaclWarningCallback? onWarning,
}) {
  var meteredTriples = 0;
  final meteredSubjects = <RdfSubject>{};

  void chargeDelta(int delta) {
    if (delta <= 0) {
      return;
    }
    meteredTriples += delta;
    if (meteredTriples > quotas.maxTotalShapesTriples) {
      throw ShaclQuotaException(
        'Standalone expression subgraph triples ($meteredTriples) exceed '
        'maxTotalShapesTriples (${quotas.maxTotalShapesTriples}).',
        kind: ShaclQuotaKind.maxTotalShapesTriples,
        limit: quotas.maxTotalShapesTriples,
        observed: meteredTriples,
      );
    }
  }

  void meterSubjectOnce(RdfSubject subj) {
    if (meteredSubjects.add(subj)) {
      chargeDelta(expressionGraph.match(subject: subj).length);
    }
  }

  final helper = _ShapesCompiler(
    expressionGraph,
    CompileOptions(quotas: quotas, onWarning: onWarning),
    expressionDelegate: expressionDelegate,
    baseIr: baseIr,
    externalTripleCharger: chargeDelta,
  );

  final demandCompiledShapes = <RdfSubject, Shape>{};

  return expressionDelegate.compileStandaloneExpression(
    expressionGraph: expressionGraph,
    expressionNode: expressionNode,
    ownerToken: baseIr.ownerToken,
    customFunctionsByIri: baseIr.customFunctionsByIri,
    isNodeExpressionPredicate: (pred) =>
        isNodeExpressionPredicate(pred, baseIr.customExpressionPredicates),
    resolveOrCompileShape:
        (
          shapeNode, {
          required ownerSubject,
          required ownerPredicate,
          required syntaxRuleId,
        }) {
          if (shapeNode is! RdfSubject) {
            throw ShaclIllFormedShapesGraphException(
              'Expected IRI or blank-node shape for ${ownerPredicate.value}.',
              syntaxRuleId: syntaxRuleId,
              subject: ownerSubject,
              predicate: ownerPredicate.iri,
            );
          }
          final pre = baseIr.shapesById[shapeNode];
          if (pre != null) {
            return pre;
          }
          final existing = demandCompiledShapes[shapeNode];
          if (existing != null) {
            return existing;
          }
          final built = compileInlineShapeSubgraph(
            expressionGraph: expressionGraph,
            seedShapeId: shapeNode,
            baseIr: baseIr,
            expressionDelegate: expressionDelegate,
            quotas: quotas,
            onWarning: onWarning,
            onVisitedTriples: chargeDelta,
          );
          demandCompiledShapes[shapeNode] = built;
          return built;
        },
    compilePath:
        (
          rootNode, {
          required ownerSubject,
          required ownerPredicate,
          required nonSubjectRuleId,
        }) => helper._compilePropertyPath(
          rootNode,
          ownerSubject: ownerSubject,
          ownerPredicate: ownerPredicate,
          nonSubjectRuleId: nonSubjectRuleId,
          onSubjectVisited: meterSubjectOnce,
        ),
    readShaclList:
        (
          head, {
          required ownerSubject,
          required ownerPredicate,
          required listRuleId,
          onCellVisited,
        }) => helper._readShaclList(
          head,
          ownerSubject: ownerSubject,
          ownerPredicate: ownerPredicate,
          listRuleId: listRuleId,
          onCellVisited: (cell) {
            meterSubjectOnce(cell);
            onCellVisited?.call(cell);
          },
        ),
    onExpressionBlankNodeVisited: meterSubjectOnce,
    quotas: quotas,
    onWarning: onWarning,
  );
}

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
/// components (`maxCount 1` per Core §3.1.1 `multiple-parameters`).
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

/// The `5` SHACL property-path operator predicates.
final Set<IriTerm> _kPathOperatorPredicates = <IriTerm>{
  Shacl.alternativePath,
  Shacl.inversePath,
  Shacl.zeroOrMorePath,
  Shacl.oneOrMorePath,
  Shacl.zeroOrOnePath,
};

/// Direct shape-taking predicates expanded during demand-driven shape discovery.
final List<(IriTerm, String)> _kDirectShapeEdges = <(IriTerm, String)>[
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

/// List shape-taking predicates expanded during demand-driven shape discovery.
final List<(IriTerm, String, String)> _kListShapeEdges =
    <(IriTerm, String, String)>[
      (Shacl.and, 'and-node', 'and-members-node'),
      (Shacl.or, 'or-node', 'or-members-node'),
      (Shacl.xone, 'xone-node', 'xone-members-node'),
    ];

/// Aggregated RDF 1.2 `rdf:reifies` constraint-level overrides resolved across
/// a constraint instance's parameter-triple set.
final class _ReifierOverrides {
  const _ReifierOverrides({
    required this.severity,
    required this.messages,
    required this.deactivated,
  });

  /// Optional constraint-level `sh:severity` override.
  final ShaclSeverity? severity;

  /// Aggregated constraint-level `sh:message` literals.
  final List<Literal> messages;

  /// Constraint-level `sh:deactivated` override expressions (`OR` union).
  final List<ShaclNodeExpression> deactivated;
}

/// Stateful single-invocation compiler transforming [g] into an immutable
/// [CompiledShapesGraphIr] (or demand-compiling an inline filter-shape subgraph
/// when [baseIr] is non-null).
final class _ShapesCompiler {
  _ShapesCompiler(
    this.g,
    this.options, {
    required this.expressionDelegate,
    this.baseIr,
    this.externalTripleCharger,
  }) : quotas = options.quotas,
       onWarning = options.onWarning,
       ownerToken = baseIr?.ownerToken ?? Object(),
       _rdfNilClean =
           g.objectsOf(Rdf.nil, Rdf.first).isEmpty &&
           g.objectsOf(Rdf.nil, Rdf.rest).isEmpty;

  /// Input shapes or standalone expression [Graph].
  final Graph g;

  /// Active compile-time quotas, profile flags, and warning callback.
  final CompileOptions options;

  /// Strategy delegate compiling node expressions and Dynamic SHACL parameters.
  final NodeExpressionCompilerDelegate expressionDelegate;

  /// Pre-compiled parent shapes-graph IR when demand-compiling an inline shape
  /// subgraph, or `null` during full shapes-graph compilation.
  final CompiledShapesGraphIr? baseIr;

  /// Optional external triple-budget charger shared across a standalone
  /// expression compilation call.
  final void Function(int delta)? externalTripleCharger;

  /// Compile-time resource ceilings extracted from [options].
  final ShaclQuotas quotas;

  /// Optional non-fatal warning callback extracted from [options].
  final ShaclWarningCallback? onWarning;

  /// Opaque identity token stamped onto compiled node expressions.
  final Object ownerToken;

  /// Whether `rdf:nil` in [g] carries zero illegal `rdf:first` or `rdf:rest`
  /// triples (`SHACL-list` well-formedness).
  final bool _rdfNilClean;

  /// Cumulative shapes-graph and detached `sh:expression` subgraph triples
  /// charged against [ShaclQuotas.maxTotalShapesTriples].
  int _cumulativeTriples = 0;

  /// Subjects in [g] whose outgoing triples have already been charged during
  /// demand subgraph compilation.
  final Set<RdfSubject> _demandMeteredSubjects = <RdfSubject>{};

  /// Direct `subClass -> {superClass}` `rdfs:subClassOf` adjacency map.
  final Map<RdfTerm, Set<RdfTerm>> _superClasses = <RdfTerm, Set<RdfTerm>>{};

  /// Memoized transitive `rdfs:subClassOf*` subtype sets keyed by superclass.
  final Map<IriTerm, Set<RdfTerm>> _subClassesCache = <IriTerm, Set<RdfTerm>>{};

  /// Parameter predicate IRIs declared on user-defined
  /// `sh:ConstraintComponent`s in [g].
  final Set<IriTerm> _customComponentPredicates = <IriTerm>{};

  /// Pre-indexed custom expression function and parameter IRIs in [g].
  Set<IriTerm> _customExpressionPredicates = const <IriTerm>{};

  /// Discovered W3C SHACL 1.2 Node Expressions §6 custom functions keyed by
  /// function IRI.
  Map<IriTerm, CompiledCustomFunctionIr> _customFunctionsByIri =
      const <IriTerm, CompiledCustomFunctionIr>{};

  /// Shape identifiers discovered in deterministic traversal order.
  final Set<RdfSubject> _discoveredShapeIds = <RdfSubject>{};

  /// 1-based discovery depth recorded per shape identifier for
  /// [ShaclQuotas.maxCompileDepth] enforcement.
  final Map<RdfSubject, int> _discoveredShapeDepth = <RdfSubject, int>{};

  /// Identity-stable [Shape] shells allocated in Stage 6 and sealed in Stage 8
  /// and Stage 11.
  final Map<RdfSubject, Shape> _shells = <RdfSubject, Shape>{};

  /// Memoized compiled blank-node property paths shared across shapes and
  /// expressions.
  final Map<BlankNode, ShaclPath> _compiledBlankPaths =
      <BlankNode, ShaclPath>{};

  /// Blank-node path subjects and list cells visited by [_compilePropertyPath].
  final Set<RdfSubject> _compiledPathSubjects = <RdfSubject>{};

  /// Blank-node expression subjects and list cells visited during expression
  /// compilation (consulted in Stage 12).
  final Set<BlankNode> _compiledExprBlankNodes = <BlankNode>{};

  /// Static [LocalExpressionFacts] recorded for every compiled expression AST
  /// instance during Stage 6 and Stage 8 (consulted in Stage 11).
  final Map<ShaclNodeExpression, LocalExpressionFacts> _exprFacts =
      Map<ShaclNodeExpression, LocalExpressionFacts>.identity();

  /// Whether Core-only compilation accepted an unverified empty blank node `[]`
  /// as an [EmptyNodeExpression].
  bool _usedEmptyBlankNodeFallback = false;

  /// Charges [delta] triples against [externalTripleCharger] or
  /// [_cumulativeTriples], enforcing [ShaclQuotas.maxTotalShapesTriples].
  void _chargeTriples(int delta) {
    if (delta <= 0) {
      return;
    }
    if (externalTripleCharger != null) {
      externalTripleCharger!(delta);
      return;
    }
    _cumulativeTriples += delta;
    if (_cumulativeTriples > quotas.maxTotalShapesTriples) {
      throw ShaclQuotaException(
        'Cumulative shapes-graph and sh:expression subgraph triples '
        '($_cumulativeTriples) exceed maxTotalShapesTriples '
        '(${quotas.maxTotalShapesTriples}).',
        kind: ShaclQuotaKind.maxTotalShapesTriples,
        limit: quotas.maxTotalShapesTriples,
        observed: _cumulativeTriples,
      );
    }
  }

  /// Charges the outgoing triple count of [subj] once when demand-compiling
  /// against a pre-compiled [baseIr].
  void _meterDemandSubject(RdfSubject subj) {
    if (baseIr != null && _demandMeteredSubjects.add(subj)) {
      _chargeTriples(g.match(subject: subj).length);
    }
  }

  /// Constructs the host [ExpressionCompilerContext] wiring [expressionDelegate]
  /// back into this compiler's path, list, shape-lookup, and quota helpers.
  ExpressionCompilerContext _buildExprContext() => ExpressionCompilerContext(
    graph: g,
    ownerToken: ownerToken,
    quotas: quotas,
    onWarning: onWarning,
    isNodeExpressionPredicate: (pred) =>
        isNodeExpressionPredicate(pred, _customExpressionPredicates),
    isShapesGraphInstanceOf: _isShapesGraphInstanceOf,
    isShapesGraphSubClassOf: _isShapesGraphSubClassOf,
    readShaclList:
        (
          head, {
          required ownerSubject,
          required ownerPredicate,
          required listRuleId,
          onCellVisited,
        }) => _readShaclList(
          head,
          ownerSubject: ownerSubject,
          ownerPredicate: ownerPredicate,
          listRuleId: listRuleId,
          onCellVisited: (cell) {
            _meterDemandSubject(cell);
            onCellVisited?.call(cell);
          },
        ),
    compilePath:
        (
          rootNode, {
          required ownerSubject,
          required ownerPredicate,
          required nonSubjectRuleId,
        }) => _compilePropertyPath(
          rootNode,
          ownerSubject: ownerSubject,
          ownerPredicate: ownerPredicate,
          nonSubjectRuleId: nonSubjectRuleId,
          onSubjectVisited: _meterDemandSubject,
        ),
    resolveShape:
        (
          shapeNode, {
          required ownerSubject,
          required ownerPredicate,
          required syntaxRuleId,
        }) {
          if (shapeNode is! RdfSubject) {
            _illFormed(
              'Expected IRI or blank-node shape for ${ownerPredicate.value}.',
              rule: syntaxRuleId,
              subject: ownerSubject,
              predicate: ownerPredicate,
            );
          }
          final resolved = _lookupCompiledOrShellShape(shapeNode);
          if (resolved == null) {
            _illFormed(
              'Unresolved shape ${shapeNode.toString()} in '
              '${ownerPredicate.value}.',
              rule: syntaxRuleId,
              subject: ownerSubject,
              predicate: ownerPredicate,
            );
          }
          return resolved;
        },
    recordVisitedExpressionBlankNode: (b) {
      _meterDemandSubject(b);
      _compiledExprBlankNodes.add(b);
    },
    chargeCopiedCbdTriple: () => _chargeTriples(1),
    markUsedCoreEmptyBlankNodeFallback: () {
      _usedEmptyBlankNodeFallback = true;
    },
    customFunctionsByIri: _customFunctionsByIri,
  );

  /// Looks up [id] in local [_shells] or in pre-compiled [baseIr].
  Shape? _lookupCompiledOrShellShape(RdfSubject id) =>
      _shells[id] ?? baseIr?.shapesById[id];

  /// Executes all 12 synchronous compilation stages over [g] and returns the
  /// frozen [CompiledShapesGraphIr].
  CompiledShapesGraphIr compile() {
    // Stage 1: Entry quota check.
    _chargeTriples(g.length);

    // Stage 2: Graph-level `entailment-nodeKind` and `dataGraph-nodeKind`.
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

    // Stage 3: Pre-extract shapes-graph `rdfs:subClassOf` adjacency map.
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

    // Stage 4: Pre-index custom `sh:ConstraintComponent` parameter predicates
    // and discover Section 6 custom expression function headers.
    _indexCustomConstraintComponents();
    _customExpressionPredicates = extractCustomExpressionPredicates(g);
    _customFunctionsByIri = expressionDelegate.discoverCustomFunctions(
      _buildExprContext(),
    );

    // Stage 5: Demand-driven Core §3.1 + expression filter-shape fixpoint
    // discovery.
    _discoverShapesFullGraphFixpoint();

    // Stage 6: Pass 1 shape shell allocation & `sh:path` / `sh:deactivated` /
    // `sh:values` / `sh:defaultValue` compilation.
    final exprCtx = _buildExprContext();
    // Allocate all shape shells before compiling custom function bodies and
    // shape expression slots so filter-shape references inside custom functions
    // resolve directly against `_shells[id]`.
    final pendingShellExprSlots =
        <RdfSubject, (RdfTerm?, RdfTerm?, RdfTerm?)>{};
    for (final id in _discoveredShapeIds) {
      final (shell, deactRaw, valRaw, defRaw) = _allocateShapeShell(id);
      _shells[id] = shell;
      if (deactRaw != null || valRaw != null || defRaw != null) {
        pendingShellExprSlots[id] = (deactRaw, valRaw, defRaw);
      }
    }

    // Compile and close Section 6 custom function bodies now that all `_shells`
    // exist and before compiling shape expression slots / Dynamic SHACL params.
    expressionDelegate.compileCustomFunctionBodies(
      exprCtx,
      _customFunctionsByIri,
    );

    // Complete shape-level `sh:deactivated`, `sh:values`, and `sh:defaultValue`
    // expression compilation so custom-function calls inside those slots resolve
    // against sealed `closedFacts`.
    _finalizeShellExpressionSlots(exprCtx, pendingShellExprSlots);

    // Stage 7: Precompute static `siblingShapes(Q)` for static `true` or
    // dynamic `sh:qualifiedValueShapesDisjoint`.
    final siblingShapeIdsByPropShape = _computeQualifiedSiblingIds();

    // Stage 8: Pass 2 targets, conditions, constraints (including Section 7
    // `sh:expression` / `sh:nodeByExpression` and Section 8 `DynamicCoreConstraint`),
    // and `sealCompiledShape`.
    var usesByTypesClosed = false;

    for (final entry in _shells.entries) {
      final id = entry.key;
      final shell = entry.value;
      _checkActiveExtensionHooksAndUnknownPredicates(id);

      final targets = _compileShapeTargets(exprCtx, id);
      final conditions = _compileShapeConditions(id);
      var needsDirectClosedPredicates = false;
      final constraints = _compileShapeConstraints(
        exprCtx,
        id,
        shell,
        siblingShapeIdsByPropShape,
        onClosedMode: (mode, {required isDynamicClosed}) {
          if (isDynamicClosed) {
            needsDirectClosedPredicates = true;
            usesByTypesClosed = true;
          } else if (mode == ClosedConstraintMode.direct) {
            needsDirectClosedPredicates = true;
          } else if (mode == ClosedConstraintMode.byTypes) {
            usesByTypesClosed = true;
          }
        },
      );

      final directClosed = needsDirectClosedPredicates
          ? _extractRawDirectPropertyIris(id)
          : const <IriTerm>{};

      sealCompiledShape(
        shell,
        targets: targets,
        conditions: conditions,
        constraints: constraints,
        directClosedPredicates: directClosed,
      );
    }

    // Index `derivedBindingsByPredicate` across compiled shapes after Stage 8.
    final derivedBindingsByPredicate = _indexDerivedPropertyBindings();

    // Stage 9: Bounded zero-graph pre-extraction of `sh:closed sh:ByTypes`
    // `collectProperties(T)` tables.
    final byTypesMap = _extractBoundedByTypesAllowedProperties(
      usesByTypesClosed: usesByTypesClosed,
    );

    // Stage 10: Precompute Core §3.1.7 class-shape superclass condition
    // ancestors.
    final expandedConditionAncestors = _computeExpandedConditionAncestors();

    // Stage 11: Kahn `maxCompileDepth` peelings + unified `(conforms(S),
    // targets(S))` fallibility and two-pass determinism analysis.
    _runStage11DepthAndEffectAnalysis(
      expandedConditionAncestors: expandedConditionAncestors,
      derivedBindingsByPredicate: derivedBindingsByPredicate,
    );

    // Stage 12: `isCertainlyWellFormed` check (no uncompiled `sh:*Path`
    // triples, no unvisited expression blank nodes, and no Core-only `[]`
    // fallbacks).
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

    var hasUnvisitedExprBlankNodes = false;
    if (!hasUncompiledPathTriples && !_usedEmptyBlankNodeFallback) {
      for (final subj in g.subjects) {
        if (subj is BlankNode && !_compiledExprBlankNodes.contains(subj)) {
          for (final t in g.match(subject: subj)) {
            if (isNodeExpressionPredicate(
              t.predicate,
              _customExpressionPredicates,
            )) {
              hasUnvisitedExprBlankNodes = true;
              break;
            }
          }
          if (hasUnvisitedExprBlankNodes) {
            break;
          }
        }
      }
    }

    final orderedShapes = _shells.values.toList(growable: false);
    return CompiledShapesGraphIr(
      ownerToken: ownerToken,
      shapes: orderedShapes,
      shapesById: _shells,
      entailmentRegimes: entailmentRegimes,
      isCertainlyWellFormed:
          !hasUncompiledPathTriples &&
          !_usedEmptyBlankNodeFallback &&
          !hasUnvisitedExprBlankNodes,
      shapesGraphSuperClasses: frozenSuperClasses,
      expandedConditionAncestorsByShapeId: expandedConditionAncestors,
      byTypesAllowedPredicatesByType: byTypesMap,
      customFunctionsByIri: _customFunctionsByIri,
      customExpressionPredicates: _customExpressionPredicates,
      derivedBindingsByPredicate: derivedBindingsByPredicate,
    );
  }

  /// Demand-compiles the filter-shape subgraph rooted at [seedShapeId] against
  /// read-only [baseIr] without scanning unrelated triples in [g].
  Shape compileDemandSubgraph(RdfSubject seedShapeId) {
    final base = baseIr!;
    for (final e in base.shapesGraphSuperClasses.entries) {
      _superClasses[e.key] = Set<RdfTerm>.of(e.value);
    }
    (_superClasses[Shacl.classShapeClass] ??= <RdfTerm>{})
      ..add(Rdfs.rdfsClass)
      ..add(Shacl.classNodeShape);

    _customExpressionPredicates = base.customExpressionPredicates;
    _customFunctionsByIri = base.customFunctionsByIri;

    _discoverShapesDemandFixpoint(seedShapeId);

    // Pull local `rdfs:subClassOf` chains for any `rdf:type` classes on
    // demand-discovered shapes without scanning the entire focusGraph.
    final typeQueue = Queue<RdfSubject>();
    final seenTypes = <RdfSubject>{};
    for (final s in _discoveredShapeIds) {
      if (s is IriTerm && seenTypes.add(s)) {
        typeQueue.addLast(s);
      }
      for (final t in g.objectsOf(s, Rdf.type)) {
        if (t is RdfSubject && seenTypes.add(t)) {
          typeQueue.addLast(t);
        }
      }
    }
    while (typeQueue.isNotEmpty) {
      final cur = typeQueue.removeFirst();
      _meterDemandSubject(cur);
      for (final sup in g.objectsOf(cur, Rdfs.subClassOf)) {
        (_superClasses[cur] ??= <RdfTerm>{}).add(sup);
        if (sup is RdfSubject && seenTypes.add(sup)) {
          typeQueue.addLast(sup);
        }
      }
    }
    _subClassesCache.clear();

    final exprCtx = _buildExprContext();
    final pendingShellExprSlots =
        <RdfSubject, (RdfTerm?, RdfTerm?, RdfTerm?)>{};
    for (final id in _discoveredShapeIds) {
      final (shell, deactRaw, valRaw, defRaw) = _allocateShapeShell(id);
      _shells[id] = shell;
      if (deactRaw != null || valRaw != null || defRaw != null) {
        pendingShellExprSlots[id] = (deactRaw, valRaw, defRaw);
      }
    }
    _finalizeShellExpressionSlots(exprCtx, pendingShellExprSlots);

    final siblingShapeIdsByPropShape = _computeQualifiedSiblingIds();
    for (final entry in _shells.entries) {
      final id = entry.key;
      final shell = entry.value;
      _checkActiveExtensionHooksAndUnknownPredicates(id);
      final targets = _compileShapeTargets(exprCtx, id);
      final conditions = _compileShapeConditions(id);
      var needsDirectClosed = false;
      final constraints = _compileShapeConstraints(
        exprCtx,
        id,
        shell,
        siblingShapeIdsByPropShape,
        onClosedMode: (mode, {required isDynamicClosed}) {
          if (isDynamicClosed || mode == ClosedConstraintMode.direct) {
            needsDirectClosed = true;
          }
        },
      );
      final directClosed = needsDirectClosed
          ? _extractRawDirectPropertyIris(id)
          : const <IriTerm>{};
      sealCompiledShape(
        shell,
        targets: targets,
        conditions: conditions,
        constraints: constraints,
        directClosedPredicates: directClosed,
      );
    }

    final expandedConditionAncestors = _computeExpandedConditionAncestors();
    _runStage11DepthAndEffectAnalysis(
      expandedConditionAncestors: expandedConditionAncestors,
      derivedBindingsByPredicate: base.derivedBindingsByPredicate,
    );

    return _shells[seedShapeId]!;
  }

  /// Indexes parameter predicates declared on user-defined
  /// `sh:ConstraintComponent` instances in [g] so active custom component hooks
  /// raise [ShaclUnsupportedProfileException].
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

  /// Computes and caches all classes in [g] whose `rdfs:subClassOf*` closure
  /// reaches [targetClass].
  Set<RdfTerm> _subClassesOf(IriTerm targetClass) {
    final cached = _subClassesCache[targetClass];
    if (cached != null) {
      return cached;
    }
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

  /// Whether [node] has an `rdf:type` triple in [g] whose object is
  /// [targetClass] or a subtype of [targetClass].
  bool _isShapesGraphInstanceOf(RdfSubject node, IriTerm targetClass) {
    final validTypes = _subClassesOf(targetClass);
    for (final t in g.objectsOf(node, Rdf.type)) {
      if (validTypes.contains(t)) {
        return true;
      }
    }
    return false;
  }

  /// Whether [subClass] reaches [superClass] via `rdfs:subClassOf*` in [g].
  bool _isShapesGraphSubClassOf(RdfSubject subClass, IriTerm superClass) =>
      _subClassesOf(superClass).contains(subClass);

  /// Discovers all shapes in [g] to a fixpoint across Core §3.1 shape
  /// discovery rules, shape-valued constraints, and filter shapes referenced
  /// inside reachable node expressions.
  void _discoverShapesFullGraphFixpoint() {
    final queue = Queue<(RdfSubject, int)>();
    final newlyAddedForExprSeed = <RdfSubject>[];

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
        _discoveredShapeDepth[s] = depth;
        queue.addLast((s, depth));
        newlyAddedForExprSeed.add(s);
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

    // (c) Subjects of Core or extension constraint parameter predicates + `sh:condition`.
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

    var firstPass = true;
    while (queue.isNotEmpty || firstPass || newlyAddedForExprSeed.isNotEmpty) {
      _drainShapeDiscoveryQueue(queue, seed);
      if (newlyAddedForExprSeed.isEmpty && !firstPass) {
        break;
      }
      final batch = List<RdfSubject>.of(newlyAddedForExprSeed);
      newlyAddedForExprSeed.clear();
      final includeFuncs = firstPass;
      firstPass = false;
      expressionDelegate.seedReferencedShapes(
        graph: g,
        newlyDiscoveredShapes: batch,
        includeCustomFunctionBodies: includeFuncs,
        customFunctionsByIri: _customFunctionsByIri,
        seedShape: seed,
        quotas: quotas,
      );
    }
  }

  /// Discovers the transitive closure of shapes reachable from [seedRoot] in
  /// [g] that are not already present in [baseIr].
  void _discoverShapesDemandFixpoint(RdfSubject seedRoot) {
    final queue = Queue<(RdfSubject, int)>();
    final newlyAddedForExprSeed = <RdfSubject>[];

    void seed(RdfSubject s, int depth) {
      if (baseIr != null && baseIr!.shapesById.containsKey(s)) {
        return;
      }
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
        _meterDemandSubject(s);
        _discoveredShapeDepth[s] = depth;
        queue.addLast((s, depth));
        newlyAddedForExprSeed.add(s);
      }
    }

    seed(seedRoot, 1);
    while (queue.isNotEmpty || newlyAddedForExprSeed.isNotEmpty) {
      _drainShapeDiscoveryQueue(queue, seed);
      if (newlyAddedForExprSeed.isEmpty) {
        break;
      }
      final batch = List<RdfSubject>.of(newlyAddedForExprSeed);
      newlyAddedForExprSeed.clear();
      expressionDelegate.seedReferencedShapes(
        graph: g,
        newlyDiscoveredShapes: batch,
        includeCustomFunctionBodies: false,
        customFunctionsByIri: _customFunctionsByIri,
        seedShape: seed,
        quotas: quotas,
      );
    }
  }

  /// Expands direct and list-valued shape-reference predicates (`sh:node`,
  /// `sh:property`, `sh:not`, `sh:and`, `sh:or`, `sh:xone`, etc.) from shapes
  /// in [queue].
  void _drainShapeDiscoveryQueue(
    Queue<(RdfSubject, int)> queue,
    void Function(RdfSubject, int) seed,
  ) {
    while (queue.isNotEmpty) {
      final (s, depth) = queue.removeFirst();

      for (final (pred, ruleId) in _kDirectShapeEdges) {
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

      for (final (pred, listRuleId, memberRuleId) in _kListShapeEdges) {
        for (final listHead in g.objectsOf(s, pred)) {
          final members = _readShaclList(
            listHead,
            ownerSubject: s,
            ownerPredicate: pred,
            listRuleId: listRuleId,
            onCellVisited: _meterDemandSubject,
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

  /// Allocates a Pass 1 [Shape] shell while validating shape classification,
  /// `sh:path`, `sh:severity`, `sh:message`, and cardinality rules on
  /// `sh:deactivated`, `sh:values`, and `sh:defaultValue` (returning raw
  /// expression terms to be compiled once all shells and custom functions exist).
  (Shape, RdfTerm?, RdfTerm?, RdfTerm?) _allocateShapeShell(RdfSubject id) {
    final isNodeInst = _isShapesGraphInstanceOf(id, Shacl.classNodeShape);
    final isPropInst = _isShapesGraphInstanceOf(id, Shacl.classPropertyShape);
    final isClassInst = _isShapesGraphInstanceOf(id, Rdfs.rdfsClass);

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

    final messages = <Literal>[];
    for (final msgObj in g.objectsOf(id, Shacl.message)) {
      messages.add(_validateMessageLiteral(msgObj, id, Shacl.message));
    }

    final deactObjs = g.objectsOf(id, Shacl.deactivated).toList();
    if (deactObjs.length > 1) {
      _illFormed(
        'Shape cannot declare more than one sh:deactivated.',
        rule: 'deactivated-maxCount',
        subject: id,
        predicate: Shacl.deactivated,
      );
    }
    final deactRaw = deactObjs.length == 1 ? deactObjs.single : null;

    if (pathValues.isEmpty) {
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
      // Placeholder shell if deactivated/values/defaultValue absent; if
      // `deactRaw != null`, `_finalizeShellExpressionSlots` replaces or
      // populates before Stage 8 links shape references!
      final shell = createNodeShapeShell(
        id: id,
        severity: severity,
        messages: messages,
        deactivated: null,
      );
      return (shell, deactRaw, null, null);
    }

    final compiledPath = _compilePropertyPath(
      pathValues.single,
      ownerSubject: id,
      ownerPredicate: Shacl.path,
      nonSubjectRuleId: 'path-node',
      onSubjectVisited: _meterDemandSubject,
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
    RdfTerm? valRaw;
    if (valObjs.length == 1) {
      if (compiledPath is! PredicatePath) {
        _illFormed(
          'sh:values requires sh:path to be a single predicate IRI.',
          rule: 'path-values-iri',
          subject: id,
          predicate: Shacl.values,
        );
      }
      valRaw = valObjs.single;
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
    RdfTerm? defRaw;
    if (defObjs.length == 1) {
      if (compiledPath is! PredicatePath) {
        _illFormed(
          'sh:defaultValue requires sh:path to be a single predicate IRI.',
          rule: 'path-values-iri',
          subject: id,
          predicate: Shacl.defaultValue,
        );
      }
      defRaw = defObjs.single;
    }

    final shell = createPropertyShapeShell(
      id: id,
      path: compiledPath,
      values: null,
      defaultValue: null,
      severity: severity,
      messages: messages,
      deactivated: null,
    );
    return (shell, deactRaw, valRaw, defRaw);
  }

  /// Records non-empty static [LocalExpressionFacts] for `res.expression` in
  /// [_exprFacts].
  void _recordExprFacts(CompiledExpressionResult res) {
    if (!identical(res.facts, LocalExpressionFacts.empty)) {
      _exprFacts[res.expression] = res.facts;
    }
  }

  /// Compiles `sh:deactivated`, `sh:values`, and `sh:defaultValue` expressions
  /// onto the identity-stable Pass-1 `_shells` once all shape shells and
  /// custom-function bodies exist.
  void _finalizeShellExpressionSlots(
    ExpressionCompilerContext exprCtx,
    Map<RdfSubject, (RdfTerm?, RdfTerm?, RdfTerm?)> pendingShellExprSlots,
  ) {
    for (final entry in pendingShellExprSlots.entries) {
      final id = entry.key;
      final (deactRaw, valRaw, defRaw) = entry.value;
      final shell = _shells[id]!;

      ShaclNodeExpression? deactExpr;
      if (deactRaw != null) {
        final res = expressionDelegate.compileExpressionSlot(
          exprCtx,
          deactRaw,
          ownerSubject: id,
          predicate: Shacl.deactivated,
          isDeactivatedSlot: true,
        );
        _recordExprFacts(res);
        deactExpr = res.expression;
      }

      ShaclNodeExpression? valExpr;
      if (valRaw != null) {
        final res = expressionDelegate.compileExpressionSlot(
          exprCtx,
          valRaw,
          ownerSubject: id,
          predicate: Shacl.values,
          isDeactivatedSlot: false,
        );
        _recordExprFacts(res);
        valExpr = res.expression;
      }

      ShaclNodeExpression? defExpr;
      if (defRaw != null) {
        final res = expressionDelegate.compileExpressionSlot(
          exprCtx,
          defRaw,
          ownerSubject: id,
          predicate: Shacl.defaultValue,
          isDeactivatedSlot: false,
        );
        _recordExprFacts(res);
        defExpr = res.expression;
      }

      sealShapeExpressions(
        shell,
        deactivated: deactExpr,
        values: valExpr,
        defaultValue: defExpr,
      );
    }
  }

  /// Precomputes disjoint sibling shape IDs (`siblingShapes(Q)`) for every
  /// discovered property shape declaring `sh:qualifiedValueShape` alongside
  /// either static `sh:qualifiedValueShapesDisjoint "true"^^xsd:boolean` or a
  /// dynamic blank-node `sh:qualifiedValueShapesDisjoint` expression (W3C SHACL
  /// 1.2 Core §6.10.8.4 & Node Expressions §8).
  Map<RdfSubject, List<RdfSubject>> _computeQualifiedSiblingIds() {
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
      final disjObj = disjObjs.single;
      final isCandidateDisjoint =
          disjObj is BlankNode || disjObj == _kTrueBooleanLiteral;
      if (qvs is! RdfSubject || !isCandidateDisjoint) {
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
                  _lookupCompiledOrShellShape(vObj) != null) {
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

  /// Rejects active out-of-profile extension predicates (`sh:sparql`,
  /// `sh:target`, and custom component parameters) on [shapeId] and warns on
  /// unknown `sh:*` predicates.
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
      if (_customComponentPredicates.contains(pred)) {
        throw ShaclUnsupportedProfileException(
          'Custom constraint component parameter ${pred.value} is not '
          'supported.',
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
  List<ShaclTarget> _compileShapeTargets(
    ExpressionCompilerContext exprCtx,
    RdfSubject shapeId,
  ) {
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

    // 3. `sh:targetNode` (Core constant or Node Expression).
    for (final obj in g.objectsOf(shapeId, Shacl.targetNode)) {
      final res = expressionDelegate.compileExpressionSlot(
        exprCtx,
        obj,
        ownerSubject: shapeId,
        predicate: Shacl.targetNode,
        isDeactivatedSlot: false,
      );
      _recordExprFacts(res);
      targets.add(NodeTarget(res.expression));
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
      final filterShape = _lookupCompiledOrShellShape(obj as RdfSubject)!;
      targets.add(WhereTarget(filterShape));
    }

    return targets;
  }

  /// Links all `sh:condition` values on [shapeId] to their compiled/shell
  /// [Shape]s.
  List<Shape> _compileShapeConditions(RdfSubject shapeId) {
    final conditions = <Shape>[];
    for (final obj in g.objectsOf(shapeId, Shacl.condition)) {
      conditions.add(_lookupCompiledOrShellShape(obj as RdfSubject)!);
    }
    return conditions;
  }

  /// Classifies a blank-node value on one of the `20` scalar Dynamic SHACL
  /// parameters, returning its compiled [ShaclNodeExpression] when dynamic or
  /// `null` to fall through to Core §6.12 static validation.
  ShaclNodeExpression? _tryCompileDynamicScalarParameter(
    ExpressionCompilerContext exprCtx,
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String coreSyntaxRuleId,
  ) {
    if (term is! BlankNode) {
      return null;
    }
    final dyn = expressionDelegate.tryCompileDynamicParameter(
      exprCtx,
      term,
      shapeId: shapeId,
      predicate: predicate,
      coreSyntaxRuleId: coreSyntaxRuleId,
    );
    if (dyn != null) {
      _recordExprFacts(dyn);
      return dyn.expression;
    }
    return null;
  }

  /// Classifies a blank-node value on one of the `8` list-accepting Dynamic
  /// SHACL parameters: constants, `rdf:nil`, and blank nodes carrying `>= 1`
  /// `rdf:first` or `rdf:rest` triple stay on Core §6.12 static compilation
  /// (`null`), while non-list blank nodes enter Dynamic SHACL classification.
  ShaclNodeExpression? _tryCompileDynamicListParameter(
    ExpressionCompilerContext exprCtx,
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String coreSyntaxRuleId,
  ) {
    if (term is! BlankNode) {
      return null;
    }
    if (g.objectsOf(term, Rdf.first).isNotEmpty ||
        g.objectsOf(term, Rdf.rest).isNotEmpty) {
      return null;
    }
    final dyn = expressionDelegate.tryCompileDynamicParameter(
      exprCtx,
      term,
      shapeId: shapeId,
      predicate: predicate,
      coreSyntaxRuleId: coreSyntaxRuleId,
    );
    if (dyn != null) {
      _recordExprFacts(dyn);
      return dyn.expression;
    }
    return null;
  }

  /// Compiles all `39` Core constraint components, W3C SHACL 1.2 Node
  /// Expressions §7 `sh:expression` and `sh:nodeByExpression`, and §8
  /// [DynamicCoreConstraint] instances declared on [id].
  List<CompiledCoreConstraint> _compileShapeConstraints(
    ExpressionCompilerContext exprCtx,
    RdfSubject id,
    Shape shell,
    Map<RdfSubject, List<RdfSubject>> siblingShapeIdsByPropShape, {
    required void Function(
      ClosedConstraintMode mode, {
      required bool isDynamicClosed,
    })
    onClosedMode,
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

    _ReifierOverrides singleReifier(IriTerm pred, RdfTerm obj) =>
        _resolveReifierOverrides(exprCtx, <Triple>[Triple(id, pred, obj)], id);

    // 1. `sh:class` (eligible list-accepting; multi-valued).
    for (final obj in g.objectsOf(id, Shacl.class_)) {
      final dynExpr = _tryCompileDynamicListParameter(
        exprCtx,
        obj,
        id,
        Shacl.class_,
        'class-nodeKind',
      );
      final ov = singleReifier(Shacl.class_, obj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.classConstraintComponent,
            spec: DynamicClassSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final classes = _parseStaticIriOrBlankNodeIriList(
          obj,
          ownerSubject: id,
          predicate: Shacl.class_,
          ruleId: 'class-nodeKind',
        );
        out.add(
          ClassCoreConstraint(
            classes: classes,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 2. `sh:datatype` (eligible list-accepting; `datatype-maxCount`).
    final dtObj = _optionalSingle(id, Shacl.datatype, 'datatype-maxCount');
    if (dtObj != null) {
      final dynExpr = _tryCompileDynamicListParameter(
        exprCtx,
        dtObj,
        id,
        Shacl.datatype,
        'datatype-nodeKind',
      );
      final ov = singleReifier(Shacl.datatype, dtObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.datatypeConstraintComponent,
            spec: DynamicDatatypeSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final datatypes = _parseStaticIriOrBlankNodeIriList(
          dtObj,
          ownerSubject: id,
          predicate: Shacl.datatype,
          ruleId: 'datatype-nodeKind',
        );
        out.add(
          DatatypeCoreConstraint(
            datatypes: datatypes,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 3. `sh:nodeKind` (eligible list-accepting; `nodeKind-maxCount`).
    final nkObj = _optionalSingle(id, Shacl.nodeKind, 'nodeKind-maxCount');
    if (nkObj != null) {
      final dynExpr = _tryCompileDynamicListParameter(
        exprCtx,
        nkObj,
        id,
        Shacl.nodeKind,
        'nodeKind-nodeKind',
      );
      final ov = singleReifier(Shacl.nodeKind, nkObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.nodeKindConstraintComponent,
            spec: DynamicNodeKindSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final atomicKinds = _parseStaticNodeKindParameter(nkObj, id);
        out.add(
          NodeKindCoreConstraint(
            allowedAtomicKinds: atomicKinds,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 4 & 5. `sh:minCount` & `sh:maxCount` (eligible scalar; PropertyShape only).
    if (isProp) {
      final minCObj = _optionalSingle(id, Shacl.minCount, 'minCount-maxCount');
      if (minCObj != null) {
        final dynExpr = _tryCompileDynamicScalarParameter(
          exprCtx,
          minCObj,
          id,
          Shacl.minCount,
          'minCount-datatype',
        );
        final ov = singleReifier(Shacl.minCount, minCObj);
        if (dynExpr != null) {
          out.add(
            DynamicCoreConstraint(
              constraintComponent: Shacl.minCountConstraintComponent,
              spec: DynamicMinCountSpec(dynExpr),
              severityOverride: ov.severity,
              messageOverrides: ov.messages,
              deactivatedOverrides: ov.deactivated,
            ),
          );
        } else {
          final v = _parseStrictInteger(
            minCObj,
            id,
            Shacl.minCount,
            'minCount-datatype',
          );
          out.add(
            MinCountCoreConstraint(
              minCount: v,
              severityOverride: ov.severity,
              messageOverrides: ov.messages,
              deactivatedOverrides: ov.deactivated,
            ),
          );
        }
      }

      final maxCObj = _optionalSingle(id, Shacl.maxCount, 'maxCount-maxCount');
      if (maxCObj != null) {
        final dynExpr = _tryCompileDynamicScalarParameter(
          exprCtx,
          maxCObj,
          id,
          Shacl.maxCount,
          'maxCount-datatype',
        );
        final ov = singleReifier(Shacl.maxCount, maxCObj);
        if (dynExpr != null) {
          out.add(
            DynamicCoreConstraint(
              constraintComponent: Shacl.maxCountConstraintComponent,
              spec: DynamicMaxCountSpec(dynExpr),
              severityOverride: ov.severity,
              messageOverrides: ov.messages,
              deactivatedOverrides: ov.deactivated,
            ),
          );
        } else {
          final v = _parseStrictInteger(
            maxCObj,
            id,
            Shacl.maxCount,
            'maxCount-datatype',
          );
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
    }

    // 6–9. Value-range constraints (`minExclusive`..`maxInclusive`; eligible scalar).
    final minExObj = _optionalSingle(
      id,
      Shacl.minExclusive,
      'minExclusive-maxCount',
    );
    if (minExObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        minExObj,
        id,
        Shacl.minExclusive,
        'minExclusive-nodeKind',
      );
      final ov = singleReifier(Shacl.minExclusive, minExObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.minExclusiveConstraintComponent,
            spec: DynamicMinExclusiveSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final lit = _requireLiteral(
          minExObj,
          id,
          Shacl.minExclusive,
          'minExclusive-nodeKind',
        );
        out.add(
          MinExclusiveCoreConstraint(
            bound: CompiledRangeBound.fromTerm(lit),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    final minInObj = _optionalSingle(
      id,
      Shacl.minInclusive,
      'minInclusive-maxCount',
    );
    if (minInObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        minInObj,
        id,
        Shacl.minInclusive,
        'minInclusive-nodeKind',
      );
      final ov = singleReifier(Shacl.minInclusive, minInObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.minInclusiveConstraintComponent,
            spec: DynamicMinInclusiveSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final lit = _requireLiteral(
          minInObj,
          id,
          Shacl.minInclusive,
          'minInclusive-nodeKind',
        );
        out.add(
          MinInclusiveCoreConstraint(
            bound: CompiledRangeBound.fromTerm(lit),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    final maxExObj = _optionalSingle(
      id,
      Shacl.maxExclusive,
      'maxExclusive-maxCount',
    );
    if (maxExObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        maxExObj,
        id,
        Shacl.maxExclusive,
        'maxExclusive-nodeKind',
      );
      final ov = singleReifier(Shacl.maxExclusive, maxExObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.maxExclusiveConstraintComponent,
            spec: DynamicMaxExclusiveSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final lit = _requireLiteral(
          maxExObj,
          id,
          Shacl.maxExclusive,
          'maxExclusive-nodeKind',
        );
        out.add(
          MaxExclusiveCoreConstraint(
            bound: CompiledRangeBound.fromTerm(lit),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    final maxInObj = _optionalSingle(
      id,
      Shacl.maxInclusive,
      'maxInclusive-maxCount',
    );
    if (maxInObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        maxInObj,
        id,
        Shacl.maxInclusive,
        'maxInclusive-nodeKind',
      );
      final ov = singleReifier(Shacl.maxInclusive, maxInObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.maxInclusiveConstraintComponent,
            spec: DynamicMaxInclusiveSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final lit = _requireLiteral(
          maxInObj,
          id,
          Shacl.maxInclusive,
          'maxInclusive-nodeKind',
        );
        out.add(
          MaxInclusiveCoreConstraint(
            bound: CompiledRangeBound.fromTerm(lit),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 10 & 11. `sh:minLength` & `sh:maxLength` (eligible scalar).
    final minLenObj = _optionalSingle(
      id,
      Shacl.minLength,
      'minLength-maxCount',
    );
    if (minLenObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        minLenObj,
        id,
        Shacl.minLength,
        'minLength-datatype',
      );
      final ov = singleReifier(Shacl.minLength, minLenObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.minLengthConstraintComponent,
            spec: DynamicMinLengthSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final v = _parseStrictInteger(
          minLenObj,
          id,
          Shacl.minLength,
          'minLength-datatype',
        );
        out.add(
          MinLengthCoreConstraint(
            minLength: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    final maxLenObj = _optionalSingle(
      id,
      Shacl.maxLength,
      'maxLength-maxCount',
    );
    if (maxLenObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        maxLenObj,
        id,
        Shacl.maxLength,
        'maxLength-datatype',
      );
      final ov = singleReifier(Shacl.maxLength, maxLenObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.maxLengthConstraintComponent,
            spec: DynamicMaxLengthSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final v = _parseStrictInteger(
          maxLenObj,
          id,
          Shacl.maxLength,
          'maxLength-datatype',
        );
        out.add(
          MaxLengthCoreConstraint(
            maxLength: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 12. `sh:pattern` + optional `sh:flags` (eligible scalar pair).
    final patObj = _optionalSingle(id, Shacl.pattern, 'multiple-parameters');
    final flagsObj = _optionalSingle(id, Shacl.flags, 'multiple-parameters');
    ShaclNodeExpression? flagsExpr;
    String? staticFlags;
    if (flagsObj != null) {
      flagsExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        flagsObj,
        id,
        Shacl.flags,
        'flags-datatype',
      );
      if (flagsExpr == null) {
        staticFlags = _parseStrictString(
          flagsObj,
          id,
          Shacl.flags,
          'flags-datatype',
        );
      }
    }
    if (patObj != null) {
      final patExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        patObj,
        id,
        Shacl.pattern,
        'pattern-datatype',
      );
      String? staticPattern;
      if (patExpr == null) {
        staticPattern = _parseStrictString(
          patObj,
          id,
          Shacl.pattern,
          'pattern-datatype',
        );
      }
      final triples = <Triple>[
        Triple(id, Shacl.pattern, patObj),
        if (flagsObj != null) Triple(id, Shacl.flags, flagsObj),
      ];
      final ov = _resolveReifierOverrides(exprCtx, triples, id);
      if (patExpr != null || flagsExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.patternConstraintComponent,
            spec: DynamicPatternSpec(
              patternExpr: patExpr,
              staticPattern: staticPattern,
              flagsExpr: flagsExpr,
              staticFlags: staticFlags,
            ),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final compiledRx = CompiledXPathRegex.compile(
          staticPattern!,
          flags: staticFlags ?? '',
          quotas: quotas,
          subject: id,
          predicate: Shacl.pattern.iri,
        );
        out.add(
          PatternCoreConstraint(
            regex: compiledRx,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    } else if (flagsObj != null) {
      _warnIncomplete(id, Shacl.flags, 'sh:flags ignored without sh:pattern.');
    }

    // 13. `sh:singleLine` (eligible scalar).
    final slObj = _optionalSingle(id, Shacl.singleLine, 'singleLine-maxCount');
    if (slObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        slObj,
        id,
        Shacl.singleLine,
        'singleLine-datatype',
      );
      final ov = singleReifier(Shacl.singleLine, slObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.singleLineConstraintComponent,
            spec: DynamicSingleLineSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final v = _parseStrictBoolean(
          slObj,
          id,
          Shacl.singleLine,
          'singleLine-datatype',
        );
        out.add(
          SingleLineCoreConstraint(
            singleLine: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 14. `sh:languageIn` (eligible list-accepting).
    final langInObj = _optionalSingle(
      id,
      Shacl.languageIn,
      'languageIn-maxCount',
    );
    if (langInObj != null) {
      final dynExpr = _tryCompileDynamicListParameter(
        exprCtx,
        langInObj,
        id,
        Shacl.languageIn,
        'languageIn-node',
      );
      final ov = singleReifier(Shacl.languageIn, langInObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.languageInConstraintComponent,
            spec: DynamicLanguageInSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final members = _readShaclList(
          langInObj,
          ownerSubject: id,
          ownerPredicate: Shacl.languageIn,
          listRuleId: 'languageIn-node',
          onCellVisited: _meterDemandSubject,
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
        out.add(
          LanguageInCoreConstraint(
            ranges: ranges,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 15. `sh:uniqueLang` (eligible scalar; PropertyShape only).
    if (isProp) {
      final ulObj = _optionalSingle(
        id,
        Shacl.uniqueLang,
        'uniqueLang-maxCount',
      );
      if (ulObj != null) {
        final dynExpr = _tryCompileDynamicScalarParameter(
          exprCtx,
          ulObj,
          id,
          Shacl.uniqueLang,
          'uniqueLang-datatype',
        );
        final ov = singleReifier(Shacl.uniqueLang, ulObj);
        if (dynExpr != null) {
          out.add(
            DynamicCoreConstraint(
              constraintComponent: Shacl.uniqueLangConstraintComponent,
              spec: DynamicUniqueLangSpec(dynExpr),
              severityOverride: ov.severity,
              messageOverrides: ov.messages,
              deactivatedOverrides: ov.deactivated,
            ),
          );
        } else {
          final v = _parseStrictBoolean(
            ulObj,
            id,
            Shacl.uniqueLang,
            'uniqueLang-datatype',
          );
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
    }

    // 16. `sh:memberShape` (excluded shape-taking).
    for (final msObj in g.objectsOf(id, Shacl.memberShape)) {
      final targetShape = _lookupCompiledOrShellShape(msObj as RdfSubject)!;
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

    // 17–19. `minListLength`, `maxListLength`, `uniqueMembers` (eligible scalar).
    final minListObj = _optionalSingle(
      id,
      Shacl.minListLength,
      'minListLength-maxCount',
    );
    if (minListObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        minListObj,
        id,
        Shacl.minListLength,
        'minListLength-datatype',
      );
      final ov = singleReifier(Shacl.minListLength, minListObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.minListLengthConstraintComponent,
            spec: DynamicMinListLengthSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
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
        out.add(
          MinListLengthCoreConstraint(
            minListLength: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    final maxListObj = _optionalSingle(
      id,
      Shacl.maxListLength,
      'maxListLength-maxCount',
    );
    if (maxListObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        maxListObj,
        id,
        Shacl.maxListLength,
        'maxListLength-datatype',
      );
      final ov = singleReifier(Shacl.maxListLength, maxListObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.maxListLengthConstraintComponent,
            spec: DynamicMaxListLengthSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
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
        out.add(
          MaxListLengthCoreConstraint(
            maxListLength: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    final umObj = _optionalSingle(
      id,
      Shacl.uniqueMembers,
      'uniqueMembers-maxCount',
    );
    if (umObj != null) {
      final dynExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        umObj,
        id,
        Shacl.uniqueMembers,
        'uniqueMembers-datatype',
      );
      final ov = singleReifier(Shacl.uniqueMembers, umObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.uniqueMembersConstraintComponent,
            spec: DynamicUniqueMembersSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final v = _parseStrictBoolean(
          umObj,
          id,
          Shacl.uniqueMembers,
          'uniqueMembers-datatype',
        );
        out.add(
          UniqueMembersCoreConstraint(
            uniqueMembers: v,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 20–24. Property-pair constraints (`equals`, `disjoint`, `subsetOf`, `lessThan`, `lessThanOrEquals`; excluded path-taking).
    for (final eqObj in g.objectsOf(id, Shacl.equals)) {
      final p = _compilePropertyPath(
        eqObj,
        ownerSubject: id,
        ownerPredicate: Shacl.equals,
        nonSubjectRuleId: 'equals-nodeKind',
        onSubjectVisited: _meterDemandSubject,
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
        onSubjectVisited: _meterDemandSubject,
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
        onSubjectVisited: _meterDemandSubject,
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
          onSubjectVisited: _meterDemandSubject,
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
          onSubjectVisited: _meterDemandSubject,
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

    // 25–28. Logical constraints (`not`, `and`, `or`, `xone`; excluded shape-taking).
    for (final notObj in g.objectsOf(id, Shacl.not)) {
      final ov = singleReifier(Shacl.not, notObj);
      out.add(
        NotCoreConstraint(
          shape: _lookupCompiledOrShellShape(notObj as RdfSubject)!,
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
        onCellVisited: _meterDemandSubject,
      );
      final shapes = <Shape>[
        for (final m in members) _lookupCompiledOrShellShape(m as RdfSubject)!,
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
        onCellVisited: _meterDemandSubject,
      );
      final shapes = <Shape>[
        for (final m in members) _lookupCompiledOrShellShape(m as RdfSubject)!,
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
        onCellVisited: _meterDemandSubject,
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
        for (final m in members) _lookupCompiledOrShellShape(m as RdfSubject)!,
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

    // 29–31. Shape-based (`node`, `property`, `someValue`; excluded shape-taking).
    for (final nodeObj in g.objectsOf(id, Shacl.node)) {
      final targetShape = _lookupCompiledOrShellShape(nodeObj as RdfSubject)!;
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
      final targetShape = _lookupCompiledOrShellShape(propObj as RdfSubject)!;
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
          shape: _lookupCompiledOrShellShape(svObj as RdfSubject)!,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 32 & 33. `sh:qualifiedValueShape` (excluded shape-taking) +
    // `sh:qualifiedMinCount` / `sh:qualifiedMaxCount` /
    // `sh:qualifiedValueShapesDisjoint` (eligible scalar).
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

    ShaclNodeExpression? qMinExpr;
    BigInt? staticQMin;
    if (qMinObj != null) {
      qMinExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        qMinObj,
        id,
        Shacl.qualifiedMinCount,
        'qualifiedMinCount-datatype',
      );
      if (qMinExpr == null) {
        staticQMin = _parseStrictInteger(
          qMinObj,
          id,
          Shacl.qualifiedMinCount,
          'qualifiedMinCount-datatype',
        );
      }
    }

    ShaclNodeExpression? qMaxExpr;
    BigInt? staticQMax;
    if (qMaxObj != null) {
      qMaxExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        qMaxObj,
        id,
        Shacl.qualifiedMaxCount,
        'qualifiedMaxCount-datatype',
      );
      if (qMaxExpr == null) {
        staticQMax = _parseStrictInteger(
          qMaxObj,
          id,
          Shacl.qualifiedMaxCount,
          'qualifiedMaxCount-datatype',
        );
      }
    }

    ShaclNodeExpression? qDisjExpr;
    var staticQDisj = false;
    if (qDisjObj != null) {
      qDisjExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        qDisjObj,
        id,
        Shacl.qualifiedValueShapesDisjoint,
        'qualifiedValueShapesDisjoint-datatype',
      );
      if (qDisjExpr == null) {
        staticQDisj = _parseStrictBoolean(
          qDisjObj,
          id,
          Shacl.qualifiedValueShapesDisjoint,
          'qualifiedValueShapesDisjoint-datatype',
        );
      }
    }

    if (qvsObj != null) {
      final qShape = _lookupCompiledOrShellShape(qvsObj as RdfSubject)!;
      final siblingIds = (qDisjExpr != null || staticQDisj)
          ? (siblingShapeIdsByPropShape[id] ?? const <RdfSubject>[])
          : const <RdfSubject>[];
      final siblings = <Shape>[
        for (final sibId in siblingIds) _lookupCompiledOrShellShape(sibId)!,
      ];

      if (qMinObj == null && qMaxObj == null) {
        _warnIncomplete(
          id,
          Shacl.qualifiedValueShape,
          'sh:qualifiedValueShape ignored without sh:qualifiedMinCount or '
          'sh:qualifiedMaxCount.',
        );
      }
      if (qMinObj != null) {
        final tMin = <Triple>[
          Triple(id, Shacl.qualifiedValueShape, qvsObj),
          Triple(id, Shacl.qualifiedMinCount, qMinObj),
          if (qDisjObj != null)
            Triple(id, Shacl.qualifiedValueShapesDisjoint, qDisjObj),
        ];
        final ov = _resolveReifierOverrides(exprCtx, tMin, id);
        if (qMinExpr != null || qDisjExpr != null) {
          out.add(
            DynamicCoreConstraint(
              constraintComponent: Shacl.qualifiedMinCountConstraintComponent,
              spec: DynamicQualifiedMinCountSpec(
                valueShape: qShape,
                minCountExpr: qMinExpr,
                staticMinCount: staticQMin,
                disjointExpr: qDisjExpr,
                staticDisjoint: staticQDisj,
                siblingShapes: siblings,
              ),
              severityOverride: ov.severity,
              messageOverrides: ov.messages,
              deactivatedOverrides: ov.deactivated,
            ),
          );
        } else {
          out.add(
            QualifiedMinCountCoreConstraint(
              valueShape: qShape,
              minCount: staticQMin!,
              disjoint: staticQDisj,
              siblingShapes: siblings,
              severityOverride: ov.severity,
              messageOverrides: ov.messages,
              deactivatedOverrides: ov.deactivated,
            ),
          );
        }
      }
      if (qMaxObj != null) {
        final tMax = <Triple>[
          Triple(id, Shacl.qualifiedValueShape, qvsObj),
          Triple(id, Shacl.qualifiedMaxCount, qMaxObj),
          if (qDisjObj != null)
            Triple(id, Shacl.qualifiedValueShapesDisjoint, qDisjObj),
        ];
        final ov = _resolveReifierOverrides(exprCtx, tMax, id);
        if (qMaxExpr != null || qDisjExpr != null) {
          out.add(
            DynamicCoreConstraint(
              constraintComponent: Shacl.qualifiedMaxCountConstraintComponent,
              spec: DynamicQualifiedMaxCountSpec(
                valueShape: qShape,
                maxCountExpr: qMaxExpr,
                staticMaxCount: staticQMax,
                disjointExpr: qDisjExpr,
                staticDisjoint: staticQDisj,
                siblingShapes: siblings,
              ),
              severityOverride: ov.severity,
              messageOverrides: ov.messages,
              deactivatedOverrides: ov.deactivated,
            ),
          );
        } else {
          out.add(
            QualifiedMaxCountCoreConstraint(
              valueShape: qShape,
              maxCount: staticQMax!,
              disjoint: staticQDisj,
              siblingShapes: siblings,
              severityOverride: ov.severity,
              messageOverrides: ov.messages,
              deactivatedOverrides: ov.deactivated,
            ),
          );
        }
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

    // 34. `sh:reifierShape` (excluded shape-taking) + optional
    // `sh:reificationRequired` (eligible scalar).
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
    ShaclNodeExpression? reifReqExpr;
    var staticReifReq = false;
    if (reifReqObj != null) {
      reifReqExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        reifReqObj,
        id,
        Shacl.reificationRequired,
        'reificationRequired-datatype',
      );
      if (reifReqExpr == null) {
        staticReifReq = _parseStrictBoolean(
          reifReqObj,
          id,
          Shacl.reificationRequired,
          'reificationRequired-datatype',
        );
      }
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
      final targetShape = _lookupCompiledOrShellShape(
        reifShapeObj as RdfSubject,
      )!;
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
      final ov = _resolveReifierOverrides(exprCtx, triples, id);
      if (reifReqExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.reifierShapeConstraintComponent,
            spec: DynamicReifierShapeSpec(
              reifierShape: targetShape,
              reificationRequiredExpr: reifReqExpr,
            ),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        out.add(
          ReifierShapeCoreConstraint(
            reifierShape: targetShape,
            reificationRequired: staticReifReq,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    } else if (reifReqObj != null) {
      _warnIncomplete(
        id,
        Shacl.reificationRequired,
        'sh:reificationRequired ignored without sh:reifierShape.',
      );
    }

    // 35. `sh:closed` (eligible scalar) + optional `sh:ignoredProperties`
    // (eligible list-accepting).
    final closedObj = _optionalSingle(id, Shacl.closed, 'multiple-parameters');
    final ignObj = _optionalSingle(
      id,
      Shacl.ignoredProperties,
      'multiple-parameters',
    );
    ShaclNodeExpression? ignExpr;
    final staticIgnoredSet = <IriTerm>{};
    if (ignObj != null) {
      ignExpr = _tryCompileDynamicListParameter(
        exprCtx,
        ignObj,
        id,
        Shacl.ignoredProperties,
        'ignoredProperties-node',
      );
      if (ignExpr == null) {
        final members = _readShaclList(
          ignObj,
          ownerSubject: id,
          ownerPredicate: Shacl.ignoredProperties,
          listRuleId: 'ignoredProperties-node',
          onCellVisited: _meterDemandSubject,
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
          staticIgnoredSet.add(m);
        }
      }
    }
    if (closedObj != null) {
      final closedExpr = _tryCompileDynamicScalarParameter(
        exprCtx,
        closedObj,
        id,
        Shacl.closed,
        'closed-datatype',
      );
      ClosedConstraintMode? staticMode;
      if (closedExpr == null) {
        if (closedObj == Shacl.byTypes) {
          staticMode = ClosedConstraintMode.byTypes;
        } else {
          final b = _parseStrictBoolean(
            closedObj,
            id,
            Shacl.closed,
            'closed-datatype',
          );
          staticMode = b
              ? ClosedConstraintMode.direct
              : ClosedConstraintMode.disabled;
        }
      }
      onClosedMode(
        staticMode ?? ClosedConstraintMode.disabled,
        isDynamicClosed: closedExpr != null,
      );
      final triples = <Triple>[
        Triple(id, Shacl.closed, closedObj),
        if (ignObj != null) Triple(id, Shacl.ignoredProperties, ignObj),
      ];
      final ov = _resolveReifierOverrides(exprCtx, triples, id);
      if (closedExpr != null || ignExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.closedConstraintComponent,
            spec: DynamicClosedSpec(
              closedExpr: closedExpr,
              staticMode: staticMode,
              ignoredPropertiesExpr: ignExpr,
              staticIgnoredProperties: staticIgnoredSet,
            ),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        out.add(
          ClosedCoreConstraint(
            mode: staticMode!,
            ignoredProperties: staticIgnoredSet,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    } else if (ignObj != null) {
      _warnIncomplete(
        id,
        Shacl.ignoredProperties,
        'sh:ignoredProperties ignored without sh:closed.',
      );
    }

    // 36. `sh:hasValue` (excluded arbitrary-term; emits warning when blank-node
    // object carries expression predicates).
    for (final hvObj in g.objectsOf(id, Shacl.hasValue)) {
      if (hvObj is BlankNode && onWarning != null) {
        var hasExprTriples = false;
        for (final t in g.match(subject: hvObj)) {
          if (isNodeExpressionPredicate(
                t.predicate,
                _customExpressionPredicates,
              ) ||
              t.predicate == Shacl.select ||
              t.predicate == Shacl.sparqlExpr ||
              (t.predicate == Rdf.type &&
                  (t.object == Shacl.selectExpression ||
                      t.object == Shacl.sparqlExprExpression))) {
            hasExprTriples = true;
            break;
          }
        }
        if (hasExprTriples) {
          onWarning!(
            ShaclWarning(
              code: ShaclWarningCode.ignoredDynamicHasValueBlankNode,
              message:
                  'sh:hasValue treats blank-node objects as static RDF terms '
                  'rather than Dynamic SHACL node expressions.',
              subject: id,
              predicate: Shacl.hasValue.iri,
            ),
          );
        }
      }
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

    // 37. `sh:in` (eligible list-accepting; `in-node`, `in-maxCount`).
    final inObj = _optionalSingle(id, Shacl.in_, 'in-maxCount');
    if (inObj != null) {
      final dynExpr = _tryCompileDynamicListParameter(
        exprCtx,
        inObj,
        id,
        Shacl.in_,
        'in-node',
      );
      final ov = singleReifier(Shacl.in_, inObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.inConstraintComponent,
            spec: DynamicInSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final members = _readShaclList(
          inObj,
          ownerSubject: id,
          ownerPredicate: Shacl.in_,
          listRuleId: 'in-node',
          onCellVisited: _meterDemandSubject,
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
        out.add(
          InCoreConstraint(
            allowedValues: members.toSet(),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 38. `sh:rootClass` (eligible list-accepting; multi-valued).
    for (final rcObj in g.objectsOf(id, Shacl.rootClass)) {
      final dynExpr = _tryCompileDynamicListParameter(
        exprCtx,
        rcObj,
        id,
        Shacl.rootClass,
        'rootClass-nodeKind',
      );
      final ov = singleReifier(Shacl.rootClass, rcObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.rootClassConstraintComponent,
            spec: DynamicRootClassSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        final classes = _parseStaticIriOrBlankNodeIriList(
          rcObj,
          ownerSubject: id,
          predicate: Shacl.rootClass,
          ruleId: 'rootClass-nodeKind',
        );
        out.add(
          RootClassCoreConstraint(
            rootClasses: classes,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 39. `sh:uniqueValuesFor` (eligible list-accepting; `uniqueValuesFor-node`).
    for (final uvObj in g.objectsOf(id, Shacl.uniqueValuesFor)) {
      final dynExpr = _tryCompileDynamicListParameter(
        exprCtx,
        uvObj,
        id,
        Shacl.uniqueValuesFor,
        'uniqueValuesFor-node',
      );
      final ov = singleReifier(Shacl.uniqueValuesFor, uvObj);
      if (dynExpr != null) {
        out.add(
          DynamicCoreConstraint(
            constraintComponent: Shacl.uniqueValuesForConstraintComponent,
            spec: DynamicUniqueValuesForSpec(dynExpr),
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      } else {
        List<IriTerm> props;
        if (uvObj == Rdf.nil || uvObj is BlankNode) {
          final members = _readShaclList(
            uvObj,
            ownerSubject: id,
            ownerPredicate: Shacl.uniqueValuesFor,
            listRuleId: 'uniqueValuesFor-node',
            onCellVisited: _meterDemandSubject,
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
        out.add(
          UniqueValuesForCoreConstraint(
            properties: props,
            severityOverride: ov.severity,
            messageOverrides: ov.messages,
            deactivatedOverrides: ov.deactivated,
          ),
        );
      }
    }

    // 40. Section 7.1 `sh:expression` (`expression-scope`).
    for (final exprObj in g.objectsOf(id, Shacl.expression)) {
      final compiled = expressionDelegate.compileExpressionConstraint(
        exprCtx,
        exprObj,
        shapeId: id,
      );
      if (!identical(compiled.facts, LocalExpressionFacts.empty)) {
        _exprFacts[compiled.expression] = compiled.facts;
      }
      final ov = singleReifier(Shacl.expression, exprObj);
      out.add(
        ExpressionCoreConstraint(
          expression: compiled.expression,
          sourceConstraint: compiled.sourceConstraint,
          severityOverride: ov.severity,
          messageOverrides: ov.messages,
          deactivatedOverrides: ov.deactivated,
        ),
      );
    }

    // 41. Section 7.2 `sh:nodeByExpression` (`nodeByExpression-scope`).
    for (final nbeObj in g.objectsOf(id, Shacl.nodeByExpression)) {
      final compiled = expressionDelegate.compileNodeByExpressionConstraint(
        exprCtx,
        nbeObj,
        shapeId: id,
      );
      _recordExprFacts(compiled);
      final ov = singleReifier(Shacl.nodeByExpression, nbeObj);
      out.add(
        NodeByExpressionCoreConstraint(
          expression: compiled.expression,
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
  _ReifierOverrides _resolveReifierOverrides(
    ExpressionCompilerContext exprCtx,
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
        _meterDemandSubject(reifier);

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
          final res = expressionDelegate.compileExpressionSlot(
            exprCtx,
            deactVals.single,
            ownerSubject: reifier,
            predicate: Shacl.deactivated,
            isDeactivatedSlot: true,
          );
          _recordExprFacts(res);
          deactivatedList.add(res.expression);
        }
      }
    }

    return _ReifierOverrides(
      severity: constraintSeverity,
      messages: messages,
      deactivated: deactivatedList,
    );
  }

  /// Indexes derived/default `PropertyShape` bindings (`sh:path` is
  /// [PredicatePath] and `values != null || defaultValue != null`) paired with
  /// direct `(parentShape, PropertyCoreConstraint)` links.
  Map<IriTerm, List<DerivedPropertyBinding>> _indexDerivedPropertyBindings() {
    final parentLinksByPropId = <RdfSubject, List<DerivedParentShapeLink>>{};
    for (final s in _shells.values) {
      for (final rawC in s.constraints) {
        if (rawC is PropertyCoreConstraint) {
          final childP = rawC.shape;
          if (childP.path is PredicatePath &&
              (childP.values != null || childP.defaultValue != null)) {
            (parentLinksByPropId[childP.id] ??= <DerivedParentShapeLink>[]).add(
              DerivedParentShapeLink(parentShape: s, propertyConstraint: rawC),
            );
          }
        }
      }
    }

    final byPred = <IriTerm, List<DerivedPropertyBinding>>{};
    for (final s in _shells.values) {
      if (s is PropertyShape) {
        final path = s.path;
        if (path is PredicatePath &&
            (s.values != null || s.defaultValue != null)) {
          (byPred[path.predicate] ??= <DerivedPropertyBinding>[]).add(
            DerivedPropertyBinding(
              propertyShape: s,
              parentLinks:
                  parentLinksByPropId[s.id] ?? const <DerivedParentShapeLink>[],
            ),
          );
        }
      }
    }

    if (byPred.isEmpty) {
      return const <IriTerm, List<DerivedPropertyBinding>>{};
    }
    return <IriTerm, List<DerivedPropertyBinding>>{
      for (final e in byPred.entries)
        e.key: List<DerivedPropertyBinding>.unmodifiable(e.value),
    };
  }

  /// Extracts direct `(shapeId, sh:property, ?ps) + (?ps, sh:path, ?predIri)`
  /// predicate IRIs from raw triples in [g] for `sh:closed true` or dynamic
  /// `sh:closed`.
  Set<IriTerm> _extractRawDirectPropertyIris(RdfSubject shapeId) {
    final allowed = <IriTerm>{};
    for (final ps in g.objectsOf(shapeId, Shacl.property)) {
      if (ps is RdfSubject) {
        _meterDemandSubject(ps);
        for (final p in g.objectsOf(ps, Shacl.path)) {
          if (p is IriTerm) {
            allowed.add(p);
          }
        }
      }
    }
    return allowed.isEmpty
        ? const <IriTerm>{}
        : Set<IriTerm>.unmodifiable(allowed);
  }

  /// Pre-extracts `collectProperties(T)` allowed predicate sets per candidate
  /// class or node shape `T` in [g] for `sh:closed sh:ByTypes` (W3C SHACL 1.2
  /// Core §6.10.9.1) without retaining [g].
  Map<RdfTerm, Set<IriTerm>> _extractBoundedByTypesAllowedProperties({
    required bool usesByTypesClosed,
  }) {
    if ((expressionDelegate.isCoreOnly && !usesByTypesClosed) ||
        g.match(predicate: Shacl.property).isEmpty) {
      return const <RdfTerm, Set<IriTerm>>{};
    }

    final targetClassShapes = <RdfTerm, Set<RdfSubject>>{};
    for (final t in g.match(predicate: Shacl.targetClass)) {
      (targetClassShapes[t.object] ??= <RdfSubject>{}).add(t.subject);
    }

    final candidates = <RdfSubject>{
      ..._discoveredShapeIds,
      ...targetClassShapes.keys.whereType<RdfSubject>(),
    };
    for (final e in _superClasses.entries) {
      final k = e.key;
      if (k is RdfSubject) {
        candidates.add(k);
      }
      for (final sup in e.value) {
        if (sup is RdfSubject) {
          candidates.add(sup);
        }
      }
    }

    final finalized = <RdfSubject, Set<IriTerm>>{};
    for (final start in candidates) {
      if (finalized.containsKey(start)) {
        continue;
      }
      final collected = <IriTerm>{};
      final visited = <RdfSubject>{start};
      final stack = <RdfSubject>[start];

      void enqueueOrMerge(RdfSubject neighbor) {
        final done = finalized[neighbor];
        if (done != null) {
          collected.addAll(done);
        } else if (visited.add(neighbor)) {
          stack.add(neighbor);
        }
      }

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
              if (sup is RdfSubject) {
                enqueueOrMerge(sup);
              }
            }
          }
          final targeting = targetClassShapes[s];
          if (targeting != null) {
            for (final ts in targeting) {
              enqueueOrMerge(ts);
            }
          }
        }
        // (3) When `s` is a SHACL instance of `sh:NodeShape` (incl. `sh:ShapeClass`):
        // walk `(s, sh:node, ?ns)`.
        if (_isShapesGraphInstanceOf(s, Shacl.classNodeShape)) {
          for (final ns in g.objectsOf(s, Shacl.node)) {
            if (ns is RdfSubject) {
              enqueueOrMerge(ns);
            }
          }
        }
      }

      finalized[start] = collected.isEmpty
          ? const <IriTerm>{}
          : Set<IriTerm>.unmodifiable(collected);
    }

    final memo = <RdfTerm, Set<IriTerm>>{};
    for (final e in finalized.entries) {
      if (e.value.isNotEmpty) {
        memo[e.key] = e.value;
      }
    }
    return memo;
  }

  /// Precomputes transitive `rdfs:subClassOf+` ancestor shapes for every
  /// discovered shape that is simultaneously a SHACL instance of `sh:NodeShape`
  /// and `rdfs:Class` (Core §3.1.7 `sh:condition` inheritance).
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
            final supShape = _lookupCompiledOrShellShape(sup);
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

  /// Stage 11: Enforces [ShaclQuotas.maxCompileDepth] on acyclic shape
  /// dependency chains via forward and reverse Kahn peelings, then computes
  /// post-cycle fallibility (`Shape.mayProduceFailure`,
  /// `CompiledCoreConstraint.mayFail`) and two-pass determinism
  /// (`Shape.isDeterministic`, `Shape.targetsAreDeterministic`) across the
  /// unified `(conforms(S), targets(S), derived(S), deact(S), constraint(C))`
  /// dependency graph.
  void _runStage11DepthAndEffectAnalysis({
    required Map<RdfSubject, List<Shape>> expandedConditionAncestors,
    required Map<IriTerm, List<DerivedPropertyBinding>>
    derivedBindingsByPredicate,
  }) {
    if (_shells.isEmpty) {
      return;
    }

    // ------------------------------------------------------------------------
    // Step 11a: 1-node-per-shape Kahn forward (`sources`) & reverse (`sinks`)
    // depth peelings enforcing `quotas.maxCompileDepth`.
    // ------------------------------------------------------------------------
    final outShapeEdges = <RdfSubject, Set<RdfSubject>>{};
    final revShapeEdges = <RdfSubject, Set<RdfSubject>>{};

    void addShapeDepthDep(RdfSubject from, Shape to) {
      final toId = to.id;
      if (toId != from && _shells.containsKey(toId)) {
        (outShapeEdges[from] ??= <RdfSubject>{}).add(toId);
      }
    }

    void addExprDepthDeps(RdfSubject from, ShaclNodeExpression expr) {
      final facts = _exprFacts[expr];
      if (facts == null) {
        return;
      }
      for (final ref in facts.referencedShapes) {
        addShapeDepthDep(from, ref);
      }
      for (final pred in facts.derivedPredicates) {
        final bindings = derivedBindingsByPredicate[pred];
        if (bindings != null) {
          for (final b in bindings) {
            addShapeDepthDep(from, b.propertyShape);
          }
        }
      }
    }

    for (final s in _shells.values) {
      outShapeEdges[s.id] = <RdfSubject>{};
      if (s.deactivated != null) {
        addExprDepthDeps(s.id, s.deactivated!);
      }
      if (s is PropertyShape) {
        if (s.values != null) {
          addExprDepthDeps(s.id, s.values!);
        }
        if (s.defaultValue != null) {
          addExprDepthDeps(s.id, s.defaultValue!);
        }
      }
      for (final t in s.targets) {
        if (t is WhereTarget) {
          addShapeDepthDep(s.id, t.shape);
        } else if (t is NodeTarget) {
          addExprDepthDeps(s.id, t.expression);
        }
      }
      for (final c in s.conditions) {
        addShapeDepthDep(s.id, c);
        final extra = expandedConditionAncestors[c.id];
        if (extra != null) {
          for (final anc in extra) {
            addShapeDepthDep(s.id, anc);
          }
        }
      }
      for (final rawC in s.constraints) {
        final c = rawC as CompiledCoreConstraint;
        for (final ov in c.deactivatedOverrides) {
          addExprDepthDeps(s.id, ov);
        }
        switch (c) {
          case MemberShapeCoreConstraint(:final memberShape):
            addShapeDepthDep(s.id, memberShape);
          case NotCoreConstraint(:final shape):
          case SomeValueCoreConstraint(:final shape):
            addShapeDepthDep(s.id, shape);
          case NodeCoreConstraint(:final shape):
            addShapeDepthDep(s.id, shape);
          case PropertyCoreConstraint(:final shape):
            addShapeDepthDep(s.id, shape);
          case AndCoreConstraint(:final shapes):
          case OrCoreConstraint(:final shapes):
          case XoneCoreConstraint(:final shapes):
            for (final m in shapes) {
              addShapeDepthDep(s.id, m);
            }
          case QualifiedMinCountCoreConstraint(
            :final valueShape,
            :final siblingShapes,
          ):
          case QualifiedMaxCountCoreConstraint(
            :final valueShape,
            :final siblingShapes,
          ):
            addShapeDepthDep(s.id, valueShape);
            for (final sib in siblingShapes) {
              addShapeDepthDep(s.id, sib);
            }
          case ReifierShapeCoreConstraint(:final reifierShape):
            addShapeDepthDep(s.id, reifierShape);
          case ExpressionCoreConstraint(:final expression):
          case NodeByExpressionCoreConstraint(:final expression):
            addExprDepthDeps(s.id, expression);
          case DynamicCoreConstraint(:final spec):
            for (final expr in _expressionsOfDynamicSpec(spec)) {
              addExprDepthDeps(s.id, expr);
            }
            switch (spec) {
              case DynamicQualifiedMinCountSpec(
                :final valueShape,
                :final siblingShapes,
              ):
              case DynamicQualifiedMaxCountSpec(
                :final valueShape,
                :final siblingShapes,
              ):
                addShapeDepthDep(s.id, valueShape);
                for (final sib in siblingShapes) {
                  addShapeDepthDep(s.id, sib);
                }
              case DynamicReifierShapeSpec(:final reifierShape):
                addShapeDepthDep(s.id, reifierShape);
              default:
                break;
            }
          default:
            break;
        }
      }
      for (final dep in outShapeEdges[s.id]!) {
        (revShapeEdges[dep] ??= <RdfSubject>{}).add(s.id);
      }
    }

    final remainingInDeg = <RdfSubject, int>{
      for (final id in _shells.keys) id: (revShapeEdges[id]?.length ?? 0),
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
      final children = outShapeEdges[u];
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
      for (final e in outShapeEdges.entries) e.key: e.value.length,
    };
    final sinkDepth = <RdfSubject, int>{};
    final sinks = Queue<RdfSubject>();
    for (final e in remainingOutDeg.entries) {
      if (e.value == 0) {
        sinkDepth[e.key] = 1;
        sinks.addLast(e.key);
      }
    }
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
      final parents = revShapeEdges[v];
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

    // ------------------------------------------------------------------------
    // Step 11b: Unified `(conforms(S), targets(S), derived(S), deact(S),
    // constraint(C))` post-peeling effect graph.
    // ------------------------------------------------------------------------
    final allShapes = <Shape>[];
    final shapeIndexById = <RdfSubject, int>{};
    final localConstraints = <CompiledCoreConstraint>[];

    int ensureShapeIndex(Shape s) {
      final existing = shapeIndexById[s.id];
      if (existing != null) {
        return existing;
      }
      final idx = allShapes.length;
      allShapes.add(s);
      shapeIndexById[s.id] = idx;
      return idx;
    }

    for (final s in _shells.values) {
      ensureShapeIndex(s);
      for (final rawC in s.constraints) {
        localConstraints.add(rawC as CompiledCoreConstraint);
      }
    }
    final localShapeCount = allShapes.length;

    // Pre-register any external `baseIr` shapes referenced by local shapes,
    // expressions, or derived-property bindings so node indices remain dense.
    void registerExprShapes(ShaclNodeExpression expr) {
      final facts = _exprFacts[expr];
      if (facts == null) {
        return;
      }
      for (final ref in facts.referencedShapes) {
        ensureShapeIndex(ref);
      }
      for (final pred in facts.derivedPredicates) {
        final bindings = derivedBindingsByPredicate[pred];
        if (bindings != null) {
          for (final b in bindings) {
            ensureShapeIndex(b.propertyShape);
            for (final link in b.parentLinks) {
              ensureShapeIndex(link.parentShape);
            }
          }
        }
      }
    }

    for (var i = 0; i < localShapeCount; i++) {
      final s = allShapes[i];
      if (s.deactivated != null) {
        registerExprShapes(s.deactivated!);
      }
      if (s is PropertyShape) {
        if (s.values != null) {
          registerExprShapes(s.values!);
        }
        if (s.defaultValue != null) {
          registerExprShapes(s.defaultValue!);
        }
      }
      for (final t in s.targets) {
        if (t is WhereTarget) {
          ensureShapeIndex(t.shape);
        } else if (t is NodeTarget) {
          registerExprShapes(t.expression);
        }
      }
      for (final c in s.conditions) {
        ensureShapeIndex(c);
        final extra = expandedConditionAncestors[c.id];
        if (extra != null) {
          for (final anc in extra) {
            ensureShapeIndex(anc);
          }
        }
      }
      for (final rawC in s.constraints) {
        final c = rawC as CompiledCoreConstraint;
        for (final ov in c.deactivatedOverrides) {
          registerExprShapes(ov);
        }
        switch (c) {
          case MemberShapeCoreConstraint(:final memberShape):
            ensureShapeIndex(memberShape);
          case NotCoreConstraint(:final shape):
          case SomeValueCoreConstraint(:final shape):
            ensureShapeIndex(shape);
          case NodeCoreConstraint(:final shape):
            ensureShapeIndex(shape);
          case PropertyCoreConstraint(:final shape):
            ensureShapeIndex(shape);
          case AndCoreConstraint(:final shapes):
          case OrCoreConstraint(:final shapes):
          case XoneCoreConstraint(:final shapes):
            for (final m in shapes) {
              ensureShapeIndex(m);
            }
          case QualifiedMinCountCoreConstraint(
            :final valueShape,
            :final siblingShapes,
          ):
          case QualifiedMaxCountCoreConstraint(
            :final valueShape,
            :final siblingShapes,
          ):
            ensureShapeIndex(valueShape);
            for (final sib in siblingShapes) {
              ensureShapeIndex(sib);
            }
          case ReifierShapeCoreConstraint(:final reifierShape):
            ensureShapeIndex(reifierShape);
          case ExpressionCoreConstraint(:final expression):
          case NodeByExpressionCoreConstraint(:final expression):
            registerExprShapes(expression);
          case DynamicCoreConstraint(:final spec):
            for (final expr in _expressionsOfDynamicSpec(spec)) {
              registerExprShapes(expr);
            }
            switch (spec) {
              case DynamicQualifiedMinCountSpec(
                :final valueShape,
                :final siblingShapes,
              ):
              case DynamicQualifiedMaxCountSpec(
                :final valueShape,
                :final siblingShapes,
              ):
                ensureShapeIndex(valueShape);
                for (final sib in siblingShapes) {
                  ensureShapeIndex(sib);
                }
              case DynamicReifierShapeSpec(:final reifierShape):
                ensureShapeIndex(reifierShape);
              default:
                break;
            }
          default:
            break;
        }
      }
    }

    final totalShapeSlots = allShapes.length;
    final constraintBase = 4 * totalShapeSlots;
    final totalNodes = constraintBase + localConstraints.length;

    int conformsNode(int sIdx) => 4 * sIdx;
    int targetsNode(int sIdx) => 4 * sIdx + 1;
    int derivedNode(int sIdx) => 4 * sIdx + 2;
    int deactNode(int sIdx) => 4 * sIdx + 3;
    int constraintNode(int cIdx) => constraintBase + cIdx;

    final outAdj = List<Set<int>>.generate(totalNodes, (_) => <int>{});
    final revAdj = List<List<int>>.generate(totalNodes, (_) => <int>[]);
    final localFail = List<bool>.filled(totalNodes, false);
    final localNonDet = List<bool>.filled(totalNodes, false);
    final localDynDispatch = List<bool>.filled(totalNodes, false);

    void addEdge(int from, int to) {
      if (outAdj[from].add(to)) {
        revAdj[to].add(from);
      }
    }

    void connectExpr(
      int ownerNode,
      ShaclNodeExpression expr, {
      required bool isDynamicDeactivatedOrParam,
    }) {
      if (isDynamicDeactivatedOrParam) {
        localFail[ownerNode] = true;
      }
      final facts = _exprFacts[expr];
      if (facts == null) {
        return;
      }
      if (facts.hasLocalFailureOp) {
        localFail[ownerNode] = true;
      }
      if (facts.hasLocalNonDetOp) {
        localNonDet[ownerNode] = true;
      }
      if (facts.hasDynamicShapeDispatch) {
        localDynDispatch[ownerNode] = true;
      }
      for (final ref in facts.referencedShapes) {
        addEdge(ownerNode, conformsNode(shapeIndexById[ref.id]!));
      }
      for (final pred in facts.derivedPredicates) {
        final bindings = derivedBindingsByPredicate[pred];
        if (bindings != null) {
          for (final b in bindings) {
            final pIdx = shapeIndexById[b.propertyShape.id]!;
            addEdge(ownerNode, derivedNode(pIdx));
            addEdge(ownerNode, deactNode(pIdx));
            addEdge(ownerNode, targetsNode(pIdx));
            for (final link in b.parentLinks) {
              final parIdx = shapeIndexById[link.parentShape.id]!;
              addEdge(ownerNode, targetsNode(parIdx));
              addEdge(ownerNode, deactNode(parIdx));
              for (final ov in link.propertyConstraint.deactivatedOverrides) {
                connectExpr(
                  ownerNode,
                  ov,
                  isDynamicDeactivatedOrParam: ov is! LiteralNodeExpression,
                );
              }
            }
          }
        }
      }
    }

    var nextConstraintIdx = 0;
    for (var i = 0; i < localShapeCount; i++) {
      final s = allShapes[i];
      final confN = conformsNode(i);
      final targN = targetsNode(i);
      final derN = derivedNode(i);
      final deactN = deactNode(i);

      if (s.deactivated != null) {
        connectExpr(
          deactN,
          s.deactivated!,
          isDynamicDeactivatedOrParam: s.deactivated is! LiteralNodeExpression,
        );
      }
      if (s is PropertyShape) {
        if (s.values != null) {
          connectExpr(derN, s.values!, isDynamicDeactivatedOrParam: false);
        }
        if (s.defaultValue != null) {
          connectExpr(
            derN,
            s.defaultValue!,
            isDynamicDeactivatedOrParam: false,
          );
        }
      }
      for (final t in s.targets) {
        if (t is WhereTarget) {
          addEdge(targN, conformsNode(shapeIndexById[t.shape.id]!));
        } else if (t is NodeTarget) {
          connectExpr(targN, t.expression, isDynamicDeactivatedOrParam: false);
        }
      }

      addEdge(confN, deactN);
      addEdge(confN, derN);

      for (final cond in s.conditions) {
        addEdge(confN, conformsNode(shapeIndexById[cond.id]!));
        final extra = expandedConditionAncestors[cond.id];
        if (extra != null) {
          for (final anc in extra) {
            addEdge(confN, conformsNode(shapeIndexById[anc.id]!));
          }
        }
      }

      for (final rawC in s.constraints) {
        final c = rawC as CompiledCoreConstraint;
        final cNode = constraintNode(nextConstraintIdx++);
        addEdge(confN, cNode);

        for (final ov in c.deactivatedOverrides) {
          connectExpr(
            cNode,
            ov,
            isDynamicDeactivatedOrParam: ov is! LiteralNodeExpression,
          );
        }

        switch (c) {
          case MemberShapeCoreConstraint(:final memberShape):
            addEdge(cNode, conformsNode(shapeIndexById[memberShape.id]!));
          case NotCoreConstraint(:final shape):
          case SomeValueCoreConstraint(:final shape):
            addEdge(cNode, conformsNode(shapeIndexById[shape.id]!));
          case NodeCoreConstraint(:final shape):
            addEdge(cNode, conformsNode(shapeIndexById[shape.id]!));
          case PropertyCoreConstraint(:final shape):
            addEdge(cNode, conformsNode(shapeIndexById[shape.id]!));
          case AndCoreConstraint(:final shapes):
          case OrCoreConstraint(:final shapes):
          case XoneCoreConstraint(:final shapes):
            for (final m in shapes) {
              addEdge(cNode, conformsNode(shapeIndexById[m.id]!));
            }
          case QualifiedMinCountCoreConstraint(
            :final valueShape,
            :final siblingShapes,
          ):
          case QualifiedMaxCountCoreConstraint(
            :final valueShape,
            :final siblingShapes,
          ):
            addEdge(cNode, conformsNode(shapeIndexById[valueShape.id]!));
            for (final sib in siblingShapes) {
              addEdge(cNode, conformsNode(shapeIndexById[sib.id]!));
            }
          case ReifierShapeCoreConstraint(:final reifierShape):
            addEdge(cNode, conformsNode(shapeIndexById[reifierShape.id]!));
          case UniqueValuesForCoreConstraint():
            addEdge(cNode, targN);
          case ExpressionCoreConstraint(:final expression):
            connectExpr(cNode, expression, isDynamicDeactivatedOrParam: false);
          case NodeByExpressionCoreConstraint(:final expression):
            localFail[cNode] = true;
            localDynDispatch[cNode] = true;
            connectExpr(cNode, expression, isDynamicDeactivatedOrParam: false);
          case DynamicCoreConstraint(:final spec):
            localFail[cNode] = true;
            for (final expr in _expressionsOfDynamicSpec(spec)) {
              connectExpr(cNode, expr, isDynamicDeactivatedOrParam: true);
            }
            switch (spec) {
              case DynamicQualifiedMinCountSpec(
                :final valueShape,
                :final siblingShapes,
              ):
              case DynamicQualifiedMaxCountSpec(
                :final valueShape,
                :final siblingShapes,
              ):
                addEdge(cNode, conformsNode(shapeIndexById[valueShape.id]!));
                for (final sib in siblingShapes) {
                  addEdge(cNode, conformsNode(shapeIndexById[sib.id]!));
                }
              case DynamicReifierShapeSpec(:final reifierShape):
                addEdge(cNode, conformsNode(shapeIndexById[reifierShape.id]!));
              case DynamicUniqueValuesForSpec():
                addEdge(cNode, targN);
              default:
                break;
            }
          default:
            break;
        }
      }
    }

    // Seed pre-analyzed external `baseIr` shapes (`localShapeCount .. totalShapeSlots - 1`).
    for (var i = localShapeCount; i < totalShapeSlots; i++) {
      final ext = allShapes[i];
      if (ext.mayProduceFailure) {
        localFail[conformsNode(i)] = true;
        localFail[derivedNode(i)] = true;
        localFail[deactNode(i)] = true;
        localFail[targetsNode(i)] = true;
      }
      if (!ext.isDeterministic) {
        localNonDet[conformsNode(i)] = true;
        localNonDet[derivedNode(i)] = true;
        localNonDet[deactNode(i)] = true;
      }
      if (!ext.targetsAreDeterministic) {
        localNonDet[targetsNode(i)] = true;
      }
    }

    // Reverse Kahn sink peeling on the unified graph to identify cycle-free nodes.
    final remOut = List<int>.generate(totalNodes, (u) => outAdj[u].length);
    final isCycleFree = List<bool>.filled(totalNodes, false);
    final peelQueue = Queue<int>();
    for (var u = 0; u < totalNodes; u++) {
      if (remOut[u] == 0) {
        peelQueue.addLast(u);
      }
    }
    while (peelQueue.isNotEmpty) {
      final v = peelQueue.removeFirst();
      isCycleFree[v] = true;
      for (final u in revAdj[v]) {
        final next = remOut[u] - 1;
        remOut[u] = next;
        if (next == 0) {
          peelQueue.addLast(u);
        }
      }
    }

    // Reverse BFS 1: `(Shape.mayProduceFailure, CompiledCoreConstraint.mayFail)`.
    final mayFailNode = List<bool>.filled(totalNodes, false);
    final failQueue = Queue<int>();
    for (var u = 0; u < totalNodes; u++) {
      if (!isCycleFree[u] || localFail[u]) {
        mayFailNode[u] = true;
        failQueue.addLast(u);
      }
    }
    while (failQueue.isNotEmpty) {
      final v = failQueue.removeFirst();
      for (final u in revAdj[v]) {
        if (!mayFailNode[u]) {
          mayFailNode[u] = true;
          failQueue.addLast(u);
        }
      }
    }

    // Reverse BFS 2 (two-pass): `(Shape.isDeterministic, Shape.targetsAreDeterministic)`.
    final nonDetNode = List<bool>.filled(totalNodes, false);
    final nonDetQueue = Queue<int>();
    for (var u = 0; u < totalNodes; u++) {
      if (localNonDet[u]) {
        nonDetNode[u] = true;
        nonDetQueue.addLast(u);
      }
    }
    while (nonDetQueue.isNotEmpty) {
      final v = nonDetQueue.removeFirst();
      for (final u in revAdj[v]) {
        if (!nonDetNode[u]) {
          nonDetNode[u] = true;
          nonDetQueue.addLast(u);
        }
      }
    }

    var anyNamedShapeNonDet = false;
    for (var i = 0; i < localShapeCount; i++) {
      if (allShapes[i].id is IriTerm && nonDetNode[conformsNode(i)]) {
        anyNamedShapeNonDet = true;
        break;
      }
    }
    if (!anyNamedShapeNonDet && baseIr != null) {
      for (final s in baseIr!.shapes) {
        if (s.id is IriTerm && !s.isDeterministic) {
          anyNamedShapeNonDet = true;
          break;
        }
      }
    }

    if (anyNamedShapeNonDet) {
      for (var u = 0; u < totalNodes; u++) {
        if (localDynDispatch[u] && !nonDetNode[u]) {
          nonDetNode[u] = true;
          nonDetQueue.addLast(u);
        }
      }
      while (nonDetQueue.isNotEmpty) {
        final v = nonDetQueue.removeFirst();
        for (final u in revAdj[v]) {
          if (!nonDetNode[u]) {
            nonDetNode[u] = true;
            nonDetQueue.addLast(u);
          }
        }
      }
    }

    for (var cIdx = 0; cIdx < localConstraints.length; cIdx++) {
      localConstraints[cIdx].mayFail = mayFailNode[constraintNode(cIdx)];
    }
    for (var i = 0; i < localShapeCount; i++) {
      sealShapeAnalysis(
        allShapes[i],
        mayProduceFailure: mayFailNode[conformsNode(i)],
        isDeterministic: !nonDetNode[conformsNode(i)],
        targetsAreDeterministic: !nonDetNode[targetsNode(i)],
      );
    }
  }

  /// Yields every [ShaclNodeExpression] owned by [spec].
  static Iterable<ShaclNodeExpression> _expressionsOfDynamicSpec(
    DynamicConstraintSpec spec,
  ) => switch (spec) {
    DynamicClassSpec(:final expression) => <ShaclNodeExpression>[expression],
    DynamicDatatypeSpec(:final expression) => <ShaclNodeExpression>[expression],
    DynamicNodeKindSpec(:final expression) => <ShaclNodeExpression>[expression],
    DynamicMinCountSpec(:final expression) => <ShaclNodeExpression>[expression],
    DynamicMaxCountSpec(:final expression) => <ShaclNodeExpression>[expression],
    DynamicMinExclusiveSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicMinInclusiveSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicMaxExclusiveSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicMaxInclusiveSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicMinLengthSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicMaxLengthSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicPatternSpec(:final patternExpr, :final flagsExpr) =>
      <ShaclNodeExpression>[?patternExpr, ?flagsExpr],
    DynamicSingleLineSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicLanguageInSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicUniqueLangSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicMinListLengthSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicMaxListLengthSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicUniqueMembersSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicQualifiedMinCountSpec(:final minCountExpr, :final disjointExpr) =>
      <ShaclNodeExpression>[?minCountExpr, ?disjointExpr],
    DynamicQualifiedMaxCountSpec(:final maxCountExpr, :final disjointExpr) =>
      <ShaclNodeExpression>[?maxCountExpr, ?disjointExpr],
    DynamicReifierShapeSpec(:final reificationRequiredExpr) =>
      <ShaclNodeExpression>[reificationRequiredExpr],
    DynamicClosedSpec(:final closedExpr, :final ignoredPropertiesExpr) =>
      <ShaclNodeExpression>[?closedExpr, ?ignoredPropertiesExpr],
    DynamicInSpec(:final expression) => <ShaclNodeExpression>[expression],
    DynamicRootClassSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
    DynamicUniqueValuesForSpec(:final expression) => <ShaclNodeExpression>[
      expression,
    ],
  };

  // ==========================================================================
  // Iterative Property-Path, SHACL-List, & Static Parameter Helpers
  // ==========================================================================

  /// Compiles a W3C SHACL 1.2 Core §3.3.1 property-path subgraph rooted at
  /// [rootNode] into an immutable [ShaclPath] using an explicit post-order
  /// enter/exit stack ([_PathCompileFrame]).
  ShaclPath _compilePropertyPath(
    RdfTerm rootNode, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String nonSubjectRuleId,
    void Function(RdfSubject subject)? onSubjectVisited,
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
      onSubjectVisited?.call(node);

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
            onCellVisited: onSubjectVisited,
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
            openAncestors,
            ownerNode: node,
            ownerPred: opPred,
            ruleId: ruleId,
          );
        }
        continue;
      }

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

      if (outgoing.any(
        (t) => t.predicate == Rdf.first || t.predicate == Rdf.rest,
      )) {
        final members = _readShaclList(
          node,
          ownerSubject: node,
          ownerPredicate: ownerPredicate,
          listRuleId: 'path-sequence',
          recordCellsInPathSet: true,
          onCellVisited: onSubjectVisited,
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

  /// Schedules [child] onto [stack] as a child property-path node at
  /// [childDepth], or throws [ShaclIllFormedShapesGraphException] if [child] is
  /// neither an IRI nor a non-cyclic blank node.
  void _pushChildPathOrFail(
    RdfTerm child,
    int childDepth,
    List<_PathCompileFrame> stack,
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

  /// Returns the Core §6.12 syntax rule identifier for unary path operator
  /// [pred].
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

  /// Returns the Core §6.12 syntax rule identifier for unary or alternative
  /// path operator [pred].
  static String _unaryOrAltPathRuleId(IriTerm pred) =>
      pred == Shacl.alternativePath
      ? 'path-alternative'
      : _unaryPathRuleId(pred);

  /// Traverses and validates a `SHACL-list` (`rdf:nil` or acyclic `rdf:first` /
  /// `rdf:rest` chain) starting at [head], enforcing [ShaclQuotas.maxListLength].
  List<RdfTerm> _readShaclList(
    RdfTerm head, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String listRuleId,
    bool recordCellsInPathSet = false,
    void Function(RdfSubject cell)? onCellVisited,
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
      onCellVisited?.call(current);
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

  /// Parses [obj] statically as either a single [IriTerm] (`rdf:nil` `()` takes
  /// the single-IRI branch) or a blank-node `SHACL-list` of [IriTerm]s.
  List<IriTerm> _parseStaticIriOrBlankNodeIriList(
    RdfTerm obj, {
    required RdfSubject ownerSubject,
    required IriTerm predicate,
    required String ruleId,
  }) {
    if (obj is IriTerm) {
      return <IriTerm>[obj];
    }
    if (obj is BlankNode) {
      final members = _readShaclList(
        obj,
        ownerSubject: ownerSubject,
        ownerPredicate: predicate,
        listRuleId: ruleId,
        onCellVisited: _meterDemandSubject,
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

  /// Parses `sh:nodeKind` value [nkObj] statically on [shapeId] into a
  /// normalized set of the 4 atomic RDF 1.2 node-kind IRIs (`nodeKind-nodeKind`,
  /// `nodeKind-in`).
  Set<IriTerm> _parseStaticNodeKindParameter(
    RdfTerm nkObj,
    RdfSubject shapeId,
  ) {
    if (nkObj is IriTerm) {
      if (!kAllSevenNodeKinds.contains(nkObj)) {
        _illFormed(
          'Invalid sh:NodeKind IRI.',
          rule: 'nodeKind-in',
          subject: shapeId,
          predicate: Shacl.nodeKind,
        );
      }
      return expandNodeKindIri(nkObj);
    }
    if (nkObj is BlankNode) {
      final members = _readShaclList(
        nkObj,
        ownerSubject: shapeId,
        ownerPredicate: Shacl.nodeKind,
        listRuleId: 'nodeKind-nodeKind',
        onCellVisited: _meterDemandSubject,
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
        if (!kFourAtomicNodeKinds.contains(m)) {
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

  /// Returns the single object of [predicate] on [shapeId], `null` when absent,
  /// or throws [ShaclIllFormedShapesGraphException] (`rule: maxCountRuleId`)
  /// when multiple objects are declared.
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

  /// Asserts that [term] is a [Literal], throwing
  /// [ShaclIllFormedShapesGraphException] (`rule: ruleId`) otherwise.
  Literal _requireLiteral(
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String ruleId,
  ) {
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

  /// Parses [term] as a lexically valid `xsd:integer`, throwing
  /// [ShaclIllFormedShapesGraphException] (`rule: ruleId`) otherwise.
  BigInt _parseStrictInteger(
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String ruleId,
  ) {
    final v = tryDecodeShaclIntegerParameter(term);
    if (v != null) {
      return v;
    }
    _illFormed(
      '${predicate.value} value must be a valid xsd:integer literal.',
      rule: ruleId,
      subject: shapeId,
      predicate: predicate,
    );
  }

  /// Parses [term] as a lexically valid `xsd:boolean` flag (`true` iff
  /// `term == Literal.boolean(true)`), throwing
  /// [ShaclIllFormedShapesGraphException] (`rule: ruleId`) otherwise.
  bool _parseStrictBoolean(
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String ruleId,
  ) {
    final v = tryDecodeShaclBooleanFlagParameter(term);
    if (v != null) {
      return v;
    }
    _illFormed(
      '${predicate.value} value must be a valid xsd:boolean literal.',
      rule: ruleId,
      subject: shapeId,
      predicate: predicate,
    );
  }

  /// Parses [term] as a lexically valid `xsd:string`, throwing
  /// [ShaclIllFormedShapesGraphException] (`rule: ruleId`) otherwise.
  String _parseStrictString(
    RdfTerm term,
    RdfSubject shapeId,
    IriTerm predicate,
    String ruleId,
  ) {
    final v = tryDecodeShaclStringParameter(term);
    if (v != null) {
      return v;
    }
    _illFormed(
      '${predicate.value} value must be a valid xsd:string literal.',
      rule: ruleId,
      subject: shapeId,
      predicate: predicate,
    );
  }

  /// Validates [term] as an acceptable `sh:message` literal (`xsd:string`,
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

  /// Emits a non-fatal [ShaclWarningCode.incompleteConstraintComponentParameters]
  /// warning when [onWarning] is configured.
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

  /// Throws a [ShaclIllFormedShapesGraphException] for [subject] and
  /// [predicate] with syntax rule [rule].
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

  /// Creates an entry frame to inspect and expand blank-node path [node] at
  /// nesting [depth].
  factory _PathCompileFrame.enter(BlankNode node, int depth) =>
      _PathCompileFrame._(
        node: node,
        depth: depth,
        isEnter: true,
        recordCache: true,
      );

  /// Creates a post-order exit frame that pops compiled child paths and
  /// optionally caches the assembled [ShaclPath] under [node].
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

  /// Blank-node path subject associated with this frame.
  final BlankNode node;

  /// 1-based path nesting depth checked against [ShaclQuotas.maxCompileDepth].
  final int depth;

  /// Whether this frame is descending into [node] (`true`) or assembling its
  /// compiled children on exit (`false`).
  final bool isEnter;

  /// Whether to store the assembled [ShaclPath] in `_compiledBlankPaths[node]`.
  final bool recordCache;

  /// Post-order assembly closure invoked when [isEnter] is `false`.
  final ShaclPath Function(List<ShaclPath>)? assemble;
}
