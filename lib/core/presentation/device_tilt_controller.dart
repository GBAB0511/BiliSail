import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../platform/device_tilt_service.dart';

/// The single owner of the device orientation subscription for a page.
///
/// One controller feeds every card in a feed; no card subscribes to a sensor on
/// its own. The controller:
///
/// * converts the fused orientation into a normalised tilt in `[-1, 1]`,
/// * removes the angle the phone was held at when the effect started, so
///   "level" means "the way I was already holding it",
/// * low-pass filters the signal, because the fused sensor is noisy enough that
///   an unfiltered value makes text shimmer,
/// * caps notifications at ~30 Hz instead of the sensor's own rate,
/// * stops updating while the list is scrolling, where a moving layer only adds
///   work to frames that are already busy,
/// * decays back to level instead of snapping when it is switched off.
final class DeviceTiltController extends ChangeNotifier {
  DeviceTiltController([this._service = const DeviceTiltService()]);

  /// Deflection that counts as "fully tilted": ~8.6°.
  ///
  /// The first version used 24°, which mapped the 4-6° that a wrist actually
  /// moves while reading to a deflection of 0.2 — under a tenth of a degree of
  /// rotation, i.e. nothing visible. A hand tilting the phone on purpose now
  /// reaches the top of the curve, and small movements still stay proportional.
  static const _fullTilt = 0.15;

  /// Angles below this are treated as level; it absorbs the residual noise of
  /// a hand that is trying to hold still.
  static const _deadZone = 0.006;

  /// Filter weight for each sample. Low enough to kill tremor, high enough that
  /// the card follows the hand within about 70 ms.
  static const _smoothing = 0.3;

  /// Minimum gap between notifications (~30 Hz).
  static const _emitInterval = Duration(milliseconds: 33);

  /// Per-tick decay used when returning to level.
  static const _settleDecay = 0.72;
  static const _settleInterval = Duration(milliseconds: 33);

  final DeviceTiltService _service;
  final Stopwatch _clock = Stopwatch();

  StreamSubscription<DeviceOrientationSample>? _subscription;
  Timer? _settleTimer;
  Duration? _lastEmit;

  bool _active = false;
  bool _available = false;
  bool _supported = false;
  bool _landscape = false;
  bool _scrolling = false;
  bool _disposed = false;

  double _x = 0;
  double _y = 0;
  double? _rollBase;
  double? _pitchBase;

  /// Horizontal deflection, `-1` fully left and `1` fully right.
  double get x => _x;

  /// Vertical deflection, `-1` toward the user and `1` away.
  double get y => _y;

  /// Whether the platform answered with a usable sensor.
  bool get available => _available;

  bool get active => _active;

  /// Enables or releases the sensor.
  ///
  /// Called from a single place per page, driven by the setting, page activity
  /// and app lifecycle. Turning it off cancels the subscription and animates
  /// back to level, which is the only time the controller keeps a timer.
  Future<void> setActive(bool value) async {
    if (_disposed || _active == value) return;
    _active = value;
    if (value) {
      await _start();
    } else {
      await _stop();
      _settle();
    }
  }

  /// Freezes updates while the list is being scrolled.
  ///
  /// Samples are still filtered so the value is correct the moment scrolling
  /// ends; only the notification is skipped.
  void setScrolling(bool value) {
    if (_disposed || _scrolling == value) return;
    _scrolling = value;
    if (value) return;
    _emit(force: true);
  }

  /// Swaps the axes for a landscape window, where the device's long axis is
  /// horizontal on screen.
  void setLandscape(bool value) {
    if (_disposed || _landscape == value) return;
    _landscape = value;
    _rollBase = null;
    _pitchBase = null;
  }

  Future<void> _start() async {
    if (_subscription != null) return;
    if (!_supported) {
      _supported = await _service.isSupported();
      if (_disposed || !_active) return;
    }
    _available = _supported;
    if (!_supported) return;
    _settleTimer?.cancel();
    _settleTimer = null;
    _rollBase = null;
    _pitchBase = null;
    _clock.start();
    _subscription = _service.samples().listen(
      _onSample,
      onError: (Object _, StackTrace _) => _onFailure(),
    );
  }

  Future<void> _stop() async {
    await _subscription?.cancel();
    _subscription = null;
    _clock.stop();
    _lastEmit = null;
  }

  void _onFailure() {
    unawaited(_stop());
    _available = false;
    if (_disposed) return;
    notifyListeners();
    // A failed sensor must not leave the cards frozen at their last angle.
    _settle();
  }

  void _onSample(DeviceOrientationSample sample) {
    if (_disposed || !_active) return;
    // Landscape swaps which physical rotation shows up as a horizontal tilt.
    final roll = _landscape ? sample.pitch : sample.roll;
    final pitch = _landscape ? -sample.roll : sample.pitch;
    final rollBase = _rollBase ??= roll;
    final pitchBase = _pitchBase ??= pitch;
    final targetX = _normalize(roll - rollBase);
    final targetY = _normalize(pitch - pitchBase);
    _x += (targetX - _x) * _smoothing;
    _y += (targetY - _y) * _smoothing;
    _emit();
  }

  double _normalize(double radians) {
    final value = (radians / _fullTilt).clamp(-1.0, 1.0);
    return value.abs() < _deadZone ? 0 : value;
  }

  void _emit({bool force = false}) {
    if (_disposed || _scrolling) return;
    if (!force) {
      final now = _clock.elapsed;
      final last = _lastEmit;
      if (last != null && now - last < _emitInterval) return;
      _lastEmit = now;
    } else {
      _lastEmit = _clock.elapsed;
    }
    notifyListeners();
  }

  /// Exponential decay to level after the sensor is released.
  void _settle() {
    _settleTimer?.cancel();
    if (_disposed || (_x == 0 && _y == 0)) return;
    _settleTimer = Timer.periodic(_settleInterval, (timer) {
      if (_disposed) {
        timer.cancel();
        return;
      }
      _x *= _settleDecay;
      _y *= _settleDecay;
      final settled = _x.abs() < .002 && _y.abs() < .002;
      if (settled) {
        _x = 0;
        _y = 0;
        timer.cancel();
        _settleTimer = null;
      }
      notifyListeners();
    });
  }

  /// Rotation in radians for a fully deflected card at `depth` 1.
  ///
  /// 2.4° at the body. The visible signal is the perspective keystone, not the
  /// angle: a 180 dp card puts its near edge ~4 dp taller than its far edge at
  /// full deflection, which reads as depth without looking like a wobbling
  /// panel. The cover adds 0.6° more through a nested [depth], enough to
  /// separate it from the card surface without opening a gap at its corners.
  static double rotationFor(double deflection, double depth) =>
      deflection * math.pi / 180 * 2.4 * depth;

  @override
  void dispose() {
    _disposed = true;
    _settleTimer?.cancel();
    _settleTimer = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    super.dispose();
  }
}
