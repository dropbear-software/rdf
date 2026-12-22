/// Top-level W3C JSON-LD 1.1 Compaction processors ([compact] and
/// [compactAsync], W3C JSON-LD 1.1 Processing Algorithms and API Section 9.1).
///
/// Shares one per-invocation [InputByteBudget], [SessionContextCache], and
/// [ContextEvaluationBudget] across input expansion and compaction so shared
/// remote `@context` IRIs fetch and parse at most once per call.
library;

import '../context/context_stepper.dart';
import '../expand/expand_options.dart';
import '../expand/expansion_stepper.dart';
import '../input.dart';
import '../json/json_parser.dart';
import '../loader/document_loader.dart';
import '../quotas.dart';
import 'compact_options.dart';
import 'compaction_stepper.dart';

/// Compacts [input] against [context] synchronously (`0` `Future` allocations),
/// returning a detached mutable JSON-LD object (`Map<String, Object?>`).
Map<String, Object?> compact(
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

  // W3C §9.1 `compact()` Step 4: expand with `ordered: false`.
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

  return compactExpandedSync(
    expandedInput: meta.expanded,
    context: context,
    options: options,
    documentLoader: documentLoader,
    remoteDocumentUrl: meta.remoteDocumentUrl,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );
}

/// Compacts [input] against [context] asynchronously, returning a detached
/// mutable JSON-LD object (`Map<String, Object?>`).
Future<Map<String, Object?>> compactAsync(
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

  return compactExpandedAsync(
    expandedInput: meta.expanded,
    context: context,
    options: options,
    documentLoader: documentLoader,
    remoteDocumentUrl: meta.remoteDocumentUrl,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );
}
