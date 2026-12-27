## 下载与安装

- **Android 7.0 及以上**　大多数手机选 [ARM64]({package}arm64-v8a.apk)。另有 [32 位 ARM]({package}armeabi-v7a.apk) 和 [x86_64]({package}x86_64.apk)。不确定时用[通用包]({package}universal.apk)。打开 `.apk`，按系统提示允许安装，可直接覆盖旧版。`.apk.gz` 供应用内更新使用。
- **Windows x64**　退出旧版，将 [Windows ZIP]({package}windows-x64.zip) 完整解压到新文件夹，运行 `shiori.exe`。
- **Linux x64**　在兼容的 Ubuntu 或 Debian 桌面系统上下载 [DEB]({package}linux-x64.deb)，在下载目录运行 `sudo apt install ./Shiori-{tag}-linux-x64.deb`。
- **macOS**　选择 [Apple 芯片（11+）]({package}macos-arm64.zip) 或 [Intel（10.15+）]({package}macos-x64.zip)。退出旧版，解压后将 `Shiori.app` 移到「应用程序」。应用使用临时签名，未经 Apple 公证。若首次打开受阻，请先核对来源和校验值，再到「系统设置 → 隐私与安全性」选择「仍要打开」（若有此选项）。
- **iOS 与 iPadOS 13 及以上**　下载[未签名 IPA]({package}ios-unsigned.ipa)，按 [iOS 安装指南]({source}/docs/ios.zh-CN.md) 用自己的 Apple 账户签名安装。免费签名通常每 7 天需续签。升级请沿用原签名账户和应用标识。

## Installation

- **Android 7.0+** — Most phones use [ARM64]({package}arm64-v8a.apk). Other options include [32-bit ARM]({package}armeabi-v7a.apk) and [x86_64]({package}x86_64.apk). If unsure, choose the [universal APK]({package}universal.apk). Open the `.apk` and follow the prompts to install or update. Shiori uses `.apk.gz` for in-app updates.
- **Windows x64** — Quit Shiori, extract the entire [Windows ZIP]({package}windows-x64.zip) to a new folder and run `shiori.exe`.
- **Linux x64** — Download the [DEB]({package}linux-x64.deb) on a compatible Ubuntu or Debian desktop. In the download folder, run `sudo apt install ./Shiori-{tag}-linux-x64.deb`.
- **macOS** — Choose [Apple silicon (11+)]({package}macos-arm64.zip) or [Intel (10.15+)]({package}macos-x64.zip). Quit Shiori, unzip and move `Shiori.app` to Applications. These builds are ad hoc signed and unnotarized. If blocked, verify the source and checksum before choosing **System Settings → Privacy & Security → Open Anyway**, if available.
- **iOS and iPadOS 13+** — Download the [unsigned IPA]({package}ios-unsigned.ipa) and follow the [iOS installation guide]({source}/docs/ios.md) to sign it with your Apple Account. Free signing usually needs renewal every seven days. Keep the same account and bundle ID for updates.

## 校验与源码 · Checksums and sources

[SHA-256]({download}/SHA256SUMS.txt) · [简体中文]({source}/README.zh-CN.md) · [English]({source}/README.md) · [许可声明 · Notices]({source}/NOTICES)

Android、macOS 和 iOS 版包含 libmpv（LGPL 2.1 或更高版本）和 FFmpeg（LGPL 3 或更高版本）。请配合同一标签的应用源码使用播放器源码和重新链接说明。

Shiori for Android, macOS and iOS includes libmpv (LGPL 2.1 or later) and FFmpeg (LGPL 3 or later). Use the app source from this tag with the corresponding player sources, notices and relinking instructions.

[Android 播放器源码 · Sources]({package}android-player-sources.zip) · [Android 说明 · Relinking]({source}/tool/android/README.md) · [Apple 播放器源码 · Sources]({package}apple-player-sources.zip) · [Apple 说明 · Relinking]({source}/tool/apple/README.md)
