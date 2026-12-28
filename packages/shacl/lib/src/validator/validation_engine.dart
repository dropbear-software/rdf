/// Synchronous `O(1)`-call-stack 3-valued SHACL 1.2 Core validation engine.
///
/// [ShapesGraph] delegates whole-graph and single-node validation to a
/// single-use [_ValidationRun] execution context governed by five invariants:
/// 1. **Iterative LIFO task machine:** [_ValidationRun._drainTaskStack] pumps
///    heap-allocated [_RunTask] objects (`0` recursive Dart calls). Sibling
///    shapes and focus nodes are pushed onto `_taskStack` in reverse order
///    (`n - 1` down to `0`) so LIFO popping executes them in deterministic
///    forward discovery order.
/// 2. **Top-level vs. nested 3-valued frames:** Top-level frames
///    ([_EnterShapeTask.topLevel]) emit violated constraints directly into
///    [ValidationReport.results] and expand `sh:property` children at top
///    level. Nested frames ([_EnterShapeTask.nested], used by `sh:targetWhere`,
///    `sh:condition`, logical combinators, and shape-based constraints) compute
///    a 3-valued [_ConformanceOutcome]: `conforming`, `nonConforming`, or
///    `evaluationFailure`.
/// 3. **Stack-relative cycle-taint isolation (`minCycleDepth`):** Re-entering
///    an open `(shape.id, focusNode)` pair at open-stack index `d` produces a
///    Core §6.7.1 `evaluationFailure` tainted with `minCycleDepth = d`. When a
///    nested frame exits at `stackDepth` ([_ExitShapeTask]), its outcome is
///    cached in `_conformanceMemo` **iff** `frame.minCycleDepth >=
///    frame.stackDepth`—meaning the outcome did not depend on any open cycle
///    ancestor strictly above `frame.stackDepth`.
/// 4. **Failure propagation vs. existential suppression:** Universal and
///    combinator constraints propagate `evaluationFailure` upward (aborting the
///    run with [ShaclEvaluationFailureException] at top level per Core
///    §6.10.7), whereas `sh:someValue` ([_SomeValueConstraintTask]) suppresses
///    sibling failures whenever at least one value node conforms (Core
///    §6.10.8.3).
/// 5. **Cycle-safe `mayProduceFailure` short-circuiting:** Early exits in
///    `conformsOnly` mode and decided boolean combinators skip remaining shapes
///    only when [CompiledShapesGraphIr.mayProduceFailureByShapeId] proves the
///    skipped subgraph is statically cycle-free, ensuring [ShapesGraph.conforms]
///    never hides a [ShaclEvaluationFailureException].
library;

import 'dart:collection';

import 'package:rdf_dart/rdf_dart.dart';

import '../compiler/shapes_compiler.dart';
import '../exception.dart';
import '../model/shacl_ast.dart';
import '../model/validation_report.dart';
import '../quotas.dart';
import '../vocab/shacl_vocab.dart';
import 'constraint_validators.dart';
import 'entailment_contract.dart';
import 'path_evaluator.dart';

/// Sentinel stack depth (`2^30 - 1`, within 30-bit JS Smi range) indicating
/// that a [_ConformanceOutcome] or [_ShapeFrameState] did not encounter any
/// active open-ancestor cycle back-edge.
const int _kNoCycleTaint = 0x3FFFFFFF;

/// Immutable, zero-retained-graph compiled W3C SHACL 1.2 Core shapes graph.
///
/// Compile an RDF shapes [Graph] once via [ShapesGraph.compile] (after optional
/// `owl:imports` resolution via `assembleShapesGraph` or
/// `assembleShapesGraphAsync`) and reuse this instance safely across any number
/// of data graphs with [validate], [conforms], [validateNode], and
/// [conformsNode].
final class ShapesGraph {
  ShapesGraph._(this._ir);

  /// Compiled zero-retained-graph intermediate representation backing this
  /// [ShapesGraph].
  final CompiledShapesGraphIr _ir;

  /// Synchronously compiles [shapesGraph] into an immutable [ShapesGraph],
  /// checking all W3C SHACL 1.2 Core §6.12 syntax rules and pre-extracting all
  /// validation structures so zero raw [Graph] references are retained.
  ///
  /// Throws [ShaclIllFormedShapesGraphException] on fatal Core §6.12 syntax
  /// errors, [ShaclUnsupportedProfileException] on active non-Core SHACL 1.2
  /// extension hooks, and [ShaclQuotaException] if compile-time ceilings in
  /// `options.quotas` are exceeded.
  static ShapesGraph compile(
    Graph shapesGraph, {
    CompileOptions options = const CompileOptions(),
  }) => ShapesGraph._(compileShapesGraph(shapesGraph, options: options));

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
      dataGraph: effectiveGraph,
      options: options,
      conformsOnly: false,
    );
    return run.executeWholeGraph();
  }

  /// Evaluates whether [dataGraph] conforms to this [ShapesGraph], skipping
  /// remaining cycle-free target assignments in `O(1)` per assignment once a
  /// disallowed violation is found while preserving [validate]'s exact
  /// [ShaclEvaluationFailureException] behavior on cyclic shapes.
  bool conforms(
    Graph dataGraph, {
    ValidationOptions options = const ValidationOptions(),
  }) {
    final effectiveGraph = _prepareDataGraph(dataGraph, options);
    final run = _ValidationRun(
      shapesGraph: this,
      ir: _ir,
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
      dataGraph: effectiveGraph,
      options: options,
      conformsOnly: true,
    );
    return run
        .executeSingleNode(focusNode, explicitShape: explicitShape)
        .conforms;
  }

  /// Resolves an optional caller-supplied [shapeId] to its compiled [Shape], or
  /// throws [ArgumentError] if [shapeId] is unknown.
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

  /// Applies [ValidationOptions.entailmentStrategy] when [entailmentRegimes]
  /// contains regimes not listed in [ValidationOptions.assumedEntailments], or
  /// fails closed with [ShaclUnsupportedProfileException] if no strategy was
  /// supplied.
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
// Synchronous O(1)-Stack 3-Valued Heap-Frame Validation Engine
// ============================================================================

/// Three-valued result (`conforming`, `nonConforming`, or `evaluationFailure`)
/// produced by evaluating a nested `(shape, focusNode)` conformance check.
final class _ConformanceOutcome {
  const _ConformanceOutcome._({
    required this.conforms,
    required this.failureTrace,
    required this.details,
    required this.minCycleDepth,
  });

  /// Creates a conforming outcome with optional cycle-taint depth
  /// [minCycleDepth].
  factory _ConformanceOutcome.conforming({
    int minCycleDepth = _kNoCycleTaint,
  }) => _ConformanceOutcome._(
    conforms: true,
    failureTrace: null,
    details: const <ValidationResult>[],
    minCycleDepth: minCycleDepth,
  );

  /// Creates a non-conforming outcome carrying optional nested `sh:detail`
  /// [details] and cycle-taint depth [minCycleDepth].
  factory _ConformanceOutcome.nonConforming({
    List<ValidationResult> details = const <ValidationResult>[],
    int minCycleDepth = _kNoCycleTaint,
  }) => _ConformanceOutcome._(
    conforms: false,
    failureTrace: null,
    details: details.isEmpty
        ? const <ValidationResult>[]
        : List<ValidationResult>.unmodifiable(details),
    minCycleDepth: minCycleDepth,
  );

