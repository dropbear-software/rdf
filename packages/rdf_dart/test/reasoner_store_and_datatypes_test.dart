import 'dart:math';

import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/src/diagnostics.dart';
import 'package:rdf_dart/src/hash30.dart';
import 'package:rdf_dart/src/reasoner/datatype_descriptor.dart';
import 'package:rdf_dart/src/reasoner/fact_store.dart';
import 'package:rdf_dart/src/reasoner/reasoner_types.dart';
import 'package:rdf_dart/src/reasoner/term_dict.dart';
import 'package:rdf_dart/src/vocab/iris.dart';
import 'package:test/test.dart';

void main() {
  group('FactStore differential & forced-collision verification', () {
    test('matches Set<(int, int, int)> across 55,000 seeded random insertions, duplicates, resizes, and index scans', () {
      final rng = Random(0xC0FFEE42);
      final store = FactStore(initialCapacity: 8);
      final ref = <(int, int, int)>{};

      // Skewed domain so predicates and (p, s)/(p, o) chains get both dense
      // multi-valued buckets and sparse singletons across many rehashes.
      for (var i = 0; i < 55000; i++) {
        final int s;
        final int p;
        final int o;
        if (i % 5 == 0 && ref.isNotEmpty) {
          // Re-insert an existing tuple to exercise duplicate rejection.
          final sampleRow = rng.nextInt(store.length);
          s = store.subjectAt(sampleRow);
          p = store.predicateAt(sampleRow);
          o = store.objectAt(sampleRow);
        } else {
          s = rng.nextInt(400);
          p = rng.nextInt(24);
          o = rng.nextInt(400);
        }

        final addedStore = store.add(s, p, o);
        final addedRef = ref.add((s, p, o));
        if (addedStore != addedRef) {
          fail('add mismatch at step $i for ($s, $p, $o)');
        }
        if (!store.contains(s, p, o)) {
          fail('contains false immediately after add at step $i');
        }
      }

      expect(store.length, ref.length);
      expect(store.derivedCount, ref.length);

      // Verify all stored rows match ref and contains() rejects absent tuples.
      final reconstructed = <(int, int, int)>{};
      for (var r = 0; r < store.length; r++) {
        final tuple = (
          store.subjectAt(r),
          store.predicateAt(r),
          store.objectAt(r),
        );
        if (!reconstructed.add(tuple)) {
          fail('duplicate row $r in FactStore: $tuple');
        }
        if (!store.contains(tuple.$1, tuple.$2, tuple.$3)) {
          fail('contains false for stored row $r: $tuple');
        }
      }
      expect(reconstructed.length, ref.length);
      expect(reconstructed.containsAll(ref), isTrue);

      for (var probe = 0; probe < 2000; probe++) {
        final s = rng.nextInt(500);
        final p = rng.nextInt(30);
        final o = rng.nextInt(500);
        if (store.contains(s, p, o) != ref.contains((s, p, o))) {
          fail('probe $probe mismatch for ($s, $p, $o)');
        }
      }

      // Verify predicate, (p, s), and (p, o) index chains against ref.
      final expectedByP = <int, Set<(int, int)>>{};
      final expectedByPs = <(int, int), Set<int>>{};
      final expectedByPo = <(int, int), Set<int>>{};
      for (final (s, p, o) in ref) {
        (expectedByP[p] ??= <(int, int)>{}).add((s, o));
        (expectedByPs[(p, s)] ??= <int>{}).add(o);
        (expectedByPo[(p, o)] ??= <int>{}).add(s);
      }

      final scratch = <int>[];
      for (var p = 0; p < 30; p++) {
        scratch.clear();
        store.collectRowsWithPredicate(p, scratch);
        final actualPairs = <(int, int)>{
          for (final r in scratch) (store.subjectAt(r), store.objectAt(r)),
        };
        final expPairs = expectedByP[p] ?? const <(int, int)>{};
        if (actualPairs.length != expPairs.length ||
            !actualPairs.containsAll(expPairs)) {
          fail('predicate scan mismatch for p=$p');
        }
      }

      for (final entry in expectedByPs.entries) {
        scratch.clear();
        store.collectObjects(entry.key.$1, entry.key.$2, scratch);
        final actualSet = scratch.toSet();
        if (actualSet.length != entry.value.length ||
            !actualSet.containsAll(entry.value)) {
          fail('collectObjects mismatch for ${entry.key}');
        }
      }
      scratch.clear();
      store.collectObjects(999, 999, scratch);
      expect(scratch, isEmpty);

      for (final entry in expectedByPo.entries) {
        scratch.clear();
        store.collectSubjects(entry.key.$1, entry.key.$2, scratch);
        final actualSet = scratch.toSet();
        if (actualSet.length != entry.value.length ||
            !actualSet.containsAll(entry.value)) {
          fail('collectSubjects mismatch for ${entry.key}');
        }
      }
      scratch.clear();
      store.collectSubjects(999, 999, scratch);
      expect(scratch, isEmpty);
    });

    test('isolates colliding tuples under narrow hashMask (0x3) and exact 30-bit mix30 collisions', () {
      // 1. Narrow 2-bit hash mask forces all 2,500 tuples into at most 4
      // buckets across every rehash.
      final narrow = FactStore(initialCapacity: 4, hashMask: 0x3);
      final ref = <(int, int, int)>{};
      final rng = Random(77);
      for (var i = 0; i < 2500; i++) {
        final s = rng.nextInt(60);
        final p = rng.nextInt(8);
        final o = rng.nextInt(60);
        if (narrow.add(s, p, o) != ref.add((s, p, o))) {
          fail('narrow add mismatch at $i');
        }
      }
      expect(narrow.length, ref.length);

      final scratch = <int>[];
      for (var p = 0; p < 8; p++) {
        for (var x = 0; x < 60; x++) {
          scratch.clear();
          narrow.collectObjects(p, x, scratch);
          final refObjs = <int>{
            for (final t in ref)
              if (t.$2 == p && t.$1 == x) t.$3,
          };
          final gotObjs = scratch.toSet();
          if (gotObjs.length != refObjs.length ||
              !gotObjs.containsAll(refObjs)) {
            fail('narrow collectObjects mismatch at ($p, $x)');
          }

          scratch.clear();
          narrow.collectSubjects(p, x, scratch);
          final refSubjs = <int>{
            for (final t in ref)
              if (t.$2 == p && t.$3 == x) t.$1,
          };
          final gotSubjs = scratch.toSet();
          if (gotSubjs.length != refSubjs.length ||
              !gotSubjs.containsAll(refSubjs)) {
            fail('narrow collectSubjects mismatch at ($p, $x)');
          }
        }
      }

      // 2. Exact algebraic 30-bit mix30 collisions:
      // Because `1 * 0x9e37 + (0x9e37 + 10) == 2 * 0x9e37 + 10`,
      // `mix30(1, 0x9e37 + 10) == mix30(2, 10)` on all 30 bits!
      const p1 = 1;
      const x1 = 0x9e37 + 10;
      const p2 = 2;
      const x2 = 10;
      expect(mix30(p1, x1), mix30(p2, x2));

      // Consequently `mix30(7, mix30(p1, x1)) == mix30(7, mix30(p2, x2))` is
      // also an exact 30-bit SPO hash collision!
      const sharedS = 7;
      expect(mix30(sharedS, mix30(p1, x1)), mix30(sharedS, mix30(p2, x2)));

      final fullStore = FactStore(initialCapacity: 4);
      // Collide in `_psTable`: `(p1, x1)` vs `(p2, x2)`.
      expect(fullStore.add(x1, p1, 101), isTrue);
      expect(fullStore.add(x2, p2, 202), isTrue);
      // Collide in `_poTable` AND `_spoTable`: `(sharedS, p1, x1)` vs `(sharedS, p2, x2)`.
      expect(fullStore.add(sharedS, p1, x1), isTrue);
      expect(fullStore.add(sharedS, p2, x2), isTrue);

      expect(fullStore.contains(x1, p1, 202), isFalse);
      expect(fullStore.contains(x2, p2, 101), isFalse);
      expect(fullStore.contains(sharedS, p1, x2), isFalse);
      expect(fullStore.contains(sharedS, p2, x1), isFalse);
      expect(fullStore.contains(sharedS, p1, x1), isTrue);
      expect(fullStore.contains(sharedS, p2, x2), isTrue);

      scratch.clear();
      fullStore.collectObjects(p1, x1, scratch);
      expect(scratch, <int>[101]);

      scratch.clear();
      fullStore.collectObjects(p2, x2, scratch);
      expect(scratch, <int>[202]);

      scratch.clear();
      fullStore.collectSubjects(p1, x1, scratch);
      expect(scratch, <int>[sharedS]);

      scratch.clear();
      fullStore.collectSubjects(p2, x2, scratch);
      expect(scratch, <int>[sharedS]);
    });

    test('enforces maxDerivedTuples without counting seeded or duplicate tuples and preserves state on exception', () {
      final store = FactStore(maxDerivedTuples: 2, initialCapacity: 2);
      expect(store.addSeed(1, 2, 3), isTrue);
      expect(store.addSeed(4, 5, 6), isTrue);
      expect(store.derivedCount, 0);

      expect(store.add(10, 20, 30), isTrue);
      expect(store.add(10, 20, 30), isFalse); // Duplicate must not count.
      expect(store.add(1, 2, 3), isFalse); // Seeded duplicate must not count.
      expect(store.add(11, 21, 31), isTrue);
      expect(store.derivedCount, 2);
      expect(store.length, 4);

      expect(
        () => store.add(12, 22, 32),
        throwsA(
          isA<ReasonerComplexityException>()
              .having((e) => e.limitName, 'limitName', 'maxDerivedTuples')
              .having((e) => e.maxAllowed, 'maxAllowed', 2)
              .having((e) => e.observed, 'observed', 3),
        ),
      );
      expect(store.length, 4);
      expect(store.contains(12, 22, 32), isFalse);
    });
  });

  group('TermDict deep TripleTerm interning & value-class unification', () {
    test('interns and reconstructs 12,000-deep nested TripleTerms in O(1) call-stack space', () {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      RdfTerm deep = Literal.integer(42);
      for (var i = 0; i < 12000; i++) {
        deep = TripleTerm(Triple(s, p, deep));
      }

      final dict = TermDict(<String, RdfDatatype>{
        XsdIris.integer: RdfDatatype.xsd(XsdDatatypes.integer),
      });
      final rootTermId = dict.internTerm(deep);
      expect(dict.isTripleTermId(rootTermId), isTrue);
      expect(
        dict.isTripleTermValueClass(dict.valueClassOfTerm(rootTermId)),
        isTrue,
      );

      final reconstructed = dict.reconstructTripleTermIterative(rootTermId);
      expect(reconstructed, equals(deep));
      expect(dict.exportTerm(rootTermId), equals(deep));
    });

    test('unifies equivalent XSD and langString literals across TripleTerms while preserving syntactic termIds', () {
      final dict = TermDict(<String, RdfDatatype>{
        XsdIris.integer: RdfDatatype.xsd(XsdDatatypes.integer),
        XsdIris.decimal: RdfDatatype.xsd(XsdDatatypes.decimal),
        RdfIris.langString: RdfDatatype.langString,
        RdfIris.dirLangString: RdfDatatype.dirLangString,
      });

      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final litInt042 = Literal.typed(
        '042',
        RdfDatatype.xsd(XsdDatatypes.integer).iriTerm,
      );
      final litInt42 = Literal.integer(42);
      final litDec42 = Literal.typed(
        '42.0',
        RdfDatatype.xsd(XsdDatatypes.decimal).iriTerm,
      );
      final litBadInt = Literal.typed(
        'forty-two',
        RdfDatatype.xsd(XsdDatatypes.integer).iriTerm,
      );
      final litUnrecognized = Literal.typed(
        'true',
        IriTerm.parse(XsdIris.boolean),
      );

      final t042 = dict.internTerm(litInt042);
      final t42 = dict.internTerm(litInt42);
      final tDec = dict.internTerm(litDec42);
      final tBad = dict.internTerm(litBadInt);
      final tUnrec = dict.internTerm(litUnrecognized);

      expect(t042, isNot(t42));
      expect(t42, isNot(tDec));
      expect(dict.valueClassOfTerm(t042), dict.valueClassOfTerm(t42));
      expect(dict.valueClassOfTerm(t42), dict.valueClassOfTerm(tDec));
      expect(dict.memberTermIdsOfValueClass(dict.valueClassOfTerm(t042)), <int>[
        t042,
        t42,
        tDec,
      ]);

      expect(dict.isIllTypedTerm(tBad), isTrue);
      expect(dict.isIllTypedValueClass(dict.valueClassOfTerm(tBad)), isTrue);
      expect(dict.valueClassOfTerm(tBad), isNot(dict.valueClassOfTerm(t42)));
      expect(dict.isIllTypedTerm(tUnrec), isFalse);
      expect(dict.declaredDatatypeOfTerm(tUnrec), isNull);

      // Quoted TripleTerms wrapping value-equal literals share one valueClassId!
      final tt1 = TripleTerm(Triple(s, p, litInt042));
      final tt2 = TripleTerm(Triple(s, p, litDec42));
      final ttId1 = dict.internTerm(tt1);
      expect(dict.internTerm(tt1), ttId1);
      final ttId2 = dict.internTerm(tt2);
      expect(ttId1, isNot(ttId2));
      expect(dict.valueClassOfTerm(ttId1), dict.valueClassOfTerm(ttId2));
      expect(dict.termCount, greaterThan(ttId2));

      // Language-tagged and directional language-tagged literals.
      final frLower = Literal.langString('chat', 'fr');
      final frUpper = Literal.langString('chat', 'FR');
      final frLtrLower = Literal.langString('chat', 'fr', BaseDirection.ltr);
      final frLtrUpper = Literal.langString('chat', 'FR', BaseDirection.ltr);
      expect(dict.internValueClass(frLower), dict.internValueClass(frUpper));
      expect(
        dict.internValueClass(frLtrLower),
        dict.internValueClass(frLtrUpper),
      );
      expect(
        dict.internValueClass(frLower),
        isNot(dict.internValueClass(frLtrLower)),
      );

      // Non-exportable witness IDs never export as legal RDF triples.
      dict.freezePremiseValueClasses();
      expect(dict.premiseValueClassCount, dict.valueClassCount);
      final (wTerm, wVal) = dict.allocateWitness(Rdfs.proposition);
      expect(dict.isExportableTerm(wTerm), isFalse);
      expect(dict.exportTerm(wTerm), isNull);
      expect(dict.reconstructTripleTermIterative(wTerm), isNull);
      expect(dict.reconstructTripleTermIterative(dict.internTerm(s)), isNull);
      expect(dict.diagnosticTermOfValueClass(wVal), Rdfs.proposition);
      expect(dict.diagnosticTermOfTerm(wTerm), Rdfs.proposition);
      expect(
        dict.tryExportLegalTriple(
          wTerm,
          dict.internTerm(Rdf.type),
          dict.internTerm(Rdfs.proposition),
        ),
        isNull,
      );
      // Generalized literal subject and blank-node predicate return null on export.
      final bnode = BlankNode('pred');
      expect(
        dict.tryExportLegalTriple(
          t42,
          dict.internTerm(Rdf.type),
          dict.internTerm(Rdfs.literal),
        ),
        isNull,
      );
      expect(
        dict.tryExportLegalTriple(
          dict.internTerm(s),
          dict.internTerm(bnode),
          dict.internTerm(s),
        ),
        isNull,
      );
      expect(
        dict.tryExportLegalTriple(
          dict.internTerm(s),
          dict.internTerm(p),
          ttId1,
        ),
        Triple(s, p, tt1),
      );
    });
  });

  group('RdfDatatype, ReasonerTypes, Diagnostics & Container IRI helpers', () {
    test(
      'verifies RdfDatatype constructors, byIri errors, and set relations',
      () {
        final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
        final dtByte = RdfDatatype.xsd(XsdDatatypes.byte);
        final dtStr = RdfDatatype.xsd(XsdDatatypes.string);
        final dtIntByIri = RdfDatatype.byIri(XsdIris.integer);

        expect(dtInt, equals(dtIntByIri));
        expect(dtInt.hashCode, dtIntByIri.hashCode);
        expect(dtInt.toString(), 'RdfDatatype(<${XsdIris.integer}>)');
        expect(dtInt.hasSameImplementationAs(dtIntByIri), isTrue);

        expect(
          RdfDatatype.byIri(RdfIris.langString),
          same(RdfDatatype.langString),
        );
        expect(
          RdfDatatype.byIri(RdfIris.dirLangString),
          same(RdfDatatype.dirLangString),
        );

        expect(RdfDatatype.byIri(RdfIris.json), same(RdfDatatype.json));
        expect(
          RdfDatatype.json.tryDecodeValueKey(Literal.string('{}')),
          isNull,
        );

        for (final deferred in [RdfIris.xmlLiteral, RdfIris.html]) {
          expect(() => RdfDatatype.byIri(deferred), throwsUnsupportedError);
        }
        expect(
          () => RdfDatatype.byIri('https://example.org/unknown'),
          throwsArgumentError,
        );

        expect(dtByte.isValueSpaceSubsetOf(dtInt), isTrue);
        expect(dtInt.isValueSpaceSubsetOf(dtByte), isFalse);
        expect(dtInt.isValueSpaceDisjointWith(dtStr), isTrue);
        expect(dtInt.isValueSpaceDisjointWith(RdfDatatype.langString), isTrue);
        expect(
          RdfDatatype.langString.isValueSpaceDisjointWith(
            RdfDatatype.dirLangString,
          ),
          isTrue,
        );
        expect(
          RdfDatatype.langString.isValueSpaceSubsetOf(RdfDatatype.langString),
          isTrue,
        );
        expect(
          RdfDatatype.langString.isValueSpaceSubsetOf(
            RdfDatatype.dirLangString,
          ),
          isFalse,
        );

        expect(dtInt.tryDecodeValueKey(Literal.string('42')), isNull);
        final vkByte = dtByte.tryDecodeValueKey(
          Literal.typed('42', dtByte.iriTerm),
        )!;
        final vkLang = RdfDatatype.langString.tryDecodeValueKey(
          Literal.langString('hi', 'en'),
        )!;
        final vkLangUpper = RdfDatatype.langString.tryDecodeValueKey(
          Literal.langString('hi', 'EN'),
        )!;
        final vkLangFr = RdfDatatype.langString.tryDecodeValueKey(
          Literal.langString('hi', 'fr'),
        )!;
        final vkDirLang = RdfDatatype.dirLangString.tryDecodeValueKey(
          Literal.langString('hi', 'en', BaseDirection.rtl),
        )!;
        final vkDirLangUpper = RdfDatatype.dirLangString.tryDecodeValueKey(
          Literal.langString('hi', 'EN', BaseDirection.rtl),
        )!;
        expect(vkLang, equals(vkLangUpper));
        expect(vkLang, isNot(equals(vkLangFr)));
        expect(vkLang, isNot(equals(vkDirLang)));
        expect(vkDirLang, equals(vkDirLangUpper));
        expect(dtInt.containsValueKey(vkByte), isTrue);
        expect(dtInt.containsValueKey(vkLang), isFalse);
        expect(RdfDatatype.langString.containsValueKey(vkLang), isTrue);
        expect(RdfDatatype.langString.containsValueKey(vkDirLang), isFalse);
        expect(RdfDatatype.dirLangString.containsValueKey(vkDirLang), isTrue);
        expect(RdfDatatype.dirLangString.containsValueKey(vkLang), isFalse);
      },
    );

    test('formats log-safe inconsistency witnesses with //***@ redaction and validates container IRIs', () {
      final secretSubj = IriTerm.parse('https://alice:hunter2@example.org/u');
      final pred = IriTerm.parse('https://example.org/age');
      final badLit = Literal.typed(
        'bad\u202Evalue',
        IriTerm.parse(XsdIris.integer),
      );
      final triple = Triple(secretSubj, pred, badLit);
      final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
      final dtStr = RdfDatatype.xsd(XsdDatatypes.string);
      final dtByte = RdfDatatype.xsd(XsdDatatypes.byte);

      final w1 = IllTypedLiteralWitness(badLit, dtInt, triple);
      final w2 = DisjointDatatypeClashWitness(secretSubj, dtInt, dtStr);
      final w3 = OutOfRangeLiteralWitness(Literal.integer(200), dtByte);
      final w4 = IncompatibleDatatypeSubClassWitness(dtInt, dtStr);
      const wConst = IncompatibleDatatypeSubClassWitness(
        RdfDatatype.langString,
        RdfDatatype.dirLangString,
      );

      expect(w1.message, contains('//***@example.org/u'));
      expect(w1.message, isNot(contains('hunter2')));
      expect(w1.message, contains(r'\u202E'));
      expect(w2.message, contains('//***@example.org/u'));
      expect(w3.toString(), contains('200'));
      expect(w4.toString(), contains('rdfs:subClassOf'));
      expect(wConst.toString(), contains('langString'));
      expect(w1, equals(IllTypedLiteralWitness(badLit, dtInt, triple)));
      expect(
        w1.hashCode,
        IllTypedLiteralWitness(badLit, dtInt, triple).hashCode,
      );
      expect(
        w2,
        equals(DisjointDatatypeClashWitness(secretSubj, dtInt, dtStr)),
      );
      expect(
        w2.hashCode,
        DisjointDatatypeClashWitness(secretSubj, dtInt, dtStr).hashCode,
      );
      expect(
        w3,
        equals(OutOfRangeLiteralWitness(Literal.integer(200), dtByte)),
      );
      expect(
        w3.hashCode,
        OutOfRangeLiteralWitness(Literal.integer(200), dtByte).hashCode,
      );
      expect(w4, equals(IncompatibleDatatypeSubClassWitness(dtInt, dtStr)));
      expect(
        w4.hashCode,
        IncompatibleDatatypeSubClassWitness(dtInt, dtStr).hashCode,
      );
      expect(w1, isNot(equals(w2)));
      expect(w2, isNot(equals(w3)));
      expect(w3, isNot(equals(w4)));
      expect(w4, isNot(equals(wConst)));

      const ok = ConsistencyResult.consistent();
      expect(ok.isConsistent, isTrue);
      expect(ok.witnesses, isEmpty);
      expect(
        ok.toString(),
        'ConsistencyResult(isConsistent: true, witnesses: 0)',
      );
      expect(
        const InconsistentGraphException(ok).toString(),
        'InconsistentGraphException: RDF graph is inconsistent.',
      );
      expect(
        () => ConsistencyResult.inconsistent(const <InconsistencyWitness>[]),
        throwsArgumentError,
      );

      final badRes = ConsistencyResult.inconsistent(<InconsistencyWitness>[
        w1,
        w2,
      ]);
      expect(badRes.isConsistent, isFalse);
      expect(
        badRes.toString(),
        'ConsistencyResult(isConsistent: false, witnesses: 2)',
      );
      expect(() => badRes.witnesses.add(w3), throwsUnsupportedError);
      final ex = InconsistentGraphException(badRes);
      expect(ex.toString(), contains('(+1 more)'));
      expect(ex.toString(), isNot(contains('hunter2')));

      const compEx = ReasonerComplexityException('maxBacktrackSteps', 100, 101);
      expect(compEx.toString(), contains('maxBacktrackSteps (101 > 100)'));

      expect(formatDiagnosticExcerpt('', maxCodeUnits: 10), '');
      expect(formatDiagnosticExcerpt('abcdef', maxCodeUnits: 0), '');
      expect(formatDiagnosticExcerpt('abcdef', maxCodeUnits: 5), 'abcde...');

      expect(isRdfContainerMembershipIri('${RdfIris.namespace}_1'), isTrue);
      expect(
        isRdfContainerMembershipIri(
          '${RdfIris.namespace}_999999999999999999999999999999',
        ),
        isTrue,
      );
      expect(isRdfContainerMembershipIri('${RdfIris.namespace}_'), isFalse);
      expect(isRdfContainerMembershipIri('${RdfIris.namespace}_0'), isFalse);
      expect(isRdfContainerMembershipIri('${RdfIris.namespace}_01'), isFalse);
      expect(isRdfContainerMembershipIri('${RdfIris.namespace}_1a'), isFalse);
      expect(isRdfContainerMembershipIri('https://example.org/#_1'), isFalse);
    });
  });
}
