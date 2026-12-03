import 'dart:async';
import 'dart:ui' show DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/widgets.dart';

import '../../domain/app_orientation.dart';
import 'fold_state_service.dart';

/// Device posture as Android defines it for foldables.
///
/// Jetpack WindowManager reports exactly two shapes through
/// `FoldingFeature.state` — FLAT and HALF_OPENED — and Flutter already mirrors
/// it as [DisplayFeature.state]. A shut device is not reported at all, so it is
/// recognised from the panel instead: the cover panel has a phone sized window.
enum FoldPosture {
  /// No foldable panel answered: a phone, a tablet, or a platform without the
  /// API. Nothing may be inferred from this state.
  unknown,

  /// Opened flat, one usable surface.
  expanded,

  /// Half opened: two areas separated by the crease.
  halfOpen,

  /// Shut, running on the cover panel.
  folded,
}

/// Direction of the crease on screen.
enum CreaseAxis { none, horizontal, vertical }

/// One merged reading of the device: posture from the window manager, hinge
/// angle and panel from the platform sensors, crease geometry from the window.
@immutable
final class FoldSnapshot {
  const FoldSnapshot({
    required this.posture,
    required this.axis,
    this.creaseBounds,
    this.angle,
    this.screen = FoldScreen.unknown,
    this.hasHingeSensor = false,
  });

  static const unknown = FoldSnapshot(
    posture: FoldPosture.unknown,
    axis: CreaseAxis.none,
  );

  final FoldPosture posture;
  final CreaseAxis axis;

  /// Crease band in the same logical space as [MediaQueryData.size].
  final Rect? creaseBounds;

  final double? angle;
  final FoldScreen screen;
  final bool hasHingeSensor;

  /// The hold this app adapts to: half opened with the crease running across
  /// the screen, so the upper panel faces the user and the lower one lies on
  /// the table. Everything else keeps the default player.
  bool get isLaptop =>
      posture == FoldPosture.halfOpen && axis == CreaseAxis.horizontal;

  bool get isHalfOpen => posture == FoldPosture.halfOpen;

  /// The hinge sensor's own verdict: the two panels are physically half opened.
  ///
  /// The platform re-derives its posture from the fold's orientation, so turning
  /// a device that stands in this hold makes it re-report the panel as flat even
  /// though the hinge angle has not moved. The angle is the physical truth;
  /// posture alone is not, and dropping the split over it reads to the user as
  /// "rotating broke the layout".
  bool get isPhysicallyHalfOpen =>
      hingeAngleSaysHalfOpen(angle, hasHingeSensor);

  /// Posture name for the on-screen diagnostics.
  String get postureLabel => switch (posture) {
    FoldPosture.unknown => '未知',
    FoldPosture.expanded => '展开',
    FoldPosture.halfOpen => '半开',
    FoldPosture.folded => '合起',
  };

  /// Crease direction for the on-screen diagnostics.
  String get creaseLabel => switch (axis) {
    CreaseAxis.none => '无',
    CreaseAxis.horizontal => '横',
    CreaseAxis.vertical => '竖',
  };

  @override
  bool operator ==(Object other) =>
      other is FoldSnapshot &&
      other.posture == posture &&
      other.axis == axis &&
      other.creaseBounds == creaseBounds &&
      other.angle == angle &&
      other.screen == screen &&
      other.hasHingeSensor == hasHingeSensor;

  @override
  int get hashCode =>
      Object.hash(posture, axis, creaseBounds, angle, screen, hasHingeSensor);

  @override
  String toString() =>
      'FoldSnapshot(${posture.name}, ${axis.name}, '
      'crease: $creaseBounds, angle: $angle, screen: ${screen.name})';
}

/// Each side of the crease has to keep at least this share of the screen.
const _minAreaFraction = 0.15;

/// The window orientation that keeps the crease across the screen.
///
/// The hinge is a line fixed to the panel, so the crease runs across a portrait
/// window and down a landscape one. A video that locked the window landscape
/// before the device was folded therefore reaches the hold with a vertical
/// crease: the device is half opened, but [FoldSnapshot.isLaptop] can never
/// become true in that window. The only way in is to turn the window first, so
/// a vertical crease asks for the opposite of the current orientation while a
/// horizontal one asks to keep it.
///
/// Returns null when the device is not half opened or no window has been
/// reported yet — both mean "the hold does not own the screen".
FullScreenOrientation? holdWindowOrientation(
  FoldSnapshot snapshot,
  Size windowSize,
) {
  if (!snapshot.isHalfOpen) return null;
  if (windowSize.isEmpty) return null;
  final landscape = windowSize.width > windowSize.height;
  if (snapshot.axis == CreaseAxis.vertical) {
    return landscape
        ? FullScreenOrientation.portrait
        : FullScreenOrientation.landscape;
  }
  return landscape
      ? FullScreenOrientation.landscape
      : FullScreenOrientation.portrait;
}

