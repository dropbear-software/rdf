/// Instantiated `O(1)`-stack W3C JSON-LD 1.1 Framing engine ([FramingEngine]),
/// symmetric pre-merge graph baseline accounting ([computeBaselineGraphUnits],
/// [computeSubtreeUnits]), W3C Section 7.3 [mergeNodeMaps], quota-bounded
/// cycle-taint-safe memoized Frame/Value/List Pattern Matching, lazy
/// `O(|V| + |E|)` `@reverse` indexing, single-reference blank-node `@id`
/// pruning, and `@type: @json`-safe post-compaction `@preserve` / `@null` /
/// `omitGraph` root assembly.
library;

import 'package:iri/iri.dart';

import '../collation/code_point_order.dart';
import '../compact/compaction_stepper.dart';
import '../exception.dart';
import '../input.dart';
import '../iri/lax_iri_resolver.dart';
import '../json/value_normalizer.dart';
import '../quotas.dart';
import 'frame_options.dart';

/// Private sentinel marking a `null` value unwrapped from `{'@preserve': ...}`
/// so post-compaction `[null] -> []` clearing applies strictly to
/// `@preserve`-synthesized nulls and never alters legitimate JSON `[null]`
/// arrays or user `"@null"` strings.
const Object _kPreservedNull = Object();

/// Canonical 12-entry cache of immutable synthetic implicit subframes keyed by
/// `(embed.index * 4) + (explicit ? 2 : 0) + (requireAll ? 1 : 0)`.
final List<Map<String, Object?>> _kCanonicalImplicitSubframes =
    List<Map<String, Object?>>.generate(12, (idx) {
      final embedMode = JsonLdEmbed.values[idx >> 2];
      final explicitFlag = (idx & 2) != 0;
      final requireAllFlag = (idx & 1) != 0;
      return Map<String, Object?>.unmodifiable(<String, Object?>{
        '@embed': List<Object?>.unmodifiable(<Object?>[embedMode.keyword]),
        '@explicit': List<Object?>.unmodifiable(<Object?>[explicitFlag]),
        '@requireAll': List<Object?>.unmodifiable(<Object?>[requireAllFlag]),
      });
    }, growable: false);

/// Returns the canonical immutable implicit subframe for [embedMode],
/// [explicitFlag], and [requireAllFlag].
Map<String, Object?> _canonicalImplicitSubframe(
  JsonLdEmbed embedMode,
  bool explicitFlag,
  bool requireAllFlag,
) =>
    _kCanonicalImplicitSubframes[(embedMode.index << 2) |
        (explicitFlag ? 2 : 0) |
        (requireAllFlag ? 1 : 0)];

/// Computes the container-and-slot structural weight of [value] iteratively in
/// `O(1)` native call-stack space (`1` unit per `Map` or `List` container plus
/// `1` unit per `Map` entry or `List` element slot; `0` units for bare
/// scalars).
int computeSubtreeUnits(Object? value) {
  if (value is! Map && value is! List) {
    return 0;
  }
  var units = 0;
  final stack = <Object>[value!];
  while (stack.isNotEmpty) {
    final current = stack.removeLast();
    if (current is List) {
      units += 1 + current.length;
      for (var i = 0; i < current.length; i++) {
        final Object? elem = current[i];
        if (elem is Map || elem is List) {
          stack.add(elem!);
        }
      }
    } else if (current is Map) {
      units += 1 + current.length;
      for (final Object? val in current.values) {
        if (val is Map || val is List) {
          stack.add(val!);
        }
      }
    }
  }
  return units;
}

/// Computes the pre-merge container-and-slot baseline units of [graphMap]
/// iteratively in `O(1)` native call-stack space prior to [mergeNodeMaps].
///
/// Charges `1` unit per subject map, `1` slot unit per `@type` list element,
/// `1` slot unit per non-keyword property or `@list` item (excluding scalar
/// `@id` and `@index` entries), `1` container unit per `{'@id': ...}`
/// node-reference map and `@list` wrapper map, and identity-deduplicated
/// [computeSubtreeUnits] weight for every `@type: @json` `@value` payload.
int computeBaselineGraphUnits(
  Map<String, Map<String, Map<String, Object?>>> graphMap,
) {
  var units = 0;
  final seenJsonPayloads = Set<Object>.identity();
  final listStack = <List<Object?>>[];

  void scanItemSlot(Object? item) {
    units += 1;
    if (item is! Map<String, Object?>) {
      return;
    }
    if (isJsonLdListObject(item)) {
      units += 1;
      final inner = item['@list'];
      if (inner is List<Object?>) {
        listStack.add(inner);
      }
    } else if (isJsonLdValueObject(item)) {
      if (item['@type'] == '@json') {
        final jsonPayload = item['@value'];
        if ((jsonPayload is Map || jsonPayload is List) &&
            seenJsonPayloads.add(jsonPayload!)) {
          units += computeSubtreeUnits(jsonPayload);
        }
      }
    } else {
      units += 1;
    }
  }

  for (final graphEntry in graphMap.entries) {
    if (graphEntry.key == '@merged') {
      continue;
    }
    for (final node in graphEntry.value.values) {
      units += 1;
      final types = node['@type'];
      if (types is List) {
        units += types.length;
      } else if (types is String) {
        units += 1;
      }
      for (final entry in node.entries) {
        final prop = entry.key;
        if (isJsonLdKeyword(prop)) {
          continue;
        }
        final vals = entry.value;
        if (vals is List<Object?>) {
          for (var i = 0; i < vals.length; i++) {
            scanItemSlot(vals[i]);
            while (listStack.isNotEmpty) {
              final currentList = listStack.removeLast();
              for (var j = 0; j < currentList.length; j++) {
                scanItemSlot(currentList[j]);
              }
            }
          }
        }
      }
    }
  }
  return units;
}

/// Executes W3C JSON-LD 1.1 Processing Algorithms and API Section 7.3 Merge
/// Node Maps over [graphMap].
///
/// Aliases `'@default'` in `O(1)` time with zero allocations when no named
/// graphs exist, and otherwise builds detached merged subject maps via
/// [createJsonStructuralSet] without mutating named-graph maps.
Map<String, Map<String, Object?>> mergeNodeMaps(
  Map<String, Map<String, Map<String, Object?>>> graphMap, {
  required bool ordered,
}) {
  if (graphMap.length == 1 && graphMap.containsKey('@default')) {
    return graphMap['@default']!;
  }

  final result = <String, Map<String, Object?>>{};
  final dedupSets = <String, Map<String, Set<Object?>>>{};

  final graphNames = <String>[
    for (final k in graphMap.keys)
      if (k != '@merged') k,
  ];
  if (ordered && graphNames.length > 1) {
    graphNames.sort(compareCodePoints);
  }

  for (var g = 0; g < graphNames.length; g++) {
    final nodeMap = graphMap[graphNames[g]]!;
    final subjectIds = nodeMap.keys.toList(growable: false);
    if (ordered && subjectIds.length > 1) {
      subjectIds.sort(compareCodePoints);
    }

    for (var s = 0; s < subjectIds.length; s++) {
      final id = subjectIds[s];
      final node = nodeMap[id]!;
      final mergedNode = result.putIfAbsent(
        id,
        () => <String, Object?>{'@id': id},
      );
      final subjDedup = dedupSets.putIfAbsent(
        id,
        () => <String, Set<Object?>>{},
      );

      final props = node.keys.toList(growable: false);
      if (ordered && props.length > 1) {
        props.sort(compareCodePoints);
      }

      for (var p = 0; p < props.length; p++) {
        final prop = props[p];
        if (prop == '@id') {
          continue;
        }
        final val = node[prop];
        if (isJsonLdKeyword(prop) && prop != '@type') {
          mergedNode[prop] = val;
          continue;
        }
        final targetArr =
            (mergedNode[prop] as List<Object?>?) ??
            (mergedNode[prop] = <Object?>[]);
        final propDedup = subjDedup.putIfAbsent(prop, createJsonStructuralSet);
        if (val is List) {
          for (var i = 0; i < val.length; i++) {
            final item = val[i];
            if (propDedup.add(item)) {
              targetArr.add(item);
            }
          }
        } else if (val != null) {
          if (propDedup.add(val)) {
            targetArr.add(val);
          }
        }
      }
    }
  }
  return result;
}

/// Whether [value] is a W3C JSON-LD 1.1 wildcard node frame ([isJsonLdNodeObject]
/// whose keys are a subset of `{'@default', '@embed', '@explicit',
/// '@omitDefault', '@requireAll'}`).
bool isWildcardNodeFrame(Object? value) {
  if (!isJsonLdNodeObject(value)) {
    return false;
  }
  final map = value as Map<String, Object?>;
  for (final key in map.keys) {
    if (key != '@default' &&
        key != '@embed' &&
        key != '@explicit' &&
        key != '@omitDefault' &&
        key != '@requireAll') {
      return false;
    }
  }
  return true;
}

/// Instantiated synchronous `O(1)`-stack W3C JSON-LD 1.1 Framing engine
/// operating over pre-expanded `graphMap` and `expandedFrame` structures.
///
/// Paired with [FramingEngine.finalizeCompactedRoot] (`static`) so the engine
/// instance and its subject maps, reverse indexes, and match caches become
/// garbage-collection-eligible before `CompactionStepper` executes.
final class FramingEngine {
  /// Indexed per-graph subject maps (`@default`, optional `@merged`, and any
  /// named graph maps).
  final Map<String, Map<String, Map<String, Object?>>> graphMap;

  /// Initial graph key (`'@default'` or `'@merged'`) queried at top level.
  final String initialGraphName;

  /// Default object-embedding policy (`@embed`).
  final JsonLdEmbed embed;

  /// Default explicit-inclusion flag (`@explicit`).
  final bool explicit;

  /// Default omit-default flag (`@omitDefault`).
  final bool omitDefault;

  /// Whether top-level `@graph` wrapping is omitted unless `>= 2` nodes match.
  final bool omitGraph;

  /// Default require-all matching flag (`@requireAll`).
  final bool requireAll;

  /// Whether subject iterations and reverse lists sort by Unicode code point.
  final bool ordered;

  /// Active resource quotas bounding nesting depth, match probes, and output
  /// amplification.
  final JsonLdQuotas quotas;

  /// Optional frame document URL for structural frame validation diagnostics.
  final String? frameDocumentUrl;

  /// Optional input data document URL for match and amplification quota
  /// diagnostics.
  final String? inputDocumentUrl;

  /// Optional ceiling `baselineGraphUnits + quotas.maxExpandedNodes!` applied
  /// independently to uncached match probes and emitted output units.
  final int? _unitCeiling;

  /// Running count of uncached `(subjectMap, subframe, requireAll, subjectId)`
  /// match evaluations performed during this call.
  int _matchProbesUsed = 0;

  /// Running count of Framing output container, slot, `@type: @json`, and
  /// `@default` units emitted during this call.
  int _outputUnitsUsed = 0;

  /// Whether at least one `{'@preserve': ...}` wrapper was synthesized during
  /// framing.
  bool _hasPreserveWrapper = false;

  /// Three-state per-call match memoization table keyed by
  /// `(subjectMap, subframe, effectiveRequireAll) -> subjectId`.
  final Map<_MatchTableKey, Map<String, _MatchMemoState>> _matchMemo =
      <_MatchTableKey, Map<String, _MatchMemoState>>{};

  /// Cached full-graph Step 3 matched subject ID slices reused across repeated
  /// `@included` and `@graph` passes.
  final Map<_MatchTableKey, List<String>> _fullGraphSliceCache =
      <_MatchTableKey, List<String>>{};

  /// Lazy per-graph reverse adjacency index
  /// `graphName -> reverseProperty -> targetId -> List<String> reverseSubjects`.
  final Map<String, Map<String, Map<String, List<String>>>>
  _reverseIndexByGraph = <String, Map<String, Map<String, List<String>>>>{};

  /// Per-graph set of subject IDs already framed or embedded within the current
  /// root top-level or named-graph pass (`uniqueEmbeds`).
  final Map<String, Set<String>> _uniqueEmbeds = <String, Set<String>>{};

  /// Active `(graphName, subjectId)` embed ancestors guarding against circular
  /// inline node embedding within the same graph.
  final Set<(String, String)> _activeEmbedAncestors = <(String, String)>{};

  /// Active named-graph recursion stack guarding against self-describing named
  /// graph cycles (`<g> <p> "v" <g>`).
  final Set<String> _activeGraphs = <String>{};

  /// Identity-memoized [computeSubtreeUnits] weights for `@type: @json`
  /// `@value` payloads and injected `@default` containers (debited on every
  /// emission).
  final Map<Object, int> _subtreeWeightMemo = Map<Object, int>.identity();

