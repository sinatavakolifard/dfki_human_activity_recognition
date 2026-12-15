# CLAUDE.md — dfki_human_activity_recognition

Flutter app (Android + iOS) that records IMU sensor data (accelerometer,
gyroscope, magnetometer) at 34 Hz for HAR research. Sessions save locally
as CSV; optionally upload (gzipped) to the sibling `../dfki_har_backend`
FastAPI service.

## Stack

- Flutter SDK `^3.10.4` (developed against Flutter 3.38.5 / Dart 3.10.4)
- Material 3 theme (`lib/theme.dart`)
- App id: `de.dfki.harapp` on both platforms (Android `applicationId` + `namespace`, iOS `PRODUCT_BUNDLE_IDENTIFIER`). Fixed for good once published
- Key deps (see `pubspec.yaml`): `sensors_plus`, `shared_preferences`,
  `path_provider`, `uuid`, `intl`, `share_plus`, `http`, `crypto`,
  `wakelock_plus`
- No state-management library. Screens hold their own `State`; the
  `StorageService` instance is passed down via constructors, and
  HomeScreen's `UploadQueue` to Sessions / Preferences.

## Directory map

```
lib/
  main.dart      # bootstraps StorageService, routes first-launch
  theme.dart     # Material 3 theme factory
  models/        # plain data classes — see lib/models/CLAUDE.md
  services/      # StorageService, SensorService, HarApi, UploadQueue,
                 # RecordingKeepAlive — see lib/services/CLAUDE.md
  screens/       # 5 screens, see lib/screens/CLAUDE.md
test/            # theme smoke test, HarApi, UploadQueue, ticker, storage tests
config/          # backend.example.json; real backend.json is gitignored
tool/            # check_backend_config.sh (iOS release build check)
android/         # AndroidManifest, MainActivity channel + RecordingService
ios/             # Info.plist with NSMotionUsageDescription
pubspec.yaml
analysis_options.yaml  # flutter_lints defaults, excludes build/ + platform dirs
```

## Cross-cutting invariants

- **Anonymous UUID identity.** Generated locally on first run
  (`StorageService.ensureUserProfile`), stored in SharedPreferences under
  `user_profile_v1`. No login, no account system, no server-assigned IDs.
  Backend accepts whatever UUID the client sends.
- **Consent gate.** First launch shows `ConsentScreen`; nothing else is
  reachable until `consent_accepted_v3` is `true`. `_Router` in
  `main.dart:33` implements the branch. **Bump the key's version whenever
  the consent text changes materially** so existing users re-consent
  (v1 → v2 when backend uploads shipped, v2 → v3 when uploads became on
  by default). Returning users with a
  profile go from consent straight to Home.
- **34 Hz is the target sample rate.** Wired at
  `HomeScreen._targetHz = 34` (`home_screen.dart:27`) and
  `SensorService(targetHz: 34)`. The `SensorSample.csvHeader` order and the
  backend's expected columns match this — don't reorder without touching
  every consumer.
- **CSV columns, in order:**
  `timestamp_ms,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z,mag_x,mag_y,mag_z`.
  This exact schema is what pandas / the backend expect. Kept in
  `SensorSample.csvHeader` + `SensorSample.toCsvRow` — change both together.
- **Upload on by default, user can turn it off.** Recordings are saved
  on-device and uploaded unless the user turns off the toggle in
  `PreferencesScreen` (`backend_upload_opt_in`, default `true`). The
  consent screen and the privacy policy both say so: keep all three in
  step, and bump the consent key if the default changes again. Backend URL +
  API key are compile-time values (`BackendEndpoint.fromBuild`, read from
  `--dart-define-from-file=config/backend.json`; template in
  `config/backend.example.json`, the real file is gitignored). A build
  without them hides every upload control. Release builds refuse to
  build without them (or with the example values): Android in
  `android/app/build.gradle.kts` (`preReleaseBuild`), iOS via the "Check
  Backend Config" Xcode build phase running `tool/check_backend_config.sh`.
  Debug/profile builds skip the check. The key ships inside the app
  binary, so treat it as an abuse filter, not a secret. The backend accepts
  several keys at once (`HAR_API_KEY=new,old`), so a key change ships in an
  app update without locking out older installs.
- **Deletes hit the server first, then the device.** Per-session delete and
  "Delete all" call the backend before touching local data, so a failed
  server delete leaves the local record (which knows what was uploaded) for
  a retry. "Delete all" lets the user fall back to a device-only wipe.
- **Upload never destroys the local CSV.** A failed upload just leaves
  `uploadedAt = null` in the session index; `UploadQueue` retries it and
  the user can retry from `SessionsScreen`. If you add auto-cleanup, gate
  it on `isUploaded`.
- **Every upload goes through `UploadQueue`.** Don't call
  `HarApi.uploadSession` from a screen: the queue dedups concurrent sends,
  drives the spinners, and blocks uploads during deletes
  (`whileBlocked`) so nothing lands on the server after it was erased.
- **User-supplied text (description) is always trimmed before persisting.**
  Empty strings become `null`, not `""`, in `SessionMetadata`.

## Backend integration

Talks to `../dfki_har_backend`. `lib/services/har_api.dart` is the only
client. Every request sends `X-API-Key` (shared, compiled in) **and**
`X-Device-Secret` (`StorageService.deviceSecret`, per install). The
shared key alone can't read or delete anyone's data, so losing the secret
(e.g. clearing app storage) means the app can no longer delete what it
uploaded. 403 = this secret doesn't own the user id. Contract summary:

