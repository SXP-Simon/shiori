import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/core/rules/xpath_rule_engine.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori_ui/shiori_ui.dart';

class AppController extends ChangeNotifier {
  AppController({
    NineAnimeClient? client,
    StreamResolver? resolver,
    XPathRuleEngine? ruleEngine,
    LocalShelfStore? store,
    AniListClient? anilist,
    HlsDownloadManager? downloads,
    UpdateController? updates,
  })  : client = client ?? NineAnimeClient(),
        resolver = resolver ?? StreamResolver(),
        ruleEngine = ruleEngine ?? XPathRuleEngine(),
        store = store ?? LocalShelfStore(),
        anilist = anilist ?? AniListClient() {
    this.downloads = downloads ??
        HlsDownloadManager(
          resolver: this.resolver,
          store: this.store,
        );
    this.downloads.addListener(notifyListeners);
    this.updates = updates ?? UpdateController();
    this.updates.addListener(notifyListeners);
  }

  final NineAnimeClient client;
  final StreamResolver resolver;
  final XPathRuleEngine ruleEngine;
  final LocalShelfStore store;
  final AniListClient anilist;
  late final HlsDownloadManager downloads;
  late final UpdateController updates;

  BotanicalPalette _palette = BotanicalPalette.celadon;
  ThemeMode _themeMode = ThemeMode.system;
  TitleLanguage _titleLanguage = TitleLanguage.en;
  AudioTrack _preferredAudio = AudioTrack.sub;

  HomeFeed? _homeFeed;
  bool _homeLoading = false;
  String? _homeError;

  final List<AnimeCardItem> _bookmarks = <AnimeCardItem>[];
  final Map<String, WatchProgress> _progressMap = <String, WatchProgress>{};
  final Map<String, String> _preferredSources = <String, String>{};
  final List<KazumiRule> _rules = <KazumiRule>[];
  int _activeRuleIndex = 0;

  String _anilistToken = '';
  String _anilistClientId = '';
  AniListUser? _anilistUser;
  bool _anilistAutoSync = true;
  bool _anilistPublicUpdates = true;

  BotanicalPalette get palette => _palette;
  ThemeMode get themeMode => _themeMode;
  TitleLanguage get titleLanguage => _titleLanguage;
  AudioTrack get preferredAudio => _preferredAudio;

  HomeFeed? get homeFeed => _homeFeed;
  bool get homeLoading => _homeLoading;
  String? get homeError => _homeError;

  List<AnimeCardItem> get bookmarks => List<AnimeCardItem>.unmodifiable(_bookmarks);

  List<WatchProgress> get resumeList {
    final list = _progressMap.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list;
  }

  List<KazumiRule> get rules => List<KazumiRule>.unmodifiable(_rules);
  KazumiRule? get activeRule =>
      _rules.isEmpty ? null : _rules[_activeRuleIndex.clamp(0, _rules.length - 1)];
  int get activeRuleIndex => _activeRuleIndex;

  bool isBookmarked(String slug) => _bookmarks.any((e) => e.slug == slug);

  WatchProgress? progressFor(String slug) => _progressMap[slug];

  String? preferredSourceFor(String slug) {
    final key = slug.trim();
    if (key.isEmpty) return null;
    return _preferredSources[key];
  }

  String get anilistToken => _anilistToken;
  String get anilistClientId => _anilistClientId;
  AniListUser? get anilistUser => _anilistUser;
  bool get anilistAutoSync => _anilistAutoSync;
  bool get anilistPublicUpdates => _anilistPublicUpdates;
  bool get isAniListAuthenticated => _anilistToken.isNotEmpty;
  bool get hasAniListProfile => _anilistUser != null;

  @override
  void dispose() {
    downloads.removeListener(notifyListeners);
    updates.removeListener(notifyListeners);
    updates.dispose();
    super.dispose();
  }

  Future<void> bootstrap({bool fetchRemote = true}) async {
    await store.init();

    final pIdx = store.loadPaletteIndex();
    if (pIdx >= 0 && pIdx < BotanicalPalette.values.length) {
      _palette = BotanicalPalette.values[pIdx];
    }
    final tIdx = store.loadThemeModeIndex();
    if (tIdx >= 0 && tIdx < ThemeMode.values.length) {
      _themeMode = ThemeMode.values[tIdx];
    }
    _titleLanguage = store.loadTitleLanguage();
    _preferredAudio = store.loadPreferredAudio();

    _bookmarks
      ..clear()
      ..addAll(store.loadBookmarks());
    _progressMap
      ..clear()
      ..addAll(store.loadProgressMap());
    _preferredSources
      ..clear()
      ..addAll(store.loadPreferredSources());
    _anilistToken = store.loadAniListToken();
    _anilistClientId = store.loadAniListClientId();
    _anilistUser = store.loadAniListUser();
    _anilistAutoSync = store.loadAniListAutoSync();
    _anilistPublicUpdates = store.loadAniListPublicUpdates();
    downloads.loadPersisted();

    _homeFeed = store.loadCachedHome();

    await _loadRules();
    notifyListeners();

    if (fetchRemote) {
      await refreshHome();
    }
  }

