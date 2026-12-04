import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/presentation/input_scope.dart';
import '../../core/presentation/motion_preferences.dart';
import '../../core/presentation/workspace_activity.dart';
import 'featured_navigation_scope.dart';

/// 底部导航的滚动联动判定：只管「内容怎样滚动」，不参与导航的定位与绘制。
///
/// 导航本身由 `GlassScaffold.bottomBar` 槽位承载（见 [BottomNavigationSlot]），
/// 与官方 README 的 `GlassScaffold(bottomBar: GlassTabBar.bottom(...))` 结构一致。
/// 两个组件之间只有一条契约：[visibility]。本组件根据滚动方向改写它，槽位据此
/// 播放显隐动画；不通过 context 互相查找，避免页面层级变化时耦合失效。
class BottomNavigationScrollRegion extends StatefulWidget {
  const BottomNavigationScrollRegion({
    super.key,
    required this.destination,
    required this.hasNavigation,
    required this.keyboardOpen,
    required this.visibility,
    required this.frameBuilder,
    required this.child,
    this.manualToggle = false,
    this.featuredSidebarNavigation,
  });

  final Object destination;

  /// 当前页面是否应该有底部导航。播放、个人页等使用自有导航的页面为 false。
  final bool hasNavigation;
  final bool keyboardOpen;

  /// 由本组件写入、由 [BottomNavigationSlot] 读取的可见性。生命周期归调用方。
  final ValueNotifier<bool> visibility;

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
      widget.hasNavigation && widget.manualToggle;

  /// 只有“活跃页面 + 有导航 + 键盘未弹出 + 非手动模式”时才允许滚动改可见性。
  /// 失活页面仍在树上（可能处于 Offstage），其滚动通知不能影响自己的导航状态。
  bool get _reactsToScrolling =>
      _active &&
      widget.hasNavigation &&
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
    if (widget.visibility != oldWidget.visibility) {
      widget.visibility.value = _visible;
    }
    // 三种情况必须回到初始态：
    // 1. destination 变化——换页后上一页的累计滚动量与隐藏状态都不再适用；
    // 2. 导航被移除——回收状态，这样它重新出现时不会沿用隐藏状态；
    // 3. 键盘开合——可用高度变化会让滚动位置跳变，累计量必须清零，否则关闭键盘后
    //    残留的 _dragTravel/_wheelTravel 会参与下一次显隐判定。
    //
    // manualToggle 只在 isFeatured 页面为 true，而 isFeatured 由 location 推导，
    // 因此它变化时 destination 必然也变化，已由第一条覆盖，不重复判断。
    if (widget.destination != oldWidget.destination ||
        !widget.hasNavigation ||
        widget.keyboardOpen != oldWidget.keyboardOpen) {
      _reset();
    }
  }

  @override
  void dispose() {
    // 只取消自己排队的回调，不 dispose 调用方持有的 notifier。
    _scheduleVersion++;
    super.dispose();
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
    _publish();
  }

  /// 把状态写给槽位。值相同就不通知，避免外壳重建时产生空动画。
  ///
  /// `_reset()` 会在 `didChangeDependencies` / `didUpdateWidget` 里触发，两者都在
  /// 构建阶段；此时直接改 notifier 会让槽位的 `ValueListenableBuilder` 在构建中
  /// setState。构建阶段一律推迟到帧末，非构建阶段（滚动回调、手动显隐）立即生效。
  void _publish() {
    if (widget.visibility.value == _visible) return;
    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) {
        if (!mounted) return;
        if (widget.visibility.value != _visible) {
          widget.visibility.value = _visible;
        }
      });
      return;
    }
    widget.visibility.value = _visible;
  }

  bool _onScroll(ScrollNotification notification) {
    if (!_reactsToScrolling || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) _dragTravel = 0;
    } else {
      final dy = switch (notification) {
        ScrollUpdateNotification(:final scrollDelta) => scrollDelta,
        OverscrollNotification(:final overscroll) => overscroll,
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
    if (event is! PointerScrollEvent ||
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
        ]) ||
        !_reactsToScrolling) {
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
        _publish();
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
      _publish();
    }
  }

  @override
  Widget build(BuildContext context) {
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
    return widget.frameBuilder(
      context,
      content,
      _usesFeaturedNavigation && !_visible,
    );
  }
}

/// `GlassScaffold.bottomBar` 槽位的包装：显隐动画与隐藏态交互隔离。
///
/// 定位、SafeArea、玻璃层隔离与 z 序全部由 [GlassScaffold] 负责，这里只做两件事：
/// 1. 按 [visible] 把导航沿纵向滑出/滑入，隐藏时停掉内部 Ticker 并断开焦点、
///    语义与命中测试；
/// 2. 在底部补出浮动间隙——胶囊本体（44dp）与屏幕底边之间的 8dp，与显隐前一致。
class BottomNavigationSlot extends StatelessWidget {
  const BottomNavigationSlot({
    super.key,
    required this.visibility,
    required this.keyboardOpen,
    required this.floatingGap,
    required this.child,
  });

  /// 由 [BottomNavigationScrollRegion] 写入的可见性。
  final ValueListenable<bool> visibility;
  final bool keyboardOpen;

  /// 胶囊下沿与槽位底边之间的距离。槽位本身贴住安全区底边。
  final double floatingGap;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: visibility,
    builder: (context, visible, _) => _buildSlot(context, visible),
  );

  Widget _buildSlot(BuildContext context, bool visible) {
    final active = WorkspaceActivity.isActive(context);
    final animate = active && !keyboardOpen && !shouldReduceMotion(context);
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
        // 这样重新显示时不会重建交互状态。
        enabled: active && visible,
        child: RepaintBoundary(child: child),
      ),
      builder: (context, value, child) {
        // 关闭动画（失活、键盘弹出、减少动态效果）时直接用目标值，避免残留中间帧。
        final progress = animate ? value : target;
        // 插值端点就是 0/1，动画完成时 value 精确等于 end，所以这里用精确比较是
        // 安全的；用 0.99/0.01 之类的区间反而会在动画尾段提前放开点击。
        final interactive = active && visible && progress == 1;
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
                  child: Padding(
                    padding: EdgeInsets.only(bottom: floatingGap),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
