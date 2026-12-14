import 'dart:convert';
import 'dart:typed_data';

import 'package:iri/iri.dart';
import 'package:rdf_dart/rdf_dart.dart'
    show
        BaseDirection,
        BlankNode,
        IriTerm,
        LanguageTag,
        Literal,
        RdfIris,
        RdfSubject,
        RdfTerm,
        RdfVersionProfile,
        Triple,
        TripleTerm,
        XsdIris,
        findUnpairedSurrogateOffset,
        formatDiagnosticExcerpt;

import '../protocol/sparql_result.dart';

/// Default W3C SPARQL 1.2 Query Results JSON (`application/sparql-results+json`,
/// `.srj`) codec instance.
const SparqlJsonResultsCodec sparqlJsonResults = SparqlJsonResultsCodec();

/// Transport-free W3C SPARQL 1.2 Query Results JSON
/// (`application/sparql-results+json`, `.srj`) codec converting between
/// [SparqlResultsDocument] ([SparqlSelectResults] or [SparqlAskResult]) and
/// JSON text or UTF-8 bytes.
///
/// Enforces pre-parse JSON container depth bounds ([maxJsonDepth]), iterative
/// RDF 1.2 quoted triple-term depth bounds ([maxTripleTermDepth]), and total
/// `SELECT` slot allocation bounds ([maxSelectCells]).
final class SparqlJsonResultsCodec
    extends Codec<SparqlResultsDocument, String> {
  /// Default maximum `1`-based JSON container (`{` / `[`) nesting depth
  /// (`1024 >= 2 * 256 + 5 = 517`, preserving round-trip symmetry for
  /// `256`-deep [TripleTerm]s).
  static const int defaultMaxJsonDepth = 1024;

  /// Default maximum nested RDF 1.2 `"type": "triple"` depth (`256`).
  static const int defaultMaxTripleTermDepth = 256;

  /// Default maximum total allocated `SELECT` row cells (`2,097,152`).
  static const int defaultMaxSelectCells = 2097152;

  /// Maximum `1`-based JSON container (`{` / `[`) nesting depth permitted
  /// before `json.decoder` runs (`> 0`).
  final int maxJsonDepth;

  /// Maximum nested RDF 1.2 `"type": "triple"` depth permitted on both decode
  /// and encode (`> 0`).
  final int maxTripleTermDepth;

  /// Maximum total `SELECT` row cells permitted per decoded document (`> 0`).
  final int maxSelectCells;

  /// Creates a [SparqlJsonResultsCodec] with configurable resource bounds.
  ///
  /// All bounds must be strictly positive (`> 0`); invalid values throw
  /// [RangeError] when invoking [decoder], [encoder], [decode], [encode], or
  /// [decodeUtf8].
  // Note: `: assert(...)` initializers are intentionally omitted on `const`
  // constructors here (and on Decoder/Encoder below) so `dart test`
  // (`--enable-asserts`) reaches `_checkBounds()` and throws `RangeError`
  // rather than `AssertionError`.
  const SparqlJsonResultsCodec({
    this.maxJsonDepth = defaultMaxJsonDepth,
    this.maxTripleTermDepth = defaultMaxTripleTermDepth,
    this.maxSelectCells = defaultMaxSelectCells,
  });

  /// Validates configured resource bounds on operation entry so invalid `const`
  /// instances fail deterministically with [RangeError] in both debug and
  /// release modes.
  void _checkBounds() {
    _validatePositive(maxJsonDepth, 'maxJsonDepth');
    _validatePositive(maxTripleTermDepth, 'maxTripleTermDepth');
    _validatePositive(maxSelectCells, 'maxSelectCells');
  }

  @override
  SparqlJsonResultsDecoder get decoder {
    _checkBounds();
    return SparqlJsonResultsDecoder(
      maxJsonDepth: maxJsonDepth,
      maxTripleTermDepth: maxTripleTermDepth,
      maxSelectCells: maxSelectCells,
    );
  }

  @override
  SparqlJsonResultsEncoder get encoder {
    _checkBounds();
    return SparqlJsonResultsEncoder(maxTripleTermDepth: maxTripleTermDepth);
  }

  @override
  SparqlResultsDocument decode(String encoded) {
    _checkBounds();
    return SparqlJsonResultsDecoder(
      maxJsonDepth: maxJsonDepth,
      maxTripleTermDepth: maxTripleTermDepth,
      maxSelectCells: maxSelectCells,
    ).convert(encoded);
  }

  @override
  String encode(SparqlResultsDocument input) {
    _checkBounds();
    return SparqlJsonResultsEncoder(maxTripleTermDepth: maxTripleTermDepth)
        .convert(input);
  }

  /// Decodes UTF-8 [bytes] directly through a fused UTF-8 + JSON decoder after
  /// verifying [maxJsonDepth], avoiding an intermediate full-document [String].
  ///
  /// Throws [RangeError] if any configured bound is `<= 0`.
  /// Throws [FormatException] on invalid UTF-8, malformed JSON, depth/cell
  /// overflow, or W3C SRJ schema violations.
  SparqlResultsDocument decodeUtf8(Uint8List bytes) {
    _checkBounds();
    return SparqlJsonResultsDecoder(
      maxJsonDepth: maxJsonDepth,
      maxTripleTermDepth: maxTripleTermDepth,
      maxSelectCells: maxSelectCells,
    ).convertUtf8(bytes);
  }
}

