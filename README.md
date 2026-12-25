# Lullacast

A phone-to-phone monitor for babies and pets. One phone is the **Station**, beside the baby or pet. The others are
**Caregivers**: they listen, watch and talk back. Sound and video go directly between the phones, never through a server.

**State:** early test app. Both phones must be on the same Wi-Fi and the Station must stay on screen. Do not rely on it to watch
over anyone.

| Path | What |
|---|---|
| `apps/mobile` | The Flutter app |
| `packages/core` | Pairing, signed messages, the same Wi-Fi link, and the rules for when a link counts as lost |
| `packages/profiles` | What differs between a baby and a pet. A new audience is a new profile |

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
