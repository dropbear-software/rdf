/// Resumable `O(1)`-stack W3C JSON-LD 1.1 Context Processing engine (W3C
/// JSON-LD 1.1 Processing Algorithms and API Sections 4.1, 4.2, and
/// context-time Section 5.2 IRI Expansion).
///
/// ### Heap-Frame Stack Architecture
///
/// Instead of recursing on the native Dart call stack (or duplicating logic
/// across sync and async pipelines), [ContextProcessingStepper] maintains an
/// explicit heap stack (`_stack`) of four frame kinds:
///
/// 1. [_ContextArrayFrame] — Iterates the normalized array of local context
///    items (W3C Section 4.1 Steps 4–5: `null` resets, remote IRI strings, and
///    inline context dictionaries) and debits [ContextEvaluationBudget] on exit.
/// 2. [_ContextDictFrame] — Evaluates a single inline or dereferenced context
///    dictionary across three phases ([_DictPhase.headerAndImport] for
///    `@version` and `@import`, [_DictPhase.directives] for `@base`, `@vocab`,
///    `@language`, `@direction`, `@propagate`, and `@protected`, and
///    [_DictPhase.termsLoop] for term definitions). Clones the incoming
///    [ActiveContext.terms] map via `Map.of` at most once per dictionary (and
///    skips copying altogether when zero terms are defined).
/// 3. [_TermDefFrame] — Executes W3C Section 4.2 Create Term Definition for one
///    term across eight resumable phases ([_TermPhase]). Whenever an IRI
///    dependency on another term in the same dictionary is discovered (`defined`
///    entry not yet `true`), pushes a sibling [_TermDefFrame] onto `_stack` and
///    resumes the current phase once the dependency finishes (`defined == false`
///    detects cycles with `JsonLdErrorCode.cyclicIriMapping`).
/// 4. [_ScopedErrorBarrierFrame] — Pushed immediately beneath speculative Step
///    21.3 scoped-context validation frames (`#tc032`–`#tc034`). If any nested
///    frame (including an async remote context load resumed via
///    [ContextProcessingStepper.resumeWithError]) throws a
///    [JsonLdProcessingException] other than `contextOverflow`,
///    `_routeProcessingException` unwinds `_stack` to the nearest barrier and
///    translates the failure into `JsonLdErrorCode.invalidScopedContext` while
///    allowing [JsonLdQuotaException] and caller-thrown `onWarning` exceptions
///    to escape unwrapped.
library;

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart' show BaseDirection, LanguageTag;

import '../exception.dart';
import '../iri/lax_iri_resolver.dart';
import '../json/json_parser.dart';
import '../loader/document_loader.dart';
import '../quotas.dart';
import 'active_context.dart';

/// Mutable per-operation context evaluation credit counter enforcing
/// `JsonLdQuotas.maxContextEvaluations` across all context gates of an
/// operation.
final class ContextEvaluationBudget {
  /// Maximum permitted credits, or `null` when uncapped.
  final int? maxCredits;

  /// Cumulative credits debited across this processor invocation.
  int _usedCredits = 0;

  /// Creates a per-operation context evaluation budget.
  ContextEvaluationBudget(this.maxCredits);

  /// Cumulative credits charged so far.
  int get usedCredits => _usedCredits;

  /// Debits `1 + ((clonedTermCount + definedTermCount) >> 6)` credits against
  /// [maxCredits].
  void debitEvaluation({
    required int clonedTermCount,
    required int definedTermCount,
    String? documentUrl,
  }) {
    final cost = 1 + ((clonedTermCount + definedTermCount) >> 6);
    final next = _usedCredits + cost;
    final limit = maxCredits;
    if (limit != null && next > limit) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxContextEvaluations,
        maxAllowed: limit,
        observed: next,
        documentUrl: documentUrl,
      );
    }
    _usedCredits = next;
  }
}

/// Outcome returned by a single synchronous `ContextProcessingStepper.step()`
/// slice.
sealed class ContextStepResult {
  const ContextStepResult();
}

/// Terminal outcome holding the completed immutable [ActiveContext].
final class ContextStepDone extends ContextStepResult {
  /// Resulting immutable active context.
  final ActiveContext activeContext;

  /// Creates a completed context-processing outcome.
  const ContextStepDone(this.activeContext);
}

/// Suspension request emitted on a [SessionContextCache] miss at Context
/// Processing Step 5.2 (remote string `@context`) or Step 5.6 (`@import`).
final class ContextStepYieldLoad extends ContextStepResult {
  /// Resolved remote context or `@import` IRI to dereference.
  final Iri url;

  /// Options to pass to `SyncDocumentLoader` / `AsyncDocumentLoader`.
  final LoadDocumentOptions options;

  /// Active remote-context chain for redacted error diagnostics.
  final List<String> contextChain;

  /// Creates a context-load suspension request.
  const ContextStepYieldLoad({
    required this.url,
    required this.options,
    required this.contextChain,
  });
}

/// Discriminator recording which W3C Section 4.1 remote-load site suspended
/// [ContextProcessingStepper].
enum _PendingLoadKind {
  /// Stepper is running or completed and is not awaiting a remote load.
  none,

  /// Suspended at Section 4.1 Step 5.2 awaiting a remote string `@context`.
  remoteContextStep5_2,

  /// Suspended at Section 4.1 Step 5.6 awaiting an `@import` context document.
  importContextStep5_6,
}

/// W3C JSON-LD 1.1 context-level directive keywords excluded from the term
/// definition loop (Section 4.1 Step 5.13).
const Set<String> _kContextReservedKeywords = <String>{
  '@base',
  '@direction',
  '@import',
  '@language',
  '@propagate',
  '@protected',
  '@version',
  '@vocab',
};

/// Recognized keys inside an expanded term-definition map (Section 4.2 Step 26).
const Set<String> _kAllowedTermDefKeys = <String>{
  '@id',
  '@reverse',
  '@container',
  '@context',
  '@direction',
  '@index',
  '@language',
  '@nest',
  '@prefix',
  '@protected',
  '@type',
};

/// Recognized keywords permitted inside `@container` mappings (Section 4.2
/// Step 19.1).
const Set<String> _kValidContainerKeywords = <String>{
  '@graph',
  '@id',
  '@index',
  '@language',
  '@list',
  '@set',
  '@type',
};

/// Resumable `O(1)`-native-call-stack state machine executing W3C JSON-LD 1.1
/// Context Processing (Section 4.1), Create Term Definition (Section 4.2), and
/// context-time IRI Expansion (Section 5.2).
///
/// Suspends strictly on [SessionContextCache] misses at Step 5.2 (remote string
/// `@context`) and Step 5.6 (`@import`), including mid-definition Step 21.3
/// speculative scoped-context validation (`#tc032`–`#tc034`), where a heap
/// error-barrier frame intercepts `JsonLdProcessingException` failures across
/// sync and async resumptions without catching `JsonLdQuotaException` or
/// caller-thrown `onWarning` exceptions.
final class ContextProcessingStepper {
  /// Active resource quotas for nesting depth, remote chain length, and IRI size.
  final JsonLdQuotas _quotas;

  /// Per-call cache deduplicating remote `@context` and `@import` loads.
  final SessionContextCache _sessionCache;

  /// Per-call term-weighted evaluation credit budget.
  final ContextEvaluationBudget _evalBudget;

  /// Optional callback notified on dropped/ignored keyword-like tokens or
  /// malformed BCP 47 `@language` tags.
  final JsonLdWarningCallback? _onWarning;

  /// Raw unescaped JSON Pointer segments inherited from an enclosing
  /// `ExpansionStepper` frame stack for cold-path error diagnostics.
  final List<String> _parentPointerPrefix;

  /// Explicit heap-allocated context-processing call stack (`O(1)` native stack).
  final List<_CtxHeapFrame> _stack = <_CtxHeapFrame>[];

  /// Suspension kind when awaiting a remote document load, or
  /// [_PendingLoadKind.none].
  _PendingLoadKind _pendingLoad = _PendingLoadKind.none;

  /// Target IRI currently being loaded while [_pendingLoad] is active.
  Iri? _pendingLoadIri;

  /// Final [ActiveContext] produced once the root [_ContextArrayFrame] pops.
  ActiveContext? _completedRootResult;

  /// Deferred processing exception captured during [resumeWithDocument] or
  /// [resumeWithError] to be routed through [_routeProcessingException] on the
  /// next [step] call.
  JsonLdProcessingException? _pendingError;

  /// Creates a resumable context-processing stepper initialized for a single
  /// top-level context evaluation gate.
  ContextProcessingStepper({
    required ActiveContext activeContext,
    required Object? localContext,
    required Iri? baseUrl,
    required this._quotas,
    required this._sessionCache,
    required ContextEvaluationBudget evaluationBudget,
    List<Iri> remoteContexts = const <Iri>[],
    bool overrideProtected = false,
    bool propagate = true,
    bool validateScopedContext = true,
    this._onWarning,
    this._parentPointerPrefix = const <String>[],
  }) : _evalBudget = evaluationBudget {
    _pushContextArrayFrame(
      activeContext: activeContext,
      localContext: localContext,
      baseUrl: baseUrl,
      remoteContexts: remoteContexts,
      scopedImportChain: const <Iri>[],
      overrideProtected: overrideProtected,
      propagate: propagate,
      validateScopedContext: validateScopedContext,
      isRemoteContext: remoteContexts.isNotEmpty,
    );
  }

