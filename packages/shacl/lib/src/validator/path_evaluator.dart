/// Iterative `O(1)`-call-stack evaluation of SHACL 1.2 Core property paths,
/// node expressions, value-node sets, and runtime `SHACL-list`s.
///
/// Key execution invariants:
/// - **Dual-stack property-path machine ([evaluatePropertyPath]):** Complex
///   [ShaclPath] trees execute over two explicit heap stacks—`taskStack` (LIFO
///   [_PathTask] instructions) and `frontierStack` (deduplicated
///   `Set<RdfTerm>` node frontiers)—eliminating recursive Dart calls on deeply
///   nested path ASTs.
/// - **Algebraic [InversePath] distribution:** Rather than materializing full
///   graph relations and inverting them post-hoc, [InversePath] toggles an
///   `inverted` boolean flag down the path tree (`^(p1 / p2) == ^p2 / ^p1`,
///   `^(p1 | p2) == ^p1 | ^p2`, `^(p*) == (^p)*`) so inversion is resolved at
///   leaf [PredicatePath] index lookups.
/// - **Reflexive 0-step closure:** [ZeroOrMorePath] and [ZeroOrOnePath] seed
///   their output with the input frontier directly (matching SPARQL 1.2
///   `ZeroLengthPath` semantics even when the focus node does not appear in any
///   triple of `dataGraph`).
/// - **Non-throwing data-list inspection ([tryReadRuntimeShaclList]):** Returns
///   `null` on cyclic or malformed RDF lists in `dataGraph` (which SHACL list
///   constraints report as normal [ValidationResult]s), while propagating
///   [ShaclQuotas.maxListLength] violations uncaught.
///
/// @docImport '../model/validation_report.dart';
library;

import 'package:rdf_dart/rdf_dart.dart';

import '../exception.dart';
import '../model/shacl_ast.dart';
import '../quotas.dart';

/// Evaluates a SHACL 1.2 Core [ShaclNodeExpression] synchronously into its
/// ordered output RDF terms (`sh:IRIExpression`, `sh:LiteralExpression`, or
/// [EmptyNodeExpression]).
Iterable<RdfTerm> evaluateCoreNodeExpression(ShaclNodeExpression expression) {
  if (expression is IriNodeExpression) {
    return <RdfTerm>[expression.iri];
  }
  if (expression is LiteralNodeExpression) {
    return <RdfTerm>[expression.literal];
  }
  if (expression is EmptyNodeExpression) {
    return const <RdfTerm>[];
  }
  throw ShaclUnsupportedProfileException(
    'Node expression ${expression.functionIri.value} requires SHACL 1.2 Node '
    'Expressions profile.',
    profile: ShaclExtensionProfile.nodeExpressions,
    predicate: expression.functionIri.iri,
  );
}

/// Evaluates whether a `sh:deactivated` [expression] produces a boolean `true`
/// output node (`Shape.isStaticallyDeactivated` / Core §3.1.6).
bool isDeactivatedExpressionTrue(ShaclNodeExpression expression) {
  final outputs = evaluateCoreNodeExpression(expression)
      .toList(growable: false);
  if (outputs.length != 1) {
    return false;
  }
  final single = outputs.single;
  return single is Literal &&
      single.datatype == Xsd.boolean &&
      XsdDatatypes.boolean.tryDecode(single.lexicalForm) == true;
}

/// Resolves distinct value nodes of [shape] for [focusNode] in [dataGraph] in
/// strict W3C SHACL 1.2 Core §6.9.4.1 / §6.9.4.2 order:
/// 1. `{focusNode}` when [shape] is a [NodeShape];
/// 2. Path-mapped nodes over `shape.path` when [shape] is a [PropertyShape],
///    unioned with `shape.values` (when non-null), and falling back to
///    `shape.defaultValue` iff the value-node set is still empty.
Set<RdfTerm> resolveShapeValueNodes(
  Graph dataGraph,
  Shape shape,
  RdfTerm focusNode,
  void Function([int delta]) chargeSteps,
) {
  if (shape is NodeShape) {
    chargeSteps();
    return <RdfTerm>{focusNode};
  }
  final propShape = shape as PropertyShape;
  final values = evaluatePropertyPath(
    dataGraph,
    focusNode,
    propShape.path,
    chargeSteps,
  );
  if (propShape.values != null) {
    for (final v in evaluateCoreNodeExpression(propShape.values!)) {
      chargeSteps();
      values.add(v);
    }
  }
  if (values.isEmpty && propShape.defaultValue != null) {
    for (final v in evaluateCoreNodeExpression(propShape.defaultValue!)) {
      chargeSteps();
      values.add(v);
    }
  }
  return values;
}

