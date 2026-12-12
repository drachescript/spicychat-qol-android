import 'dart:async';

import 'android_read_diagnostics.dart';

/// A mutation admission invalidates older snapshots, even before it commits.
class AndroidStorageRevision {
  int _revision = 0;
  int get current => _revision;
  void mutationAdmitted() { _revision++; }
  bool matches(int revision) => revision == _revision;
}

class _ProjectionFlight<T> {
  final Completer<T> result = Completer<T>();
  final List<bool Function()> waiters = [];
  bool get wanted => waiters.any((current) => current());
}

/// Coalesce pending projections only, with independent document fences.
/// No extra decoded or serialized large-store cache is kept after settlement.
class AndroidProjectionFlights<T> {
  final Map<String, _ProjectionFlight<T>> _flights = {};
  int _unique = 0, _waiters = 0;
  int started = 0, joined = 0, rejected = 0, peakFlights = 0, peakWaiters = 0;
  int get active => _flights.length;
  int get pendingWaiters => _waiters;
  String get summary => 'projectionFlightsStarted=$started; sharedReads=$joined; '
      'projectionAdmissionRejected=$rejected; peakFlights=$peakFlights; '
      'peakWaiters=$peakWaiters; activeFlights=$active; pendingWaiters=$_waiters';

  Future<({T value, bool shared})> run({required String? key,
      required bool Function() current,
      required Future<T> Function(bool Function() wanted) project,
      int maxFlights = 4, int maxWaiters = 24}) async {
    if (!current()) {
      throw const AndroidReadCanceled('document-stale');
    }
    final id = key == null ? 'unique:${++_unique}' : 'shared:$key';
    final existing = _flights[id];
    if (_waiters >= maxWaiters || (existing == null && active >= maxFlights)) {
      rejected++;
      throw const AndroidReadCanceled('projection-busy');
    }
    final flight = existing ?? _ProjectionFlight<T>();
    bool waiter() => current();
    flight.waiters.add(waiter);
    _waiters++;
    if (_waiters > peakWaiters) peakWaiters = _waiters;
    if (existing == null) {
      _flights[id] = flight;
      started++;
      if (active > peakFlights) peakFlights = active;
      // Schedule only after registering the flight and its first consumer.
      scheduleMicrotask(() async {
        try {
          if (!flight.wanted) {
            throw const AndroidReadCanceled('document-stale');
          }
          final value = await project(() => flight.wanted);
          _flights.remove(id);
          flight.result.complete(value);
        } catch (error, stack) {
          _flights.remove(id);
          flight.result.completeError(error, stack);
        }
      });
    } else {
      joined++;
    }
    try {
      final value = await flight.result.future;
      if (!current()) {
        throw const AndroidReadCanceled('document-stale');
      }
      return (value: value, shared: existing != null);
    } finally {
      flight.waiters.remove(waiter);
      _waiters--;
    }
  }
}

/// A completed JS Promise is insufficient if ownership or storage changed.
bool acceptsAndroidRestore({required bool acknowledged, required bool current,
    required int requestedRevision, required int actualRevision}) =>
    acknowledged && current && requestedRevision == actualRevision;


/// Small completed projection cache. Only immutable serialized replies; no
/// decoded archive or account identifiers added to diagnostics. Evict on
/// mutation admission and lifecycle pressure. Caller owns revision fences.
class AndroidProjectionReuse {
  AndroidProjectionReuse({this.maxChars = 512 * 1024, this.maxEntries = 16,
      this.ttlMs = 5000});
  final int maxChars, maxEntries, ttlMs;
  final _clock = Stopwatch()..start();
  final _rows = <String, (String, int)>{};
  int chars = 0, hits = 0, evictions = 0, epoch = 0;
  String? lookup(String key) {
    final row = _rows.remove(key);
    if (row == null) return null;
    if (_clock.elapsedMilliseconds - row.$2 > ttlMs) {
      chars -= row.$1.length;
      evictions++;
      return null;
    }
    _rows[key] = row;
    hits++;
    return row.$1;
  }
  void put(String key, String value, int capturedEpoch) {
    if (capturedEpoch != epoch || key.length > 4096 || value.length > maxChars) return;
    final old = _rows.remove(key);
    if (old != null) chars -= old.$1.length;
    while (_rows.isNotEmpty && (_rows.length >= maxEntries || chars + value.length > maxChars)) {
      chars -= _rows.remove(_rows.keys.first)!.$1.length;
      evictions++;
    }
    if (maxEntries < 1 || chars + value.length > maxChars) return;
    _rows[key] = (value, _clock.elapsedMilliseconds);
    chars += value.length;
  }
  void clear() {
    epoch++;
    evictions += _rows.length;
    _rows.clear();
    chars = 0;
  }
}
