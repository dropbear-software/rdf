/// Runtime expression-kernel contract, variable and argument scopes, cycle
/// detection keys, and Core-only expression kernel.
///
/// Routing expression evaluation and dynamic constraint execution through
/// [NodeExpressionRuntimeKernel] and [ValidationRunHost] decouples
/// `validation_engine.dart` from the full Node Expressions, SPARQL built-in
/// function, and cryptographic digest evaluators so Core-only builds
/// (`ShapesGraph.compileCore`) omit those subsystems.
library;

import 'dart:math' show Random;

import 'package:rdf_dart/rdf_dart.dart';

import '../compiler/shapes_compiler.dart';
import '../exception.dart';
import '../model/shacl_ast.dart';
import '../model/validation_report.dart';
import '../quotas.dart';
import 'entailment_contract.dart';
import 'path_evaluator.dart';

/// Sentinel stack depth (`2^30 - 1`) indicating that an evaluation outcome did
/// not encounter any active open-ancestor cycle back-edge.
const int kNoCycleTaint = 0x3FFFFFFF;

/// Immutable structural tuple wrapper around `List<T>` with element-wise
/// equality and precomputed hash code.
///
/// Used in [EvaluationCycleKey] variants and dynamic `sh:uniqueValuesFor`
/// index cache keys.
final class ValueTuple<T> {
  /// Creates an immutable [ValueTuple] wrapping [items].
  ValueTuple(List<T> items)
    : items = items.isEmpty ? const <Never>[] : List<T>.unmodifiable(items),
      _hash = Object.hashAll(items);

  /// Immutable ordered elements.
  final List<T> items;

  /// Precomputed structural hash code across [items].
  final int _hash;

  @override
  int get hashCode => _hash;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! ValueTuple ||
        _hash != other._hash ||
        items.length != other.items.length) {
      return false;
    }
    for (var i = 0; i < items.length; i++) {
      if (items[i] != other.items[i]) {
        return false;
      }
    }
    return true;
  }
}

/// Immutable variable or custom-function parameter binding scope threaded
/// through node-expression evaluation.
sealed class ExpressionScope {
  const ExpressionScope();

  /// Empty binding scope `{}`.
  ///
  /// Used for `sh:targetNode`, `sh:deactivated`, `sh:values`,
  /// `sh:defaultValue`, `sh:nodeByExpression`, Dynamic SHACL parameters, and
  /// `[ shnex:arg <paramIri> ]` evaluations inside named-parameter custom
  /// functions.
  static const ExpressionScope empty = _EmptyExpressionScope();

  /// Creates a variable-binding scope (`sh:expression` `{'value': v}` or a
  /// caller-supplied standalone `scope` map).
  factory ExpressionScope.vars(Map<String, RdfTerm> variables) =>
      variables.isEmpty
      ? empty
      : VarsExpressionScope(Map<String, RdfTerm>.unmodifiable(variables));

  /// Creates a named-parameter custom function argument scope.
  factory ExpressionScope.namedArgs(
    Map<IriTerm, ShaclNodeExpression> arguments,
  ) => NamedArgsExpressionScope(
    Map<IriTerm, ShaclNodeExpression>.unmodifiable(arguments),
  );

  /// Creates a list-parameter custom function evaluated-argument scope.
  factory ExpressionScope.listArgs(List<RdfTerm> arguments) =>
      ListArgsExpressionScope(
        arguments.isEmpty
            ? const <RdfTerm>[]
            : List<RdfTerm>.unmodifiable(arguments),
      );
}

/// Singleton empty [ExpressionScope] implementation.
final class _EmptyExpressionScope extends ExpressionScope {
  const _EmptyExpressionScope();
}

/// Variable-binding [ExpressionScope] (`shnex:var` lookup).
final class VarsExpressionScope extends ExpressionScope {
  /// Creates a [VarsExpressionScope].
  const VarsExpressionScope(this.variables);

  /// Bound variable names (excluding reserved `'focusNode'`).
  final Map<String, RdfTerm> variables;
}

