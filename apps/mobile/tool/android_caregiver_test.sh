#!/usr/bin/env bash
# The Caregiver's phone, locked, keeps playing sound, and rings and says why when the Station's
# microphone or connection dies. Its own microphone is open only while somebody talks. The Station is a second copy of the app on the same device. Needs an
# emulator.
#
# The microphone must hear something. On an emulator, start it with -grpc 8554 and run
# tool/emulator_sound.py room 8554 beside it.
source "$(dirname "$0")/android_test_lib.sh"
other="$app.otherphone"

# Only the system may press a button in the app's notification, so act as the system. It restarts the
# connection to the phone, so do it before following the log. Phones from a shop do not allow it.
"$adb" root > /dev/null
"$adb" wait-for-device

# Listens to the speaker itself.
alarm_sounding() {
  "${SOUND_PYTHON:-python3}" tool/emulator_sound.py alarm 8554
}

stopped_notice_waiting() {
  "$adb" shell dumpsys alarm | grep -E "^ *tag=.*$app/.*StoppedReceiver" > /dev/null
}

recording() { # Whether this app has the microphone open now.
  "$adb" shell cmd appops get "$1" RECORD_AUDIO | grep -F '(running)' > /dev/null
}

describe_recordings() { # What Android says about every app that is recording.
  "$adb" shell "date +%T.%N; pm list packages -U $app; cmd appops get $app RECORD_AUDIO;
    dumpsys audio | grep -A12 -i 'RecordActivityMonitor'" | sed 's/^/    /' || true
}

act() {
  echo "- $1"
  case "$1" in
    expect-microphone-open)
      local open=
      for _ in $(seq 1 10); do
        describe_recordings
        if recording "$app"; then open=yes; break; fi
        sleep 0.2
      done
      [ "$open" ] || fail 'talking does not open the microphone' ;;
    expect-microphone-closed)
      sleep 1
      describe_recordings
      if recording "$app"; then fail 'the microphone is open although nobody is talking'; fi ;;
    lock) "$adb" shell input keyevent KEYCODE_SLEEP ;;
    swipe-away) swipe_away "$app" ;;
    expect-status)
      if alarm_sounding; then fail 'it rings although nothing is wrong'; fi
      in_foreground "$app" || fail 'the service is not in the foreground'
      shows "$app" 'Listening to your baby' || fail 'the notification does not say it is listening'
      stopped_notice_waiting || fail 'nothing would say that the app had stopped' ;;
    mute-other-phone) mic "$other" ignore ;;
    unmute-other-phone) mic "$other" foreground ;;
    stop-other-phone) "$adb" shell am force-stop "$other" ;;
    expect-alarm)
      sleep 2
      alarm_sounding || fail 'no alarm comes out of the speaker'
      shows "$app" 'We can no longer hear your baby' || fail 'no notification says why it rings'
      if shows "$app" 'Listening to your baby'; then fail 'it still claims to be listening'; fi ;;
    press-silence)
      "$adb" shell am broadcast -n "$app/$app.SilenceReceiver" > /dev/null ;;
    expect-quiet)
      if alarm_sounding; then fail 'the alarm still sounds'; fi
      shows "$app" 'We can no longer hear your baby' || fail 'silencing hid the problem' ;;
    expect-no-alarm)
      if shows "$app" 'We can no longer hear your baby'; then fail 'the old alarm is still shown'; fi
      shows "$app" 'Listening to your baby' || fail 'it does not say it is listening again' ;;
    expect-nothing-left)
      if in_foreground "$app"; then fail 'the service outlived the monitoring'; fi
      if stopped_notice_waiting; then fail 'it would wrongly say that the app had stopped'; fi ;;
    *) fail "unknown action $1" ;;
  esac
}

install integration_test/other_phone.dart .otherphone
install integration_test/caregiver_test.dart
"$adb" logcat -c
launch "$other"
for _ in $(seq 1 60); do
  if "$adb" logcat -d -v raw flutter:V '*:S' | grep LULLACAST_OTHER_PHONE_READY > /dev/null; then break; fi
  sleep 1
done
launch "$app"
follow
