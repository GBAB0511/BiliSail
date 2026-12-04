import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassMenuItem;
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/window_brightness_service.dart';
import '../../../shared/ui/app_glass_menu.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../settings/domain/app_settings.dart';
import '../application/playback_session.dart';
import '../application/playback_shortcut_controller.dart';
import '../domain/playback_timeline.dart';
import 'playback_snapshot_builder.dart';
import 'playback_timeline_bar.dart';
import 'player_control_labels.dart';

/// Laptop hold: the picture faces the user on the upper panel, the control
/// deck lies on the table on the lower one.
///
/// Only the laptop hold is handled here. A book hold has its crease running
/// vertically, which is a different ergonomics problem, and the caller keeps
/// the normal player for it.
///
/// The split is bound to the crease and to nothing else:
///
///  * the picture zone ends a gap above the crease, so the picture can never
///    be bent across the hinge;
///  * the deck zone starts a gap below it;
///  * no ratio of the screen height is assumed anywhere. A panel whose crease
///    sits at 40% or at 62% produces the same code path, and the picture only
///    uses the space it is given.
class LaptopPlaybackLayout extends StatelessWidget {
  const LaptopPlaybackLayout({
    super.key,
    required this.creaseBounds,
    required this.videoAspect,
    required this.video,
    required this.deck,
  });

  /// Crease band in the logical space of [MediaQueryData.size].
  final Rect creaseBounds;

  /// Width over height of the decoded picture.
  final double videoAspect;

  /// The live player surface. Its element is kept alive by the caller.
  final Widget video;

  final Widget deck;

  /// Breathing room on both sides of the bend. Panel bend radii differ, and
  /// anything drawn inside the band is distorted or invisible.
  static const creaseGap = 8.0;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final view = media.size;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        // An unbounded box means this is not the fullscreen surface; the caller
        // gates on the posture, so this is only a safety net.
        if (!width.isFinite || !height.isFinite || width < 1 || height < 1) {
          return video;
        }
        // The crease arrives in view coordinates. Fractions survive the
        // interface-scale box, where one layout pixel is not one view pixel.
        final creaseTop = _toLocal(creaseBounds.top, view.height, height);
        final creaseBottom = _toLocal(creaseBounds.bottom, view.height, height);

        final safeTop = media.padding.top;
        final safeBottom = media.padding.bottom;
        final safeLeft = media.padding.left;
        final safeRight = media.padding.right;

        // Hard limits: the picture stops above the bend, the deck starts below
        // it. Both are clamped only so a degenerate crease cannot produce a
        // negative box.
        final pictureBottom = math.max(
          safeTop + 1,
          math.min(creaseTop - creaseGap, height - safeBottom - 1),
        );
        final deckTop = math.max(
          pictureBottom + creaseGap,
          math.min(creaseBottom + creaseGap, height - safeBottom - 1),
        );

        final zoneWidth = math.max(1.0, width - safeLeft - safeRight);
        final zoneHeight = math.max(1.0, pictureBottom - safeTop);
        // Fit the picture inside its zone without ever exceeding it: a wide
        // video is limited by height, a tall one by width.
        var pictureHeight = zoneWidth / math.max(videoAspect, 0.01);
        var pictureWidth = zoneWidth;
        if (pictureHeight > zoneHeight) {
          pictureHeight = zoneHeight;
          pictureWidth = zoneHeight * math.max(videoAspect, 0.01);
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: 0,
              top: 0,
              right: 0,
              height: pictureBottom,
              child: ColoredBox(
                color: Colors.black,
                child: Padding(
                  padding: EdgeInsets.only(
                    top: safeTop,
                    left: safeLeft,
                    right: safeRight,
                  ),
                  // Centred inside the zone, so the black bands stay even and
                  // no gap is pushed onto the bend.
                  child: Center(
                    child: SizedBox(
                      width: pictureWidth,
                      height: pictureHeight,
                      // While the deck is live the picture is a pure output
                      // surface: every gesture belongs to the panel resting on
                      // the table, so nothing up here may claim a tap, a swipe
                      // or a long press.
                      child: AbsorbPointer(child: ClipRect(child: video)),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(left: 0, top: deckTop, right: 0, bottom: 0, child: deck),
          ],
        );
      },
    );
  }

