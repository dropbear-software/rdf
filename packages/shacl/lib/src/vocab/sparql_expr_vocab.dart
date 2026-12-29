/// Pre-parsed [IriTerm] vocabulary catalog ([SparqlExpr]) corresponding 1:1 to
/// every SPARQL 1.2 function term in [SparqlExprIris].
///
/// Each `static final` field parses its canonical IRI string lazily on first
/// access so unused terms incur zero startup allocation cost.
library;

import 'package:rdf_dart/rdf_dart.dart';

import 'sparql_expr_iris.dart';

/// W3C SHACL 1.2 Node Expressions SPARQL function
/// (`http://www.w3.org/ns/sparql#`) lazy [IriTerm] catalog (`77` terms).
abstract final class SparqlExpr {
  /// `sparql:abs`.
  static final IriTerm abs = IriTerm.parse(SparqlExprIris.abs);

  /// `sparql:bnode`.
  static final IriTerm bnode = IriTerm.parse(SparqlExprIris.bnode);

  /// `sparql:bound`.
  static final IriTerm bound = IriTerm.parse(SparqlExprIris.bound);

  /// `sparql:ceil`.
  static final IriTerm ceil = IriTerm.parse(SparqlExprIris.ceil);

  /// `sparql:coalesce`.
  static final IriTerm coalesce = IriTerm.parse(SparqlExprIris.coalesce);

  /// `sparql:concat`.
  static final IriTerm concat = IriTerm.parse(SparqlExprIris.concat);

  /// `sparql:contains`.
  static final IriTerm contains = IriTerm.parse(SparqlExprIris.contains);

  /// `sparql:datatype`.
  static final IriTerm datatype = IriTerm.parse(SparqlExprIris.datatype);

  /// `sparql:day`.
  static final IriTerm day = IriTerm.parse(SparqlExprIris.day);

  /// `sparql:divide`.
  static final IriTerm divide = IriTerm.parse(SparqlExprIris.divide);

  /// `sparql:encode-for-uri`.
  static final IriTerm encodeForUri = IriTerm.parse(
    SparqlExprIris.encodeForUri,
  );

  /// `sparql:equals`.
  static final IriTerm equals = IriTerm.parse(SparqlExprIris.equals);

  /// `sparql:floor`.
  static final IriTerm floor = IriTerm.parse(SparqlExprIris.floor);

  /// `sparql:greater-than`.
  static final IriTerm greaterThan = IriTerm.parse(SparqlExprIris.greaterThan);

  /// `sparql:greater-than-or-equal`.
  static final IriTerm greaterThanOrEqual = IriTerm.parse(
    SparqlExprIris.greaterThanOrEqual,
  );

  /// `sparql:hasLang`.
  static final IriTerm hasLang = IriTerm.parse(SparqlExprIris.hasLang);

  /// `sparql:hasLangdir`.
  static final IriTerm hasLangdir = IriTerm.parse(SparqlExprIris.hasLangdir);

  /// `sparql:hours`.
  static final IriTerm hours = IriTerm.parse(SparqlExprIris.hours);

  /// `sparql:if`.
  static final IriTerm if_ = IriTerm.parse(SparqlExprIris.if_);

  /// `sparql:iri`.
  static final IriTerm iri = IriTerm.parse(SparqlExprIris.iri);

  /// `sparql:isBlank`.
  static final IriTerm isBlank = IriTerm.parse(SparqlExprIris.isBlank);

  /// `sparql:isIRI`.
  static final IriTerm isIri = IriTerm.parse(SparqlExprIris.isIri);

  /// `sparql:isLiteral`.
  static final IriTerm isLiteral = IriTerm.parse(SparqlExprIris.isLiteral);

  /// `sparql:isNumeric`.
  static final IriTerm isNumeric = IriTerm.parse(SparqlExprIris.isNumeric);

  /// `sparql:isTriple`.
  static final IriTerm isTriple = IriTerm.parse(SparqlExprIris.isTriple);

  /// `sparql:isURI`.
  static final IriTerm isUri = IriTerm.parse(SparqlExprIris.isUri);

  /// `sparql:lang`.
  static final IriTerm lang = IriTerm.parse(SparqlExprIris.lang);

  /// `sparql:langMatches`.
  static final IriTerm langMatches = IriTerm.parse(SparqlExprIris.langMatches);

  /// `sparql:langdir`.
  static final IriTerm langdir = IriTerm.parse(SparqlExprIris.langdir);

  /// `sparql:lcase`.
  static final IriTerm lcase = IriTerm.parse(SparqlExprIris.lcase);

  /// `sparql:less-than`.
  static final IriTerm lessThan = IriTerm.parse(SparqlExprIris.lessThan);

  /// `sparql:less-than-or-equal`.
  static final IriTerm lessThanOrEqual = IriTerm.parse(
    SparqlExprIris.lessThanOrEqual,
  );

  /// `sparql:logical-and`.
  static final IriTerm logicalAnd = IriTerm.parse(SparqlExprIris.logicalAnd);

  /// `sparql:logical-not`.
  static final IriTerm logicalNot = IriTerm.parse(SparqlExprIris.logicalNot);