/// Custom named-parameter function [ExpressionScope] (`shnex:arg <iri>`).
final class NamedArgsExpressionScope extends ExpressionScope {
  /// Creates a [NamedArgsExpressionScope].
  const NamedArgsExpressionScope(this.arguments);

  /// Supplied argument ASTs keyed by declared `sh:parameter / sh:path` IRI.
  final Map<IriTerm, ShaclNodeExpression> arguments;
}

/// Custom list-parameter function [ExpressionScope] (`shnex:arg n`).
final class ListArgsExpressionScope extends ExpressionScope {
  /// Creates a [ListArgsExpressionScope].
  const ListArgsExpressionScope(this.arguments);

  /// Evaluated single-node arguments in positional order `0 .. k - 1`.
  final List<RdfTerm> arguments;
}

/// Per-activation blank-node table backing 1-argument `sparql:bnode(label)`.
///
/// Shared across intra-expression operators within one expression activation,
/// and minted freshly on every root expression evaluation and per input element
/// of `shnex:flatMap` and `shnex:orderBy`.
final class ExpressionActivationFrame {
  /// Creates a fresh [ExpressionActivationFrame] with lazy map allocation.
  ExpressionActivationFrame();

  /// Lazily allocated `label -> BlankNode` map for this activation frame.
  Map<String, BlankNode>? _bnodesByLabel;

  /// Returns the frame-scoped [BlankNode] for [label], allocating the backing
  /// map only on the first 1-argument `sparql:bnode` call.
  BlankNode bnodeForLabel(String label) =>
      (_bnodesByLabel ??= <String, BlankNode>{}).putIfAbsent(
        label,
        BlankNode.new,
      );
}

/// Sealed value-equatable cycle-detection key tracked on the active evaluation
/// spine.
///
/// Covers shape conformance, target resolution, derived/default property
/// evaluation, shape or reifier `sh:deactivated` evaluation, and custom named-
/// or list-parameter expression function calls.
sealed class EvaluationCycleKey {
  const EvaluationCycleKey();
}

/// Shape conformance cycle key (`(shape.id, focusNode)`).
final class ShapeConformanceKey extends EvaluationCycleKey {
  /// Creates a [ShapeConformanceKey].
  const ShapeConformanceKey(this.shapeId, this.focusNode);

  /// Evaluated shape identifier.
  final RdfSubject shapeId;

  /// Evaluated focus node.
  final RdfTerm focusNode;

  @override
  int get hashCode => Object.hash(ShapeConformanceKey, shapeId, focusNode);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ShapeConformanceKey &&
          shapeId == other.shapeId &&
          focusNode == other.focusNode);
}

/// Shape target-resolution cycle key (`targetNodes(shapeId)`).
final class TargetResolutionKey extends EvaluationCycleKey {
  /// Creates a [TargetResolutionKey].
  const TargetResolutionKey(this.shapeId);

  /// Target-bearing shape identifier.
  final RdfSubject shapeId;

  @override
  int get hashCode => Object.hash(TargetResolutionKey, shapeId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TargetResolutionKey && shapeId == other.shapeId);
}

/// Derived/default property-shape evaluation cycle key (`sh:values` when
/// `!isDefaultValue`, `sh:defaultValue` when `isDefaultValue`).
final class PropertyValuesKey extends EvaluationCycleKey {
  /// Creates a [PropertyValuesKey].
  const PropertyValuesKey(
    this.propertyShapeId,
    this.focusNode, {
    required this.isDefaultValue,
  });

  /// Property shape identifier.
  final RdfSubject propertyShapeId;

  /// Focus node being evaluated.
  final RdfTerm focusNode;

  /// `false` for `sh:values`, `true` for `sh:defaultValue`.
  final bool isDefaultValue;

  @override
  int get hashCode => Object.hash(
    PropertyValuesKey,
    propertyShapeId,
    focusNode,
    isDefaultValue,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PropertyValuesKey &&
          propertyShapeId == other.propertyShapeId &&
          focusNode == other.focusNode &&
          isDefaultValue == other.isDefaultValue);
}

