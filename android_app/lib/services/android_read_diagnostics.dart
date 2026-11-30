import 'package:flutter/widgets.dart';

/// Monotonic timing plus observed lifecycle boundaries. Background time is
/// not CPU time or proof that Android suspended the process.
class AndroidReadDiagnostics with WidgetsBindingObserver {
  AndroidReadDiagnostics._();
  static final instance = AndroidReadDiagnostics._();
  final Stopwatch _clock = Stopwatch()..start();
  bool _installed = false;
  bool _foreground = true;
  int _epoch = 0;
  int _backgroundMs = 0;
  int? _backgroundSince;
  int _eligible = 0, _excluded = 0, _canceled = 0, _eligibleMs = 0;

  void install() {
    if (_installed) return;
    _installed = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _epoch++;
    final now = _clock.elapsedMilliseconds;
    if (foreground) {
      _backgroundMs += now - (_backgroundSince ?? now);
      _backgroundSince = null;
    } else {
      _backgroundSince = now;
    }
    _foreground = foreground;
  }

  int get _backgroundTotal => _backgroundMs +
      (_backgroundSince == null ? 0 : _clock.elapsedMilliseconds - _backgroundSince!);

  ReadStamp start() => ReadStamp(_clock.elapsedMilliseconds,
      DateTime.now().millisecondsSinceEpoch, _epoch, _backgroundTotal, _foreground);

  ReadSample finish(ReadStamp stamp, {bool stale = false, bool canceled = false}) {
    final mono = _clock.elapsedMilliseconds - stamp.monotonicMs;
    final wall = DateTime.now().millisecondsSinceEpoch - stamp.wallMs;
    final background = (_backgroundTotal - stamp.backgroundMs).clamp(0, mono).toInt();
    final reason = canceled ? 'canceled' : stale ? 'stale-document' :
        (!stamp.foreground || !_foreground || stamp.epoch != _epoch) ? 'lifecycle-interrupted' :
        (wall - mono).abs() > 1000 ? 'wall-monotonic-disagreement' :
        mono >= 30000 ? 'unattributed-long-wait' : 'none';
    final sample = ReadSample(mono, wall, background, reason);
    if (sample.eligible) {
      _eligible++;
      _eligibleMs += mono;
    } else {
      _excluded++;
      if (canceled) _canceled++;
    }
    return sample;
  }

  String get summary => 'eligibleReads=$_eligible; excludedReads=$_excluded; '
      'canceledReads=$_canceled; eligibleMeanMs=${_eligible == 0 ? "not-measured" : (_eligibleMs / _eligible).toStringAsFixed(1)}';
}

class ReadStamp {
  final int monotonicMs, wallMs, epoch, backgroundMs;
  final bool foreground;
  const ReadStamp(this.monotonicMs, this.wallMs, this.epoch, this.backgroundMs, this.foreground);
}

class ReadSample {
  final int monotonicMs, wallMs, observedBackgroundMs;
  final String reason;
  const ReadSample(this.monotonicMs, this.wallMs, this.observedBackgroundMs, this.reason);
  bool get eligible => reason == 'none';
  String get fields => 'sampleEligible=$eligible exclusion=$reason '
      'monotonicMs=$monotonicMs wallMs=$wallMs observedBackgroundMs=$observedBackgroundMs '
      'foregroundElapsedMs=${monotonicMs - observedBackgroundMs}';
}

class AndroidReadCanceled implements Exception {
  final String reason;
  const AndroidReadCanceled(this.reason);
  @override
  String toString() => 'AndroidReadCanceled($reason)';
}
