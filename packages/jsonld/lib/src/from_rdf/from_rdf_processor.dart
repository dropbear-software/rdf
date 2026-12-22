/// W3C JSON-LD 1.1 Serialize RDF as JSON-LD processor (`fromRdf`, W3C JSON-LD
/// 1.1 Processing Algorithms and API Sections 8.4 and 8.5).
///
/// Execution proceeds in three synchronous `O(1)`-stack phases:
/// 1. **Graph Indexing (`processGraph`):** Validates that the input [Dataset]
///    satisfies RDF 1.1 (`RdfVersionProfile.rdf11`), labels blank nodes in a
///    single encounter-order pass, deduplicates converted property values in
///    `O(1)` amortized time per `(graph, subject, predicate)`, and records
///    shared mutable `{'@id': ...}` reference maps in `referencedOnce` and
///    `nilUsagesByGraph`.
/// 2. **In-Place Compound-Literal & `rdf:List` Folding (Step 6):** Mutates the
///    shared `{'@id': ...}` maps captured in [_ReferenceUsage.value] directly
///    into directional value objects or `{'@list': [...]}` objects and removes
///    folded blank-node subjects from their enclosing `graphObject`.
/// 3. **Top-Level Assembly (Steps 7–8):** Emits non-stub default-graph subjects
///    (attaching named `@graph` arrays where present) in optional Unicode
///    code-point order.
library;

import 'package:rdf_dart/rdf_dart.dart';

import '../collation/code_point_order.dart';
import '../exception.dart';
import '../iri/lax_iri_resolver.dart';
import '../json/json_parser.dart';
import '../json/value_normalizer.dart';
import '../quotas.dart';
import 'from_rdf_options.dart';

/// Internal `graphMap` key representing the unnamed RDF default graph.
const String _kDefaultGraphKey = '@default';

/// Serializes an RDF 1.1 [dataset] synchronously into W3C Expanded JSON-LD.
///
/// Throws [JsonLdProfileException] if [dataset] contains RDF 1.2 terms
/// ([TripleTerm] or directional `@lang--dir` `rdf:dirLangString` literals),
/// [JsonLdQuotaException] if [JsonLdFromRdfOptions.quotas] is exceeded, and
/// [JsonLdProcessingException] on malformed `rdf:JSON` literals or invalid
/// `compound-literal` language/direction components.
List<Map<String, Object?>> fromRdf(
  Dataset dataset, {
  JsonLdFromRdfOptions options = const JsonLdFromRdfOptions(),
}) => fromRdfInternal(dataset, options: options);

