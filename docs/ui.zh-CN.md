# Shiori 界面开发规范

修改界面前先读[仓库约定](../AGENTS.md)。应用从 [Shiori UI 的公开入口](https://github.com/umbrae-lab/shiori-ui/blob/main/lib/shiori_ui.dart)组合界面。组件库负责所有可以独立复用的视觉和交互。两边的工作顺序见[组件开发规范](https://github.com/umbrae-lab/shiori-ui/blob/main/doc/components.zh-CN.md)。

## 开始一个界面改动

1. 在应用内搜索同类用法。核对 `pubspec.lock` 中 `shiori_ui` 的 `resolved-ref`，以这个提交实际导出的 API 为准。组件库主干可能更新。
2. 查[组件目录](https://github.com/umbrae-lab/shiori-ui/blob/main/README.zh-CN.md)和[可运行示例](https://github.com/umbrae-lab/shiori-ui/tree/main/example)。先用现有组件及其变体。若缺少交互或样式，先在组件库扩展，补示例、测试、文档与公共导出。
3. 页面把领域对象转换为展示数据，注入本地化文案、受控值、插槽和回调。应用仅导入 `package:shiori_ui/shiori_ui.dart`。禁止导入 `src`、引用相邻仓库源码、复制组件实现、用别名或私有组件绕过边界。
4. 合入应用前，核对当前产品范围。审查混合 PR 时逐项看改动、依赖和测试。仅提取当前功能可独立使用的部分。改布局时避免同时引入无关媒体类型、站点、权限或存储变更。

## 边界

| 由应用维护 | 由组件库维护 |
| --- | --- |
| 页面路由、权限、账号与会话隔离、缓存、网络、数据写入、撤销动作 | 页面表面、顶栏、列表行、按钮、选择、菜单、提示、加载态及其可访问性 |
| 番剧、剧集、播放源和观看进度，播放时钟、音频焦点、画中画与生命周期 | 播放控制条、进度拖动、字幕显示、快捷键编辑器和倒计时反馈的外观与交互 |
| 业务文案、日期与分数格式、公开分享链接、图片授权、资源路径 | 主题、字体、品牌图形、海报、图卡、二维码排版和缺图状态 |
| 页面分区、列表数据分页、滚动位置、宿主手势协调和系统导航 | 复用布局、断点、行高、密度、圆角、阴影、颜色、动效、焦点和操作热区 |

`MaterialApp`、`Navigator`、路由、布局、滚动容器、`Text`、`Icon`、焦点、语义、应用级监听和 `Video`、`WebViewWidget` 等原生渲染视图属于基础设施。不能直接使用 Material、Cupertino、media_kit 或其他库的成品控件，也不要用 `Container`、`GestureDetector`、`CustomPainter` 等重新拼一套按钮、卡片、滑块或覆盖层。业务私有组件应能说明自己负责的数据与操作。

使用 `context.nouveau`、`context.nouveauMetrics` 和 `Theme.of(context).textTheme`。避免硬编码颜色、字号、字族、圆角、阴影与状态色。页面可以安排分区留白。组件内部的间距、测量、文案折行及宽窄布局切换随组件维护。站点 BBCode 颜色和个人资料色按外部数据解析，校验输入与可读性后交给语义化接口。它们不能成为应用调色板的来源。

## 选用组件

| 需求 | 推荐入口 |
| --- | --- |
| 页面、设置、顶栏 | `NouveauPage`、`NouveauPage.settings`、`NouveauAppBar`、`NouveauAdaptiveShell` |
| 主要、次要和危险操作 | `NouveauButton` 的 `variant`、`loading`、`destructive`，图标用 `NouveauIconButton` 并提供本地化提示 |
| 下拉刷新、分类、横向滚动 | `NouveauRefreshIndicator`、`NouveauTabs`、`NouveauHeadingBar`、`NouveauScrollStrip` |
| 表单、校验和选项 | `NouveauTextField`、`NouveauFormMessage.error`、`NouveauDropdown`、`NouveauSelectPill`、`NouveauChoiceCard` |
| 文本样式和选择 | `Theme.of(context).textTheme.sectionHeading`、`groupHeading`、`itemTitle`、`metadataLabel`、`metadataValue`、`inlineAction`、`helpParagraph`。单个字符串用 `NouveauSelectableText`，跨段选择用 `NouveauSelectionArea` |
| 行、开关、标签与排序 | `NouveauListTile`、`PrismListRow`、`NouveauSwitchTile`、`NouveauCheckboxTile`、`NouveauChip`、`NouveauReorderableList` |
| 菜单与浮层 | `NouveauMenu`、`showNouveauDialog`、`showNouveauConfirmation`、`showNouveauModalSheet` |
| 空状态、离线和重试 | `NouveauCrestEmptyState`、`NouveauCrestEmptyState.sliver`、`NouveauSliverRemainingSpace`、`NouveauNoticeBanner`、`NouveauSpinner`、`NouveauProgressBar` |
| 番剧、分享和播放 | `NouveauPosterCard`、`NouveauShareCard`、`ShioriWordmark`、`NouveauCinemaTransport`、`NouveauCinemaSeekBar` |

例如，保存按钮向父级请求保存。调用方持有忙碌状态，直到写入结束。父级执行权限检查，决定当前账号和路由能否显示结果。

忙碌时用组件的 `enabled` 或空回调同时禁用触摸、键盘和读屏操作。只包 `IgnorePointer` 或在回调内提前返回，仍可能让用户听到或触发无效操作。长按打开的菜单要提供键盘和语义入口。异步校验失败时在操作处用 `NouveauFormMessage.error`，它默认触发读屏通知。

```dart
Widget saveAction(BuildContext context, bool saving, VoidCallback save) {
  return NouveauButton(
    label: Text(context.tr('保存', 'Save')),
    loading: saving,
    loadingLabel: context.tr('正在保存', 'Saving'),
    onPressed: saving ? null : save,
  );
}
```

## 空状态和错误提示

1. 先区分整页与局部。整页为空或首次请求失败时，用剩余的可视区域安排徽记、标题、说明和操作。栏目里暂无内容、分页末尾失败或已有缓存可用时，在原位置保留简短提示和重试，避免把有效内容挤到下一屏。
2. 页头、同步卡、筛选器、海报等先按内容自然排版。纵向 `CustomScrollView` 末尾直接放 `NouveauCrestEmptyState.sliver`，自定义内容放进 `NouveauSliverRemainingSpace`。次要操作通过 `footer` 随整组内容定位。独立面板用普通构造，外层已留边距时指定 `bottomPadding: 0`。避免固定屏高百分比、硬塞空白、用两层滚动容器或让空状态紧贴前一张卡。
3. 在导航壳内的页面读取 `NouveauAdaptiveShell.bottomInsetOf(context)` 传给空态的 `bottomPadding`。普通列表和网格末尾用 `NouveauAdaptiveShell.scrollPaddingOf(context)`，它已含常规留白。避免再叠加底部占位。切换侧栏、系统安全区或键盘时，由组件库重新计算。
4. 用实际字体测量上一块内容到徽记、末项操作到底栏的间距。正常屏幕下上下留白应大致均衡，不需要拖动才能看到主要按钮。320 宽、大字号、短横屏要能从同一列表滚到最后一个操作，验证下拉刷新、重试、返回和点击可用。示例见 [首页与书签匣布局测试](../test/library_empty_geometry_test.dart)。

## 反馈、播放与隐私

- 可粘贴令牌一律使用 `NouveauTextField(sensitive: true, keyboardType: TextInputType.text)`。组件负责请求禁用自动填充、自动纠错和输入法个性化学习，Android 可见令牌保留普通键盘以支持粘贴。需要遮罩时显式使用 `obscureText`。敏感与普通输入框使用不同的键，以免复用旧键盘连接。页面负责退出时清空控制器、切换账号后丢弃旧回执和安全存储。
- 推荐海报同时传 `onSecondaryAction` 与本地化 `secondaryActionLabel`。通过长按、右键、Shift+F10、菜单键或读屏操作打开同一菜单。保持返回时的焦点。骨架和实图使用 `NouveauPosterLayout` 的同一组布局参数。
- 追番集数、日期和优先级使用 `NouveauTextField`。数字键盘只提示输入方式。保留用户粘贴的内容和输入法组合状态，按完整字段校验。测试小数、负号、全角数字、换行和超长文本。非法输入留在原处供纠正，禁止静默删掉分隔符、拼接多行或截断后同步。
- 用户主动操作成功、失败或可撤销时，使用[应用反馈入口](../lib/ui/widgets/shiori_toast.dart)的 `showToast`、`showSuccessToast`、`showErrorToast` 或 `reportAction`。后台刷新、分页和仅改变选择的操作避免连续弹提示。需保留的信息用行内错误或重试横幅。相同结果只提示一次。
- 只有写入成功后才显示成功提示。跨 `await` 核对 `context.mounted`、当前路由、操作代次和账号。用 `reportAction` 时通过 `isRelevant` 判断上下文。失败可重试，撤销须对准原记录。禁止将访问令牌、私信、播放地址、原始异常或调试信息展示在提示和分享图中。
- 播放器只在确认的片段与用户配置允许时跳过。保留取消或撤销，暂停时不能因拖动、过滤广告或跳过片尾而自行切集。单击、双击、长按、拖动、快捷键和菜单的优先级需要一起测试。应用裁决音频焦点、播放源、身份与播放状态。
- 在内嵌、全屏和画中画之间切换时复用同一播放实例，保留位置、字幕和音轨。小窗只显示画面与字幕，播放操作交给系统。系统打断音频时先释放焦点并暂停。窗口尺寸、位置或比例变化可能带着旧的播放状态返回，不能借此再次申请焦点。没有小窗能力时只向音频会话同步播放状态的变化。中断结束后等用户主动恢复。
- 列表里可切换的操作要校验用户点下时看到的对象、账号和选中状态。测试请求已完成、旧按钮尚未重绘时的第二次点击。外链同名时用公开站点区分，避免在画面和读屏文本中展示凭证、路径、查询参数或片段。
- 分享采用公开元数据、公开详情链接和首页同款书签标志。图片加载失败仍能分享文字。检查实际导出图和二维码目标，避免只检查预览。

## 本地联调与交付

相邻放置两个仓库。开发时可在应用根目录使用未跟踪的 `pubspec_overrides.yaml`。如已有本机配置，保留其他条目并在提交前恢复。

```yaml
dependency_overrides:
  shiori_ui:
    path: ../shiori-ui
```

1. 检查组件库、示例和应用。覆盖中英文、浅深色、触控和键鼠。检查 320 宽手机、280 宽弹层、横屏/桌面、两倍字号、减弱动效、读屏、返回、禁用和忙碌状态。检查异步失败、空列表、快速重复操作和切换账号。
2. 组件库测试通过后先推送其提交。去掉自己添加的本地覆盖。把应用 `pubspec.yaml` 的 `shiori_ui.git.ref` 写成远程可访问的完整 40 位提交哈希。运行 `flutter pub get` 并审查 `pubspec.lock`，确保 `ref` 和 `resolved-ref` 一致且没有无关依赖变化。切换联调覆盖会临时改写锁文件，不要把它随其他文件暂存。
3. 确认 `git status` 中没有本机路径、凭据、截图测试注入或构建产物。执行下列检查后提交。发版前再次确认远程主干、锁定版本、平台测试和截图。预发布与正式版分开。

```sh
(cd tool/ui && dart pub get --enforce-lockfile && dart analyze --fatal-infos && dart run check_test.dart && dart run check.dart)
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub --dart-define=SHIORI_HLS_FFMPEG=true
```

[UI 工作流](../.github/workflows/ui.yml)在 PR 和主干检查公开入口、组件调用、样式、Git 锁、分析与关键交互。[边界工具](../tool/ui/check.dart)使用 Dart 语法树，诊断中包含文件、位置和建议替代项。出现误报时补最小反例到 [check_test.dart](../tool/ui/check_test.dart)，按最小范围修正检测逻辑。不要加全局跳过或为业务页面开白名单。

自动检查无法判断全部视觉、组合和权限语义。评审时附上变更页面的截图、尺寸、数据来源和验证命令。模拟后端、真实接口和真机结果分开说明。涉及 AniList 数据契约时按[接口检查说明](../tool/anilist/README.md)验证。

涉及播放生命周期或原生控制时，补跑 [Flutter 播放页回归](../test/theater_aggregation_test.dart) 和对应平台测试。Android 使用 `(cd android && ./gradlew :app:testDebugUnitTest)`。在支持画中画的设备或模拟器上播放带字幕的测试视频，回到桌面确认时间码继续前进，再让另一个应用请求音频焦点。确认 Shiori 暂停、另一应用保有焦点，切回后仍停在原位置。检查系统窗口和实际帧，不能只依据控件树推断解码结果。

移动、合并或隐藏控件时，同时核对[设备验收脚本](../tool/android/README.md#播放控制检查)的入口、读屏名称和小屏滚动路径。菜单项优先按实际语义定位。临时浮层需要坐标时按视频区域和设备密度计算，并核实操作后的可见结果。不能用旧坐标点到其他按钮后只凭应用未崩溃判定通过。
