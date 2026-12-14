import 'dart:io';

import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Keeps a recording alive for as long as it runs:
///
/// - **Screen on** (optional, all platforms): `wakelock_plus`, driven by the
///   "Keep screen on while recording" preference.
/// - **Background / screen off** (Android only): the native
///   `RecordingService` foreground service (`android/app/src/main/kotlin/
///   de/dfki/har_app/RecordingService.kt`). It shows an ongoing notification
///   and holds a partial CPU wake lock, so the sensor streams and the
///   sampling timer keep running in this same isolate when the app is
///   backgrounded or the screen locks.
///
/// Both are best-effort: if either fails, the recording still runs while the
/// app is in the foreground, and [begin] reports why.
class RecordingKeepAlive {
  static const MethodChannel _channel =
      MethodChannel('de.dfki.har_app/recording_service');

  bool _serviceRunning = false;
  bool _wakelockOn = false;

  /// Returns a user-facing warning when background recording could not be
  /// set up, or null when everything that applies is in place.
  Future<String?> begin({required bool keepScreenOn}) async {
    if (keepScreenOn) {
      try {
        await WakelockPlus.enable();
        _wakelockOn = true;
      } catch (_) {
        // Screen may sleep; with the Android service the recording survives.
      }
    }
    if (!Platform.isAndroid) return null;
    try {
      await _channel.invokeMethod<void>('start');
      _serviceRunning = true;
      return null;
    } on PlatformException catch (e) {
      return 'Background recording unavailable (${e.message ?? e.code}). '
          'Keep the app open until you stop.';
    }
  }

  Future<void> end() async {
    if (_wakelockOn) {
      _wakelockOn = false;
      try {
        await WakelockPlus.disable();
      } catch (_) {}
    }
    if (_serviceRunning) {
      _serviceRunning = false;
      try {
        await _channel.invokeMethod<void>('stop');
      } catch (_) {}
    }
  }
}
