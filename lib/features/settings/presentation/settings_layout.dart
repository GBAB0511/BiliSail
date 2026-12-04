import 'package:material_ui/material_ui.dart';

/// 设置页的排版 token 与基础块。
///
/// 设置是一张很长的表单，节奏必须由少数具名 token 决定，而不是每个设置项各自
/// 写数字：分组卡片负责「哪些项属于一起」，说明文字只用一种字阶并贴住它所解释
/// 的控件，同一层级的标题在所有分类里保持同样的字号与行高。
abstract final class SettingsLayout {
  /// 表单列宽。再宽的行会让「标题 —— 控件」之间出现过长空白。
  static const double contentMaxWidth = 760;

  /// 说明文字的最长行宽。12sp 中文在这里排到 46 字左右，一段说明不会横跨整张卡片。
  static const double hintMaxWidth = 600;

  /// 分组卡片之间的距离。
  static const double sectionGap = 16;

  /// 选项之间的间距（chips 与等宽行共用）。
  static const double optionGap = 8;

  /// 页面左右内边距。窄屏用 16 让内容多出 8dp，宽窗口保留 20。
  static double pagePadding(double width) => width >= 600 ? 20 : 16;

  /// 卡片内边距。卡片本身已经带了一层页面内边距，窄屏再收 4dp，
  /// 正文列就从 40 变成 32，长标题能少折一行。
  static double cardPadding(double width) => width >= 600 ? 20 : 16;

  /// 分组标题。与设置项标题同为 14，用字重区分层级，避免整页出现 4 种字号。
  static TextStyle sectionTitle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium!
          .copyWith(fontSize: 14, fontWeight: FontWeight.w700, height: 1.25);

  /// 设置项标题（分组标签、滑块标题）。列表行由 [tileTheme] 统一。
  static TextStyle itemTitle(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium!.copyWith(height: 1.4);

  /// 辅助说明。颜色与列表行副标题一致（onSurfaceVariant），比正文弱一档，
  /// 行高放宽到 1.55 让多行说明更好读。
  static TextStyle hint(BuildContext context) => Theme.of(context)
      .textTheme
      .bodySmall!
      .copyWith(
        height: 1.55,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );

  /// 列表行字阶：标题 14、副标题 12。设置页里的 ListTile 全部继承这一套，
  /// 包括各分类自带的子组件，避免同一个分类里出现 16 与 14 两种行标题。
  static ListTileThemeData tileTheme(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTileThemeData(
      titleTextStyle: itemTitle(context).copyWith(color: colors.onSurface),
      subtitleTextStyle: hint(context),
    );
  }
}

/// 一个设置分组：带描边的卡片，标题 + 若干设置项。
///
/// 只负责分组，不参与排版细节；设置项自己决定内部结构，卡片只统一
/// 内边距、标题字阶和卡片之间的距离。
final class SettingsSection extends StatelessWidget {
  const SettingsSection({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = SettingsLayout.cardPadding(constraints.maxWidth);
        return Padding(
          padding: const EdgeInsets.only(bottom: SettingsLayout.sectionGap),
          child: Material(
            color: theme.colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: theme.dividerColor),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                padding,
                padding - 4,
                padding,
                padding - 4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title case final title?) ...[
                    Text(title, style: SettingsLayout.sectionTitle(context)),
                    // 列表行与选项组自带内边距，这里只补一段视觉间隔，
                    // 不再叠加 12dp 的空行。
                    const SizedBox(height: 8),
                  ],
                  ...children,
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 辅助说明文字。
///
/// 默认只在上方留 4dp：说明属于它上面的控件，和下一个设置项之间要靠
/// 更大的下间距分开，否则读起来会像下一项的标题。
final class SettingsHint extends StatelessWidget {
  const SettingsHint(
    this.text, {
    super.key,
    this.padding = const EdgeInsets.only(top: 4, bottom: 10),
  });

  final String text;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: SettingsLayout.hintMaxWidth),
      child: Text(text, style: SettingsLayout.hint(context)),
    ),
  );
}

/// 选项组里的一个选项。
final class SettingsOption<T> {
  const SettingsOption(this.value, this.label);
  final T value;
  final String label;
}

/// 「标题 + 一组 chips」的设置项。
///
/// 选项按自身文字宽度排列，间距统一用 [SettingsLayout.optionGap]：模式类选项
/// 的字数本来就一致（自动/竖屏/横屏、单/双/多标签页），天然等宽，不需要再拉伸
/// 成固定格子；强行等宽只会在短标签两侧留出空洞。依赖当前选项的附加设置放在
/// [footer]，说明文字紧贴选项（[hint]），两者的从属关系因此不会被下一项打断。
final class SettingsOptionGroup<T> extends StatelessWidget {
  const SettingsOptionGroup({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onSelected,
    this.hint,
    this.footer,
  });

  final String title;
  final T value;
  final List<SettingsOption<T>> options;
  final ValueChanged<T>? onSelected;
  final String? hint;

  /// 依赖当前选项的附加设置（例如「多标签页」下的关闭手势）。排在说明之后，
  /// 以免把说明文字挤到两组选项之间、看不出属于谁。
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: SettingsLayout.itemTitle(context)),
        const SizedBox(height: 8),
        Wrap(
          spacing: SettingsLayout.optionGap,
          runSpacing: SettingsLayout.optionGap,
          children: [
            for (final option in options)
              ChoiceChip(
                label: Text(option.label),
                selected: value == option.value,
                onSelected: onSelected == null
                    ? null
                    : (_) => onSelected!(option.value),
              ),
          ],
        ),
        if (hint case final hint?)
          SettingsHint(hint, padding: const EdgeInsets.only(top: 6, bottom: 6)),
        ?footer,
      ],
    ),
  );
}