/// Package-internal `fromRdf` entrypoint accepting an optional shared
/// [byteBudget] so multi-stage `Dataset` compaction shares one cumulative
/// `maxInputBytes` budget across `rdf:JSON` literals and `@context` parsing.
List<Map<String, Object?>> fromRdfInternal(
  Dataset dataset, {
  required JsonLdFromRdfOptions options,
  InputByteBudget? byteBudget,
}) {
  final quotas = options.quotas;
  validateQuotas(quotas);

  // Pre-check: fast-path RDF 1.1 profile validation (`O(1)` on `InMemoryDataset`).
  if (dataset.minimumProfile != RdfVersionProfile.rdf11) {
    _throwFirstOffendingProfileException(dataset);
  }

  // Pre-check: fast-path `maxQuads` quota validation on `InMemoryDataset`.
  final maxQuads = quotas.maxQuads;
  final isKnownSetBackedDataset = dataset is InMemoryDataset;
  if (isKnownSetBackedDataset &&
      maxQuads != null &&
      dataset.length > maxQuads) {
    throw JsonLdQuotaException(
      quota: JsonLdQuotaKind.maxQuads,
      maxAllowed: maxQuads,
      observed: dataset.length,
    );
  }

  final labeler = _SinglePassBlankNodeLabeler(
    preserveLabels: options.preserveBlankNodeLabels,
  );
  final jsonByteBudget = byteBudget ?? InputByteBudget(quotas.maxInputBytes);

  final defaultGraphMap = <String, Map<String, Object?>>{};
  final graphMap = <String, Map<String, Map<String, Object?>>>{
    _kDefaultGraphKey: defaultGraphMap,
  };
  final compoundLiteralSubjects = <String, Set<String>>{};
  final nilUsagesByGraph = <String, List<_ReferenceUsage>>{};

  // Dataset-global single-reference tracker for BlankNode objects:
  // absent -> 0 references; non-null `_ReferenceUsage` -> 1 reference;
  // present in `multiReferencedBlankNodes` -> >= 2 references.
  final referencedOnce = <String, _ReferenceUsage>{};
  final multiReferencedBlankNodes = <String>{};

  // Per-(graphName, subjectId, predicateIri) structural deduplication sets so
  // high-fanout predicates deduplicate in O(M) amortized time.
  final valueDedupSets = <String, Map<String, Map<String, Set<Object?>>>>{};

  var uniqueQuadsVisited = 0;

  void processGraph(String graphKey, RdfGraphName? rawGraphName, Graph graph) {
    final nodeMap = graphMap.putIfAbsent(
      graphKey,
      () => <String, Map<String, Object?>>{},
    );
    final compoundSet = compoundLiteralSubjects.putIfAbsent(
      graphKey,
      () => <String>{},
    );
    if (graphKey != _kDefaultGraphKey) {
      defaultGraphMap.putIfAbsent(
        graphKey,
        () => <String, Object?>{'@id': graphKey},
      );
    }

    final graphDedup = valueDedupSets.putIfAbsent(
      graphKey,
      () => <String, Map<String, Set<Object?>>>{},
    );

    final Iterable<Triple> triplesSource = isKnownSetBackedDataset
        ? graph.triples
        : _deduplicateGraphTriples(graph.triples);

    for (final triple in triplesSource) {
      if (!isKnownSetBackedDataset) {
        uniqueQuadsVisited++;
        if (maxQuads != null && uniqueQuadsVisited > maxQuads) {
          throw JsonLdQuotaException(
            quota: JsonLdQuotaKind.maxQuads,
            maxAllowed: maxQuads,
            observed: uniqueQuadsVisited,
          );
        }
      }

      // Defensive profile guard for custom `Dataset` implementations.
      final obj = triple.object;
      if (obj is TripleTerm) {
        throw JsonLdProfileException(
          detectedProfile: RdfVersionProfile.rdf12,
          offendingQuadExcerpt: formatRedactedQuadExcerpt(triple, rawGraphName),
        );
      }
      if (obj is Literal && obj.baseDirection != null) {
        throw JsonLdProfileException(
          detectedProfile: RdfVersionProfile.rdf12Basic,
          offendingQuadExcerpt: formatRedactedQuadExcerpt(triple, rawGraphName),
          message:
              'Dataset contains RDF 1.2-basic directional language literals '
              '(rdf:dirLangString); downgrade directional literals via '
              'RdfDirectionMode.i18nDatatype or RdfDirectionMode.compoundLiteral '
              'before calling JSON-LD 1.1 fromRdf',
        );
      }

      final subjectId = _termId(triple.subject, labeler);
      final predicateIri = triple.predicate.value;
      final node = nodeMap.putIfAbsent(
        subjectId,
        () => <String, Object?>{'@id': subjectId},
      );

      if (options.rdfDirection == RdfDirectionMode.compoundLiteral &&
          predicateIri == RdfIris.direction) {
        compoundSet.add(subjectId);
      }

      String? objectId;
      if (obj is RdfSubject) {
        objectId = _termId(obj, labeler);
        // W3C §8.4 Step 5.6: ensure every IRI or blank-node object exists as a
        // stub entry in `nodeMap` so named-graph/list membership checks see it;
        // stub nodes that never acquire properties are filtered out in Step 7/8.
        nodeMap.putIfAbsent(objectId, () => <String, Object?>{'@id': objectId});
      }

      if (predicateIri == RdfIris.type &&
          !options.useRdfType &&
          objectId != null) {
        final existingTypes = node['@type'] as List<Object?>?;
        if (existingTypes == null) {
          node['@type'] = <Object?>[objectId];
        } else if (!existingTypes.contains(objectId)) {
          existingTypes.add(objectId);
        }
        continue;
      }

      final converted = _rdfObjectToJsonLd(
        obj,
        objectId: objectId,
        options: options,
        jsonByteBudget: jsonByteBudget,
      );

      final subjDedup = graphDedup.putIfAbsent(
        subjectId,
        () => <String, Set<Object?>>{},
      );
      final predDedup = subjDedup.putIfAbsent(
        predicateIri,
        createJsonStructuralSet,
      );

      final valuesList =
          (node[predicateIri] as List<Object?>?) ??
          (node[predicateIri] = <Object?>[]);
      if (predDedup.add(converted)) {
        valuesList.add(converted);
      }

      if (objectId == RdfIris.nil) {
        nilUsagesByGraph
            .putIfAbsent(graphKey, () => <_ReferenceUsage>[])
            .add(
              _ReferenceUsage(
                node: node,
                property: predicateIri,
                value: converted,
              ),
            );
      } else if (obj is BlankNode) {
        final bnodeId = objectId!;
        if (multiReferencedBlankNodes.contains(bnodeId)) {
          // Already marked multi-referenced.
        } else if (referencedOnce.containsKey(bnodeId)) {
          referencedOnce.remove(bnodeId);
          multiReferencedBlankNodes.add(bnodeId);
        } else {
          referencedOnce[bnodeId] = _ReferenceUsage(
            node: node,
            property: predicateIri,
            value: converted,
          );
        }
      }
    }
  }

  processGraph(_kDefaultGraphKey, null, dataset.defaultGraph);
  for (final graphName in dataset.namedGraphNames) {
    final graphKey = _termId(graphName, labeler);
    processGraph(graphKey, graphName, dataset.namedGraph(graphName));
  }

  // Step 6: Fold `compound-literal` nodes and `rdf:List` chains per graph.
  for (final entry in graphMap.entries) {
    final name = entry.key;
    final graphObject = entry.value;

    // Step 6.1: `compound-literal` folding.
    if (options.rdfDirection == RdfDirectionMode.compoundLiteral) {
      final compoundSubjects = compoundLiteralSubjects[name];
      if (compoundSubjects != null) {
        for (final cl in compoundSubjects) {
          final clUsage = referencedOnce[cl];
          if (clUsage == null) {
            continue;
          }
          final clNode = graphObject[cl];
          if (clNode == null) {
            continue;
          }
          final folded = _tryBuildFoldedCompoundLiteral(clNode);
          if (folded == null) {
            continue;
          }
          graphObject.remove(cl);
          // Mutate the shared `{'@id': cl}` map already stored inside the
          // referencing subject's property array into a directional value object.
          clUsage.value
            ..clear()
            ..addAll(folded);
        }
      }
    }

    // Steps 6.2–6.4: `rdf:List` `@list` folding.
    final nilUsages = nilUsagesByGraph[name];
    if (nilUsages == null || !graphObject.containsKey(RdfIris.nil)) {
      continue;
    }

    for (final usage in nilUsages) {
      var node = usage.node;
      var property = usage.property;
      var head = usage.value;
      final listElements = <Object?>[];
      final listNodes = <String>[];

      // Walk backward from `rdf:nil` up single-referenced blank-node list cells
      // linked via `rdf:rest`, collecting `rdf:first` elements in reverse order.
      while (property == RdfIris.rest &&
          _isWellFormedSingleReferencedListNode(node, referencedOnce)) {
        final nodeId = node['@id'] as String;
        final firstArr = node[RdfIris.first] as List<Object?>;
        listElements.add(firstArr.single);
        listNodes.add(nodeId);

        final nodeUsage = referencedOnce[nodeId]!;
        node = nodeUsage.node;
        property = nodeUsage.property;
        head = nodeUsage.value;

        // Stop if the parent subject is an IRI rather than a blank node
        // (`fromRdf#t0009` preserves IRI list nodes).
        final nextNodeId = node['@id'] as String;
        if (!nextNodeId.startsWith('_:')) {
          break;
        }
      }

      // Replace the list head reference map (`{'@id': ...}`) in place with the
      // folded `{'@list': [...]}` object and drop folded list cells from
      // `graphObject`.
      head
        ..clear()
        ..['@list'] = listElements.reversed.toList(growable: false);
      for (final nodeId in listNodes) {
        graphObject.remove(nodeId);
      }
    }
  }

  // Step 7–8: Assemble top-level expanded array with optional code-point order.
  final result = <Map<String, Object?>>[];
  final defaultSubjects = defaultGraphMap.keys.toList(growable: false);
  if (options.ordered) {
    defaultSubjects.sort(compareCodePoints);
  }

  for (final subject in defaultSubjects) {
    final node = defaultGraphMap[subject]!;
    final namedGraphObject = subject != _kDefaultGraphKey
        ? graphMap[subject]
        : null;
    if (namedGraphObject != null) {
      final graphEntries = <Map<String, Object?>>[];
      final namedSubjects = namedGraphObject.keys.toList(growable: false);
      if (options.ordered) {
        namedSubjects.sort(compareCodePoints);
      }
      for (final s in namedSubjects) {
        final n = namedGraphObject[s]!;
        if (n.length > 1 || !n.containsKey('@id')) {
          graphEntries.add(options.ordered ? _sortNodeKeys(n) : n);
        }
      }
      node['@graph'] = graphEntries;
    }

    if (node.length > 1 || !node.containsKey('@id')) {
      result.add(options.ordered ? _sortNodeKeys(node) : node);
    }
  }

  return result;
}

