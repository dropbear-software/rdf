/// Resumable `O(1)`-stack W3C JSON-LD 1.1 Expansion and Value Expansion engine
/// (`expand`, `expandAsync`, W3C JSON-LD 1.1 Processing Algorithms and API
/// Sections 5.1, 5.3, and 9.1).
///
/// ### Context Delegation During Expansion
///
/// During W3C Section 5.1 Expansion, every `IRI Expansion` call runs
/// synchronously against an immutable [ActiveContext] (`localContext: null,
/// defined: null`). Remote document suspension can therefore occur **only** at
/// the six Section 5.1 steps that invoke Context Processing (Section 4.1), each
/// of which [ExpansionStepper] delegates to a child [ContextProcessingStepper]:
///
/// 1. **Step 4.2:** Scalar property-scoped `@context` on [_ScalarExpFrame]
///    (evaluated using the defining term's `baseUrl` captured at Step 3 and
///    `overrideProtected: true`, `#tc023`–`#tc024`).
/// 2. **Step 8:** Object property-scoped `@context` on [_MapExpFrame]
///    (evaluated using the defining term's `baseUrl` captured at Step 3 before
///    Step 7 `previousContext` rollback, with `overrideProtected: true`).
/// 3. **Step 9:** Inline `element['@context']` on [_MapExpFrame] (evaluated
///    against `activeContext.originalBaseIri`).
/// 4. **Step 11:** Code-point-sorted `@type`-scoped `@context`s on
///    [_MapExpFrame] (evaluated against the Step 10 `typeScopedContext`
///    snapshot with `propagate: false`).
/// 5. **Step 13.8.3.2:** `@container: @type` index-term scoped `@context` on
///    [_ContainerMapExpFrame] (evaluated against
///    `activeContext.previousContext ?? activeContext` with `propagate: false`,
///    `#tc013`, `#tm008`).
/// 6. **Step 14.2.2:** `@nest` property-scoped `@context` isolated per
///    [_NestUnfoldFrame] (`overrideProtected: true`, `#tc037`).
///
/// Child expansion outputs return to their waiting parent frame through the
/// single-slot register `ExpansionStepper._lastChildResult`, keeping native
/// call-stack depth `O(1)` on arbitrarily deep documents.
library;

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show BaseDirection, LanguageTag;

import '../collation/code_point_order.dart';
import '../context/active_context.dart';
import '../context/context_stepper.dart';
import '../exception.dart';
import '../input.dart';
import '../iri/lax_iri_resolver.dart';
import '../json/json_parser.dart';
import '../json/value_normalizer.dart';
import '../loader/document_loader.dart';
import '../quotas.dart';
import 'expand_options.dart';

/// The `12` W3C JSON-LD 1.1 node/value keywords processed during standard
/// (`frameExpansion == false`) Expansion Step 13.4; remaining recognized
/// Framing/directive keywords expand to `null`/drop without error.
const Set<String> _kHandledExpansionKeywords = <String>{
  '@id',
  '@type',
  '@graph',
  '@included',
  '@value',
  '@language',
  '@direction',
  '@index',
  '@list',
  '@set',
  '@reverse',
  '@nest',
};

/// Additional W3C JSON-LD 1.1 Framing keywords processed during Frame Expansion
/// (`frameExpansion == true`) at Expansion Step 13.4.
const Set<String> _kHandledFrameKeywords = <String>{
  '@default',
  '@embed',
  '@explicit',
  '@omitDefault',
  '@requireAll',
};

/// Metadata and expanded node frames returned by single-pass W3C JSON-LD 1.1
/// Frame Expansion ([expandFrameWithMetadataSync] and
/// [expandFrameWithMetadataAsync]).
typedef ExpandedFrameMetadata = ({
  List<Map<String, Object?>> expanded,
  Iri? remoteFrameUrl,
  Object? extractedContext,
  bool hadTopLevelGraph,
});

/// Expands [input] synchronously into W3C Expanded JSON-LD form (`0` `Future`
/// allocations).
List<Map<String, Object?>> expand(
  JsonLdInput input, {
  JsonLdExpandOptions options = const JsonLdExpandOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
}) =>
    expandInternalSync(input, options: options, documentLoader: documentLoader);

/// Expands [input] asynchronously into W3C Expanded JSON-LD form.
Future<List<Map<String, Object?>>> expandAsync(
  JsonLdInput input, {
  JsonLdExpandOptions options = const JsonLdExpandOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
}) => expandInternalAsync(
  input,
  options: options,
  documentLoader: documentLoader,
);

/// Package-internal synchronous expansion entrypoint supporting pre-debited
/// byte budgets for `JsonLdDecoder` chunked streaming.
List<Map<String, Object?>> expandInternalSync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required SyncDocumentLoader documentLoader,
  int initialDebitedBytes = 0,
  bool preDebitedRootJson = false,
}) => expandWithMetadataSync(
  input,
  options: options,
  documentLoader: documentLoader,
  initialDebitedBytes: initialDebitedBytes,
  preDebitedRootJson: preDebitedRootJson,
).expanded;

/// Package-internal synchronous expansion entrypoint returning both the
/// expanded node list and any post-redirect [RemoteDocument.documentUrl], while
/// accepting shared per-call budgets and caches across multi-stage pipelines.
({List<Map<String, Object?>> expanded, Iri? remoteDocumentUrl})
expandWithMetadataSync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required SyncDocumentLoader documentLoader,
  int initialDebitedBytes = 0,
  bool preDebitedRootJson = false,
  InputByteBudget? byteBudget,
  SessionContextCache? sessionCache,
  ContextEvaluationBudget? evaluationBudget,
}) {
  final res = _runExpansionWithMetadataSync(
    input,
    options: options,
    documentLoader: documentLoader,
    frameExpansion: false,
    initialDebitedBytes: initialDebitedBytes,
    preDebitedRootJson: preDebitedRootJson,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
  );
  return (expanded: res.expanded, remoteDocumentUrl: res.remoteFrameUrl);
}

/// Package-internal single-pass synchronous W3C JSON-LD 1.1 Frame Expansion
/// entrypoint advertising [LoadDocumentOptions.frameOptions], validating root
/// object structure, composing inline `@context` with plain-JSON HTTP `Link`
/// `effectiveContextUrl`, and capturing pre-unwrap `hadTopLevelGraph`.
ExpandedFrameMetadata expandFrameWithMetadataSync(
  JsonLdInput frame, {
  required Iri? baseIri,
  required bool allowJsonNoncharacters,
  required JsonLdQuotas quotas,
  required JsonLdWarningCallback? onWarning,
  required SyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
}) => _runExpansionWithMetadataSync(
  frame,
  options: JsonLdExpandOptions(
    baseIri: baseIri,
    ordered: false,
    allowJsonNoncharacters: allowJsonNoncharacters,
    quotas: quotas,
    onWarning: onWarning,
  ),
  documentLoader: documentLoader,
  frameExpansion: true,
  byteBudget: byteBudget,
  sessionCache: sessionCache,
  evaluationBudget: evaluationBudget,
);

/// Shared synchronous driver for standard Expansion and Frame Expansion.
ExpandedFrameMetadata _runExpansionWithMetadataSync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required SyncDocumentLoader documentLoader,
  required bool frameExpansion,
  int initialDebitedBytes = 0,
  bool preDebitedRootJson = false,
  InputByteBudget? byteBudget,
  SessionContextCache? sessionCache,
  ContextEvaluationBudget? evaluationBudget,
}) {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final activeByteBudget =
      byteBudget ??
      InputByteBudget(
        quotas.maxInputBytes,
        initialDebitedBytes: initialDebitedBytes,
      );
  final activeSessionCache =
      sessionCache ??
      SessionContextCache(maxRemoteContextLoads: quotas.maxRemoteContextLoads);
  final activeEvalBudget =
      evaluationBudget ?? ContextEvaluationBudget(quotas.maxContextEvaluations);

  final (rootDoc, remoteMeta) = _resolveInputSync(
    input,
    options: options,
    documentLoader: documentLoader,
    byteBudget: activeByteBudget,
    preDebitedRootJson: preDebitedRootJson,
    loadOptions: frameExpansion
        ? LoadDocumentOptions.frameOptions
        : const LoadDocumentOptions(),
  );

  // W3C §9.1 Steps 2–5 (`#t0076`): `originalBaseIri` tracks the physical
  // document URL (restored on `@context: null`), whereas `options.baseIri`
  // overrides the initial active base IRI when explicitly provided.
  final originalBaseIri = remoteMeta?.documentUrl ?? options.baseIri;
  final initialBaseIri = options.baseIri ?? remoteMeta?.documentUrl;

  Object? extractedContext = const <String, Object?>{};
  if (frameExpansion) {
    if (rootDoc is! Map<String, Object?>) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.invalidFrame,
        message: 'JSON-LD frame document must be a JSON object',
        documentUrl: originalBaseIri?.value,
      );
    }
    extractedContext = _composeExtractedFrameContext(
      rootDoc,
      remoteMeta?.effectiveContextUrl,
    );
  }

  var rootContext = ActiveContext(
    baseIri: initialBaseIri?.value,
    originalBaseIri: originalBaseIri,
  );

  if (!frameExpansion && options.expandContext != null) {
    final localExpandCtx = extractContextInput(
      options.expandContext!,
      quotas: quotas,
      byteBudget: activeByteBudget,
      baseIri: originalBaseIri,
    );
    rootContext = ContextProcessingStepper.runSync(
      activeContext: rootContext,
      localContext: localExpandCtx,
      baseUrl: originalBaseIri,
      documentLoader: documentLoader,
      quotas: quotas,
      byteBudget: activeByteBudget,
      sessionCache: activeSessionCache,
      evaluationBudget: activeEvalBudget,
      onWarning: options.onWarning,
    );
  }

  if (remoteMeta?.effectiveContextUrl != null) {
    final linkCtxIri = remoteMeta!.effectiveContextUrl!;
    rootContext = ContextProcessingStepper.runSync(
      activeContext: rootContext,
      localContext: linkCtxIri.value,
      baseUrl: linkCtxIri,
      documentLoader: documentLoader,
      quotas: quotas,
      byteBudget: activeByteBudget,
      sessionCache: activeSessionCache,
      evaluationBudget: activeEvalBudget,
      onWarning: options.onWarning,
    );
  }

  final stepper = ExpansionStepper(
    initialContext: rootContext,
    rootElement: rootDoc,
    baseUrl: originalBaseIri,
    options: options,
    sessionCache: activeSessionCache,
    evaluationBudget: activeEvalBudget,
    frameExpansion: frameExpansion,
  );

  while (true) {
    final stepRes = stepper.step();
    if (stepRes is ExpansionStepDone) {
      return (
        expanded: stepRes.expanded,
        remoteFrameUrl: remoteMeta?.documentUrl,
        extractedContext: extractedContext,
        hadTopLevelGraph: stepRes.hadTopLevelGraph,
      );
    }
    final load = (stepRes as ExpansionStepYieldLoad).request;
    final ConsumedRemoteDocument consumed;
    try {
      consumed = loadAndConsumeSync(
        documentLoader,
        load.url,
        options: load.options,
        isRemoteContext: true,
        quotas: quotas,
        byteBudget: activeByteBudget,
        contextChain: load.contextChain,
      );
    } on JsonLdProcessingException catch (e) {
      stepper.resumeContextWithError(e);
      continue;
    }
    stepper.resumeContextWithDocument(consumed.document, consumed.documentUrl);
  }
}

/// Package-internal asynchronous expansion entrypoint shared by `expandAsync`
/// and `toRdfAsync`.
Future<List<Map<String, Object?>>> expandInternalAsync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required AsyncDocumentLoader documentLoader,
}) async => (await expandWithMetadataAsync(
  input,
  options: options,
  documentLoader: documentLoader,
)).expanded;

/// Package-internal asynchronous expansion entrypoint returning both the
/// expanded node list and any post-redirect [RemoteDocument.documentUrl], while
/// accepting shared per-call budgets and caches across multi-stage pipelines.
Future<({List<Map<String, Object?>> expanded, Iri? remoteDocumentUrl})>
expandWithMetadataAsync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required AsyncDocumentLoader documentLoader,
  InputByteBudget? byteBudget,
  SessionContextCache? sessionCache,
  ContextEvaluationBudget? evaluationBudget,
}) async {
  final res = await _runExpansionWithMetadataAsync(
    input,
    options: options,
    documentLoader: documentLoader,
    frameExpansion: false,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
  );
  return (expanded: res.expanded, remoteDocumentUrl: res.remoteFrameUrl);
}

/// Package-internal single-pass asynchronous W3C JSON-LD 1.1 Frame Expansion
/// entrypoint advertising [LoadDocumentOptions.frameOptions], validating root
/// object structure, composing inline `@context` with plain-JSON HTTP `Link`
/// `effectiveContextUrl`, and capturing pre-unwrap `hadTopLevelGraph`.
Future<ExpandedFrameMetadata> expandFrameWithMetadataAsync(
  JsonLdInput frame, {
  required Iri? baseIri,
  required bool allowJsonNoncharacters,
  required JsonLdQuotas quotas,
  required JsonLdWarningCallback? onWarning,
  required AsyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
}) => _runExpansionWithMetadataAsync(
  frame,
  options: JsonLdExpandOptions(
    baseIri: baseIri,
    ordered: false,
    allowJsonNoncharacters: allowJsonNoncharacters,
    quotas: quotas,
    onWarning: onWarning,
  ),
  documentLoader: documentLoader,
  frameExpansion: true,
  byteBudget: byteBudget,
  sessionCache: sessionCache,
  evaluationBudget: evaluationBudget,
);

