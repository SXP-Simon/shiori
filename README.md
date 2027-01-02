# Shiori 栞

**English** · [简体中文](README.zh-CN.md) · [Downloads](https://github.com/umbrae-lab/shiori/releases/latest) · [Changelog](CHANGELOG.md)

Shiori is an anime app for Android, Windows, Linux, macOS and iOS. Check what airs today, pick up an episode where you left off, or follow a favorite voice actor to your next series.

![Shiori on desktop in the default Coral Rose theme with seasonal anime, recommendations and the navigation rail](docs/preview/desktop-rose-en.png)

| Home | AniList discovery | Settings |
| :---: | :---: | :---: |
| ![This season and For you in Coral Rose](docs/preview/home-rose-en.png) | ![Browse trending anime, manga, characters, staff and studios in Coral Rose](docs/preview/anilist-discovery-rose-en.png) | ![Coral Rose default theme, language and appearance controls](docs/preview/settings-rose-en.png) |

<details>
<summary>Loading placeholder, profile editor and personal statistics</summary>

| Loading the home feed | Profile editor | Personal statistics |
| :---: | :---: | :---: |
| ![First home frame in Coral Rose](docs/preview/rose-home.png) | ![Write a bio and choose an AniList accent](docs/preview/rose-edit-en.png) | ![Viewing time and genre preferences](docs/preview/rose-stats-en.png) |

</details>

## Get started

Choose the v0.0.8 installer for your device below. The [latest stable release](https://github.com/umbrae-lab/shiori/releases/latest) lists all assets.

| Platform | Download | Installation and updates |
| --- | --- | --- |
| Android 7.0+ | [ARM64 (recommended)](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-arm64-v8a.apk) · [32-bit ARM](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-armeabi-v7a.apk) · [x86_64](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-x86_64.apk) · [Universal](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-universal.apk) | Choose ARM64 for most phones or Universal if unsure. Open the APK and follow the prompts to install or update. |
| Windows x64 | [ZIP](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-windows-x64.zip) | Quit Shiori, extract the entire archive to a new folder and run `shiori.exe`. Keep the DLLs and `data` folder alongside it. |
| Linux x64 | [DEB](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-linux-x64.deb) | On a compatible Ubuntu or Debian desktop, run `sudo apt install ./Shiori-v0.0.8-linux-x64.deb` in the download folder. |
| macOS | [Apple silicon 11+](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-macos-arm64.zip) · [Intel 10.15+](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-macos-x64.zip) | Quit Shiori, unzip the archive and move `Shiori.app` to Applications. |
| iOS and iPadOS 13+ | [Unsigned IPA](https://github.com/umbrae-lab/shiori/releases/download/v0.0.8/Shiori-v0.0.8-ios-unsigned.ipa) | Follow the [iOS installation guide](docs/ios.md) to sign with your Apple Account. Free signing usually needs renewal every seven days. Keep the same account and bundle ID for updates. |

- **Android** uses `.apk.gz` for in-app updates. Choose the APK above for manual installation.
- **Linux** builds use Ubuntu 24.04. APT installs GTK 3, `libgles2`, `libmpv2` and other dependencies. Unlock your system keyring to save sign-ins.
- **macOS** builds use ad hoc signatures and have no Apple notarization. If macOS blocks the first launch, verify the source and checksum before choosing **System Settings → Privacy & Security → Open Anyway**, if available. After an upgrade, macOS may ask for access to existing app data.

To try [prereleases](https://github.com/umbrae-lab/shiori/releases), enable **Include prereleases** in **Settings → App updates**.

Release assets include `SHA256SUMS.txt`. Android, macOS and iOS bundle libmpv (LGPL 2.1 or later) and FFmpeg (LGPL 3 or later). The `android-player-sources.zip` and `apple-player-sources.zip` assets pair with the app source from the same tag. See the [notices](NOTICES), [Android relinking instructions](tool/android/README.md) and [Apple player source guide](tool/apple/README.md).

Shiori starts in English with Coral Rose as its default pink theme. Upgrades preserve your chosen palette. Switch to Simplified Chinese in **Settings → Language**. You can set title language and preferred audio separately.

<details>
<summary>Desktop and mobile views in the optional Azure theme</summary>

![Shiori on Windows with seasonal anime, recommendations and the navigation rail](docs/preview/desktop-azure-en.png)

| Home | AniList discovery | Settings |
| :---: | :---: | :---: |
| ![This season and For you](docs/preview/home-azure-en.png) | ![Browse trending anime, manga, characters, staff and studios](docs/preview/anilist-discovery-azure-en.png) | ![Azure theme, language and appearance controls](docs/preview/settings-azure-en.png) |

</details>

## Choose a viewing mode

Shiori asks you to pick a viewing mode on first launch. Switch anytime by tapping **Shiori ▾** on Home, or open **Settings → Watching & ecosystem → Viewing mode**. Switching keeps your bookmarks, watch history and downloads.

| Mode | Find and play | Track |
| --- | --- | --- |
| English catalog | Browse 9anime and choose original or dubbed audio, including Chinese/Japanese title search | Use AniList by default, or select Bangumi and confirm the matching season on the title page |
| Mainland | Browse the Bangumi schedule, explore titles or search the offline catalog | Keep a local list and optionally connect a Bangumi account |

Home opens with this season's shows. Tap **Explore** for Bangumi trends or the current AniList season. Pull to refresh, tap **Shuffle**, or scroll for more picks. Long-press or right-click a recommended poster to choose **Not interested**. Use **Recommendation preferences** to restore hidden titles or turn off personalization. Tap the history icon to continue watching in **Library**.

For Mainland playback, open **Settings → Watching & ecosystem → Playback sources** and browse KazumiRules or Animeko sources. Check the domains and enable only sites you trust and have permission to use. When you change episodes, Shiori tries a working source from this session first. Icons show when it’s searching, connecting, switching or buffering.

Built-in catalogs support virtual IPs from VPNs. You can also set a proxy just for these catalogs under **Connections**. Built-in KazumiRules automatically fail over to jsDelivr and Fastly mirrors if GitHub is unreachable, or you can choose **Browse via jsDelivr** directly.

Both modes use Auto for Bangumi by default. If titles, recommendations or artwork load slowly, open **Settings → Playback & system → Connections** to test each service. You can try **ECH** before saving the change.

[Learn about sources, sync, recommendations and network settings](docs/bangumi.md)

<details>
<summary>Mainland / Bangumi mode in Simplified Chinese (Coral Rose)</summary>

These sample lineups illustrate the layout. Today's schedule and recommendations change over time.

![Shiori on desktop in Mainland / Bangumi mode with Simplified Chinese UI and Coral Rose theme](docs/preview/bangumi-desktop-rose-zh.png)

| Home | Airing calendar | Settings |
| :---: | :---: | :---: |
| ![Mainland mode home in Simplified Chinese](docs/preview/bangumi-home-rose-zh.png) | ![Bangumi weekly airing schedule in Simplified Chinese](docs/preview/bangumi-calendar-rose-zh.png) | ![Preferences showing Mainland mode, Bangumi and aggregated sources](docs/preview/bangumi-settings-rose-zh.png) |

</details>

## Watching in Shiori

- **Find a show.** Browse schedules across the past and next 7 days or switch to seasonal, yearly and custom ranges in Tokyo or local time (with offline schedule fallback during rate limits or weak connections). Search by title, use quick presets, or filter by genre, format and audio.
- **Search by image.** Tap the image icon in the search bar and choose a screenshot or paste a public image link. Shiori sends the processed image to [trace.moe](https://trace.moe/) only when you tap **Find matches**. Tap a frame to compare it with your screenshot, or open a match in Bangumi or AniList.
- **Keep your place.** Save shows to your library and resume from your mode-separated watch history (with watch timestamps and duration). Tap the pin beside an available source to prefer it for that series.
- **Episode comments & offline viewing.** Expand inline Bangumi or AniList episode comments right in the player. Choose **Download episodes** on a show’s page to queue several episodes, or **Download** in the player for the current episode; open **Library → Offline** to play, pause, resume and retry downloads by show.
- **Control playback.** Choose a route under **Playback sources**. The native player handles direct HLS streams and supported offline downloads. It has a seek bar, speed settings from 0.5× to 2×, fullscreen, next episode and subtitle track and style controls. On touchscreens, swipe to see how far you will move and where you will land. Use a short swipe for fine adjustments. Release to seek or slide up to cancel. Tap anywhere on the video to show or hide controls. Double-tap the center to pause or resume, double-tap either side to jump 10 seconds, or hold to speed up temporarily. Controls reflow for narrow windows. Artwork and page sections shimmer while they load.
- **Skip intros and endings.** Long-press the 85-second button to change its step, choose Off, Ask or Auto-skip, and manage optional community timings and HLS ad filtering for subscription streams.
- **Capture or float the video.** Use the camera button to preview, save or share a PNG with optional captions. In the inline mobile player, look under **More & playback**. On Android 8 or later with picture-in-picture allowed, going Home while playing opens a floating window. Turn off **Automatic picture-in-picture** in the player to pause instead.
- **Make it yours.** Choose from four color themes in light, dark or system mode. You can also import and test compatible `KazumiRules` sources.

## Share a title and undo history changes

Choose **Share** on a title page or in the player to preview the message. Depending on the available metadata, it includes the original title, premiere, format, episode count, public rating, genres, credits and a short synopsis. Personal scores, playback progress and stream addresses stay out of the message.

- **Share** sends text and the public catalog link when available. **Copy link** and **Copy details** let you paste either into a conversation.
- **Share card** creates a PNG preview on your device. The QR code opens the catalog page printed on the card. Cards without a public link omit the code. On Linux, choose a location to save the image.
- Brief messages in your current theme confirm actions like adding a bookmark, updating progress or copying a link. When you remove a history entry, tap **Undo** to restore it. Resuming playback takes priority over restoring an older position.

## AniList in Shiori

Paste an AniList link into search to open a title, character, staff member, studio, profile or discussion. On Android, you can also share the link to Shiori. Select **Find in Shiori** on an anime page to look for a matching playback source.

### Profile and notifications

After signing in, go to **AniList → Sync → Edit profile** or open your own profile. Preview your Markdown bio before saving. If the same field changed on another device, you can use the online version or keep your draft and review it before saving again. Your AniList profile color is independent of Shiori’s theme. The editor links to AniList for avatar, banner, username and account privacy settings.

Under **Options**, choose title and person name languages, who may message you, and when list updates create or merge activities. **Alerts** controls your AniList inbox. Opening it preserves unread counts and does not enable device notifications.

### Airing calendar and statistics

Tap the calendar in **Discover** or **Lists**. With a linked profile, see the next episode for titles you’re watching, rewatching or planning to watch in your device’s time zone. Guests can browse seven days of public airings. Open **Stats** on a profile to explore genres, scores, studios and more. Share a link to a breakdown, or select a date in the activity calendar to read that day’s public posts.

### Cast and voice actors

Open a matched series and scroll past the episodes. Tap a portrait to see the character’s appearances, or tap the actor’s name to explore their voice roles and production credits. Choose **All** to filter the cast by role and language.

| Episodes and cast | Character | Voice actor |
| :---: | :---: | :---: |
| ![Cast between the episode list and watch order](docs/preview/cast.png) | ![Miyu Suzuki’s profile with appearances and voice actors](docs/preview/character.png) | ![Sayumi Suzushiro’s voice roles and staff credits](docs/preview/voice-actor.png) |

### Lists and recommendations

Browse public pages without signing in, or enter a username for a read-only view. Connect your own account in **AniList → Sync** to edit anime and manga lists, rate titles, save favorites and optionally sync watch progress.

Edit dates, repeat counts, manga volumes, priority, notes and visibility. Rate titles on your account’s scale. Expand the editor for custom lists and advanced scoring where enabled. Creating a custom list saves it to your account immediately, even if you discard the edits for the current title. In **Favorites**, reorder titles, characters, staff and studios within each category, then save to sync.

**You might also like** appears below series details and in the player. Community picks come first. If a title has no votes, Shiori can suggest anime with similar themes and labels them separately.

| AniList title | Watch progress | Community picks |
| :---: | :---: | :---: |
| ![Anime details with the source search, favorite and trailer buttons](docs/preview/anilist-media.png) | ![Edit status, episode progress, score, notes and privacy](docs/preview/tracking.png) | ![Recommend a title or vote on an existing recommendation](docs/preview/recommendations.png) |

### Activity and discussions

Read posts with inline images, reveal spoilers when you’re ready and follow nested replies. Open an image to zoom in, or jump straight to a linked comment. With a connected account you can reply, quote, like, subscribe, pin activities and create, edit or remove your own reviews. To message someone, open their profile and check the recipient and visibility before sending. Private messages load remote images only after you choose to open them.

| Activity | Forum thread | Title statistics |
| :---: | :---: | :---: |
| ![A post with an image, a hidden spoiler and replies](docs/preview/activity.png) | ![A thread with a collapsible reply and quote controls](docs/preview/thread.png) | ![Watch status and score distributions for an anime](docs/preview/stats.png) |

*Screenshots show Shiori’s Flutter screens in Coral Rose and Azure with sample accounts, posts and viewing progress.*

## Contributing UI

Read [AGENTS.md](AGENTS.md) and the [UI development guide](docs/ui.zh-CN.md) before editing a screen. Reuse the public [Shiori UI library](https://github.com/umbrae-lab/shiori-ui). Add missing controls, styling, accessibility, examples and component tests there first. This app owns domain state, navigation, platform integration and localized copy. Keep both dependency files on the same published Git commit.

Run the [UI integration checks](.github/workflows/ui.yml) locally with `(cd tool/ui && dart pub get --enforce-lockfile && dart run check_test.dart && dart run check.dart)`. Include narrow, large-text, light and dark layouts when reviewing a visual change.

## Build from source

When changing AniList requests, run the [API compatibility checks](tool/anilist/README.md). Validate mock operations against the official GraphQL schema locally and check public reads separately.

Build the Linux desktop app with Flutter 3.47.9 for its [X11 window resize fix](https://github.com/flutter/flutter/pull/187626). Use Flutter 3.44.8 on the other platforms. Android uses JDK 17 and Android SDK 36. Build Windows on Windows and Apple packages on macOS with Xcode and CocoaPods. On Linux, install `clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev libssl-dev libmpv-dev dpkg-dev`. Flutter fetches the [Shiori UI components](https://github.com/umbrae-lab/shiori-ui) during dependency setup.

All platforms need CMake 3.22 or later, Ninja and a C++17 toolchain. On the first build or test run, the [ech_http](https://pub.dev/packages/ech_http/versions/0.2.4) build hook downloads its platform dependencies from GitHub and verifies their SHA-256 hashes. The networking library ships with the app.

For CI-equivalent Android packages, [build the three Android players](tool/android/README.md#android-播放器构建) and set the Gradle environment variables first. A build with the default media_kit player omits Shiori’s Android EGL and HLS patches.

```sh
# Android, Windows, macOS and iOS with Flutter 3.44.8
flutter pub get --enforce-lockfile
# Windows and macOS, prepare the MSVC CA header or Mac deployment target
dart --disable-dart-dev tool/prepare_ech.dart
flutter analyze --no-pub
flutter test --no-pub

# Android, one standalone APK per ABI
flutter build apk --release --no-pub --split-per-abi --split-debug-info=build/symbols/android

# Windows, then package the generated bundle with PowerShell 7
flutter build windows --release --no-pub --dart-define=TreeShakeIcons=true --split-debug-info=build/symbols/windows
pwsh -File tool/package_windows.ps1 -Bundle build/windows/x64/runner/Release -Destination Shiori-windows-x64.zip

# Apple builds on macOS
tag=v$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d+ -f1)
tool/macos/package.sh "$tag" dist
tool/ios/package_unsigned_ipa.sh "$tag" dist
```

For Linux desktop, run `tool/linux/pub_get.sh` in place of `flutter pub get`. It applies the five pins required by Flutter 3.47.9, checks the lock and restores the shared file. Keep `--no-pub` on subsequent commands. Run the dependency step again when changing SDKs. The Linux window check uses `xvfb`, `xauth`, `x11-utils`, `xdotool` and `dbus`.

```sh
tool/linux/pub_get.sh
flutter build linux --release --no-pub --tree-shake-icons --split-debug-info=build/symbols/linux
tag=v$(awk '/^version:/ {print $2}' pubspec.yaml | cut -d+ -f1)
tool/linux/package_deb.sh "$tag" build/linux/x64/release/bundle dist
```

On Windows, keep `--dart-define=TreeShakeIcons=true` so Flutter 3.44.8 includes just the icons used by the app. The packaging scripts remove media_kit’s web-only HLS script from the Windows release bundle and the Linux staging copy, updating each asset manifest before archiving.

Omit `--split-per-abi` for a universal APK. Keep the symbols for each build. See the [Android release guide](tool/android/README.md) for signing, player sources and the Release workflow input combinations.

On a branch, the [Release workflow](.github/workflows/release.yml) produces build artifacts. The optional `tag` must match `v<version>` from `pubspec.yaml` without its build number. Use `ports_only` or run the [Linux and Apple workflow](.github/workflows/platforms.yml) directly to build just the new ports. The Release workflow publishes from version tags with test inputs disabled and marks tags such as `v0.0.5-pre.2` as prereleases.

For a release, add a `## v<version>` section to [CHANGELOG.md](CHANGELOG.md) and [CHANGELOG.zh-CN.md](CHANGELOG.zh-CN.md). Keep the same bullet order in both languages. The in-app update summary shows up to six items of 140 characters each, including both translations. Run `python3 tool/release/notes.py "$tag"` to preview the GitHub release with installation steps and links for that tag.

### Offline title index & maintenance

Shiori bundles a compact offline index (`assets/catalog/bangumi.tsv.gz`) built from [bangumi-data](https://github.com/bangumi-data/bangumi-data) (CC BY 4.0) via [`tool/bangumi/build_index.py`](tool/bangumi/build_index.py) and maintained automatically on a bi-weekly schedule by [`.github/workflows/update-bangumi-index.yml`](.github/workflows/update-bangumi-index.yml). See the [offline index maintenance runbook](tool/bangumi/README.md) for review checklists, manual workflow triggers and local commands.

- **Hybrid English/Romaji title coverage:** `bangumi-data` already provides cross-reference IDs for ~92.5% of AniList entries, while its built-in English title column covers ~28%. Rather than depending on archived or ODbL-1.0 Share-Alike third-party aggregators (such as `manami-project/anime-offline-database`, archived in July 2026), the maintenance workflow optionally queries AniList’s public GraphQL API incrementally (`--sync-anilist`) into a sorted, reviewable cache (`tool/bangumi/anilist_titles.tsv`, with negative caching for unavailable IDs, recent-year refreshes, and automatic soft-degradation on HTTP 429/5xx). At runtime, `DiscoverScreen` also falls back to a single on-demand `AniList.fetchMedia(id:)` lookup for newly aired titles not yet in the bundled snapshot.
- **Deterministic verification:** `python3 tool/bangumi/build_index.py --verify` checks `assets/catalog/bangumi.tsv.gz`, `lib/data/title_index.dart`, and `NOTICES` deterministically against the pinned `bangumi-data` tarball and checked-in `anilist_titles.tsv` without calling AniList.
- **Distribution & API Terms note:** Shiori is distributed directly via GitHub Releases rather than commercial app stores. Because AniList’s API Terms of Use restrict bulk caching/redistribution without written authorization, downstream forks or store distributions that require strict API-terms compliance should run without `--sync-anilist` (with an empty `tool/bangumi/anilist_titles.tsv`) to ship a pure CC BY 4.0 `bangumi-data` snapshot and rely exclusively on the built-in runtime per-query lookup.
- **GitHub Actions setup:** Automated PR creation requires enabling **Settings → Actions → General → Workflow permissions → Allow GitHub Actions to create and approve pull requests** (and note that GitHub pauses scheduled workflows after 60 days of repository inactivity).

Shiori is an independent client. It does not host video content. Availability and offline support depend on the source you use.
