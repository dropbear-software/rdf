/// Synchronous `O(1)`-call-stack 3-valued W3C SHACL 1.2 Core, Node Expressions,
/// and Dynamic SHACL validation and expression-evaluation engine.
///
/// [ShapesGraph] delegates validation, conformance, expression evaluation, and
/// derived-property queries to a single-use [_ValidationRun] implementing
/// [ValidationRunHost]:
/// 1. **Iterative LIFO task machine:** [_ValidationRun._drainTaskStack] pumps
///    heap-allocated [RunTask] objects (`0` recursive Dart calls).
/// 2. **Unified 6-key active cycle spine:** Tracks all six
///    [EvaluationCycleKey] variants (`ShapeConformanceKey`,
///    `TargetResolutionKey`, `PropertyValuesKey`, `DeactivatedKey`,
///    `CustomListCallKey`, and `CustomNamedCallKey`) on one active evaluation
///    spine bounded by [ShaclQuotas.maxActiveRecursionDepth].
/// 3. **Cycle-taint & determinism cache gating:** Propagates `minCycleDepth`
///    across error-absorbing combinators (`sparql:coalesce`, `sparql:if`,
///    `sparql:logical-and`, `sparql:logical-or`, `sh:someValue`) and target
///    probes, caching conformance and derived properties iff
///    `minCycleDepth >= stackDepth && shape.isDeterministic` and whole-graph
///    targets / `sh:uniqueValuesFor` buckets iff
///    `minCycleDepth >= stackDepth && shape.targetsAreDeterministic`.
/// 4. **Tree-shakeable Core-only profile ([ShapesGraph.compileCore]):** Wired
///    exclusively to [CoreOnlyExpressionCompilerDelegate] and
///    [CoreOnlyExpressionKernel] with zero static branch referencing full
///    expression modules, allowing `dart compile js -O1` to eliminate
///    `package:crypto`, `sparql:*` / `shnex:*` evaluators, and `_PikeVmExecutor`.
library;

import 'dart:collection';
import 'dart:math' show Random, min;

import 'package:rdf_dart/rdf_dart.dart';

import '../compiler/expression_compiler_contract.dart';
import '../compiler/node_expression_compiler.dart';
import '../compiler/shapes_compiler.dart';
import '../exception.dart';
import '../kernel/sparql_term_algebra.dart';
import '../model/shacl_ast.dart';
import '../model/validation_report.dart';
import '../quotas.dart';
import '../vocab/shacl_vocab.dart';
import 'constraint_validators.dart';
import 'entailment_contract.dart';
import 'expression_kernel_contract.dart';
import 'node_expression_evaluator.dart';
import 'path_evaluator.dart';

final Literal _kTrueBoolean = Literal.boolean(true);
final Literal _kFalseBoolean = Literal.boolean(false);

/// Maximum number of dynamic regex / replacer entries retained per validation
/// or evaluation run (`LinkedHashMap` LRU eviction).
const int _kMaxRegexLruEntries = 64;

/// Immutable, zero-retained-graph compiled W3C SHACL 1.2 shapes graph.
///
/// Compile an RDF shapes [Graph] once via [ShapesGraph.compile] (or
/// [ShapesGraph.compileCore] for zero-crypto Core-only web builds) and reuse
/// this instance safely across any number of data graphs with [validate],
/// [conforms], [validateNode], [conformsNode], [compileExpression],
/// [evaluateExpression], and [propertyValues].
final class ShapesGraph {
  ShapesGraph._(
    this._ir,
    this._expressionCompilerDelegate,
    this._expressionKernel,
  );

  final CompiledShapesGraphIr _ir;
  final NodeExpressionCompilerDelegate _expressionCompilerDelegate;
  final NodeExpressionRuntimeKernel _expressionKernel;

  /// Synchronously compiles [shapesGraph] with full W3C SHACL 1.2 Core, Node
  /// Expressions, and (when `options.enableDynamicShacl` is `true`) Section 8
  /// Dynamic SHACL support, retaining zero raw [Graph] references.
  static ShapesGraph compile(
    Graph shapesGraph, {
    CompileOptions options = const CompileOptions(),
  }) {
    final delegate = FullExpressionCompilerDelegate(options);
    return ShapesGraph._(
      compileShapesGraph(
        shapesGraph,
        options: options,
        expressionDelegate: delegate,
      ),
      delegate,
      const FullExpressionKernel(),
    );
  }

  /// Dedicated tree-shakeable SHACL 1.2 Core-only compiler entry point (`0`
  /// linked bytes of `package:crypto`, `sparql:*` / `shnex:*` evaluators, or
  /// PikeVM under `dart compile js -O1`).
  static ShapesGraph compileCore(
    Graph shapesGraph, {
    ShaclQuotas quotas = ShaclQuotas.defaults,
    ShaclWarningCallback? onWarning,
  }) {
    const delegate = CoreOnlyExpressionCompilerDelegate();
    return ShapesGraph._(
      compileShapesGraph(
        shapesGraph,
        options: CompileOptions(
          quotas: quotas,
          onWarning: onWarning,
          enableDynamicShacl: false,
        ),
        expressionDelegate: delegate,
      ),
      delegate,
      const CoreOnlyExpressionKernel(),
    );
  }

  /// Unmodifiable list of all discovered shapes in deterministic discovery
  /// order (including inline anonymous blank-node shapes and deactivated
  /// shapes).
  List<Shape> get shapes => _ir.shapes;

  /// Looks up a compiled [Shape] by its [id] in `O(1)` time, or returns `null`
  /// if [id] is not a discovered shape in this [ShapesGraph].
  Shape? shapeById(RdfSubject id) => _ir.shapesById[id];

  /// Unmodifiable set of `sh:entailment` regime IRIs declared in the compiled
  /// shapes graph.
  Set<IriTerm> get entailmentRegimes => _ir.entailmentRegimes;

  /// Compiles [expressionNode] from [expressionGraph] against this immutable
  /// [ShapesGraph]'s pre-compiled shapes, derived property shapes, custom
  /// expression functions, and profile settings (demand-compiling any direct
  /// filter-shape `RdfSubject` absent from `this` out of [expressionGraph]
  /// without mutating `this`, and metering only demand-visited triples against
  /// `quotas ?? ShaclQuotas.defaults` while forwarding warnings to [onWarning]
  /// when non-null).
  ///
  /// Throws [ShaclUnsupportedProfileException] on non-Core expressions
  /// (including [TripleTermNodeExpression]) when `this` was compiled via
  /// [compileCore].
  ShaclNodeExpression compileExpression(
    Graph expressionGraph,
    RdfTerm expressionNode, {
    ShaclQuotas? quotas,
    ShaclWarningCallback? onWarning,
  }) => compileStandaloneNodeExpression(
    expressionGraph: expressionGraph,
    expressionNode: expressionNode,
    baseIr: _ir,
    expressionDelegate: _expressionCompilerDelegate,
    quotas: quotas ?? ShaclQuotas.defaults,
    onWarning: onWarning,
  );

  /// Applies this [ShapesGraph]'s `sh:entailment` preparation, evaluates a
  /// compiled [expression] (compiled by `this` or a programmatic constant /
  /// [EmptyNodeExpression]) against [focusGraph], and returns an unmodifiable
  /// `List<RdfTerm>` preserving sequence order and multiplicity.
  ///
  /// Throws [ArgumentError] if [expression] was compiled against a different
  /// [ShapesGraph] instance, is an unrecognized external implementation of
  /// [ShaclNodeExpression], or if [scope] contains reserved key `'focusNode'`,
  /// and throws [ShaclUnsupportedProfileException] if `this` was compiled via
  /// [compileCore] and [expression] is a [TripleTermNodeExpression].
  List<RdfTerm> evaluateExpression(
    ShaclNodeExpression expression,
    Graph focusGraph, {
    RdfTerm? focusNode,
    Map<String, RdfTerm> scope = const <String, RdfTerm>{},
    ValidationOptions options = const ValidationOptions(),
  }) {
    if (scope.containsKey('focusNode')) {
      throw ArgumentError.value(
        scope,
        'scope',
        "Reserved variable 'focusNode' must be passed via focusNode:, not scope.",
      );
    }
    if (expression is OwnedCompiledNodeExpression) {
      if (!identical(expression.ownerToken, _ir.ownerToken)) {
        throw ArgumentError.value(
          expression,
          'expression',
          'Expression was compiled against a different ShapesGraph instance.',
        );
      }
    } else if (!isInlineConstantExpression(expression)) {
      throw ArgumentError.value(
        expression,
        'expression',
        'Unrecognized external ShaclNodeExpression implementation.',
      );
    }

    final effectiveGraph = _prepareDataGraph(focusGraph, options);
    final run = _ValidationRun(
      shapesGraph: this,
      ir: _ir,
      expressionKernel: _expressionKernel,
      dataGraph: effectiveGraph,
      options: options,
      conformsOnly: false,
    );
    return run.executeStandaloneExpression(
      expression,
      focusNode: focusNode,
      scope: scope.isEmpty
          ? ExpressionScope.empty
          : ExpressionScope.vars(scope),
    );
  }

  /// Convenience entry point implementing W3C SHACL 1.2 Node Expressions §3.4:
  /// uses [shapesGraph] when supplied (forwarding `compileOptions.quotas` and
  /// `compileOptions.onWarning` to [compileExpression]), otherwise compiles
  /// [focusGraph] once via [ShapesGraph.compile] as the fallback shapes graph
  /// (§3.4 rule 3), compiles [expressionNode] from
  /// `expressionGraph ?? focusGraph` via [compileExpression], and evaluates it
  /// against [focusGraph] via [evaluateExpression].
  static List<RdfTerm> evaluateNodeExpression(
    Graph focusGraph,
    RdfTerm expressionNode, {
    Graph? expressionGraph,
    ShapesGraph? shapesGraph,
    RdfTerm? focusNode,
    Map<String, RdfTerm> scope = const <String, RdfTerm>{},
    CompileOptions compileOptions = const CompileOptions(),
    ValidationOptions validationOptions = const ValidationOptions(),
  }) {
    final effectiveShapes =
        shapesGraph ?? ShapesGraph.compile(focusGraph, options: compileOptions);
    final compiledExpr = effectiveShapes.compileExpression(
      expressionGraph ?? focusGraph,
      expressionNode,
      quotas: compileOptions.quotas,
      onWarning: compileOptions.onWarning,
    );
    return effectiveShapes.evaluateExpression(
      compiledExpr,
      focusGraph,
      focusNode: focusNode,
      scope: scope,
      options: validationOptions,
    );
  }

  /// Applies this [ShapesGraph]'s `sh:entailment` preparation and returns the
  /// unmodifiable SHACL 1.2 Core §6.9.4.2 / §6.9.3.1 and Node Expressions
  /// §4.1.4 value-node set for `(focusNode, predicate)` in [dataGraph]
  /// (supported on both [ShapesGraph.compile] and [ShapesGraph.compileCore]
  /// instances).
  Set<RdfTerm> propertyValues(
    Graph dataGraph,
    RdfTerm focusNode,
    IriTerm predicate, {
    ValidationOptions options = const ValidationOptions(),
  }) {
    final effectiveGraph = _prepareDataGraph(dataGraph, options);
    final run = _ValidationRun(
      shapesGraph: this,
      ir: _ir,
      expressionKernel: _expressionKernel,
      dataGraph: effectiveGraph,
      options: options,
      conformsOnly: false,
    );
    return run.executePropertyValuesQuery(focusNode, predicate);
  }

  /// Validates [dataGraph] against all active target-bearing shapes in this
  /// [ShapesGraph] and returns an immutable [ValidationReport].
  ValidationReport validate(
    Graph dataGraph, {
    ValidationOptions options = const ValidationOptions(),
  }) {
    final effectiveGraph = _prepareDataGraph(dataGraph, options);
    final run = _ValidationRun(
      shapesGraph: this,
      ir: _ir,
      expressionKernel: _expressionKernel,
      dataGraph: effectiveGraph,
      options: options,
      conformsOnly: false,
    );
    return run.executeWholeGraph();
  }

  /// Evaluates whether [dataGraph] conforms to this [ShapesGraph], skipping
  /// remaining infallible target assignments in `O(1)` per assignment once a
  /// disallowed violation is found while preserving [validate]'s exact
  /// [ShaclEvaluationFailureException] behavior on fallible subgraphs.
  bool conforms(
    Graph dataGraph, {
    ValidationOptions options = const ValidationOptions(),
  }) {
    final effectiveGraph = _prepareDataGraph(dataGraph, options);
    final run = _ValidationRun(
      shapesGraph: this,
      ir: _ir,
      expressionKernel: _expressionKernel,
      dataGraph: effectiveGraph,
      options: options,
      conformsOnly: true,
    );
    return run.executeWholeGraph().conforms;
  }

  /// Validates a single [focusNode] in [dataGraph] against [shapeId] (when
  /// specified) or against all active shapes whose targets or `(focusNode,
  /// sh:shape, shapeIri)` triples select [focusNode].
  ///
  /// Throws [ArgumentError] if [shapeId] is non-null and not present in
  /// [shapeById].
  ValidationReport validateNode(
    Graph dataGraph,
    RdfTerm focusNode, {
    RdfSubject? shapeId,
    ValidationOptions options = const ValidationOptions(),
  }) {
    final explicitShape = _resolveExplicitShape(shapeId);
    final effectiveGraph = _prepareDataGraph(dataGraph, options);
    final run = _ValidationRun(
      shapesGraph: this,
      ir: _ir,
      expressionKernel: _expressionKernel,
      dataGraph: effectiveGraph,
      options: options,
      conformsOnly: false,
    );
    return run.executeSingleNode(focusNode, explicitShape: explicitShape);
  }

