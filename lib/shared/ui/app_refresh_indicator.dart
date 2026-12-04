import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/vibration_manager.dart';

/// 让下拉刷新能被感知到失败。
///
/// 各页面的控制器为了其它调用方（首屏加载、按钮重试、快捷键）不会向外抛异常，
/// 而是把失败记录在状态里。下拉这条路径需要一次显式失败，头部才能换成“刷新
/// 失败”，所以刷新结束后探一次状态，非空就抛给 [AppRefreshIndicator]。
Future<void> refreshOrThrow(
  Future<void> Function() refresh,
  Object? Function() failure,
) async {
  await refresh();
  final error = failure();
  if (error != null) throw error;
}

/// 小米应用商店风格的分阶段下拉刷新。
///
/// 与 Material [RefreshIndicator] 的差别：
/// - 下拉时列表本身跟随手指移动（Material 在钳制滚动的平台上只移动转圈）；
/// - 指示器画在列表让出的空隙里，而不是浮在列表上方。
///
/// 刷新只由真实拖动触发：惯性甩到顶部既不能触发刷新，也不会让头部停留。
final class AppRefreshIndicator extends StatefulWidget {
  const AppRefreshIndicator({
    super.key,
    required this.onRefresh,
    required this.child,
    this.triggerDistance = 88,
  });

  /// 列表在超过 [triggerDistance] 后释放时执行一次。
  final RefreshCallback onRefresh;

  final Widget child;

  /// 释放时触发刷新所需的下拉距离。由于拖动经过阻尼，手指实际需移动约 1.3 倍。
  final double triggerDistance;

  @override
  State<AppRefreshIndicator> createState() => _AppRefreshIndicatorState();
}

