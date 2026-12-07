import 'dart:async';
import 'dart:math' as math;

import '../../../shared/ui/recommendation_playback_scope.dart';
import '../../../domain/recommendation_playback_context.dart';

import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/window_service.dart';
import '../../../core/platform/picture_in_picture_service.dart';
import '../../../core/platform/window_size_policy.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../core/platform/fold_state_manager.dart';
import '../../../core/presentation/motion_preferences.dart';
import '../../../core/presentation/history_back_region.dart';
import '../../../core/presentation/android_system_ui.dart';
import '../../../core/presentation/mobile_playback_status_bar.dart';
import '../../../shared/ui/playback_page_commands.dart';
import '../../../shared/ui/featured_paging_scope.dart';
import '../../../shared/ui/playback_sidebar_toggle.dart';
import '../../../shared/ui/featured_navigation_scope.dart';
import '../../../shared/ui/playback_navigation.dart';
import '../../../shared/ui/collapsed_playback_header.dart';
import '../../../shared/ui/content_link_scope.dart';
import '../../../domain/content_link.dart';
import '../../../shared/ui/width_layout_builder.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_glass_menu.dart';
import '../../../shared/ui/danmaku_composer_draft.dart';
import '../../../shared/ui/player_controls_menu_scope.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../../../domain/video.dart';
import '../../settings/domain/app_settings.dart';
import '../../../core/input/shortcut_dispatcher.dart';
import '../../../core/input/input_stroke.dart';
import '../../../core/presentation/input_scope.dart';
import '../application/playback_shortcut_controller.dart';
import '../application/playback_session.dart';
import '../application/playback_viewers_controller.dart';
import '../domain/playback_repository.dart';
import '../domain/content_playback.dart';
import 'player_settings_dialog.dart';
import 'player_danmaku_dialog.dart';
import 'player_more_dialog.dart';
import 'player_bounds_builder.dart';
import 'player_control_labels.dart';
import 'player_loading_indicator.dart';
import 'casting_dialog.dart';
import 'casting_player_view.dart';
import '../domain/casting.dart';
import '../application/casting_controller.dart';
import 'player_swipe_controls.dart';
import 'player_seek_controls.dart';
import 'player_picture_controls.dart';
import 'audio_playback_view.dart';
import 'listening_sleep_timer_button.dart';
import 'playback_timeline_bar.dart';
import 'laptop_playback_layout.dart';
import 'playback_snapshot_builder.dart';
import 'live_stream_menu.dart';
import 'live_stream_picker.dart';
import 'mini_player.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../../shared/ui/shortcut_hint.dart';
import '../../settings/domain/shortcut_settings.dart';

import '../../../shared/ui/glass_media_button.dart';

class PlaybackPanel extends ConsumerStatefulWidget {
  const PlaybackPanel({
    super.key,
    this.detail,
    this.part,
    this.target,
    this.title,
    required this.settings,
    required this.onToggleComments,
    required this.window,
    this.danmakuComposerBuilder,
    this.danmakuOverlayBuilder,
  });
  final VideoDetail? detail;
  final VideoPart? part;
  final ContentPlaybackTarget? target;
  final String? title;
  final AppSettings settings;
  final VoidCallback onToggleComments;
  final WindowService window;
  final WidgetBuilder? danmakuComposerBuilder;
  final WidgetBuilder? danmakuOverlayBuilder;

  @override
  ConsumerState<PlaybackPanel> createState() => _PlaybackPanelState();
}

