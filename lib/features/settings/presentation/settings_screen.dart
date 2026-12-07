import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/system_media_volume.dart';
import '../../../shared/ui/state_view.dart';
import '../../../shared/ui/android_audio_output_settings.dart';
import '../../../shared/ui/retained_tab_view.dart';
import '../../../shared/ui/system_font_picker.dart';
import '../../../shared/ui/danmaku_settings_controls.dart';
import '../../../shared/ui/player_controls_mode_setting.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/playback_rate_options_setting.dart';
import '../../../shared/ui/bottom_navigation_inset.dart';
import '../../../shared/ui/sponsor_block_server_setting.dart';
import '../application/settings_controller.dart';
import '../application/app_update_controller.dart';
import '../domain/app_update.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../domain/app_settings.dart';
import '../domain/settings_category.dart';
import 'settings_category_bar.dart';
import 'settings_layout.dart';
import 'shortcut_settings_section.dart';
import 'app_icon_settings.dart';
import 'recommendation_settings_section.dart';
import 'responsive_layout_settings_controls.dart';
import 'cdn_settings_tile.dart';
import 'playback_cache_settings_tile.dart';
import 'log_export_button.dart';
import '../../../shared/ui/app_alert_dialog.dart';

const _usageNotice = <Widget>[
  Text('本应用是哔哩哔哩第三方客户端，视频、影视、直播、课程及相关内容均来自哔哩哔哩，与官方无隶属关系。'),
  SizedBox(height: 8),
  Text('本程序仅供学习交流与编程技术研究使用。'),
  SizedBox(height: 8),
  Text('如果侵犯了您的合法权益，请及时联系开发者，我们会第一时间处理并删除相关内容。'),
];

final class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({
    super.key,
    this.category = SettingsCategory.appearance,
    this.onCategoryChanged,
    this.onBack,
  });
  final SettingsCategory category;
  final ValueChanged<SettingsCategory>? onCategoryChanged;

  /// 工作区返回。返回键放进标题行，外壳因此不再为设置页单独渲染一行
  /// 只有箭头的页头，顶部少占 42dp。
  final VoidCallback? onBack;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

