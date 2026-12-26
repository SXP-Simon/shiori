import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/video_frame.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/source_recommendations.dart';
import 'package:shiori/ui/player/caption_controls.dart';
import 'package:shiori/ui/player/cinema_controls.dart';
import 'package:shiori/ui/player/cinema_source_rect.dart';
import 'package:shiori/ui/player/cinema_web_transition.dart';
import 'package:shiori/ui/player/frame_dialog.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

enum _PlaybackMode { localFile, nativeHls, sniffer, webView }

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

class _ServerOption {
  const _ServerOption({
    required this.id,
    required this.prefKey,
    required this.label,
    required this.mode,
    this.nativeIndex,
    this.embedUrl,
    this.cachedTask,
  });

  final String id;
  final String prefKey;
  final String label;
  final _PlaybackMode mode;
  final int? nativeIndex;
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
  });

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
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
    2.0,
  ];
  static const List<String> _allowedHosts = [
    '9anime.ms',
    'anisrc.com',
    'megaplay.buzz',
    'tryembed.site',
    'maplerivet.work',
    'quietharbor.live',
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

  function report(url) {
    try {
      if (!url || typeof url !== 'string') return;
      if (url.indexOf('.m3u8') !== -1 || url.indexOf('m3u8') !== -1) {
        if (window.ShioriSniffer && window.ShioriSniffer.postMessage) {
          window.ShioriSniffer.postMessage(url);
        }
      }
    } catch (_) {}
  }
  try {
    var origFetch = window.fetch;
    if (origFetch) {
      window.fetch = function() {
        try {
          var arg = arguments[0];
          var url = typeof arg === 'string' ? arg : (arg && arg.url);
          report(url);
        } catch (_) {}
        return origFetch.apply(this, arguments);
      };
    }
  } catch (_) {}
  try {
    var origOpen = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function(method, url) {
      report(url);
      return origOpen.apply(this, arguments);
    };
  } catch (_) {}
  try {
    var desc = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
    if (desc && desc.set) {
      Object.defineProperty(HTMLMediaElement.prototype, 'src', {
        configurable: true,
        get: desc.get,
        set: function(v) {
          report(v);
          return desc.set.call(this, v);
        }
      });
    }
  } catch (_) {}
  try {
    document.querySelectorAll('video, source').forEach(function(el) {
      report(el.src || el.getAttribute('src'));
    });
  } catch (_) {}
})();
''';

  final _window = CinemaWindow();
  late final _webTransition = CinemaWebTransition(_window);
  final _stageKey = GlobalKey();
  late final ValueNotifier<NouveauCaptionStyle> _captionStyle;
  bool _capturing = false;
  int _subtitleRequest = 0;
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

  WebViewController? _webController;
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
  int _selectedOptionIndex = 0;

  bool _resolving = true;
  String? _resolveError;
  int _resolveToken = 0;
  int _mediaGeneration = 0;
  int? _nativeGeneration;

  // Player state
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _playbackRate = 1.0;
  bool _subtitlesEnabled = true;
  List<SubtitleItem> _availableSubtitles = const [];
  int _selectedSubtitleIndex = -1;
  int _altOriginIndex = 0;
  int? _pendingSeekSeconds;

  Timer? _saveTimer;
  Timer? _probeTimer;
  int _probeToken = 0;
  final Set<String> _failedOptionKeys = <String>{};
  final _syncedAniListEpisodes = <(int, int, int)>{};
  DateTime? _nextSyncAttempt;

  // Episode list state
  bool _sidebarOpen = true;

  @override
  void initState() {
    super.initState();
    _currentWatchUrl = widget.watchUrl;
    _detail = widget.animeDetail;
    _currentAudio =
        widget.initialAudio ??
        widget.initialProgress?.audio ??
        widget.controller.preferredAudio;

    // Initialize the Dart playback backend immediately before its first use.
    MediaKit.ensureInitialized();
    _captionStyle = ValueNotifier(readCaptionStyle(widget.controller.store));
    unawaited(_window.initialize());
    _player = Player();
    if (!Platform.isMacOS) _videoController = VideoController(_player);
    _bindPlayerStreams();
    _syncControlNotifiers();

    unawaited(_setWakelock(true));
    _startProgressTimer();
    _loadDetailIfMissing();
    if (Platform.isMacOS) {
      unawaited(_initializeMacOSVideo());
    } else {
      _resolveAndPlay(preservePositionSeconds: null);
    }
    if (_detail != null) {
      _loadAniListRecommendations();
    }
  }

  Future<void> _initializeMacOSVideo() async {
    final configuration = await macOSVideoConfiguration();
    if (!mounted) return;
    _videoController = VideoController(_player, configuration: configuration);
    await _resolveAndPlay();
  }

  Future<void> _loadAniListRecommendations() async {
    final changed = await _aniListMatch.update(
      widget.controller.anilist,
      aniListSourceQuery(
        detail: _detail,
        session: _session,
        origin: widget.aniListOrigin,
      ),
    );
    if (!mounted || !changed) return;
    setState(() {});
    _maybeAutoSyncAniList();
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
        return slug.isNotEmpty ? 'https://9anime.ms/info/$slug' : '';
      },
    );
  }

  Future<void> _pauseForNavigation() async {
    _persistProgressNow();
    try {
      if (_webViewActive) {
        await _webController?.runJavaScript(
          "window.__shioriWasPlaying = false; "
          "document.querySelectorAll('video').forEach(v => v.pause());",
        );
      } else {
        await _player.pause();
      }
    } catch (_) {
      // A route change can race a video surface being detached.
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
      final fetched = await widget.controller.client.fetchDetail(infoUrl);
      if (!mounted || _detail != null) return;
      setState(() {
        _detail = fetched;
      });
      _syncControlNotifiers();
      _loadAniListRecommendations();
    } catch (_) {
      // Playback can still continue with a resolved watch session.
    } finally {
      _awaitingDetail = false;
      _maybeAutoSyncAniList();
    }
  }

  @override
  void dispose() {
    _aniListMatch.clear();
    _saveTimer?.cancel();
    _cancelProbeTimer();
    _persistProgressNow();
    for (final sub in _subs) {
      sub.cancel();
    }
    _webTransition.dispose();
    _window.dispose();
    _captionStyle.dispose();
    _rateNotifier.dispose();
    _subIndexNotifier.dispose();
    _subListNotifier.dispose();
    _nextUrlNotifier.dispose();
    _headerTitleNotifier.dispose();
    _player.dispose();
    unawaited(_applyWebFullscreenChrome(false));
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
    _probeToken++;
    _probeTimer?.cancel();
    _probeTimer = null;
  }

  int _beginMediaChange() {
    final generation = ++_mediaGeneration;
    _webTransition.cancel();
    if (_webFullscreen) {
      final hide = _webCustomHideCallback;
      _webFullscreen = false;
      _webCustomFullscreenView = null;
      _webCustomHideCallback = null;
      unawaited(_applyWebFullscreenChrome(false));
      hide?.call();
    }
    _cancelProbeTimer();
    _subtitleRequest++;
    _availableSubtitles = const [];
    _selectedSubtitleIndex = -1;
    _subListNotifier.value = const [];
    _subIndexNotifier.value = -1;
    return generation;
  }

  bool _isCurrentMedia(int generation) =>
      mounted && generation == _mediaGeneration;

  void _startProbeTimer(int generation, {required Duration timeout}) {
    if (!_isCurrentMedia(generation)) return;
    _cancelProbeTimer();
    final currentProbeToken = _probeToken;
    _probeTimer = Timer(timeout, () {
      if (!_isCurrentMedia(generation) || currentProbeToken != _probeToken) {
        return;
      }
      if (_selectedOptionIndex < 0 || _selectedOptionIndex >= _options.length) {
        return;
      }
      final opt = _options[_selectedOptionIndex];
      if (opt.mode == _PlaybackMode.nativeHls) {
        _handleNativeFailover();
      } else if (opt.mode == _PlaybackMode.sniffer && _sniffedM3u8 == null) {
        _advanceToNextPlayableOption(markCurrentFailed: true);
      }
    });
  }

  void _bindPlayerStreams() {
    _subs.add(
      _player.stream.position.listen((pos) {
        _position = pos;
        if (pos > Duration.zero && !_webViewActive) {
          _cancelProbeTimer();
        }
        _maybeAutoSyncAniList();
      }),
    );

    _subs.add(
      _player.stream.playing.listen((playing) {
        unawaited(_window.syncPlaying(playing));
        if (playing && !_webViewActive && _position > Duration.zero) {
          _cancelProbeTimer();
        }
      }),
    );

    _subs.add(
      _player.stream.duration.listen((dur) {
        _duration = dur;
        if (dur.inSeconds > 0 && _pendingSeekSeconds != null) {
          final target = _pendingSeekSeconds!;
          _pendingSeekSeconds = null;
          if (target > 2 && target < dur.inSeconds - 4) {
            _player.seek(Duration(seconds: target));
          }
        }
      }),
    );

    _subs.add(
      _player.stream.error.listen((error) {
        if (!mounted ||
            _webViewActive ||
            _webTransition.waiting ||
            isFrameCaptureError(error)) {
          return;
        }
        _handleNativeFailover();
      }),
    );
  }

  void _maybeAutoSyncAniList() {
    if (!mounted ||
        _resolving ||
        _awaitingDetail ||
        _webViewActive ||
        !widget.controller.isAniListAuthenticated ||
        !widget.controller.anilistAutoSync) {
      return;
    }
    final durSec = _duration.inSeconds;
    final posSec = _position.inSeconds;
    if (durSec < 60 || posSec <= 0) return;
    if (posSec / durSec < 0.8) return;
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
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              'AniList 同步失败，本地进度已保留，稍后自动重试',
              'AniList sync failed. Progress saved locally. We’ll retry later.',
            ),
          ),
        ),
      );
    }
  }

  void _syncControlNotifiers() {
    final lang = widget.controller.titleLanguage;
    final showTitle =
        _session?.titleFor(lang) ??
        _detail?.titleFor(lang) ??
        widget.initialProgress?.titleFor(lang) ??
        '';
    final epNum = _currentEpisodeNumber;
    _headerTitleNotifier.value = [
      if (epNum > 0) 'EP $epNum',
      if (showTitle.isNotEmpty) showTitle,
    ].join(' · ');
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
    return '';
  }

  void _persistProgressNow({bool periodic = false}) {
    if (_webViewActive) return;
    final slug = _effectiveSlug;
    if (slug.isEmpty) return;

    final epNum = _currentEpisodeNumber;
    if (epNum <= 0) return;

    final posSec = _position.inSeconds;
    final durSec = _duration.inSeconds;
    if (posSec <= 0 && durSec <= 0 && _session == null) return;

    final detail = _detail;
    final prev = widget.controller.progressFor(slug) ?? widget.initialProgress;
    final enTitle = _session?.enTitle.isNotEmpty == true
        ? _session!.enTitle
        : (detail?.enTitle ?? prev?.enTitle ?? '');
    final jpTitle = _session?.jpTitle.isNotEmpty == true
        ? _session!.jpTitle
        : (detail?.jpTitle ?? prev?.jpTitle ?? enTitle);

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
    );

    widget.controller.saveProgress(progress, periodic: periodic);
  }

  int get _currentEpisodeNumber {
    if (_session != null) return _session!.episodeNumber;
    if (_localEpisodeNumber != null) return _localEpisodeNumber!;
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
        return episodes[idx + 1].watchUrl;
      }
    }
    return '';
  }

  Future<void> _resolveAndPlay({int? preservePositionSeconds}) async {
    if (_videoController == null) return;
    final token = ++_resolveToken;
    _beginMediaChange();
    _failedOptionKeys.clear();
    setState(() {
      _resolving = true;
      _resolveError = null;
      _webViewActive = false;
      _webFullscreen = false;
      _webCustomFullscreenView = null;
      _webCustomHideCallback = null;
      _sniffedM3u8 = null;
      _altOriginIndex = 0;
      _position = Duration.zero;
      _duration = Duration.zero;
    });
    _syncControlNotifiers();

    try {
      await _player.stop();
    } catch (_) {}

    if (!mounted || token != _resolveToken) return;

    // Instant offline playback when the episode is already cached locally.
    final cachedTask = widget.controller.downloads.completedTaskFor(
      slug: _effectiveSlug,
      episodeNumber: _currentEpisodeNumber,
      audio: _currentAudio,
      watchUrl: _currentWatchUrl,
    );
    if (cachedTask != null) {
      final localOption = _ServerOption(
        id: 'local_${cachedTask.id}',
        prefKey: 'local_cache',
        label: context.tr('离线缓存', 'Download'),
        mode: _PlaybackMode.localFile,
        cachedTask: cachedTask,
      );
      int? resumeSec = preservePositionSeconds;
      if (resumeSec == null) {
        final saved =
            widget.controller.progressFor(_effectiveSlug) ??
            widget.initialProgress;
        if (saved != null &&
            saved.episodeNumber == cachedTask.episodeNumber &&
            saved.positionSeconds > 5) {
          resumeSec = saved.positionSeconds;
        }
      }
      setState(() {
        _localEpisodeNumber = cachedTask.episodeNumber;
        _options = [localOption];
        _selectedOptionIndex = 0;
        _pendingSeekSeconds = resumeSec;
        _resolving = false;
      });
      _syncControlNotifiers();
      _loadAniListRecommendations();
      await _activateOption(0);
      return;
    }

    try {
      final session = await widget.controller.resolver.resolveWatch(
        _currentWatchUrl,
        lang: _currentAudio,
        animeSlug: _effectiveSlug,
      );
      if (!mounted || token != _resolveToken) return;

      final rawOptions = _buildServerOptions(session);
      final effectiveSlug = session.animeSlug.isNotEmpty
          ? session.animeSlug
          : _effectiveSlug;
      final preferredKey = widget.controller.preferredSourceFor(effectiveSlug);
      final options = orderSourceOptionsByPreference(
        rawOptions,
        preferredKey,
        (o) => o.prefKey,
      );

      // Compute resume seek position
      int? resumeSec = preservePositionSeconds;
      if (resumeSec == null) {
        final saved =
            widget.controller.progressFor(session.animeSlug) ??
            widget.initialProgress;
        if (saved != null &&
            saved.episodeNumber == session.episodeNumber &&
            saved.positionSeconds > 5) {
          resumeSec = saved.positionSeconds;
        }
      }

      setState(() {
        _session = session;
        _options = options;
        _selectedOptionIndex = 0;
        _pendingSeekSeconds = resumeSec;
        _resolving = false;
      });
      _syncControlNotifiers();
      _loadAniListRecommendations();

      if (options.isEmpty) {
        setState(
          () => _resolveError = context.tr('暂无可用播放源', 'No playable sources'),
        );
        return;
      }

      await _activateOption(0);
    } catch (e) {
      if (!mounted || token != _resolveToken) return;
      setState(() {
        _resolving = false;
        _resolveError = e.toString();
      });
    }
  }

  bool get _supportsWebPlayer =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  List<_ServerOption> _buildServerOptions(WatchSession session) {
    final out = <_ServerOption>[];

    for (var i = 0; i < session.nativeSources.length; i++) {
      final src = session.nativeSources[i];
      final label = _compactServerLabel(src.name, i);
      final stableId = src.id.trim().isNotEmpty
          ? src.id.trim()
          : label.toLowerCase().replaceAll(RegExp(r'\s+'), '_');
      out.add(
        _ServerOption(
          id: 'native_${stableId}_$i',
          prefKey: 'native_$stableId',
          label: label,
          mode: _PlaybackMode.nativeHls,
          nativeIndex: i,
        ),
      );
    }

    if (_supportsWebPlayer) {
      // Prioritize Web fallback ahead of WebView sniffers (Ion / Torch)
      final webUrl =
          session.embedUrls['main'] ??
          session.embedUrls['backup'] ??
          session.embedUrls['second'] ??
          session.watchUrl;
      if (webUrl.isNotEmpty) {
        out.add(
          _ServerOption(
            id: 'web',
            prefKey: 'web',
            label: 'Web',
            mode: _PlaybackMode.webView,
            embedUrl: webUrl,
          ),
        );
      }

      final backupUrl = session.embedUrls['backup'];
      if (backupUrl != null && backupUrl.isNotEmpty) {
        out.add(
          _ServerOption(
            id: 'ion',
            prefKey: 'ion',
            label: 'Ion',
            mode: _PlaybackMode.sniffer,
            embedUrl: backupUrl,
          ),
        );
      }

      final secondUrl = session.embedUrls['second'];
      if (secondUrl != null && secondUrl.isNotEmpty) {
        out.add(
          _ServerOption(
            id: 'torch',
            prefKey: 'torch',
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
      case _PlaybackMode.sniffer:
        return context.tr('WebView 嗅探', 'WebView stream');
      case _PlaybackMode.webView:
        return context.tr('网页兜底', 'Web player');
    }
  }

  Future<void> _activateOption(int index) async {
    if (_resolving || index < 0 || index >= _options.length) return;
    final option = _options[index];
    final generation = _beginMediaChange();
    setState(() {
      _selectedOptionIndex = index;
      _altOriginIndex = 0;
      _sniffedM3u8 = null;
    });

    try {
      switch (option.mode) {
        case _PlaybackMode.localFile:
          final task = option.cachedTask;
          if (task == null || task.localPlaylistPath.isEmpty) return;
          await _openLocalCachedTask(task, generation);
        case _PlaybackMode.nativeHls:
          final srcIdx = option.nativeIndex ?? 0;
          final sources = _session?.nativeSources ?? const [];
          if (srcIdx < 0 || srcIdx >= sources.length) return;
          await _openNativeSource(
            sources[srcIdx],
            generation,
            probeTimeout: const Duration(seconds: 10),
          );
        case _PlaybackMode.sniffer:
        case _PlaybackMode.webView:
          if (!_supportsWebPlayer) return;
          final embedUrl = option.embedUrl;
          if (embedUrl == null || embedUrl.isEmpty) return;
          final sniff = option.mode == _PlaybackMode.sniffer;
          await _openWebView(embedUrl, generation, autoSwitchOnSniff: sniff);
          if (sniff) {
            _startProbeTimer(generation, timeout: const Duration(seconds: 12));
          }
      }
    } catch (_) {
      if (_isCurrentMedia(generation)) rethrow;
    }
  }

  Future<void> _openLocalCachedTask(
    DownloadTaskRecord task,
    int generation,
  ) async {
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
    Duration? probeTimeout,
  }) async {
    final media = Media(
      overrideUrl ?? source.m3u8Url,
      httpHeaders: source.headers,
    );
    if (!await _openNativeMedia(media, generation)) return;
    if (probeTimeout != null) {
      _startProbeTimer(generation, timeout: probeTimeout);
    }
    await _applyPrimarySubtitle(source.subtitles, generation);
  }

  Future<bool> _openNativeMedia(Media media, int generation) async {
    if (!_isCurrentMedia(generation)) return false;
    setState(() {
      _webViewActive = false;
      _webFullscreen = false;
      _resolveError = null;
    });
    await _player.open(media, play: true);
    if (!_isCurrentMedia(generation)) return false;
    _nativeGeneration = generation;
    await _player.setRate(_playbackRate);
    return _isCurrentMedia(generation);
  }

  Future<void> _applyPrimarySubtitle(
    List<SubtitleItem> subtitles,
    int generation,
  ) async {
    if (!_isCurrentMedia(generation)) return;
    _subtitleRequest++;
    final list = List<SubtitleItem>.from(subtitles);
    _availableSubtitles = list;
    _subListNotifier.value = List<SubtitleItem>.unmodifiable(list);

    if (list.isEmpty) {
      _selectedSubtitleIndex = -1;
      _subIndexNotifier.value = -1;
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }

    var targetIndex = 0;
    for (var i = 0; i < list.length; i++) {
      final s = list[i];
      final l = '${s.label} ${s.lang}'.toLowerCase();
      if (l.contains('english') || l == 'en' || l.startsWith('en-')) {
        targetIndex = i;
        break;
      }
    }

    if (_subtitlesEnabled) {
      await _selectSubtitleTrack(targetIndex);
    } else {
      _selectedSubtitleIndex = -1;
      _subIndexNotifier.value = -1;
      await _player.setSubtitleTrack(SubtitleTrack.no());
    }
  }

  Future<void> _selectSubtitleTrack(int index) async {
    final request = ++_subtitleRequest;
    bool current() => mounted && request == _subtitleRequest;
    if (index < 0 || index >= _availableSubtitles.length) {
      _subtitlesEnabled = false;
      _selectedSubtitleIndex = -1;
      _subIndexNotifier.value = -1;
      await _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }

    _subtitlesEnabled = true;
    _selectedSubtitleIndex = index;
    _subIndexNotifier.value = index;

    var target = _availableSubtitles[index];
    var vtt = target.vttData;
    if (vtt == null || vtt.trim().isEmpty) {
      // A previous episode can have a subtitle at the same index. Never put
      // late text into the new episode's menu, player or screenshot.
      try {
        vtt = await widget.controller.resolver.fetchSubtitleVtt(target.url);
      } catch (_) {
        vtt = null;
      }
      if (!current()) return;
      if (vtt != null && vtt.trim().isNotEmpty) {
        target = target.copyWith(vttData: vtt);
        _availableSubtitles[index] = target;
        _subListNotifier.value = List<SubtitleItem>.unmodifiable(
          _availableSubtitles,
        );
      }
    }

    if (!current() || _selectedSubtitleIndex != index) return;
    if (vtt != null && vtt.trim().isNotEmpty) {
      await _player.setSubtitleTrack(
        SubtitleTrack.data(vtt, title: target.label, language: target.lang),
      );
    } else {
      _selectedSubtitleIndex = -1;
      _subIndexNotifier.value = -1;
      await _player.setSubtitleTrack(SubtitleTrack.no());
    }
  }

  Future<void> _setPlaybackRate(double rate) async {
    _playbackRate = rate;
    _rateNotifier.value = rate;
    await _player.setRate(rate);
  }

  Future<void> _handleNativeFailover() async {
    if (_resolving ||
        _selectedOptionIndex < 0 ||
        _selectedOptionIndex >= _options.length) {
      return;
    }
    final opt = _options[_selectedOptionIndex];
    if (opt.mode == _PlaybackMode.nativeHls && _session != null) {
      final srcIdx = opt.nativeIndex ?? 0;
      if (srcIdx >= 0 && srcIdx < _session!.nativeSources.length) {
        final src = _session!.nativeSources[srcIdx];
        final altUrl = src.alternateUrl(_altOriginIndex);
        if (altUrl != null) {
          _altOriginIndex++;
          final generation = _beginMediaChange();
          try {
            await _openNativeSource(
              src,
              generation,
              overrideUrl: altUrl,
              probeTimeout: const Duration(seconds: 8),
            );
          } catch (_) {
            if (!_isCurrentMedia(generation)) return;
            await _advanceToNextPlayableOption(markCurrentFailed: true);
          }
          return;
        }
      }
    }

    await _advanceToNextPlayableOption(markCurrentFailed: true);
  }

  Future<void> _advanceToNextPlayableOption({
    required bool markCurrentFailed,
  }) async {
    if (_selectedOptionIndex >= 0 && _selectedOptionIndex < _options.length) {
      if (markCurrentFailed) {
        _failedOptionKeys.add(_options[_selectedOptionIndex].prefKey);
      }
    }
    for (var i = 0; i < _options.length; i++) {
      if (i == _selectedOptionIndex) continue;
      final candidate = _options[i];
      if (!_failedOptionKeys.contains(candidate.prefKey)) {
        await _activateOption(i);
        return;
      }
    }
    _cancelProbeTimer();
  }

  bool _isAllowedHost(String url) {
    if (url.startsWith('about:') || url.startsWith('data:')) return true;
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    for (final allowed in _allowedHosts) {
      if (host == allowed || host.endsWith('.$allowed')) {
        return true;
      }
    }
    return false;
  }

  Future<void> _openWebView(
    String url,
    int generation, {
    required bool autoSwitchOnSniff,
  }) async {
    if (!_supportsWebPlayer || !_isCurrentMedia(generation)) return;
    if (!await _webTransition.waitUntilInline() ||
        !_isCurrentMedia(generation)) {
      return;
    }
    try {
      await _player.stop();
    } catch (_) {}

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
    await controller.addJavaScriptChannel(
      'ShioriSniffer',
      onMessageReceived: (message) {
        if (!_isCurrentMedia(generation)) return;
        final candidate = message.message.trim();
        if (candidate.isEmpty ||
            !candidate.startsWith('http') ||
            _sniffedM3u8 == candidate) {
          return;
        }
        setState(() => _sniffedM3u8 = candidate);
        _cancelProbeTimer();
        if (autoSwitchOnSniff &&
            _webViewActive &&
            identical(_webController, controller)) {
          unawaited(_openSniffedNative(candidate, referer: url));
        }
      },
    );
    void injectSniffer(String _) {
      if (_isCurrentMedia(generation)) {
        unawaited(controller.runJavaScript(_snifferScript).catchError((_) {}));
      }
    }

    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) => _isAllowedHost(request.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageStarted: injectSniffer,
        onPageFinished: injectSniffer,
      ),
    );
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      try {
        await platform.setMediaPlaybackRequiresUserGesture(false);
        await platform.setCustomWidgetCallbacks(
          onShowCustomWidget:
              (Widget customWidget, OnHideCustomWidgetCallback onHideCallback) {
                if (!_isCurrentMedia(generation)) {
                  onHideCallback();
                  return;
                }
                controller
                    .runJavaScript(r'''
