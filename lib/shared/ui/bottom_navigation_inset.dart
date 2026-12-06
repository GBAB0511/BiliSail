import 'package:flutter/widgets.dart';

/// 底部固定遮挡物在页面视口里占掉的高度。
///
/// 外壳用 `extendBody` 让内容从胶囊下方滚过，底边也不再由外壳的 `SafeArea`
/// 收进（内容要延伸到手势提示线之下），页面自己既读不到系统底部安全区。外壳
/// 把手势条高度恒定报给页面；有底部导航时再叠加胶囊最大高度与浮动间隙。页面
/// 在自己的滚动容器末尾预留这一段，最后一条就不会被手势线或胶囊盖住。
final class BottomNavigationInset extends InheritedWidget {
  const BottomNavigationInset({
    super.key,
    required this.height,
    required super.child,
  });

  /// 至少包含手势条高度；有底部导航时再叠加胶囊占位。
  final double height;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<BottomNavigationInset>()
          ?.height ??
      0;

  @override
  bool updateShouldNotify(BottomNavigationInset oldWidget) =>
      height != oldWidget.height;
}
