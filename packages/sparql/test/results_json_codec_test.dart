import 'dart:convert';
import 'dart:typed_data';

import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/results_json.dart';
import 'package:test/test.dart';

String _buildNestedTripleJson(int depth) {
  final buf = StringBuffer(
    '{"head":{"vars":["t"]},"results":{"bindings":[{"t":',
  );
  for (var i = 0; i < depth; i++) {
    buf.write(
      '{"type":"triple","value":{'
      '"subject":{"type":"uri","value":"https://example.org/s"},'
      '"predicate":{"type":"uri","value":"https://example.org/p"},'
      '"object":',
    );
  }
  buf.write('{"type":"literal","value":"leaf"}');
  for (var i = 0; i < depth; i++) {
    buf.write('}}');
  }
  buf.write('}]}}');
  return buf.toString();
}

RdfTerm _buildNestedTripleTerm(int depth) {
  final s = IriTerm.parse('https://example.org/s');
  final p = IriTerm.parse('https://example.org/p');
  RdfTerm current = Literal.string('leaf');
  for (var i = 0; i < depth; i++) {
    current = TripleTerm.from(s, p, current);
  }
  return current;
}

void main() {
  group('SparqlJsonResultsCodec SELECT and ASK round-trips', () {
    test('round-trips ASK boolean results with and without head metadata', () {
      final simpleTrue = SparqlAskResult(true);
      final encodedTrue = sparqlJsonResults.encode(simpleTrue);
      expect(encodedTrue, '{"head":{},"boolean":true}');
      expect(sparqlJsonResults.decode(encodedTrue), equals(simpleTrue));

      final withMeta = SparqlAskResult(
        false,
        links: const <String>['https://example.org/meta', 'rel/meta.rdf'],
        version: '1.2',
      );
      final encodedMeta = sparqlJsonResults.encode(withMeta);
      final decodedMeta = sparqlJsonResults.decodeUtf8(
        Uint8List.fromList(utf8.encode(encodedMeta)),
      );
      expect(decodedMeta, equals(withMeta));
    });

    test('round-trips 0-variable SELECT results and control/supplementary characters', () {
      final zeroVar = SparqlSelectResults(
        variables: const <String>[],
        bindings: const <Map<String, RdfTerm>>[
          <String, RdfTerm>{},
          <String, RdfTerm>{},
        ],
      );
      final encodedZero = sparqlJsonResults.encode(zeroVar);
      final decodedZero =
          sparqlJsonResults.decode(encodedZero) as SparqlSelectResults;
      expect(decodedZero, equals(zeroVar));
      expect(
        identical(decodedZero.bindings[0], decodedZero.bindings[1]),
        isTrue,
      );

      final specialLit = Literal.string(
        'line1\nline2\t"quoted"\\slash\b\f\r\u0000\u001F\u{1F680}',
      );
      final rich = SparqlSelectResults(
        variables: const <String>['iri', 'lit', 'dirLit', 'num', 'unbound'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{
            'iri': IriTerm.parse('https://example.org/item#1'),
            'lit': specialLit,
            'dirLit': Literal.langString('مرحبا', 'ar-EG', BaseDirection.rtl),
            'num': Literal.integer(42),
          },
          const <String, RdfTerm>{},
        ],
        links: const <String>['https://example.org/link'],
        version: '1.2',
      );

      final jsonStr = sparqlJsonResults.encode(rich);
      // Plain xsd:string and language-tagged literals omit "datatype" per SRJ §3.2.2:
      expect(jsonStr, isNot(contains(XsdIris.string)));
      expect(jsonStr, isNot(contains(RdfIris.dirLangString)));
      expect(jsonStr, contains('"its:dir":"rtl"'));

      final decodedFromUtf8 = sparqlJsonResults.decodeUtf8(
        Uint8List.fromList(utf8.encode(jsonStr)),
      );
      expect(decodedFromUtf8, equals(rich));
    });

    test('preserves document-scoped BlankNode identity across rows and nested TripleTerms while isolating separate documents', () {
      const srj = '''
      {
        "head": { "vars": ["s", "o"] },
        "results": {
          "bindings": [
            {
              "s": { "type": "bnode", "value": "bc_0_b0_blank-node" },
              "o": {
                "type": "triple",
                "value": {
                  "subject": { "type": "bnode", "value": "bc_0_b0_blank-node" },
                  "predicate": { "type": "uri", "value": "https://example.org/p" },
                  "object": { "type": "bnode", "value": "b_inner" }
                }
              }
            },
            {
              "s": { "type": "bnode", "value": "b_inner" }
            }
          ]
        }
      }
      ''';

      final doc1 = sparqlJsonResults.decode(srj) as SparqlSelectResults;
      final doc2 = sparqlJsonResults.decode(srj) as SparqlSelectResults;

      final row0Bnode = doc1.bindings[0]['s']! as BlankNode;
      final row0Triple = doc1.bindings[0]['o']! as TripleTerm;
      final row1Bnode = doc1.bindings[1]['s']! as BlankNode;

      expect(row0Bnode.debugLabel, 'bc_0_b0_blank-node');
      expect(identical(row0Bnode, row0Triple.subject), isTrue);
      expect(identical(row0Triple.object, row1Bnode), isTrue);

      // Cross-document isolation:
      final doc2Bnode = doc2.bindings[0]['s']! as BlankNode;
      expect(identical(row0Bnode, doc2Bnode), isFalse);

      // Re-encoding preserves unclaimed debugLabel and avoids label collisions:
      final reencoded = sparqlJsonResults.encode(doc1);
      expect(reencoded, contains('"bc_0_b0_blank-node"'));
      expect(reencoded, contains('"b_inner"'));

      final unlabeled = BlankNode(); // claims "b0"
      final collidingB0 = BlankNode('b0'); // must fall back to "b1"
      final duplicateB0 = BlankNode('custom');
      final duplicateB0Second = BlankNode('custom'); // falls back to "b2"
      final badSurrogateLabel = BlankNode('bad${String.fromCharCode(0xD800)}');
      final collisionResults = SparqlSelectResults(
        variables: const <String>['n'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'n': unlabeled},
          <String, RdfTerm>{'n': collidingB0},
          <String, RdfTerm>{'n': duplicateB0},
          <String, RdfTerm>{'n': duplicateB0Second},
          <String, RdfTerm>{'n': badSurrogateLabel},
          <String, RdfTerm>{'n': unlabeled},
        ],
      );

      final encodedCollisions = sparqlJsonResults.encode(collisionResults);
      final decodedCollisions =
          sparqlJsonResults.decode(encodedCollisions) as SparqlSelectResults;
      final seenNodes = <BlankNode>{
        for (var i = 0; i < 5; i++)
          decodedCollisions.bindings[i]['n']! as BlankNode,
      };
      expect(seenNodes.length, 5);
      expect(
        identical(
          decodedCollisions.bindings[0]['n'],
          decodedCollisions.bindings[5]['n'],
        ),
        isTrue,
      );
    });
  });

  group(
    'SRJ §2–§4 validation matrix and RFC 6901 JSON Pointer diagnostics',
    () {
      test(
        'validates the 4-case literal xml:lang / its:dir / datatype matrix',
        () {
          // Valid explicit datatype matches (xsd:string, rdf:langString, rdf:dirLangString):
          const validExplicitDatatypes = '''
      {
        "head": { "vars": ["v"] },
        "results": {
          "bindings": [
            { "v": { "type": "literal", "value": "s", "datatype": "http://www.w3.org/2001/XMLSchema#string" } },
            { "v": { "type": "literal", "value": "fr", "xml:lang": "fr", "datatype": "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString" } },
            { "v": { "type": "literal", "value": "ar", "xml:lang": "ar", "its:dir": "rtl", "datatype": "http://www.w3.org/1999/02/22-rdf-syntax-ns#dirLangString" } }
          ]
        }
      }
      ''';
          final decoded = sparqlJsonResults.decode(
            validExplicitDatatypes,
          ) as SparqlSelectResults;
          expect(decoded.bindings[0]['v'], Literal.string('s'));
          expect(decoded.bindings[1]['v'], Literal.langString('fr', 'fr'));
          expect(
            decoded.bindings[2]['v'],
            Literal.langString('ar', 'ar', BaseDirection.rtl),
          );

          void expectPointerFailure(String jsonBody, String expectedPointer) {
            expect(
              () => sparqlJsonResults.decode(jsonBody),
              throwsA(
                isA<FormatException>().having(
                  (e) => e.message,
                  'message',
                  contains(expectedPointer),
                ),
              ),
            );
          }

          // its:dir without xml:lang:
          expectPointerFailure(
            '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"x","its:dir":"ltr"}}]}}',
            '/results/bindings/0/v/its:dir',
          );
          // Invalid its:dir value ("LTR" uppercase):
          expectPointerFailure(
            '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"x","xml:lang":"en","its:dir":"LTR"}}]}}',
            '/results/bindings/0/v/its:dir',
          );
          // Invalid BCP 47 xml:lang:
          expectPointerFailure(
            '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"x","xml:lang":"123_bad"}}]}}',
            '/results/bindings/0/v/xml:lang',
          );
          // xml:lang without its:dir + wrong datatype:
          expectPointerFailure(
            '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"x","xml:lang":"en","datatype":"http://www.w3.org/1999/02/22-rdf-syntax-ns#dirLangString"}}]}}',
            '/results/bindings/0/v/datatype',
          );
          // xml:lang + its:dir + wrong datatype:
          expectPointerFailure(
            '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"x","xml:lang":"en","its:dir":"ltr","datatype":"http://www.w3.org/1999/02/22-rdf-syntax-ns#langString"}}]}}',
            '/results/bindings/0/v/datatype',
          );
          // Plain literal with rdf:langString / rdf:dirLangString:
          expectPointerFailure(
            '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"x","datatype":"http://www.w3.org/1999/02/22-rdf-syntax-ns#langString"}}]}}',
            '/results/bindings/0/v/datatype',
          );
          expectPointerFailure(
            '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"x","datatype":"http://www.w3.org/1999/02/22-rdf-syntax-ns#dirLangString"}}]}}',
            '/results/bindings/0/v/datatype',
          );
          // Invalid datatype IRI:
          expectPointerFailure(
            '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"x","datatype":"http://bad iri"}}]}}',
            '/results/bindings/0/v/datatype',
          );
        },
      );

      test('tolerates vendor extensions on root/head/results while rejecting invalid ASK/SELECT structures, extra term keys, and surrogates', () {
        const withVendorExtensions = '''
      {
        "head": { "vars": ["x"], "x-vendor-head": 123 },
        "results": { "bindings": [], "x-vendor-results": true },
        "x-vendor-root": "ok"
      }
      ''';
        final parsedExt = sparqlJsonResults.decode(
          withVendorExtensions,
        ) as SparqlSelectResults;
        expect(parsedExt.variables, const <String>['x']);
        expect(parsedExt.bindings, isEmpty);

        void expectPointerFailure(String jsonBody, String expectedPointer) {
          expect(
            () => sparqlJsonResults.decode(jsonBody),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                'message',
                contains(expectedPointer),
              ),
            ),
          );
        }

        // Root & head errors:
        expectPointerFailure('[]', '/');
        expectPointerFailure('{"boolean":true}', '/');
        expectPointerFailure(
          '{"head":{},"boolean":true,"results":{"bindings":[]}}',
          '/',
        );
        expectPointerFailure('{"head":{}}', '/');
        expectPointerFailure(
          '{"head":{"vars":[]},"boolean":true}',
          '/head/vars',
        );
        expectPointerFailure('{"head":{},"boolean":"yes"}', '/boolean');

        // Variable errors (?sigil, $sigil, empty, duplicate):
        expectPointerFailure(
          '{"head":{"vars":["?s"]},"results":{"bindings":[]}}',
          '/head/vars/0',
        );
        expectPointerFailure(
          r'{"head":{"vars":["$s"]},"results":{"bindings":[]}}',
          '/head/vars/0',
        );
        expectPointerFailure(
          '{"head":{"vars":[""]},"results":{"bindings":[]}}',
          '/head/vars/0',
        );
        expectPointerFailure(
          '{"head":{"vars":["s","s"]},"results":{"bindings":[]}}',
          '/head/vars/1',
        );

        // Undeclared binding variable with RFC 6901 '~' -> '~0', '/' -> '~1', and Bidi_Control redaction:
        expect(
          () => sparqlJsonResults.decode(
            '{"head":{"vars":["s"]},"results":{"bindings":[{"a/b~c\\u202E":{"type":"literal","value":"x"}}]}}',
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains(r'/results/bindings/0/a~1b~0c\u202E'),
                isNot(contains('\u202E')),
              ),
            ),
          ),
        );

        // Extra keys on uri, bnode, literal, triple, and triple.value:
        expectPointerFailure(
          '{"head":{"vars":["s"]},"results":{"bindings":[{"s":{"type":"uri","value":"https://example.org/a","xml:lang":"en"}}]}}',
          '/results/bindings/0/s/xml:lang',
        );
        expectPointerFailure(
          '{"head":{"vars":["s"]},"results":{"bindings":[{"s":{"type":"bnode","value":"b0","datatype":"https://example.org/dt"}}]}}',
          '/results/bindings/0/s/datatype',
        );
        expectPointerFailure(
          '{"head":{"vars":["s"]},"results":{"bindings":[{"s":{"type":"literal","value":"v","extra":1}}]}}',
          '/results/bindings/0/s/extra',
        );
        expectPointerFailure(
          '{"head":{"vars":["o"]},"results":{"bindings":[{"o":{"type":"triple","xml:lang":"en","value":{"subject":{"type":"uri","value":"https://example.org/s"},"predicate":{"type":"uri","value":"https://example.org/p"},"object":{"type":"literal","value":"v"}}}}]}}',
          '/results/bindings/0/o/xml:lang',
        );

        // Invalid triple subject (literal) and predicate (bnode) pointers:
        expectPointerFailure(
          '{"head":{"vars":["o"]},"results":{"bindings":[{"o":{"type":"triple","value":{"subject":{"type":"literal","value":"bad"},"predicate":{"type":"uri","value":"https://example.org/p"},"object":{"type":"literal","value":"v"}}}}]}}',
          '/results/bindings/0/o/value/subject',
        );
        expectPointerFailure(
          '{"head":{"vars":["o"]},"results":{"bindings":[{"o":{"type":"triple","value":{"subject":{"type":"uri","value":"https://example.org/s"},"predicate":{"type":"bnode","value":"b0"},"object":{"type":"literal","value":"v"}}}}]}}',
          '/results/bindings/0/o/value/predicate',
        );

        // Unpaired UTF-16 surrogates (\uD800) rejected across head and terms:
        expectPointerFailure(
          r'{"head":{"vars":["v\uD800"]},"results":{"bindings":[]}}',
          '/head/vars/0',
        );
        expectPointerFailure(
          r'{"head":{"link":["https://example.org/\uD800"]},"boolean":true}',
          '/head/link/0',
        );
        expectPointerFailure(
          r'{"head":{"version":"1.2\uD800"},"boolean":true}',
          '/head/version',
        );
        expectPointerFailure(
          r'{"head":{"vars":["s"]},"results":{"bindings":[{"s":{"type":"bnode","value":"b\uD800"}}]}}',
          '/results/bindings/0/s/value',
        );
        expectPointerFailure(
          r'{"head":{"vars":["s"]},"results":{"bindings":[{"s":{"type":"literal","value":"v\uD800"}}]}}',
          '/results/bindings/0/s/value',
        );

        // Invalid UTF-8 byte sequence in decodeUtf8:
        expect(
          () => sparqlJsonResults.decodeUtf8(
            Uint8List.fromList(const <int>[0xFF, 0xFE]),
          ),
          throwsFormatException,
        );
      });
    },
  );

  group('Resource bounds (maxJsonDepth, maxTripleTermDepth, maxSelectCells, RangeError)', () {
    test('enforces maxJsonDepth before json.decoder, ignores quoted brackets, and clamps unmatched ]', () {
      final deepBrackets = '${'[' * 1025}${']' * 1025}';
      expect(
        () => sparqlJsonResults.decode(deepBrackets),
        throwsFormatException,
      );
      expect(
        () => sparqlJsonResults.decodeUtf8(
          Uint8List.fromList(utf8.encode(deepBrackets)),
        ),
        throwsFormatException,
      );

      // Unmatched leading closing brackets clamp at 0 instead of going negative:
      final leadingClosingBypassAttempt =
          '${']' * 2000}${'[' * 1025}${']' * 1025}';
      expect(
        () => sparqlJsonResults.decode(leadingClosingBypassAttempt),
        throwsFormatException,
      );
      expect(
        () => sparqlJsonResults.decodeUtf8(
          Uint8List.fromList(utf8.encode(leadingClosingBypassAttempt)),
        ),
        throwsFormatException,
      );

      // 2,000 '[' inside a JSON string literal with \" and \\ escapes do NOT count toward container depth:
      final bracketsInsideString =
          '{"head":{"vars":["v"]},"results":{"bindings":[{"v":{"type":"literal","value":"\\\\\\"${'[' * 2000}"}}]}}';
      final decoded =
          sparqlJsonResults.decode(bracketsInsideString) as SparqlSelectResults;
      expect(
        (decoded.bindings.single['v']! as Literal).lexicalForm,
        '\\"${'[' * 2000}',
      );
    });

    test('round-trips 256-deep TripleTerms and rejects 257-deep TripleTerms on both decode and encode', () {
      final term256 = _buildNestedTripleTerm(256);
      final doc256 = SparqlSelectResults(
        variables: const <String>['t'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'t': term256},
        ],
      );
      final encoded256 = sparqlJsonResults.encode(doc256);
      final decoded256 = sparqlJsonResults.decodeUtf8(
        Uint8List.fromList(utf8.encode(encoded256)),
      );
      expect(decoded256, equals(doc256));

      final json257 = _buildNestedTripleJson(257);
      expect(() => sparqlJsonResults.decode(json257), throwsFormatException);

      final doc257 = SparqlSelectResults(
        variables: const <String>['t'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'t': _buildNestedTripleTerm(257)},
        ],
      );
      expect(() => sparqlJsonResults.encode(doc257), throwsFormatException);
    });

    test('enforces maxSelectCells on wide-sparse and empty-row floods', () {
      const capped = SparqlJsonResultsCodec(maxSelectCells: 50);

      // 50 empty '{}' rows succeed (charging 1 per empty row) and share a single SparqlSolution:
      final fiftyEmpty =
          '{"head":{"vars":["a","b","c"]},"results":{"bindings":[${List<String>.filled(50, '{}').join(',')}]}}';
      final ok = capped.decode(fiftyEmpty) as SparqlSelectResults;
      expect(ok.length, 50);
      expect(identical(ok.bindings.first, ok.bindings.last), isTrue);

      // 51 empty '{}' rows exceed maxSelectCells (50):
      final fiftyOneEmpty =
          '{"head":{"vars":["a","b","c"]},"results":{"bindings":[${List<String>.filled(51, '{}').join(',')}]}}';
      expect(() => capped.decode(fiftyOneEmpty), throwsFormatException);

      // Wide sparse non-empty rows: 20 columns * 3 rows = 60 > 50 cells:
      final vars20 = List<String>.generate(20, (i) => '"v$i"').join(',');
      final rowNonEmpty = '{"v0":{"type":"literal","value":"1"}}';
      final wideSparse =
          '{"head":{"vars":[$vars20]},"results":{"bindings":[$rowNonEmpty,$rowNonEmpty,$rowNonEmpty]}}';
      expect(() => capped.decode(wideSparse), throwsFormatException);
    });

    test('throws RangeError deterministically when any bound is <= 0', () {
      final validDoc = SparqlAskResult(true);
      const validJson = '{"head":{},"boolean":true}';
      final validBytes = Uint8List.fromList(utf8.encode(validJson));

      for (final badCodec in const <SparqlJsonResultsCodec>[
        SparqlJsonResultsCodec(maxJsonDepth: 0),
        SparqlJsonResultsCodec(maxJsonDepth: -1),
        SparqlJsonResultsCodec(maxTripleTermDepth: 0),
        SparqlJsonResultsCodec(maxSelectCells: 0),
      ]) {
        expect(() => badCodec.decoder, throwsRangeError);
        expect(() => badCodec.encoder, throwsRangeError);
        expect(() => badCodec.decode(validJson), throwsRangeError);
        expect(() => badCodec.encode(validDoc), throwsRangeError);
        expect(() => badCodec.decodeUtf8(validBytes), throwsRangeError);
      }

      const badDecoder = SparqlJsonResultsDecoder(maxJsonDepth: 0);
      expect(() => badDecoder.convert(validJson), throwsRangeError);
      expect(() => badDecoder.convertUtf8(validBytes), throwsRangeError);

      const badEncoder = SparqlJsonResultsEncoder(maxTripleTermDepth: 0);
      expect(() => badEncoder.convert(validDoc), throwsRangeError);
    });

    test('normalizes xml:lang to lowercase regardless of original case or graph insertion order', () {
      final s = IriTerm.parse('https://example.org/s');
      final p = IriTerm.parse('https://example.org/p');

      final directDoc = SparqlSelectResults(
        variables: const <String>['lang', 'dir', 'nested'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{
            'lang': Literal.langString('chat', 'FR-CA'),
            'dir': Literal.langString('chat', 'FR-CA', BaseDirection.ltr),
            'nested': TripleTerm.from(
              s,
              p,
              Literal.langString('chat', 'EN-US', BaseDirection.rtl),
            ),
          },
        ],
      );
      final encoded = sparqlJsonResults.encode(directDoc);
      expect(encoded, contains('"xml:lang":"fr-ca"'));
      expect(encoded, contains('"xml:lang":"en-us","its:dir":"rtl"'));
      expect(encoded, isNot(contains('FR-CA')));
      expect(encoded, isNot(contains('EN-US')));

      final gUpperFirst = InMemoryGraph(<Triple>[
        Triple(s, p, Literal.langString('chat', 'FR')),
        Triple(s, p, Literal.langString('chat', 'fr')),
      ]);
      final gLowerFirst = InMemoryGraph(<Triple>[
        Triple(s, p, Literal.langString('chat', 'fr')),
        Triple(s, p, Literal.langString('chat', 'FR')),
      ]);
      final jsonUpper = sparqlJsonResults.encode(
        SparqlSelectResults(
          variables: const <String>['o'],
          bindings: <Map<String, RdfTerm>>[
            <String, RdfTerm>{'o': gUpperFirst.triples.single.object},
          ],
        ),
      );
      final jsonLower = sparqlJsonResults.encode(
        SparqlSelectResults(
          variables: const <String>['o'],
          bindings: <Map<String, RdfTerm>>[
            <String, RdfTerm>{'o': gLowerFirst.triples.single.object},
          ],
        ),
      );
      expect(jsonUpper, equals(jsonLower));
      expect(jsonUpper, contains('"xml:lang":"fr"'));
    });
  });
}
