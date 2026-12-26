/// RDF 1.1 [Dataset] W3C JSON-LD 1.1 Framing entry points ([frameFromRdf] and
/// [frameFromRdfAsync]).
///
/// Converts [Dataset] instances directly into indexed subject maps via
/// [fromRdfInternal] and [NodeMapGenerator] prior to any asynchronous suspension
/// point—supporting up to `defaultMaxQuads` (`1,000,000` quads) without
/// re-expanding the data graph and without linking `to_rdf/`,
/// `package:rfc8785`, or `package:http`.
library;

import 'package:rdf_dart/rdf_dart.dart';

import '../from_rdf/from_rdf_options.dart';
import '../from_rdf/from_rdf_processor.dart';
import '../input.dart';
import '../json/json_parser.dart';
import '../loader/document_loader.dart';
import '../node_map/node_map_generator.dart';
import '../quotas.dart';
import 'frame_options.dart';
import 'frame_processor.dart';

/// Frames an RDF 1.1 [dataset] against [frame] synchronously (`0` `Future`
/// allocations), returning a detached mutable JSON-LD object
/// (`Map<String, Object?>`).
///
/// Under W3C JSON-LD 1.1's default [JsonLdFrameFromRdfOptions.omitGraph]
/// setting (`true`, with default [JsonLdFrameFromRdfOptions.compactArrays]
/// `true`), top-level output cardinality depends on the number of matched root
/// subjects (`results.length`), where `graphKey` is the compacted `@graph`
/// keyword or alias in [frame]'s `@context` and `'@context'` is prepended only
/// when the effective context is non-empty:
///
/// - `0` matches: `{'@context': ...}` (or `{}`) when
///   [JsonLdFrameFromRdfOptions.omitGraph] is `true`;
///   `{'@context': ..., graphKey: <Object?>[]}` when `false`.
/// - `1` match (`node`, including `{}` after single-reference blank-node `@id`
///   pruning): `{'@context': ..., ...node}` when
///   [JsonLdFrameFromRdfOptions.omitGraph] and
///   [JsonLdFrameFromRdfOptions.compactArrays] are `true` (or
///   `{graphKey: [node]}` when [JsonLdFrameFromRdfOptions.compactArrays] is
///   `false`); `{'@context': ..., graphKey: <Object?>[node]}` when
///   [JsonLdFrameFromRdfOptions.omitGraph] is `false`.
/// - `>= 2` matches (`node1, node2, ...`):
///   `{'@context': ..., graphKey: <Object?>[node1, node2, ...]}` regardless of
///   [JsonLdFrameFromRdfOptions.omitGraph].
///
/// Callers treating framing as a multi-row graph query should pass
/// `JsonLdFrameFromRdfOptions(omitGraph: false)` so `result[graphKey]` is
/// always a `List<Object?>` and `0` matches (`[]`) remain distinguishable from
/// `1` pruned blank-node match (`[{}]`).
///
/// Throws a `JsonLdProfileException` if [dataset] uses RDF 1.2 `TripleTerm`s or
/// directional `rdf:dirLangString` literals.
Map<String, Object?> frameFromRdf(
  Dataset dataset,
  JsonLdInput frame, {
  JsonLdFrameFromRdfOptions options = const JsonLdFrameFromRdfOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
}) {
  validateQuotas(options.quotas);
  final byteBudget = InputByteBudget(options.quotas.maxInputBytes);
  final graphMap = _datasetToGraphMap(dataset, options, byteBudget);

  return frameNodeMapSync(
    graphMap: graphMap,
    frame: frame,
    options: _toFrameOptions(options),
    remoteInputUrl: null,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
  );
}

