/// Pre-parsed [IriTerm] vocabulary catalogs ([Shacl] and [Owl]) corresponding
/// 1:1 to every vocabulary term in [ShaclIris] and [OwlIris].
///
/// Each `static final` field parses its canonical IRI string lazily on first
/// access (omitting namespace-prefix strings) so unused SHACL 1.2 vocabulary
/// terms incur zero startup allocation cost.
library;

import 'package:rdf_dart/rdf_dart.dart';

import 'shacl_iris.dart';

/// W3C Shapes Constraint Language (SHACL) 1.2 (`http://www.w3.org/ns/shacl#`)
/// lazy [IriTerm] vocabulary catalog.
abstract final class Shacl {
  /// `sh:agentInstruction`.
  static final IriTerm agentInstruction = IriTerm.parse(
    ShaclIris.agentInstruction,
  );

  /// `sh:alternativePath`.
  static final IriTerm alternativePath = IriTerm.parse(
    ShaclIris.alternativePath,
  );

  /// `sh:and`.
  static final IriTerm and = IriTerm.parse(ShaclIris.and);

  /// `sh:AndConstraintComponent`.
  static final IriTerm andConstraintComponent = IriTerm.parse(
    ShaclIris.andConstraintComponent,
  );

  /// `sh:annotationProperty`.
  static final IriTerm annotationProperty = IriTerm.parse(
    ShaclIris.annotationProperty,
  );

  /// `sh:annotationValue`.
  static final IriTerm annotationValue = IriTerm.parse(
    ShaclIris.annotationValue,
  );

  /// `sh:annotationVarName`.
  static final IriTerm annotationVarName = IriTerm.parse(
    ShaclIris.annotationVarName,
  );

  /// `sh:ask`.
  static final IriTerm ask = IriTerm.parse(ShaclIris.ask);

  /// `sh:assignment`.
  static final IriTerm assignment = IriTerm.parse(ShaclIris.assignment);

  /// `sh:bodyExpression`.
  static final IriTerm bodyExpression = IriTerm.parse(ShaclIris.bodyExpression);

  /// `sh:ByTypes`.
  static final IriTerm byTypes = IriTerm.parse(ShaclIris.byTypes);

  /// `sh:AbstractResult`.
  static final IriTerm classAbstractResult = IriTerm.parse(
    ShaclIris.classAbstractResult,
  );

  /// `sh:ClassConstraintComponent`.
  static final IriTerm classConstraintComponent = IriTerm.parse(
    ShaclIris.classConstraintComponent,
  );

  /// `sh:DataGraph`.
  static final IriTerm classDataGraph = IriTerm.parse(ShaclIris.classDataGraph);

  /// `sh:Function`.
  static final IriTerm classFunction = IriTerm.parse(ShaclIris.classFunction);

  /// `sh:Graph`.
  static final IriTerm classGraph = IriTerm.parse(ShaclIris.classGraph);

  /// `sh:InferenceGraph`.
  static final IriTerm classInferenceGraph = IriTerm.parse(
    ShaclIris.classInferenceGraph,
  );

  /// `sh:ListParameterExpression`.
  static final IriTerm classListParameterExpression = IriTerm.parse(
    ShaclIris.classListParameterExpression,
  );

  /// `sh:ListParameterExpressionFunction`.
  static final IriTerm classListParameterExpressionFunction = IriTerm.parse(
    ShaclIris.classListParameterExpressionFunction,
  );

  /// `sh:NamedParameterExpression`.
  static final IriTerm classNamedParameterExpression = IriTerm.parse(
    ShaclIris.classNamedParameterExpression,
  );

  /// `sh:NamedParameterExpressionFunction`.
  static final IriTerm classNamedParameterExpressionFunction = IriTerm.parse(
    ShaclIris.classNamedParameterExpressionFunction,
  );

  /// `sh:NodeExpression`.
  static final IriTerm classNodeExpression = IriTerm.parse(
    ShaclIris.classNodeExpression,
  );

  /// `sh:NodeExpressionFunction`.
  static final IriTerm classNodeExpressionFunction = IriTerm.parse(
    ShaclIris.classNodeExpressionFunction,
  );

  /// `sh:NodeKind`.
  static final IriTerm classNodeKind = IriTerm.parse(ShaclIris.classNodeKind);

  /// `sh:NodeShape`.
  static final IriTerm classNodeShape = IriTerm.parse(ShaclIris.classNodeShape);

  /// `sh:Parameter`.
  static final IriTerm classParameter = IriTerm.parse(ShaclIris.classParameter);

  /// `sh:Parameterizable`.
  static final IriTerm classParameterizable = IriTerm.parse(
    ShaclIris.classParameterizable,
  );

  /// `sh:PrefixDeclaration`.
  static final IriTerm classPrefixDeclaration = IriTerm.parse(
    ShaclIris.classPrefixDeclaration,
  );

