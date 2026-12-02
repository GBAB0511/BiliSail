import 'package:bilisail/core/platform/vibration_manager.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('bilisail/haptics');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void answerWith(Object? payload) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async => payload);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null),
    );
  }

  test('原生回执映射为对应路径与时长', () async {
    answerWith({'performedPath': 'richTap', 'durationMs': 20});

    final result = await VibrationManager.instance.performClick();

    expect(result.path, HapticPath.richTap);
    expect(result.durationMs, 20);
    expect(result.isDegraded, isFalse);
  });

  test('跳过原因与降级路径都会标记为 degraded', () async {
    answerWith({'performedPath': 'skipped', 'reason': 'noVibrator'});
    final skipped = await VibrationManager.instance.performConfirm();
    expect(skipped.path, HapticPath.skipped);
    expect(skipped.reason, 'noVibrator');
    expect(skipped.isDegraded, isTrue);

    answerWith({'performedPath': 'oneShotFallback', 'durationMs': 12});
    final fallback = await VibrationManager.instance.performLongPress();
    expect(fallback.path, HapticPath.oneShotFallback);
    expect(fallback.isDegraded, isTrue);
  });

  test('非法本地参数不经过通道直接返回原因', () async {
    final result = await VibrationManager.instance.performPattern(
      timings: const [0, 20, 40],
      amplitudes: const [200],
    );

    expect(result.path, HapticPath.skipped);
    expect(result.reason, 'invalidAmplitudes');
  });

  test('滚轮走 wheel 方法，振幅按每个振动段一个值上送', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          return {'performedPath': 'miHaptic', 'durationMs': 252};
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null),
    );

    final wheel = await VibrationManager.instance.performWheel();
    expect(calls.single.method, 'wheel');
    expect(wheel.path, HapticPath.miHaptic);
    expect(wheel.durationMs, 252);

    // 半长的振幅数组是约定的一部分：等长展开由原生负责，这里不能被本地校验拦下。
    await VibrationManager.instance.performPattern(
      timings: const [0, 12, 55, 8],
      amplitudes: const [250, 140],
    );
    final arguments = calls.last.arguments as Map;
    expect(calls.last.method, 'pattern');
    expect(arguments['timings'], [0, 12, 55, 8]);
    expect(arguments['amplitudes'], [250, 140]);
  });

  test('原生处理器缺失时不抛异常', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);

    final result = await VibrationManager.instance.cancel();

    expect(result.path, HapticPath.skipped);
    expect(result.reason, 'noNativeHandler');
  });
}
