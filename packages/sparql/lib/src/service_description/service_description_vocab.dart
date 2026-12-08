import 'package:rdf_dart/rdf_dart.dart' show IriTerm;

/// W3C SPARQL 1.2 Service Description
/// (`http://www.w3.org/ns/sparql-service-description#`) `const String` IRI
/// constants.
abstract final class SdIris {
  /// Standard W3C SPARQL Service Description namespace IRI prefix.
  static const String namespace =
      'http://www.w3.org/ns/sparql-service-description#';

  // --- Properties (20) ---

  /// IRI for `sd:endpoint`.
  static const String endpoint = '${namespace}endpoint';

  /// IRI for `sd:feature`.
  static const String feature = '${namespace}feature';

  /// IRI for `sd:defaultEntailmentRegime`.
  static const String defaultEntailmentRegime =
      '${namespace}defaultEntailmentRegime';

  /// IRI for `sd:entailmentRegime`.
  static const String entailmentRegime = '${namespace}entailmentRegime';

  /// IRI for `sd:defaultSupportedEntailmentProfile`.
  static const String defaultSupportedEntailmentProfile =
      '${namespace}defaultSupportedEntailmentProfile';

  /// IRI for `sd:supportedEntailmentProfile`.
  static const String supportedEntailmentProfile =
      '${namespace}supportedEntailmentProfile';

  /// IRI for `sd:extensionFunction`.
  static const String extensionFunction = '${namespace}extensionFunction';

  /// IRI for `sd:extensionAggregate`.
  static const String extensionAggregate = '${namespace}extensionAggregate';

  /// IRI for `sd:languageExtension`.
  static const String languageExtension = '${namespace}languageExtension';

  /// IRI for `sd:supportedLanguage`.
  static const String supportedLanguage = '${namespace}supportedLanguage';

  /// IRI for `sd:supportedVersion`.
  static const String supportedVersion = '${namespace}supportedVersion';

  /// IRI for `sd:propertyFeature`.
  static const String propertyFeature = '${namespace}propertyFeature';

  /// IRI for `sd:defaultDataset`.
  static const String defaultDataset = '${namespace}defaultDataset';

  /// IRI for `sd:availableGraphs`.
  static const String availableGraphs = '${namespace}availableGraphs';

  /// IRI for `sd:resultFormat`.
  static const String resultFormat = '${namespace}resultFormat';

  /// IRI for `sd:inputFormat`.
  static const String inputFormat = '${namespace}inputFormat';

  /// IRI for `sd:defaultGraph`.
  static const String defaultGraph = '${namespace}defaultGraph';

  /// IRI for `sd:namedGraph`.
  static const String namedGraph = '${namespace}namedGraph';

  /// IRI for `sd:name`.
  static const String name = '${namespace}name';

  /// IRI for `sd:graph`.
  static const String graph = '${namespace}graph';

  // --- Classes (11; *Class suffix where local name collides with property) ---

  /// IRI for `sd:Service`.
  static const String service = '${namespace}Service';

  /// IRI for `sd:Feature`.
  static const String featureClass = '${namespace}Feature';

  /// IRI for `sd:Language`.
  static const String language = '${namespace}Language';

  /// IRI for `sd:Function`.
  static const String function = '${namespace}Function';

  /// IRI for `sd:Aggregate`.
  static const String aggregate = '${namespace}Aggregate';

  /// IRI for `sd:EntailmentRegime`.
  static const String entailmentRegimeClass = '${namespace}EntailmentRegime';

  /// IRI for `sd:EntailmentProfile`.
  static const String entailmentProfile = '${namespace}EntailmentProfile';

  /// IRI for `sd:GraphCollection`.
  static const String graphCollection = '${namespace}GraphCollection';

  /// IRI for `sd:Dataset`.
  static const String dataset = '${namespace}Dataset';

  /// IRI for `sd:Graph`.
  static const String graphClass = '${namespace}Graph';

  /// IRI for `sd:NamedGraph`.
  static const String namedGraphClass = '${namespace}NamedGraph';

  // --- Named Instances (10) ---

  /// IRI for `sd:SPARQL10Query`.
  static const String sparql10Query = '${namespace}SPARQL10Query';

