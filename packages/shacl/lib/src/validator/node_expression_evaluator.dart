/// Iterative `O(1)`-call-stack evaluator ([FullExpressionKernel]) for all `25`
/// W3C SHACL 1.2 `shnex:*` functions and custom named- and list-parameter
/// expression functions.
///
/// Every operator executes via resumable heap-allocated [RunTask] frames on
/// [ValidationRunHost]'s LIFO task stack (`0` recursive Dart calls), pre-charges
/// step quotas before buffer growth (`1 + child.length` before `List.addAll`
/// and `1` step per visited element or candidate), and propagates
/// `minCycleDepth` across nested evaluations.
library;

import 'dart:math' show min;

import 'package:rdf_dart/rdf_dart.dart';

import '../compiler/expression_compiler_contract.dart';
import '../compiler/node_expression_compiler.dart';
import '../compiler/shapes_compiler.dart';
import '../exception.dart';
import '../kernel/sparql_term_algebra.dart';
import '../model/shacl_ast.dart';
import '../model/validation_report.dart';
import '../vocab/shnex_vocab.dart';
import 'constraint_validators.dart';
import 'expression_kernel_contract.dart';
import 'path_evaluator.dart';
import 'sparql_functions.dart';

/// Canonical `"true"^^xsd:boolean` literal returned by boolean `shnex:*`
/// operators.
final Literal _kTrueLiteral = Literal.boolean(true);

/// Canonical `"false"^^xsd:boolean` literal returned by boolean `shnex:*`
/// operators.
final Literal _kFalseLiteral = Literal.boolean(false);

/// Canonical `"0"^^xsd:integer` literal returned by `shnex:sum` on empty input.
final Literal _kZeroIntLiteral = Literal.integer(0);

/// W3C SHACL 1.2 Node Expressions and Dynamic SHACL runtime kernel backing
/// `ShapesGraph.compile` and `ShapesGraph.evaluateNodeExpression`.
final class FullExpressionKernel implements NodeExpressionRuntimeKernel {
  /// Creates a `const` [FullExpressionKernel].
  const FullExpressionKernel();

  @override
  bool get isCoreOnly => false;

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
    void trampolinedComplete(EvalOutcome<List<RdfTerm>> outcome) {
      host.pushTask(CallbackRunTask(() => onComplete(outcome)));
    }

    if (isInlineConstantExpression(expression)) {
      final out = evaluateInlineConstantExpression(expression);
      trampolinedComplete(EvalOutcome.ok(out));
      return;
    }

    if (expression is! CompiledNodeExpression) {
      throw ArgumentError.value(
        expression,
        'expression',
        'Unrecognized external ShaclNodeExpression implementation.',
      );
    }

    host.pushTask(
      _EvalCompiledExprTask(
        kernel: this,
        expr: expression,
        focusNode: focusNode,
        scope: scope,
        activationFrame: activationFrame,
        enclosingShapeId: enclosingShapeId,
        slotPredicate: slotPredicate,
        onComplete: trampolinedComplete,
      ),
    );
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
  }) => pushExtensionOrDynamicConstraintTask(
    host,
    this,
    constraint: constraint,
    shape: shape,
    focusNode: focusNode,
    valueNodes: valueNodes,
    valueNodeSet: valueNodeSet,
    emitResult: emitResult,
    recordCycleDepth: recordCycleDepth,
    recordFailure: recordFailure,
    pushQualifiedCountDelegate: pushQualifiedCountDelegate,
    pushReifierShapeDelegate: pushReifierShapeDelegate,
    pushUniqueValuesDelegate: pushUniqueValuesDelegate,
  );
}

/// Builds a [RawEvaluationFrame] for diagnostic trace construction during
/// expression evaluation.
RawEvaluationFrame _makeExprFrame(
  RdfSubject? shapeId,
  RdfTerm? focusNode, {
  Iri? functionIri,
  ShaclPath? path,
  Iri? predicate,
}) => (
  shape: shapeId,
  focusNode: focusNode,
  path: path,
  functionIri: functionIri,
  predicate: predicate,
);

/// Captures an elided failure trace ending at [functionIri] and delivers an
/// [EvalOutcome.failure] to [onComplete].
void _deliverFailure(
  ValidationRunHost host,
  void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete, {
  required RdfSubject? enclosingShapeId,
  required RdfTerm? focusNode,
  required Iri functionIri,
  ShaclPath? path,
  int minCycleDepth = kNoCycleTaint,
  String? reason,
}) {
  final trace = host.buildCurrentFailureTrace(
    _makeExprFrame(
      enclosingShapeId,
      focusNode,
      functionIri: functionIri,
      path: path,
    ),
  );
  onComplete(
    EvalOutcome<List<RdfTerm>>.failure(
      trace,
      minCycleDepth: minCycleDepth,
      reason: reason,
    ),
  );
}

/// Primary dispatcher [RunTask] evaluating a single [CompiledNodeExpression]
/// node against [focusNode] and [scope].
final class _EvalCompiledExprTask implements RunTask {
  const _EvalCompiledExprTask({
    required this.kernel,
    required this.expr,
    required this.focusNode,
    required this.scope,
    required this.activationFrame,
    required this.enclosingShapeId,
    required this.slotPredicate,
    required this.onComplete,
  });

  /// Owning runtime expression kernel.
  final FullExpressionKernel kernel;

  /// Compiled node-expression opcode to evaluate.
  final CompiledNodeExpression expr;

  /// Active focus node, or `null` when unbound.
  final RdfTerm? focusNode;

  /// Active variable or custom-function parameter binding scope.
  final ExpressionScope scope;

  /// Current `sparql:bnode(label)` activation frame.
  final ExpressionActivationFrame activationFrame;

  /// Optional enclosing shape identifier for failure trace frames.
  final RdfSubject? enclosingShapeId;

  /// Optional shape or constraint predicate hosting [expr].
  final Iri? slotPredicate;

  /// Continuation invoked with the three-valued sequence outcome.
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  /// Schedules evaluation of [child] on [host], inheriting [focusNode],
  /// [scope], and [activationFrame] unless explicitly overridden.
  void _evalChild(
    ValidationRunHost host,
    ShaclNodeExpression child, {
    RdfTerm? childFocusNode,
    bool overrideFocusNode = false,
    ExpressionScope? childScope,
    ExpressionActivationFrame? childActivationFrame,
    required void Function(EvalOutcome<List<RdfTerm>> outcome) then,
  }) {
    kernel.pushEvaluateExpression(
      host,
      child,
      focusNode: overrideFocusNode ? childFocusNode : focusNode,
      scope: childScope ?? scope,
      activationFrame: childActivationFrame ?? activationFrame,
      enclosingShapeId: enclosingShapeId,
      onComplete: then,
    );
  }