  /// Creates a Core §6.7.1 `evaluationFailure` outcome with elided cycle
  /// [trace] and open-ancestor taint depth [minCycleDepth].
  factory _ConformanceOutcome.failure(
    List<ShaclEvaluationFrame> trace, {
    required int minCycleDepth,
  }) => _ConformanceOutcome._(
    conforms: false,
    failureTrace: trace,
    details: const <ValidationResult>[],
    minCycleDepth: minCycleDepth,
  );

  /// Whether the focus node conformed to the evaluated shape (`false` for both
  /// `nonConforming` and `evaluationFailure`).
  final bool conforms;

  /// Non-null elided recursion trace when this outcome represents a Core §6.7.1
  /// `evaluationFailure`.
  final List<ShaclEvaluationFrame>? failureTrace;

  /// Nested `sh:detail` child results collected when
  /// [ValidationOptions.includeDetails] is `true`.
  final List<ValidationResult> details;

  /// Minimum 0-based `_openShapeStack` depth of any active cycle back-edge
  /// encountered while computing this outcome ([_kNoCycleTaint] when untainted).
  final int minCycleDepth;

  /// Whether this outcome is the third truth value (`evaluationFailure`) rather
  /// than boolean conformance/non-conformance.
  bool get isFailure => failureTrace != null;

  /// Returns a copy of this outcome with [minCycleDepth] cleared to
  /// [_kNoCycleTaint] once the enclosing cycle root has exited.
  _ConformanceOutcome withoutCycleTaint() => _ConformanceOutcome._(
    conforms: conforms,
    failureTrace: failureTrace,
    details: details,
    minCycleDepth: _kNoCycleTaint,
  );
}

/// Per-invocation mutable execution context for a single [ShapesGraph]
/// validation or conformance run.
final class _ValidationRun {
  _ValidationRun({
    required this.shapesGraph,
    required this.ir,
    required this.dataGraph,
    required this.options,
    required this.conformsOnly,
  }) : quotas = options.quotas,
       conformanceDisallows =
           options.conformanceDisallows ?? ShaclSeverity.defaultDisallowed,
       rdfNilClean =
           dataGraph.objectsOf(Rdf.nil, Rdf.first).isEmpty &&
           dataGraph.objectsOf(Rdf.nil, Rdf.rest).isEmpty;

  /// Public [ShapesGraph] wrapper owning [ir].
  final ShapesGraph shapesGraph;

  /// Compiled shapes-graph intermediate representation.
  final CompiledShapesGraphIr ir;

  /// Effective data graph (post-entailment when an entailment strategy ran).
  final Graph dataGraph;

  /// Caller-supplied runtime validation options.
  final ValidationOptions options;

  /// Active runtime resource ceilings (`options.quotas`).
  final ShaclQuotas quotas;

  /// Effective set of severities that falsify `ValidationReport.conforms`.
  final Set<ShaclSeverity> conformanceDisallows;

  /// Whether this run was invoked via [ShapesGraph.conforms] or
  /// [ShapesGraph.conformsNode] (skipping report result allocation and enabling
  /// cycle-safe top-level short-circuiting).
  final bool conformsOnly;

  /// Whether `rdf:nil` has zero outgoing `rdf:first` / `rdf:rest` triples in
  /// [dataGraph] (precomputed once for runtime `SHACL-list` checks).
  final bool rdfNilClean;

  /// LIFO work stack of pending [_RunTask] state machines.
  final List<_RunTask> _taskStack = <_RunTask>[];

  /// Ordered active `(shape, focusNode)` evaluation spine used to construct
  /// [ShaclEvaluationFailureException.redactedTrace] on cycle detection.
  final List<(Shape, RdfTerm)> _openShapeStack = <(Shape, RdfTerm)>[];

  /// `O(1)` lookup from active `(shape.id, focusNode)` to its 0-based index in
  /// [_openShapeStack].
  final Map<(RdfSubject, RdfTerm), int> _openAncestorDepthByKey =
      <(RdfSubject, RdfTerm), int>{};

  /// Per-run memoization table of cycle-untainted nested `(shape.id, focusNode)`
  /// conformance outcomes.
  final Map<(RdfSubject, RdfTerm), _ConformanceOutcome> _conformanceMemo =
      <(RdfSubject, RdfTerm), _ConformanceOutcome>{};

  /// Accumulated top-level [ValidationResult]s when [conformsOnly] is `false`.
  final List<ValidationResult> _topLevelResults = <ValidationResult>[];

  /// Deduplicated `(focusNode, sourceShape)` assignments recorded when
  /// [ValidationOptions.includeShapeAssignments] is `true`.
  final Set<ShapeAssignment> _recordedAssignments = <ShapeAssignment>{};

  /// Cached `targetNodes(S)` sets keyed by shape ID (reused across
  /// `sh:uniqueValuesFor` evaluations on the same shape).
  final Map<RdfSubject, Set<RdfTerm>> _targetNodesCache =
      <RdfSubject, Set<RdfTerm>>{};

  /// Cached [UniqueValuesBucketIndex] instances keyed by `(shape.id,
  /// constraint)` so composite-key collision tables build at most once per
  /// shape per run.
  final Map<
    (RdfSubject, UniqueValuesForCoreConstraint),
    UniqueValuesBucketIndex
  >
  _uniqueValuesIndexCache =
      <(RdfSubject, UniqueValuesForCoreConstraint), UniqueValuesBucketIndex>{};

  /// Lazily initialized reverse `super -> {sub}` `rdfs:subClassOf` adjacency
  /// map over [dataGraph] (and [ir] when
  /// [ValidationOptions.subClassOfInShapesGraph] is `true`).
  Map<RdfTerm, Set<RdfTerm>>? _reverseSubClassAdj;

  /// Memoized reflexive-transitive `{c | c rdfs:subClassOf* superClass}` sets.
  final Map<RdfTerm, Set<RdfTerm>> _subClassesClosureCache =
      <RdfTerm, Set<RdfTerm>>{};

  /// Cumulative evaluation steps charged against
  /// [ShaclQuotas.maxEvaluationSteps].
  int _steps = 0;

  /// Cumulative emitted validation-result subtree nodes and shape assignments
  /// charged against [ShaclQuotas.maxValidationResults].
  int _emittedQuotaItems = 0;

  /// Whether at least one top-level result with a severity in
  /// [conformanceDisallows] has been emitted during this run.
  bool _hasDisallowedTopLevelResult = false;

  /// Charges [delta] abstract evaluation steps against
  /// [ShaclQuotas.maxEvaluationSteps].
  void chargeSteps([int delta = 1]) {
    _steps += delta;
    if (_steps > quotas.maxEvaluationSteps) {
      throw ShaclQuotaException(
        'Validation exceeded maxEvaluationSteps (${quotas.maxEvaluationSteps}).',
        kind: ShaclQuotaKind.maxEvaluationSteps,
        limit: quotas.maxEvaluationSteps,
        observed: _steps,
      );
    }
  }

  /// Checks whether [shape]'s reachable forward dependency subgraph can enter a
  /// recursion cycle (`false` when statically proven acyclic at compile time).
  bool mayProduceFailure(Shape shape) =>
      ir.mayProduceFailureByShapeId[shape.id] ?? true;

  /// Checks whether [shape] is active (not deactivated via `sh:deactivated`).
  bool isShapeActive(Shape shape) =>
      shape.deactivated == null ||
      !isDeactivatedExpressionTrue(shape.deactivated!);

