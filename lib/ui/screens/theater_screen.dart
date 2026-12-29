import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import 'package:media_kit/media_kit.dart' as native show AudioTrack;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/ani_skip.dart';
import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/sources/source_http.dart' show sourceFailure;
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/media_tracks.dart';
import 'package:shiori/services/player/playback_environment.dart';
import 'package:shiori/services/player/playback_gateway.dart';
import 'package:shiori/services/player/playback_proxy.dart';
import 'package:shiori/services/player/playback_session.dart';
import 'package:shiori/services/player/section_session.dart';
import 'package:shiori/services/player/section_skip.dart';
import 'package:shiori/services/player/series_sources.dart';
import 'package:shiori/services/player/subscription_probe.dart';
import 'package:shiori/services/player/video_frame.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/community.dart'
    show AniListInlineEpisodeComments;
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/source_recommendations.dart';
import 'package:shiori/ui/bangumi/source_panel.dart';
import 'package:shiori/ui/player/caption_controls.dart';
import 'package:shiori/ui/player/cinema_controls.dart';
import 'package:shiori/ui/player/cinema_source_rect.dart';
import 'package:shiori/ui/player/cinema_swipe_seek.dart';
import 'package:shiori/ui/player/cinema_web_transition.dart';
import 'package:shiori/ui/player/frame_dialog.dart';
import 'package:shiori/ui/player/player_input_settings.dart';
import 'package:shiori/ui/player/player_overlays.dart';
import 'package:shiori/ui/player/source_picker.dart';
import 'package:shiori/ui/player/web_player.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/ui/widgets/download_batch_sheet.dart';

enum _PauseReason { navigation, sleepTimer }

enum _TheaterPanelTab { episodes, comments }

// Only same-episode handoffs have a known, previously playing timeline.
// Restored history still waits for the new media to report its duration.
typedef _ResumeTarget = ({Duration position, bool direct});

enum _PlaybackMode { localFile, nativeHls, subscription, sniffer, webView }

/// Reorders playback options so the anime's remembered [preferredKey] is tried
/// first while keeping the relative fallback order of every remaining option.
List<T> orderSourceOptionsByPreference<T>(
  List<T> options,
  String? preferredKey,
  String Function(T option) keyOf,
) {
  final target = preferredKey?.trim() ?? '';
  if (target.isEmpty || options.length < 2) return options;
  final idx = options.indexWhere((o) => keyOf(o) == target);
  if (idx <= 0) return options;
  return <T>[options[idx], ...options.take(idx), ...options.skip(idx + 1)];
}

class _ServerOption extends PlaybackRoute {
  const _ServerOption({
    required super.resource,
    super.line,
    super.local,
    required this.label,
    required this.mode,
    this.source,
    this.road,
    this.embedUrl,
    this.cachedTask,
  });

  final String label;
  final _PlaybackMode mode;
  final HlsStreamSource? source;
  final SourceRoad? road;
  final String? embedUrl;
  final DownloadTaskRecord? cachedTask;
}

class TheaterScreen extends StatefulWidget {
  const TheaterScreen({
    super.key,
    required this.controller,
    required this.watchUrl,
    this.infoUrl,
    this.animeDetail,
    this.aniListOrigin,
    this.initialProgress,
    this.initialAudio,
  }) : _providedVideo = null,
       _gateway = PlaybackGateway.open,
       _lookup = lookupAniSkip,
       _elapsed = null,
       _sampleNetwork = null;

  /// A widget test supplies an in-memory player instead of a platform texture.
  @visibleForTesting
  const TheaterScreen.test({
    super.key,
    required this.controller,
    required this.watchUrl,
    required VideoController video,
    PlaybackLink gateway = PlaybackGateway.open,
    SkipLookup lookup = lookupAniSkip,
    Duration Function()? elapsed,
    Future<String?> Function()? sampleNetwork,
    this.infoUrl,
    this.animeDetail,
    this.aniListOrigin,
    this.initialProgress,
    this.initialAudio,
  }) : _providedVideo = video,
       _gateway = gateway,
       _lookup = lookup,
       _elapsed = elapsed,
       _sampleNetwork = sampleNetwork;

  final PlaybackLink _gateway;
  final SkipLookup _lookup;

  final Duration Function()? _elapsed;
  final Future<String?> Function()? _sampleNetwork;

  final VideoController? _providedVideo;

  final AppController controller;
  final String watchUrl;
  final String? infoUrl;
  final AnimeDetail? animeDetail;
  final AniListOrigin? aniListOrigin;
  final WatchProgress? initialProgress;
  final AudioTrack? initialAudio;

  @override
  State<TheaterScreen> createState() => _TheaterScreenState();
}

class _TheaterScreenState extends State<TheaterScreen> {
  static const List<double> _speedSteps = [
    0.25,
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
    2.0,
    2.5,
    3.0,
  ];

  static const String _snifferScript = r'''
(function() {
  if (window.__shioriSnifferInstalled) return;
  window.__shioriSnifferInstalled = true;

  // Fix Android WebView touch race in anisrc HTML5 player (.vp):
  // 1. On touch tap, Android WebView emits a synthetic mousemove right BEFORE
  //    pointerup's 260ms toggle timer runs. mousemove calls Xt() which adds
  //    .vp--ui, so 260ms later pointerup sees .vp--ui === true and IMMEDIATELY
  //    removes it (flashing controls open for 260ms and slamming them shut!).
  // 2. Android WebView also emits synthetic mouseleave after touch lift, which
  //    hides .vp--ui after 600ms.
  // Blocking touch-derived mousemove/mouseleave eliminates both races cleanly.
  try {
    var __lastTouchAt = 0;
    document.addEventListener('touchstart', function() {
      __lastTouchAt = Date.now();
    }, { capture: true, passive: true });
    document.addEventListener('touchend', function() {
      __lastTouchAt = Date.now();
    }, { capture: true, passive: true });
    document.addEventListener('mousemove', function(ev) {
      var fromTouch = (ev.sourceCapabilities && ev.sourceCapabilities.firesTouchEvents) ||
                      (Date.now() - __lastTouchAt < 900);
      if (fromTouch) {
        ev.stopImmediatePropagation();
      }
    }, true);
    function blockLeave(ev) {
      var t = ev.target;
      if (!t || !t.classList) return;
      if (t.id === 'vp' || t.classList.contains('vp') || t.classList.contains('vp-bottom')) {
        ev.stopImmediatePropagation();
      }
    }
    window.addEventListener('mouseleave', blockLeave, true);
    document.addEventListener('mouseleave', blockLeave, true);
    document.addEventListener('pointerleave', blockLeave, true);
    document.addEventListener('mouseout', function(ev) {
      var t = ev.target;
      if (t && (t.id === 'vp' || (t.classList && t.classList.contains('vp-bottom')))) {
        if (!ev.relatedTarget) {
          ev.stopImmediatePropagation();
        }
      }
    }, true);
  } catch (_) {}

  // Inject compact responsive CSS for anisrc (.vp-panel) popups so that in
  // mobile portrait 16:9 WebView frames the Language/Text style and Playback
  // speed menus do not engulf the whole video area.
  function injectCompactStyle() {
    try {
      if (document.getElementById('shiori-vp-compact')) return;
      var root = document.head || document.documentElement;
      if (!root) return;
      var style = document.createElement('style');
      style.id = 'shiori-vp-compact';
      style.textContent = [
        '@media (max-height: 420px) {',
        '  .vp-panel, .vp--frame .vp-panel {',
        '    top: auto !important; bottom: 50px !important;',
        '    right: 8px !important; left: auto !important;',
        '    transform: none !important;',
        '    width: min(215px, calc(100% - 16px)) !important;',
        '    max-height: calc(100% - 62px) !important;',
        '    padding: 5px 6px 6px !important;',
        '    border-radius: 10px !important;',
        '    overflow-y: auto !important;',
        '    -webkit-overflow-scrolling: touch;',
        '  }',
        '  .vp-panel--small { width: min(176px, calc(100% - 16px)) !important; }',
        '  .vp-panel__head { padding: 2px 2px 4px 8px !important; font-size: 12px !important; }',
        '  .vp-panel__close { width: 26px !important; height: 26px !important; padding: 5px !important; }',
        '  .vp-opt { min-height: 30px !important; padding: 0 9px !important; font-size: 12px !important; border-radius: 7px !important; }',
        '  .vp-opt[aria-selected="true"]::after { width: 7px !important; height: 7px !important; }',
        '  .vp-tabs { padding: 2px !important; gap: 2px !important; border-radius: 7px !important; }',
        '  .vp-tab { padding: 4px 9px !important; font-size: 11px !important; border-radius: 5px !important; }',
        '  .vp-panel__group { padding: 6px 4px 0 8px !important; font-size: 11px !important; }',
        '  .vp-seg { padding: 2px !important; border-radius: 7px !important; }',
        '  .vp-seg button { padding: 4px 7px !important; font-size: 11px !important; border-radius: 5px !important; }',
        '  .vp-switch { min-height: 36px !important; padding: 4px 8px !important; font-size: 12px !important; gap: 8px !important; }',
        '  .vp-switch small { font-size: 10px !important; }',
        '  .vp-switch i { width: 34px !important; height: 20px !important; }',
        '  .vp-switch i::after { width: 14px !important; height: 14px !important; top: 3px !important; left: 3px !important; }',
        '  .vp-switch input:checked + i::after { transform: translateX(14px) !important; }',
        '  .vp-panel__hint { margin: 4px 4px 0 8px !important; font-size: 10px !important; }',
        '}',
        '@media (min-height: 421px) {',
        '  .vp-panel, .vp--frame .vp-panel {',
        '    top: auto !important; bottom: 76px !important;',
        '    right: 16px !important; left: auto !important;',
        '    transform: none !important;',
        '    width: min(290px, calc(100% - 32px)) !important;',
        '    max-height: calc(100% - 104px) !important;',
        '    padding: 8px 8px 10px !important;',
        '    border-radius: 14px !important;',
        '    overflow-y: auto !important;',
        '  }',
        '  .vp-panel--small { width: min(220px, calc(100% - 32px)) !important; }',
        '  .vp-panel__head { font-size: 14px !important; padding: 2px 4px 6px 10px !important; }',
        '  .vp-opt { min-height: 38px !important; padding: 0 12px !important; font-size: 14px !important; }',
        '}'
      ].join('\n');
      root.appendChild(style);
    } catch (_) {}
  }
  injectCompactStyle();
  document.addEventListener('DOMContentLoaded', injectCompactStyle);

  // Check both earlier and later requests. Never override fetch, XHR or
  // media property setters on a page that owns its playback controls.
  var last = '';
  function report(raw) {
    try {
      if (!raw || raw.length > 4096 || /[\\\x00-\x20\x7f]/.test(raw)) return;
      var u = new URL(raw, document.baseURI);
      if (u.protocol !== 'https:' || u.username || u.password || u.port) return;
      var direct = /(?:\.m3u8|\.mp4|\/m3u8(?:\/[^./]*)?)$/i.test(u.pathname);
      var playlist = !/\.[^/]*$/.test(u.pathname) &&
        /[?&](?:format|type)=m3u8(?:&|$)/i.test(u.search);
      if (!direct && !playlist) return;
      u.hash = '';
      if (last === u.href || !window.ShioriSniffer) return;
      window.ShioriSniffer.postMessage(u.href);
      last = u.href;
    } catch (_) {}
  }
  function scan(node) {
    if (node.matches && node.matches('video, video source')) {
      report(node.getAttribute('src') || node.currentSrc);
    }
    if (node.querySelectorAll) {
      node.querySelectorAll('video, video source').forEach(function(el) {
        report(el.getAttribute('src') || el.currentSrc);
      });
    }
  }
  function resources(items) {
    items.forEach(function(item) {
      if (item.responseStatus >= 400) return;
      if (/^(video|fetch|xmlhttprequest)$/.test(item.initiatorType)) report(item.name);
    });
  }
  scan(document);
  try {
    new MutationObserver(function(changes) {
      changes.forEach(function(change) {
        if (change.type === 'attributes') scan(change.target);
        else change.addedNodes.forEach(scan);
      });
    }).observe(document, {
      subtree: true, childList: true, attributes: true, attributeFilter: ['src']
    });
    resources(performance.getEntriesByType('resource'));
    new PerformanceObserver(function(entries) { resources(entries.getEntries()); })
      .observe({entryTypes: ['resource']});
  } catch (_) {}
})();
''';

  late final _window = CinemaWindow(
    control: _onWindowControl,
    onInterrupt: _interruptPlayback,
  );
  late bool _autoPip;
  bool _progressWriteFailed = false;
  final _skips = SectionSkip();
  late final ValueNotifier<SkipSettings> _skipSettings;
  late SectionSession _timings;
  bool _chineseControls = false;
  ModalRoute<Object?>? _videoRoute;
  ({Rect rect, Size viewSize})? _windowHint;
  late final _webTransition = CinemaWebTransition(_window);
  final _stageKey = GlobalKey();
  late final ValueNotifier<NouveauCaptionStyle> _captionStyle;
  bool _capturing = false;
  int _subtitleRequest = 0;
  CancelToken? _subtitleFetch;
  bool _tracksReady = false;
  int _sidecarCount = 0;
  List<native.AudioTrack> _mediaAudio = const [];
  List<SubtitleTrack> _mediaText = const [];
  TrackHint? _audioChoice;
  TrackHint? _captionChoice;
  late final Player _player;
  VideoController? _videoController;
  final List<StreamSubscription<Object?>> _subs = [];

  // Live-synced notifiers so fullscreen route controls stay reactive
  final ValueNotifier<double> _rateNotifier = ValueNotifier<double>(1.0);
  final ValueNotifier<int> _subIndexNotifier = ValueNotifier<int>(-1);
  final ValueNotifier<List<SubtitleItem>> _subListNotifier =
      ValueNotifier<List<SubtitleItem>>(const []);
  final ValueNotifier<String> _nextUrlNotifier = ValueNotifier<String>('');
  final ValueNotifier<String> _headerTitleNotifier = ValueNotifier<String>('');
  final ValueNotifier<String> _episodeSubtitleNotifier = ValueNotifier<String>(
    '',
  );
  final ValueNotifier<List<EpisodeItem>> _episodesNotifier =
      ValueNotifier<List<EpisodeItem>>(const []);
  final ValueNotifier<bool> _showPlayerInfo = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _screenLocked = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _moreActiveNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<BoxFit> _videoFit = ValueNotifier<BoxFit>(BoxFit.contain);
  final ValueNotifier<SleepTimerState> _sleepTimer =
      ValueNotifier<SleepTimerState>(const SleepTimerState());
  Timer? _sleepCountdownTimer;
  _PauseReason? _pauseReason;
  // Only a stable identity survives cancellation. Resolve fresh media on
  // Resume, including when a failed local copy was replaced with online video.
  ({String? line, bool retry})? _resumeOnline;
  bool get _autoplayPaused => _pauseReason != null;
  late final _swipeSeek = CinemaSwipeSeek(
    player: _player,
    available: () =>
        _liveNative &&
        !_resolving &&
        !_interactionSuspended &&
        _startCheck == null &&
        !_screenLocked.value,
    seekTo: _seekTo,
  );
  late final _deviceControls = CinemaDeviceControls(
    usePlatformChannel: widget._providedVideo == null,
  );

  WebViewController? _webController;
  WebViewController? _bgSnifferController;
  GlobalKey _webViewGlobalKey = GlobalKey();
  Widget? _webCustomFullscreenView;
  OnHideCustomWidgetCallback? _webCustomHideCallback;
  bool _webViewActive = false;
  bool _webFullscreen = false;
  String? _sniffedM3u8;

  late String _currentWatchUrl;
  late AudioTrack _currentAudio;
  AnimeDetail? _detail;
  WatchSession? _session;
  final _aniListMatch = AniListPlaybackMatch();
  bool _awaitingDetail = false;
  int? _localEpisodeNumber;
  int? get _aniListId => _aniListMatch.id;
  List<_ServerOption> _options = const [];
  List<_ServerOption> _legacyOptions = const [];
  _ServerOption? _cacheOption;
  final _sessions = <AudioTrack, PlaybackSession>{};
  PlaybackSession get _selection => _sessions.putIfAbsent(
    _currentAudio,
    () => PlaybackSession(elapsed: widget._elapsed),
  );
  _ServerOption? get _selected => _selection.active?.route as _ServerOption?;
  final _series = SeriesSources();
  late final _environment = PlaybackEnvironment(sample: widget._sampleNetwork);
  final _proxy = PlaybackProxy();
  final _sourceRevision = ValueNotifier(0);
  late final bool _subscriptionOnly;
  bool get _trackBangumi => _subscriptionOnly || widget.controller.useBangumi;
  bool get _allowSubscriptions => _currentAudio == AudioTrack.sub;
  String? get _pinned => widget.controller.preferredSourceFor(_effectiveSlug);
  late int _libraryRevision;
  bool _online = false;
  bool _legacyPending = false;
  bool _editingSources = false;
  bool _autoNext = false;
  int _autoNextEdit = 0;
  static const _autoNextKey = 'shiori_autoplay_next_v1';
  SourceIssue? _legacyIssue;
  CancelToken? _resolvingRoad;
  Future<void>? _stoppingNative;
  ({SourceIssue issue, bool startup})? _gatewayIssue;
  Timer? _priorityTimer;
  Timer? _errorTimer;
  Timer? _webClock;
  bool _nativePlaying = false;
  bool _nativeHasPlayed = false;

  bool _resolving = true;
  bool _switchingLine = false;
  bool _webPageLoading = false;
  String? _resolveError;
  int _resolveToken = 0;
  int _mediaGeneration = 0;
  int? _nativeGeneration;
  int? _openingGeneration;
  bool _webUnavailable = false;

  // Player state
  Duration _position = Duration.zero;
  bool _episodeHasPlayed = false;
  Duration _duration = Duration.zero;
  double _playbackRate = 1.0;
  bool _rememberSpeed = true;
  bool _subtitlesEnabled = true;
  List<SubtitleItem> _availableSubtitles = const [];
  int _selectedSubtitleIndex = -1;
  int _altOriginIndex = 0;
  _ResumeTarget? _pendingResume;
  Completer<bool>? _startCheck;
  bool _openedAtTarget = false;
  bool _resumeSeekSent = false;
  CancelToken? _preparingNative;

  Timer? _saveTimer;
  Timer? _probeTimer;
  int _pendingWatchSeconds = 0;
  double _watchTimeRemainder = 0;
  DateTime? _lastWatchSampleAt;
  PlaybackWatchdog? _probe;
  late final AppLifecycleListener _lifecycle;
  final _syncedBangumiEpisodes = <(int, int, int)>{};
  final _bangumiMisses = <(int, int, int), int>{};
  final _syncedAniListEpisodes = <(int, int, int)>{};
  DateTime? _nextSyncAttempt;

  // Episode list & inline comments panel state
  bool _sidebarOpen = true;
  _TheaterPanelTab _panelTab = _TheaterPanelTab.episodes;

  @override
  void initState() {
    super.initState();
    widget.controller.pushClipboardSuppress();
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycleChange);
    _currentWatchUrl = widget.watchUrl;
    _detail = widget.animeDetail;
    _subscriptionOnly =
        bangumiIdFromSlug(_effectiveSlug) != null ||
        bangumiIdFromUrl(_currentWatchUrl) != null ||
        Uri.tryParse(_currentWatchUrl)?.isScheme('shiori') == true;
    _currentAudio = _subscriptionOnly
        ? AudioTrack.sub
        : widget.initialAudio ??
              widget.initialProgress?.audio ??
              widget.controller.preferredAudio;

