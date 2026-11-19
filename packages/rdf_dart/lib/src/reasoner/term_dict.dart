// Dual syntactic (`termId`) and semantic (`valueClassId`) term dictionary.
//
// ## Why Two ID Spaces?
//
// W3C RDF reasoning needs two distinct notions of term identity depending on
// the operation:
// 1. **Syntactic `termId` (`0 .. termCount - 1`):** Distinguishes `"1"^^xsd:int`
//    from `"01"^^xsd:integer` so `RdfReasoner.materialize` can export legal RDF
//    triples preserving the caller's exact `Literal` lexical forms and
//    `BlankNode` object references.
// 2. **Canonical `valueClassId` (`0 .. valueClassCount - 1`):** Merges all
//    well-typed literals whose recognized `RdfDatatype` decodes to an equal
//    semantic value key (`"1"^^xsd:integer`, `"01"^^xsd:integer`,
//    `"1.0"^^xsd:decimal`, or `"chat"@fr` and `"chat"@FR`), and transitively
//    merges quoted `TripleTerm`s whose `(sVal, pVal, oVal)` components match.
//
// Storing per-ID metadata in parallel growable lists (`_terms`,
// `_termToValueClass`, `_valTtSubjects`, ...) keeps `FactStore` and
// `homomorphism.dart` purely integer-indexed with zero per-term wrapper
// allocations.

import '../hash30.dart';
import '../model.dart';
import 'datatype_descriptor.dart';

/// Structural 3-int map key `(s, p, o)` hashed via 30-bit [mix30] for
/// deduplicating quoted [TripleTerm]s in both `termId` and `valueClassId` maps.
final class _IntTripleKey {
  final int s;
  final int p;
  final int o;

  const _IntTripleKey(this.s, this.p, this.o);

  @override
  bool operator ==(Object other) =>
      other is _IntTripleKey && s == other.s && p == other.p && o == other.o;

  @override
  int get hashCode => mix30(s, mix30(p, o));
}

/// Worklist frame used by [TermDict.internTerm] while descending nested
/// [TripleTerm] object chains in `O(1)` Dart call-stack space.
final class _TermInternFrame {
  final TripleTerm tripleTerm;
  final int sTermId;
  final int pTermId;

  const _TermInternFrame(this.tripleTerm, this.sTermId, this.pTermId);
}

/// Dual syntactic `termId` (`0 .. termCount - 1`) and canonical semantic
/// `valueClassId` (`0 .. valueClassCount - 1`) dictionary for RDF reasoning.
///
/// Interns arbitrarily deep nested [TripleTerm]s iteratively on an explicit
/// heap worklist (`O(1)` Dart call-stack frames), unifies well-typed literals
/// and [TripleTerm]s that denote equal values under recognized [RdfDatatype]s,
/// and allocates non-exportable existential witness IDs without minting
/// [BlankNode] instances.
final class TermDict {
  final Map<String, RdfDatatype> _recognizedByIri;

  // --- Syntactic termId tables (0 .. termCount - 1) ---
  final Map<RdfTerm, int> _leafToTermId = <RdfTerm, int>{};
  final Map<_IntTripleKey, int> _tripleTermToTermId = <_IntTripleKey, int>{};
  final List<RdfTerm?> _terms = <RdfTerm?>[];
  final List<RdfTerm> _diagnosticTerms = <RdfTerm>[];
  final List<bool> _isExportableTerm = <bool>[];
  final List<int> _ttSubjectTermIds = <int>[];
  final List<int> _ttPredicateTermIds = <int>[];
  final List<int> _ttObjectTermIds = <int>[];
  final List<int> _termToValueClass = <int>[];
  final List<RdfDatatype?> _termDeclaredDatatype = <RdfDatatype?>[];
  final List<bool> _termIsIllTyped = <bool>[];