/// Shared asynchronous driver for standard Expansion and Frame Expansion.
Future<ExpandedFrameMetadata> _runExpansionWithMetadataAsync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required AsyncDocumentLoader documentLoader,
  required bool frameExpansion,
  InputByteBudget? byteBudget,
  SessionContextCache? sessionCache,
  ContextEvaluationBudget? evaluationBudget,
}) async {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final activeByteBudget = byteBudget ?? InputByteBudget(quotas.maxInputBytes);
  final activeSessionCache =
      sessionCache ??
      SessionContextCache(maxRemoteContextLoads: quotas.maxRemoteContextLoads);
  final activeEvalBudget =
      evaluationBudget ?? ContextEvaluationBudget(quotas.maxContextEvaluations);

  final (rootDoc, remoteMeta) = await _resolveInputAsync(
    input,
    options: options,
    documentLoader: documentLoader,
    byteBudget: activeByteBudget,
    loadOptions: frameExpansion
        ? LoadDocumentOptions.frameOptions
        : const LoadDocumentOptions(),
  );

  // W3C §9.1 Steps 2–5 (`#t0076`): `originalBaseIri` tracks the physical
  // document URL (restored on `@context: null`), whereas `options.baseIri`
  // overrides the initial active base IRI when explicitly provided.
  final originalBaseIri = remoteMeta?.documentUrl ?? options.baseIri;
  final initialBaseIri = options.baseIri ?? remoteMeta?.documentUrl;

  Object? extractedContext = const <String, Object?>{};
  if (frameExpansion) {
    if (rootDoc is! Map<String, Object?>) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.invalidFrame,
        message: 'JSON-LD frame document must be a JSON object',
        documentUrl: originalBaseIri?.value,
      );
    }
    extractedContext = _composeExtractedFrameContext(
      rootDoc,
      remoteMeta?.effectiveContextUrl,
    );
  }

  var rootContext = ActiveContext(
    baseIri: initialBaseIri?.value,
    originalBaseIri: originalBaseIri,
  );

  if (!frameExpansion && options.expandContext != null) {
    final localExpandCtx = extractContextInput(
      options.expandContext!,
      quotas: quotas,
      byteBudget: activeByteBudget,
      baseIri: originalBaseIri,
    );
    rootContext = await ContextProcessingStepper.runAsync(
      activeContext: rootContext,
      localContext: localExpandCtx,
      baseUrl: originalBaseIri,
      documentLoader: documentLoader,
      quotas: quotas,
      byteBudget: activeByteBudget,
      sessionCache: activeSessionCache,
      evaluationBudget: activeEvalBudget,
      onWarning: options.onWarning,
    );
  }

  if (remoteMeta?.effectiveContextUrl != null) {
    final linkCtxIri = remoteMeta!.effectiveContextUrl!;
    rootContext = await ContextProcessingStepper.runAsync(
      activeContext: rootContext,
      localContext: linkCtxIri.value,
      baseUrl: linkCtxIri,
      documentLoader: documentLoader,
      quotas: quotas,
      byteBudget: activeByteBudget,
      sessionCache: activeSessionCache,
      evaluationBudget: activeEvalBudget,
      onWarning: options.onWarning,
    );
  }

  final stepper = ExpansionStepper(
    initialContext: rootContext,
    rootElement: rootDoc,
    baseUrl: originalBaseIri,
    options: options,
    sessionCache: activeSessionCache,
    evaluationBudget: activeEvalBudget,
    frameExpansion: frameExpansion,
  );

  while (true) {
    final stepRes = stepper.step();
    if (stepRes is ExpansionStepDone) {
      return (
        expanded: stepRes.expanded,
        remoteFrameUrl: remoteMeta?.documentUrl,
        extractedContext: extractedContext,
        hadTopLevelGraph: stepRes.hadTopLevelGraph,
      );
    }
    final load = (stepRes as ExpansionStepYieldLoad).request;
    final ConsumedRemoteDocument consumed;
    try {
      consumed = await loadAndConsumeAsync(
        documentLoader,
        load.url,
        options: load.options,
        isRemoteContext: true,
        quotas: quotas,
        byteBudget: activeByteBudget,
        contextChain: load.contextChain,
      );
    } on JsonLdProcessingException catch (e) {
      stepper.resumeContextWithError(e);
      continue;
    }
    stepper.resumeContextWithDocument(consumed.document, consumed.documentUrl);
  }
}

/// Composes a frame's inline `'@context'` entry with an optional plain-JSON
/// HTTP `Link` [effectiveContextUrl] so output compaction and emitted
/// `'@context'` evaluate identical context definitions.
Object? _composeExtractedFrameContext(
  Map<String, Object?> rawFrame,
  Iri? effectiveContextUrl,
) {
  final hasInline = rawFrame.containsKey('@context');
  final inlineCtx = rawFrame['@context'];
  if (effectiveContextUrl == null) {
    return hasInline ? inlineCtx : const <String, Object?>{};
  }
  final linkStr = effectiveContextUrl.value;
  if (!hasInline) {
    return linkStr;
  }
  if (inlineCtx == null) {
    return <Object?>[linkStr, null];
  }
  if ((inlineCtx is Map && inlineCtx.isEmpty) ||
      (inlineCtx is List && inlineCtx.isEmpty)) {
    return linkStr;
  }
  if (inlineCtx is List) {
    return <Object?>[linkStr, ...inlineCtx];
  }
  return <Object?>[linkStr, inlineCtx];
}

/// Outcome returned by a single synchronous `ExpansionStepper.step()` slice.
sealed class ExpansionStepResult {
  const ExpansionStepResult();
}

/// Terminal outcome carrying the finalized top-level Expanded JSON-LD array.
final class ExpansionStepDone extends ExpansionStepResult {
  /// Finalized top-level expanded node objects.
  final List<Map<String, Object?>> expanded;

  /// Whether the expanded root object contained a top-level `'@graph'` entry
  /// prior to W3C Section 9.1 `expand()` Step 8 single-key `@graph` unwrapping.
  final bool hadTopLevelGraph;

  /// Creates a terminal expansion result.
  const ExpansionStepDone(this.expanded, {this.hadTopLevelGraph = false});
}

/// Suspension request forwarded from an active [ContextProcessingStepper] gate.
final class ExpansionStepYieldLoad extends ExpansionStepResult {
  /// Underlying remote-context load request.
  final ContextStepYieldLoad request;

  /// Creates an expansion context-load suspension result.
  const ExpansionStepYieldLoad(this.request);
}

/// Resumable `O(1)`-native-call-stack state machine executing W3C JSON-LD 1.1
/// Expansion (Section 5.1) and Value Expansion (Section 5.3) while delegating
/// all context gates to [ContextProcessingStepper].
final class ExpansionStepper {
  /// Original document base URL used for diagnostic redaction.
  final Iri? _baseUrl;

  /// Active expansion options (`ordered`, `allowJsonNoncharacters`, `quotas`,
  /// `onWarning`).
  final JsonLdExpandOptions _options;

  /// Per-call remote context cache shared across all delegated context gates.
  final SessionContextCache _sessionCache;

  /// Per-call context evaluation credit budget shared across all context gates.
  final ContextEvaluationBudget _evalBudget;

  /// Explicit heap-allocated expansion frame stack (`O(1)` native stack).
  final List<_ExpFrame> _stack = <_ExpFrame>[];

  /// Currently running or suspended child [ContextProcessingStepper] at one of
  /// the six context gates, or `null`.
  ContextProcessingStepper? _activeContextStepper;

  /// Continuation invoked with the resulting [ActiveContext] when
  /// [_activeContextStepper] finishes.
  void Function(ActiveContext)? _onContextComplete;

  /// Running count of expanded output maps allocated during this operation
  /// (checked against `JsonLdQuotas.maxExpandedNodes`).
  int _expandedNodeCount = 0;

  /// Single-slot return register holding the output of the most recently popped
  /// child `_ExpFrame`.
  Object? _lastChildResult;

  /// Whether the root element has completed expansion.
  bool _hasRootCompleted = false;

  /// Creates an `O(1)`-stack expansion state machine over [rootElement].
  ExpansionStepper({
    required ActiveContext initialContext,
    required Object? rootElement,
    required this._baseUrl,
    required this._options,
    required this._sessionCache,
    required ContextEvaluationBudget evaluationBudget,
    bool frameExpansion = false,
  }) : _evalBudget = evaluationBudget {
    _pushElement(
      activeContext: initialContext,
      activeProperty: null,
      element: rootElement,
      fromMap: false,
      pointerSegment: null,
      frameExpansion: frameExpansion,
    );
  }

  /// Forwards a fetched remote context document to the currently suspended
  /// [ContextProcessingStepper].
  void resumeContextWithDocument(Object? parsedDoc, Iri redirectedDocumentUrl) {
    final sub = _activeContextStepper;
    if (sub == null) {
      throw StateError('ExpansionStepper is not awaiting a remote context');
    }
    sub.resumeWithDocument(parsedDoc, redirectedDocumentUrl);
  }

  /// Forwards a remote-context load error to the currently suspended
  /// [ContextProcessingStepper].
  void resumeContextWithError(JsonLdProcessingException error) {
    final sub = _activeContextStepper;
    if (sub == null) {
      throw StateError('ExpansionStepper is not awaiting a remote context');
    }
    sub.resumeWithError(error);
  }

  /// Advances expansion until completion ([ExpansionStepDone]) or an uncached
  /// remote-context suspension ([ExpansionStepYieldLoad]).
  ExpansionStepResult step() {
    while (true) {
      if (_activeContextStepper != null) {
        final ctxRes = _activeContextStepper!.step();
        if (ctxRes is ContextStepYieldLoad) {
          return ExpansionStepYieldLoad(ctxRes);
        }
        final completedCtx = (ctxRes as ContextStepDone).activeContext;
        final callback = _onContextComplete!;
        _activeContextStepper = null;
        _onContextComplete = null;
        callback(completedCtx);
        continue;
      }

      if (_stack.isEmpty) {
        if (!_hasRootCompleted) {
          _hasRootCompleted = true;
        }
        final rawRoot = _lastChildResult;
        final hadTopGraph =
            rawRoot is Map<String, Object?> && rawRoot.containsKey('@graph');
        return ExpansionStepDone(
          _finalizeRootOutput(rawRoot),
          hadTopLevelGraph: hadTopGraph,
        );
      }

      final top = _stack.last;
      if (top is _ScalarExpFrame) {
        _stepScalarFrame(top);
      } else if (top is _ArrayExpFrame) {
        _stepArrayFrame(top);
      } else if (top is _MapExpFrame) {
        _stepMapFrame(top);
      } else if (top is _ContainerMapExpFrame) {
        _stepContainerMapFrame(top);
      } else if (top is _NestUnfoldFrame) {
        _stepNestUnfoldFrame(top);
      }
    }
  }

  /// Launches a child [ContextProcessingStepper] for a context gate, wiring its
  /// parent JSON Pointer prefix and installing [onComplete] to receive the
  /// updated [ActiveContext].
  void _delegateContext({
    required ActiveContext activeContext,
    required Object? localContext,
    required Iri? baseUrl,
    required void Function(ActiveContext) onComplete,
    bool overrideProtected = false,
    bool propagate = true,
    String? extraPointerSegment,
  }) {
    final prefix = _reconstructRawPointerSegments();
    if (extraPointerSegment != null) {
      prefix.add(extraPointerSegment);
    }
    _activeContextStepper = ContextProcessingStepper(
      activeContext: activeContext,
      localContext: localContext,
      baseUrl: baseUrl,
      quotas: _options.quotas,
      sessionCache: _sessionCache,
      evaluationBudget: _evalBudget,
      overrideProtected: overrideProtected,
      propagate: propagate,
      onWarning: _options.onWarning,
      parentPointerPrefix: prefix,
    );
    _onContextComplete = onComplete;
  }

