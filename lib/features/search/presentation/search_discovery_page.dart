import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/motion_preferences.dart';
import '../../../shared/ui/tab_paging_motion.dart';
import 'search_discovery_panel.dart';

/// 搜索发现页：搜索入口点击后打开的全屏页面，提交后把关键词回传给调用方。
///
/// 首页不再常驻搜索框，入口收敛到底部导航右侧的常驻按钮与 `/search` 页顶部的
/// 关键词条；两处都用本页做「输入 + 热搜/历史发现」，再由调用方决定跳转什么
/// 路由，因此这一页不依赖路由状态，也不关心工作区标签。
final class SearchDiscoveryPage extends StatefulWidget {
  const SearchDiscoveryPage({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  State<SearchDiscoveryPage> createState() => _SearchDiscoveryPageState();
}

final class _SearchDiscoveryPageState extends State<SearchDiscoveryPage> {
  late final _text = TextEditingController(text: widget.initialQuery);
  late final _focus = FocusNode();
  (Size, double)? _safeAreaViewport;
  late EdgeInsets _safeAreaPadding;

  @override
  void initState() {
    super.initState();
    // tabbar 搜索按钮进入本页时，工作区页面切换动画（TabPagingMotion）还在
    // 进行中。此时请求焦点唤起的输入法与窗口动画并发，Android（实测小米
    // HyperOS + 讯飞）会跳过或丢掉 IME 动画帧，键盘呈跳变；动画结束后再唤起
    // 则正常。所以等入场动画时长过后再请求焦点；减少动画时页面立即落位，
    // 无需等待。
    WidgetsBinding.instance.addPostFrameCallback((_) => _deferredAutofocus());
  }

  void _deferredAutofocus() {
    if (!mounted) return;
    if (shouldReduceMotion(context)) {
      _focus.requestFocus();
      return;
    }
    Future.delayed(TabPagingMotion.duration, () {
      if (mounted) _focus.requestFocus();
    });
  }

  void _submit(String value) {
    final query = value.trim();
    if (query.isNotEmpty) Navigator.of(context).pop(query);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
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
          focusNode: _focus,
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
