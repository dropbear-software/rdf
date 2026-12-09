@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:iri/iri.dart';
import 'package:oxigraph/oxigraph.dart';
import 'package:oxigraph/src/store_kernel.dart'
    show KernelPanicDomain, StoreKernel;
import 'package:test/test.dart';

Future<void> main() async {
  // Child-process lock-holder helper mode used by the cross-process OS `LOCK`
  // contention test below. Exits before registering any `package:test` groups.
  final lockHolderDir = Platform.environment['OXIGRAPH_LOCK_HOLDER_DIR'];
  if (lockHolderDir != null) {
    final store = await OxigraphStore.open(lockHolderDir);
    stdout.writeln('LOCKED');
    await stdout.flush();
    await stdin.transform(utf8.decoder).transform(const LineSplitter()).first;
    await store.close();
    return;
  }

  group('OxigraphStorageException & StoreKernel status translation', () {
    test('scrubs ?query and #fragment on target and embedded http(s):// URLs in message', () {
      final ex = OxigraphStorageException(
        operation: 'open\nwith-newline',
        category: OxigraphStorageErrorCategory.lockHeld,
        target: 'https://admin:pw@example.org/store?apikey=SECRET_KEY#frag',
        message: 'Upstream https://user:secret@example.org/hook?token=TOP_SECRET#f failed.',
      );
      expect(ex, isA<SparqlException>());
      expect(ex, isNot(isA<SparqlEngineException>()));
      expect(ex.redactedTarget, isNot(contains('SECRET_KEY')));
      expect(ex.redactedTarget, isNot(contains('#frag')));
      expect(ex.redactedTarget, isNot(contains('admin:pw')));
      expect(ex.message, isNot(contains('TOP_SECRET')));
      expect(ex.message, isNot(contains('user:secret')));
      expect(ex.toString(), startsWith('OxigraphStorageException(lockHeld):'));
    });

    test('translateStatusForTest maps -8 -> UnsupportedError, -4 panics by domain, and -20..-29 storage categories', () {
      expect(
        () => StoreKernel.translateStatusForTest(
          operation: 'open',
          status: -8,
          errorMessage: 'Compiled without RocksDB support.',
          targetLabel: 'oxigraph://disk',
          maxAllowedBytes: 1024,
          timeout: null,
          timedOutByDeadline: false,
          panicDomain: KernelPanicDomain.storageOrIo,
        ),
        throwsUnsupportedError,
      );

      expect(
        () => StoreKernel.translateStatusForTest(
          operation: 'query',
          status: -4,
          errorMessage: 'panic',
          targetLabel: 'oxigraph://memory',
          maxAllowedBytes: 1024,
          timeout: null,
          timedOutByDeadline: false,
          panicDomain: KernelPanicDomain.sparqlOrGsp,
        ),
        throwsA(
          isA<SparqlEvaluationException>().having(
            (e) => e.causeMessage,
            'causeMessage',
            'Native Oxigraph panic intercepted across FFI.',
          ),
        ),
      );

      expect(
        () => StoreKernel.translateStatusForTest(
          operation: 'open',
          status: -4,
          errorMessage: 'panic',
          targetLabel: 'oxigraph://disk',
          maxAllowedBytes: 1024,
          timeout: null,
          timedOutByDeadline: false,
          panicDomain: KernelPanicDomain.storageOrIo,
        ),
        throwsA(
          isA<OxigraphStorageException>().having(
            (e) => e.category,
            'category',
            OxigraphStorageErrorCategory.ioError,
          ),
        ),
      );

      const expectedCategories = <(int, OxigraphStorageErrorCategory)>[
        (-20, OxigraphStorageErrorCategory.lockHeld),
        (-21, OxigraphStorageErrorCategory.alreadyExists),
        (-22, OxigraphStorageErrorCategory.notFound),
        (-23, OxigraphStorageErrorCategory.permissionDenied),
        (-24, OxigraphStorageErrorCategory.diskFull),
        (-25, OxigraphStorageErrorCategory.tooManyOpenFiles),
        (-26, OxigraphStorageErrorCategory.readOnlyFilesystem),
        (-27, OxigraphStorageErrorCategory.incompatibleVersion),
        (-28, OxigraphStorageErrorCategory.corrupted),
        (-29, OxigraphStorageErrorCategory.ioError),
      ];
      for (final (code, category) in expectedCategories) {
        expect(
          () => StoreKernel.translateStatusForTest(
            operation: 'query',
            status: code,
            errorMessage: '',
            targetLabel: 'oxigraph://disk',
            maxAllowedBytes: 1024,
            timeout: null,
            timedOutByDeadline: false,
          ),
          throwsA(
            isA<OxigraphStorageException>().having(
              (e) => e.category,
              'category',
              category,
            ),
          ),
        );
      }
    });
  });

  group(
    'OxigraphStore RocksDB persistence, canonical-path registry, & maintenance',
    skip: OxigraphStore.isRocksDbSupported
        ? null
        : 'Compiled without RocksDB support',
    () {
      late Directory tempRoot;

      setUp(() async {
        tempRoot = await Directory.systemTemp.createTemp('oxigraph_persist_');
      });

      tearDown(() async {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      test('validates open/openReadOnly synchronous preconditions without leaking raw path strings', () {
        expect(() => OxigraphStore.open('   '), throwsArgumentError);

        const secretNulPath = '/secret/tenant-path-alpha\x00/db';
        try {
          OxigraphStore.open(secretNulPath);
          fail('Expected ArgumentError');
        } on ArgumentError catch (e) {
          expect(e.toString(), isNot(contains('tenant-path-alpha')));
        }

        final loneSurrogatePath =
            '/secret/tenant-path-beta/${String.fromCharCode(0xD800)}';
        try {
          OxigraphStore.openReadOnly(loneSurrogatePath);
          fail('Expected ArgumentError');
        } on ArgumentError catch (e) {
          expect(e.toString(), isNot(contains('tenant-path-beta')));
        }

        expect(
          () => OxigraphStore.open('${tempRoot.path}/db', maxOpenFiles: 47),
          throwsRangeError,
        );
        expect(
          () =>
              OxigraphStore.open('${tempRoot.path}/db', timeout: Duration.zero),
          throwsRangeError,
        );
        expect(
          () => OxigraphStore.openReadOnly(
            '${tempRoot.path}/db',
            timeout: Duration.zero,
          ),
          throwsRangeError,
        );
      });

      test('creates nested directories, persists RDF 1.2 quads across close/reopen, and sweeps orphan bulk-*.sst files only', () async {
        final dbPath = '${tempRoot.path}/nested/level2/primary_db';
        final store1 = await OxigraphStore.open(
          dbPath,
          baseIri: Iri.parse('https://example.org/ns/?secret=123'),
        );
        expect(store1.isPersistent, isTrue);
        expect(store1.isReadOnly, isFalse);
        expect(store1.isClosed, isFalse);

        await store1.update('''
            INSERT DATA {
              <alice> <knows> <#bob> .
              GRAPH <https://example.org/g1> {
                <alice> <label> "Alice"@en--ltr .
              }
            }
          ''');
        await store1.flush();
        expect(await store1.length(), 2);
        await store1.close();
        expect(store1.isClosed, isTrue);

        // Inject an orphaned bulk-<digits>.sst staging file plus non-matching
        // files to ensure startup sweep only unlinks `bulk-<digits>.sst`.
        final orphanBulk = File('$dbPath/bulk-987654321.sst');
        final nonNumericBulk = File('$dbPath/bulk-keep.sst');
        await orphanBulk.writeAsBytes(const <int>[1, 2, 3]);
        await nonNumericBulk.writeAsBytes(const <int>[4, 5, 6]);

        final existingNumericSsts = Directory(dbPath)
            .listSync()
            .whereType<File>()
            .where((f) {
              final base = f.uri.pathSegments.last;
              return base.endsWith('.sst') && !base.startsWith('bulk-');
            })
            .map((f) => f.path)
            .toList();
        expect(existingNumericSsts, isNotEmpty);

        final store2 = await OxigraphStore.open(dbPath);
        addTearDown(store2.close);

        expect(await orphanBulk.exists(), isFalse);
        expect(await nonNumericBulk.exists(), isTrue);
        for (final sstPath in existingNumericSsts) {
          expect(await File(sstPath).exists(), isTrue);
        }

        expect(await store2.length(), 2);
        expect(
          await store2.ask(
            'ASK { <https://example.org/ns/alice> <https://example.org/ns/knows> <https://example.org/ns/#bob> }',
          ),
          isTrue,
        );
        expect(
          await store2.ask(
            'ASK { GRAPH <https://example.org/g1> { <https://example.org/ns/alice> <https://example.org/ns/label> "Alice"@en--ltr } }',
          ),
          isTrue,
        );
        await store2.optimize();
        expect(await store2.length(), 2);
      });

      test('enforces in-process canonical-path conflict checks (including symlinks) and allows multiple openReadOnly handles on backup()', () async {
        final secretDirName = 'confidential_customer_dir_7788';
        final dbPath = '${tempRoot.path}/$secretDirName/live_db';
        final symlinkPath = '${tempRoot.path}/symlink_to_live_db';

        final rwStore = await OxigraphStore.open(dbPath);
        await Link(symlinkPath).create(dbPath);

        await rwStore.update(
          'INSERT DATA { <https://example.org/s> <https://example.org/p> "v" }',
        );

        // 1. In-process open + open (via symlink) -> lockHeld with zero path leak:
        late final OxigraphStorageException dupOpenErr;
        try {
          await OxigraphStore.open(symlinkPath);
          fail('Expected OxigraphStorageException(lockHeld)');
        } on OxigraphStorageException catch (e) {
          dupOpenErr = e;
        }
        expect(dupOpenErr.category, OxigraphStorageErrorCategory.lockHeld);
        expect(dupOpenErr.redactedTarget, 'oxigraph://disk');
        expect(dupOpenErr.message, isNot(contains(secretDirName)));
        expect(dupOpenErr.toString(), isNot(contains(secretDirName)));

        // 2. In-process open + openReadOnly (via symlink) -> lockHeld:
        await expectLater(
          OxigraphStore.openReadOnly(symlinkPath),
          throwsA(
            isA<OxigraphStorageException>()
                .having(
                  (e) => e.category,
                  'category',
                  OxigraphStorageErrorCategory.lockHeld,
                )
                .having(
                  (e) => e.message.contains(secretDirName),
                  'contains secretDirName',
                  isFalse,
                ),
          ),
        );

        // 3. backup() onto active store path or existing directory -> alreadyExists:
        await expectLater(
          rwStore.backup(symlinkPath),
          throwsA(
            isA<OxigraphStorageException>().having(
              (e) => e.category,
              'category',
              OxigraphStorageErrorCategory.alreadyExists,
            ),
          ),
        );

        final backupPath = '${tempRoot.path}/snapshots/snap_01';
        await Directory('${tempRoot.path}/snapshots').create();
        await rwStore.backup(backupPath);

        // Second backup to same existing backupPath -> alreadyExists:
        await expectLater(
          rwStore.backup(backupPath),
          throwsA(
            isA<OxigraphStorageException>().having(
              (e) => e.category,
              'category',
              OxigraphStorageErrorCategory.alreadyExists,
            ),
          ),
        );

        // 4. Multiple concurrent openReadOnly handles on backupPath succeed,
        // while open(backupPath) is blocked by ReadOnly(2) -> lockHeld:
        final ro1 = await OxigraphStore.openReadOnly(backupPath);
        final ro2 = await OxigraphStore.openReadOnly(backupPath);
        expect(ro1.isPersistent, isTrue);
        expect(ro1.isReadOnly, isTrue);
        expect(await ro1.length(), 1);
        expect(
          await ro2.ask(
            'ASK { <https://example.org/s> <https://example.org/p> "v" }',
          ),
          isTrue,
        );

        await expectLater(
          OxigraphStore.open(backupPath),
          throwsA(
            isA<OxigraphStorageException>().having(
              (e) => e.category,
              'category',
              OxigraphStorageErrorCategory.lockHeld,
            ),
          ),
        );

        // 5. Synchronous OxigraphStoreStateError precedence on read-only store:
        // open read-only -> readOnly; closed read-only -> closed.
        expect(
          () => ro1.update('CLEAR ALL'),
          throwsA(
            isA<OxigraphStoreStateError>().having(
              (e) => e.reason,
              'reason',
              OxigraphStoreStateReason.readOnly,
            ),
          ),
        );
        expect(
          () => ro1.flush(),
          throwsA(
            isA<OxigraphStoreStateError>().having(
              (e) => e.reason,
              'reason',
              OxigraphStoreStateReason.readOnly,
            ),
          ),
        );
        expect(
          () => ro1.optimize(),
          throwsA(
            isA<OxigraphStoreStateError>().having(
              (e) => e.reason,
              'reason',
              OxigraphStoreStateReason.readOnly,
            ),
          ),
        );
        expect(
          () => ro1.backup('${tempRoot.path}/snapshots/snap_02'),
          throwsA(
            isA<OxigraphStoreStateError>().having(
              (e) => e.reason,
              'reason',
              OxigraphStoreStateReason.readOnly,
            ),
          ),
        );

        await ro1.close();
        // After close(), closed takes precedence over readOnly:
        expect(
          () => ro1.update('CLEAR ALL'),
          throwsA(
            isA<OxigraphStoreStateError>().having(
              (e) => e.reason,
              'reason',
              OxigraphStoreStateReason.closed,
            ),
          ),
        );
        expect(
          () => ro1.flush(),
          throwsA(
            isA<OxigraphStoreStateError>().having(
              (e) => e.reason,
              'reason',
              OxigraphStoreStateReason.closed,
            ),
          ),
        );

        // Once ro2 also closes, ReadOnly(0) removes the key so open(backupPath) succeeds:
        await ro2.close();
        final promotedRw = await OxigraphStore.open(backupPath);
        expect(await promotedRw.length(), 1);
        await promotedRw.close();

        await rwStore.close();

        // Missing directory on openReadOnly -> notFound (without path leak):
        await expectLater(
          OxigraphStore.openReadOnly(
            '${tempRoot.path}/$secretDirName/does_not_exist',
          ),
          throwsA(
            isA<OxigraphStorageException>()
                .having(
                  (e) => e.category,
                  'category',
                  OxigraphStorageErrorCategory.notFound,
                )
                .having(
                  (e) => e.message.contains(secretDirName),
                  'contains secretDirName',
                  isFalse,
                ),
          ),
        );
      });

      test('enforces cross-process RocksDB OS LOCK contention with path-scrubbed OxigraphStorageException(lockHeld)', () async {
        const secretSegment = 'cross_proc_secret_dir_9911';
        final dbDirPath = '${tempRoot.path}/$secretSegment/locked_store';
        final packageUri = await Isolate.resolvePackageUri(
          Uri.parse('package:oxigraph/oxigraph.dart'),
        );
        final packageRoot = packageUri!.resolve('../').toFilePath();

        final proc = await Process.start(
          Platform.resolvedExecutable,
          const <String>['run', 'test/oxigraph_persistence_test.dart'],
          workingDirectory: packageRoot,
          environment: <String, String>{
            ...Platform.environment,
            'OXIGRAPH_LOCK_HOLDER_DIR': dbDirPath,
          },
        );
        final stderrBuf = StringBuffer();
        final stderrSub = proc.stderr
            .transform(utf8.decoder)
            .listen(stderrBuf.write);

        try {
          final readyLine = await proc.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 30));
          expect(readyLine, 'LOCKED');

          late final OxigraphStorageException lockErr;
          try {
            await OxigraphStore.open(dbDirPath);
            fail('Expected cross-process OxigraphStorageException(lockHeld)');
          } on OxigraphStorageException catch (e) {
            lockErr = e;
          }
          expect(lockErr.category, OxigraphStorageErrorCategory.lockHeld);
          expect(lockErr.redactedTarget, 'oxigraph://disk');
          expect(lockErr.message, isNot(contains(secretSegment)));
          expect(lockErr.toString(), isNot(contains(secretSegment)));

          proc.stdin.writeln('RELEASE');
          await proc.stdin.flush();
          await proc.stdin.close();

          final exitCode = await proc.exitCode.timeout(
            const Duration(seconds: 30),
          );
          expect(exitCode, 0, reason: 'Child stderr: $stderrBuf');

          // After child releases OS LOCK, opening in parent succeeds:
          final reopened = await OxigraphStore.open(dbDirPath);
          expect(await reopened.length(), 0);
          await reopened.close();
        } finally {
          await stderrSub.cancel();
          proc.kill();
        }
      });
    },
  );
}
