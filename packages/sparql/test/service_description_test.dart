import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rdf_dart/ntriples.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:sparql/protocol_server.dart';
import 'package:sparql/service_description.dart';
import 'package:test/test.dart';

final class _NoopQueryExecutor implements SparqlQueryExecutor {
  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => SparqlAskResult(true);

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => SparqlSelectResults(
    variables: const <String>[],
    bindings: const <Map<String, RdfTerm>>[],
  );

  @override
  Future<bool> ask(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => true;

  @override
  Future<Graph> construct(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => Graph();

  @override
  Future<Graph> describe(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async => Graph();

  @override
  Future<void> close() async {}
}

final class _OversizedLengthGraph implements Graph {
  final Graph _delegate;
  final int reportedLength;

  const _OversizedLengthGraph(this._delegate, this.reportedLength);

  @override
  int get length => reportedLength;

  @override
  bool get isEmpty => reportedLength == 0;

  @override
  bool get isNotEmpty => reportedLength > 0;

  @override
  bool get isGround => _delegate.isGround;

  @override
  RdfVersionProfile get minimumProfile => _delegate.minimumProfile;

  @override
  Set<Triple> get triples => _delegate.triples;

  @override
  Iterable<RdfSubject> get subjects => _delegate.subjects;

  @override
  Iterable<IriTerm> get predicates => _delegate.predicates;

  @override
  Iterable<RdfTerm> get objects => _delegate.objects;

  @override
  bool contains(Triple triple) => _delegate.contains(triple);

  @override
  Iterable<Triple> match({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) => _delegate.match(subject: subject, predicate: predicate, object: object);

  @override
  Iterable<RdfTerm> objectsOf(RdfSubject subject, IriTerm predicate) =>
      _delegate.objectsOf(subject, predicate);

  @override
  bool add(Triple triple) => _delegate.add(triple);

  @override
  void addAll(Iterable<Triple> triples) => _delegate.addAll(triples);

  @override
  Map<BlankNode, BlankNode> mergeFrom(Graph other) =>
      _delegate.mergeFrom(other);

  @override
  bool remove(Triple triple) => _delegate.remove(triple);

  @override
  int removeMatching({
    RdfSubject? subject,
    IriTerm? predicate,
    RdfTerm? object,
  }) => _delegate.removeMatching(
    subject: subject,
    predicate: predicate,
    object: object,
  );

  @override
  void clear() => _delegate.clear();

  @override
  bool containsSameTriples(Graph other) => _delegate.containsSameTriples(other);

  @override
  Graph asUnmodifiable() => _delegate.asUnmodifiable();
}

Future<String> _collectText(SparqlHttpResponse res) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in res.body) {
    builder.add(chunk);
  }
  return utf8.decode(builder.takeBytes());
}

/// Static W3C `sparql11/service-description/manifest.ttl`
/// `:conforms-to-schema` audit (W3C SPARQL Service Description §4.2–§4.4).
///
/// Returns `null` when [graph] conforms for [endpointBaseIri], or a human-
/// readable violation description otherwise.
String? validateW3cServiceDescriptionSchema(Graph graph, Iri endpointBaseIri) {
  final standardProperties = <IriTerm, (IriTerm?, IriTerm?)>{
    Sd.endpoint: (Sd.service, null),
    Sd.feature: (Sd.service, Sd.featureClass),
    Sd.defaultEntailmentRegime: (Sd.service, Sd.entailmentRegimeClass),
    Sd.entailmentRegime: (Sd.namedGraphClass, Sd.entailmentRegimeClass),
    Sd.defaultSupportedEntailmentProfile: (Sd.service, Sd.entailmentProfile),
    Sd.supportedEntailmentProfile: (Sd.namedGraphClass, Sd.entailmentProfile),
    Sd.extensionFunction: (Sd.service, Sd.function),
    Sd.extensionAggregate: (Sd.service, Sd.aggregate),
    Sd.languageExtension: (Sd.service, Sd.featureClass),
    Sd.supportedLanguage: (Sd.service, Sd.language),
    Sd.supportedVersion: (Sd.service, null),
    Sd.propertyFeature: (Sd.service, Sd.featureClass),
    Sd.defaultDataset: (Sd.service, Sd.dataset),
    Sd.availableGraphs: (Sd.service, Sd.graphCollection),
    Sd.resultFormat: (Sd.service, W3cFormats.formatClass),
    Sd.inputFormat: (Sd.service, W3cFormats.formatClass),
    Sd.defaultGraph: (Sd.dataset, Sd.graphClass),
    Sd.namedGraph: (Sd.graphCollection, Sd.namedGraphClass),
    Sd.name: (Sd.namedGraphClass, null),
    Sd.graph: (Sd.namedGraphClass, Sd.graphClass),
  };

  final standardClasses = <IriTerm>{
    Sd.service,
    Sd.featureClass,
    Sd.language,
    Sd.function,
    Sd.aggregate,
    Sd.entailmentRegimeClass,
    Sd.entailmentProfile,
    Sd.graphCollection,
    Sd.dataset,
    Sd.graphClass,
    Sd.namedGraphClass,
  };

  final endpointTerm = IriTerm(endpointBaseIri);
  final endpointTriples = graph.match(
    predicate: Sd.endpoint,
    object: endpointTerm,
  );
  if (endpointTriples.isEmpty) {
    return 'Missing (?service, sd:endpoint, <${endpointBaseIri.value}>).';
  }
  final hasExplicitServiceType = endpointTriples.any(
    (t) => graph
        .match(subject: t.subject, predicate: Rdf.type, object: Sd.service)
        .isNotEmpty,
  );
  if (!hasExplicitServiceType) {
    return 'Endpoint resource lacks explicit (?service, rdf:type, sd:Service).';
  }

  final resourceTypes = <RdfSubject, Set<IriTerm>>{};
  void addType(RdfSubject resource, IriTerm cls) {
    resourceTypes.putIfAbsent(resource, () => <IriTerm>{}).add(cls);
  }

  for (final triple in graph.triples) {
    final pred = triple.predicate;
    final obj = triple.object;
    if (pred == Rdf.type) {
      if (obj is! RdfSubject) {
        return 'rdf:type object must not be a Literal ($obj).';
      }
      if (obj is IriTerm) {
        if (obj.value.startsWith(SdIris.namespace) &&
            !standardClasses.contains(obj)) {
          return 'Unrecognized sd: class IRI ${obj.value}.';
        }
        addType(triple.subject, obj);
      }
      continue;
    }

    if (pred.value.startsWith(SdIris.namespace)) {
      final sig = standardProperties[pred];
      if (sig == null) {
        return 'Unrecognized sd: property IRI ${pred.value}.';
      }
      if (obj is! RdfSubject) {
        return 'sd: property ${pred.value} must have a non-Literal object ($obj).';
      }
      if ((pred == Sd.endpoint || pred == Sd.name) && obj is! IriTerm) {
        return '${pred.value} object must be an IRI, got $obj.';
      }
      final (domain, range) = sig;
      if (domain != null) {
        addType(triple.subject, domain);
      }
      if (range != null) {
        addType(obj, range);
      }
    }
  }

  final featureSubclasses = <IriTerm>{
    Sd.language,
    Sd.function,
    Sd.aggregate,
    Sd.entailmentRegimeClass,
    Sd.entailmentProfile,
  };
  final topDisjointClasses = <IriTerm>{
    Sd.service,
    Sd.featureClass,
    Sd.graphCollection,
    Sd.graphClass,
    Sd.namedGraphClass,
    W3cFormats.formatClass,
  };

  for (final entry in resourceTypes.entries) {
    final resource = entry.key;
    final types = entry.value;
    if (types.contains(Sd.dataset)) {
      types.add(Sd.graphCollection);
    }
    if (types.any(featureSubclasses.contains)) {
      types.add(Sd.featureClass);
    }

    if (types.contains(Sd.dataset) &&
        graph.match(subject: resource, predicate: Sd.defaultGraph).isEmpty) {
      return 'sd:Dataset resource $resource lacks mandatory sd:defaultGraph.';
    }
    if (types.contains(Sd.namedGraphClass) &&
        graph.match(subject: resource, predicate: Sd.name).isEmpty) {
      return 'sd:NamedGraph resource $resource lacks mandatory sd:name.';
    }

    final topMatches = types.where(topDisjointClasses.contains).toList();
    if (topMatches.length > 1) {
      return 'Disjoint top-level class collision on $resource: $topMatches.';
    }
    final subMatches = types.where(featureSubclasses.contains).toList();
    if (subMatches.length > 1) {
      return 'Disjoint sd:Feature subclass collision on $resource: $subMatches.';
    }
  }

  return null;
}

void main() {
  group('Vocabulary catalogs (Sd, SparqlVersions, W3cFormats, W3cEntailmentRegimes, Owl2Profiles)', () {
    test('aligns every const String IRI constant with its lazy IriTerm counterpart across all 5 W3C namespaces', () {
      expect(
        SdIris.namespace,
        'http://www.w3.org/ns/sparql-service-description#',
      );
      final sdPairs = <(String, IriTerm)>[
        // 20 properties:
        (SdIris.endpoint, Sd.endpoint),
        (SdIris.feature, Sd.feature),
        (SdIris.defaultEntailmentRegime, Sd.defaultEntailmentRegime),
        (SdIris.entailmentRegime, Sd.entailmentRegime),
        (
          SdIris.defaultSupportedEntailmentProfile,
          Sd.defaultSupportedEntailmentProfile,
        ),
        (SdIris.supportedEntailmentProfile, Sd.supportedEntailmentProfile),
        (SdIris.extensionFunction, Sd.extensionFunction),
        (SdIris.extensionAggregate, Sd.extensionAggregate),
        (SdIris.languageExtension, Sd.languageExtension),
        (SdIris.supportedLanguage, Sd.supportedLanguage),
        (SdIris.supportedVersion, Sd.supportedVersion),
        (SdIris.propertyFeature, Sd.propertyFeature),
        (SdIris.defaultDataset, Sd.defaultDataset),
        (SdIris.availableGraphs, Sd.availableGraphs),
        (SdIris.resultFormat, Sd.resultFormat),
        (SdIris.inputFormat, Sd.inputFormat),
        (SdIris.defaultGraph, Sd.defaultGraph),
        (SdIris.namedGraph, Sd.namedGraph),
        (SdIris.name, Sd.name),
        (SdIris.graph, Sd.graph),
        // 11 classes:
        (SdIris.service, Sd.service),
        (SdIris.featureClass, Sd.featureClass),
        (SdIris.language, Sd.language),
        (SdIris.function, Sd.function),
        (SdIris.aggregate, Sd.aggregate),
        (SdIris.entailmentRegimeClass, Sd.entailmentRegimeClass),
        (SdIris.entailmentProfile, Sd.entailmentProfile),
        (SdIris.graphCollection, Sd.graphCollection),
        (SdIris.dataset, Sd.dataset),
        (SdIris.graphClass, Sd.graphClass),
        (SdIris.namedGraphClass, Sd.namedGraphClass),
        // 10 instances:
        (SdIris.sparql10Query, Sd.sparql10Query),
        (SdIris.sparql11Query, Sd.sparql11Query),
        (SdIris.sparql11Update, Sd.sparql11Update),
        (SdIris.sparqlQuery, Sd.sparqlQuery),
        (SdIris.sparqlUpdate, Sd.sparqlUpdate),
        (SdIris.dereferencesUris, Sd.dereferencesUris),
        (SdIris.unionDefaultGraph, Sd.unionDefaultGraph),
        (SdIris.requiresDataset, Sd.requiresDataset),
        (SdIris.emptyGraphs, Sd.emptyGraphs),
        (SdIris.basicFederatedQuery, Sd.basicFederatedQuery),
      ];
      expect(sdPairs, hasLength(41));
      expect(sdPairs.map((p) => p.$1).toSet(), hasLength(41));
      for (final (str, term) in sdPairs) {
        expect(str, startsWith(SdIris.namespace));
        expect(term.value, str);
      }

      expect(SparqlVersionIris.namespace, 'http://www.w3.org/ns/sparql#');
      final versionPairs = <(String, IriTerm)>[
        (SparqlVersionIris.version10, SparqlVersions.version10),
        (SparqlVersionIris.version11, SparqlVersions.version11),
        (SparqlVersionIris.version12Basic, SparqlVersions.version12Basic),
        (SparqlVersionIris.version12, SparqlVersions.version12),
      ];
      expect(versionPairs, hasLength(4));
      for (final (str, term) in versionPairs) {
        expect(str, startsWith(SparqlVersionIris.namespace));
        expect(term.value, str);
      }

      expect(W3cFormatIris.namespace, 'http://www.w3.org/ns/formats/');
      final formatPairs = <(String, IriTerm)>[
        (W3cFormatIris.formatClass, W3cFormats.formatClass),
        (W3cFormatIris.mediaType, W3cFormats.mediaType),
        (W3cFormatIris.preferredSuffix, W3cFormats.preferredSuffix),
        (W3cFormatIris.turtle, W3cFormats.turtle),
        (W3cFormatIris.nTriples, W3cFormats.nTriples),
        (W3cFormatIris.nQuads, W3cFormats.nQuads),
        (W3cFormatIris.triG, W3cFormats.triG),
        (W3cFormatIris.jsonLd, W3cFormats.jsonLd),
        (W3cFormatIris.rdfXml, W3cFormats.rdfXml),
        (W3cFormatIris.n3, W3cFormats.n3),
        (W3cFormatIris.rdfa, W3cFormats.rdfa),
        (W3cFormatIris.sparqlResultsJson, W3cFormats.sparqlResultsJson),
        (W3cFormatIris.sparqlResultsXml, W3cFormats.sparqlResultsXml),
        (W3cFormatIris.sparqlResultsCsv, W3cFormats.sparqlResultsCsv),
        (W3cFormatIris.sparqlResultsTsv, W3cFormats.sparqlResultsTsv),
      ];
      expect(formatPairs, hasLength(15));
      for (final (str, term) in formatPairs) {
        expect(str, startsWith(W3cFormatIris.namespace));
        expect(term.value, str);
      }

      expect(
        W3cEntailmentRegimeIris.namespace,
        'http://www.w3.org/ns/entailment/',
      );
      final regimePairs = <(String, IriTerm)>[
        (W3cEntailmentRegimeIris.simple, W3cEntailmentRegimes.simple),
        (W3cEntailmentRegimeIris.rdf, W3cEntailmentRegimes.rdf),
        (W3cEntailmentRegimeIris.rdfs, W3cEntailmentRegimes.rdfs),
        (W3cEntailmentRegimeIris.d, W3cEntailmentRegimes.d),
        (W3cEntailmentRegimeIris.owlDirect, W3cEntailmentRegimes.owlDirect),
        (W3cEntailmentRegimeIris.owlRdfBased, W3cEntailmentRegimes.owlRdfBased),
        (W3cEntailmentRegimeIris.rif, W3cEntailmentRegimes.rif),
      ];
      expect(regimePairs, hasLength(7));
      for (final (str, term) in regimePairs) {
        expect(str, startsWith(W3cEntailmentRegimeIris.namespace));
        expect(term.value, str);
      }

      expect(Owl2ProfileIris.namespace, 'http://www.w3.org/ns/owl-profile/');
      final profilePairs = <(String, IriTerm)>[
        (Owl2ProfileIris.el, Owl2Profiles.el),
        (Owl2ProfileIris.ql, Owl2Profiles.ql),
        (Owl2ProfileIris.rl, Owl2Profiles.rl),
        (Owl2ProfileIris.dl, Owl2Profiles.dl),
        (Owl2ProfileIris.full, Owl2Profiles.full),
      ];
      expect(profilePairs, hasLength(5));
      for (final (str, term) in profilePairs) {
        expect(str, startsWith(Owl2ProfileIris.namespace));
        expect(term.value, str);
      }
    });
  });

  group('buildSparqlServiceDescription and SparqlHttpHandler validation/immutability', () {
    test('rejects invalid endpointIri forms, returns UnmodifiableGraphView, types functions/aggregates, and links custom subgraphs via serviceNode', () {
      for (final badIri in const <String>[
        'ftp://example.org/sparql',
        'urn:example:sparql',
        'https://svc:secret@example.org/sparql',
        'https://example.org/sparql?ns=prod',
        'https://example.org/sparql#frag',
        'https://example.org/./sparql',
        'https://example.org/a/../sparql',
      ]) {
        expect(
          () => buildSparqlServiceDescription(endpointIri: Iri.parse(badIri)),
          throwsArgumentError,
          reason: 'Expected ArgumentError for $badIri',
        );
      }

      final endpoint = Iri.parse('https://data.example.org/sparql');
      final serviceIri = IriTerm.parse('https://data.example.org/#service');
      final customFn = IriTerm.parse('https://data.example.org/fn/sha256Hex');
      final customAgg = IriTerm.parse('https://data.example.org/agg/median');
      final customExt = IriTerm.parse('https://data.example.org/ext/explain');
      final customProp = IriTerm.parse(
        'https://data.example.org/prop/fulltext',
      );
      final datasetBnode = BlankNode();
      final defaultGraphBnode = BlankNode();
      final voidTriples = IriTerm.parse('http://rdfs.org/ns/void#triples');

      final desc = buildSparqlServiceDescription(
        endpointIri: endpoint,
        serviceNode: serviceIri,
        supportedLanguages: <IriTerm>[Sd.sparqlQuery, Sd.sparqlUpdate],
        supportedVersions: <IriTerm>[
          SparqlVersions.version11,
          SparqlVersions.version12,
        ],
        features: <IriTerm>[Sd.emptyGraphs, Sd.basicFederatedQuery],
        resultFormats: <IriTerm>[
          W3cFormats.sparqlResultsJson,
          W3cFormats.turtle,
          W3cFormats.nTriples,
        ],
        inputFormats: <IriTerm>[W3cFormats.turtle, W3cFormats.nTriples],
        extensionFunctions: <IriTerm>[customFn],
        extensionAggregates: <IriTerm>[customAgg],
        languageExtensions: <IriTerm>[customExt],
        propertyFeatures: <IriTerm>[customProp],
        defaultEntailmentRegime: W3cEntailmentRegimes.simple,
        defaultSupportedEntailmentProfiles: <IriTerm>[Owl2Profiles.el],
        additionalTriples: <Triple>[
          Triple(serviceIri, Sd.defaultDataset, datasetBnode),
          Triple(datasetBnode, Rdf.type, Sd.dataset),
          Triple(datasetBnode, Sd.defaultGraph, defaultGraphBnode),
          Triple(defaultGraphBnode, Rdf.type, Sd.graphClass),
          Triple(defaultGraphBnode, voidTriples, Literal.integer(42)),
        ],
      );

      expect(desc, isA<UnmodifiableGraphView>());
      expect(
        () => desc.add(Triple(serviceIri, Sd.feature, Sd.unionDefaultGraph)),
        throwsUnsupportedError,
      );
      expect(desc.contains(Triple(serviceIri, Rdf.type, Sd.service)), isTrue);
      expect(
        desc.contains(Triple(serviceIri, Sd.endpoint, IriTerm(endpoint))),
        isTrue,
      );
      expect(desc.contains(Triple(customFn, Rdf.type, Sd.function)), isTrue);
      expect(desc.contains(Triple(customAgg, Rdf.type, Sd.aggregate)), isTrue);
      expect(
        desc.contains(
          Triple(defaultGraphBnode, voidTriples, Literal.integer(42)),
        ),
        isTrue,
      );
    });

    test('enforces SparqlHttpHandler construction invariants and isolates immutable serviceDescription snapshot from caller mutations', () async {
      final executor = _NoopQueryExecutor();
      final publicEndpoint = Iri.parse('https://data.example.org/sparql');
      final credEndpoint = Iri.parse(
        'https://svc:top_secret@data.example.org/sparql',
      );
      final validDesc = buildSparqlServiceDescription(
        endpointIri: publicEndpoint,
      );

      // Empty graphCodecs with non-null serviceDescription -> ArgumentError:
      expect(
        () => SparqlHttpHandler(
          endpointIri: publicEndpoint,
          queryExecutor: executor,
          graphCodecs: const <RdfGraphMediaCodec>[],
          serviceDescription: validDesc,
        ),
        throwsArgumentError,
      );

      // Missing matching (_, sd:endpoint, <endpointBaseIri>) triple -> ArgumentError:
      final wrongEndpointDesc = buildSparqlServiceDescription(
        endpointIri: Iri.parse('https://other.example.org/sparql'),
      );
      expect(
        () => SparqlHttpHandler(
          endpointIri: publicEndpoint,
          queryExecutor: executor,
          serviceDescription: wrongEndpointDesc,
        ),
        throwsArgumentError,
      );

      // Exceeding defaultMaxGraphTriples (1,000,000) -> ArgumentError:
      expect(
        () => SparqlHttpHandler(
          endpointIri: publicEndpoint,
          queryExecutor: executor,
          serviceDescription: _OversizedLengthGraph(validDesc, 1000001),
        ),
        throwsArgumentError,
      );

      // Credentialed SparqlHttpHandler.endpointIri matches credential-free sd:endpoint <endpointBaseIri>:
      final mutableInput = InMemoryGraph()..addAll(validDesc.triples);
      final handler = SparqlHttpHandler(
        endpointIri: credEndpoint,
        queryExecutor: executor,
        serviceDescription: mutableInput,
      );
      expect(handler.serviceDescription, isA<UnmodifiableGraphView>());
      expect(handler.serviceDescription!.length, 2);

      // Mutating caller's input Graph after constructing SparqlHttpHandler does NOT alter served responses:
      mutableInput.clear();
      mutableInput.add(
        Triple(
          IriTerm.parse('https://evil.example/s'),
          IriTerm.parse('https://evil.example/p'),
          Literal.string('mutated'),
        ),
      );
      expect(handler.serviceDescription!.length, 2);

      final res = await handler.handle(
        'GET',
        Uri.parse('/sparql'),
        const <String, String>{'Accept': 'text/turtle'},
        const Stream<List<int>>.empty(),
      );
      expect(res.statusCode, 200);
      final served = turtle.decode(await _collectText(res));
      expect(served.length, 2);
      expect(
        served
            .match(predicate: Sd.endpoint, object: IriTerm(publicEndpoint))
            .length,
        1,
      );
    });
  });

  group('W3C sparql11/service-description/manifest.ttl conformance suite', () {
    final endpoint = Iri.parse('https://data.example.org/sparql');
    final executor = _NoopQueryExecutor();

    Graph buildRichBuilderDescription() {
      final serviceNode = BlankNode();
      final dsNode = BlankNode();
      final defGraphNode = BlankNode();
      final namedGraphNode = BlankNode();
      final innerNamedGraph = BlankNode();
      final graphName = IriTerm.parse('https://data.example.org/graphs/public');
      return buildSparqlServiceDescription(
        endpointIri: endpoint,
        serviceNode: serviceNode,
        supportedLanguages: <IriTerm>[
          Sd.sparql10Query,
          Sd.sparql11Query,
          Sd.sparql11Update,
          Sd.sparqlQuery,
          Sd.sparqlUpdate,
        ],
        supportedVersions: <IriTerm>[
          SparqlVersions.version11,
          SparqlVersions.version12Basic,
          SparqlVersions.version12,
        ],
        features: <IriTerm>[
          Sd.unionDefaultGraph,
          Sd.emptyGraphs,
          Sd.basicFederatedQuery,
        ],
        resultFormats: <IriTerm>[
          W3cFormats.sparqlResultsJson,
          W3cFormats.turtle,
          W3cFormats.nTriples,
        ],
        inputFormats: <IriTerm>[W3cFormats.turtle, W3cFormats.nTriples],
        extensionFunctions: <IriTerm>[
          IriTerm.parse('https://data.example.org/fn/normalize'),
        ],
        extensionAggregates: <IriTerm>[
          IriTerm.parse('https://data.example.org/agg/p99'),
        ],
        defaultEntailmentRegime: W3cEntailmentRegimes.rdfs,
        defaultSupportedEntailmentProfiles: <IriTerm>[Owl2Profiles.rl],
        additionalTriples: <Triple>[
          Triple(serviceNode, Sd.defaultDataset, dsNode),
          Triple(dsNode, Rdf.type, Sd.dataset),
          Triple(dsNode, Sd.defaultGraph, defGraphNode),
          Triple(defGraphNode, Rdf.type, Sd.graphClass),
          Triple(dsNode, Sd.namedGraph, namedGraphNode),
          Triple(namedGraphNode, Rdf.type, Sd.namedGraphClass),
          Triple(namedGraphNode, Sd.name, graphName),
          Triple(namedGraphNode, Sd.graph, innerNamedGraph),
          Triple(
            namedGraphNode,
            Sd.entailmentRegime,
            W3cEntailmentRegimes.owlDirect,
          ),
          Triple(
            namedGraphNode,
            Sd.supportedEntailmentProfile,
            Owl2Profiles.dl,
          ),
        ],
      );
    }

    Graph buildTurtleAuthoredDescription() => turtle.decode('''
@prefix sd: <http://www.w3.org/ns/sparql-service-description#> .
@prefix sparql: <http://www.w3.org/ns/sparql#> .
@prefix format: <http://www.w3.org/ns/formats/> .
@prefix entailment: <http://www.w3.org/ns/entailment/> .
@prefix void: <http://rdfs.org/ns/void#> .

[] a sd:Service ;
   sd:endpoint <https://data.example.org/sparql> ;
   sd:supportedLanguage sd:SPARQLQuery , sd:SPARQLUpdate ;
   sd:supportedVersion sparql:version-1.2 ;
   sd:feature sd:EmptyGraphs ;
   sd:defaultEntailmentRegime entailment:Simple ;
   sd:resultFormat format:SPARQL_Results_JSON , format:Turtle , format:N-Triples ;
   sd:inputFormat format:Turtle , format:N-Triples ;
   sd:defaultDataset [
     a sd:Dataset ;
     sd:defaultGraph [
       a sd:Graph ;
       void:triples 128
     ] ;
     sd:namedGraph [
       a sd:NamedGraph ;
       sd:name <https://data.example.org/graphs/catalog> ;
       sd:graph [ a sd:Graph ]
     ]
   ] .
''');

    Future<List<Graph>> fetchNegotiatedDescriptions(
      SparqlHttpHandler handler,
    ) async {
      final results = <Graph>[];
      for (final (accept, decoder) in <(String, Graph Function(String))>[
        ('text/turtle', turtle.decode),
        ('application/n-triples', ntriples.decode),
      ]) {
        final res = await handler.handle(
          'GET',
          endpoint.toUri(),
          <String, String>{'Accept': accept},
          const Stream<List<int>>.empty(),
        );
        expect(res.statusCode, 200);
        expect(res.headers['content-type'], startsWith(accept));
        expect(res.headers['vary'], 'Accept');
        results.add(decoder(await _collectText(res)));
      }
      return results;
    }

    test(':returns-rdf — GET on endpoint returns RDF', () async {
      for (final source in <Graph>[
        buildRichBuilderDescription(),
        buildTurtleAuthoredDescription(),
      ]) {
        final handler = SparqlHttpHandler(
          endpointIri: endpoint,
          queryExecutor: executor,
          serviceDescription: source,
        );
        final negotiated = await fetchNegotiatedDescriptions(handler);
        for (final g in negotiated) {
          expect(g.isNotEmpty, isTrue);
        }
      }
    });

    test(':has-endpoint-triple — Service description contains a matching sd:endpoint triple', () async {
      for (final source in <Graph>[
        buildRichBuilderDescription(),
        buildTurtleAuthoredDescription(),
      ]) {
        final handler = SparqlHttpHandler(
          endpointIri: endpoint,
          queryExecutor: executor,
          serviceDescription: source,
        );
        for (final g in await fetchNegotiatedDescriptions(handler)) {
          expect(
            g.match(predicate: Sd.endpoint, object: IriTerm(endpoint)),
            isNotEmpty,
          );
        }
      }
    });

    test(':conforms-to-schema — Service description conforms to schema (plus negative schema checks)', () async {
      for (final source in <Graph>[
        buildSparqlServiceDescription(endpointIri: endpoint),
        buildRichBuilderDescription(),
        buildTurtleAuthoredDescription(),
      ]) {
        final handler = SparqlHttpHandler(
          endpointIri: endpoint,
          queryExecutor: executor,
          serviceDescription: source,
        );
        for (final g in await fetchNegotiatedDescriptions(handler)) {
          expect(validateW3cServiceDescriptionSchema(g, endpoint), isNull);
        }
      }

      // Negative checks verifying the schema auditor catches W3C §4.2–§4.4 violations:
      final base = buildSparqlServiceDescription(endpointIri: endpoint);
      final svc = base.triples.first.subject;

      // 1. Unknown sd:* predicate:
      final badPred = InMemoryGraph()
        ..addAll(base.triples)
        ..add(
          Triple(
            svc,
            IriTerm.parse('${SdIris.namespace}nonExistentProperty'),
            Sd.emptyGraphs,
          ),
        );
      expect(
        validateW3cServiceDescriptionSchema(badPred, endpoint),
        contains('Unrecognized sd: property'),
      );

      // 2. Literal object on sd:* predicate:
      final badLiteral = InMemoryGraph()
        ..addAll(base.triples)
        ..add(Triple(svc, Sd.feature, Literal.string('not-a-resource')));
      expect(
        validateW3cServiceDescriptionSchema(badLiteral, endpoint),
        contains('non-Literal object'),
      );

      // 3. Dataset missing mandatory sd:defaultGraph:
      final incompleteDs = InMemoryGraph()
        ..addAll(base.triples)
        ..add(Triple(svc, Sd.defaultDataset, BlankNode()));
      expect(
        validateW3cServiceDescriptionSchema(incompleteDs, endpoint),
        contains('sd:defaultGraph'),
      );

      // 4. NamedGraph missing mandatory sd:name or using BlankNode for sd:name:
      final ngNoName = BlankNode();
      final dsWithBadNg = BlankNode();
      final incompleteNg = InMemoryGraph()
        ..addAll(base.triples)
        ..add(Triple(svc, Sd.defaultDataset, dsWithBadNg))
        ..add(Triple(dsWithBadNg, Sd.defaultGraph, BlankNode()))
        ..add(Triple(dsWithBadNg, Sd.namedGraph, ngNoName));
      expect(
        validateW3cServiceDescriptionSchema(incompleteNg, endpoint),
        contains('sd:name'),
      );

      final bnodeNgName = InMemoryGraph()
        ..addAll(incompleteNg.triples)
        ..add(Triple(ngNoName, Sd.name, BlankNode()));
      expect(
        validateW3cServiceDescriptionSchema(bnodeNgName, endpoint),
        contains('must be an IRI'),
      );

      // 5. Pairwise disjoint class collisions (top-level and sd:Feature subclass):
      final topCollision = InMemoryGraph()
        ..addAll(base.triples)
        ..add(Triple(svc, Rdf.type, Sd.graphClass));
      expect(
        validateW3cServiceDescriptionSchema(topCollision, endpoint),
        contains('Disjoint top-level class collision'),
      );

      final sharedFnAgg = IriTerm.parse(
        'https://data.example.org/fn/collision',
      );
      final subCollision = InMemoryGraph()
        ..addAll(base.triples)
        ..add(Triple(svc, Sd.extensionFunction, sharedFnAgg))
        ..add(Triple(svc, Sd.extensionAggregate, sharedFnAgg));
      expect(
        validateW3cServiceDescriptionSchema(subCollision, endpoint),
        contains('Disjoint sd:Feature subclass collision'),
      );
    });
  });
}