  /// `sh:PropertyGroup`.
  static final IriTerm classPropertyGroup = IriTerm.parse(
    ShaclIris.classPropertyGroup,
  );

  /// `sh:PropertyShape`.
  static final IriTerm classPropertyShape = IriTerm.parse(
    ShaclIris.classPropertyShape,
  );

  /// `sh:ResultAnnotation`.
  static final IriTerm classResultAnnotation = IriTerm.parse(
    ShaclIris.classResultAnnotation,
  );

  /// `sh:Rule`.
  static final IriTerm classRule = IriTerm.parse(ShaclIris.classRule);

  /// `sh:RuleSet`.
  static final IriTerm classRuleSet = IriTerm.parse(ShaclIris.classRuleSet);

  /// `sh:RulesGraph`.
  static final IriTerm classRulesGraph = IriTerm.parse(
    ShaclIris.classRulesGraph,
  );

  /// `sh:Severity`.
  static final IriTerm classSeverity = IriTerm.parse(ShaclIris.classSeverity);

  /// `sh:ShaclActivity`.
  static final IriTerm classShaclActivity = IriTerm.parse(
    ShaclIris.classShaclActivity,
  );

  /// `sh:ShaclAgent`.
  static final IriTerm classShaclAgent = IriTerm.parse(
    ShaclIris.classShaclAgent,
  );

  /// `sh:Shape`.
  static final IriTerm classShape = IriTerm.parse(ShaclIris.classShape);

  /// `sh:ShapeAssignment`.
  static final IriTerm classShapeAssignment = IriTerm.parse(
    ShaclIris.classShapeAssignment,
  );

  /// `sh:ShapeClass`.
  static final IriTerm classShapeClass = IriTerm.parse(
    ShaclIris.classShapeClass,
  );

  /// `sh:ShapesGraph`.
  static final IriTerm classShapesGraph = IriTerm.parse(
    ShaclIris.classShapesGraph,
  );

  /// `sh:SPARQLAskExecutable`.
  static final IriTerm classSparqlAskExecutable = IriTerm.parse(
    ShaclIris.classSparqlAskExecutable,
  );

  /// `sh:SPARQLAskValidator`.
  static final IriTerm classSparqlAskValidator = IriTerm.parse(
    ShaclIris.classSparqlAskValidator,
  );

  /// `sh:SPARQLConstraint`.
  static final IriTerm classSparqlConstraint = IriTerm.parse(
    ShaclIris.classSparqlConstraint,
  );

  /// `sh:SPARQLConstructExecutable`.
  static final IriTerm classSparqlConstructExecutable = IriTerm.parse(
    ShaclIris.classSparqlConstructExecutable,
  );

  /// `sh:SPARQLDescribeExecutable`.
  static final IriTerm classSparqlDescribeExecutable = IriTerm.parse(
    ShaclIris.classSparqlDescribeExecutable,
  );

  /// `sh:SPARQLExecutable`.
  static final IriTerm classSparqlExecutable = IriTerm.parse(
    ShaclIris.classSparqlExecutable,
  );

  /// `sh:SPARQLFunction`.
  static final IriTerm classSparqlFunction = IriTerm.parse(
    ShaclIris.classSparqlFunction,
  );

  /// `sh:SPARQLRule`.
  static final IriTerm classSparqlRule = IriTerm.parse(
    ShaclIris.classSparqlRule,
  );

  /// `sh:SPARQLRuleTemplate`.
  static final IriTerm classSparqlRuleTemplate = IriTerm.parse(
    ShaclIris.classSparqlRuleTemplate,
  );

  /// `sh:SPARQLSelectExecutable`.
  static final IriTerm classSparqlSelectExecutable = IriTerm.parse(
    ShaclIris.classSparqlSelectExecutable,
  );

  /// `sh:SPARQLSelectValidator`.
  static final IriTerm classSparqlSelectValidator = IriTerm.parse(
    ShaclIris.classSparqlSelectValidator,
  );

  /// `sh:SPARQLTarget`.
  static final IriTerm classSparqlTarget = IriTerm.parse(
    ShaclIris.classSparqlTarget,
  );

  /// `sh:SPARQLTargetType`.
  static final IriTerm classSparqlTargetType = IriTerm.parse(
    ShaclIris.classSparqlTargetType,
  );

  /// `sh:SPARQLUpdateExecutable`.
  static final IriTerm classSparqlUpdateExecutable = IriTerm.parse(
    ShaclIris.classSparqlUpdateExecutable,
  );

  /// `sh:Target`.
  static final IriTerm classTarget = IriTerm.parse(ShaclIris.classTarget);

  /// `sh:TargetType`.
  static final IriTerm classTargetType = IriTerm.parse(
    ShaclIris.classTargetType,
  );

  /// `sh:TripleRule`.
  static final IriTerm classTripleRule = IriTerm.parse(
    ShaclIris.classTripleRule,
  );

