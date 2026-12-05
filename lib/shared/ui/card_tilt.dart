import 'package:material_ui/material_ui.dart';

import '../../core/presentation/device_tilt_controller.dart';

/// Shares one tilt source and one "already animated" registry with the cards of
/// a feed.
///
/// Cards read this scope instead of watching a provider: a card is built and
/// disposed constantly while scrolling, and an inherited lookup is cheaper than
/// a provider subscription per tile. A card outside the scope (search, history,
/// profile) simply stays static.
final class CardTiltScope extends InheritedWidget {
  const CardTiltScope({
    super.key,
    required this.controller,
    required this.enabled,
    required this.seen,
    required super.child,
  });

  /// Null when the platform has no usable sensor or the effect is unavailable.
  final DeviceTiltController? controller;

  /// Whether the effect is currently allowed (setting, visibility, reduced
  /// motion). Kept beside the controller so cards do not re-derive it.
  final bool enabled;

  /// Card identities that already played their entrance in this feed session.
  final Set<Object> seen;

  bool get active => enabled && controller?.available == true;

  /// Records [id] and reports whether this card still owes an entrance.
  ///
  /// The registry is bounded: a very long session drops the record rather than
  /// growing without limit. The worst case is a repeated entrance for a card
  /// that was on screen long ago.
  bool markEntrance(Object id) {
    if (seen.length >= 480) seen.clear();
    return seen.add(id);
  }

  static CardTiltScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardTiltScope>();

  @override
  bool updateShouldNotify(CardTiltScope oldWidget) =>
      controller != oldWidget.controller || enabled != oldWidget.enabled;
}

/// Applies the shared device tilt to one layer of a card.
///
/// [depth] scales the deflection: the card body uses 1.0 (up to 2.4°) and the
/// cover adds more on top, which is what makes the cover appear to sit slightly
/// above the card surface. Nested layers add up, so the cover must use a depth
/// greater than the body only by the amount wanted on top of it.
///
/// Only the transform is rebuilt on each tilt sample; [child] is passed through
/// untouched so a 30 Hz sensor never rebuilds text or images.
final class CardTilt extends StatelessWidget {
  const CardTilt({super.key, required this.depth, required this.child});

  final double depth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = CardTiltScope.maybeOf(context);
    final controller = scope?.controller;
    if (controller == null || scope?.enabled != true) return child;
    return ListenableBuilder(
      listenable: controller,
      child: child,
      builder: (context, child) {
        final x = controller.x;
        final y = controller.y;
        if (x == 0 && y == 0) return child!;
        final matrix = Matrix4.identity()
          // The perspective entry is what actually makes the tilt visible: at a
          // couple of degrees the in-plane movement is sub-pixel, and all the
          // eye gets is this near/far keystone. 0.0026 keeps it readable
          // without turning the card into a trapezoid.
          ..setEntry(3, 2, .0026)
          ..rotateX(-DeviceTiltController.rotationFor(y, depth))
          ..rotateY(DeviceTiltController.rotationFor(x, depth));
        return Transform(
          alignment: Alignment.center,
          transform: matrix,
          child: child!,
        );
      },
    );
  }
}
