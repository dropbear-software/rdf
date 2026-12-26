/// Expansion-free, resumable `O(1)`-stack W3C JSON-LD 1.1 Compaction engine
/// (W3C JSON-LD 1.1 Processing Algorithms and API Sections 6.1, 6.2, 6.3, and
/// Section 9.1 `compact()` Steps 6–9.3).
///
/// Kept independent of `ExpansionStepper`, `NodeMapGenerator`, `toRdf`, and
/// `package:rfc8785` so `compactFromRdf` / `compactFromRdfAsync` web bundles
/// dead-code-eliminate Expansion, Flattening, and RDF deserialization.
///
/// ### Context Delegation & Heap-Frame Architecture
///
/// [CompactionStepper] maintains an explicit heap stack (`_stack`) of
/// [_ArrayCompactFrame] and [_MapCompactFrame] frames and delegates dynamic
/// property-scoped (Section 6.1 Step 6) and `@type`-scoped (Section 6.1 Step
/// 11.1) context evaluations to a child [ContextProcessingStepper]. Child
/// compaction results return through `_lastChildResult`, distinguishing an
/// omitted child item ([_kOmittedCompactedItem]) from a valid compacted JSON
/// `null` literal (`@type: @json` with `@value: null`, `#tjs11`).
library;

import 'package:iri/iri.dart';

import '../collation/code_point_order.dart';
import '../context/active_context.dart';
import '../context/context_stepper.dart';
import '../exception.dart';
import '../input.dart';
import '../iri/lax_iri_resolver.dart';
import '../json/json_parser.dart';
import '../json/value_normalizer.dart';
import '../loader/document_loader.dart';
import 'compact_options.dart';
import 'inverse_context.dart';

/// Private sentinel distinguishing an omitted child outcome (`null` input item)
/// from a legitimate compacted JSON `null` (`@type: @json` `#tjs11`).
const Object _kOmittedCompactedItem = Object();

/// All `17` W3C JSON-LD 1.1 `@container` lookup keys used when selecting a term
/// for a `@preserve`-wrapped `'@null'` or fallback empty `{}` default.
const List<String> _kAllJsonLd11ContainerKeys = <String>[
  '@set',
  '@list',
  '@language',
  '@language@set',
  '@index',
  '@index@set',
  '@id',
  '@id@set',
  '@type',
  '@set@type',
  '@graph',
  '@graph@set',
  '@graph@id',
  '@graph@id@set',
  '@graph@index',
  '@graph@index@set',
  '@none',
];

/// Raw W3C Section 6.1 compaction output paired with the compacted `@graph`
/// keyword or alias from the root active context.
typedef RawCompactionOutcome = ({
  Object? rawCompacted,
  String compactedGraphKey,
});

/// Evaluates [unwrappedContext] against [contextBaseUrl], restores
/// [documentBaseIri] across the active context and any non-propagated
/// `previousContext` chain, and runs W3C Section 6.1 Compaction synchronously
/// (`0` `Future` allocations).
RawCompactionOutcome runRawCompactionSync({
  required Object? expandedInput,
  required Object? unwrappedContext,
  required Iri? contextBaseUrl,
  required Iri? documentBaseIri,
  required JsonLdCompactOptions options,
  required SyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
  Set<Object>? opaqueJsonContainers,
}) {
  final quotas = options.quotas;
  final evaluatedContext = ContextProcessingStepper.runSync(
    activeContext: ActiveContext.initial(
      baseIri: options.baseIri,
      originalBaseIri: contextBaseUrl,
    ),
    localContext: unwrappedContext,
    baseUrl: contextBaseUrl ?? options.baseIri,
    documentLoader: documentLoader,
    quotas: quotas,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
    onWarning: options.onWarning,
  );

  final rootActiveContext = evaluatedContext.restoreDocumentBase(
    documentBaseIri: documentBaseIri,
    optionsBaseIri: options.baseIri,
  );

  final stepper = CompactionStepper(
    initialContext: rootActiveContext,
    rootElement: expandedInput,
    baseUrl: documentBaseIri ?? options.baseIri ?? contextBaseUrl,
    options: options,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
    opaqueJsonContainers: opaqueJsonContainers,
  );

  while (true) {
    final stepRes = stepper.step();
    if (stepRes is CompactionStepDone) {
      final rawCompacted = identical(stepRes.compacted, _kOmittedCompactedItem)
          ? null
          : stepRes.compacted;
      return (
        rawCompacted: rawCompacted,
        compactedGraphKey: stepper.compactKeyword(rootActiveContext, '@graph'),
      );
    }
    final load = (stepRes as CompactionStepYieldLoad).request;
    final ConsumedRemoteDocument consumed;
    try {
      consumed = loadAndConsumeSync(
        documentLoader,
        load.url,
        options: load.options,
        isRemoteContext: true,
        quotas: quotas,
        byteBudget: byteBudget,
        contextChain: load.contextChain,
      );
    } on JsonLdProcessingException catch (e) {
      stepper.resumeContextWithError(e);
      continue;
    }
    stepper.resumeContextWithDocument(consumed.document, consumed.documentUrl);
  }
}

/// Evaluates [unwrappedContext] against [contextBaseUrl], restores
/// [documentBaseIri] across the active context and any non-propagated
/// `previousContext` chain, and runs W3C Section 6.1 Compaction asynchronously.
Future<RawCompactionOutcome> runRawCompactionAsync({
  required Object? expandedInput,
  required Object? unwrappedContext,
  required Iri? contextBaseUrl,
  required Iri? documentBaseIri,
  required JsonLdCompactOptions options,
  required AsyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
  Set<Object>? opaqueJsonContainers,
}) async {
  final quotas = options.quotas;
  final evaluatedContext = await ContextProcessingStepper.runAsync(
    activeContext: ActiveContext.initial(
      baseIri: options.baseIri,
      originalBaseIri: contextBaseUrl,
    ),
    localContext: unwrappedContext,
    baseUrl: contextBaseUrl ?? options.baseIri,
    documentLoader: documentLoader,
    quotas: quotas,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
    onWarning: options.onWarning,
  );

  final rootActiveContext = evaluatedContext.restoreDocumentBase(
    documentBaseIri: documentBaseIri,
    optionsBaseIri: options.baseIri,
  );

  final stepper = CompactionStepper(
    initialContext: rootActiveContext,
    rootElement: expandedInput,
    baseUrl: documentBaseIri ?? options.baseIri ?? contextBaseUrl,
    options: options,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
    opaqueJsonContainers: opaqueJsonContainers,
  );

  while (true) {
    final stepRes = stepper.step();
    if (stepRes is CompactionStepDone) {
      final rawCompacted = identical(stepRes.compacted, _kOmittedCompactedItem)
          ? null
          : stepRes.compacted;
      return (
        rawCompacted: rawCompacted,
        compactedGraphKey: stepper.compactKeyword(rootActiveContext, '@graph'),
      );
    }
    final load = (stepRes as CompactionStepYieldLoad).request;
    final ConsumedRemoteDocument consumed;
    try {
      consumed = await loadAndConsumeAsync(
        documentLoader,
        load.url,
        options: load.options,
        isRemoteContext: true,
        quotas: quotas,
        byteBudget: byteBudget,
        contextChain: load.contextChain,
      );
    } on JsonLdProcessingException catch (e) {
      stepper.resumeContextWithError(e);
      continue;
    }
    stepper.resumeContextWithDocument(consumed.document, consumed.documentUrl);
  }
}

/// Compacts an already-expanded JSON-LD node list synchronously (`0` `Future`
/// allocations) against [context] per W3C Section 9.1 `compact()` Steps 6–9.3.
Map<String, Object?> compactExpandedSync({
  required List<Map<String, Object?>> expandedInput,
  required JsonLdContextInput context,
  required JsonLdCompactOptions options,
  required SyncDocumentLoader documentLoader,
  required Iri? remoteDocumentUrl,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
}) {
  final quotas = options.quotas;
  final contextBase = remoteDocumentUrl ?? options.baseIri;
  final unwrappedContext = extractContextInput(
    context,
    quotas: quotas,
    byteBudget: byteBudget,
    baseIri: contextBase,
  );

  final outcome = runRawCompactionSync(
    expandedInput: expandedInput,
    unwrappedContext: unwrappedContext,
    contextBaseUrl: remoteDocumentUrl,
    documentBaseIri: remoteDocumentUrl,
    options: options,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
  );

  return _assembleRootCompactedMap(
    rawCompacted: outcome.rawCompacted,
    compactedGraphKey: outcome.compactedGraphKey,
    unwrappedContext: unwrappedContext,
    ordered: options.ordered,
  );
}

/// Compacts an already-expanded JSON-LD node list asynchronously against
/// [context] per W3C Section 9.1 `compact()` Steps 6–9.3.
Future<Map<String, Object?>> compactExpandedAsync({
  required List<Map<String, Object?>> expandedInput,
  required JsonLdContextInput context,
  required JsonLdCompactOptions options,
  required AsyncDocumentLoader documentLoader,
  required Iri? remoteDocumentUrl,
  required InputByteBudget byteBudget,
  required SessionContextCache sessionCache,
  required ContextEvaluationBudget evaluationBudget,
}) async {
  final quotas = options.quotas;
  final contextBase = remoteDocumentUrl ?? options.baseIri;
  final unwrappedContext = extractContextInput(
    context,
    quotas: quotas,
    byteBudget: byteBudget,
    baseIri: contextBase,
  );

  final outcome = await runRawCompactionAsync(
    expandedInput: expandedInput,
    unwrappedContext: unwrappedContext,
    contextBaseUrl: remoteDocumentUrl,
    documentBaseIri: remoteDocumentUrl,
    options: options,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    sessionCache: sessionCache,
    evaluationBudget: evaluationBudget,
  );

  return _assembleRootCompactedMap(
    rawCompacted: outcome.rawCompacted,
    compactedGraphKey: outcome.compactedGraphKey,
    unwrappedContext: unwrappedContext,
    ordered: options.ordered,
  );
}

/// Outcome returned by a single synchronous `CompactionStepper.step()` slice.
sealed class CompactionStepResult {
  const CompactionStepResult();
}

