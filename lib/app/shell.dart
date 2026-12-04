import 'dart:async';
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:bili_player/bili_player.dart' show PlaybackPhase;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/presentation/motion_preferences.dart';
import '../core/platform/window_caption.dart';
import '../core/platform/vibration_manager.dart';
import '../core/platform/window_size_policy.dart';
import '../features/feed/domain/home_channel.dart';
import '../features/playback/application/playback_manager.dart';
import '../features/playback/presentation/playback_snapshot_builder.dart';
import '../features/search/presentation/search_category_bar.dart';
import '../features/search/presentation/search_discovery_page.dart';
import '../core/presentation/workspace_activity.dart';
import '../core/presentation/mobile_playback_status_bar.dart';
import '../core/presentation/debug_tools_entry.dart';
import '../core/presentation/page_back_scope.dart';
import '../core/presentation/predictive_back_region.dart';
import '../core/presentation/history_back_region.dart';
import 'workspace_tabs.dart';
import 'workspace_navigation.dart';
import 'workspace_back_presentation.dart';
import 'platform_defaults.dart';
import '../core/input/input_stroke.dart';
import '../core/input/shortcut_dispatcher.dart';
import '../core/presentation/input_scope.dart';
import 'shortcut_coordinator.dart';
import '../features/settings/domain/shortcut_settings.dart';
import '../features/settings/domain/settings_category.dart';
import '../features/settings/domain/app_settings.dart';
import '../shared/ui/smooth_scroll_behavior.dart';
import '../shared/ui/bili_icons.dart';
import '../shared/ui/edge_fade.dart';
import '../shared/ui/bottom_navigation_inset.dart';
import '../shared/ui/bottom_navigation_scroll_region.dart';
import '../shared/ui/scroll_top_scope.dart';
import '../shared/ui/shortcut_hint.dart';
import '../shared/ui/app_notice.dart';
import '../shared/ui/featured_navigation_scope.dart';
import '../shared/ui/featured_selection_scope.dart';
import '../shared/ui/playback_navigation.dart';
import '../shared/ui/workspace_link.dart';
import '../shared/ui/app_dialog.dart';
import '../shared/ui/paging_tab_strip.dart';
import '../shared/ui/page_tab_style.dart';
import '../shared/ui/page_toolbar.dart';
import '../shared/ui/retained_tab_view.dart';
import '../shared/ui/scroll_collapsing_header.dart';
import '../shared/ui/app_alert_dialog.dart';

typedef WorkspacePageBuilder = Widget Function(
  BuildContext context,
  WorkspaceTab tab,
);
typedef WorkspacePageScopeBuilder = Widget Function(
  WorkspaceTab tab,
  Widget child,
  ValueChanged<String> openContentLink,
);
typedef DragRegionBuilder = Widget Function(BuildContext context, Widget child);
typedef WorkspaceWindowBuilder = Widget Function(
  BuildContext context, {
  required Widget child,
  required Widget? playback,
  required bool keepPlaybackMounted,
  required Object? activationToken,
  required VoidCallback onClose,
  required VoidCallback onBack,
  required VoidCallback onHome,
  required ValueChanged<Object> onError,
});

/// The preferred player in a two-window workspace and its retained fallback.
class WorkspacePlaybackSelection extends InheritedWidget {
  const WorkspacePlaybackSelection({
    super.key,
    required this.tabId,
    this.fallbackTabId,
    required super.child,
  });
  final String? tabId;
  final String? fallbackTabId;
  static WorkspacePlaybackSelection? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspacePlaybackSelection>();
  static String? of(BuildContext context) => maybeOf(context)?.tabId;
  @override
  bool updateShouldNotify(WorkspacePlaybackSelection oldWidget) =>
      oldWidget.tabId != tabId || oldWidget.fallbackTabId != fallbackTabId;
}

/// Navigation within an existing playback page preserves the selected tab.
final class WorkspacePageNavigation extends InheritedWidget {
  const WorkspacePageNavigation({
    super.key,
    required this.navigate,
    this.location,
    this.updateTitle,
    this.back,
    required super.child,
  });

  final ValueChanged<Uri> navigate;
  final Uri? location;
  final ValueChanged<String>? updateTitle;

  /// 工作区级返回（等价于页头返回键）。页面自带标题栏时可以把它放进标题行，
  /// 外壳就不会再单独渲染一行返回键；没有可返回的历史时为 null。
  final VoidCallback? back;

  static WorkspacePageNavigation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspacePageNavigation>();

  /// 只比较 [location]。
  ///
  /// 两个回调都是 per-build 的闭包（不是方法 tear-off），每次都新建，比较它们的结果
  /// 永远是“已变化”；而外壳在标签切换、页内返回态、播放标题更新时都会 setState，
  /// 于是每个依赖此作用域的页面都会跟着重建。闭包实际只捕获自己所属视图的位置，
  /// 位置不变时新旧闭包等价（`expectedLocation` 相同），所以位置才是真正的通知条件。
  @override
  bool updateShouldNotify(WorkspacePageNavigation oldWidget) =>
      location != oldWidget.location;
}

/// Builds shell navigation inside a page's own provider scope.
final class WorkspacePageHeader extends InheritedWidget {
  const WorkspacePageHeader({
    super.key,
    required this.builder,
    required super.child,
  });

  final WidgetBuilder builder;

  static Widget wrap(BuildContext context, Widget page) {
    final header = context
        .dependOnInheritedWidgetOfExactType<WorkspacePageHeader>();
    return header == null ? page : _withHeader(header.builder(context), page);
  }

  static Widget _withHeader(Widget header, Widget page) => LayoutBuilder(
    builder: (context, constraints) => Column(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: ClipRect(
            child: OverflowBox(
              // Keep the search field laid out when the keyboard leaves less
              // room than the header and its category bar normally need.
              alignment: Alignment.topCenter,
              maxHeight: double.infinity,
              fit: OverflowBoxFit.deferToChild,
              child: header,
            ),
          ),
        ),
        Expanded(child: page),
      ],
    ),
  );

  @override
  bool updateShouldNotify(WorkspacePageHeader oldWidget) =>
      builder != oldWidget.builder;
}

final class BiliAppShell extends StatefulWidget {
  const BiliAppShell({
    super.key,
    required this.location,
    required this.child,
    this.accountBuilder,
    this.pageBuilder,
    this.pageScopeBuilder,
    this.playbackManager,
    this.windowControlsBuilder,
    this.dragRegionBuilder,
    this.shortcuts = const ShortcutSettings.defaults(),
    this.appIcon = AppIconPreference.bilisail,
    this.navigationMode,
    this.glassIntensity = GlassIntensityPreference.full,
    this.predictiveBackEnabled = true,
    this.closeTabOnMiddleClick = false,
    this.closeTabOnRightClick = false,
    this.closeTabOnDoubleClick = false,
    this.sidebarStyle = AppSettings.defaultSidebarStyle,
    this.navigationBarBreakpoint = 600,
    this.sidebarExpandedWidth = 1600,
    this.navigationBarMode = NavigationBarMode.automatic,
    this.showFeaturedNavigation = true,
    this.showDynamicNavigation = true,
    this.sidebarCollapsed,
    this.defaultDynamicTab = DynamicPageTab.dynamic,
    this.onSidebarCollapsedChanged,
    this.accountIdentity,
    this.playbackWindowBuilder,
    this.onActivateBrowser,
    this.onExitRequested,
    this.debugTools,
  });
  final ShortcutSettings shortcuts;
  final AppIconPreference appIcon;
  final WorkspaceNavigationMode? navigationMode;
  final GlassIntensityPreference glassIntensity;
  final bool predictiveBackEnabled;
  final bool closeTabOnMiddleClick;
  final bool closeTabOnRightClick;
  final bool closeTabOnDoubleClick;
  final SidebarStyle sidebarStyle;
  final int navigationBarBreakpoint;
  final int sidebarExpandedWidth;
  final NavigationBarMode navigationBarMode;
  final bool showFeaturedNavigation;
  final bool showDynamicNavigation;
  final bool? sidebarCollapsed;
  final DynamicPageTab defaultDynamicTab;
  final ValueChanged<bool>? onSidebarCollapsedChanged;
  final Object? accountIdentity;
  final WorkspaceWindowBuilder? playbackWindowBuilder;
  final VoidCallback? onActivateBrowser;
  final Future<void> Function()? onExitRequested;

  /// 调试构建才有值；release 下为 null，导航入口不会出现。
  final DebugToolsEntry? debugTools;
  final String location;
  final Widget child;
  final WidgetBuilder? accountBuilder;
  final WorkspacePageBuilder? pageBuilder;
  final WorkspacePageScopeBuilder? pageScopeBuilder;
  final PlaybackManager? playbackManager;
  final WidgetBuilder? windowControlsBuilder;
  final DragRegionBuilder? dragRegionBuilder;
  @override
  State<BiliAppShell> createState() => _BiliAppShellState();
}

/// 一帧工作区外壳：官方 `GlassScaffold` + 官方 `bottomBar` 槽位。
///
/// 之所以单独成为一个 StatefulWidget，是因为显隐状态要同时给 body（滚动判定）和
/// bottomBar（滑出动画）使用，而两者在 `GlassScaffold` 里是兄弟节点，只能由共同
/// 祖先持有。放在这里而不是提到 `_BiliAppShellState`，是为了让每个工作区标签各自
/// 持有自己的显隐状态——切换标签不该把上一页的隐藏状态带过来。
final class _WorkspaceChrome extends StatefulWidget {
  const _WorkspaceChrome({
    required this.backgroundColor,
    required this.keyboardOpen,
    required this.floatingActionButton,
    required this.bottomBar,
    required this.builder,
  });

  final Color? backgroundColor;
  final bool keyboardOpen;
  final Widget? floatingActionButton;

  /// 为空表示本页不该有底部导航（播放、个人页等自有导航的页面）。
  final Widget? bottomBar;
  final Widget Function(BuildContext context, ValueNotifier<bool> visibility)
  builder;

  @override
  State<_WorkspaceChrome> createState() => _WorkspaceChromeState();
}

final class _WorkspaceChromeState extends State<_WorkspaceChrome> {
  /// 滚动判定写入、导航槽位读取。初值可见：新页面不应带着隐藏状态出现。
  final _visibility = ValueNotifier<bool>(true);