  /// IRI for `sd:SPARQL11Query`.
  static const String sparql11Query = '${namespace}SPARQL11Query';

  /// IRI for `sd:SPARQL11Update`.
  static const String sparql11Update = '${namespace}SPARQL11Update';

  /// IRI for SPARQL 1.2 `sd:SPARQLQuery`.
  static const String sparqlQuery = '${namespace}SPARQLQuery';

  /// IRI for SPARQL 1.2 `sd:SPARQLUpdate`.
  static const String sparqlUpdate = '${namespace}SPARQLUpdate';

  /// IRI for `sd:DereferencesURIs`.
  static const String dereferencesUris = '${namespace}DereferencesURIs';

  /// IRI for `sd:UnionDefaultGraph`.
  static const String unionDefaultGraph = '${namespace}UnionDefaultGraph';

  /// IRI for `sd:RequiresDataset`.
  static const String requiresDataset = '${namespace}RequiresDataset';

  /// IRI for `sd:EmptyGraphs`.
  static const String emptyGraphs = '${namespace}EmptyGraphs';

  /// IRI for `sd:BasicFederatedQuery`.
  static const String basicFederatedQuery = '${namespace}BasicFederatedQuery';
}

/// W3C SPARQL 1.2 Service Description
/// (`http://www.w3.org/ns/sparql-service-description#`) lazy [IriTerm]
/// vocabulary catalog.
abstract final class Sd {
  // --- Properties (20) ---

  /// `sd:endpoint`.
  static final IriTerm endpoint = IriTerm.parse(SdIris.endpoint);

  /// `sd:feature`.
  static final IriTerm feature = IriTerm.parse(SdIris.feature);

  /// `sd:defaultEntailmentRegime`.
  static final IriTerm defaultEntailmentRegime = IriTerm.parse(
    SdIris.defaultEntailmentRegime,
  );

  /// `sd:entailmentRegime`.
  static final IriTerm entailmentRegime = IriTerm.parse(
    SdIris.entailmentRegime,
  );

  /// `sd:defaultSupportedEntailmentProfile`.
  static final IriTerm defaultSupportedEntailmentProfile = IriTerm.parse(
    SdIris.defaultSupportedEntailmentProfile,
  );

  /// `sd:supportedEntailmentProfile`.
  static final IriTerm supportedEntailmentProfile = IriTerm.parse(
    SdIris.supportedEntailmentProfile,
  );

  /// `sd:extensionFunction`.
  static final IriTerm extensionFunction = IriTerm.parse(
    SdIris.extensionFunction,
  );

  /// `sd:extensionAggregate`.
  static final IriTerm extensionAggregate = IriTerm.parse(
    SdIris.extensionAggregate,
  );

  /// `sd:languageExtension`.
  static final IriTerm languageExtension = IriTerm.parse(
    SdIris.languageExtension,
  );

  /// `sd:supportedLanguage`.
  static final IriTerm supportedLanguage = IriTerm.parse(
    SdIris.supportedLanguage,
  );

  /// `sd:supportedVersion`.
  static final IriTerm supportedVersion = IriTerm.parse(
    SdIris.supportedVersion,
  );

  /// `sd:propertyFeature`.
  static final IriTerm propertyFeature = IriTerm.parse(SdIris.propertyFeature);

  /// `sd:defaultDataset`.
  static final IriTerm defaultDataset = IriTerm.parse(SdIris.defaultDataset);

  /// `sd:availableGraphs`.
  static final IriTerm availableGraphs = IriTerm.parse(SdIris.availableGraphs);

  /// `sd:resultFormat`.
  static final IriTerm resultFormat = IriTerm.parse(SdIris.resultFormat);

  /// `sd:inputFormat`.
  static final IriTerm inputFormat = IriTerm.parse(SdIris.inputFormat);

  /// `sd:defaultGraph`.
  static final IriTerm defaultGraph = IriTerm.parse(SdIris.defaultGraph);

  /// `sd:namedGraph`.
  static final IriTerm namedGraph = IriTerm.parse(SdIris.namedGraph);

  /// `sd:name`.
  static final IriTerm name = IriTerm.parse(SdIris.name);

  /// `sd:graph`.
  static final IriTerm graph = IriTerm.parse(SdIris.graph);

