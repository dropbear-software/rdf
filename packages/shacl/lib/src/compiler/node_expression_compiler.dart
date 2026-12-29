/// W3C SHACL 1.2 Node Expressions compiler, compiled expression AST nodes, and
/// custom expression function analyzer.
///
/// Compiles blank-node, constant, and RDF-list node expressions iteratively on
/// an `O(1)` heap work stack ([_ExprCompileFrame]), validates all `35` W3C
/// SHACL 1.2 Node Expressions Appendix A syntax rules, closes static effect
/// summaries across custom expression function call graphs, and defers
/// `sparql:regex` and `sparql:replace` pattern compilation until runtime so
/// unchosen lazy conditional branches are not eagerly rejected at schema
/// compile time.
library;

import 'dart:collection';

import 'package:rdf_dart/rdf_dart.dart';

import '../diagnostics.dart';
import '../exception.dart';
import '../kernel/sparql_term_algebra.dart';
import '../model/shacl_ast.dart';
import '../quotas.dart';
import '../vocab/shacl_vocab.dart';
import '../vocab/shnex_vocab.dart';
import '../vocab/sparql_expr_iris.dart';
import '../vocab/sparql_expr_vocab.dart';
import 'expression_compiler_contract.dart';

/// Canonical `"true"^^xsd:boolean` literal used for W3C boolean flag checks.
final Literal _kTrueBoolean = Literal.boolean(true);

/// Canonical `"false"^^xsd:boolean` literal used for `sh:deactivated` checks.
final Literal _kFalseBoolean = Literal.boolean(false);

/// All `24` built-in named-parameter key predicates across the `23` built-in
/// named-parameter node expression functions (W3C §4 & §6.3).
final Set<IriTerm> _kBuiltInNamedKeyPredicates = <IriTerm>{
  Rdf.first,
  Rdf.rest,
  Shnex.var_,
  Shnex.pathValues,
  Shnex.exists,
  Shnex.if_,
  Shnex.distinct,
  Shnex.intersection,
  Shnex.concat,
  Shnex.remove,
  Shnex.filterShape,
  Shnex.limit,
  Shnex.offset,
  Shnex.orderBy,
  Shnex.flatMap,
  Shnex.findFirst,
  Shnex.matchAll,
  Shnex.count,
  Shnex.min,
  Shnex.max,
  Shnex.sum,
  Shnex.instancesOf,
  Shnex.nodesMatching,
  Shnex.arg,
};

/// The `4` `shnex:*` predicates whose objects are SHACL shapes.
final Set<IriTerm> _kExpressionShapePredicates = <IriTerm>{
  Shnex.filterShape,
  Shnex.findFirst,
  Shnex.matchAll,
  Shnex.nodesMatching,
};

/// Exact `(minArgs, maxArgs)` (`maxArgs == null` = unbounded) arity table for
/// all `77` `sparql:*` list-parameter functions.
final Map<String, (int, int?)> _kSparqlFunctionArityBounds =
    <String, (int, int?)>{
      // 0..0 (4)
      SparqlExprIris.now: (0, 0),
      SparqlExprIris.rand: (0, 0),
      SparqlExprIris.uuid: (0, 0),
      SparqlExprIris.struuid: (0, 0),
      // 0..1 (1)
      SparqlExprIris.bnode: (0, 1),
      // 0..* (2)
      SparqlExprIris.concat: (0, null),
      SparqlExprIris.coalesce: (0, null),
      // 1..1 (42)
      SparqlExprIris.unaryMinus: (1, 1),
      SparqlExprIris.unaryPlus: (1, 1),
      SparqlExprIris.abs: (1, 1),
      SparqlExprIris.round: (1, 1),
      SparqlExprIris.ceil: (1, 1),
      SparqlExprIris.floor: (1, 1),
      SparqlExprIris.logicalNot: (1, 1),
      SparqlExprIris.bound: (1, 1),
      SparqlExprIris.isIri: (1, 1),
      SparqlExprIris.isUri: (1, 1),
      SparqlExprIris.isBlank: (1, 1),
      SparqlExprIris.isLiteral: (1, 1),
      SparqlExprIris.isNumeric: (1, 1),
      SparqlExprIris.isTriple: (1, 1),
      SparqlExprIris.str: (1, 1),
      SparqlExprIris.lang: (1, 1),
      SparqlExprIris.langdir: (1, 1),
      SparqlExprIris.hasLang: (1, 1),
      SparqlExprIris.hasLangdir: (1, 1),
      SparqlExprIris.datatype: (1, 1),
      SparqlExprIris.subject: (1, 1),
      SparqlExprIris.predicate: (1, 1),
      SparqlExprIris.object: (1, 1),
      SparqlExprIris.iri: (1, 1),
      SparqlExprIris.uri: (1, 1),
      SparqlExprIris.strlen: (1, 1),
      SparqlExprIris.ucase: (1, 1),
      SparqlExprIris.lcase: (1, 1),
      SparqlExprIris.encodeForUri: (1, 1),
      SparqlExprIris.year: (1, 1),
      SparqlExprIris.month: (1, 1),
      SparqlExprIris.day: (1, 1),
      SparqlExprIris.hours: (1, 1),
      SparqlExprIris.minutes: (1, 1),
      SparqlExprIris.seconds: (1, 1),
      SparqlExprIris.timezone: (1, 1),
      SparqlExprIris.tz: (1, 1),
      SparqlExprIris.md5: (1, 1),
      SparqlExprIris.sha1: (1, 1),
      SparqlExprIris.sha256: (1, 1),
      SparqlExprIris.sha384: (1, 1),
      SparqlExprIris.sha512: (1, 1),
      // 2..2 (22)
      SparqlExprIris.plus: (2, 2),
      SparqlExprIris.subtract: (2, 2),
      SparqlExprIris.multiply: (2, 2),
      SparqlExprIris.divide: (2, 2),
      SparqlExprIris.equals: (2, 2),
      SparqlExprIris.notEquals: (2, 2),
      SparqlExprIris.greaterThan: (2, 2),
      SparqlExprIris.lessThan: (2, 2),
      SparqlExprIris.greaterThanOrEqual: (2, 2),
      SparqlExprIris.lessThanOrEqual: (2, 2),
      SparqlExprIris.sameTerm: (2, 2),
      SparqlExprIris.sameValue: (2, 2),
      SparqlExprIris.logicalOr: (2, 2),
      SparqlExprIris.logicalAnd: (2, 2),
      SparqlExprIris.strdt: (2, 2),
      SparqlExprIris.strlang: (2, 2),
      SparqlExprIris.strstarts: (2, 2),
      SparqlExprIris.strends: (2, 2),
      SparqlExprIris.contains: (2, 2),
      SparqlExprIris.strbefore: (2, 2),
      SparqlExprIris.strafter: (2, 2),
      SparqlExprIris.langMatches: (2, 2),
      // 2..3 (2)
      SparqlExprIris.substr: (2, 3),
      SparqlExprIris.regex: (2, 3),
      // 3..3 (3)
      SparqlExprIris.if_: (3, 3),
      SparqlExprIris.strlangdir: (3, 3),
      SparqlExprIris.triple: (3, 3),
      // 3..4 (1)
      SparqlExprIris.replace: (3, 4),
    };

// ============================================================================
// Compiled Node Expression AST Hierarchy
// ============================================================================

/// Base class for all non-constant compiled node-expression AST nodes.
sealed class CompiledNodeExpression implements OwnedCompiledNodeExpression {
  const CompiledNodeExpression(this.ownerToken);

  @override
  final Object ownerToken;
}

/// `shnex:ListExpression`: constant RDF list `( c_1 ... c_k )` (`k >= 1`).
final class ListNodeExpression extends CompiledNodeExpression {
  /// Creates a [ListNodeExpression] yielding [items].
  ListNodeExpression(super.ownerToken, List<RdfTerm> items)
    : items = List<RdfTerm>.unmodifiable(items);

  /// Constant RDF terms in sequence order.
  final List<RdfTerm> items;

  @override
  IriTerm get functionIri => Shnex.listExpression;

  @override
  String toString() => 'ListNodeExpression(length: ${items.length})';
}

/// `shnex:VarExpression`: `[ shnex:var "..." ]`.
final class VarNodeExpression extends CompiledNodeExpression {
  /// Creates a [VarNodeExpression].
  const VarNodeExpression(super.ownerToken, this.variableName);

  /// Non-empty variable name (`'focusNode'`, `'value'`, or custom scope entry).
  final String variableName;

  @override
  IriTerm get functionIri => Shnex.varExpression;

  @override
  String toString() =>
      'VarNodeExpression('
      '${formatDiagnosticExcerpt(variableName, maxCodeUnits: 64)})';
}

/// `shnex:PathValuesExpression`: `[ shnex:pathValues <path> ; shnex:focusNode? <expr> ]`.
final class PathValuesNodeExpression extends CompiledNodeExpression {
  /// Creates a [PathValuesNodeExpression].
  const PathValuesNodeExpression(
    super.ownerToken, {
    required this.path,
    this.focusNodeExpr,
  });

  /// Compiled SHACL property path.
  final ShaclPath path;

  /// Optional explicit focus-node sub-expression (`null` uses active
  /// `focusNode`).
  final ShaclNodeExpression? focusNodeExpr;

  @override
  IriTerm get functionIri => Shnex.pathValuesExpression;

  @override
  String toString() =>
      'PathValuesNodeExpression(path: ${scrubDiagnosticPath(path)})';
}

/// `shnex:ExistsExpression`: `[ shnex:exists <expr> ]`.
final class ExistsNodeExpression extends CompiledNodeExpression {
  /// Creates an [ExistsNodeExpression].
  const ExistsNodeExpression(super.ownerToken, this.inner);

  /// Tested child expression.
  final ShaclNodeExpression inner;

  @override
  IriTerm get functionIri => Shnex.existsExpression;

  @override
  String toString() => 'ExistsNodeExpression()';
}

/// `shnex:IfExpression`: `[ shnex:if <cond> ; shnex:then? <t> ; shnex:else? <e> ]`.
final class IfNodeExpression extends CompiledNodeExpression {
  /// Creates an [IfNodeExpression].
  const IfNodeExpression(
    super.ownerToken, {
    required this.condition,
    this.thenExpr,
    this.elseExpr,
  });

  /// Condition expression (takes [thenExpr] iff output is `[ true ]`).
  final ShaclNodeExpression condition;

  /// Optional `shnex:then` branch (`null` evaluates to `()`).
  final ShaclNodeExpression? thenExpr;

  /// Optional `shnex:else` branch (`null` evaluates to `()`).
  final ShaclNodeExpression? elseExpr;

  @override
  IriTerm get functionIri => Shnex.ifExpression;

  @override
  String toString() => 'IfNodeExpression()';
}

/// `shnex:DistinctExpression`: `[ shnex:distinct <expr> ]`.
final class DistinctNodeExpression extends CompiledNodeExpression {
  /// Creates a [DistinctNodeExpression].
  const DistinctNodeExpression(super.ownerToken, this.nodesExpr);

  /// Input sequence expression.
  final ShaclNodeExpression nodesExpr;

  @override
  IriTerm get functionIri => Shnex.distinctExpression;

  @override
  String toString() => 'DistinctNodeExpression()';
}

/// `shnex:IntersectionExpression`: `[ shnex:intersection ( <e_1> ... <e_k> ) ]`.
final class IntersectionNodeExpression extends CompiledNodeExpression {
  /// Creates an [IntersectionNodeExpression].
  IntersectionNodeExpression(
    super.ownerToken,
    List<ShaclNodeExpression> operands,
  ) : operands = List<ShaclNodeExpression>.unmodifiable(operands);

  /// Intersected operand expressions (`()` when empty).
  final List<ShaclNodeExpression> operands;

