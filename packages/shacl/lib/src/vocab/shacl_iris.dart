/// Raw IRI string catalogs ([ShaclIris] and [OwlIris]) for W3C Shapes
/// Constraint Language (SHACL) 1.2 and OWL 2 ontology-import headers.
///
/// [ShaclIris] covers a closed single-namespace inventory of `253` `sh:*`
/// vocabulary terms (`254` `const String` constants including
/// [ShaclIris.namespace]): all `250` non-empty, non-hyphenated `sh:<localName>`
/// subjects in the W3C SHACL 1.2 vocabulary ontology plus the three Core §6.9
/// validation-report terms ([ShaclIris.classShapeAssignment],
/// [ShaclIris.nodeAssignmentCount], and [ShaclIris.assignment]).
///
/// Member names follow deterministic disambiguation rules that eliminate
/// case-only class/property collisions (`sh:Shape` -> [ShaclIris.classShape]
/// vs. `sh:shape` -> [ShaclIris.shape]), `sh:ConstraintComponent`
/// ([ShaclIris.constraintComponent]) vs. `sh:ClassConstraintComponent`
/// ([ShaclIris.classConstraintComponent]), `sh:namespace`
/// ([ShaclIris.namespace_]) vs. [ShaclIris.namespace], and Dart reserved words
/// ([ShaclIris.class_], [ShaclIris.in_], [ShaclIris.this_]).
library;

/// W3C Shapes Constraint Language (SHACL) 1.2 (`http://www.w3.org/ns/shacl#`)
/// raw IRI string catalog.
abstract final class ShaclIris {
  /// The W3C SHACL vocabulary namespace (`http://www.w3.org/ns/shacl#`).
  static const String namespace = 'http://www.w3.org/ns/shacl#';

  /// `sh:agentInstruction`.
  static const String agentInstruction = '${namespace}agentInstruction';

  /// `sh:alternativePath`.
  static const String alternativePath = '${namespace}alternativePath';

  /// `sh:and`.
  static const String and = '${namespace}and';

  /// `sh:AndConstraintComponent`.
  static const String andConstraintComponent =
      '${namespace}AndConstraintComponent';

  /// `sh:annotationProperty`.
  static const String annotationProperty = '${namespace}annotationProperty';

  /// `sh:annotationValue`.
  static const String annotationValue = '${namespace}annotationValue';

  /// `sh:annotationVarName`.
  static const String annotationVarName = '${namespace}annotationVarName';

  /// `sh:ask`.
  static const String ask = '${namespace}ask';

  /// `sh:assignment`.
  static const String assignment = '${namespace}assignment';

  /// `sh:bodyExpression`.
  static const String bodyExpression = '${namespace}bodyExpression';

  /// `sh:ByTypes`.
  static const String byTypes = '${namespace}ByTypes';

  /// `sh:AbstractResult`.
  static const String classAbstractResult = '${namespace}AbstractResult';

  /// `sh:ClassConstraintComponent`.
  static const String classConstraintComponent =
      '${namespace}ClassConstraintComponent';

  /// `sh:DataGraph`.
  static const String classDataGraph = '${namespace}DataGraph';

  /// `sh:Function`.
  static const String classFunction = '${namespace}Function';

  /// `sh:Graph`.
  static const String classGraph = '${namespace}Graph';

  /// `sh:InferenceGraph`.
  static const String classInferenceGraph = '${namespace}InferenceGraph';

  /// `sh:ListParameterExpression`.
  static const String classListParameterExpression =
      '${namespace}ListParameterExpression';

  /// `sh:ListParameterExpressionFunction`.
  static const String classListParameterExpressionFunction =
      '${namespace}ListParameterExpressionFunction';

  /// `sh:NamedParameterExpression`.
  static const String classNamedParameterExpression =
      '${namespace}NamedParameterExpression';

  /// `sh:NamedParameterExpressionFunction`.
  static const String classNamedParameterExpressionFunction =
      '${namespace}NamedParameterExpressionFunction';

  /// `sh:NodeExpression`.
  static const String classNodeExpression = '${namespace}NodeExpression';

  /// `sh:NodeExpressionFunction`.
  static const String classNodeExpressionFunction =
      '${namespace}NodeExpressionFunction';

  /// `sh:NodeKind`.
  static const String classNodeKind = '${namespace}NodeKind';

  /// `sh:NodeShape`.
  static const String classNodeShape = '${namespace}NodeShape';

  /// `sh:Parameter`.
  static const String classParameter = '${namespace}Parameter';

  /// `sh:Parameterizable`.
  static const String classParameterizable = '${namespace}Parameterizable';

  /// `sh:PrefixDeclaration`.
  static const String classPrefixDeclaration = '${namespace}PrefixDeclaration';

  /// `sh:PropertyGroup`.
  static const String classPropertyGroup = '${namespace}PropertyGroup';

  /// `sh:PropertyShape`.
  static const String classPropertyShape = '${namespace}PropertyShape';

  /// `sh:ResultAnnotation`.
  static const String classResultAnnotation = '${namespace}ResultAnnotation';

