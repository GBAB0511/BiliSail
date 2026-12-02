import 'package:flutter/widgets.dart';

/// 导航栏里的调试入口。
///
/// release 构建由调用方传 null：入口、标签和页面一起不可达，交给常量折叠 +
/// tree-shaking 移除。页面通过 [builder] 惰性创建，首次点击前不会构建。
final class DebugToolsEntry {
  const DebugToolsEntry({
    required this.label,
    required this.icon,
    required this.builder,
  });

  final String label;
  final IconData icon;
  final WidgetBuilder builder;
}
