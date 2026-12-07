# 测试与 Actions 清理记录（2026-12-08）

本轮按「只保留 Release 构建所需」的目标清理测试内容、Actions 配置与 tool 冗余脚本。删除 112 个文件，保留 `.github/workflows/{ci,release,android-release}.yml` 与 113 个 tool 文件。

## 一、已删除内容

| 类别 | 数量 | 说明 |
| --- | --- | --- |
| `tool/test-*`、`tool/test_*.py`、`test-*.cjs`、`test-*.sh` | 76 | 检查脚本与打包脚本的自检用例，仅被旧 Lint 阶段调用 |
| `tool/native_tests/` | 12 | C／C++／Swift／Obj-C 原生测试源码，仅被上述自检脚本编译 |
| `tool/validation/test_*.py` | 4 | 探针数据的单元测试 |
| `tool/fixtures/` | 2 | macOS smoke 与 TLS 测试夹具 |
| `packages/bili_mux/tool/` | 3 | `build-test-ffprobe.sh`、`test-apple-framework.sh`、`create-fixtures.ps1` |
| `android/app/src/test/` | 1 | `Eac3SampleProbeTest.kt` 单元测试 |
| 非 release 工作流 | 4 | `apple-native.yml`、`apple-playback.yml`、`linux-playback.yml`、`readme-downloads.yml` |
| 孤儿脚本 | 2 | `tool/update-readme-downloads.cjs`（对应工作流已删）、`tool/prepare_ios_audio_service.py`（无任何引用） |

例外保留：`tool/test-windows-installer-packages.ps1`。它虽以 `test-` 命名，但被 `build-release.ps1` 直接调用，是 Windows MSI／EXE 产物的打包校验步骤，删除会中断 Windows 打包。

## 二、Actions 现状

| 工作流 | 触发 | 作用 |
| --- | --- | --- |
| `ci.yml` | `workflow_dispatch`、被调用 | 纯 Release 构建引擎：`prepare`（版本与平台矩阵）、`native-mux`（准备 mux 组件并写缓存）、`build`（各平台打包，调用 `build-release.ps1`）。已移除 `lint`、`root-tests`、`package-tests`、`check` 四个作业，`build` 依赖改为 `[prepare, native-mux]`。 |
| `release.yml` | 手动 | 多平台发布：可选五个平台，复用同提交同版本的 CI 产物补建缺失目标，创建 draft + prerelease。 |
| `android-release.yml` | 推送到 `main`／`master`、手动 | Android arm64 APK → 正式 Release → 邮件通知。复用 `ci.yml` 且只启用 Android。 |

保留的复合 Action：`restore-flutter`（恢复固定 Flutter SDK 与 Pub 缓存）、`save-ci-cache`（受控写缓存）、`restore-mux`（恢复并校验 mux 原生产物）。

`ci.yml` 不再响应分支 push 与 PR，避免与 `android-release.yml` 重复跑全平台构建；代价是提交时不再自动跑格式与分析门禁，需本地执行 `tool/check.ps1`。

## 三、tool 目录保留清单

### Release 构建必需（改动会影响打包，勿删）

| 文件 | 作用 |
| --- | --- |
| `build-release.ps1` | 各平台打包主入口，按 `-Target` 分派 Android／Windows／macOS／iOS／Linux |
| `build-stage.ps1` | 构建阶段计时与耗时上报 |
| `build-dependency-command.ps1` | 依赖下载失败重试包装（识别 429／5xx／连接错误） |
| `build-download-mux.ps1` | 按目标构建或复用 bili_mux 原生组件 |
| `mux-source.ps1`、`mux-cache.ps1`、`ci-mux-cache.ps1` | mux 源码归档、缓存标识与缓存清理 |
| `windows-mux-toolchain.ps1`、`windows-mux-toolchains.json` | Windows mux 编译器固定工具链版本 |
| `android-version.ps1`、`android-signing.ps1`、`android-media-notification.ps1` | Android versionCode 换算、keystore 签名、媒体通知资源校验 |
| `windows-installers.ps1`、`windows-installer-artwork.ps1`、`windows-installer-native.ps1`、`windows-runtime.ps1` | MSIX／MSI／EXE 打包、图标资源、原生运行时 |
| `windows-architecture.ps1`、`windows-msix-identity.ps1` | PE 架构校验、MSIX 标识校验 |
| `macos-release-validation.ps1`、`macos-smoke-worker.ps1`、`macos_crash_diagnostics.py` | macOS 包签名／权限／首帧校验与崩溃诊断 |
| `ios-package-validation.ps1`、`ios-sideload.py` | iOS IPA 布局、SDK、bundle 校验与重签名辅助 |
| `package-linux.sh`、`linux-appimage.sh`、`linux-downloads.sh`、`linux-package-validation.py`、`linux-runtime-validation.sh`、`linux-webview.py`、`linux-apt-mirrors.py`、`setup-linux-build.sh` | Linux AppImage／Flatpak 打包、依赖安装、运行期校验 |
| `prepare-media-kit-apple.py`、`media_kit_sources.py`、`media-kit-apple-pods.rb` | Apple 端 media-kit 补丁应用与 Podfile 校验 |
| `media-kit-desktop.cmake`、`media-kit-patches/*.patch` | Linux／Windows CMake 集成与 media-kit 源码补丁 |
| `prepare-sqlite-assets.py`、`prepare-windows-media-assets.ps1`、`collect-build-diagnostics.ps1` | SQLite 资产、Windows 媒体资产准备、失败诊断收集 |
| `setup-flutter-stable.ps1` | 按 `.flutter-version` 安装固定 Flutter SDK |

