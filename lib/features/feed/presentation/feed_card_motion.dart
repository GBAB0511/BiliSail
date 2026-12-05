import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/app_motion.dart';
import '../../../core/presentation/app_foreground.dart';
import '../../../core/presentation/device_tilt_controller.dart';
import '../../../core/presentation/motion_preferences.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../shared/ui/card_tilt.dart';
import '../../settings/application/settings_controller.dart';

/// Owns the feed page's single orientation subscription and the record of which
/// cards have already played their entrance.
///
/// Everything expensive lives here rather than in the cards: one controller,
/// one sensor subscription, one registry. The cards only read the scope.
///
/// Activation follows the full set of conditions that make the effect worth its
/// battery cost: the setting is on, the page is the visible workspace page, the
/// app is in the foreground and the platform does not ask for reduced motion.
final class FeedCardMotion extends ConsumerStatefulWidget {
  const FeedCardMotion({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<FeedCardMotion> createState() => _FeedCardMotionState();
}

final class _FeedCardMotionState extends ConsumerState<FeedCardMotion> {
  final DeviceTiltController _tilt = DeviceTiltController();
  final Set<Object> _seen = <Object>{};
  bool _landscape = false;

  @override
  void dispose() {
    _tilt.dispose();
    super.dispose();
  }

  void _sync({required bool enabled, required bool landscape}) {
    if (landscape != _landscape) {
      _landscape = landscape;
      _tilt.setLandscape(landscape);
    }
    if (_tilt.active == enabled) return;
    // Subscribing to a platform channel is a side effect; defer it so a build
    // pass never starts or stops the sensor.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tilt.setActive(enabled);
    });
  }

  bool _onScroll(ScrollNotification notification) {
    // Only vertical movement pauses the effect. Notifications from the feed
    // list arrive with a depth above zero because they bubble through the
    // channel PageView, so depth is not a usable filter here; a horizontal
    // channel swipe should also leave the cards steady instead of frozen.
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification) {
      _tilt.setScrolling(true);
    } else if (notification is ScrollEndNotification) {
      _tilt.setScrolling(false);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = shouldReduceMotion(context);
    final tiltEnabled = ref.watch(
      settingsControllerProvider.select(
        (value) => value.value?.feedCardTilt ?? true,
      ),
    );
    final foreground = ref.watch(appForegroundProvider);
    final enabled =
        tiltEnabled &&
        !reduceMotion &&
        foreground &&
        WorkspaceActivity.isActive(context);
    _sync(
      enabled: enabled,
      landscape: MediaQuery.orientationOf(context) == Orientation.landscape,
    );
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CardTiltScope(
        controller: _tilt,
        enabled: enabled,
        seen: _seen,
        child: widget.child,
      ),
    );
  }
}

/// Fades and lifts a card the first time it appears in a feed session.
///
/// The entrance is claimed from the shared registry in [CardTiltScope], so it
/// plays once per item: scrolling away and back, switching channels or
/// returning to the page does not replay it, while genuinely new items from a
/// refresh or the next page still do.
final class FeedCardEntrance extends StatefulWidget {
  const FeedCardEntrance({
    super.key,
    required this.id,
    required this.index,
    required this.child,
  });

  final Object id;
  final int index;
  final Widget child;

  @override
  State<FeedCardEntrance> createState() => _FeedCardEntranceState();
}

final class _FeedCardEntranceState extends State<FeedCardEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _opacity;
  Animation<Offset>? _offset;
  bool _decided = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_decided) return;
    _decided = true;
    final scope = CardTiltScope.maybeOf(context);
    if (scope == null || shouldReduceMotion(context)) return;
    if (!scope.markEntrance(widget.id)) return;
    // Only the first row staggers; anything further down starts immediately so
    // content scrolled into view never waits on an animation.
    final steps = widget.index < AppMotion.maxStaggerSteps ? widget.index : 0;
    final delay = AppMotion.entranceLead + AppMotion.stagger * steps;
    final total = AppMotion.entrance + delay;
    final controller = AnimationController(vsync: this, duration: total);
    final curved = CurvedAnimation(
      parent: controller,
      curve: Interval(
        delay.inMilliseconds / total.inMilliseconds,
        1,
        curve: AppMotion.enterCurve,
      ),
    );
    _controller = controller;
    _opacity = curved;
    _offset = Tween<Offset>(
      begin: const Offset(0, AppMotion.entranceOffset),
      end: Offset.zero,
    ).animate(curved);
    controller.forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final opacity = _opacity;
    final offset = _offset;
    if (opacity == null || offset == null) return widget.child;
    return FadeTransition(
      opacity: opacity,
      child: SlideTransition(position: offset, child: widget.child),
    );
  }
}