/// Merges the window's display features with the sensor reading.
///
/// Pure so the rules can be tested without a window: [media] supplies posture
/// and crease geometry, [native] supplies the angle and panel that Android only
/// exposes through sensors.
FoldSnapshot resolveFoldSnapshot(MediaQueryData media, FoldState native) {
  final size = media.size;
  if (size.isEmpty) return FoldSnapshot.unknown;

  // The posture is re-derived by the platform and a turned device can be
  // re-reported as flat while the hinge angle is unchanged. When the sensor
  // proves the panels are still half opened, its verdict outranks the posture.
  final halfOpenByHinge = native.isPhysicallyHalfOpen;
  var sawFoldable = false;
  for (final feature in media.displayFeatures) {
    final foldable =
        feature.type == DisplayFeatureType.hinge ||
        feature.type == DisplayFeatureType.fold;
    if (!foldable) continue;
    sawFoldable = true;
    // A flat crease is still reported on most folding panels, and treating its
    // presence alone as "half open" would split a fully opened screen. When the
    // hinge angle proves the panels are half opened, a re-derived posture has
    // to stand aside: the angle band excludes a truly flat (180°) or shut (0°)
    // panel, so the reading cannot split a screen that is not in the hold.
    final reported = feature.state;
    final halfOpen =
        reported == DisplayFeatureState.postureHalfOpened ||
        (halfOpenByHinge &&
            (reported == DisplayFeatureState.postureFlat ||
                reported == DisplayFeatureState.unknown));
    if (!halfOpen) continue;
    final bounds = feature.bounds;
    if (!bounds.left.isFinite ||
        !bounds.top.isFinite ||
        !bounds.width.isFinite ||
        !bounds.height.isFinite) {
      continue;
    }
    // A hinge is reported as a band with two real dimensions, while many panels
    // report a fold as a line with zero thickness along the bend. Comparing the
    // two dimensions therefore identifies the crease direction in both cases;
    // rejecting a zero-thickness box would throw away the fold reading.
    final horizontal = bounds.width > bounds.height;
    final vertical = bounds.height > bounds.width;
    if (!horizontal && !vertical) continue;
    // Both panels need room to be worth splitting, and a crease pinned to an
    // edge is a measurement glitch rather than a posture.
    final split = horizontal ? bounds.center.dy : bounds.center.dx;
    final extent = horizontal ? size.height : size.width;
    if (split < extent * _minAreaFraction ||
        split > extent * (1 - _minAreaFraction)) {
      // Dropping this silently would leave a panel that really does report an
      // edge-pinned crease with no split and no way to tell why.
      assert(() {
        debugPrint(
          'fold: crease at ${split.round()} of ${extent.round()} ignored, '
          'closer to the edge than the split allows',
        );
        return true;
      }());
      continue;
    }
    return FoldSnapshot(
      posture: FoldPosture.halfOpen,
      axis: horizontal ? CreaseAxis.horizontal : CreaseAxis.vertical,
      creaseBounds: bounds,
      angle: native.angle,
      screen: native.screen,
      hasHingeSensor: native.hasHingeSensor,
    );
  }

  // A panel that reports nothing but is foldable is opened flat or shut. The
  // hinge sensor proves the panel exists when the window manager stays silent.
  final foldableDevice = sawFoldable || native.hasHingeSensor;
  return FoldSnapshot(
    posture: !foldableDevice
        ? FoldPosture.unknown
        : native.screen == FoldScreen.outer
        ? FoldPosture.folded
        : FoldPosture.expanded,
    axis: CreaseAxis.none,
    angle: native.angle,
    screen: native.screen,
    hasHingeSensor: native.hasHingeSensor,
  );
}

/// The system-wide fold state: window posture, hinge angle and active panel.
///
/// One instance is shared by the whole app so the player, future features and
/// diagnostics all read the same reading instead of each subscribing again.
class FoldStateManager extends ChangeNotifier {
  FoldStateManager({
    FoldStateService? service,
    this.laptopSettleDelay = const Duration(milliseconds: 600),
  }) : _service = service ?? FoldStateService.instance;

  static final instance = FoldStateManager();

  final FoldStateService _service;

  /// How long the laptop hold must persist before it is published.
  ///
  /// Folding a device passes through the same reported posture on the way to a
  /// fully closed or a fully open panel, and a picture that jumps to the split
  /// layout and back mid-gesture reads as a glitch. Leaving the hold is not
  /// delayed: that is what the user is watching happen.
  final Duration laptopSettleDelay;

  FoldSnapshot _snapshot = FoldSnapshot.unknown;
  FoldState _native = FoldState.unknown;
  MediaQueryData? _media;
  StreamSubscription<FoldState>? _subscription;
  Timer? _settle;

  FoldSnapshot get snapshot => _snapshot;

  /// Window size of the last report, in the same logical space as the pages.
  /// Zero before the first frame has reported anything.
  Size get windowSize => _media?.size ?? Size.zero;

