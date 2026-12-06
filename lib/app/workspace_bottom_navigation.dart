import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/physics.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform/vibration_manager.dart';
import '../core/presentation/debug_tools_entry.dart';
import '../core/presentation/motion_preferences.dart';
import '../shared/ui/bili_icons.dart';
import 'workspace_navigation.dart';

/// 窄屏底部导航：胶囊形变、标签显隐与图标的编排都在这里。
///
/// 和旧实现（一条 `TweenAnimationBuilder` 进度）的区别：
/// - 高度与宽度各用一条弹簧，宽度略软、略晚收敛，形成轻微相位差；
/// - 标签透明度用独立控制器，进出场时长不同，并带 3.6px 的纵向位移；
/// - 图标尺寸固定，只靠位置补偿表达「有文字/无文字」两种排布。
class WorkspaceBottomNavigation extends StatefulWidget {
  const WorkspaceBottomNavigation({
    super.key,
    required this.sections,
    required this.selectedIndex,
    required this.highlighted,
    required this.onSelect,
    required this.onSearch,
    required this.awayFromTop,
    required this.iconBuilder,
    required this.glass,
    required this.navBarInset,
    this.debugTools,
    this.onOpenDebugTools,
  });

  /// 系统底部导航区（小白条/三键）的高度。
  ///
  /// 组件位于 `GlassScaffold` 的 bottomBar `SafeArea` 之内，`padding.bottom`
  /// 已被消费、`viewPadding.bottom` 也被 `removePadding` 连带清零，读不到这个
  /// 值；由外壳（SafeArea 之上）传入，用于把底部间隙的基准放到屏幕物理底边。
  final double navBarInset;

  /// 标签项（含诊断入口）的数量上限。搜索按钮是右侧独立入口，不占名额。
  /// 外壳用同一常量裁剪 sections；几何（高度与底部间隙）也按它推导。
  static const maxTabs = 5;

  /// 参考图（带文字状态）实测比例，H 为胶囊高度：项宽 1.566H、圆按钮 H、
  /// 按钮与胶囊间隙 0.35H、左右外边距各 0.42H。无文字状态用 2:1 的项宽。
  static const _labeledAspect = 1.566;
  static const _compactAspect = 2.0;
  static const _buttonRatio = 1.0;
  static const _gapRatio = 0.35;
  static const _edgeRatio = 0.42;

  /// 胶囊高度钳制：紧凑态下限/上限与标注态上限。
  static const _minCompactHeight = 34.0;
  static const _maxCompactHeight = 56.0;
  static const _maxLabeledHeight = 72.0;

  /// 底部间隙上限：标注态高度上限下的胶囊水平内边距。
  ///
  /// 项数少于上限时胶囊变窄、搜索按钮右边距随之增大，底部间隙若照搬会
  /// 把胶囊抬得过高；钳到「最宽配置下的最大右边距」即可。
  static const _maxBottomGap = _maxLabeledHeight * _edgeRatio;

  /// [maxTabs] 个槽位、指定可用宽度下，紧凑（纯图标）形态的胶囊高度。
  static double _compactHeightFor(double maxWidth) {
    double heightFor(double aspect) =>
        maxWidth /
        (maxTabs * aspect + _buttonRatio + _gapRatio + _edgeRatio * 2);
    return heightFor(_compactAspect)
        .clamp(_minCompactHeight, _maxCompactHeight);
  }

  /// [maxTabs] 个槽位、指定可用宽度下，带文字形态的胶囊高度。
  static double labeledHeightFor(double maxWidth) => heightFor(
    maxWidth,
    _labeledAspect,
  ).clamp(_compactHeightFor(maxWidth), _maxLabeledHeight);

  static double heightFor(double maxWidth, double aspect) =>
      maxWidth / (maxTabs * aspect + _buttonRatio + _gapRatio + _edgeRatio * 2);

