import 'dart:math' as math;

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

/// One row of an imperative glass menu.
typedef AppMenuAction<T> = ({T value, IconData icon, String label});

/// Opens a compact glass menu anchored to a rectangle in [overlaySize].
///
/// `showMenu` paints a Material popup, which cannot carry the app's glass, and
/// `GlassMenu` is trigger-owned: it wraps the widget that opens it. Card
/// overflow buttons already forward their tap to a controller, so the menu is
/// pushed imperatively here while the panel itself stays a library
/// [GlassContainer] filled with library [GlassMenuItem] rows.
///
/// [anchor] is the trigger rectangle in the overlay's coordinate space; the
/// panel opens below it when there is room and flips above otherwise, then
/// clamps to the overlay edges.
Future<T?> showAppMenu<T>({
  required BuildContext context,
  required List<AppMenuAction<T>> actions,
  required Rect anchor,
  required Size overlaySize,
  double width = 208,
  double itemHeight = 44,
  String barrierLabel = '更多操作',

  /// 逐项判定的禁用与破坏性样式。
  ///
  /// 菜单行类型是只带 value/icon/label 的记录，调用方无法在数据里表达能力
  /// 差异，因此把两处状态判断作为谓词传进来：`null` 表示全部可用、非破坏性。
  bool Function(T value)? isEnabled,
  bool Function(T value)? isDestructive,
}) {
  if (actions.isEmpty) return Future<T?>.value();
  final navigator = Navigator.of(context);
  return navigator.push<T>(
    _GlassMenuRoute<T>(
      actions: actions,
      anchor: anchor,
      overlaySize: overlaySize,
      width: width,
      itemHeight: itemHeight,
      barrierLabel: barrierLabel,
      isEnabled: isEnabled,
      isDestructive: isDestructive,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

class _GlassMenuRoute<T> extends PopupRoute<T> {
  _GlassMenuRoute({
    required this.actions,
    required this.anchor,
    required this.overlaySize,
    required this.width,
    required this.itemHeight,
    required this.barrierLabel,
    required this.themes,
    this.isEnabled,
    this.isDestructive,
  });

  final List<AppMenuAction<T>> actions;
  final Rect anchor;
  final Size overlaySize;
  final double width;
  final double itemHeight;
  final CapturedThemes themes;
  final bool Function(T value)? isEnabled;
  final bool Function(T value)? isDestructive;

  @override
  final bool barrierDismissible = true;

  @override
  final String barrierLabel;

  /// A menu never dims the page it belongs to.
  @override
  Color? get barrierColor => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 140);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 90);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final height = actions.length * itemHeight + 12;
    final margin = 8.0;
    final below = anchor.bottom + 6;
    final above = anchor.top - height - 6;
    final openUp =
        below + height > overlaySize.height - margin && above > margin;
    final top = math.max(margin, openUp ? above : below);
    final left = math.min(
      math.max(margin, anchor.right - width),
      math.max(margin, overlaySize.width - width - margin),
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return themes.wrap(
      Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: width,
              child: _MenuPanel<T>(
                actions: actions,
                itemHeight: itemHeight,
                isDark: isDark,
                animation: animation,
                isEnabled: isEnabled,
                isDestructive: isDestructive,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(opacity: animation, child: child);
}

class _MenuPanel<T> extends StatelessWidget {
  const _MenuPanel({
    required this.actions,
    required this.itemHeight,
    required this.isDark,
    required this.animation,
    this.isEnabled,
    this.isDestructive,
  });

  final List<AppMenuAction<T>> actions;
  final double itemHeight;
  final bool isDark;
  final Animation<double> animation;
  final bool Function(T value)? isEnabled;
  final bool Function(T value)? isDestructive;

  @override
  Widget build(BuildContext context) {
    // Grow from the edge the anchor sits on, the way a native popover does.
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeIn,
    );
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
        alignment: Alignment.topRight,
        child: GlassContainer(
          useOwnLayer: true,
          shape: const LiquidRoundedSuperellipse(borderRadius: 20),
          padding: const EdgeInsets.symmetric(vertical: 6),
          clipBehavior: Clip.antiAlias,
          // Dense labels over live page content: keep the frost opaque so the
          // text underneath never ghosts through the rows.
          settings:
              (isDark
                      ? LiquidGlassSettings.ios26Dark
                      : LiquidGlassSettings.ios26Light)
                  .copyWith(frostOpacity: 1),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final action in actions)
                  GlassMenuItem(
                    title: action.label,
                    icon: Icon(action.icon, size: 19),
                    height: itemHeight,
                    enablePressScale: false,
                    enabled: isEnabled?.call(action.value) ?? true,
                    isDestructive: isDestructive?.call(action.value) ?? false,
                    onTap: () => Navigator.of(context).pop(action.value),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