  // --- Semantic valueClassId tables (0 .. valueClassCount - 1) ---
  final Map<Object, int> _valueKeyToValueClassId = <Object, int>{};
  final Map<_IntTripleKey, int> _valueTripleToValueClassId =
      <_IntTripleKey, int>{};
  final List<RdfTerm> _valDiagnosticTerms = <RdfTerm>[];
  final List<Object?> _valValueKeys = <Object?>[];
  final List<Literal?> _valRepresentativeLiterals = <Literal?>[];
  final List<RdfDatatype?> _valDeclaredDatatypes = <RdfDatatype?>[];
  final List<bool> _valIsIllTyped = <bool>[];
  final List<int> _valTtSubjects = <int>[];
  final List<int> _valTtPredicates = <int>[];
  final List<int> _valTtObjects = <int>[];
  final List<List<int>> _valMemberTermIds = <List<int>>[];

  int _premiseValueClassCount = 0;

  /// Creates a [TermDict] parameterized by [recognizedByIri] (`iri ->
  /// RdfDatatype`).
  TermDict(this._recognizedByIri);

  /// Number of interned syntactic `termId`s.
  int get termCount => _terms.length;

  /// Number of interned canonical `valueClassId`s.
  int get valueClassCount => _valDiagnosticTerms.length;

  /// Recorded [valueClassCount] snapshot after premise saturation completes.
  int get premiseValueClassCount => _premiseValueClassCount;

  /// Records the current [valueClassCount] as [premiseValueClassCount].
  void freezePremiseValueClasses() {
    _premiseValueClassCount = valueClassCount;
  }

  /// Returns the canonical `valueClassId` corresponding to syntactic [termId].
  int valueClassOfTerm(int termId) => _termToValueClass[termId];

  /// Returns all syntactic `termId`s mapped to [valueClassId].
  List<int> memberTermIdsOfValueClass(int valueClassId) =>
      _valMemberTermIds[valueClassId];

  /// Returns `true` when [termId] represents a real RDF term (not a synthetic
  /// existential witness).
  bool isExportableTerm(int termId) => _isExportableTerm[termId];

  /// Returns `true` when syntactic [termId] is an ill-typed literal under a
  /// recognized datatype.
  bool isIllTypedTerm(int termId) => _termIsIllTyped[termId];

  /// Returns the recognized declared [RdfDatatype] of syntactic literal
  /// [termId], or `null` if not a recognized literal.
  RdfDatatype? declaredDatatypeOfTerm(int termId) =>
      _termDeclaredDatatype[termId];

  /// Returns `true` when [valueClassId] represents an ill-typed literal under a
  /// recognized datatype.
  bool isIllTypedValueClass(int valueClassId) => _valIsIllTyped[valueClassId];

  /// Returns the decoded semantic value key for a well-typed recognized literal
  /// [valueClassId], or `null` if [valueClassId] is not a well-typed recognized
  /// literal.
  Object? valueKeyOfValueClass(int valueClassId) => _valValueKeys[valueClassId];

  /// Returns the first interned [Literal] for a recognized literal
  /// [valueClassId], or `null` if not a recognized literal.
  Literal? representativeLiteralOfValueClass(int valueClassId) =>
      _valRepresentativeLiterals[valueClassId];

  /// Returns the declared [RdfDatatype] of the representative literal for
  /// [valueClassId], or `null` if not a recognized literal.
  RdfDatatype? declaredDatatypeOfValueClass(int valueClassId) =>
      _valDeclaredDatatypes[valueClassId];

  /// Returns a diagnostic [RdfTerm] for [valueClassId] (mapping synthetic
  /// existential witnesses to their witnessed class [IriTerm]).
  RdfTerm diagnosticTermOfValueClass(int valueClassId) =>
      _valDiagnosticTerms[valueClassId];

  /// Returns a diagnostic [RdfTerm] for syntactic [termId].
  RdfTerm diagnosticTermOfTerm(int termId) => _diagnosticTerms[termId];

  /// Returns `true` when [termId] is a quoted [TripleTerm].
  bool isTripleTermId(int termId) => _ttSubjectTermIds[termId] >= 0;

  /// Returns `true` when [valueClassId] is a quoted [TripleTerm] equivalence
  /// class.
  bool isTripleTermValueClass(int valueClassId) =>
      _valTtSubjects[valueClassId] >= 0;