/// Shape-level (`owner = shape.id, overrideIndex = -1`) or reifier-level
/// (`owner = compiledConstraint, overrideIndex >= 0`) `sh:deactivated` cycle
/// key.
final class DeactivatedKey extends EvaluationCycleKey {
  /// Creates a [DeactivatedKey].
  const DeactivatedKey(this.owner, this.overrideIndex, this.focusNode);

  /// `RdfSubject` shape ID (when `overrideIndex == -1`) or
  /// `CompiledCoreConstraint` instance (when `overrideIndex >= 0`).
  final Object owner;

  /// `-1` for shape-level `sh:deactivated`, or 0-based index into
  /// `constraint.deactivatedOverrides`.
  final int overrideIndex;

  /// Candidate focus node.
  final RdfTerm focusNode;

  @override
  int get hashCode =>
      Object.hash(DeactivatedKey, owner, overrideIndex, focusNode);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DeactivatedKey &&
          owner == other.owner &&
          overrideIndex == other.overrideIndex &&
          focusNode == other.focusNode);
}

/// Custom `sh:ListParameterExpressionFunction` active-call cycle key.
final class CustomListCallKey extends EvaluationCycleKey {
  /// Creates a [CustomListCallKey].
  const CustomListCallKey(this.functionIri, this.focusNode, this.arguments);

  /// Custom list-parameter function IRI.
  final IriTerm functionIri;

  /// Active `focusNode` (`null` when unbound).
  final RdfTerm? focusNode;

  /// Structural tuple of evaluated single-node positional arguments.
  final ValueTuple<RdfTerm> arguments;

  @override
  int get hashCode =>
      Object.hash(CustomListCallKey, functionIri, focusNode, arguments);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CustomListCallKey &&
          functionIri == other.functionIri &&
          focusNode == other.focusNode &&
          arguments == other.arguments);
}

/// Custom `sh:NamedParameterExpressionFunction` active-call cycle key.
final class CustomNamedCallKey extends EvaluationCycleKey {
  /// Creates a [CustomNamedCallKey].
  const CustomNamedCallKey(
    this.functionIri,
    this.focusNode,
    this.boundArguments,
  );

  /// Custom named-parameter function IRI.
  final IriTerm functionIri;

  /// Active `focusNode` (`null` when unbound).
  final RdfTerm? focusNode;

  /// Fixed-length structural tuple aligned with canonical sorted declared
  /// parameter IRIs (`null` for omitted optional parameters).
  final ValueTuple<ShaclNodeExpression?> boundArguments;

  @override
  int get hashCode =>
      Object.hash(CustomNamedCallKey, functionIri, focusNode, boundArguments);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CustomNamedCallKey &&
          functionIri == other.functionIri &&
          focusNode == other.focusNode &&
          boundArguments == other.boundArguments);
}

/// Three-valued conformance outcome (`conforming`, `nonConforming`, or
/// `evaluationFailure`).
final class ConformanceOutcome {
  const ConformanceOutcome._({
    required this.conforms,
    required this.failureTrace,
    required this.failureReason,
    required this.details,
    required this.minCycleDepth,
  });

  /// Creates a conforming outcome.
  factory ConformanceOutcome.conforming({int minCycleDepth = kNoCycleTaint}) =>
      ConformanceOutcome._(
        conforms: true,
        failureTrace: null,
        failureReason: null,
        details: const <ValidationResult>[],
        minCycleDepth: minCycleDepth,
      );

  /// Creates a non-conforming outcome with optional `sh:detail` [details].
  factory ConformanceOutcome.nonConforming({
    List<ValidationResult> details = const <ValidationResult>[],
    int minCycleDepth = kNoCycleTaint,
  }) => ConformanceOutcome._(
    conforms: false,
    failureTrace: null,
    failureReason: null,
    details: details.isEmpty
        ? const <ValidationResult>[]
        : List<ValidationResult>.unmodifiable(details),
    minCycleDepth: minCycleDepth,
  );

