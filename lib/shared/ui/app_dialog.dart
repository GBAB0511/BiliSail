import 'package:material_ui/material_ui.dart';

/// Shows a Material dialog inside the caller's window, including desktop views.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
  bool fullscreenDialog = false,
  bool? requestFocus,
  AnimationStyle? animationStyle,
}) {
  assert(debugCheckHasMaterialLocalizations(context));
  var navigator = Navigator.of(context);
  if (useRootNavigator) {
    // A secondary View can be anchored below the browser's Navigator. Stop at
    // that View so a playback dialog never lands in the browser window.
    context.visitAncestorElements((element) {
      if (element.widget is View) return false;
      if (element is StatefulElement && element.state is NavigatorState) {
        navigator = element.state as NavigatorState;
      }
      return true;
    });
  }
  // Flutter 3.47.6 showDialog switches to a native dialog window once desktop
  // windowing is enabled. Push the Material route explicitly so every workspace
  // mode keeps the same overlay, focus trap and modal shortcut isolation.
  return navigator.push<T>(
    DialogRoute<T>(
      context: context,
      builder: (context) =>
          _KeyboardAvoidingDialog(child: Builder(builder: builder)),
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierDismissible: barrierDismissible,
      barrierColor:
          barrierColor ??
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          Colors.black54,
      barrierLabel: barrierLabel,
      useSafeArea: useSafeArea,
      settings: routeSettings,
      anchorPoint: anchorPoint,
      traversalEdgeBehavior:
          traversalEdgeBehavior ?? TraversalEdgeBehavior.closedLoop,
      fullscreenDialog: fullscreenDialog,
      requestFocus: requestFocus,
      animationStyle: animationStyle,
    ),
  );
}

/// Shows [builder] over the window without a scrim and without confining it.
///
/// Every `RawDialogRoute` — including the one [showAppDialog] pushes — wraps its
/// page in a `DisplayFeatureSubScreen`, which confines the content to the
/// sub-screen on one side of the crease and repaints a full-window barrier. On a
/// half-folded device that puts a dialog into the panel the user is watching and
/// dims the panel lying on the table. This route keeps the barrier transparent
/// and lets [builder] position itself.
Future<T?> showUnconfinedDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  // The barrier is dismissible by default, and a dismissible barrier without a
  // label is a black hole for a screen reader. Making the label explicit is
  // cheaper than a dialog nobody can dismiss on purpose.
  required String barrierLabel,
  bool barrierDismissible = true,
  Duration transitionDuration = const Duration(milliseconds: 160),
}) {
  final navigator = Navigator.of(context);
  return navigator.push<T>(
    _UnconfinedDialogRoute<T>(
      builder: builder,
      barrierDismissible: barrierDismissible,
      barrierLabel: barrierLabel,
      transitionDuration: transitionDuration,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

class _UnconfinedDialogRoute<T> extends PopupRoute<T> {
  _UnconfinedDialogRoute({
    required this.builder,
    required this.barrierDismissible,
    required this.barrierLabel,
    required this.transitionDuration,
    required this.themes,
  });

  final WidgetBuilder builder;
  final CapturedThemes themes;

  @override
  final bool barrierDismissible;

  @override
  final String? barrierLabel;

  @override
  final Duration transitionDuration;

  /// Nothing may be dimmed: the player above the dialog is still live output.
  @override
  Color? get barrierColor => Colors.transparent;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => themes.wrap(
    Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: Builder(builder: builder),
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(opacity: animation, child: child);
}

/// The OS already animates the keyboard inset. Consume it immediately before
/// Dialog adds its margins, so Dialog's default animation cannot lag behind
/// the keyboard. Keep the child mounted and avoid applying the inset twice.
class _KeyboardAvoidingDialog extends StatelessWidget {
  const _KeyboardAvoidingDialog({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: MediaQuery.removeViewInsets(
      context: context,
      removeBottom: true,
      child: child,
    ),
  );
}