/// Decoder converting W3C SPARQL 1.2 Query Results JSON (`.srj`) text or UTF-8
/// bytes into a [SparqlResultsDocument].
final class SparqlJsonResultsDecoder
    extends Converter<String, SparqlResultsDocument> {
  /// Maximum `1`-based JSON container (`{` / `[`) nesting depth (`> 0`).
  final int maxJsonDepth;

  /// Maximum nested RDF 1.2 `"type": "triple"` depth (`> 0`).
  final int maxTripleTermDepth;

  /// Maximum total `SELECT` row cells (`> 0`).
  final int maxSelectCells;

  /// Creates a [SparqlJsonResultsDecoder] with configurable resource bounds.
  const SparqlJsonResultsDecoder({
    this.maxJsonDepth = SparqlJsonResultsCodec.defaultMaxJsonDepth,
    this.maxTripleTermDepth = SparqlJsonResultsCodec.defaultMaxTripleTermDepth,
    this.maxSelectCells = SparqlJsonResultsCodec.defaultMaxSelectCells,
  });

  void _checkBounds() {
    _validatePositive(maxJsonDepth, 'maxJsonDepth');
    _validatePositive(maxTripleTermDepth, 'maxTripleTermDepth');
    _validatePositive(maxSelectCells, 'maxSelectCells');
  }

  @override
  SparqlResultsDocument convert(String input) {
    _checkBounds();
    _scanJsonDepthString(input, maxJsonDepth);
    final Object? decoded = json.decode(input);
    return _decodeDocument(decoded);
  }

  /// Decodes UTF-8 [bytes] into a [SparqlResultsDocument] without allocating an
  /// intermediate full-document [String].
  ///
  /// Throws [RangeError] if any configured bound is `<= 0`.
  /// Throws [FormatException] on invalid UTF-8, malformed JSON, depth/cell
  /// overflow, or W3C SRJ schema violations.
  SparqlResultsDocument convertUtf8(Uint8List bytes) {
    _checkBounds();
    _scanJsonDepthUtf8(bytes, maxJsonDepth);
    // Fusing Utf8Decoder with json.decoder streams decoded chunks directly into
    // the JSON parser instead of materializing a contiguous 16–32 MiB String.
    final Object? decoded = const Utf8Decoder(allowMalformed: false)
        .fuse(json.decoder)
        .convert(bytes);
    return _decodeDocument(decoded);
  }

  /// Validates the top-level `.srj` envelope (W3C SRJ §2, §3.1, §4) and
  /// dispatches between `ASK` (`"boolean"`) and `SELECT` (`"results"`).
  ///
  /// Unknown vendor extension keys on the root, `"head"`, and `"results"`
  /// objects are tolerated per W3C SRJ conventions, whereas `"boolean"` and
  /// `"results"` are strictly mutually exclusive.
  SparqlResultsDocument _decodeDocument(Object? root) {
    if (root is! Map<String, dynamic>) {
      _failAt('/', 'Root value must be a JSON object.');
    }

    if (!root.containsKey('head')) {
      _failAt('/', 'Root object must contain a "head" member.');
    }
    final headRaw = root['head'];
    if (headRaw is! Map<String, dynamic>) {
      _failAt('/head', '"head" must be a JSON object.');
    }

    final links = _decodeHeadLinks(headRaw);
    final version = _decodeHeadVersion(headRaw);

    final hasBoolean = root.containsKey('boolean');
    final hasResults = root.containsKey('results');
    if (hasBoolean && hasResults) {
      _failAt('/', 'Root object cannot contain both "boolean" and "results".');
    }
    if (!hasBoolean && !hasResults) {
      _failAt('/', 'Root object must contain either "results" or "boolean".');
    }

    if (hasBoolean) {
      // W3C SRJ §4.1 forbids "vars" inside "head" on boolean ASK responses.
      if (headRaw.containsKey('vars')) {
        _failAt(
          '/head/vars',
          '"head"."vars" is forbidden in ASK boolean results (SRJ §4.1).',
        );
      }
      final booleanRaw = root['boolean'];
      if (booleanRaw is! bool) {
        _failAt('/boolean', '"boolean" must be a JSON boolean.');
      }
      return SparqlAskResult(booleanRaw, links: links, version: version);
    }

    return _decodeSelectResults(
      headRaw: headRaw,
      resultsRaw: root['results'],
      links: links,
      version: version,
    );
  }

  /// Validates optional `"head"."link"` (SRJ §3.1).
  ///
  /// Uses `containsKey` rather than null-checking `head['link']` so an explicit
  /// `"link": null` is rejected at `/head/link` instead of silently treated as
  /// omitted. Also checks for lone UTF-16 surrogates, which `json.decode` can
  /// produce from escaped JSON sequences like `"\uD800"` even when the outer
  /// UTF-8 byte stream is valid.
  List<String> _decodeHeadLinks(Map<String, dynamic> head) {
    if (!head.containsKey('link')) {
      return const <String>[];
    }
    final rawLinks = head['link'];
    if (rawLinks is! List<dynamic>) {
      _failAt('/head/link', '"head"."link" must be a JSON array of strings.');
    }
    if (rawLinks.isEmpty) {
      return const <String>[];
    }
    final links = <String>[];
    for (var i = 0; i < rawLinks.length; i++) {
      final item = rawLinks[i];
      if (item is! String) {
        _failAt('/head/link/$i', '"head"."link" element must be a string.');
      }
      if (findUnpairedSurrogateOffset(item) >= 0) {
        _failAt(
          '/head/link/$i',
          '"head"."link" string contains an unpaired UTF-16 surrogate.',
          item,
        );
      }
      links.add(item);
    }
    return links;
  }

  /// Validates optional `"head"."version"` (SPARQL 1.2 SRJ §3.1), rejecting
  /// explicit `null` values and lone UTF-16 surrogates.
  String? _decodeHeadVersion(Map<String, dynamic> head) {
    if (!head.containsKey('version')) {
      return null;
    }
    final rawVersion = head['version'];
    if (rawVersion is! String) {
      _failAt('/head/version', '"head"."version" must be a string.');
    }
    if (findUnpairedSurrogateOffset(rawVersion) >= 0) {
      _failAt(
        '/head/version',
        '"head"."version" contains an unpaired UTF-16 surrogate.',
        rawVersion,
      );
    }
    return rawVersion;
  }

  /// Validates `"head"."vars"` and `"results"."bindings"` (SRJ §3.1–§3.2) and
  /// packs rows into slot-indexed [SparqlSolution] instances.
  ///
  /// Memory and DoS invariants enforced here:
  /// 1. **Shared column index:** `columnIndex` (`LinkedHashMap<String, int>`)
  ///    is built once in `"head"."vars"` order and shared across every row for
  ///    both `O(1)` slot lookup and ordered `keys`/`entries` iteration.
  /// 2. **Sparse-header OOM defense:** An untrusted `.srj` payload can declare
  ///    `10,000` `"vars"` alongside `30,000` empty `{}` rows in ~`170 KB`.
  ///    Empty `{}` rows reuse a single zero-allocation `emptySolution` sentinel
  ///    and charge `1` against [maxSelectCells] (bounding `0`-column
  ///    `"vars": []` floods as well), while non-empty rows charge `columnCount`
  ///    matching the `List<RdfTerm?>.filled(columnCount, null)` allocation.
  /// 3. **Progressive DOM reclamation:** Each `bindingsJson[rowIdx]` entry is
  ///    nulled out immediately as it is consumed so the parsed JSON DOM maps
  ///    and the output [SparqlSolution] rows do not stay live simultaneously.
  /// 4. **Document-scoped blank nodes:** `bnodeScope` interns `"type": "bnode"`
  ///    labels across all rows and nested [TripleTerm]s within this document
  ///    while remaining isolated from every other `.srj` decode call.
  SparqlSelectResults _decodeSelectResults({
    required Map<String, dynamic> headRaw,
    required Object? resultsRaw,
    required List<String> links,
    required String? version,
  }) {
    if (!headRaw.containsKey('vars')) {
      _failAt('/head', 'SELECT results require "head"."vars".');
    }
    final varsRaw = headRaw['vars'];
    if (varsRaw is! List<dynamic>) {
      _failAt('/head/vars', '"head"."vars" must be a JSON array of strings.');
    }

    final variables = <String>[];
    final columnIndex = <String, int>{};
    for (var i = 0; i < varsRaw.length; i++) {
      final rawVar = varsRaw[i];
      if (rawVar is! String || rawVar.isEmpty) {
        _failAt(
          '/head/vars/$i',
          'Variable name in "head"."vars" must be a non-empty string.',
        );
      }
      // '?' (0x3F) and '$' (0x24) SPARQL query sigils are omitted in SRJ §3.1.
      final firstCu = rawVar.codeUnitAt(0);
      if (firstCu == 0x3F || firstCu == 0x24) {
        _failAt(
          '/head/vars/$i',
          'Variable name in "head"."vars" must not start with "?" or "\$".',
          rawVar,
        );
      }
      if (findUnpairedSurrogateOffset(rawVar) >= 0) {
        _failAt(
          '/head/vars/$i',
          'Variable name in "head"."vars" contains an unpaired UTF-16 surrogate.',
          rawVar,
        );
      }
      if (columnIndex.containsKey(rawVar)) {
        _failAt(
          '/head/vars/$i',
          'Duplicate variable name in "head"."vars".',
          rawVar,
        );
      }
      columnIndex[rawVar] = variables.length;
      variables.add(rawVar);
    }

    if (resultsRaw is! Map<String, dynamic>) {
      _failAt('/results', '"results" must be a JSON object.');
    }
    if (!resultsRaw.containsKey('bindings')) {
      _failAt('/results', '"results" must contain a "bindings" array.');
    }
    final bindingsJson = resultsRaw['bindings'];
    if (bindingsJson is! List<dynamic>) {
      _failAt(
        '/results/bindings',
        '"results"."bindings" must be a JSON array.',
      );
    }

    final columnCount = variables.length;
    final emptySolution = createSlotIndexedSolution(
      columnIndex,
      const <RdfTerm?>[],
      0,
    );
    final bnodeScope = <String, BlankNode>{};
    final solutions = <SparqlSolution>[];
    var allocatedCells = 0;
    var maxTermProfile = RdfVersionProfile.rdf11;

    for (var rowIdx = 0; rowIdx < bindingsJson.length; rowIdx++) {
      final rawRow = bindingsJson[rowIdx];
      // Drop reference to the parsed JSON row map so GC can reclaim DOM nodes
      // incrementally during large multi-megabyte SELECT decodes.
      bindingsJson[rowIdx] = null;

      if (rawRow is! Map<String, dynamic>) {
        _failAt(
          '/results/bindings/$rowIdx',
          'Each binding row in "results"."bindings" must be a JSON object.',
        );
      }

      final rowCharge = rawRow.isEmpty ? 1 : columnCount;
      allocatedCells += rowCharge;
      if (allocatedCells > maxSelectCells) {
        _failAt(
          '/results/bindings/$rowIdx',
          'Decoded SELECT cells ($allocatedCells) exceed maxSelectCells ($maxSelectCells).',
        );
      }

      if (rawRow.isEmpty) {
        solutions.add(emptySolution);
        continue;
      }

      List<RdfTerm?>? slots;
      var boundCount = 0;
      for (final entry in rawRow.entries) {
        final varName = entry.key;
        final slot = columnIndex[varName];
        if (slot == null) {
          _failAt(
            '/results/bindings/$rowIdx/${_escapePointerToken(varName)}',
            'Binding variable is not declared in "head"."vars" (SRJ §3.2.1).',
            varName,
          );
        }
        final term = _decodeBindingTerm(
          entry.value,
          bnodeScope: bnodeScope,
          rowIdx: rowIdx,
          varName: varName,
        );
        if (maxTermProfile != RdfVersionProfile.rdf12) {
          if (term is TripleTerm) {
            maxTermProfile = RdfVersionProfile.rdf12;
          } else if (term is Literal && term.baseDirection != null) {
            maxTermProfile = RdfVersionProfile.rdf12Basic;
          }
        }
        final rowSlots = slots ??= List<RdfTerm?>.filled(columnCount, null);
        rowSlots[slot] = term;
        boundCount++;
      }
      solutions.add(
        createSlotIndexedSolution(
          columnIndex,
          slots ?? const <RdfTerm?>[],
          boundCount,
        ),
      );
    }

    return createSlotIndexedSelectResults(
      variables: variables,
      bindings: solutions,
      links: links,
      version: version,
      precomputedTermProfile: maxTermProfile,
    );
  }

  /// Decodes a single binding value at `/results/bindings/[rowIdx]/[varName]`,
  /// unwrapping nested RDF 1.2 `"type": "triple"` terms iteratively.
  ///
  /// Why iterative unwrapping only needs to descend along `"object"`:
  /// Under W3C RDF 1.2 Concepts §3.1 & §3.6 (and SRJ §3.2.2), a quoted triple's
  /// `"subject"` must be an [RdfSubject] (`"uri"` or `"bnode"`) and its
  /// `"predicate"` must be an [IriTerm] (`"uri"`). Neither position can legally
  /// hold another `"triple"` term—only `"object"` can nest recursively. Walking
  /// down `"object"` while pushing `(subject, predicate)` onto flat lists and
  /// folding [TripleTerm]s bottom-up keeps Dart call-stack depth `O(1)` up to
  /// [maxTripleTermDepth] and avoids list allocations altogether on non-triple
  /// bindings.
  RdfTerm _decodeBindingTerm(
    Object? rawTerm, {
    required Map<String, BlankNode> bnodeScope,
    required int rowIdx,
    required String varName,
  }) {
    if (rawTerm is! Map<String, dynamic>) {
      _failAt(
        _bindingBasePointer(rowIdx, varName),
        'Binding value must be a JSON object.',
      );
    }
    final rawType = rawTerm['type'];
    if (rawType != 'triple') {
      return _decodeNonTripleTerm(
        rawTerm,
        bnodeScope: bnodeScope,
        rowIdx: rowIdx,
        varName: varName,
        objectDepth: 0,
        terminalSegment: null,
      );
    }

    final subjects = <RdfSubject>[];
    final predicates = <IriTerm>[];
    Object? current = rawTerm;
    var depth = 0;

    while (true) {
      depth++;
      if (depth > maxTripleTermDepth) {
        _failAt(
          _triplePathPointer(rowIdx, varName, depth - 1, null),
          'Triple term nesting depth exceeds maxTripleTermDepth ($maxTripleTermDepth).',
        );
      }

      if (current is! Map<String, dynamic>) {
        _failAt(
          _triplePathPointer(rowIdx, varName, depth - 1, null),
          'Term object must be a JSON object.',
        );
      }

      // Loop entry guarantees `current['type'] == 'triple'`; once `'value'` is
      // also verified present, `current.length > 2` detects any forbidden extra
      // key (such as `"xml:lang"`, `"its:dir"`, or `"datatype"`) in O(1).
      if (!current.containsKey('value')) {
        _failAt(
          _triplePathPointer(rowIdx, varName, depth - 1, null),
          'Triple term object must contain "value".',
        );
      }
      if (current.length > 2) {
        final extraKey = _findUnexpectedKey(current, const <String>{
          'type',
          'value',
        });
        _failAt(
          _triplePathPointer(rowIdx, varName, depth - 1, extraKey),
          'Unexpected member on "triple" term object.',
          extraKey,
        );
      }

      final tripleVal = current['value'];
      if (tripleVal is! Map<String, dynamic>) {
        _failAt(
          _triplePathPointer(rowIdx, varName, depth - 1, 'value'),
          'Triple term "value" must be a JSON object.',
        );
      }

      if (!tripleVal.containsKey('subject')) {
        _failAt(
          _triplePathPointer(rowIdx, varName, depth - 1, 'value'),
          'Triple term "value" must contain "subject".',
        );
      }
      if (!tripleVal.containsKey('predicate')) {
        _failAt(
          _triplePathPointer(rowIdx, varName, depth - 1, 'value'),
          'Triple term "value" must contain "predicate".',
        );
      }
      if (!tripleVal.containsKey('object')) {
        _failAt(
          _triplePathPointer(rowIdx, varName, depth - 1, 'value'),
          'Triple term "value" must contain "object".',
        );
      }
      // All 3 required keys are present, so `length > 3` catches any extra key.
      if (tripleVal.length > 3) {
        final extraKey = _findUnexpectedKey(tripleVal, const <String>{
          'subject',
          'predicate',
          'object',
        });
        _failAt(
          '${_triplePathPointer(rowIdx, varName, depth - 1, 'value')}/${_escapePointerToken(extraKey)}',
          'Unexpected member in triple term "value".',
          extraKey,
        );
      }

      // Reject nested `"triple"` in subject/predicate slots up front so we
      // report `/value/subject` or `/value/predicate` rather than `/type`.
      final subjRaw = tripleVal['subject'];
      if (subjRaw is Map<String, dynamic> && subjRaw['type'] == 'triple') {
        _failAt(
          '${_triplePathPointer(rowIdx, varName, depth - 1, 'value')}/subject',
          'Triple term "subject" must be an IRI ("uri") or blank node ("bnode"), not "triple".',
        );
      }
      final subjTerm = _decodeNonTripleTerm(
        subjRaw,
        bnodeScope: bnodeScope,
        rowIdx: rowIdx,
        varName: varName,
        objectDepth: depth - 1,
        terminalSegment: 'subject',
      );
      if (subjTerm is! RdfSubject) {
        _failAt(
          '${_triplePathPointer(rowIdx, varName, depth - 1, 'value')}/subject',
          'Triple term "subject" must be an IRI ("uri") or blank node ("bnode").',
        );
      }

      final predRaw = tripleVal['predicate'];
      if (predRaw is Map<String, dynamic> && predRaw['type'] == 'triple') {
        _failAt(
          '${_triplePathPointer(rowIdx, varName, depth - 1, 'value')}/predicate',
          'Triple term "predicate" must be an IRI ("uri"), not "triple".',
        );
      }
      final predTerm = _decodeNonTripleTerm(
        predRaw,
        bnodeScope: bnodeScope,
        rowIdx: rowIdx,
        varName: varName,
        objectDepth: depth - 1,
        terminalSegment: 'predicate',
      );
      if (predTerm is! IriTerm) {
        _failAt(
          '${_triplePathPointer(rowIdx, varName, depth - 1, 'value')}/predicate',
          'Triple term "predicate" must be an IRI ("uri").',
        );
      }

      subjects.add(subjTerm);
      predicates.add(predTerm);

      final objRaw = tripleVal['object'];
      if (objRaw is Map<String, dynamic> && objRaw['type'] == 'triple') {
        current = objRaw;
        continue;
      }

      // Reached the non-triple leaf object: decode it and fold TripleTerms
      // from innermost to outermost.
      var acc = _decodeNonTripleTerm(
        objRaw,
        bnodeScope: bnodeScope,
        rowIdx: rowIdx,
        varName: varName,
        objectDepth: depth,
        terminalSegment: null,
      );
      for (var i = subjects.length - 1; i >= 0; i--) {
        acc = TripleTerm(Triple(subjects[i], predicates[i], acc));
      }
      return acc;
    }
  }

  /// Decodes a leaf RDF term (`"uri"`, `"bnode"`, or `"literal"`) per W3C SRJ
  /// §3.2.2.
  ///
  /// Location coordinates ([rowIdx], [varName], [objectDepth], and
  /// [terminalSegment]) are passed as scalars so RFC 6901 JSON Pointer strings
  /// are formatted via `termPointer` **only when validation fails**, avoiding
  /// per-term pointer string allocations on valid documents:
  /// * When [terminalSegment] is `null`, the term is at
  ///   `/results/bindings/<rowIdx>/<varName>` followed by [objectDepth]
  ///   `"/value/object"` hops.
  /// * When [terminalSegment] is `'subject'` or `'predicate'`, the term sits
  ///   at `.../value/<terminalSegment>` inside the triple at [objectDepth].
  RdfTerm _decodeNonTripleTerm(
    Object? rawTerm, {
    required Map<String, BlankNode> bnodeScope,
    required int rowIdx,
    required String varName,
    required int objectDepth,
    required String? terminalSegment,
  }) {
    String termPointer([String? subKey]) {
      final base = terminalSegment == null
          ? _triplePathPointer(rowIdx, varName, objectDepth, null)
          : '${_triplePathPointer(rowIdx, varName, objectDepth, 'value')}/$terminalSegment';
      return subKey == null ? base : '$base/${_escapePointerToken(subKey)}';
    }

    if (rawTerm is! Map<String, dynamic>) {
      _failAt(termPointer(), 'Term value must be a JSON object.');
    }
    if (!rawTerm.containsKey('type')) {
      _failAt(termPointer(), 'Term object must contain "type".');
    }
    final type = rawTerm['type'];
    if (type is! String) {
      _failAt(termPointer('type'), 'Term "type" must be a string.');
    }
    if (!rawTerm.containsKey('value')) {
      _failAt(termPointer(), 'Term object must contain "value".');
    }

    switch (type) {
      case 'uri':
        // Both 'type' and 'value' are present; any 3rd key is illegal on 'uri'.
        if (rawTerm.length > 2) {
          final extraKey = _findUnexpectedKey(rawTerm, const <String>{
            'type',
            'value',
          });
          _failAt(
            termPointer(extraKey),
            'Unexpected member on "uri" term object.',
            extraKey,
          );
        }
        final value = rawTerm['value'];
        if (value is! String) {
          _failAt(termPointer('value'), '"uri" term "value" must be a string.');
        }
        final iri = Iri.tryParse(value);
        if (iri == null) {
          _failAt(termPointer('value'), 'Invalid IRI in "uri" term.', value);
        }
        return IriTerm(iri);

      case 'bnode':
        // Both 'type' and 'value' are present; any 3rd key is illegal on 'bnode'.
        if (rawTerm.length > 2) {
          final extraKey = _findUnexpectedKey(rawTerm, const <String>{
            'type',
            'value',
          });
          _failAt(
            termPointer(extraKey),
            'Unexpected member on "bnode" term object.',
            extraKey,
          );
        }
        final value = rawTerm['value'];
        if (value is! String || value.isEmpty) {
          _failAt(
            termPointer('value'),
            '"bnode" term "value" must be a non-empty string.',
          );
        }
        if (findUnpairedSurrogateOffset(value) >= 0) {
          _failAt(
            termPointer('value'),
            '"bnode" label contains an unpaired UTF-16 surrogate.',
            value,
          );
        }
        return bnodeScope.putIfAbsent(value, () => BlankNode(value));

      case 'literal':
        for (final key in rawTerm.keys) {
          if (key != 'type' &&
              key != 'value' &&
              key != 'xml:lang' &&
              key != 'its:dir' &&
              key != 'datatype') {
            _failAt(
              termPointer(key),
              'Unexpected member on "literal" term object.',
              key,
            );
          }
        }
        final value = rawTerm['value'];
        if (value is! String) {
          _failAt(
            termPointer('value'),
            '"literal" term "value" must be a string.',
          );
        }
        if (findUnpairedSurrogateOffset(value) >= 0) {
          _failAt(
            termPointer('value'),
            '"literal" lexical form contains an unpaired UTF-16 surrogate.',
            value,
          );
        }

        // Check `containsKey` so explicit null values (`"xml:lang": null`, etc.)
        // fail schema validation rather than masquerading as omitted keys.
        String? rawLang;
        if (rawTerm.containsKey('xml:lang')) {
          final v = rawTerm['xml:lang'];
          if (v is! String) {
            _failAt(
              termPointer('xml:lang'),
              '"xml:lang" on literal must be a string.',
            );
          }
          rawLang = v;
        }

        String? rawDir;
        if (rawTerm.containsKey('its:dir')) {
          final v = rawTerm['its:dir'];
          if (v is! String) {
            _failAt(
              termPointer('its:dir'),
              '"its:dir" on literal must be a string.',
            );
          }
          rawDir = v;
        }

        String? rawDatatype;
        if (rawTerm.containsKey('datatype')) {
          final v = rawTerm['datatype'];
          if (v is! String) {
            _failAt(
              termPointer('datatype'),
              '"datatype" on literal must be a string.',
            );
          }
          rawDatatype = v;
        }

        // W3C SRJ §3.2.2 4-case language / base-direction / datatype matrix:
        // Case 1: "its:dir" without "xml:lang" is always invalid.
        if (rawDir != null && rawLang == null) {
          _failAt(
            termPointer('its:dir'),
            '"its:dir" requires "xml:lang" on literal term (SRJ §3.2.2).',
            rawDir,
          );
        }

        if (rawLang != null) {
          final langTag = LanguageTag.tryParse(rawLang);
          if (langTag == null) {
            _failAt(
              termPointer('xml:lang'),
              'Invalid BCP 47 language tag in "xml:lang".',
              rawLang,
            );
          }
          // Case 2: "xml:lang" without "its:dir" -> rdf:langString (datatype
          // must be omitted or explicitly rdf:langString).
          if (rawDir == null) {
            if (rawDatatype != null && rawDatatype != RdfIris.langString) {
              _failAt(
                termPointer('datatype'),
                'Language-tagged literal without "its:dir" must omit "datatype" or use rdf:langString.',
                rawDatatype,
              );
            }
            return Literal.lang(value, langTag);
          }
          // Case 3: "xml:lang" + "its:dir" ("ltr" | "rtl") -> rdf:dirLangString
          // (datatype must be omitted or explicitly rdf:dirLangString).
          final dir = BaseDirection.tryParse(rawDir);
          if (dir == null) {
            _failAt(
              termPointer('its:dir'),
              'Invalid base direction in "its:dir"; expected "ltr" or "rtl".',
              rawDir,
            );
          }
          if (rawDatatype != null && rawDatatype != RdfIris.dirLangString) {
            _failAt(
              termPointer('datatype'),
              'Directional language-tagged literal must omit "datatype" or use rdf:dirLangString.',
              rawDatatype,
            );
          }
          return Literal.lang(value, langTag, dir);
        }

        // Case 4: No "xml:lang" or "its:dir" -> xsd:string when "datatype" is
        // omitted or xsd:string; bare rdf:langString / rdf:dirLangString are
        // forbidden without language metadata.
        if (rawDatatype == null || rawDatatype == XsdIris.string) {
          return Literal.string(value);
        }
        if (rawDatatype == RdfIris.langString ||
            rawDatatype == RdfIris.dirLangString) {
          _failAt(
            termPointer('datatype'),
            'Datatype requires "xml:lang" on literal term.',
            rawDatatype,
          );
        }
        final dtIri = Iri.tryParse(rawDatatype);
        if (dtIri == null) {
          _failAt(
            termPointer('datatype'),
            'Invalid datatype IRI on literal term.',
            rawDatatype,
          );
        }
        return Literal.typed(value, IriTerm(dtIri));

      default:
        _failAt(
          termPointer('type'),
          'Unsupported SPARQL JSON term type.',
          type,
        );
    }
  }
}

