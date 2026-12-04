import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/presentation/input_scope.dart';
import '../../core/presentation/motion_preferences.dart';
import '../../core/presentation/workspace_activity.dart';
import 'featured_navigation_scope.dart';

/// 底部导航的滚动联动容器：负责“滚动隐藏 / 上滑显示”的判定、显隐动画，以及隐藏
/// 状态下的交互隔离。
///
/// 容器只改变导航自身的位置与可见性，不参与导航内部的玻璃绘制；`navigationHeight`
/// 是工作区为导航预留的高度，滚动过程中保持恒定，只在显隐切换时变化一次。
class BottomNavigationScrollRegion extends StatefulWidget {
  const BottomNavigationScrollRegion({
    super.key,
    required this.destination,
    required this.navigation,
    required this.navigationHeight,
    required this.keyboardOpen,
    required this.frameBuilder,
    required this.child,
    this.manualToggle = false,
    this.featuredSidebarNavigation,
  });

  final Object destination;
  final Widget? navigation;
  final double navigationHeight;
  final bool keyboardOpen;
  final Widget Function(
    BuildContext context,
    Widget body,
    bool featuredBottomNavigationCollapsed,
  )
  frameBuilder;
  final Widget child;
  final bool manualToggle;
  final FeaturedNavigation? featuredSidebarNavigation;

  @override
  State<BottomNavigationScrollRegion> createState() =>
      _BottomNavigationScrollRegionState();
}

