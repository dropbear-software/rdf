/// W3C JSON-LD 1.1 Deserialize JSON-LD to RDF processor (`toRdf` and
/// `toRdfAsync`, W3C JSON-LD 1.1 Processing Algorithms and API Sections
/// 8.1–8.3 and 8.6).
///
/// Combines [ExpansionStepper] (`expandInternalSync` / `expandInternalAsync`),
/// [NodeMapGenerator] (Section 7.2), iterative `O(1)`-stack `rdf:List`
/// materialization ([_ListRdfFrame], Section 8.3), RFC 8785 JCS `@type: @json`
/// canonicalization (`package:rfc8785`), and W3C Section 8.6 numeric/directional
/// literal conversion while enforcing pre-drop `JsonLdQuotas.maxQuads` limits
/// and standard RDF 1.1 (`produceGeneralizedRdf: false`) filtering.
library;

import 'package:rdf_dart/rdf_dart.dart';
import 'package:rfc8785/rfc8785.dart' show JcsCanonicalizer, JcsException;

import '../collation/code_point_order.dart';
import '../exception.dart';
import '../expand/expand_options.dart';
import '../expand/expansion_stepper.dart';
import '../input.dart';
import '../iri/lax_iri_resolver.dart';
import '../json/json_writer.dart';
import '../loader/document_loader.dart';
import '../node_map/node_map_generator.dart';
import '../quotas.dart';

/// Deserializes [input] synchronously into a W3C RDF 1.1 [Dataset] (adding
/// quads directly into caller-supplied [target] when provided).
///
/// Per W3C JSON-LD 1.1 `toRdf`, statements with unresolved relative IRIs (when
/// `baseIri` and `@base` are absent) or ill-formed IRIs/tags are omitted; use
/// [JsonLdToRdfOptions.onWarning] to observe or throw on dropped statements.
Dataset toRdf(
  JsonLdInput input, {
  Dataset? target,
  JsonLdToRdfOptions options = const JsonLdToRdfOptions(),
  SyncDocumentLoader documentLoader = offlineSyncDocumentLoader,
}) => deserializeJsonLdToRdfSync(
  input,
  target: target,
  options: options,
  documentLoader: documentLoader,
);

/// Deserializes [input] asynchronously into a W3C RDF 1.1 [Dataset] (adding
/// quads directly into caller-supplied [target] when provided).
///
/// Per W3C JSON-LD 1.1 `toRdf`, statements with unresolved relative IRIs (when
/// `baseIri` and `@base` are absent) or ill-formed IRIs/tags are omitted; use
/// [JsonLdToRdfOptions.onWarning] to observe or throw on dropped statements.
Future<Dataset> toRdfAsync(
  JsonLdInput input, {
  Dataset? target,
  JsonLdToRdfOptions options = const JsonLdToRdfOptions(),
  AsyncDocumentLoader documentLoader = offlineAsyncDocumentLoader,
}) async {
  final expandOptions = JsonLdExpandOptions(
    baseIri: options.baseIri,
    expandContext: options.expandContext,
    allowJsonNoncharacters: options.allowJsonNoncharacters,
    quotas: options.quotas,
    onWarning: options.onWarning,
  );
  final expanded = await expandInternalAsync(
    input,
    options: expandOptions,
    documentLoader: documentLoader,
  );
  return _convertExpandedToRdfDataset(
    expanded,
    target: target,
    options: options,
  );
}

/// Package-internal synchronous `toRdf` pipeline shared by [toRdf] and
/// `JsonLdDecoder`.
Dataset deserializeJsonLdToRdfSync(
  JsonLdInput input, {
  required Dataset? target,
  required JsonLdToRdfOptions options,
  required SyncDocumentLoader documentLoader,
  int initialDebitedBytes = 0,
  bool preDebitedRootJson = false,
}) {
  final expandOptions = JsonLdExpandOptions(
    baseIri: options.baseIri,
    expandContext: options.expandContext,
    allowJsonNoncharacters: options.allowJsonNoncharacters,
    quotas: options.quotas,
    onWarning: options.onWarning,
  );
  final expanded = expandInternalSync(
    input,
    options: expandOptions,
    documentLoader: documentLoader,
    initialDebitedBytes: initialDebitedBytes,
    preDebitedRootJson: preDebitedRootJson,
  );
  return _convertExpandedToRdfDataset(
    expanded,
    target: target,
    options: options,
  );
}