/// Terminal outcome carrying the raw compacted value (prior to Section 9.1
/// Step 9.1–9.3 root `@graph` and `@context` wrapping).
final class CompactionStepDone extends CompactionStepResult {
  /// Raw compacted output (`Map<String, Object?>`, `List<Object?>`, scalar,
  /// `null`, or omitted sentinel).
  final Object? compacted;

  /// Creates a terminal compaction outcome.
  const CompactionStepDone(this.compacted);
}

/// Suspension request forwarded from an active [ContextProcessingStepper] gate
/// during property-scoped or `@type`-scoped context evaluation.
final class CompactionStepYieldLoad extends CompactionStepResult {
  /// Underlying remote-context load request.
  final ContextStepYieldLoad request;

  /// Creates a compaction context-load suspension outcome.
  const CompactionStepYieldLoad(this.request);
}

/// Resumable `O(1)`-native-call-stack state machine executing W3C JSON-LD 1.1
/// Compaction (Section 6.1), IRI Compaction (Section 6.2), and Value Compaction
/// (Section 6.3).
final class CompactionStepper {
  /// Document base URL used for diagnostic redaction.
  final Iri? _baseUrl;

  /// Active compaction options (`compactArrays`, `compactToRelative`,
  /// `ordered`, `quotas`, `onWarning`).
  final JsonLdCompactOptions _options;

  /// Per-call remote context cache shared across all delegated context gates.
  final SessionContextCache _sessionCache;

  /// Per-call context evaluation credit budget shared across context gates and
  /// [InverseContextCache] misses.
  final ContextEvaluationBudget _evalBudget;

  /// Reference-identity `ActiveContext.terms` inverse-context memoization table.
  final InverseContextCache _inverseCache;

  /// Optional identity set recording detached `@type: @json` root `Map`/`List`
  /// containers so post-compaction `@preserve`/`@null` cleanup skips JSON
  /// literals completely.
  final Set<Object>? _opaqueJsonContainers;

  /// Explicit heap-allocated compaction frame stack (`O(1)` native stack).
  final List<_CompactFrame> _stack = <_CompactFrame>[];

  /// Currently running or suspended child [ContextProcessingStepper] at Section
  /// 6.1 Step 6 or Step 11.1, or `null`.
  ContextProcessingStepper? _activeContextStepper;

  /// Continuation receiving the updated [ActiveContext] when
  /// [_activeContextStepper] completes.
  void Function(ActiveContext)? _onContextComplete;

  /// Single-slot return register holding the output of the most recently
  /// completed child frame or scalar compaction.
  Object? _lastChildResult = _kOmittedCompactedItem;

  /// Effective post-Step-6 / post-Step-11 [ActiveContext] of the most recently
  /// completed [_MapCompactFrame] child, or `null` when the last child was not
  /// a map frame.
  ActiveContext? _lastChildEffectiveContext;

  /// Creates an `O(1)`-stack compaction state machine over [rootElement].
  CompactionStepper({
    required ActiveContext initialContext,
    required Object? rootElement,
    required this._baseUrl,
    required this._options,
    required this._sessionCache,
    required ContextEvaluationBudget evaluationBudget,
    InverseContextCache? inverseContextCache,
    this._opaqueJsonContainers,
  }) : _evalBudget = evaluationBudget,
       _inverseCache =
           inverseContextCache ?? InverseContextCache(evaluationBudget) {
    _pushElement(
      activeContext: initialContext,
      activeProperty: null,
      element: rootElement,
      pointerSegments: const <String>[],
    );
  }

  /// Exposes the per-invocation [InverseContextCache] for unit-test telemetry.
  InverseContextCache get inverseContextCache => _inverseCache;

  /// Document URL string for quota and processing exception redaction.
  String? get _documentUrl => _baseUrl?.value;

  /// Compacts a root keyword (such as `'@graph'`) against [activeContext].
  String compactKeyword(ActiveContext activeContext, String keyword) =>
      _compactIri(activeContext, keyword, vocab: true)!;

  /// Forwards a fetched remote context document to the currently suspended
  /// [ContextProcessingStepper].
  void resumeContextWithDocument(Object? parsedDoc, Iri redirectedDocumentUrl) {
    final sub = _activeContextStepper;
    if (sub == null) {
      throw StateError('CompactionStepper is not awaiting a remote context');
    }
    sub.resumeWithDocument(parsedDoc, redirectedDocumentUrl);
  }

  /// Forwards a remote-context load error to the currently suspended
  /// [ContextProcessingStepper].
  void resumeContextWithError(JsonLdProcessingException error) {
    final sub = _activeContextStepper;
    if (sub == null) {
      throw StateError('CompactionStepper is not awaiting a remote context');
    }
    sub.resumeWithError(error);
  }

  /// Advances compaction until completion ([CompactionStepDone]) or an uncached
  /// remote-context suspension ([CompactionStepYieldLoad]).
  CompactionStepResult step() {
    while (true) {
      if (_activeContextStepper != null) {
        final ctxRes = _activeContextStepper!.step();
        if (ctxRes is ContextStepYieldLoad) {
          return CompactionStepYieldLoad(ctxRes);
        }
        final completedCtx = (ctxRes as ContextStepDone).activeContext;
        final callback = _onContextComplete!;
        _activeContextStepper = null;
        _onContextComplete = null;
        callback(completedCtx);
        continue;
      }

      if (_stack.isEmpty) {
        return CompactionStepDone(_lastChildResult);
      }

      final top = _stack.last;
      if (top is _ArrayCompactFrame) {
        _stepArrayFrame(top);
      } else if (top is _MapCompactFrame) {
        _stepMapFrame(top);
      }
    }
  }

  /// Pushes a heap frame for [element] or immediately delivers a scalar /
  /// omitted result to [_lastChildResult] (W3C Section 6.1 Step 2).
  void _pushElement({
    required ActiveContext activeContext,
    required String? activeProperty,
    required Object? element,
    required List<String> pointerSegments,
  }) {
    _lastChildEffectiveContext = null;
    if (element == null) {
      _lastChildResult = _kOmittedCompactedItem;
      return;
    }
    if (element is List) {
      _stack.add(
        _ArrayCompactFrame(
          activeContext: activeContext,
          activeProperty: activeProperty,
          elements: element,
          pointerSegments: pointerSegments,
        ),
      );
      return;
    }
    if (element is Map<String, Object?>) {
      // Capture `activeProperty`'s term definition from the incoming pre-Step-5
      // `activeContext` before Step 5 `previousContext` rollback runs
      // (`#tc013`, `#tc019`).
      final propDef = activeProperty != null
          ? activeContext.terms[activeProperty]
          : null;
      _stack.add(
        _MapCompactFrame(
          activeContext: activeContext,
          activeProperty: activeProperty,
          element: element,
          hasPropertyScopedContext: propDef?.hasLocalContext ?? false,
          propertyScopedContext: propDef?.localContext,
          propertyScopedBaseUrl: propDef?.baseUrl,
          pointerSegments: pointerSegments,
        ),
      );
      return;
    }
    // W3C §6.1 Step 2: scalars (`bool`, `num`, `String`) are already compact.
    _lastChildResult = element;
  }

  /// Steps an [_ArrayCompactFrame] iteratively (W3C Section 6.1 Step 3).
  void _stepArrayFrame(_ArrayCompactFrame frame) {
    if (frame.waitingForItem) {
      frame.waitingForItem = false;
      frame.currentIndexSegment = null;
      if (!identical(_lastChildResult, _kOmittedCompactedItem)) {
        frame.result.add(_lastChildResult);
      }
    }

    while (frame.index < frame.elements.length) {
      final itemIndex = frame.index++;
      final item = frame.elements[itemIndex];
      final stackDepthBefore = _stack.length;
      final idxSeg = '$itemIndex';
      frame.currentIndexSegment = idxSeg;
      _pushElement(
        activeContext: frame.activeContext,
        activeProperty: frame.activeProperty,
        element: item,
        pointerSegments: <String>[idxSeg],
      );
      if (_stack.length > stackDepthBefore) {
        frame.waitingForItem = true;
        return;
      }
      frame.currentIndexSegment = null;
      if (!identical(_lastChildResult, _kOmittedCompactedItem)) {
        frame.result.add(_lastChildResult);
      }
    }

    _stack.removeLast();
    final result = frame.result;
    final activeProperty = frame.activeProperty;
    final containerMapping =
        (activeProperty != null
            ? frame.activeContext.terms[activeProperty]?.containerMapping
            : null) ??
        const <String>{};

    // W3C §6.1 Steps 3.3–3.4: collapse single-element arrays when permitted.
    if (result.length == 1 &&
        _options.compactArrays &&
        activeProperty != '@graph' &&
        activeProperty != '@set' &&
        !containerMapping.contains('@list') &&
        !containerMapping.contains('@set')) {
      _lastChildResult = result.single;
    } else {
      _lastChildResult = result;
    }
  }

  /// Steps a [_MapCompactFrame] across W3C Section 6.1 Steps 5–13.
  void _stepMapFrame(_MapCompactFrame frame) {
    switch (frame.phase) {
      case _MapCompactPhase.contextAndShortCircuits:
        _stepMapInitPhase(frame);
      case _MapCompactPhase.propertiesLoop:
        _stepMapPropertiesPhase(frame);
    }
  }