  @override
  void step(ValidationRunHost host) {
    final current = expr;
    switch (current) {
      case ListNodeExpression(:final items):
        host.chargeSteps(1 + (items.length ~/ 64));
        onComplete(EvalOutcome.ok(items));

      case VarNodeExpression(:final variableName):
        if (variableName == 'focusNode') {
          final fn = focusNode;
          if (fn == null) {
            _deliverFailure(
              host,
              onComplete,
              enclosingShapeId: enclosingShapeId,
              focusNode: null,
              functionIri: Shnex.varExpression.iri,
              reason: 'Unbound focusNode in shnex:VarExpression("focusNode").',
            );
            return;
          }
          onComplete(EvalOutcome.ok(<RdfTerm>[fn]));
          return;
        }
        final sc = scope;
        if (sc is VarsExpressionScope) {
          final bound = sc.variables[variableName];
          if (bound != null) {
            onComplete(EvalOutcome.ok(<RdfTerm>[bound]));
            return;
          }
        }
        onComplete(EvalOutcome.ok(const <RdfTerm>[]));

      case PathValuesNodeExpression(:final path, :final focusNodeExpr):
        void evaluateFromResolvedNodes(
          List<RdfTerm> focusNodes,
          int prevCycleDepth,
        ) {
          if (focusNodes.isEmpty) {
            onComplete(
              EvalOutcome.ok(const <RdfTerm>[], minCycleDepth: prevCycleDepth),
            );
            return;
          }
          if (focusNodes.length > 1) {
            _deliverFailure(
              host,
              onComplete,
              enclosingShapeId: enclosingShapeId,
              focusNode: focusNode,
              functionIri: Shnex.pathValuesExpression.iri,
              path: path,
              minCycleDepth: prevCycleDepth,
              reason:
                  'shnex:focusNode produced ${focusNodes.length} nodes '
                  '(expected at most 1).',
            );
            return;
          }
          final targetFocus = focusNodes.single;
          if (path is PredicatePath) {
            host.pushResolvePredicatePropertyValues(
              targetFocus,
              path.predicate,
              enclosingShapeId: enclosingShapeId,
              onComplete: (res) {
                final mergedDepth = min(prevCycleDepth, res.minCycleDepth);
                if (res.isFailure) {
                  onComplete(
                    EvalOutcome.failure(
                      res.failureTrace!,
                      minCycleDepth: mergedDepth,
                      reason: res.failureReason,
                    ),
                  );
                } else {
                  onComplete(
                    EvalOutcome.ok(res.value, minCycleDepth: mergedDepth),
                  );
                }
              },
            );
            return;
          }
          final pathSet = evaluatePropertyPath(
            host.dataGraph,
            targetFocus,
            path,
            host.chargeSteps,
          );
          onComplete(
            EvalOutcome.ok(
              pathSet.toList(growable: false),
              minCycleDepth: prevCycleDepth,
            ),
          );
        }

        if (focusNodeExpr == null) {
          final fn = focusNode;
          if (fn == null) {
            _deliverFailure(
              host,
              onComplete,
              enclosingShapeId: enclosingShapeId,
              focusNode: null,
              functionIri: Shnex.pathValuesExpression.iri,
              path: path,
              reason: 'Unbound focusNode in shnex:PathValuesExpression.',
            );
            return;
          }
          evaluateFromResolvedNodes(<RdfTerm>[fn], kNoCycleTaint);
        } else {
          _evalChild(
            host,
            focusNodeExpr,
            then: (out) {
              if (out.isFailure) {
                onComplete(out);
                return;
              }
              evaluateFromResolvedNodes(out.value, out.minCycleDepth);
            },
          );
        }

      case ExistsNodeExpression(:final inner):
        _evalChild(
          host,
          inner,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            onComplete(
              EvalOutcome.ok(<RdfTerm>[
                out.value.isNotEmpty ? _kTrueLiteral : _kFalseLiteral,
              ], minCycleDepth: out.minCycleDepth),
            );
          },
        );

      case IfNodeExpression(:final condition, :final thenExpr, :final elseExpr):
        _evalChild(
          host,
          condition,
          then: (condOut) {
            if (condOut.isFailure) {
              onComplete(condOut);
              return;
            }
            final condVals = condOut.value;
            final isTrue =
                condVals.length == 1 && condVals.single == _kTrueLiteral;
            final branch = isTrue ? thenExpr : elseExpr;
            if (branch == null) {
              onComplete(
                EvalOutcome.ok(
                  const <RdfTerm>[],
                  minCycleDepth: condOut.minCycleDepth,
                ),
              );
              return;
            }
            _evalChild(
              host,
              branch,
              then: (brOut) {
                final d = min(condOut.minCycleDepth, brOut.minCycleDepth);
                if (brOut.isFailure) {
                  onComplete(
                    EvalOutcome.failure(
                      brOut.failureTrace!,
                      minCycleDepth: d,
                      reason: brOut.failureReason,
                    ),
                  );
                } else {
                  onComplete(EvalOutcome.ok(brOut.value, minCycleDepth: d));
                }
              },
            );
          },
        );

      case DistinctNodeExpression(:final nodesExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            final input = out.value;
            if (input.length <= 1) {
              onComplete(out);
              return;
            }
            final seen = <RdfTerm>{};
            final dedup = <RdfTerm>[];
            for (final n in input) {
              host.chargeSteps();
              if (seen.add(n)) {
                dedup.add(n);
              }
            }
            onComplete(EvalOutcome.ok(dedup, minCycleDepth: out.minCycleDepth));
          },
        );

      case IntersectionNodeExpression(:final operands):
        if (operands.isEmpty) {
          onComplete(EvalOutcome.ok(const <RdfTerm>[]));
          return;
        }
        host.pushTask(
          _IntersectionSequenceTask(
            kernel: kernel,
            operands: operands,
            focusNode: focusNode,
            scope: scope,
            activationFrame: activationFrame,
            enclosingShapeId: enclosingShapeId,
            onComplete: onComplete,
          ),
        );

      case ConcatNodeExpression(:final operands):
        if (operands.isEmpty) {
          onComplete(EvalOutcome.ok(const <RdfTerm>[]));
          return;
        }
        host.pushTask(
          _ConcatSequenceTask(
            kernel: kernel,
            operands: operands,
            focusNode: focusNode,
            scope: scope,
            activationFrame: activationFrame,
            enclosingShapeId: enclosingShapeId,
            onComplete: onComplete,
          ),
        );