  /// `sh:Rule`.
  static const String classRule = '${namespace}Rule';

  /// `sh:RuleSet`.
  static const String classRuleSet = '${namespace}RuleSet';

  /// `sh:RulesGraph`.
  static const String classRulesGraph = '${namespace}RulesGraph';

  /// `sh:Severity`.
  static const String classSeverity = '${namespace}Severity';

  /// `sh:ShaclActivity`.
  static const String classShaclActivity = '${namespace}ShaclActivity';

  /// `sh:ShaclAgent`.
  static const String classShaclAgent = '${namespace}ShaclAgent';

  /// `sh:Shape`.
  static const String classShape = '${namespace}Shape';

  /// `sh:ShapeAssignment`.
  static const String classShapeAssignment = '${namespace}ShapeAssignment';

  /// `sh:ShapeClass`.
  static const String classShapeClass = '${namespace}ShapeClass';

  /// `sh:ShapesGraph`.
  static const String classShapesGraph = '${namespace}ShapesGraph';

  /// `sh:SPARQLAskExecutable`.
  static const String classSparqlAskExecutable =
      '${namespace}SPARQLAskExecutable';

  /// `sh:SPARQLAskValidator`.
  static const String classSparqlAskValidator =
      '${namespace}SPARQLAskValidator';

  /// `sh:SPARQLConstraint`.
  static const String classSparqlConstraint = '${namespace}SPARQLConstraint';

  /// `sh:SPARQLConstructExecutable`.
  static const String classSparqlConstructExecutable =
      '${namespace}SPARQLConstructExecutable';

  /// `sh:SPARQLDescribeExecutable`.
  static const String classSparqlDescribeExecutable =
      '${namespace}SPARQLDescribeExecutable';

  /// `sh:SPARQLExecutable`.
  static const String classSparqlExecutable = '${namespace}SPARQLExecutable';

  /// `sh:SPARQLFunction`.
  static const String classSparqlFunction = '${namespace}SPARQLFunction';

  /// `sh:SPARQLRule`.
  static const String classSparqlRule = '${namespace}SPARQLRule';

  /// `sh:SPARQLRuleTemplate`.
  static const String classSparqlRuleTemplate =
      '${namespace}SPARQLRuleTemplate';

  /// `sh:SPARQLSelectExecutable`.
  static const String classSparqlSelectExecutable =
      '${namespace}SPARQLSelectExecutable';

  /// `sh:SPARQLSelectValidator`.
  static const String classSparqlSelectValidator =
      '${namespace}SPARQLSelectValidator';

  /// `sh:SPARQLTarget`.
  static const String classSparqlTarget = '${namespace}SPARQLTarget';

  /// `sh:SPARQLTargetType`.
  static const String classSparqlTargetType = '${namespace}SPARQLTargetType';

  /// `sh:SPARQLUpdateExecutable`.
  static const String classSparqlUpdateExecutable =
      '${namespace}SPARQLUpdateExecutable';

  /// `sh:Target`.
  static const String classTarget = '${namespace}Target';

  /// `sh:TargetType`.
  static const String classTargetType = '${namespace}TargetType';

  /// `sh:TripleRule`.
  static const String classTripleRule = '${namespace}TripleRule';

  /// `sh:ValidationReport`.
  static const String classValidationReport = '${namespace}ValidationReport';

  /// `sh:ValidationResult`.
  static const String classValidationResult = '${namespace}ValidationResult';

  /// `sh:Validator`.
  static const String classValidator = '${namespace}Validator';

  /// `sh:class`.
  static const String class_ = '${namespace}class';

  /// `sh:closed`.
  static const String closed = '${namespace}closed';

  /// `sh:ClosedConstraintComponent`.
  static const String closedConstraintComponent =
      '${namespace}ClosedConstraintComponent';

  /// `sh:codeIdentifier`.
  static const String codeIdentifier = '${namespace}codeIdentifier';

  /// `sh:codeType`.
  static const String codeType = '${namespace}codeType';

  /// `sh:condition`.
  static const String condition = '${namespace}condition';

  /// `sh:conformanceDisallows`.
  static const String conformanceDisallows = '${namespace}conformanceDisallows';

  /// `sh:conforms`.
  static const String conforms = '${namespace}conforms';

  /// `sh:conformsToShapesGraph`.
  static const String conformsToShapesGraph =
      '${namespace}conformsToShapesGraph';

  /// `sh:ConstraintComponent`.
  static const String constraintComponent = '${namespace}ConstraintComponent';

  /// `sh:construct`.
  static const String construct = '${namespace}construct';

  /// `sh:dataGraph`.
  static const String dataGraph = '${namespace}dataGraph';

  /// `sh:datatype`.
  static const String datatype = '${namespace}datatype';

  /// `sh:DatatypeConstraintComponent`.
  static const String datatypeConstraintComponent =
      '${namespace}DatatypeConstraintComponent';

  /// `sh:deactivated`.
  static const String deactivated = '${namespace}deactivated';

  /// `sh:declare`.
  static const String declare = '${namespace}declare';

