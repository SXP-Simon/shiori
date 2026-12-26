# Shiori 栞

[English](README.md) · **简体中文** · [下载 Android 与 Windows 版](https://github.com/SXP-Simon/shiori/releases/latest)

Shiori 是一款适用于 Android 和 Windows 的番剧客户端。打开放送表看看今天播什么，从上次停下的位置继续看，也可以顺着喜欢的声优找到下一部作品。

![Windows 首页、精选推荐和最新更新](docs/preview/desktop-azure-en.png)

## 开始使用

在[最新发行页](https://github.com/SXP-Simon/shiori/releases/latest)选择适合设备的安装包。

- **Android**　大多数手机选 `arm64-v8a`，32 位 ARM 设备选 `armeabi-v7a`，64 位 x86 设备和模拟器选 `x86_64`。不确定时，下载兼容这三种架构的 `universal` 通用包。手动安装请选择以 `.apk` 结尾的文件，体积更小的 `.apk.gz` 供应用内更新使用。
- **Windows**　完整解压 x64 ZIP 后运行 `shiori.exe`。

Android 播放器使用 libmpv（LGPL 2.1 或更高版本）和 FFmpeg（LGPL 3 或更高版本）。详见[许可声明](NOTICES)与[重新链接说明](tool/android/README.md)。发布流程会提供 `Shiori-<标签>-android-player-sources.zip`，其中的播放器源码可与同一标签的应用源码配套使用。

首次启动默认使用英文。进入 **Settings → Language** 即可切换到简体中文。片名语言和音轨可以单独设置。

| 首页 | AniList 发现 | 偏好设置 |
| :---: | :---: | :---: |
| ![精选推荐与最近更新的剧集](docs/preview/home-azure-en.png) | ![浏览热门动画、漫画、角色、声优与制作公司](docs/preview/anilist-discovery-azure-en.png) | ![天青蓝主题、界面语言和明暗模式](docs/preview/settings-azure-en.png) |

## 在 Shiori 看番

- **找到想看的番剧**　放送表可以切换东京时间和本地时间。也可以搜索片名，按题材、类型和音轨筛选。
- **接着上次看**　把番剧收藏进书签匣，从观看历史继续播放。Shiori 会分别记住每部番剧手动选择的播放线路。
- **离线观看**　在番剧详情页选择集数和音轨，支持下载的剧集可以在 **书签匣 → 离线缓存** 里管理。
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

安装 Flutter 和目标平台的开发工具。Windows 版需要在 Windows 上构建。获取依赖时会一并拉取 [Shiori UI 组件库](https://github.com/SXP-Simon/shiori-ui)。

若要复现 CI 构建的 Android 版本，请先[构建三种架构的播放器](tool/android/README.md#android-播放器构建)并设置相应的 Gradle 环境变量。不设置时，本地构建会使用 media_kit 自带的原版播放器，缺少 EGL 和 HLS 修复。

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test

# Android，按架构分别生成可独立安装的 APK
flutter build apk --release --no-pub --split-per-abi --split-debug-info=build/symbols/android

# Windows
flutter build windows --release
```

去掉 `--split-per-abi` 可构建通用 APK。请保留每次构建对应的符号文件。签名、播放器源码和设备对比方法见 [Android 构建说明](tool/android/README.md)。

Shiori 是独立开发的第三方客户端，不托管视频。播放与离线功能的可用性取决于片源。