      case RemoveNodeExpression(:final nodesExpr, :final removeExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (nOut) {
            if (nOut.isFailure) {
              onComplete(nOut);
              return;
            }
            _evalChild(
              host,
              removeExpr,
              then: (mOut) {
                final d = min(nOut.minCycleDepth, mOut.minCycleDepth);
                if (mOut.isFailure) {
                  onComplete(
                    EvalOutcome.failure(
                      mOut.failureTrace!,
                      minCycleDepth: d,
                      reason: mOut.failureReason,
                    ),
                  );
                  return;
                }
                final base = nOut.value;
                final rem = mOut.value;
                if (base.isEmpty || rem.isEmpty) {
                  onComplete(EvalOutcome.ok(base, minCycleDepth: d));
                  return;
                }
                final remSet = <RdfTerm>{};
                for (final r in rem) {
                  host.chargeSteps();
                  remSet.add(r);
                }
                final filtered = <RdfTerm>[];
                for (final item in base) {
                  host.chargeSteps();
                  if (!remSet.contains(item)) {
                    filtered.add(item);
                  }
                }
                onComplete(EvalOutcome.ok(filtered, minCycleDepth: d));
              },
            );
          },
        );

      case FilterShapeNodeExpression(:final shape, :final nodesExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (nOut) {
            if (nOut.isFailure) {
              onComplete(nOut);
              return;
            }
            if (nOut.value.isEmpty) {
              onComplete(nOut);
              return;
            }
            host.pushTask(
              _ShapeFilterLoopTask(
                mode: _ShapeFilterMode.filterAll,
                shape: shape,
                candidates: nOut.value,
                initialCycleDepth: nOut.minCycleDepth,
                onComplete: onComplete,
              ),
            );
          },
        );