  /// Maps a view coordinate onto this box, keeping the box's own origin.
  static double _toLocal(double value, double viewExtent, double boxExtent) {
    if (viewExtent <= 0 || !value.isFinite) return 0;
    return (value / viewExtent).clamp(0.0, 1.0) * boxExtent;
  }
}

/// Background of the panel resting on the table.
///
/// The gradient marks it as a different surface from the picture without
/// needing a border at the bend. Decoration only: a [BoxDecoration] answers hit
/// tests for its own shape, so anything that needs empty space as a gesture
/// target has to sit inside the content, see [LaptopHoldSurface].
class LaptopDeckPanel extends StatelessWidget {
  const LaptopDeckPanel({super.key, required this.child});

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
    // The deck owns the whole panel width, so its rows can be laid out against
    // a known edge rather than shrinking to their widest child.
    child: SizedBox(width: double.infinity, child: child),
  );
}

/// Turns the empty space around [child] into a rate-hold target.
///
/// Must be placed inside the scrolling content rather than behind it: a
/// [Scrollable] hit-tests as opaque, so a sibling underneath never sees a
/// pointer that lands on empty space within it. Here the child is drawn last
/// and therefore hit-tested first, which keeps every button above the hold
/// target while the gaps between them reach it.
class LaptopHoldSurface extends StatelessWidget {
  const LaptopHoldSurface({
    super.key,
    required this.child,
    this.onHoldPrepare,
    this.onHoldBegin,
    this.onHoldMove,
    this.onHoldEnd,
    this.holdDelay = const Duration(milliseconds: 300),
  });

  final Widget child;

  /// Wired to the player's rate hold. Preparation runs at pointer down so a
  /// cancelled gesture can be invalidated before the recognizer's deadline.
  final VoidCallback? onHoldPrepare;
  final VoidCallback? onHoldBegin;
  final ValueChanged<Offset>? onHoldMove;
  final VoidCallback? onHoldEnd;

  final Duration holdDelay;

  @override
  Widget build(BuildContext context) {
    if (onHoldBegin == null && onHoldPrepare == null) return child;
    return Stack(
      children: [
        Positioned.fill(
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: <Type, GestureRecognizerFactory>{
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer
                  >(
                    () => LongPressGestureRecognizer(
                      duration: holdDelay,
                      supportedDevices: {PointerDeviceKind.touch},
                    ),
                    (recognizer) {
                      recognizer.onLongPressDown = (_) => onHoldPrepare?.call();
                      recognizer.onLongPressStart = (_) => onHoldBegin?.call();
                      recognizer.onLongPressMoveUpdate = (details) =>
                          onHoldMove?.call(details.offsetFromOrigin);
                      recognizer.onLongPressEnd = (_) => onHoldEnd?.call();
                      recognizer.onLongPressCancel = () => onHoldEnd?.call();
                    },
                  ),
            },
            child: const SizedBox.expand(),
          ),
        ),
        child,
      ],
    );
  }
}

/// Transport and interaction surface of the panel resting on the table.
///
/// Laid out for a device standing on a table rather than for a phone held in
/// one hand: the three transport keys are the largest targets on the panel and
/// own its middle, everything secondary sits in a single row at the bottom, and
/// the rows spread over the available height instead of huddling in the centre.
class LaptopControlDeck extends StatefulWidget {
  const LaptopControlDeck({
    super.key,
    required this.session,
    required this.settings,
    required this.shortcuts,
    required this.playerBoundsKey,
    required this.fullScreen,
    required this.onToggleDanmaku,
    required this.onExitSplit,
    required this.onExitFullScreen,
    required this.onMenuChanged,
    required this.onFocus,
    this.composeDanmaku,
  });

