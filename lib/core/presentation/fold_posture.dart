import 'dart:ui' show DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/widgets.dart';

/// Result of inspecting the current view's [DisplayFeature]s.
///
/// Coordinates are logical pixels in the view's own coordinate space, the same
/// space [MediaQueryData.size] uses, so hinge bounds can be compared with
/// layout geometry directly.
@immutable
final class FoldPosture {
  const FoldPosture({
    required this.isTabletop,
    required this.isInnerDisplay,
    this.hingeBounds,
  });

  static const unfolded = FoldPosture(isTabletop: false, isInnerDisplay: false);

  /// The device is half-opened with a horizontal crease, i.e. it can stand on
  /// a table with one panel facing the user.
  final bool isTabletop;

  /// A folding panel is driving this view. Distinguishes the inner flexible
  /// display from a non-foldable window even when the device is not half-open.
  final bool isInnerDisplay;

  /// The crease band. Its height is the physical gap on hinged dual-screen
  /// devices and is usually zero for continuously folding panels.
  final Rect? hingeBounds;

  @override
  bool operator ==(Object other) =>
      other is FoldPosture &&
      other.isTabletop == isTabletop &&
      other.isInnerDisplay == isInnerDisplay &&
      other.hingeBounds == hingeBounds;

  @override
  int get hashCode => Object.hash(isTabletop, isInnerDisplay, hingeBounds);

  @override
  String toString() =>
      'FoldPosture(tabletop: $isTabletop, inner: $isInnerDisplay, '
      'hinge: $hingeBounds)';
}

/// Derives the posture from a single [MediaQueryData] snapshot.
///
/// Exposed separately so the rules can be unit tested without a widget tree.
FoldPosture resolveFoldPosture(MediaQueryData media) {
  final size = media.size;
  if (size.isEmpty) return FoldPosture.unfolded;

  Rect? horizontalHinge;
  var hasFoldablePanel = false;
  for (final feature in media.displayFeatures) {
    // A physical hinge and a flexible crease are both reported as a band the
    // layout must not cross. Cutouts never split the surface, so they cannot
    // express a tabletop posture.
    final isFoldable =
        feature.type == DisplayFeatureType.hinge ||
        feature.type == DisplayFeatureType.fold;
    if (!isFoldable) continue;
    hasFoldablePanel = true;
    // Checking the state, not just the presence of a crease, is what keeps the
    // default layout in the unfolded state: a fully opened foldable still
    // reports its crease (with [DisplayFeatureState.postureFlat]) because the
    // panel is physically bent, but the two halves face the same direction and
    // a top/bottom split would waste the whole screen.
    if (feature.state != DisplayFeatureState.postureHalfOpened) continue;
    final bounds = feature.bounds;
    if (bounds.width <= 0 || bounds.hasNaN) continue;
    if (!bounds.top.isFinite || !bounds.height.isFinite) continue;
    if (bounds.top <= 0 || bounds.top >= size.height) continue;
    // Only a horizontal crease produces the tabletop arrangement (picture
    // above, controls resting on the table below). A half-opened book posture
    // has a vertical crease and is left to the default layout.
    if (bounds.width < bounds.height * 2) continue;
    // Reject creases pinned to an edge: both halves need usable room.
    if (bounds.top < size.height * 0.2) continue;
    if (bounds.top > size.height * 0.85) continue;
    horizontalHinge = bounds;
    break;
  }

  // A folded-shut device drives its outer screen, which reports no crease and
  // is narrower than any inner panel; a fully opened device reports the crease
  // as flat. Both cases, and every non-foldable display, must fall back to the
  // existing layout instead of guessing a split from the window size.
  final innerDisplay =
      hasFoldablePanel && size.shortestSide >= _minInnerDisplayShortSide;
  return FoldPosture(
    isTabletop: horizontalHinge != null && innerDisplay,
    isInnerDisplay: innerDisplay,
    hingeBounds: horizontalHinge,
  );
}

/// Xiaomi 18 Fold's inner panel is 7.58" at roughly 1.414:1, far above phone
/// width. The floor only filters out narrow windows that still report a
/// foldable panel (for example an unfolded outer screen).
const _minInnerDisplayShortSide = 480.0;

/// Holds the resolved posture plus the user's per-setup opt-out.
///
/// Suppression is cleared as soon as the device leaves the tabletop posture, so
/// re-folding always offers the split layout again.
final class FoldPostureController extends ChangeNotifier {
  FoldPosture _posture = FoldPosture.unfolded;
  bool _suppressed = false;

  FoldPosture get posture => _posture;

  bool get isTabletopVisible => _posture.isTabletop && !_suppressed;

  /// What the layout should act on, i.e. [posture] minus a suppressed split.
  FoldPosture get effective => _suppressed && _posture.isTabletop
      ? FoldPosture(
          isTabletop: false,
          isInnerDisplay: _posture.isInnerDisplay,
          hingeBounds: _posture.hingeBounds,
        )
      : _posture;

  /// The crease to split at, or null while the default layout is in charge.
  Rect? get activeHingeBounds =>
      isTabletopVisible ? _posture.hingeBounds : null;

  void apply(FoldPosture next) {
    final suppressed = _suppressed && next.isTabletop;
    if (next == _posture && suppressed == _suppressed) return;
    _posture = next;
    _suppressed = suppressed;
    notifyListeners();
  }

  /// Keeps the default layout until the device is unfolded and folded again.
  void suppressTabletop() {
    if (_suppressed || !_posture.isTabletop) return;
    _suppressed = true;
    notifyListeners();
  }
}

/// Publishes [FoldPosture] to the subtree and rebuilds only on real changes.
///
/// Metrics updates arrive through [WidgetsBindingObserver.didChangeMetrics]
/// (fed by `PlatformDispatcher.onMetricsChanged`); nothing is polled in build.
class FoldPostureDetector extends StatefulWidget {
  const FoldPostureDetector({super.key, required this.child});

  final Widget child;

  /// Reads the effective posture and subscribes the caller to later changes.
  static FoldPosture of(BuildContext context) =>
      maybeControllerOf(context)?.effective ?? FoldPosture.unfolded;

  static FoldPostureController? maybeControllerOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FoldPostureScope>()?.notifier;

  @override
  State<FoldPostureDetector> createState() => _FoldPostureDetectorState();
}

class _FoldPostureDetectorState extends State<FoldPostureDetector>
    with WidgetsBindingObserver {
  final _controller = FoldPostureController();
  bool _syncScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleSync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleSync();
  }

  @override
  void didChangeMetrics() => _scheduleSync();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  /// Inherited notifier updates are deferred to the end of the frame: applying
  /// them while dependencies are being resolved would mark dependents dirty in
  /// the middle of a build.
  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      _controller.apply(resolveFoldPosture(MediaQuery.of(context)));
    });
  }

  @override
  Widget build(BuildContext context) =>
      _FoldPostureScope(notifier: _controller, child: widget.child);
}

class _FoldPostureScope extends InheritedNotifier<FoldPostureController> {
  const _FoldPostureScope({required super.notifier, required super.child});
}