      case LimitNodeExpression(:final limit, :final nodesExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            final list = out.value;
            final lenBig = BigInt.from(list.length);
            if (limit >= lenBig) {
              onComplete(out);
              return;
            }
            final count = limit.toInt();
            host.chargeSteps(1 + count);
            onComplete(
              EvalOutcome.ok(
                count == 0 ? const <RdfTerm>[] : list.sublist(0, count),
                minCycleDepth: out.minCycleDepth,
              ),
            );
          },
        );

      case OffsetNodeExpression(:final offset, :final nodesExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            final list = out.value;
            if (offset == BigInt.zero) {
              onComplete(out);
              return;
            }
            final lenBig = BigInt.from(list.length);
            if (offset >= lenBig) {
              onComplete(
                EvalOutcome.ok(
                  const <RdfTerm>[],
                  minCycleDepth: out.minCycleDepth,
                ),
              );
              return;
            }
            final start = offset.toInt();
            host.chargeSteps(1 + (list.length - start));
            onComplete(
              EvalOutcome.ok(
                list.sublist(start),
                minCycleDepth: out.minCycleDepth,
              ),
            );
          },
        );

      case OrderByNodeExpression(
        :final nodesExpr,
        :final orderByExpr,
        :final descending,
      ):
        _evalChild(
          host,
          nodesExpr,
          then: (nOut) {
            if (nOut.isFailure) {
              onComplete(nOut);
              return;
            }
            if (nOut.value.isEmpty) {
              onComplete(nOut);
              return;
            }
            host.pushTask(
              _OrderByKeysTask(
                kernel: kernel,
                nodes: nOut.value,
                orderByExpr: orderByExpr,
                descending: descending,
                scope: scope,
                enclosingShapeId: enclosingShapeId,
                initialCycleDepth: nOut.minCycleDepth,
                onComplete: onComplete,
              ),
            );
          },
        );

      case FlatMapNodeExpression(:final flatMapExpr, :final nodesExpr):
        void startFlatMap(List<RdfTerm> inputNodes, int initDepth) {
          if (inputNodes.isEmpty) {
            onComplete(
              EvalOutcome.ok(const <RdfTerm>[], minCycleDepth: initDepth),
            );
            return;
          }
          host.pushTask(
            _FlatMapLoopTask(
              kernel: kernel,
              nodes: inputNodes,
              flatMapExpr: flatMapExpr,
              scope: scope,
              enclosingShapeId: enclosingShapeId,
              initialCycleDepth: initDepth,
              onComplete: onComplete,
            ),
          );
        }

        if (nodesExpr == null) {
          final fn = focusNode;
          if (fn == null) {
            _deliverFailure(
              host,
              onComplete,
              enclosingShapeId: enclosingShapeId,
              focusNode: null,
              functionIri: Shnex.flatMapExpression.iri,
              reason: 'Unbound focusNode in shnex:FlatMapExpression.',
            );
            return;
          }
          startFlatMap(<RdfTerm>[fn], kNoCycleTaint);
        } else {
          _evalChild(
            host,
            nodesExpr,
            then: (nOut) {
              if (nOut.isFailure) {
                onComplete(nOut);
                return;
              }
              startFlatMap(nOut.value, nOut.minCycleDepth);
            },
          );
        }

      case FindFirstNodeExpression(:final shape, :final nodesExpr):
        void startFindFirst(List<RdfTerm> candidates, int initDepth) {
          if (candidates.isEmpty) {
            onComplete(
              EvalOutcome.ok(const <RdfTerm>[], minCycleDepth: initDepth),
            );
            return;
          }
          host.pushTask(
            _ShapeFilterLoopTask(
              mode: _ShapeFilterMode.findFirst,
              shape: shape,
              candidates: candidates,
              initialCycleDepth: initDepth,
              onComplete: onComplete,
            ),
          );
        }

        if (nodesExpr == null) {
          final fn = focusNode;
          if (fn == null) {
            _deliverFailure(
              host,
              onComplete,
              enclosingShapeId: enclosingShapeId,
              focusNode: null,
              functionIri: Shnex.findFirstExpression.iri,
              reason: 'Unbound focusNode in shnex:FindFirstExpression.',
            );
            return;
          }
          startFindFirst(<RdfTerm>[fn], kNoCycleTaint);
        } else {
          _evalChild(
            host,
            nodesExpr,
            then: (nOut) {
              if (nOut.isFailure) {
                onComplete(nOut);
                return;
              }
              startFindFirst(nOut.value, nOut.minCycleDepth);
            },
          );
        }

      case MatchAllNodeExpression(:final shape, :final nodesExpr):
        void startMatchAll(List<RdfTerm> candidates, int initDepth) {
          if (candidates.isEmpty) {
            onComplete(
              EvalOutcome.ok(<RdfTerm>[
                _kTrueLiteral,
              ], minCycleDepth: initDepth),
            );
            return;
          }
          host.pushTask(
            _ShapeFilterLoopTask(
              mode: _ShapeFilterMode.matchAll,
              shape: shape,
              candidates: candidates,
              initialCycleDepth: initDepth,
              onComplete: onComplete,
            ),
          );
        }

        if (nodesExpr == null) {
          final fn = focusNode;
          if (fn == null) {
            _deliverFailure(
              host,
              onComplete,
              enclosingShapeId: enclosingShapeId,
              focusNode: null,
              functionIri: Shnex.matchAllExpression.iri,
              reason: 'Unbound focusNode in shnex:MatchAllExpression.',
            );
            return;
          }
          startMatchAll(<RdfTerm>[fn], kNoCycleTaint);
        } else {
          _evalChild(
            host,
            nodesExpr,
            then: (nOut) {
              if (nOut.isFailure) {
                onComplete(nOut);
                return;
              }
              startMatchAll(nOut.value, nOut.minCycleDepth);
            },
          );
        }

      case CountNodeExpression(:final nodesExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            onComplete(
              EvalOutcome.ok(<RdfTerm>[
                Literal.bigInt(BigInt.from(out.value.length)),
              ], minCycleDepth: out.minCycleDepth),
            );
          },
        );

      case MinNodeExpression(:final nodesExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            final vals = out.value;
            if (vals.isEmpty) {
              onComplete(out);
              return;
            }
            var best = vals.first;
            for (var i = 1; i < vals.length; i++) {
              host.chargeSteps();
              final cand = vals[i];
              if (compareSparqlOrderBy(
                    cand,
                    best,
                    blankNodeId: host.blankNodeEncounterId,
                  ) <
                  0) {
                best = cand;
              }
            }
            onComplete(
              EvalOutcome.ok(<RdfTerm>[best], minCycleDepth: out.minCycleDepth),
            );
          },
        );

      case MaxNodeExpression(:final nodesExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            final vals = out.value;
            if (vals.isEmpty) {
              onComplete(out);
              return;
            }
            var best = vals.first;
            for (var i = 1; i < vals.length; i++) {
              host.chargeSteps();
              final cand = vals[i];
              if (compareSparqlOrderBy(
                    cand,
                    best,
                    blankNodeId: host.blankNodeEncounterId,
                  ) >
                  0) {
                best = cand;
              }
            }
            onComplete(
              EvalOutcome.ok(<RdfTerm>[best], minCycleDepth: out.minCycleDepth),
            );
          },
        );

      case SumNodeExpression(:final nodesExpr):
        _evalChild(
          host,
          nodesExpr,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            final vals = out.value;
            if (vals.isEmpty) {
              onComplete(
                EvalOutcome.ok(<RdfTerm>[
                  _kZeroIntLiteral,
                ], minCycleDepth: out.minCycleDepth),
              );
              return;
            }
            Literal? acc;
            for (var i = 0; i < vals.length; i++) {
              host.chargeSteps();
              final term = vals[i];
              if (acc == null) {
                final decoded = decodeSparqlNumeric(term);
                acc = decoded == null ? null : encodeSparqlNumeric(decoded);
              } else {
                acc = sparqlNumericAdd(acc, term);
              }
              if (acc == null) {
                _deliverFailure(
                  host,
                  onComplete,
                  enclosingShapeId: enclosingShapeId,
                  focusNode: focusNode,
                  functionIri: Shnex.sumExpression.iri,
                  minCycleDepth: out.minCycleDepth,
                  reason:
                      'Non-numeric, ill-typed, or > 4096-digit term in '
                      'shnex:sum.',
                );
                return;
              }
            }
            onComplete(
              EvalOutcome.ok(<RdfTerm>[acc!], minCycleDepth: out.minCycleDepth),
            );
          },
        );

      case InstancesOfNodeExpression(:final typesExpr):
        _evalChild(
          host,
          typesExpr,
          then: (out) {
            if (out.isFailure) {
              onComplete(out);
              return;
            }
            final typeTerms = out.value;
            if (typeTerms.isEmpty) {
              onComplete(out);
              return;
            }
            final classIris = <IriTerm>[];
            for (final t in typeTerms) {
              host.chargeSteps();
              if (t is! IriTerm) {
                _deliverFailure(
                  host,
                  onComplete,
                  enclosingShapeId: enclosingShapeId,
                  focusNode: focusNode,
                  functionIri: Shnex.instancesOfExpression.iri,
                  minCycleDepth: out.minCycleDepth,
                  reason: 'Non-IRI class term in shnex:instancesOf.',
                );
                return;
              }
              classIris.add(t);
            }
            final allSubClasses = <RdfTerm>{};
            for (final cls in classIris) {
              allSubClasses.addAll(host.subClassesOf(cls));
            }
            final seenInstances = <RdfTerm>{};
            final instances = <RdfTerm>[];
            for (final subCls in allSubClasses) {
              for (final tr in host.dataGraph.match(
                predicate: Rdf.type,
                object: subCls,
              )) {
                host.chargeSteps();
                if (seenInstances.add(tr.subject)) {
                  instances.add(tr.subject);
                }
              }
            }
            onComplete(
              EvalOutcome.ok(instances, minCycleDepth: out.minCycleDepth),
            );
          },
        );

      case NodesMatchingNodeExpression(:final shape):
        host.pushTask(
          _NodesMatchingStreamTask(
            shape: shape,
            nextCandidate: host.createDistinctGraphNodeStreamer(),
            onComplete: onComplete,
          ),
        );

      case ArgNodeExpression(:final parameterIri, :final argumentIndex):
        if (parameterIri != null) {
          final sc = scope;
          if (sc is NamedArgsExpressionScope) {
            final boundExpr = sc.arguments[parameterIri];
            if (boundExpr != null) {
              // W3C §6.3 `#ArgExpression-evaluation` rule 2: evaluate bound
              // named argument expression in empty unified scope `{}`!
              _evalChild(
                host,
                boundExpr,
                childScope: ExpressionScope.empty,
                then: onComplete,
              );
              return;
            }
          }
          onComplete(EvalOutcome.ok(const <RdfTerm>[]));
          return;
        }
        final idxBig = argumentIndex!;
        final sc = scope;
        if (sc is ListArgsExpressionScope &&
            idxBig >= BigInt.zero &&
            idxBig < BigInt.from(sc.arguments.length)) {
          onComplete(EvalOutcome.ok(<RdfTerm>[sc.arguments[idxBig.toInt()]]));
          return;
        }
        onComplete(EvalOutcome.ok(const <RdfTerm>[]));

      case ConformsToShapeNodeExpression(:final nodeExpr, :final shapeExpr):
        _evalChild(
          host,
          nodeExpr,
          then: (nodeOut) {
            _evalChild(
              host,
              shapeExpr,
              then: (shapeOut) {
                final d = min(nodeOut.minCycleDepth, shapeOut.minCycleDepth);
                if (nodeOut.isFailure) {
                  onComplete(
                    EvalOutcome.failure(
                      nodeOut.failureTrace!,
                      minCycleDepth: d,
                      reason: nodeOut.failureReason,
                    ),
                  );
                  return;
                }
                if (shapeOut.isFailure) {
                  onComplete(
                    EvalOutcome.failure(
                      shapeOut.failureTrace!,
                      minCycleDepth: d,
                      reason: shapeOut.failureReason,
                    ),
                  );
                  return;
                }
                if (nodeOut.value.length > 1 || shapeOut.value.length > 1) {
                  _deliverFailure(
                    host,
                    onComplete,
                    enclosingShapeId: enclosingShapeId,
                    focusNode: focusNode,
                    functionIri: Shnex.conformsToShape.iri,
                    minCycleDepth: d,
                    reason: 'shnex:conformsToShape argument produced > 1 output nodes.',
                  );
                  return;
                }
                if (nodeOut.value.isEmpty || shapeOut.value.isEmpty) {
                  onComplete(
                    EvalOutcome.ok(const <RdfTerm>[], minCycleDepth: d),
                  );
                  return;
                }
                final targetNode = nodeOut.value.single;
                final shapeTerm = shapeOut.value.single;
                if (shapeTerm is! IriTerm) {
                  _deliverFailure(
                    host,
                    onComplete,
                    enclosingShapeId: enclosingShapeId,
                    focusNode: focusNode,
                    functionIri: Shnex.conformsToShape.iri,
                    minCycleDepth: d,
                    reason:
                        'shnex:conformsToShape second argument is not an IRI.',
                  );
                  return;
                }
                final targetShape = host.ir.shapesById[shapeTerm];
                if (targetShape == null) {
                  _deliverFailure(
                    host,
                    onComplete,
                    enclosingShapeId: enclosingShapeId,
                    focusNode: focusNode,
                    functionIri: Shnex.conformsToShape.iri,
                    minCycleDepth: d,
                    reason: 'Unknown shape IRI in shnex:conformsToShape.',
                  );
                  return;
                }
                host.pushConformanceProbe(targetShape, targetNode, (conf) {
                  final merged = min(d, conf.minCycleDepth);
                  if (conf.isFailure) {
                    onComplete(
                      EvalOutcome.failure(
                        conf.failureTrace!,
                        minCycleDepth: merged,
                        reason: conf.failureReason,
                      ),
                    );
                  } else {
                    onComplete(
                      EvalOutcome.ok(<RdfTerm>[
                        conf.conforms ? _kTrueLiteral : _kFalseLiteral,
                      ], minCycleDepth: merged),
                    );
                  }
                });
              },
            );
          },
        );

      case CustomNamedCallNodeExpression(
        :final function,
        :final suppliedArguments,
        :final canonicalArgumentsTuple,
      ):
        final key = CustomNamedCallKey(
          function.functionIri,
          focusNode,
          ValueTuple<ShaclNodeExpression?>(canonicalArgumentsTuple),
        );
        final rawFrame = _makeExprFrame(
          enclosingShapeId,
          focusNode,
          functionIri: function.functionIri.iri,
        );
        final openDepth = host.lookupOpenCycleDepth(key);
        if (openDepth != null) {
          onComplete(
            EvalOutcome.failure(
              host.buildCurrentFailureTrace(rawFrame),
              minCycleDepth: openDepth,
              reason:
                  'Recursive custom named-parameter function cycle detected.',
            ),
          );
          return;
        }
        host.pushCycleFrame(key, rawFrame);
        kernel.pushEvaluateExpression(
          host,
          function.bodyExpression,
          focusNode: focusNode,
          scope: ExpressionScope.namedArgs(suppliedArguments),
          activationFrame: activationFrame,
          enclosingShapeId: enclosingShapeId,
          onComplete: (bodyOut) {
            host.popCycleFrame(key);
            onComplete(bodyOut);
          },
        );

      case CustomListCallNodeExpression(:final function, :final arguments):
        host.pushTask(
          _CustomListCallTask(
            kernel: kernel,
            function: function,
            arguments: arguments,
            focusNode: focusNode,
            callerScope: scope,
            activationFrame: activationFrame,
            enclosingShapeId: enclosingShapeId,
            onComplete: onComplete,
          ),
        );

      case SparqlFunctionNodeExpression():
        pushEvaluateSparqlFunction(
          host,
          kernel,
          current,
          focusNode: focusNode,
          scope: scope,
          activationFrame: activationFrame,
          enclosingShapeId: enclosingShapeId,
          onComplete: onComplete,
        );
    }
  }
}

