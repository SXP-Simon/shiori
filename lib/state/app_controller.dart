import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/core/rules/xpath_rule_engine.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/downloads/subscription_download.dart';
import 'package:shiori/data/episode_thumbnails.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/storage/anilist_account.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/content_restriction.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/state/anilist_session.dart';
import 'package:shiori/state/home_catalog.dart';
import 'package:shiori_recommend/shiori_recommend.dart';
import 'package:shiori_ui/shiori_ui.dart';

export 'package:shiori/data/bangumi_bridge.dart'
    show ViewingMode, TrackingService;
export 'package:shiori/models/content_restriction.dart'
    show NsfwMode, resolveAdultQueryFilter;

class AppController extends ChangeNotifier {
  AppController({
    NineAnimeClient? client,
    StreamResolver? resolver,
    XPathRuleEngine? ruleEngine,
    LocalShelfStore? store,
    AniListClient? anilist,
    BangumiSession? bangumi,
    TitleIndex? titleIndex,
    PublicCatalogCache? catalogCache,
    SourceLibrary? sources,
    WatchNetwork? network,
    HlsDownloadManager? downloads,
    UpdateController? updates,
  }) : client = client ?? NineAnimeClient(),
       ruleEngine = ruleEngine ?? XPathRuleEngine(),
       store = store ?? LocalShelfStore(),
       _ownsDownloads = downloads == null,
       sources = sources ?? SourceLibrary(),
       network = network ?? WatchNetwork(),
       anilist = anilist ?? AniListClient() {
    this.bangumi =
        bangumi ??
        BangumiSession(
          client: BangumiClient(transport: () => this.network.bangumi),
        );
    this.resolver =
        resolver ??
        StreamResolver.forPlayback(
          onStreamHosts: this.network.registerNineAnimeHosts,
        );
    catalog = BangumiCatalog(
      this.bangumi.client,
      index: titleIndex,
      cache: catalogCache,
    );
    this.anilist.onUnauthorized = _verifyAniListSession;
    // Progress is local to download and update controls. Rebuilding the entire
    // app for each segment also interrupts work on unrelated screens.
    this.downloads =
        downloads ??
        HlsDownloadManager(
          resolver: resolver ?? this.resolver.forDownloads(),
          store: this.store,
          subscriptions: SubscriptionDownload(this.sources, this.network),
        );
    this.updates = updates ?? UpdateController();
  }

  final NineAnimeClient client;
  late final StreamResolver resolver;
  final XPathRuleEngine ruleEngine;
  final LocalShelfStore store;
  final AniListClient anilist;
  late final BangumiSession bangumi;
  final SourceLibrary sources;
  final WatchNetwork network;
  late final BangumiCatalog catalog;
  late final homeCatalog = HomeCatalog(store, client, bangumi.client, anilist);
  ViewingMode _viewingMode = ViewingMode.english;
  TrackingService _englishTracker = TrackingService.aniList;
  bool _hasSavedViewingMode = false;
  bool _needsViewingModeSelection = false;
  Map<String, int> _bangumiLinks = {};
  late Future<void> _bindings = Future.value();
  bool _disposed = false;

  ViewingMode get viewingMode => _viewingMode;
  TrackingService get englishTracker => _englishTracker;
  bool get needsViewingModeSelection => _needsViewingModeSelection;
  bool get isMainland => _viewingMode == ViewingMode.mainland;
  bool get useBangumi =>
      isMainland || _englishTracker == TrackingService.bangumi;

  late final aniListSession = AniListSession(anilist);
  late final HlsDownloadManager downloads;
  final bool _ownsDownloads;
  late final UpdateController updates;

  BotanicalPalette _palette = BotanicalPalette.defaultPalette;
  Color? _customPrimaryColor;
  Color? _customSecondaryColor;
  ThemeMode _themeMode = ThemeMode.system;
  AppLanguage _appLanguage = AppLanguage.en;
  TitleLanguage _titleLanguage = TitleLanguage.en;
  AudioTrack _preferredAudio = AudioTrack.sub;
  EpisodeThumbnailSettings _episodeThumbnailSettings =
      const EpisodeThumbnailSettings();
  NsfwMode _nsfwMode = NsfwMode.hide;

  HomeFeed? _homeFeed;
  bool _homeLoading = false;
  String? _homeError;

  final List<AnimeCardItem> _bookmarks = <AnimeCardItem>[];
  final Map<String, WatchProgress> _progressMap = <String, WatchProgress>{};
  WatchProgress? _lastStoredProgress;
  int _libraryRevision = 0;
  int get libraryRevision => _libraryRevision;
  final Map<String, String> _preferredSources = <String, String>{};
  final List<KazumiRule> _rules = <KazumiRule>[];
  int _activeRuleIndex = 0;

  int _accountRequest = 0;
  int? _verifyingEpoch;
  int _unreadRevision = 0;
  bool _authorizationExpired = false;
  bool get aniListAuthorizationExpired => _authorizationExpired;
  String _anilistToken = '';
  String _anilistClientId = '';
  AniListUser? _anilistUser;
  bool _anilistAutoSync = true;
  bool _anilistPublicUpdates = true;
  bool _clipboardLinkDetect = true;
  int _clipboardSuppressDepth = 0;

  BotanicalPalette get palette => _palette;
  Color? get customPrimaryColor => _customPrimaryColor;
  Color? get customSecondaryColor => _customSecondaryColor;
  bool get hasCustomBrandColors =>
      _customPrimaryColor != null && _customSecondaryColor != null;

  /// Active dual-token seed pair (either user-customized or the active preset).
  (Color, Color) activeBrandSeeds(Brightness brightness) {
    if (hasCustomBrandColors) {
      return (_customPrimaryColor!, _customSecondaryColor!);
    }
    final tokens = NouveauPalette.of(_palette, brightness).tokens;
    return (tokens.primarySeed, tokens.secondarySeed);
  }

  ThemeMode get themeMode => _themeMode;
  AppLanguage get appLanguage => _appLanguage;
  TitleLanguage get titleLanguage => _titleLanguage;
  AudioTrack get preferredAudio => _preferredAudio;
  EpisodeThumbnailSettings get episodeThumbnailSettings =>
      _episodeThumbnailSettings;
  NsfwMode get nsfwMode => _nsfwMode;

  HomeFeed? get homeFeed => _homeFeed;
  bool get homeLoading => _homeLoading;
  String? get homeError => _homeError;
  bool _personalizeHome = true;
  bool get personalizeHome => _personalizeHome;
  Set<String> _hiddenRecommendations = const {};
  Set<String> get hiddenRecommendations => _hiddenRecommendations;
  RecommendationFlavor _recommendationFlavor = RecommendationFlavor.balanced;
  RecommendationFlavor get recommendationFlavor => _recommendationFlavor;
  int _tasteRevision = 0;
  int get tasteRevision => _tasteRevision;
  String? _tasteLedgerScope;
  TasteLedger _tasteLedger = TasteLedger();
  final Set<String> _sessionExposedIds = <String>{};