  /// `sh:ValidationReport`.
  static final IriTerm classValidationReport = IriTerm.parse(
    ShaclIris.classValidationReport,
  );

  /// `sh:ValidationResult`.
  static final IriTerm classValidationResult = IriTerm.parse(
    ShaclIris.classValidationResult,
  );

  /// `sh:Validator`.
  static final IriTerm classValidator = IriTerm.parse(ShaclIris.classValidator);

  /// `sh:class`.
  static final IriTerm class_ = IriTerm.parse(ShaclIris.class_);

  /// `sh:closed`.
  static final IriTerm closed = IriTerm.parse(ShaclIris.closed);

  /// `sh:ClosedConstraintComponent`.
  static final IriTerm closedConstraintComponent = IriTerm.parse(
    ShaclIris.closedConstraintComponent,
  );

  /// `sh:codeIdentifier`.
  static final IriTerm codeIdentifier = IriTerm.parse(ShaclIris.codeIdentifier);

  /// `sh:codeType`.
  static final IriTerm codeType = IriTerm.parse(ShaclIris.codeType);

  /// `sh:condition`.
  static final IriTerm condition = IriTerm.parse(ShaclIris.condition);

  /// `sh:conformanceDisallows`.
  static final IriTerm conformanceDisallows = IriTerm.parse(
    ShaclIris.conformanceDisallows,
  );

  /// `sh:conforms`.
  static final IriTerm conforms = IriTerm.parse(ShaclIris.conforms);

  /// `sh:conformsToShapesGraph`.
  static final IriTerm conformsToShapesGraph = IriTerm.parse(
    ShaclIris.conformsToShapesGraph,
  );

  /// `sh:ConstraintComponent`.
  static final IriTerm constraintComponent = IriTerm.parse(
    ShaclIris.constraintComponent,
  );

  /// `sh:construct`.
  static final IriTerm construct = IriTerm.parse(ShaclIris.construct);

  /// `sh:dataGraph`.
  static final IriTerm dataGraph = IriTerm.parse(ShaclIris.dataGraph);

  /// `sh:datatype`.
  static final IriTerm datatype = IriTerm.parse(ShaclIris.datatype);

  /// `sh:DatatypeConstraintComponent`.
  static final IriTerm datatypeConstraintComponent = IriTerm.parse(
    ShaclIris.datatypeConstraintComponent,
  );

  /// `sh:deactivated`.
  static final IriTerm deactivated = IriTerm.parse(ShaclIris.deactivated);

  /// `sh:declare`.
  static final IriTerm declare = IriTerm.parse(ShaclIris.declare);

  /// `sh:defaultValue`.
  static final IriTerm defaultValue = IriTerm.parse(ShaclIris.defaultValue);

  /// `sh:describe`.
  static final IriTerm describe = IriTerm.parse(ShaclIris.describe);

  /// `sh:description`.
  static final IriTerm description = IriTerm.parse(ShaclIris.description);

  /// `sh:detail`.
  static final IriTerm detail = IriTerm.parse(ShaclIris.detail);

  /// `sh:disjoint`.
  static final IriTerm disjoint = IriTerm.parse(ShaclIris.disjoint);

  /// `sh:DisjointConstraintComponent`.
  static final IriTerm disjointConstraintComponent = IriTerm.parse(
    ShaclIris.disjointConstraintComponent,
  );

  /// `sh:entailment`.
  static final IriTerm entailment = IriTerm.parse(ShaclIris.entailment);

  /// `sh:equals`.
  static final IriTerm equals = IriTerm.parse(ShaclIris.equals);

  /// `sh:EqualsConstraintComponent`.
  static final IriTerm equalsConstraintComponent = IriTerm.parse(
    ShaclIris.equalsConstraintComponent,
  );

  /// `sh:expectedPredicate`.
  static final IriTerm expectedPredicate = IriTerm.parse(
    ShaclIris.expectedPredicate,
  );

  /// `sh:expression`.
  static final IriTerm expression = IriTerm.parse(ShaclIris.expression);

  /// `sh:ExpressionConstraintComponent`.
  static final IriTerm expressionConstraintComponent = IriTerm.parse(
    ShaclIris.expressionConstraintComponent,
  );

  /// `sh:filterShape`.
  static final IriTerm filterShape = IriTerm.parse(ShaclIris.filterShape);

  /// `sh:flags`.
  static final IriTerm flags = IriTerm.parse(ShaclIris.flags);

  /// `sh:focusNode`.
  static final IriTerm focusNode = IriTerm.parse(ShaclIris.focusNode);

  /// `sh:formalized`.
  static final IriTerm formalized = IriTerm.parse(ShaclIris.formalized);

  /// `sh:group`.
  static final IriTerm group = IriTerm.parse(ShaclIris.group);