  /// 胶囊离屏幕底边的浮动间隙。
  ///
  /// 取带文字形态布局下搜索按钮右缘到屏幕右边的距离（与左右留白对称），
  /// 并钳制到 [_maxBottomGap]：项数少于上限时胶囊变窄、右边距随之增大，
  /// 照搬会把胶囊抬得离屏幕底边过远。
  static double bottomGapFor(double maxWidth, int tabCount) {
    final height = labeledHeightFor(maxWidth);
    final edge = height * _edgeRatio;
    final innerWidth = math.max(0.0, maxWidth - edge * 2);
    final availableForTabs = math.max(
      0.0,
      innerWidth - (height * _buttonRatio + height * _gapRatio),
    );
    final tabWidth = tabCount <= 0
        ? 0.0
        : math.min(height * _labeledAspect, availableForTabs / tabCount);
    final barWidth =
        (tabWidth * tabCount +
                height * _gapRatio +
                height * _buttonRatio +
                edge * 2)
            .clamp(0.0, maxWidth)
            .toDouble();
    // 胶囊水平居中，搜索按钮贴胶囊右内侧：右边距 = 半侧外边距 + 胶囊内边距。
    final rightMargin = (maxWidth - barWidth) / 2 + edge;
    return math.min(rightMargin, _maxBottomGap);
  }

  final List<WorkspaceSection> sections;
  final int selectedIndex;

  /// 当前页面是否属于导航里的某个分组；为 false 时只保留入口，不点亮指示器。
  final bool highlighted;
  final ValueChanged<WorkspaceSection> onSelect;
  final VoidCallback onSearch;

  /// 列表是否离开顶部。由外壳的 [ScrollTopState] 提供，滚动页面自行登记。
  final ValueListenable<bool> awayFromTop;

  /// 分区图标。`selected` 用来切换描边/实心两套图标。
  final IconData Function(WorkspaceSection section, {bool selected})
  iconBuilder;

  /// 是否走 Liquid Glass 形态。false 时使用普通材质导航，动画编排保持一致。
  final bool glass;

  final DebugToolsEntry? debugTools;
  final VoidCallback? onOpenDebugTools;

  @override
  State<WorkspaceBottomNavigation> createState() =>
      _WorkspaceBottomNavigationState();
}