/// Converts an Expanded JSON-LD document [expanded] into RDF 1.1 quads inside
/// [target] (or a fresh [InMemoryDataset] when [target] is `null`).
///
/// Charges `JsonLdQuotas.maxQuads` *before* dropping statements with ill-formed
/// IRIs, language tags, datatypes, or blank-node predicates so adversarial
/// `#twf*`-style payloads cannot bypass statement budgets.
Dataset _convertExpandedToRdfDataset(
  List<Map<String, Object?>> expanded, {
  required Dataset? target,
  required JsonLdToRdfOptions options,
}) {
  final dataset = target ?? InMemoryDataset();
  final quotas = options.quotas;
  final maxQuads = quotas.maxQuads;
  final onWarning = options.onWarning;

  final issuer = BlankNodeIdIssuer();
  final nodeMap = NodeMapGenerator(issuer)
      .generate(expanded, documentUrl: options.baseIri?.value);

  final bnodePool = <String, BlankNode>{};
  BlankNode resolveBlankNode(String bnodeId) {
    final existing = bnodePool[bnodeId];
    if (existing != null) {
      return existing;
    }
    final suffix = bnodeId.startsWith('_:') ? bnodeId.substring(2) : bnodeId;
    final created = BlankNode(suffix.isEmpty ? null : suffix);
    bnodePool[bnodeId] = created;
    return created;
  }

  RdfSubject? tryParseSubjectOrGraph(String id) {
    if (id.startsWith('_:')) {
      final suffix = id.substring(2);
      if (!isValidBlankNodeLabel(suffix)) {
        onWarning?.call(
          buildStructuredRefWarning(
            kind: JsonLdWarningKind.malformedIriDropped,
            prefix: 'Omitted malformed blank-node identifier',
            rawReference: id,
          ),
        );
        return null;
      }
      return resolveBlankNode(id);
    }
    final iriTerm = IriTerm.tryParse(id);
    if (iriTerm == null) {
      onWarning?.call(
        buildStructuredRefWarning(
          kind: JsonLdWarningKind.malformedIriDropped,
          prefix: 'Omitted statement with non-well-formed or relative IRI',
          rawReference: id,
        ),
      );
      return null;
    }
    return iriTerm;
  }

  var attemptedQuads = 0;
  void chargeAttemptedQuads(int count) {
    attemptedQuads += count;
    if (maxQuads != null && attemptedQuads > maxQuads) {
      throw JsonLdQuotaException(
        quota: JsonLdQuotaKind.maxQuads,
        maxAllowed: maxQuads,
        observed: attemptedQuads,
        documentUrl: options.baseIri?.value,
      );
    }
  }

  final jcsCanonicalizer = JcsCanonicalizer(
    allowNoncharacters: options.allowJsonNoncharacters,
  );

  final sortedGraphNames = nodeMap.keys.toList(growable: false)
    ..sort(compareCodePoints);

  for (final graphKey in sortedGraphNames) {
    final graphNodes = nodeMap[graphKey]!;
    RdfGraphName? targetGraphName;
    if (graphKey != '@default') {
      targetGraphName = tryParseSubjectOrGraph(graphKey);
      if (targetGraphName == null) {
        chargeAttemptedQuads(_countNodeMapValues(graphNodes));
        continue;
      }
    }

    final Graph targetGraph = targetGraphName == null
        ? dataset.defaultGraph
        : dataset.namedGraph(targetGraphName);

    final sortedSubjects = graphNodes.keys.toList(growable: false)
      ..sort(compareCodePoints);

    for (final subjectKey in sortedSubjects) {
      final node = graphNodes[subjectKey]!;
      final subjectTerm = tryParseSubjectOrGraph(subjectKey);
      if (subjectTerm == null) {
        chargeAttemptedQuads(_countSingleNodeValues(node));
        continue;
      }

      final sortedProps = node.keys.toList(growable: false)
        ..sort(compareCodePoints);

      for (final property in sortedProps) {
        final rawValues = node[property];
        if (property == '@type') {
          final types = rawValues is List<Object?>
              ? rawValues
              : <Object?>[rawValues];
          for (final typeItem in types) {
            chargeAttemptedQuads(1);
            if (typeItem is! String) {
              continue;
            }
            final objTerm = tryParseSubjectOrGraph(typeItem);
            if (objTerm != null) {
              targetGraph.add(Triple(subjectTerm, Rdf.type, objTerm));
            }
          }
          continue;
        }

        if (isJsonLdKeyword(property)) {
          continue;
        }

        final values = rawValues is List<Object?>
            ? rawValues
            : <Object?>[rawValues];

        // Standard W3C RDF 1.1 (`produceGeneralizedRdf: false`): omit blank-node
        // predicates.
        if (property.startsWith('_:')) {
          chargeAttemptedQuads(values.length);
          onWarning?.call(
            buildStructuredRefWarning(
              kind: JsonLdWarningKind.blankNodePredicateDropped,
              prefix: 'Omitted blank-node predicate under standard RDF 1.1 (produceGeneralizedRdf: false)',
              rawReference: property,
            ),
          );
          continue;
        }

        final predicateTerm = IriTerm.tryParse(property);
        if (predicateTerm == null) {
          chargeAttemptedQuads(values.length);
          onWarning?.call(
            buildStructuredRefWarning(
              kind: JsonLdWarningKind.malformedIriDropped,
              prefix: 'Omitted non-well-formed or relative predicate IRI',
              rawReference: property,
            ),
          );
          continue;
        }

        for (final item in values) {
          chargeAttemptedQuads(1);
          if (item is! Map<String, Object?>) {
            continue;
          }
          final extraTriples = <Triple>[];
          final objTerm = _convertObjectToRdfIterative(
            item,
            extraTriples: extraTriples,
            issuer: issuer,
            resolveBlankNode: resolveBlankNode,
            tryParseSubjectOrGraph: tryParseSubjectOrGraph,
            chargeAttemptedQuads: chargeAttemptedQuads,
            jcsCanonicalizer: jcsCanonicalizer,
            options: options,
          );
          if (objTerm != null) {
            targetGraph.add(Triple(subjectTerm, predicateTerm, objTerm));
          }
          if (extraTriples.isNotEmpty) {
            targetGraph.addAll(extraTriples);
          }
        }
      }
    }
  }

  return dataset;
}