  /// Convenience synchronous runner driving [ContextProcessingStepper] to
  /// completion with zero `Future` allocations.
  static ActiveContext runSync({
    required ActiveContext activeContext,
    required Object? localContext,
    required Iri? baseUrl,
    required SyncDocumentLoader documentLoader,
    required JsonLdQuotas quotas,
    required InputByteBudget byteBudget,
    required SessionContextCache sessionCache,
    required ContextEvaluationBudget evaluationBudget,
    bool overrideProtected = false,
    bool propagate = true,
    bool validateScopedContext = true,
    JsonLdWarningCallback? onWarning,
    List<String> parentPointerPrefix = const <String>[],
  }) {
    final stepper = ContextProcessingStepper(
      activeContext: activeContext,
      localContext: localContext,
      baseUrl: baseUrl,
      quotas: quotas,
      sessionCache: sessionCache,
      evaluationBudget: evaluationBudget,
      overrideProtected: overrideProtected,
      propagate: propagate,
      validateScopedContext: validateScopedContext,
      onWarning: onWarning,
      parentPointerPrefix: parentPointerPrefix,
    );
    while (true) {
      final res = stepper.step();
      if (res is ContextStepDone) {
        return res.activeContext;
      }
      final load = res as ContextStepYieldLoad;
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
        stepper.resumeWithError(e);
        continue;
      }
      stepper.resumeWithDocument(consumed.document, consumed.documentUrl);
    }
  }

  /// Convenience asynchronous runner driving [ContextProcessingStepper] across
  /// `AsyncDocumentLoader` suspensions.
  static Future<ActiveContext> runAsync({
    required ActiveContext activeContext,
    required Object? localContext,
    required Iri? baseUrl,
    required AsyncDocumentLoader documentLoader,
    required JsonLdQuotas quotas,
    required InputByteBudget byteBudget,
    required SessionContextCache sessionCache,
    required ContextEvaluationBudget evaluationBudget,
    bool overrideProtected = false,
    bool propagate = true,
    bool validateScopedContext = true,
    JsonLdWarningCallback? onWarning,
    List<String> parentPointerPrefix = const <String>[],
  }) async {
    final stepper = ContextProcessingStepper(
      activeContext: activeContext,
      localContext: localContext,
      baseUrl: baseUrl,
      quotas: quotas,
      sessionCache: sessionCache,
      evaluationBudget: evaluationBudget,
      overrideProtected: overrideProtected,
      propagate: propagate,
      validateScopedContext: validateScopedContext,
      onWarning: onWarning,
      parentPointerPrefix: parentPointerPrefix,
    );
    while (true) {
      final res = stepper.step();
      if (res is ContextStepDone) {
        return res.activeContext;
      }
      final load = res as ContextStepYieldLoad;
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
        stepper.resumeWithError(e);
        continue;
      }
      stepper.resumeWithDocument(consumed.document, consumed.documentUrl);
    }
  }

  /// Supplies the dereferenced document for the most recent
  /// [ContextStepYieldLoad] suspension and populates [SessionContextCache].
  void resumeWithDocument(Object? parsedDoc, Iri redirectedDocumentUrl) {
    final pendingKind = _pendingLoad;
    final targetIri = _pendingLoadIri;
    if (pendingKind == _PendingLoadKind.none || targetIri == null) {
      throw StateError('ContextProcessingStepper is not awaiting a document');
    }
    _pendingLoad = _PendingLoadKind.none;
    _pendingLoadIri = null;

    final cached = CachedRemoteContext(
      parsedDocument: parsedDoc,
      redirectedDocumentUrl: redirectedDocumentUrl,
    );
    _sessionCache.put(
      targetIri,
      LoadDocumentOptions.contextOptions.profile,
      cached,
    );

    try {
      if (pendingKind == _PendingLoadKind.remoteContextStep5_2) {
        final arrFrame = _stack.last as _ContextArrayFrame;
        final branchedChain = arrFrame.pendingBranchedRemoteContexts!;
        arrFrame.pendingBranchedRemoteContexts = null;
        _enterLoadedRemoteContext(
          arrFrame,
          cached,
          branchedRemoteContexts: branchedChain,
          requestIri: targetIri,
        );
      } else {
        final dictFrame = _stack.last as _ContextDictFrame;
        _applyLoadedImport(dictFrame, cached, targetIri);
      }
    } on JsonLdProcessingException catch (e) {
      _pendingError = e;
    }
  }

  /// Delivers a [JsonLdProcessingException] raised while dereferencing or
  /// parsing the most recent [ContextStepYieldLoad] target so any enclosing
  /// Step 21.3 scoped-context error-barrier frame can intercept it.
  void resumeWithError(JsonLdProcessingException error) {
    if (_pendingLoad == _PendingLoadKind.none) {
      throw StateError('ContextProcessingStepper is not awaiting a document');
    }
    _pendingLoad = _PendingLoadKind.none;
    _pendingLoadIri = null;
    _pendingError = error;
  }

  /// Advances the context-processing state machine until either completion
  /// ([ContextStepDone]) or an uncached remote load ([ContextStepYieldLoad]).
  ContextStepResult step() {
    if (_pendingLoad != _PendingLoadKind.none) {
      throw StateError(
        'Cannot call step() before resuming pending remote context load',
      );
    }

    while (true) {
      if (_pendingError != null) {
        final err = _pendingError!;
        _pendingError = null;
        _routeProcessingException(err);
        continue;
      }

      if (_stack.isEmpty) {
        return ContextStepDone(_completedRootResult!);
      }

      try {
        final top = _stack.last;
        if (top is _ContextArrayFrame) {
          final yieldReq = _stepArrayFrame(top);
          if (yieldReq != null) {
            return yieldReq;
          }
        } else if (top is _ContextDictFrame) {
          final yieldReq = _stepDictFrame(top);
          if (yieldReq != null) {
            return yieldReq;
          }
        } else if (top is _TermDefFrame) {
          _stepTermDefFrame(top);
        } else if (top is _ScopedErrorBarrierFrame) {
          // Normal completion of speculative Step 21.3 validation: pop barrier
          // and discard speculative `ActiveContext` result.
          _stack.removeLast();
        }
      } on JsonLdProcessingException catch (e) {
        _routeProcessingException(e);
      }
    }
  }

  /// Unwinds [_stack] to the nearest [_ScopedErrorBarrierFrame] on non-overflow
  /// [JsonLdProcessingException] failures, translating speculative Step 21.3
  /// scoped-context errors into `JsonLdErrorCode.invalidScopedContext`, or
  /// clears [_stack] and rethrows [err] when no barrier encloses the failure.
  void _routeProcessingException(JsonLdProcessingException err) {
    // Normative W3C `contextOverflow` always aborts the entire operation rather
    // than being masked as `invalidScopedContext`.
    if (err.code != JsonLdErrorCode.contextOverflow) {
      while (_stack.isNotEmpty) {
        final popped = _stack.removeLast();
        if (popped is _ScopedErrorBarrierFrame) {
          final termFrame = _stack.last as _TermDefFrame;
          final wrapped = _procError(
            JsonLdErrorCode.invalidScopedContext,
            message: 'Invalid scoped @context in term definition',
            offendingTerm: termFrame.term,
            documentUrl: popped.baseUrl?.value,
            contextChain: popped.remoteContexts,
            httpStatusCode: err.httpStatusCode,
            cause: err,
          );
          _routeProcessingException(wrapped);
          return;
        }
      }
    } else {
      _stack.clear();
    }
    throw err;
  }

  /// Enforces `maxNestingDepth`, snapshots `previousContext` when non-propagated
  /// (Section 4.1 Steps 2–3), normalizes [localContext] to an item list, and
  /// pushes a [_ContextArrayFrame] onto [_stack].
  void _pushContextArrayFrame({
    required ActiveContext activeContext,
    required Object? localContext,
    required Iri? baseUrl,
    required List<Iri> remoteContexts,
    required List<Iri> scopedImportChain,
    required bool overrideProtected,
    required bool propagate,
    required bool validateScopedContext,
    required bool isRemoteContext,
    String? pointerSegment,
  }) {
    final maxDepth = _quotas.maxNestingDepth;
    final nextDepth = _contextFrameDepth() + 1;
    if (maxDepth != null && nextDepth > maxDepth) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxNestingDepth,
        maxAllowed: maxDepth,
        observed: nextDepth,
        documentUrl: baseUrl?.value,
      );
    }

    // W3C §4.1 Step 2: inspect `localContext['@propagate']` ONLY when
    // `localContext is Map`, reading boolean values without throwing (deferring
    // `invalidPropagateValue` to Step 5.11 after `@version` and `@import`).
    var effectivePropagate = propagate;
    if (localContext is Map && localContext.containsKey('@propagate')) {
      final rawProp = localContext['@propagate'];
      if (rawProp is bool) {
        effectivePropagate = rawProp;
      }
    }

    // W3C §4.1 Step 3: if `!propagate` and `result.previousContext == null`,
    // snapshot `activeContext`.
    var initialResult = activeContext;
    if (!effectivePropagate && initialResult.previousContext == null) {
      initialResult = initialResult.withPreviousContextIfAbsent(activeContext);
    }

    final bool isArrayInput = localContext is List;
    final List<Object?> items = isArrayInput
        ? localContext
        : <Object?>[localContext];

    _stack.add(
      _ContextArrayFrame(
        inputActiveContext: activeContext,
        runningResult: initialResult,
        items: items,
        isArrayInput: isArrayInput,
        baseUrl: baseUrl,
        remoteContexts: remoteContexts,
        scopedImportChain: scopedImportChain,
        overrideProtected: overrideProtected,
        propagate: effectivePropagate,
        validateScopedContext: validateScopedContext,
        isRemoteContext: isRemoteContext,
        pointerSegment: pointerSegment,
      ),
    );
  }

  /// Advances one item of [frame] (W3C Section 4.1 Step 5: `null` resets,
  /// remote context strings, or inline context maps), returning a
  /// [ContextStepYieldLoad] only on an uncached Step 5.2 remote context miss.
  ContextStepYieldLoad? _stepArrayFrame(_ContextArrayFrame frame) {
    if (frame.index >= frame.items.length) {
      _evalBudget.debitEvaluation(
        clonedTermCount: frame.clonedTermCount,
        definedTermCount: frame.definedTermCount,
        documentUrl: frame.baseUrl?.value,
      );
      _stack.removeLast();
      _deliverCompletedContext(frame.runningResult);
      return null;
    }

    final idx = frame.index++;
    frame.currentElementIndex = frame.isArrayInput ? idx : null;
    final item = frame.items[idx];

    // Step 5.1: `context is null` -> context reset.
    if (item == null) {
      if (!frame.overrideProtected && frame.runningResult.hasProtectedTerms) {
        throw _procError(
          JsonLdErrorCode.invalidContextNullification,
          message: 'Cannot nullify active context containing @protected terms',
          documentUrl: frame.baseUrl?.value,
          contextChain: frame.remoteContexts,
        );
      }
      final preservedPrev = !frame.propagate
          ? (frame.runningResult.previousContext ?? frame.inputActiveContext)
          : null;
      frame.runningResult = frame.runningResult.resetForNull(
        originalBase: frame.inputActiveContext.originalBaseIri,
        preservedPreviousContext: preservedPrev,
      );
      return null;
    }

    // Step 5.2: `context is String` -> remote context dereference.
    if (item is String) {
      final resolvedIri = _resolveRemoteContextIri(
        item,
        baseUrl: frame.baseUrl,
        remoteContexts: frame.remoteContexts,
      );

      // Step 5.2.2: cycle short-circuit during speculative scoped validation
      // MUST run BEFORE Step 5.2.3 `maxRemoteContexts` check (`#t0126`/`#t0127`).
      if (!frame.validateScopedContext &&
          frame.remoteContexts.contains(resolvedIri)) {
        return null;
      }

      // Step 5.2.3: check per-chain `maxRemoteContexts` (`contextOverflow`).
      final maxChain = _quotas.maxRemoteContexts;
      if (maxChain != null && frame.remoteContexts.length >= maxChain) {
        throw _procError(
          JsonLdErrorCode.contextOverflow,
          message:
              'Remote context inclusion chain exceeded maxRemoteContexts ($maxChain)',
          documentUrl: resolvedIri.value,
          contextChain: frame.remoteContexts,
        );
      }

      final branchedChain = <Iri>[...frame.remoteContexts, resolvedIri];
      final cached = _sessionCache.lookup(
        resolvedIri,
        LoadDocumentOptions.contextOptions.profile,
      );
      if (cached != null) {
        _enterLoadedRemoteContext(
          frame,
          cached,
          branchedRemoteContexts: branchedChain,
          requestIri: resolvedIri,
        );
        return null;
      }

      _sessionCache.debitCacheMissLoad(resolvedIri);
      frame.pendingBranchedRemoteContexts = branchedChain;
      _pendingLoad = _PendingLoadKind.remoteContextStep5_2;
      _pendingLoadIri = resolvedIri;
      return ContextStepYieldLoad(
        url: resolvedIri,
        options: LoadDocumentOptions.contextOptions,
        contextChain: <String>[for (final u in branchedChain) u.value],
      );
    }

    // Step 5.3: `context` must be a `Map` (`invalidLocalContext`, `#ter06`).
    if (item is! Map<String, Object?>) {
      throw _procError(
        JsonLdErrorCode.invalidLocalContext,
        message:
            'Local @context entry must be null, a string IRI, or an object',
        documentUrl: frame.baseUrl?.value,
        contextChain: frame.remoteContexts,
      );
    }

    _stack.add(_ContextDictFrame(parentArray: frame, contextMap: item));
    return null;
  }

  /// Validates that a dereferenced Step 5.2 remote context document contains a
  /// top-level `@context` entry and pushes a nested [_ContextArrayFrame] using
  /// [CachedRemoteContext.redirectedDocumentUrl] as the new `baseUrl`.
  void _enterLoadedRemoteContext(
    _ContextArrayFrame parentFrame,
    CachedRemoteContext cached, {
    required List<Iri> branchedRemoteContexts,
    required Iri requestIri,
  }) {
    final doc = cached.parsedDocument;
    if (doc is! Map<String, Object?> || !doc.containsKey('@context')) {
      throw _procError(
        JsonLdErrorCode.invalidRemoteContext,
        message: 'Dereferenced remote context document has no top-level @context map entry',
        documentUrl: requestIri.value,
        contextChain: branchedRemoteContexts,
      );
    }
    _pushContextArrayFrame(
      activeContext: parentFrame.runningResult,
      localContext: doc['@context'],
      baseUrl: cached.redirectedDocumentUrl,
      remoteContexts: branchedRemoteContexts,
      scopedImportChain: parentFrame.scopedImportChain,
      overrideProtected: false,
      propagate: true,
      validateScopedContext: parentFrame.validateScopedContext,
      isRemoteContext: true,
    );
  }

  /// Advances one phase of a context dictionary [frame] (W3C Section 4.1 Steps
  /// 5.5–5.14), returning a [ContextStepYieldLoad] only on an uncached Step 5.6
  /// `@import` miss.
  ContextStepYieldLoad? _stepDictFrame(_ContextDictFrame frame) {
    final parent = frame.parentArray;
    final map = frame.contextMap;

    switch (frame.phase) {
      case _DictPhase.headerAndImport:
        frame.resultBeforeMap = parent.runningResult;

        // Step 5.5: `@version` must be strictly numeric `1.1` (`#tep03`).
        if (map.containsKey('@version')) {
          final ver = map['@version'];
          if (ver is! num || ver is bool || ver != 1.1) {
            throw _procError(
              JsonLdErrorCode.invalidVersionValue,
              message: 'JSON-LD 1.1 @version in @context must be numeric 1.1',
              offendingTerm: '@version',
              documentUrl: parent.baseUrl?.value,
              contextChain: parent.remoteContexts,
              extraSegment: '@version',
            );
          }
        }

        // Step 5.6: `@import`.
        if (map.containsKey('@import')) {
          if (frame.hasAppliedImport) {
            throw _procError(
              JsonLdErrorCode.invalidContextEntry,
              message: '@import is not permitted inside an imported context',
              offendingTerm: '@import',
              documentUrl: parent.baseUrl?.value,
              contextChain: parent.remoteContexts,
              extraSegment: '@import',
            );
          }
          final rawImport = map['@import'];
          if (rawImport is! String) {
            throw _procError(
              JsonLdErrorCode.invalidImportValue,
              message: '@import value must be a string IRI',
              offendingTerm: '@import',
              documentUrl: parent.baseUrl?.value,
              contextChain: parent.remoteContexts,
              extraSegment: '@import',
            );
          }

          final importIri = _resolveRemoteContextIri(
            rawImport,
            baseUrl: parent.baseUrl,
            remoteContexts: parent.remoteContexts,
          );

          // Cycle break on repeated `@import` inside speculative Step 21.3:
          // `continue` past the entire importing dictionary (`docs/designs/jsonld.md` §3).
          if (!parent.validateScopedContext &&
              parent.scopedImportChain.contains(importIri)) {
            _stack.removeLast();
            return null;
          }

          final maxChain = _quotas.maxRemoteContexts;
          if (maxChain != null && parent.remoteContexts.length >= maxChain) {
            throw _procError(
              JsonLdErrorCode.contextOverflow,
              message:
                  '@import inclusion chain exceeded maxRemoteContexts ($maxChain)',
              documentUrl: importIri.value,
              contextChain: parent.remoteContexts,
            );
          }

          frame.effectiveRemoteContexts = <Iri>[
            ...parent.remoteContexts,
            importIri,
          ];
          if (!parent.validateScopedContext) {
            frame.effectiveScopedImportChain = <Iri>[
              ...parent.scopedImportChain,
              importIri,
            ];
          }

          final cached = _sessionCache.lookup(
            importIri,
            LoadDocumentOptions.contextOptions.profile,
          );
          if (cached != null) {
            _applyLoadedImport(frame, cached, importIri);
            return null;
          }

          _sessionCache.debitCacheMissLoad(importIri);
          _pendingLoad = _PendingLoadKind.importContextStep5_6;
          _pendingLoadIri = importIri;
          return ContextStepYieldLoad(
            url: importIri,
            options: LoadDocumentOptions.contextOptions,
            contextChain: <String>[
              for (final u in frame.effectiveRemoteContexts) u.value,
            ],
          );
        }

        frame.phase = _DictPhase.directives;
        return null;

      case _DictPhase.directives:
        // Step 5.7: `@base` (ignored inside dereferenced remote contexts).
        if (map.containsKey('@base') && !parent.isRemoteContext) {
          frame.appliedExplicitBase = true;
          final rawBase = map['@base'];
          if (rawBase == null) {
            frame.workingBaseIri = null;
          } else if (rawBase is String) {
            if (hasIriScheme(rawBase)) {
              checkExpandedIriLength(
                rawBase,
                _quotas.maxExpandedIriLength,
                documentUrl: parent.baseUrl?.value,
              );
              frame.workingBaseIri = rawBase;
            } else if (frame.workingBaseIri != null &&
                hasIriScheme(frame.workingBaseIri!)) {
              final resolved = resolveLaxIri(frame.workingBaseIri, rawBase);
              checkExpandedIriLength(
                resolved,
                _quotas.maxExpandedIriLength,
                documentUrl: parent.baseUrl?.value,
              );
              frame.workingBaseIri = resolved;
            } else {
              throw _procError(
                JsonLdErrorCode.invalidBaseIri,
                message: 'Relative @base cannot be resolved when active base IRI is null',
                offendingTerm: '@base',
                documentUrl: parent.baseUrl?.value,
                contextChain: frame.effectiveRemoteContexts,
                extraSegment: '@base',
              );
            }
          } else {
            throw _procError(
              JsonLdErrorCode.invalidBaseIri,
              message: '@base value must be a string IRI or null',
              offendingTerm: '@base',
              documentUrl: parent.baseUrl?.value,
              contextChain: frame.effectiveRemoteContexts,
              extraSegment: '@base',
            );
          }
        }

        // Step 5.8: `@vocab`.
        if (map.containsKey('@vocab')) {
          final rawVocab = map['@vocab'];
          if (rawVocab == null) {
            frame.workingVocabMapping = null;
          } else if (rawVocab is String) {
            // Note: `@vocab` is evaluated BEFORE `defined` / local terms in Step
            // 5.12–5.13 (`localContext: null, defined: null` against running
            // `result`, `#t0111`, `#t0112`, `#t0124`, `#t0125`, `#t0092`).
            if (!isJsonLdKeyword(rawVocab) && hasKeywordForm(rawVocab)) {
              throw _procError(
                JsonLdErrorCode.invalidVocabMapping,
                message: '@vocab cannot use a keyword-like "@..." form',
                offendingTerm: '@vocab',
                documentUrl: parent.baseUrl?.value,
                contextChain: frame.effectiveRemoteContexts,
                extraSegment: '@vocab',
              );
            }
            final expandedVocab = expandIriWithTerms(
              rawVocab,
              terms: frame.currentTermsView,
              baseIri: frame.workingBaseIri,
              vocabMapping: frame.workingVocabMapping,
              documentRelative: true,
              vocab: true,
              maxExpandedIriLength: _quotas.maxExpandedIriLength,
              onWarning: _onWarning,
              documentUrl: parent.baseUrl?.value,
            );
            if (expandedVocab == null ||
                (!hasIriScheme(expandedVocab) &&
                    !expandedVocab.startsWith('_:'))) {
              throw _procError(
                JsonLdErrorCode.invalidVocabMapping,
                message:
                    '@vocab must expand to an IRI or blank node identifier',
                offendingTerm: '@vocab',
                documentUrl: parent.baseUrl?.value,
                contextChain: frame.effectiveRemoteContexts,
                extraSegment: '@vocab',
              );
            }
            frame.workingVocabMapping = expandedVocab;
          } else {
            throw _procError(
              JsonLdErrorCode.invalidVocabMapping,
              message: '@vocab value must be a string or null',
              offendingTerm: '@vocab',
              documentUrl: parent.baseUrl?.value,
              contextChain: frame.effectiveRemoteContexts,
              extraSegment: '@vocab',
            );
          }
        }

        // Step 5.9: `@language`.
        if (map.containsKey('@language')) {
          final rawLang = map['@language'];
          if (rawLang == null) {
            frame.workingDefaultLanguage = null;
          } else if (rawLang is String) {
            if (LanguageTag.tryParse(rawLang) == null) {
              _onWarning?.call(
                buildStructuredRefWarning(
                  kind: JsonLdWarningKind.malformedLanguageTagDropped,
                  prefix: 'Context @language is not a well-formed BCP 47 tag',
                  rawReference: rawLang,
                ),
              );
            }
            frame.workingDefaultLanguage = rawLang;
          } else {
            throw _procError(
              JsonLdErrorCode.invalidDefaultLanguage,
              message: '@language in @context must be a string or null',
              offendingTerm: '@language',
              documentUrl: parent.baseUrl?.value,
              contextChain: frame.effectiveRemoteContexts,
              extraSegment: '@language',
            );
          }
        }

        // Step 5.10: `@direction`.
        if (map.containsKey('@direction')) {
          final rawDir = map['@direction'];
          if (rawDir == null) {
            frame.workingDefaultDirection = null;
          } else if (rawDir is String) {
            final parsedDir = BaseDirection.tryParse(rawDir);
            if (parsedDir == null) {
              throw _procError(
                JsonLdErrorCode.invalidBaseDirection,
                message: '@direction in @context must be "ltr", "rtl", or null',
                offendingTerm: '@direction',
                documentUrl: parent.baseUrl?.value,
                contextChain: frame.effectiveRemoteContexts,
                extraSegment: '@direction',
              );
            }
            frame.workingDefaultDirection = parsedDir;
          } else {
            throw _procError(
              JsonLdErrorCode.invalidBaseDirection,
              message: '@direction in @context must be "ltr", "rtl", or null',
              offendingTerm: '@direction',
              documentUrl: parent.baseUrl?.value,
              contextChain: frame.effectiveRemoteContexts,
              extraSegment: '@direction',
            );
          }
        }

        // Step 5.11: `@propagate`.
        if (map.containsKey('@propagate')) {
          final rawProp = map['@propagate'];
          if (rawProp is! bool) {
            throw _procError(
              JsonLdErrorCode.invalidPropagateValue,
              message: '@propagate in @context must be a boolean',
              offendingTerm: '@propagate',
              documentUrl: parent.baseUrl?.value,
              contextChain: frame.effectiveRemoteContexts,
              extraSegment: '@propagate',
            );
          }
          if (!rawProp && frame.workingPreviousContext == null) {
            frame.workingPreviousContext = frame.resultBeforeMap;
          }
        }

        // Context-wide `@protected` default validation.
        if (map.containsKey('@protected')) {
          final rawProt = map['@protected'];
          if (rawProt is! bool) {
            throw _procError(
              JsonLdErrorCode.invalidProtectedValue,
              message: '@protected in @context must be a boolean',
              offendingTerm: '@protected',
              documentUrl: parent.baseUrl?.value,
              contextChain: frame.effectiveRemoteContexts,
              extraSegment: '@protected',
            );
          }
          frame.contextProtectedDefault = rawProt;
        }

        // Collect non-directive term keys:
        for (final key in map.keys) {
          if (!_kContextReservedKeywords.contains(key)) {
            frame.termKeys.add(key);
          }
        }
        if (frame.termKeys.isNotEmpty) {
          frame.ensureMutableTermsCloned();
        }
        frame.phase = _DictPhase.termsLoop;
        return null;

      case _DictPhase.termsLoop:
        while (frame.termIndex < frame.termKeys.length) {
          final term = frame.termKeys[frame.termIndex++];
          if (frame.defined[term] == true) {
            continue;
          }
          _stack.add(_TermDefFrame(dictFrame: frame, term: term));
          return null;
        }

        // Finalize immutable `ActiveContext` for this context dictionary:
        final finalTerms = frame.mutableTerms != null
            ? Map<String, TermDefinition>.unmodifiable(frame.mutableTerms!)
            : frame.initialTerms;
        final hasProtected = frame.mutableTerms != null
            ? finalTerms.values.any((d) => d.protectedFlag)
            : parent.runningResult.hasProtectedTerms;

        parent.runningResult = ActiveContext(
          baseIri: frame.workingBaseIri,
          originalBaseIri: parent.runningResult.originalBaseIri,
          vocabMapping: frame.workingVocabMapping,
          defaultLanguage: frame.workingDefaultLanguage,
          defaultBaseDirection: frame.workingDefaultDirection,
          previousContext: frame.workingPreviousContext,
          terms: finalTerms,
          hasProtectedTerms: hasProtected,
          baseDisposition: frame.appliedExplicitBase
              ? ContextBaseDisposition.setExplicitly
              : frame.resultBeforeMap.baseDisposition,
        );
        _stack.removeLast();
        return null;
    }
  }

  /// Validates a dereferenced Step 5.6 `@import` context document and merges
  /// its `@context` entries underneath [frame]'s local entries (giving local
  /// keys precedence over imported keys per W3C Section 4.1 Step 5.6.8).
  void _applyLoadedImport(
    _ContextDictFrame frame,
    CachedRemoteContext cached,
    Iri importIri,
  ) {
    final doc = cached.parsedDocument;
    if (doc is! Map<String, Object?> || !doc.containsKey('@context')) {
      throw _procError(
        JsonLdErrorCode.invalidRemoteContext,
        message: 'Imported context document lacks a top-level @context map',
        documentUrl: importIri.value,
        contextChain: frame.effectiveRemoteContexts,
      );
    }
    final importCtx = doc['@context'];
    if (importCtx is! Map<String, Object?>) {
      throw _procError(
        JsonLdErrorCode.invalidRemoteContext,
        message: '@import target @context must be a single context object',
        documentUrl: importIri.value,
        contextChain: frame.effectiveRemoteContexts,
      );
    }
    if (importCtx.containsKey('@import')) {
      throw _procError(
        JsonLdErrorCode.invalidContextEntry,
        message: 'Imported context cannot itself contain @import',
        offendingTerm: '@import',
        documentUrl: importIri.value,
        contextChain: frame.effectiveRemoteContexts,
      );
    }

    final merged = <String, Object?>{...importCtx};
    for (final entry in frame.contextMap.entries) {
      if (entry.key != '@import') {
        merged[entry.key] = entry.value;
      }
    }
    frame.contextMap = merged;
    frame.hasAppliedImport = true;
    // Re-run Step 5.5 `@version` check in case the imported context introduced
    // an invalid `@version`.
    frame.phase = _DictPhase.headerAndImport;
  }

  /// Executes W3C Section 4.2 Create Term Definition iteratively across
  /// [_TermPhase] transitions for [tf].
  ///
  /// Returns to the outer [step] loop whenever a dependent term frame or a
  /// speculative Step 21.3 scoped-context validation frame is pushed onto
  /// [_stack].
  void _stepTermDefFrame(_TermDefFrame tf) {
    final dict = tf.dictFrame;
    final parent = dict.parentArray;
    final term = tf.term;

    phaseLoop:
    while (true) {
      switch (tf.phase) {
        case _TermPhase.start:
          final existingState = dict.defined[term];
          if (existingState == true) {
            _stack.removeLast();
            return;
          }
          if (existingState == false) {
            throw _procError(
              JsonLdErrorCode.cyclicIriMapping,
              message: 'Cyclic IRI mapping detected while defining term',
              offendingTerm: term,
              documentUrl: parent.baseUrl?.value,
              contextChain: dict.effectiveRemoteContexts,
            );
          }

          // Step 2: empty term `""` -> `invalidTermDefinition` (`#ter52`).
          if (term.isEmpty) {
            throw _procError(
              JsonLdErrorCode.invalidTermDefinition,
              message: 'Term name in @context cannot be the empty string',
              documentUrl: parent.baseUrl?.value,
              contextChain: dict.effectiveRemoteContexts,
            );
          }
          dict.defined[term] = false;
          parent.definedTermCount++;

          final rawVal = dict.contextMap[term];

          // Step 4: `term == '@type'` in JSON-LD 1.1 permits only a map with
          // `@container: '@set'` and/or `@protected`.
          if (term == '@type') {
            if (rawVal is! Map<String, Object?> || rawVal.isEmpty) {
              throw _procError(
                JsonLdErrorCode.keywordRedefinition,
                message: '@type in @context may only specify @container: @set and/or @protected',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            for (final k in rawVal.keys) {
              if (k != '@container' && k != '@protected') {
                throw _procError(
                  JsonLdErrorCode.keywordRedefinition,
                  message: 'Invalid entry in @type context definition',
                  offendingTerm: term,
                  documentUrl: parent.baseUrl?.value,
                  contextChain: dict.effectiveRemoteContexts,
                );
              }
            }
            if (rawVal.containsKey('@container') &&
                rawVal['@container'] != '@set') {
              throw _procError(
                JsonLdErrorCode.keywordRedefinition,
                message: '@type @container must be "@set"',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
          } else {
            // Step 5: other recognized keywords cannot be redefined (`#ter56`),
            // whereas unknown `"@"1*ALPHA` forms warn and return (`#tpr34`/`#tpr35`).
            if (isJsonLdKeyword(term)) {
              throw _procError(
                JsonLdErrorCode.keywordRedefinition,
                message: 'JSON-LD keywords cannot be redefined in @context',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            if (hasKeywordForm(term)) {
              dict.defined[term] = true;
              _onWarning?.call(
                buildStructuredRefWarning(
                  kind: JsonLdWarningKind.keywordFormIgnored,
                  prefix: 'Ignored unrecognized keyword-like context term',
                  rawReference: term,
                ),
              );
              _stack.removeLast();
              return;
            }
          }

          // Step 6: remove any existing definition from working terms while
          // saving `previousDefinition` for Step 26 `@protected` validation.
          final mutableTerms = dict.ensureMutableTermsCloned();
          tf.previousDefinition = mutableTerms.remove(term);

          // Steps 7–9: normalize `null`, `String` (`simpleTerm = true`), or `Map`.
          if (rawVal == null) {
            tf.valueMap = const <String, Object?>{'@id': null};
            tf.simpleTerm = false;
          } else if (rawVal is String) {
            tf.valueMap = <String, Object?>{'@id': rawVal};
            tf.simpleTerm = true;
          } else if (rawVal is Map<String, Object?>) {
            tf.valueMap = rawVal;
            tf.simpleTerm = false;
          } else {
            throw _procError(
              JsonLdErrorCode.invalidTermDefinition,
              message: 'Term definition must be null, a string, or a map',
              offendingTerm: term,
              documentUrl: parent.baseUrl?.value,
              contextChain: dict.effectiveRemoteContexts,
            );
          }

          // Steps 10–11: `@protected`.
          tf.protectedFlag = dict.contextProtectedDefault;
          if (tf.valueMap.containsKey('@protected')) {
            final prot = tf.valueMap['@protected'];
            if (prot is! bool) {
              throw _procError(
                JsonLdErrorCode.invalidProtectedValue,
                message: '@protected in term definition must be a boolean',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            tf.protectedFlag = prot;
          }

          tf.phase = _TermPhase.typeMapping;
          continue phaseLoop;

        case _TermPhase.typeMapping:
          // Step 12: `@type`.
          if (tf.valueMap.containsKey('@type')) {
            final rawType = tf.valueMap['@type'];
            if (rawType is! String) {
              throw _procError(
                JsonLdErrorCode.invalidTypeMapping,
                message: 'Term @type mapping must be a string',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            final dep = dict.findPendingIriDependency(rawType, vocab: true);
            if (dep != null) {
              _stack.add(_TermDefFrame(dictFrame: dict, term: dep));
              return;
            }
            final expandedType = dict.expandIriInWorkingContext(
              rawType,
              vocab: true,
              documentRelative: false,
              maxExpandedIriLength: _quotas.maxExpandedIriLength,
              onWarning: _onWarning,
            );
            final isAllowedKeyword =
                expandedType == '@id' ||
                expandedType == '@vocab' ||
                expandedType == '@json' ||
                expandedType == '@none';
            if (expandedType == null ||
                (!isAllowedKeyword && Iri.tryParse(expandedType) == null)) {
              throw _procError(
                JsonLdErrorCode.invalidTypeMapping,
                message: 'Term @type must expand to @id, @vocab, @json, @none, or a valid IRI',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            tf.typeMapping = expandedType;
          }
          tf.phase = _TermPhase.reverseOrId;
          continue phaseLoop;

        case _TermPhase.reverseOrId:
          // Step 13: `@reverse`.
          if (tf.valueMap.containsKey('@reverse')) {
            if (tf.valueMap.containsKey('@id') ||
                tf.valueMap.containsKey('@nest')) {
              throw _procError(
                JsonLdErrorCode.invalidReverseProperty,
                message: '@reverse term definition cannot include @id or @nest',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            final rawRev = tf.valueMap['@reverse'];
            if (rawRev is! String) {
              throw _procError(
                JsonLdErrorCode.invalidIriMapping,
                message: '@reverse value must be a string IRI',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            if (!isJsonLdKeyword(rawRev) && hasKeywordForm(rawRev)) {
              dict.defined[term] = true;
              _onWarning?.call(
                buildStructuredRefWarning(
                  kind: JsonLdWarningKind.keywordFormIgnored,
                  prefix: 'Ignored unrecognized keyword-like @reverse mapping',
                  rawReference: rawRev,
                ),
              );
              _stack.removeLast();
              return;
            }
            final dep = dict.findPendingIriDependency(rawRev, vocab: true);
            if (dep != null) {
              _stack.add(_TermDefFrame(dictFrame: dict, term: dep));
              return;
            }
            final expandedRev = dict.expandIriInWorkingContext(
              rawRev,
              vocab: true,
              documentRelative: false,
              maxExpandedIriLength: _quotas.maxExpandedIriLength,
              onWarning: _onWarning,
            );
            if (expandedRev == null ||
                isJsonLdKeyword(expandedRev) ||
                (!_isReverseOrIdIriOrBlankNode(expandedRev))) {
              throw _procError(
                JsonLdErrorCode.invalidIriMapping,
                message: '@reverse must expand to an absolute IRI or blank node identifier',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            tf.iriMapping = expandedRev;
            if (tf.valueMap.containsKey('@container')) {
              final cVal = tf.valueMap['@container'];
              if (cVal == null) {
                tf.containerMapping = const <String>{};
              } else if (cVal == '@set' || cVal == '@index') {
                tf.containerMapping = <String>{cVal as String};
              } else {
                throw _procError(
                  JsonLdErrorCode.invalidReverseProperty,
                  message: '@reverse properties only support @set, @index, or null @container',
                  offendingTerm: term,
                  documentUrl: parent.baseUrl?.value,
                  contextChain: dict.effectiveRemoteContexts,
                );
              }
            }
            tf.reverseProperty = true;
            // Per W3C Step 13.7 erratum (`#t0131`), skip Step 19 and continue
            // through Steps 20–28!
            tf.phase = _TermPhase.indexAndScopedContext;
            continue phaseLoop;
          }

          // Step 14: explicit `@id` different from `term`.
          if (tf.valueMap.containsKey('@id') && tf.valueMap['@id'] != term) {
            final rawId = tf.valueMap['@id'];
            if (rawId == null) {
              tf.iriMapping = null;
              tf.phase = _TermPhase.containerMapping;
              continue phaseLoop;
            }
            if (rawId is! String) {
              throw _procError(
                JsonLdErrorCode.invalidIriMapping,
                message: 'Term @id mapping must be a string or null',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            if (!isJsonLdKeyword(rawId) && hasKeywordForm(rawId)) {
              dict.defined[term] = true;
              _onWarning?.call(
                buildStructuredRefWarning(
                  kind: JsonLdWarningKind.keywordFormIgnored,
                  prefix: 'Ignored unrecognized keyword-like @id mapping',
                  rawReference: rawId,
                ),
              );
              _stack.removeLast();
              return;
            }
            final dep = dict.findPendingIriDependency(rawId, vocab: true);
            if (dep != null) {
              _stack.add(_TermDefFrame(dictFrame: dict, term: dep));
              return;
            }
            final expandedId = dict.expandIriInWorkingContext(
              rawId,
              vocab: true,
              documentRelative: false,
              maxExpandedIriLength: _quotas.maxExpandedIriLength,
              onWarning: _onWarning,
            );
            if (expandedId == '@context') {
              throw _procError(
                JsonLdErrorCode.invalidKeywordAlias,
                message: '@context cannot be aliased',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            if (expandedId == null ||
                (!isJsonLdKeyword(expandedId) &&
                    !_isReverseOrIdIriOrBlankNode(expandedId))) {
              throw _procError(
                JsonLdErrorCode.invalidIriMapping,
                message: 'Term @id must expand to a keyword, IRI, or blank node identifier',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            tf.iriMapping = expandedId;
            tf.phase = _TermPhase.validateTermColonOrSlash;
            continue phaseLoop;
          }

          tf.phase = _TermPhase.implicitTermIri;
          continue phaseLoop;

        case _TermPhase.validateTermColonOrSlash:
          // Step 14.2.4: if `term` has `:` anywhere other than first/last char,
          // or contains `/` anywhere:
          final hasInteriorColon = _hasInteriorColon(term);
          final hasSlash = term.contains('/');
          if (hasInteriorColon || hasSlash) {
            dict.defined[term] = true;
            final dep = dict.findPendingIriDependency(term, vocab: true);
            if (dep != null) {
              _stack.add(_TermDefFrame(dictFrame: dict, term: dep));
              return;
            }
            final expandedTerm = dict.expandIriInWorkingContext(
              term,
              vocab: true,
              documentRelative: false,
              maxExpandedIriLength: _quotas.maxExpandedIriLength,
              onWarning: _onWarning,
            );
            if (expandedTerm != tf.iriMapping) {
              throw _procError(
                JsonLdErrorCode.invalidIriMapping,
                message: 'Compact/relative term expansion conflicts with explicit @id mapping',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
          }

          // Step 14.2.5: automatic `prefixFlag = true` on simple terms ending in
          // RFC 3986 `gen-delims` (`:/?#[]@`) or starting with `_:`.
          if (!term.contains(':') &&
              !hasSlash &&
              tf.simpleTerm &&
              tf.iriMapping != null &&
              _isAutoPrefixTarget(tf.iriMapping!)) {
            tf.prefixFlag = true;
          }
          tf.phase = _TermPhase.containerMapping;
          continue phaseLoop;

        case _TermPhase.implicitTermIri:
          // Step 15: `term` contains `:` anywhere after the first character.
          final colonIdx = term.indexOf(':');
          if (colonIdx >= 1) {
            final prefix = term.substring(0, colonIdx);
            final suffix = term.substring(colonIdx + 1);
            final isCompactCandidate =
                prefix != '_' && !suffix.startsWith('//');
            if (isCompactCandidate &&
                dict.contextMap.containsKey(prefix) &&
                dict.defined[prefix] != true) {
              _stack.add(_TermDefFrame(dictFrame: dict, term: prefix));
              return;
            }
            final prefixDef = isCompactCandidate
                ? dict.currentTermsView[prefix]
                : null;
            if (prefixDef != null && prefixDef.iriMapping != null) {
              final combined = '${prefixDef.iriMapping!}$suffix';
              checkExpandedIriLength(
                combined,
                _quotas.maxExpandedIriLength,
                documentUrl: parent.baseUrl?.value,
              );
              tf.iriMapping = combined;
            } else {
              checkExpandedIriLength(
                term,
                _quotas.maxExpandedIriLength,
                documentUrl: parent.baseUrl?.value,
              );
              tf.iriMapping = term;
            }
            tf.phase = _TermPhase.containerMapping;
            continue;
          }

          // Step 16: `term` contains `/` (note: W3C §4.2 Step 16 invokes
          // `IRI expanding` with `localContext: null, defined: null` so `term`
          // does not trigger a self-dependency cycle while `defined[term]` is
          // `false`, `#ter49`).
          if (term.contains('/')) {
            final expandedSlash = dict.expandIriInWorkingContext(
              term,
              vocab: true,
              documentRelative: false,
              maxExpandedIriLength: _quotas.maxExpandedIriLength,
              onWarning: _onWarning,
            );
            if (expandedSlash == null || !hasIriScheme(expandedSlash)) {
              throw _procError(
                JsonLdErrorCode.invalidIriMapping,
                message: 'Relative slash-bearing term did not expand to an IRI',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            tf.iriMapping = expandedSlash;
            tf.phase = _TermPhase.containerMapping;
            continue;
          }

          // Step 17: `term == '@type'`.
          if (term == '@type') {
            tf.iriMapping = '@type';
            tf.phase = _TermPhase.containerMapping;
            continue;
          }

          // Step 18: concatenate with `@vocab`.
          if (dict.workingVocabMapping == null) {
            throw _procError(
              JsonLdErrorCode.invalidIriMapping,
              message:
                  'Term lacks @id mapping and active context has no @vocab',
              offendingTerm: term,
              documentUrl: parent.baseUrl?.value,
              contextChain: dict.effectiveRemoteContexts,
            );
          }
          final vocabIri = '${dict.workingVocabMapping!}$term';
          checkExpandedIriLength(
            vocabIri,
            _quotas.maxExpandedIriLength,
            documentUrl: parent.baseUrl?.value,
          );
          tf.iriMapping = vocabIri;
          tf.phase = _TermPhase.containerMapping;
          continue phaseLoop;

        case _TermPhase.containerMapping:
          // Step 19: `@container` (skipped for `@reverse`, which handled it in Step 13.5).
          if (tf.valueMap.containsKey('@container')) {
            tf.containerMapping = _parseAndValidateContainerMapping(
              tf.valueMap['@container'],
              term: term,
              baseUrl: parent.baseUrl,
              contextChain: dict.effectiveRemoteContexts,
            );
            if (tf.containerMapping.contains('@type')) {
              tf.typeMapping ??= '@id';
              if (tf.typeMapping != '@id' && tf.typeMapping != '@vocab') {
                throw _procError(
                  JsonLdErrorCode.invalidTypeMapping,
                  message: '@container: @type requires @type mapping to be @id or @vocab',
                  offendingTerm: term,
                  documentUrl: parent.baseUrl?.value,
                  contextChain: dict.effectiveRemoteContexts,
                );
              }
            }
          }
          tf.phase = _TermPhase.indexAndScopedContext;
          continue phaseLoop;

        case _TermPhase.indexAndScopedContext:
          // Step 20: `@index` property-based indexing (`#tpi01`–`#tpi11`).
          if (!tf.indexChecked) {
            tf.indexChecked = true;
            if (tf.valueMap.containsKey('@index')) {
              if (!tf.containerMapping.contains('@index')) {
                throw _procError(
                  JsonLdErrorCode.invalidTermDefinition,
                  message: '@index in term definition requires @container to include @index',
                  offendingTerm: term,
                  documentUrl: parent.baseUrl?.value,
                  contextChain: dict.effectiveRemoteContexts,
                );
              }
              final rawIdx = tf.valueMap['@index'];
              if (rawIdx is! String) {
                throw _procError(
                  JsonLdErrorCode.invalidTermDefinition,
                  message: '@index in term definition must be a string',
                  offendingTerm: term,
                  documentUrl: parent.baseUrl?.value,
                  contextChain: dict.effectiveRemoteContexts,
                );
              }
              final dep = dict.findPendingIriDependency(rawIdx, vocab: true);
              if (dep != null) {
                tf.indexChecked = false;
                _stack.add(_TermDefFrame(dictFrame: dict, term: dep));
                return;
              }
              final expandedIdx = dict.expandIriInWorkingContext(
                rawIdx,
                vocab: true,
                documentRelative: false,
                maxExpandedIriLength: _quotas.maxExpandedIriLength,
                onWarning: _onWarning,
              );
              if (expandedIdx == null ||
                  isJsonLdKeyword(expandedIdx) ||
                  expandedIdx.startsWith('_:') ||
                  !hasIriScheme(expandedIdx) ||
                  containsIriWhitespaceOrControl(expandedIdx)) {
                throw _procError(
                  JsonLdErrorCode.invalidTermDefinition,
                  message: '@index in term definition must expand to an IRI',
                  offendingTerm: term,
                  documentUrl: parent.baseUrl?.value,
                  contextChain: dict.effectiveRemoteContexts,
                );
              }
              tf.indexMapping = rawIdx;
            }
          }

          // Step 21: `@context` (scoped context + Step 21.3 error-barrier frame).
          if (tf.valueMap.containsKey('@context')) {
            final scopedCtx = tf.valueMap['@context'];
            tf.hasLocalContext = true;
            tf.localContext = scopedCtx;
            tf.phase = _TermPhase.finalizeAttributes;

            final speculativeActive = dict.snapshotWorkingActiveContext();
            final inheritedImports = parent.validateScopedContext
                ? const <Iri>[]
                : List<Iri>.of(dict.effectiveScopedImportChain);

            _stack.add(
              _ScopedErrorBarrierFrame(
                baseUrl: parent.baseUrl,
                remoteContexts: dict.effectiveRemoteContexts,
              ),
            );
            _pushContextArrayFrame(
              activeContext: speculativeActive,
              localContext: scopedCtx,
              baseUrl: parent.baseUrl,
              remoteContexts: List<Iri>.of(dict.effectiveRemoteContexts),
              scopedImportChain: inheritedImports,
              overrideProtected: true,
              propagate: true,
              validateScopedContext: false,
              isRemoteContext: parent.isRemoteContext,
              pointerSegment: '@context',
            );
            return;
          }

          tf.phase = _TermPhase.finalizeAttributes;
          continue phaseLoop;

        case _TermPhase.finalizeAttributes:
          // Step 22: `@language` (when `@type` is absent).
          if (tf.valueMap.containsKey('@language') &&
              !tf.valueMap.containsKey('@type')) {
            final rawLang = tf.valueMap['@language'];
            if (rawLang == null) {
              tf.languageMapping = const TriState<String>.explicitNull();
            } else if (rawLang is String) {
              if (LanguageTag.tryParse(rawLang) == null) {
                _onWarning?.call(
                  buildStructuredRefWarning(
                    kind: JsonLdWarningKind.malformedLanguageTagDropped,
                    prefix: 'Term @language is not a well-formed BCP 47 tag',
                    rawReference: rawLang,
                  ),
                );
              }
              tf.languageMapping = TriState<String>.value(rawLang);
            } else {
              throw _procError(
                JsonLdErrorCode.invalidLanguageMapping,
                message: 'Term @language mapping must be a string or null',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
          }

          // Step 23: `@direction` (when `@type` is absent).
          if (tf.valueMap.containsKey('@direction') &&
              !tf.valueMap.containsKey('@type')) {
            final rawDir = tf.valueMap['@direction'];
            if (rawDir == null) {
              tf.directionMapping =
                  const TriState<BaseDirection>.explicitNull();
            } else if (rawDir is String) {
              final parsedDir = BaseDirection.tryParse(rawDir);
              if (parsedDir == null) {
                throw _procError(
                  JsonLdErrorCode.invalidBaseDirection,
                  message: 'Term @direction must be "ltr", "rtl", or null',
                  offendingTerm: term,
                  documentUrl: parent.baseUrl?.value,
                  contextChain: dict.effectiveRemoteContexts,
                );
              }
              tf.directionMapping = TriState<BaseDirection>.value(parsedDir);
            } else {
              throw _procError(
                JsonLdErrorCode.invalidBaseDirection,
                message: 'Term @direction must be "ltr", "rtl", or null',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
          }

          // Step 24: `@nest`.
          if (tf.valueMap.containsKey('@nest')) {
            final rawNest = tf.valueMap['@nest'];
            if (rawNest is! String ||
                (isJsonLdKeyword(rawNest) && rawNest != '@nest')) {
              throw _procError(
                JsonLdErrorCode.invalidNestValue,
                message:
                    'Term @nest must be "@nest" or a non-keyword term string',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            tf.nestValue = rawNest;
          }

          // Step 25 (`@prefix`).
          if (tf.valueMap.containsKey('@prefix')) {
            if (term.contains(':') || term.contains('/')) {
              throw _procError(
                JsonLdErrorCode.invalidTermDefinition,
                message: 'Terms containing ":" or "/" cannot specify @prefix in @context',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            final rawPref = tf.valueMap['@prefix'];
            if (rawPref is! bool) {
              throw _procError(
                JsonLdErrorCode.invalidPrefixValue,
                message: '@prefix in term definition must be a boolean',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            tf.prefixFlag = rawPref;
            if (tf.prefixFlag &&
                tf.iriMapping != null &&
                isJsonLdKeyword(tf.iriMapping!)) {
              throw _procError(
                JsonLdErrorCode.invalidTermDefinition,
                message: 'Keyword alias cannot specify @prefix: true',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
          }

          // Step 26 (unknown keys check):
          for (final key in tf.valueMap.keys) {
            if (!_kAllowedTermDefKeys.contains(key)) {
              throw _procError(
                JsonLdErrorCode.invalidTermDefinition,
                message: 'Unrecognized entry in term definition',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
          }

          var builtDef = TermDefinition(
            iriMapping: tf.iriMapping,
            prefixFlag: tf.prefixFlag,
            protectedFlag: tf.protectedFlag,
            reverseProperty: tf.reverseProperty,
            baseUrl: tf.hasLocalContext ? parent.baseUrl : null,
            hasLocalContext: tf.hasLocalContext,
            localContext: tf.localContext,
            containerMapping: tf.containerMapping,
            typeMapping: tf.typeMapping,
            languageMapping: tf.languageMapping,
            directionMapping: tf.directionMapping,
            nestValue: tf.nestValue,
            indexMapping: tf.indexMapping,
          );

          // Step 27 (`@protected` redefinition check):
          final prev = tf.previousDefinition;
          if (!parent.overrideProtected && prev != null && prev.protectedFlag) {
            if (!builtDef.equalsModuloProtected(prev)) {
              throw _procError(
                JsonLdErrorCode.protectedTermRedefinition,
                message:
                    'Cannot redefine @protected term with incompatible mapping',
                offendingTerm: term,
                documentUrl: parent.baseUrl?.value,
                contextChain: dict.effectiveRemoteContexts,
              );
            }
            builtDef = prev;
          }

          dict.ensureMutableTermsCloned()[term] = builtDef;
          dict.defined[term] = true;
          _stack.removeLast();
          return;
      }
    }
  }

  /// Delivers a finished [ActiveContext] to the enclosing [_ContextArrayFrame]
  /// (or stores it as [_completedRootResult] at the root), intentionally
  /// discarding speculative results when the top frame is a
  /// [_ScopedErrorBarrierFrame].
  void _deliverCompletedContext(ActiveContext completed) {
    if (_stack.isEmpty) {
      _completedRootResult = completed;
      return;
    }
    final top = _stack.last;
    if (top is _ContextArrayFrame) {
      top.runningResult = completed;
    }
    // When `top is _ScopedErrorBarrierFrame`, the speculative result is
    // discarded when `_ScopedErrorBarrierFrame` pops on the next loop tick.
  }

  /// Resolves a Step 5.2 remote `@context` or Step 5.6 `@import` reference
  /// [rawContextRef] against [baseUrl], distinguishing missing-base
  /// `loadingDocumentFailed` (Step 5.2.1) from malformed-reference
  /// `loadingRemoteContextFailed`.
  Iri _resolveRemoteContextIri(
    String rawContextRef, {
    required Iri? baseUrl,
    required List<Iri> remoteContexts,
  }) {
    if (baseUrl == null) {
      final parsed = Iri.tryParse(rawContextRef);
      if (parsed == null) {
        // W3C §4.1 Step 5.2.1: relative context string when `baseUrl` is null
        // raises `"loading document failed"`.
        throw _procError(
          JsonLdErrorCode.loadingDocumentFailed,
          message:
              'Cannot resolve relative remote @context IRI without a base URL',
          offendingTerm: rawContextRef,
          contextChain: remoteContexts,
        );
      }
      return parsed;
    }
    try {
      return baseUrl.resolveString(rawContextRef);
    } on FormatException {
      throw _procError(
        JsonLdErrorCode.loadingRemoteContextFailed,
        message: 'Malformed remote @context IRI reference',
        offendingTerm: rawContextRef,
        documentUrl: baseUrl.value,
        contextChain: remoteContexts,
      );
    }
  }

  /// Validates [rawContainer] against W3C Section 4.2 Step 19.1's allowed
  /// `@container` keyword combinations and returns an unmodifiable keyword set.
  ///
  /// Permitted multi-keyword combinations in JSON-LD 1.1 are:
  /// - `@graph` paired with `@id` or `@index` (optionally also with `@set`), or
  /// - `@set` paired with one of `@index`, `@graph`, `@id`, `@type`, or
  ///   `@language` (`@list` cannot be combined with `@set` or any other mode).
  Set<String> _parseAndValidateContainerMapping(
    Object? rawContainer, {
    required String term,
    required Iri? baseUrl,
    required List<Iri> contextChain,
  }) {
    Never badContainer() => throw _procError(
      JsonLdErrorCode.invalidContainerMapping,
      message: 'Invalid @container value in term definition',
      offendingTerm: term,
      documentUrl: baseUrl?.value,
      contextChain: contextChain,
    );

    if (rawContainer is String) {
      if (!_kValidContainerKeywords.contains(rawContainer)) {
        badContainer();
      }
      return Set<String>.unmodifiable(<String>{rawContainer});
    }

    if (rawContainer is! List<Object?> || rawContainer.isEmpty) {
      badContainer();
    }

    final set = <String>{};
    for (final elem in rawContainer) {
      if (elem is! String || !_kValidContainerKeywords.contains(elem)) {
        badContainer();
      }
      set.add(elem);
    }

    if (set.length == 1) {
      return Set<String>.unmodifiable(set);
    }
    if (set.contains('@list')) {
      badContainer();
    }
    if (set.length == 2) {
      if (set.contains('@set')) {
        return Set<String>.unmodifiable(set);
      }
      if (set.contains('@graph') &&
          (set.contains('@id') || set.contains('@index'))) {
        return Set<String>.unmodifiable(set);
      }
      badContainer();
    }
    if (set.length == 3 &&
        set.contains('@graph') &&
        set.contains('@set') &&
        (set.contains('@id') || set.contains('@index'))) {
      return Set<String>.unmodifiable(set);
    }
    badContainer();
  }

  /// Counts active [_ContextArrayFrame] frames on [_stack] for `maxNestingDepth`
  /// enforcement.
  int _contextFrameDepth() {
    var count = 0;
    for (final f in _stack) {
      if (f is _ContextArrayFrame) {
        count++;
      }
    }
    return count;
  }

  /// Reconstructs raw unescaped JSON Pointer segments from [_parentPointerPrefix]
  /// and active [_stack] frames on the cold error path (`0` hot-path allocations).
  List<String> _reconstructRawPointerSegments({String? extraSegment}) {
    final segments = <String>[..._parentPointerPrefix];
    for (final frame in _stack) {
      if (frame is _ContextArrayFrame) {
        if (frame.pointerSegment != null) {
          segments.add(frame.pointerSegment!);
        }
        if (frame.currentElementIndex != null) {
          segments.add(frame.currentElementIndex.toString());
        }
      } else if (frame is _TermDefFrame) {
        segments.add(frame.term);
      }
    }
    if (extraSegment != null) {
      segments.add(extraSegment);
    }
    return segments;
  }

  /// Builds a scrubbed [JsonLdProcessingException] populated with the cold-path
  /// RFC 6901 `jsonPointer` reconstructed from [_stack].
  JsonLdProcessingException _procError(
    JsonLdErrorCode code, {
    String? message,
    String? offendingTerm,
    String? documentUrl,
    List<Iri> contextChain = const <Iri>[],
    int? httpStatusCode,
    JsonLdException? cause,
    String? extraSegment,
  }) => buildProcessingExceptionFromRawPointer(
    code: code,
    message: message,
    rawPointerSegments: _reconstructRawPointerSegments(
      extraSegment: extraSegment,
    ),
    offendingTerm: offendingTerm,
    documentUrl: documentUrl,
    contextChain: <String>[for (final u in contextChain) u.value],
    httpStatusCode: httpStatusCode,
    cause: cause,
  );
}

/// Whether [value] is a schemed IRI or `_:...` blank-node identifier free of
/// ASCII whitespace and control characters (W3C Section 4.2 Steps 13.4 & 14.2.3).
bool _isReverseOrIdIriOrBlankNode(String value) =>
    (value.startsWith('_:') || hasIriScheme(value)) &&
    !containsIriWhitespaceOrControl(value);

/// Whether [term] contains a colon (`:`) at any interior index
/// `1 .. term.length - 2` (W3C Section 4.2 Step 14.2.4).
bool _hasInteriorColon(String term) {
  for (var i = 1; i < term.length - 1; i++) {
    if (term.codeUnitAt(i) == 0x3A) {
      return true;
    }
  }
  return false;
}

/// Whether [iriMapping] triggers automatic `@prefix: true` on a simple string
/// term definition (W3C Section 4.2 Step 14.2.5: blank-node prefix `_:...` or
/// schemed IRI ending with an RFC 3986 `gen-delims` character `:/?#[]@`).
bool _isAutoPrefixTarget(String iriMapping) {
  if (iriMapping.startsWith('_:')) {
    return true;
  }
  if (!hasIriScheme(iriMapping) || iriMapping.isEmpty) {
    return false;
  }
  return switch (iriMapping.codeUnitAt(iriMapping.length - 1)) {
    0x3A || // :
    0x2F || // /
    0x3F || // ?
    0x23 || // #
    0x5B || // [
    0x5D || // ]
    0x40 => true, // @
    _ => false,
  };
}

/// Base class for all heap frames stored on [ContextProcessingStepper._stack].
sealed class _CtxHeapFrame {}

/// Heap frame iterating a normalized array of `@context` entries (W3C Section
/// 4.1 Steps 4–5).
final class _ContextArrayFrame extends _CtxHeapFrame {
  /// Original [ActiveContext] passed into this context gate (used to restore
  /// `originalBaseIri` and non-propagated `previousContext` on `null` resets).
  final ActiveContext inputActiveContext;

  /// Running [ActiveContext] updated sequentially as each item in [items]
  /// completes.
  ActiveContext runningResult;

  /// Normalized list of context items (`[localContext]` when non-List).
  final List<Object?> items;

  /// Whether the raw `localContext` argument was a JSON array (controlling
  /// whether [currentElementIndex] is emitted in RFC 6901 `jsonPointer`s).
  final bool isArrayInput;

  /// Base URL used to resolve relative remote context IRIs and `@import`s.
  final Iri? baseUrl;

  /// Active remote-context inclusion chain for cycle detection and
  /// `maxRemoteContexts` (`contextOverflow`) enforcement.
  final List<Iri> remoteContexts;

  /// `@import` chain tracked during `!validateScopedContext` speculative runs
  /// so repeated self-imports break cycles without skipping first imports.
  final List<Iri> scopedImportChain;

  /// Whether `@protected` terms from [inputActiveContext] may be overridden
  /// (`true` for property-scoped contexts and speculative Step 21.3 checks).
  final bool overrideProtected;

  /// Effective `@propagate` flag for this context array.
  final bool propagate;

  /// Whether remote context cycles should continue expanding (`true` normally;
  /// `false` inside speculative Step 21.3 scoped-context validation).
  final bool validateScopedContext;

  /// Whether this context array came from a dereferenced remote context
  /// (suppressing `@base` updates per W3C Section 4.1 Step 5.7).
  final bool isRemoteContext;

  /// Optional JSON key segment (such as `'@context'`) contributed to cold-path
  /// RFC 6901 error pointers.
  final String? pointerSegment;

  /// Next index in [items] to process.
  int index = 0;

  /// Active array index when [isArrayInput] is `true`, or `null`.
  int? currentElementIndex;

  /// Total existing terms cloned via `Map.of` across child dictionaries, folded
  /// into [ContextEvaluationBudget.debitEvaluation] on frame completion.
  int clonedTermCount = 0;

  /// Total term definitions evaluated across child dictionaries, folded into
  /// [ContextEvaluationBudget.debitEvaluation] on frame completion.
  int definedTermCount = 0;

  /// Branched `remoteContexts` chain saved across an async Step 5.2 load yield.
  List<Iri>? pendingBranchedRemoteContexts;

  /// Creates a context-array iteration frame.
  _ContextArrayFrame({
    required this.inputActiveContext,
    required this.runningResult,
    required this.items,
    required this.isArrayInput,
    required this.baseUrl,
    required this.remoteContexts,
    required this.scopedImportChain,
    required this.overrideProtected,
    required this.propagate,
    required this.validateScopedContext,
    required this.isRemoteContext,
    required this.pointerSegment,
  });
}

/// Execution phases of a single context dictionary [_ContextDictFrame].
enum _DictPhase {
  /// Validates `@version: 1.1` (Step 5.5) and resolves/merges `@import` (Step
  /// 5.6), re-running `@version` after an import merge.
  headerAndImport,

  /// Evaluates `@base`, `@vocab`, `@language`, `@direction`, `@propagate`, and
  /// `@protected` directives (Steps 5.7–5.12) and gathers non-directive keys.
  directives,

  /// Iterates non-directive term keys, pushing [_TermDefFrame]s as needed, and
  /// commits the new immutable [ActiveContext] when all terms are defined.
  termsLoop,
}

/// Heap frame evaluating a single context dictionary object (W3C Section 4.1
/// Steps 5.4–5.14).
final class _ContextDictFrame extends _CtxHeapFrame {
  /// Enclosing [_ContextArrayFrame] receiving the finalized [ActiveContext].
  final _ContextArrayFrame parentArray;

  /// Context dictionary map (replaced with the merged map if `@import` applies).
  Map<String, Object?> contextMap;

  /// Whether Step 5.6 `@import` has already been merged into [contextMap]
  /// (rejecting any nested `@import` introduced by the imported context).
  bool hasAppliedImport = false;

  /// Current dictionary evaluation phase.
  _DictPhase phase = _DictPhase.headerAndImport;

  /// Snapshot of `parentArray.runningResult` before this dictionary began,
  /// captured for `@propagate: false` `previousContext` rollback (`#tc026`–`#tc028`).
  late ActiveContext resultBeforeMap;

  /// Remote-context chain including this dictionary's `@import` IRI (if any).
  late List<Iri> effectiveRemoteContexts;

  /// Speculative `@import` chain including this dictionary's `@import` IRI.
  late List<Iri> effectiveScopedImportChain;

  /// Working base IRI mutated by Step 5.7 `@base`.
  String? workingBaseIri;

  /// Working vocabulary prefix mutated by Step 5.8 `@vocab`.
  String? workingVocabMapping;

  /// Working default language mutated by Step 5.9 `@language`.
  String? workingDefaultLanguage;

  /// Working default direction mutated by Step 5.10 `@direction`.
  BaseDirection? workingDefaultDirection;

  /// Working `previousContext` updated by Step 5.11 `@propagate: false`.
  ActiveContext? workingPreviousContext;

  /// Whether Step 5.7 evaluated a non-remote `@base` directive in [contextMap].
  bool appliedExplicitBase = false;

  /// Dictionary-level `@protected` default inherited by terms in [contextMap].
  bool contextProtectedDefault = false;

  /// Incoming unmodifiable term table before any local term modifications.
  final Map<String, TermDefinition> initialTerms;

  /// Copy-on-write mutable term table allocated only when at least one term is
  /// defined in [contextMap].
  Map<String, TermDefinition>? mutableTerms;

  /// Per-dictionary term definition progress map (`false` = in progress /
  /// cycle sentinel; `true` = completed).
  final Map<String, bool> defined = <String, bool>{};

  /// Non-directive keys in [contextMap] queued for Create Term Definition.
  final List<String> termKeys = <String>[];

  /// Index of the next key in [termKeys] to process.
  int termIndex = 0;

  /// Creates a context-dictionary frame initialized from [parentArray].
  _ContextDictFrame({required this.parentArray, required this.contextMap})
    : initialTerms = parentArray.runningResult.terms {
    final running = parentArray.runningResult;
    effectiveRemoteContexts = parentArray.remoteContexts;
    effectiveScopedImportChain = parentArray.scopedImportChain;
    workingBaseIri = running.baseIri;
    workingVocabMapping = running.vocabMapping;
    workingDefaultLanguage = running.defaultLanguage;
    workingDefaultDirection = running.defaultBaseDirection;
    workingPreviousContext = running.previousContext;
  }

  /// Read-only view of the current term table ([mutableTerms] if cloned, else
  /// [initialTerms]).
  Map<String, TermDefinition> get currentTermsView =>
      mutableTerms ?? initialTerms;

  /// Clones [initialTerms] via `Map.of` on first mutation and records the
  /// cloned term count on [parentArray] for quota accounting.
  Map<String, TermDefinition> ensureMutableTermsCloned() {
    if (mutableTerms != null) {
      return mutableTerms!;
    }
    parentArray.clonedTermCount += initialTerms.length;
    return mutableTerms = Map<String, TermDefinition>.of(initialTerms);
  }

  /// Returns an undefined term key in [contextMap] that must be defined before
  /// [rawValue] can be IRI-expanded (W3C Section 5.2 Steps 3 and 6.2), or `null`
  /// if all dependencies are already resolved.
  String? findPendingIriDependency(String rawValue, {required bool vocab}) {
    if (isJsonLdKeyword(rawValue) || hasKeywordForm(rawValue)) {
      return null;
    }
    if (contextMap.containsKey(rawValue) && defined[rawValue] != true) {
      return rawValue;
    }
    final terms = currentTermsView;
    final direct = terms[rawValue];
    if (direct != null &&
        ((direct.iriMapping != null && isJsonLdKeyword(direct.iriMapping!)) ||
            vocab)) {
      return null;
    }
    final colonIdx = rawValue.indexOf(':');
    if (colonIdx >= 1) {
      final prefix = rawValue.substring(0, colonIdx);
      final suffix = rawValue.substring(colonIdx + 1);
      if (prefix != '_' &&
          !suffix.startsWith('//') &&
          contextMap.containsKey(prefix) &&
          defined[prefix] != true) {
        return prefix;
      }
    }
    return null;
  }

  /// Expands [rawValue] synchronously against this dictionary's in-progress
  /// working terms, `@base`, and `@vocab` once [findPendingIriDependency]
  /// returns `null`.
  String? expandIriInWorkingContext(
    String rawValue, {
    required bool vocab,
    required bool documentRelative,
    required int? maxExpandedIriLength,
    required JsonLdWarningCallback? onWarning,
  }) => expandIriWithTerms(
    rawValue,
    terms: currentTermsView,
    baseIri: workingBaseIri,
    vocabMapping: workingVocabMapping,
    documentRelative: documentRelative,
    vocab: vocab,
    maxExpandedIriLength: maxExpandedIriLength,
    onWarning: onWarning,
    documentUrl: parentArray.baseUrl?.value,
  );

  /// Captures an immutable [ActiveContext] snapshot of this dictionary's
  /// current working state to seed speculative Step 21.3 scoped-context
  /// validation.
  ActiveContext snapshotWorkingActiveContext() {
    final snapTerms = Map<String, TermDefinition>.unmodifiable(
      currentTermsView,
    );
    return ActiveContext(
      baseIri: workingBaseIri,
      originalBaseIri: parentArray.runningResult.originalBaseIri,
      vocabMapping: workingVocabMapping,
      defaultLanguage: workingDefaultLanguage,
      defaultBaseDirection: workingDefaultDirection,
      previousContext: workingPreviousContext,
      terms: snapTerms,
      hasProtectedTerms: snapTerms.values.any((d) => d.protectedFlag),
      baseDisposition: appliedExplicitBase
          ? ContextBaseDisposition.setExplicitly
          : resultBeforeMap.baseDisposition,
    );
  }
}

/// Resumable sub-phases of W3C Section 4.2 Create Term Definition inside
/// [_TermDefFrame].
enum _TermPhase {
  /// Cycle detection, keyword checks, value normalization, and `@protected`
  /// (Steps 1–11).
  start,

  /// `@type` mapping expansion and validation (Step 12).
  typeMapping,

  /// `@reverse` definition (Step 13) or explicit `@id != term` (Step 14.1–14.2.3).
  reverseOrId,

  /// Compact/relative `term` consistency check against explicit `@id` and
  /// automatic `gen-delims` `prefixFlag` inference (Steps 14.2.4–14.2.5).
  validateTermColonOrSlash,

  /// Implicit IRI mapping from `prefix:suffix`, slash-relative `term`, `@type`,
  /// or `@vocab` concatenation (Steps 15–18).
  implicitTermIri,

  /// `@container` validation and `@container: @type` default `@type: @id`
  /// coercion (Step 19).
  containerMapping,

  /// Property-based `@index` validation (Step 20) and speculative scoped
  /// `@context` validation (Step 21).
  indexAndScopedContext,

  /// `@language`, `@direction`, `@nest`, `@prefix`, unknown-key rejection,
  /// `@protected` redefinition check, and term installation (Steps 22–28).
  finalizeAttributes,
}

/// Heap frame holding intermediate attributes for a single W3C Section 4.2
/// Create Term Definition execution.
final class _TermDefFrame extends _CtxHeapFrame {
  /// Enclosing context dictionary frame owning `defined` and `mutableTerms`.
  final _ContextDictFrame dictFrame;

  /// Raw term key being defined.
  final String term;

  /// Current resumption phase in `_stepTermDefFrame`.
  _TermPhase phase = _TermPhase.start;

  /// Previous [TermDefinition] removed from `mutableTerms` at Step 6 for Step
  /// 27 `@protected` equivalence comparison.
  TermDefinition? previousDefinition;

  /// Normalized term-definition map (`{'@id': ...}` for `null` or `String`).
  Map<String, Object?> valueMap = const <String, Object?>{};

  /// Whether the raw definition in `contextMap` was a plain `String` (`true`)
  /// rather than a map or `null` (enabling Step 14.2.5 auto-prefixing).
  bool simpleTerm = false;

  /// Effective `@protected` flag for this term.
  bool protectedFlag = false;

  /// Effective `@prefix` flag for this term.
  bool prefixFlag = false;

  /// Whether this term is a `@reverse` property definition.
  bool reverseProperty = false;

  /// Resolved IRI, blank node, keyword alias, or `null` explicit unmapping.
  String? iriMapping;

  /// Expanded `@type` mapping (`@id`, `@vocab`, `@json`, `@none`, or IRI).
  String? typeMapping;

  /// Validated `@container` keyword set.
  Set<String> containerMapping = const <String>{};

  /// Whether Step 20 `@index` validation has completed (avoiding duplicate
  /// work if Step 21 suspends on a remote scoped context).
  bool indexChecked = false;

  /// Unexpanded `@index` property term stored after Step 20 IRI validation.
  String? indexMapping;

  /// Whether [valueMap] contains an explicit `@context` entry.
  bool hasLocalContext = false;

  /// Raw scoped `@context` payload stored on the resulting [TermDefinition].
  Object? localContext;

  /// Three-state `@language` mapping.
  TriState<String> languageMapping = const TriState<String>.unset();

  /// Three-state `@direction` mapping.
  TriState<BaseDirection> directionMapping =
      const TriState<BaseDirection>.unset();

  /// Validated `@nest` target term or `'@nest'`.
  String? nestValue;

  /// Creates a term-definition frame for [term] inside [dictFrame].
  _TermDefFrame({required this.dictFrame, required this.term});
}

/// Heap error-barrier frame pushed beneath speculative W3C Section 4.2 Step
/// 21.3 scoped-context validation frames.
///
/// Captures the defining context's [baseUrl] and [remoteContexts] so any
/// non-overflow [JsonLdProcessingException] raised inside the scoped context
/// (synchronously or across async remote-context loads) unwinds here and
/// translates to `JsonLdErrorCode.invalidScopedContext`.
final class _ScopedErrorBarrierFrame extends _CtxHeapFrame {
  /// Base URL of the context defining the term with a scoped `@context`.
  final Iri? baseUrl;

  /// Remote-context chain active at the term definition site.
  final List<Iri> remoteContexts;

  /// Creates a Step 21.3 scoped-context error barrier.
  _ScopedErrorBarrierFrame({
    required this.baseUrl,
    required this.remoteContexts,
  });
}