  /// Creates an instantiated [FramingEngine] for a single framing invocation.
  FramingEngine({
    required this.graphMap,
    required this.initialGraphName,
    required this.embed,
    required this.explicit,
    required this.omitDefault,
    required this.omitGraph,
    required this.requireAll,
    required this.ordered,
    required this.quotas,
    required int baselineGraphUnits,
    this.frameDocumentUrl,
    this.inputDocumentUrl,
  }) : _unitCeiling = quotas.maxExpandedNodes == null
           ? null
           : baselineGraphUnits + quotas.maxExpandedNodes!;

  /// Validates [expandedFrame], executes W3C JSON-LD 1.1 Framing and Section
  /// 5.1 Step 17 single-reference blank-node `@id` pruning in `O(1)` native
  /// call-stack space, and returns `(results, hadMatchedNodes,
  /// hasPreserveWrapper)`.
  ({List<Object?> results, bool hadMatchedNodes, bool hasPreserveWrapper})
  frame(List<Map<String, Object?>> expandedFrame) {
    final rootFrame = _validateExpandedFrame(expandedFrame);
    final results = <Object?>[];
    final initialSubjects = graphMap[initialGraphName];
    if (initialSubjects == null || initialSubjects.isEmpty) {
      return (
        results: results,
        hadMatchedNodes: false,
        hasPreserveWrapper: false,
      );
    }

    final framingStack = <_FramingStackItem>[];
    _pushSubjectsCursor(
      framingStack,
      graphName: initialGraphName,
      subjectMap: initialSubjects,
      frame: rootFrame,
      embedded: false,
      activeProperty: null,
      isFullGraph: true,
      singleSubjectId: null,
      targetList: results,
      targetMap: null,
      targetKey: null,
      isRootResultsTarget: true,
      pushedActiveGraph: null,
    );

    while (framingStack.isNotEmpty) {
      final top = framingStack.last;
      if (top is _SubjectsFramingCursor) {
        _stepSubjectsCursor(framingStack, top);
      } else if (top is _ListFramingCursor) {
        _stepListCursor(framingStack, top);
      }
    }

    final hadMatchedNodes = results.isNotEmpty;
    if (hadMatchedNodes) {
      _pruneSingleReferenceBlankNodes(results);
    }

    return (
      results: results,
      hadMatchedNodes: hadMatchedNodes,
      hasPreserveWrapper: _hasPreserveWrapper,
    );
  }

  /// Runs post-compaction `@preserve` unwrapping and `@preserve`-scoped
  /// `'@null' -> null` / `[null] -> []` cleanup (skipping all containers in
  /// [opaqueJsonContainers]) prior to assembling the root JSON-LD map.
  static Map<String, Object?> finalizeCompactedRoot({
    required Object? rawCompacted,
    required bool hadMatchedNodes,
    required bool hasPreserveWrapper,
    required String compactedGraphKey,
    required Object? extractedContext,
    required Set<Object> opaqueJsonContainers,
    required bool omitGraph,
    required bool ordered,
  }) {
    final cleaned = hasPreserveWrapper
        ? _unwrapPreserveAndCleanNulls(rawCompacted, opaqueJsonContainers)
        : rawCompacted;

    final Map<String, Object?> bodyMap;
    if (!hadMatchedNodes) {
      bodyMap = omitGraph
          ? <String, Object?>{}
          : <String, Object?>{compactedGraphKey: <Object?>[]};
    } else if (cleaned is Map<String, Object?>) {
      bodyMap = omitGraph
          ? cleaned
          : <String, Object?>{
              compactedGraphKey: <Object?>[cleaned],
            };
    } else if (cleaned is List) {
      bodyMap = <String, Object?>{compactedGraphKey: cleaned};
    } else {
      bodyMap = omitGraph
          ? <String, Object?>{}
          : <String, Object?>{compactedGraphKey: <Object?>[]};
    }

    Map<String, Object?> assembled;
    if (isNonEmptyContextValue(extractedContext)) {
      final detachedContext = normalizeParsedJsonValue(extractedContext);
      assembled = <String, Object?>{'@context': detachedContext, ...bodyMap};
    } else {
      assembled = bodyMap;
    }

    return ordered ? sortMapKeysShallow(assembled) : assembled;
  }

  // ---------------------------------------------------------------------------
  // Iterative Structural Frame Validation
  // ---------------------------------------------------------------------------

  /// Validates [expandedFrame] iteratively on a heap stack under
  /// `quotas.maxNestingDepth` and returns the normalized root node-frame map.
  Map<String, Object?> _validateExpandedFrame(
    List<Map<String, Object?>> expandedFrame,
  ) {
    final maxDepth = quotas.maxNestingDepth;
    if (expandedFrame.isEmpty) {
      if (maxDepth != null && maxDepth < 1) {
        throw JsonLdQuotaException(
          quota: JsonLdQuotaKind.maxNestingDepth,
          maxAllowed: maxDepth,
          observed: 1,
          message: 'Frame validation nesting depth exceeded (1 > $maxDepth)',
          documentUrl: frameDocumentUrl,
        );
      }
      return const <String, Object?>{};
    }
    if (expandedFrame.length != 1 || !isJsonLdNodeObject(expandedFrame[0])) {
      throw _invalidFrame(
        'Expanded frame must contain a single node frame object',
      );
    }

    final root = expandedFrame[0];
    final visitedNodeFrames = maxDepth == null
        ? Set<Map<String, Object?>>.identity()
        : null;
    final visitedAnyPatterns = maxDepth == null
        ? Set<Map<String, Object?>>.identity()
        : null;
    final stack = <(_ValidationTargetKind, Map<String, Object?>, int)>[
      (_ValidationTargetKind.nodeFrame, root, 1),
    ];

    while (stack.isNotEmpty) {
      final (kind, map, depth) = stack.removeLast();
      if (maxDepth != null && depth > maxDepth) {
        throw JsonLdQuotaException(
          quota: JsonLdQuotaKind.maxNestingDepth,
          maxAllowed: maxDepth,
          observed: depth,
          message:
              'Frame validation nesting depth exceeded ($depth > $maxDepth)',
          documentUrl: frameDocumentUrl,
        );
      }
      if (maxDepth == null) {
        final visitedSet = kind == _ValidationTargetKind.nodeFrame
            ? visitedNodeFrames!
            : visitedAnyPatterns!;
        if (!visitedSet.add(map)) {
          continue;
        }
      }

      if (isJsonLdValueObject(map)) {
        if (kind == _ValidationTargetKind.nodeFrame) {
          throw _invalidFrame(
            'Expected a node frame object, found a value pattern',
          );
        }
        _validateValuePatternMap(map);
        continue;
      }

      if (isJsonLdListObject(map)) {
        if (kind == _ValidationTargetKind.nodeFrame) {
          throw _invalidFrame(
            'Expected a node frame object, found a @list pattern',
          );
        }
        for (final k in map.keys) {
          if (k != '@list' &&
              k != '@index' &&
              k != '@default' &&
              k != '@omitDefault') {
            throw _invalidFrame('Unsupported key $k in @list pattern');
          }
        }
        if (map.containsKey('@index') && map['@index'] is! String) {
          throw _invalidFrame('Invalid @index in @list pattern');
        }
        if (map.containsKey('@omitDefault')) {
          _validateBoolFlagSlot(map['@omitDefault'], '@omitDefault');
        }
        final rawList = map['@list'];
        if (rawList is! List || rawList.length > 1) {
          throw _invalidFrame(
            'Frame @list pattern must contain 0 or 1 element pattern',
          );
        }
        if (rawList.length == 1) {
          final elem = rawList[0];
          if (elem is! Map<String, Object?>) {
            throw _invalidFrame(
              'Frame @list element pattern must be a JSON object',
            );
          }
          stack.add((_ValidationTargetKind.anyPattern, elem, depth + 1));
        }
        continue;
      }

      if (!isJsonLdNodeObject(map)) {
        throw _invalidFrame('Unsupported @set object in expanded frame');
      }

      for (final entry in map.entries) {
        final key = entry.key;
        final val = entry.value;
        switch (key) {
          case '@id':
            _validateNodeIdSlot(val);
          case '@type':
            _validateNodeTypeSlot(val);
          case '@embed':
            _validateEmbedSlot(val);
          case '@explicit':
          case '@omitDefault':
          case '@requireAll':
            _validateBoolFlagSlot(val, key);
          case '@default':
            // Opaque expanded data subtree (`frameExpansion: false`); do not
            // enforce frame-pattern cardinality or blank-node rejection.
            break;
          case '@index':
            final ok =
                val is String ||
                (val is List && val.length == 1 && val[0] is String);
            if (!ok) {
              throw _invalidFrame('Invalid @index in node frame');
            }
          case '@included':
            if (val is! List) {
              throw _invalidFrame('Frame @included entry must be an array');
            }
            for (var i = val.length - 1; i >= 0; i--) {
              final inc = val[i];
              if (inc is! Map<String, Object?> || !isJsonLdNodeObject(inc)) {
                throw _invalidFrame(
                  'Frame @included elements must be node frame objects',
                );
              }
              stack.add((_ValidationTargetKind.nodeFrame, inc, depth + 1));
            }
          case '@graph':
            if (val is! List || val.length > 1) {
              throw _invalidFrame(
                'Frame @graph entry must contain 0 or 1 node frame object',
              );
            }
            if (val.length == 1) {
              final gFrame = val[0];
              if (gFrame is! Map<String, Object?> ||
                  !isJsonLdNodeObject(gFrame)) {
                throw _invalidFrame(
                  'Frame @graph subframe must be a node frame object',
                );
              }
              stack.add((_ValidationTargetKind.nodeFrame, gFrame, depth + 1));
            }
          case '@reverse':
            if (val is! Map<String, Object?>) {
              throw _invalidFrame('Frame @reverse entry must be a map');
            }
            for (final revEntry in val.entries) {
              if (isJsonLdKeyword(revEntry.key)) {
                throw _invalidFrame(
                  'Keywords are not permitted as @reverse properties',
                );
              }
              final revVal = revEntry.value;
              if (revVal is! List || revVal.length > 1) {
                throw _invalidFrame(
                  'Frame @reverse property must contain 0 or 1 node frame',
                );
              }
              if (revVal.length == 1) {
                final revSub = revVal[0];
                if (revSub is! Map<String, Object?> ||
                    !isJsonLdNodeObject(revSub)) {
                  throw _invalidFrame(
                    'Frame @reverse subframe must be a node frame object',
                  );
                }
                stack.add((_ValidationTargetKind.nodeFrame, revSub, depth + 1));
              }
            }
          default:
            if (isJsonLdKeyword(key)) {
              throw _invalidFrame('Unsupported keyword $key in node frame');
            }
            if (val is! List || val.length > 1) {
              throw _invalidFrame(
                'Frame property $key must contain 0 or 1 subframe or pattern',
              );
            }
            if (val.length == 1) {
              final sub = val[0];
              if (sub is! Map<String, Object?>) {
                throw _invalidFrame(
                  'Frame property $key pattern must be a JSON object',
                );
              }
              stack.add((_ValidationTargetKind.anyPattern, sub, depth + 1));
            }
        }
      }
    }

    return root;
  }

  /// Validates a value-pattern map inside an expanded frame.
  void _validateValuePatternMap(Map<String, Object?> map) {
    for (final k in map.keys) {
      if (k != '@value' &&
          k != '@type' &&
          k != '@language' &&
          k != '@direction' &&
          k != '@index' &&
          k != '@default' &&
          k != '@omitDefault') {
        throw _invalidFrame('Unsupported key $k in value pattern');
      }
    }
    if (map.containsKey('@omitDefault')) {
      _validateBoolFlagSlot(map['@omitDefault'], '@omitDefault');
    }
    if (map.containsKey('@index') && map['@index'] is! String) {
      throw _invalidFrame('Invalid @index in value pattern');
    }

    final typeSlot = map['@type'];
    final isJsonType =
        typeSlot == '@json' ||
        (typeSlot is List && typeSlot.length == 1 && typeSlot[0] == '@json');
    if (map.containsKey('@type') && !isJsonType) {
      if (!_isValidIriOrWildcardSlot(typeSlot)) {
        throw _invalidFrame('Invalid @type constraint in value pattern');
      }
    }
    if (isJsonType) {
      // Opaque `@type: @json` `@value` payload needs no pattern cardinality check.
      return;
    }

    final valSlot = map['@value'];
    final validVal =
        valSlot is bool ||
        valSlot is num ||
        valSlot is String ||
        (valSlot is Map && valSlot.isEmpty) ||
        (valSlot is List &&
            (valSlot.isEmpty ||
                (valSlot.length == 1 &&
                    valSlot[0] is Map &&
                    (valSlot[0] as Map).isEmpty) ||
                valSlot.every((e) => e is bool || e is num || e is String)));
    if (!validVal) {
      throw _invalidFrame('Invalid @value constraint in value pattern');
    }

    if (map.containsKey('@language')) {
      final langSlot = map['@language'];
      final validLang =
          langSlot is String ||
          (langSlot is Map && langSlot.isEmpty) ||
          (langSlot is List &&
              (langSlot.isEmpty ||
                  (langSlot.length == 1 &&
                      langSlot[0] is Map &&
                      (langSlot[0] as Map).isEmpty) ||
                  langSlot.every((e) => e is String)));
      if (!validLang) {
        throw _invalidFrame('Invalid @language constraint in value pattern');
      }
    }

    if (map.containsKey('@direction')) {
      final dirSlot = map['@direction'];
      final validDir =
          (dirSlot is String && (dirSlot == 'ltr' || dirSlot == 'rtl')) ||
          (dirSlot is Map && dirSlot.isEmpty) ||
          (dirSlot is List &&
              (dirSlot.isEmpty ||
                  (dirSlot.length == 1 &&
                      dirSlot[0] is Map &&
                      (dirSlot[0] as Map).isEmpty) ||
                  dirSlot.every((e) => e == 'ltr' || e == 'rtl')));
      if (!validDir) {
        throw _invalidFrame('Invalid @direction constraint in value pattern');
      }
    }
  }