/// Iteratively evaluates [rootPath] from [focusNode] over [dataGraph] on an
/// `O(1)` heap stack using set-deduplicated frontiers across all `7` SHACL 1.2
/// property-path operators (`PredicatePath`, `SequencePath`, `AlternativePath`,
/// `InversePath`, `ZeroOrMorePath`, `OneOrMorePath`, `ZeroOrOnePath`).
///
/// Includes the 0-step input frontier reflexively for [ZeroOrMorePath] and
/// [ZeroOrOnePath] even when [focusNode] does not appear in [dataGraph], and
/// distributes [InversePath] algebraically down to leaf predicate lookups.
Set<RdfTerm> evaluatePropertyPath(
  Graph dataGraph,
  RdfTerm focusNode,
  ShaclPath rootPath,
  void Function([int delta]) chargeSteps,
) {
  // Fast path for single direct predicate IRI (`sh:path ex:p`).
  if (rootPath is PredicatePath) {
    chargeSteps();
    if (focusNode is! RdfSubject) {
      return <RdfTerm>{};
    }
    final out = <RdfTerm>{};
    for (final obj in dataGraph.objectsOf(focusNode, rootPath.predicate)) {
      chargeSteps();
      out.add(obj);
    }
    return out;
  }

  final frontierStack = <Set<RdfTerm>>[
    <RdfTerm>{focusNode},
  ];
  final taskStack = <_PathTask>[_EvalPathOpTask(rootPath, inverted: false)];

  while (taskStack.isNotEmpty) {
    final task = taskStack.removeLast();
    switch (task) {
      case _PushFrontierTask(:final frontier):
        frontierStack.add(frontier);

      case _MergeIntoUnionTask(:final targetUnion):
        final branchOut = frontierStack.removeLast();
        targetUnion.addAll(branchOut);

      case _FinishUnionTask(:final targetUnion):
        frontierStack.add(targetUnion);

      case _ClosureStepTask(:final elt, :final inverted, :final visited):
        final newlyReached = frontierStack.removeLast();
        final delta = <RdfTerm>{};
        for (final node in newlyReached) {
          chargeSteps();
          if (visited.add(node)) {
            delta.add(node);
          }
        }
        if (delta.isEmpty) {
          frontierStack.add(visited);
        } else {
          taskStack
            ..add(
              _ClosureStepTask(elt: elt, inverted: inverted, visited: visited),
            )
            ..add(_EvalPathOpTask(elt, inverted: inverted));
          frontierStack.add(delta);
        }

      case _EvalPathOpTask(:final path, :final inverted):
        final input = frontierStack.removeLast();
        chargeSteps();
        if (input.isEmpty) {
          frontierStack.add(<RdfTerm>{});
          continue;
        }
        switch (path) {
          case PredicatePath(:final predicate):
            final out = <RdfTerm>{};
            if (!inverted) {
              for (final node in input) {
                chargeSteps();
                if (node is RdfSubject) {
                  for (final obj in dataGraph.objectsOf(node, predicate)) {
                    chargeSteps();
                    out.add(obj);
                  }
                }
              }
            } else {
              for (final node in input) {
                chargeSteps();
                for (final t in dataGraph.match(
                  predicate: predicate,
                  object: node,
                )) {
                  chargeSteps();
                  out.add(t.subject);
                }
              }
            }
            frontierStack.add(out);

          case InversePath(:final elt):
            taskStack.add(_EvalPathOpTask(elt, inverted: !inverted));
            frontierStack.add(input);

          case SequencePath(:final members):
            // Push onto LIFO taskStack so execution runs 0..k-1 when !inverted
            // and k-1..0 (each inverted) when inverted!
            if (!inverted) {
              for (var i = members.length - 1; i >= 0; i--) {
                taskStack.add(_EvalPathOpTask(members[i], inverted: false));
              }
            } else {
              for (var i = 0; i < members.length; i++) {
                taskStack.add(_EvalPathOpTask(members[i], inverted: true));
              }
            }
            frontierStack.add(input);

          case AlternativePath(:final members):
            final union = <RdfTerm>{};
            taskStack.add(_FinishUnionTask(union));
            for (var i = members.length - 1; i >= 0; i--) {
              taskStack
                ..add(_MergeIntoUnionTask(union))
                ..add(_EvalPathOpTask(members[i], inverted: inverted))
                ..add(_PushFrontierTask(input));
            }

          case ZeroOrOnePath(:final elt):
            final union = <RdfTerm>{...input};
            taskStack
              ..add(_FinishUnionTask(union))
              ..add(_MergeIntoUnionTask(union))
              ..add(_EvalPathOpTask(elt, inverted: inverted))
              ..add(_PushFrontierTask(input));

          case ZeroOrMorePath(:final elt):
            final visited = <RdfTerm>{};
            taskStack.add(
              _ClosureStepTask(elt: elt, inverted: inverted, visited: visited),
            );
            frontierStack.add(input);

          case OneOrMorePath(:final elt):
            final visited = <RdfTerm>{};
            taskStack
              ..add(
                _ClosureStepTask(
                  elt: elt,
                  inverted: inverted,
                  visited: visited,
                ),
              )
              ..add(_EvalPathOpTask(elt, inverted: inverted));
            frontierStack.add(input);
        }
    }
  }

  return frontierStack.single;
}