class _BottomNavigationScrollRegionState
    extends State<BottomNavigationScrollRegion> {
  /// 触发一次显隐所需的最小累计滚动距离。手感阈值，来自桌面滚轮的粒度标定。
  static const _minimumTravel = 24.0;

  /// 两段滚轮事件之间超过这个间隔就视为新一轮滚动，累计量随之清零。
  static const _wheelPause = Duration(milliseconds: 180);

  bool _active = true;
  bool _visible = true;

  /// 已判定但尚未在帧末落地的目标可见性；同一帧内的多次滚动事件只保留最后一次。
  bool? _pendingVisibility;
  bool _updateScheduled = false;

  /// 每次重置递增。已排队的 post-frame 回调凭它判断自己是否已被重置淘汰。
  int _scheduleVersion = 0;

  double _dragTravel = 0;
  double _wheelTravel = 0;
  Duration? _lastWheelInput;

  bool get _usesFeaturedNavigation =>
      widget.navigation != null && widget.manualToggle;

  /// 只有“活跃页面 + 有导航 + 键盘未弹出 + 非手动模式”时才允许滚动改可见性。
  /// 失活页面仍在树上（可能处于 Offstage），其滚动通知不能影响自己的导航状态。
  bool get _reactsToScrolling =>
      _active &&
      widget.navigation != null &&
      !widget.keyboardOpen &&
      !widget.manualToggle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = WorkspaceActivity.isActive(context);
    if (!_active) _reset();
  }

  @override
  void didUpdateWidget(BottomNavigationScrollRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 三种情况必须回到初始态：
    // 1. destination 变化——换页后上一页的累计滚动量与隐藏状态都不再适用；
    // 2. navigation 为 null——导航被移除（如播放页隐藏底部导航），回收状态，
    //    这样它重新出现时不会沿用隐藏状态；
    // 3. 键盘开合——可用高度变化会让滚动位置跳变，累计量必须清零，否则关闭键盘后
    //    残留的 _dragTravel/_wheelTravel 会参与下一次显隐判定。
    //
    // manualToggle 只在 isFeatured 页面为 true，而 isFeatured 由 location 推导，
    // 因此它变化时 destination 必然也变化，已由第一条覆盖，不重复判断。
    if (widget.destination != oldWidget.destination ||
        widget.navigation == null ||
        widget.keyboardOpen != oldWidget.keyboardOpen) {
      _reset();
    }
  }

  /// 回到“导航可见 + 无待处理显隐 + 无累计滚动量”。
  ///
  /// 同时作废已排队的 post-frame 回调：旧回调不会因为 `_pendingVisibility` 被清空
  /// 就失效——它在帧末重新读取该字段，若这一帧内又有新的滚动把 pending 置位，旧回调
  /// 就会把刚重置的导航立即隐藏。版本号是唯一能区分“重置前排队的回调”和“重置后排队
  /// 的回调”的依据，只清 `_updateScheduled` 并不够。
  void _reset() {
    _visible = true;
    _pendingVisibility = null;
    _dragTravel = 0;
    _wheelTravel = 0;
    _lastWheelInput = null;
    _scheduleVersion++;
    _updateScheduled = false;
  }

  bool _onScroll(ScrollNotification notification) {
    if (!_reactsToScrolling || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) _dragTravel = 0;
    } else {
      final dy = switch (notification) {
        ScrollUpdateNotification(:final dragDetails) => dragDetails?.delta.dy,
        OverscrollNotification(:final dragDetails) => dragDetails?.delta.dy,
        _ => null,
      };
      if (dy != null && dy.isFinite && dy != 0) {
        // 指针向上拖（delta.dy < 0）等于内容向下翻，此时隐藏导航，所以取反累计。
        _dragTravel = _accumulate(_dragTravel, -dy);
      }
    }
    return false;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (!_reactsToScrolling ||
        event is! PointerScrollEvent ||
        (event.kind != PointerDeviceKind.mouse &&
            event.kind != PointerDeviceKind.trackpad) ||
        // 带修饰键的滚轮属于缩放/换轴等其它意图，不参与导航显隐。
        InputModifierScope.anyPressedOf(context, const [
          LogicalKeyboardKey.altLeft,
          LogicalKeyboardKey.altRight,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.controlRight,
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.metaRight,
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.shiftRight,
        ])) {
      return;
    }
    final delta = event.scrollDelta;
    // 横向为主的滚动（Shift 换轴、触控板横扫）不触发显隐。
    if (!delta.isFinite || delta.dy.abs() <= delta.dx.abs()) return;
    if (_lastWheelInput case final last?
        when event.timeStamp - last > _wheelPause) {
      _wheelTravel = 0;
    }
    _lastWheelInput = event.timeStamp;
    // 滚轮向下滚为正，与“内容向下翻”同一方向，因此不再取反。
    _wheelTravel = _accumulate(_wheelTravel, delta.dy);
  }

  /// 累计单向滚动距离；反向滚动会从新的方向重新起算，避免来回抖动触发切换。
  ///
  /// 越过阈值后返回 0，把累计量交给待处理的显隐目标；未越阈值时保留累计值，
  /// 让连续的小幅滚动可以叠加。
  double _accumulate(double previous, double delta) {
    final travel = previous.sign == delta.sign ? previous + delta : delta;
    if (travel.abs() < _minimumTravel) return travel;
    final visible = travel < 0;
    if ((_pendingVisibility ?? _visible) != visible) {
      _pendingVisibility = visible;
      _scheduleVisibility();
    }
    return 0;
  }

  /// 把显隐切换推迟到帧末：滚动通知在布局阶段派发，此时 setState 会打断当前帧；
  /// 而指针信号也可能在同一帧内连续到达，帧末统一应用能保证一帧只重建一次。
  void _scheduleVisibility() {
    if (_updateScheduled) return;
    _updateScheduled = true;
    final version = ++_scheduleVersion;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      // 已被 _reset 或更新的一次调度取代：既不应用旧的 pending，也不清除新调度
      // 占用的 _updateScheduled。
      if (version != _scheduleVersion) return;
      _updateScheduled = false;
      if (!mounted) return;
      final pending = _pendingVisibility;
      _pendingVisibility = null;
      if (pending != null && pending != _visible) {
        setState(() => _visible = pending);
      }
    });
    // addPostFrameCallback 本身不请求新帧，指针信号可能不在绘制流程内。
    binding.ensureVisualUpdate();
  }

  void _showFeaturedNavigation() => _setFeaturedNavigationVisible(true);
  void _hideFeaturedNavigation() => _setFeaturedNavigationVisible(false);

  void _setFeaturedNavigationVisible(bool visible) {
    if (_active && _usesFeaturedNavigation && _visible != visible) {
      setState(() => _visible = visible);
    }
  }

  @override
  Widget build(BuildContext context) {
    final navigation = widget.navigation;
    final showBar = navigation != null && _visible && !widget.keyboardOpen;
    final content = FeaturedNavigationScope(
      navigation: _usesFeaturedNavigation
          ? (
              placement: FeaturedNavigationPlacement.bottom,
              visible: _visible,
              onToggle: _visible
                  ? _hideFeaturedNavigation
                  : _showFeaturedNavigation,
            )
          : widget.featuredSidebarNavigation,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: Listener(onPointerSignal: _onPointerSignal, child: widget.child),
      ),
    );
    final body = Stack(
      fit: StackFit.expand,
      children: [
        // 显隐切换时一次性改变视口高度；动画过程中只有导航自身在移动。
        Padding(
          padding: EdgeInsets.only(
            bottom: showBar ? widget.navigationHeight : 0,
          ),
          child: content,
        ),
        if (navigation != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: widget.navigationHeight,
            // 滑出时裁掉溢出部分，避免导航在预留区之外留下可见残影。
            child: ClipRect(
              child: _animatedNavigation(context, navigation, visible: showBar),
            ),
          ),
      ],
    );
    return widget.frameBuilder(
      context,
      body,
      _usesFeaturedNavigation && !_visible,
    );
  }

  Widget _animatedNavigation(
    BuildContext context,
    Widget navigation, {
    required bool visible,
  }) {
    final animate =
        _active && !widget.keyboardOpen && !shouldReduceMotion(context);
    final target = visible ? 1.0 : 0.0;
    // begin 与 end 都取 target：首帧不需要补间，目标变化时
    // TweenAnimationBuilder 会把动画起点改成当前进度再走向新目标，因此快速连续
    // 显隐也不会跳变。不要把 Tween 缓存到 State 里——该组件会接管并改写传入的实例。
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: target, end: target),
      duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
      curve: Curves.easeOutCubic,
      child: TickerMode(
        // 隐藏期间停掉导航内部的动画（指示器弹簧、发光），但仍保持子树挂载，
        // 这样重新显示时不会重建播放器之外的交互状态。
        enabled: _active && visible,
        child: RepaintBoundary(child: navigation),
      ),
      builder: (context, value, child) {
        // 关闭动画（失活、键盘弹出、减少动态效果）时直接用目标值，避免残留中间帧。
        final progress = animate ? value : target;
        // 插值端点就是 0/1，动画完成时 value 精确等于 end，所以这里用精确比较是
        // 安全的；用 0.99/0.01 之类的区间反而会在动画尾段提前放开点击。
        final interactive = _active && visible && progress == 1;
        return Offstage(
          offstage: progress == 0,
          child: ExcludeFocus(
            excluding: !interactive,
            child: ExcludeSemantics(
              excluding: !interactive,
              child: IgnorePointer(
                ignoring: !interactive,
                child: FractionalTranslation(
                  translation: Offset(0, 1 - progress),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