  /// Creates a 3-valued `evaluationFailure` outcome.
  factory ConformanceOutcome.failure(
    List<ShaclEvaluationFrame> trace, {
    required int minCycleDepth,
    String? reason,
  }) => ConformanceOutcome._(
    conforms: false,
    failureTrace: trace,
    failureReason: reason,
    details: const <ValidationResult>[],
    minCycleDepth: minCycleDepth,
  );

  /// Whether the focus node conformed.
  final bool conforms;

  /// Non-null elided trace when this outcome is `evaluationFailure`.
  final List<ShaclEvaluationFrame>? failureTrace;

  /// Optional scrubbed failure reason message.
  final String? failureReason;

  /// Nested `sh:detail` child results when `includeDetails` is `true`.
  final List<ValidationResult> details;

  /// Minimum active-spine depth of any cycle back-edge encountered
  /// ([kNoCycleTaint] when untainted).
  final int minCycleDepth;

  /// Whether this outcome is `evaluationFailure`.
  bool get isFailure => failureTrace != null;

  /// Returns a copy with [minCycleDepth] reset to [kNoCycleTaint].
  ConformanceOutcome withoutCycleTaint() => ConformanceOutcome._(
    conforms: conforms,
    failureTrace: failureTrace,
    failureReason: failureReason,
    details: details,
    minCycleDepth: kNoCycleTaint,
  );
}

/// Generic 3-valued outcome (`ok(T)` or `evaluationFailure`) propagating
/// [minCycleDepth] across expression, target, and derived-property tasks.
final class EvalOutcome<T> {
  const EvalOutcome._({
    required this._value,
    required this.failureTrace,
    required this.failureReason,
    required this.minCycleDepth,
  });

  /// Creates a successful [EvalOutcome] yielding [value].
  factory EvalOutcome.ok(T value, {int minCycleDepth = kNoCycleTaint}) =>
      EvalOutcome<T>._(
        value: value,
        failureTrace: null,
        failureReason: null,
        minCycleDepth: minCycleDepth,
      );

  /// Creates a 3-valued `evaluationFailure` [EvalOutcome].
  factory EvalOutcome.failure(
    List<ShaclEvaluationFrame> trace, {
    required int minCycleDepth,
    String? reason,
  }) => EvalOutcome<T>._(
    value: null,
    failureTrace: trace,
    failureReason: reason,
    minCycleDepth: minCycleDepth,
  );

  final T? _value;

  /// Yielded value (`valid` iff [isSuccess] is `true`).
  T get value => _value as T;

  /// Non-null elided evaluation trace on `evaluationFailure`.
  final List<ShaclEvaluationFrame>? failureTrace;

  /// Optional scrubbed failure reason message.
  final String? failureReason;

  /// Minimum active-spine depth of any cycle back-edge encountered
  /// ([kNoCycleTaint] when untainted).
  final int minCycleDepth;

  /// Whether this outcome represents `evaluationFailure`.
  bool get isFailure => failureTrace != null;

  /// Whether this outcome succeeded.
  bool get isSuccess => failureTrace == null;
}

/// Resumable heap-allocated instruction on [ValidationRunHost]'s LIFO task
/// stack (`0` recursive Dart calls).
abstract interface class RunTask {
  /// Executes one bounded non-recursive step against [host].
  void step(ValidationRunHost host);
}

/// Lightweight continuation [RunTask] invoking [_fn].
final class CallbackRunTask implements RunTask {
  /// Creates a [CallbackRunTask].
  const CallbackRunTask(this._fn);

  /// Zero-argument continuation callback executed on [step].
  final void Function() _fn;

  @override
  void step(ValidationRunHost host) => _fn();
}

/// Host execution services exposed by `_ValidationRun` to
/// [NodeExpressionRuntimeKernel] tasks.
abstract interface class ValidationRunHost {
  /// Compiled shapes-graph intermediate representation.
  CompiledShapesGraphIr get ir;

