/// Evaluators for local SHACL 1.2 Core constraints, `sh:expression`,
/// `sh:nodeByExpression`, Dynamic SHACL parameters, metered result
/// construction, and linear-time `sh:uniqueValuesFor` collision indexing.
///
/// Constraint execution splits across three paths:
///
/// * **Local Core constraints (`27` components, [isLocalCoreConstraint]):**
///   Depend only on the focus node, its resolved value-node set, pre-extracted
///   [CompiledShapesGraphIr] tables, and `dataGraph` triples, so
///   [evaluateLocalCoreConstraint] evaluates them synchronously without pushing
///   sub-shape frames.
/// * **Shape-delegating and focus-set Core constraints (`12` components):**
///   `sh:node`, `sh:property`, `sh:not`, `sh:and`, `sh:or`, `sh:xone`,
///   `sh:someValue`, `sh:qualifiedMinCount`, `sh:qualifiedMaxCount`,
///   `sh:memberShape`, `sh:reifierShape`, and `sh:uniqueValuesFor` execute on
///   the iterative task stack in `validation_engine.dart` (with
///   `sh:uniqueValuesFor` backed by [UniqueValuesBucketIndex]).
/// * **Node Expressions and Dynamic SHACL constraints:**
///   [pushExtensionOrDynamicConstraintTask] schedules resumable heap tasks for
///   `sh:expression`, `sh:nodeByExpression`, and [DynamicCoreConstraint],
///   reusing [evaluateLocalCoreConstraint] and the host's shape-delegating
///   callbacks after decoding dynamic parameter expressions.
library;

import 'dart:math' show min;

import 'package:rdf_dart/rdf_dart.dart';

import '../compiler/shapes_compiler.dart';
import '../exception.dart';
import '../kernel/sparql_term_algebra.dart';
import '../kernel/xpath_regex.dart';
import '../model/shacl_ast.dart';
import '../model/validation_report.dart';
import '../quotas.dart';
import '../vocab/shacl_vocab.dart';
import 'expression_kernel_contract.dart';
import 'path_evaluator.dart';

/// Resolves the effective [ShaclSeverity] for [constraint] on [shape] (Core
/// §3.1.4 & §6.9.2.8).
ShaclSeverity effectiveConstraintSeverity(
  Shape shape,
  CompiledCoreConstraint constraint,
) => constraint.severityOverride ?? shape.severity;

/// Resolves effective `sh:resultMessage` literals for [constraint] on [shape]
/// using Core §3.1.5 / §6.9.2.7 replacement precedence (reifier-level
/// `sh:message` overrides replace shape-level `sh:message` rather than merging
/// with them).
List<Literal> effectiveConstraintMessages(
  Shape shape,
  CompiledCoreConstraint constraint,
) => constraint.messageOverrides.isNotEmpty
    ? constraint.messageOverrides
    : shape.messages;

/// Constructs a [ValidationResult] while verifying its total unrolled result
/// and subgraph weight against [ShaclQuotas.maxValidationResults] on [quotas].
///
/// Computes `1 + sourceConstraintTripleCount + sum(detail.subtreeSize)` in
/// `O(|details|)` time so shared diamond `sh:detail` graphs or large blank-node
/// `sh:expression` subgraphs fail fast before `ValidationReport.toGraph`
/// unrolls them.
ValidationResult makeMeteredValidationResult({
  required Shape shape,
  required CompiledCoreConstraint constraint,
  required RdfTerm focusNode,
  required ShaclQuotas quotas,
  RdfTerm? value,
  ShaclPath? resultPathOverride,
  bool clearResultPath = false,
  ShaclSourceConstraint? sourceConstraint,
  List<ValidationResult> details = const <ValidationResult>[],
}) {
  var subtreeSize = 1 + sourceConstraintCbdTripleCount(sourceConstraint);
  if (subtreeSize > quotas.maxValidationResults) {
    throw ShaclQuotaException(
      'ValidationResult sourceConstraint subgraph weight ($subtreeSize) '
      'exceeds maxValidationResults (${quotas.maxValidationResults}).',
      kind: ShaclQuotaKind.maxValidationResults,
      limit: quotas.maxValidationResults,
      observed: subtreeSize,
    );
  }
  for (final d in details) {
    subtreeSize += validationResultSubtreeSize(d);
    if (subtreeSize > quotas.maxValidationResults) {
      throw ShaclQuotaException(
        'ValidationResult detail subtree size ($subtreeSize) exceeds '
        'maxValidationResults (${quotas.maxValidationResults}).',
        kind: ShaclQuotaKind.maxValidationResults,
        limit: quotas.maxValidationResults,
        observed: subtreeSize,
      );
    }
  }

  final ShaclPath? resolvedPath;
  if (clearResultPath) {
    resolvedPath = null;
  } else if (resultPathOverride != null) {
    resolvedPath = resultPathOverride;
  } else if (shape is PropertyShape) {
    resolvedPath = shape.path;
  } else {
    resolvedPath = null;
  }

  return createValidationResult(
    focusNode: focusNode,
    resultPath: resolvedPath,
    value: value,
    sourceShape: shape.id,
    sourceConstraintComponent: constraint.constraintComponent,
    sourceConstraint: sourceConstraint,
    resultSeverity: effectiveConstraintSeverity(shape, constraint),
    resultMessages: effectiveConstraintMessages(shape, constraint),
    details: details,
    subtreeSize: subtreeSize,
  );
}

/// Whether [constraint] is a purely local (non-shape-evaluating) Core
/// constraint handled synchronously by [evaluateLocalCoreConstraint].
bool isLocalCoreConstraint(CompiledCoreConstraint constraint) =>
    switch (constraint) {
      ClassCoreConstraint() ||
      DatatypeCoreConstraint() ||
      NodeKindCoreConstraint() ||
      MinCountCoreConstraint() ||
      MaxCountCoreConstraint() ||
      MinExclusiveCoreConstraint() ||
      MinInclusiveCoreConstraint() ||
      MaxExclusiveCoreConstraint() ||
      MaxInclusiveCoreConstraint() ||
      MinLengthCoreConstraint() ||
      MaxLengthCoreConstraint() ||
      PatternCoreConstraint() ||
      SingleLineCoreConstraint() ||
      LanguageInCoreConstraint() ||
      UniqueLangCoreConstraint() ||
      MinListLengthCoreConstraint() ||
      MaxListLengthCoreConstraint() ||
      UniqueMembersCoreConstraint() ||
      EqualsCoreConstraint() ||
      DisjointCoreConstraint() ||
      SubsetOfCoreConstraint() ||
      LessThanCoreConstraint() ||
      LessThanOrEqualsCoreConstraint() ||
      ClosedCoreConstraint() ||
      HasValueCoreConstraint() ||
      InCoreConstraint() ||
      RootClassCoreConstraint() => true,
      MemberShapeCoreConstraint() ||
      NotCoreConstraint() ||
      AndCoreConstraint() ||
      OrCoreConstraint() ||
      XoneCoreConstraint() ||
      NodeCoreConstraint() ||
      PropertyCoreConstraint() ||
      SomeValueCoreConstraint() ||
      QualifiedMinCountCoreConstraint() ||
      QualifiedMaxCountCoreConstraint() ||
      ReifierShapeCoreConstraint() ||
      UniqueValuesForCoreConstraint() ||
      ExpressionCoreConstraint() ||
      NodeByExpressionCoreConstraint() ||
      DynamicCoreConstraint() => false,
    };