final class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late SettingsCategory _category = widget.category;
  final _categoryPages = <SettingsCategory, Widget>{};
  bool _resetting = false;
  // The retained settings page must not own the home channel strip's progress.
  late final _progress = TabPagingProgress(widget.category.index.toDouble());

  @override
  void didUpdateWidget(SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category != widget.category) _category = widget.category;
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void _selectCategory(SettingsCategory category) {
    final onChanged = widget.onCategoryChanged;
    if (onChanged == null) {
      setState(() => _category = category);
    } else {
      onChanged(category);
    }
  }

  Future<void> _resetSettings() async {
    setState(() => _resetting = true);
    try {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (context) => AppAlertDialog(
          title: const Text('恢复默认设置'),
          content: const Text(
            '将所有应用设置（包括快捷键）恢复为当前平台的默认值，并立即保存。账号、观看记录和下载内容不受影响。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('确认恢复'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await ref.read(settingsControllerProvider.notifier).resetToDefaults();
      if (mounted) showAppNotice(context, '已恢复当前平台的默认设置');
    } catch (_) {
      if (mounted) showAppNotice(context, '恢复默认设置失败，请重试');
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  /// 标题行：返回／标题／恢复默认／导出日志。
  ///
  /// 返回键用 [IconButton] 自带的 12dp 内缩换算成负外边距，箭头的视觉左边缘与
  /// 下方卡片对齐；标题因此右移一个按钮宽度，读起来仍是「导航栏」结构。
  Widget _header(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final compact = constraints.maxWidth < 600 * textScale;
        final resetEnabled =
            !_resetting && ref.watch(settingsControllerProvider).hasValue;
        final inset = SettingsLayout.pagePadding(constraints.maxWidth);
        final onBack = widget.onBack;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            onBack == null ? inset : inset - 12,
            8,
            inset,
            2,
          ),
          // Keep the button elements mounted when resizing during export.
          child: Row(
            children: [
              if (onBack != null)
                IconButton(
                  key: const ValueKey('settings-page-back'),
                  tooltip: '返回',
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back),
                ),
              Expanded(
                child: Text(
                  '设置',
                  key: const ValueKey('settings-page-title'),
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(height: 20 / 16),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              if (compact)
                IconButton(
                  key: const ValueKey('reset-settings'),
                  tooltip: '恢复默认设置',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: resetEnabled ? _resetSettings : null,
                  icon: const Icon(Icons.restore),
                )
              else
                TextButton.icon(
                  key: const ValueKey('reset-settings'),
                  onPressed: resetEnabled ? _resetSettings : null,
                  icon: const Icon(Icons.restore),
                  label: const Text('恢复默认设置'),
                ),
              const SizedBox(width: 4),
              LogExportButton(compact: compact),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        SettingsCategoryBar(
          value: _category,
          progress: _progress,
          onSelected: _selectCategory,
        ),
        const Divider(height: 1),
        Expanded(
          child: RetainedTabView<SettingsCategory>(
            tabs: SettingsCategory.values,
            value: _category,
            viewKey: const ValueKey('settings-category-swipe'),
            progress: _progress,
            onChanged: _selectCategory,
            // Categories read settings through their own Consumer. Navigation
            // changes the selection, not the retained form's configuration.
            pageBuilder: (context, category, active) =>
                _categoryPages.putIfAbsent(
                  category,
                  () => _SettingsCategoryPage(category: category),
                ),
          ),
        ),
      ],
    );
  }
}

final class _SettingsCategoryPage extends ConsumerStatefulWidget {
  const _SettingsCategoryPage({required this.category});
  final SettingsCategory category;
  @override
  ConsumerState<_SettingsCategoryPage> createState() =>
      _SettingsCategoryPageState();
}

final class _SettingsCategoryPageState
    extends ConsumerState<_SettingsCategoryPage> {
  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        showAppNotice(context, '设置保存失败，请重试');
      }
    }
  }

  Widget _toggle(
    String title,
    bool value,
    Future<void> Function(bool)? save, [
    String? description,
  ]) => SwitchListTile.adaptive(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: description == null ? null : Text(description),
    value: value,
    onChanged: save == null ? null : (v) => _save(() => save(v)),
  );

  /// 一组互斥选项。说明文字跟着选项走，不再作为下一段独立文本出现，
  /// 因此不会和后面的设置项抢归属。
  Widget _choices<T>(
    String title,
    T value,
    Map<T, String> choices,
    Future<void> Function(T) save, {
    bool enabled = true,
    String? hint,
    Widget? footer,
  }) => SettingsOptionGroup<T>(
    title: title,
    value: value,
    options: [
      for (final entry in choices.entries)
        SettingsOption(entry.key, entry.value),
    ],
    onSelected: enabled ? (v) => _save(() => save(v)) : null,
    hint: hint,
    footer: footer,
  );

  Widget _hint(String text) => SettingsHint(text);

  Widget _slider(
    String title,
    double value,
    double min,
    double max,
    Future<void> Function(double) save, {
    String suffix = '',
    bool continuous = false,
    bool enabled = true,
    int? divisions,
    int? fractionDigits,
    String? hint,
  }) => _SettingSlider(
    title: title,
    value: value,
    min: min,
    max: max,
    suffix: suffix,
    continuous: continuous,
    enabled: enabled,
    divisions: divisions,
    fractionDigits: fractionDigits,
    hint: hint,
    save: (v) => _save(() => save(v)),
  );

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(settingsControllerProvider.notifier);
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = SettingsLayout.pagePadding(constraints.maxWidth);
        // 底部导航浮在内容之上，列表末尾按外壳报告的胶囊高度预留；
        // 没有底部导航的布局只留一段普通页脚距离。
        final reserve = BottomNavigationInset.of(context);
        return ListTileTheme(
          data: SettingsLayout.tileTheme(context),
          child: ListView(
            key: PageStorageKey('settings-${widget.category.name}'),
            padding: EdgeInsets.fromLTRB(
              inset,
              12,
              inset,
              (reserve > 0 ? reserve : 8) + 8,
            ),
            children: [
              ref
                  .watch(settingsControllerProvider)
                  .when(
                    loading: () => const StateView.loading(),
                    error: (_, _) => StateView.error(
                      message: '设置加载失败',
                      onAction: () =>
                          ref.invalidate(settingsControllerProvider),
                    ),
                    data: (s) => Align(
                      alignment: Alignment.topLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: SettingsLayout.contentMaxWidth,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: _sections(s, controller),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _sections(AppSettings s, SettingsController controller) =>
      switch (widget.category) {
        SettingsCategory.appearance => _appearanceSections(s, controller),
        SettingsCategory.cache => [
          SettingsSection(
            title: '缓存',
            children: [
              _toggle(
                '缓存图片',
                s.cacheImages,
                controller.setCacheImages,
                '共享封面和头像缓存，减少切换页面时的重复加载。关闭后停止读取和写入图片缓存，当前已显示的图片保留。',
              ),
            ],
          ),
        ],
        SettingsCategory.recommendation => [
          SettingsSection(
            title: '推荐流设置',
            children: [
              RecommendationSettingsSection(
                settings: s.recommendations,
                defaultSettings: ref
                    .watch(settingsDefaultsProvider)
                    .recommendations,
                save: (change) => controller.update(
                  (current) => current.copyWith(
                    recommendations: change(current.recommendations),
                  ),
                ),
              ),
            ],
          ),
        ],
        SettingsCategory.shortcuts => [
          SettingsSection(
            title: '快捷键',
            children: [
              ShortcutSettingsSection(
                settings: s.shortcuts,
                save: (value) => controller.setShortcuts(value),
              ),
            ],
          ),
        ],
        SettingsCategory.playback => _playbackSections(s, controller),
        SettingsCategory.danmaku => [
          SettingsSection(
            title: '弹幕',
            children: [
              DanmakuSettingsControls(
                settings: s,
                save: (change) async {
                  await controller.update(change);
                },
              ),
            ],
          ),
        ],
        SettingsCategory.subtitles => [
          SettingsSection(
            title: '字幕',
            children: [
              _toggle(
                '默认显示字幕',
                s.subtitlesEnabled,
                controller.setSubtitlesEnabled,
                '存在可用字幕时自动选择',
              ),
              _slider(
                '字幕字号',
                s.subtitleFontScale,
                .5,
                2,
                controller.setSubtitleFontScale,
                suffix: '×',
              ),
              _slider(
                '字幕背景不透明度',
                s.subtitleBackgroundOpacity,
                0,
                1,
                controller.setSubtitleBackgroundOpacity,
              ),
              _slider(
                '字幕底部距离',
                s.subtitleBottomPadding,
                0,
                240,
                controller.setSubtitleBottomPadding,
                suffix: ' px',
              ),
            ],
          ),
        ],
        SettingsCategory.sponsorBlock => [
          SettingsSection(
            title: '空降助手',
            children: [
              _hint(
                '开启后向第三方 bsbsb.top 查询当前视频片段，不传账号。默认手动提示并选中全部类别，也可关闭或改为自动跳过。',
              ),
              _choices('工作模式', s.sponsorBlockMode, const {
                SponsorBlockMode.disabled: '关闭',
                SponsorBlockMode.manual: '手动提示',
                SponsorBlockMode.automatic: '自动跳过',
              }, controller.setSponsorBlockMode),
              SponsorBlockServerSetting(
                serverUrl: s.sponsorBlockServerUrl,
                contentPadding: EdgeInsets.zero,
                onChanged: (value) =>
                    _save(() => controller.setSponsorBlockServerUrl(value)),
              ),
              _slider(
                '跳过按钮底部距离',
                s.sponsorBlockBottomPadding,
                0,
                240,
                controller.setSponsorBlockBottomPadding,
                suffix: ' px',
              ),
              Wrap(
                spacing: SettingsLayout.optionGap,
                runSpacing: SettingsLayout.optionGap,
                children: [
                  for (final entry in const {
                    'sponsor': '赞助广告',
                    'intro': '片头',
                    'outro': '片尾',
                    'selfpromo': '自我推广',
                    'interaction': '互动提醒',
                    'preview': '预告',
                  }.entries)
                    FilterChip(
                      label: Text(entry.value),
                      selected: s.sponsorBlockCategories.contains(entry.key),
                      onSelected: (selected) => _save(
                        () => controller.setSponsorBlockCategories(
                          selected
                              ? [...s.sponsorBlockCategories, entry.key]
                              : s.sponsorBlockCategories
                                    .where((v) => v != entry.key)
                                    .toList(),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
        SettingsCategory.about => [
          SettingsSection(
            title: '关于',
            children: [
              _toggle(
                '检查预发布更新',
                s.checkPrereleaseUpdates,
                controller.setCheckPrereleaseUpdates,
                '开启后，手动和自动检查更新都会包含预发布版本（pre-release）。',
              ),
              const _AboutSettingsContent(),
              const SizedBox(height: 12),
              ..._usageNotice,
            ],
          ),
        ],
      };

  // ---------------------------------------------------------------- 外观

  List<Widget> _appearanceSections(
    AppSettings s,
    SettingsController controller,
  ) => [
    SettingsSection(
      title: '外观与主题',
      children: [
        AppIconSettings(value: s.appIcon),
        _choices('应用主题', s.theme, const {
          AppThemePreference.system: '跟随系统',
          AppThemePreference.light: '浅色',
          AppThemePreference.dark: '深色',
        }, controller.setTheme),
        _choices(
          '玻璃效果',
          s.glassIntensity,
          const {
            GlassIntensityPreference.full: '完整',
            GlassIntensityPreference.subtle: '轻量',
            GlassIntensityPreference.off: '关闭',
          },
          controller.setGlassIntensity,
          hint: '完整：跟随设备性能自动选择材质档位；轻量：只用模糊与色调，不跑着色器；关闭：导航改用普通材质。修改后立即生效。',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _choices('界面字体', s.font, const {
              AppFontPreference.douyinSans: '抖音美好体',
              AppFontPreference.harmonyOsSans: 'HarmonyOS Sans',
              AppFontPreference.system: '系统默认',
            }, controller.setFont),
            SystemFontPicker(
              family: s.font == AppFontPreference.installed
                  ? s.systemFontFamily
                  : null,
              onSelected: (family) =>
                  _save(() => controller.setSystemFont(family)),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Text(
                '字体预览：哔哩哔哩 BiliSail（哔帆） · Aa 0123456789',
                style: TextStyle(fontFamily: s.fontFamily),
              ),
            ),
          ],
        ),
        _choices(
          '界面缩放',
          s.interfaceScale,
          {
            for (final scale in InterfaceScalePreference.values)
              scale: scale.percent == null ? '自动' : '${scale.percent}%',
          },
          controller.setInterfaceScale,
          hint: '自动跟随桌面或系统缩放。手动倍率基于平台原有的界面大小。',
        ),
      ],
    ),
    SettingsSection(
      title: '页面与导航',
      children: [
        _choices(
          '应用方向',
          s.orientation,
          const {
            AppOrientationPreference.automatic: '自动',
            AppOrientationPreference.portrait: '竖屏',
            AppOrientationPreference.landscape: '横屏',
          },
          controller.setOrientation,
          hint: '自动：窄屏移动设备浏览时保持竖屏，其他设备按系统方向或窗口尺寸自适应；竖屏或横屏：固定普通页面方向。播放全屏始终按视频方向自动选择。',
        ),
        _choices(
          '页面导航模式',
          s.navigationMode,
          const {
            WorkspaceNavigationMode.singlePage: '单标签页',
            WorkspaceNavigationMode.dualTabs: '双标签页',
            WorkspaceNavigationMode.multipleTabs: '多标签页',
          },
          controller.setNavigationMode,
          hint: 'Android 和 iOS 默认单标签页，其他平台默认双标签页。单标签页按访问顺序返回，回到播放页时保留状态。双标签页在 Windows 和 macOS 使用独立播放窗口，在 Android 和 iOS 应用内切换浏览与播放。多标签页可保留多个页面。切换模式保留未关闭页面。macOS 切换到双标签页后需重启应用。',
          footer: s.navigationMode == WorkspaceNavigationMode.multipleTabs
              ? _closeTabOptions(s, controller)
              : null,
        ),
        _choices(
          '导航栏模式',
          s.navigationBarMode,
          const {
            NavigationBarMode.automatic: '自动',
            NavigationBarMode.bottom: '底栏',
            NavigationBarMode.sidebar: '侧边栏',
          },
          controller.setNavigationBarMode,
          hint: '自动模式根据窗口宽度切换底栏和侧边栏；也可固定使用底栏或侧边栏。',
        ),
        _toggle(
          '显示精选入口',
          s.showFeaturedNavigation,
          controller.setShowFeaturedNavigation,
          '在底栏和侧边栏显示精选入口。',
        ),
        _toggle(
          '显示动态入口',
          s.showDynamicNavigation,
          controller.setShowDynamicNavigation,
          '在底栏和侧边栏显示动态入口。',
        ),
        _choices(
          '侧栏样式',
          s.sidebarStyle,
          const {
            SidebarStyle.automatic: '随窗口宽度',
            SidebarStyle.expanded: '完整侧栏',
            SidebarStyle.compact: '图标文字上下',
          },
          controller.setSidebarStyle,
          hint: '随窗口宽度模式按下方阈值展开。左上角可收放侧栏，移动端横屏时仅在侧栏已收起时显示展开按钮。',
        ),
        _choices(
          '动态页默认标签',
          s.defaultDynamicTab,
          const {
            DynamicPageTab.dynamic: '动态',
            DynamicPageTab.videoDynamic: '视频动态',
          },
          controller.setDefaultDynamicTab,
          hint: '首次进入动态页时打开所选标签，本次运行内保留手动切换；修改此设置后，下次进入动态页生效。',
        ),
        if (defaultTargetPlatform == TargetPlatform.android)
          _toggle(
            '预测式返回动画',
            s.predictiveBackEnabled,
            controller.setPredictiveBackEnabled,
            '返回手势时预览上一页，仅底栏布局生效；关闭后仍可正常返回。',
          ),
      ],
    ),
    SettingsSection(
      title: '卡片与布局',
      children: [
        for (final (group, label, description) in const [
          (CardCoverGroup.home, '首页卡片封面比例', '用于首页各子标签、直播和搜索结果中的视频卡与直播卡。'),
          (CardCoverGroup.videoDynamic, '动态卡片封面比例', '用于「视频动态」的视频卡网格。'),
          (
            CardCoverGroup.mine,
            '我的卡片封面比例',
            '用于稍后再看、我的收藏、历史记录，以及个人空间和 UP 主空间收藏夹里的视频。',
          ),
        ])
          _choices(
            label,
            s.responsiveLayout.cardCoverRatioFor(group),
            const {
              CardCoverRatio.widescreen: '16:9',
              CardCoverRatio.standard: '4:3',
            },
            (ratio) => controller.setCardCoverRatio(group, ratio),
            hint: description,
          ),
        const SizedBox(height: 4),
        ResponsiveLayoutSettingsControls(
          settings: s.responsiveLayout,
          onVideoGridChanged: controller.setVideoGridMinWidths,
          onNavigationChanged: controller.setNavigationBreakpoints,
          onPlaybackChanged: controller.setPlaybackSideBySideWidth,
        ),
        _slider(
          '播放页右侧栏宽度',
          s.responsiveLayout.playbackSidebarWidth,
          ResponsiveLayoutSettings.minPlaybackSidebarWidth,
          ResponsiveLayoutSettings.maxPlaybackSidebarWidth,
          controller.setPlaybackSidebarWidth,
          suffix: ' 逻辑像素',
          divisions:
              (ResponsiveLayoutSettings.maxPlaybackSidebarWidth -
                  ResponsiveLayoutSettings.minPlaybackSidebarWidth) ~/
              10,
          hint: '视频、影视、直播和课程的左右布局共用，默认 380。窗口较窄时会为播放器保留空间。',
        ),
        for (final (page, label) in const [
          (PlaybackSplitPage.video, '视频页左右布局样式'),
          (PlaybackSplitPage.pgc, '番剧页左右布局样式'),
          (PlaybackSplitPage.course, '课程页左右布局样式'),
          (PlaybackSplitPage.live, '直播页左右布局样式'),
        ])
          _choices(
            label,
            s.responsiveLayout.playbackSplitStyleFor(page),
            const {
              PlaybackSplitStyle.automatic: '自动',
              PlaybackSplitStyle.right: '信息在右侧',
              PlaybackSplitStyle.below: '信息在下方',
            },
            (style) => controller.setPlaybackSplitStyle(page, style),
            hint: page == PlaybackSplitPage.live
                ? '进入左右布局后，自动模式会在画面上下留白足够时将信息放到画面下方。'
                : null,
          ),
      ],
    ),
    SettingsSection(
      title: '滚动与动效',
      children: [
        _choices(
          '滚动动画',
          s.wheelScrollAnimation,
          const {
            WheelScrollAnimation.spring: '原有弹簧',
            WheelScrollAnimation.chromium: 'Chromium 平滑',
            WheelScrollAnimation.multiplatform: '多平台平滑',
          },
          controller.setWheelScrollAnimation,
          hint: '用于桌面鼠标滚轮，切换时保留当前滚动位置。',
        ),
        if (s.wheelScrollAnimation == WheelScrollAnimation.chromium)
          _choices('Chromium 动画类型', s.chromiumScrollCurve, const {
            ChromiumScrollCurve.easeInOut: 'EaseInOut',
            ChromiumScrollCurve.impulse: 'Impulse',
          }, controller.setChromiumScrollCurve),
        if (s.wheelScrollAnimation == WheelScrollAnimation.multiplatform)
          _hint('smooth_scroll_multiplatform：基础时长 380 毫秒、距离 2 倍；下方倍率在此基础上调整。'),
        _slider(
          '滚动距离倍率',
          s.wheelScrollDistanceMultiplier,
          .25,
          4,
          controller.setWheelScrollDistanceMultiplier,
          suffix: '×',
          divisions: 75,
        ),
        if (s.wheelScrollAnimation != WheelScrollAnimation.spring)
          _slider(
            '动画时长倍率',
            s.wheelScrollDurationMultiplier,
            .25,
            3,
            controller.setWheelScrollDurationMultiplier,
            suffix: '×',
            hint: '默认倍率 1.30；1.00 为原始动画时长。数值越大，过渡越舒缓。只影响鼠标滚轮。',
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('reset-wheel-scroll-parameters'),
            onPressed:
                s.chromiumScrollCurve == ChromiumScrollCurve.easeInOut &&
                    s.wheelScrollDistanceMultiplier == 1 &&
                    s.wheelScrollDurationMultiplier ==
                        defaultWheelScrollDurationMultiplier
                ? null
                : () => _save(controller.resetWheelScrollParameters),
            child: const Text('恢复默认滚动参数'),
          ),
        ),
        if (s.wheelScrollAnimation == WheelScrollAnimation.spring) ...[
          _slider(
            '滚轮阻尼比',
            s.wheelDampingRatio,
            .5,
            2,
            controller.setWheelDampingRatio,
            hint: '用于原有弹簧动画，释放滑块后生效，默认 1.30。小于 1 更有弹性，大于 1 收尾更缓和。',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('reset-wheel-damping-ratio'),
              onPressed: s.wheelDampingRatio == 1.3
                  ? null
                  : () => _save(() => controller.setWheelDampingRatio(1.3)),
              child: const Text('恢复默认阻尼比'),
            ),
          ),
        ],
      ],
    ),
  ];

  /// 多标签页模式下的关闭手势。作为「页面导航模式」的从属设置紧跟在选项
  /// 之后，模式切回单／双标签时整块消失。
  Widget _closeTabOptions(AppSettings s, SettingsController controller) =>
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('关闭标签页（可多选）', style: SettingsLayout.itemTitle(context)),
            const SizedBox(height: 8),
            Wrap(
              spacing: SettingsLayout.optionGap,
              runSpacing: SettingsLayout.optionGap,
              children: [
                for (final (label, selected, save) in [
                  (
                    '鼠标中键',
                    s.closeTabOnMiddleClick,
                    controller.setCloseTabOnMiddleClick,
                  ),
                  (
                    '鼠标右键',
                    s.closeTabOnRightClick,
                    controller.setCloseTabOnRightClick,
                  ),
                  (
                    '鼠标双击',
                    s.closeTabOnDoubleClick,
                    controller.setCloseTabOnDoubleClick,
                  ),
                ])
                  FilterChip(
                    label: Text(label),
                    selected: selected,
                    onSelected: (value) => _save(() => save(value)),
                  ),
              ],
            ),
            _hint('使用所选方式点击顶部标签页即可关闭该页；固定标签页无法关闭。'),
          ],
        ),
      );

  // ---------------------------------------------------------------- 播放

  List<Widget> _playbackSections(
    AppSettings s,
    SettingsController controller,
  ) => [
    SettingsSection(
      title: '手势与控件',
      children: [
        _toggle(
          '双指缩小视频',
          s.playerShrinkVideo,
          (v) => controller.update((c) => c.copyWith(playerShrinkVideo: v)),
          '双指缩放和移动画面，允许缩小至 0.75 倍，最大放大至 2 倍',
        ),
        _toggle(
          '中部滑动切换全屏',
          s.playerFullscreenGesture,
          (v) =>
              controller.update((c) => c.copyWith(playerFullscreenGesture: v)),
          '触摸视频中间三分之一区域，上滑进入全屏，下滑退出',
        ),
        _toggle(
          '全屏手势反向',
          s.playerFullscreenGestureReverse,
          (v) => controller.update(
            (c) => c.copyWith(playerFullscreenGestureReverse: v),
          ),
          '开启后中部下滑进入全屏，上滑退出',
        ),
        _toggle(
          '滑动调节亮度和音量',
          s.fullscreenSwipeControls,
          controller.setFullscreenSwipeControls,
          '普通和全屏画面均可用，触摸左侧三分之一调亮度，右侧三分之一调音量',
        ),
        if (SystemMediaVolume.isSupported)
          _choices('右侧滑动调节', s.swipeVolumeTarget, const {
            SwipeVolumeTarget.system: '系统音量',
            SwipeVolumeTarget.player: '应用内播放音量',
          }, controller.setSwipeVolumeTarget),
        PlayerControlsModeSetting(
          value: s.playerControlsMode,
          onChanged: (mode) =>
              unawaited(_save(() => controller.setPlayerControlsMode(mode))),
        ),
        _slider(
          '精选／上下滑背景不透明度',
          s.featuredOverlayBackgroundOpacity,
          0,
          100,
          controller.setFeaturedOverlayBackgroundOpacity,
          suffix: '%',
          fractionDigits: 0,
        ),
        _toggle(
          '隐藏控件时显示底部进度条',
          s.showCollapsedProgress,
          controller.setShowCollapsedProgress,
          '视频和影视播放时，在画面底部显示细进度条',
        ),
        _toggle(
          '进入播放页默认显示评论区',
          s.defaultShowComments,
          controller.setDefaultShowComments,
          '打开视频、影视或课程时优先显示评论区，关闭时默认显示简介',
        ),
        _toggle(
          '自动收起播放页侧边栏',
          s.autoCollapsePlaybackSidebar,
          controller.setAutoCollapsePlaybackSidebar,
          '进入播放页时默认收起右侧或画面下方的信息，可手动展开',
        ),
      ],
    ),
    SettingsSection(
      title: '播放行为',
      children: [
        _toggle(
          '自动播放',
          s.autoPlay,
          controller.setAutoPlay,
          '打开普通点播内容后开始播放。进入新直播间时会自动起播',
        ),
        _toggle(
          '精选／上下滑自动播放',
          s.featuredAutoPlay,
          controller.setFeaturedAutoPlay,
          '在精选和上下滑观看中，打开或切换到新视频时自动播放',
        ),
        _toggle(
          '自动跳过官方片头／片尾',
          s.autoSkipPgcIntroOutro,
          controller.setAutoSkipPgcIntroOutro,
          '适用于番剧、国创和剧集，使用 B站提供的区间。空降助手自动跳过片头／片尾时也优先使用官方区间，缺失时使用空降数据。',
        ),
        _toggle(
          '后台播放',
          s.backgroundPlayback,
          controller.setBackgroundPlayback,
          '默认关闭。开启后移动端切到后台继续播放，关闭时切到后台自动暂停，回到前台需手动继续',
        ),
        _toggle(
          '卡片悬停播放',
          s.videoCardHoverPlayback,
          controller.setVideoCardHoverPlayback,
          '鼠标停留在视频卡或直播卡上时静音播放预览，关闭可减少资源和流量占用',
        ),
        PlaybackCacheSettingsTile(
          value: s.playbackCache,
          save: (value) => _save(
            () => controller.update(
              (current) => current.copyWith(playbackCache: value),
            ),
          ),
        ),
        _toggle(
          '高能进度条',
          s.highEnergyProgressEnabled,
          controller.setHighEnergyProgressEnabled,
          '显示视频热度曲线；有章节时优先显示章节',
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('播放模式'),
          subtitle: const Text('列表循环按分 P、播放队列、合集或当前影视分组的原始顺序播放。精选页始终单集循环。'),
          trailing: DropdownButton<PlaybackMode>(
            value: s.playbackMode,
            items: [
              for (final mode in PlaybackMode.values)
                DropdownMenuItem(value: mode, child: Text(mode.label)),
            ],
            onChanged: (mode) {
              if (mode != null) {
                unawaited(_save(() => controller.setPlaybackMode(mode)));
              }
            },
          ),
        ),
        _toggle(
          '连续播放相关视频',
          s.continuousRelatedPlayback,
          controller.setContinuousRelatedPlayback,
          '连续播放模式下，分 P／合集播完后继续播放相关视频；播放队列和影视仍在末尾停止',
        ),
        _toggle(
          '允许多个标签页同时播放',
          s.allowConcurrentPlayback,
          s.navigationMode == WorkspaceNavigationMode.multipleTabs
              ? controller.setAllowConcurrentPlayback
              : null,
          '仅在多标签页模式下生效；关闭后切换播放标签会暂停其他标签',
        ),
        _toggle(
          '记住播放进度',
          s.resumePlayback,
          controller.setResumePlayback,
          '优先从本地记录继续观看，没有本地记录时使用云端进度',
        ),
      ],
    ),
    SettingsSection(
      title: '画质与音频',
      children: [
        _choices(
          '视频默认清晰度',
          s.preferredQuality,
          videoQualityOptions,
          controller.setPreferredQuality,
          hint: '按接口返回的可用清晰度选择；权限和片源限制仍适用',
        ),
        _choices(
          '直播默认清晰度',
          s.preferredLiveQuality,
          AppSettings.liveQualityOptions,
          controller.setPreferredLiveQuality,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('直播流偏好'),
          subtitle: Text('${s.liveStreamPreference.label}；可在直播播放页选择并记住组合'),
          trailing: s.liveStreamPreference.isAutomatic
              ? null
              : TextButton(
                  onPressed: () => _save(
                    () => controller.setLiveStreamPreference(
                      LiveStreamPreference.automatic,
                    ),
                  ),
                  child: const Text('恢复自动'),
                ),
        ),
        _hint('用于新打开的直播间；自动由服务端选择清晰度，权限和直播源限制仍适用。当前直播间的手动选择保持不变。'),
        if (defaultTargetPlatform == TargetPlatform.android) ...[
          _choices(
            '音频输出',
            s.androidAudioOutput.driver,
            {
              for (final driver in AndroidAudioDriver.values)
                driver: driver.label,
            },
            (driver) => controller.update(
              (c) => c.copyWith(
                androidAudioOutput: c.androidAudioOutput.copyWith(
                  driver: driver,
                ),
              ),
            ),
            hint: s.androidAudioOutput.driverHint,
          ),
          _choices(
            '音频性能模式',
            s.androidAudioOutput.mode,
            {
              for (final mode in AndroidAudioPerformanceMode.values)
                mode: mode.label,
            },
            (mode) => controller.update(
              (c) => c.copyWith(
                androidAudioOutput: c.androidAudioOutput.copyWith(mode: mode),
              ),
            ),
            hint: s.androidAudioOutput.modeHint,
          ),
        ],
        PlaybackRateOptionsSetting(
          rates: s.playbackRates,
          onChanged: controller.setPlaybackRates,
        ),
        _choices(
          '默认播放倍速',
          s.defaultPlaybackRate,
          {for (final rate in s.playbackRates) rate: '${rate}x'},
          controller.setDefaultPlaybackRate,
          hint: '启动时使用默认倍速；关闭倍速记忆后，每个新视频、分 P 和剧集都使用此倍速',
        ),
        _toggle(
          '记忆播放倍速',
          s.rememberPlaybackRate,
          controller.setRememberPlaybackRate,
          '开启后，本次运行中的后续视频继承最近手动选择的倍速；重启应用使用默认倍速',
        ),
        _toggle(
          '全局音量记忆',
          s.rememberVolumeGlobally,
          controller.setRememberVolumeGlobally,
          '开启后忽略默认音量，记住最近使用的音量，重启应用后继续使用',
        ),
        _slider(
          '默认音量',
          s.defaultVolume,
          0,
          100,
          controller.setDefaultVolume,
          suffix: '%',
          continuous: true,
          enabled: !s.rememberVolumeGlobally,
          hint: s.rememberVolumeGlobally
              ? '全局音量记忆已开启，默认音量暂不生效；关闭后，应用下次启动使用默认音量'
              : '启动时使用默认音量；播放页修改后，本次运行中的后续播放继承修改后的音量',
        ),
      ],
    ),
    SettingsSection(
      title: 'CDN 线路',
      children: [
        CdnSettingsTile(preference: s.mediaCdn),
        _hint(
          '自动沿用接口调度；运营商偏好优先使用返回线路，也可选择具体 CDN 节点。连接失败时尝试原始备用地址。\n适用于视频、影视、课程和悬停预览，下次加载播放源时生效。',
        ),
      ],
    ),
    SettingsSection(
      title: '视频编解码',
      children: [
        _choices(
          '视频解码方式',
          s.videoDecoding,
          const {
            VideoDecodingPreference.software: '软件解码',
            VideoDecodingPreference.automatic: '硬件解码（优先）',
          },
          controller.setVideoDecoding,
          hint: s.videoDecoding == VideoDecodingPreference.automatic
              ? '优先使用硬件解码，不支持当前编码时回退软件解码。'
              : '使用 media_kit 进行软件解码，可能增加 CPU 占用和耗电。',
        ),
        if (defaultTargetPlatform == TargetPlatform.android)
          _choices(
            'Android 视频输出',
            s.androidVideoOutput,
            const {
              AndroidVideoOutputPreference.renderedTexture: '兼容渲染（默认）',
              AndroidVideoOutputPreference.directTexture: '解码直出纹理（实验）',
            },
            controller.setAndroidVideoOutput,
            enabled: s.videoDecoding == VideoDecodingPreference.automatic,
            hint: s.videoDecoding == VideoDecodingPreference.software
                ? '软件解码使用兼容渲染；切回硬件解码后恢复已保存的输出偏好。'
                : '保留弹幕、字幕和控件。解码直出需要设备硬解支持；HDR／杜比视界自动使用兼容渲染，其他画面异常时也可切回。',
          ),
        _hint('解码设置适用于视频、影视、直播、课程、离线播放和悬停预览，下次打开或重新加载播放源时生效。'),
        _choices(
          '优先视频编码',
          s.preferredVideoCodec,
          const {
            VideoCodecPreference.h264: 'H.264 / AVC（默认）',
            VideoCodecPreference.hevc: 'H.265 / HEVC',
            VideoCodecPreference.av1: 'AV1',
            VideoCodecPreference.dolbyVision: '杜比视界 / dvh1',
          },
          controller.setPreferredVideoCodec,
          hint: '用于视频和影视：先选择可用清晰度，再选择编码。直播在播放页独立选择协议、格式与编码；杜比实际显示效果取决于设备和输出。',
        ),
        _choices(
          '优先音质',
          s.preferredAudioQuality,
          {
            for (final quality in AudioQualityPreference.values)
              quality: quality.label,
          },
          controller.setPreferredAudioQuality,
          hint: '适用于视频和影视；优先所选音质，缺少时回退到普通 AAC。下次加载播放源时生效。',
        ),
      ],
    ),
  ];
}

final class _AboutSettingsContent extends ConsumerWidget {
  const _AboutSettingsContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(installedAppVersionProvider);
    final update = ref.watch(appUpdateControllerProvider);
    final controller = ref.read(appUpdateControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('一个专注观看体验的跨平台 Bilibili 第三方客户端'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('BiliSail（哔帆）'),
          subtitle: Text(
            version.value?.label ?? (version.hasError ? '版本信息暂不可用' : '正在读取版本…'),
          ),
          onTap: () => showAboutDialog(
            context: context,
            applicationName: 'BiliSail（哔帆）',
            applicationVersion: version.value?.label ?? '',
            children: const [
              Text('一个专注观看体验的跨平台 Bilibili 第三方客户端'),
              SizedBox(height: 12),
              ..._usageNotice,
            ],
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('GitHub'),
          subtitle: Text(AppUpdateLinks.repository.toString()),
          trailing: const Icon(Icons.open_in_new),
          onTap: () async {
            final opened = await controller.openRepository();
            if (!opened && context.mounted) {
              showAppNotice(context, '无法打开浏览器，请复制 GitHub 地址访问');
            }
          },
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: update.checking
              ? null
              : () => unawaited(controller.checkManually()),
          icon: update.checking
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.system_update_alt),
          label: Text(update.checking ? '正在检查更新…' : '检查更新'),
        ),
        const SizedBox(height: 8),
        const Text('每天首次打开应用时会自动检查更新，每个新版本（含构建号）仅自动提醒一次。'),
        if (update.message case final message?) ...[
          const SizedBox(height: 8),
          Text(message),
        ],
      ],
    );
  }
}

/// 滑块设置项：标题与当前值在同一行两端对齐，滑块轨道与标题左对齐。
///
/// 旧实现把「标题 · 数值」放进一句文本，数值随标题长度左右浮动，滑块又自带
/// 一段水平内边距，三者起点各不相同；现在标题固定左对齐、数值固定右对齐，
/// 一列滑块可以直接纵向扫读。
final class _SettingSlider extends StatefulWidget {
  const _SettingSlider({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.suffix,
    required this.save,
    this.continuous = false,
    this.enabled = true,
    this.divisions,
    this.fractionDigits,
    this.hint,
  });
  final String title, suffix;
  final double value, min, max;
  final Future<void> Function(double) save;
  final bool continuous;
  final bool enabled;
  final int? divisions;
  final int? fractionDigits;
  final String? hint;

  @override
  State<_SettingSlider> createState() => _SettingSliderState();
}

final class _SettingSliderState extends State<_SettingSlider> {
  double? _draft;
  @override
  Widget build(BuildContext context) {
    final value = (_draft ?? widget.value).clamp(widget.min, widget.max);
    final fractionDigits = widget.fractionDigits ?? (value < 4 ? 2 : 0);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: SettingsLayout.itemTitle(context),
                  maxLines: 2,
                ),
              ),
              const SizedBox(width: 12),
              // 等宽数字：拖动滑块时数值不会因为位数变化左右跳动。
              Text(
                '${value.toStringAsFixed(fractionDigits)}${widget.suffix}',
                style: SettingsLayout.itemTitle(
                  context,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
          Slider(
            value: value,
            min: widget.min,
            max: widget.max,
            divisions: widget.continuous
                ? null
                : widget.divisions ??
                      ((widget.max - widget.min) * (widget.max <= 3 ? 20 : 1))
                          .round(),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
            onChanged: widget.enabled
                ? (v) => setState(() => _draft = v)
                : null,
            onChangeEnd: widget.enabled
                ? (v) async {
                    await widget.save(v);
                    if (mounted) setState(() => _draft = null);
                  }
                : null,
          ),
          if (widget.hint case final hint?) SettingsHint(hint),
        ],
      ),
    );
  }
}