  /// Records a target `(focusNode, sourceShape)` assignment prior to
  /// `sh:condition` filtering when [ValidationOptions.includeShapeAssignments]
  /// is `true` (Core §6.9.1.5 & §6.9.3), metering against
  /// [ShaclQuotas.maxValidationResults].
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

  /// Appends a top-level [result] (metering its unrolled detail subtree size
  /// against [ShaclQuotas.maxValidationResults]), or records only its
  /// conformance impact when [conformsOnly] is `true`.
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

  /// Aborts validation immediately with [ShaclEvaluationFailureException] when
  /// an unsuppressed Core §6.7.1 recursion failure reaches top level.
  Never abortTopLevelFailure(List<ShaclEvaluationFrame> trace) =>
      throw ShaclEvaluationFailureException(
        'Recursive shape evaluation cycle detected during SHACL validation.',
        trace: trace,
      );

  /// Computes and memoizes `{c | c rdfs:subClassOf* superClass}` over
  /// [dataGraph] (plus [CompiledShapesGraphIr.shapesGraphSuperClasses] when
  /// [ValidationOptions.subClassOfInShapesGraph] is `true`).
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

  /// Runs whole-graph validation across all active target-bearing shapes and
  /// explicit `(focusNode, sh:shape, shapeIri)` links in [dataGraph].
  ValidationReport executeWholeGraph() {
    // Index explicit `(focusNode, sh:shape, shapeIri)` triples in `dataGraph`
    // once (`sIri is IriTerm`, enforcing `shape-nodeKind` by ignoring non-IRIs).
    final explicitShapeTargets = <IriTerm, List<RdfTerm>>{};
    for (final t in dataGraph.match(predicate: Shacl.shape)) {
      chargeSteps();
      final obj = t.object;
      if (obj is IriTerm && ir.shapesById.containsKey(obj)) {
        (explicitShapeTargets[obj] ??= <RdfTerm>[]).add(t.subject);
      }
    }

    // Push per-shape target resolution + validation tasks in reverse order so
    // shapes execute in deterministic discovery order.
    final activeShapes = <Shape>[];
    for (final s in ir.shapes) {
      if (!isShapeActive(s)) {
        continue;
      }
      final hasExplicit =
          s.id is IriTerm && explicitShapeTargets.containsKey(s.id as IriTerm);
      if (s.targets.isNotEmpty || hasExplicit) {
        activeShapes.add(s);
      }
    }

    for (var i = activeShapes.length - 1; i >= 0; i--) {
      final shape = activeShapes[i];
      final explicitNodes = shape.id is IriTerm
          ? (explicitShapeTargets[shape.id as IriTerm] ?? const <RdfTerm>[])
          : const <RdfTerm>[];
      _taskStack.add(
        _RunShapeTargetsTask(shape: shape, explicitShapeNodes: explicitNodes),
      );
    }

    _drainTaskStack();
    return _buildReport();
  }

  /// Runs single-node validation for [focusNode] against [explicitShape] (when
  /// non-null) or against all active shapes whose targets or `sh:shape` triples
  /// match [focusNode].
  ValidationReport executeSingleNode(
    RdfTerm focusNode, {
    required Shape? explicitShape,
  }) {
    if (explicitShape != null) {
      if (isShapeActive(explicitShape)) {
        recordAssignment(focusNode, explicitShape.id);
        _pushTopLevelShapeValidation(explicitShape, focusNode);
        _drainTaskStack();
      }
      return _buildReport();
    }

    // `shapeId == null`: validate `focusNode` against active shapes whose
    // declared targets match `focusNode` or whose IRI appears in
    // `(focusNode, sh:shape, sIri)` in `dataGraph`.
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
      if (!isShapeActive(s)) {
        continue;
      }
      final directlyLinked =
          s.id is IriTerm && explicitShapeIrisOnNode.contains(s.id as IriTerm);
      if (directlyLinked) {
        _taskStack.add(_ValidateMatchedTargetNodeTask(s, focusNode));
      } else if (s.targets.isNotEmpty) {
        _taskStack.add(_CheckSingleNodeMatchesShapeTargetsTask(s, focusNode));
      }
    }