/// Evaluates `shnex:intersection ( e_1 ... e_k )` (`k >= 1`), preserving
/// distinct first-seen order from `e_1`.
final class _IntersectionSequenceTask implements RunTask {
  _IntersectionSequenceTask({
    required this.kernel,
    required this.operands,
    required this.focusNode,
    required this.scope,
    required this.activationFrame,
    required this.enclosingShapeId,
    required this.onComplete,
  });

  /// Owning runtime expression kernel.
  final FullExpressionKernel kernel;

  /// Intersected operand expressions (`k >= 1`).
  final List<ShaclNodeExpression> operands;

  /// Active focus node, or `null` when unbound.
  final RdfTerm? focusNode;

  /// Active variable or custom-function parameter scope.
  final ExpressionScope scope;

  /// Current `sparql:bnode(label)` activation frame.
  final ExpressionActivationFrame activationFrame;

  /// Optional enclosing shape identifier for failure trace frames.
  final RdfSubject? enclosingShapeId;

  /// Continuation receiving the intersected sequence outcome.
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  /// Next 0-based index in [operands] to evaluate.
  int _idx = 0;

  /// Minimum active-spine cycle depth observed across evaluated operands.
  int _minCycleDepth = kNoCycleTaint;

  /// Surviving distinct terms in first-seen order from `operands[0]`.
  List<RdfTerm>? _orderedDistinct;