  /// `sh:hasRule`.
  static final IriTerm hasRule = IriTerm.parse(ShaclIris.hasRule);

  /// `sh:hasValue`.
  static final IriTerm hasValue = IriTerm.parse(ShaclIris.hasValue);

  /// `sh:HasValueConstraintComponent`.
  static final IriTerm hasValueConstraintComponent = IriTerm.parse(
    ShaclIris.hasValueConstraintComponent,
  );

  /// `sh:ignoredProperties`.
  static final IriTerm ignoredProperties = IriTerm.parse(
    ShaclIris.ignoredProperties,
  );

  /// `sh:InConstraintComponent`.
  static final IriTerm inConstraintComponent = IriTerm.parse(
    ShaclIris.inConstraintComponent,
  );

  /// `sh:in`.
  static final IriTerm in_ = IriTerm.parse(ShaclIris.in_);

  /// `sh:includesRuleSet`.
  static final IriTerm includesRuleSet = IriTerm.parse(
    ShaclIris.includesRuleSet,
  );

  /// `sh:incomplete`.
  static final IriTerm incomplete = IriTerm.parse(ShaclIris.incomplete);

  /// `sh:incompleteURIStart`.
  static final IriTerm incompleteUriStart = IriTerm.parse(
    ShaclIris.incompleteUriStart,
  );

  /// `sh:intent`.
  static final IriTerm intent = IriTerm.parse(ShaclIris.intent);

  /// `sh:intersection`.
  static final IriTerm intersection = IriTerm.parse(ShaclIris.intersection);

  /// `sh:inversePath`.
  static final IriTerm inversePath = IriTerm.parse(ShaclIris.inversePath);

  /// `sh:IRIExpression`.
  static final IriTerm iriExpression = IriTerm.parse(ShaclIris.iriExpression);

  /// `sh:keyParameter`.
  static final IriTerm keyParameter = IriTerm.parse(ShaclIris.keyParameter);

  /// `sh:labelTemplate`.
  static final IriTerm labelTemplate = IriTerm.parse(ShaclIris.labelTemplate);

  /// `sh:languageIn`.
  static final IriTerm languageIn = IriTerm.parse(ShaclIris.languageIn);

  /// `sh:LanguageInConstraintComponent`.
  static final IriTerm languageInConstraintComponent = IriTerm.parse(
    ShaclIris.languageInConstraintComponent,
  );

  /// `sh:layer`.
  static final IriTerm layer = IriTerm.parse(ShaclIris.layer);

  /// `sh:lessThan`.
  static final IriTerm lessThan = IriTerm.parse(ShaclIris.lessThan);

  /// `sh:LessThanConstraintComponent`.
  static final IriTerm lessThanConstraintComponent = IriTerm.parse(
    ShaclIris.lessThanConstraintComponent,
  );

  /// `sh:lessThanOrEquals`.
  static final IriTerm lessThanOrEquals = IriTerm.parse(
    ShaclIris.lessThanOrEquals,
  );

  /// `sh:LessThanOrEqualsConstraintComponent`.
  static final IriTerm lessThanOrEqualsConstraintComponent = IriTerm.parse(
    ShaclIris.lessThanOrEqualsConstraintComponent,
  );

  /// `sh:LiteralExpression`.
  static final IriTerm literalExpression = IriTerm.parse(
    ShaclIris.literalExpression,
  );

  /// `sh:maxCount`.
  static final IriTerm maxCount = IriTerm.parse(ShaclIris.maxCount);

  /// `sh:MaxCountConstraintComponent`.
  static final IriTerm maxCountConstraintComponent = IriTerm.parse(
    ShaclIris.maxCountConstraintComponent,
  );

  /// `sh:maxExclusive`.
  static final IriTerm maxExclusive = IriTerm.parse(ShaclIris.maxExclusive);

  /// `sh:MaxExclusiveConstraintComponent`.
  static final IriTerm maxExclusiveConstraintComponent = IriTerm.parse(
    ShaclIris.maxExclusiveConstraintComponent,
  );

  /// `sh:maxInclusive`.
  static final IriTerm maxInclusive = IriTerm.parse(ShaclIris.maxInclusive);

  /// `sh:MaxInclusiveConstraintComponent`.
  static final IriTerm maxInclusiveConstraintComponent = IriTerm.parse(
    ShaclIris.maxInclusiveConstraintComponent,
  );

  /// `sh:maxLength`.
  static final IriTerm maxLength = IriTerm.parse(ShaclIris.maxLength);

  /// `sh:MaxLengthConstraintComponent`.
  static final IriTerm maxLengthConstraintComponent = IriTerm.parse(
    ShaclIris.maxLengthConstraintComponent,
  );

  /// `sh:maxListLength`.
  static final IriTerm maxListLength = IriTerm.parse(ShaclIris.maxListLength);