/// Synchronously evaluates any of the `27` local (non-shape-delegating) Core
/// constraint components against [valueNodes] and emits violations via
/// [emitResult].
void evaluateLocalCoreConstraint({
  required CompiledCoreConstraint constraint,
  required Shape shape,
  required RdfTerm focusNode,
  required List<RdfTerm> valueNodes,
  required Set<RdfTerm> valueNodeSet,
  required Graph dataGraph,
  required CompiledShapesGraphIr ir,
  required bool rdfNilClean,
  required ShaclQuotas quotas,
  required Set<RdfTerm> Function(RdfTerm superClass) subClassesOf,
  required void Function([int delta]) chargeSteps,
  required void Function(ValidationResult result) emitResult,
}) {
  void emit({RdfTerm? value, ShaclPath? pathOverride}) {
    emitResult(
      makeMeteredValidationResult(
        shape: shape,
        constraint: constraint,
        focusNode: focusNode,
        quotas: quotas,
        value: value,
        resultPathOverride: pathOverride,
      ),
    );
  }

  switch (constraint) {
    case ClassCoreConstraint(:final classes):
      for (final v in valueNodes) {
        chargeSteps();
        if (v is! RdfSubject) {
          emit(value: v);
          continue;
        }
        var ok = false;
        final directTypes = dataGraph.objectsOf(v, Rdf.type);
        for (final cls in classes) {
          final allowedSubs = subClassesOf(cls);
          for (final dt in directTypes) {
            chargeSteps();
            if (allowedSubs.contains(dt)) {
              ok = true;
              break;
            }
          }
          if (ok) {
            break;
          }
        }
        if (!ok) {
          emit(value: v);
        }
      }

    case DatatypeCoreConstraint(:final datatypes):
      for (final v in valueNodes) {
        chargeSteps();
        var ok = false;
        for (final dt in datatypes) {
          if (matchesShaclDatatype(v, dt)) {
            ok = true;
            break;
          }
        }
        if (!ok) {
          emit(value: v);
        }
      }

    case NodeKindCoreConstraint(:final allowedAtomicKinds):
      for (final v in valueNodes) {
        chargeSteps();
        final kind = switch (v) {
          BlankNode() => Shacl.nodeKindBlankNode,
          IriTerm() => Shacl.nodeKindIri,
          Literal() => Shacl.nodeKindLiteral,
          TripleTerm() => Shacl.nodeKindTripleTerm,
        };
        if (!allowedAtomicKinds.contains(kind)) {
          emit(value: v);
        }
      }

    case MinCountCoreConstraint(:final minCount):
      chargeSteps();
      if (BigInt.from(valueNodes.length) < minCount) {
        emit();
      }

    case MaxCountCoreConstraint(:final maxCount):
      chargeSteps();
      if (BigInt.from(valueNodes.length) > maxCount) {
        emit();
      }

    case MinExclusiveCoreConstraint(:final bound):
      for (final v in valueNodes) {
        chargeSteps();
        if (!bound.matchesValue(v, SparqlOrderOp.gt)) {
          emit(value: v);
        }
      }

    case MinInclusiveCoreConstraint(:final bound):
      for (final v in valueNodes) {
        chargeSteps();
        if (!bound.matchesValue(v, SparqlOrderOp.gte)) {
          emit(value: v);
        }
      }

    case MaxExclusiveCoreConstraint(:final bound):
      for (final v in valueNodes) {
        chargeSteps();
        if (!bound.matchesValue(v, SparqlOrderOp.lt)) {
          emit(value: v);
        }
      }

    case MaxInclusiveCoreConstraint(:final bound):
      for (final v in valueNodes) {
        chargeSteps();
        if (!bound.matchesValue(v, SparqlOrderOp.lte)) {
          emit(value: v);
        }
      }

    case MinLengthCoreConstraint(:final minLength):
      for (final v in valueNodes) {
        chargeSteps();
        final len = sparqlStringLength(v);
        if (len == null || BigInt.from(len) < minLength) {
          emit(value: v);
        }
      }

    case MaxLengthCoreConstraint(:final maxLength):
      for (final v in valueNodes) {
        chargeSteps();
        final len = sparqlStringLength(v);
        if (len == null || BigInt.from(len) > maxLength) {
          emit(value: v);
        }
      }

    case PatternCoreConstraint(:final regex):
      for (final v in valueNodes) {
        chargeSteps();
        final str = sparqlStringValue(v);
        if (str == null ||
            !regex.hasMatch(str, quotas: quotas, chargeSteps: chargeSteps)) {
          emit(value: v);
        }
      }

    case SingleLineCoreConstraint(:final singleLine):
      if (!singleLine) {
        return;
      }
      for (final v in valueNodes) {
        chargeSteps();
        if (v is Literal && _hasMultiLineCodeUnit(v.lexicalForm)) {
          emit(value: v);
        }
      }

    case LanguageInCoreConstraint(:final ranges):
      for (final v in valueNodes) {
        chargeSteps();
        if (v is! Literal || v.language == null) {
          emit(value: v);
          continue;
        }
        final lang = v.language!.value;
        var matched = false;
        for (final r in ranges) {
          if (matchesLanguageRange(lang, r)) {
            matched = true;
            break;
          }
        }
        if (!matched) {
          emit(value: v);
        }
      }

    case UniqueLangCoreConstraint(:final uniqueLang):
      if (!uniqueLang) {
        return;
      }
      final counts = <(String, BaseDirection?), int>{};
      for (final v in valueNodes) {
        chargeSteps();
        if (v is Literal && v.language != null) {
          final key = (v.language!.value.toLowerCase(), v.baseDirection);
          final next = (counts[key] ?? 0) + 1;
          counts[key] = next;
          if (next == 2) {
            emit();
          }
        }
      }

    case MinListLengthCoreConstraint(:final minListLength):
      for (final v in valueNodes) {
        final members = tryReadRuntimeShaclList(
          dataGraph,
          v,
          rdfNilClean: rdfNilClean,
          quotas: quotas,
          chargeSteps: chargeSteps,
        );
        if (members == null || BigInt.from(members.length) < minListLength) {
          emit(value: v);
        }
      }

    case MaxListLengthCoreConstraint(:final maxListLength):
      for (final v in valueNodes) {
        final members = tryReadRuntimeShaclList(
          dataGraph,
          v,
          rdfNilClean: rdfNilClean,
          quotas: quotas,
          chargeSteps: chargeSteps,
        );
        if (members == null || BigInt.from(members.length) > maxListLength) {
          emit(value: v);
        }
      }

    case UniqueMembersCoreConstraint(:final uniqueMembers):
      for (final v in valueNodes) {
        final members = tryReadRuntimeShaclList(
          dataGraph,
          v,
          rdfNilClean: rdfNilClean,
          quotas: quotas,
          chargeSteps: chargeSteps,
        );
        if (members == null) {
          if (uniqueMembers) {
            emit(value: v);
          }
          continue;
        }
        if (!uniqueMembers) {
          continue;
        }
        final seen = <RdfTerm>{};
        for (final m in members) {
          chargeSteps();
          if (!seen.add(m)) {
            // Emit at most one top-level ValidationResult per list `v`.
            emit(value: v);
            break;
          }
        }
      }

    case EqualsCoreConstraint(:final otherPath):
      final otherNodes = evaluatePropertyPath(
        dataGraph,
        focusNode,
        otherPath,
        chargeSteps,
      );
      for (final v in valueNodes) {
        chargeSteps();
        if (!otherNodes.contains(v)) {
          emit(value: v);
        }
      }
      for (final o in otherNodes) {
        chargeSteps();
        if (!valueNodeSet.contains(o)) {
          emit(value: o);
        }
      }

    case DisjointCoreConstraint(:final otherPath):
      final otherNodes = evaluatePropertyPath(
        dataGraph,
        focusNode,
        otherPath,
        chargeSteps,
      );
      for (final v in valueNodes) {
        chargeSteps();
        if (otherNodes.contains(v)) {
          emit(value: v);
        }
      }

    case SubsetOfCoreConstraint(:final otherPath):
      final otherNodes = evaluatePropertyPath(
        dataGraph,
        focusNode,
        otherPath,
        chargeSteps,
      );
      for (final v in valueNodes) {
        chargeSteps();
        if (!otherNodes.contains(v)) {
          emit(value: v);
        }
      }

    case LessThanCoreConstraint(:final otherPath):
      final otherNodes = evaluatePropertyPath(
        dataGraph,
        focusNode,
        otherPath,
        chargeSteps,
      );
      for (final v in valueNodes) {
        for (final o in otherNodes) {
          chargeSteps();
          if (!evaluateSparqlOrder(v, o, SparqlOrderOp.lt)) {
            emit(value: v);
          }
        }
      }

    case LessThanOrEqualsCoreConstraint(:final otherPath):
      final otherNodes = evaluatePropertyPath(
        dataGraph,
        focusNode,
        otherPath,
        chargeSteps,
      );
      for (final v in valueNodes) {
        for (final o in otherNodes) {
          chargeSteps();
          if (!evaluateSparqlOrder(v, o, SparqlOrderOp.lte)) {
            emit(value: v);
          }
        }
      }

    case ClosedCoreConstraint(:final mode, :final ignoredProperties):
      if (mode == ClosedConstraintMode.disabled) {
        return;
      }
      if (mode == ClosedConstraintMode.direct) {
        final directAllowed = shape.directClosedPredicates;
        for (final v in valueNodes) {
          chargeSteps();
          if (v is! RdfSubject) {
            continue;
          }
          for (final t in dataGraph.match(subject: v)) {
            chargeSteps();
            final pred = t.predicate;
            if (!directAllowed.contains(pred) &&
                !ignoredProperties.contains(pred)) {
              emit(value: t.object, pathOverride: PredicatePath(pred));
            }
          }
        }
        return;
      }
      // `ClosedConstraintMode.byTypes` (`sh:closed sh:ByTypes`).
      for (final v in valueNodes) {
        chargeSteps();
        if (v is! RdfSubject) {
          continue;
        }
        final directTypes = dataGraph
            .objectsOf(v, Rdf.type)
            .toList(growable: false);
        for (final t in dataGraph.match(subject: v)) {
          chargeSteps();
          final pred = t.predicate;
          if (pred == Rdf.type || ignoredProperties.contains(pred)) {
            continue;
          }
          var allowed = false;
          for (final typeTerm in directTypes) {
            final typeAllowed = ir.byTypesAllowedPredicatesByType[typeTerm];
            if (typeAllowed != null && typeAllowed.contains(pred)) {
              allowed = true;
              break;
            }
          }
          if (!allowed) {
            emit(value: t.object, pathOverride: PredicatePath(pred));
          }
        }
      }

    case HasValueCoreConstraint(:final expectedValue):
      chargeSteps();
      if (!valueNodeSet.contains(expectedValue)) {
        emit();
      }

    case InCoreConstraint(:final allowedValues):
      for (final v in valueNodes) {
        chargeSteps();
        if (!allowedValues.contains(v)) {
          emit(value: v);
        }
      }

    case RootClassCoreConstraint(:final rootClasses):
      for (final v in valueNodes) {
        chargeSteps();
        if (v is! IriTerm) {
          emit(value: v);
          continue;
        }
        var ok = false;
        for (final c in rootClasses) {
          if (subClassesOf(c).contains(v)) {
            ok = true;
            break;
          }
        }
        if (!ok) {
          emit(value: v);
        }
      }

    default:
      throw StateError(
        'Unexpected non-local constraint ${constraint.runtimeType} in '
        'evaluateLocalCoreConstraint.',
      );
  }
}

