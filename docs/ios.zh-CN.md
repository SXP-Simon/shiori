# 在 iPhone 或 iPad 上安装 Shiori

[English](ios.md) · **简体中文** · [全平台安装说明](../README.zh-CN.md)

Shiori 支持 **iOS 或 iPadOS 13 及以上版本**。签名工具可能要求更高的系统版本。请在[最新稳定版](https://github.com/umbrae-lab/shiori/releases/latest)展开 **Assets**，下载文件名以 `-ios-unsigned.ipa` 结尾的真机安装包。请在电脑上用自己的 Apple 账户签名后安装。个人使用时，免费账户即可。

## 用 AltStore Classic 安装 IPA

1. 在电脑上按 [macOS 指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos)或 [Windows 指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows)安装 AltServer。Windows 用户请先核对指南中的 iTunes 和 iCloud 要求。
2. 用 USB 连接已解锁的设备，点「信任」以允许电脑连接。在 AltServer 中点 **Install AltStore**，选择你的设备。安装自己的 IPA 请使用 **AltStore Classic**。
3. 如系统提示，请到设备的「设置 → 通用 → VPN 与设备管理」中信任自己的签名账户。iOS 或 iPadOS 16 及以上版本还需在「设置 → 隐私与安全性 → 开发者模式」中开启开发者模式，按提示重启并确认。
4. 把 IPA 保存到设备上的「文件」中。保持 AltServer 运行，让设备通过 USB 连接电脑，或与电脑连接同一 Wi-Fi。在 **AltStore → My Apps** 中点 **+**，选择 IPA，等 Shiori 出现在主屏幕上。

## 续签和升级时保留本地数据

**七天内记得续签。** 免费签名的描述文件自签发起七天后过期。连接 AltServer 后，在 AltStore 中点 **My Apps → Refresh All**。若 AltStore 已过期，可先[覆盖安装 AltStore](https://faq.altstore.io/altstore-classic/altserver)。xtool 用户可重新执行安装命令，Xcode 用户可重新运行项目。根据 [Apple 免费账户限制](https://developer.apple.com/help/account/basics/about-your-developer-account/)，每台设备最多安装三个个人签名应用。

**升级到新版本时**，从 GitHub 下载新版 IPA，或在 Shiori 的「设置 → 版本与更新」中点「下载未签名 IPA」。保存到「文件」后，用原来的工具和账户重新签名，保持 Bundle Identifier 不变，直接覆盖安装。删除 Shiori 可能丢失本地数据和离线下载。用源码安装的用户请沿用原签名设置构建新版。

## 用 xtool 安装 IPA

请按 [Linux 或 WSL（Windows 上的 Linux 子系统）指南](https://github.com/xtool-org/xtool/blob/1.26.0/Documentation/xtool.docc/Installation-Linux.md)或 [macOS 指南](https://github.com/xtool-org/xtool/blob/1.26.0/Documentation/xtool.docc/Installation-macOS.md)安装工具。Linux 需要 `usbmuxd`，WSL 还要配置 USB 转发。[xtool 1.26.0](https://github.com/xtool-org/xtool/releases/tag/1.26.0) 的[安装命令](https://github.com/xtool-org/xtool/blob/1.26.0/Sources/XToolSupport/InstallCommand.swift)可直接使用已构建的 IPA，本次安装可跳过 `xtool setup`。

连接并解锁设备，信任电脑，按上文要求开启开发者模式。在下载目录执行以下命令，将文件名换成实际下载的版本。已登录可跳过第二条命令。密码和验证码只在终端交互提示中输入。

```sh
xtool devices --usb --no-wait
xtool auth login --mode password
xtool install --usb 'Shiori-v0.0.6-ios-unsigned.ipa'
```

如果没有列出设备，请检查 USB 配对和转发。连接多台设备时，可在 `install` 后加 `--udid <设备标识符>` 选择设备。密码登录依赖 Apple 的非公开接口，可能随接口变化而失效。遇到登录问题时可尝试 AltStore Classic 或 Xcode。

## 在 macOS 上用 Xcode 从源码安装

1. 安装 Xcode、CocoaPods 和 [CI 使用的 Flutter 版本](../.github/workflows/platforms.yml)。连接设备后，在 Shiori 源码根目录执行以下命令。

   ```sh
   version=$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d+ -f1)
   flutter pub get --enforce-lockfile
   flutter build ios --release --config-only --no-codesign --no-pub \
     --build-name="${version%%-*}" --dart-define="SHIORI_VERSION=$version"
   open ios/Runner.xcworkspace
   ```

   Flutter 会按需配置 CocoaPods。如果工作区中缺少 Pods 项目，请在仓库根目录运行 `(cd ios && pod install)`，再重新打开工作区。iOS 系统只使用数字版本号，Shiori 使用包含预发布后缀的完整版本号检查更新。
2. 先在 Xcode 设置里添加自己的 Apple 账户，再选择 **Runner** 目标，打开 **Signing & Capabilities**，启用自动签名并选择个人账户的 **Personal Team**。若 Bundle Identifier 已被占用，请设置自己的唯一标识符，后续升级时继续使用。
3. 在 **Product → Scheme → Edit Scheme → Run → Info** 中将 **Build Configuration** 设为 **Release**，选择真机并运行。按系统提示信任开发者并启用开发者模式。停止 Xcode 运行后，从主屏幕打开 Shiori，确认能独立启动。

## 检查安装结果

可以播放一集视频，试试旋转屏幕并将截图导出到「文件」。在 Safari 中打开 `shiori://anilist/anime/1` 可检查 AniList 内容链接。Shiori 使用 AniList 的 PIN 流程登录。播放器许可、对应源码与更换方法见 [Apple 播放器源码说明](../tool/apple/README.md)。

CI 会检查未签名安装包，并在 iOS 模拟器中测试播放。个人签名、升级和续签仍需在真机上验证。