(function() {
  try {
    var v = document.querySelector('video');
    window.__shioriWasPlaying = !!(v && !v.paused && !v.ended);
  } catch (_) {}
})();
''')
                    .catchError((_) {});
                setState(() {
                  _webCustomFullscreenView = customWidget;
                  _webCustomHideCallback = onHideCallback;
                  _webFullscreen = true;
                });
                _applyWebFullscreenChrome(true);
              },
          onHideCustomWidget: () {
            if (!_isCurrentMedia(generation)) return;
            setState(() {
              _webCustomFullscreenView = null;
              _webCustomHideCallback = null;
              _webFullscreen = false;
            });
            _applyWebFullscreenChrome(false);
            _recoverWebVideoAfterResize();
          },
        );
      } catch (_) {}
    }

    if (!_isCurrentMedia(generation)) return;
    await controller.loadRequest(
      Uri.parse(url),
      headers: const {
        'Referer': 'https://9anime.ms/',
        'User-Agent': StreamResolver.mobileUserAgent,
      },
    );

    if (!_isCurrentMedia(generation) ||
        !await _webTransition.waitUntilInline() ||
        !_isCurrentMedia(generation)) {
      return;
    }
    setState(() {
      _webController = controller;
      _webViewGlobalKey = GlobalKey();
      _webCustomFullscreenView = null;
      _webCustomHideCallback = null;
      _webViewActive = true;
      _resolveError = null;
    });
    final candidate = _sniffedM3u8;
    if (autoSwitchOnSniff && candidate != null) {
      unawaited(_openSniffedNative(candidate, referer: url));
    }
  }

  Future<void> _openSniffedNative(
    String m3u8Url, {
    required String referer,
  }) async {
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
    final generation = _beginMediaChange();
    try {
      await _openNativeSource(sniffedSource, generation);
    } catch (_) {
      if (!_isCurrentMedia(generation)) return;
      await _advanceToNextPlayableOption(markCurrentFailed: true);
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
              : DeviceOrientation.values,
        ),
        SystemChrome.setEnabledSystemUIMode(
          fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        ),
      ]);
    } on PlatformException {
      // Android may reject an orientation change while leaving the player.
    } on MissingPluginException {
      // The activity can already be detached.
    }
  }

  /// Gently recovers an HTML5 `<video>` element if Android WebView surface
  /// resize / orientation change paused or froze its MediaCodec output surface.
  /// Only acts when the video was actively playing right before toggling.
  void _recoverWebVideoAfterResize() {
    final ctrl = _webController;
    if (ctrl == null || !_webViewActive) return;
    final generation = _mediaGeneration;
    Future<void>.delayed(const Duration(milliseconds: 340), () {
      if (!_isCurrentMedia(generation) ||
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

  void _toggleWebFullscreen() {
    // If inside an HTML5 custom fullscreen view (e.g. web player's own ⛶ icon),
    // ask WebView to exit it cleanly so both DOM and Flutter state stay in sync.
    if (_webFullscreen && _webCustomHideCallback != null) {
      final cb = _webCustomHideCallback;
      _webCustomHideCallback = null;
      setState(() {
        _webCustomFullscreenView = null;
        _webFullscreen = false;
      });
      _applyWebFullscreenChrome(false);
      cb?.call();
      _recoverWebVideoAfterResize();
      return;
    }

    // Snapshot whether <video> is currently playing before rotating/resizing.
    _webController
        ?.runJavaScript(r'''