  final PlaybackSession session;
  final AppSettings settings;

  /// Owns the rate hold, so the panel's empty space can drive it.
  final PlaybackShortcutController shortcuts;

  final GlobalKey playerBoundsKey;
  final bool fullScreen;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onExitSplit;
  final VoidCallback onExitFullScreen;
  final ValueChanged<bool> onMenuChanged;
  final VoidCallback onFocus;

  /// Opening the danmaku composer needs the page's draft controller.
  final VoidCallback? composeDanmaku;

  @override
  State<LaptopControlDeck> createState() => _LaptopControlDeckState();
}

class _LaptopControlDeckState extends State<LaptopControlDeck> {
  // One owner per deck so parallel overrides cannot fight over the window.
  final _brightness = WindowBrightnessService();

  void _holdBegin() {
    // Preparation already ran at pointer down; a hold is not a text edit, so
    // focus stays with the player.
    widget.shortcuts.beginTouchHold();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final media = MediaQuery.of(context);
    final settings = widget.settings;
    final hold = widget.shortcuts;
    final secondary = _SecondaryRow(
      session: session,
      settings: settings,
      fullScreen: widget.fullScreen,
      onToggleDanmaku: widget.onToggleDanmaku,
      onExitSplit: widget.onExitSplit,
      onExitFullScreen: widget.onExitFullScreen,
      onMenuChanged: widget.onMenuChanged,
      composeDanmaku: widget.composeDanmaku,
    );
    // The scrubber closes the panel: it is the control a thumb reaches for
    // last and the one that benefits most from sitting on the near edge.
    final timeline = session.isLive
        ? null
        : _TimelineRow(
            session: session,
            playerBoundsKey: widget.playerBoundsKey,
            onMenuChanged: widget.onMenuChanged,
          );
    return LaptopDeckPanel(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20 + media.padding.left,
          12,
          20 + media.padding.right,
          // The scrubber closes the panel, so it keeps a small margin from the
          // device edge instead of sitting on the gesture bar.
          18 + media.padding.bottom,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Everything except the transport is a fixed row. When the panel is
            // tall enough the transport takes a flexible slot and absorbs all
            // the slack, so the three keys own the middle instead of leaving
            // the lower half empty. A panel too short for that falls back to a
            // scrolling stack; the keys then give up their size first.
            // A live stream has neither the scrubber nor the rate strip, so both
            // heights have to drop out together; keeping the scrubber's share
            // here asked for room the panel would never need and pushed a
            // perfectly usable panel into the scrolling fallback. The clock
            // above the scrubber adds its own line to the same non-live branch.
            final fixed = 22 + 48 + 44 + (session.isLive ? 0 : 50 + 40);
            // The flexible slot needs room for the largest transport (84) plus
            // breathing space; anything less and the keys would be squeezed.
            final roomy = constraints.maxHeight >= fixed + 130;
            final rows = <Widget>[
              _DeckHeader(session: session),
              if (roomy)
                Expanded(
                  child: Center(
                    child: _BigTransport(
                      session: session,
                      onFocus: widget.onFocus,
                    ),
                  ),
                )
              else
                _BigTransport(
                  session: session,
                  onFocus: widget.onFocus,
                  compact: true,
                ),
              _QuickControls(session: session, brightness: _brightness),
              if (!session.isLive) _RateStrip(session: session),
              secondary,
              ?timeline,
            ];
            final column = Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            );
            final surface = LaptopHoldSurface(
              holdDelay: Duration(milliseconds: settings.shortcuts.holdDelayMs),
              onHoldPrepare: hold.prepareTouchHold,
              onHoldBegin: _holdBegin,
              onHoldMove: (offset) =>
                  hold.moveTouchHold(dx: offset.dx, dy: offset.dy),
              onHoldEnd: hold.endTouchHold,
              child: column,
            );
            if (roomy) return surface;
            return SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: surface,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// What is playing, and how far in. One row, because vertical space is the
/// scarce resource on this panel and the clock belongs beside the title.
class _DeckHeader extends StatelessWidget {
  const _DeckHeader({required this.session});

  final PlaybackSession session;

  @override
  Widget build(BuildContext context) =>
      // The title and the part are plain session fields rather than snapshot
      // values, and this row is built outside the player's own session listener.
      // Without listening here it keeps whatever it was first built with: an
      // empty title when the page opened before the detail resolved, or the
      // previous part after a switch.
      ListenableBuilder(
        listenable: session,
        builder: (context, _) =>
            _HeaderRow(headline: _headline(session), session: session),
      );

  /// Caption for the part when the video has several, the title otherwise.
  static String _headline(PlaybackSession session) {
    final detail = session.detail;
    final title = detail?.summary.title;
    if (title == null || title.isEmpty) return '';
    final part = session.part;
    return part != null && (detail?.parts.length ?? 0) > 1
        ? 'P${part.page} · ${part.title}'
        : title;
  }
}

/// Title and clock. Kept as its own widget so the listening wrapper above only
/// rebuilds one row.
class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.headline, required this.session});

  final String headline;
  final PlaybackSession session;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            headline,
            key: const ValueKey('deck-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        // A live stream has no scrubber, so its clock has nowhere else to go.
        if (session.isLive)
          const Text(
            '直播中',
            key: ValueKey('deck-clock'),
            style: TextStyle(
              color: Colors.white70,
              fontSize: 13,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }
}

/// The three keys that matter when the device is standing on a table.
///
/// Sized for a thumb reaching down from the upper half, not for a mouse:
/// 60–78 dp targets with a wide gap between them.
class _BigTransport extends StatelessWidget {
  const _BigTransport({
    required this.session,
    required this.onFocus,
    this.compact = false,
  });

  final PlaybackSession session;
  final VoidCallback onFocus;

  /// Shrinks the keys when the panel is too short to give them their own slot.
  final bool compact;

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
    ),
    builder: (context, snapshot) {
      final playing = snapshot.desiredPlaying;
      final failed = session.error != null;
      final live = session.isLive;
      final side = compact ? 48.0 : 64.0;
      final center = compact ? 64.0 : 84.0;
      final gap = compact ? 20.0 : 36.0;
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (!live) ...[
            _RoundButton(
              key: const ValueKey('fold-back-10'),
              tooltip: '后退 10 秒',
              size: side,
              iconSize: compact ? 26 : 32,
              onPressed: () {
                onFocus();
                _seekBy(const Duration(seconds: -10));
              },
              icon: const Icon(Icons.replay_10_rounded),
            ),
            SizedBox(width: gap),
          ],
          _RoundButton(
            key: const ValueKey('fold-play-pause'),
            tooltip: failed ? '重新加载' : (playing ? '暂停' : '播放'),
            size: center,
            iconSize: compact ? 38 : 50,
            primary: true,
            busy: snapshot.isBuffering && playing && !failed,
            onPressed: () {
              onFocus();
              unawaited(failed ? session.retry() : session.togglePlaying());
            },
            icon: Icon(
              failed
                  ? Icons.refresh_rounded
                  : playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
            ),
          ),
          if (!live) ...[
            SizedBox(width: gap),
            _RoundButton(
              key: const ValueKey('fold-forward-10'),
              tooltip: '前进 10 秒',
              size: side,
              iconSize: compact ? 26 : 32,
              onPressed: () {
                onFocus();
                _seekBy(const Duration(seconds: 10));
              },
              icon: const Icon(Icons.forward_10_rounded),
            ),
          ],
        ],
      );
    },
  );
}

