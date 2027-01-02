# Shiori changelog

**English** · [简体中文](CHANGELOG.zh-CN.md) · [Downloads and earlier releases](https://github.com/umbrae-lab/shiori/releases)

## v0.0.11-pre.1

- **OKLCH dual-token color system & custom brand themes**: Introduce a perceptually uniform OKLCH dual-token color engine (`NouveauOklch` / `NouveauDualTokenScale`) with clear functional roles across the app—Primary for main CTAs, active tabs, and playback progress; Secondary for filters, exploration cues, and auxiliary chips. Add **Settings → Custom dual-token theme** (`NouveauDualTokenEditor`) with 12 swatches, OKLCH sliders, HEX input, primary/secondary swap, and local persistence.
- **Pure smoked-black dark mode & ceramic-glaze posters**: Replace tinted dark gradients on taste maps, composition strips, and share posters with a clean smoked-black obsidian backdrop (`#0A0A0D`), subtle glass borders, and same-family OKLCH glaze tones; refine `Coral Rose` secondary tones to cool rose-plum.
- **Expressive context-aware mascot system (7 moods)**: Graduate large `ShioriCrest` placeholders and empty states (`> 40px`) from the static bookmark ribbon to the theme-adapted **Shiori Spirit** mascot inside a breathable ambient ring while keeping small icons (`<= 40px`) compact. Add **`oops`** (`> <` eyes, wavy mouth, sweat drop, drooping leaf, and `^ ^` cheering tap bounce) for load failures and offline states, **`shy`** for R18-restricted and account-changed screens, plus `curious`, `explorer`, `cozy`, `nostalgic`, and `balanced` with smart auto-inference and keyboard-safe `ExcludeFocus`.
- **Fluid nested swipe gestures & R18 protection**: Upgrade nested horizontal pagers with elastic gliding tabs (`NouveauPagerController`), add Animeko-style R18 content restriction (enabled by default, configurable in Settings to restrict, blur covers, or show), and add the `AGPL-3.0` license.
- Dependency pin: `shiori_ui` (`91b8fee`).

## v0.0.10

- **In-page swipe gestures & dock re-tap**: Add smooth horizontal swipe navigation (`NouveauSwipePager`) across the Bangumi & AniList schedules (day-to-day), Bangumi & AniList hubs, and Library tabs (My Anime / History / Cache), with touch/trackpad ergonomics that preserve desktop text selection and short-landscape scrollability. Re-tapping the active dock or rail tab now smoothly scrolls the page back to top.
- **Schedule layout, accuracy & noise filtering**: Default the weekly Bangumi schedule to popularity order (`doing` + `votes`) instead of subject IDs, collapse the multi-row filter pills into a single breathable control strip (`All / Following`, `Sort` selector, and a `Filter` bottom sheet with Dropped / Watched / Noise toggles), and keep tracked shows always visible.
- **Configurable episode stills & ECH fallback**: Upgrade detail and playback pages to 16:9 episode cards (`NouveauEpisodeStrip` & `showNouveauEpisodeSheet`) with flowing `NouveauStreamingShimmer` loading surfaces. Add **Settings → Playback & downloads → Episode stills** prioritizing AniList `streamingEpisodes` first, with optional fallback to AniZip (`api.ani.zip`, with automatic Cloudflare ECH fallback and AniList proxy routing), user-supplied TMDB v3/v4 keys, or complete disablement.
- **Actionable detail hero, recommendations & series timeline**: Redesign Bangumi and AniList/English Dub detail headers with poster-side air date, status/episode count, 5-star rating, collection bar, full-width play CTA, and explicit **SUB / DUB** switching. Upgrade recommendations to 3-line `NouveauRecommendationRow` cards and add a bidirectional BFS **Series timeline** view.
- **History cards, diagnostics & layout polish**: Remove duplicate top-right dismiss buttons on History cards, separate service titles from hostnames in Connection Diagnostics to prevent truncation, eliminate redundant AniList episode-still requests when media metadata is already loaded, and preserve offline non-anime type badges.
- Dependency pin: `shiori_ui` `0.3.0-pre.17` (`392408b`).

## v0.0.10-pre.2

- **Configurable episode stills (Android preview)**: Add **Settings → Playback & downloads → Episode stills** to disable still fetching completely (zero requests) or select the fallback queried strictly **after** AniList `streamingEpisodes`: AniList only, AniZip community (`api.ani.zip`), or user-supplied TMDB API key (supports both v3 key and v4 Bearer token with in-app connection testing).
- **Episode card shimmer loading**: Show flowing `NouveauStreamingShimmer` surfaces while episode still URLs are being resolved or decoded, fading smoothly to the photo with scrim once decoded and falling back cleanly when disabled or unavailable.
- **Bangumi schedule accuracy & filtering**: Default the weekly Bangumi calendar to popularity order (`doing` + `votes`) instead of raw subject IDs. Add compact `Popular / Top rated / Airtime` sort pills and `Hide dropped / Hide watched / Filter noise` toggles (defaulting dropped and zero-activity/NSFW noise hidden without ever hiding tracked titles), show filtered counts, and display status, rating, and watching count on airtime list rows.
- **Detail, recommendation & series timeline fixes**: Remove duplicate episode pill grids on detail pages; fill missing date/platform and score/collection lines on Bangumi recommendation rows; upgrade multi-season series relation timelines via bidirectional BFS over prequel/sequel links; keep narrow large-text `NouveauEpisodeStrip` and `NouveauStarRating` layouts overflow-free.
- Dependency pin: `shiori_ui` `0.3.0-pre.16` (`b5dc67e`).

## v0.0.10-pre.1

- **Actionable detail hero (Android preview)**: Surface air date, status/episode count, and a 5-star rating directly beside the poster on Bangumi and AniList/English Dub detail pages, followed by collection counts + status button, a full-width primary play bar (with quick episode sheet trigger), and an above-the-fold 16:9 episode preview strip.
- **Episode cards & AniList stills**: Upgrade both detail and playback pages to `NouveauEpisodeStrip` and the 2-column `showNouveauEpisodeSheet` showing episode numbers, titles, watched pills, active wave bars, and `DUB` badges. Integrate public AniList `streamingEpisodes` thumbnails (silently resolved via `bangumi-data` cross-references in Mainland/Bangumi mode with calm botanical fallbacks).
- **Richer recommendations & series timeline**: Switch recommendation lists to `NouveauRecommendationRow` displaying thumbnail, title, air date/format, and collection/score stats. Add a vertical **Series timeline** view highlighting the current season and showing tracking status on related parts.
- **English Dub polish**: Add an explicit **SUB / DUB** track switcher on dub-enabled detail pages and surface linked English dub sources directly inside Bangumi detail actions.
- Dependency pin: `shiori_ui` `0.3.0-pre.16` (`90a67ad`).

## v0.0.9

- **Share & export**: Add a compact **Light / Dark** preview toggle inside share dialogs (`NouveauShareDialog`) so exported cards and posters always match the selected appearance. Exported files now use unique mode-and-timestamp names to prevent stale OS share-sheet thumbnails.
- **Themed QR & project attribution**: Upgrade `NouveauMatrixCode` to an alpha-transparent, theme-synced QR code with a hairline rounded border and clear `Bangumi` / `AniList` source caption. Add monochrome GitHub icon attribution (`github.com/SXP-Simon/shiori`) beneath the brand mark on anime cards and beneath the prompt note on taste posters.
- **Lively Shiori Spirit mascot**: Add a playful squash-stretch-hop-wobble bounce animation on tap and mood changes (with subtle haptics and reduced-motion support), auto-clear the `> <` squeeze wink after bouncing, and ensure the selected recommendation flavor always drives the mascot expression.
- **Home & detail polish**: Remove the redundant top-bar Explore compass icon and legacy Bangumi header sparkles button, promote the Home recommendation preferences trigger to a clear icon-and-label button, and align Bangumi detail loading skeletons (`_Credits` and `_Relations`) 1:1 with loaded heights and shapes to eliminate layout jumps.
- Includes all `v0.0.9-pre.1`–`v0.0.9-pre.5` features: standalone on-device `shiori_recommend` engine (`0.2.2`), open-canvas Taste Profile subpage with weighted Voronoi pebble mosaic, 85-tag catalog modal, interactive score histograms, OP/ED skip prompt improvements, and clipboard quick-jump.

## v0.0.9-pre.5

- Integrate the standalone on-device `shiori_recommend` engine (`0.2.2`) with 85 canonical topical anime tags, AniList/Bangumi aliases, exposure → click → conversion funnel tracking, lifecycle stages, and protective cold-start/diversity guardrails.
- Add the open-canvas **Taste Profile** subpage and compact **Preferences** quick sheet with an interactive weighted Voronoi pebble map (`NouveauTasteMap`), botanical composition ring, searchable 85-tag catalog modal, one-tap presets, and theme-aligned 1/3/6 semantic tones.
- Redesign the **Shiori Spirit** mascot (`NouveauBookmarkMascot`) in `shiori-ui` `0.3.0-pre.13` as a clean modern mochi-blob with an upper-right dual-petal botanical clip matching the Shiori mark, four mood expressions, and tap-to-wink interaction.
- Update the shareable taste poster with the organic pebble mosaic, composition ring, left-aligned prompt note, and bottom-right `Shiori` wordmark signature.
- Replace long score-distribution lists on Bangumi and AniList detail/stats pages with compact interactive `NouveauScoreHistogram` charts.
- Stabilize OP/ED skip prompts when scrubbing back before an intro or ending and reposition the skip prompt to the lower-left above the play/pause control.

## v0.0.9-pre.4

- Both home feeds showcase seasonal and popular titles. Go straight to discovery, shuffle picks, hide individual titles or turn off personalization.
- Double-tap the center to pause or resume and tap near the edges to reveal controls. Customize gestures and keyboard shortcuts. Supported Android devices can enter picture-in-picture on Home, pause for audio interruptions without reclaiming focus and resume cleanly after screenshot previews.
- Playback and Next sit together on the left. The inline player keeps the adjustable 85-second skip. Intros and endings share one preference with countdown and undo controls. Subscription streams can filter confirmed HLS ad breaks.
- Preview Bangumi and AniList titles with a short synopsis, rating, genres and credits. Copy the text or share a card with cover art and a QR code for the public catalog page.
- Action feedback follows your theme and identifies failed or session-only changes. Removing a history entry now offers Undo.
- Resume opens the correct episode. Seeking to the end while paused keeps you on that episode. Skipping the credits uses the position before the jump to decide whether to mark it watched.
- Episode search reuses loaded episodes. Long shelves load rows on demand. Recommendations exclude private entries and keep the last usable feed when a refresh returns no valid titles.
- Empty, retry and sign-in states balance between headers and navigation across home, shelves and detail pages. Improved narrow layouts, large text, whole-value AniList progress and date validation, pending-save form locks and rapid-tap guards across Bangumi bookmarks and AniList actions.
- Shiori UI now provides shared playback controls, forms, menus, sharing and feedback. Both repositories include UI guidelines, examples and automated checks.

## v0.0.9-pre.2

- Bridge Android `Activity.onWindowFocusChanged(true)` into the clipboard detector so switching back from chat/browser apps via Recents, gesture navigation, or floating windows reliably triggers auto-jump once window focus settles.
- Persist a privacy-safe SHA-256 digest and OS clipboard version token (never raw text) so any copied link triggers auto-jump at most once—even across app restarts—until new content is copied.
- Extract Bangumi/AniList URLs even when glued directly to CJK text without spaces or punctuation, and support `m/next.bangumi.tv` and `m/next.chii.in` mirror subdomains.

## v0.0.9-pre.1

- Add full-hierarchy Bangumi and AniList clipboard quick-jump (entries, topics, reply anchors, characters/people, profiles, indexes) with stack-preserving overlays on cold start and resume, mixed-text/multi-link picker sheet, and native metadata probing.
- Add right-edge screen lock and screenshot rail to the player, expand playback speed to 0.25×–3.0× with global persistence, and trim redundant More menu items.
- Render Bangumi BBCode community threads natively (spoilers, quotes, code blocks, image galleries, inline replies) and virtualize long comment lists for smoother scrolling and predictive back transitions.
- Unify status/connection banners onto the atomic `NouveauNoticeBanner` and fix narrow-width alignment across section headers and switch rows.
- Collapse source previews with a searchable all-sources page, pin the Bangumi Filters apply bar, collapse long tag lists by default, and add horizontal edge-fade scroll cues.

## v0.0.8

- Power Library directly from Bangumi (with Watching/Wish/On-hold/Completed/Dropped tabs) and AniList, auto-syncing quick bookmarks.
- Add Animeko-style categorized Bangumi tag facets (10 categories, 114 tags) with multi-tag composition and quarter air-date ranges.
- Collapse stacked Bangumi pill bars into slim underline tabs and a compact single-row mobile filter toolbar.
- Add unified T0–T6 source tiers, Animeko v2 / Kazumi JSON export, desktop Chrome default UA, host-migration hints, and broader media extraction.
- Replace custom shapes and the Bangumi connection padlock with official alpha-transparent Bangumi, Kazumi, and Animeko icons.
- Support custom Bangumi API/image endpoints, KazumiRules mirror failover, inline episode comments, ±7-day/seasonal schedules, and 94% offline English coverage.

## v0.0.8-pre.2

- Add unified T0–T6 source tiers, one-tap sorting, and T5/T6 channel demotion.
- Export tier-sorted Animeko v2 and Kazumi JSON configs via clipboard or share.
- Default sources to desktop Chrome UA with per-source overrides to fix selector misses.
- Show host-migration hints on cross-domain redirects and broaden static/WebView extraction.
- Replace custom shapes with official alpha-transparent Bangumi, Kazumi, and Animeko icons.

## v0.0.8-pre.1

- Add custom Bangumi API/image endpoints and automatic KazumiRules mirror failover.
- Add inline Bangumi/AniList episode comments, first-launch mode prompt, and keyboard fix.
- Separate watch history by viewing mode and record watch timestamps, source, and duration.
- Upgrade schedules to ±7 days and seasonal ranges, add Bangumi search presets and ecosystem icons.
- Expand offline catalog to 94% English coverage for CJK English-mode search and schedule fallback.
- Cache comments and schedules, refine mobile layouts, and automate bi-weekly catalog updates.

## v0.0.7

- Support Fake-IP VPN tunnels for playback sources and streams after verifying public DNS over HTTPS.
- Keep Bangumi collection and 80% episode progress writes on ECH during active encrypted sessions.
- Merge offline index and infobox aliases, fold Traditional and Simplified titles and parse titled episodes.
- Extract direct stream URLs from player iframe parameters and improve WebKit subframe detection.
- Add a Fastly mirror fallback for KazumiRules and optional proxy routing for trace.moe and app updates.
- Prevent redundant Bangumi cover rebuilds and load inline Bangumi post images through ECH.

## v0.0.6

- Tap Shiori to switch catalogs. Both can sync with Bangumi.
- Improved Bangumi connections and cover loading. Fixed catalog errors on some VPNs.
- Choose KazumiRules or Animeko sources. Stalled streams can switch and resume.
- Fine-tune playback with a swipe. See the seconds skipped and slide up to cancel.
- Search by screenshot. Confirm before sending it to trace.moe to find the episode and time.
- Download multiple episodes and manage each show’s downloads in Library.

## v0.0.6-pre.3

- Search either catalog with a screenshot. Confirm before sending it to trace.moe to find the episode and timestamp.
- Switching sources keeps your place when possible. Stalled streams now trigger a faster retry.
- Use the original bottom-right fullscreen button in the 9anime web player on Android.
- Queue multiple episodes from the show or player. Pause, resume or retry downloads by series.
- Fixed unreadable player options in light mode and text showing through dark dialogs.
- Poster ornaments now appear only while the cover is loading.

## v0.0.6-pre.2

- Tap Shiori on Home to switch catalogs. The English catalog can also track with Bangumi.
- Swipe posters on Home, save local bookmarks and sync progress with Bangumi.
- Choose trusted KazumiRules or Animeko sources. New episodes try the last working source first.
- Small icons show search, connection, switching and buffering. See which source is next.
- Pick episodes and adjust brightness or volume in fullscreen. Pause when the episode ends.
- Smaller packages, better subtitles and offline playback. Fixed a Linux window resize crash.

## v0.0.5

- Get Shiori for Linux and macOS, or sign it yourself for iPhone and iPad.
- Edit your bio, profile color and notifications in **AniList → Sync → Edit profile**.
- Check airings and stats, reorder favorites and send private messages.
- Save frames with or without subtitles. Use picture-in-picture on supported Android devices.
- The home screen and covers now show a gentle animation while they load.
- Coral Rose is the new default pink theme. Your saved colors stay the same.
