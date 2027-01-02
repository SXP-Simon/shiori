# Shiori 栞

[English](README.md) · **简体中文** · [下载](https://github.com/umbrae-lab/shiori/releases/latest) · [更新日志](CHANGELOG.zh-CN.md)

Shiori 是一款适用于 Android、Windows、Linux、macOS 和 iOS 的番剧客户端。打开放送表看看今天播什么，从上次停下的位置继续看，也可以顺着喜欢的声优找到下一部作品。

![珊瑚玫瑰默认主题下的桌面端首页、当季新番、个性化推荐与侧边栏](docs/preview/desktop-rose-en.png)

| 首页 | AniList 发现 | 偏好设置 |
| :---: | :---: | :---: |
| ![珊瑚玫瑰主题下的当季新番与个性化推荐](docs/preview/home-rose-en.png) | ![珊瑚玫瑰主题下浏览热门动画、漫画、角色、声优与制作公司](docs/preview/anilist-discovery-rose-en.png) | ![珊瑚玫瑰默认主题、界面语言和明暗模式](docs/preview/settings-rose-en.png) |

<details>
<summary>查看首页加载骨架、编辑个人资料与观看统计</summary>

| 首页加载 | 编辑个人资料 | 观看与阅读统计 |
| :---: | :---: | :---: |
| ![珊瑚玫瑰主题下的首页加载骨架](docs/preview/rose-home.png) | ![编写个人简介和设置 AniList 主页颜色](docs/preview/rose-edit-zh.png) | ![动画观看状态和题材分布](docs/preview/rose-stats-zh.png) |

</details>

## 开始使用

按设备选择下方的 v0.0.8 安装包。也可以在[最新稳定版](https://github.com/umbrae-lab/shiori/releases/latest)查看所有附件。

| 平台 | 下载 | 安装与升级 |
| --- | --- | --- |
| Android 7.0 及以上 | [ARM64（推荐）](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-arm64-v8a.apk) · [32 位 ARM](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-armeabi-v7a.apk) · [x86_64](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-x86_64.apk) · [通用包](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-universal.apk) | 大多数手机选 ARM64，不确定时选通用包。打开 APK，按提示允许安装，可覆盖旧版。 |
| Windows x64 | [ZIP](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-windows-x64.zip) | 退出旧版，完整解压到新文件夹，运行 `shiori.exe`。保留同目录的 DLL 和 `data` 文件夹。 |
| Linux x64 | [DEB](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-linux-x64.deb) | 在兼容的 Ubuntu 或 Debian 桌面系统上，从下载目录运行 `sudo apt install ./Shiori-v0.0.8-linux-x64.deb`。 |
| macOS | [Apple 芯片 11+](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-macos-arm64.zip) · [Intel 10.15+](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-macos-x64.zip) | 退出旧版，解压后将 `Shiori.app` 移到「应用程序」。 |
| iOS 与 iPadOS 13 及以上 | [未签名 IPA](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-ios-unsigned.ipa) | 按 [iOS 安装指南](docs/ios.zh-CN.md)用自己的 Apple 账户签名安装。免费签名通常每 7 天需续签。升级请沿用原账户和应用标识。 |

- **Android** 的 `.apk.gz` 供应用内更新使用。手动安装请下载表中的 APK。
- **Linux** 包在 Ubuntu 24.04 构建。APT 会安装 GTK 3、`libgles2`、`libmpv2` 等依赖。保存登录信息需解锁系统密钥环。
- **macOS** 版使用临时签名，未经 Apple 公证。若首次打开受阻，请先核对来源和校验值，再到「系统设置 → 隐私与安全性」选择「仍要打开」（若有此选项）。升级后系统可能要求重新授权访问应用数据。

要尝试[预发布版本](https://github.com/umbrae-lab/shiori/releases)，可在 **设置 → 版本与更新** 打开「接收预发布版本」。

发行附件包含 `SHA256SUMS.txt`。Android、macOS 和 iOS 随包提供 libmpv（LGPL 2.1 或更高版本）和 FFmpeg（LGPL 3 或更高版本）。`android-player-sources.zip` 和 `apple-player-sources.zip` 可与同一标签的应用源码配套使用。详见[许可声明](NOTICES)、[Android 重新链接说明](tool/android/README.md)和 [Apple 播放器源码说明](tool/apple/README.md)。

首次启动使用英文和粉色的「珊瑚玫瑰」主题。进入 **Settings → Language** 切换到简体中文。升级保留之前选定的配色。片名语言和音轨可以单独设置。

<details>
<summary>查看天青蓝主题的桌面和手机界面</summary>

![Windows 首页、当季新番和个性化推荐](docs/preview/desktop-azure-en.png)

| 首页 | AniList 发现 | 偏好设置 |
| :---: | :---: | :---: |
| ![当季新番与个性化推荐](docs/preview/home-azure-en.png) | ![浏览热门动画、漫画、角色、声优与制作公司](docs/preview/anilist-discovery-azure-en.png) | ![天青蓝主题、界面语言和明暗模式](docs/preview/settings-azure-en.png) |

</details>

## 选择追番模式

首次启动应用时会弹窗引导选择追番模式；之后可点首页左上角的 **Shiori ▾**，或打开 **设置 → 追番与生态 → 追番模式** 切换。切换后保留已有书签、播放历史和缓存。

| 模式 | 发现与播放 | 进度 |
| --- | --- | --- |
| 英配动漫 | 沿用 9anime 目录，选择原声或英语配音，支持用中文/日文番名直接检索 | 默认 AniList，也可改用 Bangumi。切换到 Bangumi 后，在番剧页确认对应季度 |
| 大陆追番 | 从 Bangumi 放送表、探索或离线番库选番，聚合已启用的片源 | 直接保存在本机，需要跨设备同步时再连接 Bangumi |

首页优先展示当季新番。点 **探索** 直达 Bangumi 热门或 AniList 本季，点 **换一批**、下拉刷新或继续往下滑，都能发现不同的作品。长按或右键点击推荐海报可选 **不感兴趣**。在 **推荐偏好** 中可以恢复隐藏的番剧，也可以关闭个性化。点首页的历史图标可直接进入 **书签匣** 继续看。

使用大陆追番模式时，打开 **设置 → 追番与生态 → 聚合片源**，浏览 KazumiRules 或 Animeko 订阅源。核对域名后，只启用你信任且有权使用的站点。切集会优先尝试本次观看中播通的线路。查找、连接、换源和缓冲时，画面中央会显示对应的图标。

使用代理时，内置目录支持虚拟 IP。也可以在 **连接与诊断** 里单独为订阅目录设置代理。访问内置 KazumiRules 目录失败或超时时会自动尝试 jsDelivr / Fastly 镜像，也可以手动选择 **通过 jsDelivr 浏览**。

两种模式访问 Bangumi 都默认使用自动连接。若资料、推荐或图片加载慢，可到 **设置 → 播放与连接 → 连接与诊断**，分别测试 Bangumi API、推荐索引和番剧封面。可先试用 **ECH**，确认可用后再保存。

[查看片源、收藏同步、推荐与网络设置指南](docs/bangumi.zh-CN.md)

<details>
<summary>查看大陆追番 / Bangumi 模式的中文界面（珊瑚玫瑰）</summary>

截图中的节目单用于演示界面，实际放送和推荐内容会随日期更新。

![珊瑚玫瑰主题下大陆追番 / Bangumi 模式的桌面端首页](docs/preview/bangumi-desktop-rose-zh.png)

| 首页 | 每周放送表 | 偏好设置 |
| :---: | :---: | :---: |
| ![大陆追番模式下的手机端首页](docs/preview/bangumi-home-rose-zh.png) | ![Bangumi 每周放送表界面](docs/preview/bangumi-calendar-rose-zh.png) | ![大陆追番模式、Bangumi 生态与聚合片源设置](docs/preview/bangumi-settings-rose-zh.png) |

</details>

## 在 Shiori 看番

- **找到想看的番剧**　放送表支持前后 7 天与年份/季度/自定义区间切换，可对照东京时间和本地时间，弱网或限流时可回退离线排期。也可以搜索片名，使用快捷预设或按题材、类型和音轨筛选。
- **以图搜番**　在搜索框左侧点图片图标，选择截图或输入公开图片直链。确认预览后点 **开始识别**，Shiori 才会将处理后的图片发送给 [trace.moe](https://trace.moe/)。点候选画面对照原图，也可以打开对应的 Bangumi 或 AniList 条目。
- **接着上次看**　把番剧收藏进书签匣，从按追番模式分区的观看历史（含观看时间与时长）继续播放。点线路旁的图钉，可以为这部番固定优先播放的线路。
- **边看边聊与离线观看**　播放器内支持直接展开查看 Bangumi / AniList 本集评论。在详情页点 **选集缓存** 可批量选择剧集，在播放器里点 **缓存本集** 会预选当前集和音轨；到 **书签匣 → 离线缓存** 按番剧播放、暂停下载、继续或重试。
- **播放控制**　在 **播放线路** 中选择可用线路。原生播放器支持直连 HLS 流、离线缓存，以及拖动进度条、0.5× 至 2× 倍速、全屏、下一集、字幕轨道和样式设置。在触屏上横滑可预览前进或后退的秒数和目标时间。短距离滑动微调，松手跳转，上滑取消。轻点画面任意空白处可显示或隐藏控件。双击中间暂停或继续，双击左侧后退 10 秒，双击右侧快进 10 秒，长按临时加速。控制栏会随窗口宽度调整，页面和图片加载时会显示流光占位。
- **跳过片头片尾**　长按 85 秒快进按钮，可调整快进时长，选择关闭、仅提示或自动跳过，也可以管理社区时间点和订阅源 HLS 广告过滤。
- **视频截图与小窗**　点相机按钮可预览、保存或分享原画或带字幕的 PNG。手机非全屏时，相机在 **更多与播放设置** 中。Android 8 及以上设备支持画中画且已授权时，播放中回到桌面会自动进入小窗，也可在播放器中关闭 **自动小窗播放**。
- **外观与片源**　四套配色均支持浅色、深色和跟随系统。规则源管理支持导入和测试兼容 `KazumiRules` 的规则。

## 分享番剧与操作提示

在作品详情页或播放器里点 **分享**，可以先看将要发出的内容。Shiori 会根据可用资料整理原名、开播时间、类型、集数、平台评分、题材、主创和一段简介。个人评分、观看进度和播放地址不会写入分享内容。

- **系统分享** 发送文字和可用的公开条目链接。也可以单独 **复制链接** 或 **复制番剧信息**。
- **分享图卡** 在本机生成 PNG 预览，确认后交给系统分享。二维码指向图上印出的作品页。缺少公开链接时不生成二维码。Linux 上可以选择文件夹保存图片。
- 添加书签、修改进度、复制或下载时，提示会跟随当前主题。删除一条观看记录后，可在提示中点 **撤销**。如果已经重新播放，Shiori 会保留新进度。

## 在 Shiori 使用 AniList

把 AniList 链接粘贴到搜索框，可直接打开作品、角色、声优、制作公司、用户主页或讨论。Android 上也可以把链接分享给 Shiori。在动画页选择 **在 Shiori 搜源观看**，即可查找对应的播放源。

### 主页、偏好与通知

授权后从 **AniList → 同步 → 编辑资料** 或自己的主页进入编辑器。简介支持 Markdown 和本地预览。保存前会核对线上内容，发现另一台设备改过同一个字段时，可以选择采用线上值，或保留自己的草稿再确认。主页颜色同步到 AniList，Shiori 的本地配色独立保存。更换头像、横幅、用户名或调整账号隐私可从编辑页前往官网。

在 **偏好** 中设置作品标题、角色与演职员姓名语言，调整留言权限和列表动态的生成与合并。**通知** 只控制 AniList 站内提醒，点开设置不会清空未读数。

### 日程与统计

在 **发现** 或 **列表** 点日历按钮。关联账号后，追番日程按设备时区显示在看、重温和想看作品的下一集。未关联账号时可浏览七天公开排期。点主页的 **统计**，按题材、评分、制作公司等查看分布，或从活跃日历打开某一天的公开动态。统计分类支持链接分享。

### 角色与声优

打开匹配到 AniList 的番剧详情页，在选集下方点角色头像查看登场作品，点声优名字查看配音角色和制作履历。选择 **全部** 可以按角色类型和配音语言筛选。

| 选集与角色 | 角色档案 | 声优资料 |
| :---: | :---: | :---: |
| ![选集与系列观看顺序之间的角色与声优](docs/preview/cast.png) | ![Miyu Suzuki 的角色资料、登场作品与配音](docs/preview/character.png) | ![Sayumi Suzushiro 的配音角色和制作履历](docs/preview/voice-actor.png) |

### 追番与推荐

无需登录即可浏览公开内容。输入用户名可以只读查看公开资料。在 **AniList → 同步** 中授权自己的账号后，可以编辑动画和漫画列表、评分、添加喜欢的作品与人物，也可以开启自动同步观看进度。

编辑记录时可以填写起止日期、重温次数、漫画卷数、优先级和笔记，设置记录的可见性，按账号评分制打分。展开更多选项可使用自定义分组和已启用的分项评分。创建新分组会立即保存到账号，取消当前作品的编辑不会删除分组。**喜欢** 页可以分别调整动画、漫画、角色、演职员和制作公司的顺序，点保存后同步。

番剧详情页和播放页底部都有 **相似推荐**。优先显示 AniList 社区推荐。作品还没有推荐票时，Shiori 会尝试查找同题材的动画，并标明推荐来源。

| AniList 作品页 | 追番进度 | 社区推荐 |
| :---: | :---: | :---: |
| ![动画简介、搜源、喜欢和预告](docs/preview/anilist-media.png) | ![更新状态、集数、评分、笔记和隐私设置](docs/preview/tracking.png) | ![添加推荐或给已有推荐投票](docs/preview/recommendations.png) |

### 动态与讨论

动态和讨论串可以直接显示配图、引用、剧透和嵌套回复。点图片可以放大，点楼层链接可以定位到对应评论。授权后还能回复、点赞、订阅讨论、撰写、编辑或删除自己的长评，也可以置顶动态。在对方主页选择 **留言**，发送前请核对收件人和公开范围。私密留言中的外部图片会等你确认后再加载。

| 动态 | 讨论串 | 作品统计 |
| :---: | :---: | :---: |
| ![带配图、剧透和回复的动态](docs/preview/activity.png) | ![带楼中楼、折叠与引用操作的讨论串](docs/preview/thread.png) | ![动画观看状态与评分分布](docs/preview/stats.png) |

*截图由 Shiori 的 Flutter 页面渲染，使用珊瑚玫瑰和天青蓝两套主题。账号、帖子与观看记录均为示例。*

## 参与界面开发

修改界面前请读[仓库约定](AGENTS.md)和 [UI 开发规范](docs/ui.zh-CN.md)。所有成品控件、主题样式和复用交互由 [Shiori UI](https://github.com/umbrae-lab/shiori-ui) 统一提供。缺少组件时先在组件库补齐公共 API、示例与测试。应用负责业务、路由、平台集成和本地化文案，依赖与锁文件固定到同一远程提交。

本地执行 `(cd tool/ui && dart pub get --enforce-lockfile && dart run check_test.dart && dart run check.dart)` 可运行[界面边界检查](.github/workflows/ui.yml)。涉及视觉变更时请附窄屏、大字号、浅深主题的验证结果。

## 本地构建

改动 AniList 请求时，请运行[接口兼容性测试](tool/anilist/README.md)。模拟请求可在本地对照官方 GraphQL 类型和枚举校验，公开读取单独验证。

Linux 桌面版使用 Flutter 3.47.9，其中包含 [X11 窗口缩放修复](https://github.com/flutter/flutter/pull/187626)。其他平台使用 Flutter 3.44.8。Android 需要 JDK 17 和 Android SDK 36。Windows 版在 Windows 上构建，Apple 平台需要 macOS、Xcode 和 CocoaPods。Linux 需安装 `clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev libssl-dev libmpv-dev dpkg-dev`。获取依赖时会拉取 [Shiori UI 组件库](https://github.com/umbrae-lab/shiori-ui)。

各平台都需 CMake 3.22 及以上、Ninja 和 C++17 工具链。首次构建或测试时，[ech_http](https://pub.dev/packages/ech_http/versions/0.2.4) 的构建脚本会从 GitHub 下载对应平台的依赖并校验 SHA-256。网络库随安装包提供。

若要复现 CI 构建的 Android 版本，请先[构建三种架构的播放器](tool/android/README.md#android-播放器构建)并设置 Gradle 环境变量。使用 media_kit 默认播放器时，构建产物将缺少 Shiori 的 Android EGL 和 HLS 补丁。

```sh
# Android、Windows、macOS 和 iOS，使用 Flutter 3.44.8
flutter pub get --enforce-lockfile
# Windows 与 macOS，准备 MSVC 兼容的证书头文件或设置 Mac 最低系统版本
dart --disable-dart-dev tool/prepare_ech.dart
flutter analyze --no-pub
flutter test --no-pub

# Android，按架构分别生成可独立安装的 APK
flutter build apk --release --no-pub --split-per-abi --split-debug-info=build/symbols/android

# Windows，构建后使用 PowerShell 7 打包
flutter build windows --release --no-pub --dart-define=TreeShakeIcons=true --split-debug-info=build/symbols/windows
pwsh -File tool/package_windows.ps1 -Bundle build/windows/x64/runner/Release -Destination Shiori-windows-x64.zip

# 在 macOS 上打包 Apple 平台
tag=v$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d+ -f1)
tool/macos/package.sh "$tag" dist
tool/ios/package_unsigned_ipa.sh "$tag" dist
```

构建 Linux 桌面版时，请用 `tool/linux/pub_get.sh` 获取依赖。它会临时套用 Flutter 3.47.9 所需的五个依赖版本，校验后恢复共享锁文件。后续命令请保留 `--no-pub`。切换 SDK 后请重新获取依赖。Linux 窗口检查还需要 `xvfb`、`xauth`、`x11-utils`、`xdotool` 和 `dbus`。

```sh
tool/linux/pub_get.sh
flutter build linux --release --no-pub --tree-shake-icons --split-debug-info=build/symbols/linux
tag=v$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d+ -f1)
tool/linux/package_deb.sh "$tag" build/linux/x64/release/bundle dist
```

在 Windows 上请保留 `--dart-define=TreeShakeIcons=true`，让 Flutter 3.44.8 仅打包应用实际使用的图标。打包脚本会在归档前从 Windows 构建目录和 Linux 打包临时目录中移除 media_kit 仅供 Web 使用的 HLS 脚本，并同步更新资源清单。

去掉 `--split-per-abi` 可构建通用 APK。请保留每次构建对应的符号文件。签名、播放器源码和 Release 工作流输入组合见 [Android 构建说明](tool/android/README.md)。

在分支上运行 [Release 工作流](.github/workflows/release.yml)可获取构建产物。`tag` 可留空，填写时使用 `pubspec.yaml` 中去掉构建号的版本并加上 `v`。只构建新平台时，可勾选 `ports_only`，也可直接运行 [Linux 与 Apple 工作流](.github/workflows/platforms.yml)。关闭测试输入后，版本标签可触发 Release 发布。`v0.0.5-pre.2` 这类标签会标为预发行版。

发版前在[中文更新日志](CHANGELOG.zh-CN.md)和[英文更新日志](CHANGELOG.md)中添加 `## v<版本号>` 小节，按相同顺序逐条写明用户能感受到的变化。应用内摘要最多展示 6 条，每条中英文合计最多显示 140 个字符。运行 `python3 tool/release/notes.py "$tag"` 可预览带全平台安装说明和对应版本下载链接的发布说明。

### 离线番库维护与说明

Shiori 内置了一份轻量离线索引（`assets/catalog/bangumi.tsv.gz`），主数据源为 CC BY 4.0 协议的 [bangumi-data](https://github.com/bangumi-data/bangumi-data)，通过 [`tool/bangumi/build_index.py`](tool/bangumi/build_index.py) 构建，并由 [`.github/workflows/update-bangumi-index.yml`](.github/workflows/update-bangumi-index.yml) 每两周自动检测更新并提交 PR。日常审核合并、手动触发与本地排障步骤详见[离线番库索引维护指南](tool/bangumi/README.md)。

- **双模英文/罗马音补全策略（CI 增量为主 + 客户端兜底）**：`bangumi-data` 已覆盖约 92.5% 的 AniList 跨库 ID，但自带英文译名仅约 28%。由于 `manami-project/anime-offline-database` 已于 2026 年 7 月归档且社区第三方聚合库多采用 ODbL-1.0（传染性协议），本仓库不依赖这些第三方聚合库，而是由 CI 增量查询 AniList 公开 GraphQL API（`--sync-anilist`），将结果保存在按 ID 排序、可 diff 审查的 [`tool/bangumi/anilist_titles.tsv`](tool/bangumi/anilist_titles.tsv) 中（内置负缓存 `-`、跨年近期新番重刷、以及遇 429/5xx 与超时软降级保护，绝不阻断 `bangumi-data` 主更新）。对于发版空窗期的新番，客户端 `DiscoverScreen` 在中/日文搜英配源时也会自动按精确 `aniListId` 实时查询一次官方英文名作为兜底。
- **确定性校验**：运行 `python3 tool/bangumi/build_index.py --verify` 会对照固定版本的 `bangumi-data` 与仓库内 `anilist_titles.tsv` 校验快照字节与 `lib/data/title_index.dart`、`NOTICES` 版本号，校验过程不访问 AniList 网络。
- **分发方式与条款说明**：本项目仅通过 GitHub Releases 直接分发，不计划上架商业应用商店。需要特别说明的是，AniList 官方 API 使用条款原则上限制未经书面许可的批量持久化缓存与再分发；如下游分支或发行版计划提交至 F-Droid / 应用商店或需要严格遵守 API 条款，只需在构建与工作流中关闭 `--sync-anilist` 并清空 `tool/bangumi/anilist_titles.tsv`，即可产出纯 CC BY 4.0 的 `bangumi-data` 快照并完全依赖客户端按需实时查询。
- **GitHub Actions 前置权限**：首次启用自动提 PR 前，需在仓库 **Settings → Actions → General → Workflow permissions** 勾选 **Allow GitHub Actions to create and approve pull requests**（另注意 GitHub 在仓库连续 60 天无提交时会自动暂停 `schedule` 定时任务，重新启用即可恢复）。

Shiori 是独立开发的第三方客户端，不托管视频。播放与离线功能的可用性取决于片源。