  /// Subject `valueClassId` of quoted [TripleTerm] [valueClassId] (`-1` if not
  /// a [TripleTerm]).
  int tripleTermSubjectVal(int valueClassId) => _valTtSubjects[valueClassId];

  /// Predicate `valueClassId` of quoted [TripleTerm] [valueClassId] (`-1` if
  /// not a [TripleTerm]).
  int tripleTermPredicateVal(int valueClassId) =>
      _valTtPredicates[valueClassId];

  /// Object `valueClassId` of quoted [TripleTerm] [valueClassId] (`-1` if not a
  /// [TripleTerm]).
  int tripleTermObjectVal(int valueClassId) => _valTtObjects[valueClassId];

  /// Returns the canonical `valueClassId` of the quoted [TripleTerm] with
  /// canonical components `(sVal, pVal, oVal)`, or `-1` if absent.
  int lookupTripleTermValueClass(int sVal, int pVal, int oVal) =>
      _valueTripleToValueClassId[_IntTripleKey(sVal, pVal, oVal)] ?? -1;

  /// Allocates a non-exportable existential witness (`rdfD1a` or `rdfs14a`)
  /// mapped diagnostically to [diagnosticClassIri] without allocating a
  /// [BlankNode], returning `(termId, valueClassId)`.
  (int, int) allocateWitness(IriTerm diagnosticClassIri) {
    final valId = _allocateValueClass(
      diagnosticTerm: diagnosticClassIri,
      valueKey: null,
      representativeLiteral: null,
      declaredDatatype: null,
      isIllTyped: false,
      ttS: -1,
      ttP: -1,
      ttO: -1,
    );
    final termId = _terms.length;
    _terms.add(null);
    _diagnosticTerms.add(diagnosticClassIri);
    _isExportableTerm.add(false);
    _ttSubjectTermIds.add(-1);
    _ttPredicateTermIds.add(-1);
    _ttObjectTermIds.add(-1);
    _termToValueClass.add(valId);
    _termDeclaredDatatype.add(null);
    _termIsIllTyped.add(false);
    _valMemberTermIds[valId].add(termId);
    return (termId, valId);
  }

  /// Interns [term] iteratively in `O(1)` Dart call-stack space, returning its
  /// syntactic `termId`.
  ///
  /// Because W3C RDF 1.2 [TripleTerm]s only nest in `.object` position,
  /// descending along `current.triple.object` pushes `(tripleTerm, sId, pId)`
  /// frames onto a flat heap list and then folds them bottom-up from the
  /// innermost leaf back to the outer [term].
  int internTerm(RdfTerm term) {
    if (term is! TripleTerm) {
      return _internLeaf(term);
    }

    final stack = <_TermInternFrame>[];
    RdfTerm current = term;
    while (current is TripleTerm) {
      final triple = current.triple;
      // `triple.subject` is `IriTerm | BlankNode` and `triple.predicate` is
      // `IriTerm`, so both are guaranteed non-`TripleTerm` leaves.
      final sId = _internLeaf(triple.subject);
      final pId = _internLeaf(triple.predicate);
      stack.add(_TermInternFrame(current, sId, pId));
      current = triple.object;
    }

    var childTermId = _internLeaf(current);
    for (var i = stack.length - 1; i >= 0; i--) {
      final frame = stack[i];
      childTermId = _internTripleTermIds(
        frame.sTermId,
        frame.pTermId,
        childTermId,
        frame.tripleTerm,
      );
    }
    return childTermId;
  }

  /// Interns [term] and returns its canonical `valueClassId`.
  int internValueClass(RdfTerm term) => _termToValueClass[internTerm(term)];

  /// Returns the exportable [RdfTerm] for [termId], or `null` if [termId] is a
  /// non-exportable witness.
  RdfTerm? exportTerm(int termId) =>
      _isExportableTerm[termId] ? _terms[termId] : null;

