import 'package:flutter/widgets.dart';

/// 浮动底部导航在页面视口里占掉的高度。
///
/// 外壳用 `extendBody` 让内容从胶囊下方滚过，`SafeArea` 又已经被外壳吃掉，页面
/// 自己既读不到系统底部安全区，也不知道有没有底部导航。于是由外壳把胶囊的最大
/// 高度加浮动间隙报给页面，页面只在自己的滚动容器末尾预留这一段；没有底部导航
/// 的页面（二级页、侧边栏布局）拿到 0，不会凭空多出一块空白。
final class BottomNavigationInset extends InheritedWidget {
  const BottomNavigationInset({
    super.key,
    required this.height,
    required super.child,
  });

  /// 0 表示当前页面没有底部导航。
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
