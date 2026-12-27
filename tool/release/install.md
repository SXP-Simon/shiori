## 下载与安装

| 平台 | 下载 | 安装与升级 |
| --- | --- | --- |
| Android 7.0 及以上 | [ARM64（推荐）]({package}arm64-v8a.apk) · [32 位 ARM]({package}armeabi-v7a.apk) · [x86_64]({package}x86_64.apk) · [通用包]({package}universal.apk) | 大多数手机选 ARM64，不确定时选通用包。打开 APK，按提示允许安装，可覆盖旧版。 |
| Windows x64 | [ZIP]({package}windows-x64.zip) | 退出旧版，完整解压到新文件夹，运行 `shiori.exe`。保留同目录的 DLL 和 `data` 文件夹。 |
| Linux x64 | [DEB]({package}linux-x64.deb) | 在兼容的 Ubuntu 或 Debian 桌面系统上，从下载目录运行 `sudo apt install ./Shiori-{tag}-linux-x64.deb`。 |
| macOS | [Apple 芯片 11+]({package}macos-arm64.zip) · [Intel 10.15+]({package}macos-x64.zip) | 退出旧版，解压后将 `Shiori.app` 移到「应用程序」。 |
| iOS 与 iPadOS 13 及以上 | [未签名 IPA]({package}ios-unsigned.ipa) | 按 [iOS 安装指南]({source}/docs/ios.zh-CN.md)用自己的 Apple 账户签名安装。免费签名通常每 7 天需续签。升级请沿用原账户和应用标识。 |

- **Android** 的 `.apk.gz` 供应用内更新使用。手动安装请下载表中的 APK。
- **Linux** 包在 Ubuntu 24.04 构建。APT 会安装 GTK 3、`libgles2`、`libmpv2` 等依赖。保存登录信息需解锁系统密钥环。
- **macOS** 版使用临时签名，未经 Apple 公证。若首次打开受阻，请先核对来源和校验值，再到「系统设置 → 隐私与安全性」选择「仍要打开」（若有此选项）。升级后系统可能要求重新授权访问应用数据。

## Installation

| Platform | Download | Installation and updates |
| --- | --- | --- |
| Android 7.0+ | [ARM64 (recommended)]({package}arm64-v8a.apk) · [32-bit ARM]({package}armeabi-v7a.apk) · [x86_64]({package}x86_64.apk) · [Universal]({package}universal.apk) | Choose ARM64 for most phones or Universal if unsure. Open the APK and follow the prompts to install or update. |
| Windows x64 | [ZIP]({package}windows-x64.zip) | Quit Shiori, extract the entire archive to a new folder and run `shiori.exe`. Keep the DLLs and `data` folder alongside it. |
| Linux x64 | [DEB]({package}linux-x64.deb) | On a compatible Ubuntu or Debian desktop, run `sudo apt install ./Shiori-{tag}-linux-x64.deb` in the download folder. |
| macOS | [Apple silicon 11+]({package}macos-arm64.zip) · [Intel 10.15+]({package}macos-x64.zip) | Quit Shiori, unzip the archive and move `Shiori.app` to Applications. |
| iOS and iPadOS 13+ | [Unsigned IPA]({package}ios-unsigned.ipa) | Follow the [iOS installation guide]({source}/docs/ios.md) to sign with your Apple Account. Free signing usually needs renewal every seven days. Keep the same account and bundle ID for updates. |

- **Android** uses `.apk.gz` for in-app updates. Choose the APK above for manual installation.
- **Linux** builds use Ubuntu 24.04. APT installs GTK 3, `libgles2`, `libmpv2` and other dependencies. Unlock your system keyring to save sign-ins.
- **macOS** builds use ad hoc signatures and have no Apple notarization. If macOS blocks the first launch, verify the source and checksum before choosing **System Settings → Privacy & Security → Open Anyway**, if available. After an upgrade, macOS may ask for access to existing app data.

## 校验与源码 · Checksums and sources

[SHA-256]({download}/SHA256SUMS.txt) · [简体中文]({source}/README.zh-CN.md) · [English]({source}/README.md) · [许可声明 · Notices]({source}/NOTICES)

Android、macOS 和 iOS 版包含 libmpv（LGPL 2.1 或更高版本）和 FFmpeg（LGPL 3 或更高版本）。请配合同一标签的应用源码使用播放器源码和重新链接说明。

Shiori for Android, macOS and iOS includes libmpv (LGPL 2.1 or later) and FFmpeg (LGPL 3 or later). Use the app source from this tag with the corresponding player sources, notices and relinking instructions.

[Android 播放器源码 · Sources]({package}android-player-sources.zip) · [Android 说明 · Relinking]({source}/tool/android/README.md) · [Apple 播放器源码 · Sources]({package}apple-player-sources.zip) · [Apple 说明 · Relinking]({source}/tool/apple/README.md)