  /// First operand failure encountered, if any.
  EvalOutcome<List<RdfTerm>>? _failure;

  @override
  void step(ValidationRunHost host) {
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }
    if (_idx >= operands.length) {
      onComplete(
        EvalOutcome.ok(
          _orderedDistinct ?? const <RdfTerm>[],
          minCycleDepth: _minCycleDepth,
        ),
      );
      return;
    }
    final expr = operands[_idx++];
    host.pushTask(this);
    kernel.pushEvaluateExpression(
      host,
      expr,
      focusNode: focusNode,
      scope: scope,
      activationFrame: activationFrame,
      enclosingShapeId: enclosingShapeId,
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
        if (_orderedDistinct == null) {
          final seen = <RdfTerm>{};
          final ord = <RdfTerm>[];
          for (final t in out.value) {
            host.chargeSteps();
            if (seen.add(t)) {
              ord.add(t);
            }
          }
          _orderedDistinct = ord;
        } else if (_orderedDistinct!.isNotEmpty) {
          final rhs = <RdfTerm>{};
          for (final t in out.value) {
            host.chargeSteps();
            rhs.add(t);
          }
          final kept = <RdfTerm>[];
          for (final t in _orderedDistinct!) {
            host.chargeSteps();
            if (rhs.contains(t)) {
              kept.add(t);
            }
          }
          _orderedDistinct = kept;
        }
      },
    );
  }
}

/// Evaluates `shnex:concat ( e_1 ... e_k )`, pre-charging `1 + child.length`
/// steps before each `List.addAll`.
final class _ConcatSequenceTask implements RunTask {
  _ConcatSequenceTask({
    required this.kernel,
    required this.operands,
    required this.focusNode,
    required this.scope,
    required this.activationFrame,
    required this.enclosingShapeId,
    required this.onComplete,
  });

  /// Owning runtime expression kernel.
  final FullExpressionKernel kernel;

  /// Concatenated operand expressions (`k >= 1`).
  final List<ShaclNodeExpression> operands;

  /// Active focus node, or `null` when unbound.
  final RdfTerm? focusNode;

  /// Active variable or custom-function parameter scope.
  final ExpressionScope scope;

  /// Current `sparql:bnode(label)` activation frame.
  final ExpressionActivationFrame activationFrame;

  /// Optional enclosing shape identifier for failure trace frames.
  final RdfSubject? enclosingShapeId;

  /// Continuation receiving the concatenated sequence outcome.
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  /// Next 0-based index in [operands] to evaluate.
  int _idx = 0;

  /// Minimum active-spine cycle depth observed across evaluated operands.
  int _minCycleDepth = kNoCycleTaint;

  /// Accumulated output terms across completed operands.
  final List<RdfTerm> _acc = <RdfTerm>[];

  /// First operand failure encountered, if any.
  EvalOutcome<List<RdfTerm>>? _failure;

  @override
  void step(ValidationRunHost host) {
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }
    if (_idx >= operands.length) {
      onComplete(EvalOutcome.ok(_acc, minCycleDepth: _minCycleDepth));
      return;
    }
    final expr = operands[_idx++];
    host.pushTask(this);
    kernel.pushEvaluateExpression(
      host,
      expr,
      focusNode: focusNode,
      scope: scope,
      activationFrame: activationFrame,
      enclosingShapeId: enclosingShapeId,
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
        host.chargeSteps(1 + out.value.length);
        _acc.addAll(out.value);
      },
    );
  }
}

/// Execution mode for [_ShapeFilterLoopTask].
enum _ShapeFilterMode {
  /// Retains every candidate conforming to `shape` (`shnex:filterShape`).
  filterAll,

  /// Returns the first conforming candidate as a single-element sequence
  /// (`shnex:findFirst`).
  findFirst,

  /// Returns `"false"^^xsd:boolean` on the first non-conforming candidate, or
  /// `"true"^^xsd:boolean` when all candidates conform (`shnex:matchAll`).
  matchAll,
}

/// Shared iterative shape-testing loop for `shnex:filterShape`,
/// `shnex:findFirst`, and `shnex:matchAll`.
final class _ShapeFilterLoopTask implements RunTask {
  _ShapeFilterLoopTask({
    required this.mode,
    required this.shape,
    required this.candidates,
    required int initialCycleDepth,
    required this.onComplete,
  }) : _minCycleDepth = initialCycleDepth;

  /// Filtering behavior (`filterAll`, `findFirst`, or `matchAll`).
  final _ShapeFilterMode mode;

  /// Target [Shape] tested against each candidate node.
  final Shape shape;

  /// Ordered input candidate nodes.
  final List<RdfTerm> candidates;

  /// Continuation receiving the filtered or boolean outcome.
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  /// Next 0-based index in [candidates] to probe.
  int _idx = 0;

  /// Minimum active-spine cycle depth observed across input and probes.
  int _minCycleDepth;

  /// Conforming candidates accumulated in [_ShapeFilterMode.filterAll] mode.
  final List<RdfTerm> _kept = <RdfTerm>[];

  /// Short-circuit result set by `findFirst` or `matchAll`.
  List<RdfTerm>? _earlyResult;

  /// Conformance probe failure encountered, if any.
  EvalOutcome<List<RdfTerm>>? _failure;

  @override
  void step(ValidationRunHost host) {
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }
    if (_earlyResult != null) {
      onComplete(EvalOutcome.ok(_earlyResult!, minCycleDepth: _minCycleDepth));
      return;
    }
    if (_idx >= candidates.length) {
      final result = switch (mode) {
        _ShapeFilterMode.filterAll => _kept,
        _ShapeFilterMode.findFirst => const <RdfTerm>[],
        _ShapeFilterMode.matchAll => <RdfTerm>[_kTrueLiteral],
      };
      onComplete(EvalOutcome.ok(result, minCycleDepth: _minCycleDepth));
      return;
    }

    final cand = candidates[_idx++];
    host.chargeSteps();
    host.pushTask(this);
    host.pushConformanceProbe(shape, cand, (conf) {
      _minCycleDepth = min(_minCycleDepth, conf.minCycleDepth);
      if (conf.isFailure) {
        _failure = EvalOutcome.failure(
          conf.failureTrace!,
          minCycleDepth: _minCycleDepth,
          reason: conf.failureReason,
        );
        return;
      }
      switch (mode) {
        case _ShapeFilterMode.filterAll:
          if (conf.conforms) {
            _kept.add(cand);
          }
        case _ShapeFilterMode.findFirst:
          if (conf.conforms) {
            _earlyResult = <RdfTerm>[cand];
          }
        case _ShapeFilterMode.matchAll:
          if (!conf.conforms) {
            _earlyResult = <RdfTerm>[_kFalseLiteral];
          }
      }
    });
  }
}

