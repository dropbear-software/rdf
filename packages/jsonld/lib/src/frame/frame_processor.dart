/// Top-level W3C JSON-LD 1.1 Framing processors ([frame] and [frameAsync], W3C
/// JSON-LD 1.1 Framing Section 5.1) and package-internal node-map framing
/// drivers ([frameNodeMapSync] and [frameNodeMapAsync]).
///
/// Shares one per-invocation [InputByteBudget], [SessionContextCache], and
/// [ContextEvaluationBudget] across input expansion, single-pass frame
/// expansion, and output compaction while remaining free of `from_rdf/`
/// dependencies so pure JSON-LD framing web bundles dead-code-eliminate RDF
/// `Dataset` serializers.
library;

import 'package:iri/iri.dart';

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
import 'frame_options.dart';
import 'framing_engine.dart';

/// Frames [input] against [frame] synchronously (`0` `Future` allocations),
/// returning a detached mutable JSON-LD object (`Map<String, Object?>`).
///
/// Under W3C JSON-LD 1.1's default [JsonLdFrameOptions.omitGraph] setting
/// (`true`, with default [JsonLdFrameOptions.compactArrays] `true`), top-level
/// output cardinality depends on the number of matched root subjects
/// (`results.length`), where `graphKey` is the compacted `@graph` keyword or
/// alias in [frame]'s `@context` and `'@context'` is prepended only when the
/// effective context is non-empty:
///
/// - `0` matches: `{'@context': ...}` (or `{}`) when
///   [JsonLdFrameOptions.omitGraph] is `true`;
///   `{'@context': ..., graphKey: <Object?>[]}` when `false`.
/// - `1` match (`node`, including `{}` after single-reference blank-node `@id`
///   pruning): `{'@context': ..., ...node}` when [JsonLdFrameOptions.omitGraph]
///   and [JsonLdFrameOptions.compactArrays] are `true` (or
///   `{graphKey: [node]}` when [JsonLdFrameOptions.compactArrays] is `false`);
///   `{'@context': ..., graphKey: <Object?>[node]}` when
///   [JsonLdFrameOptions.omitGraph] is `false`.
/// - `>= 2` matches (`node1, node2, ...`):
///   `{'@context': ..., graphKey: <Object?>[node1, node2, ...]}` regardless of
///   [JsonLdFrameOptions.omitGraph].
///
/// Callers treating framing as a multi-row graph query should pass
/// `JsonLdFrameOptions(omitGraph: false)` so `result[graphKey]` is always a
/// `List<Object?>` and `0` matches (`[]`) remain distinguishable from `1`
/// pruned blank-node match (`[{}]`).
Map<String, Object?> frame(
  JsonLdInput input,
  JsonLdInput frame, {
  JsonLdFrameOptions options = const JsonLdFrameOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
}) {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final byteBudget = InputByteBudget(quotas.maxInputBytes);
  final sessionCache = SessionContextCache(
    maxRemoteContextLoads: quotas.maxRemoteContextLoads,
  );
  final evalBudget = ContextEvaluationBudget(quotas.maxContextEvaluations);

  final ingested = _expandInputToGraphMapSync(
    input,
    options: options,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );

  return frameNodeMapSync(
    graphMap: ingested.graphMap,
    frame: frame,
    options: options,
    remoteInputUrl: ingested.remoteInputUrl,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );
}

/// Frames [input] against [frame] asynchronously over [documentLoader],
/// returning a detached mutable JSON-LD object (`Map<String, Object?>`).
///
/// Under W3C JSON-LD 1.1's default [JsonLdFrameOptions.omitGraph] setting
/// (`true`, with default [JsonLdFrameOptions.compactArrays] `true`), top-level
/// output cardinality depends on the number of matched root subjects
/// (`results.length`), where `graphKey` is the compacted `@graph` keyword or
/// alias in [frame]'s `@context` and `'@context'` is prepended only when the
/// effective context is non-empty:
///
/// - `0` matches: `{'@context': ...}` (or `{}`) when
///   [JsonLdFrameOptions.omitGraph] is `true`;
///   `{'@context': ..., graphKey: <Object?>[]}` when `false`.
/// - `1` match (`node`, including `{}` after single-reference blank-node `@id`
///   pruning): `{'@context': ..., ...node}` when [JsonLdFrameOptions.omitGraph]
///   and [JsonLdFrameOptions.compactArrays] are `true` (or
///   `{graphKey: [node]}` when [JsonLdFrameOptions.compactArrays] is `false`);
///   `{'@context': ..., graphKey: <Object?>[node]}` when
///   [JsonLdFrameOptions.omitGraph] is `false`.
/// - `>= 2` matches (`node1, node2, ...`):
///   `{'@context': ..., graphKey: <Object?>[node1, node2, ...]}` regardless of
///   [JsonLdFrameOptions.omitGraph].
///
/// Callers treating framing as a multi-row graph query should pass
/// `JsonLdFrameOptions(omitGraph: false)` so `result[graphKey]` is always a
/// `List<Object?>` and `0` matches (`[]`) remain distinguishable from `1`
/// pruned blank-node match (`[{}]`).
Future<Map<String, Object?>> frameAsync(
  JsonLdInput input,
  JsonLdInput frame, {
  JsonLdFrameOptions options = const JsonLdFrameOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
}) async {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final byteBudget = InputByteBudget(quotas.maxInputBytes);
  final sessionCache = SessionContextCache(
    maxRemoteContextLoads: quotas.maxRemoteContextLoads,
  );
  final evalBudget = ContextEvaluationBudget(quotas.maxContextEvaluations);

  final ingested = await _expandInputToGraphMapAsync(
    input,
    options: options,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );

  return frameNodeMapAsync(
    graphMap: ingested.graphMap,
    frame: frame,
    options: options,
    remoteInputUrl: ingested.remoteInputUrl,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );
}

