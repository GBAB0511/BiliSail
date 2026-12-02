import '../../../core/presentation/motion_preferences.dart';

import 'dart:async';

import '../../../domain/course_address.dart';

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/window_size_policy.dart';
import '../../../shared/ui/bili_icons.dart';
import '../application/search_discovery_controller.dart';
import 'search_discovery_panel.dart';

final class SearchEntryHeader extends StatefulWidget {
  const SearchEntryHeader({
    super.key,
    required this.controller,
    required this.onSearch,
    this.leading,
    this.trailing,
    this.navigation,
    this.inlineNavigation = false,
  });
  final TextEditingController controller;
  final ValueChanged<String> onSearch;
  final Widget? leading, trailing, navigation;
  final bool inlineNavigation;
  @override
  State<SearchEntryHeader> createState() => _SearchEntryHeaderState();
}

final class _SearchEntryHeaderState extends State<SearchEntryHeader> {
  final _overlay = OverlayPortalController();
  final _focus = FocusNode();
  final _tapGroup = Object();
  bool _open = false;
  bool _searchPageOpen = false;
  bool _useSearchPage = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (_focus.hasFocus && !_useSearchPage) _show();
  }

  void _show() {
    if (_open) return;
    setState(() => _open = true);
    _overlay.show();
  }

  void _showCollapsed() {
    _show();
    // The collapsed button expands into the field; hand focus over so typing
    // works immediately, matching a direct tap on the field.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focus.canRequestFocus) _focus.requestFocus();
    });
  }

  void _close() {
    if (!_open) return;
    _overlay.hide();
    _focus.unfocus();
    setState(() => _open = false);
  }

  void _submit(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    _close();
    widget.controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    if (CourseAddress.parse(Uri.tryParse(query)) != null) {
      widget.onSearch(query);
      return;
    }
    unawaited(
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(searchDiscoveryControllerProvider.notifier).remember(query),
    );
    widget.onSearch(query);
  }

  Future<void> _openSearchPage() async {
    if (_searchPageOpen) return;
    _searchPageOpen = true;
    _focus.unfocus();
    final container = ProviderScope.containerOf(context, listen: false);
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: Theme.of(context).platform != TargetPlatform.iOS,
        builder: (context) => UncontrolledProviderScope(
          container: container,
          child: _SearchPage(
            initialQuery: widget.controller.text,
            onChanged: (value) {
              if (mounted) widget.controller.text = value;
            },
          ),
        ),
      ),
    );
    _searchPageOpen = false;
    if (mounted && result != null) _submit(result);
  }

  @override
  void didUpdateWidget(covariant SearchEntryHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) _close();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final useSearchPage = _useSearchPage =
          WindowSizePolicy.isMobile(Theme.of(context).platform) ||
          constraints.maxWidth < WindowSizePolicy.expandedWidth;
      if (useSearchPage && _open) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _useSearchPage) _close();
        });
      }
      final inline = widget.inlineNavigation;
      final duration = shouldReduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 260);
      final maxWidth = constraints.maxWidth;
      final expandedWidth = math.min(480.0, maxWidth - 20);
      // 单行布局宽度不足以同时容纳导航和搜索框时，搜索收成按钮钉在最右。
      // The inset leaves room for the channel strip to stay tappable.
      final collapsed = inline && maxWidth < 900;
      final dockWidth = collapsed
          ? 44.0
          : (maxWidth >= 1300 ? 470.0 : 380.0);

      Widget searchTool({required bool button}) {
        if (button) {
          return IconButton(
            key: const ValueKey('workspace-search'),
            tooltip: '搜索',
            onPressed: useSearchPage ? _openSearchPage : _showCollapsed,
            icon: const Icon(BiliIcons.search, size: 18),
          );
        }
        return OverlayPortal.overlayChildLayoutBuilder(
          controller: _overlay,
          overlayChildBuilder: _buildOverlay,
          child: TapRegion(
            groupId: _tapGroup,
            onTapOutside: (_) => _close(),
            child: SizedBox(
              height: 36,
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): _close,
                },
                child: _SearchFieldScrollBoundary(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: widget.controller,
                    builder: (context, value, child) => TextField(
                      key: const ValueKey('workspace-search'),
                      controller: widget.controller,
                      focusNode: _focus,
                      readOnly: useSearchPage,
                      onTap: useSearchPage ? _openSearchPage : _show,
                      textInputAction: TextInputAction.search,
                      style: const TextStyle(fontSize: 13),
                      onSubmitted: _submit,
                      decoration: InputDecoration(
                        hintText: '搜索视频、UP 主、番剧',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (value.text.isNotEmpty)
                              IconButton(
                                tooltip: '清空输入',
                                onPressed: () {
                                  widget.controller.clear();
                                  if (!useSearchPage) _focus.requestFocus();
                                },
                                icon: const Icon(Icons.close, size: 18),
                              ),
                            IconButton(
                              tooltip: '搜索',
                              onPressed: useSearchPage
                                  ? _openSearchPage
                                  : () =>
                                        widget.controller.text.trim().isEmpty
                                      ? _show()
                                      : _submit(widget.controller.text),
                              icon: const Icon(BiliIcons.search, size: 18),
                            ),
                          ],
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

      final buttonMode = collapsed && !_open;
      final tool = searchTool(button: buttonMode);
      return SizedBox(
        height: inline ? 46 : 52,
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    ?widget.leading,
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, searchConstraints) {
                          // In the two-row (narrow) layout the field keeps its
                          // original behavior: fill the remaining width and
                          // stay put. Docking and fade only apply to the inline
                          // single-row layout.
                          final searchWidth = !inline
                              ? searchConstraints.maxWidth
                              : _open
                              ? math.min(
                                  expandedWidth - 20,
                                  searchConstraints.maxWidth,
                                )
                              : math.min(
                                  dockWidth - 20,
                                  searchConstraints.maxWidth,
                                );
                          // Navigation starts right after the account column and
                          // runs under the search area; its trailing edge fades.
                          // The search docks at the far right and slides to the
                          // header center while the overlay is open.
                          final left = !inline
                              ? 0.0
                              : _open
                              ? math.max(
                                  0.0,
                                  (maxWidth - expandedWidth) / 2 -
                                      (maxWidth -
                                          searchConstraints.maxWidth -
                                          20),
                                )
                              : searchConstraints.maxWidth - searchWidth;
                          final searchSlot = AnimatedPositioned(
                            duration: duration,
                            curve: Curves.easeInOutCubic,
                            left: buttonMode ? null : left,
                            top: 0,
                            bottom: 0,
                            width: buttonMode ? null : searchWidth,
                            right: buttonMode ? 0 : null,
                            child: Row(
                              mainAxisSize: buttonMode
                                  ? MainAxisSize.min
                                  : MainAxisSize.max,
                              mainAxisAlignment: buttonMode
                                  ? MainAxisAlignment.end
                                  : MainAxisAlignment.start,
                              children: [
                                if (buttonMode) ...[
                                  ?widget.trailing,
                                  tool,
                                ] else ...[
                                  Expanded(child: tool),
                                  if (widget.trailing case final trailing?)
                                    _collapsingTool(
                                      trailing,
                                      inline: inline,
                                      duration: duration,
                                    ),
                                ],
                              ],
                            ),
                          );
                          return Stack(
                            children: [
                              if (inline && widget.navigation != null)
                                Positioned.fill(
                                  child: _fadingNavigation(
                                    widget.navigation!,
                                    fadeWidth: buttonMode ? 44 : searchWidth,
                                    open: _open,
                                    duration: duration,
                                  ),
                                ),
                              searchSlot,
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _buildOverlay(BuildContext context, OverlayChildLayoutInfo info) {
    final rect = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    // Scaffold consumes the keyboard inset for its body. The portal still
    // paints in the Navigator's overlay, which retains the scaled view inset.
    final overlayMedia = Overlay.of(context).context
        .getElementForInheritedWidgetOfExactType<MediaQuery>();
    final keyboardInset = overlayMedia == null
        ? MediaQuery.viewInsetsOf(context).bottom
        : (context.dependOnInheritedElement(
            overlayMedia,
          ) as MediaQuery).data.viewInsets.bottom;
    final height = math.max(
      0.0,
      math.min(
        520.0,
        info.overlaySize.height - keyboardInset - rect.bottom - 16,
      ),
    );
    return Positioned(
      left: rect.left,
      top: rect.bottom + 6,
      width: rect.width,
      child: Visibility(
        visible: height > 0,
        maintainState: true,
        child: TapRegion(
          groupId: _tapGroup,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): _close,
              },
              child: Material(
                elevation: 8,
                shadowColor: Colors.black26,
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: SearchDiscoveryPanel(
                  controller: widget.controller,
                  onSearch: _submit,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fadingNavigation(
    Widget child, {
    required double fadeWidth,
    required bool open,
    required Duration duration,
  }) => IgnorePointer(
    ignoring: open,
    child: ExcludeFocus(
      excluding: open,
      child: ExcludeSemantics(
        excluding: open,
        child: TweenAnimationBuilder<double>(
          duration: duration,
          tween: Tween(end: open ? 1 : 0),
          builder: (context, value, child) => Opacity(
            opacity: 1 - value,
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: value * 5,
                sigmaY: value * 5,
              ),
              child: child,
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final fadeStart = width > 0
                  ? (1 - (fadeWidth + 8) / width).clamp(0.0, 1.0)
                  : 1.0;
              return ShaderMask(
                shaderCallback: (bounds) => LinearGradient(
                  colors: const [
                    Color(0xFFFFFFFF),
                    Color(0xFFFFFFFF),
                    Color(0x00FFFFFF),
                  ],
                  stops: [0.0, fadeStart, 1.0],
                ).createShader(bounds),
                blendMode: BlendMode.dstIn,
                child: child,
              );
            },
          ),
        ),
      ),
    ),
  );

  Widget _collapsingTool(
    Widget child, {
    required bool inline,
    required Duration duration,
  }) => TweenAnimationBuilder<double>(
    duration: duration,
    tween: Tween(end: inline && _open ? 0 : 1),
    child: child,
    builder: (context, value, child) => ClipRect(
      child: Align(
        widthFactor: value,
        child: IgnorePointer(
          ignoring: inline && _open,
          child: ExcludeFocus(
            excluding: inline && _open,
            child: Opacity(opacity: value, child: child),
          ),
        ),
      ),
    ),
  );
}

final class _SearchFieldScrollBoundary extends SingleChildRenderObjectWidget {
  const _SearchFieldScrollBoundary({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSearchFieldScrollBoundary();
}

final class _RenderSearchFieldScrollBoundary extends RenderProxyBox {
  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    // The entry is already visible when tapped. Let the field scroll its own
    // text, but keep caret reveal requests out of the page's nested scroll view.
  }
}

final class _SearchPage extends StatefulWidget {
  const _SearchPage({required this.initialQuery, required this.onChanged});
  final String initialQuery;
  final ValueChanged<String> onChanged;
  @override
  State<_SearchPage> createState() => _SearchPageState();
}

final class _SearchPageState extends State<_SearchPage> {
  late final _text = TextEditingController(text: widget.initialQuery);
  (Size, double)? _safeAreaViewport;
  late EdgeInsets _safeAreaPadding;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => widget.onChanged(_text.text));
  }

  void _submit(String value) {
    if (value.trim().isNotEmpty) Navigator.of(context).pop(value.trim());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final viewport = (media.size, media.devicePixelRatio);
    // Android can change side system-bar insets with the IME. Keep the
    // resting safe area for this viewport and let Scaffold avoid the keyboard.
    if (_safeAreaViewport != viewport || media.viewInsets.bottom == 0) {
      _safeAreaViewport = viewport;
      _safeAreaPadding = media.viewPadding;
    }
    return MediaQuery(
      data: media.copyWith(
        padding: _safeAreaPadding.copyWith(bottom: media.padding.bottom),
        viewPadding: _safeAreaPadding.copyWith(
          bottom: media.viewPadding.bottom,
        ),
      ),
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) => Scaffold(
    key: const ValueKey('search-discovery-page'),
    appBar: AppBar(
      leading: BackButton(onPressed: () => Navigator.of(context).pop()),
      titleSpacing: 0,
      title: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _text,
        builder: (context, value, child) => TextField(
          key: const ValueKey('search-page-input'),
          controller: _text,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onSubmitted: _submit,
          decoration: InputDecoration(
            hintText: '搜索视频、UP 主、番剧',
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空输入',
                    onPressed: _text.clear,
                    icon: const Icon(Icons.close, size: 18),
                  ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => _submit(_text.text),
          child: const Text('搜索'),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: SearchDiscoveryPanel(controller: _text, onSearch: _submit),
    ),
  );
}