  /// Evaluates whether a single [focusNode] in [dataGraph] conforms to
  /// [shapeId] (when specified) or to all active shapes targeting [focusNode].
  ///
  /// Throws [ArgumentError] if [shapeId] is non-null and not present in
  /// [shapeById].
  bool conformsNode(
    Graph dataGraph,
    RdfTerm focusNode, {
    RdfSubject? shapeId,
    ValidationOptions options = const ValidationOptions(),
  }) {
    final explicitShape = _resolveExplicitShape(shapeId);
    final effectiveGraph = _prepareDataGraph(dataGraph, options);
    final run = _ValidationRun(
      shapesGraph: this,
      ir: _ir,
      expressionKernel: _expressionKernel,
      dataGraph: effectiveGraph,
      options: options,
      conformsOnly: true,
    );
    return run
        .executeSingleNode(focusNode, explicitShape: explicitShape)
        .conforms;
  }

  Shape? _resolveExplicitShape(RdfSubject? shapeId) {
    if (shapeId == null) {
      return null;
    }
    final found = _ir.shapesById[shapeId];
    if (found == null) {
      throw ArgumentError.value(
        shapeId,
        'shapeId',
        'Unknown shape identifier in ShapesGraph.',
      );
    }
    return found;
  }

  Graph _prepareDataGraph(Graph dataGraph, ValidationOptions options) {
    final unmet = _ir.entailmentRegimes.difference(options.assumedEntailments);
    if (unmet.isEmpty) {
      return dataGraph;
    }
    final strategy = options.entailmentStrategy;
    if (strategy == null) {
      throw ShaclUnsupportedProfileException(
        'ShapesGraph requires sh:entailment regime(s) not covered by '
        'assumedEntailments and no entailmentStrategy was supplied.',
        profile: ShaclExtensionProfile.entailment,
        predicate: unmet.first.iri,
      );
    }
    return strategy.apply(
      ShaclEntailmentContext(
        dataGraph: dataGraph,
        shapesGraph: this,
        entailmentIris: Set<IriTerm>.unmodifiable(unmet),
        quotas: options.quotas,
      ),
    );
  }
}

// ============================================================================
// Unified O(1)-Stack Heap-Frame Validation & Expression Run
// ============================================================================

final class _ValidationRun implements ValidationRunHost {
  _ValidationRun({
    required this.shapesGraph,
    required this.ir,
    required this.expressionKernel,
    required this.dataGraph,
    required this.options,
    required this.conformsOnly,
  }) : quotas = options.quotas,
       conformanceDisallows =
           options.conformanceDisallows ?? ShaclSeverity.defaultDisallowed,
       rdfNilClean =
           dataGraph.objectsOf(Rdf.nil, Rdf.first).isEmpty &&
           dataGraph.objectsOf(Rdf.nil, Rdf.rest).isEmpty;

  final ShapesGraph shapesGraph;

  @override
  final CompiledShapesGraphIr ir;

  final NodeExpressionRuntimeKernel expressionKernel;

  @override
  final Graph dataGraph;

  @override
  final ValidationOptions options;

  @override
  final ShaclQuotas quotas;

  final Set<ShaclSeverity> conformanceDisallows;
  final bool conformsOnly;

  @override
  final bool rdfNilClean;

  final List<RunTask> _taskStack = <RunTask>[];

  /// Active 6-key evaluation spine storing `(EvaluationCycleKey, RawEvaluationFrame)`.
  final List<(EvaluationCycleKey, RawEvaluationFrame)> _openSpine =
      <(EvaluationCycleKey, RawEvaluationFrame)>[];

  /// `O(1)` lookup from active [EvaluationCycleKey] to its 0-based index in
  /// [_openSpine].
  final Map<EvaluationCycleKey, int> _openAncestorDepthByKey =
      <EvaluationCycleKey, int>{};

  /// Per-run memoization table of cycle-untainted, deterministic nested
  /// `(shape.id, focusNode)` conformance outcomes.
  final Map<(RdfSubject, RdfTerm), ConformanceOutcome> _conformanceMemo =
      <(RdfSubject, RdfTerm), ConformanceOutcome>{};

  /// Per-run memoization table of cycle-untainted, deterministic
  /// `(propertyShape.id, focusNode, isDefaultValue)` derived outputs.
  final Map<PropertyValuesKey, List<RdfTerm>> _derivedValuesMemo =
      <PropertyValuesKey, List<RdfTerm>>{};

  /// Cached `targetNodes(S)` sets keyed by shape ID (stored iff cycle-untainted
  /// and `S.targetsAreDeterministic`).
  final Map<RdfSubject, Set<RdfTerm>> _targetNodesCache =
      <RdfSubject, Set<RdfTerm>>{};

  /// Pre-indexed `(focusNode, sh:shape, shapeIri)` targets collected once
  /// during whole-graph runs (`null` during single-node / standalone runs).
  Map<IriTerm, List<RdfTerm>>? _preindexedExplicitShapeTargets;

  /// Cached [UniqueValuesBucketIndex] instances keyed by `(shape.id,
  /// sortedProperties)` (stored iff cycle-untainted and
  /// `shape.targetsAreDeterministic`).
  final Map<(RdfSubject, ValueTuple<IriTerm>), UniqueValuesBucketIndex>
  _uniqueValuesIndexCache =
      <(RdfSubject, ValueTuple<IriTerm>), UniqueValuesBucketIndex>{};

  final List<ValidationResult> _topLevelResults = <ValidationResult>[];
  final Set<ShapeAssignment> _recordedAssignments = <ShapeAssignment>{};

  Map<RdfTerm, Set<RdfTerm>>? _reverseSubClassAdj;
  final Map<RdfTerm, Set<RdfTerm>> _subClassesClosureCache =
      <RdfTerm, Set<RdfTerm>>{};

  XsdDateTime? _pinnedNow;
  Literal? _pinnedNowLiteral;
  Random? _pinnedRandom;
  final Map<BlankNode, int> _blankNodeIds = <BlankNode, int>{};
  final LinkedHashMap<Object, Object> _regexLruCache =
      LinkedHashMap<Object, Object>();

  int _steps = 0;
  int _emittedQuotaItems = 0;
  bool _hasDisallowedTopLevelResult = false;

  @override
  XsdDateTime get effectiveNow => _pinnedNow ??=
      (options.now ?? XsdDateTime.fromDateTime(DateTime.now().toUtc()));

  @override
  Literal get effectiveNowLiteral => _pinnedNowLiteral ??= Literal.fromXsd(
    effectiveNow,
    XsdDatatypes.dateTime,
  );

  @override
  Random get effectiveRandom => _pinnedRandom ??= (options.random ?? Random());

  @override
  Iri? get baseIri => options.baseIri;

  @override
  int blankNodeEncounterId(BlankNode bnode) =>
      _blankNodeIds.putIfAbsent(bnode, () => _blankNodeIds.length);

  @override
  T? lookupRegexCache<T extends Object>(Object key) {
    final hit = _regexLruCache.remove(key);
    if (hit == null) {
      return null;
    }
    _regexLruCache[key] = hit;
    return hit as T;
  }

  @override
  void storeRegexCache(
    Object key,
    Object compiled, {
    required int estimatedStates,
  }) {
    chargeSteps(estimatedStates > 0 ? estimatedStates : 1);
    _regexLruCache.remove(key);
    if (_regexLruCache.length >= _kMaxRegexLruEntries) {
      _regexLruCache.remove(_regexLruCache.keys.first);
    }
    _regexLruCache[key] = compiled;
  }

  @override
  void chargeSteps([int delta = 1]) {
    _steps += delta;
    if (_steps > quotas.maxEvaluationSteps) {
      throw ShaclQuotaException(
        'Evaluation exceeded maxEvaluationSteps (${quotas.maxEvaluationSteps}).',
        kind: ShaclQuotaKind.maxEvaluationSteps,
        limit: quotas.maxEvaluationSteps,
        observed: _steps,
      );
    }
  }

  @override
  void pushTask(RunTask task) => _taskStack.add(task);

  @override
  int? lookupOpenCycleDepth(EvaluationCycleKey key) =>
      _openAncestorDepthByKey[key];

  @override
  int pushCycleFrame(EvaluationCycleKey key, RawEvaluationFrame rawFrame) {
    final nextDepth = _openSpine.length + 1;
    if (nextDepth > quotas.maxActiveRecursionDepth) {
      throw ShaclQuotaException(
        'Active evaluation recursion depth ($nextDepth) exceeds '
        'maxActiveRecursionDepth (${quotas.maxActiveRecursionDepth}).',
        kind: ShaclQuotaKind.maxActiveRecursionDepth,
        limit: quotas.maxActiveRecursionDepth,
        observed: nextDepth,
      );
    }
    final myDepth = _openSpine.length;
    _openAncestorDepthByKey[key] = myDepth;
    _openSpine.add((key, rawFrame));
    return myDepth;
  }

  @override
  void popCycleFrame(EvaluationCycleKey key) {
    final popped = _openSpine.removeLast();
    assert(popped.$1 == key);
    _openAncestorDepthByKey.remove(key);
  }

  @override
  List<ShaclEvaluationFrame> buildCurrentFailureTrace([
    RawEvaluationFrame? leafFrame,
  ]) {
    final raw = <RawEvaluationFrame>[
      for (final entry in _openSpine) entry.$2,
      ?leafFrame,
    ];
    return buildElidedEvaluationFrames(raw);
  }

  @override
  RdfTerm? Function() createDistinctGraphNodeStreamer() {
    final subjectIter = dataGraph.subjects.iterator;
    final objectIter = dataGraph.objects.iterator;
    var inObjects = false;
    return () {
      if (!inObjects) {
        if (subjectIter.moveNext()) {
          chargeSteps();
          return subjectIter.current;
        }
        inObjects = true;
      }
      while (objectIter.moveNext()) {
        chargeSteps();
        final obj = objectIter.current;
        if (obj is RdfSubject && dataGraph.match(subject: obj).isNotEmpty) {
          continue;
        }
        return obj;
      }
      return null;
    };
  }

  bool mayProduceFailure(Shape shape) => shape.mayProduceFailure;

  void recordAssignment(RdfTerm focusNode, RdfSubject sourceShape) {
    if (!options.includeShapeAssignments) {
      return;
    }
    final assignment = ShapeAssignment(
      focusNode: focusNode,
      sourceShape: sourceShape,
    );
    if (_recordedAssignments.add(assignment)) {
      _emittedQuotaItems++;
      if (_emittedQuotaItems > quotas.maxValidationResults) {
        throw ShaclQuotaException(
          'Recorded shape assignments and results ($_emittedQuotaItems) exceed '
          'maxValidationResults (${quotas.maxValidationResults}).',
          kind: ShaclQuotaKind.maxValidationResults,
          limit: quotas.maxValidationResults,
          observed: _emittedQuotaItems,
        );
      }
    }
  }

  void emitTopLevelResult(ValidationResult result) {
    final isDisallowed = conformanceDisallows.contains(result.resultSeverity);
    if (isDisallowed) {
      _hasDisallowedTopLevelResult = true;
    }
    if (conformsOnly) {
      return;
    }
    _emittedQuotaItems += validationResultSubtreeSize(result);
    if (_emittedQuotaItems > quotas.maxValidationResults) {
      throw ShaclQuotaException(
        'Emitted validation results ($_emittedQuotaItems) exceed '
        'maxValidationResults (${quotas.maxValidationResults}).',
        kind: ShaclQuotaKind.maxValidationResults,
        limit: quotas.maxValidationResults,
        observed: _emittedQuotaItems,
      );
    }
    _topLevelResults.add(result);
  }

  Never abortTopLevelFailure(
    List<ShaclEvaluationFrame> trace, [
    String? reason,
  ]) => throw ShaclEvaluationFailureException(
    reason ?? 'Evaluation failure encountered during SHACL validation.',
    trace: trace,
  );

  @override
  Set<RdfTerm> subClassesOf(RdfTerm superClass) {
    final cached = _subClassesClosureCache[superClass];
    if (cached != null) {
      return cached;
    }
    var rev = _reverseSubClassAdj;
    if (rev == null) {
      rev = <RdfTerm, Set<RdfTerm>>{};
      for (final t in dataGraph.match(predicate: Rdfs.subClassOf)) {
        chargeSteps();
        (rev[t.object] ??= <RdfTerm>{}).add(t.subject);
      }
      if (options.subClassOfInShapesGraph) {
        for (final entry in ir.shapesGraphSuperClasses.entries) {
          for (final sup in entry.value) {
            (rev[sup] ??= <RdfTerm>{}).add(entry.key);
          }
        }
      }
      _reverseSubClassAdj = rev;
    }

    final closure = <RdfTerm>{superClass};
    final queue = Queue<RdfTerm>()..add(superClass);
    while (queue.isNotEmpty) {
      chargeSteps();
      final cur = queue.removeFirst();
      final subs = rev[cur];
      if (subs != null) {
        for (final sub in subs) {
          if (closure.add(sub)) {
            queue.addLast(sub);
          }
        }
      }
    }
    return _subClassesClosureCache[superClass] = closure;
  }

  // --------------------------------------------------------------------------
  // Public Run Entry Points
  // --------------------------------------------------------------------------

  List<RdfTerm> executeStandaloneExpression(
    ShaclNodeExpression expression, {
    required RdfTerm? focusNode,
    required ExpressionScope scope,
  }) {
    EvalOutcome<List<RdfTerm>>? finalOutcome;
    expressionKernel.pushEvaluateExpression(
      this,
      expression,
      focusNode: focusNode,
      scope: scope,
      activationFrame: ExpressionActivationFrame(),
      enclosingShapeId: null,
      onComplete: (out) => finalOutcome = out,
    );
    _drainTaskStack();
    final out = finalOutcome!;
    if (out.isFailure) {
      throw ShaclEvaluationFailureException(
        out.failureReason ?? 'Node expression evaluation failed.',
        trace: out.failureTrace!,
      );
    }
    return out.value.isEmpty
        ? const <RdfTerm>[]
        : List<RdfTerm>.unmodifiable(out.value);
  }

