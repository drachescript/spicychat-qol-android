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
launch() {
  adb shell am start -W -n "$pkg/$pkg.MainActivity" | tee "$out/launch-$1.txt"
  grep -F 'Status: ok' "$out/launch-$1.txt"
  for i in $(seq 1 30); do
    if adb shell run-as "$pkg" cat files/logs/spicychat-qol.log > "$out/startup-$1.txt" 2>/dev/null && grep -F 'Settings service initialized' "$out/startup-$1.txt"; then break; fi
    sleep 2
  done
  grep -F 'Application process starting' "$out/startup-$1.txt"
  grep -F 'Settings service initialized' "$out/startup-$1.txt"
  adb shell pidof "$pkg" | tee "$out/pid-$1.txt"
  test -s "$out/pid-$1.txt"
  adb shell dumpsys activity activities > "$out/activities-$1.txt"
  grep -F "$pkg" "$out/activities-$1.txt" >/dev/null
}
launch first
adb shell am force-stop "$pkg"
launch restart
adb logcat -d -s AndroidRuntime:E > "$out/android-runtime.txt"
if grep -F "Process: $pkg" "$out/android-runtime.txt"; then echo 'Application crash detected'; exit 1; fi
echo 'PASS: isolated offline Android startup and restart; not live WebView compatibility certification'