  /// `sh:MaxListLengthConstraintComponent`.
  static final IriTerm maxListLengthConstraintComponent = IriTerm.parse(
    ShaclIris.maxListLengthConstraintComponent,
  );

  /// `sh:memberShape`.
  static final IriTerm memberShape = IriTerm.parse(ShaclIris.memberShape);

  /// `sh:MemberShapeConstraintComponent`.
  static final IriTerm memberShapeConstraintComponent = IriTerm.parse(
    ShaclIris.memberShapeConstraintComponent,
  );

  /// `sh:message`.
  static final IriTerm message = IriTerm.parse(ShaclIris.message);

  /// `sh:minCount`.
  static final IriTerm minCount = IriTerm.parse(ShaclIris.minCount);

  /// `sh:MinCountConstraintComponent`.
  static final IriTerm minCountConstraintComponent = IriTerm.parse(
    ShaclIris.minCountConstraintComponent,
  );

  /// `sh:minExclusive`.
  static final IriTerm minExclusive = IriTerm.parse(ShaclIris.minExclusive);

  /// `sh:MinExclusiveConstraintComponent`.
  static final IriTerm minExclusiveConstraintComponent = IriTerm.parse(
    ShaclIris.minExclusiveConstraintComponent,
  );

  /// `sh:minInclusive`.
  static final IriTerm minInclusive = IriTerm.parse(ShaclIris.minInclusive);

  /// `sh:MinInclusiveConstraintComponent`.
  static final IriTerm minInclusiveConstraintComponent = IriTerm.parse(
    ShaclIris.minInclusiveConstraintComponent,
  );

  /// `sh:minLength`.
  static final IriTerm minLength = IriTerm.parse(ShaclIris.minLength);

  /// `sh:MinLengthConstraintComponent`.
  static final IriTerm minLengthConstraintComponent = IriTerm.parse(
    ShaclIris.minLengthConstraintComponent,
  );

  /// `sh:minListLength`.
  static final IriTerm minListLength = IriTerm.parse(ShaclIris.minListLength);

  /// `sh:MinListLengthConstraintComponent`.
  static final IriTerm minListLengthConstraintComponent = IriTerm.parse(
    ShaclIris.minListLengthConstraintComponent,
  );

  /// `sh:minus`.
  static final IriTerm minus = IriTerm.parse(ShaclIris.minus);

  /// `sh:name`.
  static final IriTerm name = IriTerm.parse(ShaclIris.name);

  /// `sh:namespace`.
  static final IriTerm namespace_ = IriTerm.parse(ShaclIris.namespace_);

  /// `sh:node`.
  static final IriTerm node = IriTerm.parse(ShaclIris.node);

  /// `sh:nodeAssignmentCount`.
  static final IriTerm nodeAssignmentCount = IriTerm.parse(
    ShaclIris.nodeAssignmentCount,
  );

  /// `sh:nodeByExpression`.
  static final IriTerm nodeByExpression = IriTerm.parse(
    ShaclIris.nodeByExpression,
  );

  /// `sh:NodeByExpressionConstraintComponent`.
  static final IriTerm nodeByExpressionConstraintComponent = IriTerm.parse(
    ShaclIris.nodeByExpressionConstraintComponent,
  );

  /// `sh:NodeConstraintComponent`.
  static final IriTerm nodeConstraintComponent = IriTerm.parse(
    ShaclIris.nodeConstraintComponent,
  );

  /// `sh:nodeKind`.
  static final IriTerm nodeKind = IriTerm.parse(ShaclIris.nodeKind);

  /// `sh:BlankNode`.
  static final IriTerm nodeKindBlankNode = IriTerm.parse(
    ShaclIris.nodeKindBlankNode,
  );

  /// `sh:BlankNodeOrIRI`.
  static final IriTerm nodeKindBlankNodeOrIri = IriTerm.parse(
    ShaclIris.nodeKindBlankNodeOrIri,
  );

  /// `sh:BlankNodeOrLiteral`.
  static final IriTerm nodeKindBlankNodeOrLiteral = IriTerm.parse(
    ShaclIris.nodeKindBlankNodeOrLiteral,
  );

  /// `sh:NodeKindConstraintComponent`.
  static final IriTerm nodeKindConstraintComponent = IriTerm.parse(
    ShaclIris.nodeKindConstraintComponent,
  );

  /// `sh:IRI`.
  static final IriTerm nodeKindIri = IriTerm.parse(ShaclIris.nodeKindIri);

  /// `sh:IRIOrLiteral`.
  static final IriTerm nodeKindIriOrLiteral = IriTerm.parse(
    ShaclIris.nodeKindIriOrLiteral,
  );

  /// `sh:Literal`.
  static final IriTerm nodeKindLiteral = IriTerm.parse(
    ShaclIris.nodeKindLiteral,
  );

  /// `sh:TripleTerm`.
  static final IriTerm nodeKindTripleTerm = IriTerm.parse(
    ShaclIris.nodeKindTripleTerm,
  );

