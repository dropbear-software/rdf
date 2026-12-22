/// W3C JSON-LD 1.1 Flattening processors ([flatten], [flattenAsync],
/// [flattenCompacted], and [flattenCompactedAsync], W3C JSON-LD 1.1 Processing
/// Algorithms and API Sections 7.1 and 9.1).
///
/// Splits W3C's polymorphic `flatten(input, optional context)` into strongly
/// typed uncompacted (`List<Map<String, Object?>>`) and single-expansion
/// compacted (`Map<String, Object?>`) processor pairs while preserving
/// post-redirect [RemoteDocument.documentUrl] for relative `@context` and IRI
/// compaction (`flatten#t0044`).
library;

import '../collation/code_point_order.dart';
import '../compact/compact_options.dart';
import '../compact/compaction_stepper.dart';
import '../context/context_stepper.dart';
import '../expand/expand_options.dart';
import '../expand/expansion_stepper.dart';
import '../input.dart';
import '../json/json_parser.dart';
import '../loader/document_loader.dart';
import '../node_map/node_map_generator.dart';
import '../quotas.dart';

/// Flattens [input] synchronously into uncompacted W3C Flattened Expanded form
/// (`List<Map<String, Object?>>`, `0` `Future` allocations).
List<Map<String, Object?>> flatten(
  JsonLdInput input, {
  JsonLdFlattenOptions options = const JsonLdExpandOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
}) {
  final quotas = options.quotas;
  validateQuotas(quotas);

  // W3C §9.1 `flatten()` Step 4: expand with `ordered: false`.
  final meta = expandWithMetadataSync(
    input,
    options: JsonLdExpandOptions(
      baseIri: options.baseIri,
      expandContext: options.expandContext,
      ordered: false,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      quotas: quotas,
      onWarning: options.onWarning,
    ),
    documentLoader: documentLoader,
  );

  return _flattenExpandedNodes(
    meta.expanded,
    ordered: options.ordered,
    documentUrl: (meta.remoteDocumentUrl ?? options.baseIri)?.value,
  );
}

/// Flattens [input] asynchronously into uncompacted W3C Flattened Expanded form
/// (`List<Map<String, Object?>>`).
Future<List<Map<String, Object?>>> flattenAsync(
  JsonLdInput input, {
  JsonLdFlattenOptions options = const JsonLdExpandOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
}) async {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final meta = await expandWithMetadataAsync(
    input,
    options: JsonLdExpandOptions(
      baseIri: options.baseIri,
      expandContext: options.expandContext,
      ordered: false,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      quotas: quotas,
      onWarning: options.onWarning,
    ),
    documentLoader: documentLoader,
  );

  return _flattenExpandedNodes(
    meta.expanded,
    ordered: options.ordered,
    documentUrl: (meta.remoteDocumentUrl ?? options.baseIri)?.value,
  );
}

/// Flattens [input] and compacts the flattened graph against [context] in one
/// synchronous pipeline (`0` `Future` allocations), preserving post-redirect
/// [RemoteDocument.documentUrl] and avoiding redundant re-expansion.
Map<String, Object?> flattenCompacted(
  JsonLdInput input,
  JsonLdContextInput context, {
  JsonLdCompactOptions options = const JsonLdCompactOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
}) {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final byteBudget = InputByteBudget(quotas.maxInputBytes);
  final sessionCache = SessionContextCache(
    maxRemoteContextLoads: quotas.maxRemoteContextLoads,
  );
  final evalBudget = ContextEvaluationBudget(quotas.maxContextEvaluations);

  final meta = expandWithMetadataSync(
    input,
    options: JsonLdExpandOptions(
      baseIri: options.baseIri,
      expandContext: options.expandContext,
      ordered: false,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      quotas: quotas,
      onWarning: options.onWarning,
    ),
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );

  final flattened = _flattenExpandedNodes(
    meta.expanded,
    ordered: options.ordered,
    documentUrl: (meta.remoteDocumentUrl ?? options.baseIri)?.value,
  );

  return compactExpandedSync(
    expandedInput: flattened,
    context: context,
    options: options,
    documentLoader: documentLoader,
    remoteDocumentUrl: meta.remoteDocumentUrl,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );
}

