import 'dart:async';

import '../../app/feed_card_theme.dart';
import '../../core/presentation/app_motion.dart';
import '../../core/presentation/motion_preferences.dart';
import '../../domain/responsive_layout_settings.dart';
import '../../domain/user.dart';
import '../../features/comments/domain/comment_time.dart';
import 'bili_icons.dart';
import 'app_cover_image.dart';
import 'bili_badges.dart';
import 'card_tilt.dart';
import 'highlighted_text.dart';
import 'video_card_cover.dart';
import 'video_card_interaction_scope.dart';
import 'video_card_menu_sheet.dart';
import 'card_menu.dart';
import 'responsive_layout_scope.dart';
import 'scroll_aware_hover_region.dart';
import 'video_card_feedback.dart';
import 'workspace_link.dart';
export 'video_card_feedback.dart' show VideoCardFeedback;
import '../../features/video/domain/video_card_interactions.dart';
import '../../core/presentation/workspace_activity.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../domain/video.dart';

String compactCount(int? count) {
  if (count == null) return '—';
  if (count >= 100000000) return '${(count / 100000000).toStringAsFixed(1)}亿';
  if (count >= 10000) return '${(count / 10000).toStringAsFixed(1)}万';
  return '$count';
}

String compactCountLabel(int? count, String text) {
  final value = text.trim();
  if (value.isEmpty) {
    return compactCount(count);
  }
  // Keep server-provided abbreviations; format decimal count text locally.
  final numericCount = int.tryParse(value, radix: 10);
  return numericCount == null ? text : compactCount(numericCount);
}

String durationLabel(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

enum VideoCardMenuAction {
  notInterested,
  watchLater,
  cancelWatchLater,
  removeWatchLater,
  removeHistory,
  removeFavorite,
}

final class VideoCardMenu {
  const VideoCardMenu({
    required this.actions,
    this.onSelected,
    this.busy = false,
  });
  final List<VideoCardMenuAction> actions;
  final ValueChanged<VideoCardMenuAction>? onSelected;
  final bool busy;
}

final class VideoCard extends StatefulWidget {
  const VideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.progress,
    this.onOpenUser,
    this.showUpBadge = false,
    this.showRecommendationReason = false,
    this.highlightQuery = '',
    this.playCountText = '',
    this.danmakuCountText = '',
    this.publishText = '',
    this.publishedAt,
    this.publishTooltip,
    this.menu,
    this.feedback,
    this.showWatchLaterButton = true,
  });

  final ValueChanged<UserId>? onOpenUser;
  final VideoSummary video;
  final VoidCallback onTap;
  final double? progress;
  final bool showUpBadge;
  final bool showRecommendationReason;
  final String highlightQuery;
  // Counts may arrive as decimal text or server-provided abbreviations.
  final String playCountText;
  final String danmakuCountText;
  final String publishText;
  final DateTime? publishedAt;
  final String? publishTooltip;
  final VideoCardMenu? menu;
  final VideoCardFeedback? feedback;
  final bool showWatchLaterButton;

  // Home/history mappings may recreate a summary without changing its content.
  // Compare everything consumed by this card and its preview, not callbacks:
  // actions forward through State to the current page/query and queue.
  Object get _content => (
    video.id,
    video.title,
    video.coverUrl,
    video.cover43Url,
    video.author,
    video.duration,
    video.playCount,
    video.danmakuCount,
    video.publishedAt,
    video.authorAvatarUrl,
    video.authorId,
    video.recommendationReason,
    video.isFollowed,
    video.previewCid,
    video.access.kind,
    video.access.canWatch,
    video.access.canPreview,
    progress,
    onOpenUser != null,
    showUpBadge,
    showRecommendationReason,
    highlightQuery,
    playCountText,
    danmakuCountText,
    publishText,
    publishedAt,
    publishTooltip,
    showWatchLaterButton,
    menu != null,
    menu?.busy,
    menu?.onSelected != null,
    feedback != null,
    feedback?.busy,
    feedback?.onUndo != null,
  );

  @override
  State<VideoCard> createState() => _VideoCardState();
}

