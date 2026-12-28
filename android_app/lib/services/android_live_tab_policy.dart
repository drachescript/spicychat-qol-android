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
  String? _exportOperation;
  int _exportUntil = 0;
  bool exportBusy(int now) => _exportOperation != null && now < _exportUntil;
  void exportProgress(String id, String phase, int now) {
    if (!_idPattern.hasMatch(id)) return;
    if (phase == 'start') { _exportOperation=id; _exportUntil=now+120000; }
    else if (id == _exportOperation && phase == 'touch') { _exportUntil=now+120000; }
    else if (id == _exportOperation && phase == 'end') { clearExportProgress(); }
  }
  void clearExportProgress() { _exportOperation=null; _exportUntil=0; }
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
    _exportHintUntil = now + (until - wall).clamp(0, 120000).toInt();
    return true;
  }
  bool hintBusy(int now) => now < _hintUntil && (_generationHints > 0 || (_exportHints > 0 && now < _exportHintUntil));
  int _exportHintUntil = 0;
  void clearHints() { _hintUntil = 0; _exportHintUntil = 0; _generationHints = 0; _exportHints = 0; _lastHintAt = -1; }
  void releaseCheckpoint() { _checkpointUntil = 0; }
  static const retentionMs = 15 * 60 * 1000;
  static final _idPattern = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive: false);

  void expire(int now) => _pending.removeWhere((_, at) => now - at >= retentionMs);
  bool busy(int now) { expire(now); return _pending.isNotEmpty || hasCheckpoint(now) || exportBusy(now) || hintBusy(now); }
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
  void reset() { _pending.clear(); responseReady = false; _checkpointUntil = 0; clearExportProgress(); clearHints(); }
}

/// Device-local preference shared with the reviewed QoL Options card.
/// Invalid/unavailable storage is distinct from an authoritative empty list.
class AndroidConversationProtection {
  static const key = 'dsqProtectedConversationsV1';
  static final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', caseSensitive: false);
  static final _route = RegExp(r'^/(?:[a-z]{2}(?:-[a-z0-9]{2,8})?/)?chat/([^/]+)/([^/]+)/?$', caseSensitive: false);

  static String? conversationId(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' ||
        !const {'spicychat.ai', 'www.spicychat.ai'}.contains(uri.host) ||
        uri.userInfo.isNotEmpty || (uri.hasPort && uri.port != 443)) {
      return null;
    }
    final match = _route.firstMatch(uri.path);
    if (match == null || !_uuid.hasMatch(match.group(1)!) || !_uuid.hasMatch(match.group(2)!)) {
      return null;
    }
    return match.group(2)!.toLowerCase();
  }

  static Set<String>? parse(Object? value) {
    if (value is! List || value.length > 1000 ||
        value.any((id) => id is! String || !_uuid.hasMatch(id))) {
      return null;
    }
    return value.cast<String>().map((id) => id.toLowerCase()).toSet();
  }

  // Unknown preferences must not silently authorize automatic cleanup.
  // Protect only exact resolved conversation URLs, not unrelated routes.
  static bool matches(String url, Set<String>? ids) {
    final id = conversationId(url);
    return id != null && (ids == null || ids.contains(id));
  }

  static bool permitsAutomaticSleep({required bool protected, required bool busy,
      required bool emergency, required bool explicitLightweight}) =>
      emergency || explicitLightweight || (!protected && !busy);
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
    // Only scoped, observed evidence may promote history in a retained document.
    // The native handler separately rejects manual/list promotions off foreground.
    if (type == 'DSQ_OPENED_PROMOTE' || type == 'DSQ_MESSAGE_METADATA_PATCH') return true;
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


// A confirmed unusable renderer may be recreated once, after returning to
// foreground. Never infer renderer death from a timed-out JavaScript probe.
class AndroidRendererRecoveryPolicy {
  static bool permitsAutomatic({
    required bool confirmedExit, required bool didCrash,
    required bool wasBackground, required bool safeRoute,
    required bool chatRoute, required bool freshChatCheckpoint,
    required bool interruptedWork, required bool recentlyAttempted,
  }) => confirmedExit && !didCrash && wasBackground && safeRoute &&
      !interruptedWork && !recentlyAttempted &&
      (!chatRoute || freshChatCheckpoint);
}
