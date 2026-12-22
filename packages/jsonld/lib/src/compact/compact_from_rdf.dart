/// Expansion-free RDF 1.1 [Dataset] compaction entry points ([compactFromRdf]
/// and [compactFromRdfAsync]).
///
/// Pipes [fromRdfInternal] output directly into [CompactionStepper] without
/// linking `ExpansionStepper`, `NodeMapGenerator`, `toRdf`, `package:rfc8785`,
/// or `package:http`, supporting full `defaultMaxQuads` (`1,000,000` quads)
/// across both synchronous and asynchronous document loaders.
library;

import 'package:rdf_dart/rdf_dart.dart';

import '../context/context_stepper.dart';
import '../from_rdf/from_rdf_options.dart';
import '../from_rdf/from_rdf_processor.dart';
import '../input.dart';
import '../json/json_parser.dart';
import '../loader/document_loader.dart';
import '../quotas.dart';
import 'compact_options.dart';
import 'compaction_stepper.dart';

/// Serializes [dataset] via `fromRdf` and compacts the expanded graph against
/// [context] in one synchronous, expansion-free pipeline (`0` `Future`
/// allocations), returning a detached mutable JSON-LD object
/// (`Map<String, Object?>`).
Map<String, Object?> compactFromRdf(
  Dataset dataset,
  JsonLdContextInput context, {
  JsonLdCompactFromRdfOptions options = const JsonLdCompactFromRdfOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
}) {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final byteBudget = InputByteBudget(quotas.maxInputBytes);
  final sessionCache = SessionContextCache(
    maxRemoteContextLoads: quotas.maxRemoteContextLoads,
  );
  final evalBudget = ContextEvaluationBudget(quotas.maxContextEvaluations);

  final expanded = fromRdfInternal(
    dataset,
    options: _toFromRdfOptions(options),
    byteBudget: byteBudget,
  );

  return compactExpandedSync(
    expandedInput: expanded,
    context: context,
    options: _toCompactOptions(options),
    documentLoader: documentLoader,
    remoteDocumentUrl: null,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );
}

/// Serializes [dataset] via `fromRdf` and compacts the expanded graph against
/// [context] asynchronously, supporting [AsyncDocumentLoader] (such as
/// `HttpDocumentLoader`) without linking `ExpansionStepper`.
Future<Map<String, Object?>> compactFromRdfAsync(
  Dataset dataset,
  JsonLdContextInput context, {
  JsonLdCompactFromRdfOptions options = const JsonLdCompactFromRdfOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
}) async {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final byteBudget = InputByteBudget(quotas.maxInputBytes);
  final sessionCache = SessionContextCache(
    maxRemoteContextLoads: quotas.maxRemoteContextLoads,
  );
  final evalBudget = ContextEvaluationBudget(quotas.maxContextEvaluations);

  final expanded = fromRdfInternal(
    dataset,
    options: _toFromRdfOptions(options),
    byteBudget: byteBudget,
  );

  return compactExpandedAsync(
    expandedInput: expanded,
    context: context,
    options: _toCompactOptions(options),
    documentLoader: documentLoader,
    remoteDocumentUrl: null,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );
}

/// Projects [options] onto [JsonLdFromRdfOptions].
JsonLdFromRdfOptions _toFromRdfOptions(JsonLdCompactFromRdfOptions options) =>
    JsonLdFromRdfOptions(
      useNativeTypes: options.useNativeTypes,
      useRdfType: options.useRdfType,
      ordered: options.ordered,
      rdfDirection: options.rdfDirection,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      preserveBlankNodeLabels: options.preserveBlankNodeLabels,
      quotas: options.quotas,
    );

/// Projects [options] onto [JsonLdCompactOptions].
JsonLdCompactOptions _toCompactOptions(JsonLdCompactFromRdfOptions options) =>
    JsonLdCompactOptions(
      baseIri: options.baseIri,
      compactArrays: options.compactArrays,
      compactToRelative: options.compactToRelative,
      ordered: options.ordered,
      allowJsonNoncharacters: options.allowJsonNoncharacters,
      quotas: options.quotas,
      onWarning: options.onWarning,
    );
