#!/usr/bin/env bash
# Checks on a real Android system that the Station keeps listening, and can still open its camera,
# with the screen off and with the app swiped away, and that a silenced microphone raises the alarm.
# Needs one running emulator or connected phone.
# The microphone must hear something: an emulator needs -allow-host-audio and a host sound source.
# With pipefail, never use grep -q here: it stops reading early, and the command before it then fails.
set -euo pipefail
cd "$(dirname "$0")/.."
app=com.tensortlabs.lullacast
adb="${ANDROID_HOME:?}/platform-tools/adb"
abi=$("$adb" shell getprop ro.product.cpu.abi | tr -d '\r')
case "$abi" in x86_64) platform=android-x64 ;; *) platform=android-arm64 ;; esac

flutter build apk --debug --target-platform "$platform" -t integration_test/background_test.dart
"$adb" install -r -g build/app/outputs/flutter-apk/app-debug.apk
"$adb" logcat -c
"$adb" shell am start -n "$app/.MainActivity"

service() { "$adb" shell dumpsys activity services "$app"; }
fail() {
  echo "FAILED: $1"
  "$adb" logcat -d | grep -E 'flutter|Lullacast|AndroidRuntime|ForegroundService' | tail -80
  exit 1
}

while IFS= read -r line; do
  case "$line" in
    *'LULLACAST_DO screen-off'*)
      service | grep 'isForeground=true' > /dev/null || fail 'the service is not in the foreground'
      "$adb" shell dumpsys notification --noredact | grep 'Listening to your baby' > /dev/null ||
        fail 'no notification says it is listening'
      "$adb" shell input keyevent KEYCODE_SLEEP
      echo 'screen off' ;;
    *'LULLACAST_DO swipe-away'*)
      # What swiping the app out of the recent apps list does.
      task=$("$adb" shell am stack list | grep "$app" | grep -oE 'taskId=[0-9]+' | head -1 | cut -d= -f2)
      "$adb" shell am stack remove "$task"
      echo 'app swiped away' ;;
    *'LULLACAST_DO mute-microphone'*)
      "$adb" shell cmd appops set --uid "$app" RECORD_AUDIO ignore
      echo 'microphone silenced' ;;
    *'LULLACAST_DO unmute-microphone'*)
      "$adb" shell cmd appops set --uid "$app" RECORD_AUDIO foreground
      echo 'microphone back' ;;
    *'LULLACAST_DO check-stopped'*)
      sleep 3
      if service | grep 'isForeground=true' > /dev/null; then fail 'the service outlived the Station'; fi
      echo 'service gone' ;;
    *LULLACAST_OK*) echo "ok:${line##*LULLACAST_OK}" ;;
    *LULLACAST_DONE*) echo PASSED; exit 0 ;;
    *'EXCEPTION CAUGHT'* | *'Timed out:'* | *'FATAL EXCEPTION'* | *'Some tests failed'*) fail "$line" ;;
  esac
done < <(timeout "${LIMIT:-900}" "$adb" logcat -v raw flutter:V AndroidRuntime:E '*:S')
fail 'no result in time'
