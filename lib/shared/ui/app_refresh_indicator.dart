import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/vibration_manager.dart';

/// Pull-to-refresh with the staged animation of the Xiaomi app store.
///
/// Material's [RefreshIndicator] never moves the list on platforms that clamp
/// their scroll extent: only a spinner travels. Here the drag is written into
/// the scroll position below its top edge, so the list itself follows the
/// finger and the indicator is drawn into the gap it leaves behind.
///
/// The pull is only ever driven by a real drag: a momentum fling that reaches
/// the top can neither arm the refresh nor leave the header parked, because
/// [_AppRefreshIndicatorState._dragging] has to be true for a pull to count.
final class AppRefreshIndicator extends StatefulWidget {
  const AppRefreshIndicator({
    super.key,
    required this.onRefresh,
    required this.child,
    this.triggerDistance = 88,
  });

  /// Runs once the list is released past [triggerDistance].
  final RefreshCallback onRefresh;

  final Widget child;

  /// Pull distance that arms the refresh on release. Because the drag is
  /// damped, reaching it takes roughly 1.3 times as much finger travel.
  final double triggerDistance;

  @override
  State<AppRefreshIndicator> createState() => _AppRefreshIndicatorState();
}

final class _AppRefreshIndicatorState extends State<AppRefreshIndicator>
    with SingleTickerProviderStateMixin {
  /// The pull approaches this multiple of the threshold without ever reaching
  /// it, so there is no wall for the finger to hit.
  static const _limitFactor = 2.4;

  /// Where the list rests while the refresh runs, relative to the threshold.
  static const _holdFactor = 0.88;

  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late _PullScrollPhysics _physics = _createPhysics();
  final _pull = ValueNotifier<double>(0);
  late final Listenable _repaint = Listenable.merge([_pull, _spin]);

  ScrollPosition? _position;
  Timer? _settleDeadline;
  bool _dragging = false;
  bool _refreshing = false;
  bool _holding = false;
  bool _armed = false;

  double get _trigger => widget.triggerDistance;
  double get _holdDistance => _trigger * _holdFactor;

  _PullScrollPhysics _createPhysics() => _PullScrollPhysics(
    limit: _trigger * _limitFactor,
    holdDistance: () => _holding ? _holdDistance : null,
  );

  @override
  void didUpdateWidget(AppRefreshIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.triggerDistance != widget.triggerDistance) {
      _physics = _createPhysics();
    }
  }

  @override
  void dispose() {
    _settleDeadline?.cancel();
    _pull
      ..removeListener(_settleIfDone)
      ..dispose();
    _spin.dispose();
    super.dispose();
  }

  static double _pullOf(ScrollMetrics metrics) =>
      math.max(0.0, metrics.minScrollExtent - metrics.pixels);

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      // Only a finger on the glass may start a pull; the flag is cleared by the
      // drag end so a fling that runs into the top is never mistaken for one.
      _dragging = true;
      _position = _scrollPositionOf(notification);
    } else if (notification is ScrollEndNotification) {
      _dragging = false;
    }
    if (_dragging || _refreshing) {
      _setPull(_pullOf(notification.metrics));
    } else if (_pull.value != 0) {
      // Momentum bounced off the top: drop the pull without arming anything.
      _setPull(0);
      _armed = false;
    }
    return false;
  }

  ScrollPosition? _scrollPositionOf(ScrollNotification notification) =>
      (notification.context?.findAncestorStateOfType<ScrollableState>())
          ?.position;

  void _setPull(double value) {
    if ((_pull.value - value).abs() < 0.25) return;
    _pull.value = value;
    if (!_dragging || _refreshing) return;
    // Light detent when the ring becomes ready, with hysteresis so a finger
    // hovering at the threshold cannot buzz repeatedly.
    final armed = value >= (_armed ? _trigger * 0.92 : _trigger);
    if (armed == _armed) return;
    _armed = armed;
    // 阈值处的轻顿感沿用原来的 lightImpact，收敛为统一的轻点语义。
    if (armed) unawaited(VibrationManager.instance.performClick());
  }

  void _onPointerEnd(PointerEvent event) {
    if (!_dragging || _refreshing) return;
    _dragging = false;
    if (_pull.value < _trigger) {
      _armed = false;
      return;
    }
    setState(() {
      _refreshing = true;
      _holding = true;
    });
    _spin.repeat();
    // The drag end runs after this event and would spring back to the top;
    // retarget that spring once the gesture has been handed over.
    scheduleMicrotask(_retarget);
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) _release();
    }
  }

  void _release() {
    setState(() => _holding = false);
    _pull.addListener(_settleIfDone);
    // The retraction is what normally reports the pull back to zero, but that
    // only happens while the position is actually ticking. If the route is
    // covered or another tab is showing, the spring stalls at the held gap and
    // the settled state would never arrive, leaving the header spinning on
    // return. Give it a deadline as well.
    _settleDeadline?.cancel();
    _settleDeadline = Timer(
      const Duration(milliseconds: 600),
      _settleRefresh,
    );
    _retarget();
  }

  void _settleIfDone() {
    if (_pull.value > 0.75) return;
    _settleRefresh();
  }

  void _settleRefresh() {
    _settleDeadline?.cancel();
    _settleDeadline = null;
    _pull.removeListener(_settleIfDone);
    if (!mounted || !_refreshing) return;
    _spin
      ..stop()
      ..value = 0;
    setState(() => _refreshing = false);
  }

  /// Re-runs the ballistic activity so the physics can aim at its new target.
  void _retarget() {
    final position = _position;
    if (!mounted || position == null || !position.hasPixels) return;
    if (position case final ScrollActivityDelegate delegate) {
      delegate.goBallistic(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    return Listener(
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: ScrollConfiguration(
              behavior: _PullScrollBehavior(
                ScrollConfiguration.of(context),
                _physics,
              ),
              child: widget.child,
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRect(
                child: CustomPaint(
                  painter: _RefreshRingPainter(
                    repaint: _repaint,
                    pull: _pull,
                    spin: _spin,
                    triggerDistance: _trigger,
                    refreshing: _refreshing,
                    trackColor: colors.outline,
                    accentColor: colors.primary,
                    labelStyle: TextStyle(
                      fontSize: scaler.scale(11),
                      height: 1.1,
                      fontWeight: FontWeight.w500,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Keeps every ambient scrolling decision but lets the refreshed list move below
/// its top edge.
final class _PullScrollBehavior extends ScrollBehavior {
  const _PullScrollBehavior(this._ambient, this._physics);

  final ScrollBehavior _ambient;
  final ScrollPhysics _physics;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      _physics.applyTo(_ambient.getScrollPhysics(context));

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => _ambient.buildOverscrollIndicator(context, child, details);

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => _ambient.buildScrollbar(context, child, details);

  @override
  Set<PointerDeviceKind> get dragDevices => _ambient.dragDevices;

  @override
  MultitouchDragStrategy getMultitouchDragStrategy(BuildContext context) =>
      _ambient.getMultitouchDragStrategy(context);

  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers =>
      _ambient.pointerAxisModifiers;

  @override
  TargetPlatform getPlatform(BuildContext context) =>
      _ambient.getPlatform(context);
}

/// Physics for the pull: allows the position to travel below the top edge,
/// damps that travel with an asymptotic curve, and parks the list at
/// [holdDistance] while a refresh runs.
final class _PullScrollPhysics extends ClampingScrollPhysics {
  const _PullScrollPhysics({
    required this.limit,
    required this.holdDistance,
    super.parent,
  });

  /// The pull approaches this distance and never crosses it, however hard the
  /// finger pulls.
  final double limit;

  /// Resting pull while refreshing, or null when the list may spring back.
  final double? Function() holdDistance;

  @override
  _PullScrollPhysics applyTo(ScrollPhysics? ancestor) => _PullScrollPhysics(
    limit: limit,
    holdDistance: holdDistance,
    parent: buildParent(ancestor),
  );

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    // Everything below the top edge is admissible; the shape of the travel is
    // decided per delta in [applyPhysicsToUserOffset]. Rejecting values here
    // would emit an overscroll notification and light up the platform's glow or
    // stretch effect on top of our own header.
    if (position.pixels <= position.minScrollExtent &&
        value < position.minScrollExtent) {
      return 0.0;
    }
    return super.applyBoundaryConditions(position, value);
  }

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (offset <= 0.0 || position.pixels > position.minScrollExtent) {
      // Not a pull: ordinary scrolling keeps its exact finger tracking.
      return offset;
    }
    return _dampedTravel(position.minScrollExtent - position.pixels, offset);
  }

  /// Advances the finger's raw travel and maps it back through
  /// `pull = limit * (1 - exp(-raw / limit))`.
  ///
  /// The derivative of that curve is `1 - pull / limit`: exactly one to one at
  /// the start, and shrinking towards zero as the pull nears the limit. So the
  /// resistance grows from the very first pixel instead of staying flat and
  /// then cutting out, and the limit is approached asymptotically — there is no
  /// value at which the list suddenly refuses to move.
  double _dampedTravel(double pull, double raw) {
    // Guard the logarithm: at the limit the reconstruction would run to
    // infinity, and any finger travel there buys nothing anyway.
    final fraction = (pull / limit).clamp(0.0, 0.995);
    final rawSoFar = -limit * math.log(1 - fraction);
    return limit * (1 - math.exp(-(rawSoFar + raw) / limit)) - pull;
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final hold = holdDistance();
    if (hold != null && position.pixels < position.minScrollExtent) {
      // Spring to the held gap instead of the top: elastic, and it keeps the
      // header visible until the refresh finishes.
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        position.minScrollExtent - hold,
        velocity,
        tolerance: toleranceFor(position),
      );
    }
    return super.createBallisticSimulation(position, velocity);
  }
}

/// Stage 1 stays silent until this share of the threshold.
const double _ringStart = 0.3;

/// Stage 3 fades the label in from this share of the threshold.
const double _labelStart = 0.68;

/// Space kept above the capsule, between it and the label, and below it.
const double _gaugeTopPad = 8.0;
const double _gaugeLabelGap = 8.0;
const double _gaugeLabelHeight = 14.0;
const double _gaugeBottomPad = 4.0;

/// Capsule gauge: a hairline outline that barely thickens as it appears.
const double _gaugeMinWidth = 8.0;
const double _gaugeMaxWidth = 10.0;

/// Geometry of the pull gauge for a given pull distance.
///
/// The outline is a fixed-width capsule pulled along its axis: what grows with
/// the drag is its length, never its thickness. The room it may occupy is
/// whatever the pull exposes minus the label block, so the label always has a
/// seat no matter how far the finger has travelled.
({double width, double height, double top, double labelTop}) capsuleGauge({
  required double pull,
  required double trigger,
}) {
  final progress = (pull / trigger).clamp(0.0, 1.0);
  final grow = Curves.easeOutCubic.transform(
    ((progress - _ringStart) / (1 - _ringStart)).clamp(0.0, 1.0),
  );
  final width = _gaugeMinWidth + (_gaugeMaxWidth - _gaugeMinWidth) * grow;
  final stretched = math.max(0.0, pull - trigger * _ringStart);
  final usable = math.max(
    width,
    pull - _gaugeTopPad - _gaugeLabelGap - _gaugeLabelHeight - _gaugeBottomPad,
  );
  final height = math.min(
    math.min(width + 6 * grow + stretched * 0.62, usable),
    trigger * 1.25,
  );
  final cluster =
      _gaugeTopPad +
      height +
      _gaugeLabelGap +
      _gaugeLabelHeight +
      _gaugeBottomPad;
  final top = math.max(0.0, (pull - cluster) / 2) + _gaugeTopPad;
  return (
    width: width,
    height: height,
    top: top,
    labelTop: top + height + _gaugeLabelGap,
  );
}

/// Paints the staged Xiaomi style header: nothing, then a small circle, then
/// that circle drawn out into a vertical capsule, then the label beneath it,
/// then a highlight travelling around the capsule while the refresh runs.
///
/// The capsule never widens: it only stretches along its axis, which is what
/// makes the pull read as a length rather than as a swelling blob.
final class _RefreshRingPainter extends CustomPainter {
  _RefreshRingPainter({
    required Listenable repaint,
    required this.pull,
    required this.spin,
    required this.triggerDistance,
    required this.refreshing,
    required this.trackColor,
    required this.accentColor,
    required this.labelStyle,
  }) : super(repaint: repaint);

  final ValueListenable<double> pull;
  final Animation<double> spin;
  final double triggerDistance;
  final bool refreshing;
  final Color trackColor;
  final Color accentColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final value = pull.value;
    if (value <= 0.5) return;
    final progress = (value / triggerDistance).clamp(0.0, 1.0);
    if (progress < _ringStart) return;

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, value));

    final reveal = ((progress - _ringStart) / 0.4).clamp(0.0, 1.0);
    final gauge = capsuleGauge(pull: value, trigger: triggerDistance);
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, gauge.top + gauge.height / 2),
      width: gauge.width,
      height: gauge.height,
    );
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(gauge.width / 2),
    );

    final armed = progress >= 1;
    final stroke = 1.2 + (armed ? 0.3 : 0.0);
    final idle = trackColor.withValues(alpha: (armed ? 0.9 : 0.62) * reveal);
    final rrectPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;

    if (refreshing) {
      // Our own loading state: a bright segment sliding along the capsule's
      // perimeter, never a CircularProgressIndicator.
      canvas.drawRRect(
        rrect,
        rrectPaint..color = accentColor.withValues(alpha: 0.22 * reveal),
      );
      final metric = (Path()..addRRect(rrect)).computeMetrics().first;
      final total = metric.length;
      final span = total * 0.3;
      final start = (spin.value * total) % total;
      final head = math.min(start + span, total);
      final segment = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = accentColor;
      canvas.drawPath(metric.extractPath(start, head), segment);
      if (start + span > total) {
        // Wrap around the closed outline so the segment leaves no gap.
        canvas.drawPath(metric.extractPath(0, start + span - total), segment);
      }
    } else {
      canvas.drawRRect(rrect, rrectPaint..color = idle);
    }

    final labelOpacity = refreshing
        ? reveal
        : ((progress - _labelStart) / 0.06).clamp(0.0, 1.0);
    if (labelOpacity > 0.01) {
      final label = refreshing
          ? '正在刷新'
          : armed
          ? '松开刷新'
          : '下拉刷新';
      final text = TextPainter(
        text: TextSpan(
          text: label,
          style: labelStyle.copyWith(
            color: labelStyle.color?.withValues(alpha: labelOpacity),
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout();
      text.paint(
        canvas,
        Offset((size.width - text.width) / 2, gauge.labelTop),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RefreshRingPainter oldDelegate) =>
      oldDelegate.refreshing != refreshing ||
      oldDelegate.triggerDistance != triggerDistance ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.labelStyle != labelStyle;
}