/// Encoder converting a [SparqlResultsDocument] ([SparqlSelectResults] or
/// [SparqlAskResult]) into W3C SPARQL 1.2 Query Results JSON (`.srj`) text.
///
/// Writes JSON tokens directly into a [StringBuffer] rather than constructing
/// intermediate `Map`/`List` trees for `dart:convert`'s recursive
/// `JsonEncoder`, avoiding per-row/per-term wrapper allocations and keeping
/// Dart call-stack usage `O(1)` even at high custom [maxTripleTermDepth] bounds.
final class SparqlJsonResultsEncoder
    extends Converter<SparqlResultsDocument, String> {
  /// Maximum nested RDF 1.2 `"type": "triple"` depth (`> 0`).
  final int maxTripleTermDepth;

  /// Creates a [SparqlJsonResultsEncoder] with configurable
  /// [maxTripleTermDepth].
  const SparqlJsonResultsEncoder({
    this.maxTripleTermDepth = SparqlJsonResultsCodec.defaultMaxTripleTermDepth,
  });

  void _checkBounds() {
    _validatePositive(maxTripleTermDepth, 'maxTripleTermDepth');
  }

  @override
  String convert(SparqlResultsDocument input) {
    _checkBounds();
    final buf = StringBuffer();
    switch (input) {
      case SparqlAskResult(:final value, :final links, :final version):
        buf.write('{"head":{');
        _writeHeadMetadata(buf, links: links, version: version, hasVars: false);
        buf
          ..write('},"boolean":')
          ..write(value ? 'true' : 'false')
          ..writeCharCode(0x7D); // '}'
      case SparqlSelectResults(
        :final variables,
        :final bindings,
        :final links,
        :final version,
      ):
        buf.write('{"head":{"vars":[');
        for (var i = 0; i < variables.length; i++) {
          if (i > 0) {
            buf.writeCharCode(0x2C); // ','
          }
          _writeJsonString(buf, variables[i]);
        }
        buf.writeCharCode(0x5D); // ']'
        _writeHeadMetadata(buf, links: links, version: version, hasVars: true);
        buf.write('},"results":{"bindings":[');
        final labeler = _DocumentBlankNodeLabeler();
        for (var r = 0; r < bindings.length; r++) {
          if (r > 0) {
            buf.writeCharCode(0x2C); // ','
          }
          final row = bindings[r];
          if (row.isEmpty) {
            buf.write('{}');
            continue;
          }
          buf.writeCharCode(0x7B); // '{'
          var firstEntry = true;
          for (final entry in row.entries) {
            if (!firstEntry) {
              buf.writeCharCode(0x2C); // ','
            }
            firstEntry = false;
            _writeJsonString(buf, entry.key);
            buf.writeCharCode(0x3A); // ':'
            _writeTermJson(buf, entry.value, labeler);
          }
          buf.writeCharCode(0x7D); // '}'
        }
        buf.write(']}}');
    }
    return buf.toString();
  }

  /// Appends optional `"link"` and `"version"` members inside `"head"`,
  /// omitting empty `"link"` arrays and `null` `"version"` values for compact
  /// SPARQL 1.1/1.2 interoperability.
  void _writeHeadMetadata(
    StringBuffer buf, {
    required List<String> links,
    required String? version,
    required bool hasVars,
  }) {
    var needsComma = hasVars;
    if (links.isNotEmpty) {
      if (needsComma) {
        buf.writeCharCode(0x2C);
      }
      needsComma = true;
      buf.write('"link":[');
      for (var i = 0; i < links.length; i++) {
        if (i > 0) {
          buf.writeCharCode(0x2C);
        }
        _writeJsonString(buf, links[i]);
      }
      buf.writeCharCode(0x5D); // ']'
    }
    if (version != null) {
      if (needsComma) {
        buf.writeCharCode(0x2C);
      }
      buf.write('"version":');
      _writeJsonString(buf, version);
    }
  }

  /// Serializes [term] iteratively, unwrapping nested [TripleTerm.object]
  /// chains up to [maxTripleTermDepth] in `O(1)` call-stack space before
  /// emitting the matching `}}` closing braces.
  void _writeTermJson(
    StringBuffer buf,
    RdfTerm term,
    _DocumentBlankNodeLabeler labeler,
  ) {
    var current = term;
    var depth = 0;
    while (current is TripleTerm) {
      depth++;
      if (depth > maxTripleTermDepth) {
        throw FormatException(
          'TripleTerm nesting depth ($depth) exceeds maxTripleTermDepth ($maxTripleTermDepth).',
        );
      }
      final triple = current.triple;
      buf.write('{"type":"triple","value":{"subject":');
      _writeLeafTermJson(buf, triple.subject, labeler);
      buf.write(',"predicate":');
      _writeIriJson(buf, triple.predicate.value);
      buf.write(',"object":');
      current = triple.object;
    }
    _writeLeafTermJson(buf, current, labeler);
    for (var i = 0; i < depth; i++) {
      buf.write('}}');
    }
  }

  /// Serializes a non-triple leaf term (`IriTerm`, `BlankNode`, or `Literal`).
  ///
  /// Per W3C SRJ §3.2.2, `"datatype"` is omitted on simple `xsd:string`
  /// literals as well as on language-tagged (`rdf:langString`) and directional
  /// (`rdf:dirLangString`) literals, whose datatypes are implied by
  /// `"xml:lang"` and `"its:dir"`.
  void _writeLeafTermJson(
    StringBuffer buf,
    RdfTerm term,
    _DocumentBlankNodeLabeler labeler,
  ) {
    switch (term) {
      case IriTerm(:final value):
        _writeIriJson(buf, value);
      case BlankNode():
        buf.write('{"type":"bnode","value":');
        _writeJsonString(buf, labeler.labelFor(term));
        buf.writeCharCode(0x7D);
      case Literal(
        :final lexicalForm,
        :final datatype,
        :final language,
        :final baseDirection,
      ):
        buf.write('{"type":"literal","value":');
        _writeJsonString(buf, lexicalForm);
        if (language != null) {
          buf.write(',"xml:lang":');
          _writeJsonString(buf, language.toLowerCase());
          if (baseDirection != null) {
            buf.write(',"its:dir":');
            _writeJsonString(buf, baseDirection.value);
          }
        } else if (datatype.value != XsdIris.string) {
          buf.write(',"datatype":');
          _writeJsonString(buf, datatype.value);
        }
        buf.writeCharCode(0x7D);
      case TripleTerm():
        throw StateError('Unreachable TripleTerm in _writeLeafTermJson.');
    }
  }

  void _writeIriJson(StringBuffer buf, String iriValue) {
    buf.write('{"type":"uri","value":');
    _writeJsonString(buf, iriValue);
    buf.writeCharCode(0x7D);
  }
}