### 工作流与发布编排

| 文件 | 作用 |
| --- | --- |
| `ci-build-plan.ps1` | 由平台开关生成版本与构建矩阵 |
| `ci-trigger.cjs` | push／PR 去重判断（当前仅作为调用入口的兜底） |
| `ci-cache-policy.cjs` | 缓存写入权限判定与过期清理 |
| `release-ci-reuse.cjs` | Release 复用既有 CI 产物、下载与校验 |
| `bump_release_version.py` | 发布后自增 pubspec 版本并提交 |

### 本地开发与手动诊断（不影响 Release）

| 文件 | 作用 |
| --- | --- |
| `check.ps1` | 本地格式 + 静态分析入口，已去掉全部测试阶段 |
| `build-android-development.ps1`、`android-development.ps1` | 生成本地开发测试包 `dev.bilisail.bilisail.test` |
| `scale_app_icon.ps1`、`generate_app_icons.py`、`generate_debug_badges.py`、`check_app_icons.py` | 应用图标与角标生成、校验 |
| `audio_normalization_smoke.dart`、`content_smoke.dart`、`comment_media_smoke.dart`、`pgc_danmaku_smoke.dart`、`dynamic_interactions_probe.dart`、`dynamic_schema_probe.dart`、`benchmark_recommendation_filter.dart` | 手动冒烟与性能探针，需手动运行，不参与构建 |
| `dolby-vision-fixtures.ps1` | 生成 Dolby Vision 校验用样本 |
| `windows-system-media-command.ps1` | 手动发送 Windows 系统媒体控制命令 |
| `test-windows-installer-packages.ps1` | Windows 安装包产物校验（构建流程调用） |
| `validation/`（45 个） | Android／Apple／Windows／Linux 手动探针与汇总脚本，不参与构建 |

## 四、validation 目录报错文件（已处理）

`tool/validation` 中原有 9 个文件在 IDE 与全仓分析里报错，均源于 2026-12-04 删除测试基建后缺失的依赖，或应用 API 变更。这 9 个文件都不被 `lib/`、CMake、Gradle 或任何工作流引用，因此**不影响 APK／安装包构建，也不影响应用运行**；确认无引用后按「能删就删」处理如下。

| 文件 | 报错原因 | 处理 |
| --- | --- | --- |
| `mini_player_preview.dart` | 导入已删除的 `test/support/input_test_app.dart`、`test/support/system_media_playback_fixture.dart` | 已删除 |
| `narrow_primary_switch_profile.dart` | 导入已删除的 `test/support/primary_switch_app.dart` | 已删除 |
| `dolby_vision_driver.dart` | 依赖已移除的 `flutter_driver`、`integration_test` | 已删除 |
| `high_energy_driver.dart` | 同上，另有 `VMServiceFlutterDriver` 未定义 | 已删除 |
| `video_startup_driver.dart` | 同上 | 已删除 |
| `mini_player_driver.dart` | 依赖 `integration_test`，`integrationDriver` 未定义 | 已删除 |
| `primary_switch_driver.dart` | 同上 | 已删除 |
| `seek_synchronization_driver.dart` | 同上 | 已删除 |
| `scroll_to_top_profile.dart` | 探针仍按旧签名传 `onRefresh`，而 `PagedScrollViewport` 已移除该参数 | **保留并修复**：删掉该参数 |

删除的 8 个文件都是死路：只 import 已移除的开发依赖或已删除的 `test/support/*`，且没有任何文件反向引用它们。删除后 `tool/` 与 `lib/` 中不存在任何对 `flutter_driver`／`integration_test`／`test/support/` 的引用。

`scroll_to_top_profile.dart` 不同——它不依赖测试基建，258 行的离线性能探针本身仍有效，只有一处过时命名参数。删掉参数后 `flutter analyze tool/validation` 返回 `No issues found!`。

历史文档中仍保留这些探针当时的运行命令（如 `narrow-video-card-navigation-results-2026-10-30.md`、`high-energy-progress.md`、`scroll-to-top-performance-2026-10-31.md`），属当时快照，不再可执行。

## 五、后续建议

1. `tool/validation` 现已无分析错误，无需在 `analysis_options.yaml` 加 `exclude`。后续若新增探针依赖测试基建，应改为在 `tool/validation` 内自包含，不要再引 `test/support/`。
2. `ci.yml` 不再跑格式与静态分析，建议提交前本地执行 `.\tool\check.ps1`，否则错误只会在打包阶段暴露。
3. Android 自动发布首次真实运行仍待 GitHub 上验证；`release.yml` 的多平台产物复用逻辑未在本轮改动，行为不变。
