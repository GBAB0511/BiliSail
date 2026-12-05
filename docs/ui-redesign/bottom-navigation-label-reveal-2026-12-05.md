# 底部导航文字显隐动画（Soft Spring Morph）

日期：2026-12-05。状态：已实现并通过静态分析。对应 `lib/app/workspace_bottom_navigation.dart`、`lib/app/shell.dart`、`lib/shared/ui/scroll_top_scope.dart`。

## 1. 行为

窄屏底部导航在两种形态之间连续过渡：

- 列表停在顶部：图标 + 文字，胶囊高度按 1.566 倍项宽关系反推。
- 列表离开顶部：文字淡出并下移 3.6px，胶囊收缩为纯图标，图标回到胶囊几何中心。
- 回到顶部：胶囊先开缝，文字随后上浮出现。

导航整体不滑出屏幕；宽屏侧栏与三档玻璃强度机制不变。

## 2. 旧实现为什么显得机械

旧版是一条 `TweenAnimationBuilder` 进度同时驱动高度、宽度、文字透明度与占位：

1. **完全同步**。高度、宽度、文字共用同一条曲线同一个时间轴，三个维度没有相位差，观感就是整体等比缩放，缺少「胶囊先动、文字后走」的层次。
2. **双重缓动**。`TweenAnimationBuilder` 的 `curve` 已经是 `easeInOutCubic`，代码里又手动 `easeInOutCubic.transform(t)` 一次；两次 S 形曲线叠加后中段过平，起步和收尾都迟钝。
3. **文字是被裁掉的，不是退场的**。`Opacity + Align(heightFactor) + ClipRect` 让可见度与占位共用一条进度，标签在 50% 处是一半高度被裁掉、一半透明度的文字，观感生硬。
4. **图标跟着缩放**。`iconSize = barHeight * 0.44` 随胶囊变化，从 20.3 缩到 16.8（约 17%）；外层 `BottomBarTabItem` 还套了 `FittedBox(fit: scaleDown)`，内容一旦超高会再整体缩小一次，紧凑态图标明显变小。
5. **没有速度**。补间到点即停，中途反向等于重新开始，快速来回滚动时缺少惯性。

## 3. 新编排

三条 `AnimationController`，各司其职：

| 控制器 | 驱动 | 物理 |
| --- | --- | --- |
| `_morph` | 胶囊高度、标签占位、图标位置补偿 | 刚度 320、阻尼 34（阻尼比 ≈0.95） |
| `_width` | 项宽与胶囊宽度 | 刚度 220、阻尼 29.4（临界阻尼），比高度晚约 80ms 收敛 |
| `_label` | 标签透明度与纵向位移 | 进入 240ms `easeOutCubic`（延后 60ms），退出 180ms `easeInOutCubic` |

关键点：

- **速度连续**。目标变化时用 `SpringSimulation(spring, controller.value, target, controller.velocity)` 重建模拟再 `animateWith`，控制器从当前位置和当前速度继续，中途反向不会跳帧或重放。
- **只在目标真的翻转时启动**。`_handleScrollSignal` 先比较目标，相同直接返回；连续滚动事件不会反复重建动画。
- **相位差**。宽度的刚度更低，胶囊是「先长高、随后展开」，收缩时「先合拢、随后收窄」，幅度控制在百毫秒级，不产生回弹（临界阻尼，过冲约 0）。
- **收尾平稳**。阻尼比 0.95 的过冲约 0.02%，肉眼不可见；弹簧的指数衰减本身带出自然的减速尾巴，替代了补间硬停。

### 3.1 标签：先淡出、后让位

```dart
final reveal = 1 - morph;                        // 弹簧驱动的可用空间
final occupancy = math.max(reveal, labelAlpha);  // 占位取两者较大值
```

- 收起：`labelAlpha` 先走完（180ms），占位不低于它，文字不会被提前挤走；文字消失后胶囊再走完剩余行程。
- 展开：`reveal` 立刻上升（胶囊开缝），`labelAlpha` 延后 60ms 才启动，形成「先有空间、后浮现」的次序。
- 位移：`dy = (1 - alpha) * 3.6`，隐藏时朝图标方向下落，展开时向上归位。

### 3.2 图标：不缩放，只挪位置

图标尺寸固定为 `labeledHeight * 0.44`（不再乘当前胶囊高度），两种形态下是同一个尺寸。位置由占位算出：

```dart
final groupHeight = iconSize + (gap + labelHeight) * occupancy;
final groupTop = (itemHeight - groupHeight) / 2;
```

`occupancy` 归零时 `groupTop` 正好把图标放到胶囊正中，展开时整组（图标 + 文字）一起居中，图标只发生 2–3px 的纵向位移。

导航项不再用 `Column + Align(heightFactor)` 裁剪文字，而是 `Stack` + 两个显式 `Positioned`：文字永远按完整字形绘制，不会被父级裁掉一半，也不依赖 `FittedBox` 缩放。

### 3.3 选中指示器

指示器位置由 `GlassTabBar` 自己的弹簧（`VelocitySpringBuilder` + `IndicatorJellyBuilder`）驱动，宽度来自本组件的项宽、高度来自 `barHeight`，三者同源：

- `indicatorExpansion` 用 `barHeight * 0.09` 等比内缩；
- `indicatorBorderRadius` 恒为 `(barHeight * 0.82) / 2`，两种形态下都是胶囊；
- 形变过程不重建 `TabIndicator` 的选择状态，不会位置突变或裁剪。

