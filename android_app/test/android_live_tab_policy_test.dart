import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_live_tab_policy.dart';

void main() {
  test('confirmed background renderer recovery is bounded and preserves uncertain chat state', () {
    bool eligible({bool confirmed=true,bool crash=false,bool background=true,
        bool safe=true,bool chat=false,bool checkpoint=false,bool work=false,bool recent=false}) =>
      AndroidRendererRecoveryPolicy.permitsAutomatic(confirmedExit:confirmed,
        didCrash:crash,wasBackground:background,safeRoute:safe,chatRoute:chat,
        freshChatCheckpoint:checkpoint,interruptedWork:work,recentlyAttempted:recent);
    expect(eligible(),isTrue);
    expect(eligible(chat:true,checkpoint:true),isTrue);
    expect(eligible(chat:true),isFalse);
    expect(eligible(confirmed:false),isFalse);
    expect(eligible(crash:true),isFalse);
    expect(eligible(background:false),isFalse);
    expect(eligible(safe:false),isFalse);
    expect(eligible(work:true),isFalse);
    expect(eligible(recent:true),isFalse);
  });

  test('hard budgets and safe fallback on unknown QoL or memory pressure', () {
    for (final mode in AndroidLiveTabMode.values) {
      expect(AndroidLiveTabPolicy.capacity(mode, enabled:true, reviewed:true, now:100, pressureUntil:0),mode.capacity);
      expect(AndroidLiveTabPolicy.capacity(mode, enabled:false, reviewed:true, now:100, pressureUntil:0),1);
      expect(AndroidLiveTabPolicy.capacity(mode, enabled:true, reviewed:false, now:100, pressureUntil:0),1);
      expect(AndroidLiveTabPolicy.capacity(mode, enabled:true, reviewed:true, now:100, pressureUntil:101),1);
    }
  });
  test('background operation allowlist refuses desktop and destructive actions', () {
    const q='DS_GENERATION_QUOTA_RESEARCH';
    const e='DS_CHAT_EXPORT_CHECKPOINT';
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime(q,'record'),isTrue);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime(q,'pending'),isTrue);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime(q,'clear'),isFalse);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime(q,'resetEstimate'),isFalse);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime(e,'append'),isTrue);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime(e,'settings-clear'),isFalse);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime('DS_ANDROID_CHAT_EXPORT_STREAM','open'),isFalse);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime('DS_SCT_MANAGED','record'),isFalse);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime('DS_LARGE_STORAGE_SET',null),isFalse);
  });
  test('real export progress renews a short lease; stalled or ended work expires', () {
    final work=AndroidLiveTabWork();
    const id='01234567-89ab-cdef-0123-456789abcdef';
    const other='01234567-89ab-cdef-0123-456789abcdee';
    work.exportProgress(id,'start',100);
    work.exportProgress(other,'touch',110000);
    expect(work.exportBusy(120100),isFalse);
    work.exportProgress(id,'touch',130000);
    expect(work.exportBusy(249999),isTrue);
    expect(work.exportBusy(250000),isFalse);
    work.exportProgress(id,'touch',251000);
    work.exportProgress(id,'end',252000);
    expect(work.exportBusy(252001),isFalse);
    work.exportProgress(id,'start',253000);
    work.clearExportProgress();
    expect(work.exportBusy(253001),isFalse);
  });
  test('observations are bounded, deduplicated and never generate a request', () {
    final work=AndroidLiveTabWork();
    const id='01234567-89ab-cdef-0123-456789abcdef';
    work.pending('not-a-uuid',10);
    expect(work.busy(10),isFalse);
    work.pending(id,10);
    work.pending(id,20);
    expect(work.busy(21),isTrue);
    work.terminal(id,success:true,hidden:true);
    expect(work.busy(22),isFalse);
    expect(work.responseReady,isTrue);
    work.reset();
    expect(work.responseReady,isFalse);
    work.pending(id,30);
    expect(work.busy(30+AndroidLiveTabWork.retentionMs),isFalse);
    expect(AndroidLiveTabPolicy.terminalGeneration({'status':408}),isFalse);
    expect(AndroidLiveTabPolicy.terminalGeneration({'status':429}),isTrue);
    expect(AndroidLiveTabPolicy.terminalGeneration({'outcome':'success'}),isTrue);
  });
}
