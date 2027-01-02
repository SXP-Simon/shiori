# Shiori 仓库工作约定

Before changing UI, read the [development guide](docs/ui.zh-CN.md). All reusable UI belongs in [shiori-ui](https://github.com/umbrae-lab/shiori-ui). Use its public barrel, add missing controls there first and pin an accessible Git commit here. Run the UI checks below.

## 修改界面前先读

**组件统一由 [Shiori UI](https://github.com/umbrae-lab/shiori-ui) 提供。** 先看 [UI 开发规范](docs/ui.zh-CN.md) 和 [组件目录](https://github.com/umbrae-lab/shiori-ui/blob/main/README.zh-CN.md)。在应用里只通过 `package:shiori_ui/shiori_ui.dart` 引用公开接口。

- 先查现有组件、变体和主题。缺能力时在 `shiori-ui` 扩展或实现，补上示例、测试和公共导出，再在这里接入。不要在页面私有类里复制组件、手写视觉样式、直接调用其他控件库，或用别名隐藏违规调用。
- 应用负责页面组合、领域状态、路由、权限、账号隔离、媒体生命周期、资源路径和本地化文案。Flutter 的布局、文本、图标、焦点、语义及原生平台视图可以作为基础设施使用。可复用的按钮、表单、卡片、控制条、绘制、浮层、交互反馈及它们的尺寸、颜色和动效归组件库。
- 新界面要验证中英文、浅深主题、窄屏和大字号。交互要覆盖键盘、返回、禁用、忙碌、错误和减弱动效。用户主动操作的提示走应用的反馈入口，避免重复、过期或泄露私密内容。
- [全页空状态和错误提示](docs/ui.zh-CN.md#空状态和错误提示)要在页头、筛选或同步卡与导航之间留出均衡空白。在滚动列表末尾使用 `NouveauCrestEmptyState.sliver` 或 `NouveauSliverRemainingSpace`，读取 `NouveauAdaptiveShell.bottomInsetOf(context)`。短屏、横屏和大字号须能滚动到所有操作。
- 提交前核对组件库的主题文字角色、主次操作、禁用语义和所有输入方式。令牌用 `NouveauTextField(sensitive: true)`。控件忙碌时传 `enabled: false` 或空回调，避免仅拦截指针。切换账号后旧页面不能继续写入。
- 联调可用未跟踪的 `pubspec_overrides.yaml` 指向相邻组件库。提交应用前恢复远程依赖，`pubspec.yaml` 和 `pubspec.lock` 锁定同一已推送的完整提交哈希。不要提交本机路径或浮动分支。

## 验证

在仓库根目录执行。界面检查的依赖只装在工具目录，不进入应用。

```sh
(cd tool/ui && dart pub get --enforce-lockfile && dart analyze --fatal-infos && dart run check_test.dart && dart run check.dart)
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub --dart-define=SHIORI_HLS_FFMPEG=true
```

按改动范围补跑 [AniList 接口检查](tool/anilist/README.md) 和 [平台构建](README.zh-CN.md#本地构建)。改动播放器或系统窗口时，按[平台验证步骤](docs/ui.zh-CN.md#本地联调与交付)复核画中画、字幕、音频中断与手动恢复。先验证组件库，再从已锁定的远程提交验证应用。完成界面审查、测试和截图后再准备发版。截图只用公开或虚构数据，并说明设备、尺寸和数据来源。
