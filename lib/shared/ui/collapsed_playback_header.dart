import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

import 'playback_navigation.dart';

enum CollapsedPlaybackAction {
  play('立即播放'),
  resume('继续播放'),
  replay('重新播放');

  const CollapsedPlaybackAction(this.label);
  final String label;
}

/// Geometry of the portion of the inline player scrolled above the viewport.
class CollapsedPlaybackHeader extends InheritedWidget {
  const CollapsedPlaybackHeader({
    super.key,
    required this.hiddenHeight,
    required this.opacity,
    required this.action,
    required this.enabled,
    required super.child,
  });

  final double hiddenHeight;
  final double opacity;
  final CollapsedPlaybackAction action;
  final bool enabled;

  static CollapsedPlaybackHeader? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CollapsedPlaybackHeader>();

  @override
  bool updateShouldNotify(CollapsedPlaybackHeader oldWidget) =>
      hiddenHeight != oldWidget.hiddenHeight ||
      opacity != oldWidget.opacity ||
      action != oldWidget.action ||
      enabled != oldWidget.enabled;
}

/// Keeps the surface mounted at its normal size as the toolbar fades in.
class CollapsedPlaybackOverlay extends StatelessWidget {
  const CollapsedPlaybackOverlay({
    super.key,
    required this.onPlay,
    required this.onMore,
    required this.onNavigate,
    required this.child,
  });

  final VoidCallback onPlay, onMore;
  final ValueChanged<VoidCallback> onNavigate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final header = CollapsedPlaybackHeader.maybeOf(context);
    final opacity = header?.opacity ?? 0;
    final interactive = opacity >= .5;
    return Stack(
      fit: StackFit.expand,
      children: [
        _input(enabled: !interactive, child: child),
        if (header != null && opacity > 0)
          Positioned.fill(
            top: header.hiddenHeight,
            child: _input(
              enabled: interactive && header.enabled,
              child: Opacity(
                opacity: opacity,
                child: _toolbar(context, header.action),
              ),
            ),
          ),
      ],
    );
  }

  Widget _input({required bool enabled, required Widget child}) => ExcludeFocus(
    excluding: !enabled,
    child: ExcludeSemantics(
      excluding: !enabled,
      child: IgnorePointer(ignoring: !enabled, child: child),
    ),
  );

  Widget _toolbar(BuildContext context, CollapsedPlaybackAction action) {
    final navigation = PlaybackNavigation.maybeOf(context);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: kToolbarHeight,
          child: NavigationToolbar(
            middleSpacing: 4,
            leading: navigation != null && navigation.showInPlayer
                ? GlassButtonGroup.icons(
                    borderRadius: 18,
                    iconSize: 20,
                    itemPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    items: [
                      GlassButtonGroupItem(
                        icon: const Icon(Icons.arrow_back_rounded),
                        label: '返回',
                        onTap: () => onNavigate(navigation.onBack),
                      ),
                      GlassButtonGroupItem(
                        icon: const Icon(Icons.home_outlined),
                        label: '回到主页',
                        onTap: () => onNavigate(navigation.onHome),
                      ),
                    ],
                  )
                : null,
            middle: GlassButton.custom(
              label: action.label,
              height: 40,
              // Several controls share one row: keep the liquid coupling subtle.
              stretch: 0.15,
              onTap: onPlay,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    action == CollapsedPlaybackAction.replay
                        ? Icons.replay_rounded
                        : Icons.play_arrow_rounded,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    action.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
            ),
            trailing: Tooltip(
              message: '更多播放选项',
              child: GlassIconButton(
                semanticLabel: '更多播放选项',
                size: 40,
                onPressed: onMore,
                icon: const Icon(Icons.more_horiz),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
