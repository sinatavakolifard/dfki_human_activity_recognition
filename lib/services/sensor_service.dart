import 'dart:async';
import 'dart:io';

import 'package:sensors_plus/sensors_plus.dart';

import '../models/sensor_sample.dart';

/// Streams accelerometer, gyroscope, and magnetometer data and emits
/// time-aligned [SensorSample]s at a fixed target frequency.
///
/// The OS-reported rate per sensor is only a hint, and each sensor may tick
/// at slightly different times. We keep the most recent reading from each
/// stream and emit a row on a fixed-rate [FixedRateTicker] (default 34 Hz).
class SensorService {
  SensorService({this.targetHz = 34});

  final int targetHz;

  StreamSubscription<AccelerometerEvent>? _accelSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  StreamSubscription<MagnetometerEvent>? _magSub;
  FixedRateTicker? _ticker;

  double _ax = 0, _ay = 0, _az = 0;
  double _gx = 0, _gy = 0, _gz = 0;
  double _mx = 0, _my = 0, _mz = 0;
  bool _haveAccel = false;
  bool _haveGyro = false;
  bool _haveMag = false;

  final StreamController<SensorSample> _controller =
      StreamController<SensorSample>.broadcast();

  Stream<SensorSample> get samples => _controller.stream;

  bool get isRunning => _ticker?.isRunning ?? false;

  Duration get _samplingPeriod =>
      Duration(microseconds: (1000000 / targetHz).round());

  Future<void> start() async {
    if (isRunning) return;

    // Ask each stream for a period slightly faster than our target so that we
    // usually have a fresh value to emit on each timer tick.
    final period = Duration(
      microseconds: (_samplingPeriod.inMicroseconds * 0.8).round(),
    );

    _accelSub = accelerometerEventStream(samplingPeriod: period).listen(
      (e) {
        _ax = e.x;
        _ay = e.y;
        _az = e.z;
        _haveAccel = true;
      },
      onError: (_) {},
      cancelOnError: false,
    );
    _gyroSub = gyroscopeEventStream(samplingPeriod: period).listen(
      (e) {
        _gx = e.x;
        _gy = e.y;
        _gz = e.z;
        _haveGyro = true;
      },
      onError: (_) {},
      cancelOnError: false,
    );
    _magSub = magnetometerEventStream(samplingPeriod: period).listen(
      (e) {
        _mx = e.x;
        _my = e.y;
        _mz = e.z;
        _haveMag = true;
      },
      onError: (_) {},
      cancelOnError: false,
    );

    _ticker = FixedRateTicker(hz: targetHz, onTick: () {
      if (!_haveAccel || !_haveGyro || !_haveMag) {
        return; // wait until all three streams have produced a first value
      }
      final sample = SensorSample(
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        accelX: _ax,
        accelY: _ay,
        accelZ: _az,
        gyroX: _gx,
        gyroY: _gy,
        gyroZ: _gz,
        magX: _mx,
        magY: _my,
        magZ: _mz,
      );
      _controller.add(sample);
    })
      ..start();
  }

  Future<void> stop() async {
    _ticker?.stop();
    _ticker = null;
    await _accelSub?.cancel();
    await _gyroSub?.cancel();
    await _magSub?.cancel();
    _accelSub = null;
    _gyroSub = null;
    _magSub = null;
    _haveAccel = _haveGyro = _haveMag = false;
  }

  Future<void> dispose() async {
    await stop();
    await _controller.close();
  }
}

/// Calls [onTick] at exactly [hz] ticks per second on average.
///
/// `Timer.periodic` can't do this: the Dart VM schedules timers in whole
/// milliseconds, so a 29.41 ms period (34 Hz) runs every 29 ms and yields
/// 34.5 Hz. Instead, tick `n` is due at `n / hz` seconds after [start] on a
/// monotonic clock, and each wait is rounded *up* to the next millisecond.
/// The rounding never accumulates: a tick fires at most ~1 ms after its
/// grid point (plus scheduling jitter), and the next one is aimed at the
/// grid again.
///
/// If the isolate stalls past one or more grid points, those ticks are
/// skipped rather than fired in a burst: a burst would repeat the same
/// cached sensor values with near-identical timestamps.
class FixedRateTicker {
  FixedRateTicker({
    required this.hz,
    required this.onTick,
    Duration Function()? elapsed,
  }) : _elapsedOverride = elapsed;

  final int hz;
  final void Function() onTick;

  /// Time since [start]. Injectable so tests can use a fake clock.
  final Duration Function()? _elapsedOverride;
  final Stopwatch _stopwatch = Stopwatch();

  Timer? _timer;
  int _tick = 0;
  bool _running = false;

  bool get isRunning => _running;

  double get _periodUs => Duration.microsecondsPerSecond / hz;

  Duration get _elapsed => _elapsedOverride?.call() ?? _stopwatch.elapsed;

  void start() {
    if (_running) return;
    _running = true;
    _tick = 0;
    _stopwatch
      ..reset()
      ..start();
    _scheduleNext();
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
    _stopwatch.stop();
  }

  void _scheduleNext() {
    final nowUs = _elapsed.inMicroseconds;
    _tick++;
    var dueUs = (_tick * _periodUs).round();
    if (dueUs <= nowUs) {
      // Fell behind by at least a whole period: skip to the next grid
      // point still in the future.
      _tick = (nowUs / _periodUs).floor() + 1;
      dueUs = (_tick * _periodUs).round();
    }
    final waitMs = ((dueUs - nowUs) / 1000).ceil();
    _timer = Timer(Duration(milliseconds: waitMs), _fire);
  }

  void _fire() {
    if (!_running) return;
    onTick();
    if (_running) _scheduleNext(); // onTick may have called stop()
  }
}

/// Buffered CSV writer for a single recording session.
///
/// Batches rows in memory and flushes to disk periodically to avoid a
/// filesystem write on every sample.
class SessionWriter {
  SessionWriter(this.file, {this.flushEvery = 256});

  final File file;
  final int flushEvery;

  final List<String> _buffer = [];
  IOSink? _sink;
  int _written = 0;

  Future<void> open() async {
    _sink = file.openWrite(mode: FileMode.writeOnly);
    _sink!.writeln(SensorSample.csvHeader.join(','));
  }

  int get sampleCount => _written;

  void add(SensorSample s) {
    _buffer.add(s.toCsvRow());
    _written++;
    if (_buffer.length >= flushEvery) {
      _flushBuffer();
    }
  }

  void _flushBuffer() {
    if (_buffer.isEmpty || _sink == null) return;
    _sink!.writeln(_buffer.join('\n'));
    _buffer.clear();
  }

  Future<void> close() async {
    _flushBuffer();
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
  }
}