  @override
  IriTerm get functionIri => Shnex.intersectionExpression;

  @override
  String toString() => 'IntersectionNodeExpression(arity: ${operands.length})';
}

/// `shnex:ConcatExpression`: `[ shnex:concat ( <e_1> ... <e_k> ) ]`.
final class ConcatNodeExpression extends CompiledNodeExpression {
  /// Creates a [ConcatNodeExpression].
  ConcatNodeExpression(super.ownerToken, List<ShaclNodeExpression> operands)
    : operands = List<ShaclNodeExpression>.unmodifiable(operands);

  /// Concatenated operand expressions.
  final List<ShaclNodeExpression> operands;

  @override
  IriTerm get functionIri => Shnex.concatExpression;

  @override
  String toString() => 'ConcatNodeExpression(arity: ${operands.length})';
}

/// `shnex:RemoveExpression`: `[ shnex:remove <rem> ; shnex:nodes <nodes> ]`.
final class RemoveNodeExpression extends CompiledNodeExpression {
  /// Creates a [RemoveNodeExpression].
  const RemoveNodeExpression(
    super.ownerToken, {
    required this.nodesExpr,
    required this.removeExpr,
  });

  /// Base sequence expression (`shnex:nodes`).
  final ShaclNodeExpression nodesExpr;

  /// Elements-to-remove expression (`shnex:remove`).
  final ShaclNodeExpression removeExpr;

  @override
  IriTerm get functionIri => Shnex.removeExpression;

  @override
  String toString() => 'RemoveNodeExpression()';
}

/// `shnex:FilterShapeExpression`: `[ shnex:filterShape <shape> ; shnex:nodes <nodes> ]`.
final class FilterShapeNodeExpression extends CompiledNodeExpression {
  /// Creates a [FilterShapeNodeExpression].
  const FilterShapeNodeExpression(
    super.ownerToken, {
    required this.shape,
    required this.nodesExpr,
  });

  /// Compiled filter [Shape].
  final Shape shape;

  /// Input sequence expression (`shnex:nodes`).
  final ShaclNodeExpression nodesExpr;

  @override
  IriTerm get functionIri => Shnex.filterShapeExpression;

  @override
  String toString() =>
      'FilterShapeNodeExpression(shape: ${scrubDiagnosticTerm(shape.id)})';
}

/// `shnex:LimitExpression`: `[ shnex:limit <n> ; shnex:nodes <nodes> ]`.
final class LimitNodeExpression extends CompiledNodeExpression {
  /// Creates a [LimitNodeExpression].
  const LimitNodeExpression(
    super.ownerToken, {
    required this.limit,
    required this.nodesExpr,
  });

  /// Non-negative limit count (`xsd:integer >= 0`).
  final BigInt limit;

  /// Input sequence expression (`shnex:nodes`).
  final ShaclNodeExpression nodesExpr;

  @override
  IriTerm get functionIri => Shnex.limitExpression;

  @override
  String toString() => 'LimitNodeExpression(limit: $limit)';
}

/// `shnex:OffsetExpression`: `[ shnex:offset <n> ; shnex:nodes <nodes> ]`.
final class OffsetNodeExpression extends CompiledNodeExpression {
  /// Creates an [OffsetNodeExpression].
  const OffsetNodeExpression(
    super.ownerToken, {
    required this.offset,
    required this.nodesExpr,
  });

  /// Non-negative skip count (`xsd:integer >= 0`).
  final BigInt offset;

  /// Input sequence expression (`shnex:nodes`).
  final ShaclNodeExpression nodesExpr;

  @override
  IriTerm get functionIri => Shnex.offsetExpression;

  @override
  String toString() => 'OffsetNodeExpression(offset: $offset)';
}

/// `shnex:OrderByExpression`: `[ shnex:orderBy <key> ; shnex:nodes <nodes> ; shnex:desc? <b> ]`.
final class OrderByNodeExpression extends CompiledNodeExpression {
  /// Creates an [OrderByNodeExpression].
  const OrderByNodeExpression(
    super.ownerToken, {
    required this.nodesExpr,
    required this.orderByExpr,
    required this.descending,
  });

  /// Input sequence expression (`shnex:nodes`).
  final ShaclNodeExpression nodesExpr;

  /// Per-element sort-key expression (`shnex:orderBy`).
  final ShaclNodeExpression orderByExpr;

  /// `true` iff `shnex:desc` equals `"true"^^xsd:boolean`.
  final bool descending;

  @override
  IriTerm get functionIri => Shnex.orderByExpression;

  @override
  String toString() => 'OrderByNodeExpression(descending: $descending)';
}

/// `shnex:FlatMapExpression`: `[ shnex:flatMap <expr> ; shnex:nodes? <nodes> ]`.
final class FlatMapNodeExpression extends CompiledNodeExpression {
  /// Creates a [FlatMapNodeExpression].
  const FlatMapNodeExpression(
    super.ownerToken, {
    required this.flatMapExpr,
    this.nodesExpr,
  });

  /// Mapping expression evaluated per input node.
  final ShaclNodeExpression flatMapExpr;

  /// Optional input sequence expression (`null` defaults to `[ focusNode ]`).
  final ShaclNodeExpression? nodesExpr;

  @override
  IriTerm get functionIri => Shnex.flatMapExpression;

  @override
  String toString() => 'FlatMapNodeExpression()';
}

/// `shnex:FindFirstExpression`: `[ shnex:findFirst <shape> ; shnex:nodes? <nodes> ]`.
final class FindFirstNodeExpression extends CompiledNodeExpression {
  /// Creates a [FindFirstNodeExpression].
  const FindFirstNodeExpression(
    super.ownerToken, {
    required this.shape,
    this.nodesExpr,
  });

  /// Target [Shape].
  final Shape shape;

  /// Optional input sequence expression (`null` defaults to `[ focusNode ]`).
  final ShaclNodeExpression? nodesExpr;

  @override
  IriTerm get functionIri => Shnex.findFirstExpression;

  @override
  String toString() =>
      'FindFirstNodeExpression(shape: ${scrubDiagnosticTerm(shape.id)})';
}

/// `shnex:MatchAllExpression`: `[ shnex:matchAll <shape> ; shnex:nodes? <nodes> ]`.
final class MatchAllNodeExpression extends CompiledNodeExpression {
  /// Creates a [MatchAllNodeExpression].
  const MatchAllNodeExpression(
    super.ownerToken, {
    required this.shape,
    this.nodesExpr,
  });

  /// Target [Shape].
  final Shape shape;

  /// Optional input sequence expression (`null` defaults to `[ focusNode ]`).
  final ShaclNodeExpression? nodesExpr;

  @override
  IriTerm get functionIri => Shnex.matchAllExpression;

  @override
  String toString() =>
      'MatchAllNodeExpression(shape: ${scrubDiagnosticTerm(shape.id)})';
}

/// `shnex:CountExpression`: `[ shnex:count <expr> ]`.
final class CountNodeExpression extends CompiledNodeExpression {
  /// Creates a [CountNodeExpression].
  const CountNodeExpression(super.ownerToken, this.nodesExpr);

  /// Counted input expression.
  final ShaclNodeExpression nodesExpr;

  @override
  IriTerm get functionIri => Shnex.countExpression;

  @override
  String toString() => 'CountNodeExpression()';
}

/// `shnex:MinExpression`: `[ shnex:min <expr> ]`.
final class MinNodeExpression extends CompiledNodeExpression {
  /// Creates a [MinNodeExpression].
  const MinNodeExpression(super.ownerToken, this.nodesExpr);

  /// Input sequence expression.
  final ShaclNodeExpression nodesExpr;

  @override
  IriTerm get functionIri => Shnex.minExpression;

  @override
  String toString() => 'MinNodeExpression()';
}

/// `shnex:MaxExpression`: `[ shnex:max <expr> ]`.
final class MaxNodeExpression extends CompiledNodeExpression {
  /// Creates a [MaxNodeExpression].
  const MaxNodeExpression(super.ownerToken, this.nodesExpr);

  /// Input sequence expression.
  final ShaclNodeExpression nodesExpr;

  @override
  IriTerm get functionIri => Shnex.maxExpression;

  @override
  String toString() => 'MaxNodeExpression()';
}

/// `shnex:SumExpression`: `[ shnex:sum <expr> ]`.
final class SumNodeExpression extends CompiledNodeExpression {
  /// Creates a [SumNodeExpression].
  const SumNodeExpression(super.ownerToken, this.nodesExpr);

  /// Input numeric sequence expression.
  final ShaclNodeExpression nodesExpr;

  @override
  IriTerm get functionIri => Shnex.sumExpression;

  @override
  String toString() => 'SumNodeExpression()';
}

/// `shnex:InstancesOfExpression`: `[ shnex:instancesOf <expr> ]`.
final class InstancesOfNodeExpression extends CompiledNodeExpression {
  /// Creates an [InstancesOfNodeExpression].
  const InstancesOfNodeExpression(super.ownerToken, this.typesExpr);

  /// Expression yielding target class IRIs.
  final ShaclNodeExpression typesExpr;

  @override
  IriTerm get functionIri => Shnex.instancesOfExpression;

  @override
  String toString() => 'InstancesOfNodeExpression()';
}

/// `shnex:NodesMatchingExpression`: `[ shnex:nodesMatching <shape> ]`.
final class NodesMatchingNodeExpression extends CompiledNodeExpression {
  /// Creates a [NodesMatchingNodeExpression].
  const NodesMatchingNodeExpression(super.ownerToken, this.shape);

  /// Filter [Shape] tested across candidate focusGraph nodes.
  final Shape shape;

  @override
  IriTerm get functionIri => Shnex.nodesMatchingExpression;

  @override
  String toString() =>
      'NodesMatchingNodeExpression(shape: ${scrubDiagnosticTerm(shape.id)})';
}

/// `shnex:ArgExpression`: `[ shnex:arg <iriOrInt> ]`.
final class ArgNodeExpression extends CompiledNodeExpression {
  /// Creates an IRI-keyed [ArgNodeExpression] for custom named-parameter
  /// functions.
  const ArgNodeExpression.named(super.ownerToken, IriTerm this.parameterIri)
    : argumentIndex = null;

  /// Creates an index-keyed [ArgNodeExpression] for custom list-parameter
  /// functions.
  const ArgNodeExpression.indexed(super.ownerToken, BigInt this.argumentIndex)
    : parameterIri = null;

  /// Named parameter IRI when inside a `sh:NamedParameterExpressionFunction`.
  final IriTerm? parameterIri;

  /// 0-based argument index when inside a `sh:ListParameterExpressionFunction`.
  final BigInt? argumentIndex;

  @override
  IriTerm get functionIri => Shnex.argExpression;

  @override
  String toString() => parameterIri != null
      ? 'ArgNodeExpression(${scrubDiagnosticTerm(parameterIri!)})'
      : 'ArgNodeExpression($argumentIndex)';
}

/// `shnex:conformsToShape ( <nodeExpr> <shapeExpr> )`.
final class ConformsToShapeNodeExpression extends CompiledNodeExpression {
  /// Creates a [ConformsToShapeNodeExpression].
  const ConformsToShapeNodeExpression(
    super.ownerToken, {
    required this.nodeExpr,
    required this.shapeExpr,
  });

  /// Candidate node argument expression (`arg 0`).
  final ShaclNodeExpression nodeExpr;

  /// Target shape IRI argument expression (`arg 1`).
  final ShaclNodeExpression shapeExpr;

  @override
  IriTerm get functionIri => Shnex.conformsToShape;

  @override
  String toString() => 'ConformsToShapeNodeExpression()';
}