/// Checks whether [s] contains any ASCII multi-line control character forbidden
/// by SHACL 1.2 `sh:singleLine true` (`\n`, `\v`, `\f`, or `\r`, i.e., code
/// units `0x0A..0x0D`).
bool _hasMultiLineCodeUnit(String s) {
  for (var i = 0; i < s.length; i++) {
    final cu = s.codeUnitAt(i);
    // U+000A (\n), U+000B (\v), U+000C (\f), U+000D (\r).
    if (cu >= 0x0A && cu <= 0x0D) {
      return true;
    }
  }
  return false;
}

/// Linear-time `O(|targetNodes(S)| + |Evaluations|)` set-tuple collision index
/// for `sh:uniqueValuesFor` (SHACL 1.2 Core §6.10.9.5).
///
/// Indexes each target node `t` of the declaring shape by the tuple of value
/// sets `({o | (t, p_1, o)}, ..., {o | (t, p_k, o)})` across the deduplicated
/// key predicates, skipping nodes where every `p_i` value set is empty.
final class UniqueValuesBucketIndex {
  /// Builds a collision index over [targetNodes] for [properties] in
  /// [dataGraph].
  UniqueValuesBucketIndex.build({
    required Graph dataGraph,
    required Iterable<RdfTerm> targetNodes,
    required List<IriTerm> properties,
    required void Function([int delta]) chargeSteps,
  }) : _dedupProperties = properties.toSet().toList(growable: false) {
    if (_dedupProperties.isEmpty) {
      return;
    }
    for (final target in targetNodes) {
      chargeSteps();
      final key = _extractKey(dataGraph, target, chargeSteps);
      if (key == null) {
        continue;
      }
      final existing = _buckets[key];
      if (existing == null) {
        _buckets[key] = _CollisionSlot(target, hasMultipleTargets: false);
      } else if (existing.firstTarget != target &&
          !existing.hasMultipleTargets) {
        _buckets[key] = _CollisionSlot(
          existing.firstTarget,
          hasMultipleTargets: true,
        );
      }
    }
  }

  /// Deduplicated composite-key property IRIs in declaration order.
  final List<IriTerm> _dedupProperties;

  /// Hash table mapping each non-empty composite property-set tuple to its
  /// compact 1-or-many target [_CollisionSlot].
  final Map<_PropertySetTupleKey, _CollisionSlot> _buckets =
      <_PropertySetTupleKey, _CollisionSlot>{};

  /// Whether [valueNode] has non-empty values for at least one property in
  /// [_dedupProperties] and collides with another distinct target node of the
  /// shape.
  bool collidesWithAnotherTarget(
    Graph dataGraph,
    RdfTerm valueNode,
    void Function([int delta]) chargeSteps,
  ) {
    if (_dedupProperties.isEmpty) {
      return false;
    }
    final key = _extractKey(dataGraph, valueNode, chargeSteps);
    if (key == null) {
      return false;
    }
    final slot = _buckets[key];
    if (slot == null) {
      return false;
    }
    return slot.hasMultipleTargets || slot.firstTarget != valueNode;
  }

  /// Extracts the composite property-value set tuple for [node], or returns
  /// `null` if [node] cannot be a subject or has zero values for all
  /// [_dedupProperties].
  _PropertySetTupleKey? _extractKey(
    Graph dataGraph,
    RdfTerm node,
    void Function([int delta]) chargeSteps,
  ) {
    if (node is! RdfSubject) {
      return null;
    }
    final sets = List<Set<RdfTerm>>.filled(
      _dedupProperties.length,
      const <RdfTerm>{},
    );
    var anyNonEmpty = false;
    for (var i = 0; i < _dedupProperties.length; i++) {
      final objs = dataGraph.objectsOf(node, _dedupProperties[i]);
      if (objs.isNotEmpty) {
        anyNonEmpty = true;
        final s = <RdfTerm>{};
        for (final o in objs) {
          chargeSteps();
          s.add(o);
        }
        sets[i] = s;
      }
    }
    return anyNonEmpty ? _PropertySetTupleKey(sets) : null;
  }
}