  /// Pushes the appropriate [_ExpFrame] (`_ArrayExpFrame`, `_MapExpFrame`, or
  /// `_ScalarExpFrame`) for [element] onto [_stack], enforcing `maxNestingDepth`
  /// and capturing `activeProperty`'s scoped context and `baseUrl` upfront
  /// before Step 7 can revert non-propagated contexts.
  void _pushElement({
    required ActiveContext activeContext,
    required String? activeProperty,
    required Object? element,
    required bool fromMap,
    required String? pointerSegment,
    required bool frameExpansion,
    bool suppressPropertyScopedContext = false,
    bool isDefaultValueArray = false,
  }) {
    // Step 1: `element == null` -> return `null`.
    if (element == null) {
      _deliverResult(null);
      return;
    }

    final maxDepth = _options.quotas.maxNestingDepth;
    final nextDepth = _stack.length + 1;
    if (maxDepth != null && nextDepth > maxDepth) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxNestingDepth,
        maxAllowed: maxDepth,
        observed: nextDepth,
        documentUrl: _baseUrl?.value,
      );
    }

    // W3C Section 5.1 Step 3 (`#tc023`, `#tc024`): capture both
    // `propertyScopedContext` and `propertyScopedBaseUrl` from `activeProperty`
    // before Step 7 reverts non-propagated contexts to `previousContext`.
    final propDef = (suppressPropertyScopedContext || activeProperty == null)
        ? null
        : activeContext.terms[activeProperty];
    final hasPropCtx = propDef != null && propDef.hasLocalContext;
    final propCtx = propDef?.localContext;
    final propBaseUrl = propDef?.baseUrl;

    if (element is List<Object?>) {
      _stack.add(
        _ArrayExpFrame(
          activeContext: activeContext,
          activeProperty: activeProperty,
          elements: element,
          fromMap: fromMap,
          pointerSegment: pointerSegment,
          frameExpansion: frameExpansion,
          suppressPropertyScopedContext: suppressPropertyScopedContext,
          isDefaultValueArray: isDefaultValueArray,
        ),
      );
      return;
    }

    if (element is Map<String, Object?>) {
      _stack.add(
        _MapExpFrame(
          activeContext: activeContext,
          activeProperty: activeProperty,
          element: element,
          fromMap: fromMap,
          hasPropertyScopedContext: hasPropCtx,
          propertyScopedContext: propCtx,
          propertyScopedBaseUrl: propBaseUrl,
          pointerSegment: pointerSegment,
          frameExpansion: frameExpansion,
        ),
      );
      return;
    }

    // Step 4: scalar (`bool`, `int`, `double`, `String`).
    _stack.add(
      _ScalarExpFrame(
        activeContext: activeContext,
        activeProperty: activeProperty,
        scalar: element,
        hasPropertyScopedContext: hasPropCtx,
        propertyScopedContext: propCtx,
        propertyScopedBaseUrl: propBaseUrl,
        pointerSegment: pointerSegment,
        frameExpansion: frameExpansion,
      ),
    );
  }

  /// Executes W3C Section 5.1 Step 4 for a primitive [frame] (dropping
  /// free-floating scalars, applying Step 4.2 scalar property-scoped `@context`,
  /// and running Section 5.3 Value Expansion).
  void _stepScalarFrame(_ScalarExpFrame frame) {
    // Step 4.1: drop free-floating scalar when `activeProperty` is `null` or
    // `'@graph'`.
    if (frame.activeProperty == null || frame.activeProperty == '@graph') {
      _stack.removeLast();
      _deliverResult(null);
      return;
    }

    // Step 4.2: evaluate scalar property-scoped context using the defining
    // term's `baseUrl` captured at Step 3 and `overrideProtected: true`.
    if (frame.hasPropertyScopedContext && !frame.appliedScopedContext) {
      frame.appliedScopedContext = true;
      _delegateContext(
        activeContext: frame.activeContext,
        localContext: frame.propertyScopedContext,
        baseUrl: frame.propertyScopedBaseUrl,
        overrideProtected: true,
        onComplete: (updatedCtx) {
          frame.activeContext = updatedCtx;
        },
      );
      return;
    }

    // Step 4.3: Value Expansion.
    final expandedVal = _expandValue(
      frame.activeContext,
      frame.activeProperty!,
      frame.scalar,
    );
    _stack.removeLast();
    _deliverResult(expandedVal);
  }

  /// Executes W3C Section 5.1 Step 5 iteratively over a JSON array [frame],
  /// wrapping nested list-of-list array items in `{'@list': ...}` when
  /// `activeProperty`'s container mapping includes `@list` (Step 5.2.2).
  void _stepArrayFrame(_ArrayExpFrame frame) {
    if (frame.waitingForItem) {
      frame.waitingForItem = false;
      var expandedItem = _lastChildResult;
      final propDef = frame.activeProperty == null
          ? null
          : frame.activeContext.terms[frame.activeProperty!];
      if (propDef != null &&
          propDef.containerMapping.contains('@list') &&
          expandedItem is List<Object?>) {
        _debitExpandedMap();
        expandedItem = <String, Object?>{'@list': expandedItem};
      }
      if (expandedItem is List<Object?>) {
        frame.result.addAll(expandedItem);
      } else if (expandedItem != null) {
        frame.result.add(expandedItem);
      }
    }

    while (frame.index < frame.elements.length) {
      final idx = frame.index++;
      final elem = frame.elements[idx];
      if (frame.isDefaultValueArray &&
          elem is String &&
          _expandsToNullKeyword(frame.activeContext, elem)) {
        frame.result.add('@null');
        continue;
      }
      frame.currentPointerIndex = idx;
      frame.waitingForItem = true;
      _pushElement(
        activeContext: frame.activeContext,
        activeProperty: frame.activeProperty,
        element: elem,
        fromMap: frame.fromMap,
        pointerSegment: idx.toString(),
        frameExpansion: frame.frameExpansion,
        suppressPropertyScopedContext: frame.suppressPropertyScopedContext,
      );
      return;
    }

    _stack.removeLast();
    _deliverResult(frame.result);
  }

  /// Executes W3C Section 5.1 Steps 6–19 across [_MapPhase] transitions for a
  /// JSON object [frame].
  void _stepMapFrame(_MapExpFrame frame) {
    switch (frame.phase) {
      case _MapPhase.initAndContextGates:
        // Step 7: revert non-propagated `previousContext` unless `fromMap`,
        // `element` has an entry expanding to `@value`, or `element` consists
        // solely of a single entry expanding to `@id`.
        if (!frame.checkedStep7) {
          frame.checkedStep7 = true;
          if (frame.activeContext.previousContext != null && !frame.fromMap) {
            var hasExpandedValue = false;
            var isSingleExpandedId = false;
            for (final k in frame.element.keys) {
              final ek = frame.activeContext.expandIriSync(
                k,
                vocab: true,
                maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
              );
              if (ek == '@value') {
                hasExpandedValue = true;
                break;
              }
            }
            if (!hasExpandedValue && frame.element.length == 1) {
              final onlyKey = frame.element.keys.first;
              final ek = frame.activeContext.expandIriSync(
                onlyKey,
                vocab: true,
                maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
              );
              isSingleExpandedId = ek == '@id';
            }
            if (!hasExpandedValue && !isSingleExpandedId) {
              frame.activeContext = frame.activeContext.previousContext!;
            }
          }
        }

        // Step 8: evaluate property-scoped context captured at Step 3.
        if (frame.hasPropertyScopedContext && !frame.appliedStep8) {
          frame.appliedStep8 = true;
          _delegateContext(
            activeContext: frame.activeContext,
            localContext: frame.propertyScopedContext,
            baseUrl: frame.propertyScopedBaseUrl,
            overrideProtected: true,
            onComplete: (updated) {
              frame.activeContext = updated;
            },
          );
          return;
        }

        // Step 9: evaluate inline `element['@context']` using
        // `activeContext.originalBaseIri`.
        if (!frame.appliedStep9 && frame.element.containsKey('@context')) {
          frame.appliedStep9 = true;
          _delegateContext(
            activeContext: frame.activeContext,
            localContext: frame.element['@context'],
            baseUrl: frame.activeContext.originalBaseIri,
            extraPointerSegment: '@context',
            onComplete: (updated) {
              frame.activeContext = updated;
            },
          );
          return;
        }

        // Steps 10–11: snapshot `typeScopedContext` and collect code-point
        // sorted `@type` terms carrying scoped contexts.
        if (!frame.preparedTypeScopes) {
          frame.preparedTypeScopes = true;
          frame.typeScopedContext = frame.activeContext;
          final sortedKeys = frame.element.keys.toList(growable: false)
            ..sort(compareCodePoints);
          for (final k in sortedKeys) {
            final ek = frame.typeScopedContext.expandIriSync(
              k,
              vocab: true,
              maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
            );
            if (ek != '@type') {
              continue;
            }
            final rawTypeVal = frame.element[k];
            final typeTerms = <String>[];
            if (rawTypeVal is String) {
              typeTerms.add(rawTypeVal);
            } else if (rawTypeVal is List) {
              for (final item in rawTypeVal) {
                if (item is String) {
                  typeTerms.add(item);
                }
              }
            }
            typeTerms.sort(compareCodePoints);
            for (final term in typeTerms) {
              final td = frame.typeScopedContext.terms[term];
              if (td != null && td.hasLocalContext) {
                frame.pendingTypeScopedDefs.add(td);
              }
            }
          }
        }

        if (frame.typeScopeIdx < frame.pendingTypeScopedDefs.length) {
          final td = frame.pendingTypeScopedDefs[frame.typeScopeIdx++];
          _delegateContext(
            activeContext: frame.activeContext,
            localContext: td.localContext,
            baseUrl: td.baseUrl,
            propagate: false,
            onComplete: (updated) {
              frame.activeContext = updated;
            },
          );
          return;
        }

        // Step 12: compute `inputType` from last value of first `@type`-expanding
        // key in code-point order, and prepare Step 13 key list.
        _debitExpandedMap();
        final codePointKeys = frame.element.keys.toList(growable: false)
          ..sort(compareCodePoints);
        for (final k in codePointKeys) {
          final ek = frame.activeContext.expandIriSync(
            k,
            vocab: true,
            maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
          );
          if (ek == '@type') {
            final rawV = frame.element[k];
            final Object? lastV = rawV is List
                ? (rawV.isNotEmpty ? rawV.last : null)
                : rawV;
            if (lastV is String) {
              frame.inputType = frame.activeContext.expandIriSync(
                lastV,
                vocab: true,
                maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
              );
            }
            break;
          }
        }

        frame.keysToProcess = _options.ordered
            ? codePointKeys
            : frame.element.keys.toList(growable: false);
        frame.phase = _MapPhase.propertiesLoop;
        return;

      case _MapPhase.propertiesLoop:
        if (frame.pendingAction != _PendingPropAction.none) {
          _completePendingMapProperty(
            result: frame.result,
            nests: frame.nests,
            activeContext: frame.activeContext,
            action: frame.pendingAction,
            rawKey: frame.currentKey!,
            expandedProperty: frame.currentExpandedProp!,
            childOutput: _lastChildResult,
          );
          frame.pendingAction = _PendingPropAction.none;
        }

        if (frame.keyIdx < frame.keysToProcess.length) {
          final key = frame.keysToProcess[frame.keyIdx++];
          frame.currentKey = key;
          final pushed = _processSingleMapEntry(
            element: frame.element,
            key: key,
            activeContext: frame.activeContext,
            typeScopedContext: frame.typeScopedContext,
            activeProperty: frame.activeProperty,
            inputType: frame.inputType,
            result: frame.result,
            nests: frame.nests,
            frameExpansion: frame.frameExpansion,
            setPending: (action, expProp) {
              frame.pendingAction = action;
              frame.currentExpandedProp = expProp;
            },
          );
          if (pushed) {
            return;
          }
          return;
        }

        frame.currentKey = null;
        if (frame.nests.isNotEmpty) {
          final nestKeys = frame.nests.toList(growable: false);
          if (_options.ordered) {
            nestKeys.sort(compareCodePoints);
          }
          frame.sortedNestKeys = nestKeys;
        }
        frame.phase = _MapPhase.nestsLoop;
        return;

      case _MapPhase.nestsLoop:
        if (frame.nestKeyIdx < frame.sortedNestKeys.length) {
          final nestingKey = frame.sortedNestKeys[frame.nestKeyIdx];
          if (frame.currentNestValues == null) {
            final rawNested = frame.element[nestingKey];
            frame.currentNestValues = rawNested is List<Object?>
                ? rawNested
                : <Object?>[rawNested];
            frame.nestValIdx = 0;
          }
          if (frame.nestValIdx < frame.currentNestValues!.length) {
            final nestedVal = frame.currentNestValues![frame.nestValIdx++];
            _pushNestUnfoldFrame(
              enclosingContext: frame.activeContext,
              typeScopedContext: frame.typeScopedContext,
              nestingKey: nestingKey,
              nestedValue: nestedVal,
              targetResult: frame.result,
              activeProperty: frame.activeProperty,
              inputType: frame.inputType,
              frameExpansion: frame.frameExpansion,
            );
            return;
          }
          frame.currentNestValues = null;
          frame.nestKeyIdx++;
          return;
        }

        frame.phase = _MapPhase.postProcess;
        return;

      case _MapPhase.postProcess:
        final finalized = _postProcessExpandedMap(
          frame.result,
          activeProperty: frame.activeProperty,
          frameExpansion: frame.frameExpansion,
        );
        _stack.removeLast();
        _deliverResult(finalized);
        return;
    }
  }

  /// Validates that a `@nest` entry value [nestedValue] is a JSON object,
  /// checks `maxNestingDepth`, and pushes an isolated [_NestUnfoldFrame] (W3C
  /// Section 5.1 Step 14).
  void _pushNestUnfoldFrame({
    required ActiveContext enclosingContext,
    required ActiveContext typeScopedContext,
    required String nestingKey,
    required Object? nestedValue,
    required Map<String, Object?> targetResult,
    required String? activeProperty,
    required String? inputType,
    required bool frameExpansion,
  }) {
    if (nestedValue is! Map<String, Object?>) {
      throw _procError(
        JsonLdErrorCode.invalidNestValue,
        message: '@nest value must be a JSON object',
        offendingTerm: nestingKey,
        extraSegment: nestingKey,
      );
    }

    final maxDepth = _options.quotas.maxNestingDepth;
    final nextDepth = _stack.length + 1;
    if (maxDepth != null && nextDepth > maxDepth) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxNestingDepth,
        maxAllowed: maxDepth,
        observed: nextDepth,
        documentUrl: _baseUrl?.value,
      );
    }

    final nestDef = enclosingContext.terms[nestingKey];
    final hasScoped = nestDef != null && nestDef.hasLocalContext;

    _stack.add(
      _NestUnfoldFrame(
        activeContext: enclosingContext,
        typeScopedContext: typeScopedContext,
        nestingKey: nestingKey,
        nestedMap: nestedValue,
        targetResult: targetResult,
        activeProperty: activeProperty,
        inputType: inputType,
        hasPropertyScopedContext: hasScoped,
        propertyScopedContext: nestDef?.localContext,
        propertyScopedBaseUrl: nestDef?.baseUrl,
        frameExpansion: frameExpansion,
      ),
    );
  }

  /// Unfolds one `@nest` object [frame] into `frame.targetResult` (W3C Section
  /// 5.1 Step 14.2), isolating any property-scoped context on `nestingKey` so
  /// sibling `@nest` objects do not inherit it (`#tc037`).
  void _stepNestUnfoldFrame(_NestUnfoldFrame frame) {
    if (!frame.initialized) {
      if (frame.hasPropertyScopedContext && !frame.appliedScopedContext) {
        frame.appliedScopedContext = true;
        _delegateContext(
          activeContext: frame.activeContext,
          localContext: frame.propertyScopedContext,
          baseUrl: frame.propertyScopedBaseUrl,
          overrideProtected: true,
          extraPointerSegment: frame.nestingKey,
          onComplete: (updated) {
            frame.activeContext = updated;
            frame.typeScopedContext = updated;
          },
        );
        return;
      }

      // Step 14.2.1: reject any key inside `nestedMap` expanding to `@value`.
      for (final k in frame.nestedMap.keys) {
        final ek = frame.activeContext.expandIriSync(
          k,
          vocab: true,
          maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
        );
        if (ek == '@value') {
          throw _procError(
            JsonLdErrorCode.invalidNestValue,
            message: '@nest object cannot contain @value',
            offendingTerm: frame.nestingKey,
          );
        }
      }

      final keys = frame.nestedMap.keys.toList(growable: false);
      if (_options.ordered) {
        keys.sort(compareCodePoints);
      }
      frame.keysToProcess = keys;
      frame.initialized = true;
    }

    if (frame.pendingAction != _PendingPropAction.none) {
      _completePendingMapProperty(
        result: frame.targetResult,
        nests: frame.nests,
        activeContext: frame.activeContext,
        action: frame.pendingAction,
        rawKey: frame.currentKey!,
        expandedProperty: frame.currentExpandedProp!,
        childOutput: _lastChildResult,
      );
      frame.pendingAction = _PendingPropAction.none;
    }

    if (frame.keyIdx < frame.keysToProcess.length) {
      final key = frame.keysToProcess[frame.keyIdx++];
      frame.currentKey = key;
      _processSingleMapEntry(
        element: frame.nestedMap,
        key: key,
        activeContext: frame.activeContext,
        typeScopedContext: frame.typeScopedContext,
        activeProperty: frame.activeProperty,
        inputType: frame.inputType,
        result: frame.targetResult,
        nests: frame.nests,
        frameExpansion: frame.frameExpansion,
        setPending: (action, expProp) {
          frame.pendingAction = action;
          frame.currentExpandedProp = expProp;
        },
      );
      return;
    }

    frame.currentKey = null;
    if (!frame.sortedNestsPrepared) {
      frame.sortedNestsPrepared = true;
      if (frame.nests.isNotEmpty) {
        final nk = frame.nests.toList(growable: false);
        if (_options.ordered) {
          nk.sort(compareCodePoints);
        }
        frame.sortedNestKeys = nk;
      }
    }

    if (frame.nestKeyIdx < frame.sortedNestKeys.length) {
      final childNestKey = frame.sortedNestKeys[frame.nestKeyIdx];
      if (frame.currentNestValues == null) {
        final rawNested = frame.nestedMap[childNestKey];
        frame.currentNestValues = rawNested is List<Object?>
            ? rawNested
            : <Object?>[rawNested];
        frame.nestValIdx = 0;
      }
      if (frame.nestValIdx < frame.currentNestValues!.length) {
        final nestedVal = frame.currentNestValues![frame.nestValIdx++];
        _pushNestUnfoldFrame(
          enclosingContext: frame.activeContext,
          typeScopedContext: frame.typeScopedContext,
          nestingKey: childNestKey,
          nestedValue: nestedVal,
          targetResult: frame.targetResult,
          activeProperty: frame.activeProperty,
          inputType: frame.inputType,
          frameExpansion: frame.frameExpansion,
        );
        return;
      }
      frame.currentNestValues = null;
      frame.nestKeyIdx++;
      return;
    }

    _stack.removeLast();
  }

  /// Processes one `(key, value)` entry in Step 13. Returns `true` if a child
  /// frame or context gate was pushed onto the stack.
  bool _processSingleMapEntry({
    required Map<String, Object?> element,
    required String key,
    required ActiveContext activeContext,
    required ActiveContext typeScopedContext,
    required String? activeProperty,
    required String? inputType,
    required Map<String, Object?> result,
    required Set<String> nests,
    required bool frameExpansion,
    required void Function(_PendingPropAction action, String expandedProp)
    setPending,
  }) {
    // Step 13.1: skip `@context`.
    if (key == '@context') {
      return false;
    }

    final value = element[key];

    // Step 13.2: expand `key` with `vocab: true`.
    final expandedProperty = activeContext.expandIriSync(
      key,
      vocab: true,
      maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
      onWarning: _options.onWarning,
      documentUrl: _baseUrl?.value,
    );

    // Step 13.3: drop unmapped non-IRI, non-keyword keys.
    if (expandedProperty == null ||
        (!expandedProperty.contains(':') &&
            !isJsonLdKeyword(expandedProperty))) {
      return false;
    }

    // Step 13.4: keyword handling.
    if (isJsonLdKeyword(expandedProperty)) {
      if (activeProperty == '@reverse') {
        throw _procError(
          JsonLdErrorCode.invalidReversePropertyMap,
          message: 'Keywords are not permitted inside @reverse property maps',
          offendingTerm: key,
        );
      }
      if (result.containsKey(expandedProperty) &&
          expandedProperty != '@included' &&
          expandedProperty != '@type') {
        throw _procError(
          JsonLdErrorCode.collidingKeywords,
          message: 'Multiple properties expand to keyword $expandedProperty',
          offendingTerm: key,
        );
      }

      // W3C Section 5.1 Step 13.4: drop keywords outside the 12 standard node/
      // value keywords (plus the 5 Framing keywords when `frameExpansion`).
      final isHandledKeyword =
          _kHandledExpansionKeywords.contains(expandedProperty) ||
          (frameExpansion && _kHandledFrameKeywords.contains(expandedProperty));
      if (!isHandledKeyword) {
        return false;
      }

      switch (expandedProperty) {
        case '@id':
          if (frameExpansion) {
            _expandFrameIdKeyword(
              value: value,
              key: key,
              activeContext: activeContext,
              result: result,
            );
            return false;
          }
          if (value is! String) {
            throw _procError(
              JsonLdErrorCode.invalidIdValue,
              message: '@id value must be a string',
              offendingTerm: key,
            );
          }
          final expandedId = activeContext.expandIriSync(
            value,
            documentRelative: true,
            vocab: false,
            maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
            onWarning: _options.onWarning,
            documentUrl: _baseUrl?.value,
          );
          result['@id'] = expandedId;
          return false;

        case '@type':
          if (frameExpansion) {
            _expandFrameTypeKeyword(
              value: value,
              key: key,
              typeScopedContext: typeScopedContext,
              result: result,
            );
            return false;
          }
          if (value is String) {
            final expandedType = typeScopedContext.expandIriSync(
              value,
              documentRelative: true,
              vocab: true,
              maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
              onWarning: _options.onWarning,
              documentUrl: _baseUrl?.value,
            );
            if (!result.containsKey('@type')) {
              if (expandedType != null) {
                result['@type'] = expandedType;
              }
            } else {
              final prev = result['@type'];
              final merged = <Object?>[
                if (prev is List<Object?>) ...prev else prev,
                ?expandedType,
              ];
              result['@type'] = merged;
            }
          } else if (value is List<Object?>) {
            final expandedTypes = <Object?>[];
            for (final item in value) {
              if (item is! String) {
                throw _procError(
                  JsonLdErrorCode.invalidTypeValue,
                  message: '@type array elements must be strings',
                  offendingTerm: key,
                );
              }
              final et = typeScopedContext.expandIriSync(
                item,
                documentRelative: true,
                vocab: true,
                maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
                onWarning: _options.onWarning,
                documentUrl: _baseUrl?.value,
              );
              if (et != null) {
                expandedTypes.add(et);
              }
            }
            if (result.containsKey('@type')) {
              final prev = result['@type'];
              result['@type'] = <Object?>[
                if (prev is List<Object?>) ...prev else prev,
                ...expandedTypes,
              ];
            } else {
              result['@type'] = expandedTypes;
            }
          } else {
            throw _procError(
              JsonLdErrorCode.invalidTypeValue,
              message: '@type value must be a string or array of strings',
              offendingTerm: key,
            );
          }
          return false;

        case '@graph':
          setPending(_PendingPropAction.keywordGraph, '@graph');
          _pushElement(
            activeContext: activeContext,
            activeProperty: '@graph',
            element: value,
            fromMap: false,
            pointerSegment: key,
            frameExpansion: frameExpansion,
          );
          return true;

        case '@included':
          if (value == null) {
            throw _procError(
              JsonLdErrorCode.invalidIncludedValue,
              message: '@included value must expand to node objects',
              offendingTerm: key,
            );
          }
          setPending(_PendingPropAction.keywordIncluded, '@included');
          _pushElement(
            activeContext: activeContext,
            activeProperty: '@included',
            element: value,
            fromMap: false,
            pointerSegment: key,
            frameExpansion: frameExpansion,
          );
          return true;

        case '@value':
          if (inputType == '@json') {
            result['@value'] = value;
            return false;
          }
          if (frameExpansion) {
            _expandFrameValueKeyword(value: value, key: key, result: result);
            return false;
          }
          if (value != null &&
              value is! bool &&
              value is! num &&
              value is! String) {
            throw _procError(
              JsonLdErrorCode.invalidValueObjectValue,
              message: '@value must be a scalar or null unless @type is @json',
              offendingTerm: key,
            );
          }
          result['@value'] = value;
          return false;

        case '@language':
          if (frameExpansion) {
            _expandFrameLanguageKeyword(value: value, key: key, result: result);
            return false;
          }
          if (value is! String) {
            throw _procError(
              JsonLdErrorCode.invalidLanguageTaggedString,
              message: '@language value must be a string',
              offendingTerm: key,
            );
          }
          if (LanguageTag.tryParse(value) == null) {
            _options.onWarning?.call(
              buildStructuredRefWarning(
                kind: JsonLdWarningKind.malformedLanguageTagDropped,
                prefix: 'Value @language is not a well-formed BCP 47 tag',
                rawReference: value,
              ),
            );
          }
          result['@language'] = value;
          return false;

        case '@direction':
          if (frameExpansion) {
            _expandFrameDirectionKeyword(
              value: value,
              key: key,
              result: result,
            );
            return false;
          }
          if (value is! String || BaseDirection.tryParse(value) == null) {
            throw _procError(
              JsonLdErrorCode.invalidBaseDirection,
              message: '@direction value must be "ltr" or "rtl"',
              offendingTerm: key,
            );
          }
          result['@direction'] = value;
          return false;

        case '@index':
          if (value is! String) {
            throw _procError(
              JsonLdErrorCode.invalidIndexValue,
              message: '@index value must be a string',
              offendingTerm: key,
            );
          }
          result['@index'] = value;
          return false;

        case '@list':
          if (activeProperty == null || activeProperty == '@graph') {
            return false;
          }
          setPending(_PendingPropAction.keywordList, '@list');
          _pushElement(
            activeContext: activeContext,
            activeProperty: activeProperty,
            element: value,
            fromMap: false,
            pointerSegment: key,
            frameExpansion: frameExpansion,
          );
          return true;

        case '@set':
          setPending(_PendingPropAction.keywordSet, '@set');
          _pushElement(
            activeContext: activeContext,
            activeProperty: activeProperty,
            element: value,
            fromMap: false,
            pointerSegment: key,
            frameExpansion: frameExpansion,
          );
          return true;

        case '@reverse':
          if (value is! Map<String, Object?>) {
            throw _procError(
              JsonLdErrorCode.invalidReverseValue,
              message: '@reverse value must be a JSON object',
              offendingTerm: key,
            );
          }
          setPending(_PendingPropAction.keywordReverse, '@reverse');
          _pushElement(
            activeContext: activeContext,
            activeProperty: '@reverse',
            element: value,
            fromMap: false,
            pointerSegment: key,
            frameExpansion: frameExpansion,
          );
          return true;

        case '@nest':
          nests.add(key);
          return false;

        case '@embed':
          _expandFrameEmbedKeyword(
            value: value,
            key: key,
            activeContext: activeContext,
            result: result,
          );
          return false;

        case '@explicit':
        case '@omitDefault':
        case '@requireAll':
          _expandFrameBooleanFlagKeyword(
            expandedProperty: expandedProperty,
            value: value,
            key: key,
            result: result,
          );
          return false;

        case '@default':
          if (value is String && _expandsToNullKeyword(activeContext, value)) {
            result['@default'] = <Object?>['@null'];
            return false;
          }
          if (value is List<Object?> && value.isEmpty) {
            result['@default'] = <Object?>[];
            return false;
          }
          setPending(_PendingPropAction.keywordDefault, '@default');
          _pushElement(
            activeContext: activeContext,
            activeProperty: activeProperty,
            element: value,
            fromMap: true,
            pointerSegment: key,
            frameExpansion: false,
            suppressPropertyScopedContext: true,
            isDefaultValueArray: value is List<Object?>,
          );
          return true;
      }
    }

    // Step 13.5–13.9: regular / container-mapped / `@type: @json` property.
    final termDef = activeContext.terms[key];
    final containerMapping = termDef?.containerMapping ?? const <String>{};

    // Step 13.6: `termDef.typeMapping == '@json'`.
    if (termDef != null && termDef.typeMapping == '@json') {
      _debitExpandedMap();
      final jsonValObj = <String, Object?>{'@value': value, '@type': '@json'};
      _checkJsonNoncharactersIfConfigured(jsonValObj, offendingTerm: key);
      _finishRegularPropertyExpansion(
        result: result,
        activeContext: activeContext,
        rawKey: key,
        expandedProperty: expandedProperty,
        expandedValue: jsonValObj,
      );
      return false;
    }

    // Step 13.7: `@container` includes `@language` and `value is Map`.
    if (containerMapping.contains('@language') &&
        value is Map<String, Object?>) {
      final expandedList = <Object?>[];
      var direction = activeContext.defaultBaseDirection;
      if (termDef != null && termDef.directionMapping.isSet) {
        direction = termDef.directionMapping.value;
      }
      final langKeys = value.keys.toList(growable: false);
      if (_options.ordered) {
        langKeys.sort(compareCodePoints);
      }
      for (final lang in langKeys) {
        final rawLangVal = value[lang];
        final items = rawLangVal is List<Object?>
            ? rawLangVal
            : <Object?>[rawLangVal];
        final expandedLang = activeContext.expandIriSync(
          lang,
          vocab: true,
          maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
        );
        final isNoneLang = lang == '@none' || expandedLang == '@none';

        for (final item in items) {
          if (item == null) {
            continue;
          }
          if (item is! String) {
            throw _procError(
              JsonLdErrorCode.invalidLanguageMapValue,
              message:
                  'Language map values must be strings or arrays of strings',
              offendingTerm: key,
            );
          }
          if (!isNoneLang && LanguageTag.tryParse(lang) == null) {
            _options.onWarning?.call(
              buildStructuredRefWarning(
                kind: JsonLdWarningKind.malformedLanguageTagDropped,
                prefix: 'Language map key is not a well-formed BCP 47 tag',
                rawReference: lang,
              ),
            );
          }
          _debitExpandedMap();
          final vMap = <String, Object?>{
            '@value': item,
            if (!isNoneLang) '@language': lang,
            if (direction != null) '@direction': direction.value,
          };
          expandedList.add(vMap);
        }
      }
      _finishRegularPropertyExpansion(
        result: result,
        activeContext: activeContext,
        rawKey: key,
        expandedProperty: expandedProperty,
        expandedValue: expandedList,
      );
      return false;
    }

    // Step 13.8: `@container` includes `@index`, `@type`, or `@id` and `value is Map`.
    if ((containerMapping.contains('@index') ||
            containerMapping.contains('@type') ||
            containerMapping.contains('@id')) &&
        value is Map<String, Object?>) {
      setPending(_PendingPropAction.regularProperty, expandedProperty);
      final idxKeys = value.keys.toList(growable: false);
      if (_options.ordered) {
        idxKeys.sort(compareCodePoints);
      }
      _stack.add(
        _ContainerMapExpFrame(
          activeContext: activeContext,
          propertyKey: key,
          containerMapping: containerMapping,
          indexKey: termDef?.indexMapping ?? '@index',
          sourceMap: value,
          indexKeys: idxKeys,
          frameExpansion: frameExpansion,
        ),
      );
      return true;
    }

    // Step 13.9: general recursive expansion of `value` with `activeProperty: key`.
    setPending(_PendingPropAction.regularProperty, expandedProperty);
    _pushElement(
      activeContext: activeContext,
      activeProperty: key,
      element: value,
      fromMap: false,
      pointerSegment: key,
      frameExpansion: frameExpansion,
    );
    return true;
  }

  /// Whether [raw] expands to the JSON-LD Framing `'@null'` sentinel keyword
  /// under `vocab: true` without emitting spurious keyword-form warnings.
  bool _expandsToNullKeyword(ActiveContext ctx, String raw) {
    if (raw == '@null') {
      return true;
    }
    if (hasKeywordForm(raw)) {
      return false;
    }
    return ctx.expandIriSync(
          raw,
          vocab: true,
          maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
          documentUrl: _baseUrl?.value,
        ) ==
        '@null';
  }

  /// Validates and expands a frame's `@id` constraint (`{}`, `[{}]`, `[]`, IRI
  /// `String`, or `List<String>`), rejecting blank nodes and non-IRIs with
  /// [JsonLdErrorCode.invalidFrame].
  void _expandFrameIdKeyword({
    required Object? value,
    required String key,
    required ActiveContext activeContext,
    required Map<String, Object?> result,
  }) {
    if (value is Map<String, Object?>) {
      if (value.isNotEmpty) {
        throw _procError(
          JsonLdErrorCode.invalidFrame,
          message: 'Frame @id map must be empty ({})',
          offendingTerm: key,
        );
      }
      result['@id'] = <Object?>[<String, Object?>{}];
      return;
    }
    if (value is String) {
      final expandedId = activeContext.expandIriSync(
        value,
        documentRelative: true,
        vocab: false,
        maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
        onWarning: _options.onWarning,
        documentUrl: _baseUrl?.value,
      );
      if (expandedId == null || Iri.tryParse(expandedId) == null) {
        throw _procError(
          JsonLdErrorCode.invalidFrame,
          message: 'Frame @id must expand to a valid IRI (blank nodes are not permitted)',
          offendingTerm: key,
        );
      }
      result['@id'] = <Object?>[expandedId];
      return;
    }
    if (value is List<Object?>) {
      if (value.isEmpty) {
        result['@id'] = <Object?>[];
        return;
      }
      if (value.length == 1 &&
          value[0] is Map<String, Object?> &&
          (value[0] as Map<String, Object?>).isEmpty) {
        result['@id'] = <Object?>[<String, Object?>{}];
        return;
      }
      final expandedIds = <Object?>[];
      for (final item in value) {
        if (item is! String) {
          throw _procError(
            JsonLdErrorCode.invalidFrame,
            message: 'Frame @id array must contain only IRI strings or a single empty map',
            offendingTerm: key,
          );
        }
        final expandedId = activeContext.expandIriSync(
          item,
          documentRelative: true,
          vocab: false,
          maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
          onWarning: _options.onWarning,
          documentUrl: _baseUrl?.value,
        );
        if (expandedId == null || Iri.tryParse(expandedId) == null) {
          throw _procError(
            JsonLdErrorCode.invalidFrame,
            message: 'Frame @id elements must expand to valid IRIs (blank nodes are not permitted)',
            offendingTerm: key,
          );
        }
        expandedIds.add(expandedId);
      }
      result['@id'] = expandedIds;
      return;
    }
    throw _procError(
      JsonLdErrorCode.invalidFrame,
      message: 'Invalid @id value in frame',
      offendingTerm: key,
    );
  }

  /// Validates and expands a frame's `@type` constraint (`{}`, `[{}]`, `[]`,
  /// `{'@default': ...}`, `'@json'`, IRI `String`, or `List<String>`),
  /// rejecting blank nodes, non-IRIs, and incompatible multi-alias collisions
  /// with [JsonLdErrorCode.invalidFrame].
  void _expandFrameTypeKeyword({
    required Object? value,
    required String key,
    required ActiveContext typeScopedContext,
    required Map<String, Object?> result,
  }) {
    List<Object?> expandDefaultTypeMap(Map<String, Object?> map) {
      if (map.isEmpty) {
        return <Object?>[<String, Object?>{}];
      }
      final mapKeys = map.keys.toList(growable: false);
      if (_options.ordered && mapKeys.length > 1) {
        mapKeys.sort(compareCodePoints);
      }
      var foundDefault = false;
      Object? rawDef;
      for (final k in mapKeys) {
        final ek = typeScopedContext.expandIriSync(
          k,
          vocab: true,
          maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
          onWarning: _options.onWarning,
          documentUrl: _baseUrl?.value,
        );
        if (ek == '@default') {
          if (foundDefault) {
            throw _procError(
              JsonLdErrorCode.collidingKeywords,
              message: 'Multiple properties expand to @default inside @type',
              offendingTerm: k,
            );
          }
          foundDefault = true;
          rawDef = map[k];
        }
      }
      if (!foundDefault) {
        throw _procError(
          JsonLdErrorCode.invalidFrame,
          message: 'Frame @type map must be empty ({}) or specify @default',
          offendingTerm: key,
        );
      }
      final List<Object?> rawItems;
      if (rawDef is String) {
        rawItems = <Object?>[rawDef];
      } else if (rawDef is List<Object?> && rawDef.isNotEmpty) {
        rawItems = rawDef;
      } else {
        throw _procError(
          JsonLdErrorCode.invalidFrame,
          message: 'Frame @type @default must be an IRI string or non-empty IRI array',
          offendingTerm: key,
        );
      }
      final expandedDef = <String>[];
      for (final item in rawItems) {
        if (item is! String) {
          throw _procError(
            JsonLdErrorCode.invalidFrame,
            message: 'Frame @type @default elements must be IRI strings',
            offendingTerm: key,
          );
        }
        final et = typeScopedContext.expandIriSync(
          item,
          documentRelative: true,
          vocab: true,
          maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
          onWarning: _options.onWarning,
          documentUrl: _baseUrl?.value,
        );
        if (et == null || Iri.tryParse(et) == null) {
          throw _procError(
            JsonLdErrorCode.invalidFrame,
            message: 'Frame @type @default must expand to valid IRIs (blank nodes are not permitted)',
            offendingTerm: key,
          );
        }
        expandedDef.add(et);
      }
      _debitExpandedMap();
      return <Object?>[
        <String, Object?>{'@default': expandedDef},
      ];
    }

    final List<Object?> expandedTypes;
    if (value is Map<String, Object?>) {
      expandedTypes = expandDefaultTypeMap(value);
    } else if (value is String) {
      final et = typeScopedContext.expandIriSync(
        value,
        documentRelative: true,
        vocab: true,
        maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
        onWarning: _options.onWarning,
        documentUrl: _baseUrl?.value,
      );
      if (et == null || (et != '@json' && Iri.tryParse(et) == null)) {
        throw _procError(
          JsonLdErrorCode.invalidFrame,
          message: 'Frame @type must expand to @json or a valid IRI (blank nodes are not permitted)',
          offendingTerm: key,
        );
      }
      expandedTypes = <Object?>[et];
    } else if (value is List<Object?>) {
      if (value.isEmpty) {
        expandedTypes = <Object?>[];
      } else if (value.length == 1 && value[0] is Map<String, Object?>) {
        expandedTypes = expandDefaultTypeMap(value[0] as Map<String, Object?>);
      } else {
        expandedTypes = <Object?>[];
        for (final item in value) {
          if (item is! String) {
            throw _procError(
              JsonLdErrorCode.invalidFrame,
              message: 'Frame @type array elements must be IRI strings',
              offendingTerm: key,
            );
          }
          final et = typeScopedContext.expandIriSync(
            item,
            documentRelative: true,
            vocab: true,
            maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
            onWarning: _options.onWarning,
            documentUrl: _baseUrl?.value,
          );
          final allowJson = value.length == 1 && et == '@json';
          if (et == null || (!allowJson && Iri.tryParse(et) == null)) {
            throw _procError(
              JsonLdErrorCode.invalidFrame,
              message: 'Frame @type elements must expand to valid IRIs (blank nodes are not permitted)',
              offendingTerm: key,
            );
          }
          expandedTypes.add(et);
        }
      }
    } else {
      throw _procError(
        JsonLdErrorCode.invalidFrame,
        message: 'Invalid @type value in frame',
        offendingTerm: key,
      );
    }

    if (!result.containsKey('@type')) {
      result['@type'] = expandedTypes;
      return;
    }

    final prev = result['@type'];
    final prevList = prev is List<Object?> ? prev : <Object?>[prev];
    bool isPureIriList(List<Object?> list) {
      if (list.isEmpty) {
        return false;
      }
      for (final elem in list) {
        if (elem is! String || elem == '@json') {
          return false;
        }
      }
      return true;
    }

    if (!isPureIriList(prevList) || !isPureIriList(expandedTypes)) {
      throw _procError(
        JsonLdErrorCode.invalidFrame,
        message: 'Cannot merge wildcard, match-none, @json, or @default @type constraints across multiple @type aliases',
        offendingTerm: key,
      );
    }
    result['@type'] = <Object?>[...prevList, ...expandedTypes];
  }

  /// Validates and normalizes a non-`@json` frame `@value` constraint (`{}`,
  /// `[{}]`, `[]`, scalar, `null`, or `List` of scalars).
  void _expandFrameValueKeyword({
    required Object? value,
    required String key,
    required Map<String, Object?> result,
  }) {
    if (value == null) {
      result['@value'] = null;
      return;
    }
    if (value is bool || value is num || value is String) {
      result['@value'] = <Object?>[value];
      return;
    }
    if (value is Map<String, Object?>) {
      if (value.isNotEmpty) {
        throw _procError(
          JsonLdErrorCode.invalidValueObjectValue,
          message: 'Frame @value map must be empty ({}) unless @type is @json',
          offendingTerm: key,
        );
      }
      result['@value'] = <Object?>[<String, Object?>{}];
      return;
    }
    if (value is List<Object?>) {
      if (value.isEmpty) {
        result['@value'] = <Object?>[];
        return;
      }
      if (value.length == 1 &&
          value[0] is Map<String, Object?> &&
          (value[0] as Map<String, Object?>).isEmpty) {
        result['@value'] = <Object?>[<String, Object?>{}];
        return;
      }
      for (final item in value) {
        if (item is! bool && item is! num && item is! String) {
          throw _procError(
            JsonLdErrorCode.invalidValueObjectValue,
            message: 'Frame @value array elements must be JSON scalars',
            offendingTerm: key,
          );
        }
      }
      result['@value'] = List<Object?>.of(value);
      return;
    }
    throw _procError(
      JsonLdErrorCode.invalidValueObjectValue,
      message: 'Invalid @value entry in frame',
      offendingTerm: key,
    );
  }

  /// Validates and normalizes a frame `@language` constraint (`{}`, `[{}]`,
  /// `[]`, `String`, or `List<String>`).
  void _expandFrameLanguageKeyword({
    required Object? value,
    required String key,
    required Map<String, Object?> result,
  }) {
    void checkLangWarning(String lang) {
      if (LanguageTag.tryParse(lang) == null) {
        _options.onWarning?.call(
          buildStructuredRefWarning(
            kind: JsonLdWarningKind.malformedLanguageTagDropped,
            prefix: 'Value @language is not a well-formed BCP 47 tag',
            rawReference: lang,
          ),
        );
      }
    }

    if (value is Map<String, Object?>) {
      if (value.isNotEmpty) {
        throw _procError(
          JsonLdErrorCode.invalidLanguageTaggedString,
          message: 'Frame @language map must be empty ({})',
          offendingTerm: key,
        );
      }
      result['@language'] = <Object?>[<String, Object?>{}];
      return;
    }
    if (value is String) {
      checkLangWarning(value);
      result['@language'] = <Object?>[value];
      return;
    }
    if (value is List<Object?>) {
      if (value.isEmpty) {
        result['@language'] = <Object?>[];
        return;
      }
      if (value.length == 1 &&
          value[0] is Map<String, Object?> &&
          (value[0] as Map<String, Object?>).isEmpty) {
        result['@language'] = <Object?>[<String, Object?>{}];
        return;
      }
      for (final item in value) {
        if (item is! String) {
          throw _procError(
            JsonLdErrorCode.invalidLanguageTaggedString,
            message: 'Frame @language array elements must be strings',
            offendingTerm: key,
          );
        }
        checkLangWarning(item);
      }
      result['@language'] = List<Object?>.of(value);
      return;
    }
    throw _procError(
      JsonLdErrorCode.invalidLanguageTaggedString,
      message: 'Invalid @language entry in frame',
      offendingTerm: key,
    );
  }

  /// Validates and normalizes a frame `@direction` constraint (`{}`, `[{}]`,
  /// `[]`, `'ltr'`/`'rtl'`, or `List<String>`).
  void _expandFrameDirectionKeyword({
    required Object? value,
    required String key,
    required Map<String, Object?> result,
  }) {
    if (value is Map<String, Object?>) {
      if (value.isNotEmpty) {
        throw _procError(
          JsonLdErrorCode.invalidBaseDirection,
          message: 'Frame @direction map must be empty ({})',
          offendingTerm: key,
        );
      }
      result['@direction'] = <Object?>[<String, Object?>{}];
      return;
    }
    if (value is String) {
      if (BaseDirection.tryParse(value) == null) {
        throw _procError(
          JsonLdErrorCode.invalidBaseDirection,
          message: '@direction value must be "ltr" or "rtl"',
          offendingTerm: key,
        );
      }
      result['@direction'] = <Object?>[value];
      return;
    }
    if (value is List<Object?>) {
      if (value.isEmpty) {
        result['@direction'] = <Object?>[];
        return;
      }
      if (value.length == 1 &&
          value[0] is Map<String, Object?> &&
          (value[0] as Map<String, Object?>).isEmpty) {
        result['@direction'] = <Object?>[<String, Object?>{}];
        return;
      }
      for (final item in value) {
        if (item is! String || BaseDirection.tryParse(item) == null) {
          throw _procError(
            JsonLdErrorCode.invalidBaseDirection,
            message: 'Frame @direction array elements must be "ltr" or "rtl"',
            offendingTerm: key,
          );
        }
      }
      result['@direction'] = List<Object?>.of(value);
      return;
    }
    throw _procError(
      JsonLdErrorCode.invalidBaseDirection,
      message: 'Invalid @direction entry in frame',
      offendingTerm: key,
    );
  }

  /// Validates and normalizes a frame `@embed` flag to `['@always']`,
  /// `['@once']`, or `['@never']`, rejecting invalid values (including legacy
  /// JSON-LD 1.0 `'@first'` and `'@last'`) with
  /// [JsonLdErrorCode.invalidEmbedValue] without spurious keyword warnings.
  void _expandFrameEmbedKeyword({
    required Object? value,
    required String key,
    required ActiveContext activeContext,
    required Map<String, Object?> result,
  }) {
    final Object? rawEmbed;
    if (value is List) {
      if (value.length != 1) {
        throw _procError(
          JsonLdErrorCode.invalidEmbedValue,
          message:
              '@embed must be a single boolean or @always/@once/@never keyword',
          offendingTerm: key,
        );
      }
      rawEmbed = value[0];
    } else {
      rawEmbed = value;
    }

    if (rawEmbed is bool) {
      result['@embed'] = <Object?>[rawEmbed ? '@once' : '@never'];
      return;
    }
    if (rawEmbed is String) {
      String? resolved;
      if (rawEmbed == '@always' ||
          rawEmbed == '@once' ||
          rawEmbed == '@never') {
        resolved = rawEmbed;
      } else if (!hasKeywordForm(rawEmbed)) {
        final expanded = activeContext.expandIriSync(
          rawEmbed,
          vocab: true,
          maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
          documentUrl: _baseUrl?.value,
        );
        if (expanded == '@always' ||
            expanded == '@once' ||
            expanded == '@never') {
          resolved = expanded;
        }
      }
      if (resolved != null) {
        result['@embed'] = <Object?>[resolved];
        return;
      }
    }
    throw _procError(
      JsonLdErrorCode.invalidEmbedValue,
      message: 'Invalid @embed value in frame',
      offendingTerm: key,
    );
  }

  /// Validates and normalizes a frame boolean flag (`@explicit`,
  /// `@omitDefault`, or `@requireAll`) accepting `bool` or `'true'`/`'false'`.
  void _expandFrameBooleanFlagKeyword({
    required String expandedProperty,
    required Object? value,
    required String key,
    required Map<String, Object?> result,
  }) {
    final Object? rawFlag;
    if (value is List) {
      if (value.length != 1) {
        throw _procError(
          JsonLdErrorCode.invalidFrame,
          message: '$expandedProperty must be a single boolean flag',
          offendingTerm: key,
        );
      }
      rawFlag = value[0];
    } else {
      rawFlag = value;
    }

    if (rawFlag is bool) {
      result[expandedProperty] = <Object?>[rawFlag];
      return;
    }
    if (rawFlag == 'true') {
      result[expandedProperty] = <Object?>[true];
      return;
    }
    if (rawFlag == 'false') {
      result[expandedProperty] = <Object?>[false];
      return;
    }
    throw _procError(
      JsonLdErrorCode.invalidFrame,
      message: '$expandedProperty value must be a boolean',
      offendingTerm: key,
    );
  }

  /// Expands entries of an `@index`, `@id`, or `@type` container map [frame]
  /// iteratively (W3C Section 5.1 Step 13.8), applying Step 13.8.3.2 index-term
  /// scoped contexts and annotating expanded items with `@graph`,
  /// property-valued indexes, `@index`, `@id`, or prepended `@type` values.
  void _stepContainerMapFrame(_ContainerMapExpFrame frame) {
    final containerMapping = frame.containerMapping;
    final activeContext = frame.activeContext;

    if (frame.waitingForIndexExpansion) {
      frame.waitingForIndexExpansion = false;
      final index = frame.currentIndexKey!;
      final expandedIndex = frame.currentExpandedIndex;
      final rawExpandedItems = _lastChildResult is List<Object?>
          ? _lastChildResult as List<Object?>
          : (_lastChildResult == null
                ? const <Object?>[]
                : <Object?>[_lastChildResult]);

      for (final rawItem in rawExpandedItems) {
        if (rawItem is! Map<String, Object?>) {
          continue;
        }
        var item = rawItem;

        // Step 13.8.5.1: wrap non-graph object when `@container` includes `@graph`.
        if (containerMapping.contains('@graph') && !isJsonLdGraphObject(item)) {
          _debitExpandedMap();
          item = <String, Object?>{
            '@graph': <Object?>[item],
          };
        }

        // Step 13.8.5.2: property-based `@index` (`indexKey != '@index'`).
        if (containerMapping.contains('@index') &&
            frame.indexKey != '@index' &&
            expandedIndex != '@none') {
          final reExpandedIndex = _expandValue(
            activeContext,
            frame.indexKey,
            index,
          );
          final expandedIndexKey = activeContext.expandIriSync(
            frame.indexKey,
            vocab: true,
            maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
            onWarning: _options.onWarning,
            documentUrl: _baseUrl?.value,
          );
          if (expandedIndexKey != null) {
            if (isJsonLdValueObject(item)) {
              throw _procError(
                JsonLdErrorCode.invalidValueObject,
                message: 'Property-based @index container cannot annotate a value object',
                offendingTerm: frame.propertyKey,
              );
            }
            final existing = item[expandedIndexKey];
            item[expandedIndexKey] = <Object?>[
              reExpandedIndex,
              if (existing is List<Object?>) ...existing else ?existing,
            ];
          }
        } else if (containerMapping.contains('@index') &&
            !item.containsKey('@index') &&
            expandedIndex != '@none') {
          // Step 13.8.5.3: standard `@index`.
          item['@index'] = index;
        } else if (containerMapping.contains('@id') &&
            !item.containsKey('@id') &&
            expandedIndex != '@none') {
          // Step 13.8.5.4: `@container: @id`.
          final docRelIndex = activeContext.expandIriSync(
            index,
            documentRelative: true,
            vocab: false,
            maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
            onWarning: _options.onWarning,
            documentUrl: _baseUrl?.value,
          );
          if (docRelIndex != null) {
            item['@id'] = docRelIndex;
          }
        } else if (containerMapping.contains('@type') &&
            expandedIndex != '@none' &&
            expandedIndex != null) {
          // Step 13.8.5.5: `@container: @type` prepends `expandedIndex` to `@type`.
          final existingTypes = item['@type'];
          item['@type'] = <Object?>[
            expandedIndex,
            if (existingTypes is List<Object?>)
              ...existingTypes
            else
              ?existingTypes,
          ];
        }

        frame.expandedValues.add(item);
      }
      frame.preparedMapContext = null;
    }

    if (frame.preparedMapContext != null) {
      final index = frame.currentIndexKey!;
      final mapCtx = frame.preparedMapContext!;
      final rawIdxVal = frame.sourceMap[index];
      final idxValArray = rawIdxVal is List<Object?>
          ? rawIdxVal
          : <Object?>[rawIdxVal];
      frame.waitingForIndexExpansion = true;
      _pushElement(
        activeContext: mapCtx,
        activeProperty: frame.propertyKey,
        element: idxValArray,
        fromMap: true,
        pointerSegment: index,
        frameExpansion: frame.frameExpansion,
      );
      return;
    }

    if (frame.keyIdx >= frame.indexKeys.length) {
      _stack.removeLast();
      _deliverResult(frame.expandedValues);
      return;
    }

    final index = frame.indexKeys[frame.keyIdx++];
    frame.currentIndexKey = index;

    // W3C Section 5.1 Step 13.8.3.1–3 (`#tc013`, `#tm008`): initialize
    // `mapContext` from `previousContext` whenever `@id` or `@type` is in
    // `containerMapping`, and evaluate any `@type` index-term scoped context
    // with `propagate: false` without resetting `mapContext` to `activeContext`
    // when `index` defines no scoped context.
    final mapContext =
        (containerMapping.contains('@id') || containerMapping.contains('@type'))
        ? (activeContext.previousContext ?? activeContext)
        : activeContext;

    frame.currentExpandedIndex = activeContext.expandIriSync(
      index,
      documentRelative: containerMapping.contains('@type'),
      vocab: true,
      maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
      onWarning: _options.onWarning,
      documentUrl: _baseUrl?.value,
    );

    if (containerMapping.contains('@type')) {
      final idxDef = mapContext.terms[index];
      if (idxDef != null && idxDef.hasLocalContext) {
        _delegateContext(
          activeContext: mapContext,
          localContext: idxDef.localContext,
          baseUrl: idxDef.baseUrl,
          propagate: false,
          extraPointerSegment: index,
          onComplete: (updated) {
            frame.preparedMapContext = updated;
          },
        );
        return;
      }
    }

    frame.preparedMapContext = mapContext;
  }

  /// Resumes Step 13 property expansion after a child frame pushed for
  /// `@graph`, `@included`, `@list`, `@set`, `@reverse`, or a regular property
  /// completes and writes its output to [_lastChildResult].
  void _completePendingMapProperty({
    required Map<String, Object?> result,
    required Set<String> nests,
    required ActiveContext activeContext,
    required _PendingPropAction action,
    required String rawKey,
    required String expandedProperty,
    required Object? childOutput,
  }) {
    switch (action) {
      case _PendingPropAction.none:
        return;

      case _PendingPropAction.keywordGraph:
        final List<Object?> graphArr;
        if (childOutput == null) {
          graphArr = <Object?>[];
        } else if (childOutput is List<Object?>) {
          graphArr = childOutput;
        } else {
          graphArr = <Object?>[childOutput];
        }
        result['@graph'] = graphArr;

      case _PendingPropAction.keywordIncluded:
        final List<Object?> incArr;
        if (childOutput is List<Object?>) {
          incArr = List<Object?>.of(childOutput);
        } else {
          incArr = <Object?>[childOutput];
        }
        for (final elem in incArr) {
          if (!isJsonLdNodeObject(elem)) {
            throw _procError(
              JsonLdErrorCode.invalidIncludedValue,
              message: '@included elements must be node objects',
              offendingTerm: rawKey,
            );
          }
        }
        if (result.containsKey('@included')) {
          final prev = result['@included'] as List<Object?>;
          result['@included'] = <Object?>[...prev, ...incArr];
        } else {
          result['@included'] = incArr;
        }

      case _PendingPropAction.keywordList:
        final List<Object?> listArr;
        if (childOutput == null) {
          listArr = <Object?>[];
        } else if (childOutput is List<Object?>) {
          listArr = childOutput;
        } else {
          listArr = <Object?>[childOutput];
        }
        result['@list'] = listArr;

      case _PendingPropAction.keywordSet:
        result['@set'] = childOutput;

      case _PendingPropAction.keywordDefault:
        if (childOutput != null) {
          result['@default'] = childOutput is List<Object?>
              ? childOutput
              : <Object?>[childOutput];
        }

      case _PendingPropAction.keywordReverse:
        if (childOutput is Map<String, Object?>) {
          if (childOutput.containsKey('@reverse')) {
            final doubleRev = childOutput['@reverse'];
            if (doubleRev is Map<String, Object?>) {
              for (final entry in doubleRev.entries) {
                addJsonLdValue(result, entry.key, entry.value, asArray: true);
              }
            }
          }
          var hasOther = false;
          for (final k in childOutput.keys) {
            if (k != '@reverse') {
              hasOther = true;
              break;
            }
          }
          if (hasOther) {
            final reverseMap =
                (result['@reverse'] as Map<String, Object?>?) ??
                (result['@reverse'] = <String, Object?>{});
            for (final entry in childOutput.entries) {
              if (entry.key == '@reverse') {
                continue;
              }
              final items = entry.value is List<Object?>
                  ? entry.value as List<Object?>
                  : <Object?>[entry.value];
              for (final item in items) {
                if (isJsonLdValueObject(item) || isJsonLdListObject(item)) {
                  throw _procError(
                    JsonLdErrorCode.invalidReversePropertyValue,
                    message: 'Reverse property values cannot be value or list objects',
                    offendingTerm: entry.key,
                  );
                }
                addJsonLdValue(reverseMap, entry.key, item, asArray: true);
              }
            }
          }
        }

      case _PendingPropAction.regularProperty:
        _finishRegularPropertyExpansion(
          result: result,
          activeContext: activeContext,
          rawKey: rawKey,
          expandedProperty: expandedProperty,
          expandedValue: childOutput,
        );
    }
  }

  /// Completes W3C Section 5.1 Steps 13.10–13.14 for a regular (non-keyword)
  /// property once its value has expanded into [expandedValue], applying
  /// `@list` / `@graph` container wrapping and `@reverse` routing.
  void _finishRegularPropertyExpansion({
    required Map<String, Object?> result,
    required ActiveContext activeContext,
    required String rawKey,
    required String expandedProperty,
    required Object? expandedValue,
  }) {
    // Step 13.10: ignore null expanded value.
    if (expandedValue == null) {
      return;
    }

    final termDef = activeContext.terms[rawKey];
    final containerMapping = termDef?.containerMapping ?? const <String>{};
    var working = expandedValue;

    // Step 13.11: `@container` includes `@list` -> wrap in `{'@list': [...]}`.
    if (containerMapping.contains('@list') && !isJsonLdListObject(working)) {
      _debitExpandedMap();
      final listItems = working is List<Object?> ? working : <Object?>[working];
      working = <String, Object?>{'@list': listItems};
    }

    // Step 13.12: `@container` includes `@graph` without `@id` or `@index`.
    if (containerMapping.contains('@graph') &&
        !containerMapping.contains('@id') &&
        !containerMapping.contains('@index')) {
      final evList = working is List<Object?> ? working : <Object?>[working];
      final graphObjects = <Object?>[];
      for (final ev in evList) {
        _debitExpandedMap();
        final wrapped = ev is List<Object?> ? ev : <Object?>[ev];
        graphObjects.add(<String, Object?>{'@graph': wrapped});
      }
      working = graphObjects;
    }

    // Step 13.13: `termDef.reverseProperty == true`.
    if (termDef != null && termDef.reverseProperty) {
      final reverseMap =
          (result['@reverse'] as Map<String, Object?>?) ??
          (result['@reverse'] = <String, Object?>{});
      final items = working is List<Object?> ? working : <Object?>[working];
      for (final item in items) {
        if (isJsonLdValueObject(item) || isJsonLdListObject(item)) {
          throw _procError(
            JsonLdErrorCode.invalidReversePropertyValue,
            message: 'Reverse property values cannot be value or list objects',
            offendingTerm: rawKey,
          );
        }
        addJsonLdValue(reverseMap, expandedProperty, item, asArray: true);
      }
      return;
    }

    // Step 13.14: add value to `result[expandedProperty]` as array.
    addJsonLdValue(result, expandedProperty, working, asArray: true);
  }

  /// Finalizes an expanded object [map] under W3C Section 5.1 Steps 15–19
  /// (validating value objects, normalizing node `@type` arrays, unwrapping
  /// `@set`, validating `@list`, and dropping free-floating empty/`@value`/
  /// `@list`/bare-`@id` objects).
  Object? _postProcessExpandedMap(
    Map<String, Object?> map, {
    required String? activeProperty,
    required bool frameExpansion,
  }) {
    var result = map;

    // Step 15: value object validation.
    if (result.containsKey('@value')) {
      for (final k in result.keys) {
        final isAllowed =
            k == '@value' ||
            k == '@language' ||
            k == '@direction' ||
            k == '@index' ||
            k == '@type' ||
            (frameExpansion && (k == '@default' || k == '@omitDefault'));
        if (!isAllowed) {
          throw _procError(
            JsonLdErrorCode.invalidValueObject,
            message: 'Value object contains invalid extra properties',
          );
        }
      }
      final hasIncompatibleTypeAndLangDir = frameExpansion
          ? (_isNonEmptyFrameConstraint(result['@type']) &&
                (_isNonEmptyFrameConstraint(result['@language']) ||
                    _isNonEmptyFrameConstraint(result['@direction'])))
          : (result.containsKey('@type') &&
                (result.containsKey('@language') ||
                    result.containsKey('@direction')));
      if (hasIncompatibleTypeAndLangDir) {
        throw _procError(
          JsonLdErrorCode.invalidValueObject,
          message:
              'Value object cannot combine @type with @language or @direction',
        );
      }

      final typeVal = result['@type'];
      final val = result['@value'];
      final isJsonType =
          typeVal == '@json' ||
          (frameExpansion &&
              typeVal is List &&
              typeVal.length == 1 &&
              typeVal[0] == '@json');
      if (isJsonType) {
        _checkJsonNoncharactersIfConfigured(result);
      } else if (val == null ||
          (!frameExpansion && val is List && val.isEmpty)) {
        return null;
      } else if (!frameExpansion &&
          val is! String &&
          result.containsKey('@language')) {
        throw _procError(
          JsonLdErrorCode.invalidLanguageTaggedValue,
          message: 'Only string @value entries may carry @language',
        );
      } else if (frameExpansion &&
          _isNonEmptyFrameConstraint(result['@language']) &&
          !_allNonWildcardElementsAreStrings(val)) {
        throw _procError(
          JsonLdErrorCode.invalidLanguageTaggedValue,
          message: 'Only string or wildcard @value entries may carry @language',
        );
      } else if (result.containsKey('@type')) {
        final validType = frameExpansion
            ? _isValidFrameValueObjectType(typeVal)
            : (typeVal is String && Iri.tryParse(typeVal) != null);
        if (!validType) {
          throw _procError(
            JsonLdErrorCode.invalidTypedValue,
            message: 'Value object @type must expand to a valid IRI',
          );
        }
      }
    } else if (result.containsKey('@type') && result['@type'] is! List) {
      // Step 16: coerce node `@type` to an array.
      result['@type'] = <Object?>[result['@type']];
    } else if (result.containsKey('@set') || result.containsKey('@list')) {
      // Step 17: `@set` / `@list` object validation.
      final allowListFrameExtras =
          frameExpansion && result.containsKey('@list');
      for (final k in result.keys) {
        final isAllowed =
            k == '@set' ||
            k == '@list' ||
            k == '@index' ||
            (allowListFrameExtras && (k == '@default' || k == '@omitDefault'));
        if (!isAllowed) {
          throw _procError(
            JsonLdErrorCode.invalidSetOrListObject,
            message: 'Set or list object may only contain @set/@list and optional @index',
          );
        }
      }
      if (result.containsKey('@set') && result.containsKey('@list')) {
        throw _procError(
          JsonLdErrorCode.invalidSetOrListObject,
          message: 'Object cannot contain both @set and @list',
        );
      }
      if (result.containsKey('@set')) {
        final unwrapped = result['@set'];
        if (unwrapped is! Map<String, Object?>) {
          return unwrapped;
        }
        result = unwrapped;
      }
    }

    // Step 18 (`result` with only `@language` -> return `null`).
    if (result.length == 1 && result.containsKey('@language')) {
      return null;
    }

    // Step 19: drop free-floating empty, `@value`, `@list`, or `@id`-only maps
    // when `activeProperty` is `null` or `'@graph'` (retaining `{}` and 1-key
    // `@id` node frames when `frameExpansion == true`).
    if (activeProperty == null || activeProperty == '@graph') {
      if (result.containsKey('@value') ||
          result.containsKey('@list') ||
          (!frameExpansion &&
              (result.isEmpty ||
                  (result.length == 1 && result.containsKey('@id'))))) {
        return null;
      }
    }

    if (_options.ordered) {
      return _sortExpandedMapKeys(result);
    }
    return result;
  }

  /// Executes W3C Section 5.3 Value Expansion synchronously on [scalar] under
  /// [activeProperty], handling `@type: @id`, `@type: @vocab`, `@type: @json`,
  /// typed literals, and `@language`/`@direction` inheritance.
  Map<String, Object?> _expandValue(
    ActiveContext activeContext,
    String activeProperty,
    Object scalar,
  ) {
    _debitExpandedMap();
    final termDef = activeContext.terms[activeProperty];
    final typeMapping = termDef?.typeMapping;

    // Step 1: `@type: @id` and `scalar is String`.
    if (typeMapping == '@id' && scalar is String) {
      final expanded = activeContext.expandIriSync(
        scalar,
        documentRelative: true,
        vocab: false,
        maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
        onWarning: _options.onWarning,
        documentUrl: _baseUrl?.value,
      );
      return <String, Object?>{'@id': expanded};
    }

    // Step 2: `@type: @vocab` and `scalar is String`.
    if (typeMapping == '@vocab' && scalar is String) {
      final expanded = activeContext.expandIriSync(
        scalar,
        documentRelative: true,
        vocab: true,
        maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
        onWarning: _options.onWarning,
        documentUrl: _baseUrl?.value,
      );
      return <String, Object?>{'@id': expanded};
    }

    // Step 3–4: value object with optional `@type`.
    final out = <String, Object?>{'@value': scalar};
    if (typeMapping != null &&
        typeMapping != '@id' &&
        typeMapping != '@vocab' &&
        typeMapping != '@none') {
      out['@type'] = typeMapping;
      if (typeMapping == '@json') {
        _checkJsonNoncharactersIfConfigured(out, offendingTerm: activeProperty);
      }
    } else if (scalar is String) {
      // Step 5: language & base direction inheritance / override.
      final String? lang = (termDef != null && termDef.languageMapping.isSet)
          ? termDef.languageMapping.value
          : activeContext.defaultLanguage;
      final BaseDirection? dir =
          (termDef != null && termDef.directionMapping.isSet)
          ? termDef.directionMapping.value
          : activeContext.defaultBaseDirection;
      if (lang != null) {
        out['@language'] = lang;
      }
      if (dir != null) {
        out['@direction'] = dir.value;
      }
    }

    return _options.ordered ? _sortExpandedMapKeys(out) : out;
  }

  /// Scans `valueObj['@value']` for the 66 Unicode noncharacters when
  /// `allowJsonNoncharacters` is `false`, throwing `invalidJsonLiteral` so
  /// `toRdf` (`jcsIJson`) is total over every valid `expand` output.
  void _checkJsonNoncharactersIfConfigured(
    Map<String, Object?> valueObj, {
    String? offendingTerm,
  }) {
    if (!_options.allowJsonNoncharacters &&
        containsUnicodeNoncharacter(valueObj['@value'])) {
      throw _procError(
        JsonLdErrorCode.invalidJsonLiteral,
        message:
            '@type: @json literal contains Unicode noncharacter '
            '(set allowJsonNoncharacters: true to permit non-I-JSON)',
        offendingTerm: offendingTerm,
      );
    }
  }

  /// Increments [_expandedNodeCount] and enforces `JsonLdQuotas.maxExpandedNodes`.
  void _debitExpandedMap() {
    _expandedNodeCount++;
    final maxNodes = _options.quotas.maxExpandedNodes;
    if (maxNodes != null && _expandedNodeCount > maxNodes) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxExpandedNodes,
        maxAllowed: maxNodes,
        observed: _expandedNodeCount,
        documentUrl: _baseUrl?.value,
      );
    }
  }

  /// Stores [value] in [_lastChildResult] for the waiting parent frame on
  /// [_stack].
  void _deliverResult(Object? value) {
    _lastChildResult = value;
  }

  /// Reconstructs raw unescaped JSON Pointer segments from active [_stack]
  /// frames on the cold error path (`0` hot-path allocations).
  List<String> _reconstructRawPointerSegments({String? extraSegment}) {
    final segments = <String>[];
    for (final frame in _stack) {
      if (frame is _ScalarExpFrame) {
        if (frame.pointerSegment != null) {
          segments.add(frame.pointerSegment!);
        }
      } else if (frame is _ArrayExpFrame) {
        if (frame.pointerSegment != null) {
          segments.add(frame.pointerSegment!);
        }
      } else if (frame is _MapExpFrame) {
        if (frame.pointerSegment != null) {
          segments.add(frame.pointerSegment!);
        }
        if (frame.currentKey != null) {
          segments.add(frame.currentKey!);
        }
      } else if (frame is _ContainerMapExpFrame) {
        segments.add(frame.propertyKey);
        if (frame.currentIndexKey != null) {
          segments.add(frame.currentIndexKey!);
        }
      } else if (frame is _NestUnfoldFrame) {
        segments.add(frame.nestingKey);
        if (frame.currentKey != null) {
          segments.add(frame.currentKey!);
        }
      }
    }
    if (extraSegment != null) {
      segments.add(extraSegment);
    }
    return segments;
  }

  /// Builds a scrubbed [JsonLdProcessingException] carrying the cold-path RFC
  /// 6901 `jsonPointer` reconstructed from [_stack].
  JsonLdProcessingException _procError(
    JsonLdErrorCode code, {
    String? message,
    String? offendingTerm,
    String? extraSegment,
  }) => buildProcessingExceptionFromRawPointer(
    code: code,
    message: message,
    rawPointerSegments: _reconstructRawPointerSegments(
      extraSegment: extraSegment,
    ),
    offendingTerm: offendingTerm,
    documentUrl: _baseUrl?.value,
  );
}

