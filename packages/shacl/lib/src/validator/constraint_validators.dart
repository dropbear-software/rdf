import 'package:rdf_dart/rdf_dart.dart';

import '../compiler/shapes_compiler.dart';
import '../exception.dart';
import '../kernel/sparql_term_algebra.dart';
import '../model/shacl_ast.dart';
import '../model/validation_report.dart';
import '../quotas.dart';
import '../vocab/shacl_vocab.dart';
import 'path_evaluator.dart';

/// Resolves the effective [ShaclSeverity] for [constraint] on [shape] (Core
/// §3.1.4 & §6.9.2.8).
ShaclSeverity effectiveConstraintSeverity(
  Shape shape,
  CompiledCoreConstraint constraint,
) => constraint.severityOverride ?? shape.severity;

/// Resolves effective `sh:resultMessage` literals for [constraint] on [shape]
/// using Core §3.1.5 / §6.9.2.7 replacement precedence (`message-003.ttl`).
List<Literal> effectiveConstraintMessages(
  Shape shape,
  CompiledCoreConstraint constraint,
) => constraint.messageOverrides.isNotEmpty
    ? constraint.messageOverrides
    : shape.messages;

/// Returns `true` if any reifier-level `sh:deactivated` expression on
/// [constraint] evaluates to `true` (Core §3.1.6, `deactivated-003.ttl`).
bool isConstraintDeactivated(CompiledCoreConstraint constraint) {
  for (final expr in constraint.deactivatedOverrides) {
    if (isDeactivatedExpressionTrue(expr)) {
      return true;
    }
  }
  return false;
}

/// Constructs a [ValidationResult] while verifying in `O(|details|)` that its
/// unrolled `subtreeSize = 1 + sum(d.subtreeSize)` does not exceed
/// `quotas.maxValidationResults` (preventing exponential diamond detail-DAG
/// overflow before unrolling).
ValidationResult makeMeteredValidationResult({
  required Shape shape,
  required CompiledCoreConstraint constraint,
  required RdfTerm focusNode,
  required ShaclQuotas quotas,
  RdfTerm? value,
  ShaclPath? resultPathOverride,
  bool clearResultPath = false,
  List<ValidationResult> details = const <ValidationResult>[],
}) {
  var subtreeSize = 1;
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
    resultSeverity: effectiveConstraintSeverity(shape, constraint),
    resultMessages: effectiveConstraintMessages(shape, constraint),
    details: details,
    subtreeSize: subtreeSize,
  );
}

/// Returns `true` when [constraint] is a purely local (non-shape-evaluating)
/// Core constraint handled synchronously by [evaluateLocalCoreConstraint].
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
      UniqueValuesForCoreConstraint() => false,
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
            // Emit at most ONE top-level ValidationResult per list `v`!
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
        final directAllowed =
            ir.directClosedPredicatesByShapeId[shape.id] ?? const <IriTerm>{};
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

  final List<IriTerm> _dedupProperties;
  final Map<_PropertySetTupleKey, _CollisionSlot> _buckets =
      <_PropertySetTupleKey, _CollisionSlot>{};

  /// Returns `true` when [valueNode] has non-empty values for at least one
  /// property in `_dedupProperties` and collides with at least one distinct
  /// `other != valueNode` in `targetNodes(S)`.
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

final class _CollisionSlot {
  const _CollisionSlot(this.firstTarget, {required this.hasMultipleTargets});
  final RdfTerm firstTarget;
  final bool hasMultipleTargets;
}

final class _PropertySetTupleKey {
  _PropertySetTupleKey(this.sets) : _hash = _computeHash(sets);

  final List<Set<RdfTerm>> sets;
  final int _hash;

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