  Set<RdfTerm> executePropertyValuesQuery(
    RdfTerm focusNode,
    IriTerm predicate,
  ) {
    EvalOutcome<List<RdfTerm>>? finalOutcome;
    pushResolvePredicatePropertyValues(
      focusNode,
      predicate,
      enclosingShapeId: null,
      onComplete: (out) => finalOutcome = out,
    );
    _drainTaskStack();
    final out = finalOutcome!;
    if (out.isFailure) {
      throw ShaclEvaluationFailureException(
        out.failureReason ?? 'Derived property evaluation failed.',
        trace: out.failureTrace!,
      );
    }
    return out.value.isEmpty
        ? const <RdfTerm>{}
        : Set<RdfTerm>.unmodifiable(out.value);
  }

  ValidationReport executeWholeGraph() {
    final explicitShapeTargets = <IriTerm, List<RdfTerm>>{};
    for (final t in dataGraph.match(predicate: Shacl.shape)) {
      chargeSteps();
      final obj = t.object;
      if (obj is IriTerm && ir.shapesById.containsKey(obj)) {
        (explicitShapeTargets[obj] ??= <RdfTerm>[]).add(t.subject);
      }
    }
    _preindexedExplicitShapeTargets = explicitShapeTargets;

    final candidateShapes = <Shape>[];
    for (final s in ir.shapes) {
      if (s.isStaticallyDeactivated) {
        continue;
      }
      final hasExplicit =
          s.id is IriTerm && explicitShapeTargets.containsKey(s.id as IriTerm);
      if (s.targets.isNotEmpty || hasExplicit) {
        candidateShapes.add(s);
      }
    }

    for (var i = candidateShapes.length - 1; i >= 0; i--) {
      _taskStack.add(_RunShapeTargetsTask(candidateShapes[i]));
    }

    _drainTaskStack();
    return _buildReport();
  }

  ValidationReport executeSingleNode(
    RdfTerm focusNode, {
    required Shape? explicitShape,
  }) {
    if (explicitShape != null) {
      if (!explicitShape.isStaticallyDeactivated) {
        _taskStack.add(
          _ValidateMatchedTargetNodeTask(explicitShape, focusNode),
        );
        _drainTaskStack();
      }
      return _buildReport();
    }

    final explicitShapeIrisOnNode = <IriTerm>{};
    if (focusNode is RdfSubject) {
      for (final obj in dataGraph.objectsOf(focusNode, Shacl.shape)) {
        chargeSteps();
        if (obj is IriTerm) {
          explicitShapeIrisOnNode.add(obj);
        }
      }
    }

    for (var i = ir.shapes.length - 1; i >= 0; i--) {
      final s = ir.shapes[i];
      if (s.isStaticallyDeactivated) {
        continue;
      }
      final directlyLinked =
          s.id is IriTerm && explicitShapeIrisOnNode.contains(s.id as IriTerm);
      if (directlyLinked) {
        _taskStack.add(_ValidateMatchedTargetNodeTask(s, focusNode));
      } else if (s.targets.isNotEmpty) {
        _taskStack.add(_SingleNodeTargetValidationTask(s, focusNode));
      }
    }

    _drainTaskStack();
    return _buildReport();
  }

  void _drainTaskStack() {
    while (_taskStack.isNotEmpty) {
      final task = _taskStack.removeLast();
      task.step(this);
    }
  }

  ValidationReport _buildReport() {
    if (conformsOnly) {
      return createValidationReport(
        conformanceDisallows: conformanceDisallows,
        results: _hasDisallowedTopLevelResult
            ? <ValidationResult>[
                createValidationResult(
                  focusNode: Rdf.nil,
                  sourceConstraintComponent: Shacl.nodeConstraintComponent,
                  resultSeverity: conformanceDisallows.first,
                ),
              ]
            : const <ValidationResult>[],
      );
    }
    return createValidationReport(
      conformanceDisallows: conformanceDisallows,
      results: _topLevelResults,
      shapesGraphWellFormed:
          (options.includeShapesGraphWellFormed && ir.isCertainlyWellFormed)
          ? true
          : null,
      assignments: options.includeShapeAssignments
          ? _recordedAssignments.toList(growable: false)
          : null,
      includeDefaultMessages: options.includeDefaultMessages,
    );
  }

  // --------------------------------------------------------------------------
  // Dynamic `sh:deactivated` Evaluation (4 Sites)
  // --------------------------------------------------------------------------

  /// Evaluates whether [shape] is active (`!deactivated`) at [focusNode],
  /// enforcing strict `[ Literal.boolean(true) ]` or `[ Literal.boolean(false) ]`
  /// on dynamic `sh:deactivated` expressions under `DeactivatedKey(shape.id, -1, focusNode)`.
  void pushIsShapeActiveAtNode(
    Shape shape,
    RdfTerm focusNode,
    void Function(EvalOutcome<bool> outcome) onOutcome,
  ) {
    final expr = shape.deactivated;
    if (expr == null) {
      onOutcome(EvalOutcome.ok(true));
      return;
    }
    if (expr is LiteralNodeExpression) {
      onOutcome(EvalOutcome.ok(expr.literal != _kTrueBoolean));
      return;
    }

    final key = DeactivatedKey(shape.id, -1, focusNode);
    final rawFrame = (
      shape: shape.id,
      focusNode: focusNode,
      path: shape is PropertyShape ? shape.path : null,
      functionIri: null,
      predicate: Shacl.deactivated.iri,
    );
    final openDepth = lookupOpenCycleDepth(key);
    if (openDepth != null) {
      onOutcome(
        EvalOutcome.failure(
          buildCurrentFailureTrace(rawFrame),
          minCycleDepth: openDepth,
          reason: 'Recursive shape sh:deactivated cycle detected.',
        ),
      );
      return;
    }

    pushCycleFrame(key, rawFrame);
    expressionKernel.pushEvaluateExpression(
      this,
      expr,
      focusNode: focusNode,
      scope: ExpressionScope.empty,
      activationFrame: ExpressionActivationFrame(),
      enclosingShapeId: shape.id,
      slotPredicate: Shacl.deactivated.iri,
      onComplete: (out) {
        popCycleFrame(key);
        if (out.isFailure) {
          onOutcome(
            EvalOutcome.failure(
              out.failureTrace!,
              minCycleDepth: out.minCycleDepth,
              reason: out.failureReason,
            ),
          );
          return;
        }
        if (out.value.length == 1) {
          final single = out.value.single;
          if (single == _kTrueBoolean) {
            onOutcome(EvalOutcome.ok(false, minCycleDepth: out.minCycleDepth));
            return;
          }
          if (single == _kFalseBoolean) {
            onOutcome(EvalOutcome.ok(true, minCycleDepth: out.minCycleDepth));
            return;
          }
        }
        onOutcome(
          EvalOutcome.failure(
            buildCurrentFailureTrace(rawFrame),
            minCycleDepth: out.minCycleDepth,
            reason:
                'sh:deactivated expression did not evaluate to true or false.',
          ),
        );
      },
    );
  }

