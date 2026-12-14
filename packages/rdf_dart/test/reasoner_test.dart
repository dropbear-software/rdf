import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/reasoner.dart';
import 'package:test/test.dart';

void main() {
  group('RdfReasoner constructors, validation & presets', () {
    test('validates constructor bounds, deduplicates equivalent datatypes, and rejects conflicting IRI descriptors', () {
      const simple = RdfReasoner.simple();
      expect(simple.regime, EntailmentRegime.simple);
      expect(simple.recognizedDatatypes, isEmpty);
      expect(simple.emitAxiomaticTriples, isFalse);
      expect(simple.maxDerivedTuples, 1000000);
      expect(simple.maxBacktrackSteps, 100000);

      final dtInt = RdfDatatype.xsd(XsdDatatypes.integer);
      final dReasoner = RdfReasoner.d(<RdfDatatype>[dtInt, dtInt]);
      expect(dReasoner.regime, EntailmentRegime.d);
      expect(dReasoner.recognizedDatatypes, <RdfDatatype>{dtInt});
      expect(
        () => dReasoner.recognizedDatatypes.add(RdfDatatype.langString),
        throwsUnsupportedError,
      );

      final rdfReasoner = RdfReasoner.rdf();
      expect(rdfReasoner.regime, EntailmentRegime.rdf);
      expect(rdfReasoner.recognizedDatatypes, hasLength(3));

      final rdfsReasoner = RdfReasoner.rdfs();
      expect(rdfsReasoner.regime, EntailmentRegime.rdfs);
      expect(rdfsReasoner.recognizedDatatypes, hasLength(3));

      final fullReasoner = RdfReasoner.rdfsFull();
      expect(fullReasoner.regime, EntailmentRegime.rdfs);
      // 39 XSD datatypes + rdf:langString + rdf:dirLangString + rdf:JSON = 42.
      expect(fullReasoner.recognizedDatatypes, hasLength(42));
      expect(fullReasoner.recognizedDatatypes, contains(RdfDatatype.json));

      // `rdfsFull` evaluates `rdf:JSON` entailment out of the box.
      final sJson = IriTerm.parse('https://example.org/s');
      final pJson = IriTerm.parse('https://example.org/p');
      expect(
        fullReasoner.entails(
          Graph()..add(
            Triple(
              sJson,
              pJson,
              Literal.typed('{"b": 1, "a": -0.0}', Rdf.json),
            ),
          ),
          Graph()..add(
            Triple(
              sJson,
              pJson,
              Literal.typed('{"a": -0, "b": 1.0}', Rdf.json),
            ),
          ),
        ),
        isTrue,
      );

      // Idempotent deduplication of built-in datatypes in `rdfsFull(datatypes:)`.
      final dedupFull = RdfReasoner.rdfsFull(
        datatypes: <RdfDatatype>[RdfDatatype.json, dtInt],
      );
      expect(dedupFull.recognizedDatatypes, hasLength(42));

      // Custom datatype extension in `rdfsFull(datatypes:)`.
      final customDt = RdfDatatype.xsd(_CustomTagDatatype());
      final extendedFull = RdfReasoner.rdfsFull(
        datatypes: <RdfDatatype>[customDt],
      );
      expect(extendedFull.recognizedDatatypes, hasLength(43));
      expect(extendedFull.recognizedDatatypes, contains(customDt));

      expect(
        () => RdfReasoner.d(const <RdfDatatype>[], maxBacktrackSteps: -1),
        throwsRangeError,
      );
      expect(() => RdfReasoner.rdf(maxDerivedTuples: 0), throwsRangeError);
      expect(() => RdfReasoner.rdfs(maxDerivedTuples: -5), throwsRangeError);
      expect(
        () => RdfReasoner.rdfsFull(maxBacktrackSteps: -1),
        throwsRangeError,
      );
      expect(() => RdfReasoner.rdfsFull(maxDerivedTuples: 0), throwsRangeError);

      // Conflicting custom XsdDatatype claiming xsd:int's IRI is rejected.
      final conflictingInt = RdfDatatype.xsd(_ConflictingIntDatatype());
      expect(
        () => RdfReasoner.d(<RdfDatatype>[
          RdfDatatype.xsd(XsdDatatypes.int),
          conflictingInt,
        ]),
        throwsArgumentError,
      );
      expect(
        () => RdfReasoner.rdfsFull(datatypes: <RdfDatatype>[conflictingInt]),
        throwsArgumentError,
      );

      // Syntactically invalid custom datatype IRI throws FormatException.
      final invalidIriDt = RdfDatatype.xsd(_InvalidIriDatatype());
      expect(
        () => RdfReasoner.rdfsFull(datatypes: <RdfDatatype>[invalidIriDt]),
        throwsFormatException,
      );
    });
  });

  group('CUJ 1: Pipeline delta materialization & BlankNode preservation', () {
    test('enriches valid pipeline graph via materialize and materializeInto without BlankNode freshening or axiom noise', () {
      final reasoner = RdfReasoner.rdfsFull();
      final author = IriTerm.parse('https://example.org/author');
      final agent = IriTerm.parse('https://example.org/Agent');
      final pubWork = IriTerm.parse('https://example.org/PublishedWork');
      final creativeWork = IriTerm.parse('https://example.org/CreativeWork');
      final age = IriTerm.parse('https://example.org/age');
      final book1 = IriTerm.parse('https://example.org/book1');
      final rel1 = IriTerm.parse('https://example.org/rel1');
      final contributorBnode = BlankNode('contributor');
      final person1 = BlankNode('person1');
      final age042 = Literal.typed('042', Xsd.integer);

      Graph buildBatch() => Graph()
        ..add(Triple(author, Rdfs.subPropertyOf, contributorBnode))
        ..add(Triple(contributorBnode, Rdfs.domain, agent))
        ..add(Triple(pubWork, Rdfs.subClassOf, creativeWork))
        ..add(Triple(age, Rdfs.range, Xsd.integer))
        ..add(Triple(person1, author, book1))
        ..add(Triple(person1, age, age042))
        ..add(Triple(book1, Rdf.type, pubWork))
        ..add(
          Triple(rel1, Rdf.reifies, TripleTerm(Triple(person1, author, book1))),
        );

      final graph = buildBatch();
      final delta = reasoner.materialize(graph);

      expect(delta, contains(Triple(person1, Rdf.type, agent)));
      expect(delta, contains(Triple(book1, Rdf.type, creativeWork)));
      expect(delta, contains(Triple(rel1, Rdf.type, Rdfs.resource)));
      // Vocabulary tautologies are suppressed by default.
      expect(delta, isNot(contains(Triple(Rdf.type, Rdf.type, Rdf.property))));

      // Exact BlankNode heap reference and input literal lexical form are preserved.
      graph.addAll(delta);
      final personTypes = graph
          .match(subject: person1, predicate: Rdf.type)
          .map((t) => t.object)
          .toSet();
      expect(personTypes, contains(agent));
      expect(
        graph.match(subject: person1, predicate: age).single.object,
        equals(age042),
      );

      // `materializeInto(source, source)` matches `graph.addAll(delta)`.
      final inPlaceGraph = buildBatch();
      final addedCount = reasoner.materializeInto(inPlaceGraph, inPlaceGraph);
      expect(addedCount, delta.length);
      expect(inPlaceGraph.length, graph.length);

      // `materializeInto` into a target already holding one inferred triple
      // counts only newly inserted triples.
      final separateSource = buildBatch();
      final partialTarget = Graph()..add(Triple(person1, Rdf.type, agent));
      expect(
        reasoner.materializeInto(separateSource, partialTarget),
        delta.length - 1,
      );

      // `:a rdf:reifies :b` derives `:b rdf:type rdfs:Proposition` even when
      // `emitAxiomaticTriples: false`.
      final reifyGraph = Graph()
        ..add(
          Triple(
            IriTerm.parse('https://example.org/r'),
            Rdf.reifies,
            IriTerm.parse('https://example.org/propNode'),
          ),
        );
      expect(
        reasoner.materialize(reifyGraph),
        contains(
          Triple(
            IriTerm.parse('https://example.org/propNode'),
            Rdf.type,
            Rdfs.proposition,
          ),
        ),
      );

      // `simple` and `d` return empty delta on consistent graphs.
      expect(const RdfReasoner.simple().materialize(graph), isEmpty);
      expect(
        RdfReasoner.d(<RdfDatatype>[RdfDatatype.xsd(XsdDatatypes.integer)])
            .materialize(graph),
        isEmpty,
      );
    });
  });

  group('CUJ 2: Inconsistency witnesses & exception atomicity', () {
    test('detects all 4 InconsistencyWitness subtypes and leaves target untouched on materializeInto failure', () {
      final reasoner = RdfReasoner.rdfsFull();
      final s = IriTerm.parse('https://user:pass@example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final x = IriTerm.parse('https://example.org/x');
      final age = IriTerm.parse('https://example.org/age');
      final score = IriTerm.parse('https://example.org/score');

      // 1. Unasserted quoted TripleTerm containing an ill-typed integer.
      final badLit = Literal.typed('forty', Xsd.integer);
      final enclosing = Triple(s, p, TripleTerm(Triple(x, age, badLit)));
      final graphA = Graph()..add(enclosing);

      expect(reasoner.isConsistent(graphA), isFalse);
      final targetSnapshot = Graph()..add(Triple(x, Rdf.type, Rdfs.resource));
      expect(
        () => reasoner.materializeInto(graphA, targetSnapshot),
        throwsA(
          isA<InconsistentGraphException>().having(
            (e) => e.result.witnesses,
            'witnesses',
            <InconsistencyWitness>[
              IllTypedLiteralWitness(
                badLit,
                RdfDatatype.xsd(XsdDatatypes.integer),
                enclosing,
              ),
            ],
          ),
        ),
      );
      // `targetSnapshot` was NOT mutated!
      expect(targetSnapshot.length, 1);

      // Even `identical(source, target)` leaves `graphA` untouched on throw!
      expect(
        () => reasoner.materializeInto(graphA, graphA),
        throwsA(isA<InconsistentGraphException>()),
      );
      expect(graphA.length, 1);

      // 2. U+0000 in `xsd:string` is consistent under `simple` and `d({integer})`
      // yet inconsistent under `rdf` and `rdfs`!
      final nulGraph = Graph()..add(Triple(x, p, Literal.string('a\u0000b')));
      expect(const RdfReasoner.simple().isConsistent(nulGraph), isTrue);
      expect(
        const RdfReasoner.simple().checkConsistency(nulGraph).isConsistent,
        isTrue,
      );
      expect(
        RdfReasoner.d(<RdfDatatype>[RdfDatatype.xsd(XsdDatatypes.integer)])
            .isConsistent(nulGraph),
        isTrue,
      );
      expect(RdfReasoner.rdf().isConsistent(nulGraph), isFalse);
      expect(RdfReasoner.rdfs().isConsistent(nulGraph), isFalse);
      expect(RdfReasoner.rdfs().checkConsistency(Graph()).isConsistent, isTrue);

      // 3. OutOfRangeLiteralWitness (`"200"^^xsd:integer` against `xsd:byte`).
      final graphOutOfRange = Graph()
        ..add(Triple(score, Rdfs.range, Xsd.byte))
        ..add(Triple(x, score, Literal.integer(200)));
      final reportRange = reasoner.checkConsistency(graphOutOfRange);
      expect(reportRange.isConsistent, isFalse);
      expect(reportRange.witnesses, <InconsistencyWitness>[
        OutOfRangeLiteralWitness(
          Literal.integer(200),
          RdfDatatype.xsd(XsdDatatypes.byte),
        ),
      ]);

      // 4. DisjointDatatypeClashWitness across integer intervals
      // (`unsignedByte` vs `negativeInteger`), `langString` vs `xsd:string`,
      // and empty-instance `rdfs:Proposition` / `rdfs:ContainerMembershipProperty`.
      final graphIntClash = Graph()
        ..add(Triple(x, Rdf.type, Xsd.unsignedByte))
        ..add(Triple(x, Rdf.type, Xsd.negativeInteger));
      expect(reasoner.isConsistent(graphIntClash), isFalse);
      expect(
        reasoner.checkConsistency(graphIntClash).witnesses.single,
        isA<DisjointDatatypeClashWitness>(),
      );

      final graphLangClash = Graph()
        ..add(Triple(p, Rdfs.range, Xsd.string))
        ..add(Triple(x, p, Literal.langString('bonjour', 'fr')));
      expect(RdfReasoner.rdfs().isConsistent(graphLangClash), isFalse);

      final emptyPropClash = Graph()
        ..add(Triple(Rdfs.proposition, Rdfs.subClassOf, Xsd.integer))
        ..add(Triple(Rdfs.proposition, Rdfs.subClassOf, Xsd.string));
      expect(reasoner.isConsistent(emptyPropClash), isFalse);
      expect(
        reasoner.checkConsistency(emptyPropClash).witnesses,
        contains(
          DisjointDatatypeClashWitness(
            Rdfs.proposition,
            RdfDatatype.xsd(XsdDatatypes.integer),
            RdfDatatype.xsd(XsdDatatypes.string),
          ),
        ),
      );

      final emptyCmpClash = Graph()
        ..add(
          Triple(
            Rdfs.containerMembershipProperty,
            Rdfs.subClassOf,
            Xsd.integer,
          ),
        )
        ..add(
          Triple(Rdfs.containerMembershipProperty, Rdfs.subClassOf, Xsd.string),
        );
      expect(reasoner.isConsistent(emptyCmpClash), isFalse);

      // 5. IncompatibleDatatypeSubClassWitness on empty instance graph.
      final schemaClash = Graph()
        ..add(Triple(Xsd.integer, Rdfs.subClassOf, Xsd.string));
      final schemaReport = reasoner.checkConsistency(schemaClash);
      expect(schemaReport.isConsistent, isFalse);
      expect(schemaReport.witnesses, <InconsistencyWitness>[
        IncompatibleDatatypeSubClassWitness(
          RdfDatatype.xsd(XsdDatatypes.integer),
          RdfDatatype.xsd(XsdDatatypes.string),
        ),
      ]);
    });
  });

  group('CUJ 3: Entailment, TripleTerms, standardization apart & complexity caps', () {
    test('evaluates TripleTerm value equivalence, proposition witnesses, >53-bit container IRIs, and shared BlankNodes', () {
      final a1 = IriTerm.parse('https://example.org/a1');
      final p1 = IriTerm.parse('https://example.org/p1');
      final a = IriTerm.parse('https://example.org/a');
      final b = IriTerm.parse('https://example.org/b');

      // 1. Transparent literal equivalence inside TripleTerm under `d`.
      final pLit = Graph()
        ..add(
          Triple(
            a1,
            p1,
            TripleTerm(Triple(a, b, Literal.typed('042', Xsd.integer))),
          ),
        );
      final cLit = Graph()
        ..add(Triple(a1, p1, TripleTerm(Triple(a, b, Literal.integer(42)))));
      final dInt = RdfReasoner.d(<RdfDatatype>[
        RdfDatatype.xsd(XsdDatatypes.integer),
      ]);
      expect(dInt.entails(pLit, cLit), isTrue);
      expect(const RdfReasoner.simple().entails(pLit, cLit), isFalse);

      // 2. Proposition witness matching occurring TripleTerm under `rdfs`.
      final pp = BlankNode('pp');
      final cProp = Graph()
        ..add(Triple(a1, p1, pp))
        ..add(Triple(pp, Rdf.type, Rdfs.proposition));
      expect(RdfReasoner.rdfs().entails(pLit, cProp), isTrue);

      // 3. Empty-graph RDFS entailments (`rdf:_1` fallback, `rdfs14a`, `rdfD1a`).
      final cEmptyRdfs = Graph()
        ..add(Triple(Rdf.li(1), Rdfs.subPropertyOf, Rdfs.member))
        ..add(Triple(BlankNode('w'), Rdf.type, Rdfs.proposition));
      expect(RdfReasoner.rdfs().entails(Graph(), cEmptyRdfs), isTrue);
      expect(
        RdfReasoner.rdfsFull().entails(
          Graph(),
          Graph()..add(Triple(BlankNode('i'), Rdf.type, Xsd.integer)),
        ),
        isTrue,
      );

      // 4. Arbitrary-precision >53-bit container IRI vs rejected rdf:_0 / rdf:_01.
      final hugeLi = IriTerm.parse(
        '${RdfIris.namespace}_999999999999999999999999999999',
      );
      final zeroLi = IriTerm.parse('${RdfIris.namespace}_0');
      final leadZeroLi = IriTerm.parse('${RdfIris.namespace}_01');
      expect(
        RdfReasoner.rdfs().entails(
          Graph(),
          Graph()..add(Triple(hugeLi, Rdfs.subPropertyOf, Rdfs.member)),
        ),
        isTrue,
      );
      expect(
        RdfReasoner.rdfs().entails(
          Graph(),
          Graph()..add(Triple(zeroLi, Rdfs.subPropertyOf, Rdfs.member)),
        ),
        isFalse,
      );
      expect(
        RdfReasoner.rdfs().entails(
          Graph(),
          Graph()..add(Triple(leadZeroLi, Rdfs.subPropertyOf, Rdfs.member)),
        ),
        isFalse,
      );

      // 5. Standardizing apart shared BlankNode object references AND
      // many-to-one blank-node mapping.
      final sharedBn = BlankNode('shared');
      final premiseShared = Graph()
        ..add(Triple(sharedBn, p1, a))
        ..add(Triple(a1, p1, b));
      // Even though `conclusionShared` reuses `sharedBn`, existential
      // standardization maps `sharedBn` in conclusion to `a1`!
      final conclusionShared = Graph()..add(Triple(sharedBn, p1, b));
      expect(
        const RdfReasoner.simple().entails(premiseShared, conclusionShared),
        isTrue,
      );

      // Many-to-one mapping: two distinct blank nodes in conclusion match one
      // triple `(a1, p1, b)` in premise.
      final bn1 = BlankNode('x');
      final bn2 = BlankNode('y');
      final manyToOneConclusion = Graph()
        ..add(Triple(bn1, p1, b))
        ..add(Triple(bn2, p1, b));
      expect(
        const RdfReasoner.simple().entails(
          Graph()..add(Triple(a1, p1, b)),
          manyToOneConclusion,
        ),
        isTrue,
      );

      // 6. Ex falso quodlibet vs ill-typed conclusion on consistent premise.
      final inconsistentPremise = Graph()
        ..add(Triple(a1, p1, Literal.typed('bad', Xsd.integer)));
      final illTypedConclusion = Graph()
        ..add(Triple(a1, p1, Literal.typed(' 42 ', Xsd.integer)));
      expect(dInt.entails(inconsistentPremise, illTypedConclusion), isTrue);
      expect(dInt.entails(Graph(), illTypedConclusion), isFalse);
      expect(dInt.entails(pLit, Graph()), isTrue);
    });

    test('handles 10,000-deep nested TripleTerm entailment, 5,000-variable blank-node chains, and complexity limits', () {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');
      final endNode = IriTerm.parse('https://example.org/end');

      // 1. 10,000-deep nested TripleTerm entailment with blank node at leaf!
      RdfTerm deepPremiseTerm = endNode;
      RdfTerm deepConclusionTerm = BlankNode('leafVar');
      for (var i = 0; i < 10000; i++) {
        deepPremiseTerm = TripleTerm(Triple(s, p, deepPremiseTerm));
        deepConclusionTerm = TripleTerm(Triple(s, p, deepConclusionTerm));
      }
      final deepP = Graph()..add(Triple(s, p, deepPremiseTerm));
      final deepC = Graph()..add(Triple(s, p, deepConclusionTerm));
      expect(const RdfReasoner.simple().entails(deepP, deepC), isTrue);

      // 2. 5,000-variable blank-node chain in O(1) call-stack space!
      final chainPremise = Graph();
      final premiseNodes = List<BlankNode>.generate(
        5000,
        (i) => BlankNode('p$i'),
      );
      for (var i = 0; i < 4999; i++) {
        chainPremise.add(Triple(premiseNodes[i], p, premiseNodes[i + 1]));
      }
      chainPremise.add(Triple(premiseNodes[4999], p, endNode));

      final chainConclusion = Graph();
      final queryVars = List<BlankNode>.generate(5000, (i) => BlankNode('q$i'));
      for (var i = 0; i < 4999; i++) {
        chainConclusion.add(Triple(queryVars[i], p, queryVars[i + 1]));
      }
      chainConclusion.add(Triple(queryVars[4999], p, endNode));
      expect(
        const RdfReasoner.simple().entails(chainPremise, chainConclusion),
        isTrue,
      );

      // 3. Unconstrained cycle (`K_3` into `K_4`: unsatisfiable `K_4` into `K_3`
      // triggers deterministic `maxBacktrackSteps` cap on dense graph!).
      // By graph coloring, `K_5` has no homomorphism into `K_4` (`4^5` search
      // tree; with 10 vertices `K_8` into `K_7`, `7^8 = 5,764,801` exceeds 5,000!).
      final k7Premise = Graph();
      final vPrem = List<IriTerm>.generate(
        7,
        (i) => IriTerm.parse('https://example.org/v$i'),
      );
      for (var i = 0; i < 7; i++) {
        for (var j = 0; j < 7; j++) {
          if (i != j) {
            k7Premise.add(Triple(vPrem[i], p, vPrem[j]));
          }
        }
      }
      final k8Conclusion = Graph();
      final vConc = List<BlankNode>.generate(8, (i) => BlankNode('k$i'));
      for (var i = 0; i < 8; i++) {
        for (var j = 0; j < 8; j++) {
          if (i != j) {
            k8Conclusion.add(Triple(vConc[i], p, vConc[j]));
          }
        }
      }

      const cappedSimple = RdfReasoner.simple(maxBacktrackSteps: 5000);
      expect(
        () => cappedSimple.entails(k7Premise, k8Conclusion),
        throwsA(
          isA<ReasonerComplexityException>()
              .having((e) => e.limitName, 'limitName', 'maxBacktrackSteps')
              .having((e) => e.maxAllowed, 'maxAllowed', 5000)
              .having((e) => e.observed, 'observed', 5001),
        ),
      );

      // 4. `maxDerivedTuples` cap during RDFS saturation.
      final tinyRdfs = RdfReasoner.rdfs(maxDerivedTuples: 5);
      expect(
        () => tinyRdfs.materialize(Graph()),
        throwsA(
          isA<ReasonerComplexityException>().having(
            (e) => e.limitName,
            'limitName',
            'maxDerivedTuples',
          ),
        ),
      );
    });

    test('covers reflexive patterns, unconstrained cycles, and multi-variable nested TripleTerm homomorphisms', () {
      const simple = RdfReasoner.simple();
      final a = IriTerm.parse('https://example.org/a');
      final b = IriTerm.parse('https://example.org/b');
      final c = IriTerm.parse('https://example.org/c');
      final d = IriTerm.parse('https://example.org/d');
      final p = IriTerm.parse('https://example.org/p');
      final q = IriTerm.parse('https://example.org/q');
      final r = IriTerm.parse('https://example.org/r');

      final gEdge = Graph()..add(Triple(a, p, b));

      // Fast-fail: absent predicate and absent ground subject on non-ground query.
      expect(
        simple.entails(gEdge, Graph()..add(Triple(BlankNode('x'), q, b))),
        isFalse,
      );
      expect(
        simple.entails(gEdge, Graph()..add(Triple(c, p, BlankNode('x')))),
        isFalse,
      );

      // Reflexive `_:x :p _:x` pattern: fails on `a -> b`, succeeds on `a -> a`.
      final xRef = BlankNode('xRef');
      final cRef = Graph()..add(Triple(xRef, p, xRef));
      expect(simple.entails(gEdge, cRef), isFalse);
      expect(simple.entails(Graph()..add(Triple(a, p, a)), cRef), isTrue);

      // Unconstrained binary root empty intersection: `_:x :p _:y . _:y :q _:z`
      // against disjoint `:a :p :b . :c :q :d`.
      final ux = BlankNode('ux');
      final uy = BlankNode('uy');
      final uz = BlankNode('uz');
      final cDisjointPath = Graph()
        ..add(Triple(ux, p, uy))
        ..add(Triple(uy, q, uz));
      final pDisjointEdges = Graph()
        ..add(Triple(a, p, b))
        ..add(Triple(c, q, d));
      expect(simple.entails(pDisjointEdges, cDisjointPath), isFalse);

      // Triangle `_:x :p _:y . _:y :p _:z . _:z :p _:x` on DAG `a->b, b->c, a->c`
      // exercises dead-end neighbor pruning and unsatisfied cycle closure.
      final tx = BlankNode('tx');
      final ty = BlankNode('ty');
      final tz = BlankNode('tz');
      final cTriangle = Graph()
        ..add(Triple(tx, p, ty))
        ..add(Triple(ty, p, tz))
        ..add(Triple(tz, p, tx));
      final pDag = Graph()
        ..add(Triple(a, p, b))
        ..add(Triple(b, p, c))
        ..add(Triple(a, p, c));
      expect(simple.entails(pDag, cTriangle), isFalse);

      // Multi-variable non-ground top-level subject + nested TripleTerm spine:
      // Premise mixes plain objects and differing nested TripleTerms on `p`.
      final pSpine = Graph()
        ..add(Triple(a, p, d)) // non-TripleTerm object on `p`
        ..add(
          Triple(a, p, TripleTerm(Triple(b, r, c))),
        ) // wrong nested predicate `r`
        ..add(
          Triple(a, p, TripleTerm(Triple(d, q, c))),
        ) // wrong ground subject when fixed
        ..add(Triple(a, p, TripleTerm(Triple(b, q, c))))
        ..add(Triple(b, p, TripleTerm(Triple(c, q, d))))
        ..add(Triple(b, r, d)) // narrows `_:innerS` to `{b}` (size 1)
        ..add(Triple(a, q, d))
        ..add(Triple(b, q, d));

      // Case A: `_:innerS` has 1 candidate `{b}`, binding BEFORE `_:topS`
      // (`fixedTopS < 0` in dynamic spine refinement for `_:topS`!).
      final topS1 = BlankNode('topS1');
      final innerS1 = BlankNode('innerS1');
      final innerO1 = BlankNode('innerO1');
      final cSpineA = Graph()
        ..add(Triple(topS1, p, TripleTerm(Triple(innerS1, q, innerO1))))
        ..add(Triple(innerS1, r, d))
        ..add(Triple(topS1, q, d));
      expect(simple.entails(pSpine, cSpineA), isTrue);

      // Case B: `_:topS` has 1 candidate `{a}`, binding BEFORE `_:innerO`
      // (`fixedTopS >= 0` in dynamic spine refinement for `_:innerO`!), plus
      // dead-end candidate when `_:innerO` also requires `(_, r, d)` (`c` fails,
      // backtracking on spine!).
      final pSpineB = Graph()
        ..add(Triple(a, r, d)) // narrows `_:topS` to `{a}`
        ..add(Triple(a, p, TripleTerm(Triple(b, q, c))))
        ..add(Triple(a, p, TripleTerm(Triple(b, q, a))))
        ..add(Triple(a, q, d));
      final topS2 = BlankNode('topS2');
      final innerO2 = BlankNode('innerO2');
      final cSpineB = Graph()
        ..add(Triple(topS2, r, d))
        ..add(Triple(topS2, p, TripleTerm(Triple(b, q, innerO2))))
        ..add(Triple(innerO2, q, d));
      expect(simple.entails(pSpineB, cSpineB), isTrue);

      // Case C: Non-ground `_:topS :p <<( :c :r _:o )>>` where NO row matches
      // the nested predicate/subject pattern (`!matchedAnyRow` on blank topS),
      // repeated blank node inside TripleTerm (`<<(_:z :q _:z)>>`), and
      // domain intersection empty (`merged.isEmpty`).
      expect(
        simple.entails(
          pSpine,
          Graph()..add(
            Triple(
              BlankNode('sNo'),
              p,
              TripleTerm(Triple(c, r, BlankNode('oNo'))),
            ),
          ),
        ),
        isFalse,
      );
      final repVar = BlankNode('rep');
      expect(
        simple.entails(
          Graph()..add(Triple(a, p, TripleTerm(Triple(b, q, c)))),
          Graph()..add(Triple(a, p, TripleTerm(Triple(repVar, q, repVar)))),
        ),
        isFalse,
      );
      final clashVar = BlankNode('clash');
      expect(
        simple.entails(
          pSpine,
          Graph()
            ..add(Triple(clashVar, r, d)) // `{b}`
            ..add(
              Triple(a, p, TripleTerm(Triple(b, q, clashVar))),
            ), // `{c}` -> intersection `{}`!
        ),
        isFalse,
      );

      // Case D: Repeated blank node across top-level subject and nested
      // subject (`_:x :p <<( _:x :q _:y )>>`), mismatched ground leaf object
      // (`:a :p <<( _:x :q :d )>>`), and multi-variable dynamic spine
      // mismatch (`rawBuf.isEmpty` and `current.isEmpty`).
      final sharedSubjVar = BlankNode('sharedSubj');
      expect(
        simple.entails(
          Graph()..add(Triple(a, p, TripleTerm(Triple(b, q, c)))),
          Graph()..add(
            Triple(
              sharedSubjVar,
              p,
              TripleTerm(Triple(sharedSubjVar, q, BlankNode('anyO'))),
            ),
          ),
        ),
        isFalse,
      );
      expect(
        simple.entails(
          Graph()..add(Triple(a, p, TripleTerm(Triple(b, q, c)))),
          Graph()
            ..add(Triple(a, p, TripleTerm(Triple(BlankNode('anyS'), q, d)))),
        ),
        isFalse,
      );

      final eNode = IriTerm.parse('https://example.org/e');
      final fNode = IriTerm.parse('https://example.org/f');
      final pDynamicClash = Graph()
        ..add(Triple(a, p, TripleTerm(Triple(b, q, c))))
        ..add(Triple(d, p, TripleTerm(Triple(eNode, q, fNode))))
        ..add(Triple(a, r, eNode))
        ..add(Triple(d, r, b));
      final dynS = BlankNode('dynS');
      final dynU = BlankNode('dynU');
      final dynV = BlankNode('dynV');
      expect(
        simple.entails(
          pDynamicClash,
          Graph()
            ..add(Triple(dynS, r, dynU))
            ..add(Triple(dynS, p, TripleTerm(Triple(dynU, q, dynV)))),
        ),
        isFalse,
      );
    });

    test('preserves partial IL soundness and monotonicity for unrecognized conclusion literals', () {
      final rdfsDefault = RdfReasoner.rdfs();
      final rdfsFull = RdfReasoner.rdfsFull();

      final exS = IriTerm.parse('https://example.org/s');
      final exP = IriTerm.parse('https://example.org/p');
      final customDt = IriTerm.parse('https://example.org/customDt');
      final badIntLit = Literal.typed('not-an-int', Xsd.integer);
      final customLit = Literal.typed('raw', customDt);

      // 1. W3C RDF 1.2 Semantics §3 monotonicity & §5 partial-IL counterexample:
      // `xsd:integer` is unrecognized under `rdfsDefault` (`D = {xsd:string,
      // rdf:langString, rdf:dirLangString}`), so `not-an-int^^xsd:integer` in E
      // must NOT be typed `rdfs:Resource` (must match `rdfsFull`, which rejects
      // it as ill-typed).
      final premiseResourceIsClass = Graph()
        ..add(Triple(Rdfs.resource, Rdfs.subClassOf, Rdfs.rdfsClass));
      final conclusionBadIntSubClass = Graph()
        ..add(Triple(BlankNode('x'), Rdfs.subClassOf, badIntLit));
      expect(
        rdfsDefault.entails(premiseResourceIsClass, conclusionBadIntSubClass),
        isFalse,
      );
      expect(
        rdfsFull.entails(premiseResourceIsClass, conclusionBadIntSubClass),
        isFalse,
      );

      // 2. Unseen unrecognized custom literal (both direct in `_:x rdfs:subClassOf`
      // and inside single-triple / nested TripleTerms in E) and nested ground
      // TripleTerms whose inner predicate is not an `rdf:Property` must NOT
      // trigger `Grdfs14` (`rdfs:Proposition` / `rdfs:Resource`).
      final premiseWithPropClass = Graph()
        ..add(Triple(Rdfs.resource, Rdfs.subClassOf, Rdfs.rdfsClass))
        ..add(Triple(Rdfs.proposition, Rdfs.subClassOf, Rdfs.rdfsClass));
      final conclusionCustomSubClass = Graph()
        ..add(Triple(BlankNode('y'), Rdfs.subClassOf, customLit));
      final conclusionBadIntInTt = Graph()
        ..add(
          Triple(
            BlankNode('wb'),
            Rdfs.subClassOf,
            TripleTerm(Triple(exS, Rdf.type, badIntLit)),
          ),
        );
      final conclusionCustomInTt = Graph()
        ..add(
          Triple(
            BlankNode('wc'),
            Rdfs.subClassOf,
            TripleTerm(Triple(exS, Rdf.type, customLit)),
          ),
        );
      final conclusionNestedCustomInTt = Graph()
        ..add(
          Triple(
            BlankNode('wn'),
            Rdfs.subClassOf,
            TripleTerm(
              Triple(
                exS,
                Rdf.type,
                TripleTerm(Triple(exS, Rdf.type, customLit)),
              ),
            ),
          ),
        );
      final conclusionNestedNonPropInTt = Graph()
        ..add(
          Triple(
            BlankNode('wp'),
            Rdfs.subClassOf,
            TripleTerm(
              Triple(
                exS,
                Rdf.type,
                TripleTerm(
                  Triple(
                    exS,
                    IriTerm.parse('https://example.org/notAProp'),
                    exS,
                  ),
                ),
              ),
            ),
          ),
        );
      expect(
        rdfsDefault.entails(premiseResourceIsClass, conclusionCustomSubClass),
        isFalse,
      );
      expect(
        rdfsFull.entails(premiseResourceIsClass, conclusionCustomSubClass),
        isFalse,
      );
      for (final badTtConclusion in <Graph>[
        conclusionBadIntInTt,
        conclusionCustomInTt,
        conclusionNestedCustomInTt,
        conclusionNestedNonPropInTt,
      ]) {
        expect(
          rdfsDefault.entails(premiseWithPropClass, badTtConclusion),
          isFalse,
        );
        expect(
          rdfsFull.entails(premiseWithPropClass, badTtConclusion),
          isFalse,
        );
      }

      // 3. Positive controls:
      // - Unrecognized literal occurring in the *premise* S DOES denote in IR
      //   (`rdfs4` -> `rdfs:Class` via `premiseResourceIsClass` -> `rdfs10`,
      //   and qualifies `Grdfs14` when wrapped in a conclusion TripleTerm).
      final premiseWithCustom = Graph()
        ..add(Triple(Rdfs.resource, Rdfs.subClassOf, Rdfs.rdfsClass))
        ..add(Triple(Rdfs.proposition, Rdfs.subClassOf, Rdfs.rdfsClass))
        ..add(Triple(exS, exP, customLit));
      expect(
        rdfsDefault.entails(premiseWithCustom, conclusionCustomSubClass),
        isTrue,
      );
      expect(
        rdfsFull.entails(premiseWithCustom, conclusionCustomSubClass),
        isTrue,
      );
      expect(
        rdfsDefault.entails(premiseWithCustom, conclusionCustomInTt),
        isTrue,
      );
      expect(rdfsFull.entails(premiseWithCustom, conclusionCustomInTt), isTrue);
      // - Nested valid ground TripleTerm wrapping well-typed recognized literal
      //   in E DOES qualify bottom-up under `Grdfs14`.
      expect(
        rdfsDefault.entails(
          premiseWithPropClass,
          Graph()..add(
            Triple(
              BlankNode('ok'),
              Rdfs.subClassOf,
              TripleTerm(
                Triple(
                  exS,
                  Rdf.type,
                  TripleTerm(Triple(exS, Rdf.type, Literal.string('hi'))),
                ),
              ),
            ),
          ),
        ),
        isTrue,
      );
      // - Well-typed *recognized* literal in E DOES denote in IR and acquire
      //   `rdfs:Resource` -> `rdfs:Class` -> `rdfs10` reflexive `rdfs:subClassOf`.
      expect(
        rdfsDefault.entails(
          premiseResourceIsClass,
          Graph()..add(
            Triple(BlankNode('s'), Rdfs.subClassOf, Literal.string('hi')),
          ),
        ),
        isTrue,
      );
      expect(
        rdfsFull.entails(
          premiseResourceIsClass,
          Graph()
            ..add(Triple(BlankNode('i'), Rdfs.subClassOf, Literal.integer(42))),
        ),
        isTrue,
      );
    });

    test('entails existential intersections of overlapping non-subset datatypes on empty premise', () {
      final emptyPremise = Graph();
      final rdfOverlapping = RdfReasoner.rdf(
        datatypes: <RdfDatatype>[
          RdfDatatype.xsd(XsdDatatypes.byte),
          RdfDatatype.xsd(XsdDatatypes.short),
          RdfDatatype.xsd(XsdDatatypes.unsignedByte),
          RdfDatatype.xsd(XsdDatatypes.positiveInteger),
          RdfDatatype.xsd(XsdDatatypes.negativeInteger),
          RdfDatatype.xsd(XsdDatatypes.nonPositiveInteger),
          RdfDatatype.xsd(XsdDatatypes.nonNegativeInteger),
          RdfDatatype.xsd(XsdDatatypes.yearMonthDuration),
          RdfDatatype.xsd(XsdDatatypes.dayTimeDuration),
        ],
      );
      final rdfsFull = RdfReasoner.rdfsFull();

      Graph existentialTypes(List<IriTerm> datatypes) {
        final x = BlankNode('w');
        return Graph(<Triple>[
          for (final dt in datatypes) Triple(x, Rdf.type, dt),
        ]);
      }

      for (final reasoner in <RdfReasoner>[rdfOverlapping, rdfsFull]) {
        expect(
          reasoner.entails(
            emptyPremise,
            existentialTypes(<IriTerm>[Xsd.byte, Xsd.positiveInteger]),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            emptyPremise,
            existentialTypes(<IriTerm>[Xsd.byte, Xsd.unsignedByte]),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            emptyPremise,
            existentialTypes(<IriTerm>[
              Xsd.short,
              Xsd.negativeInteger,
              Xsd.nonPositiveInteger,
            ]),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            emptyPremise,
            existentialTypes(<IriTerm>[
              Xsd.nonNegativeInteger,
              Xsd.nonPositiveInteger,
            ]),
          ),
          isTrue,
        );
        expect(
          reasoner.entails(
            emptyPremise,
            existentialTypes(<IriTerm>[
              Xsd.yearMonthDuration,
              Xsd.dayTimeDuration,
            ]),
          ),
          isTrue,
        );

        // Disjoint datatype pairs must remain unentailed on `{}`.
        expect(
          reasoner.entails(
            emptyPremise,
            existentialTypes(<IriTerm>[
              Xsd.negativeInteger,
              Xsd.positiveInteger,
            ]),
          ),
          isFalse,
        );
        expect(
          reasoner.entails(
            emptyPremise,
            existentialTypes(<IriTerm>[Xsd.negativeInteger, Xsd.unsignedByte]),
          ),
          isFalse,
        );
        expect(
          reasoner.entails(
            emptyPremise,
            existentialTypes(<IriTerm>[Xsd.yearMonthDuration, Xsd.dateTime]),
          ),
          isFalse,
        );
      }

      // Downstream RDFS superclass consequences propagate from shared witnesses.
      final c1 = IriTerm.parse('https://example.org/C1');
      final c2 = IriTerm.parse('https://example.org/C2');
      final schemaPremise = Graph(<Triple>[
        Triple(Xsd.byte, Rdfs.subClassOf, c1),
        Triple(Xsd.positiveInteger, Rdfs.subClassOf, c2),
      ]);
      expect(
        rdfsFull.entails(schemaPremise, existentialTypes(<IriTerm>[c1, c2])),
        isTrue,
      );

      // `materialize(Graph())` remains empty and schema-only clashes suppress
      // synthetic witness echoes cleanly.
      expect(rdfsFull.materialize(emptyPremise), isEmpty);
      final clashRes = rdfsFull.checkConsistency(
        Graph(<Triple>[Triple(Xsd.byte, Rdfs.subClassOf, Xsd.string)]),
      );
      expect(clashRes.isConsistent, isFalse);
      expect(clashRes.witnesses, <InconsistencyWitness>[
        IncompatibleDatatypeSubClassWitness(
          RdfDatatype.xsd(XsdDatatypes.byte),
          RdfDatatype.xsd(XsdDatatypes.string),
        ),
      ]);
    });
  });
}

final class _ConflictingIntDatatype extends XsdDatatype<int> {
  _ConflictingIntDatatype()
    : super(
        iri: XsdIris.int,
        localName: 'int',
        primitiveSpace: XsdPrimitiveSpace.decimal,
        baseDatatype: XsdDatatypes.long,
      );

  @override
  bool isValidValue(Object? value) => value is int;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) => true;

  @override
  int? tryDecode(String input, [int start = 0, int? end]) => 0;

  @override
  int decode(String encoded, [int start = 0, int? end]) => 0;

  @override
  String encode(int input) => '0';

  @override
  XsdValueKey valueKey(int value) => XsdDatatypes.int.valueKey(0);
}

