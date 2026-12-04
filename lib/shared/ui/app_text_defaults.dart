import 'package:material_ui/material_ui.dart';

/// Gives text that sits outside a [Material] the theme's body style instead of
/// [MaterialApp]'s diagnostic fallback.
///
/// [MaterialApp] installs a deliberately loud default text style — red
/// monospace, size 48, with a double yellow underline — so that text placed
/// outside a [Material] is obvious during development. A [Text] that only
/// overrides `color` or `fontSize` inherits the decoration from that fallback
/// and ends up with two yellow lines under every line of text, which readers
/// take for a rendering bug. Chrome drawn above route content is the usual
/// victim: overlays, badges and player HUDs live in a [Stack] on top of a
/// [Scaffold], whose own [Material] is below them rather than around them.
///
/// Wrapping the subtree clears the decoration once, so every such surface is
/// fixed instead of each widget having to opt out. Text inside a [Material]
/// still installs the style of its own context, so nothing that already looked
/// right changes.
class AppTextDefaults extends StatelessWidget {
  const AppTextDefaults({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    return DefaultTextStyle(
      // The decoration is the only part of the fallback that leaks through a
      // widget's own `color`/`fontSize` overrides, so clearing it is enough.
      style: base.copyWith(decoration: TextDecoration.none),
      child: child,
    );
  }
}