  /// Evaluates `constraint.deactivatedOverrides` left-to-right at [focusNode],
  /// short-circuiting to `false` (inactive) on the first `[ Literal.boolean(true) ]`
  /// while propagating `evaluationFailure` on failed or non-`{true, false}`
  /// evaluations.
  void pushIsConstraintActiveAtNode(
    CompiledCoreConstraint constraint,
    RdfTerm focusNode, {
    required RdfSubject? enclosingShapeId,
    required void Function(EvalOutcome<bool> outcome) onOutcome,
  }) {
    final overrides = constraint.deactivatedOverrides;
    if (overrides.isEmpty) {
      onOutcome(EvalOutcome.ok(true));
      return;
    }
    var allLiteral = true;
    for (final ov in overrides) {
      if (ov is! LiteralNodeExpression) {
        allLiteral = false;
        break;
      }
    }
    if (allLiteral) {
      for (final ov in overrides) {
        if ((ov as LiteralNodeExpression).literal == _kTrueBoolean) {
          onOutcome(EvalOutcome.ok(false));
          return;
        }
      }
      onOutcome(EvalOutcome.ok(true));
      return;
    }

    _taskStack.add(
      _EvalConstraintDeactivatedOverridesTask(
        constraint: constraint,
        focusNode: focusNode,
        enclosingShapeId: enclosingShapeId,
        onOutcome: onOutcome,
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Target Resolution (`TargetResolutionKey` & Single-Node Target Probing)
  // --------------------------------------------------------------------------

  /// Resolves `targetNodes(shape)` (including `(n, sh:shape, shape.id)` when
  /// `shape.id is IriTerm`), guarding cycles via `TargetResolutionKey(shape.id)`
  /// and caching in `_targetNodesCache[shape.id]` iff cycle-untainted and
  /// `shape.targetsAreDeterministic`.
  void _pushResolveTargetNodesForShape(
    Shape shape, {
    required void Function(EvalOutcome<Set<RdfTerm>> outcome) onOutcome,
  }) {
    final cached = _targetNodesCache[shape.id];
    if (cached != null) {
      _taskStack.add(CallbackRunTask(() => onOutcome(EvalOutcome.ok(cached))));
      return;
    }

    final key = TargetResolutionKey(shape.id);
    final rawFrame = (
      shape: shape.id,
      focusNode: shape.id,
      path: shape is PropertyShape ? shape.path : null,
      functionIri: null,
      predicate: Shacl.targetNode.iri,
    );
    final openDepth = lookupOpenCycleDepth(key);
    if (openDepth != null) {
      _taskStack.add(
        CallbackRunTask(
          () => onOutcome(
            EvalOutcome.failure(
              buildCurrentFailureTrace(rawFrame),
              minCycleDepth: openDepth,
              reason: 'Recursive target resolution cycle detected.',
            ),
          ),
        ),
      );
      return;
    }

    final myDepth = pushCycleFrame(key, rawFrame);
    final collected = <RdfTerm>{};
    final dynamicNodeTargets = <ShaclNodeExpression>[];
    final whereShapes = <Shape>[];

    for (final target in shape.targets) {
      switch (target) {
        case NodeTarget(:final expression):
          if (isInlineConstantExpression(expression)) {
            for (final n in evaluateInlineConstantExpression(expression)) {
              chargeSteps();
              collected.add(n);
            }
          } else {
            dynamicNodeTargets.add(expression);
          }
        case ClassTarget(:final classIri):
          for (final subCls in subClassesOf(classIri)) {
            for (final t in dataGraph.match(
              predicate: Rdf.type,
              object: subCls,
            )) {
              chargeSteps();
              collected.add(t.subject);
            }
          }
        case SubjectsOfTarget(:final predicate):
          for (final t in dataGraph.match(predicate: predicate)) {
            chargeSteps();
            collected.add(t.subject);
          }
        case ObjectsOfTarget(:final predicate):
          for (final t in dataGraph.match(predicate: predicate)) {
            chargeSteps();
            collected.add(t.object);
          }
        case WhereTarget(:final shape):
          whereShapes.add(shape);
      }
    }

    if (shape.id is IriTerm) {
      final shapeIri = shape.id as IriTerm;
      final pre = _preindexedExplicitShapeTargets;
      if (pre != null) {
        final list = pre[shapeIri];
        if (list != null) {
          collected.addAll(list);
        }
      } else {
        for (final t in dataGraph.match(
          predicate: Shacl.shape,
          object: shapeIri,
        )) {
          chargeSteps();
          collected.add(t.subject);
        }
      }
    }

    void finishTargetResolution(EvalOutcome<Set<RdfTerm>> result) {
      popCycleFrame(key);
      if (result.isSuccess &&
          result.minCycleDepth >= myDepth &&
          shape.targetsAreDeterministic) {
        _targetNodesCache[shape.id] = result.value;
      }
      onOutcome(result);
    }

    if (dynamicNodeTargets.isEmpty && whereShapes.isEmpty) {
      popCycleFrame(key);
      if (shape.targetsAreDeterministic) {
        _targetNodesCache[shape.id] = collected;
      }
      _taskStack.add(
        CallbackRunTask(() => onOutcome(EvalOutcome.ok(collected))),
      );
      return;
    }

    _taskStack.add(
      _ResolveDynamicAndWhereTargetsTask(
        shape: shape,
        dynamicNodeTargets: dynamicNodeTargets,
        whereShapes: whereShapes,
        collected: collected,
        nextCandidate: whereShapes.isEmpty
            ? null
            : createDistinctGraphNodeStreamer(),
        onComplete: finishTargetResolution,
      ),
    );
  }

  /// Tests whether a single [candidateNode] is in `targetNodes(shape)`
  /// (including `(candidateNode, sh:shape, shape.id)` when `shape.id is IriTerm`)
  /// without scanning all subjects of [dataGraph].
  void pushSingleNodeMatchesShapeTargetsProbe(
    Shape shape,
    RdfTerm candidateNode,
    void Function(EvalOutcome<bool> outcome) onOutcome,
  ) {
    final cached = _targetNodesCache[shape.id];
    if (cached != null) {
      onOutcome(EvalOutcome.ok(cached.contains(candidateNode)));
      return;
    }

    if (shape.id is IriTerm && candidateNode is RdfSubject) {
      chargeSteps();
      if (dataGraph.contains(
        Triple(candidateNode, Shacl.shape, shape.id as IriTerm),
      )) {
        onOutcome(EvalOutcome.ok(true));
        return;
      }
    }

    if (shape.targets.isEmpty) {
      onOutcome(EvalOutcome.ok(false));
      return;
    }

    final key = TargetResolutionKey(shape.id);
    final rawFrame = (
      shape: shape.id,
      focusNode: shape.id,
      path: shape is PropertyShape ? shape.path : null,
      functionIri: null,
      predicate: Shacl.targetNode.iri,
    );
    final openDepth = lookupOpenCycleDepth(key);
    if (openDepth != null) {
      onOutcome(
        EvalOutcome.failure(
          buildCurrentFailureTrace(rawFrame),
          minCycleDepth: openDepth,
          reason: 'Recursive target resolution cycle detected.',
        ),
      );
      return;
    }

    final dynamicNodeTargets = <ShaclNodeExpression>[];
    final whereShapes = <Shape>[];

    for (final target in shape.targets) {
      chargeSteps();
      switch (target) {
        case NodeTarget(:final expression):
          if (isInlineConstantExpression(expression)) {
            if (evaluateInlineConstantExpression(expression)
                .contains(candidateNode)) {
              onOutcome(EvalOutcome.ok(true));
              return;
            }
          } else {
            dynamicNodeTargets.add(expression);
          }
        case ClassTarget(:final classIri):
          if (candidateNode is RdfSubject) {
            final subs = subClassesOf(classIri);
            for (final dt in dataGraph.objectsOf(candidateNode, Rdf.type)) {
              chargeSteps();
              if (subs.contains(dt)) {
                onOutcome(EvalOutcome.ok(true));
                return;
              }
            }
          }
        case SubjectsOfTarget(:final predicate):
          if (candidateNode is RdfSubject &&
              dataGraph.objectsOf(candidateNode, predicate).isNotEmpty) {
            onOutcome(EvalOutcome.ok(true));
            return;
          }
        case ObjectsOfTarget(:final predicate):
          if (dataGraph
              .match(predicate: predicate, object: candidateNode)
              .isNotEmpty) {
            onOutcome(EvalOutcome.ok(true));
            return;
          }
        case WhereTarget(:final shape):
          whereShapes.add(shape);
      }
    }

    // Core §3.2.5: sh:targetWhere only considers nodes present as subjects or
    // objects in dataGraph.
    var effectiveWheres = whereShapes;
    if (effectiveWheres.isNotEmpty) {
      final inGraph =
          (candidateNode is RdfSubject &&
              dataGraph.match(subject: candidateNode).isNotEmpty) ||
          dataGraph.match(object: candidateNode).isNotEmpty;
      if (!inGraph) {
        effectiveWheres = const <Shape>[];
      }
    }

    if (dynamicNodeTargets.isEmpty && effectiveWheres.isEmpty) {
      onOutcome(EvalOutcome.ok(false));
      return;
    }

    pushCycleFrame(key, rawFrame);
    _taskStack.add(
      _ProbeSingleNodeDynamicTargetsTask(
        shape: shape,
        candidateNode: candidateNode,
        dynamicNodeTargets: dynamicNodeTargets,
        whereShapes: effectiveWheres,
        onComplete: (res) {
          popCycleFrame(key);
          onOutcome(res);
        },
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Core §6.9.3.1 / §3.1.7 & Node Expressions §4.1.4 Derived Properties
  // --------------------------------------------------------------------------

  @override
  void pushResolvePredicatePropertyValues(
    RdfTerm focusNode,
    IriTerm predicate, {
    required RdfSubject? enclosingShapeId,
    required void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete,
  }) {
    final bindings = ir.derivedBindingsByPredicate[predicate];
    if (bindings == null || bindings.isEmpty) {
      chargeSteps();
      if (focusNode is! RdfSubject) {
        _taskStack.add(
          CallbackRunTask(() => onComplete(EvalOutcome.ok(const <RdfTerm>[]))),
        );
        return;
      }
      final seen = <RdfTerm>{};
      final out = <RdfTerm>[];
      for (final obj in dataGraph.objectsOf(focusNode, predicate)) {
        chargeSteps();
        if (seen.add(obj)) {
          out.add(obj);
        }
      }
      _taskStack.add(CallbackRunTask(() => onComplete(EvalOutcome.ok(out))));
      return;
    }

    final unionSet = <RdfTerm>{};
    final orderedOut = <RdfTerm>[];
    if (focusNode is RdfSubject) {
      for (final obj in dataGraph.objectsOf(focusNode, predicate)) {
        chargeSteps();
        if (unionSet.add(obj)) {
          orderedOut.add(obj);
        }
      }
    }

    _taskStack.add(
      _ResolveDerivedPredicateValuesTask(
        focusNode: focusNode,
        predicate: predicate,
        bindings: bindings,
        unionSet: unionSet,
        orderedOut: orderedOut,
        onComplete: onComplete,
      ),
    );
  }

  /// Evaluates a single `PropertyShape`'s `sh:values` (`!isDefaultValue`) or
  /// `sh:defaultValue` (`isDefaultValue`) at [focusNode], guarding cycles via
  /// `PropertyValuesKey(propShape.id, focusNode, isDefaultValue: isDefaultValue)`
  /// and caching iff `minCycleDepth >= myDepth && propShape.isDeterministic`.
  void _pushEvalSinglePropertyShapeDerived(
    PropertyShape propShape,
    RdfTerm focusNode, {
    required bool isDefaultValue,
    required void Function(EvalOutcome<List<RdfTerm>> outcome) onOutcome,
  }) {
    final expr = isDefaultValue ? propShape.defaultValue : propShape.values;
    if (expr == null) {
      onOutcome(EvalOutcome.ok(const <RdfTerm>[]));
      return;
    }
    if (isInlineConstantExpression(expr)) {
      onOutcome(EvalOutcome.ok(evaluateInlineConstantExpression(expr)));
      return;
    }

    final key = PropertyValuesKey(
      propShape.id,
      focusNode,
      isDefaultValue: isDefaultValue,
    );
    final memoHit = _derivedValuesMemo[key];
    if (memoHit != null) {
      onOutcome(EvalOutcome.ok(memoHit));
      return;
    }

    final slotIri = isDefaultValue ? Shacl.defaultValue.iri : Shacl.values.iri;
    final rawFrame = (
      shape: propShape.id,
      focusNode: focusNode,
      path: propShape.path,
      functionIri: null,
      predicate: slotIri,
    );
    final openDepth = lookupOpenCycleDepth(key);
    if (openDepth != null) {
      onOutcome(
        EvalOutcome.failure(
          buildCurrentFailureTrace(rawFrame),
          minCycleDepth: openDepth,
          reason: 'Recursive derived property evaluation cycle detected.',
        ),
      );
      return;
    }

    final myDepth = pushCycleFrame(key, rawFrame);
    expressionKernel.pushEvaluateExpression(
      this,
      expr,
      focusNode: focusNode,
      scope: ExpressionScope.empty,
      activationFrame: ExpressionActivationFrame(),
      enclosingShapeId: propShape.id,
      slotPredicate: slotIri,
      onComplete: (out) {
        popCycleFrame(key);
        if (out.isSuccess &&
            out.minCycleDepth >= myDepth &&
            propShape.isDeterministic) {
          _derivedValuesMemo[key] = out.value.isEmpty
              ? const <RdfTerm>[]
              : List<RdfTerm>.unmodifiable(out.value);
        }
        onOutcome(out);
      },
    );
  }

  // --------------------------------------------------------------------------
  // Shape Conformance Entry & Condition Expansion
  // --------------------------------------------------------------------------

  void _pushTopLevelShapeValidation(
    Shape shape,
    RdfTerm focusNode, {
    bool alreadyCheckedActive = false,
  }) {
    if (conformsOnly &&
        _hasDisallowedTopLevelResult &&
        !mayProduceFailure(shape)) {
      return;
    }
    _taskStack.add(
      _EnterShapeTask.topLevel(
        shape,
        focusNode,
        alreadyCheckedActive: alreadyCheckedActive,
      ),
    );
  }

  @override
  void pushConformanceProbe(
    Shape shape,
    RdfTerm focusNode,
    void Function(ConformanceOutcome outcome) onOutcome,
  ) => _pushConformanceCheck(shape, focusNode, onOutcome);

  void _pushConformanceCheck(
    Shape shape,
    RdfTerm focusNode,
    void Function(ConformanceOutcome outcome) onOutcome,
  ) {
    chargeSteps();
    if (shape.isStaticallyDeactivated) {
      _taskStack.add(
        CallbackRunTask(() => onOutcome(ConformanceOutcome.conforming())),
      );
      return;
    }
    if (shape.deactivated == null ||
        shape.deactivated is LiteralNodeExpression) {
      final cached = _conformanceMemo[(shape.id, focusNode)];
      if (cached != null) {
        _taskStack.add(CallbackRunTask(() => onOutcome(cached)));
        return;
      }
    }
    _taskStack.add(
      _EnterShapeTask.nested(shape, focusNode, onOutcome: onOutcome),
    );
  }

  List<Shape> _effectiveConditionsFor(Shape shape) {
    if (shape.conditions.isEmpty) {
      return const <Shape>[];
    }
    final out = <Shape>[];
    final seen = <RdfSubject>{};
    for (final c in shape.conditions) {
      if (seen.add(c.id)) {
        out.add(c);
      }
      final extra = ir.expandedConditionAncestorsByShapeId[c.id];
      if (extra != null) {
        for (final anc in extra) {
          if (seen.add(anc.id)) {
            out.add(anc);
          }
        }
      }
    }
    return out;
  }
}

// ============================================================================
// Heap-Allocated Task State Machine (`0` Recursive Dart Calls)
// ============================================================================

/// Evaluates `constraint.deactivatedOverrides` left-to-right under
/// [DeactivatedKey].
final class _EvalConstraintDeactivatedOverridesTask implements RunTask {
  _EvalConstraintDeactivatedOverridesTask({
    required this.constraint,
    required this.focusNode,
    required this.enclosingShapeId,
    required this.onOutcome,
  });

  final CompiledCoreConstraint constraint;
  final RdfTerm focusNode;
  final RdfSubject? enclosingShapeId;
  final void Function(EvalOutcome<bool> outcome) onOutcome;

  int _idx = 0;
  int _minCycleDepth = kNoCycleTaint;
  bool _shortCircuitedInactive = false;
  EvalOutcome<bool>? _failure;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (_failure != null) {
      onOutcome(_failure!);
      return;
    }
    if (_shortCircuitedInactive) {
      onOutcome(EvalOutcome.ok(false, minCycleDepth: _minCycleDepth));
      return;
    }

    final overrides = constraint.deactivatedOverrides;
    while (_idx < overrides.length) {
      final curIdx = _idx++;
      final expr = overrides[curIdx];
      if (expr is LiteralNodeExpression) {
        if (expr.literal == _kTrueBoolean) {
          onOutcome(EvalOutcome.ok(false, minCycleDepth: _minCycleDepth));
          return;
        }
        continue;
      }

      final key = DeactivatedKey(constraint, curIdx, focusNode);
      final rawFrame = (
        shape: enclosingShapeId,
        focusNode: focusNode,
        path: null,
        functionIri: null,
        predicate: Shacl.deactivated.iri,
      );
      final openDepth = run.lookupOpenCycleDepth(key);
      if (openDepth != null) {
        onOutcome(
          EvalOutcome.failure(
            run.buildCurrentFailureTrace(rawFrame),
            minCycleDepth: min(_minCycleDepth, openDepth),
            reason: 'Recursive reifier sh:deactivated cycle detected.',
          ),
        );
        return;
      }

      run._taskStack.add(this);
      run.pushCycleFrame(key, rawFrame);
      run.expressionKernel.pushEvaluateExpression(
        run,
        expr,
        focusNode: focusNode,
        scope: ExpressionScope.empty,
        activationFrame: ExpressionActivationFrame(),
        enclosingShapeId: enclosingShapeId,
        slotPredicate: Shacl.deactivated.iri,
        onComplete: (out) {
          run.popCycleFrame(key);
          _minCycleDepth = min(_minCycleDepth, out.minCycleDepth);
          if (out.isFailure) {
            _failure = EvalOutcome.failure(
              out.failureTrace!,
              minCycleDepth: _minCycleDepth,
              reason: out.failureReason,
            );
            return;
          }
          if (out.value.length == 1) {
            final single = out.value.single;
            if (single == _kTrueBoolean) {
              _shortCircuitedInactive = true;
              return;
            }
            if (single == _kFalseBoolean) {
              return;
            }
          }
          _failure = EvalOutcome.failure(
            run.buildCurrentFailureTrace(rawFrame),
            minCycleDepth: _minCycleDepth,
            reason:
                'Reifier sh:deactivated expression did not evaluate to true or '
                'false.',
          );
        },
      );
      return;
    }

    onOutcome(EvalOutcome.ok(true, minCycleDepth: _minCycleDepth));
  }
}

/// Evaluates dynamic `NodeTarget` expressions (`focusNode = shape.id`) and
/// `WhereTarget` filter shapes inside `_pushResolveTargetNodesForShape`.
final class _ResolveDynamicAndWhereTargetsTask implements RunTask {
  _ResolveDynamicAndWhereTargetsTask({
    required this.shape,
    required this.dynamicNodeTargets,
    required this.whereShapes,
    required this.collected,
    required this.nextCandidate,
    required this.onComplete,
  });

  final Shape shape;
  final List<ShaclNodeExpression> dynamicNodeTargets;
  final List<Shape> whereShapes;
  final Set<RdfTerm> collected;
  final RdfTerm? Function()? nextCandidate;
  final void Function(EvalOutcome<Set<RdfTerm>> outcome) onComplete;

  int _dynTargetIdx = 0;
  int _whereIdx = 0;
  RdfTerm? _currentCandidate;
  int _minCycleDepth = kNoCycleTaint;
  EvalOutcome<Set<RdfTerm>>? _failure;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }

    // Phase 1: Evaluate dynamic `sh:targetNode` expressions (`focusNode = shape.id`).
    if (_dynTargetIdx < dynamicNodeTargets.length) {
      final expr = dynamicNodeTargets[_dynTargetIdx++];
      run._taskStack.add(this);
      run.expressionKernel.pushEvaluateExpression(
        run,
        expr,
        focusNode: shape.id,
        scope: ExpressionScope.empty,
        activationFrame: ExpressionActivationFrame(),
        enclosingShapeId: shape.id,
        slotPredicate: Shacl.targetNode.iri,
        onComplete: (out) {
          _minCycleDepth = min(_minCycleDepth, out.minCycleDepth);
          if (out.isFailure) {
            _failure = EvalOutcome.failure(
              out.failureTrace!,
              minCycleDepth: _minCycleDepth,
              reason: out.failureReason,
            );
            return;
          }
          for (final n in out.value) {
            run.chargeSteps();
            collected.add(n);
          }
        },
      );
      return;
    }

    // Phase 2: Stream `sh:targetWhere` candidates across `dataGraph`.
    if (whereShapes.isEmpty) {
      onComplete(EvalOutcome.ok(collected, minCycleDepth: _minCycleDepth));
      return;
    }

    while (true) {
      if (_currentCandidate == null) {
        _currentCandidate = nextCandidate!();
        _whereIdx = 0;
        if (_currentCandidate == null) {
          onComplete(EvalOutcome.ok(collected, minCycleDepth: _minCycleDepth));
          return;
        }
      }

      final cand = _currentCandidate!;
      if (collected.contains(cand)) {
        while (_whereIdx < whereShapes.length &&
            !run.mayProduceFailure(whereShapes[_whereIdx])) {
          _whereIdx++;
        }
        if (_whereIdx >= whereShapes.length) {
          _currentCandidate = null;
          continue;
        }
      }

      if (_whereIdx >= whereShapes.length) {
        _currentCandidate = null;
        continue;
      }

      final filterShape = whereShapes[_whereIdx++];
      run._taskStack.add(this);
      run._pushConformanceCheck(filterShape, cand, (outcome) {
        _minCycleDepth = min(_minCycleDepth, outcome.minCycleDepth);
        if (outcome.isFailure) {
          _failure = EvalOutcome.failure(
            outcome.failureTrace!,
            minCycleDepth: _minCycleDepth,
            reason: outcome.failureReason,
          );
        } else if (outcome.conforms) {
          collected.add(cand);
        }
      });
      return;
    }
  }
}

/// Resumable single-node target probe evaluating dynamic `NodeTarget`s and
/// `WhereTarget`s without scanning unrelated `dataGraph` subjects.
final class _ProbeSingleNodeDynamicTargetsTask implements RunTask {
  _ProbeSingleNodeDynamicTargetsTask({
    required this.shape,
    required this.candidateNode,
    required this.dynamicNodeTargets,
    required this.whereShapes,
    required this.onComplete,
  });

  final Shape shape;
  final RdfTerm candidateNode;
  final List<ShaclNodeExpression> dynamicNodeTargets;
  final List<Shape> whereShapes;
  final void Function(EvalOutcome<bool> outcome) onComplete;

  int _dynIdx = 0;
  int _whereIdx = 0;
  int _minCycleDepth = kNoCycleTaint;
  bool _matched = false;
  EvalOutcome<bool>? _failure;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }
    if (_matched) {
      onComplete(EvalOutcome.ok(true, minCycleDepth: _minCycleDepth));
      return;
    }

    if (_dynIdx < dynamicNodeTargets.length) {
      final expr = dynamicNodeTargets[_dynIdx++];
      run._taskStack.add(this);
      run.expressionKernel.pushEvaluateExpression(
        run,
        expr,
        focusNode: shape.id,
        scope: ExpressionScope.empty,
        activationFrame: ExpressionActivationFrame(),
        enclosingShapeId: shape.id,
        slotPredicate: Shacl.targetNode.iri,
        onComplete: (out) {
          _minCycleDepth = min(_minCycleDepth, out.minCycleDepth);
          if (out.isFailure) {
            _failure = EvalOutcome.failure(
              out.failureTrace!,
              minCycleDepth: _minCycleDepth,
              reason: out.failureReason,
            );
            return;
          }
          if (out.value.contains(candidateNode)) {
            _matched = true;
          }
        },
      );
      return;
    }

    if (_whereIdx < whereShapes.length) {
      final filterShape = whereShapes[_whereIdx++];
      run._taskStack.add(this);
      run._pushConformanceCheck(filterShape, candidateNode, (outcome) {
        _minCycleDepth = min(_minCycleDepth, outcome.minCycleDepth);
        if (outcome.isFailure) {
          _failure = EvalOutcome.failure(
            outcome.failureTrace!,
            minCycleDepth: _minCycleDepth,
            reason: outcome.failureReason,
          );
        } else if (outcome.conforms) {
          _matched = true;
        }
      });
      return;
    }

    onComplete(EvalOutcome.ok(false, minCycleDepth: _minCycleDepth));
  }
}

/// Resolves all targets of [shape] for whole-graph validation and pushes
/// [_ValidateMatchedTargetNodeTask] per matched target node (so dynamic
/// `shape.deactivated` runs prior to `recordAssignment`).
final class _RunShapeTargetsTask implements RunTask {
  const _RunShapeTargetsTask(this.shape);

