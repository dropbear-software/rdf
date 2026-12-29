/// Tier-2 `O(1)`-call-stack evaluator for all `77` W3C SHACL 1.2 / SPARQL 1.2
/// `sparql:*` functions (`5` special forms + `72` strict scalar operators).
///
/// Architectural guarantees:
/// * **Core-only DCE isolation:** This is the sole module in `package:shacl`
///   importing `package:crypto` (`show Hash, md5, sha1, sha256, sha384, sha512`)
///   and `evaluateXPathReplace`, so `ShapesGraph.compileCore` links `0` bytes
///   of `package:crypto`, `SparqlExpr`, or `_PikeVmExecutor`.
/// * **3-state SPARQL error precedence & `minCycleDepth` propagation:**
///   `sparql:coalesce`, `sparql:if`, `sparql:logical-and`, and
///   `sparql:logical-or` propagate `minCycleDepth` across absorbed child
///   failures, while all `72` strict scalar functions evaluate every argument
///   with `SparqlError` (`>= 2` output nodes or child failure) strictly
///   preceding `Unbound` (`0` output nodes) regardless of argument order.
/// * **`dart2js`-safe step & allocation pre-charging:** Read-only scans charge
///   `1 + (len ~/ 64)` steps using integer division (never `>>`), and
///   string-building operators charge `1` step per materialized output UTF-16
///   code unit before writing to buffers or slicing substrings.
library;

import 'dart:convert' show utf8;
import 'dart:math' show min;
import 'dart:typed_data' show ByteData, Endian;

import 'package:crypto/crypto.dart'
    show Hash, md5, sha1, sha256, sha384, sha512;
import 'package:rdf_dart/rdf_dart.dart';

import '../compiler/node_expression_compiler.dart';
import '../exception.dart';
import '../kernel/sparql_term_algebra.dart';
import '../kernel/xpath_regex.dart';
import '../model/shacl_ast.dart';
import '../vocab/sparql_expr_iris.dart';
import 'expression_kernel_contract.dart';

final Literal _kTrueLiteral = Literal.boolean(true);
final Literal _kFalseLiteral = Literal.boolean(false);
final Literal _kEmptyStringLiteral = Literal.string('');
final BigInt _kTwoPow32 = BigInt.from(0x100000000);
final ByteData _kDoubleBits = ByteData(8);
const String _kUpperHexDigits = '0123456789ABCDEF';
const String _kLowerHexDigits = '0123456789abcdef';

/// Schedules `O(1)`-stack evaluation of a compiled [SparqlFunctionNodeExpression]
/// on [host].
void pushEvaluateSparqlFunction(
  ValidationRunHost host,
  NodeExpressionRuntimeKernel kernel,
  SparqlFunctionNodeExpression expr, {
  required RdfTerm? focusNode,
  required ExpressionScope scope,
  required ExpressionActivationFrame activationFrame,
  required RdfSubject? enclosingShapeId,
  required void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete,
}) {
  final fnIriStr = expr.sparqlFunctionIri.value;
  switch (fnIriStr) {
    case SparqlExprIris.bound:
      kernel.pushEvaluateExpression(
        host,
        expr.arguments.single,
        focusNode: focusNode,
        scope: scope,
        activationFrame: activationFrame,
        enclosingShapeId: enclosingShapeId,
        onComplete: (out) {
          if (out.isFailure) {
            onComplete(out);
            return;
          }
          if (out.value.length > 1) {
            _failSparql(
              host,
              onComplete,
              expr.sparqlFunctionIri.iri,
              enclosingShapeId: enclosingShapeId,
              focusNode: focusNode,
              minCycleDepth: out.minCycleDepth,
              reason:
                  'sparql:bound argument produced ${out.value.length} nodes '
                  '(expected <= 1).',
            );
            return;
          }
          onComplete(
            EvalOutcome.ok(<RdfTerm>[
              out.value.isNotEmpty ? _kTrueLiteral : _kFalseLiteral,
            ], minCycleDepth: out.minCycleDepth),
          );
        },
      );

    case SparqlExprIris.coalesce:
      host.pushTask(
        _SparqlCoalesceTask(
          kernel: kernel,
          expr: expr,
          focusNode: focusNode,
          scope: scope,
          activationFrame: activationFrame,
          enclosingShapeId: enclosingShapeId,
          onComplete: onComplete,
        ),
      );

    case SparqlExprIris.if_:
      kernel.pushEvaluateExpression(
        host,
        expr.arguments[0],
        focusNode: focusNode,
        scope: scope,
        activationFrame: activationFrame,
        enclosingShapeId: enclosingShapeId,
        onComplete: (condOut) {
          if (condOut.isFailure) {
            onComplete(condOut);
            return;
          }
          if (condOut.value.length != 1) {
            _failSparql(
              host,
              onComplete,
              expr.sparqlFunctionIri.iri,
              enclosingShapeId: enclosingShapeId,
              focusNode: focusNode,
              minCycleDepth: condOut.minCycleDepth,
              reason:
                  'sparql:if condition produced ${condOut.value.length} nodes '
                  '(expected 1).',
            );
            return;
          }
          final ebv = effectiveBooleanValue(condOut.value.single);
          if (ebv == null) {
            _failSparql(
              host,
              onComplete,
              expr.sparqlFunctionIri.iri,
              enclosingShapeId: enclosingShapeId,
              focusNode: focusNode,
              minCycleDepth: condOut.minCycleDepth,
              reason: 'Invalid Effective Boolean Value in sparql:if condition.',
            );
            return;
          }
          final branch = ebv ? expr.arguments[1] : expr.arguments[2];
          kernel.pushEvaluateExpression(
            host,
            branch,
            focusNode: focusNode,
            scope: scope,
            activationFrame: activationFrame,
            enclosingShapeId: enclosingShapeId,
            onComplete: (branchOut) {
              final mergedDepth = min(
                condOut.minCycleDepth,
                branchOut.minCycleDepth,
              );
              if (branchOut.isFailure) {
                onComplete(
                  EvalOutcome.failure(
                    branchOut.failureTrace!,
                    minCycleDepth: mergedDepth,
                    reason: branchOut.failureReason,
                  ),
                );
                return;
              }
              if (branchOut.value.length != 1) {
                _failSparql(
                  host,
                  onComplete,
                  expr.sparqlFunctionIri.iri,
                  enclosingShapeId: enclosingShapeId,
                  focusNode: focusNode,
                  minCycleDepth: mergedDepth,
                  reason:
                      'Selected sparql:if branch produced '
                      '${branchOut.value.length} nodes (expected 1).',
                );
                return;
              }
              onComplete(
                EvalOutcome.ok(branchOut.value, minCycleDepth: mergedDepth),
              );
            },
          );
        },
      );

    case SparqlExprIris.logicalAnd:
      host.pushTask(
        _SparqlLogicalBinaryTask(
          kernel: kernel,
          expr: expr,
          isLogicalOr: false,
          focusNode: focusNode,
          scope: scope,
          activationFrame: activationFrame,
          enclosingShapeId: enclosingShapeId,
          onComplete: onComplete,
        ),
      );

    case SparqlExprIris.logicalOr:
      host.pushTask(
        _SparqlLogicalBinaryTask(
          kernel: kernel,
          expr: expr,
          isLogicalOr: true,
          focusNode: focusNode,
          scope: scope,
          activationFrame: activationFrame,
          enclosingShapeId: enclosingShapeId,
          onComplete: onComplete,
        ),
      );

    default:
      host.pushTask(
        _SparqlStrictScalarTask(
          kernel: kernel,
          expr: expr,
          focusNode: focusNode,
          scope: scope,
          activationFrame: activationFrame,
          enclosingShapeId: enclosingShapeId,
          onComplete: onComplete,
        ),
      );
  }
}