  // --- Classes (11) ---

  /// `sd:Service`.
  static final IriTerm service = IriTerm.parse(SdIris.service);

  /// `sd:Feature`.
  static final IriTerm featureClass = IriTerm.parse(SdIris.featureClass);

  /// `sd:Language`.
  static final IriTerm language = IriTerm.parse(SdIris.language);

  /// `sd:Function`.
  static final IriTerm function = IriTerm.parse(SdIris.function);

  /// `sd:Aggregate`.
  static final IriTerm aggregate = IriTerm.parse(SdIris.aggregate);

  /// `sd:EntailmentRegime`.
  static final IriTerm entailmentRegimeClass = IriTerm.parse(
    SdIris.entailmentRegimeClass,
  );

  /// `sd:EntailmentProfile`.
  static final IriTerm entailmentProfile = IriTerm.parse(
    SdIris.entailmentProfile,
  );

  /// `sd:GraphCollection`.
  static final IriTerm graphCollection = IriTerm.parse(SdIris.graphCollection);

  /// `sd:Dataset`.
  static final IriTerm dataset = IriTerm.parse(SdIris.dataset);

  /// `sd:Graph`.
  static final IriTerm graphClass = IriTerm.parse(SdIris.graphClass);

  /// `sd:NamedGraph`.
  static final IriTerm namedGraphClass = IriTerm.parse(SdIris.namedGraphClass);

  // --- Named Instances (10) ---

  /// `sd:SPARQL10Query`.
  static final IriTerm sparql10Query = IriTerm.parse(SdIris.sparql10Query);

  /// `sd:SPARQL11Query`.
  static final IriTerm sparql11Query = IriTerm.parse(SdIris.sparql11Query);

  /// `sd:SPARQL11Update`.
  static final IriTerm sparql11Update = IriTerm.parse(SdIris.sparql11Update);

  /// SPARQL 1.2 `sd:SPARQLQuery`.
  static final IriTerm sparqlQuery = IriTerm.parse(SdIris.sparqlQuery);

  /// SPARQL 1.2 `sd:SPARQLUpdate`.
  static final IriTerm sparqlUpdate = IriTerm.parse(SdIris.sparqlUpdate);

  /// `sd:DereferencesURIs`.
  static final IriTerm dereferencesUris = IriTerm.parse(
    SdIris.dereferencesUris,
  );

  /// `sd:UnionDefaultGraph`.
  static final IriTerm unionDefaultGraph = IriTerm.parse(
    SdIris.unionDefaultGraph,
  );

  /// `sd:RequiresDataset`.
  static final IriTerm requiresDataset = IriTerm.parse(SdIris.requiresDataset);

  /// `sd:EmptyGraphs`.
  static final IriTerm emptyGraphs = IriTerm.parse(SdIris.emptyGraphs);

  /// `sd:BasicFederatedQuery`.
  static final IriTerm basicFederatedQuery = IriTerm.parse(
    SdIris.basicFederatedQuery,
  );
}

/// W3C SPARQL Version (`http://www.w3.org/ns/sparql#`) `const String` IRI
/// constants.
abstract final class SparqlVersionIris {
  /// Standard W3C SPARQL namespace IRI prefix.
  static const String namespace = 'http://www.w3.org/ns/sparql#';

  /// IRI for `sparql:version-1.0`.
  static const String version10 = '${namespace}version-1.0';

  /// IRI for `sparql:version-1.1`.
  static const String version11 = '${namespace}version-1.1';

  /// IRI for `sparql:version-1.2-basic`.
  static const String version12Basic = '${namespace}version-1.2-basic';

  /// IRI for `sparql:version-1.2`.
  static const String version12 = '${namespace}version-1.2';
}

/// W3C SPARQL Version (`http://www.w3.org/ns/sparql#`) lazy [IriTerm]
/// vocabulary catalog.
abstract final class SparqlVersions {
  /// `sparql:version-1.0`.
  static final IriTerm version10 = IriTerm.parse(SparqlVersionIris.version10);

  /// `sparql:version-1.1`.
  static final IriTerm version11 = IriTerm.parse(SparqlVersionIris.version11);

