/// Pre-parsed [IriTerm] vocabulary catalog ([Shnex]) corresponding 1:1 to every
/// vocabulary term in [ShnexIris].
///
/// Each `static final` field parses its canonical IRI string lazily on first
/// access so unused terms incur zero startup allocation cost.
library;

import 'package:rdf_dart/rdf_dart.dart';

import 'shnex_iris.dart';

/// W3C SHACL 1.2 Node Expressions (`http://www.w3.org/ns/shacl-node-expr#`)
/// lazy [IriTerm] vocabulary catalog (`62` terms).
abstract final class Shnex {
  /// `shnex:arg`.
  static final IriTerm arg = IriTerm.parse(ShnexIris.arg);

  /// `shnex:arg0`.
  static final IriTerm arg0 = IriTerm.parse(ShnexIris.arg0);

  /// `shnex:arg1`.
  static final IriTerm arg1 = IriTerm.parse(ShnexIris.arg1);

  /// `shnex:arg2`.
  static final IriTerm arg2 = IriTerm.parse(ShnexIris.arg2);

  /// `shnex:arg3`.
  static final IriTerm arg3 = IriTerm.parse(ShnexIris.arg3);

  /// `shnex:arg4`.
  static final IriTerm arg4 = IriTerm.parse(ShnexIris.arg4);

  /// `shnex:arg5`.
  static final IriTerm arg5 = IriTerm.parse(ShnexIris.arg5);

  /// `shnex:arg6`.
  static final IriTerm arg6 = IriTerm.parse(ShnexIris.arg6);

  /// `shnex:arg7`.
  static final IriTerm arg7 = IriTerm.parse(ShnexIris.arg7);

  /// `shnex:arg8`.
  static final IriTerm arg8 = IriTerm.parse(ShnexIris.arg8);

  /// `shnex:arg9`.
  static final IriTerm arg9 = IriTerm.parse(ShnexIris.arg9);

  /// `shnex:ArgExpression`.
  static final IriTerm argExpression = IriTerm.parse(ShnexIris.argExpression);

  /// `shnex:concat`.
  static final IriTerm concat = IriTerm.parse(ShnexIris.concat);

  /// `shnex:ConcatExpression`.
  static final IriTerm concatExpression = IriTerm.parse(
    ShnexIris.concatExpression,
  );

  /// `shnex:conformsToShape`.
  static final IriTerm conformsToShape = IriTerm.parse(
    ShnexIris.conformsToShape,
  );

  /// `shnex:count`.
  static final IriTerm count = IriTerm.parse(ShnexIris.count);

  /// `shnex:CountExpression`.
  static final IriTerm countExpression = IriTerm.parse(
    ShnexIris.countExpression,
  );

  /// `shnex:desc`.
  static final IriTerm desc = IriTerm.parse(ShnexIris.desc);

  /// `shnex:distinct`.
  static final IriTerm distinct = IriTerm.parse(ShnexIris.distinct);

  /// `shnex:DistinctExpression`.
  static final IriTerm distinctExpression = IriTerm.parse(
    ShnexIris.distinctExpression,
  );

  /// `shnex:else`.
  static final IriTerm else_ = IriTerm.parse(ShnexIris.else_);

  /// `shnex:EmptyExpression`.
  static final IriTerm emptyExpression = IriTerm.parse(
    ShnexIris.emptyExpression,
  );

  /// `shnex:exists`.
  static final IriTerm exists = IriTerm.parse(ShnexIris.exists);

  /// `shnex:ExistsExpression`.
  static final IriTerm existsExpression = IriTerm.parse(
    ShnexIris.existsExpression,
  );

  /// `shnex:filterShape`.
  static final IriTerm filterShape = IriTerm.parse(ShnexIris.filterShape);

  /// `shnex:FilterShapeExpression`.
  static final IriTerm filterShapeExpression = IriTerm.parse(
    ShnexIris.filterShapeExpression,
  );

  /// `shnex:findFirst`.
  static final IriTerm findFirst = IriTerm.parse(ShnexIris.findFirst);

  /// `shnex:FindFirstExpression`.
  static final IriTerm findFirstExpression = IriTerm.parse(
    ShnexIris.findFirstExpression,
  );

  /// `shnex:flatMap`.
  static final IriTerm flatMap = IriTerm.parse(ShnexIris.flatMap);

