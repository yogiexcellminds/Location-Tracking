# Field Tracker (Android)

Needs Flutter 3.50 or newer, the Android SDK and Java 17 or newer. Android 8.0 is the oldest
supported version.

```sh
flutter pub get
flutter run        # on an emulator, with the backend running on the same computer
```

For a real phone, give the address of the computer running the backend:

```sh
ORG_GRADLE_PROJECT_apiBaseUrl=http://192.168.1.20:8000/api/v1 flutter run
```

Release builds refuse an address that is not `https`, and are signed only if
`android/key.properties` exists (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`).

## iPhone

The iPhone app only shows trips: sign-in, My trips, details and map. Recording exists on Android
only. `ios/Runner/TripViewer.swift` answers the same calls as `TrackerChannel.kt`.

```sh
FLUTTER_XCODE_DEVELOPMENT_TEAM=YOUR_TEAM_ID \
FLUTTER_XCODE_API_BASE_URL=http://192.168.1.20:8000/api/v1 flutter run --profile
```

Profile builds open from the home screen; debug builds do not. Release builds need `https`.

## Tests

```sh
flutter test
cd android && ./gradlew :app:testDebugUnitTest
```

## Design

The Kotlin code in `android/app/src/main/kotlin/.../tracking/` does all recording and uploading,
because Android may run it with no Flutter screen present. Flutter only shows state and sends
commands, through `TrackerChannel.kt` and `lib/src/tracking/tracker_platform.dart`.

| File | Role |
|---|---|
| `Tracker.kt` | Sign-in, sessions, recording, and working out what happened after a restart |
| `TrackingService.kt` | Foreground service: locations, setting changes, upload timing |
| `Outbox.kt` | Encrypted, durable queue of records the server has not confirmed |
| `SyncEngine.kt` | Uploads the queue in order |
| `SyncJob.kt` | Uploads what is left when tracking is off |
| `Health.kt` | GPS, permission and battery settings, and the events their changes cause |
| `PhoneSettings.kt` | Opens permission prompts and manufacturer settings |

## To check on real phones

Emulators and unit tests cannot show how manufacturers treat background apps. Test tracking for a
full day, a phone restart and the "background settings" button on Samsung, Vivo, Oppo, Xiaomi and
OnePlus phones. The manufacturer screens are undocumented and differ between versions.

If the app is published on Google Play, the background location permission and the battery
optimisation exemption both need a declaration and Google's approval.
