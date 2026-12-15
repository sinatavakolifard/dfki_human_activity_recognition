# HAR App

Human Activity Recognition (HAR) mobile app for Android and iOS, built with
Flutter. Records inertial measurement unit (IMU) data (accelerometer,
gyroscope, magnetometer) at 34 Hz for research. Recordings stay on the
device by default; users can opt in to uploading them to the sibling
[`dfki_har_backend`](../dfki_har_backend) FastAPI service.

## At a glance

- Version: 0.1.0+1
- Platforms: Android, iOS
- Flutter SDK: `^3.10.4` (developed against Flutter 3.38.5 / Dart 3.10.4)
- Bundle / package id: `de.dfki.har_app`

## Features

1. **Consent / privacy screen** (`lib/screens/consent_screen.dart`) — shown
   on first launch. Explains exactly what IMU data is collected and what is
   explicitly not collected. Blocks the rest of the app until accepted.
2. **Onboarding screen** (`lib/screens/onboarding_screen.dart`) — generates
   an anonymous UUID on first run. Collects optional age / height / weight /
   gender. Reachable later for edits from the home screen.
3. **Home screen** (`lib/screens/home_screen.dart`) — single big round
   Start/Stop button. Shows live IMU readout, elapsed time, sample counter.
   Auto-stops when the per-session maximum time is reached. Optional
   activity-description text field above the button (editable before,
   during, and after recording); on Stop with an empty field, the session
   is saved and a dialog then prompts the user to add a label or skip.
   Recording keeps running with the screen off or the app in the
   background on Android (an ongoing "Recording sensor data" notification
   shows meanwhile); the screen can optionally be kept on while recording.
   On iOS, recording pauses when the screen turns off.
4. **Preferences screen** (`lib/screens/preferences_screen.dart`) — choice
   chips for max recording time (5, 15, 30, 60, 120 min) and a "Keep screen
   on while recording" switch (on by default). Destructive
   "delete all data" action with confirmation dialog; it also erases the
   user's uploaded data from the backend.
5. **Sessions screen** (`lib/screens/sessions_screen.dart`) — lists saved
   sessions with start time, duration, sample count, target Hz, and upload
   status. Per-session share (CSV), upload-to-server, and delete actions.
   Deleting an uploaded session removes the server copy too.
6. **Backend uploads** (opt-in) — when the user turns on "Upload
   recordings" in Preferences, completed recordings are sent to the sibling `dfki_har_backend` FastAPI service
   (see `lib/services/har_api.dart`). Failures keep the local CSV and are
   retried automatically while the app is open (on launch, when it returns
   to the foreground, and on a backoff timer from 1 to 30 minutes); the
   user can also retry from the Sessions list.

## Data pipeline

- **Capture**: `SensorService` in `lib/services/sensor_service.dart`
  subscribes to `accelerometer`, `gyroscope`, and `magnetometer` streams via
  `sensors_plus` with a sampling period slightly faster than the target rate.
  A fixed-rate ticker (`FixedRateTicker`) fires on an exact grid of
  `1 / targetHz` s (≈ 29.4 ms at 34 Hz), measured from the start of the
  recording, and emits a `SensorSample` carrying the most recent value from
  each stream. (A plain `Timer.periodic` would round the period to 29 ms
  and record at 34.5 Hz.) This gives aligned rows at exactly the target frequency, which the
  raw OS streams do not guarantee.
- **Target frequency**: 34 Hz (configurable at the service level; the UI
  currently hard-codes 34).
- **Storage**: each session writes to
  `<app documents>/sessions/<session-uuid>.csv` with header
  `timestamp_ms,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z,mag_x,mag_y,mag_z`.
  `SessionWriter` buffers 256 rows before flushing to avoid per-sample disk
  I/O.
- **Metadata index**: `StorageService` persists a JSON list of
  `SessionMetadata` entries in `SharedPreferences`
  (`sessions_index_v1`), keyed by session UUID, pointing to the CSV on disk.
  Each entry also carries an optional user-supplied `description` (the
  activity label entered on the home screen).

## Privacy / store-readiness

- iOS: `NSMotionUsageDescription` in `ios/Runner/Info.plist` explains motion
  sensor usage in user-facing terms. No other privacy-sensitive keys added.
- Android: no runtime permissions required for accel/gyro/mag at 34 Hz.
  Background recording uses a foreground service of type `health`, which
  adds `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_HEALTH`,
  `HIGH_SAMPLING_RATE_SENSORS` (granted at install, required by Android 14+
  for that service type) and `WAKE_LOCK`. On Android 13+ the app asks for
  `POST_NOTIFICATIONS` at the first recording so the ongoing notification
  can show; recording works if the user declines.
  `uses-feature` declared for the three sensor families (not `required` for
  Play Store compatibility — see next-steps if a device lacks one).
- User identity: random v4 UUID generated locally; no account system.
- Data stays on device unless the user explicitly shares a CSV via the
  system share sheet or opts in to uploads in Preferences. The backend
  URL + API key are built into the app (see *Wiring it to the backend*);
  the user never sees them. The upload toggle is off by default.