final class _WorkspaceBottomNavigationState
    extends State<WorkspaceBottomNavigation>
    with TickerProviderStateMixin {
  /// 高度弹簧：刚度 320、阻尼比约 0.95。
  ///
  /// 阻尼比接近 1，收尾单调、过冲在千分之一以内，看不出弹跳；约 300ms
  /// 走完主要行程，比旧的 320ms 补间更贴合「先快后慢」的物理节奏。
  static const _heightSpring = SpringDescription(
    mass: 1,
    stiffness: 320,
    damping: 34,
  );

  /// 宽度弹簧：比高度软一档，收敛晚约 80ms，形成非常轻的相位差。
  ///
  /// 临界阻尼（≈1.0）保证宽度不会越过目标再退回来，胶囊只会「展开得比长高
  /// 稍慢」，不会出现先过宽再收窄的抖动。
  static const _widthSpring = SpringDescription(
    mass: 1,
    stiffness: 220,
    damping: 29.4,
  );

  static const _labelOutDuration = Duration(milliseconds: 180);
  static const _labelInDuration = Duration(milliseconds: 240);

  /// 展开时先让胶囊开一条缝，文字随后浮现；收起时文字立即开始淡出。
  static const _labelInDelay = Duration(milliseconds: 60);

  /// 文字向图标方向的最大位移。只表达层次，不参与尺寸计算。
  static const _labelShift = 3.6;

  /// 图标与文字之间的固定间距。
  static const _iconLabelGap = 2.0;

  /// 0 = 展开（有文字），1 = 紧凑（纯图标）。
  late final AnimationController _morph;
  late final AnimationController _width;
  late final AnimationController _label;

  bool _compactTarget = false;
  bool _reduceMotion = false;
  Timer? _labelDelay;

  @override
  void initState() {
    super.initState();
    _compactTarget = widget.awayFromTop.value;
    final initial = _compactTarget ? 1.0 : 0.0;
    _morph = AnimationController(vsync: this, value: initial);
    _width = AnimationController(vsync: this, value: initial);
    _label = AnimationController(vsync: this, value: 1 - initial);
    widget.awayFromTop.addListener(_handleScrollSignal);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = shouldReduceMotion(context);
    if (reduceMotion == _reduceMotion) return;
    _reduceMotion = reduceMotion;
    // 打开「减少动态效果」时不要停在中间帧：直接落到当前目标。
    if (reduceMotion) _applyTarget(animate: false);
  }

  @override
  void didUpdateWidget(WorkspaceBottomNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.awayFromTop != widget.awayFromTop) {
      oldWidget.awayFromTop.removeListener(_handleScrollSignal);
      widget.awayFromTop.addListener(_handleScrollSignal);
      _compactTarget = widget.awayFromTop.value;
      _applyTarget(animate: false);
    }
  }

  @override
  void dispose() {
    widget.awayFromTop.removeListener(_handleScrollSignal);
    _labelDelay?.cancel();
    _morph.dispose();
    _width.dispose();
    _label.dispose();
    super.dispose();
  }

  void _handleScrollSignal() {
    final compact = widget.awayFromTop.value;
    if (compact == _compactTarget) return;
    _compactTarget = compact;
    _applyTarget(animate: true);
  }

  void _applyTarget({required bool animate}) {
    final morphTarget = _compactTarget ? 1.0 : 0.0;
    final labelTarget = _compactTarget ? 0.0 : 1.0;
    _labelDelay?.cancel();

    if (!animate || _reduceMotion) {
      _morph.stop();
      _width.stop();
      _label.stop();
      _morph.value = morphTarget;
      _width.value = morphTarget;
      _label.value = labelTarget;
      return;
    }

    _drive(_morph, morphTarget, _heightSpring);
    _drive(_width, morphTarget, _widthSpring);

    if (_compactTarget) {
      // 收起：文字立即开始淡出并下移，占位由它自己让出，胶囊随后合拢。
      _label.animateTo(
        0,
        duration: _labelOutDuration,
        curve: Curves.easeInOutCubic,
      );
      return;
    }
    // 展开：先让胶囊开一条缝，再让文字浮现，两段不共用一个补间。
    _labelDelay = Timer(_labelInDelay, () {
      if (!mounted || _compactTarget) return;
      _label.animateTo(
        1,
        duration: _labelInDuration,
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// 用当前进度和当前速度重建模拟，动画中途反向时不会跳帧或从零重放。
  void _drive(
    AnimationController controller,
    double target,
    SpringDescription spring,
  ) {
    controller.animateWith(
      SpringSimulation(spring, controller.value, target, controller.velocity),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final diagnostics = widget.debugTools;
    final unselected = colors.onSurface.withValues(alpha: 0.82);
    // 玻璃与普通形态的选中项统一使用主题主色（BiliSail 粉），只改变图标和
    // 文字颜色；指示器仍沿用现有玻璃材质预设，不额外叠加新的色彩层。
    final selected = widget.highlighted ? colors.primary : unselected;
    final plainUnselected = colors.onSurface.withValues(alpha: 0.72);
    final plainSelected = widget.highlighted ? colors.primary : plainUnselected;
    final dark = Theme.of(context).brightness == Brightness.dark;

    void handleTap(int index) {
      if (index >= widget.sections.length) {
        widget.onOpenDebugTools?.call();
        return;
      }
      if (index != widget.selectedIndex) {
        unawaited(VibrationManager.instance.performClick());
      }
      widget.onSelect(widget.sections[index]);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final tabCount = widget.sections.length + (diagnostics == null ? 0 : 1);
        // 高度按标签项上限（[WorkspaceBottomNavigation.maxTabs]）的槽位数
        // 反推：设置里增减入口只改变胶囊长度，不能让整条导航长高或变矮。
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 400.0;
        final compactHeight = WorkspaceBottomNavigation._compactHeightFor(
          maxWidth,
        ).toDouble();
        final labeledHeight = WorkspaceBottomNavigation.labeledHeightFor(
          maxWidth,
        ).toDouble();
        // 底部间隙：带文字形态下搜索按钮右缘到屏幕右边的距离（钳制上限），
        // 与左右留白对称。项数变化会改变该值，这里随布局一起重算。
        final bottomGap = WorkspaceBottomNavigation.bottomGapFor(
          maxWidth,
          tabCount,
        );
        // 底边以屏幕物理底边为基准，与右边距同一参照：先扣除小白条占掉的
        // 高度，剩余才是安全区之上的间隙；间隙不足时胶囊沿 Transform 下沉到
        // 手势条区域（内容已延伸到该区域，玻璃照常采样）。三键导航的整条
        // 区域都是系统按钮，胶囊不下沉。
        final navInset = widget.navBarInset;
        final dip = navInset > 0 && navInset < 40
            ? math.max(0.0, navInset - bottomGap)
            : 0.0;
        final gapAboveSafe = math.max(0.0, bottomGap - navInset);

        // 图标与字号只取「带文字」形态的尺寸：形变时图标不跟着缩放，
        // 由位置补偿表达两种排布，避免紧凑态图标被压小或跳动。
        final iconSize = labeledHeight * 0.44;
        final labelFontSize = (labeledHeight * 0.24)
            .clamp(10.0, 13.0)
            .toDouble();

        return AnimatedBuilder(
          animation: Listenable.merge([_morph, _width, _label]),
          builder: (context, _) {
            final morph = _morph.value.clamp(0.0, 1.0).toDouble();
            final widthMorph = _width.value.clamp(0.0, 1.0).toDouble();
            final labelAlpha = _label.value.clamp(0.0, 1.0).toDouble();
            final reveal = 1 - morph;
            // 占位跟随「胶囊可给的空间」和「文字当前多实」两者中较大的一个：
            // 收起时文字先淡，位置不会被提前挤走；展开时先给位，文字后浮现。
            final occupancy = math.max(reveal, labelAlpha);

            final barHeight =
                compactHeight + (labeledHeight - compactHeight) * reveal;
            final horizontalPadding =
                barHeight * WorkspaceBottomNavigation._edgeRatio;
            final spacing = barHeight * WorkspaceBottomNavigation._gapRatio;

            if (!widget.glass) {
              return Padding(
                padding: EdgeInsets.only(bottom: gapAboveSafe),
                child: _buildPlainBar(
                  colors: colors,
                  selectedColor: plainSelected,
                  unselectedColor: plainUnselected,
                  barHeight: barHeight,
                  iconSize: iconSize,
                  labelFontSize: labelFontSize,
                  labelAlpha: labelAlpha,
                  occupancy: occupancy,
                  onTap: handleTap,
                ),
              );
            }

            // 与 GlassTabBar 内部的宽度分配保持一致：先扣掉搜索按钮和间隙，
            // 剩余宽度平均分给每个项，避免项宽大于可用宽度时被 FittedBox 缩掉。
            final innerWidth = math.max(0.0, maxWidth - horizontalPadding * 2);
            final availableForTabs = math.max(
              0.0,
              innerWidth -
                  (barHeight * WorkspaceBottomNavigation._buttonRatio +
                      spacing),
            );
            final labeledTabWidth =
                labeledHeight * WorkspaceBottomNavigation._labeledAspect;
            final compactTabWidth =
                compactHeight * WorkspaceBottomNavigation._compactAspect;
            final tabWidth = math.min(
              compactTabWidth +
                  (labeledTabWidth - compactTabWidth) * widthMorph,
              tabCount == 0 ? 0.0 : availableForTabs / tabCount,
            );
            final itemWidth = tabCount == 0 ? 0.0 : tabWidth;
            final barWidth =
                (tabWidth * tabCount +
                        spacing +
                        barHeight * WorkspaceBottomNavigation._buttonRatio +
                        horizontalPadding * 2)
                    .clamp(0.0, maxWidth)
                    .toDouble();

            Widget item({
              required IconData icon,
              required String label,
              required Color color,
              Key? key,
            }) => _buildItem(
              icon: icon,
              label: label,
              color: color,
              alpha: labelAlpha,
              occupancy: occupancy,
              iconSize: iconSize,
              labelFontSize: labelFontSize,
              itemWidth: itemWidth,
              itemHeight: barHeight,
              key: key,
            );

            final tabs = [
              for (final section in widget.sections)
                GlassTab(
                  icon: item(
                    icon: widget.iconBuilder(section),
                    label: section.label,
                    color: unselected,
                    key: ValueKey('workspace-bottom-${section.name}'),
                  ),
                  activeIcon: item(
                    icon: widget.iconBuilder(section, selected: true),
                    label: section.label,
                    color: selected,
                  ),
                  semanticLabel: section.label,
                ),
              if (diagnostics != null)
                GlassTab(
                  icon: item(
                    icon: diagnostics.icon,
                    label: diagnostics.label,
                    color: unselected,
                    key: const ValueKey('workspace-bottom-debug-tools'),
                  ),
                  activeIcon: item(
                    icon: diagnostics.icon,
                    label: diagnostics.label,
                    color: selected,
                  ),
                  semanticLabel: diagnostics.label,
                ),
            ];

            final extraButton = GlassTabBarExtraButton(
              icon: Icon(
                BiliIcons.search,
                size: iconSize,
                color: colors.onSurface,
              ),
              label: '搜索',
              onTap: widget.onSearch,
              iconColor: colors.onSurface,
              size: barHeight,
              placement: GlassExtraButtonPlacement.right,
            );

            // 胶囊到屏幕物理底边的距离 = 搜索按钮右边距（见 [bottomGapFor]）：
            // 小白条占的高度先从间隙里扣除，不足的部分用 Transform 下沉补齐
            // （Transform 只影响绘制与点击，不参与布局，槽位的滑出动画按子树
            // 高度平移，隐藏时胶囊仍完全落到屏幕之外）。
            return Transform.translate(
              offset: Offset(0, dip),
              child: Padding(
                padding: EdgeInsets.only(bottom: gapAboveSafe),
                child: Center(
                  heightFactor: 1,
                  child: SizedBox(
                    width: barWidth,
                    child: GlassTabBar.bottom(
                      tabs: tabs,
                      selectedIndex: widget.selectedIndex,
                      showIndicator: widget.highlighted,
                      magnification: widget.highlighted ? 1.08 : 1,
                      selectedIconColor: selected,
                      unselectedIconColor: unselected,
                      extraButton: extraButton,
                      // 沿用 Apple 在 iOS 26 模拟器上标定的材质预设。
                      settings: dark
                          ? LiquidGlassSettings.ios26Dark
                          : LiquidGlassSettings.ios26Light,
                      indicatorSettings: LiquidGlassSettings.ios26Indicator,
                      indicatorColor: dark
                          ? const Color(0x24FFFFFF)
                          : const Color(0xF7EDEFF5),
                      barHeight: barHeight,
                      verticalPadding: 0,
                      barBorderRadius: barHeight / 2,
                      // 指示器随胶囊一起收放：高度留出同比例内缩，圆角始终是胶囊，
                      // 宽度由项宽驱动，不会跳变或错位。
                      indicatorExpansion: EdgeInsets.symmetric(
                        vertical: barHeight * 0.09,
                      ),
                      indicatorBorderRadius: (barHeight * 0.82) / 2,
                      horizontalPadding: horizontalPadding,
                      tabWidth: tabWidth,
                      tabPadding: EdgeInsets.zero,
                      iconSize: iconSize,
                      spacing: spacing,
                      onTabSelected: handleTap,
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 导航项：固定尺寸图标 + 按占位收放的文字。
  ///
  /// 不用 `Column` 自动居中再做裁剪，而是显式给两者算 top：占位变化时图标靠
  /// 位移回到中心，文字永远不会被父级裁掉，也就不会出现「文字被挤走一半」。
  Widget _buildItem({
    required IconData icon,
    required String label,
    required double alpha,
    required double occupancy,
    required double iconSize,
    required double labelFontSize,
    required double? itemWidth,
    required double itemHeight,
    required Color color,
    Key? key,
  }) {
    final labelHeight = labelFontSize * 1.1;
    final groupHeight = iconSize + (_iconLabelGap + labelHeight) * occupancy;
    final groupTop = (itemHeight - groupHeight) / 2;
    final labelTop =
        groupTop + iconSize + _iconLabelGap + (1 - alpha) * _labelShift;

    return SizedBox(
      key: key,
      width: itemWidth,
      height: itemHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: groupTop,
            child: Center(
              child: Icon(icon, size: iconSize, color: color),
            ),
          ),
          if (alpha > 0.001)
            Positioned(
              left: 0,
              right: 0,
              top: labelTop,
              child: Opacity(
                opacity: alpha,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.clip,
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.15),
                  style: TextStyle(
                    fontSize: labelFontSize,
                    height: 1.1,
                    fontWeight: FontWeight.w500,
                    color: color,
                    // 父级 DefaultTextStyle 带了下划线，导航标签必须显式清掉。
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 「关闭」玻璃效果时的普通材质导航。
  ///
  /// 布局、图标尺寸和标签编排沿用同一套数值，只把材质换成普通 `Material`，
  /// 用户切换强度时导航语义不发生变化。
  Widget _buildPlainBar({
    required ColorScheme colors,
    required Color selectedColor,
    required Color unselectedColor,
    required double barHeight,
    required double iconSize,
    required double labelFontSize,
    required double labelAlpha,
    required double occupancy,
    required void Function(int index) onTap,
  }) {
    final diagnostics = widget.debugTools;

    Widget entry({
      required IconData icon,
      required String label,
      required bool isSelected,
      required int index,
      Key? key,
    }) => Expanded(
      child: Semantics(
        button: true,
        selected: widget.highlighted && isSelected,
        label: label,
        child: InkWell(
          onTap: () => onTap(index),
          child: _buildItem(
            key: key,
            icon: icon,
            label: label,
            color: isSelected ? selectedColor : unselectedColor,
            alpha: labelAlpha,
            occupancy: occupancy,
            iconSize: iconSize,
            labelFontSize: labelFontSize,
            itemWidth: null,
            itemHeight: barHeight,
          ),
        ),
      ),
    );

    return Material(
      color: colors.surfaceContainerHigh,
      child: SizedBox(
        height: barHeight,
        child: Row(
          children: [
            for (var i = 0; i < widget.sections.length; i++)
              entry(
                icon: widget.iconBuilder(
                  widget.sections[i],
                  selected: widget.highlighted && i == widget.selectedIndex,
                ),
                label: widget.sections[i].label,
                isSelected: widget.highlighted && i == widget.selectedIndex,
                index: i,
                key: ValueKey('workspace-bottom-${widget.sections[i].name}'),
              ),
            if (diagnostics != null)
              entry(
                icon: diagnostics.icon,
                label: diagnostics.label,
                isSelected: false,
                index: widget.sections.length,
                key: const ValueKey('workspace-bottom-debug-tools'),
              ),
            // 与玻璃形态保持同一组入口：右侧常驻搜索按钮，按钮宽度 = 胶囊
            // 高度（_buttonRatio = 1），随屏幕宽度同比例缩放。
            SizedBox(
              width: barHeight,
              child: IconButton(
                onPressed: widget.onSearch,
                tooltip: '搜索',
                icon: Icon(
                  BiliIcons.search,
                  size: iconSize,
                  color: unselectedColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