### 3.4 与第三方组件的边界

核查 `liquid_glass_widgets 1.25.0` 源码后确认：

- `TabBarBottomLayout` 用 `Positioned(width, height)` 放置胶囊与指示器，**没有** `AnimatedContainer`/`AnimatedSize` 之类的尺寸隐式动画；
- `BottomBarTabItem` 里唯一的 `AnimatedContainer` 只服务于 `tab.glowColor`（本项目未使用）；
- 指示器的位置/果冻由库内弹簧负责，本组件只提供尺寸与索引，不存在双重动画。

## 4. 关键代码

### 4.1 弹簧驱动与反向

```dart
static const _heightSpring = SpringDescription(
  mass: 1,
  stiffness: 320,
  damping: 34,
);
static const _widthSpring = SpringDescription(
  mass: 1,
  stiffness: 220,
  damping: 29.4,
);

void _drive(
  AnimationController controller,
  double target,
  SpringDescription spring,
) {
  controller.animateWith(
    SpringSimulation(spring, controller.value, target, controller.velocity),
  );
}
```

### 4.2 两种形态的编排

```dart
void _applyTarget({required bool animate}) {
  final morphTarget = _compactTarget ? 1.0 : 0.0;
  final labelTarget = _compactTarget ? 0.0 : 1.0;
  _labelDelay?.cancel();

  if (!animate || _reduceMotion) {
    _morph.stop();
    _width.stop();
    _label.stop();
    _morph.value = morphTarget;
    _width.value = morphTarget;
    _label.value = labelTarget;
    return;
  }

  _drive(_morph, morphTarget, _heightSpring);
  _drive(_width, morphTarget, _widthSpring);

  if (_compactTarget) {
    _label.animateTo(
      0,
      duration: _labelOutDuration,
      curve: Curves.easeInOutCubic,
    );
    return;
  }
  _labelDelay = Timer(_labelInDelay, () {
    if (!mounted || _compactTarget) return;
    _label.animateTo(
      1,
      duration: _labelInDuration,
      curve: Curves.easeOutCubic,
    );
  });
}
```

### 4.3 项内布局

```dart
final labelHeight = labelFontSize * 1.1;
final groupHeight = iconSize + (_iconLabelGap + labelHeight) * occupancy;
final groupTop = (itemHeight - groupHeight) / 2;
final labelTop = groupTop + iconSize + _iconLabelGap + (1 - alpha) * _labelShift;

return SizedBox(
  key: key,
  width: itemWidth,
  height: itemHeight,
  child: Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
        left: 0,
        right: 0,
        top: groupTop,
        child: Center(child: Icon(icon, size: iconSize, color: color)),
      ),
      if (alpha > 0.001)
        Positioned(
          left: 0,
          right: 0,
          top: labelTop,
          child: Opacity(
            opacity: alpha,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              textAlign: TextAlign.center,
              overflow: TextOverflow.clip,
              textScaler:
                  MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
              style: TextStyle(
                fontSize: labelFontSize,
                height: 1.1,
                fontWeight: FontWeight.w500,
                color: color,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
    ],
  ),
);
```

## 5. 参数

| 参数 | 值 | 说明 |
| --- | --- | --- |
| 高度刚度 / 阻尼 | 320 / 34 | 阻尼比 ≈0.95，约 300ms 收敛 |
| 宽度刚度 / 阻尼 | 220 / 29.4 | 临界阻尼，比高度晚约 80ms |
| 标签退出 | 180ms `easeInOutCubic` | 立即开始 |
| 标签进入 | 240ms `easeOutCubic` | 延后 60ms |
| 标签位移 | 3.6px | 隐藏时朝图标方向 |
| 图标尺寸 | `labeledHeight * 0.44` | 不随形变缩放 |
| 项宽比 | 1.566 / 2.0 | 带文字 / 纯图标 |
| 圆按钮、间隙、边距 | 1.0H / 0.35H / 0.42H | 与旧版一致 |
| 字号 | `labeledHeight * 0.24`，钳 10–13 | 与旧版带文字形态一致 |

## 6. 降级

| 场景 | 行为 |
| --- | --- |
| 玻璃强度 `off` | 同一条 `_morph` 驱动普通 `Material` 导航的高度（60→52），标签同样淡出/位移，无第二套时长 |
| Reduce Motion | `didChangeDependencies` 检测到后直接落到目标，`animateWith` 不再启动 |
| 动画中被系统暂停 | `TickerMode` 关闭时控制器静默，恢复后由弹簧自然落到目标 |
| 文字缩放 | `textScaler` 上限 1.15，标签不变形、不溢出 |
| 宽度不足 | 项宽按 `availableForTabs / tabCount` 取小值，避免 `FittedBox` 二次缩放 |

## 7. 验收

1. 顶部向下滚动：文字先淡出并向下 3.6px，胶囊随后收缩、图标归中，收尾无弹跳。
2. 快速回顶：胶囊先开缝，文字上浮出现，宽度比高度稍晚到位。
3. 动画中途反向：从当前速度和位置继续，不跳帧、不重播。
4. 连续快速上下滑动：只翻转一次目标，不叠加动画。
5. 切换 Tab 再返回：状态不污染，指示器宽度与项宽同步。
6. `full` / `subtle` / `off` 三档分别检查，`off` 也有连贯的高度变化。
7. Reduce Motion 下即时切换。
8. 窄屏、1.3 倍字号、底部安全区不溢出。