/// Frames an RDF 1.1 [dataset] against [frame] asynchronously over
/// [documentLoader], returning a detached mutable JSON-LD object
/// (`Map<String, Object?>`).
///
/// Builds the indexed node map synchronously before awaiting [frame] expansion
/// so the intermediate expanded subject list is released immediately.
///
/// Under W3C JSON-LD 1.1's default [JsonLdFrameFromRdfOptions.omitGraph]
/// setting (`true`, with default [JsonLdFrameFromRdfOptions.compactArrays]
/// `true`), top-level output cardinality depends on the number of matched root
/// subjects (`results.length`), where `graphKey` is the compacted `@graph`
/// keyword or alias in [frame]'s `@context` and `'@context'` is prepended only
/// when the effective context is non-empty:
///
/// - `0` matches: `{'@context': ...}` (or `{}`) when
///   [JsonLdFrameFromRdfOptions.omitGraph] is `true`;
///   `{'@context': ..., graphKey: <Object?>[]}` when `false`.
/// - `1` match (`node`, including `{}` after single-reference blank-node `@id`
///   pruning): `{'@context': ..., ...node}` when
///   [JsonLdFrameFromRdfOptions.omitGraph] and
///   [JsonLdFrameFromRdfOptions.compactArrays] are `true` (or
///   `{graphKey: [node]}` when [JsonLdFrameFromRdfOptions.compactArrays] is
///   `false`); `{'@context': ..., graphKey: <Object?>[node]}` when
///   [JsonLdFrameFromRdfOptions.omitGraph] is `false`.
/// - `>= 2` matches (`node1, node2, ...`):
///   `{'@context': ..., graphKey: <Object?>[node1, node2, ...]}` regardless of
///   [JsonLdFrameFromRdfOptions.omitGraph].
///
/// Callers treating framing as a multi-row graph query should pass
/// `JsonLdFrameFromRdfOptions(omitGraph: false)` so `result[graphKey]` is
/// always a `List<Object?>` and `0` matches (`[]`) remain distinguishable from
/// `1` pruned blank-node match (`[{}]`).
///
/// Throws a `JsonLdProfileException` if [dataset] uses RDF 1.2 `TripleTerm`s or
/// directional `rdf:dirLangString` literals.
Future<Map<String, Object?>> frameFromRdfAsync(
  Dataset dataset,
  JsonLdInput frame, {
  JsonLdFrameFromRdfOptions options = const JsonLdFrameFromRdfOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
}) async {
  validateQuotas(options.quotas);
  final byteBudget = InputByteBudget(options.quotas.maxInputBytes);
  final graphMap = _datasetToGraphMap(dataset, options, byteBudget);

  return frameNodeMapAsync(
    graphMap: graphMap,
    frame: frame,
    options: _toFrameOptions(options),
    remoteInputUrl: null,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
  );
}

/// Converts [dataset] into an indexed `graphMap` via [fromRdfInternal]
/// (`ordered: false`, `preserveBlankNodeLabels: false`) and
/// [NodeMapGenerator.generate], releasing the intermediate expanded list upon
/// return.
Map<String, Map<String, Map<String, Object?>>> _datasetToGraphMap(
  Dataset dataset,
  JsonLdFrameFromRdfOptions options,
  InputByteBudget byteBudget,
) {
  final expanded = fromRdfInternal(
    dataset,
    options: JsonLdFromRdfOptions(
      useNativeTypes: options.useNativeTypes,
      useRdfType: options.useRdfType,
      ordered: false,
      rdfDirection: options.rdfDirection,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      preserveBlankNodeLabels: false,
      quotas: options.quotas,
    ),
    byteBudget: byteBudget,
  );
  return NodeMapGenerator(BlankNodeIdIssuer())
      .generate(expanded, documentUrl: options.baseIri?.value);
}

/// Projects [options] onto [JsonLdFrameOptions].
JsonLdFrameOptions _toFrameOptions(JsonLdFrameFromRdfOptions options) =>
    JsonLdFrameOptions(
      baseIri: options.baseIri,
      embed: options.embed,
      explicit: options.explicit,
      omitDefault: options.omitDefault,
      omitGraph: options.omitGraph,
      requireAll: options.requireAll,
      frameDefault: options.frameDefault,
      compactArrays: options.compactArrays,
      compactToRelative: options.compactToRelative,
      ordered: options.ordered,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      quotas: options.quotas,
      onWarning: options.onWarning,
    );
