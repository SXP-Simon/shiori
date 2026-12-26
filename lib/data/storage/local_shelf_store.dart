import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/models/anime_models.dart';

/// Persistent local store backed by [SharedPreferences] for bookmarks,
/// watch progress, cached home feed, custom KazumiRules, and user settings.
class LocalShelfStore {
  static const String _kBookmarks = 'shiori_bookmarks_v1';
  static const String _kProgress = 'shiori_progress_v1';
  static const String _kCachedHome = 'shiori_cached_home_v1';
  static const String _kCustomRules = 'shiori_custom_rules_v1';
  static const String _kPaletteIndex = 'shiori_palette_index_v1';
  static const String _kThemeModeIndex = 'shiori_theme_mode_index_v1';
  static const String _kTitleLanguage = 'shiori_title_language_v1';
  static const String _kPreferredAudio = 'shiori_preferred_audio_v1';
  static const String _kPreferredSources = 'shiori_preferred_sources_v1';
  static const String _kDownloads = 'shiori_downloads_v1';
  static const String _kAniListToken = 'shiori_anilist_token_v1';
  static const String _kAniListClientId = 'shiori_anilist_client_id_v1';
  static const String _kAniListUser = 'shiori_anilist_user_v1';
  static const String _kAniListAutoSync = 'shiori_anilist_auto_sync_v1';
  static const String _kAniListPublicUpdates = 'shiori_anilist_public_updates_v1';

  SharedPreferences? _prefs;

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  SharedPreferences get _store {
    final p = _prefs;
    if (p == null) {
      throw StateError('LocalShelfStore.init() must be called before use.');
    }
    return p;
  }

  List<AnimeCardItem> loadBookmarks() {
    final raw = _store.getString(_kBookmarks);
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
    await _store.setString(_kBookmarks, encoded);
  }

  Map<String, WatchProgress> loadProgressMap() {
    final raw = _store.getString(_kProgress);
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
    await _store.setString(_kProgress, WatchProgress.encodeMap(map));
  }

  HomeFeed? loadCachedHome() {
    final raw = _store.getString(_kCachedHome);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return HomeFeed.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCachedHome(HomeFeed feed) async {
    await _store.setString(_kCachedHome, jsonEncode(feed.toJson()));
  }

  List<KazumiRule> loadCustomRules() {
    final raw = _store.getString(_kCustomRules);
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

  int loadPaletteIndex() => _store.getInt(_kPaletteIndex) ?? 0;

  Future<void> savePaletteIndex(int index) async {
    await _store.setInt(_kPaletteIndex, index);
  }

  int loadThemeModeIndex() => _store.getInt(_kThemeModeIndex) ?? 0;

  Future<void> saveThemeModeIndex(int index) async {
    await _store.setInt(_kThemeModeIndex, index);
  }

  TitleLanguage loadTitleLanguage() {
    final raw = _store.getString(_kTitleLanguage);
    return raw == TitleLanguage.jp.name ? TitleLanguage.jp : TitleLanguage.en;
  }

  Future<void> saveTitleLanguage(TitleLanguage lang) async {
    await _store.setString(_kTitleLanguage, lang.name);
  }

  AudioTrack loadPreferredAudio() {
    final raw = _store.getString(_kPreferredAudio);
    return raw == AudioTrack.dub.name ? AudioTrack.dub : AudioTrack.sub;
  }

  Future<void> savePreferredAudio(AudioTrack track) async {
    await _store.setString(_kPreferredAudio, track.name);
  }

  Map<String, String> loadPreferredSources() {
    final raw = _store.getString(_kPreferredSources);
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
    final raw = _store.getString(_kDownloads);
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
    await _store.setString(_kDownloads, DownloadTaskRecord.encodeList(records));
  }

  String loadAniListToken() => _store.getString(_kAniListToken) ?? '';

  Future<void> saveAniListToken(String token) async {
    if (token.trim().isEmpty) {
      await _store.remove(_kAniListToken);
    } else {
      await _store.setString(_kAniListToken, token.trim());
    }
  }

  String loadAniListClientId() => _store.getString(_kAniListClientId) ?? '';

  Future<void> saveAniListClientId(String clientId) async {
    if (clientId.trim().isEmpty) {
      await _store.remove(_kAniListClientId);
    } else {
      await _store.setString(_kAniListClientId, clientId.trim());
    }
  }

  AniListUser? loadAniListUser() {
    final raw = _store.getString(_kAniListUser);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return AniListUser.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveAniListUser(AniListUser? user) async {
    if (user == null) {
      await _store.remove(_kAniListUser);
    } else {
      await _store.setString(_kAniListUser, jsonEncode(user.toJson()));
    }
  }

  bool loadAniListAutoSync() => _store.getBool(_kAniListAutoSync) ?? true;

  Future<void> saveAniListAutoSync(bool value) async {
    await _store.setBool(_kAniListAutoSync, value);
  }

  bool loadAniListPublicUpdates() =>
      _store.getBool(_kAniListPublicUpdates) ?? true;

  Future<void> saveAniListPublicUpdates(bool value) async {
    await _store.setBool(_kAniListPublicUpdates, value);
  }
}
