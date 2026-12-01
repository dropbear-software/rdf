import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp.dart' as gsp;
import 'package:sparql/gsp_client.dart' as gsp_client;
import 'package:sparql/gsp_server.dart' as gsp_server;
import 'package:sparql/sparql.dart';
import 'package:test/test.dart';

final class _FakeQueryExecutor implements SparqlQueryExecutor {
  bool closed = false;

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
  }) async => SparqlSelectResults(
    variables: const <String>['x'],
    bindings: <Map<String, RdfTerm>>[
      <String, RdfTerm>{'x': Literal.string(query)},
    ],
  );

  @override
  Future<bool> ask(String query, {SparqlQueryDataset? dataset}) async =>
      dataset?.isNotEmpty ?? false;

  @override
  Future<Graph> construct(String query, {SparqlQueryDataset? dataset}) async =>
      Graph().asUnmodifiable();

  @override
  Future<Graph> describe(String query, {SparqlQueryDataset? dataset}) async =>
      Graph().asUnmodifiable();

  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
  }) async => SparqlAskResult(true);

  @override
  Future<void> close() async {
    closed = true;
  }
}

final class _FakeUpdateExecutor implements SparqlUpdateExecutor {
  String? lastUpdate;
  SparqlUpdateDataset? lastDataset;
  bool closed = false;