    _drainTaskStack();
    return _buildReport();
  }

  /// Executes tasks from [_taskStack] in LIFO order until the stack is empty.
  void _drainTaskStack() {
    while (_taskStack.isNotEmpty) {
      final task = _taskStack.removeLast();
      task.step(this);
    }
  }

  /// Materializes the final [ValidationReport] once [_drainTaskStack] finishes.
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

  /// Pushes computation of `targetNodes(shape)` (including `(n, sh:shape,
  /// shape.id)` when `shape.id is IriTerm`) onto `_taskStack`, caching the
  /// deduplicated `Set<RdfTerm>` in `_targetNodesCache[shape.id]`.
  void _pushResolveTargetNodesForShape(
    Shape shape, {
    required void Function(Set<RdfTerm> targets) onResolved,
    required void Function(List<ShaclEvaluationFrame> trace) onFailure,
  }) {
    final cached = _targetNodesCache[shape.id];
    if (cached != null) {
      _taskStack.add(_CallbackTask(() => onResolved(cached)));
      return;
    }

    final collected = <RdfTerm>{};
    final whereShapes = <Shape>[];

    for (final target in shape.targets) {
      switch (target) {
        case NodeTarget(:final expression):
          for (final n in evaluateCoreNodeExpression(expression)) {
            chargeSteps();
            collected.add(n);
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
        default:
          break;
      }
    }

    if (shape.id is IriTerm) {
      final shapeIri = shape.id as IriTerm;
      for (final t in dataGraph.match(
        predicate: Shacl.shape,
        object: shapeIri,
      )) {
        chargeSteps();
        collected.add(t.subject);
      }
    }

    if (whereShapes.isEmpty) {
      _targetNodesCache[shape.id] = collected;
      _taskStack.add(_CallbackTask(() => onResolved(collected)));
      return;
    }

    _taskStack.add(
      _StreamWhereTargetsIntoSetTask(
        dataGraph: dataGraph,
        whereShapes: whereShapes,
        collected: collected,
        onComplete: () {
          _targetNodesCache[shape.id] = collected;
          onResolved(collected);
        },
        onFailure: onFailure,
      ),
    );
  }

  /// Pushes a top-level validation frame for `([shape], [focusNode])`, skipping
  /// cycle-free shapes in `O(1)` when [conformsOnly] is already falsified.
  void _pushTopLevelShapeValidation(Shape shape, RdfTerm focusNode) {
    if (conformsOnly &&
        _hasDisallowedTopLevelResult &&
        !mayProduceFailure(shape)) {
      return;
    }
    _taskStack.add(_EnterShapeTask.topLevel(shape, focusNode));
  }

  /// Pushes a nested 3-valued conformance check for `([shape], [focusNode])`,
  /// serving hits from [_conformanceMemo] or short-circuiting deactivated
  /// shapes via [_CallbackTask].
  void _pushConformanceCheck(
    Shape shape,
    RdfTerm focusNode,
    void Function(_ConformanceOutcome outcome) onOutcome,
  ) {
    chargeSteps();
    if (!isShapeActive(shape)) {
      _taskStack.add(
        _CallbackTask(() => onOutcome(_ConformanceOutcome.conforming())),
      );
      return;
    }
    final cached = _conformanceMemo[(shape.id, focusNode)];
    if (cached != null) {
      _taskStack.add(_CallbackTask(() => onOutcome(cached)));
      return;
    }
    _taskStack.add(
      _EnterShapeTask.nested(shape, focusNode, onOutcome: onOutcome),
    );
  }

  /// Expands [shape]'s direct `sh:condition` list with any precomputed Core
  /// §3.1.7 class-shape superclass condition ancestors, preserving order and
  /// deduplicating by shape ID.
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

/// Single resumable instruction on [_ValidationRun._taskStack].
abstract interface class _RunTask {
  /// Executes one bounded non-recursive step of this task against [run],
  /// optionally re-pushing `this` and child tasks onto [run]'s `_taskStack` to
  /// suspend and resume across nested conformance checks.
  void step(_ValidationRun run);
}

/// Lightweight continuation task invoking [_fn] when popped from `_taskStack`.
final class _CallbackTask implements _RunTask {
  const _CallbackTask(this._fn);

  /// Deferred zero-argument continuation closure.
  final void Function() _fn;

  @override
  void step(_ValidationRun run) => _fn();
}

/// Resolves all targets of [shape] for whole-graph validation, deduplicating
/// `(focusNode, shape.id)` assignments prior to `sh:condition` evaluation.
final class _RunShapeTargetsTask implements _RunTask {
  _RunShapeTargetsTask({required this.shape, required this.explicitShapeNodes});

  /// Target-bearing active shape whose targets are being resolved.
  final Shape shape;

  /// Focus nodes explicitly linked via `(focusNode, sh:shape, shape.id)` in
  /// `dataGraph`.
  final List<RdfTerm> explicitShapeNodes;

  @override
  void step(_ValidationRun run) {
    if (run.conformsOnly &&
        run._hasDisallowedTopLevelResult &&
        !run.mayProduceFailure(shape)) {
      return;
    }

    // Fast path when shape has zero WhereTargets: collect synchronously without
    // allocating a WhereTarget streamer.
    final hasWhere = shape.targets.any((t) => t is WhereTarget);
    if (!hasWhere) {
      final targets = <RdfTerm>{};
      for (final target in shape.targets) {
        switch (target) {
          case NodeTarget(:final expression):
            for (final n in evaluateCoreNodeExpression(expression)) {
              run.chargeSteps();
              targets.add(n);
            }
          case ClassTarget(:final classIri):
            for (final subCls in run.subClassesOf(classIri)) {
              for (final t in run.dataGraph.match(
                predicate: Rdf.type,
                object: subCls,
              )) {
                run.chargeSteps();
                targets.add(t.subject);
              }
            }
          case SubjectsOfTarget(:final predicate):
            for (final t in run.dataGraph.match(predicate: predicate)) {
              run.chargeSteps();
              targets.add(t.subject);
            }
          case ObjectsOfTarget(:final predicate):
            for (final t in run.dataGraph.match(predicate: predicate)) {
              run.chargeSteps();
              targets.add(t.object);
            }
          default:
            break;
        }
      }
      for (final n in explicitShapeNodes) {
        targets.add(n);
      }
      run._targetNodesCache[shape.id] = targets;
      final ordered = targets.toList(growable: false);
      for (final focus in ordered) {
        run.recordAssignment(focus, shape.id);
      }
      for (var i = ordered.length - 1; i >= 0; i--) {
        run._pushTopLevelShapeValidation(shape, ordered[i]);
      }
      return;
    }

    run._pushResolveTargetNodesForShape(
      shape,
      onResolved: (targets) {
        final ordered = targets.toList(growable: false);
        for (final focus in ordered) {
          run.recordAssignment(focus, shape.id);
        }
        for (var i = ordered.length - 1; i >= 0; i--) {
          run._pushTopLevelShapeValidation(shape, ordered[i]);
        }
      },
      onFailure: run.abortTopLevelFailure,
    );
  }
}

/// Records a matched single-node shape assignment and pushes top-level
/// validation for `([shape], [focusNode])`.
final class _ValidateMatchedTargetNodeTask implements _RunTask {
  const _ValidateMatchedTargetNodeTask(this.shape, this.focusNode);

  /// Active shape matched to [focusNode] via `(focusNode, sh:shape, shape.id)`.
  final Shape shape;

  /// Focus node being validated in [ShapesGraph.validateNode] /
  /// [ShapesGraph.conformsNode].
  final RdfTerm focusNode;

  @override
  void step(_ValidationRun run) {
    run.recordAssignment(focusNode, shape.id);
    run._pushTopLevelShapeValidation(shape, focusNode);
  }
}

/// Incrementally tests whether [focusNode] matches any declared target of
/// [shape] during single-node validation (`shapeId == null`), short-circuiting
/// as soon as the first target matches.
final class _CheckSingleNodeMatchesShapeTargetsTask implements _RunTask {
  _CheckSingleNodeMatchesShapeTargetsTask(this.shape, this.focusNode);

  /// Candidate target-bearing active shape.
  final Shape shape;

  /// Single focus node being tested for target membership.
  final RdfTerm focusNode;

  /// Cursor into [_whereShapes] across resumable `sh:targetWhere` checks.
  int _whereIdx = 0;

  /// Filter shapes from [WhereTarget]s on [shape], populated only if non-where
  /// targets did not already match [focusNode].
  List<Shape>? _whereShapes;

  /// Whether direct (non-`sh:targetWhere`) targets have already been checked.
  bool _checkedNonWhere = false;

  @override
  void step(_ValidationRun run) {
    final node = focusNode;
    if (!_checkedNonWhere) {
      _checkedNonWhere = true;
      final wheres = <Shape>[];
      for (final target in shape.targets) {
        run.chargeSteps();
        switch (target) {
          case NodeTarget(:final expression):
            if (evaluateCoreNodeExpression(expression).contains(node)) {
              run.recordAssignment(node, shape.id);
              run._pushTopLevelShapeValidation(shape, node);
              return;
            }
          case ClassTarget(:final classIri):
            if (node is RdfSubject) {
              final subs = run.subClassesOf(classIri);
              for (final dt in run.dataGraph.objectsOf(node, Rdf.type)) {
                run.chargeSteps();
                if (subs.contains(dt)) {
                  run.recordAssignment(node, shape.id);
                  run._pushTopLevelShapeValidation(shape, node);
                  return;
                }
              }
            }
          case SubjectsOfTarget(:final predicate):
            if (node is RdfSubject &&
                run.dataGraph.objectsOf(node, predicate).isNotEmpty) {
              run.recordAssignment(node, shape.id);
              run._pushTopLevelShapeValidation(shape, node);
              return;
            }
          case ObjectsOfTarget(:final predicate):
            if (run.dataGraph
                .match(predicate: predicate, object: node)
                .isNotEmpty) {
              run.recordAssignment(node, shape.id);
              run._pushTopLevelShapeValidation(shape, node);
              return;
            }
          case WhereTarget(:final shape):
            wheres.add(shape);
          default:
            break;
        }
      }
      if (wheres.isEmpty) {
        return;
      }
      // Core §3.2.5: sh:targetWhere only considers nodes present as subjects or
      // objects in dataGraph.
      final inGraph =
          (node is RdfSubject &&
              run.dataGraph.match(subject: node).isNotEmpty) ||
          run.dataGraph.match(object: node).isNotEmpty;
      if (!inGraph) {
        return;
      }
      _whereShapes = wheres;
    }

    final wheres = _whereShapes!;
    if (_whereIdx >= wheres.length) {
      return;
    }
    final filterShape = wheres[_whereIdx++];
    run._pushConformanceCheck(filterShape, focusNode, (outcome) {
      if (outcome.isFailure) {
        run.abortTopLevelFailure(outcome.failureTrace!);
      }
      if (outcome.conforms) {
        run.recordAssignment(focusNode, shape.id);
        run._pushTopLevelShapeValidation(shape, focusNode);
      } else if (_whereIdx < wheres.length) {
        run._taskStack.add(this);
      }
    });
  }
}

/// Streams distinct `subjects U objects` of [dataGraph] with **zero** extra
/// `HashSet` allocation (`subjects` first, then `o in objects` where `!(o is
/// RdfSubject && dataGraph.match(subject: o).isNotEmpty)`).
final class _StreamWhereTargetsIntoSetTask implements _RunTask {
  _StreamWhereTargetsIntoSetTask({
    required this.dataGraph,
    required this.whereShapes,
    required this.collected,
    required this.onComplete,
    required this.onFailure,
  }) : _subjectIter = dataGraph.subjects.iterator,
       _objectIter = dataGraph.objects.iterator;

  /// Data graph whose `subjects U objects` are streamed as `sh:targetWhere`
  /// candidates (Core §3.2.5).
  final Graph dataGraph;

  /// Filter shapes declared via `sh:targetWhere` on the owning shape.
  final List<Shape> whereShapes;

  /// Mutable target-node accumulator pre-populated with any non-where targets.
  final Set<RdfTerm> collected;

  /// Continuation invoked once all candidate nodes and `whereShapes` finish
  /// without failure.
  final void Function() onComplete;

  /// Failure handler invoked if any `sh:targetWhere` filter shape encounters an
  /// unsuppressed `evaluationFailure`.
  final void Function(List<ShaclEvaluationFrame> trace) onFailure;

  /// Iterator over distinct subjects in [dataGraph] (streamed in phase 1).
  final Iterator<RdfSubject> _subjectIter;

  /// Iterator over distinct objects in [dataGraph] (streamed in phase 2,
  /// skipping terms already yielded in phase 1 as subjects).
  final Iterator<RdfTerm> _objectIter;

  /// Whether iteration has transitioned from [_subjectIter] to [_objectIter].
  bool _inObjectsPhase = false;

  /// Cursor into [whereShapes] for [_currentCandidate].
  int _whereIdx = 0;

  /// Candidate node currently being tested against [whereShapes].
  RdfTerm? _currentCandidate;

  /// Captured failure trace if a `sh:targetWhere` conformance check failed.
  List<ShaclEvaluationFrame>? _failureTrace;

  /// Advances lazily to the next distinct node in `subjects U objects` of
  /// [dataGraph] without allocating an intermediate union set.
  RdfTerm? _nextCandidate(_ValidationRun run) {
    if (!_inObjectsPhase) {
      if (_subjectIter.moveNext()) {
        run.chargeSteps();
        return _subjectIter.current;
      }
      _inObjectsPhase = true;
    }
    while (_objectIter.moveNext()) {
      run.chargeSteps();
      final obj = _objectIter.current;
      if (obj is RdfSubject && dataGraph.match(subject: obj).isNotEmpty) {
        continue;
      }
      return obj;
    }
    return null;
  }

  @override
  void step(_ValidationRun run) {
    if (_failureTrace != null) {
      onFailure(_failureTrace!);
      return;
    }
    while (true) {
      if (_currentCandidate == null) {
        _currentCandidate = _nextCandidate(run);
        _whereIdx = 0;
        if (_currentCandidate == null) {
          onComplete();
          return;
        }
      }

      final cand = _currentCandidate!;
      if (collected.contains(cand)) {
        // When `cand` was already matched by an earlier target, skip cycle-free
        // filter shapes and only evaluate remaining filter shapes whose forward
        // subgraph can still trigger a recursion failure.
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
        if (outcome.isFailure) {
          _failureTrace = outcome.failureTrace;
        } else if (outcome.conforms) {
          collected.add(cand);
        }
      });
      return;
    }
  }
}

