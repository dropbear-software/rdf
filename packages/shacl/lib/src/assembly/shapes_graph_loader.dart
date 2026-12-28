/// W3C SHACL 1.2 Core §6.1 `owl:imports` and `sh:shapesGraph` closure assembly.
///
/// Both [assembleShapesGraph] (synchronous) and [assembleShapesGraphAsync]
/// (asynchronous) drive a shared deterministic breadth-first state machine
/// ([_AssemblyState]) that resolves external documents into a single merged
/// [Graph] prior to synchronous compilation:
/// - **Active ontology header scoping (`H(G, u)`):** For a document with
///   effective IRI `u`, only subjects equal to `u` or declaring
///   `(?s, owl:versionIRI, u)` (plus the originally requested IRI when a loader
///   such as [InMemoryShapesGraphLoader] remaps a version IRI to a primary
///   document IRI) contribute `owl:imports`, `owl:versionIRI`, and
///   `owl:incompatibleWith` directives. When `u` is `null` (anonymous root
///   shapes graph), all subjects in [Graph.subjects] are scanned.
/// - **Root `(O, V?)` identity pre-seeding:** Named ontology headers declared
///   on the root shapes graph pre-seed `[_activeNamedOntologies]` and
///   `[_rootPreseededIdentityIris]` so cyclic self-imports back to the root
///   ontology short-circuit cleanly—even under offline default loaders—without
///   duplicating root [BlankNode]s.
/// - **OWL 2 §3.4 version & incompatibility checks:** Named ontology series
///   clashes (`(O, V1)` vs. `(O, V2)` with `V1 != V2`) and symmetric
///   `owl:incompatibleWith` conflicts are checked *before* skipping already-seen
///   identities or merging triples, ensuring diamond imports never mask a clash.
/// - **Root [BlankNode] preservation:** When zero external graphs are merged,
///   the caller's `rootShapesGraph` is returned verbatim without copying; when
///   imports are merged, root triples seed the assembled graph directly while
///   each imported graph is standardized apart via [Graph.mergeFrom].
library;

import 'dart:async';
import 'dart:collection';

import 'package:rdf_dart/rdf_dart.dart';

import '../exception.dart';
import '../quotas.dart';
import '../vocab/shacl_iris.dart';
import '../vocab/shacl_vocab.dart';

/// Fallback diagnostic IRI attached to [ShaclImportsException.redactedImportIri]
/// when an anonymous root header (`graphIri == null`) fails on a blank-node
/// ontology subject.
final Iri _kFallbackImportsIri = Iri.parse(OwlIris.imports);

/// Fallback diagnostic IRI attached to [ShaclImportsException.redactedImportIri]
/// when a non-IRI `sh:shapesGraph` object is encountered in `dataGraph` without
/// a root `graphIri`.
final Iri _kFallbackShapesGraphIri = Iri.parse(ShaclIris.shapesGraph);

/// Synchronous loader resolving an `owl:imports` or `sh:shapesGraph` [iri] into
/// a decoded [LoadedShapesGraph].
typedef SyncShapesGraphLoader = LoadedShapesGraph Function(Iri iri);

/// Synchronous or asynchronous loader resolving an `owl:imports` or
/// `sh:shapesGraph` [iri] into a decoded [LoadedShapesGraph].
typedef AsyncShapesGraphLoader = FutureOr<LoadedShapesGraph> Function(Iri iri);

/// Result of resolving an imported shapes graph document.
final class LoadedShapesGraph {
  /// Wraps a decoded [graph] with optional effective [resolvedGraphIri] (used
  /// when redirection or `owl:versionIRI` lookup resolves [graph] to a
  /// canonical base IRI).
  const LoadedShapesGraph(this.graph, {this.resolvedGraphIri});

  /// Decoded RDF shapes graph.
  final Graph graph;

  /// Effective canonical document IRI (`u`), or `null` when identical to the
  /// requested import IRI.
  final Iri? resolvedGraphIri;
}

/// Fail-closed default synchronous loader that rejects every external import
/// [iri] with [ShaclImportsException].
LoadedShapesGraph offlineSyncShapesGraphLoader(Iri iri) =>
    throw ShaclImportsException(
      'External shapes-graph import is disabled in offline mode.',
      importIri: iri,
    );