final class _VideoCardState extends State<VideoCard> {
  static const _titleFontSize = 15.0;
  static const _titleLineHeight = 22.0;

  bool _hovered = false;
  bool _focused = false;
  bool _authorHovered = false;
  bool _menuFocused = false;
  bool _menuOpen = false;
  bool _addingWatchLater = false;
  bool _pressed = false;
  int _addGeneration = 0;
  VideoCardInteractions? _interactions;
  Widget? _card;
  final _menuAnchor = GlobalKey();
  StreamSubscription<VideoId>? _watchLaterSubscription;

  VideoCardMenu? get _menu {
    final menu = widget.menu;
    final interactions = _interactions;
    if (interactions is! VideoCardWatchLaterToggle ||
        !widget.showWatchLaterButton ||
        !widget.video.id.isValid ||
        menu?.actions.contains(VideoCardMenuAction.removeWatchLater) == true) {
      return menu;
    }
    final action = interactions.isAdded(widget.video.id)
        ? VideoCardMenuAction.cancelWatchLater
        : VideoCardMenuAction.watchLater;
    return VideoCardMenu(
      actions: [
        for (final existing in menu?.actions ?? <VideoCardMenuAction>[])
          if (existing != VideoCardMenuAction.watchLater &&
              existing != VideoCardMenuAction.cancelWatchLater)
            existing,
        action,
      ],
      busy:
          menu?.busy == true || interactions.isWatchLaterBusy(widget.video.id),
      onSelected: menu?.onSelected,
    );
  }

  bool get _canShowMenu => switch (_menu) {
    final menu? =>
      widget.feedback == null &&
          !menu.busy &&
          menu.actions.isNotEmpty &&
          !_addingWatchLater,
    null => false,
  };

  void _update(VoidCallback change) => setState(() {
    _card = null;
    change();
  });