/// Active frame state for evaluating `([shape], [focusNode])` either at top
/// level ([isTopLevel] is `true`) or as a nested 3-valued conformance check.
final class _ShapeFrameState {
  _ShapeFrameState({
    required this.shape,
    required this.focusNode,
    required this.stackDepth,
    required this.isTopLevel,
    this.onOutcome,
  });

  /// Shape being evaluated in this frame.
  final Shape shape;

  /// Focus node being validated against [shape].
  final RdfTerm focusNode;

  /// Zero-based index of `([shape], [focusNode])` on
  /// [_ValidationRun._openShapeStack], compared against [minCycleDepth] on exit
  /// to determine whether the outcome is safe to memoize.
  final int stackDepth;

  /// Whether violated constraints emit directly to the top-level report (`true`)
  /// rather than aggregating into a nested [_ConformanceOutcome] (`false`).
  final bool isTopLevel;

  /// Continuation receiving the final [_ConformanceOutcome] when [isTopLevel]
  /// is `false`.
  final void Function(_ConformanceOutcome outcome)? onOutcome;

  /// First unsuppressed Core §6.7.1 cycle failure trace observed in this frame.
  List<ShaclEvaluationFrame>? failureTrace;

  /// Minimum open-stack ancestor depth of any cycle back-edge observed during
  /// this frame's subtree evaluation ([_kNoCycleTaint] when untainted).
  int minCycleDepth = _kNoCycleTaint;

  /// Whether any child constraint emitted a result whose severity is in
  /// [_ValidationRun.conformanceDisallows].
  bool hasDisallowedResult = false;

  /// Collected disallowed child results used as `sh:detail` on nested frames
  /// when [ValidationOptions.includeDetails] is `true`.
  final List<ValidationResult> detailResults = <ValidationResult>[];

  /// Propagates child cycle-taint [depth] upward into [minCycleDepth].
  void recordCycleDepth(int depth) {
    if (depth < minCycleDepth) {
      minCycleDepth = depth;
    }
  }

  /// Records an unsuppressed child `evaluationFailure` [trace] and updates
  /// [minCycleDepth] with [cycleDepth].
  void recordFailure(List<ShaclEvaluationFrame> trace, int cycleDepth) {
    failureTrace ??= trace;
    recordCycleDepth(cycleDepth);
  }

  /// Routes a constraint violation [result] either to
  /// [_ValidationRun.emitTopLevelResult] (when [isTopLevel] is `true`) or to
  /// this nested frame's conformance/detail accumulators.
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

/// Entry task for `([shape], [focusNode])` performing memo lookup, Core §6.7.1
/// active-cycle detection, [ShaclQuotas.maxActiveRecursionDepth] enforcement,
/// and scheduling of [_ExitShapeTask] plus `sh:condition` / constraint tasks.
final class _EnterShapeTask implements _RunTask {
  const _EnterShapeTask._({
    required this.shape,
    required this.focusNode,
    required this.isTopLevel,
    this.onOutcome,
  });

  /// Creates a top-level shape validation entry task.
  factory _EnterShapeTask.topLevel(Shape shape, RdfTerm focusNode) =>
      _EnterShapeTask._(shape: shape, focusNode: focusNode, isTopLevel: true);

  /// Creates a nested 3-valued conformance entry task delivering its outcome to
  /// [onOutcome].
  factory _EnterShapeTask.nested(
    Shape shape,
    RdfTerm focusNode, {
    required void Function(_ConformanceOutcome outcome) onOutcome,
  }) => _EnterShapeTask._(
    shape: shape,
    focusNode: focusNode,
    isTopLevel: false,
    onOutcome: onOutcome,
  );

  /// Target shape to enter.
  final Shape shape;