  final Shape shape;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (run.conformsOnly &&
        run._hasDisallowedTopLevelResult &&
        !run.mayProduceFailure(shape)) {
      return;
    }

    run._pushResolveTargetNodesForShape(
      shape,
      onOutcome: (res) {
        if (res.isFailure) {
          run.abortTopLevelFailure(res.failureTrace!, res.failureReason);
        }
        final ordered = res.value.toList(growable: false);
        for (var i = ordered.length - 1; i >= 0; i--) {
          run._taskStack.add(_ValidateMatchedTargetNodeTask(shape, ordered[i]));
        }
      },
    );
  }
}

/// Checks dynamic `shape.deactivated(focusNode)` **before** recording a
/// `ShapeAssignment`, then schedules top-level validation if active.
final class _ValidateMatchedTargetNodeTask implements RunTask {
  const _ValidateMatchedTargetNodeTask(this.shape, this.focusNode);

  final Shape shape;
  final RdfTerm focusNode;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (run.conformsOnly &&
        run._hasDisallowedTopLevelResult &&
        !run.mayProduceFailure(shape)) {
      return;
    }
    if (shape.isStaticallyDeactivated) {
      return;
    }
    if (shape.deactivated == null ||
        shape.deactivated is LiteralNodeExpression) {
      run.recordAssignment(focusNode, shape.id);
      run._pushTopLevelShapeValidation(
        shape,
        focusNode,
        alreadyCheckedActive: true,
      );
      return;
    }

    run.pushIsShapeActiveAtNode(shape, focusNode, (actOut) {
      if (actOut.isFailure) {
        run.abortTopLevelFailure(actOut.failureTrace!, actOut.failureReason);
      }
      if (actOut.value) {
        run.recordAssignment(focusNode, shape.id);
        run._pushTopLevelShapeValidation(
          shape,
          focusNode,
          alreadyCheckedActive: true,
        );
      }
    });
  }
}

/// Single-node validation task (`shapeId == null`) probing target membership
/// and forwarding matches into [_ValidateMatchedTargetNodeTask].
final class _SingleNodeTargetValidationTask implements RunTask {
  const _SingleNodeTargetValidationTask(this.shape, this.focusNode);

  final Shape shape;
  final RdfTerm focusNode;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (run.conformsOnly &&
        run._hasDisallowedTopLevelResult &&
        !run.mayProduceFailure(shape)) {
      return;
    }
    run.pushSingleNodeMatchesShapeTargetsProbe(shape, focusNode, (res) {
      if (res.isFailure) {
        run.abortTopLevelFailure(res.failureTrace!, res.failureReason);
      }
      if (res.value) {
        run._taskStack.add(_ValidateMatchedTargetNodeTask(shape, focusNode));
      }
    });
  }
}

/// Implements Core §6.9.3.1 / §3.1.7 and Node Expressions §4.1.4
/// derived-property chaining for `(focusNode, predicate)`:
/// 1. Identifies applicable `PropertyShape`s `P` (`P` active at `focusNode`,
///    and either `focusNode in targetNodes(P)` or at least one active parent
///    `S` with `focusNode in targetNodes(S)` and an active `(S, sh:property, P)`
///    constraint).
/// 2. Unions asserted triples with `P.values` across all applicable `P`.
/// 3. Evaluates `P.defaultValue` across applicable `P` **only when** that union
///    is empty.
final class _ResolveDerivedPredicateValuesTask implements RunTask {
  _ResolveDerivedPredicateValuesTask({
    required this.focusNode,
    required this.predicate,
    required this.bindings,
    required this.unionSet,
    required this.orderedOut,
    required this.onComplete,
  });

  final RdfTerm focusNode;
  final IriTerm predicate;
  final List<DerivedPropertyBinding> bindings;
  final Set<RdfTerm> unionSet;
  final List<RdfTerm> orderedOut;
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  int _phase = 0; // 0: applicability, 1: sh:values, 2: sh:defaultValue
  int _bindingIdx = 0;
  int _subStep = 0; // 0: P active, 1: P targets, 2: parentLinks
  int _linkIdx = 0;
  int _linkStep = 0; // 0: parentS active, 1: parentS targets, 2: link active

  final List<PropertyShape> _applicable = <PropertyShape>[];
  int _evalIdx = 0;
  int _minCycleDepth = kNoCycleTaint;
  EvalOutcome<List<RdfTerm>>? _failure;

  void _recordFailure(
    List<ShaclEvaluationFrame> trace,
    int depth,
    String? reason,
  ) {
    _minCycleDepth = min(_minCycleDepth, depth);
    _failure = EvalOutcome.failure(
      trace,
      minCycleDepth: _minCycleDepth,
      reason: reason,
    );
  }

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }

    if (_phase == 0) {
      if (_bindingIdx >= bindings.length) {
        _phase = 1;
        _evalIdx = 0;
      } else {
        final binding = bindings[_bindingIdx];
        final p = binding.propertyShape;

        if (_subStep == 0) {
          run._taskStack.add(this);
          run.pushIsShapeActiveAtNode(p, focusNode, (actOut) {
            _minCycleDepth = min(_minCycleDepth, actOut.minCycleDepth);
            if (actOut.isFailure) {
              _recordFailure(
                actOut.failureTrace!,
                actOut.minCycleDepth,
                actOut.failureReason,
              );
              return;
            }
            if (!actOut.value) {
              _bindingIdx++;
              _subStep = 0;
            } else {
              _subStep = 1;
            }
          });
          return;
        }

        if (_subStep == 1) {
          run._taskStack.add(this);
          run.pushSingleNodeMatchesShapeTargetsProbe(p, focusNode, (tOut) {
            _minCycleDepth = min(_minCycleDepth, tOut.minCycleDepth);
            if (tOut.isFailure) {
              _recordFailure(
                tOut.failureTrace!,
                tOut.minCycleDepth,
                tOut.failureReason,
              );
              return;
            }
            if (tOut.value) {
              _applicable.add(p);
              _bindingIdx++;
              _subStep = 0;
            } else {
              _subStep = 2;
              _linkIdx = 0;
              _linkStep = 0;
            }
          });
          return;
        }

        // _subStep == 2: check `binding.parentLinks`.
        if (_linkIdx >= binding.parentLinks.length) {
          _bindingIdx++;
          _subStep = 0;
          run._taskStack.add(this);
          return;
        }
        final link = binding.parentLinks[_linkIdx];
        final parentS = link.parentShape;

        if (_linkStep == 0) {
          run._taskStack.add(this);
          run.pushIsShapeActiveAtNode(parentS, focusNode, (actOut) {
            _minCycleDepth = min(_minCycleDepth, actOut.minCycleDepth);
            if (actOut.isFailure) {
              _recordFailure(
                actOut.failureTrace!,
                actOut.minCycleDepth,
                actOut.failureReason,
              );
              return;
            }
            if (!actOut.value) {
              _linkIdx++;
              _linkStep = 0;
            } else {
              _linkStep = 1;
            }
          });
          return;
        }

        if (_linkStep == 1) {
          run._taskStack.add(this);
          run.pushSingleNodeMatchesShapeTargetsProbe(parentS, focusNode, (
            tOut,
          ) {
            _minCycleDepth = min(_minCycleDepth, tOut.minCycleDepth);
            if (tOut.isFailure) {
              _recordFailure(
                tOut.failureTrace!,
                tOut.minCycleDepth,
                tOut.failureReason,
              );
              return;
            }
            if (!tOut.value) {
              _linkIdx++;
              _linkStep = 0;
            } else {
              _linkStep = 2;
            }
          });
          return;
        }

        // _linkStep == 2: check `(parentS, sh:property, P)` reifier `sh:deactivated`.
        run._taskStack.add(this);
        run.pushIsConstraintActiveAtNode(
          link.propertyConstraint,
          focusNode,
          enclosingShapeId: parentS.id,
          onOutcome: (cAct) {
            _minCycleDepth = min(_minCycleDepth, cAct.minCycleDepth);
            if (cAct.isFailure) {
              _recordFailure(
                cAct.failureTrace!,
                cAct.minCycleDepth,
                cAct.failureReason,
              );
              return;
            }
            if (cAct.value) {
              _applicable.add(p);
              _bindingIdx++;
              _subStep = 0;
            } else {
              _linkIdx++;
              _linkStep = 0;
            }
          },
        );
        return;
      }
    }

    // Phase 1: Union `sh:values` (`isDefaultValue: false`) across applicable `P`.
    if (_phase == 1) {
      while (_evalIdx < _applicable.length) {
        final p = _applicable[_evalIdx++];
        if (p.values == null) {
          continue;
        }
        run._taskStack.add(this);
        run._pushEvalSinglePropertyShapeDerived(
          p,
          focusNode,
          isDefaultValue: false,
          onOutcome: (vOut) {
            _minCycleDepth = min(_minCycleDepth, vOut.minCycleDepth);
            if (vOut.isFailure) {
              _recordFailure(
                vOut.failureTrace!,
                vOut.minCycleDepth,
                vOut.failureReason,
              );
              return;
            }
            for (final v in vOut.value) {
              run.chargeSteps();
              if (unionSet.add(v)) {
                orderedOut.add(v);
              }
            }
          },
        );
        return;
      }

      if (unionSet.isNotEmpty) {
        onComplete(EvalOutcome.ok(orderedOut, minCycleDepth: _minCycleDepth));
        return;
      }
      _phase = 2;
      _evalIdx = 0;
    }

    // Phase 2: Fallback `sh:defaultValue` (`isDefaultValue: true`) when union is empty.
    while (_evalIdx < _applicable.length) {
      final p = _applicable[_evalIdx++];
      if (p.defaultValue == null) {
        continue;
      }
      run._taskStack.add(this);
      run._pushEvalSinglePropertyShapeDerived(
        p,
        focusNode,
        isDefaultValue: true,
        onOutcome: (dOut) {
          _minCycleDepth = min(_minCycleDepth, dOut.minCycleDepth);
          if (dOut.isFailure) {
            _recordFailure(
              dOut.failureTrace!,
              dOut.minCycleDepth,
              dOut.failureReason,
            );
            return;
          }
          for (final v in dOut.value) {
            run.chargeSteps();
            if (unionSet.add(v)) {
              orderedOut.add(v);
            }
          }
        },
      );
      return;
    }

    onComplete(EvalOutcome.ok(orderedOut, minCycleDepth: _minCycleDepth));
  }
}

