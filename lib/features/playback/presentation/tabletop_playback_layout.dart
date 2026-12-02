import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/platform/window_brightness_service.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../settings/domain/app_settings.dart';
import '../application/playback_session.dart';
import 'playback_snapshot_builder.dart';
import 'playback_timeline_bar.dart';

/// Splits the player into a picture zone above the crease and a control deck
/// below it.
///
/// Only used while the device is half-opened on its inner display; every other
/// posture keeps the untouched single-surface layout.
class TabletopPlaybackLayout extends StatelessWidget {
  const TabletopPlaybackLayout({
    super.key,
    required this.creaseTop,
    required this.creaseBottom,
    required this.videoAspect,
    required this.video,
    required this.deck,
  });

  /// Hinge band as a fraction of the player's height. Fractions survive the
  /// interface-scale [FittedBox] where one player pixel is not one view pixel.
  final double creaseTop;
  final double creaseBottom;

  /// Width over height of the decoded picture, from the confirmed snapshot.
  final double videoAspect;

  final Widget video;
  final Widget deck;

  /// Vertical breathing room on both sides of the crease. Controls and the
  /// picture must never touch the bend radius of the panel.
  static const _creaseGap = 8.0;

  @override
  Widget build(BuildContext context) {
    final safeTop = MediaQuery.paddingOf(context).top;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final width = constraints.maxWidth;
        if (!height.isFinite || height < 1) return video;
        // The deck floor is a lower bound, not a fixed ratio: on a panel whose
        // crease sits high the picture keeps every pixel the crease allows.
        final minDeck = (height * 0.26).clamp(132.0, 260.0);
        final maxVideo = math.max(height - minDeck, height * 0.4);

        final creaseTopY = height * creaseTop;
        final creaseBottomY = height * creaseBottom;
        // The crease decides the split first. Xiaomi 18 Fold's 1.414:1 panel
        // puts the crease near the middle, and a hard 50:50 would push controls
        // onto the bend on panels whose crease is not centred.
        final creaseLimit = math.min(
          creaseTopY - safeTop - _creaseGap,
          maxVideo,
        );
        final naturalHeight = width / videoAspect;
        // A picture much shorter than the crease allowance would leave a wide
        // black band; keep the picture flush and let the deck panel start right
        // below it. Content padding below still honours the crease.
        final videoHeight =
            (naturalHeight < creaseLimit
                    ? math.max(naturalHeight, 120.0)
                    : creaseLimit)
                .clamp(80.0, math.max(80.0, height - 80.0))
                .toDouble();
        return Column(
          children: [
            SizedBox(
              height: videoHeight,
              width: double.infinity,
              child: ClipRect(child: video),
            ),
            Expanded(
              child: TabletopDeckPanel(
                contentTopInset: math.max(
                  10.0,
                  creaseBottomY + _creaseGap - videoHeight,
                ),
                child: deck,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Dark panel that fills everything below the picture. Its background may reach
/// above the crease, but [contentTopInset] keeps every interactive child below
/// the hinge band.
class TabletopDeckPanel extends StatelessWidget {
  const TabletopDeckPanel({
    super.key,
    required this.contentTopInset,
    required this.child,
  });

  final double contentTopInset;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xff17171d), Color(0xff0a0a0e)],
      ),
    ),
    child: Padding(
      padding: EdgeInsets.only(top: contentTopInset),
      child: child,
    ),
  );
}

/// Persistent transport and interaction surface for the lower panel.
///
/// Nothing here depends on tapping the picture: the deck stays visible for as
/// long as the device is half-opened.
class TabletopControlDeck extends StatefulWidget {
  const TabletopControlDeck({
    super.key,
    required this.session,
    required this.settings,
    required this.playerBoundsKey,
    required this.fullScreen,
    required this.onToggleDanmaku,
    required this.onExitTabletop,
    required this.onExitFullScreen,
    required this.onMenuChanged,
    required this.onFocus,
  });

  final PlaybackSession session;
  final AppSettings settings;
  final GlobalKey playerBoundsKey;
  final bool fullScreen;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onExitTabletop;
  final VoidCallback onExitFullScreen;
  final ValueChanged<bool> onMenuChanged;
  final VoidCallback onFocus;

  @override
  State<TabletopControlDeck> createState() => _TabletopControlDeckState();
}

class _TabletopControlDeckState extends State<TabletopControlDeck> {
  // One owner per deck so parallel overrides cannot fight over the window.
  final _brightness = WindowBrightnessService();