/// Everything that is a choice rather than a transport action, in one row.
class _SecondaryRow extends StatelessWidget {
  const _SecondaryRow({
    required this.session,
    required this.settings,
    required this.fullScreen,
    required this.onToggleDanmaku,
    required this.onExitSplit,
    required this.onExitFullScreen,
    required this.onMenuChanged,
    this.composeDanmaku,
  });

  final PlaybackSession session;
  final AppSettings settings;
  final bool fullScreen;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onExitSplit;
  final VoidCallback onExitFullScreen;
  final ValueChanged<bool> onMenuChanged;
  final VoidCallback? composeDanmaku;

  @override
  Widget build(BuildContext context) => PlaybackSnapshotBuilder(
    snapshots: session.snapshots,
    // Seconds keep the row from rebuilding every frame; the segment identity
    // rides along so the skip key appears and disappears on the exact segment
    // bounds rather than waiting for the next tick of the clock.
    select: (snapshot) => (
      snapshot.duration,
      snapshot.position.inSeconds,
      session.currentSponsor?.start,
      session.currentSponsor?.end,
    ),
    builder: (context, snapshot) {
      final chapters = session.isLive
          ? const <VideoChapter>[]
          : normalizeChapters(session.chapters, snapshot.duration);
      final compose = composeDanmaku;
      final sponsor = session.currentSponsor;
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (sponsor != null)
            _DeckIconButton(
              key: const ValueKey('fold-sponsor-skip'),
              tooltip: '跳过${sponsorCategoryLabel(sponsor.category)}',
              onPressed: () => unawaited(session.skipSponsor(sponsor)),
              icon: const Icon(Icons.fast_forward_rounded),
            ),
          _DeckIconButton(
            key: const ValueKey('fold-danmaku'),
            tooltip: settings.danmakuEnabled ? '关闭弹幕' : '开启弹幕',
            onPressed: onToggleDanmaku,
            icon: Icon(
              BiliIcons.danmaku,
              color: settings.danmakuEnabled
                  ? const Color(0xffff9ab8)
                  : Colors.white54,
            ),
          ),
          if (session.subtitleTracks.isNotEmpty)
            SizedBox(
              width: 48,
              height: 44,
              child: AppGlassMenu(
                key: const ValueKey('fold-subtitles'),
                onMenuChanged: onMenuChanged,
                semanticLabel: '字幕',
                items: [
                  glassMenuChoice(
                    context,
                    title: '关闭字幕',
                    selected: session.selectedSubtitle == -1,
                    onTap: () => unawaited(session.selectSubtitle(-1)),
                  ),
                  for (var i = 0; i < session.subtitleTracks.length; i++)
                    glassMenuChoice(
                      context,
                      title: playbackSubtitleLabel(session.subtitleTracks[i]),
                      selected: session.selectedSubtitle == i,
                      onTap: () => unawaited(session.selectSubtitle(i)),
                    ),
                ],
                triggerBuilder: (context, toggle) => IconButton(
                  onPressed: toggle,
                  tooltip: '字幕',
                  icon: const Icon(Icons.closed_caption_outlined, size: 22),
                ),
              ),
            ),
          if (compose != null)
            _DeckIconButton(
              key: const ValueKey('fold-compose-danmaku'),
              tooltip: '发送弹幕',
              onPressed: compose,
              icon: const Icon(Icons.edit_outlined),
            ),
          if (chapters.isNotEmpty)
            SizedBox(
              width: 48,
              height: 44,
              child: AppGlassMenu(
                key: const ValueKey('fold-chapters'),
                onMenuChanged: onMenuChanged,
                semanticLabel: '章节',
                menuWidth: 240,
                items: [
                  for (var i = 0; i < chapters.length; i++)
                    GlassMenuItem(
                      title: chapters[i].title,
                      maxLines: 2,
                      onTap: () => unawaited(session.seek(chapters[i].start)),
                    ),
                ],
                triggerBuilder: (context, toggle) => IconButton(
                  onPressed: toggle,
                  tooltip: '章节',
                  icon: const Icon(
                    Icons.format_list_bulleted_rounded,
                    size: 22,
                  ),
                ),
              ),
            ),
          if (fullScreen)
            _DeckIconButton(
              tooltip: '退出全屏',
              onPressed: onExitFullScreen,
              icon: const Icon(Icons.fullscreen_exit_rounded),
            ),
          _DeckIconButton(
            key: const ValueKey('fold-exit'),
            tooltip: '退出悬停布局',
            onPressed: onExitSplit,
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
    builder: (context, snapshot) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The clock sits above the scrubber's right end: the eye checks how
        // far in exactly where the thumb decides where to grab.
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '${formatPlaybackTime(snapshot.position)} / '
            '${formatPlaybackTime(snapshot.duration)}',
            key: const ValueKey('deck-clock'),
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 13,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        SizedBox(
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
      ],
    ),
  );
}

/// Playback speed shortcuts, highlighted against the confirmed rate.
class _RateStrip extends StatelessWidget {
  const _RateStrip({required this.session});

