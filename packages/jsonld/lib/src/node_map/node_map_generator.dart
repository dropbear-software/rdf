/// Standalone `O(1)`-stack W3C JSON-LD 1.1 Node Map Generation engine (W3C
/// JSON-LD 1.1 Processing Algorithms and API Sections 7.2 and 7.4).
///
/// Traverses Expanded JSON-LD structures iteratively using an explicit LIFO
/// worklist ([_NodeMapTask]). Child array elements and node-object sub-steps
/// (`6.9` `@reverse`, `6.10` `@graph`, `6.11` `@included`, and `6.12`
/// code-point-sorted properties) are pushed in reverse order onto the LIFO
/// stack so [BlankNodeIdIssuer] issues `_:b0`, `_:b1`, ... in exact W3C
/// left-to-right depth-first order.
library;

import '../collation/code_point_order.dart';
import '../exception.dart';
import '../iri/lax_iri_resolver.dart';
import '../json/value_normalizer.dart';

/// Sequential blank-node identifier generator implementing W3C JSON-LD 1.1
/// Section 7.4 (`_:b0`, `_:b1`, ...), shared across [NodeMapGenerator],
/// `List to RDF Conversion`, and `compound-literal` emission (`#t0036`).
final class BlankNodeIdIssuer {
  /// Memoized mapping from input `_:...` blank-node strings to issued `_:bN`
  /// identifiers.
  final Map<String, String> _identifierMap = <String, String>{};

  /// Monotonic counter for sequential `_:b0`, `_:b1`, ... issuance.
  int _counter = 0;

  /// Returns an existing mapped blank-node identifier for [identifier] when
  /// non-null and previously seen, or issues the next sequential `'_:b$n'`
  /// identifier.
  String issue([String? identifier]) {
    if (identifier != null) {
      final existing = _identifierMap[identifier];
      if (existing != null) {
        return existing;
      }
    }
    final generated = '_:b${_counter++}';
    if (identifier != null) {
      _identifierMap[identifier] = generated;
    }
    return generated;
  }
}

/// Standalone `O(1)`-stack W3C JSON-LD 1.1 Node Map Generation engine
/// (Section 7.2), producing per-graph subject maps for `toRdf`, Flattening, and
/// JSON-LD 1.1 Framing.
final class NodeMapGenerator {
  /// Per-operation blank-node identifier generator shared with downstream
  /// `toRdf` list and compound-literal conversion.
  final BlankNodeIdIssuer _issuer;

  /// Creates a node-map generator backed by [_issuer].
  NodeMapGenerator(this._issuer);

