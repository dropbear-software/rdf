/// Raw IRI string catalog ([SparqlExprIris]) for the W3C SHACL 1.2 Node
/// Expressions SPARQL function vocabulary (`http://www.w3.org/ns/sparql#`).
///
/// Named [SparqlExprIris] (paired with `SparqlExpr`) so exports do not collide
/// with `package:sparql`. Covers all `77` `sparql:<localName>` function terms
/// defined by the W3C SHACL 1.2 Node Expressions SPARQL ontology (`78`
/// `const String` constants including [SparqlExprIris.namespace]), converting
/// hyphenated local names to `lowerCamelCase`, acronym suffixes `isIRI` and
/// `isURI` to [SparqlExprIris.isIri] and [SparqlExprIris.isUri], and the Dart
/// reserved word `sparql:if` to [SparqlExprIris.if_].
library;

/// W3C SHACL 1.2 Node Expressions SPARQL function
/// (`http://www.w3.org/ns/sparql#`) raw IRI string catalog.
abstract final class SparqlExprIris {
  /// The W3C SPARQL function namespace (`http://www.w3.org/ns/sparql#`).
  static const String namespace = 'http://www.w3.org/ns/sparql#';

  /// `sparql:abs`.
  static const String abs = '${namespace}abs';

  /// `sparql:bnode`.
  static const String bnode = '${namespace}bnode';

  /// `sparql:bound`.
  static const String bound = '${namespace}bound';

  /// `sparql:ceil`.
  static const String ceil = '${namespace}ceil';

  /// `sparql:coalesce`.
  static const String coalesce = '${namespace}coalesce';

  /// `sparql:concat`.
  static const String concat = '${namespace}concat';

  /// `sparql:contains`.
  static const String contains = '${namespace}contains';

  /// `sparql:datatype`.
  static const String datatype = '${namespace}datatype';

  /// `sparql:day`.
  static const String day = '${namespace}day';

  /// `sparql:divide`.
  static const String divide = '${namespace}divide';

  /// `sparql:encode-for-uri`.
  static const String encodeForUri = '${namespace}encode-for-uri';

  /// `sparql:equals`.
  static const String equals = '${namespace}equals';

  /// `sparql:floor`.
  static const String floor = '${namespace}floor';

  /// `sparql:greater-than`.
  static const String greaterThan = '${namespace}greater-than';

  /// `sparql:greater-than-or-equal`.
  static const String greaterThanOrEqual = '${namespace}greater-than-or-equal';

  /// `sparql:hasLang`.
  static const String hasLang = '${namespace}hasLang';

  /// `sparql:hasLangdir`.
  static const String hasLangdir = '${namespace}hasLangdir';

  /// `sparql:hours`.
  static const String hours = '${namespace}hours';

  /// `sparql:if`.
  static const String if_ = '${namespace}if';

  /// `sparql:iri`.
  static const String iri = '${namespace}iri';

  /// `sparql:isBlank`.
  static const String isBlank = '${namespace}isBlank';

  /// `sparql:isIRI`.
  static const String isIri = '${namespace}isIRI';

  /// `sparql:isLiteral`.
  static const String isLiteral = '${namespace}isLiteral';

  /// `sparql:isNumeric`.
  static const String isNumeric = '${namespace}isNumeric';

  /// `sparql:isTriple`.
  static const String isTriple = '${namespace}isTriple';

  /// `sparql:isURI`.
  static const String isUri = '${namespace}isURI';

  /// `sparql:lang`.
  static const String lang = '${namespace}lang';

  /// `sparql:langMatches`.
  static const String langMatches = '${namespace}langMatches';

  /// `sparql:langdir`.
  static const String langdir = '${namespace}langdir';

  /// `sparql:lcase`.
  static const String lcase = '${namespace}lcase';

  /// `sparql:less-than`.
  static const String lessThan = '${namespace}less-than';

  /// `sparql:less-than-or-equal`.
  static const String lessThanOrEqual = '${namespace}less-than-or-equal';

  /// `sparql:logical-and`.
  static const String logicalAnd = '${namespace}logical-and';

  /// `sparql:logical-not`.
  static const String logicalNot = '${namespace}logical-not';

  /// `sparql:logical-or`.
  static const String logicalOr = '${namespace}logical-or';

  /// `sparql:md5`.
  static const String md5 = '${namespace}md5';

  /// `sparql:minutes`.
  static const String minutes = '${namespace}minutes';

  /// `sparql:month`.
  static const String month = '${namespace}month';

  /// `sparql:multiply`.
  static const String multiply = '${namespace}multiply';

  /// `sparql:not-equals`.
  static const String notEquals = '${namespace}not-equals';

  /// `sparql:now`.
  static const String now = '${namespace}now';

  /// `sparql:object`.
  static const String object = '${namespace}object';

  /// `sparql:plus`.
  static const String plus = '${namespace}plus';

  /// `sparql:predicate`.
  static const String predicate = '${namespace}predicate';

  /// `sparql:rand`.
  static const String rand = '${namespace}rand';

  /// `sparql:regex`.
  static const String regex = '${namespace}regex';

  /// `sparql:replace`.
  static const String replace = '${namespace}replace';

  /// `sparql:round`.
  static const String round = '${namespace}round';

  /// `sparql:sameTerm`.
  static const String sameTerm = '${namespace}sameTerm';

  /// `sparql:sameValue`.
  static const String sameValue = '${namespace}sameValue';

