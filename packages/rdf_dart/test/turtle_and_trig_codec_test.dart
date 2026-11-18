import 'dart:convert';

import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/nquads.dart';
import 'package:rdf_dart/ntriples.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/trig.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:test/test.dart';

// Dynamically constructs invalid decoder configs at runtime so `assert(...)` in
// debug builds does not fire before testing release-mode `RangeError.value`
// checks inside `convert`, `decodeInto`, and `startChunkedConversion`.
int _hideInt(int v) =>
    DateTime.fromMillisecondsSinceEpoch(0).millisecondsSinceEpoch + v;

void main() {
  group('Protégé OWL ontologies & W3C RDF 1.2 Turtle/TriG features', () {
    test('decodes Protégé OWL ontology constructs, preserves non-canonical numbers and schemed dot segments, and discards prefixes', () {
      const ontology = '''
@prefix : <#> .
@prefix owl: <http://www.w3.org/2002/07/owl#> .
@prefix rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#> .
@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .

<> a owl:Ontology ;
   rdfs:comment """Multi-line
ontology "description"."""@en ;
   rdfs:seeAlso <http://example.org/v1/../v2> .

:Sensor a owl:Class ;
   rdfs:subClassOf [
     a owl:Restriction ;
     owl:onProperty :hasState ;
     owl:oneOf ( :Idle :Sampling :Fault ) ;
   ] ;
   :offset +01 ;
   :gain .5 ;
   :scale 123.E+1 ;
   :active true .
''';

      final retrievalBase = Iri.fromUri(
        Uri.parse('https://example.org/ontologies/sensor.ttl'),
      );
      final graph = turtle.decode(ontology, baseIri: retrievalBase);

      final ontIri = IriTerm.parse('https://example.org/ontologies/sensor.ttl');
      final sensorIri = IriTerm.parse(
        'https://example.org/ontologies/sensor.ttl#Sensor',
      );

      // Schemed IRI dot segments `/v1/../v2` are preserved verbatim!
      expect(
        graph.contains(
          Triple(
            ontIri,
            Rdfs.seeAlso,
            IriTerm.parse('http://example.org/v1/../v2'),
          ),
        ),
        isTrue,
      );

      // Non-canonical numeric lexical forms preserved verbatim.
      expect(
        graph.contains(
          Triple(
            sensorIri,
            IriTerm.parse('https://example.org/ontologies/sensor.ttl#offset'),
            Literal.typed('+01', Xsd.integer),
          ),
        ),
        isTrue,
      );
      expect(
        graph.contains(
          Triple(
            sensorIri,
            IriTerm.parse('https://example.org/ontologies/sensor.ttl#gain'),
            Literal.typed('.5', Xsd.decimal),
          ),
        ),
        isTrue,
      );
      expect(
        graph.contains(
          Triple(
            sensorIri,
            IriTerm.parse('https://example.org/ontologies/sensor.ttl#scale'),
            Literal.typed('123.E+1', Xsd.double),
          ),
        ),
        isTrue,
      );

      // Round-trip via TurtleEncoder preserves graph isomorphism.
      final encoded = turtle.encode(graph);
      final redecoded = turtle.decode(encoded);
      expect(areGraphsIsomorphic(graph, redecoded), isTrue);
    });

    test('handles chained relative @base, eager @prefix resolution, baseIri override precedence, and null-base diagnostics across all 5 slots', () {
      const chainedDoc = '''
@prefix p1: <ns1/> .
@base <sub/> .
@prefix p2: <ns2/> .
p1:s p2:p <leaf> .
''';
      final decoderDefault = TurtleDecoder(
        baseIri: Iri.parse('https://default.example/root/doc.ttl'),
      );
      final gDefault = decoderDefault.convert(chainedDoc);
      expect(
        gDefault.contains(
          Triple(
            IriTerm.parse('https://default.example/root/ns1/s'),
            IriTerm.parse('https://default.example/root/sub/ns2/p'),
            IriTerm.parse('https://default.example/root/sub/leaf'),
          ),
        ),
        isTrue,
      );
      // `decoderDefault.baseIri` was not mutated by `@base <sub/> .`.
      expect(
        decoderDefault.baseIri,
        Iri.parse('https://default.example/root/doc.ttl'),
      );

      // Per-call `baseIri` on `TurtleCodec.decode` and `decodeInto` overrides
      // `decoder.baseIri`.
      final customCodec = TurtleCodec(decoder: decoderDefault);
      final gOverride = customCodec.decode(
        '<s> <p> <o> .',
        baseIri: Iri.parse('https://override.example/base/'),
      );
      expect(
        gOverride.contains(
          Triple(
            IriTerm.parse('https://override.example/base/s'),
            IriTerm.parse('https://override.example/base/p'),
            IriTerm.parse('https://override.example/base/o'),
          ),
        ),
        isTrue,
      );

      // Null `baseIri` fails across all 5 relative-IRI grammar positions.
      for (final relDoc in <String>[
        '@base <sub/> .',
        '@prefix : <#> .',
        '<s> <http://example.org/p> "x" .',
        '<http://example.org/s> <http://example.org/p> "x"^^<dt> .',
      ]) {
        expect(
          () => turtle.decode(relDoc),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              allOf(contains('@base'), contains('baseIri')),
            ),
          ),
        );
      }
      expect(
        () => trig.decode('<relGraph> { }'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('@base'), contains('baseIri')),
          ),
        ),
      );
    });

    test('reports U+FEFF BOM hint on leading "\\uFEFF@prefix" while accepting declared \\uFEFF: prefixed names', () {
      expect(
        () => turtle.decode('\uFEFF@prefix : <http://example.org/> .'),
        throwsA(
          isA<FormatException>()
              .having((e) => e.offset, 'offset', 0)
              .having((e) => e.message, 'message', contains('U+FEFF')),
        ),
      );

      final bomPfxGraph = turtle.decode(
        '@prefix \uFEFF: <http://example.org/> .\n\uFEFF:s \uFEFF:p \uFEFF:o .',
      );
      expect(bomPfxGraph.length, 1);
    });

    test('handles RDF 1.2 nested reified triples, alternating annotations, TriG BlankNode named graphs, comment-aware [] {}, and empty <g> {}', () {
      const trig12 = '''
VERSION '1.2'
PREFIX : <http://example.org/>

# Nested reified triple without leaking inner reifier to outer `<< ... >>`:
<< << :s :p :o ~ :rInner >> :q "مرحبا"@ar--rtl >> :meta :top .

# Alternating reifiers and unannotated/annotated blocks:
:a :b :c ~ :r1 {| :src :doc1 |} {| :src :doc2 |} ~ :r3 .

# Comment inside `[]` ANON graph name + empty validated `<g> {}`:
[
  # comment inside ANON!
] {
  :inAnonGraph :p :v
}

:emptyGraph {}

GRAPH _:namedBnode {
  _:namedBnode :selfRef true ;
}
''';

      final ds = trig.decode(trig12);
      expect(
        ds.containsNamedGraph(IriTerm.parse('http://example.org/emptyGraph')),
        isFalse,
      );
      expect(ds.namedGraphNames, hasLength(2)); // 2 BlankNode-named graphs

      // Encode with explicit VERSION and round-trip check dataset isomorphism!
      const versionedTrig = TrigCodec(
        encoder: TrigEncoder(version: RdfVersionProfile.rdf12),
      );
      final serialized = versionedTrig.encode(ds);
      expect(serialized, startsWith('VERSION "1.2"\n'));
      final redecoded = trig.decode(serialized);
      expect(areDatasetsIsomorphic(ds, redecoded), isTrue);

      // Also verify `preserveBlankNodeLabels: false` numbers all blank nodes
      // sequentially (`_:b0`, `_:b1`, ...) under one dataset-wide scope.
      const relabeledTrig = TrigEncoder(preserveBlankNodeLabels: false);
      final relabeledText = relabeledTrig.convert(ds);
      expect(relabeledText, isNot(contains('_:namedBnode')));
      expect(areDatasetsIsomorphic(ds, trig.decode(relabeledText)), isTrue);

      const versionedTtl = TurtleCodec(
        encoder: TurtleEncoder(version: RdfVersionProfile.rdf12),
      );
      expect(
        versionedTtl.encode(ds.defaultGraph),
        startsWith('VERSION "1.2"\n'),
      );
    });
  });

  group('Chunked stream conversion, decodeInto, stack safety & quotas', () {
    test('supports 1-byte and 2-byte split UTF-8 stream fusion and 32,768-unit batched Encoder.startChunkedConversion', () async {
      const doc = '''
@prefix : <https://example.org/ns#> .
:book :title """Hello 🌍
World"""@en--ltr .
:g1 {
  :book :rating 4.5
}
''';
      final utf8Bytes = utf8.encode(doc);

      // 1-byte chunks split every multi-byte UTF-8 sequence (`🌍`) and `\n`.
      final oneByteStream = Stream<List<int>>.fromIterable(
        utf8Bytes.map((b) => <int>[b]),
      );
      final streamedDataset = await oneByteStream
          .transform(utf8.decoder.fuse(trig.decoder))
          .single;
      expect(areDatasetsIsomorphic(streamedDataset, trig.decode(doc)), isTrue);

      // 2-byte chunks through `TurtleDecoder.startChunkedConversion` with
      // `baseIri`.
      const ttlDoc = '<#item> <#label> "😀" .';
      final ttlBytes = utf8.encode(ttlDoc);
      final twoByteChunks = <List<int>>[];
      for (var i = 0; i < ttlBytes.length; i += 2) {
        twoByteChunks.add(
          ttlBytes.sublist(
            i,
            i + 2 <= ttlBytes.length ? i + 2 : ttlBytes.length,
          ),
        );
      }
      final streamedGraph = await Stream<List<int>>.fromIterable(twoByteChunks)
          .transform(
            utf8.decoder.fuse(
              TurtleDecoder(baseIri: Iri.parse('https://example.org/doc')),
            ),
          )
          .single;
      expect(streamedGraph.length, 1);

      // `decodeInto` merges directly into `dataset.namedGraph(...)` and
      // retains prior statements if a later statement throws `FormatException`.
      final targetGraph = streamedDataset.namedGraph(
        IriTerm.parse('https://example.org/ns#g1'),
      );
      expect(
        () => turtle.decoder.decodeInto(
          '<https://example.org/ns#extra> <https://example.org/ns#p> "ok" .\n'
          'INVALID_STATEMENT',
          targetGraph,
        ),
        throwsFormatException,
      );
      expect(targetGraph.length, 2); // original + `:extra` retained

      // Chunked encoder batching (`> 32,768` code units) & single-add guard.
      final bigGraph = InMemoryGraph();
      final pred = IriTerm.parse('https://example.org/p');
      for (var i = 0; i < 800; i++) {
        bigGraph.add(
          Triple(
            IriTerm.parse('https://example.org/subject_$i'),
            pred,
            Literal.string('value_${'x' * 40}_$i'),
          ),
        );
      }
      final ttlBatches = <String>[];
      final ttlEncSink = turtle.encoder.startChunkedConversion(
        ChunkedConversionSink<String>.withCallback(ttlBatches.addAll),
      );
      ttlEncSink.add(bigGraph);
      expect(() => ttlEncSink.add(bigGraph), throwsStateError);
      ttlEncSink.close();
      expect(ttlBatches.length, greaterThan(1));
      expect(ntriples.decode(ttlBatches.join()).length, 800);

      final trigBatches = <String>[];
      final trigEncSink = trig.encoder.startChunkedConversion(
        ChunkedConversionSink<String>.withCallback(trigBatches.addAll),
      );
      trigEncSink.add(streamedDataset);
      expect(() => trigEncSink.add(streamedDataset), throwsStateError);
      trigEncSink.close();
      expect(nquads.encode(trig.decode(trigBatches.join())), isNotEmpty);
    });

    test('handles 20,000-item flat lists and 15,000-deep nested containers without StackOverflowError and enforces quotas and RangeErrors', () {
      // 20,000-item flat `( ... )` collection at `maxNestingDepth: 1`.
      final listBuf = StringBuffer('@prefix : <http://e/> .\n:s :p (');
      for (var i = 0; i < 20000; i++) {
        listBuf
          ..write(' ')
          ..write(i);
      }
      listBuf.write(' ) .');
      final listGraph = const TurtleDecoder(maxNestingDepth: 1)
          .convert(listBuf.toString());
      expect(listGraph.length, 40001);

      // 15,000-deep nested `<<( ... )>>` triple terms round-tripped through
      // `turtle` and `trig` in `O(1)` call stack.
      final deepTt = StringBuffer('<http://e/s> <http://e/p> ');
      for (var i = 0; i < 15000; i++) {
        deepTt.write('<<( <http://e/s> <http://e/p> ');
      }
      deepTt.write('"leaf"');
      for (var i = 0; i < 15000; i++) {
        deepTt.write(' )>>');
      }
      deepTt.write(' .');
      final deepGraph = turtle.decode(deepTt.toString());
      expect(deepGraph.length, 1);
      final deepEncoded = turtle.encode(deepGraph);
      expect(turtle.decode(deepEncoded).containsSameTriples(deepGraph), isTrue);

      // `maxNestingDepth == 0` rejects `[ :p :o ]` while accepting `[]` & `()`.
      const zeroDepth = TurtleDecoder(maxNestingDepth: 0);
      expect(
        zeroDepth.convert('@prefix : <http://e/> .\n[] :p () .').length,
        1,
      );
      expect(
        () => zeroDepth.convert('@prefix : <http://e/> .\n:s :p [ :q 1 ] .'),
        throwsFormatException,
      );

      // `maxInputLength`, per-IRI `maxDecodedIriLength`, and cumulative
      // `@prefix` / `@base` expansion quotas.
      expect(
        () => const TurtleDecoder(maxInputLength: 10)
            .convert('<http://example.org/s> <http://example.org/p> "12345" .'),
        throwsFormatException,
      );

      final pfx20k = 'http://example.org/${'a' * 19980}/';
      final loc15k = 'b' * 15000;
      expect(
        () => turtle.decode('@prefix p: <$pfx20k> .\np:$loc15k p:q 1 .'),
        throwsFormatException,
      );

      final base2k = 'http://example.org/${'b' * 1980}/';
      final relAmp = StringBuffer('@base <$base2k> .\n<s> <p> <o0>');
      for (var i = 1; i <= 25; i++) {
        relAmp.write(',<o$i>');
      }
      relAmp.write(' .');
      final relAmpText = relAmp.toString();
      expect(
        () =>
            TrigDecoder(maxInputLength: relAmpText.length).convert(relAmpText),
        throwsFormatException,
      );

      // Release-mode `RangeError.value` checks on invalid non-const bounds
      // (tested in release mode when `assert` is disabled; in debug mode,
      // `AssertionError` or `RangeError` is thrown on construction/use).
      expect(() {
        final d = TurtleDecoder(maxNestingDepth: _hideInt(-1));
        d.convert('');
      }, throwsA(anyOf(isA<AssertionError>(), isA<RangeError>())));
      expect(() {
        final d = TrigDecoder(maxInputLength: _hideInt(0));
        d.convert('');
      }, throwsA(anyOf(isA<AssertionError>(), isA<RangeError>())));
      expect(() {
        final d = TurtleDecoder(maxDecodedIriLength: _hideInt(0));
        d.startChunkedConversion(
          ChunkedConversionSink<Graph>.withCallback((_) {}),
        );
      }, throwsA(anyOf(isA<AssertionError>(), isA<RangeError>())));
    });
  });
}
