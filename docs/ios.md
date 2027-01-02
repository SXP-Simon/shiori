# Install Shiori on iPhone or iPad

**English** · [简体中文](ios.zh-CN.md) · [All platforms](../README.md)

Shiori runs on **iOS or iPadOS 13 or later**. Signing tools may require a newer OS. In [the latest release](https://github.com/umbrae-lab/shiori/releases/latest), expand **Assets** and download the file ending in `-ios-unsigned.ipa`. Use a computer and your own Apple Account to sign and install this IPA on a physical device. A free account works for personal use.

## Install the IPA with AltStore Classic

1. On your computer, follow the AltServer guide for [macOS](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos) or [Windows](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows). On Windows, check the guide’s iTunes and iCloud requirements first.
2. Connect your unlocked device by USB and trust the computer. In AltServer, select **Install AltStore** and choose your device. Use **AltStore Classic** to install your own IPA.
3. On the device, trust your signing account under **Settings → General → VPN & Device Management** if prompted. On iOS or iPadOS 16 or later, turn on **Settings → Privacy & Security → Developer Mode** and follow the restart prompts.
4. Save the IPA in **Files** on the device. Keep AltServer running and the device connected by USB or on the same Wi-Fi network. Open **AltStore → My Apps → +**, select the IPA and wait for Shiori to appear on the Home Screen.

## Renew or update without deleting Shiori

**Refresh before the signing profile expires.** Free profiles last seven days. In AltStore, choose **My Apps → Refresh All** while connected to AltServer. If AltStore has expired, [reinstall it over the existing copy](https://faq.altstore.io/altstore-classic/altserver) first. With xtool, repeat the install command. With Xcode, run the project again. [Apple’s free account limits](https://developer.apple.com/help/account/basics/about-your-developer-account/) include three apps per device.

**To get a new version**, download the new IPA from GitHub or select **Settings → App updates → Download unsigned IPA** in Shiori. Save it to Files and sign it again using the same tool and account. Keep the same bundle identifier and install over the existing copy. Deleting Shiori can erase local data and offline downloads. If you built from source, build the new release with the same signing settings.

## Install the IPA with xtool

Follow the [Linux or Windows Subsystem for Linux (WSL) guide](https://github.com/xtool-org/xtool/blob/1.26.0/Documentation/xtool.docc/Installation-Linux.md) or the [macOS guide](https://github.com/xtool-org/xtool/blob/1.26.0/Documentation/xtool.docc/Installation-macOS.md). Linux needs `usbmuxd`. WSL also needs USB forwarding. With [xtool 1.26.0](https://github.com/xtool-org/xtool/releases/tag/1.26.0), the [install command](https://github.com/xtool-org/xtool/blob/1.26.0/Sources/XToolSupport/InstallCommand.swift) takes the prebuilt IPA directly. You can skip `xtool setup` for this task.

Connect and unlock the device, trust the computer and enable Developer Mode as described above. From the download folder, run these commands with your actual filename. Skip the login command if already signed in. Enter your password and verification code only at the interactive prompts.

```sh
xtool devices --usb --no-wait
xtool auth login --mode password
xtool install --usb 'Shiori-v0.0.6-ios-unsigned.ipa'
```

If no device appears, check USB pairing and forwarding. For multiple devices, add `--udid <device-id>` after `install`. Password login uses unofficial Apple interfaces that may change. If it fails, try AltStore Classic or Xcode.

## Build from source with Xcode on macOS

1. Install Xcode, CocoaPods and the [Flutter version used by CI](../.github/workflows/platforms.yml). Connect the device. From the root of the Shiori source tree, run the following commands.

   ```sh
   version=$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d+ -f1)
   flutter pub get --enforce-lockfile
   flutter build ios --release --config-only --no-codesign --no-pub \
     --build-name="${version%%-*}" --dart-define="SHIORI_VERSION=$version"
   open ios/Runner.xcworkspace
   ```

   Flutter configures CocoaPods when needed. If the workspace is missing the Pods project, run `(cd ios && pod install)` from the repository root and reopen the workspace. The numeric build name is for iOS. Shiori uses the full version to check for updates.
2. Add your Apple Account in Xcode settings. Select the **Runner** target, open **Signing & Capabilities**, enable automatic signing and choose your **Personal Team**. If the bundle identifier is taken, choose a unique one and keep it for upgrades.
3. In **Product → Scheme → Edit Scheme → Run → Info**, set **Build Configuration** to **Release**. Select your device and run the app. Follow the trust and Developer Mode prompts. Stop the Xcode session and open Shiori from the Home Screen to verify it launches independently.

## Check the installation

Try playing an episode, rotating the device and exporting a screenshot to Files. Open `shiori://anilist/anime/1` in Safari to test AniList links. Shiori uses the AniList PIN flow for sign-in. See the [Apple player guide](../tool/apple/README.md) for licenses, sources and instructions for replacing the player.

CI checks the unsigned package and runs playback tests in the iOS simulator. Personal signing, upgrades and renewal on a physical device still need verification.