  /// Effective data/focus graph.
  Graph get dataGraph;

  /// Caller-supplied runtime options.
  ValidationOptions get options;

  /// Active runtime resource ceilings.
  ShaclQuotas get quotas;

  /// Whether `rdf:nil` has zero outgoing `rdf:first` / `rdf:rest` triples in
  /// [dataGraph].
  bool get rdfNilClean;

  /// Run-pinned `sparql:now` timestamp.
  XsdDateTime get effectiveNow;

  /// Run-pinned `sparql:now` RDF [Literal].
  Literal get effectiveNowLiteral;

  /// Run-pinned `Random` generator for `rand`, `uuid`, and `struuid`.
  Random get effectiveRandom;

  /// Optional base IRI from `options.baseIri`.
  Iri? get baseIri;

  /// Assigns or looks up a monotonic per-run integer ID for [bnode] (backing
  /// transitive `BlankNode` ordering in `compareSparqlOrderBy`).
  int blankNodeEncounterId(BlankNode bnode);

  /// Charges [delta] abstract evaluation steps against
  /// `quotas.maxEvaluationSteps`.
  void chargeSteps([int delta = 1]);

  /// Pushes [task] onto the LIFO work stack.
  void pushTask(RunTask task);

  /// Returns the 0-based open-spine depth of [key] if currently active, or
  /// `null` otherwise.
  int? lookupOpenCycleDepth(EvaluationCycleKey key);

  /// Enforces `quotas.maxActiveRecursionDepth`, records [key] and [rawFrame] on
  /// the active evaluation spine, and returns its 0-based spine depth.
  int pushCycleFrame(EvaluationCycleKey key, RawEvaluationFrame rawFrame);

  /// Pops the top active frame matching [key] from the evaluation spine.
  void popCycleFrame(EvaluationCycleKey key);

  /// Builds an elided `<= 64`-frame [ShaclEvaluationFrame] trace from the
  /// current open spine plus optional [leafFrame].
  List<ShaclEvaluationFrame> buildCurrentFailureTrace([
    RawEvaluationFrame? leafFrame,
  ]);

  /// Computes and memoizes `{c | c rdfs:subClassOf* superClass}`.
  Set<RdfTerm> subClassesOf(RdfTerm superClass);

  /// Creates a zero-`HashSet` lazy streamer over distinct `subjects U objects`
  /// in [dataGraph] (charging `1` step per candidate).
  RdfTerm? Function() createDistinctGraphNodeStreamer();

  /// Pushes a nested 3-valued shape conformance check for `(shape, focusNode)`.
  void pushConformanceProbe(
    Shape shape,
    RdfTerm focusNode,
    void Function(ConformanceOutcome outcome) onOutcome,
  );

  /// Pushes Core §6.9.3.1 / Node Expressions §4.1.4 derived-property resolution
  /// for `(focusNode, predicate)`.
  void pushResolvePredicatePropertyValues(
    RdfTerm focusNode,
    IriTerm predicate, {
    required RdfSubject? enclosingShapeId,
    required void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete,
  });

  /// Looks up a dynamic regex/replacer entry in the per-run `64`-entry LRU
  /// cache, refreshing its recency on hit.
  T? lookupRegexCache<T extends Object>(Object key);

  /// Inserts [compiled] into the per-run `64`-entry regex LRU cache and charges
  /// [estimatedStates] against `quotas.maxEvaluationSteps`.
  void storeRegexCache(
    Object key,
    Object compiled, {
    required int estimatedStates,
  });
}

/// Strategy interface decoupling `validation_engine.dart` from W3C SHACL 1.2
/// Node Expressions, `sparql:*` built-in functions, and Dynamic SHACL
/// constraint evaluators.
abstract interface class NodeExpressionRuntimeKernel {
  /// Whether this kernel supports only SHACL 1.2 Core constant and empty
  /// expressions.
  bool get isCoreOnly;

