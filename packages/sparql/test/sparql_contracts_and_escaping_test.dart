import 'package:rdf_dart/rdf_dart.dart';
import 'package:sparql/gsp.dart' as gsp;
import 'package:sparql/gsp_client.dart' as gsp_client;
import 'package:sparql/gsp_server.dart' as gsp_server;
import 'package:sparql/results_json.dart' show sparqlJsonResults;
import 'package:sparql/sparql.dart';
import 'package:sparql/src/media/bounded_graph.dart';
import 'package:sparql/src/sparql_base_exception.dart'
    show
        formatRedactedLocationHeader,
        isValidRfc9110Token,
        sanitizeInboundAllowHeader,
        sanitizeInboundRetryAfterField;
import 'package:test/test.dart';

final class _FakeQueryExecutor implements SparqlQueryExecutor {
  Duration? lastTimeout;
  bool closed = false;

  @override
  Future<SparqlSelectResults> select(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    lastTimeout = timeout;
    return SparqlSelectResults(
      variables: const <String>['x'],
      bindings: <Map<String, RdfTerm>>[
        <String, RdfTerm>{'x': Literal.string(query)},
      ],
    );
  }

  @override
  Future<bool> ask(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    lastTimeout = timeout;
    return dataset?.isNotEmpty ?? false;
  }

  @override
  Future<Graph> construct(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    lastTimeout = timeout;
    return Graph().asUnmodifiable();
  }

  @override
  Future<Graph> describe(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    lastTimeout = timeout;
    return Graph().asUnmodifiable();
  }