  /// Focus node to validate against [shape].
  final RdfTerm focusNode;

  /// Whether this entry runs in top-level report-emitting mode.
  final bool isTopLevel;

  /// Callback receiving the nested [_ConformanceOutcome] (`non-null` iff
  /// [isTopLevel] is `false`).
  final void Function(_ConformanceOutcome outcome)? onOutcome;

  @override
  void step(_ValidationRun run) {
    run.chargeSteps();
    if (!run.isShapeActive(shape)) {
      if (!isTopLevel) {
        onOutcome!(_ConformanceOutcome.conforming());
      }
      return;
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

    // Active cycle check (Core §6.7.1).
    final curShape = shape;
    final key = (curShape.id, focusNode);
    final openDepth = run._openAncestorDepthByKey[key];
    if (openDepth != null) {
      final rawTrace = <(RdfSubject, RdfTerm, ShaclPath?)>[
        for (final (s, fn) in run._openShapeStack)
          (s.id, fn, s is PropertyShape ? s.path : null),
        (
          curShape.id,
          focusNode,
          curShape is PropertyShape ? curShape.path : null,
        ),
      ];
      final elided = buildElidedEvaluationFrames(rawTrace);
      if (isTopLevel) {
        run.abortTopLevelFailure(elided);
      }
      onOutcome!(_ConformanceOutcome.failure(elided, minCycleDepth: openDepth));
      return;
    }

    // Active recursion depth ceiling.
    final nextDepth = run._openShapeStack.length + 1;
    if (nextDepth > run.quotas.maxActiveRecursionDepth) {
      throw ShaclQuotaException(
        'Active shape recursion depth ($nextDepth) exceeds '
        'maxActiveRecursionDepth (${run.quotas.maxActiveRecursionDepth}).',
        kind: ShaclQuotaKind.maxActiveRecursionDepth,
        limit: run.quotas.maxActiveRecursionDepth,
        observed: nextDepth,
      );
    }

    final myDepth = run._openShapeStack.length;
    run._openAncestorDepthByKey[key] = myDepth;
    run._openShapeStack.add((shape, focusNode));

    final frame = _ShapeFrameState(
      shape: shape,
      focusNode: focusNode,
      stackDepth: myDepth,
      isTopLevel: isTopLevel,
      onOutcome: onOutcome,
    );

    run._taskStack.add(_ExitShapeTask(frame));

    final conditions = run._effectiveConditionsFor(shape);
    if (conditions.isNotEmpty) {
      run._taskStack.add(_StepConditionsTask(frame, conditions));
    } else {
      run._taskStack.add(_StartConstraintsTask(frame));
    }
  }
}

/// Post-order exit task paired with [_EnterShapeTask] that pops
/// `([frame.shape], [frame.focusNode])` from `_openShapeStack`, commits
/// cycle-untainted nested outcomes to `_conformanceMemo`, and invokes
/// `frame.onOutcome` (or aborts top-level failures).
final class _ExitShapeTask implements _RunTask {
  const _ExitShapeTask(this.frame);

  /// Active shape frame completing evaluation.
  final _ShapeFrameState frame;

  @override
  void step(_ValidationRun run) {
    final popped = run._openShapeStack.removeLast();
    assert(identical(popped.$1, frame.shape) && popped.$2 == frame.focusNode);
    run._openAncestorDepthByKey.remove((frame.shape.id, frame.focusNode));

    if (frame.isTopLevel) {
      if (frame.failureTrace != null) {
        run.abortTopLevelFailure(frame.failureTrace!);
      }
      return;
    }

    final _ConformanceOutcome outcome;
    if (frame.failureTrace != null) {
      outcome = _ConformanceOutcome.failure(
        frame.failureTrace!,
        minCycleDepth: frame.minCycleDepth,
      );
    } else if (frame.hasDisallowedResult) {
      outcome = _ConformanceOutcome.nonConforming(
        details: frame.detailResults,
        minCycleDepth: frame.minCycleDepth,
      );
    } else {
      outcome = _ConformanceOutcome.conforming(
        minCycleDepth: frame.minCycleDepth,
      );
    }

    // Commit to per-run memo iff this subtree did not depend on any open cycle
    // ancestor strictly above `frame.stackDepth`.
    if (frame.minCycleDepth >= frame.stackDepth) {
      run._conformanceMemo[(frame.shape.id, frame.focusNode)] = outcome
          .withoutCycleTaint();
    }

    frame.onOutcome!(outcome);
  }
}

/// Evaluates [conditions] (`sh:condition` plus Core §3.1.7 class-shape
/// superclass conditions) on [frame]'s focus node before scheduling
/// [_StartConstraintsTask] iff every condition conforms.
final class _StepConditionsTask implements _RunTask {
  _StepConditionsTask(this.frame, this.conditions);

  /// Enclosing shape frame gated by [conditions].
  final _ShapeFrameState frame;

  /// Ordered effective condition shapes that must all conform for constraints
  /// on [frame] to execute.
  final List<Shape> conditions;

  /// Cursor into [conditions].
  int _idx = 0;

  /// Whether at least one condition evaluated to `nonConforming` (allowing
  /// subsequent cycle-free conditions to short-circuit).
  bool _anyNonConforming = false;

  @override
  void step(_ValidationRun run) {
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
          frame.recordFailure(outcome.failureTrace!, outcome.minCycleDepth);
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

/// Resolves `valueNodes` once for [frame] (after all `sh:condition` checks
/// succeed) and schedules [_StepConstraintsTask].
final class _StartConstraintsTask implements _RunTask {
  const _StartConstraintsTask(this.frame);

  /// Enclosing shape frame ready to evaluate its compiled constraints.
  final _ShapeFrameState frame;

  @override
  void step(_ValidationRun run) {
    if (frame.shape.constraints.isEmpty) {
      return;
    }
    final valueSet = resolveShapeValueNodes(
      run.dataGraph,
      frame.shape,
      frame.focusNode,
      run.chargeSteps,
    );
    final valueList = valueSet.toList(growable: false);
    run._taskStack.add(_StepConstraintsTask(frame, valueList, valueSet));
  }
}

/// Iterates sequentially over `frame.shape.constraints`, evaluating the `27`
/// local Core constraints inline and suspending across dedicated sub-tasks for
/// the `12` shape-delegating / focus-set constraints.
final class _StepConstraintsTask implements _RunTask {
  _StepConstraintsTask(this.frame, this.valueNodes, this.valueNodeSet);

  /// Enclosing shape frame owning the constraint list.
  final _ShapeFrameState frame;

  /// Ordered distinct value nodes resolved for `(frame.shape, frame.focusNode)`.
  final List<RdfTerm> valueNodes;

  /// `O(1)` membership view over [valueNodes] passed to set-membership
  /// constraints (`sh:hasValue`, `sh:equals`).
  final Set<RdfTerm> valueNodeSet;

  /// Cursor into `frame.shape.constraints`.
  int _constraintIdx = 0;

  @override
  void step(_ValidationRun run) {
    final constraints = frame.shape.constraints;
    while (_constraintIdx < constraints.length) {
      if (frame.failureTrace != null) {
        return;
      }
      final constraint =
          constraints[_constraintIdx++] as CompiledCoreConstraint;
      if (isConstraintDeactivated(constraint)) {
        continue;
      }

      if (isLocalCoreConstraint(constraint)) {
        if (!frame.isTopLevel &&
            frame.hasDisallowedResult &&
            !run.options.includeDetails) {
          // Local constraints cannot produce evaluationFailure; when a nested
          // frame is already nonConforming and details are disabled, skip it.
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

      // Non-local / shape-evaluating constraint: push resume of `this` and
      // push dedicated iterative constraint task.
      if (_constraintIdx < constraints.length) {
        run._taskStack.add(this);
      }
      _pushDelegatedConstraintTask(run, constraint);
      return;
    }
  }

  /// Pushes the dedicated iterative [_RunTask] corresponding to one of the `12`
  /// non-local [CompiledCoreConstraint] variants.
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

      case UniqueValuesForCoreConstraint():
        run._taskStack.add(
          _UniqueValuesForConstraintTask(
            frame: frame,
            constraint: constraint,
            valueNodes: valueNodes,
          ),
        );

      default:
        throw StateError('Unhandled constraint ${constraint.runtimeType}');
    }
  }
}

/// Evaluates `sh:property` ([propShape]) inside a nested conformance [frame]
/// across all [valueNodes], forwarding disallowed child results into
/// `frame.detailResults`.
final class _NestedPropertyConstraintTask implements _RunTask {
  _NestedPropertyConstraintTask({
    required this.frame,
    required this.propShape,
    required this.valueNodes,
  });

  /// Enclosing nested shape frame.
  final _ShapeFrameState frame;

  /// Child [PropertyShape] evaluated from each node in [valueNodes].
  final PropertyShape propShape;

  /// Value nodes serving as focus nodes for [propShape].
  final List<RdfTerm> valueNodes;

  /// Cursor into [valueNodes].
  int _idx = 0;

  @override
  void step(_ValidationRun run) {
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
        frame.recordFailure(outcome.failureTrace!, outcome.minCycleDepth);
      } else if (!outcome.conforms) {
        frame.hasDisallowedResult = true;
        if (run.options.includeDetails) {
          frame.detailResults.addAll(outcome.details);
        }
      }
    });
  }
}

/// Evaluates `sh:node` ([negate] is `false`) or `sh:not` ([negate] is `true`)
/// against [targetShape] for every node in [valueNodes].
final class _PerValueSingleShapeTask implements _RunTask {
  _PerValueSingleShapeTask({
    required this.frame,
    required this.constraint,
    required this.targetShape,
    required this.valueNodes,
    required this.negate,
  });