/// Normalizes the top-level expanded output per W3C Section 9.1 `expand()` Step
/// 8 (unwrapping a single-entry `{'@graph': ...}` map and wrapping a bare map
/// in a single-element list, or returning `[]` for `null`).
List<Map<String, Object?>> _finalizeRootOutput(Object? raw) {
  var current = raw;
  if (current is Map<String, Object?> &&
      current.length == 1 &&
      current.containsKey('@graph')) {
    current = current['@graph'];
  }
  if (current == null) {
    return const <Map<String, Object?>>[];
  }
  if (current is List) {
    return <Map<String, Object?>>[
      for (final item in current)
        if (item is Map<String, Object?>) item,
    ];
  }
  if (current is Map<String, Object?>) {
    return <Map<String, Object?>>[current];
  }
  return const <Map<String, Object?>>[];
}

/// Whether [constraint] is present and not an empty `[]` match-none array.
bool _isNonEmptyFrameConstraint(Object? constraint) =>
    constraint != null && !(constraint is List && constraint.isEmpty);

/// Whether every non-wildcard (`{}`) element in [val] is a `String`.
bool _allNonWildcardElementsAreStrings(Object? val) {
  final items = val is List ? val : <Object?>[val];
  for (final item in items) {
    if (item is Map && item.isEmpty) {
      continue;
    }
    if (item is! String) {
      return false;
    }
  }
  return true;
}

