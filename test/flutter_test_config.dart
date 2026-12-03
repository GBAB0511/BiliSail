import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shared bootstrap for every test file.
///
/// Widget tests have no native side, so an unmocked platform channel never
/// replies — the message stays queued in the channel buffers and every macOS
/// widget test that reaches the native focus snapshot burns its two second
/// timeout and then fails on the pending timer.
///
/// The snapshot channel therefore answers `null` ("no native window snapshot")
/// whenever a test has not installed its own handler for it. The production
/// code already treats a null snapshot as "stay unknown and keep listening for
/// the Flutter focus events". The hook rides on `allMessagesHandler` because
/// the per-channel mock map is cleared by tests that install and remove their
/// own handler, which would silently drop a plain config mock.
Future<void> testExecutable(Future<void> Function() tests) async {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const snapshotChannel = MethodChannel('bilisail/application_window');
  final messenger = binding.defaultBinaryMessenger;
  final delegate = messenger.delegate;
  messenger.allMessagesHandler = (channel, handler, message) {
    if (channel == snapshotChannel.name && handler == null) {
      return Future.value(
        const StandardMethodCodec().encodeSuccessEnvelope(null),
      );
    }
    if (handler != null) return handler(message);
    return delegate.send(channel, message);
  };
  await tests();
}
