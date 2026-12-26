# Shiori 体积与启动优化交接

在 `feat/offline-anilist-metadata-share` 继续，交接代码为 `982ac7249dac810c2ab499b0039e35888dfc848d`。组件库使用 [shiori-ui/main 的 b4783bb](https://github.com/SXP-Simon/shiori-ui/commit/b4783bb7c3b4b077565279d7d50e6c64384d7a54)，应用的 `pubspec.yaml` 和 `pubspec.lock` 已固定到该提交。干净环境直接按锁文件取依赖即可。没有发布新版本或创建标签。

目标是在保留功能、画质、离线能力和安装兼容性的前提下降低 Android 与 Windows 的交付体积和运行开销。用户最关心 ARM64 直装包、启动黑屏和播放器。请分别记录直装包字节数、更新传输量、安装占用、冷启动和播放结果。下一步优先复现当前分支，再逐项对照。

## 可以直接复用的工作

- **首屏**。Android 12 及更高版本使用书签描边动效，更早版本使用同位置静态矢量图。Flutter 先显示不依赖字体的启动页，存储失败可重试，减少动画时隐藏进度条。导航栈在初始化期间保留 AniList 链接。首页优先显示有效缓存，旧空缓存显示骨架，大页面在独立 isolate 解析。仅 Dart 播放器初始化移至首次进入剧场，原生插件注册仍会加载原生库。
- **内存与列表**。UI 库去掉同一文楷 Medium 文件的重复注册，保留两个真实字重。海报和排名等固定尺寸卡片按屏幕像素解码，放大查看与 Hero 过渡保留原图路径。离线启动每批异步检查 8 条，书架按需挂载、离线列表按需构建。下载与更新进度独立通知。播放暂停时跳过重复的定时历史写入。搜索分页只对新条目去重。
- **发布与更新**。`.github/workflows/release.yml` 产出三个单架构 APK 和一个通用 APK。单架构保留直接映射，通用包压缩原生库，安装时只提取设备架构。更新器按系统 ABI 顺序优先选专包，旧版本回退通用包。新增 `.apk.gz` 仅供应用内更新，流式还原原签名 APK，同时校验压缩文件与原包的长度和 SHA-256。用户手动安装仍选 `.apk`。Windows 使用 Flutter 图标裁剪、独立符号及标准 Deflate ZIP，`tool/package_windows.ps1` 对文件逐一校验。
- **发布约束**。显示版本未变。Android release 的内部版本码以 build 号乘 10,000，再由 Flutter 为各 ABI 加偏移。当前实测通用、v7a、arm64、x86_64 依次为 40000、41000、42000、44000。同一构建从较高版本码切到较低版本码仍会被拒绝。下一次发版前要提高 build 号并核对跨架构更新。符号文件单独作为 CI artifact 留存，不进入安装包。

## 已测数据

基线是应用 `9c2e974`，右列为加入独立符号、字体去重和启动页后的本机签名中间包。后续又加入了更新压缩传输、图片解码与列表改动。**最终交接提交未重新制作 Release 包**，以下数字仅用于复测对照。MB 按 1,000,000 字节计。

| 目标 | 基线字节 | 中间包字节 | 减少 |
| --- | ---: | ---: | ---: |
| Android arm64-v8a | 52,088,665 | 50,782,989 | 2.5% |
| Android armeabi-v7a | 49,319,225 | 47,718,637 | 3.2% |
| Android x86_64 | 57,042,631 | 55,736,955 | 2.3% |
| Android universal | 122,595,945 | 61,625,741 | 49.7% |
| Windows x64 ZIP | 52,329,915 | 49,670,179 | 5.1% |

- Windows 右列只换了 ZIP 压缩方式，31 个文件内容逐一一致。图标字体另测从 1,645,184 降至 22,088 字节，151 个需要的码位均保留。组合后的最终 Windows ZIP 待实测。
- ARM64 中间包外层 gzip 试算约 **32.2 MB**。此数是网络传输量，安装文件仍为 **50.78 MB**。原生库约 32.8 MB，两个完整中文字体在包内合计约 16.54 MB。若单架构也启用传统原生库压缩，直装包估计约 32.4 MB，但 APK 与解出的库合计约 65.2 MB。当前保留单架构直接映射。Android 15 x86_64 通用包实测 APK 与解出库合计约 94.8 MiB，未含应用数据与 ART。
- 同一台独立 Android 15 x86_64 模拟器，旧新各 7 次冷启动，排除首次安装启动。系统 `am start -W -S` 的 TotalTime 中位数 1,339 → 1,295 ms。最后一轮首页进程 PSS 为 162,530 → 128,162 KiB。主机负载会造成波动，该计时不代表首页可操作时间或 ARM 实机性能。Android 11、15 浅深色录屏均未检出纯黑帧，旧包在测试环境也未稳定复现用户报告的黑屏。
- 实际播放通过独立测试入口、无声 H.264 测试图和离线记录验证。Android 11 能播放并记录进度。**Android 15 AOSP x86_64、宿主 GPU、关闭 Vulkan 时**，片长识别 32 秒，画面停在零秒，日志出现 `eglCreateContext ... EGL_BAD_ATTRIBUTE`。恢复原先提前初始化 MediaKit 的对照仍会出现。尚未定位根因，不应把问题归为启动延迟或视为已解决。该轮只使用独立测试设备。

## 云端接续顺序

1. 按工作流使用 Flutter 3.44.8、JDK 17。先运行下方检查，再构建独立 ABI 和通用包。Windows 部分使用 Windows x64 runner。没有正式签名材料时使用隔离测试签名和一次性设备，避免覆盖真实安装。不要提交签名文件、SDK、测试素材或编译目录。
2. **优先核验首次播放**。用本地无声样片在 ARM64 实机、Android 11 和 15 模拟器对照，记录第一个可见视频帧和递增的位置。区分模拟器 EGL 错误、解码失败与页面加载。复查字幕、切集、音轨、拖动、暂停恢复、离线播放和线路回退。不要全局关闭硬件加速来绕过单一设备问题。
3. **跑一遍真实发布路径**。对每个 APK 检查签名、`aapt dump badging`、`zipalign -c -P 16 4`，对比通用包与分包中相同 ABI 的原生库内容。核对 `.apk.gz` 的实际流式还原、校验和、取消、损坏、缺失归档、旧版只有原包、升级安装。验证 Windows ZIP 可由系统解压、启动、播放并与符号配对。检查源码里的 HLS 重定向后的相对地址、循环播放列表、暂停重复保存和失败重试。
4. **后续瘦身候选**。Windows 中当前 `vk_swiftshader.dll` 和 `zlib.dll` 静态检查没有发现直接依赖，可在临时构建副本中对照模块加载与 D3D、WARP、软件播放路径。尚未从发布包删除。保留可能被动态加载的 Vulkan、D3D 编译器及全部解码器。Android 可评估无损 WebP 启动图标、上游 Web 专用资源过滤与签名前无损压缩。不要裁剪动态内容所需字库、改全局 Pub 缓存或修改签名后的 APK。
5. 用英语和中文、浅深色、窄屏和高 DPI 复查海报、Hero 过渡、缓存恢复、链接冷启动、角色声优、推荐、帖子行内图片与多级回复。展示图使用英文 Azure 主题，位置仍为 `docs/preview/`。

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter build apk --release --no-pub --split-per-abi --split-debug-info=build/symbols/android
# 先将三个 APK 复制到独立的临时输出目录，再构建通用包。
flutter build apk --release --no-pub --split-debug-info=build/symbols/android
```

```powershell
flutter build windows --release --no-pub --dart-define=TreeShakeIcons=true --split-debug-info=build/symbols/windows
./tool/package_windows.ps1 -Bundle build/windows/x64/runner/Release -Destination dist/Shiori-windows-x64.zip
```

## 本次交接检查

Shiori 的锁文件解析、静态分析及 231 项 Flutter 测试通过。shiori-ui 的静态分析及 44 项 Flutter 测试通过。两份 README 的图片路径、13 张 PNG、JSON、YAML、Android XML 与依赖锁定已检查。新传输逻辑目前覆盖模拟响应，真实 GitHub Release 更新、最终签名组合包和 Windows 真机播放需在云端续测。

## 对照依据

- [Kazumi Android 打包](https://github.com/Predidit/Kazumi/blob/7f32341d3e9638f89f954c08556024049a981943/android/app/build.gradle#L64-L68) 与 [网络图片处理](https://github.com/Predidit/Kazumi/blob/7f32341d3e9638f89f954c08556024049a981943/lib/bean/card/network_img_layer.dart#L86-L97) 可用于对照原生库压缩和缩略图解码。
- [Animeko 的 ABI 分发](https://github.com/open-ani/animeko/blob/5b92e2197499ae713392ecc46f0951073888d93f/app/android/build.gradle.kts#L22-L61) 和 [增量更新回退](https://github.com/open-ani/animeko/blob/5b92e2197499ae713392ecc46f0951073888d93f/app/shared/ui-settings/src/jvmMain/kotlin/tools/update/DeltaPackageDownloader.kt#L65-L93) 可用于后续传输优化。
- Android 官方对[原生库安装方式](https://developer.android.com/build/releases/agp-4-2-0-release-notes)和 [ZIP 对齐及签名先后顺序](https://developer.android.com/tools/zipalign)有具体说明。Flutter 官方提供[包体分析方法](https://docs.flutter.dev/perf/app-size)。播放器上游也有[类似模拟器黑屏报告](https://github.com/media-kit/media-kit/issues/1343)，尚不能据此确认两者属于同一原因。
