import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

/// One fused orientation reading from the platform.
///
/// Android reports `Sensor.TYPE_ROTATION_VECTOR`: a quaternion already fused
/// from accelerometer, gyroscope and magnetometer. Using raw accelerometer
/// values instead would mix gravity with linear hand movement and cannot tell
/// "tilted" from "moved", so only the fused vector is accepted here.
///
/// The quaternion is converted in Dart so the mapping stays testable and the
/// native side only has to publish what the sensor said.
final class DeviceOrientationSample {
  const DeviceOrientationSample({required this.roll, required this.pitch});

  /// Rotation around the device's long axis, in radians; this is what changes
  /// when a phone is tilted left or right.
  final double roll;

  /// Rotation around the device's short axis, in radians.
  final double pitch;

  /// Returns null for anything that is not a four-component quaternion.
  static DeviceOrientationSample? tryFromEvent(Object? event) {
    if (event is! List || event.length < 4) return null;
    final values = <double>[];
    for (var index = 0; index < 4; index++) {
      final value = event[index];
      if (value is! num || !value.isFinite) return null;
      values.add(value.toDouble());
    }
    final x = values[0];
    final y = values[1];
    final z = values[2];
    final w = values[3];
    final sinPitch = 2 * (w * y - z * x);
    return DeviceOrientationSample(
      roll: math.atan2(2 * (w * x + y * z), 1 - 2 * (x * x + y * y)),
      pitch: sinPitch.abs() >= 1
          ? (sinPitch.isNegative ? -math.pi / 2 : math.pi / 2)
          : math.asin(sinPitch),
    );
  }
}

/// The only entry point to the device orientation sensor.
///
/// A platform without the channel (desktop, or a build that has not registered
/// the native handler) reports itself unsupported instead of throwing into the
/// feed, so callers can degrade to static cards without a try/catch of their
/// own.
final class DeviceTiltService {
  const DeviceTiltService();

  static const _events = EventChannel('bilisail/device_tilt_events');
  static const _methods = MethodChannel('bilisail/device_tilt');

  Future<bool> isSupported() async {
    try {
      return await _methods.invokeMethod<bool>('isSupported') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Fused orientation at the rate the native handler samples it (~30 Hz).
  ///
  /// The stream is a broadcast stream, so cancelling the subscription is what
  /// unregisters the sensor; there is no separate "stop" call to forget.
  Stream<DeviceOrientationSample> samples() => _events
      .receiveBroadcastStream()
      .map<DeviceOrientationSample?>(DeviceOrientationSample.tryFromEvent)
      .where((sample) => sample != null)
      .cast<DeviceOrientationSample>();
}