/// Compiled call to one of the `77` `sparql:*` list-parameter functions.
///
/// When a `sparql:regex` or `sparql:replace` call supplies constant literal
/// pattern and flag arguments, [cachedRegexOrReplacer] memoizes the compiled
/// automaton lazily on first evaluation so unchosen conditional branches never
/// fail `ShapesGraph.compile`.
final class SparqlFunctionNodeExpression extends CompiledNodeExpression {
  /// Creates a [SparqlFunctionNodeExpression].
  SparqlFunctionNodeExpression(
    super.ownerToken, {
    required this.sparqlFunctionIri,
    required List<ShaclNodeExpression> arguments,
  }) : arguments = List<ShaclNodeExpression>.unmodifiable(arguments);

  /// `sparql:*` function predicate IRI.
  final IriTerm sparqlFunctionIri;

  /// Ordered argument expressions.
  final List<ShaclNodeExpression> arguments;

  /// Lazily populated compiled regex/replacer cache when pattern and flags are
  /// constant literals.
  Object? cachedRegexOrReplacer;

  @override
  IriTerm get functionIri => sparqlFunctionIri;

  @override
  String toString() =>
      'SparqlFunctionNodeExpression('
      '<${scrubDiagnosticIri(sparqlFunctionIri.iri)}>, '
      'arity: ${arguments.length})';
}

/// Call to a W3C SHACL 1.2 Node Expressions §6.1
/// `sh:NamedParameterExpressionFunction`.
final class CustomNamedCallNodeExpression extends CompiledNodeExpression {
  /// Creates a [CustomNamedCallNodeExpression].
  CustomNamedCallNodeExpression(
    super.ownerToken, {
    required this.function,
    required Map<IriTerm, ShaclNodeExpression> suppliedArguments,
    required List<ShaclNodeExpression?> canonicalArgumentsTuple,
  }) : suppliedArguments = Map<IriTerm, ShaclNodeExpression>.unmodifiable(
         suppliedArguments,
       ),
       canonicalArgumentsTuple = List<ShaclNodeExpression?>.unmodifiable(
         canonicalArgumentsTuple,
       );

  /// Target custom named-parameter function IR.
  final NamedCustomFunctionIr function;

  /// Parameter IRI -> supplied expression map bound into `ExpressionScope.namedArgs`.
  final Map<IriTerm, ShaclNodeExpression> suppliedArguments;

  /// Fixed-length argument vector aligned with
  /// [NamedCustomFunctionIr.sortedParameterIris] (`null` for omitted optional
  /// parameters) backing `CustomNamedCallKey`.
  final List<ShaclNodeExpression?> canonicalArgumentsTuple;

  @override
  IriTerm get functionIri => function.functionIri;

  @override
  String toString() =>
      'CustomNamedCallNodeExpression('
      '${scrubDiagnosticTerm(function.functionIri)})';
}

/// Call to a W3C SHACL 1.2 Node Expressions §6.2
/// `sh:ListParameterExpressionFunction`.
final class CustomListCallNodeExpression extends CompiledNodeExpression {
  /// Creates a [CustomListCallNodeExpression].
  CustomListCallNodeExpression(
    super.ownerToken, {
    required this.function,
    required List<ShaclNodeExpression> arguments,
  }) : arguments = List<ShaclNodeExpression>.unmodifiable(arguments);

  /// Target custom list-parameter function IR.
  final ListCustomFunctionIr function;

  /// Ordered argument expressions evaluated in the caller's scope.
  final List<ShaclNodeExpression> arguments;

  @override
  IriTerm get functionIri => function.functionIri;

  @override
  String toString() =>
      'CustomListCallNodeExpression('
      '${scrubDiagnosticTerm(function.functionIri)}, '
      'arity: ${arguments.length})';
}

// ============================================================================
// Full W3C SHACL 1.2 Node Expressions & Dynamic SHACL Compiler Delegate
// ============================================================================

