import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/ui/app_dialog.dart';
import '../application/casting_controller.dart';
import '../application/playback_session.dart';
import '../domain/casting.dart';
import '../../../shared/ui/app_alert_dialog.dart';

Future<void> showCastingDialog(
  BuildContext context,
  CastingController controller,
) => showAppDialog<void>(
  context: context,
  builder: (context) => CastingDialog(
    controller: controller,
    onConnected: () {
      if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    },
  ),
);

// Session-based entry kept for callers that do not own a CastingController.
Future<void> showCastingDialogForSession(
  BuildContext context,
  PlaybackSession session,
) => showAppDialog<void>(
  context: context,
  builder: (_) => _CastingHost(session: session),
);

class _CastingHost extends ConsumerStatefulWidget {
  const _CastingHost({required this.session});
  final PlaybackSession session;
  @override
  ConsumerState<_CastingHost> createState() => _CastingHostState();
}

class _CastingHostState extends ConsumerState<_CastingHost> {
  CastingController? _controller;
  @override
  void initState() {
    super.initState();
    final session = widget.session;
    final request = castRequestFor(session);
    if (request == null) return;
    final generation = session.sourceGeneration;
    final epoch = session.sessionEpoch();
    _controller = CastingController(
      request: request,
      title: session.title,
      mediaRepository: ref.read(castMediaRepositoryProvider),
      deviceRepository: ref.read(castDeviceRepositoryFactoryProvider)(),
      source: session,
      isCurrent: () =>
          session.sourceGeneration == generation &&
          session.sessionEpoch() == epoch &&
          castRequestFor(session) != null,
      pauseLocal: session.pause,
      trackLifetime: ref.read(castLifetimeTrackerProvider),
    );
    unawaited(_controller!.search());
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_controller) {
    final controller? => CastingDialog(controller: controller),
    null => AppAlertDialog(
      title: const Text('投屏'),
      content: const Text('当前内容暂不支持投屏'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  };
}

class CastingDialog extends StatelessWidget {
  const CastingDialog({super.key, required this.controller, this.onConnected});
  final CastingController controller;
  final VoidCallback? onConnected;

  Future<void> _connect(CastDevice device) async {
    await controller.connect(device);
    if (!controller.invalidated && controller.selected?.id == device.id) {
      onConnected?.call();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final devices = controller.devices;
      final selected = controller.selected;
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                child: Row(
                  children: [
                    Icon(Icons.cast_rounded, color: colors.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '投屏',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '重新搜索',
                      onPressed: controller.searching || controller.invalidated
                          ? null
                          : controller.search,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (controller.searching || controller.busy)
                const LinearProgressIndicator(minHeight: 2),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '请让电视与本机连接同一局域网，并打开电视的 DLNA 投屏功能。',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        controller.searching ? '正在搜索设备…' : '可用设备',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      if (devices.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            controller.searching
                                ? '正在寻找附近的电视或播放器'
                                : '未发现设备，可检查电视投屏开关后重新搜索',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ),
                      for (final device in devices)
                        Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Icon(
                              Icons.tv_rounded,
                              color: selected?.id == device.id
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                            ),
                            title: Text(device.name),
                            subtitle: Text(device.controlUri.host),
                            trailing: selected?.id == device.id
                                ? Icon(
                                    Icons.check_circle_rounded,
                                    color: colors.primary,
                                  )
                                : const Icon(Icons.chevron_right_rounded),
                            enabled:
                                !controller.busy && !controller.invalidated,
                            onTap: () => unawaited(_connect(device)),
                          ),
                        ),
                      if (controller.message case final message?)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            message,
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Text(
                        '连接成功后，本机暂停，可在播放器内控制电视。',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
