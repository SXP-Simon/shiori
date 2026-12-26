# Shiori 栞

[English](README.md) · **简体中文** · [下载](https://github.com/SXP-Simon/shiori/releases)

Shiori 是一款适用于 Android、Windows、Linux、macOS 和 iOS 的番剧客户端。打开放送表看看今天播什么，从上次停下的位置继续看，也可以顺着喜欢的声优找到下一部作品。

![Windows 首页、精选推荐和最新更新](docs/preview/desktop-azure-en.png)

## 开始使用

Android 和 Windows 安装包可在[最新稳定版](https://github.com/SXP-Simon/shiori/releases/latest)下载。Linux、macOS 和 iOS 首批安装包仅通过[预发行版](https://github.com/SXP-Simon/shiori/releases)提供。在对应发行页展开 **Assets**，选择适合设备的文件。

- **Android**　大多数手机选 `arm64-v8a`，32 位 ARM 设备选 `armeabi-v7a`，64 位 x86 设备和模拟器选 `x86_64`。`universal` 通用包兼容这三种架构。手动安装请选择 `.apk`，按系统提示允许浏览器或文件管理器安装应用。`.apk.gz` 供应用内更新使用。
- **Windows**　完整解压 `windows-x64.zip` 后运行 `shiori.exe`。
- **Linux**　兼容的 Debian 或 Ubuntu amd64 桌面系统可下载 `Shiori-<标签>-linux-x64.deb`。安装包在 Ubuntu 24.04 上构建。在下载目录运行 `sudo apt install "./Shiori-<标签>-linux-x64.deb"`，将文件名换成实际下载的版本。APT 会安装 GTK 3、OpenSSL、Secret Service 和系统 libmpv（`libmpv2`）等依赖。保存 AniList 授权需要已解锁的 Secret Service 密钥环，例如 GNOME Keyring。
- **macOS**　Apple 芯片选 `macos-arm64.zip`，Intel 芯片选 `macos-x64.zip`。解压后将 `Shiori.app` 移到「应用程序」。安装包使用 ad hoc 签名，未经 Apple 公证。若首次启动被拦截，请先核对下载文件，再按系统提示前往「系统设置 → 隐私与安全性 → 仍要打开」。升级后，macOS 可能提示新版访问已有应用数据。请先核对安装包，再决定是否授权。
- **iOS 与 iPadOS**　iOS 或 iPadOS 13 及以上真机可下载 `ios-unsigned.ipa`。安装前需用自己的 Apple 账户签名。[iOS 安装指南](docs/ios.zh-CN.md)介绍 AltStore、Xcode、xtool 和免费签名续期方法。

要在应用内检查后续测试版，请在「设置」的更新选项中打开「接收预发布版本」。

发行附件包含 `SHA256SUMS.txt`。Android、macOS 和 iOS 随包提供 libmpv（LGPL 2.1 或更高版本）和 FFmpeg（LGPL 3 或更高版本）。`android-player-sources.zip` 和 `apple-player-sources.zip` 可与同一标签的应用源码配套使用。详见[许可声明](NOTICES)、[Android 重新链接说明](tool/android/README.md)和 [Apple 播放器源码说明](tool/apple/README.md)。

首次启动默认使用英文。进入 **Settings → Language** 即可切换到简体中文。片名语言和音轨可以单独设置。

| 首页 | AniList 发现 | 偏好设置 |
| :---: | :---: | :---: |
| ![精选推荐与最近更新的剧集](docs/preview/home-azure-en.png) | ![浏览热门动画、漫画、角色、声优与制作公司](docs/preview/anilist-discovery-azure-en.png) | ![天青蓝主题、界面语言和明暗模式](docs/preview/settings-azure-en.png) |

## 在 Shiori 看番

- **找到想看的番剧**　放送表可以切换东京时间和本地时间。也可以搜索片名，按题材、类型和音轨筛选。
- **接着上次看**　把番剧收藏进书签匣，从观看历史继续播放。Shiori 会分别记住每部番剧手动选择的播放线路。
- **离线观看**　在番剧详情页选择集数和音轨，支持下载的剧集可以在 **书签匣 → 离线缓存** 里管理。
- **播放控制**　在 **播放线路** 中选择可用线路。原生播放器支持直连 HLS 流、离线缓存，以及拖动进度条、0.5× 至 2× 倍速、全屏、下一集、字幕轨道和样式设置。触控布局下可滑动或双击跳转，长按以 2× 播放。控制栏会随窗口宽度调整，页面及图片加载时会显示占位。
- **视频截图与小窗**　在原生播放器中点相机按钮，可以预览、保存或分享 PNG，可选择原画或带字幕版本。Android 8 及以上设备在系统支持且允许时会显示 **小窗播放** 按钮。
- **外观与片源**　四套配色均支持浅色、深色和跟随系统。规则源管理支持导入和测试兼容 `KazumiRules` 的规则。

## 在 Shiori 使用 AniList

把 AniList 链接粘贴到搜索框，可直接打开作品、角色、声优、制作公司、用户主页或讨论。Android 上也可以把链接分享给 Shiori。在动画页选择 **在 Shiori 搜源观看**，即可查找对应的播放源。

### 角色与声优

打开匹配到 AniList 的番剧详情页，在选集下方点角色头像查看登场作品，点声优名字查看配音角色和制作履历。选择 **全部** 可以按角色类型和配音语言筛选。

| 选集与角色 | 角色档案 | 声优资料 |
| :---: | :---: | :---: |
| ![选集与系列观看顺序之间的角色与声优](docs/preview/cast.png) | ![Miyu Suzuki 的角色资料、登场作品与配音](docs/preview/character.png) | ![Sayumi Suzushiro 的配音角色和制作履历](docs/preview/voice-actor.png) |

### 追番与推荐

无需登录即可浏览公开内容。输入用户名可以只读查看公开资料。在 **AniList → 同步** 中授权自己的账号后，可以编辑动画和漫画列表、评分、添加喜欢的作品与人物，也可以开启自动同步观看进度。

番剧详情页和播放页底部都有 **相似推荐**。优先显示 AniList 社区推荐。作品还没有推荐票时，Shiori 会尝试查找同题材的动画，并标明推荐来源。

| AniList 作品页 | 追番进度 | 社区推荐 |
| :---: | :---: | :---: |
| ![动画简介、搜源、喜欢和预告](docs/preview/anilist-media.png) | ![更新状态、集数、评分、笔记和隐私设置](docs/preview/tracking.png) | ![添加推荐或给已有推荐投票](docs/preview/recommendations.png) |

### 动态与讨论

动态和讨论串可以直接显示配图、引用、剧透和嵌套回复。点图片可以放大，点楼层链接可以定位到对应评论。授权后还能回复、点赞、订阅讨论、撰写长评和管理自己的帖子。

| 动态 | 讨论串 | 作品统计 |
| :---: | :---: | :---: |
| ![带配图、剧透和回复的动态](docs/preview/activity.png) | ![带楼中楼、折叠与引用操作的讨论串](docs/preview/thread.png) | ![动画观看状态与评分分布](docs/preview/stats.png) |

*截图由应用的 Flutter 页面渲染，使用英文界面和天青蓝主题。帖子和观看记录为示例数据。*

## 本地构建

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
tag=v0.0.5-pre.1  # 使用 pubspec.yaml 中去掉构建号的版本
tool/linux/package_deb.sh "$tag" build/linux/x64/release/bundle dist

# 在 macOS 上按上例设置 tag 后打包 Apple 平台
tool/macos/package.sh "$tag" dist
tool/ios/package_unsigned_ipa.sh "$tag" dist
```

去掉 `--split-per-abi` 可构建通用 APK。请保留每次构建对应的符号文件。签名、播放器源码和 Release 工作流输入组合见 [Android 构建说明](tool/android/README.md)。

在分支上运行 [Release 工作流](.github/workflows/release.yml)可获取构建产物。`tag` 可留空，填写时使用 `pubspec.yaml` 中去掉构建号的版本并加上 `v`。只构建新平台时，可勾选 `ports_only`，也可直接运行 [Linux 与 Apple 工作流](.github/workflows/platforms.yml)。关闭测试输入后，版本标签可触发 Release 发布。`v0.0.5-pre.1` 这类标签会标为预发行版。

Shiori 是独立开发的第三方客户端，不托管视频。播放与离线功能的可用性取决于片源。
