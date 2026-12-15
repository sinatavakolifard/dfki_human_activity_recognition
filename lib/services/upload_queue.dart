import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import '../models/session.dart';
import 'har_api.dart';
import 'storage_service.dart';

/// Thrown by [UploadQueue.upload] for a session that is being deleted.
class UploadBlockedException implements Exception {
  const UploadBlockedException();

  @override
  String toString() => 'The session is being deleted.';
}

/// One upload finished, successfully or not. [error] is null on success.
class UploadEvent {
  const UploadEvent(this.sessionId, {this.error});

  final String sessionId;
  final Object? error;

  bool get succeeded => error == null;
}

/// Uploads sessions to the backend and retries the ones that failed.
///
/// Every upload in the app goes through here (Stop, the Sessions screen's
/// manual upload, and automatic retries), so one session is never sent twice
/// at once and [isUploading] is the single source for spinners.
///
/// Automatic retries run only while the app process is alive (there is no
/// OS-level background job). A pass is triggered by [kick], which HomeScreen
/// calls on launch, on resume and after each Stop. A failed pass schedules
/// the next one with exponential backoff ([minBackoff] doubling up to
/// [maxBackoff]); a pass that empties the queue resets it. Retries only run
/// when the user has opted in to uploads, never while a recording is
/// running ([paused]), and skip sessions the server rejected for good
/// (bad data / id clash) until the next app start.
class UploadQueue {
  UploadQueue(
    this.storage, {
    HarApi Function(BackendConfig config)? apiFactory,
    Future<File> Function(SessionMetadata session)? fileFor,
    this.minBackoff = const Duration(minutes: 1),
    this.maxBackoff = const Duration(minutes: 30),
  })  : _apiFactory = apiFactory ??
            ((c) => HarApi(
                  baseUrl: c.baseUrl,
                  apiKey: c.apiKey,
                  deviceSecret: c.deviceSecret,
                )),
        _fileFor = fileFor ??
            ((s) async => File(await storage.sessionFileFullPath(s.relativePath)));

  final StorageService storage;
  final Duration minBackoff;
  final Duration maxBackoff;
  final HarApi Function(BackendConfig config) _apiFactory;
  final Future<File> Function(SessionMetadata session) _fileFor;

  final Map<String, Future<void>> _inFlight = {};
  final Set<String> _rejected = {};
  final Set<String> _blocked = {};
  final StreamController<UploadEvent> _events =
      StreamController<UploadEvent>.broadcast();

  Timer? _retryTimer;
  Duration? _backoff;
  Future<void>? _pass;
  bool _paused = false;
  bool _disposed = false;

  /// Fires after every upload attempt, from any caller.
  Stream<UploadEvent> get events => _events.stream;

  bool isUploading(String sessionId) => _inFlight.containsKey(sessionId);

  /// Whether an automatic retry is waiting on its backoff timer.
  bool get hasScheduledRetry => _retryTimer?.isActive ?? false;

  bool get paused => _paused;