/// Converts an RDF [object] term into its W3C JSON-LD 1.1 Section 8.5 Expanded
/// JSON-LD node-reference or value-object representation.
///
/// When [objectId] is non-null (`IriTerm` or `BlankNode`), returns a fresh
/// mutable `{'@id': objectId}` map whose identity may later be mutated in place
/// by Step 6 `compound-literal` or `@list` folding.
Map<String, Object?> _rdfObjectToJsonLd(
  RdfTerm object, {
  required String? objectId,
  required JsonLdFromRdfOptions options,
  required InputByteBudget jsonByteBudget,
}) {
  if (objectId != null) {
    return <String, Object?>{'@id': objectId};
  }

  final literal = object as Literal;
  final lex = literal.lexicalForm;
  final dt = literal.datatype.value;

  // 1. `i18n-datatype` directional literal decoding (`https://www.w3.org/ns/i18n#<lang>_<dir>`).
  // Require an explicit `'_'` separator so malformed fragments without `'_'`
  // stay typed literals rather than misparsing as directional strings.
  if (options.rdfDirection == RdfDirectionMode.i18nDatatype &&
      dt.startsWith(kI18nNamespace)) {
    final fragment = dt.substring(kI18nNamespace.length);
    final underscoreIdx = fragment.indexOf('_');
    if (underscoreIdx >= 0) {
      final langPart = fragment.substring(0, underscoreIdx);
      final dirPart = fragment.substring(underscoreIdx + 1);
      final validLang =
          langPart.isEmpty || LanguageTag.tryParse(langPart) != null;
      final validDir = BaseDirection.tryParse(dirPart) != null;
      if (validLang && validDir) {
        return <String, Object?>{
          '@direction': dirPart,
          if (langPart.isNotEmpty) '@language': langPart,
          '@value': lex,
        };
      }
    }
  }

  // 2. `useNativeTypes` conversion for `xsd:boolean`, `xsd:integer`, and
  // finite IEEE-754 binary64 `xsd:double` (`#t0027`, `#t0028` keep overflowing
  // numbers and `±INF`/`NaN` as typed string value objects).
  if (options.useNativeTypes) {
    if (dt == XsdIris.boolean) {
      if (lex == 'true' || lex == '1') {
        return <String, Object?>{'@value': true};
      }
      if (lex == 'false' || lex == '0') {
        return <String, Object?>{'@value': false};
      }
    } else if (dt == XsdIris.integer) {
      if (_isXsdIntegerLexical(lex)) {
        final d = XsdDatatypes.double.tryDecode(lex);
        if (d != null && d.isFinite) {
          return <String, Object?>{'@value': normalizeJsonNumber(d)};
        }
      }
    } else if (dt == XsdIris.double) {
      final d = XsdDatatypes.double.tryDecode(lex);
      if (d != null && d.isFinite) {
        return <String, Object?>{'@value': normalizeJsonNumber(d)};
      }
    }
  }

  // 3. `rdf:JSON` literal parsing into `{'@value': ..., '@type': '@json'}`
  // (`#tjs01`–`#tjs11`).
  if (dt == RdfIris.json) {
    final Object? parsedJson;
    try {
      parsedJson = parseJsonStringSlice(
        lex,
        allowNoncharacters: options.allowJsonNoncharacters,
        maxNestingDepth: options.quotas.maxNestingDepth,
        maxContainers: options.quotas.maxExpandedNodes,
        byteBudget: jsonByteBudget,
      );
    } on JsonLdSyntaxException catch (e) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.invalidJsonLiteral,
        message:
            !options.allowJsonNoncharacters &&
                e.message.contains('noncharacter')
            ? 'Invalid rdf:JSON literal: Unicode noncharacter rejected '
                  '(set allowJsonNoncharacters: true to permit non-I-JSON)'
            : 'Invalid rdf:JSON literal: ${e.message}',
        cause: e,
      );
    }
    return <String, Object?>{'@type': '@json', '@value': parsedJson};
  }

  // 4. Language-tagged (`rdf:langString`) literal.
  final lang = literal.language;
  if (lang != null) {
    return <String, Object?>{'@language': lang.value, '@value': lex};
  }

  // 5. Simple `xsd:string` vs. explicit datatype IRI value object.
  if (dt == XsdIris.string) {
    return <String, Object?>{'@value': lex};
  }
  return <String, Object?>{'@type': dt, '@value': lex};
}