final class _AppRefreshIndicatorState extends State<AppRefreshIndicator>
    with TickerProviderStateMixin {
  /// 下拉无限逼近阈值的这个倍数但永不达到，因此手指不会撞到“墙”。
  static const _limitFactor = 2.4;

  /// 刷新态的最短展示时长。缓存命中时 onRefresh 可能几十毫秒就返回，不兜底的
  /// 话收口动画刚起步就被打断，等于白做。
  static const _minRefreshDisplay = Duration(milliseconds: 520);

  /// 失败态的最短停留时长，从失败那一刻起算，保证“刷新失败”被看见。
  static const _failedDisplay = Duration(milliseconds: 900);

  /// 刷新态沿圆周跑动的彩虹灯带转速。比纯旋转的进度环稍慢，多色才不会糊成一片。
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  /// 松手后把屏上的胶囊收成圆。曲线必须是单调不回弹的：过冲会让高度短暂
  /// 小于宽度的 18，看起来就是一瞬间的横向椭圆。
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );

  /// 刷新结束后新内容的淡入。初始为 1，避免首帧内容透明。
  late final AnimationController _swap = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );
  late _PullScrollPhysics _physics = _createPhysics();
  final _pull = ValueNotifier<double>(0);
  late final Listenable _repaint = Listenable.merge([_pull, _spin, _settle]);

  // ── 状态标志 ──
  // _dragging   手指正拖着列表且已越过顶部（只有它为 true 时下拉才计数）
  // _armed      下拉量已达阈值，松手即刷新（带迟滞，防阈值附近反复振动）
  // _refreshing onRefresh 执行中
  // _holding    刷新期间把列表停在 _refreshGap 处，不回弹到顶部
  ScrollPosition? _position;
  Timer? _settleDeadline;
  bool _dragging = false;
  bool _refreshing = false;
  bool _failed = false;
  bool _holding = false;
  bool _armed = false;

  /// 松手那一刻的下拉量。刷新态用它把屏上的胶囊几何接到圆上，避免跳变。
  double _releasePull = 0;

  /// 刷新开始时刻，用于兜住 [_minRefreshDisplay]。
  DateTime? _refreshStartedAt;

  double get _trigger => widget.triggerDistance;

  _PullScrollPhysics _createPhysics() => _PullScrollPhysics(
    limit: _trigger * _limitFactor,
    holdDistance: () => _holding ? _refreshGap : null,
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
    _settle.dispose();
    _swap.dispose();
    super.dispose();
  }

  /// 当前越过顶边的距离（正数表示已下拉，未越过顶部为 0）。
  static double _pullOf(ScrollMetrics metrics) =>
      math.max(0.0, metrics.minScrollExtent - metrics.pixels);

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      // 只有手指开始拖动才算下拉。ScrollEndNotification 会清掉 _dragging，
      // 所以惯性甩到顶部永远不会被误判为下拉。
      _dragging = true;
      _position = _scrollPositionOf(notification);
    } else if (notification is ScrollEndNotification) {
      _dragging = false;
    }
    if (_dragging || _refreshing) {
      _setPull(_pullOf(notification.metrics));
    } else if (_pull.value != 0) {
      // 惯性在顶部被弹回：直接归零，不触发任何状态。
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
    // 越过阈值时给一次轻顿感。用 0.92 的回落阈值做迟滞，避免手指在阈值附近
    // 悬停时反复振动。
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
    // 松手瞬间的胶囊几何，刷新态从这里开始收口。
    _releasePull = _pull.value;
    _refreshStartedAt = DateTime.now();
    _settle
      ..value = 0
      ..forward();
    _spin.repeat();
    // PointerUp 之后 Flutter 还会跑一次 drag end，把位置弹回顶部。
    // 用 microtask 在那之后再重定向弹簧，让列表停在 hold 位置。
    scheduleMicrotask(_retarget);
    unawaited(_run());
  }

  Future<void> _run() async {
    final startedAt = _refreshStartedAt;
    try {
      await widget.onRefresh();
    } catch (_) {
      // 网络/接口失败不再静默收起：环变红、标签改成“刷新失败”，停一会儿
      // 再缩回去。内容区由各页面自己保留旧数据，这里不碰。
      if (!mounted) return;
      setState(() => _failed = true);
      _spin.stop();
      await Future<void>.delayed(_failedDisplay);
      if (mounted) _release();
      return;
    }
    if (!mounted) return;
    // 数据先到也等动画跑完，否则快速刷新时用户只看到一次闪动。
    final elapsed = startedAt == null
        ? _minRefreshDisplay
        : DateTime.now().difference(startedAt);
    final remaining = _minRefreshDisplay - elapsed;
    if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    if (mounted) _release();
  }

  void _release() {
    setState(() => _holding = false);
    // 内容已经换成新数据：淡入 + 轻微上浮，替代内容区自己的骨架屏。
    _swap.forward(from: 0);
    _pull.addListener(_settleIfDone);
    // 正常靠回缩把下拉量归零来触发 _settleIfDone。但列表若被遮挡或在别的
    // tab 上，弹簧会卡在保持的间隙处，稳定状态永远不会来，返回时头部仍在转。
    // 加一个兜底定时器，保证刷新总能结束。
    _settleDeadline?.cancel();
    _settleDeadline = Timer(const Duration(milliseconds: 600), _settleRefresh);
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
    setState(() {
      _refreshing = false;
      _failed = false;
    });
    _spin
      ..stop()
      ..value = 0;
    _settle.value = 0;
  }

  /// 重跑弹道活动，让物理模拟按新目标重新计算（hold 距离变了）。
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
              // 只做绘制变换，不重建列表，滚动位置和列表状态都不受影响。
              child: AnimatedBuilder(
                animation: _swap,
                child: widget.child,
                builder: (context, child) {
                  final settled = Curves.easeOutCubic.transform(_swap.value);
                  return Opacity(
                    opacity: settled,
                    child: Transform.translate(
                      offset: Offset(0, 6 * (1 - settled)),
                      child: child,
                    ),
                  );
                },
              ),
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
                    settle: _settle,
                    releasePull: _releasePull,
                    triggerDistance: _trigger,
                    refreshing: _refreshing,
                    failed: _failed,
                    trackColor: colors.outline,
                    errorColor: colors.error,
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