/// Flattens [input] and compacts the flattened graph against [context]
/// asynchronously, preserving post-redirect [RemoteDocument.documentUrl] and
/// avoiding redundant re-expansion.
Future<Map<String, Object?>> flattenCompactedAsync(
  JsonLdInput input,
  JsonLdContextInput context, {
  JsonLdCompactOptions options = const JsonLdCompactOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
}) async {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final byteBudget = InputByteBudget(quotas.maxInputBytes);
  final sessionCache = SessionContextCache(
    maxRemoteContextLoads: quotas.maxRemoteContextLoads,
  );
  final evalBudget = ContextEvaluationBudget(quotas.maxContextEvaluations);

  final meta = await expandWithMetadataAsync(
    input,
    options: JsonLdExpandOptions(
      baseIri: options.baseIri,
      expandContext: options.expandContext,
      ordered: false,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      quotas: quotas,
      onWarning: options.onWarning,
    ),
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );

  final flattened = _flattenExpandedNodes(
    meta.expanded,
    ordered: options.ordered,
    documentUrl: (meta.remoteDocumentUrl ?? options.baseIri)?.value,
  );

  return compactExpandedAsync(
    expandedInput: flattened,
    context: context,
    options: options,
    documentLoader: documentLoader,
    remoteDocumentUrl: meta.remoteDocumentUrl,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );
}

/// Executes W3C JSON-LD 1.1 Section 7.1 Flattening over [expanded] using
/// [NodeMapGenerator] and an `O(1)`-stack worklist for `ordered: true` key
/// sorting.
List<Map<String, Object?>> _flattenExpandedNodes(
  List<Map<String, Object?>> expanded, {
  required bool ordered,
  required String? documentUrl,
}) {
  final nodeMap = NodeMapGenerator(BlankNodeIdIssuer())
      .generate(expanded, documentUrl: documentUrl);
  final defaultGraph = nodeMap['@default']!;

  // W3C §7.1 Step 4: attach non-`@default` graphs under `defaultGraph[graphName]['@graph']`.
  final namedGraphs = <String>[
    for (final graphName in nodeMap.keys)
      if (graphName != '@default') graphName,
  ];
  if (ordered && namedGraphs.length > 1) {
    namedGraphs.sort(compareCodePoints);
  }

  for (var i = 0; i < namedGraphs.length; i++) {
    final graphName = namedGraphs[i];
    final entry = defaultGraph.putIfAbsent(
      graphName,
      () => <String, Object?>{'@id': graphName},
    );
    final graph = nodeMap[graphName]!;
    final graphNodes = <Map<String, Object?>>[];
    entry['@graph'] = graphNodes;

    final subjectIds = graph.keys.toList(growable: false);
    if (ordered && subjectIds.length > 1) {
      subjectIds.sort(compareCodePoints);
    }
    for (var j = 0; j < subjectIds.length; j++) {
      final node = graph[subjectIds[j]]!;
      if (!(node.length == 1 && node.containsKey('@id'))) {
        graphNodes.add(node);
      }
    }
  }

  // W3C §7.1 Steps 5–6: collect non-stub nodes from `defaultGraph`.
  final flattened = <Map<String, Object?>>[];
  final defaultIds = defaultGraph.keys.toList(growable: false);
  if (ordered && defaultIds.length > 1) {
    defaultIds.sort(compareCodePoints);
  }
  for (var i = 0; i < defaultIds.length; i++) {
    final node = defaultGraph[defaultIds[i]]!;
    if (!(node.length == 1 && node.containsKey('@id'))) {
      flattened.add(node);
    }
  }

  if (ordered && flattened.isNotEmpty) {
    _deepSortFlattenedMapsInPlace(flattened);
  }
  return flattened;
}

/// Deep-sorts flattened node, `@list`, and value-object map keys in Unicode
/// scalar code-point order in `O(1)` native call-stack space, skipping opaque
/// `@value` payloads where `map['@type'] == '@json'`.
void _deepSortFlattenedMapsInPlace(List<Map<String, Object?>> flattened) {
  final worklist = <Object>[flattened];
  while (worklist.isNotEmpty) {
    final current = worklist.removeLast();
    if (current is List) {
      for (var i = 0; i < current.length; i++) {
        final item = current[i];
        if (item is Map<String, Object?>) {
          worklist.add(item);
        } else if (item is List) {
          worklist.add(item);
        }
      }
    } else if (current is Map<String, Object?>) {
      final isJsonLiteral = current['@type'] == '@json';
      if (current.length > 1) {
        final sortedEntries = current.entries.toList(growable: false)
          ..sort((a, b) => compareCodePoints(a.key, b.key));
        current.clear();
        for (var i = 0; i < sortedEntries.length; i++) {
          final e = sortedEntries[i];
          current[e.key] = e.value;
        }
      }
      for (final entry in current.entries) {
        if (isJsonLiteral && entry.key == '@value') {
          continue;
        }
        final val = entry.value;
        if (val is Map<String, Object?>) {
          worklist.add(val);
        } else if (val is List) {
          worklist.add(val);
        }
      }
    }
  }
}
