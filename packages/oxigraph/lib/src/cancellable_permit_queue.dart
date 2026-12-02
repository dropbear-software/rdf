import 'dart:async';
import 'dart:collection';

import 'package:sparql/sparql.dart' show SparqlEngineTimeoutException;

final class _PermitWaiter extends LinkedListEntry<_PermitWaiter> {
  final Completer<void> completer;
  Timer? timer;

  _PermitWaiter(this.completer);
}

/// FIFO permit queue (`dart:collection` [LinkedList]) bounding concurrent
/// `OxigraphStore` read/write operations with `O(1)` timeout waiter unlinking.
final class CancellablePermitQueue {
  final int _maxPermits;
  final LinkedList<_PermitWaiter> _waiters = LinkedList<_PermitWaiter>();
  int _available;
  bool _isClosed = false;

  /// Creates a [CancellablePermitQueue] initialized with [_maxPermits] permits.
  CancellablePermitQueue(this._maxPermits) : _available = _maxPermits;

  /// Acquires one permit, waiting in FIFO order up to optional [timeout].
  ///
  /// Detaches in `O(1)` and rejects with [SparqlEngineTimeoutException] if
  /// [timeout] expires before a permit is granted, or rejects with [StateError]
  /// if [close] is called while waiting.
  Future<void> acquire({
    required String operation,
    required String target,
    Duration? timeout,
  }) {
    if (_isClosed) {
      return Future<void>.error(
        StateError('OxigraphStore has already been closed.'),
      );
    }
    if (_available > 0) {
      _available--;
      return Future<void>.value();
    }

    final completer = Completer<void>();
    final waiter = _PermitWaiter(completer);
    _waiters.add(waiter);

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
      });
    }

    return completer.future;
  }

  /// Releases one previously acquired permit to the next queued waiter (or back
  /// to the available pool).
  void release() {
    if (_isClosed) {
      return;
    }
    while (_waiters.isNotEmpty) {
      final next = _waiters.first;
      next.unlink();
      next.timer?.cancel();
      next.timer = null;
      if (!next.completer.isCompleted) {
        next.completer.complete();
        return;
      }
    }
    if (_available < _maxPermits) {
      _available++;
    }
  }

  /// Idempotently closes this queue and fails all queued waiters with
  /// [StateError].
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
          StateError('OxigraphStore has already been closed.'),
        );
      }
    }
  }
}