/// Active frame state for evaluating `(shape, focusNode)`.
final class _ShapeFrameState {
  _ShapeFrameState({
    required this.shape,
    required this.focusNode,
    required this.stackDepth,
    required this.isTopLevel,
    int initialMinCycleDepth = kNoCycleTaint,
    this.onOutcome,
  }) : minCycleDepth = initialMinCycleDepth;

  final Shape shape;
  final RdfTerm focusNode;
  final int stackDepth;
  final bool isTopLevel;
  final void Function(ConformanceOutcome outcome)? onOutcome;

  List<ShaclEvaluationFrame>? failureTrace;
  String? failureReason;
  int minCycleDepth;
  bool hasDisallowedResult = false;
  final List<ValidationResult> detailResults = <ValidationResult>[];

  void recordCycleDepth(int depth) {
    if (depth < minCycleDepth) {
      minCycleDepth = depth;
    }
  }

  void recordFailure(
    List<ShaclEvaluationFrame> trace,
    int cycleDepth, [
    String? reason,
  ]) {
    if (failureTrace == null) {
      failureTrace = trace;
      failureReason = reason;
    }
    recordCycleDepth(cycleDepth);
  }

  void emitResult(_ValidationRun run, ValidationResult result) {
    if (isTopLevel) {
      run.emitTopLevelResult(result);
      return;
    }
    final disallowed = run.conformanceDisallows.contains(result.resultSeverity);
    if (disallowed) {
      hasDisallowedResult = true;
      if (run.options.includeDetails) {
        detailResults.add(result);
      }
    }
  }
}

/// Entry task for `(shape, focusNode)` handling static/dynamic `sh:deactivated`,
/// `_conformanceMemo` lookup, `ShapeConformanceKey` cycle detection, and
/// scheduling of [_ExitShapeTask] plus condition / constraint tasks.
final class _EnterShapeTask implements RunTask {
  const _EnterShapeTask._({
    required this.shape,
    required this.focusNode,
    required this.isTopLevel,
    required this.alreadyCheckedActive,
    required this.preEntryMinCycleDepth,
    this.onOutcome,
  });

  factory _EnterShapeTask.topLevel(
    Shape shape,
    RdfTerm focusNode, {
    bool alreadyCheckedActive = false,
    int preEntryMinCycleDepth = kNoCycleTaint,
  }) => _EnterShapeTask._(
    shape: shape,
    focusNode: focusNode,
    isTopLevel: true,
    alreadyCheckedActive: alreadyCheckedActive,
    preEntryMinCycleDepth: preEntryMinCycleDepth,
  );

  factory _EnterShapeTask.nested(
    Shape shape,
    RdfTerm focusNode, {
    bool alreadyCheckedActive = false,
    int preEntryMinCycleDepth = kNoCycleTaint,
    required void Function(ConformanceOutcome outcome) onOutcome,
  }) => _EnterShapeTask._(
    shape: shape,
    focusNode: focusNode,
    isTopLevel: false,
    alreadyCheckedActive: alreadyCheckedActive,
    preEntryMinCycleDepth: preEntryMinCycleDepth,
    onOutcome: onOutcome,
  );

  final Shape shape;
  final RdfTerm focusNode;
  final bool isTopLevel;
  final bool alreadyCheckedActive;
  final int preEntryMinCycleDepth;
  final void Function(ConformanceOutcome outcome)? onOutcome;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    run.chargeSteps();

    if (!alreadyCheckedActive) {
      if (shape.isStaticallyDeactivated) {
        if (!isTopLevel) {
          onOutcome!(ConformanceOutcome.conforming());
        }
        return;
      }
      if (shape.deactivated != null &&
          shape.deactivated is! LiteralNodeExpression) {
        if (!isTopLevel) {
          final cached = run._conformanceMemo[(shape.id, focusNode)];
          if (cached != null) {
            onOutcome!(cached);
            return;
          }
        }
        run.pushIsShapeActiveAtNode(shape, focusNode, (actOut) {
          if (actOut.isFailure) {
            if (isTopLevel) {
              run.abortTopLevelFailure(
                actOut.failureTrace!,
                actOut.failureReason,
              );
            } else {
              onOutcome!(
                ConformanceOutcome.failure(
                  actOut.failureTrace!,
                  minCycleDepth: actOut.minCycleDepth,
                  reason: actOut.failureReason,
                ),
              );
            }
            return;
          }
          if (!actOut.value) {
            if (!isTopLevel) {
              final curSpineDepth = run._openSpine.length;
              final conf = ConformanceOutcome.conforming(
                minCycleDepth: actOut.minCycleDepth,
              );
              if (actOut.minCycleDepth >= curSpineDepth &&
                  shape.isDeterministic) {
                run._conformanceMemo[(shape.id, focusNode)] = conf
                    .withoutCycleTaint();
              }
              onOutcome!(conf);
            }
            return;
          }
          run._taskStack.add(
            isTopLevel
                ? _EnterShapeTask.topLevel(
                    shape,
                    focusNode,
                    alreadyCheckedActive: true,
                    preEntryMinCycleDepth: actOut.minCycleDepth,
                  )
                : _EnterShapeTask.nested(
                    shape,
                    focusNode,
                    alreadyCheckedActive: true,
                    preEntryMinCycleDepth: actOut.minCycleDepth,
                    onOutcome: onOutcome!,
                  ),
          );
        });
        return;
      }
    }

    if (!isTopLevel) {
      final cached = run._conformanceMemo[(shape.id, focusNode)];
      if (cached != null) {
        onOutcome!(cached);
        return;
      }
    } else if (run.conformsOnly &&
        run._hasDisallowedTopLevelResult &&
        !run.mayProduceFailure(shape)) {
      return;
    }

    final curShape = shape;
    final key = ShapeConformanceKey(curShape.id, focusNode);
    final rawFrame = (
      shape: curShape.id,
      focusNode: focusNode,
      path: curShape is PropertyShape ? curShape.path : null,
      functionIri: null,
      predicate: null,
    );
    final openDepth = run.lookupOpenCycleDepth(key);
    if (openDepth != null) {
      final elided = run.buildCurrentFailureTrace(rawFrame);
      if (isTopLevel) {
        run.abortTopLevelFailure(
          elided,
          'Recursive shape evaluation cycle detected during SHACL validation.',
        );
      }
      onOutcome!(
        ConformanceOutcome.failure(
          elided,
          minCycleDepth: min(preEntryMinCycleDepth, openDepth),
          reason: 'Recursive shape evaluation cycle detected during SHACL validation.',
        ),
      );
      return;
    }

    final myDepth = run.pushCycleFrame(key, rawFrame);
    final frame = _ShapeFrameState(
      shape: curShape,
      focusNode: focusNode,
      stackDepth: myDepth,
      isTopLevel: isTopLevel,
      initialMinCycleDepth: preEntryMinCycleDepth,
      onOutcome: onOutcome,
    );

    run._taskStack.add(_ExitShapeTask(frame, key));

    final conditions = run._effectiveConditionsFor(curShape);
    if (conditions.isNotEmpty) {
      run._taskStack.add(_StepConditionsTask(frame, conditions));
    } else {
      run._taskStack.add(_StartConstraintsTask(frame));
    }
  }
}

/// Post-order exit task paired with [_EnterShapeTask] that pops [key] from the
/// active spine and caches nested outcomes iff
/// `frame.minCycleDepth >= frame.stackDepth && frame.shape.isDeterministic`.
final class _ExitShapeTask implements RunTask {
  const _ExitShapeTask(this.frame, this.key);

  final _ShapeFrameState frame;
  final ShapeConformanceKey key;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    run.popCycleFrame(key);

    if (frame.isTopLevel) {
      if (frame.failureTrace != null) {
        run.abortTopLevelFailure(frame.failureTrace!, frame.failureReason);
      }
      return;
    }

    final ConformanceOutcome outcome;
    if (frame.failureTrace != null) {
      outcome = ConformanceOutcome.failure(
        frame.failureTrace!,
        minCycleDepth: frame.minCycleDepth,
        reason: frame.failureReason,
      );
    } else if (frame.hasDisallowedResult) {
      outcome = ConformanceOutcome.nonConforming(
        details: frame.detailResults,
        minCycleDepth: frame.minCycleDepth,
      );
    } else {
      outcome = ConformanceOutcome.conforming(
        minCycleDepth: frame.minCycleDepth,
      );
    }

    if (!outcome.isFailure &&
        frame.minCycleDepth >= frame.stackDepth &&
        frame.shape.isDeterministic) {
      run._conformanceMemo[(frame.shape.id, frame.focusNode)] = outcome
          .withoutCycleTaint();
    }

    frame.onOutcome!(outcome);
  }
}

/// Evaluates `sh:condition` (plus Core §3.1.7 class-shape superclass conditions)
/// before scheduling [_StartConstraintsTask] iff all conditions conform.
final class _StepConditionsTask implements RunTask {
  _StepConditionsTask(this.frame, this.conditions);

  final _ShapeFrameState frame;
  final List<Shape> conditions;

  int _idx = 0;
  bool _anyNonConforming = false;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null) {
      return;
    }
    while (_idx < conditions.length) {
      final cond = conditions[_idx++];
      if (_anyNonConforming && !run.mayProduceFailure(cond)) {
        continue;
      }
      run._taskStack.add(this);
      run._pushConformanceCheck(cond, frame.focusNode, (outcome) {
        frame.recordCycleDepth(outcome.minCycleDepth);
        if (outcome.isFailure) {
          frame.recordFailure(
            outcome.failureTrace!,
            outcome.minCycleDepth,
            outcome.failureReason,
          );
        } else if (!outcome.conforms) {
          _anyNonConforming = true;
        }
      });
      return;
    }

    if (!_anyNonConforming && frame.failureTrace == null) {
      run._taskStack.add(_StartConstraintsTask(frame));
    }
  }
}

/// Resolves `valueNodes` for [frame] per Core §6.9.4.1 / §6.9.4.2 (inline when
/// constant, or suspending on the heap task stack when `PropertyShape.values` /
/// `defaultValue` is a non-constant expression) and schedules
/// [_StepConstraintsTask].
final class _StartConstraintsTask implements RunTask {
  _StartConstraintsTask(this.frame);

  final _ShapeFrameState frame;

  Set<RdfTerm>? _valueSet;
  int _phase = 0; // 0: init/path + values, 1: defaultValue, 2: launch

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null) {
      return;
    }
    final s = frame.shape;
    if (s.constraints.isEmpty && !s.mayProduceFailure) {
      return;
    }

    if (s is NodeShape) {
      run.chargeSteps();
      if (s.constraints.isEmpty) {
        return;
      }
      final set = <RdfTerm>{frame.focusNode};
      run._taskStack.add(
        _StepConstraintsTask(frame, <RdfTerm>[frame.focusNode], set),
      );
      return;
    }

    final propShape = s as PropertyShape;
    final valExpr = propShape.values;
    final defExpr = propShape.defaultValue;
    final inlineValues = valExpr == null || isInlineConstantExpression(valExpr);
    final inlineDefault =
        defExpr == null || isInlineConstantExpression(defExpr);

    if (inlineValues && inlineDefault) {
      final values = evaluatePropertyPath(
        run.dataGraph,
        frame.focusNode,
        propShape.path,
        run.chargeSteps,
      );
      if (valExpr != null) {
        for (final v in evaluateInlineConstantExpression(valExpr)) {
          run.chargeSteps();
          values.add(v);
        }
      }
      if (values.isEmpty && defExpr != null) {
        for (final v in evaluateInlineConstantExpression(defExpr)) {
          run.chargeSteps();
          values.add(v);
        }
      }
      if (propShape.constraints.isEmpty) {
        return;
      }
      run._taskStack.add(
        _StepConstraintsTask(frame, values.toList(growable: false), values),
      );
      return;
    }

    if (_phase == 0) {
      _valueSet = evaluatePropertyPath(
        run.dataGraph,
        frame.focusNode,
        propShape.path,
        run.chargeSteps,
      );
      _phase = 1;
      if (valExpr != null) {
        run._taskStack.add(this);
        run._pushEvalSinglePropertyShapeDerived(
          propShape,
          frame.focusNode,
          isDefaultValue: false,
          onOutcome: (out) {
            frame.recordCycleDepth(out.minCycleDepth);
            if (out.isFailure) {
              frame.recordFailure(
                out.failureTrace!,
                out.minCycleDepth,
                out.failureReason,
              );
              return;
            }
            for (final v in out.value) {
              run.chargeSteps();
              _valueSet!.add(v);
            }
          },
        );
        return;
      }
    }

    if (_phase == 1) {
      _phase = 2;
      if (_valueSet!.isEmpty && defExpr != null) {
        run._taskStack.add(this);
        run._pushEvalSinglePropertyShapeDerived(
          propShape,
          frame.focusNode,
          isDefaultValue: true,
          onOutcome: (out) {
            frame.recordCycleDepth(out.minCycleDepth);
            if (out.isFailure) {
              frame.recordFailure(
                out.failureTrace!,
                out.minCycleDepth,
                out.failureReason,
              );
              return;
            }
            for (final v in out.value) {
              run.chargeSteps();
              _valueSet!.add(v);
            }
          },
        );
        return;
      }
    }

    if (frame.failureTrace != null || propShape.constraints.isEmpty) {
      return;
    }
    final resolved = _valueSet!;
    run._taskStack.add(
      _StepConstraintsTask(frame, resolved.toList(growable: false), resolved),
    );
  }
}