/// Assigns stable, collision-free `"bnode"` labels across all rows and nested
/// [TripleTerm]s within a single encoded `.srj` document.
///
/// Uses [Map.identity] to map each [BlankNode] object reference to one label
/// while tracking all issued labels in [_claimed] so:
/// 1. Unclaimed, non-empty, surrogate-free [BlankNode.debugLabel] hints
///    (including non-Turtle `.srj` labels such as `"bc_0_b0_blank-node"`) are
///    preserved across decode -> encode round-trips; and
/// 2. Distinct [BlankNode] instances never collide even if an unlabeled node
///    mints `"b0"` before `BlankNode('b0')` is visited, or if two distinct
///    nodes share the same [BlankNode.debugLabel].
final class _DocumentBlankNodeLabeler {
  final Map<BlankNode, String> _assigned = Map<BlankNode, String>.identity();
  final Set<String> _claimed = <String>{};
  int _nextCounter = 0;

  String labelFor(BlankNode node) {
    final existing = _assigned[node];
    if (existing != null) {
      return existing;
    }
    final debug = node.debugLabel;
    if (debug != null &&
        debug.isNotEmpty &&
        findUnpairedSurrogateOffset(debug) < 0 &&
        _claimed.add(debug)) {
      _assigned[node] = debug;
      return debug;
    }
    while (true) {
      final candidate = 'b${_nextCounter++}';
      if (_claimed.add(candidate)) {
        _assigned[node] = candidate;
        return candidate;
      }
    }
  }
}

