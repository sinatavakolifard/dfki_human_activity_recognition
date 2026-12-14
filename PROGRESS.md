# HAR App — Progress Log

Journal for the HAR Flutter app. Committed to the repo. Use it to track
status snapshots, roadmap, and decisions made across sessions. Present-tense
architecture / conventions live in the `CLAUDE.md` files instead.

## Current status

- `flutter analyze`: clean
- `flutter test`: 15 passing (theme smoke test, HarApi, UploadQueue)
- `flutter build apk --debug`: builds
- Last session end: 2026-12-10

## Next steps (not done yet)

- Test background recording on real Android devices (13, 14, 15+):
  screen off for a full session, notification permission declined,
  OEM battery savers (Samsung, Xiaomi). Not yet done on hardware.
- Optional: OS-scheduled upload retries (WorkManager) for when the app is
  not opened again; today retries only run while the app process lives.
- Optional: recover a session whose app was swiped away mid-recording (CSV
  on disk, no index entry).
- App icons and splash branding (still Flutter defaults).
- Localization (currently English-only).
- Android release signing config (still using debug keys via a TODO in
  `android/app/build.gradle.kts`).
- Privacy policy URL for Play Store / App Store listing.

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