  /// Executes W3C Section 6.1 Step 5 (`previousContext` rollback), Step 6
  /// (pre-captured property-scoped context), Step 7 (Value Compaction and
  /// `@type: @json`), Step 8 (`@container: @list`), post-Step-6
  /// `typeScopedContext` snapshotting, and Step 11 (`@type`-scoped contexts).
  void _stepMapInitPhase(_MapCompactFrame frame) {
    final element = frame.element;

    // Short-circuit Steps 5–11 on retained `{'@preserve': ...}` wrappers so
    // their payload compacts directly under the enclosing `activeContext` and
    // `activeProperty` into `{'@preserve': compactedValue}`.
    if (element.containsKey('@preserve')) {
      frame.keysToProcess = element.keys.toList(growable: false);
      frame.phase = _MapCompactPhase.propertiesLoop;
      return;
    }

    // 1. W3C §6.1 Step 5: rollback non-propagated `previousContext` on node
    // maps (lacking `@value` and not consisting solely of `{'@id': ...}`).
    if (!frame.appliedStep5) {
      frame.appliedStep5 = true;
      if (frame.activeContext.previousContext != null &&
          !element.containsKey('@value') &&
          !(element.length == 1 && element.containsKey('@id'))) {
        frame.activeContext = frame.activeContext.previousContext!;
      }
    }

    // 2. W3C §6.1 Step 6: evaluate pre-Step-5 captured property-scoped
    // `@context` onto the post-Step-5 `activeContext` (`overrideProtected: true`,
    // `propagate: true` unless overridden inside `localContext`, `#tc013`,
    // `#tc019`, `#tc027`).
    if (!frame.appliedStep6) {
      frame.appliedStep6 = true;
      if (frame.hasPropertyScopedContext) {
        _delegateContext(
          activeContext: frame.activeContext,
          localContext: frame.propertyScopedContext,
          baseUrl: frame.propertyScopedBaseUrl,
          overrideProtected: true,
          propagate: true,
          onComplete: (updated) {
            frame.activeContext = updated;
          },
        );
        return;
      }
    }

    // 3. W3C §6.1 Step 7 & Step 8: Value Compaction (`@value` / `@id`),
    // `@type: @json` opaque literal unwrapping, and `@container: @list`.
    if (!frame.checkedStep7And8) {
      frame.checkedStep7And8 = true;
      final activeContext = frame.activeContext;
      final activeProperty = frame.activeProperty;

      if (element.containsKey('@value') || element.containsKey('@id')) {
        final (collapsed, compactedVal) = _tryCollapseValueOrIdObject(
          activeContext,
          activeProperty,
          element,
        );
        if (collapsed) {
          _stack.removeLast();
          _lastChildResult = compactedVal;
          return;
        }
      }

      final containerMapping =
          (activeProperty != null
              ? activeContext.terms[activeProperty]?.containerMapping
              : null) ??
          const <String>{};
      if (isJsonLdListObject(element) && containerMapping.contains('@list')) {
        // Tail-transition to `element['@list']` so `@container: @list` chains
        // add zero extra heap frames.
        final parentSegments = frame.pointerSegments;
        _stack.removeLast();
        _pushElement(
          activeContext: activeContext,
          activeProperty: activeProperty,
          element: element['@list'],
          pointerSegments: <String>[...parentSegments, '@list'],
        );
        return;
      }

      // Snapshot `typeScopedContext` AFTER Steps 5 and 6 immediately before
      // Step 11 (`#tc012`, `#tc014`, `#tc017`, `#tc018`).
      frame.typeScopedContext = activeContext;

      if (element.containsKey('@type')) {
        final rawType = element['@type'];
        final compactedTypes = <String>[];
        if (rawType is String) {
          final ct = _compactIri(activeContext, rawType, vocab: true);
          if (ct != null) {
            compactedTypes.add(ct);
          }
        } else if (rawType is List) {
          for (var i = 0; i < rawType.length; i++) {
            final item = rawType[i];
            if (item is String) {
              final ct = _compactIri(activeContext, item, vocab: true);
              if (ct != null) {
                compactedTypes.add(ct);
              }
            }
          }
        }
        if (compactedTypes.length > 1) {
          compactedTypes.sort(compareCodePoints);
        }
        final typeScoped = frame.typeScopedContext;
        for (var i = 0; i < compactedTypes.length; i++) {
          final def = typeScoped.terms[compactedTypes[i]];
          if (def != null && def.hasLocalContext) {
            frame.pendingTypeScopedDefs.add(def);
          }
        }
      }
    }

    // 4. W3C §6.1 Step 11.1: evaluate queued `@type`-scoped contexts in
    // lexicographical compacted-type order (`propagate: false`).
    if (frame.typeScopeIdx < frame.pendingTypeScopedDefs.length) {
      final def = frame.pendingTypeScopedDefs[frame.typeScopeIdx++];
      _delegateContext(
        activeContext: frame.activeContext,
        localContext: def.localContext,
        baseUrl: def.baseUrl,
        overrideProtected: false,
        propagate: false,
        extraSegment: '@type',
        onComplete: (updated) {
          frame.activeContext = updated;
        },
      );
      return;
    }

    // Prepare keys for Step 12 iteration.
    final keys = element.keys.toList(growable: false);
    if (_options.ordered && keys.length > 1) {
      keys.sort(compareCodePoints);
    }
    frame.keysToProcess = keys;
    frame.phase = _MapCompactPhase.propertiesLoop;
  }

  /// Executes W3C Section 6.1 Steps 12–13 key-by-key and item-by-item without
  /// recursing on the native call stack.
  void _stepMapPropertiesPhase(_MapCompactFrame frame) {
    final activeContext = frame.activeContext;

    // 1. Resume any suspended child operation from the previous iteration.
    switch (frame.pendingAction) {
      case _PendingCompactAction.none:
        break;

      case _PendingCompactAction.preserveValue:
        frame.pendingAction = _PendingCompactAction.none;
        frame.currentPointerExtra = const <String>[];
        if (!identical(_lastChildResult, _kOmittedCompactedItem)) {
          frame.result['@preserve'] = _lastChildResult;
        }

      case _PendingCompactAction.reverseMap:
        frame.pendingAction = _PendingCompactAction.none;
        frame.currentPointerExtra = const <String>[];
        final childOut = _lastChildResult;
        if (childOut is Map<String, Object?>) {
          final reverseProps = childOut.keys.toList(growable: false);
          for (var i = 0; i < reverseProps.length; i++) {
            final prop = reverseProps[i];
            final propDef = activeContext.terms[prop];
            if (propDef != null && propDef.reverseProperty) {
              final val = childOut.remove(prop);
              final propContainers = propDef.containerMapping;
              final isContainerMap =
                  (propContainers.contains('@index') ||
                      propContainers.contains('@id') ||
                      propContainers.contains('@type')) &&
                  val is Map<String, Object?>;
              final asArray =
                  !isContainerMap &&
                  (propContainers.contains('@set') || !_options.compactArrays);
              addJsonLdValue(frame.result, prop, val, asArray: asArray);
            }
          }
          if (childOut.isNotEmpty) {
            final alias = _compactIri(activeContext, '@reverse', vocab: true)!;
            frame.result[alias] = _options.ordered
                ? sortMapKeysShallow(childOut)
                : childOut;
          }
        }

      case _PendingCompactAction.propertyItem:
        frame.pendingAction = _PendingCompactAction.none;
        frame.currentPointerExtra = const <String>[];
        if (_completePropertyItemCompaction(frame, _lastChildResult)) {
          // Step 12.8.9.8.4 pushed a single-`@id` re-compaction frame; yield to
          // `step()` loop so it executes before advancing to the next item.
          return;
        }

      case _PendingCompactAction.typeContainerSingleIdRecompact:
        frame.pendingAction = _PendingCompactAction.none;
        frame.currentPointerExtra = const <String>[];
        final recompacted = _lastChildResult;
        final mapObject = frame.pendingTypeContainerMapObject!;
        final finalMapKey =
            frame.pendingTypeContainerMapKey ??
            _compactIri(activeContext, '@none', vocab: true)!;
        final asArray = frame.pendingTypeContainerAsArray;
        frame.pendingTypeContainerMapObject = null;
        frame.pendingTypeContainerMapKey = null;
        addJsonLdValue(mapObject, finalMapKey, recompacted, asArray: asArray);
    }

    // 2. Continue any active Step 12.8 `expandedValue` item loop.
    if (frame.currentPropertyItems != null) {
      if (_drivePropertyItemsLoop(frame)) {
        return;
      }
    }

    // 3. Advance across remaining `element` keys (W3C §6.1 Step 12).
    final insideReverse = frame.activeProperty == '@reverse';
    while (frame.keyIdx < frame.keysToProcess.length) {
      final expandedProperty = frame.keysToProcess[frame.keyIdx++];
      final expandedValue = frame.element[expandedProperty];
      frame.currentExpandedProperty = expandedProperty;

      // Step 12.1: `@id`.
      if (expandedProperty == '@id') {
        frame.currentPointerExtra = const <String>['@id'];
        // Guard `{'@id': null}` produced by unrecognized keyword-like `@id`
        // values during expansion (`expand#t0122`).
        final Object? compactedValue = expandedValue is String
            ? _compactIri(activeContext, expandedValue, vocab: false)
            : null;
        final alias = _compactIri(activeContext, '@id', vocab: true)!;
        frame.result[alias] = compactedValue;
        frame.currentPointerExtra = const <String>[];
        continue;
      }

      // Step 12.2: `@type`.
      if (expandedProperty == '@type') {
        frame.currentPointerExtra = const <String>['@type'];
        final typeScoped = frame.typeScopedContext;
        final Object? compactedValue;
        if (expandedValue is String) {
          compactedValue = _compactIri(typeScoped, expandedValue, vocab: true);
        } else if (expandedValue is List) {
          final compactedList = <Object?>[];
          for (var i = 0; i < expandedValue.length; i++) {
            final t = expandedValue[i];
            if (t is String) {
              compactedList.add(_compactIri(typeScoped, t, vocab: true));
            }
          }
          compactedValue = compactedList;
        } else {
          compactedValue = null;
        }

        final alias = _compactIri(activeContext, '@type', vocab: true)!;
        final aliasContainers =
            activeContext.terms[alias]?.containerMapping ?? const <String>{};
        // Value objects (`element.containsKey('@value')`) always emit a scalar
        // `@type` string, even when `!compactArrays` or
        // `"@type": {"@container": "@set"}` is configured (`#t0104`).
        final asArray =
            !frame.element.containsKey('@value') &&
            (aliasContainers.contains('@set') || !_options.compactArrays);
        addJsonLdValue(frame.result, alias, compactedValue, asArray: asArray);
        frame.currentPointerExtra = const <String>[];
        continue;
      }

      // Step 12.3: `@reverse`.
      if (expandedProperty == '@reverse') {
        if (expandedValue is Map<String, Object?>) {
          frame.pendingAction = _PendingCompactAction.reverseMap;
          frame.currentPointerExtra = const <String>['@reverse'];
          _pushElement(
            activeContext: activeContext,
            activeProperty: '@reverse',
            element: expandedValue,
            pointerSegments: const <String>['@reverse'],
          );
          return;
        }
        continue;
      }

      // Step 12.4: `@preserve`.
      if (expandedProperty == '@preserve') {
        if (expandedValue is List && expandedValue.isEmpty) {
          continue;
        }
        frame.currentPointerExtra = const <String>['@preserve'];
        final stackDepthBefore = _stack.length;
        _pushElement(
          activeContext: activeContext,
          activeProperty: frame.activeProperty,
          element: expandedValue,
          pointerSegments: const <String>['@preserve'],
        );
        if (_stack.length > stackDepthBefore) {
          frame.pendingAction = _PendingCompactAction.preserveValue;
          return;
        }
        frame.currentPointerExtra = const <String>[];
        if (!identical(_lastChildResult, _kOmittedCompactedItem)) {
          frame.result['@preserve'] = _lastChildResult;
        }
        continue;
      }

      // Step 12.5: `@index` dropped only when absorbed by a key-based
      // `@container: @index` (`indexMapping == null`, `#t0030`).
      if (expandedProperty == '@index') {
        final activePropDef = frame.activeProperty != null
            ? activeContext.terms[frame.activeProperty!]
            : null;
        final absorbsKeyIndex =
            (activePropDef?.containerMapping.contains('@index') ?? false) &&
            activePropDef?.indexMapping == null;
        if (absorbsKeyIndex) {
          continue;
        }
      }

      // Step 12.6: `@direction`, unabsorbed `@index`, `@language`, or `@value`.
      if (expandedProperty == '@direction' ||
          expandedProperty == '@index' ||
          expandedProperty == '@language' ||
          expandedProperty == '@value') {
        frame.currentPointerExtra = <String>[expandedProperty];
        final alias = _compactIri(
          activeContext,
          expandedProperty,
          vocab: true,
        )!;
        // When an `@type: @json` literal remains uncoerced (`#tjs08`, `#tjs09`),
        // deep-clone `@value` so the returned map is detached from input state,
        // and register cloned root containers in `_opaqueJsonContainers`.
        final Object? outVal;
        if (expandedProperty == '@value' && frame.element['@type'] == '@json') {
          outVal = normalizeParsedJsonValue(expandedValue);
          if (outVal is Map || outVal is List) {
            _opaqueJsonContainers?.add(outVal!);
          }
        } else {
          outVal = expandedValue;
        }
        frame.result[alias] = outVal;
        frame.currentPointerExtra = const <String>[];
        continue;
      }

      // Pre-Step-12.7 element-level `@preserve` flattening: splice non-`@null`,
      // non-empty-`{}` defaults directly into `workingExpandedValue` (so
      // `"@default": []` enters Step 12.7 and container-mapped properties
      // compact non-null defaults identically to regular property values) while
      // keeping `'@null'` and empty `{}` items individually wrapped.
      final Object? workingExpandedValue = _hasPreserveItem(expandedValue)
          ? _flattenPropertyPreserveItems(expandedValue)
          : expandedValue;

      // Step 12.7: empty array `[]`.
      if (workingExpandedValue is List && workingExpandedValue.isEmpty) {
        frame.currentPointerExtra = <String>[expandedProperty];
        final itemActiveProperty = _compactIri(
          activeContext,
          expandedProperty,
          value: workingExpandedValue,
          vocab: true,
          reverse: insideReverse,
        )!;
        final nestResult = _resolveNestTarget(
          frame: frame,
          activeContext: activeContext,
          itemActiveProperty: itemActiveProperty,
        );
        addJsonLdValue(
          nestResult,
          itemActiveProperty,
          const <Object?>[],
          asArray: true,
        );
        frame.currentPointerExtra = const <String>[];
        continue;
      }

      // Step 12.8: non-empty array of expanded items (or defensive single-item
      // wrap if a caller passed a direct non-list value).
      final List<Object?> items = workingExpandedValue is List<Object?>
          ? workingExpandedValue
          : (workingExpandedValue is List
                ? List<Object?>.of(workingExpandedValue)
                : <Object?>[workingExpandedValue]);
      frame.currentPropertyItems = items;
      frame.currentItemIdx = 0;
      if (_drivePropertyItemsLoop(frame)) {
        return;
      }
    }

    // Step 13: finalize `frame.result` (sorting compacted node, `@nest`, and
    // container-map keys when `options.ordered == true` without touching opaque
    // `@type: @json` subtrees).
    _stack.removeLast();
    _lastChildEffectiveContext = frame.activeContext;
    _lastChildResult = _options.ordered
        ? _finalizeOrderedMapFrame(frame)
        : frame.result;
  }