/// Writes [value] as an RFC 8259 §7 double-quoted JSON string.
///
/// All callers ([SparqlResultsDocument], [IriTerm], [Literal], and
/// [_DocumentBlankNodeLabeler]) pre-validate that [value] contains only valid
/// Unicode scalar values without unpaired UTF-16 surrogates, so code units
/// `>= 0x20` (other than `"` and `\`) can be written verbatim.
void _writeJsonString(StringBuffer buf, String value) {
  buf.writeCharCode(0x22); // '"'
  final len = value.length;
  for (var i = 0; i < len; i++) {
    final cu = value.codeUnitAt(i);
    switch (cu) {
      case 0x08:
        buf.write(r'\b');
      case 0x09:
        buf.write(r'\t');
      case 0x0A:
        buf.write(r'\n');
      case 0x0C:
        buf.write(r'\f');
      case 0x0D:
        buf.write(r'\r');
      case 0x22:
        buf.write(r'\"');
      case 0x5C:
        buf.write(r'\\');
      default:
        if (cu < 0x20) {
          final hex = cu.toRadixString(16).padLeft(4, '0');
          buf.write('\\u$hex');
        } else {
          buf.writeCharCode(cu);
        }
    }
  }
  buf.writeCharCode(0x22); // '"'
}

/// Pre-scans raw UTF-8 [bytes] in a single quote-aware pass to enforce
/// [maxJsonDepth] (`1`-based at the root `{`/`[`) **before** invoking
/// `dart:convert`'s recursive `json.decoder`, preventing untrusted payloads
/// (e.g., `200,000` nested `[` brackets) from triggering an uncatchable
/// `StackOverflowError`.
///
/// Two subtle invariants:
/// * **UTF-8 multi-byte safety:** Under RFC 3629, every lead and continuation
///   byte of a multi-byte UTF-8 character has its high bit set (`>= 0x80`), so
///   raw byte scanning never false-matches ASCII `"`, `\`, `{`, `}`, `[`, or
///   `]` (`< 0x80`) without needing to decode UTF-8 first.
/// * **Zero-clamping on unmatched closers:** Unmatched `}`/`]` tokens clamp
///   `depth` at `0` rather than going negative; otherwise a malformed prefix
///   like `']' * 2000` would offset `depth` to `-2000` and let a subsequent
///   deeply nested array bypass [maxJsonDepth] into `json.decoder` before the
///   syntax error is reported.
void _scanJsonDepthUtf8(Uint8List bytes, int maxJsonDepth) {
  var depth = 0;
  var inString = false;
  var escaped = false;
  final len = bytes.length;
  for (var i = 0; i < len; i++) {
    final b = bytes[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (b == 0x5C) {
        escaped = true;
      } else if (b == 0x22) {
        inString = false;
      }
      continue;
    }
    if (b == 0x22) {
      inString = true;
    } else if (b == 0x7B || b == 0x5B) {
      depth++;
      if (depth > maxJsonDepth) {
        throw FormatException(
          'SPARQL JSON results container nesting depth exceeds maxJsonDepth ($maxJsonDepth).',
          null,
          i,
        );
      }
    } else if (b == 0x7D || b == 0x5D) {
      if (depth > 0) {
        depth--;
      }
    }
  }
}