  Future<void> _loadRules() async {
    _rules.clear();
    try {
      final raw = await rootBundle.loadString('assets/rules/9anime_ms.json');
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _rules.add(KazumiRule.fromJson(decoded, builtIn: true));
      }
    } catch (_) {
      // Fallback built-in rule if asset bundle is unavailable in isolated unit tests.
      _rules.add(
        const KazumiRule(
          api: '5',
          type: 'anime',
          name: '9anime.ms',
          version: '1.0',
          baseURL: 'https://9anime.ms/',
          searchURL: 'https://9anime.ms/search?q=@keyword',
          searchList: "//article[@class='ix-card']",
          searchName: './/h3/a',
          searchResult: './/h3/a',
          searchCover: './/img',
          chapterRoads: '//div[@data-ix-eplist]',
          chapterResult: ".//a[@class='ix-ep']",
          builtIn: true,
        ),
      );
    }
    _rules.addAll(store.loadCustomRules());
  }

  Future<void> refreshHome() async {
    if (_homeLoading) return;
    _homeLoading = true;
    _homeError = null;
    notifyListeners();
    try {
      final feed = await client.fetchHome();
      _homeFeed = feed;
      await store.saveCachedHome(feed);
    } catch (e) {
      _homeError = e.toString();
    } finally {
      _homeLoading = false;
      notifyListeners();
    }
  }

  Future<void> setPalette(BotanicalPalette value) async {
    if (_palette == value) return;
    _palette = value;
    notifyListeners();
    await store.savePaletteIndex(value.index);
  }

  Future<void> setThemeMode(ThemeMode value) async {
    if (_themeMode == value) return;
    _themeMode = value;
    notifyListeners();
    await store.saveThemeModeIndex(value.index);
  }

  Future<void> setTitleLanguage(TitleLanguage value) async {
    if (_titleLanguage == value) return;
    _titleLanguage = value;
    notifyListeners();
    await store.saveTitleLanguage(value);
  }

  Future<void> setPreferredAudio(AudioTrack value) async {
    if (_preferredAudio == value) return;
    _preferredAudio = value;
    notifyListeners();
    await store.savePreferredAudio(value);
  }

  Future<void> setPreferredSource(String slug, String sourceKey) async {
    final cleanSlug = slug.trim();
    final cleanKey = sourceKey.trim();
    if (cleanSlug.isEmpty || cleanKey.isEmpty) return;
    if (_preferredSources[cleanSlug] == cleanKey) return;
    _preferredSources[cleanSlug] = cleanKey;
    notifyListeners();
    await store.savePreferredSources(_preferredSources);
  }

  Future<void> setAniListClientId(String clientId) async {
    final clean = clientId.trim();
    if (_anilistClientId == clean) return;
    _anilistClientId = clean;
    notifyListeners();
    await store.saveAniListClientId(clean);
  }

  Future<AniListUser> connectAniListWithToken(String token) async {
    final clean = token.trim();
    if (clean.isEmpty) {
      throw ArgumentError('Access Token 不能为空');
    }
    final user = await anilist.fetchViewer(clean);
    _anilistToken = clean;
    _anilistUser = user;
    notifyListeners();
    await store.saveAniListToken(clean);
    await store.saveAniListUser(user);
    return user;
  }

  Future<AniListUser> bindPublicAniListUser(String username) async {
    final clean = username.trim();
    if (clean.isEmpty) {
      throw ArgumentError('用户名不能为空');
    }
    final user = await anilist.fetchPublicUser(clean);
    _anilistToken = '';
    _anilistUser = user;
    notifyListeners();
    await store.saveAniListToken('');
    await store.saveAniListUser(user);
    return user;
  }

  Future<AniListUser?> refreshAniListProfile() async {
    if (_anilistToken.isNotEmpty) {
      final user = await anilist.fetchViewer(_anilistToken);
      _anilistUser = user;
      notifyListeners();
      await store.saveAniListUser(user);
      return user;
    }
    if (_anilistUser != null && _anilistUser!.name.isNotEmpty) {
      final user = await anilist.fetchPublicUser(_anilistUser!.name);
      _anilistUser = user;
      notifyListeners();
      await store.saveAniListUser(user);
      return user;
    }
    return null;
  }

  Future<void> disconnectAniList() async {
    _anilistToken = '';
    _anilistUser = null;
    notifyListeners();
    await store.saveAniListToken('');
    await store.saveAniListUser(null);
  }

  Future<void> setAniListAutoSync(bool value) async {
    if (_anilistAutoSync == value) return;
    _anilistAutoSync = value;
    notifyListeners();
    await store.saveAniListAutoSync(value);
  }

  Future<void> setAniListPublicUpdates(bool value) async {
    if (_anilistPublicUpdates == value) return;
    _anilistPublicUpdates = value;
    notifyListeners();
    await store.saveAniListPublicUpdates(value);
  }

  Future<AniListMediaListEntry?> syncAniListProgress({
    required int mediaId,
    required int episodeNumber,
    int? totalEpisodes,
    AniListMediaStatus? status,
    double? score,
    String? notes,
  }) async {
    if (!isAniListAuthenticated || mediaId <= 0) return null;
    final resolvedStatus = status ??
        ((totalEpisodes != null &&
                totalEpisodes > 0 &&
                episodeNumber >= totalEpisodes)
            ? AniListMediaStatus.completed
            : AniListMediaStatus.current);
    return anilist.saveMediaListEntry(
      token: _anilistToken,
      mediaId: mediaId,
      status: resolvedStatus,
      progress: episodeNumber,
      score: score,
      isPrivate: !_anilistPublicUpdates,
      notes: notes,
    );
  }

  Future<bool?> toggleAniListFavourite(int mediaId) async {
    if (!isAniListAuthenticated || mediaId <= 0) return null;
    return anilist.toggleFavourite(token: _anilistToken, animeId: mediaId);
  }

  Future<AniListActivityItem?> postAniListActivity(String text) async {
    if (!isAniListAuthenticated || text.trim().isEmpty) return null;
    return anilist.postTextActivity(token: _anilistToken, text: text.trim());
  }

  Future<void> toggleBookmark(AnimeCardItem item) async {
    final idx = _bookmarks.indexWhere((e) => e.slug == item.slug);
    if (idx >= 0) {
      _bookmarks.removeAt(idx);
    } else {
      _bookmarks.insert(0, item);
    }
    notifyListeners();
    await store.saveBookmarks(_bookmarks);
  }

  Future<void> saveProgress(WatchProgress progress) async {
    final existing = _progressMap[progress.slug];
    final mergedWatched = <int>{
      ...?existing?.watchedEpisodes,
      ...progress.watchedEpisodes,
      progress.episodeNumber,
    };
    _progressMap[progress.slug] = progress.copyWith(
      watchedEpisodes: mergedWatched,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    notifyListeners();
    await store.saveProgressMap(_progressMap);
  }

  Future<void> removeProgress(String slug) async {
    if (_progressMap.remove(slug) == null) return;
    notifyListeners();
    await store.saveProgressMap(_progressMap);
  }

  void selectRule(int index) {
    if (index < 0 || index >= _rules.length) return;
    _activeRuleIndex = index;
    notifyListeners();
  }

  Future<void> addCustomRule(KazumiRule rule) async {
    final existing = _rules.indexWhere((r) => !r.builtIn && r.name == rule.name);
    if (existing >= 0) {
      _rules[existing] = rule;
    } else {
      _rules.add(rule);
    }
    notifyListeners();
    await store.saveCustomRules(_rules);
  }

  Future<void> removeCustomRule(String name) async {
    _rules.removeWhere((r) => !r.builtIn && r.name == name);
    if (_activeRuleIndex >= _rules.length) {
      _activeRuleIndex = 0;
    }
    notifyListeners();
    await store.saveCustomRules(_rules);
  }

  /// Seed state directly for widget tests without live network.
  void seedForTest({
    HomeFeed? feed,
    List<AnimeCardItem>? bookmarks,
    List<WatchProgress>? progress,
    Map<String, String>? preferredSources,
  }) {
    if (feed != null) _homeFeed = feed;
    if (bookmarks != null) {
      _bookmarks
        ..clear()
        ..addAll(bookmarks);
    }
    if (progress != null) {
      _progressMap.clear();
      for (final p in progress) {
        _progressMap[p.slug] = p;
      }
    }
    if (preferredSources != null) {
      _preferredSources
        ..clear()
        ..addAll(preferredSources);
    }
    notifyListeners();
  }
}