void _failSparql(
  ValidationRunHost host,
  void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete,
  Iri functionIri, {
  required RdfSubject? enclosingShapeId,
  required RdfTerm? focusNode,
  required int minCycleDepth,
  String? reason,
}) {
  final trace = host.buildCurrentFailureTrace((
    shape: enclosingShapeId,
    focusNode: focusNode,
    path: null,
    functionIri: functionIri,
    predicate: null,
  ));
  onComplete(
    EvalOutcome.failure(trace, minCycleDepth: minCycleDepth, reason: reason),
  );
}

/// Lazy left-to-right `sparql:coalesce ( e_1 ... e_k )` task propagating
/// `minCycleDepth` across skipped unbound, multi-node, and failing arguments.
final class _SparqlCoalesceTask implements RunTask {
  _SparqlCoalesceTask({
    required this.kernel,
    required this.expr,
    required this.focusNode,
    required this.scope,
    required this.activationFrame,
    required this.enclosingShapeId,
    required this.onComplete,
  });

  final NodeExpressionRuntimeKernel kernel;
  final SparqlFunctionNodeExpression expr;
  final RdfTerm? focusNode;
  final ExpressionScope scope;
  final ExpressionActivationFrame activationFrame;
  final RdfSubject? enclosingShapeId;
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  int _idx = 0;
  int _minCycleDepth = kNoCycleTaint;
  RdfTerm? _resolvedTerm;

  @override
  void step(ValidationRunHost host) {
    if (_resolvedTerm != null) {
      onComplete(
        EvalOutcome.ok(<RdfTerm>[
          _resolvedTerm!,
        ], minCycleDepth: _minCycleDepth),
      );
      return;
    }
    final args = expr.arguments;
    if (_idx >= args.length) {
      _failSparql(
        host,
        onComplete,
        expr.sparqlFunctionIri.iri,
        enclosingShapeId: enclosingShapeId,
        focusNode: focusNode,
        minCycleDepth: _minCycleDepth,
        reason: 'sparql:coalesce had no bound non-error argument.',
      );
      return;
    }
    final argExpr = args[_idx++];
    host.pushTask(this);
    kernel.pushEvaluateExpression(
      host,
      argExpr,
      focusNode: focusNode,
      scope: scope,
      activationFrame: activationFrame,
      enclosingShapeId: enclosingShapeId,
      onComplete: (out) {
        _minCycleDepth = min(_minCycleDepth, out.minCycleDepth);
        if (out.isSuccess && out.value.length == 1) {
          _resolvedTerm = out.value.single;
        }
      },
    );
  }
}

/// 3-valued SPARQL 1.2 §17.2 truth-table evaluator for `sparql:logical-and` and
/// `sparql:logical-or` (evaluating both operands and propagating
/// `minCycleDepth` from both).
final class _SparqlLogicalBinaryTask implements RunTask {
  _SparqlLogicalBinaryTask({
    required this.kernel,
    required this.expr,
    required this.isLogicalOr,
    required this.focusNode,
    required this.scope,
    required this.activationFrame,
    required this.enclosingShapeId,
    required this.onComplete,
  });

  final NodeExpressionRuntimeKernel kernel;
  final SparqlFunctionNodeExpression expr;
  final bool isLogicalOr;
  final RdfTerm? focusNode;
  final ExpressionScope scope;
  final ExpressionActivationFrame activationFrame;
  final RdfSubject? enclosingShapeId;
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  int _phase = 0; // 0: eval left, 1: eval right, 2: combine
  int _minCycleDepth = kNoCycleTaint;
  bool? _leftEbv;
  bool? _rightEbv;
  List<ShaclEvaluationFrame>? _firstFailureTrace;
  String? _firstFailureReason;

  bool? _extractOperandEbv(EvalOutcome<List<RdfTerm>> out) {
    _minCycleDepth = min(_minCycleDepth, out.minCycleDepth);
    if (out.isFailure) {
      _firstFailureTrace ??= out.failureTrace;
      _firstFailureReason ??= out.failureReason;
      return null;
    }
    if (out.value.length != 1) {
      return null;
    }
    return effectiveBooleanValue(out.value.single);
  }