/// UTF-16 [String] counterpart to [_scanJsonDepthUtf8] for
/// [SparqlJsonResultsDecoder.convert], enforcing identical quote-escape and
/// zero-clamping invariants prior to `json.decode`.
void _scanJsonDepthString(String input, int maxJsonDepth) {
  var depth = 0;
  var inString = false;
  var escaped = false;
  final len = input.length;
  for (var i = 0; i < len; i++) {
    final cu = input.codeUnitAt(i);
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (cu == 0x5C) {
        escaped = true;
      } else if (cu == 0x22) {
        inString = false;
      }
      continue;
    }
    if (cu == 0x22) {
      inString = true;
    } else if (cu == 0x7B || cu == 0x5B) {
      depth++;
      if (depth > maxJsonDepth) {
        throw FormatException(
          'SPARQL JSON results container nesting depth exceeds maxJsonDepth ($maxJsonDepth).',
          null,
          i,
        );
      }
    } else if (cu == 0x7D || cu == 0x5D) {
      if (depth > 0) {
        depth--;
      }
    }
  }
}

void _validatePositive(int value, String name) {
  if (value <= 0) {
    throw RangeError.value(value, name, 'Must be greater than 0.');
  }
}

/// Escapes a single JSON object key for an RFC 6901 §3 JSON Pointer reference
/// token (`~` -> `~0` MUST precede `/` -> `~1` so `'/'` is not turned into
/// `'~01'`).
String _escapePointerToken(String token) {
  if (!token.contains('~') && !token.contains('/')) {
    return token;
  }
  return token.replaceAll('~', '~0').replaceAll('/', '~1');
}

