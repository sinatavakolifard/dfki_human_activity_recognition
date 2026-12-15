# CLAUDE.md — lib/services/

Everything with side effects lives here. Six services, each with a single
responsibility:

| File | What it owns |
| --- | --- |
| `storage_service.dart` | SharedPreferences keys, CSV file layout on disk, sessions index CRUD |
| `sensor_service.dart` | IMU stream fan-in + timer-driven emission + `SessionWriter` |
| `har_api.dart` | HTTP client for the FastAPI backend |
| `upload_queue.dart` | Every session upload, dedup, automatic retry with backoff |
| `recording_keep_alive.dart` | Screen wakelock + Android foreground service during a recording |
| `privacy_policy.dart` | `openPrivacyPolicy`: opens `<HAR_BACKEND_URL>/privacy` in the browser |

## StorageService

**Single instance, created once in `main()` before `runApp`.** Passed to
every screen via constructor. Do not build a second instance.

### SharedPreferences key catalog

| Key | Type | Purpose |
| --- | --- | --- |
| `consent_accepted_v3` | bool | Consent gate for `_Router`. Version tracks the consent *text*, not the encoding: bump it to force re-consent |
| `user_profile_v1` | String (JSON) | `UserProfile.encode()` |
| `max_recording_minutes` | int | From `preferences_screen.dart` chips (5/15/30/60/120) |
| `keep_screen_on_while_recording` | bool | Wakelock during recording; default `true` |
| `sessions_index_v1` | StringList | Encoded `SessionMetadata` entries |
| `backend_upload_opt_in` | bool | Master switch for auto-upload on Stop. Default `true` when unset |
| `device_secret_v1` | String | This install's secret (32 random bytes, base64url). Sent as `X-Device-Secret`; the server only serves/deletes a user's data with it. Created in `create()` / `ensureUserProfile()`, wiped by `wipeAll()`. Never log or display it |

`backend_base_url` / `backend_api_key` were user-typed in older builds;
`StorageService.create` deletes them. The URL and key now come from
`BackendEndpoint` (compile-time `HAR_BACKEND_URL` / `HAR_API_KEY`, injectable
via `StorageService.create(endpoint: ...)` in tests). `wipeAll()` clears
prefs but cannot lose the endpoint.

Keys are private constants at the top of the file. **The `_v1` suffix
matters** — if you ever break the encoding, bump the suffix and add a
migration path rather than silently reading garbage.

### File layout

```
<app documents>/sessions/<session-uuid>.csv
```

- `createSessionFile(sessionId)` returns the `File` handle;
  `_sessionsDir()` creates the folder lazily.
- `sessionFileFullPath(relativePath)` resolves the relative index entry
  back to an absolute path. **Always go through this** — iOS sandbox paths
  can change between installs, so absolute paths in the index would rot.
- `deleteSession` removes both the index entry and the file.
- `wipeAll` deletes every CSV *and* calls `_prefs.clear()` (nukes consent
  and profile too — used by the Preferences "Delete all" action).

### Sessions index invariants

- Sorted **newest first** by `startedAt` on read (`listSessions`).
- `addSession` appends; **no dedup**. Session UUIDs are v4 so collisions
  are effectively impossible, but nothing enforces uniqueness at this layer.
- `markSessionUploaded` / `setSessionDescription` rewrite the whole list
  (`_updateSession`). Fine at current scale (~ handful of sessions per
  user), watch it if that ever changes.

## SensorService

### Why the timer, not raw events

`sensors_plus` treats the sampling period as a **hint** — the OS may deliver
faster or slower, and per-sensor timestamps don't line up. To get aligned
rows at exactly the target frequency we:

1. Ask each of the three streams for a period ≈ 0.8× the target
   (`sensor_service.dart:46-48`) so a fresh value is usually available.
2. Cache the most recent `(x, y, z)` from each stream into `_ax/_ay/...`
   fields with `_haveAccel/_haveGyro/_haveMag` flags.
3. Emit one `SensorSample` per tick of `FixedRateTicker`: tick `n` is due
   `n / targetHz` s after start on a `Stopwatch`, each wait rounded *up* to
   whole ms. **Don't go back to `Timer.periodic`**: the VM truncates its
   period to whole ms (29.41 → 29 ms), which recorded at 34.5 Hz. A stall
   past a grid point skips those ticks rather than bursting
   (`test/fixed_rate_ticker_test.dart`).
4. Skip emission until all three flags are true — the first tick with a
   full row wins.

Don't "simplify" this to per-event emission. The whole point is the fixed
grid.

### Lifecycle

- `start()` is idempotent (guarded by `isRunning`).
- `stop()` cancels the timer and all subscriptions and resets the "have"
  flags so a subsequent `start()` re-primes cleanly.
- `dispose()` closes the broadcast controller — call from screen `dispose`
  so the stream doesn't leak.

### SessionWriter

Buffers CSV rows in memory and flushes every `flushEvery` rows
(default 256). Rationale: at 34 Hz that's a flush every ~7.5 s, which
matters on some Android devices where per-line writes cause noticeable
sample jitter. The header line is written on `open()`. Always call `close()`
before writing metadata — the final flush happens there.