  @override
  void step(ValidationRunHost host) {
    if (_phase == 0) {
      _phase = 1;
      host.pushTask(this);
      kernel.pushEvaluateExpression(
        host,
        expr.arguments[0],
        focusNode: focusNode,
        scope: scope,
        activationFrame: activationFrame,
        enclosingShapeId: enclosingShapeId,
        onComplete: (out) {
          _leftEbv = _extractOperandEbv(out);
        },
      );
      return;
    }
    if (_phase == 1) {
      _phase = 2;
      host.pushTask(this);
      kernel.pushEvaluateExpression(
        host,
        expr.arguments[1],
        focusNode: focusNode,
        scope: scope,
        activationFrame: activationFrame,
        enclosingShapeId: enclosingShapeId,
        onComplete: (out) {
          _rightEbv = _extractOperandEbv(out);
        },
      );
      return;
    }

    final a = _leftEbv;
    final b = _rightEbv;
    if (isLogicalOr) {
      if (a == true || b == true) {
        onComplete(
          EvalOutcome.ok(<RdfTerm>[
            _kTrueLiteral,
          ], minCycleDepth: _minCycleDepth),
        );
        return;
      }
      if (a == false && b == false) {
        onComplete(
          EvalOutcome.ok(<RdfTerm>[
            _kFalseLiteral,
          ], minCycleDepth: _minCycleDepth),
        );
        return;
      }
    } else {
      if (a == false || b == false) {
        onComplete(
          EvalOutcome.ok(<RdfTerm>[
            _kFalseLiteral,
          ], minCycleDepth: _minCycleDepth),
        );
        return;
      }
      if (a == true && b == true) {
        onComplete(
          EvalOutcome.ok(<RdfTerm>[
            _kTrueLiteral,
          ], minCycleDepth: _minCycleDepth),
        );
        return;
      }
    }

    if (_firstFailureTrace != null) {
      onComplete(
        EvalOutcome.failure(
          _firstFailureTrace!,
          minCycleDepth: _minCycleDepth,
          reason: _firstFailureReason,
        ),
      );
      return;
    }
    _failSparql(
      host,
      onComplete,
      expr.sparqlFunctionIri.iri,
      enclosingShapeId: enclosingShapeId,
      focusNode: focusNode,
      minCycleDepth: _minCycleDepth,
      reason:
          'SPARQL boolean operator ${expr.sparqlFunctionIri.value} encountered '
          'unbound or non-EBV operand.',
    );
  }
}

/// Evaluates all arguments of any of the `72` strict scalar `sparql:*`
/// functions (enforcing `SparqlError` precedence over `Unbound`) before
/// applying the scalar operator.
final class _SparqlStrictScalarTask implements RunTask {
  _SparqlStrictScalarTask({
    required this.kernel,
    required this.expr,
    required this.focusNode,
    required this.scope,
    required this.activationFrame,
    required this.enclosingShapeId,
    required this.onComplete,
  });

  final NodeExpressionRuntimeKernel kernel;
  final SparqlFunctionNodeExpression expr;
  final RdfTerm? focusNode;
  final ExpressionScope scope;
  final ExpressionActivationFrame activationFrame;
  final RdfSubject? enclosingShapeId;
  final void Function(EvalOutcome<List<RdfTerm>> outcome) onComplete;

  int _argIdx = 0;
  int _minCycleDepth = kNoCycleTaint;
  bool _anyUnbound = false;
  List<ShaclEvaluationFrame>? _firstErrorTrace;
  String? _firstErrorReason;
  final List<RdfTerm> _boundArgs = <RdfTerm>[];

