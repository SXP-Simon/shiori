# Tracking with Bangumi in Shiori

[简体中文](bangumi.zh-CN.md) · [Back to the guide](../README.md)

## Choose a catalog

Tap **Shiori ▾** on Home or open **Settings → Watching & sources → Viewing mode**.

- **English catalog** keeps the 9anime feed, search and choice of original or dubbed audio. Use AniList by default or choose Bangumi. On the series page, select **Link to Bangumi** and compare the season and episode order before confirming. You can change or remove a match.
- **Mainland** uses the Bangumi catalog, schedule and collection. Keep a list on this device without signing in. Choose **Add playback sources** to set up playback, then **Use this mode**. Browsing, tracking and playback of saved episodes work without subscriptions.

Switching preserves accounts, bookmarks, watch history, downloads and your tracker choice for the English catalog. Cross-references help you find a title. Switching trackers never copies a collection between services.

## Find a title

- Open **Up next** from **Watching** on Home or **Bangumi → Library**. It starts with shows and episodes already on this device. **Check this page** looks up at most ten shows on Bangumi. Private shows require a separate opt-in each visit. The count includes unmarked main episodes with a known broadcast date before today in Japan. Today's schedule appears separately. This view does not schedule background alerts.
- Check the weekly schedule in Japan time and filter by your collection. Tap the clock to compare Beijing and Japan times when the local schedule agrees with the weekday. The listed broadcast date can differ from a source’s availability.
- Open **Bangumi → Explore** to search by title, number (for example `#400602`), tag, year or rating. Browse anime, books, music, games, live action, characters, people and users. Enter `@username` to visit a profile. Numeric IDs work for people without a username.
- Paste public links on `bgm.tv`, `bangumi.tv` or `chii.in` for titles, episodes, people, characters, profiles, groups, topics, blogs and indexes. On Android you can also share a link with Shiori. Links containing credentials are excluded from search.
- Use **Episodes** for specials, episode details, discussions and individual or bulk progress edits. **Fans also liked** uses Bangumi’s community picks. If there are no matches, Shiori looks for two shared public tags first, then tries one if needed. Tap the arrow beside **Also tagged** to explore with the same filters. Related works such as sequels, prequels and adaptations appear separately.
- Open **Episode discussion** in the player or on an episode page. When a season is available, use the arrows to browse discussions or tap the episode number for main episodes and specials. Tap **In player** to return to the current episode's discussion. This leaves playback and watch marks unchanged.
- Choose **Edit history** under **More details** for a title, character or person, or on an episode page. Tap an edit for its archived name, description and wiki text. Some edits to related items have only a summary.
- In **For you**, select up to three shows you are watching or have finished. Tap **Find recommendations** to look up public suggestions by title ID or tag. Shiori ranks matches locally and excludes titles already loaded in your collection. If there are no suggestions left, Shiori can look up the selected title’s public tags to find more. Ratings below 6 are excluded from the selection. Private account entries require a separate opt-in each visit. Personal ratings, comments and the full list are never sent with recommendation requests.
- Official service links come from a local index. Availability depends on region and viewing rights. Choose **Find English sources** to look up the same season in the English catalog.

## Add trusted sources

1. Open **Settings → Watching & sources → Playback sources**. Subscriptions start empty.
2. Choose **Browse KazumiRules**, or use **Browse via jsDelivr** to read a mirror of the same public repository. **Paste URL or JSON** accepts a public HTTPS catalog, GitHub repository, individual rule, rule array or compatible Animeko web-selector export. You can also copy selected custom rules from the existing **Source rules** editor.
3. Review the domains and enable only sources you trust and have permission to use. Each site receives the search terms, episode requests and your network address. Both modes share the enabled sources. English dubs never silently switch to an original-audio subscription.
4. In a site’s menu, **Check search and episodes** tests title and episode matching. **Check link** tests resolution. A rule may import correctly even when the site has changed or a stream is unavailable.
5. Select an episode. To correct a different title or split season, open **Playback sources → Match titles** in the player, check the site listing and episode numbers, then select **Use this title**. You can **Recheck sources** or clear a manual match. When the catalog has no episodes, **Check episodes** reads the enabled sources. Only exact main-episode matches can sync automatically.

The importer supports common Kazumi XPath, JSON API and hybrid rules, plus a subset of Animeko selectors. It does not execute subscription scripts, solve site challenges, handle DRM, play XML DASH manifests through the subscription player, or process magnet links and account-only APIs. Mirrors can lag. Added domains need individual confirmation on update. You can disable, reorder or delete subscriptions.

### Automatic selection

Shiori checks local downloads first, then your explicit preferences and working routes from this viewing session. A route needs about five seconds of advancing playback to qualify. Pausing, buffering and jumps during a seek do not count. If A and B fail and C works, episode two starts with C. If C fails, Shiori can try D and use it first for episode three. Manual and automatic next-episode actions share the same memory. In Mainland mode, a gap in the episode list stops automatic playback. If you have saved episodes 2 and 9, you can still pick 9 manually.