  String get _currentTasteScope =>
      (useBangumi || viewingMode == ViewingMode.mainland)
      ? 'bgm_${bangumi.viewer?.id ?? "guest"}'
      : 'al_${_anilistUser?.id ?? "guest"}';

  TasteLedger get tasteLedger {
    final scope = _currentTasteScope;
    if (_tasteLedgerScope != scope) {
      _tasteLedgerScope = scope;
      _sessionExposedIds.clear();
      _tasteLedger = _storeReady ? store.loadTasteLedger(scope) : TasteLedger();
    }
    return _tasteLedger;
  }

  bool _storeReady = false;

  List<AnimeCardItem> get bookmarks =>
      List<AnimeCardItem>.unmodifiable(_bookmarks);

  List<WatchProgress> get resumeList {
    final list = _progressMap.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list;
  }

  /// Watch history filtered by [ViewingMode] (or all records when [mode] is null).
  List<WatchProgress> resumeListFor({ViewingMode? mode}) {
    final items = mode == null
        ? _progressMap.values
        : _progressMap.values.where((p) => p.effectiveMode == mode);
    return items.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  }

  int totalWatchedSeconds({ViewingMode? mode}) {
    var total = 0;
    for (final item in _progressMap.values) {
      if (mode != null && item.effectiveMode != mode) continue;
      total += item.watchedSeconds;
    }
    return total;
  }

  List<KazumiRule> get rules => List<KazumiRule>.unmodifiable(_rules);
  KazumiRule? get activeRule => _rules.isEmpty
      ? null
      : _rules[_activeRuleIndex.clamp(0, _rules.length - 1)];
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
  bool get clipboardLinkDetect => _clipboardLinkDetect;
  bool get clipboardJumpSuppressed => _clipboardSuppressDepth > 0;
  bool get isAniListAuthenticated => _anilistToken.isNotEmpty;
  bool get hasAniListProfile => _anilistUser != null;

  /// Suppresses clipboard auto-jump while sensitive fullscreen/player routes
  /// are active so playback, PiP, or landscape lock is never hijacked.
  void pushClipboardSuppress() {
    _clipboardSuppressDepth++;
  }

  void popClipboardSuppress() {
    if (_clipboardSuppressDepth > 0) _clipboardSuppressDepth--;
  }

  @override
  void dispose() {
    if (anilist.onUnauthorized == _verifyAniListSession) {
      anilist.onUnauthorized = null;
    }
    _disposed = true;
    if (_ownsDownloads) downloads.dispose();
    sources.dispose();
    homeCatalog.dispose();
    catalog.dispose();
    bangumi.dispose();
    network.dispose();
    updates.dispose();
    _accountRequest++;
    aniListSession.dispose();
    super.dispose();
  }

  Future<void> bootstrap({
    bool fetchRemote = true,
    VoidCallback? onAppearanceRestored,
  }) async {
    final builtIn = _builtInRule();
    await store.init();

    final appearance = (
      _palette,
      _customPrimaryColor,
      _customSecondaryColor,
      _themeMode,
      _appLanguage,
    );
    final pIdx = store.loadPaletteIndex();
    // A persisted zero is an explicit choice of Celadon.
    _palette =
        pIdx != null && pIdx >= 0 && pIdx < BotanicalPalette.values.length
        ? BotanicalPalette.values[pIdx]
        : BotanicalPalette.defaultPalette;
    final (customPrimary, customSecondary) = store.loadCustomBrandColors();
    if (customPrimary != null && customSecondary != null) {
      _customPrimaryColor = Color(customPrimary);
      _customSecondaryColor = Color(customSecondary);
    } else {
      _customPrimaryColor = null;
      _customSecondaryColor = null;
    }
    final tIdx = store.loadThemeModeIndex();
    if (tIdx >= 0 && tIdx < ThemeMode.values.length) {
      _themeMode = ThemeMode.values[tIdx];
    }
    final (mode, tracker) = store.loadMode();
    _hasSavedViewingMode = store.hasSavedMode();
    _needsViewingModeSelection =
        !_hasSavedViewingMode && store.isFreshInstall();
    _viewingMode = mode;
    _englishTracker = tracker;
    store.restoreNetwork(network);
    _bangumiLinks = store.loadBangumiLinks();
    _appLanguage = store.loadAppLanguage();
    // Update the launch surface without notifying library observers until
    // the sources, accounts and downloads have also been restored.
    if (appearance !=
        (
          _palette,
          _customPrimaryColor,
          _customSecondaryColor,
          _themeMode,
          _appLanguage,
        )) {
      onAppearanceRestored?.call();
    }
    _titleLanguage = store.loadTitleLanguage();
    _preferredAudio = store.loadPreferredAudio();
    _episodeThumbnailSettings = store.loadEpisodeThumbnailSettings();
    _nsfwMode = store.loadNsfwMode();
    bangumi.client.allowNsfw = _nsfwMode.allowAdult;
    anilist.allowAdult = _nsfwMode.allowAdult;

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
    _clipboardLinkDetect = store.loadClipboardLinkDetect();
    _homeFeed = store.loadCachedHome();
    _personalizeHome = store.loadPersonalizeHome();
    _hiddenRecommendations = store.loadHiddenRecommendations();
    _recommendationFlavor = store.loadRecommendationFlavor();
    _storeReady = true;
    _tasteLedgerScope = null;

    _rules
      ..clear()
      ..add(await builtIn)
      ..addAll(store.loadCustomRules());
    await Future.wait([
      bangumi.bootstrap(fetchRemote: false),
      sources.restore(legacyRules: _rules),
      downloads.loadPersisted(),
    ]);
    notifyListeners();

    if (fetchRemote) {
      await refreshHome();
    }
  }

