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
  void checkpoint(int now) { _checkpointUntil = now + 60000; }
  void releaseCheckpoint() { _checkpointUntil = 0; }
  static const retentionMs = 15 * 60 * 1000;
  static final _idPattern = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive: false);

  void expire(int now) => _pending.removeWhere((_, at) => now - at >= retentionMs);
  bool busy(int now) { expire(now); return _pending.isNotEmpty || now < _checkpointUntil; }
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
  void reset() { _pending.clear(); responseReady = false; _checkpointUntil = 0; }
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
