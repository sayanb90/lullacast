# Shared by the tests that drive a real Android system from outside.
# Needs one running emulator or connected phone.
#
# With pipefail, never use grep -q on adb output: it stops reading early, and adb then fails.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
app=com.tensortlabs.lullacast
adb="${ANDROID_HOME:?}/platform-tools/adb"

install() { # <dart entry point> [application id suffix]
  local abi platform=android-arm64
  abi=$("$adb" shell getprop ro.product.cpu.abi | tr -d '\r')
  if [ "$abi" = x86_64 ]; then platform=android-x64; fi
  flutter build apk --debug --target-platform "$platform" -t "$1" -P "lullacastSuffix=${2:-}"
  "$adb" install -r -g build/app/outputs/flutter-apk/app-debug.apk
}

launch() { "$adb" shell am start -n "$1/$app.MainActivity"; }

swipe_away() { # What swiping an app out of the recent apps list does.
  local task
  task=$("$adb" shell am stack list | grep "$1/" | grep -oE 'taskId=[0-9]+' | head -1 | cut -d= -f2)
  "$adb" shell am stack remove "$task"
}

in_foreground() { # Android matches names loosely, so pick out exactly this app's services.
  "$adb" shell dumpsys activity services |
    awk -v app=" $1/" '/ServiceRecord\{/ { ours = index($0, app) } ours' |
    grep 'isForeground=true' > /dev/null
}

shows() { # <application id> <text in one of its notifications>
  "$adb" shell dumpsys notification --noredact |
    awk -v app="pkg=$1 " '/NotificationRecord\(/ { ours = index($0, app) } ours' |
    grep -F "$2" > /dev/null
}

mic() { # <application id> <ignore | foreground>
  "$adb" shell cmd appops set --uid "$1" RECORD_AUDIO "$2"
  sleep 2
  describe_mic "$1"
}

describe_mic() { # What Android thinks is happening to this app's microphone.
  "$adb" shell cmd appops get "$1" RECORD_AUDIO | sed 's/^/    appops: /' || true
  "$adb" shell dumpsys audio | grep -i 'silenced' | tail -3 | sed 's/^/    audio: /' || true
  "$adb" shell dumpsys media.audio_policy | grep -i 'silenced' | tail -3 | sed 's/^/    policy: /' || true
}

fail() {
  echo "FAILED: $1"
  "$adb" logcat -d | grep -E 'flutter|Lullacast|AndroidRuntime|ForegroundService' | tail -80
  exit 1
}

# Calls `act <action>` for each LULLACAST_DO line, until the test reports how it went.
follow() {
  local line
  # On its own channel, because adb would otherwise swallow the lines still to come.
  while IFS= read -r line <&3; do
    case "$line" in
      *'LULLACAST_DO '*) act "$(echo "${line##*LULLACAST_DO }" | tr -d '\r')" ;;
      *LULLACAST_OK*) echo "ok:${line##*LULLACAST_OK}" ;;
      *LULLACAST_DONE*) echo PASSED; return 0 ;;
      *'EXCEPTION CAUGHT'* | *'Timed out:'* | *'FATAL EXCEPTION'* | *'Some tests failed'*) fail "$line" ;;
    esac
  done 3< <(timeout "${LIMIT:-900}" "$adb" logcat -v raw flutter:V AndroidRuntime:E '*:S')
  fail 'no result in time'
}
