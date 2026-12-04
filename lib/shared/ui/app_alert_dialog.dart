import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

/// A modal dialog surface drawn with the app's liquid glass.
///
/// This is the drop-in replacement for [AlertDialog]: it takes the same slots
/// (`icon`, `title`, `content`, `actions`) and lays them out the same way, but
/// the platter itself is a [GlassContainer] instead of an opaque [Material].
/// The dialog therefore sits in HIG's *functional* layer — a floating control
/// above the page — and inherits the app-wide glass intensity from
/// [GlassTheme] (`liquid_glass_widgets` renders a flat, opaque surface when the
/// intensity is switched off).
///
/// Content is deliberately not restricted: existing call sites put text,
/// [TextField]s, radio groups and small lists inside `AlertDialog.content`, and
/// those keep working because [content] is an arbitrary widget. Interactive
/// glass controls do **not** belong here — a glass container already disables
/// refraction for its whole subtree, so a nested glass button would render
/// degraded.
///
/// Always present it through `showAppDialog`, which owns the route, keyboard
/// insets and nested-navigator placement:
///
/// ```dart
/// final confirmed = await showAppDialog<bool>(
///   context: context,
///   builder: (context) => AppAlertDialog(
///     title: const Text('清空观看历史？'),
///     content: const Text('此操作无法撤销。'),
///     actions: [
///       TextButton(
///         onPressed: () => Navigator.of(context).pop(false),
///         child: const Text('取消'),
///       ),
///       FilledButton(
///         onPressed: () => Navigator.of(context).pop(true),
///         child: const Text('确认清空'),
///       ),
///     ],
///   ),
/// );
/// ```
class AppAlertDialog extends StatelessWidget {
  const AppAlertDialog({
    super.key,
    this.icon,
    this.iconColor,
    this.title,
    this.titleTextStyle,
    this.content,
    this.contentTextStyle,
    this.actions,
    this.actionsPadding,
    this.contentPadding,
    this.insetPadding = const EdgeInsets.symmetric(
      horizontal: 40,
      vertical: 24,
    ),
    this.constraints,
    this.shape,
    this.alignment,
    this.clipBehavior = Clip.antiAlias,
    this.semanticLabel,
  });

  /// Optional glyph shown above [title].
  final Widget? icon;

  final Color? iconColor;

  final Widget? title;

  final TextStyle? titleTextStyle;

  /// Arbitrary dialog body; text inside inherits [contentTextStyle].
  final Widget? content;

  final TextStyle? contentTextStyle;

  /// Action row, laid out trailing. Buttons keep their Material identity and
  /// only borrow a capsule shape from [AppAlertDialog]'s local button themes.
  final List<Widget>? actions;

  final EdgeInsetsGeometry? actionsPadding;

  /// Overrides the inset around [content]. The default keeps the iOS alert
  /// margins (24 on the sides); call sites that host a full-bleed list shrink
  /// it and take over their own spacing.
  final EdgeInsetsGeometry? contentPadding;

  final EdgeInsets insetPadding;

  /// Overrides the platter width bounds. The default keeps the iOS alert width
  /// on phones and a readable column on desktop.
  final BoxConstraints? constraints;

  final LiquidShape? shape;

  final AlignmentGeometry? alignment;

  final Clip clipBehavior;

  final String? semanticLabel;

  /// The corner radius the current platform expects from a floating platter.
  static const LiquidRoundedSuperellipse platterShape =
      LiquidRoundedSuperellipse(borderRadius: 28);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final resolvedConstraints =
        constraints ??
        BoxConstraints(minWidth: 280, maxWidth: screenWidth > 480 ? 400 : 320);

    final header = title;
    final hasHeader = header != null;
    final hasActions = actions != null && actions!.isNotEmpty;

    Widget? body = content;
    if (body != null) {
      body = DefaultTextStyle.merge(
        style:
            contentTextStyle ??
            theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.45,
            ),
        child: body,
      );
      body = Padding(
        padding:
            contentPadding ??
            EdgeInsets.fromLTRB(
              24,
              hasHeader ? 0 : 20,
              24,
              hasActions ? 20 : 24,
            ),
        // Always scrollable: the platter is capped by whatever height the
        // window leaves (keyboard up, split screen, a foldable's outer panel).
        // A body that cannot shrink would push the action row past the glass
        // edge instead of handing the user a scrollbar.
        child: body,
      );
    }

    return AnimatedPadding(
      padding: insetPadding,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: Align(
          alignment: alignment ?? Alignment.center,
          child: ConstrainedBox(
            constraints: resolvedConstraints,
            child: Semantics(
              label: semanticLabel,
              scopesRoute: false,
              child: GlassContainer(
                useOwnLayer: true,
                shape: shape ?? platterShape,
                padding: EdgeInsets.zero,
                clipBehavior: clipBehavior,
                // A dialog is a dense text surface: keep the frosted cloud
                // fully opaque over whatever page sits behind the barrier so
                // background labels never ghost through the copy.
                settings:
                    (isDark
                            ? LiquidGlassSettings.ios26Dark
                            : LiquidGlassSettings.ios26Light)
                        .copyWith(frostOpacity: 1),
                child: Material(
                  type: MaterialType.transparency,
                  child: _ActionTheme(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (icon != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                            child: IconTheme.merge(
                              data: IconThemeData(
                                color: iconColor ?? colors.primary,
                                size: 24,
                              ),
                              child: Center(child: icon!),
                            ),
                          ),
                        if (hasHeader)
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              24,
                              icon != null ? 12 : 22,
                              24,
                              body == null && !hasActions ? 22 : 10,
                            ),
                            child: DefaultTextStyle.merge(
                              style:
                                  titleTextStyle ??
                                  theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSurface,
                                    height: 1.3,
                                  ),
                              textAlign: TextAlign.start,
                              child: header,
                            ),
                          ),
                        if (body != null)
                          Flexible(child: SingleChildScrollView(child: body)),
                        if (hasActions)
                          Padding(
                            padding:
                                actionsPadding ??
                                EdgeInsets.fromLTRB(
                                  16,
                                  title == null && body == null ? 16 : 0,
                                  16,
                                  16,
                                ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                for (var i = 0; i < actions!.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 8),
                                  actions![i],
                                ],
                              ],
                            ),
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
}

/// Gives Material action buttons the capsule silhouette a glass platter uses,
/// without every call site restyling its own `TextButton`/`FilledButton`.
class _ActionTheme extends StatelessWidget {
  const _ActionTheme({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const shape = StadiumBorder();
    const minimumSize = Size(64, 40);
    const padding = EdgeInsets.symmetric(horizontal: 18);
    return TextButtonTheme(
      data: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: shape,
          minimumSize: minimumSize,
          padding: padding,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      child: FilledButtonTheme(
        data: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: shape,
            minimumSize: minimumSize,
            padding: padding,
            textStyle: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        child: OutlinedButtonTheme(
          data: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              shape: shape,
              minimumSize: minimumSize,
              padding: padding,
              side: BorderSide(color: colors.outlineVariant),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