/// Fail-closed default asynchronous loader that rejects every external import
/// [iri] with [ShaclImportsException].
FutureOr<LoadedShapesGraph> offlineAsyncShapesGraphLoader(Iri iri) =>
    throw ShaclImportsException(
      'External shapes-graph import is disabled in offline mode.',
      importIri: iri,
    );

/// Offline in-memory registry resolving shapes graphs by primary document [Iri]
/// or declared `owl:versionIRI`.
final class InMemoryShapesGraphLoader {
  /// Snapshots [graphs] at construction, indexing each entry by its primary map
  /// key [Iri] and any `(?ont, owl:versionIRI, ?ver)` [IriTerm] triple.
  ///
  /// Throws [ArgumentError] if two distinct primary graphs declare the same
  /// `owl:versionIRI`.
  InMemoryShapesGraphLoader([Map<Iri, Graph> graphs = const <Iri, Graph>{}]) {
    final versionOwner = <Iri, Iri>{};
    for (final entry in graphs.entries) {
      final primaryIri = entry.key;
      final graph = entry.value;
      _registry[primaryIri] = LoadedShapesGraph(
        graph,
        resolvedGraphIri: primaryIri,
      );
      for (final triple in graph.match(predicate: Owl.versionIri)) {
        final obj = triple.object;
        if (obj is IriTerm) {
          final verIri = obj.iri;
          final existingOwner = versionOwner[verIri];
          if (existingOwner != null && existingOwner != primaryIri) {
            throw ArgumentError.value(
              verIri,
              'graphs',
              'Duplicate owl:versionIRI declared across distinct primary '
                  'graphs.',
            );
          }
          versionOwner[verIri] = primaryIri;
        }
      }
    }
    for (final entry in graphs.entries) {
      final primaryIri = entry.key;
      final graph = entry.value;
      for (final triple in graph.match(predicate: Owl.versionIri)) {
        final obj = triple.object;
        if (obj is IriTerm) {
          _registry.putIfAbsent(
            obj.iri,
            () => LoadedShapesGraph(graph, resolvedGraphIri: primaryIri),
          );
        }
      }
    }
  }

  /// Snapshot lookup map from primary or `owl:versionIRI` key to its resolved
  /// [LoadedShapesGraph] entry.
  final Map<Iri, LoadedShapesGraph> _registry = <Iri, LoadedShapesGraph>{};

  /// Resolves [iri] from the in-memory snapshot, or throws
  /// [ShaclImportsException] on a lookup miss.
  LoadedShapesGraph call(Iri iri) {
    final hit = _registry[iri];
    if (hit != null) {
      return hit;
    }
    throw ShaclImportsException(
      'Unregistered shapes graph IRI in InMemoryShapesGraphLoader.',
      importIri: iri,
    );
  }

  /// Returns a [SyncShapesGraphLoader] that serves hits from this in-memory
  /// snapshot and delegates strictly on lookup misses to [fallback] without
  /// catching [fallback]'s exceptions.
  SyncShapesGraphLoader withSyncFallback(SyncShapesGraphLoader fallback) =>
      (Iri iri) => _registry[iri] ?? fallback(iri);

  /// Returns an [AsyncShapesGraphLoader] that serves hits from this in-memory
  /// snapshot and delegates strictly on lookup misses to [fallback] without
  /// catching [fallback]'s exceptions.
  AsyncShapesGraphLoader withAsyncFallback(AsyncShapesGraphLoader fallback) =>
      (Iri iri) => _registry[iri] ?? fallback(iri);
}