  @override
  void step(ValidationRunHost host) {
    final args = expr.arguments;
    if (_argIdx < args.length) {
      final argExpr = args[_argIdx++];
      host.pushTask(this);
      kernel.pushEvaluateExpression(
        host,
        argExpr,
        focusNode: focusNode,
        scope: scope,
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
            _firstErrorTrace ??= host.buildCurrentFailureTrace((
              shape: enclosingShapeId,
              focusNode: focusNode,
              path: null,
              functionIri: expr.sparqlFunctionIri.iri,
              predicate: null,
            ));
            _firstErrorReason ??=
                'Argument to ${expr.sparqlFunctionIri.value} produced '
                '${out.value.length} nodes (expected <= 1).';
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

    final resultTerm = _evaluateStrictSparqlScalar(
      host,
      expr,
      _boundArgs,
      activationFrame,
    );
    if (resultTerm == null) {
      _failSparql(
        host,
        onComplete,
        expr.sparqlFunctionIri.iri,
        enclosingShapeId: enclosingShapeId,
        focusNode: focusNode,
        minCycleDepth: _minCycleDepth,
        reason: 'SPARQL type/domain error in ${expr.sparqlFunctionIri.value}.',
      );
      return;
    }
    onComplete(
      EvalOutcome.ok(<RdfTerm>[resultTerm], minCycleDepth: _minCycleDepth),
    );
  }
}

// ============================================================================
// Synchronous Strict Scalar Dispatcher (`72` `sparql:*` Functions)
// ============================================================================

RdfTerm? _evaluateStrictSparqlScalar(
  ValidationRunHost host,
  SparqlFunctionNodeExpression expr,
  List<RdfTerm> args,
  ExpressionActivationFrame activationFrame,
) {
  switch (expr.sparqlFunctionIri.value) {
    // ------------------------------------------------------------------------
    // 1. Numeric & Algebraic (`11`)
    // ------------------------------------------------------------------------
    case SparqlExprIris.plus:
      return sparqlNumericAdd(args[0], args[1]);
    case SparqlExprIris.subtract:
      return sparqlNumericSubtract(args[0], args[1]);
    case SparqlExprIris.multiply:
      return sparqlNumericMultiply(args[0], args[1]);
    case SparqlExprIris.divide:
      return sparqlNumericDivide(args[0], args[1]);
    case SparqlExprIris.unaryMinus:
      return sparqlNumericUnaryMinus(args[0]);
    case SparqlExprIris.unaryPlus:
      return sparqlNumericUnaryPlus(args[0]);
    case SparqlExprIris.abs:
      return sparqlNumericAbs(args[0]);
    case SparqlExprIris.round:
      return sparqlNumericRound(args[0]);
    case SparqlExprIris.ceil:
      return sparqlNumericCeil(args[0]);
    case SparqlExprIris.floor:
      return sparqlNumericFloor(args[0]);
    case SparqlExprIris.rand:
      return Literal.double(host.effectiveRandom.nextDouble());

    // ------------------------------------------------------------------------
    // 2. Relational, Equality, & Logical (`9`)
    // ------------------------------------------------------------------------
    case SparqlExprIris.logicalNot:
      final ebv = effectiveBooleanValue(args[0]);
      return ebv == null ? null : (ebv ? _kFalseLiteral : _kTrueLiteral);
    case SparqlExprIris.equals:
      final eq = sparqlEquals(args[0], args[1]);
      return eq == null ? null : (eq ? _kTrueLiteral : _kFalseLiteral);
    case SparqlExprIris.notEquals:
      final eq = sparqlEquals(args[0], args[1]);
      return eq == null ? null : (!eq ? _kTrueLiteral : _kFalseLiteral);
    case SparqlExprIris.lessThan:
      return _evalRelational(args[0], args[1], SparqlOrderOp.lt);
    case SparqlExprIris.lessThanOrEqual:
      return _evalRelational(args[0], args[1], SparqlOrderOp.lte);
    case SparqlExprIris.greaterThan:
      return _evalRelational(args[0], args[1], SparqlOrderOp.gt);
    case SparqlExprIris.greaterThanOrEqual:
      return _evalRelational(args[0], args[1], SparqlOrderOp.gte);
    case SparqlExprIris.sameTerm:
      return args[0] == args[1] ? _kTrueLiteral : _kFalseLiteral;
    case SparqlExprIris.sameValue:
      final eq = sparqlSameValue(args[0], args[1]);
      return eq == null ? null : (eq ? _kTrueLiteral : _kFalseLiteral);

    // ------------------------------------------------------------------------
    // 3. RDF Term Predicates, Accessors, Constructors, & Triple Terms (`24`)
    // ------------------------------------------------------------------------
    case SparqlExprIris.isIri:
    case SparqlExprIris.isUri:
      return args[0] is IriTerm ? _kTrueLiteral : _kFalseLiteral;
    case SparqlExprIris.isBlank:
      return args[0] is BlankNode ? _kTrueLiteral : _kFalseLiteral;
    case SparqlExprIris.isLiteral:
      return args[0] is Literal ? _kTrueLiteral : _kFalseLiteral;
    case SparqlExprIris.isNumeric:
      return decodeSparqlNumeric(args[0]) != null
          ? _kTrueLiteral
          : _kFalseLiteral;
    case SparqlExprIris.isTriple:
      return args[0] is TripleTerm ? _kTrueLiteral : _kFalseLiteral;

    case SparqlExprIris.str:
      final strVal = sparqlStringValue(args[0]);
      if (strVal == null) {
        return null;
      }
      host.chargeSteps(1 + (strVal.length ~/ 64));
      return Literal.string(strVal);

    case SparqlExprIris.lang:
      final x = args[0];
      if (x is! Literal) {
        return null;
      }
      return x.language != null
          ? Literal.string(x.language!.value)
          : _kEmptyStringLiteral;

    case SparqlExprIris.langdir:
      final x = args[0];
      if (x is! Literal) {
        return null;
      }
      return x.baseDirection != null
          ? Literal.string(x.baseDirection!.value)
          : _kEmptyStringLiteral;

    case SparqlExprIris.hasLang:
      final x = args[0];
      return (x is Literal && x.language != null)
          ? _kTrueLiteral
          : _kFalseLiteral;

    case SparqlExprIris.hasLangdir:
      final x = args[0];
      return (x is Literal && x.baseDirection != null)
          ? _kTrueLiteral
          : _kFalseLiteral;

    case SparqlExprIris.datatype:
      final x = args[0];
      return x is Literal ? x.datatype : null;

    case SparqlExprIris.iri:
    case SparqlExprIris.uri:
      final x = args[0];
      if (x is IriTerm) {
        return x;
      }
      final lex = _extractSimpleString(x);
      if (lex == null) {
        return null;
      }
      host.chargeSteps(1 + (lex.length ~/ 64));
      return switch (IriReference.tryParse(lex)) {
        null => null,
        final Iri iri => IriTerm(iri),
        final RelativeIriReference rel =>
          host.baseIri != null ? IriTerm(host.baseIri!.resolve(rel)) : null,
      };

    case SparqlExprIris.bnode:
      if (args.isEmpty) {
        return BlankNode();
      }
      final label = _extractSimpleString(args[0]);
      if (label == null) {
        return null;
      }
      host.chargeSteps(1 + (label.length ~/ 64));
      return activationFrame.bnodeForLabel(label);

    case SparqlExprIris.strdt:
      final lex = _extractSimpleString(args[0]);
      final dt = args[1];
      if (lex == null ||
          dt is! IriTerm ||
          dt == Rdf.langString ||
          dt == Rdf.dirLangString ||
          findUnpairedSurrogateOffset(lex) >= 0) {
        return null;
      }
      return Literal.typed(lex, dt);

    case SparqlExprIris.strlang:
      final lex = _extractSimpleString(args[0]);
      final langStr = _extractSimpleString(args[1]);
      if (lex == null ||
          langStr == null ||
          findUnpairedSurrogateOffset(lex) >= 0) {
        return null;
      }
      final tag = LanguageTag.tryParse(langStr);
      return tag == null ? null : Literal.lang(lex, tag);

    case SparqlExprIris.strlangdir:
      final lex = _extractSimpleString(args[0]);
      final langStr = _extractSimpleString(args[1]);
      final dirStr = _extractSimpleString(args[2]);
      if (lex == null ||
          langStr == null ||
          dirStr == null ||
          findUnpairedSurrogateOffset(lex) >= 0) {
        return null;
      }
      final tag = LanguageTag.tryParse(langStr);
      final dir = BaseDirection.tryParse(dirStr);
      return (tag == null || dir == null) ? null : Literal.lang(lex, tag, dir);

    case SparqlExprIris.uuid:
      return IriTerm.parse('urn:uuid:${_generateUuidV4(host)}');

    case SparqlExprIris.struuid:
      return Literal.string(_generateUuidV4(host));

    case SparqlExprIris.triple:
      final s = args[0];
      final p = args[1];
      final o = args[2];
      if (s is! RdfSubject || p is! IriTerm) {
        return null;
      }
      return TripleTerm.from(s, p, o);

    case SparqlExprIris.subject:
      final t = args[0];
      return t is TripleTerm ? t.subject : null;

    case SparqlExprIris.predicate:
      final t = args[0];
      return t is TripleTerm ? t.predicate : null;

    case SparqlExprIris.object:
      final t = args[0];
      return t is TripleTerm ? t.object : null;

    // ------------------------------------------------------------------------
    // 4. String & Regex Functions (`14`)
    // ------------------------------------------------------------------------
    case SparqlExprIris.strlen:
      final lit = _asSparqlStringLiteral(args[0]);
      if (lit == null) {
        return null;
      }
      final lex = lit.lexicalForm;
      host.chargeSteps(1 + (lex.length ~/ 64));
      return Literal.integer(countUnicodeCodePoints(lex));

    case SparqlExprIris.substr:
      return _evalSubstr(host, args);

    case SparqlExprIris.ucase:
      final lit = _asSparqlStringLiteral(args[0]);
      if (lit == null) {
        return null;
      }
      final lex = lit.lexicalForm;
      if (lex.isNotEmpty) {
        host.chargeSteps(lex.length);
      }
      final upper = lex.toUpperCase();
      if (upper.length > lex.length) {
        host.chargeSteps(upper.length - lex.length);
      }
      return _rebuildCompatibleStringLiteral(lit, upper);

    case SparqlExprIris.lcase:
      final lit = _asSparqlStringLiteral(args[0]);
      if (lit == null) {
        return null;
      }
      final lex = lit.lexicalForm;
      if (lex.isNotEmpty) {
        host.chargeSteps(lex.length);
      }
      final lower = lex.toLowerCase();
      if (lower.length > lex.length) {
        host.chargeSteps(lower.length - lex.length);
      }
      return _rebuildCompatibleStringLiteral(lit, lower);

    case SparqlExprIris.strstarts:
      final pair = _compatibleStringPair(args[0], args[1]);
      if (pair == null) {
        return null;
      }
      final s1 = pair.$1.lexicalForm;
      final s2 = pair.$2.lexicalForm;
      host.chargeSteps(1 + ((s1.length + s2.length) ~/ 64));
      return s1.startsWith(s2) ? _kTrueLiteral : _kFalseLiteral;

    case SparqlExprIris.strends:
      final pair = _compatibleStringPair(args[0], args[1]);
      if (pair == null) {
        return null;
      }
      final s1 = pair.$1.lexicalForm;
      final s2 = pair.$2.lexicalForm;
      host.chargeSteps(1 + ((s1.length + s2.length) ~/ 64));
      return s1.endsWith(s2) ? _kTrueLiteral : _kFalseLiteral;

    case SparqlExprIris.contains:
      final pair = _compatibleStringPair(args[0], args[1]);
      if (pair == null) {
        return null;
      }
      final s1 = pair.$1.lexicalForm;
      final s2 = pair.$2.lexicalForm;
      host.chargeSteps(1 + ((s1.length + s2.length) ~/ 64));
      return s1.contains(s2) ? _kTrueLiteral : _kFalseLiteral;

    case SparqlExprIris.strbefore:
      final pair = _compatibleStringPair(args[0], args[1]);
      if (pair == null) {
        return null;
      }
      final arg1 = pair.$1;
      final s1 = arg1.lexicalForm;
      final s2 = pair.$2.lexicalForm;
      if (s2.isEmpty) {
        return _rebuildCompatibleStringLiteral(arg1, '');
      }
      host.chargeSteps(1 + ((s1.length + s2.length) ~/ 64));
      final idx = s1.indexOf(s2);
      if (idx < 0) {
        return _kEmptyStringLiteral;
      }
      if (idx > 0) {
        host.chargeSteps(idx);
      }
      return _rebuildCompatibleStringLiteral(arg1, s1.substring(0, idx));

    case SparqlExprIris.strafter:
      final pair = _compatibleStringPair(args[0], args[1]);
      if (pair == null) {
        return null;
      }
      final arg1 = pair.$1;
      final s1 = arg1.lexicalForm;
      final s2 = pair.$2.lexicalForm;
      if (s2.isEmpty) {
        if (s1.isNotEmpty) {
          host.chargeSteps(s1.length);
        }
        return arg1;
      }
      host.chargeSteps(1 + ((s1.length + s2.length) ~/ 64));
      final idx = s1.indexOf(s2);
      if (idx < 0) {
        return _kEmptyStringLiteral;
      }
      final afterStart = idx + s2.length;
      final outLen = s1.length - afterStart;
      if (outLen > 0) {
        host.chargeSteps(outLen);
      }
      return _rebuildCompatibleStringLiteral(arg1, s1.substring(afterStart));

    case SparqlExprIris.concat:
      return _evalConcat(host, args);

    case SparqlExprIris.langMatches:
      final tag = _extractSimpleString(args[0]);
      final range = _extractSimpleString(args[1]);
      if (tag == null || range == null) {
        return null;
      }
      host.chargeSteps(1 + ((tag.length + range.length) ~/ 64));
      return matchesLanguageRange(tag, range) ? _kTrueLiteral : _kFalseLiteral;

    case SparqlExprIris.encodeForUri:
      final lit = _asSparqlStringLiteral(args[0]);
      if (lit == null) {
        return null;
      }
      return _evalEncodeForUri(host, lit.lexicalForm);

    case SparqlExprIris.regex:
      return _evalRegex(host, expr, args);

    case SparqlExprIris.replace:
      return _evalReplace(host, expr, args);

    // ------------------------------------------------------------------------
    // 5. Date/Time Functions (`9`)
    // ------------------------------------------------------------------------
    case SparqlExprIris.now:
      return host.effectiveNowLiteral;

    case SparqlExprIris.year:
      final ymd = _decodeYearMonthDay(args[0]);
      return ymd == null ? null : Literal.integer(ymd.$1);

    case SparqlExprIris.month:
      final ymd = _decodeYearMonthDay(args[0]);
      return ymd == null ? null : Literal.integer(ymd.$2);

    case SparqlExprIris.day:
      final ymd = _decodeYearMonthDay(args[0]);
      return ymd == null ? null : Literal.integer(ymd.$3);

    case SparqlExprIris.hours:
      final dt = _decodeDateTimeOnly(args[0]);
      return dt == null ? null : Literal.integer(dt.hour);

    case SparqlExprIris.minutes:
      final dt = _decodeDateTimeOnly(args[0]);
      return dt == null ? null : Literal.integer(dt.minute);

    case SparqlExprIris.seconds:
      final dt = _decodeDateTimeOnly(args[0]);
      return dt == null ? null : Literal.decimal(dt.second);

    case SparqlExprIris.timezone:
      final dt = _decodeDateTimeOnly(args[0]);
      final tzMin = dt?.timezoneOffsetMinutes;
      if (tzMin == null) {
        return null;
      }
      return Literal.fromXsd(
        XsdDuration(seconds: XsdDecimal.fromInt(tzMin * 60)),
        XsdDatatypes.dayTimeDuration,
      );

    case SparqlExprIris.tz:
      final dt = _decodeDateTimeOnly(args[0]);
      if (dt == null) {
        return null;
      }
      if (dt.timezoneOffsetMinutes == null) {
        return _kEmptyStringLiteral;
      }
      final rawLex = (args[0] as Literal).lexicalForm.trim();
      if (rawLex.endsWith('Z') || rawLex.endsWith('z')) {
        return Literal.string(rawLex.substring(rawLex.length - 1));
      }
      if (rawLex.length >= 6) {
        return Literal.string(rawLex.substring(rawLex.length - 6));
      }
      return _kEmptyStringLiteral;

    // ------------------------------------------------------------------------
    // 6. Cryptographic Hash Functions (`5`)
    // ------------------------------------------------------------------------
    case SparqlExprIris.md5:
      return _evalCryptoHash(host, args[0], md5);
    case SparqlExprIris.sha1:
      return _evalCryptoHash(host, args[0], sha1);
    case SparqlExprIris.sha256:
      return _evalCryptoHash(host, args[0], sha256);
    case SparqlExprIris.sha384:
      return _evalCryptoHash(host, args[0], sha384);
    case SparqlExprIris.sha512:
      return _evalCryptoHash(host, args[0], sha512);

    default:
      return null;
  }
}

// ============================================================================
// Helper Functions
// ============================================================================

Literal? _evalRelational(RdfTerm left, RdfTerm right, SparqlOrderOp op) {
  final cmp = compareSparqlTerms(left, right);
  if (cmp == SparqlCompareOutcome.incomparable) {
    return null;
  }
  if (cmp == SparqlCompareOutcome.unorderedNaN) {
    return _kFalseLiteral;
  }
  return satisfiesSparqlOrder(cmp, op) ? _kTrueLiteral : _kFalseLiteral;
}

/// Returns `term.lexicalForm` iff [term] is a simple `xsd:string` literal
/// (`language == null`, `datatype == xsd:string`, and valid XML `Char*`).
String? _extractSimpleString(RdfTerm term) {
  if (term is Literal &&
      term.language == null &&
      term.datatype.value == XsdIris.string &&
      XsdDatatypes.string.isValidLexical(term.lexicalForm)) {
    return term.lexicalForm;
  }
  return null;
}

/// Returns [term] as a [Literal] iff [term] is a SPARQL `string literal`
/// (`xsd:string`, `rdf:langString`, or `rdf:dirLangString`).
Literal? _asSparqlStringLiteral(RdfTerm term) {
  if (term is! Literal) {
    return null;
  }
  if (term.language != null) {
    return findUnpairedSurrogateOffset(term.lexicalForm) < 0 ? term : null;
  }
  if (term.datatype.value == XsdIris.string &&
      XsdDatatypes.string.isValidLexical(term.lexicalForm)) {
    return term;
  }
  return null;
}

Literal _rebuildCompatibleStringLiteral(Literal source, String newLexicalForm) {
  if (source.language != null) {
    return Literal.lang(newLexicalForm, source.language!, source.baseDirection);
  }
  return Literal.string(newLexicalForm);
}

/// Enforces W3C SPARQL 1.2 §17.4.3.1.1 argument compatibility between [a] and
/// [b].
(Literal, Literal)? _compatibleStringPair(RdfTerm a, RdfTerm b) {
  final arg1 = _asSparqlStringLiteral(a);
  final arg2 = _asSparqlStringLiteral(b);
  if (arg1 == null || arg2 == null) {
    return null;
  }
  if (arg2.language == null) {
    return (arg1, arg2);
  }
  if (arg1.language != arg2.language) {
    return null;
  }
  if (arg2.baseDirection != null && arg1.baseDirection != arg2.baseDirection) {
    return null;
  }
  return (arg1, arg2);
}

Literal? _evalConcat(ValidationRunHost host, List<RdfTerm> args) {
  if (args.isEmpty) {
    return _kEmptyStringLiteral;
  }
  final literals = <Literal>[];
  for (final a in args) {
    final lit = _asSparqlStringLiteral(a);
    if (lit == null) {
      return null;
    }
    literals.add(lit);
  }

  final first = literals.first;
  var preserveLangAndDir = first.language != null;
  if (preserveLangAndDir) {
    for (var i = 1; i < literals.length; i++) {
      final cur = literals[i];
      if (cur.language != first.language ||
          cur.baseDirection != first.baseDirection) {
        preserveLangAndDir = false;
        break;
      }
    }
  }

  final buf = StringBuffer();
  for (final lit in literals) {
    final lex = lit.lexicalForm;
    if (lex.isNotEmpty) {
      host.chargeSteps(lex.length);
      buf.write(lex);
    }
  }
  final joined = buf.toString();
  return preserveLangAndDir
      ? Literal.lang(joined, first.language!, first.baseDirection)
      : Literal.string(joined);
}

// ----------------------------------------------------------------------------
// XPath 3.1 §5.4.3 `fn:substring` (`sparql:substr`)
// ----------------------------------------------------------------------------

sealed class _RoundedSubstrBound {
  const _RoundedSubstrBound();
}

final class _SubstrNaN extends _RoundedSubstrBound {
  const _SubstrNaN();
}

final class _SubstrNegInf extends _RoundedSubstrBound {
  const _SubstrNegInf();
}

final class _SubstrPosInf extends _RoundedSubstrBound {
  const _SubstrPosInf();
}

final class _SubstrFinite extends _RoundedSubstrBound {
  const _SubstrFinite(this.value);
  final BigInt value;
}

_RoundedSubstrBound? _roundSubstrNumeric(RdfTerm term) {
  final numVal = decodeSparqlNumeric(term);
  if (numVal == null) {
    return null;
  }
  switch (numVal) {
    case SparqlIntegerValue(:final value):
      return _SubstrFinite(value);
    case SparqlDecimalValue(:final value):
      final r = roundXsdDecimal(value);
      return r == null ? null : _SubstrFinite(r.unscaledValue);
    case SparqlFloatValue(:final value):
    case SparqlDoubleValue(:final value):
      if (value.isNaN) {
        return const _SubstrNaN();
      }
      if (value.isInfinite) {
        return value.isNegative ? const _SubstrNegInf() : const _SubstrPosInf();
      }
      final r = xpathRoundDouble(value);
      return _SubstrFinite(_exactIntegerDoubleToBigInt(r));
  }
}

BigInt _exactIntegerDoubleToBigInt(double r) {
  if (r == 0.0) {
    return BigInt.zero;
  }
  final absVal = r.abs();
  if (absVal <= 9007199254740991.0) {
    return BigInt.from(r);
  }
  _kDoubleBits.setFloat64(0, absVal, Endian.big);
  final hi = _kDoubleBits.getUint32(0, Endian.big);
  final lo = _kDoubleBits.getUint32(4, Endian.big);
  final exp = ((hi ~/ 0x100000) & 0x7FF) - 1023;
  final sig53 =
      BigInt.from((hi & 0xFFFFF) | 0x100000) * _kTwoPow32 + BigInt.from(lo);
  final mag = sig53 << (exp - 52);
  return r.isNegative ? -mag : mag;
}

Literal? _evalSubstr(ValidationRunHost host, List<RdfTerm> args) {
  final srcLit = _asSparqlStringLiteral(args[0]);
  final rStart = _roundSubstrNumeric(args[1]);
  if (srcLit == null || rStart == null) {
    return null;
  }
  _RoundedSubstrBound? rLen;
  if (args.length == 3) {
    rLen = _roundSubstrNumeric(args[2]);
    if (rLen == null) {
      return null;
    }
  }

  final lex = srcLit.lexicalForm;
  host.chargeSteps(1 + (lex.length ~/ 64));
  final cpCount = countUnicodeCodePoints(lex);
  if (cpCount == 0) {
    return _rebuildCompatibleStringLiteral(srcLit, '');
  }

  final cpCountBig = BigInt.from(cpCount);
  final int startCp; // 1-based inclusive
  final int endCp; // 1-based exclusive (`<= cpCount + 1`)

  if (rLen == null) {
    // 2-argument `substr(source, startingLoc)`.
    switch (rStart) {
      case _SubstrNaN() || _SubstrPosInf():
        return _rebuildCompatibleStringLiteral(srcLit, '');
      case _SubstrNegInf():
        startCp = 1;
        endCp = cpCount + 1;
      case _SubstrFinite(:final value):
        if (value > cpCountBig) {
          return _rebuildCompatibleStringLiteral(srcLit, '');
        }
        startCp = value <= BigInt.one ? 1 : value.toInt();
        endCp = cpCount + 1;
    }
  } else {
    // 3-argument `substr(source, startingLoc, length)`.
    switch ((rStart, rLen)) {
      case (_SubstrNaN(), _) ||
          (_, _SubstrNaN()) ||
          (_SubstrPosInf(), _) ||
          (_, _SubstrNegInf()) ||
          (_SubstrNegInf(), _):
        return _rebuildCompatibleStringLiteral(srcLit, '');
      case (_SubstrFinite(value: final s), _SubstrPosInf()):
        if (s > cpCountBig) {
          return _rebuildCompatibleStringLiteral(srcLit, '');
        }
        startCp = s <= BigInt.one ? 1 : s.toInt();
        endCp = cpCount + 1;
      case (_SubstrFinite(value: final s), _SubstrFinite(value: final l)):
        final endBig = s + l;
        if (endBig <= BigInt.one || s > cpCountBig || endBig <= s) {
          return _rebuildCompatibleStringLiteral(srcLit, '');
        }
        startCp = s <= BigInt.one ? 1 : s.toInt();
        final maxEndBig = BigInt.from(cpCount + 1);
        endCp = endBig >= maxEndBig ? (cpCount + 1) : endBig.toInt();
        if (endCp <= startCp) {
          return _rebuildCompatibleStringLiteral(srcLit, '');
        }
    }
  }

  final zeroStart = startCp - 1;
  final zeroEnd = endCp - 1;
  var cpIdx = 0;
  var uIdx = 0;
  var uStart = 0;
  var uEnd = lex.length;
  while (uIdx < lex.length) {
    if (cpIdx == zeroStart) {
      uStart = uIdx;
    }
    if (cpIdx == zeroEnd) {
      uEnd = uIdx;
      break;
    }
    final cu = lex.codeUnitAt(uIdx);
    if (cu >= 0xD800 && cu <= 0xDBFF && uIdx + 1 < lex.length) {
      final next = lex.codeUnitAt(uIdx + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        uIdx += 2;
        cpIdx++;
        continue;
      }
    }
    uIdx++;
    cpIdx++;
  }
  if (cpIdx == zeroEnd) {
    uEnd = uIdx;
  }

  final sliceLen = uEnd - uStart;
  if (sliceLen > 0) {
    host.chargeSteps(sliceLen);
  }
  return _rebuildCompatibleStringLiteral(srcLit, lex.substring(uStart, uEnd));
}

// ----------------------------------------------------------------------------
// `sparql:encode-for-uri`, `sparql:regex`, `sparql:replace`
// ----------------------------------------------------------------------------

bool _isUnreservedUriAscii(int cp) =>
    (cp >= 0x41 && cp <= 0x5A) || // A-Z
    (cp >= 0x61 && cp <= 0x7A) || // a-z
    (cp >= 0x30 && cp <= 0x39) || // 0-9
    cp == 0x2D || // '-'
    cp == 0x2E || // '.'
    cp == 0x5F || // '_'
    cp == 0x7E; // '~'

void _writeUpperPercentByte(StringBuffer buf, int byte) {
  buf
    ..writeCharCode(0x25 /* '%' */)
    ..writeCharCode(_kUpperHexDigits.codeUnitAt((byte >> 4) & 0x0F))
    ..writeCharCode(_kUpperHexDigits.codeUnitAt(byte & 0x0F));
}

Literal? _evalEncodeForUri(ValidationRunHost host, String lex) {
  if (findUnpairedSurrogateOffset(lex) >= 0) {
    return null;
  }
  if (lex.isEmpty) {
    return _kEmptyStringLiteral;
  }
  final buf = StringBuffer();
  var i = 0;
  final len = lex.length;
  while (i < len) {
    var cp = lex.codeUnitAt(i);
    if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < len) {
      final low = lex.codeUnitAt(i + 1);
      cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
      i += 2;
    } else {
      i++;
    }
    if (_isUnreservedUriAscii(cp)) {
      host.chargeSteps(1);
      buf.writeCharCode(cp);
    } else if (cp <= 0x7F) {
      host.chargeSteps(3);
      _writeUpperPercentByte(buf, cp);
    } else if (cp <= 0x7FF) {
      host.chargeSteps(6);
      _writeUpperPercentByte(buf, 0xC0 | (cp >> 6));
      _writeUpperPercentByte(buf, 0x80 | (cp & 0x3F));
    } else if (cp <= 0xFFFF) {
      host.chargeSteps(9);
      _writeUpperPercentByte(buf, 0xE0 | (cp >> 12));
      _writeUpperPercentByte(buf, 0x80 | ((cp >> 6) & 0x3F));
      _writeUpperPercentByte(buf, 0x80 | (cp & 0x3F));
    } else {
      host.chargeSteps(12);
      _writeUpperPercentByte(buf, 0xF0 | (cp >> 18));
      _writeUpperPercentByte(buf, 0x80 | ((cp >> 12) & 0x3F));
      _writeUpperPercentByte(buf, 0x80 | ((cp >> 6) & 0x3F));
      _writeUpperPercentByte(buf, 0x80 | (cp & 0x3F));
    }
  }
  return Literal.string(buf.toString());
}

Literal? _evalRegex(
  ValidationRunHost host,
  SparqlFunctionNodeExpression expr,
  List<RdfTerm> args,
) {
  final textLit = _asSparqlStringLiteral(args[0]);
  final patternStr = _extractSimpleString(args[1]);
  String? flagsStr = '';
  if (args.length == 3) {
    flagsStr = _extractSimpleString(args[2]);
  }
  if (textLit == null ||
      patternStr == null ||
      flagsStr == null ||
      findUnpairedSurrogateOffset(flagsStr) >= 0) {
    return null;
  }

  final isConstPatternAndFlags =
      expr.arguments[1] is LiteralNodeExpression &&
      (expr.arguments.length == 2 ||
          expr.arguments[2] is LiteralNodeExpression);

  CompiledXPathRegex? compiled;
  if (isConstPatternAndFlags) {
    compiled = expr.cachedRegexOrReplacer as CompiledXPathRegex?;
    if (compiled == null) {
      try {
        compiled = CompiledXPathRegex.compile(
          patternStr,
          flags: flagsStr,
          quotas: host.quotas,
        );
      } on ShaclIllFormedShapesGraphException {
        return null;
      }
      host.chargeSteps(compiled.estimatedStateCount);
      expr.cachedRegexOrReplacer = compiled;
    }
  } else {
    final cacheKey = (true, patternStr, flagsStr);
    compiled = host.lookupRegexCache<CompiledXPathRegex>(cacheKey);
    if (compiled == null) {
      try {
        compiled = CompiledXPathRegex.compile(
          patternStr,
          flags: flagsStr,
          quotas: host.quotas,
        );
      } on ShaclIllFormedShapesGraphException {
        return null;
      }
      host.storeRegexCache(
        cacheKey,
        compiled,
        estimatedStates: compiled.estimatedStateCount,
      );
    }
  }

  final matched = compiled.hasMatch(
    textLit.lexicalForm,
    quotas: host.quotas,
    chargeSteps: host.chargeSteps,
  );
  return matched ? _kTrueLiteral : _kFalseLiteral;
}

Literal? _evalReplace(
  ValidationRunHost host,
  SparqlFunctionNodeExpression expr,
  List<RdfTerm> args,
) {
  final argLit = _asSparqlStringLiteral(args[0]);
  final patternStr = _extractSimpleString(args[1]);
  final replacementStr = _extractSimpleString(args[2]);
  String? flagsStr = '';
  if (args.length == 4) {
    flagsStr = _extractSimpleString(args[3]);
  }
  if (argLit == null ||
      patternStr == null ||
      replacementStr == null ||
      flagsStr == null) {
    return null;
  }

  final isConstPatternAndFlags =
      expr.arguments[1] is LiteralNodeExpression &&
      (expr.arguments.length == 3 ||
          expr.arguments[3] is LiteralNodeExpression);
  final cacheKey = (false, patternStr, flagsStr);
  final cached = isConstPatternAndFlags
      ? expr.cachedRegexOrReplacer as CompiledXPathReplacer?
      : host.lookupRegexCache<CompiledXPathReplacer>(cacheKey);

  final outcome = evaluateXPathReplace(
    argLit.lexicalForm,
    patternStr,
    replacementStr,
    flags: flagsStr,
    quotas: host.quotas,
    chargeSteps: host.chargeSteps,
    cachedReplacer: cached,
    onCompiledReplacer: (rep) {
      if (isConstPatternAndFlags) {
        host.chargeSteps(rep.estimatedStateCount);
        expr.cachedRegexOrReplacer = rep;
      } else {
        host.storeRegexCache(
          cacheKey,
          rep,
          estimatedStates: rep.estimatedStateCount,
        );
      }
    },
  );
  if (!outcome.isSuccess) {
    return null;
  }
  return _rebuildCompatibleStringLiteral(argLit, outcome.value!);
}

// ----------------------------------------------------------------------------
// Date/Time, UUID v4, and Cryptographic Hash Helpers
// ----------------------------------------------------------------------------

(int, int, int)? _decodeYearMonthDay(RdfTerm term) {
  if (term is! Literal || term.language != null) {
    return null;
  }
  final dtIri = term.datatype.value;
  final lex = term.lexicalForm;
  if (dtIri == XsdIris.dateTime) {
    final v = XsdDatatypes.dateTime.tryDecode(lex);
    return v == null ? null : (v.year, v.month, v.day);
  }
  if (dtIri == XsdIris.dateTimeStamp) {
    final v = XsdDatatypes.dateTimeStamp.tryDecode(lex);
    return v == null ? null : (v.year, v.month, v.day);
  }
  if (dtIri == XsdIris.date) {
    final v = XsdDatatypes.date.tryDecode(lex);
    return v == null ? null : (v.year, v.month, v.day);
  }
  return null;
}

XsdDateTime? _decodeDateTimeOnly(RdfTerm term) {
  if (term is! Literal || term.language != null) {
    return null;
  }
  final dtIri = term.datatype.value;
  final lex = term.lexicalForm;
  if (dtIri == XsdIris.dateTime) {
    return XsdDatatypes.dateTime.tryDecode(lex);
  }
  if (dtIri == XsdIris.dateTimeStamp) {
    return XsdDatatypes.dateTimeStamp.tryDecode(lex);
  }
  return null;
}

String _generateUuidV4(ValidationRunHost host) {
  final rng = host.effectiveRandom;
  final bytes = List<int>.generate(
    16,
    (_) => rng.nextInt(256),
    growable: false,
  );
  bytes[6] = (bytes[6] & 0x0F) | 0x40;
  bytes[8] = (bytes[8] & 0x3F) | 0x80;

  final buf = StringBuffer();
  for (var i = 0; i < 16; i++) {
    if (i == 4 || i == 6 || i == 8 || i == 10) {
      buf.writeCharCode(0x2D /* '-' */);
    }
    final b = bytes[i];
    buf
      ..writeCharCode(_kLowerHexDigits.codeUnitAt((b >> 4) & 0x0F))
      ..writeCharCode(_kLowerHexDigits.codeUnitAt(b & 0x0F));
  }
  return buf.toString();
}

Literal? _evalCryptoHash(ValidationRunHost host, RdfTerm arg, Hash algorithm) {
  final lex = _extractSimpleString(arg);
  if (lex == null) {
    return null;
  }
  final bytes = utf8.encode(lex);
  host.chargeSteps(1 + (bytes.length ~/ 64));
  return Literal.string(algorithm.convert(bytes).toString());
}