  /// `sparql:version-1.2-basic`.
  static final IriTerm version12Basic = IriTerm.parse(
    SparqlVersionIris.version12Basic,
  );

  /// `sparql:version-1.2`.
  static final IriTerm version12 = IriTerm.parse(SparqlVersionIris.version12);
}

/// W3C Unique URIs for File Formats (`http://www.w3.org/ns/formats/`)
/// `const String` IRI constants.
abstract final class W3cFormatIris {
  /// Standard W3C Formats namespace IRI prefix.
  static const String namespace = 'http://www.w3.org/ns/formats/';

  /// IRI for `format:Format`.
  static const String formatClass = '${namespace}Format';

  /// IRI for `format:media_type`.
  static const String mediaType = '${namespace}media_type';

  /// IRI for `format:preferred_suffix`.
  static const String preferredSuffix = '${namespace}preferred_suffix';

  /// IRI for `format:Turtle`.
  static const String turtle = '${namespace}Turtle';

  /// IRI for `format:N-Triples`.
  static const String nTriples = '${namespace}N-Triples';

  /// IRI for `format:N-Quads`.
  static const String nQuads = '${namespace}N-Quads';

  /// IRI for `format:TriG`.
  static const String triG = '${namespace}TriG';

  /// IRI for `format:JSON-LD`.
  static const String jsonLd = '${namespace}JSON-LD';

  /// IRI for `format:RDF_XML`.
  static const String rdfXml = '${namespace}RDF_XML';

  /// IRI for `format:N3`.
  static const String n3 = '${namespace}N3';

  /// IRI for `format:RDFa`.
  static const String rdfa = '${namespace}RDFa';

  /// IRI for `format:SPARQL_Results_JSON`.
  static const String sparqlResultsJson = '${namespace}SPARQL_Results_JSON';

  /// IRI for `format:SPARQL_Results_XML`.
  static const String sparqlResultsXml = '${namespace}SPARQL_Results_XML';

  /// IRI for `format:SPARQL_Results_CSV`.
  static const String sparqlResultsCsv = '${namespace}SPARQL_Results_CSV';

  /// IRI for `format:SPARQL_Results_TSV`.
  static const String sparqlResultsTsv = '${namespace}SPARQL_Results_TSV';
}

/// W3C Unique URIs for File Formats (`http://www.w3.org/ns/formats/`) lazy
/// [IriTerm] vocabulary catalog.
abstract final class W3cFormats {
  /// `format:Format`.
  static final IriTerm formatClass = IriTerm.parse(W3cFormatIris.formatClass);

  /// `format:media_type`.
  static final IriTerm mediaType = IriTerm.parse(W3cFormatIris.mediaType);

  /// `format:preferred_suffix`.
  static final IriTerm preferredSuffix = IriTerm.parse(
    W3cFormatIris.preferredSuffix,
  );

  /// `format:Turtle`.
  static final IriTerm turtle = IriTerm.parse(W3cFormatIris.turtle);

  /// `format:N-Triples`.
  static final IriTerm nTriples = IriTerm.parse(W3cFormatIris.nTriples);

  /// `format:N-Quads`.
  static final IriTerm nQuads = IriTerm.parse(W3cFormatIris.nQuads);

  /// `format:TriG`.
  static final IriTerm triG = IriTerm.parse(W3cFormatIris.triG);

  /// `format:JSON-LD`.
  static final IriTerm jsonLd = IriTerm.parse(W3cFormatIris.jsonLd);

  /// `format:RDF_XML`.
  static final IriTerm rdfXml = IriTerm.parse(W3cFormatIris.rdfXml);

  /// `format:N3`.
  static final IriTerm n3 = IriTerm.parse(W3cFormatIris.n3);

  /// `format:RDFa`.
  static final IriTerm rdfa = IriTerm.parse(W3cFormatIris.rdfa);

  /// `format:SPARQL_Results_JSON`.
  static final IriTerm sparqlResultsJson = IriTerm.parse(
    W3cFormatIris.sparqlResultsJson,
  );

  /// `format:SPARQL_Results_XML`.
  static final IriTerm sparqlResultsXml = IriTerm.parse(
    W3cFormatIris.sparqlResultsXml,
  );