  /// `sh:nodeValidator`.
  static final IriTerm nodeValidator = IriTerm.parse(ShaclIris.nodeValidator);

  /// `sh:nodes`.
  static final IriTerm nodes = IriTerm.parse(ShaclIris.nodes);

  /// `sh:not`.
  static final IriTerm not = IriTerm.parse(ShaclIris.not);

  /// `sh:NotConstraintComponent`.
  static final IriTerm notConstraintComponent = IriTerm.parse(
    ShaclIris.notConstraintComponent,
  );

  /// `sh:object`.
  static final IriTerm object = IriTerm.parse(ShaclIris.object);

  /// `sh:oneOrMorePath`.
  static final IriTerm oneOrMorePath = IriTerm.parse(ShaclIris.oneOrMorePath);

  /// `sh:optional`.
  static final IriTerm optional = IriTerm.parse(ShaclIris.optional);

  /// `sh:or`.
  static final IriTerm or = IriTerm.parse(ShaclIris.or);

  /// `sh:OrConstraintComponent`.
  static final IriTerm orConstraintComponent = IriTerm.parse(
    ShaclIris.orConstraintComponent,
  );

  /// `sh:order`.
  static final IriTerm order = IriTerm.parse(ShaclIris.order);

  /// `sh:parameter`.
  static final IriTerm parameter = IriTerm.parse(ShaclIris.parameter);

  /// `sh:path`.
  static final IriTerm path = IriTerm.parse(ShaclIris.path);

  /// `sh:pattern`.
  static final IriTerm pattern = IriTerm.parse(ShaclIris.pattern);

  /// `sh:PatternConstraintComponent`.
  static final IriTerm patternConstraintComponent = IriTerm.parse(
    ShaclIris.patternConstraintComponent,
  );

  /// `sh:predicate`.
  static final IriTerm predicate = IriTerm.parse(ShaclIris.predicate);

  /// `sh:prefix`.
  static final IriTerm prefix = IriTerm.parse(ShaclIris.prefix);

  /// `sh:prefixes`.
  static final IriTerm prefixes = IriTerm.parse(ShaclIris.prefixes);

  /// `sh:property`.
  static final IriTerm property = IriTerm.parse(ShaclIris.property);

  /// `sh:PropertyConstraintComponent`.
  static final IriTerm propertyConstraintComponent = IriTerm.parse(
    ShaclIris.propertyConstraintComponent,
  );

  /// `sh:propertyValidator`.
  static final IriTerm propertyValidator = IriTerm.parse(
    ShaclIris.propertyValidator,
  );

  /// `sh:qualifiedMaxCount`.
  static final IriTerm qualifiedMaxCount = IriTerm.parse(
    ShaclIris.qualifiedMaxCount,
  );

  /// `sh:QualifiedMaxCountConstraintComponent`.
  static final IriTerm qualifiedMaxCountConstraintComponent = IriTerm.parse(
    ShaclIris.qualifiedMaxCountConstraintComponent,
  );

  /// `sh:qualifiedMinCount`.
  static final IriTerm qualifiedMinCount = IriTerm.parse(
    ShaclIris.qualifiedMinCount,
  );

  /// `sh:QualifiedMinCountConstraintComponent`.
  static final IriTerm qualifiedMinCountConstraintComponent = IriTerm.parse(
    ShaclIris.qualifiedMinCountConstraintComponent,
  );

  /// `sh:qualifiedValueShape`.
  static final IriTerm qualifiedValueShape = IriTerm.parse(
    ShaclIris.qualifiedValueShape,
  );

  /// `sh:qualifiedValueShapesDisjoint`.
  static final IriTerm qualifiedValueShapesDisjoint = IriTerm.parse(
    ShaclIris.qualifiedValueShapesDisjoint,
  );

  /// `sh:reificationRequired`.
  static final IriTerm reificationRequired = IriTerm.parse(
    ShaclIris.reificationRequired,
  );

  /// `sh:reifierShape`.
  static final IriTerm reifierShape = IriTerm.parse(ShaclIris.reifierShape);

  /// `sh:ReifierShapeConstraintComponent`.
  static final IriTerm reifierShapeConstraintComponent = IriTerm.parse(
    ShaclIris.reifierShapeConstraintComponent,
  );

  /// `sh:result`.
  static final IriTerm result = IriTerm.parse(ShaclIris.result);

  /// `sh:resultAnnotation`.
  static final IriTerm resultAnnotation = IriTerm.parse(
    ShaclIris.resultAnnotation,
  );

  /// `sh:resultMessage`.
  static final IriTerm resultMessage = IriTerm.parse(ShaclIris.resultMessage);

  /// `sh:resultPath`.
  static final IriTerm resultPath = IriTerm.parse(ShaclIris.resultPath);