/// Whether [typeVal] is a valid non-`@json` `@type` constraint on a value
/// pattern (`[]`, `[{}]`, RFC 3987 IRI `String`, or `List` of RFC 3987 IRI
/// `String`s).
bool _isValidFrameValueObjectType(Object? typeVal) {
  if (typeVal is String) {
    return Iri.tryParse(typeVal) != null;
  }
  if (typeVal is List) {
    if (typeVal.isEmpty) {
      return true;
    }
    if (typeVal.length == 1 &&
        typeVal[0] is Map &&
        (typeVal[0] as Map).isEmpty) {
      return true;
    }
    for (final item in typeVal) {
      if (item is! String || Iri.tryParse(item) == null) {
        return false;
      }
    }
    return true;
  }
  return false;
}

/// Synchronously resolves, parses, or normalizes [input] into `(rootAst,
/// optionalRemoteMetadata)` under `options.quotas` and [byteBudget].
(Object?, ConsumedRemoteDocument?) _resolveInputSync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required SyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  bool preDebitedRootJson = false,
  LoadDocumentOptions loadOptions = const LoadDocumentOptions(),
}) {
  final quotas = options.quotas;
  return dispatchJsonLdInput<(Object?, ConsumedRemoteDocument?)>(
    input,
    onJson: (json, start, end) => (
      parseJsonStringSlice(
        json,
        start: start,
        end: end,
        preDebitedBytes: preDebitedRootJson,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: options.baseIri?.value,
      ),
      null,
    ),
    onUtf8: (bytes, start, end) => (
      parseJsonUtf8Slice(
        bytes,
        start: start,
        end: end,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: options.baseIri?.value,
      ),
      null,
    ),
    onParsed: (value) => (
      normalizeParsedJsonValue(
        value,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: options.baseIri?.value,
      ),
      null,
    ),
    onIri: (url) {
      final consumed = loadAndConsumeSync(
        documentLoader,
        url,
        options: loadOptions,
        isRemoteContext: false,
        quotas: quotas,
        byteBudget: byteBudget,
      );
      return (consumed.document, consumed);
    },
    onRemote: (remoteDoc) {
      final consumed = consumeValidatedRemoteDocument(
        remoteDoc,
        isRemoteContext: false,
        quotas: quotas,
        byteBudget: byteBudget,
      );
      return (consumed.document, consumed);
    },
  );
}

