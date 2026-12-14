import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/src/reasoner/datatype_descriptor.dart';
import 'package:rdf_dart/src/reasoner/reasoner_types.dart';
import 'package:rdf_dart/src/reasoner/saturation.dart';
import 'package:test/test.dart';

(Set<RdfDatatype>, Map<String, RdfDatatype>) _buildRdfD([
  Iterable<RdfDatatype> extra = const <RdfDatatype>[],
]) {
  final set = <RdfDatatype>{
    RdfDatatype.xsd(XsdDatatypes.string),
    RdfDatatype.langString,
    RdfDatatype.dirLangString,
    ...extra,
  };
  final map = <String, RdfDatatype>{for (final d in set) d.iri: d};
  return (set, map);
}

void main() {
  group('Axiomatic triples & regime rule isolation', () {
    test('exposes exact 9 RDF and 41 RDFS static axiomatic triple tables', () {
      expect(kRdfStaticAxiomaticTriples, hasLength(9));
      expect(kRdfsStaticAxiomaticTriples, hasLength(41));

      // Informative legacy rdf:XMLLiteral / rdf:HTML rows must not be seeded.
      for (final (s, _, o) in kRdfsStaticAxiomaticTriples) {
        expect(s, isNot(Rdf.xmlLiteral));
        expect(s, isNot(Rdf.html));
        expect(o, isNot(Rdf.xmlLiteral));
        expect(o, isNot(Rdf.html));
      }
    });

    test('keeps rdfs:* schema vocabulary uninterpreted under EntailmentRegime.rdf while applying rdfD2 and extensional D subsets', () {
      final dtByte = RdfDatatype.xsd(XsdDatatypes.byte);
      final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
      final dtStr = RdfDatatype.xsd(XsdDatatypes.string);
      final (dSet, dMap) = _buildRdfD(<RdfDatatype>[dtByte, dtInt]);

      final exA = IriTerm.parse('https://example.org/a');
      final exP = IriTerm.parse('https://example.org/p');
      final exQ = IriTerm.parse('https://example.org/q');
      final exC = IriTerm.parse('https://example.org/C');

      final graph = Graph()
        // Under RDFS these would derive `(exA, exQ, "10"^^xsd:byte)`,
        // `(exA, rdf:type, exC)`, and incompatible datatype subClassOf; under
        // RDF they are inert assertions!
        ..add(Triple(exP, Rdfs.subPropertyOf, exQ))
        ..add(Triple(exP, Rdfs.domain, exC))
        ..add(Triple(dtInt.iriTerm, Rdfs.subClassOf, dtStr.iriTerm))
        ..add(Triple(exA, exP, Literal.fromXsd(10, XsdDatatypes.byte)))
        ..add(Triple(exA, Rdf.type, dtByte.iriTerm));

      final rdfState = saturateGraph(
        graph: graph,
        regime: EntailmentRegime.rdf,
        recognizedDatatypes: dSet,
        recognizedByIri: dMap,
        useValueClassIds: true,
        shortCircuitOnContradiction: false,
      );

      // `xsd:integer rdfs:subClassOf xsd:string` is NOT a contradiction under RDF!
      expect(rdfState.contradictions.hasContradiction, isFalse);

      final dict = rdfState.termDict;
      final store = rdfState.store;
      // `rdfD2` holds: `(exP, rdf:type, rdf:Property)`.
      expect(
        store.contains(
          dict.internValueClass(exP),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdf.property),
        ),
        isTrue,
      );
      // Extensional subset holds: `(exA, rdf:type, xsd:integer)`.
      expect(
        store.contains(
          dict.internValueClass(exA),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(dtInt.iriTerm),
        ),
        isTrue,
      );
      // RDFS rules did NOT fire under RDF:
      expect(
        store.contains(
          dict.internValueClass(exA),
          dict.internValueClass(exQ),
          dict.internValueClass(Literal.fromXsd(10, XsdDatatypes.byte)),
        ),
        isFalse,
      );
      expect(
        store.contains(
          dict.internValueClass(exA),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(exC),
        ),
        isFalse,
      );
    });

    test('seeds rdf:_1 fallback, rdfD1a, and rdfs14a witnesses on empty RDFS graph without minting BlankNodes or leaking into materialize()', () {
      final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
      final (dSet, dMap) = _buildRdfD(<RdfDatatype>[dtInt]);
      final probeBefore = BlankNode();
      final emptyGraph = Graph();

      final state = saturateGraph(
        graph: emptyGraph,
        regime: EntailmentRegime.rdfs,
        recognizedDatatypes: dSet,
        recognizedByIri: dMap,
        useValueClassIds: true,
        shortCircuitOnContradiction: false,
      );
      final probeAfter = BlankNode();
      // Verify zero BlankNode allocations occurred inside saturation (`_:bN`
      // counter advanced by 1 solely for `probeAfter`).
      final idBefore = int.parse(probeBefore.toString().substring(3));
      final idAfter = int.parse(probeAfter.toString().substring(3));
      expect(idAfter - idBefore, 1);

      // `rdf:_1` fallback was seeded and derived `rdf:_1 rdfs:subPropertyOf rdfs:member`.
      expect(state.observedContainerIris, <String>{RdfIris.li(1)});
      final dict = state.termDict;
      expect(
        state.store.contains(
          dict.internValueClass(Rdf.li(1)),
          dict.internValueClass(Rdfs.subPropertyOf),
          dict.internValueClass(Rdfs.member),
        ),
        isTrue,
      );

      // Non-empty `rdfs:Proposition` (`rdfs14a`) and `xsd:integer` (`rdfD1a`)
      // witnesses exist in `store`:
      final propSubjects = <int>[];
      state.store.collectSubjects(
        dict.internValueClass(Rdf.type),
        dict.internValueClass(Rdfs.proposition),
        propSubjects,
      );
      expect(propSubjects, isNotEmpty);

      // Yet `materializeGraphDelta` on empty graph with `emitAxiomaticTriples: false`
      // emits zero triples, and with `emitAxiomaticTriples: true` emits only
      // ground vocabulary triples (zero BlankNodes!).
      final deltaSuppressed = materializeGraphDelta(
        source: emptyGraph,
        regime: EntailmentRegime.rdfs,
        recognizedDatatypes: dSet,
        recognizedByIri: dMap,
        emitAxiomaticTriples: false,
        maxDerivedTuples: 100000,
      );
      expect(deltaSuppressed, isEmpty);

      final deltaWithAxioms = materializeGraphDelta(
        source: emptyGraph,
        regime: EntailmentRegime.rdfs,
        recognizedDatatypes: dSet,
        recognizedByIri: dMap,
        emitAxiomaticTriples: true,
        maxDerivedTuples: 100000,
      );
      expect(deltaWithAxioms, isNotEmpty);
      expect(deltaWithAxioms.every((t) => t.isGround), isTrue);

      // Seeds existential intersection witnesses for overlapping decimal and
      // duration datatype families (`-1`, `0`, `1`, and `PT0S`) via `addSeed`
      // without leaking into `materialize`, consuming zero `derivedCount`
      // on an `rdf` run over pairwise-incomparable subtypes (`xsd:byte`,
      // `xsd:positiveInteger`, `xsd:yearMonthDuration`, `xsd:dayTimeDuration`).
      final overlapDts = <RdfDatatype>[
        RdfDatatype.xsd(XsdDatatypes.byte),
        RdfDatatype.xsd(XsdDatatypes.positiveInteger),
        RdfDatatype.xsd(XsdDatatypes.yearMonthDuration),
        RdfDatatype.xsd(XsdDatatypes.dayTimeDuration),
      ];
      final (overlapSet, overlapMap) = _buildRdfD(overlapDts);
      final overlapState = saturateGraph(
        graph: emptyGraph,
        regime: EntailmentRegime.rdf,
        recognizedDatatypes: overlapSet,
        recognizedByIri: overlapMap,
        useValueClassIds: true,
        shortCircuitOnContradiction: false,
        maxDerivedTuples: 1,
      );
      expect(overlapState.store.derivedCount, 0);
      expect(overlapState.contradictions.hasContradiction, isFalse);
      final wPos1Id = overlapState.termDict.valueClassOfTerm(
        overlapState.termDict.internTerm(Xsd.positiveInteger),
      );
      final wByteId = overlapState.termDict.valueClassOfTerm(
        overlapState.termDict.internTerm(Xsd.byte),
      );
      final typeId = overlapState.termDict.valueClassOfTerm(
        overlapState.termDict.internTerm(Rdf.type),
      );
      final byteSubjects = <int>[];
      overlapState.store.collectSubjects(typeId, wByteId, byteSubjects);
      final sharedBytePos1 = byteSubjects
          .where((s) => overlapState.store.contains(s, typeId, wPos1Id))
          .toList();
      expect(sharedBytePos1, hasLength(1));
      expect(
        materializeGraphDelta(
          source: emptyGraph,
          regime: EntailmentRegime.rdf,
          recognizedDatatypes: overlapSet,
          recognizedByIri: overlapMap,
          emitAxiomaticTriples: false,
          maxDerivedTuples: 1,
        ),
        isEmpty,
      );
    });
  });

  group('Syntactic materialize delta, sibling propagation & conclusion scoping', () {
    test('propagates derivations across value-equal literal subjects in syntactic mode and preserves BlankNode & lexical fidelity', () {
      final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
      final (dSet, dMap) = _buildRdfD(<RdfDatatype>[dtInt]);

      final exAuthor = IriTerm.parse('https://example.org/author');
      final exAgent = IriTerm.parse('https://example.org/Agent');
      final exRel = IriTerm.parse('https://example.org/rel1');
      final exBook = IriTerm.parse('https://example.org/book1');
      final exMetaPred = IriTerm.parse('https://example.org/metaDatatype');
      final bSuperProp = BlankNode('contributor');
      final bPerson = BlankNode('person');
      final lit042 = Literal.typed('042', dtInt.iriTerm);
      final lit42 = Literal.integer(42);

      final graph = Graph()
        ..add(Triple(exAuthor, Rdfs.subPropertyOf, bSuperProp))
        ..add(Triple(bSuperProp, Rdfs.domain, exAgent))
        ..add(Triple(bPerson, exAuthor, exBook))
        ..add(Triple(bPerson, IriTerm.parse('https://example.org/age'), lit042))
        ..add(
          Triple(
            exRel,
            Rdf.reifies,
            TripleTerm(Triple(bPerson, exAuthor, exBook)),
          ),
        )
        // Give `"042"^^xsd:integer` `rdf:type rdfs:Datatype` via range, then
        // use `"42"^^xsd:integer` as `rdf:type` object on `exBook` -> sibling
        // propagation derives `("42", rdfs:subClassOf, rdfs:Literal)` ->
        // `(exBook, rdf:type, rdfs:Literal)`!
        ..add(Triple(exMetaPred, Rdfs.range, Rdfs.datatype))
        ..add(Triple(exRel, exMetaPred, lit042))
        ..add(Triple(exBook, Rdf.type, lit42));

      final delta = materializeGraphDelta(
        source: graph,
        regime: EntailmentRegime.rdfs,
        recognizedDatatypes: dSet,
        recognizedByIri: dMap,
        emitAxiomaticTriples: false,
        maxDerivedTuples: 100000,
      );

      // Generalized blank-node super-property derived `(bPerson, rdf:type, exAgent)`
      // with identical BlankNode heap reference `bPerson`!
      final personAgent = Triple(bPerson, Rdf.type, exAgent);
      expect(delta.contains(personAgent), isTrue);
      final emittedPerson = delta.firstWhere((t) => t == personAgent).subject;
      expect(identical(emittedPerson, bPerson), isTrue);

      // Domain/range of `rdf:reifies` still fires despite `emitAxiomaticTriples: false`!
      expect(delta.contains(Triple(exRel, Rdf.type, Rdfs.resource)), isTrue);
      // Sibling propagation across `"042"^^xsd:integer` and `"42"^^xsd:integer`
      // derived `(exBook, rdf:type, rdfs:Literal)`!
      expect(delta.contains(Triple(exBook, Rdf.type, Rdfs.literal)), isTrue);
    });

    test('scopes conclusion ill-typed checks and avoids asserting rdfD2 on conclusion predicates', () {
      final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
      final (dSet, dMap) = _buildRdfD(<RdfDatatype>[dtInt]);

      final exS = IriTerm.parse('https://example.org/s');
      final exUnseenP = IriTerm.parse('https://example.org/unseenPred');
      final premise = Graph()..add(Triple(exS, Rdf.type, Rdfs.resource));
      final badConclusion = Graph()
        ..add(Triple(exS, exUnseenP, Literal.typed(' 42 ', dtInt.iriTerm)));
      final propConclusion = Graph()
        ..add(
          Triple(
            exS,
            exUnseenP,
            TripleTerm(Triple(exS, Rdf.type, Rdfs.resource)),
          ),
        );

      expect(containsIllTypedRecognizedLiteral(premise, dMap), isFalse);
      expect(containsIllTypedRecognizedLiteral(badConclusion, dMap), isTrue);

      final state = saturateGraph(
        graph: premise,
        regime: EntailmentRegime.rdfs,
        recognizedDatatypes: dSet,
        recognizedByIri: dMap,
        useValueClassIds: true,
        shortCircuitOnContradiction: true,
      );
      expect(state.contradictions.hasContradiction, isFalse);

      state.appendConclusionGroundSeeds(propConclusion);
      final dict = state.termDict;
      // `exUnseenP` from E must NOT acquire `rdf:type rdf:Property` (`rdfD2`),
      // though it DOES acquire `rdf:type rdfs:Resource` (`rdfs4`).
      expect(
        state.store.contains(
          dict.internValueClass(exUnseenP),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdf.property),
        ),
        isFalse,
      );
      expect(
        state.store.contains(
          dict.internValueClass(exUnseenP),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.resource),
        ),
        isTrue,
      );
      // Ground TripleTerm `<<(exS rdf:type rdfs:Resource)>>` in E has predicate
      // `rdf:type` (an `rdf:Property` in S), so bounded `Grdfs14` types it!
      expect(
        state.store.contains(
          dict.internValueClass(
            TripleTerm(Triple(exS, Rdf.type, Rdfs.resource)),
          ),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.proposition),
        ),
        isTrue,
      );

      // Unrecognized literal in E (`https://example.org/dt` not in D) must NOT
      // receive `rdf:type rdfs:Resource` (neither top-level nor nested inside
      // a TripleTerm), and its enclosing TripleTerm must NOT receive
      // `rdfs:Proposition` or `rdfs:Resource`. Similarly, a nested ground
      // TripleTerm whose inner predicate (`exUnseenP`) is not `rdf:Property`
      // must block `Grdfs14` bottom-up on its outer TripleTerm, whereas a nested
      // valid ground TripleTerm wrapping `recognizedWellTypedLit` DOES qualify
      // bottom-up.
      final unseenCustomLit = Literal.typed(
        'custom',
        IriTerm.parse('https://example.org/dt'),
      );
      final nestedUnseenCustomLit = Literal.typed(
        'nested',
        IriTerm.parse('https://example.org/dt'),
      );
      final recognizedWellTypedLit = Literal.integer(42);
      final ttWrappingUnseenLit = TripleTerm(
        Triple(exS, Rdf.type, nestedUnseenCustomLit),
      );
      final ttWrappingNonProp = TripleTerm(
        Triple(
          exS,
          Rdf.type,
          TripleTerm(Triple(exS, exUnseenP, Rdfs.resource)),
        ),
      );
      final ttWrappingValidNestedLit = TripleTerm(
        Triple(
          exS,
          Rdf.type,
          TripleTerm(Triple(exS, Rdf.type, recognizedWellTypedLit)),
        ),
      );
      final litConclusion = Graph()
        ..add(Triple(exS, exUnseenP, unseenCustomLit))
        ..add(Triple(exS, exUnseenP, ttWrappingUnseenLit))
        ..add(Triple(exS, exUnseenP, ttWrappingNonProp))
        ..add(Triple(exS, exUnseenP, ttWrappingValidNestedLit))
        ..add(Triple(exS, exUnseenP, recognizedWellTypedLit));
      state.appendConclusionGroundSeeds(litConclusion);
      expect(
        state.store.contains(
          dict.internValueClass(unseenCustomLit),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.resource),
        ),
        isFalse,
      );
      expect(
        state.store.contains(
          dict.internValueClass(nestedUnseenCustomLit),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.resource),
        ),
        isFalse,
      );
      expect(
        state.store.contains(
          dict.internValueClass(ttWrappingUnseenLit),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.proposition),
        ),
        isFalse,
      );
      expect(
        state.store.contains(
          dict.internValueClass(ttWrappingUnseenLit),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.resource),
        ),
        isFalse,
      );
      expect(
        state.store.contains(
          dict.internValueClass(ttWrappingNonProp),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.proposition),
        ),
        isFalse,
      );
      expect(
        state.store.contains(
          dict.internValueClass(ttWrappingNonProp),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.resource),
        ),
        isFalse,
      );
      expect(
        state.store.contains(
          dict.internValueClass(ttWrappingValidNestedLit),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.proposition),
        ),
        isTrue,
      );
      expect(
        state.store.contains(
          dict.internValueClass(ttWrappingValidNestedLit),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.resource),
        ),
        isTrue,
      );
      expect(
        state.store.contains(
          dict.internValueClass(recognizedWellTypedLit),
          dict.internValueClass(Rdf.type),
          dict.internValueClass(Rdfs.resource),
        ),
        isTrue,
      );
    });
  });

  group('ContradictionSink witness precedence & deduplication', () {
    test('suppresses synthetic rdfD1a disjoint clashes when IncompatibleDatatypeSubClassWitness fires across multi-hop chains', () {
      final dtByte = RdfDatatype.xsd(XsdDatatypes.byte);
      final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
      final dtStr = RdfDatatype.xsd(XsdDatatypes.string);
      final (dSet, dMap) = _buildRdfD(<RdfDatatype>[dtByte, dtInt]);

      final midClass = IriTerm.parse('https://example.org/Mid');
      final graph = Graph()
        ..add(Triple(dtByte.iriTerm, Rdfs.subClassOf, midClass))
        ..add(Triple(midClass, Rdfs.subClassOf, dtStr.iriTerm));

      final state = saturateGraph(
        graph: graph,
        regime: EntailmentRegime.rdfs,
        recognizedDatatypes: dSet,
        recognizedByIri: dMap,
        useValueClassIds: true,
        shortCircuitOnContradiction: false,
      );
      final witnesses = state.contradictions.buildFinalWitnesses();
      expect(witnesses, <InconsistencyWitness>[
        IncompatibleDatatypeSubClassWitness(dtByte, dtStr),
      ]);

      // Intensionality check (`horst-01`): `xsd:integer rdfs:subClassOf xsd:decimal`
      // is NOT auto-derived on an empty graph, while `xsd:integer rdfs:subClassOf xsd:byte`
      // IS inconsistent (`!integer.isValueSpaceSubsetOf(byte)`).
      final badNarrowing = Graph()
        ..add(Triple(dtInt.iriTerm, Rdfs.subClassOf, dtByte.iriTerm));
      final narrowState = saturateGraph(
        graph: badNarrowing,
        regime: EntailmentRegime.rdfs,
        recognizedDatatypes: dSet,
        recognizedByIri: dMap,
        useValueClassIds: true,
        shortCircuitOnContradiction: false,
      );
      expect(
        narrowState.contradictions.buildFinalWitnesses(),
        contains(IncompatibleDatatypeSubClassWitness(dtInt, dtByte)),
      );

      // Shared intersection witnesses (`-1`, `0`, `1`) must suppress
      // cascading `DisjointDatatypeClashWitness` echoes when
      // `xsd:byte rdfs:subClassOf xsd:string` is asserted.
      final (fullDSet, fullDMap) = _buildRdfD(<RdfDatatype>[
        for (final x in XsdDatatypes.values) RdfDatatype.xsd(x),
      ]);
      final byteStrClash = Graph()
        ..add(Triple(dtByte.iriTerm, Rdfs.subClassOf, dtStr.iriTerm));
      final byteStrState = saturateGraph(
        graph: byteStrClash,
        regime: EntailmentRegime.rdfs,
        recognizedDatatypes: fullDSet,
        recognizedByIri: fullDMap,
        useValueClassIds: true,
        shortCircuitOnContradiction: false,
      );
      expect(
        byteStrState.contradictions.buildFinalWitnesses(),
        <InconsistencyWitness>[
          IncompatibleDatatypeSubClassWitness(dtByte, dtStr),
        ],
      );
    });

    test('emits OutOfRangeLiteralWitness on overlapping types and deduplicates supertype echoes on DisjointDatatypeClashWitness', () {
      final dtByte = RdfDatatype.xsd(XsdDatatypes.byte);
      final dtShort = RdfDatatype.xsd(XsdDatatypes.short);
      final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
      final dtStr = RdfDatatype.xsd(XsdDatatypes.string);
      final (dSet, dMap) = _buildRdfD(<RdfDatatype>[dtByte, dtShort, dtInt]);

      final exS = IriTerm.parse('https://example.org/s');
      final exScore = IriTerm.parse('https://example.org/score');
      final exLabel = IriTerm.parse('https://example.org/label');

      final graph = Graph()
        ..add(Triple(exScore, Rdfs.range, dtByte.iriTerm))
        ..add(Triple(exS, exScore, Literal.integer(200)))
        ..add(Triple(exLabel, Rdfs.range, dtStr.iriTerm))
        ..add(Triple(exS, exLabel, Literal.fromXsd(5, XsdDatatypes.byte)));

      expect(
        () => materializeGraphDelta(
          source: graph,
          regime: EntailmentRegime.rdfs,
          recognizedDatatypes: dSet,
          recognizedByIri: dMap,
          emitAxiomaticTriples: false,
          maxDerivedTuples: 100000,
        ),
        throwsA(
          isA<InconsistentGraphException>().having(
            (e) => e.result.witnesses,
            'witnesses',
            allOf(
              contains(OutOfRangeLiteralWitness(Literal.integer(200), dtByte)),
              contains(
                DisjointDatatypeClashWitness(
                  Literal.fromXsd(5, XsdDatatypes.byte),
                  dtByte,
                  dtStr,
                ),
              ),
              // Supertype echoes `(xsd:short, xsd:string)` and `(xsd:integer, xsd:string)`
              // must be suppressed!
              hasLength(2),
            ),
          ),
        ),
      );
    });
  });
}
