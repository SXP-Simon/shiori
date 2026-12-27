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