  /// Validates `@id` on a node frame (including scalar `String` `@id`s produced
  /// by Value Expansion or `@container: @id` that bypassed Step 13.4).
  void _validateNodeIdSlot(Object? val) {
    if (!_isValidIriOrWildcardSlot(val)) {
      throw _invalidFrame(
        'Node frame @id must contain valid IRIs or a wildcard {}',
      );
    }
  }

  /// Validates `@type` on a node frame (`String` IRI, `[]`, `{}`/`[{}]`,
  /// `[{'@default': List<String>}]`, or `List<String>` of valid IRIs).
  void _validateNodeTypeSlot(Object? val) {
    if (_isValidIriOrWildcardSlot(val)) {
      return;
    }
    if (val is Map<String, Object?> && _isValidDefaultTypeMap(val)) {
      return;
    }
    if (val is List &&
        val.length == 1 &&
        val[0] is Map<String, Object?> &&
        _isValidDefaultTypeMap(val[0] as Map<String, Object?>)) {
      return;
    }
    throw _invalidFrame(
      'Node frame @type must contain valid IRIs, wildcard {}, or @default IRIs',
    );
  }

  /// Whether [val] is `{}` / `[{}]`, `[]`, a valid RFC 3987 IRI `String`, or a
  /// `List` of valid RFC 3987 IRI `String`s.
  bool _isValidIriOrWildcardSlot(Object? val) {
    if (val is String) {
      return Iri.tryParse(val) != null;
    }
    if (val is Map) {
      return val.isEmpty;
    }
    if (val is List) {
      if (val.isEmpty) {
        return true;
      }
      if (val.length == 1 && val[0] is Map && (val[0] as Map).isEmpty) {
        return true;
      }
      for (var i = 0; i < val.length; i++) {
        final item = val[i];
        if (item is! String || Iri.tryParse(item) == null) {
          return false;
        }
      }
      return true;
    }
    return false;
  }

  /// Whether [map] is a valid `{'@default': ...}` `@type` default object whose
  /// default values are all valid RFC 3987 IRIs.
  bool _isValidDefaultTypeMap(Map<String, Object?> map) {
    if (map.length != 1 || !map.containsKey('@default')) {
      return false;
    }
    final rawDef = map['@default'];
    if (rawDef is String) {
      return Iri.tryParse(rawDef) != null;
    }
    if (rawDef is List && rawDef.isNotEmpty) {
      for (var i = 0; i < rawDef.length; i++) {
        final item = rawDef[i];
        if (item is! String || Iri.tryParse(item) == null) {
          return false;
        }
      }
      return true;
    }
    return false;
  }