  final PlaybackSession session;

  @override
  Widget build(BuildContext context) {
    final rates = session.playbackRates;
    if (rates.isEmpty) return const SizedBox.shrink();
    return PlaybackSnapshotBuilder(
      snapshots: session.snapshots,
      select: (snapshot) => snapshot.rate,
      builder: (context, snapshot) => SizedBox(
        height: 40,
        child: ListView.separated(
          key: const ValueKey('fold-rates'),
          scrollDirection: Axis.horizontal,
          itemCount: rates.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final rate = rates[index];
            return Center(
              child: _DeckChip(
                label: _formatRate(rate),
                selected: (snapshot.rate - rate).abs() < 0.01,
                onTap: () => unawaited(session.setRate(rate)),
              ),
            );
          },
        ),
      ),
    );
  }
}

String _formatRate(double rate) {
  final text = rate
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  return '${text}x';
}

class _DeckChip extends StatelessWidget {
  const _DeckChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? const Color(0x33df6589) : Colors.white10,
    borderRadius: BorderRadius.circular(15),
    child: InkWell(
      borderRadius: BorderRadius.circular(15),
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        constraints: const BoxConstraints(minHeight: 30),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: selected ? const Color(0xffdf6589) : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white70,
            fontSize: 12.5,
          ),
        ),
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
                const SizedBox(width: 16),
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
            key: const ValueKey('fold-mute'),
            tooltip: muted ? '取消静音' : '静音',
            visualDensity: VisualDensity.compact,
            onPressed: () => unawaited(session.setVolume(muted ? 100 : 0)),
            icon: Icon(
              muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
              size: 22,
              color: Colors.white70,
            ),
          ),
          Expanded(
            child: _deckSlider(
              context,
              key: const ValueKey('fold-volume'),
              value: volume.clamp(0.0, 100.0),
              max: 100,
              onChanged: (value) => unawaited(session.setVolume(value)),
            ),
          ),
          SizedBox(
            width: 44,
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
            size: 22,
            color: Colors.white70,
          ),
        ),
        Expanded(
          child: _deckSlider(
            context,
            key: const ValueKey('fold-brightness'),
            value: (level ?? 1).clamp(0.0, 1.0),
            max: 1,
            onChanged: level == null ? null : _set,
          ),
        ),
        SizedBox(
          width: 44,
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

/// Circular transport key. Larger than the icon strip because it is the target
/// a hand reaches for without looking, on a panel that is face down.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.icon,
    required this.size,
    required this.iconSize,
    this.primary = false,
    this.busy = false,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final Widget icon;
  final double size;
  final double iconSize;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: primary ? const Color(0x2effffff) : Colors.white10,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: busy
                ? SizedBox(
                    width: iconSize * 0.62,
                    height: iconSize * 0.62,
                    child: const CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white70,
                    ),
                  )
                : IconTheme(
                    data: IconThemeData(size: iconSize, color: Colors.white),
                    child: icon,
                  ),
          ),
        ),
      ),
    ),
  );
}

class _DeckIconButton extends StatelessWidget {
  const _DeckIconButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.icon,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final Widget icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 48,
    height: 44,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: 22,
      icon: icon,
    ),
  );
}
