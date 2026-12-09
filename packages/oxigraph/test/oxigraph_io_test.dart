@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:oxigraph/oxigraph.dart';
import 'package:oxigraph/src/permit_coordinator.dart'
    show PermitCoordinator, PermitMode;
import 'package:rdf_dart/rdf_dart.dart';
import 'package:rdf_dart/turtle.dart';
import 'package:test/test.dart';

void main() {
  group('RdfDatasetFormat & RdfGraphFormat basename extension inference', () {
    test('matches case-insensitive extensions on non-empty stems and rejects stemless dotfiles or directory dots', () {
      expect(
        RdfDatasetFormat.tryFromPath('/data/dump.NQ'),
        RdfDatasetFormat.nquads,
      );
      expect(
        RdfDatasetFormat.tryFromPath(r'C:\exports\archive.nquads'),
        RdfDatasetFormat.nquads,
      );
      expect(
        RdfDatasetFormat.tryFromPath('graphs/bundle.TriG'),
        RdfDatasetFormat.trig,
      );
      expect(
        RdfDatasetFormat.tryFromPath('.oxigraph_hidden.nq'),
        RdfDatasetFormat.nquads,
      );
      // Stemless dotfiles and directory-name dots must return null:
      expect(RdfDatasetFormat.tryFromPath('.nq'), isNull);
      expect(RdfDatasetFormat.tryFromPath('/dir.trig/.trig'), isNull);
      expect(RdfDatasetFormat.tryFromPath('/dir.trig/raw_payload'), isNull);

      expect(RdfGraphFormat.tryFromPath('graph.NT'), RdfGraphFormat.ntriples);
      expect(
        RdfGraphFormat.tryFromPath('graph.ntriples'),
        RdfGraphFormat.ntriples,
      );
      expect(
        RdfGraphFormat.tryFromPath('/a/b/ontology.TTL'),
        RdfGraphFormat.turtle,
      );
      expect(
        RdfGraphFormat.tryFromPath(r'D:\rdf\vocab.Turtle'),
        RdfGraphFormat.turtle,
      );
      expect(RdfGraphFormat.tryFromPath('.ttl'), isNull);
      expect(RdfGraphFormat.tryFromPath('/dir.ttl/noext'), isNull);
    });
  });

  group('PermitCoordinator MVCC concurrency & exclusiveBarrier FIFO fencing', () {
    test('allows non-fenced MVCC sharedRead alongside serializedWrite, fences behind exclusiveBarrier, and wakes fenced waiters on barrier timeout', () async {
      final coord = PermitCoordinator(2);

      // 1. Acquire 1 serializedWrite + 2 concurrent sharedReads simultaneously:
      await coord.acquire(
        PermitMode.serializedWrite,
        operation: 'update',
        target: 'oxigraph://memory',
      );
      await coord.acquire(
        PermitMode.sharedRead,
        operation: 'query',
        target: 'oxigraph://memory',
      );

      // Queue a second writer W2 (blocked by active writer), then acquire a
      // second reader R2 — non-fenced MVCC scan grants R2 ahead of queued W2:
      var w2Granted = false;
      final w2Future = coord
          .acquire(
            PermitMode.serializedWrite,
            operation: 'update2',
            target: 'oxigraph://memory',
          )
          .then((_) {
            w2Granted = true;
          });
      await coord.acquire(
        PermitMode.sharedRead,
        operation: 'query2',
        target: 'oxigraph://memory',
      );
      expect(w2Granted, isFalse);

      // Release active write -> W2 wakes immediately while 2 reads stay active:
      coord.release(PermitMode.serializedWrite);
      await w2Future;
      expect(w2Granted, isTrue);

      // Release one read so read capacity (1 < 2) is available:
      coord.release(PermitMode.sharedRead);

      // 2. Queue an exclusiveBarrier B1 with short timeout while 1 read + W2
      // are still active, and queue R3 behind B1:
      final b1Future = coord.acquire(
        PermitMode.exclusiveBarrier,
        operation: 'bulkLoadFile',
        target: 'oxigraph://disk',
        timeout: const Duration(milliseconds: 25),
      );
      var r3Granted = false;
      final r3Future = coord
          .acquire(
            PermitMode.sharedRead,
            operation: 'query3',
            target: 'oxigraph://disk',
          )
          .then((_) {
            r3Granted = true;
          });

      // Even though read capacity is available (1 < 2), R3 is fenced behind B1:
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(r3Granted, isFalse);

      // When B1's timeout expires, O(1) unlink pumps the queue and wakes R3:
      await expectLater(b1Future, throwsA(isA<SparqlEngineTimeoutException>()));
      await r3Future;
      expect(r3Granted, isTrue);

      // 3. Now queue an untimed exclusiveBarrier B2 and verify it waits until
      // BOTH active reads and W2 release, while fencing R4 behind it:
      var b2Granted = false;
      final b2Future = coord
          .acquire(
            PermitMode.exclusiveBarrier,
            operation: 'bulkLoadFile2',
            target: 'oxigraph://disk',
          )
          .then((_) {
            b2Granted = true;
          });
      var r4Granted = false;
      final r4Future = coord
          .acquire(
            PermitMode.sharedRead,
            operation: 'query4',
            target: 'oxigraph://disk',
          )
          .then((_) {
            r4Granted = true;
          });

      coord.release(PermitMode.sharedRead);
      coord.release(PermitMode.sharedRead);
      await Future<void>.delayed(Duration.zero);
      expect(b2Granted, isFalse); // W2 still active!

      coord.release(PermitMode.serializedWrite);
      await b2Future;
      expect(b2Granted, isTrue);
      expect(r4Granted, isFalse); // B2 holds exclusiveBarrier!

      coord.release(PermitMode.exclusiveBarrier);
      await r4Future;
      expect(r4Granted, isTrue);
      coord.release(PermitMode.sharedRead);
    });
  });

  group('Transactional load* and stateless dump* (N-Quads, TriG, N-Triples, Turtle)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('oxigraph_io_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('round-trips RDF 1.2 datasets and single graphs, isolates mutated Uint8List inputs, and strips ?query on store baseIri fallback', () async {
      final store = OxigraphStore.memory(
        baseIri: Iri.parse('https://example.org/ns/?apikey=SECRET_KEY'),
      );
      addTearDown(store.close);

      // 1. Transactional load (TriG with RDF 1.2 triple terms, directional literals, and relative <#frag>)
      // + caller Uint8List post-call mutation isolation:
      final trigBytes = Uint8List.fromList(
        utf8.encode('''
            PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
            <#alice> <https://example.org/greeting> "hello"@en--ltr .
            GRAPH <https://example.org/g1> {
              _:b0 rdf:reifies <<( <#alice> <https://example.org/knows> <#bob> )>> .
            }
          '''),
      );
      final loadFuture = store.load(trigBytes, format: RdfDatasetFormat.trig);
      // Mutate caller buffer synchronously right after calling load:
      trigBytes.fillRange(0, trigBytes.length, 0x20);
      await loadFuture;

      expect(await store.length(), 2);
      expect(
        await store.ask(
          'ASK { <https://example.org/ns/#alice> <https://example.org/greeting> "hello"@en--ltr }',
        ),
        isTrue,
      );
      expect(
        await store.ask(
          'ASK { <https://example.org/ns/?apikey=SECRET_KEY#alice> ?p ?o }',
        ),
        isFalse,
      );

      // 2. Single-graph loadGraph & loadGraphFile into named graphs:
      final catalogTarget = GspNamedGraphTarget(
        Iri.parse('https://example.org/graphs/catalog'),
      );
      final ttlPath = '${tempDir.path}/catalog.ttl';
      await File(ttlPath).writeAsString('''
          @prefix ex: <https://example.org/> .
          <#widget> ex:price 42 .
        ''');
      await store.loadGraphFile(ttlPath, target: catalogTarget);

      final ntBytes = Uint8List.fromList(
        utf8.encode(
          '<https://example.org/extra> <https://example.org/p> "v" .\n',
        ),
      );
      await store.loadGraph(
        ntBytes,
        target: catalogTarget,
        format: RdfGraphFormat.ntriples,
      );

      // 3. dumpGraphBytes & dumpGraphFile:
      final exportedTtlBytes = await store.dumpGraphBytes(
        target: catalogTarget,
        format: RdfGraphFormat.turtle,
      );
      final decodedCatalog = turtle.decode(utf8.decode(exportedTtlBytes));
      expect(decodedCatalog.length, 2);

      // Absent named graph serializes 0 bytes on dumpGraphBytes (vs null on GraphStore.get):
      final absentTarget = GspNamedGraphTarget(
        Iri.parse('https://example.org/graphs/absent'),
      );
      expect(
        await store.dumpGraphBytes(
          target: absentTarget,
          format: RdfGraphFormat.ntriples,
        ),
        isEmpty,
      );
      expect(await store.get(absentTarget), isNull);

      final outGraphPath = '${tempDir.path}/catalog_out.nt';
      await store.dumpGraphFile(outGraphPath, target: catalogTarget);
      expect(await File(outGraphPath).exists(), isTrue);

      // 4. Full dataset dumpFile & dumpBytes + reload into fresh store:
      final outDatasetPath = '${tempDir.path}/full_export.nq';
      await store.dumpFile(outDatasetPath);

      final bareRelativePath = '.oxigraph_test_bare_$pid.nq';
      addTearDown(() async {
        final f = File(bareRelativePath);
        if (await f.exists()) {
          await f.delete();
        }
      });
      await store.dumpFile(bareRelativePath);
      expect(await File(bareRelativePath).exists(), isTrue);

      final reloaded = OxigraphStore.memory();
      addTearDown(reloaded.close);
      await reloaded.loadFile(outDatasetPath);
      expect(await reloaded.length(), 4);

      final dumpedNqBytes = await reloaded.dumpBytes(
        format: RdfDatasetFormat.nquads,
      );
      expect(utf8.decode(dumpedNqBytes), contains('hello'));
    });

    test('enforces path-free unknown-extension ArgumentError, directory/trailing-slash dumpFile rejection, coordinate-only FormatException, and maxTransactionalQuads / maxResultBytes quotas', () async {
      final store = OxigraphStore.memory(
        maxTransactionalQuads: 3,
        maxResultBytes: 120,
      );
      addTearDown(store.close);

      // 1. Unknown extension & stemless dotfile throw path-free ArgumentError:
      const secretUnknown = '/secret-tenant-77/dataset.unknown';
      try {
        store.loadFile(secretUnknown);
        fail('Expected ArgumentError');
      } on ArgumentError catch (e) {
        expect(e.toString(), isNot(contains('secret-tenant-77')));
      }
      expect(() => store.loadFile('${tempDir.path}/.nq'), throwsArgumentError);
      expect(
        () => store.loadGraphFile(
          '${tempDir.path}/.ttl',
          target: GspGraphTarget.defaultGraph,
        ),
        throwsArgumentError,
      );

      // 2. dumpFile onto existing directory or trailing slash -> OxigraphStorageException(ioError):
      await expectLater(
        store.dumpFile(tempDir.path, format: RdfDatasetFormat.nquads),
        throwsA(
          isA<OxigraphStorageException>().having(
            (e) => e.category,
            'category',
            OxigraphStorageErrorCategory.ioError,
          ),
        ),
      );
      await expectLater(
        store.dumpFile('${tempDir.path}/', format: RdfDatasetFormat.nquads),
        throwsA(
          isA<OxigraphStorageException>().having(
            (e) => e.category,
            'category',
            OxigraphStorageErrorCategory.ioError,
          ),
        ),
      );

      // 3. Coordinate-only FormatException redacts sensitive RDF tokens/literals:
      final badTtl = Uint8List.fromList(
        utf8.encode(
          '<https://example.org/s> <https://example.org/p> "SECRET_TOKEN_XYZ" INVALID_TOKEN .\n',
        ),
      );
      late final FormatException syntaxErr;
      try {
        await store.loadGraph(
          badTtl,
          target: GspGraphTarget.defaultGraph,
          format: RdfGraphFormat.turtle,
        );
        fail('Expected FormatException');
      } on FormatException catch (e) {
        syntaxErr = e;
      }
      expect(syntaxErr.message, contains('line'));
      expect(syntaxErr.message, contains('column'));
      expect(syntaxErr.toString(), isNot(contains('SECRET_TOKEN_XYZ')));
      expect(syntaxErr.toString(), isNot(contains('INVALID_TOKEN')));

      // 4. maxTransactionalQuads (3) aborts and rolls back atomically:
      final fourQuads = Uint8List.fromList(
        utf8.encode('''
            <https://example.org/s1> <https://example.org/p> "1" .
            <https://example.org/s2> <https://example.org/p> "2" .
            <https://example.org/s3> <https://example.org/p> "3" .
            <https://example.org/s4> <https://example.org/p> "4" .
          '''),
      );
      await expectLater(
        store.load(fourQuads, format: RdfDatasetFormat.nquads),
        throwsA(
          isA<SparqlEngineQuotaException>()
              .having((e) => e.limitName, 'limitName', 'maxTransactionalQuads')
              .having((e) => e.maxAllowed, 'maxAllowed', 3)
              .having((e) => e.observed, 'observed', isNull),
        ),
      );
      expect(await store.length(), 0);

      // 5. Load 3 quads (within maxTransactionalQuads == 3); dumpBytes exceeds maxResultBytes (120)
      // while dumpFile streams unbounded to disk:
      final threeQuads = Uint8List.fromList(
        utf8.encode('''
            <https://example.org/subject-1> <https://example.org/predicate-1> "long_value_one" .
            <https://example.org/subject-2> <https://example.org/predicate-2> "long_value_two" .
            <https://example.org/subject-3> <https://example.org/predicate-3> "long_value_three" .
          '''),
      );
      await store.load(threeQuads, format: RdfDatasetFormat.nquads);
      expect(await store.length(), 3);

      await expectLater(
        store.dumpBytes(format: RdfDatasetFormat.nquads),
        throwsA(
          isA<SparqlEngineQuotaException>().having(
            (e) => e.limitName,
            'limitName',
            'maxResultBytes',
          ),
        ),
      );

      final unboundedOut = '${tempDir.path}/unbounded.nq';
      await store.dumpFile(unboundedOut);
      expect(await File(unboundedOut).length(), greaterThan(120));
    });

    test('rejects bulkLoadFile synchronously with notPersistent on OxigraphStore.memory()', () {
      final mem = OxigraphStore.memory();
      addTearDown(mem.close);

      expect(
        () => mem.bulkLoadFile('${tempDir.path}/data.nq'),
        throwsA(
          isA<OxigraphStoreStateError>().having(
            (e) => e.reason,
            'reason',
            OxigraphStoreStateReason.notPersistent,
          ),
        ),
      );
      expect(
        () => mem.bulkLoadGraphFile(
          '${tempDir.path}/data.ttl',
          target: GspGraphTarget.defaultGraph,
        ),
        throwsA(
          isA<OxigraphStoreStateError>().having(
            (e) => e.reason,
            'reason',
            OxigraphStoreStateReason.notPersistent,
          ),
        ),
      );
    });
  });

  group(
    'RocksDB SST-staged bulkLoadFile, blank-node co-reference, atomic rollback, & dumpFile temp-file safety',
    skip: OxigraphStore.isRocksDbSupported
        ? null
        : 'Compiled without RocksDB support',
    () {
      late Directory tempDir;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('oxigraph_bulk_');
      });

      tearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      test('preserves file-wide blank-node co-references across >64 KiB & batch boundaries, standardizes apart when renameBlankNodes: true, and preserves verbatim labels when renameBlankNodes: false', () async {
        final nqPath = '${tempDir.path}/large_bnode_coref.nq';
        final sink = File(nqPath).openWrite();
        // Line 1 uses _:shared:
        sink.writeln(
          '_:shared <https://example.org/headMarker> "start" <https://example.org/g> .',
        );
        // 50,000 filler quads (> 4 MiB, spanning multiple 64 KiB BufReader chunks
        // and multiple 16 MiB -> 8,000-quad BulkLoader batches at numThreads: 2):
        for (var i = 0; i < 50000; i++) {
          sink.writeln(
            '<https://example.org/item/$i> <https://example.org/index> "$i" <https://example.org/g> .',
          );
        }
        // Line 50,002 references the exact same _:shared blank node:
        sink.writeln(
          '_:shared <https://example.org/tailMarker> "end" <https://example.org/g> .',
        );
        await sink.flush();
        await sink.close();
        expect(await File(nqPath).length(), greaterThan(3 * 1024 * 1024));

        // 1. Default renameBlankNodes: true preserves intra-file _:shared join
        // while standardizing two sequential loads apart:
        final db1Path = '${tempDir.path}/db_rename_true';
        final store1 = await OxigraphStore.open(db1Path);
        addTearDown(store1.close);

        await store1.bulkLoadFile(
          nqPath,
          maxMemoryMegabytes: 16,
          numThreads: 2,
        );
        expect(await store1.length(), 50002);
        expect(
          await store1.ask('''
              ASK {
                GRAPH <https://example.org/g> {
                  ?b <https://example.org/headMarker> "start" ;
                     <https://example.org/tailMarker> "end" .
                }
              }
            '''),
          isTrue,
        );

        // Second bulkLoadFile with renameBlankNodes: true creates a second distinct blank node:
        await store1.bulkLoadFile(
          nqPath,
          maxMemoryMegabytes: 16,
          numThreads: 2,
        );
        final countRes1 = await store1.select('''
            SELECT (COUNT(DISTINCT ?b) AS ?c) WHERE {
              GRAPH <https://example.org/g> {
                ?b <https://example.org/headMarker> "start" ;
                   <https://example.org/tailMarker> "end" .
              }
            }
          ''');
        expect((countRes1.bindings.single['c']! as Literal).lexicalForm, '2');

        // 2. renameBlankNodes: false preserves verbatim blank-node identifiers
        // (initial empty-store load optimization):
        final db2Path = '${tempDir.path}/db_rename_false';
        final store2 = await OxigraphStore.open(db2Path);
        addTearDown(store2.close);

        final smallBnodeFile = '${tempDir.path}/verbatim.ttl';
        await File(smallBnodeFile).writeAsString('''
            _:fixedId <https://example.org/p1> "a" .
          ''');
        final smallBnodeFile2 = '${tempDir.path}/verbatim2.ttl';
        await File(smallBnodeFile2).writeAsString('''
            _:fixedId <https://example.org/p2> "b" .
          ''');
        final target = GspNamedGraphTarget(Iri.parse('https://example.org/v'));

        await store2.bulkLoadGraphFile(
          smallBnodeFile,
          target: target,
          renameBlankNodes: false,
        );
        await store2.bulkLoadGraphFile(
          smallBnodeFile2,
          target: target,
          renameBlankNodes: false,
        );
        expect(
          await store2.ask('''
              ASK {
                GRAPH <https://example.org/v> {
                  ?b <https://example.org/p1> "a" ;
                     <https://example.org/p2> "b" .
                }
              }
            '''),
          isTrue,
        );

        // Verify dumpBytes works on openReadOnly snapshot of db2Path:
        final snapPath = '${tempDir.path}/snap_ro';
        await store2.backup(snapPath);
        final roStore = await OxigraphStore.openReadOnly(snapPath);
        addTearDown(roStore.close);
        final roDump = await roStore.dumpBytes(format: RdfDatasetFormat.nquads);
        expect(utf8.decode(roDump), contains('https://example.org/p1'));
        expect(
          () => roStore.bulkLoadFile(nqPath),
          throwsA(
            isA<OxigraphStoreStateError>().having(
              (e) => e.reason,
              'reason',
              OxigraphStoreStateReason.readOnly,
            ),
          ),
        );
      });

      test('rolls back SST-staged bulkLoadFile atomically on mid-file syntax error or timeout with 0 partial quads and 0 residual bulk-*.sst files, and preserves existing destination on cancelled dumpFile', () async {
        final dbPath = '${tempDir.path}/atomic_db';
        final store = await OxigraphStore.open(dbPath);
        addTearDown(store.close);

        // Seed baseline quad that must remain untouched across failed bulk loads:
        await store.update(
          'INSERT DATA { <https://example.org/baseline> <https://example.org/p> "ok" }',
        );
        expect(await store.length(), 1);

        // 1. Mid-file syntax error after 20,000 valid quads (> 1 batch at 16 MiB / 2 threads):
        final corruptNqPath = '${tempDir.path}/corrupt_near_eof.nq';
        final corruptSink = File(corruptNqPath).openWrite();
        for (var i = 0; i < 20000; i++) {
          corruptSink.writeln(
            '<https://example.org/staged/$i> <https://example.org/p> "$i" .',
          );
        }
        corruptSink.writeln(
          '<https://example.org/bad> <https://example.org/p> "SECRET_BULK_LITERAL" BROKEN .',
        );
        await corruptSink.flush();
        await corruptSink.close();

        late final FormatException bulkSyntaxErr;
        try {
          await store.bulkLoadFile(
            corruptNqPath,
            maxMemoryMegabytes: 16,
            numThreads: 2,
          );
          fail('Expected FormatException on corrupt bulkLoadFile');
        } on FormatException catch (e) {
          bulkSyntaxErr = e;
        }
        expect(
          bulkSyntaxErr.toString(),
          isNot(contains('SECRET_BULK_LITERAL')),
        );
        expect(await store.length(), 1);

        List<String> listBulkStagingSsts() => Directory(dbPath)
            .listSync()
            .map((e) => e.uri.pathSegments.last)
            .where((name) => name.startsWith('bulk-') && name.endsWith('.sst'))
            .toList();
        expect(listBulkStagingSsts(), isEmpty);

        // 2. Mid-load timeout aborts and unlinks staged SSTables cleanly:
        final hugeNqPath = '${tempDir.path}/huge_timeout.nq';
        final hugeSink = File(hugeNqPath).openWrite();
        for (var i = 0; i < 120000; i++) {
          hugeSink.writeln(
            '<https://example.org/huge/$i> <https://example.org/p> "payload_$i" .',
          );
        }
        await hugeSink.flush();
        await hugeSink.close();

        await expectLater(
          store.bulkLoadFile(
            hugeNqPath,
            maxMemoryMegabytes: 16,
            numThreads: 2,
            timeout: const Duration(milliseconds: 5),
          ),
          throwsA(isA<SparqlEngineTimeoutException>()),
        );
        expect(await store.length(), 1);
        expect(listBulkStagingSsts(), isEmpty);

        // 3. Populate 60,000 quads, create a pre-existing destination file,
        // and verify a timed-out dumpFile preserves the destination file and
        // leaves zero `.oxitmp-*` sibling files:
        final validSeedPath = '${tempDir.path}/valid_60k.nq';
        final validSink = File(validSeedPath).openWrite();
        for (var i = 0; i < 60000; i++) {
          validSink.writeln(
            '<https://example.org/valid/$i> <https://example.org/p> "val_$i" .',
          );
        }
        await validSink.flush();
        await validSink.close();
        await store.bulkLoadFile(validSeedPath);
        expect(await store.length(), 60001);

        final exportDir = Directory('${tempDir.path}/exports');
        await exportDir.create();
        final destPath = '${exportDir.path}/snapshot.trig';
        await File(destPath).writeAsString('PRE_EXISTING_SENTINEL');

        await expectLater(
          store.dumpFile(
            destPath,
            format: RdfDatasetFormat.trig,
            timeout: const Duration(milliseconds: 2),
          ),
          throwsA(isA<SparqlEngineTimeoutException>()),
        );
        expect(await File(destPath).readAsString(), 'PRE_EXISTING_SENTINEL');
        final leftoverTemps = exportDir
            .listSync()
            .map((e) => e.uri.pathSegments.last)
            .where((name) => name.contains('.oxitmp-'))
            .toList();
        expect(leftoverTemps, isEmpty);
      });
    },
  );
}