/// Package-internal synchronous framing driver over a pre-generated [graphMap].
Map<String, Object?> frameNodeMapSync({
  required Map<String, Map<String, Map<String, Object?>>> graphMap,
  required JsonLdInput frame,
  required JsonLdFrameOptions options,
  required Iri? remoteInputUrl,
  required SyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  SessionContextCache? sessionCache,
  ContextEvaluationBudget? evaluationBudget,
}) {
  final quotas = options.quotas;
  final effectiveSessionCache =
      sessionCache ??
      SessionContextCache(maxRemoteContextLoads: quotas.maxRemoteContextLoads);
  final effectiveEvalBudget =
      evaluationBudget ?? ContextEvaluationBudget(quotas.maxContextEvaluations);

  final frameMeta = expandFrameWithMetadataSync(
    frame,
    baseIri: options.baseIri,
    allowJsonNoncharacters: options.allowJsonNoncharacters,
    quotas: quotas,
    onWarning: options.onWarning,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: effectiveSessionCache,
    evaluationBudget: effectiveEvalBudget,
  );

  final frameOutcome = _executeFramingStage(
    graphMap: graphMap,
    frameMeta: frameMeta,
    options: options,
    remoteInputUrl: remoteInputUrl,
  );

  final opaqueJsonContainers = Set<Object>.identity();
  final rawCompacted = runRawCompactionSync(
    expandedInput: frameOutcome.results,
    unwrappedContext: frameMeta.extractedContext,
    contextBaseUrl: frameMeta.remoteFrameUrl,
    documentBaseIri: remoteInputUrl,
    options: _toCompactOptions(options),
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: effectiveSessionCache,
    evaluationBudget: effectiveEvalBudget,
    opaqueJsonContainers: opaqueJsonContainers,
  );

  return FramingEngine.finalizeCompactedRoot(
    rawCompacted: rawCompacted.rawCompacted,
    hadMatchedNodes: frameOutcome.hadMatchedNodes,
    hasPreserveWrapper: frameOutcome.hasPreserveWrapper,
    compactedGraphKey: rawCompacted.compactedGraphKey,
    extractedContext: frameMeta.extractedContext,
    opaqueJsonContainers: opaqueJsonContainers,
    omitGraph: options.omitGraph,
    ordered: options.ordered,
  );
}

/// Package-internal asynchronous framing driver over a pre-generated
/// [graphMap].
Future<Map<String, Object?>> frameNodeMapAsync({
  required Map<String, Map<String, Map<String, Object?>>> graphMap,
  required JsonLdInput frame,
  required JsonLdFrameOptions options,
  required Iri? remoteInputUrl,
  required AsyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  SessionContextCache? sessionCache,
  ContextEvaluationBudget? evaluationBudget,
}) async {
  final quotas = options.quotas;
  final effectiveSessionCache =
      sessionCache ??
      SessionContextCache(maxRemoteContextLoads: quotas.maxRemoteContextLoads);
  final effectiveEvalBudget =
      evaluationBudget ?? ContextEvaluationBudget(quotas.maxContextEvaluations);

  final frameMeta = await expandFrameWithMetadataAsync(
    frame,
    baseIri: options.baseIri,
    allowJsonNoncharacters: options.allowJsonNoncharacters,
    quotas: quotas,
    onWarning: options.onWarning,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: effectiveSessionCache,
    evaluationBudget: effectiveEvalBudget,
  );

  final frameOutcome = _executeFramingStage(
    graphMap: graphMap,
    frameMeta: frameMeta,
    options: options,
    remoteInputUrl: remoteInputUrl,
  );

  final opaqueJsonContainers = Set<Object>.identity();
  final rawCompacted = await runRawCompactionAsync(
    expandedInput: frameOutcome.results,
    unwrappedContext: frameMeta.extractedContext,
    contextBaseUrl: frameMeta.remoteFrameUrl,
    documentBaseIri: remoteInputUrl,
    options: _toCompactOptions(options),
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: effectiveSessionCache,
    evaluationBudget: effectiveEvalBudget,
    opaqueJsonContainers: opaqueJsonContainers,
  );

  return FramingEngine.finalizeCompactedRoot(
    rawCompacted: rawCompacted.rawCompacted,
    hadMatchedNodes: frameOutcome.hadMatchedNodes,
    hasPreserveWrapper: frameOutcome.hasPreserveWrapper,
    compactedGraphKey: rawCompacted.compactedGraphKey,
    extractedContext: frameMeta.extractedContext,
    opaqueJsonContainers: opaqueJsonContainers,
    omitGraph: options.omitGraph,
    ordered: options.ordered,
  );
}