  /// Advances W3C Section 6.1 Step 12.8 across `frame.currentPropertyItems`,
  /// returning `true` when a child frame was pushed onto [_stack].
  bool _drivePropertyItemsLoop(_MapCompactFrame frame) {
    final activeContext = frame.activeContext;
    final expandedProperty = frame.currentExpandedProperty!;
    final insideReverse = frame.activeProperty == '@reverse';
    final items = frame.currentPropertyItems!;

    while (frame.currentItemIdx < items.length) {
      final idx = frame.currentItemIdx++;
      final expandedItem = items[idx];
      final idxStr = '$idx';
      frame.currentPointerExtra = <String>[expandedProperty, idxStr];

      // Step 12.8.1: select `itemActiveProperty` for `expandedItem`.
      final itemActiveProperty = _compactIri(
        activeContext,
        expandedProperty,
        value: expandedItem,
        vocab: true,
        reverse: insideReverse,
      )!;

      // Steps 12.8.2–12.8.3: resolve `@nest` target map if configured.
      final nestResult = _resolveNestTarget(
        frame: frame,
        activeContext: activeContext,
        itemActiveProperty: itemActiveProperty,
      );

      // Steps 12.8.4–12.8.5: container mapping and `asArray`.
      final itemTermDef = activeContext.terms[itemActiveProperty];
      final container = itemTermDef?.containerMapping ?? const <String>{};
      final asArray =
          container.contains('@set') ||
          itemActiveProperty == '@graph' ||
          itemActiveProperty == '@list' ||
          expandedProperty == '@graph' ||
          expandedProperty == '@list' ||
          !_options.compactArrays;

      frame.currentExpandedItem = expandedItem;
      frame.currentItemActiveProperty = itemActiveProperty;
      frame.currentItemTermDef = itemTermDef;
      frame.currentContainer = container;
      frame.currentNestResult = nestResult;
      frame.currentAsArray = asArray;

      // Step 12.8.6: determine child element (`@list` / `@graph` unwrap).
      final Object? childElement;
      final List<String> childSegments;
      if (isJsonLdListObject(expandedItem)) {
        childElement = (expandedItem as Map<String, Object?>)['@list'];
        childSegments = <String>[expandedProperty, idxStr, '@list'];
      } else if (isJsonLdGraphObject(expandedItem)) {
        childElement = (expandedItem as Map<String, Object?>)['@graph'];
        childSegments = <String>[expandedProperty, idxStr, '@graph'];
      } else {
        childElement = expandedItem;
        childSegments = <String>[expandedProperty, idxStr];
      }

      final stackDepthBefore = _stack.length;
      _pushElement(
        activeContext: activeContext,
        activeProperty: itemActiveProperty,
        element: childElement,
        pointerSegments: childSegments,
      );
      if (_stack.length > stackDepthBefore) {
        frame.pendingAction = _PendingCompactAction.propertyItem;
        return true;
      }
      if (_completePropertyItemCompaction(frame, _lastChildResult)) {
        return true;
      }
    }

    frame.currentPropertyItems = null;
    frame.currentExpandedItem = null;
    frame.currentItemActiveProperty = null;
    frame.currentItemTermDef = null;
    frame.currentNestResult = null;
    frame.currentPointerExtra = const <String>[];
    return false;
  }

