import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/widgets.dart';

/// 当前可见列表是否离开顶部的登记处。
///
/// 外壳据此决定底部导航显示文字还是紧凑图标；支持滚动的页面只在自己确实离开
/// 顶部且处于可见状态时登记。这样保留在页面栈里的其它列表不会误报状态。
final class ScrollTopState {
  ScrollTopState();

  final awayFromTop = ValueNotifier<bool>(false);
  final Set<Object> _awayOwners = {};
  bool _disposed = false;

  /// [owner] 通常是页面持有的 ScrollController，页面销毁时用它注销登记。
  void update(Object owner, bool available) {
    if (_disposed) return;
    if (available) {
      _awayOwners.add(owner);
    } else {
      _awayOwners.remove(owner);
    }
    _publish();
  }

  void release(Object owner) {
    if (_disposed) return;
    if (!_awayOwners.remove(owner)) return;
    _publish();
  }

  void _publish() {
    final next = _awayOwners.isNotEmpty;
    if (awayFromTop.value == next) return;
    final binding = WidgetsBinding.instance;
    // 构建阶段直接改 notifier 会让 ValueListenableBuilder 在 build 中 setState。
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) {
        if (_disposed || awayFromTop.value == next) return;
        awayFromTop.value = next;
      });
      return;
    }
    awayFromTop.value = next;
  }

  void dispose() {
    _disposed = true;
    _awayOwners.clear();
    awayFromTop.dispose();
  }
}

/// 把外壳持有的状态交给树中的滚动页面，不建立对页面重建的依赖。
final class ScrollTopScope extends InheritedWidget {
  const ScrollTopScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final ScrollTopState controller;

  static ScrollTopState? readOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ScrollTopScope>()?.controller;

  @override
  bool updateShouldNotify(ScrollTopScope oldWidget) =>
      controller != oldWidget.controller;
}