  /// Pushes iterative evaluation of [expression] onto [host]'s task stack.
  void pushEvaluateExpression(
    ValidationRunHost host,
    ShaclNodeExpression expression, {
    required RdfTerm? focusNode,
    required ExpressionScope scope,
    required ExpressionActivationFrame activationFrame,
    required RdfSubject? enclosingShapeId,
    Iri? slotPredicate,
    required void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete,
  });

  /// Pushes evaluation of a W3C SHACL 1.2 Node Expressions §7 (`sh:expression`,
  /// `sh:nodeByExpression`) or §8 ([DynamicCoreConstraint]) constraint onto
  /// [host].
  void pushExtensionOrDynamicConstraint(
    ValidationRunHost host, {
    required CompiledCoreConstraint constraint,
    required Shape shape,
    required RdfTerm focusNode,
    required List<RdfTerm> valueNodes,
    required Set<RdfTerm> valueNodeSet,
    required void Function(ValidationResult result) emitResult,
    required void Function(int cycleDepth) recordCycleDepth,
    required void Function(
      List<ShaclEvaluationFrame> trace,
      int cycleDepth,
      String? reason,
    )
    recordFailure,
    required void Function(
      Shape valueShape,
      bool disjoint,
      List<Shape> siblingShapes,
      BigInt? minCount,
      BigInt? maxCount,
    )
    pushQualifiedCountDelegate,
    required void Function(NodeShape reifierShape, bool reificationRequired)
    pushReifierShapeDelegate,
    required void Function(List<IriTerm> properties) pushUniqueValuesDelegate,
  });
}

/// Minimal [NodeExpressionRuntimeKernel] for W3C SHACL 1.2 Core-only builds
/// (`ShapesGraph.compileCore`).
///
/// Evaluates constant IRI, literal, and empty node expressions synchronously
/// without linking the Node Expressions or SPARQL function evaluators.
final class CoreOnlyExpressionKernel implements NodeExpressionRuntimeKernel {
  /// Creates a `const` [CoreOnlyExpressionKernel].
  const CoreOnlyExpressionKernel();

  @override
  bool get isCoreOnly => true;

  @override
  void pushEvaluateExpression(
    ValidationRunHost host,
    ShaclNodeExpression expression, {
    required RdfTerm? focusNode,
    required ExpressionScope scope,
    required ExpressionActivationFrame activationFrame,
    required RdfSubject? enclosingShapeId,
    Iri? slotPredicate,
    required void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete,
  }) {
    host.chargeSteps();
    final terms = evaluateCoreNodeExpression(expression)
        .toList(growable: false);
    host.pushTask(CallbackRunTask(() => onComplete(EvalOutcome.ok(terms))));
  }

  @override
  void pushExtensionOrDynamicConstraint(
    ValidationRunHost host, {
    required CompiledCoreConstraint constraint,
    required Shape shape,
    required RdfTerm focusNode,
    required List<RdfTerm> valueNodes,
    required Set<RdfTerm> valueNodeSet,
    required void Function(ValidationResult result) emitResult,
    required void Function(int cycleDepth) recordCycleDepth,
    required void Function(
      List<ShaclEvaluationFrame> trace,
      int cycleDepth,
      String? reason,
    )
    recordFailure,
    required void Function(
      Shape valueShape,
      bool disjoint,
      List<Shape> siblingShapes,
      BigInt? minCount,
      BigInt? maxCount,
    )
    pushQualifiedCountDelegate,
    required void Function(NodeShape reifierShape, bool reificationRequired)
    pushReifierShapeDelegate,
    required void Function(List<IriTerm> properties) pushUniqueValuesDelegate,
  }) {
    throw ShaclUnsupportedProfileException(
      'Constraint ${constraint.constraintComponent.value} requires SHACL 1.2 '
      'Node Expressions or Dynamic SHACL profile.',
      profile: constraint is DynamicCoreConstraint
          ? ShaclExtensionProfile.dynamicShacl
          : ShaclExtensionProfile.nodeExpressions,
      subject: shape.id,
      predicate: constraint.constraintComponent.iri,
    );
  }
}