  @override
  void dispose() {
    _visibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bar = widget.bottomBar;
    final fab = widget.floatingActionButton;
    return GlassScaffold(
      backgroundColor: widget.backgroundColor,
      // 槽位里装的是 BottomNavigationSlot 而不是裸的 GlassTabBar，框架无法自己
      // 认出「原生标签栏」，会补一层底部渐隐。原生 UITabBar 不画这层底色，内容
      // 从胶囊下方滚过时保持清晰，所以这里显式关掉。
      bottomEdgeFade: false,
      // 背景是纯色，采样成纹理没有收益，只会多一层 GPU 图层和一个 Ticker。
      enableBackgroundSampling: false,
      // Scaffold 的 floatingActionButton 槽位在 GlassScaffold 里对应 bodyOverlays：
      // 它在 body 之上、导航之下，是官方留给浮动元素的位置。导航现在浮在内容上，
      // 按钮必须抬到胶囊以上，否则会压在玻璃面上。
      bodyOverlays: fab == null
          ? null
          : [
              Positioned(
                right: 16,
                bottom:
                    MediaQuery.paddingOf(context).bottom +
                    _BiliAppShellState._bottomNavigationHeight +
                    12,
                child: fab,
              ),
            ],
      bottomBar: bar == null
          ? null
          : BottomNavigationSlot(
              visibility: _visibility,
              keyboardOpen: widget.keyboardOpen,
              floatingGap: _BiliAppShellState._bottomNavigationGap,
              child: bar,
            ),
      // GlassScaffold 内部是 CupertinoPageScaffold，没有 Material 祖先；
      // 播放器叠层里的 Slider、InkWell 等 Material 组件需要它，否则直接抛
      // 「No Material widget found」。透明 Material 只补墨水宿主，不参与绘制。
      body: Material(
        type: MaterialType.transparency,
        child: widget.builder(context, _visibility),
      ),
    );
  }
}