/// Expands [input] with `ordered: false` and converts the expanded array into
/// an indexed `graphMap`, releasing the intermediate expanded array immediately.
({Map<String, Map<String, Map<String, Object?>>> graphMap, Iri? remoteInputUrl})
_expandInputToGraphMapSync(
  JsonLdInput input, {
  required JsonLdFrameOptions options,
  required SyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
}) {
  final meta = expandWithMetadataSync(
    input,
    options: _toInputExpandOptions(options),
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
  );
  final graphMap = NodeMapGenerator(BlankNodeIdIssuer()).generate(
    meta.expanded,
    documentUrl: (meta.remoteDocumentUrl ?? options.baseIri)?.value,
  );
  return (graphMap: graphMap, remoteInputUrl: meta.remoteDocumentUrl);
}

/// Expands [input] asynchronously with `ordered: false` and converts the
/// expanded array into an indexed `graphMap` before [frameAsync] expands the
/// frame document.
Future<
  ({
    Map<String, Map<String, Map<String, Object?>>> graphMap,
    Iri? remoteInputUrl,
  })
>
_expandInputToGraphMapAsync(
  JsonLdInput input, {
  required JsonLdFrameOptions options,
  required AsyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
}) async {
  final meta = await expandWithMetadataAsync(
    input,
    options: _toInputExpandOptions(options),
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
  );
  final graphMap = NodeMapGenerator(BlankNodeIdIssuer()).generate(
    meta.expanded,
    documentUrl: (meta.remoteDocumentUrl ?? options.baseIri)?.value,
  );
  return (graphMap: graphMap, remoteInputUrl: meta.remoteDocumentUrl);
}

/// Computes pre-merge baseline units, selects `@default` or `@merged`, runs an
/// isolated [FramingEngine] instance, and clears [graphMap] so subject maps and
/// engine caches become garbage-collection-eligible before compaction begins.
({List<Object?> results, bool hadMatchedNodes, bool hasPreserveWrapper})
_executeFramingStage({
  required Map<String, Map<String, Map<String, Object?>>> graphMap,
  required ExpandedFrameMetadata frameMeta,
  required JsonLdFrameOptions options,
  required Iri? remoteInputUrl,
}) {
  final quotas = options.quotas;
  final baselineGraphUnits = quotas.maxExpandedNodes == null
      ? 0
      : computeBaselineGraphUnits(graphMap);

  final initialGraphName = (options.frameDefault || frameMeta.hadTopLevelGraph)
      ? '@default'
      : '@merged';
  if (initialGraphName == '@merged') {
    graphMap['@merged'] = mergeNodeMaps(graphMap, ordered: options.ordered);
  }

  final outcome = FramingEngine(
    graphMap: graphMap,
    initialGraphName: initialGraphName,
    embed: options.embed,
    explicit: options.explicit,
    omitDefault: options.omitDefault,
    omitGraph: options.omitGraph,
    requireAll: options.requireAll,
    ordered: options.ordered,
    quotas: quotas,
    baselineGraphUnits: baselineGraphUnits,
    frameDocumentUrl: (frameMeta.remoteFrameUrl ?? options.baseIri)?.value,
    inputDocumentUrl: (remoteInputUrl ?? options.baseIri)?.value,
  ).frame(frameMeta.expanded);

  graphMap.clear();
  return outcome;
}

/// Projects [options] onto data-expansion [JsonLdExpandOptions] (`ordered:
/// false`).
JsonLdExpandOptions _toInputExpandOptions(JsonLdFrameOptions options) =>
    JsonLdExpandOptions(
      baseIri: options.baseIri,
      expandContext: options.expandContext,
      ordered: false,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      quotas: options.quotas,
      onWarning: options.onWarning,
    );

/// Projects [options] onto output-compaction [JsonLdCompactOptions].
JsonLdCompactOptions _toCompactOptions(JsonLdFrameOptions options) =>
    JsonLdCompactOptions(
      baseIri: options.baseIri,
      compactArrays: options.compactArrays,
      compactToRelative: options.compactToRelative,
      ordered: options.ordered,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      quotas: options.quotas,
      onWarning: options.onWarning,
    );
