import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

/// 触发式玻璃菜单：保留调用方原有的触发控件，只替换弹层。
///
/// `PopupMenuButton` 的面板由 Material 自己绘制，无法承载应用的玻璃材质；
/// `GlassMenu` 由触发控件拥有菜单，所以这里把「原控件 + toggle」交回调用方，
/// 图标、尺寸槽位和 tooltip 都不需要改，只有弹层变成玻璃。
///
/// [GlassMenu] 只报告关闭、不报告打开，而播放器需要在菜单展开期间保持控件
/// 可见，因此打开意图在触发点击时上报、关闭由 [GlassMenu.onClose] 上报，
/// 两者合成 [onMenuChanged] 的 true / false。
class AppGlassMenu extends StatelessWidget {
  const AppGlassMenu({
    super.key,
    required this.items,
    required this.triggerBuilder,
    this.onMenuChanged,
    this.menuWidth = 240,
    this.menuAlignment,
    this.semanticLabel,
    this.menuSemanticLabel = '菜单',
    this.useRootOverlay = false,
    this.quality,
    this.morphSpeed = MorphSpeed.normal,
    this.controller,
  });

  /// 菜单行：`GlassMenuItem`、`GlassMenuDivider`、`GlassMenuLabel` 或自定义
  /// 控件（自定义控件需自带固定高度，否则按 44 估算）。
  final List<Widget> items;

  /// 触发控件。必须由调用方在点击时调用传入的 `toggle`，菜单才会开合。
  final Widget Function(BuildContext context, VoidCallback toggle)
  triggerBuilder;

  /// 菜单开合通知，供播放器维持控件可见。
  final ValueChanged<bool>? onMenuChanged;
  final double menuWidth;
  final GlassMenuAlignment? menuAlignment;

  /// 触发控件的无障碍名称；触发控件自带语义时留空。
  final String? semanticLabel;
  final String? menuSemanticLabel;

  /// 触发控件位于嵌套 Navigator 或被裁剪的面板内时置 true。
  final bool useRootOverlay;
  final GlassQuality? quality;
  final MorphSpeed morphSpeed;

  /// 需要从外部（长按、快捷键）打开时传入；等价于 `PopupMenuButtonState.showButtonMenu`。
  final GlassMenuController? controller;

  @override
  Widget build(BuildContext context) => GlassMenu(
    items: items,
    menuWidth: menuWidth,
    menuAlignment: menuAlignment,
    semanticLabel: semanticLabel,
    menuSemanticLabel: menuSemanticLabel,
    useRootOverlay: useRootOverlay,
    quality: quality,
    morphSpeed: morphSpeed,
    controller: controller,
    // 屏幕边缘处的菜单要自己翻到另一侧并收进安全区，和下拉按钮的默认一致。
    autoAdjustToScreen: true,
    menuPadding: const EdgeInsets.symmetric(horizontal: 12),
    onClose: () => onMenuChanged?.call(false),
    triggerBuilder: (context, toggle) => triggerBuilder(context, () {
      onMenuChanged?.call(true);
      toggle();
    }),
  );
}

/// 菜单前景色，与 `GlassMenuItem` 自己的兜底取色一致。
///
/// 勾选标记用显式颜色而不是继承 `IconTheme`：菜单在 Overlay 里绘制，调用方
/// 页面局部的主题（例如播放器的深色控件主题）不该把标记染成看不见的颜色。
Color glassMenuForeground(BuildContext context) =>
    GlassTheme.brightnessOf(context) == Brightness.dark
    ? Colors.white
    : Colors.black;

/// 单选项：选中时右侧显示勾，并把选中状态交给读屏。
///
/// `CheckedPopupMenuItem` 的勾选语义改写到这里，调用方只需要传 `selected`。
GlassMenuItem glassMenuChoice(
  BuildContext context, {
  required String title,
  required bool selected,
  required VoidCallback onTap,
  IconData? icon,
  bool enabled = true,
}) => GlassMenuItem(
  title: title,
  icon: icon == null ? null : Icon(icon, size: 19),
  onTap: onTap,
  enabled: enabled,
  semanticsSelected: selected,
  trailing: selected
      ? Icon(Icons.check_rounded, size: 18, color: glassMenuForeground(context))
      : null,
);