/// Asynchronously resolves, dereferences, parses, or normalizes [input] into
/// `(rootAst, optionalRemoteMetadata)` under `options.quotas` and [byteBudget].
Future<(Object?, ConsumedRemoteDocument?)> _resolveInputAsync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required AsyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  LoadDocumentOptions loadOptions = const LoadDocumentOptions(),
}) async {
  final quotas = options.quotas;
  return dispatchJsonLdInput<Future<(Object?, ConsumedRemoteDocument?)>>(
    input,
    onJson: (json, start, end) async => (
      parseJsonStringSlice(
        json,
        start: start,
        end: end,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: options.baseIri?.value,
      ),
      null,
    ),
    onUtf8: (bytes, start, end) async => (
      parseJsonUtf8Slice(
        bytes,
        start: start,
        end: end,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: options.baseIri?.value,
      ),
      null,
    ),
    onParsed: (value) async => (
      normalizeParsedJsonValue(
        value,
        maxNestingDepth: quotas.maxNestingDepth,
        maxContainers: quotas.maxExpandedNodes,
        byteBudget: byteBudget,
        documentUrl: options.baseIri?.value,
      ),
      null,
    ),
    onIri: (url) async {
      final consumed = await loadAndConsumeAsync(
        documentLoader,
        url,
        options: loadOptions,
        isRemoteContext: false,
        quotas: quotas,
        byteBudget: byteBudget,
      );
      return (consumed.document, consumed);
    },
    onRemote: (remoteDoc) async {
      final consumed = consumeValidatedRemoteDocument(
        remoteDoc,
        isRemoteContext: false,
        quotas: quotas,
        byteBudget: byteBudget,
      );
      return (consumed.document, consumed);
    },
  );
}