/// Iterates sequentially over `frame.shape.constraints`, checking static or
/// dynamic `constraint.deactivatedOverrides` first across all `41` components,
/// never skipping `constraint.mayFail` tasks, evaluating static local Core
/// constraints inline, and dispatching shape-delegating / Section 7 / Section 8
/// constraints to heap tasks.
final class _StepConstraintsTask implements RunTask {
  _StepConstraintsTask(this.frame, this.valueNodes, this.valueNodeSet);

  final _ShapeFrameState frame;
  final List<RdfTerm> valueNodes;
  final Set<RdfTerm> valueNodeSet;

  int _constraintIdx = 0;
  CompiledCoreConstraint? _pendingActiveConstraint;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    final constraints = frame.shape.constraints;

    while (true) {
      if (frame.failureTrace != null) {
        return;
      }

      CompiledCoreConstraint constraint;
      if (_pendingActiveConstraint != null) {
        constraint = _pendingActiveConstraint!;
        _pendingActiveConstraint = null;
      } else {
        if (_constraintIdx >= constraints.length) {
          return;
        }
        constraint = constraints[_constraintIdx++] as CompiledCoreConstraint;

        if (!frame.isTopLevel &&
            frame.hasDisallowedResult &&
            !run.options.includeDetails &&
            !constraint.mayFail) {
          continue;
        }

        final overrides = constraint.deactivatedOverrides;
        if (overrides.isNotEmpty) {
          var hasDynamicOverride = false;
          var staticallyDeactivated = false;
          for (final ov in overrides) {
            if (ov is LiteralNodeExpression) {
              if (ov.literal == _kTrueBoolean) {
                staticallyDeactivated = true;
                break;
              }
            } else {
              hasDynamicOverride = true;
              break;
            }
          }
          if (staticallyDeactivated) {
            continue;
          }
          if (hasDynamicOverride) {
            run._taskStack.add(this);
            run.pushIsConstraintActiveAtNode(
              constraint,
              frame.focusNode,
              enclosingShapeId: frame.shape.id,
              onOutcome: (actOut) {
                frame.recordCycleDepth(actOut.minCycleDepth);
                if (actOut.isFailure) {
                  frame.recordFailure(
                    actOut.failureTrace!,
                    actOut.minCycleDepth,
                    actOut.failureReason,
                  );
                  return;
                }
                if (actOut.value) {
                  _pendingActiveConstraint = constraint;
                }
              },
            );
            return;
          }
        }
      }

      if (isLocalCoreConstraint(constraint)) {
        if (!frame.isTopLevel &&
            frame.hasDisallowedResult &&
            !run.options.includeDetails &&
            !constraint.mayFail) {
          continue;
        }
        evaluateLocalCoreConstraint(
          constraint: constraint,
          shape: frame.shape,
          focusNode: frame.focusNode,
          valueNodes: valueNodes,
          valueNodeSet: valueNodeSet,
          dataGraph: run.dataGraph,
          ir: run.ir,
          rdfNilClean: run.rdfNilClean,
          quotas: run.quotas,
          subClassesOf: run.subClassesOf,
          chargeSteps: run.chargeSteps,
          emitResult: (r) => frame.emitResult(run, r),
        );
        continue;
      }

      if (_constraintIdx < constraints.length) {
        run._taskStack.add(this);
      }
      _pushDelegatedConstraintTask(run, constraint);
      return;
    }
  }

  void _pushDelegatedConstraintTask(
    _ValidationRun run,
    CompiledCoreConstraint constraint,
  ) {
    switch (constraint) {
      case PropertyCoreConstraint(:final shape):
        if (frame.isTopLevel) {
          for (var i = valueNodes.length - 1; i >= 0; i--) {
            run._pushTopLevelShapeValidation(shape, valueNodes[i]);
          }
        } else {
          run._taskStack.add(
            _NestedPropertyConstraintTask(
              frame: frame,
              propShape: shape,
              valueNodes: valueNodes,
            ),
          );
        }

      case NodeCoreConstraint(:final shape):
        run._taskStack.add(
          _PerValueSingleShapeTask(
            frame: frame,
            constraint: constraint,
            targetShape: shape,
            valueNodes: valueNodes,
            negate: false,
          ),
        );

      case NotCoreConstraint(:final shape):
        run._taskStack.add(
          _PerValueSingleShapeTask(
            frame: frame,
            constraint: constraint,
            targetShape: shape,
            valueNodes: valueNodes,
            negate: true,
          ),
        );

      case AndCoreConstraint(:final shapes):
        run._taskStack.add(
          _PerValueCombinatorTask(
            frame: frame,
            constraint: constraint,
            memberShapes: shapes,
            valueNodes: valueNodes,
            kind: _CombinatorKind.and_,
          ),
        );

      case OrCoreConstraint(:final shapes):
        run._taskStack.add(
          _PerValueCombinatorTask(
            frame: frame,
            constraint: constraint,
            memberShapes: shapes,
            valueNodes: valueNodes,
            kind: _CombinatorKind.or_,
          ),
        );

      case XoneCoreConstraint(:final shapes):
        run._taskStack.add(
          _PerValueCombinatorTask(
            frame: frame,
            constraint: constraint,
            memberShapes: shapes,
            valueNodes: valueNodes,
            kind: _CombinatorKind.xone,
          ),
        );

      case SomeValueCoreConstraint(:final shape):
        run._taskStack.add(
          _SomeValueConstraintTask(
            frame: frame,
            constraint: constraint,
            targetShape: shape,
            valueNodes: valueNodes,
          ),
        );

      case MemberShapeCoreConstraint(:final memberShape):
        run._taskStack.add(
          _MemberShapeConstraintTask(
            frame: frame,
            constraint: constraint,
            memberShape: memberShape,
            valueNodes: valueNodes,
          ),
        );

      case QualifiedMinCountCoreConstraint(
        :final valueShape,
        :final minCount,
        :final disjoint,
        :final siblingShapes,
      ):
        run._taskStack.add(
          _QualifiedCountConstraintTask(
            frame: frame,
            constraint: constraint,
            valueShape: valueShape,
            disjoint: disjoint,
            siblingShapes: siblingShapes,
            valueNodes: valueNodes,
            minCount: minCount,
            maxCount: null,
          ),
        );

      case QualifiedMaxCountCoreConstraint(
        :final valueShape,
        :final maxCount,
        :final disjoint,
        :final siblingShapes,
      ):
        run._taskStack.add(
          _QualifiedCountConstraintTask(
            frame: frame,
            constraint: constraint,
            valueShape: valueShape,
            disjoint: disjoint,
            siblingShapes: siblingShapes,
            valueNodes: valueNodes,
            minCount: null,
            maxCount: maxCount,
          ),
        );

      case ReifierShapeCoreConstraint(
        :final reifierShape,
        :final reificationRequired,
      ):
        run._taskStack.add(
          _ReifierShapeConstraintTask(
            frame: frame,
            constraint: constraint,
            reifierShape: reifierShape,
            reificationRequired: reificationRequired,
            valueNodes: valueNodes,
          ),
        );

      case UniqueValuesForCoreConstraint(:final properties):
        run._taskStack.add(
          _UniqueValuesForConstraintTask(
            frame: frame,
            constraint: constraint,
            properties: properties,
            valueNodes: valueNodes,
          ),
        );

      case ExpressionCoreConstraint() ||
          NodeByExpressionCoreConstraint() ||
          DynamicCoreConstraint():
        run.expressionKernel.pushExtensionOrDynamicConstraint(
          run,
          constraint: constraint,
          shape: frame.shape,
          focusNode: frame.focusNode,
          valueNodes: valueNodes,
          valueNodeSet: valueNodeSet,
          emitResult: (r) => frame.emitResult(run, r),
          recordCycleDepth: frame.recordCycleDepth,
          recordFailure: frame.recordFailure,
          pushQualifiedCountDelegate:
              (valueShape, disjoint, siblingShapes, minCount, maxCount) {
                run._taskStack.add(
                  _QualifiedCountConstraintTask(
                    frame: frame,
                    constraint: constraint,
                    valueShape: valueShape,
                    disjoint: disjoint,
                    siblingShapes: siblingShapes,
                    valueNodes: valueNodes,
                    minCount: minCount,
                    maxCount: maxCount,
                  ),
                );
              },
          pushReifierShapeDelegate: (reifierShape, reificationRequired) {
            run._taskStack.add(
              _ReifierShapeConstraintTask(
                frame: frame,
                constraint: constraint,
                reifierShape: reifierShape,
                reificationRequired: reificationRequired,
                valueNodes: valueNodes,
              ),
            );
          },
          pushUniqueValuesDelegate: (properties) {
            run._taskStack.add(
              _UniqueValuesForConstraintTask(
                frame: frame,
                constraint: constraint,
                properties: properties,
                valueNodes: valueNodes,
              ),
            );
          },
        );

      default:
        throw StateError('Unhandled constraint ${constraint.runtimeType}');
    }
  }
}

final class _NestedPropertyConstraintTask implements RunTask {
  _NestedPropertyConstraintTask({
    required this.frame,
    required this.propShape,
    required this.valueNodes,
  });

  final _ShapeFrameState frame;
  final PropertyShape propShape;
  final List<RdfTerm> valueNodes;
  int _idx = 0;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null) {
      return;
    }
    if (frame.hasDisallowedResult &&
        !run.options.includeDetails &&
        !run.mayProduceFailure(propShape)) {
      return;
    }
    if (_idx >= valueNodes.length) {
      return;
    }
    final v = valueNodes[_idx++];
    if (_idx < valueNodes.length) {
      run._taskStack.add(this);
    }
    run._pushConformanceCheck(propShape, v, (outcome) {
      frame.recordCycleDepth(outcome.minCycleDepth);
      if (outcome.isFailure) {
        frame.recordFailure(
          outcome.failureTrace!,
          outcome.minCycleDepth,
          outcome.failureReason,
        );
      } else if (!outcome.conforms) {
        frame.hasDisallowedResult = true;
        if (run.options.includeDetails) {
          frame.detailResults.addAll(outcome.details);
        }
      }
    });
  }
}

final class _PerValueSingleShapeTask implements RunTask {
  _PerValueSingleShapeTask({
    required this.frame,
    required this.constraint,
    required this.targetShape,
    required this.valueNodes,
    required this.negate,
  });

  final _ShapeFrameState frame;
  final CompiledCoreConstraint constraint;
  final Shape targetShape;
  final List<RdfTerm> valueNodes;
  final bool negate;
  int _idx = 0;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null) {
      return;
    }
    if (!frame.isTopLevel &&
        frame.hasDisallowedResult &&
        !run.options.includeDetails &&
        !run.mayProduceFailure(targetShape)) {
      return;
    }
    if (_idx >= valueNodes.length) {
      return;
    }
    final v = valueNodes[_idx++];
    if (_idx < valueNodes.length) {
      run._taskStack.add(this);
    }
    run._pushConformanceCheck(targetShape, v, (outcome) {
      frame.recordCycleDepth(outcome.minCycleDepth);
      if (outcome.isFailure) {
        frame.recordFailure(
          outcome.failureTrace!,
          outcome.minCycleDepth,
          outcome.failureReason,
        );
        return;
      }
      final failed = negate ? outcome.conforms : !outcome.conforms;
      if (failed) {
        frame.emitResult(
          run,
          makeMeteredValidationResult(
            shape: frame.shape,
            constraint: constraint,
            focusNode: frame.focusNode,
            quotas: run.quotas,
            value: v,
            details: (!negate && run.options.includeDetails)
                ? outcome.details
                : const <ValidationResult>[],
          ),
        );
      }
    });
  }
}

enum _CombinatorKind { and_, or_, xone }

final class _PerValueCombinatorTask implements RunTask {
  _PerValueCombinatorTask({
    required this.frame,
    required this.constraint,
    required this.memberShapes,
    required this.valueNodes,
    required this.kind,
  });

  final _ShapeFrameState frame;
  final CompiledCoreConstraint constraint;
  final List<Shape> memberShapes;
  final List<RdfTerm> valueNodes;
  final _CombinatorKind kind;

