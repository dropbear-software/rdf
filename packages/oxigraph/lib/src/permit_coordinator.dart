import 'dart:async';
import 'dart:collection';

import 'package:sparql/sparql.dart' show SparqlEngineTimeoutException;

import 'storage_exception.dart';

/// Concurrency mode requested from [PermitCoordinator].
enum PermitMode {
  /// MVCC snapshot read: up to `maxConcurrentQueries` active readers allowed
  /// concurrently with at most one active [serializedWrite].
  sharedRead,

  /// Serialized transaction or RocksDB maintenance write: at most one active
  /// writer at a time, allowed concurrently with active [sharedRead] calls.
  serializedWrite,

  /// Exclusive SSTable bulk load: runs alone with zero concurrent
  /// [sharedRead] or [serializedWrite] calls and acts as a strict FIFO fence
  /// while queued.
  exclusiveBarrier,
}

final class _PermitWaiter extends LinkedListEntry<_PermitWaiter> {
  final PermitMode mode;
  final Completer<void> completer;
  Timer? timer;

  _PermitWaiter(this.mode, this.completer);
}

/// Unified Read / Write / Exclusive FIFO permit coordinator for
/// `OxigraphStore`.
///
/// Coordinates MVCC concurrent [PermitMode.sharedRead] (`1..N`) and
/// [PermitMode.serializedWrite] (`0..1`) operations alongside FIFO-fenced
/// [PermitMode.exclusiveBarrier] bulk loads with `O(1)` timeout unwinding.
final class PermitCoordinator {
  /// Maximum concurrent [PermitMode.sharedRead] permits (`>= 1`).
  final int maxConcurrentQueries;

  final LinkedList<_PermitWaiter> _waiters = LinkedList<_PermitWaiter>();
  int _activeReads = 0;
  bool _activeWrite = false;
  bool _activeExclusive = false;
  bool _isClosed = false;

  /// Creates a [PermitCoordinator] allowing up to [maxConcurrentQueries]
  /// concurrent [PermitMode.sharedRead] operations.
  PermitCoordinator(this.maxConcurrentQueries);

  /// Acquires a permit in [mode], waiting up to optional [timeout].
  ///
  /// When granted immediately on the fast path, returns a completed [Future]
  /// without allocating a deadline [Timer]. If [timeout] expires while queued,
  /// unlinks the waiter in `O(1)`, wakes any compatible waiters behind a
  /// timed-out [PermitMode.exclusiveBarrier], and rejects with
  /// [SparqlEngineTimeoutException].
  Future<void> acquire(
    PermitMode mode, {
    required String operation,
    required String target,
    Duration? timeout,
  }) {
    if (_isClosed) {
      return Future<void>.error(
        OxigraphStoreStateError(
          OxigraphStoreStateReason.closed,
          'OxigraphStore has already been closed.',
        ),
      );
    }

    final completer = Completer<void>();
    final waiter = _PermitWaiter(mode, completer);
    _waiters.add(waiter);
    _pumpWaiters();

    if (completer.isCompleted) {
      return Future<void>.value();
    }

    if (timeout != null) {
      waiter.timer = Timer(timeout, () {
        if (waiter.list != null) {
          waiter.unlink();
        }
        waiter.timer = null;
        if (!completer.isCompleted) {
          completer.completeError(
            SparqlEngineTimeoutException(
              operation: operation,
              timeout: timeout,
              target: target,
              cause: 'Timed out waiting for engine execution permit.',
            ),
          );
        }
        _pumpWaiters();
      });
    }

    return completer.future;
  }

  /// Releases a previously acquired permit in [mode] and wakes compatible
  /// queued waiters.
  void release(PermitMode mode) {
    switch (mode) {
      case PermitMode.sharedRead:
        if (_activeReads > 0) {
          _activeReads--;
        }
      case PermitMode.serializedWrite:
        _activeWrite = false;
      case PermitMode.exclusiveBarrier:
        _activeExclusive = false;
    }
    _pumpWaiters();
  }

  void _pumpWaiters() {
    if (_isClosed || _activeExclusive || _waiters.isEmpty) {
      return;
    }

    _PermitWaiter? current = _waiters.first;
    while (current != null) {
      final next = current.next;
      switch (current.mode) {
        case PermitMode.exclusiveBarrier:
          if (identical(current, _waiters.first) &&
              _activeReads == 0 &&
              !_activeWrite &&
              !_activeExclusive) {
            current.unlink();
            current.timer?.cancel();
            current.timer = null;
            if (!current.completer.isCompleted) {
              _activeExclusive = true;
              current.completer.complete();
              return;
            }
            break;
          }
          // Stop scanning at the first queued exclusiveBarrier fence so
          // continuous read/write traffic cannot starve exclusive bulk loads.
          return;
        case PermitMode.sharedRead:
          if (_activeReads < maxConcurrentQueries) {
            current.unlink();
            current.timer?.cancel();
            current.timer = null;
            if (!current.completer.isCompleted) {
              _activeReads++;
              current.completer.complete();
            }
          }
        case PermitMode.serializedWrite:
          if (!_activeWrite) {
            current.unlink();
            current.timer?.cancel();
            current.timer = null;
            if (!current.completer.isCompleted) {
              _activeWrite = true;
              current.completer.complete();
            }
          }
      }
      current = next;
    }
  }

  /// Idempotently closes this coordinator and rejects all queued waiters with
  /// [OxigraphStoreStateError] ([OxigraphStoreStateReason.closed]).
  void close() {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.first;
      waiter.unlink();
      waiter.timer?.cancel();
      waiter.timer = null;
      if (!waiter.completer.isCompleted) {
        waiter.completer.completeError(
          OxigraphStoreStateError(
            OxigraphStoreStateReason.closed,
            'OxigraphStore has already been closed.',
          ),
        );
      }
    }
  }
}