  /// `sh:resultSeverity`.
  static final IriTerm resultSeverity = IriTerm.parse(ShaclIris.resultSeverity);

  /// `sh:returnType`.
  static final IriTerm returnType = IriTerm.parse(ShaclIris.returnType);

  /// `sh:rootClass`.
  static final IriTerm rootClass = IriTerm.parse(ShaclIris.rootClass);

  /// `sh:RootClassConstraintComponent`.
  static final IriTerm rootClassConstraintComponent = IriTerm.parse(
    ShaclIris.rootClassConstraintComponent,
  );

  /// `sh:rule`.
  static final IriTerm rule = IriTerm.parse(ShaclIris.rule);

  /// `sh:ruleProcessor`.
  static final IriTerm ruleProcessor = IriTerm.parse(ShaclIris.ruleProcessor);

  /// `sh:RulesEntailment`.
  static final IriTerm rulesEntailment = IriTerm.parse(
    ShaclIris.rulesEntailment,
  );

  /// `sh:runOnce`.
  static final IriTerm runOnce = IriTerm.parse(ShaclIris.runOnce);

  /// `sh:select`.
  static final IriTerm select = IriTerm.parse(ShaclIris.select);

  /// `sh:SelectExpression`.
  static final IriTerm selectExpression = IriTerm.parse(
    ShaclIris.selectExpression,
  );

  /// `sh:severity`.
  static final IriTerm severity = IriTerm.parse(ShaclIris.severity);

  /// `sh:Debug`.
  static final IriTerm severityDebug = IriTerm.parse(ShaclIris.severityDebug);

  /// `sh:Info`.
  static final IriTerm severityInfo = IriTerm.parse(ShaclIris.severityInfo);

  /// `sh:Trace`.
  static final IriTerm severityTrace = IriTerm.parse(ShaclIris.severityTrace);

  /// `sh:Violation`.
  static final IriTerm severityViolation = IriTerm.parse(
    ShaclIris.severityViolation,
  );

  /// `sh:Warning`.
  static final IriTerm severityWarning = IriTerm.parse(
    ShaclIris.severityWarning,
  );

  /// `sh:shape`.
  static final IriTerm shape = IriTerm.parse(ShaclIris.shape);

  /// `sh:shapesGraph`.
  static final IriTerm shapesGraph = IriTerm.parse(ShaclIris.shapesGraph);

  /// `sh:shapesGraphWellFormed`.
  static final IriTerm shapesGraphWellFormed = IriTerm.parse(
    ShaclIris.shapesGraphWellFormed,
  );

  /// `sh:singleLine`.
  static final IriTerm singleLine = IriTerm.parse(ShaclIris.singleLine);

  /// `sh:SingleLineConstraintComponent`.
  static final IriTerm singleLineConstraintComponent = IriTerm.parse(
    ShaclIris.singleLineConstraintComponent,
  );

  /// `sh:someValue`.
  static final IriTerm someValue = IriTerm.parse(ShaclIris.someValue);

  /// `sh:SomeValueConstraintComponent`.
  static final IriTerm someValueConstraintComponent = IriTerm.parse(
    ShaclIris.someValueConstraintComponent,
  );

  /// `sh:sourceConstraint`.
  static final IriTerm sourceConstraint = IriTerm.parse(
    ShaclIris.sourceConstraint,
  );

  /// `sh:sourceConstraintComponent`.
  static final IriTerm sourceConstraintComponent = IriTerm.parse(
    ShaclIris.sourceConstraintComponent,
  );

  /// `sh:sourceRule`.
  static final IriTerm sourceRule = IriTerm.parse(ShaclIris.sourceRule);

  /// `sh:sourceShape`.
  static final IriTerm sourceShape = IriTerm.parse(ShaclIris.sourceShape);

  /// `sh:sparql`.
  static final IriTerm sparql = IriTerm.parse(ShaclIris.sparql);

  /// `sh:SPARQLConstraintComponent`.
  static final IriTerm sparqlConstraintComponent = IriTerm.parse(
    ShaclIris.sparqlConstraintComponent,
  );

  /// `sh:sparqlExpr`.
  static final IriTerm sparqlExpr = IriTerm.parse(ShaclIris.sparqlExpr);

  /// `sh:SPARQLExprExpression`.
  static final IriTerm sparqlExprExpression = IriTerm.parse(
    ShaclIris.sparqlExprExpression,
  );

  /// `sh:subject`.
  static final IriTerm subject = IriTerm.parse(ShaclIris.subject);

  /// `sh:subsetOf`.
  static final IriTerm subsetOf = IriTerm.parse(ShaclIris.subsetOf);

  /// `sh:SubsetOfConstraintComponent`.
  static final IriTerm subsetOfConstraintComponent = IriTerm.parse(
    ShaclIris.subsetOfConstraintComponent,
  );