/// Synchronously resolves the W3C SHACL 1.2 Core §6.1 `^owl:versionIRI?/owl:imports`
/// closure (and optional `dataGraph` `sh:shapesGraph` links when
/// [includeDataGraphShapesGraph] is `true`) into a single assembled [Graph]
/// ready for `ShapesGraph.compile`.
///
/// Preserves exact root [BlankNode] references from [rootShapesGraph] while
/// standardizing imported [BlankNode]s apart via [Graph.mergeFrom], and returns
/// [rootShapesGraph] without copying when zero external documents are merged.
Graph assembleShapesGraph(
  Graph rootShapesGraph, {
  Iri? graphIri,
  Graph? dataGraph,
  bool includeDataGraphShapesGraph = false,
  SyncShapesGraphLoader loader = offlineSyncShapesGraphLoader,
  ShaclQuotas quotas = ShaclQuotas.defaults,
  ShaclWarningCallback? onWarning,
}) {
  final state = _AssemblyState(
    rootShapesGraph: rootShapesGraph,
    graphIri: graphIri,
    dataGraph: dataGraph,
    includeDataGraphShapesGraph: includeDataGraphShapesGraph,
    quotas: quotas,
    onWarning: onWarning,
  );

  while (state.hasPending) {
    final req = state.nextPending();
    if (state.shouldSkipBeforeLoad(req)) {
      continue;
    }
    state.checkImportBudgetBeforeLoad(req);
    final LoadedShapesGraph loaded;
    try {
      loaded = loader(req.iri);
    } on ShaclImportsException {
      if (state.isPreseededRootIdentity(req.iri)) {
        state.markVisitedIri(req.iri);
        continue;
      }
      rethrow;
    }
    state.acceptLoadedDocument(req, loaded);
  }

  return state.finish();
}

/// Asynchronously resolves the W3C SHACL 1.2 Core §6.1
/// `^owl:versionIRI?/owl:imports` closure (and optional `dataGraph`
/// `sh:shapesGraph` links when [includeDataGraphShapesGraph] is `true`) into a
/// single assembled [Graph] ready for synchronous `ShapesGraph.compile`.
Future<Graph> assembleShapesGraphAsync(
  Graph rootShapesGraph, {
  Iri? graphIri,
  Graph? dataGraph,
  bool includeDataGraphShapesGraph = false,
  AsyncShapesGraphLoader loader = offlineAsyncShapesGraphLoader,
  ShaclQuotas quotas = ShaclQuotas.defaults,
  ShaclWarningCallback? onWarning,
}) async {
  final state = _AssemblyState(
    rootShapesGraph: rootShapesGraph,
    graphIri: graphIri,
    dataGraph: dataGraph,
    includeDataGraphShapesGraph: includeDataGraphShapesGraph,
    quotas: quotas,
    onWarning: onWarning,
  );

  while (state.hasPending) {
    final req = state.nextPending();
    if (state.shouldSkipBeforeLoad(req)) {
      continue;
    }
    state.checkImportBudgetBeforeLoad(req);
    final LoadedShapesGraph loaded;
    try {
      loaded = await loader(req.iri);
    } on ShaclImportsException {
      if (state.isPreseededRootIdentity(req.iri)) {
        state.markVisitedIri(req.iri);
        continue;
      }
      rethrow;
    }
    state.acceptLoadedDocument(req, loaded);
  }

  return state.finish();
}

/// Queued import request pairing a target document [iri] with its 1-based BFS
/// hop [depth] from the root shapes graph.
final class _PendingImport {
  const _PendingImport(this.iri, this.depth);

  /// Target `owl:imports` or `sh:shapesGraph` document IRI to resolve.
  final Iri iri;

  /// Hop distance (`>= 1`) enforced against [ShaclQuotas.maxImportDepth].
  final int depth;
}

/// Extracted active ontology-header metadata for `H(G, u)` within a single
/// root or imported shapes document.
final class _OntologyHeaderInfo {
  const _OntologyHeaderInfo({
    required this.namedOntologies,
    required this.imports,
    required this.incompatibleWith,
  });

  /// Map of named ontology IRI `O` -> optional `owl:versionIRI` `V?` declared
  /// on `H(G, u)`.
  final Map<Iri, Iri?> namedOntologies;

  /// Distinct `owl:imports` target IRIs declared on `H(G, u)`.
  final List<Iri> imports;

  /// Distinct `(incompatibleTarget, declaringIri)` pairs declared on `H(G, u)`.
  final List<(Iri, Iri)> incompatibleWith;
}