/// Evaluates `shnex:flatMap` per input node in a fresh
/// [ExpressionActivationFrame] while preserving `scope`.
final class _FlatMapLoopTask implements RunTask {
  _FlatMapLoopTask({
    required this.kernel,
    required this.nodes,
    required this.flatMapExpr,
    required this.scope,
    required this.enclosingShapeId,
    required int initialCycleDepth,
    required this.onComplete,
  }) : _minCycleDepth = initialCycleDepth;

  /// Owning runtime expression kernel.
  final FullExpressionKernel kernel;

  /// Ordered input nodes mapped sequentially as `focusNode`.
  final List<RdfTerm> nodes;

  /// Per-element mapping expression (`shnex:flatMap`).
  final ShaclNodeExpression flatMapExpr;

  /// Preserved outer variable or custom-function parameter scope.
  final ExpressionScope scope;

  /// Optional enclosing shape identifier for failure trace frames.
  final RdfSubject? enclosingShapeId;

  /// Continuation receiving the flattened output sequence.
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  /// Next 0-based index in [nodes] to map.
  int _idx = 0;

  /// Minimum active-spine cycle depth observed across evaluations.
  int _minCycleDepth;

  /// Flattened output accumulator.
  final List<RdfTerm> _acc = <RdfTerm>[];

  /// Mapping failure encountered, if any.
  EvalOutcome<List<RdfTerm>>? _failure;

  @override
  void step(ValidationRunHost host) {
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }
    if (_idx >= nodes.length) {
      onComplete(EvalOutcome.ok(_acc, minCycleDepth: _minCycleDepth));
      return;
    }
    final elem = nodes[_idx++];
    host.chargeSteps();
    host.pushTask(this);
    kernel.pushEvaluateExpression(
      host,
      flatMapExpr,
      focusNode: elem,
      scope: scope,
      activationFrame: ExpressionActivationFrame(),
      enclosingShapeId: enclosingShapeId,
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
        host.chargeSteps(1 + out.value.length);
        _acc.addAll(out.value);
      },
    );
  }
}

/// Evaluates per-element keys for `shnex:orderBy` (each in a fresh
/// [ExpressionActivationFrame]) and stably sorts `(node, key, originalIndex)`
/// using transitive `compareSparqlOrderBy`.
final class _OrderByKeysTask implements RunTask {
  _OrderByKeysTask({
    required this.kernel,
    required this.nodes,
    required this.orderByExpr,
    required this.descending,
    required this.scope,
    required this.enclosingShapeId,
    required int initialCycleDepth,
    required this.onComplete,
  }) : _minCycleDepth = initialCycleDepth,
       _keys = List<RdfTerm?>.filled(nodes.length, null);

  /// Owning runtime expression kernel.
  final FullExpressionKernel kernel;

  /// Input sequence elements to sort.
  final List<RdfTerm> nodes;

  /// Sort-key expression evaluated with `focusNode = nodes[i]`.
  final ShaclNodeExpression orderByExpr;

  /// Whether to sort keys in descending SPARQL `ORDER BY` order.
  final bool descending;

  /// Preserved outer variable or custom-function parameter scope.
  final ExpressionScope scope;

  /// Optional enclosing shape identifier for failure trace frames.
  final RdfSubject? enclosingShapeId;

  /// Continuation receiving the stably sorted output sequence.
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  /// First output term (or `null` when empty) computed per element of [nodes].
  final List<RdfTerm?> _keys;

  /// Next 0-based index in [nodes] whose sort key must be evaluated.
  int _idx = 0;

  /// Minimum active-spine cycle depth observed across key evaluations.
  int _minCycleDepth;

  /// Sort-key evaluation failure encountered, if any.
  EvalOutcome<List<RdfTerm>>? _failure;

  @override
  void step(ValidationRunHost host) {
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }
    if (_idx < nodes.length) {
      final curIdx = _idx++;
      host.chargeSteps();
      host.pushTask(this);
      kernel.pushEvaluateExpression(
        host,
        orderByExpr,
        focusNode: nodes[curIdx],
        scope: scope,
        activationFrame: ExpressionActivationFrame(),
        enclosingShapeId: enclosingShapeId,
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
          _keys[curIdx] = out.value.isEmpty ? null : out.value.first;
        },
      );
      return;
    }

    final n = nodes.length;
    if (n <= 1) {
      onComplete(EvalOutcome.ok(nodes, minCycleDepth: _minCycleDepth));
      return;
    }

    // Pre-charge N * ceil(log2(N)) sorting steps.
    final log2Est = (n - 1).bitLength;
    host.chargeSteps(n * (log2Est > 0 ? log2Est : 1));

    // Eagerly assign encounter IDs to any BlankNode keys in input order so
    // comparator evaluation order during sort cannot perturb BlankNode IDs.
    for (var i = 0; i < n; i++) {
      final k = _keys[i];
      if (k is BlankNode) {
        host.blankNodeEncounterId(k);
      }
    }

    final indices = List<int>.generate(n, (i) => i);
    indices.sort((a, b) {
      var cmp = compareSparqlOrderBy(
        _keys[a],
        _keys[b],
        blankNodeId: host.blankNodeEncounterId,
      );
      if (descending) {
        cmp = -cmp;
      }
      return cmp != 0 ? cmp : a.compareTo(b);
    });

    final sorted = <RdfTerm>[for (final i in indices) nodes[i]];
    onComplete(EvalOutcome.ok(sorted, minCycleDepth: _minCycleDepth));
  }
}

/// Streams distinct candidate nodes from `dataGraph` (`subjects U objects`) for
/// `shnex:nodesMatching`.
final class _NodesMatchingStreamTask implements RunTask {
  _NodesMatchingStreamTask({
    required this.shape,
    required this.nextCandidate,
    required this.onComplete,
  });

  /// Target [Shape] tested against each distinct node in `dataGraph`.
  final Shape shape;

  /// Lazy streamer yielding distinct subjects and non-subject objects from
  /// `dataGraph`.
  final RdfTerm? Function() nextCandidate;

  /// Continuation receiving all conforming graph nodes.
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  /// Minimum active-spine cycle depth observed across conformance probes.
  int _minCycleDepth = kNoCycleTaint;