  /// Reconstructs a [TripleTerm] from structural `(_ttSubjectTermIds,
  /// _ttPredicateTermIds, _ttObjectTermIds)` components iteratively in `O(1)`
  /// call-stack space, returning `null` if [rootTermId] is non-exportable or
  /// not a [TripleTerm].
  TripleTerm? reconstructTripleTermIterative(int rootTermId) {
    if (!_isExportableTerm[rootTermId] || _ttSubjectTermIds[rootTermId] < 0) {
      return null;
    }
    // Walk down the `.object` spine to the non-`TripleTerm` leaf, then rebuild
    // `TripleTerm` instances bottom-up.
    final chainIds = <int>[];
    var cur = rootTermId;
    while (_ttSubjectTermIds[cur] >= 0) {
      chainIds.add(cur);
      cur = _ttObjectTermIds[cur];
    }
    RdfTerm objTerm = _terms[cur]!;
    late TripleTerm built;
    for (var i = chainIds.length - 1; i >= 0; i--) {
      final id = chainIds[i];
      final sTerm = _terms[_ttSubjectTermIds[id]]! as RdfSubject;
      final pTerm = _terms[_ttPredicateTermIds[id]]! as IriTerm;
      built = TripleTerm(Triple(sTerm, pTerm, objTerm));
      _terms[id] = built;
      objTerm = built;
    }
    return built;
  }

  /// Exports `(sTermId, pTermId, oTermId)` as a legal W3C RDF 1.2 [Triple], or
  /// returns `null` if any term is non-exportable or generalized (`Literal` /
  /// [TripleTerm] subject or [BlankNode] predicate).
  Triple? tryExportLegalTriple(int sTermId, int pTermId, int oTermId) {
    if (!_isExportableTerm[sTermId] ||
        !_isExportableTerm[pTermId] ||
        !_isExportableTerm[oTermId]) {
      return null;
    }
    final sTerm = _terms[sTermId];
    if (sTerm is! RdfSubject) {
      return null;
    }
    final pTerm = _terms[pTermId];
    if (pTerm is! IriTerm) {
      return null;
    }
    return Triple(sTerm, pTerm, _terms[oTermId]!);
  }

  /// Interns a non-[TripleTerm] leaf (`IriTerm`, `BlankNode`, or `Literal`) into
  /// both the syntactic `termId` table and the semantic `valueClassId` table.
  ///
  /// Literal value-class assignment follows three cases:
  /// 1. **Recognized & well-typed:** Decodes a canonical `valueKey` (`vk`) via
  ///    [RdfDatatypeInternal.tryDecodeValueKey] and unifies all literals sharing
  ///    `vk` into a single `valueClassId`.
  /// 2. **Recognized & ill-typed:** Allocates an isolated `isIllTyped: true`
  ///    `valueClassId` (never unified with other ill-typed strings such as
  ///    `"abc"^^xsd:integer` vs `"xyz"^^xsd:integer`).
  /// 3. **Unrecognized datatype:** Treated purely syntactically (each distinct
  ///    `Literal` receives its own `valueClassId`).
  int _internLeaf(RdfTerm leaf) {
    final existing = _leafToTermId[leaf];
    if (existing != null) {
      return existing;
    }

    RdfDatatype? declaredDt;
    var isIllTyped = false;
    int valId;

    if (leaf is Literal) {
      declaredDt = _recognizedByIri[leaf.datatype.value];
      if (declaredDt != null) {
        final vk = declaredDt.tryDecodeValueKey(leaf);
        if (vk == null) {
          isIllTyped = true;
          valId = _allocateValueClass(
            diagnosticTerm: leaf,
            valueKey: null,
            representativeLiteral: leaf,
            declaredDatatype: declaredDt,
            isIllTyped: true,
            ttS: -1,
            ttP: -1,
            ttO: -1,
          );
        } else {
          final existingVal = _valueKeyToValueClassId[vk];
          if (existingVal != null) {
            valId = existingVal;
          } else {
            valId = _allocateValueClass(
              diagnosticTerm: leaf,
              valueKey: vk,
              representativeLiteral: leaf,
              declaredDatatype: declaredDt,
              isIllTyped: false,
              ttS: -1,
              ttP: -1,
              ttO: -1,
            );
            _valueKeyToValueClassId[vk] = valId;
          }
        }
      } else {
        valId = _allocateValueClass(
          diagnosticTerm: leaf,
          valueKey: null,
          representativeLiteral: null,
          declaredDatatype: null,
          isIllTyped: false,
          ttS: -1,
          ttP: -1,
          ttO: -1,
        );
      }
    } else {
      valId = _allocateValueClass(
        diagnosticTerm: leaf,
        valueKey: null,
        representativeLiteral: null,
        declaredDatatype: null,
        isIllTyped: false,
        ttS: -1,
        ttP: -1,
        ttO: -1,
      );
    }

    final termId = _terms.length;
    _leafToTermId[leaf] = termId;
    _terms.add(leaf);
    _diagnosticTerms.add(leaf);
    _isExportableTerm.add(true);
    _ttSubjectTermIds.add(-1);
    _ttPredicateTermIds.add(-1);
    _ttObjectTermIds.add(-1);
    _termToValueClass.add(valId);
    _termDeclaredDatatype.add(declaredDt);
    _termIsIllTyped.add(isIllTyped);
    _valMemberTermIds[valId].add(termId);
    return termId;
  }