final class _BiliAppShellState extends State<BiliAppShell>
    with WidgetsBindingObserver {
  /// 标签展开时的最大胶囊高度。内容从胶囊下方滚过（官方 extendBody 行为），
  /// 这个值只用于全局浮动按钮的避让。
  static const _bottomNavigationHeight = 60.0;

  /// 胶囊下沿与安全区底边之间保留的浮动间隙。
  static const _bottomNavigationGap = 8.0;

  /// 页面滚动内容需要避让的高度：胶囊标注态的最大高度（72）加浮动间隙。
  ///
  /// 胶囊高度随可用宽度和标签显隐在 34–72 之间变化，这里按上限预留，页面末尾
  /// 在最宽的情形下也不会被盖住；窄窗口只是末尾多出十几像素，不会影响阅读。
  static const _bottomNavigationReserve = 72.0 + _bottomNavigationGap;

  final _workspace = WorkspaceTabs();
  final _tabKeys = <(String, String, String), GlobalKey>{};
  final _pageKeys = <String, GlobalKey>{};
  final _viewStorage = <(String, String), PageStorageBucket>{};
  final _viewIds = <(String, String), String>{};
  int _nextViewId = 0;
  final _pageBack = <String, PageBackController>{};
  final _pagingProgress = <(String, bool), TabPagingProgress>{};
  final _featuredSelection = ValueNotifier(0);

  /// 当前可见列表是否离开顶部；底部导航的标签文字与右侧圆形按钮都由它驱动。
  final _scrollTop = ScrollTopState();
  final _lastChannels = <WorkspaceSection, HomeChannel>{};
  final _lastSections = <HomeChannel, String>{};
  SettingsCategory _lastSettingsCategory = SettingsCategory.appearance;
  bool _windowFailed = false;
  int _windowActivation = 0;
  bool _detachedPlaybackSelected = false;
  bool _exitConfirmationOpen = false;
  bool _localSidebarCollapsed = false;
  bool get _sidebarCollapsed =>
      widget.sidebarCollapsed ?? _localSidebarCollapsed;
  WorkspaceTab? _gestureSource, _gestureDestination;

  WorkspaceTab _frameTab(BuildContext context) =>
      WorkspaceFrameTab.maybeOf(context) ?? _displayTab;

  bool _frameShowsBack(BuildContext context) {
    final tab = _frameTab(context);
    // 设置页把工作区返回键放进自己的标题行（`WorkspacePageNavigation.back`），
    // 外壳不再为它多渲染一行 42dp 的返回条。
    if (tab.hasOwnNavigation || tab.isSettings) return false;
    return (_dualTabs || _singlePage) &&
        _canGoBack &&
        (!(tab.pinned && tab.isRoot) ||
            (tab.isMessages && _canReturnFromMessages) ||
            (_pageBack[tab.id]?.canGoBack ?? false));
  }

  bool get _android => Theme.of(context).platform == TargetPlatform.android;
  bool get _ios => Theme.of(context).platform == TargetPlatform.iOS;
  bool get _mobile => WindowSizePolicy.isMobile(Theme.of(context).platform);
  bool _compactLayout(double width) => WindowSizePolicy.compactLayout(
    mobile: _mobile,
    displaySize: WindowSizePolicy.displaySize(View.of(context)),
    availableWidth: width,
  );
  bool get _compactChannels => _compactLayout(_navigationWidth);
  double get _navigationWidth =>
      MediaQuery.sizeOf(context).width -
      MediaQuery.paddingOf(context).horizontal;
  List<WorkspaceSection> get _primarySections => [
    WorkspaceSection.home,
    if (widget.showFeaturedNavigation) WorkspaceSection.featured,
    if (widget.showDynamicNavigation) WorkspaceSection.dynamic,
    if (!_compactChannels) WorkspaceSection.live,
    WorkspaceSection.mine,
  ];

  /// 底栏只列一级入口。设置是二级页面，入口留在「我的」和桌面侧栏。
  List<WorkspaceSection> get _bottomSections => [..._primarySections];

  void _openDebugTools(DebugToolsEntry tools) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute<void>(builder: tools.builder));
  }

  bool _usesBottomNavigation(double width) {
    final compact = _compactLayout(width);
    if (_mobile && compact) return true;
    return switch (widget.navigationBarMode) {
      NavigationBarMode.automatic => width < widget.navigationBarBreakpoint,
      NavigationBarMode.bottom => true,
      NavigationBarMode.sidebar => false,
    };
  }

  bool get _canReturnFromMessages =>
      _mobile && _workspace.canReturnFromMessages;

  bool get _canReturnHome {
    final tab = _displayTab;
    if (!tab.pinned ||
        !tab.isRoot ||
        !_usesBottomNavigation(_navigationWidth)) {
      return false;
    }
    final section = sectionForLocation(tab.location, compact: _compactChannels);
    return section != WorkspaceSection.home &&
        _bottomSections.contains(section);
  }

  bool get _desktopDual =>
      _dualTabs && widget.playbackWindowBuilder != null && !_windowFailed;
  WorkspaceTab get _displayTab => _desktopDual
      ? _workspace.tabs.firstWhere((tab) => tab.id == _workspace.browseId)
      : _workspace.active;
  String? get _preferredDesktopPlaybackTab {
    if (!_desktopDual) return null;
    return !_detachedPlaybackSelected && _displayTab.isFeatured
        ? _displayTab.id
        : _workspace.playbackId;
  }

  PageBackController _backFor(String id) => _pageBack.putIfAbsent(
    id,
    () => PageBackController()..addListener(_pageBackChanged),
  );

  void _pageBackChanged() {
    if (mounted) setState(() {});
  }

  bool get _canGoBack =>
      (_pageBack[_displayTab.id]?.canGoBack ?? false) ||
      _canReturnFromMessages ||
      _canReturnHome ||
      (_desktopDual ? _workspace.canGoBackBrowsing : _workspace.canGoBack);

  bool _goBackWithinPage() => _pageBack[_displayTab.id]?.goBack() ?? false;

  bool get _closesTabOnGestureBack =>
      !_dualTabs &&
      !_singlePage &&
      !(_ios && _canReturnFromMessages) &&
      !_canReturnHome;

  bool get _canGestureBack => _closesTabOnGestureBack
      ? (_pageBack[_displayTab.id]?.canGoBack ?? false) || !_displayTab.pinned
      : _canGoBack;

  void _closeCurrentTabOrBackWithinPage() {
    if (!_goBackWithinPage()) _closeTab(_workspace.activeId);
  }

  void _gestureBack() {
    // Separate tabs close just like the close command; visit history can
    // otherwise select an old player while retaining the page being left.
    if (_closesTabOnGestureBack) {
      _closeCurrentTabOrBackWithinPage();
    } else {
      _goBack();
    }
  }

  TabPagingProgress _pagingFor(WorkspaceTab tab) {
    final settings = tab.location.path == '/settings';
    final channels = channelsForSection(
      sectionForLocation(tab.location, compact: _compactChannels),
      compact: _compactChannels,
    );
    final index = settings
        ? SettingsCategory.fromName(tab.location.queryParameters['section'])
              .index
        : channels
              .indexWhere(
                (channel) =>
                    channel.name ==
                    (tab.location.queryParameters['channel'] == 'ranking'
                        ? 'popular'
                        : tab.location.queryParameters['channel'] ??
                              'recommended'),
              )
              .clamp(0, channels.isEmpty ? 0 : channels.length - 1);
    return _pagingProgress.putIfAbsent((
      tab.id,
      settings,
    ), () => TabPagingProgress(index.toDouble()));
  }

  bool get _dualTabs =>
      (widget.navigationMode ?? defaultWorkspaceNavigationMode) ==
      WorkspaceNavigationMode.dualTabs;

  bool get _singlePage =>
      (widget.navigationMode ?? defaultWorkspaceNavigationMode) ==
      WorkspaceNavigationMode.singlePage;

  bool get _playerShowsNavigation => switch (Theme.of(context).platform) {
    TargetPlatform.android => _singlePage || _dualTabs,
    // Single/dual mode already has a persistent playback header on iOS.
    TargetPlatform.iOS => !_singlePage && !_dualTabs,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _workspace.setDualMode(_dualTabs);
    _workspace.setSingleMode(_singlePage);
    final uri = Uri.parse(widget.location);
    _workspace.acceptRoute(uri);
    _detachedPlaybackSelected = _workspace.active.isPlayback;
    _rememberSection(_displayTab.location);
  }

  @override
  void didUpdateWidget(covariant BiliAppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.defaultDynamicTab != oldWidget.defaultDynamicTab) {
      _lastChannels.remove(WorkspaceSection.dynamic);
    }
    if (widget.accountIdentity != oldWidget.accountIdentity) {
      _tabKeys.clear();
      _viewStorage.clear();
      _viewIds.clear();
      _workspace.clearPlaybackHistory();
    }
    if (widget.navigationMode != oldWidget.navigationMode) {
      _windowFailed = false;
    }
    _workspace.setDualMode(_dualTabs);
    _workspace.setSingleMode(_singlePage);
    if (widget.navigationMode != oldWidget.navigationMode) {
      _detachedPlaybackSelected = _workspace.active.isPlayback;
      _revealActiveTab();
    }
    if (widget.location != oldWidget.location) {
      final uri = Uri.parse(widget.location);
      if (!_workspace.acceptRoute(uri)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          showAppNotice(context, '最多打开 16 个标签页，请先关闭不用的标签');
          context.go(_workspace.active.route.toString());
        });
        return;
      }
      _prunePages();
      _rememberSection(_displayTab.location, compact: _compactChannels);
      _revealActiveTab();
      if (_workspace.active.isPlayback) {
        _detachedPlaybackSelected = true;
        _windowActivation++;
      } else if (_workspace.active.isFeatured) {
        _detachedPlaybackSelected = false;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rememberSection(_displayTab.location, compact: _compactChannels);
    _revealActiveTab();
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (!_desktopDual || event.state != ViewFocusState.focused) return;
    if (event.viewId == View.maybeOf(context)?.viewId) {
      // Restore the browser route so opening the same video raises its window.
      if (_workspace.activeId != _workspace.browseId) {
        _selectTab(_workspace.browseId);
      } else if (_detachedPlaybackSelected) {
        setState(() => _detachedPlaybackSelected = false);
      }
    } else if (_pageKeys[_workspace.playbackId]?.currentContext
        case final playbackContext? when !_detachedPlaybackSelected) {
      if (View.maybeOf(playbackContext)?.viewId == event.viewId) {
        // OS activation changes playback priority without changing the route.
        setState(() => _detachedPlaybackSelected = true);
      }
    }
  }

  void _prunePages() {
    final liveIds = _workspace.tabs.map((tab) => tab.id).toSet();
    _tabKeys.removeWhere(
      (key, _) => !liveIds.contains(key.$1) || !liveIds.contains(key.$3),
    );
    _pageKeys.removeWhere((id, _) => !liveIds.contains(id));
    _viewIds.removeWhere((location, _) => !liveIds.contains(location.$1));
    _pageBack.removeWhere((id, controller) {
      if (liveIds.contains(id)) return false;
      controller.dispose();
      return true;
    });
    _pagingProgress.removeWhere((key, progress) {
      if (liveIds.contains(key.$1)) return false;
      progress.dispose();
      return true;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _featuredSelection.dispose();
    _scrollTop.dispose();
    for (final controller in _pageBack.values) {
      controller.dispose();
    }
    for (final progress in _pagingProgress.values) {
      progress.dispose();
    }
    super.dispose();
  }

  void _revealActiveTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final frame = _viewKey(_displayTab);
      final tabContext =
          _tabKeys[(frame.$1, frame.$2, _workspace.activeId)]?.currentContext;
      if (tabContext != null) {
        Scrollable.ensureVisible(tabContext, alignment: 0.5);
      }
    });
  }

  void _commitWorkspace() {
    context.go(_workspace.active.route.toString());
    _revealActiveTab();
  }

  void _newTab() {
    if (_dualTabs || _singlePage) return;
    if (_workspace.tabs.length >= WorkspaceTabs.maximumTabs) {
      showAppNotice(context, '最多打开 16 个标签页，请先关闭不用的标签');
      return;
    }
    setState(_workspace.addBrowseTab);
    _commitWorkspace();
  }

  void _openContentLink(WorkspaceTab source, String location) {
    context.openWorkspaceLink(location);
    if (!_desktopDual || !source.isPlayback) return;
    final target = WorkspaceTab(id: source.id, location: Uri.parse(location));
    if (target.isPlayback) return;
    // Commit the browse route before transferring focus out of the player.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _desktopDual && !_workspace.active.isPlayback) {
        widget.onActivateBrowser?.call();
      }
    });
  }

  void _openBackgroundTab(Uri location) {
    if (!mounted || _dualTabs || _singlePage) return;
    if (_workspace.tabs.length >= WorkspaceTabs.maximumTabs) {
      showAppNotice(context, '最多打开 16 个标签页，请先关闭不用的标签');
      return;
    }
    if (_workspace.addBackgroundTab(location)) setState(() {});
  }

  void _selectTab(String id) {
    setState(() {
      _workspace.select(id);
      _detachedPlaybackSelected = _workspace.active.isPlayback;
    });
    _commitWorkspace();
  }

  void _returnToPlayback() {
    final playback = _workspace.latestPlayback;
    if (playback == null) return;
    if (_desktopDual && _workspace.activeId == playback.id) {
      setState(() {
        _detachedPlaybackSelected = true;
        _windowActivation++;
      });
    } else {
      _selectTab(playback.id);
    }
  }

  void _updatePageLocation(WorkspaceTab tab, Uri location) {
    if (!mounted ||
        !_workspace.updateLocation(
          tab.id,
          location,
          expectedLocation: tab.location,
        )) {
      return;
    }
    if (_mobile) {
      final next = WorkspaceTab(id: tab.id, location: location);
      final previousLocation = _viewLocation(tab);
      final nextLocation = _viewLocation(next);
      if (previousLocation != nextLocation) {
        // Advancement replaces content in the mounted player. Retain its
        // owner/fullscreen route while ordinary navigation keeps separate
        // history views. A historical path can receive a fresh identity.
        final viewId = _viewIds.remove(previousLocation);
        if (viewId != null) _viewIds[nextLocation] = viewId;
      }
    }
    setState(() {});
    if (tab.id == _workspace.activeId) _commitWorkspace();
  }

  void _updatePageTitle(WorkspaceTab tab, String title) {
    // Metadata can already be available during a retained page's build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_workspace.updatePlaybackTitle(
            tab.id,
            title,
            location: tab.location,
          )) {
        return;
      }
      setState(() {});
    });
  }

  void _closeTab(String id) {
    final wasActive = id == _workspace.activeId;
    if (!_workspace.close(id)) return;
    _tabKeys.removeWhere((key, _) => key.$1 == id || key.$3 == id);
    _prunePages();
    setState(() {});
    if (wasActive) _commitWorkspace();
  }

  bool _goBack() {
    if (_goBackWithinPage()) return true;
    if (_canReturnHome) {
      _selectSection(WorkspaceSection.home, compact: true);
      return true;
    }
    if (!(_canReturnFromMessages
        ? _workspace.returnFromMessages()
        : _desktopDual
        ? _workspace.goBackBrowsing()
        : _workspace.goBack(includePlayback: _ios))) {
      return false;
    }
    _prunePages();
    setState(() {});
    _commitWorkspace();
    return true;
  }

  Future<void> _confirmAndroidExit() async {
    if (_exitConfirmationOpen) return;
    _exitConfirmationOpen = true;
    final location = widget.location;
    try {
      final exit = await showAppDialog<bool>(
        context: context,
        builder: (context) => AppAlertDialog(
          title: const Text('退出哔帆？'),
          content: const Text('确定要退出应用吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('退出'),
            ),
          ],
        ),
      );
      if (exit == true &&
          mounted &&
          widget.location == location &&
          !_canGoBack) {
        // Android's SystemNavigator.pop finishes the Activity without a
        // cancelable desktop exit notification. Drain shared resources first.
        await widget.onExitRequested?.call();
        await SystemNavigator.pop();
      }
    } finally {
      _exitConfirmationOpen = false;
    }
  }

  void _closePlaybackWindow() {
    final id = _workspace.playbackId;
    if (id == null) return;
    _closeTab(id);
    widget.onActivateBrowser?.call();
  }

  void _playbackWindowBack() {
    final id = _workspace.playbackId;
    if (id == null) return;
    if (_pageBack[id]?.goBack() ?? false) return;
    _workspace.select(id);
    if (!_workspace.goBack()) return;
    _prunePages();
    setState(() {});
    _commitWorkspace();
    if (!_workspace.active.isPlayback) widget.onActivateBrowser?.call();
  }

  void _playbackWindowError(Object error) {
    if (!mounted || _windowFailed) return;
    setState(() => _windowFailed = true);
    showAppNotice(context, '独立播放窗口未能打开，已保留当前播放页面，请重试或切换导航模式');
  }

  void _playbackHome() {
    _workspace.returnFromPlayback();
    _prunePages();
    setState(() {});
    _commitWorkspace();
    if (_desktopDual) widget.onActivateBrowser?.call();
  }

  bool _movePlaybackHistory(String id, {required bool backwards}) {
    if (!_workspace.movePlaybackHistory(id, backwards: backwards)) {
      return false;
    }
    setState(() {});
    _commitWorkspace();
    return true;
  }

  void _cycleTabs({bool backwards = false}) {
    if (_singlePage) return;
    if (_desktopDual) {
      setState(() {
        _detachedPlaybackSelected = _workspace.playbackId != null;
        _windowActivation++;
      });
      return;
    }
    setState(() => _workspace.cycle(backwards: backwards));
    _commitWorkspace();
  }

  /// 搜索入口：底部导航右侧的常驻按钮、`/search` 页的关键词条都走这里。
  ///
  /// 打开的是同一个搜索发现页（输入 + 热搜/历史），提交后回到 `/search?q=`
  /// 看结果——入口变了，落点与结果页没有变。
  Future<void> _openSearch() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final location = _frameTab(context).location;
    final query = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: Theme.of(context).platform != TargetPlatform.iOS,
        builder: (context) => UncontrolledProviderScope(
          container: container,
          child: SearchDiscoveryPage(
            // 在结果页改词时带上当前关键词，等于「重开同一个搜索框」。
            initialQuery: location.path == '/search'
                ? location.queryParameters['q'] ?? ''
                : '',
          ),
        ),
      ),
    );
    if (!mounted || query == null) return;
    _goSearch(query);
  }

  void _selectChannel(HomeChannel channel) {
    _lastChannels[sectionForLocation(
          Uri(path: '/', queryParameters: {'channel': channel.name}),
          compact: _compactChannels,
        )] =
        channel;
    final tab = _displayTab.isBrowse ? _displayTab : _workspace.tabs.first;
    context.go(
      Uri(
        path: '/',
        queryParameters: {
          'channel': channel.name,
          'tab': tab.id,
          'section': ?_lastSections[channel],
        },
      ).toString(),
    );
  }

  void _rememberSection(Uri location, {bool compact = false}) {
    if (location.path == '/settings') {
      _lastSettingsCategory = SettingsCategory.fromName(
        location.queryParameters['section'],
      );
      return;
    }
    if (location.path != '/') return;
    final requestedChannel =
        HomeChannel.values
            .where((value) => value.name == location.queryParameters['channel'])
            .firstOrNull ??
        HomeChannel.recommended;
    final channel = requestedChannel == HomeChannel.ranking
        ? HomeChannel.popular
        : requestedChannel;
    _lastChannels[sectionForLocation(location, compact: compact)] = channel;
    final section = location.queryParameters['section'];
    if (section != null && channel.sections.contains(section)) {
      _lastSections[channel] = section;
    } else if (channel == HomeChannel.live) {
      _lastSections[channel] = channel.sections.first;
    } else if (requestedChannel == HomeChannel.ranking) {
      _lastSections[channel] = '排行榜';
    }
  }

  void _selectLiveSection(String section) {
    _lastSections[HomeChannel.live] = section;
    final tab = _displayTab.isBrowse ? _displayTab : _workspace.tabs.first;
    context.go(
      Uri(
        path: '/',
        queryParameters: {
          'channel': HomeChannel.live.name,
          'section': section,
          'tab': tab.id,
        },
      ).toString(),
    );
  }

  CommandOutcome _workspaceCommand(Object command, InputStroke stroke) {
    if (stroke.phase == InputPhase.up) return CommandOutcome.noOp;
    InputScope.of<Object>(context)?.dispatcher.beforeNavigation();
    switch (command) {
      case ShortcutAction.newTab:
        _newTab();
      case ShortcutAction.closeTab:
        if (_desktopDual || _singlePage) {
          _goBack();
        } else {
          _closeCurrentTabOrBackWithinPage();
        }
      case ShortcutAction.nextTab:
        _cycleTabs();
      case ShortcutAction.previousTab:
        _cycleTabs(backwards: true);
      case ShortcutAction.switchPlaybackWindow:
        if (_workspace.playbackId == null) return CommandOutcome.noOp;
        _returnToPlayback();
    }
    return CommandOutcome.completed;
  }

  @override
  Widget build(BuildContext context) {
    final dispatcher = InputScope.of<Object>(context)?.dispatcher;
    if (dispatcher is ShortcutCoordinator) {
      dispatcher.configure(widget.shortcuts);
    }
    // Keyboard resizing changes geometry, not the cached pages' configuration.
    final pages = WorkspaceLinkScope(
      openBackground: _dualTabs || _singlePage ? null : _openBackgroundTab,
      child: FeaturedSelectionScope(
        notifier: _featuredSelection,
        child: Builder(builder: _pages),
      ),
    );
    final main = CommandTargetScope<Object>(
      scope: CommandScope.workspace,
      commands: {
        for (final command in <Object>[
          ShortcutAction.newTab,
          ShortcutAction.closeTab,
          ShortcutAction.nextTab,
          ShortcutAction.previousTab,
          if (_desktopDual) ShortcutAction.switchPlaybackWindow,
        ])
          command: (stroke) => _workspaceCommand(command, stroke),
      },
      child: PopScope<Object?>(
        canPop: !_android && !_canGoBack,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_goBack() && _android) _confirmAndroidExit();
        },
        child: Focus(
          autofocus: true,
          child: (_mobile
              ? pages
              : _workspaceFrame(context, _displayTab, pages)),
        ),
      ),
    );
    final windowBuilder = widget.playbackWindowBuilder;
    final localBack = _pageBack[_displayTab.id]?.canGoBack ?? false;
    final destination = _canReturnHome
        ? null
        : _ios && _closesTabOnGestureBack
        ? _workspace.destinationAfterClosingActive
        : _workspace.backDestination(
            fromMessages: _canReturnFromMessages,
            includePlayback: _ios,
          );
    final iosPreview =
        _ios &&
        !localBack &&
        widget.pageBuilder != null &&
        destination != null &&
        _workspace.shouldMount(destination.id) &&
        _viewsForTab(
          _workspace.tabs.firstWhere((tab) => tab.id == destination.id),
        ).any((view) => view.location == destination.location);
    final presented = HistoryBackRegion(
      enabled: _canGestureBack,
      identity: (
        _backIdentity(_displayTab),
        _desktopDual ? _workspace.browseId : destination?.id,
        destination?.location,
        localBack,
      ),
      // A local dismissal may become unavailable before the shell rebuilds.
      // Its gesture must never fall through and close the underlying page.
      onBack: _ios && localBack ? _goBackWithinPage : _gestureBack,
      iosPreviewAvailable: iosPreview,
      iosTransitionBuilder: (progress, previewing, child) =>
          WorkspaceBackPresentation(
            progress: progress,
            edge: Directionality.of(context) == TextDirection.rtl
                ? SwipeEdge.right
                : SwipeEdge.left,
            source: previewing ? _displayTab : null,
            destination: previewing ? destination : null,
            child: child,
          ),
      child: _withBackPreview(
        context,
        ScrollTopScope(controller: _scrollTop, child: main),
      ),
    );
    if (windowBuilder == null) return presented;
    final playback = _desktopDual
        ? _workspace.tabs
              .where((tab) => tab.id == _workspace.playbackId)
              .firstOrNull
        : null;
    return windowBuilder(
      context,
      child: presented,
      keepPlaybackMounted:
          playback != null && _pageKeys[playback.id]?.currentContext != null,
      playback: playback == null
          ? null
          : HistoryBackRegion(
              enabled: true,
              identity: (
                _backIdentity(playback),
                _pageBack[playback.id]?.canGoBack ?? false,
              ),
              onBack: _playbackWindowBack,
              child: _page(context, playback, active: true),
            ),
      activationToken: _windowActivation,
      onClose: _closePlaybackWindow,
      onBack: _playbackWindowBack,
      onHome: _playbackHome,
      onError: _playbackWindowError,
    );
  }

  Widget _workspaceFrame(
    BuildContext context,
    WorkspaceTab tab,
    Widget pages,
  ) => WorkspaceFrameTab(
    tab: tab,
    child: Builder(
      builder: (context) => LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = constraints
              .deflate(MediaQuery.paddingOf(context))
              .maxWidth;
          final compact = _usesBottomNavigation(availableWidth);
          // 底部标签栏只属于一级页面。二级页面（播放、空间、搜索、历史、话题、
          // 动态详情、专栏等）用页头返回或系统手势离开，不再保留底部导航：
          // 底栏代表「切换一级入口」，在二级页面上点它只会丢掉当前上下文。
          final bottomNavigation =
              compact &&
              tab.isRoot &&
              !(_pageBack[tab.id]?.hidesBottomNavigation ?? false);
          final extended = switch (widget.sidebarStyle) {
            SidebarStyle.automatic =>
              availableWidth >= widget.sidebarExpandedWidth,
            SidebarStyle.expanded => true,
            SidebarStyle.compact => false,
          };
          final colors = Theme.of(context).colorScheme;
          // The old top strip only held workspace shortcuts; the sidebar now
          // owns its own entry points, so the space belongs to the page.
          final header = [
            if (_dualTabs || _singlePage) ...[
              if (!_android && widget.windowControlsBuilder != null)
                _dualWindowCaption(context)
              else if (!_android && !_desktopDual && tab.isPlayback)
                _playbackHeader(context),
            ] else
              _tabStrip(context),
          ];
          // Scaffold 之前会把键盘 inset 从 body 的 MediaQuery 里扣掉，这里直接
          // 读视图的原始值，语义与改动前一致。
          final keyboardOpen = View.of(context).viewInsets.bottom > 0;
          return _WorkspaceChrome(
            backgroundColor: _android || _compactChannels
                ? colors.surface
                : Theme.of(context).scaffoldBackgroundColor,
            keyboardOpen: keyboardOpen,
            floatingActionButton:
                _usesBottomNavigation(_navigationWidth) &&
                    _dualTabs &&
                    !_desktopDual &&
                    !tab.isPlayback &&
                    !tab.hasOwnNavigation &&
                    _workspace.playbackId != null &&
                    !(_gestureDestination?.id == tab.id &&
                        (_gestureSource?.isPlayback ?? false) &&
                        _workspace.playbackHistory.isEmpty)
                ? FloatingActionButton.small(
                    tooltip: '返回播放',
                    onPressed: () => _selectTab(_workspace.playbackId!),
                    child: const Icon(Icons.play_arrow_rounded),
                  )
                : null,
            bottomBar: bottomNavigation ? _bottomNavigation(context) : null,
            builder: (context, visibility) => BottomNavigationScrollRegion(
              destination: (tab.id, tab.location),
              hasNavigation: bottomNavigation,
              keyboardOpen: keyboardOpen,
              visibility: visibility,
              manualToggle: tab.isFeatured,
              featuredSidebarNavigation:
                  !compact && (tab.isFeatured || tab.isStory)
                  ? (
                      placement: FeaturedNavigationPlacement.sidebar,
                      visible: !_sidebarCollapsed,
                      onToggle: _toggleSidebar,
                    )
                  : null,
              // Paint behind the top inset while keeping the workspace inside it.
              frameBuilder: (_, body, featuredBottomCollapsed) =>
                  // 内容在胶囊下方滚动，页面自己算不出被盖住多少；把占位高度
                  // 交给页面，由滚动容器末尾预留，避免给所有页面加固定空白。
                  BottomNavigationInset(
                    height: bottomNavigation
                        ? _BiliAppShellState._bottomNavigationReserve
                        : 0,
                    child: MobilePlaybackStatusBar(
                      enabled: tab.isPlayback || featuredBottomCollapsed,
                      compactDisplayOnly: !featuredBottomCollapsed,
                      builder: (_) => SafeArea(
                        child: Column(
                          children: [
                            ...header,
                            Expanded(child: body),
                          ],
                        ),
                      ),
                    ),
                  ),
              child: Row(
                key: const ValueKey('workspace-body'),
                children: [
                  _sidebarRegion(context, compact: compact, extended: extended),
                  Expanded(
                    child: AnimatedPadding(
                      duration: compact || shouldReduceMotion(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 240),
                      curve: Curves.easeInOutCubic,
                      padding: compact
                          ? EdgeInsets.zero
                          : EdgeInsets.fromLTRB(
                              _sidebarCollapsed ? 16 : 0,
                              12,
                              16,
                              16,
                            ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(compact ? 0 : 18),
                        child: ColoredBox(
                          color: colors.surface,
                          // Switching a retained root restores dense image
                          // lists. Keep that content stationary while the
                          // bottom bar animates its selected destination.
                          child: RepaintBoundary(
                            key: const ValueKey('workspace-primary-content'),
                            child: ScrollHeaderRegion(
                              enabled: compact,
                              child: ScrollHeaderLayout(
                                enabled: compact,
                                // 搜索框移走后顶部只剩头像，空出来的横向空间
                                // 直接给频道标签：标签行与头像同排，内容整体
                                // 上移一行。
                                header: compact && _channelBarInTools(tab)
                                    ? _tools(
                                        context,
                                        navigation: _channelBar(
                                          context,
                                          compact: true,
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                                child: WorkspacePageHeader._withHeader(
                                  // 窄屏首页的频道标签已经在工具行里，不再单独
                                  // 占一行；其余页面维持「工具行 + 页头」结构。
                                  tab.location.path != '/search' &&
                                          !tab.isPlayback &&
                                          !tab.isProfile &&
                                          !tab.hasOwnNavigation &&
                                          !tab.isMessages &&
                                          !tab.isFeatured &&
                                          !(compact && _channelBarInTools(tab))
                                      ? LayoutBuilder(
                                          builder: (context, bounds) =>
                                              _navigationHeader(
                                                context,
                                                bounds,
                                                _channelBar(
                                                  context,
                                                  compact: compact,
                                                ),
                                                showTools: compact
                                                    ? false
                                                    : null,
                                                compact: compact,
                                              ),
                                        )
                                      : const SizedBox.shrink(),
                                  PageToolbarLeading(
                                    leading:
                                        tab.isMessages &&
                                            _frameShowsBack(context) &&
                                            widget.windowControlsBuilder == null
                                        ? _backButton()
                                        : null,
                                    child: pages,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );

  Widget _dualWindowCaption(BuildContext context) => SizedBox(
    key: const ValueKey('dual-window-caption'),
    height: desktopCaptionHeight,
    child: Row(
      children: [
        if (_frameShowsBack(context)) _backButton(caption: true),
        if (!_android && _frameTab(context).isPlayback)
          _homeButton(caption: true),
        Expanded(
          child:
              widget.dragRegionBuilder?.call(
                context,
                const Padding(
                  padding: EdgeInsets.only(left: 14),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '哔帆',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: desktopCaptionTextStyle,
                    ),
                  ),
                ),
              ) ??
              const SizedBox.expand(),
        ),
        widget.windowControlsBuilder!(context),
      ],
    ),
  );

  Widget _playbackHeader(BuildContext context) => SizedBox(
    key: const ValueKey('workspace-playback-header'),
    height: 44,
    child: Row(
      children: [
        if (_singlePage || _ios)
          _backButton()
        else
          IconButton(
            tooltip: '返回上一视频',
            onPressed: _playbackWindowBack,
            icon: const Icon(Icons.arrow_back),
          ),
        _homeButton(),
        Expanded(
          child: Text(
            _frameTab(context).title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (!_singlePage)
          IconButton(
            tooltip: '关闭播放',
            onPressed: _closePlaybackWindow,
            icon: const Icon(Icons.close),
          ),
      ],
    ),
  );

  Object _backIdentity(WorkspaceTab tab) =>
      (widget.accountIdentity, widget.navigationMode, tab.id, tab.location);

  Widget _withBackPreview(BuildContext context, Widget child) {
    if (!_android || _desktopDual || widget.pageBuilder == null) return child;
    // A bottom section and Home share the same retained root view.
    final destination = _canReturnHome
        ? null
        : _workspace.backDestination(fromMessages: _canReturnFromMessages);
    final supported =
        destination != null &&
        _viewsForTab(
          _workspace.tabs.firstWhere((tab) => tab.id == destination.id),
        ).any((view) => view.location == destination.location);
    return LayoutBuilder(
      builder: (context, constraints) => PredictiveBackRegion(
        // Match the frame's navigation layout after SafeArea consumes padding.
        enabled:
            widget.predictiveBackEnabled &&
            supported &&
            _usesBottomNavigation(
              constraints.maxWidth - MediaQuery.paddingOf(context).horizontal,
            ) &&
            !(_pageBack[_displayTab.id]?.canGoBack ?? false),
        identity: _backIdentity(_displayTab),
        destinationIdentity: destination == null
            ? null
            : _backIdentity(destination),
        onStart: () {
          _gestureSource = _displayTab;
          _gestureDestination = destination;
          return destination != null;
        },
        onEnd: () {
          _gestureSource = null;
          _gestureDestination = null;
        },
        onBack: _goBack,
        builder: (context, progress, edge, previewing) =>
            WorkspaceBackPresentation(
              progress: progress,
              edge: edge,
              source: previewing ? _gestureSource : null,
              destination: previewing ? _gestureDestination : null,
              child: child,
            ),
      ),
    );
  }

  (String, String) _viewLocation(WorkspaceTab tab) =>
      (tab.id, tab.isRoot ? 'root' : tab.location.path);

  (String, String) _viewKey(WorkspaceTab tab) => (
    tab.id,
    !_mobile
        ? 'slot'
        : _viewIds.putIfAbsent(
            _viewLocation(tab),
            () => 'view-${_nextViewId++}',
          ),
  );

  List<WorkspaceTab> _viewsForTab(WorkspaceTab tab) {
    if (!_mobile || tab.id != _workspace.playbackId) {
      return [tab];
    }
    final views = <WorkspaceTab>[tab];
    final paths = {tab.location.path};
    final budget = WorkspaceTabs.maximumTabs - _workspace.tabs.length;
    for (final location in _workspace.playbackHistory.reversed) {
      if (views.length > budget) break;
      if (paths.add(location.path)) {
        views.add(WorkspaceTab(id: tab.id, location: location));
      }
    }
    return views.reversed.toList();
  }

  Widget _pages(BuildContext context) {
    final builder = widget.pageBuilder;
    if (builder == null) {
      return _mobile
          ? _workspaceFrame(
              context,
              _displayTab,
              PageBackScope(
                controller: _backFor(_workspace.activeId),
                child: widget.child,
              ),
            )
          : PageBackScope(
              controller: _backFor(_workspace.activeId),
              child: widget.child,
            );
    }
    final liveLocations = {
      for (final tab in _workspace.tabs)
        for (final view in _viewsForTab(tab)) _viewLocation(view),
    };
    _viewIds.removeWhere((location, _) => !liveLocations.contains(location));
    final liveViews = {
      for (final tab in _workspace.tabs)
        for (final view in _viewsForTab(tab)) _viewKey(view),
    };
    _tabKeys.removeWhere((key, _) => !liveViews.contains((key.$1, key.$2)));
    _viewStorage.removeWhere((key, _) => !liveViews.contains(key));
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(child: widget.child),
        for (final tab in _workspace.tabs)
          if (_workspace.shouldMount(tab.id) &&
              (!_desktopDual || tab.id != _workspace.playbackId))
            _page(context, tab, active: tab.id == _displayTab.id),
      ],
    );
  }

  Widget _page(BuildContext context, WorkspaceTab tab, {required bool active}) {
    final back = WorkspaceBackPresentation.maybeOf(context);
    final previewsTab = back?.destination?.id == tab.id;
    final preferredPlayback = _preferredDesktopPlaybackTab;
    final content = Builder(
      builder: (context) => Stack(
        fit: StackFit.expand,
        children: [
          for (final view in _viewsForTab(tab))
            _locationView(context, tab, view, active: active, back: back),
        ],
      ),
    );
    return Offstage(
      key: _pageKeys.putIfAbsent(tab.id, GlobalKey.new),
      offstage: !active && !previewsTab,
      child: FocusScope(
        canRequestFocus: active,
        skipTraversal: !active,
        child: WorkspaceActivity(
          active: active,
          previewing: previewsTab && !active,
          child: WorkspacePlaybackSelection(
            tabId: preferredPlayback,
            fallbackTabId:
                _desktopDual && preferredPlayback != _workspace.playbackId
                ? _workspace.playbackId
                : null,
            child:
                widget.pageScopeBuilder?.call(
                  tab,
                  content,
                  (location) => _openContentLink(tab, location),
                ) ??
                content,
          ),
        ),
      ),
    );
  }

  Widget _locationView(
    BuildContext context,
    WorkspaceTab tab,
    WorkspaceTab view, {
    required bool active,
    required WorkspaceBackPresentation? back,
  }) {
    final selected = _viewKey(tab) == _viewKey(view);
    final incoming = back?.matches(back.destination, view) ?? false;
    final outgoing = back?.matches(back.source, view) ?? false;
    final current = active && selected;
    final key = _viewKey(view);
    return Offstage(
      key: ValueKey(('workspace-view', key)),
      offstage: !current && !incoming,
      child: PredictiveBackPageTransition(
        progress: incoming || outgoing
            ? back!.progress
            : kAlwaysDismissedAnimation,
        edge: back?.edge ?? SwipeEdge.left,
        incoming: incoming,
        child: IgnorePointer(
          ignoring: !current,
          child: ExcludeSemantics(
            excluding: !current,
            child: FocusScope(
              canRequestFocus: current,
              skipTraversal: !current,
              child: WorkspaceActivity(
                active: current,
                previewing: incoming && !current,
                child: WorkspaceMediaPermission(
                  allowed: selected,
                  child: PageStorage(
                    bucket: _viewStorage.putIfAbsent(
                      key,
                      PageStorageBucket.new,
                    ),
                    child: WorkspacePageHeader(
                      builder: _searchHeader,
                      child: WorkspacePageNavigation(
                        location: view.location,
                        navigate: (location) =>
                            _updatePageLocation(view, location),
                        updateTitle: (title) => _updatePageTitle(view, title),
                        back: _canGoBack ? _goBack : null,
                        child: TabPagingScope(
                          progress: _pagingFor(view),
                          child: PageBackScope(
                            controller: _backFor(tab.id),
                            child: Builder(
                              builder: (context) {
                                final page =
                                    widget.pageBuilder?.call(context, view) ??
                                    widget.child;
                                return PlaybackNavigation(
                                  onBack:
                                      _desktopDual &&
                                          tab.id == _workspace.playbackId
                                      ? _playbackWindowBack
                                      : _ios ||
                                            view.isTopic ||
                                            view.isArticle ||
                                            view.isArticleCollection
                                      ? _gestureBack
                                      : () {
                                          _goBack();
                                        },
                                  onHome: _playbackHome,
                                  onHistory: ({required backwards}) =>
                                      _movePlaybackHistory(
                                        tab.id,
                                        backwards: backwards,
                                      ),
                                  showInPlayer: _playerShowsNavigation,
                                  child: _mobile
                                      ? _workspaceFrame(context, view, page)
                                      : page,
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _selectSection(WorkspaceSection section, {required bool compact}) {
    final reselectingFeatured =
        _workspace.active.isFeatured &&
        (!_desktopDual || !_detachedPlaybackSelected);
    if (_workspace.closeTemporaryBrowsingPages()) {
      _prunePages();
      setState(() {});
    }
    switch (section) {
      case WorkspaceSection.featured:
        if (reselectingFeatured) {
          _featuredSelection.value++;
        } else if (_desktopDual && _displayTab.isFeatured) {
          // The browser may already show Featured while the detached player
          // has priority. Return playback ownership without refreshing it.
          _selectTab(_displayTab.id);
        } else {
          context.go('/featured');
        }
      case WorkspaceSection.home:
        final channels = channelsForSection(section, compact: _compactChannels);
        final previous = _lastChannels[section];
        _selectChannel(
          previous != null && channels.contains(previous)
              ? previous
              : channels.first,
        );
      case WorkspaceSection.dynamic:
        _selectChannel(
          _lastChannels[section] ??
              switch (widget.defaultDynamicTab) {
                DynamicPageTab.dynamic => HomeChannel.dynamic,
                DynamicPageTab.videoDynamic => HomeChannel.videoDynamic,
              },
        );
      case WorkspaceSection.live:
        _selectChannel(HomeChannel.live);
      case WorkspaceSection.mine:
        context.go('/me');
      case WorkspaceSection.messages:
        if (_ios) {
          setState(
            () => _workspace.acceptRoute(
              Uri(path: '/messages'),
              primaryMessages: true,
            ),
          );
        }
        context.go('/messages');
      case WorkspaceSection.downloads:
        context.go('/downloads');
      case WorkspaceSection.settings:
        context.go(
          Uri(
            path: '/settings',
            queryParameters: {'section': _lastSettingsCategory.name},
          ).toString(),
        );
    }
  }

  IconData _sectionIcon(WorkspaceSection section, {bool selected = false}) =>
      switch (section) {
        WorkspaceSection.featured => Icons.video_collection_outlined,
        WorkspaceSection.home =>
          selected ? Icons.home_rounded : Icons.home_outlined,
        WorkspaceSection.dynamic => Icons.rss_feed_rounded,
        WorkspaceSection.live =>
          selected ? Icons.live_tv_rounded : Icons.live_tv_outlined,
        WorkspaceSection.mine =>
          selected ? Icons.person_rounded : Icons.person_outline_rounded,
        WorkspaceSection.messages => Icons.chat_bubble_outline_rounded,
        WorkspaceSection.downloads => Icons.file_download_outlined,
        WorkspaceSection.settings => Icons.tune_rounded,
      };

  void _toggleSidebar() {
    final collapsed = !_sidebarCollapsed;
    if (widget.sidebarCollapsed == null) {
      setState(() => _localSidebarCollapsed = collapsed);
    }
    widget.onSidebarCollapsedChanged?.call(collapsed);
  }

  String _sidebarToggleTooltip() => shortcutHint(
    widget.shortcuts,
    ShortcutAction.toggleSidebar,
    _sidebarCollapsed ? '展开侧栏' : '收起侧栏',
  );

  Widget _sidebarToggleIcon(BuildContext context, {double size = 18}) =>
      AnimatedRotation(
        turns: _sidebarCollapsed ? .5 : 0,
        duration: shouldReduceMotion(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
        curve: Curves.easeInOutCubic,
        child: Icon(Icons.menu_open_rounded, size: size),
      );

  /// The only sidebar toggle: a button at the top of the sidebar itself.
  /// It stays reachable while collapsed because the sidebar keeps a 32dp rail.
  Widget _sidebarInlineToggle(BuildContext context) {
    final tooltip = _sidebarToggleTooltip();
    // A single floating control on the navigation layer gets the glass material;
    // the dense scrolling list behind it stays a plain content surface.
    return Tooltip(
      message: tooltip,
      child: GlassIconButton(
        key: const ValueKey('workspace-sidebar-toggle'),
        semanticLabel: tooltip,
        size: 32,
        iconSize: 17,
        shape: GlassIconButtonShape.roundedSquare,
        borderRadius: 10,
        onPressed: _toggleSidebar,
        icon: _sidebarToggleIcon(context, size: 17),
      ),
    );
  }

  Widget _sidebarRegion(
    BuildContext context, {
    required bool compact,
    required bool extended,
  }) {
    final visible = !compact && !_sidebarCollapsed;
    // Preserve the old rule: on a landscape phone the expanded sidebar has no
    // toggle, but the collapsed rail always keeps one so it can be restored.
    final mobileLandscape =
        _mobile && MediaQuery.orientationOf(context) == Orientation.landscape;
    final showToggle = !compact && (!mobileLandscape || _sidebarCollapsed);
    final width = extended ? 164.0 : 76.0;
    // Keep a narrow rail so the in-sidebar toggle can still be tapped after
    // the navigation is collapsed; there is no floating handle.
    const railWidth = 32.0;
    final target = compact ? 0.0 : (visible ? width : railWidth);
    final reduceMotion = shouldReduceMotion(context);
    final region = TweenAnimationBuilder<double>(
      tween: Tween(begin: target, end: target),
      duration: compact || reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeInOutCubic,
      child: ExcludeFocus(
        excluding: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: IgnorePointer(
            ignoring: !visible,
            child: _sideNavigation(context),
          ),
        ),
      ),
      builder: (context, animatedWidth, child) {
        final currentWidth = compact || reduceMotion ? target : animatedWidth;
        return SizedBox(
          key: const ValueKey('workspace-sidebar-region'),
          width: currentWidth,
          child: Stack(
            children: [
              Positioned.fill(
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: width,
                    maxWidth: width,
                    child: Offstage(
                      offstage: !visible,
                      child: Opacity(
                        opacity: (currentWidth / width).clamp(0, 1),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
              if (showToggle)
                Positioned(
                  top: 12,
                  left: 0,
                  // Anchor to the target width so a tap is not invalidated by
                  // the sidebar's width animation.
                  width: target,
                  child: Center(child: _sidebarInlineToggle(context)),
                ),
            ],
          ),
        );
      },
    );
    return CommandTargetScope<Object>(
      scope: CommandScope.workspace,
      active: !compact && WorkspaceActivity.isActive(context),
      commands: {
        ShortcutAction.toggleSidebar: (stroke) {
          if (stroke.phase == InputPhase.up) return CommandOutcome.noOp;
          _toggleSidebar();
          return CommandOutcome.completed;
        },
      },
      child: region,
    );
  }

  Widget _sideNavigation(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final section = sectionForLocation(
      _frameTab(context).location,
      compact: _compactChannels,
    );
    Widget entry(
      String label,
      IconData icon,
      bool selected,
      VoidCallback onTap, {
      Key? key,
    }) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Tooltip(
        message: label,
        child: Material(
          color: selected ? colors.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Semantics(
              label: label,
              selected: selected,
              button: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 10,
                ),
                child: Center(
                  child: Icon(
                    icon,
                    size: 21,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          key: const ValueKey('workspace-side-navigation'),
          children: [
            Expanded(
              child: ListView(
                key: const ValueKey('workspace-primary-navigation'),
                padding: const EdgeInsets.only(top: 20),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Center(
                      child: Tooltip(
                        message: '返回首页',
                        child: Semantics(
                          label: '返回首页',
                          button: true,
                          child: InkWell(
                            key: const ValueKey('workspace-brand-logo'),
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _selectSection(
                              WorkspaceSection.home,
                              compact: _compactChannels,
                            ),
                            child: Image.asset(
                              widget.appIcon.asset,
                              width: 36,
                              height: 36,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  for (final item in _primarySections)
                    if (item != WorkspaceSection.home)
                      entry(
                        item.label,
                        _sectionIcon(
                          item,
                          selected:
                              !_frameTab(context).isPlayback && section == item,
                        ),
                        !_frameTab(context).isPlayback && section == item,
                        () => _selectSection(item, compact: _compactChannels),
                        key: ValueKey('workspace-nav-${item.name}'),
                      ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 0.75,
              ),
              // Extremely short windows retain access to every utility while
              // leaving the primary navigation its own scrollable region.
              child: SingleChildScrollView(
                key: const ValueKey('workspace-utility-navigation'),
                reverse: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20),
                        child: Divider(height: 16),
                      ),
                      entry(
                        '消息',
                        _sectionIcon(WorkspaceSection.messages),
                        section == WorkspaceSection.messages,
                        () => _selectSection(
                          WorkspaceSection.messages,
                          compact: false,
                        ),
                        key: const ValueKey('workspace-nav-messages'),
                      ),
                      entry(
                        '下载',
                        _sectionIcon(WorkspaceSection.downloads),
                        section == WorkspaceSection.downloads,
                        () => _selectSection(
                          WorkspaceSection.downloads,
                          compact: false,
                        ),
                        key: const ValueKey('workspace-nav-downloads'),
                      ),
                      entry(
                        '设置',
                        _sectionIcon(WorkspaceSection.settings),
                        section == WorkspaceSection.settings,
                        () => _selectSection(
                          WorkspaceSection.settings,
                          compact: false,
                        ),
                        key: const ValueKey('workspace-nav-settings'),
                      ),
                      if (widget.debugTools case final tools?)
                        entry(
                          tools.label,
                          tools.icon,
                          false,
                          () => _openDebugTools(tools),
                          key: const ValueKey('workspace-nav-debug-tools'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 悬浮的玻璃胶囊：折射、抬起的指示器透镜、果冻位移、按下缩放等材质全部由
  /// [GlassTabBar.bottom] 负责，这里只把工作区目的地映射成标签，并保持外壳的
  /// 路由与高亮语义。
  Widget _bottomNavigation(BuildContext context) {
    final sections = _bottomSections;
    final tab = _frameTab(context);
    final selected = sectionForLocation(
      tab.location,
      compact: _compactChannels,
    );
    final index = sections.indexOf(selected);
    if (index < 0) {
      // Messages and downloads sit outside the bar: no destination is current,
      // so the indicator lens is dropped instead of pointing at a wrong page.
      return _bottomNavigationBar(
        context,
        sections: sections,
        selectedIndex: 0,
        highlighted: false,
        onSelect: (section) => _selectSection(section, compact: true),
      );
    }
    // A highlighted group can include other pages, such as history under
    // Mine. Featured explicitly refreshes when re-selected.
    final atSelectedDestination = switch (selected) {
      WorkspaceSection.featured => false,
      WorkspaceSection.mine => tab.isAccount,
      WorkspaceSection.settings => tab.isSettings,
      _ => tab.isBrowse,
    };
    return _bottomNavigationBar(
      context,
      sections: sections,
      selectedIndex: index,
      highlighted: true,
      onSelect: (section) {
        if (section != selected || !atSelectedDestination) {
          _selectSection(section, compact: true);
        }
      },
    );
  }

  Widget _bottomNavigationBar(
    BuildContext context, {
    required List<WorkspaceSection> sections,
    required int selectedIndex,
    required bool highlighted,
    required void Function(WorkspaceSection section) onSelect,
  }) {
    final colors = Theme.of(context).colorScheme;
    final diagnostics = widget.debugTools;
    // 参考图里选中段负责表达状态，图标统一用高对比的前景色，不用主题色抢焦点。
    final unselected = colors.onSurface.withValues(alpha: 0.82);
    final selectedColor = highlighted ? colors.onSurface : unselected;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Common tap handling for both the glass bar and the plain fallback.
    void handleTap(int index) {
      if (index >= sections.length) {
        if (diagnostics != null) _openDebugTools(diagnostics);
        return;
      }
      if (index != selectedIndex) {
        unawaited(VibrationManager.instance.performClick());
      }
      onSelect(sections[index]);
    }

    // 滚动只改变标签文字与回顶按钮，不再让导航整条滑出屏幕。
    return ValueListenableBuilder<bool>(
      key: const ValueKey('workspace-bottom-navigation'),
      valueListenable: _scrollTop.awayFromTop,
      builder: (context, canScrollToTop, _) {
        final showLabels = !canScrollToTop;
        if (widget.glassIntensity == GlassIntensityPreference.off) {
          return _plainBottomNavigationBar(
            context,
            sections: sections,
            selectedIndex: selectedIndex,
            highlighted: highlighted,
            showLabels: showLabels,
            onTap: handleTap,
          );
        }

        // 参考图（带文字状态）实测比例，H 为胶囊高度：项宽 1.566H、圆形
        // 按钮 H、按钮与胶囊间隙 0.35H、左右外边距各 0.42H。无文字状态按
        // 要求用 2:1 的项宽。两个状态都由 H 反推，保证总能塞进可用宽度。
        return LayoutBuilder(
          builder: (context, constraints) {
            const labeledAspect = 1.566;
            const compactAspect = 2.0;
            const buttonRatio = 1.0;
            const gapRatio = 0.35;
            const edgeRatio = 0.42;
            final tabCount = sections.length + (diagnostics == null ? 0 : 1);
            // 高度按「所有可隐藏入口都显示」的槽位数反推：设置里关掉精选或
            // 动态只应让胶囊变短，不能让整条导航长高。开关打开时槽位数不变，
            // 所以高度恒定、宽度随实际项数收缩。
            final slotCount =
                tabCount +
                (widget.showFeaturedNavigation ? 0 : 1) +
                (widget.showDynamicNavigation ? 0 : 1);
            final maxWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 400.0;
            double heightFor(double aspect) =>
                maxWidth /
                (slotCount * aspect + buttonRatio + gapRatio + edgeRatio * 2);
            final compactHeight = heightFor(compactAspect)
                .clamp(34.0, 56.0)
                .toDouble();
            final labeledHeight = heightFor(labeledAspect)
                .clamp(compactHeight, 72.0)
                .toDouble();

            return TweenAnimationBuilder<double>(
              // begin 与 end 都取目标：状态在动画中途反转时，补间会从当前进度
              // 继续，不会跳回起点。同一条进度同时驱动标签与胶囊尺寸，
              // 两者共用 320ms easeInOutCubic 的主节奏。
              tween: Tween(
                begin: canScrollToTop ? 1.0 : 0.0,
                end: canScrollToTop ? 1.0 : 0.0,
              ),
              duration: shouldReduceMotion(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 320),
              curve: Curves.easeInOutCubic,
              builder: (context, progress, _) {
                final t = progress.clamp(0.0, 1.0).toDouble();
                final labelReveal = 1 - Curves.easeInOutCubic.transform(t);
                final barHeight =
                    compactHeight +
                    (labeledHeight - compactHeight) * labelReveal;
                final tabWidth =
                    compactHeight * compactAspect +
                    (labeledHeight * labeledAspect -
                            compactHeight * compactAspect) *
                        labelReveal;
                final horizontalPadding = barHeight * edgeRatio;
                final spacing = barHeight * gapRatio;
                final indicatorVerticalInset = barHeight * 0.09;
                final iconSize = barHeight * 0.44;
                final labelFontSize = (barHeight * 0.24)
                    .clamp(10.0, 13.0)
                    .toDouble();
                // 常驻搜索按钮：直径与胶囊等高，间隙由 spacing 让出，和
                // 参考图一样与胶囊分成两块独立的玻璃。
                final extraButton = GlassTabBarExtraButton(
                  icon: Icon(
                    BiliIcons.search,
                    size: iconSize,
                    color: colors.onSurface,
                  ),
                  label: '搜索',
                  onTap: _openSearch,
                  iconColor: colors.onSurface,
                  size: barHeight,
                  placement: GlassExtraButtonPlacement.right,
                );

                // 胶囊 + 间隙 + 圆按钮 + 两侧外边距作为一个整体居中；项数
                // 少于基准槽位时整条变短并保持水平居中，而不是把空隙甩给
                // 某一边。
                final barWidth =
                    (tabCount * tabWidth +
                            spacing +
                            barHeight * buttonRatio +
                            horizontalPadding * 2)
                        .clamp(0.0, maxWidth)
                        .toDouble();
                return Center(
                  heightFactor: 1,
                  child: SizedBox(
                    width: barWidth,
                    child: GlassTabBar.bottom(
                      tabs: [
                        for (final section in sections)
                          GlassTab(
                            // 文字并进图标子树，才能随同一条进度淡出并收起占位；
                            // GlassTab.label 是布尔式显示，做不出连续的显隐。
                            icon: _bottomNavigationItem(
                              _sectionIcon(section),
                              label: section.label,
                              reveal: labelReveal,
                              iconSize: iconSize,
                              labelFontSize: labelFontSize,
                              color: unselected,
                              key: ValueKey('workspace-bottom-${section.name}'),
                            ),
                            activeIcon: _bottomNavigationItem(
                              _sectionIcon(section, selected: true),
                              label: section.label,
                              reveal: labelReveal,
                              iconSize: iconSize,
                              labelFontSize: labelFontSize,
                              color: selectedColor,
                            ),
                            semanticLabel: section.label,
                          ),
                        if (diagnostics != null)
                          GlassTab(
                            icon: _bottomNavigationItem(
                              diagnostics.icon,
                              label: diagnostics.label,
                              reveal: labelReveal,
                              iconSize: iconSize,
                              labelFontSize: labelFontSize,
                              color: unselected,
                              key: const ValueKey(
                                'workspace-bottom-debug-tools',
                              ),
                            ),
                            activeIcon: _bottomNavigationItem(
                              diagnostics.icon,
                              label: diagnostics.label,
                              reveal: labelReveal,
                              iconSize: iconSize,
                              labelFontSize: labelFontSize,
                              color: selectedColor,
                            ),
                            semanticLabel: diagnostics.label,
                          ),
                      ],
                      selectedIndex: selectedIndex,
                      showIndicator: highlighted,
                      magnification: highlighted ? 1.08 : 1,
                      selectedIconColor: selectedColor,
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
                      horizontalPadding: horizontalPadding,
                      tabWidth: tabWidth,
                      tabPadding: EdgeInsets.zero,
                      indicatorExpansion: EdgeInsets.symmetric(
                        vertical: indicatorVerticalInset,
                      ),
                      indicatorBorderRadius:
                          (barHeight - indicatorVerticalInset * 2) / 2,
                      iconSize: iconSize,
                      spacing: spacing,
                      onTabSelected: handleTap,
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  /// 「关闭」玻璃效果时的普通材质导航。
  ///
  /// 位置、安全区与显隐动画仍由 `GlassScaffold` 的槽位负责；这里只把同一组
  /// 目的地画成普通 `Material + InkWell`，保持 key、标签、选中色和震动反馈
  /// 与玻璃形态一致，用户切换强度时导航语义不发生变化。
  Widget _plainBottomNavigationBar(
    BuildContext context, {
    required List<WorkspaceSection> sections,
    required int selectedIndex,
    required bool highlighted,
    required bool showLabels,
    required void Function(int index) onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    final diagnostics = widget.debugTools;
    final unselected = colors.onSurface.withValues(alpha: 0.72);
    final selectedColor = highlighted ? colors.primary : unselected;
    Widget entry({
      required IconData icon,
      required String label,
      required Key key,
      required bool selected,
      required int index,
    }) => Expanded(
      child: Semantics(
        button: true,
        selected: highlighted && selected,
        label: label,
        child: InkWell(
          key: key,
          onTap: () => onTap(index),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? selectedColor : unselected,
              ),
              if (showLabels)
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: selected ? selectedColor : unselected,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return Material(
      color: colors.surfaceContainerHigh,
      child: SizedBox(
        height: showLabels ? 60 : 52,
        child: Row(
          children: [
            for (var i = 0; i < sections.length; i++)
              entry(
                icon: _sectionIcon(
                  sections[i],
                  selected: highlighted && i == selectedIndex,
                ),
                label: sections[i].label,
                key: ValueKey('workspace-bottom-${sections[i].name}'),
                selected: highlighted && i == selectedIndex,
                index: i,
              ),
            if (diagnostics != null)
              entry(
                icon: diagnostics.icon,
                label: diagnostics.label,
                key: const ValueKey('workspace-bottom-debug-tools'),
                selected: false,
                index: sections.length,
              ),
            // 与玻璃形态保持同一组入口：右侧常驻搜索按钮。
            SizedBox(
              width: 52,
              child: IconButton(
                key: const ValueKey('workspace-bottom-search'),
                onPressed: _openSearch,
                tooltip: '搜索',
                icon: Icon(BiliIcons.search, size: 20, color: unselected),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 底部导航项：图标 + 可连续收放的文字。
  ///
  /// 文字不走 `GlassTab.label`（那是布尔式显示，做不出连续动画），而是并进
  /// 图标子树，由同一条进度同时控制透明度和占位高度；语义交给
  /// `GlassTab.semanticLabel`，两种形态下读屏结果一致。
  Widget _bottomNavigationItem(
    IconData icon, {
    required String label,
    required double reveal,
    required double iconSize,
    required double labelFontSize,
    required Color color,
    Key? key,
  }) {
    final visible = reveal.clamp(0.0, 1.0).toDouble();
    return Column(
      key: key,
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: iconSize, color: color),
        // 高度因子与透明度共用同一条进度：文字不是突然出现/消失，而是淡出时
        // 同时把占位收干净，胶囊高度才能连续变化。
        ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: visible,
            child: Opacity(
              opacity: visible,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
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
          ),
        ),
      ],
    );
  }

  Widget _tabStrip(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerLow,
      child: SizedBox(
        key: const ValueKey('workspace-tabs-toolbar'),
        height: workspaceHeaderVisibleForPlatform(Theme.of(context).platform)
            ? desktopCaptionHeight
            : 42,
        child: Row(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => Row(
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: (constraints.maxWidth - 66).clamp(
                          0,
                          double.infinity,
                        ),
                      ),
                      child: _horizontalTabs(
                        key: const ValueKey('workspace-tab-strip'),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final tab in _workspace.visibleTabs)
                              _tab(context, tab),
                          ],
                        ),
                      ),
                    ),
                    if (!_dualTabs)
                      SizedBox(
                        width: 42,
                        child: Tooltip(
                          message: shortcutHint(
                            widget.shortcuts,
                            ShortcutAction.newTab,
                            '新建标签页',
                          ),
                          child: GlassIconButton(
                            key: const ValueKey('new-workspace-tab'),
                            semanticLabel: '新建标签页',
                            size: 32,
                            iconSize: 18,
                            onPressed: _newTab,
                            icon: const Icon(Icons.add),
                          ),
                        ),
                      ),
                    Expanded(
                      child:
                          widget.dragRegionBuilder?.call(
                            context,
                            const SizedBox.expand(),
                          ) ??
                          const SizedBox.expand(),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.windowControlsBuilder case final builder?
                when workspaceHeaderVisible)
              builder(context),
          ],
        ),
      ),
    );
  }

  Widget _backButton({bool caption = false}) => caption
      ? DesktopCaptionButton(
          key: const ValueKey('workspace-back'),
          tooltip: '返回上一页',
          onPressed: _canGoBack ? _goBack : null,
          icon: Icons.arrow_back_rounded,
        )
      : IconButton(
          key: const ValueKey('workspace-back'),
          tooltip: '返回上一页',
          onPressed: _canGoBack ? _goBack : null,
          icon: const Icon(Icons.arrow_back, size: 20),
        );

  Widget _homeButton({bool caption = false}) => caption
      ? DesktopCaptionButton(
          key: const ValueKey('workspace-playback-home'),
          tooltip: '回到主页',
          onPressed: _playbackHome,
          icon: Icons.home_outlined,
        )
      : IconButton(
          key: const ValueKey('workspace-playback-home'),
          tooltip: '回到主页',
          onPressed: _playbackHome,
          icon: const Icon(Icons.home_outlined, size: 20),
        );

  Widget _horizontalTabs({
    required Key key,
    required Widget child,
    EdgeInsetsGeometry padding = EdgeInsets.zero,
    bool fadeEdge = false,
  }) {
    final view = ScrollConfiguration(
      behavior: const SmoothScrollBehavior(horizontalMouseWheel: true),
      child: SingleChildScrollView(
        key: key,
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: child,
      ),
    );
    // 行内放不下的标签在右边缘渐隐，提示还能横向滑动。
    return fadeEdge ? EdgeFade(child: view) : view;
  }

  Widget _tab(BuildContext context, WorkspaceTab tab) {
    final selected = tab.id == _frameTab(context).id;
    final canCloseWithMouse = !_singlePage && !_dualTabs && !tab.pinned;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      key: _tabKeys.putIfAbsent((
        _frameTab(context).id,
        _viewKey(_frameTab(context)).$2,
        tab.id,
      ), GlobalKey.new),
      padding: const EdgeInsets.only(left: 3, top: 4),
      child: GestureDetector(
        supportedDevices: const {PointerDeviceKind.mouse},
        onTertiaryTapUp: canCloseWithMouse && widget.closeTabOnMiddleClick
            ? (_) => _closeTab(tab.id)
            : null,
        onSecondaryTapUp: canCloseWithMouse && widget.closeTabOnRightClick
            ? (_) => _closeTab(tab.id)
            : null,
        onDoubleTap: canCloseWithMouse && widget.closeTabOnDoubleClick
            ? () => _closeTab(tab.id)
            : null,
        child: Material(
          color: selected ? colors.surface : Colors.transparent,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
          child: InkWell(
            key: ValueKey('workspace-tab-${tab.id}'),
            onTap: () => _selectTab(tab.id),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
            child: Semantics(
              selected: selected,
              button: true,
              child: SizedBox(
                width: tab.pinned ? 116 : 176,
                height: 38,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Icon(_tabIcon(tab), size: 15),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _dualTabs && !tab.isPlayback
                            ? '浏览 · ${tab.title}'
                            : tab.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    if (widget.playbackManager case final manager?
                        when tab.isPlayback &&
                            WorkspaceActivity.isVisible(context))
                      _TabSoundButton(manager: manager, tab: tab),
                    if (!tab.pinned && (!_dualTabs || tab.isPlayback))
                      IconButton(
                        key: ValueKey('close-workspace-tab-${tab.id}'),
                        tooltip: '关闭${tab.title}',
                        onPressed: () => _closeTab(tab.id),
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.close, size: 13),
                      )
                    else
                      const SizedBox(width: 12),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  IconData _tabIcon(WorkspaceTab tab) => switch (tab.location.path) {
    '/'
        when sectionForLocation(tab.location, compact: false) ==
            WorkspaceSection.dynamic =>
      _sectionIcon(WorkspaceSection.dynamic),
    '/featured' => _sectionIcon(WorkspaceSection.featured),
    '/me' => _sectionIcon(WorkspaceSection.mine),
    '/messages' => _sectionIcon(WorkspaceSection.messages),
    '/downloads' => _sectionIcon(WorkspaceSection.downloads),
    '/search' => BiliIcons.search,
    '/history' => BiliIcons.history,
    '/settings' => _sectionIcon(WorkspaceSection.settings),
    _ =>
      tab.isProfile
          ? Icons.person_outline
          : tab.isPlayback
          ? BiliIcons.playCount
          : BiliIcons.home,
  };

  /// 是否由工具行承担频道标签（窄屏首页）。
  ///
  /// 搜索框移走后工具行只剩头像，空出来的横向空间交给频道标签；这类页面
  /// 不再单独渲染一行页头，内容整体上移。
  bool _channelBarInTools(WorkspaceTab tab) =>
      tab.location.path != '/search' &&
      !tab.isPlayback &&
      !tab.isProfile &&
      !tab.hasOwnNavigation &&
      !tab.isMessages &&
      sectionForLocation(tab.location, compact: _compactChannels) ==
          WorkspaceSection.home;

  Widget? _channelBar(BuildContext context, {required bool compact}) {
    final active = _frameTab(context);
    if (active.location.path == '/history' ||
        active.location.path == '/downloads' ||
        active.location.path == '/messages' ||
        active.location.path == '/settings' ||
        active.location.path == '/me') {
      return null;
    }
    if (!_compactChannels &&
        active.location.queryParameters['channel'] == 'live') {
      return _liveSectionBar(context);
    }
    final selected = active.isBrowse
        ? HomeChannel.primaryValues
              .where(
                (channel) =>
                    channel.name ==
                    (active.location.queryParameters['channel'] == 'ranking'
                        ? 'popular'
                        : active.location.queryParameters['channel'] ??
                              'recommended'),
              )
              .firstOrNull
        : null;
    final section = sectionForLocation(
      active.location,
      compact: _compactChannels,
    );
    final tabs = channelsForSection(section, compact: _compactChannels);
    final equalWidthTabs = compact && section == WorkspaceSection.dynamic;
    return SizedBox(
      height: 46,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final buttonStyle = PageTabStyle.buttonStyle(
            context,
            fontSize: 14,
          ).copyWith(minimumSize: WidgetStatePropertyAll(const Size(48, 34)));
          return _horizontalTabs(
            key: const ValueKey('home-channel-strip'),
            fadeEdge: true,
            padding: equalWidthTabs
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(horizontal: 10),
            child: PagingTabStrip<HomeChannel>(
              tabs: tabs,
              value: selected,
              progress: _pagingFor(active),
              onSelected: _selectChannel,
              itemKey: (channel) => ValueKey('channel-${channel.name}'),
              spacing: equalWidthTabs ? 0 : 3,
              buttonStyle: buttonStyle.copyWith(
                fixedSize: equalWidthTabs
                    ? WidgetStatePropertyAll(
                        Size.fromWidth(constraints.maxWidth / tabs.length),
                      )
                    : null,
              ),
              labelBuilder: (context, channel) => PageTabStyle.label(
                channel.label,
                icon: _channelIcon(channel),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _liveSectionBar(BuildContext context) {
    final sections = HomeChannel.live.sections;
    final requested = _frameTab(context).location.queryParameters['section'];
    final selected = sections.contains(requested) ? requested : sections.first;
    return SizedBox(
      height: PageTabStyle.barHeight,
      child: _horizontalTabs(
        key: const ValueKey('workspace-live-section-strip'),
        fadeEdge: true,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: PagingTabStrip<String>(
          tabs: sections,
          value: selected,
          onSelected: _selectLiveSection,
          itemKey: (section) => ValueKey('workspace-live-section-$section'),
          buttonStyle: PageTabStyle.buttonStyle(context, fontSize: 14),
          labelBuilder: (context, section) => PageTabStyle.label(
            section,
            icon: switch (section) {
              '我的关注' => Icons.favorite_border_rounded,
              '观看记录' => Icons.history_rounded,
              _ => Icons.live_tv_outlined,
            },
          ),
        ),
      ),
    );
  }

  /// 搜索页的页面级 header：返回/账号工具条 + 关键词条 + 分类标签。
  ///
  /// 只有 `/search` 会通过 [WorkspacePageHeader.wrap] 请求它。关键词条是只读
  /// 的入口，点它打开与底部搜索按钮同一个搜索发现页，因此结果页改词和首次
  /// 搜索走的是同一条路径。
  Widget _searchHeader(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _tools(context, navigation: _searchEntryPill(context)),
      const SearchCategoryBar(),
    ],
  );

  /// 只读关键词条：外观沿用输入框，点击打开搜索发现页。
  Widget _searchEntryPill(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final query = _frameTab(context).location.queryParameters['q'] ?? '';
    final hasQuery = query.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Material(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('search-page-entry'),
          onTap: _openSearch,
          child: SizedBox(
            height: 36,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Icon(
                  BiliIcons.search,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hasQuery ? query : '搜索视频、UP 主、番剧',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: hasQuery
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _goSearch(String query) {
    final target = query.trim();
    if (target.isEmpty) return;
    final location = _frameTab(context).location;
    if (location.path == '/search' &&
        (location.queryParameters['q'] ?? '') == target) {
      return;
    }
    context.go(Uri(path: '/search', queryParameters: {'q': target}).toString());
  }

  bool _navigationToolsVisible(BuildContext context, {required bool compact}) =>
      switch (sectionForLocation(_frameTab(context).location, compact: false)) {
        WorkspaceSection.dynamic => !compact,
        WorkspaceSection.mine ||
        WorkspaceSection.messages ||
        WorkspaceSection.downloads ||
        WorkspaceSection.settings => false,
        _ => true,
      };

  Widget _navigationHeader(
    BuildContext context,
    BoxConstraints constraints,
    Widget? navigation, {
    bool? showTools,
    bool compact = false,
  }) {
    if (!(showTools ?? _navigationToolsVisible(context, compact: compact))) {
      // 设置页把返回键放进了自己的标题行（与标题、恢复默认、导出同一行），
      // 这里不再补一行只有箭头的空行。
      if (navigation == null &&
          (_dualTabs || _singlePage) &&
          widget.windowControlsBuilder == null &&
          _frameShowsBack(context) &&
          !const {
            '/me',
            '/settings',
          }.contains(_frameTab(context).location.path)) {
        return SizedBox(
          key: const ValueKey('workspace-page-back-header'),
          height: 42,
          child: Align(alignment: Alignment.centerLeft, child: _backButton()),
        );
      }
      return navigation ?? const SizedBox.shrink();
    }
    return compact || constraints.maxWidth < 760
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [_tools(context), ?navigation],
          )
        : _tools(context, navigation: navigation, inlineNavigation: true);
  }

  IconData _channelIcon(HomeChannel channel) => switch (channel) {
    HomeChannel.recommended => BiliIcons.home,
    HomeChannel.popular => Icons.local_fire_department_outlined,
    HomeChannel.dynamic => Icons.rss_feed_rounded,
    HomeChannel.videoDynamic => Icons.video_library_outlined,
    HomeChannel.bangumi => Icons.live_tv_outlined,
    HomeChannel.guochuang => Icons.animation_outlined,
    HomeChannel.live => Icons.live_tv,
    HomeChannel.cinema => Icons.movie_outlined,
    HomeChannel.categories => BiliIcons.categories,
    HomeChannel.ranking => BiliIcons.ranking,
    HomeChannel.watchLater => BiliIcons.watchLater,
    HomeChannel.favorites => BiliIcons.favorite,
  };

  Widget _tools(
    BuildContext context, {
    Widget? navigation,
    bool inlineNavigation = false,
  }) => SizedBox(
    key: const ValueKey('workspace-common-tools'),
    height: inlineNavigation ? 46 : 52,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_frameShowsBack(context) &&
                  widget.windowControlsBuilder == null)
                _backButton(),
              if (widget.accountBuilder case final builder?) ...[
                builder(context),
                const SizedBox(width: 5),
              ],
            ],
          ),
          if (navigation != null)
            Expanded(child: navigation)
          else
            const Spacer(),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 5),
              if (_frameTab(context).location.path != '/' &&
                  _frameTab(context).location.path != '/search' &&
                  !_compactChannels) ...[
                _tool('观看历史', BiliIcons.history, '/history'),
                _tool('下载', Icons.download_outlined, '/downloads'),
                _tool('设置', BiliIcons.settings, '/settings'),
              ],
            ],
          ),
        ],
      ),
    ),
  );
  Widget _tool(String tooltip, IconData icon, String route) => IconButton(
    tooltip: tooltip,
    onPressed: () => route == '/settings'
        ? _selectSection(WorkspaceSection.settings, compact: false)
        : context.go(route),
    constraints: const BoxConstraints.tightFor(width: 34, height: 34),
    padding: EdgeInsets.zero,
    icon: Icon(icon, size: 18),
  );
}

class _TabSoundButton extends StatelessWidget {
  const _TabSoundButton({required this.manager, required this.tab});

  final PlaybackManager manager;
  final WorkspaceTab tab;

  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: manager.sessionChanges,
    builder: (context, _) {
      final session = manager.sessionFor(tab.id);
      if (session == null) return const SizedBox.shrink();
      return PlaybackSnapshotBuilder(
        snapshots: session.snapshots,
        select: (snapshot) =>
            (snapshot.phase == PlaybackPhase.playing, snapshot.volume == 0),
        builder: (context, snapshot) {
          if (snapshot.phase != PlaybackPhase.playing) {
            return const SizedBox.shrink();
          }
          final muted = snapshot.volume == 0;
          return IconButton(
            tooltip: muted ? '取消标签页静音' : '将标签页静音',
            onPressed: () => session.toggleMute(tabOnly: true),
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            padding: EdgeInsets.zero,
            icon: Icon(
              muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
              size: 16,
            ),
          );
        },
      );
    },
  );
}
