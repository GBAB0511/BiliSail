import 'package:material_ui/material_ui.dart';

import 'app_menu.dart';
import 'video_card_menu_sheet.dart';

/// Compact overflow action for a card.
class CardMenuButton extends StatelessWidget {
  const CardMenuButton({
    super.key,
    required this.anchorKey,
    required this.buttonKey,
    required this.cardWidth,
    required this.visible,
    required this.busy,
    required this.onFocusChange,
    required this.onPressed,
    this.placeholder = false,
    this.tooltip,
  });

  final GlobalKey anchorKey;
  final Key buttonKey;
  final double cardWidth;
  final bool visible, busy, placeholder;
  final ValueChanged<bool> onFocusChange;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final (buttonSize, iconSize) = switch (cardWidth) {
      < 180 => (18.0, 14.0),
      < 240 => (20.0, 15.0),
      _ => (22.0, 16.0),
    };
    final size = Size(buttonSize, 24);
    if (placeholder) return SizedBox.fromSize(size: size);
    return Focus(
      skipTraversal: true,
      onFocusChange: onFocusChange,
      child: Opacity(
        opacity: visible ? 1 : 0,
        child: IgnorePointer(
          ignoring: !visible,
          child: GestureDetector(
            key: anchorKey,
            // Disabled nested actions still consume primary and middle clicks.
            onTap: () {},
            onTertiaryTapUp: (_) {},
            excludeFromSemantics: true,
            child: IconButton(
              key: buttonKey,
              onPressed: onPressed,
              tooltip: tooltip,
              icon: busy
                  ? SizedBox.square(
                      dimension: iconSize * .8,
                      child: const CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: '操作中',
                      ),
                    )
                  : Icon(
                      Icons.more_vert,
                      size: iconSize,
                      semanticLabel: '更多操作',
                    ),
              iconSize: iconSize,
              style: IconButton.styleFrom(
                minimumSize: size,
                maximumSize: size,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.standard,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<T?> showCardMenu<T>(
  BuildContext context, {
  required GlobalKey anchorKey,
  required List<AppMenuAction<T>> actions,
}) async {
  if (MediaQuery.sizeOf(context).width < 600) {
    return showVideoCardMenuSheet(context, actions);
  }
  final anchor = anchorKey.currentContext?.findRenderObject();
  if (anchor is! RenderBox || !anchor.attached) return null;
  final overlayBox = Overlay.of(context).context.findRenderObject();
  if (overlayBox is! RenderBox) return null;
  return showAppMenu<T>(
    context: context,
    actions: actions,
    anchor: Rect.fromPoints(
      anchor.localToGlobal(Offset.zero, ancestor: overlayBox),
      anchor.localToGlobal(
        anchor.size.bottomRight(Offset.zero),
        ancestor: overlayBox,
      ),
    ),
    overlaySize: overlayBox.size,
  );
}
