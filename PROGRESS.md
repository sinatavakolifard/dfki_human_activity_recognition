# HAR App — Progress Log

Journal for the HAR Flutter app. Committed to the repo. Use it to track
status snapshots, roadmap, and decisions made across sessions. Present-tense
architecture / conventions live in the `CLAUDE.md` files instead.

## Current status

- `flutter analyze`: clean
- `flutter test`: 27 passing (theme smoke test, HarApi, UploadQueue,
  FixedRateTicker, StorageService backend endpoint)
- `flutter build apk --debug`: builds
- Last session end: 2026-12-15

## Next steps (not done yet)

- Test background recording on real Android devices (13, 14, 15+):
  screen off for a full session, notification permission declined,
  OEM battery savers (Samsung, Xiaomi). Not yet done on hardware.
- Optional: OS-scheduled upload retries (WorkManager) for when the app is
  not opened again; today retries only run while the app process lives.
- Optional: recover a session whose app was swiped away mid-recording (CSV
  on disk, no index entry).
- Localization (currently English-only).
- Fill in the placeholders in the privacy policy (backend
  `app/pages/privacy.html`) and have DFKI's data protection officer review
  it.
- Create the real Android upload key (README, "Release signing").
- First iOS build on a Mac / cloud Mac: check the "Check Backend Config"
  phase blocks a release build without config, and that the privacy
  manifest is picked up.

## 2026-09-24

- Consent text updated: it still said uploads were a "future version"
  feature. It now describes the opt-in upload and server-side deletion. The
  consent key was bumped to `consent_accepted_v2`, so existing users re-consent
  once (returning users skip onboarding).
- Deleting an uploaded session now deletes it on the backend too, and
  "Delete all data" calls the new backend `DELETE /v1/users/{id}` before the
  local wipe.
- Re-upload now works: the backend answers 200 for a session it already has
  (previously 409, which the app reported as a failure).
- `HarApi.uploadSession` now sends through the injected client (it was
  using a throwaway default client). Added `test/har_api_test.dart`.

## 2026-12-10

- Keep screen on while recording: `wakelock_plus` + the
  `keep_screen_on_while_recording` preference (default on), switch in
  Preferences → Recording.
- Background recording on Android: native foreground service
  `RecordingService.kt` (type `health`, partial wake lock, ongoing
  notification) started/stopped from Dart via `RecordingKeepAlive` and a
  method channel in `MainActivity.kt`. Sampling stays in the main isolate.
  `flutter_foreground_task` was tried and removed: it registers an iOS
  BGTask at launch, which would crash without new Info.plist background
  modes. New manifest permissions: FOREGROUND_SERVICE(_HEALTH),
  HIGH_SAMPLING_RATE_SENSORS, WAKE_LOCK, POST_NOTIFICATIONS.
- Automatic upload retries: new `UploadQueue` (all uploads go through it).
  Passes on launch, resume, after Stop and when uploads are switched on;
  exponential backoff 1 → 30 min; permanent 4xx rejections skipped; paused
  while recording; deletes block uploads of the session (`whileBlocked`),
  delete-all waits for `idle()`. Sessions screen refreshes on upload events.
- Stop now saves the session before the label dialog (auto-stop in the
  background used to leave it unsaved until the user came back).
- Tests: `test/upload_queue_test.dart` (8 tests).

## 2026-12-14

- Device test on a Pixel 6a (Android 16), profile build: screen-off and
  screen-on recordings both run at a steady rate with no pauses > 100 ms.
  The ~7% sample loss seen with the screen on was a debug-build effect
  (debug JIT frames delaying the sampling timer); not an issue in
  profile/release.
- Uploads failing on that phone were caused by no internet plus a clock
  10 months behind (TLS cert "not yet valid"); the retry queue sent them
  once it was online.
- Sample rate fix: recordings ran at 34.5 Hz, not 34, because
  `Timer.periodic` truncates 29.41 ms to 29 ms. Replaced with
  `FixedRateTicker` (absolute grid on a Stopwatch, waits rounded up to
  whole ms). Tests in `test/fixed_rate_ticker_test.dart` (5 tests).
  Recordings made before this fix have ~1.4% more samples per second than
  `target_hz` says; their per-row timestamps are correct.

## 2026-12-15

- Backend URL and API key are no longer typed in by the user. They are
  compiled in with `--dart-define-from-file=config/backend.json`
  (`HAR_BACKEND_URL`, `HAR_API_KEY`; template `config/backend.example.json`,
  real file gitignored). Preferences keeps only the "Upload recordings"
  switch; the URL/key fields and "Test connection" are gone. Builds without
  the file hide all upload controls. On first launch the new version
  deletes the old user-typed `backend_base_url` / `backend_api_key` prefs;
  the upload opt-in is kept.
- The API key now ships in the app binary and can be extracted. Fine as an
  abuse filter for a research app; per-install credentials would need a
  backend change.
- Tests: `test/storage_service_test.dart` (2 tests).
- Release builds now fail without `HAR_BACKEND_URL` / `HAR_API_KEY` (or
  with the example values): Gradle check on `preReleaseBuild`, and a
  "Check Backend Config" Xcode build phase (`tool/check_backend_config.sh`).
  Verified on Android (apk + appbundle); the Xcode phase is untested
  without a Mac, the script itself was tested on Linux.
- The backend now accepts a comma-separated `HAR_API_KEY` list, so the key
  can be changed in an app update without locking out older installs (see
  the backend README, "Changing the API key").
- Store prep:
  - Android release signing from `android/key.properties`; store bundles
    refuse to build without it. Tested with a throwaway key (bundle signed
    by it) and without (bundle refused, APK falls back to debug key).
  - iOS privacy manifest `ios/Runner/PrivacyInfo.xcprivacy` (registered in
    the Xcode project) and `ITSAppUsesNonExemptEncryption=false`.
  - App icon + splash: artwork in `assets/branding/` (running figure with
    x/y/z sensor waves, seed blue `#1B6AC6`), generated with
    `flutter_launcher_icons` / `flutter_native_splash`. Adaptive icon
    inset set to 0 because the layers already respect the safe zone.
  - Privacy policy page served by the backend at `/privacy`, linked from
    the consent screen and Preferences (`url_launcher`). Still has
    placeholders (controller address, contacts, retention, authority).
- 2026-12-15 (later): App id changed to `de.dfki.harapp` on both
  platforms (was `de.dfki.har_app` / `de.dfki.harApp`; iOS forbids `_`).
  Kotlin package and method channel renamed to match. Installs of the old
  id are a separate app on the phone.
- Per-install device secret (`device_secret_v1`, 32 random bytes) sent as
  `X-Device-Secret` on every backend call. The backend now requires it for
  everything that touches a user's data, so the API key compiled into the
  app can't read or delete other participants' recordings. 403 is treated
  as permanent by the upload queue. Needs the matching backend deploy.
- Uploads are now on by default; the user can turn them off in
  Preferences (stored choice wins). Consent key bumped to
  `consent_accepted_v3` so existing users see the new text before anything
  uploads. The consent screen now also lists labels and the optional
  profile under "What we collect" (it said "Only IMU sensor data").
  Privacy policy updated to match (backend repo).
