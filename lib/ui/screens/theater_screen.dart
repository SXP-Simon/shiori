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

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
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
  return <T>[
    options[idx],
    ...options.take(idx),
    ...options.skip(idx + 1),
  ];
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
    this.initialProgress,
    this.initialAudio,
  });

  final AppController controller;
  final String watchUrl;
  final String? infoUrl;
  final AnimeDetail? animeDetail;
  final WatchProgress? initialProgress;
  final AudioTrack? initialAudio;

  @override
  State<TheaterScreen> createState() => _TheaterScreenState();
}

class _TheaterScreenState extends State<TheaterScreen> {
  static const List<double> _speedSteps = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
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

  late final Player _player;
  late final VideoController _videoController;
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
  List<AniListRelatedItem> _anilistRecs = const [];
  bool _recsRequested = false;
  List<_ServerOption> _options = const [];
  int _selectedOptionIndex = 0;

  bool _resolving = true;
  String? _resolveError;
  int _resolveToken = 0;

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
  final Set<int> _syncedAniListEpisodes = <int>{};

  // Episode list state
  bool _sidebarOpen = true;

  @override
  void initState() {
    super.initState();
    _currentWatchUrl = widget.watchUrl;
    _detail = widget.animeDetail;
    _currentAudio = widget.initialAudio ??
        widget.initialProgress?.audio ??
        widget.controller.preferredAudio;

    _player = Player();
    _videoController = VideoController(_player);
    _bindPlayerStreams();
    _syncControlNotifiers();

    _enableWakelock();
    _startProgressTimer();
    _loadDetailIfMissing();
    _resolveAndPlay(preservePositionSeconds: null);
    if (_detail != null) {
      _loadAniListRecommendations();
    }
  }