  /// Stops automatic passes (e.g. while recording). Explicit [upload] calls
  /// still run. Unpausing triggers a pass.
  set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    if (value) {
      _retryTimer?.cancel();
    } else {
      kick();
    }
  }

  /// Sessions that still need uploading: not uploaded, not rejected.
  List<SessionMetadata> pending() => storage
      .listSessions()
      .where((s) =>
          !s.isUploaded &&
          !_rejected.contains(s.sessionId) &&
          !_blocked.contains(s.sessionId))
      .toList();

  /// Uploads one session now. Throws on failure, after scheduling a retry
  /// (when uploads are enabled). Joins an upload of the same session that is
  /// already running instead of starting a second one.
  Future<void> upload(SessionMetadata session) {
    if (_blocked.contains(session.sessionId)) {
      return Future.error(const UploadBlockedException());
    }
    final running = _inFlight[session.sessionId];
    if (running != null) return running;
    final future = _uploadOnce(session);
    _inFlight[session.sessionId] = future;
    return future.whenComplete(() => _inFlight.remove(session.sessionId));
  }

  /// Runs [action] (a delete) with uploads of [sessionId] held off: no new
  /// upload starts, and one already running finishes first. Without this an
  /// upload could land on the server after the session was deleted there,
  /// leaving a copy no device can delete.
  Future<T> whileBlocked<T>(
    String sessionId,
    Future<T> Function() action,
  ) async {
    _blocked.add(sessionId);
    try {
      final running = _inFlight[sessionId];
      if (running != null) {
        try {
          await running;
        } catch (_) {}
      }
      return await action();
    } finally {
      _blocked.remove(sessionId);
    }
  }

  /// Waits for every running upload and pass. Pair with [paused] = true
  /// before erasing data on the server.
  Future<void> idle() async {
    while (_inFlight.isNotEmpty || _pass != null) {
      try {
        await Future.wait([..._inFlight.values, ?_pass]);
      } catch (_) {}
    }
  }

  /// Starts a retry pass now unless one is running, uploads are off, or the
  /// queue is paused.
  void kick() {
    if (_disposed || _paused || _pass != null) return;
    if (!storage.backendConfig.isReadyForUpload) return;
    _retryTimer?.cancel();
    _pass = _runPass().whenComplete(() => _pass = null);
  }

  Future<void> _runPass() async {
    var failed = false;
    for (final session in pending()) {
      if (_disposed || _paused) return;
      if (!storage.backendConfig.isReadyForUpload) return;
      try {
        await upload(session);
      } on UploadBlockedException {
        continue;
      } on HarApiException catch (e) {
        if (_isPermanent(e.statusCode)) continue;
        failed = true;
        break; // server or auth trouble: the rest would fail the same way
      } catch (_) {
        failed = true;
        break; // network down
      }
    }
    if (failed) {
      _scheduleRetry();
    } else {
      _backoff = null;
    }
  }

  void _scheduleRetry() {
    if (_disposed || _paused) return;
    if (!storage.backendConfig.isReadyForUpload) return;
    final next = _backoff == null
        ? minBackoff
        : Duration(
            microseconds: math.min(
              _backoff!.inMicroseconds * 2,
              maxBackoff.inMicroseconds,
            ),
          );
    _backoff = next;
    _retryTimer?.cancel();
    _retryTimer = Timer(next, kick);
  }

  // 4xx answers that a retry cannot fix: the server will reject the same
  // bytes again. 403 means this install's device secret does not own the
  // user id, which no retry changes. 401 (shared key rotated away) and
  // throttling (408/429) are not here: they clear once the key is fixed or
  // the server recovers.
  static bool _isPermanent(int status) =>
      status == 400 ||
      status == 403 ||
      status == 409 ||
      status == 413 ||
      status == 422;

  Future<void> _uploadOnce(SessionMetadata session) async {
    final backend = storage.backendConfig;
    if (!backend.isConfigured) {
      throw StateError('This build has no backend configured.');
    }
    final profile = storage.userProfile;
    if (profile == null) throw StateError('No user profile.');
    final file = await _fileFor(session);
    if (!await file.exists()) {
      _rejected.add(session.sessionId);
      throw StateError('Local CSV is missing.');
    }

    final api = _apiFactory(backend);
    try {
      await api.upsertUser(
        userId: profile.userId,
        ageYears: profile.ageYears,
        heightCm: profile.heightCm,
        weightKg: profile.weightKg,
        gender: profile.gender,
      );
      await api.uploadSession(
        sessionId: session.sessionId,
        userId: session.userId,
        startedAt: session.startedAt,
        duration: session.duration,
        sampleCount: session.sampleCount,
        targetHz: session.targetHz,
        description: session.description,
        csvFile: file,
      );
      await storage.markSessionUploaded(session.sessionId, DateTime.now());
      _rejected.remove(session.sessionId);
      _emit(UploadEvent(session.sessionId));
    } catch (e) {
      if (e is HarApiException && _isPermanent(e.statusCode)) {
        _rejected.add(session.sessionId);
      } else if (_pass == null) {
        // A failure outside a pass (Stop, manual upload) still deserves an
        // automatic retry. Inside a pass, _runPass schedules it.
        _scheduleRetry();
      }
      _emit(UploadEvent(session.sessionId, error: e));
      rethrow;
    } finally {
      api.close();
    }
  }

  void _emit(UploadEvent event) {
    if (!_disposed) _events.add(event);
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _events.close();
  }
}