  /// Incorporates [compactedItem] into `frame.currentNestResult` per W3C
  /// Section 6.1 Steps 12.8.7–12.8.10.
  ///
  /// Returns `true` if Step 12.8.9.8.4 pushed a child re-compaction frame for a
  /// single-`@id` `@container: @type` item onto [_stack].
  bool _completePropertyItemCompaction(
    _MapCompactFrame frame,
    Object? compactedItem,
  ) {
    final activeContext = frame.activeContext;
    final expandedItem = frame.currentExpandedItem;
    final itemActiveProperty = frame.currentItemActiveProperty!;
    final itemTermDef = frame.currentItemTermDef;
    final container = frame.currentContainer;
    final nestResult = frame.currentNestResult!;
    final asArray = frame.currentAsArray;

    // Step 12.8.7: `expandedItem` is a list object.
    if (isJsonLdListObject(expandedItem)) {
      final expMap = expandedItem as Map<String, Object?>;
      final List<Object?> listArr = compactedItem is List<Object?>
          ? compactedItem
          : (identical(compactedItem, _kOmittedCompactedItem)
                ? <Object?>[]
                : <Object?>[compactedItem]);

      if (!container.contains('@list')) {
        final listAlias = _compactIri(activeContext, '@list', vocab: true)!;
        var wrapped = <String, Object?>{listAlias: listArr};
        if (expMap.containsKey('@index')) {
          final indexAlias = _compactIri(activeContext, '@index', vocab: true)!;
          wrapped[indexAlias] = expMap['@index'];
        }
        if (_options.ordered && wrapped.length > 1) {
          wrapped = sortMapKeysShallow(wrapped);
        }
        addJsonLdValue(
          nestResult,
          itemActiveProperty,
          wrapped,
          asArray: asArray,
        );
      } else {
        // Direct assignment preserves `@list` of `@list`s (`#tli01`–`#tli05`).
        nestResult[itemActiveProperty] = listArr;
      }
      return false;
    }

    // Step 12.8.8: `expandedItem` is a graph object.
    if (isJsonLdGraphObject(expandedItem)) {
      final expMap = expandedItem as Map<String, Object?>;
      if (container.contains('@graph') && container.contains('@id')) {
        // Step 12.8.8.1: `@container: [@graph, @id]`.
        final mapObject = _ensureContainerMap(
          frame,
          nestResult,
          itemActiveProperty,
        );
        final rawId = expMap['@id'];
        final mapKey = rawId is String
            ? _compactIri(activeContext, rawId, vocab: false)!
            : _compactIri(activeContext, '@none', vocab: true)!;
        addJsonLdValue(mapObject, mapKey, compactedItem, asArray: asArray);
        return false;
      }

      if (container.contains('@graph') &&
          container.contains('@index') &&
          isJsonLdSimpleGraphObject(expMap)) {
        // Step 12.8.8.2: `@container: [@graph, @index]` on simple graph object.
        final mapObject = _ensureContainerMap(
          frame,
          nestResult,
          itemActiveProperty,
        );
        final rawIndex = expMap['@index'];
        final mapKey = rawIndex is String
            ? rawIndex
            : _compactIri(activeContext, '@none', vocab: true)!;
        addJsonLdValue(mapObject, mapKey, compactedItem, asArray: asArray);
        return false;
      }

      if (container.contains('@graph') && isJsonLdSimpleGraphObject(expMap)) {
        // Step 12.8.8.3: `@container: @graph` on simple graph object.
        Object? toAdd = compactedItem;
        if (compactedItem is List<Object?> && compactedItem.length > 1) {
          final includedAlias = _compactIri(
            activeContext,
            '@included',
            vocab: true,
          )!;
          toAdd = <String, Object?>{includedAlias: compactedItem};
        }
        addJsonLdValue(nestResult, itemActiveProperty, toAdd, asArray: asArray);
        return false;
      }

      // Step 12.8.8.4: fallback `@graph` wrapper object.
      final graphAlias = _compactIri(activeContext, '@graph', vocab: true)!;
      var wrapped = <String, Object?>{graphAlias: compactedItem};
      if (expMap['@id'] is String) {
        final idAlias = _compactIri(activeContext, '@id', vocab: true)!;
        wrapped[idAlias] = _compactIri(
          activeContext,
          expMap['@id'] as String,
          vocab: false,
        );
      }
      if (expMap.containsKey('@index')) {
        final indexAlias = _compactIri(activeContext, '@index', vocab: true)!;
        wrapped[indexAlias] = expMap['@index'];
      }
      if (_options.ordered && wrapped.length > 1) {
        wrapped = sortMapKeysShallow(wrapped);
      }
      addJsonLdValue(nestResult, itemActiveProperty, wrapped, asArray: asArray);
      return false;
    }

    // Step 12.8.9: `@language`, `@index`, `@id`, or `@type` container maps
    // (without `@graph`), bypassed for retained `{'@preserve': ...}` wrappers
    // so absent or `{}`-defaulted container-mapped properties emit `null`,
    // `[]` (under `@set`), or `{}` rather than bucketing under `'@none'`.
    final isRetainedPreserveWrapper =
        expandedItem is Map<String, Object?> &&
        expandedItem.containsKey('@preserve');
    if (!isRetainedPreserveWrapper &&
        !container.contains('@graph') &&
        (container.contains('@language') ||
            container.contains('@index') ||
            container.contains('@id') ||
            container.contains('@type'))) {
      final mapObject = _ensureContainerMap(
        frame,
        nestResult,
        itemActiveProperty,
      );
      final targetKeyword = container.contains('@language')
          ? '@language'
          : (container.contains('@index')
                ? '@index'
                : (container.contains('@id') ? '@id' : '@type'));
      var containerKey = _compactIri(
        activeContext,
        targetKeyword,
        vocab: true,
      )!;
      final indexKey = itemTermDef?.indexMapping ?? '@index';

      String? mapKey;
      var workingItem = compactedItem;

      if (container.contains('@language')) {
        // Step 12.8.9.4: `@container: @language`.
        if (expandedItem is Map<String, Object?>) {
          if (isJsonLdValueObject(expandedItem)) {
            workingItem = expandedItem['@value'];
          }
          final langVal = expandedItem['@language'];
          if (langVal is String) {
            mapKey = langVal;
          }
        }
      } else if (container.contains('@index') && indexKey == '@index') {
        // Step 12.8.9.5: key-based `@container: @index`.
        if (expandedItem is Map<String, Object?>) {
          final idxVal = expandedItem['@index'];
          if (idxVal is String) {
            mapKey = idxVal;
          }
        }
      } else if (container.contains('@index') && indexKey != '@index') {
        // Step 12.8.9.6: property-valued `@container: @index` (`#tpi01`–`#tpi06`,
        // `#t0114`). Pass the first expanded index value (if present) and the
        // compacted item's effective context so `@type: @vocab`, `@type: @id`,
        // and scoped index terms select the exact compacted property key used
        // in `workingItem`.
        final expandedIndexKey = activeContext.expandIriSync(
          indexKey,
          vocab: true,
          maxExpandedIriLength: _options.quotas.maxExpandedIriLength,
          documentUrl: _documentUrl,
        );
        final rawExpandedIdxValues = expandedItem is Map<String, Object?>
            ? expandedItem[expandedIndexKey]
            : null;
        final Object? firstExpandedIdxVal =
            (rawExpandedIdxValues is List && rawExpandedIdxValues.isNotEmpty)
            ? rawExpandedIdxValues.first
            : rawExpandedIdxValues;
        final itemEffectiveContext =
            _lastChildEffectiveContext ?? activeContext;
        containerKey =
            _compactIri(
              itemEffectiveContext,
              expandedIndexKey,
              value: firstExpandedIdxVal,
              vocab: true,
            ) ??
            indexKey;

        if (workingItem is Map<String, Object?> &&
            workingItem.containsKey(containerKey)) {
          final rawVal = workingItem[containerKey];
          List<Object?>? remaining;
          if (rawVal is String) {
            mapKey = rawVal;
            remaining = const <Object?>[];
          } else if (rawVal is List<Object?> &&
              rawVal.isNotEmpty &&
              rawVal.first is String) {
            mapKey = rawVal.first as String;
            remaining = rawVal.sublist(1);
          }
          if (mapKey != null) {
            workingItem.remove(containerKey);
            if (remaining != null && remaining.isNotEmpty) {
              final ckContainers =
                  itemEffectiveContext.terms[containerKey]?.containerMapping ??
                  const <String>{};
              final ckAsArray =
                  ckContainers.contains('@set') ||
                  containerKey == '@graph' ||
                  containerKey == '@list' ||
                  !_options.compactArrays;
              addJsonLdValue(
                workingItem,
                containerKey,
                remaining,
                asArray: ckAsArray,
              );
            }
          }
        }
      } else if (container.contains('@id')) {
        // Step 12.8.9.7: `@container: @id`.
        if (workingItem is Map<String, Object?> &&
            workingItem.containsKey(containerKey)) {
          final rawIdVal = workingItem[containerKey];
          if (rawIdVal is String) {
            mapKey = rawIdVal;
            workingItem.remove(containerKey);
          }
        }
      } else if (container.contains('@type')) {
        // Step 12.8.9.8: `@container: @type` (`#tm004`, `#tm006`, `#tm020`–`#tm023`).
        if (workingItem is Map<String, Object?> &&
            workingItem.containsKey(containerKey)) {
          final rawTypeVal = workingItem[containerKey];
          List<Object?>? remaining;
          if (rawTypeVal is String) {
            mapKey = rawTypeVal;
            remaining = const <Object?>[];
          } else if (rawTypeVal is List<Object?> &&
              rawTypeVal.isNotEmpty &&
              rawTypeVal.first is String) {
            mapKey = rawTypeVal.first as String;
            remaining = rawTypeVal.sublist(1);
          }
          if (mapKey != null) {
            workingItem.remove(containerKey);
            if (remaining != null && remaining.isNotEmpty) {
              final ckContainers =
                  activeContext.terms[containerKey]?.containerMapping ??
                  const <String>{};
              final ckAsArray =
                  ckContainers.contains('@set') || !_options.compactArrays;
              addJsonLdValue(
                workingItem,
                containerKey,
                remaining,
                asArray: ckAsArray,
              );
            }
          }
        }

        // Step 12.8.9.8.4: when stripping the matched `@type` leaves a single
        // entry whose key expands to `@id`, re-compact `{'@id': expandedId}`
        // under `itemActiveProperty` on the heap stack.
        if (workingItem is Map<String, Object?> &&
            workingItem.length == 1 &&
            expandedItem is Map<String, Object?> &&
            expandedItem.containsKey('@id')) {
          final singleKey = workingItem.keys.first;
          if (activeContext.expandIriSync(singleKey, vocab: true) == '@id') {
            final singleIdMap = <String, Object?>{'@id': expandedItem['@id']};
            final stackDepthBefore = _stack.length;
            _pushElement(
              activeContext: activeContext,
              activeProperty: itemActiveProperty,
              element: singleIdMap,
              pointerSegments: frame.currentPointerExtra,
            );
            if (_stack.length > stackDepthBefore) {
              frame.pendingAction =
                  _PendingCompactAction.typeContainerSingleIdRecompact;
              frame.pendingTypeContainerMapObject = mapObject;
              frame.pendingTypeContainerMapKey = mapKey;
              frame.pendingTypeContainerAsArray = asArray;
              return true;
            }
            workingItem = _lastChildResult;
          }
        }
      }

      // Steps 12.8.9.9–12.8.9.10: fallback `@none` key & `addJsonLdValue`.
      final finalMapKey =
          mapKey ?? _compactIri(activeContext, '@none', vocab: true)!;
      if (!identical(workingItem, _kOmittedCompactedItem)) {
        addJsonLdValue(mapObject, finalMapKey, workingItem, asArray: asArray);
      }
      return false;
    }

    // Step 12.8.10: regular property value insertion.
    if (!identical(compactedItem, _kOmittedCompactedItem)) {
      addJsonLdValue(
        nestResult,
        itemActiveProperty,
        compactedItem,
        asArray: asArray,
      );
    }
    return false;
  }

