import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show
        BlankNode,
        Graph,
        InMemoryGraph,
        IriTerm,
        Rdf,
        RdfSubject,
        Triple,
        UnmodifiableGraphView;

import '../sparql_iri_utils.dart' show validateHttpEndpointBase;
import 'service_description_vocab.dart';

/// Builds an immutable W3C SPARQL 1.2 Service Description RDF [Graph] for
/// [endpointIri].
///
/// Asserts `(subject, rdf:type, sd:Service)` and
/// `(subject, sd:endpoint, <endpointIri>)` on [serviceNode] (or a fresh
/// [BlankNode] when omitted), types every [extensionFunctions] entry as
/// `sd:Function` and every [extensionAggregates] entry as `sd:Aggregate`, and
/// appends any static dataset, VoID, DCAT, or custom triples from
/// [additionalTriples].
///
/// Throws [ArgumentError] if [endpointIri] is not a canonical `http`/`https`
/// endpoint IRI without `userInfo`, `?query`, `#fragment`, or `.`/`..` dot
/// segments.
Graph buildSparqlServiceDescription({
  required Iri endpointIri,
  RdfSubject? serviceNode,
  Iterable<IriTerm> supportedLanguages = const <IriTerm>[],
  Iterable<IriTerm> supportedVersions = const <IriTerm>[],
  Iterable<IriTerm> features = const <IriTerm>[],
  Iterable<IriTerm> resultFormats = const <IriTerm>[],
  Iterable<IriTerm> inputFormats = const <IriTerm>[],
  Iterable<IriTerm> extensionFunctions = const <IriTerm>[],
  Iterable<IriTerm> extensionAggregates = const <IriTerm>[],
  Iterable<IriTerm> languageExtensions = const <IriTerm>[],
  Iterable<IriTerm> propertyFeatures = const <IriTerm>[],
  IriTerm? defaultEntailmentRegime,
  Iterable<IriTerm> defaultSupportedEntailmentProfiles = const <IriTerm>[],
  Iterable<Triple> additionalTriples = const <Triple>[],
}) {
  validateHttpEndpointBase(
    endpointIri,
    argName: 'endpointIri',
    allowQuery: false,
  );
  if (endpointIri.hasUserInfo) {
    throw ArgumentError.value(
      endpointIri,
      'endpointIri',
      'endpointIri must not contain authority userInfo credentials.',
    );
  }

  final subject = serviceNode ?? BlankNode();
  final graph = InMemoryGraph()
    ..add(Triple(subject, Rdf.type, Sd.service))
    ..add(Triple(subject, Sd.endpoint, IriTerm(endpointIri)));

  for (final lang in supportedLanguages) {
    graph.add(Triple(subject, Sd.supportedLanguage, lang));
  }
  for (final ver in supportedVersions) {
    graph.add(Triple(subject, Sd.supportedVersion, ver));
  }
  for (final feat in features) {
    graph.add(Triple(subject, Sd.feature, feat));
  }
  for (final fmt in resultFormats) {
    graph.add(Triple(subject, Sd.resultFormat, fmt));
  }
  for (final fmt in inputFormats) {
    graph.add(Triple(subject, Sd.inputFormat, fmt));
  }
  for (final fn in extensionFunctions) {
    graph
      ..add(Triple(subject, Sd.extensionFunction, fn))
      ..add(Triple(fn, Rdf.type, Sd.function));
  }
  for (final agg in extensionAggregates) {
    graph
      ..add(Triple(subject, Sd.extensionAggregate, agg))
      ..add(Triple(agg, Rdf.type, Sd.aggregate));
  }
  for (final ext in languageExtensions) {
    graph.add(Triple(subject, Sd.languageExtension, ext));
  }
  for (final prop in propertyFeatures) {
    graph.add(Triple(subject, Sd.propertyFeature, prop));
  }
  if (defaultEntailmentRegime != null) {
    graph.add(
      Triple(subject, Sd.defaultEntailmentRegime, defaultEntailmentRegime),
    );
  }
  for (final profile in defaultSupportedEntailmentProfiles) {
    graph.add(Triple(subject, Sd.defaultSupportedEntailmentProfile, profile));
  }
  if (additionalTriples.isNotEmpty) {
    graph.addAll(additionalTriples);
  }

  return UnmodifiableGraphView(graph);
}
