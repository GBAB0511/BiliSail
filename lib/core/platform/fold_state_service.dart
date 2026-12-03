import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Which physical panel the app window is on.
enum FoldScreen { inner, outer, unknown }

/// One measurement of the device fold state.
///
/// Everything below [FoldScreen] naming is raw: the platform reports a hinge
/// angle and a window size, and the panel name is derived here so the rule can
/// be unit tested instead of living in Kotlin.
@immutable
final class FoldState {
  const FoldState({
    this.angle,
    this.hasHingeSensor = false,
    this.widthDp = 0,
    this.heightDp = 0,
    this.displayId = 0,
  });

  /// Hinge angle in degrees, 0 closed and 180 flat. Null until a sample lands.
  final double? angle;

  /// Whether the platform registered a hinge sensor at all. Without one the
  /// angle stays null and no posture can be inferred from it.
  final bool hasHingeSensor;

  final double widthDp;
  final double heightDp;
  final int displayId;

  static const unknown = FoldState();

  /// Shortest side of the window, the only stable measure across rotations.
  double get shortestSideDp => widthDp < heightDp ? widthDp : heightDp;

  /// The cover panel of any foldable is phone sized, while the inner panel is
  /// tablet sized. Measured against the shortest side so rotation does not
  /// change the answer. A hinge angle near zero means the device is shut and
  /// only the cover panel can be showing, which also covers the case where the
  /// inner panel keeps a large window while folded.
  FoldScreen get screen {
    if (widthDp <= 0 || heightDp <= 0) return FoldScreen.unknown;
    final foldedShut = angle != null && angle! < _closedAngle;
    if (foldedShut) return FoldScreen.outer;
    return shortestSideDp >= _innerMinShortestSide
        ? FoldScreen.inner
        : FoldScreen.outer;
  }

  String get screenLabel => switch (screen) {
    FoldScreen.inner => '内屏',
    FoldScreen.outer => '外屏',
    FoldScreen.unknown => '未知',
  };

  /// Rounded for display; the sensor is noisy enough that decimals would only
  /// make the label flicker.
  String get angleLabel {
    final value = angle;
    if (value == null) return '未知';
    return '${value.round()}度';
  }

  String get label => '当前屏幕：$screenLabel；当前折叠角度：$angleLabel';

  /// The hinge sensor's own verdict: the two panels are physically half opened.
  ///
  /// The platform re-derives its posture from the fold's orientation, so turning
  /// a device that stands in the laptop hold makes it re-report the panel as
  /// flat even though the hinge angle has not moved. The angle is the physical
  /// truth; posture alone is not.
  bool get isPhysicallyHalfOpen =>
      hingeAngleSaysHalfOpen(angle, hasHingeSensor);

  @override
  bool operator ==(Object other) =>
      other is FoldState &&
      other.angle == angle &&
      other.hasHingeSensor == hasHingeSensor &&
      other.widthDp == widthDp &&
      other.heightDp == heightDp &&
      other.displayId == displayId;

  @override
  int get hashCode =>
      Object.hash(angle, hasHingeSensor, widthDp, heightDp, displayId);

  @override
  String toString() =>
      'FoldState(angle: $angle, hinge: $hasHingeSensor, '
      '${widthDp.round()}x${heightDp.round()}dp, display: $displayId)';
}

/// A shut fold sits close to zero; a few degrees of sensor noise must not be
/// read as an open device.
const _closedAngle = 15.0;

/// Half opened per the platform's own definition: a hinge angle between these
/// bounds. Judged here so the verdict survives a posture the platform
/// re-derived from the fold's orientation after the device was turned.
const _halfOpenAngleMin = 30.0;
const _halfOpenAngleMax = 150.0;

/// Whether a hinge angle reading proves the panels are physically half opened.
bool hingeAngleSaysHalfOpen(double? angle, bool hasHingeSensor) =>
    hasHingeSensor &&
    angle != null &&
    angle >= _halfOpenAngleMin &&
    angle <= _halfOpenAngleMax;

/// A cover panel stays well below this even on a large phone, while an inner
/// panel is always wider than a tablet's portrait width.
const _innerMinShortestSide = 480.0;

/// Streams the platform fold state while someone is listening.
///
/// Android answers through `bilisail/fold_state_events`; other platforms are
/// absent, so the state stays [FoldState.unknown] and the label says so instead
/// of inventing a panel.
class FoldStateService {
  FoldStateService({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    TargetPlatform? platform,
  }) : _methods = methodChannel ?? const MethodChannel('bilisail/fold_state'),
       _events =
           eventChannel ?? const EventChannel('bilisail/fold_state_events'),
       _platform = platform ?? defaultTargetPlatform;

  static final instance = FoldStateService();

  final MethodChannel _methods;
  final EventChannel _events;
  final TargetPlatform _platform;

  FoldState _last = FoldState.unknown;
  Stream<FoldState>? _stream;

  FoldState get last => _last;

  bool get isSupported => _platform == TargetPlatform.android;

  /// Broadcast so several labels can watch without reopening the sensor.
  Stream<FoldState> get changes {
    if (!isSupported) return Stream.value(FoldState.unknown);
    return _stream ??= _events
        .receiveBroadcastStream()
        .map((event) {
          final state = _parse(event);
          _last = state;
          return state;
        })
        .handleError((Object error) {
          // A missing platform implementation must not surface as a stream error in
          // the player; the label degrades to "未知".
          debugPrint('fold state unavailable: $error');
        })
        .asBroadcastStream();
  }

  Future<FoldState> read() async {
    if (!isSupported) return FoldState.unknown;
    try {
      final result = await _methods.invokeMethod<Object>('read');
      // Keep `last` in step with what was just read: a label built after this
      // call must not start from an older reading.
      return _last = _parse(result);
    } on MissingPluginException {
      return FoldState.unknown;
    } on PlatformException catch (error) {
      debugPrint('fold state read failed: ${error.code}');
      return FoldState.unknown;
    }
  }

  FoldState _parse(Object? event) {
    if (event is! Map) return FoldState.unknown;
    final angle = event['angle'];
    return FoldState(
      angle: angle is num ? angle.toDouble() : null,
      hasHingeSensor: event['hasHingeSensor'] == true,
      widthDp: (event['widthDp'] as num?)?.toDouble() ?? 0,
      heightDp: (event['heightDp'] as num?)?.toDouble() ?? 0,
      displayId: (event['displayId'] as num?)?.toInt() ?? 0,
    );
  }
}
