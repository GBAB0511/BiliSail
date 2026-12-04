# Liquid Glass 设计语言（全局规范）

日期：2026-12-04。状态：约束性规范。后续所有 UI 新增与修改按本文执行；与单轮界面方案冲突时，以本文的优先级和材质边界为准。

项目整体视觉接近 iOS Liquid Glass，材质由 `liquid_glass_widgets` 提供。本文不重复库的 API 文档，只约定「在哪里用、用到什么程度、如何验收」。

## 1. 定位与优先级

以通透、轻盈、层次、环境融合和细腻动态反馈为主要气质。玻璃服务于层级、空间关系与交互反馈，不用于展示效果本身。

设计决策优先级，从高到低：

1. 内容可读性与核心功能正确性。
2. 交互体验与操作效率。
3. 整体视觉协调性。
4. Liquid Glass 材质表现与动态效果。
5. 装饰性细节。

任何一处玻璃效果若损害可读性、性能、适配性或操作效率，应当弱化或放弃，而不是为维持风格强行保留。**保持 Liquid Glass 的整体气质，不拘泥于它的具体实现形式**；不要把一切都做成玻璃。

## 2. 材质边界：交互层用玻璃，内容层克制

| 区域 | 材质取向 | 说明 |
| --- | --- | --- |
| 底部／侧边导航、标签栏 | 玻璃 | 官方 `GlassScaffold` + `GlassTabBar.bottom` 槽位 |
| 悬浮操作组、播放控件 | 玻璃 | `GlassMediaButton` / `GlassToolGroup` 等本地封装 |
| 菜单、弹出层、底部 sheet | 玻璃 | `GlassMenu` / `GlassModalSheet` |
| 对话框、通知条 | 玻璃 | `app_alert_dialog`、`app_notice` 内的 `GlassContainer` |
| 局部状态标签（时长、清晰度、未读、角标） | 轻量玻璃或半透明纯色 | 面积小，可用材质；也可只用色调差 |
| 视频封面 | 不玻璃 | 必须完整、清晰，不被材质覆盖 |
| 标题、作者、播放量等文本容器 | 不玻璃 | 普通 Widget + 克制的排版层级 |
| 信息流卡片外框 | 不玻璃 | 用留白、间距、轻微明度差建立层次 |
| 整页背景、大面积滚动内容 | 不玻璃 | 避免全屏模糊 |
| 输入框、编辑器正文 | 默认不玻璃 | 仅外围工具栏可用 |

判断标准：**玻璃承载「浮在内容之上的操作」，不承载「内容本身」**。

## 3. 唯一配置入口

- 依赖：`liquid_glass_widgets: ^1.25.0`（根 `pubspec.yaml`）。
- 全应用唯一材质入口是 `lib/app/glass_theme.dart` 的 `GlassIntensityScope`，三档：
  - `full`：`GlassThemeData.ios26()` + `GlassAdaptiveScope` 自适应质量上限，跑不动时逐级降级。
  - `subtle`：`GlassThemeData.minimal()`，无自定义着色器，只保留模糊与色调。
  - `off`：锁定 `minimal` 并强制 Reduce Transparency，外壳退回普通材质导航。
- 三档共用同一棵作用域树，切换只更新参数，不重建页面子树。Reduce Motion 始终来自系统，不受档位影响。
- 禁止在页面里另建 `GlassTheme`／`GlassThemeData`，也禁止把模糊半径、色调、边缘高光等数值抄进业务代码；需要新样式先确认库里是否已有预设。
- 深浅主题跟随现有主题解析，例如 `shell.dart` 里的 `LiquidGlassSettings.ios26Dark` / `ios26Light` 选择，不在组件内部自行判断亮度。

## 4. 组件与本地封装

官方组件当前已在用：`GlassScaffold`、`GlassTabBar`(`.bottom`)/`GlassTab`/`GlassTabBarExtraButton`、`GlassMenu`(`MenuItem`/`MenuDivider`/`MenuRoute`/`MenuController`)、`GlassModalSheet`/`GlassSheetDetent`、`GlassIconButton`/`GlassButtonGroup`、`GlassContainer`、`GlassSettings`。

本地封装（新增代码优先复用，不要另起一套）：

| 封装 | 位置 | 用途 |
| --- | --- | --- |
| `GlassMediaButton` / `GlassMediaButtonGroup` / `GlassToolGroup` | `lib/shared/ui/glass_media_button.dart` | 播放与控制条按钮，统一尺寸和图标档位 |
| `AppGlassMenu` | `lib/shared/ui/app_glass_menu.dart` | 应用菜单入口与路由 |
| `GlassContainer` 用法 | `lib/shared/ui/app_alert_dialog.dart`、`app_notice.dart`、`app_menu.dart` | 浮层内容面，唯一直接使用 `GlassContainer` 的三处 |

不强行套用玻璃：不适合玻璃化的内容组件允许使用普通 Flutter Widget。若第三方组件存在视觉或性能问题，先评估现有实现，再考虑局部封装或原生绘制，不整页重写。

## 5. 信息流卡片

- 内容优先。封面完整清晰，标题、作者、播放量采用清晰克制的排版，不使用厚边框、模糊背景和阴影包裹整卡。
- 允许在时长角标、状态标签、浮动操作入口等局部使用轻量玻璃。
- 卡片与页面背景通过留白、间距和轻微材质差异建立层次，而非明显卡片边框。
- 当前 `lib/features/feed/presentation/home_feed_cards.dart` 只在卡片菜单处使用玻璃，这个边界保持不变；新增悬停/预览反馈时不得给整卡加材质。

## 6. 悬浮层与底部导航检查项

- 材质是否真正融入页面背景，而不是一块突兀的矩形底。
- 圆角、裁剪区域、模糊范围、透明度、边缘高光是否协调一致。
- 与底部安全区、键盘避让的关系是否自然。
- 滚动、键盘弹出、页面切换、全屏进出时是否出现残影、闪烁、裁剪错误或背景错位。
- 绘制区域是否精确，避免不必要的全屏模糊和重复 `BackdropFilter`。

## 7. 性能与降级

- 控制同屏玻璃层数量；滚动列表内不逐项添加玻璃容器。
- 玻璃层不覆盖视频 surface、动图和高频刷新区域（进度条拖动区需单独确认重绘成本）。
- 三档强度都必须可用：`subtle` 不得出现只剩纯色块的分层错误，`off` 不得出现空白面或错位。
- 系统开启减少动画时，不保留液态动效，只保留静态材质或纯色替代。

## 8. 交付检查

- 浅色与深色主题下分别确认对比度、可读性、封面辨识度。
- `full` / `subtle` / `off` 三档 + 减少动画 + 大字体各走一遍关键页面。
- Windows、Android、macOS 上确认底部导航、菜单、sheet、播放控制的滚动与切换表现。
- 构建通过只说明可编译；材质观感、残影与手感需在运行构建上确认并记录边界。

## 9. 常见反模式

- 给每张信息流卡片套玻璃容器或边框，导致内容被材质削弱。
- 在页面里自建材质常量，产生多套互不一致的模糊与高光。
- 为「更玻璃」而在整页铺 `BackdropFilter`，滚动时掉帧。
- 用玻璃覆盖封面或标题以换取视觉统一。
- 关闭档位下仍保留玻璃留白或阴影，出现空洞块。
- 只在亮色主题验证，深色下边缘高光与分隔线失效。