/// Converts a single expanded JSON-LD object (node object, value object, or
/// arbitrarily deep `@list` chain) into an [RdfTerm] in `O(1)` native call-stack
/// space, appending generated list and `compound-literal` triples to
/// [extraTriples].
RdfTerm? _convertObjectToRdfIterative(
  Map<String, Object?> rootItem, {
  required List<Triple> extraTriples,
  required BlankNodeIdIssuer issuer,
  required BlankNode Function(String bnodeId) resolveBlankNode,
  required RdfSubject? Function(String id) tryParseSubjectOrGraph,
  required void Function(int count) chargeAttemptedQuads,
  required JcsCanonicalizer jcsCanonicalizer,
  required JsonLdToRdfOptions options,
}) {
  if (!rootItem.containsKey('@list')) {
    return _convertNonListObjectToRdf(
      rootItem,
      extraTriples: extraTriples,
      issuer: issuer,
      resolveBlankNode: resolveBlankNode,
      tryParseSubjectOrGraph: tryParseSubjectOrGraph,
      chargeAttemptedQuads: chargeAttemptedQuads,
      jcsCanonicalizer: jcsCanonicalizer,
      options: options,
    );
  }

  final rootList = rootItem['@list'] as List<Object?>;
  if (rootList.isEmpty) {
    return Rdf.nil;
  }

  final stack = <_ListRdfFrame>[
    _ListRdfFrame.allocate(rootList, issuer, resolveBlankNode),
  ];
  final rootHead = stack.first.bnodes.first;

  while (stack.isNotEmpty) {
    final top = stack.last;
    if (top.pendingChildHead != null) {
      final cellIdx = top.index - 1;
      final cellSubject = top.bnodes[cellIdx];
      chargeAttemptedQuads(2);
      extraTriples.add(Triple(cellSubject, Rdf.first, top.pendingChildHead!));
      final restObj = cellIdx + 1 < top.bnodes.length
          ? top.bnodes[cellIdx + 1]
          : Rdf.nil;
      extraTriples.add(Triple(cellSubject, Rdf.rest, restObj));
      extraTriples.addAll(top.pendingChildEmbedded!);
      top.pendingChildHead = null;
      top.pendingChildEmbedded = null;
    }

    if (top.index >= top.items.length) {
      final finishedTriples = top.listTriples;
      stack.removeLast();
      if (stack.isEmpty) {
        extraTriples.addAll(finishedTriples);
      } else {
        stack.last.pendingChildEmbedded = finishedTriples;
      }
      continue;
    }

    final cellIdx = top.index++;
    final cellSubject = top.bnodes[cellIdx];
    final item = top.items[cellIdx];
    final restObj = cellIdx + 1 < top.bnodes.length
        ? top.bnodes[cellIdx + 1]
        : Rdf.nil;

    if (item is! Map<String, Object?>) {
      chargeAttemptedQuads(1);
      top.listTriples.add(Triple(cellSubject, Rdf.rest, restObj));
      continue;
    }

    if (item.containsKey('@list')) {
      final nestedItems = item['@list'] as List<Object?>;
      if (nestedItems.isEmpty) {
        chargeAttemptedQuads(2);
        top.listTriples
          ..add(Triple(cellSubject, Rdf.first, Rdf.nil))
          ..add(Triple(cellSubject, Rdf.rest, restObj));
      } else {
        final childFrame = _ListRdfFrame.allocate(
          nestedItems,
          issuer,
          resolveBlankNode,
        );
        top.pendingChildHead = childFrame.bnodes.first;
        stack.add(childFrame);
      }
      continue;
    }

    final embedded = <Triple>[];
    final converted = _convertNonListObjectToRdf(
      item,
      extraTriples: embedded,
      issuer: issuer,
      resolveBlankNode: resolveBlankNode,
      tryParseSubjectOrGraph: tryParseSubjectOrGraph,
      chargeAttemptedQuads: chargeAttemptedQuads,
      jcsCanonicalizer: jcsCanonicalizer,
      options: options,
    );
    if (converted != null) {
      chargeAttemptedQuads(2);
      top.listTriples.add(Triple(cellSubject, Rdf.first, converted));
    } else {
      // W3C §8.3 Step 3.3–3.4 (`#tli12`, `#tli14`): omit `rdf:first` when item
      // is non-well-formed, while preserving the list blank node and `rdf:rest`!
      chargeAttemptedQuads(1);
    }
    top.listTriples
      ..add(Triple(cellSubject, Rdf.rest, restObj))
      ..addAll(embedded);
  }

  return rootHead;
}