  @override
  Future<SparqlQueryResult> query(
    String query, {
    SparqlQueryDataset? dataset,
    Duration? timeout,
  }) async {
    lastTimeout = timeout;
    return SparqlAskResult(true);
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

final class _FakeUpdateExecutor implements SparqlUpdateExecutor {
  String? lastUpdate;
  SparqlUpdateDataset? lastDataset;
  Duration? lastTimeout;
  bool closed = false;

  @override
  Future<void> update(
    String update, {
    SparqlUpdateDataset? dataset,
    Duration? timeout,
  }) async {
    lastUpdate = update;
    lastDataset = dataset;
    lastTimeout = timeout;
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

    test('memoizes minimumProfile across SparqlAskResult, SparqlSelectResults, and .srj decode', () {
      expect(SparqlAskResult(true).minimumProfile, RdfVersionProfile.rdf11);
      expect(
        SparqlAskResult(false, version: '1.1').minimumProfile,
        RdfVersionProfile.rdf11,
      );
      expect(
        SparqlAskResult(true, version: '1.2-basic').minimumProfile,
        RdfVersionProfile.rdf12Basic,
      );
      expect(
        SparqlAskResult(true, version: '1.2').minimumProfile,
        RdfVersionProfile.rdf12,
      );
      expect(
        SparqlAskResult(true, version: 'custom').minimumProfile,
        RdfVersionProfile.rdf11,
      );

      final plainSelect = SparqlSelectResults(
        variables: const <String>['s', 'o'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'s': sIri, 'o': Literal.langString('hi', 'en')},
        ],
      );
      expect(plainSelect.minimumProfile, RdfVersionProfile.rdf11);

      final dirLit = Literal.langString('مرحبا', 'ar', BaseDirection.rtl);
      final dirSelect = SparqlSelectResults(
        variables: const <String>['o'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'o': dirLit},
        ],
      );
      expect(dirSelect.minimumProfile, RdfVersionProfile.rdf12Basic);

      // Explicit higher head.version upgrades minimumProfile above term profile:
      final upgradedByVersion = SparqlSelectResults(
        variables: const <String>['o'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'o': dirLit},
        ],
        version: '1.2',
      );
      expect(upgradedByVersion.minimumProfile, RdfVersionProfile.rdf12);

      // TripleTerm forces rdf12 even when head.version is '1.1' or omitted:
      final quoted = TripleTerm.from(sIri, pIri, oLit);
      final tripleSelect = SparqlSelectResults(
        variables: const <String>['t'],
        bindings: <Map<String, RdfTerm>>[
          <String, RdfTerm>{'t': quoted},
        ],
        version: '1.1',
      );
      expect(tripleSelect.minimumProfile, RdfVersionProfile.rdf12);

      // Verify .srj decode populates minimumProfile in O(1) without extra scan:
      expect(
        sparqlJsonResults
            .decode(sparqlJsonResults.encode(plainSelect))
            .minimumProfile,
        RdfVersionProfile.rdf11,
      );
      expect(
        sparqlJsonResults
            .decode(sparqlJsonResults.encode(dirSelect))
            .minimumProfile,
        RdfVersionProfile.rdf12Basic,
      );
      expect(
        sparqlJsonResults
            .decode(sparqlJsonResults.encode(tripleSelect))
            .minimumProfile,
        RdfVersionProfile.rdf12,
      );
      expect(
        sparqlJsonResults
            .decode('{"head":{"version":"1.2-basic"},"boolean":true}')
            .minimumProfile,
        RdfVersionProfile.rdf12Basic,
      );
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

      final sel = await queryExec.select(
        'SELECT ?x WHERE {}',
        timeout: const Duration(seconds: 2),
      );
      expect(sel.bindings.single['x'], Literal.string('SELECT ?x WHERE {}'));
      expect(
        (queryExec as _FakeQueryExecutor).lastTimeout,
        const Duration(seconds: 2),
      );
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
      await updateExec.update(
        'CLEAR DEFAULT',
        dataset: updateDs,
        timeout: const Duration(milliseconds: 750),
      );
      await updateExec.close();
      expect((updateExec as _FakeUpdateExecutor).lastDataset, updateDs);
      expect(updateExec.lastTimeout, const Duration(milliseconds: 750));
      expect(updateExec.closed, isTrue);
    });
  });

  group('SparqlException hierarchy and barrel exports', () {
    test('catches both GraphStoreException and SparqlProtocolException via on SparqlException and supports exhaustive switches', () {
      final exceptions = <SparqlException>[
        GraphStoreStatusException(
          statusCode: 405,
          method: 'PATCH',
          target: 'https://user:pw@store.example/gsp?apikey=SECRET#frag',
          location: '/gsp/new?token=SECRET#frag',
          retryAfter: '15',
          allow: 'GET, HEAD, PUT, POST, DELETE',
        ),
        GraphStoreTimeoutException(
          method: 'GET',
          timeout: const Duration(seconds: 2),
          target: 'https://user:pw@store.example/gsp?default',
          cause: 'Timed out connecting to https://u:pw@up.example/gsp?k=SECRET',
        ),
        SparqlStatusException(
          statusCode: 405,
          method: 'QUERY',
          target: 'http://svc:secret@store.example/sparql?apikey=SECRET',
          location: '/sparql/v2?token=SECRET#frag',
          retryAfter: '30',
          allow: 'GET, HEAD, POST',
          responseBody: 'Not allowed\u202E',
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
        expect(caught.redactedTarget, isNot(contains('SECRET')));
        expect(caught.message, isNot(contains('pw')));
        expect(caught.message, isNot(contains('secret')));
        expect(caught.message, isNot(contains('SECRET')));
        expect(caught.message, isNot(contains('\u202E')));
      }

      // Verify exact formatting and exhaustive switch on SparqlProtocolException:
      final labels = <String>[];
      for (final err in exceptions.whereType<SparqlProtocolException>()) {
        final summary = switch (err) {
          SparqlStatusException(
            :final statusCode,
            :final location,
            :final allow,
          ) =>
            'status:$statusCode:${location ?? "none"}:${allow ?? "none"}',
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
        'status:405:/sparql/v2:GET, HEAD, POST',
        'status:500:none:none',
        'format:<html>error</html>',
        'unexpected:SELECT->text/turtle',
        'quota:maxResponseBytes:2048',
        'timeout:5000',
        'transport:POST',
      ]);

      expect(
        exceptions[2].toString(),
        r'SparqlStatusException: HTTP 405 for QUERY http://***@store.example/sparql (Location: /sparql/v2) (Retry-After: 30) (Allow: GET, HEAD, POST): "Not allowed\u202E"',
      );
      expect(
        exceptions[3].message,
        'HTTP 500 for GET https://store.example/sparql.',
      );

      // Verify SparqlException and GraphStoreTimeoutException across GSP barrels:
      expect(gsp.SparqlException, same(SparqlException));
      expect(gsp_client.SparqlException, same(SparqlException));
      expect(gsp_server.SparqlException, same(SparqlException));
      expect(gsp.GraphStoreTimeoutException, same(GraphStoreTimeoutException));
      expect(
        gsp_client.GraphStoreTimeoutException,
        same(GraphStoreTimeoutException),
      );
      expect(
        gsp_server.GraphStoreTimeoutException,
        same(GraphStoreTimeoutException),
      );
    });

    test('keeps all 6 SparqlEngineException subtypes disjoint from SparqlProtocolException while scrubbing URLs and credentials', () {
      const secretTarget =
          'https://db_user:db_pw@engine.example/sparql?apikey=topsecret#frag';
      final engineExceptions = <SparqlEngineException>[
        SparqlSyntaxException(
          operation: 'query',
          target: secretTarget,
          cause: 'SPARQL syntax error at line 1, column 8 near https://u:p@x.example/q?token=leak#f\u202E',
        ),
        SparqlDatasetConflictException(
          operation: 'update',
          target: secretTarget,
          cause: 'Protocol dataset conflicts with inline USING clause.',
        ),
        SparqlEngineTimeoutException(
          operation: 'update',
          timeout: const Duration(milliseconds: 250),
          target: secretTarget,
          cause: 'Timed out waiting for write permit.',
        ),
        SparqlEngineQuotaException(
          limitName: 'maxResultBytes',
          maxAllowed: 16777216,
          target: secretTarget,
        ),
        SparqlEngineQuotaException(
          limitName: 'maxResultBytes',
          maxAllowed: 1024,
          observed: 2048,
          target: secretTarget,
        ),
        SparqlEngineUnexpectedResultException(
          operation: 'SELECT',
          expectedForm: 'SELECT',
          actualKind: 'ASK',
          target: secretTarget,
          cause: 'Query returned ASK boolean instead of SELECT rows.',
        ),
        SparqlEvaluationException(
          operation: 'query',
          target: secretTarget,
          cause: 'Failed loading https://svc:pw2@remote.example/data.ttl?sig=abc123',
        ),
      ];

      final summaries = <String>[];
      for (final err in engineExceptions) {
        expect(err, isA<SparqlException>());
        expect(err, isNot(isA<SparqlProtocolException>()));
        expect(err, isNot(isA<GraphStoreException>()));
        expect(err.redactedTarget, 'https://***@engine.example/sparql');
        expect(err.message, isNot(contains('db_pw')));
        expect(err.message, isNot(contains('topsecret')));
        expect(err.message, isNot(contains('frag')));
        expect(err.message, isNot(contains('token=leak')));
        expect(err.message, isNot(contains('pw2')));
        expect(err.message, isNot(contains('sig=abc123')));
        expect(err.message, isNot(contains('\u202E')));
        expect(err.toString(), startsWith('${err.runtimeType}: '));

        final summary = switch (err) {
          SparqlSyntaxException(:final operation) => 'syntax:$operation',
          SparqlDatasetConflictException(:final operation) =>
            'conflict:$operation',
          SparqlEngineTimeoutException(:final timeout) =>
            'timeout:${timeout.inMilliseconds}',
          SparqlEngineQuotaException(:final maxAllowed, :final observed) =>
            'quota:$maxAllowed:${observed ?? "null"}',
          SparqlEngineUnexpectedResultException(
            :final expectedForm,
            :final actualKind,
          ) =>
            'unexpected:$expectedForm->$actualKind',
          SparqlEvaluationException(:final operation) => 'eval:$operation',
        };
        summaries.add(summary);
      }

      expect(summaries, const <String>[
        'syntax:query',
        'conflict:update',
        'timeout:250',
        'quota:16777216:null',
        'quota:1024:2048',
        'unexpected:SELECT->ASK',
        'eval:query',
      ]);
      expect(
        engineExceptions[3].message,
        'Engine quota maxResultBytes (16777216) exceeded on https://***@engine.example/sparql.',
      );
      expect(
        engineExceptions[4].message,
        'Engine quota maxResultBytes (1024) exceeded (observed: 2048) on https://***@engine.example/sparql.',
      );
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

      // Language-tagged and directional language-tagged literals (normalized to
      // lowercase per RDF 1.2 Concepts §3.4):
      expect(
        encodeSparqlTerm(Literal.langString('Bonjour', 'fr-CA')),
        '"Bonjour"@fr-ca',
      );
      expect(
        encodeSparqlTerm(Literal.langString('chat', 'FR')),
        encodeSparqlTerm(Literal.langString('chat', 'fr')),
      );
      expect(
        encodeSparqlTerm(
          Literal.langString('chat', 'FR-CA', BaseDirection.rtl),
        ),
        '"chat"@fr-ca--rtl',
      );
      expect(
        encodeSparqlTerm(
          TripleTerm.from(
            sIri,
            pIri,
            Literal.langString('chat', 'FR-CA', BaseDirection.ltr),
          ),
        ),
        '<<( <https://example.org/s> <https://example.org/p> "chat"@fr-ca--ltr )>>',
      );

      // Equal graphs with opposite @FR/@fr insertion orders encode identically:
      final gUpperFirst = InMemoryGraph(<Triple>[
        Triple(sIri, pIri, Literal.langString('chat', 'FR')),
        Triple(sIri, pIri, Literal.langString('chat', 'fr')),
      ]);
      final gLowerFirst = InMemoryGraph(<Triple>[
        Triple(sIri, pIri, Literal.langString('chat', 'fr')),
        Triple(sIri, pIri, Literal.langString('chat', 'FR')),
      ]);
      expect(
        encodeSparqlTerm(gUpperFirst.triples.single.object),
        encodeSparqlTerm(gLowerFirst.triples.single.object),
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

  group('BoundedGraph and base exception header sanitizers', () {
    test('enforces maxTriples, duplicate non-charging, maxProfile, addAll, mergeFrom, and takeInner()', () {
      expect(() => BoundedGraph(maxTriples: 0), throwsRangeError);
      expect(() => BoundedGraph(maxTriples: -3), throwsRangeError);

      final bounded = BoundedGraph(
        maxTriples: 2,
        maxProfile: RdfVersionProfile.rdf11,
      );
      final t1 = Triple(sIri, pIri, Literal.string('one'));
      final t2 = Triple(sIri, pIri, Literal.string('two'));
      final t3 = Triple(sIri, pIri, Literal.string('three'));

      expect(bounded.isEmpty, isTrue);
      expect(bounded.add(t1), isTrue);
      // Duplicate triple does not charge quota:
      expect(bounded.add(t1), isFalse);
      expect(bounded.length, 1);

      // Profile violation fails before insertion without charging quota:
      final dirTriple = Triple(
        sIri,
        pIri,
        Literal.langString('hi', 'en', BaseDirection.ltr),
      );
      expect(() => bounded.add(dirTriple), throwsFormatException);
      expect(bounded.length, 1);

      // Updating mutable maxProfile permits RDF 1.2 terms:
      bounded.maxProfile = RdfVersionProfile.rdf12;
      final ttTriple = Triple(sIri, pIri, TripleTerm.from(sIri, pIri, oLit));
      bounded.addAll(<Triple>[t1, ttTriple]);
      expect(bounded.length, 2);
      expect(bounded.minimumProfile, RdfVersionProfile.rdf12);

      // Exceeding maxTriples throws GraphTripleQuotaExceededException:
      expect(
        () => bounded.add(t3),
        throwsA(
          isA<GraphTripleQuotaExceededException>()
              .having((e) => e.maxAllowed, 'maxAllowed', 2)
              .having((e) => e.observed, 'observed', 3),
        ),
      );
      expect(
        () => bounded.addAll(<Triple>[t2]),
        throwsA(isA<GraphTripleQuotaExceededException>()),
      );
      expect(() => bounded.mergeFrom(Graph()), throwsUnsupportedError);

      // Read/remove/takeInner delegation:
      expect(bounded.contains(t1), isTrue);
      expect(bounded.subjects.toList(), <RdfSubject>[sIri]);
      expect(bounded.predicates.toList(), <IriTerm>[pIri]);
      expect(bounded.objects, hasLength(2));
      expect(bounded.match(subject: sIri), hasLength(2));
      expect(bounded.objectsOf(sIri, pIri), hasLength(2));
      expect(bounded.remove(ttTriple), isTrue);
      expect(bounded.length, 1);
      expect(bounded.add(t2), isTrue);
      final inner = bounded.takeInner();
      expect(inner, isA<InMemoryGraph>());
      expect(inner.length, 2);
      expect(bounded.containsSameTriples(inner), isTrue);
      expect(bounded.removeMatching(object: Literal.string('two')), 1);
      bounded.clear();
      expect(bounded.isEmpty, isTrue);
    });

    test(
      'sanitizes Allow, Location, and Retry-After diagnostic header fields',
      () {
        expect(isValidRfc9110Token(''), isFalse);
        expect(isValidRfc9110Token('QUERY'), isTrue);
        expect(isValidRfc9110Token('GET\r\n'), isFalse);

        expect(sanitizeInboundAllowHeader(null), isNull);
        expect(sanitizeInboundAllowHeader(''), isNull);
        expect(sanitizeInboundAllowHeader(' , \t , '), isNull);
        expect(
          sanitizeInboundAllowHeader('  GET , , HEAD,\tPOST , QUERY '),
          'GET, HEAD, POST, QUERY',
        );
        expect(sanitizeInboundAllowHeader('GET\r\nX-Injected: 1'), isNull);
        expect(sanitizeInboundAllowHeader('GET, "POST"'), isNull);

        expect(formatRedactedLocationHeader(null), isNull);
        expect(formatRedactedLocationHeader('   '), isNull);
        expect(formatRedactedLocationHeader('?token=SECRET#frag'), isNull);
        expect(
          formatRedactedLocationHeader(' /store/g1?token=SECRET#frag '),
          '/store/g1',
        );
        expect(
          formatRedactedLocationHeader(
            'https://u:pw@store.example/gsp?apikey=SECRET',
          ),
          'https://***@store.example/gsp',
        );

        expect(sanitizeInboundRetryAfterField(null), isNull);
        expect(sanitizeInboundRetryAfterField('   '), isNull);
        expect(sanitizeInboundRetryAfterField(' 120 '), '120');
        expect(
          sanitizeInboundRetryAfterField(
            'Wait for https://u:pw@status.example/health?token=SECRET',
          ),
          'Wait for https://***@status.example/health',
        );
      },
    );
  });
}
