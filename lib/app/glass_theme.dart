import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../features/settings/domain/app_settings.dart';

/// 应用范围内唯一的液态玻璃配置入口。
///
/// 所有参数都来自 `liquid_glass_widgets` 自带的预设或作用域能力，不在这里
/// 复刻材质数值。三档强度只决定「用哪一档库能力」，不决定样式细节：
///
/// * [full] —— iOS 26 预设 + 库的自适应质量上限，设备跑不动时逐级降级。
/// * [subtle] —— 库的 minimal 主题，无自定义着色器，只保留模糊与色调。
/// * [off] —— 锁定 minimal 并强制 Reduce Transparency，外壳改用普通材质导航。
///
/// 三档共用同一棵作用域树，切换时只更新参数，不重建页面子树。无障碍信号由
/// 库的作用域读取系统设置；Reduce Motion 始终来自系统，不受强度档位影响。
extension GlassIntensityScope on GlassIntensityPreference {
  Widget scope({required Widget child}) {
    final theme = switch (this) {
      GlassIntensityPreference.full => const GlassThemeData.ios26(),
      GlassIntensityPreference.subtle ||
      GlassIntensityPreference.off => const GlassThemeData.minimal(),
    };
    final locked = this != GlassIntensityPreference.full;
    return GlassTheme(
      data: theme,
      child: GlassAdaptiveScope(
        minQuality: GlassQuality.minimal,
        maxQuality: locked ? GlassQuality.minimal : GlassQuality.premium,
        // 锁定的档位给出明确的起点，避免等待基准测试时先闪一帧完整材质。
        initialQuality: locked ? GlassQuality.minimal : null,
        allowStepUp: !locked,
        child: GlassAccessibilityScope(
          // 关闭档位强制磨砂降级；其余档位保留系统设置。
          reduceTransparency: this == GlassIntensityPreference.off
              ? true
              : null,
          child: child,
        ),
      ),
    );
  }
}
