import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_live_tab_policy.dart';

void main() {
  const wall = 1800000000000;
  Map<String, dynamic> hint({String id = 'doc1', String tab = 'surface-1',
    int epoch = 4, int generation = 1, int exports = 0,
    int at = wall, int until = wall + 900000}) => {
      'schema': 1, 'instanceId': id, 'tabId': tab, 'epoch': epoch,
      'generation': generation, 'chatExport': exports,
      'observedAt': at, 'expiresAt': until,
    };
  bool receive(AndroidLiveTabWork work, Map<String, dynamic> row, {int now = 10}) =>
      work.activity(row, instanceId: 'doc1', tabId: 'surface-1', epoch: 4, wall: wall, now: now);
  test('hints bind to exact document, surface, epoch and bounded count/time', () {
    final work = AndroidLiveTabWork();
    expect(receive(work, hint(id: 'old')), isFalse);
    expect(receive(work, hint(tab: 'other')), isFalse);
    expect(receive(work, hint(epoch: 3)), isFalse);
    expect(receive(work, hint(generation: 65)), isFalse);
    expect(receive(work, hint(until: wall + 900001)), isFalse);
    expect(receive(work, hint(at: wall + 10000, until: wall + 10000)), isFalse);
    expect(receive(work, hint()), isTrue);
    expect(work.busy(10), isTrue);
    expect(work.busy(900010), isFalse);
  });
  test('activity completion cannot erase native pending or checkpoint work', () {
    final work = AndroidLiveTabWork();
    const request = '12345678-1234-1234-1234-123456789abc';
    work.pending(request, 10);
    work.checkpoint(10);
    expect(receive(work, hint()), isTrue);
    expect(receive(work, hint(generation: 0, until: wall)), isTrue);
    expect(work.busy(11), isTrue);
    work.terminal(request, success: true, hidden: true);
    expect(work.responseReady, isTrue);
    expect(work.busy(12), isTrue);
    work.releaseCheckpoint();
    expect(work.busy(13), isFalse);
  });
  test('renewed export hints and stale samples', () {
    final work = AndroidLiveTabWork();
    expect(receive(work, hint(generation: 0, exports: 1)), isTrue);
    expect(receive(work, hint(at: wall - 1)), isFalse);
    expect(work.busy(10), isTrue);
    work.reset();
    expect(work.busy(10), isFalse);
  });
}