  /// Graph nodes conforming to [shape] in stream order.
  final List<RdfTerm> _matched = <RdfTerm>[];

  /// Conformance probe failure encountered, if any.
  EvalOutcome<List<RdfTerm>>? _failure;

  @override
  void step(ValidationRunHost host) {
    if (_failure != null) {
      onComplete(_failure!);
      return;
    }
    final cand = nextCandidate();
    if (cand == null) {
      onComplete(EvalOutcome.ok(_matched, minCycleDepth: _minCycleDepth));
      return;
    }
    host.pushTask(this);
    host.pushConformanceProbe(shape, cand, (conf) {
      _minCycleDepth = min(_minCycleDepth, conf.minCycleDepth);
      if (conf.isFailure) {
        _failure = EvalOutcome.failure(
          conf.failureTrace!,
          minCycleDepth: _minCycleDepth,
          reason: conf.failureReason,
        );
      } else if (conf.conforms) {
        _matched.add(cand);
      }
    });
  }
}

/// Evaluates all arguments of a custom `sh:ListParameterExpressionFunction`
/// (with error strictly preceding unbound across all arguments), checks
/// [CustomListCallKey] cycles, evaluates `function.bodyExpression`, and enforces
/// `<= 1` output node on the body result (W3C SHACL 1.2 Node Expressions §6.2).
final class _CustomListCallTask implements RunTask {
  _CustomListCallTask({
    required this.kernel,
    required this.function,
    required this.arguments,
    required this.focusNode,
    required this.callerScope,
    required this.activationFrame,
    required this.enclosingShapeId,
    required this.onComplete,
  });

  /// Owning runtime expression kernel.
  final FullExpressionKernel kernel;

  /// Target custom list-parameter function definition.
  final ListCustomFunctionIr function;

  /// Positional argument expressions evaluated in [callerScope].
  final List<ShaclNodeExpression> arguments;

  /// Active focus node passed into the function body, or `null` when unbound.
  final RdfTerm? focusNode;

  /// Caller's variable or custom-function parameter scope used for [arguments].
  final ExpressionScope callerScope;

  /// Shared `sparql:bnode(label)` activation frame.
  final ExpressionActivationFrame activationFrame;

  /// Optional enclosing shape identifier for failure trace frames.
  final RdfSubject? enclosingShapeId;

  /// Continuation receiving the `0`- or `1`-node function result.
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  /// Next 0-based index in [arguments] to evaluate.
  int _argIdx = 0;

  /// Minimum active-spine cycle depth observed across arguments and body.
  int _minCycleDepth = kNoCycleTaint;

  /// Whether at least one argument evaluated to the empty sequence `()`.
  bool _anyUnbound = false;

  /// First argument failure or multi-node error trace encountered, if any.
  List<ShaclEvaluationFrame>? _firstErrorTrace;

  /// Scrubbed reason accompanying [_firstErrorTrace].
  String? _firstErrorReason;

  /// Evaluated single-node positional arguments collected when `!_anyUnbound`.
  final List<RdfTerm> _boundArgs = <RdfTerm>[];

  @override
  void step(ValidationRunHost host) {
    if (_argIdx < arguments.length) {
      final argExpr = arguments[_argIdx++];
      host.pushTask(this);
      kernel.pushEvaluateExpression(
        host,
        argExpr,
        focusNode: focusNode,
        scope: callerScope,
        activationFrame: activationFrame,
        enclosingShapeId: enclosingShapeId,
        onComplete: (out) {
          _minCycleDepth = min(_minCycleDepth, out.minCycleDepth);
          if (out.isFailure) {
            _firstErrorTrace ??= out.failureTrace;
            _firstErrorReason ??= out.failureReason;
            return;
          }
          if (out.value.length > 1) {
            _firstErrorTrace ??= host.buildCurrentFailureTrace(
              _makeExprFrame(
                enclosingShapeId,
                focusNode,
                functionIri: function.functionIri.iri,
              ),
            );
            _firstErrorReason ??=
                'Argument to ${function.functionIri.value} produced '
                '${out.value.length} nodes (expected at most 1).';
            return;
          }
          if (out.value.isEmpty) {
            _anyUnbound = true;
            return;
          }
          _boundArgs.add(out.value.single);
        },
      );
      return;
    }

    // Error strictly precedes unbound across all argument positions!
    if (_firstErrorTrace != null) {
      onComplete(
        EvalOutcome.failure(
          _firstErrorTrace!,
          minCycleDepth: _minCycleDepth,
          reason: _firstErrorReason,
        ),
      );
      return;
    }
    if (_anyUnbound) {
      onComplete(
        EvalOutcome.ok(const <RdfTerm>[], minCycleDepth: _minCycleDepth),
      );
      return;
    }

    final key = CustomListCallKey(
      function.functionIri,
      focusNode,
      ValueTuple<RdfTerm>(_boundArgs),
    );
    final rawFrame = _makeExprFrame(
      enclosingShapeId,
      focusNode,
      functionIri: function.functionIri.iri,
    );
    final openDepth = host.lookupOpenCycleDepth(key);
    if (openDepth != null) {
      onComplete(
        EvalOutcome.failure(
          host.buildCurrentFailureTrace(rawFrame),
          minCycleDepth: min(_minCycleDepth, openDepth),
          reason: 'Recursive custom list-parameter function cycle detected.',
        ),
      );
      return;
    }

    host.pushCycleFrame(key, rawFrame);
    kernel.pushEvaluateExpression(
      host,
      function.bodyExpression,
      focusNode: focusNode,
      scope: ExpressionScope.listArgs(_boundArgs),
      activationFrame: activationFrame,
      enclosingShapeId: enclosingShapeId,
      onComplete: (bodyOut) {
        host.popCycleFrame(key);
        final d = min(_minCycleDepth, bodyOut.minCycleDepth);
        if (bodyOut.isFailure) {
          onComplete(
            EvalOutcome.failure(
              bodyOut.failureTrace!,
              minCycleDepth: d,
              reason: bodyOut.failureReason,
            ),
          );
          return;
        }
        if (bodyOut.value.length > 1) {
          onComplete(
            EvalOutcome.failure(
              host.buildCurrentFailureTrace(rawFrame),
              minCycleDepth: d,
              reason:
                  'Custom list-parameter function ${function.functionIri.value} '
                  'body produced ${bodyOut.value.length} nodes (expected <= 1).',
            ),
          );
          return;
        }
        onComplete(EvalOutcome.ok(bodyOut.value, minCycleDepth: d));
      },
    );
  }
}
