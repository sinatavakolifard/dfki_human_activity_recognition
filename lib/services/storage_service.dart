import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/session.dart';
import '../models/user_profile.dart';

class AppPreferences {
  final int maxRecordingMinutes;
  final bool keepScreenOnWhileRecording;

  const AppPreferences({
    this.maxRecordingMinutes = 30,
    this.keepScreenOnWhileRecording = true,
  });

  AppPreferences copyWith({
    int? maxRecordingMinutes,
    bool? keepScreenOnWhileRecording,
  }) {
    return AppPreferences(
      maxRecordingMinutes: maxRecordingMinutes ?? this.maxRecordingMinutes,
      keepScreenOnWhileRecording:
          keepScreenOnWhileRecording ?? this.keepScreenOnWhileRecording,
    );
  }
}

/// Where uploads go. Set at build time, never by the user:
///
///     flutter run --dart-define-from-file=config/backend.json
///
/// (see config/backend.example.json). A build without it records normally
/// but has no upload option.
class BackendEndpoint {
  final String baseUrl;
  final String apiKey;

  const BackendEndpoint({required this.baseUrl, required this.apiKey});

  static const fromBuild = BackendEndpoint(
    baseUrl: String.fromEnvironment('HAR_BACKEND_URL'),
    apiKey: String.fromEnvironment('HAR_API_KEY'),
  );

  bool get isConfigured => baseUrl.isNotEmpty && apiKey.isNotEmpty;

  /// The privacy policy page the backend serves (app/pages/privacy.html in
  /// dfki_har_backend). Null in builds without a backend.
  Uri? get privacyPolicyUrl {
    if (baseUrl.isEmpty) return null;
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$base/privacy');
  }
}

class BackendConfig {
  final String baseUrl;
  final String apiKey;
  final bool uploadOptIn;

  /// This install's own secret (see `StorageService.deviceSecret`).
  final String deviceSecret;

  const BackendConfig({
    this.baseUrl = '',
    this.apiKey = '',
    this.uploadOptIn = false,
    this.deviceSecret = '',
  });

  bool get isConfigured => baseUrl.isNotEmpty && apiKey.isNotEmpty;

  bool get isReadyForUpload => isConfigured && uploadOptIn;
}

class StorageService {
  // Bump the version whenever the consent text changes materially, so users
  // who agreed to the old text are asked again. v2: backend uploads exist.
  // v3: uploads are on by default.
  static const _kConsentAccepted = 'consent_accepted_v3';
  static const _kUserProfile = 'user_profile_v1';
  static const _kMaxRecordingMinutes = 'max_recording_minutes';
  static const _kKeepScreenOn = 'keep_screen_on_while_recording';
  static const _kSessionsIndex = 'sessions_index_v1';
  static const _kBackendUploadOptIn = 'backend_upload_opt_in';
  static const _kDeviceSecret = 'device_secret_v1';

  static const List<int> recordingDurationChoicesMinutes = [5, 15, 30, 60, 120];

  // Older versions kept a user-typed backend URL and API key here.
  static const _legacyBackendKeys = ['backend_base_url', 'backend_api_key'];

  final SharedPreferences _prefs;
  final BackendEndpoint endpoint;

  StorageService._(this._prefs, this.endpoint);

  static Future<StorageService> create({
    BackendEndpoint endpoint = BackendEndpoint.fromBuild,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in _legacyBackendKeys) {
      if (prefs.containsKey(key)) await prefs.remove(key);
    }
    final storage = StorageService._(prefs, endpoint);
    await storage._ensureDeviceSecret();
    return storage;
  }

  /// Random secret that proves to the server that a request comes from
  /// this install. The shared API key ships in every copy of the app, so
  /// on its own it can only upload; reading or deleting this user's data
  /// also needs this secret (backend `app/device_auth.py`). Never shown,
  /// never logged. A new one comes with every new user id (after "Delete
  /// all", `wipeAll` clears it and `ensureUserProfile` makes a new one).
  String get deviceSecret => _prefs.getString(_kDeviceSecret) ?? '';

  Future<void> _ensureDeviceSecret() async {
    if (deviceSecret.isNotEmpty) return;
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    await _prefs.setString(
      _kDeviceSecret,
      base64Url.encode(bytes).replaceAll('=', ''),
    );
  }

  bool get consentAccepted => _prefs.getBool(_kConsentAccepted) ?? false;

  Future<void> setConsentAccepted(bool value) =>
      _prefs.setBool(_kConsentAccepted, value);