  /// Validates an `@embed` slot (`'@always'`, `'@once'`, `'@never'`, `true`,
  /// `false`, or 1-element list thereof).
  void _validateEmbedSlot(Object? val) {
    if (_extractEmbedFlag(val) == null) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.invalidEmbedValue,
        message: 'Invalid @embed value in expanded frame',
        offendingTerm: '@embed',
        documentUrl: frameDocumentUrl,
      );
    }
  }

  /// Validates a boolean framing flag (`@explicit`, `@omitDefault`, or
  /// `@requireAll`).
  void _validateBoolFlagSlot(Object? val, String keyword) {
    if (_extractBoolFlag(val) == null) {
      throw _invalidFrame('Invalid $keyword boolean flag in expanded frame');
    }
  }

  /// Builds a [JsonLdProcessingException] with [JsonLdErrorCode.invalidFrame].
  JsonLdProcessingException _invalidFrame(String message) =>
      JsonLdProcessingException(
        code: JsonLdErrorCode.invalidFrame,
        message: message,
        documentUrl: frameDocumentUrl,
      );

  // ---------------------------------------------------------------------------
  // Quota-Bounded Three-State Memoized Frame, Value & List Pattern Matching
  // ---------------------------------------------------------------------------

  /// Filters all subjects in [subjectMap] against [subframe] under
  /// [effectiveRequireAll], caching the resulting `List<String>` slice per
  /// `(subjectMap, subframe, effectiveRequireAll)`.
  List<String> _filterFullGraphSubjects(
    Map<String, Map<String, Object?>> subjectMap,
    Map<String, Object?> subframe,
    bool effectiveRequireAll,
  ) {
    final key = _MatchTableKey(subjectMap, subframe, effectiveRequireAll);
    final cached = _fullGraphSliceCache[key];
    if (cached != null) {
      return cached;
    }

    final subjectIds = subjectMap.keys.toList(growable: false);
    if (ordered && subjectIds.length > 1) {
      subjectIds.sort(compareCodePoints);
    }

    final matched = <String>[];
    for (var i = 0; i < subjectIds.length; i++) {
      final id = subjectIds[i];
      if (_matchesNodeFrame(subjectMap, id, subframe, effectiveRequireAll)) {
        matched.add(id);
      }
    }
    _fullGraphSliceCache[key] = matched;
    return matched;
  }

  /// Evaluates whether `subjectMap[subjectId]` matches [rootSubframe] under
  /// [rootRequireAll] in `O(1)` native call-stack space with cycle-taint-safe
  /// three-state memoization.
  bool _matchesNodeFrame(
    Map<String, Map<String, Object?>> subjectMap,
    String subjectId,
    Map<String, Object?> rootSubframe,
    bool rootRequireAll,
  ) {
    if (!isJsonLdNodeObject(rootSubframe)) {
      return false;
    }
    final rootNode = subjectMap[subjectId];
    if (rootNode == null) {
      return false;
    }

    final stack = <_MatchStackFrame>[];
    var lastResult = (matched: false, hitCycle: false);

    final pushed = _tryPushNodeMatchFrame(
      stack,
      subjectMap: subjectMap,
      subjectId: subjectId,
      node: rootNode,
      subframe: rootSubframe,
      effectiveRequireAll: rootRequireAll,
      onImmediateResult: (res) => lastResult = res,
    );
    if (!pushed) {
      return lastResult.matched;
    }

    while (stack.isNotEmpty) {
      final top = stack.last;
      if (top is _NodeMatchStackFrame) {
        _stepNodeMatchFrame(stack, top, lastResult, (res) => lastResult = res);
      } else if (top is _ListMatchStackFrame) {
        _stepListMatchFrame(stack, top, lastResult, (res) => lastResult = res);
      }
    }
    return lastResult.matched;
  }

  /// Evaluates whether `listObj` (`{'@list': [...]}`) matches [listPattern]
  /// iteratively on a heap stack under `quotas.maxNestingDepth`.
  bool _matchesListPattern(
    Map<String, Map<String, Object?>> subjectMap,
    Map<String, Object?> listObj,
    Map<String, Object?> listPattern,
    bool defaultRequireAll,
  ) {
    final stack = <_MatchStackFrame>[];
    var lastResult = (matched: false, hitCycle: false);

    final pushed = _tryPushListMatchFrame(
      stack,
      subjectMap: subjectMap,
      candidateListObj: listObj,
      listPattern: listPattern,
      defaultRequireAll: defaultRequireAll,
      onImmediateResult: (res) => lastResult = res,
    );
    if (!pushed) {
      return lastResult.matched;
    }

    while (stack.isNotEmpty) {
      final top = stack.last;
      if (top is _NodeMatchStackFrame) {
        _stepNodeMatchFrame(stack, top, lastResult, (res) => lastResult = res);
      } else if (top is _ListMatchStackFrame) {
        _stepListMatchFrame(stack, top, lastResult, (res) => lastResult = res);
      }
    }
    return lastResult.matched;
  }

  /// Attempts to resolve `(subjectMap, subjectId, subframe,
  /// effectiveRequireAll)` from memoization or synchronous `@id`, `@type`, and
  /// `match none` (`[]`) constraints, pushing a [_NodeMatchStackFrame] onto
  /// [stack] only when non-keyword properties require iterative evaluation.
  bool _tryPushNodeMatchFrame(
    List<_MatchStackFrame> stack, {
    required Map<String, Map<String, Object?>> subjectMap,
    required String subjectId,
    required Map<String, Object?> node,
    required Map<String, Object?> subframe,
    required bool effectiveRequireAll,
    required void Function(({bool matched, bool hitCycle})) onImmediateResult,
  }) {
    if (!isJsonLdNodeObject(subframe)) {
      onImmediateResult((matched: false, hitCycle: false));
      return false;
    }

    final tableKey = _MatchTableKey(subjectMap, subframe, effectiveRequireAll);
    final subjectMemo = _matchMemo.putIfAbsent(
      tableKey,
      () => <String, _MatchMemoState>{},
    );
    final existing = subjectMemo[subjectId];
    if (existing != null) {
      switch (existing) {
        case _MatchMemoState.matched:
          onImmediateResult((matched: true, hitCycle: false));
        case _MatchMemoState.unmatched:
          onImmediateResult((matched: false, hitCycle: false));
        case _MatchMemoState.inProgress:
          onImmediateResult((matched: false, hitCycle: true));
      }
      return false;
    }

    _debitMatchProbe();
    _checkMatchStackDepth(stack.length + 1);

    final hasIdConstraint = subframe.containsKey('@id');
    final hasNonDefaultTypeConstraint =
        subframe.containsKey('@type') &&
        !_isDefaultOnlyTypeSlot(subframe['@type']);

    final nonKeywordProps = <String>[
      for (final k in subframe.keys)
        if (!isJsonLdKeyword(k)) k,
    ];

    // Zero matchable constraints -> every node matches.
    if (!hasIdConstraint &&
        !hasNonDefaultTypeConstraint &&
        nonKeywordProps.isEmpty) {
      subjectMemo[subjectId] = _MatchMemoState.matched;
      onImmediateResult((matched: true, hitCycle: false));
      return false;
    }

    var realMatchCount = 0;

    if (hasIdConstraint) {
      if (!_nodeIdMatches(node['@id'], subframe['@id'])) {
        subjectMemo[subjectId] = _MatchMemoState.unmatched;
        onImmediateResult((matched: false, hitCycle: false));
        return false;
      }
      realMatchCount++;
    }

    if (hasNonDefaultTypeConstraint) {
      if (!_nodeTypeMatches(node['@type'], subframe['@type'])) {
        subjectMemo[subjectId] = _MatchMemoState.unmatched;
        onImmediateResult((matched: false, hitCycle: false));
        return false;
      }
      realMatchCount++;
    }

    // Pre-scan all `[]` (`match none`) vetoes across every non-keyword property
    // so OR matching never short-circuits past a `match none` veto.
    final remainingProps = <String>[];
    for (var i = 0; i < nonKeywordProps.length; i++) {
      final prop = nonKeywordProps[i];
      final rawPropPattern = subframe[prop];
      final nodeVals = node[prop];
      final valList = nodeVals is List<Object?> ? nodeVals : const <Object?>[];
      if (rawPropPattern is List && rawPropPattern.isEmpty) {
        if (valList.isNotEmpty) {
          subjectMemo[subjectId] = _MatchMemoState.unmatched;
          onImmediateResult((matched: false, hitCycle: false));
          return false;
        }
        realMatchCount++;
      } else {
        remainingProps.add(prop);
      }
    }

    if (remainingProps.isEmpty) {
      final matched = realMatchCount > 0;
      subjectMemo[subjectId] = matched
          ? _MatchMemoState.matched
          : _MatchMemoState.unmatched;
      onImmediateResult((matched: matched, hitCycle: false));
      return false;
    }

    // Under `requireAll == false`, if `@id`, `@type`, or an empty `[]` property
    // already produced a real match and all `[]` vetoes passed, the node is
    // guaranteed to match without probing remaining OR branches.
    if (!effectiveRequireAll && realMatchCount > 0) {
      subjectMemo[subjectId] = _MatchMemoState.matched;
      onImmediateResult((matched: true, hitCycle: false));
      return false;
    }

    subjectMemo[subjectId] = _MatchMemoState.inProgress;
    stack.add(
      _NodeMatchStackFrame(
        subjectMap: subjectMap,
        subjectMemo: subjectMemo,
        subjectId: subjectId,
        node: node,
        subframe: subframe,
        effectiveRequireAll: effectiveRequireAll,
        props: remainingProps,
        realMatchCount: realMatchCount,
      ),
    );
    return true;
  }

  /// Advances one step of [_NodeMatchStackFrame] on [stack].
  void _stepNodeMatchFrame(
    List<_MatchStackFrame> stack,
    _NodeMatchStackFrame frame,
    ({bool matched, bool hitCycle}) childResult,
    void Function(({bool matched, bool hitCycle})) setResult,
  ) {
    // 1. Incorporate result from any child node-frame or list-pattern probe.
    if (frame.waitingForCandidate) {
      frame.waitingForCandidate = false;
      if (childResult.matched) {
        // Current property achieved a real match!
        frame.realMatchCount++;
        frame.activePropCandidates = null;
        if (!frame.effectiveRequireAll) {
          // All `[]` vetoes were pre-checked, so a single real match suffices.
          frame.subjectMemo[frame.subjectId] = _MatchMemoState.matched;
          stack.removeLast();
          setResult((matched: true, hitCycle: false));
          return;
        }
      } else {
        if (childResult.hitCycle) {
          frame.currentPropHitCycle = true;
        }
        if (_advancePropertyCandidates(stack, frame, setResult)) {
          return;
        }
      }
    }

    // 2. Continue scanning remaining properties on `frame`.
    while (frame.propIdx < frame.props.length) {
      final prop = frame.props[frame.propIdx++];
      final rawPropPattern = frame.subframe[prop];
      final propFrame =
          (rawPropPattern is List &&
              rawPropPattern.isNotEmpty &&
              rawPropPattern[0] is Map<String, Object?>)
          ? rawPropPattern[0] as Map<String, Object?>
          : const <String, Object?>{};

      final rawVals = frame.node[prop];
      final valList = rawVals is List<Object?> ? rawVals : const <Object?>[];

      // Absent property on `node`:
      if (valList.isEmpty) {
        final isDefaultOnlyWildcard =
            propFrame.containsKey('@default') && isWildcardNodeFrame(propFrame);
        if (isDefaultOnlyWildcard) {
          // Satisfies `requireAll: true` without counting as a real data match.
          continue;
        }
        if (frame.effectiveRequireAll) {
          // Unconditional failure (`!hitCycle`) under `requireAll: true`.
          frame.subjectMemo[frame.subjectId] = _MatchMemoState.unmatched;
          stack.removeLast();
          setResult((matched: false, hitCycle: false));
          return;
        }
        continue;
      }

      // Present non-empty `node[prop]`:
      if (isWildcardNodeFrame(propFrame)) {
        frame.realMatchCount++;
        if (!frame.effectiveRequireAll) {
          frame.subjectMemo[frame.subjectId] = _MatchMemoState.matched;
          stack.removeLast();
          setResult((matched: true, hitCycle: false));
          return;
        }
        continue;
      }

      if (isJsonLdValueObject(propFrame)) {
        var matchedAnyVal = false;
        for (var i = 0; i < valList.length; i++) {
          final item = valList[i];
          if (isJsonLdValueObject(item) &&
              _matchesValuePattern(propFrame, item as Map<String, Object?>)) {
            matchedAnyVal = true;
            break;
          }
        }
        if (matchedAnyVal) {
          frame.realMatchCount++;
          if (!frame.effectiveRequireAll) {
            frame.subjectMemo[frame.subjectId] = _MatchMemoState.matched;
            stack.removeLast();
            setResult((matched: true, hitCycle: false));
            return;
          }
        } else if (frame.effectiveRequireAll) {
          frame.subjectMemo[frame.subjectId] = _MatchMemoState.unmatched;
          stack.removeLast();
          setResult((matched: false, hitCycle: false));
          return;
        }
        continue;
      }

      // Either a `@list` pattern or a non-wildcard child node frame: iterate
      // candidate items on the unified match stack.
      frame.activePropFrame = propFrame;
      frame.activePropIsListPattern = isJsonLdListObject(propFrame);
      frame.activePropCandidates = valList;
      frame.candidateIdx = 0;
      frame.currentPropHitCycle = false;
      if (_advancePropertyCandidates(stack, frame, setResult)) {
        return;
      }
    }

    // 3. All properties evaluated: compute final order-independent decision.
    stack.removeLast();
    if (frame.effectiveRequireAll) {
      if (!frame.failedRequireAllViaCycle && frame.realMatchCount > 0) {
        frame.subjectMemo[frame.subjectId] = _MatchMemoState.matched;
        setResult((matched: true, hitCycle: false));
      } else if (frame.failedRequireAllViaCycle) {
        // Do not cache cycle-tainted failure as `unmatched`.
        frame.subjectMemo.remove(frame.subjectId);
        setResult((matched: false, hitCycle: true));
      } else {
        frame.subjectMemo[frame.subjectId] = _MatchMemoState.unmatched;
        setResult((matched: false, hitCycle: false));
      }
    } else {
      if (frame.realMatchCount > 0) {
        frame.subjectMemo[frame.subjectId] = _MatchMemoState.matched;
        setResult((matched: true, hitCycle: false));
      } else if (frame.anyFailedPropHitCycle) {
        frame.subjectMemo.remove(frame.subjectId);
        setResult((matched: false, hitCycle: true));
      } else {
        frame.subjectMemo[frame.subjectId] = _MatchMemoState.unmatched;
        setResult((matched: false, hitCycle: false));
      }
    }
  }

  /// Advances across candidate `node[prop]` items for the active `@list` or
  /// child node-frame pattern on [frame], returning `true` if a child stack
  /// frame was pushed or `frame` itself terminated early.
  bool _advancePropertyCandidates(
    List<_MatchStackFrame> stack,
    _NodeMatchStackFrame frame,
    void Function(({bool matched, bool hitCycle})) setResult,
  ) {
    final candidates = frame.activePropCandidates!;
    final propFrame = frame.activePropFrame!;

    while (frame.candidateIdx < candidates.length) {
      final item = candidates[frame.candidateIdx++];
      if (frame.activePropIsListPattern) {
        if (!isJsonLdListObject(item)) {
          continue;
        }
        var syncRes = (matched: false, hitCycle: false);
        final pushed = _tryPushListMatchFrame(
          stack,
          subjectMap: frame.subjectMap,
          candidateListObj: item as Map<String, Object?>,
          listPattern: propFrame,
          defaultRequireAll: requireAll,
          onImmediateResult: (r) => syncRes = r,
        );
        if (pushed) {
          frame.waitingForCandidate = true;
          return true;
        }
        if (syncRes.matched) {
          frame.realMatchCount++;
          frame.activePropCandidates = null;
          if (!frame.effectiveRequireAll) {
            frame.subjectMemo[frame.subjectId] = _MatchMemoState.matched;
            stack.removeLast();
            setResult((matched: true, hitCycle: false));
            return true;
          }
          return false;
        }
        if (syncRes.hitCycle) {
          frame.currentPropHitCycle = true;
        }
      } else {
        if (!isJsonLdNodeObject(item)) {
          continue;
        }
        final refId = (item as Map<String, Object?>)['@id'];
        if (refId is! String) {
          continue;
        }
        final targetNode = frame.subjectMap[refId];
        if (targetNode == null) {
          continue;
        }
        final childReqAll =
            _extractBoolFlag(propFrame['@requireAll']) ?? requireAll;
        var syncRes = (matched: false, hitCycle: false);
        final pushed = _tryPushNodeMatchFrame(
          stack,
          subjectMap: frame.subjectMap,
          subjectId: refId,
          node: targetNode,
          subframe: propFrame,
          effectiveRequireAll: childReqAll,
          onImmediateResult: (r) => syncRes = r,
        );
        if (pushed) {
          frame.waitingForCandidate = true;
          return true;
        }
        if (syncRes.matched) {
          frame.realMatchCount++;
          frame.activePropCandidates = null;
          if (!frame.effectiveRequireAll) {
            frame.subjectMemo[frame.subjectId] = _MatchMemoState.matched;
            stack.removeLast();
            setResult((matched: true, hitCycle: false));
            return true;
          }
          return false;
        }
        if (syncRes.hitCycle) {
          frame.currentPropHitCycle = true;
        }
      }
    }

    // Exhausted all candidates for this property with zero matches.
    frame.activePropCandidates = null;
    if (frame.currentPropHitCycle) {
      frame.anyFailedPropHitCycle = true;
    }
    if (frame.effectiveRequireAll) {
      if (!frame.currentPropHitCycle) {
        // Unconditional `requireAll: true` failure -> safe to cache `unmatched`.
        frame.subjectMemo[frame.subjectId] = _MatchMemoState.unmatched;
        stack.removeLast();
        setResult((matched: false, hitCycle: false));
        return true;
      }
      // Cycle-tainted `requireAll: true` failure -> continue checking remaining
      // properties in case a subsequent property fails unconditionally.
      frame.failedRequireAllViaCycle = true;
    }
    return false;
  }

  /// Evaluates synchronous `@list` pattern cases (`[]`, `[{}]`, or value
  /// patterns) or pushes a [_ListMatchStackFrame] onto [stack] for nested
  /// `@list` or node-frame element patterns.
  bool _tryPushListMatchFrame(
    List<_MatchStackFrame> stack, {
    required Map<String, Map<String, Object?>> subjectMap,
    required Map<String, Object?> candidateListObj,
    required Map<String, Object?> listPattern,
    required bool defaultRequireAll,
    required void Function(({bool matched, bool hitCycle})) onImmediateResult,
  }) {
    final rawVList = candidateListObj['@list'];
    final vList = rawVList is List<Object?> ? rawVList : const <Object?>[];
    final rawPList = listPattern['@list'];
    final pList = rawPList is List ? rawPList : const <Object?>[];

    if (pList.isEmpty) {
      onImmediateResult((matched: vList.isEmpty, hitCycle: false));
      return false;
    }

    final elemPattern = pList[0];
    if (elemPattern is! Map<String, Object?>) {
      onImmediateResult((matched: false, hitCycle: false));
      return false;
    }

    // `[{}]` wildcard matches any non-empty `@list`.
    if (elemPattern.isEmpty) {
      onImmediateResult((matched: vList.isNotEmpty, hitCycle: false));
      return false;
    }

    if (vList.isEmpty) {
      onImmediateResult((matched: false, hitCycle: false));
      return false;
    }

    // Value pattern inside `@list` evaluates synchronously in `O(|vList|)`.
    if (isJsonLdValueObject(elemPattern)) {
      for (var i = 0; i < vList.length; i++) {
        final item = vList[i];
        if (isJsonLdValueObject(item) &&
            _matchesValuePattern(elemPattern, item as Map<String, Object?>)) {
          onImmediateResult((matched: true, hitCycle: false));
          return false;
        }
      }
      onImmediateResult((matched: false, hitCycle: false));
      return false;
    }

    _checkMatchStackDepth(stack.length + 1);
    stack.add(
      _ListMatchStackFrame(
        subjectMap: subjectMap,
        vList: vList,
        elemPattern: elemPattern,
        elemIsNestedList: isJsonLdListObject(elemPattern),
        defaultRequireAll: defaultRequireAll,
      ),
    );
    return true;
  }

  /// Advances one step of [_ListMatchStackFrame] on [stack].
  void _stepListMatchFrame(
    List<_MatchStackFrame> stack,
    _ListMatchStackFrame frame,
    ({bool matched, bool hitCycle}) childResult,
    void Function(({bool matched, bool hitCycle})) setResult,
  ) {
    if (frame.waitingForChild) {
      frame.waitingForChild = false;
      if (childResult.matched) {
        stack.removeLast();
        setResult((matched: true, hitCycle: false));
        return;
      }
      if (childResult.hitCycle) {
        frame.anyChildHitCycle = true;
      }
    }

    while (frame.index < frame.vList.length) {
      final item = frame.vList[frame.index++];
      if (frame.elemIsNestedList) {
        if (!isJsonLdListObject(item)) {
          continue;
        }
        var syncRes = (matched: false, hitCycle: false);
        final pushed = _tryPushListMatchFrame(
          stack,
          subjectMap: frame.subjectMap,
          candidateListObj: item as Map<String, Object?>,
          listPattern: frame.elemPattern,
          defaultRequireAll: frame.defaultRequireAll,
          onImmediateResult: (r) => syncRes = r,
        );
        if (pushed) {
          frame.waitingForChild = true;
          return;
        }
        if (syncRes.matched) {
          stack.removeLast();
          setResult((matched: true, hitCycle: false));
          return;
        }
        if (syncRes.hitCycle) {
          frame.anyChildHitCycle = true;
        }
      } else {
        if (!isJsonLdNodeObject(item)) {
          continue;
        }
        final refId = (item as Map<String, Object?>)['@id'];
        if (refId is! String) {
          continue;
        }
        final targetNode = frame.subjectMap[refId];
        if (targetNode == null) {
          continue;
        }
        final childReqAll =
            _extractBoolFlag(frame.elemPattern['@requireAll']) ??
            frame.defaultRequireAll;
        var syncRes = (matched: false, hitCycle: false);
        final pushed = _tryPushNodeMatchFrame(
          stack,
          subjectMap: frame.subjectMap,
          subjectId: refId,
          node: targetNode,
          subframe: frame.elemPattern,
          effectiveRequireAll: childReqAll,
          onImmediateResult: (r) => syncRes = r,
        );
        if (pushed) {
          frame.waitingForChild = true;
          return;
        }
        if (syncRes.matched) {
          stack.removeLast();
          setResult((matched: true, hitCycle: false));
          return;
        }
        if (syncRes.hitCycle) {
          frame.anyChildHitCycle = true;
        }
      }
    }

    stack.removeLast();
    setResult((matched: false, hitCycle: frame.anyChildHitCycle));
  }

  /// Evaluates W3C JSON-LD 1.1 Framing Section 4.3 Value Pattern Matching
  /// (fixing the Section 4.3 `"or null"` bug and supporting scalar/list slots,
  /// `@direction`, and `@type: @json` wildcards and structural comparison).
  bool _matchesValuePattern(
    Map<String, Object?> pattern,
    Map<String, Object?> candidate,
  ) {
    final rawCandType = candidate['@type'];
    final String? candType = rawCandType is String
        ? rawCandType
        : (rawCandType is List &&
                  rawCandType.isNotEmpty &&
                  rawCandType[0] is String
              ? rawCandType[0] as String
              : null);
    final candLang = candidate['@language'] as String?;
    final candDir = candidate['@direction'] as String?;

    if (!_metadataSlotMatches(
      pattern['@type'],
      candType,
      caseInsensitive: false,
    )) {
      return false;
    }
    if (!_metadataSlotMatches(
      pattern['@language'],
      candLang,
      caseInsensitive: true,
    )) {
      return false;
    }
    if (!_metadataSlotMatches(
      pattern['@direction'],
      candDir,
      caseInsensitive: true,
    )) {
      return false;
    }

    final actualValue = candidate['@value'];
    final hasPatternValue = pattern.containsKey('@value');
    final patternValue = pattern['@value'];

    if (candType == '@json') {
      if (!hasPatternValue || _isWildcardPatternSlot(patternValue)) {
        return true;
      }
      if (patternValue is List &&
          patternValue.isEmpty &&
          _isWildcardPatternSlot(pattern['@type'])) {
        return false;
      }
      return jsonStructuralEquals(actualValue, patternValue);
    }

    if (!hasPatternValue || _isWildcardPatternSlot(patternValue)) {
      return actualValue != null;
    }
    if (patternValue is List) {
      if (patternValue.isEmpty) {
        return false;
      }
      for (var i = 0; i < patternValue.length; i++) {
        if (jsonStructuralEquals(actualValue, patternValue[i])) {
          return true;
        }
      }
      return false;
    }
    return jsonStructuralEquals(actualValue, patternValue);
  }

  /// Whether [candidateSlot] satisfies a value-pattern metadata slot (`@type`,
  /// `@language`, or `@direction`).
  bool _metadataSlotMatches(
    Object? patternSlot,
    String? candidateSlot, {
    required bool caseInsensitive,
  }) {
    if (patternSlot == null || (patternSlot is List && patternSlot.isEmpty)) {
      return candidateSlot == null;
    }
    if (_isWildcardPatternSlot(patternSlot)) {
      return candidateSlot != null;
    }
    if (candidateSlot == null) {
      return false;
    }
    if (patternSlot is String) {
      return caseInsensitive
          ? candidateSlot.toLowerCase() == patternSlot.toLowerCase()
          : candidateSlot == patternSlot;
    }
    if (patternSlot is List) {
      final normCand = caseInsensitive
          ? candidateSlot.toLowerCase()
          : candidateSlot;
      for (var i = 0; i < patternSlot.length; i++) {
        final p = patternSlot[i];
        if (p is String) {
          final normP = caseInsensitive ? p.toLowerCase() : p;
          if (normCand == normP) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Whether `node['@id']` matches `subframe['@id']` (`[]` never matches; `{}`
  /// / `[{}]` matches any subject; scalar `String` or `List<String>` matches by
  /// exact IRI equality).
  bool _nodeIdMatches(Object? nodeId, Object? patternId) {
    if (_isWildcardPatternSlot(patternId)) {
      return true;
    }
    if (nodeId is! String) {
      return false;
    }
    if (patternId is String) {
      return nodeId == patternId;
    }
    if (patternId is List) {
      if (patternId.isEmpty) {
        return false;
      }
      return patternId.contains(nodeId);
    }
    return false;
  }

  /// Whether `node['@type']` matches a non-default `subframe['@type']` (`[]`
  /// matches nodes lacking `@type`; `{}` / `[{}]` matches nodes with `>= 1`
  /// `@type`; scalar `String` or `List<String>` matches any intersecting type).
  bool _nodeTypeMatches(Object? rawNodeTypes, Object? patternTypes) {
    final List<Object?> nodeTypes = rawNodeTypes is List<Object?>
        ? rawNodeTypes
        : (rawNodeTypes is List
              ? List<Object?>.of(rawNodeTypes)
              : (rawNodeTypes is String
                    ? <Object?>[rawNodeTypes]
                    : const <Object?>[]));

    if (_isWildcardPatternSlot(patternTypes)) {
      return nodeTypes.isNotEmpty;
    }
    if (patternTypes is String) {
      return nodeTypes.contains(patternTypes);
    }
    if (patternTypes is List) {
      if (patternTypes.isEmpty) {
        return nodeTypes.isEmpty;
      }
      for (var i = 0; i < nodeTypes.length; i++) {
        if (patternTypes.contains(nodeTypes[i])) {
          return true;
        }
      }
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // Cursor-Indexed Framing (§4.1), Amplification Quotas & Lazy @reverse
  // ---------------------------------------------------------------------------

  /// Pushes a [_SubjectsFramingCursor] onto [framingStack] after checking
  /// `quotas.maxNestingDepth`.
  void _pushSubjectsCursor(
    List<_FramingStackItem> framingStack, {
    required String graphName,
    required Map<String, Map<String, Object?>> subjectMap,
    required Map<String, Object?> frame,
    required bool embedded,
    required String? activeProperty,
    required bool isFullGraph,
    required String? singleSubjectId,
    required List<Object?>? targetList,
    required Map<String, Object?>? targetMap,
    required String? targetKey,
    required bool isRootResultsTarget,
    required String? pushedActiveGraph,
  }) {
    _checkFramingStackDepth(framingStack.length + 1);
    final frameEmbed = _extractEmbedFlag(frame['@embed']) ?? embed;
    final frameExplicit = _extractBoolFlag(frame['@explicit']) ?? explicit;
    final frameRequireAll =
        _extractBoolFlag(frame['@requireAll']) ?? requireAll;
    final frameOmitDefault =
        _extractBoolFlag(frame['@omitDefault']) ?? omitDefault;

    final List<String> matchedSubjects;
    if (isFullGraph) {
      matchedSubjects = _filterFullGraphSubjects(
        subjectMap,
        frame,
        frameRequireAll,
      );
    } else {
      final id = singleSubjectId!;
      matchedSubjects =
          _matchesNodeFrame(subjectMap, id, frame, frameRequireAll)
          ? <String>[id]
          : const <String>[];
    }

    framingStack.add(
      _SubjectsFramingCursor(
        graphName: graphName,
        subjectMap: subjectMap,
        frame: frame,
        embedded: embedded,
        activeProperty: activeProperty,
        targetList: targetList,
        targetMap: targetMap,
        targetKey: targetKey,
        isRootResultsTarget: isRootResultsTarget,
        pushedActiveGraph: pushedActiveGraph,
        frameEmbed: frameEmbed,
        frameExplicit: frameExplicit,
        frameRequireAll: frameRequireAll,
        frameOmitDefault: frameOmitDefault,
        matchedSubjects: matchedSubjects,
      ),
    );
  }

  /// Advances one state transition of [_SubjectsFramingCursor] on
  /// [framingStack].
  void _stepSubjectsCursor(
    List<_FramingStackItem> framingStack,
    _SubjectsFramingCursor cursor,
  ) {
    switch (cursor.stage) {
      case _SubjectStage.enterSubject:
        while (cursor.subjectIdx < cursor.matchedSubjects.length) {
          final id = cursor.matchedSubjects[cursor.subjectIdx++];
          final node = cursor.subjectMap[id];
          if (node == null) {
            continue;
          }

          // Reset `uniqueEmbeds` only on root top-level matched subjects.
          if (!cursor.embedded && cursor.activeProperty == null) {
            _uniqueEmbeds.clear();
          }

          // Step 4.2: skip non-embedded subjects already embedded in the same
          // named `@graph` or `@included` pass.
          if (!cursor.embedded &&
              (_uniqueEmbeds[cursor.graphName]?.contains(id) ?? false)) {
            continue;
          }

          // Steps 4.3 & 4.4: emit `{'@id': id}` reference on `@never`, ancestor
          // cycle within `graphName`, or `@once` repeat encounter.
          if (cursor.embedded) {
            final isCycle = _activeEmbedAncestors.contains((
              cursor.graphName,
              id,
            ));
            final isRepeatedOnce =
                cursor.frameEmbed == JsonLdEmbed.once &&
                (_uniqueEmbeds[cursor.graphName]?.contains(id) ?? false);
            if (cursor.frameEmbed == JsonLdEmbed.never ||
                isCycle ||
                isRepeatedOnce) {
              _debitOutputUnits(1); // `{'@id': id}` stub map
              _appendToCursorParent(cursor, <String, Object?>{'@id': id});
              continue;
            }
          }

          // Begin inline framing of `(id, node)`:
          _uniqueEmbeds.putIfAbsent(cursor.graphName, () => <String>{}).add(id);
          _activeEmbedAncestors.add((cursor.graphName, id));
          _debitOutputUnits(1); // `output` node map
          cursor.currentSubjectId = id;
          cursor.currentNode = node;
          cursor.currentOutput = <String, Object?>{'@id': id};
          cursor.stage = _SubjectStage.namedGraphStep4_5;
          return;
        }

        if (cursor.pushedActiveGraph != null) {
          _activeGraphs.remove(cursor.pushedActiveGraph);
        }
        framingStack.removeLast();

      case _SubjectStage.namedGraphStep4_5:
        cursor.stage = _SubjectStage.includedStep4_6;
        final id = cursor.currentSubjectId!;
        if (id != '@merged' &&
            id != '@default' &&
            graphMap.containsKey(id) &&
            !_activeGraphs.contains(id)) {
          final bool recurse;
          final Map<String, Object?> graphSubframe;
          if (!cursor.frame.containsKey('@graph')) {
            recurse = cursor.graphName != '@merged';
            graphSubframe = const <String, Object?>{};
          } else {
            recurse = true;
            final rawG = cursor.frame['@graph'];
            graphSubframe =
                (rawG is List &&
                    rawG.isNotEmpty &&
                    rawG[0] is Map<String, Object?>)
                ? rawG[0] as Map<String, Object?>
                : const <String, Object?>{};
          }
          if (recurse) {
            _uniqueEmbeds[id] = <String>{};
            _activeGraphs.add(id);
            _pushSubjectsCursor(
              framingStack,
              graphName: id,
              subjectMap: graphMap[id]!,
              frame: graphSubframe,
              embedded: false,
              activeProperty: '@graph',
              isFullGraph: true,
              singleSubjectId: null,
              targetList: null,
              targetMap: cursor.currentOutput,
              targetKey: '@graph',
              isRootResultsTarget: false,
              pushedActiveGraph: id,
            );
            return;
          }
        }

      case _SubjectStage.includedStep4_6:
        if (cursor.includedSubframes == null) {
          final rawInc = cursor.frame['@included'];
          if (rawInc is List<Object?> && rawInc.isNotEmpty) {
            cursor.includedSubframes = rawInc;
            cursor.includedIdx = 0;
          } else {
            cursor.stage = _SubjectStage.prepareNodePropertiesStep4_7;
            return;
          }
        }
        if (cursor.includedIdx < cursor.includedSubframes!.length) {
          final incSubframe =
              cursor.includedSubframes![cursor.includedIdx++]
                  as Map<String, Object?>;
          _pushSubjectsCursor(
            framingStack,
            graphName: cursor.graphName,
            subjectMap: cursor.subjectMap,
            frame: incSubframe,
            embedded: false,
            activeProperty: '@included',
            isFullGraph: true,
            singleSubjectId: null,
            targetList: null,
            targetMap: cursor.currentOutput,
            targetKey: '@included',
            isRootResultsTarget: false,
            pushedActiveGraph: null,
          );
          return;
        }
        cursor.includedSubframes = null;
        cursor.stage = _SubjectStage.prepareNodePropertiesStep4_7;

      case _SubjectStage.prepareNodePropertiesStep4_7:
        final node = cursor.currentNode!;
        final props = node.keys.toList(growable: false);
        if (ordered && props.length > 1) {
          props.sort(compareCodePoints);
        }
        cursor.nodeProps = props;
        cursor.propIdx = 0;
        cursor.currentPropObjects = null;
        cursor.stage = _SubjectStage.nodePropertiesLoopStep4_7;

      case _SubjectStage.nodePropertiesLoopStep4_7:
        final output = cursor.currentOutput!;
        if (cursor.currentPropObjects != null) {
          final objects = cursor.currentPropObjects!;
          final prop = cursor.currentProp!;
          final propFrame = cursor.currentPropFrame!;

          while (cursor.propObjIdx < objects.length) {
            final item = objects[cursor.propObjIdx++];
            if (isJsonLdListObject(item)) {
              if (cursor.currentPropIsValuePattern ||
                  (!cursor.currentPropIsWildcard &&
                      !cursor.currentPropIsListPattern)) {
                continue;
              }
              final itemMap = item as Map<String, Object?>;
              if (cursor.currentPropIsListPattern &&
                  !_matchesListPattern(
                    cursor.subjectMap,
                    itemMap,
                    propFrame,
                    cursor.frameRequireAll,
                  )) {
                continue;
              }
              final childTargetList = <Object?>[];
              final newListMap = <String, Object?>{
                '@list': childTargetList,
                if (itemMap.containsKey('@index')) '@index': itemMap['@index'],
              };
              _debitOutputUnits(2); // 1 `@list` map + 1 slot on `output[prop]`
              _appendPropertyValue(output, prop, newListMap);

              final rawSrcList = itemMap['@list'];
              final srcList = rawSrcList is List<Object?>
                  ? rawSrcList
                  : const <Object?>[];
              if (srcList.isNotEmpty) {
                _checkFramingStackDepth(framingStack.length + 1);
                framingStack.add(
                  _ListFramingCursor(
                    graphName: cursor.graphName,
                    subjectMap: cursor.subjectMap,
                    sourceList: srcList,
                    targetList: childTargetList,
                    activeListPattern: cursor.currentPropIsListPattern
                        ? propFrame
                        : null,
                    implicitSubframe: _canonicalImplicitSubframe(
                      cursor.frameEmbed,
                      cursor.frameExplicit,
                      cursor.frameRequireAll,
                    ),
                  ),
                );
                return;
              }
              continue;
            }

            if (isJsonLdValueObject(item)) {
              if (cursor.currentPropIsListPattern ||
                  (!cursor.currentPropIsWildcard &&
                      !cursor.currentPropIsValuePattern)) {
                continue;
              }
              final valMap = item as Map<String, Object?>;
              if (cursor.currentPropIsValuePattern &&
                  !_matchesValuePattern(propFrame, valMap)) {
                continue;
              }
              var units = 1; // 1 slot unit on `output[prop]`
              if (valMap['@type'] == '@json') {
                units += _memoizedSubtreeUnits(valMap['@value']);
              }
              _debitOutputUnits(units);
              _appendPropertyValue(output, prop, valMap);
              continue;
            }

            if (isJsonLdNodeObject(item)) {
              if (cursor.currentPropIsValuePattern ||
                  cursor.currentPropIsListPattern) {
                continue;
              }
              final refId = (item as Map<String, Object?>)['@id'];
              if (refId is! String) {
                continue;
              }
              final subReqAll =
                  _extractBoolFlag(propFrame['@requireAll']) ?? requireAll;
              if (_matchesNodeFrame(
                cursor.subjectMap,
                refId,
                propFrame,
                subReqAll,
              )) {
                _pushSubjectsCursor(
                  framingStack,
                  graphName: cursor.graphName,
                  subjectMap: cursor.subjectMap,
                  frame: propFrame,
                  embedded: true,
                  activeProperty: prop,
                  isFullGraph: false,
                  singleSubjectId: refId,
                  targetList: null,
                  targetMap: output,
                  targetKey: prop,
                  isRootResultsTarget: false,
                  pushedActiveGraph: null,
                );
                return;
              }
            }
          }
          cursor.currentPropObjects = null;
        }

        final node = cursor.currentNode!;
        final props = cursor.nodeProps!;
        while (cursor.propIdx < props.length) {
          final prop = props[cursor.propIdx++];
          final objects = node[prop];

          if (isJsonLdKeyword(prop)) {
            if (prop == '@id') {
              continue;
            }
            if (prop == '@type') {
              if (objects is List) {
                _debitOutputUnits(objects.length);
                output['@type'] = List<Object?>.of(objects);
              } else if (objects is String) {
                _debitOutputUnits(1);
                output['@type'] = <Object?>[objects];
              }
            } else {
              output[prop] = objects;
            }
            continue;
          }

          if (!cursor.frame.containsKey(prop)) {
            if (cursor.frameExplicit) {
              continue;
            }
            cursor.currentProp = prop;
            cursor.currentPropFrame = _canonicalImplicitSubframe(
              cursor.frameEmbed,
              cursor.frameExplicit,
              cursor.frameRequireAll,
            );
            cursor.currentPropIsWildcard = true;
            cursor.currentPropIsValuePattern = false;
            cursor.currentPropIsListPattern = false;
          } else {
            final rawSub = cursor.frame[prop];
            if (rawSub is! List || rawSub.isEmpty) {
              continue;
            }
            final pf = rawSub[0] as Map<String, Object?>;
            cursor.currentProp = prop;
            cursor.currentPropFrame = pf;
            cursor.currentPropIsValuePattern = isJsonLdValueObject(pf);
            cursor.currentPropIsListPattern =
                !cursor.currentPropIsValuePattern && isJsonLdListObject(pf);
            cursor.currentPropIsWildcard =
                !cursor.currentPropIsValuePattern &&
                !cursor.currentPropIsListPattern &&
                isWildcardNodeFrame(pf);
          }

          if (objects is List<Object?> && objects.isNotEmpty) {
            cursor.currentPropObjects = objects;
            cursor.propObjIdx = 0;
            return;
          }
        }

        cursor.stage = _SubjectStage.defaultsAndReverseStep4_7_4;

      case _SubjectStage.defaultsAndReverseStep4_7_4:
        final output = cursor.currentOutput!;
        final frameMap = cursor.frame;

        // Direct `@type` `@default` injection without `@preserve` (`#t0064`).
        if (!output.containsKey('@type') &&
            !cursor.frameOmitDefault &&
            frameMap.containsKey('@type')) {
          final defaultTypes = _extractDefaultTypeList(frameMap['@type']);
          if (defaultTypes != null && defaultTypes.isNotEmpty) {
            _debitOutputUnits(defaultTypes.length);
            output['@type'] = List<Object?>.of(defaultTypes);
          }
        }

        // Step 4.7.4: non-keyword absent property `@default` / `'@null'`
        // synthesis wrapped in `{'@preserve': ...}`.
        final frameKeys = frameMap.keys.toList(growable: false);
        if (ordered && frameKeys.length > 1) {
          frameKeys.sort(compareCodePoints);
        }
        for (var i = 0; i < frameKeys.length; i++) {
          final prop = frameKeys[i];
          if (isJsonLdKeyword(prop) || output.containsKey(prop)) {
            continue;
          }
          final rawObjects = frameMap[prop];
          final Map<String, Object?> propFrame =
              (rawObjects is List &&
                  rawObjects.isNotEmpty &&
                  rawObjects[0] is Map<String, Object?>)
              ? rawObjects[0] as Map<String, Object?>
              : const <String, Object?>{};
          final propOmitDefault =
              _extractBoolFlag(propFrame['@omitDefault']) ??
              cursor.frameOmitDefault;
          if (propOmitDefault) {
            continue;
          }

          final hasExplicitDefault = propFrame.containsKey('@default');
          final List<Object?> defaultList;
          var units = 2; // 1 slot unit on `output[prop]` + 1 `@preserve` map
          if (hasExplicitDefault) {
            final rawDef = propFrame['@default'];
            defaultList = rawDef is List<Object?> ? rawDef : <Object?>[rawDef];
            units += 1 + defaultList.length;
            for (var j = 0; j < defaultList.length; j++) {
              units += _memoizedSubtreeUnits(defaultList[j]);
            }
          } else {
            defaultList = const <Object?>['@null'];
          }
          _debitOutputUnits(units);
          _hasPreserveWrapper = true;
          output[prop] = <Object?>[
            <String, Object?>{'@preserve': defaultList},
          ];
        }

        // Step 4.7.5 setup (`@reverse`):
        final rawRev = frameMap['@reverse'];
        if (rawRev is Map<String, Object?> && rawRev.isNotEmpty) {
          final rKeys = rawRev.keys.toList(growable: false);
          if (ordered && rKeys.length > 1) {
            rKeys.sort(compareCodePoints);
          }
          cursor.reverseProps = rKeys;
          cursor.revPropIdx = 0;
          cursor.currentReverseDict = null;
          cursor.currentRevSubjects = null;
          cursor.stage = _SubjectStage.reverseLoopStep4_7_5;
        } else {
          cursor.stage = _SubjectStage.finishSubjectStep4_7_6;
        }

      case _SubjectStage.reverseLoopStep4_7_5:
        if (cursor.currentRevSubjects != null) {
          final revSubjects = cursor.currentRevSubjects!;
          final revSubframe = cursor.currentRevSubframe!;
          final subReqAll =
              _extractBoolFlag(revSubframe['@requireAll']) ?? requireAll;

          while (cursor.revSubjIdx < revSubjects.length) {
            final revId = revSubjects[cursor.revSubjIdx++];
            if (_matchesNodeFrame(
              cursor.subjectMap,
              revId,
              revSubframe,
              subReqAll,
            )) {
              if (cursor.currentReverseDict == null) {
                _debitOutputUnits(1); // `@reverse` dictionary map
                cursor.currentReverseDict = <String, Object?>{};
              }
              var revList = cursor.currentRevTargetList;
              if (revList == null) {
                revList = <Object?>[];
                cursor.currentRevTargetList = revList;
                cursor.currentReverseDict![cursor.currentRevProp!] = revList;
              }
              _pushSubjectsCursor(
                framingStack,
                graphName: cursor.graphName,
                subjectMap: cursor.subjectMap,
                frame: revSubframe,
                embedded: true,
                activeProperty: null,
                isFullGraph: false,
                singleSubjectId: revId,
                targetList: revList,
                targetMap: null,
                targetKey: null,
                isRootResultsTarget: false,
                pushedActiveGraph: null,
              );
              return;
            }
          }
          cursor.currentRevSubjects = null;
          cursor.currentRevTargetList = null;
        }

        final revProps = cursor.reverseProps!;
        final revFrameMap = cursor.frame['@reverse'] as Map<String, Object?>;
        while (cursor.revPropIdx < revProps.length) {
          final revProp = revProps[cursor.revPropIdx++];
          final rawSub = revFrameMap[revProp];
          if (rawSub is! List ||
              rawSub.isEmpty ||
              rawSub[0] is! Map<String, Object?>) {
            continue;
          }
          final candidates = _lookupReverseSubjects(
            cursor.graphName,
            cursor.subjectMap,
            revProp,
            cursor.currentSubjectId!,
          );
          if (candidates.isEmpty) {
            continue;
          }
          cursor.currentRevProp = revProp;
          cursor.currentRevSubframe = rawSub[0] as Map<String, Object?>;
          cursor.currentRevSubjects = candidates;
          cursor.revSubjIdx = 0;
          cursor.currentRevTargetList = null;
          return;
        }

        if (cursor.currentReverseDict != null &&
            cursor.currentReverseDict!.isNotEmpty) {
          cursor.currentOutput!['@reverse'] = cursor.currentReverseDict;
        }
        cursor.reverseProps = null;
        cursor.currentReverseDict = null;
        cursor.stage = _SubjectStage.finishSubjectStep4_7_6;

      case _SubjectStage.finishSubjectStep4_7_6:
        _activeEmbedAncestors.remove((
          cursor.graphName,
          cursor.currentSubjectId!,
        ));
        _appendToCursorParent(cursor, cursor.currentOutput!);
        cursor.currentSubjectId = null;
        cursor.currentNode = null;
        cursor.currentOutput = null;
        cursor.stage = _SubjectStage.enterSubject;
    }
  }

  /// Advances one element of [_ListFramingCursor] on [framingStack].
  void _stepListCursor(
    List<_FramingStackItem> framingStack,
    _ListFramingCursor cursor,
  ) {
    while (cursor.index < cursor.sourceList.length) {
      final listItem = cursor.sourceList[cursor.index++];

      if (isJsonLdListObject(listItem)) {
        final itemMap = listItem as Map<String, Object?>;
        final nestedTarget = <Object?>[];
        final nestedListMap = <String, Object?>{
          '@list': nestedTarget,
          if (itemMap.containsKey('@index')) '@index': itemMap['@index'],
        };
        _debitOutputUnits(2); // 1 nested `@list` map + 1 slot in `targetList`
        cursor.targetList.add(nestedListMap);

        Map<String, Object?>? childActiveListPattern;
        if (cursor.activeListPattern != null) {
          final pList = cursor.activeListPattern!['@list'];
          if (pList is List &&
              pList.isNotEmpty &&
              isJsonLdListObject(pList[0])) {
            childActiveListPattern = pList[0] as Map<String, Object?>;
          }
        }

        final rawInner = itemMap['@list'];
        final innerList = rawInner is List<Object?>
            ? rawInner
            : const <Object?>[];
        if (innerList.isNotEmpty) {
          _checkFramingStackDepth(framingStack.length + 1);
          framingStack.add(
            _ListFramingCursor(
              graphName: cursor.graphName,
              subjectMap: cursor.subjectMap,
              sourceList: innerList,
              targetList: nestedTarget,
              activeListPattern: childActiveListPattern,
              implicitSubframe: cursor.implicitSubframe,
            ),
          );
          return;
        }
        continue;
      }

      if (isJsonLdNodeObject(listItem)) {
        final refId = (listItem as Map<String, Object?>)['@id'];
        if (refId is! String) {
          continue;
        }

        final Map<String, Object?>? nodeSubframe;
        if (cursor.activeListPattern == null) {
          nodeSubframe = cursor.implicitSubframe;
        } else {
          final pList = cursor.activeListPattern!['@list'];
          if (pList is List &&
              pList.isNotEmpty &&
              isJsonLdNodeObject(pList[0])) {
            nodeSubframe = pList[0] as Map<String, Object?>;
          } else {
            nodeSubframe = null; // Omit node reference (`#t0057` Node 3).
          }
        }

        if (nodeSubframe != null) {
          final subReqAll =
              _extractBoolFlag(nodeSubframe['@requireAll']) ?? requireAll;
          if (_matchesNodeFrame(
            cursor.subjectMap,
            refId,
            nodeSubframe,
            subReqAll,
          )) {
            _pushSubjectsCursor(
              framingStack,
              graphName: cursor.graphName,
              subjectMap: cursor.subjectMap,
              frame: nodeSubframe,
              embedded: true,
              activeProperty: '@list',
              isFullGraph: false,
              singleSubjectId: refId,
              targetList: cursor.targetList,
              targetMap: null,
              targetKey: null,
              isRootResultsTarget: false,
              pushedActiveGraph: null,
            );
            return;
          }
        }
        continue;
      }

      // Scalar or value object: pass read-only by reference without value
      // filtering (`#t0057` Node 1).
      var units = 1; // 1 slot unit in `targetList`
      if (isJsonLdValueObject(listItem)) {
        final valMap = listItem as Map<String, Object?>;
        if (valMap['@type'] == '@json') {
          units += _memoizedSubtreeUnits(valMap['@value']);
        }
      }
      _debitOutputUnits(units);
      cursor.targetList.add(listItem);
    }

    framingStack.removeLast();
  }

  /// Appends [value] to [cursor]'s `targetList` or `targetMap[targetKey]`,
  /// debiting `1` slot unit unless appending to the root `results` list.
  void _appendToCursorParent(_SubjectsFramingCursor cursor, Object? value) {
    if (!cursor.isRootResultsTarget) {
      _debitOutputUnits(1);
    }
    if (cursor.targetList != null) {
      cursor.targetList!.add(value);
    } else {
      _appendPropertyValue(cursor.targetMap!, cursor.targetKey!, value);
    }
  }

  /// Lazily allocates `target[key]` and appends [item].
  static void _appendPropertyValue(
    Map<String, Object?> target,
    String key,
    Object? item,
  ) {
    final existing = target[key];
    if (existing is List<Object?>) {
      existing.add(item);
    } else {
      target[key] = <Object?>[item];
    }
  }

  /// Looks up subjects in [subjectMap] having a direct (non-`@list`) node
  /// reference to [targetId] via [reverseProperty], building the per-graph
  /// `O(|V| + |E|)` reverse index lazily on first use.
  List<String> _lookupReverseSubjects(
    String graphName,
    Map<String, Map<String, Object?>> subjectMap,
    String reverseProperty,
    String targetId,
  ) {
    var graphIndex = _reverseIndexByGraph[graphName];
    if (graphIndex == null) {
      graphIndex = <String, Map<String, List<String>>>{};
      final subjectIds = subjectMap.keys.toList(growable: false);
      if (ordered && subjectIds.length > 1) {
        subjectIds.sort(compareCodePoints);
      }
      for (var s = 0; s < subjectIds.length; s++) {
        final subjId = subjectIds[s];
        final node = subjectMap[subjId]!;
        for (final entry in node.entries) {
          final prop = entry.key;
          if (isJsonLdKeyword(prop)) {
            continue;
          }
          final values = entry.value;
          if (values is! List) {
            continue;
          }
          for (var i = 0; i < values.length; i++) {
            final item = values[i];
            if (isJsonLdNodeObject(item)) {
              final refTarget = (item as Map<String, Object?>)['@id'];
              if (refTarget is String) {
                final byTarget = graphIndex.putIfAbsent(
                  prop,
                  () => <String, List<String>>{},
                );
                final bucket = byTarget.putIfAbsent(
                  refTarget,
                  () => <String>[],
                );
                if (bucket.isEmpty || bucket.last != subjId) {
                  bucket.add(subjId);
                }
              }
            }
          }
        }
      }
      _reverseIndexByGraph[graphName] = graphIndex;
    }
    return graphIndex[reverseProperty]?[targetId] ?? const <String>[];
  }

  /// Memoizes [computeSubtreeUnits] by container identity so repeated emissions
  /// of shared `@type: @json` or `@default` subtrees compute their weight in
  /// `O(1)` while still debiting that weight on every emission.
  int _memoizedSubtreeUnits(Object? value) {
    if (value is! Map && value is! List) {
      return 0;
    }
    final key = value!;
    return _subtreeWeightMemo.putIfAbsent(key, () => computeSubtreeUnits(key));
  }

  /// Charges `1` uncached match probe against [_unitCeiling].
  void _debitMatchProbe() {
    _matchProbesUsed++;
    final limit = _unitCeiling;
    if (limit != null && _matchProbesUsed > limit) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxExpandedNodes,
        maxAllowed: limit,
        observed: _matchProbesUsed,
        message:
            'Framing match-probe quota exceeded ($_matchProbesUsed > $limit)',
        documentUrl: inputDocumentUrl ?? frameDocumentUrl,
      );
    }
  }

  /// Charges [units] emitted Framing output units against [_unitCeiling].
  void _debitOutputUnits(int units) {
    if (units <= 0) {
      return;
    }
    _outputUnitsUsed += units;
    final limit = _unitCeiling;
    if (limit != null && _outputUnitsUsed > limit) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxExpandedNodes,
        maxAllowed: limit,
        observed: _outputUnitsUsed,
        message:
            'Framing output amplification quota exceeded '
            '($_outputUnitsUsed > $limit)',
        documentUrl: inputDocumentUrl ?? frameDocumentUrl,
      );
    }
  }

  /// Enforces `quotas.maxNestingDepth` on active match stack depth.
  void _checkMatchStackDepth(int depth) {
    final maxDepth = quotas.maxNestingDepth;
    if (maxDepth != null && depth > maxDepth) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxNestingDepth,
        maxAllowed: maxDepth,
        observed: depth,
        message: 'Framing match nesting depth exceeded ($depth > $maxDepth)',
        documentUrl: inputDocumentUrl ?? frameDocumentUrl,
      );
    }
  }

  /// Enforces `quotas.maxNestingDepth` on active cursor-indexed framing depth.
  void _checkFramingStackDepth(int depth) {
    final maxDepth = quotas.maxNestingDepth;
    if (maxDepth != null && depth > maxDepth) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxNestingDepth,
        maxAllowed: maxDepth,
        observed: depth,
        message: 'Framing output nesting depth exceeded ($depth > $maxDepth)',
        documentUrl: inputDocumentUrl ?? frameDocumentUrl,
      );
    }
  }
}