/// Attempts to fold [clNode] under W3C Section 8.4 Step 6.1 (`compound-literal`),
/// returning the folded value-object entries or `null` if [clNode] does not
/// match the `rdf:CompoundLiteral` structural pattern.
///
/// Permits `'@id'` on [clNode] (since every subject map in `graphObject` is
/// initialized with `'@id'`, `#tdi11`, `#tdi12`). Throws
/// [JsonLdProcessingException] if [clNode] matches the compound-literal shape
/// but carries an ill-formed `rdf:language` or `rdf:direction`.
Map<String, Object?>? _tryBuildFoldedCompoundLiteral(
  Map<String, Object?> clNode,
) {
  for (final key in clNode.keys) {
    if (key != '@id' &&
        key != RdfIris.value &&
        key != RdfIris.direction &&
        key != RdfIris.language &&
        key != '@type') {
      return null;
    }
  }

  if (clNode.containsKey('@type')) {
    final types = clNode['@type'];
    if (types is! List<Object?> ||
        types.length != 1 ||
        types.single != RdfIris.compoundLiteral) {
      return null;
    }
  }

  final rawValue = _extractSinglePlainStringValue(clNode[RdfIris.value]);
  final rawDirection = _extractSinglePlainStringValue(
    clNode[RdfIris.direction],
  );
  if (rawValue == null || rawDirection == null) {
    return null;
  }

  String? rawLanguage;
  if (clNode.containsKey(RdfIris.language)) {
    rawLanguage = _extractSinglePlainStringValue(clNode[RdfIris.language]);
    if (rawLanguage == null) {
      return null;
    }
    if (LanguageTag.tryParse(rawLanguage) == null) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.invalidLanguageTaggedString,
        message: 'Compound literal carries an ill-formed BCP 47 rdf:language',
      );
    }
  }

  if (BaseDirection.tryParse(rawDirection) == null) {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.invalidBaseDirection,
      message: 'Compound literal rdf:direction must be "ltr" or "rtl"',
    );
  }

  return <String, Object?>{
    '@direction': rawDirection,
    '@language': ?rawLanguage,
    '@value': rawValue,
  };
}

