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
}) {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final byteBudget = InputByteBudget(
    quotas.maxInputBytes,
    initialDebitedBytes: initialDebitedBytes,
  );
  final sessionCache = SessionContextCache(
    maxRemoteContextLoads: quotas.maxRemoteContextLoads,
  );
  final evalBudget = ContextEvaluationBudget(quotas.maxContextEvaluations);

  final (rootDoc, remoteMeta) = _resolveInputSync(
    input,
    options: options,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
    preDebitedRootJson: preDebitedRootJson,
  );

  final originalBaseIri = remoteMeta?.documentUrl ?? options.baseIri;
  final initialBaseIri = options.baseIri ?? remoteMeta?.documentUrl;
  var rootContext = ActiveContext(
    baseIri: initialBaseIri?.value,
    originalBaseIri: originalBaseIri,
  );

  if (options.expandContext != null) {
    final localExpandCtx = _extractExpandContextInput(
      options.expandContext!,
      quotas: quotas,
      byteBudget: byteBudget,
      baseIri: originalBaseIri,
    );
    rootContext = ContextProcessingStepper.runSync(
      activeContext: rootContext,
      localContext: localExpandCtx,
      baseUrl: originalBaseIri,
      documentLoader: documentLoader,
      quotas: quotas,
      byteBudget: byteBudget,
      sessionCache: sessionCache,
      evaluationBudget: evalBudget,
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
      byteBudget: byteBudget,
      sessionCache: sessionCache,
      evaluationBudget: evalBudget,
      onWarning: options.onWarning,
    );
  }

  final stepper = ExpansionStepper(
    initialContext: rootContext,
    rootElement: rootDoc,
    baseUrl: originalBaseIri,
    options: options,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );

  while (true) {
    final stepRes = stepper.step();
    if (stepRes is ExpansionStepDone) {
      return stepRes.expanded;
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

/// Package-internal asynchronous expansion entrypoint shared by `expandAsync`
/// and `toRdfAsync`.
Future<List<Map<String, Object?>>> expandInternalAsync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required AsyncDocumentLoader documentLoader,
}) async {
  final quotas = options.quotas;
  validateQuotas(quotas);

  final byteBudget = InputByteBudget(quotas.maxInputBytes);
  final sessionCache = SessionContextCache(
    maxRemoteContextLoads: quotas.maxRemoteContextLoads,
  );
  final evalBudget = ContextEvaluationBudget(quotas.maxContextEvaluations);

  final (rootDoc, remoteMeta) = await _resolveInputAsync(
    input,
    options: options,
    documentLoader: documentLoader,
    byteBudget: byteBudget,
  );

  final originalBaseIri = remoteMeta?.documentUrl ?? options.baseIri;
  final initialBaseIri = options.baseIri ?? remoteMeta?.documentUrl;
  var rootContext = ActiveContext(
    baseIri: initialBaseIri?.value,
    originalBaseIri: originalBaseIri,
  );

  if (options.expandContext != null) {
    final localExpandCtx = _extractExpandContextInput(
      options.expandContext!,
      quotas: quotas,
      byteBudget: byteBudget,
      baseIri: originalBaseIri,
    );
    rootContext = await ContextProcessingStepper.runAsync(
      activeContext: rootContext,
      localContext: localExpandCtx,
      baseUrl: originalBaseIri,
      documentLoader: documentLoader,
      quotas: quotas,
      byteBudget: byteBudget,
      sessionCache: sessionCache,
      evaluationBudget: evalBudget,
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
      byteBudget: byteBudget,
      sessionCache: sessionCache,
      evaluationBudget: evalBudget,
      onWarning: options.onWarning,
    );
  }

  final stepper = ExpansionStepper(
    initialContext: rootContext,
    rootElement: rootDoc,
    baseUrl: originalBaseIri,
    options: options,
    sessionCache: sessionCache,
    evaluationBudget: evalBudget,
  );

  while (true) {
    final stepRes = stepper.step();
    if (stepRes is ExpansionStepDone) {
      return stepRes.expanded;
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

/// Outcome returned by a single synchronous `ExpansionStepper.step()` slice.
sealed class ExpansionStepResult {
  const ExpansionStepResult();
}

/// Terminal outcome carrying the finalized top-level Expanded JSON-LD array.
final class ExpansionStepDone extends ExpansionStepResult {
  /// Finalized top-level expanded node objects.
  final List<Map<String, Object?>> expanded;

  /// Creates a terminal expansion result.
  const ExpansionStepDone(this.expanded);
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
  final Iri? _baseUrl;
  final JsonLdExpandOptions _options;
  final SessionContextCache _sessionCache;
  final ContextEvaluationBudget _evalBudget;

  final List<_ExpFrame> _stack = <_ExpFrame>[];
  ContextProcessingStepper? _activeContextStepper;
  void Function(ActiveContext)? _onContextComplete;
  int _expandedNodeCount = 0;
  Object? _lastChildResult;
  bool _hasRootCompleted = false;

  /// Creates an `O(1)`-stack expansion state machine over [rootElement].
  ExpansionStepper({
    required ActiveContext initialContext,
    required Object? rootElement,
    required this._baseUrl,
    required this._options,
    required this._sessionCache,
    required ContextEvaluationBudget evaluationBudget,
  }) : _evalBudget = evaluationBudget {
    _pushElement(
      activeContext: initialContext,
      activeProperty: null,
      element: rootElement,
      fromMap: false,
      pointerSegment: null,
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
        return ExpansionStepDone(_finalizeRootOutput(_lastChildResult));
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

  void _pushElement({
    required ActiveContext activeContext,
    required String? activeProperty,
    required Object? element,
    required bool fromMap,
    required String? pointerSegment,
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

    // Step 3 (Erratum Fix A): capture both `propertyScopedContext` AND
    // `propertyScopedBaseUrl` from `activeProperty` BEFORE Step 7 reverts
    // non-propagated contexts!
    final propDef = activeProperty == null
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
      ),
    );
  }

  void _stepScalarFrame(_ScalarExpFrame frame) {
    // Step 4.1: drop free-floating scalar when `activeProperty` is `null` or
    // `'@graph'`.
    if (frame.activeProperty == null || frame.activeProperty == '@graph') {
      _stack.removeLast();
      _deliverResult(null);
      return;
    }

    // Step 4.2 (Gate 1 + Erratum Fix A): evaluate scalar property-scoped
    // context with `propertyScopedBaseUrl` and `overrideProtected: true`.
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

    if (frame.index >= frame.elements.length) {
      _stack.removeLast();
      _deliverResult(frame.result);
      return;
    }

    final idx = frame.index++;
    frame.currentPointerIndex = idx;
    frame.waitingForItem = true;
    _pushElement(
      activeContext: frame.activeContext,
      activeProperty: frame.activeProperty,
      element: frame.elements[idx],
      fromMap: frame.fromMap,
      pointerSegment: idx.toString(),
    );
  }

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

        // Step 8 (Gate 2 + Erratum Fix A): property-scoped context.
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

        // Step 9 (Gate 3): inline `element['@context']` using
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

        // Step 10 & Step 11 (Gate 4 + Erratum Fix B): snapshot
        // `typeScopedContext` and collect sorted `@type` terms with scoped
        // contexts.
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
        );
        _stack.removeLast();
        _deliverResult(finalized);
        return;
    }
  }

  void _pushNestUnfoldFrame({
    required ActiveContext enclosingContext,
    required ActiveContext typeScopedContext,
    required String nestingKey,
    required Object? nestedValue,
    required Map<String, Object?> targetResult,
    required String? activeProperty,
    required String? inputType,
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
      ),
    );
  }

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

      // Drop recognized framing/syntax keywords outside the 12 node/value
      // keywords (`frameExpansion == false` in `0.1.0`).
      if (!_kHandledExpansionKeywords.contains(expandedProperty)) {
        return false;
      }

      switch (expandedProperty) {
        case '@id':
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
          );
          return true;

        case '@value':
          if (inputType == '@json') {
            result['@value'] = value;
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
          );
          return true;

        case '@nest':
          nests.add(key);
          return false;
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
    );
    return true;
  }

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
        if (containerMapping.contains('@graph') && !_isGraphObject(item)) {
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
            if (_isValueObject(item)) {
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

    // Step 13.8.3.1–2 (Erratum Fix C): initialize `mapContext` from
    // `previousContext` when `@id` or `@type` is in `containerMapping`, and
    // apply `index`'s scoped context with `propagate: false` without resetting
    // `mapContext` to `activeContext` when `index` has no scoped context.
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
          if (!_isNodeObject(elem)) {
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

      case _PendingPropAction.keywordReverse:
        if (childOutput is Map<String, Object?>) {
          if (childOutput.containsKey('@reverse')) {
            final doubleRev = childOutput['@reverse'];
            if (doubleRev is Map<String, Object?>) {
              for (final entry in doubleRev.entries) {
                _addValueAsArray(result, entry.key, entry.value);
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
                if (_isValueObject(item) || _isListObject(item)) {
                  throw _procError(
                    JsonLdErrorCode.invalidReversePropertyValue,
                    message: 'Reverse property values cannot be value or list objects',
                    offendingTerm: entry.key,
                  );
                }
                _addValueAsArray(reverseMap, entry.key, item);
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
    if (containerMapping.contains('@list') && !_isListObject(working)) {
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
        if (_isValueObject(item) || _isListObject(item)) {
          throw _procError(
            JsonLdErrorCode.invalidReversePropertyValue,
            message: 'Reverse property values cannot be value or list objects',
            offendingTerm: rawKey,
          );
        }
        _addValueAsArray(reverseMap, expandedProperty, item);
      }
      return;
    }

    // Step 13.14: add value to `result[expandedProperty]` as array.
    _addValueAsArray(result, expandedProperty, working);
  }

  Object? _postProcessExpandedMap(
    Map<String, Object?> map, {
    required String? activeProperty,
  }) {
    var result = map;

    // Step 15: value object validation.
    if (result.containsKey('@value')) {
      for (final k in result.keys) {
        if (k != '@value' &&
            k != '@language' &&
            k != '@direction' &&
            k != '@index' &&
            k != '@type') {
          throw _procError(
            JsonLdErrorCode.invalidValueObject,
            message: 'Value object contains invalid extra properties',
          );
        }
      }
      if (result.containsKey('@type') &&
          (result.containsKey('@language') ||
              result.containsKey('@direction'))) {
        throw _procError(
          JsonLdErrorCode.invalidValueObject,
          message:
              'Value object cannot combine @type with @language or @direction',
        );
      }

      final typeVal = result['@type'];
      final val = result['@value'];
      if (typeVal == '@json') {
        _checkJsonNoncharactersIfConfigured(result);
      } else if (val == null || (val is List && val.isEmpty)) {
        return null;
      } else if (val is! String && result.containsKey('@language')) {
        throw _procError(
          JsonLdErrorCode.invalidLanguageTaggedValue,
          message: 'Only string @value entries may carry @language',
        );
      } else if (result.containsKey('@type')) {
        if (typeVal is! String || Iri.tryParse(typeVal) == null) {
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
      for (final k in result.keys) {
        if (k != '@set' && k != '@list' && k != '@index') {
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
    // when `activeProperty` is `null` or `'@graph'`.
    if (activeProperty == null || activeProperty == '@graph') {
      if (result.isEmpty ||
          result.containsKey('@value') ||
          result.containsKey('@list') ||
          (result.length == 1 && result.containsKey('@id'))) {
        return null;
      }
    }

    if (_options.ordered) {
      return _sortExpandedMapKeys(result);
    }
    return result;
  }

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

  void _deliverResult(Object? value) {
    _lastChildResult = value;
  }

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

(Object?, ConsumedRemoteDocument?) _resolveInputSync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required SyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
  bool preDebitedRootJson = false,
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
        options: const LoadDocumentOptions(),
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

Future<(Object?, ConsumedRemoteDocument?)> _resolveInputAsync(
  JsonLdInput input, {
  required JsonLdExpandOptions options,
  required AsyncDocumentLoader documentLoader,
  required InputByteBudget byteBudget,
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
        options: const LoadDocumentOptions(),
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

Object? _extractExpandContextInput(
  JsonLdContextInput ctxInput, {
  required JsonLdQuotas quotas,
  required InputByteBudget byteBudget,
  required Iri? baseIri,
}) => dispatchJsonLdContextInput<Object?>(
  ctxInput,
  onJson: (json, start, end) => _unwrapContextWrapper(
    parseJsonStringSlice(
      json,
      start: start,
      end: end,
      maxNestingDepth: quotas.maxNestingDepth,
      maxContainers: quotas.maxExpandedNodes,
      byteBudget: byteBudget,
      documentUrl: baseIri?.value,
    ),
  ),
  onUtf8: (bytes, start, end) => _unwrapContextWrapper(
    parseJsonUtf8Slice(
      bytes,
      start: start,
      end: end,
      maxNestingDepth: quotas.maxNestingDepth,
      maxContainers: quotas.maxExpandedNodes,
      byteBudget: byteBudget,
      documentUrl: baseIri?.value,
    ),
  ),
  onParsed: (ctx) => _unwrapContextWrapper(
    normalizeParsedJsonValue(
      ctx,
      maxNestingDepth: quotas.maxNestingDepth,
      maxContainers: quotas.maxExpandedNodes,
      byteBudget: byteBudget,
      documentUrl: baseIri?.value,
    ),
  ),
  onIri: (url) => url.value,
);

Object? _unwrapContextWrapper(Object? parsed) {
  if (parsed is Map<String, Object?> && parsed.containsKey('@context')) {
    return parsed['@context'];
  }
  return parsed;
}

void _addValueAsArray(Map<String, Object?> target, String key, Object? value) {
  final existing = target[key];
  final List<Object?> arr;
  if (existing is List<Object?>) {
    arr = existing;
  } else if (existing != null) {
    arr = <Object?>[existing];
    target[key] = arr;
  } else {
    arr = <Object?>[];
    target[key] = arr;
  }

  if (value is List<Object?>) {
    arr.addAll(value);
  } else {
    arr.add(value);
  }
}

bool _isValueObject(Object? v) =>
    v is Map<String, Object?> && v.containsKey('@value');

bool _isListObject(Object? v) =>
    v is Map<String, Object?> && v.containsKey('@list');

bool _isGraphObject(Map<String, Object?> v) {
  if (!v.containsKey('@graph')) {
    return false;
  }
  for (final k in v.keys) {
    if (k != '@graph' && k != '@id' && k != '@index') {
      return false;
    }
  }
  return true;
}

bool _isNodeObject(Object? v) {
  if (v is! Map<String, Object?>) {
    return false;
  }
  return !v.containsKey('@value') &&
      !v.containsKey('@list') &&
      !v.containsKey('@set');
}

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

sealed class _ExpFrame {}

final class _ScalarExpFrame extends _ExpFrame {
  ActiveContext activeContext;
  final String? activeProperty;
  final Object scalar;
  final bool hasPropertyScopedContext;
  final Object? propertyScopedContext;
  final Iri? propertyScopedBaseUrl;
  final String? pointerSegment;
  bool appliedScopedContext = false;

  _ScalarExpFrame({
    required this.activeContext,
    required this.activeProperty,
    required this.scalar,
    required this.hasPropertyScopedContext,
    required this.propertyScopedContext,
    required this.propertyScopedBaseUrl,
    required this.pointerSegment,
  });
}

final class _ArrayExpFrame extends _ExpFrame {
  final ActiveContext activeContext;
  final String? activeProperty;
  final List<Object?> elements;
  final bool fromMap;
  final String? pointerSegment;

  final List<Object?> result = <Object?>[];
  int index = 0;
  int? currentPointerIndex;
  bool waitingForItem = false;

  _ArrayExpFrame({
    required this.activeContext,
    required this.activeProperty,
    required this.elements,
    required this.fromMap,
    required this.pointerSegment,
  });
}

enum _MapPhase { initAndContextGates, propertiesLoop, nestsLoop, postProcess }

enum _PendingPropAction {
  none,
  keywordGraph,
  keywordIncluded,
  keywordList,
  keywordSet,
  keywordReverse,
  regularProperty,
}

final class _MapExpFrame extends _ExpFrame {
  ActiveContext activeContext;
  late ActiveContext typeScopedContext;
  final String? activeProperty;
  final Map<String, Object?> element;
  final bool fromMap;
  final bool hasPropertyScopedContext;
  final Object? propertyScopedContext;
  final Iri? propertyScopedBaseUrl;
  final String? pointerSegment;

  _MapPhase phase = _MapPhase.initAndContextGates;
  bool checkedStep7 = false;
  bool appliedStep8 = false;
  bool appliedStep9 = false;
  bool preparedTypeScopes = false;
  final List<TermDefinition> pendingTypeScopedDefs = <TermDefinition>[];
  int typeScopeIdx = 0;

  String? inputType;
  List<String> keysToProcess = const <String>[];
  int keyIdx = 0;
  String? currentKey;
  String? currentExpandedProp;
  _PendingPropAction pendingAction = _PendingPropAction.none;

  final Map<String, Object?> result = <String, Object?>{};
  final Set<String> nests = <String>{};
  List<String> sortedNestKeys = const <String>[];
  int nestKeyIdx = 0;
  List<Object?>? currentNestValues;
  int nestValIdx = 0;

  _MapExpFrame({
    required this.activeContext,
    required this.activeProperty,
    required this.element,
    required this.fromMap,
    required this.hasPropertyScopedContext,
    required this.propertyScopedContext,
    required this.propertyScopedBaseUrl,
    required this.pointerSegment,
  });
}

final class _ContainerMapExpFrame extends _ExpFrame {
  final ActiveContext activeContext;
  final String propertyKey;
  final Set<String> containerMapping;
  final String indexKey;
  final Map<String, Object?> sourceMap;
  final List<String> indexKeys;

  int keyIdx = 0;
  String? currentIndexKey;
  String? currentExpandedIndex;
  ActiveContext? preparedMapContext;
  bool waitingForIndexExpansion = false;
  final List<Object?> expandedValues = <Object?>[];

  _ContainerMapExpFrame({
    required this.activeContext,
    required this.propertyKey,
    required this.containerMapping,
    required this.indexKey,
    required this.sourceMap,
    required this.indexKeys,
  });
}

final class _NestUnfoldFrame extends _ExpFrame {
  ActiveContext activeContext;
  ActiveContext typeScopedContext;
  final String nestingKey;
  final Map<String, Object?> nestedMap;
  final Map<String, Object?> targetResult;
  final String? activeProperty;
  final String? inputType;
  final bool hasPropertyScopedContext;
  final Object? propertyScopedContext;
  final Iri? propertyScopedBaseUrl;

  bool appliedScopedContext = false;
  bool initialized = false;
  List<String> keysToProcess = const <String>[];
  int keyIdx = 0;
  String? currentKey;
  String? currentExpandedProp;
  _PendingPropAction pendingAction = _PendingPropAction.none;

  final Set<String> nests = <String>{};
  bool sortedNestsPrepared = false;
  List<String> sortedNestKeys = const <String>[];
  int nestKeyIdx = 0;
  List<Object?>? currentNestValues;
  int nestValIdx = 0;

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
  });
}
