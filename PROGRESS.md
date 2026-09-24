# HAR App — Progress Log

Journal for the HAR Flutter app. Committed to the repo. Use it to track
status snapshots, roadmap, and decisions made across sessions. Present-tense
architecture / conventions live in the `CLAUDE.md` files instead.

## Current status

- `flutter analyze`: clean
- `flutter test`: 7 passing (theme smoke test + HarApi tests)
- Last session end: 2026-09-24

## Next steps (not done yet)

- Wakelock while recording (add `wakelock_plus`) so the screen does not
  sleep mid-session. The old `keepScreenOnWhileRecording` preference was
  removed because it was wired to a no-op; reintroduce it together with the
  dependency.
- Background recording on Android via a foreground service. Currently a
  screen lock or app backgrounding will pause the sensor streams.
- Background retry queue for failed uploads (currently the user has to tap
  "Upload to backend" from the Sessions screen). Today's wiring is one
  attempt at stop time + manual retry.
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