  Future<void> _loadAniListRecommendations() async {
    if (_recsRequested) return;
    final alId = _session?.anilistId ?? _detail?.anilistId;
    final malId = _detail?.malId;
    final title = _detail?.enTitle ??
        _session?.enTitle ??
        widget.initialProgress?.enTitle ??
        '';
    if (alId == null && malId == null && title.trim().isEmpty) return;
    _recsRequested = true;
    try {
      final token = widget.controller.anilistToken;
      final media = await widget.controller.anilist.fetchMedia(
        id: alId,
        malId: malId,
        search: (alId == null && malId == null) ? title.trim() : null,
        token: token.isNotEmpty ? token : null,
        includeRecommendations: true,
      );
      if (!mounted || media == null || media.recommendations.isEmpty) return;
      setState(() => _anilistRecs = media.recommendations);
    } catch (_) {}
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

  void _openAnimeDetail() {
    final infoUrl = _resolveInfoUrl();
    if (infoUrl.isEmpty) return;
    _persistProgressNow();
    try {
      _player.pause();
    } catch (_) {}
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailScreen(
          controller: widget.controller,
          infoUrl: infoUrl,
          initialItem: _detail?.toCardItem(),
        ),
      ),
    );
  }

  Future<void> _loadDetailIfMissing() async {
    if (_detail != null) return;
    final infoUrl = _resolveInfoUrl();
    if (infoUrl.isEmpty) return;
    try {
      final fetched = await widget.controller.client.fetchDetail(infoUrl);
      if (!mounted || _detail != null) return;
      setState(() {
        _detail = fetched;
      });
      _syncControlNotifiers();
      _loadAniListRecommendations();
    } catch (_) {}
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _cancelProbeTimer();
    _persistProgressNow();
    for (final sub in _subs) {
      sub.cancel();
    }
    _rateNotifier.dispose();
    _subIndexNotifier.dispose();
    _subListNotifier.dispose();
    _nextUrlNotifier.dispose();
    _headerTitleNotifier.dispose();
    _player.dispose();
    _restoreSystemChrome();
    _disableWakelock();
    super.dispose();
  }

  void _enableWakelock() {
    try {
      WakelockPlus.enable();
    } catch (_) {}
  }

  void _disableWakelock() {
    try {
      WakelockPlus.disable();
    } catch (_) {}
  }

  void _restoreSystemChrome() {
    if (!Platform.isAndroid) return;
    try {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } catch (_) {}
  }

  void _cancelProbeTimer() {
    _probeToken++;
    _probeTimer?.cancel();
    _probeTimer = null;
  }

  void _startProbeTimer({required Duration timeout}) {
    _cancelProbeTimer();
    final currentProbeToken = _probeToken;
    final currentResolveToken = _resolveToken;
    _probeTimer = Timer(timeout, () {
      if (!mounted ||
          currentProbeToken != _probeToken ||
          currentResolveToken != _resolveToken) {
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
      _player.stream.error.listen((_) {
        if (!mounted || _webViewActive) return;
        _handleNativeFailover();
      }),
    );
  }

  void _maybeAutoSyncAniList() {
    if (!widget.controller.isAniListAuthenticated ||
        !widget.controller.anilistAutoSync) {
      return;
    }
    final durSec = _duration.inSeconds;
    final posSec = _position.inSeconds;
    if (durSec < 60 || posSec <= 0) return;
    if (posSec / durSec < 0.8) return;

    final epNum = _currentEpisodeNumber;
    final mediaId = _session?.anilistId ?? _detail?.anilistId;
    if (mediaId == null || mediaId <= 0 || epNum <= 0) return;
    if (!_syncedAniListEpisodes.add(epNum)) return;

    unawaited(
      widget.controller
          .syncAniListProgress(
            mediaId: mediaId,
            episodeNumber: epNum,
            totalEpisodes: _detail?.episodes.length,
          )
          .catchError((_) => null),
    );
  }

  void _syncControlNotifiers() {
    final lang = widget.controller.titleLanguage;
    final showTitle = _session?.titleFor(lang) ??
        widget.animeDetail?.titleFor(lang) ??
        widget.initialProgress?.titleFor(lang) ??
        '';
    final epNum = _currentEpisodeNumber;
    _headerTitleNotifier.value =
        showTitle.isNotEmpty ? 'EP $epNum · $showTitle' : 'EP $epNum';
    _nextUrlNotifier.value = _nextEpisodeWatchUrl();
  }

  void _startProgressTimer() {
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _persistProgressNow();
    });
  }

  String get _effectiveSlug {
    if (_session != null && _session!.animeSlug.isNotEmpty) {
      return _session!.animeSlug;
    }
    if (widget.animeDetail != null && widget.animeDetail!.slug.isNotEmpty) {
      return widget.animeDetail!.slug;
    }
    if (widget.initialProgress != null &&
        widget.initialProgress!.slug.isNotEmpty) {
      return widget.initialProgress!.slug;
    }
    return '';
  }

  void _persistProgressNow() {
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

    widget.controller.saveProgress(progress);
  }

  int get _currentEpisodeNumber {
    if (_session != null) return _session!.episodeNumber;
    final episodes = _detail?.episodes;
    if (episodes != null) {
      for (final ep in episodes) {
        if (ep.watchUrl == _currentWatchUrl) return ep.number;
      }
    }
    return widget.initialProgress?.episodeNumber ?? 1;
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
    final token = ++_resolveToken;
    _cancelProbeTimer();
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
      _availableSubtitles = const [];
      _selectedSubtitleIndex = -1;
    });
    _subListNotifier.value = const [];
    _subIndexNotifier.value = -1;
    _syncControlNotifiers();

    try {
      await _player.stop();
    } catch (_) {}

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
        label: '离线缓存',
        mode: _PlaybackMode.localFile,
        cachedTask: cachedTask,
      );
      int? resumeSec = preservePositionSeconds;
      if (resumeSec == null) {
        final saved = widget.controller.progressFor(_effectiveSlug) ??
            widget.initialProgress;
        if (saved != null &&
            saved.episodeNumber == cachedTask.episodeNumber &&
            saved.positionSeconds > 5) {
          resumeSec = saved.positionSeconds;
        }
      }
      setState(() {
        _options = [localOption];
        _selectedOptionIndex = 0;
        _pendingSeekSeconds = resumeSec;
        _resolving = false;
      });
      _syncControlNotifiers();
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
        final saved = widget.controller.progressFor(session.animeSlug) ??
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
        setState(() => _resolveError = '暂无可用播放源');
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

    if (Platform.isAndroid) {
      // Prioritize Web fallback ahead of WebView sniffers (Ion / Torch)
      final webUrl = session.embedUrls['main'] ??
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
    if (trimmed.isEmpty) return '线路 ${index + 1}';
    final numMatch = RegExp(r'(\d+)').firstMatch(trimmed);
    if (trimmed.toLowerCase().contains('server') && numMatch != null) {
      return 'Server ${numMatch.group(1)}';
    }
    return trimmed;
  }

  String _modeDescription(_PlaybackMode mode) {
    switch (mode) {
      case _PlaybackMode.localFile:
        return '本地离线播放';
      case _PlaybackMode.nativeHls:
        return '原生 HLS 直连';
      case _PlaybackMode.sniffer:
        return 'WebView 嗅探';
      case _PlaybackMode.webView:
        return '网页兜底';
    }
  }

  Future<void> _activateOption(int index) async {
    if (index < 0 || index >= _options.length) return;
    _cancelProbeTimer();
    final option = _options[index];
    setState(() {
      _selectedOptionIndex = index;
      _altOriginIndex = 0;
      _sniffedM3u8 = null;
    });

    switch (option.mode) {
      case _PlaybackMode.localFile:
        final task = option.cachedTask;
        if (task == null || task.localPlaylistPath.isEmpty) return;
        await _openLocalCachedTask(task);
      case _PlaybackMode.nativeHls:
        final srcIdx = option.nativeIndex ?? 0;
        final sources = _session?.nativeSources ?? const [];
        if (srcIdx < 0 || srcIdx >= sources.length) return;
        await _openNativeSource(sources[srcIdx]);
        _startProbeTimer(timeout: const Duration(seconds: 10));
      case _PlaybackMode.sniffer:
        if (!Platform.isAndroid) return;
        final embedUrl = option.embedUrl;
        if (embedUrl == null || embedUrl.isEmpty) return;
        await _openAndroidWebView(
          embedUrl,
          autoSwitchOnSniff: true,
        );
        _startProbeTimer(timeout: const Duration(seconds: 12));
      case _PlaybackMode.webView:
        if (!Platform.isAndroid) return;
        final embedUrl = option.embedUrl;
        if (embedUrl == null || embedUrl.isEmpty) return;
        await _openAndroidWebView(
          embedUrl,
          autoSwitchOnSniff: false,
        );
    }
  }

  Future<void> _openLocalCachedTask(DownloadTaskRecord task) async {
    setState(() {
      _webViewActive = false;
      _webFullscreen = false;
      _resolveError = null;
    });
    await _player.open(Media(task.localPlaylistPath), play: true);
    await _player.setRate(_playbackRate);

    final localSubs = <SubtitleItem>[];
    for (final s in task.subtitles) {
      try {
        final f = File(s.localPath);
        if (f.existsSync()) {
          final vtt = await f.readAsString();
          localSubs.add(
            SubtitleItem(
              label: s.label,
              lang: s.lang,
              url: s.localPath,
              vttData: vtt,
            ),
          );
        }
      } catch (_) {}
    }
    await _applyPrimarySubtitle(localSubs);
  }

  Future<void> _openNativeSource(
    HlsStreamSource source, {
    String? overrideUrl,
  }) async {
    setState(() {
      _webViewActive = false;
      _webFullscreen = false;
      _resolveError = null;
    });

    final url = overrideUrl ?? source.m3u8Url;
    await _player.open(
      Media(url, httpHeaders: source.headers),
      play: true,
    );
    await _player.setRate(_playbackRate);
    await _applyPrimarySubtitle(source.subtitles);
  }

  Future<void> _applyPrimarySubtitle(List<SubtitleItem> subtitles) async {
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
      vtt = await widget.controller.resolver.fetchSubtitleVtt(target.url);
      if (vtt != null && index < _availableSubtitles.length) {
        target = target.copyWith(vttData: vtt);
        _availableSubtitles[index] = target;
        _subListNotifier.value =
            List<SubtitleItem>.unmodifiable(_availableSubtitles);
      }
    }

    if (!mounted || _selectedSubtitleIndex != index) return;
    if (vtt != null && vtt.trim().isNotEmpty) {
      await _player.setSubtitleTrack(
        SubtitleTrack.data(
          vtt,
          title: target.label,
          language: target.lang,
        ),
      );
    } else {
      await _player.setSubtitleTrack(SubtitleTrack.no());
    }
  }

  Future<void> _setPlaybackRate(double rate) async {
    _playbackRate = rate;
    _rateNotifier.value = rate;
    await _player.setRate(rate);
  }

  Future<void> _handleNativeFailover() async {
    if (_selectedOptionIndex < 0 || _selectedOptionIndex >= _options.length) {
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
          await _openNativeSource(src, overrideUrl: altUrl);
          _startProbeTimer(timeout: const Duration(seconds: 8));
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

  Future<void> _openAndroidWebView(
    String url, {
    required bool autoSwitchOnSniff,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _player.stop();
    } catch (_) {}

    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(StreamResolver.mobileUserAgent)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel(
        'ShioriSniffer',
        onMessageReceived: (JavaScriptMessage message) {
          final candidate = message.message.trim();
          if (candidate.isEmpty || !candidate.startsWith('http')) return;
          if (!mounted) return;
          if (_sniffedM3u8 == candidate) return;
          setState(() => _sniffedM3u8 = candidate);
          _cancelProbeTimer();
          if (autoSwitchOnSniff && _webViewActive) {
            _openSniffedNative(candidate, referer: url);
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            if (_isAllowedHost(request.url)) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
          onPageStarted: (_) {
            _webController?.runJavaScript(_snifferScript);
          },
          onPageFinished: (_) {
            _webController?.runJavaScript(_snifferScript);
          },
        ),
      );
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      try {
        await platform.setMediaPlaybackRequiresUserGesture(false);
        await platform.setCustomWidgetCallbacks(
          onShowCustomWidget: (
            Widget customWidget,
            OnHideCustomWidgetCallback onHideCallback,
          ) {
            if (!mounted) {
              onHideCallback();
              return;
            }
            controller.runJavaScript(r'''
(function() {
  try {
    var v = document.querySelector('video');
    window.__shioriWasPlaying = !!(v && !v.paused && !v.ended);
  } catch (_) {}
})();
''').catchError((_) {});
            setState(() {
              _webCustomFullscreenView = customWidget;
              _webCustomHideCallback = onHideCallback;
              _webFullscreen = true;
            });
            _applyWebFullscreenChrome(true);
          },
          onHideCustomWidget: () {
            if (!mounted) return;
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

    await controller.loadRequest(
      Uri.parse(url),
      headers: const {
        'Referer': 'https://9anime.ms/',
        'User-Agent': StreamResolver.mobileUserAgent,
      },
    );

    if (!mounted) return;
    setState(() {
      _webController = controller;
      _webViewGlobalKey = GlobalKey();
      _webCustomFullscreenView = null;
      _webCustomHideCallback = null;
      _webViewActive = true;
      _resolveError = null;
    });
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
    await _openNativeSource(sniffedSource);
  }

  void _applyWebFullscreenChrome(bool fullscreen) {
    if (!Platform.isAndroid) return;
    try {
      if (fullscreen) {
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    } catch (_) {}
  }

  /// Gently recovers an HTML5 `<video>` element if Android WebView surface
  /// resize / orientation change paused or froze its MediaCodec output surface.
  /// Only acts when the video was actively playing right before toggling.
  void _recoverWebVideoAfterResize() {
    final ctrl = _webController;
    if (ctrl == null || !_webViewActive) return;
    Future<void>.delayed(const Duration(milliseconds: 340), () {
      if (!mounted || _webController != ctrl || !_webViewActive) return;
      ctrl.runJavaScript(r'''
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
''').catchError((_) {});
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
    _webController?.runJavaScript(r'''
(function() {
  try {
    var v = document.querySelector('video');
    window.__shioriWasPlaying = !!(v && !v.paused && !v.ended);
  } catch (_) {}
})();
''').catchError((_) {});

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
    setState(() => _currentWatchUrl = watchUrl);
    _resolveAndPlay(preservePositionSeconds: null);
  }

  void _seekBy(int deltaSeconds) {
    if (_webViewActive) return;
    final maxSec = _duration.inSeconds;
    final nextSec = (_position.inSeconds + deltaSeconds)
        .clamp(0, maxSec > 0 ? maxSec : 999999);
    _player.seek(Duration(seconds: nextSec));
  }

  Future<void> _openServerSheet() async {
    if (_options.isEmpty) return;
    final preferredKey = widget.controller.preferredSourceFor(_effectiveSlug);
    final chosen = await showNouveauSelectOptionSheet<int>(
      context: context,
      title: '选择播放线路',
      selectedValue: _selectedOptionIndex,
      options: List<NouveauSelectOption<int>>.generate(_options.length, (index) {
        final opt = _options[index];
        final iconData = opt.mode == _PlaybackMode.localFile
            ? Icons.offline_pin_rounded
            : opt.mode == _PlaybackMode.nativeHls
                ? Icons.hd_rounded
                : opt.mode == _PlaybackMode.sniffer
                    ? Icons.radar_rounded
                    : Icons.public_rounded;
        final isPreferred =
            preferredKey != null && opt.prefKey == preferredKey;
        final tag = isPreferred
            ? '${_modeDescription(opt.mode)} · 本番偏好'
            : _modeDescription(opt.mode);
        return NouveauSelectOption<int>(
          value: index,
          label: opt.label,
          tag: tag,
          icon: iconData,
        );
      }),
    );
    if (chosen != null && mounted) {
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

  List<Widget> _buildCinemaTopBar() {
    return [
      Expanded(
        child: Builder(
          builder: (ctx) => ValueListenableBuilder<String>(
            valueListenable: _headerTitleNotifier,
            builder: (_, headerTitle, _) => NouveauCinemaTopBar(
              title: headerTitle,
              onBack: () {
                if (isFullscreen(ctx)) {
                  exitFullscreen(ctx);
                } else {
                  Navigator.of(ctx).maybePop();
                }
              },
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildSkipIntroButton() {
    return NouveauCinemaSkipButton(onTap: () => _seekBy(85));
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

  Widget _buildSubtitlePopupButton() {
    return ValueListenableBuilder<List<SubtitleItem>>(
      valueListenable: _subListNotifier,
      builder: (_, subList, _) => ValueListenableBuilder<int>(
        valueListenable: _subIndexNotifier,
        builder: (_, activeIndex, _) => NouveauCinemaSubtitlePopupButton(
          tracks: subList
              .map(
                (s) => NouveauCinemaSubtitleTrack(
                  label: s.label,
                  lang: s.lang,
                ),
              )
              .toList(),
          activeIndex: activeIndex,
          onSelected: _selectSubtitleTrack,
        ),
      ),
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

  MaterialDesktopVideoControlsThemeData _buildDesktopControlsTheme() {
    return MaterialDesktopVideoControlsThemeData(
      playAndPauseOnTap: true,
      toggleFullscreenOnDoublePress: true,
      modifyVolumeOnScroll: true,
      hideMouseOnControlsRemoval: true,
      shiftSubtitlesOnControlsVisibilityChange: true,
      seekBarPositionColor: NouveauColors.cinemaGold,
      seekBarThumbColor: NouveauColors.cinemaGold,
      seekBarColor: const Color(0x4DFFFFFF),
      seekBarBufferColor: const Color(0x66FFFFFF),
      seekBarHeight: 3.0,
      seekBarHoverHeight: 5.0,
      topButtonBar: _buildCinemaTopBar(),
      bottomButtonBar: [
        const MaterialDesktopPlayOrPauseButton(),
        const MaterialDesktopVolumeButton(),
        const MaterialDesktopPositionIndicator(),
        const Spacer(),
        _buildSkipIntroButton(),
        _buildSpeedPopupButton(),
        _buildSubtitlePopupButton(),
        _buildNextEpisodeHudButton(),
        const MaterialDesktopFullscreenButton(),
      ],
    );
  }

  MaterialVideoControlsThemeData _buildMobileControlsTheme() {
    return MaterialVideoControlsThemeData(
      volumeGesture: true,
      brightnessGesture: true,
      seekGesture: true,
      seekOnDoubleTap: true,
      speedUpOnLongPress: true,
      speedUpFactor: 2.0,
      shiftSubtitlesOnControlsVisibilityChange: true,
      backdropColor: const Color(0x66000000),
      seekBarPositionColor: NouveauColors.cinemaGold,
      seekBarThumbColor: NouveauColors.cinemaGold,
      topButtonBar: _buildCinemaTopBar(),
      bottomButtonBar: [
        const MaterialPositionIndicator(),
        const Spacer(),
        _buildSkipIntroButton(),
        _buildSpeedPopupButton(),
        _buildSubtitlePopupButton(),
        _buildNextEpisodeHudButton(),
        const MaterialFullscreenButton(),
      ],
    );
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
        listenable: widget.controller,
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
    final desktopTheme = _buildDesktopControlsTheme();
    final mobileTheme = _buildMobileControlsTheme();

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MaterialDesktopVideoControlsTheme(
            normal: desktopTheme,
            fullscreen: desktopTheme,
            child: MaterialVideoControlsTheme(
              normal: mobileTheme,
              fullscreen: mobileTheme,
              child: Video(
                controller: _videoController,
                controls: AdaptiveVideoControls,
                fill: Colors.black,
                onEnterFullscreen: defaultEnterNativeFullscreen,
                onExitFullscreen: defaultExitNativeFullscreen,
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  style: TextStyle(
                    height: 1.38,
                    fontSize: 38.0,
                    color: Color(0xFFFFFFFF),
                    backgroundColor: Color(0xAA000000),
                    fontWeight: FontWeight.w600,
                    fontFamilyFallback: kNouveauCjkFallback,
                    shadows: [
                      Shadow(blurRadius: 4, color: Colors.black),
                    ],
                  ),
                  padding: EdgeInsets.fromLTRB(32, 0, 32, 28),
                ),
              ),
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
    final showTitle = _session?.titleFor(lang) ??
        widget.animeDetail?.titleFor(lang) ??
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
                      '第 $epNum 集',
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
                label: '线路',
                onTap: _options.isEmpty ? null : _openServerSheet,
              ),
              NouveauTheaterRoutePill(
                icon: Icons.view_sidebar_rounded,
                iconColor: scheme.primary,
                highlighted: _sidebarOpen,
                label: _sidebarOpen ? '收起选集' : '展开选集',
                onTap: () => setState(() => _sidebarOpen = !_sidebarOpen),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBelowStage(
    BuildContext context, {
    bool showTitleHeader = true,
  }) {
    final scheme = context.nouveau.scheme;
    final textTheme = Theme.of(context).textTheme;
    final lang = widget.controller.titleLanguage;
    final showTitle = _session?.titleFor(lang) ??
        widget.animeDetail?.titleFor(lang) ??
        widget.initialProgress?.titleFor(lang) ??
        '';
    final epNum = _currentEpisodeNumber;
    final epTitle = _session?.episodeTitle ?? '';
    final showEpTitle = epTitle.isNotEmpty &&
        epTitle.toLowerCase() != 'episode $epNum';
    final epLine = showEpTitle ? '第 $epNum 集 · $epTitle' : '第 $epNum 集';

    final activeOption = (_selectedOptionIndex >= 0 &&
            _selectedOptionIndex < _options.length)
        ? _options[_selectedOptionIndex]
        : null;
    final activeServerLabel = activeOption?.label ?? '加载中';
    final nextUrl = _nextEpisodeWatchUrl();

    final rawEpisodes = _detail?.episodes ?? const <EpisodeItem>[];
    final progress = widget.controller.progressFor(_effectiveSlug) ??
        widget.initialProgress;
    final watchedSet = progress?.watchedEpisodes ?? const <int>{};
    final currentDownload = _effectiveSlug.isEmpty
        ? null
        : widget.controller.downloads
            .taskFor(_effectiveSlug, epNum, _currentAudio);
    final cacheLabel = currentDownload == null
        ? '缓存本集'
        : currentDownload.isCompleted
            ? '已缓存'
            : currentDownload.isActive
                ? '取消 ${(currentDownload.progress * 100).round()}%'
                : '重试缓存';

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
                label: '音轨',
                trailing: PrismSegmentedPill<AudioTrack>(
                  compact: true,
                  selected: _currentAudio,
                  onChanged: _switchAudio,
                  options: const [
                    PillOption(value: AudioTrack.sub, label: 'SUB 原声'),
                    PillOption(value: AudioTrack.dub, label: 'DUB 配音'),
                  ],
                ),
              ),

              // Playback Server Row + Quick Next Episode
              NouveauTheaterConsoleRow(
                icon: Icons.dns_rounded,
                label: '播放线路',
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
                        label: '切回原生 HLS',
                        goldAccent: true,
                        onTap: () => _openSniffedNative(
                          _sniffedM3u8!,
                          referer: _options[_selectedOptionIndex].embedUrl ??
                              _currentWatchUrl,
                        ),
                      ),
                    if (_webViewActive)
                      NouveauTheaterRoutePill(
                        icon: Icons.fullscreen_rounded,
                        label: '全屏',
                        onTap: _toggleWebFullscreen,
                      ),
                    if (_effectiveSlug.isNotEmpty)
                      NouveauTheaterRoutePill(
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
                                ? () => widget.controller.downloads
                                    .cancelTask(currentDownload!.id)
                                : () {
                                final prev = widget.controller
                                        .progressFor(_effectiveSlug) ??
                                    widget.initialProgress;
                                widget.controller.downloads.enqueueEpisode(
                                  animeSlug: _effectiveSlug,
                                  infoUrl: _detail?.infoUrl ??
                                      widget.infoUrl ??
                                      prev?.infoUrl ??
                                      '',
                                  enTitle: _session?.enTitle ??
                                      _detail?.enTitle ??
                                      prev?.enTitle ??
                                      showTitle,
                                  jpTitle: _session?.jpTitle ??
                                      _detail?.jpTitle ??
                                      prev?.jpTitle ??
                                      showTitle,
                                  posterUrl: _detail?.posterUrl ??
                                      prev?.posterUrl ??
                                      '',
                                  backdropUrl: _detail?.backdropUrl ??
                                      prev?.backdropUrl ??
                                      '',
                                  episode: EpisodeItem(
                                    number: epNum,
                                    title: epTitle.isNotEmpty
                                        ? epTitle
                                        : 'Episode $epNum',
                                    watchUrl: _currentWatchUrl,
                                  ),
                                  audio: _currentAudio,
                                );
                              },
                      ),
                    NouveauTheaterRoutePill(
                      icon: Icons.share_rounded,
                      label: '分享',
                      onTap: () {
                        final alId = _session?.anilistId ?? _detail?.anilistId;
                        final alUrl = alId != null && alId > 0
                            ? 'https://anilist.co/anime/$alId'
                            : (_detail?.anilistUrl ?? '');
                        ShioriShare.showShareSheet(
                          context,
                          title: showTitle.isNotEmpty ? showTitle : 'Shiori',
                          episodeLabel: '第 $epNum 集',
                          primaryUrl: _detail?.infoUrl ??
                              widget.infoUrl ??
                              _currentWatchUrl,
                          anilistUrl: alUrl.isNotEmpty ? alUrl : null,
                          malUrl: (_detail?.malUrl.isNotEmpty ?? false)
                              ? _detail!.malUrl
                              : null,
                          onPostToAniList:
                              widget.controller.isAniListAuthenticated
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
                        label: '下一集',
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
              badgeText: '共 ${rawEpisodes.length} 集',
              enableSearch: false,
              maxColumns: 6,
              onSelectEpisode: (item) =>
                  _switchEpisode((item.data as EpisodeItem).watchUrl),
            ),
          ],

          if (_anilistRecs.isNotEmpty ||
              (_detail?.similar.isNotEmpty ?? false)) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: NouveauWaveDivider(),
            ),
            PrismSectionHeader(
              title: '相似推荐',
              icon: _anilistRecs.isNotEmpty
                  ? ShioriIcons.anilist
                  : Icons.auto_awesome_rounded,
              badge: _anilistRecs.isNotEmpty ? 'AniList' : null,
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 112 / .67 + NouveauPosterLayout.captionHeight(context),
              child: NouveauDragScroll(
                child: _anilistRecs.isNotEmpty
                    ? ListView.separated(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        itemCount: _anilistRecs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) {
                          final rec = _anilistRecs[index];
                          return SizedBox(
                            width: 112,
                            child: NouveauPosterCard(
                              title: rec.title,
                              posterUrl: rec.coverUrl,
                              badgeFallback: rec.averageScore != null
                                  ? '★ ${rec.averageScore}%'
                                  : rec.format,
                              onTap: () {
                                _persistProgressNow();
                                try {
                                  _player.pause();
                                } catch (_) {}
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => AniListMediaDetailScreen(
                                      controller: widget.controller,
                                      mediaId: rec.id,
                                      initialTitle: rec.title,
                                      initialCoverUrl: rec.coverUrl,
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        },
                      )
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        itemCount: _detail!.similar.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) {
                          final item = _detail!.similar[index];
                          return SizedBox(
                            width: 112,
                            child: NouveauPosterCard(
                              title: item.titleFor(lang),
                              posterUrl: item.posterUrl,
                              fallbackUrl: item.backdropUrl,
                              subCount: item.subCount,
                              dubCount: item.dubCount,
                              badgeFallback: item.latestEp,
                              onTap: () {
                                _persistProgressNow();
                                try {
                                  _player.pause();
                                } catch (_) {}
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => AnimeDetailScreen(
                                      controller: widget.controller,
                                      infoUrl: item.infoUrl,
                                      initialItem: item,
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
