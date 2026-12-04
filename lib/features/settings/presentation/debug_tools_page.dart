/// debug-only 调试工具入口，release 构建不包含。
///
/// 只允许被 `if (kDebugMode)` 的注入分支引用；后续新增测试页都在这里加一项。
library;

import 'package:material_ui/material_ui.dart';

import 'haptic_test_page.dart';

class DebugToolsPage extends StatelessWidget {
  const DebugToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final items = <_DebugToolItem>[
      _DebugToolItem(
        title: '振动与触感',
        subtitle: '设备探测、语义方法、自定义波形与调用日志',
        builder: (_) => const HapticTestPage(),
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('测试工具')),
      body: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: items.length,
        separatorBuilder: (_, _) =>
            const Divider(height: 1, indent: 16, endIndent: 16),
        itemBuilder: (context, index) {
          final item = items[index];
          return ListTile(
            title: Text(item.title),
            subtitle: Text(item.subtitle),
            trailing: Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
            onTap: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: item.builder)),
          );
        },
      ),
    );
  }
}

final class _DebugToolItem {
  const _DebugToolItem({
    required this.title,
    required this.subtitle,
    required this.builder,
  });

  final String title;
  final String subtitle;
  final WidgetBuilder builder;
}