  /// `shnex:FlatMapExpression`.
  static final IriTerm flatMapExpression = IriTerm.parse(
    ShnexIris.flatMapExpression,
  );

  /// `shnex:focusNode`.
  static final IriTerm focusNode = IriTerm.parse(ShnexIris.focusNode);

  /// `shnex:if`.
  static final IriTerm if_ = IriTerm.parse(ShnexIris.if_);

  /// `shnex:IfExpression`.
  static final IriTerm ifExpression = IriTerm.parse(ShnexIris.ifExpression);

  /// `shnex:instancesOf`.
  static final IriTerm instancesOf = IriTerm.parse(ShnexIris.instancesOf);

  /// `shnex:InstancesOfExpression`.
  static final IriTerm instancesOfExpression = IriTerm.parse(
    ShnexIris.instancesOfExpression,
  );

  /// `shnex:intersection`.
  static final IriTerm intersection = IriTerm.parse(ShnexIris.intersection);

  /// `shnex:IntersectionExpression`.
  static final IriTerm intersectionExpression = IriTerm.parse(
    ShnexIris.intersectionExpression,
  );

  /// `shnex:limit`.
  static final IriTerm limit = IriTerm.parse(ShnexIris.limit);

  /// `shnex:LimitExpression`.
  static final IriTerm limitExpression = IriTerm.parse(
    ShnexIris.limitExpression,
  );

  /// `shnex:ListExpression`.
  static final IriTerm listExpression = IriTerm.parse(ShnexIris.listExpression);

  /// `shnex:matchAll`.
  static final IriTerm matchAll = IriTerm.parse(ShnexIris.matchAll);

  /// `shnex:MatchAllExpression`.
  static final IriTerm matchAllExpression = IriTerm.parse(
    ShnexIris.matchAllExpression,
  );

  /// `shnex:max`.
  static final IriTerm max = IriTerm.parse(ShnexIris.max);

  /// `shnex:MaxExpression`.
  static final IriTerm maxExpression = IriTerm.parse(ShnexIris.maxExpression);

  /// `shnex:min`.
  static final IriTerm min = IriTerm.parse(ShnexIris.min);

  /// `shnex:MinExpression`.
  static final IriTerm minExpression = IriTerm.parse(ShnexIris.minExpression);

  /// `shnex:nodes`.
  static final IriTerm nodes = IriTerm.parse(ShnexIris.nodes);

  /// `shnex:nodesMatching`.
  static final IriTerm nodesMatching = IriTerm.parse(ShnexIris.nodesMatching);

  /// `shnex:NodesMatchingExpression`.
  static final IriTerm nodesMatchingExpression = IriTerm.parse(
    ShnexIris.nodesMatchingExpression,
  );

  /// `shnex:offset`.
  static final IriTerm offset = IriTerm.parse(ShnexIris.offset);

  /// `shnex:OffsetExpression`.
  static final IriTerm offsetExpression = IriTerm.parse(
    ShnexIris.offsetExpression,
  );

  /// `shnex:orderBy`.
  static final IriTerm orderBy = IriTerm.parse(ShnexIris.orderBy);

  /// `shnex:OrderByExpression`.
  static final IriTerm orderByExpression = IriTerm.parse(
    ShnexIris.orderByExpression,
  );

  /// `shnex:pathValues`.
  static final IriTerm pathValues = IriTerm.parse(ShnexIris.pathValues);

  /// `shnex:PathValuesExpression`.
  static final IriTerm pathValuesExpression = IriTerm.parse(
    ShnexIris.pathValuesExpression,
  );

  /// `shnex:remove`.
  static final IriTerm remove = IriTerm.parse(ShnexIris.remove);

  /// `shnex:RemoveExpression`.
  static final IriTerm removeExpression = IriTerm.parse(
    ShnexIris.removeExpression,
  );

  /// `shnex:sum`.
  static final IriTerm sum = IriTerm.parse(ShnexIris.sum);

  /// `shnex:SumExpression`.
  static final IriTerm sumExpression = IriTerm.parse(ShnexIris.sumExpression);

  /// `shnex:then`.
  static final IriTerm then = IriTerm.parse(ShnexIris.then);

  /// `shnex:var`.
  static final IriTerm var_ = IriTerm.parse(ShnexIris.var_);

  /// `shnex:VarExpression`.
  static final IriTerm varExpression = IriTerm.parse(ShnexIris.varExpression);
}