  /// Interns a quoted [TripleTerm] whose component syntactic IDs `(sTermId,
  /// pTermId, oTermId)` have already been interned, unifying its semantic
  /// `valueClassId` by `(sVal, pVal, oVal)` so transparent literal equivalence
  /// propagates upward through arbitrarily nested [TripleTerm]s.
  int _internTripleTermIds(
    int sTermId,
    int pTermId,
    int oTermId,
    TripleTerm sourceTerm,
  ) {
    final synKey = _IntTripleKey(sTermId, pTermId, oTermId);
    final existingTermId = _tripleTermToTermId[synKey];
    if (existingTermId != null) {
      return existingTermId;
    }

    final sVal = _termToValueClass[sTermId];
    final pVal = _termToValueClass[pTermId];
    final oVal = _termToValueClass[oTermId];
    final valKey = _IntTripleKey(sVal, pVal, oVal);
    var valId = _valueTripleToValueClassId[valKey];

    if (valId == null) {
      valId = _allocateValueClass(
        diagnosticTerm: sourceTerm,
        valueKey: null,
        representativeLiteral: null,
        declaredDatatype: null,
        isIllTyped: false,
        ttS: sVal,
        ttP: pVal,
        ttO: oVal,
      );
      _valueTripleToValueClassId[valKey] = valId;
    }

    final termId = _terms.length;
    _tripleTermToTermId[synKey] = termId;
    _terms.add(sourceTerm);
    _diagnosticTerms.add(sourceTerm);
    _isExportableTerm.add(true);
    _ttSubjectTermIds.add(sTermId);
    _ttPredicateTermIds.add(pTermId);
    _ttObjectTermIds.add(oTermId);
    _termToValueClass.add(valId);
    _termDeclaredDatatype.add(null);
    _termIsIllTyped.add(false);
    _valMemberTermIds[valId].add(termId);
    return termId;
  }

  /// Appends a new canonical `valueClassId` row across all parallel semantic
  /// metadata columns and returns its index.
  int _allocateValueClass({
    required RdfTerm diagnosticTerm,
    required Object? valueKey,
    required Literal? representativeLiteral,
    required RdfDatatype? declaredDatatype,
    required bool isIllTyped,
    required int ttS,
    required int ttP,
    required int ttO,
  }) {
    final valId = _valDiagnosticTerms.length;
    _valDiagnosticTerms.add(diagnosticTerm);
    _valValueKeys.add(valueKey);
    _valRepresentativeLiterals.add(representativeLiteral);
    _valDeclaredDatatypes.add(declaredDatatype);
    _valIsIllTyped.add(isIllTyped);
    _valTtSubjects.add(ttS);
    _valTtPredicates.add(ttP);
    _valTtObjects.add(ttO);
    _valMemberTermIds.add(<int>[]);
    return valId;
  }
}
