# Lullacast

A phone-to-phone monitor for babies and pets. One phone is the **Station**, beside the baby or pet. The others are
**Caregivers**: they listen, watch and talk back. Sound and video go directly between the phones, never through a server.

**State:** early test app. Both phones must be on the same Wi-Fi. An Android Station can turn its screen off; an iPhone Station must
stay on screen. An Android Caregiver can be locked; the same on an iPhone is untested. Do not rely on it to watch over anyone.

| Path | What |
|---|---|
| `apps/mobile` | The Flutter app |
| `packages/core` | Pairing, signed messages, the same Wi-Fi link, and the rules for when a link counts as lost |
| `packages/profiles` | What differs between a baby and a pet. A new audience is a new profile |
| `packages/sounds` | Lullabies and calming sounds, made by our own code. Its README has the rights and the measured levels |
| `tools/sound-model` | Which on-device model hears cries and whines, measured on real clips. Not part of the app |
| `services/api` | The small server that introduces two phones away from home. Not deployed; the app does not use it yet |
| `night-runs` | Logs of whole nights on real phones. `dart run tool/check_night_runs.dart` says whether they prove the Station works |

## Run it

Needs [Flutter](https://docs.flutter.dev/get-started/install) 3.50 or later.

    flutter pub get
    cd apps/mobile
    flutter run            # with a phone connected

For an iPhone, first open `apps/mobile/ios/Runner.xcworkspace` in Xcode and choose your team under Signing & Capabilities. A free
Apple ID works for your own phone; the app then stops opening after 7 days and has to be installed again.

## Check it

    flutter analyze
    (cd packages/core && dart test)
    (cd packages/profiles && dart test)
    (cd apps/mobile && flutter test)

With an Android emulator or phone connected, these check a phone with its screen off and the app swiped away: that the Station keeps
listening, and that the Caregiver keeps playing sound and rings when something breaks. CI runs both on every pull request, and builds
the iPhone app:

    apps/mobile/tool/android_background_test.sh
    apps/mobile/tool/android_caregiver_test.sh