/// W3C SHACL 1.2 Node Expressions and Dynamic SHACL compiler delegate backing
/// `ShapesGraph.compile` and `ShapesGraph.evaluateNodeExpression`.
final class FullExpressionCompilerDelegate
    implements NodeExpressionCompilerDelegate {
  /// Creates a [FullExpressionCompilerDelegate] configured by [options].
  const FullExpressionCompilerDelegate(this.options);

  /// Active compilation options (including [CompileOptions.enableDynamicShacl]).
  final CompileOptions options;

  @override
  bool get isCoreOnly => false;

  @override
  Map<IriTerm, CompiledCustomFunctionIr> discoverCustomFunctions(
    ExpressionCompilerContext ctx,
  ) {
    final g = ctx.graph;
    final bodySubjects = <RdfSubject>{};
    for (final t in g.match(predicate: Shacl.bodyExpression)) {
      bodySubjects.add(t.subject);
    }
    if (bodySubjects.isEmpty) {
      return const <IriTerm, CompiledCustomFunctionIr>{};
    }

    // Track globally reserved key/list predicates (W3C SHACL 1.2 Node
    // Expressions §6.3).
    final claimedPredicates = <IriTerm>{
      ..._kBuiltInNamedKeyPredicates,
      Shnex.conformsToShape,
      Shacl.select,
      Shacl.sparqlExpr,
    };

    bool isReservedPredicate(IriTerm pred) =>
        claimedPredicates.contains(pred) ||
        kKnownSparqlExprTermIris.contains(pred.value);

    // Process subjects in deterministic IRI/BlankNode order.
    final sortedSubjects = bodySubjects.toList()
      ..sort((a, b) => compareCodePoints(a.toString(), b.toString()));

    final out = <IriTerm, CompiledCustomFunctionIr>{};

    for (final subj in sortedSubjects) {
      final isNamedInst = ctx.isShapesGraphInstanceOf(
        subj,
        Shacl.classNamedParameterExpressionFunction,
      );
      final isNamedSub = ctx.isShapesGraphSubClassOf(
        subj,
        Shacl.classNamedParameterExpression,
      );
      final isListInst = ctx.isShapesGraphInstanceOf(
        subj,
        Shacl.classListParameterExpressionFunction,
      );
      final isListSub = ctx.isShapesGraphSubClassOf(
        subj,
        Shacl.classListParameterExpression,
      );

      final looksLikeList =
          (isListInst || isListSub) && !isNamedInst && !isNamedSub;
      final ruleId = looksLikeList
          ? 'CustomListParameterFunction-syntax'
          : 'CustomNamedParameterFunction-syntax';

      if (subj is! IriTerm) {
        throw ShaclIllFormedShapesGraphException(
          'Custom expression function must be an IRI.',
          syntaxRuleId: ruleId,
          subject: subj,
          predicate: Shacl.bodyExpression.iri,
        );
      }

      if ((isNamedInst || isNamedSub) && (isListInst || isListSub)) {
        throw ShaclIllFormedShapesGraphException(
          'Custom expression function cannot be both named-parameter and '
          'list-parameter.',
          syntaxRuleId: 'CustomNamedParameterFunction-syntax',
          subject: subj,
          predicate: Rdf.type.iri,
        );
      }

      final bodies = g.objectsOf(subj, Shacl.bodyExpression).toList();
      if (bodies.length != 1) {
        throw ShaclIllFormedShapesGraphException(
          'Custom expression function must declare exactly one '
          'sh:bodyExpression.',
          syntaxRuleId: ruleId,
          subject: subj,
          predicate: Shacl.bodyExpression.iri,
        );
      }

      if (looksLikeList) {
        if (!isListInst || !isListSub) {
          throw ShaclIllFormedShapesGraphException(
            'sh:ListParameterExpressionFunction must be an instance of '
            'sh:ListParameterExpressionFunction and a subclass of '
            'sh:ListParameterExpression.',
            syntaxRuleId: 'CustomListParameterFunction-syntax',
            subject: subj,
            predicate: Rdf.type.iri,
          );
        }
        if (isReservedPredicate(subj)) {
          throw ShaclIllFormedShapesGraphException(
            'Custom list-parameter function IRI collides with an existing '
            'expression predicate.',
            syntaxRuleId: 'CustomListParameterFunction-syntax',
            subject: subj,
            predicate: Shacl.bodyExpression.iri,
          );
        }
        claimedPredicates.add(subj);
        out[subj] = ListCustomFunctionIr(
          functionIri: subj,
          rawBodyNode: bodies.single,
        );
        continue;
      }

      // Named-parameter custom function (`CustomNamedParameterFunction-syntax`).
      if (!isNamedInst || !isNamedSub) {
        throw ShaclIllFormedShapesGraphException(
          'sh:NamedParameterExpressionFunction must be an instance of '
          'sh:NamedParameterExpressionFunction and a subclass of '
          'sh:NamedParameterExpression.',
          syntaxRuleId: 'CustomNamedParameterFunction-syntax',
          subject: subj,
          predicate: Rdf.type.iri,
        );
      }

      final paramNodes = g.objectsOf(subj, Shacl.parameter).toList();
      if (paramNodes.isEmpty) {
        throw ShaclIllFormedShapesGraphException(
          'sh:NamedParameterExpressionFunction must declare at least one '
          'sh:parameter.',
          syntaxRuleId: 'CustomNamedParameterFunction-syntax',
          subject: subj,
          predicate: Shacl.parameter.iri,
        );
      }

      final allParamIris = <IriTerm>{};
      final keyParamIris = <IriTerm>{};
      final optParamIris = <IriTerm>{};

      for (final pTerm in paramNodes) {
        if (pTerm is! RdfSubject) {
          throw ShaclIllFormedShapesGraphException(
            'sh:parameter value must be an IRI or blank node.',
            syntaxRuleId: 'CustomNamedParameterFunction-syntax',
            subject: subj,
            predicate: Shacl.parameter.iri,
          );
        }
        final paths = g.objectsOf(pTerm, Shacl.path).toList();
        if (paths.length != 1 || paths.single is! IriTerm) {
          throw ShaclIllFormedShapesGraphException(
            'Custom function sh:parameter requires a single IRI sh:path.',
            syntaxRuleId: 'CustomNamedParameterFunction-syntax',
            subject: pTerm,
            predicate: Shacl.path.iri,
          );
        }
        final pathIri = paths.single as IriTerm;
        if (!allParamIris.add(pathIri)) {
          throw ShaclIllFormedShapesGraphException(
            'Duplicate sh:parameter sh:path on custom named function.',
            syntaxRuleId: 'CustomNamedParameterFunction-syntax',
            subject: subj,
            predicate: Shacl.parameter.iri,
          );
        }

        final optVals = g.objectsOf(pTerm, Shacl.optional).toList();
        if (optVals.length > 1) {
          throw ShaclIllFormedShapesGraphException(
            'sh:parameter cannot declare multiple sh:optional values.',
            syntaxRuleId: 'CustomNamedParameterFunction-syntax',
            subject: pTerm,
            predicate: Shacl.optional.iri,
          );
        }
        if (optVals.length == 1) {
          final isOpt = _parseW3cBooleanFlag(
            optVals.single,
            subject: pTerm,
            predicate: Shacl.optional,
            ruleId: 'CustomNamedParameterFunction-syntax',
          );
          if (isOpt) {
            optParamIris.add(pathIri);
          }
        }

        final keyVals = g.objectsOf(pTerm, Shacl.keyParameter).toList();
        if (keyVals.length > 1) {
          throw ShaclIllFormedShapesGraphException(
            'sh:parameter cannot declare multiple sh:keyParameter values.',
            syntaxRuleId: 'CustomNamedParameterFunction-syntax',
            subject: pTerm,
            predicate: Shacl.keyParameter.iri,
          );
        }
        if (keyVals.length == 1) {
          final isKey = _parseW3cBooleanFlag(
            keyVals.single,
            subject: pTerm,
            predicate: Shacl.keyParameter,
            ruleId: 'CustomNamedParameterFunction-syntax',
          );
          if (isKey) {
            keyParamIris.add(pathIri);
          }
        }
      }

      if (keyParamIris.isEmpty) {
        throw ShaclIllFormedShapesGraphException(
          'sh:NamedParameterExpressionFunction must declare at least one '
          'parameter with sh:keyParameter true.',
          syntaxRuleId: 'CustomNamedParameterFunction-syntax',
          subject: subj,
          predicate: Shacl.keyParameter.iri,
        );
      }

      for (final keyIri in keyParamIris) {
        if (isReservedPredicate(keyIri)) {
          throw ShaclIllFormedShapesGraphException(
            'sh:keyParameter ${keyIri.value} collides with an existing '
            'expression key or list-parameter predicate.',
            syntaxRuleId: 'CustomNamedParameterFunction-syntax',
            subject: subj,
            predicate: Shacl.keyParameter.iri,
          );
        }
      }
      claimedPredicates.addAll(keyParamIris);

      final sortedParams = allParamIris.toList()
        ..sort((a, b) => compareCodePoints(a.value, b.value));
      out[subj] = NamedCustomFunctionIr(
        functionIri: subj,
        rawBodyNode: bodies.single,
        sortedParameterIris: sortedParams,
        keyParameterIris: keyParamIris,
        optionalParameterIris: optParamIris,
      );
    }

    return out;
  }

  @override
  void seedReferencedShapes({
    required Graph graph,
    required Iterable<RdfSubject> newlyDiscoveredShapes,
    required bool includeCustomFunctionBodies,
    required Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
    required void Function(RdfSubject shapeSubject, int depth) seedShape,
    required ShaclQuotas quotas,
  }) {
    final visitedExprBlanks = <BlankNode>{};
    final worklist = <(BlankNode, int)>[];

    void enqueueRoot(RdfTerm term, int depth) {
      if (term is BlankNode && visitedExprBlanks.add(term)) {
        worklist.add((term, depth));
      }
    }

    if (includeCustomFunctionBodies) {
      for (final fn in customFunctionsByIri.values) {
        final rawBody = fn.rawBodyNode;
        if (rawBody != null) {
          enqueueRoot(rawBody, 1);
        }
      }
    }

    for (final s in newlyDiscoveredShapes) {
      for (final t in graph.match(subject: s)) {
        final p = t.predicate;
        final o = t.object;
        if (p == Shacl.targetNode ||
            p == Shacl.deactivated ||
            p == Shacl.values ||
            p == Shacl.defaultValue ||
            p == Shacl.expression ||
            p == Shacl.nodeByExpression) {
          enqueueRoot(o, 2);
        } else if (_isEligibleDynamicParameterPredicate(p) && o is BlankNode) {
          if (_isEligibleListParameterPredicate(p) &&
              (graph.objectsOf(o, Rdf.first).isNotEmpty ||
                  graph.objectsOf(o, Rdf.rest).isNotEmpty)) {
            continue;
          }
          enqueueRoot(o, 2);
        }

        // Also seed from reifier `sh:deactivated` expressions on `(s, p, o)`.
        final tt = TripleTerm.from(s, p, o);
        for (final rt in graph.match(predicate: Rdf.reifies, object: tt)) {
          for (final dObj in graph.objectsOf(rt.subject, Shacl.deactivated)) {
            enqueueRoot(dObj, 2);
          }
        }
      }
    }

    while (worklist.isNotEmpty) {
      final (bnode, depth) = worklist.removeLast();
      if (depth > quotas.maxCompileDepth) {
        // Defer exact maxCompileDepth reporting or throw immediately.
        throw ShaclQuotaException(
          'Node expression AST depth ($depth) exceeds '
          'maxCompileDepth (${quotas.maxCompileDepth}).',
          kind: ShaclQuotaKind.maxCompileDepth,
          limit: quotas.maxCompileDepth,
          observed: depth,
        );
      }
      for (final t in graph.match(subject: bnode)) {
        final p = t.predicate;
        final o = t.object;
        if (p == Shnex.pathValues) {
          continue;
        }
        if (_kExpressionShapePredicates.contains(p)) {
          // Leave Literal and TripleTerm arguments unseeded so expression
          // compilation reports the Appendix A `*Expression-syntax` rule ID.
          if (o is RdfSubject) {
            seedShape(o, depth + 1);
          }
          continue;
        }
        if (o is BlankNode && visitedExprBlanks.add(o)) {
          worklist.add((o, depth + 1));
        }
      }
    }
  }

  @override
  void compileCustomFunctionBodies(
    ExpressionCompilerContext ctx,
    Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
  ) {
    if (customFunctionsByIri.isEmpty) {
      return;
    }

    final rawResults =
        <IriTerm, (ShaclNodeExpression, LocalExpressionFacts, Set<IriTerm>)>{};

    for (final fn in customFunctionsByIri.values) {
      final calledCustom = <IriTerm>{};
      final compiled = _compileExpressionIterative(
        ctx,
        fn.rawBodyNode!,
        ownerSubject: fn.functionIri,
        ownerPredicate: Shacl.bodyExpression,
        rootSyntaxRuleId: null,
        calledCustomFunctionsOut: calledCustom,
      );
      rawResults[fn.functionIri] = (
        compiled.expression,
        compiled.facts,
        calledCustom,
      );
    }

    // Reverse Kahn sink peeling over the custom-function call graph: any custom
    // named or list function participating in or reaching a custom-function
    // call cycle gets `hasLocalFailureOp = true` (W3C SHACL 1.2 Node
    // Expressions §6.4).
    final outEdges = <IriTerm, Set<IriTerm>>{};
    final revEdges = <IriTerm, Set<IriTerm>>{};
    for (final e in rawResults.entries) {
      final u = e.key;
      final deps = <IriTerm>{
        for (final v in e.value.$3)
          if (customFunctionsByIri.containsKey(v)) v,
      };
      outEdges[u] = deps;
      for (final v in deps) {
        (revEdges[v] ??= <IriTerm>{}).add(u);
      }
    }

    final remOut = <IriTerm, int>{
      for (final e in outEdges.entries) e.key: e.value.length,
    };
    final sinks = Queue<IriTerm>();
    for (final e in remOut.entries) {
      if (e.value == 0) {
        sinks.addLast(e.key);
      }
    }
    final cycleFreeFuncs = <IriTerm>{};
    while (sinks.isNotEmpty) {
      final v = sinks.removeFirst();
      cycleFreeFuncs.add(v);
      final callers = revEdges[v];
      if (callers != null) {
        for (final u in callers) {
          final next = remOut[u]! - 1;
          remOut[u] = next;
          if (next == 0) {
            sinks.addLast(u);
          }
        }
      }
    }

    // Transitive closure of LocalExpressionFacts over `outEdges` via reverse BFS
    // / reachable walk per custom function.
    for (final fn in customFunctionsByIri.values) {
      final visited = <IriTerm>{fn.functionIri};
      final stack = <IriTerm>[fn.functionIri];
      var hasFailure =
          fn is ListCustomFunctionIr ||
          !cycleFreeFuncs.contains(fn.functionIri);
      var hasNonDet = false;
      var hasDynShape = false;
      final shapes = <Shape>{};
      final preds = <IriTerm>{};

      while (stack.isNotEmpty) {
        final cur = stack.removeLast();
        final local = rawResults[cur]!.$2;
        if (local.hasLocalFailureOp ||
            customFunctionsByIri[cur] is ListCustomFunctionIr ||
            !cycleFreeFuncs.contains(cur)) {
          hasFailure = true;
        }
        if (local.hasLocalNonDetOp) {
          hasNonDet = true;
        }
        if (local.hasDynamicShapeDispatch) {
          hasDynShape = true;
        }
        shapes.addAll(local.referencedShapes);
        preds.addAll(local.derivedPredicates);

        final callees = outEdges[cur];
        if (callees != null) {
          for (final callee in callees) {
            if (visited.add(callee)) {
              stack.add(callee);
            }
          }
        }
      }

      final body = rawResults[fn.functionIri]!.$1;
      fn.sealBody(
        body,
        LocalExpressionFacts(
          hasLocalFailureOp: hasFailure,
          hasLocalNonDetOp: hasNonDet,
          hasDynamicShapeDispatch: hasDynShape,
          referencedShapes: shapes.isEmpty
              ? const <Shape>{}
              : Set<Shape>.unmodifiable(shapes),
          derivedPredicates: preds.isEmpty
              ? const <IriTerm>{}
              : Set<IriTerm>.unmodifiable(preds),
        ),
      );
    }

    // Second pass to merge `fn.closedFacts` into any custom function body's
    // call expressions is already reflected by `fn.closedFacts` itself!
  }

  @override
  CompiledExpressionResult compileExpressionSlot(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject ownerSubject,
    required IriTerm predicate,
    required bool isDeactivatedSlot,
  }) {
    final res = _compileExpressionIterative(
      ctx,
      exprNode,
      ownerSubject: ownerSubject,
      ownerPredicate: predicate,
      rootSyntaxRuleId: isDeactivatedSlot ? 'deactivated-datatype' : null,
    );
    if (isDeactivatedSlot) {
      final expr = res.expression;
      if (expr is IriNodeExpression ||
          expr is TripleTermNodeExpression ||
          expr is EmptyNodeExpression ||
          expr is ListNodeExpression ||
          (expr is LiteralNodeExpression &&
              expr.literal != _kTrueBoolean &&
              expr.literal != _kFalseBoolean)) {
        throw ShaclIllFormedShapesGraphException(
          'sh:deactivated expression cannot statically evaluate to a non-{true, '
          'false} term.',
          syntaxRuleId: 'deactivated-datatype',
          subject: ownerSubject,
          predicate: predicate.iri,
        );
      }
    }
    return res;
  }

  @override
  CompiledExpressionConstraintResult compileExpressionConstraint(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject shapeId,
  }) {
    final res = _compileExpressionIterative(
      ctx,
      exprNode,
      ownerSubject: shapeId,
      ownerPredicate: Shacl.expression,
      rootSyntaxRuleId: 'expression-scope',
    );
    InMemoryGraph? cbdSnapshot;
    BlankNode? rootBlank;
    if (exprNode is BlankNode) {
      rootBlank = exprNode;
      final snap = InMemoryGraph();
      copyBlankNodeCbd(
        ctx.graph,
        exprNode,
        snap,
        onTripleCopied: ctx.chargeCopiedCbdTriple,
      );
      if (snap.isNotEmpty) {
        cbdSnapshot = snap;
      }
    }
    final sourceConstraint = createExpressionSourceConstraint(
      expression: res.expression,
      cbdGraph: cbdSnapshot,
      rootBlankNode: rootBlank,
    );
    return CompiledExpressionConstraintResult(
      res.expression,
      sourceConstraint,
      res.facts,
    );
  }

  @override
  CompiledExpressionResult compileNodeByExpressionConstraint(
    ExpressionCompilerContext ctx,
    RdfTerm exprNode, {
    required RdfSubject shapeId,
  }) => _compileExpressionIterative(
    ctx,
    exprNode,
    ownerSubject: shapeId,
    ownerPredicate: Shacl.nodeByExpression,
    rootSyntaxRuleId: 'nodeByExpression-scope',
  );

  @override
  CompiledExpressionResult? tryCompileDynamicParameter(
    ExpressionCompilerContext ctx,
    BlankNode blankNode, {
    required RdfSubject shapeId,
    required IriTerm predicate,
    required String coreSyntaxRuleId,
  }) {
    final outgoing = ctx.graph.match(subject: blankNode).toList();
    for (final t in outgoing) {
      if (t.predicate == Shacl.select ||
          t.predicate == Shacl.sparqlExpr ||
          (t.predicate == Rdf.type &&
              (t.object == Shacl.selectExpression ||
                  t.object == Shacl.sparqlExprExpression))) {
        throw ShaclUnsupportedProfileException(
          'SPARQL expression in constraint parameter requires SHACL 1.2 '
          'SPARQL profile.',
          profile: ShaclExtensionProfile.sparql,
          subject: shapeId,
          predicate: predicate.iri,
        );
      }
    }

    if (!options.enableDynamicShacl) {
      final hasExprPred = outgoing.any(
        (t) => ctx.isNodeExpressionPredicate(t.predicate),
      );
      if (!hasExprPred) {
        return null;
      }
      // Validate expression syntax first so malformed expressions report
      // ShaclIllFormedShapesGraphException while well-formed expressions report
      // ShaclUnsupportedProfileException(profile: dynamicShacl).
      _compileExpressionIterative(
        ctx,
        blankNode,
        ownerSubject: shapeId,
        ownerPredicate: predicate,
        rootSyntaxRuleId: coreSyntaxRuleId,
      );
      throw ShaclUnsupportedProfileException(
        'Dynamic expression-valued constraint parameter requires '
        'CompileOptions(enableDynamicShacl: true).',
        profile: ShaclExtensionProfile.dynamicShacl,
        subject: shapeId,
        predicate: predicate.iri,
      );
    }

    return _compileExpressionIterative(
      ctx,
      blankNode,
      ownerSubject: shapeId,
      ownerPredicate: predicate,
      rootSyntaxRuleId: coreSyntaxRuleId,
    );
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
    final standaloneOwner = expressionNode is RdfSubject
        ? expressionNode
        : BlankNode('standaloneExprRoot');
    final ctx = ExpressionCompilerContext(
      graph: expressionGraph,
      ownerToken: ownerToken,
      quotas: quotas,
      onWarning: onWarning,
      isNodeExpressionPredicate: isNodeExpressionPredicate,
      isShapesGraphInstanceOf: (_, _) => false,
      isShapesGraphSubClassOf: (_, _) => false,
      readShaclList: readShaclList,
      compilePath: compilePath,
      resolveShape: resolveOrCompileShape,
      recordVisitedExpressionBlankNode: onExpressionBlankNodeVisited,
      chargeCopiedCbdTriple: () {},
      markUsedCoreEmptyBlankNodeFallback: () {},
      customFunctionsByIri: customFunctionsByIri,
    );
    return _compileExpressionIterative(
      ctx,
      expressionNode,
      ownerSubject: standaloneOwner,
      ownerPredicate: Shacl.expression,
      rootSyntaxRuleId: null,
    ).expression;
  }

  // ==========================================================================
  // Iterative O(1)-Stack Post-Order Expression Compiler (`35` Appendix A Rules)
  // ==========================================================================

  /// Compiles the node-expression DAG rooted at [rootNode] iteratively in
  /// post-order while detecting blank-node cycles and accumulating
  /// [LocalExpressionFacts].
  CompiledExpressionResult _compileExpressionIterative(
    ExpressionCompilerContext ctx,
    RdfTerm rootNode, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String? rootSyntaxRuleId,
    Set<IriTerm>? calledCustomFunctionsOut,
  }) {
    final g = ctx.graph;
    final quotas = ctx.quotas;

    // Memoize compiled BlankNode sub-expressions within this compile call so
    // shared intra-expression DAGs compile once while openAncestors catches
    // structural blank-node AST cycles (`_:e1 shnex:distinct _:e1`).
    final compiledMemo = <BlankNode, CompiledExpressionResult>{};
    final openAncestors = <BlankNode>{};

    final frameStack = <_ExprCompileFrame>[
      _ExprCompileFrame.enter(
        rootNode,
        depth: 1,
        ownerSubject: ownerSubject,
        ownerPredicate: ownerPredicate,
        enclosingRuleId: rootSyntaxRuleId,
      ),
    ];
    final resultStack = <CompiledExpressionResult>[];

    while (frameStack.isNotEmpty) {
      final frame = frameStack.removeLast();
      if (!frame.isEnter) {
        final built = frame.assemble!(resultStack);
        final bnode = frame.memoNode;
        if (bnode != null) {
          openAncestors.remove(bnode);
          compiledMemo[bnode] = built;
        }
        resultStack.add(built);
        continue;
      }

      if (frame.depth > quotas.maxCompileDepth) {
        throw ShaclQuotaException(
          'Node expression AST depth (${frame.depth}) exceeds '
          'maxCompileDepth (${quotas.maxCompileDepth}).',
          kind: ShaclQuotaKind.maxCompileDepth,
          limit: quotas.maxCompileDepth,
          observed: frame.depth,
        );
      }

      final node = frame.node;
      if (node is IriTerm) {
        resultStack.add(
          CompiledExpressionResult(
            IriNodeExpression(node),
            LocalExpressionFacts.empty,
          ),
        );
        continue;
      }
      if (node is Literal) {
        resultStack.add(
          CompiledExpressionResult(
            LiteralNodeExpression(node),
            LocalExpressionFacts.empty,
          ),
        );
        continue;
      }
      if (node is TripleTerm) {
        resultStack.add(
          CompiledExpressionResult(
            TripleTermNodeExpression(node),
            LocalExpressionFacts.empty,
          ),
        );
        continue;
      }

      final bnode = node as BlankNode;
      ctx.recordVisitedExpressionBlankNode(bnode);

      final cached = compiledMemo[bnode];
      if (cached != null) {
        resultStack.add(cached);
        continue;
      }

      final outgoing = g.match(subject: bnode).toList();
      if (outgoing.isEmpty) {
        resultStack.add(
          const CompiledExpressionResult(
            EmptyNodeExpression(),
            LocalExpressionFacts.empty,
          ),
        );
        continue;
      }

      // Check SPARQL profile predicates first (`sh:select`, `sh:sparqlExpr`).
      for (final t in outgoing) {
        if (t.predicate == Shacl.select ||
            t.predicate == Shacl.sparqlExpr ||
            (t.predicate == Rdf.type &&
                (t.object == Shacl.selectExpression ||
                    t.object == Shacl.sparqlExprExpression))) {
          throw ShaclUnsupportedProfileException(
            'SPARQL node expression requires SHACL 1.2 SPARQL profile.',
            profile: ShaclExtensionProfile.sparql,
            subject: bnode,
            predicate: t.predicate.iri,
          );
        }
      }

      // Identify all candidate expression functions matching `bnode`'s
      // outgoing predicates.
      final matched = _matchExpressionFunctions(
        outgoing,
        ctx.customFunctionsByIri,
      );
      if (matched.isEmpty) {
        throw ShaclIllFormedShapesGraphException(
          'Blank node does not match any valid SHACL 1.2 node expression '
          'function.',
          syntaxRuleId: frame.enclosingRuleId,
          subject: bnode,
          predicate: frame.ownerPredicate.iri,
        );
      }
      if (matched.length > 1) {
        matched.sort(
          (a, b) => compareCodePoints(a.functionIri.value, b.functionIri.value),
        );
        throw ShaclIllFormedShapesGraphException(
          'Blank node matches multiple expression functions '
          '(${matched.map((m) => m.functionIri.value).join(', ')}).',
          syntaxRuleId: matched.first.syntaxRuleId,
          subject: bnode,
          predicate: frame.ownerPredicate.iri,
        );
      }

      final match = matched.single;
      if (openAncestors.contains(bnode)) {
        throw ShaclIllFormedShapesGraphException(
          'Recursive blank-node node expression cycle.',
          syntaxRuleId: match.syntaxRuleId,
          subject: bnode,
          predicate: frame.ownerPredicate.iri,
        );
      }
      openAncestors.add(bnode);

      _scheduleMatchedExpression(
        ctx,
        bnode,
        outgoing,
        match,
        depth: frame.depth,
        frameStack: frameStack,
        calledCustomFunctionsOut: calledCustomFunctionsOut,
      );
    }

    return resultStack.single;
  }

  /// Matches the outgoing predicates in [outgoing] against all built-in
  /// `shnex:*`, `sparql:*`, and [customFunctionsByIri] key/function predicates.
  List<_MatchedFunction> _matchExpressionFunctions(
    List<Triple> outgoing,
    Map<IriTerm, CompiledCustomFunctionIr> customFunctionsByIri,
  ) {
    final preds = <IriTerm>{for (final t in outgoing) t.predicate};
    final matched = <_MatchedFunction>[];

    // 1. Built-in named-parameter functions (23).
    if (preds.contains(Rdf.first) || preds.contains(Rdf.rest)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.listExpr,
          functionIri: Shnex.listExpression,
          syntaxRuleId: 'ListExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.var_)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.varExpr,
          functionIri: Shnex.varExpression,
          syntaxRuleId: 'VarExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.pathValues)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.pathValuesExpr,
          functionIri: Shnex.pathValuesExpression,
          syntaxRuleId: 'PathValuesExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.exists)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.existsExpr,
          functionIri: Shnex.existsExpression,
          syntaxRuleId: 'ExistsExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.if_)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.ifExpr,
          functionIri: Shnex.ifExpression,
          syntaxRuleId: 'IfExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.distinct)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.distinctExpr,
          functionIri: Shnex.distinctExpression,
          syntaxRuleId: 'DistinctExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.intersection)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.intersectionExpr,
          functionIri: Shnex.intersectionExpression,
          syntaxRuleId: 'IntersectionExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.concat)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.concatExpr,
          functionIri: Shnex.concatExpression,
          syntaxRuleId: 'ConcatExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.remove)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.removeExpr,
          functionIri: Shnex.removeExpression,
          syntaxRuleId: 'RemoveExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.filterShape)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.filterShapeExpr,
          functionIri: Shnex.filterShapeExpression,
          syntaxRuleId: 'FilterShapeExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.limit)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.limitExpr,
          functionIri: Shnex.limitExpression,
          syntaxRuleId: 'LimitExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.offset)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.offsetExpr,
          functionIri: Shnex.offsetExpression,
          syntaxRuleId: 'OffsetExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.orderBy)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.orderByExpr,
          functionIri: Shnex.orderByExpression,
          syntaxRuleId: 'OrderByExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.flatMap)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.flatMapExpr,
          functionIri: Shnex.flatMapExpression,
          syntaxRuleId: 'FlatMapExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.findFirst)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.findFirstExpr,
          functionIri: Shnex.findFirstExpression,
          syntaxRuleId: 'FindFirstExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.matchAll)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.matchAllExpr,
          functionIri: Shnex.matchAllExpression,
          syntaxRuleId: 'MatchAllExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.count)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.countExpr,
          functionIri: Shnex.countExpression,
          syntaxRuleId: 'CountExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.min)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.minExpr,
          functionIri: Shnex.minExpression,
          syntaxRuleId: 'MinExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.max)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.maxExpr,
          functionIri: Shnex.maxExpression,
          syntaxRuleId: 'MaxExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.sum)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.sumExpr,
          functionIri: Shnex.sumExpression,
          syntaxRuleId: 'SumExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.instancesOf)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.instancesOfExpr,
          functionIri: Shnex.instancesOfExpression,
          syntaxRuleId: 'InstancesOfExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.nodesMatching)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.nodesMatchingExpr,
          functionIri: Shnex.nodesMatchingExpression,
          syntaxRuleId: 'NodesMatchingExpression-syntax',
        ),
      );
    }
    if (preds.contains(Shnex.arg)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.argExpr,
          functionIri: Shnex.argExpression,
          syntaxRuleId: 'ArgExpression-syntax',
        ),
      );
    }

    // 2. Built-in list-parameter functions (`shnex:conformsToShape` + 77 `sparql:*`).
    if (preds.contains(Shnex.conformsToShape)) {
      matched.add(
        _MatchedFunction(
          kind: _MatchedKind.conformsToShapeExpr,
          functionIri: Shnex.conformsToShape,
          syntaxRuleId: 'ConformsToShapeExpression-syntax',
        ),
      );
    }
    for (final p in preds) {
      if (kKnownSparqlExprTermIris.contains(p.value)) {
        matched.add(
          _MatchedFunction(
            kind: _MatchedKind.sparqlExpr,
            functionIri: p,
            syntaxRuleId: 'sparql-syntax',
          ),
        );
      }
    }

    // 3. Custom named-parameter and list-parameter functions.
    for (final fn in customFunctionsByIri.values) {
      if (fn is ListCustomFunctionIr) {
        if (preds.contains(fn.functionIri)) {
          matched.add(
            _MatchedFunction(
              kind: _MatchedKind.customListExpr,
              functionIri: fn.functionIri,
              syntaxRuleId: 'CustomListParameterExpression-syntax',
              customFunction: fn,
            ),
          );
        }
      } else if (fn is NamedCustomFunctionIr) {
        var anyKey = false;
        for (final k in fn.keyParameterIris) {
          if (preds.contains(k)) {
            anyKey = true;
            break;
          }
        }
        if (anyKey) {
          matched.add(
            _MatchedFunction(
              kind: _MatchedKind.customNamedExpr,
              functionIri: fn.functionIri,
              syntaxRuleId: 'CustomNamedParameterExpression-syntax',
              customFunction: fn,
            ),
          );
        }
      }
    }

    return matched;
  }

  /// Validates syntax for [match] on [bnode], pushes an exit assembly frame onto
  /// [frameStack], and schedules any child expression operands in reverse order.
  void _scheduleMatchedExpression(
    ExpressionCompilerContext ctx,
    BlankNode bnode,
    List<Triple> outgoing,
    _MatchedFunction match, {
    required int depth,
    required List<_ExprCompileFrame> frameStack,
    required Set<IriTerm>? calledCustomFunctionsOut,
  }) {
    final g = ctx.graph;
    final token = ctx.ownerToken;
    final ruleId = match.syntaxRuleId;

    Map<IriTerm, RdfTerm> extractNamedParams({
      required Set<IriTerm> mandatory,
      Set<IriTerm> optional = const <IriTerm>{},
    }) {
      final map = <IriTerm, RdfTerm>{};
      for (final t in outgoing) {
        final p = t.predicate;
        if (!mandatory.contains(p) && !optional.contains(p)) {
          throw ShaclIllFormedShapesGraphException(
            'Unexpected parameter predicate ${p.value} on node expression.',
            syntaxRuleId: ruleId,
            subject: bnode,
            predicate: p.iri,
          );
        }
        if (map.containsKey(p)) {
          throw ShaclIllFormedShapesGraphException(
            'Duplicate parameter ${p.value} on node expression.',
            syntaxRuleId: ruleId,
            subject: bnode,
            predicate: p.iri,
          );
        }
        map[p] = t.object;
      }
      for (final req in mandatory) {
        if (!map.containsKey(req)) {
          throw ShaclIllFormedShapesGraphException(
            'Missing mandatory parameter ${req.value} on node expression.',
            syntaxRuleId: ruleId,
            subject: bnode,
            predicate: req.iri,
          );
        }
      }
      return map;
    }

    List<RdfTerm> extractListCallArguments(IriTerm expectedPred) {
      if (outgoing.length != 1 || outgoing.single.predicate != expectedPred) {
        throw ShaclIllFormedShapesGraphException(
          'List-parameter expression must have exactly one outgoing triple.',
          syntaxRuleId: ruleId,
          subject: bnode,
          predicate: expectedPred.iri,
        );
      }
      final obj = outgoing.single.object;
      // Section 3.2.2 ordered 3-step argument list parsing:
      // (1) rdf:nil -> 0 arguments.
      if (obj == Rdf.nil) {
        return ctx.readShaclList(
          Rdf.nil,
          ownerSubject: bnode,
          ownerPredicate: expectedPred,
          listRuleId: ruleId,
        );
      }
      // (2) BlankNode carrying rdf:first or rdf:rest -> SHACL-list of args.
      if (obj is BlankNode &&
          (g.objectsOf(obj, Rdf.first).isNotEmpty ||
              g.objectsOf(obj, Rdf.rest).isNotEmpty)) {
        return _readStrictExpressionShaclList(
          ctx,
          obj,
          ownerSubject: bnode,
          ownerPredicate: expectedPred,
          listRuleId: ruleId,
        );
      }
      // (3) 1-argument shorthand node expression.
      return <RdfTerm>[obj];
    }

    void pushChildren(List<RdfTerm> childNodes, IriTerm viaPredicate) {
      for (var i = childNodes.length - 1; i >= 0; i--) {
        frameStack.add(
          _ExprCompileFrame.enter(
            childNodes[i],
            depth: depth + 1,
            ownerSubject: bnode,
            ownerPredicate: viaPredicate,
            enclosingRuleId: ruleId,
          ),
        );
      }
    }

    CompiledExpressionResult popOne(List<CompiledExpressionResult> stack) =>
        stack.removeLast();

    (List<ShaclNodeExpression>, LocalExpressionFacts) popMany(
      List<CompiledExpressionResult> stack,
      int count,
    ) {
      if (count == 0) {
        return (const <ShaclNodeExpression>[], LocalExpressionFacts.empty);
      }
      final start = stack.length - count;
      final exprs = <ShaclNodeExpression>[];
      var facts = LocalExpressionFacts.empty;
      for (var i = start; i < stack.length; i++) {
        exprs.add(stack[i].expression);
        facts = facts.merge(stack[i].facts);
      }
      stack.removeRange(start, stack.length);
      return (exprs, facts);
    }

    switch (match.kind) {
      case _MatchedKind.listExpr:
        final members = _readStrictExpressionShaclList(
          ctx,
          bnode,
          ownerSubject: bnode,
          ownerPredicate: Rdf.first,
          listRuleId: 'ListExpression-syntax',
        );
        if (members.isEmpty) {
          throw ShaclIllFormedShapesGraphException(
            'shnex:ListExpression must be a non-empty SHACL list.',
            syntaxRuleId: 'ListExpression-syntax',
            subject: bnode,
            predicate: Rdf.first.iri,
          );
        }
        for (final m in members) {
          if (m is BlankNode) {
            throw ShaclIllFormedShapesGraphException(
              'shnex:ListExpression members must be constant IRI, Literal, or '
              'TripleTerm node expressions.',
              syntaxRuleId: 'ListExpression-syntax',
              subject: bnode,
              predicate: Rdf.first.iri,
            );
          }
        }
        frameStack.add(
          _ExprCompileFrame.exit(
            bnode,
            (_) => CompiledExpressionResult(
              ListNodeExpression(token, members),
              LocalExpressionFacts.empty,
            ),
          ),
        );

      case _MatchedKind.varExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.var_});
        final varTerm = params[Shnex.var_]!;
        if (varTerm is! Literal ||
            varTerm.datatype != Xsd.string ||
            !XsdDatatypes.string.isValidLexical(varTerm.lexicalForm) ||
            varTerm.lexicalForm.isEmpty) {
          throw ShaclIllFormedShapesGraphException(
            'shnex:var must be a non-empty xsd:string literal.',
            syntaxRuleId: 'VarExpression-syntax',
            subject: bnode,
            predicate: Shnex.var_.iri,
          );
        }
        final varName = varTerm.lexicalForm;
        final facts = varName == 'focusNode'
            ? const LocalExpressionFacts(hasLocalFailureOp: true)
            : LocalExpressionFacts.empty;
        frameStack.add(
          _ExprCompileFrame.exit(
            bnode,
            (_) => CompiledExpressionResult(
              VarNodeExpression(token, varName),
              facts,
            ),
          ),
        );

      case _MatchedKind.pathValuesExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.pathValues},
          optional: <IriTerm>{Shnex.focusNode},
        );
        final compiledPath = ctx.compilePath(
          params[Shnex.pathValues]!,
          ownerSubject: bnode,
          ownerPredicate: Shnex.pathValues,
          nonSubjectRuleId: 'PathValuesExpression-syntax',
        );
        final focusObj = params[Shnex.focusNode];
        final baseFacts = LocalExpressionFacts(
          // Both explicit `shnex:focusNode` (>= 2 nodes -> failure) and
          // implicit focusNode (`focusNode == null` -> failure) may fail.
          hasLocalFailureOp: true,
          derivedPredicates: compiledPath is PredicatePath
              ? Set<IriTerm>.unmodifiable(<IriTerm>{compiledPath.predicate})
              : const <IriTerm>{},
        );
        if (focusObj == null) {
          frameStack.add(
            _ExprCompileFrame.exit(
              bnode,
              (_) => CompiledExpressionResult(
                PathValuesNodeExpression(token, path: compiledPath),
                baseFacts,
              ),
            ),
          );
        } else {
          frameStack.add(
            _ExprCompileFrame.exit(bnode, (st) {
              final child = popOne(st);
              return CompiledExpressionResult(
                PathValuesNodeExpression(
                  token,
                  path: compiledPath,
                  focusNodeExpr: child.expression,
                ),
                baseFacts.merge(child.facts),
              );
            }),
          );
          pushChildren(<RdfTerm>[focusObj], Shnex.focusNode);
        }

      case _MatchedKind.existsExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.exists});
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              ExistsNodeExpression(token, child.expression),
              child.facts,
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.exists]!], Shnex.exists);

      case _MatchedKind.ifExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.if_},
          optional: <IriTerm>{Shnex.then, Shnex.else_},
        );
        final hasThen = params.containsKey(Shnex.then);
        final hasElse = params.containsKey(Shnex.else_);
        if (!hasThen && !hasElse) {
          throw ShaclIllFormedShapesGraphException(
            'shnex:IfExpression requires at least one of shnex:then or '
            'shnex:else.',
            syntaxRuleId: 'IfExpression-syntax',
            subject: bnode,
            predicate: Shnex.if_.iri,
          );
        }
        final children = <RdfTerm>[
          params[Shnex.if_]!,
          if (hasThen) params[Shnex.then]!,
          if (hasElse) params[Shnex.else_]!,
        ];
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, children.length);
            var idx = 0;
            final cond = exprs[idx++];
            final thenE = hasThen ? exprs[idx++] : null;
            final elseE = hasElse ? exprs[idx++] : null;
            return CompiledExpressionResult(
              IfNodeExpression(
                token,
                condition: cond,
                thenExpr: thenE,
                elseExpr: elseE,
              ),
              facts,
            );
          }),
        );
        pushChildren(children, Shnex.if_);

      case _MatchedKind.distinctExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.distinct});
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              DistinctNodeExpression(token, child.expression),
              child.facts,
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.distinct]!], Shnex.distinct);

      case _MatchedKind.intersectionExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.intersection},
        );
        final listObj = params[Shnex.intersection]!;
        final members = _readOperandShaclList(
          ctx,
          listObj,
          ownerSubject: bnode,
          ownerPredicate: Shnex.intersection,
          listRuleId: 'IntersectionExpression-syntax',
        );
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, members.length);
            return CompiledExpressionResult(
              IntersectionNodeExpression(token, exprs),
              facts,
            );
          }),
        );
        pushChildren(members, Shnex.intersection);

      case _MatchedKind.concatExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.concat});
        final listObj = params[Shnex.concat]!;
        final members = _readOperandShaclList(
          ctx,
          listObj,
          ownerSubject: bnode,
          ownerPredicate: Shnex.concat,
          listRuleId: 'ConcatExpression-syntax',
        );
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, members.length);
            return CompiledExpressionResult(
              ConcatNodeExpression(token, exprs),
              facts,
            );
          }),
        );
        pushChildren(members, Shnex.concat);

      case _MatchedKind.removeExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.remove, Shnex.nodes},
        );
        final children = <RdfTerm>[params[Shnex.nodes]!, params[Shnex.remove]!];
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, 2);
            return CompiledExpressionResult(
              RemoveNodeExpression(
                token,
                nodesExpr: exprs[0],
                removeExpr: exprs[1],
              ),
              facts,
            );
          }),
        );
        pushChildren(children, Shnex.remove);

      case _MatchedKind.filterShapeExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.filterShape, Shnex.nodes},
        );
        final shape = ctx.resolveShape(
          params[Shnex.filterShape]!,
          ownerSubject: bnode,
          ownerPredicate: Shnex.filterShape,
          syntaxRuleId: 'FilterShapeExpression-syntax',
        );
        final shapeFacts = LocalExpressionFacts(
          referencedShapes: Set<Shape>.unmodifiable(<Shape>{shape}),
        );
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              FilterShapeNodeExpression(
                token,
                shape: shape,
                nodesExpr: child.expression,
              ),
              shapeFacts.merge(child.facts),
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.nodes]!], Shnex.nodes);

      case _MatchedKind.limitExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.limit, Shnex.nodes},
        );
        final limitVal = _parseNonNegativeInteger(
          params[Shnex.limit]!,
          subject: bnode,
          predicate: Shnex.limit,
          ruleId: 'LimitExpression-syntax',
        );
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              LimitNodeExpression(
                token,
                limit: limitVal,
                nodesExpr: child.expression,
              ),
              child.facts,
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.nodes]!], Shnex.nodes);

      case _MatchedKind.offsetExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.offset, Shnex.nodes},
        );
        final offsetVal = _parseNonNegativeInteger(
          params[Shnex.offset]!,
          subject: bnode,
          predicate: Shnex.offset,
          ruleId: 'OffsetExpression-syntax',
        );
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              OffsetNodeExpression(
                token,
                offset: offsetVal,
                nodesExpr: child.expression,
              ),
              child.facts,
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.nodes]!], Shnex.nodes);

      case _MatchedKind.orderByExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.orderBy, Shnex.nodes},
          optional: <IriTerm>{Shnex.desc},
        );
        var descending = false;
        if (params.containsKey(Shnex.desc)) {
          descending = _parseW3cBooleanFlag(
            params[Shnex.desc]!,
            subject: bnode,
            predicate: Shnex.desc,
            ruleId: 'OrderByExpression-syntax',
          );
        }
        final children = <RdfTerm>[
          params[Shnex.nodes]!,
          params[Shnex.orderBy]!,
        ];
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, 2);
            return CompiledExpressionResult(
              OrderByNodeExpression(
                token,
                nodesExpr: exprs[0],
                orderByExpr: exprs[1],
                descending: descending,
              ),
              facts,
            );
          }),
        );
        pushChildren(children, Shnex.orderBy);

      case _MatchedKind.flatMapExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.flatMap},
          optional: <IriTerm>{Shnex.nodes},
        );
        final nodesObj = params[Shnex.nodes];
        if (nodesObj == null) {
          const implicitFocusFacts = LocalExpressionFacts(
            hasLocalFailureOp: true,
          );
          frameStack.add(
            _ExprCompileFrame.exit(bnode, (st) {
              final fm = popOne(st);
              return CompiledExpressionResult(
                FlatMapNodeExpression(token, flatMapExpr: fm.expression),
                implicitFocusFacts.merge(fm.facts),
              );
            }),
          );
          pushChildren(<RdfTerm>[params[Shnex.flatMap]!], Shnex.flatMap);
        } else {
          final children = <RdfTerm>[nodesObj, params[Shnex.flatMap]!];
          frameStack.add(
            _ExprCompileFrame.exit(bnode, (st) {
              final (exprs, facts) = popMany(st, 2);
              return CompiledExpressionResult(
                FlatMapNodeExpression(
                  token,
                  nodesExpr: exprs[0],
                  flatMapExpr: exprs[1],
                ),
                facts,
              );
            }),
          );
          pushChildren(children, Shnex.flatMap);
        }

      case _MatchedKind.findFirstExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.findFirst},
          optional: <IriTerm>{Shnex.nodes},
        );
        final shape = ctx.resolveShape(
          params[Shnex.findFirst]!,
          ownerSubject: bnode,
          ownerPredicate: Shnex.findFirst,
          syntaxRuleId: 'FindFirstExpression-syntax',
        );
        final nodesObj = params[Shnex.nodes];
        final baseFacts = LocalExpressionFacts(
          hasLocalFailureOp: nodesObj == null,
          referencedShapes: Set<Shape>.unmodifiable(<Shape>{shape}),
        );
        if (nodesObj == null) {
          frameStack.add(
            _ExprCompileFrame.exit(
              bnode,
              (_) => CompiledExpressionResult(
                FindFirstNodeExpression(token, shape: shape),
                baseFacts,
              ),
            ),
          );
        } else {
          frameStack.add(
            _ExprCompileFrame.exit(bnode, (st) {
              final child = popOne(st);
              return CompiledExpressionResult(
                FindFirstNodeExpression(
                  token,
                  shape: shape,
                  nodesExpr: child.expression,
                ),
                baseFacts.merge(child.facts),
              );
            }),
          );
          pushChildren(<RdfTerm>[nodesObj], Shnex.nodes);
        }

      case _MatchedKind.matchAllExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.matchAll},
          optional: <IriTerm>{Shnex.nodes},
        );
        final shape = ctx.resolveShape(
          params[Shnex.matchAll]!,
          ownerSubject: bnode,
          ownerPredicate: Shnex.matchAll,
          syntaxRuleId: 'MatchAllExpression-syntax',
        );
        final nodesObj = params[Shnex.nodes];
        final baseFacts = LocalExpressionFacts(
          hasLocalFailureOp: nodesObj == null,
          referencedShapes: Set<Shape>.unmodifiable(<Shape>{shape}),
        );
        if (nodesObj == null) {
          frameStack.add(
            _ExprCompileFrame.exit(
              bnode,
              (_) => CompiledExpressionResult(
                MatchAllNodeExpression(token, shape: shape),
                baseFacts,
              ),
            ),
          );
        } else {
          frameStack.add(
            _ExprCompileFrame.exit(bnode, (st) {
              final child = popOne(st);
              return CompiledExpressionResult(
                MatchAllNodeExpression(
                  token,
                  shape: shape,
                  nodesExpr: child.expression,
                ),
                baseFacts.merge(child.facts),
              );
            }),
          );
          pushChildren(<RdfTerm>[nodesObj], Shnex.nodes);
        }

      case _MatchedKind.countExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.count});
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              CountNodeExpression(token, child.expression),
              child.facts,
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.count]!], Shnex.count);

      case _MatchedKind.minExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.min});
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              MinNodeExpression(token, child.expression),
              child.facts,
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.min]!], Shnex.min);

      case _MatchedKind.maxExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.max});
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              MaxNodeExpression(token, child.expression),
              child.facts,
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.max]!], Shnex.max);

      case _MatchedKind.sumExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.sum});
        const sumFacts = LocalExpressionFacts(hasLocalFailureOp: true);
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              SumNodeExpression(token, child.expression),
              sumFacts.merge(child.facts),
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.sum]!], Shnex.sum);

      case _MatchedKind.instancesOfExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.instancesOf},
        );
        const instFacts = LocalExpressionFacts(hasLocalFailureOp: true);
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final child = popOne(st);
            return CompiledExpressionResult(
              InstancesOfNodeExpression(token, child.expression),
              instFacts.merge(child.facts),
            );
          }),
        );
        pushChildren(<RdfTerm>[params[Shnex.instancesOf]!], Shnex.instancesOf);

      case _MatchedKind.nodesMatchingExpr:
        final params = extractNamedParams(
          mandatory: <IriTerm>{Shnex.nodesMatching},
        );
        final shape = ctx.resolveShape(
          params[Shnex.nodesMatching]!,
          ownerSubject: bnode,
          ownerPredicate: Shnex.nodesMatching,
          syntaxRuleId: 'NodesMatchingExpression-syntax',
        );
        final shapeFacts = LocalExpressionFacts(
          referencedShapes: Set<Shape>.unmodifiable(<Shape>{shape}),
        );
        frameStack.add(
          _ExprCompileFrame.exit(
            bnode,
            (_) => CompiledExpressionResult(
              NodesMatchingNodeExpression(token, shape),
              shapeFacts,
            ),
          ),
        );

      case _MatchedKind.argExpr:
        final params = extractNamedParams(mandatory: <IriTerm>{Shnex.arg});
        final argObj = params[Shnex.arg]!;
        if (argObj is IriTerm) {
          frameStack.add(
            _ExprCompileFrame.exit(
              bnode,
              (_) => CompiledExpressionResult(
                ArgNodeExpression.named(token, argObj),
                LocalExpressionFacts.empty,
              ),
            ),
          );
        } else if (argObj is Literal && argObj.datatype == Xsd.integer) {
          final idx = XsdDatatypes.integer.tryDecode(argObj.lexicalForm);
          if (idx == null) {
            throw ShaclIllFormedShapesGraphException(
              'shnex:arg integer literal is ill-typed.',
              syntaxRuleId: 'ArgExpression-syntax',
              subject: bnode,
              predicate: Shnex.arg.iri,
            );
          }
          frameStack.add(
            _ExprCompileFrame.exit(
              bnode,
              (_) => CompiledExpressionResult(
                ArgNodeExpression.indexed(token, idx),
                LocalExpressionFacts.empty,
              ),
            ),
          );
        } else {
          throw ShaclIllFormedShapesGraphException(
            'shnex:arg value must be an IRI or xsd:integer literal.',
            syntaxRuleId: 'ArgExpression-syntax',
            subject: bnode,
            predicate: Shnex.arg.iri,
          );
        }

      case _MatchedKind.conformsToShapeExpr:
        final args = extractListCallArguments(Shnex.conformsToShape);
        if (args.length != 2) {
          throw ShaclIllFormedShapesGraphException(
            'shnex:conformsToShape requires exactly 2 arguments.',
            syntaxRuleId: 'ConformsToShapeExpression-syntax',
            subject: bnode,
            predicate: Shnex.conformsToShape.iri,
          );
        }
        const ctsFacts = LocalExpressionFacts(
          hasLocalFailureOp: true,
          hasDynamicShapeDispatch: true,
        );
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, 2);
            return CompiledExpressionResult(
              ConformsToShapeNodeExpression(
                token,
                nodeExpr: exprs[0],
                shapeExpr: exprs[1],
              ),
              ctsFacts.merge(facts),
            );
          }),
        );
        pushChildren(args, Shnex.conformsToShape);

      case _MatchedKind.sparqlExpr:
        final pred = match.functionIri;
        final args = extractListCallArguments(pred);
        final bounds = _kSparqlFunctionArityBounds[pred.value]!;
        if (args.length < bounds.$1 ||
            (bounds.$2 != null && args.length > bounds.$2!)) {
          throw ShaclIllFormedShapesGraphException(
            'Invalid argument count (${args.length}) for ${pred.value}.',
            syntaxRuleId: 'sparql-syntax',
            subject: bnode,
            predicate: pred.iri,
          );
        }
        final isNonDet =
            pred == SparqlExpr.rand ||
            pred == SparqlExpr.uuid ||
            pred == SparqlExpr.struuid ||
            pred == SparqlExpr.bnode;
        final sparqlFacts = LocalExpressionFacts(
          hasLocalFailureOp: true,
          hasLocalNonDetOp: isNonDet,
        );
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, args.length);
            return CompiledExpressionResult(
              SparqlFunctionNodeExpression(
                token,
                sparqlFunctionIri: pred,
                arguments: exprs,
              ),
              sparqlFacts.merge(facts),
            );
          }),
        );
        pushChildren(args, pred);

      case _MatchedKind.customListExpr:
        final fn = match.customFunction! as ListCustomFunctionIr;
        calledCustomFunctionsOut?.add(fn.functionIri);
        final args = extractListCallArguments(fn.functionIri);
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, args.length);
            final callFacts = const LocalExpressionFacts(
              hasLocalFailureOp: true,
            ).merge(fn.closedFacts).merge(facts);
            return CompiledExpressionResult(
              CustomListCallNodeExpression(
                token,
                function: fn,
                arguments: exprs,
              ),
              callFacts,
            );
          }),
        );
        pushChildren(args, fn.functionIri);

      case _MatchedKind.customNamedExpr:
        final fn = match.customFunction! as NamedCustomFunctionIr;
        calledCustomFunctionsOut?.add(fn.functionIri);
        final mandatory = <IriTerm>{
          for (final p in fn.sortedParameterIris)
            if (!fn.optionalParameterIris.contains(p)) p,
        };
        final params = extractNamedParams(
          mandatory: mandatory,
          optional: fn.optionalParameterIris,
        );
        final presentKeys = <IriTerm>[];
        final childTerms = <RdfTerm>[];
        for (final p in fn.sortedParameterIris) {
          final v = params[p];
          if (v != null) {
            presentKeys.add(p);
            childTerms.add(v);
          }
        }
        frameStack.add(
          _ExprCompileFrame.exit(bnode, (st) {
            final (exprs, facts) = popMany(st, childTerms.length);
            final suppliedMap = <IriTerm, ShaclNodeExpression>{
              for (var i = 0; i < presentKeys.length; i++)
                presentKeys[i]: exprs[i],
            };
            final canonicalTuple = <ShaclNodeExpression?>[
              for (final p in fn.sortedParameterIris) suppliedMap[p],
            ];
            return CompiledExpressionResult(
              CustomNamedCallNodeExpression(
                token,
                function: fn,
                suppliedArguments: suppliedMap,
                canonicalArgumentsTuple: canonicalTuple,
              ),
              fn.closedFacts.merge(facts),
            );
          }),
        );
        pushChildren(childTerms, fn.functionIri);
    }
  }

  /// Reads an RDF list for `shnex:intersection` / `shnex:concat` (`rdf:nil` is
  /// valid -> `const []`), recording visited blank-node list cells and
  /// rejecting extra predicates on list spine cells.
  static List<RdfTerm> _readOperandShaclList(
    ExpressionCompilerContext ctx,
    RdfTerm head, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String listRuleId,
  }) {
    if (head == Rdf.nil) {
      return ctx.readShaclList(
        Rdf.nil,
        ownerSubject: ownerSubject,
        ownerPredicate: ownerPredicate,
        listRuleId: listRuleId,
      );
    }
    if (head is! BlankNode) {
      throw ShaclIllFormedShapesGraphException(
        'Expected SHACL list for ${ownerPredicate.value}.',
        syntaxRuleId: listRuleId,
        subject: ownerSubject,
        predicate: ownerPredicate.iri,
      );
    }
    return _readStrictExpressionShaclList(
      ctx,
      head,
      ownerSubject: ownerSubject,
      ownerPredicate: ownerPredicate,
      listRuleId: listRuleId,
    );
  }

  /// Reads a non-empty blank-node `SHACL-list` while verifying every spine cell
  /// is a `BlankNode` with zero extra predicates beyond `rdf:first` and
  /// `rdf:rest`, recording each cell as a visited expression blank node.
  static List<RdfTerm> _readStrictExpressionShaclList(
    ExpressionCompilerContext ctx,
    BlankNode head, {
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String listRuleId,
  }) {
    final g = ctx.graph;
    final cells = <RdfSubject>[];
    final items = ctx.readShaclList(
      head,
      ownerSubject: ownerSubject,
      ownerPredicate: ownerPredicate,
      listRuleId: listRuleId,
      onCellVisited: cells.add,
    );
    for (final cell in cells) {
      if (cell is! BlankNode || g.match(subject: cell).length != 2) {
        throw ShaclIllFormedShapesGraphException(
          'Expression SHACL list cell must be a blank node carrying only '
          'rdf:first and rdf:rest.',
          syntaxRuleId: listRuleId,
          subject: cell,
          predicate: ownerPredicate.iri,
        );
      }
      ctx.recordVisitedExpressionBlankNode(cell);
    }
    return items;
  }

  /// Parses [term] as an `xsd:integer` literal `>= 0` (`shnex:limit`,
  /// `shnex:offset`), throwing [ShaclIllFormedShapesGraphException] with
  /// [ruleId] otherwise.
  static BigInt _parseNonNegativeInteger(
    RdfTerm term, {
    required RdfSubject subject,
    required IriTerm predicate,
    required String ruleId,
  }) {
    if (term is Literal && term.datatype == Xsd.integer) {
      final v = XsdDatatypes.integer.tryDecode(term.lexicalForm);
      if (v != null && v >= BigInt.zero) {
        return v;
      }
    }
    throw ShaclIllFormedShapesGraphException(
      '${predicate.value} must be an xsd:integer literal >= 0.',
      syntaxRuleId: ruleId,
      subject: subject,
      predicate: predicate.iri,
    );
  }

  /// Validates [term] as a lexically valid `xsd:boolean` literal and returns
  /// `true` iff `term == Literal.boolean(true)` per W3C SHACL 1.2 Core §1.2.
  static bool _parseW3cBooleanFlag(
    RdfTerm term, {
    required RdfSubject subject,
    required IriTerm predicate,
    required String ruleId,
  }) {
    if (term is Literal &&
        term.datatype == Xsd.boolean &&
        XsdDatatypes.boolean.isValidLexical(term.lexicalForm)) {
      return term == _kTrueBoolean;
    }
    throw ShaclIllFormedShapesGraphException(
      '${predicate.value} must be a valid xsd:boolean literal.',
      syntaxRuleId: ruleId,
      subject: subject,
      predicate: predicate.iri,
    );
  }

  /// Whether [p] is one of the `8` Core constraint parameters that accept an
  /// RDF list statically and an expression blank node under Dynamic SHACL.
  static bool _isEligibleListParameterPredicate(IriTerm p) =>
      p == Shacl.class_ ||
      p == Shacl.datatype ||
      p == Shacl.nodeKind ||
      p == Shacl.rootClass ||
      p == Shacl.uniqueValuesFor ||
      p == Shacl.in_ ||
      p == Shacl.languageIn ||
      p == Shacl.ignoredProperties;

  /// Whether [p] is one of the `28` Core constraint parameters eligible for
  /// expression-valued arguments under W3C SHACL 1.2 Node Expressions §8.
  static bool _isEligibleDynamicParameterPredicate(IriTerm p) =>
      _isEligibleListParameterPredicate(p) ||
      p == Shacl.minCount ||
      p == Shacl.maxCount ||
      p == Shacl.minExclusive ||
      p == Shacl.minInclusive ||
      p == Shacl.maxExclusive ||
      p == Shacl.maxInclusive ||
      p == Shacl.minLength ||
      p == Shacl.maxLength ||
      p == Shacl.pattern ||
      p == Shacl.flags ||
      p == Shacl.singleLine ||
      p == Shacl.uniqueLang ||
      p == Shacl.minListLength ||
      p == Shacl.maxListLength ||
      p == Shacl.uniqueMembers ||
      p == Shacl.qualifiedMinCount ||
      p == Shacl.qualifiedMaxCount ||
      p == Shacl.qualifiedValueShapesDisjoint ||
      p == Shacl.reificationRequired ||
      p == Shacl.closed;
}