This memory belongs to the current show and audio selection. It does not edit subscription order or switches. A missing episode, rate limit, cancellation or offline device will not permanently disable a source. See [Animeko #3645](https://github.com/open-ani/animeko/issues/3645).

When you change episodes or audio, a stable change of network interface lets Shiori retry previously unreachable sites and routes. It keeps the last working route and leaves ongoing playback alone. Switching Wi-Fi networks on the same interface or changing proxy servers may go undetected. In that case, open the source picker and tap **Recheck sources**.

## Local records and optional sync

Connect a [personal token](https://next.bgm.tv/demo/access-token) from the Bangumi account screen. Shiori sends it only to `api.bgm.tv` and uses the system credential store. Linux needs an unlocked keyring. Keep your token out of search, subscriptions, screenshots and bug reports.

- Edit collection status, ratings, tags, short reviews and privacy. Guest entries are separate from each account. **Import local titles** skips existing cloud entries and imports privately by default.
- Episode changes sync by Bangumi episode ID. Once playback is confirmed and progress reaches 80%, a matched main episode can be marked watched automatically. Signed-in playback updates only existing collection entries. Mark specials, conflicting numbers and unmatched episodes manually. If an older cloud title was unavailable offline, you may need to mark it manually after reconnecting.
- Resume times, playback preferences, bookmarks and downloads stay on this device. The detail page suggests the next episode at 95% progress. Local playback history remains visible across account changes.
- Offline edits and changes made with auto-sync paused stay on this device. Choose **Sync now** to retry. Review local and remote values before resolving a conflict. If a token expires, reconnect the same account. Clearing its cache on disconnect also discards pending changes.
- `write:collection` covers collection, episode, person and index favorites. Use `write:indices` to create and edit your own public indexes or add, reorder and remove entries. Review changes before saving and avoid editing the same index on two devices at once. If a request was interrupted and the result is unknown, check the official site first. Use the site to clear an existing index description.
- Open **Bangumi → Account → Public groups** or paste a link like `bgm.tv/group/dev` in Explore. Tap an avatar for a profile’s public timeline, collection, favorites, indexes, blog posts, friends and groups. You can also read episode comments, discussions and public replies. To avoid showing outdated or private activity, timeline collection and progress events must match the latest 60 public entries.
- Use the website for profile edits, friend management, posting replies, notifications, removing people and characters from favorites and removing a title from your remote list. Some community pages depend on anonymous access to Bangumi’s web API and may change.

## Working with a limited connection

- If `api.bgm.tv` times out or has an outage, Shiori can read the schedule, search results, titles, episodes, cast and related titles anonymously from Bangumi’s `next.bgm.tv`. After a successful switch, compatible public reads prefer the working endpoint for one minute. Filters such as rating count that have no equivalent stay on the original API. Access denials, rate limits and certificate errors do not trigger a switch. Account sync and writes only use `api.bgm.tv`.
- **Offline catalog** searches available Simplified Chinese, Traditional Chinese, Japanese and English titles. Shiori also keeps a small cache of public metadata and episode lists. The title index has no video files and may lack aliases or recent schedule changes.
- You can save supported on-demand HLS streams and standalone WebVTT subtitles. Live streams, some multi-track or byte-range playlists and manifests that cannot be made fully local are excluded from offline downloads. Saved episodes keep working after a subscription is disabled.
- In **Settings → Watching & sources → Connections**, test Bangumi, recommendations, AniList and 9anime independently. The checks request public data only. A reachable home page does not establish that a particular video will play.
- If you have access to a trusted HTTP CONNECT proxy, enter `host:port`, choose the services and tap **Test without saving** to check the new settings before applying them. Clear the address to restore defaults. Certificate verification stays enabled. A proxy can see destination domains. Browsers, web playback and third-party subscriptions have their own network paths. Shiori includes no public proxy and cannot guarantee connectivity in a particular region or on a given ISP.

Shiori does not require an Animeko server. A temporary listener on the device’s loopback address passes checked subscription media to the player. It is inaccessible from the local network. Shiori does not forward account data or sign-in credentials to subscription sites.

## Data and reproducibility

The bundled offline index is derived from [bangumi-data](https://github.com/bangumi-data/bangumi-data) under CC BY 4.0. See [NOTICES](../NOTICES) for credit and modifications. Building the app and opening it for the first time require no separate catalog download. Maintainers can verify the snapshot with Python 3.11 or later.

```sh
python3 tool/bangumi/build_index.py --verify
```

When refreshing the snapshot, install Zopfli and run `python3 tool/bangumi/build_index.py --zopfli` to reproduce the compact file in this repository. Omitting the flag uses Python’s gzip encoder. Both produce identical uncompressed data. App builds and verification do not need Zopfli.

The script verifies the pinned npm archive digest and reads only the data file. Omit `--verify` to regenerate the index, or use `--archive FILE` with a local copy of the pinned package.

The Bangumi tests use fixtures by default. A full `flutter test` also runs the existing [9anime integration tests](../test/engine_live_test.dart), which need a working connection. To check just the Bangumi integration offline and compare locally generated HLS frames with FFmpeg installed, run the following from the project root.

```sh
flutter test test/bgm_*_test.dart test/bangumi_*_test.dart test/theater_aggregation_test.dart
flutter test --dart-define=SHIORI_HLS_FFMPEG=true test/subscription_download_test.dart
```

The optional checks below read public data without a token. They report service reachability, validate Bangumi responses, and check the public KazumiRules directory. Directory checks parse rules without starting a video.

```sh
flutter test -r expanded test/bgm_connectivity_check.dart
SHIORI_BANGUMI_PUBLIC_READS=1 flutter test test/bangumi_client_test.dart
flutter test --dart-define=SHIORI_RULE_INDEX=https://raw.githubusercontent.com/Predidit/KazumiRules/main/index.json test/sources/directory_live_check.dart
```