// -----------------------------------------------------------------------------
// Blank-Node `@id` Pruning (§5.1 Step 17) & Post-Compaction `@preserve` Cleanup
// -----------------------------------------------------------------------------

/// Counts `'_:...'` blank-node identifiers across node `@id`, node `@type`, and
/// `'_:...'` property keys in [results] iteratively in `O(1)` stack space
/// (skipping value objects and `@preserve` wrappers) and removes `'@id'` from
/// every non-value, non-`@preserve` map whose blank-node `@id` has total count
/// `== 1`.
void _pruneSingleReferenceBlankNodes(List<Object?> results) {
  final counts = <String, int>{};
  final candidateMaps = <Map<String, Object?>>[];
  final stack = <Object>[results];

  while (stack.isNotEmpty) {
    final curr = stack.removeLast();
    if (curr is List) {
      for (var i = 0; i < curr.length; i++) {
        final Object? elem = curr[i];
        if (elem is Map || elem is List) {
          stack.add(elem!);
        }
      }
    } else if (curr is Map<String, Object?>) {
      if (isJsonLdValueObject(curr) || curr.containsKey('@preserve')) {
        continue;
      }
      for (final entry in curr.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k == '@id') {
          if (v is String && v.startsWith('_:')) {
            counts[v] = (counts[v] ?? 0) + 1;
            candidateMaps.add(curr);
          }
        } else if (k == '@type') {
          if (v is String && v.startsWith('_:')) {
            counts[v] = (counts[v] ?? 0) + 1;
          } else if (v is List) {
            for (var i = 0; i < v.length; i++) {
              final t = v[i];
              if (t is String && t.startsWith('_:')) {
                counts[t] = (counts[t] ?? 0) + 1;
              }
            }
          }
        } else {
          if (k.startsWith('_:')) {
            counts[k] = (counts[k] ?? 0) + 1;
          }
          if (v is Map || v is List) {
            stack.add(v!);
          }
        }
      }
    }
  }

  for (var i = 0; i < candidateMaps.length; i++) {
    final map = candidateMaps[i];
    final id = map['@id'];
    if (id is String && counts[id] == 1) {
      map.remove('@id');
    }
  }
}