  /// `sh:defaultValue`.
  static const String defaultValue = '${namespace}defaultValue';

  /// `sh:describe`.
  static const String describe = '${namespace}describe';

  /// `sh:description`.
  static const String description = '${namespace}description';

  /// `sh:detail`.
  static const String detail = '${namespace}detail';

  /// `sh:disjoint`.
  static const String disjoint = '${namespace}disjoint';

  /// `sh:DisjointConstraintComponent`.
  static const String disjointConstraintComponent =
      '${namespace}DisjointConstraintComponent';

  /// `sh:entailment`.
  static const String entailment = '${namespace}entailment';

  /// `sh:equals`.
  static const String equals = '${namespace}equals';

  /// `sh:EqualsConstraintComponent`.
  static const String equalsConstraintComponent =
      '${namespace}EqualsConstraintComponent';

  /// `sh:expectedPredicate`.
  static const String expectedPredicate = '${namespace}expectedPredicate';

  /// `sh:expression`.
  static const String expression = '${namespace}expression';

  /// `sh:ExpressionConstraintComponent`.
  static const String expressionConstraintComponent =
      '${namespace}ExpressionConstraintComponent';

  /// `sh:filterShape`.
  static const String filterShape = '${namespace}filterShape';

  /// `sh:flags`.
  static const String flags = '${namespace}flags';

  /// `sh:focusNode`.
  static const String focusNode = '${namespace}focusNode';

  /// `sh:formalized`.
  static const String formalized = '${namespace}formalized';

  /// `sh:group`.
  static const String group = '${namespace}group';

  /// `sh:hasRule`.
  static const String hasRule = '${namespace}hasRule';

  /// `sh:hasValue`.
  static const String hasValue = '${namespace}hasValue';

  /// `sh:HasValueConstraintComponent`.
  static const String hasValueConstraintComponent =
      '${namespace}HasValueConstraintComponent';

  /// `sh:ignoredProperties`.
  static const String ignoredProperties = '${namespace}ignoredProperties';

  /// `sh:InConstraintComponent`.
  static const String inConstraintComponent =
      '${namespace}InConstraintComponent';

  /// `sh:in`.
  static const String in_ = '${namespace}in';

  /// `sh:includesRuleSet`.
  static const String includesRuleSet = '${namespace}includesRuleSet';

  /// `sh:incomplete`.
  static const String incomplete = '${namespace}incomplete';

  /// `sh:incompleteURIStart`.
  static const String incompleteUriStart = '${namespace}incompleteURIStart';

  /// `sh:intent`.
  static const String intent = '${namespace}intent';

  /// `sh:intersection`.
  static const String intersection = '${namespace}intersection';

  /// `sh:inversePath`.
  static const String inversePath = '${namespace}inversePath';

  /// `sh:IRIExpression`.
  static const String iriExpression = '${namespace}IRIExpression';

  /// `sh:keyParameter`.
  static const String keyParameter = '${namespace}keyParameter';

  /// `sh:labelTemplate`.
  static const String labelTemplate = '${namespace}labelTemplate';

  /// `sh:languageIn`.
  static const String languageIn = '${namespace}languageIn';

  /// `sh:LanguageInConstraintComponent`.
  static const String languageInConstraintComponent =
      '${namespace}LanguageInConstraintComponent';

  /// `sh:layer`.
  static const String layer = '${namespace}layer';

  /// `sh:lessThan`.
  static const String lessThan = '${namespace}lessThan';

  /// `sh:LessThanConstraintComponent`.
  static const String lessThanConstraintComponent =
      '${namespace}LessThanConstraintComponent';

  /// `sh:lessThanOrEquals`.
  static const String lessThanOrEquals = '${namespace}lessThanOrEquals';

  /// `sh:LessThanOrEqualsConstraintComponent`.
  static const String lessThanOrEqualsConstraintComponent =
      '${namespace}LessThanOrEqualsConstraintComponent';

  /// `sh:LiteralExpression`.
  static const String literalExpression = '${namespace}LiteralExpression';

  /// `sh:maxCount`.
  static const String maxCount = '${namespace}maxCount';

  /// `sh:MaxCountConstraintComponent`.
  static const String maxCountConstraintComponent =
      '${namespace}MaxCountConstraintComponent';

  /// `sh:maxExclusive`.
  static const String maxExclusive = '${namespace}maxExclusive';

  /// `sh:MaxExclusiveConstraintComponent`.
  static const String maxExclusiveConstraintComponent =
      '${namespace}MaxExclusiveConstraintComponent';

  /// `sh:maxInclusive`.
  static const String maxInclusive = '${namespace}maxInclusive';

  /// `sh:MaxInclusiveConstraintComponent`.
  static const String maxInclusiveConstraintComponent =
      '${namespace}MaxInclusiveConstraintComponent';

  /// `sh:maxLength`.
  static const String maxLength = '${namespace}maxLength';

  /// `sh:MaxLengthConstraintComponent`.
  static const String maxLengthConstraintComponent =
      '${namespace}MaxLengthConstraintComponent';