  int _valIdx = 0;
  int _memberIdx = 0;
  int _conformCount = 0;
  bool _anyNonConforming = false;
  final List<ValidationResult> _valueDetails = <ValidationResult>[];

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null) {
      return;
    }
    while (_valIdx < valueNodes.length) {
      final v = valueNodes[_valIdx];

      while (_memberIdx < memberShapes.length) {
        final member = memberShapes[_memberIdx++];
        final canSkip = switch (kind) {
          _CombinatorKind.and_ =>
            _anyNonConforming &&
                !run.options.includeDetails &&
                !run.mayProduceFailure(member),
          _CombinatorKind.or_ =>
            _conformCount > 0 && !run.mayProduceFailure(member),
          _CombinatorKind.xone =>
            _conformCount >= 2 && !run.mayProduceFailure(member),
        };
        if (canSkip) {
          continue;
        }

        run._taskStack.add(this);
        run._pushConformanceCheck(member, v, (outcome) {
          frame.recordCycleDepth(outcome.minCycleDepth);
          if (outcome.isFailure) {
            frame.recordFailure(
              outcome.failureTrace!,
              outcome.minCycleDepth,
              outcome.failureReason,
            );
            return;
          }
          if (outcome.conforms) {
            _conformCount++;
          } else {
            _anyNonConforming = true;
            if (run.options.includeDetails) {
              _valueDetails.addAll(outcome.details);
            }
          }
        });
        return;
      }

      final violated = switch (kind) {
        _CombinatorKind.and_ => _anyNonConforming,
        _CombinatorKind.or_ => _conformCount == 0,
        _CombinatorKind.xone => _conformCount != 1,
      };
      if (violated) {
        final includeChildDetails =
            run.options.includeDetails &&
            (kind != _CombinatorKind.xone || _conformCount == 0);
        frame.emitResult(
          run,
          makeMeteredValidationResult(
            shape: frame.shape,
            constraint: constraint,
            focusNode: frame.focusNode,
            quotas: run.quotas,
            value: v,
            details: includeChildDetails
                ? List<ValidationResult>.of(_valueDetails)
                : const <ValidationResult>[],
          ),
        );
      }

      _valIdx++;
      _memberIdx = 0;
      _conformCount = 0;
      _anyNonConforming = false;
      _valueDetails.clear();
    }
  }
}

final class _SomeValueConstraintTask implements RunTask {
  _SomeValueConstraintTask({
    required this.frame,
    required this.constraint,
    required this.targetShape,
    required this.valueNodes,
  });

  final _ShapeFrameState frame;
  final SomeValueCoreConstraint constraint;
  final Shape targetShape;
  final List<RdfTerm> valueNodes;

  int _idx = 0;
  bool _satisfied = false;
  List<ShaclEvaluationFrame>? _firstFailureTrace;
  String? _firstFailureReason;
  int _minFailureOrMissCycleDepth = kNoCycleTaint;
  final List<ValidationResult> _collectedDetails = <ValidationResult>[];

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null || _satisfied) {
      return;
    }
    if (valueNodes.isEmpty) {
      frame.emitResult(
        run,
        makeMeteredValidationResult(
          shape: frame.shape,
          constraint: constraint,
          focusNode: frame.focusNode,
          quotas: run.quotas,
        ),
      );
      return;
    }

    if (_idx >= valueNodes.length) {
      frame.recordCycleDepth(_minFailureOrMissCycleDepth);
      if (_firstFailureTrace != null) {
        frame.recordFailure(
          _firstFailureTrace!,
          _minFailureOrMissCycleDepth,
          _firstFailureReason,
        );
      } else {
        frame.emitResult(
          run,
          makeMeteredValidationResult(
            shape: frame.shape,
            constraint: constraint,
            focusNode: frame.focusNode,
            quotas: run.quotas,
            details: run.options.includeDetails
                ? _collectedDetails
                : const <ValidationResult>[],
          ),
        );
      }
      return;
    }

    final v = valueNodes[_idx++];
    run._taskStack.add(this);
    run._pushConformanceCheck(targetShape, v, (outcome) {
      // Always propagate cycle-depth taint even when existential `sh:someValue`
      // suppresses an earlier sibling failure!
      if (outcome.minCycleDepth < _minFailureOrMissCycleDepth) {
        _minFailureOrMissCycleDepth = outcome.minCycleDepth;
      }
      if (outcome.conforms) {
        _satisfied = true;
        frame.recordCycleDepth(_minFailureOrMissCycleDepth);
        return;
      }
      if (outcome.isFailure) {
        if (_firstFailureTrace == null) {
          _firstFailureTrace = outcome.failureTrace;
          _firstFailureReason = outcome.failureReason;
        }
      } else if (run.options.includeDetails) {
        _collectedDetails.addAll(outcome.details);
      }
    });
  }
}

final class _MemberShapeConstraintTask implements RunTask {
  _MemberShapeConstraintTask({
    required this.frame,
    required this.constraint,
    required this.memberShape,
    required this.valueNodes,
  });

  final _ShapeFrameState frame;
  final MemberShapeCoreConstraint constraint;
  final NodeShape memberShape;
  final List<RdfTerm> valueNodes;

  int _valIdx = 0;
  List<RdfTerm>? _currentListMembers;
  int _memberIdx = 0;
  bool _anyMemberNonConforming = false;
  final List<ValidationResult> _listDetails = <ValidationResult>[];

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null) {
      return;
    }
    while (_valIdx < valueNodes.length) {
      final v = valueNodes[_valIdx];
      if (_currentListMembers == null) {
        final members = tryReadRuntimeShaclList(
          run.dataGraph,
          v,
          rdfNilClean: run.rdfNilClean,
          quotas: run.quotas,
          chargeSteps: run.chargeSteps,
        );
        if (members == null) {
          frame.emitResult(
            run,
            makeMeteredValidationResult(
              shape: frame.shape,
              constraint: constraint,
              focusNode: frame.focusNode,
              quotas: run.quotas,
              value: v,
            ),
          );
          _valIdx++;
          continue;
        }
        _currentListMembers = members;
        _memberIdx = 0;
        _anyMemberNonConforming = false;
        _listDetails.clear();
      }

      final members = _currentListMembers!;
      while (_memberIdx < members.length) {
        if (_anyMemberNonConforming &&
            !run.options.includeDetails &&
            !run.mayProduceFailure(memberShape)) {
          _memberIdx = members.length;
          break;
        }
        final m = members[_memberIdx++];
        run._taskStack.add(this);
        run._pushConformanceCheck(memberShape, m, (outcome) {
          frame.recordCycleDepth(outcome.minCycleDepth);
          if (outcome.isFailure) {
            frame.recordFailure(
              outcome.failureTrace!,
              outcome.minCycleDepth,
              outcome.failureReason,
            );
          } else if (!outcome.conforms) {
            _anyMemberNonConforming = true;
            if (run.options.includeDetails) {
              _listDetails.addAll(outcome.details);
            }
          }
        });
        return;
      }

      if (_anyMemberNonConforming) {
        frame.emitResult(
          run,
          makeMeteredValidationResult(
            shape: frame.shape,
            constraint: constraint,
            focusNode: frame.focusNode,
            quotas: run.quotas,
            value: v,
            details: run.options.includeDetails
                ? List<ValidationResult>.of(_listDetails)
                : const <ValidationResult>[],
          ),
        );
      }

      _valIdx++;
      _currentListMembers = null;
    }
  }
}

final class _QualifiedCountConstraintTask implements RunTask {
  _QualifiedCountConstraintTask({
    required this.frame,
    required this.constraint,
    required this.valueShape,
    required this.disjoint,
    required this.siblingShapes,
    required this.valueNodes,
    required this.minCount,
    required this.maxCount,
  });

  final _ShapeFrameState frame;
  final CompiledCoreConstraint constraint;
  final Shape valueShape;
  final bool disjoint;
  final List<Shape> siblingShapes;
  final List<RdfTerm> valueNodes;
  final BigInt? minCount;
  final BigInt? maxCount;

  int _valIdx = 0;
  bool _checkingSiblings = false;
  int _sibIdx = 0;
  bool _matchedAnySibling = false;
  int _qualifiedCount = 0;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null) {
      return;
    }
    while (_valIdx < valueNodes.length) {
      final v = valueNodes[_valIdx];
      if (!_checkingSiblings) {
        run._taskStack.add(this);
        run._pushConformanceCheck(valueShape, v, (outcome) {
          frame.recordCycleDepth(outcome.minCycleDepth);
          if (outcome.isFailure) {
            frame.recordFailure(
              outcome.failureTrace!,
              outcome.minCycleDepth,
              outcome.failureReason,
            );
            return;
          }
          if (!outcome.conforms) {
            _valIdx++;
            return;
          }
          if (!disjoint || siblingShapes.isEmpty) {
            _qualifiedCount++;
            _valIdx++;
            return;
          }
          _checkingSiblings = true;
          _sibIdx = 0;
          _matchedAnySibling = false;
        });
        return;
      }

      while (_sibIdx < siblingShapes.length) {
        final sib = siblingShapes[_sibIdx++];
        if (_matchedAnySibling && !run.mayProduceFailure(sib)) {
          continue;
        }
        run._taskStack.add(this);
        run._pushConformanceCheck(sib, v, (outcome) {
          frame.recordCycleDepth(outcome.minCycleDepth);
          if (outcome.isFailure) {
            frame.recordFailure(
              outcome.failureTrace!,
              outcome.minCycleDepth,
              outcome.failureReason,
            );
          } else if (outcome.conforms) {
            _matchedAnySibling = true;
          }
        });
        return;
      }

      if (!_matchedAnySibling) {
        _qualifiedCount++;
      }
      _checkingSiblings = false;
      _valIdx++;
    }

    final bigCount = BigInt.from(_qualifiedCount);
    final violated =
        (minCount != null && bigCount < minCount!) ||
        (maxCount != null && bigCount > maxCount!);
    if (violated) {
      frame.emitResult(
        run,
        makeMeteredValidationResult(
          shape: frame.shape,
          constraint: constraint,
          focusNode: frame.focusNode,
          quotas: run.quotas,
        ),
      );
    }
  }
}

final class _ReifierShapeConstraintTask implements RunTask {
  _ReifierShapeConstraintTask({
    required this.frame,
    required this.constraint,
    required this.reifierShape,
    required this.reificationRequired,
    required this.valueNodes,
  });

  final _ShapeFrameState frame;
  final CompiledCoreConstraint constraint;
  final NodeShape reifierShape;
  final bool reificationRequired;
  final List<RdfTerm> valueNodes;

  int _valIdx = 0;
  List<RdfSubject>? _currentReifiers;
  int _reifIdx = 0;

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null) {
      return;
    }
    final propShape = frame.shape as PropertyShape;
    final pathIri = (propShape.path as PredicatePath).predicate;

    while (_valIdx < valueNodes.length) {
      final v = valueNodes[_valIdx];
      if (_currentReifiers == null) {
        final reifiers = <RdfSubject>[];
        if (frame.focusNode is RdfSubject) {
          final tt = TripleTerm.from(frame.focusNode as RdfSubject, pathIri, v);
          for (final t in run.dataGraph.match(
            predicate: Rdf.reifies,
            object: tt,
          )) {
            run.chargeSteps();
            reifiers.add(t.subject);
          }
        }
        if (reifiers.isEmpty) {
          if (reificationRequired) {
            frame.emitResult(
              run,
              makeMeteredValidationResult(
                shape: frame.shape,
                constraint: constraint,
                focusNode: frame.focusNode,
                quotas: run.quotas,
                value: v,
              ),
            );
          }
          _valIdx++;
          continue;
        }
        _currentReifiers = reifiers;
        _reifIdx = 0;
      }

      final reifiers = _currentReifiers!;
      if (_reifIdx < reifiers.length) {
        final r = reifiers[_reifIdx++];
        run._taskStack.add(this);
        run._pushConformanceCheck(reifierShape, r, (outcome) {
          frame.recordCycleDepth(outcome.minCycleDepth);
          if (outcome.isFailure) {
            frame.recordFailure(
              outcome.failureTrace!,
              outcome.minCycleDepth,
              outcome.failureReason,
            );
          } else if (!outcome.conforms) {
            frame.emitResult(
              run,
              makeMeteredValidationResult(
                shape: frame.shape,
                constraint: constraint,
                focusNode: frame.focusNode,
                quotas: run.quotas,
                value: v,
                details: run.options.includeDetails
                    ? outcome.details
                    : const <ValidationResult>[],
              ),
            );
          }
        });
        return;
      }

      _currentReifiers = null;
      _valIdx++;
    }
  }
}

final class _UniqueValuesForConstraintTask implements RunTask {
  _UniqueValuesForConstraintTask({
    required this.frame,
    required this.constraint,
    required this.properties,
    required this.valueNodes,
  });

  final _ShapeFrameState frame;
  final CompiledCoreConstraint constraint;
  final List<IriTerm> properties;
  final List<RdfTerm> valueNodes;

  static ValueTuple<IriTerm> _canonicalKeyTuple(List<IriTerm> props) {
    final sorted = props.toSet().toList()
      ..sort((a, b) => compareCodePoints(a.value, b.value));
    return ValueTuple<IriTerm>(sorted);
  }

  @override
  void step(ValidationRunHost host) {
    final run = host as _ValidationRun;
    if (frame.failureTrace != null || properties.isEmpty) {
      return;
    }
    final cacheKey = (frame.shape.id, _canonicalKeyTuple(properties));
    final existingIndex = run._uniqueValuesIndexCache[cacheKey];
    if (existingIndex != null) {
      _evaluateAgainstIndex(run, existingIndex);
      return;
    }

    final baseSpineDepth = run._openSpine.length;
    run._pushResolveTargetNodesForShape(
      frame.shape,
      onOutcome: (targetOut) {
        frame.recordCycleDepth(targetOut.minCycleDepth);
        if (targetOut.isFailure) {
          frame.recordFailure(
            targetOut.failureTrace!,
            targetOut.minCycleDepth,
            targetOut.failureReason,
          );
          return;
        }
        final built = UniqueValuesBucketIndex.build(
          dataGraph: run.dataGraph,
          targetNodes: targetOut.value,
          properties: properties,
          chargeSteps: run.chargeSteps,
        );
        if (targetOut.minCycleDepth >= baseSpineDepth &&
            frame.shape.targetsAreDeterministic) {
          run._uniqueValuesIndexCache[cacheKey] = built;
        }
        _evaluateAgainstIndex(run, built);
      },
    );
  }

  void _evaluateAgainstIndex(
    _ValidationRun run,
    UniqueValuesBucketIndex index,
  ) {
    for (final v in valueNodes) {
      run.chargeSteps();
      if (index.collidesWithAnotherTarget(run.dataGraph, v, run.chargeSteps)) {
        frame.emitResult(
          run,
          makeMeteredValidationResult(
            shape: frame.shape,
            constraint: constraint,
            focusNode: frame.focusNode,
            quotas: run.quotas,
          ),
        );
      }
    }
  }
}
