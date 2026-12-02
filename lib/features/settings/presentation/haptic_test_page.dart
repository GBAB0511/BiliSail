/// debug-only 调试页面，用于感受效果和排查降级链，release 构建不包含。
///
/// 只允许被路由里 `if (kDebugMode)` 的分支引用；不要加进静态路由表、设置页或
/// 任何业务代码，否则整页及其辅助逻辑都会重新进入 release 产物。
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/vibration_manager.dart';

class HapticTestPage extends StatefulWidget {
  const HapticTestPage({super.key});

  @override
  State<HapticTestPage> createState() => _HapticTestPageState();
}

class _HapticTestPageState extends State<HapticTestPage> {
  static const _logLimit = 50;

  final _timings = TextEditingController(text: '0, 30, 60, 40');
  final _amplitudes = TextEditingController();
  final _repeat = TextEditingController(text: '-1');
  final _entries = <_HapticLogEntry>[];
  Map<String, Object?>? _device;
  String? _deviceError;
  String? _patternError;
  HapticResult? _lastResult;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDevice());
  }

  @override
  void dispose() {
    _timings.dispose();
    _amplitudes.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _loadDevice() async {
    final info = await _HapticsDiagnostics.read();
    if (!mounted) return;
    setState(() {
      _device = info;
      _deviceError = info == null ? '当前构建没有提供设备探测（仅 Android 调试包）' : null;
    });
  }

  Future<void> _run(
    String method,
    Future<HapticResult> Function() action,
  ) async {
    final result = await action();
    if (!mounted) return;
    setState(() {
      _lastResult = result;
      _entries.insert(0, _HapticLogEntry(DateTime.now(), method, result));
      if (_entries.length > _logLimit) _entries.removeLast();
    });
  }

  void _playPattern() {
    final timings = _parseSegments(_timings.text);
    if (timings == null ||
        timings.isEmpty ||
        timings.any((value) => value < 0)) {
      setState(() => _patternError = 'timings 需要逗号分隔的非负毫秒数，例如 0, 30, 60, 40');
      return;
    }
    final amplitudes = _parseSegments(_amplitudes.text);
    if (amplitudes != null &&
        amplitudes.any((value) => value < 0 || value > 255)) {
      setState(() => _patternError = 'amplitudes 取值范围为 0–255');
      return;
    }
    if (amplitudes != null &&
        (timings.length.isOdd || amplitudes.length != timings.length ~/ 2)) {
      setState(() => _patternError = 'amplitudes 每个振动段一个值，长度应为 timings 的一半');
      return;
    }
    final repeat = int.tryParse(_repeat.text.trim());
    if (repeat == null || repeat < -1) {
      setState(() => _patternError = 'repeat 需要 -1 或非负整数');
      return;
    }
    setState(() => _patternError = null);
    unawaited(
      _run(
        'performPattern',
        () => VibrationManager.instance.performPattern(
          timings: timings,
          amplitudes: amplitudes,
          repeat: repeat,
        ),
      ),
    );
  }

  /// 与原生 WHEEL_TIMINGS / WHEEL_AMPLITUDES 同一组参数。
  ///
  /// 留着它才能把"手写波形"和"内置滚轮语义"放在同一台机器上对比，手感差异
  /// 才说明问题出在波形本身还是厂商引擎那一级。
  void _fillWheelRecipe() {
    _timings.text = '0, 12, 55, 8, 14, 8, 14, 8, 14, 8, 14, 8, 14, 8, 55, 12';
    _amplitudes.text = '250, 140, 170, 140, 175, 145, 165, 250';
    _repeat.text = '-1';
    setState(() => _patternError = null);
  }

  /// 空输入返回 null，非法片段返回 null；两者在调用处合并提示。
  List<int>? _parseSegments(String raw) {
    if (raw.trim().isEmpty) return null;
    final values = <int>[];
    for (final part in raw.split(',')) {
      final value = int.tryParse(part.trim());
      if (value == null) return null;
      values.add(value);
    }
    return values;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('振动测试')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _section(
            '设备信息',
            trailing: IconButton(
              tooltip: '重新读取',
              onPressed: () => unawaited(_loadDevice()),
              icon: const Icon(Icons.refresh, size: 20),
            ),
            children: [_deviceBody(colors)],
          ),
          _section(
            '语义化方法',
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _action(
                    'performClick',
                    () => VibrationManager.instance.performClick(),
                  ),
                  _action(
                    'performConfirm',
                    () => VibrationManager.instance.performConfirm(),
                  ),
                  _action(
                    'performLongPress',
                    () => VibrationManager.instance.performLongPress(),
                  ),
                  _action(
                    'performWheel',
                    () => VibrationManager.instance.performWheel(),
                  ),
                  _action('cancel', () => VibrationManager.instance.cancel()),
                ],
              ),
              if (_lastResult case final result?) ...[
                const SizedBox(height: 12),
                _resultBanner(result, colors),
              ],
            ],
          ),
          _section(
            '自定义波形',
            children: [
              _field(_timings, 'timings（毫秒，逗号分隔）', '0, 30, 60, 40'),
              const SizedBox(height: 8),
              _field(_amplitudes, 'amplitudes（可选，0–255）', '留空表示纯时序'),
              const SizedBox(height: 8),
              _field(_repeat, 'repeat（-1 不循环，0 从头循环）', '-1'),
              if (_patternError case final message?) ...[
                const SizedBox(height: 8),
                Text(
                  message,
                  style: TextStyle(color: colors.error, fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonal(
                    onPressed: _playPattern,
                    child: const Text('执行'),
                  ),
                  OutlinedButton(
                    onPressed: () => unawaited(
                      _run('cancel', () => VibrationManager.instance.cancel()),
                    ),
                    child: const Text('停止'),
                  ),
                  TextButton(
                    onPressed: _fillWheelRecipe,
                    child: const Text('填入滚轮配方'),
                  ),
                ],
              ),
            ],
          ),
          _section(
            '调用日志',
            trailing: TextButton(
              onPressed: _entries.isEmpty
                  ? null
                  : () => setState(() => _entries.clear()),
              child: const Text('清空'),
            ),
            children: [
              if (_entries.isEmpty)
                Text(
                  '还没有调用记录',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
                )
              else
                for (final entry in _entries) _logRow(entry, colors),
            ],
          ),
        ],
      ),
    );
  }

  Widget _section(
    String title, {
    Widget? trailing,
    required List<Widget> children,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _deviceBody(ColorScheme colors) {
    final error = _deviceError;
    if (error != null) {
      return Text(error, style: TextStyle(color: colors.error, fontSize: 13));
    }
    final device = _device;
    if (device == null) {
      return Text(
        '读取中…',
        style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
      );
    }
    return Column(
      children: [
        _infoRow('厂商', device['manufacturer']),
        _infoRow('机型', device['model']),
        _infoRow('Android 版本', device['release']),
        _infoRow('SDK 级别', device['sdkInt']),
        _infoRow('hasVibrator()', device['hasVibrator']),
        _infoRow('hasAmplitudeControl()', device['hasAmplitudeControl']),
        _infoRow('RichTap 可用', device['richTap']),
        _infoRow('MiHaptic 可用', device['miHaptic']),
        _infoRow('省电模式', device['powerSaveMode']),
        _infoRow('系统触感开关', device['touchFeedbackEnabled']),
      ],
    );
  }

  Widget _infoRow(String label, Object? value) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 160,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Text(switch (value) {
              null => '—',
              final bool flag => flag ? '是' : '否',
              final other => '$other',
            }, style: TextStyle(fontSize: 13, color: colors.onSurface)),
          ),
        ],
      ),
    );
  }

  Widget _action(String label, Future<HapticResult> Function() action) {
    return FilledButton.tonal(
      onPressed: () => unawaited(_run(label, action)),
      child: Text(label),
    );
  }

  Widget _resultBanner(HapticResult result, ColorScheme colors) {
    final (background, foreground) = switch (result.path) {
      HapticPath.skipped => (colors.errorContainer, colors.onErrorContainer),
      HapticPath.oneShotFallback => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      _ => (colors.primaryContainer, colors.onPrimaryContainer),
    };
    final detail = _describeResult(result);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '最近结果  $detail',
        style: TextStyle(fontSize: 13, color: foreground),
      ),
    );
  }

  /// `路径 · 原因 · 时长`，调试页上统一的结果描述。
  String _describeResult(HapticResult result) => [
    result.path.wireName,
    ?result.reason,
    ?_durationLabel(result.durationMs),
  ].join(' · ');

  String? _durationLabel(int? durationMs) =>
      durationMs == null ? null : '${durationMs}ms';

  Widget _logRow(_HapticLogEntry entry, ColorScheme colors) {
    final result = entry.result;
    final tone = switch (result.path) {
      HapticPath.skipped => colors.error,
      HapticPath.oneShotFallback => colors.tertiary,
      _ => colors.onSurfaceVariant,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              entry.timeLabel,
              style: TextStyle(
                fontSize: 11,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.method,
                  style: TextStyle(fontSize: 12, color: colors.onSurface),
                ),
                Text(
                  _describeResult(result),
                  style: TextStyle(
                    fontSize: 12,
                    color: tone,
                    fontWeight: result.isDegraded ? FontWeight.w600 : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(TextEditingController controller, String label, String hint) {
    return TextField(
      controller: controller,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    );
  }
}

final class _HapticLogEntry {
  _HapticLogEntry(this.time, this.method, this.result);

  final DateTime time;
  final String method;
  final HapticResult result;

  String get timeLabel {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}'
        '.${time.millisecond.toString().padLeft(3, '0')}';
  }
}

final class _HapticsDiagnostics {
  static const _channel = MethodChannel('bilisail/haptics');

  /// release 包不会注册 diagnostics，返回 null 由页面显示为不可用。
  static Future<Map<String, Object?>?> read() async {
    try {
      final payload = await _channel.invokeMethod<Object?>('diagnostics');
      if (payload is! Map) return null;
      return payload.map((key, value) => MapEntry('$key', value));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
