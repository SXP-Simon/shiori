import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori_recommend/shiori_recommend.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/data/storage/anilist_account.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/content_restriction.dart';
import 'package:shiori/models/episode_thumbnail_settings.dart';
import 'package:shiori/models/player_inputs.dart';
import 'package:shiori/models/playback_sections.dart';

/// Persistent local store backed by [SharedPreferences] for bookmarks,
/// watch progress, cached home feed, custom KazumiRules, and user settings.
class LocalShelfStore {
  static const _kMode = 'shiori_viewing_mode_v1';
  static const _kLinks = 'shiori_bangumi_matches_v1';
  static const _kNetwork = 'shiori_network_v1';
  static const String _kBookmarks = 'shiori_bookmarks_v1';
  static const String _kProgress = 'shiori_progress_v1';
  static const String _kCachedHome = 'shiori_cached_home_v1';
  static const String _kCustomRules = 'shiori_custom_rules_v1';
  static const String _kPaletteIndex = 'shiori_palette_index_v1';
  static const String _kCustomPrimaryColor = 'shiori_custom_primary_color_v1';
  static const String _kCustomSecondaryColor =
      'shiori_custom_secondary_color_v1';
  static const String _kThemeModeIndex = 'shiori_theme_mode_index_v1';
  static const String _kAppLanguage = 'shiori_app_language_v1';
  static const String _kTitleLanguage = 'shiori_title_language_v1';
  static const String _kCaptionStyle = 'shiori_caption_style_v1';
  static const _kSkipSettings = 'shiori_skip_settings_v1';
  static const _kEpisodeThumbnails = 'shiori_episode_thumbnails_v1';
  static const _kNsfwMode = 'shiori_nsfw_mode_v1';
  static const _kPlayerInputs = 'shiori_player_inputs_v1';
  static const String _kPlaybackRate = 'shiori_playback_rate_v1';
  static const String _kAutoPip = 'shiori_auto_pip_v1';
  static const String _kRememberPlaybackRate =
      'shiori_remember_playback_rate_v1';
  static const String _kPreferredAudio = 'shiori_preferred_audio_v1';
  static const String _kPreferredSources = 'shiori_preferred_sources_v1';
  static const String _kDownloads = 'shiori_downloads_v1';
  static const String _kAniListAccount = 'shiori_anilist_account_v2';
  static const String _kAniListToken = 'shiori_anilist_token_v1';
  static const String _kAniListClientId = 'shiori_anilist_client_id_v1';
  static const String _kAniListUser = 'shiori_anilist_user_v1';
  static const String _kAniListAutoSync = 'shiori_anilist_auto_sync_v1';
  static const String _kAniListPublicUpdates =
      'shiori_anilist_public_updates_v1';
  static const String _kClipboardLinkDetect = 'shiori_clipboard_link_detect_v1';
  static const String _kLastClipboardDigest = 'shiori_clipboard_last_digest_v1';
  static const String _kLastClipboardToken = 'shiori_clipboard_last_token_v1';

  SharedPreferences? _prefs;

  AniListAccount _account = const AniListAccount.reader(null);
  bool _accountUnavailable = false;
  bool get aniListAccountUnavailable => _accountUnavailable;

  Future<void>? _opening;

  Future<void> init() =>
      _opening ??= _open().whenComplete(() => _opening = null);