/// Runs one post-order `O(1)`-stack pass over [root], skipping every container
/// in [opaqueJsonContainers], unwrapping `{'@preserve': v}` entries, converting
/// `'@null'` inside `@preserve` subtrees to `null` (via [_kPreservedNull]),
/// splicing unwrapped lists into enclosing lists, and clearing lists consisting
/// solely of `@preserve`-unwrapped nulls to `<Object?>[]`.
Object? _unwrapPreserveAndCleanNulls(
  Object? root,
  Set<Object> opaqueJsonContainers,
) {
  if (root is! Map && root is! List) {
    return root;
  }
  if (opaqueJsonContainers.contains(root)) {
    return root;
  }

  final stack = <_CleanupFrame>[];
  Object? lastResult;

  void pushContainer(Object container, {required bool insidePreserve}) {
    if (opaqueJsonContainers.contains(container)) {
      lastResult = container;
      return;
    }
    if (container is Map<String, Object?>) {
      if (container.containsKey('@preserve')) {
        final payload = container['@preserve'];
        if (payload is Map || payload is List) {
          pushContainer(payload!, insidePreserve: true);
        } else {
          lastResult = payload == '@null' ? _kPreservedNull : payload;
        }
        return;
      }
      stack.add(
        _MapCleanupFrame(
          map: container,
          keys: container.keys.toList(growable: false),
          insidePreserve: insidePreserve,
        ),
      );
    } else if (container is List) {
      stack.add(
        _ListCleanupFrame(list: container, insidePreserve: insidePreserve),
      );
    } else {
      lastResult = container;
    }
  }

  pushContainer(root!, insidePreserve: false);
  if (stack.isEmpty) {
    return _materializeRootCleanedValue(lastResult);
  }

  while (stack.isNotEmpty) {
    final top = stack.last;
    if (top is _MapCleanupFrame) {
      if (top.waitingForKey != null) {
        final k = top.waitingForKey!;
        top.waitingForKey = null;
        top.map[k] = _materializeMapEntryCleanedValue(lastResult);
      }

      var pushed = false;
      while (top.keyIdx < top.keys.length) {
        final k = top.keys[top.keyIdx++];
        final v = top.map[k];
        if (v is Map || v is List) {
          if (opaqueJsonContainers.contains(v)) {
            continue;
          }
          final depthBefore = stack.length;
          pushContainer(v!, insidePreserve: top.insidePreserve);
          if (stack.length > depthBefore) {
            top.waitingForKey = k;
            pushed = true;
            break;
          }
          top.map[k] = _materializeMapEntryCleanedValue(lastResult);
        } else if (top.insidePreserve && v == '@null') {
          top.map[k] = null;
        }
      }

      if (!pushed) {
        stack.removeLast();
        lastResult = top.map;
      }
    } else if (top is _ListCleanupFrame) {
      if (top.waitingForElem) {
        top.waitingForElem = false;
        _appendCleanedListElem(
          top.out,
          lastResult,
          wasPreserveMap: top.currentElemWasPreserveMap,
        );
      }

      var pushed = false;
      while (top.index < top.list.length) {
        final Object? elem = top.list[top.index++];
        if (elem is Map || elem is List) {
          if (opaqueJsonContainers.contains(elem)) {
            top.out.add(elem);
            continue;
          }
          final wasPreserve =
              elem is Map<String, Object?> && elem.containsKey('@preserve');
          top.currentElemWasPreserveMap = wasPreserve;
          final depthBefore = stack.length;
          pushContainer(elem!, insidePreserve: top.insidePreserve);
          if (stack.length > depthBefore) {
            top.waitingForElem = true;
            pushed = true;
            break;
          }
          _appendCleanedListElem(
            top.out,
            lastResult,
            wasPreserveMap: wasPreserve,
          );
        } else if (top.insidePreserve && elem == '@null') {
          top.out.add(_kPreservedNull);
        } else {
          top.out.add(elem);
        }
      }

      if (!pushed) {
        stack.removeLast();
        // If enclosed inside an outer list and this list came directly from
        // unwrapping `{'@preserve': [...]}`, defer sole-null clearing until the
        // outer list has spliced all elements; otherwise finalize now.
        final parentIsListUnwrappingPreserve =
            stack.isNotEmpty &&
            stack.last is _ListCleanupFrame &&
            (stack.last as _ListCleanupFrame).currentElemWasPreserveMap;
        lastResult = parentIsListUnwrappingPreserve
            ? top.out
            : _finalizeCleanedList(top.out);
      }
    }
  }

  return _materializeRootCleanedValue(lastResult);
}