final class _CustomTagDatatype extends XsdDatatype<String> {
  _CustomTagDatatype()
    : super(
        iri: 'https://example.org/datatypes#tag',
        localName: 'tag',
        primitiveSpace: XsdPrimitiveSpace.string,
        baseDatatype: XsdDatatypes.string,
      );

  @override
  bool isValidValue(Object? value) => value is String && value.isNotEmpty;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) =>
      (end ?? input.length) > start;

  @override
  String? tryDecode(String input, [int start = 0, int? end]) {
    final actualEnd = end ?? input.length;
    return actualEnd > start ? input.substring(start, actualEnd) : null;
  }

  @override
  String decode(String encoded, [int start = 0, int? end]) =>
      tryDecode(encoded, start, end) ?? (throw const FormatException('empty'));

  @override
  String encode(String input) => input;

  @override
  XsdValueKey valueKey(String value) => XsdDatatypes.string.valueKey(value);
}

final class _InvalidIriDatatype extends XsdDatatype<String> {
  _InvalidIriDatatype()
    : super(
        iri: 'not a valid iri',
        localName: 'bad',
        primitiveSpace: XsdPrimitiveSpace.string,
      );

  @override
  bool isValidValue(Object? value) => value is String;

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) => true;

  @override
  String? tryDecode(String input, [int start = 0, int? end]) => '';

  @override
  String decode(String encoded, [int start = 0, int? end]) => '';

  @override
  String encode(String input) => input;

  @override
  XsdValueKey valueKey(String value) => XsdDatatypes.string.valueKey(value);
}