  /// Enclosing shape frame.
  final _ShapeFrameState frame;

  /// Source [NodeCoreConstraint] or [NotCoreConstraint] being evaluated.
  final CompiledCoreConstraint constraint;

  /// Target shape tested against each value node.
  final Shape targetShape;

  /// Value nodes of [frame] to validate.
  final List<RdfTerm> valueNodes;

  /// Whether conformance is inverted (`true` for `sh:not`, `false` for
  /// `sh:node`).
  final bool negate;

  /// Cursor into [valueNodes].
  int _idx = 0;

  @override
  void step(_ValidationRun run) {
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
        frame.recordFailure(outcome.failureTrace!, outcome.minCycleDepth);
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

/// Logical multi-shape combinator operator kind handled by
/// [_PerValueCombinatorTask].
enum _CombinatorKind {
  /// Conjunction (`sh:and`: every member shape must conform).
  and_,

  /// Disjunction (`sh:or`: at least one member shape must conform).
  or_,

  /// Exclusive disjunction (`sh:xone`: exactly one member shape must conform).
  xone,
}

/// Evaluates `sh:and`, `sh:or`, or `sh:xone` ([kind]) across [memberShapes] for
/// each value node in [valueNodes], applying cycle-safe `mayProduceFailure`
/// short-circuiting once a value node's boolean truth value is decided.
final class _PerValueCombinatorTask implements _RunTask {
  _PerValueCombinatorTask({
    required this.frame,
    required this.constraint,
    required this.memberShapes,
    required this.valueNodes,
    required this.kind,
  });

  /// Enclosing shape frame.
  final _ShapeFrameState frame;

  /// Source [AndCoreConstraint], [OrCoreConstraint], or [XoneCoreConstraint].
  final CompiledCoreConstraint constraint;

  /// Member shapes in the logical combinator list.
  final List<Shape> memberShapes;

  /// Value nodes of [frame] tested against [memberShapes].
  final List<RdfTerm> valueNodes;

  /// Logical operator semantics (`and_`, `or_`, or `xone`).
  final _CombinatorKind kind;

  /// Outer cursor into [valueNodes].
  int _valIdx = 0;

  /// Inner cursor into [memberShapes] for `valueNodes[_valIdx]`.
  int _memberIdx = 0;

  /// Number of conforming member shapes observed for `valueNodes[_valIdx]`.
  int _conformCount = 0;

  /// Whether any member shape evaluated to `nonConforming` for
  /// `valueNodes[_valIdx]`.
  bool _anyNonConforming = false;

  /// Child detail results collected across non-conforming member shapes for
  /// `valueNodes[_valIdx]` (omitted on `sh:xone` when `_conformCount >= 2` per
  /// Core §6.10.6.4).
  final List<ValidationResult> _valueDetails = <ValidationResult>[];

  @override
  void step(_ValidationRun run) {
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
            frame.recordFailure(outcome.failureTrace!, outcome.minCycleDepth);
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

      // Finished all member shapes for `v`.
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

/// Core §6.10.8.3 `sh:someValue` evaluator implementing existential failure
/// suppression (short-circuiting immediately on the first conforming value node
/// and propagating `evaluationFailure` strictly when zero value nodes conform
/// and at least one fails).
final class _SomeValueConstraintTask implements _RunTask {
  _SomeValueConstraintTask({
    required this.frame,
    required this.constraint,
    required this.targetShape,
    required this.valueNodes,
  });

  /// Enclosing shape frame.
  final _ShapeFrameState frame;

  /// Compiled `sh:someValue` constraint instance.
  final SomeValueCoreConstraint constraint;

  /// Existential target shape that at least one value node must satisfy.
  final Shape targetShape;

  /// Value nodes of [frame] probed sequentially until one conforms.
  final List<RdfTerm> valueNodes;

  /// Cursor into [valueNodes].
  int _idx = 0;

  /// Whether a conforming value node has been found (short-circuiting remaining
  /// value nodes and suppressing any earlier sibling `evaluationFailure`).
  bool _satisfied = false;

  /// First sibling `evaluationFailure` trace observed while searching for a
  /// conforming value node, propagated iff zero value nodes conform.
  List<ShaclEvaluationFrame>? _firstFailureTrace;

  /// Minimum cycle-taint depth across non-conforming or failing value-node
  /// probes, committed to [frame] iff zero value nodes conform.
  int _minFailureOrMissCycleDepth = _kNoCycleTaint;

  /// Accumulated child `sh:detail` results when zero value nodes conform and no
  /// `evaluationFailure` occurred.
  final List<ValidationResult> _collectedDetails = <ValidationResult>[];

  @override
  void step(_ValidationRun run) {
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
        frame.recordFailure(_firstFailureTrace!, _minFailureOrMissCycleDepth);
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
      if (outcome.conforms) {
        // Existential satisfaction: suppress any earlier sibling failure.
        _satisfied = true;
        frame.recordCycleDepth(outcome.minCycleDepth);
        return;
      }
      if (outcome.minCycleDepth < _minFailureOrMissCycleDepth) {
        _minFailureOrMissCycleDepth = outcome.minCycleDepth;
      }
      if (outcome.isFailure) {
        _firstFailureTrace ??= outcome.failureTrace;
      } else if (run.options.includeDetails) {
        _collectedDetails.addAll(outcome.details);
      }
    });
  }
}

/// Evaluates SHACL 1.2 `sh:memberShape` (Core §6.10.4.1) across every RDF list
/// in [valueNodes], emitting at most one top-level violation per list value
/// node `v` (either when `v` is not a well-formed `SHACL-list` or when one or
/// more list members fail [memberShape]).
final class _MemberShapeConstraintTask implements _RunTask {
  _MemberShapeConstraintTask({
    required this.frame,
    required this.constraint,
    required this.memberShape,
    required this.valueNodes,
  });

  /// Enclosing shape frame.
  final _ShapeFrameState frame;

  /// Compiled `sh:memberShape` constraint instance.
  final MemberShapeCoreConstraint constraint;

  /// Required [NodeShape] validated against each member of each list value node.
  final NodeShape memberShape;

  /// Candidate `SHACL-list` head value nodes.
  final List<RdfTerm> valueNodes;

  /// Outer cursor into [valueNodes].
  int _valIdx = 0;

  /// Extracted members of `valueNodes[_valIdx]`, or `null` before reading /
  /// advancing to the next value node.
  List<RdfTerm>? _currentListMembers;

  /// Inner cursor into [_currentListMembers].
  int _memberIdx = 0;

  /// Whether any member of `valueNodes[_valIdx]` failed [memberShape].
  bool _anyMemberNonConforming = false;

  /// Accumulated `sh:detail` results across failing members of
  /// `valueNodes[_valIdx]`.
  final List<ValidationResult> _listDetails = <ValidationResult>[];

  @override
  void step(_ValidationRun run) {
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
            frame.recordFailure(outcome.failureTrace!, outcome.minCycleDepth);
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

/// Evaluates `sh:qualifiedMinCount` or `sh:qualifiedMaxCount` (Core §6.10.8.4)
/// across [valueNodes], counting value nodes that conform to [valueShape] and
/// (when [disjoint] is `true`) conform to zero [siblingShapes].
final class _QualifiedCountConstraintTask implements _RunTask {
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

  /// Enclosing property-shape frame.
  final _ShapeFrameState frame;

  /// Source [QualifiedMinCountCoreConstraint] or
  /// [QualifiedMaxCountCoreConstraint].
  final CompiledCoreConstraint constraint;

  /// Qualifying shape (`sh:qualifiedValueShape`).
  final Shape valueShape;

  /// Whether `sh:qualifiedValueShapesDisjoint` is active.
  final bool disjoint;

  /// Static disjoint sibling shapes precomputed at compile time.
  final List<Shape> siblingShapes;

  /// Value nodes of [frame] being counted.
  final List<RdfTerm> valueNodes;

  /// Required minimum qualifying count (non-null for `sh:qualifiedMinCount`).
  final BigInt? minCount;

  /// Allowed maximum qualifying count (non-null for `sh:qualifiedMaxCount`).
  final BigInt? maxCount;

  /// Outer cursor into [valueNodes].
  int _valIdx = 0;

  /// Whether `valueNodes[_valIdx]` matched [valueShape] and is currently being
  /// checked against [siblingShapes].
  bool _checkingSiblings = false;

  /// Inner cursor into [siblingShapes] while [_checkingSiblings] is `true`.
  int _sibIdx = 0;

  /// Whether `valueNodes[_valIdx]` matched at least one disjoint sibling shape
  /// (disqualifying it from [_qualifiedCount]).
  bool _matchedAnySibling = false;

  /// Running count of qualifying value nodes observed so far.
  int _qualifiedCount = 0;

  @override
  void step(_ValidationRun run) {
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
            frame.recordFailure(outcome.failureTrace!, outcome.minCycleDepth);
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
            frame.recordFailure(outcome.failureTrace!, outcome.minCycleDepth);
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

/// Evaluates RDF 1.2 `sh:reifierShape` and `sh:reificationRequired` (Core
/// §6.10.8.5) for each `(focusNode, pathIri, v)` triple term across
/// [valueNodes], reporting `sh:value = v` (the path value node, not the reifier
/// node) on violations.
final class _ReifierShapeConstraintTask implements _RunTask {
  _ReifierShapeConstraintTask({
    required this.frame,
    required this.constraint,
    required this.reifierShape,
    required this.reificationRequired,
    required this.valueNodes,
  });

  /// Enclosing property-shape frame (guaranteed to have a [PredicatePath]).
  final _ShapeFrameState frame;

  /// Compiled `sh:reifierShape` constraint instance.
  final ReifierShapeCoreConstraint constraint;

  /// Required [NodeShape] validated against every matching RDF 1.2 reifier `r`
  /// of `<<(focusNode pathIri v)>>`.
  final NodeShape reifierShape;

  /// Whether a value node `v` with zero `rdf:reifies` reifiers in `dataGraph`
  /// emits a violation.
  final bool reificationRequired;

  /// Value nodes of [frame].
  final List<RdfTerm> valueNodes;

  /// Outer cursor into [valueNodes].
  int _valIdx = 0;

  /// Reifier subjects `(?r, rdf:reifies, <<(focusNode pathIri v)>>)` for
  /// `valueNodes[_valIdx]`, or `null` prior to lookup.
  List<RdfSubject>? _currentReifiers;

  /// Inner cursor into [_currentReifiers].
  int _reifIdx = 0;

  @override
  void step(_ValidationRun run) {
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
            frame.recordFailure(outcome.failureTrace!, outcome.minCycleDepth);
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

/// Evaluates SHACL 1.2 `sh:uniqueValuesFor` (Core §6.10.9.5) by building or
/// reusing a per-run [UniqueValuesBucketIndex] over `targetNodes(frame.shape)`
/// (propagating any `sh:targetWhere` failure on `frame.shape` as an
/// `evaluationFailure`).
final class _UniqueValuesForConstraintTask implements _RunTask {
  _UniqueValuesForConstraintTask({
    required this.frame,
    required this.constraint,
    required this.valueNodes,
  });

  /// Enclosing shape frame whose `targetNodes(S)` define the uniqueness scope.
  final _ShapeFrameState frame;

  /// Compiled `sh:uniqueValuesFor` constraint instance.
  final UniqueValuesForCoreConstraint constraint;

  /// Value nodes of [frame] checked for composite-key collisions against
  /// distinct targets of `frame.shape`.
  final List<RdfTerm> valueNodes;

  @override
  void step(_ValidationRun run) {
    if (frame.failureTrace != null || constraint.properties.isEmpty) {
      return;
    }
    final cacheKey = (frame.shape.id, constraint);
    final existingIndex = run._uniqueValuesIndexCache[cacheKey];
    if (existingIndex != null) {
      _evaluateAgainstIndex(run, existingIndex);
      return;
    }

    run._pushResolveTargetNodesForShape(
      frame.shape,
      onResolved: (targets) {
        final built = UniqueValuesBucketIndex.build(
          dataGraph: run.dataGraph,
          targetNodes: targets,
          properties: constraint.properties,
          chargeSteps: run.chargeSteps,
        );
        run._uniqueValuesIndexCache[cacheKey] = built;
        _evaluateAgainstIndex(run, built);
      },
      onFailure: (trace) {
        // Propagate WhereTarget failure on `targetNodes(S)` as evaluationFailure.
        frame.recordFailure(trace, 0);
      },
    );
  }

  /// Probes each node in [valueNodes] against [index] and emits a focus-level
  /// violation (`value: null`) for every colliding value node.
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
