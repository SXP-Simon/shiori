import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/watch_network.dart';

/// A mirror must not be tried under two names when the primary fails.
/// The generic watch page defaults to SUB, even in a DUB session.
Map<String, String> webPlaybackPages(
  WatchSession session, {
  Map<String, String>? embeds,
}) {
  final urls = embeds ?? session.embedUrls;
  final pages = <String, String>{};
  for (final key in const ['main', 'backup', 'second']) {
    final url = urls[key];
    if (url != null &&
        !pages.containsValue(url) &&
        WatchNetwork.allowsPlayerPage(url)) {
      pages[key] = url;
    }
  }
  if (pages.isEmpty &&
      session.lang == AudioTrack.sub &&
      session.pendingUpdate == null &&
      (embeds != null || session.pendingEmbeds == null) &&
      WatchNetwork.allowsPlayerPage(session.watchUrl)) {
    pages['main'] = session.watchUrl;
  }
  return pages;
}

/// Android WebView can enter the app's landscape layout without entering DOM
/// fullscreen. Let the existing AniSrc control operate that layout directly.
/// Keep the document's own fullscreen API intact for other players.
const webFullscreenMessage = 'shiori:fullscreen';

const installWebFullscreen = r'''
(function() {
  if (window !== window.top || location.protocol !== 'https:' ||
      !(location.hostname === 'anisrc.com' || location.hostname.endsWith('.anisrc.com')) ||
      window.__shioriScreen || !window.ShioriSniffer) return;
  var pending = false;
  var fullscreen = false;
  function request(event) {
    if (!event.isTrusted || document.fullscreenElement ||
        document.webkitFullscreenElement) return;
    try {
      pending = true;
      window.ShioriSniffer.postMessage('shiori:fullscreen');
      event.preventDefault();
      event.stopImmediatePropagation();
    } catch (_) { pending = false; }
  }
  window.addEventListener('click', function(event) {
    if (event.target && event.target.closest &&
        event.target.closest('#vp #vp-fs')) request(event);
  }, true);
  window.addEventListener('keydown', function(event) {
    if (!fullscreen || event.repeat || event.altKey || event.ctrlKey ||
        event.metaKey || event.target.isContentEditable ||
        /^(INPUT|TEXTAREA|SELECT)$/.test(event.target.tagName)) return;
    if (/^(Escape|f|F)$/.test(event.key)) request(event);
  }, true);
  window.__shioriScreen = {
    take: function() {
      var tapped = pending;
      pending = false;
      return tapped;
    },
    sync: function(active) {
      fullscreen = active;
      var button = document.querySelector('#vp #vp-fs');
      if (!button) return;
      document.getElementById('vp').classList.toggle('vp--fs', active);
      var label = active ? 'Exit full screen' : 'Full screen';
      button.setAttribute('aria-label', label);
      button.setAttribute('data-tip', label + ' (F)');
    }
  };
})();
''';

// A WebView JavaScript channel is visible to subframes too. Only honor a
// click recorded by the top document, and consume it at most once.
const takeWebFullscreen =
    '!!(window.__shioriScreen && window.__shioriScreen.take())';

String syncWebFullscreen(bool fullscreen) =>
    'window.__shioriScreen && window.__shioriScreen.sync($fullscreen);';

const rememberWebPlayback = r'''
(function() {
  var v = document.querySelector('video');
  window.__shioriWasPlaying = !!(v && !v.paused && !v.ended);
  if (!window.__shioriWasPlaying) return;
  function cancel() {
    window.__shioriWasPlaying = false;
    window.removeEventListener('pointerdown', cancel, true);
    window.removeEventListener('keydown', cancel, true);
  }
  window.addEventListener('pointerdown', cancel, true);
  window.addEventListener('keydown', cancel, true);
})();
''';

/// A native-to-Web handoff can arrive before the site inserts its player.
/// Seek its own VOD once when metadata is ready, without forcing play or
/// reapplying the seek after a user scrub, resize or another load event.
String resumeWebPlayback(Duration position) =>
    '''
(function() {
  if (window !== window.top || location.protocol !== 'https:' ||
      !(location.hostname === 'anisrc.com' || location.hostname.endsWith('.anisrc.com')) ||
      window.__shioriResume) return;
  var at = ${position.inMilliseconds} / 1000;
  if (at < 1) return;
  window.__shioriResume = true;
  function restore() {
    var video = document.querySelector('#vp video');
    if (!video || video.readyState < 1 || !Number.isFinite(video.duration) ||
        video.duration <= 0) return;
    document.removeEventListener('loadedmetadata', restore, true);
    if (video.seeking || at + 4 >= video.duration || video.currentTime > 3) return;
    try { video.currentTime = at; } catch (_) {}
  }
  document.addEventListener('loadedmetadata', restore, true);
  restore();
})();
''';

/// Sample the visible document only. Neither an iframe's existence nor a
/// URL seen by the sniffer is sufficient to recommend it for another episode.
const webVideoProbe = r'''
(function() {
  var v = document.querySelector('#vp video') || document.querySelector('video');
  if (!v) {
    var frame = Array.from(document.querySelectorAll('iframe')).some(function(el) {
      var r = el.getBoundingClientRect();
      return r.width >= innerWidth * 0.5 && r.height >= innerHeight * 0.5;
    });
    return frame ? 'frame' : '';
  }
  var end = v.buffered.length ? v.buffered.end(v.buffered.length - 1) : 0;
  return [v.currentTime, v.duration, v.playbackRate, v.paused ? 1 : 0,
          v.readyState, v.ended ? 1 : 0, v.error ? 1 : 0,
          v.videoWidth > 1 && v.videoHeight > 1 ? 1 : 0, end,
          v.seeking ? 1 : 0, v.played.length ? 1 : 0].join('|');
})();
''';

class WebVideoSample {
  WebVideoSample._(List<String> fields)
    : position = _time(fields[0]),
      duration = _time(fields[1]),
      rate = double.tryParse(fields[2]) ?? 1,
      paused = fields[3] == '1',
      ready = int.tryParse(fields[4]) ?? 0,
      ended = fields[5] == '1',
      failed = fields[6] == '1',
      video = fields[7] == '1',
      buffer = _time(fields[8]),
      seeking = fields[9] == '1',
      played = fields[10] == '1';

  final Duration position;
  final Duration duration;
  final Duration buffer;
  final double rate;
  final bool paused;
  final int ready;
  final bool ended;
  final bool failed;
  final bool video;
  final bool seeking;
  final bool played;

  bool get hasFrame => video && ready >= 2;
  bool get userPaused => paused && !ended && (played || hasFrame);
  bool get buffering => seeking || ready < 3;
  bool get playing => !paused && !ended;

  static Duration _time(String raw) {
    final seconds = double.tryParse(raw);
    if (seconds == null ||
        !seconds.isFinite ||
        seconds < 0 ||
        seconds > 86400) {
      return Duration.zero;
    }
    return Duration(milliseconds: (seconds * 1000).round());
  }

  static WebVideoSample? parse(String raw) {
    final fields = raw.split('|');
    if (fields.length != 11) return null;
    return WebVideoSample._(fields);
  }
}