/// Converts a single non-`@list` expanded JSON-LD map (node reference or value
/// object) into an [RdfTerm] per W3C Section 8.2 Object to RDF Conversion, or
/// returns `null` (notifying `options.onWarning` where applicable) when the
/// object is not well-formed RDF 1.1.
RdfTerm? _convertNonListObjectToRdf(
  Map<String, Object?> item, {
  required List<Triple> extraTriples,
  required BlankNodeIdIssuer issuer,
  required BlankNode Function(String bnodeId) resolveBlankNode,
  required RdfSubject? Function(String id) tryParseSubjectOrGraph,
  required void Function(int count) chargeAttemptedQuads,
  required JcsCanonicalizer jcsCanonicalizer,
  required JsonLdToRdfOptions options,
}) {
  // Steps 1–2: node object.
  if (!item.containsKey('@value')) {
    final rawId = item['@id'];
    if (rawId is! String) {
      return null;
    }
    return tryParseSubjectOrGraph(rawId);
  }

  // Step 4–5: value object.
  final rawValue = item['@value'];
  final rawDatatype = item['@type'];
  final onWarning = options.onWarning;

  // Step 6: validate explicit `@type` (if non-null and not `'@json'`),
  // rejecting reserved `rdf:langString` and `rdf:dirLangString` before
  // `Literal.typed` so raw lexical scalars never enter `FormatException`!
  IriTerm? explicitDatatypeTerm;
  if (rawDatatype != null && rawDatatype != '@json') {
    if (rawDatatype is! String) {
      return null;
    }
    explicitDatatypeTerm = IriTerm.tryParse(rawDatatype);
    if (explicitDatatypeTerm == null) {
      onWarning?.call(
        buildStructuredRefWarning(
          kind: JsonLdWarningKind.malformedIriDropped,
          prefix: 'Omitted literal with ill-formed datatype IRI',
          rawReference: rawDatatype,
        ),
      );
      return null;
    }
    if (explicitDatatypeTerm == Rdf.langString ||
        explicitDatatypeTerm == Rdf.dirLangString) {
      onWarning?.call(
        buildStructuredRefWarning(
          kind: JsonLdWarningKind.malformedDatatypeDropped,
          prefix:
              'Omitted literal using reserved language datatype IRI in @type',
          rawReference: rawDatatype,
        ),
      );
      return null;
    }
  }

  // Step 7: validate `@language` via `LanguageTag.tryParse` BEFORE Step 13
  // (`#twf05`).
  LanguageTag? parsedLangTag;
  String? rawLangStr;
  if (item.containsKey('@language')) {
    final langObj = item['@language'];
    if (langObj is! String) {
      return null;
    }
    parsedLangTag = LanguageTag.tryParse(langObj);
    if (parsedLangTag == null) {
      onWarning?.call(
        buildStructuredRefWarning(
          kind: JsonLdWarningKind.malformedLanguageTagDropped,
          prefix: 'Omitted literal with ill-formed BCP 47 @language tag',
          rawReference: langObj,
        ),
      );
      return null;
    }
    rawLangStr = langObj;
  }

  // Step 8: `@type: @json` canonicalization via `package:rfc8785`.
  if (rawDatatype == '@json') {
    final String canonicalJson;
    try {
      canonicalJson = jcsCanonicalizer.encode(rawValue);
    } on JcsException catch (e) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.invalidJsonLiteral,
        message:
            !options.allowJsonNoncharacters &&
                e.reason.name == 'disallowedNoncharacter'
            ? 'Invalid @type: @json literal: Unicode noncharacter rejected '
                  '(set allowJsonNoncharacters: true to permit non-I-JSON)'
            : 'Invalid @type: @json literal: ${e.message}',
        documentUrl: options.baseIri?.value,
      );
    }
    return Literal.typed(canonicalJson, Rdf.json);
  }

  // Step 9: boolean value.
  String lexicalForm;
  IriTerm? effectiveDatatype = explicitDatatypeTerm;
  if (rawValue is bool) {
    lexicalForm = rawValue ? 'true' : 'false';
    effectiveDatatype ??= Xsd.boolean;
  } else if (rawValue is num) {
    // Steps 10–11: IEEE-754 binary64 number conversion (`#t0035`, `[2^53, 10^21)`).
    final d = rawValue.toDouble();
    final isDoubleForm =
        (d % 1.0 != 0.0) || d.abs() >= 1e21 || effectiveDatatype == Xsd.double;
    if (isDoubleForm) {
      lexicalForm = formatJsonLdDouble15(d);
      effectiveDatatype ??= Xsd.double;
    } else {
      lexicalForm = d == 0.0
          ? '0'
          : (d.abs() <= 9007199254740991.0
                ? d.toInt().toString()
                : BigInt.from(d).toString());
      effectiveDatatype ??= Xsd.integer;
    }
  } else if (rawValue is String) {
    lexicalForm = rawValue;
  } else {
    return null;
  }

  // Step 13: `@direction` handling (`i18n-datatype` or `compound-literal`).
  if (item.containsKey('@direction') && options.rdfDirection != null) {
    final rawDir = item['@direction'];
    if (rawDir is! String) {
      return null;
    }
    final lcLang = rawLangStr?.toLowerCase() ?? '';
    switch (options.rdfDirection!) {
      case RdfDirectionMode.i18nDatatype:
        final i18nIri = '$kI18nNamespace${lcLang}_$rawDir';
        final maxIriLen = options.quotas.maxExpandedIriLength;
        if (maxIriLen != null && i18nIri.length > maxIriLen) {
          throw JsonLdQuotaException(
            quota: JsonLdQuotaKind.maxExpandedIriLength,
            maxAllowed: maxIriLen,
            observed: i18nIri.length,
            documentUrl: options.baseIri?.value,
          );
        }
        final dtTerm = IriTerm.tryParse(i18nIri);
        if (dtTerm == null) {
          onWarning?.call(
            buildStructuredRefWarning(
              kind: JsonLdWarningKind.malformedDatatypeDropped,
              prefix: 'Omitted ill-formed i18n directional datatype IRI',
              rawReference: i18nIri,
            ),
          );
          return null;
        }
        return Literal.typed(lexicalForm, dtTerm);

      case RdfDirectionMode.compoundLiteral:
        final clNode = resolveBlankNode(issuer.issue());
        chargeAttemptedQuads(parsedLangTag != null ? 3 : 2);
        extraTriples.add(
          Triple(clNode, Rdf.value, Literal.string(lexicalForm)),
        );
        if (parsedLangTag != null) {
          extraTriples.add(
            Triple(clNode, Rdf.language, Literal.string(lcLang)),
          );
        }
        extraTriples.add(Triple(clNode, Rdf.direction, Literal.string(rawDir)));
        return clNode;
    }
  }

  // Step 14: standard language-tagged, typed, or plain `xsd:string` literal.
  if (parsedLangTag != null) {
    return Literal.lang(lexicalForm, parsedLangTag);
  }
  if (effectiveDatatype != null) {
    return Literal.typed(lexicalForm, effectiveDatatype);
  }
  return Literal.string(lexicalForm);
}