  /// Evaluates W3C Section 6.1 Step 7 & Section 6.3 Value Compaction, returning
  /// `(true, compactedValue)` when [value] collapses to a scalar or unwrapped
  /// `@type: @json` value, or `(false, null)` when [value] must remain a map
  /// compacted by Steps 10–12.
  (bool, Object?) _tryCollapseValueOrIdObject(
    ActiveContext activeContext,
    String? activeProperty,
    Map<String, Object?> value,
  ) {
    final termDef = activeProperty != null
        ? activeContext.terms[activeProperty]
        : null;
    final containerMapping = termDef?.containerMapping ?? const <String>{};
    final absorbsKeyIndex =
        containerMapping.contains('@index') && termDef?.indexMapping == null;
    final canDropIndex = !value.containsKey('@index') || absorbsKeyIndex;
    if (!canDropIndex) {
      return (false, null);
    }

    // W3C §6.3 Step 6: `{'@id': String}` (with optional absorbed `@index`).
    if (!value.containsKey('@value') && value['@id'] is String) {
      final onlyIdOrAbsorbedIndex =
          value.length == 1 ||
          (absorbsKeyIndex && value.length == 2 && value.containsKey('@index'));
      if (onlyIdOrAbsorbedIndex) {
        if (termDef?.typeMapping == '@id') {
          return (
            true,
            _compactIri(activeContext, value['@id'] as String, vocab: false),
          );
        }
        if (termDef?.typeMapping == '@vocab') {
          return (
            true,
            _compactIri(activeContext, value['@id'] as String, vocab: true),
          );
        }
      }
      return (false, null);
    }

    if (!value.containsKey('@value')) {
      return (false, null);
    }

    // W3C §6.3 Step 7: matching `@type` (including `@type: @json` `#tjs01`–`#tjs07`,
    // `#tjs10`, `#tjs11`).
    if (value.containsKey('@type') && value['@type'] == termDef?.typeMapping) {
      if (value['@type'] == '@json') {
        final cloned = normalizeParsedJsonValue(value['@value']);
        if (cloned is Map || cloned is List) {
          _opaqueJsonContainers?.add(cloned!);
        }
        return (true, cloned);
      }
      return (true, value['@value']);
    }

    // W3C §6.3 Step 8: `typeMapping == '@none'` or non-matching `@type` disables
    // value collapsing.
    if (termDef?.typeMapping == '@none' || value.containsKey('@type')) {
      return (false, null);
    }

    // W3C §6.3 Step 9: non-`String` JSON primitive (`bool` or `num`).
    final rawVal = value['@value'];
    if (rawVal != null && rawVal is! String) {
      return (true, rawVal);
    }

    // W3C §6.3 Steps 4–5 & 10: `String` matching active language and direction.
    if (rawVal is String) {
      final language = (termDef != null && termDef.languageMapping.isSet)
          ? termDef.languageMapping.value
          : activeContext.defaultLanguage;
      final direction = (termDef != null && termDef.directionMapping.isSet)
          ? termDef.directionMapping.value?.value
          : activeContext.defaultBaseDirection?.value;

      final valLang = value['@language'] as String?;
      final valDir = value['@direction'] as String?;
      final langMatches = language == null
          ? valLang == null
          : (valLang != null &&
                valLang.toLowerCase() == language.toLowerCase());
      final dirMatches = direction == null
          ? valDir == null
          : valDir == direction;
      if (langMatches && dirMatches) {
        return (true, rawVal);
      }
    }

    return (false, null);
  }

  /// Executes W3C JSON-LD 1.1 Section 6.2 IRI Compaction synchronously.
  ///
  /// Defaults [vocab] to `true` per the W3C `IRI compacting` algorithm macro
  /// (callers compacting `@id` values pass `vocab: false` explicitly).
  String? _compactIri(
    ActiveContext activeContext,
    String? varIri, {
    Object? value,
    bool vocab = true,
    bool reverse = false,
  }) {
    if (varIri == null) {
      return null;
    }

    final inverseContext = _inverseCache.getOrCreate(
      activeContext,
      documentUrl: _documentUrl,
    );

    // W3C §6.2 Step 4: Term Selection when `vocab == true`.
    if (vocab && inverseContext.containsVar(varIri)) {
      var effectiveValue = value;
      var wasPreserveWrapper = false;
      if (effectiveValue is Map<String, Object?> &&
          effectiveValue.containsKey('@preserve')) {
        wasPreserveWrapper = true;
        final preserved = effectiveValue['@preserve'];
        effectiveValue = (preserved is List && preserved.isNotEmpty)
            ? preserved.first
            : preserved;
      }

      if (!reverse && effectiveValue == '@null') {
        final nullSelected = inverseContext.selectTerm(
          varIri: varIri,
          containers: _kAllJsonLd11ContainerKeys,
          typeLanguage: '@any',
          preferredValues: const <String>['@none', '@any'],
        );
        if (nullSelected != null) {
          return _checkedIri(nullSelected);
        }
      }

      final defaultLanguage = formatDefaultLanguageDirection(activeContext);
      final containers = <String>[];
      var typeLanguage = '@language';
      var typeLanguageValue = '@null';

      if (effectiveValue is Map<String, Object?> &&
          effectiveValue.containsKey('@index') &&
          !isJsonLdGraphObject(effectiveValue)) {
        containers
          ..add('@index')
          ..add('@index@set');
      }

      if (reverse) {
        typeLanguage = '@type';
        typeLanguageValue = '@reverse';
        containers.add('@set');
      } else if (isJsonLdListObject(effectiveValue)) {
        final listMap = effectiveValue as Map<String, Object?>;
        if (!listMap.containsKey('@index')) {
          containers.add('@list');
        }
        final list = (listMap['@list'] as List?) ?? const <Object?>[];
        String? commonType;
        String? commonLanguage;
        if (list.isEmpty) {
          commonLanguage = defaultLanguage;
        }
        for (var i = 0; i < list.length; i++) {
          final item = list[i];
          var itemLanguage = '@none';
          var itemType = '@none';
          if (item is Map<String, Object?> && item.containsKey('@value')) {
            if (item.containsKey('@direction')) {
              final langPart = (item['@language'] as String?) ?? '';
              final dirPart = (item['@direction'] as String?) ?? '';
              itemLanguage = '${langPart}_$dirPart'.toLowerCase();
            } else if (item.containsKey('@language')) {
              final l = item['@language'];
              if (l is String) {
                itemLanguage = l.toLowerCase();
              }
            } else if (item.containsKey('@type')) {
              final t = item['@type'];
              if (t is String) {
                itemType = t;
              }
            } else {
              itemLanguage = '@null';
            }
          } else {
            itemType = '@id';
          }

          if (commonLanguage == null) {
            commonLanguage = itemLanguage;
          } else if (itemLanguage != commonLanguage &&
              item is Map<String, Object?> &&
              item.containsKey('@value')) {
            commonLanguage = '@none';
          }

          if (commonType == null) {
            commonType = itemType;
          } else if (itemType != commonType) {
            commonType = '@none';
          }

          if (commonLanguage == '@none' && commonType == '@none') {
            break;
          }
        }
        commonLanguage ??= '@none';
        commonType ??= '@none';
        if (commonType != '@none') {
          typeLanguage = '@type';
          typeLanguageValue = commonType;
        } else {
          typeLanguageValue = commonLanguage;
        }
      } else if (isJsonLdGraphObject(effectiveValue)) {
        final graphMap = effectiveValue as Map<String, Object?>;
        if (graphMap.containsKey('@index')) {
          containers
            ..add('@graph@index')
            ..add('@graph@index@set');
        }
        if (graphMap.containsKey('@id')) {
          containers
            ..add('@graph@id')
            ..add('@graph@id@set');
        }
        containers
          ..add('@graph')
          ..add('@graph@set')
          ..add('@set');
        if (!graphMap.containsKey('@index')) {
          containers
            ..add('@graph@index')
            ..add('@graph@index@set');
        }
        if (!graphMap.containsKey('@id')) {
          containers
            ..add('@graph@id')
            ..add('@graph@id@set');
        }
        containers
          ..add('@index')
          ..add('@index@set');
        typeLanguage = '@type';
        typeLanguageValue = '@id';
      } else {
        if (isJsonLdValueObject(effectiveValue)) {
          final valMap = effectiveValue as Map<String, Object?>;
          if (valMap.containsKey('@direction') &&
              !valMap.containsKey('@index')) {
            final langPart = (valMap['@language'] as String?) ?? '';
            final dirPart = (valMap['@direction'] as String?) ?? '';
            typeLanguageValue = '${langPart}_$dirPart'.toLowerCase();
            containers
              ..add('@language')
              ..add('@language@set');
          } else if (valMap.containsKey('@language') &&
              !valMap.containsKey('@index')) {
            final l = valMap['@language'];
            if (l is String) {
              typeLanguageValue = l.toLowerCase();
            }
            containers
              ..add('@language')
              ..add('@language@set');
          } else if (valMap.containsKey('@type')) {
            final t = valMap['@type'];
            if (t is String) {
              typeLanguageValue = t;
              typeLanguage = '@type';
            }
          }
        } else {
          typeLanguage = '@type';
          typeLanguageValue = '@id';
          containers
            ..add('@id')
            ..add('@id@set')
            ..add('@type')
            ..add('@set@type');
        }
        containers.add('@set');
      }

      containers.add('@none');
      if (effectiveValue is! Map<String, Object?> ||
          !effectiveValue.containsKey('@index')) {
        containers
          ..add('@index')
          ..add('@index@set');
      }
      if (effectiveValue is Map<String, Object?> &&
          effectiveValue.length == 1 &&
          effectiveValue.containsKey('@value')) {
        containers
          ..add('@language')
          ..add('@language@set');
      }

      final resolvedTypeLangVal = typeLanguageValue;
      final preferredValues = <String>[];
      if (resolvedTypeLangVal == '@reverse') {
        preferredValues.add('@reverse');
      }

      if ((resolvedTypeLangVal == '@id' || resolvedTypeLangVal == '@reverse') &&
          effectiveValue is Map<String, Object?> &&
          effectiveValue['@id'] is String) {
        final idVal = effectiveValue['@id'] as String;
        final compactedId = _compactIri(activeContext, idVal, vocab: true);
        final def = compactedId != null
            ? activeContext.terms[compactedId]
            : null;
        if (def != null && def.iriMapping == idVal) {
          preferredValues
            ..add('@vocab')
            ..add('@id')
            ..add('@none');
        } else {
          preferredValues
            ..add('@id')
            ..add('@vocab')
            ..add('@none');
        }
      } else {
        preferredValues
          ..add(resolvedTypeLangVal)
          ..add('@none');
        if (isJsonLdListObject(effectiveValue)) {
          final list = (effectiveValue as Map<String, Object?>)['@list'];
          if (list is List && list.isEmpty) {
            typeLanguage = '@any';
          }
        }
      }

      preferredValues.add('@any');
      final basePrefLen = preferredValues.length;
      for (var i = 0; i < basePrefLen; i++) {
        final pv = preferredValues[i];
        final usIdx = pv.indexOf('_');
        if (usIdx >= 0) {
          preferredValues.add(pv.substring(usIdx));
          break;
        }
      }

      var selected = inverseContext.selectTerm(
        varIri: varIri,
        containers: containers,
        typeLanguage: typeLanguage,
        preferredValues: preferredValues,
      );
      if (selected == null &&
          !reverse &&
          wasPreserveWrapper &&
          effectiveValue is Map &&
          effectiveValue.isEmpty) {
        selected = inverseContext.selectTerm(
          varIri: varIri,
          containers: _kAllJsonLd11ContainerKeys,
          typeLanguage: '@any',
          preferredValues: const <String>['@none', '@any'],
        );
      }
      if (selected != null) {
        return _checkedIri(selected);
      }
    }

    // W3C §6.2 Step 5: `@vocab` prefix stripping.
    if (vocab && activeContext.vocabMapping != null) {
      final vocabPrefix = activeContext.vocabMapping!;
      if (varIri.length > vocabPrefix.length &&
          varIri.startsWith(vocabPrefix)) {
        final suffix = varIri.substring(vocabPrefix.length);
        if (!activeContext.terms.containsKey(suffix)) {
          return _checkedIri(suffix);
        }
      }
    }

    // W3C §6.2 Steps 6–8: Compact IRI creation over pre-filtered `prefixFlag`
    // terms (`#t0115` vs. `#t0020`).
    String? compactIri;
    final prefixEntries = inverseContext.prefixEntries;
    for (var i = 0; i < prefixEntries.length; i++) {
      final entry = prefixEntries[i];
      final prefixIri = entry.iriMapping;
      if (varIri.length <= prefixIri.length || !varIri.startsWith(prefixIri)) {
        continue;
      }
      final candidate = '${entry.term}:${varIri.substring(prefixIri.length)}';
      final isBetter =
          compactIri == null ||
          candidate.length < compactIri.length ||
          (candidate.length == compactIri.length &&
              compareCodePoints(candidate, compactIri) < 0);
      if (!isBetter) {
        continue;
      }
      final existingDef = activeContext.terms[candidate];
      if (existingDef == null ||
          (existingDef.iriMapping == varIri && value == null)) {
        compactIri = candidate;
      }
    }
    if (compactIri != null) {
      return _checkedIri(compactIri);
    }

    // W3C §6.2 Step 9: `IRI confused with prefix` (`#te002`).
    if (!isJsonLdKeyword(varIri) && hasIriScheme(varIri)) {
      final colonIdx = varIri.indexOf(':');
      if (colonIdx > 0 && !varIri.startsWith('//', colonIdx + 1)) {
        final scheme = varIri.substring(0, colonIdx);
        if (inverseContext.prefixTerms.contains(scheme)) {
          throw _procError(
            JsonLdErrorCode.iriConfusedWithPrefix,
            message: 'Compacted absolute IRI scheme collides with an active @prefix term',
            offendingTerm: scheme,
          );
        }
      }
    }

    // W3C §6.2 Step 10: Relative IRI compaction (`!vocab && compactToRelative`)
    // with two-layer round-trip verification against `expandIriSync`.
    if (!vocab && _options.compactToRelative && activeContext.baseIri != null) {
      final candidate = compactRelativeLaxIri(activeContext.baseIri, varIri);
      if (candidate != varIri) {
        if (activeContext.expandIriSync(
              candidate,
              documentRelative: true,
              vocab: false,
            ) ==
            varIri) {
          return _checkedIri(candidate);
        }
        final dotPrefixed = './$candidate';
        if (activeContext.expandIriSync(
              dotPrefixed,
              documentRelative: true,
              vocab: false,
            ) ==
            varIri) {
          return _checkedIri(dotPrefixed);
        }
      }
    }

    // W3C §6.2 Step 11: return `varIri` unchanged.
    return _checkedIri(varIri);
  }