/// Appends or splices a cleaned list element [val] into [out].
void _appendCleanedListElem(
  List<Object?> out,
  Object? val, {
  required bool wasPreserveMap,
}) {
  if (wasPreserveMap && val is List) {
    out.addAll(val);
  } else {
    out.add(val);
  }
}

/// Clears [list] to `<Object?>[]` when non-empty and consisting solely of
/// [_kPreservedNull] sentinels, and otherwise replaces any [_kPreservedNull]
/// entries with `null`.
List<Object?> _finalizeCleanedList(List<Object?> list) {
  if (list.isEmpty) {
    return list;
  }
  var allPreservedNull = true;
  for (var i = 0; i < list.length; i++) {
    if (!identical(list[i], _kPreservedNull)) {
      allPreservedNull = false;
      break;
    }
  }
  if (allPreservedNull) {
    return <Object?>[];
  }
  for (var i = 0; i < list.length; i++) {
    if (identical(list[i], _kPreservedNull)) {
      list[i] = null;
    }
  }
  return list;
}

/// Materializes a cleaned value assigned to a `Map` property slot.
Object? _materializeMapEntryCleanedValue(Object? val) {
  if (identical(val, _kPreservedNull)) {
    return null;
  }
  if (val is List<Object?>) {
    return _finalizeCleanedList(val);
  }
  return val;
}