  /// `format:SPARQL_Results_CSV`.
  static final IriTerm sparqlResultsCsv = IriTerm.parse(
    W3cFormatIris.sparqlResultsCsv,
  );

  /// `format:SPARQL_Results_TSV`.
  static final IriTerm sparqlResultsTsv = IriTerm.parse(
    W3cFormatIris.sparqlResultsTsv,
  );
}

/// W3C Semantic Web Entailment Regimes (`http://www.w3.org/ns/entailment/`)
/// `const String` IRI constants.
abstract final class W3cEntailmentRegimeIris {
  /// Standard W3C Entailment Regimes namespace IRI prefix.
  static const String namespace = 'http://www.w3.org/ns/entailment/';

  /// IRI for `entailment:Simple`.
  static const String simple = '${namespace}Simple';

  /// IRI for `entailment:RDF`.
  static const String rdf = '${namespace}RDF';

  /// IRI for `entailment:RDFS`.
  static const String rdfs = '${namespace}RDFS';

  /// IRI for `entailment:D`.
  static const String d = '${namespace}D';

  /// IRI for `entailment:OWL-Direct`.
  static const String owlDirect = '${namespace}OWL-Direct';

  /// IRI for `entailment:OWL-RDF-Based`.
  static const String owlRdfBased = '${namespace}OWL-RDF-Based';

  /// IRI for `entailment:RIF`.
  static const String rif = '${namespace}RIF';
}

/// W3C Semantic Web Entailment Regimes (`http://www.w3.org/ns/entailment/`)
/// lazy [IriTerm] vocabulary catalog.
abstract final class W3cEntailmentRegimes {
  /// `entailment:Simple`.
  static final IriTerm simple = IriTerm.parse(W3cEntailmentRegimeIris.simple);

  /// `entailment:RDF`.
  static final IriTerm rdf = IriTerm.parse(W3cEntailmentRegimeIris.rdf);

  /// `entailment:RDFS`.
  static final IriTerm rdfs = IriTerm.parse(W3cEntailmentRegimeIris.rdfs);

  /// `entailment:D`.
  static final IriTerm d = IriTerm.parse(W3cEntailmentRegimeIris.d);

  /// `entailment:OWL-Direct`.
  static final IriTerm owlDirect = IriTerm.parse(
    W3cEntailmentRegimeIris.owlDirect,
  );

  /// `entailment:OWL-RDF-Based`.
  static final IriTerm owlRdfBased = IriTerm.parse(
    W3cEntailmentRegimeIris.owlRdfBased,
  );

  /// `entailment:RIF`.
  static final IriTerm rif = IriTerm.parse(W3cEntailmentRegimeIris.rif);
}

/// W3C OWL 2 Profiles (`http://www.w3.org/ns/owl-profile/`) `const String` IRI
/// constants.
abstract final class Owl2ProfileIris {
  /// Standard W3C OWL 2 Profiles namespace IRI prefix.
  static const String namespace = 'http://www.w3.org/ns/owl-profile/';

  /// IRI for `owl-profile:EL`.
  static const String el = '${namespace}EL';

  /// IRI for `owl-profile:QL`.
  static const String ql = '${namespace}QL';

  /// IRI for `owl-profile:RL`.
  static const String rl = '${namespace}RL';

  /// IRI for `owl-profile:DL`.
  static const String dl = '${namespace}DL';

  /// IRI for `owl-profile:Full`.
  static const String full = '${namespace}Full';
}

/// W3C OWL 2 Profiles (`http://www.w3.org/ns/owl-profile/`) lazy [IriTerm]
/// vocabulary catalog.
abstract final class Owl2Profiles {
  /// `owl-profile:EL`.
  static final IriTerm el = IriTerm.parse(Owl2ProfileIris.el);

  /// `owl-profile:QL`.
  static final IriTerm ql = IriTerm.parse(Owl2ProfileIris.ql);

  /// `owl-profile:RL`.
  static final IriTerm rl = IriTerm.parse(Owl2ProfileIris.rl);

  /// `owl-profile:DL`.
  static final IriTerm dl = IriTerm.parse(Owl2ProfileIris.dl);

  /// `owl-profile:Full`.
  static final IriTerm full = IriTerm.parse(Owl2ProfileIris.full);
}