/// Iteratively walks a runtime `SHACL-list` rooted at [head] in [dataGraph] in
/// `O(1)` call-stack space, returning its ordered member list or `null` if
/// [head] is not a well-formed `SHACL-list` (non-subject, dirty `rdf:nil`,
/// missing/multiple `rdf:first` or `rdf:rest`, or cyclic `rdf:rest+`).
///
/// Enforces `quotas.maxListLength` uncaught via [ShaclQuotaException].
List<RdfTerm>? tryReadRuntimeShaclList(
  Graph dataGraph,
  RdfTerm head, {
  required bool rdfNilClean,
  required ShaclQuotas quotas,
  required void Function([int delta]) chargeSteps,
}) {
  chargeSteps();
  if (head is! RdfSubject || !rdfNilClean) {
    return null;
  }
  if (head == Rdf.nil) {
    return const <RdfTerm>[];
  }

  final items = <RdfTerm>[];
  final visited = <RdfSubject>{};
  var current = head;

  while (current != Rdf.nil) {
    chargeSteps();
    if (!visited.add(current)) {
      return null;
    }
    final firstIter = dataGraph.objectsOf(current, Rdf.first).iterator;
    if (!firstIter.moveNext()) {
      return null;
    }
    final firstVal = firstIter.current;
    if (firstIter.moveNext()) {
      return null;
    }

    final restIter = dataGraph.objectsOf(current, Rdf.rest).iterator;
    if (!restIter.moveNext()) {
      return null;
    }
    final restVal = restIter.current;
    if (restIter.moveNext() || restVal is! RdfSubject) {
      return null;
    }

    items.add(firstVal);
    if (items.length > quotas.maxListLength) {
      throw ShaclQuotaException(
        'Runtime SHACL list length (${items.length}) exceeds '
        'maxListLength (${quotas.maxListLength}).',
        kind: ShaclQuotaKind.maxListLength,
        limit: quotas.maxListLength,
        observed: items.length,
      );
    }
    current = restVal;
  }

  return items;
}

/// Instruction on the iterative LIFO task stack of [evaluatePropertyPath].
sealed class _PathTask {
  const _PathTask();
}

/// Pops the top frontier from `frontierStack`, evaluates [path] (in forward or
/// [inverted] direction), and pushes the resulting deduplicated frontier.
final class _EvalPathOpTask extends _PathTask {
  const _EvalPathOpTask(this.path, {required this.inverted});

  /// Property-path sub-expression to evaluate against the current frontier.
  final ShaclPath path;

  /// Whether traversal direction is inverted by an enclosing odd number of
  /// [InversePath] operators.
  final bool inverted;
}

/// Pushes a saved input [frontier] onto `frontierStack` before evaluating a
/// branch of an [AlternativePath] or [ZeroOrOnePath].
final class _PushFrontierTask extends _PathTask {
  const _PushFrontierTask(this.frontier);

  /// Snapshot frontier seeded as input to the next [_EvalPathOpTask].
  final Set<RdfTerm> frontier;
}

/// Pops a completed branch output frontier from `frontierStack` and unions its
/// terms into [targetUnion].
final class _MergeIntoUnionTask extends _PathTask {
  const _MergeIntoUnionTask(this.targetUnion);

  /// Accumulator set shared across all branches of an [AlternativePath] or
  /// [ZeroOrOnePath].
  final Set<RdfTerm> targetUnion;
}

/// Pushes the completed [targetUnion] accumulator onto `frontierStack` once all
/// branches of an [AlternativePath] or [ZeroOrOnePath] have merged.
final class _FinishUnionTask extends _PathTask {
  const _FinishUnionTask(this.targetUnion);

  /// Completed union frontier pushed as the operator's output.
  final Set<RdfTerm> targetUnion;
}

/// Fixed-point transitive-closure driver for [ZeroOrMorePath] and
/// [OneOrMorePath].
///
/// Pops the latest frontier from `frontierStack`, adds unseen nodes into
/// [visited] to form `delta`, and either terminates by pushing [visited] (when
/// `delta` is empty) or schedules another step of [elt] over `delta`.
final class _ClosureStepTask extends _PathTask {
  const _ClosureStepTask({
    required this.elt,
    required this.inverted,
    required this.visited,
  });

  /// Repeated inner path expression (`elt*` or `elt+`).
  final ShaclPath elt;

  /// Whether each transitive hop of [elt] runs in reverse.
  final bool inverted;

  /// Cumulative set of all nodes reached across closure iterations so far.
  final Set<RdfTerm> visited;
}