  Future<void> _open() async {
    if (_prefs != null) return;
    _prefs = await SharedPreferences.getInstance();
    try {
      final current = _store.getString(_kAniListAccount);
      if (current != null) {
        _account = await AniListAccount.restore(current);
        await _removeLegacyAccount();
        return;
      }
      final profile = _store.getString(_kAniListUser);
      final legacy = _store.getString(_kAniListToken)?.trim() ?? '';
      if (profile == null && legacy.isEmpty) return;
      final user = profile == null
          ? null
          : AniListUser.fromJson(jsonDecode(profile) as Map<String, dynamic>);
      if (legacy.isEmpty) {
        await saveAniListAccount(AniListAccount.reader(user));
      } else {
        if (user == null) {
          throw LocalizedStateError('账号信息缺失', 'Account details are missing.');
        }
        // Keep the legacy record until a round trip and durable write succeed.
        final next = await AniListAccount.authorized(user, legacy);
        final verified = await AniListAccount.restore(next.encode());
        if (verified.token != legacy) {
          throw LocalizedStateError(
            '无法验证本机授权',
            'Could not verify the saved authorization.',
          );
        }
        await saveAniListAccount(verified);
      }
    } catch (_) {
      // A restored backup can lack the original device key. Do not fall back
      // to obsolete credentials or prevent the rest of Shiori from opening.
      _account = const AniListAccount.reader(null);
      _accountUnavailable = true;
    }
  }

  SharedPreferences get _store {
    final p = _prefs;
    if (p == null) {
      throw StateError('LocalShelfStore.init() must be called before use.');
    }
    return p;
  }

  // A bad preference should affect only that field, not block app startup.
  // Credential migration above intentionally treats invalid types as errors.
  T? _read<T>(String key) {
    final value = _store.get(key);
    return value is T ? value : null;
  }

  bool hasSavedMode() => _read<List>(_kMode) != null;

  bool isFreshInstall() => _store.getKeys().isEmpty;

  (ViewingMode, TrackingService) loadMode() {
    final values = _read<List>(_kMode);
    return (
      values?.firstOrNull == ViewingMode.mainland.name
          ? ViewingMode.mainland
          : ViewingMode.english,
      values?.elementAtOrNull(1) == TrackingService.bangumi.name
          ? TrackingService.bangumi
          : TrackingService.aniList,
    );
  }

  Future<void> saveMode(ViewingMode mode, TrackingService tracker) async {
    if (!await _store.setStringList(_kMode, [mode.name, tracker.name])) {
      throw LocalizedStateError('无法保存追番模式', 'Could not save the viewing mode.');
    }
  }

  void restoreNetwork(WatchNetwork network) {
    final values =
        _read<List>(_kNetwork)?.whereType<String>().toList() ??
        const <String>[];
    final settings = values.skip(1);
    String readEndpoint(String prefix, String defaultHost) {
      final entry = settings
          .where((s) => s.startsWith(prefix))
          .firstOrNull
          ?.substring(prefix.length);
      if (entry == null) return '';
      return BangumiEndpoints.parse(entry, defaultHost: defaultHost) ?? '';
    }

    network.configure(
      values.firstOrNull ?? '',
      {
        for (final service in NetworkService.values)
          if (settings.contains(service.name)) service,
      },
      bangumiConnection: BangumiConnection.values.firstWhere(
        (mode) => settings.contains('bangumi:${mode.name}'),
        orElse: () => BangumiConnection.auto,
      ),
      bangumiEndpoints: BangumiEndpoints(
        api: readEndpoint('bgm-api:', 'api.bgm.tv'),
        next: readEndpoint('bgm-next:', 'next.bgm.tv'),
        image: readEndpoint('bgm-image:', 'lain.bgm.tv'),
      ),
    );
  }

  Future<void> saveNetwork(
    String address,
    Set<NetworkService> services, {
    BangumiConnection bangumiConnection = BangumiConnection.auto,
    BangumiEndpoints bangumiEndpoints = const BangumiEndpoints(),
  }) async {
    final normalized = bangumiEndpoints.normalized();
    if (!await _store.setStringList(_kNetwork, [
      address,
      for (final service in services) service.name,
      // Older builds ignore unknown service names. Keep this single write
      // atomic even when no proxy address is configured.
      'bangumi:${bangumiConnection.name}',
      if (normalized.api.isNotEmpty) 'bgm-api:${normalized.api}',
      if (normalized.next.isNotEmpty) 'bgm-next:${normalized.next}',
      if (normalized.image.isNotEmpty) 'bgm-image:${normalized.image}',
    ])) {
      throw LocalizedStateError(
        '无法保存连接设置',
        'Could not save the connection settings.',
      );
    }
  }

