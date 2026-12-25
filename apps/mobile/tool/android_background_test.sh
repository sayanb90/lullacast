#!/usr/bin/env bash
# The Station keeps listening, and can still open its camera, with the screen off and with the app
# swiped away. A silenced microphone raises the alarm, which proves the test can hear.
#
# The microphone must hear something. On an emulator, start it with -grpc 8554 and run
# tool/emulator_microphone.py 8554 beside it.
source "$(dirname "$0")/android_test_lib.sh"

act() {
  echo "- $1"
  case "$1" in
    screen-off)
      in_foreground "$app" || fail 'the service is not in the foreground'
      shows "$app" 'Listening to your baby' || fail 'no notification says it is listening'
      "$adb" shell input keyevent KEYCODE_SLEEP ;;
    swipe-away) swipe_away "$app" ;;
    mute-microphone) mic "$app" ignore ;;
    unmute-microphone) mic "$app" foreground ;;
    check-stopped)
      sleep 3
      if in_foreground "$app"; then fail 'the service outlived the Station'; fi ;;
    *) fail "unknown action $1" ;;
  esac
}

install integration_test/background_test.dart
"$adb" logcat -c
launch "$app"
follow