class _PlaybackPanelState extends ConsumerState<PlaybackPanel>
    with WidgetsBindingObserver {
  late final PlaybackSession _session;
  RecommendationPlaybackContext? _recommendation;
  late FlutterView _view;
  late final PlaybackShortcutController _shortcuts;
  late final ValueNotifier<AppSettings> _settings;
  CastingController? _casting;
  bool _devicePickerOpen = false;
  final _remote = ValueNotifier<CastingController?>(null);
  final _pageCommands = ValueNotifier<PlaybackPageCommands?>(null);
  final _navigation = ValueNotifier<PlaybackNavigation?>(null);
  final _danmakuDraft = TextEditingController();
  int? _handledCompletionGeneration;
  // Inline and fullscreen views are recreated, but share the page's intent.
  late final _controlsVisible = ValueNotifier(
    widget.settings.playerControlsMode != PlayerControlsMode.click,
  );
  bool _isFeatured = false;
  final _fullScreenExitCover = ValueNotifier(false);
  final _panelPicture = PlayerPictureController();
  FeaturedInlinePicture? _featuredInline;
  PlayerPictureController get _picture =>
      _featuredInline?.controller ?? _panelPicture;
  late int _pictureGeneration;
  bool _fullScreen = false;
  bool _miniPlayer = false;
  bool _systemPip = false;
  OverlayEntry? _miniOverlay;
  Object? _miniRequest;
  Timer? _pipExitTimer;
  bool _fullScreenPresented = false;
  bool _active = false;
  ContentLink? _contentLink;
  Duration? _linkPosition;
  Duration? _takeLinkPosition() {
    final position = _linkPosition;
    _linkPosition = null;
    return position;
  }

  bool _surfaceReady = false;
  Object? _activityRequest;
  _PlayerFullScreenRoute<void>? _fullScreenRoute;
  NavigatorState? _fullScreenNavigator;
  Object? _fullScreenRequest;
  Completer<void>? _browseLayoutReady;
  FullScreenOrientation? _fullScreenOrientation;
  StreamSubscription<FullScreenOrientation?>? _deviceOrientationSubscription;
  bool? _viewLandscape;
  bool _landscapeRotationPending = false;
  bool _rotationCallbackPending = false;
  bool _physicalLandscapeSeen = false;
  Object? _portraitExitRequest;
  Object? _deviceOrientationOwner;
  FullScreenOrientation? _deviceOrientation;
  // Posture source kept subscribed so the orientation unlock can be issued as a
  // platform command; build() may not perform side effects.
  FoldStateManager? _foldManager;
  bool _laptopSplit = false;
  // Orientation to pin while the device stands on a table. Leaving the window
  // free would let a slight turn rotate the whole surface, which turns the
  // crease vertical and drops the layout out of the laptop hold for good.
  FullScreenOrientation? _laptopOrientation;
  // The user left fullscreen while the device was standing. Reset when the
  // device leaves the hold, so standing it up again takes over the screen.
  bool _autoFullScreenSuppressed = false;
  bool _autoFullScreenPending = false;
  // The split was dismissed but the device is still standing. Mirrors the view's
  // own flag, which it needs to redraw immediately; here it only decides whether
  // the hold still owns the window orientation. Reset with the hold.
  bool _laptopPinReleased = false;
  // Menus and dialogs the player currently has open. Folding must not push the
  // fullscreen route on top of one of them.
  int _openMenus = 0;
  bool? _rotationCompact, _displayCompact;
  bool _deviceOrientationBaselinePending = false;
  bool _deviceRotationBlocked = false;
  bool _metricsBaselinePending = false;
  static final _windowStates = Expando<_WindowFullScreenState>();
  _WindowFullScreenState get _windowState =>
      _windowStates[widget.window] ??= _WindowFullScreenState();

  @override
  void initState() {
    super.initState();
    _settings = ValueNotifier(widget.settings);
    _session = ref.read(playbackSessionProvider)..attach(this);
    _pictureGeneration = _session.sourceGeneration;
    _session.addListener(_syncPicture);
    _session.snapshots.addListener(_updateFullScreenOrientation);
    // The hold can be standing before the page has a picture to show, so the
    // takeover is re-offered once the media resolves.
    _session.snapshots.addListener(_maybeAutoFullScreen);
    _session.snapshots.addListener(_onPlaybackCompleted);
    _shortcuts = PlaybackShortcutController(
      session: _session,
      settings: () => widget.settings.shortcuts,
      active: () => mounted && _active && _remote.value == null,
      fullscreen: () => _fullScreen || _miniPlayer,
      toggleFullscreen: () {
        if (_miniPlayer) {
          unawaited(_exitMiniPlayer());
        } else if (_fullScreen) {
          unawaited(_exitFullScreen());
        } else {
          unawaited(_enterFullScreen());
        }
      },
      toggleDanmaku: () => widget.onToggleComments(),
      volumeFeedback: (volume) {
        if (mounted && _active) showAppNotice(context, '音量 ${volume.round()}%');
      },
    );
    WidgetsBinding.instance.addObserver(this);
    PictureInPictureService.instance.active.addListener(_pipChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindFoldState();
    final featured = FeaturedPagingScope.maybeOf(context);
    final isFeatured = featured != null;
    final featuredChanged = isFeatured != _isFeatured;
    _isFeatured = isFeatured;
    _featuredInline = featured?.inlinePicture;
    final recommendation = RecommendationPlaybackScope.of(context);
    final recommendationChanged = recommendation != _recommendation;
    _recommendation = recommendation;
    _view = View.of(context);
    _viewLandscape ??= _isRotationLandscape;
    _rotationCompact ??= _usesCompactRotation;
    _displayCompact ??= _isPhoneDisplay;
    final commands = PlaybackPageCommands.maybeOf(context);
    final navigation = PlaybackNavigation.maybeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _pageCommands.value = commands;
        _navigation.value = navigation;
      }
    });
    final active = WorkspaceActivity.isActive(context);
    final link = ContentLinkScope.of(context);
    final linkChanged = link != _contentLink;
    if (linkChanged) {
      _contentLink = link;
      _linkPosition = link.position;
    }
    if (active) widget.window.onMiniPlayerRequested = _requestMiniPlayer;
    if (_active == active) {
      if (active && featuredChanged) _configure();
      if (active &&
          ((linkChanged && _linkPosition != null) || recommendationChanged)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _active && _contentLink == link) {
            unawaited(
              _session.activate(
                this,
                widget.detail,
                widget.part,
                recommendation: _recommendation,
                target: widget.target,
                title: widget.title,
                featured: _isFeatured,
                position: _takeLinkPosition(),
              ),
            );
          }
        });
      }
      return;
    }
    _active = active;
    _surfaceReady = false;
    final activityRequest = Object();
    _activityRequest = activityRequest;
    if (!active) {
      _dismissMiniPlayer();
      _landscapeRotationPending = false;
      _shortcuts.cancel();
      _dismissFullScreen();
      // A dismissal belongs to the visit it was made in. Coming back to the
      // page while the device still stands gets the split again.
      _autoFullScreenSuppressed = false;
      // A visit that ends with a menu open cannot leave the count behind: it
      // gates the take-over, so a stale one would silently disable the hold.
      _openMenus = 0;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !identical(_activityRequest, activityRequest)) return;
      if (active) {
        _configure();
        unawaited(
          _session.activate(
            this,
            widget.detail,
            widget.part,
            recommendation: _recommendation,
            target: widget.target,
            title: widget.title,
            visible: _active,
            featured: _isFeatured,
            position: _takeLinkPosition(),
          ),
        );
        _pauseInBackground(WidgetsBinding.instance.lifecycleState);
        // Give an outgoing inline or fullscreen surface a frame to unmount.
        WidgetsBinding.instance.scheduleFrame();
        await WidgetsBinding.instance.endOfFrame;
        if (mounted &&
            _active &&
            identical(_activityRequest, activityRequest)) {
          setState(() => _surfaceReady = true);
          // Opening the page while the device is already standing has no fold
          // change to react to, so the takeover is offered from here.
          _maybeAutoFullScreen();
        }
      } else {
        unawaited(_session.deactivate(this));
      }
    });
  }

  void _configure() => _session.configureSettings(
    _isFeatured
        ? widget.settings.copyWith(playbackMode: PlaybackMode.singleLoop)
        : widget.settings,
  );

  bool _mustPauseInBackground(AppLifecycleState? state) =>
      (!widget.settings.backgroundPlayback ||
          !widget.window.supportsBackgroundAudio) &&
      !widget.window.hasDesktopWindow &&
      (state == AppLifecycleState.paused || state == AppLifecycleState.hidden);

  void _pauseInBackground(AppLifecycleState? state) {
    // Hidden workspace pages can still own playback and must observe the same
    // system background policy as the visible player.
    if (_mustPauseInBackground(state) && _session.ownsPlayback(this)) {
      unawaited(_session.pause());
    }
  }

  void _onPlaybackCompleted() {
    if (_remote.value != null) return;
    if (!_isFeatured &&
        widget.target == null &&
        widget.detail?.isInteractive == true) {
      return;
    }
    final snapshot = _session.snapshots.value;
    if (snapshot.phase == PlaybackPhase.playing) {
      _handledCompletionGeneration = null;
    }
    final generation = _session.sourceGeneration;
    if (snapshot.phase != PlaybackPhase.ended ||
        _handledCompletionGeneration == generation ||
        _session.isResolving ||
        _session.media == null) {
      return;
    }
    _handledCompletionGeneration = generation;
    scheduleMicrotask(() async {
      final commands = _pageCommands.value;
      if (!mounted ||
          _mustPauseInBackground(WidgetsBinding.instance.lifecycleState) ||
          !_session.canAutoAdvance ||
          !_session.ownsPlayback(this) ||
          _session.isLive ||
          _session.sourceGeneration != generation ||
          _session.snapshots.value.phase != PlaybackPhase.ended ||
          _session.detail?.summary.id != widget.detail?.summary.id ||
          _session.part?.playbackKey != widget.part?.playbackKey ||
          _session.contentTarget != widget.target) {
        return;
      }
      final mode = _session.playbackMode;
      final action = switch (mode) {
        PlaybackMode.pause => null,
        PlaybackMode.continuous when commands?.hasNext == true =>
          widget.settings.continuousPlayback ? commands?.onCompleted : null,
        PlaybackMode.continuous =>
          widget.settings.continuousRelatedPlayback
              ? commands?.onRelatedCompleted
              : null,
        PlaybackMode.listLoop => commands?.onLoopCompleted,
        PlaybackMode.singleLoop => null,
      };
      if (action != null) {
        await action();
        if (mounted && _session.ownsPlayback(this)) {
          requestBackgroundPlaybackFrame();
        }
      } else if (mode == PlaybackMode.listLoop ||
          mode == PlaybackMode.singleLoop) {
        unawaited(_session.repeatCompleted(generation));
      }
    });
  }

  @override
  void didUpdateWidget(covariant PlaybackPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged =
        widget.detail?.summary.id != oldWidget.detail?.summary.id ||
        widget.part?.playbackKey != oldWidget.part?.playbackKey ||
        widget.target != oldWidget.target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The dialog's editor lives on another route and may still be mounted.
      if (sourceChanged) _danmakuDraft.clear();
      if (!_active && !_session.ownsPlayback(this)) return;
      if (sourceChanged) {
        unawaited(
          _session.activate(
            this,
            widget.detail,
            widget.part,
            recommendation: _recommendation,
            target: widget.target,
            title: widget.title,
            visible: _active,
            featured: _isFeatured,
            position: _takeLinkPosition(),
          ),
        );
      } else if (widget.target is LivePlaybackTarget &&
          widget.title != oldWidget.title) {
        _session.updateContentTitle(this, widget.target, widget.title);
      }
      if (!identical(widget.settings, oldWidget.settings)) _configure();
      _pauseInBackground(WidgetsBinding.instance.lifecycleState);
    });
    if (sourceChanged ||
        widget.settings.shortcuts != oldWidget.settings.shortcuts) {
      _shortcuts.cancel();
    }
    if (!identical(widget.settings, oldWidget.settings)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _settings.value = widget.settings;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _shortcuts.cancel();
      _landscapeRotationPending = false;
      _portraitExitRequest = null;
      _stopDeviceOrientation();
    } else {
      _syncDeviceOrientation();
    }
    _pauseInBackground(state);
  }

  @override
  void dispose() {
    _foldManager?.removeListener(_onFoldStateChanged);
    PictureInPictureService.instance.active.removeListener(_pipChanged);
    _dismissMiniPlayer();
    if (widget.window.onMiniPlayerRequested == _requestMiniPlayer) {
      widget.window.onMiniPlayerRequested = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _session.snapshots.removeListener(_updateFullScreenOrientation);
    _session.snapshots.removeListener(_maybeAutoFullScreen);
    _session.snapshots.removeListener(_onPlaybackCompleted);
    _dismissFullScreen();
    _session.removeListener(_syncPicture);
    final featured = _featuredInline;
    if (featured != null) scheduleMicrotask(() => featured.setSuspended(false));
    _panelPicture.dispose();
    _casting?.removeListener(_syncCasting);
    _casting?.dispose();
    _session.setRemotePlayback(this, false);
    _remote.dispose();
    _shortcuts.dispose();
    _session.detach(this);
    _settings.dispose();
    _controlsVisible.dispose();
    _fullScreenExitCover.dispose();
    _pageCommands.dispose();
    _navigation.dispose();
    _danmakuDraft.dispose();
    super.dispose();
  }

  void _dismissFullScreen() {
    _completeBrowseLayoutWait();
    _shortcuts.cancel();
    _portraitExitRequest = null;
    _stopDeviceOrientation();
    final request = _fullScreenRequest;
    _fullScreenRequest = null;
    // A disposed Navigator may never complete push(). Release platform state
    // independently, still ordered behind any pending entry for this owner.
    if (request != null) unawaited(_setWindowFullScreen(request, false));
    final route = _fullScreenRoute;
    final navigator = _fullScreenNavigator;
    if (route != null && navigator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive && navigator.mounted) navigator.removeRoute(route);
      });
    }
  }

  bool _exitingFullScreen = false;
  Widget _fullScreenPage(
    BuildContext routeContext,
    Object request,
    Widget player,
  ) {
    final info = PlaybackInfoScope.read(context);
    if (info != null) {
      player = PlaybackInfoScope(
        showInfo: false,
        tooltip: '返回播放页并展开信息',
        onToggle: () {
          if (!mounted || !_active || !identical(request, _fullScreenRequest)) {
            return;
          }
          final current = PlaybackInfoScope.read(context);
          if (current != null && !current.showInfo) current.onToggle();
          unawaited(_exitFullScreen());
        },
        child: player,
      );
    }
    if (Theme.of(routeContext).platform != TargetPlatform.iOS) return player;
    return ColoredBox(
      color: Colors.black,
      child: HistoryBackRegion(
        enabled: true,
        identity: request,
        iosEdgeOnly: true,
        onBack: () => unawaited(_exitFullScreen()),
        child: player,
      ),
    );
  }

  Future<void> _exitFullScreen() async {
    if (_exitingFullScreen) return;
    _exitingFullScreen = true;
    // Choosing to leave the split while the device stands is a decision about
    // the hold, not about the moment: without this the very next fold report
    // would drag the user straight back into the layout they just dismissed.
    if (_laptopSplit) _autoFullScreenSuppressed = true;
    _fullScreenExitCover.value =
        !widget.window.hasDesktopWindow && _isPhoneDisplay;
    _fullScreenPresented = false;
    _stopDeviceOrientation();
    try {
      _shortcuts.cancel();
      final route = _fullScreenRoute;
      final navigator = _fullScreenNavigator;
      final request = _fullScreenRequest;
      FocusManager.instance.primaryFocus?.unfocus(
        disposition: UnfocusDisposition.scope,
      );
      // Flush focus/semantics before removing the fullscreen subtree.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted &&
          navigator != null &&
          navigator.mounted &&
          route != null &&
          route.isCurrent) {
        if (!widget.window.hasDesktopWindow && request != null) {
          // Keep the black route over the workspace while native rotation and
          // system-bar insets are restored. The platform reply is not a frame.
          await _setWindowFullScreen(request, false);
          if (!mounted ||
              !_active ||
              !identical(request, _fullScreenRequest) ||
              !route.isCurrent) {
            return;
          }
          await _waitForBrowseFrame();
        }
        if (mounted && navigator.mounted && route.isCurrent) {
          route.allowPop = true;
          navigator.pop();
        }
      } else if (route == null) {
        _dismissFullScreen();
      }
    } finally {
      _exitingFullScreen = false;
      if (mounted && (_fullScreenRoute?.isCurrent ?? false)) {
        _fullScreenExitCover.value = false;
      }
    }
  }

  bool get _browseLayoutRestored =>
      !widget.window.keepsBrowsePortrait ||
      !_isPhoneDisplay ||
      (!_isViewLandscape && _view.padding.top > 0);

  void _completeBrowseLayoutWait() {
    final ready = _browseLayoutReady;
    if (ready != null && !ready.isCompleted) ready.complete();
  }

  Future<void> _waitForBrowseFrame() async {
    if (!_browseLayoutRestored) {
      final ready = Completer<void>();
      _browseLayoutReady = ready;
      // An OS that refuses rotation must not trap the user in fullscreen.
      final timeout = Timer(const Duration(seconds: 2), () {
        if (!ready.isCompleted) ready.complete();
      });
      try {
        await ready.future;
      } finally {
        timeout.cancel();
        if (identical(_browseLayoutReady, ready)) _browseLayoutReady = null;
      }
    }
    await WidgetsBinding.instance.endOfFrame;
  }

  /// Orientation actually asked of the window.
  ///
  /// The split layout is bound to the crease, so the physical hold decides
  /// where the picture ends. Asking for the video's landscape there would
  /// rotate the whole window and swing the deck off the panel resting on the
  /// table. Leaving the window free is just as wrong: a slight turn rotates the
  /// surface, the crease becomes vertical, and the device can no longer be in
  /// the laptop hold at all. So the hold pins the orientation it was entered
  /// in, and the video ratio takes over again once the device is unfolded.
  ///
  /// The pin exists for the split. Once the user dismisses the split the window
  /// is a plain fullscreen video again, so the video's own orientation takes
  /// over at once instead of leaving rotation frozen until the device unfolds.
  FullScreenOrientation? get _windowFullScreenOrientation {
    if (!_laptopSplit || _laptopPinReleased) return _fullScreenOrientation;
    final pin = _laptopOrientation;
    if (pin != null) return pin;
    // The hold can be reported before any window geometry has arrived. Hold the
    // surface in the shape it already has instead of forcing the video's own
    // preference on it; the pin replaces this as soon as one is resolved.
    final physical = _view.physicalSize;
    if (physical.isEmpty) return _fullScreenOrientation;
    return physical.width > physical.height
        ? FullScreenOrientation.landscape
        : FullScreenOrientation.portrait;
  }

  Future<void> _setWindowFullScreen(Object request, bool enabled) {
    final operation = _windowState.commands.then((_) async {
      if (enabled) {
        if (!identical(_fullScreenRequest, request) || !mounted || !_active) {
          return;
        }
        _windowState.owner = request;
        await widget.window.setFullScreen(
          true,
          orientation: _windowFullScreenOrientation,
        );
      } else if (identical(_windowState.owner, request)) {
        await widget.window.setFullScreen(false);
        if (identical(_windowState.owner, request)) _windowState.owner = null;
      }
    });
    _windowState.commands = operation.then(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  FullScreenOrientation? get _videoOrientation {
    final dimensions = _session.snapshots.value.videoDimensions;
    if (dimensions == null || dimensions.width <= 0 || dimensions.height <= 0) {
      return null;
    }
    return dimensions.width > dimensions.height
        ? FullScreenOrientation.landscape
        : FullScreenOrientation.portrait;
  }

  FullScreenOrientation? get _preferredFullScreenOrientation {
    return _videoOrientation ??
        _fullScreenOrientation ??
        (_isViewLandscape
            ? FullScreenOrientation.landscape
            : FullScreenOrientation.portrait);
  }

  bool get _isPhoneDisplay {
    if (widget.window.hasDesktopWindow) return false;
    // Orientation locks can letterbox tablets. Use the physical display rather
    // than the app viewport, which can already be narrowed by compatibility mode
    // or multi-window. The shortest side keeps phone rotation below the cutoff.
    return WindowSizePolicy.compactDisplay(WindowSizePolicy.displaySize(_view));
  }

  bool get _usesCompactRotation {
    if (widget.window.hasDesktopWindow ||
        (!_fullScreen && !widget.window.allowsAutomaticRotation)) {
      return false;
    }
    final view = _view;
    return WindowSizePolicy.compactLayout(
      mobile: true,
      displaySize: WindowSizePolicy.displaySize(view),
      availableWidth: WindowSizePolicy.availableWidth(view),
    );
  }

  bool get _isViewLandscape {
    final size = _view.physicalSize;
    return size.width > size.height;
  }

  bool get _isRotationLandscape {
    if (_isPhoneDisplay) return _isViewLandscape;
    final size = WindowSizePolicy.displaySize(_view);
    // A narrow tablet split can remain portrait-shaped after the device turns.
    // Its unrestricted display rotation, rather than a window resize, is input.
    return size.width > size.height;
  }

  bool get _appResumed =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void didChangeMetrics() {
    if (_browseLayoutRestored) _completeBrowseLayoutWait();
    final landscape = _isRotationLandscape;
    final compact = _usesCompactRotation;
    final phone = _isPhoneDisplay;
    final sizeClassChanged =
        compact != _rotationCompact || phone != _displayCompact;
    _rotationCompact = compact;
    _displayCompact = phone;
    if (sizeClassChanged) {
      // Folding, unfolding and split-window boundaries change layout, not the
      // user's fullscreen intent. The next sensor sample is a new baseline.
      _viewLandscape = landscape;
      _landscapeRotationPending = false;
      _portraitExitRequest = null;
      _physicalLandscapeSeen = false;
      _deviceOrientationBaselinePending = true;
      _metricsBaselinePending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // Display metadata and the view rectangle can arrive separately during
        // the same fold. Consume the final rectangle as the new baseline.
        _metricsBaselinePending = false;
        _viewLandscape = _isRotationLandscape;
      });
    } else if (landscape != _viewLandscape) {
      _viewLandscape = landscape;
      _landscapeRotationPending =
          !_fullScreen &&
          _active &&
          _appResumed &&
          compact &&
          (!phone ||
              (widget.window.supportsPhoneRotationActions &&
                  !_deviceRotationBlocked)) &&
          !_metricsBaselinePending &&
          !widget.window.keepsBrowsePortrait &&
          landscape;
      if (landscape) _portraitExitRequest = null;
      if (!landscape &&
          _fullScreen &&
          compact &&
          (!phone ||
              (widget.window.supportsPhoneRotationActions &&
                  !_deviceRotationBlocked)) &&
          !_metricsBaselinePending &&
          !widget.window.keepsBrowsePortrait &&
          _videoOrientation == FullScreenOrientation.landscape) {
        _schedulePortraitExit(_fullScreenRequest);
      }
    }
    _updateFullScreenOrientation();
  }

  /// Whether the standing device owns the screen right now, or is on its way to
  /// owning it.
  ///
  /// Standing the device up usually turns it far enough to look like a rotation,
  /// and the rotation path enters fullscreen before the hold has been confirmed.
  /// That wins the race and shows the plain player for a beat before the split
  /// replaces it, so the hold — and its confirmation window — has to hold the
  /// rotation path back.
  bool get _laptopHoldOwnsScreen =>
      _laptopSplit || (_foldManager?.isSettlingLaptop ?? false);

  void _scheduleAutoFullScreen() {
    if (_rotationCallbackPending ||
        !_landscapeRotationPending ||
        !_active ||
        !_appResumed ||
        !_usesCompactRotation ||
        _fullScreen ||
        _laptopHoldOwnsScreen ||
        !_session.ownsPlayback(this) ||
        !_session.snapshots.value.desiredPlaying ||
        _videoOrientation != FullScreenOrientation.landscape) {
      return;
    }
    _rotationCallbackPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rotationCallbackPending = false;
      if (!mounted ||
          !_active ||
          !_appResumed ||
          !_usesCompactRotation ||
          !_landscapeRotationPending ||
          _laptopHoldOwnsScreen ||
          (!_isRotationLandscape &&
              _deviceOrientation != FullScreenOrientation.landscape) ||
          !_session.ownsPlayback(this) ||
          !_session.snapshots.value.desiredPlaying ||
          _videoOrientation != FullScreenOrientation.landscape ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      unawaited(_enterFullScreen());
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _schedulePortraitExit(Object? request) {
    if (request == null) return;
    // A landscape video on a portrait-held device is the expected split state,
    // not a reason to leave fullscreen: the crease already decides the layout.
    // Once the split is dismissed the window is a plain fullscreen video again
    // and turns with the device like any other.
    if (_laptopSplit && !_laptopPinReleased) return;
    final exitRequest = Object();
    _portraitExitRequest = exitRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _active &&
          _appResumed &&
          _usesCompactRotation &&
          identical(exitRequest, _portraitExitRequest) &&
          identical(request, _fullScreenRequest)) {
        unawaited(_exitFullScreen());
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Keeps the window orientation in step with the fold state.
  ///
  /// Runs from [didChangeDependencies] because the state arrives through an
  /// inherited scope, and the command is issued from here rather than from
  /// build so the frame is never used for platform side effects.
  void _bindFoldState() {
    final manager = FoldStateScope.maybeManagerOf(context);
    if (identical(manager, _foldManager)) return;
    _foldManager?.removeListener(_onFoldStateChanged);
    _foldManager = manager;
    manager?.addListener(_onFoldStateChanged);
    _applyFoldHold(manager);
  }

  /// Aligns the split state with [holdWindowOrientation].
  ///
  /// The hold exists whenever the device is half opened and a window has been
  /// reported — even when the crease arrives vertically, because that is what a
  /// window pinned by a landscape video looks like after folding. The hold's
  /// orientation then turns the window until the crease runs across it and the
  /// split layout can appear.
  void _applyFoldHold(FoldStateManager? manager) {
    final hold = holdWindowOrientation(
      manager?.snapshot ?? FoldSnapshot.unknown,
      manager?.windowSize ?? Size.zero,
    );
    _laptopSplit = hold != null;
    _laptopOrientation = hold;
    _maybeAutoFullScreen();
  }

  void _onFoldStateChanged() {
    final snapshot = _foldManager?.snapshot ?? FoldSnapshot.unknown;
    final hold = holdWindowOrientation(
      snapshot,
      _foldManager?.windowSize ?? Size.zero,
    );
    // Turning a standing device can make the platform drop or re-derive the
    // fold under this window while the hinge angle still says half opened. The
    // hold has not ended — the pin is re-asserted instead of released, and the
    // split resumes as soon as the crease is reported across the window again.
    if (hold == null && snapshot.isPhysicallyHalfOpen && _laptopSplit) {
      _refreshWindowOrientation();
      return;
    }
    final laptop = hold != null;
    if (laptop == _laptopSplit) {
      // The hold can be published before the window has ever been reported, so
      // the pin would stay empty and the player would fall back to the video's
      // own landscape preference — which is exactly how a turn of the wrist
      // used to break the layout. Fill it in as soon as it can be resolved.
      if (laptop && !_laptopPinReleased && _laptopOrientation != hold) {
        _laptopOrientation = hold;
        _refreshWindowOrientation();
      }
      return;
    }
    _laptopSplit = laptop;
    _laptopOrientation = hold;
    // Leaving the hold is the only thing that revives a fullscreen the user
    // dismissed, so folding again re-offers the split.
    if (!laptop) {
      _autoFullScreenSuppressed = false;
      _laptopPinReleased = false;
    }
    // Dependents rebuild from the inherited scope; only the platform command
    // needs a nudge. Suppressing the split lands here too, which is what
    // restores the video's own orientation.
    _refreshWindowOrientation();
    _maybeAutoFullScreen();
  }

  /// Re-sends the active fullscreen request so a posture change locks or
  /// releases the rotation without leaving and re-entering fullscreen.
  void _refreshWindowOrientation() {
    final request = _fullScreenRequest;
    if (widget.window.hasDesktopWindow || request == null || !_active) return;
    if (!_fullScreen || !_fullScreenPresented) return;
    unawaited(_setWindowFullScreen(request, true));
  }

  /// The view dismissed the split while the device still stands.
  ///
  /// The pin only exists to keep the crease horizontal for the split, so it is
  /// released with it: the window follows the video again and a turn of the
  /// device acts on a plain fullscreen player instead of being ignored until the
  /// device is unfolded.
  void _releaseLaptopPin() {
    if (_laptopPinReleased) return;
    _laptopPinReleased = true;
    _laptopOrientation = null;
    _refreshWindowOrientation();
  }

  /// Takes over the screen whenever the device is standing on a table.
  ///
  /// Two roads lead here and they want the same thing: the page is opened while
  /// the hold is already standing, or the hold is entered while a video plays.
  /// Both have to end in fullscreen, because the split layout only exists there
  /// — the inline player has no crease of its own to cut at.
  ///
  /// Two things keep the takeover from fighting the user. It only fires for a
  /// picture worth the screen, and it stays quiet after a fullscreen the user
  /// dismissed themselves: [FoldStateManager] withholds the hold until it has
  /// settled, and [_autoFullScreenSuppressed] is only cleared by leaving the
  /// hold, so standing the device up again re-offers the split.
  void _maybeAutoFullScreen() {
    if (!mounted ||
        !_active ||
        !_surfaceReady ||
        // A paused app produces no frames, so the take-over would stall on its
        // first endOfFrame and finish without warning when the app comes back.
        !_appResumed ||
        _fullScreen ||
        _miniPlayer ||
        _exitingFullScreen ||
        !_laptopSplit ||
        _autoFullScreenSuppressed ||
        // A route pushed above this page belongs to the user's current task; the
        // player must not climb on top of a composer or a menu.
        _openMenus > 0 ||
        _autoFullScreenPending) {
      return;
    }
    final snapshot = _session.snapshots.value;
    if (_session.audioOnly ||
        !_session.ownsPlayback(this) ||
        snapshot.phase == PlaybackPhase.idle ||
        snapshot.phase == PlaybackPhase.failed ||
        snapshot.phase == PlaybackPhase.disposed) {
      return;
    }
    _autoFullScreenPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _autoFullScreenPending = false;
      // Anything may have moved between the request and the frame: the hold can
      // be left, the page can lose activity, the user can open fullscreen.
      if (!mounted ||
          !_active ||
          !_surfaceReady ||
          !_appResumed ||
          _fullScreen ||
          _miniPlayer ||
          _exitingFullScreen ||
          !_laptopSplit ||
          _autoFullScreenSuppressed ||
          _openMenus > 0) {
        return;
      }
      await _enterFullScreen();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _syncDeviceOrientation() {
    final watch =
        mounted &&
        !_exitingFullScreen &&
        _active &&
        _appResumed &&
        _isPhoneDisplay &&
        (_fullScreen || widget.window.allowsAutomaticRotation) &&
        widget.window.supportsPhoneRotationActions &&
        (_fullScreen
            ? _fullScreenRequest != null
            : _session.ownsPlayback(this) &&
                  _session.snapshots.value.desiredPlaying &&
                  _videoOrientation == FullScreenOrientation.landscape);
    if (!watch) {
      _stopDeviceOrientation();
      return;
    }
    if (_deviceOrientationSubscription != null) return;
    if (_fullScreen) {
      // A browse direction lock says nothing about the physical posture. A
      // fresh fullscreen subscription must establish its own first baseline.
      _deviceOrientationBaselinePending = true;
      _physicalLandscapeSeen = false;
    }
    final owner = Object();
    _deviceOrientationOwner = owner;
    _deviceOrientationSubscription = widget.window.deviceOrientations.listen((
      orientation,
    ) {
      if (!mounted ||
          !_active ||
          !_appResumed ||
          !_isPhoneDisplay ||
          !identical(owner, _deviceOrientationOwner)) {
        return;
      }
      if (orientation == null) {
        _deviceRotationBlocked = true;
        _deviceOrientation = null;
        _deviceOrientationBaselinePending = true;
        _physicalLandscapeSeen = false;
        _landscapeRotationPending = false;
        _portraitExitRequest = null;
        return;
      }
      _deviceRotationBlocked = false;
      if (_deviceOrientationBaselinePending) {
        _deviceOrientationBaselinePending = false;
        _deviceOrientation = orientation;
        _physicalLandscapeSeen = orientation == FullScreenOrientation.landscape;
        return;
      }
      if (_deviceOrientation == orientation) return;
      _deviceOrientation = orientation;
      if (orientation == FullScreenOrientation.landscape) {
        _physicalLandscapeSeen = true;
        _portraitExitRequest = null;
        if (!_fullScreen) {
          _landscapeRotationPending = true;
          _scheduleAutoFullScreen();
        }
      } else {
        _landscapeRotationPending = false;
        if (_physicalLandscapeSeen &&
            _videoOrientation == FullScreenOrientation.landscape) {
          _schedulePortraitExit(_fullScreenRequest);
        }
      }
    });
  }

  void _stopDeviceOrientation() {
    _deviceOrientationOwner = null;
    unawaited(_deviceOrientationSubscription?.cancel());
    _deviceOrientationSubscription = null;
  }

  Future<void> _openCasting(BuildContext origin) async {
    if (!mounted || !_active || _devicePickerOpen) return;
    final request = castRequestFor(_session);
    if (request == null) return;
    _shortcuts.cancel();
    var controller = _casting;
    if (controller == null || !controller.isCasting || controller.invalidated) {
      controller?.removeListener(_syncCasting);
      controller?.dispose();
      final generation = _session.sourceGeneration;
      final epoch = _session.sessionEpoch();
      controller = CastingController(
        request: request,
        initialRequest: () => castRequestFor(_session),
        title: _session.title,
        mediaRepository: ref.read(castMediaRepositoryProvider),
        deviceRepository: ref.read(castDeviceRepositoryFactoryProvider)(),
        source: _session,
        isCurrent: () =>
            mounted &&
            _session.ownsPlayback(this) &&
            _session.sourceGeneration == generation &&
            _session.sessionEpoch() == epoch,
        pauseLocal: _session.pause,
        trackLifetime: ref.read(castLifetimeTrackerProvider),
        onCompleted: _onCastingCompleted,
      );
      _casting = controller;
      controller.addListener(_syncCasting);
    }
    _devicePickerOpen = true;
    try {
      unawaited(controller.search());
      await showCastingDialog(origin, controller);
    } finally {
      if (mounted && identical(_casting, controller)) controller.closePicker();
      _devicePickerOpen = false;
    }
  }

  void _syncCasting() {
    final controller = _casting;
    final active =
        controller != null && controller.isCasting && !controller.invalidated
        ? controller
        : null;
    if (_remote.value == active) return;
    final lostControl =
        active == null &&
        controller != null &&
        !controller.invalidated &&
        !_devicePickerOpen;
    final message = lostControl ? controller.message : null;
    if (_active && message != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active && _remote.value == null) {
          showAppNotice(context, message);
        }
      });
    }
    _remote.value = active;
    _session.setRemotePlayback(this, active != null);
    _syncFeaturedSurface();
  }

  Future<void> _onCastingCompleted(CastMediaRequest current) async {
    final controller = _remote.value;
    if (controller == null || current.isLive) return;
    final episodes = _pageCommands.value?.castingEpisodes;
    if (!_isFeatured &&
        (episodes?.isInteractive?.call(current) == true ||
            (_session.detail?.isInteractive == true &&
                _session.detail?.summary.id.value == current.bvid))) {
      return;
    }
    final generation = controller.generation;
    final settings = widget.settings;
    final mode = _session.playbackMode;
    final modeRevision = _session.playbackModeRevision;
    bool mayCommit() =>
        mounted &&
        identical(_remote.value, controller) &&
        _session.canAutoAdvance &&
        _session.playbackModeRevision == modeRevision &&
        (_isFeatured || widget.settings.playbackMode == mode) &&
        controller.transport == CastingTransport.ended &&
        settings.continuousPlayback == widget.settings.continuousPlayback &&
        settings.continuousRelatedPlayback ==
            widget.settings.continuousRelatedPlayback;
    bool valid() =>
        mayCommit() && controller.generation == generation && !controller.busy;
    if (!valid() || mode == PlaybackMode.pause) return;
    final target =
        mode == PlaybackMode.singleLoop ||
            (mode == PlaybackMode.listLoop && episodes == null)
        ? (request: current, title: controller.title)
        : await episodes?.next(
            current,
            mode: mode,
            continuousPlayback: settings.continuousPlayback,
            continuousRelatedPlayback: settings.continuousRelatedPlayback,
            isCurrent: valid,
          );
    if (target == null || !valid()) return;
    await controller.replaceMedia(
      target.request.copyWith(position: Duration.zero),
      target.title,
      expectedGeneration: generation,
      mayCommit: mayCommit,
    );
  }

  Future<CommandOutcome> _playerShortcut(
    ShortcutAction action,
    InputStroke stroke,
  ) async {
    final remote = _remote.value;
    if (remote == null) return _shortcuts.execute(action, stroke);
    if (!_active || stroke.phase != InputPhase.down) return CommandOutcome.noOp;
    switch (action) {
      case ShortcutAction.fullscreen:
        await (_fullScreen ? _exitFullScreen() : _enterFullScreen());
      case ShortcutAction.exitFullscreen when _fullScreen:
        await _exitFullScreen();
      case ShortcutAction.playPause when !remote.busy:
        await remote.control(
          remote.showsPauseControl ? CastCommand.pause : CastCommand.play,
        );
      case ShortcutAction.seekBack ||
              ShortcutAction.seekForward ||
              ShortcutAction.seekLarge
          when !remote.busy && remote.canSeek:
        final position = remote.position;
        if (position == null) return CommandOutcome.noOp;
        final seconds = widget.settings.shortcuts.seekSeconds;
        final step = switch (action) {
          ShortcutAction.seekBack => -seconds,
          ShortcutAction.seekForward => seconds,
          _ => 90,
        };
        await remote.seek(
          Duration(seconds: math.max(0, position.inSeconds + step)),
        );
      default:
        return CommandOutcome.noOp;
    }
    return CommandOutcome.completed;
  }

  Widget _castOrLocal({required bool fullScreen, required Widget child}) =>
      ValueListenableBuilder<CastingController?>(
        valueListenable: _remote,
        child: child,
        builder: (context, controller, local) => controller == null || !_active
            ? local!
            : CastingPlayerView(
                controller: controller,
                pageCommands: _pageCommands,
                fullScreen: fullScreen,
                onDevices: () => unawaited(_openCasting(context)),
                onFullScreen: fullScreen ? _exitFullScreen : _enterFullScreen,
              ),
      );

  void _syncPicture() {
    if (_pictureGeneration != _session.sourceGeneration || _session.audioOnly) {
      _pictureGeneration = _session.sourceGeneration;
      _picture.reset();
    }
  }

  void _updateFullScreenOrientation() {
    _syncDeviceOrientation();
    if (widget.window.hasDesktopWindow) return;
    _scheduleAutoFullScreen();
    final request = _fullScreenRequest;
    if (request == null || !_fullScreen || !_active) {
      return;
    }
    final orientation = _preferredFullScreenOrientation;
    if (orientation == _fullScreenOrientation) return;
    _fullScreenOrientation = orientation;
    // The same owner/command queue also orders delayed dimensions against exit.
    if (_fullScreenPresented) {
      unawaited(_setWindowFullScreen(request, true));
    }
  }

  Future<void> _enterFullScreen() async {
    if (_fullScreen || _miniPlayer || !_active) return;
    // Any entry is an explicit wish for the screen, including the automatic one
    // that follows the device being stood up.
    _autoFullScreenSuppressed = false;
    _shortcuts.cancel();
    final request = Object();
    final providerContainer = ProviderScope.containerOf(context);
    _fullScreenOrientation = widget.window.hasDesktopWindow
        ? null
        : _preferredFullScreenOrientation;
    _fullScreenRequest = request;
    _landscapeRotationPending = false;
    // While portrait browsing is locked, only physical posture can confirm a
    // landscape hold; the interface may be rotating because of the button.
    _physicalLandscapeSeen =
        _deviceOrientation == FullScreenOrientation.landscape ||
        (!widget.window.keepsBrowsePortrait && _isViewLandscape);
    setState(() => _fullScreen = true);
    _syncFeaturedSurface();
    _syncDeviceOrientation();
    try {
      // Unmount the inline surface before the route surface is created.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_active || !identical(_fullScreenRequest, request)) {
        return;
      }
      if (widget.window.hasDesktopWindow) {
        await _setWindowFullScreen(request, true);
        if (!mounted || !_active || !identical(_fullScreenRequest, request)) {
          return;
        }
      }
      // The detached view remains below the browser's Navigator in the widget
      // tree. Use this window's Navigator so its route fills the playback view.
      final navigator = Navigator.of(context);
      final route = _PlayerFullScreenRoute<void>(
        onPopRequested: widget.window.hasDesktopWindow
            ? null
            : () => unawaited(_exitFullScreen()),
        requestFocus: false,
        barrierDismissible: false,
        barrierLabel: '全屏播放器',
        transitionDuration: Duration.zero,
        pageBuilder: (dialogContext, _, _) => MediaQuery(
          // A fullscreen picture owns the whole window and consumes the insets
          // itself, so the subtree must not see them as layout pressure.
          data: MediaQuery.of(dialogContext).removeViewInsets(
            removeLeft: true,
            removeTop: true,
            removeRight: true,
            removeBottom: true,
          ),
          child: UncontrolledProviderScope(
            container: providerContainer,
            child: ValueListenableBuilder<bool>(
              valueListenable: _fullScreenExitCover,
              // The OS can show bars before Flutter receives their new insets.
              // Cover bright video frames too, while retaining the same surface.
              builder: (_, covered, child) => Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  if (covered)
                    const Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(color: Colors.black),
                      ),
                    ),
                ],
              ),
              child: ListenableBuilder(
                listenable: _session,
                builder: (_, child) => MobilePlaybackStatusBar(
                  enabled: true,
                  fullScreenVideo:
                      !_session.audioOnly && !_session.isCastingRemotely,
                  builder: (_) => child!,
                ),
                child: _fullScreenPage(
                  dialogContext,
                  request,
                  AndroidSystemUi(
                    backgroundColor: Colors.black,
                    brightness: Brightness.dark,
                    // Not Dialog.fullscreen: it converts the window's view
                    // insets into padding, and a half-folded panel is reported
                    // as one, which squeezes the player into the top half and
                    // hands the deck the route barrier instead of a surface.
                    // The route already supplies the barrier and the modal
                    // semantics; this surface only has to be the window.
                    child: Material(
                      key: const ValueKey('player-fullscreen-surface'),
                      color: Colors.black,
                      child: _castOrLocal(
                        fullScreen: true,
                        child: _PlayerView(
                          onCast: _openCasting,
                          session: _session,
                          settings: _settings,
                          controlsVisible: _controlsVisible,
                          picture: _picture,
                          shortcuts: _shortcuts,
                          onToggleComments: () => widget.onToggleComments(),
                          danmakuComposerBuilder:
                              widget.danmakuComposerBuilder == null
                              ? null
                              : (context) => _buildDanmakuComposer(context),
                          danmakuOverlayBuilder:
                              widget.danmakuOverlayBuilder == null
                              ? null
                              : (context) =>
                                    widget.danmakuOverlayBuilder?.call(
                                      context,
                                    ) ??
                                    const SizedBox.shrink(),
                          pageCommands: _pageCommands,
                          navigation: _navigation,
                          onNavigate: _navigateFromPlayer,
                          fullScreen: true,
                          onSplitDismissed: _releaseLaptopPin,
                          onMenusChanged: (open) => _openMenus = open,
                          onFullScreen: () {
                            if (identical(
                              _fullScreenRoute,
                              ModalRoute.of(dialogContext),
                            )) {
                              unawaited(_exitFullScreen());
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      InputScope.of<Object>(context)?.routes.presentation(route);
      _fullScreenRoute = route;
      _fullScreenNavigator = navigator;
      final closed = navigator.push(route);
      try {
        if (!widget.window.hasDesktopWindow) {
          // Paint the black route before the OS rotates or hides the bars.
          // Otherwise the light browsing page is exposed during the transition.
          await WidgetsBinding.instance.endOfFrame;
          if (mounted &&
              _active &&
              identical(_fullScreenRequest, request) &&
              route.isActive) {
            _fullScreenPresented = true;
            await _setWindowFullScreen(request, true);
          }
        }
        await closed;
      } finally {
        if (navigator.mounted && route.isActive) navigator.removeRoute(route);
      }
    } finally {
      _fullScreenPresented = false;
      _stopDeviceOrientation();
      if (identical(_fullScreenRequest, request)) _fullScreenRequest = null;
      _fullScreenRoute = null;
      _fullScreenNavigator = null;
      await WidgetsBinding.instance.endOfFrame;
      await _setWindowFullScreen(request, false);
      _fullScreenOrientation = null;
      if (mounted) {
        _fullScreenExitCover.value = false;
        setState(() => _fullScreen = false);
        _syncFeaturedSurface();
        _syncDeviceOrientation();
      }
    }
  }

  void _requestMiniPlayer() => unawaited(_enterMiniPlayer());

  Future<CommandOutcome> _toggleMiniPlayer(InputStroke stroke) async {
    if (stroke.phase != InputPhase.down || _fullScreen) {
      return CommandOutcome.noOp;
    }
    if (_miniPlayer) {
      await _exitMiniPlayer();
    } else {
      await _enterMiniPlayer();
    }
    return CommandOutcome.completed;
  }

  void _pipChanged() {
    if (!_systemPip || PictureInPictureService.instance.active.value) return;
    _pipExitTimer?.cancel();
    // The mode callback can precede onResume when the user expands PiP.
    _pipExitTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted || !_systemPip) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.paused ||
          lifecycle == AppLifecycleState.hidden) {
        unawaited(_session.pause());
      }
      unawaited(_exitMiniPlayer());
    });
  }

  Future<void> _enterMiniPlayer() async {
    if (!_active || _miniPlayer || _fullScreen || _session.media == null) {
      return;
    }
    if (_miniRequest != null || _remote.value != null) return;
    if (_session.audioOnly) {
      showAppNotice(context, '请先退出听视频，再打开小窗');
      return;
    }
    final request = Object();
    _miniRequest = request;
    _shortcuts.cancel();
    _stopDeviceOrientation();
    try {
      final systemPip =
          !widget.window.hasDesktopWindow &&
          await PictureInPictureService.instance.isSupported();
      if (!mounted || !_active || !identical(_miniRequest, request)) return;
      _systemPip = systemPip;
      setState(() => _miniPlayer = true);
      _syncFeaturedSurface();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_active || !identical(_miniRequest, request)) return;
      // A non-opaque overlay keeps the playback page subscribed to the next
      // item's details while the mini player covers the window.
      final overlay = OverlayEntry(
        maintainState: true,
        builder: (context) {
          final player = ListenableBuilder(
            listenable: _session,
            builder: (context, _) => MiniPlayer(
              session: _session,
              window: widget.window,
              systemPip: _systemPip,
              onRestore: () => unawaited(_exitMiniPlayer()),
              onClose: () {
                if (widget.window.onMiniPlayerClose case final close?) {
                  close();
                } else {
                  unawaited(_session.pause());
                  unawaited(_exitMiniPlayer());
                }
              },
            ),
          );
          return widget.window.hasDesktopWindow || _systemPip
              ? Positioned.fill(child: BlockSemantics(child: player))
              : Positioned.fill(
                  child: FloatingMiniPlayer(
                    aspectRatio: _miniAspectRatio,
                    child: player,
                  ),
                );
        },
      );
      _miniOverlay = overlay;
      Overlay.of(context).insert(overlay);
      // Publish the clean video before Android captures its source rectangle.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_active || !identical(_miniRequest, request)) return;
      if (widget.window.hasDesktopWindow) {
        await widget.window.setMiniPlayer(true);
      } else if (_systemPip) {
        if (!await PictureInPictureService.instance.enter(_miniAspectRatio)) {
          throw StateError('系统未允许进入画中画，请检查应用的小窗权限');
        }
      }
    } catch (error) {
      if (!identical(_miniRequest, request)) return;
      await _exitMiniPlayer();
      if (mounted) showAppNotice(context, '无法打开小窗：$error');
    }
  }

  double get _miniAspectRatio {
    final snapshot = _session.snapshots.value;
    final dimensions = snapshot.videoDimensions;
    return dimensions == null ? 16 / 9 : dimensions.width / dimensions.height;
  }

  Future<void> _exitMiniPlayer() async {
    final request = _miniRequest;
    if (request == null) return;
    _miniRequest = null;
    _pipExitTimer?.cancel();
    final overlay = _miniOverlay;
    _miniOverlay = null;
    try {
      if (widget.window.hasDesktopWindow) {
        await widget.window.setMiniPlayer(false);
      }
    } catch (error) {
      if (mounted) showAppNotice(context, '还原窗口失败：$error');
    } finally {
      overlay?.remove();
      overlay?.dispose();
      if (_miniRequest == null) _systemPip = false;
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _miniRequest == null) {
        setState(() => _miniPlayer = false);
        _syncFeaturedSurface();
        _syncDeviceOrientation();
      }
    }
  }

  void _dismissMiniPlayer() {
    final restore = _miniPlayer || _miniRequest != null;
    _pipExitTimer?.cancel();
    _miniRequest = null;
    _miniOverlay?.remove();
    _miniOverlay?.dispose();
    _miniOverlay = null;
    _miniPlayer = false;
    _systemPip = false;
    if (restore) _syncFeaturedSurface();
    if (restore && widget.window.hasDesktopWindow) {
      final window = widget.window;
      // Navigation callbacks run before the owner decides whether to close the
      // detached view. Let that frame mark it closing before queuing a restore.
      unawaited(
        WidgetsBinding.instance.endOfFrame
            .then((_) => window.setMiniPlayer(false))
            .catchError((Object error, StackTrace stack) {
              FlutterError.reportError(
                FlutterErrorDetails(
                  exception: error,
                  stack: stack,
                  library: 'BiliSail mini player cleanup',
                ),
              );
            }),
      );
    }
  }

  void _syncFeaturedSurface() {
    final inline = _featuredInline;
    if (inline == null) return;
    // Visibility can change while Flutter updates the workspace tree. Apply
    // the new owner before the next painted frame, outside the build stack.
    scheduleMicrotask(() {
      if (mounted && identical(inline, _featuredInline)) {
        inline.setSuspended(
          _fullScreen || _miniPlayer || _remote.value != null,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => MiniPlayerActions(
    window: widget.window,
    onEnter: _requestMiniPlayer,
    child: CommandTargetScope<Object>(
      scope: CommandScope.playback,
      active: _active,
      onCancel: _shortcuts.cancel,
      revision: () => _session.sourceGeneration,
      onNavigate: () {
        _dismissMiniPlayer();
        _dismissFullScreen();
      },
      commands: {
        for (final action in _shortcuts.capabilities)
          action: (stroke) => _playerShortcut(action, stroke),
        ShortcutAction.toggleMiniPlayer: _toggleMiniPlayer,
        ShortcutAction.returnToBrowser: (stroke) {
          final navigation = _navigation.value;
          if (stroke.phase != InputPhase.down || navigation == null) {
            return CommandOutcome.noOp;
          }
          _navigateFromPlayer(navigation.onHome);
          return CommandOutcome.completed;
        },
        for (final action in [
          ShortcutAction.previousPlayback,
          ShortcutAction.nextPlayback,
        ])
          action: (stroke) {
            if (stroke.phase != InputPhase.down ||
                _navigation.value?.onHistory?.call(
                      backwards: action == ShortcutAction.previousPlayback,
                    ) !=
                    true) {
              return CommandOutcome.noOp;
            }
            _dismissMiniPlayer();
            _dismissFullScreen();
            return CommandOutcome.completed;
          },
      },
      child: _fullScreen || _miniPlayer
          ? const ColoredBox(color: Colors.black)
          : _castOrLocal(
              fullScreen: false,
              child: _PlayerView(
                onCast: _openCasting,
                session: _session,
                settings: _settings,
                controlsVisible: _controlsVisible,
                picture: _picture,
                shortcuts: _shortcuts,
                onToggleComments: widget.onToggleComments,
                danmakuComposerBuilder: widget.danmakuComposerBuilder == null
                    ? null
                    : _buildDanmakuComposer,
                danmakuOverlayBuilder: widget.danmakuOverlayBuilder,
                onFullScreen: _enterFullScreen,
                onMenusChanged: (open) => _openMenus = open,
                pageCommands: _pageCommands,
                navigation: _navigation,
                onNavigate: _navigateFromPlayer,
                fullScreen: false,
                active: _active && _surfaceReady,
              ),
            ),
    ),
  );

  Widget _buildDanmakuComposer(BuildContext context) {
    final generation = _session.sourceGeneration;
    final epoch = _session.sessionEpoch();
    return DanmakuComposerDraft(
      controller: _danmakuDraft,
      autofocus:
          context
              .findAncestorWidgetOfExactType<PlayerDanmakuDialog>()
              ?.autofocus ??
          false,
      clearSent: (text) {
        if (mounted &&
            _session.sourceGeneration == generation &&
            _session.sessionEpoch() == epoch &&
            _danmakuDraft.text.trim() == text) {
          _danmakuDraft.clear();
        }
      },
      child: Builder(
        builder: (context) =>
            widget.danmakuComposerBuilder?.call(context) ??
            const SizedBox.shrink(),
      ),
    );
  }

  void _navigateFromPlayer(VoidCallback action) {
    _shortcuts.cancel();
    _dismissMiniPlayer();
    _dismissFullScreen();
    action();
  }
}

class _PlayerView extends StatefulWidget {
  const _PlayerView({
    required this.session,
    required this.onCast,
    required this.settings,
    required this.controlsVisible,
    required this.picture,
    required this.shortcuts,
    required this.onToggleComments,
    required this.onFullScreen,
    required this.fullScreen,
    required this.pageCommands,
    required this.navigation,
    required this.onNavigate,
    this.active = true,
    this.onSplitDismissed,
    this.onMenusChanged,
    this.danmakuComposerBuilder,
    this.danmakuOverlayBuilder,
  });
  final PlaybackSession session;
  final Future<void> Function(BuildContext) onCast;
  final ValueListenable<AppSettings> settings;
  final ValueNotifier<bool> controlsVisible;
  final PlayerPictureController picture;
  final PlaybackShortcutController shortcuts;
  final VoidCallback onToggleComments;
  final VoidCallback onFullScreen;
  final bool fullScreen;
  final ValueListenable<PlaybackPageCommands?> pageCommands;
  final ValueListenable<PlaybackNavigation?> navigation;
  final ValueChanged<VoidCallback> onNavigate;
  final bool active;

  /// The deck asked to leave the split. The page owns the consequence, because
  /// the window orientation it pinned has to be released with the layout.
  final VoidCallback? onSplitDismissed;

  /// Number of menus and dialogs currently open, so the page knows not to push
  /// fullscreen on top of one of them when the device is folded.
  final ValueChanged<int>? onMenusChanged;
  final WidgetBuilder? danmakuComposerBuilder;
  final WidgetBuilder? danmakuOverlayBuilder;
  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView> with WidgetsBindingObserver {
  _ControlsLayout? _cachedControlsLayout;
  final _swipeSeekPreview = ValueNotifier<Duration?>(null);
  final FocusNode _focusNode = FocusNode(debugLabel: 'video player');
  final _featuredControlsOpacity = ValueNotifier(0.0);
  final GlobalKey _playerBoundsKey = GlobalKey();
  bool _composeExpanded = false;
  final GlobalKey _composerKey = GlobalKey();
  Timer? _controlsHideTimer;
  Timer? _cursorHideTimer;
  final _cursorHidden = ValueNotifier(false);
  final Set<int> _pressedPointers = {};
  final Set<Object> _hoveredControlRegions = {};
  bool _mouseInside = false;
  ValueListenable<PointerEvent?>? _featuredMouseEvents;
  PointerDeviceKind? _doubleTapKind;
  bool _multiplePictureTouches = false;
  late AppLifecycleState? _appLifecycleState;
  bool _controlEditorFocused = false;
  int _openControlsMenus = 0;
  ModalRoute<void>? _composerDialogRoute;
  bool _composerDialogOpen = false;
  ModalRoute<void>? _toolsDialogRoute;
  bool _toolsDialogOpen = false;
  late int _sourceGeneration;
  late bool _hasError;
  late PlayerControlsMode _controlsMode;
  // Refreshed by every build from the fold state; read by _buildPlayer to drop
  // the overlay chrome while the split layout owns the controls.
  bool _folded = false;
  // The user asked the deck to go away. Cleared by build as soon as the device
  // leaves the laptop hold, so folding it again offers the split instead of
  // silently keeping the old refusal.
  bool _laptopSplitDismissed = false;
  // Moving the picture between the single surface and the split panel must not
  // rebuild the video surface: a new element would drop the media texture and
  // restart the stage the user is watching.
  final _pictureSlotKey = GlobalKey(debugLabel: 'folded picture');

  bool get _dynamicControls => _controlsMode == PlayerControlsMode.dynamic;
  bool get _appActive =>
      _appLifecycleState == null ||
      _appLifecycleState == AppLifecycleState.resumed;
  // An inactive desktop window is still visible and receives mouse hover.
  bool get _appVisible =>
      _appActive || _appLifecycleState == AppLifecycleState.inactive;
  bool get _canAutoHideControls => _dynamicControls ? _appVisible : _appActive;

  @override
  void initState() {
    super.initState();
    _appLifecycleState = WidgetsBinding.instance.lifecycleState;
    _controlsMode = widget.settings.value.playerControlsMode;
    _sourceGeneration = widget.session.sourceGeneration;
    _hasError = widget.session.error != null;
    widget.settings.addListener(_onSettingsChanged);
    widget.session.addListener(_onSessionChanged);
    widget.controlsVisible.addListener(_syncHighEnergyVisibility);
    FocusManager.instance.addListener(_onControlsFocusChanged);
    WidgetsBinding.instance.addObserver(this);
    _scheduleControlsHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncHighEnergyVisibility();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final events = widget.fullScreen
        ? null
        : FeaturedPlayerMouseRegion.eventsOf(context);
    if (identical(events, _featuredMouseEvents)) return;
    _featuredMouseEvents?.removeListener(_onFeaturedMouseEvent);
    _featuredMouseEvents = events;
    events?.addListener(_onFeaturedMouseEvent);
  }

  void _onFeaturedMouseEvent() {
    if (!widget.active) return;
    switch (_featuredMouseEvents?.value) {
      case final PointerEnterEvent event:
        _onMouseEnter(event);
      case final PointerExitEvent event:
        _onMouseExit(event);
      case PointerHoverEvent():
        _onMouseActivity();
    }
  }

  void _syncHighEnergyVisibility() =>
      widget.session.setHighEnergySurfaceVisible(
        this,
        mounted && widget.active && _appVisible && widget.controlsVisible.value,
      );

  void _onSessionChanged() {
    _syncHighEnergyVisibility();
    final generation = widget.session.sourceGeneration;
    final hasError = widget.session.error != null;
    if (_sourceGeneration == generation && _hasError == hasError) return;
    _sourceGeneration = generation;
    _hasError = hasError;
    _dismissComposerDialog();
    _dismissToolsDialog();
    if (!_dynamicControls) _scheduleControlsHide();
  }

  void _onControlsFocusChanged() {
    final context = FocusManager.instance.primaryFocus?.context;
    final editing =
        context?.findAncestorWidgetOfExactType<EditableText>() != null &&
        context?.findAncestorStateOfType<_PlayerViewState>() == this;
    if (_controlEditorFocused == editing) return;
    _controlEditorFocused = editing;
    _scheduleControlsHide();
  }

  void _onControlsMenuChanged(bool open) {
    if (!mounted) return;
    if (open) {
      _openControlsMenus++;
    } else if (_openControlsMenus > 0) {
      _openControlsMenus--;
    }
    // The page needs this too: folding while a dialog is up must not put the
    // fullscreen player above it.
    widget.onMenusChanged?.call(_openControlsMenus);
    if (open) widget.controlsVisible.value = true;
    _scheduleControlsHide();
  }

  void _onSettingsChanged() {
    if (!widget.settings.value.playerShrinkVideo &&
        widget.picture.value.scale < 1) {
      widget.picture.reset();
    }
    _syncControlsMode();
    if (mounted) setState(() {});
  }

  void _syncControlsMode() {
    final mode = widget.settings.value.playerControlsMode;
    if (_controlsMode == mode) return;
    _controlsMode = mode;
    _pressedPointers.clear();
    if (_dynamicControls && _mouseInside) {
      _showDynamicControls();
    } else {
      _scheduleControlsHide();
    }
  }

  @override
  void didUpdateWidget(covariant _PlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      if (!widget.active) {
        _dismissComposerDialog();
        _dismissToolsDialog();
      }
      _swipeSeekPreview.value = null;
      _syncHighEnergyVisibility();
      _mouseInside = false;
      _pressedPointers.clear();
      _hoveredControlRegions.clear();
      _scheduleControlsHide();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appLifecycleState = state;
    if (mounted) setState(() {});
    _syncHighEnergyVisibility();
    _pressedPointers.clear();
    _scheduleControlsHide();
  }

  @override
  void dispose() {
    _dismissComposerDialog();
    _dismissToolsDialog();
    _featuredMouseEvents?.removeListener(_onFeaturedMouseEvent);
    _controlsHideTimer?.cancel();
    _cursorHideTimer?.cancel();
    _cursorHidden.dispose();
    _pressedPointers.clear();
    WidgetsBinding.instance.removeObserver(this);
    widget.settings.removeListener(_onSettingsChanged);
    widget.session.removeListener(_onSessionChanged);
    widget.controlsVisible.removeListener(_syncHighEnergyVisibility);
    widget.session.setHighEnergySurfaceVisible(this, false);
    FocusManager.instance.removeListener(_onControlsFocusChanged);
    widget.shortcuts.endTouchHold();
    _swipeSeekPreview.dispose();
    _featuredControlsOpacity.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _scheduleControlsHide() {
    _scheduleCursorHide();
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    if (!mounted ||
        !widget.active ||
        !_canAutoHideControls ||
        !widget.controlsVisible.value ||
        _pressedPointers.isNotEmpty ||
        _hoveredControlRegions.isNotEmpty ||
        // An open control menu keeps its trigger reachable, so the chrome has to
        // stay visible until the overlay closes.
        _openControlsMenus > 0 ||
        _controlEditorFocused ||
        (!_dynamicControls && _hasError)) {
      return;
    }
    _controlsHideTimer = Timer(
      Duration(milliseconds: _dynamicControls ? 2500 : 5000),
      () {
        _controlsHideTimer = null;
        if (mounted && widget.active && _canAutoHideControls) {
          widget.controlsVisible.value = false;
        }
      },
    );
  }

  void _scheduleCursorHide() {
    if (!mounted) return;
    _cursorHideTimer?.cancel();
    _cursorHideTimer = null;
    _cursorHidden.value = false;
    if (!mounted ||
        !widget.fullScreen ||
        !widget.active ||
        !_appActive ||
        _pressedPointers.isNotEmpty ||
        _hoveredControlRegions.isNotEmpty ||
        _openControlsMenus > 0 ||
        _controlEditorFocused) {
      return;
    }
    // Click mode can keep controls hidden while the pointer is moving. Track
    // cursor idleness separately so movement restores it without opening UI.
    _cursorHideTimer = Timer(const Duration(milliseconds: 2500), () {
      _cursorHideTimer = null;
      if (mounted) _cursorHidden.value = true;
    });
  }

  void _showDynamicControls() {
    if (!_dynamicControls || !widget.active || !_appVisible) return;
    widget.controlsVisible.value = true;
    _scheduleControlsHide();
  }

  void _onMouseActivity() {
    if (_dynamicControls) {
      _showDynamicControls();
    } else {
      _scheduleControlsHide();
    }
  }

  void _onMouseEnter(PointerEnterEvent event) {
    _mouseInside = true;
    _onMouseActivity();
  }

  void _onMouseExit(PointerExitEvent event) {
    _mouseInside = false;
    // IME candidate UI can take the pointer outside the player while the
    // composer is still editing. Hiding controls would revoke its focus.
    if (!_dynamicControls ||
        !widget.active ||
        _openControlsMenus > 0 ||
        _controlEditorFocused) {
      return;
    }
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    widget.controlsVisible.value = false;
  }

  void _onPointerDown(PointerDownEvent event) {
    _scheduleCursorHide();
    final touchHold =
        !widget.session.isLive && event.kind == PointerDeviceKind.touch;
    if (!touchHold) return;
    _onControlPointerDown(event);
  }

  void _onControlPointerDown(PointerDownEvent event) {
    _pressedPointers.add(event.pointer);
    _scheduleControlsHide();
  }

  void _onPointerEnd(PointerEvent event) {
    if (_pressedPointers.remove(event.pointer)) _scheduleControlsHide();
  }

  void _onSurfaceTap() {
    if (!widget.active || _multiplePictureTouches) return;
    _focusNode.requestFocus();
    // The split layout keeps its controls on the deck panel, so tapping the
    // picture only toggles playback instead of revealing hidden controls.
    if (_folded && !widget.session.isLive) {
      unawaited(widget.session.togglePlaying());
      return;
    }
    if (_dynamicControls) {
      if (!widget.session.isLive) {
        _showDynamicControls();
        unawaited(widget.session.togglePlaying());
      }
    } else {
      widget.controlsVisible.value = !widget.controlsVisible.value;
      _scheduleControlsHide();
    }
  }

  void _onSurfaceDoubleTap() {
    final kind = _doubleTapKind;
    _doubleTapKind = null;
    if (!widget.active ||
        !_appActive ||
        kind == null ||
        _multiplePictureTouches) {
      return;
    }
    final input = InputScope.of<Object>(context);
    if (input?.routes.modal == true || (input?.dispatcher.barriers ?? 0) != 0) {
      return;
    }
    _focusNode.requestFocus();
    if (kind == PointerDeviceKind.touch) {
      unawaited(widget.session.togglePlaying());
    } else {
      _toggleFullScreen();
    }
  }

  void _onSurfacePointerSignal(PointerSignalEvent event) {
    if (!widget.active ||
        !_appActive ||
        event is! PointerScrollEvent ||
        event.kind != PointerDeviceKind.mouse ||
        !event.scrollDelta.dy.isFinite ||
        event.scrollDelta.dy == 0) {
      return;
    }
    final input = InputScope.of<Object>(context);
    if (input?.routes.modal == true || (input?.dispatcher.barriers ?? 0) != 0) {
      return;
    }
    if (!widget.fullScreen &&
        context.getInheritedWidgetOfExactType<FeaturedPagingScope>() != null) {
      return;
    }
    // Claim only the picture's wheel event so enclosing pages do not scroll.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted || !widget.active || !_appActive) return;
      final dy = event.scrollDelta.dy;
      // macOS can split one wheel movement into many precise pixel deltas.
      // Flutter maps a non-precise scroll line to 40 logical pixels there.
      // Keep fractional volume so splitting the distance cannot amplify it.
      final steps = defaultTargetPlatform == TargetPlatform.macOS
          ? dy / 40
          : dy.sign;
      unawaited(widget.shortcuts.adjustVolume(-5 * steps));
    });
  }

  Future<void> _openSettings(int tab) async {
    widget.shortcuts.cancel();
    _onControlsMenuChanged(true);
    try {
      await showPlayerSettings(context, tab: tab, session: widget.session);
    } finally {
      widget.shortcuts.cancel();
      _onControlsMenuChanged(false);
    }
  }

  void _dismissComposerDialog() {
    final route = _composerDialogRoute;
    _composerDialogRoute = null;
    if (route == null) return;
    // Deactivation/disposal can run during a build. Remove only our route once
    // the current tree update has finished, without popping a newer modal.
    scheduleMicrotask(() {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  Future<void> _openComposerDialog(
    BuildContext context, {
    bool autofocus = false,
  }) async {
    final builder = widget.danmakuComposerBuilder;
    if (_composerDialogOpen || builder == null || !widget.active) return;
    _composerDialogOpen = true;
    final container = ProviderScope.containerOf(context);
    widget.shortcuts.cancel();
    _onControlsMenuChanged(true);
    final fold = FoldStateScope.read(context);
    Widget card(BuildContext dialogContext) => PlayerDanmakuDialog(
      autofocus: autofocus,
      // In the laptop hold the composer belongs to the panel resting on the
      // table, where the keyboard opens, not across the bend.
      lowerPanel: fold.isLaptop,
      bare: fold.isLaptop,
      composer: Builder(builder: builder),
    );
    try {
      if (fold.isLaptop) {
        // A DialogRoute would be confined to the upper sub-screen by its own
        // DisplayFeatureSubScreen and would paint a full-window scrim over the
        // picture. Anchor the card to the lower panel instead.
        await showUnconfinedDialog<void>(
          context: context,
          barrierLabel: '发送弹幕',
          builder: (dialogContext) {
            _composerDialogRoute = ModalRoute.of<void>(dialogContext);
            return _LowerPanelComposer(
              child: UncontrolledProviderScope(
                container: container,
                child: Builder(builder: card),
              ),
            );
          },
        );
      } else {
        await showAppDialog<void>(
          context: context,
          builder: (dialogContext) {
            _composerDialogRoute = ModalRoute.of<void>(dialogContext);
            return UncontrolledProviderScope(
              container: container,
              child: Builder(builder: card),
            );
          },
        );
      }
    } finally {
      _composerDialogRoute = null;
      _composerDialogOpen = false;
      widget.shortcuts.cancel();
      _onControlsMenuChanged(false);
    }
  }

  void _dismissToolsDialog() {
    final route = _toolsDialogRoute;
    _toolsDialogRoute = null;
    if (route == null) return;
    scheduleMicrotask(() {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  Future<void> _openMoreDialog() {
    final showInfo = PlaybackInfoScope.read(context)?.showInfo ?? true;
    return _openToolsDialog(
      (_, bounds) => PlayerMoreDialog(
        session: widget.session,
        showInfo: showInfo,
        playerBounds: bounds,
        onSettings: _openSettings,
      ),
    );
  }

  Future<void> _openEpisodePicker() => _openToolsDialog(
    (context, bounds) => PlayerBoundsBuilder(
      playerBounds: bounds,
      builder: (context, rect) {
        if (!widget.fullScreen && _cachedControlsLayout?.compact == true) {
          _dismissToolsDialog();
          return const SizedBox.shrink();
        }
        if (rect == null || rect.isEmpty) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned.fromRect(
              rect: rect,
              child: Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: math.min(320.0, rect.width * .80),
                  height: rect.height,
                  child: Material(
                    key: const ValueKey('player-episode-picker'),
                    color: Theme.of(context).colorScheme.surface
                        .withValues(alpha: .96),
                    child: ValueListenableBuilder(
                      valueListenable: widget.pageCommands,
                      builder: (context, commands, _) {
                        final picker = commands?.episodePicker;
                        if (picker == null) {
                          _dismissToolsDialog();
                          return const SizedBox.shrink();
                        }
                        void close() => Navigator.of(context).pop();
                        return Column(
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    child: Text('选集'),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '关闭选集',
                                  onPressed: close,
                                  icon: const Icon(Icons.close, size: 18),
                                ),
                              ],
                            ),
                            Expanded(child: picker(close)),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );

  Future<void> _openToolsDialog(
    Widget Function(BuildContext, ValueGetter<Rect?>) build,
  ) async {
    if (_toolsDialogOpen || !widget.active) return;
    _toolsDialogOpen = true;
    final container = ProviderScope.containerOf(context);
    widget.shortcuts.cancel();
    _onControlsMenuChanged(true);
    try {
      await showAppDialog<void>(
        context: context,
        barrierColor: Colors.transparent,
        useSafeArea: false,
        builder: (context) {
          _toolsDialogRoute = ModalRoute.of<void>(context);
          return UncontrolledProviderScope(
            container: container,
            child: Theme(
              data: _playerControlsTheme(context),
              child: Builder(
                builder: (themedContext) => build(themedContext, () {
                  final box = _playerBoundsKey.currentContext
                      ?.findRenderObject();
                  final overlay = Navigator.of(context).overlay?.context
                      .findRenderObject();
                  return box is RenderBox && box.hasSize && overlay != null
                      ? MatrixUtils.transformRect(
                          box.getTransformTo(overlay),
                          Offset.zero & box.size,
                        )
                      : null;
                }),
              ),
            ),
          );
        },
      );
    } finally {
      _toolsDialogRoute = null;
      _toolsDialogOpen = false;
      if (mounted) {
        widget.shortcuts.cancel();
        _onControlsMenuChanged(false);
      }
    }
  }

  void _onControlHoverChanged(Object region, bool hovered) {
    if (hovered) {
      _hoveredControlRegions.add(region);
    } else {
      _hoveredControlRegions.remove(region);
    }
    _scheduleControlsHide();
  }

  Widget _controlsVisibility({
    required bool visible,
    required Widget child,
    bool retainDynamicPress = false,
    ValueNotifier<double>? featuredOpacity,
  }) => _FadingPlayerControls(
    visible: visible,
    featuredOpacity: featuredOpacity,
    child: _ControlHoverRegion(
      onHoverChanged: _onControlHoverChanged,
      child: Listener(
        onPointerDown: !_dynamicControls || retainDynamicPress
            ? _onControlPointerDown
            : null,
        child: child,
      ),
    ),
  );

  void _toggleFullScreen() {
    if (widget.fullScreen) {
      _focusNode.unfocus(disposition: UnfocusDisposition.scope);
      FocusScope.of(context).unfocus(disposition: UnfocusDisposition.scope);
    }
    widget.onFullScreen();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      final inline =
          !widget.fullScreen &&
          FeaturedPagingScope.maybeOf(context)?.inlinePicture != null;
      return inline
          ? const SizedBox.expand()
          : const ColoredBox(color: Colors.black);
    }
    // Read once per build; the inherited notifier rebuilds this state only when
    // the panel actually folds, unfolds or rotates.
    final fold = FoldStateScope.of(context);
    final crease = fold.creaseBounds;
    if (!fold.isLaptop) _laptopSplitDismissed = false;
    // Only the laptop hold splits, and only while fullscreen: the inline 16:9
    // player is a box inside a scrolling page whose origin is not the view
    // origin, so crease coordinates would not line up with it.
    _folded =
        widget.fullScreen &&
        fold.isLaptop &&
        !_laptopSplitDismissed &&
        crease != null;
    final view = ListenableBuilder(
      listenable: Listenable.merge([
        widget.controlsVisible,
        _cursorHidden,
        widget.session,
      ]),
      builder: (context, child) => MouseRegion(
        cursor:
            widget.fullScreen &&
                _appActive &&
                !widget.session.audioOnly &&
                !widget.controlsVisible.value &&
                _cursorHidden.value
            ? SystemMouseCursors.none
            : MouseCursor.defer,
        onEnter: _featuredMouseEvents == null ? _onMouseEnter : null,
        onHover: _featuredMouseEvents == null
            ? (_) => _onMouseActivity()
            : null,
        onExit: _featuredMouseEvents == null ? _onMouseExit : null,
        child: child,
      ),
      child: Listener(
        onPointerSignal: _onSurfacePointerSignal,
        onPointerDown: _onPointerDown,
        onPointerMove: (event) {
          if (event.kind == PointerDeviceKind.mouse && _mouseInside) {
            _onMouseActivity();
          }
        },
        onPointerUp: _onPointerEnd,
        onPointerCancel: _onPointerEnd,
        child: _buildPlayer(context),
      ),
    );
    final inlineView =
        widget.fullScreen ||
            context.getInheritedWidgetOfExactType<CollapsedPlaybackHeader>() ==
                null
        ? view
        : CollapsedPlaybackOverlay(
            onPlay: () => unawaited(widget.session.play()),
            onMore: _openMoreDialog,
            onNavigate: widget.onNavigate,
            child: view,
          );
    // The key stays attached in both postures so folding only moves the
    // existing element into the picture zone instead of inflating a new one.
    final picture = KeyedSubtree(key: _pictureSlotKey, child: inlineView);
    final content = _folded && crease != null
        ? _laptopLayout(picture, crease)
        : picture;
    if (widget.danmakuComposerBuilder == null) return content;
    return CommandTargetScope<Object>(
      scope: CommandScope.playback,
      commands: {
        ShortcutAction.composeDanmaku: (stroke) async {
          if (stroke.phase != InputPhase.down) return CommandOutcome.noOp;
          await _openComposerDialog(context, autofocus: true);
          return CommandOutcome.completed;
        },
      },
      child: content,
    );
  }

  /// Builds the laptop layout: the untouched player fills the panel facing the
  /// user and the deck owns the panel resting on the table.
  Widget _laptopLayout(Widget video, Rect crease) {
    final dimensions = widget.session.snapshots.value.videoDimensions;
    final aspect = dimensions == null || dimensions.height <= 0
        ? 16 / 9
        : dimensions.width / dimensions.height;
    return LaptopPlaybackLayout(
      creaseBounds: crease,
      videoAspect: aspect,
      video: video,
      deck: LaptopControlDeck(
        session: widget.session,
        settings: widget.settings.value,
        shortcuts: widget.shortcuts,
        playerBoundsKey: _playerBoundsKey,
        fullScreen: widget.fullScreen,
        onToggleDanmaku: widget.onToggleComments,
        onExitSplit: _dismissLaptopSplit,
        onExitFullScreen: _toggleFullScreen,
        onMenuChanged: _onControlsMenuChanged,
        onFocus: _focusNode.requestFocus,
        composeDanmaku: widget.danmakuComposerBuilder == null
            ? null
            : () => unawaited(_openComposerDialog(context, autofocus: true)),
      ),
    );
  }

  /// User's opt-out from the split. The crease is still there, so this only
  /// restores the player's own chrome until the device leaves the hold.
  ///
  /// The redraw stays here — this state is what the layout reads — while the
  /// consequence goes up: the page pinned the window orientation for the split
  /// and has to let go of it now that no split is on screen.
  void _dismissLaptopSplit() {
    if (_laptopSplitDismissed) return;
    setState(() => _laptopSplitDismissed = true);
    widget.onSplitDismissed?.call();
  }

  _ControlsLayout _controlsLayout(
    BuildContext context,
    PlaybackSnapshot snapshot,
    double width, {
    required bool hasInfoToggle,
    required bool hasOverlayToggle,
  }) {
    final session = widget.session;
    final media = session.media;
    final inputs = (
      width: width,
      durationLabel: formatPlaybackTime(snapshot.duration),
      qualityLabel:
          media != null && (session.isLive || media.qualities.length > 1)
          ? session.isLive
                ? liveQualityLabel(session, media)
                : media.qualityLabels[media.quality] ??
                      playbackQualityLabel(media.quality)
          : null,
      hasComposer: widget.danmakuComposerBuilder != null,
      hasInfoToggle: hasInfoToggle,
      hasOverlayToggle: hasOverlayToggle,
      hasSubtitles: session.subtitleTracks.isNotEmpty,
      hasVoices: session.voiceTracks.isNotEmpty,
      hasEpisodePicker: widget.pageCommands.value?.episodePicker != null,
      hasNextButton:
          !session.isLive && session.contentTarget is! OfflinePlaybackTarget,
      isLive: session.isLive,
      textStyle: DefaultTextStyle.of(context).style,
      boldText: MediaQuery.boldTextOf(context),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    // Position ticks and keyboard height changes do not change label widths.
    // Retain only the most recent measurement, including its typography.
    final cached = _cachedControlsLayout;
    if (cached != null && cached.inputs == inputs) return cached;
    return _cachedControlsLayout = _ControlsLayout(inputs);
  }

  Widget _buildDanmakuOverlay(AppSettings settings) {
    final session = widget.session;
    final overlay = Opacity(
      opacity: settings.danmakuOpacity,
      child: switch (widget.danmakuOverlayBuilder) {
        final builder? => Builder(builder: builder),
        null when session.isLive => const SizedBox.shrink(),
        null => DanmakuOverlay(
          controller: session.danmaku,
          // Control fades must not move bottom comments or remove active lanes.
          bottomInset: 48,
        ),
      },
    );
    final output = switch (session.engine) {
      VideoOutputSource source => source.videoOutput,
      _ => null,
    };
    if (output case VideoFrameReadiness readiness) {
      return ValueListenableBuilder<bool>(
        valueListenable: readiness.frameReady,
        child: overlay,
        builder: (context, ready, child) =>
            ready ? child ?? const SizedBox.shrink() : const SizedBox.shrink(),
      );
    }
    return overlay;
  }

  Widget _buildPlayer(BuildContext context) {
    final session = widget.session;
    final featured = widget.fullScreen
        ? null
        : FeaturedPagingScope.maybeOf(context);
    final videoOverlay = featured?.videoOverlay?.call(_featuredControlsOpacity);
    final usesSlotPicture = featured?.inlinePicture != null;
    final featuredNavigation = featured == null
        ? null
        : FeaturedNavigationScope.maybeOf(context);
    final restoreFeaturedBottomNavigation =
        featuredNavigation != null &&
            featuredNavigation.placement ==
                FeaturedNavigationPlacement.bottom &&
            !featuredNavigation.visible
        ? featuredNavigation.onToggle
        : null;
    final workspaceNavigationOverride = featured?.showWorkspaceNavigation;
    final onOpenDetails = featured?.onOpenDetails;
    final infoToggle = featuredNavigation != null
        ? const FeaturedNavigationToggle()
        : PlaybackInfoScope.maybeOf(context) != null
        ? const PlaybackSidebarToggle()
        : null;
    final overlayToggle = switch (featured) {
      FeaturedPagingScope(
        :final showVideoOverlays,
        onToggleVideoOverlays: final toggle?,
      ) =>
        MergeSemantics(
          child: GlassMediaButton(
            tooltip: showVideoOverlays ? '隐藏视频信息和互动按钮' : '显示视频信息和互动按钮',
            semanticsToggled: showVideoOverlays,
            icon: showVideoOverlays
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            onPressed: toggle,
          ),
        ),
      _ => null,
    };
    return InputProtection(
      playerSurface: true,
      activationFocus: _focusNode,
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        includeSemantics: false,
        child: ListenableBuilder(
          listenable: _focusNode,
          builder: (context, _) => Semantics(
            container: true,
            explicitChildNodes: true,
            label: '视频播放器',
            focusable: _focusNode.canRequestFocus,
            onTap: _onSurfaceTap,
            focused: _focusNode.hasPrimaryFocus,
            onFocus: _focusNode.requestFocus,
            child: ListenableBuilder(
              listenable: Listenable.merge([
                session,
                widget.controlsVisible,
                widget.shortcuts,
                widget.pageCommands,
              ]),
              builder: (context, _) => PlaybackSnapshotBuilder(
                snapshots: session.snapshots,
                select: (snapshot) => (
                  session.isLive,
                  snapshot.phase,
                  snapshot.duration,
                  snapshot.desiredPlaying,
                  snapshot.isBuffering,
                  snapshot.isSeeking,
                  snapshot.rate,
                  snapshot.volume,
                ),
                builder: (context, snapshot) {
                  final sourceGeneration = session.sourceGeneration;
                  final settings = widget.settings.value;
                  final reserveHighEnergy =
                      featured != null && settings.highEnergyProgressEnabled;
                  final completedOverlay =
                      widget.active &&
                          snapshot.phase == PlaybackPhase.ended &&
                          !session.isResolving &&
                          session.media != null &&
                          session.error == null
                      ? widget.pageCommands.value?.completedOverlay
                      : null;
                  if (session.audioOnly) {
                    return AudioPlaybackView(
                      key: _playerBoundsKey,
                      session: session,
                      snapshot: snapshot,
                      fullScreen: widget.fullScreen,
                      onFullScreen: _toggleFullScreen,
                      commands: widget.pageCommands.value,
                      completedOverlay: completedOverlay,
                      infoToggle: infoToggle,
                      overlayToggle: overlayToggle,
                      featuredOverlay: featured?.videoOverlay?.call(
                        const AlwaysStoppedAnimation(1.0),
                      ),
                      navigation: ValueListenableBuilder<PlaybackNavigation?>(
                        valueListenable: widget.navigation,
                        builder: (context, actions, _) {
                          final showNavigation =
                              actions != null &&
                              (workspaceNavigationOverride ??
                                  actions.showInPlayer);
                          // The listening header shows the same three
                          // destinations as the video toolbar's navigation
                          // group, so it has to share one pill as well: three
                          // touching circles read as three unrelated switches.
                          final navigationItems = <GlassButtonGroupItem>[
                            if (restoreFeaturedBottomNavigation != null ||
                                showNavigation ||
                                (widget.fullScreen &&
                                    Theme.of(context).platform ==
                                        TargetPlatform.iOS))
                              glassMediaItem(
                                icon: Icons.arrow_back_rounded,
                                label: '返回',
                                onTap:
                                    restoreFeaturedBottomNavigation ??
                                    (widget.fullScreen
                                        ? _toggleFullScreen
                                        : actions == null
                                        ? null
                                        : () => widget.onNavigate(
                                            actions.onBack,
                                          )),
                              ),
                            if (showNavigation)
                              glassMediaItem(
                                icon: Icons.home_outlined,
                                label: '回到主页',
                                onTap: () => widget.onNavigate(actions.onHome),
                              ),
                            if (onOpenDetails != null)
                              glassMediaItem(
                                icon: Icons.article_outlined,
                                label: '进入视频详情',
                                onTap: () => widget.onNavigate(onOpenDetails),
                              ),
                          ];
                          return navigationItems.isEmpty
                              ? const SizedBox.shrink()
                              : GlassMediaButtonGroup(items: navigationItems);
                        },
                      ),
                    );
                  }
                  // The split layout keeps its transport on the deck panel, so
                  // the overlay chrome stays off the picture while folded.
                  final controls =
                      !_folded &&
                      (widget.controlsVisible.value || session.error != null);
                  return WidthLayoutBuilder(
                    builder: (context, width) {
                      final layout = _controlsLayout(
                        context,
                        snapshot,
                        width - 20,
                        hasInfoToggle: infoToggle != null,
                        hasOverlayToggle: overlayToggle != null,
                      );
                      final smallWindow = layout.compact && !widget.fullScreen;

                      return ColoredBox(
                        key: _playerBoundsKey,
                        color: usesSlotPicture
                            ? Colors.transparent
                            : Colors.black,
                        child: VideoCompositionScope.of(context).compose(
                          context,
                          layers: [
                            if (widget.active && !usesSlotPicture)
                              PlayerPicture(
                                controller: widget.picture,
                                child: VideoSurface(
                                  engine: session.engine,
                                  keepScreenOn: true,
                                ),
                              ),
                            if (widget.active &&
                                settings.danmakuEnabled &&
                                !session.isResolving &&
                                session.media != null &&
                                session.error == null &&
                                snapshot.phase != PlaybackPhase.idle &&
                                snapshot.phase != PlaybackPhase.opening &&
                                snapshot.phase != PlaybackPhase.failed &&
                                snapshot.phase != PlaybackPhase.disposed)
                              _buildDanmakuOverlay(settings),
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: PlayerPictureControls(
                                  controller: widget.picture,
                                  enabled:
                                      widget.active &&
                                      !session.isResolving &&
                                      session.media != null &&
                                      session.error == null,
                                  sourceGeneration: sourceGeneration,
                                  isCurrent: () =>
                                      widget.active &&
                                      session.sourceGeneration ==
                                          sourceGeneration &&
                                      !session.isResolving &&
                                      !session.audioOnly &&
                                      session.error == null,
                                  allowShrink: settings.playerShrinkVideo,
                                  onTouchSequence: () =>
                                      _multiplePictureTouches = false,
                                  onMultipleTouches: () {
                                    _multiplePictureTouches = true;
                                    widget.shortcuts.endTouchHold();
                                  },
                                  child: PlayerSeekControls(
                                    enabled:
                                        widget.active &&
                                        !session.isLive &&
                                        !session.isResolving &&
                                        session.media != null &&
                                        session.error == null &&
                                        snapshot.phase !=
                                            PlaybackPhase.opening &&
                                        snapshot.phase != PlaybackPhase.idle,
                                    sourceGeneration: sourceGeneration,
                                    position: () => session.commandPosition,
                                    duration: snapshot.duration,
                                    preview: _swipeSeekPreview,
                                    storyboard: session.storyboard,
                                    onPreviewRequest: () {
                                      if (session.sourceGeneration ==
                                          sourceGeneration) {
                                        unawaited(session.ensureStoryboard());
                                      }
                                    },
                                    onSeek: (position) async {
                                      // A source may change before the next UI frame.
                                      if (widget.active &&
                                          _appActive &&
                                          session.sourceGeneration ==
                                              sourceGeneration &&
                                          !session.isResolving &&
                                          !session.isLive &&
                                          session.media != null &&
                                          session.error == null) {
                                        await session.seek(position);
                                      }
                                    },
                                    child: PlayerSwipeControls(
                                      enabled:
                                          settings.fullscreenSwipeControls &&
                                          widget.active,
                                      yieldVerticalDrag: featured != null,
                                      sourceGeneration: sourceGeneration,
                                      volumeTarget: settings.swipeVolumeTarget,
                                      volume: snapshot.volume,
                                      setVolume: session.setVolume,
                                      fullScreen: widget.fullScreen,
                                      reverseFullScreenGesture: settings
                                          .playerFullscreenGestureReverse,
                                      onFullScreen:
                                          widget.active &&
                                              settings.playerFullscreenGesture
                                          ? () {
                                              if (_appActive &&
                                                  session.sourceGeneration ==
                                                      sourceGeneration &&
                                                  !_multiplePictureTouches) {
                                                _toggleFullScreen();
                                              }
                                            }
                                          : null,
                                      child: RawGestureDetector(
                                        // The recognizer's deadline is fixed at creation.
                                        key: ValueKey(
                                          settings.shortcuts.holdDelayMs,
                                        ),
                                        behavior: HitTestBehavior.translucent,
                                        excludeFromSemantics: true,
                                        gestures: {
                                          if (!session.isLive)
                                            LongPressGestureRecognizer:
                                                GestureRecognizerFactoryWithHandlers<
                                                  LongPressGestureRecognizer
                                                >(
                                                  () =>
                                                      LongPressGestureRecognizer(
                                                        duration: Duration(
                                                          milliseconds: settings
                                                              .shortcuts
                                                              .holdDelayMs,
                                                        ),
                                                        supportedDevices: {
                                                          PointerDeviceKind
                                                              .touch,
                                                        },
                                                      ),
                                                  (recognizer) {
                                                    recognizer
                                                        .onLongPressDown = (_) {
                                                      if (!_multiplePictureTouches) {
                                                        widget.shortcuts
                                                            .prepareTouchHold();
                                                      }
                                                    };
                                                    recognizer
                                                        .onLongPressStart = (_) {
                                                      if (!_multiplePictureTouches) {
                                                        widget.shortcuts
                                                            .beginTouchHold();
                                                      }
                                                    };
                                                    recognizer
                                                            .onLongPressMoveUpdate =
                                                        (details) => widget
                                                            .shortcuts
                                                            .moveTouchHold(
                                                              dx: details
                                                                  .offsetFromOrigin
                                                                  .dx,
                                                              dy: details
                                                                  .offsetFromOrigin
                                                                  .dy,
                                                            );
                                                    recognizer.onLongPressEnd =
                                                        (_) => widget.shortcuts
                                                            .endTouchHold();
                                                    recognizer
                                                            .onLongPressCancel =
                                                        widget
                                                            .shortcuts
                                                            .endTouchHold;
                                                  },
                                                ),
                                        },
                                        child: GestureDetector(
                                          key: const ValueKey(
                                            'player-surface-tap-target',
                                          ),
                                          // Keep backend surface gestures out of
                                          // this arena; media-kit's scale recognizer
                                          // can claim a swipe before our drags.
                                          behavior: HitTestBehavior.opaque,
                                          onTap: _onSurfaceTap,
                                          onDoubleTapDown: (details) =>
                                              _doubleTapKind = details.kind,
                                          onDoubleTapCancel: () =>
                                              _doubleTapKind = null,
                                          onDoubleTap: _onSurfaceDoubleTap,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              bottom: smallWindow ? 56 : 96,
                              left: 0,
                              right: 0,
                              child: ValueListenableBuilder(
                                valueListenable: widget.picture,
                                builder: (context, value, _) =>
                                    controls &&
                                        value !=
                                            PlayerPictureController.identity
                                    ? Center(
                                        child: FilledButton.tonal(
                                          key: const ValueKey(
                                            'player-restore-picture',
                                          ),
                                          onPressed: widget.picture.reset,
                                          child: const Text('还原画面'),
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ),
                            if (widget.shortcuts.rateFeedback ||
                                widget.shortcuts.isHoldingRate)
                              Positioned(
                                key: const ValueKey('player-rate-hud'),
                                left: 16,
                                top: controls ? 52 : 16,
                                child: IgnorePointer(
                                  child: Semantics(
                                    liveRegion: true,
                                    child: Container(
                                      key: const ValueKey(
                                        'player-rate-feedback',
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: .7,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: DefaultTextStyle(
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              widget.shortcuts.isHoldingRate
                                                  ? '长按倍速 ${snapshot.rate}x'
                                                  : widget.shortcuts.isRateFixed
                                                  ? '固定倍速 ${snapshot.rate}x'
                                                  : '播放速度 ${snapshot.rate}x',
                                            ),
                                            if (widget.shortcuts.touchHoldHint
                                                case final hint?)
                                              Text(hint),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (!smallWindow &&
                                layout.compact &&
                                session.isLive &&
                                !_composeExpanded &&
                                session.error == null &&
                                !session.isResolving &&
                                snapshot.phase != PlaybackPhase.opening)
                              Center(
                                key: const ValueKey(
                                  'player-control-actions-layer',
                                ),
                                child: _controlsVisibility(
                                  visible: controls,
                                  child: Row(
                                    key: const ValueKey(
                                      'compact-playback-actions',
                                    ),
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _PlayButton(
                                        session: session,
                                        snapshot: snapshot,
                                        onFocus: _focusNode.requestFocus,
                                        prominent: true,
                                        shortcuts:
                                            widget.settings.value.shortcuts,
                                      ),
                                      _LiveReloadButton(
                                        session: session,
                                        onFocus: _focusNode.requestFocus,
                                        prominent: true,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (!_folded)
                              Positioned(
                                key: const ValueKey(
                                  'player-control-title-layer',
                                ),
                                left: 0,
                                right: 0,
                                top: 0,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _PlaybackViewers(
                                      request: _appVisible
                                          ? _viewerRequest(session)
                                          : null,
                                      builder: (viewers) => _controlsVisibility(
                                        visible: controls,
                                        retainDynamicPress: true,
                                        child: _PlayerTopBar(
                                          onCast: () =>
                                              unawaited(widget.onCast(context)),
                                          navigation: widget.navigation,
                                          workspaceNavigationOverride:
                                              workspaceNavigationOverride,
                                          onRestoreFeaturedBottomNavigation:
                                              restoreFeaturedBottomNavigation,
                                          onOpenDetails: onOpenDetails,
                                          smallWindow: smallWindow,
                                          showSleepTimer: !layout.compact,
                                          onMenuChanged: _onControlsMenuChanged,
                                          onMore: _openMoreDialog,
                                          fullScreen: widget.fullScreen,
                                          onExitFullScreen: _toggleFullScreen,
                                          onNavigate: widget.onNavigate,
                                          viewers: smallWindow ? null : viewers,
                                          session: session,
                                          onSettings: _openSettings,
                                        ),
                                      ),
                                    ),
                                    if (session.error case final String error)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 4,
                                        ),
                                        color: Colors.black87,
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.error_outline,
                                              color: Colors.white70,
                                              size: 20,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                error,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                            AppGlassMenu(
                                              menuWidth: 160,
                                              semanticLabel: '播放错误选项',
                                              items: [
                                                GlassMenuItem(
                                                  title: '重新加载',
                                                  onTap: () => unawaited(
                                                    session.retry(),
                                                  ),
                                                ),
                                                if (widget.fullScreen)
                                                  GlassMenuItem(
                                                    title: '退出全屏',
                                                    onTap: widget.onFullScreen,
                                                  ),
                                              ],
                                              triggerBuilder:
                                                  (context, toggle) =>
                                                      IconButton(
                                                        onPressed: toggle,
                                                        tooltip: '播放错误选项',
                                                        icon: const Icon(
                                                          Icons.more_vert,
                                                          color: Colors.white,
                                                        ),
                                                      ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (session.error == null)
                              PlayerLoadingIndicator(
                                deferPreparation: featured != null,
                                key: ValueKey((
                                  session.sourceGeneration,
                                  snapshot.generation,
                                )),
                                preparing:
                                    session.isResolving ||
                                    snapshot.phase == PlaybackPhase.opening,
                                recovering: session.isRecovering,
                                buffering:
                                    snapshot.desiredPlaying &&
                                    snapshot.phase != PlaybackPhase.ended &&
                                    snapshot.isBuffering,
                              ),
                            if (!controls &&
                                settings.showCollapsedProgress &&
                                !session.isLive &&
                                snapshot.duration.inMilliseconds > 0)
                              PlaybackSnapshotBuilder(
                                snapshots: session.snapshots,
                                select: (snapshot) => (
                                  snapshot._displayedProgressPosition,
                                  snapshot.duration,
                                  snapshot.buffered,
                                ),
                                builder: (context, snapshot) => Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: RepaintBoundary(
                                    child: IgnorePointer(
                                      child: CustomPaint(
                                        foregroundPainter:
                                            ChapterBoundaryPainter(
                                              chapters: session.chapters,
                                              duration: snapshot.duration,
                                              textDirection: Directionality.of(
                                                context,
                                              ),
                                            ),
                                        child: SizedBox(
                                          height: 2,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              LinearProgressIndicator(
                                                key: const ValueKey(
                                                  'player-collapsed-buffer',
                                                ),
                                                minHeight: 2,
                                                borderRadius: BorderRadius.zero,
                                                value:
                                                    (snapshot
                                                                .buffered
                                                                .inMilliseconds /
                                                            snapshot
                                                                .duration
                                                                .inMilliseconds)
                                                        .clamp(0, 1),
                                                color: Colors.white38,
                                                backgroundColor: Colors.white24,
                                              ),
                                              ValueListenableBuilder<Duration?>(
                                                valueListenable:
                                                    _swipeSeekPreview,
                                                builder: (context, preview, _) =>
                                                    LinearProgressIndicator(
                                                      key: const ValueKey(
                                                        'player-collapsed-progress',
                                                      ),
                                                      minHeight: 2,
                                                      borderRadius:
                                                          BorderRadius.zero,
                                                      value:
                                                          ((preview ??
                                                                          snapshot
                                                                              ._displayedProgressPosition)
                                                                      .inMilliseconds /
                                                                  snapshot
                                                                      .duration
                                                                      .inMilliseconds)
                                                              .clamp(0, 1),
                                                      color: const Color(
                                                        0xffdf6589,
                                                      ),
                                                      backgroundColor:
                                                          Colors.transparent,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Positioned.fill(
                              child: _BottomPlayerLayers(
                                controlsVisible: controls && widget.active,
                                subtitleBottomPadding:
                                    settings.subtitleBottomPadding,
                                sponsorBlockBottomPadding:
                                    settings.sponsorBlockBottomPadding,
                                children: [
                                  // In the laptop hold the picture panel is a
                                  // pure output surface — the split layout
                                  // absorbs every tap above the crease — so
                                  // the skip button only exists as a deck key
                                  // there instead of a dead overlay here.
                                  if (!_folded)
                                    LayoutId(
                                      id: _BottomPlayerSlot.sponsor,
                                      child: PlaybackSnapshotBuilder(
                                        snapshots: session.snapshots,
                                        select: (_) => session.currentSponsor,
                                        builder: (context, _) {
                                          final segment =
                                              session.currentSponsor;
                                          if (segment == null) {
                                            return const SizedBox.shrink();
                                          }
                                          return FilledButton.icon(
                                            key: const ValueKey(
                                              'player-sponsor-skip',
                                            ),
                                            style: FilledButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              minimumSize: const Size(0, 32),
                                            ),
                                            onPressed: () => unawaited(
                                              session.skipSponsor(segment),
                                            ),
                                            icon: const Icon(
                                              Icons.fast_forward,
                                              size: 18,
                                            ),
                                            label: Text(
                                              '跳过${sponsorCategoryLabel(segment.category)}',
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  PlaybackSnapshotBuilder(
                                    snapshots: session.snapshots,
                                    select: (snapshot) =>
                                        session.subtitleAt(snapshot.position),
                                    builder: (context, snapshot) {
                                      final cue = session.subtitleAt(
                                        snapshot.position,
                                      );
                                      if (cue == null) {
                                        return LayoutId(
                                          id: _BottomPlayerSlot.subtitle,
                                          child: const SizedBox.shrink(),
                                        );
                                      }
                                      return LayoutId(
                                        id: _BottomPlayerSlot.subtitle,
                                        child: IgnorePointer(
                                          child: Center(
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 4,
                                                  ),
                                              color: Colors.black.withValues(
                                                alpha: settings
                                                    .subtitleBackgroundOpacity,
                                              ),
                                              child: Text(
                                                cue.text,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  inherit:
                                                      settings.subtitleFont ==
                                                      SubtitleFontPreference
                                                          .interface,
                                                  fontFamily: settings
                                                      .subtitleFontFamily,
                                                  color: Colors.white,
                                                  fontSize:
                                                      22 *
                                                      settings
                                                          .subtitleFontScale,
                                                  shadows: [
                                                    const Shadow(
                                                      color: Colors.black,
                                                      blurRadius: 4,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  if (session.subtitleLoading ||
                                      session.subtitleMessage != null)
                                    LayoutId(
                                      id: _BottomPlayerSlot.subtitleMessage,
                                      child: IgnorePointer(
                                        child: Center(
                                          child: Text(
                                            session.subtitleLoading
                                                ? '字幕加载中…'
                                                : session.subtitleMessage!,
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 12,
                                              shadows: [
                                                Shadow(
                                                  color: Colors.black,
                                                  blurRadius: 4,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  // The deck owns transport while folded, so the
                                  // overlay bar is not built at all there.
                                  if (widget.active && !_folded)
                                    LayoutId(
                                      key: const ValueKey(
                                        'player-control-bar-layer',
                                      ),
                                      id: _BottomPlayerSlot.controls,
                                      child: _controlsVisibility(
                                        visible: controls,
                                        featuredOpacity: featured == null
                                            ? null
                                            : _featuredControlsOpacity,
                                        retainDynamicPress: true,
                                        child: Theme(
                                          data: _playerControlsTheme(context),
                                          child: Container(
                                            key: const ValueKey(
                                              'player-controls',
                                            ),
                                            padding: const EdgeInsets.only(
                                              top: 12,
                                              bottom: 6,
                                            ),
                                            decoration: const BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Colors.transparent,
                                                  Color(0xe6000000),
                                                ],
                                              ),
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (!smallWindow &&
                                                    session.auxiliaryMessage !=
                                                        null)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 10,
                                                        ),
                                                    child: Text(
                                                      session.auxiliaryMessage!,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        color: Colors.white70,
                                                        fontSize: 11,
                                                      ),
                                                    ),
                                                  ),
                                                if (!session.isLive)
                                                  ValueListenableBuilder(
                                                    valueListenable:
                                                        session.highEnergy,
                                                    builder: (context, trend, _) => SizedBox(
                                                      width: double.infinity,
                                                      height:
                                                          PlaybackTimelineBar.heightFor(
                                                            width: width,
                                                            duration: snapshot
                                                                .duration,
                                                            chapters: session
                                                                .chapters,
                                                            trend: trend,
                                                            reserveHighEnergy:
                                                                reserveHighEnergy,
                                                          ),
                                                      child: PlaybackSnapshotBuilder(
                                                        enabled:
                                                            controls ||
                                                            featured == null,
                                                        snapshots:
                                                            session.snapshots,
                                                        select: (snapshot) => (
                                                          snapshot
                                                              ._displayedProgressPosition,
                                                          snapshot.duration,
                                                          snapshot.buffered,
                                                        ),
                                                        builder: (context, snapshot) => ValueListenableBuilder<Duration?>(
                                                          valueListenable:
                                                              _swipeSeekPreview,
                                                          builder: (context, preview, _) => PlaybackTimelineBar(
                                                            key: ValueKey(
                                                              session
                                                                  .sourceGeneration,
                                                            ),
                                                            playerBoundsKey:
                                                                _playerBoundsKey,
                                                            position:
                                                                preview ??
                                                                snapshot
                                                                    ._displayedProgressPosition,
                                                            duration: snapshot
                                                                .duration,
                                                            buffered: snapshot
                                                                .buffered,
                                                            chapters: session
                                                                .chapters,
                                                            highEnergy: session
                                                                .highEnergy,
                                                            storyboard: session
                                                                .storyboard,
                                                            storyboardLoading:
                                                                session
                                                                    .storyboardLoading,
                                                            storyboardMessage:
                                                                session
                                                                    .storyboardMessage,
                                                            sourceGeneration:
                                                                session
                                                                    .sourceGeneration,
                                                            onPreviewRequest:
                                                                () => unawaited(
                                                                  session
                                                                      .ensureStoryboard(),
                                                                ),
                                                            onSeek: (position) async {
                                                              if (widget
                                                                      .active &&
                                                                  _appActive &&
                                                                  session.sourceGeneration ==
                                                                      sourceGeneration &&
                                                                  !session
                                                                      .isResolving &&
                                                                  session.media !=
                                                                      null &&
                                                                  session.error ==
                                                                      null) {
                                                                await session
                                                                    .seek(
                                                                      position,
                                                                    );
                                                              }
                                                            },
                                                            onMenuChanged:
                                                                _onControlsMenuChanged,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                      ),
                                                  child: _ControlBar(
                                                    trackTime:
                                                        controls ||
                                                        featured == null,
                                                    layout: layout,
                                                    infoToggle: infoToggle,
                                                    overlayToggle:
                                                        overlayToggle,
                                                    composerKey: _composerKey,
                                                    composeExpanded:
                                                        _composeExpanded,
                                                    onToggleComposer: () =>
                                                        setState(
                                                          () => _composeExpanded =
                                                              !_composeExpanded,
                                                        ),
                                                    onOpenComposer:
                                                        _openComposerDialog,
                                                    session: session,
                                                    settings: settings,
                                                    snapshot: snapshot,
                                                    onOpenEpisodes:
                                                        _openEpisodePicker,
                                                    pageCommands: widget
                                                        .pageCommands
                                                        .value,
                                                    onToggleComments:
                                                        widget.onToggleComments,
                                                    danmakuComposerBuilder: widget
                                                        .danmakuComposerBuilder,
                                                    onFullScreen:
                                                        _toggleFullScreen,
                                                    fullScreen:
                                                        widget.fullScreen,
                                                    onFocus:
                                                        _focusNode.requestFocus,
                                                    onSettings: _openSettings,
                                                    onMenuChanged:
                                                        _onControlsMenuChanged,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (videoOverlay != null)
                                    LayoutId(
                                      id: _BottomPlayerSlot.featuredOverlay,
                                      child: _ControlHoverRegion(
                                        // Only the painted cards consume input.
                                        hitTestBehavior:
                                            HitTestBehavior.deferToChild,
                                        onHoverChanged: _onControlHoverChanged,
                                        child: videoOverlay,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            ?completedOverlay,
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _BottomPlayerSlot {
  controls,
  subtitle,
  subtitleMessage,
  sponsor,
  featuredOverlay,
}

// Progress, subtitle layout and control fades change independently of video.
// Keep their paint invalidations inside this layer even when a cue changes size.
class _BottomPlayerLayers extends StatelessWidget {
  const _BottomPlayerLayers({
    required this.controlsVisible,
    required this.subtitleBottomPadding,
    required this.sponsorBlockBottomPadding,
    required this.children,
  });

  final bool controlsVisible;
  final double subtitleBottomPadding;
  final double sponsorBlockBottomPadding;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomMultiChildLayout(
      delegate: _BottomPlayerLayout(
        controlsVisible: controlsVisible,
        subtitleBottomPadding: subtitleBottomPadding,
        sponsorBlockBottomPadding: sponsorBlockBottomPadding,
      ),
      children: children,
    ),
  );
}

class _BottomPlayerLayout extends MultiChildLayoutDelegate {
  _BottomPlayerLayout({
    required this.controlsVisible,
    required this.subtitleBottomPadding,
    required this.sponsorBlockBottomPadding,
  });

  final bool controlsVisible;
  final double subtitleBottomPadding;
  final double sponsorBlockBottomPadding;

  @override
  void performLayout(Size size) {
    var controlsHeight = 0.0;
    if (hasChild(_BottomPlayerSlot.controls)) {
      controlsHeight = layoutChild(
        _BottomPlayerSlot.controls,
        BoxConstraints.tightFor(width: size.width),
      ).height;
      positionChild(
        _BottomPlayerSlot.controls,
        Offset(0, size.height - controlsHeight),
      );
    }
    if (hasChild(_BottomPlayerSlot.featuredOverlay)) {
      layoutChild(
        _BottomPlayerSlot.featuredOverlay,
        featuredOverlayConstraints(size, controlsHeight),
      );
      positionChild(_BottomPlayerSlot.featuredOverlay, Offset.zero);
    }
    // The setting measures from the player edge. Lift only when needed to
    // clear the actual bar, including wrapped time and the expanded editor.
    final bottom = controlsVisible && controlsHeight + 8 > subtitleBottomPadding
        ? controlsHeight + 8
        : subtitleBottomPadding;
    for (final slot in [
      _BottomPlayerSlot.subtitle,
      _BottomPlayerSlot.subtitleMessage,
    ]) {
      if (!hasChild(slot)) continue;
      final childSize = layoutChild(
        slot,
        BoxConstraints.tightFor(width: (size.width - 40).clamp(0, size.width)),
      );
      positionChild(
        slot,
        Offset(
          20,
          (size.height - bottom - childSize.height).clamp(0, size.height),
        ),
      );
    }
    if (hasChild(_BottomPlayerSlot.sponsor)) {
      final childSize = layoutChild(
        _BottomPlayerSlot.sponsor,
        BoxConstraints.loose(
          Size((size.width - 32).clamp(0, size.width), size.height),
        ),
      );
      final bottom =
          controlsVisible && controlsHeight + 8 > sponsorBlockBottomPadding
          ? controlsHeight + 8
          : sponsorBlockBottomPadding;
      positionChild(
        _BottomPlayerSlot.sponsor,
        Offset(
          (size.width - 16 - childSize.width).clamp(0, size.width),
          (size.height - bottom - childSize.height).clamp(0, size.height),
        ),
      );
    }
  }

  @override
  bool shouldRelayout(_BottomPlayerLayout oldDelegate) =>
      controlsVisible != oldDelegate.controlsVisible ||
      subtitleBottomPadding != oldDelegate.subtitleBottomPadding ||
      sponsorBlockBottomPadding != oldDelegate.sponsorBlockBottomPadding;
}

class _ControlHoverRegion extends StatefulWidget {
  const _ControlHoverRegion({
    required this.onHoverChanged,
    this.hitTestBehavior = HitTestBehavior.opaque,
    required this.child,
  });

  final void Function(Object region, bool hovered) onHoverChanged;
  final HitTestBehavior hitTestBehavior;
  final Widget child;

  @override
  State<_ControlHoverRegion> createState() => _ControlHoverRegionState();
}

class _ControlHoverRegionState extends State<_ControlHoverRegion> {
  bool _hovered = false;

  void _setHovered(bool hovered) {
    if (_hovered == hovered) return;
    _hovered = hovered;
    widget.onHoverChanged(this, hovered);
  }

  @override
  void dispose() {
    // MouseRegion does not send an exit when a hovered control is removed.
    _setHovered(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    hitTestBehavior: widget.hitTestBehavior,
    onEnter: (_) => _setHovered(true),
    onExit: (_) => _setHovered(false),
    child: widget.child,
  );
}

// Release input immediately. The selected featured card also retains its
// measured toolbar between fades, with tickers and time updates suspended.
class _FadingPlayerControls extends StatefulWidget {
  const _FadingPlayerControls({
    required this.visible,
    this.featuredOpacity,
    required this.child,
  });

  final bool visible;
  final ValueNotifier<double>? featuredOpacity;
  final Widget child;

  @override
  State<_FadingPlayerControls> createState() => _FadingPlayerControlsState();
}

class _FadingPlayerControlsState extends State<_FadingPlayerControls>
    with SingleTickerProviderStateMixin {
  late bool _renderChild = widget.visible;
  late final _opacity = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: widget.visible ? 1 : 0,
  )..addStatusListener(_onOpacityStatus);
  late final _curve = CurvedAnimation(
    parent: _opacity,
    curve: Curves.easeInOut,
  );
  bool _reduceMotion = false;

  void _reportOpacity() => widget.featuredOpacity?.value = _curve.value;

  @override
  void initState() {
    super.initState();
    if (widget.featuredOpacity != null) {
      _curve.addListener(_reportOpacity);
      _reportOpacity();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        FeaturedPagingScope.maybeOf(context) != null &&
        shouldReduceMotion(context);
    if (_reduceMotion) _opacity.value = widget.visible ? 1 : 0;
  }

  void _onOpacityStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        mounted &&
        !widget.visible &&
        _renderChild) {
      setState(() => _renderChild = false);
    }
  }

  @override
  void didUpdateWidget(covariant _FadingPlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.featuredOpacity != oldWidget.featuredOpacity) {
      if (oldWidget.featuredOpacity != null) {
        _curve.removeListener(_reportOpacity);
      }
      if (widget.featuredOpacity != null) {
        _curve.addListener(_reportOpacity);
        _reportOpacity();
      }
    }
    if (widget.visible == oldWidget.visible) return;
    if (widget.visible) {
      _renderChild = true;
      if (_reduceMotion) {
        _opacity.value = 1;
      } else {
        _opacity.forward();
      }
    } else {
      if (_reduceMotion) {
        _opacity.value = 0;
      } else {
        _opacity.reverse();
      }
      // A reveal can be cancelled before its first animation frame.
      if (_opacity.isDismissed) _renderChild = false;
    }
  }

  @override
  void dispose() {
    if (widget.featuredOpacity != null) _curve.removeListener(_reportOpacity);
    _curve.dispose();
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !widget.visible,
    child: ExcludeFocus(
      excluding: !widget.visible,
      child: ExcludeSemantics(
        excluding: !widget.visible,
        child: FadeTransition(
          opacity: _curve,
          child: _renderChild || widget.featuredOpacity != null
              ? TickerMode(enabled: _renderChild, child: widget.child)
              : const SizedBox.shrink(),
        ),
      ),
    ),
  );
}

const _playerTimeStyle = TextStyle(color: Colors.white70, fontSize: 11);

class _ControlBar extends StatelessWidget {
  const _ControlBar({
    required this.trackTime,
    required this.layout,
    required this.composerKey,
    required this.composeExpanded,
    required this.onToggleComposer,
    required this.onOpenComposer,
    required this.session,
    required this.settings,
    required this.snapshot,
    required this.onToggleComments,
    required this.onFullScreen,
    required this.fullScreen,
    required this.onFocus,
    required this.onSettings,
    required this.onMenuChanged,
    this.danmakuComposerBuilder,
    this.pageCommands,
    required this.onOpenEpisodes,
    this.infoToggle,
    this.overlayToggle,
  });

  final PlaybackSession session;
  final bool trackTime;
  final AppSettings settings;
  final PlaybackSnapshot snapshot;
  final PlaybackPageCommands? pageCommands;
  final VoidCallback onOpenEpisodes;
  final Widget? infoToggle;
  final Widget? overlayToggle;
  final VoidCallback onToggleComments;
  final VoidCallback onFullScreen;
  final bool fullScreen;
  final VoidCallback onFocus;
  final Future<void> Function(int) onSettings;
  final ValueChanged<bool> onMenuChanged;
  final WidgetBuilder? danmakuComposerBuilder;
  final _ControlsLayout layout;
  final GlobalKey composerKey;
  final bool composeExpanded;
  final VoidCallback onToggleComposer;
  final Future<void> Function(BuildContext) onOpenComposer;

  @override
  Widget build(BuildContext context) {
    final play = _PlayButton(
      session: session,
      snapshot: snapshot,
      onFocus: onFocus,
      shortcuts: settings.shortcuts,
    );
    final time = RepaintBoundary(
      key: const ValueKey('player-time-label'),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: PlaybackSnapshotBuilder(
          enabled: trackTime,
          snapshots: session.snapshots,
          select: (snapshot) => (
            snapshot._displayedProgressPosition.inSeconds,
            snapshot.duration.inSeconds,
          ),
          builder: (context, snapshot) => Text(
            session.isLive
                ? '直播中'
                : '${formatPlaybackTime(snapshot._displayedProgressPosition)} / ${formatPlaybackTime(snapshot.duration)}',
            maxLines: 1,
            softWrap: false,
            style: _playerTimeStyle,
          ),
        ),
      ),
    );
    final fullscreenButton = GlassMediaButton(
      tooltip: shortcutHint(
        settings.shortcuts,
        fullScreen ? ShortcutAction.exitFullscreen : ShortcutAction.fullscreen,
        fullScreen ? '退出全屏' : '全屏',
      ),
      icon: fullScreen ? Icons.fullscreen_exit : BiliIcons.fullscreen,
      iconSize: 18,
      onPressed: onFullScreen,
    );
    final media = session.media;
    final danmakuButton = GlassMediaButton(
      tooltip: settings.danmakuEnabled ? '关闭弹幕' : '开启弹幕',
      onPressed: onToggleComments,
      icon: BiliIcons.danmaku,
      iconColor: settings.danmakuEnabled
          ? const Color(0xffff9ab8)
          : Colors.white54,
      semanticsToggled: settings.danmakuEnabled,
    );
    // The danmaku toggle and the composer entry are the same job, so they
    // share one pill and leave a single gap for the neighbouring control.
    GlassButtonGroupItem danmakuToggleItem() => glassMediaItem(
      icon: BiliIcons.danmaku,
      label: settings.danmakuEnabled ? '关闭弹幕' : '开启弹幕',
      color: settings.danmakuEnabled ? const Color(0xffff9ab8) : Colors.white54,
      onTap: onToggleComments,
    );
    final subtitleButton = AppGlassMenu(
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
        icon: const Icon(Icons.closed_caption_outlined, size: 20),
      ),
    );
    final volumeButton = AppGlassMenu(
      onMenuChanged: onMenuChanged,
      semanticLabel: '音量',
      items: [
        PreferredSize(
          preferredSize: const Size(0, _VolumeSlider.height),
          child: _VolumeSlider(session: session),
        ),
        if (!session.isLive &&
            media != null &&
            media.audioTracks.isNotEmpty) ...[
          const GlassMenuDivider(),
          const GlassMenuLabel(title: '音质'),
          for (final option in media.audioTracks)
            glassMenuChoice(
              context,
              title: playbackAudioQualityLabel(option.quality),
              selected: option.quality == media.audioQuality,
              onTap: () =>
                  unawaited(session.changeAudioQuality(option.quality)),
            ),
        ],
      ],
      triggerBuilder: (context, toggle) => IconButton(
        onPressed: toggle,
        tooltip: '音量',
        icon: Icon(
          snapshot.volume <= 0
              ? Icons.volume_off_outlined
              : Icons.volume_up_outlined,
          size: 20,
        ),
      ),
    );
    Widget slot(Widget child, [double width = _ControlsLayout.buttonWidth]) =>
        SizedBox(width: width, height: 40, child: child);
    final transport = [
      slot(play),
      if (session.isLive && session.error == null)
        slot(_LiveReloadButton(session: session, onFocus: onFocus)),
    ];
    final composerBuilder = danmakuComposerBuilder;
    final composer = composerBuilder == null
        ? null
        : KeyedSubtree(
            key: composerKey,
            child: PlayerControlsMenuScope(
              onChanged: onMenuChanged,
              child: Builder(builder: composerBuilder),
            ),
          );
    final sendDanmakuButton = slot(
      IconButton(
        tooltip: '发送弹幕',
        onPressed: () => unawaited(onOpenComposer(context)),
        icon: const Icon(Icons.edit_outlined, size: 20),
      ),
    );
    final qualityAndRate = <Widget>[
      if (media != null && session.isLive)
        slot(
          LiveStreamMenuButton(
            session: session,
            media: media,
            onMenuChanged: onMenuChanged,
          ),
          layout.qualityWidth,
        ),
      if (media != null && !session.isLive && media.qualities.length > 1)
        slot(
          AppGlassMenu(
            onMenuChanged: onMenuChanged,
            menuWidth: 200,
            semanticLabel: '清晰度',
            items: [
              for (final quality in media.qualities)
                glassMenuChoice(
                  context,
                  title:
                      media.qualityLabels[quality] ??
                      playbackQualityLabel(quality),
                  selected: quality == media.quality,
                  onTap: () => unawaited(session.changeQuality(quality)),
                ),
            ],
            // 触发器是当前清晰度文字，沿用原地留白，不改成图标按钮。
            triggerBuilder: (context, toggle) => InkWell(
              onTap: toggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(
                  child: Text(
                    media.qualityLabels[media.quality] ??
                        playbackQualityLabel(media.quality),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
          layout.qualityWidth,
        ),
      if (!session.isLive)
        slot(
          _PlayerRateButton(session: session, onMenuChanged: onMenuChanged),
          layout.rateWidth,
        ),
    ];
    final episodeButton = slot(
      Tooltip(
        message: '选集',
        child: TextButton(
          onPressed: onOpenEpisodes,
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: Colors.white,
          ),
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('选集', maxLines: 1),
          ),
        ),
      ),
    );
    final secondary = <Widget>[
      if (layout.inputs.hasEpisodePicker) episodeButton,
      if (composer != null && !layout.showInlineComposer) sendDanmakuButton,
      slot(danmakuButton),
      ...qualityAndRate,
      if (session.subtitleTracks.isNotEmpty) slot(subtitleButton),
      if (session.voiceTracks.isNotEmpty)
        slot(
          AppGlassMenu(
            onMenuChanged: onMenuChanged,
            semanticLabel: '语音翻译',
            items: [
              for (final voice in _voices)
                glassMenuChoice(
                  context,
                  title: playbackVoiceLabel(voice),
                  selected: voice.key == session.selectedVoice.key,
                  onTap: () => unawaited(session.changeVoice(voice)),
                ),
            ],
            triggerBuilder: (context, toggle) => IconButton(
              onPressed: toggle,
              tooltip: '语音翻译',
              icon: const Icon(Icons.record_voice_over_outlined, size: 20),
            ),
          ),
        ),
      slot(volumeButton),
    ];
    final trailing = [
      if (overlayToggle case final toggle?) slot(toggle),
      if (infoToggle case final toggle?) slot(toggle),
      slot(fullscreenButton),
    ];
    if (layout.compact && !fullScreen) {
      final showNext = layout.inputs.hasNextButton;
      // Keep sending and toggling danmaku visible beside the complete time
      // label, even with long durations or enlarged text.
      final visibleToolCount = composer != null ? 2 : 1;
      final timeWidth = layout.timeWidth.clamp(
        0.0,
        (layout.inputs.width -
                _ControlsLayout.buttonWidth *
                    (transport.length +
                        trailing.length +
                        (showNext ? 1 : 0) +
                        visibleToolCount))
            .clamp(0.0, double.infinity),
      );
      return Column(
        key: const ValueKey('small-window-control-row'),
        mainAxisSize: MainAxisSize.min,
        children: [
          // The inline instance retains local widget state while the dialog
          // shares the player's draft and existing feature send controller.
          if (composer != null) ExcludeFocus(child: Offstage(child: composer)),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...transport,
              if (showNext)
                slot(_NextButton(session: session, commands: pageCommands)),
              SizedBox(width: timeWidth, height: 40, child: time),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        slot(
                          GlassMediaButtonGroup(
                            items: [
                              danmakuToggleItem(),
                              if (composer != null)
                                glassMediaItem(
                                  icon: Icons.edit_outlined,
                                  label: '发送弹幕',
                                  onTap: () =>
                                      unawaited(onOpenComposer(context)),
                                ),
                            ],
                          ),
                          _ControlsLayout.buttonWidth *
                              (composer == null ? 1 : 2),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              ...trailing,
            ],
          ),
        ],
      );
    }
    final showPlayInBar = !session.isLive || session.error != null;
    final showNext = layout.inputs.hasNextButton;
    // Keep transport controls at the bottom left even when the editor is open.
    // On the narrowest layouts, give the time its own line instead of clipping
    // it or shrinking the buttons' hit targets.
    final compactButtonCount =
        2 +
        trailing.length +
        (composer != null ? 1 : 0) +
        (showPlayInBar ? 1 : 0) +
        (showNext ? 1 : 0) +
        (session.isLive ? 0 : 2);
    final timeAboveRow =
        layout.compact &&
        layout.inputs.width <
            compactButtonCount * _ControlsLayout.buttonWidth + layout.timeWidth;
    final timeSlot = SizedBox(
      width: layout.timeWidth,
      height: layout.timeHeight,
      child: time,
    );
    final row = Row(
      key: ValueKey(
        layout.compact ? 'compact-control-row' : 'standard-control-row',
      ),
      children: layout.compact
          ? [
              if (showPlayInBar) ...transport,
              if (showNext)
                slot(_NextButton(session: session, commands: pageCommands)),
              if (!timeAboveRow) timeSlot,
              Expanded(
                child: _ScrollablePlayerTools(
                  children: [
                    if (layout.inputs.hasEpisodePicker) episodeButton,
                    ...qualityAndRate,
                  ],
                ),
              ),
              slot(
                GlassMediaButtonGroup(
                  items: [
                    danmakuToggleItem(),
                    if (composer != null)
                      glassMediaItem(
                        icon: composeExpanded
                            ? Icons.keyboard_hide
                            : Icons.edit_outlined,
                        label: composeExpanded ? '收起弹幕输入' : '发送弹幕',
                        onTap: onToggleComposer,
                      ),
                  ],
                ),
                _ControlsLayout.buttonWidth * (composer == null ? 1 : 2),
              ),
              slot(_moreOptions(context)),
              ...trailing,
            ]
          : [
              ...transport,
              if (showNext)
                slot(_NextButton(session: session, commands: pageCommands)),
              timeSlot,
              const SizedBox(width: 12),
              if (composer != null && layout.showInlineComposer)
                Expanded(
                  child: Align(
                    alignment: Alignment.center,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: layout.composerMinWidth,
                        maxWidth: math.max(420.0, layout.composerMinWidth),
                      ),
                      child: composer,
                    ),
                  ),
                )
              else
                const Spacer(),
              ...secondary,
              ...trailing,
            ],
    );
    final showExpandedComposer = layout.compact && composeExpanded;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (composer != null && !layout.showInlineComposer)
          ExcludeFocus(
            excluding: !showExpandedComposer,
            child: Offstage(
              offstage: !showExpandedComposer,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: composer,
              ),
            ),
          ),
        if (timeAboveRow)
          Align(alignment: Alignment.centerLeft, child: timeSlot),
        row,
      ],
    );
  }

  Widget _moreOptions(BuildContext context) => AppGlassMenu(
    onMenuChanged: onMenuChanged,
    semanticLabel: '更多播放选项',
    items: [
      PreferredSize(
        preferredSize: const Size(0, _VolumeSlider.height),
        child: _VolumeSlider(session: session),
      ),
      const GlassMenuDivider(),
      if (!session.isLive)
        GlassMenuItem(
          title: '定时关闭',
          icon: const Icon(Icons.timer_outlined, size: 20),
          onTap: () => unawaited(
            showPlaybackSleepTimerDialog(
              context,
              session,
              onMenuChanged: onMenuChanged,
            ),
          ),
        ),
      if (session.canListen)
        GlassMenuItem(
          title: '听视频',
          icon: const Icon(Icons.headphones_rounded, size: 20),
          onTap: () => unawaited(session.setAudioOnly(true)),
        ),
      if ((session.detail?.parts.length ?? 0) > 1)
        if (pageCommands case final commands?)
          GlassMenuItem(title: '上一分 P', onTap: commands.previousPart),
      for (final (tab, title) in const [
        (0, '播放配置'),
        (1, '弹幕配置'),
        (2, '字幕样式'),
        (3, '空降助手'),
      ])
        if (!(session.isLive && (tab == 1 || tab == 2 || tab == 3)) &&
            !(session.contentTarget is OfflinePlaybackTarget && tab == 3))
          GlassMenuItem(title: title, onTap: () => unawaited(onSettings(tab))),
      if (session.media case final media?) ...[
        if (session.isLive)
          GlassMenuItem(
            title: '直播流与线路',
            onTap: () => unawaited(
              showLiveStreamPicker(
                context,
                session: session,
                media: media,
                onMenuChanged: onMenuChanged,
              ),
            ),
          ),
        if (session.isLive || media.qualities.length > 1)
          const GlassMenuDivider(),
        if (session.isLive || media.qualities.length > 1)
          for (final quality in media.qualities)
            glassMenuChoice(
              context,
              title:
                  '清晰度 ${media.qualityLabels[quality] ?? playbackQualityLabel(quality)}',
              selected:
                  quality == media.quality &&
                  (!session.isLive || session.requestedQuality != 0),
              onTap: () {
                if (session.media == media) {
                  unawaited(session.changeQuality(quality));
                }
              },
            ),
        if (!session.isLive && media.audioTracks.isNotEmpty) ...[
          const GlassMenuDivider(),
          for (final option in media.audioTracks)
            glassMenuChoice(
              context,
              title: '音质 ${playbackAudioQualityLabel(option.quality)}',
              selected: option.quality == media.audioQuality,
              onTap: () {
                if (session.media == media) {
                  unawaited(session.changeAudioQuality(option.quality));
                }
              },
            ),
        ],
        if (session.isLive) ...[
          glassMenuChoice(
            context,
            title: '清晰度 自动',
            selected: session.requestedQuality == 0,
            onTap: () {
              if (session.media == media) unawaited(session.changeQuality(0));
            },
          ),
          const GlassMenuDivider(),
          for (var line = 0; line < media.video.urls.length; line++)
            glassMenuChoice(
              context,
              title: '直播线路 ${liveLineLabel(line)}',
              selected: line == session.liveLine,
              onTap: () {
                if (session.media == media) {
                  unawaited(session.changeLiveLine(line));
                }
              },
            ),
        ],
      ],
      if (session.subtitleTracks.isNotEmpty) ...[
        const GlassMenuDivider(),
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
      if (session.voiceTracks.isNotEmpty) ...[
        const GlassMenuDivider(),
        for (final voice in _voices)
          glassMenuChoice(
            context,
            title: '语音 ${playbackVoiceLabel(voice)}',
            selected: voice.key == session.selectedVoice.key,
            onTap: () => unawaited(session.changeVoice(voice)),
          ),
      ],
    ],
    triggerBuilder: (context, toggle) => IconButton(
      onPressed: toggle,
      tooltip: '更多播放选项',
      icon: const Icon(Icons.more_horiz, size: 20),
    ),
  );

  List<PlaybackVoice> get _voices => [
    const PlaybackVoice.original(),
    ...session.voiceTracks,
  ];
}

class _ScrollablePlayerTools extends StatefulWidget {
  const _ScrollablePlayerTools({required this.children});
  final List<Widget> children;

  @override
  State<_ScrollablePlayerTools> createState() => _ScrollablePlayerToolsState();
}

class _ScrollablePlayerToolsState extends State<_ScrollablePlayerTools> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Scrollbar(
      controller: _scroll,
      thumbVisibility: true,
      child: ScrollConfiguration(
        behavior: const SmoothScrollBehavior(horizontalMouseWheel: true),
        child: SingleChildScrollView(
          key: const ValueKey('small-window-tools'),
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(bottom: 4),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: widget.children,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 菜单内的音量滑块。
///
/// 玻璃菜单按行高排布，自定义行要自己报高度，因此这里给出固定 [height] 供
/// 调用方用 `PreferredSize` 标注，避免菜单按默认 44 估算后裁掉滑块。
class _VolumeSlider extends StatefulWidget {
  const _VolumeSlider({required this.session});

  static const double height = 88;

  final PlaybackSession session;

  @override
  State<_VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<_VolumeSlider> {
  double? _draft;
  int _dragRevision = 0;

  @override
  Widget build(BuildContext context) => PlaybackSnapshotBuilder(
    snapshots: widget.session.snapshots,
    select: (snapshot) => snapshot.volume,
    builder: (context, snapshot) {
      final volume = (_draft ?? snapshot.volume).clamp(0.0, 100.0);
      return SizedBox(
        width: 216,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('音量 ${volume.round()}%'),
            ),
            Semantics(
              label: '音量',
              child: Slider(
                key: const ValueKey('player-volume-slider'),
                value: volume,
                max: 100,
                semanticFormatterCallback: (value) => '${value.round()}%',
                onChangeStart: (_) => _dragRevision++,
                onChanged: (value) {
                  setState(() => _draft = value);
                  unawaited(widget.session.setVolume(value));
                },
                onChangeEnd: (value) async {
                  final revision = _dragRevision;
                  await widget.session.setVolume(value);
                  if (mounted && revision == _dragRevision) {
                    setState(() => _draft = null);
                  }
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}

typedef _ControlsLayoutInputs = ({
  double width,
  String durationLabel,
  String? qualityLabel,
  bool hasComposer,
  bool hasInfoToggle,
  bool hasOverlayToggle,
  bool hasSubtitles,
  bool hasVoices,
  bool hasNextButton,
  bool hasEpisodePicker,
  bool isLive,
  TextStyle textStyle,
  bool boldText,
  TextDirection textDirection,
  TextScaler textScaler,
});

// Match the actual labels and text scale so the editor shrinks before switching
// layouts, including long videos and optional quality/subtitle controls.
class _ControlsLayout {
  _ControlsLayout(this.inputs) {
    Size textSize(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: inputs.textStyle.merge(style)),
        textDirection: inputs.textDirection,
        textScaler: inputs.textScaler,
      )..layout();
      final result = painter.size;
      painter.dispose();
      return result;
    }

    double textWidth(String text, double size) =>
        textSize(text, TextStyle(fontSize: size)).width.ceilToDouble() + 2;
    final duration = inputs.durationLabel;
    final timeStyle = inputs.boldText
        ? _playerTimeStyle.copyWith(fontWeight: FontWeight.bold)
        : _playerTimeStyle;
    var timeSize = textSize(
      inputs.isLive ? '直播中' : '$duration / $duration',
      timeStyle,
    );
    if (!inputs.isLive) {
      // Digits can have different advances. Reserve room for wide elapsed
      // digits while keeping the duration and time format fixed.
      final digitPattern = RegExp('[0-9]');
      for (final digit in '0123456789'.split('')) {
        final elapsed = duration.replaceAll(digitPattern, digit);
        final size = textSize('$elapsed / $duration', timeStyle);
        timeSize = Size(
          math.max(timeSize.width, size.width),
          math.max(timeSize.height, size.height),
        );
      }
    }
    timeWidth = timeSize.width.ceilToDouble() + 2;
    timeHeight = timeSize.height.ceilToDouble();
    qualityWidth = switch (inputs.qualityLabel) {
      final label? => textWidth(label, 12) + 16,
      null => 0,
    };
    composerMinWidth = 200 * inputs.textScaler.scale(12) / 12;
    rateWidth = inputs.isLive ? 0 : textWidth('3.0x', 12) + 16;
    final controlsWidth =
        buttonWidth *
            (4 +
                (inputs.hasInfoToggle ? 1 : 0) +
                (inputs.hasOverlayToggle ? 1 : 0) +
                (inputs.isLive ? 1 : 0) +
                (inputs.hasNextButton ? 1 : 0) +
                (inputs.hasEpisodePicker ? 1 : 0) +
                (inputs.hasSubtitles ? 1 : 0) +
                (inputs.hasVoices ? 1 : 0)) +
        timeWidth +
        qualityWidth +
        rateWidth +
        12;
    showInlineComposer =
        inputs.hasComposer && inputs.width >= controlsWidth + composerMinWidth;
    compact =
        inputs.width <
        controlsWidth +
            (inputs.hasComposer && !showInlineComposer ? buttonWidth : 0);
  }
  final _ControlsLayoutInputs inputs;
  static const buttonWidth = 40.0;
  late final double timeWidth,
      timeHeight,
      qualityWidth,
      rateWidth,
      composerMinWidth;
  late final bool compact, showInlineComposer;
}

class _NextButton extends StatelessWidget {
  const _NextButton({required this.session, required this.commands});
  final PlaybackSession session;
  final PlaybackPageCommands? commands;

  @override
  Widget build(BuildContext context) {
    final enabled = commands?.hasNext == true && !session.isResolving;
    return GlassMediaButton(
      buttonKey: const ValueKey('player-next-episode'),
      tooltip: '下一集',
      icon: Icons.skip_next,
      iconColor: enabled ? Colors.white : Colors.white38,
      onPressed: enabled ? commands?.nextPart : null,
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.session,
    required this.snapshot,
    required this.onFocus,
    required this.shortcuts,
    this.prominent = false,
  });
  final PlaybackSession session;
  final PlaybackSnapshot snapshot;
  final VoidCallback onFocus;
  final bool prominent;
  final ShortcutSettings shortcuts;
  @override
  Widget build(BuildContext context) => GlassMediaButton(
    tooltip: session.error != null
        ? '重新加载'
        : snapshot.desiredPlaying
        ? shortcutHint(shortcuts, ShortcutAction.playPause, '暂停')
        : shortcutHint(shortcuts, ShortcutAction.playPause, '播放'),
    // The transport is the one control that may grow: it is the primary
    // action of the bar, so the prominent variant stays larger than the
    // 40 dp slots around it.
    size: prominent ? 48 : kGlassMediaItemSize,
    iconSize: prominent ? 26 : kGlassMediaItemIconSize,
    icon: session.error != null
        ? Icons.refresh
        : snapshot.desiredPlaying
        ? BiliIcons.pause
        : BiliIcons.play,
    onPressed: () {
      onFocus();
      unawaited(
        session.error != null ? session.retry() : session.togglePlaying(),
      );
    },
  );
}

class _LiveReloadButton extends StatelessWidget {
  const _LiveReloadButton({
    required this.session,
    required this.onFocus,
    this.prominent = false,
  });

  final PlaybackSession session;
  final VoidCallback onFocus;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final enabled = !session.isResolving && session.media != null;
    return GlassMediaButton(
      tooltip: '重新加载直播',
      size: prominent ? 48 : kGlassMediaItemSize,
      iconSize: prominent ? 26 : kGlassMediaItemIconSize,
      icon: Icons.refresh,
      iconColor: enabled ? Colors.white : Colors.white38,
      onPressed: enabled
          ? () {
              if (session.isResolving) return;
              onFocus();
              unawaited(session.retry());
            }
          : null,
    );
  }
}

extension on PlaybackSnapshot {
  // The last decoded video timestamp can precede the end of the audio track.
  Duration get _displayedProgressPosition =>
      phase == PlaybackPhase.ended && duration > Duration.zero
      ? duration
      : position;
}

/// Fullscreen player route.
///
/// Deliberately not a [RawDialogRoute]. That class wraps its page in a
/// [DisplayFeatureSubScreen], whose entire purpose is to confine a dialog to
/// the sub-screen on one side of the crease and to strip the display features
/// from the MediaQuery it publishes. On a half-folded panel that puts the whole
/// player into the upper panel — the one the crease was supposed to reserve for
/// the picture — and leaves the lower panel showing the page underneath, which
/// is why the deck ended up sharing the top half with the video.
///
/// The player is a full-window page, so it takes the plain popup route: the
/// same barrier, the same pop interception and the same transition, without a
/// sub-screen wrapper.
class _PlayerFullScreenRoute<T> extends PopupRoute<T> {
  _PlayerFullScreenRoute({
    required this.pageBuilder,
    required super.requestFocus,
    required this.barrierDismissible,
    required this.barrierLabel,
    required this.transitionDuration,
    required this.onPopRequested,
  });

  final RoutePageBuilder pageBuilder;

  @override
  final bool barrierDismissible;

  @override
  final String? barrierLabel;

  @override
  final Duration transitionDuration;

  final VoidCallback? onPopRequested;
  bool allowPop = false;

  @override
  Color? get barrierColor => const Color(0x80000000);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: pageBuilder(context, animation, secondaryAnimation),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(opacity: animation, child: child);

  @override
  bool didPop(T? result) {
    if (!allowPop && !willHandlePopInternally && onPopRequested != null) {
      // Imperative pop and system Back both restore mobile presentation first.
      onPopRequested?.call();
      return false;
    }
    return super.didPop(result);
  }
}

class _WindowFullScreenState {
  Object? owner;
  Future<void> commands = Future.value();
}

/// Places a card on the panel resting on the table.
///
/// Anchored to the bottom of the window so the keyboard never covers it, and
/// bounded by the room the lower panel actually has: a card taller than that
/// scrolls inside itself instead of growing across the bend.
class _LowerPanelComposer extends StatelessWidget {
  const _LowerPanelComposer({required this.child});

  /// Smallest card worth keeping inside the lower panel. Below this the panel is
  /// not a usable place for a composer at all and the window is used instead.
  static const _minPanelCardHeight = 120.0;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Live fold reading, not the one from open time: the user can unfold while
    // typing, and a card pinned to a crease that no longer exists would hang in
    // the middle of the screen. Without the hold this is just a bottom sheet.
    final fold = FoldStateScope.of(context);
    final panelBottom = fold.isLaptop ? fold.creaseBounds?.bottom : null;
    final keyboard = media.viewInsets.bottom;
    final lower = panelBottom == null
        ? media.size.height
        : media.size.height - panelBottom;
    // The card belongs to the panel that lies on the table: growing past the
    // bend would put half of it on the hinge, which is exactly what the split
    // layout exists to avoid. It is therefore bounded by the panel first, and
    // only a panel too small to hold any usable card borrows the window back —
    // still stopping short of the keyboard rather than off-screen.
    final panelRoom = lower - 24;
    final windowRoom = media.size.height - keyboard - 48;
    final maxHeight = panelRoom >= _minPanelCardHeight
        ? math.min(panelRoom, windowRoom)
        : math.max(_minPanelCardHeight, windowRoom);
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(
          left: 12 + media.padding.left,
          right: 12 + media.padding.right,
          bottom: keyboard + 12 + media.padding.bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
          child: child,
        ),
      ),
    );
  }
}

class _PlaybackViewers extends ConsumerWidget {
  const _PlaybackViewers({required this.request, required this.builder});
  final PlaybackViewerRequest? request;
  final Widget Function(String?) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = request;
    return builder(
      identity == null
          ? null
          : ref.watch(playbackViewersProvider(identity)).asData?.value,
    );
  }
}

PlaybackViewerRequest? _viewerRequest(PlaybackSession session) {
  final detail = session.detail;
  final part = session.part;
  if (session.contentTarget != null || detail == null || part == null) {
    return null;
  }
  return (
    video: detail.summary.id,
    cid: part.cid,
    epoch: session.sessionEpoch(),
  );
}

ThemeData _playerControlsTheme(BuildContext context) {
  final text = Theme.of(context).textTheme.bodyMedium;
  return ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    fontFamily: text?.fontFamily,
    fontFamilyFallback: text?.fontFamilyFallback,
  ).copyWith(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xffdf6589),
      brightness: Brightness.dark,
    ),
  );
}

class _PlayerRateButton extends StatelessWidget {
  const _PlayerRateButton({required this.session, required this.onMenuChanged});
  final PlaybackSession session;
  final ValueChanged<bool> onMenuChanged;

  @override
  Widget build(BuildContext context) => Theme(
    data: _playerControlsTheme(context),
    child: PlaybackSnapshotBuilder(
      snapshots: session.snapshots,
      select: (snapshot) => snapshot.rate,
      builder: (context, snapshot) => AppGlassMenu(
        onMenuChanged: onMenuChanged,
        menuWidth: 160,
        semanticLabel: '播放速度',
        items: [
          for (final rate in session.playbackRates)
            glassMenuChoice(
              context,
              title: '${rate}x',
              selected: rate == snapshot.rate,
              onTap: () => unawaited(session.setRate(rate)),
            ),
        ],
        // 触发器是当前倍速文字，和清晰度一样保持原来的 40dp 文字槽位。
        triggerBuilder: (context, toggle) => InkWell(
          onTap: toggle,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${snapshot.rate}x',
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _PlayerTopBar extends StatelessWidget {
  const _PlayerTopBar({
    required this.navigation,
    required this.onCast,
    required this.workspaceNavigationOverride,
    required this.onRestoreFeaturedBottomNavigation,
    required this.onOpenDetails,
    required this.smallWindow,
    required this.showSleepTimer,
    required this.onMenuChanged,
    required this.onMore,
    required this.fullScreen,
    required this.onExitFullScreen,
    required this.onNavigate,
    required this.viewers,
    required this.session,
    required this.onSettings,
  });
  final ValueListenable<PlaybackNavigation?> navigation;
  final bool? workspaceNavigationOverride;
  final VoidCallback? onRestoreFeaturedBottomNavigation;
  final VoidCallback? onOpenDetails;
  final bool smallWindow;
  final bool showSleepTimer;
  final ValueChanged<bool> onMenuChanged;
  final VoidCallback onMore, onCast;
  final bool fullScreen;
  final VoidCallback onExitFullScreen;
  final ValueChanged<VoidCallback> onNavigate;
  final String? viewers;
  final PlaybackSession session;
  final Future<void> Function(int) onSettings;

  Widget _action(
    String tooltip,
    IconData icon,
    VoidCallback onPressed, {
    Key? key,
  }) => SizedBox(
    width: _ControlsLayout.buttonWidth,
    height: 40,
    child: IconButton(
      key: key,
      tooltip: tooltip,
      color: Colors.white,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.black54, Colors.transparent],
      ),
    ),
    padding: const EdgeInsetsDirectional.only(top: 2, end: 6, bottom: 2),
    constraints: const BoxConstraints(minHeight: 52),
    child: SafeArea(
      top: fullScreen,
      left: fullScreen,
      right: fullScreen,
      bottom: false,
      child: ValueListenableBuilder<PlaybackNavigation?>(
        valueListenable: navigation,
        builder: (context, actions, _) {
          final showNavigation =
              actions != null &&
              (workspaceNavigationOverride ?? actions.showInPlayer);
          // Navigation is one job — leave the player, jump home, open the
          // details page — so it lives in one pill, the way iOS 26 groups
          // adjacent bar items instead of stacking separate glass circles.
          final navigationItems = <GlassButtonGroupItem>[
            if (onRestoreFeaturedBottomNavigation == null &&
                (showNavigation ||
                    (fullScreen &&
                        Theme.of(context).platform == TargetPlatform.iOS)))
              glassMediaItem(
                icon: Icons.arrow_back_rounded,
                label: '返回',
                onTap: fullScreen
                    ? onExitFullScreen
                    : () {
                        if (actions != null) onNavigate(actions.onBack);
                      },
              ),
            if (showNavigation)
              glassMediaItem(
                icon: Icons.home_outlined,
                label: '回到主页',
                onTap: () => onNavigate(actions.onHome),
              ),
            if (onOpenDetails case final openDetails?)
              glassMediaItem(
                icon: Icons.article_outlined,
                label: '进入视频详情',
                onTap: () => onNavigate(openDetails),
              ),
          ];
          // "Watch it another way": in-app mini window, cast, audio only.
          final mini = MiniPlayerActions.maybeOf(context);
          final watchItems = <GlassButtonGroupItem>[
            if (mini != null)
              glassMediaItem(
                icon: Icons.picture_in_picture_alt_rounded,
                label: '迷你小窗',
                onTap: mini.onEnter,
              ),
            if (castRequestFor(session) != null)
              glassMediaItem(
                icon: Icons.cast_rounded,
                label: '投屏',
                onTap: () =>
                    unawaited(showCastingDialogForSession(context, session)),
              ),
            if (session.canListen)
              glassMediaItem(
                icon: Icons.headphones_rounded,
                label: '听视频',
                onTap: () => unawaited(session.setAudioOnly(true)),
              ),
          ];
          // The three panels behind the same settings sheet.
          final configItems = <GlassButtonGroupItem>[
            if (!smallWindow)
              glassMediaItem(
                icon: Icons.tune,
                label: '弹幕配置',
                onTap: () => unawaited(onSettings(1)),
              ),
            if (!smallWindow && !session.isLive)
              glassMediaItem(
                icon: Icons.text_fields,
                label: '字幕样式',
                onTap: () => unawaited(onSettings(2)),
              ),
            glassMediaItem(
              icon: BiliIcons.settings,
              label: '播放配置',
              onTap: () => unawaited(onSettings(0)),
            ),
          ];
          final showPin = mini != null && mini.window.hasDesktopWindow;
          final showSleep = showSleepTimer && !session.isLive;
          final leading = <Widget>[
            if (navigationItems.isNotEmpty)
              GlassMediaButtonGroup(items: navigationItems),
          ];
          final buttons = <Widget>[
            if (watchItems.isNotEmpty) ...[
              GlassMediaButtonGroup(items: watchItems),
              const SizedBox(width: 6),
            ],
            if (showPin) ...[
              ValueListenableBuilder<bool>(
                valueListenable: mini.window.alwaysOnTop,
                builder: (context, pinned, _) => _action(
                  pinned ? '取消置顶' : '置顶',
                  pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  () => unawaited(mini.window.setAlwaysOnTop(!pinned)),
                ),
              ),
              const SizedBox(width: 6),
            ],
            if (showSleep) ...[
              SizedBox(
                width: _ControlsLayout.buttonWidth,
                height: 40,
                child: ListeningSleepTimerButton(
                  session: session,
                  compact: true,
                  videoOverlay: true,
                  onMenuChanged: onMenuChanged,
                ),
              ),
              const SizedBox(width: 6),
            ],
            GlassMediaButtonGroup(items: configItems),
            if (smallWindow) ...[
              const SizedBox(width: 6),
              _action('更多播放选项', Icons.more_horiz, onMore),
            ],
          ];
          return LayoutBuilder(
            builder: (context, constraints) {
              final navigationWidth =
                  navigationItems.length * _ControlsLayout.buttonWidth;
              // A group of N items is exactly N slots wide; the extra 24 covers
              // the gaps this row now needs between pills.
              final toolSlots =
                  watchItems.length +
                  configItems.length +
                  (showPin ? 1 : 0) +
                  (showSleep ? 1 : 0) +
                  (smallWindow ? 1 : 0);
              final toolsWidth = (constraints.maxWidth - navigationWidth).clamp(
                0.0,
                toolSlots * _ControlsLayout.buttonWidth + 24,
              );
              return Row(
                children: [
                  ...leading,
                  if (viewers != null)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          '$viewers 人正在看',
                          key: const ValueKey('player-online-viewers'),
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  SizedBox(
                    width: toolsWidth,
                    child: _ScrollablePlayerTools(children: buttons),
                  ),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}
