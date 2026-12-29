# Tracking with Bangumi in Shiori

[简体中文](bangumi.zh-CN.md) · [Back to the guide](../README.md)

## Choose a catalog

Shiori prompts you to choose a viewing mode on first launch. You can switch anytime by tapping **Shiori ▾** on Home or in the desktop sidebar, or by opening **Settings → Watching & ecosystem → Viewing mode**.

- **English catalog** keeps the 9anime feed, search and choice of original or dubbed audio. Use AniList by default or choose Bangumi. On the series page, select **Link to Bangumi** and compare the season and episode order before confirming. You can change or remove a match. Searching with Chinese or Japanese titles in English mode automatically bridges to English/Romaji titles via the bundled offline catalog (with an on-demand AniList lookup for newly aired titles).
- **Mainland** uses the Bangumi catalog, schedule and collection. Keep a list on this device without signing in. Choose **Add playback sources** to set up playback, then **Use this mode**. Browsing, tracking and playback of saved episodes work without subscriptions.

Switching preserves accounts, bookmarks, watch history, downloads and your tracker choice for the English catalog. Watch history separates English catalog and Mainland entries and records watch timestamps, source and duration. Cross-references help you find a title. Switching trackers never copies a collection between services.

## Home recommendations

Seasons follow Japan time. Tap **Explore** to jump to Bangumi trends or the current AniList season. Switch between the season, charts and updates or use the arrow to see more. The history button opens **Library** to resume playback.

- Pull to refresh or tap **Shuffle** for a new selection. Scroll for more without losing your place. Picks balance popularity, ratings and genre variety, making room for older shows and different franchises.
- Watch history, bookmarks and local list activity can shape the ranking even without an account. Bangumi contributes loaded, non-private anime entries. In AniList mode, Home requests up to 50 recent anime entries only when signed in with automatic sync and personalization enabled. Private entries are excluded. Ranking runs on your device. Home does not send your local watch history or bookmarks to a recommendation service.
- Long-press or right-click a recommended poster and select **Not interested**. The title stays available in search and charts. Your device remembers up to 200 recent dismissals. Use **Recommendation preferences** to restore titles or turn off personalization. **Discover more** then mixes shows by season, popularity and rating.
- Home caches public seasonal cards for six hours. If a request is slow, the app can already show cards from the same season, the schedule or charts. Last season's cache is never labeled as the new season.

## Find a title

When Bangumi is your tracker, open **Settings → Watching & ecosystem → Bangumi**. Bangumi provides title details, episode numbers and community recommendations. The bundled `bangumi-data` index helps match titles and lists official services. Playback comes from your downloads or a separate source.

- Swipe the featured poster on Home or use the arrows on wide screens. Tap the poster for details, or the bookmark icon to save the title on this device.
- Open **Up next** from the horizontal tabs on Home or **Bangumi → Library**. It starts with shows and episodes already on this device. **Check this page** looks up at most ten shows on Bangumi. Private shows require a separate opt-in each visit. The count includes unmarked main episodes with a known broadcast date before today in Japan. Today's schedule appears separately. This view does not schedule background alerts.
- Check the airing schedule in Japan time across **the past and next 7 days**, or switch to **seasonal, yearly or custom date ranges**, and filter by your collection. Tap the clock to compare Beijing and Japan times when the local schedule agrees with the weekday. The listed broadcast date can differ from a source’s availability.
- Open **Bangumi → Explore** to search by title, number (for example `#400602`), tag, year or rating, or start from quick filter presets. Browse anime, books, music, games, live action, characters, people and users. Enter `@username` to visit a profile. Numeric IDs work for people without a username.
- Paste public links on `bgm.tv`, `bangumi.tv` or `chii.in` for titles, episodes, people, characters, profiles, groups, topics, blogs and indexes. On Android you can also share a link with Shiori. Links containing credentials are excluded from search.
- Use **Episodes** for specials, episode details, discussions and individual or bulk progress edits. **Fans also liked** uses Bangumi’s community picks. If there are no matches, Shiori looks for two shared public tags first, then tries one if needed. Tap the arrow beside **Also tagged** to explore with the same filters. Related works such as sequels, prequels and adaptations appear separately.
- Expand **Episode comments** directly inside the player (for both Bangumi and AniList in English mode), or open the full **Episode discussion** from the player or an episode page. When a season is available, use the arrows to browse discussions or tap the episode number for main episodes and specials. Tap **In player** to return to the current episode's discussion. This leaves playback and watch marks unchanged.
- Choose **Edit history** under **More details** for a title, character or person, or on an episode page. Tap an edit for its archived name, description and wiki text. Some edits to related items have only a summary.
- In **For you**, select up to three shows you are watching or have finished. Tap **Find recommendations** to look up public suggestions by title ID or tag. Shiori ranks matches locally and excludes titles already loaded in your collection. If there are no suggestions left, Shiori can look up the selected title’s public tags to find more. Ratings below 6 are excluded from the selection. Private account entries require a separate opt-in each visit. Personal ratings, comments and the full list are never sent with recommendation requests.
- Official service links come from a local index. Availability depends on region and viewing rights. Choose **Find English sources** to look up the same season in the English catalog.