  @override
  Widget build(BuildContext context) {
    final live = widget.session.isLive;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        6,
        20,
        12 + MediaQuery.paddingOf(context).bottom,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TransportRow(
                  session: widget.session,
                  settings: widget.settings,
                  fullScreen: widget.fullScreen,
                  onToggleDanmaku: widget.onToggleDanmaku,
                  onExitTabletop: widget.onExitTabletop,
                  onExitFullScreen: widget.onExitFullScreen,
                  onFocus: widget.onFocus,
                ),
                if (!live) ...[
                  const SizedBox(height: 4),
                  _TimelineRow(
                    session: widget.session,
                    playerBoundsKey: widget.playerBoundsKey,
                    onMenuChanged: widget.onMenuChanged,
                  ),
                ],
                const SizedBox(height: 2),
                _QuickControls(
                  session: widget.session,
                  brightness: _brightness,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TransportRow extends StatelessWidget {
  const _TransportRow({
    required this.session,
    required this.settings,
    required this.fullScreen,
    required this.onToggleDanmaku,
    required this.onExitTabletop,
    required this.onExitFullScreen,
    required this.onFocus,
  });

  final PlaybackSession session;
  final AppSettings settings;
  final bool fullScreen;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onExitTabletop;
  final VoidCallback onExitFullScreen;
  final VoidCallback onFocus;

  void _seekBy(Duration delta) {
    final snapshot = session.snapshots.value;
    final total = snapshot.duration.inMilliseconds;
    if (total <= 0) return;
    final target = snapshot.position.inMilliseconds + delta.inMilliseconds;
    unawaited(session.seek(Duration(milliseconds: target.clamp(0, total))));
  }

  @override
  Widget build(BuildContext context) => PlaybackSnapshotBuilder(
    snapshots: session.snapshots,
    select: (snapshot) => (
      snapshot.phase,
      snapshot.desiredPlaying,
      snapshot.isBuffering,
      snapshot.position.inSeconds,
      snapshot.duration.inSeconds,
    ),
    builder: (context, snapshot) {
      final playing = snapshot.desiredPlaying;
      final failed = session.error != null;
      return Row(
        children: [
          _DeckIconButton(
            key: const ValueKey('tabletop-play-pause'),
            tooltip: failed ? '重新加载' : (playing ? '暂停' : '播放'),
            size: 44,
            iconSize: 34,
            onPressed: () {
              onFocus();
              unawaited(failed ? session.retry() : session.togglePlaying());
            },
            icon: Icon(
              failed
                  ? Icons.refresh
                  : playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
            ),
            busy: snapshot.isBuffering && playing && !failed,
          ),
          if (!session.isLive) ...[
            _DeckIconButton(
              key: const ValueKey('tabletop-back-10'),
              tooltip: '后退 10 秒',
              onPressed: () => _seekBy(const Duration(seconds: -10)),
              icon: const Icon(Icons.replay_10_rounded),
            ),
            _DeckIconButton(
              key: const ValueKey('tabletop-forward-10'),
              tooltip: '前进 10 秒',
              onPressed: () => _seekBy(const Duration(seconds: 10)),
              icon: const Icon(Icons.forward_10_rounded),
            ),
          ],
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              session.isLive
                  ? '直播中'
                  : '${formatPlaybackTime(snapshot.position)} / '
                        '${formatPlaybackTime(snapshot.duration)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          _DeckIconButton(
            key: const ValueKey('tabletop-danmaku'),
            tooltip: settings.danmakuEnabled ? '关闭弹幕' : '开启弹幕',
            onPressed: onToggleDanmaku,
            icon: Icon(
              BiliIcons.danmaku,
              color: settings.danmakuEnabled
                  ? const Color(0xffff9ab8)
                  : Colors.white54,
            ),
          ),
          if (fullScreen)
            _DeckIconButton(
              tooltip: '退出全屏',
              onPressed: onExitFullScreen,
              icon: const Icon(Icons.fullscreen_exit_rounded),
            ),
          _DeckIconButton(
            key: const ValueKey('tabletop-exit'),
            tooltip: '退出悬停布局',
            onPressed: onExitTabletop,
            icon: const Icon(Icons.unfold_less_rounded),
          ),
        ],
      );
    },
  );
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.session,
    required this.playerBoundsKey,
    required this.onMenuChanged,
  });

  final PlaybackSession session;
  final GlobalKey playerBoundsKey;
  final ValueChanged<bool> onMenuChanged;