/// Materializes the root cleaned value returned by
/// [_unwrapPreserveAndCleanNulls].
Object? _materializeRootCleanedValue(Object? val) =>
    _materializeMapEntryCleanedValue(val);

// -----------------------------------------------------------------------------
// Frame Flag & Slot Helpers + Internal Stack Frame Types
// -----------------------------------------------------------------------------

/// Whether [slot] is `{}` or `[{}]`.
bool _isWildcardPatternSlot(Object? slot) =>
    (slot is Map && slot.isEmpty) ||
    (slot is List &&
        slot.length == 1 &&
        slot[0] is Map &&
        (slot[0] as Map).isEmpty);

/// Whether [typeSlot] is a non-filtering `@type` default map (`{'@default': ...}`
/// or `[{'@default': ...}]`).
bool _isDefaultOnlyTypeSlot(Object? typeSlot) {
  if (typeSlot is Map<String, Object?>) {
    return typeSlot.containsKey('@default');
  }
  if (typeSlot is List &&
      typeSlot.length == 1 &&
      typeSlot[0] is Map<String, Object?>) {
    return (typeSlot[0] as Map<String, Object?>).containsKey('@default');
  }
  return false;
}

/// Extracts the `List<String>` of default `@type` IRIs from [typeSlot], or
/// `null` if [typeSlot] is not a `@type` default map.
List<String>? _extractDefaultTypeList(Object? typeSlot) {
  Map<String, Object?>? map;
  if (typeSlot is Map<String, Object?> && typeSlot.containsKey('@default')) {
    map = typeSlot;
  } else if (typeSlot is List &&
      typeSlot.length == 1 &&
      typeSlot[0] is Map<String, Object?> &&
      (typeSlot[0] as Map<String, Object?>).containsKey('@default')) {
    map = typeSlot[0] as Map<String, Object?>;
  }
  if (map == null) {
    return null;
  }
  final raw = map['@default'];
  if (raw is List<String>) {
    return raw;
  }
  if (raw is String) {
    return <String>[raw];
  }
  if (raw is List) {
    return <String>[
      for (final item in raw)
        if (item is String) item,
    ];
  }
  return null;
}

/// Extracts a [JsonLdEmbed] policy from an expanded `@embed` slot, or `null` if
/// omitted or invalid.
JsonLdEmbed? _extractEmbedFlag(Object? raw) {
  if (raw == null) {
    return null;
  }
  final val = raw is List ? (raw.length == 1 ? raw[0] : null) : raw;
  return switch (val) {
    '@always' => JsonLdEmbed.always,
    '@once' || true => JsonLdEmbed.once,
    '@never' || false => JsonLdEmbed.never,
    _ => null,
  };
}

/// Extracts a `bool` from an expanded `@explicit`, `@omitDefault`, or
/// `@requireAll` slot (accepting `bool` or `'true'`/`'false'`), or `null` if
/// omitted or invalid.
bool? _extractBoolFlag(Object? raw) {
  if (raw == null) {
    return null;
  }
  final val = raw is List ? (raw.length == 1 ? raw[0] : null) : raw;
  if (val is bool) {
    return val;
  }
  if (val == 'true') {
    return true;
  }
  if (val == 'false') {
    return false;
  }
  return null;
}

/// Structural validation context tag.
enum _ValidationTargetKind { nodeFrame, anyPattern }

/// Three-state cycle-aware memoization entry for `Frame Matching`.
enum _MatchMemoState { inProgress, matched, unmatched }

/// Composite identity key for per-call `Frame Matching` memoization and
/// full-graph Step 3 slice caching.
final class _MatchTableKey {
  final Map<String, Map<String, Object?>> subjectMap;
  final Map<String, Object?> subframe;
  final bool effectiveRequireAll;

  const _MatchTableKey(
    this.subjectMap,
    this.subframe,
    this.effectiveRequireAll,
  );

  @override
  bool operator ==(Object other) =>
      other is _MatchTableKey &&
      identical(subjectMap, other.subjectMap) &&
      identical(subframe, other.subframe) &&
      effectiveRequireAll == other.effectiveRequireAll;

  @override
  int get hashCode => Object.hash(
    identityHashCode(subjectMap),
    identityHashCode(subframe),
    effectiveRequireAll,
  );
}

/// Base class for heap frames on the unified iterative match stack.
sealed class _MatchStackFrame {}

/// Heap frame evaluating a node against a subframe's non-keyword properties.
final class _NodeMatchStackFrame extends _MatchStackFrame {
  final Map<String, Map<String, Object?>> subjectMap;
  final Map<String, _MatchMemoState> subjectMemo;
  final String subjectId;
  final Map<String, Object?> node;
  final Map<String, Object?> subframe;
  final bool effectiveRequireAll;
  final List<String> props;

  int propIdx = 0;
  int realMatchCount;
  bool anyFailedPropHitCycle = false;
  bool failedRequireAllViaCycle = false;

  Map<String, Object?>? activePropFrame;
  bool activePropIsListPattern = false;
  List<Object?>? activePropCandidates;
  int candidateIdx = 0;
  bool currentPropHitCycle = false;
  bool waitingForCandidate = false;

  _NodeMatchStackFrame({
    required this.subjectMap,
    required this.subjectMemo,
    required this.subjectId,
    required this.node,
    required this.subframe,
    required this.effectiveRequireAll,
    required this.props,
    required this.realMatchCount,
  });
}

/// Heap frame evaluating a candidate `@list` object against a `@list` pattern.
final class _ListMatchStackFrame extends _MatchStackFrame {
  final Map<String, Map<String, Object?>> subjectMap;
  final List<Object?> vList;
  final Map<String, Object?> elemPattern;
  final bool elemIsNestedList;
  final bool defaultRequireAll;

  int index = 0;
  bool waitingForChild = false;
  bool anyChildHitCycle = false;

  _ListMatchStackFrame({
    required this.subjectMap,
    required this.vList,
    required this.elemPattern,
    required this.elemIsNestedList,
    required this.defaultRequireAll,
  });
}

/// Base class for cursor-indexed heap items on the `Framing` stack.
sealed class _FramingStackItem {}

/// Execution stages for a single matched subject inside
/// [_SubjectsFramingCursor].
enum _SubjectStage {
  enterSubject,
  namedGraphStep4_5,
  includedStep4_6,
  prepareNodePropertiesStep4_7,
  nodePropertiesLoopStep4_7,
  defaultsAndReverseStep4_7_4,
  reverseLoopStep4_7_5,
  finishSubjectStep4_7_6,
}

/// Heap cursor iterating matched subjects and per-subject properties,
/// `@graph`, `@included`, `@default`, and `@reverse` sub-steps in exact W3C
/// Section 4.1 depth-first order.
final class _SubjectsFramingCursor extends _FramingStackItem {
  final String graphName;
  final Map<String, Map<String, Object?>> subjectMap;
  final Map<String, Object?> frame;
  final bool embedded;
  final String? activeProperty;
  final List<Object?>? targetList;
  final Map<String, Object?>? targetMap;
  final String? targetKey;
  final bool isRootResultsTarget;
  final String? pushedActiveGraph;
  final JsonLdEmbed frameEmbed;
  final bool frameExplicit;
  final bool frameRequireAll;
  final bool frameOmitDefault;
  final List<String> matchedSubjects;

  int subjectIdx = 0;
  _SubjectStage stage = _SubjectStage.enterSubject;

  String? currentSubjectId;
  Map<String, Object?>? currentNode;
  Map<String, Object?>? currentOutput;

  List<Object?>? includedSubframes;
  int includedIdx = 0;

  List<String>? nodeProps;
  int propIdx = 0;
  String? currentProp;
  Map<String, Object?>? currentPropFrame;
  bool currentPropIsWildcard = false;
  bool currentPropIsValuePattern = false;
  bool currentPropIsListPattern = false;
  List<Object?>? currentPropObjects;
  int propObjIdx = 0;

  List<String>? reverseProps;
  int revPropIdx = 0;
  Map<String, Object?>? currentReverseDict;
  String? currentRevProp;
  List<Object?>? currentRevTargetList;
  List<String>? currentRevSubjects;
  int revSubjIdx = 0;
  Map<String, Object?>? currentRevSubframe;

  _SubjectsFramingCursor({
    required this.graphName,
    required this.subjectMap,
    required this.frame,
    required this.embedded,
    required this.activeProperty,
    required this.targetList,
    required this.targetMap,
    required this.targetKey,
    required this.isRootResultsTarget,
    required this.pushedActiveGraph,
    required this.frameEmbed,
    required this.frameExplicit,
    required this.frameRequireAll,
    required this.frameOmitDefault,
    required this.matchedSubjects,
  });
}

/// Heap cursor framing elements of a `@list` (and nested `@list`-of-`@list`s)
/// iteratively in `O(1)` native call-stack space.
final class _ListFramingCursor extends _FramingStackItem {
  final String graphName;
  final Map<String, Map<String, Object?>> subjectMap;
  final List<Object?> sourceList;
  final List<Object?> targetList;
  final Map<String, Object?>? activeListPattern;
  final Map<String, Object?> implicitSubframe;

  int index = 0;

  _ListFramingCursor({
    required this.graphName,
    required this.subjectMap,
    required this.sourceList,
    required this.targetList,
    required this.activeListPattern,
    required this.implicitSubframe,
  });
}

/// Base class for post-compaction `@preserve` / `@null` cleanup heap frames.
sealed class _CleanupFrame {}

/// Heap frame cleaning a compacted `Map<String, Object?>`.
final class _MapCleanupFrame extends _CleanupFrame {
  final Map<String, Object?> map;
  final List<String> keys;
  final bool insidePreserve;
  int keyIdx = 0;
  String? waitingForKey;

  _MapCleanupFrame({
    required this.map,
    required this.keys,
    required this.insidePreserve,
  });
}

/// Heap frame cleaning and splicing a compacted `List`.
final class _ListCleanupFrame extends _CleanupFrame {
  final List<Object?> list;
  final bool insidePreserve;
  final List<Object?> out = <Object?>[];
  int index = 0;
  bool waitingForElem = false;
  bool currentElemWasPreserveMap = false;

  _ListCleanupFrame({required this.list, required this.insidePreserve});
}
