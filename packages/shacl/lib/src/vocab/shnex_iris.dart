/// Raw IRI string catalog ([ShnexIris]) for the W3C SHACL 1.2 Node Expressions
/// vocabulary (`http://www.w3.org/ns/shacl-node-expr#`).
///
/// [ShnexIris] covers all `62` non-empty, non-hyphenated `shnex:<localName>`
/// terms defined by the W3C SHACL 1.2 Node Expressions ontology (`63`
/// `const String` constants including [ShnexIris.namespace]), disambiguating
/// Dart reserved words as [ShnexIris.else_], [ShnexIris.if_], and
/// [ShnexIris.var_].
library;

/// W3C SHACL 1.2 Node Expressions (`http://www.w3.org/ns/shacl-node-expr#`)
/// raw IRI string catalog.
abstract final class ShnexIris {
  /// The W3C SHACL Node Expressions namespace
  /// (`http://www.w3.org/ns/shacl-node-expr#`).
  static const String namespace = 'http://www.w3.org/ns/shacl-node-expr#';

  /// `shnex:arg`.
  static const String arg = '${namespace}arg';

  /// `shnex:arg0`.
  static const String arg0 = '${namespace}arg0';

  /// `shnex:arg1`.
  static const String arg1 = '${namespace}arg1';

  /// `shnex:arg2`.
  static const String arg2 = '${namespace}arg2';

  /// `shnex:arg3`.
  static const String arg3 = '${namespace}arg3';

  /// `shnex:arg4`.
  static const String arg4 = '${namespace}arg4';

  /// `shnex:arg5`.
  static const String arg5 = '${namespace}arg5';

  /// `shnex:arg6`.
  static const String arg6 = '${namespace}arg6';

  /// `shnex:arg7`.
  static const String arg7 = '${namespace}arg7';

  /// `shnex:arg8`.
  static const String arg8 = '${namespace}arg8';

  /// `shnex:arg9`.
  static const String arg9 = '${namespace}arg9';

  /// `shnex:ArgExpression`.
  static const String argExpression = '${namespace}ArgExpression';

  /// `shnex:concat`.
  static const String concat = '${namespace}concat';

  /// `shnex:ConcatExpression`.
  static const String concatExpression = '${namespace}ConcatExpression';

  /// `shnex:conformsToShape`.
  static const String conformsToShape = '${namespace}conformsToShape';

  /// `shnex:count`.
  static const String count = '${namespace}count';

  /// `shnex:CountExpression`.
  static const String countExpression = '${namespace}CountExpression';

  /// `shnex:desc`.
  static const String desc = '${namespace}desc';

  /// `shnex:distinct`.
  static const String distinct = '${namespace}distinct';

  /// `shnex:DistinctExpression`.
  static const String distinctExpression = '${namespace}DistinctExpression';

  /// `shnex:else`.
  static const String else_ = '${namespace}else';

  /// `shnex:EmptyExpression`.
  static const String emptyExpression = '${namespace}EmptyExpression';

  /// `shnex:exists`.
  static const String exists = '${namespace}exists';

  /// `shnex:ExistsExpression`.
  static const String existsExpression = '${namespace}ExistsExpression';

  /// `shnex:filterShape`.
  static const String filterShape = '${namespace}filterShape';

  /// `shnex:FilterShapeExpression`.
  static const String filterShapeExpression =
      '${namespace}FilterShapeExpression';

  /// `shnex:findFirst`.
  static const String findFirst = '${namespace}findFirst';

  /// `shnex:FindFirstExpression`.
  static const String findFirstExpression = '${namespace}FindFirstExpression';

  /// `shnex:flatMap`.
  static const String flatMap = '${namespace}flatMap';

  /// `shnex:FlatMapExpression`.
  static const String flatMapExpression = '${namespace}FlatMapExpression';

  /// `shnex:focusNode`.
  static const String focusNode = '${namespace}focusNode';

  /// `shnex:if`.
  static const String if_ = '${namespace}if';

  /// `shnex:IfExpression`.
  static const String ifExpression = '${namespace}IfExpression';

  /// `shnex:instancesOf`.
  static const String instancesOf = '${namespace}instancesOf';

  /// `shnex:InstancesOfExpression`.
  static const String instancesOfExpression =
      '${namespace}InstancesOfExpression';

  /// `shnex:intersection`.
  static const String intersection = '${namespace}intersection';

  /// `shnex:IntersectionExpression`.
  static const String intersectionExpression =
      '${namespace}IntersectionExpression';

  /// `shnex:limit`.
  static const String limit = '${namespace}limit';