/// Returns a copy of [map] (and any nested `'@reverse'` map) with keys sorted
/// in Unicode scalar code-point order via [compareCodePoints].
Map<String, Object?> _sortExpandedMapKeys(Map<String, Object?> map) {
  final keys = map.keys.toList(growable: false)..sort(compareCodePoints);
  final out = <String, Object?>{};
  for (final k in keys) {
    final v = map[k];
    if (k == '@reverse' && v is Map<String, Object?>) {
      out[k] = _sortExpandedMapKeys(v);
    } else {
      out[k] = v;
    }
  }
  return out;
}

/// Base class for all heap frames stored on [ExpansionStepper._stack].
sealed class _ExpFrame {}

/// Heap frame expanding a JSON scalar (`bool`, `int`, `double`, `String`) under
/// W3C Section 5.1 Step 4 (including Step 4.2 scalar property-scoped contexts).
final class _ScalarExpFrame extends _ExpFrame {
  /// Active context updated if Step 4.2 property-scoped context applies.
  ActiveContext activeContext;

  /// Enclosing unexpanded property term, or `null` / `'@graph'` at top level.
  final String? activeProperty;

  /// Non-null primitive JSON value being expanded.
  final Object scalar;

  /// Whether [activeProperty] carries a property-scoped `@context`.
  final bool hasPropertyScopedContext;

