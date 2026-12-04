import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/widgets.dart';

import '../../core/presentation/motion_preferences.dart';
import '../../core/presentation/workspace_activity.dart';
import 'featured_navigation_scope.dart';

/// 底部导航的页面态：不再跟随滚动隐藏导航。
///
/// 导航本身由 `GlassScaffold.bottomBar` 槽位承载（见 [BottomNavigationSlot]）。
/// 本组件只保留换页/失活时的复位，以及精选页手动收起导航的能力；滚动位置
/// 改由 `ScrollTopState` 提供给导航，用来切换标签文字与回顶按钮。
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
  bool _active = true;
  bool _visible = true;

  bool get _usesFeaturedNavigation =>
      widget.hasNavigation && widget.manualToggle;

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
    // 不 dispose 调用方持有的 notifier。
    super.dispose();
  }

  /// 回到导航可见态。换页、导航被移除或键盘开合时调用。
  void _reset() {
    _visible = true;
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
      child: widget.child,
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
/// 2. 在底部补出胶囊与安全区底边之间的浮动间隙。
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
                  // 胶囊高度由外壳的同一条标签进度驱动，这里不再套 AnimatedSize，
                  // 否则两层补间叠加会拖慢文字收起、也让回顶按钮与高度不同步。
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