  /// `sparql:logical-or`.
  static final IriTerm logicalOr = IriTerm.parse(SparqlExprIris.logicalOr);

  /// `sparql:md5`.
  static final IriTerm md5 = IriTerm.parse(SparqlExprIris.md5);

  /// `sparql:minutes`.
  static final IriTerm minutes = IriTerm.parse(SparqlExprIris.minutes);

  /// `sparql:month`.
  static final IriTerm month = IriTerm.parse(SparqlExprIris.month);

  /// `sparql:multiply`.
  static final IriTerm multiply = IriTerm.parse(SparqlExprIris.multiply);

  /// `sparql:not-equals`.
  static final IriTerm notEquals = IriTerm.parse(SparqlExprIris.notEquals);

  /// `sparql:now`.
  static final IriTerm now = IriTerm.parse(SparqlExprIris.now);

  /// `sparql:object`.
  static final IriTerm object = IriTerm.parse(SparqlExprIris.object);

  /// `sparql:plus`.
  static final IriTerm plus = IriTerm.parse(SparqlExprIris.plus);

  /// `sparql:predicate`.
  static final IriTerm predicate = IriTerm.parse(SparqlExprIris.predicate);

  /// `sparql:rand`.
  static final IriTerm rand = IriTerm.parse(SparqlExprIris.rand);

  /// `sparql:regex`.
  static final IriTerm regex = IriTerm.parse(SparqlExprIris.regex);

  /// `sparql:replace`.
  static final IriTerm replace = IriTerm.parse(SparqlExprIris.replace);

  /// `sparql:round`.
  static final IriTerm round = IriTerm.parse(SparqlExprIris.round);

  /// `sparql:sameTerm`.
  static final IriTerm sameTerm = IriTerm.parse(SparqlExprIris.sameTerm);

  /// `sparql:sameValue`.
  static final IriTerm sameValue = IriTerm.parse(SparqlExprIris.sameValue);

  /// `sparql:seconds`.
  static final IriTerm seconds = IriTerm.parse(SparqlExprIris.seconds);

  /// `sparql:sha1`.
  static final IriTerm sha1 = IriTerm.parse(SparqlExprIris.sha1);

  /// `sparql:sha256`.
  static final IriTerm sha256 = IriTerm.parse(SparqlExprIris.sha256);

  /// `sparql:sha384`.
  static final IriTerm sha384 = IriTerm.parse(SparqlExprIris.sha384);

  /// `sparql:sha512`.
  static final IriTerm sha512 = IriTerm.parse(SparqlExprIris.sha512);

  /// `sparql:str`.
  static final IriTerm str = IriTerm.parse(SparqlExprIris.str);

  /// `sparql:strafter`.
  static final IriTerm strafter = IriTerm.parse(SparqlExprIris.strafter);

  /// `sparql:strbefore`.
  static final IriTerm strbefore = IriTerm.parse(SparqlExprIris.strbefore);

  /// `sparql:strdt`.
  static final IriTerm strdt = IriTerm.parse(SparqlExprIris.strdt);

  /// `sparql:strends`.
  static final IriTerm strends = IriTerm.parse(SparqlExprIris.strends);

  /// `sparql:strlang`.
  static final IriTerm strlang = IriTerm.parse(SparqlExprIris.strlang);

  /// `sparql:strlangdir`.
  static final IriTerm strlangdir = IriTerm.parse(SparqlExprIris.strlangdir);

  /// `sparql:strlen`.
  static final IriTerm strlen = IriTerm.parse(SparqlExprIris.strlen);

  /// `sparql:strstarts`.
  static final IriTerm strstarts = IriTerm.parse(SparqlExprIris.strstarts);

  /// `sparql:struuid`.
  static final IriTerm struuid = IriTerm.parse(SparqlExprIris.struuid);

  /// `sparql:subject`.
  static final IriTerm subject = IriTerm.parse(SparqlExprIris.subject);

  /// `sparql:substr`.
  static final IriTerm substr = IriTerm.parse(SparqlExprIris.substr);

  /// `sparql:subtract`.
  static final IriTerm subtract = IriTerm.parse(SparqlExprIris.subtract);

  /// `sparql:timezone`.
  static final IriTerm timezone = IriTerm.parse(SparqlExprIris.timezone);

  /// `sparql:triple`.
  static final IriTerm triple = IriTerm.parse(SparqlExprIris.triple);

  /// `sparql:tz`.
  static final IriTerm tz = IriTerm.parse(SparqlExprIris.tz);

  /// `sparql:ucase`.
  static final IriTerm ucase = IriTerm.parse(SparqlExprIris.ucase);

  /// `sparql:unary-minus`.
  static final IriTerm unaryMinus = IriTerm.parse(SparqlExprIris.unaryMinus);

  /// `sparql:unary-plus`.
  static final IriTerm unaryPlus = IriTerm.parse(SparqlExprIris.unaryPlus);

  /// `sparql:uri`.
  static final IriTerm uri = IriTerm.parse(SparqlExprIris.uri);

  /// `sparql:uuid`.
  static final IriTerm uuid = IriTerm.parse(SparqlExprIris.uuid);

  /// `sparql:year`.
  static final IriTerm year = IriTerm.parse(SparqlExprIris.year);
}