  /// `sh:suggestedShapesGraph`.
  static final IriTerm suggestedShapesGraph = IriTerm.parse(
    ShaclIris.suggestedShapesGraph,
  );

  /// `sh:target`.
  static final IriTerm target = IriTerm.parse(ShaclIris.target);

  /// `sh:targetClass`.
  static final IriTerm targetClass = IriTerm.parse(ShaclIris.targetClass);

  /// `sh:targetNode`.
  static final IriTerm targetNode = IriTerm.parse(ShaclIris.targetNode);

  /// `sh:targetObjectsOf`.
  static final IriTerm targetObjectsOf = IriTerm.parse(
    ShaclIris.targetObjectsOf,
  );

  /// `sh:targetSubjectsOf`.
  static final IriTerm targetSubjectsOf = IriTerm.parse(
    ShaclIris.targetSubjectsOf,
  );

  /// `sh:targetWhere`.
  static final IriTerm targetWhere = IriTerm.parse(ShaclIris.targetWhere);

  /// `sh:tempTriple`.
  static final IriTerm tempTriple = IriTerm.parse(ShaclIris.tempTriple);

  /// `sh:this`.
  static final IriTerm this_ = IriTerm.parse(ShaclIris.this_);

  /// `sh:TripleTermExpression`.
  static final IriTerm tripleTermExpression = IriTerm.parse(
    ShaclIris.tripleTermExpression,
  );

  /// `sh:union`.
  static final IriTerm union = IriTerm.parse(ShaclIris.union);

  /// `sh:uniqueLang`.
  static final IriTerm uniqueLang = IriTerm.parse(ShaclIris.uniqueLang);

  /// `sh:UniqueLangConstraintComponent`.
  static final IriTerm uniqueLangConstraintComponent = IriTerm.parse(
    ShaclIris.uniqueLangConstraintComponent,
  );

  /// `sh:uniqueMembers`.
  static final IriTerm uniqueMembers = IriTerm.parse(ShaclIris.uniqueMembers);

  /// `sh:UniqueMembersConstraintComponent`.
  static final IriTerm uniqueMembersConstraintComponent = IriTerm.parse(
    ShaclIris.uniqueMembersConstraintComponent,
  );

  /// `sh:uniqueValuesFor`.
  static final IriTerm uniqueValuesFor = IriTerm.parse(
    ShaclIris.uniqueValuesFor,
  );

  /// `sh:UniqueValuesForConstraintComponent`.
  static final IriTerm uniqueValuesForConstraintComponent = IriTerm.parse(
    ShaclIris.uniqueValuesForConstraintComponent,
  );

  /// `sh:unit`.
  static final IriTerm unit = IriTerm.parse(ShaclIris.unit);

  /// `sh:update`.
  static final IriTerm update = IriTerm.parse(ShaclIris.update);

  /// `sh:usedDataGraph`.
  static final IriTerm usedDataGraph = IriTerm.parse(ShaclIris.usedDataGraph);

  /// `sh:usedRulesGraph`.
  static final IriTerm usedRulesGraph = IriTerm.parse(ShaclIris.usedRulesGraph);

  /// `sh:usedShapesGraph`.
  static final IriTerm usedShapesGraph = IriTerm.parse(
    ShaclIris.usedShapesGraph,
  );

  /// `sh:validator`.
  static final IriTerm validator = IriTerm.parse(ShaclIris.validator);

  /// `sh:value`.
  static final IriTerm value = IriTerm.parse(ShaclIris.value);

  /// `sh:values`.
  static final IriTerm values = IriTerm.parse(ShaclIris.values);

  /// `sh:xone`.
  static final IriTerm xone = IriTerm.parse(ShaclIris.xone);

  /// `sh:XoneConstraintComponent`.
  static final IriTerm xoneConstraintComponent = IriTerm.parse(
    ShaclIris.xoneConstraintComponent,
  );

  /// `sh:zeroOrMorePath`.
  static final IriTerm zeroOrMorePath = IriTerm.parse(ShaclIris.zeroOrMorePath);

  /// `sh:zeroOrOnePath`.
  static final IriTerm zeroOrOnePath = IriTerm.parse(ShaclIris.zeroOrOnePath);
}

/// Minimal W3C OWL 2 (`http://www.w3.org/2002/07/owl#`) lazy [IriTerm]
/// ontology-header catalog used by SHACL 1.2 Core §6.1 `owl:imports` assembly.
abstract final class Owl {
  /// `owl:Ontology`.
  static final IriTerm ontology = IriTerm.parse(OwlIris.ontology);

  /// `owl:imports`.
  static final IriTerm imports = IriTerm.parse(OwlIris.imports);

  /// `owl:versionIRI`.
  static final IriTerm versionIri = IriTerm.parse(OwlIris.versionIri);

  /// `owl:incompatibleWith`.
  static final IriTerm incompatibleWith = IriTerm.parse(
    OwlIris.incompatibleWith,
  );
}