## HarApi

Thin HTTP client. **Instances are per-call**: callers (`UploadQueue`, the
delete paths in `sessions_screen.dart` and `preferences_screen.dart`)
build a `HarApi`, use it in a `try`/`finally`, and `close()` it. Uploads
go through `UploadQueue`, never straight to `HarApi.uploadSession` from a
screen. URL and key are fixed per build, but keep the per-call pattern:
tests inject their own client through `UploadQueue(apiFactory: ...)`.

### Timeouts

- `_defaultTimeout = 30s` for JSON endpoints (`upsertUser`, `deleteSession`,
  `deleteUser`, `health`).
- Upload uses `5 minutes` (`har_api.dart:112`). Coordinated with the
  backend's Caddy read/write timeouts (10 minutes) — do not tighten
  without checking the backend Caddyfile.

### Upload contract (must not drift from the backend)

`uploadSession` sends a multipart POST to `/v1/sessions`:

- `X-API-Key` header
- `metadata` form field: JSON with `id, user_id, started_at (UTC ISO-8601),
  duration_ms, sample_count, target_hz, [description],
  csv_uncompressed_bytes, csv_sha256`
- `file` form field: gzip-encoded CSV bytes, filename `<uuid>.csv.gz`

The server re-computes SHA-256 and uncompressed length and rejects
mismatches with HTTP 400 (see the backend's
`app/routes/sessions.py:35-62`). So the client must:

- Read the **uncompressed** CSV to compute `sha256` and `csv_uncompressed_bytes`.
- Gzip *only for transport*.

Responses: 201 = stored, 200 = the server already had this exact session
(retry after a lost response), 409 = the id is taken by different content.
Any 2xx is success. The request goes through the injected `_client`, so
`test/har_api_test.dart` can drive it with `MockClient`.

`deleteSession` and `deleteUser` treat 404 as success. Deleting something
already gone (or a user that never uploaded) is a no-op, not an error.

### Gender mapping

`_genderApiValue` (`har_api.dart:135`) maps the Dart `Gender` enum to
stable short strings (`male | female | other | prefer_not_to_say`). Keep
these stable — re-uploading the same profile should be a no-op on the
backend.

### Error handling

- `health()` returns `bool`, swallowing every exception. It's a diagnostic;
  the caller only decides whether to show "connected" or "not connected".
- Everything else throws `HarApiException` on non-2xx and lets the caller
  surface a SnackBar. Callers must always wrap in `try`/`finally` and
  `close()` the client.

## UploadQueue

One instance, owned by `HomeScreen` (created with it, disposed with it) and
passed to `SessionsScreen` / `PreferencesScreen` by constructor.

- **`upload(session)`** — the only way to send a session. Joins an upload
  of the same id already in flight (`_inFlight`), so Stop, the manual menu
  item and a retry pass never send twice. Throws on failure.
- **`kick()`** — starts a retry pass over `pending()` (not uploaded, not
  rejected, not blocked) when uploads are opted in and the queue is not
  `paused`. HomeScreen kicks on init, on `AppLifecycleState.resumed`, and
  by unpausing after Stop; Preferences kicks when uploads are switched on.
- **Backoff**: a failed pass (network, 5xx, 401/403, 408/429) stops at the
  first failure and schedules the next pass at `minBackoff` (1 min),
  doubling to `maxBackoff` (30 min); a clean pass resets it. A failure
  from an explicit `upload` outside a pass schedules one too.
- **Permanent rejections** (400, 409, 413, 422, or a missing CSV) go into
  `_rejected` and are skipped until the next app start — retrying the
  same bytes cannot succeed. Manual upload still tries them.
- **`paused`** — set by HomeScreen for the whole recording (gzip + read of
  a CSV mid-recording causes sample jitter) and until the label dialog
  after Stop is answered, so a session isn't uploaded unlabelled. Explicit
  `upload` calls ignore it.
- **`whileBlocked(id, action)`** — for deletes: blocks new uploads of `id`,
  waits for a running one, then runs `action`. Without it an upload could
  land after the server delete and leave an orphan.
- **`idle()`** — waits for every upload and pass. Delete-all uses
  `paused = true` + `idle()` before `DELETE /v1/users/{id}`.
- `events` (broadcast) fires after every attempt; `SessionsScreen`
  refreshes its list from it.
- Tests: `test/upload_queue_test.dart` injects `apiFactory` (MockClient)
  and `fileFor` (temp dir) so no path_provider plugin is needed.

## RecordingKeepAlive

Per-recording helper owned by `HomeScreen`. `begin(keepScreenOn:)` enables
`wakelock_plus` (if the preference is on) and, on Android, starts the
native `RecordingService` via the `de.dfki.harapp/recording_service`
channel; it returns a user-facing warning string if the service could not
start (recording then only survives in the foreground). `end()` is
idempotent and undoes both — HomeScreen calls it from `_stop`, its
`finally`, `_cleanupFailedStart` and `dispose`. iOS gets only the wakelock.