  /// Raw property-scoped `@context` payload from [activeProperty]'s definition.
  final Object? propertyScopedContext;

  /// Defining context `baseUrl` for resolving relative refs in
  /// [propertyScopedContext].
  final Iri? propertyScopedBaseUrl;

  /// Optional JSON key or array index segment for cold-path RFC 6901 pointers.
  final String? pointerSegment;

  /// Whether W3C JSON-LD 1.1 Frame Expansion rules are active on this frame.
  final bool frameExpansion;

  /// Whether Step 4.2 ([propertyScopedContext]) has already been evaluated.
  bool appliedScopedContext = false;

  /// Creates a scalar expansion frame.
  _ScalarExpFrame({
    required this.activeContext,
    required this.activeProperty,
    required this.scalar,
    required this.hasPropertyScopedContext,
    required this.propertyScopedContext,
    required this.propertyScopedBaseUrl,
    required this.pointerSegment,
    required this.frameExpansion,
  });
}

/// Heap frame expanding a JSON array iteratively (W3C Section 5.1 Step 5).
final class _ArrayExpFrame extends _ExpFrame {
  /// Active context inherited by every element in [elements].
  final ActiveContext activeContext;

  /// Enclosing unexpanded property term, or `null`.
  final String? activeProperty;

  /// Source JSON array elements.
  final List<Object?> elements;

  /// Whether this array came from a container map entry (suppressing Step 7
  /// non-propagated context rollback on immediate map items).
  final bool fromMap;

  /// Optional JSON key or array index segment for cold-path RFC 6901 pointers.
  final String? pointerSegment;

  /// Whether W3C JSON-LD 1.1 Frame Expansion rules are active on this array.
  final bool frameExpansion;

  /// Whether immediate elements of this array should suppress duplicate
  /// property-scoped `@context` re-application (used for `@default` arrays).
  final bool suppressPropertyScopedContext;

  /// Whether this array is the immediate value of a frame `@default` entry
  /// (intercepting 1-level `'@null'` string elements directly).
  final bool isDefaultValueArray;

  /// Expanded non-null elements accumulated so far.
  final List<Object?> result = <Object?>[];

  /// Index of the next element in [elements] to push.
  int index = 0;

  /// Current element index for cold-path diagnostics, or `null`.
  int? currentPointerIndex;

  /// Whether an element was pushed at `index - 1` and its result in
  /// `ExpansionStepper._lastChildResult` awaits collection.
  bool waitingForItem = false;

  /// Creates an array expansion frame.
  _ArrayExpFrame({
    required this.activeContext,
    required this.activeProperty,
    required this.elements,
    required this.fromMap,
    required this.pointerSegment,
    required this.frameExpansion,
    this.suppressPropertyScopedContext = false,
    this.isDefaultValueArray = false,
  });
}

/// High-level execution stages of [_MapExpFrame] (W3C Section 5.1 Steps 6–19).
enum _MapPhase {
  /// Step 7 `previousContext` rollback, Step 8 property-scoped context, Step 9
  /// inline `@context`, Step 11 `@type`-scoped contexts, and Step 12 `inputType`.
  initAndContextGates,

  /// Step 13 key-by-key expansion loop.
  propertiesLoop,

  /// Step 14 `@nest` unfolding loop.
  nestsLoop,

  /// Steps 15–19 value/list/set validation and free-floating node filtering.
  postProcess,
}

/// Continuation tag recording how [_MapExpFrame] or [_NestUnfoldFrame] should
/// incorporate `ExpansionStepper._lastChildResult` when a child frame finishes.
enum _PendingPropAction {
  /// No child expansion is currently pending.
  none,

  /// Awaiting expansion of an `'@graph'` entry value.
  keywordGraph,

  /// Awaiting expansion of an `'@included'` entry value.
  keywordIncluded,

  /// Awaiting expansion of an `'@list'` entry value.
  keywordList,

  /// Awaiting expansion of an `'@set'` entry value.
  keywordSet,

  /// Awaiting expansion of a frame `'@default'` entry value.
  keywordDefault,

  /// Awaiting expansion of an `'@reverse'` map value.
  keywordReverse,

  /// Awaiting expansion of a regular or container-mapped property value.
  regularProperty,
}

/// Heap frame expanding a JSON object across W3C Section 5.1 Steps 6–19.
final class _MapExpFrame extends _ExpFrame {
  /// Working [ActiveContext] updated across Steps 7–11.
  ActiveContext activeContext;

  /// Snapshot of [activeContext] captured at Step 10 before `@type`-scoped
  /// contexts run, used to expand `@type` values in Step 13.4.4 (`#tc008`).
  late ActiveContext typeScopedContext;

  /// Enclosing unexpanded property term, or `null`.
  final String? activeProperty;

  /// Source JSON object being expanded.
  final Map<String, Object?> element;

  /// Whether [element] is an entry value from an `@id`/`@type`/`@index`
  /// container map (suppressing Step 7 `previousContext` rollback).
  final bool fromMap;

  /// Whether [activeProperty] carries a property-scoped `@context` captured at
  /// Step 3 prior to Step 7 rollback.
  final bool hasPropertyScopedContext;

  /// Raw property-scoped `@context` payload captured at Step 3.
  final Object? propertyScopedContext;

  /// Defining context `baseUrl` for [propertyScopedContext] captured at Step 3.
  final Iri? propertyScopedBaseUrl;

  /// Optional JSON key or array index segment for cold-path RFC 6901 pointers.
  final String? pointerSegment;

  /// Whether W3C JSON-LD 1.1 Frame Expansion rules are active on this map.
  final bool frameExpansion;

  /// Current major execution phase of this object frame.
  _MapPhase phase = _MapPhase.initAndContextGates;

  /// Whether Step 7 non-propagated context rollback has run.
  bool checkedStep7 = false;

  /// Whether Step 8 property-scoped context has run.
  bool appliedStep8 = false;

  /// Whether Step 9 inline `element['@context']` has run.
  bool appliedStep9 = false;

  /// Whether Steps 10–11 `@type`-scoped definitions have been gathered.
  bool preparedTypeScopes = false;

  /// Ordered `@type` [TermDefinition]s carrying scoped contexts for Step 11.
  final List<TermDefinition> pendingTypeScopedDefs = <TermDefinition>[];

  /// Next index in [pendingTypeScopedDefs] to evaluate in Step 11.
  int typeScopeIdx = 0;

  /// Expanded last `@type` value computed at Step 12 (`'@json'` enables raw
  /// JSON `@value` bypass in Step 13.4.7).
  String? inputType;

  /// Keys of [element] ordered for Step 13 iteration.
  List<String> keysToProcess = const <String>[];

  /// Next index in [keysToProcess] to inspect.
  int keyIdx = 0;

  /// Active raw property key currently being expanded (used in error pointers).
  String? currentKey;

  /// Expanded IRI or keyword corresponding to [currentKey].
  String? currentExpandedProp;

  /// Pending continuation action awaiting `ExpansionStepper._lastChildResult`.
  _PendingPropAction pendingAction = _PendingPropAction.none;

  /// Accumulating expanded output map.
  final Map<String, Object?> result = <String, Object?>{};

  /// Raw keys expanding to `@nest` discovered during Step 13.
  final Set<String> nests = <String>{};

  /// Ordered `@nest` keys prepared for Step 14 iteration.
  List<String> sortedNestKeys = const <String>[];

  /// Current key index in [sortedNestKeys].
  int nestKeyIdx = 0;

  /// Array-wrapped values for `element[sortedNestKeys[nestKeyIdx]]`.
  List<Object?>? currentNestValues;

  /// Next value index in [currentNestValues].
  int nestValIdx = 0;

  /// Creates a JSON object expansion frame.
  _MapExpFrame({
    required this.activeContext,
    required this.activeProperty,
    required this.element,
    required this.fromMap,
    required this.hasPropertyScopedContext,
    required this.propertyScopedContext,
    required this.propertyScopedBaseUrl,
    required this.pointerSegment,
    required this.frameExpansion,
  });
}

/// Heap frame expanding an `@index`, `@id`, or `@type` container map (W3C
/// Section 5.1 Step 13.8).
final class _ContainerMapExpFrame extends _ExpFrame {
  /// Enclosing map's [ActiveContext].
  final ActiveContext activeContext;

  /// Unexpanded container property term on the enclosing object.
  final String propertyKey;

  /// `@container` keyword set from [propertyKey]'s term definition.
  final Set<String> containerMapping;

  /// Unexpanded property-valued `@index` term, or `'@index'`.
  final String indexKey;

  /// Container map (`{indexKey: indexValue, ...}`) being expanded.
  final Map<String, Object?> sourceMap;

  /// Keys of [sourceMap] ordered for iteration.
  final List<String> indexKeys;

  /// Whether W3C JSON-LD 1.1 Frame Expansion rules are active on this map.
  final bool frameExpansion;

  /// Next index in [indexKeys] to expand.
  int keyIdx = 0;

  /// Current map key (`index`) being expanded.
  String? currentIndexKey;

  /// Expanded IRI or keyword for [currentIndexKey].
  String? currentExpandedIndex;

  /// Entry-specific [ActiveContext] after Step 13.8.3.2 (`@container: @type`
  /// index-term scoped context) completes.
  ActiveContext? preparedMapContext;

  /// Whether a child `_ArrayExpFrame` is currently expanding
  /// `sourceMap[currentIndexKey]`.
  bool waitingForIndexExpansion = false;

  /// Annotated expanded items accumulated across all entries of [sourceMap].
  final List<Object?> expandedValues = <Object?>[];

  /// Creates a container-map expansion frame.
  _ContainerMapExpFrame({
    required this.activeContext,
    required this.propertyKey,
    required this.containerMapping,
    required this.indexKey,
    required this.sourceMap,
    required this.indexKeys,
    required this.frameExpansion,
  });
}

/// Heap frame unfolding a single `@nest` object into its enclosing node's
/// [targetResult] map (W3C Section 5.1 Step 14.2).
///
/// Holds its own [activeContext] copy so Step 14.2.2 property-scoped contexts
/// on [nestingKey] apply to nested properties without leaking back to the
/// enclosing [_MapExpFrame] or sibling `@nest` objects (`#tc037`).
final class _NestUnfoldFrame extends _ExpFrame {
  /// Isolated [ActiveContext] for this nested object (updated by Step 14.2.2).
  ActiveContext activeContext;

  /// `@type`-scoped context inherited from the enclosing object (or updated by
  /// Step 14.2.2).
  ActiveContext typeScopedContext;

  /// Raw key on the enclosing map that expanded to `@nest`.
  final String nestingKey;

  /// Nested JSON object whose properties unfold into [targetResult].
  final Map<String, Object?> nestedMap;

  /// Shared `result` map owned by the enclosing [_MapExpFrame].
  final Map<String, Object?> targetResult;

  /// Enclosing `activeProperty` inherited from the parent [_MapExpFrame].
  final String? activeProperty;

  /// Enclosing `inputType` inherited from the parent [_MapExpFrame].
  final String? inputType;

  /// Whether [nestingKey]'s term definition carries a property-scoped `@context`.
  final bool hasPropertyScopedContext;

  /// Raw property-scoped `@context` on [nestingKey], if any.
  final Object? propertyScopedContext;

  /// Defining context `baseUrl` for [propertyScopedContext].
  final Iri? propertyScopedBaseUrl;

  /// Whether W3C JSON-LD 1.1 Frame Expansion rules are active on this frame.
  final bool frameExpansion;

  /// Whether Step 14.2.2 ([propertyScopedContext]) has already run.
  bool appliedScopedContext = false;

  /// Whether `@value`-key validation and [keysToProcess] setup have completed.
  bool initialized = false;

  /// Ordered keys of [nestedMap] for Step 13 unfolding.
  List<String> keysToProcess = const <String>[];

  /// Next index in [keysToProcess].
  int keyIdx = 0;

  /// Active raw key inside [nestedMap] for cold-path diagnostics.
  String? currentKey;

  /// Expanded IRI or keyword for [currentKey].
  String? currentExpandedProp;

  /// Pending continuation action awaiting `ExpansionStepper._lastChildResult`.
  _PendingPropAction pendingAction = _PendingPropAction.none;

  /// Nested `@nest` keys discovered inside [nestedMap] for recursive unfolding.
  final Set<String> nests = <String>{};

  /// Whether [sortedNestKeys] has been initialized from [nests].
  bool sortedNestsPrepared = false;

  /// Ordered nested `@nest` keys inside [nestedMap].
  List<String> sortedNestKeys = const <String>[];

  /// Current index in [sortedNestKeys].
  int nestKeyIdx = 0;

  /// Array-wrapped nested objects for `nestedMap[sortedNestKeys[nestKeyIdx]]`.
  List<Object?>? currentNestValues;

  /// Next value index in [currentNestValues].
  int nestValIdx = 0;

  /// Creates an isolated `@nest` unfolding frame.
  _NestUnfoldFrame({
    required this.activeContext,
    required this.typeScopedContext,
    required this.nestingKey,
    required this.nestedMap,
    required this.targetResult,
    required this.activeProperty,
    required this.inputType,
    required this.hasPropertyScopedContext,
    required this.propertyScopedContext,
    required this.propertyScopedBaseUrl,
    required this.frameExpansion,
  });
}
