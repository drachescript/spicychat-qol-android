import 'dart:async';

/// Tracks mutations started by a single Options route. The owner drains this
/// lane after the route is disposed; no main WebView refresh from dispose().
/// Failed writes also mark the route dirty because a multi-key mutation can
/// partially commit before returning an error.
class AndroidOptionsChanges {
  final _pending = <Future<void>>{};
  bool _changed = false;
  bool _closed = false;

  Future<T> track<T>(Future<T> Function() operation) {
    if (_closed) {
      return Future<T>.error(StateError('Options route has closed'));
    }
    _changed = true;
    final result = Future<T>.sync(operation);
    final settled = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _pending.add(settled);
    unawaited(settled.then<void>((_) { _pending.remove(settled); }));
    return result;
  }

  Future<bool> finish() async {
    _closed = true;
    await Future.wait(_pending.toList(growable: false));
    return _changed;
  }
}