  /// `shnex:LimitExpression`.
  static const String limitExpression = '${namespace}LimitExpression';

  /// `shnex:ListExpression`.
  static const String listExpression = '${namespace}ListExpression';

  /// `shnex:matchAll`.
  static const String matchAll = '${namespace}matchAll';

  /// `shnex:MatchAllExpression`.
  static const String matchAllExpression = '${namespace}MatchAllExpression';

  /// `shnex:max`.
  static const String max = '${namespace}max';

  /// `shnex:MaxExpression`.
  static const String maxExpression = '${namespace}MaxExpression';

  /// `shnex:min`.
  static const String min = '${namespace}min';

  /// `shnex:MinExpression`.
  static const String minExpression = '${namespace}MinExpression';

  /// `shnex:nodes`.
  static const String nodes = '${namespace}nodes';

  /// `shnex:nodesMatching`.
  static const String nodesMatching = '${namespace}nodesMatching';

  /// `shnex:NodesMatchingExpression`.
  static const String nodesMatchingExpression =
      '${namespace}NodesMatchingExpression';

  /// `shnex:offset`.
  static const String offset = '${namespace}offset';

  /// `shnex:OffsetExpression`.
  static const String offsetExpression = '${namespace}OffsetExpression';

  /// `shnex:orderBy`.
  static const String orderBy = '${namespace}orderBy';

  /// `shnex:OrderByExpression`.
  static const String orderByExpression = '${namespace}OrderByExpression';

  /// `shnex:pathValues`.
  static const String pathValues = '${namespace}pathValues';

  /// `shnex:PathValuesExpression`.
  static const String pathValuesExpression = '${namespace}PathValuesExpression';

  /// `shnex:remove`.
  static const String remove = '${namespace}remove';

  /// `shnex:RemoveExpression`.
  static const String removeExpression = '${namespace}RemoveExpression';

  /// `shnex:sum`.
  static const String sum = '${namespace}sum';

  /// `shnex:SumExpression`.
  static const String sumExpression = '${namespace}SumExpression';

  /// `shnex:then`.
  static const String then = '${namespace}then';

  /// `shnex:var`.
  static const String var_ = '${namespace}var';

  /// `shnex:VarExpression`.
  static const String varExpression = '${namespace}VarExpression';
}

/// The `62` vocabulary term IRI strings defined in [ShnexIris] (excluding
/// [ShnexIris.namespace]).
const Set<String> kKnownShnexTermIris = <String>{
  ShnexIris.arg,
  ShnexIris.arg0,
  ShnexIris.arg1,
  ShnexIris.arg2,
  ShnexIris.arg3,
  ShnexIris.arg4,
  ShnexIris.arg5,
  ShnexIris.arg6,
  ShnexIris.arg7,
  ShnexIris.arg8,
  ShnexIris.arg9,
  ShnexIris.argExpression,
  ShnexIris.concat,
  ShnexIris.concatExpression,
  ShnexIris.conformsToShape,
  ShnexIris.count,
  ShnexIris.countExpression,
  ShnexIris.desc,
  ShnexIris.distinct,
  ShnexIris.distinctExpression,
  ShnexIris.else_,
  ShnexIris.emptyExpression,
  ShnexIris.exists,
  ShnexIris.existsExpression,
  ShnexIris.filterShape,
  ShnexIris.filterShapeExpression,
  ShnexIris.findFirst,
  ShnexIris.findFirstExpression,
  ShnexIris.flatMap,
  ShnexIris.flatMapExpression,
  ShnexIris.focusNode,
  ShnexIris.if_,
  ShnexIris.ifExpression,
  ShnexIris.instancesOf,
  ShnexIris.instancesOfExpression,
  ShnexIris.intersection,
  ShnexIris.intersectionExpression,
  ShnexIris.limit,
  ShnexIris.limitExpression,
  ShnexIris.listExpression,
  ShnexIris.matchAll,
  ShnexIris.matchAllExpression,
  ShnexIris.max,
  ShnexIris.maxExpression,
  ShnexIris.min,
  ShnexIris.minExpression,
  ShnexIris.nodes,
  ShnexIris.nodesMatching,
  ShnexIris.nodesMatchingExpression,
  ShnexIris.offset,
  ShnexIris.offsetExpression,
  ShnexIris.orderBy,
  ShnexIris.orderByExpression,
  ShnexIris.pathValues,
  ShnexIris.pathValuesExpression,
  ShnexIris.remove,
  ShnexIris.removeExpression,
  ShnexIris.sum,
  ShnexIris.sumExpression,
  ShnexIris.then,
  ShnexIris.var_,
  ShnexIris.varExpression,
};