- `PUT /v1/users/{userId}` — profile upsert (age, height_cm, weight_kg,
  gender). Called before every session upload — idempotent.
- `POST /v1/sessions` — multipart: JSON `metadata` field + gzipped CSV
  `file` field. Server re-validates `csv_sha256` and `csv_uncompressed_bytes`;
  the client must send the truth (see `HarApi.uploadSession:83-105`).
  Answers 201 for a new session and 200 for a retry of one the server
  already has; 409 only for a genuine id clash.
- `DELETE /v1/sessions/{id}` — Sessions screen delete of an uploaded session.
- `DELETE /v1/users/{userId}` — Preferences "Delete all"; erases the profile
  and all uploaded sessions server-side.
- `GET /health` — not called by the app any more; handy for checking a
  deployment with curl.

Gender enum ↔ backend string mapping is centralized in
`_genderApiValue` (`har_api.dart:135`). Keep it stable — the backend just
stores whatever string it gets.

`HAR_BACKEND_URL` values (from README):
- Android emulator: `http://10.0.2.2:8000`
- iOS simulator: `http://localhost:8000`
- Deployed / LAN: the reachable URL

Cleartext HTTP works in debug; Android release blocks HTTP by default, so
the deployed backend must be behind TLS (Caddy in the backend repo).

## Platform notes

- **Android** (`android/app/src/main/AndroidManifest.xml`): declares
  `INTERNET` permission + `uses-feature` for accelerometer, gyroscope, and
  compass, all marked `required="true"`. No runtime permissions needed for
  IMU at 34 Hz.
- **Android background recording**: `RecordingService.kt` (foreground
  service, type `health`, `stopWithTask`) + `MainActivity.kt`
  (`de.dfki.harapp/recording_service` method channel: `start` / `stop`;
  asks for `POST_NOTIFICATIONS` on 13+). The service does no sensor work:
  it keeps the process foreground and holds a partial wake lock so the
  Dart sampling timer and `sensors_plus` listeners keep running. The
  `health` type needs `HIGH_SAMPLING_RATE_SENSORS` on Android 14+ — don't
  drop that permission or `startForeground` throws. If the user swipes the
  app away mid-recording, the engine dies with the activity: the CSV up to
  the last flush stays on disk but the session is not in the index.
- **iOS** (`ios/Runner/Info.plist`): `NSMotionUsageDescription` explains
  motion sensor usage; `ITSAppUsesNonExemptEncryption=false`.
  `ios/Runner/PrivacyInfo.xcprivacy` declares the collected data types —
  update it (and the privacy policy in the backend repo) whenever
  `HarApi` starts sending something new.
- **Android release signing** (`android/app/build.gradle.kts`): reads
  `android/key.properties` (gitignored; template
  `android/key.properties.example`). Missing → release APKs use the debug
  key and `bundleRelease` fails on purpose. Never commit the keystore.
- **Icon / splash** are generated from `assets/branding/` by
  `flutter_launcher_icons` / `flutter_native_splash` (config at the bottom
  of `pubspec.yaml`). Don't hand-edit the generated mipmap/drawable/
  AppIcon/LaunchImage files. After regenerating, revert
  `ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = AppIcon`
  back to `YES` in the Xcode project (bug in the icon tool).
- **Privacy policy link**: `BackendEndpoint.privacyPolicyUrl` =
  `<HAR_BACKEND_URL>/privacy`, opened via `openPrivacyPolicy`
  (`lib/services/privacy_policy.dart`) from Consent and Preferences.
  Hidden in builds without a backend.

## Known limitations (from README "Next steps")

Do not "fix" these without checking that the intended dependency has been
added:

- **No background recording on iOS.** Lock or backgrounding pauses the
  streams there; the keep-screen-on preference is the mitigation.
- **Upload retries only while the app process lives.** No WorkManager /
  BGTaskScheduler job; pending uploads go out on next launch or resume.
- **Localization** — English only.

## Dev cheatsheet

```
flutter pub get
flutter run --dart-define-from-file=config/backend.json  # without it: no uploads
flutter analyze             # currently clean
flutter test                # 27 passing
flutter build appbundle --release --dart-define-from-file=config/backend.json
flutter build ipa --release --dart-define-from-file=config/backend.json  # macOS + Xcode
```

## Project docs — who owns what

Three doc types live in this repo. When you change code, ask which of them
now describes something that's no longer true and update accordingly:

- **`README.md`** — for outside readers (someone evaluating the app, a new
  contributor, the store-listing reviewer). Update it whenever the
  *user-facing surface* changes: a new feature, a removed feature, a
  changed setup step, a new required Flutter SDK version, a new
  dependency, new permissions requested, or changes to the backend-wiring
  flow. If a screenshot of the app would now look different in a way that
  matters, the README probably needs an edit.
- **`CLAUDE.md`** (this file, and the per-folder ones) — for people editing
  the code. Update in place when a convention, invariant, or non-obvious
  rule changes. These are overwritten, not appended.
- **`PROGRESS.md`** — shared journal, committed to the repo. Append dated
  entries with current status and roadmap items. It's the historical
  narrative; the other two are the present-tense reference.

Rule of thumb for placing a new fact: if a *user* needs it → README. If a
*code editor* needs it → CLAUDE.md. If it only makes sense with a date on
it → PROGRESS.md.
