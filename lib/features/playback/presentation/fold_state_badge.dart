import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/platform/fold_state_manager.dart';
import '../../../core/platform/fold_state_service.dart';

/// Always-on readout of the panel and hinge angle the platform reports.
///
/// This is a diagnostic surface, not part of the fold layout: it stays visible
/// whatever else the player is doing, so a screenshot is enough to tell what
/// the device actually claimed at that moment.
class FoldStateBadge extends StatefulWidget {
  const FoldStateBadge({super.key, this.service, this.showMetrics = true});

  /// Injectable for tests; production reads the platform channel.
  final FoldStateService? service;

  /// Second line with the raw window measurements behind the panel name.
  final bool showMetrics;

  @override
  State<FoldStateBadge> createState() => _FoldStateBadgeState();
}

class _FoldStateBadgeState extends State<FoldStateBadge> {
  late final FoldStateService _service =
      widget.service ?? FoldStateService.instance;
  StreamSubscription<FoldState>? _subscription;
  FoldState _state = FoldState.unknown;

  @override
  void initState() {
    super.initState();
    _state = _service.last;
    _subscription = _service.changes.listen((state) {
      if (!mounted || state == _state) return;
      setState(() => _state = state);
    });
    // The stream's first event can lag behind the first frame; a direct read
    // fills the label immediately instead of showing 未知 for a moment.
    unawaited(
      _service.read().then((state) {
        if (!mounted || state == _state) return;
        setState(() => _state = state);
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // The merged reading, not just the raw sensor: after a rotation the
    // posture and the crease direction are what tell the merged story apart
    // from the platform's re-derived one.
    final fold = FoldStateScope.of(context);
    final metrics = widget.showMetrics
        ? '${fold.postureLabel} · 折痕${fold.creaseLabel} · '
              '${_state.widthDp.round()}×${_state.heightDp.round()}dp · '
              '显示 ${_state.displayId}'
              '${_state.hasHingeSensor ? '' : ' · 无铰链传感器'}'
        : null;
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.only(top: media.padding.top + 6),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xb3000000),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _state.label,
                    key: const ValueKey('fold-state-label'),
                    maxLines: 1,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (metrics != null)
                    Text(
                      metrics,
                      key: const ValueKey('fold-state-metrics'),
                      maxLines: 1,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 9,
                        height: 1.3,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