(function() {
  try {
    var v = document.querySelector('video');
    window.__shioriWasPlaying = !!(v && !v.paused && !v.ended);
  } catch (_) {}
})();
''')
        .catchError((_) {});

    final next = !_webFullscreen;
    setState(() => _webFullscreen = next);
    _applyWebFullscreenChrome(next);
    _recoverWebVideoAfterResize();
  }

  void _switchAudio(AudioTrack track) {
    if (track == _currentAudio) return;
    final resumePos = _position.inSeconds;
    _persistProgressNow();
    setState(() => _currentAudio = track);
    widget.controller.setPreferredAudio(track);
    _resolveAndPlay(preservePositionSeconds: resumePos > 2 ? resumePos : null);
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
      _pendingSeekSeconds = null;
      _nextSyncAttempt = null;
    });
    _resolveAndPlay(preservePositionSeconds: null);
  }

  void _seekBy(int deltaSeconds) {
    if (_webViewActive) return;
    final maxSec = _duration.inSeconds;
    final nextSec = (_position.inSeconds + deltaSeconds).clamp(
      0,
      maxSec > 0 ? maxSec : 999999,
    );
    _player.seek(Duration(seconds: nextSec));
  }

  Future<void> _openServerSheet() async {
    if (_resolving || _options.isEmpty) return;
    final resolveToken = _resolveToken;
    final preferredKey = widget.controller.preferredSourceFor(_effectiveSlug);
    final chosen = await showNouveauSelectOptionSheet<int>(
      context: context,
      title: context.tr('选择播放线路', 'Choose a source'),
      selectedValue: _selectedOptionIndex,
      options: List<NouveauSelectOption<int>>.generate(_options.length, (
        index,
      ) {
        final opt = _options[index];
        final iconData = opt.mode == _PlaybackMode.localFile
            ? Icons.offline_pin_rounded
            : opt.mode == _PlaybackMode.nativeHls
            ? Icons.hd_rounded
            : opt.mode == _PlaybackMode.sniffer
            ? Icons.radar_rounded
            : Icons.public_rounded;
        final isPreferred = preferredKey != null && opt.prefKey == preferredKey;
        final tag = isPreferred
            ? (context.isChinese
                  ? '${_modeDescription(opt.mode)} · 本番偏好'
                  : '${_modeDescription(opt.mode)} · Preferred for this title')
            : _modeDescription(opt.mode);
        return NouveauSelectOption<int>(
          value: index,
          label: opt.label,
          tag: tag,
          icon: iconData,
        );
      }),
    );
    if (chosen != null &&
        mounted &&
        resolveToken == _resolveToken &&
        !_resolving &&
        chosen < _options.length) {
      _failedOptionKeys.clear();
      final opt = _options[chosen];
      if (_effectiveSlug.isNotEmpty) {
        unawaited(
          widget.controller.setPreferredSource(_effectiveSlug, opt.prefKey),
        );
      }
      await _activateOption(chosen);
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
        _notice(
          context.tr('字幕样式仅在本次播放生效', 'Style applied to this playback only.'),
        );
      }
    }
  }

  void _notice(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  bool get _hasFrame =>
      !_webViewActive &&
      !_resolving &&
      _nativeGeneration == _mediaGeneration &&
      _resolveError == null &&
      (_player.state.width ?? 0) > 1 &&
      (_player.state.height ?? 0) > 1;

  Future<void> _enterSmallWindow(BuildContext host) async {
    if (!_hasFrame || _capturing) {
      _notice(host.tr('请等视频画面出现', 'Wait for a video frame.'));
      return;
    }
    final state = _player.state;
    final size = Size(state.width!.toDouble(), state.height!.toDouble());
    final texture = _videoController?.notifier.value;
    final source =
        texture?.id.value != null && texture?.rect.value?.size == size
        ? cinemaSourceHint(host, size)
        : null;
    final ok = await _window.enter(
      aspect: size.aspectRatio,
      source: source,
      playing: state.playing,
      chinese: host.isChinese,
      control: (button) {
        if (!mounted || _webViewActive) return;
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
      },
    );
    if (!ok && mounted) {
      _notice(
        context.tr('无法打开小窗，请检查画中画权限', 'Check picture-in-picture permission.'),
      );
    }
  }

  Future<void> _capture(BuildContext host) async {
    if (_capturing) return;
    if (!_hasFrame) {
      _notice(host.tr('请等视频画面出现', 'Wait for a video frame.'));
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
      if (mounted) _notice(context.tr('暂时无法截图', 'Could not capture a frame.'));
    } finally {
      _capturing = false;
      if (resume &&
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
              if (_isCurrentMedia(generation)) _selectSubtitleTrack(index);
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

  Widget _nativeControls(VideoState state) => Builder(
    builder: (host) {
      if (isFullscreen(host)) {
        _webTransition.trackFullscreenRoute(ModalRoute.of(host));
      }
      return CinemaControls(
        video: state,
        player: _player,
        window: _window,
        style: _captionStyle,
        title: _headerTitleNotifier,
        speed: _buildSpeedPopupButton(),
        subtitles: _buildSubtitlePopupButton(host),
        next: _buildNextEpisodeHudButton(),
        seek: _seekBy,
        capture: _capture,
        float: _enterSmallWindow,
      );
    },
  );

  Future<void> _enterNativeFullscreen() {
    _webTransition.fullscreenEntered();
    return defaultEnterNativeFullscreen();
  }

  Future<void> _exitNativeFullscreen() {
    final exit = defaultExitNativeFullscreen();
    _webTransition.fullscreenExited();
    return exit;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_webFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _webFullscreen) {
          _toggleWebFullscreen();
        }
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.controller, _window]),
        builder: (context, _) {
          _syncControlNotifiers();

          if (_webViewActive && _webFullscreen) {
            return Scaffold(
              backgroundColor: Colors.black,
              body: _buildWebViewStage(context),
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
            consoleSidebar: _buildBelowStage(context, showTitleHeader: false),
            portraitConsole: _buildBelowStage(context, showTitleHeader: true),
          );
        },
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
            Video(
              controller: controller,
              controls: _nativeControls,
              fill: Colors.black,
              onEnterFullscreen: _enterNativeFullscreen,
              onExitFullscreen: _exitNativeFullscreen,
              // The same scalable layer handles inline, fullscreen and PiP.
              subtitleViewConfiguration: const SubtitleViewConfiguration(
                visible: false,
              ),
            ),
          // Initial stream resolution indicator
          if (_resolving) const NouveauCinemaLoadingOverlay(),

          // Stream resolution error retry overlay
          if (_resolveError != null && !_resolving)
            NouveauCinemaRetryPill(
              onTap: () => _resolveAndPlay(preservePositionSeconds: null),
            ),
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
    // Pure unobstructed WebView surface—never permanently overlap the web player's
    // own title bar, back button, or fullscreen controls.
    // All secondary controls (切回原生 HLS / 全屏) live cleanly in the below-stage
    // console when not fullscreen; in fullscreen, system Back exits via PopScope.
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_webController != null) _buildWebViewSurface(),
          if (_webCustomFullscreenView != null)
            Positioned.fill(child: _webCustomFullscreenView!),
          if (_webFullscreen)
            NouveauWebFullscreenExitButton(onTap: _toggleWebFullscreen),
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
                onTap: _options.isEmpty ? null : _openServerSheet,
              ),
              NouveauTheaterRoutePill(
                icon: Icons.view_sidebar_rounded,
                iconColor: scheme.primary,
                highlighted: _sidebarOpen,
                label: _sidebarOpen
                    ? context.tr('收起选集', 'Hide episodes')
                    : context.tr('展开选集', 'Show episodes'),
                onTap: () => setState(() => _sidebarOpen = !_sidebarOpen),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _downloadCurrentEpisode(int epNum, String epTitle, String showTitle) {
    final prev =
        widget.controller.progressFor(_effectiveSlug) ?? widget.initialProgress;
    widget.controller.downloads.enqueueEpisode(
      animeSlug: _effectiveSlug,
      infoUrl: _detail?.infoUrl ?? widget.infoUrl ?? prev?.infoUrl ?? '',
      enTitle:
          _session?.enTitle ?? _detail?.enTitle ?? prev?.enTitle ?? showTitle,
      jpTitle:
          _session?.jpTitle ?? _detail?.jpTitle ?? prev?.jpTitle ?? showTitle,
      posterUrl: _detail?.posterUrl ?? prev?.posterUrl ?? '',
      backdropUrl: _detail?.backdropUrl ?? prev?.backdropUrl ?? '',
      episode: EpisodeItem(
        number: epNum,
        title: epTitle.isNotEmpty ? epTitle : 'Episode $epNum',
        watchUrl: _currentWatchUrl,
      ),
      audio: _currentAudio,
    );
  }

  Widget _buildDownloadPill(int epNum, String epTitle, String showTitle) {
    final downloads = widget.controller.downloads;
    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        final scheme = context.nouveau.scheme;
        final currentDownload = downloads.taskFor(
          _effectiveSlug,
          epNum,
          _currentAudio,
        );
        final cacheLabel = currentDownload == null
            ? context.tr('缓存本集', 'Download')
            : currentDownload.isCompleted
            ? context.tr('已缓存', 'Downloaded')
            : currentDownload.isActive
            ? (context.isChinese
                  ? '取消 ${(currentDownload.progress * 100).round()}%'
                  : 'Cancel ${(currentDownload.progress * 100).round()}%')
            : context.tr('重试缓存', 'Retry download');

        return NouveauTheaterRoutePill(
          icon: currentDownload?.isCompleted == true
              ? Icons.offline_pin_rounded
              : currentDownload?.isActive == true
              ? Icons.close_rounded
              : Icons.download_rounded,
          iconColor: currentDownload?.isActive == true
              ? scheme.error
              : scheme.primary,
          label: cacheLabel,
          onTap: currentDownload?.isCompleted == true
              ? null
              : currentDownload?.isActive == true
              ? () => downloads.cancelTask(currentDownload!.id)
              : () => _downloadCurrentEpisode(epNum, epTitle, showTitle),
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
    final epTitle = _session?.episodeTitle ?? '';
    final showEpTitle =
        epTitle.isNotEmpty && epTitle.toLowerCase() != 'episode $epNum';
    final epLine = epNum <= 0
        ? context.tr('正在识别集数…', 'Finding episode…')
        : showEpTitle
        ? (context.isChinese
              ? '第 $epNum 集 · $epTitle'
              : 'Episode $epNum · $epTitle')
        : (context.isChinese ? '第 $epNum 集' : 'Episode $epNum');

    final activeOption =
        (_selectedOptionIndex >= 0 && _selectedOptionIndex < _options.length)
        ? _options[_selectedOptionIndex]
        : null;
    final activeServerLabel =
        activeOption?.label ?? context.tr('加载中', 'Loading');
    final nextUrl = _nextEpisodeWatchUrl();

    final rawEpisodes = _detail?.episodes ?? const <EpisodeItem>[];
    final progress =
        widget.controller.progressFor(_effectiveSlug) ?? widget.initialProgress;
    final watchedSet = progress?.watchedEpisodes ?? const <int>{};
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      child: Column(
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
            const SizedBox(height: 14),
          ],

          // App-styled Theater Console Card
          NouveauTheaterConsoleCard(
            radius: 24,
            children: [
              // Audio Track Row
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

              // Playback Server Row + Quick Next Episode
              NouveauTheaterConsoleRow(
                icon: Icons.dns_rounded,
                label: context.tr('播放线路', 'Playback source'),
                trailing: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    NouveauTheaterRoutePill(
                      label: '$activeServerLabel ▾',
                      onTap: _options.isEmpty ? null : _openServerSheet,
                    ),
                    if (_webViewActive && _sniffedM3u8 != null)
                      NouveauTheaterRoutePill(
                        label: context.tr('切回原生 HLS', 'Use direct HLS'),
                        goldAccent: true,
                        onTap: () => _openSniffedNative(
                          _sniffedM3u8!,
                          referer:
                              _options[_selectedOptionIndex].embedUrl ??
                              _currentWatchUrl,
                        ),
                      ),
                    if (_webViewActive)
                      NouveauTheaterRoutePill(
                        icon: Icons.fullscreen_rounded,
                        label: context.tr('全屏', 'Full screen'),
                        onTap: _toggleWebFullscreen,
                      ),
                    if (_effectiveSlug.isNotEmpty && epNum > 0)
                      _buildDownloadPill(epNum, epTitle, showTitle),
                    NouveauTheaterRoutePill(
                      icon: Icons.share_rounded,
                      label: context.tr('分享', 'Share'),
                      onTap: () {
                        final alId = _aniListId;
                        final alUrl = alId != null && alId > 0
                            ? 'https://anilist.co/anime/$alId'
                            : (_detail?.anilistUrl ?? '');
                        ShioriShare.showShareSheet(
                          context,
                          title: showTitle.isNotEmpty ? showTitle : 'Shiori',
                          episodeLabel: epNum > 0
                              ? (context.isChinese
                                    ? '第 $epNum 集'
                                    : 'Episode $epNum')
                              : null,
                          primaryUrl:
                              _detail?.infoUrl ??
                              widget.infoUrl ??
                              _currentWatchUrl,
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
                              widget.controller.isAniListAuthenticated &&
                                  epNum > 0
                              ? () => showAniListPostActivitySheet(
                                  context,
                                  widget.controller,
                                  defaultText: alUrl.isNotEmpty
                                      ? 'Watching [$showTitle]($alUrl) — EP $epNum'
                                      : 'Watching $showTitle — EP $epNum',
                                )
                              : null,
                        );
                      },
                    ),
                    if (nextUrl.isNotEmpty)
                      NouveauTheaterPrimaryPill(
                        label: context.tr('下一集', 'Next episode'),
                        onTap: () => _switchEpisode(nextUrl),
                      ),
                  ],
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

          AniListSourceRecommendations(
            controller: widget.controller,
            media: _aniListMatch.media,
            fallback: _detail?.similar ?? const [],
            sourceTitle: showTitle,
            resolving: _aniListMatch.loading,
            compact: true,
            onRetry: _aniListMatch.failed ? _loadAniListRecommendations : null,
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
      ),
    );
  }
}
