import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/theme/nouveau_ornaments.dart';
import 'package:shiori/theme/nouveau_palette.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/widgets/prism_kits.dart';
import 'package:shiori/ui/widgets/prism_press.dart';
import 'package:shiori/ui/widgets/prism_segmented_pill.dart';

enum _PlaybackMode { nativeHls, sniffer, webView }

class _ServerOption {
  const _ServerOption({
    required this.id,
    required this.label,
    required this.mode,
    this.nativeIndex,
    this.embedUrl,
  });

  final String id;
  final String label;
  final _PlaybackMode mode;
  final int? nativeIndex;
  final String? embedUrl;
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
  static const int _rangeChunkSize = 50;
  static const Color _cinemaPopupColor = Color(0xEE141418);
  static const Color _cinemaGold = Color(0xFFE2BE53);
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
  bool _webViewActive = false;
  bool _webFullscreen = false;
  String? _sniffedM3u8;

  late String _currentWatchUrl;
  late AudioTrack _currentAudio;
  AnimeDetail? _detail;
  WatchSession? _session;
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

  // Episode list state
  int _selectedRangeIndex = 0;
  bool _episodesDescending = false;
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
  }

  Future<void> _loadDetailIfMissing() async {
    if (_detail != null) return;
    final candidates = <String>[
      (widget.infoUrl ?? '').trim(),
      (widget.initialProgress?.infoUrl ?? '').trim(),
    ];
    final infoUrl = candidates.firstWhere(
      (u) => u.isNotEmpty,
      orElse: () {
        final slug = _effectiveSlug.trim();
        return slug.isNotEmpty ? 'https://9anime.ms/info/$slug' : '';
      },
    );
    if (infoUrl.isEmpty) return;
    try {
      final fetched = await widget.controller.client.fetchDetail(infoUrl);
      if (!mounted || _detail != null) return;
      setState(() {
        _detail = fetched;
        if (fetched.episodes.length > _rangeChunkSize) {
          final curEp = _currentEpisodeNumber;
          final idx = fetched.episodes.indexWhere((e) => e.number == curEp);
          if (idx >= 0) {
            _selectedRangeIndex = idx ~/ _rangeChunkSize;
          }
        }
      });
      _syncControlNotifiers();
    } catch (_) {}
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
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

  void _bindPlayerStreams() {
    _subs.add(
      _player.stream.position.listen((pos) {
        _position = pos;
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
    setState(() {
      _resolving = true;
      _resolveError = null;
      _webViewActive = false;
      _webFullscreen = false;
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

    try {
      final session = await widget.controller.resolver.resolveWatch(
        _currentWatchUrl,
        lang: _currentAudio,
        animeSlug: _effectiveSlug,
      );
      if (!mounted || token != _resolveToken) return;

      final options = _buildServerOptions(session);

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

      // Sync episode range pill
      final episodes = _detail?.episodes;
      if (episodes != null && episodes.length > _rangeChunkSize) {
        final ordered =
            _episodesDescending ? episodes.reversed.toList() : episodes;
        final epIdx = ordered.indexWhere(
          (e) => e.number == session.episodeNumber,
        );
        if (epIdx >= 0) {
          _selectedRangeIndex = epIdx ~/ _rangeChunkSize;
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
      out.add(
        _ServerOption(
          id: 'native_${src.id}_$i',
          label: _compactServerLabel(src.name, i),
          mode: _PlaybackMode.nativeHls,
          nativeIndex: i,
        ),
      );
    }

    if (Platform.isAndroid) {
      final backupUrl = session.embedUrls['backup'];
      if (backupUrl != null && backupUrl.isNotEmpty) {
        out.add(
          _ServerOption(
            id: 'ion',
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
            label: 'Torch',
            mode: _PlaybackMode.sniffer,
            embedUrl: secondUrl,
          ),
        );
      }

      final webUrl = session.embedUrls['main'] ??
          session.embedUrls['backup'] ??
          session.embedUrls['second'] ??
          session.watchUrl;
      if (webUrl.isNotEmpty) {
        out.add(
          _ServerOption(
            id: 'web',
            label: 'Web',
            mode: _PlaybackMode.webView,
            embedUrl: webUrl,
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
    final option = _options[index];
    setState(() {
      _selectedOptionIndex = index;
      _altOriginIndex = 0;
      _sniffedM3u8 = null;
    });

    switch (option.mode) {
      case _PlaybackMode.nativeHls:
        final srcIdx = option.nativeIndex ?? 0;
        final sources = _session?.nativeSources ?? const [];
        if (srcIdx < 0 || srcIdx >= sources.length) return;
        await _openNativeSource(sources[srcIdx]);
      case _PlaybackMode.sniffer:
      case _PlaybackMode.webView:
        if (!Platform.isAndroid) return;
        final embedUrl = option.embedUrl;
        if (embedUrl == null || embedUrl.isEmpty) return;
        await _openAndroidWebView(
          embedUrl,
          autoSwitchOnSniff: option.mode == _PlaybackMode.sniffer,
        );
    }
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

  String _formatRate(double rate) {
    if (rate == rate.truncateToDouble()) {
      return rate.toStringAsFixed(1);
    }
    return rate.toString();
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
          return;
        }
      }
    }

    final nextIdx = _selectedOptionIndex + 1;
    if (nextIdx < _options.length) {
      await _activateOption(nextIdx);
    }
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

  void _toggleWebFullscreen() {
    final next = !_webFullscreen;
    setState(() => _webFullscreen = next);
    if (Platform.isAndroid) {
      if (next) {
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    }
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

  void _openServerSheet() {
    if (_options.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final palette = sheetCtx.nouveau;
        final scheme = palette.scheme;
        final dark = palette.brightness == Brightness.dark;
        final textTheme = Theme.of(sheetCtx).textTheme;

        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.paddingOf(sheetCtx).bottom + 16,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                decoration: BoxDecoration(
                  color: dark
                      ? const Color(0xCC0D0D11)
                      : scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: palette.glassBorder,
                    width: 1,
                  ),
                ),
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
                  child: PrismSectionHeader(
                    title: '选择播放线路',
                    icon: Icons.dns_rounded,
                    badge: '${_options.length} 条可用',
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(_options.length, (index) {
                        final opt = _options[index];
                        final selected = index == _selectedOptionIndex;
                        final modeLabel = _modeDescription(opt.mode);
                        final iconData = opt.mode == _PlaybackMode.nativeHls
                            ? Icons.hd_rounded
                            : opt.mode == _PlaybackMode.sniffer
                                ? Icons.radar_rounded
                                : Icons.public_rounded;

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: PrismPress(
                            onTap: () {
                              Navigator.of(sheetCtx).pop();
                              _activateOption(index);
                            },
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? scheme.primary.withValues(alpha: 0.14)
                                    : scheme.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: selected
                                      ? NouveauColors.gold
                                      : palette.goldStroke,
                                  width: selected ? 1.4 : 1.0,
                                ),
                              ),
                              child: Row(
                                children: [
                                  PrismGlyphBadge(
                                    icon: iconData,
                                    color: selected
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                    size: 32,
                                    iconSize: 17,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      opt.label,
                                      style: textTheme.bodyLarge?.copyWith(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? scheme.primary
                                          : scheme.surfaceContainerHigh,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      modeLabel,
                                      style: textTheme.labelSmall?.copyWith(
                                        fontSize: 11,
                                        color: selected
                                            ? scheme.onPrimary
                                            : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  if (selected) ...[
                                    const SizedBox(width: 8),
                                    Icon(
                                      Icons.check_circle_rounded,
                                      size: 18,
                                      color: scheme.primary,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
              ],
            ),
          ),
            ),
          ),
        );
      },
    );
  }

  // ── Shared Cinema HUD Buttons for media_kit_video ──────────────────────────

  List<Widget> _buildCinemaTopBar() {
    return [
      Builder(
        builder: (ctx) => IconButton(
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: () {
            if (isFullscreen(ctx)) {
              exitFullscreen(ctx);
            } else {
              Navigator.of(ctx).maybePop();
            }
          },
        ),
      ),
      const SizedBox(width: 4),
      Expanded(
        child: ValueListenableBuilder<String>(
          valueListenable: _headerTitleNotifier,
          builder: (_, headerTitle, _) => Text(
            headerTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              fontFamilyFallback: ['LXGWWenKai'],
              shadows: [
                Shadow(
                  blurRadius: 6,
                  color: Colors.black87,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildSkipIntroButton() {
    return Tooltip(
      message: '跳过片头 +85s',
      child: InkWell(
        onTap: () => _seekBy(85),
        borderRadius: BorderRadius.circular(999),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Text(
            '+85s',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              fontFamilyFallback: ['LXGWWenKai'],
              shadows: [
                Shadow(blurRadius: 4, color: Colors.black87),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSpeedPopupButton() {
    return ValueListenableBuilder<double>(
      valueListenable: _rateNotifier,
      builder: (_, rate, _) {
        return PopupMenuButton<double>(
          tooltip: '倍速播放',
          color: _cinemaPopupColor,
          elevation: 8,
          position: PopupMenuPosition.over,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0x33FFFFFF), width: 0.8),
          ),
          onSelected: _setPlaybackRate,
          itemBuilder: (_) => _speedSteps.map((step) {
            final active = (step - rate).abs() < 0.001;
            final label = step == 1.0 ? '1.0× 正常' : '${_formatRate(step)}×';
            return PopupMenuItem<double>(
              value: step,
              height: 38,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    child: active
                        ? const Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: _cinemaGold,
                          )
                        : null,
                  ),
                  Text(
                    label,
                    style: TextStyle(
                      color: active ? _cinemaGold : Colors.white,
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      fontFamilyFallback: const ['LXGWWenKai'],
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Text(
              '${_formatRate(rate)}×',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                fontFamilyFallback: ['LXGWWenKai'],
                shadows: [
                  Shadow(blurRadius: 4, color: Colors.black87),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSubtitlePopupButton() {
    return ValueListenableBuilder<List<SubtitleItem>>(
      valueListenable: _subListNotifier,
      builder: (_, subList, _) {
        return ValueListenableBuilder<int>(
          valueListenable: _subIndexNotifier,
          builder: (_, activeIndex, _) {
            final enabled = activeIndex >= 0 && activeIndex < subList.length;
            return PopupMenuButton<int>(
              tooltip: '字幕轨道',
              color: _cinemaPopupColor,
              elevation: 8,
              position: PopupMenuPosition.over,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0x33FFFFFF), width: 0.8),
              ),
              onSelected: _selectSubtitleTrack,
              itemBuilder: (_) {
                final items = <PopupMenuEntry<int>>[
                  PopupMenuItem<int>(
                    value: -1,
                    height: 38,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 22,
                          child: !enabled
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: _cinemaGold,
                                )
                              : null,
                        ),
                        Text(
                          '关闭字幕',
                          style: TextStyle(
                            color: !enabled ? _cinemaGold : Colors.white,
                            fontSize: 13,
                            fontWeight:
                                !enabled ? FontWeight.w700 : FontWeight.w500,
                            fontFamilyFallback: const ['LXGWWenKai'],
                          ),
                        ),
                      ],
                    ),
                  ),
                ];

                for (var i = 0; i < subList.length; i++) {
                  final sub = subList[i];
                  final active = i == activeIndex;
                  final displayLabel = sub.label.trim().isNotEmpty
                      ? sub.label.trim()
                      : (sub.lang.trim().isNotEmpty
                          ? sub.lang.trim()
                          : '字幕 ${i + 1}');
                  items.add(
                    PopupMenuItem<int>(
                      value: i,
                      height: 38,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 22,
                            child: active
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: _cinemaGold,
                                  )
                                : null,
                          ),
                          Flexible(
                            child: Text(
                              displayLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: active ? _cinemaGold : Colors.white,
                                fontSize: 13,
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w500,
                                fontFamilyFallback: const ['LXGWWenKai'],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return items;
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Icon(
                  enabled
                      ? Icons.subtitles_rounded
                      : Icons.subtitles_off_rounded,
                  size: 20,
                  color: enabled ? _cinemaGold : Colors.white,
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildNextEpisodeHudButton() {
    return ValueListenableBuilder<String>(
      valueListenable: _nextUrlNotifier,
      builder: (_, nextUrl, _) {
        if (nextUrl.isEmpty) return const SizedBox.shrink();
        return IconButton(
          tooltip: '下一集',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          icon: const Icon(
            Icons.skip_next_rounded,
            color: Colors.white,
            size: 22,
          ),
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
      seekBarPositionColor: _cinemaGold,
      seekBarThumbColor: _cinemaGold,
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
      seekBarPositionColor: _cinemaGold,
      seekBarThumbColor: _cinemaGold,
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
          final palette = context.nouveau;
          final scheme = palette.scheme;

          if (_webViewActive && _webFullscreen) {
            return Scaffold(
              backgroundColor: Colors.black,
              body: _buildWebViewStage(context),
            );
          }

          return Scaffold(
            backgroundColor: scheme.surface,
            body: LayoutBuilder(
              builder: (context, constraints) {
                final stage = _webViewActive
                    ? _buildWebViewStage(context)
                    : _buildNativeCinemaStage(context);
                final isLandscapeWorkbench = constraints.maxWidth >= 860 &&
                    constraints.maxWidth > constraints.maxHeight * 0.95;

                if (isLandscapeWorkbench) {
                  return SafeArea(
                    bottom: false,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(
                                child: Container(
                                  margin:
                                      const EdgeInsets.fromLTRB(16, 12, 8, 8),
                                  decoration: BoxDecoration(
                                    color: Colors.black,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Center(
                                    child: AspectRatio(
                                      aspectRatio: 16 / 9,
                                      child: stage,
                                    ),
                                  ),
                                ),
                              ),
                              _buildDesktopBottomBar(context, palette, scheme),
                            ],
                          ),
                        ),
                        if (_sidebarOpen)
                          Container(
                            width: 350,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerLowest,
                              border: Border(
                                left: BorderSide(
                                  color: palette.goldStroke,
                                  width: 1,
                                ),
                              ),
                            ),
                            child: _buildBelowStage(
                              context,
                              palette,
                              scheme,
                              showTitleHeader: false,
                            ),
                          ),
                      ],
                    ),
                  );
                }

                return Column(
                  children: [
                    ColoredBox(
                      color: Colors.black,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: constraints.maxHeight * 0.46,
                        ),
                        child: SafeArea(
                          bottom: false,
                          child: Center(
                            heightFactor: 1.0,
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: stage,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: _buildBelowStage(
                        context,
                        palette,
                        scheme,
                        showTitleHeader: true,
                      ),
                    ),
                  ],
                );
              },
            ),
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
                    fontFamilyFallback: ['LXGWWenKai'],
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
          if (_resolving)
            const Center(
              child: SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(
                  strokeWidth: 2.6,
                  color: _cinemaGold,
                ),
              ),
            ),

          // Stream resolution error retry overlay
          if (_resolveError != null && !_resolving)
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: _cinemaPopupColor,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _cinemaGold.withValues(alpha: 0.65),
                    width: 1,
                  ),
                ),
                child: InkWell(
                  onTap: () => _resolveAndPlay(preservePositionSeconds: null),
                  borderRadius: BorderRadius.circular(999),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: _cinemaGold,
                      ),
                      SizedBox(width: 8),
                      Text(
                        '重试加载',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          fontFamilyFallback: ['LXGWWenKai'],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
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
          if (_webController != null)
            KeyedSubtree(
              key: ObjectKey(_webController),
              child: WebViewWidget(controller: _webController!),
            ),
          if (_webFullscreen)
            Positioned(
              top: 10,
              right: 10,
              child: SafeArea(
                child: Material(
                  color: Colors.black.withValues(alpha: 0.48),
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: _toggleWebFullscreen,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Icon(
                        Icons.fullscreen_exit_rounded,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDesktopBottomBar(
    BuildContext context,
    NouveauPalette palette,
    ColorScheme scheme,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final lang = widget.controller.titleLanguage;
    final showTitle = _session?.titleFor(lang) ??
        widget.animeDetail?.titleFor(lang) ??
        widget.initialProgress?.titleFor(lang) ??
        '';
    final epNum = _currentEpisodeNumber;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 12, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showTitle.isNotEmpty)
                  Text(
                    showTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                const SizedBox(height: 2),
                Text(
                  '第 $epNum 集',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          PrismSegmentedPill<AudioTrack>(
            compact: true,
            selected: _currentAudio,
            onChanged: _switchAudio,
            options: const [
              PillOption(value: AudioTrack.sub, label: 'SUB'),
              PillOption(value: AudioTrack.dub, label: 'DUB'),
            ],
          ),
          const SizedBox(width: 8),
          PrismPress(
            onTap: _options.isEmpty ? null : _openServerSheet,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: palette.goldStroke, width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.dns_rounded,
                    size: 14,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '线路',
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          PrismPress(
            onTap: () => setState(() => _sidebarOpen = !_sidebarOpen),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: _sidebarOpen
                    ? scheme.primary.withValues(alpha: 0.14)
                    : scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _sidebarOpen
                      ? NouveauColors.gold.withValues(alpha: 0.72)
                      : palette.goldStroke,
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.view_sidebar_rounded,
                    size: 15,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _sidebarOpen ? '收起选集' : '展开选集',
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBelowStage(
    BuildContext context,
    NouveauPalette palette,
    ColorScheme scheme, {
    bool showTitleHeader = true,
  }) {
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
    final episodes = _episodesDescending
        ? rawEpisodes.reversed.toList()
        : rawEpisodes;
    final progress = widget.controller.progressFor(_effectiveSlug) ??
        widget.initialProgress;
    final watchedSet = progress?.watchedEpisodes ?? const <int>{};

    final showRanges = episodes.length > _rangeChunkSize;
    final totalRanges =
        episodes.isEmpty ? 1 : (episodes.length / _rangeChunkSize).ceil();
    final safeRange = _selectedRangeIndex.clamp(0, totalRanges - 1);
    final visibleEpisodes = showRanges
        ? episodes.sublist(
            safeRange * _rangeChunkSize,
            ((safeRange + 1) * _rangeChunkSize).clamp(0, episodes.length),
          )
        : episodes;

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
              Text(
                showTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleLarge?.copyWith(fontSize: 22),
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
          PrismGroupedCard(
            radius: 24,
            children: [
              // Audio Track Row
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    PrismGlyphBadge(
                      icon: Icons.graphic_eq_rounded,
                      color: scheme.primary,
                      size: 32,
                      iconSize: 17,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '音轨',
                      style: textTheme.bodyLarge?.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    const Spacer(),
                    PrismSegmentedPill<AudioTrack>(
                      compact: true,
                      selected: _currentAudio,
                      onChanged: _switchAudio,
                      options: const [
                        PillOption(value: AudioTrack.sub, label: 'SUB 原声'),
                        PillOption(value: AudioTrack.dub, label: 'DUB 配音'),
                      ],
                    ),
                  ],
                ),
              ),

              // Playback Server Row + Quick Next Episode
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    PrismGlyphBadge(
                      icon: Icons.dns_rounded,
                      color: scheme.primary,
                      size: 32,
                      iconSize: 17,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '播放线路',
                      style: textTheme.bodyLarge?.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            PrismPress(
                              onTap: _options.isEmpty ? null : _openServerSheet,
                              borderRadius: BorderRadius.circular(999),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: palette.goldStroke,
                                    width: 1,
                                  ),
                                ),
                                child: Text(
                                  '$activeServerLabel ▾',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurface,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            if (_webViewActive && _sniffedM3u8 != null)
                              PrismPress(
                                onTap: () => _openSniffedNative(
                                  _sniffedM3u8!,
                                  referer: _options[_selectedOptionIndex]
                                          .embedUrl ??
                                      _currentWatchUrl,
                                ),
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: NouveauColors.gold
                                        .withValues(alpha: 0.20),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: NouveauColors.gold
                                          .withValues(alpha: 0.72),
                                      width: 1,
                                    ),
                                  ),
                                  child: Text(
                                    '切回原生 HLS',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurface,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            if (_webViewActive)
                              PrismPress(
                                onTap: _toggleWebFullscreen,
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: palette.goldStroke,
                                      width: 1,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.fullscreen_rounded,
                                        size: 15,
                                        color: scheme.onSurface,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        '全屏',
                                        style: textTheme.labelSmall?.copyWith(
                                          color: scheme.onSurface,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (nextUrl.isNotEmpty)
                              PrismPress(
                                onTap: () => _switchEpisode(nextUrl),
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: NouveauColors.gold
                                          .withValues(alpha: 0.65),
                                      width: 1,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '下一集',
                                        style: textTheme.labelSmall?.copyWith(
                                          color: scheme.onPrimary,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        Icons.skip_next_rounded,
                                        size: 15,
                                        color: scheme.onPrimary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          if (episodes.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: NouveauWaveDivider(),
            ),
            PrismSectionHeader(
              title: '选集列表',
              icon: Icons.playlist_play_rounded,
              badge: '共 ${episodes.length} 集',
              trailing: PrismPress(
                onTap: () => setState(() {
                  _episodesDescending = !_episodesDescending;
                  _selectedRangeIndex = 0;
                }),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: palette.goldStroke, width: 1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _episodesDescending
                            ? Icons.arrow_downward_rounded
                            : Icons.arrow_upward_rounded,
                        size: 14,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _episodesDescending ? '倒序' : '正序',
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (showRanges) ...[
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  itemCount: totalRanges,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final startEp = episodes[index * _rangeChunkSize].number;
                    final endIdx = ((index + 1) * _rangeChunkSize - 1)
                        .clamp(0, episodes.length - 1);
                    final endEp = episodes[endIdx].number;
                    final selected = index == safeRange;
                    return PrismPress(
                      onTap: () => setState(() => _selectedRangeIndex = index),
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? scheme.primary
                              : scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: selected
                                ? NouveauColors.gold.withValues(alpha: 0.65)
                                : palette.goldStroke,
                            width: 1,
                          ),
                        ),
                        child: Center(
                          child: Text(
                            '$startEp–$endEp',
                            style: textTheme.labelSmall?.copyWith(
                              color: selected
                                  ? scheme.onPrimary
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 520 ? 6 : 4;
                const gap = 10.0;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: visibleEpisodes.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: gap,
                    mainAxisSpacing: gap,
                    mainAxisExtent: 42,
                  ),
                  itemBuilder: (context, idx) {
                    final ep = visibleEpisodes[idx];
                    final isCurrent = ep.number == epNum;
                    final isWatched = watchedSet.contains(ep.number);

                    final Color bg;
                    final Color fg;
                    final Color borderColor;
                    if (isCurrent) {
                      bg = scheme.primary;
                      fg = scheme.onPrimary;
                      borderColor = NouveauColors.gold.withValues(alpha: 0.72);
                    } else if (isWatched) {
                      bg = NouveauColors.gold.withValues(alpha: 0.14);
                      fg = scheme.onSurface;
                      borderColor = NouveauColors.gold.withValues(alpha: 0.68);
                    } else {
                      bg = scheme.surfaceContainerLow;
                      fg = scheme.onSurface;
                      borderColor = palette.goldStroke;
                    }

                    return PrismPress(
                      onTap: () => _switchEpisode(ep.watchUrl),
                      scaleDown: 0.94,
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: borderColor,
                            width: isCurrent || isWatched ? 1.2 : 1.0,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (isCurrent) ...[
                              const PlayingWaveBars(
                                color: NouveauColors.gold,
                                size: 11,
                              ),
                              const SizedBox(width: 5),
                            ],
                            Text(
                              '${ep.number}',
                              textAlign: TextAlign.center,
                              style: textTheme.labelMedium?.copyWith(
                                color: fg,
                                fontWeight: isCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