  /// `sh:maxListLength`.
  static const String maxListLength = '${namespace}maxListLength';

  /// `sh:MaxListLengthConstraintComponent`.
  static const String maxListLengthConstraintComponent =
      '${namespace}MaxListLengthConstraintComponent';

  /// `sh:memberShape`.
  static const String memberShape = '${namespace}memberShape';

  /// `sh:MemberShapeConstraintComponent`.
  static const String memberShapeConstraintComponent =
      '${namespace}MemberShapeConstraintComponent';

  /// `sh:message`.
  static const String message = '${namespace}message';

  /// `sh:minCount`.
  static const String minCount = '${namespace}minCount';

  /// `sh:MinCountConstraintComponent`.
  static const String minCountConstraintComponent =
      '${namespace}MinCountConstraintComponent';

  /// `sh:minExclusive`.
  static const String minExclusive = '${namespace}minExclusive';

  /// `sh:MinExclusiveConstraintComponent`.
  static const String minExclusiveConstraintComponent =
      '${namespace}MinExclusiveConstraintComponent';

  /// `sh:minInclusive`.
  static const String minInclusive = '${namespace}minInclusive';

  /// `sh:MinInclusiveConstraintComponent`.
  static const String minInclusiveConstraintComponent =
      '${namespace}MinInclusiveConstraintComponent';

  /// `sh:minLength`.
  static const String minLength = '${namespace}minLength';

  /// `sh:MinLengthConstraintComponent`.
  static const String minLengthConstraintComponent =
      '${namespace}MinLengthConstraintComponent';

  /// `sh:minListLength`.
  static const String minListLength = '${namespace}minListLength';

  /// `sh:MinListLengthConstraintComponent`.
  static const String minListLengthConstraintComponent =
      '${namespace}MinListLengthConstraintComponent';

  /// `sh:minus`.
  static const String minus = '${namespace}minus';

  /// `sh:name`.
  static const String name = '${namespace}name';

  /// `sh:namespace`.
  static const String namespace_ = '${namespace}namespace';

  /// `sh:node`.
  static const String node = '${namespace}node';

  /// `sh:nodeAssignmentCount`.
  static const String nodeAssignmentCount = '${namespace}nodeAssignmentCount';

  /// `sh:nodeByExpression`.
  static const String nodeByExpression = '${namespace}nodeByExpression';

  /// `sh:NodeByExpressionConstraintComponent`.
  static const String nodeByExpressionConstraintComponent =
      '${namespace}NodeByExpressionConstraintComponent';

  /// `sh:NodeConstraintComponent`.
  static const String nodeConstraintComponent =
      '${namespace}NodeConstraintComponent';

  /// `sh:nodeKind`.
  static const String nodeKind = '${namespace}nodeKind';

  /// `sh:BlankNode`.
  static const String nodeKindBlankNode = '${namespace}BlankNode';

  /// `sh:BlankNodeOrIRI`.
  static const String nodeKindBlankNodeOrIri = '${namespace}BlankNodeOrIRI';

  /// `sh:BlankNodeOrLiteral`.
  static const String nodeKindBlankNodeOrLiteral =
      '${namespace}BlankNodeOrLiteral';

  /// `sh:NodeKindConstraintComponent`.
  static const String nodeKindConstraintComponent =
      '${namespace}NodeKindConstraintComponent';

  /// `sh:IRI`.
  static const String nodeKindIri = '${namespace}IRI';

  /// `sh:IRIOrLiteral`.
  static const String nodeKindIriOrLiteral = '${namespace}IRIOrLiteral';

  /// `sh:Literal`.
  static const String nodeKindLiteral = '${namespace}Literal';

  /// `sh:TripleTerm`.
  static const String nodeKindTripleTerm = '${namespace}TripleTerm';

  /// `sh:nodeValidator`.
  static const String nodeValidator = '${namespace}nodeValidator';

  /// `sh:nodes`.
  static const String nodes = '${namespace}nodes';

  /// `sh:not`.
  static const String not = '${namespace}not';

  /// `sh:NotConstraintComponent`.
  static const String notConstraintComponent =
      '${namespace}NotConstraintComponent';

  /// `sh:object`.
  static const String object = '${namespace}object';

  /// `sh:oneOrMorePath`.
  static const String oneOrMorePath = '${namespace}oneOrMorePath';

  /// `sh:optional`.
  static const String optional = '${namespace}optional';

  /// `sh:or`.
  static const String or = '${namespace}or';

  /// `sh:OrConstraintComponent`.
  static const String orConstraintComponent =
      '${namespace}OrConstraintComponent';

  /// `sh:order`.
  static const String order = '${namespace}order';

  /// `sh:parameter`.
  static const String parameter = '${namespace}parameter';

  /// `sh:path`.
  static const String path = '${namespace}path';

  /// `sh:pattern`.
  static const String pattern = '${namespace}pattern';

  /// `sh:PatternConstraintComponent`.
  static const String patternConstraintComponent =
      '${namespace}PatternConstraintComponent';

