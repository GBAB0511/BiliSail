import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_icon.dart';
import '../../../shared/ui/app_notice.dart';
import '../application/settings_controller.dart';
import 'settings_layout.dart';

final class AppIconSettings extends ConsumerStatefulWidget {
  const AppIconSettings({super.key, required this.value});
  final AppIconPreference value;

  @override
  ConsumerState<AppIconSettings> createState() => _AppIconSettingsState();
}

final class _AppIconSettingsState extends ConsumerState<AppIconSettings> {
  bool _saving = false;

  Future<void> _select(AppIconPreference icon) async {
    setState(() => _saving = true);
    try {
      await ref.read(settingsControllerProvider.notifier).setAppIcon(icon);
    } catch (_) {
      if (mounted) showAppNotice(context, '应用图标切换失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 两个图标名称长度差很多（2 字 / 5 字）。把文字放进等宽槽位，两个选项
  /// 的宽度就只由同一个数决定：预览图、间距、文字起点在两组之间对齐，
  /// 也和在它们上方的其他选项组保持同一套 8dp 间距。
  double _labelWidth(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge;
    final scaler = MediaQuery.textScalerOf(context);
    var widest = 0.0;
    for (final icon in AppIconPreference.values) {
      final painter = TextPainter(
        text: TextSpan(text: icon.label, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      widest = painter.width > widest ? painter.width : widest;
    }
    return widest;
  }

  @override
  Widget build(BuildContext context) {
    final surface = ref.watch(appIconServiceProvider).surface;
    if (surface == AppIconSurface.unsupported) return const SizedBox.shrink();
    final labelWidth = _labelWidth(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('应用图标', style: SettingsLayout.itemTitle(context)),
          const SizedBox(height: 8),
          Wrap(
            spacing: SettingsLayout.optionGap,
            runSpacing: SettingsLayout.optionGap,
            children: [
              for (final icon in AppIconPreference.values)
                ChoiceChip(
                  // Chip avatars receive a selection scrim and checkmark.
                  // Keep the icon preview outside that animated overlay.
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(icon.asset, width: 28, height: 28),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: labelWidth,
                        child: Text(
                          icon.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  selected: widget.value == icon,
                  onSelected: _saving ? null : (_) => _select(icon),
                ),
            ],
          ),
          SettingsHint(switch (surface) {
            AppIconSurface.launcher => '切换桌面启动图标。系统可能显示提示，桌面刷新可能需要稍等片刻。',
            AppIconSurface.window =>
              defaultTargetPlatform == TargetPlatform.windows
                  ? '切换窗口图标；EXE/MSI 同步运行中的任务栏和已有开始菜单入口。MSIX 任务栏显示由系统决定，开始菜单及已有固定图标保持原样。其他快捷方式不变。'
                  : '切换运行中的窗口图标，任务栏显示由系统决定。安装包、已有快捷方式和固定图标保持原样。',
            AppIconSurface.dock => '切换运行中的 Dock 图标，重启后会重新应用。访达与启动台图标保持原样。',
            AppIconSurface.unsupported => '',
          }, padding: const EdgeInsets.only(top: 6, bottom: 6)),
          if (ref.read(settingsControllerProvider.notifier).iconRestoreFailed)
            const Text('上次图标恢复失败，请重新选择图标。'),
        ],
      ),
    );
  }
}