/// Shared deterministic BFS state machine driving [assembleShapesGraph] and
/// [assembleShapesGraphAsync].
///
/// Keeping all queue, identity-deduplication, quota-metering, and OWL 2
/// conflict-detection logic inside synchronous methods on this class guarantees
/// bit-identical semantics between the sync and async assembly entry points.
final class _AssemblyState {
  _AssemblyState({
    required this.rootShapesGraph,
    required this.graphIri,
    required Graph? dataGraph,
    required bool includeDataGraphShapesGraph,
    required this.quotas,
    required this.onWarning,
  }) : _totalScannedTriples = rootShapesGraph.length {
    if (_totalScannedTriples > quotas.maxTotalShapesTriples) {
      throw ShaclQuotaException(
        'Root shapes graph length ($_totalScannedTriples) exceeds '
        'maxTotalShapesTriples (${quotas.maxTotalShapesTriples}).',
        kind: ShaclQuotaKind.maxTotalShapesTriples,
        limit: quotas.maxTotalShapesTriples,
        observed: _totalScannedTriples,
      );
    }

    if (graphIri != null) {
      _visitedDocumentIris.add(graphIri!);
      _activeIdentityIris.add(graphIri!);
    }

    final rootHeaders = _extractActiveHeaders(rootShapesGraph, graphIri);
    for (final entry in rootHeaders.namedOntologies.entries) {
      final ontIri = entry.key;
      final verIri = entry.value;
      _activeNamedOntologies[ontIri] = verIri;
      _activeIdentityIris.add(ontIri);
      _rootPreseededIdentityIris.add(ontIri);
      if (verIri != null) {
        _activeIdentityIris.add(verIri);
        _rootPreseededIdentityIris.add(verIri);
        // Version IRI uniquely identifies this specific versioned document.
        _visitedDocumentIris.add(verIri);
      }
    }

    for (final (incTarget, sourceIri) in rootHeaders.incompatibleWith) {
      if (_activeIdentityIris.contains(incTarget)) {
        throw ShaclImportsException(
          'Root shapes graph declares owl:incompatibleWith an active ontology.',
          importIri: sourceIri,
          conflictingIri: incTarget,
        );
      }
      _incompatibleTargets.putIfAbsent(incTarget, () => sourceIri);
    }

    for (final imp in rootHeaders.imports) {
      _queue.addLast(_PendingImport(imp, 1));
    }

    if (dataGraph != null) {
      final sgTriples = dataGraph.match(predicate: Shacl.shapesGraph);
      if (includeDataGraphShapesGraph) {
        for (final t in sgTriples) {
          final obj = t.object;
          if (obj is! IriTerm) {
            throw ShaclImportsException(
              'sh:shapesGraph value in dataGraph must be an IRI '
              '(shapesGraph-nodeKind).',
              importIri: graphIri ?? _kFallbackShapesGraphIri,
            );
          }
          _queue.addLast(_PendingImport(obj.iri, 1));
        }
      } else if (sgTriples.isNotEmpty && onWarning != null) {
        onWarning!(
          ShaclWarning(
            code: ShaclWarningCode.ignoredDataGraphShapesGraph,
            message:
                'Ignored sh:shapesGraph triples in dataGraph because '
                'includeDataGraphShapesGraph is false.',
            predicate: Shacl.shapesGraph.iri,
          ),
        );
      }
    }
  }

  /// Root shapes graph whose blank-node identities are preserved verbatim.
  final Graph rootShapesGraph;

  /// Optional canonical document IRI (`u`) of [rootShapesGraph].
  final Iri? graphIri;

  /// Quota ceilings (`maxImports`, `maxImportDepth`, `maxTotalShapesTriples`).
  final ShaclQuotas quotas;

  /// Optional callback notified when `dataGraph` `sh:shapesGraph` triples are
  /// ignored because `includeDataGraphShapesGraph` is `false`.
  final ShaclWarningCallback? onWarning;

  /// FIFO breadth-first queue of unvisited import requests.
  final Queue<_PendingImport> _queue = Queue<_PendingImport>();