  Map<String, int> loadBangumiLinks() {
    try {
      final raw =
          jsonDecode(_read<String>(_kLinks) ?? '{}') as Map<String, dynamic>;
      return {
        for (final e in raw.entries)
          if (e.key.isNotEmpty && e.value is int && e.value > 0)
            e.key: e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> saveBangumiLinks(Map<String, int> links) async {
    if (!await _store.setString(_kLinks, jsonEncode(links))) {
      throw LocalizedStateError('无法保存番剧关联', 'Could not save the match.');
    }
  }

  List<AnimeCardItem> loadBookmarks() {
    final raw = _read<String>(_kBookmarks);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => AnimeCardItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveBookmarks(List<AnimeCardItem> items) async {
    final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
    if (!await _store.setString(_kBookmarks, encoded)) {
      throw LocalizedStateError('无法保存书签', 'Could not save bookmarks.');
    }
  }

  Map<String, WatchProgress> loadProgressMap() {
    final raw = _read<String>(_kProgress);
    if (raw == null || raw.isEmpty) return <String, WatchProgress>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, WatchProgress>{};
      final out = <String, WatchProgress>{};
      for (final entry in decoded.entries) {
        if (entry.value is Map) {
          out[entry.key.toString()] = WatchProgress.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
      return out;
    } catch (_) {
      return <String, WatchProgress>{};
    }
  }

  Future<void> saveProgressMap(Map<String, WatchProgress> map) async {
    if (!await _store.setString(_kProgress, WatchProgress.encodeMap(map))) {
      throw LocalizedStateError('无法保存观看记录', 'Could not save watch history.');
    }
  }

  HomeFeed? loadCachedHome() {
    final raw = _read<String>(_kCachedHome);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final feed = HomeFeed.fromJson(Map<String, dynamic>.from(decoded));
      // Older versions could cache a challenge page as an empty home.
      return feed.isEmpty ? null : feed;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCachedHome(HomeFeed feed) async {
    await _store.setString(_kCachedHome, jsonEncode(feed.toJson()));
  }

  static const _personalize = 'shiori_personalize_home_v1';
  static const _hidden = 'shiori_hidden_recommendations_v1';
  bool loadPersonalizeHome() => _read<bool>(_personalize) ?? true;
  Set<String> loadHiddenRecommendations() => Set.unmodifiable(
    (_read<List>(_hidden) ?? const [])
        .whereType<String>()
        .where((id) => id.isNotEmpty && id.length <= 255)
        .take(200),
  );

  Future<void> savePersonalizeHome(bool value) async {
    if (!await _store.setBool(_personalize, value)) {
      throw StateError(_personalize);
    }
  }

  Future<void> saveHiddenRecommendations(Set<String> ids) async {
    if (!await _store.setStringList(_hidden, ids.toList())) {
      throw StateError(_hidden);
    }
  }

  static const _recommendFlavor = 'shiori_recommend_flavor_v1';
  static const _tasteLedgerPrefix = 'shiori_taste_ledger_v1_';
  static const _tasteGuideDismissedPrefix = 'shiori_taste_guide_dismissed_v1_';
  static const int _maxTasteLedgerBytes = 192 * 1024;

  RecommendationFlavor loadRecommendationFlavor() =>
      RecommendationFlavor.fromName(_read<String>(_recommendFlavor));

  Future<void> saveRecommendationFlavor(RecommendationFlavor flavor) async {
    if (!await _store.setString(_recommendFlavor, flavor.name)) {
      throw StateError(_recommendFlavor);
    }
  }

  bool loadTasteGuideDismissed(String scope) =>
      _read<bool>('$_tasteGuideDismissedPrefix$scope') ?? false;

  Future<void> saveTasteGuideDismissed(String scope, bool value) async {
    final key = '$_tasteGuideDismissedPrefix$scope';
    if (!await _store.setBool(key, value)) {
      throw StateError(key);
    }
  }

  TasteLedger loadTasteLedger(String scope) {
    final key = '$_tasteLedgerPrefix$scope';
    final raw = _read<String>(key);
    if (raw == null || raw.isEmpty || raw.length > _maxTasteLedgerBytes) {
      return TasteLedger();
    }
    try {
      return TasteLedger.fromJson(jsonDecode(raw));
    } catch (_) {
      return TasteLedger();
    }
  }

  Future<void> saveTasteLedger(String scope, TasteLedger ledger) async {
    final key = '$_tasteLedgerPrefix$scope';
    final encoded = jsonEncode(ledger.toJson());
    if (encoded.length > _maxTasteLedgerBytes) return;
    if (!await _store.setString(key, encoded)) {
      throw StateError(key);
    }
  }

  Future<void> clearTasteLedger(String scope) async {
    await _store.remove('$_tasteLedgerPrefix$scope');
    await _store.remove('$_tasteGuideDismissedPrefix$scope');
  }

  // Public seasonal cards only. No ranked results, account IDs or history.
  Map<String, dynamic>? cachedSeason(ViewingMode mode) {
    final raw = _prefs?.get('shiori_season_v1_${mode.name}');
    if (raw is! String || raw.length > 96 * 1024) return null;
    try {
      final data = jsonDecode(raw);
      return data is Map<String, dynamic> ? data : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> saveSeason(ViewingMode mode, Map<String, dynamic> data) async {
    final raw = jsonEncode(data);
    if (raw.length <= 96 * 1024) {
      await _prefs?.setString('shiori_season_v1_${mode.name}', raw);
    }
  }

  List<KazumiRule> loadCustomRules() {
    final raw = _read<String>(_kCustomRules);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map(
            (e) => KazumiRule.fromJson(
              Map<String, dynamic>.from(e),
              builtIn: false,
            ),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCustomRules(List<KazumiRule> rules) async {
    final customOnly = rules.where((r) => !r.builtIn).toList();
    final encoded = jsonEncode(customOnly.map((e) => e.toJson()).toList());
    await _store.setString(_kCustomRules, encoded);
  }

  int? loadPaletteIndex() => _read<int>(_kPaletteIndex);

  Future<void> savePaletteIndex(int index) async {
    await _store.setInt(_kPaletteIndex, index);
  }

  (int?, int?) loadCustomBrandColors() =>
      (_read<int>(_kCustomPrimaryColor), _read<int>(_kCustomSecondaryColor));

  Future<void> saveCustomBrandColors(int? primary, int? secondary) async {
    if (primary == null || secondary == null) {
      await _store.remove(_kCustomPrimaryColor);
      await _store.remove(_kCustomSecondaryColor);
      return;
    }
    await _store.setInt(_kCustomPrimaryColor, primary);
    await _store.setInt(_kCustomSecondaryColor, secondary);
  }

  int loadThemeModeIndex() => _read<int>(_kThemeModeIndex) ?? 0;

  Future<void> saveThemeModeIndex(int index) async {
    await _store.setInt(_kThemeModeIndex, index);
  }

  AppLanguage loadAppLanguage() =>
      AppLanguage.fromCode(_store.get(_kAppLanguage));

  Future<void> saveAppLanguage(AppLanguage language) async {
    await _store.setString(_kAppLanguage, language.name);
  }

  TitleLanguage loadTitleLanguage() {
    final raw = _read<String>(_kTitleLanguage);
    return raw == TitleLanguage.jp.name ? TitleLanguage.jp : TitleLanguage.en;
  }

  Future<void> saveTitleLanguage(TitleLanguage lang) async {
    await _store.setString(_kTitleLanguage, lang.name);
  }

  ({String size, bool systemFont, bool backdrop}) loadCaptionStyle() {
    final values =
        _read<List>(_kCaptionStyle)?.whereType<String>() ?? const <String>[];
    return (
      size: values.firstOrNull ?? 'standard',
      systemFont: values.contains('system'),
      backdrop: !values.contains('outline'),
    );
  }

  Future<void> saveCaptionStyle({
    required String size,
    required bool systemFont,
    required bool backdrop,
  }) async {
    await _store.setStringList(_kCaptionStyle, [
      size,
      if (systemFont) 'system',
      if (!backdrop) 'outline',
    ]);
  }

  // Both the inline and fullscreen routes observe the same saved settings.
  late final _playerInputs = ValueNotifier(
    PlayerInputs.decode(_read<String>(_kPlayerInputs)),
  );
  ValueListenable<PlayerInputs> get playerInputs => _playerInputs;

  Future<void> savePlayerInputs(PlayerInputs inputs) async {
    if (!await _store.setString(_kPlayerInputs, inputs.encode())) {
      throw LocalizedStateError('无法保存播放操作', 'Could not save player controls.');
    }
    _playerInputs.value = inputs;
  }

  static const double minPlaybackRate = 0.25;
  static const double maxPlaybackRate = 4.0;

  double loadPlaybackRate() {
    final raw = _store.get(_kPlaybackRate);
    final value = raw is num ? raw.toDouble() : null;
    if (value == null ||
        !value.isFinite ||
        value < minPlaybackRate ||
        value > maxPlaybackRate) {
      return 1.0;
    }
    return value;
  }

  Future<bool> savePlaybackRate(double rate) {
    final clamped = rate.isFinite
        ? rate.clamp(minPlaybackRate, maxPlaybackRate)
        : 1.0;
    return _store.setDouble(_kPlaybackRate, clamped);
  }

  SkipSettings loadSkipSettings() {
    final value = _read<String>(_kSkipSettings);
    if (value == null) return const SkipSettings();
    try {
      return SkipSettings.fromJson(jsonDecode(value));
    } on FormatException {
      return const SkipSettings();
    }
  }

  Future<bool> saveSkipSettings(SkipSettings value) =>
      _store.setString(_kSkipSettings, jsonEncode(value.toJson()));

  EpisodeThumbnailSettings loadEpisodeThumbnailSettings() {
    final value = _read<String>(_kEpisodeThumbnails);
    if (value == null) return const EpisodeThumbnailSettings();
    try {
      return EpisodeThumbnailSettings.fromJson(jsonDecode(value));
    } on FormatException {
      return const EpisodeThumbnailSettings();
    }
  }

  Future<bool> saveEpisodeThumbnailSettings(EpisodeThumbnailSettings value) =>
      _store.setString(_kEpisodeThumbnails, jsonEncode(value.toJson()));

  NsfwMode loadNsfwMode() => NsfwMode.parse(_read<String>(_kNsfwMode));

  Future<bool> saveNsfwMode(NsfwMode value) =>
      _store.setString(_kNsfwMode, value.storageKey);

  bool loadAutoPip() => _read<bool>(_kAutoPip) ?? true;

  Future<bool> saveAutoPip(bool value) => _store.setBool(_kAutoPip, value);

  bool loadRememberPlaybackRate() =>
      _read<bool>(_kRememberPlaybackRate) ?? true;

  Future<bool> saveRememberPlaybackRate(bool value) =>
      _store.setBool(_kRememberPlaybackRate, value);

  AudioTrack loadPreferredAudio() {
    final raw = _read<String>(_kPreferredAudio);
    return raw == AudioTrack.dub.name ? AudioTrack.dub : AudioTrack.sub;
  }

  Future<void> savePreferredAudio(AudioTrack track) async {
    await _store.setString(_kPreferredAudio, track.name);
  }

  Map<String, String> loadPreferredSources() {
    final raw = _read<String>(_kPreferredSources);
    if (raw == null || raw.isEmpty) return <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final out = <String, String>{};
      for (final entry in decoded.entries) {
        final key = entry.key.toString().trim();
        final value = entry.value?.toString().trim() ?? '';
        if (key.isNotEmpty && value.isNotEmpty) {
          out[key] = value;
        }
      }
      return out;
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> savePreferredSources(Map<String, String> map) async {
    await _store.setString(_kPreferredSources, jsonEncode(map));
  }

  List<DownloadTaskRecord> loadDownloads() {
    final raw = _read<String>(_kDownloads);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => DownloadTaskRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveDownloads(List<DownloadTaskRecord> records) async {
    final encoded = DownloadTaskRecord.encodeList(records);
    try {
      if (await _store.setString(_kDownloads, encoded)) return;
    } on Exception {
      // Platforms can either report a failed write or throw.
    }
    // The preferences plugin updates its cache before the platform confirms
    // the write. Avoid restoring the unsaved queue from that cache.
    await _store.reload();
    throw LocalizedStateError(
      '无法保存离线任务，请检查设备存储空间',
      'Could not save downloads. Check the available storage.',
    );
  }

  String loadAniListToken() => _account.token;
  AniListUser? loadAniListUser() => _account.user;

  Future<void> _removeLegacyAccount() async {
    for (final key in [_kAniListToken, _kAniListUser]) {
      if (_store.containsKey(key)) await _store.remove(key);
    }
  }

  Future<void> saveAniListAccount(AniListAccount account) async {
    // A signed-out record supersedes any older credentials even after an
    // interrupted migration. Never persist an unprotected token.
    _account = account;
    _accountUnavailable = false;
    if (!await _store.setString(_kAniListAccount, account.encode())) {
      throw LocalizedStateError(
        '无法保存 AniList 账号，请检查设备存储空间',
        'Could not save your AniList account. Check the available storage.',
      );
    }
    await _removeLegacyAccount();
  }

  Future<void> saveAniListUser(AniListUser user) =>
      saveAniListAccount(_account.withProfile(user));

  String loadAniListClientId() => _read<String>(_kAniListClientId) ?? '';

  Future<void> saveAniListClientId(String clientId) async {
    if (clientId.trim().isEmpty) {
      await _store.remove(_kAniListClientId);
    } else {
      await _store.setString(_kAniListClientId, clientId.trim());
    }
  }

  bool loadAniListAutoSync() => _read<bool>(_kAniListAutoSync) ?? true;

  Future<void> _saveSwitch(String key, bool value) async {
    if (!await _store.setBool(key, value)) {
      throw LocalizedStateError(
        '设置仅本次有效',
        'Setting applies to this session only.',
      );
    }
  }

  Future<void> saveAniListAutoSync(bool value) =>
      _saveSwitch(_kAniListAutoSync, value);

  bool loadAniListPublicUpdates() =>
      _read<bool>(_kAniListPublicUpdates) ?? true;

  Future<void> saveAniListPublicUpdates(bool value) =>
      _saveSwitch(_kAniListPublicUpdates, value);

  bool loadClipboardLinkDetect() => _read<bool>(_kClipboardLinkDetect) ?? true;

  Future<void> saveClipboardLinkDetect(bool value) =>
      _saveSwitch(_kClipboardLinkDetect, value);

  /// Persisted SHA-256 digest of the last processed clipboard payload so the
  /// same link never re-triggers auto-jump on subsequent cold launches.
  String? loadLastClipboardDigest() {
    final prefs = _prefs;
    if (prefs == null) return null;
    final value = prefs.get(_kLastClipboardDigest);
    return value is String && value.isNotEmpty ? value : null;
  }

  /// Persisted OS clipboard version token (Android timestamp / iOS changeCount)
  /// to skip reading unchanged clips on cold start as well.
  String? loadLastClipboardToken() {
    final prefs = _prefs;
    if (prefs == null) return null;
    final value = prefs.get(_kLastClipboardToken);
    return value is String && value.isNotEmpty ? value : null;
  }

  Future<void> saveLastClipboardFingerprint({
    String? digest,
    String? token,
  }) async {
    final prefs = _prefs;
    if (prefs == null) return;
    if (digest != null && digest.isNotEmpty) {
      await prefs.setString(_kLastClipboardDigest, digest);
    }
    if (token != null && token.isNotEmpty) {
      await prefs.setString(_kLastClipboardToken, token);
    }
  }
}