  Future<KazumiRule> _builtInRule() async {
    try {
      final raw = await rootBundle.loadString('assets/rules/9anime_ms.json');
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return KazumiRule.fromJson(decoded, builtIn: true);
      }
    } catch (_) {
      // Fall back to the bundled source defaults if the asset cannot be read.
    }
    return const KazumiRule(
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
    );
  }

  Future<void> loadSeason({DateTime? day}) => homeCatalog.load(
    date: day ?? bangumiDay(DateTime.now()).date,
    mode: viewingMode,
    useBangumi: useBangumi,
    viewer: _personalizeHome && _anilistAutoSync ? _anilistUser?.id : null,
    token: _personalizeHome && _anilistAutoSync ? _anilistToken : null,
  );

  Future<void> setPersonalizeHome(bool value) async {
    if (value == _personalizeHome) return;
    await store.savePersonalizeHome(value);
    if (_disposed) return;
    _personalizeHome = value;
    if (!useBangumi && isAniListAuthenticated && _anilistAutoSync) {
      // Drop any previous viewer data before the next public-only frame.
      homeCatalog.clear();
      unawaited(loadSeason());
    }
    notifyListeners();
  }

  Future<void> hideRecommendation(
    String id, {
    Iterable<FacetKey> facets = const [],
  }) async {
    if (_personalizeHome && id.isNotEmpty) {
      final scope = _currentTasteScope;
      final ledger = tasteLedger;
      ledger.recordDismissal(
        itemId: id,
        facets: facets,
        at: DateTime.now(),
        hard: true,
      );
      _persistTasteLedger(scope, ledger);
    }
    await _setHidden(
      Set.unmodifiable({id, ..._hiddenRecommendations}.take(200)),
    );
  }

  Future<void> restoreRecommendations() => _setHidden(const {});

  Future<void> _setHidden(Set<String> ids) async {
    await store.saveHiddenRecommendations(ids);
    if (_disposed) return;
    _hiddenRecommendations = ids;
    notifyListeners();
  }

  void _persistTasteLedger(String scope, TasteLedger ledger) {
    if (!_storeReady || _disposed) return;
    unawaited(store.saveTasteLedger(scope, ledger).catchError((Object _) {}));
  }

  /// Silent behavioral tracking: never notifies listeners so scrolling or
  /// opening a card cannot reshuffle visible home recommendations.
  void recordHomeExposures(Iterable<RecommendCandidate> items) {
    if (!_personalizeHome || _disposed) return;
    final scope = _currentTasteScope;
    final ledger = tasteLedger;
    if (ledger.recordExposures(
      items,
      at: DateTime.now(),
      sessionSeen: _sessionExposedIds,
    )) {
      _persistTasteLedger(scope, ledger);
    }
  }

  void recordHomeClick(
    RecommendCandidate item, {
    RecommendationComponent? driver,
  }) {
    if (!_personalizeHome || _disposed || item.id.isEmpty) return;
    final scope = _currentTasteScope;
    final ledger = tasteLedger;
    ledger.recordClick(item, at: DateTime.now(), driver: driver);
    _persistTasteLedger(scope, ledger);
  }

  void recordRecommendationConversion(
    String itemId, {
    Iterable<String> labels = const [],
    String? format,
    int? year,
    double strength = 1.0,
  }) {
    if (!_personalizeHome || _disposed || itemId.isEmpty) return;
    final scope = _currentTasteScope;
    final ledger = tasteLedger;
    final fallback = labels.isEmpty && format == null && year == null
        ? const <FacetKey>{}
        : AnimeTaxonomy.extract(labels: labels, format: format, year: year);
    ledger.recordConversion(
      itemId: itemId,
      fallbackFacets: fallback,
      strength: strength,
      at: DateTime.now(),
    );
    _persistTasteLedger(scope, ledger);
  }

  Future<void> setRecommendationFlavor(RecommendationFlavor flavor) async {
    if (flavor == _recommendationFlavor) return;
    if (_storeReady) await store.saveRecommendationFlavor(flavor);
    if (_disposed) return;
    _recommendationFlavor = flavor;
    _tasteRevision++;
    notifyListeners();
  }

  Future<void> setRecommendationFacetOverride(
    FacetKey facet,
    FacetOverride override,
  ) async {
    final scope = _currentTasteScope;
    final ledger = tasteLedger;
    ledger.setOverride(facet, override, at: DateTime.now());
    if (_storeReady) {
      await store.saveTasteLedger(scope, ledger);
    }
    if (_disposed || _currentTasteScope != scope) return;
    _tasteRevision++;
    notifyListeners();
  }

  bool get tasteGuideDismissed =>
      _storeReady && store.loadTasteGuideDismissed(_currentTasteScope);

  Future<void> setTasteGuideDismissed(bool value) async {
    final scope = _currentTasteScope;
    if (_storeReady) {
      await store.saveTasteGuideDismissed(scope, value);
    }
    if (_disposed || _currentTasteScope != scope) return;
    _tasteRevision++;
    notifyListeners();
  }

  Future<bool> toggleStarterTasteFacet(FacetKey facet) async {
    final scope = _currentTasteScope;
    final ledger = tasteLedger;
    final seeded = ledger.toggleStarterFacet(facet, at: DateTime.now());
    if (_storeReady) {
      await store.saveTasteLedger(scope, ledger);
    }
    if (_disposed || _currentTasteScope != scope) return seeded;
    _tasteRevision++;
    notifyListeners();
    return seeded;
  }

  Future<bool> toggleTastePreset(TastePreset preset) async {
    final scope = _currentTasteScope;
    final ledger = tasteLedger;
    final active = ledger.togglePreset(preset, at: DateTime.now());
    if (_storeReady) {
      await store.saveTasteLedger(scope, ledger);
    }
    if (_disposed || _currentTasteScope != scope) return active;
    _tasteRevision++;
    notifyListeners();
    return active;
  }

  Future<void> relieveTasteFatigue({
    bool unsnooze = false,
    RecommendationFlavor? switchFlavor,
  }) async {
    final scope = _currentTasteScope;
    final ledger = tasteLedger;
    ledger.relieveFatigue(unsnooze: unsnooze, at: DateTime.now());
    _sessionExposedIds.clear();
    if (_storeReady) {
      await store.saveTasteLedger(scope, ledger);
      if (switchFlavor != null && switchFlavor != _recommendationFlavor) {
        await store.saveRecommendationFlavor(switchFlavor);
      }
    }
    if (_disposed || _currentTasteScope != scope) return;
    if (switchFlavor != null) {
      _recommendationFlavor = switchFlavor;
    }
    _tasteRevision++;
    notifyListeners();
  }

  Future<void> resetTastePortrait() async {
    final scope = _currentTasteScope;
    _tasteLedgerScope = scope;
    _sessionExposedIds.clear();
    _tasteLedger = TasteLedger();
    if (_storeReady) {
      await store.clearTasteLedger(scope);
    }
    if (_disposed || _currentTasteScope != scope) return;
    _tasteRevision++;
    notifyListeners();
  }

  void _changedViewer() {
    aniListSession.reset();
    if (useBangumi) return;
    homeCatalog.clear();
    if (homeFeed != null) unawaited(loadSeason());
  }

  Future<void> refreshHome({bool includeSeason = true}) async {
    if (useBangumi &&
        bangumi.authenticated &&
        bangumi.autoSync &&
        !bangumi.syncing) {
      unawaited(
        bangumi.syncIfNeeded().catchError((Object _) {
          /* Account page shows sync errors. */
        }),
      );
    }
    if (isMainland) {
      if (!_appLanguage.isChinese) unawaited(catalog.prepareTitles());
      final main = catalog.refresh();
      if (includeSeason) unawaited(loadSeason());
      return main;
    }
    if (_homeLoading) {
      if (includeSeason) unawaited(loadSeason());
      return;
    }
    _homeLoading = true;
    _homeError = null;
    notifyListeners();
    try {
      final main = client.fetchHome();
      if (includeSeason) unawaited(loadSeason());
      final feed = await main;
      if (_disposed) return;
      // A challenge page or an incomplete response can parse as an empty feed.
      // Preserve the last usable home both in memory and on disk.
      if (feed.isEmpty) {
        _homeError = 'Empty home feed';
        return;
      }
      _homeFeed = feed;
      notifyListeners();
      await store.saveCachedHome(feed);
    } catch (e) {
      _homeError = e.toString();
    } finally {
      _homeLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setPalette(BotanicalPalette value) async {
    final clearedCustom = hasCustomBrandColors;
    if (_palette == value && !clearedCustom) return;
    _palette = value;
    _customPrimaryColor = null;
    _customSecondaryColor = null;
    notifyListeners();
    await store.savePaletteIndex(value.index);
    if (clearedCustom) {
      await store.saveCustomBrandColors(null, null);
    }
  }

  Future<void> setCustomBrandColors(Color primary, Color secondary) async {
    if (_customPrimaryColor?.toARGB32() == primary.toARGB32() &&
        _customSecondaryColor?.toARGB32() == secondary.toARGB32()) {
      return;
    }
    _customPrimaryColor = primary;
    _customSecondaryColor = secondary;
    notifyListeners();
    await store.saveCustomBrandColors(primary.toARGB32(), secondary.toARGB32());
  }

  Future<void> clearCustomBrandColors() async {
    if (!hasCustomBrandColors) return;
    _customPrimaryColor = null;
    _customSecondaryColor = null;
    notifyListeners();
    await store.saveCustomBrandColors(null, null);
  }

  Future<void> setThemeMode(ThemeMode value) async {
    if (_themeMode == value) return;
    _themeMode = value;
    notifyListeners();
    await store.saveThemeModeIndex(value.index);
  }

  Future<void> setAppLanguage(AppLanguage value) async {
    if (_appLanguage == value) return;
    _appLanguage = value;
    if (isMainland && !value.isChinese) unawaited(catalog.prepareTitles());
    notifyListeners();
    await store.saveAppLanguage(value);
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

  Future<void> setEpisodeThumbnailSettings(
    EpisodeThumbnailSettings value,
  ) async {
    if (_episodeThumbnailSettings == value) return;
    _episodeThumbnailSettings = value;
    EpisodeThumbnailService.shared.clearCache();
    notifyListeners();
    await store.saveEpisodeThumbnailSettings(value);
  }

  Future<void> setNsfwMode(NsfwMode value) async {
    if (_nsfwMode == value) return;
    _nsfwMode = value;
    bangumi.client.allowNsfw = value.allowAdult;
    anilist.allowAdult = value.allowAdult;
    notifyListeners();
    await store.saveNsfwMode(value);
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

  Future<void> clearPreferredSource(String slug) async {
    if (_preferredSources.remove(slug.trim()) == null) return;
    notifyListeners();
    await store.savePreferredSources(_preferredSources);
  }

  Future<void> setViewingMode(
    ViewingMode mode, {
    TrackingService? tracker,
  }) async {
    final next = tracker ?? _englishTracker;
    if (_hasSavedViewingMode &&
        mode == _viewingMode &&
        next == _englishTracker) {
      return;
    }
    await store.saveMode(mode, next);
    if (_disposed) return;
    final changed = mode != _viewingMode;
    _hasSavedViewingMode = true;
    _needsViewingModeSelection = false;
    _viewingMode = mode;
    _englishTracker = next;
    homeCatalog.clear();
    notifyListeners();
    if (changed) {
      unawaited(refreshHome());
    } else {
      unawaited(loadSeason());
    }
    if (!changed &&
        useBangumi &&
        bangumi.autoSync &&
        bangumi.authenticated &&
        !bangumi.syncing) {
      unawaited(bangumi.syncIfNeeded().catchError((Object _) {}));
    }
  }

  Future<void> setNetwork(
    String address,
    Set<NetworkService> services, {
    BangumiConnection? bangumiConnection,
    BangumiEndpoints? bangumiEndpoints,
  }) async {
    final parsed = WatchNetwork.parse(address);
    if (parsed == null) {
      throw LocalizedArgumentError(
        '请检查代理地址和端口',
        'Check the proxy host and port.',
      );
    }
    final endpoints = bangumiEndpoints == null
        ? network.bangumiEndpoints
        : BangumiEndpoints.tryParse(
            api: bangumiEndpoints.api,
            next: bangumiEndpoints.next,
            image: bangumiEndpoints.image,
          );
    if (endpoints == null) {
      throw LocalizedArgumentError(
        '请检查自定义 Bangumi 端点地址',
        'Check your custom Bangumi endpoint URLs.',
      );
    }
    final mode = bangumiConnection ?? network.bangumiConnection;
    final selected = Set<NetworkService>.unmodifiable(services);
    await store.saveNetwork(
      parsed,
      selected,
      bangumiConnection: mode,
      bangumiEndpoints: endpoints,
    );
    if (_disposed) return;
    final changed = network.configure(
      parsed,
      selected,
      bangumiConnection: mode,
      bangumiEndpoints: endpoints,
    );
    notifyListeners();
    if (changed && isMainland) {
      Future<void> reloadCatalog() async {
        // refresh() joins a pending request. Retry once it has released the
        // previous route, without blocking Save or restarting the player.
        if (catalog.loading) await catalog.refresh();
        if (!_disposed && isMainland) await catalog.refresh();
      }

      unawaited(reloadCatalog());
    }
  }

  int? bangumiSubjectFor(String slug) =>
      bangumiIdFromSlug(slug) ?? _bangumiLinks[slug];

  List<String> linkedEnglishShows(int id) => [
    for (final entry in _bangumiLinks.entries)
      if (entry.value == id &&
          RegExp(r'^[A-Za-z0-9_-]{1,255}$').hasMatch(entry.key))
        'https://9anime.ms/info/${entry.key}',
  ];

  Future<void> linkBangumi(String slug, int? id) {
    final task = _bindings.then((_) async {
      if (_disposed ||
          slug.isEmpty ||
          bangumiIdFromSlug(slug) != null ||
          (id != null && id <= 0)) {
        return;
      }
      final next = Map.of(_bangumiLinks);
      if (id == null) {
        next.remove(slug);
      } else {
        next[slug] = id;
      }
      await store.saveBangumiLinks(next);
      if (_disposed) return;
      _bangumiLinks = next;
      notifyListeners();
    });
    _bindings = task.catchError((Object _) {});
    return task;
  }

  Future<AnimeDetail> resolvePlaybackDetail(String infoUrl) async {
    final id = bangumiIdFromUrl(infoUrl);
    if (id == null) {
      if (Uri.tryParse(infoUrl)?.isScheme('shiori') == true) {
        throw LocalizedStateError('无效的剧集链接', 'Invalid episode link.');
      }
      return client.fetchDetail(infoUrl);
    }
    final slug = bangumiSlug(id);
    final watch = bangumiWatch(infoUrl);
    final progress = progressFor(slug);
    final savedNumbers = <int>{
      ...downloads.cachedEpisodesFor(slug, AudioTrack.sub),
      if (watch != null) watch.number,
      if (progress != null &&
          bangumiWatch(progress.episodeWatchUrl)?.subject == id)
        progress.episodeNumber,
    };
    // Resuming with a saved title and an episode number does not depend
    // on the metadata server. Missing episode IDs remain local-only.
    final cached = await catalog.cached(id);
    var subject = cached?.subject ?? bangumi.entry(id)?.subject;
    if (subject == null && progress != null && savedNumbers.isNotEmpty) {
      subject = BangumiSubject(
        id: id,
        name: progress.jpTitle,
        nameCn: progress.enTitle,
        coverUrl: progress.posterUrl,
      );
    }
    if (subject == null && savedNumbers.isNotEmpty) {
      subject = (await catalog.index.find(bangumi: id))?.subject;
    }
    if (subject != null && subject.type == 2 && savedNumbers.isNotEmpty) {
      await catalog.index.prepare();
      return subject.playback(
        cached?.episodes ?? const [],
        sourceNumbers: savedNumbers,
        extraAliases: catalog.index.aliasesFor(id),
      );
    }
    final saved = cached != null && cached.episodes.isNotEmpty
        ? cached
        : await catalog.playbackInfo(id);
    subject =
        saved?.subject ??
        subject ??
        (await catalog.index.find(bangumi: id))?.subject;
    if (subject == null || subject.type != 2) {
      throw LocalizedStateError('番剧资料暂不可用', 'Title details are unavailable.');
    }
    await catalog.index.prepare();
    return subject.playback(
      saved?.episodes ?? const [],
      sourceNumbers: savedNumbers,
      extraAliases: catalog.index.aliasesFor(id),
    );
  }

  /// Metadata matching is read-only. External sources must be linked by the
  /// viewer before a playback checkpoint can update a Bangumi collection.
  Future<bool> markBangumiPlayed(
    String slug,
    int episodeNumber,
    String watchUrl,
  ) async {
    final id = bangumiSubjectFor(slug);
    if (id == null ||
        episodeNumber < 1 ||
        (!useBangumi && bangumiIdFromSlug(slug) == null)) {
      return false;
    }
    if (bangumiIdFromSlug(slug) != null &&
        bangumiWatch(watchUrl)?.subject != id) {
      return false;
    }
    final epoch = bangumi.epoch;
    final episode = await catalog.exactEpisode(id, episodeNumber, watchUrl);
    final subject =
        catalog.memory(id)?.subject ??
        bangumi.entry(id)?.subject ??
        (await catalog.cached(id))?.subject;
    if (_disposed ||
        id != bangumiSubjectFor(slug) ||
        epoch != bangumi.epoch ||
        episode == null ||
        subject == null ||
        subject.type != 2 ||
        (!useBangumi && bangumiIdFromSlug(slug) == null)) {
      return false;
    }
    await bangumi.markWatched(subject, episode);
    final watched =
        epoch == bangumi.epoch &&
        bangumi.episodeState(episode.id) == BangumiEpisodeState.watched;
    if (watched) {
      recordRecommendationConversion(
        slug,
        labels: [...subject.metaTags, ...subject.tags],
        format: subject.platform,
        year: subject.year > 0 ? subject.year : null,
        strength: 1.5,
      );
    }
    return watched;
  }

  Future<void> setAniListClientId(String clientId) async {
    final clean = clientId.trim();
    if (_anilistClientId == clean) return;
    _anilistClientId = clean;
    notifyListeners();
    await store.saveAniListClientId(clean);
  }

  /// A restricted resource may return 401 even for a valid viewer. Confirm
  /// with Viewer before switching public pages to anonymous requests. Never
  /// replay the rejected write or invalidate a newer login.
  Future<void> _verifyAniListSession(String rejected) async {
    final epoch = aniListSession.epoch;
    if (rejected != _anilistToken || _verifyingEpoch == epoch) return;
    _verifyingEpoch = epoch;
    try {
      await anilist.fetchViewer(rejected);
    } on AniListAuthorizationError {
      if (epoch != aniListSession.epoch || rejected != _anilistToken) return;
      _anilistToken = '';
      _authorizationExpired = true;
      _changedViewer();
      notifyListeners();
      // Retain the public profile. A later login replaces the old credential.
      try {
        await store.saveAniListAccount(AniListAccount.reader(_anilistUser));
      } catch (_) {
        // A full disk must not reactivate rejected credentials.
      }
    } catch (_) {
      // Offline, server or rate-limit errors are not evidence of expiry.
    } finally {
      if (_verifyingEpoch == epoch) _verifyingEpoch = null;
    }
  }

  Future<AniListUser> connectAniListWithToken(
    String token, {
    bool Function()? isActive,
  }) async {
    final clean = AniListClient.tokenFromInput(token);
    final request = ++_accountRequest;
    final user = await anilist.fetchViewer(clean);
    if (_accountRequest != request || isActive?.call() == false) {
      throw LocalizedStateError('登录已取消', 'Sign-in canceled.');
    }
    final account = await AniListAccount.authorized(user, clean);
    if (_accountRequest != request || isActive?.call() == false) {
      throw LocalizedStateError('登录已取消', 'Sign-in canceled.');
    }
    _authorizationExpired = false;
    _anilistToken = account.token;
    _anilistUser = user;
    _changedViewer();
    notifyListeners();
    await store.saveAniListAccount(account);
    return user;
  }

  Future<AniListUser> bindPublicAniListUser(
    String username, {
    bool Function()? isActive,
  }) async {
    final clean = username.trim();
    if (clean.isEmpty) {
      throw LocalizedArgumentError('用户名不能为空', 'Enter a username.');
    }
    final request = ++_accountRequest;
    final user = await anilist.fetchPublicUser(clean);
    if (_accountRequest != request || isActive?.call() == false) {
      throw LocalizedStateError('连接已取消', 'Connection canceled.');
    }
    _authorizationExpired = false;
    _anilistToken = '';
    _anilistUser = user;
    _changedViewer();
    notifyListeners();
    await store.saveAniListAccount(AniListAccount.reader(user));
    return user;
  }

  Future<AniListUser?> refreshAniListProfile() async {
    final epoch = aniListSession.epoch;
    if (_anilistToken.isNotEmpty) {
      final revision = _unreadRevision;
      var user = await anilist.fetchViewer(_anilistToken);
      if (epoch != aniListSession.epoch) return null;
      if (user.id != _anilistUser?.id) {
        throw LocalizedStateError(
          '账号已变更，请重新连接 AniList',
          'Your account changed. Reconnect to AniList.',
        );
      }
      // An older Viewer response may arrive after a successful mark-as-read.
      // Keep its other profile fields without restoring a stale badge.
      if (revision != _unreadRevision) {
        user = _withUnread(user, _anilistUser!.unreadNotifications);
      }
      _anilistUser = user;
      notifyListeners();
      await store.saveAniListUser(user);
      return user;
    }
    if (_anilistUser != null && _anilistUser!.name.isNotEmpty) {
      final user = await anilist.fetchPublicUser(_anilistUser!.name);
      if (epoch != aniListSession.epoch) return null;
      if (user.id != _anilistUser?.id) {
        throw LocalizedStateError(
          '账号已变更，请重新连接 AniList',
          'Your account changed. Reconnect to AniList.',
        );
      }
      _anilistUser = user;
      notifyListeners();
      await store.saveAniListUser(user);
      return user;
    }
    return null;
  }

  Future<void> disconnectAniList() async {
    _accountRequest++;
    _authorizationExpired = false;
    _anilistToken = '';
    _anilistUser = null;
    _changedViewer();
    notifyListeners();
    await store.saveAniListAccount(const AniListAccount.reader(null));
  }

  AniListUser _withUnread(AniListUser user, int count) =>
      AniListUser.fromJson({...user.toJson(), 'unreadNotifications': count});

  Future<void> markAniListNotificationsRead() async {
    final epoch = aniListSession.epoch;
    await anilist.markNotificationsRead(_anilistToken);
    final user = _anilistUser;
    if (epoch != aniListSession.epoch || user == null) return;
    _unreadRevision++;
    _anilistUser = _withUnread(user, 0);
    notifyListeners();
    await store.saveAniListUser(_anilistUser!);
  }

  Future<void> setAniListAutoSync(bool value) async {
    if (_anilistAutoSync == value) return;
    _anilistAutoSync = value;
    if (!useBangumi) {
      homeCatalog.clear();
      if (homeFeed != null) unawaited(loadSeason());
    }
    notifyListeners();
    await store.saveAniListAutoSync(value);
  }

  Future<void> setAniListPublicUpdates(bool value) async {
    if (_anilistPublicUpdates == value) return;
    _anilistPublicUpdates = value;
    notifyListeners();
    await store.saveAniListPublicUpdates(value);
  }

  Future<void> setClipboardLinkDetect(bool value) async {
    if (_clipboardLinkDetect == value) return;
    _clipboardLinkDetect = value;
    notifyListeners();
    await store.saveClipboardLinkDetect(value);
  }

  Future<AniListMediaListEntry?> syncAniListProgress({
    required int mediaId,
    required int episodeNumber,
    int? totalEpisodes,
    AniListMediaStatus? status,
    double? score,
    String? notes,
    bool? isPrivate,
    int? repeat,
    bool automatic = false,
    AniListListItem? incrementFrom,
  }) async {
    if (!isAniListAuthenticated || mediaId <= 0) return null;
    return aniListSession.editEntry(mediaId, () async {
      final epoch = aniListSession.epoch;
      final token = _anilistToken;
      AniListMediaListEntry? original;
      AniListListItem? verifiedRow;
      if (incrementFrom != null) {
        // A tap can wait behind a playback update or an edit. Never apply
        // +1 to a title a second time or rewind the new progress.
        final latest = aniListSession.listItem(incrementFrom);
        if (latest == null ||
            latest.mediaId != mediaId ||
            latest.entryId != incrementFrom.entryId ||
            latest.progress != incrementFrom.progress ||
            latest.status != incrementFrom.status) {
          return null;
        }
        final media = await anilist.fetchProgressTarget(
          token: token,
          mediaId: mediaId,
        );
        if (epoch != aniListSession.epoch) return null;
        final remote = media.mediaListEntry;
        if (remote == null ||
            media.kind != latest.kind ||
            remote.id != latest.entryId ||
            remote.status != latest.status ||
            remote.progress != latest.progress ||
            episodeNumber != remote.progress + 1) {
          throw LocalizedStateError(
            '记录已变更，请刷新列表',
            'This entry changed. Refresh the list.',
          );
        }
        original = remote;
        totalEpisodes = media.total;
        if (!media.isManga &&
            (totalEpisodes ?? 0) == (latest.totalEpisodes ?? 0)) {
          verifiedRow = latest;
        }
        if ((totalEpisodes ?? 0) > 0 && episodeNumber > totalEpisodes!) {
          throw LocalizedStateError(
            '集数已变更，请刷新列表',
            'The total changed. Refresh the list.',
          );
        }
        if (remote.status == AniListMediaStatus.repeating) {
          status = episodeNumber == totalEpisodes
              ? AniListMediaStatus.completed
              : AniListMediaStatus.repeating;
        }
        isPrivate =
            remote.isPrivate || latest.isPrivate || !_anilistPublicUpdates;
      } else if (automatic) {
        if (!_anilistAutoSync || episodeNumber <= 0) return null;
        final media = await anilist.fetchProgressTarget(
          mediaId: mediaId,
          token: token,
        );
        if (media.isManga ||
            aniListSession.epoch != epoch ||
            !_anilistAutoSync) {
          return null;
        }
        // The source may list only aired episodes. Never infer completion from
        // that count, rewind an entry or expose an existing private record.
        final remote = media.mediaListEntry;
        final entry = aniListSession.entry(media);
        // Never recreate an entry known to have been removed in another
        // session. Update by the observed entry ID whenever one exists.
        if (remote != null && aniListSession.wasRemoved(remote.id) ||
            remote == null &&
                (entry != null || aniListSession.removedTitle(mediaId))) {
          return null;
        }
        original = remote;
        for (final known in [?entry, ?remote]) {
          if (aniListSession.wasRemoved(known.id)) continue;
          if (known.progress >= episodeNumber ||
              known.status == AniListMediaStatus.completed) {
            return known;
          }
        }
        totalEpisodes = media.episodes;
        if ((totalEpisodes ?? 0) > 0 && episodeNumber > totalEpisodes!) {
          return entry;
        }
        isPrivate =
            entry?.isPrivate == true ||
            remote?.isPrivate == true ||
            !_anilistPublicUpdates;
        if (entry?.status == AniListMediaStatus.repeating &&
            ((totalEpisodes ?? 0) <= 0 || episodeNumber < totalEpisodes!)) {
          status = AniListMediaStatus.repeating;
        }
      }
      final total = totalEpisodes ?? 0;
      final progress = episodeNumber.clamp(0, total > 0 ? total : 0x7fffffff);
      final resolvedStatus =
          status ??
          (total > 0 && progress >= total
              ? AniListMediaStatus.completed
              : AniListMediaStatus.current);
      final saved = await anilist.saveMediaListEntry(
        token: token,
        mediaId: mediaId,
        original: original,
        status: resolvedStatus,
        progress: progress,
        score: score,
        // An automatic update must never publish a private entry, even
        // when privacy changed between the read and the mutation.
        isPrivate: automatic || incrementFrom != null
            ? (isPrivate == true ? true : null)
            : isPrivate ?? !_anilistPublicUpdates,
        notes: notes,
        repeat: repeat,
      );
      if (epoch != aniListSession.epoch) return null;
      // A confirmed +1 updates the existing anime row via listItem. Re-read
      // the collection for other writes, changed totals or stale receipts.
      aniListSession.recordEntry(
        mediaId,
        saved,
        epoch,
        reloadList:
            verifiedRow == null ||
            saved.id != verifiedRow.entryId ||
            saved.updatedAt <= 0 ||
            saved.updatedAt < verifiedRow.updatedAt ||
            saved.updatedAt < (original?.updatedAt ?? 0),
      );
      return saved;
    });
  }

  /// Editor saves share the per-title queue with playback tracking. An edit
  /// of the notes or dates must not rewind a concurrent progress update.
  Future<AniListMediaListEntry?> saveAniListDraft({
    required AniListMediaInfo media,
    required AniListMediaListEntry? original,
    required AniListMediaListEntry draft,
    required String? scoreFormat,
  }) => aniListSession.editEntry(media.id, () async {
    final epoch = aniListSession.epoch;
    if (!isAniListAuthenticated) return null;
    final latest = aniListSession.entry(media);
    if (media.id != draft.mediaId ||
        media.id <= 0 ||
        draft.id != (original?.id ?? 0) ||
        original?.id != latest?.id ||
        latest != null &&
            draft.progress != original?.progress &&
            latest.progress != original?.progress &&
            draft.progress < latest.progress) {
      throw LocalizedStateError(
        '记录已变更，请重新打开',
        'This entry changed. Reopen the editor.',
      );
    }
    AniListDate? changedDate(AniListDate? old, AniListDate value) {
      old ??= const AniListDate();
      return (old.year, old.month, old.day) ==
              (value.year, value.month, value.day)
          ? null
          : value;
    }

    final groupsChanged = !setEquals(
      original?.customLists ?? const <String>{},
      draft.customLists,
    );
    final ratingsChanged = !mapEquals(
      original?.advancedScores ?? const <String, double>{},
      draft.advancedScores,
    );
    final hiddenChanged =
        draft.hiddenFromStatusLists !=
        (original?.hiddenFromStatusLists ?? false);
    final nativeChanged = draft.viewerScore != original?.viewerScore;
    // Use the scale shown when the editor opened. Refreshing the viewer
    // during an edit must not turn 9/10 into 9/100, even in the write queue.
    if ((nativeChanged || ratingsChanged) &&
        (scoreFormat == null || scoreFormat != anilistUser?.scoreFormat)) {
      throw LocalizedStateError(
        '评分制已变更，请刷新账号后重新打开',
        'Scoring changed. Refresh your account and reopen the editor.',
      );
    }
    final confirmed = await anilist.fetchEntryOptions(
      token: _anilistToken,
      userId: anilistUser?.id ?? 0,
      kind: media.kind,
      verify: original,
      draft: draft,
      scoreFormat: ratingsChanged || nativeChanged ? scoreFormat : null,
      loadSettings: groupsChanged || hiddenChanged || ratingsChanged,
      checkAdvanced: ratingsChanged,
    );
    if (epoch != aniListSession.epoch) return null;
    if ((groupsChanged || hiddenChanged) &&
            !draft.customLists.every(confirmed.lists.contains) ||
        ratingsChanged &&
            !listEquals(
              confirmed.dimensions,
              draft.advancedScores.keys.toList(),
            )) {
      throw LocalizedStateError(
        '分组或评分项已变更，请刷新作品后重试',
        'Lists or scoring categories changed. Refresh this title and try again.',
      );
    }
    final saved = await anilist.saveMediaListEntry(
      token: _anilistToken,
      mediaId: media.id,
      original: original,
      status: draft.status == original?.status ? null : draft.status,
      progress: draft.progress == original?.progress ? null : draft.progress,
      progressVolumes:
          !media.isManga ||
              draft.progressVolumes == (original?.progressVolumes ?? 0)
          ? null
          : draft.progressVolumes,
      score: draft.score == (original?.score ?? 0) ? null : draft.score,
      viewerScore: draft.viewerScore == original?.viewerScore
          ? null
          : draft.viewerScore,
      // Keep every edit to a private entry private even if its visibility
      // changes between the check and the write. Only an explicit switch
      // from private to public may send false.
      isPrivate: draft.isPrivate || original?.isPrivate == true
          ? draft.isPrivate
          : null,
      notes: draft.notes == (original?.notes ?? '') ? null : draft.notes,
      repeat: draft.repeat == (original?.repeat ?? 0) ? null : draft.repeat,
      priority: draft.priority == (original?.priority ?? 0)
          ? null
          : draft.priority,
      startedAt: changedDate(original?.startedAt, draft.startedAt),
      completedAt: changedDate(original?.completedAt, draft.completedAt),
      hiddenFromStatusLists: hiddenChanged ? draft.hiddenFromStatusLists : null,
      customLists: groupsChanged ? draft.customLists.toList() : null,
      advancedScores: ratingsChanged ? draft.advancedScores : null,
    );
    if (epoch != aniListSession.epoch) return null;
    if (identical(saved, original)) return aniListSession.entry(media);
    aniListSession.recordEntry(media.id, saved, epoch);
    return saved;
  });

  Future<void> deleteAniListEntry(AniListMediaListEntry entry) async {
    if (!isAniListAuthenticated || entry.id <= 0) {
      throw LocalizedStateError(
        '请重新连接 AniList 账号',
        'Please reconnect to AniList.',
      );
    }
    await aniListSession.editEntry(entry.mediaId, () async {
      if (aniListSession.wasRemoved(entry.id)) return;
      final epoch = aniListSession.epoch;
      await anilist.deleteMediaListEntry(
        token: _anilistToken,
        entryId: entry.id,
      );
      aniListSession.recordDeletion(entry, epoch);
    });
  }

  Future<AniListActivityItem?> postAniListActivity(String text) async {
    if (!isAniListAuthenticated || text.trim().isEmpty) return null;
    final epoch = aniListSession.epoch;
    final post = await anilist.postTextActivity(
      token: _anilistToken,
      text: text.trim(),
    );
    aniListSession.posted(epoch);
    return post;
  }

  Future<void> toggleBookmark(AnimeCardItem item) async {
    final idx = _bookmarks.indexWhere((e) => e.slug == item.slug);
    final removed = idx >= 0 ? _bookmarks[idx] : null;
    if (idx >= 0) {
      _bookmarks.removeAt(idx);
    } else {
      _bookmarks.insert(0, item);
    }
    _libraryRevision++;
    notifyListeners();
    try {
      await store.saveBookmarks(_bookmarks);
      if (removed == null) {
        recordRecommendationConversion(
          item.slug,
          labels: item.genres,
          strength: 1.25,
        );
      }
    } catch (_) {
      if (removed != null && !isBookmarked(item.slug)) {
        _bookmarks.insert(idx.clamp(0, _bookmarks.length), removed);
      } else if (removed == null) {
        _bookmarks.remove(item);
      }
      _libraryRevision++;
      if (!_disposed) notifyListeners();
      rethrow;
    }
  }

  Future<void> saveProgress(
    WatchProgress progress, {
    bool periodic = false,
  }) async {
    final existing = _progressMap[progress.slug];
    final nextMode = progress.viewingMode ?? existing?.viewingMode;
    final nextSource = progress.sourceName.trim().isNotEmpty
        ? progress.sourceName.trim()
        : (existing?.sourceName ?? '');
    final prevWatched = existing?.watchedSeconds ?? 0;
    final nextWatched = progress.watchedSeconds > prevWatched
        ? progress.watchedSeconds
        : prevWatched;
    // A paused player still ticks. Skip only an unchanged checkpoint whose
    // write succeeded. Navigation, seeks and metadata changes still save.
    if (periodic &&
        existing != null &&
        identical(existing, _lastStoredProgress) &&
        existing.episodeNumber == progress.episodeNumber &&
        existing.episodeWatchUrl == progress.episodeWatchUrl &&
        existing.positionSeconds == progress.positionSeconds &&
        existing.durationSeconds == progress.durationSeconds &&
        existing.audio == progress.audio &&
        existing.infoUrl == progress.infoUrl &&
        existing.enTitle == progress.enTitle &&
        existing.jpTitle == progress.jpTitle &&
        existing.posterUrl == progress.posterUrl &&
        existing.backdropUrl == progress.backdropUrl &&
        existing.viewingMode == nextMode &&
        existing.sourceName == nextSource &&
        existing.watchedSeconds == nextWatched &&
        (progress.genres.isEmpty ||
            listEquals(existing.genres, progress.genres)) &&
        existing.watchedEpisodes.containsAll(progress.watchedEpisodes)) {
      return;
    }
    final mergedWatched = <int>{
      ...?existing?.watchedEpisodes,
      ...progress.watchedEpisodes,
      progress.episodeNumber,
    };
    final wasEngaged =
        existing != null &&
        (existing.watchedSeconds >= 90 ||
            existing.positionSeconds >= 180 ||
            existing.watchedEpisodes.length > 1);
    final next = progress.copyWith(
      watchedEpisodes: mergedWatched,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      viewingMode: nextMode,
      sourceName: nextSource,
      watchedSeconds: nextWatched,
      genres: progress.genres.isEmpty ? existing?.genres : progress.genres,
    );
    final nowEngaged =
        next.watchedSeconds >= 90 ||
        next.positionSeconds >= 180 ||
        next.watchedEpisodes.length > 1;
    _progressMap[progress.slug] = next;
    // Periodic player checkpoints should not rank the home feed every time.
    if (!periodic || existing == null) _libraryRevision++;
    notifyListeners();
    await store.saveProgressMap(_progressMap);
    _lastStoredProgress = next;
    if (!wasEngaged && nowEngaged) {
      recordRecommendationConversion(
        next.slug,
        labels: next.genres,
        strength: 1.5,
      );
    }
  }

  Future<void> removeProgress(String slug) async {
    final removed = _progressMap.remove(slug);
    if (removed == null) return;
    if (_lastStoredProgress?.slug == slug) _lastStoredProgress = null;
    _libraryRevision++;
    notifyListeners();
    try {
      await store.saveProgressMap(_progressMap);
    } catch (_) {
      _progressMap.putIfAbsent(slug, () => removed);
      _libraryRevision++;
      if (!_disposed) notifyListeners();
      rethrow;
    }
  }

  /// Undo preserves the original timestamp and episode state. A more recent
  /// playback checkpoint always takes precedence over a stale Undo button.
  Future<bool> restoreProgress(WatchProgress removed) async {
    if (_disposed || _progressMap.containsKey(removed.slug)) return false;
    _progressMap[removed.slug] = removed;
    _libraryRevision++;
    notifyListeners();
    try {
      await store.saveProgressMap(_progressMap);
      return true;
    } catch (_) {
      if (identical(_progressMap[removed.slug], removed)) {
        _progressMap.remove(removed.slug);
        _libraryRevision++;
        if (!_disposed) notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> clearProgress({ViewingMode? mode}) async {
    final before = Map.of(_progressMap);
    if (mode == null) {
      _progressMap.clear();
    } else {
      _progressMap.removeWhere((_, p) => p.effectiveMode == mode);
    }
    if (_progressMap.length == before.length) return;
    _libraryRevision++;
    if (mode == null || _lastStoredProgress?.effectiveMode == mode) {
      _lastStoredProgress = null;
    }
    notifyListeners();
    try {
      await store.saveProgressMap(_progressMap);
    } catch (_) {
      for (final item in before.values) {
        if (mode == null || item.effectiveMode == mode) {
          _progressMap.putIfAbsent(item.slug, () => item);
        }
      }
      _libraryRevision++;
      if (!_disposed) notifyListeners();
      rethrow;
    }
  }

  void selectRule(int index) {
    if (index < 0 || index >= _rules.length) return;
    _activeRuleIndex = index;
    notifyListeners();
  }

  Future<void> addCustomRule(KazumiRule rule) async {
    final existing = _rules.indexWhere(
      (r) => !r.builtIn && r.name == rule.name,
    );
    if (existing >= 0) {
      _rules[existing] = rule;
    } else {
      _rules.add(rule);
    }
    sources.updateLegacyRules(_rules);
    notifyListeners();
    await store.saveCustomRules(_rules);
  }

  Future<void> removeCustomRule(String name) async {
    _rules.removeWhere((r) => !r.builtIn && r.name == name);
    if (_activeRuleIndex >= _rules.length) {
      _activeRuleIndex = 0;
    }
    sources.updateLegacyRules(_rules);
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
    if (bookmarks != null || progress != null) _libraryRevision++;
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
