import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'mobile_screen_wake_lock.dart';
import 'player_contract.dart';
import 'video_composition.dart';
import 'video_output.dart';

/// How long the surface holds a size while its container keeps resizing.
///
/// Collapsing the information tabs animates the player height over many
/// consecutive frames. For a portrait source that height swing is large, and
/// each intermediate layout re-runs media-kit's `FittedBox`, resampling the
/// decoded texture on the GPU. Waiting for the burst to settle collapses it
/// into a single resize and removes the portrait-only flicker.
const _sizeSettleDuration = Duration(milliseconds: 90);

/// Smallest size change, in physical pixels, worth relaying to the output.
/// Sub-pixel jitter from a scroll or toolbar animation is ignored.
const _minimumPhysicalDelta = 2.0;

/// Keeps presentation independent of the native player and its controller.
final class VideoSurface extends StatefulWidget {
  const VideoSurface({
    super.key,
    required this.engine,
    this.paintScale = 1,
    this.keepScreenOn = false,
  }) : output = null,
       assert(paintScale > 0 && paintScale < double.infinity);

  const VideoSurface.output({
    super.key,
    required VideoOutput this.output,
    this.paintScale = 1,
  }) : engine = null,
       keepScreenOn = false,
       assert(paintScale > 0 && paintScale < double.infinity);

  final PlayerEngine? engine;
  final VideoOutput? output;

  /// Maximum ancestor paint scale, which layout constraints do not include.
  /// Reserve these pixels so a scaled surface does not magnify a small texture.
  final double paintScale;

  /// Keeps Android and iOS awake while this foreground video is playing.
  final bool keepScreenOn;

  @override
  State<VideoSurface> createState() => _VideoSurfaceState();
}

final class _VideoSurfaceState extends State<VideoSurface> {
  final Object _owner = Object();
  VideoOutput? _output;

  /// The size currently given to the child surface. Held across a resize burst
  /// so the decoded texture is not resampled on every intermediate frame.
  Size? _presentedSize;
  double _presentedDpr = 1;
  Timer? _settleTimer;
  StreamSubscription<PlaybackSnapshot>? _wakeLockSubscription;

  static VideoOutput? _resolve(VideoSurface widget) {
    if (widget.output case final output?) return output;
    if (widget.engine case VideoOutputSource source) return source.videoOutput;
    return null;
  }

  @override
  void initState() {
    super.initState();
    _output = _resolve(widget);
    _output?.attach(_owner);
    _watchWakeLock();
  }

  @override
  void didUpdateWidget(VideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    final output = _resolve(widget);
    final outputChanged = !identical(_output, output);
    if (outputChanged) {
      _output?.detach(_owner);
      _output = output;
      _presentedSize = null;
      _settleTimer?.cancel();
      _settleTimer = null;
      _output?.attach(_owner);
    }
    if (oldWidget.keepScreenOn != widget.keepScreenOn ||
        !identical(oldWidget.engine, widget.engine) ||
        outputChanged) {
      _watchWakeLock();
    }
  }

  void _watchWakeLock() {
    _stopWatchingWakeLock();
    final engine = widget.engine;
    if (!widget.keepScreenOn ||
        !MobileScreenWakeLock.isSupported ||
        engine == null ||
        _output == null) {
      return;
    }
    _wakeLockSubscription = engine.snapshots.listen(_updateWakeLock);
    _updateWakeLock(engine.currentSnapshot);
  }

  void _updateWakeLock(PlaybackSnapshot snapshot) {
    final playing = switch (snapshot.phase) {
      PlaybackPhase.opening ||
      PlaybackPhase.playing ||
      PlaybackPhase.buffering => snapshot.desiredPlaying,
      _ => false,
    };
    MobileScreenWakeLock.instance.update(_owner, playing: playing);
  }

  void _stopWatchingWakeLock() {
    final subscription = _wakeLockSubscription;
    if (subscription == null) return;
    _wakeLockSubscription = null;
    unawaited(subscription.cancel());
    MobileScreenWakeLock.instance.update(_owner, playing: false);
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _settleTimer = null;
    _stopWatchingWakeLock();
    _output?.detach(_owner);
    super.dispose();
  }

  /// Debounces the target size. The first layout applies at once; every later
  /// burst waits for the container to settle before the child is resized.
  void _scheduleResize(double width, double height, double dpr) {
    final presented = _presentedSize;
    final output = _output;
    if (output == null) return;
    if (presented == null) {
      _presentedSize = Size(width, height);
      _presentedDpr = dpr;
      output.updateViewport(
        _owner,
        logicalWidth: width,
        logicalHeight: height,
        devicePixelRatio: dpr,
      );
      return;
    }
    // A DPI change relocates every physical pixel even at the same logical
    // size, so it must re-apply. Otherwise ignore a change smaller than a
    // couple of physical pixels: that is layout jitter, not a visible resize.
    final deltaX = (width - presented.width) * dpr;
    final deltaY = (height - presented.height) * dpr;
    if (dpr == _presentedDpr &&
        math.sqrt(deltaX * deltaX + deltaY * deltaY) < _minimumPhysicalDelta) {
      return;
    }
    _settleTimer?.cancel();
    final targetOutput = output;
    _settleTimer = Timer(_sizeSettleDuration, () {
      _settleTimer = null;
      if (!mounted || !identical(_output, targetOutput)) return;
      setState(() {
        _presentedSize = Size(width, height);
        _presentedDpr = dpr;
      });
      output.updateViewport(
        _owner,
        logicalWidth: width,
        logicalHeight: height,
        devicePixelRatio: dpr,
      );
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final output = _output;
      final width = constraints.maxWidth * widget.paintScale;
      final height = constraints.maxHeight * widget.paintScale;
      if (output != null &&
          width.isFinite &&
          height.isFinite &&
          width > 0 &&
          height > 0) {
        final dpr = View.of(context).devicePixelRatio;
        _scheduleResize(width, height, dpr);
      }
      final size = _presentedSize;
      final child = output == null
          ? const ColoredBox(color: Color(0xFF000000))
          : VideoCompositionScope.of(context)
                .buildVideoSurface(context, output);
      // Center a held size so a container that is still animating only shows a
      // letterbox instead of resampling the texture on every intermediate frame.
      if (size == null) return child;
      return Align(
        alignment: Alignment.center,
        child: SizedBox(
          width: size.width / widget.paintScale,
          height: size.height / widget.paintScale,
          child: child,
        ),
      );
    },
  );
}
