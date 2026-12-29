import 'package:rdf_dart/rdf_dart.dart';
import 'package:shacl/shacl.dart';
import 'package:shacl/src/diagnostics.dart';
import 'package:shacl/src/kernel/sparql_term_algebra.dart';
import 'package:shacl/src/kernel/xpath_regex.dart';
import 'package:shacl/src/model/shacl_ast.dart';
import 'package:shacl/src/model/validation_report.dart';
import 'package:shacl/src/vocab/shacl_iris.dart';
import 'package:shacl/src/vocab/shnex_iris.dart';
import 'package:shacl/src/vocab/sparql_expr_iris.dart';
import 'package:test/test.dart';

void main() {
  group('SHACL & OWL Vocabularies and Quotas', () {
    test('exposes collision-free 253-term Shacl/ShaclIris and Owl/OwlIris catalogs', () {
      expect(ShaclIris.namespace, 'http://www.w3.org/ns/shacl#');
      expect(kKnownShaclTermIris.length, 253);
      expect(
        kKnownShaclTermIris.every((u) => u.startsWith(ShaclIris.namespace)),
        isTrue,
      );

      // Verify collision-resolution invariants across classes, components,
      // properties, and Dart reserved words.
      expect(Shacl.classShape.value, 'http://www.w3.org/ns/shacl#Shape');
      expect(Shacl.shape.value, 'http://www.w3.org/ns/shacl#shape');
      expect(
        Shacl.classShapeClass.value,
        'http://www.w3.org/ns/shacl#ShapeClass',
      );
      expect(
        Shacl.classDataGraph.value,
        'http://www.w3.org/ns/shacl#DataGraph',
      );
      expect(Shacl.dataGraph.value, 'http://www.w3.org/ns/shacl#dataGraph');
      expect(Shacl.classSeverity.value, 'http://www.w3.org/ns/shacl#Severity');
      expect(Shacl.severity.value, 'http://www.w3.org/ns/shacl#severity');
      expect(
        Shacl.constraintComponent.value,
        'http://www.w3.org/ns/shacl#ConstraintComponent',
      );
      expect(
        Shacl.classConstraintComponent.value,
        'http://www.w3.org/ns/shacl#ClassConstraintComponent',
      );
      expect(Shacl.namespace_.value, 'http://www.w3.org/ns/shacl#namespace');
      expect(Shacl.class_.value, 'http://www.w3.org/ns/shacl#class');
      expect(Shacl.in_.value, 'http://www.w3.org/ns/shacl#in');
      expect(Shacl.this_.value, 'http://www.w3.org/ns/shacl#this');
      expect(Shacl.returnType.value, 'http://www.w3.org/ns/shacl#returnType');
      expect(
        Shacl.incompleteUriStart.value,
        'http://www.w3.org/ns/shacl#incompleteURIStart',
      );
      expect(Shacl.byTypes.value, 'http://www.w3.org/ns/shacl#ByTypes');
      expect(
        Shacl.rulesEntailment.value,
        'http://www.w3.org/ns/shacl#RulesEntailment',
      );
      expect(
        Shacl.classShapeAssignment.value,
        'http://www.w3.org/ns/shacl#ShapeAssignment',
      );
      expect(
        Shacl.nodeAssignmentCount.value,
        'http://www.w3.org/ns/shacl#nodeAssignmentCount',
      );
      expect(Shacl.assignment.value, 'http://www.w3.org/ns/shacl#assignment');
      expect(
        Shacl.severityViolation.value,
        'http://www.w3.org/ns/shacl#Violation',
      );
      expect(Shacl.severityDebug.value, 'http://www.w3.org/ns/shacl#Debug');
      expect(Shacl.severityTrace.value, 'http://www.w3.org/ns/shacl#Trace');
      expect(
        Shacl.nodeKindTripleTerm.value,
        'http://www.w3.org/ns/shacl#TripleTerm',
      );
      expect(
        Shacl.iriExpression.value,
        'http://www.w3.org/ns/shacl#IRIExpression',
      );
      expect(
        Shacl.literalExpression.value,
        'http://www.w3.org/ns/shacl#LiteralExpression',
      );

      expect(OwlIris.namespace, 'http://www.w3.org/2002/07/owl#');
      expect(Owl.ontology.value, 'http://www.w3.org/2002/07/owl#Ontology');
      expect(Owl.imports.value, 'http://www.w3.org/2002/07/owl#imports');
      expect(Owl.versionIri.value, 'http://www.w3.org/2002/07/owl#versionIRI');
      expect(
        Owl.incompatibleWith.value,
        'http://www.w3.org/2002/07/owl#incompatibleWith',
      );
    });

    test('exposes collision-free 62-term Shnex/ShnexIris and 77-term SparqlExpr/SparqlExprIris catalogs', () {
      expect(ShnexIris.namespace, 'http://www.w3.org/ns/shacl-node-expr#');
      expect(kKnownShnexTermIris.length, 62);
      expect(
        kKnownShnexTermIris.every((u) => u.startsWith(ShnexIris.namespace)),
        isTrue,
      );
      expect(Shnex.arg.value, 'http://www.w3.org/ns/shacl-node-expr#arg');
      expect(
        Shnex.argExpression.value,
        'http://www.w3.org/ns/shacl-node-expr#ArgExpression',
      );
      expect(Shnex.if_.value, 'http://www.w3.org/ns/shacl-node-expr#if');
      expect(Shnex.else_.value, 'http://www.w3.org/ns/shacl-node-expr#else');
      expect(Shnex.var_.value, 'http://www.w3.org/ns/shacl-node-expr#var');
      expect(
        Shnex.flatMapExpression.value,
        'http://www.w3.org/ns/shacl-node-expr#FlatMapExpression',
      );
      expect(
        Shnex.emptyExpression.value,
        'http://www.w3.org/ns/shacl-node-expr#EmptyExpression',
      );
      expect(
        Shnex.conformsToShape.value,
        'http://www.w3.org/ns/shacl-node-expr#conformsToShape',
      );

      expect(SparqlExprIris.namespace, 'http://www.w3.org/ns/sparql#');
      expect(kKnownSparqlExprTermIris.length, 77);
      expect(
        kKnownSparqlExprTermIris.every(
          (u) => u.startsWith(SparqlExprIris.namespace),
        ),
        isTrue,
      );
      expect(SparqlExpr.if_.value, 'http://www.w3.org/ns/sparql#if');
      expect(SparqlExpr.isIri.value, 'http://www.w3.org/ns/sparql#isIRI');
      expect(SparqlExpr.isUri.value, 'http://www.w3.org/ns/sparql#isURI');
      expect(
        SparqlExpr.unaryMinus.value,
        'http://www.w3.org/ns/sparql#unary-minus',
      );
      expect(
        SparqlExpr.unaryPlus.value,
        'http://www.w3.org/ns/sparql#unary-plus',
      );
      expect(
        SparqlExpr.notEquals.value,
        'http://www.w3.org/ns/sparql#not-equals',
      );
      expect(
        SparqlExpr.greaterThanOrEqual.value,
        'http://www.w3.org/ns/sparql#greater-than-or-equal',
      );
      expect(
        SparqlExpr.lessThanOrEqual.value,
        'http://www.w3.org/ns/sparql#less-than-or-equal',
      );
      expect(
        SparqlExpr.logicalAnd.value,
        'http://www.w3.org/ns/sparql#logical-and',
      );
      expect(
        SparqlExpr.logicalOr.value,
        'http://www.w3.org/ns/sparql#logical-or',
      );
      expect(
        SparqlExpr.logicalNot.value,
        'http://www.w3.org/ns/sparql#logical-not',
      );
      expect(
        SparqlExpr.encodeForUri.value,
        'http://www.w3.org/ns/sparql#encode-for-uri',
      );
      expect(SparqlExpr.sha512.value, 'http://www.w3.org/ns/sparql#sha512');
    });

    test('enforces ShaclQuotas > 0 ceilings and ShaclSeverity unmodifiable presets', () {
      expect(ShaclQuotas.defaults.maxImports, 64);
      expect(ShaclQuotas.untrusted.maxImports, 16);
      expect(
        ShaclQuotas.defaults.copyWith(maxImports: 32).maxImports,
        equals(32),
      );

      expect(() => ShaclQuotas(maxImports: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxImportDepth: -1), throwsRangeError);
      expect(() => ShaclQuotas(maxTotalShapesTriples: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxCompileDepth: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxRegexPatternLength: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxRegexStates: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxRegexInputLength: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxListLength: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxActiveRecursionDepth: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxEvaluationSteps: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxValidationResults: 0), throwsRangeError);
      expect(() => ShaclQuotas(maxEntailedTriples: 0), throwsRangeError);
      expect(
        () => ShaclQuotas.defaults.copyWith(maxRegexStates: 0),
        throwsRangeError,
      );

      expect(ShaclSeverity.defaultDisallowed, <ShaclSeverity>{
        ShaclSeverity.violation,
        ShaclSeverity.warning,
        ShaclSeverity.info,
      });
      expect(ShaclSeverity.violationsOnly, <ShaclSeverity>{
        ShaclSeverity.violation,
      });
      expect(
        () => ShaclSeverity.defaultDisallowed.add(ShaclSeverity.debug),
        throwsUnsupportedError,
      );
      expect(
        () => ShaclSeverity.violationsOnly.clear(),
        throwsUnsupportedError,
      );
    });
  });

  group('SPARQL 1.2 §17.3 Term Algebra', () {
    test('preserves > 2^53 - 1 precision and single-step decimal -> float promotion', () {
      final intA = Literal.typed('9007199254740992', Xsd.integer);
      final intB = Literal.typed('9007199254740993', Xsd.integer);
      final decB = Literal.typed('9007199254740993.00', Xsd.decimal);
      expect(compareSparqlTerms(intA, intB), SparqlCompareOutcome.less);
      expect(compareSparqlTerms(intB, decB), SparqlCompareOutcome.equal);

      // Single-step binary32 midpoint promotion: 16777206.5000000001 rounds to
      // 16777207.0f in a single step, whereas binary64 -> binary32 double-rounds
      // to 16777206.0f.
      final stickyDec = Literal.typed('16777206.5000000001', Xsd.decimal);
      final floatTarget = Literal.typed('1.6777207E7', Xsd.float);
      expect(
        compareSparqlTerms(stickyDec, floatTarget),
        SparqlCompareOutcome.equal,
      );

      // float vs float (-0.0 == +0.0, NaN unorderedNaN vs numeric and
      // incomparable vs non-numeric).
      final negZeroF = Literal.typed('-0.0E0', Xsd.float);
      final posZeroF = Literal.typed('0.0E0', Xsd.float);
      final nanF = Literal.typed('NaN', Xsd.float);
      expect(
        compareSparqlTerms(negZeroF, posZeroF),
        SparqlCompareOutcome.equal,
      );
      expect(
        compareSparqlTerms(nanF, posZeroF),
        SparqlCompareOutcome.unorderedNaN,
      );
      expect(
        CompiledRangeBound.fromTerm(nanF).compareLeftValue(posZeroF),
        SparqlCompareOutcome.unorderedNaN,
      );
      expect(
        compareSparqlTerms(nanF, Literal.string('abc')),
        SparqlCompareOutcome.incomparable,
      );
      expect(
        CompiledRangeBound.fromTerm(nanF).compareLeftValue(Literal.string('x')),
        SparqlCompareOutcome.incomparable,
      );
      expect(evaluateSparqlOrder(nanF, posZeroF, SparqlOrderOp.lt), isFalse);
      expect(evaluateSparqlOrder(nanF, posZeroF, SparqlOrderOp.gte), isFalse);
    });

    test('orders Unicode scalar code points (U+E000 < U+1F600) and enforces SPARQL family boundaries', () {
      // In UTF-16 code units, 0xE000 > 0xD83D (high surrogate of U+1F600),
      // whereas by Unicode scalar value U+E000 < U+1F600.
      final bmpPua = Literal.string('\uE000');
      final astralEmoji = Literal.string('😀');
      expect(compareCodePoints('\uE000', '😀'), lessThan(0));
      expect(
        compareSparqlTerms(bmpPua, astralEmoji),
        SparqlCompareOutcome.less,
      );

      // Derived XSD string subtypes compare with xsd:string, while xsd:anyURI
      // and language-tagged strings are incomparable.
      final tokenLit = Literal.typed('alpha', Xsd.token);
      final strLit = Literal.string('beta');
      final uriLit = Literal.typed('beta', Xsd.anyUri);
      final langLit = Literal.langString('beta', 'en');
      expect(compareSparqlTerms(tokenLit, strLit), SparqlCompareOutcome.less);
      expect(
        compareSparqlTerms(tokenLit, uriLit),
        SparqlCompareOutcome.incomparable,
      );
      expect(
        compareSparqlTerms(strLit, langLit),
        SparqlCompareOutcome.incomparable,
      );

      // Calendar & duration SPARQL §17.3 rules.
      final dtUtc = Literal.typed('2002-10-10T17:00:00Z', Xsd.dateTime);
      final dtNy = Literal.typed(
        '2002-10-10T12:00:00-05:00',
        Xsd.dateTimeStamp,
      );
      final dtUnz = Literal.typed('2002-10-10T12:00:00', Xsd.dateTime);
      final dateOnly = Literal.typed('2002-10-10Z', Xsd.date);
      expect(compareSparqlTerms(dtUtc, dtNy), SparqlCompareOutcome.equal);
      expect(
        compareSparqlTerms(dtUtc, dtUnz),
        SparqlCompareOutcome.incomparable,
      );
      expect(
        compareSparqlTerms(dtUtc, dateOnly),
        SparqlCompareOutcome.incomparable,
      );

      final ym1 = Literal.typed('P1Y', Xsd.yearMonthDuration);
      final ym2 = Literal.typed('P13M', Xsd.yearMonthDuration);
      final dtDur = Literal.typed('P30D', Xsd.dayTimeDuration);
      final rawDur = Literal.typed('P1Y', Xsd.duration);
      final gYear = Literal.typed('2026', Xsd.gYear);
      expect(compareSparqlTerms(ym1, ym2), SparqlCompareOutcome.less);
      expect(compareSparqlTerms(ym1, dtDur), SparqlCompareOutcome.incomparable);
      expect(
        compareSparqlTerms(rawDur, rawDur),
        SparqlCompareOutcome.incomparable,
      );
      expect(
        compareSparqlTerms(gYear, gYear),
        SparqlCompareOutcome.incomparable,
      );

      // Astral STRLEN, BCP-47 langMatches, and 41-datatype validation.
      expect(sparqlStringLength(Literal.string('a😀b')), 3);
      expect(sparqlStringLength(BlankNode('x')), isNull);
      expect(matchesLanguageRange('en-GB', 'en'), isTrue);
      expect(matchesLanguageRange('engl', 'en'), isFalse);
      expect(matchesLanguageRange('fr', '*'), isTrue);

      expect(
        matchesShaclDatatype(Literal.typed('42', Xsd.integer), Xsd.integer),
        isTrue,
      );
      expect(
        matchesShaclDatatype(Literal.typed('bad', Xsd.integer), Xsd.integer),
        isFalse,
      );
      expect(
        matchesShaclDatatype(Literal.langString('hi', 'en'), Rdf.langString),
        isTrue,
      );
      expect(
        matchesShaclDatatype(
          Literal.langString('hi', 'en', BaseDirection.ltr),
          Rdf.dirLangString,
        ),
        isTrue,
      );
      expect(
        matchesShaclDatatype(
          Literal.langString('hi', 'en', BaseDirection.ltr),
          Rdf.langString,
        ),
        isFalse,
      );
      expect(
        matchesShaclDatatype(Literal.typed('{}', Rdf.json), Rdf.json),
        isTrue,
      );
    });

    test('computes dynamic >= 34-sig-digit XsdDecimal division, 4096-digit overflow, XPath fn:round, §17.4.2.2 equality, and transitive ORDER BY', () {
      // Dynamic >= 34-sig-digit XsdDecimal division & trailing-zero stripping.
      expect(
        sparqlNumericDivide(Literal.integer(1), Literal.integer(3)),
        Literal.typed('0.3333333333333333333333333333333333', Xsd.decimal),
      );
      expect(
        sparqlNumericDivide(Literal.integer(84), Literal.integer(2)),
        Literal.typed('42', Xsd.decimal),
      );
      final tenMinus35 = Literal.typed('0.${'0' * 34}1', Xsd.decimal);
      expect(sparqlNumericDivide(tenMinus35, Literal.integer(1)), tenMinus35);

      final ten4070 = Literal.typed('1${'0' * 4070}', Xsd.integer);
      expect(
        sparqlNumericDivide(ten4070, Literal.integer(2)),
        Literal.typed('5${'0' * 4069}', Xsd.decimal),
      );

      // Division by zero & > 4,096-digit integer / decimal overflows return null.
      expect(
        sparqlNumericDivide(Literal.integer(1), Literal.integer(0)),
        isNull,
      );
      final max4096Int = Literal.typed('9' * 4096, Xsd.integer);
      expect(sparqlNumericAdd(max4096Int, Literal.integer(1)), isNull);
      expect(
        sparqlNumericDivide(max4096Int, Literal.typed('0.1', Xsd.decimal)),
        isNull,
      );

      // XPath 3.1 fn:round half-toward-+Infinity (-2.5 -> -2, -0.5 -> -0.0).
      expect(
        sparqlNumericRound(Literal.typed('2.5', Xsd.decimal)),
        Literal.typed('3', Xsd.decimal),
      );
      expect(
        sparqlNumericRound(Literal.typed('-2.5', Xsd.decimal)),
        Literal.typed('-2', Xsd.decimal),
      );
      expect(
        sparqlNumericRound(Literal.typed('-0.5E0', Xsd.double)),
        Literal.double(-0.0),
      );
      expect(
        sparqlNumericRound(Literal.typed('-0.5E0', Xsd.float)),
        Literal.fromXsd(-0.0, XsdDatatypes.float),
      );

      // Unified SPARQL 1.2 §17.4.2.2 sparqlEquals vs sparqlSameValue.
      final nanD = Literal.double(double.nan);
      expect(sparqlEquals(nanD, nanD), isFalse);
      expect(sparqlSameValue(nanD, nanD), isTrue);
      expect(
        sparqlEquals(
          Literal.typed('01', Xsd.integer),
          Literal.typed('1.0', Xsd.decimal),
        ),
        isTrue,
      );
      expect(
        sparqlEquals(
          Literal.typed('P1Y', Xsd.duration),
          Literal.typed('P12M', Xsd.duration),
        ),
        isTrue,
      );
      expect(sparqlEquals(Literal.integer(1), Literal.string('1')), isFalse);
      final customDt = IriTerm.parse('http://example.org/custom');
      expect(
        sparqlEquals(
          Literal.typed('abc', customDt),
          Literal.typed('abc', customDt),
        ),
        isTrue,
      );
      expect(
        sparqlEquals(Literal.integer(1), Literal.typed('1', customDt)),
        isNull,
      );

      // 3-component TripleTerm equality evaluates all components so type error
      // in object precedes mismatch in subject.
      final s1 = IriTerm.parse('http://example.org/s1');
      final s2 = IriTerm.parse('http://example.org/s2');
      final p = IriTerm.parse('http://example.org/p');
      final tt1 = TripleTerm.from(s1, p, Literal.integer(1));
      final tt2 = TripleTerm.from(s2, p, Literal.typed('1', customDt));
      expect(sparqlEquals(tt1, tt2), isNull);
      expect(sparqlSameValue(tt1, tt2), isNull);

      // Transitive SPARQL 1.2 §15.1 ORDER BY comparator.
      final b1 = BlankNode('b1');
      final b2 = BlankNode('b2');
      final ids = <BlankNode, int>{b1: 0, b2: 1};
      int bnId(BlankNode b) => ids[b]!;

      final ordered = <RdfTerm?>[
        null,
        b1,
        b2,
        s1,
        Literal.boolean(false),
        Literal.boolean(true),
        nanD,
        Literal.double(double.negativeInfinity),
        Literal.integer(1),
        Literal.typed('2.5', Xsd.decimal),
        Literal.typed('alpha', Xsd.token),
        Literal.string('beta'),
        Literal.langString('hi', 'en'),
        Literal.langString('hi', 'en', BaseDirection.ltr),
        Literal.typed('2026-01-01T00:00:00', Xsd.dateTime),
        Literal.typed('2026-01-01T00:00:00Z', Xsd.dateTime),
        Literal.typed('2026-01-01T02:00:00+01:00', Xsd.dateTime),
        Literal.typed('2026-01-01', Xsd.date),
        Literal.typed('12:00:00Z', Xsd.time),
        Literal.typed('P1Y', Xsd.yearMonthDuration),
        Literal.typed('PT5S', Xsd.dayTimeDuration),
        Literal.typed('2026', Xsd.gYear),
        Literal.typed('bad', Xsd.integer),
        tt1,
      ];
      for (var i = 0; i < ordered.length; i++) {
        expect(
          compareSparqlOrderBy(ordered[i], ordered[i], blankNodeId: bnId),
          0,
        );
        for (var j = i + 1; j < ordered.length; j++) {
          expect(
            compareSparqlOrderBy(ordered[i], ordered[j], blankNodeId: bnId),
            lessThan(0),
            reason: 'index $i (${ordered[i]}) < index $j (${ordered[j]})',
          );
          expect(
            compareSparqlOrderBy(ordered[j], ordered[i], blankNodeId: bnId),
            greaterThan(0),
          );
        }
      }
    });
  });

  group('XPath 3.1 Thompson NFA Regex Kernel', () {
    test(r'supports q/qi/x/m/s flags, reluctant quantifiers, (?:...), \$, subtraction, blocks, and XPath case-variants', () {
      // q & qi literal substring modes.
      final qRx = CompiledXPathRegex.compile('[a-z]+(foo)', flags: 'q');
      expect(qRx.hasMatch('prefix [a-z]+(foo) suffix'), isTrue);
      expect(qRx.hasMatch('abcfoo'), isFalse);

      final qiDotless = CompiledXPathRegex.compile('fıle', flags: 'qi');
      expect(qiDotless.hasMatch('FILE.TXT'), isTrue);
      expect(qiDotless.hasMatch('file.txt'), isTrue);

      final qiTheta = CompiledXPathRegex.compile('ϑ', flags: 'qi');
      expect(qiTheta.hasMatch('Θ'), isTrue);
      expect(qiTheta.hasMatch('θ'), isTrue);
      expect(qiTheta.hasMatch('ϴ'), isFalse);

      // x free-spacing stripped outside [...] but preserved inside [...].
      final xRx = CompiledXPathRegex.compile(
        r'^ (?: a b ) [c d] \$ $',
        flags: 'x',
      );
      expect(xRx.hasMatch(r'ab $'), isTrue);
      expect(xRx.hasMatch(r'abc$'), isTrue);
      expect(xRx.hasMatch(r'a b c$'), isFalse);

      // m mode: #x0A-only (^ and $ do NOT match around \r alone).
      final mRx = CompiledXPathRegex.compile(r'^abc$', flags: 'm');
      expect(mRx.hasMatch('first\nabc\nlast'), isTrue);
      expect(mRx.hasMatch('first\rabc\rlast'), isFalse);

      // s mode: . matches \n and \r iff s is active.
      expect(CompiledXPathRegex.compile('^a.b\$').hasMatch('a\nb'), isFalse);
      expect(CompiledXPathRegex.compile('^a.b\$').hasMatch('a\rb'), isFalse);
      expect(
        CompiledXPathRegex.compile('^a.b\$', flags: 's').hasMatch('a\nb'),
        isTrue,
      );

      // Reluctant quantifiers & nested character-class subtraction.
      final subRx = CompiledXPathRegex.compile(r'^[a-z-[aeiou]]+?$');
      expect(subRx.hasMatch('bcdfg'), isTrue);
      expect(subRx.hasMatch('bcdag'), isFalse);

      // Astral XML NameStartChar (\i) & NameChar (\c) + Unicode blocks.
      final xmlRx = CompiledXPathRegex.compile(r'^\i\c*$');
      expect(xmlRx.hasMatch('𐀀-1.a'), isTrue);
      expect(xmlRx.hasMatch('-bad'), isFalse);

      expect(
        CompiledXPathRegex.compile(r'^\p{IsBasicLatin}+$').hasMatch('Hello!'),
        isTrue,
      );
      expect(
        CompiledXPathRegex.compile(r'^\p{IsLatin-1Supplement}+$')
            .hasMatch('éü'),
        isTrue,
      );
      expect(
        CompiledXPathRegex.compile(r'^\p{IsGreek}+$').hasMatch('αβγ'),
        isTrue,
      );
      expect(
        CompiledXPathRegex.compile(r'^\p{IsPrivateUse}+$').hasMatch('\uE001'),
        isTrue,
      );

      // Reject non-XSD block/category escapes (`pattern-regex`).
      for (final badProp in [
        r'\p{IsBasic_Latin}',
        r'\p{IsNoSuchBlock}',
        r'\p{ASCII}',
        r'\p{Cs}',
      ]) {
        expect(
          () => CompiledXPathRegex.compile(badProp),
          throwsA(
            isA<ShaclIllFormedShapesGraphException>().having(
              (e) => e.syntaxRuleId,
              'syntaxRuleId',
              'pattern-regex',
            ),
          ),
          reason: badProp,
        );
      }

      // XPath 3.1 `i`-mode case-variants across single atoms and ranges:
      // 'ı' <-> 'i'/'I', 'k' <-> U+212A (Kelvin), 's' <-> U+017F, 'ϴ' != 'ϑ'.
      expect(
        CompiledXPathRegex.compile('^i\$', flags: 'i').hasMatch('ı'),
        isTrue,
      );
      expect(
        CompiledXPathRegex.compile('^ı\$', flags: 'i').hasMatch('I'),
        isTrue,
      );
      expect(
        CompiledXPathRegex.compile('^[a-z]\$', flags: 'i').hasMatch('K'),
        isTrue,
      );
      expect(
        CompiledXPathRegex.compile('^[a-z]\$', flags: 'i').hasMatch('ſ'),
        isTrue,
      );
      expect(
        CompiledXPathRegex.compile('^ϴ\$', flags: 'i').hasMatch('ϑ'),
        isFalse,
      );
      expect(
        CompiledXPathRegex.compile('^[ϑ]\$', flags: 'i').hasMatch('ϴ'),
        isFalse,
      );
      expect(
        CompiledXPathRegex.compile('^[θ]\$', flags: 'i').hasMatch('ϴ'),
        isTrue,
      );
      expect(
        CompiledXPathRegex.compile('^[θ]\$', flags: 'i').hasMatch('ϑ'),
        isTrue,
      );
    });

    test('executes ReDoS patterns in linear time, enforces state/step quotas, and distinguishes unclosed vs closed backreferences', () {
      // Classic catastrophic backtracking input completes immediately on NFA.
      final redos = CompiledXPathRegex.compile(r'^(a+)+$');
      expect(redos.hasMatch('${'a' * 250}b'), isFalse);
      expect(redos.hasMatch('a' * 250), isTrue);

      // Step metering aborts under tight maxEvaluationSteps.
      expect(
        () => redos.hasMatch(
          '${'a' * 200}b',
          quotas: ShaclQuotas.defaults.copyWith(maxEvaluationSteps: 50),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxEvaluationSteps,
          ),
        ),
      );

      // Pre-unroll {m,n} state ceilings (including nullable `(){100000000}`).
      expect(
        () => CompiledXPathRegex.compile('(a{1,500}){1,500}'),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxRegexStates,
          ),
        ),
      );
      expect(
        () => CompiledXPathRegex.compile('(){100000000}'),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxRegexStates,
          ),
        ),
      );

      // Inverted BigInt range {5,2} throws syntax error `pattern-regex`.
      expect(
        () => CompiledXPathRegex.compile('a{5,2}'),
        throwsA(
          isA<ShaclIllFormedShapesGraphException>().having(
            (e) => e.syntaxRuleId,
            'syntaxRuleId',
            'pattern-regex',
          ),
        ),
      );

      // Unclosed `(\1)` / non-existent `(a)\2` / non-capturing `(?:a)\1` -> `pattern-regex`.
      for (final badRef in [r'(\1)', r'\1(a)', r'(a)\2', r'(?:a)\1']) {
        expect(
          () => CompiledXPathRegex.compile(badRef),
          throwsA(
            isA<ShaclIllFormedShapesGraphException>().having(
              (e) => e.syntaxRuleId,
              'syntaxRuleId',
              'pattern-regex',
            ),
          ),
          reason: badRef,
        );
      }

      // Valid closed backreference `(a)\1` -> `ShaclQuotaKind.regexBackreference` (limit: 0, observed: 1).
      expect(
        () => CompiledXPathRegex.compile(r'(?:x)(a)\1'),
        throwsA(
          isA<ShaclQuotaException>()
              .having((e) => e.kind, 'kind', ShaclQuotaKind.regexBackreference)
              .having((e) => e.limit, 'limit', 0)
              .having((e) => e.observed, 'observed', 1),
        ),
      );
    });

    test(r'executes PikeVM and q/qi XPath 3.1 replace (FORX0001-FORX0004, maximal digit-run $N, reluctant quantifiers, and linear-time ReDoS)', () {
      // $0-only and maximal consecutive digit-run $N ($05 -> "", $001, $100,
      // and 30-digit runs without 53-bit overflow).
      expect(
        evaluateXPathReplace('ab cd', '[a-z]+', r'[$0]').value,
        '[ab] [cd]',
      );
      expect(evaluateXPathReplace('ab', '(a)(b)', r'$05').value, '');
      expect(evaluateXPathReplace('ab', '(a)(b)', r'$001-$2').value, 'a-b');
      expect(evaluateXPathReplace('ab', '(a)(b)', r'$100').value, 'a00');
      final thirtyZeroOne = '\$${'0' * 29}1';
      expect(evaluateXPathReplace('ab', '(a)(b)', thirtyZeroOne).value, 'a');
      final thirtyNines = '\$${'9' * 30}';
      expect(evaluateXPathReplace('ab', '(a)(b)', thirtyNines).value, '9' * 29);

      // Greedy vs reluctant quantifiers.
      expect(evaluateXPathReplace('aaaa', 'a+', 'X').value, 'X');
      expect(evaluateXPathReplace('aaaa', 'a+?', 'X').value, 'XXXX');
      expect(
        evaluateXPathReplace('aaab', '^(a*?)(a*)b\$', r'$1|$2').value,
        '|aaa',
      );

      // 'q' and 'qi' literal replacement modes (treating $1\ literally).
      expect(
        evaluateXPathReplace('a+b A+B', 'a+b', r'$1\', flags: 'q').value,
        r'$1\ A+B',
      );
      expect(
        evaluateXPathReplace('fıle FILE', 'file', r'$0\', flags: 'qi').value,
        r'$0\ $0\',
      );

      // FORX0001 (invalid flags including "qz"), FORX0002 (syntax & unpaired
      // surrogates), FORX0003 (empty match), FORX0004 (bad replacement escape).
      expect(
        evaluateXPathReplace('abc', 'a', 'b', flags: 'qz').errorCode,
        XPathRegexErrorCode.forx0001,
      );
      expect(
        evaluateXPathReplace('abc', '(', 'b').errorCode,
        XPathRegexErrorCode.forx0002,
      );
      expect(
        evaluateXPathReplace('a\uD800b', 'a', 'b').errorCode,
        XPathRegexErrorCode.forx0002,
      );
      expect(
        evaluateXPathReplace('abc', 'a', 'b', flags: '\uD800').errorCode,
        XPathRegexErrorCode.forx0002,
      );
      expect(
        evaluateXPathReplace('abc', '', 'b').errorCode,
        XPathRegexErrorCode.forx0003,
      );
      expect(
        evaluateXPathReplace('abc', '', 'b', flags: 'q').errorCode,
        XPathRegexErrorCode.forx0003,
      );
      expect(
        evaluateXPathReplace('abc', '^', 'b', flags: 'm').errorCode,
        XPathRegexErrorCode.forx0003,
      );
      expect(
        evaluateXPathReplace('abc', 'a', r'$x').errorCode,
        XPathRegexErrorCode.forx0004,
      );
      expect(
        evaluateXPathReplace('abc', 'a', r'\n').errorCode,
        XPathRegexErrorCode.forx0004,
      );

      // {m,n} capture-state budget (+2 states per capture group) & backrefs.
      expect(
        () => evaluateXPathReplace(
          'aaa',
          '(a){1,2000}',
          'x',
          quotas: ShaclQuotas.defaults.copyWith(maxRegexStates: 5000),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxRegexStates,
          ),
        ),
      );
      expect(
        () => evaluateXPathReplace('aa', r'(a)\1', 'x'),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.regexBackreference,
          ),
        ),
      );

      // Linear-time nested-quantifier execution + output code-unit step quota.
      expect(
        evaluateXPathReplace('${'a' * 200}b', r'^(a+)+b$', r'$1').value,
        'a' * 200,
      );
      expect(
        evaluateXPathReplace('${'a' * 200}c', r'^(a+)+b$', r'$1').value,
        '${'a' * 200}c',
      );
      expect(
        evaluateXPathReplace('${'a' * 200}b', r'^(a)+b$', r'$1').value,
        'a',
      );
      expect(
        () => evaluateXPathReplace(
          'aaaa',
          'a',
          'x' * 100,
          quotas: ShaclQuotas.defaults.copyWith(maxEvaluationSteps: 200),
        ),
        throwsA(
          isA<ShaclQuotaException>().having(
            (e) => e.kind,
            'kind',
            ShaclQuotaKind.maxEvaluationSteps,
          ),
        ),
      );
    });
  });

  group('AST, Report Serialization & Diagnostic Scrubbing', () {
    test('enforces ShaclPath >= 2 arity, tree-unrolls materializeInto, and serializes ValidationReport.toGraph()', () {
      final p = IriTerm.parse('http://example.org/p');
      expect(
        () => SequencePath(<ShaclPath>[PredicatePath(p)]),
        throwsArgumentError,
      );
      expect(
        () => AlternativePath(<ShaclPath>[PredicatePath(p)]),
        throwsArgumentError,
      );

      // Shared InversePath instance inside SequencePath unrolls into distinct
      // fresh BlankNodes per occurrence and per call.
      final sharedInv = InversePath(PredicatePath(p));
      final seq = SequencePath(<ShaclPath>[sharedInv, sharedInv]);
      final g = InMemoryGraph();
      final head1 = seq.materializeInto(g);
      final head2 = seq.materializeInto(g);
      expect(head1, isA<BlankNode>());
      expect(head2, isA<BlankNode>());
      expect(head1, isNot(same(head2)));
      final firstInv1 = g.objectsOf(head1, Rdf.first).single;
      final restCell1 = g.objectsOf(head1, Rdf.rest).single as RdfSubject;
      final secondInv1 = g.objectsOf(restCell1, Rdf.first).single;
      expect(firstInv1, isA<BlankNode>());
      expect(secondInv1, isA<BlankNode>());
      expect(firstInv1, isNot(same(secondInv1)));

      // Static deactivation check: strict RDF term equality with `"true"^^xsd:boolean`
      // (`"1"^^xsd:boolean` is NOT statically deactivated).
      final s1 = createNodeShapeShell(
        id: IriTerm.parse('http://example.org/S1'),
        severity: ShaclSeverity.violation,
        messages: const <Literal>[],
        deactivated: LiteralNodeExpression(Literal.typed('1', Xsd.boolean)),
      );
      expect(s1.isStaticallyDeactivated, isFalse);
      final sTrue = createNodeShapeShell(
        id: IriTerm.parse('http://example.org/STrue'),
        severity: ShaclSeverity.violation,
        messages: const <Literal>[],
        deactivated: LiteralNodeExpression(Literal.boolean(true)),
      );
      expect(sTrue.isStaticallyDeactivated, isTrue);

      // copyBlankNodeCbd + ExpressionSourceConstraint cyclic/DAG/TripleTerm
      // remapping + 1 + cbdTripleCount report-weight metering.
      final srcG = InMemoryGraph();
      final rootB = BlankNode('root');
      final sharedB = BlankNode('shared');
      final nestedB = BlankNode('nested');
      srcG
        ..add(Triple(rootB, p, sharedB))
        ..add(Triple(rootB, Shacl.node, rootB)) // cycle
        ..add(
          Triple(
            sharedB,
            p,
            TripleTerm.from(nestedB, p, Literal.string('secret-cbd')),
          ),
        )
        ..add(Triple(nestedB, p, Literal.integer(7)));
      final cbdSnap = InMemoryGraph();
      var copiedCount = 0;
      copyBlankNodeCbd(
        srcG,
        rootB,
        cbdSnap,
        onTripleCopied: () => copiedCount++,
      );
      expect(copiedCount, 4);
      expect(cbdSnap.length, 4);

      final exprSc = createExpressionSourceConstraint(
        expression: const EmptyNodeExpression(),
        cbdGraph: cbdSnap,
        rootBlankNode: rootB,
      );
      expect(sourceConstraintCbdTripleCount(exprSc), 4);
      final outG = InMemoryGraph();
      final mat1 = exprSc.materializeInto(outG) as BlankNode;
      final mat2 = exprSc.materializeInto(outG) as BlankNode;
      expect(mat1, isNot(same(rootB)));
      expect(mat2, isNot(same(rootB)));
      expect(mat1, isNot(same(mat2)));
      expect(outG.length, 8);
      expect(outG.objectsOf(mat1, Shacl.node).single, same(mat1));

      final ttExprA = TripleTermNodeExpression(
        TripleTerm.from(p, p, Literal.string('top-secret')),
      );
      final ttExprB = TripleTermNodeExpression(
        TripleTerm.from(p, p, Literal.string('top-secret')),
      );
      expect(ttExprA, equals(ttExprB));
      expect(ttExprA.hashCode, equals(ttExprB.hashCode));
      expect(ttExprA.functionIri, Shacl.tripleTermExpression);
      expect(ttExprA.toString(), isNot(contains('top-secret')));
      expect(const EmptyNodeExpression().functionIri, Shnex.emptyExpression);

      //Report serialization with root BlankNode sourceShape preservation and
      // sourceConstraint weight metering.
      final rootBlankShape = BlankNode('anonShape');
      final res = createValidationResult(
        focusNode: IriTerm.parse('http://example.org/Alice'),
        resultPath: seq,
        value: Literal.string('sensitive-secret'),
        sourceShape: rootBlankShape,
        sourceConstraintComponent: Shacl.expressionConstraintComponent,
        sourceConstraint: exprSc,
        resultSeverity: ShaclSeverity.warning,
      );
      expect(validationResultSubtreeSize(res), 5); // 1 + 4 CBD triples
      final report = createValidationReport(
        conformanceDisallows: ShaclSeverity.violationsOnly,
        results: <ValidationResult>[res],
        shapesGraphWellFormed: true,
        assignments: <ShapeAssignment>[
          ShapeAssignment(
            focusNode: IriTerm.parse('http://example.org/Alice'),
            sourceShape: rootBlankShape,
          ),
        ],
        includeDefaultMessages: true,
      );
      expect(report.conforms, isTrue);
      expect(report.isDefaultConformanceDisallows, isFalse);
      final rg = report.toGraph();
      expect(
        rg
            .match(
              predicate: Shacl.conformanceDisallows,
              object: Shacl.severityViolation,
            )
            .length,
        1,
      );
      expect(
        rg.match(predicate: Shacl.sourceShape, object: rootBlankShape).length,
        2,
      );
      expect(rg.match(predicate: Shacl.resultMessage).length, 1);
      expect(res.toString(), isNot(contains('sensitive-secret')));
    });

    test('preserves #LocalName on > 120-unit IRIs, strips ?query, masks userinfo, escapes Bidi_Control, and caps deep terms/paths at <= 256 code units', () {
      final overlongIri = Iri.parse(
        'https://user:secret@example.org/ontologies/2026/enterprise/department/'
        'customer/records/v1/schema/very/deep/module?token=supersecret#ProfileShape',
      );
      final scrubbedIri = scrubDiagnosticIri(overlongIri);
      expect(scrubbedIri, contains('//***@'));
      expect(scrubbedIri, isNot(contains('user:secret')));
      expect(scrubbedIri, isNot(contains('token=supersecret')));
      expect(scrubbedIri, endsWith('#ProfileShape'));

      // Literal redaction + Bidi_Control escaping.
      final secretLit = Literal.string('SSN-123-45-6789\u202E');
      final scrubbedLit = scrubDiagnosticTerm(secretLit);
      expect(scrubbedLit, isNot(contains('SSN')));
      expect(scrubbedLit, contains('redacted-literal'));

      final bidiBlank = BlankNode('bad\u202Elabel');
      expect(scrubDiagnosticTerm(bidiBlank), contains(r'\u202E'));

      // Deep 5,000-nested TripleTerm runs in O(1) stack and caps at <= 256 units.
      final s = IriTerm.parse('http://example.org/s');
      final p = IriTerm.parse('http://example.org/p');
      RdfTerm nested = secretLit;
      for (var i = 0; i < 5000; i++) {
        nested = TripleTerm.from(s, p, nested);
      }
      final scrubbedNested = scrubDiagnosticTerm(nested);
      expect(scrubbedNested.length, lessThanOrEqualTo(256));
      expect(scrubbedNested, endsWith('...'));
      expect(scrubbedNested, isNot(contains('SSN')));

      // 10,000-step SequencePath runs in O(1) stack and caps at <= 256 units.
      final hugePath = SequencePath(
        List<ShaclPath>.filled(10000, PredicatePath(p)),
      );
      final scrubbedPath = scrubDiagnosticPath(hugePath);
      expect(scrubbedPath.length, lessThanOrEqualTo(256));
      expect(scrubbedPath, endsWith('...'));

      // > 64-frame trace elision to 32 head + 32 tail.
      final frames = List<ShaclEvaluationFrame>.generate(
        100,
        (i) => ShaclEvaluationFrame(
          shape: IriTerm.parse('http://example.org/Shape$i'),
          focusNode: secretLit,
          path: hugePath,
        ),
      );
      final err = ShaclEvaluationFailureException(
        'Cycle\u202Edetected',
        trace: frames,
      );
      expect(err.redactedTrace.length, 64);
      expect(err.redactedTrace.first.redactedShape, contains('Shape0'));
      expect(err.redactedTrace[31].redactedShape, contains('Shape31'));
      expect(err.redactedTrace[32].redactedShape, contains('Shape68'));
      expect(err.redactedTrace.last.redactedShape, contains('Shape99'));
      expect(err.toString(), contains(r'\u202E'));
      expect(err.toString(), isNot(contains('SSN')));

      // Generalized nullable ShaclEvaluationFrame formatting & scrubbing.
      final standaloneFrame = ShaclEvaluationFrame(
        focusNode: secretLit,
        functionIri: overlongIri,
        predicate: p.iri,
      );
      expect(standaloneFrame.redactedShape, isNull);
      expect(standaloneFrame.toString(), contains('function: <'));
      expect(standaloneFrame.toString(), contains('predicate: <'));
      expect(standaloneFrame.toString(), isNot(contains('SSN')));
      expect(standaloneFrame.toString(), isNot(contains('user:secret')));
    });
  });
}