  /// Document and `owl:versionIRI` IRIs already visited or currently represented
  /// by [rootShapesGraph].
  final Set<Iri> _visitedDocumentIris = <Iri>{};

  /// Ontology (`O`) and version (`V`) IRIs pre-seeded from [rootShapesGraph]'s
  /// active headers so offline cyclic self-imports back to the root ontology
  /// are treated as already satisfied rather than failing closed.
  final Set<Iri> _rootPreseededIdentityIris = <Iri>{};

  /// Active named ontology series map `O -> V?` used to detect conflicting
  /// versions of the same ontology across the import closure.
  final Map<Iri, Iri?> _activeNamedOntologies = <Iri, Iri?>{};

  /// Union of all active document IRIs, ontology IRIs (`O`), and version IRIs
  /// (`V`) checked against `owl:incompatibleWith` declarations.
  final Set<Iri> _activeIdentityIris = <Iri>{};

  /// Map from forbidden target IRI to the first active ontology IRI that
  /// declared `owl:incompatibleWith` against it.
  final Map<Iri, Iri> _incompatibleTargets = <Iri, Iri>{};

  /// Accepted external graphs in deterministic BFS order, merged via
  /// [Graph.mergeFrom] during [finish].
  final List<Graph> _importedGraphs = <Graph>[];

  /// Count of distinct external documents merged so far (`<= quotas.maxImports`).
  int _loadedImportsCount = 0;

  /// Cumulative triples across [rootShapesGraph] and all accepted imports
  /// (`<= quotas.maxTotalShapesTriples`).
  int _totalScannedTriples;

  /// Whether at least one queued import request remains to be processed.
  bool get hasPending => _queue.isNotEmpty;

  /// Dequeues the next breadth-first [_PendingImport] request.
  _PendingImport nextPending() => _queue.removeFirst();

  /// Checks whether [req]'s requested IRI has already been visited before
  /// invoking the external loader.
  bool shouldSkipBeforeLoad(_PendingImport req) =>
      _visitedDocumentIris.contains(req.iri);

  /// Checks whether [iri] identifies an ontology or version already pre-seeded
  /// by [rootShapesGraph] (allowing cyclic root self-imports to succeed offline).
  bool isPreseededRootIdentity(Iri iri) =>
      _rootPreseededIdentityIris.contains(iri);

  /// Marks [iri] as visited so subsequent diamond edges skip redundant loads.
  void markVisitedIri(Iri iri) {
    _visitedDocumentIris.add(iri);
  }

  /// Enforces [ShaclQuotas.maxImportDepth] and [ShaclQuotas.maxImports] prior
  /// to invoking the external loader for [req].
  void checkImportBudgetBeforeLoad(_PendingImport req) {
    if (req.depth > quotas.maxImportDepth) {
      throw ShaclQuotaException(
        'owl:imports hop depth (${req.depth}) exceeds '
        'maxImportDepth (${quotas.maxImportDepth}).',
        kind: ShaclQuotaKind.maxImportDepth,
        limit: quotas.maxImportDepth,
        observed: req.depth,
      );
    }
    final nextCount = _loadedImportsCount + 1;
    if (nextCount > quotas.maxImports) {
      throw ShaclQuotaException(
        'Imported shapes graph count ($nextCount) exceeds '
        'maxImports (${quotas.maxImports}).',
        kind: ShaclQuotaKind.maxImports,
        limit: quotas.maxImports,
        observed: nextCount,
      );
    }
  }