  /// Generates an indexed graph-to-subject-to-node map (`@default` plus named
  /// graphs) from expanded JSON-LD [expandedInput] in `O(1)` native call-stack
  /// space and `O(M)` amortized property-value deduplication time.
  Map<String, Map<String, Map<String, Object?>>> generate(
    Object? expandedInput, {
    String? documentUrl,
  }) {
    final nodeMap = <String, Map<String, Map<String, Object?>>>{
      '@default': <String, Map<String, Object?>>{},
    };
    final dedupSets = <String, Map<String, Map<String, Set<Object?>>>>{};

    final workStack = <_NodeMapTask>[
      _NodeMapTask(
        element: expandedInput,
        activeGraph: '@default',
        activeSubject: null,
        activeProperty: null,
        list: null,
      ),
    ];

    void addDeduplicatedPropertyValue({
      required String graphName,
      required String subjectId,
      required Map<String, Object?> targetNode,
      required String property,
      required Object? value,
    }) {
      final graphDedup = dedupSets.putIfAbsent(
        graphName,
        () => <String, Map<String, Set<Object?>>>{},
      );
      final subjDedup = graphDedup.putIfAbsent(
        subjectId,
        () => <String, Set<Object?>>{},
      );
      final propDedup = subjDedup.putIfAbsent(
        property,
        createJsonStructuralSet,
      );
      final arr =
          (targetNode[property] as List<Object?>?) ??
          (targetNode[property] = <Object?>[]);
      if (propDedup.add(value)) {
        arr.add(value);
      }
    }

    while (workStack.isNotEmpty) {
      final task = workStack.removeLast();
      final element = task.element;

      // Step 1: array -> push items in reverse order onto LIFO stack so
      // encounter order matches recursive left-to-right traversal.
      if (element is List<Object?>) {
        for (var i = element.length - 1; i >= 0; i--) {
          workStack.add(
            _NodeMapTask(
              element: element[i],
              activeGraph: task.activeGraph,
              activeSubject: task.activeSubject,
              activeProperty: task.activeProperty,
              list: task.list,
            ),
          );
        }
        continue;
      }

      if (element is! Map<String, Object?>) {
        continue;
      }

      // Step 2: locate `graph` and `subjectNode`.
      final graph = nodeMap.putIfAbsent(
        task.activeGraph,
        () => <String, Map<String, Object?>>{},
      );
      final activeSubject = task.activeSubject;
      final Map<String, Object?>? subjectNode = activeSubject is String
          ? graph[activeSubject]
          : null;

      // Step 3: relabel blank-node `@type` values before Step 4/6.
      List<Object?>? relabeledTypes;
      if (element.containsKey('@type')) {
        final rawTypes = element['@type'];
        final items = rawTypes is List<Object?>
            ? rawTypes
            : <Object?>[rawTypes];
        relabeledTypes = <Object?>[
          for (final item in items)
            if (item is String && item.startsWith('_:'))
              _issuer.issue(item)
            else
              item,
        ];
      }

      // Step 4: value object (`@value`).
      if (element.containsKey('@value')) {
        final valueClone = relabeledTypes != null
            ? <String, Object?>{
                ...element,
                '@type': _rawTypeWasList(element['@type'])
                    ? relabeledTypes
                    : relabeledTypes.single,
              }
            : element;
        if (task.list == null) {
          if (subjectNode != null && task.activeProperty != null) {
            addDeduplicatedPropertyValue(
              graphName: task.activeGraph,
              subjectId: activeSubject as String,
              targetNode: subjectNode,
              property: task.activeProperty!,
              value: valueClone,
            );
          }
        } else {
          (task.list!['@list'] as List<Object?>).add(valueClone);
        }
        continue;
      }

      // Step 5: list object (`@list`).
      if (element.containsKey('@list')) {
        final listContainer = <String, Object?>{'@list': <Object?>[]};
        if (task.list == null) {
          if (subjectNode != null && task.activeProperty != null) {
            final arr =
                (subjectNode[task.activeProperty!] as List<Object?>?) ??
                (subjectNode[task.activeProperty!] = <Object?>[]);
            arr.add(listContainer);
          }
        } else {
          (task.list!['@list'] as List<Object?>).add(listContainer);
        }
        workStack.add(
          _NodeMapTask(
            element: element['@list'],
            activeGraph: task.activeGraph,
            activeSubject: activeSubject,
            activeProperty: task.activeProperty,
            list: listContainer,
          ),
        );
        continue;
      }

      // Step 6: node object.
      final hasExplicitId = element.containsKey('@id');
      String? id;
      if (hasExplicitId) {
        final rawId = element['@id'];
        if (rawId is String) {
          id = rawId.startsWith('_:') ? _issuer.issue(rawId) : rawId;
        } else {
          // Explicit `'@id': null` (`#t0122` / `toRdf#te122`): do not allocate a
          // blank node!
          id = null;
        }
      } else {
        id = _issuer.issue();
      }

      // Collect non-keyword properties sorted by code point (Step 6.12) and
      // relabel any blank-node property names in encounter order before pushing
      // child tasks onto the LIFO stack.
      final rawPropKeys = <String>[
        for (final k in element.keys)
          if (!isJsonLdKeyword(k)) k,
      ]..sort(compareCodePoints);

      final resolvedProps = <(String rawKey, String mappedProp)>[
        for (final rawKey in rawPropKeys)
          (rawKey, rawKey.startsWith('_:') ? _issuer.issue(rawKey) : rawKey),
      ];

      if (id == null) {
        // Explicit `'@id': null` (`docs/designs/jsonld.md` §4):
        // - Omit `graph[id]` and Step 6.10 (`@graph`).
        // - Append `{'@id': null}` to enclosing `list['@list']` (Step 6.6.3).
        // - Recurse into `@reverse`, `@included`, and regular properties with
        //   `activeSubject: null, activeProperty: null, list: null`.
        if (task.list != null && task.activeProperty != null) {
          (task.list!['@list'] as List<Object?>).add(<String, Object?>{
            '@id': null,
          });
        }

        // Push in reverse LIFO order: 6.12 -> 6.11 -> 6.9.
        for (var i = resolvedProps.length - 1; i >= 0; i--) {
          final (rawKey, _) = resolvedProps[i];
          workStack.add(
            _NodeMapTask(
              element: element[rawKey],
              activeGraph: task.activeGraph,
              activeSubject: null,
              activeProperty: null,
              list: null,
            ),
          );
        }
        if (element.containsKey('@included')) {
          workStack.add(
            _NodeMapTask(
              element: element['@included'],
              activeGraph: task.activeGraph,
              activeSubject: null,
              activeProperty: null,
              list: null,
            ),
          );
        }
        if (element.containsKey('@reverse')) {
          final revMap = element['@reverse'];
          if (revMap is Map<String, Object?>) {
            final revEntries = revMap.entries.toList(growable: false);
            for (var i = revEntries.length - 1; i >= 0; i--) {
              workStack.add(
                _NodeMapTask(
                  element: revEntries[i].value,
                  activeGraph: task.activeGraph,
                  activeSubject: null,
                  activeProperty: null,
                  list: null,
                ),
              );
            }
          }
        }
        continue;
      }

      // Step 6.3–6.4: register `node` in `graph`.
      final node = graph.putIfAbsent(id, () => <String, Object?>{'@id': id});

      // Step 6.5: reverse property relationship (`activeSubject` is a map).
      if (activeSubject is Map<String, Object?> &&
          task.activeProperty != null) {
        addDeduplicatedPropertyValue(
          graphName: task.activeGraph,
          subjectId: id,
          targetNode: node,
          property: task.activeProperty!,
          value: activeSubject,
        );
      } else if (task.activeProperty != null) {
        // Step 6.6: forward property or list item reference.
        final reference = <String, Object?>{'@id': id};
        if (task.list == null) {
          if (subjectNode != null) {
            addDeduplicatedPropertyValue(
              graphName: task.activeGraph,
              subjectId: activeSubject as String,
              targetNode: subjectNode,
              property: task.activeProperty!,
              value: reference,
            );
          }
        } else {
          (task.list!['@list'] as List<Object?>).add(reference);
        }
      }

      // Step 6.7: merge `@type`.
      if (relabeledTypes != null) {
        for (final t in relabeledTypes) {
          addDeduplicatedPropertyValue(
            graphName: task.activeGraph,
            subjectId: id,
            targetNode: node,
            property: '@type',
            value: t,
          );
        }
      }

      // Step 6.8: merge `@index` and check for `conflictingIndexes`.
      if (element.containsKey('@index')) {
        final idxVal = element['@index'];
        if (node.containsKey('@index') && node['@index'] != idxVal) {
          throw JsonLdProcessingException(
            code: JsonLdErrorCode.conflictingIndexes,
            message: 'Conflicting @index annotations discovered for node',
            offendingTerm: '@index',
            documentUrl: documentUrl,
          );
        }
        node['@index'] = idxVal;
      }

      // Ensure empty arrays exist on `node` for Step 6.12 properties upfront:
      for (final (_, mappedProp) in resolvedProps) {
        node.putIfAbsent(mappedProp, () => <Object?>[]);
      }

      // Push Steps 6.9, 6.10, 6.11, 6.12 onto LIFO stack in REVERSE order so
      // they execute in exact W3C forward order (6.9 -> 6.10 -> 6.11 -> 6.12).
      for (var i = resolvedProps.length - 1; i >= 0; i--) {
        final (rawKey, mappedProp) = resolvedProps[i];
        workStack.add(
          _NodeMapTask(
            element: element[rawKey],
            activeGraph: task.activeGraph,
            activeSubject: id,
            activeProperty: mappedProp,
            list: null,
          ),
        );
      }

      if (element.containsKey('@included')) {
        workStack.add(
          _NodeMapTask(
            element: element['@included'],
            activeGraph: task.activeGraph,
            activeSubject: null,
            activeProperty: null,
            list: null,
          ),
        );
      }

      if (element.containsKey('@graph')) {
        workStack.add(
          _NodeMapTask(
            element: element['@graph'],
            activeGraph: id,
            activeSubject: null,
            activeProperty: null,
            list: null,
          ),
        );
      }

      if (element.containsKey('@reverse')) {
        final revMap = element['@reverse'];
        if (revMap is Map<String, Object?>) {
          final referencedNode = <String, Object?>{'@id': id};
          final revEntries = revMap.entries.toList(growable: false);
          for (var i = revEntries.length - 1; i >= 0; i--) {
            final revProp = revEntries[i].key;
            final revVals = revEntries[i].value;
            final valList = revVals is List<Object?>
                ? revVals
                : <Object?>[revVals];
            for (var j = valList.length - 1; j >= 0; j--) {
              workStack.add(
                _NodeMapTask(
                  element: valList[j],
                  activeGraph: task.activeGraph,
                  activeSubject: referencedNode,
                  activeProperty: revProp,
                  list: null,
                ),
              );
            }
          }
        }
      }
    }

    return nodeMap;
  }
}

/// Whether a raw `@type` value on an expanded value object was originally a
/// `List` (preserving list vs. string shape after blank-node `@type` relabeling).
bool _rawTypeWasList(Object? raw) => raw is List;

/// Immutable work item on [NodeMapGenerator.generate]'s iterative LIFO stack,
/// mirroring the parameters of recursive W3C Section 7.2 Node Map Generation.
final class _NodeMapTask {
  /// Expanded JSON-LD array, value object, list object, or node object to index.
  final Object? element;

  /// Target graph key in `nodeMap` (`'@default'` or a named graph subject ID).
  final String activeGraph;

  /// Enclosing subject ID (`String`), reverse-reference map
  /// (`{'@id': String}`), or `null` at top level / `@included`.
  final Object? activeSubject;

  /// Enclosing expanded property IRI attaching [element] to [activeSubject], or
  /// `null`.
  final String? activeProperty;

  /// Enclosing `{'@list': [...]}` accumulator when indexing list items, or
  /// `null`.
  final Map<String, Object?>? list;

  /// Creates a node-map traversal task.
  const _NodeMapTask({
    required this.element,
    required this.activeGraph,
    required this.activeSubject,
    required this.activeProperty,
    required this.list,
  });
}