/// Discriminant identifying which W3C SHACL 1.2 node-expression form a blank
/// node's outgoing predicates match.
enum _MatchedKind {
  listExpr,
  varExpr,
  pathValuesExpr,
  existsExpr,
  ifExpr,
  distinctExpr,
  intersectionExpr,
  concatExpr,
  removeExpr,
  filterShapeExpr,
  limitExpr,
  offsetExpr,
  orderByExpr,
  flatMapExpr,
  findFirstExpr,
  matchAllExpr,
  countExpr,
  minExpr,
  maxExpr,
  sumExpr,
  instancesOfExpr,
  nodesMatchingExpr,
  argExpr,
  conformsToShapeExpr,
  sparqlExpr,
  customListExpr,
  customNamedExpr,
}

/// Candidate node-expression function matched by a blank node's outgoing
/// predicates during expression compilation.
final class _MatchedFunction {
  const _MatchedFunction({
    required this.kind,
    required this.functionIri,
    required this.syntaxRuleId,
    this.customFunction,
  });

  /// Matched expression category.
  final _MatchedKind kind;

  /// Canonical function or expression-class IRI used for deterministic
  /// ambiguity sorting and diagnostics.
  final IriTerm functionIri;

  /// W3C SHACL 1.2 Node Expressions Appendix A syntax rule identifier reported
  /// on validation errors.
  final String syntaxRuleId;