  /// Validates [loaded] against cumulative triple quotas, OWL 2 version-series
  /// identity, and symmetric `owl:incompatibleWith` rules, then schedules its
  /// transitive `owl:imports` targets when [loaded] introduces a new graph.
  void acceptLoadedDocument(_PendingImport req, LoadedShapesGraph loaded) {
    final effectiveIri = loaded.resolvedGraphIri ?? req.iri;
    if (_visitedDocumentIris.contains(effectiveIri)) {
      _visitedDocumentIris.add(req.iri);
      return;
    }

    // Meter cumulative scanned triples prior to Graph.mergeFrom.
    final nextTotalTriples = _totalScannedTriples + loaded.graph.length;
    if (nextTotalTriples > quotas.maxTotalShapesTriples) {
      throw ShaclQuotaException(
        'Cumulative shapes triples ($nextTotalTriples) exceed '
        'maxTotalShapesTriples (${quotas.maxTotalShapesTriples}).',
        kind: ShaclQuotaKind.maxTotalShapesTriples,
        limit: quotas.maxTotalShapesTriples,
        observed: nextTotalTriples,
      );
    }

    final headers = _extractActiveHeaders(
      loaded.graph,
      effectiveIri,
      requestedIri: req.iri,
    );

    // Check named ontology series version clashes (V1 != V2, including
    // V1 != null && V2 == null) and detect already-visited (O, V?) identity.
    var allNamedAlreadyActive = headers.namedOntologies.isNotEmpty;
    for (final entry in headers.namedOntologies.entries) {
      final ontIri = entry.key;
      final verIri = entry.value;
      if (_activeNamedOntologies.containsKey(ontIri)) {
        final existingVer = _activeNamedOntologies[ontIri];
        if (existingVer != verIri) {
          throw ShaclImportsException(
            'Conflicting versions for ontology <${ontIri.value}> in '
            'owl:imports closure.',
            importIri: verIri ?? effectiveIri,
            conflictingIri: existingVer ?? ontIri,
          );
        }
      } else {
        allNamedAlreadyActive = false;
      }
    }

    // Check owl:incompatibleWith symmetrically BEFORE skipping or merging so
    // an already-seen or newly loaded document never hides an incompatibility.
    final candidateIds = <Iri>{
      req.iri,
      effectiveIri,
      ...headers.namedOntologies.keys,
      ...headers.namedOntologies.values.nonNulls,
    };
    for (final id in candidateIds) {
      final declarer = _incompatibleTargets[id];
      if (declarer != null) {
        throw ShaclImportsException(
          'Imported ontology conflicts with an active owl:incompatibleWith '
          'constraint.',
          importIri: id,
          conflictingIri: declarer,
        );
      }
    }
    for (final (incTarget, sourceIri) in headers.incompatibleWith) {
      if (_activeIdentityIris.contains(incTarget) ||
          candidateIds.contains(incTarget)) {
        throw ShaclImportsException(
          'Imported ontology declares owl:incompatibleWith an active ontology.',
          importIri: sourceIri,
          conflictingIri: incTarget,
        );
      }
    }

    // If every named ontology header in H(G, u) already matches an active
    // `(O, V?)` identity (e.g. cyclic root re-import or diamond via O and V),
    // skip merging to prevent BlankNode duplication.
    if (allNamedAlreadyActive || identical(loaded.graph, rootShapesGraph)) {
      _visitedDocumentIris
        ..add(req.iri)
        ..add(effectiveIri);
      return;
    }

    _loadedImportsCount++;
    _totalScannedTriples = nextTotalTriples;
    _visitedDocumentIris
      ..add(req.iri)
      ..add(effectiveIri);
    _activeIdentityIris
      ..add(req.iri)
      ..add(effectiveIri);

    for (final entry in headers.namedOntologies.entries) {
      _activeNamedOntologies[entry.key] = entry.value;
      _activeIdentityIris.add(entry.key);
      if (entry.value != null) {
        _activeIdentityIris.add(entry.value!);
        _visitedDocumentIris.add(entry.value!);
      }
    }
    for (final (incTarget, sourceIri) in headers.incompatibleWith) {
      _incompatibleTargets.putIfAbsent(incTarget, () => sourceIri);
    }

    _importedGraphs.add(loaded.graph);
    for (final childImp in headers.imports) {
      if (!_visitedDocumentIris.contains(childImp)) {
        _queue.addLast(_PendingImport(childImp, req.depth + 1));
      }
    }
  }

  /// Materializes the final assembled [Graph], returning [rootShapesGraph]
  /// verbatim when zero external imports were accepted or standardizing
  /// imported blank nodes apart via [Graph.mergeFrom].
  Graph finish() {
    if (_importedGraphs.isEmpty) {
      return rootShapesGraph;
    }
    final assembled = InMemoryGraph(rootShapesGraph.triples);
    for (final imported in _importedGraphs) {
      assembled.mergeFrom(imported);
    }
    return assembled;
  }