/// Counts total property values across all subjects in [graphNodes] so dropped
/// ill-formed named graphs still debit `JsonLdQuotas.maxQuads`.
int _countNodeMapValues(Map<String, Map<String, Object?>> graphNodes) {
  var total = 0;
  for (final node in graphNodes.values) {
    total += _countSingleNodeValues(node);
  }
  return total;
}

/// Counts total property values on a single [node] (excluding `@id` and
/// `@index`) for pre-drop `JsonLdQuotas.maxQuads` accounting.
int _countSingleNodeValues(Map<String, Object?> node) {
  var total = 0;
  for (final entry in node.entries) {
    if (entry.key == '@id' || entry.key == '@index') {
      continue;
    }
    final v = entry.value;
    total += v is List ? v.length : 1;
  }
  return total;
}

/// Heap frame materializing a non-empty `@list` array into `rdf:first` /
/// `rdf:rest` triples in `O(1)` native call-stack space (W3C Section 8.3).
///
/// Pre-allocates all [bnodes] for [items] upfront via [_ListRdfFrame.allocate]
/// so blank-node numbering (`_:b0`, `_:b1`, ...) matches W3C Section 8.3 Step 2
/// even when list elements contain nested `@list`s or `compound-literal`s.
final class _ListRdfFrame {
  /// Expanded items of this `@list`.
  final List<Object?> items;

  /// Pre-allocated list-cell blank nodes (`bnodes.length == items.length`).
  final List<BlankNode> bnodes;

  /// `rdf:first` / `rdf:rest` and embedded compound-literal triples accumulated
  /// for this list level.
  final List<Triple> listTriples = <Triple>[];

  /// Index of the next list cell in [items] to convert.
  int index = 0;

  /// Head blank node of a nested non-empty child `@list` pushed at `index - 1`.
  BlankNode? pendingChildHead;

  /// Triples generated by the nested child `@list` awaiting splicing after this
  /// cell's `rdf:first` and `rdf:rest` triples.
  List<Triple>? pendingChildEmbedded;

  _ListRdfFrame._(this.items, this.bnodes);

  /// Pre-allocates one blank node per element in [items] in forward order (W3C
  /// Section 8.3 Step 2) and returns a ready [_ListRdfFrame].
  factory _ListRdfFrame.allocate(
    List<Object?> items,
    BlankNodeIdIssuer issuer,
    BlankNode Function(String bnodeId) resolveBlankNode,
  ) {
    final allocated = <BlankNode>[
      for (var i = 0; i < items.length; i++) resolveBlankNode(issuer.issue()),
    ];
    return _ListRdfFrame._(items, allocated);
  }
}