/// Compact collision record tracking whether one or multiple distinct target
/// nodes share the same [_PropertySetTupleKey].
///
/// Storing only [firstTarget] and [hasMultipleTargets] avoids allocating per-key
/// target sets: a probe `valueNode` collides iff [hasMultipleTargets] is `true`
/// or `firstTarget != valueNode`.
final class _CollisionSlot {
  const _CollisionSlot(this.firstTarget, {required this.hasMultipleTargets});

  /// First target node observed with this composite property-set tuple.
  final RdfTerm firstTarget;

  /// Whether at least two distinct target nodes produced this tuple.
  final bool hasMultipleTargets;
}

/// Value-equatable tuple of `Set<RdfTerm>`s representing a node's values across
/// `sh:uniqueValuesFor` predicates.
///
/// Dart's default [Set.==] uses identity equality, so this key computes an
/// order-independent hash over each member set's element hashes and compares
/// member sets pairwise by cardinality and [Set.containsAll].
final class _PropertySetTupleKey {
  _PropertySetTupleKey(this.sets) : _hash = _computeHash(sets);

  /// Ordered tuple of property-value sets aligned with
  /// [UniqueValuesBucketIndex._dedupProperties].
  final List<Set<RdfTerm>> sets;

  /// Cached order-independent hash code.
  final int _hash;

  /// Computes an order-independent hash across [sets] using both 30-bit modular
  /// addition and bitwise XOR per set to resist single-symmetric-function hash
  /// collisions while remaining within 30-bit JS Smi integers.
  static int _computeHash(List<Set<RdfTerm>> sets) {
    var acc = 0x243F6A88;
    for (final s in sets) {
      var sum = 0;
      var xor = 0;
      for (final term in s) {
        final th = term.hashCode & 0x3FFFFFFF;
        sum = (sum + th) & 0x3FFFFFFF;
        xor ^= th;
      }
      acc = Object.hash(acc, s.length, sum, xor);
    }
    return acc;
  }

  @override
  int get hashCode => _hash;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! _PropertySetTupleKey || sets.length != other.sets.length) {
      return false;
    }
    for (var i = 0; i < sets.length; i++) {
      final a = sets[i];
      final b = other.sets[i];
      if (a.length != b.length || !a.containsAll(b)) {
        return false;
      }
    }
    return true;
  }
}

// ============================================================================
// Node Expressions (`sh:expression`, `sh:nodeByExpression`) & Dynamic SHACL
// Heap-Task Constraint Evaluators
// ============================================================================

/// Canonical `"true"^^xsd:boolean` literal required for `sh:expression`
/// conformance.
final Literal _kTrueBooleanLiteral = Literal.boolean(true);