### Search by image

In either catalog, tap the image icon at the left of the anime search bar. On narrow screens, clear the text first if you see a clear button instead. Choose a JPG, PNG or still WebP screenshot up to 12 MB and about 16 megapixels. Keep the original aspect ratio and avoid large captions or watermarks. You can ask the service to trim black borders.

- Selecting a file prepares a local preview. For an image link, **Load preview** contacts the image host. Use a direct, public HTTPS link that needs no login or redirect. If the host is unreachable, try a local file.
- Check the preview for private details. Only **Find matches** sends the re-encoded image to [trace.moe](https://trace.moe/). Shiori omits the original link, file name, photo metadata and tracker accounts. The service limits requests, so retries are manual.
- Matches can be wrong, especially below 90% similarity. Tap a thumbnail to compare frames before the preview expires. **Bangumi** checks the bundled index first and searches by title if the IDs are inconclusive. **AniList** opens the entry. The English catalog also offers **Find streams**. Searching never starts playback or changes your collection or watch history.

## Add trusted sources

1. Open **Settings → Watching & ecosystem → Playback sources**. The list starts empty. Both modes share it. In the English catalog, subscriptions are available for original audio (SUB) only. Switch from DUB to SUB manually to use them.
2. Choose **Browse KazumiRules** for [Predidit/KazumiRules](https://github.com/Predidit/KazumiRules). **Browse via jsDelivr** opens a mirror that may lag behind. **Browse Animeko sources** reads the [animeko-subs](https://github.com/creamycake-anime/animeko-subs) feed at `sub.creamycake.org/v1/css1.json`. Shiori searches enabled sites from your device without an Animeko account or central playback server.
3. Alternatively, **Paste URL or JSON** accepts a public HTTPS catalog, a GitHub repository with an `index.json`, a single rule, an array of rules or a compatible Animeko `mediaSources` export. **Choose existing rules** copies your custom rules when available. Never paste passwords, tokens, cookies or private links.
4. Review each domain, select only trusted sites you have permission to use and tap **Add and enable**. Updates that introduce a new domain require separate confirmation. Tap an enabled site to reorder it, remove it or **Check search and episodes**. You can disable a site with its switch.
5. Select a search result and tap **Check link** to try the first available episode. This checks static link resolution only. A site can change or restrict access, and finding a link does not guarantee playback.

Shiori reads common Kazumi XPath, API and hybrid rules and a subset of Animeko `web-selector` (CSS or JSONPath) and `json-api` rules. It skips unsupported rules. Subscription playback does not handle torrents, DRM, XML DASH manifests, sign-in or verification challenges.

### What enabling a source allows

Shiori reads rules as data and first looks for links in public HTTPS responses. Enabled sites can receive title searches and episode requests, even when another site ends up playing the episode. Sites and media hosts can see your network address. Shiori does not send your Bangumi or AniList tokens to them.

Playing from an enabled source may **run the site's JavaScript** on Android, iOS or macOS. If the static check finds no usable link on an eligible episode page, Shiori can open that page on a reviewed domain in a hidden system WebView for up to **8 seconds**. It looks for media links without clicking or pressing play. It restricts navigation away from the page, rejects device permission requests and closes the page on cancellation or timeout. Access denials, rate limits and detected verification challenges do not trigger this step.

The page may request third-party resources and use existing first-party cookies in the app’s WebView. Android disables third-party cookies for this view. Apple platforms follow WebKit policy. Closing the page leaves shared cookies intact. Subscription playback on Windows and Linux uses static resolution only. The same applies to `json-api` rules, **Check link** and offline downloads on every platform. A stream found through a dynamic page may be unavailable for download.

### Automatic selection

- On the title page, **Check episodes** looks up episode numbers from enabled sources. For a different title or split season, use **Match title** there or **Playback sources → Match titles** in the player. Check the season and numbering before tapping **Use this title**. Only exact matches to main episodes can sync automatically.
- Open **Playback sources** and tap a row to switch or retry immediately. Tap the pin (**Prefer for this title**) to save a preference when available. **Clear preference** removes the pin. **Recheck sources** clears temporary failures and restarts selection at your current position, keeping the pin.
- Shiori tries the local download first, then your pinned source, the last source that worked in this session for the same title and audio, then other available options. About five seconds of advancing playback confirms a source. Pauses, buffering and seek jumps do not count. If A and B fail and C plays, Shiori can try C first next time without changing your subscription order. See [Animeko #3645](https://github.com/open-ani/animeko/issues/3645).
- Choosing the next episode and **Autoplay next episode** share this memory. Mainland mode stops at a gap in the episode list. Pick a later episode manually. A stable network interface change can let failed sources retry on the next episode or audio switch. If a Wi-Fi or proxy change goes unnoticed, use **Recheck sources**.
- Both modes check for video and playback progress. Once the player opens, a native stream gets about 6 seconds without new data, an alternate address 5 seconds, and an observable web player 8 seconds. During playback, a stall with no new data gets about 8 seconds. A growing buffer can extend the wait to about 12 seconds without playback progress. Searching, resolving and connecting take additional time. A timeout skips that resource for this episode only. The timer stops while paused or in the background.
- Shiori tries to resume the same episode at the same time when changing sources. Intro lengths can differ. A timestamp past or very close to the new ending can cause a restart. Other episodes keep their own progress.
- In the 9anime AniSrc web player on Android, tap the original fullscreen button at the bottom right of the video to enter or leave fullscreen. You can also press Back to leave fullscreen. Choose **Use direct HLS** to return to Shiori’s player controls.

### Native player controls

Swipe across the middle of the video to see the seconds skipped, destination and duration. Short swipes make fine adjustments. One swipe moves up to 90 seconds. Slide up and release to cancel, or move back down to keep adjusting. The player seeks once on release and stays paused if you started paused. Double-tap the left or right side to jump back or forward 10 seconds.

On mobile, play/pause, next episode and time sit on the left. Speed, subtitles and fullscreen sit on the right. The top button advances 85 seconds by default. Long-press it to choose a step from 5 to 180 seconds. Choose episodes below the inline player or from the fullscreen bar. Screenshots and screen lock are in **More & playback** inline and on the right in fullscreen. Wide desktop windows also show 10-second seek buttons.

Long-press the forward button or open **More & playback → Skip settings**. Intros and endings share one setting, **Off**, **Ask** (default) or **Auto-skip**. Automatic skips allow five seconds to cancel and a brief undo while the episode is open. Playback continues into any post-credits scene. If the marker reaches the end, the sleep timer and autoplay settings apply. Length estimates, manual seeks and resuming inside a song only show a button.

The player prefers chapters and explicit source intervals. **Community timings** is off by default. Enabling it allows online playback to send the MyAnimeList ID, episode number and duration to AniSkip for missing timings. Offline playback skips the lookup. Results for different cuts are ignored.

**Filter HLS ads** is on by default and takes effect when opening a subscription stream. On single-timeline VOD streams, the player removes inserts verified by matching cue markers and durations or by segment timestamps. When external captions or encryption require the original timeline, tap the prompt to skip a marked ad. Downloaded files stay intact.

On Android 8 or later, going Home while a native video plays opens picture-in-picture if the device supports it and permission is granted. Pause, resume or jump 10 seconds in either direction in the floating window. Turn off **More & playback → Automatic picture-in-picture** to keep only the manual button. Paused videos, videos awaiting a frame and open menus do not trigger automatic entry. If the window cannot open, playback pauses in the background.

On Android and iOS, the native player pauses when the system reports an audio interruption such as a call or another app taking audio focus. Tap play or double-tap the center to resume when ready.

Tap the video, including the top or bottom edge, to show or hide controls. Double-tap the center to pause or resume. On supported phones, swipe vertically on the left for brightness or on the right for volume. Hold to speed up and release to restore the previous speed. **More & playback** includes **Sleep timer** (including **After ep**), **Player info**, aspect ratio, audio tracks and caption style. Available controls depend on the device and stream.

On desktop, move the mouse to show controls, click to pause or resume, double-click to toggle fullscreen and scroll to adjust volume. These default shortcuts work while the player has focus.

| Keys | Action |
| --- | --- |
| Space or `K` | Pause or resume |
| `←` / `→` | Jump back / forward 10 seconds |
| `↑` / `↓` or `M` | Adjust volume or toggle mute |
| `A` / `S` / `D` | Slow down one step / reset to 1× / speed up one step |
| `N` | Play the next episode if available |
| `O` | Skip the offered section, cancel a countdown or undo a skip |
| `F` / `Esc` | Toggle fullscreen / exit fullscreen |
| `I` | Show or hide player info |
| `L` | Lock or unlock the player. Only unlock works while locked. |

Open **Settings → Playback & downloads → Shortcuts & gestures** or use **More & playback** in the player. Select an action and press one or more keys or combinations on a hardware keyboard. Use × to remove a binding, or clear and save to disable the action. Only **Replace & save** transfers a conflicting binding. Reset one action or restore all shortcuts and gestures. Tab stays available for focus navigation. Text input, menus and dialogs take priority over the player.

Under **Gestures**, assign separate actions to double taps on the left, center and right and to desktop mouse double-clicks. You can also set the seek step for taps and keys and the temporary hold speed. Changes are saved locally and apply to the open native player immediately.

Use **Take screenshot** to preview, save or share a PNG. When a subtitle is active, choose **Original** or **With subtitles**. Text already burned into the video remains in both.

### Download episodes

Choose **Download episodes** on the show's page. Pick episodes across ranges or **Select all available**. The English catalog saves SUB and DUB separately. Check your selection after changing audio. In the player, **Download** preselects the current episode. Where applicable, shortcuts select just that episode or all available episodes from there onward. Confirm to queue the selection. Saved, queued, active and paused episodes are skipped.

Tap an existing task for progress and controls. **Library → Offline** groups downloads by show and lists episodes directly if there is only one show. Tap the play icon to watch, or open a group to manage several episodes. While Shiori is running, resuming can reuse complete segments from unencrypted on-demand HLS if the source and playlist still match. After restarting the app or changing the source or playlist, downloads may start over.

## Local records and optional sync

Open **Bangumi → Account** to connect a [personal token](https://next.bgm.tv/demo/access-token). Shiori sends it only to `api.bgm.tv` and uses the system credential store. Linux needs an unlocked keyring. Keep your token out of search, subscriptions, screenshots and bug reports.

- Edit collection status, ratings, tags, short reviews and privacy. Guest entries are separate from each account. **Import local titles** skips existing cloud entries and imports privately by default.
- Episode changes sync by Bangumi episode ID. Once playback is confirmed and progress reaches 80%, a matched main episode can be marked watched automatically. Signed-in playback updates only existing collection entries. Mark specials, conflicting numbers and unmatched episodes manually. If an older cloud title was unavailable offline, you may need to mark it manually after reconnecting.
- Resume times, playback preferences, bookmarks and downloads stay on this device. The detail page suggests the next episode at 95% progress. Local playback history remains visible across account changes.
- Offline edits and changes made with auto-sync paused stay on this device. Choose **Sync now** to retry. Review local and remote values before resolving a conflict. If a token expires, reconnect the same account. Clearing its cache on disconnect also discards pending changes.
- `write:collection` covers collection, episode, person and index favorites. Use `write:indices` to create and edit your own public indexes or add, reorder and remove entries. Review changes before saving and avoid editing the same index on two devices at once. If a request was interrupted and the result is unknown, check the official site first. Use the site to clear an existing index description.
- Open **Bangumi → Account → Public groups** or paste a link like `bgm.tv/group/dev` in Explore. Tap an avatar for a profile’s public timeline, collection, favorites, indexes, blog posts, friends and groups. You can also read episode comments, discussions and public replies. To avoid showing outdated or private activity, timeline collection and progress events must match the latest 60 public entries.
- Use the website for profile edits, friend management, posting replies, notifications, removing people and characters from favorites and removing a title from your remote list. Some community pages depend on anonymous access to Bangumi’s web API and may change.

## Working with a limited connection

Open **Settings → Playback & system → Connections**. Tap one service or **Test all**. Checks make anonymous public requests only when you ask. Catalog checks cover the directory itself. Test individual sites under **Playback sources**.

| Check | Public request |
| --- | --- |
| Bangumi API | Title details at `api.bgm.tv` |
| Recommendations | Community recommendations at `next.bgm.tv` |
| Covers | A public thumbnail at `lain.bgm.tv` |
| Animeko catalog | Subscription list at `sub.creamycake.org` |
| Kazumi catalog | KazumiRules index at `raw.githubusercontent.com` |
| AniList | Title query at `graphql.anilist.co` |
| 9anime | Home page at `9anime.ms` |

**Bangumi connection** applies in both viewing modes. Tap individual checks to try a setting, then tap **Save** at the top. Results show which connection worked. These settings leave playback sources unchanged.

- **Auto** starts with standard HTTPS. When a read, search, account lookup or image request disconnects or gets no response for about 1.8 seconds, Shiori also tries ECH. The first successful response wins. Each successful ECH response refreshes a 30-minute preference window, and subsequent edits to your collection, ratings and progress stay on ECH until a read confirms standard HTTPS works again. Writes are still sent only once.
- **Direct** uses standard HTTPS only. **ECH** requires the server to accept an encrypted handshake. A configured Bangumi proxy or an applicable environment proxy takes priority over either setting.
- **Custom Bangumi endpoints** can override `api.bgm.tv`, `next.bgm.tv` and the image host `lain.bgm.tv` independently using public HTTPS URLs (with an optional path prefix, no query or credentials). Leave a field blank to restore the official host. Custom endpoints use standard HTTPS (bypassing ECH), and your personal token is still sent only to the API endpoint—only enter mirrors you run or trust.
- For ECH, Shiori uses HTTPS to ask AliDNS for the public settings of `crypto.cloudflare.com`. It connects to Cloudflare nodes serving Bangumi and verifies the original host’s certificate. AliDNS receives no searches, images or account data. Tokens go only to `api.bgm.tv` (or your configured custom API endpoint). Nodes can change and availability depends on your network.
- The schedule and trending list load independently. On slow networks, Home can show cached public data or a local schedule until live data arrives.
- If `api.bgm.tv` times out or has an outage, Shiori can read compatible public schedules, searches, titles, episodes, cast and related works anonymously from `next.bgm.tv`. After a successful switch it prefers that endpoint for one minute. If the web profile service is down, basic profile details may still be available without public counts. Access denials, rate limits and certificate errors do not trigger a switch. Account sync, writes and filters without an equivalent use `api.bgm.tv`.
- **Offline catalog** searches indexed Simplified Chinese, Traditional Chinese, Japanese and English/Romaji titles (~94% Latin-title coverage, powering CJK search in English mode and AniList schedule fallback). Shiori also caches some public details and episode lists. Aliases and recent schedule changes may be missing. The index contains no video.
- Subscription downloads support eligible on-demand HLS and separate WebVTT subtitles. Live streams and some multi-track or byte-range playlists cannot be saved in full. Downloaded episodes still play after you disable a source. For online subscription playback, a temporary service passes checked media requests to the player over the device’s loopback address, inaccessible from the local network.
- To use a trusted HTTP CONNECT proxy, enter `host:port` without credentials. Select Bangumi, AniList, 9anime (including native playback and downloads), **Built-in catalogs and rule files**, **Image search (trace.moe)** or **GitHub app updates** and tap **Test without saving**. Clear the address to restore defaults. The proxy sees destination domains. Only the selected services use this setting.
- Built-in catalogs, Kazumi rule files in the same directory and connectivity checks use standard HTTPS certificate verification and support VPNs that return virtual DNS addresses. Built-in KazumiRules automatically fail over from `raw.githubusercontent.com` to `cdn.jsdelivr.net` and `fastly.jsdelivr.net` on network or timeout errors, and you can also choose a mirror manually. Changing directories requires a new selection and confirmation before any subscriptions change.
- Custom subscriptions, sites listed in rules, media links and direct image links still block local and private addresses. When a proxy uses Fake-IP (`198.18.0.0/15` or `fc00::/7`), Shiori first verifies via DNS over HTTPS (AliDNS first, falling back to Cloudflare DoH) that the domain resolves to public addresses globally before allowing the tunnel connection with normal certificate verification. If verification fails, disable Fake-IP for that domain in your proxy and retry. If HTTPS fails, check the device clock and whether your proxy replaces the site certificate. Web players and browsers use their own network settings.

## Data and reproducibility

The bundled offline index is derived from [bangumi-data](https://github.com/bangumi-data/bangumi-data) under CC BY 4.0 and supplemented with the checked-in, ID-sorted English/Romaji cache [`tool/bangumi/anilist_titles.tsv`](../tool/bangumi/anilist_titles.tsv). See [NOTICES](../NOTICES) for credit and modifications. Building the app and opening it for the first time require no separate catalog download. Routine refreshes run automatically twice a month via [`.github/workflows/update-bangumi-index.yml`](../.github/workflows/update-bangumi-index.yml); see the [offline index maintenance runbook](../tool/bangumi/README.md) for the full workflow, manual triggers and opt-out instructions.

Maintainers can verify the snapshot deterministically and run the builder unit tests with Python 3.11 or later (`--verify` checks against the pinned npm tarball digest and checked-in `anilist_titles.tsv` without querying AniList):

```sh
python3 tool/bangumi/build_index.py --verify
python3 -m unittest discover -s tool/bangumi -p 'test_*.py' -v
```

The gzipped TSV stores one field per line. Each column represents one title, in the original order. To check or refresh locally, run `python3 tool/bangumi/build_index.py --check --sync-anilist`, or install Zopfli and run `python3 tool/bangumi/build_index.py --update --zopfli --sync-anilist` to update the snapshot, pinned metadata and `NOTICES` together. Omitting `--zopfli` uses Python’s gzip encoder with identical uncompressed output; pass `--archive FILE` to verify or rebuild from a local tarball copy.

The Bangumi tests use fixtures by default. A full `flutter test` also runs the existing [9anime integration tests](../test/engine_live_test.dart), which need a working connection. To check just the Bangumi integration offline and compare locally generated HLS frames with FFmpeg installed, run the following from the project root.

```sh
flutter test test/bgm_*_test.dart test/bangumi_*_test.dart test/theater_aggregation_test.dart
flutter test --dart-define=SHIORI_HLS_FFMPEG=true test/subscription_download_test.dart
```

The optional checks below read public data without a token. They report reachability, validate public Bangumi data in Auto and ECH modes, and check the public KazumiRules directory. The ECH-only check requires a connection without an environment proxy. Directory checks parse rules without starting a video.

```sh
flutter test -r expanded test/bgm_connectivity_check.dart
flutter test -r expanded test/bgm_catalog_check.dart
flutter test -r expanded --dart-define=BANGUMI_CONNECTION=ech test/bgm_catalog_check.dart
SHIORI_BANGUMI_PUBLIC_READS=1 flutter test test/bangumi_client_test.dart
flutter test --dart-define=SHIORI_RULE_INDEX=https://raw.githubusercontent.com/Predidit/KazumiRules/main/index.json test/sources/directory_live_check.dart
```
