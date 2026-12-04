import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/edge_fade.dart';
import '../../../shared/ui/page_tab_style.dart';
import '../../../shared/ui/paging_tab_strip.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../../../shared/ui/retained_tab_view.dart' show TabPagingProgress;
import '../domain/settings_category.dart';

/// 设置页的分类导航条。
///
/// 九个分类的名称从两个字到四个字不等，固定「一律滚动」会让三分之一分类藏在
/// 屏幕外，固定「一律换行」又会在窄屏吃掉两行高度。这里按可用宽度切换：
///
/// * 放得下：按标签自然宽度排开，把剩余空间均分到标签之间（有上限），整行居中，
///   所有分类一次可见，也不会把短标签拉宽。
/// * 放不下：横向滚动，滚动侧渐隐提示还有内容；选中项仍由 [PagingTabStrip]
///   自动居中，切换分类后不会停在屏幕外。
///
/// 只决定间距与显示方式，字号、选中色、指示器仍来自 [PageTabStyle] 与
/// [PagingTabStrip]，与首页频道条保持一致。
final class SettingsCategoryBar extends StatelessWidget {
  const SettingsCategoryBar({
    super.key,
    required this.value,
    required this.progress,
    required this.onSelected,
  });

  final SettingsCategory value;
  final TabPagingProgress progress;
  final ValueChanged<SettingsCategory> onSelected;

  /// 栏高。旧版 58 中有 16 是给指示器留的空行；收到 48 后按钮仍是 42 高，
  /// 指示器与下方分隔线之间仍留 11。
  static const double height = 48;

  /// 与 [PageTabStyle.buttonStyle] 的水平内边距保持一致，用于估算标签宽度。
  static const double _itemPadding = 7;

  /// 与 [PageTabStyle.buttonStyle] 的最小宽度一致。
  static const double _minItemWidth = 48;

  /// 标签之间至少留出的空白，避免两个分类「贴」在一起看不出间隔。
  static const double _minSpacing = 4;

  /// 均分时的间距上限：再大就只是为了填满屏幕，反而把分类拆散了。
  static const double _maxSpacing = 24;

  static const double _edgePadding = 12;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final style = PageTabStyle.buttonStyle(context, fontSize: 14);
        final labelStyle = style.textStyle?.resolve(const <WidgetState>{});
        final available = (constraints.maxWidth - _edgePadding * 2).clamp(
          0.0,
          double.infinity,
        );
        return EdgeFade(
          axis: Axis.horizontal,
          extent: 24,
          child: ScrollConfiguration(
            behavior: const SmoothScrollBehavior(horizontalMouseWheel: true),
            child: SingleChildScrollView(
              key: const ValueKey('settings-category-strip'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: _edgePadding),
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: available),
                child: Center(
                  child: PagingTabStrip<SettingsCategory>(
                    tabs: SettingsCategory.values,
                    value: value,
                    progress: progress,
                    itemKey: (category) =>
                        ValueKey('settings-category-${category.name}'),
                    buttonStyle: style,
                    labelBuilder: (context, category) =>
                        PageTabStyle.label(category.label),
                    spacing: _spacing(context, labelStyle, available),
                    onSelected: onSelected,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  /// 剩余空间均分到标签之间；放不下时退回到最小间距，交给横向滚动。
  double _spacing(
    BuildContext context,
    TextStyle? labelStyle,
    double available,
  ) {
    final tabs = SettingsCategory.values;
    if (tabs.length < 2) return _minSpacing;
    final scaler = MediaQuery.textScalerOf(context);
    var natural = 0.0;
    for (final category in tabs) {
      final painter = TextPainter(
        text: TextSpan(text: category.label, style: labelStyle),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      natural += math.max(_minItemWidth, painter.width + _itemPadding * 2);
    }
    return ((available - natural) / (tabs.length - 1))
        .clamp(_minSpacing, _maxSpacing)
        .toDouble();
  }
}