/// Schedules iterative evaluation of an [ExpressionCoreConstraint],
/// [NodeByExpressionCoreConstraint], or [DynamicCoreConstraint] on [host].
///
/// Invoked only from `FullExpressionKernel` so Core-only builds
/// (`ShapesGraph.compileCore`) do not link these tasks.
void pushExtensionOrDynamicConstraintTask(
  ValidationRunHost host,
  NodeExpressionRuntimeKernel kernel, {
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
  switch (constraint) {
    case ExpressionCoreConstraint():
      if (valueNodes.isEmpty) {
        return;
      }
      host.pushTask(
        _ExpressionCoreConstraintTask(
          kernel: kernel,
          constraint: constraint,
          shape: shape,
          focusNode: focusNode,
          valueNodes: valueNodes,
          emitResult: emitResult,
          recordCycleDepth: recordCycleDepth,
          recordFailure: recordFailure,
        ),
      );

    case NodeByExpressionCoreConstraint():
      if (valueNodes.isEmpty) {
        return;
      }
      host.pushTask(
        _NodeByExpressionCoreConstraintTask(
          kernel: kernel,
          constraint: constraint,
          shape: shape,
          focusNode: focusNode,
          valueNodes: valueNodes,
          emitResult: emitResult,
          recordCycleDepth: recordCycleDepth,
          recordFailure: recordFailure,
        ),
      );

    case DynamicCoreConstraint():
      host.pushTask(
        _DynamicCoreConstraintTask(
          kernel: kernel,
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
        ),
      );

    default:
      throw StateError(
        'Unexpected constraint ${constraint.runtimeType} in '
        'pushExtensionOrDynamicConstraintTask.',
      );
  }
}

/// Evaluates W3C SHACL 1.2 Node Expressions §7.1 `sh:expression` across
/// [valueNodes].
///
/// Evaluates `constraint.expression` for each value node `v` with `{'value': v}`
/// in a fresh [ExpressionActivationFrame], emitting a [ValidationResult]
/// carrying `constraint.sourceConstraint` unless the output sequence equals
/// `[ Literal.boolean(true) ]`.
final class _ExpressionCoreConstraintTask implements RunTask {
  _ExpressionCoreConstraintTask({
    required this.kernel,
    required this.constraint,
    required this.shape,
    required this.focusNode,
    required this.valueNodes,
    required this.emitResult,
    required this.recordCycleDepth,
    required this.recordFailure,
  });

  /// Active runtime expression kernel.
  final NodeExpressionRuntimeKernel kernel;

  /// Compiled `sh:expression` constraint.
  final ExpressionCoreConstraint constraint;

  /// Enclosing shape under validation.
  final Shape shape;

  /// Active focus node of [shape].
  final RdfTerm focusNode;

  /// Ordered distinct value nodes tested sequentially.
  final List<RdfTerm> valueNodes;

  /// Callback emitting a violation or warning into the enclosing shape frame.
  final void Function(ValidationResult result) emitResult;

  /// Callback propagating cycle-depth taint into the enclosing shape frame.
  final void Function(int cycleDepth) recordCycleDepth;

  /// Callback recording an evaluation failure on the enclosing shape frame.
  final void Function(
    List<ShaclEvaluationFrame> trace,
    int cycleDepth,
    String? reason,
  )
  recordFailure;

  /// Next 0-based index in [valueNodes] to evaluate.
  int _idx = 0;

  /// Whether an earlier value node raised an evaluation failure.
  bool _abortedOnFailure = false;

  @override
  void step(ValidationRunHost host) {
    if (_abortedOnFailure || _idx >= valueNodes.length) {
      return;
    }
    final v = valueNodes[_idx++];
    if (_idx < valueNodes.length) {
      host.pushTask(this);
    }
    kernel.pushEvaluateExpression(
      host,
      constraint.expression,
      focusNode: focusNode,
      scope: ExpressionScope.vars(<String, RdfTerm>{'value': v}),
      activationFrame: ExpressionActivationFrame(),
      enclosingShapeId: shape.id,
      slotPredicate: Shacl.expression.iri,
      onComplete: (out) {
        recordCycleDepth(out.minCycleDepth);
        if (out.isFailure) {
          _abortedOnFailure = true;
          recordFailure(
            out.failureTrace!,
            out.minCycleDepth,
            out.failureReason,
          );
          return;
        }
        final conformed =
            out.value.length == 1 && out.value.single == _kTrueBooleanLiteral;
        if (!conformed) {
          emitResult(
            makeMeteredValidationResult(
              shape: shape,
              constraint: constraint,
              focusNode: focusNode,
              quotas: host.quotas,
              value: v,
              sourceConstraint: constraint.sourceConstraint,
            ),
          );
        }
      },
    );
  }
}

/// Evaluates W3C SHACL 1.2 Node Expressions §7.2 `sh:nodeByExpression` across
/// [valueNodes].
///
/// Evaluates `constraint.expression` with `focusNode = v` for each value node
/// `v`, verifies that every yielded term is an [IriTerm] naming a compiled
/// shape in `host.ir.shapesById`, and validates `v` against each yielded shape
/// occurrence in sequence order (attaching `ShapeSourceConstraint(s)` to each
/// failure).
final class _NodeByExpressionCoreConstraintTask implements RunTask {
  _NodeByExpressionCoreConstraintTask({
    required this.kernel,
    required this.constraint,
    required this.shape,
    required this.focusNode,
    required this.valueNodes,
    required this.emitResult,
    required this.recordCycleDepth,
    required this.recordFailure,
  });

  /// Active runtime expression kernel.
  final NodeExpressionRuntimeKernel kernel;

  /// Compiled `sh:nodeByExpression` constraint.
  final NodeByExpressionCoreConstraint constraint;

  /// Enclosing shape under validation.
  final Shape shape;

  /// Active focus node of [shape].
  final RdfTerm focusNode;

  /// Ordered distinct value nodes tested sequentially.
  final List<RdfTerm> valueNodes;

  /// Callback emitting a violation or warning into the enclosing shape frame.
  final void Function(ValidationResult result) emitResult;

  /// Callback propagating cycle-depth taint into the enclosing shape frame.
  final void Function(int cycleDepth) recordCycleDepth;

  /// Callback recording an evaluation failure on the enclosing shape frame.
  final void Function(
    List<ShaclEvaluationFrame> trace,
    int cycleDepth,
    String? reason,
  )
  recordFailure;

  /// Next 0-based index in [valueNodes] whose target shapes must be computed.
  int _valIdx = 0;

  /// Current value node `v` being validated against [_pendingTargets].
  RdfTerm? _currentVal;

  /// Resolved `(shapeIri, shape)` pairs yielded for [_currentVal].
  List<(IriTerm, Shape)>? _pendingTargets;

  /// Next 0-based index in [_pendingTargets] to probe for [_currentVal].
  int _targetIdx = 0;

  /// Whether an expression or conformance probe raised an evaluation failure.
  bool _abortedOnFailure = false;

  @override
  void step(ValidationRunHost host) {
    if (_abortedOnFailure) {
      return;
    }

    final targets = _pendingTargets;
    if (targets != null && _targetIdx < targets.length) {
      final (targetIri, targetShape) = targets[_targetIdx++];
      final v = _currentVal!;
      host.pushTask(this);
      host.pushConformanceProbe(targetShape, v, (conf) {
        recordCycleDepth(conf.minCycleDepth);
        if (conf.isFailure) {
          _abortedOnFailure = true;
          recordFailure(
            conf.failureTrace!,
            conf.minCycleDepth,
            conf.failureReason,
          );
          return;
        }
        if (!conf.conforms) {
          emitResult(
            makeMeteredValidationResult(
              shape: shape,
              constraint: constraint,
              focusNode: focusNode,
              quotas: host.quotas,
              value: v,
              sourceConstraint: ShapeSourceConstraint(targetIri),
              details: host.options.includeDetails
                  ? conf.details
                  : const <ValidationResult>[],
            ),
          );
        }
      });
      return;
    }

    _pendingTargets = null;
    if (_valIdx >= valueNodes.length) {
      return;
    }

    final v = valueNodes[_valIdx++];
    _currentVal = v;
    host.pushTask(this);
    kernel.pushEvaluateExpression(
      host,
      constraint.expression,
      focusNode: v,
      scope: ExpressionScope.empty,
      activationFrame: ExpressionActivationFrame(),
      enclosingShapeId: shape.id,
      slotPredicate: Shacl.nodeByExpression.iri,
      onComplete: (out) {
        recordCycleDepth(out.minCycleDepth);
        if (out.isFailure) {
          _abortedOnFailure = true;
          recordFailure(
            out.failureTrace!,
            out.minCycleDepth,
            out.failureReason,
          );
          return;
        }
        if (out.value.isEmpty) {
          return;
        }
        final resolved = <(IriTerm, Shape)>[];
        for (final s in out.value) {
          final targetShape = s is IriTerm ? host.ir.shapesById[s] : null;
          if (s is! IriTerm || targetShape == null) {
            _abortedOnFailure = true;
            final sShape = shape;
            final trace = host.buildCurrentFailureTrace((
              shape: sShape.id,
              focusNode: focusNode,
              path: sShape is PropertyShape ? sShape.path : null,
              functionIri: null,
              predicate: Shacl.nodeByExpression.iri,
            ));
            recordFailure(
              trace,
              out.minCycleDepth,
              'sh:nodeByExpression yielded a non-IRI or unknown shape node.',
            );
            return;
          }
          resolved.add((s, targetShape));
        }
        _pendingTargets = resolved;
        _targetIdx = 0;
      },
    );
  }
}

/// Evaluates W3C SHACL 1.2 Node Expressions §8 [DynamicCoreConstraint]
/// instances.
///
/// Evaluates all dynamic parameter expressions on `constraint.spec` at
/// `(focusNode, ExpressionScope.empty)`, decodes the resulting parameter values
/// (consulting `host.lookupRegexCache` / `host.storeRegexCache` for dynamic
/// `sh:pattern`), and delegates validation to [evaluateLocalCoreConstraint] or
/// the enclosing engine's qualified-count, reifier-shape, and
/// `sh:uniqueValuesFor` tasks.
final class _DynamicCoreConstraintTask implements RunTask {
  _DynamicCoreConstraintTask({
    required this.kernel,
    required this.constraint,
    required this.shape,
    required this.focusNode,
    required this.valueNodes,
    required this.valueNodeSet,
    required this.emitResult,
    required this.recordCycleDepth,
    required this.recordFailure,
    required this.pushQualifiedCountDelegate,
    required this.pushReifierShapeDelegate,
    required this.pushUniqueValuesDelegate,
  }) : _paramSlots = _collectDynamicParamSlots(constraint.spec),
       _results = <List<RdfTerm>>[];

  /// Active runtime expression kernel.
  final NodeExpressionRuntimeKernel kernel;

  /// Compiled Dynamic SHACL constraint wrapper.
  final DynamicCoreConstraint constraint;

  /// Enclosing shape under validation.
  final Shape shape;

  /// Active focus node at which dynamic parameter expressions are evaluated.
  final RdfTerm focusNode;

  /// Ordered distinct value nodes of [shape] at [focusNode].
  final List<RdfTerm> valueNodes;

  /// Set view of [valueNodes] for `O(1)` membership tests.
  final Set<RdfTerm> valueNodeSet;

  /// Callback emitting a violation or warning into the enclosing shape frame.
  final void Function(ValidationResult result) emitResult;

  /// Callback propagating cycle-depth taint into the enclosing shape frame.
  final void Function(int cycleDepth) recordCycleDepth;

  /// Callback recording an evaluation failure on the enclosing shape frame.
  final void Function(
    List<ShaclEvaluationFrame> trace,
    int cycleDepth,
    String? reason,
  )
  recordFailure;

  /// Host delegate scheduling qualified-cardinality validation once dynamic
  /// count and disjointness parameters have been decoded.
  final void Function(
    Shape valueShape,
    bool disjoint,
    List<Shape> siblingShapes,
    BigInt? minCount,
    BigInt? maxCount,
  )
  pushQualifiedCountDelegate;

  /// Host delegate scheduling `sh:reifierShape` validation once dynamic
  /// `sh:reificationRequired` has been decoded.
  final void Function(NodeShape reifierShape, bool reificationRequired)
  pushReifierShapeDelegate;

  /// Host delegate scheduling `sh:uniqueValuesFor` validation once dynamic key
  /// property IRIs have been decoded.
  final void Function(List<IriTerm> properties) pushUniqueValuesDelegate;

  /// Ordered `(parameterPredicate, expression)` pairs to evaluate before
  /// constraint execution.
  final List<(IriTerm, ShaclNodeExpression)> _paramSlots;

  /// Evaluated node sequences corresponding 1:1 to [_paramSlots].
  final List<List<RdfTerm>> _results;

  /// Next 0-based index in [_paramSlots] to evaluate.
  int _slotIdx = 0;

  /// Minimum active-spine cycle depth observed across parameter evaluations.
  int _minCycleDepth = kNoCycleTaint;

  /// First parameter evaluation failure trace encountered, if any.
  List<ShaclEvaluationFrame>? _firstFailureTrace;

  /// Scrubbed reason accompanying [_firstFailureTrace].
  String? _firstFailureReason;

  /// Extracts all dynamic `(parameterPredicate, expression)` slots declared on
  /// [spec] in deterministic evaluation order.
  static List<(IriTerm, ShaclNodeExpression)> _collectDynamicParamSlots(
    DynamicConstraintSpec spec,
  ) => switch (spec) {
    DynamicClassSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.class_, expression),
    ],
    DynamicDatatypeSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.datatype, expression),
    ],
    DynamicNodeKindSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.nodeKind, expression),
    ],
    DynamicMinCountSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.minCount, expression),
    ],
    DynamicMaxCountSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.maxCount, expression),
    ],
    DynamicMinExclusiveSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.minExclusive, expression)],
    DynamicMinInclusiveSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.minInclusive, expression)],
    DynamicMaxExclusiveSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.maxExclusive, expression)],
    DynamicMaxInclusiveSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.maxInclusive, expression)],
    DynamicMinLengthSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.minLength, expression),
    ],
    DynamicMaxLengthSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.maxLength, expression),
    ],
    DynamicPatternSpec(:final patternExpr, :final flagsExpr) =>
      <(IriTerm, ShaclNodeExpression)>[
        if (patternExpr != null) (Shacl.pattern, patternExpr),
        if (flagsExpr != null) (Shacl.flags, flagsExpr),
      ],
    DynamicSingleLineSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.singleLine, expression)],
    DynamicLanguageInSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.languageIn, expression)],
    DynamicUniqueLangSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.uniqueLang, expression)],
    DynamicMinListLengthSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.minListLength, expression)],
    DynamicMaxListLengthSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.maxListLength, expression)],
    DynamicUniqueMembersSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.uniqueMembers, expression)],
    DynamicQualifiedMinCountSpec(:final minCountExpr, :final disjointExpr) =>
      <(IriTerm, ShaclNodeExpression)>[
        if (minCountExpr != null) (Shacl.qualifiedMinCount, minCountExpr),
        if (disjointExpr != null)
          (Shacl.qualifiedValueShapesDisjoint, disjointExpr),
      ],
    DynamicQualifiedMaxCountSpec(:final maxCountExpr, :final disjointExpr) =>
      <(IriTerm, ShaclNodeExpression)>[
        if (maxCountExpr != null) (Shacl.qualifiedMaxCount, maxCountExpr),
        if (disjointExpr != null)
          (Shacl.qualifiedValueShapesDisjoint, disjointExpr),
      ],
    DynamicReifierShapeSpec(:final reificationRequiredExpr) =>
      <(IriTerm, ShaclNodeExpression)>[
        (Shacl.reificationRequired, reificationRequiredExpr),
      ],
    DynamicClosedSpec(:final closedExpr, :final ignoredPropertiesExpr) =>
      <(IriTerm, ShaclNodeExpression)>[
        if (closedExpr != null) (Shacl.closed, closedExpr),
        if (ignoredPropertiesExpr != null)
          (Shacl.ignoredProperties, ignoredPropertiesExpr),
      ],
    DynamicInSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.in_, expression),
    ],
    DynamicRootClassSpec(:final expression) => <(IriTerm, ShaclNodeExpression)>[
      (Shacl.rootClass, expression),
    ],
    DynamicUniqueValuesForSpec(:final expression) =>
      <(IriTerm, ShaclNodeExpression)>[(Shacl.uniqueValuesFor, expression)],
  };

  /// Records a parameter-decoding evaluation failure for [paramPredicate] with
  /// [reason].
  void _failParamDecode(
    ValidationRunHost host,
    IriTerm paramPredicate,
    String reason,
  ) {
    final sShape = shape;
    final trace = host.buildCurrentFailureTrace((
      shape: sShape.id,
      focusNode: focusNode,
      path: sShape is PropertyShape ? sShape.path : null,
      functionIri: null,
      predicate: paramPredicate.iri,
    ));
    recordFailure(trace, _minCycleDepth, reason);
  }

  /// Verifies that scalar dynamic parameter [paramPredicate] yielded exactly
  /// one RDF term, recording an evaluation failure and returning `null`
  /// otherwise.
  RdfTerm? _requireSingleTerm(
    ValidationRunHost host,
    List<RdfTerm> nodes,
    IriTerm paramPredicate,
  ) {
    if (nodes.length != 1) {
      _failParamDecode(
        host,
        paramPredicate,
        'Dynamic parameter ${paramPredicate.value} produced ${nodes.length} '
        'nodes (expected 1).',
      );
      return null;
    }
    return nodes.single;
  }

  /// Delegates a decoded local dynamic constraint [ephemeral] to
  /// [evaluateLocalCoreConstraint].
  void _delegateLocal(
    ValidationRunHost host,
    CompiledCoreConstraint ephemeral,
  ) {
    evaluateLocalCoreConstraint(
      constraint: ephemeral,
      shape: shape,
      focusNode: focusNode,
      valueNodes: valueNodes,
      valueNodeSet: valueNodeSet,
      dataGraph: host.dataGraph,
      ir: host.ir,
      rdfNilClean: host.rdfNilClean,
      quotas: host.quotas,
      subClassesOf: host.subClassesOf,
      chargeSteps: host.chargeSteps,
      emitResult: emitResult,
    );
  }

  @override
  void step(ValidationRunHost host) {
    if (_slotIdx < _paramSlots.length) {
      final (paramPred, expr) = _paramSlots[_slotIdx++];
      host.pushTask(this);
      kernel.pushEvaluateExpression(
        host,
        expr,
        focusNode: focusNode,
        scope: ExpressionScope.empty,
        activationFrame: ExpressionActivationFrame(),
        enclosingShapeId: shape.id,
        slotPredicate: paramPred.iri,
        onComplete: (out) {
          _minCycleDepth = min(_minCycleDepth, out.minCycleDepth);
          recordCycleDepth(out.minCycleDepth);
          if (out.isFailure) {
            _firstFailureTrace ??= out.failureTrace;
            _firstFailureReason ??= out.failureReason;
            _results.add(const <RdfTerm>[]);
          } else {
            _results.add(out.value);
          }
        },
      );
      return;
    }

    if (_firstFailureTrace != null) {
      recordFailure(_firstFailureTrace!, _minCycleDepth, _firstFailureReason);
      return;
    }

    final sev = constraint.severityOverride;
    final msgs = constraint.messageOverrides;
    final deact = constraint.deactivatedOverrides;

    var rIdx = 0;
    switch (constraint.spec) {
      case DynamicClassSpec():
        final classes = tryDecodeShaclIriSequenceParameter(_results[rIdx++]);
        if (classes == null) {
          _failParamDecode(
            host,
            Shacl.class_,
            'Dynamic sh:class yielded a non-IRI term.',
          );
          return;
        }
        _delegateLocal(
          host,
          ClassCoreConstraint(
            classes: classes,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicDatatypeSpec():
        final dts = tryDecodeShaclIriSequenceParameter(_results[rIdx++]);
        if (dts == null) {
          _failParamDecode(
            host,
            Shacl.datatype,
            'Dynamic sh:datatype yielded a non-IRI term.',
          );
          return;
        }
        _delegateLocal(
          host,
          DatatypeCoreConstraint(
            datatypes: dts,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicNodeKindSpec():
        final kinds = tryDecodeShaclDynamicNodeKindParameter(_results[rIdx++]);
        if (kinds == null) {
          _failParamDecode(
            host,
            Shacl.nodeKind,
            'Dynamic sh:nodeKind yielded invalid sh:NodeKind value(s).',
          );
          return;
        }
        _delegateLocal(
          host,
          NodeKindCoreConstraint(
            allowedAtomicKinds: kinds,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMinCountSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.minCount,
        );
        if (single == null) {
          return;
        }
        final v = tryDecodeShaclIntegerParameter(single);
        if (v == null) {
          _failParamDecode(
            host,
            Shacl.minCount,
            'Dynamic sh:minCount is not a valid xsd:integer.',
          );
          return;
        }
        _delegateLocal(
          host,
          MinCountCoreConstraint(
            minCount: v,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMaxCountSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.maxCount,
        );
        if (single == null) {
          return;
        }
        final v = tryDecodeShaclIntegerParameter(single);
        if (v == null) {
          _failParamDecode(
            host,
            Shacl.maxCount,
            'Dynamic sh:maxCount is not a valid xsd:integer.',
          );
          return;
        }
        _delegateLocal(
          host,
          MaxCountCoreConstraint(
            maxCount: v,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMinExclusiveSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.minExclusive,
        );
        if (single == null) {
          return;
        }
        final b = tryDecodeShaclRangeBoundParameter(single);
        if (b == null) {
          _failParamDecode(
            host,
            Shacl.minExclusive,
            'Dynamic sh:minExclusive is not a literal.',
          );
          return;
        }
        _delegateLocal(
          host,
          MinExclusiveCoreConstraint(
            bound: b,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMinInclusiveSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.minInclusive,
        );
        if (single == null) {
          return;
        }
        final b = tryDecodeShaclRangeBoundParameter(single);
        if (b == null) {
          _failParamDecode(
            host,
            Shacl.minInclusive,
            'Dynamic sh:minInclusive is not a literal.',
          );
          return;
        }
        _delegateLocal(
          host,
          MinInclusiveCoreConstraint(
            bound: b,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMaxExclusiveSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.maxExclusive,
        );
        if (single == null) {
          return;
        }
        final b = tryDecodeShaclRangeBoundParameter(single);
        if (b == null) {
          _failParamDecode(
            host,
            Shacl.maxExclusive,
            'Dynamic sh:maxExclusive is not a literal.',
          );
          return;
        }
        _delegateLocal(
          host,
          MaxExclusiveCoreConstraint(
            bound: b,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMaxInclusiveSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.maxInclusive,
        );
        if (single == null) {
          return;
        }
        final b = tryDecodeShaclRangeBoundParameter(single);
        if (b == null) {
          _failParamDecode(
            host,
            Shacl.maxInclusive,
            'Dynamic sh:maxInclusive is not a literal.',
          );
          return;
        }
        _delegateLocal(
          host,
          MaxInclusiveCoreConstraint(
            bound: b,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMinLengthSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.minLength,
        );
        if (single == null) {
          return;
        }
        final v = tryDecodeShaclIntegerParameter(single);
        if (v == null) {
          _failParamDecode(
            host,
            Shacl.minLength,
            'Dynamic sh:minLength is not a valid xsd:integer.',
          );
          return;
        }
        _delegateLocal(
          host,
          MinLengthCoreConstraint(
            minLength: v,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMaxLengthSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.maxLength,
        );
        if (single == null) {
          return;
        }
        final v = tryDecodeShaclIntegerParameter(single);
        if (v == null) {
          _failParamDecode(
            host,
            Shacl.maxLength,
            'Dynamic sh:maxLength is not a valid xsd:integer.',
          );
          return;
        }
        _delegateLocal(
          host,
          MaxLengthCoreConstraint(
            maxLength: v,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicPatternSpec(
        :final patternExpr,
        :final staticPattern,
        :final flagsExpr,
        :final staticFlags,
      ):
        String? patStr = staticPattern;
        if (patternExpr != null) {
          final single = _requireSingleTerm(
            host,
            _results[rIdx++],
            Shacl.pattern,
          );
          if (single == null) {
            return;
          }
          patStr = tryDecodeShaclStringParameter(single);
          if (patStr == null) {
            _failParamDecode(
              host,
              Shacl.pattern,
              'Dynamic sh:pattern is not a valid xsd:string.',
            );
            return;
          }
        }
        var flgStr = staticFlags ?? '';
        if (flagsExpr != null) {
          final single = _requireSingleTerm(
            host,
            _results[rIdx++],
            Shacl.flags,
          );
          if (single == null) {
            return;
          }
          final decodedFlags = tryDecodeShaclStringParameter(single);
          if (decodedFlags == null ||
              findUnpairedSurrogateOffset(decodedFlags) >= 0) {
            _failParamDecode(
              host,
              Shacl.flags,
              'Dynamic sh:flags is not a valid xsd:string.',
            );
            return;
          }
          flgStr = decodedFlags;
        }
        final cacheKey = (true, patStr!, flgStr);
        var regex = host.lookupRegexCache<CompiledXPathRegex>(cacheKey);
        if (regex == null) {
          try {
            regex = CompiledXPathRegex.compile(
              patStr,
              flags: flgStr,
              quotas: host.quotas,
              subject: shape.id,
              predicate: Shacl.pattern.iri,
            );
          } on ShaclIllFormedShapesGraphException {
            _failParamDecode(
              host,
              Shacl.pattern,
              'Dynamic sh:pattern / sh:flags failed XPath 3.1 regex validation.',
            );
            return;
          }
          host.storeRegexCache(
            cacheKey,
            regex,
            estimatedStates: regex.estimatedStateCount,
          );
        }
        _delegateLocal(
          host,
          PatternCoreConstraint(
            regex: regex,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicSingleLineSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.singleLine,
        );
        if (single == null) {
          return;
        }
        final b = tryDecodeShaclBooleanFlagParameter(single);
        if (b == null) {
          _failParamDecode(
            host,
            Shacl.singleLine,
            'Dynamic sh:singleLine is not a valid xsd:boolean.',
          );
          return;
        }
        _delegateLocal(
          host,
          SingleLineCoreConstraint(
            singleLine: b,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicLanguageInSpec():
        final ranges = tryDecodeShaclLanguageInSequenceParameter(
          _results[rIdx++],
        );
        if (ranges == null) {
          _failParamDecode(
            host,
            Shacl.languageIn,
            'Dynamic sh:languageIn yielded a non-xsd:string member.',
          );
          return;
        }
        _delegateLocal(
          host,
          LanguageInCoreConstraint(
            ranges: ranges,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicUniqueLangSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.uniqueLang,
        );
        if (single == null) {
          return;
        }
        final b = tryDecodeShaclBooleanFlagParameter(single);
        if (b == null) {
          _failParamDecode(
            host,
            Shacl.uniqueLang,
            'Dynamic sh:uniqueLang is not a valid xsd:boolean.',
          );
          return;
        }
        _delegateLocal(
          host,
          UniqueLangCoreConstraint(
            uniqueLang: b,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMinListLengthSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.minListLength,
        );
        if (single == null) {
          return;
        }
        final v = tryDecodeShaclNonNegativeIntegerParameter(single);
        if (v == null) {
          _failParamDecode(
            host,
            Shacl.minListLength,
            'Dynamic sh:minListLength must be an xsd:integer >= 0.',
          );
          return;
        }
        _delegateLocal(
          host,
          MinListLengthCoreConstraint(
            minListLength: v,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicMaxListLengthSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.maxListLength,
        );
        if (single == null) {
          return;
        }
        final v = tryDecodeShaclNonNegativeIntegerParameter(single);
        if (v == null) {
          _failParamDecode(
            host,
            Shacl.maxListLength,
            'Dynamic sh:maxListLength must be an xsd:integer >= 0.',
          );
          return;
        }
        _delegateLocal(
          host,
          MaxListLengthCoreConstraint(
            maxListLength: v,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicUniqueMembersSpec():
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.uniqueMembers,
        );
        if (single == null) {
          return;
        }
        final b = tryDecodeShaclBooleanFlagParameter(single);
        if (b == null) {
          _failParamDecode(
            host,
            Shacl.uniqueMembers,
            'Dynamic sh:uniqueMembers is not a valid xsd:boolean.',
          );
          return;
        }
        _delegateLocal(
          host,
          UniqueMembersCoreConstraint(
            uniqueMembers: b,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicQualifiedMinCountSpec(
        :final valueShape,
        :final minCountExpr,
        :final staticMinCount,
        :final disjointExpr,
        :final staticDisjoint,
        :final siblingShapes,
      ):
        BigInt? minCnt = staticMinCount;
        if (minCountExpr != null) {
          final single = _requireSingleTerm(
            host,
            _results[rIdx++],
            Shacl.qualifiedMinCount,
          );
          if (single == null) {
            return;
          }
          minCnt = tryDecodeShaclIntegerParameter(single);
          if (minCnt == null) {
            _failParamDecode(
              host,
              Shacl.qualifiedMinCount,
              'Dynamic sh:qualifiedMinCount is not a valid xsd:integer.',
            );
            return;
          }
        }
        var disj = staticDisjoint;
        if (disjointExpr != null) {
          final single = _requireSingleTerm(
            host,
            _results[rIdx++],
            Shacl.qualifiedValueShapesDisjoint,
          );
          if (single == null) {
            return;
          }
          final b = tryDecodeShaclBooleanFlagParameter(single);
          if (b == null) {
            _failParamDecode(
              host,
              Shacl.qualifiedValueShapesDisjoint,
              'Dynamic sh:qualifiedValueShapesDisjoint is not a valid xsd:boolean.',
            );
            return;
          }
          disj = b;
        }
        pushQualifiedCountDelegate(
          valueShape,
          disj,
          siblingShapes,
          minCnt,
          null,
        );

      case DynamicQualifiedMaxCountSpec(
        :final valueShape,
        :final maxCountExpr,
        :final staticMaxCount,
        :final disjointExpr,
        :final staticDisjoint,
        :final siblingShapes,
      ):
        BigInt? maxCnt = staticMaxCount;
        if (maxCountExpr != null) {
          final single = _requireSingleTerm(
            host,
            _results[rIdx++],
            Shacl.qualifiedMaxCount,
          );
          if (single == null) {
            return;
          }
          maxCnt = tryDecodeShaclIntegerParameter(single);
          if (maxCnt == null) {
            _failParamDecode(
              host,
              Shacl.qualifiedMaxCount,
              'Dynamic sh:qualifiedMaxCount is not a valid xsd:integer.',
            );
            return;
          }
        }
        var disj = staticDisjoint;
        if (disjointExpr != null) {
          final single = _requireSingleTerm(
            host,
            _results[rIdx++],
            Shacl.qualifiedValueShapesDisjoint,
          );
          if (single == null) {
            return;
          }
          final b = tryDecodeShaclBooleanFlagParameter(single);
          if (b == null) {
            _failParamDecode(
              host,
              Shacl.qualifiedValueShapesDisjoint,
              'Dynamic sh:qualifiedValueShapesDisjoint is not a valid xsd:boolean.',
            );
            return;
          }
          disj = b;
        }
        pushQualifiedCountDelegate(
          valueShape,
          disj,
          siblingShapes,
          null,
          maxCnt,
        );

      case DynamicReifierShapeSpec(:final reifierShape):
        final single = _requireSingleTerm(
          host,
          _results[rIdx++],
          Shacl.reificationRequired,
        );
        if (single == null) {
          return;
        }
        final b = tryDecodeShaclBooleanFlagParameter(single);
        if (b == null) {
          _failParamDecode(
            host,
            Shacl.reificationRequired,
            'Dynamic sh:reificationRequired is not a valid xsd:boolean.',
          );
          return;
        }
        pushReifierShapeDelegate(reifierShape, b);

      case DynamicClosedSpec(
        :final closedExpr,
        :final staticMode,
        :final ignoredPropertiesExpr,
        :final staticIgnoredProperties,
      ):
        ClosedConstraintMode? mode = staticMode;
        if (closedExpr != null) {
          final single = _requireSingleTerm(
            host,
            _results[rIdx++],
            Shacl.closed,
          );
          if (single == null) {
            return;
          }
          mode = tryDecodeShaclClosedModeParameter(single);
          if (mode == null) {
            _failParamDecode(
              host,
              Shacl.closed,
              'Dynamic sh:closed must be xsd:boolean or sh:ByTypes.',
            );
            return;
          }
        }
        var ignored = staticIgnoredProperties;
        if (ignoredPropertiesExpr != null) {
          final decodedIgnored = tryDecodeShaclIriSetParameter(
            _results[rIdx++],
          );
          if (decodedIgnored == null) {
            _failParamDecode(
              host,
              Shacl.ignoredProperties,
              'Dynamic sh:ignoredProperties yielded a non-IRI member.',
            );
            return;
          }
          ignored = decodedIgnored;
        }
        _delegateLocal(
          host,
          ClosedCoreConstraint(
            mode: mode!,
            ignoredProperties: ignored,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicInSpec():
        final allowed = _results[rIdx++].toSet();
        _delegateLocal(
          host,
          InCoreConstraint(
            allowedValues: allowed,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicRootClassSpec():
        final roots = tryDecodeShaclIriSequenceParameter(_results[rIdx++]);
        if (roots == null) {
          _failParamDecode(
            host,
            Shacl.rootClass,
            'Dynamic sh:rootClass yielded a non-IRI term.',
          );
          return;
        }
        _delegateLocal(
          host,
          RootClassCoreConstraint(
            rootClasses: roots,
            severityOverride: sev,
            messageOverrides: msgs,
            deactivatedOverrides: deact,
          ),
        );

      case DynamicUniqueValuesForSpec():
        final props = tryDecodeShaclIriSequenceParameter(_results[rIdx++]);
        if (props == null) {
          _failParamDecode(
            host,
            Shacl.uniqueValuesFor,
            'Dynamic sh:uniqueValuesFor yielded a non-IRI term.',
          );
          return;
        }
        pushUniqueValuesDelegate(props);
    }
  }
}
