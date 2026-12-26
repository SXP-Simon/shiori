# Shiori iOS 安装指南

Shiori 支持 iOS 和 iPadOS 13.0 及以上版本。请在 [GitHub Releases](https://github.com/SXP-Simon/shiori/releases) 下载 `Shiori-<标签>-ios-unsigned.ipa`。这是供个人签名的真机安装包，需要用个人 Apple 账户签名后安装。请按下列路径之一操作。免费 Apple 账户即可使用个人开发签名，无需购买 Apple Developer Program 会员资格。

## 推荐途径

- **使用现成的 IPA（macOS 或 Windows）**。按 [AltStore Classic 官方指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-classic) 为电脑安装 AltServer，再为已解锁的 iPhone 或 iPad 安装 AltStore。按屏幕提示信任电脑和开发者，并在 iOS/iPadOS 16 或更新版本的「设置 → 隐私与安全性 → 开发者模式」中开启开发者模式。然后在 AltStore 的「My Apps」里点「+」，选择之前下载的 IPA。Windows 的 Apple 软件依赖等前置条件以 AltStore 官方指南为准。
- **使用源码（macOS）**。将设备连接到 Mac，安装 Xcode 和 CocoaPods，并使用仓库 CI 指定的 Flutter 版本。按下节配置 Release，安装后即可从主屏幕单独启动。

免费签名的描述文件通常在签发后 **7 天** 到期。AltStore 用户可在同一网络下让 AltServer 保持运行，并在「My Apps」中刷新。Xcode 用户可连接设备后再次运行。更新时请继续使用同一签名账户、工具和 Bundle Identifier，以保留当前安装和本地数据。免费账户的设备、App ID 和应用数量也受 Apple 配额限制。[查看 Apple 的免费账户限制](https://developer.apple.com/support/compare-memberships/)

## 用 Xcode 从源码安装

1. 在仓库根目录生成与发布包一致的版本配置。预发布后缀用于应用内更新判断，iOS 系统的版本号只保留数字。

   ```sh
   version=$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d+ -f1)
   flutter pub get --enforce-lockfile
   flutter build ios --release --config-only --no-codesign --no-pub \
     --build-name="${version%%-*}" --dart-define="SHIORI_VERSION=$version"
   open ios/Runner.xcworkspace
   ```

2. 在 Xcode 选择 Runner target 的「Signing & Capabilities」，启用自动签名并选择 Apple 账户的 Personal Team。若 Xcode 提示标识符已被占用，把 Bundle Identifier 改成自己的唯一值。
3. 在「Product → Scheme → Edit Scheme → Run → Info」把 Build Configuration 设为 **Release**，选择真机后运行。首次安装时按系统提示信任开发者并启用开发者模式。停止 Xcode 运行后再从主屏幕打开一次，确认可以独立启动。默认的 Debug 适合连着 Xcode 调试，在 iOS 14 及以上无法直接从主屏幕启动。

## xtool（Linux、WSL 或 macOS）

xtool 可以为已有的 `.ipa` 自动配置描述文件、重新签名并安装到已连接的设备。**请使用已经构建好的 Shiori IPA**。Shiori 的源码构建使用 Flutter、Xcode 和 CocoaPods。

以下命令适用于已核对的 [xtool 1.26.0](https://github.com/xtool-org/xtool/releases/tag/1.26.0)。`install` 直接处理已编译的 IPA，只需要账户授权和设备连接。`setup` 还会为编译 Swift 应用安装开发 SDK，使用本页的 IPA 时可以跳过。

1. 按 [xtool 平台指南](https://xtool.sh/) 安装命令行工具。Linux 需要 usbmuxd，WSL 还要按指南配置 USB 转发。用 USB 连接已解锁的设备，点「信任」，按系统提示启用开发者模式。
2. 在下载目录中检查连接，再在终端提示中完成 Apple 账户登录和双重验证。已登录可跳过第二条。密码仅在本机交互提示中输入，避免写入命令历史。将包名换成实际下载的版本。

   ```sh
   xtool devices --usb --no-wait
   xtool auth login --mode password
   xtool install --usb 'Shiori-v0.0.5-pre.1-ios-unsigned.ipa'
   ```

3. 设备列表为空时，先检查 USB 配对与转发。连接多台设备时，可在 `install` 后加 `--udid <设备标识符>`。到期前，用同一账户重新执行安装命令。xtool 的免费签名依赖 Apple 的非公开服务，可能随接口变化而失效。遇到授权问题可改用上面的 AltStore 或 Xcode 途径。

命令选项与[上游安装逻辑](https://github.com/xtool-org/xtool/blob/1.26.0/Sources/XToolSupport/InstallCommand.swift)已核对。仍需在真实设备上完成一次个人重签、升级和续期验证。

## 真机检查

首次打开后，可尝试进入播放页，选择网络源并开始播放，测试全屏与旋转。播放器截图通过系统文件选择器导出。在 Safari 打开 `shiori://anilist/anime/1` 可以检查 AniList 内容链接，AniList 登录使用应用内已有的 PIN 流程。播放器的许可、对应源码与更换方法见 [Apple 播放器源码说明](../tool/apple/README.md)。
