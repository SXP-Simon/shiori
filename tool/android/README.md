# Android Release 构建与验证

在项目根目录使用 Flutter 3.44.8、JDK 17 和 Android SDK 36。复现 CI 的分架构 APK 或通用包时，先按下文的[播放器构建步骤](#android-播放器构建)准备相应架构的动态库。

```bash
sdkmanager 'ndk;28.2.13676358' 'cmake;3.22.1'
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
export PATH="$ANDROID_HOME/cmake/3.22.1/bin:$PATH"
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
- Android Release 使用 `--omit-display-italic`，只从暂存副本和两份清单中移除没有页面引用的 Playfair Display 斜体文件。标题使用正体，AniList 和 Bangumi 的斜体正文使用文楷或等宽字体。保留文楷两种完整字重、Playfair 正体和全部许可。组件库及其他平台的字体不变。若新增斜体标题或改动富文本的字体，请先从 `android/app/build.gradle.kts` 去掉该选项，并复查 `FontManifest.json`。
- Flutter 的 `NOTICES.Z` 本身是 gzip。Android Release 复用同一个 SDK 的 `zipalign -z` 压缩其中的 Deflate 数据，保留 gzip 头、校验值和原始长度。只有文件变小且解压后逐字节一致才替换。`archive` 仅供构建工具读写中间 ZIP，无需在设备上安装解压组件。
- 组件库保留全字形 TTF，生成方法见 [Shiori UI](https://github.com/umbrae-lab/shiori-ui/blob/f95ba0d3b666bb8b93149b59d5f9f6205c98164d/tool/prepare_shiori_text.py)。使用 SDK 的 `zipalign -z` 对 Flutter 资源（包括字体、图标和着色器）重新做 Deflate 压缩。只有解压内容逐字节相同且确实变小时才替换暂存文件。此步骤会增加全量构建时间。
- 本地化委托使用 Flutter 提供的中英文实现。更新 intl 或新增界面语言时，检查 `lib/l10n/framework_localizations.dart` 和 `tool/generate_date_formats.dart`，运行 `dart tool/generate_date_formats.dart`，再用 `flutter test test/framework_localizations_test.dart` 对照 Flutter 的默认实现。

Shiori 使用 [media-kit v1.1.7 的 default 构建](https://github.com/media-kit/libmpv-android-video-build/tree/fe8c3ac1a91c09aa6fb1deccbc833f1bafa54768/buildscripts)。构建流程在 APK 对齐和签名前处理原生库。Android 6.0 起支持 [APS2 动态重定位表](https://android.googlesource.com/platform/ndk/+/main/docs/BuildSystemMaintainers.md#relr-and-relocation-packing)与 GNU 哈希，本项目最低版本为 Android 7.0。

- CI 的三个 Android 播放器由 NDK LLD 在链接时直接生成 APS2 与 GNU 哈希。保留 mpv 编译优化级别和安全的相同代码折叠。按函数和数据分段，启用链接器 `--gc-sections` 与 `-O2`，用版本脚本只将 [FFmpeg 私有定义](https://github.com/FFmpeg/FFmpeg/blob/ea3d24bbe3c58b171e55fe2151fc7ffaca3ab3d2/doc/developer.texi#L196-L222)（`ff_*`）设为局部。FFmpeg 的公开接口及 mpv、JNI 导出保留。
- Android 网络库使用 Flutter 对应的 NDK 28.2.13676358 和 CMake 3.22.1 构建。`ech_http` 0.2.4 的 ARM64 产物经 SHA-256 核对后使用相同的 APS2 压缩。未知版本保留原库，正式 CI 校验产物摘要。
- 对预编译的 ARM64 和 x86_64 Flutter、media_kit helper 及未指定替换库时的原版播放器，`pack_libraries.dart` 保留 GNU 哈希，移除冗余的 SysV 哈希表，按原有顺序写入 APS2。保留可执行代码、数据虚拟地址、导入索引和异常展开信息。LLD 生成的播放器只核对并复制。

现场回溯可能只显示这些私有函数的地址。CI 通过剥离后的 SHA-256 核对播放器，并从此次链接的 ELF 为各架构生成 `libmpv.<ABI>.debug`，与 Dart 符号一起单独归档。播放器修复可能改变原库中的函数地址，请勿混用上游调试文件。保留对应构建的符号，使用 NDK 的 LLVM 工具定位问题。

```bash
llvm-symbolizer --obj=libmpv.arm64-v8a.debug --inlines 0x8b3174
```

上例使用的是本版 `ff_mov_read_stsd_entries` 的相对地址。排查崩溃时，请替换成 Android tombstone 中的相对 PC。也可用运行时 PC 减 `dlpi_addr` 得到相对 PC。若日志提供的是 PC 减 `dli_fbase`，需加回首个 LOAD 段的虚拟地址。用 `llvm-readelf -lW` 查看对应包内的库。CI 生成的 ARM64 播放器首段地址为 `0`，同包内的 Flutter、media_kit helper 依次为 `0xa0000`、`0x8000`。

只有已核对的输入和输出 SHA-256 可以通过处理。未知库原样保留。显式指定替换库时，上游或本地库摘要不匹配会终止构建。升级依赖时，先在隔离构建中对照解码后的全部重定位三元组、动态符号、段对齐、代码和展开表，再用最低 API 和 16 KiB 页设备测试加载、回溯与播放，最后更新摘要。不要只复制一次构建打印出的哈希。

## CI 构建与测试输入

[Release 工作流](../../.github/workflows/release.yml)会生成 Android APK、Windows ZIP、Linux amd64 DEB、macOS 两种架构的 ZIP 和 iOS 无签名 IPA，以及 Android 与 Apple 播放器源码包。各平台安装包均可从[最新稳定版](https://github.com/umbrae-lab/shiori/releases/latest)下载。安装方法见[项目说明](../../README.zh-CN.md)与 [iOS 安装指南](../../docs/ios.zh-CN.md)。

在分支上手动运行只生成产物。可选的 `tag` 使用 `pubspec.yaml` 中去掉构建号的版本并加上 `v`，例如 `v0.0.5-pre.1`。填写时须与应用版本一致。选择 `ports_only` 时关闭对比输入，工作流仅构建 Linux、macOS、iOS 和 Apple 播放器源码包。也可直接运行 [Linux 与 Apple 工作流](../../.github/workflows/platforms.yml)，其唯一输入为可选的 `tag`。版本标签会在关闭测试输入时触发发布。

## 体积与设备对比

使用 Python 3.11 或更高版本分析同一架构的两个已签名安装包。输出的 `-groups.csv` 按模块统计，`-files.csv` 列出每个 ZIP 条目的原始长度、包内长度、压缩方式、数据偏移及解压后的 SHA-256。两张表均将 ZIP 结构、对齐填充与签名块合并单列，便于核对总字节数。减少值为正时表示变小。

```bash
python3 tool/android/apk_sizes.py before.apk after.apk build/size/arm64-v8a
```

在工作分支使用下列对比输入，并关闭 `ports_only`。指定对比或候选运行 ID 时请选择分支，标签上的此类测试会跳过构建和发布。引用的同仓库 Release 运行需保有 `Shiori-android-apks` 产物。可用 `emulator_gpu` 指定测试机的渲染方式。默认在 Xvfb 中使用 Mesa llvmpipe，也可选模拟器自带的 SwiftShader。此项仅影响设备检查。

| `compare_run` | `candidate_run` | 工作分支的行为 |
| --- | --- | --- |
| 留空 | 留空 | 常规 Android、Windows、Linux、macOS 和 iOS 构建 |
| 基准运行 ID | 留空 | 构建当前代码，执行设备对比和 Windows 启动检查 |
| 基准运行 ID | 候选运行 ID | 复用两组签名 APK 执行设备对比 |
| 留空 | 候选运行 ID | 只测已有候选包的启动和离线播放，每台设备预热一次并测量一次 |

若要单独比较同一分包的原生库压缩方式，在工作分支上勾选 `compare_packaging`，两个运行 ID 均留空。工作流会用运行器的临时调试密钥生成两套 Release 分包，跳过正式签名、Windows 和发布。对照包仅保存一天。构建任务会在临时 Gradle 初始化脚本中设置 `useLegacyPackaging`。先核对两包除清单外所有条目的内容、每个原生库的压缩方式和直接映射的 16 KiB 对齐，再按压缩、映射、映射、压缩、压缩、映射顺序实装。只有直接映射组的最后一轮会运行播放检查。可用 `python3 tool/android/apk_sizes.py compressed.apk mapped.apk build/size/control --check-packaging` 复核两份分包。

常规设备对比会为每个 ABI 新建一台 SDK 模拟器，依次安装同签名的旧通用包、旧分架构包和新分架构包。若两个分包版本码相同，追加新旧、旧新两轮，观察顺序的影响。Android 11 和 Android 15 的 Google APIs 镜像分别使用 ARM32 和 ARM64 指令翻译，Android 15 的 AOSP 镜像直接执行 x86_64。每次安装后记录目录占用、八次进程冷启动、首屏截图和进程内存，首轮单列。`am start -W` 的 TotalTime 反映系统启动计时，首页是否可用需要另看截图。模拟器结果仅适合在同一环境中比较。

启用 `--playback` 时还会采集每个安装批次首轮启动的 `home-warmup.csv`。它记录从宿主发出启动命令到截屏返回的时间和画面中部的 RGB 摘要。对照最后一次首页截图，可得到首页首次匹配时间的上界。此时间包含强制结束进程、ADB 及截屏延迟。其余七次计入冷启动的轮次不做连续截屏。

全部计时轮次结束后，脚本会再次冷启动候选 APK，单独在 `launch/` 下保存画面变化时的原始 PNG。`frames.csv` 记录截屏返回时间、画面中部占比最大的颜色和像素数，便于检查原生启动页、Flutter 首帧和首页的配色衔接。较短的过渡可能落在两次采样之间。

`compare_releases.py --playback` 会在最后一个 APK 上检查离线播放。仅在一次性、支持 `adb root` 的空白 SDK 模拟器中运行。脚本会关闭网络，用 FFmpeg 生成运动色条和静音测试流，写入临时下载记录，通过正式界面打开剧场。

- 用 H.264/AAC 的 TS 播放列表测试 Sub，同时检查外置 WebVTT 中日混排字幕的语义和画面像素。切换到 Dub 后，验证 HEVC/AAC 的 fMP4 播放列表、不同的色条、片长和音轨记录，并在画面内横向拖动检查跳转。跳转进度需要显著超过截图间隔和两条播放记录的时间差，防止误将定期存盘计作跳转。另用 WebM 文件验证 VP9 和 AV1 解码。
- Pillow 检查截屏中的运动。测试还要求应用写回正数进度与片长。首次检出时间包含轮询和截图延迟。测试工具与样片不进入 APK。音轨切换检查针对同一集的两个本地版本，不涉及实际扬声器输出。
- 从 Android 版本码 60000 开始，脚本在 AV1 播放中打开截图预览，分别保存原画和带字幕的 PNG，检查分辨率、色条、字幕位置和可见像素，再确认退出预览后视频继续运动。对声明支持画中画的镜像，另检查系统是否进入画中画模式并保留截图。
- 视频验证结束后，使用应用界面切换简体中文和深色主题。检查设置、放送表、AniList、书签匣、首页的页面语义和截图，并重启进程核对偏好是否保留。
- Windows 作业在启用对比时使用系统工具展开 ZIP，检查首次绘制后窗口可见且能响应。

### 播放控制检查

双击画面中央应暂停或继续，点上下边缘应显示控制栏。内嵌播放把播放和下一集放在左下，保留可调整的快进步长。通过「更多」打开截图，在同一预览中保存带字幕和原画两个版本。检查手势、倍速、音轨、字幕和快捷键时记录使用的轨道与设置。修改布局时同步调整验收路径，保留针对历史 APK 的分支。

从 Android 版本码 190000 开始，支持画中画的模拟器还会在 AV1 播放时执行以下步骤。

1. 按 Home 并核对 `dumpsys activity` 中的应用和窗口模式。在 `pip-first.png` 和 `pip.png` 中定位小窗大小的色条区域，要求有连续运动。
2. 启动[无声测试助手](focus_probe/FocusProbe.java)，请求临时音频焦点。核对前台 Activity、授予与释放事件，期间抢回焦点、降音量或丢失日志都会使检查失败。
3. 分别比较 `pip-interrupted.png`、`pip-held.png` 和 `pip-released.png`。音频打断期间和结束后都应保持暂停。黑屏、窗口消失或继续播放都不通过。另在设备上切回应用，确认可以手动恢复。

验收工具使用 JDK 17 或 21、Android SDK 平台 35 和 Build Tools 36。设置 `JAVA_HOME`、`ANDROID_HOME`，安装 FFmpeg 和 Pillow。`python3 -B -m unittest discover -s tool/android` 可在宿主机验证判断逻辑。设备验收使用上表的 `candidate_run`。助手在临时目录中生成、签名并安装到本次验收使用的空白模拟器。它没有网络或录音权限，不使用产品签名。工具拒绝覆盖同名包，只卸载本轮创建的版本。该检查模拟音频焦点变化，真实通话、蓝牙耳机和厂商后台限制还需要在对应设备上验证。

## Android 播放器构建

部分 Android 模拟器拒绝值为零的 `EGL_CONTEXT_FLAGS_KHR`。上游 [mpv 6b8bd807](https://github.com/mpv-player/mpv/commit/6b8bd8072fc2abcc14183f91e31f5823481e5614) 在首次创建上下文失败后，去掉该属性再试一次。修复保留 GPU 渲染和原有解码配置。

Android 切换到视频输出时，mpv 可能从首帧前一秒开始重新读流。原版 FFmpeg n6.0 的 HLS 解复用器可能拒绝早于首段的时间，造成暂停在零秒。fMP4 切换或拖动时，过期的片段索引还可能使播放直接结束。[FFmpeg 补丁](ffmpeg-hls.patch)回移了上游的起点处理、关键帧时间修正和 MOV 分片索引重置及释放逻辑。它不修改解码器、画面输出方式或应用的播放状态。

CI 为 arm64-v8a、armeabi-v7a 和 x86_64 指定重建库。本地 Android 构建默认使用插件自带的播放器，可能在部分设备上遇到上述问题。Windows 使用插件自带的播放器。Linux 使用系统 libmpv。macOS 和 iOS 的播放器构建见 [Apple 播放器源码说明](../apple/README.md)。

在 Linux x86_64 上从仓库根目录运行。使用 Python 3.12、GNU Make、Ninja、pkg-config、GNU tar、patch、curl、unzip、系统 C 编译器和 Android SDK 命令行工具。NDK r25c 只用于复建该播放器，应用本身仍使用 Flutter 指定的 NDK。

```bash
sdkmanager 'ndk;25.2.9519653'
work="$(mktemp -d)"
for abi in arm64-v8a armeabi-v7a x86_64; do
  python3 tool/android/build_mpv.py "$work/$abi" --abi "$abi" \
    --cache "$work/inputs" --jobs 2 --unstripped
done
export ORG_GRADLE_PROJECT_shioriArmMpv="$work/armeabi-v7a/fallback.so"
export ORG_GRADLE_PROJECT_shioriArm64Mpv="$work/arm64-v8a/fallback.so"
export ORG_GRADLE_PROJECT_shioriX64Mpv="$work/x86_64/fallback.so"
```

保持环境变量并按常规流程构建 Release APK。取消变量后恢复随包提供的播放器。macOS 和 Windows 主机可在 Linux x86_64 容器或 WSL 中生成对应文件，再把变量设为主机构建可以访问的绝对路径。脚本使用独立临时目录，输出目录必须尚不存在。可通过 `--cache` 指定下载缓存，所有输入均校验 SHA-256。

脚本从 [mpv 78d4374](https://github.com/mpv-player/mpv/tree/78d43740f52db817d98bcf24fb30a76ab6fa13ff) 编译，复用官方 `debug-symbols-default.zip` 内的静态依赖，应用 media-kit 源码中的 JavaVM 补丁，保留原始构建的版本、时间和配置文本供逐字节比对。

构建时只重编 FFmpeg 的 `libavformat/hls.o` 与 `libavformat/mov.o`。脚本先应用 media-kit 的原始补丁，校验这两个目标文件剥离调试信息后与官方静态库里的文件逐字节相同，再应用 Shiori 的补丁并替换这两个成员。其余成员及解码器、协议、格式注册表均沿用原版。加入 `--verify-control` 可额外生成 `upstream.so` 和未引入上述改动的 `rebuilt.so`。脚本校验对照库与官方库的 SHA-256 完全一致。下列摘要对应剥离调试信息后的动态库。CI 要求修复版与 APK 内的播放器完全一致。

| libmpv | 字节 | SHA-256 |
| --- | ---: | --- |
| ARMv7 官方与对照 | 11,746,532 | `8aa2b23d16d941a8d685b8eb995b1cb31677ed3e28c55c776954eb1618ab1a2e` |
| ARMv7 修复版 | 11,337,444 | `fa9e8dae2cefe58d085f199616ad11724699784a45c3e764764db8ba9de5cee8` |
| ARM64 官方与对照 | 12,369,680 | `adf83fde58a9f6751ce6e83b9b187f651425d53ec0e20da04deb8dfb4aa775e1` |
| ARM64 修复版 | 11,659,480 | `7d8ee6d1d34b81bb07ffa5c6b5e56e415e236432391341c68297567d680bda4f` |
| x86_64 官方与对照 | 15,816,336 | `f030e9a1a4d4664e89d7160a3d4528cd5875ee023ff6262e16e95aac28ffaec5` |
| x86_64 修复版 | 15,106,304 | `6ddfb89e68a7c2ee5743a449f8ee588344a17de4cda644e58ae48a1ea207c671` |

## 对应源码与重新链接

完整许可见仓库根目录的 `NOTICES`。mpv 使用 `-Dgpl=false`，按 LGPL 2.1 或更高版本授权。FFmpeg n6.0 使用 `--disable-gpl --disable-nonfree --enable-version3`，按 LGPL 3 或更高版本授权。default 采用 FFmpeg 内置的 VP8、VP9、Vorbis 和 Ogg 支持。视频解码还使用 dav1d 1.2.0，网络及解析使用 Mbed TLS 3.4.0 和 libxml2 2.10.3，字幕使用 libass 0.17.1、FreeType 2.13.0、FriBidi 1.0.12 和 HarfBuzz 7.2.0。Android 辅助库对应 [media-kit-android-helper 42054e5](https://github.com/media-kit/media-kit-android-helper/tree/42054e5d479f39ccbb0ae604862e2bcaf59b74c2)。

发行时应向接收者提供对应版本的 Shiori 源码、构建脚本、许可和原生依赖源码。收集脚本保留源归档、校验值、上游地址和补丁，不发布版本。解压后可通过 `sha256sum -c SHA256SUMS.txt` 校验。

```bash
python3 tool/android/collect_native_sources.py /tmp/shiori-native-sources.zip
```

### 从播放器源码包重建 ARM64 库

使用 Linux x86_64、Bash、GNU tar、patch、GCC/G++、Make、Perl、Autoconf、Automake、autotools-dev、Libtool、m4、pkg-config、Python 3、Meson 1.2.3、Ninja 和 Android NDK r25c。`$ANDROID_HOME` 应为 SDK 的绝对路径，路径中不要有空格。从解压后的播放器源码包根目录运行。请用仓库外的新临时目录，不要运行上游的 `bundle_default.sh` 或 `patch.sh`。它们会删除已有目录或重置外层 Git 仓库。

```bash
set -euo pipefail
sha256sum -c SHA256SUMS.txt
src="$PWD/sources"
work=$(mktemp -d)
tar -xzf "$src"/libmpv-android-video-build-*.tar.gz --strip-components=1 -C "$work"
cd "$work/buildscripts"
mkdir deps sdk
ln -s "$ANDROID_HOME" sdk/android-sdk-linux
for dep in mbedtls dav1d libxml2 FFmpeg freetype fribidi harfbuzz libass mpv; do
  mkdir "deps/${dep,,}"
  tar -xzf "$src/$dep"-*.tar.gz --strip-components=1 -C "deps/${dep,,}"
done
for dep in ffmpeg mpv; do
  for diff in patches/"$dep"/*.patch; do
    patch --batch --fuzz=0 -p1 -d "deps/$dep" < "$diff"
  done
done
# 下列两行使用 Shiori 的播放器修复。重建上游原版时跳过。
patch --batch --fuzz=0 -p1 -d deps/ffmpeg < "$src/../tool/android/ffmpeg-hls.patch"
patch --batch --fuzz=0 -p1 -d deps/mpv < "$src/egl.diff"
# 源码包中没有 .git。按源档对应的标签保留各库的 ffversion 字符串。
printf '%s\n' n6.0 > deps/ffmpeg/VERSION
# r25c 提供 llvm-nm，不依赖兼容工具的别名。
sed 's/--ar=\$AR /--nm=llvm-nm --ar=$AR /' flavors/default.sh > scripts/ffmpeg.sh
sed -i 's/sudo chmod/chmod/' build.sh
unset ENCODERS_GPL
export NOCONFIGURE=1 cores=2 MAKEFLAGS=-j2
bash -e build.sh --arch arm64
ndk="$ANDROID_HOME/ndk/25.2.9519653/toolchains/llvm/prebuilt/linux-x86_64/bin"
"$ndk/llvm-strip" --strip-all prefix/arm64-v8a/lib/libmpv.so -o "$work/libmpv.so"
printf '%s\n' "$work/libmpv.so"
```

上例用于从所有库的源代码生成可替换的播放器。若要使用和 Shiori 相同的链接策略，在 `scripts/mpv.sh` 的 `meson setup` 前将下面的配置追加到其交叉文件的 `[built-in options]` 段。只在 mpv 这一步添加。将绝对路径替换为实际的版本脚本路径。脚本内容为 `{ local: ff_*; };`。

```ini
c_args = ['-ffunction-sections', '-fdata-sections']
c_link_args = ['-Wl,-O2,--icf=safe', '-Wl,-z,max-page-size=16384', '-Wl,--threads=1', '-Wl,--hash-style=gnu,--pack-dyn-relocs=android,--gc-sections', '-Wl,--version-script=/absolute/path/to/private.map']
```

默认配置保留 mpv 的 `-Dgpl=false`，FFmpeg 使用 `--disable-gpl --disable-nonfree --enable-version3`。重建播放器时无需编译独立的 `media-kit-android-helper`。

修改 mpv 后可在同一 `buildscripts` 工作目录执行 `bash -e build.sh --arch arm64 --clean -n mpv`，仅清理临时树中的 mpv 构建目录并复用已编译的静态依赖。再执行上面的剥离命令。省略 `--clean` 可能因交叉文件中的静态库默认值而只更新 `libmpv.a`。上游脚本会嵌入编译路径、时间和版本信息。libass 与 dav1d 从归档构建时，版本描述也会与 Git 检出不同。这些差异会影响文件摘要。复现发布用的固定摘要时，使用上文的 `build_mpv.py`。

### 用自己的播放器构建 APK

使用与源码包对应的 Shiori 代码。保留 `libmpv.so` 的公开接口和 `mpv_lavc_set_java_vm`。自编译的库可以按下列步骤打包。

1. 在仓库外复制一份 `media_kit_libs_android_video 1.3.8`，不要编辑 pub 缓存。把所需架构的 JAR 放入副本的 `android/libs`。每个架构保留 `lib/<ABI>/libmediakitandroidhelper.so` 并替换同一目录内的 `libmpv.so`，每个路径只保留一份。
2. 在副本的 `android/build.gradle` 中，将 `implementation fileTree(dir: "$buildDir/output", include: "*.jar")` 的目录改为 `"libs"`。移除 `task downloadDependencies` 整个任务及 `assemble.dependsOn(downloadDependencies)`。在应用根目录创建仅用于本次构建的 `pubspec_overrides.yaml`，填写副本的绝对路径。

   ```yaml
   dependency_overrides:
     media_kit_libs_android_video:
       path: /absolute/path/to/media_kit_libs_android_video
   ```

3. 取消上文的三个 `ORG_GRADLE_PROJECT_shiori…Mpv` 变量，执行 `flutter clean` 和 `flutter pub get`，然后运行文首的 APK 构建命令。构建工具会原样保留未知摘要的播放器，无需改动白名单。解包检查各架构库及版本，使用自己的密钥签名并在独立设备安装。官方签名的应用无法直接升级为不同密钥签名的构建。