  /// Touch feedback only.
  ///
  /// Driven by the [InkWell] tap recognisers rather than a raw pointer listener:
  /// a drag that starts on the card cancels the tap, so the card springs back
  /// instead of staying pressed while the list scrolls.
  void _press(bool pressed) {
    if (_pressed == pressed) return;
    if (pressed && (widget.feedback != null || shouldReduceMotion(context))) {
      return;
    }
    setState(() => _pressed = pressed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _card = null;
    final interactions = VideoCardInteractionScope.maybeOf(context)
        ?.interactions;
    if (_interactions != interactions) {
      unawaited(_watchLaterSubscription?.cancel());
      _interactions = interactions;
      _watchLaterSubscription = interactions is VideoCardWatchLaterToggle
          ? (interactions as VideoCardWatchLaterToggle).watchLaterChanges
                .listen((id) {
                  if (mounted && widget.video.id == id) _update(() {});
                })
          : null;
      _addGeneration++;
      _addingWatchLater = false;
    }
  }

  @override
  void dispose() {
    unawaited(_watchLaterSubscription?.cancel());
    super.dispose();
  }

  @override
  void didUpdateWidget(VideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget._content != oldWidget._content ||
        !listEquals(widget.menu?.actions, oldWidget.menu?.actions)) {
      _card = null;
    }
    if (widget.video.id != oldWidget.video.id) {
      _addGeneration++;
      _addingWatchLater = false;
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = _card ??= LayoutBuilder(
      builder: (context, constraints) =>
          _buildCard(context, constraints.maxWidth),
    );
    // One layer of the shared device tilt for the whole card. Inside it, the
    // cover adds a little more rotation, which is what reads as depth.
    final tilted = CardTilt(depth: 1, child: card);
    // The scale wraps the cached card so a press rebuilds this shell only; the
    // card subtree is an identical widget instance and is skipped.
    if (widget.feedback != null || shouldReduceMotion(context)) return tilted;
    return AnimatedScale(
      scale: _pressed ? AppMotion.pressScale : 1,
      duration: AppMotion.press,
      curve: AppMotion.enterCurve,
      child: tilted,
    );
  }

  Widget _buildCard(BuildContext context, double cardWidth) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cardTheme = FeedCardTheme.resolve(context);
    final video = widget.video;
    final menu = _menu;
    final coverRatio = CardCoverScope.ratioOf(context);
    final standardCover = coverRatio == CardCoverRatio.standard;
    final coverImage = _buildCoverImage(context, standardCover: standardCover);
    final menuButton =
        menu != null && (standardCover || widget.feedback == null)
        ? _menuButton(menu, cardWidth)
        : null;
    final playLabel = compactCountLabel(video.playCount, widget.playCountText);
    final danmakuLabel = compactCountLabel(
      video.danmakuCount,
      widget.danmakuCountText,
    );
    final textScaler = MediaQuery.textScalerOf(context);
    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: _titleFontSize,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      height: _titleLineHeight / _titleFontSize,
    );
    final highlighted = (_hovered || _focused) && !_authorHovered;
    final progress = widget.progress;
    return ScrollAwareHoverRegion(
      onHover: (hovered) => _update(() => _hovered = hovered),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(cardTheme.coverRadius + 1),
          border: Border.all(
            color: _focused ? scheme.primary : Colors.transparent,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(cardTheme.coverRadius),
          clipBehavior: Clip.none,
          child: InkWell(
            onTapDown: (_) => _press(true),
            onTapCancel: () => _press(false),
            onTap: widget.feedback == null
                ? () {
                    _press(false);
                    widget.onTap();
                  }
                : null,
            onTertiaryTapUp: WorkspaceLinkScope.middleClick(
              context,
              widget.feedback == null ? () => widget.onTap() : null,
            ),
            onLongPress: widget.feedback == null ? _showMenu : null,
            hoverColor: Colors.transparent,
            hoverDuration: Duration.zero,
            onFocusChange: (value) => _update(() => _focused = value),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: coverRatio.aspectRatio,
                  child: switch (widget.feedback) {
                    final feedback? => VideoCardFeedbackCover(
                      feedback: VideoCardFeedback(
                        busy: feedback.busy,
                        onUndo: feedback.onUndo == null
                            ? null
                            : () => widget.feedback?.onUndo?.call(),
                      ),
                      background: coverImage,
                    ),
                    null => CardTilt(
                      // Adds 0.6° on top of the card's 2.4°, enough for the
                      // cover to read as slightly raised, small enough that the
                      // rounded corners never pull away from the card.
                      depth: .25,
                      child: VideoCardCover(
                        video: video,
                        progress: progress,
                        borderRadius: cardTheme.coverRadius,
                        showWatchLaterButton: widget.showWatchLaterButton,
                        focused: _focused,
                        hovered: _hovered,
                        // VideoCardCover clips the complete cover and overlays.
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            coverImage,
                            // A one-pixel highlight along the top edge is the
                            // glass "edge" without a material layer: painted
                            // once, no blur, no extra compositing.
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: 1,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.centerLeft,
                                      end: Alignment.centerRight,
                                      colors: [
                                        Colors.transparent,
                                        cardTheme.coverHighlight,
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (video.duration > Duration.zero)
                              Positioned(
                                right: 6,
                                // Clear the progress hairline at the bottom.
                                bottom: progress == null ? 6 : 8,
                                child: _DurationLabel(
                                  text: durationLabel(video.duration),
                                  theme: cardTheme,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  },
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Reserve two scaled lines so author rows align across cards.
                      SizedBox(
                        width: double.infinity,
                        height:
                            textScaler.scale(_titleFontSize) *
                                (_titleLineHeight / _titleFontSize) *
                                2 +
                            2,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: HighlightedText(
                                video.title,
                                query: widget.highlightQuery,
                                maxLines: 2,
                                showOverflowTooltip: true,
                                // Hover still reveals the full title. Cards
                                // with actions reserve touch long-press for
                                // their menu instead of the nested tooltip.
                                tooltipTriggerMode: menu == null
                                    ? TooltipTriggerMode.longPress
                                    : TooltipTriggerMode.manual,
                                style: titleStyle?.copyWith(
                                  color: highlighted
                                      ? scheme.primary
                                      : cardTheme.title,
                                ),
                              ),
                            ),
                            if (!standardCover && menuButton != null)
                              menuButton,
                          ],
                        ),
                      ),
                      const SizedBox(height: 5),
                      _AuthorMetadata(
                        video: video,
                        onOpenUser: widget.feedback == null
                            ? widget.onOpenUser == null
                                  ? null
                                  : (id) => widget.onOpenUser?.call(id)
                            : null,
                        hovered: _authorHovered,
                        onHover: (value) =>
                            _update(() => _authorHovered = value),
                        showUpBadge: widget.showUpBadge,
                        reason: widget.showRecommendationReason
                            ? video.recommendationReason
                            : null,
                        showFollowed:
                            widget.showRecommendationReason &&
                            video.isFollowed == true,
                        playLabel: playLabel,
                        danmakuLabel: danmakuLabel,
                        publishText: widget.publishText,
                        publishedAt: widget.publishedAt,
                        publishTooltip: widget.publishTooltip,
                        showPublishTime: !standardCover,
                        trailing: standardCover ? menuButton : null,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _menuButton(VideoCardMenu menu, double cardWidth) {
    final touchPlatform = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    return CardMenuButton(
      anchorKey: _menuAnchor,
      buttonKey: const ValueKey('video-card-title-menu'),
      cardWidth: cardWidth,
      // Keep the 4:3 metadata row in place while the cover offers undo.
      placeholder: widget.feedback != null,
      visible:
          _hovered || _focused || _menuFocused || _menuOpen || touchPlatform,
      busy: menu.busy || _addingWatchLater,
      onFocusChange: (focused) => _update(() => _menuFocused = focused),
      onPressed: _canShowMenu ? _showMenu : null,
    );
  }

  Future<void> _showMenu() async {
    if (!_canShowMenu || _menuOpen || !WorkspaceActivity.isActive(context)) {
      return;
    }
    final id = widget.video.id;
    final generation = _addGeneration;
    final interactions = _interactions;
    _update(() => _menuOpen = true);
    VideoCardMenuAction? selected;
    try {
      if (interactions is VideoCardWatchLaterToggle &&
          widget.showWatchLaterButton &&
          widget.menu?.actions.contains(VideoCardMenuAction.removeWatchLater) !=
              true) {
        final loaded = await interactions.refreshWatchLater();
        if (!mounted ||
            generation != _addGeneration ||
            interactions != _interactions ||
            widget.video.id != id ||
            !WorkspaceActivity.isActive(context)) {
          return;
        }
        if (!loaded) {
          VideoCardInteractionScope.maybeOf(context)
              ?.onNotice(context, '无法读取稍后再看状态，请稍后重试');
          return;
        }
      }
      final menu = _menu;
      if (menu == null || !_canShowMenu) return;
      selected = await showCardMenu<VideoCardMenuAction>(
        context,
        anchorKey: _menuAnchor,
        actions: [
          for (final action in menu.actions)
            (value: action, icon: _menuIcon(action), label: _menuLabel(action)),
        ],
      );
    } finally {
      if (mounted) _update(() => _menuOpen = false);
    }
    // The retained tile may now represent another account, video or action set.
    if (!mounted ||
        selected == null ||
        widget.video.id != id ||
        generation != _addGeneration ||
        interactions != _interactions ||
        !_canShowMenu ||
        !WorkspaceActivity.isActive(context) ||
        _menu?.actions.contains(selected) != true) {
      return;
    }
    if (selected == VideoCardMenuAction.watchLater) {
      await _addWatchLater();
    } else if (selected == VideoCardMenuAction.cancelWatchLater) {
      await _addWatchLater(remove: true);
    } else {
      widget.menu?.onSelected?.call(selected);
    }
  }

  static IconData _menuIcon(VideoCardMenuAction action) => switch (action) {
    VideoCardMenuAction.notInterested => Icons.not_interested_outlined,
    VideoCardMenuAction.watchLater => Icons.watch_later_outlined,
    VideoCardMenuAction.cancelWatchLater => Icons.watch_later_outlined,
    VideoCardMenuAction.removeWatchLater ||
    VideoCardMenuAction.removeFavorite ||
    VideoCardMenuAction.removeHistory => Icons.delete_outline,
  };

  static String _menuLabel(VideoCardMenuAction action) => switch (action) {
    VideoCardMenuAction.notInterested => '不感兴趣',
    VideoCardMenuAction.watchLater => '稍后再看',
    VideoCardMenuAction.cancelWatchLater => '取消稍后再看',
    VideoCardMenuAction.removeWatchLater => '取消稍后再看',
    VideoCardMenuAction.removeHistory => '删除记录',
    VideoCardMenuAction.removeFavorite => '取消收藏',
  };

  Future<void> _addWatchLater({bool remove = false}) async {
    if (!WorkspaceActivity.isActive(context)) return;
    final scope = VideoCardInteractionScope.maybeOf(context);
    if (scope == null || _addingWatchLater) return;
    final id = widget.video.id;
    final generation = ++_addGeneration;
    _update(() => _addingWatchLater = true);
    final interactions = scope.interactions;
    final result = remove && interactions is VideoCardWatchLaterToggle
        ? await (interactions as VideoCardWatchLaterToggle).removeWatchLater(id)
        : await interactions.addWatchLater(id);
    if (!mounted ||
        generation != _addGeneration ||
        widget.video.id != id ||
        scope.interactions !=
            VideoCardInteractionScope.maybeOf(context)?.interactions) {
      return;
    }
    _update(() => _addingWatchLater = false);
    final message = watchLaterResultMessage(result, removing: remove);
    if (message != null && WorkspaceActivity.isActive(context)) {
      scope.onNotice(context, message);
    }
  }

  Widget _buildCoverImage(BuildContext context, {required bool standardCover}) {
    final video = widget.video;
    final url = standardCover
        ? video.cover43Url?.toString() ?? video.coverUrl
        : video.coverUrl;
    final placeholder = _coverFallback(context);
    if (url.isEmpty) return placeholder;
    final normalCard = widget.feedback == null;
    return AppCoverImage(
      url: url,
      excludeFromSemantics: normalCard,
      errorBuilder: (_, _, _) => placeholder,
      frameBuilder: normalCard
          ? (_, child, frame, _) => frame == null ? placeholder : child
          : null,
    );
  }

  /// Placeholder for an empty, loading or failed cover.
  ///
  /// A soft diagonal wash instead of one flat fill: it reads as an image that
  /// has not arrived rather than as a broken box, and it costs a single
  /// gradient paint with no animation.
  Widget _coverFallback(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.surfaceContainerHigh, scheme.surfaceContainerHighest],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.image_outlined,
          size: 26,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

/// Duration chip in the cover's bottom-right corner.
///
/// A translucent scrim with a hairline edge rather than a blurred glass layer;
/// [FeedCardTheme.durationScrim] explains why a feed card cannot afford a
/// backdrop filter per tile. The tone still belongs to the glass family.
final class _DurationLabel extends StatelessWidget {
  const _DurationLabel({required this.text, required this.theme});

  final String text;
  final FeedCardTheme theme;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '时长 $text',
    excludeSemantics: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: theme.durationScrim,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: Colors.white.withValues(alpha: .16),
          width: .5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11.5,
            height: 1.15,
            fontWeight: FontWeight.w500,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ),
  );
}

/// Viewing and danmaku figures on their own line under the author.
///
/// They are the tertiary layer of the card: below the author in tone, with
/// glyphs small enough to read as units rather than as labels. Putting them on
/// the cover (as the previous layout did) would need a scrim over the image for
/// every card; on a two-column phone there is no room for them beside the
/// author, so they get a line of their own.
final class _ViewCounts extends StatelessWidget {
  const _ViewCounts({
    required this.playLabel,
    required this.danmakuLabel,
    required this.color,
  });

  final String playLabel;
  final String danmakuLabel;
  final Color color;

  /// What [compactCountLabel] returns when a count is unknown.
  static const _unknown = '—';

  @override
  Widget build(BuildContext context) {
    final hasPlay = playLabel.isNotEmpty && playLabel != _unknown;
    final hasDanmaku = danmakuLabel.isNotEmpty && danmakuLabel != _unknown;
    // A missing count is left out rather than shown as a dash: an em dash next
    // to an icon reads as a broken value, and the row has nothing to align to.
    if (!hasPlay && !hasDanmaku) return const SizedBox.shrink();
    return Semantics(
      label: [
        if (hasPlay) '观看 $playLabel',
        if (hasDanmaku) '弹幕 $danmakuLabel',
      ].join('，'),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasPlay) Flexible(child: _stat(BiliIcons.playCount, playLabel)),
          if (hasPlay && hasDanmaku) const SizedBox(width: 10),
          if (hasDanmaku)
            Flexible(child: _stat(BiliIcons.danmaku, danmakuLabel)),
        ],
      ),
    );
  }

  Widget _stat(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 12, color: color.withValues(alpha: .85)),
      const SizedBox(width: 3),
      Flexible(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            height: 15 / 11.5,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ],
  );
}

final class _AuthorMetadata extends StatelessWidget {
  const _AuthorMetadata({
    required this.video,
    required this.onOpenUser,
    required this.hovered,
    required this.onHover,
    required this.showUpBadge,
    required this.reason,
    required this.showFollowed,
    required this.playLabel,
    required this.danmakuLabel,
    required this.publishText,
    required this.publishedAt,
    required this.publishTooltip,
    required this.showPublishTime,
    this.trailing,
  });
  final VideoSummary video;
  final ValueChanged<UserId>? onOpenUser;
  final bool hovered;
  final ValueChanged<bool> onHover;
  final bool showUpBadge;
  final String? reason;
  final bool showFollowed;
  final String playLabel;
  final String danmakuLabel;
  final String publishText;
  final DateTime? publishedAt;
  final String? publishTooltip;
  final bool showPublishTime;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cardTheme = FeedCardTheme.resolve(context);
    final id = video.authorId;
    final openUser = onOpenUser;
    final openAuthor = id != null && id.isValid && openUser != null
        ? () => openUser(id)
        : null;
    final timeLabel = showPublishTime
        ? commentTimeLabel(video.publishedAt ?? publishedAt)
        : '';
    final dateText = timeLabel.isEmpty ? publishText : timeLabel;
    final metadataStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 16 / 12,
      color: cardTheme.secondaryText,
    );
    final reasonText = reason?.trim() ?? '';
    final labels = [
      if (reasonText.isNotEmpty) reasonText,
      if (showFollowed && !const {'已关注', '新关注'}.contains(reasonText)) '已关注',
    ];
    final author = ScrollAwareHoverRegion(
      onHover: onHover,
      child: InkWell(
        onTap: openAuthor,
        onTertiaryTapUp: WorkspaceLinkScope.middleClick(context, openAuthor),
        hoverColor: Colors.transparent,
        hoverDuration: Duration.zero,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showUpBadge) ...[
              const BiliUpBadge(size: 16),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                video.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: metadataStyle?.copyWith(
                  color: hovered ? theme.colorScheme.primary : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    Widget badge(String text) => Tooltip(
      message: text,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(
            0xFFFF7F50,
          ).withValues(alpha: theme.brightness == Brightness.dark ? .18 : .1),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Color(0xFFFF7F50)),
          ),
        ),
      ),
    );
    final published = Text(
      dateText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: metadataStyle?.copyWith(color: cardTheme.tertiaryText),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (labels.isNotEmpty) ...[
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * .35,
                    ),
                    child: labels.length == 1
                        ? badge(labels.single)
                        : Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final label in labels) badge(label),
                            ],
                          ),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: author),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 3),
            // Counts own the left of the second line; the publish time sits at
            // the far right, so a long UP name is never squeezed by either.
            Row(
              children: [
                Expanded(
                  child: _ViewCounts(
                    playLabel: playLabel,
                    danmakuLabel: danmakuLabel,
                    color: cardTheme.tertiaryText,
                  ),
                ),
                if (showPublishTime && dateText.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * .45,
                    ),
                    child: publishTooltip == null
                        ? published
                        : Tooltip(message: publishTooltip, child: published),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }
}