  /// Enforces `JsonLdQuotas.maxExpandedIriLength` on non-keyword compacted or
  /// relative IRI strings.
  String _checkedIri(String iri) {
    if (!isJsonLdKeyword(iri)) {
      checkExpandedIriLength(
        iri,
        _options.quotas.maxExpandedIriLength,
        documentUrl: _documentUrl,
      );
    }
    return iri;
  }

  /// Resolves or initializes `result[nestTerm]` when [itemActiveProperty]
  /// defines `@nest` (W3C Section 6.1 Steps 12.7.2 & 12.8.2, `#ten01`).
  Map<String, Object?> _resolveNestTarget({
    required _MapCompactFrame frame,
    required ActiveContext activeContext,
    required String itemActiveProperty,
  }) {
    final termDef = activeContext.terms[itemActiveProperty];
    final nestTerm = termDef?.nestValue;
    if (nestTerm == null) {
      return frame.result;
    }
    if (nestTerm != '@nest' &&
        activeContext.expandIriSync(nestTerm, vocab: true) != '@nest') {
      throw _procError(
        JsonLdErrorCode.invalidNestValue,
        message: 'Term @nest target does not expand to @nest',
        offendingTerm: nestTerm,
      );
    }
    frame.nestKeys?.add(nestTerm);
    final existing = frame.result[nestTerm];
    if (existing is Map<String, Object?>) {
      return existing;
    }
    final created = <String, Object?>{};
    frame.result[nestTerm] = created;
    return created;
  }

  /// Ensures `nestResult[itemActiveProperty]` is initialized to a container
  /// `Map<String, Object?>` and records it for `ordered: true` key sorting.
  Map<String, Object?> _ensureContainerMap(
    _MapCompactFrame frame,
    Map<String, Object?> nestResult,
    String itemActiveProperty,
  ) {
    final existing = nestResult[itemActiveProperty];
    if (existing is Map<String, Object?> &&
        !existing.containsKey('@preserve')) {
      frame.containerMaps?.add(existing);
      return existing;
    }
    final created = <String, Object?>{};
    nestResult[itemActiveProperty] = created;
    frame.containerMaps?.add(created);
    return created;
  }

  /// Sorts `frame.result`, any `@nest` sub-maps, and any container `mapObject`
  /// instances created by [frame] in Unicode scalar code-point order without
  /// touching opaque `@type: @json` subtrees.
  Map<String, Object?> _finalizeOrderedMapFrame(_MapCompactFrame frame) {
    final cMaps = frame.containerMaps;
    if (cMaps != null) {
      for (final m in cMaps) {
        _sortMapInPlace(m);
      }
    }
    final nKeys = frame.nestKeys;
    if (nKeys != null) {
      for (final nk in nKeys) {
        final nm = frame.result[nk];
        if (nm is Map<String, Object?>) {
          _sortMapInPlace(nm);
        }
      }
    }
    return sortMapKeysShallow(frame.result);
  }

  /// Launches a child [ContextProcessingStepper] for Section 6.1 Step 6 or Step
  /// 11.1, propagating the active Expanded-input JSON Pointer prefix.
  void _delegateContext({
    required ActiveContext activeContext,
    required Object? localContext,
    required Iri? baseUrl,
    required bool overrideProtected,
    required bool propagate,
    required void Function(ActiveContext) onComplete,
    String? extraSegment,
  }) {
    final prefix = _reconstructRawPointerSegments(extraSegment: extraSegment);
    _onContextComplete = onComplete;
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
  }

  /// Reconstructs raw unescaped JSON Pointer segments along the Expanded-input
  /// traversal stack on the cold error path (`0` hot-path overhead).
  List<String> _reconstructRawPointerSegments({String? extraSegment}) {
    final segments = <String>[];
    for (var i = 0; i < _stack.length; i++) {
      final frame = _stack[i];
      if (frame is _ArrayCompactFrame) {
        segments.addAll(frame.pointerSegments);
        // Only append `currentIndexSegment` when this array frame is the top of
        // `_stack` (if a child frame is already pushed above it, the child's
        // `pointerSegments` already begins with `currentIndexSegment`).
        if (i == _stack.length - 1 && frame.currentIndexSegment != null) {
          segments.add(frame.currentIndexSegment!);
        }
      } else if (frame is _MapCompactFrame) {
        segments.addAll(frame.pointerSegments);
        if (i == _stack.length - 1) {
          segments.addAll(frame.currentPointerExtra);
        }
      }
    }
    if (extraSegment != null) {
      segments.add(extraSegment);
    }
    return segments;
  }

  /// Builds a redacted [JsonLdProcessingException] carrying the cold-path
  /// Expanded-input RFC 6901 `jsonPointer`.
  JsonLdProcessingException _procError(
    JsonLdErrorCode code, {
    String? message,
    String? offendingTerm,
  }) => buildProcessingExceptionFromRawPointer(
    code: code,
    message: message,
    rawPointerSegments: _reconstructRawPointerSegments(),
    offendingTerm: offendingTerm,
    documentUrl: _documentUrl,
  );
}

/// Whether [expandedValue] is or contains a `{'@preserve': ...}` wrapper map.
bool _hasPreserveItem(Object? expandedValue) {
  if (expandedValue is Map<String, Object?>) {
    return expandedValue.containsKey('@preserve');
  }
  if (expandedValue is List) {
    for (var i = 0; i < expandedValue.length; i++) {
      final item = expandedValue[i];
      if (item is Map<String, Object?> && item.containsKey('@preserve')) {
        return true;
      }
    }
  }
  return false;
}