  /// `sh:predicate`.
  static const String predicate = '${namespace}predicate';

  /// `sh:prefix`.
  static const String prefix = '${namespace}prefix';

  /// `sh:prefixes`.
  static const String prefixes = '${namespace}prefixes';

  /// `sh:property`.
  static const String property = '${namespace}property';

  /// `sh:PropertyConstraintComponent`.
  static const String propertyConstraintComponent =
      '${namespace}PropertyConstraintComponent';

  /// `sh:propertyValidator`.
  static const String propertyValidator = '${namespace}propertyValidator';

  /// `sh:qualifiedMaxCount`.
  static const String qualifiedMaxCount = '${namespace}qualifiedMaxCount';

  /// `sh:QualifiedMaxCountConstraintComponent`.
  static const String qualifiedMaxCountConstraintComponent =
      '${namespace}QualifiedMaxCountConstraintComponent';

  /// `sh:qualifiedMinCount`.
  static const String qualifiedMinCount = '${namespace}qualifiedMinCount';

  /// `sh:QualifiedMinCountConstraintComponent`.
  static const String qualifiedMinCountConstraintComponent =
      '${namespace}QualifiedMinCountConstraintComponent';

  /// `sh:qualifiedValueShape`.
  static const String qualifiedValueShape = '${namespace}qualifiedValueShape';

  /// `sh:qualifiedValueShapesDisjoint`.
  static const String qualifiedValueShapesDisjoint =
      '${namespace}qualifiedValueShapesDisjoint';

  /// `sh:reificationRequired`.
  static const String reificationRequired = '${namespace}reificationRequired';

  /// `sh:reifierShape`.
  static const String reifierShape = '${namespace}reifierShape';

  /// `sh:ReifierShapeConstraintComponent`.
  static const String reifierShapeConstraintComponent =
      '${namespace}ReifierShapeConstraintComponent';

  /// `sh:result`.
  static const String result = '${namespace}result';

  /// `sh:resultAnnotation`.
  static const String resultAnnotation = '${namespace}resultAnnotation';

  /// `sh:resultMessage`.
  static const String resultMessage = '${namespace}resultMessage';

  /// `sh:resultPath`.
  static const String resultPath = '${namespace}resultPath';

  /// `sh:resultSeverity`.
  static const String resultSeverity = '${namespace}resultSeverity';

  /// `sh:returnType`.
  static const String returnType = '${namespace}returnType';

  /// `sh:rootClass`.
  static const String rootClass = '${namespace}rootClass';

  /// `sh:RootClassConstraintComponent`.
  static const String rootClassConstraintComponent =
      '${namespace}RootClassConstraintComponent';

  /// `sh:rule`.
  static const String rule = '${namespace}rule';

  /// `sh:ruleProcessor`.
  static const String ruleProcessor = '${namespace}ruleProcessor';

  /// `sh:RulesEntailment`.
  static const String rulesEntailment = '${namespace}RulesEntailment';

  /// `sh:runOnce`.
  static const String runOnce = '${namespace}runOnce';

  /// `sh:select`.
  static const String select = '${namespace}select';

  /// `sh:SelectExpression`.
  static const String selectExpression = '${namespace}SelectExpression';

  /// `sh:severity`.
  static const String severity = '${namespace}severity';

  /// `sh:Debug`.
  static const String severityDebug = '${namespace}Debug';

  /// `sh:Info`.
  static const String severityInfo = '${namespace}Info';

  /// `sh:Trace`.
  static const String severityTrace = '${namespace}Trace';

  /// `sh:Violation`.
  static const String severityViolation = '${namespace}Violation';

  /// `sh:Warning`.
  static const String severityWarning = '${namespace}Warning';

  /// `sh:shape`.
  static const String shape = '${namespace}shape';

  /// `sh:shapesGraph`.
  static const String shapesGraph = '${namespace}shapesGraph';

  /// `sh:shapesGraphWellFormed`.
  static const String shapesGraphWellFormed =
      '${namespace}shapesGraphWellFormed';

  /// `sh:singleLine`.
  static const String singleLine = '${namespace}singleLine';

  /// `sh:SingleLineConstraintComponent`.
  static const String singleLineConstraintComponent =
      '${namespace}SingleLineConstraintComponent';

  /// `sh:someValue`.
  static const String someValue = '${namespace}someValue';

  /// `sh:SomeValueConstraintComponent`.
  static const String someValueConstraintComponent =
      '${namespace}SomeValueConstraintComponent';

  /// `sh:sourceConstraint`.
  static const String sourceConstraint = '${namespace}sourceConstraint';

  /// `sh:sourceConstraintComponent`.
  static const String sourceConstraintComponent =
      '${namespace}sourceConstraintComponent';

  /// `sh:sourceRule`.
  static const String sourceRule = '${namespace}sourceRule';

  /// `sh:sourceShape`.
  static const String sourceShape = '${namespace}sourceShape';

  /// `sh:sparql`.
  static const String sparql = '${namespace}sparql';