  /// Latest merged reading. Callers that only need the answer once use this
  /// instead of subscribing.
  FoldState get nativeState => _native;

  void start() {
    if (_subscription != null) return;
    _subscription = _service.changes.listen((state) {
      if (state == _native) return;
      _native = state;
      _apply();
    }, onError: (Object _) {});
    unawaited(_readOnce());
  }

  /// Feeds the window geometry. The posture itself comes from the display
  /// features, which only exist in the widget tree.
  void reportDisplay(MediaQueryData media) {
    if (_media == media) return;
    final previous = _media?.size;
    _media = media;
    final notified = _apply();
    // The snapshot describes the crease, not the window. A hold whose window
    // changed shape still needs to be re-announced, because the orientation pin
    // a consumer takes from [windowSize] would otherwise describe a window that
    // no longer exists. Everywhere else a resize is not a posture change.
    if (!notified && _snapshot.isLaptop && previous != media.size) {
      notifyListeners();
    }
  }

  Future<void> _readOnce() async {
    final state = await _service.read();
    if (state == _native) return;
    _native = state;
    _apply();
  }

  /// Returns whether the published snapshot changed here.
  bool _apply() {
    final next = _resolve();
    if (next == _snapshot) {
      // A hold that stopped being one before its confirmation is moot.
      if (!next.isLaptop) _cancelSettle();
      return false;
    }
    if (next.isLaptop && !_snapshot.isLaptop) return _confirmLaptop();
    _cancelSettle();
    _snapshot = next;
    notifyListeners();
    return true;
  }

  FoldSnapshot _resolve() {
    final media = _media;
    return media == null
        ? _snapshot.copyWithNative(_native)
        : resolveFoldSnapshot(media, _native);
  }

  /// Returns whether the hold was published right away.
  bool _confirmLaptop() {
    if (laptopSettleDelay <= Duration.zero) {
      _snapshot = _resolve();
      notifyListeners();
      return true;
    }
    // The first deadline stands. Folding is a continuous gesture and the window
    // reports every step of it, so restarting the clock on each report would
    // push the deadline out for as long as the user keeps moving their hands.
    if (_settle != null) return false;
    _settle = Timer(laptopSettleDelay, () {
      _settle = null;
      // Re-read: the device kept moving during the confirmation window, and the
      // gesture may have ended somewhere other than the hold it started in.
      final settled = _resolve();
      if (settled == _snapshot) return;
      _snapshot = settled;
      notifyListeners();
    });
    return false;
  }

  void _cancelSettle() {
    _settle?.cancel();
    _settle = null;
  }

  /// True while a hold is waiting for its confirmation.
  bool get isSettlingLaptop => _settle != null;

  @override
  void dispose() {
    _cancelSettle();
    unawaited(_subscription?.cancel());
    _subscription = null;
    super.dispose();
  }
}

extension on FoldSnapshot {
  /// Native-only update before the first frame has reported a window.
  FoldSnapshot copyWithNative(FoldState native) => FoldSnapshot(
    posture: posture,
    axis: axis,
    creaseBounds: creaseBounds,
    angle: native.angle,
    screen: native.screen,
    hasHingeSensor: native.hasHingeSensor,
  );
}

/// Publishes the shared manager and refreshes it when window metrics change.
///
/// Lives inside the interface-scale box so the crease and the pages share one
/// coordinate space.
class FoldStateScope extends StatefulWidget {
  const FoldStateScope({super.key, required this.child, this.manager});

  final Widget child;

  /// Injectable for tests; production uses the shared instance.
  final FoldStateManager? manager;

  /// Reads the snapshot and subscribes the caller to later changes.
  static FoldSnapshot of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_FoldStateNotifier>()
          ?.notifier
          ?.snapshot ??
      FoldSnapshot.unknown;

  /// Reads without subscribing, for callbacks that only act on the value.
  static FoldSnapshot read(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<_FoldStateNotifier>()
          ?.notifier
          ?.snapshot ??
      FoldSnapshot.unknown;

  static FoldStateManager? maybeManagerOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_FoldStateNotifier>()
      ?.notifier;

  @override
  State<FoldStateScope> createState() => _FoldStateScopeState();
}

class _FoldStateScopeState extends State<FoldStateScope>
    with WidgetsBindingObserver {
  late final FoldStateManager _manager =
      widget.manager ?? FoldStateManager.instance;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _manager.start();
    _scheduleReport();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleReport();
  }

  @override
  void didChangeMetrics() => _scheduleReport();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The report is deferred to the end of the frame: the manager notifies its
  /// dependents, and doing that while dependencies resolve would mark widgets
  /// dirty in the middle of a build.
  void _scheduleReport() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      _manager.reportDisplay(MediaQuery.of(context));
    });
  }

  @override
  Widget build(BuildContext context) =>
      _FoldStateNotifier(notifier: _manager, child: widget.child);
}

class _FoldStateNotifier extends InheritedNotifier<FoldStateManager> {
  const _FoldStateNotifier({required super.notifier, required super.child});
}