/// Extracts `val` when [propValues] is a single-element list containing a plain
/// untyped, non-language-tagged `{'@value': String}` object, or returns `null`.
String? _extractSinglePlainStringValue(Object? propValues) {
  if (propValues is! List<Object?> || propValues.length != 1) {
    return null;
  }
  final item = propValues.single;
  if (item is! Map<String, Object?> || item.length != 1) {
    return null;
  }
  final val = item['@value'];
  return val is String ? val : null;
}

/// Whether [node] satisfies W3C Section 8.4 Step 6.3.3's criteria for a
/// foldable `rdf:List` blank-node cell (referenced strictly once across the
/// entire dataset, carrying single `rdf:first` and `rdf:rest` values, and no
/// extra properties other than optional `@type: [rdf:List]`).
bool _isWellFormedSingleReferencedListNode(
  Map<String, Object?> node,
  Map<String, _ReferenceUsage> referencedOnce,
) {
  final id = node['@id'];
  if (id is! String ||
      !id.startsWith('_:') ||
      !referencedOnce.containsKey(id)) {
    return false;
  }
  final first = node[RdfIris.first];
  final rest = node[RdfIris.rest];
  if (first is! List<Object?> ||
      first.length != 1 ||
      rest is! List<Object?> ||
      rest.length != 1) {
    return false;
  }
  final expectedMaxKeys = node.containsKey('@type') ? 4 : 3;
  if (node.length != expectedMaxKeys) {
    return false;
  }
  if (node.containsKey('@type')) {
    final types = node['@type'];
    if (types is! List<Object?> ||
        types.length != 1 ||
        types.single != RdfIris.list) {
      return false;
    }
  }
  return true;
}

