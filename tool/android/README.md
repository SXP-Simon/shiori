# Android Release 构建与验证

在项目根目录使用 Flutter 3.44.8、JDK 17 和 Android SDK 36。需要重现 CI 的 x86_64 或通用包时，先按下节准备播放器。只构建 arm64-v8a 时不需要该步骤。

```bash
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --no-pub --split-per-abi --split-debug-info=build/symbols/android
apk=build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
wc -c "$apk"
zipalign -c -P 16 4 "$apk"
apksigner verify --verbose --print-certs "$apk"
```

后两条命令使用 Android SDK Build Tools。保留对应的 `build/symbols/android`。打包通用版前先复制各架构的 APK，再去掉 `--split-per-abi` 构建。比对体积时记录签名完成的 APK 字节数。应用内更新传输层的 `.apk.gz` 需要先还原成同一份 APK。

Gradle 从 `android/key.properties` 或 CI 的 `ANDROID_KEYSTORE_PATH`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD` 读取签名配置。缺少正式密钥时，本地 Release 使用调试签名，无法覆盖安装正式版。发布流程检查证书、版本号、ABI、16 KiB 对齐以及分架构包与通用包中各架构的库是否一致。保留原有版本号规则，每次正式升级递增 `pubspec.yaml` 中的构建号。

## 构建时处理

- 分架构 APK 直接映射原生库。通用版沿用压缩和安装时仅解压设备架构的方式。Gradle 在 Release 暂存目录中完成处理，最后由 Android Gradle Plugin 负责对齐和签名。升级 Flutter 或 AGP 时，复核 `copyFlutterAssetsRelease`、`compressReleaseAssets`、`stripReleaseDebugSymbols` 的任务名和输出结构。
- `filter_assets.dart` 从 Android 副本和 `AssetManifest.bin` 同时移除 media_kit 的 Web HLS 脚本。Android 播放和离线下载仍使用原生播放器和应用自己的下载器。
- 组件库保留全字形 TTF，生成方法见 [Shiori UI](https://github.com/SXP-Simon/shiori-ui/blob/f95ba0d3b666bb8b93149b59d5f9f6205c98164d/tool/prepare_shiori_text.py)。使用 SDK 的 `zipalign -z` 对字体重新做 Deflate 压缩。只有解压内容逐字节相同且确实变小时才替换暂存文件。此步骤会增加全量构建时间。
- 本地化委托使用 Flutter 提供的中英文实现。更新 intl 或新增界面语言时，检查 `lib/l10n/framework_localizations.dart` 和 `tool/generate_date_formats.dart`，运行 `dart tool/generate_date_formats.dart`，再用 `flutter test test/framework_localizations_test.dart` 对照 Flutter 的默认实现。

Shiori 使用 [media-kit v1.1.7 的 default 构建](https://github.com/media-kit/libmpv-android-video-build/tree/fe8c3ac1a91c09aa6fb1deccbc833f1bafa54768/buildscripts)。Android Release 可对已验证的 ARM64 和 x86_64 库采用 APS2 动态重定位表。原生库在 APK 对齐和签名前处理。

`pack_libraries.dart` 对已知 ELF64 库保留 GNU 哈希，移除冗余的 SysV 哈希表，并按原顺序写入 [Android 6.0 起支持的 APS2](https://android.googlesource.com/platform/ndk/+/main/docs/BuildSystemMaintainers.md#relr-and-relocation-packing)。ARM64 的 `libmpv.so` 还从动态符号表移除 2,960 个 [FFmpeg n6.0 的库内私有定义](https://github.com/FFmpeg/FFmpeg/blob/ea3d24bbe3c58b171e55fe2151fc7ffaca3ab3d2/doc/developer.texi#L196-L222)（`ff_` 前缀）。保留代码、数据的虚拟地址、公开接口、导入索引和异常展开信息。

现场回溯可能只显示这些私有函数的地址。CI 通过剥离后的 SHA-256 核对原始播放器，从同一份上游 ELF 生成 `libmpv.arm64.debug`，与 Dart 符号一起单独归档。保留对应构建的符号，使用 NDK 的 LLVM 工具定位问题。

```bash
llvm-symbolizer --obj=libmpv.arm64.debug --inlines 0x95f384
```

上例的地址来自 Android tombstone 的相对 PC。也可用运行时 PC 减 `dlpi_addr` 得到相对 PC。若日志提供的是 PC 减 `dli_fbase`，需加回首个 LOAD 段的虚拟地址。用 `llvm-readelf -lW` 查看对应包内的库。本版 ARM64 的 mpv、Flutter、media_kit helper 依次为 `0x9c000`、`0xa0000`、`0x8000`。

只有已核对的输入和输出 SHA-256 可以通过处理。未知库原样保留。显式指定 x86_64 替换库时，上游或本地库摘要不匹配会终止构建。升级依赖时，先在隔离构建中对照解码后的全部重定位三元组、动态符号、段对齐、代码和展开表，再用最低 API 和 16 KiB 页设备测试加载、回溯与播放，最后更新摘要。不要只复制一次构建打印出的哈希。

## 体积与设备对比

使用 Python 3.11 或更高版本分析同一架构的两个已签名安装包。输出的 `-groups.csv` 按模块统计，`-files.csv` 列出每个 ZIP 条目的原始长度、包内长度、压缩方式、数据偏移及解压后的 SHA-256。两张表均将 ZIP 结构、对齐填充与签名块合并单列，便于核对总字节数。减少值为正时表示变小。

```bash
python3 tool/android/apk_sizes.py before.apk after.apk build/size/arm64-v8a
```

在工作分支手动运行 Release 工作流不会发布版本。引用的同仓库 Release 运行需保有 `Shiori-android-apks` 产物。

| `compare_run` | `candidate_run` | 工作分支的行为 |
| --- | --- | --- |
| 留空 | 留空 | 常规 Android、Windows 构建 |
| 基准运行 ID | 留空 | 构建当前代码，执行设备对比和 Windows 启动检查 |
| 基准运行 ID | 候选运行 ID | 复用两组签名 APK 执行设备对比 |
| 留空 | 候选运行 ID | 只测已有候选包的启动和离线播放，每台设备预热一次并测量一次 |

工作流会为每个 ABI 新建一台 SDK 模拟器，依次安装同签名的旧通用包、旧分架构包和新分架构包。若两个分包版本码相同，追加新旧、旧新两轮，观察顺序的影响。Android 11 和 Android 15 的 Google APIs 镜像分别使用 ARM32 和 ARM64 指令翻译，Android 15 的 AOSP 镜像直接执行 x86_64。每次安装后记录目录占用、八次进程冷启动、首屏截图和进程内存，首轮单列。`am start -W` 的 TotalTime 反映系统启动计时，首页是否可用需要另看截图。模拟器结果仅适合在同一环境中比较。

启用 `--playback` 时还会采集每个安装批次首轮启动的 `home-warmup.csv`。它记录从宿主发出启动命令到截屏返回的时间和画面中部的 RGB 摘要。对照最后一次首页截图，可得到首页首次匹配时间的上界。此时间包含强制结束进程、ADB 及截屏延迟。其余七次计入冷启动的轮次不做连续截屏。

`compare_releases.py --playback` 会在最后一个 APK 上检查离线播放。仅在一次性、支持 `adb root` 的空白 SDK 模拟器中运行。脚本会关闭网络，用 FFmpeg 生成运动色条和静音测试流，写入临时下载记录，通过正式界面打开剧场。

- 用 H.264/AAC 的 TS 播放列表测试 Sub。切换到 Dub 后，验证 HEVC/AAC 的 fMP4 播放列表、不同的色条、片长和音轨记录，并在画面内横向拖动检查跳转。另用 WebM 文件验证 VP9 和 AV1 解码。
- Pillow 检查截屏中的运动。测试还要求应用写回正数进度与片长。首次检出时间包含轮询和截图延迟。测试工具与样片不进入 APK。音轨切换检查针对同一集的两个本地版本，不涉及实际扬声器输出。
- Windows 作业在启用对比时使用系统工具展开 ZIP，检查首次绘制后窗口可见且能响应。

## 可选的 x86_64 EGL 修复

部分 Android 模拟器拒绝值为零的 `EGL_CONTEXT_FLAGS_KHR`。上游 [mpv 6b8bd807](https://github.com/mpv-player/mpv/commit/6b8bd8072fc2abcc14183f91e31f5823481e5614) 在首次创建上下文失败后，去掉该属性再试一次。修复保留 GPU 渲染和原有解码配置。仅在配置 `shioriX64Mpv` 时供含 x86_64 的构建使用。ARM、Windows 和默认本地构建无需运行此脚本。

在 Linux x86_64 上从仓库根目录运行。使用 Python 3.12、Ninja、pkg-config、GNU tar、patch、curl、unzip、系统 C 编译器和 Android SDK 命令行工具。NDK r25c 只用于复建该播放器，应用本身仍使用 Flutter 指定的 NDK。

```bash
sdkmanager 'ndk;25.2.9519653'
work="$(mktemp -d)"
python3 tool/android/build_mpv_x64.py "$work/mpv" --jobs 2
export ORG_GRADLE_PROJECT_shioriX64Mpv="$work/mpv/fallback.so"
```

保持环境变量并按常规流程构建 Release APK。取消变量后恢复随包提供的播放器。macOS 和 Windows 主机可在 Linux x86_64 容器或 WSL 中生成该文件，再把变量设为主机构建可以访问的绝对路径。脚本使用独立临时目录，输出目录必须尚不存在。可通过 `--cache` 指定下载缓存，所有输入均校验 SHA-256。

脚本从 [mpv 78d4374](https://github.com/mpv-player/mpv/tree/78d43740f52db817d98bcf24fb30a76ab6fa13ff) 编译，复用官方 `debug-symbols-default.zip` 内的静态依赖，应用 media-kit 源码中的 JavaVM 补丁，保留原始构建的版本、时间和配置文本供逐字节比对。加入 `--verify-control` 可额外生成 `upstream.so` 和未回移 EGL 补丁的 `rebuilt.so`。脚本校验对照库与官方库的 SHA-256 完全一致。下列摘要对应 APS2 处理之前的文件。

| x86_64 libmpv | 字节 | SHA-256 |
| --- | ---: | --- |
| 官方与对照 | 15,816,336 | `f030e9a1a4d4664e89d7160a3d4528cd5875ee023ff6262e16e95aac28ffaec5` |
| EGL 修复 | 15,816,368 | `16404ebe8c02a9982326fc6e083302efa1f8727456f1564e4b1914f2e0b7484f` |

## 对应源码与重新链接

完整许可见仓库根目录的 `NOTICES`。mpv 使用 `-Dgpl=false`，按 LGPL 2.1 或更高版本授权。FFmpeg n6.0 使用 `--disable-gpl --disable-nonfree --enable-version3`，按 LGPL 3 或更高版本授权。default 采用 FFmpeg 内置的 VP8、VP9、Vorbis 和 Ogg 支持。视频解码还使用 dav1d 1.2.0，网络及解析使用 Mbed TLS 3.4.0 和 libxml2 2.10.3，字幕使用 libass 0.17.1、FreeType 2.13.0、FriBidi 1.0.12 和 HarfBuzz 7.2.0。Android 辅助库对应 [media-kit-android-helper 42054e5](https://github.com/media-kit/media-kit-android-helper/tree/42054e5d479f39ccbb0ae604862e2bcaf59b74c2)。

发行时应向接收者提供对应版本的 Shiori 源码、构建脚本、许可和原生依赖源码。收集脚本保留源归档、校验值、上游地址和补丁，不发布版本。解压后可通过 `sha256sum -c SHA256SUMS.txt` 校验。

```bash
python3 tool/android/collect_native_sources.py /tmp/shiori-native-sources.zip
```

1. 使用对应版本的 Shiori 代码和源包内 `sources` 目录。在仓库外的全新临时目录解压源码。不要直接调用上游 `patch.sh` 和 `bundle_default.sh`，它们会重置 Git 工作树或清空构建目录。手工应用 `buildscripts/patches` 中 mpv 的 JavaVM 补丁以及 FFmpeg 的 HLS 分片定位和 DASH 基地址补丁。`buildscripts/flavors/default.sh`、`include/depinfo.sh` 和 `scripts` 记录了编译参数及依赖顺序。
2. 替换或修改库时，在自己的构建副本中应用源码改动，按上述脚本重新编译目标 ABI 的静态依赖与共享库，保留 `libmpv.so` 的公开接口和 `mpv_lavc_set_java_vm`。若仅修改 x86_64 的 mpv，可复用上述 Python 脚本中的编译与链接步骤，按改动更新本地校验值。
3. 在自己的 Shiori 构建副本中，将 `media_kit_libs_android_video` 指向本地插件副本。插件 Android 构建脚本可改用包含替换库的本地 JAR，保留原有 `lib/<ABI>/libmediakitandroidhelper.so` 和其他 ABI。取消 `shioriX64Mpv` 并在副本中停用针对预置文件摘要的打包处理，即可直接打包自行编译的库。用自己的密钥签名并在独立设备安装。官方签名的已安装应用无法直接升级为不同密钥签名的构建。