    // Initialize the Dart playback backend immediately before its first use.
    _libraryRevision = widget.controller.sources.revision;
    widget.controller.sources.addListener(_onLibraryChange);
    _series.addListener(_onSearchResult);
    unawaited(_readAutoNext());
    _captionStyle = ValueNotifier(readCaptionStyle(widget.controller.store));
    _rememberSpeed = widget.controller.store.loadRememberPlaybackRate();
    if (_rememberSpeed) {
      _playbackRate = widget.controller.store.loadPlaybackRate();
      _rateNotifier.value = _playbackRate;
    }
    _autoPip = widget.controller.store.loadAutoPip();
    _skipSettings = ValueNotifier(widget.controller.store.loadSkipSettings());
    _timings = SectionSession(_skips, widget._lookup);
    unawaited(_window.initialize().then((_) => _syncWindow()));
    final provided = widget._providedVideo;
    if (provided == null) {
      MediaKit.ensureInitialized();
      _player = Player();
      if (!Platform.isMacOS) _videoController = VideoController(_player);
    } else {
      _player = provided.player;
      _videoController = provided;
    }
    _window.addListener(_onWindowModeChanged);
    _bindPlayerStreams();
    _syncControlNotifiers();

    unawaited(_setWakelock(true));
    _startProgressTimer();
    _loadDetailIfMissing();
    if (Platform.isMacOS && provided == null) {
      unawaited(_initializeMacOSVideo());
    } else {
      _resolveAndPlay(preservePosition: null);
    }
    if (_detail != null) {
      _loadAniListRecommendations();
    }
  }

  void _setScreenLocked(bool locked) {
    if (_screenLocked.value == locked) return;
    _screenLocked.value = locked;
    if (locked) _swipeSeek.cancel();
  }

  // Inline and fullscreen each have a Video. A menu, detail page or another
  // theater above both must never appear in a system PiP window.
  void _trackWindow(BuildContext host) {
    final route = ModalRoute.of(host);
    _chineseControls = host.isChinese;
    if (route?.isCurrent == true) _videoRoute = route;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !host.mounted) return;
      if (route?.isCurrent == true) {
        _windowHint = _hasFrame && !_inPictureInPicture
            ? _sourceHint(host)
            : null;
      }
      _syncWindow();
    });
  }

  ({Rect rect, Size viewSize})? _sourceHint(BuildContext host) {
    final state = _player.state;
    final size = Size(state.width!.toDouble(), state.height!.toDouble());
    final texture = _videoController?.notifier.value;
    return texture?.id.value != null && texture?.rect.value?.size == size
        ? cinemaSourceHint(host, size)
        : null;
  }

  void _syncWindow() {
    if (!mounted) return;
    final state = _player.state;
    final active =
        _liveNative &&
        state.playing &&
        !state.completed &&
        !_autoplayPaused &&
        !_editingSources &&
        !_capturing;
    _window.sync(
      playing: active,
      autoEnter:
          _autoPip &&
          _videoRoute?.isCurrent == true &&
          _startCheck == null &&
          !_webTransition.waiting,
      chinese: _chineseControls,
      aspect: _hasFrame ? state.width! / state.height! : null,
      source: _windowHint,
    );
  }

  void _interruptPlayback() {
    if (!mounted || !_liveNative || _autoplayPaused || !_player.state.playing) {
      return;
    }
    unawaited(_pauseForNavigation());
  }

  void _onWindowControl(String button) {
    if (!_liveNative) return;
    switch (button) {
      case 'play':
        unawaited(_player.play());
      case 'pause':
        unawaited(_player.pause());
      case 'back':
        _seekBy(-10);
      case 'forward':
        _seekBy(10);
    }
  }

  void _onWindowModeChanged() {
    _syncWindow();
    _swipeSeek.cancel();
    if (_window.value != CinemaMode.inline) {
      _setScreenLocked(false);
    }
  }

  Future<void> _initializeMacOSVideo() async {
    final configuration = await macOSVideoConfiguration();
    if (!mounted) return;
    _videoController = VideoController(_player, configuration: configuration);
    await _resolveAndPlay();
  }

  Future<void> _loadAniListRecommendations() async {
    if (_trackBangumi) return;
    final changed = await _aniListMatch.update(
      widget.controller.anilist,
      aniListSourceQuery(
        detail: _detail,
        session: _session,
        origin: widget.aniListOrigin,
      ),
      index: widget.controller.catalog.index,
    );
    if (!mounted || !changed) return;
    setState(() {});
    _maybeAutoSync();
  }

  String _resolveInfoUrl() {
    final candidates = <String>[
      (_detail?.infoUrl ?? '').trim(),
      (widget.infoUrl ?? '').trim(),
      (widget.initialProgress?.infoUrl ?? '').trim(),
    ];
    return candidates.firstWhere(
      (u) => u.isNotEmpty,
      orElse: () {
        final slug = _effectiveSlug.trim();
        if (_subscriptionOnly) {
          final id =
              bangumiIdFromSlug(slug) ?? bangumiIdFromUrl(_currentWatchUrl);
          return id == null ? '' : 'https://bgm.tv/subject/$id';
        }
        return slug.isNotEmpty ? 'https://9anime.ms/info/$slug' : '';
      },
    );
  }

  Future<void> _pauseForNavigation() => _pausePlayback(_PauseReason.navigation);

  bool get _inPictureInPicture =>
      _window.value == CinemaMode.entering ||
      _window.value == CinemaMode.floating;

  void _onLifecycleChange(AppLifecycleState state) {
    if (!mounted) return;
    if (state != AppLifecycleState.resumed) _swipeSeek.cancel();
    _probe?.suspend();
    _selection.active?.motion.interrupt();
    if (_inPictureInPicture || _autoplayPaused || _editingSources) return;
    if (state == AppLifecycleState.resumed) {
      if (_liveNative) _checkGatewayStartup(_mediaGeneration);
      if (_online && _selection.active == null) _advance();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_resolving || _openingGeneration != null || _webViewActive) {
        unawaited(_pauseForNavigation());
      } else {
        _interruptPlayback();
      }
    }
  }

  Future<void> _pausePlayback(_PauseReason reason) async {
    _swipeSeek.cancel();
    _persistProgressNow();
    final pending =
        _resolving || _openingGeneration != null || _startCheck != null;
    // The source editor restarts pending selection on return. Leaving for
    // details or reaching the sleep deadline requires an explicit play.
    final sleeping = reason == _PauseReason.sleepTimer;
    final editing = _editingSources && !sleeping;
    if (!editing) {
      // A truncated native file may report EOF as well as paused. Remember
      // navigation explicitly so it cannot start a replacement behind detail.
      if (sleeping || _pauseReason == null) _pauseReason = reason;
      _syncWindow();
      _probe?.suspend();
      _errorTimer?.cancel();
      _errorTimer = null;
      unawaited(_setWakelock(false));
    }
    if (_webViewActive) {
      final generation = _mediaGeneration;
      final paused = await _pauseWebMedia();
      if (!_isCurrentMedia(generation) || paused) return;
    } else if (!pending) {
      try {
        await _player.pause();
      } catch (_) {
        // A route change can race a video surface being detached.
      }
      return;
    }

    // A pending route, a page with no media yet or a slow native open can
    // start playing after pause() returns. Cancel without penalizing the line.
    if (!editing) {
      final current = _selected;
      if (current != null && !current.local) {
        _resumeOnline = (
          line: current.line,
          retry:
              _selection.failure(current) != null &&
              current.line != _selection.lastGood,
        );
      } else if (current == null && _online) {
        _resumeOnline ??= (line: null, retry: false);
      }
      _resolveToken++;
      _online = false;
      _legacyPending = false;
      _series.clear();
    }
    _selection.cancel(allowRetry: true);
    _beginMediaChange();
    _resolving = editing;
    unawaited(_stopNativePlayback());
    _sourceChanged();
  }

  Future<bool> _pauseWebMedia() async {
    try {
      // onPageFinished can precede insertion of an autoplaying video. Keep
      // ready media in place so the user can resume without losing position.
      final paused = await _webController?.runJavaScriptReturningResult(r'''
(function() {
  window.__shioriWasPlaying = false;
  const media = document.querySelectorAll('video, audio');
  const ready = Array.from(media).some(
    v => !v.paused || v.readyState >= 2 || v.currentTime > 0
  );
  media.forEach(v => v.pause());
  return ready;
})();
''');
      return paused == true;
    } catch (_) {
      return false;
    }
  }

  void _openAnimeDetail() {
    final infoUrl = _resolveInfoUrl();
    if (infoUrl.isEmpty) return;
    unawaited(_pauseForNavigation());
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailScreen(
          controller: widget.controller,
          infoUrl: infoUrl,
          initialItem: _detail?.toCardItem(),
          aniListOrigin: widget.aniListOrigin,
        ),
      ),
    );
  }

  Future<void> _loadDetailIfMissing() async {
    if (_detail != null) return;
    final infoUrl = _resolveInfoUrl();
    if (infoUrl.isEmpty) return;
    _awaitingDetail = true;
    try {
      final fetched = await widget.controller
          .resolvePlaybackDetail(infoUrl)
          .timeout(const Duration(seconds: 18));
      if (!mounted || _detail != null) return;
      setState(() {
        _detail = fetched;
      });
      _syncControlNotifiers();
      _updateTimings();
      _loadAniListRecommendations();
    } catch (_) {
      // Playback can still continue with a resolved watch session.
    } finally {
      _awaitingDetail = false;
      if (mounted && _online) _refreshSubscriptions();
      _maybeAutoSync();
    }
  }

  @override
  void didUpdateWidget(covariant TheaterScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.popClipboardSuppress();
      widget.controller.pushClipboardSuppress();
    }
  }

  @override
  void dispose() {
    widget.controller.popClipboardSuppress();
    _lifecycle.dispose();
    _finishStartCheck(false);
    _preparingNative?.cancel();
    _resolveToken++;
    _mediaGeneration++;
    _selection.cancel();
    widget.controller.sources.removeListener(_onLibraryChange);
    _series.dispose();
    _sourceRevision.dispose();
    _priorityTimer?.cancel();
    _webClock?.cancel();
    _closeWebView();
    _errorTimer?.cancel();
    _releaseSubscription();
    _nextSubtitleRequest();
    _aniListMatch.clear();
    _saveTimer?.cancel();
    _cancelProbeTimer();
    _persistProgressNow();
    for (final sub in _subs) {
      sub.cancel();
    }
    _webTransition.dispose();
    _window.removeListener(_onWindowModeChanged);
    _window.dispose();
    _swipeSeek.dispose();
    _captionStyle.dispose();
    _rateNotifier.dispose();
    _subIndexNotifier.dispose();
    _subListNotifier.dispose();
    _nextUrlNotifier.dispose();
    _headerTitleNotifier.dispose();
    _episodeSubtitleNotifier.dispose();
    _episodesNotifier.dispose();
    _showPlayerInfo.dispose();
    _screenLocked.dispose();
    _timings.close();
    _skips.dispose();
    _skipSettings.dispose();
    _moreActiveNotifier.dispose();
    _videoFit.dispose();
    _sleepTimer.dispose();
    _sleepCountdownTimer?.cancel();
    _deviceControls.dispose();
    if (widget._providedVideo == null) _player.dispose();
    if (_webFullscreen) {
      _webFullscreen = false;
      _webCustomHideCallback?.call();
      unawaited(_applyWebFullscreenChrome(false));
    }
    unawaited(_setWakelock(false));
    super.dispose();
  }

  Future<void> _setWakelock(bool enable) async {
    try {
      await WakelockPlus.toggle(enable: enable);
    } on PlatformException {
      // Keeping the screen on is optional when the surface is unavailable.
    } on MissingPluginException {
      // The playback controls still work without a wake-lock plugin.
    }
  }

  void _cancelProbeTimer() {
    _probe = null;
    _probeTimer?.cancel();
    _probeTimer = null;
  }

  void _releaseSubscription() {
    final token = _resolvingRoad;
    _resolvingRoad = null;
    if (token == null) return;
    if (_nativeGeneration == null && _openingGeneration == null) {
      token.cancel();
      return;
    }
    // Let libavformat stop first. Closing the loopback socket while the
    // demuxer is reading ahead triggers retries on the item being replaced.
    // A hung decoder must never prevent cancellation.
    unawaited(_stopNativePlayback(gateway: true).whenComplete(token.cancel));
  }

  Future<void> _stopNativePlayback({bool gateway = false}) {
    // Stop once. The new page, playlist or subscription can resolve in
    // parallel, but touching the decoder must wait for the previous stop.
    return _stoppingNative ??= Future<void>.sync(() => _player.stop())
        .timeout(
          gateway
              ? const Duration(milliseconds: 350)
              : const Duration(seconds: 3),
        )
        .catchError((_) {})
        .whenComplete(() {
          _stoppingNative = null;
        });
  }

  void _closeWebView() {
    final previous = _webController;
    _webController = null;
    _webViewActive = false;
    unawaited(
      previous?.loadRequest(Uri.parse('about:blank')).catchError((_) {}),
    );
  }

  int _beginMediaChange() {
    _swipeSeek.cancel();
    final generation = ++_mediaGeneration;
    _timings.close();
    _skips.reset();
    _timings = SectionSession(_skips, widget._lookup);
    _finishStartCheck(false);
    _openedAtTarget = _resumeSeekSent = false;
    _preparingNative?.cancel();
    _preparingNative = null;
    _webTransition.cancel();
    _bgSnifferController = null;
    _releaseSubscription();
    _nativeGeneration = null;
    _windowHint = null;
    _syncWindow();
    _openingGeneration = null;
    _nativePlaying = false;
    _nativeHasPlayed = false;
    _gatewayIssue = null;
    _errorTimer?.cancel();
    _errorTimer = null;
    _webClock?.cancel();
    _webPageLoading = false;
    _priorityTimer?.cancel();
    _closeWebView();
    if (_webFullscreen) {
      final hide = _webCustomHideCallback;
      _webFullscreen = false;
      _webCustomFullscreenView = null;
      _webCustomHideCallback = null;
      unawaited(_applyWebFullscreenChrome(false));
      hide?.call();
    }
    _cancelProbeTimer();
    _nextSubtitleRequest();
    _tracksReady = false;
    _sidecarCount = 0;
    _mediaAudio = const [];
    _mediaText = const [];
    _availableSubtitles = const [];
    _selectedSubtitleIndex = -1;
    _subListNotifier.value = const [];
    _subIndexNotifier.value = -1;
    return generation;
  }

  bool _isCurrentMedia(int generation) =>
      mounted && generation == _mediaGeneration;

  Future<void> _readAutoNext() async {
    final request = _autoNextEdit;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || request != _autoNextEdit) return;
      if (prefs.get(_autoNextKey) == true) {
        _autoNext = true;
        _sourceChanged();
      }
    } catch (_) {
      // Leave automatic continuation off if preferences are unavailable.
    }
  }

  Future<void> _setAutoNext(bool value) async {
    final request = ++_autoNextEdit;
    _autoNext = value;
    _sourceChanged();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (request != _autoNextEdit) return;
      if (!await prefs.setBool(_autoNextKey, value)) {
        throw StateError('Autoplay setting was not persisted.');
      }
      if (mounted && request == _autoNextEdit) {
        showSuccessToast(
          context,
          value
              ? context.tr('已开启自动连播', 'Autoplay enabled')
              : context.tr('已关闭自动连播', 'Autoplay disabled'),
          icon: Icons.playlist_play_rounded,
        );
      }
    } catch (_) {
      if (mounted && request == _autoNextEdit) {
        showToast(
          context,
          context.tr(
            '连播设置仅本次有效',
            'Autoplay setting applies to this session only.',
          ),
          tone: ToastTone.warning,
        );
      }
    }
  }

  void _sourceChanged() {
    if (!mounted) return;
    setState(() {});
    _sourceRevision.value++;
  }

  bool get _liveNative =>
      mounted &&
      _nativeGeneration == _mediaGeneration &&
      !_webViewActive &&
      _selection.active != null;

  // A user may manually seek or resume a paused stream after an interruption
  // while automatic failover and episode changes must remain suspended.
  bool get _suspendProbe => _autoplayPaused || _interactionSuspended;

  bool get _interactionSuspended {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return _capturing ||
        _editingSources ||
        _webTransition.waiting ||
        _inPictureInPicture ||
        lifecycle == AppLifecycleState.inactive ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused;
  }

  bool get _atEnd =>
      _pendingResume == null &&
      _selection.active?.motion.started == true &&
      _duration > Duration.zero &&
      _position + const Duration(seconds: 2) >= _duration;

  void _watchNative(int generation, Duration timeout) {
    if (!_isCurrentMedia(generation) || !_liveNative) return;
    _cancelProbeTimer();
    final attempt = _selection.active!;
    final probe = _probe = PlaybackWatchdog(
      now: _selection.elapsed,
      startup: timeout,
      hasVideo: _hasFrame,
      buffer: _player.state.buffer,
    );
    _probeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!_liveNative ||
          !_isCurrentMedia(generation) ||
          !_selection.isCurrent(attempt)) {
        timer.cancel();
        return;
      }
      final state = _player.state;
      // A backend may never enter playing after open(play: true). Once it
      // does, a later pause belongs to the user. A truncated file may also
      // report completed at zero, before any frame has been presented.
      final playing = _nativePlaying && state.playing;
      if (_suspendProbe ||
          (state.completed ? _atEnd : _nativeHasPlayed && !playing)) {
        probe.suspend();
        return;
      }
      if (probe.stalled(
        now: _selection.elapsed,
        position: _position,
        buffer: state.buffer,
        hasVideo: _hasFrame,
        playing: playing,
        buffering: state.buffering,
        started: attempt.motion.started,
      )) {
        timer.cancel();
        unawaited(_handleNativeFailover(generation, SourceIssue.timeout));
      }
    });
  }

  void _bindPlayerStreams() {
    _subs.add(_player.stream.width.listen((_) => _syncWindow()));
    _subs.add(_player.stream.height.listen((_) => _syncWindow()));
    _subs.add(
      _player.stream.position.listen((pos) {
        if (!_liveNative || !_hasFrame) return;
        if (pos > _position) _gatewayIssue = null;
        _observeResume(pos);
        final started = _position == Duration.zero && pos > Duration.zero;
        _position = pos;
        if (started) _sourceRevision.value++;
        _observeMotion(
          position: pos,
          playing: _player.state.playing,
          buffering: _player.state.buffering,
          rate: _player.state.rate,
        );
        _maybeAutoSync();
        _sampleSections();
      }),
    );
    _subs.add(
      _player.stream.playing.listen((playing) {
        if (!_liveNative) return;
        _nativePlaying = playing;
        _nativeHasPlayed |= playing;
        _sourceRevision.value++;
        if (!playing) {
          _skips.pause();
          _selection.active?.motion.interrupt();
          _probe?.suspend();
          _errorTimer?.cancel();
          _errorTimer = null;
        } else if (_player.state.playing) {
          _allowPlayback();
          _checkGatewayStartup(_mediaGeneration);
        }
        _syncWindow();
      }),
    );
    _subs.add(
      _player.stream.buffering.listen((buffering) {
        if (!_liveNative) return;
        _sourceRevision.value++;
        if (buffering) {
          _skips.pause();
          _selection.active?.motion.interrupt();
        }
      }),
    );
    _subs.add(_player.stream.duration.listen(_onDuration));
    _subs.add(_player.stream.tracks.listen(_onMediaTracks));
    _subs.add(
      _player.stream.completed.listen((completed) {
        if (_liveNative && completed) _onCompleted();
      }),
    );
    _subs.add(
      _player.stream.error.listen((error) {
        if ((!_liveNative && _openingGeneration != _mediaGeneration) ||
            _webTransition.waiting ||
            isFrameCaptureError(error) ||
            error.toLowerCase().contains('subtitle') ||
            _errorTimer != null) {
          return;
        }
        final generation = _mediaGeneration;
        final at = _position;
        // mpv can report a recoverable decoder warning or an error from the
        // just-closed item. A moving clock on the new item takes precedence.
        _errorTimer = Timer(const Duration(milliseconds: 550), () {
          _errorTimer = null;
          if (!_isCurrentMedia(generation) ||
              !_liveNative ||
              !_nativePlaying ||
              !_player.state.playing ||
              _position != at ||
              _suspendProbe) {
            return;
          }
          unawaited(_handleNativeFailover(generation, playbackFailure(error)));
        });
      }),
    );
  }

  void _onDuration(Duration duration) {
    if (!_liveNative) return;
    _duration = duration;
    _updateTimings();
    final target = _pendingResume;
    if (duration.inSeconds <= 0 || target == null || _resumeSeekSent) return;
    if (target.position + const Duration(seconds: 4) >= duration) {
      if (_startCheck != null) {
        _finishStartCheck(false);
      } else {
        _pendingResume = null;
      }
    } else if (!_openedAtTarget) {
      _seekForResume(target.position);
    } else {
      _finishStartCheck(true);
    }
  }

  void _finishStartCheck(bool valid) {
    _startCheck?.complete(valid);
    _startCheck = null;
    if (valid) _syncWindow();
  }

  void _seekForResume(Duration target) {
    _resumeSeekSent = true;
    _selection.active?.motion.interrupt();
    unawaited(_player.seek(target).catchError((_) {}));
  }

  void _observeResume(Duration position) {
    final target = _pendingResume;
    // mpv can report the clamped timestamp *before* reporting duration.
    if (target == null || _startCheck != null) return;
    if (position + const Duration(milliseconds: 750) >= target.position) {
      _pendingResume = null;
    } else if (_openedAtTarget &&
        !_resumeSeekSent &&
        !_player.state.buffering &&
        position >= const Duration(milliseconds: 200) &&
        _duration > target.position + const Duration(seconds: 4)) {
      // A backend can ignore Media.start. Correct once on actual playback,
      // never on its initial zero timestamp or each duration notification.
      _seekForResume(target.position);
    }
  }

  void _recordWatchTime({required bool playing, required bool buffering}) {
    if (!playing || buffering) {
      _lastWatchSampleAt = null;
      return;
    }
    final now = DateTime.now();
    final prev = _lastWatchSampleAt;
    _lastWatchSampleAt = now;
    if (prev == null) return;
    final deltaSec = now.difference(prev).inMilliseconds / 1000.0;
    if (deltaSec <= 0 || deltaSec > 5.0) return;
    _watchTimeRemainder += deltaSec;
    if (_watchTimeRemainder >= 1.0) {
      final whole = _watchTimeRemainder.floor();
      _pendingWatchSeconds += whole;
      _watchTimeRemainder -= whole;
    }
  }

  void _observeMotion({
    required Duration position,
    required bool playing,
    required bool buffering,
    required double rate,
  }) {
    _recordWatchTime(playing: playing, buffering: buffering);
    final attempt = _selection.active;
    if (attempt == null || attempt.motion.confirmed) return;
    final confirmed = _selection.observe(
      attempt,
      position: position,
      playing: playing,
      buffering: buffering,
      rate: rate,
    );
    // Live sources without duration must not wait for VOD metadata.
    if (attempt.motion.started) {
      _episodeHasPlayed = true;
      _finishStartCheck(true);
    }
    if (confirmed) {
      if (_liveNative) _timings.retryChapters(_player.platform);
      // Web and live streams may never emit a finite native duration. After
      // sustained playback the new clock supersedes the old resume target.
      _pendingResume = null;
      _sourceChanged();
    }
  }

  void _syncMoreActive() {
    _moreActiveNotifier.value =
        _showPlayerInfo.value || _sleepTimer.value.active;
  }

  void _togglePlayerInfo() {
    _showPlayerInfo.value = !_showPlayerInfo.value;
    _syncMoreActive();
  }

  void _clearSleepTimer() {
    _sleepCountdownTimer?.cancel();
    _sleepCountdownTimer = null;
    _sleepTimer.value = const SleepTimerState();
    _syncMoreActive();
  }

  void _setSleepTimer(SleepTimerMode mode, {Duration? customDuration}) {
    _sleepCountdownTimer?.cancel();
    _sleepCountdownTimer = null;
    if (mode == SleepTimerMode.off) {
      final wasActive = _sleepTimer.value.mode != SleepTimerMode.off;
      _sleepTimer.value = const SleepTimerState();
      _syncMoreActive();
      if (wasActive) {
        showSuccessToast(
          context,
          context.tr('已取消定时暂停', 'Sleep timer cancelled'),
          icon: Icons.timer_off_outlined,
        );
      }
      return;
    }
    if (mode == SleepTimerMode.afterEpisode) {
      _sleepTimer.value = const SleepTimerState(
        mode: SleepTimerMode.afterEpisode,
      );
      _syncMoreActive();
      showSuccessToast(
        context,
        context.tr('将在本集播完后自动暂停', 'Playback will pause after this episode.'),
      );
      return;
    }
    final duration = customDuration ?? mode.presetDuration;
    if (duration == null || duration <= Duration.zero) {
      _clearSleepTimer();
      return;
    }
    _sleepTimer.value = SleepTimerState(mode: mode, remaining: duration);
    _syncMoreActive();
    _sleepCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        _sleepCountdownTimer?.cancel();
        return;
      }
      // tick includes missed intervals when the event loop was suspended.
      final left = duration - Duration(seconds: timer.tick);
      if (left <= Duration.zero) {
        _fireSleepTimer();
      } else {
        _sleepTimer.value = SleepTimerState(mode: mode, remaining: left);
      }
    });
    showSuccessToast(
      context,
      context.isChinese
          ? '将在 ${duration.inMinutes} 分钟后暂停播放'
          : 'Playback will pause in ${duration.inMinutes} min.',
    );
  }

  void _allowPlayback() {
    if (!_autoplayPaused) return;
    _pauseReason = null;
    unawaited(_setWakelock(true));
  }

  void _fireSleepTimer() {
    final afterEpisode = _sleepTimer.value.mode == SleepTimerMode.afterEpisode;
    _clearSleepTimer();
    unawaited(_pausePlayback(_PauseReason.sleepTimer));
    showSuccessToast(
      context,
      afterEpisode
          ? context.tr(
              '本集播完，已按定时关闭暂停',
              'Episode finished. Paused by sleep timer.',
            )
          : context.tr('定时关闭已生效，已暂停播放', 'Sleep timer ended. Playback paused.'),
    );
  }

  void _onCompleted() {
    // Some backends report end-of-media more than once. Only act on the
    // current episode, including when the previous stream has just closed.
    // After an exact terminal seek mpv can emit EOF without a final time-pos.
    if (_liveNative && _skips.terminalOrigin(_duration) != null) {
      _position = _duration;
    }
    if (_autoplayPaused || !_atEnd) {
      return;
    }
    if (_sleepTimer.value.mode == SleepTimerMode.afterEpisode) {
      _fireSleepTimer();
      return;
    }
    if (!_autoNext || _capturing || _editingSources) return;
    _switchEpisode(_nextEpisodeWatchUrl());
  }

  void _maybeAutoSync() {
    if (!mounted ||
        _pendingResume != null ||
        _resolving ||
        _awaitingDetail ||
        _resolveError != null ||
        _webViewActive) {
      return;
    }
    final durSec = _duration.inSeconds;
    // A seek to the end can produce a final timestamp or just EOF. Apply
    // the tracking threshold to the same pre-skip position in both cases.
    final posSec = (_skips.terminalOrigin(_duration) ?? _position).inSeconds;
    if (durSec <= 0 || posSec <= 0 || posSec / durSec < 0.8) return;
    // A resume timestamp or a seek while paused can also cross 80%.
    if (_selection.active?.motion.confirmed != true ||
        !_player.state.playing ||
        _player.state.buffering) {
      return;
    }
    if (_trackBangumi) {
      final controller = widget.controller;
      final id = controller.bangumiSubjectFor(_effectiveSlug);
      final episode = _currentEpisodeNumber;
      if (id == null ||
          episode <= 0 ||
          _nextSyncAttempt?.isAfter(DateTime.now()) == true) {
        return;
      }
      final key = (controller.bangumi.epoch, id, episode);
      if ((_bangumiMisses[key] ?? 0) >= 2 ||
          bangumiWatch(_currentWatchUrl)?.episode == 0) {
        return;
      }
      if (_syncedBangumiEpisodes.add(key)) {
        unawaited(_syncBangumi(key, _effectiveSlug, _currentWatchUrl));
      }
      return;
    }
    if (durSec < 60 ||
        !widget.controller.isAniListAuthenticated ||
        !widget.controller.anilistAutoSync) {
      return;
    }
    if (_aniListMatch.canRetry) {
      _loadAniListRecommendations();
      return;
    }
    final epNum = _currentEpisodeNumber;
    final mediaId = _aniListId;
    if (mediaId == null || mediaId <= 0 || epNum <= 0) return;
    if (_nextSyncAttempt?.isAfter(DateTime.now()) == true) return;
    final key = (widget.controller.aniListSession.epoch, mediaId, epNum);
    if (!_syncedAniListEpisodes.add(key)) return;
    unawaited(_syncProgress(key));
  }

  Future<void> _syncBangumi(
    (int, int, int) key,
    String slug,
    String url,
  ) async {
    try {
      final marked = await widget.controller.markBangumiPlayed(
        slug,
        key.$3,
        url,
      );
      if (!mounted || key.$1 != widget.controller.bangumi.epoch) return;
      if (marked) return;
      _syncedBangumiEpisodes.remove(key);
      // One retry in this episode, plus a fresh chance on a replay.
      if (_currentWatchUrl == url) {
        _bangumiMisses[key] = (_bangumiMisses[key] ?? 0) + 1;
        _nextSyncAttempt = DateTime.now().add(const Duration(minutes: 1));
      }
    } catch (_) {
      if (!mounted || key.$1 != widget.controller.bangumi.epoch) return;
      _syncedBangumiEpisodes.remove(key);
      if (_currentWatchUrl != url) return;
      _nextSyncAttempt = DateTime.now().add(const Duration(minutes: 1));
      showErrorToast(
        context,
        context.tr(
          '未能更新 Bangumi，本地播放记录仍会保留',
          'Bangumi could not update. Your local progress is safe.',
        ),
      );
    }
  }

  Future<void> _syncProgress((int, int, int) key) async {
    try {
      await widget.controller.syncAniListProgress(
        mediaId: key.$2,
        episodeNumber: key.$3,
        automatic: true,
      );
    } catch (_) {
      if (!mounted || key.$1 != widget.controller.aniListSession.epoch) return;
      _syncedAniListEpisodes.remove(key);
      _nextSyncAttempt = DateTime.now().add(const Duration(minutes: 1));
      showErrorToast(
        context,
        context.tr(
          'AniList 同步失败，本地进度已保留，稍后自动重试',
          'AniList sync failed. Progress saved locally. We’ll retry later.',
        ),
      );
    }
  }

  void _syncControlNotifiers() {
    final lang = widget.controller.titleLanguage;
    final zh = widget.controller.appLanguage.isChinese;
    final showTitle =
        _session?.titleFor(lang) ??
        _detail?.titleFor(lang) ??
        widget.initialProgress?.titleFor(lang) ??
        '';
    final epNum = _currentEpisodeNumber;
    final epTitle =
        (_session?.episodeTitle ??
                _detail?.episodes
                    .where((item) => item.number == epNum)
                    .firstOrNull
                    ?.title ??
                '')
            .trim();
    final distinctEpTitle =
        epTitle.isNotEmpty && epTitle.toLowerCase() != 'episode $epNum'
        ? epTitle
        : '';
    _headerTitleNotifier.value = showTitle.isNotEmpty
        ? showTitle
        : (epNum > 0 ? (zh ? '第 $epNum 集' : 'Episode $epNum') : '');
    _episodeSubtitleNotifier.value = showTitle.isEmpty || epNum <= 0
        ? ''
        : distinctEpTitle.isNotEmpty
        ? '${epNum.toString().padLeft(2, '0')} · $distinctEpTitle'
        : (zh ? '第 $epNum 集' : 'Episode $epNum');
    _episodesNotifier.value = _detail?.episodes ?? const <EpisodeItem>[];
    _nextUrlNotifier.value = _nextEpisodeWatchUrl();
  }

  void _startProgressTimer() {
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _persistProgressNow(periodic: true);
    });
  }

  String get _effectiveSlug {
    if (_session != null && _session!.animeSlug.isNotEmpty) {
      return _session!.animeSlug;
    }
    if (_detail != null && _detail!.slug.isNotEmpty) {
      return _detail!.slug;
    }
    if (widget.initialProgress != null &&
        widget.initialProgress!.slug.isNotEmpty) {
      return widget.initialProgress!.slug;
    }
    final id = bangumiIdFromUrl(_currentWatchUrl);
    return id == null ? '' : bangumiSlug(id);
  }

  void _persistProgressNow({bool periodic = false}) {
    if (_webViewActive ||
        _resolving ||
        _resolveError != null ||
        _pendingResume != null) {
      return;
    }
    final slug = _effectiveSlug;
    if (slug.isEmpty) return;

    final epNum = _currentEpisodeNumber;
    if (epNum <= 0) return;

    final posSec = _position.inSeconds;
    final durSec = _duration.inSeconds;
    if (posSec <= 0) return;

    final detail = _detail;
    final prev = widget.controller.progressFor(slug) ?? widget.initialProgress;
    final enTitle = _session?.enTitle.isNotEmpty == true
        ? _session!.enTitle
        : (detail?.enTitle ?? prev?.enTitle ?? '');
    final jpTitle = _session?.jpTitle.isNotEmpty == true
        ? _session!.jpTitle
        : (detail?.jpTitle ?? prev?.jpTitle ?? enTitle);

    final deltaWatch = _pendingWatchSeconds;
    _pendingWatchSeconds = 0;
    final selected = _selected;
    final recordedSource =
        (selected?.road?.sourceName.trim().isNotEmpty == true)
        ? selected!.road!.sourceName.trim()
        : (selected != null &&
              !selected.local &&
              selected.label.trim().isNotEmpty)
        ? selected.label.trim()
        : (prev?.sourceName ?? '');

    final progress = WatchProgress(
      slug: slug,
      infoUrl: detail?.infoUrl ?? prev?.infoUrl ?? widget.infoUrl ?? '',
      enTitle: enTitle,
      jpTitle: jpTitle,
      posterUrl: detail?.posterUrl ?? prev?.posterUrl ?? '',
      backdropUrl: detail?.backdropUrl ?? prev?.backdropUrl ?? '',
      episodeNumber: epNum,
      episodeWatchUrl: _currentWatchUrl,
      positionSeconds: posSec,
      durationSeconds: durSec,
      audio: _currentAudio,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      watchedEpisodes: {...?prev?.watchedEpisodes, epNum},
      viewingMode: _subscriptionOnly
          ? ViewingMode.mainland
          : ViewingMode.english,
      sourceName: recordedSource,
      watchedSeconds: (prev?.watchedSeconds ?? 0) + deltaWatch,
      genres: detail != null && detail.genres.isNotEmpty
          ? detail.genres.take(16).toList()
          : prev?.genres ?? const [],
    );

    unawaited(_persistProgress(progress, periodic: periodic));
  }

  Future<void> _persistProgress(
    WatchProgress progress, {
    required bool periodic,
  }) async {
    try {
      await widget.controller.saveProgress(progress, periodic: periodic);
      _progressWriteFailed = false;
    } catch (_) {
      // Keep playback running. A failed checkpoint is retried by the next
      // periodic save, so report a continuous outage only once.
      if (!mounted || _progressWriteFailed) return;
      _progressWriteFailed = true;
      showToast(
        context,
        context.tr(
          '观看进度暂未保存，会自动重试',
          'Could not save progress. Will retry automatically.',
        ),
        tone: ToastTone.warning,
      );
    }
  }

  int get _currentEpisodeNumber {
    if (_session != null) return _session!.episodeNumber;
    if (_localEpisodeNumber != null) return _localEpisodeNumber!;
    final watch = bangumiWatch(_currentWatchUrl);
    if (watch != null) return watch.number;
    final episodes = _detail?.episodes;
    if (episodes != null) {
      for (final ep in episodes) {
        if (ep.watchUrl == _currentWatchUrl) return ep.number;
      }
    }
    if (widget.initialProgress?.episodeWatchUrl == _currentWatchUrl) {
      return widget.initialProgress!.episodeNumber;
    }
    // Until a URL is resolved, only use a cache record for this exact URL.
    return 0;
  }

  String _nextEpisodeWatchUrl() {
    if (_session != null && _session!.nextWatchUrl.isNotEmpty) {
      return _session!.nextWatchUrl;
    }
    final episodes = _detail?.episodes;
    if (episodes != null && episodes.isNotEmpty) {
      final cur = _currentEpisodeNumber;
      final idx = episodes.indexWhere((e) => e.number == cur);
      if (idx >= 0 && idx + 1 < episodes.length) {
        // An offline Bangumi list may contain only a few downloads. Never
        // skip a missing episode or follow a reassigned chapter number.
        if (_subscriptionOnly &&
            (episodes[idx + 1].number != cur + 1 ||
                !compatibleEpisodeUrls(
                  _currentWatchUrl,
                  episodes[idx].watchUrl,
                ))) {
          return '';
        }
        return episodes[idx + 1].watchUrl;
      }
    }
    return '';
  }

  _ResumeTarget? _resumePosition() {
    if (_pendingResume != null) return _pendingResume;
    if (_position > Duration.zero) {
      // Keep subsecond precision across all mirrors. A genuine restart near
      // zero must not resurrect an older point from watch history.
      if (_position < const Duration(seconds: 1)) return null;
      return (
        position: _position,
        direct: _duration > _position + const Duration(seconds: 4),
      );
    }
    // A seek all the way back to zero supersedes any persisted timestamp.
    // Preserve this across retries, including when the first new line fails.
    if (_episodeHasPlayed) return null;
    final previous =
        widget.controller.progressFor(_effectiveSlug) ?? widget.initialProgress;
    if (previous == null ||
        previous.episodeNumber != _currentEpisodeNumber ||
        !compatibleEpisodeUrls(previous.episodeWatchUrl, _currentWatchUrl) ||
        previous.positionSeconds <= 5) {
      return null;
    }
    return (
      position: Duration(seconds: previous.positionSeconds),
      direct: false,
    );
  }

  Future<void> _resolveAndPlay({
    _ResumeTarget? preservePosition,
    bool recheck = false,
    bool resume = false,
  }) async {
    if (_videoController == null) return;
    if (!resume) _resumeOnline = null;
    _allowPlayback();
    final token = ++_resolveToken;
    _beginMediaChange();
    if (recheck) {
      _series.clear();
      _webUnavailable = false;
      _selection.recheck();
    } else {
      _selection.beginEpisode();
      if (_resumeOnline case (line: final line?, retry: true)) {
        // A manual retry can target a previously rejected line. Keep the
        // other failures and the last successful source intact.
        _selection.forgetWhere((failed) => failed == line);
      }
    }
    _online = false;
    _legacyPending = false;
    _legacyIssue = null;
    _switchingLine = false;
    _legacyOptions = const [];
    _cacheOption = null;
    _options = const [];
    _resolving = true;
    _resolveError = null;
    _sniffedM3u8 = null;
    _position = Duration.zero;
    _duration = Duration.zero;
    _pendingResume = preservePosition;
    _syncControlNotifiers();
    _sourceChanged();

    await _stopNativePlayback();

    if (!mounted || token != _resolveToken) return;
    if (_subscriptionOnly) {
      final watch = bangumiWatch(_currentWatchUrl);
      if (watch == null || watch.subject != bangumiIdFromSlug(_effectiveSlug)) {
        _stopWithMessage(context.tr('无法识别本集', 'Invalid episode.'));
        return;
      }
    }
    final cachedTask = widget.controller.downloads.completedTaskFor(
      slug: _effectiveSlug,
      episodeNumber: _currentEpisodeNumber,
      audio: _currentAudio,
      watchUrl: _currentWatchUrl,
    );
    if (cachedTask != null) {
      // Stay offline unless resuming an online selection made by the user.
      _localEpisodeNumber = cachedTask.episodeNumber;
      final local = _cacheOption = _ServerOption(
        resource: 'local_${cachedTask.id}',
        label: context.tr('离线缓存', 'Download'),
        mode: _PlaybackMode.localFile,
        cachedTask: cachedTask,
        local: true,
      );
      _options = [local];
      _syncControlNotifiers();
      unawaited(_loadAniListRecommendations());
      if (_resumeOnline == null) {
        await _activateOption(local);
        return;
      }
    }
    await _searchOnline(token);
  }

  Future<void> _searchOnline(int token) async {
    if (!mounted || token != _resolveToken || _online) return;
    final network = _environment.changed();
    // The network is shared by both tracks. A switch may be observed on the
    // track that has no failures while the other still skips recovered lines.
    if (_selection.active == null &&
        (_series.hasConnectionFailure ||
            _sessions.values.any((session) => session.hasFailures))) {
      final changed = await network;
      if (!mounted || token != _resolveToken) return;
      if (changed) {
        _series.clear();
        for (final memory in _sessions.values) {
          memory.recheck();
        }
      }
    }
    if (!mounted || token != _resolveToken) return;
    _online = true;
    _legacyPending = !_subscriptionOnly;
    if (_legacyPending) unawaited(_resolveLegacy(token));
    _refreshSubscriptions();
  }

  Future<void> _resolveLegacy(int token) async {
    final expected = _currentEpisodeNumber;
    final audio = _currentAudio;
    final watchUrl = _currentWatchUrl;
    final clock = _selection;
    final end = clock.elapsed + const Duration(seconds: 26);
    bool current() =>
        mounted &&
        token == _resolveToken &&
        _currentAudio == audio &&
        _currentWatchUrl == watchUrl;
    try {
      var pending = widget.controller.resolver.resolveWatch(
        watchUrl,
        lang: audio,
        animeSlug: _effectiveSlug,
      );
      var first = true;
      while (current()) {
        final session = await pending.timeout(end - clock.elapsed);
        if (!current()) return;
        if (session.lang != audio ||
            (expected > 0 && session.episodeNumber != expected) ||
            (_currentEpisodeNumber > 0 &&
                session.episodeNumber != _currentEpisodeNumber)) {
          _legacyIssue = SourceIssue.missing;
          break;
        }
        // A ready backup can precede the primary page. Replace the catalog,
        // never an active attempt, and keep the original episode deadline.
        _session = session;
        _legacyOptions = _buildServerOptions(session);
        _syncControlNotifiers();
        if (first) {
          first = false;
          if (!_subscriptionOnly && _detail == null && !_awaitingDetail) {
            unawaited(_loadDetailIfMissing());
          }
          unawaited(_loadAniListRecommendations());
        }
        if (session.pendingUpdate case final update?) {
          _refreshSubscriptions();
          pending = update;
          continue;
        }
        final mirrors = session.pendingEmbeds;
        if (_supportsWebPlayer && !_webUnavailable && mirrors != null) {
          _refreshSubscriptions();
          final embeds = await mirrors.timeout(end - clock.elapsed);
          if (!current()) return;
          _legacyOptions = _buildServerOptions(session, embeds: embeds);
        }
        if (_legacyOptions.isEmpty) _legacyIssue = SourceIssue.unavailable;
        break;
      }
    } catch (error) {
      if (!current()) return;
      _legacyIssue = sourceFailure(error).issue;
    }
    if (!current()) return;
    _legacyPending = false;
    _refreshSubscriptions();
  }

  AnimeDetail? get _queryDetail {
    final detail = _detail;
    if (detail != null) return detail;
    if (_awaitingDetail || _effectiveSlug.isEmpty) return null;
    final previous = widget.initialProgress;
    final title = _session?.enTitle ?? previous?.enTitle ?? '';
    final jp = _session?.jpTitle ?? previous?.jpTitle ?? '';
    if (title.trim().isEmpty && jp.trim().isEmpty) return null;
    return AnimeDetail(
      slug: _effectiveSlug,
      infoUrl: _resolveInfoUrl(),
      enTitle: title,
      jpTitle: jp,
      posterUrl: previous?.posterUrl ?? '',
    );
  }

  void _onLibraryChange() {
    final library = widget.controller.sources;
    if (_libraryRevision == library.revision) return;
    _libraryRevision = library.revision;
    _series.clear();
    for (final memory in _sessions.values) {
      memory.forgetWhere((line) {
        final id = subscriptionId(line);
        return id != null && !library.isEnabled(id);
      });
    }
    final current = _selected?.road;
    if (current != null &&
        (_resolving || !library.isEnabled(current.sourceId))) {
      _pendingResume = _resumePosition();
      _selection.cancel(allowRetry: true);
      _beginMediaChange();
      _resolving = true;
      unawaited(_stopNativePlayback());
    }
    if (!_editingSources && _online) {
      if (_allowSubscriptions && _selection.active == null) {
        _resolveError = null;
        _resolving = true;
      }
      _refreshSubscriptions();
    }
  }

  void _refreshSubscriptions() {
    if (!mounted || !_online) return;
    final library = widget.controller.sources;
    final detail = _queryDetail;
    if (_allowSubscriptions && library.enabledCount > 0 && detail != null) {
      final titles = sourceTitles(detail);
      if (titles.isNotEmpty) {
        final preferred =
            subscriptionId(_resumeOnline?.line) ??
            subscriptionId(_pinned) ??
            subscriptionId(_selection.lastGood);
        _series.search(
          subject: detail.slug,
          titles: titles,
          revision: library.revision,
          fetch: (token) => library.search(
            titles,
            preferredSourceId: preferred,
            subjectKey: detail.slug,
            cancelToken: token,
          ),
        );
      }
    }
    _onSearchResult();
  }

  bool get _waitingSubscriptions =>
      _allowSubscriptions &&
      widget.controller.sources.enabledCount > 0 &&
      (_awaitingDetail || _series.pending);

  bool get _waiting => _legacyPending || _waitingSubscriptions;

  bool get _awaitingPrimary =>
      _legacyPending &&
      (_legacyOptions.isEmpty || _session?.pendingUpdate != null);

  bool _isEnabled(_ServerOption option) {
    if (option.embedUrl != null && _webUnavailable) return false;
    final road = option.road;
    return road == null ||
        (_allowSubscriptions &&
            widget.controller.sources.isEnabled(road.sourceId) &&
            road.episodes.containsKey(_currentEpisodeNumber));
  }

  void _onSearchResult() {
    if (!mounted || !_online) return;
    final episode = _currentEpisodeNumber;
    final options = [
      ?_cacheOption,
      ..._legacyOptions.where((candidate) => candidate.source != null),
      if (_allowSubscriptions)
        for (final road in _series.roadsFor(episode))
          if (widget.controller.sources.isEnabled(road.sourceId))
            _ServerOption(
              resource: subscriptionLine(road),
              line: road.rememberable ? subscriptionLine(road) : null,
              label: [
                road.sourceName,
                if (road.name != road.sourceName) road.name,
              ].where((text) => text.isNotEmpty).join(' · '),
              mode: _PlaybackMode.subscription,
              road: road,
            ),
      ..._legacyOptions.where((candidate) => candidate.source == null),
    ];
    _options = orderSourceOptionsByPreference(
      options,
      _pinned,
      (option) => option.line ?? '',
    );
    _sourceChanged();
    _advance();
  }

  void _advance() {
    _priorityTimer?.cancel();
    if (!mounted ||
        _autoplayPaused ||
        _selection.active != null ||
        _editingSources ||
        (!_inPictureInPicture &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.paused) ||
        _resolveError != null) {
      return;
    }
    final choice = _selection.choose(
      _options,
      preferred: _resumeOnline?.line ?? _pinned,
      // Local copies open directly before search. During online fallback
      // leave them in the picker, but never silently reopen a bad download.
      enabled: (option) => (!_online || !option.local) && _isEnabled(option),
      stillSearching: (line) {
        final id = subscriptionId(line);
        if (id == null) {
          return _awaitingPrimary ||
              _legacyPending && (line == 'ion' || line == 'torch');
        }
        return _waitingSubscriptions &&
            widget.controller.sources.isEnabled(id) &&
            (_awaitingDetail || _series.waitingFor(id));
      },
      awaitDefault:
          _awaitingPrimary ||
          (_waitingSubscriptions &&
              _options.every((option) => option.embedUrl != null)),
    );
    final option = choice.route;
    final wait = choice.wait;
    if (option != null) {
      unawaited(_activateOption(option));
      return;
    }
    if (wait != null) {
      final token = _resolveToken;
      _priorityTimer = Timer(wait, () {
        if (mounted && token == _resolveToken) _advance();
      });
      return;
    }
    if (!_waiting) _stopWithMessage(_emptyReason());
  }

  String _emptyReason() {
    if (!_online && _cacheOption != null) {
      return context.tr(
        '缓存无法播放，可尝试在线线路',
        'Download unavailable. Try an online source.',
      );
    }
    if (_subscriptionOnly && widget.controller.sources.enabledCount == 0) {
      return context.tr('尚未启用订阅源', 'No sources enabled.');
    }
    if (_webUnavailable && !_subscriptionOnly) {
      return context.tr(
        '网页播放器不可用，请检查系统 WebView',
        'Web player unavailable. Check your system WebView.',
      );
    }
    if (_selection.attempted || _options.isNotEmpty) {
      return context.tr('本次线路已尝试完', 'No more sources to try.');
    }
    final issues = [
      ?_legacyIssue,
      ?_series.error,
      for (final batch in _series.batches) ?batch.failure?.issue,
    ];
    if (issues.isNotEmpty && issues.toSet().length == 1) {
      return SourceFailure(issues.first).message(context.appLanguage);
    }
    return context.tr('没有匹配本集的线路', 'No matching source for this episode.');
  }

  void _stopWithMessage(String text) {
    _cancelProbeTimer();
    _setScreenLocked(false);
    _resolving = false;
    _resolveError = text;
    _sourceChanged();
  }

  void _retrySources() {
    unawaited(
      _resolveAndPlay(preservePosition: _resumePosition(), recheck: true),
    );
  }

  bool get _supportsWebPlayer =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  List<_ServerOption> _buildServerOptions(
    WatchSession session, {
    Map<String, String>? embeds,
  }) {
    final out = <_ServerOption>[];

    for (var i = 0; i < session.nativeSources.length; i++) {
      final src = session.nativeSources[i];
      final label = _compactServerLabel(src.name, i);
      final stable = nativeLine(session.nativeSources, i);
      out.add(
        _ServerOption(
          resource: stable ?? 'native_resource_$i',
          line: stable,
          label: label,
          mode: _PlaybackMode.nativeHls,
          source: src,
        ),
      );
    }

    if (_supportsWebPlayer) {
      final urls = webPlaybackPages(session, embeds: embeds);
      if (urls['main'] case final webUrl?) {
        out.add(
          _ServerOption(
            resource: 'web',
            line: 'web',
            label: 'Web',
            mode: _PlaybackMode.webView,
            embedUrl: webUrl,
          ),
        );
      }

      final backupUrl = urls['backup'];
      if (backupUrl != null && backupUrl.isNotEmpty) {
        out.add(
          _ServerOption(
            resource: 'ion',
            line: 'ion',
            label: 'Ion',
            mode: _PlaybackMode.sniffer,
            embedUrl: backupUrl,
          ),
        );
      }

      final secondUrl = urls['second'];
      if (secondUrl != null && secondUrl.isNotEmpty) {
        out.add(
          _ServerOption(
            resource: 'torch',
            line: 'torch',
            label: 'Torch',
            mode: _PlaybackMode.sniffer,
            embedUrl: secondUrl,
          ),
        );
      }
    }

    return out;
  }

  String _compactServerLabel(String rawName, int index) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) {
      return (context.isChinese ? '线路 ${index + 1}' : 'Source ${index + 1}');
    }
    final numMatch = RegExp(r'(\d+)').firstMatch(trimmed);
    if (trimmed.toLowerCase().contains('server') && numMatch != null) {
      return 'Server ${numMatch.group(1)}';
    }
    return trimmed;
  }

  String _modeDescription(_PlaybackMode mode) {
    switch (mode) {
      case _PlaybackMode.localFile:
        return context.tr('本地离线播放', 'Offline playback');
      case _PlaybackMode.nativeHls:
        return context.tr('原生 HLS 直连', 'Direct HLS');
      case _PlaybackMode.subscription:
        return context.tr('订阅源', 'Subscription');
      case _PlaybackMode.sniffer:
        return context.tr('WebView 嗅探', 'WebView stream');
      case _PlaybackMode.webView:
        return context.tr('网页兜底', 'Web player');
    }
  }

  Future<void> _activateOption(
    _ServerOption option, {
    bool manual = false,
  }) async {
    if (!mounted || _editingSources || !_isEnabled(option)) return;
    if (manual) _persistProgressNow();
    final resume = _resumePosition();
    final switching = _selection.attempted;
    final attempt = _selection.start(option, manual: manual);
    if (attempt == null) return;
    _resumeOnline = null;
    _switchingLine = switching;
    if (manual) _allowPlayback();
    final generation = _beginMediaChange();
    _pendingResume = resume;
    _position = Duration.zero;
    _duration = Duration.zero;
    _altOriginIndex = 0;
    _sniffedM3u8 = null;
    _resolveError = null;
    _resolving = true;
    _sourceChanged();

    try {
      if (manual) unawaited(_stopNativePlayback());
      switch (option.mode) {
        case _PlaybackMode.localFile:
          await _openLocalCachedTask(option.cachedTask!, generation);
        case _PlaybackMode.nativeHls:
          await _openNativeSource(option.source!, generation);
        case _PlaybackMode.subscription:
          final token = _resolvingRoad = CancelToken();
          final media = await widget.controller.sources.resolveForPlayback(
            option.road!,
            _currentEpisodeNumber,
            cancelToken: token,
            inspectPage: _supportsWebPlayer && !_webUnavailable
                ? (page, agent, cancel) => probeSubscriptionPage(
                    page,
                    agent,
                    cancel,
                    onView: (view) {
                      if (_isCurrentMedia(generation)) {
                        _bgSnifferController = view;
                        _sourceChanged();
                      }
                    },
                  )
                : null,
          );
          if (!_isCurrentMedia(generation) ||
              !_isEnabled(option) ||
              !_selection.isCurrent(attempt)) {
            return;
          }
          _timings.source = media;
          final local = await widget._gateway(
            media,
            token,
            (issue, {required startup}) {
              if (!_isCurrentMedia(generation) || token.isCancelled) return;
              _gatewayIssue = (issue: issue, startup: startup);
              _checkGatewayStartup(generation);
            },
            filterAds: _skipSettings.value.filterAds,
            onTimeline: _timings.playlist,
          );
          if (!_isCurrentMedia(generation) ||
              !_isEnabled(option) ||
              !_selection.isCurrent(attempt)) {
            return;
          }
          if (local.scheme != 'http' ||
              local.host != '127.0.0.1' ||
              local.userInfo.isNotEmpty ||
              !local.hasPort) {
            throw const SourceFailure(SourceIssue.blocked);
          }
          // Never pass the upstream address or its headers to the media engine.
          await _openNativeSource(
            HlsStreamSource(
              id: media.id,
              name: media.name,
              m3u8Url: local.toString(),
              subtitles: media.subtitles,
            ),
            generation,
          );
        case _PlaybackMode.sniffer:
        case _PlaybackMode.webView:
          final url = option.embedUrl!;
          if (!_supportsWebPlayer || !WatchNetwork.allowsPlayerPage(url)) {
            _fail(generation, SourceIssue.blocked);
            return;
          }
          final sniff = option.mode == _PlaybackMode.sniffer;
          await _openWebView(url, generation, autoSwitchOnSniff: sniff);
      }
    } catch (error) {
      if (!_isCurrentMedia(generation)) return;
      if (option.embedUrl != null &&
          (error is MissingPluginException ||
              error is UnsupportedError ||
              error is PlatformException &&
                  error.code.toLowerCase().contains('webview'))) {
        _webUnavailable = true;
        _fail(generation, SourceIssue.blocked);
      } else if (error is SourceFailure) {
        _fail(
          generation,
          error.issue,
          refused: error is EpisodeLookupRefused ? option.road : null,
        );
      } else {
        await _handleNativeFailover(
          generation,
          playbackFailure(error.toString()),
        );
      }
    }
  }

  Future<void> _openLocalCachedTask(
    DownloadTaskRecord task,
    int generation,
  ) async {
    unawaited(_timings.offline(task.localPlaylistPath));
    if (!await _openNativeMedia(Media(task.localPlaylistPath), generation)) {
      return;
    }
    final localSubs = <SubtitleItem>[];
    for (final s in task.subtitles) {
      try {
        final f = File(s.localPath);
        if (f.existsSync()) {
          final vtt = await f.readAsString();
          if (!_isCurrentMedia(generation)) return;
          localSubs.add(
            SubtitleItem(
              label: s.label,
              lang: s.lang,
              url: s.localPath,
              vttData: vtt,
            ),
          );
        }
      } catch (_) {
        if (!_isCurrentMedia(generation)) return;
      }
    }
    await _applyPrimarySubtitle(localSubs, generation);
  }

  Future<void> _openNativeSource(
    HlsStreamSource source,
    int generation, {
    String? overrideUrl,
    Duration probeTimeout = PlaybackWatchdog.initialWait,
  }) async {
    if (!_isCurrentMedia(generation)) return;
    var url = overrideUrl ?? source.m3u8Url;
    // The embedded rendition set belongs to SUB. Keep the direct Dub path
    // (and any non-AniSrc media) free of additional playlist round trips.
    if (_currentAudio == AudioTrack.sub &&
        _selected?.mode == _PlaybackMode.nativeHls) {
      final token = _preparingNative = CancelToken();
      source = await widget.controller.resolver.prepareNative(
        source,
        overrideUrl: overrideUrl,
        cancelToken: token,
      );
      if (!_isCurrentMedia(generation) || token.isCancelled) return;
      _preparingNative = null;
      url = source.m3u8Url;
    }
    if (_selected?.road == null) _timings.source = source;
    final media = Media(url, httpHeaders: source.headers);
    if (!await _openNativeMedia(media, generation, timeout: probeTimeout)) {
      return;
    }
    try {
      await _applyPrimarySubtitle(source.subtitles, generation);
    } catch (_) {
      // A missing cue track should not disqualify a working video stream.
    }
  }

  Future<bool> _openNativeMedia(
    Media media,
    int generation, {
    Duration timeout = PlaybackWatchdog.initialWait,
  }) async {
    if (_stoppingNative case final stop?) await stop;
    if (!_isCurrentMedia(generation)) return false;
    final option = _selected;
    if (option == null) return false;
    final subscription = option.road != null;
    bool current() => _isCurrentMedia(generation) && _isEnabled(option);
    bool configured = false;
    try {
      configured = await _proxy
          .apply(
            _player.platform,
            configured: widget.controller.network.playbackProxy,
            nineAnime: !subscription && !option.local,
            subscription: subscription,
            current: current,
          )
          .timeout(const Duration(seconds: 5));
    } on TimeoutException {
      rethrow;
    } catch (_) {
      // A platform may not have the requested protocol configuration.
    }
    if (!mounted || !current()) return false;
    if (!configured) {
      _releaseSubscription();
      _selection.fail(_selection.active!, SourceIssue.blocked);
      _stopWithMessage(
        subscription
            ? context.tr('此播放器无法安全打开订阅源', 'Cannot safely open this source.')
            : context.tr(
                '无法应用播放代理设置',
                'Could not apply playback proxy settings.',
              ),
      );
      return false;
    }
    _openingGeneration = generation;
    final target = _pendingResume;
    final seconds = option.source?.durationSeconds;
    if (target != null &&
        target.direct &&
        (seconds == null ||
            seconds <= 0 ||
            target.position.inMilliseconds + 4000 < seconds * 1000)) {
      // mpv applies this in on_load, before presenting the first frame.
      // Keep the same headers and decoder, without first seeking from zero.
      _openedAtTarget = true;
    }
    await _player
        .open(
          _openedAtTarget ? media.copyWith(start: target!.position) : media,
          play: true,
        )
        .then((_) async {
          // A slow backend can finish even after a previous stop or timeout.
          // Do not interfere if the user has since chosen another stream.
          if (mounted &&
              (_autoplayPaused || _editingSources) &&
              _selected == null) {
            await _player.stop().catchError((_) {});
          }
        })
        .timeout(const Duration(seconds: 8));
    if (!current()) return false;
    _nativeGeneration = generation;
    _openingGeneration = null;
    _nativeHasPlayed = _nativePlaying = _player.state.playing;
    _webViewActive = false;
    _webFullscreen = false;
    _resolveError = null;
    _resolving = false;
    final check = _openedAtTarget ? _startCheck = Completer<bool>() : null;
    _syncWindow();
    _watchNative(generation, timeout);
    _onDuration(_player.state.duration);
    _sourceChanged();
    await _player.setRate(_playbackRate);
    if (check != null && !await check.future) {
      if (!current() || _autoplayPaused || _editingSources) return false;
      // Seeking from a clamped EOF can strand HLS even after play(). Open
      // the same authorized URI once without an offset. Keep the gateway,
      // subtitles and request headers, and don't resolve or credit a new line.
      _pendingResume = null;
      _openedAtTarget = false;
      _position = _duration = Duration.zero;
      _resolving = true;
      _nativeGeneration = null;
      _errorTimer?.cancel();
      _errorTimer = null;
      _cancelProbeTimer();
      _selection.active?.motion.restart();
      _sourceChanged();
      return _openNativeMedia(media, generation, timeout: timeout);
    }
    return current();
  }

  int _nextSubtitleRequest() {
    _subtitleFetch?.cancel();
    _subtitleFetch = null;
    return ++_subtitleRequest;
  }

  bool get _usesLibraryMedia =>
      _selected?.road != null ||
      _selected?.cachedTask?.fromSubscription == true ||
      (_subscriptionOnly && _selected?.local == true);

  void _onMediaTracks(Tracks tracks, {bool initial = false}) {
    if (!_liveNative ||
        !_tracksReady ||
        !_usesLibraryMedia ||
        !identical(tracks, _player.state.tracks)) {
      return;
    }
    final audio = mediaAudioTracks(tracks);
    if (!listEquals(audio, _mediaAudio)) {
      _mediaAudio = audio;
      final choice = _audioChoice;
      if (choice != null && audio.length > 1) {
        final index = matchingTrack(
          audio.map((t) => (language: t.language, title: t.title)),
          choice,
        );
        if (index >= 0 && audio[index].id != _player.state.track.audio.id) {
          unawaited(_player.setAudioTrack(audio[index]).catchError((_) {}));
        }
      }
      _sourceChanged();
    }
    final sidecars = _availableSubtitles.take(_sidecarCount);
    final text = mediaTextTracks(tracks, sidecars);
    if (listEquals(text, _mediaText)) return;

    final oldIndex = _selectedSubtitleIndex - _sidecarCount;
    final selectedId = oldIndex >= 0 && oldIndex < _mediaText.length
        ? _mediaText[oldIndex].id
        : null;
    _mediaText = text;
    _availableSubtitles = [
      ...sidecars,
      for (final track in text)
        SubtitleItem(
          label: mediaTrackLabel(track.id, track.title, track.language),
          lang: mediaLanguage(track.language),
          url: '',
        ),
    ];
    if (initial) return;
    _subListNotifier.value = List.unmodifiable(_availableSubtitles);
    if (!_subtitlesEnabled || (oldIndex < 0 && _selectedSubtitleIndex >= 0)) {
      return;
    }
    final kept = text.indexWhere((track) => track.id == selectedId);
    if (kept >= 0) {
      _subIndexNotifier.value = _selectedSubtitleIndex = _sidecarCount + kept;
      return;
    }
    unawaited(_choosePrimaryCaption());
  }

  Future<void> _applyPrimarySubtitle(
    List<SubtitleItem> subtitles,
    int generation,
  ) async {
    if (!_isCurrentMedia(generation)) return;
    _nextSubtitleRequest();
    _sidecarCount = subtitles.length;
    _availableSubtitles = List.of(subtitles);
    _tracksReady = true;
    _onMediaTracks(_player.state.tracks, initial: true);
    _subListNotifier.value = List.unmodifiable(_availableSubtitles);
    await _choosePrimaryCaption();
  }

  Future<void> _choosePrimaryCaption() async {
    if (_subtitlesEnabled && _availableSubtitles.isNotEmpty) {
      final choice = _captionChoice;
      if (choice != null) {
        final index = matchingTrack(
          _availableSubtitles.map((t) => (language: t.lang, title: t.label)),
          choice,
        );
        if (index >= 0) return _selectSubtitleTrack(index);
      }
      final index = primaryCaption(
        _availableSubtitles,
        chinese: _usesLibraryMedia && context.isChinese,
      );
      await _selectSubtitleTrack(index);
    } else if (_usesLibraryMedia && _subtitlesEnabled) {
      // Allow mpv to discover in-stream text. Turning sid off while opening
      // would otherwise drop a cue already active at the first frame.
      _nextSubtitleRequest();
      _subIndexNotifier.value = _selectedSubtitleIndex = -1;
    } else {
      await _setCaption(SubtitleTrack.no(), -1, _nextSubtitleRequest());
    }
  }

  Future<void> _setCaption(SubtitleTrack track, int index, int request) async {
    if (!mounted || request != _subtitleRequest) return;
    _subIndexNotifier.value = _selectedSubtitleIndex = index;
    try {
      if (await alreadyShowingCaption(_player, track) ||
          !mounted ||
          request != _subtitleRequest) {
        return;
      }
      await _player.setSubtitleTrack(track);
    } catch (_) {
      if (!mounted || request != _subtitleRequest) return;
      _subIndexNotifier.value = _selectedSubtitleIndex = -1;
    }
  }

  Future<void> _selectSubtitleTrack(int index) async {
    final request = _nextSubtitleRequest();
    bool current() => mounted && request == _subtitleRequest;
    if (index < 0 || index >= _availableSubtitles.length) {
      _subtitlesEnabled = false;
      await _setCaption(SubtitleTrack.no(), -1, request);
      return;
    }

    _subtitlesEnabled = true;
    if (index >= _sidecarCount) {
      await _setCaption(_mediaText[index - _sidecarCount], index, request);
      return;
    }

    _subIndexNotifier.value = _selectedSubtitleIndex = index;
    var target = _availableSubtitles[index];
    var vtt = target.vttData;
    if (vtt == null || vtt.trim().isEmpty) {
      // An imported track must never inherit the 9anime headers or proxy.
      // Offline captions have already been read from the cache directory.
      final road = _selected?.road;
      try {
        if (road != null) {
          final token = _subtitleFetch = CancelToken();
          vtt = await widget.controller.sources.subtitle(
            road.sourceId,
            target.url,
            cancelToken: token,
          );
        } else if (_selected?.local == false) {
          vtt = await target.loadVtt(
            widget.controller.resolver.fetchSubtitleVtt,
          );
        }
      } catch (_) {
        vtt = null;
      }
      if (!current()) return;
      _subtitleFetch = null;
      if (vtt != null && vtt.trim().isNotEmpty || target.prefetched != null) {
        // Drop a failed shared prefetch so an explicit tap can try again.
        target = target.copyWith(vttData: vtt);
        _availableSubtitles[index] = target;
        _subListNotifier.value = List<SubtitleItem>.unmodifiable(
          _availableSubtitles,
        );
      }
    }

    if (!current() || _selectedSubtitleIndex != index) return;
    if (vtt != null && vtt.trim().isNotEmpty) {
      await _setCaption(
        SubtitleTrack.data(vtt, title: target.label, language: target.lang),
        index,
        request,
      );
    } else {
      await _setCaption(SubtitleTrack.no(), -1, request);
      if (mounted && current()) {
        showErrorToast(
          context,
          context.tr(
            '字幕加载失败，可选择其他字幕',
            'Caption unavailable. Try another track.',
          ),
        );
      }
    }
  }

  Widget? _mediaAudioMenu(BuildContext host) {
    if (_mediaAudio.length < 2 || !_liveNative) return null;
    final generation = _mediaGeneration;
    final selected = _player.state.track.audio.id;
    final choices = <String, String>{
      'auto': host.tr('自动', 'Automatic'),
      for (final track in _mediaAudio)
        track.id: mediaTrackLabel(track.id, track.title, track.language),
    };
    final label = host.tr('视频内音轨', 'Audio tracks');
    return Material(
      type: MaterialType.transparency,
      child: PopupMenuButton<String>(
        tooltip: label,
        itemBuilder: (_) => [
          for (final choice in choices.entries)
            CheckedPopupMenuItem<String>(
              value: choice.key,
              checked: choice.key == selected,
              child: Text(
                choice.value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onSelected: (id) async {
          if (!_isCurrentMedia(generation) || !_liveNative) return;
          final track = id == 'auto'
              ? native.AudioTrack.auto()
              : _mediaAudio.where((track) => track.id == id).firstOrNull;
          if (track == null) return;
          try {
            await _player.setAudioTrack(track);
            if (_isCurrentMedia(generation)) {
              _audioChoice = id == 'auto'
                  ? null
                  : (language: track.language, title: track.title);
              _sourceChanged();
            }
          } catch (_) {
            if (mounted && _isCurrentMedia(generation)) {
              showErrorToast(
                context,
                context.tr('切换音轨失败', 'Could not switch audio tracks.'),
              );
            }
          }
        },
        child: ListTile(
          leading: const PrismGlyphBadge(icon: Icons.graphic_eq_rounded),
          title: Text(label),
          subtitle: Text(
            choices[selected] ?? choices['auto']!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.expand_more_rounded),
        ),
      ),
    );
  }

  void _stepPlaybackRate(int direction) {
    final rate = switch (direction) {
      < 0 => _speedSteps.lastWhere(
        (r) => r < _playbackRate,
        orElse: () => _speedSteps.first,
      ),
      > 0 => _speedSteps.firstWhere(
        (r) => r > _playbackRate,
        orElse: () => _speedSteps.last,
      ),
      _ => 1.0,
    };
    if (rate != _playbackRate) unawaited(_setPlaybackRate(rate));
  }

  Future<void> _setPlaybackRate(double rate) async {
    final clamped = rate.clamp(
      LocalShelfStore.minPlaybackRate,
      LocalShelfStore.maxPlaybackRate,
    );
    _playbackRate = clamped;
    _rateNotifier.value = clamped;
    if (_rememberSpeed) {
      unawaited(_persistSpeed());
    }
    await _player.setRate(clamped);
  }

  void _setRememberSpeed(bool value) {
    _rememberSpeed = value;
    unawaited(_persistSpeed(toggle: true));
  }

  Future<void> _persistSpeed({bool toggle = false}) async {
    final remember = _rememberSpeed;
    final rate = _playbackRate;
    final store = widget.controller.store;
    var saved = false;
    try {
      final enabledSaved =
          !toggle || await store.saveRememberPlaybackRate(remember);
      if (rate != _playbackRate || remember != _rememberSpeed) return;
      saved = enabledSaved && (!remember || await store.savePlaybackRate(rate));
    } on PlatformException {
      // The speed change still takes effect in this player.
    }
    if (!mounted || remember != _rememberSpeed || rate != _playbackRate) return;
    if (!saved) {
      showToast(
        context,
        context.tr('倍速设置仅本次有效', 'Speed settings apply to this session only.'),
        tone: ToastTone.warning,
      );
    } else if (toggle) {
      showSuccessToast(
        context,
        remember
            ? context.tr('将记住播放倍速', 'Playback speed will be remembered')
            : context.tr('已关闭倍速记忆', 'Playback speed memory disabled'),
        icon: Icons.speed_rounded,
      );
    }
  }

  // mpv can stay in buffering after a rejected initial request. Defer a
  // replacement while paused. Progress clears the pending error on recovery.
  void _checkGatewayStartup(int generation) {
    final failure = _gatewayIssue;
    if (failure == null ||
        !failure.startup ||
        _selection.active?.motion.started != false ||
        _suspendProbe ||
        (_liveNative && !_player.state.playing)) {
      return;
    }
    _fail(generation, failure.issue);
  }

  // Each new origin must prove it can play. Keep the last position as a seek
  // target, separate from the clock and startup deadline of the new stream.
  int _replaceStream() {
    _persistProgressNow();
    _pendingResume = _resumePosition();
    _position = Duration.zero;
    _duration = Duration.zero;
    _selection.active?.motion.restart();
    _resolving = true;
    final generation = _beginMediaChange();
    _sourceChanged();
    return generation;
  }

  Future<void> _handleNativeFailover(int generation, SourceIssue reason) async {
    if (_autoplayPaused || !_isCurrentMedia(generation)) return;
    final option = _selected;
    if (option == null) return;
    if (option.road != null && reason != SourceIssue.timeout) {
      reason = _gatewayIssue?.issue ?? reason;
    }
    final src = option.source;
    if (src != null &&
        reason != SourceIssue.offline &&
        reason != SourceIssue.limited &&
        reason != SourceIssue.verification &&
        reason != SourceIssue.cancelled) {
      final altUrl = src.alternateUrl(_altOriginIndex);
      if (altUrl != null) {
        _altOriginIndex++;
        _switchingLine = true;
        final next = _replaceStream();
        try {
          await _openNativeSource(
            src,
            next,
            overrideUrl: altUrl,
            probeTimeout: PlaybackWatchdog.alternateWait,
          );
        } catch (error) {
          if (!_isCurrentMedia(next)) return;
          await _handleNativeFailover(
            next,
            error is SourceFailure
                ? error.issue
                : playbackFailure(error.toString()),
          );
        }
        return;
      }
    }
    _fail(generation, reason);
  }

  void _fail(int generation, SourceIssue issue, {SourceRoad? refused}) {
    if (_autoplayPaused || !_isCurrentMedia(generation)) return;
    final active = _selection.active;
    if (active == null) return;
    _persistProgressNow();
    _pendingResume = _resumePosition();
    final episode = _currentEpisodeNumber;
    final sameRequest = refused == null
        ? const <_ServerOption>[]
        : _options.where((option) {
            final road = option.road;
            return road != null &&
                road.sourceId == refused.sourceId &&
                road.episodes[episode] == refused.episodes[episode];
          });
    if (!_selection.fail(active, issue, sameRequest: sameRequest)) return;
    _beginMediaChange();
    _resolving = true;
    _sourceChanged();
    unawaited(_stopNativePlayback());
    if (issue == SourceIssue.offline || issue == SourceIssue.cancelled) {
      _stopWithMessage(SourceFailure(issue).message(context.appLanguage));
      return;
    }
    _advance();
  }

  Future<void> _openWebView(
    String url,
    int generation, {
    required bool autoSwitchOnSniff,
  }) async {
    if (!_supportsWebPlayer || !_isCurrentMedia(generation)) return;
    _setScreenLocked(false);
    if (!await _webTransition.waitUntilInline() ||
        !_isCurrentMedia(generation)) {
      return;
    }
    if (_stoppingNative case final stop?) await stop;

    if (!_isCurrentMedia(generation)) return;
    final controller = Platform.isIOS || Platform.isMacOS
        ? WebViewController.fromPlatformCreationParams(
            WebKitWebViewControllerCreationParams(
              allowsInlineMediaPlayback: true,
              mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
            ),
          )
        : WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setUserAgent(StreamResolver.mobileUserAgent);
    if (!Platform.isMacOS) await controller.setBackgroundColor(Colors.black);
    final android = controller.platform is AndroidWebViewController;
    bool current() =>
        _isCurrentMedia(generation) && identical(_webController, controller);
    await controller.addJavaScriptChannel(
      'ShioriSniffer',
      onMessageReceived: (message) {
        if (!current()) return;
        if (android && message.message == webFullscreenMessage) {
          if (_webViewActive) {
            unawaited(_onWebFullscreenTap(controller, generation));
          }
          return;
        }
        final candidate = StreamResolver.webMediaUrl(
          message.message,
          previous: _sniffedM3u8,
          sources: _session?.nativeSources ?? const [],
        );
        if (candidate == null || _sniffedM3u8 == candidate) return;
        setState(() => _sniffedM3u8 = candidate);
        if (autoSwitchOnSniff &&
            !_autoplayPaused &&
            !_editingSources &&
            _webViewActive) {
          unawaited(_openSniffedNative(candidate, referer: url));
        }
      },
    );
    void injectSniffer({required bool loading}) {
      if (current()) {
        if (_webPageLoading != loading) {
          _webPageLoading = loading;
          if (_webViewActive) _sourceChanged();
        }
        final script = android
            ? installWebFullscreen +
                  syncWebFullscreen(_webFullscreen) +
                  _snifferScript
            : _snifferScript;
        final target = _pendingResume;
        final restore = target == null
            ? ''
            : resumeWebPlayback(target.position);
        unawaited(
          controller.runJavaScript(restore + script).catchError((_) {}),
        );
      }
    }

    await controller.setNavigationDelegate(
      NavigationDelegate(
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && current()) {
            _fail(generation, playbackFailure(error.description));
          }
        },
        onNavigationRequest: (request) =>
            request.url == 'about:blank' ||
                _isCurrentMedia(generation) &&
                    WatchNetwork.allowsPlayerPage(request.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageStarted: (_) => injectSniffer(loading: true),
        onPageFinished: (_) => injectSniffer(loading: false),
      ),
    );
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      try {
        await platform.setMediaPlaybackRequiresUserGesture(false);
        await platform.setCustomWidgetCallbacks(
          onShowCustomWidget:
              (Widget customWidget, OnHideCustomWidgetCallback onHideCallback) {
                if (!current() || _webCustomHideCallback != null) {
                  onHideCallback();
                  return;
                }
                setState(() {
                  _webCustomFullscreenView = customWidget;
                  _webCustomHideCallback = onHideCallback;
                  _webFullscreen = true;
                });
                unawaited(_applyWebFullscreenChrome(true));
              },
          onHideCustomWidget: () {
            if (!current() || _webCustomHideCallback == null) return;
            _setWebFullscreen(false, fromBrowser: true);
          },
        );
      } catch (_) {}
    }

    if (!_isCurrentMedia(generation)) return;
    // The page can already play while loadRequest or the inline transition
    // is pending. Make it reachable for cancellation before dispatch.
    _webController = controller;
    _webPageLoading = true;
    await controller
        .loadRequest(
          Uri.parse(url),
          headers: const {
            'Referer': 'https://9anime.ms/',
            'User-Agent': StreamResolver.mobileUserAgent,
          },
        )
        .timeout(PlaybackWatchdog.webWait);

    if (!_isCurrentMedia(generation) ||
        !await _webTransition.waitUntilInline() ||
        !_isCurrentMedia(generation)) {
      return;
    }
    setState(() {
      _webViewGlobalKey = GlobalKey();
      _webCustomFullscreenView = null;
      _webCustomHideCallback = null;
      _deviceControls.reset();
      _webViewActive = true;
      _resolving = false;
      _resolveError = null;
    });
    _sourceRevision.value++;
    _observeWebVideo(controller, generation);
    final candidate = _sniffedM3u8;
    if (autoSwitchOnSniff && candidate != null) {
      unawaited(_openSniffedNative(candidate, referer: url));
    }
  }

  /// Only for the existing, allowlisted 9anime embeds. A rule subscription
  /// never enters this WebView or gets a JavaScript bridge. Observe real video
  /// motion where accessible without treating page load as playback success.
  void _observeWebVideo(WebViewController controller, int generation) {
    bool busy = false;
    final sniff = _selected?.mode == _PlaybackMode.sniffer;
    _webClock?.cancel();
    final probe = _probe = PlaybackWatchdog(
      now: _selection.elapsed,
      startup: sniff ? PlaybackWatchdog.initialWait : PlaybackWatchdog.webWait,
    );
    bool current() =>
        _isCurrentMedia(generation) &&
        _webViewActive &&
        identical(_webController, controller);
    _webClock = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (!current()) {
        timer.cancel();
        return;
      }
      // Slow analytics, ads or nested frames must not cover usable controls.
      if (_webPageLoading && timer.tick >= PlaybackWatchdog.webWait.inSeconds) {
        _webPageLoading = false;
        _sourceChanged();
      }
      if (busy || _editingSources) return;
      busy = true;
      final wasPaused = _autoplayPaused;
      var raw = '';
      try {
        final value = await controller
            .runJavaScriptReturningResult(webVideoProbe)
            .timeout(const Duration(seconds: 2));
        raw = value.toString().replaceAll('"', '');
      } catch (_) {
        // A document can be loading or unresponsive. Keep a finite deadline.
      } finally {
        busy = false;
      }
      if (!current()) return;
      final sample = WebVideoSample.parse(raw);
      if (wasPaused && sample != null && sample.playing && !sample.seeking) {
        _allowPlayback();
      }
      if (_suspendProbe ||
          // Do not interrupt an opaque player that may be actively playing.
          (!sniff && raw == 'frame')) {
        probe.suspend();
        return;
      }
      if (sample != null) {
        if (sample.failed) {
          _fail(generation, SourceIssue.unavailable);
          return;
        }
        if (_webPageLoading && sample.hasFrame) {
          _webPageLoading = false;
          _sourceChanged();
        }
        if (sample.hasFrame) {
          if (!sample.seeking) _observeResume(sample.position);
          _position = sample.position;
          _duration = sample.duration;
          _observeMotion(
            position: _position,
            playing: sample.playing,
            buffering: sample.buffering,
            rate: sample.rate,
          );
          if (sample.ended && _atEnd) {
            probe.suspend();
            _onCompleted();
            return;
          }
        }
        if (sample.userPaused) {
          probe.suspend();
          return;
        }
      }
      if (probe.stalled(
        now: _selection.elapsed,
        position: sample?.position ?? Duration.zero,
        buffer: sample?.buffer ?? Duration.zero,
        hasVideo: sample?.hasFrame ?? false,
        playing: sample?.playing ?? true,
        buffering: sample?.buffering ?? false,
        started: _selection.active?.motion.started ?? false,
      )) {
        _fail(generation, SourceIssue.timeout);
      }
    });
  }

  Future<void> _openSniffedNative(
    String m3u8Url, {
    required String referer,
  }) async {
    if (_selected?.mode == _PlaybackMode.webView) {
      // An explicit return to a known origin keeps its captions, alternate
      // hosts and line identity, instead of crediting Web for native playback.
      for (final option in _legacyOptions) {
        final source = option.source;
        if (source != null && source.hasPlaylist(m3u8Url)) {
          await _activateOption(
            _ServerOption(
              resource: option.resource,
              line: option.line,
              mode: option.mode,
              label: option.label,
              source: source.withPlaylist(m3u8Url),
            ),
            manual: true,
          );
          return;
        }
      }
    }
    final uri = Uri.tryParse(referer);
    final origin = uri != null && uri.hasScheme && uri.host.isNotEmpty
        ? '${uri.scheme}://${uri.host}'
        : 'https://9anime.ms';
    final sniffedSource = HlsStreamSource(
      id: 'sniffed',
      name: 'Native',
      m3u8Url: m3u8Url,
      headers: {
        'Origin': origin,
        'Referer': '$origin/',
        'User-Agent': StreamResolver.mobileUserAgent,
      },
    );
    _allowPlayback();
    final generation = _replaceStream();
    try {
      await _openNativeSource(sniffedSource, generation);
    } catch (error) {
      if (!_isCurrentMedia(generation)) return;
      _fail(generation, playbackFailure(error.toString()));
    }
  }

  Future<void> _applyWebFullscreenChrome(bool fullscreen) async {
    if (!Platform.isAndroid) return;
    try {
      await Future.wait([
        SystemChrome.setPreferredOrientations(
          fullscreen
              ? const [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]
              // Restore the activity's original, system-controlled policy.
              // FULL_USER can leave a portrait-locked phone in landscape.
              : const <DeviceOrientation>[],
        ),
        fullscreen
            ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky)
            : SystemChrome.setEnabledSystemUIMode(
                SystemUiMode.manual,
                overlays: SystemUiOverlay.values,
              ),
      ]);
      if (!fullscreen && !_webFullscreen) await _restoreEdgeToEdge();
    } on PlatformException {
      // Android may reject an orientation change while leaving the player.
    } on MissingPluginException {
      // The activity can already be detached.
    }
  }

  Future<void> _restoreEdgeToEdge() async {
    if (!Platform.isAndroid || _webFullscreen) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } on PlatformException {
      // The manual restore already showed both bars on older Android versions.
    } on MissingPluginException {
      // The activity has detached.
    }
  }

  /// Gently recovers an HTML5 `<video>` element if Android WebView surface
  /// resize / orientation change paused or froze its MediaCodec output surface.
  /// Only acts when the video was actively playing right before toggling.
  void _recoverWebVideoAfterResize() {
    final ctrl = _webController;
    if (ctrl == null || !_webViewActive) return;
    final generation = _mediaGeneration;
    final active = _webFullscreen;
    Future<void>.delayed(const Duration(milliseconds: 340), () {
      if (!_isCurrentMedia(generation) ||
          active != _webFullscreen ||
          _autoplayPaused ||
          _webController != ctrl ||
          !_webViewActive) {
        return;
      }
      ctrl
          .runJavaScript(r'''
(function() {
  try {
    var v = document.querySelector('video');
    if (!v || v.ended) return;
    if (window.__shioriWasPlaying) {
      var prevTime = v.currentTime || 0;
      if (v.paused) {
        var p = v.play();
        if (p && p.catch) p.catch(function(){});
      }
      setTimeout(function() {
        try {
          if (!v || v.ended || !window.__shioriWasPlaying) return;
          if (v.paused) {
            var p2 = v.play();
            if (p2 && p2.catch) p2.catch(function(){});
          } else if (v.readyState >= 2 && Math.abs((v.currentTime || 0) - prevTime) < 0.01) {
            v.currentTime = prevTime + 0.001;
          }
        } catch (_) {}
      }, 650);
    }
  } catch (_) {}
})();
''')
          .catchError((_) {});
    });
  }

  Future<void> _onWebFullscreenTap(
    WebViewController controller,
    int generation,
  ) async {
    try {
      final tapped = await controller
          .runJavaScriptReturningResult(takeWebFullscreen)
          .timeout(const Duration(seconds: 2));
      if (tapped == true &&
          _isCurrentMedia(generation) &&
          identical(_webController, controller) &&
          _webViewActive &&
          _webCustomHideCallback == null) {
        _setWebFullscreen(!_webFullscreen);
      }
    } catch (_) {
      // The document can be replaced while the channel message is in flight.
    }
  }

  void _setWebFullscreen(bool active, {bool fromBrowser = false}) {
    final controller = _webController;
    if (controller == null || _webFullscreen == active) return;
    final hide = _webCustomHideCallback;
    unawaited(
      controller
          .runJavaScript(rememberWebPlayback + syncWebFullscreen(active))
          .catchError((_) {}),
    );
    setState(() {
      _webCustomFullscreenView = null;
      _webCustomHideCallback = null;
      _webFullscreen = active;
    });
    if (!fromBrowser) hide?.call();
    unawaited(_applyWebFullscreenChrome(active));
    _recoverWebVideoAfterResize();
  }

  void _switchAudio(AudioTrack track) {
    if (_subscriptionOnly || track == _currentAudio) return;
    _audioChoice = null;
    final resumePos = _resumePosition();
    _persistProgressNow();
    _selection.cancel();
    if (track == AudioTrack.dub && _series.pending) _series.clear();
    setState(() => _currentAudio = track);
    widget.controller.setPreferredAudio(track);
    _resolveAndPlay(preservePosition: resumePos);
  }

  void _switchEpisode(String watchUrl) {
    if (watchUrl.isEmpty || watchUrl == _currentWatchUrl) return;
    _persistProgressNow();
    setState(() {
      // A cached episode may open without a new resolved session. Drop the
      // previous ID before looking up the local cache or syncing progress.
      _session = null;
      if (_detail == null) _aniListMatch.clear();
      _localEpisodeNumber = null;
      _currentWatchUrl = watchUrl;
      _episodeHasPlayed = false;
      _pendingResume = null;
      _audioChoice = _captionChoice = null;
      _nextSyncAttempt = null;
      _bangumiMisses.clear();
    });
    _resolveAndPlay(preservePosition: null);
  }

  void _updateTimings() {
    if (!_liveNative) return;
    _timings.update(
      settings: _skipSettings.value,
      duration: _duration,
      player: _player.platform,
      index: widget.controller.catalog.index,
      episode: _currentEpisodeNumber,
      mal: _detail?.malId,
      bangumi: bangumiIdFromSlug(_effectiveSlug),
      aniList: _session?.anilistId ?? _detail?.anilistId,
      local: _selected?.local == true,
    );
  }

  bool get _canShowSections =>
      _liveNative &&
      _duration > Duration.zero &&
      !_resolving &&
      !_suspendProbe &&
      !_screenLocked.value &&
      !_showPlayerInfo.value &&
      !_swipeSeek.visible.value &&
      _videoRoute?.isCurrent == true &&
      _startCheck == null &&
      _pendingResume == null;

  void _sampleSections() {
    final state = _player.state;
    final target = _skips.sample(
      now: _selection.elapsed,
      position: _position,
      playing: state.playing && !state.buffering && !state.completed,
      visible: _canShowSections,
      rate: state.rate,
    );
    if (target != null) _seekTo(target, section: true);
  }

  void _activateSection() {
    if (!_canShowSections) return;
    final target = _skips.activate(_position);
    if (target != null) _seekTo(target, section: true);
  }

  Future<void> _changeSkipSettings(SkipSettings next) async {
    if (!mounted) return;
    final previous = _skipSettings.value;
    _skipSettings.value = next;
    _updateTimings();
    try {
      if (await widget.controller.store.saveSkipSettings(next)) {
        if (!mounted || _skipSettings.value != next) return;
        // Repeated taps on the seconds stepper already give immediate feedback.
        final message = _skipChangeMessage(previous, next);
        if (message != null) {
          showSuccessToast(context, message, icon: Icons.fast_forward_rounded);
        }
        return;
      }
    } on PlatformException {
      // The active player can keep using a session-only choice.
    }
    if (mounted && _skipSettings.value == next) {
      showToast(
        context,
        context.tr('跳过设置仅本次有效', 'Skip settings apply to this session only.'),
        tone: ToastTone.warning,
      );
    }
  }

  String? _skipChangeMessage(SkipSettings before, SkipSettings next) {
    if (next.songs != before.songs) {
      return switch (next.songs) {
        SkipMode.off => context.tr(
          '已关闭片头片尾跳过',
          'Intro and ending skips disabled',
        ),
        SkipMode.prompt => context.tr(
          '片头片尾将提示跳过',
          'Skip prompts for intros and endings enabled',
        ),
        SkipMode.automatic => context.tr(
          '已开启片头片尾自动跳过',
          'Automatic intro and ending skips enabled',
        ),
      };
    }
    if (next.filterAds != before.filterAds) {
      return next.filterAds
          ? context.tr(
              '下次播放时将过滤 HLS 广告',
              'HLS ad filtering starts with the next stream',
            )
          : context.tr(
              '下次播放时不再过滤 HLS 广告',
              'HLS ad filtering stops with the next stream',
            );
    }
    if (next.community != before.community) {
      return next.community
          ? context.tr('已开启社区时间点', 'Community timings enabled')
          : context.tr('已关闭社区时间点', 'Community timings disabled');
    }
    return null;
  }

  void _seekBy(int deltaSeconds, {bool quick = false}) {
    if (_webViewActive) return;
    final target = _position + Duration(seconds: deltaSeconds);
    if (target.isNegative) return _seekTo(Duration.zero);
    final end = _duration > Duration.zero && target > _duration
        ? _duration
        : target;
    _seekTo(end, forward: quick ? (end - _position).inSeconds : null);
  }

  void _seekTo(Duration target, {bool section = false, int? forward}) {
    if (!_liveNative || _startCheck != null) return;
    if (!section) _skips.manualSeek(forwardSeconds: forward);
    // The first clock from a new mirror may still be outstanding. An
    // explicit choice must supersede automatic resume, even back to zero.
    _pendingResume = null;
    _selection.active?.motion.interrupt();
    _probe?.suspend();
    _errorTimer?.cancel();
    _errorTimer = null;
    final generation = _mediaGeneration;
    unawaited(
      _player.seek(target).catchError((_) {
        if (mounted && _isCurrentMedia(generation) && _liveNative) {
          if (section || forward != null) _skips.seekFailed();
          showErrorToast(
            context,
            context.tr('暂时无法跳转到此处', 'Could not seek to this position.'),
          );
        }
      }),
    );
  }

  ({IconData icon, String title, String? detail}) _loadingStatus(
    BuildContext host,
  ) {
    final line = _selected;
    if (line == null) {
      return (
        icon: Icons.radar_rounded,
        title: host.tr('正在查找片源', 'Finding sources'),
        detail: _waitingSubscriptions
            ? '${_series.answered} / ${widget.controller.sources.enabledCount}'
            : null,
      );
    }
    final (icon, title) = switch (line.mode) {
      _PlaybackMode.localFile => (
        Icons.offline_pin_rounded,
        host.tr('正在打开缓存', 'Opening download'),
      ),
      _ when _bgSnifferController != null => (
        Icons.travel_explore_rounded,
        host.tr('正在检测片源', 'Checking source'),
      ),
      _ when _switchingLine => (
        Icons.swap_horiz_rounded,
        host.tr('正在切换线路', 'Switching source'),
      ),
      _PlaybackMode.webView || _PlaybackMode.sniffer => (
        Icons.public_rounded,
        host.tr('正在加载播放页', 'Loading player'),
      ),
      _ => (Icons.link_rounded, host.tr('正在连接', 'Connecting')),
    };
    return (icon: icon, title: title, detail: line.local ? null : line.label);
  }

  String _pickerStatus(BuildContext host) {
    if (_resolveError != null) return _resolveError!;
    final current = _selected;
    if (_autoplayPaused && current == null) {
      return _pauseReason == _PauseReason.sleepTimer
          ? host.tr('已定时暂停', 'Paused by sleep timer')
          : host.tr('已暂停', 'Paused');
    }
    if (_resolving || _webPageLoading || current == null) {
      final loading = _loadingStatus(host);
      final detail = loading.detail;
      return detail == null ? loading.title : '${loading.title} · $detail';
    }
    final preferred = _pinned;
    if (preferred != null &&
        _options.any(
          (option) =>
              option.line == preferred &&
              _selection.failure(option) != null &&
              current.line != preferred,
        )) {
      return host.tr(
        '本番偏好暂不可用，当前使用 ${current.label}',
        'Preferred source unavailable. Using ${current.label}.',
      );
    }
    return host.tr('当前使用 ${current.label}', 'Using ${current.label}');
  }

  Future<void> _pin(String? line) async {
    final slug = _effectiveSlug;
    if (slug.isEmpty) return;
    try {
      if (line == null) {
        await widget.controller.clearPreferredSource(slug);
      } else {
        await widget.controller.setPreferredSource(slug, line);
      }
    } catch (_) {
      if (mounted) {
        showErrorToast(
          context,
          context.tr('无法保存线路偏好', 'Could not save your preference.'),
        );
      }
    }
    if (mounted) _sourceChanged();
  }

  Future<void> _openServerSheet([BuildContext? host]) async {
    final token = _resolveToken;
    final action = await showModalBottomSheet<VoidCallback>(
      context: host ?? context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxWidth: 620,
        maxHeight: MediaQuery.sizeOf(host ?? context).height * .87,
      ),
      builder: (sheet) => ValueListenableBuilder(
        valueListenable: _sourceRevision,
        builder: (_, _, _) {
          if (!mounted || token != _resolveToken) {
            return TextButton(
              onPressed: () => Navigator.pop(sheet),
              child: Text(sheet.tr('已切换剧集，关闭', 'Episode changed. Close')),
            );
          }
          void close(VoidCallback next) => Navigator.pop(sheet, next);
          final detail = _queryDetail;
          final library = widget.controller.sources;
          final pinned = _pinned;
          final episode = _currentEpisodeNumber;
          final problems = [
            if (_legacyIssue != null)
              '9anime · ${SourceFailure(_legacyIssue!).message(sheet.appLanguage)}',
            if (_series.error != null && _allowSubscriptions)
              SourceFailure(_series.error!).message(sheet.appLanguage),
            if (_allowSubscriptions && _online)
              for (final batch in _series.batches)
                if (!batch.roads.any(
                  (road) => road.episodes.containsKey(episode),
                ))
                  '${batch.sourceName} · ${batch.failure?.message(sheet.appLanguage) ?? sheet.tr("未收录本集", "Episode not listed")}',
          ];
          return PlayerSourcePicker(
            status: _pickerStatus(sheet),
            pending: _waiting || _resolving,
            autoNext: _autoNext,
            audioTracks: _mediaAudioMenu(sheet),
            onAutoNext: _setAutoNext,
            onRecheck: () => close(() => _confirmRecheck(host ?? context)),
            onOnline: !_online && _cacheOption != null
                ? () => close(() {
                    _resolveError = null;
                    _resolving = _selection.active == null;
                    unawaited(_searchOnline(token));
                  })
                : null,
            onClearPin: pinned == null ? null : () => _pin(null),
            onManage: !_allowSubscriptions
                ? null
                : () => close(() => _editSources()),
            onMatch:
                !_allowSubscriptions ||
                    detail == null ||
                    library.enabledCount == 0
                ? null
                : () => close(() => _editSources(match: detail)),
            onTrySub:
                !_subscriptionOnly &&
                    _currentAudio == AudioTrack.dub &&
                    _resolveError != null
                ? () => close(() => _switchAudio(AudioTrack.sub))
                : null,
            problems: problems,
            items: [
              for (final option in _options)
                if (_isEnabled(option)) _sourceItem(sheet, option, close),
            ],
          );
        },
      ),
    );
    if (action != null && mounted && token == _resolveToken) action();
  }

  PlayerSourceItem _sourceItem(
    BuildContext sheet,
    _ServerOption option,
    ValueChanged<VoidCallback> close,
  ) {
    final line = option.line;
    final pinned = line != null && line == _pinned;
    final active = _selected?.resource == option.resource;
    final issue = _selection.failure(option);
    final road = option.road;
    final page = road == null || issue == null
        ? null
        : widget.controller.sources.pageFor(road, _currentEpisodeNumber);
    final description = [
      if (pinned) sheet.tr('本番偏好', 'Preferred'),
      if (active) sheet.tr('当前线路', 'Current'),
      if (!active && line != null && _selection.lastGood == line)
        sheet.tr('上次可用', 'Last played'),
      if (!active && issue != null)
        SourceFailure(issue).message(sheet.appLanguage)
      else if (road != null)
        road.title
      else
        _modeDescription(option.mode),
      if (page != null) page.host,
    ].join(' · ');
    return PlayerSourceItem(
      label: option.label,
      description: description,
      icon: switch (option.mode) {
        _PlaybackMode.localFile => Icons.offline_pin_rounded,
        _PlaybackMode.nativeHls => Icons.hd_rounded,
        _PlaybackMode.subscription => Icons.dns_rounded,
        _PlaybackMode.sniffer => Icons.radar_rounded,
        _PlaybackMode.webView => Icons.public_rounded,
      },
      pinned: pinned,
      active: active,
      failed: issue != null,
      onPlay: () => close(() => _activateOption(option, manual: true)),
      onPin: line == null || _effectiveSlug.isEmpty
          ? null
          : () => _pin(pinned ? null : line),
      onPage: page == null ? null : () => close(() => _openSourcePage(page)),
    );
  }

  Future<void> _openSourcePage(Uri uri) async {
    await _pauseForNavigation();
    if (!mounted) return;
    await ShioriShare.openWithFeedback(context, uri.toString());
  }

  Future<void> _confirmRecheck(BuildContext host) async {
    final token = _resolveToken;
    if (_selection.active != null) {
      final accepted = await showDialog<bool>(
        context: host,
        builder: (dialog) => AlertDialog(
          title: Text(dialog.tr('重新检测线路？', 'Recheck sources?')),
          content: Text(
            dialog.tr(
              '将清除本次临时失败记录并重新选源，已固定的线路保持不变。',
              'Clear temporary failures and restart this episode at your position. Your preference stays pinned.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(dialog.tr('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(dialog.tr('重新检测', 'Recheck')),
            ),
          ],
        ),
      );
      if (accepted != true) return;
    }
    if (mounted && token == _resolveToken) _retrySources();
  }

  Future<void> _editSources({AnimeDetail? match}) async {
    final token = _resolveToken;
    final revision = _libraryRevision;
    final wasPlaying = _liveNative && _player.state.playing;
    final wasPaused = _liveNative && !_player.state.playing;
    _editingSources = true;
    await _pauseForNavigation();
    if (!mounted || !await _webTransition.waitUntilInline() || !mounted) {
      _editingSources = false;
      if (mounted) _advance();
      return;
    }
    final controller = widget.controller;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => match == null
            ? SourceSettingsScreen(
                library: controller.sources,
                legacyRules: controller.rules,
              )
            : SourceMatchScreen(
                library: controller.sources,
                titles: sourceTitles(match),
                subjectKey: match.slug,
              ),
      ),
    );
    _editingSources = false;
    if (!mounted || token != _resolveToken) return;
    if (_online && _libraryRevision != revision) {
      if (match != null && _selected?.road != null) {
        _pendingResume = _resumePosition();
        _selection.cancel(allowRetry: true);
        _beginMediaChange();
      }
      if (_selection.active == null) {
        _resolveError = null;
        _resolving = true;
        if (wasPaused || _autoplayPaused) {
          // Changing or disabling the paused source must not start another.
          await _pausePlayback(_pauseReason ?? _PauseReason.navigation);
          return;
        }
      }
      _refreshSubscriptions();
    } else {
      _advance();
    }
    if (wasPlaying &&
        !_autoplayPaused &&
        _liveNative &&
        !_player.state.completed) {
      await _player.play();
    }
  }

  // ── Shared Cinema HUD Buttons for media_kit_video ──────────────────────────

  Future<void> _editCaptions(BuildContext host) async {
    if (!mounted || !host.mounted) return;
    await showNouveauGlassBottomSheet<void>(
      context: host,
      title: host.tr('字幕样式', 'Caption style'),
      titleIcon: Icons.text_fields_rounded,
      child: CaptionControls(style: _captionStyle),
    );
    if (!mounted) return;
    final style = _captionStyle.value;
    try {
      await widget.controller.store.saveCaptionStyle(
        size: style.size.name,
        systemFont: style.systemFont,
        backdrop: style.backdrop,
      );
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          context.tr('字幕样式仅在本次播放生效', 'Style applied to this playback only.'),
        );
      }
    }
  }

  bool get _hasFrame =>
      !_webViewActive &&
      !_resolving &&
      _nativeGeneration == _mediaGeneration &&
      _resolveError == null &&
      (_player.state.width ?? 0) > 1 &&
      (_player.state.height ?? 0) > 1;

  Future<void> _enterSmallWindow(BuildContext host) async {
    _setScreenLocked(false);
    if (!_hasFrame || _capturing) {
      showToast(context, host.tr('请等视频画面出现', 'Wait for a video frame.'));
      return;
    }
    final state = _player.state;
    final ok = await _window.enter(
      aspect: state.width! / state.height!,
      source: _sourceHint(host),
      playing: state.playing,
      chinese: host.isChinese,
    );
    if (!ok && mounted) {
      showErrorToast(
        context,
        context.tr('无法打开小窗，请检查画中画权限', 'Check picture-in-picture permission.'),
      );
    }
  }

  Future<void> _capture(BuildContext host) async {
    if (_capturing) return;
    if (!_hasFrame) {
      showToast(context, host.tr('请等视频画面出现', 'Wait for a video frame.'));
      return;
    }
    final generation = _mediaGeneration;
    final resume = _player.state.playing;
    bool current() => _isCurrentMedia(generation) && !_webViewActive;
    _capturing = true;
    try {
      if (resume) await _player.pause();
      if (!current() || !host.mounted) return;
      final position = _player.state.position;
      final cue = visibleCue(_player.state.subtitle);
      final style = _captionStyle.value;
      final locale = Localizations.localeOf(host);
      final direction = Directionality.of(host);
      await showDialog<void>(
        context: host,
        builder: (_) => FrameDialog(
          position: position,
          capture: () async {
            if (!current()) throw StateError('Playback source changed');
            final frame = await VideoFrame.capture(
              player: _player,
              cue: cue,
              style: style,
              locale: locale,
              direction: direction,
            );
            if (current()) return frame;
            await frame.dispose();
            throw StateError('Playback source changed');
          },
        ),
      );
    } catch (_) {
      if (mounted) {
        showErrorToast(
          context,
          context.tr('暂时无法截图', 'Could not capture a frame.'),
        );
      }
    } finally {
      _capturing = false;
      if (resume &&
          !_autoplayPaused &&
          current() &&
          host.mounted &&
          ModalRoute.of(host)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          !_player.state.completed) {
        await _player.play();
      }
    }
  }

  Widget _buildSpeedPopupButton() {
    return ValueListenableBuilder<double>(
      valueListenable: _rateNotifier,
      builder: (_, rate, _) => NouveauCinemaSpeedPopupButton(
        currentRate: rate,
        steps: _speedSteps,
        onSelected: _setPlaybackRate,
      ),
    );
  }

  Widget _buildSubtitlePopupButton(BuildContext host) {
    return ValueListenableBuilder<List<SubtitleItem>>(
      valueListenable: _subListNotifier,
      builder: (_, subList, _) {
        final generation = _mediaGeneration;
        return ValueListenableBuilder<int>(
          valueListenable: _subIndexNotifier,
          builder: (_, activeIndex, _) => NouveauCinemaSubtitlePopupButton(
            tracks: subList
                .map(
                  (s) =>
                      NouveauCinemaSubtitleTrack(label: s.label, lang: s.lang),
                )
                .toList(),
            activeIndex: activeIndex,
            onSelected: (index) {
              if (!_isCurrentMedia(generation)) return;
              _captionChoice = index >= 0 && index < _availableSubtitles.length
                  ? (
                      language: _availableSubtitles[index].lang,
                      title: _availableSubtitles[index].label,
                    )
                  : null;
              _selectSubtitleTrack(index);
            },
            onStyle: () => _editCaptions(host),
          ),
        );
      },
    );
  }

  Widget _buildNextEpisodeHudButton() {
    return ValueListenableBuilder<String>(
      valueListenable: _nextUrlNotifier,
      builder: (_, nextUrl, _) {
        if (nextUrl.isEmpty) return const SizedBox.shrink();
        return NouveauCinemaNextButton(
          onPressed: () => _switchEpisode(nextUrl),
        );
      },
    );
  }

  void _openEpisodesSheet(BuildContext host) {
    final watched =
        (widget.controller.progressFor(_effectiveSlug) ??
                widget.initialProgress)
            ?.watchedEpisodes ??
        const <int>{};
    unawaited(
      showCinemaEpisodesSheet(
        host,
        episodes: _episodesNotifier.value,
        currentEpisode: _currentEpisodeNumber,
        watchedEpisodes: watched,
        onSelect: _switchEpisode,
      ),
    );
  }

  void _openSkipSettings(BuildContext host) {
    unawaited(
      showCinemaSkipSettings(
        host,
        settings: _skipSettings,
        onChanged: _changeSkipSettings,
      ),
    );
  }

  void _openMoreSheet(BuildContext host) {
    unawaited(
      showCinemaMoreSheet(
        host,
        sleepTimer: _sleepTimer,
        onSelectSleepTimer: _setSleepTimer,
        showInfo: _showPlayerInfo,
        onShowInfoChanged: (value) {
          _showPlayerInfo.value = value;
          _syncMoreActive();
        },
        videoFit: _videoFit,
        onVideoFitChanged: (fit) => _videoFit.value = fit,
        autoNext: _autoNext,
        onAutoNextChanged: _setAutoNext,
        rememberSpeed: _rememberSpeed,
        onRememberSpeedChanged: _setRememberSpeed,
        autoPip: _window.value == CinemaMode.inline ? _autoPip : null,
        onAutoPipChanged: (enabled) async {
          _autoPip = enabled;
          _syncWindow();
          try {
            if (await widget.controller.store.saveAutoPip(enabled)) {
              if (mounted && enabled == _autoPip) {
                showSuccessToast(
                  context,
                  enabled
                      ? context.tr(
                          '已开启自动小窗播放',
                          'Automatic picture-in-picture enabled',
                        )
                      : context.tr(
                          '已关闭自动小窗播放',
                          'Automatic picture-in-picture disabled',
                        ),
                  icon: Icons.picture_in_picture_alt_rounded,
                );
              }
              return;
            }
          } on PlatformException {
            // The in-memory choice still applies to this theater.
          }
          if (mounted && enabled == _autoPip) {
            showToast(
              context,
              context.tr(
                '小窗设置仅本次有效',
                'PiP setting applies to this session only.',
              ),
              tone: ToastTone.warning,
            );
          }
        },
        inlineActions: cinemaMobileInline(host)
            ? (
                capture: () => _capture(host),
                lock: () => _setScreenLocked(true),
              )
            : null,
        onSkips: _openSkipSettings,
        onInputs: (sheet) =>
            showPlayerInputSettings(sheet, widget.controller.store),
        audioTracksMenu: ValueListenableBuilder(
          valueListenable: _sourceRevision,
          builder: (sheet, _, _) {
            final menu = _mediaAudioMenu(sheet);
            if (menu == null) return const SizedBox.shrink();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Divider(color: Colors.white12, height: 18),
                menu,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _nativeControls(VideoState state) => Builder(
    builder: (host) {
      _trackWindow(host);
      if (isFullscreen(host)) {
        _webTransition.trackFullscreenRoute(ModalRoute.of(host));
      }
      final inputs = widget.controller.store.playerInputs;
      final controls = ListenableBuilder(
        listenable: Listenable.merge([_episodesNotifier, inputs]),
        builder: (_, _) => CinemaControls(
          inputs: inputs.value,
          video: state,
          player: _player,
          window: _window,
          style: _captionStyle,
          title: _headerTitleNotifier,
          subtitle: _episodeSubtitleNotifier,
          speed: _buildSpeedPopupButton(),
          subtitles: _buildSubtitlePopupButton(host),
          next: _buildNextEpisodeHudButton(),
          onNext: () => _switchEpisode(_nextUrlNotifier.value),
          onSpeedStep: _stepPlaybackRate,
          seek: _seekBy,
          skipSettings: _skipSettings,
          onSkipSettings: _openSkipSettings,
          onForward: (seconds) => _seekBy(seconds, quick: true),
          skips: _skips,
          onSection: _activateSection,
          capture: _capture,
          float: _enterSmallWindow,
          sources: _openServerSheet,
          onEpisodes: _episodesNotifier.value.length > 1
              ? _openEpisodesSheet
              : null,
          onMore: _openMoreSheet,
          moreActive: _moreActiveNotifier,
          showInfo: _showPlayerInfo,
          onToggleInfo: _togglePlayerInfo,
          sourceLabelBuilder: _pickerStatus,
          deviceControls: _deviceControls,
          swipeSeek: _swipeSeek,
          locked: _screenLocked,
          onLockChanged: _setScreenLocked,
        ),
      );
      if (!isFullscreen(host)) return controls;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: nouveauSystemBars(Brightness.dark),
        child: Stack(
          fit: StackFit.expand,
          children: [controls, _sourceOverlay(host)],
        ),
      );
    },
  );

  Future<void> _enterNativeFullscreen() {
    _swipeSeek.cancel();
    _webTransition.fullscreenEntered();
    return defaultEnterNativeFullscreen();
  }

  Future<void> _exitNativeFullscreen() async {
    _setScreenLocked(false);
    _swipeSeek.cancel();
    final exit = defaultExitNativeFullscreen();
    _webTransition.fullscreenExited();
    await exit;
    await _restoreEdgeToEdge();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_webFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _webFullscreen) {
          _setWebFullscreen(false);
        }
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.controller, _window]),
        builder: (context, _) {
          _syncControlNotifiers();

          if (_webViewActive && _webFullscreen) {
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: nouveauSystemBars(Brightness.dark),
              child: Scaffold(
                backgroundColor: Colors.black,
                body: _buildWebViewStage(context),
              ),
            );
          }

          final stage = _webViewActive
              ? _buildWebViewStage(context)
              : _buildNativeCinemaStage(context);

          if (_window.value == CinemaMode.floating) {
            return SizedBox.expand(child: stage);
          }
          return NouveauTheaterWorkbench(
            stage: stage,
            sidebarOpen: _sidebarOpen,
            desktopBottomBar: _buildDesktopBottomBar(context),
            consoleSidebar: Builder(
              builder: (ctx) => _buildBelowStage(ctx, showTitleHeader: false),
            ),
            portraitConsole: Builder(
              builder: (ctx) => _buildBelowStage(ctx, showTitleHeader: true),
            ),
          );
        },
      ),
    );
  }

  Widget _sourceRow(BuildContext host) {
    final staticTitle = host.tr('播放线路', 'Playback source');
    final palette = host.nouveau;
    final text = Theme.of(host).textTheme;
    final title = _resolveError == null ? _pickerStatus(host) : _resolveError!;
    final working = _online && _waiting;
    final icon = _resolving || _webPageLoading
        ? _loadingStatus(host).icon
        : Icons.dns_rounded;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: _openServerSheet,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              PrismGlyphBadge(icon: icon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(staticTitle, style: text.titleSmall),
                    const SizedBox(height: 3),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: _resolveError != null
                            ? palette.scheme.error
                            : palette.accentInk,
                      ),
                    ),
                    if (working) ...[
                      const SizedBox(height: 5),
                      const NouveauStreamingShimmer(height: 3, radius: 2),
                    ],
                  ],
                ),
              ),
              Icon(Icons.expand_more_rounded, color: palette.accentInk),
            ],
          ),
        ),
      ),
    );
  }

  // One indicator per stage, including the dedicated fullscreen route.
  // Source events and the first position only rebuild this small overlay.
  Widget _sourceOverlay(BuildContext host) => ValueListenableBuilder(
    valueListenable: _sourceRevision,
    builder: (_, _, _) => _stageStatus(host),
  );

  Widget _stageStatus(BuildContext host) {
    if (_window.value == CinemaMode.floating) return const SizedBox.shrink();
    if (_autoplayPaused && _selected == null && _resolveError == null) {
      final scheme = host.nouveau.scheme;
      return Center(
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
          ),
          onPressed: () => _resolveAndPlay(
            preservePosition: _resumePosition(),
            resume: true,
          ),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(host.tr('继续播放', 'Resume')),
        ),
      );
    }
    if (_resolving || _webPageLoading) {
      final feedback = _loadingStatus(host);
      return NouveauCinemaLoadingOverlay(
        icon: feedback.icon,
        label: feedback.title,
        detail: feedback.detail,
      );
    }
    final error = _resolveError;
    if (error == null) {
      if (_liveNative &&
          (_nativePlaying || !_nativeHasPlayed) &&
          !_autoplayPaused &&
          !_player.state.completed &&
          (_startCheck != null ||
              !_hasFrame ||
              _player.state.buffering ||
              (_position == Duration.zero &&
                  !_selection.active!.motion.started))) {
        return ValueListenableBuilder(
          valueListenable: _swipeSeek,
          child: NouveauCinemaLoadingOverlay(
            icon: Icons.play_arrow_rounded,
            label: host.tr('正在缓冲', 'Buffering'),
          ),
          builder: (_, preview, spinner) =>
              preview == null ? spinner! : const SizedBox.shrink(),
        );
      }
      return const SizedBox.shrink();
    }
    final setup =
        _subscriptionOnly && widget.controller.sources.enabledCount == 0;
    final accent = host.nouveau.cinemaAccent;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Container(
          width: 310,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(
            color: NouveauColors.cinemaPopup,
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: accent.withValues(alpha: .4)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                setup ? Icons.add_link_rounded : Icons.link_off_rounded,
                color: accent,
                size: 20,
              ),
              const SizedBox(height: 5),
              Text(
                error,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: kNouveauCjkFont,
                  fontSize: 12,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  if (!setup)
                    TextButton(
                      onPressed: _retrySources,
                      child: Text(
                        host.tr('重新检测', 'Retry'),
                        style: TextStyle(color: accent),
                      ),
                    ),
                  TextButton(
                    onPressed: setup
                        ? _editSources
                        : () => _openServerSheet(host),
                    child: Text(
                      setup
                          ? host.tr('管理订阅源', 'Manage sources')
                          : host.tr('选择线路', 'Choose source'),
                      style: TextStyle(color: accent),
                    ),
                  ),
                  if (!setup &&
                      !_subscriptionOnly &&
                      _currentAudio == AudioTrack.dub)
                    TextButton(
                      onPressed: () => _switchAudio(AudioTrack.sub),
                      child: Text(
                        host.tr('切换至原声 SUB', 'Try SUB'),
                        style: TextStyle(color: accent),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNativeCinemaStage(BuildContext context) {
    final controller = _videoController;
    return ColoredBox(
      key: _stageKey,
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (controller != null)
            ValueListenableBuilder<BoxFit>(
              valueListenable: _videoFit,
              builder: (_, fit, _) => Video(
                controller: controller,
                wakelock: widget._providedVideo == null,
                // The theater arbitrates lifecycle, PiP and audio focus once
                // for both the inline and fullscreen Video widgets.
                pauseUponEnteringBackgroundMode: false,
                controls: _nativeControls,
                fill: Colors.black,
                fit: fit,
                onEnterFullscreen: _enterNativeFullscreen,
                onExitFullscreen: _exitNativeFullscreen,
                // The same scalable layer handles inline, fullscreen and PiP.
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  visible: false,
                ),
              ),
            ),
          if (_bgSnifferController case final sniffer?)
            Positioned(
              left: 0,
              top: 0,
              width: 1,
              height: 1,
              child: ExcludeSemantics(
                child: ExcludeFocus(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 0.01,
                      child: WebViewWidget(controller: sniffer),
                    ),
                  ),
                ),
              ),
            ),
          _sourceOverlay(context),
        ],
      ),
    );
  }

  Widget _buildWebViewSurface() {
    final ctrl = _webController;
    if (ctrl == null) return const SizedBox.shrink();
    if (Platform.isAndroid && ctrl.platform is AndroidWebViewController) {
      // Hybrid Composition avoids SurfaceTexture video freezes during Android
      // orientation/fullscreen transitions, and GlobalKey keeps the same
      // PlatformView alive when switching between normal & fullscreen layouts.
      return KeyedSubtree(
        key: _webViewGlobalKey,
        child: WebViewWidget.fromPlatformCreationParams(
          params: AndroidWebViewWidgetCreationParams(
            controller: ctrl.platform,
            displayWithHybridComposition: true,
          ),
        ),
      );
    }
    return KeyedSubtree(
      key: _webViewGlobalKey,
      child: WebViewWidget(controller: ctrl),
    );
  }

  Widget _buildWebViewStage(BuildContext context) {
    // The page owns the only fullscreen control. System Back also exits.
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_webController != null) _buildWebViewSurface(),
          _sourceOverlay(context),
          if (_webCustomFullscreenView != null)
            Positioned.fill(child: _webCustomFullscreenView!),
        ],
      ),
    );
  }

  Widget _buildDesktopBottomBar(BuildContext context) {
    final scheme = context.nouveau.scheme;
    final textTheme = Theme.of(context).textTheme;
    final lang = widget.controller.titleLanguage;
    final showTitle =
        _session?.titleFor(lang) ??
        _detail?.titleFor(lang) ??
        widget.initialProgress?.titleFor(lang) ??
        '';
    final epNum = _currentEpisodeNumber;
    final canOpenDetail = _resolveInfoUrl().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 12, 14),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: canOpenDetail ? _openAnimeDetail : null,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showTitle.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              showTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (canOpenDetail) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ],
                      ),
                    const SizedBox(height: 2),
                    Text(
                      epNum > 0
                          ? (context.isChinese
                                ? '第 $epNum 集'
                                : 'Episode $epNum')
                          : context.tr('正在识别集数…', 'Finding episode…'),
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!_subscriptionOnly)
                PrismSegmentedPill<AudioTrack>(
                  compact: true,
                  selected: _currentAudio,
                  onChanged: _switchAudio,
                  options: const [
                    PillOption(value: AudioTrack.sub, label: 'SUB'),
                    PillOption(value: AudioTrack.dub, label: 'DUB'),
                  ],
                ),
              NouveauTheaterRoutePill(
                icon: Icons.dns_rounded,
                iconColor: scheme.primary,
                label: context.tr('线路', 'Sources'),
                onTap: _openServerSheet,
              ),
              NouveauTheaterRoutePill(
                icon: Icons.forum_outlined,
                iconColor: scheme.primary,
                highlighted:
                    _sidebarOpen && _panelTab == _TheaterPanelTab.comments,
                label: context.tr('评论', 'Comments'),
                onTap: () => setState(() {
                  if (_sidebarOpen && _panelTab == _TheaterPanelTab.comments) {
                    _panelTab = _TheaterPanelTab.episodes;
                  } else {
                    _sidebarOpen = true;
                    _panelTab = _TheaterPanelTab.comments;
                  }
                }),
              ),
              NouveauTheaterRoutePill(
                icon: Icons.view_sidebar_rounded,
                iconColor: scheme.primary,
                highlighted: _sidebarOpen,
                label: _sidebarOpen
                    ? context.tr('收起侧栏', 'Hide panel')
                    : context.tr('展开侧栏', 'Show panel'),
                onTap: () => setState(() => _sidebarOpen = !_sidebarOpen),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _downloadCurrentEpisode(
    int epNum,
    String epTitle,
    String showTitle,
  ) async {
    final controller = widget.controller;
    final previous =
        controller.progressFor(_effectiveSlug) ?? widget.initialProgress;
    final detail =
        _detail ??
        AnimeDetail(
          slug: _effectiveSlug,
          infoUrl: _resolveInfoUrl(),
          enTitle: _session?.enTitle ?? previous?.enTitle ?? showTitle,
          jpTitle: _session?.jpTitle ?? previous?.jpTitle ?? showTitle,
          posterUrl: previous?.posterUrl ?? '',
          backdropUrl: previous?.backdropUrl ?? '',
        );
    final item = detail.episodes
        .where(
          (item) =>
              item.number == epNum &&
              compatibleEpisodeUrls(item.watchUrl, _currentWatchUrl),
        )
        .firstOrNull;
    final current = EpisodeItem(
      number: epNum,
      title: epTitle.isNotEmpty ? epTitle : 'Episode $epNum',
      watchUrl: _currentWatchUrl,
      hasSub: _currentAudio == AudioTrack.sub || item?.hasSub == true,
      hasDub: _currentAudio == AudioTrack.dub || item?.hasDub == true,
    );
    await showEpisodeDownloadSheet(
      context,
      controller: controller,
      detail: detail,
      currentEpisode: current,
      currentAudio: _currentAudio,
      beforeManage: _pauseForNavigation,
      playingTaskId: () => _selected?.cachedTask?.id,
    );
  }

  Widget _buildDownloadPill(int epNum, String epTitle, String showTitle) {
    final downloads = widget.controller.downloads;
    DownloadTaskRecord? current() => downloads.taskFor(
      _effectiveSlug,
      epNum,
      _currentAudio,
      watchUrl: _currentWatchUrl,
    );

    Widget build(BuildContext context, DownloadTaskRecord? task) {
      final scheme = context.nouveau.scheme;
      final pct = task != null && task.progress.isFinite
          ? (task.progress.clamp(0.0, 1.0) * 100).floor()
          : 0;
      final (icon, label) = switch (task?.status) {
        DownloadStatus.completed => (
          Icons.offline_pin_rounded,
          context.tr('已缓存', 'Downloaded'),
        ),
        DownloadStatus.queued => (
          Icons.schedule_rounded,
          context.tr('排队中', 'Queued'),
        ),
        DownloadStatus.resolving => (
          Icons.travel_explore_rounded,
          context.tr('正在解析', 'Finding stream'),
        ),
        DownloadStatus.downloading => (
          Icons.downloading_rounded,
          context.tr('缓存中 $pct%', 'Downloading $pct%'),
        ),
        DownloadStatus.paused => (
          Icons.pause_circle_outline_rounded,
          context.tr('已暂停 $pct%', 'Paused $pct%'),
        ),
        DownloadStatus.failed => (
          Icons.refresh_rounded,
          context.tr('重试缓存', 'Retry download'),
        ),
        DownloadStatus.canceled ||
        null => (Icons.download_rounded, context.tr('缓存本集', 'Download')),
      };
      return NouveauTheaterRoutePill(
        icon: icon,
        iconColor: task?.status == DownloadStatus.failed
            ? scheme.error
            : scheme.primary,
        label: label,
        highlighted: task?.isActive == true,
        onTap: () => _downloadCurrentEpisode(epNum, epTitle, showTitle),
      );
    }

    return ListenableBuilder(
      listenable: downloads.libraryChanges,
      builder: (context, _) {
        final task = current();
        if (task?.status != DownloadStatus.downloading) {
          return build(context, task);
        }
        return ListenableBuilder(
          listenable: downloads,
          builder: (context, _) => build(context, current()),
        );
      },
    );
  }

  Widget _buildBelowStage(BuildContext context, {bool showTitleHeader = true}) {
    final scheme = context.nouveau.scheme;
    final textTheme = Theme.of(context).textTheme;
    final lang = widget.controller.titleLanguage;
    final showTitle =
        _session?.titleFor(lang) ??
        _detail?.titleFor(lang) ??
        widget.initialProgress?.titleFor(lang) ??
        '';
    final epNum = _currentEpisodeNumber;
    final epTitle =
        _session?.episodeTitle ??
        _detail?.episodes
            .where((item) => item.number == epNum)
            .firstOrNull
            ?.title ??
        '';
    final showEpTitle =
        epTitle.isNotEmpty && epTitle.toLowerCase() != 'episode $epNum';
    final epLine = epNum <= 0
        ? context.tr('正在识别集数…', 'Finding episode…')
        : showEpTitle
        ? (context.isChinese
              ? '第 $epNum 集 · $epTitle'
              : 'Episode $epNum · $epTitle')
        : (context.isChinese ? '第 $epNum 集' : 'Episode $epNum');

    final nextUrl = _nextEpisodeWatchUrl();

    final rawEpisodes = _detail?.episodes ?? const <EpisodeItem>[];
    final progress =
        widget.controller.progressFor(_effectiveSlug) ?? widget.initialProgress;
    final watchedSet = progress?.watchedEpisodes ?? const <int>{};
    final panelPadding = EdgeInsets.fromLTRB(
      20,
      16,
      20,
      MediaQuery.paddingOf(context).bottom + 24,
    );
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTitleHeader) ...[
          if (showTitle.isNotEmpty)
            InkWell(
              onTap: _resolveInfoUrl().isNotEmpty ? _openAnimeDetail : null,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        showTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleLarge?.copyWith(fontSize: 22),
                      ),
                    ),
                    if (_resolveInfoUrl().isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 22,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          const SizedBox(height: 4),
          Text(
            epLine,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
        ],
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: PrismSegmentedPill<_TheaterPanelTab>(
              key: const ValueKey('theater-panel-tabs'),
              compact: true,
              selected: _panelTab,
              onChanged: (tab) => setState(() => _panelTab = tab),
              options: [
                PillOption(
                  value: _TheaterPanelTab.episodes,
                  label: context.tr('选集与详情', 'Episodes'),
                ),
                PillOption(
                  value: _TheaterPanelTab.comments,
                  label: epNum > 0
                      ? context.tr('第 $epNum 集评论', 'EP $epNum comments')
                      : context.tr('本集评论', 'Comments'),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    if (_panelTab == _TheaterPanelTab.comments) {
      return _trackBangumi
          ? BgmInlineEpisodeComments(
              controller: widget.controller,
              detail: _detail,
              slug: _effectiveSlug,
              currentEpisode: _currentEpisodeNumber,
              watchUrl: _currentWatchUrl,
              beforeOpen: _pauseForNavigation,
              header: header,
              padding: panelPadding,
              scrollable: true,
            )
          : AniListInlineEpisodeComments(
              controller: widget.controller,
              media: _aniListMatch.media,
              currentEpisode: _currentEpisodeNumber,
              resolving: _aniListMatch.loading,
              onRetry: _aniListMatch.failed
                  ? _loadAniListRecommendations
                  : null,
              beforeOpen: _pauseForNavigation,
              header: header,
              padding: panelPadding,
              scrollable: true,
            );
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: panelPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          ...[
            // App-styled Theater Console Card
            NouveauTheaterConsoleCard(
              radius: 24,
              children: [
                // Imported sources do not assert that they contain an English dub.
                if (!_subscriptionOnly)
                  NouveauTheaterConsoleRow(
                    icon: Icons.graphic_eq_rounded,
                    label: context.tr('音轨', 'Audio'),
                    trailing: PrismSegmentedPill<AudioTrack>(
                      compact: true,
                      selected: _currentAudio,
                      onChanged: _switchAudio,
                      options: [
                        PillOption(
                          value: AudioTrack.sub,
                          label: context.tr('SUB 原声', 'Sub'),
                        ),
                        PillOption(
                          value: AudioTrack.dub,
                          label: context.tr('DUB 配音', 'Dub'),
                        ),
                      ],
                    ),
                  ),

                ?_mediaAudioMenu(context),
                _sourceRow(context),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (_subscriptionOnly &&
                            widget.controller.sources.enabledCount == 0)
                          NouveauTheaterRoutePill(
                            icon: Icons.tune_rounded,
                            highlighted: true,
                            label: context.tr('管理订阅源', 'Manage sources'),
                            onTap: _editSources,
                          ),
                        if (nextUrl.isNotEmpty)
                          NouveauTheaterRoutePill(
                            icon: Icons.playlist_play_rounded,
                            label: context.tr('自动连播', 'Autoplay'),
                            highlighted: _autoNext,
                            onTap: () => _setAutoNext(!_autoNext),
                          ),
                        if (_webViewActive && _sniffedM3u8 != null)
                          NouveauTheaterRoutePill(
                            label: context.tr('切回原生 HLS', 'Use direct HLS'),
                            goldAccent: true,
                            onTap: () => _openSniffedNative(
                              _sniffedM3u8!,
                              referer: _selected?.embedUrl ?? _currentWatchUrl,
                            ),
                          ),
                        if (_effectiveSlug.isNotEmpty && epNum > 0)
                          _buildDownloadPill(epNum, epTitle, showTitle),
                        NouveauTheaterRoutePill(
                          icon: Icons.share_rounded,
                          label: context.tr('分享', 'Share'),
                          onTap: () {
                            final alId = _aniListId;
                            final alUrl = _trackBangumi
                                ? ''
                                : alId != null && alId > 0
                                ? 'https://anilist.co/anime/$alId'
                                : (_detail?.anilistUrl ?? '');
                            final app = widget.controller;
                            final bgmId = _trackBangumi
                                ? app.bangumiSubjectFor(_effectiveSlug)
                                : null;
                            final anime = AnimeShare(
                              title: showTitle,
                              chinese: context.isChinese,
                              episode: epNum > 0
                                  ? context.tr('第 $epNum 集', 'Episode $epNum')
                                  : null,
                              aniList: _trackBangumi
                                  ? null
                                  : _aniListMatch.media,
                              bangumi: bgmId == null
                                  ? null
                                  : app.catalog.memory(bgmId)?.subject ??
                                        app.bangumi.entry(bgmId)?.subject,
                              source: _detail,
                            );
                            ShioriShare.showShareSheet(
                              context,
                              title: showTitle.isNotEmpty
                                  ? showTitle
                                  : 'Shiori',
                              anime: anime,
                              primaryUrl: bgmId != null
                                  ? 'https://bgm.tv/subject/$bgmId'
                                  : _resolveInfoUrl(),
                              anilistUrl: alUrl.isNotEmpty ? alUrl : null,
                              onOpenAniList: alUrl.isEmpty
                                  ? null
                                  : () {
                                      unawaited(_pauseForNavigation());
                                      openAniListUrl(
                                        context,
                                        widget.controller,
                                        alUrl,
                                      );
                                    },
                              malUrl: (_detail?.malUrl.isNotEmpty ?? false)
                                  ? _detail!.malUrl
                                  : null,
                              onPostToAniList:
                                  !_trackBangumi &&
                                      widget
                                          .controller
                                          .isAniListAuthenticated &&
                                      epNum > 0
                                  ? (text) => showAniListPostActivitySheet(
                                      context,
                                      widget.controller,
                                      defaultText: text,
                                    )
                                  : null,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            if (rawEpisodes.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: NouveauWaveDivider(),
              ),
              NouveauEpisodePillGrid(
                episodes: rawEpisodes
                    .map(
                      (ep) => NouveauEpisodeItem(
                        number: ep.number,
                        title: ep.title,
                        data: ep,
                      ),
                    )
                    .toList(),
                currentEpisodeNumber: epNum,
                watchedEpisodes: watchedSet,
                sectionIcon: Icons.playlist_play_rounded,
                badgeText: (context.isChinese
                    ? '共 ${rawEpisodes.length} 集'
                    : '${rawEpisodes.length} episodes'),
                enableSearch: false,
                maxColumns: 6,
                onSelectEpisode: (item) =>
                    _switchEpisode((item.data as EpisodeItem).watchUrl),
              ),
            ],

            if (_trackBangumi)
              BangumiSourcePanel(
                controller: widget.controller,
                detail: _detail,
                slug: _effectiveSlug,
                currentEpisode: _currentEpisodeNumber,
                watchUrl: _currentWatchUrl,
                beforeOpen: _pauseForNavigation,
              )
            else
              AniListSourceRecommendations(
                controller: widget.controller,
                media: _aniListMatch.media,
                fallback: _detail?.similar ?? const [],
                sourceTitle: showTitle,
                resolving: _aniListMatch.loading,
                compact: true,
                onRetry: _aniListMatch.failed
                    ? _loadAniListRecommendations
                    : null,
                beforeOpen: _pauseForNavigation,
                onOpenSource: (item) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AnimeDetailScreen(
                      controller: widget.controller,
                      infoUrl: item.infoUrl,
                      initialItem: item,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
