import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/app_motion.dart';
import '../../../core/presentation/motion_preferences.dart';

/// Keeps the entrance registry for one feed page.
///
/// A card is built and disposed constantly while scrolling, so the record of
/// which cards already faded in lives here rather than in the card itself.
/// The widget adds no layer of its own: it exists only to own that registry.
final class FeedCardMotion extends StatefulWidget {
  const FeedCardMotion({super.key, required this.child});

  final Widget child;

  @override
  State<FeedCardMotion> createState() => _FeedCardMotionState();
}

final class _FeedCardMotionState extends State<FeedCardMotion> {
  /// Bounded so a long browsing session cannot grow it without limit.
  final Set<Object> _seen = <Object>{};

  bool claimEntrance(Object id) {
    if (_seen.length >= 480) _seen.clear();
    return _seen.add(id);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Fades and lifts a card the first time it appears in a feed session.
///
/// The entrance is claimed from the page registry, so it plays once per item:
/// scrolling away and back, switching channels or returning to the page does
/// not replay it, while genuinely new items from a refresh or the next page
/// still do.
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
    final motion = context.findAncestorStateOfType<_FeedCardMotionState>();
    if (motion == null || shouldReduceMotion(context)) return;
    if (!motion.claimEntrance(widget.id)) return;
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