String _bindingBasePointer(int rowIdx, String varName) =>
    '/results/bindings/$rowIdx/${_escapePointerToken(varName)}';

/// Formats an error-path RFC 6901 JSON Pointer inside nested `"triple"` terms:
/// `/results/bindings/<rowIdx>/<varName>(/value/object)^objectDepth[/<trailingSegment>]`.
String _triplePathPointer(
  int rowIdx,
  String varName,
  int objectDepth,
  String? trailingSegment,
) {
  final buf = StringBuffer(_bindingBasePointer(rowIdx, varName));
  for (var i = 0; i < objectDepth; i++) {
    buf.write('/value/object');
  }
  if (trailingSegment != null) {
    buf
      ..writeCharCode(0x2F) // '/'
      ..write(_escapePointerToken(trailingSegment));
  }
  return buf.toString();
}

/// Returns the first key in [map] not present in [allowed] (used on error paths
/// after verifying `map.length > allowed.length`).
String _findUnexpectedKey(Map<String, dynamic> map, Set<String> allowed) {
  for (final key in map.keys) {
    if (!allowed.contains(key)) {
      return key;
    }
  }
  return '';
}

/// Throws a [FormatException] reporting RFC 6901 [pointer] and [reason], passing
/// untrusted keys and excerpts through [formatDiagnosticExcerpt] so embedded
/// `//user:pass@` credentials, control characters, and Unicode `Bidi_Control`
/// characters cannot leak into logs.
Never _failAt(String pointer, String reason, [String? rawDetail]) {
  final safePointer = formatDiagnosticExcerpt(pointer, maxCodeUnits: 256);
  final safeReason = formatDiagnosticExcerpt(reason, maxCodeUnits: 256);
  if (rawDetail == null || rawDetail.isEmpty) {
    throw FormatException(
      'Invalid SPARQL JSON results at $safePointer: $safeReason',
    );
  }
  final safeDetail = formatDiagnosticExcerpt(rawDetail);
  throw FormatException(
    'Invalid SPARQL JSON results at $safePointer: $safeReason ("$safeDetail")',
  );
}
