# Track Sales (Android and iPhone)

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

The Swift code in `ios/Runner/Tracking/` follows the Kotlin code below and answers the same calls.
What differs on iOS:

- iOS sends about one location a second whatever the interval; `Tracker.isDue` picks the ones to
  keep when driving, and `BestReading` the most accurate of each interval on foot, as on Android.
- iOS does not say why it closed the app, so "force closed" and "interrupted" are always inferred.
- After closing the app, iOS opens it again when the phone has moved about 500 m. The points in
  between are missing.
- The server's `android_version` holds, for example, `iOS 27.2`.

```sh
FLUTTER_XCODE_DEVELOPMENT_TEAM=YOUR_TEAM_ID \
FLUTTER_XCODE_API_BASE_URL=http://192.168.1.20:8000/api/v1 flutter run --profile
```

Profile builds open from the home screen; debug builds do not. Release builds need `https`.

## Tests

```sh
flutter test
(cd android && ./gradlew :app:testDebugUnitTest)
cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner \
  -destination 'platform=iOS Simulator,name=iPhone 17' API_BASE_URL=http://127.0.0.1:1/api/v1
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
| `Extras.kt` | Trip names, photos and profile picture: a queue of their own, sent once no location waits |
| `Photos.kt` | Turns an edited picture into a small JPG, and keeps pictures on the phone |
| `SyncJob.kt` | Uploads what is left when tracking is off |
| `Health.kt` | GPS, permission and battery settings, and the events their changes cause |
| `RouteCache.kt` | Keeps the routes of finished trips, so that their maps open at once |
| `PhoneSettings.kt` | Opens permission prompts and manufacturer settings |

## Sharing a walk or run

A finished walk or run can be shared as a picture from its details, which also open when it is
stopped. The code is in `lib/src/share/`. It needs no server request of its own.

| File | Role |
|---|---|
| `share_screen.dart` | Choice of template and format, the preview, and making the PNG from it |
| `share_card.dart` | The five templates, laid out at a third of their size in pixels |
| `share_map.dart` | The route on a dark map, and waiting for the map's background |
| `route_shape.dart` | The form of a route without a map |

- The shared picture is the preview itself, so a template is changed in one place.
- `TripFigures` in `trip.dart` works out speed and pace for both the details and the pictures.
- Calories, steps and elevation are not recorded, so no template shows them.
- Parts of a route that are not known stay empty. Without the map's background, for example
  offline, the route is drawn on a plain one.
- `Exports.kt` and `Tracker.swift` keep the picture where the other app can read it. Android removes
  it with the next one, at the sign-out, or when the app is opened an hour later; iOS when the
  share sheet closes.

## To check on real phones

Emulators and unit tests cannot show how manufacturers treat background apps. Test tracking for a
full day, a phone restart and the "background settings" button on Samsung, Vivo, Oppo, Xiaomi and
OnePlus phones. The manufacturer screens are undocumented and differ between versions.

Measure battery use as well: a full day at the interval you plan to use, once with this version and
once with 0.4.0, which uploaded every five minutes. The portal shows it under Reports > Tracking
health.

The app asks for the camera only when someone chooses to take a photo; the gallery is the system's
own picker and needs no permission. Editing is in `lib/src/screens/photo_editor.dart`.

## Releasing on Google Play

`.github/workflows/android-release.yml` runs all tests, builds the signed app and uploads it to a
testing track. It starts

- when a change of `version` in `pubspec.yaml` reaches `main`, if the repository variable
  `PLAY_AUTO_UPLOAD` is `true`. It then uploads to internal testing.
- by hand: GitHub > Actions > Android release > Run workflow, with a choice of internal or closed
  (`alpha`) testing.

It never publishes to everyone. Promote a tested release to production in the Play Console.

Google Play refuses a build number it has seen before, so raise the number after the `+` each time.

Set up once:

1. Create the app in the Play Console with the package `com.excellminds.fieldtracker`, and upload
   the first bundle there by hand. Google does not let a program do that.
2. In Google Cloud, enable the Google Play Android Developer API, create a service account and a
   JSON key for it. In the Play Console, under Users and permissions, invite its email address for
   this app only, with the permission to release to testing tracks.
3. In GitHub, under Settings > Environments, create `play-store`, allow only the branch `main`, and
   add these secrets:

| Secret | Value |
|---|---|
| `API_BASE_URL` | The server's `https` address |
| `ANDROID_KEYSTORE_BASE64` | The upload key file, from `base64 -i upload.jks` |
| `ANDROID_KEYSTORE_PASSWORD` | Its password, the same for the store and the key `upload` |
| `PLAY_SERVICE_ACCOUNT_JSON` | The whole JSON key of the service account |

4. Releases arrive as drafts to be sent out in the Play Console. Once the app's first release is
   out, set the repository variable `PLAY_RELEASE_STATUS` to `completed` to send them out at once.

Google signs what testers install with its own key. A phone with an APK from elsewhere has to
upload its waiting records and remove that app first.

## Google Play's rules

Google Play treats this as an employee monitoring app with background location. These parts exist
for its rules, so keep them when changing the code:

- `location_notice.dart`: shown on both kinds of phone before any location permission is asked and
  before the first trip
- `isMonitoringTool` in the Android manifest
- the notification during tracking
- the links to the privacy policy, `backend/app/privacy.html`, which the API serves at `/privacy`
  below its base address. It stays hidden (404) until no value in square brackets is left in it.

The app does not ask Android directly for the battery optimisation exemption, because Google Play
allows that only for listed uses. The engineer changes the setting instead.

Background location and the foreground service need declarations, each with a video, in the Play
Console.