  UserProfile? get userProfile {
    final raw = _prefs.getString(_kUserProfile);
    if (raw == null) return null;
    try {
      return UserProfile.decode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<UserProfile> ensureUserProfile() async {
    await _ensureDeviceSecret();
    final existing = userProfile;
    if (existing != null) return existing;
    final profile = UserProfile(
      userId: const Uuid().v4(),
      createdAt: DateTime.now(),
    );
    await saveUserProfile(profile);
    return profile;
  }

  Future<void> saveUserProfile(UserProfile profile) async {
    await _prefs.setString(_kUserProfile, profile.encode());
  }

  AppPreferences get preferences => AppPreferences(
        maxRecordingMinutes: _prefs.getInt(_kMaxRecordingMinutes) ?? 30,
        keepScreenOnWhileRecording: _prefs.getBool(_kKeepScreenOn) ?? true,
      );

  Future<void> savePreferences(AppPreferences p) async {
    await _prefs.setInt(_kMaxRecordingMinutes, p.maxRecordingMinutes);
    await _prefs.setBool(_kKeepScreenOn, p.keepScreenOnWhileRecording);
  }

  BackendConfig get backendConfig => BackendConfig(
        baseUrl: endpoint.baseUrl,
        apiKey: endpoint.apiKey,
        // On by default (the consent screen says so); the user can turn it
        // off in Preferences, and that choice is stored.
        uploadOptIn: _prefs.getBool(_kBackendUploadOptIn) ?? true,
        deviceSecret: deviceSecret,
      );

  Future<void> setUploadOptIn(bool value) =>
      _prefs.setBool(_kBackendUploadOptIn, value);

  Future<Directory> _sessionsDir() async {
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory('${root.path}/sessions');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> createSessionFile(String sessionId) async {
    final dir = await _sessionsDir();
    return File('${dir.path}/$sessionId.csv');
  }

  Future<String> sessionFileFullPath(String relativePath) async {
    final root = await getApplicationDocumentsDirectory();
    return '${root.path}/$relativePath';
  }

  List<SessionMetadata> listSessions() {
    final raw = _prefs.getStringList(_kSessionsIndex) ?? const [];
    final sessions = <SessionMetadata>[];
    for (final entry in raw) {
      try {
        sessions.add(SessionMetadata.decode(entry));
      } catch (_) {
        // skip corrupted entry
      }
    }
    sessions.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return sessions;
  }

  Future<void> addSession(SessionMetadata session) async {
    final current = _prefs.getStringList(_kSessionsIndex) ?? <String>[];
    current.add(session.encode());
    await _prefs.setStringList(_kSessionsIndex, current);
  }

  Future<void> markSessionUploaded(String sessionId, DateTime when) =>
      _updateSession(sessionId, (s) => s.copyWith(uploadedAt: when));

  /// Sets the label of a saved session. [description] must already be
  /// trimmed and non-empty.
  Future<void> setSessionDescription(String sessionId, String description) =>
      _updateSession(sessionId, (s) => s.copyWith(description: description));

  Future<void> _updateSession(
    String sessionId,
    SessionMetadata Function(SessionMetadata) change,
  ) async {
    final current = _prefs.getStringList(_kSessionsIndex) ?? <String>[];
    final updated = <String>[];
    for (final entry in current) {
      try {
        final s = SessionMetadata.decode(entry);
        if (s.sessionId == sessionId) {
          updated.add(change(s).encode());
        } else {
          updated.add(entry);
        }
      } catch (_) {
        updated.add(entry);
      }
    }
    await _prefs.setStringList(_kSessionsIndex, updated);
  }

  Future<void> deleteSession(String sessionId) async {
    final current = _prefs.getStringList(_kSessionsIndex) ?? <String>[];
    final remaining = <String>[];
    SessionMetadata? removed;
    for (final entry in current) {
      try {
        final s = SessionMetadata.decode(entry);
        if (s.sessionId == sessionId) {
          removed = s;
          continue;
        }
        remaining.add(entry);
      } catch (_) {
        remaining.add(entry);
      }
    }
    await _prefs.setStringList(_kSessionsIndex, remaining);
    if (removed != null) {
      final path = await sessionFileFullPath(removed.relativePath);
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  Future<void> wipeAll() async {
    final sessions = listSessions();
    for (final s in sessions) {
      final path = await sessionFileFullPath(s.relativePath);
      final f = File(path);
      if (await f.exists()) await f.delete();
    }
    await _prefs.clear();
  }
}

// Exposed for tests/tools in the future.
String encodeSessionList(List<SessionMetadata> list) =>
    jsonEncode(list.map((e) => e.toJson()).toList());
