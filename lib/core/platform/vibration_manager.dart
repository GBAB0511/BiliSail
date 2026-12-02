import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 一次振动请求最终由哪条路径执行，与原生回传的 `performedPath` 同名。
enum HapticPath {
  richTap('richTap'),
  miHaptic('miHaptic'),
  predefined('predefined'),
  waveform('waveform'),
  oneShotFallback('oneShotFallback'),
  canceled('canceled'),
  skipped('skipped');

  const HapticPath(this.wireName);

  /// 通道里使用的字符串，改动时与 HapticHandler.kt 同步。
  final String wireName;

  static HapticPath? fromWireName(Object? value) => switch (value) {
    'richTap' => HapticPath.richTap,
    'miHaptic' => HapticPath.miHaptic,
    'predefined' => HapticPath.predefined,
    'waveform' => HapticPath.waveform,
    'oneShotFallback' => HapticPath.oneShotFallback,
    'canceled' => HapticPath.canceled,
    'skipped' => HapticPath.skipped,
    _ => null,
  };
}

/// 一次振动请求的回执。
///
/// 业务侧可以忽略返回值；调试页借助它确认降级链走到了哪一级。
final class HapticResult {
  const HapticResult({required this.path, this.reason, this.durationMs});

  /// [reason] 说明为什么没有执行，例如 `noVibrator`、`notAndroid`。
  const HapticResult.skipped(this.reason)
    : path = HapticPath.skipped,
      durationMs = null;

  final HapticPath path;

  /// [reason] 通常在 [HapticPath.skipped] 时说明为什么没执行，例如 `noVibrator`、
  /// `notAndroid`、`waveformRejected`；成功但降级时也会带上提示，例如振幅被
  /// 设备丢弃时的 `amplitudeDropped`。
  final String? reason;

  /// 效果的名义时长，仅用于调试展示；实际手感由系统决定。
  final int? durationMs;

  /// 降级或无振动发生时需要在调试界面上醒目标注。
  bool get isDegraded =>
      path == HapticPath.oneShotFallback || path == HapticPath.skipped;
}

/// 应用内所有振动反馈的唯一入口。
///
/// 业务代码只调用这里的语义方法，不直接使用 [HapticFeedback]、振动插件或通道，
/// 这样 Android 端可以在原生一处决定走 RichTap、MiHaptic 还是标准
/// VibrationEffect，其他平台也保有确定的退化行为。
///
/// 所有方法都返回回执且不抛异常：设备没有马达、系统触感总开关关闭、处于省电
/// 模式、原生实现缺失或调用失败时，回执是 [HapticPath.skipped]，界面不会振。
/// 调用方不要把动画、音效或业务状态建立在"一定会有触感"的假设上。
final class VibrationManager {
  VibrationManager._();

  static final VibrationManager instance = VibrationManager._();

  /// 排查触感问题时的临时开关；发布构建保持关闭，避免日志刷屏。
  static bool debugLogging = false;

  /// 通道名、方法名与参数结构和 HapticHandler.kt 一一对应，改动时两侧同步。
  static const MethodChannel _channel = MethodChannel('bilisail/haptics');

  static bool get _usesNativeChannel =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get _hasSystemHaptics =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// 轻点反馈：列表项、按钮、开关这类即时交互。
  ///
  /// 通常放在 `onTap` 或 `onPressed` 的开头；滚动、输入法联动这类高频路径
  /// 不要调用，避免密集请求把马达占满。
  Future<HapticResult> performClick() => _perform(_HapticSemantic.click);

  /// 确认反馈：收藏、点赞、投币、提交成功等需要强调"已完成"的动作。
  Future<HapticResult> performConfirm() => _perform(_HapticSemantic.confirm);

  /// 长按反馈：进入多选、拖拽排序、唤出菜单等由长按触发的手势。
  Future<HapticResult> performLongPress() =>
      _perform(_HapticSemantic.longPress);

  /// 滚轮/刻度反馈：两端各一记清脆的点，中间一段绵密的滑动感。
  ///
  /// 适合"滚到顶/到底"这类有明确起点终点的滚动收束；持续滚动的高频刻度
  /// 不要每帧调它，一次手势只发一次。设备不支持或系统关闭触感时静默跳过。
  Future<HapticResult> performWheel() => _perform(_HapticSemantic.wheel);

