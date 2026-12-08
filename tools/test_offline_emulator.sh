#!/usr/bin/env bash
set -euo pipefail
pkg=uk.drache.spicychatqol
apk="$GITHUB_WORKSPACE/candidate-android/android_app/build/app/outputs/flutter-apk/app-debug.apk"
out="$GITHUB_WORKSPACE/evidence/emulator"
mkdir -p "$out"
# No account, no live generation, no network-capable app. Verify actual APK manifest.
tools=$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)
"$tools/aapt" dump permissions "$apk" > "$out/permissions.txt"
if grep -F 'android.permission.INTERNET' "$out/permissions.txt"; then
  echo 'Offline guard failed: APK has INTERNET permission'; exit 1
fi
adb wait-for-device
adb shell getprop ro.build.version.sdk > "$out/api-level.txt"
adb install -r "$apk"
adb shell pm clear "$pkg"
adb logcat -c
capture() {
  adb logcat -d -s AndroidRuntime:E > "$out/android-runtime.txt" || true
  adb logcat -d -t 1200 > "$out/logcat-tail.txt" || true
  adb shell dumpsys activity activities > "$out/activities-final.txt" || true
  adb shell run-as "$pkg" cat files/logs/spicychat-qol.log > "$out/app-log-final.txt" 2>/dev/null || true
}
trap capture EXIT
# Android reports sys.boot_completed before all services have finished settling.
adb shell cmd package resolve-activity --brief "$pkg/$pkg.MainActivity" > "$out/resolved-activity.txt"
launch() {
  # am start -W has a short OS-defined wait that is not the app readiness test.
  # Keep its result for diagnostics, then independently require real readiness.
  adb shell am start -W -n "$pkg/$pkg.MainActivity" | tee "$out/launch-$1.txt"
  grep -E '^Status: (ok|timeout)' "$out/launch-$1.txt"
  for i in $(seq 1 60); do
    adb shell dumpsys activity activities > "$out/activities-$1.txt"
    adb shell run-as "$pkg" cat files/logs/spicychat-qol.log > "$out/startup-$1.txt" 2>/dev/null || true
    adb shell pidof "$pkg" > "$out/pid-$1.txt" || true
    if test -s "$out/pid-$1.txt" && grep -F 'Settings service initialized' "$out/startup-$1.txt" >/dev/null &&
      grep -E '(topResumedActivity|mResumedActivity|ResumedActivity).*uk\.drache\.spicychatqol/.*MainActivity' "$out/activities-$1.txt" >/dev/null; then
      break
    fi
    sleep 2
  done
  grep -F 'Application process starting' "$out/startup-$1.txt"
  grep -F 'Settings service initialized' "$out/startup-$1.txt"
  test -s "$out/pid-$1.txt"
  grep -E '(topResumedActivity|mResumedActivity|ResumedActivity).*uk\.drache\.spicychatqol/.*MainActivity' "$out/activities-$1.txt"
}
launch first
adb shell am force-stop "$pkg"
launch restart
# Require two distinct initialization records, not just stale logs from the first launch.
test "$(grep -c 'Application process starting' "$out/startup-restart.txt")" -ge 2
test "$(grep -c 'Settings service initialized' "$out/startup-restart.txt")" -ge 2
adb logcat -d -s AndroidRuntime:E > "$out/android-runtime.txt"
if grep -F "Process: $pkg" "$out/android-runtime.txt"; then echo 'Application crash detected'; exit 1; fi
echo 'PASS: isolated offline Android startup and restart; not live WebView compatibility certification'