  /// Extracts active Core §6.1 ontology header directives (`H(G, u)`) from
  /// [graph] for canonical document IRI [u] (and optional pre-redirect
  /// [requestedIri]).
  static _OntologyHeaderInfo _extractActiveHeaders(
    Graph graph,
    Iri? u, {
    Iri? requestedIri,
  }) {
    // Core §6.1: H(G, u) = {IriTerm(u)} U {s in RdfSubject | (s, owl:versionIRI, IriTerm(u)) in G}
    // when u != null (also probing requestedIri when a loader remapped an
    // owl:versionIRI request to a primary graph IRI); all `graph.subjects` when u == null.
    final headerSubjects = <RdfSubject>{};
    if (u != null) {
      final uTerm = IriTerm(u);
      headerSubjects.add(uTerm);
      for (final t in graph.match(predicate: Owl.versionIri, object: uTerm)) {
        headerSubjects.add(t.subject);
      }
      if (requestedIri != null && requestedIri != u) {
        final reqTerm = IriTerm(requestedIri);
        headerSubjects.add(reqTerm);
        for (final t in graph.match(
          predicate: Owl.versionIri,
          object: reqTerm,
        )) {
          headerSubjects.add(t.subject);
        }
      }
    } else {
      headerSubjects.addAll(graph.subjects);
    }

    final namedOntologies = <Iri, Iri?>{};
    final imports = <Iri>{};
    final incompatible = <(Iri, Iri)>[];

    for (final s in headerSubjects) {
      final reportIri = u ?? (s is IriTerm ? s.iri : _kFallbackImportsIri);

      final verObjs = graph.objectsOf(s, Owl.versionIri).toList();
      Iri? versionIri;
      if (verObjs.length > 1) {
        throw ShaclImportsException(
          'Ontology header declares more than one owl:versionIRI.',
          importIri: reportIri,
        );
      }
      if (verObjs.length == 1) {
        final vObj = verObjs.single;
        if (vObj is! IriTerm) {
          throw ShaclImportsException(
            'owl:versionIRI object must be an IRI.',
            importIri: reportIri,
          );
        }
        versionIri = vObj.iri;
      }

      final impObjs = graph.objectsOf(s, Owl.imports).toList();
      for (final impObj in impObjs) {
        if (impObj is! IriTerm) {
          throw ShaclImportsException(
            'owl:imports object must be an IRI.',
            importIri: reportIri,
          );
        }
        imports.add(impObj.iri);
      }

      final incObjs = graph.objectsOf(s, Owl.incompatibleWith).toList();
      for (final incObj in incObjs) {
        if (incObj is! IriTerm) {
          throw ShaclImportsException(
            'owl:incompatibleWith object must be an IRI.',
            importIri: reportIri,
          );
        }
        incompatible.add((incObj.iri, reportIri));
      }

      final isExplicitHeader =
          verObjs.isNotEmpty ||
          impObjs.isNotEmpty ||
          incObjs.isNotEmpty ||
          graph.contains(Triple(s, Rdf.type, Owl.ontology)) ||
          graph.contains(Triple(s, Rdf.type, Shacl.classShapesGraph)) ||
          graph.contains(Triple(s, Rdf.type, Shacl.classRulesGraph)) ||
          graph.contains(Triple(s, Rdf.type, Shacl.classGraph));

      if (isExplicitHeader && s is IriTerm) {
        final ontIri = s.iri;
        if (namedOntologies.containsKey(ontIri) &&
            namedOntologies[ontIri] != versionIri) {
          throw ShaclImportsException(
            'Conflicting owl:versionIRI declarations on ontology header.',
            importIri: ontIri,
            conflictingIri: versionIri ?? namedOntologies[ontIri],
          );
        }
        namedOntologies[ontIri] = versionIri;
      }
    }

    return _OntologyHeaderInfo(
      namedOntologies: namedOntologies,
      imports: imports.toList(growable: false),
      incompatibleWith: incompatible,
    );
  }
}
