# Shiori 栞

[English](README.md) · **简体中文** · [下载](https://github.com/SXP-Simon/shiori/releases)

Shiori 是一款适用于 Android、Windows、Linux、macOS 和 iOS 的番剧客户端。打开放送表看看今天播什么，从上次停下的位置继续看，也可以顺着喜欢的声优找到下一部作品。

| 首页加载 | 编辑个人资料 | 观看与阅读统计 |
| :---: | :---: | :---: |
| ![珊瑚玫瑰主题下的首页加载骨架](docs/preview/rose-home.png) | ![编写个人简介和设置 AniList 主页颜色](docs/preview/rose-edit-zh.png) | ![动画观看状态和题材分布](docs/preview/rose-stats-zh.png) |

## 开始使用

Android 和 Windows 安装包可在[最新稳定版](https://github.com/SXP-Simon/shiori/releases/latest)下载。Linux、macOS 和 iOS 首批安装包仅通过[预发行版](https://github.com/SXP-Simon/shiori/releases)提供。在对应发行页展开 **Assets**，选择适合设备的文件。

- **Android**　大多数手机选 `arm64-v8a`，32 位 ARM 设备选 `armeabi-v7a`，64 位 x86 设备和模拟器选 `x86_64`。`universal` 通用包兼容这三种架构。手动安装请选择 `.apk`，按系统提示允许浏览器或文件管理器安装应用。`.apk.gz` 供应用内更新使用。
- **Windows**　完整解压 `windows-x64.zip` 后运行 `shiori.exe`。
- **Linux**　兼容的 Debian 或 Ubuntu amd64 桌面系统可下载 `Shiori-<标签>-linux-x64.deb`。安装包在 Ubuntu 24.04 上构建。在下载目录运行 `sudo apt install "./Shiori-<标签>-linux-x64.deb"`，将文件名换成实际下载的版本。APT 会安装 GTK 3、OpenGL ES（`libgles2`）、OpenSSL、Secret Service 和系统 libmpv（`libmpv2`）等依赖。保存 AniList 授权需要已解锁的 Secret Service 密钥环，例如 GNOME Keyring。
- **macOS**　Apple 芯片选 `macos-arm64.zip`，Intel 芯片选 `macos-x64.zip`。解压后将 `Shiori.app` 移到「应用程序」。安装包使用 ad hoc 签名，未经 Apple 公证。若首次启动被拦截，请先核对下载文件，再按系统提示前往「系统设置 → 隐私与安全性 → 仍要打开」。升级后，macOS 可能提示新版访问已有应用数据。请先核对安装包，再决定是否授权。
- **iOS 与 iPadOS**　iOS 或 iPadOS 13 及以上真机可下载 `ios-unsigned.ipa`。安装前需用自己的 Apple 账户签名。[iOS 安装指南](docs/ios.zh-CN.md)介绍 AltStore、Xcode、xtool 和免费签名续期方法。

要在应用内检查后续测试版，请在「设置」的更新选项中打开「接收预发布版本」。

发行附件包含 `SHA256SUMS.txt`。Android、macOS 和 iOS 随包提供 libmpv（LGPL 2.1 或更高版本）和 FFmpeg（LGPL 3 或更高版本）。`android-player-sources.zip` 和 `apple-player-sources.zip` 可与同一标签的应用源码配套使用。详见[许可声明](NOTICES)、[Android 重新链接说明](tool/android/README.md)和 [Apple 播放器源码说明](tool/apple/README.md)。

首次启动使用英文和粉色的「珊瑚玫瑰」主题。进入 **Settings → Language** 切换到简体中文。升级保留之前选定的配色。片名语言和音轨可以单独设置。

<details>
<summary>查看天青蓝主题的桌面和手机界面</summary>

![Windows 首页、精选推荐和最新更新](docs/preview/desktop-azure-en.png)

| 首页 | AniList 发现 | 偏好设置 |
| :---: | :---: | :---: |
| ![精选推荐与最近更新的剧集](docs/preview/home-azure-en.png) | ![浏览热门动画、漫画、角色、声优与制作公司](docs/preview/anilist-discovery-azure-en.png) | ![天青蓝主题、界面语言和明暗模式](docs/preview/settings-azure-en.png) |

</details>

## 在 Shiori 看番

- **找到想看的番剧**　放送表可以切换东京时间和本地时间。也可以搜索片名，按题材、类型和音轨筛选。
- **接着上次看**　把番剧收藏进书签匣，从观看历史继续播放。Shiori 会分别记住每部番剧手动选择的播放线路。
- **离线观看**　在番剧详情页选择集数和音轨，支持下载的剧集可以在 **书签匣 → 离线缓存** 里管理。
- **播放控制**　在 **播放线路** 中选择可用线路。原生播放器支持直连 HLS 流、离线缓存，以及拖动进度条、0.5× 至 2× 倍速、全屏、下一集、字幕轨道和样式设置。触控布局下可滑动或双击跳转，长按以 2× 播放。控制栏会随窗口宽度调整，页面及图片加载时会显示占位。
- **视频截图与小窗**　在原生播放器中点相机按钮，可以预览、保存或分享 PNG，可选择原画或带字幕版本。Android 8 及以上设备在系统支持且允许时会显示 **小窗播放** 按钮。
- **外观与片源**　四套配色均支持浅色、深色和跟随系统。规则源管理支持导入和测试兼容 `KazumiRules` 的规则。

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

## 本地构建

改动 AniList 请求时，请运行[接口兼容性测试](tool/anilist/README.md)。模拟请求可在本地对照官方 GraphQL 类型和枚举校验，公开读取单独验证。

使用 Flutter 3.44.8 和目标平台的开发工具。Android 需要 JDK 17 和 Android SDK 36。Windows 版在 Windows 上构建，Apple 平台需要 macOS、Xcode 和 CocoaPods。Linux 需安装 `clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev libssl-dev libmpv-dev dpkg-dev`。获取依赖时会拉取 [Shiori UI 组件库](https://github.com/SXP-Simon/shiori-ui)。

若要复现 CI 构建的 Android 版本，请先[构建三种架构的播放器](tool/android/README.md#android-播放器构建)并设置 Gradle 环境变量。使用 media_kit 默认播放器时，构建产物将缺少 Shiori 的 Android EGL 和 HLS 补丁。

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub

# Android，按架构分别生成可独立安装的 APK
flutter build apk --release --no-pub --split-per-abi --split-debug-info=build/symbols/android

# Windows
flutter build windows --release --no-pub

# Linux，构建后将生成的目录打包
flutter build linux --release --no-pub --split-debug-info=build/symbols/linux
tag=v$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d+ -f1)
tool/linux/package_deb.sh "$tag" build/linux/x64/release/bundle dist

# 在 macOS 上按上例设置 tag 后打包 Apple 平台
tool/macos/package.sh "$tag" dist
tool/ios/package_unsigned_ipa.sh "$tag" dist
```

去掉 `--split-per-abi` 可构建通用 APK。请保留每次构建对应的符号文件。签名、播放器源码和 Release 工作流输入组合见 [Android 构建说明](tool/android/README.md)。

在分支上运行 [Release 工作流](.github/workflows/release.yml)可获取构建产物。`tag` 可留空，填写时使用 `pubspec.yaml` 中去掉构建号的版本并加上 `v`。只构建新平台时，可勾选 `ports_only`，也可直接运行 [Linux 与 Apple 工作流](.github/workflows/platforms.yml)。关闭测试输入后，版本标签可触发 Release 发布。`v0.0.5-pre.2` 这类标签会标为预发行版。

Shiori 是独立开发的第三方客户端，不托管视频。播放与离线功能的可用性取决于片源。