  /// Resolved custom function metadata when [kind] is
  /// [_MatchedKind.customListExpr] or [_MatchedKind.customNamedExpr].
  final CompiledCustomFunctionIr? customFunction;
}

/// Explicit enter/exit work-stack frame driving iterative post-order node
/// expression compilation in
/// [FullExpressionCompilerDelegate._compileExpressionIterative].
final class _ExprCompileFrame {
  const _ExprCompileFrame._({
    required this.isEnter,
    required this.node,
    required this.depth,
    required this.ownerSubject,
    required this.ownerPredicate,
    required this.enclosingRuleId,
    this.memoNode,
    this.assemble,
  });

  /// Creates an entry frame to inspect and expand [node] at AST [depth].
  factory _ExprCompileFrame.enter(
    RdfTerm node, {
    required int depth,
    required RdfSubject ownerSubject,
    required IriTerm ownerPredicate,
    required String? enclosingRuleId,
  }) => _ExprCompileFrame._(
    isEnter: true,
    node: node,
    depth: depth,
    ownerSubject: ownerSubject,
    ownerPredicate: ownerPredicate,
    enclosingRuleId: enclosingRuleId,
  );

  /// Creates a post-order exit frame that pops compiled child results and
  /// memoizes the assembled expression under [memoNode].
  factory _ExprCompileFrame.exit(
    BlankNode memoNode,
    CompiledExpressionResult Function(List<CompiledExpressionResult>) assemble,
  ) => _ExprCompileFrame._(
    isEnter: false,
    node: memoNode,
    depth: 0,
    ownerSubject: memoNode,
    ownerPredicate: Shacl.expression,
    enclosingRuleId: null,
    memoNode: memoNode,
    assemble: assemble,
  );

  /// Whether this frame is descending into [node] (`true`) or assembling its
  /// compiled children on exit (`false`).
  final bool isEnter;

  /// Target RDF term being compiled.
  final RdfTerm node;

  /// 1-based AST nesting depth checked against [ShaclQuotas.maxCompileDepth].
  final int depth;

  /// Enclosing subject reported in syntax diagnostics.
  final RdfSubject ownerSubject;

  /// Enclosing predicate reported in syntax diagnostics.
  final IriTerm ownerPredicate;

  /// Fallback syntax rule identifier when [node] matches zero expression forms.
  final String? enclosingRuleId;

  /// Blank node to remove from `openAncestors` and memoize on exit.
  final BlankNode? memoNode;

  /// Post-order assembly closure invoked when [isEnter] is `false`.
  final CompiledExpressionResult Function(List<CompiledExpressionResult>)?
  assemble;
}