  @override
  Widget build(BuildContext context) => PlaybackSnapshotBuilder(
    snapshots: session.snapshots,
    // Full position, not seconds: the deck is the primary scrub surface while
    // the device is folded, so the fill has to track the playhead smoothly.
    select: (snapshot) => (
      snapshot.position,
      snapshot.duration.inMilliseconds,
      snapshot.buffered.inMilliseconds,
    ),
    builder: (context, snapshot) => SizedBox(
      height: PlaybackTimelineBar.heightFor(
        width: MediaQuery.sizeOf(context).width,
        duration: snapshot.duration,
        chapters: session.chapters,
        trend: session.highEnergy.value,
      ),
      child: PlaybackTimelineBar(
        key: ValueKey(session.sourceGeneration),
        playerBoundsKey: playerBoundsKey,
        position: snapshot.position,
        duration: snapshot.duration,
        buffered: snapshot.buffered,
        chapters: session.chapters,
        highEnergy: session.highEnergy,
        storyboard: session.storyboard,
        storyboardLoading: session.storyboardLoading,
        storyboardMessage: session.storyboardMessage,
        sourceGeneration: session.sourceGeneration,
        onPreviewRequest: () => unawaited(session.ensureStoryboard()),
        onSeek: (position) async {
          if (session.media != null && session.error == null) {
            await session.seek(position);
          }
        },
        onMenuChanged: onMenuChanged,
      ),
    ),
  );
}

/// Volume and screen brightness. Brightness only exists where the platform
/// exposes a window override, so the row collapses to volume alone elsewhere.
class _QuickControls extends StatelessWidget {
  const _QuickControls({required this.session, required this.brightness});

  final PlaybackSession session;
  final WindowBrightnessService brightness;

  @override
  Widget build(BuildContext context) {
    final volume = _VolumeControl(session: session);
    if (!brightness.isNative) return volume;
    final level = _BrightnessControl(service: brightness);
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 560
          ? Row(
              children: [
                Expanded(child: volume),
                const SizedBox(width: 12),
                Expanded(child: level),
              ],
            )
          : Column(children: [volume, level]),
    );
  }
}

class _VolumeControl extends StatelessWidget {
  const _VolumeControl({required this.session});

  final PlaybackSession session;

  @override
  Widget build(BuildContext context) => PlaybackSnapshotBuilder(
    snapshots: session.snapshots,
    select: (snapshot) => snapshot.volume,
    builder: (context, snapshot) {
      final volume = snapshot.volume;
      final muted = volume <= 0;
      return Row(
        children: [
          IconButton(
            key: const ValueKey('tabletop-mute'),
            tooltip: muted ? '取消静音' : '静音',
            visualDensity: VisualDensity.compact,
            onPressed: () => unawaited(session.setVolume(muted ? 100 : 0)),
            icon: Icon(
              muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
              size: 20,
              color: Colors.white70,
            ),
          ),
          Expanded(
            child: _deckSlider(
              context,
              key: const ValueKey('tabletop-volume'),
              value: volume.clamp(0.0, 100.0),
              max: 100,
              onChanged: (value) => unawaited(session.setVolume(value)),
            ),
          ),
          SizedBox(
            width: 40,
            child: Text(
              '${volume.round()}%',
              textAlign: TextAlign.end,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        ],
      );
    },
  );
}

class _BrightnessControl extends StatefulWidget {
  const _BrightnessControl({required this.service});

  final WindowBrightnessService service;

  @override
  State<_BrightnessControl> createState() => _BrightnessControlState();
}

class _BrightnessControlState extends State<_BrightnessControl> {
  double? _level;
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final level = await widget.service.read();
      if (mounted) setState(() => _level = level);
    } on Object {
      // Never block playback on a missing platform channel.
    }
  }

  @override
  void dispose() {
    // The override is temporary by design; hand the window back on exit.
    if (_touched) {
      unawaited(widget.service.reset().catchError((Object _) {}));
    }
    super.dispose();
  }

  void _set(double value) {
    setState(() {
      _level = value;
      _touched = true;
    });
    unawaited(widget.service.set(value).catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) {
    final level = _level;
    return Row(
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: Icon(
            Icons.brightness_6_outlined,
            size: 20,
            color: Colors.white70,
          ),
        ),
        Expanded(
          child: _deckSlider(
            context,
            key: const ValueKey('tabletop-brightness'),
            value: (level ?? 1).clamp(0.0, 1.0),
            max: 1,
            onChanged: level == null ? null : _set,
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            level == null ? '' : '${(level * 100).round()}%',
            textAlign: TextAlign.end,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

Widget _deckSlider(
  BuildContext context, {
  required Key key,
  required double value,
  required double max,
  required ValueChanged<double>? onChanged,
}) => SliderTheme(
  data: SliderTheme.of(context).copyWith(
    trackHeight: 2,
    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
    overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
    activeTrackColor: const Color(0xffdf6589),
    inactiveTrackColor: Colors.white24,
    thumbColor: Colors.white,
  ),
  child: Slider(key: key, value: value, max: max, onChanged: onChanged),
);

class _DeckIconButton extends StatelessWidget {
  const _DeckIconButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.icon,
    this.size = 40,
    this.iconSize = 22,
    this.busy = false,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final Widget icon;
  final double size;
  final double iconSize;
  final bool busy;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size + 8,
    height: size + 4,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: iconSize,
      icon: busy
          ? SizedBox(
              width: iconSize * 0.7,
              height: iconSize * 0.7,
              child: const CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white70,
              ),
            )
          : icon,
    ),
  );
}
