/// Pure, testable policy. Native tab IDs are not desktop chrome.tabs IDs.
enum AndroidLiveTabMode {
  lightweight('Lightweight', 1), adaptive('Adaptive', 2),
  performance('Performance', 3), maximum('Maximum', 4);
  const AndroidLiveTabMode(this.label, this.capacity);
  final String label;
  final int capacity;
}

class AndroidLiveTabWork {
  // Only opaque operation IDs, not message text, credentials or account IDs.
  final Map<String, int> _pending = <String, int>{};
  bool responseReady = false;
  int _checkpointUntil = 0;
  int _hintUntil = 0;
  int _generationHints = 0, _exportHints = 0;
  int _lastHintAt = -1;
  bool hasCheckpoint(int now) => now < _checkpointUntil;
  void checkpoint(int now) { _checkpointUntil = now + 300000; }
  // The page's activity is advisory. It never grants bridge authority or
  // terminates native work. Expiry is converted to monotonic local time.
  bool activity(Map<dynamic, dynamic> row, {required String instanceId,
      required String tabId, required int epoch, required int wall, required int now}) {
    if (row['schema'] != 1 || row['instanceId'] != instanceId ||
        row['tabId'] != tabId || row['epoch'] != epoch) {
      return false;
    }
    final at = row['observedAt'], until = row['expiresAt'];
    final generation = row['generation'], exports = row['chatExport'];
    if (at is! int || until is! int || generation is! int || exports is! int ||
        generation < 0 || exports < 0 || generation + exports > 64 ||
        at < _lastHintAt || at > wall + 5000 || at < wall - retentionMs ||
        until < at || until - at > retentionMs) {
      return false;
    }
    _lastHintAt = at;
    _generationHints = generation;
    _exportHints = exports;
    _hintUntil = now + (until - wall).clamp(0, retentionMs).toInt();
    return true;
  }
  bool hintBusy(int now) => now < _hintUntil && (_generationHints + _exportHints > 0);
  void clearHints() { _hintUntil = 0; _generationHints = 0; _exportHints = 0; _lastHintAt = -1; }
  void releaseCheckpoint() { _checkpointUntil = 0; }
  static const retentionMs = 15 * 60 * 1000;
  static final _idPattern = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive: false);

  void expire(int now) => _pending.removeWhere((_, at) => now - at >= retentionMs);
  bool busy(int now) { expire(now); return _pending.isNotEmpty || hasCheckpoint(now) || hintBusy(now); }
  void pending(Object? id, int now) {
    expire(now);
    if (id is String && _idPattern.hasMatch(id) && _pending.length < 128) {
      _pending.putIfAbsent(id.toLowerCase(), () => now);
    }
  }
  void terminal(Object? id, {required bool success, required bool hidden}) {
    if (id is! String || !_idPattern.hasMatch(id)) return;
    _pending.remove(id.toLowerCase());
    if (success && hidden) responseReady = true;
  }
  void reset() { _pending.clear(); responseReady = false; _checkpointUntil = 0; clearHints(); }
}

class AndroidLiveTabPolicy {
  static const idleMs = 5 * 60 * 1000;
  static const pressureCooldownMs = 2 * 60 * 1000;
  static int capacity(AndroidLiveTabMode mode, {required bool enabled,
      required bool reviewed, required int now, required int pressureUntil}) =>
      !enabled || !reviewed || now < pressureUntil ? 1 : mode.capacity;

  // No dialogs, external requests, generic whole-store writes, explicit clear,
  // account history export, or new native streaming file picker in the background.
  static bool allowsBackgroundRuntime(String type, Object? action) {
    if (type == 'DS_GENERATION_QUOTA_RESEARCH') {
      return const {'record', 'pending', 'recoverHistory', 'bind', 'scopeInfo', 'gap', 'historyTime', 'summary'}.contains(action);
    }
    if (type == 'DS_CHAT_EXPORT_CHECKPOINT') {
      return const {'get', 'page', 'commit', 'append', 'release'}.contains(action);
    }
    return false;
  }
  static bool terminalGeneration(Map<dynamic, dynamic> row) {
    final status = row['status'];
    return row['outcome'] == 'success' || status == 429 || row['code'] == 'SC-001-5201' ||
      (status is num && status >= 400 && status < 500 && status != 408);
  }
}
