# Shiori 栞

**English** · [简体中文](README.zh-CN.md) · [Download for Android and Windows](https://github.com/SXP-Simon/shiori/releases/latest)

Shiori is an anime app for Android and Windows. Check what airs today, pick up an episode where you left off, or follow a favorite voice actor to your next series.

![Shiori on Windows with featured anime, recent episodes and the navigation rail](docs/preview/desktop-azure-en.png)

## Get started

Choose a package from the [latest release](https://github.com/SXP-Simon/shiori/releases/latest).

- **Android** — Choose `arm64-v8a` for most phones, `armeabi-v7a` for 32-bit ARM devices or `x86_64` for 64-bit x86 devices and emulators. If you’re unsure, the `universal` APK covers all three. For manual installation, download a file ending in `.apk`. Shiori uses the smaller `.apk.gz` files for in-app updates.
- **Windows** — Extract the entire x64 ZIP and run `shiori.exe`.

The Android player uses libmpv (LGPL 2.1 or later) and FFmpeg (LGPL 3 or later). See the [notices](NOTICES) and [relinking instructions](tool/android/README.md). The release workflow provides matching player sources in `Shiori-<tag>-android-player-sources.zip` alongside the app source for the same tag.

Shiori starts in English. Switch to Simplified Chinese in **Settings → Language**. You can choose English or romaji titles and set your preferred audio separately.

| Home | AniList discovery | Settings |
| :---: | :---: | :---: |
| ![Featured anime and the latest episodes](docs/preview/home-azure-en.png) | ![Browse trending anime, manga, characters, staff and studios](docs/preview/anilist-discovery-azure-en.png) | ![Azure theme, language and appearance controls](docs/preview/settings-azure-en.png) |

## Watching in Shiori

- **Find a show.** Browse the schedule in Tokyo time or local time, search by title, or filter by genre, format and audio.
- **Keep your place.** Save shows to your library and resume from your watch history. Shiori remembers the playback source you chose for each series.
- **Watch offline.** Select episodes and an audio track on the series page. Manage supported downloads under **Library → Offline**.
- **Make it yours.** Choose from four color themes in light, dark or system mode. You can also import and test compatible `KazumiRules` sources.

## AniList in Shiori

Paste an AniList link into search to open a title, character, staff member, studio, profile or discussion. On Android, you can also share the link to Shiori. Select **Find in Shiori** on an anime page to look for a matching playback source.

### Cast and voice actors

Open a matched series and scroll past the episodes. Tap a portrait to see the character’s appearances, or tap the actor’s name to explore their voice roles and production credits. Choose **All** to filter the cast by role and language.

| Episodes and cast | Character | Voice actor |
| :---: | :---: | :---: |
| ![Cast between the episode list and watch order](docs/preview/cast.png) | ![Miyu Suzuki’s profile with appearances and voice actors](docs/preview/character.png) | ![Sayumi Suzushiro’s voice roles and staff credits](docs/preview/voice-actor.png) |

### Lists and recommendations

Browse public pages without signing in, or enter a username for a read-only view. Connect your own account in **AniList → Sync** to edit anime and manga lists, rate titles, save favorites and optionally sync watch progress.

**You might also like** appears below series details and in the player. Community picks come first. If a title has no votes, Shiori can suggest anime with similar themes and labels them separately.

| AniList title | Watch progress | Community picks |
| :---: | :---: | :---: |
| ![Anime details with the source search, favorite and trailer buttons](docs/preview/anilist-media.png) | ![Edit status, episode progress, score, notes and privacy](docs/preview/tracking.png) | ![Recommend a title or vote on an existing recommendation](docs/preview/recommendations.png) |

### Activity and discussions

Read posts with inline images, reveal spoilers when you’re ready and follow nested replies. Open an image to zoom in, or jump straight to a linked comment. With a connected account you can reply, quote, like, subscribe, write reviews and manage your own posts.

| Activity | Forum thread | Title statistics |
| :---: | :---: | :---: |
| ![A post with an image, a hidden spoiler and replies](docs/preview/activity.png) | ![A thread with a collapsible reply and quote controls](docs/preview/thread.png) | ![Watch status and score distributions for an anime](docs/preview/stats.png) |

*Screenshots show the English interface in the Azure theme. They were rendered from the app’s Flutter screens with sample posts and viewing progress.*

## Build from source

Install Flutter and the toolchain for your target platform. Build the Windows app on Windows. Flutter fetches the [Shiori UI components](https://github.com/SXP-Simon/shiori-ui) during dependency setup.

To reproduce the Android releases built by CI, [build the three Android players](tool/android/README.md#android-播放器构建) and set the Gradle environment variables first. Without those variables, a local build uses the original media_kit player and lacks the EGL and HLS fixes.

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test

# Android, one standalone APK per ABI
flutter build apk --release --no-pub --split-per-abi --split-debug-info=build/symbols/android

# Windows
flutter build windows --release
```

Omit `--split-per-abi` to build a universal APK. Keep the symbols for each build. See the [Android release guide](tool/android/README.md) for signing, player sources and on-device comparisons.

Shiori is an independent client. It does not host video content. Availability and offline support depend on the source you use.