  /// `sh:SPARQLConstraintComponent`.
  static const String sparqlConstraintComponent =
      '${namespace}SPARQLConstraintComponent';

  /// `sh:sparqlExpr`.
  static const String sparqlExpr = '${namespace}sparqlExpr';

  /// `sh:SPARQLExprExpression`.
  static const String sparqlExprExpression = '${namespace}SPARQLExprExpression';

  /// `sh:subject`.
  static const String subject = '${namespace}subject';

  /// `sh:subsetOf`.
  static const String subsetOf = '${namespace}subsetOf';

  /// `sh:SubsetOfConstraintComponent`.
  static const String subsetOfConstraintComponent =
      '${namespace}SubsetOfConstraintComponent';

  /// `sh:suggestedShapesGraph`.
  static const String suggestedShapesGraph = '${namespace}suggestedShapesGraph';

  /// `sh:target`.
  static const String target = '${namespace}target';

  /// `sh:targetClass`.
  static const String targetClass = '${namespace}targetClass';

  /// `sh:targetNode`.
  static const String targetNode = '${namespace}targetNode';

  /// `sh:targetObjectsOf`.
  static const String targetObjectsOf = '${namespace}targetObjectsOf';

  /// `sh:targetSubjectsOf`.
  static const String targetSubjectsOf = '${namespace}targetSubjectsOf';

  /// `sh:targetWhere`.
  static const String targetWhere = '${namespace}targetWhere';

  /// `sh:tempTriple`.
  static const String tempTriple = '${namespace}tempTriple';

  /// `sh:this`.
  static const String this_ = '${namespace}this';

  /// `sh:TripleTermExpression`.
  static const String tripleTermExpression = '${namespace}TripleTermExpression';

  /// `sh:union`.
  static const String union = '${namespace}union';

  /// `sh:uniqueLang`.
  static const String uniqueLang = '${namespace}uniqueLang';

  /// `sh:UniqueLangConstraintComponent`.
  static const String uniqueLangConstraintComponent =
      '${namespace}UniqueLangConstraintComponent';

  /// `sh:uniqueMembers`.
  static const String uniqueMembers = '${namespace}uniqueMembers';

  /// `sh:UniqueMembersConstraintComponent`.
  static const String uniqueMembersConstraintComponent =
      '${namespace}UniqueMembersConstraintComponent';

  /// `sh:uniqueValuesFor`.
  static const String uniqueValuesFor = '${namespace}uniqueValuesFor';

  /// `sh:UniqueValuesForConstraintComponent`.
  static const String uniqueValuesForConstraintComponent =
      '${namespace}UniqueValuesForConstraintComponent';

  /// `sh:unit`.
  static const String unit = '${namespace}unit';

  /// `sh:update`.
  static const String update = '${namespace}update';

  /// `sh:usedDataGraph`.
  static const String usedDataGraph = '${namespace}usedDataGraph';

  /// `sh:usedRulesGraph`.
  static const String usedRulesGraph = '${namespace}usedRulesGraph';

  /// `sh:usedShapesGraph`.
  static const String usedShapesGraph = '${namespace}usedShapesGraph';

  /// `sh:validator`.
  static const String validator = '${namespace}validator';

  /// `sh:value`.
  static const String value = '${namespace}value';

  /// `sh:values`.
  static const String values = '${namespace}values';

  /// `sh:xone`.
  static const String xone = '${namespace}xone';

  /// `sh:XoneConstraintComponent`.
  static const String xoneConstraintComponent =
      '${namespace}XoneConstraintComponent';

  /// `sh:zeroOrMorePath`.
  static const String zeroOrMorePath = '${namespace}zeroOrMorePath';

  /// `sh:zeroOrOnePath`.
  static const String zeroOrOnePath = '${namespace}zeroOrOnePath';
}

/// Minimal W3C OWL 2 (`http://www.w3.org/2002/07/owl#`) ontology-header IRI
/// string catalog used by SHACL 1.2 Core §6.1 `owl:imports` assembly.
abstract final class OwlIris {
  /// The W3C OWL 2 vocabulary namespace (`http://www.w3.org/2002/07/owl#`).
  static const String namespace = 'http://www.w3.org/2002/07/owl#';

  /// `owl:Ontology`.
  static const String ontology = '${namespace}Ontology';

  /// `owl:imports`.
  static const String imports = '${namespace}imports';

  /// `owl:versionIRI`.
  static const String versionIri = '${namespace}versionIRI';

  /// `owl:incompatibleWith`.
  static const String incompatibleWith = '${namespace}incompatibleWith';
}

