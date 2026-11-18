import 'dart:async';
import 'dart:convert';

import 'package:rdf_dart/isomorphism.dart';
import 'package:rdf_dart/nquads.dart';
import 'package:rdf_dart/ntriples.dart';
import 'package:rdf_dart/rdf_dart.dart';
import 'package:test/test.dart';

void main() {
  group('NTriplesCodec & NQuadsCodec synchronous round-trips', () {
    test('empty and comment-only inputs and explicit VERSION headers', () {
      expect(ntriples.decode('').isEmpty, isTrue);
      expect(
        ntriples.decode('  \t # comment only\r\n\n\r# line 3').isEmpty,
        isTrue,
      );
      expect(nquads.decode('').isEmpty, isTrue);

      expect(ntriples.encode(Graph()), equals(''));
      expect(nquads.encode(Dataset()), equals(''));

      // Explicit `version` emits `VERSION "<label>"\n` even on empty inputs.
      const vNt = NTriplesEncoder(version: RdfVersionProfile.rdf12);
      const vNq = NQuadsEncoder(version: RdfVersionProfile.rdf12Basic);
      expect(vNt.convert(Graph()), equals('VERSION "1.2"\n'));
      expect(vNq.convert(Dataset()), equals('VERSION "1.2-basic"\n'));
    });

    test('CUJ 1: canonical normalization, VERSION directives, and collision-safe blank nodes', () {
      const doc1 =
          'VERSION"1.2" # zero-space VERSION\r\n'
          r'<http://example/\u0053>  <http://example/p>  <<( <http://example/s1> <http://example/p1> _:o1 )>> .'
          '\n'
          '<http://example/s2>\t<http://example/p2>\t"مرحبا" @AR--rtl .\n';
      const doc2 =
          'VERSION "other"\n_:o1 <http://example/p3> "plain"^^<http://www.w3.org/2001/XMLSchema#string> .';

      final g1 = ntriples.decode(doc1);
      final g2 = ntriples.decode(doc2);
      expect(g1.length, 2);
      expect(g2.length, 1);

      // Blank nodes from separate decode sessions remain distinct instances.
      final combined = Graph()
        ..addAll(g1.triples)
        ..addAll(g2.triples);
      expect(combined.length, 3);

      final c14nText = ntriples.encode(combined);
      expect(
        c14nText,
        equals(
          '<http://example/S> <http://example/p> '
          '<<( <http://example/s1> <http://example/p1> _:o1 )>> .\n'
          '<http://example/s2> <http://example/p2> "مرحبا"@ar--rtl .\n'
          '_:b0 <http://example/p3> "plain" .\n',
        ),
      );
      expect(areGraphsIsomorphic(ntriples.decode(c14nText), combined), isTrue);

      // `preserveBlankNodeLabels: false` numbers all blank nodes sequentially.
      const seqEnc = NTriplesEncoder(preserveBlankNodeLabels: false);
      expect(
        seqEnc.convert(combined),
        contains('<<( <http://example/s1> <http://example/p1> _:b0 )>> .\n'),
      );
      expect(seqEnc.convert(combined), contains('_:b1 <http://example/p3>'));

      // `version: combined.minimumProfile` prepends `VERSION "1.2"\n`.
      final withVersion = NTriplesEncoder(version: combined.minimumProfile)
          .convert(combined);
      expect(withVersion, startsWith('VERSION "1.2"\n'));
    });

    test('intra-document blank-node sharing across defaultGraph, namedGraph, and TripleTerm', () {
      const nqText =
          '_:shared <http://example/p> "v1" .\n'
          '<http://example/s> <http://example/p> <<( _:shared <http://example/p> _:g )>> _:g .\n';
      final ds = nquads.decode(nqText);
      expect(ds.length, 2);
      expect(ds.namedGraphNames.length, 1);
      final graphBNode = ds.namedGraphNames.single as BlankNode;
      final defaultSubject =
          ds.defaultGraph.triples.single.subject as BlankNode;
      final namedTriple = ds.namedGraph(graphBNode).triples.single;
      final innerTriple = (namedTriple.object as TripleTerm).triple;

      expect(identical(innerTriple.subject, defaultSubject), isTrue);
      expect(identical(innerTriple.object, graphBNode), isTrue);

      expect(nquads.encode(ds), equals(nqText));
    });

    test('decodeInto and encodeTo avoid intermediate collections and handle mid-doc errors', () {
      final ds = Dataset();
      final gName = IriTerm.parse('http://example/graph1');
      final named = ds.namedGraph(gName);

      ntriples.decoder.decodeInto(
        '<http://example/s1> <http://example/p> "one" .\n',
        named,
      );
      expect(ds.length, 1);

      // Mid-document error leaves preceding valid statements in target.
      expect(
        () => ntriples.decoder.decodeInto(
          '<http://example/s2> <http://example/p> "two" .\n'
          '<http://example/s3> INVALID\n',
          named,
        ),
        throwsFormatException,
      );
      expect(named.length, 2);

      // Unmodifiable views reject `decodeInto` mutations with UnsupportedError.
      final unmodGraph = UnmodifiableGraphView(named);
      expect(
        () => ntriples.decoder.decodeInto(
          '<http://example/s4> <http://example/p> "four" .\n',
          unmodGraph,
        ),
        throwsUnsupportedError,
      );
      final unmodDataset = UnmodifiableDatasetView(ds);
      expect(
        () => nquads.decoder.decodeInto(
          '<http://example/s4> <http://example/p> "four" .\n',
          unmodDataset,
        ),
        throwsUnsupportedError,
      );

      final outBuf = StringBuffer();
      nquads.encoder.encodeTo(ds.matchQuads(), outBuf);
      expect(
        outBuf.toString(),
        equals(
          '<http://example/s1> <http://example/p> "one" <http://example/graph1> .\n'
          '<http://example/s2> <http://example/p> "two" <http://example/graph1> .\n',
        ),
      );
    });
  });

  group('Chunked stream conversion & byte-stream fusion (CUJ 2)', () {
    test('1-byte and 2-byte UTF-8 chunks split across CRLF, surrogates, UCHAR, and non-EOL tail', () async {
      const doc =
          'VERSION "1.2"\r\n'
          '<http://example/s1> <http://example/p> "emoji 😀 and \\U0001F680" <http://example/g> .\r'
          '_:b1 <http://example/p> <<( _:b1 <http://example/p> "tail" )>> .';
      final fullBytes = utf8.encode(doc);

      for (final step in <int>[1, 2, 7]) {
        final chunks = <List<int>>[];
        for (var i = 0; i < fullBytes.length; i += step) {
          final end = (i + step) < fullBytes.length
              ? (i + step)
              : fullBytes.length;
          chunks.add(fullBytes.sublist(i, end));
        }

        final streamed = await Stream<List<int>>.fromIterable(chunks)
            .transform(nquads.fuse(utf8).decoder)
            .single;

        expect(
          areDatasetsIsomorphic(streamed, nquads.decode(doc)),
          isTrue,
          reason: 'Failed at byte chunk size $step',
        );
      }
    });

    test('StringConversionSink splits UTF-16 surrogate pairs and CRLF with exact error offsets', () {
      const full =
          '<http://example/s> <http://example/p> "😀" .\r\n'
          '<https://user:secret@example.org/s> BAD_PRED <http://example/o> .';

      FormatException? syncErr;
      try {
        ntriples.decode(full);
      } on FormatException catch (e) {
        syncErr = e;
      }
      expect(syncErr, isNotNull);

      // Feed one UTF-16 code unit at a time (splitting `"😀"` high & low
      // surrogates AND splitting `\r` and `\n`, with an empty chunk between
      // `\r` and `\n`!).
      FormatException? chunkErr;
      final outGraphs = <Graph>[];
      final strSink = ntriples.decoder.startChunkedConversion(
        _CollectingSink<Graph>(outGraphs),
      );
      try {
        for (var i = 0; i < full.length; i++) {
          strSink.addSlice(full, i, i + 1, false);
          if (full.codeUnitAt(i) == 0x0D) {
            strSink.addSlice('', 0, 0, false); // empty chunk right after CR!
          }
        }
        strSink.close();
      } on FormatException catch (e) {
        chunkErr = e;
      }
      expect(chunkErr, isNotNull);
      expect(chunkErr!.offset, equals(syncErr!.offset));
      expect(chunkErr.message, equals(syncErr.message));
      expect(chunkErr.message, isNot(contains('secret')));
      expect(chunkErr.message, contains('***@example.org'));

      // Calling add after close throws StateError, and multi-line single-chunk
      // addSlice(..., isLast: true) hits zero-copy fast paths + idempotent close.
      final fastOut = <Graph>[];
      final fastSink = ntriples.decoder.startChunkedConversion(
        _CollectingSink<Graph>(fastOut),
      );
      const multiFast =
          '<http://example/s1> <http://example/p> "a" .\r\n'
          '<http://example/s2> <http://example/p> "b" .\n'
          '<http://example/s3> <http://example/p> "c" .\r'
          '<http://example/s4> <http://example/p> "d" .';
      fastSink.addSlice(multiFast, 0, multiFast.length, true);
      fastSink.close(); // idempotent after isLast: true
      expect(fastOut.single.length, 4);

      final closedSink = ntriples.decoder.startChunkedConversion(
        _CollectingSink<Graph>(<Graph>[]),
      )..close();
      expect(() => closedSink.add(''), throwsStateError);
    });

    test('Encoder.startChunkedConversion flushes >32 KB in multiple batches and enforces single add', () {
      final s = IriTerm.parse('http://example.org/subject/1');
      final p = IriTerm.parse('http://example.org/predicate/value');
      final g = Graph();
      for (var i = 0; i < 600; i++) {
        g.add(Triple(s, p, Literal.string('payload_${'x' * 60}_$i')));
      }

      final ntBatches = <String>[];
      final ntSink = ntriples.encoder.startChunkedConversion(
        _CollectingSink<String>(ntBatches),
      );
      ntSink.add(g);
      // Second `add` before `close` throws StateError.
      expect(() => ntSink.add(g), throwsStateError);
      ntSink.close();
      ntSink.close(); // idempotent
      expect(() => ntSink.add(g), throwsStateError);

      expect(ntBatches.length, greaterThan(1));
      expect(ntBatches.join(), equals(ntriples.encode(g)));

      // Symmetrical check for NQuadsEncoder chunked conversion.
      final ds = Dataset();
      ds.defaultGraph.addAll(g.triples);
      final nqBatches = <String>[];
      final nqSink = nquads.encoder.startChunkedConversion(
        _CollectingSink<String>(nqBatches),
      );
      nqSink.add(ds);
      expect(() => nqSink.add(ds), throwsStateError);
      nqSink.close();
      nqSink.close();
      expect(() => nqSink.add(ds), throwsStateError);
      expect(nqBatches.length, greaterThan(1));
      expect(nqBatches.join(), equals(nquads.encode(ds)));
    });
  });

  group('Resource bounds, stack safety, and targeted diagnostics (CUJ 3)', () {
    test(
      'depth = 15,000 iterative TripleTerm round-trip in O(1) call stack',
      () {
        const depth = 15000;
        final outerS = IriTerm.parse('http://example/outer');
        final innerS = IriTerm.parse('http://example/inner');
        final s = IriTerm.parse('http://example/s');
        final p = IriTerm.parse('http://example/p');
        RdfTerm current = TripleTerm(Triple(innerS, p, Literal.string('leaf')));
        for (var i = 1; i < depth; i++) {
          current = TripleTerm(Triple(s, p, current));
        }
        final g = Graph(<Triple>[Triple(outerS, p, current)]);

        final encoded = ntriples.encode(g);
        final decoded = ntriples.decode(encoded);
        expect(decoded.containsSameTriples(g), isTrue);
      },
    );

    test('maxTripleTermDepth, maxLineLength, and RangeError parameter guards', () {
      const nested1 =
          '<http://example/s> <http://example/p> <<( <http://example/s> <http://example/p> "v" )>> .';
      const nested2 =
          '<http://example/s> <http://example/p> <<( <http://example/s> <http://example/p> <<( <http://example/s> <http://example/p> "v" )>> )>> .';

      const noTripleTerms = NTriplesDecoder(maxTripleTermDepth: 0);
      expect(() => noTripleTerms.convert(nested1), throwsFormatException);

      const depth1Only = NTriplesDecoder(maxTripleTermDepth: 1);
      expect(depth1Only.convert(nested1).length, 1);
      expect(() => depth1Only.convert(nested2), throwsFormatException);

      const shortLine = NQuadsDecoder(maxLineLength: 20);
      expect(
        () =>
            shortLine.convert('<http://example/s> <http://example/p> "long" .'),
        throwsFormatException,
      );
      // Chunked maxLineLength fails both with empty `_pending` and non-empty `_pending`.
      final sink1 = shortLine.startChunkedConversion(
        _CollectingSink<Dataset>(<Dataset>[]),
      );
      expect(
        () => sink1.add('<http://example/s> <http://example/p> "long" .'),
        throwsFormatException,
      );
      final sink2 = shortLine.startChunkedConversion(
        _CollectingSink<Dataset>(<Dataset>[]),
      );
      sink2.add('<http://ex');
      expect(
        () => sink2.add('ample/s> <http://example/p> .'),
        throwsFormatException,
      );

      // Invalid constructor parameters fail via assert (debug) or RangeError (release).
      int negDepth() => -1;
      int zeroLen() => 0;
      expect(
        () => NTriplesDecoder(maxTripleTermDepth: negDepth()).convert(''),
        throwsA(anyOf(isA<AssertionError>(), isA<RangeError>())),
      );
      expect(
        () => NTriplesDecoder(maxLineLength: zeroLen()).convert(''),
        throwsA(anyOf(isA<AssertionError>(), isA<RangeError>())),
      );
      expect(
        () => NQuadsDecoder(maxTripleTermDepth: negDepth()).convert(''),
        throwsA(anyOf(isA<AssertionError>(), isA<RangeError>())),
      );
      expect(
        () => NQuadsDecoder(maxLineLength: zeroLen()).convert(''),
        throwsA(anyOf(isA<AssertionError>(), isA<RangeError>())),
      );
    });

    test('targeted diagnostics for unpaired surrogates and foreign constructs', () {
      // Unpaired surrogate inside `#` comment is still rejected!
      final badComment =
          '# comment with unpaired ${String.fromCharCode(0xD800)}\n';
      expect(() => ntriples.decode(badComment), throwsFormatException);

      final invalidCases = <String, String>{
        '@prefix ex: <http://example/> .': '@prefix',
        '@base <http://example/> .': '@base',
        '@version "1.2" .': '@version',
        'version "1.2"': 'uppercase "VERSION"',
        'PREFIX ex: <http://example/>': 'SPARQL "PREFIX"',
        'BASE <http://example/>': 'SPARQL "BASE"',
        'VERSION2 "1.2"': 'VERSION',
        'VERSION': 'Missing version specifier',
        "VERSION '1.2'": 'double-quoted',
        'VERSION <http://example/>': 'not <IRIREF>',
        'VERSION 1.2': 'double-quoted',
        'VERSION """1.2"""': 'Triple-quoted',
        'VERSION "1.2" .': 'Trailing "."',
        'VERSION "1.2" extra': 'Unexpected token after VERSION',
        '<<( <http://e/s> <http://e/p> <http://e/o> )>> <http://e/p> <http://e/o> .':
            'only permitted in object position',
        '<< <http://e/s> <http://e/p> <http://e/o> >> <http://e/p> <http://e/o> .':
            'Reified triple syntax',
        '<http://e/s> _:p <http://e/o> .': 'Blank nodes are not permitted',
        '<http://e/s> a <http://e/o> .': 'Predicate shorthand "a"',
        "<http://e/s> <http://e/p> 'lit' .": 'Single-quoted',
        "<http://e/s> <http://e/p> '''lit''' .": 'Triple-quoted',
        '<http://e/s> <http://e/p> """lit""" .': 'Triple-quoted',
        '<http://e/s> <http://e/p> 42 .': 'numeric',
        '<http://e/s> <http://e/p> true .': 'boolean',
        '<http://e/s> <http://e/p> [ <http://e/p> <http://e/o> ] .': '[...]',
        '<http://e/s> <http://e/p> ( <http://e/o> ) .': '(...)',
        '<http://e/s> <http://e/p> <http://e/o> ; <http://e/p2> <http://e/o2> .':
            ';',
        '<http://e/s> <http://e/p> <http://e/o> , <http://e/o2> .': ',',
        '<http://e/s> <http://e/p> <http://e/o> {| <http://e/q> "v" |} .':
            '{| ... |}',
        '<http://e/s> <http://e/p> <http://e/o> . {| <http://e/q> "v" |}':
            '{| ... |}',
        '<http://e/s> <http://e/p> <http://e/o> . <http://e/s2> <http://e/p> <http://e/o> .':
            'line break',
        '_:abc:def <http://e/p> <http://e/o> .': '":"',
        '<http://e/s> <http://e/p> <<( <http://e/s> <http://e/p> <http://e/o> {| <http://e/q> "v" |} )>> .':
            '{| ... |}',
        '<http://e/s> <http://e/p> <<( <http://e/s> <http://e/p> _:a:b )>> .':
            '":"',
        '<http://e/s> <http://e/p> <<( <http://e/s> <http://e/p> <http://e/o>':
            ')>>',
        '<http://e/s>': 'expected predicate',
        '<http://e/s> <http://e/p>': 'expected object',
        '<http://e/s> <http://e/p> <<( ': 'expected tripleTerm subject',
        '<http://e/s> <http://e/p> <http://e/o>': 'Expected terminating "."',
        '<http://e/s> <http://e/p> <http://e/o> extra':
            'Expected terminating "."',
        '<http://e/s> <http://e/p> _:o:bad .': '":"',
      };

      invalidCases.forEach((input, expectedSnippet) {
        expect(
          () => ntriples.decode(input),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains(expectedSnippet),
            ),
          ),
          reason: 'Input: $input',
        );
      });

      // N-Quads specific negative cases: literal graph label & 5th term.
      expect(
        () => nquads.decode('<http://e/s> <http://e/p> "o" "graph" .'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Graph label in N-Quads'),
          ),
        ),
      );
      expect(
        () => nquads.decode(
          '<http://e/s> <http://e/p> <http://e/o> <http://e/g> <http://e/extra> .',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('at most four terms'),
          ),
        ),
      );
    });
  });
}

final class _CollectingSink<T> implements Sink<T> {
  final List<T> items;
  bool closed = false;

  _CollectingSink(this.items);

  @override
  void add(T data) {
    items.add(data);
  }

  @override
  void close() {
    closed = true;
  }
}
