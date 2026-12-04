import 'package:material_ui/material_ui.dart';

/// 滚动内容还有余量时，在对应边缘渐隐，提示「这里还能继续滑」。
///
/// 只用滚动通知判断余量，不持有 `ScrollController`：任何竖向/横向的
/// `Scrollable` 都能直接包一层，标签数量变化、尺寸变化后也会自动重算。
/// 遮罩用 [BlendMode.dstIn]，淡出的是内容本身，露出的底色与周围一致，
/// 不需要知道页面背景色。
final class EdgeFade extends StatefulWidget {
  const EdgeFade({
    super.key,
    required this.child,
    this.axis = Axis.horizontal,
    this.extent = 28,
  });

  final Widget child;
  final Axis axis;

  /// 渐隐带宽度（逻辑像素）。
  final double extent;

  @override
  State<EdgeFade> createState() => _EdgeFadeState();
}

final class _EdgeFadeState extends State<EdgeFade> {
  bool _leading = false;
  bool _trailing = false;
  Axis? _axis;

  void _sync(ScrollMetrics metrics) {
    if (metrics.axis != widget.axis) return;
    // 内容不足一屏时两端都没有余量，遮罩自然消失。
    final atStart = metrics.pixels <= metrics.minScrollExtent + 0.5;
    final atEnd = metrics.pixels >= metrics.maxScrollExtent - 0.5;
    final leading = !atStart;
    final trailing =
        !atEnd && metrics.maxScrollExtent > metrics.minScrollExtent;
    if (leading == _leading && trailing == _trailing && _axis == metrics.axis) {
      return;
    }
    setState(() {
      _leading = leading;
      _trailing = trailing;
      _axis = metrics.axis;
    });
  }

  bool _onNotification(ScrollNotification notification) {
    _sync(notification.metrics);
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    _sync(notification.metrics);
    return false;
  }

  @override
  void didUpdateWidget(covariant EdgeFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.axis != widget.axis) {
      _leading = false;
      _trailing = false;
      _axis = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetrics,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onNotification,
        child: widget.child,
      ),
    );
    if (!_leading && !_trailing) return child;
    final horizontal = widget.axis == Axis.horizontal;
    return ShaderMask(
      // 只保留内容的不透明度，颜色由内容自己决定。
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) {
        final span = horizontal ? rect.width : rect.height;
        final fade = span <= 0
            ? 0.0
            : (widget.extent / span).clamp(0.0, 0.45).toDouble();
        final colors = <Color>[
          if (_leading) Colors.white.withValues(alpha: 0),
          if (_leading) Colors.white,
          if (_trailing) Colors.white,
          if (_trailing) Colors.white.withValues(alpha: 0),
        ];
        final stops = <double>[
          if (_leading) 0,
          if (_leading) fade,
          if (_trailing) 1 - fade,
          if (_trailing) 1,
        ];
        return LinearGradient(
          begin: horizontal ? Alignment.centerLeft : Alignment.topCenter,
          end: horizontal ? Alignment.centerRight : Alignment.bottomCenter,
          colors: colors,
          stops: stops,
        ).createShader(rect);
      },
      child: child,
    );
  }
}
