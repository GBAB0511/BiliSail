import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

/// Glass optics shared by every control that floats over live video.
///
/// Media chrome needs the *clear* glass variant: the picture must stay visible
/// through the control instead of being frosted over, and the look must not
/// depend on the app's light/dark theme — a player is dark regardless. Two
/// additions on top of [LiquidGlassSettings.clear]:
///
/// * [GlassBodyMode.clear] composites [glassColor] directly instead of the
///   default luminance-preserving tint, so the 35% black actually darkens the
///   control and a white glyph survives a white frame.
/// * [GlassQuality.minimal] is applied by the widgets below, not here: player
///   chrome rebuilds on every overlay animation, so multi-pass shader quality
///   buys nothing and costs frames.
///
/// The surrounding screen still owns its scrim; this only styles the controls.
LiquidGlassSettings glassMediaChromeSettings(BuildContext context) =>
    LiquidGlassSettings.clear(context).copyWith(
      bodyMode: GlassBodyMode.clear,
      glassColor: const Color(0x59000000),
    );

/// Side and height of one grouped media control. 40 keeps a group of N items
/// exactly as wide as N of the player's fixed 40 dp button slots, so the
/// control bars keep their existing width arithmetic.
const double kGlassMediaItemSize = 40;
const double kGlassMediaItemIconSize = 20;
const EdgeInsets kGlassMediaItemPadding = EdgeInsets.symmetric(
  horizontal: 10,
  vertical: 8,
);

/// Builds one item for [GlassMediaButtonGroup].
///
/// The explicit icon colour matters: a group resolves its icons from the
/// Cupertino label colour, which turns black in a light theme and would vanish
/// over a bright frame.
GlassButtonGroupItem glassMediaItem({
  required IconData icon,
  required String label,
  required VoidCallback? onTap,
  bool enabled = true,
  Color color = Colors.white,
}) => GlassButtonGroupItem(
  icon: Icon(icon, color: color),
  label: label,
  onTap: onTap,
  // A null callback is how callers disable an item, and the group only dims
  // through `enabled`; leaving it true would paint a dead control as live.
  enabled: enabled && onTap != null,
);

/// Two or more related media controls sharing one glass pill.
///
/// iOS 26 toolbar groups place adjacent `UIBarButtonItem`s in a single glass
/// container; separate pills per icon read as unrelated buttons, and separate
/// liquid layers next to each other re-sample the same backdrop for no gain.
/// Use this when the actions belong to one job — navigating out of the player,
/// choosing how to watch, opening a config panel — and keep a genuinely
/// unrelated control (a popup menu, a stateful countdown) outside the group.
class GlassMediaButtonGroup extends StatelessWidget {
  const GlassMediaButtonGroup({
    super.key,
    required this.items,
    this.direction = Axis.horizontal,
    this.borderRadius = 18,
    this.iconSize = kGlassMediaItemIconSize,
    this.itemPadding = kGlassMediaItemPadding,
  });

  final List<GlassButtonGroupItem> items;
  final Axis direction;
  final double borderRadius;
  final double iconSize;
  final EdgeInsetsGeometry itemPadding;

  @override
  Widget build(BuildContext context) => GlassButtonGroup.icons(
    items: items,
    direction: direction,
    borderRadius: borderRadius,
    iconSize: iconSize,
    itemPadding: itemPadding,
    settings: glassMediaChromeSettings(context),
    quality: GlassQuality.minimal,
    useOwnLayer: true,
  );
}

/// Builds one item for [GlassToolGroup].
///
/// [color] is left null for controls that follow the theme; pass one only to
/// mark a state (an active toggle), so the group keeps tracking light/dark.
GlassButtonGroupItem glassToolItem({
  Key? iconKey,
  required IconData icon,
  required String label,
  required VoidCallback? onTap,
  bool enabled = true,
  Color? color,
}) => GlassButtonGroupItem(
  // The group's item slot has no key of its own, so the identity rides on the
  // glyph: callers that key an icon to a data revision keep that behaviour.
  icon: KeyedSubtree(
    key: iconKey,
    child: Icon(icon, color: color),
  ),
  label: label,
  onTap: onTap,
  // A null callback has to read as unavailable, which is what `enabled`
  // dims; leaving it true would paint a dead control at full strength.
  enabled: enabled && onTap != null,
);

/// Related controls sharing one surface, for control clusters that sit on a
/// panel instead of over live video.
///
/// The material comes from the ambient [GlassTheme] — the same one the app's
/// navigation bar uses — so a tool cluster on a page and the bar at the bottom
/// of that page read as the same family. The dark clear variant used by the
/// player would turn these into black slabs on a light page, and the library's
/// `GlassSurfaceStyle.solid` well is a white fill under [GlassStyle.ios26],
/// which is invisible on the light content surfaces these rows live on.
class GlassToolGroup extends StatelessWidget {
  const GlassToolGroup({
    super.key,
    required this.items,
    this.borderRadius = 18,
    this.itemPadding = const EdgeInsets.all(10),
    this.iconSize = 20,
  });

  final List<GlassButtonGroupItem> items;
  final double borderRadius;
  final EdgeInsetsGeometry itemPadding;
  final double iconSize;

  @override
  Widget build(BuildContext context) => GlassButtonGroup.icons(
    items: items,
    borderRadius: borderRadius,
    iconSize: iconSize,
    itemPadding: itemPadding,
    quality: GlassQuality.minimal,
  );
}

/// An icon button for chrome that floats directly over live video.
///
/// Prefer [GlassMediaButtonGroup] when two or more of these sit side by side;
/// this single-button form is for a control that really stands alone (the
/// overflow menu, a countdown, the play/pause transport button).
///
/// The surrounding screen still owns its own scrim: this widget only replaces
/// the button, never the gradient that guarantees contrast against an
/// arbitrarily bright frame.
class GlassMediaButton extends StatelessWidget {
  const GlassMediaButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = kGlassMediaItemSize,
    this.iconSize = kGlassMediaItemIconSize,
    this.iconColor = Colors.white,
    this.buttonKey,
    this.semanticsToggled,
    this.interactionScale = 0.94,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final Color iconColor;
  final Key? buttonKey;

  /// Set on controls that switch something (danmaku, always-on-top) so screen
  /// readers announce the state, not just the action.
  final bool? semanticsToggled;

  final double interactionScale;

  @override
  Widget build(BuildContext context) {
    final button = GlassIconButton(
      key: buttonKey,
      icon: Icon(icon, color: iconColor),
      iconSize: iconSize,
      onPressed: onPressed,
      size: size,
      useOwnLayer: true,
      quality: GlassQuality.minimal,
      settings: glassMediaChromeSettings(context),
      interactionScale: interactionScale,
      semanticLabel: tooltip,
    );
    return Tooltip(
      message: tooltip,
      child: semanticsToggled == null
          ? button
          : Semantics(toggled: semanticsToggled, child: button),
    );
  }
}