/// Package-internal closed set of all `253` known `sh:*` vocabulary term IRIs.
const Set<String> kKnownShaclTermIris = <String>{
  ShaclIris.agentInstruction,
  ShaclIris.alternativePath,
  ShaclIris.and,
  ShaclIris.andConstraintComponent,
  ShaclIris.annotationProperty,
  ShaclIris.annotationValue,
  ShaclIris.annotationVarName,
  ShaclIris.ask,
  ShaclIris.assignment,
  ShaclIris.bodyExpression,
  ShaclIris.byTypes,
  ShaclIris.classAbstractResult,
  ShaclIris.classConstraintComponent,
  ShaclIris.classDataGraph,
  ShaclIris.classFunction,
  ShaclIris.classGraph,
  ShaclIris.classInferenceGraph,
  ShaclIris.classListParameterExpression,
  ShaclIris.classListParameterExpressionFunction,
  ShaclIris.classNamedParameterExpression,
  ShaclIris.classNamedParameterExpressionFunction,
  ShaclIris.classNodeExpression,
  ShaclIris.classNodeExpressionFunction,
  ShaclIris.classNodeKind,
  ShaclIris.classNodeShape,
  ShaclIris.classParameter,
  ShaclIris.classParameterizable,
  ShaclIris.classPrefixDeclaration,
  ShaclIris.classPropertyGroup,
  ShaclIris.classPropertyShape,
  ShaclIris.classResultAnnotation,
  ShaclIris.classRule,
  ShaclIris.classRuleSet,
  ShaclIris.classRulesGraph,
  ShaclIris.classSeverity,
  ShaclIris.classShaclActivity,
  ShaclIris.classShaclAgent,
  ShaclIris.classShape,
  ShaclIris.classShapeAssignment,
  ShaclIris.classShapeClass,
  ShaclIris.classShapesGraph,
  ShaclIris.classSparqlAskExecutable,
  ShaclIris.classSparqlAskValidator,
  ShaclIris.classSparqlConstraint,
  ShaclIris.classSparqlConstructExecutable,
  ShaclIris.classSparqlDescribeExecutable,
  ShaclIris.classSparqlExecutable,
  ShaclIris.classSparqlFunction,
  ShaclIris.classSparqlRule,
  ShaclIris.classSparqlRuleTemplate,
  ShaclIris.classSparqlSelectExecutable,
  ShaclIris.classSparqlSelectValidator,
  ShaclIris.classSparqlTarget,
  ShaclIris.classSparqlTargetType,
  ShaclIris.classSparqlUpdateExecutable,
  ShaclIris.classTarget,
  ShaclIris.classTargetType,
  ShaclIris.classTripleRule,
  ShaclIris.classValidationReport,
  ShaclIris.classValidationResult,
  ShaclIris.classValidator,
  ShaclIris.class_,
  ShaclIris.closed,
  ShaclIris.closedConstraintComponent,
  ShaclIris.codeIdentifier,
  ShaclIris.codeType,
  ShaclIris.condition,
  ShaclIris.conformanceDisallows,
  ShaclIris.conforms,
  ShaclIris.conformsToShapesGraph,
  ShaclIris.constraintComponent,
  ShaclIris.construct,
  ShaclIris.dataGraph,
  ShaclIris.datatype,
  ShaclIris.datatypeConstraintComponent,
  ShaclIris.deactivated,
  ShaclIris.declare,
  ShaclIris.defaultValue,
  ShaclIris.describe,
  ShaclIris.description,
  ShaclIris.detail,
  ShaclIris.disjoint,
  ShaclIris.disjointConstraintComponent,
  ShaclIris.entailment,
  ShaclIris.equals,
  ShaclIris.equalsConstraintComponent,
  ShaclIris.expectedPredicate,
  ShaclIris.expression,
  ShaclIris.expressionConstraintComponent,
  ShaclIris.filterShape,
  ShaclIris.flags,
  ShaclIris.focusNode,
  ShaclIris.formalized,
  ShaclIris.group,
  ShaclIris.hasRule,
  ShaclIris.hasValue,
  ShaclIris.hasValueConstraintComponent,
  ShaclIris.ignoredProperties,
  ShaclIris.inConstraintComponent,
  ShaclIris.in_,
  ShaclIris.includesRuleSet,
  ShaclIris.incomplete,
  ShaclIris.incompleteUriStart,
  ShaclIris.intent,
  ShaclIris.intersection,
  ShaclIris.inversePath,
  ShaclIris.iriExpression,
  ShaclIris.keyParameter,
  ShaclIris.labelTemplate,
  ShaclIris.languageIn,
  ShaclIris.languageInConstraintComponent,
  ShaclIris.layer,
  ShaclIris.lessThan,
  ShaclIris.lessThanConstraintComponent,
  ShaclIris.lessThanOrEquals,
  ShaclIris.lessThanOrEqualsConstraintComponent,
  ShaclIris.literalExpression,
  ShaclIris.maxCount,
  ShaclIris.maxCountConstraintComponent,
  ShaclIris.maxExclusive,
  ShaclIris.maxExclusiveConstraintComponent,
  ShaclIris.maxInclusive,
  ShaclIris.maxInclusiveConstraintComponent,
  ShaclIris.maxLength,
  ShaclIris.maxLengthConstraintComponent,
  ShaclIris.maxListLength,
  ShaclIris.maxListLengthConstraintComponent,
  ShaclIris.memberShape,
  ShaclIris.memberShapeConstraintComponent,
  ShaclIris.message,
  ShaclIris.minCount,
  ShaclIris.minCountConstraintComponent,
  ShaclIris.minExclusive,
  ShaclIris.minExclusiveConstraintComponent,
  ShaclIris.minInclusive,
  ShaclIris.minInclusiveConstraintComponent,
  ShaclIris.minLength,
  ShaclIris.minLengthConstraintComponent,
  ShaclIris.minListLength,
  ShaclIris.minListLengthConstraintComponent,
  ShaclIris.minus,
  ShaclIris.name,
  ShaclIris.namespace_,
  ShaclIris.node,
  ShaclIris.nodeAssignmentCount,
  ShaclIris.nodeByExpression,
  ShaclIris.nodeByExpressionConstraintComponent,
  ShaclIris.nodeConstraintComponent,
  ShaclIris.nodeKind,
  ShaclIris.nodeKindBlankNode,
  ShaclIris.nodeKindBlankNodeOrIri,
  ShaclIris.nodeKindBlankNodeOrLiteral,
  ShaclIris.nodeKindConstraintComponent,
  ShaclIris.nodeKindIri,
  ShaclIris.nodeKindIriOrLiteral,
  ShaclIris.nodeKindLiteral,
  ShaclIris.nodeKindTripleTerm,
  ShaclIris.nodeValidator,
  ShaclIris.nodes,
  ShaclIris.not,
  ShaclIris.notConstraintComponent,
  ShaclIris.object,
  ShaclIris.oneOrMorePath,
  ShaclIris.optional,
  ShaclIris.or,
  ShaclIris.orConstraintComponent,
  ShaclIris.order,
  ShaclIris.parameter,
  ShaclIris.path,
  ShaclIris.pattern,
  ShaclIris.patternConstraintComponent,
  ShaclIris.predicate,
  ShaclIris.prefix,
  ShaclIris.prefixes,
  ShaclIris.property,
  ShaclIris.propertyConstraintComponent,
  ShaclIris.propertyValidator,
  ShaclIris.qualifiedMaxCount,
  ShaclIris.qualifiedMaxCountConstraintComponent,
  ShaclIris.qualifiedMinCount,
  ShaclIris.qualifiedMinCountConstraintComponent,
  ShaclIris.qualifiedValueShape,
  ShaclIris.qualifiedValueShapesDisjoint,
  ShaclIris.reificationRequired,
  ShaclIris.reifierShape,
  ShaclIris.reifierShapeConstraintComponent,
  ShaclIris.result,
  ShaclIris.resultAnnotation,
  ShaclIris.resultMessage,
  ShaclIris.resultPath,
  ShaclIris.resultSeverity,
  ShaclIris.returnType,
  ShaclIris.rootClass,
  ShaclIris.rootClassConstraintComponent,
  ShaclIris.rule,
  ShaclIris.ruleProcessor,
  ShaclIris.rulesEntailment,
  ShaclIris.runOnce,
  ShaclIris.select,
  ShaclIris.selectExpression,
  ShaclIris.severity,
  ShaclIris.severityDebug,
  ShaclIris.severityInfo,
  ShaclIris.severityTrace,
  ShaclIris.severityViolation,
  ShaclIris.severityWarning,
  ShaclIris.shape,
  ShaclIris.shapesGraph,
  ShaclIris.shapesGraphWellFormed,
  ShaclIris.singleLine,
  ShaclIris.singleLineConstraintComponent,
  ShaclIris.someValue,
  ShaclIris.someValueConstraintComponent,
  ShaclIris.sourceConstraint,
  ShaclIris.sourceConstraintComponent,
  ShaclIris.sourceRule,
  ShaclIris.sourceShape,
  ShaclIris.sparql,
  ShaclIris.sparqlConstraintComponent,
  ShaclIris.sparqlExpr,
  ShaclIris.sparqlExprExpression,
  ShaclIris.subject,
  ShaclIris.subsetOf,
  ShaclIris.subsetOfConstraintComponent,
  ShaclIris.suggestedShapesGraph,
  ShaclIris.target,
  ShaclIris.targetClass,
  ShaclIris.targetNode,
  ShaclIris.targetObjectsOf,
  ShaclIris.targetSubjectsOf,
  ShaclIris.targetWhere,
  ShaclIris.tempTriple,
  ShaclIris.this_,
  ShaclIris.tripleTermExpression,
  ShaclIris.union,
  ShaclIris.uniqueLang,
  ShaclIris.uniqueLangConstraintComponent,
  ShaclIris.uniqueMembers,
  ShaclIris.uniqueMembersConstraintComponent,
  ShaclIris.uniqueValuesFor,
  ShaclIris.uniqueValuesForConstraintComponent,
  ShaclIris.unit,
  ShaclIris.update,
  ShaclIris.usedDataGraph,
  ShaclIris.usedRulesGraph,
  ShaclIris.usedShapesGraph,
  ShaclIris.validator,
  ShaclIris.value,
  ShaclIris.values,
  ShaclIris.xone,
  ShaclIris.xoneConstraintComponent,
  ShaclIris.zeroOrMorePath,
  ShaclIris.zeroOrOnePath,
};