/// Returns a shallow copy of [node] with keys ordered by [compareCodePoints].
///
/// Nested value-object and `@list` wrapper maps inside `node[predicateIri]`
/// already construct their keys in canonical code-point order (`@direction`,
/// `@language`, `@type`, `@value`), while `@type: @json` `'@value'` payloads
/// intentionally preserve their parsed JSON key encounter order.
Map<String, Object?> _sortNodeKeys(Map<String, Object?> node) {
  final sortedKeys = node.keys.toList(growable: false)..sort(compareCodePoints);
  return <String, Object?>{for (final k in sortedKeys) k: node[k]};
}

/// Whether [lex] matches the W3C XSD 1.1 `xsd:integer` lexical grammar
/// (`[+-]?[0-9]+`).
bool _isXsdIntegerLexical(String lex) {
  if (lex.isEmpty) {
    return false;
  }
  var i = 0;
  final c0 = lex.codeUnitAt(0);
  if (c0 == 0x2B || c0 == 0x2D) {
    i = 1;
    if (lex.length == 1) {
      return false;
    }
  }
  for (; i < lex.length; i++) {
    final cu = lex.codeUnitAt(i);
    if (cu < 0x30 || cu > 0x39) {
      return false;
    }
  }
  return true;
}

/// Deduplicates [triples] for custom non-[InMemoryDataset] `Graph`
/// implementations whose `.triples` iterable might yield duplicate triples.
Set<Triple> _deduplicateGraphTriples(Iterable<Triple> triples) {
  if (triples is Set<Triple>) {
    return triples;
  }
  return Set<Triple>.of(triples);
}