  @override
  Future<void> update(String update, {SparqlUpdateDataset? dataset}) async {
    lastUpdate = update;
    lastDataset = dataset;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  final sIri = IriTerm.parse('https://example.org/s');
  final pIri = IriTerm.parse('https://example.org/p');
  final oLit = Literal.string('hello');

  group('SparqlSelectResults and slot-indexed SparqlSolution', () {
    test('supports 0-variable projections and shared empty-row sentinel', () {
      final results = SparqlSelectResults(
        variables: const <String>[],
        bindings: const <Map<String, RdfTerm>>[
          <String, RdfTerm>{},
          <String, RdfTerm>{},
        ],
      );

      expect(results.variables, isEmpty);
      expect(results.length, 2);
      expect(results.isEmpty, isFalse);
      expect(results.isNotEmpty, isTrue);
      expect(identical(results.bindings[0], results.bindings[1]), isTrue);

      final emptyRow = results.bindings[0];
      expect(emptyRow, isEmpty);
      expect(emptyRow.isNotEmpty, isFalse);
      expect(emptyRow.length, 0);
      expect(emptyRow.keys, isEmpty);
      expect(emptyRow.entries, isEmpty);
      expect(emptyRow['s'], isNull);
      expect(emptyRow.containsKey('s'), isFalse);
      expect(emptyRow.isBound('s'), isFalse);
      expect(() => emptyRow['?s'], throwsArgumentError);
      expect(() => emptyRow[r'$s'], throwsArgumentError);
      expect(() => emptyRow.containsKey('?s'), throwsArgumentError);
      expect(() => emptyRow.isBound(r'$s'), throwsArgumentError);
    });

    test('provides O(1) slot lookup, Dart 3 map pattern matching, and ordered keys', () {
      final claim = TripleTerm.from(sIri, pIri, oLit);
      final results = SparqlSelectResults(
        variables: const <String>['s', 'claim', 'unboundVar'],
        bindings: <Map<String, RdfTerm>>[
          // Intentionally reversed insertion order relative to head.vars:
          <String, RdfTerm>{'claim': claim, 's': sIri},
          const <String, RdfTerm>{},
        ],
        links: const <String>['https://example.org/meta'],
        version: '1.2',
      );

      expect(results.variables, const <String>['s', 'claim', 'unboundVar']);
      expect(results.links, const <String>['https://example.org/meta']);
      expect(results.version, '1.2');
      expect(results.length, 2);

      final row = results.bindings.first;
      expect(row.length, 2);
      expect(row.isEmpty, isFalse);
      expect(row.isNotEmpty, isTrue);
      // Keys iterate in head.vars order ('s', then 'claim'):
      expect(row.keys.toList(), const <String>['s', 'claim']);
      expect(row.entries.map((e) => e.key).toList(), const <String>[
        's',
        'claim',
      ]);
      expect(row['s'], sIri);
      expect(row['claim'], claim);
      expect(row['unboundVar'], isNull);
      expect(row['neverDeclared'], isNull);
      final untypedRow = row as Map<Object?, Object?>;
      expect(untypedRow[123], isNull);
      expect(row.containsKey('s'), isTrue);
      expect(row.containsKey('unboundVar'), isFalse);
      expect(untypedRow.containsKey(123), isFalse);
      expect(row.isBound('s'), isTrue);
      expect(row.isBound('unboundVar'), isFalse);

      // Dart 3 map pattern destructuring:
      final matched = switch (row) {
        {'s': IriTerm(:final iri), 'claim': TripleTerm(:final triple)} =>
          '${iri.value}:${triple.object}',
        _ => 'no-match',
      };
      expect(matched, 'https://example.org/s:"hello"');

      final matchedUnbound = switch (row) {
        {'unboundVar': _} => true,
        _ => false,
      };
      expect(matchedUnbound, isFalse);
    });

    test('enforces unmodifiable views and rejects invalid variables, sigils, surrogates, and undeclared keys', () {
      final results = SparqlSelectResults(
        variables: const <String>['s'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'s': sIri},
        ],
        links: const <String>['https://example.org/link'],
      );

      expect(() => results.variables.add('x'), throwsUnsupportedError);
      expect(
        () => results.bindings.add(results.bindings.first),
        throwsUnsupportedError,
      );
      expect(() => results.links.add('y'), throwsUnsupportedError);
      expect(
        () => (results.bindings.first as Map<String, RdfTerm>)['s'] = pIri,
        throwsUnsupportedError,
      );

      // Invalid head.vars:
      expect(
        () => SparqlSelectResults(variables: const <String>['']),
        throwsArgumentError,
      );
      expect(
        () => SparqlSelectResults(variables: const <String>['?s']),
        throwsArgumentError,
      );
      expect(
        () => SparqlSelectResults(variables: const <String>[r'$s']),
        throwsArgumentError,
      );
      expect(
        () => SparqlSelectResults(variables: const <String>['s', 's']),
        throwsArgumentError,
      );
      final loneSurrogate = 'a${String.fromCharCode(0xD800)}';
      expect(
        () => SparqlSelectResults(variables: <String>[loneSurrogate]),
        throwsArgumentError,
      );
      expect(
        () => SparqlSelectResults(
          variables: const <String>['s'],
          links: <String>[loneSurrogate],
        ),
        throwsArgumentError,
      );
      expect(
        () => SparqlSelectResults(
          variables: const <String>['s'],
          version: loneSurrogate,
        ),
        throwsArgumentError,
      );
      expect(
        () => SparqlAskResult(true, links: <String>[loneSurrogate]),
        throwsArgumentError,
      );
      expect(
        () => SparqlAskResult(true, version: loneSurrogate),
        throwsArgumentError,
      );

      // Undeclared or sigil-prefixed binding keys:
      expect(
        () => SparqlSelectResults(
          variables: const <String>['s'],
          bindings: <Map<String, RdfTerm>>[
            <String, RdfTerm>{'undeclared': sIri},
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => SparqlSelectResults(
          variables: const <String>['s'],
          bindings: <Map<String, RdfTerm>>[
            <String, RdfTerm>{'?s': sIri},
          ],
        ),
        throwsArgumentError,
      );

      final row = results.bindings.first;
      expect(() => row['?s'], throwsArgumentError);
      expect(() => row[r'$s'], throwsArgumentError);
      expect(() => row.containsKey('?s'), throwsArgumentError);
      expect(() => row.containsKey(r'$s'), throwsArgumentError);
      expect(() => row.isBound('?s'), throwsArgumentError);
      expect(() => row.isBound(r'$s'), throwsArgumentError);
    });

    test('preserves Object.== symmetry and hashCode invariants across SparqlSolution and result documents', () {
      final resA = SparqlSelectResults(
        variables: const <String>['s', 'o', 'extra'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'s': sIri, 'o': oLit},
          const <String, RdfTerm>{},
        ],
      );
      final resB = SparqlSelectResults(
        variables: const <String>['o', 's'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'o': oLit, 's': sIri},
          const <String, RdfTerm>{},
        ],
      );

      final rowA = resA.bindings[0];
      final rowB = resB.bindings[0];
      expect(rowA, equals(rowB));
      expect(rowB, equals(rowA));
      expect(rowA.hashCode, equals(rowB.hashCode));

      expect(resA.bindings[1], equals(resB.bindings[1]));
      expect(resA.bindings[1].hashCode, equals(resB.bindings[1].hashCode));

      // Symmetry against plain Map (including '?s' keys without throwing):
      final plainMap = <String, RdfTerm>{'s': sIri, 'o': oLit};
      final sigilMap = <String, RdfTerm>{'?s': sIri};
      // ignore: unrelated_type_equality_checks
      expect(rowA == plainMap, isFalse);
      // ignore: unrelated_type_equality_checks
      expect(plainMap == rowA, isFalse);
      // ignore: unrelated_type_equality_checks
      expect(rowA == sigilMap, isFalse);

      // SparqlSelectResults ordered equality:
      final resA2 = SparqlSelectResults(
        variables: const <String>['s', 'o', 'extra'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'s': sIri, 'o': oLit},
          const <String, RdfTerm>{},
        ],
      );
      expect(resA, equals(resA2));
      expect(resA.hashCode, equals(resA2.hashCode));
      expect(resA, isNot(equals(resB))); // variables order differs

      // SparqlAskResult value equality:
      final ask1 = SparqlAskResult(
        true,
        links: const <String>['https://example.org/l'],
        version: '1.2',
      );
      final ask2 = SparqlAskResult(
        true,
        links: const <String>['https://example.org/l'],
        version: '1.2',
      );
      final askFalse = SparqlAskResult(
        false,
        links: const <String>['https://example.org/l'],
        version: '1.2',
      );
      expect(ask1, equals(ask2));
      expect(ask1.hashCode, equals(ask2.hashCode));
      expect(ask1, isNot(equals(askFalse)));

      // SparqlGraphResult wraps graph as unmodifiable and sealed union switches cleanly:
      final mutableGraph = Graph(<Triple>[Triple(sIri, pIri, oLit)]);
      final SparqlQueryResult graphResult = SparqlGraphResult(mutableGraph);
      final kind = switch (graphResult) {
        SparqlSelectResults() => 'select',
        SparqlAskResult() => 'ask',
        SparqlGraphResult(:final graph) => () {
          expect(
            () => graph.add(Triple(sIri, pIri, Literal.string('other'))),
            throwsUnsupportedError,
          );
          return 'graph:${graph.length}';
        }(),
      };
      expect(kind, 'graph:1');
    });
  });

  group('SparqlQueryDataset, SparqlUpdateDataset, and Executor contracts', () {
    test('accepts schemed IRIs with #fragments, enforces ordered equality, and redacts credentials in toString', () {
      final g1 = Iri.parse('https://example.org/graphs/g1#v2');
      final g2 = Iri.parse('https://user:s3cr3t@example.org/graphs/g2#part');

      expect(SparqlQueryDataset().isEmpty, isTrue);
      expect(SparqlQueryDataset().isNotEmpty, isFalse);
      expect(SparqlUpdateDataset().isEmpty, isTrue);
      expect(SparqlUpdateDataset().isNotEmpty, isFalse);

      final sourceList = <Iri>[g1, g2];
      final qDs1 = SparqlQueryDataset(
        defaultGraphIris: sourceList,
        namedGraphIris: <Iri>[g1],
      );
      sourceList.clear();

      expect(qDs1.isNotEmpty, isTrue);
      expect(qDs1.defaultGraphIris, <Iri>[g1, g2]);
      expect(() => qDs1.defaultGraphIris.add(g1), throwsUnsupportedError);
      expect(qDs1.toString(), isNot(contains('s3cr3t')));
      expect(
        qDs1.toString(),
        contains('https://***@example.org/graphs/g2#part'),
      );

      final qDs2 = SparqlQueryDataset(
        defaultGraphIris: <Iri>[g1, g2],
        namedGraphIris: <Iri>[g1],
      );
      final qDsReordered = SparqlQueryDataset(
        defaultGraphIris: <Iri>[g2, g1],
        namedGraphIris: <Iri>[g1],
      );
      expect(qDs1, equals(qDs2));
      expect(qDs1.hashCode, equals(qDs2.hashCode));
      expect(qDs1, isNot(equals(qDsReordered)));

      final uDs1 = SparqlUpdateDataset(
        usingGraphIris: <Iri>[g1, g2],
        usingNamedGraphIris: <Iri>[g1],
      );
      final uDs2 = SparqlUpdateDataset(
        usingGraphIris: <Iri>[g1, g2],
        usingNamedGraphIris: <Iri>[g1],
      );
      expect(uDs1, equals(uDs2));
      expect(uDs1.hashCode, equals(uDs2.hashCode));
      expect(uDs1.toString(), isNot(contains('s3cr3t')));
      // Distinct Query vs Update dataset types:
      expect(
        // ignore: unrelated_type_equality_checks
        SparqlQueryDataset() == SparqlUpdateDataset(),
        isFalse,
      );
    });

    test('supports transport-free SparqlQueryExecutor and SparqlUpdateExecutor implementations', () async {
      final SparqlQueryExecutor queryExec = _FakeQueryExecutor();
      final SparqlUpdateExecutor updateExec = _FakeUpdateExecutor();

      final sel = await queryExec.select('SELECT ?x WHERE {}');
      expect(sel.bindings.single['x'], Literal.string('SELECT ?x WHERE {}'));
      expect(
        await queryExec.ask(
          'ASK WHERE {}',
          dataset: SparqlQueryDataset(
            defaultGraphIris: <Iri>[Iri.parse('https://example.org/g#1')],
          ),
        ),
        isTrue,
      );
      expect((await queryExec.construct('CONSTRUCT WHERE {}')).isEmpty, isTrue);
      expect((await queryExec.describe('DESCRIBE <x:1>')).isEmpty, isTrue);
      expect(await queryExec.query('ASK {}'), SparqlAskResult(true));
      await queryExec.close();

      final updateDs = SparqlUpdateDataset(
        usingGraphIris: <Iri>[Iri.parse('https://example.org/u#1')],
      );
      await updateExec.update('CLEAR DEFAULT', dataset: updateDs);
      await updateExec.close();
      expect((updateExec as _FakeUpdateExecutor).lastDataset, updateDs);
      expect(updateExec.closed, isTrue);
    });
  });

  group('SparqlException hierarchy and barrel exports', () {
    test('catches both GraphStoreException and SparqlProtocolException via on SparqlException and supports exhaustive switches', () {
      final exceptions = <SparqlException>[
        GraphStoreStatusException(
          statusCode: 404,
          method: 'GET',
          target: 'https://user:pw@store.example/gsp',
        ),
        SparqlStatusException(
          statusCode: 301,
          method: 'POST',
          target: 'http://svc:secret@store.example/sparql',
          location: 'https://svc:secret@store.example/sparql',
          retryAfter: '30',
          responseBody: 'Moved\u202E',
        ),
        SparqlStatusException(
          statusCode: 500,
          method: 'GET',
          target: 'https://store.example/sparql',
        ),
        SparqlFormatException(
          method: 'GET',
          target: 'https://store.example/sparql',
          cause: 'Unexpected token',
          responseBody: '<html>error</html>',
        ),
        SparqlUnexpectedResultException(
          method: 'GET',
          expectedForm: 'SELECT',
          actualKind: 'text/turtle',
          target: 'https://store.example/sparql',
          cause: 'Received RDF graph media type on select()',
        ),
        SparqlQuotaException(
          limitName: 'maxResponseBytes',
          maxAllowed: 1024,
          observed: 2048,
          target: 'https://store.example/sparql',
        ),
        SparqlTimeoutException(
          method: 'POST',
          timeout: const Duration(seconds: 5),
          target: 'https://store.example/sparql',
          cause: 'Timed out awaiting response headers',
        ),
        SparqlTransportException(
          method: 'POST',
          target: 'https://store.example/sparql',
          cause: 'Connection refused to https://admin:pw@store.example/sparql',
        ),
      ];

      for (final err in exceptions) {
        late final SparqlException caught;
        try {
          throw err;
        } on SparqlException catch (e) {
          caught = e;
        }
        expect(caught.redactedTarget, isNot(contains('pw')));
        expect(caught.redactedTarget, isNot(contains('secret')));
        expect(caught.message, isNot(contains('pw')));
        expect(caught.message, isNot(contains('secret')));
        expect(caught.message, isNot(contains('\u202E')));
      }

      // Verify exact formatting and exhaustive switch on SparqlProtocolException:
      final labels = <String>[];
      for (final err in exceptions.whereType<SparqlProtocolException>()) {
        final summary = switch (err) {
          SparqlStatusException(:final statusCode, :final location) =>
            'status:$statusCode:${location ?? "none"}',
          SparqlFormatException(:final responseExcerpt) =>
            'format:$responseExcerpt',
          SparqlUnexpectedResultException(
            :final expectedForm,
            :final actualKind,
          ) =>
            'unexpected:$expectedForm->$actualKind',
          SparqlQuotaException(:final limitName, :final observed) =>
            'quota:$limitName:$observed',
          SparqlTimeoutException(:final timeout) =>
            'timeout:${timeout.inMilliseconds}',
          SparqlTransportException(:final method) => 'transport:$method',
        };
        labels.add(summary);
      }

      expect(labels, <String>[
        'status:301:https://***@store.example/sparql',
        'status:500:none',
        'format:<html>error</html>',
        'unexpected:SELECT->text/turtle',
        'quota:maxResponseBytes:2048',
        'timeout:5000',
        'transport:POST',
      ]);

      expect(
        exceptions[1].toString(),
        r'SparqlStatusException: HTTP 301 for POST http://***@store.example/sparql (Location: https://***@store.example/sparql) (Retry-After: 30): "Moved\u202E"',
      );
      expect(
        exceptions[2].message,
        'HTTP 500 for GET https://store.example/sparql.',
      );

      // Verify SparqlException is exported across GSP barrels with identical type:
      expect(gsp.SparqlException, same(SparqlException));
      expect(gsp_client.SparqlException, same(SparqlException));
      expect(gsp_server.SparqlException, same(SparqlException));
    });
  });

  group('encodeSparqlTerm', () {
    test('formats ground IRIs and literals with strict ECHAR escaping and Bidi_Control UCHAR protection', () {
      expect(
        encodeSparqlTerm(IriTerm.parse('https://example.org/res#frag')),
        '<https://example.org/res#frag>',
      );

      // Injection attempt containing quotes, backslashes, all ECHAR controls,
      // NUL, Bidi_Control, and valid supplementary emoji:
      final hostile = Literal.string(
        'x" } INSERT DATA { <x:a> <x:b> "pwn" } #\b\t\n\f\r\\\u0000\u202E\u{1F600}',
      );
      final encoded = encodeSparqlTerm(hostile);
      expect(
        encoded,
        '"x\\" } INSERT DATA { <x:a> <x:b> \\"pwn\\" } #\\b\\t\\n\\f\\r\\\\\\u0000\\u202E\u{1F600}"',
      );
      // Must NEVER use \uXXXX for quotes/backslashes/LF/CR (prevents SPARQL 1.1 pre-lexer breakout):
      expect(encoded, isNot(contains(r'\u0022')));
      expect(encoded, isNot(contains(r'\u005C')));
      expect(encoded, isNot(contains(r'\u000A')));
      expect(encoded, isNot(contains(r'\u000D')));

      // Simple xsd:string omits ^^<xsd:string>:
      expect(encodeSparqlTerm(Literal.string('plain')), '"plain"');

      // Language-tagged and directional language-tagged literals:
      expect(
        encodeSparqlTerm(Literal.langString('Bonjour', 'fr-CA')),
        '"Bonjour"@fr-CA',
      );
      expect(
        encodeSparqlTerm(Literal.langString('مرحبا', 'ar', BaseDirection.rtl)),
        '"مرحبا"@ar--rtl',
      );
      expect(
        encodeSparqlTerm(Literal.langString('hello', 'en', BaseDirection.ltr)),
        '"hello"@en--ltr',
      );

      // Typed literals emit ^^<datatype>:
      expect(
        encodeSparqlTerm(Literal.integer(42)),
        '"42"^^<http://www.w3.org/2001/XMLSchema#integer>',
      );
    });

    test('formats ground TripleTerms iteratively across deep nesting and rejects BlankNodes in O(1)', () {
      final t1 = TripleTerm.from(sIri, pIri, Literal.integer(1));
      expect(
        encodeSparqlTerm(t1),
        '<<( <https://example.org/s> <https://example.org/p> "1"^^<http://www.w3.org/2001/XMLSchema#integer> )>>',
      );

      final t2 = TripleTerm.from(sIri, pIri, t1);
      expect(
        encodeSparqlTerm(t2),
        '<<( <https://example.org/s> <https://example.org/p> <<( <https://example.org/s> <https://example.org/p> "1"^^<http://www.w3.org/2001/XMLSchema#integer> )>> )>>',
      );

      // 5,000-deep nested TripleTerm chain runs iteratively without StackOverflowError:
      RdfTerm deepGround = Literal.string('leaf');
      for (var i = 0; i < 5000; i++) {
        deepGround = TripleTerm.from(sIri, pIri, deepGround);
      }
      final deepEncoded = encodeSparqlTerm(deepGround);
      expect(
        deepEncoded.startsWith(
          '<<( <https://example.org/s> <https://example.org/p> <<( ',
        ),
        isTrue,
      );
      expect(deepEncoded.endsWith('"leaf"${' )>>' * 5000}'), isTrue);

      // Non-ground terms rejected immediately via isGround:
      final bnode = BlankNode('b0');
      expect(() => encodeSparqlTerm(bnode), throwsArgumentError);
      expect(
        () => encodeSparqlTerm(TripleTerm.from(bnode, pIri, oLit)),
        throwsArgumentError,
      );
      expect(
        () => encodeSparqlTerm(TripleTerm.from(sIri, pIri, bnode)),
        throwsArgumentError,
      );

      RdfTerm deepNonGround = bnode;
      for (var i = 0; i < 1000; i++) {
        deepNonGround = TripleTerm.from(sIri, pIri, deepNonGround);
      }
      expect(() => encodeSparqlTerm(deepNonGround), throwsArgumentError);
    });
  });
}