/// 透传环境 ScrollBehavior 的一切决策，只把物理换成 [_PullScrollPhysics]，
/// 从而允许列表移动到顶边以下。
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

/// 下拉所用的物理：允许位置移动到顶边以下，用渐近曲线做阻尼，并在刷新期间
/// 把列表停在 [holdDistance]。
final class _PullScrollPhysics extends ClampingScrollPhysics {
  const _PullScrollPhysics({
    required this.limit,
    required this.holdDistance,
    super.parent,
  });

  /// 下拉无限逼近这个距离而永不越过，无论手指多用力。
  final double limit;

  /// 刷新时的静止下拉量；返回 null 表示列表可以弹回顶部。
  final double? Function() holdDistance;

  @override
  _PullScrollPhysics applyTo(ScrollPhysics? ancestor) => _PullScrollPhysics(
    limit: limit,
    holdDistance: holdDistance,
    parent: buildParent(ancestor),
  );

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    // 顶边以下一律放行；每个增量的变形由 [applyPhysicsToUserOffset] 处理。
    // 在这里拒绝数值会发出 overscroll 通知，覆盖我们自己的头部并点亮平台
    // 的辉光/拉伸效果。
    if (position.pixels <= position.minScrollExtent &&
        value < position.minScrollExtent) {
      return 0.0;
    }
    return super.applyBoundaryConditions(position, value);
  }

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (offset <= 0.0 || position.pixels > position.minScrollExtent) {
      // 不是下拉：普通滚动保持精确的手指跟随。
      return offset;
    }
    return _dampedTravel(position.minScrollExtent - position.pixels, offset);
  }

  /// 把手指原始位移映射为下拉量：`pull = limit * (1 - exp(-raw / limit))`。
  ///
  /// 该曲线的导数为 `1 - pull / limit`：起点处恰好 1:1，越接近极限越小，
  /// 所以阻力从第一像素起就增长，而不是先平再突然消失。极限是渐近逼近的，
  /// 不存在某个值让列表突然拒绝移动。
  double _dampedTravel(double pull, double raw) {
    // 保护对数：在极限处反推会趋于无穷，而且那里手指移动已无意义。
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
      // 刷新中：弹到 hold 间隙而非顶部，保持头部可见。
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

/// 达到阈值的这个比例之前不绘制任何内容。
const double _ringStart = 0.3;

/// 从阈值的这个比例开始淡入标签；淡入跨度要够宽，否则文字会像突然点亮。
const double _labelStart = 0.68;
const double _labelFadeSpan = 0.12;

/// 胶囊上方、胶囊与标签之间、以及胶囊下方的留白。
const double _gaugeTopPad = 8.0;
const double _gaugeLabelGap = 8.0;
const double _gaugeLabelHeight = 14.0;
const double _gaugeBottomPad = 4.0;

/// 起手的圆直径：下拉刚越过 [_ringStart] 时的大小。
const double _restDiameter = 8.0;

/// 拉伸到底时的直径，同时也是刷新态那个圆的直径。
const double _pullDiameter = 18.0;

/// 描边相对原设计的加粗倍数，以及未达阈值时的基准值。
const double _strokeScale = 1.8;
const double _strokeIdle = 1.2;
const double _strokeArmed = 1.5;

/// 刷新态列表停留的间隙：正好一个圆加一行标签，胶囊就是往回收成这个高度。
const double _refreshGap =
    _gaugeTopPad + _pullDiameter + _gaugeLabelGap + _gaugeLabelHeight + _gaugeBottomPad;

/// 刷新态沿圆周追跑的灯带配色。固定色值而非主题色：多色跑马灯需要一个可
/// 辨识的色相序列，取主题色只会退化成单色渐变，浅深主题下这组中间调都清晰。
const List<Color> _marqueePalette = [
  Color(0xFF5B8CFF),
  Color(0xFF9E6BFF),
  Color(0xFFFF6FB5),
  Color(0xFFFFB13B),
  Color(0xFF3FD9B4),
];

/// 越过阈值时的加重程度（0→1）。颜色深浅和描边粗细都跟着它连续变化，
/// 这样跨过阈值的那一帧不会整体突变——变化的只有标签文字和那一下轻振动。
double _emphasis(double progress) => Curves.easeInOut.transform(
  ((progress - _ringStart) / (1 - _ringStart)).clamp(0.0, 1.0),
);

double _strokeWidth(double emphasis) =>
    _lerp(_strokeIdle, _strokeArmed, emphasis) * _strokeScale;

double _lerp(double from, double to, double t) => from + (to - from) * t;

/// 给定下拉距离，计算胶囊仪表与标签的几何布局。
///
/// 胶囊定宽、沿轴拉伸：随拖动增长的是长度而不是粗细。可用高度 = 下拉露出
/// 的高度减去标签块，保证标签总有位置可放。
({double width, double height, double top, double labelTop}) capsuleGauge({
  required double pull,
  required double trigger,
}) {
  final progress = (pull / trigger).clamp(0.0, 1.0);
  final grow = Curves.easeOutCubic.transform(
    ((progress - _ringStart) / (1 - _ringStart)).clamp(0.0, 1.0),
  );
  final width = _restDiameter + (_pullDiameter - _restDiameter) * grow;
  final stretched = math.max(0.0, pull - trigger * _ringStart);
  // 顶部固定：胶囊像挂在钩子上的弹簧，只向下伸长，不再随下拉量整体下移。
  // 可用高度仍要扣掉标签块，保证标签始终落在露出的空隙里。
  final usable = math.max(
    width,
    pull - _gaugeTopPad - _gaugeLabelGap - _gaugeLabelHeight - _gaugeBottomPad,
  );
  final height = math.min(
    math.min(width + 6 * grow + stretched * 0.62, usable),
    trigger * 1.25,
  );
  return (
  width: width,
  height: height,
  top: _gaugeTopPad,
  labelTop: _gaugeTopPad + height + _gaugeLabelGap,
  );
}

/// 分阶段绘制头部：
///   1. 下拉 < 30% 阈值：不画；
///   2. 30%–68%：小圆沿轴拉长成竖直胶囊，宽度 8 → 18；
///   3. ≥ 68%：标签淡入（“下拉刷新” / “松开刷新”）；
///   4. refreshing：胶囊弹回 18 直径的圆，彩虹灯带沿圆周追跑。
///
/// 胶囊从不加宽，只沿轴向拉伸——让下拉读起来像“长度”而不是“膨胀的团块”。
final class _RefreshRingPainter extends CustomPainter {
  _RefreshRingPainter({
    required Listenable repaint,
    required this.pull,
    required this.spin,
    required this.settle,
    required this.releasePull,
    required this.triggerDistance,
    required this.refreshing,
    required this.failed,
    required this.trackColor,
    required this.errorColor,
    required this.labelStyle,
  }) : super(repaint: repaint);

  final ValueListenable<double> pull;
  final Animation<double> spin;
  final Animation<double> settle;
  final double releasePull;
  final double triggerDistance;
  final bool refreshing;
  final bool failed;
  final Color trackColor;
  final Color errorColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final value = pull.value;
    if (value <= 0.5) return;
    final progress = (value / triggerDistance).clamp(0.0, 1.0);
    // 刷新态靠收缩淡出收尾，不能按拖动阶段的比例提前断掉，否则圆会突然消失。
    if (!refreshing && progress < _ringStart) return;

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, value));

    final armed = progress >= 1;
    final double width;
    final double height;
    final double opacity;
    final double emphasis;
    if (refreshing) {
      // 刷新态用松手那一刻的加重程度，不随间隙收缩而变浅。
      emphasis = _emphasis((releasePull / triggerDistance).clamp(0.0, 1.0));
      // 从松手那一刻屏上的胶囊，收口成圆。用单调曲线收到底，不允许过冲：
      // 弹簧感由列表自身的 ScrollSpringSimulation 提供，形状只负责缩到圆。
      final from = capsuleGauge(pull: releasePull, trigger: triggerDistance);
      final blend = Curves.easeOutCubic.transform(settle.value.clamp(0.0, 1.0));
      width = _lerp(from.width, _pullDiameter, blend);
      height = _lerp(from.height, _pullDiameter, blend);
      opacity = (value / _refreshGap).clamp(0.0, 1.0);
    } else {
      final gauge = capsuleGauge(pull: value, trigger: triggerDistance);
      width = gauge.width;
      height = gauge.height;
      opacity = ((progress - _ringStart) / 0.4).clamp(0.0, 1.0);
      emphasis = _emphasis(progress);
    }
    final stroke = _strokeWidth(emphasis);
    // 顶部固定：无论胶囊、圆还是收缩过程，都挂在同一个位置伸缩。
    const top = _gaugeTopPad;

    final center = Offset(size.width / 2, top + height / 2);
    final rrect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center, width: width, height: height),
      Radius.circular(width / 2),
    );

    if (refreshing && failed) {
      // 失败就地表达：环变红、灯带停下，不再让用户以为还在转。
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = errorColor.withValues(alpha: 0.18 * opacity),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = errorColor.withValues(alpha: opacity),
      );
    } else if (refreshing) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = trackColor.withValues(alpha: 0.16 * opacity),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..shader = _marqueeShader(
            Rect.fromCircle(center: center, radius: width / 2),
            spin.value,
            opacity,
          ),
      );
    } else {
      // 拖动阶段只画一圈静止的轨道，深浅随下拉进度连续加深，不做阈值跳变。
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = trackColor.withValues(
            alpha: _lerp(0.62, 0.9, emphasis) * opacity,
          ),
      );
    }

    final labelOpacity = refreshing
        ? opacity
        : ((progress - _labelStart) / _labelFadeSpan).clamp(0.0, 1.0);
    final labelTop = top + height + _gaugeLabelGap;
    if (labelOpacity > 0.01) {
      final label = refreshing
          ? (failed ? '刷新失败' : '正在刷新')
          : armed
          ? '松开刷新'
          : '下拉刷新';
      final labelColor = refreshing && failed
          ? errorColor.withValues(alpha: labelOpacity)
          : labelStyle.color?.withValues(alpha: labelOpacity);
      final text = TextPainter(
        text: TextSpan(
          text: label,
          style: labelStyle.copyWith(color: labelColor),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout();
      text.paint(canvas, Offset((size.width - text.width) / 2, labelTop));
    }
    canvas.restore();
  }

  /// 旋转的五色灯带：头尾各留一段透明缺口，转起来才有“追跑”的方向感。
  Shader _marqueeShader(Rect rect, double turns, double opacity) {
    Color stop(int index, double alpha) =>
        _marqueePalette[index].withValues(alpha: alpha * opacity);
    return SweepGradient(
      colors: [
        stop(4, 0),
        stop(0, 1),
        stop(1, 1),
        stop(2, 1),
        stop(3, 1),
        stop(4, 1),
        stop(4, 0),
      ],
      stops: const [0.0, 0.08, 0.24, 0.40, 0.54, 0.66, 0.80],
      transform: GradientRotation(turns * 2 * math.pi),
    ).createShader(rect);
  }

  @override
  bool shouldRepaint(_RefreshRingPainter oldDelegate) =>
      oldDelegate.refreshing != refreshing ||
          oldDelegate.failed != failed ||
          oldDelegate.triggerDistance != triggerDistance ||
          oldDelegate.releasePull != releasePull ||
          oldDelegate.labelStyle != labelStyle;
}