/// Scans [dataset] on the cold error path when `dataset.minimumProfile` exceeds
/// RDF 1.1 to locate a representative offending quad and throw a redacted
/// [JsonLdProfileException].
Never _throwFirstOffendingProfileException(Dataset dataset) {
  final targetProfile = dataset.minimumProfile;
  (Triple, RdfGraphName?)? fallbackBasic;

  (Triple, RdfGraphName?)? scanGraph(Graph g, RdfGraphName? gn) {
    for (final t in g.triples) {
      final obj = t.object;
      if (obj is TripleTerm) {
        return (t, gn);
      }
      if (obj is Literal && obj.baseDirection != null) {
        if (targetProfile == RdfVersionProfile.rdf12Basic) {
          return (t, gn);
        }
        fallbackBasic ??= (t, gn);
      }
    }
    return null;
  }

  var found = scanGraph(dataset.defaultGraph, null);
  if (found == null) {
    for (final gn in dataset.namedGraphNames) {
      found = scanGraph(dataset.namedGraph(gn), gn);
      if (found != null) {
        break;
      }
    }
  }
  final resolved = found ?? fallbackBasic;
  if (resolved != null && resolved.$1.object is TripleTerm) {
    throw JsonLdProfileException(
      detectedProfile: RdfVersionProfile.rdf12,
      offendingQuadExcerpt: formatRedactedQuadExcerpt(resolved.$1, resolved.$2),
    );
  }
  if (resolved != null) {
    throw JsonLdProfileException(
      detectedProfile: RdfVersionProfile.rdf12Basic,
      offendingQuadExcerpt: formatRedactedQuadExcerpt(resolved.$1, resolved.$2),
      message:
          'Dataset contains RDF 1.2-basic directional language literals '
          '(rdf:dirLangString); downgrade directional literals via '
          'RdfDirectionMode.i18nDatatype or RdfDirectionMode.compoundLiteral '
          'before calling JSON-LD 1.1 fromRdf',
    );
  }
  throw JsonLdProfileException(
    detectedProfile: targetProfile,
    offendingQuadExcerpt: '<unknown>',
  );
}

/// Formats [term] as either an IRI string or a `_:...` blank-node identifier
/// assigned by [labeler].
String _termId(RdfSubject term, _SinglePassBlankNodeLabeler labeler) {
  if (term is IriTerm) {
    return term.value;
  }
  return labeler.labelFor(term as BlankNode);
}

/// Back-reference triple `(node, property, value)` recorded for `rdf:nil` and
/// single-referenced blank-node objects per W3C Section 8.4 Step 5.6.
final class _ReferenceUsage {
  /// Referencing subject map inside `graphObject`.
  final Map<String, Object?> node;

  /// Expanded predicate IRI on [node] pointing to [value].
  final String property;

  /// Shared mutable `{'@id': ...}` map stored inside `node[property]`, mutated
  /// in place if Step 6 folds the target into a compound literal or `@list`.
  final Map<String, Object?> value;

  /// Creates an immutable back-reference record.
  const _ReferenceUsage({
    required this.node,
    required this.property,
    required this.value,
  });
}

/// Single-pass encounter-order `BlankNode` labeler matching `BlankNodeLabeler`
/// in `package:rdf_dart`'s `NQuadsEncoder` and `TrigEncoder`.
///
/// Preserves valid, unclaimed `BlankNode.debugLabel` suffixes when
/// [preserveLabels] is `true`, and falls back to collision-safe sequential
/// `_:b0`, `_:b1`, ... identifiers whenever a label is absent, syntactically
/// invalid, or already claimed by an earlier `BlankNode`.
final class _SinglePassBlankNodeLabeler {
  /// Whether valid unclaimed `BlankNode.debugLabel` suffixes are preserved.
  final bool preserveLabels;

  /// Memoized `_:...` identifier per visited [BlankNode] identity.
  final Map<BlankNode, String> _assigned = <BlankNode, String>{};

  /// Unprefixed suffixes already claimed in this `fromRdf` invocation.
  final Set<String> _usedSuffixes = <String>{};

  /// Monotonic counter for generated `b0`, `b1`, ... fallback suffixes.
  int _counter = 0;

  /// Creates a per-invocation blank-node labeler.
  _SinglePassBlankNodeLabeler({required this.preserveLabels});

  /// Returns the collision-free `_:...` identifier assigned to [node].
  String labelFor(BlankNode node) {
    final existing = _assigned[node];
    if (existing != null) {
      return existing;
    }

    if (preserveLabels) {
      final candidate = node.debugLabel;
      if (candidate != null &&
          isValidBlankNodeLabel(candidate) &&
          _usedSuffixes.add(candidate)) {
        final full = '_:$candidate';
        _assigned[node] = full;
        return full;
      }
    }

    while (true) {
      final generated = 'b${_counter++}';
      if (_usedSuffixes.add(generated)) {
        final full = '_:$generated';
        _assigned[node] = full;
        return full;
      }
    }
  }
}