  /// 自定义节奏。
  ///
  /// [timings] 沿用 Android 波形约定：从静默段开始，按毫秒交替静默与振动。
  /// 例如 `[0, 20, 60, 30]` 表示立即振 20ms、停 60ms、再振 30ms。
  ///
  /// [amplitudes] 为每个振动段指定 0–255 的强度，长度须为 `timings.length / 2`
  /// （每个振动段一个值，不要与 timings 对齐）；原生侧会展开成平台要求的等长
  /// 数组，设备不支持振幅控制时会退回纯时序波形。`repeat` 为 -1 表示不循环，
  /// 否则表示从第几个片段开始循环，循环效果必须用 [cancel] 停止。
  Future<HapticResult> performPattern({
    required List<int> timings,
    List<int>? amplitudes,
    int repeat = -1,
  }) async {
    if (timings.isEmpty || timings.any((segment) => segment < 0)) {
      _log('pattern ignored: timings must be non-empty milliseconds');
      return const HapticResult.skipped('invalidTimings');
    }
    final strengths = (amplitudes == null || amplitudes.isEmpty)
        ? null
        : amplitudes;
    if (strengths != null &&
        (timings.length.isOdd || strengths.length != timings.length ~/ 2)) {
      _log('pattern ignored: amplitudes must pair with vibration segments');
      return const HapticResult.skipped('invalidAmplitudes');
    }
    if (!_usesNativeChannel) {
      // 其他平台没有等价的波形接口，用一次系统触感代替整段节奏。
      if (_hasSystemHaptics) await HapticFeedback.vibrate();
      return const HapticResult.skipped('notAndroid');
    }
    return _invoke('pattern', {
      'timings': timings,
      'amplitudes': strengths,
      'repeat': repeat,
    });
  }

  /// 停止仍在播放的自定义节奏；[performClick] 这类短效果无需调用。
  Future<HapticResult> cancel() async {
    if (!_usesNativeChannel) return const HapticResult.skipped('notAndroid');
    return _invoke('cancel');
  }

  Future<HapticResult> _perform(_HapticSemantic semantic) async {
    if (_usesNativeChannel) return _invoke(semantic.method);
    if (!_hasSystemHaptics) {
      return const HapticResult.skipped('notAndroid');
    }
    // iOS 会真实触发系统触感，但没有可回执的降级链，按非 Android 统一报告。
    await _systemFeedback(semantic);
    return const HapticResult.skipped('notAndroid');
  }

  Future<void> _systemFeedback(_HapticSemantic semantic) => switch (semantic) {
    _HapticSemantic.click => HapticFeedback.selectionClick(),
    _HapticSemantic.confirm => HapticFeedback.mediumImpact(),
    _HapticSemantic.longPress => HapticFeedback.heavyImpact(),
    // iOS 没有可编排的波形，整段滚轮退化成一次轻选触感。
    _HapticSemantic.wheel => HapticFeedback.selectionClick(),
  };

  Future<HapticResult> _invoke(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      final payload = await _channel.invokeMethod<Object?>(method, arguments);
      return _resultFrom(payload);
    } on MissingPluginException {
      // 原生处理器未注册（例如升级过程中残留的旧引擎），没有可用的振动实现。
      _log('$method unavailable: native handler missing');
      return const HapticResult.skipped('noNativeHandler');
    } on PlatformException catch (error) {
      _log('$method rejected: ${error.code}');
      return HapticResult.skipped(error.code);
    }
  }

  static HapticResult _resultFrom(Object? payload) {
    if (payload is! Map) return const HapticResult.skipped('invalidResponse');
    final duration = payload['durationMs'];
    final reason = payload['reason'];
    return HapticResult(
      path:
          HapticPath.fromWireName(payload['performedPath']) ??
          HapticPath.skipped,
      reason: reason is String ? reason : null,
      durationMs: duration is num ? duration.toInt() : null,
    );
  }

  static void _log(String message) {
    if (debugLogging) debugPrint('VibrationManager: $message');
  }
}

enum _HapticSemantic {
  click('click'),
  confirm('confirm'),
  longPress('longPress'),
  wheel('wheel');

  const _HapticSemantic(this.method);

  /// 与 HapticHandler.kt 的 `when (call.method)` 分支一一对应。
  final String method;
}