## Dependencies pinned in `pubspec.yaml`

- `sensors_plus: ^6.1.1` — IMU streams
- `shared_preferences: ^2.3.3` — consent flag, profile, prefs, session index
- `path_provider: ^2.1.5` — app documents directory for CSV files
- `uuid: ^4.5.1` — user and session IDs
- `intl: ^0.20.1` — number and date formatting
- `share_plus: ^10.1.2` — system share sheet for CSVs
- `http: ^1.2.2` — backend client
- `crypto: ^3.0.5` — SHA-256 for upload integrity check
- `wakelock_plus: ^1.5.2` — keep the screen on while recording (optional)

## Project layout

```
lib/
  main.dart                       # bootstraps StorageService, routes first launch
  theme.dart                      # Material 3 theme factory
  models/
    user_profile.dart             # anonymous ID + optional demographics
    sensor_sample.dart            # one IMU row + CSV serialization
    session.dart                  # SessionMetadata (index entry)
  services/
    storage_service.dart          # SharedPreferences + CSV file layout
    sensor_service.dart           # 34 Hz aligned IMU stream + SessionWriter
    har_api.dart                  # FastAPI client (upsertUser, uploadSession)
    upload_queue.dart             # all uploads + automatic retry with backoff
    recording_keep_alive.dart     # screen wakelock + Android foreground service
  screens/
    consent_screen.dart
    onboarding_screen.dart
    home_screen.dart
    preferences_screen.dart
    sessions_screen.dart
```

## Decisions worth remembering

- **Timer-driven sampling**, not raw sensor events, because `sensors_plus`
  treats the sampling period as a hint; per-sensor timestamps also do not
  line up. A shared timer gives a consistent 34 Hz grid.
- **CSV, not JSON**, for session files to keep them small and trivially
  importable into pandas / numpy / R.
- **No login**. Anonymous UUID stored locally. This avoids needing any data
  protection declaration beyond motion sensor usage for the stores.
- **Opt-in uploading**. Backend uploads are off by default; the Preferences
  screen has one "Upload recordings" switch. The server URL and API key
  are compile-time settings, so participants have nothing to configure; a
  build without them hides the upload options. Failed uploads keep the local CSV so the Sessions screen can
  retry. Backend integrity is enforced server-side via SHA-256 +
  uncompressed-length checks on the gzipped CSV (see
  `../dfki_har_backend/README.md`).
- **Background recording via a small native service**, not a plugin.
  `android/app/src/main/kotlin/de/dfki/har_app/RecordingService.kt` only
  holds the foreground state and a CPU wake lock; sampling stays in the
  main Dart isolate. The `flutter_foreground_task` plugin was tried and
  dropped because it registers an iOS background-fetch task at launch,
  which needs iOS background modes this app does not use.
- **Upload retries only while the app runs.** There is no OS-scheduled
  background job (WorkManager / BGTaskScheduler); pending uploads go out
  the next time the app is opened.

## How to run

```
flutter pub get
flutter run --dart-define-from-file=config/backend.json   # device or emulator
flutter analyze
flutter test
```

Without `--dart-define-from-file` the app still runs, but recordings stay
on the device and the upload options are hidden. Release builds (store
builds, `--release`) refuse to build without it, so a store version can't
ship without uploads by accident.

For a release artifact later:

```
flutter build appbundle --release --dart-define-from-file=config/backend.json  # Android
flutter build ipa --release --dart-define-from-file=config/backend.json        # iOS (macOS + Xcode)
```

## Wiring it to the backend

The sibling `dfki_har_backend` repo ships a FastAPI + Postgres service that
ingests gzipped session CSVs. To send recordings there:

1. Bring the backend up locally (`docker compose up --build` in
   `../dfki_har_backend`) — it serves on `http://localhost:8000`.
2. Copy `config/backend.example.json` to `config/backend.json` (gitignored)
   and fill in:
   - **`HAR_BACKEND_URL`** — `http://10.0.2.2:8000` for the Android
     emulator, `http://localhost:8000` for the iOS simulator, or the LAN /
     deployed URL.
   - **`HAR_API_KEY`** — the `HAR_API_KEY` value from
     `../dfki_har_backend/.env`.
3. Build or run with `--dart-define-from-file=config/backend.json`. The
   values are compiled into the app; changing them needs a new build.
4. In the app, open Preferences and flip **Upload recordings** on. From then on, every Stop pushes the
   gzipped CSV, and anything not yet uploaded (including recordings made
   while the switch was off) is sent automatically. Single recordings can
   also be sent from Sessions via the popup menu → *Upload to backend*.

See `../dfki_har_backend/README.md` for the API surface, deploy notes, and
how to inspect stored sessions via psql or curl.

## Project docs

- `CLAUDE.md` files (root + `lib/`, `lib/models/`, `lib/services/`,
  `lib/screens/`) — in-repo reference for people (and Claude Code) editing
  the code: layering rules, invariants, and gotchas that aren't obvious
  from reading the source alone.
- `PROGRESS.md` — dated journal of what's been done, current status, and
  the roadmap of what's not built yet.