/// Flattens `{'@preserve': ...}` entries in [expandedValue] per element prior
/// to Step 12.7, splicing non-`'@null'`, non-empty-`{}` values directly into
/// the item list while keeping `'@null'` and empty `{}` sentinels individually
/// wrapped.
List<Object?> _flattenPropertyPreserveItems(Object? expandedValue) {
  final rawList = expandedValue is List
      ? expandedValue
      : <Object?>[expandedValue];
  final out = <Object?>[];
  for (var i = 0; i < rawList.length; i++) {
    final item = rawList[i];
    if (item is Map<String, Object?> && item.containsKey('@preserve')) {
      final preserved = item['@preserve'];
      final pList = preserved is List ? preserved : <Object?>[preserved];
      for (var j = 0; j < pList.length; j++) {
        final elem = pList[j];
        if (elem == '@null' || (elem is Map && elem.isEmpty)) {
          out.add(<String, Object?>{
            '@preserve': <Object?>[elem],
          });
        } else {
          out.add(elem);
        }
      }
    } else {
      out.add(item);
    }
  }
  return out;
}

/// Assembles the root `Map<String, Object?>` per W3C Section 9.1 `compact()`
/// Steps 9.1–9.3 (wrapping non-empty root arrays under compacted `@graph`,
/// converting empty outputs to `{}`, and prepending `'@context'` first strictly
/// when both output and unwrapped context are non-empty).
Map<String, Object?> _assembleRootCompactedMap({
  required Object? rawCompacted,
  required String compactedGraphKey,
  required Object? unwrappedContext,
  required bool ordered,
}) {
  final Map<String, Object?> compactedMap;
  if (rawCompacted == null ||
      identical(rawCompacted, _kOmittedCompactedItem) ||
      (rawCompacted is List && rawCompacted.isEmpty)) {
    compactedMap = <String, Object?>{};
  } else if (rawCompacted is List) {
    compactedMap = <String, Object?>{compactedGraphKey: rawCompacted};
  } else if (rawCompacted is Map<String, Object?>) {
    compactedMap = rawCompacted;
  } else {
    compactedMap = <String, Object?>{};
  }

  if (compactedMap.isEmpty || !isNonEmptyContextValue(unwrappedContext)) {
    return ordered ? sortMapKeysShallow(compactedMap) : compactedMap;
  }

  final detachedContext = normalizeParsedJsonValue(unwrappedContext);
  final withContext = <String, Object?>{
    '@context': detachedContext,
    ...compactedMap,
  };
  return ordered ? sortMapKeysShallow(withContext) : withContext;
}

/// Returns `true` when [unwrappedContext] is neither `null`, an empty `Map`,
/// nor an empty `List` (`#t0001`, `#t0003`, `#t0039`, `#t0040`, `#t0046`,
/// `#t0051`).
bool isNonEmptyContextValue(Object? unwrappedContext) {
  if (unwrappedContext == null) {
    return false;
  }
  if (unwrappedContext is Map && unwrappedContext.isEmpty) {
    return false;
  }
  if (unwrappedContext is List && unwrappedContext.isEmpty) {
    return false;
  }
  return true;
}

/// Returns a new `Map<String, Object?>` with keys sorted by [compareCodePoints].
Map<String, Object?> sortMapKeysShallow(Map<String, Object?> map) {
  if (map.length <= 1) {
    return map;
  }
  final keys = map.keys.toList(growable: false)..sort(compareCodePoints);
  return <String, Object?>{
    for (var i = 0; i < keys.length; i++) keys[i]: map[keys[i]],
  };
}

/// Reorders [map]'s entries in place by [compareCodePoints] while preserving
/// map identity (used for container maps referenced from `@nest` or `result`).
void _sortMapInPlace(Map<String, Object?> map) {
  if (map.length <= 1) {
    return;
  }
  final sortedEntries = map.entries.toList(growable: false)
    ..sort((a, b) => compareCodePoints(a.key, b.key));
  map.clear();
  for (var i = 0; i < sortedEntries.length; i++) {
    final e = sortedEntries[i];
    map[e.key] = e.value;
  }
}

/// Base class for heap-allocated compaction frames on [CompactionStepper._stack].
sealed class _CompactFrame {}

/// Heap frame compacting a JSON array iteratively (W3C Section 6.1 Step 3).
final class _ArrayCompactFrame extends _CompactFrame {
  /// Active context inherited by each array item.
  final ActiveContext activeContext;

  /// Enclosing compacted property term, `'@reverse'`, `'@graph'`, or `null`.
  final String? activeProperty;

  /// Source expanded array elements.
  final List<dynamic> elements;

  /// Relative pointer segments leading to this array from its parent frame.
  final List<String> pointerSegments;

  /// Compacted non-omitted elements accumulated so far.
  final List<Object?> result = <Object?>[];

  /// Index of the next item in [elements] to compact.
  int index = 0;

  /// Current item index segment for cold-path JSON Pointer reconstruction.
  String? currentIndexSegment;

  /// Whether a child frame was pushed for `elements[index - 1]`.
  bool waitingForItem = false;

  /// Creates an array compaction frame.
  _ArrayCompactFrame({
    required this.activeContext,
    required this.activeProperty,
    required this.elements,
    required this.pointerSegments,
  });
}

/// Major execution phases of [_MapCompactFrame].
enum _MapCompactPhase {
  /// Steps 5–8 and 11 (rollback, property-scoped context, Value Compaction /
  /// `@container: @list` short-circuits, `typeScopedContext`, and `@type`-scoped
  /// contexts).
  contextAndShortCircuits,

  /// Steps 12–13 key and property-value item compaction loop.
  propertiesLoop,
}

/// Continuation tag recording which child frame [_MapCompactFrame] awaits.
enum _PendingCompactAction {
  /// No child compaction is pending.
  none,

  /// Awaiting compaction of `element['@preserve']` (Step 12.4.1).
  preserveValue,

  /// Awaiting compaction of `element['@reverse']` (Step 12.3.1).
  reverseMap,

  /// Awaiting compaction of `expandedItem` (Step 12.8.6).
  propertyItem,

  /// Awaiting single-`@id` re-compaction in `@container: @type`
  /// (Step 12.8.9.8.4).
  typeContainerSingleIdRecompact,
}

/// Heap frame compacting an expanded JSON-LD object across W3C Section 6.1
/// Steps 5–13.
final class _MapCompactFrame extends _CompactFrame {
  /// Working [ActiveContext] updated across Steps 5, 6, and 11.1.
  ActiveContext activeContext;

  /// Snapshot of [activeContext] captured after Steps 5 and 6 immediately
  /// before Step 11 (`#tc012`, `#tc014`, `#tc017`, `#tc018`).
  late ActiveContext typeScopedContext;

  /// Enclosing compacted property term, `'@reverse'`, or `null`.
  final String? activeProperty;

  /// Source expanded object being compacted.
  final Map<String, Object?> element;

  /// Whether [activeProperty] carried a local `@context` in the pre-Step-5
  /// [ActiveContext] (`#tc013`, `#tc019`).
  final bool hasPropertyScopedContext;

  /// Raw property-scoped `@context` payload captured before Step 5.
  final Object? propertyScopedContext;

  /// Defining context `baseUrl` for [propertyScopedContext] captured before
  /// Step 5.
  final Iri? propertyScopedBaseUrl;

  /// Relative pointer segments leading to [element] from its parent frame.
  final List<String> pointerSegments;

  /// Current major execution phase.
  _MapCompactPhase phase = _MapCompactPhase.contextAndShortCircuits;

  /// Whether Step 5 `previousContext` rollback has executed.
  bool appliedStep5 = false;

  /// Whether Step 6 property-scoped context gate has executed.
  bool appliedStep6 = false;

  /// Whether Steps 7, 8, and 11 preparation have executed.
  bool checkedStep7And8 = false;

  /// Ordered `@type` term definitions carrying scoped contexts for Step 11.1.
  final List<TermDefinition> pendingTypeScopedDefs = <TermDefinition>[];

  /// Next index in [pendingTypeScopedDefs] to evaluate.
  int typeScopeIdx = 0;

  /// Keys of [element] ordered for Step 12 iteration.
  List<String> keysToProcess = const <String>[];

  /// Next index in [keysToProcess].
  int keyIdx = 0;

  /// Current `expandedProperty` key being compacted in Step 12.
  String? currentExpandedProperty;

  /// Active Step 12.8 `expandedValue` item list, or `null`.
  List<Object?>? currentPropertyItems;

  /// Next item index in [currentPropertyItems].
  int currentItemIdx = 0;

  /// Current `expandedItem` awaiting Step 12.8.6 child completion.
  Object? currentExpandedItem;

  /// Current compacted `itemActiveProperty` for [currentExpandedItem].
  String? currentItemActiveProperty;

  /// Term definition for [currentItemActiveProperty], if any.
  TermDefinition? currentItemTermDef;

  /// Container mapping for [currentItemActiveProperty].
  Set<String> currentContainer = const <String>{};

  /// Target map (`result` or `result[nestTerm]`) for [currentExpandedItem].
  Map<String, Object?>? currentNestResult;

  /// `asArray` flag computed at Step 12.8.5 for [currentExpandedItem].
  bool currentAsArray = false;

  /// Pending child continuation action.
  _PendingCompactAction pendingAction = _PendingCompactAction.none;

  /// Saved container `mapObject` while awaiting Step 12.8.9.8.4 single-`@id`
  /// re-compaction.
  Map<String, Object?>? pendingTypeContainerMapObject;

  /// Saved extracted `@type` `mapKey` while awaiting Step 12.8.9.8.4.
  String? pendingTypeContainerMapKey;

  /// Saved `asArray` flag while awaiting Step 12.8.9.8.4.
  bool pendingTypeContainerAsArray = false;

  /// Extra relative pointer segments active on this frame for cold-path errors.
  List<String> currentPointerExtra = const <String>[];

  /// Accumulating compacted output map.
  final Map<String, Object?> result = <String, Object?>{};

  /// `@nest` sub-map keys created on [result] (allocated only when `ordered` is
  /// `true` or `@nest` is used; sorted in `_finalizeOrderedMapFrame`).
  final Set<String>? nestKeys = <String>{};

  /// Container `mapObject` instances created under [result] (sorted in place
  /// when `ordered` is `true`).
  final Set<Map<String, Object?>>? containerMaps =
      Set<Map<String, Object?>>.identity();

  /// Creates an expanded-map compaction frame.
  _MapCompactFrame({
    required this.activeContext,
    required this.activeProperty,
    required this.element,
    required this.hasPropertyScopedContext,
    required this.propertyScopedContext,
    required this.propertyScopedBaseUrl,
    required this.pointerSegments,
  });
}