  /// `sparql:seconds`.
  static const String seconds = '${namespace}seconds';

  /// `sparql:sha1`.
  static const String sha1 = '${namespace}sha1';

  /// `sparql:sha256`.
  static const String sha256 = '${namespace}sha256';

  /// `sparql:sha384`.
  static const String sha384 = '${namespace}sha384';

  /// `sparql:sha512`.
  static const String sha512 = '${namespace}sha512';

  /// `sparql:str`.
  static const String str = '${namespace}str';

  /// `sparql:strafter`.
  static const String strafter = '${namespace}strafter';

  /// `sparql:strbefore`.
  static const String strbefore = '${namespace}strbefore';

  /// `sparql:strdt`.
  static const String strdt = '${namespace}strdt';

  /// `sparql:strends`.
  static const String strends = '${namespace}strends';

  /// `sparql:strlang`.
  static const String strlang = '${namespace}strlang';

  /// `sparql:strlangdir`.
  static const String strlangdir = '${namespace}strlangdir';

  /// `sparql:strlen`.
  static const String strlen = '${namespace}strlen';

  /// `sparql:strstarts`.
  static const String strstarts = '${namespace}strstarts';

  /// `sparql:struuid`.
  static const String struuid = '${namespace}struuid';

  /// `sparql:subject`.
  static const String subject = '${namespace}subject';

  /// `sparql:substr`.
  static const String substr = '${namespace}substr';

  /// `sparql:subtract`.
  static const String subtract = '${namespace}subtract';

  /// `sparql:timezone`.
  static const String timezone = '${namespace}timezone';

  /// `sparql:triple`.
  static const String triple = '${namespace}triple';

  /// `sparql:tz`.
  static const String tz = '${namespace}tz';

  /// `sparql:ucase`.
  static const String ucase = '${namespace}ucase';

  /// `sparql:unary-minus`.
  static const String unaryMinus = '${namespace}unary-minus';

  /// `sparql:unary-plus`.
  static const String unaryPlus = '${namespace}unary-plus';

  /// `sparql:uri`.
  static const String uri = '${namespace}uri';

  /// `sparql:uuid`.
  static const String uuid = '${namespace}uuid';

  /// `sparql:year`.
  static const String year = '${namespace}year';
}

/// The `77` SPARQL function IRI strings defined in [SparqlExprIris] (excluding
/// [SparqlExprIris.namespace]).
const Set<String> kKnownSparqlExprTermIris = <String>{
  SparqlExprIris.abs,
  SparqlExprIris.bnode,
  SparqlExprIris.bound,
  SparqlExprIris.ceil,
  SparqlExprIris.coalesce,
  SparqlExprIris.concat,
  SparqlExprIris.contains,
  SparqlExprIris.datatype,
  SparqlExprIris.day,
  SparqlExprIris.divide,
  SparqlExprIris.encodeForUri,
  SparqlExprIris.equals,
  SparqlExprIris.floor,
  SparqlExprIris.greaterThan,
  SparqlExprIris.greaterThanOrEqual,
  SparqlExprIris.hasLang,
  SparqlExprIris.hasLangdir,
  SparqlExprIris.hours,
  SparqlExprIris.if_,
  SparqlExprIris.iri,
  SparqlExprIris.isBlank,
  SparqlExprIris.isIri,
  SparqlExprIris.isLiteral,
  SparqlExprIris.isNumeric,
  SparqlExprIris.isTriple,
  SparqlExprIris.isUri,
  SparqlExprIris.lang,
  SparqlExprIris.langMatches,
  SparqlExprIris.langdir,
  SparqlExprIris.lcase,
  SparqlExprIris.lessThan,
  SparqlExprIris.lessThanOrEqual,
  SparqlExprIris.logicalAnd,
  SparqlExprIris.logicalNot,
  SparqlExprIris.logicalOr,
  SparqlExprIris.md5,
  SparqlExprIris.minutes,
  SparqlExprIris.month,
  SparqlExprIris.multiply,
  SparqlExprIris.notEquals,
  SparqlExprIris.now,
  SparqlExprIris.object,
  SparqlExprIris.plus,
  SparqlExprIris.predicate,
  SparqlExprIris.rand,
  SparqlExprIris.regex,
  SparqlExprIris.replace,
  SparqlExprIris.round,
  SparqlExprIris.sameTerm,
  SparqlExprIris.sameValue,
  SparqlExprIris.seconds,
  SparqlExprIris.sha1,
  SparqlExprIris.sha256,
  SparqlExprIris.sha384,
  SparqlExprIris.sha512,
  SparqlExprIris.str,
  SparqlExprIris.strafter,
  SparqlExprIris.strbefore,
  SparqlExprIris.strdt,
  SparqlExprIris.strends,
  SparqlExprIris.strlang,
  SparqlExprIris.strlangdir,
  SparqlExprIris.strlen,
  SparqlExprIris.strstarts,
  SparqlExprIris.struuid,
  SparqlExprIris.subject,
  SparqlExprIris.substr,
  SparqlExprIris.subtract,
  SparqlExprIris.timezone,
  SparqlExprIris.triple,
  SparqlExprIris.tz,
  SparqlExprIris.ucase,
  SparqlExprIris.unaryMinus,
  SparqlExprIris.unaryPlus,
  SparqlExprIris.uri,
  SparqlExprIris.uuid,
  SparqlExprIris.year,
};
