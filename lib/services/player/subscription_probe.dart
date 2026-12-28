import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/sources/source_search.dart' show isMediaUri;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// The app opens one approved episode page. Ignore fragment changes but
/// never let redirects, popups or iframes choose another top-level document.
@visibleForTesting
bool matchesProbePage(Uri page, String url) {
  try {
    return !isMediaUri(page) && publicSourceUri(url) == page;
  } on SourceFailure {
    return false;
  }
}

/// Android returns a JSON string literal. WebKit returns the string itself.
@visibleForTesting
String? probeResult(Object value) {
  if (value is! String || value.length > 8192) return null;
  try {
    final raw = value.startsWith('"') ? jsonDecode(value) : value;
    if (raw is! String || raw.isEmpty) return null;
    return publicSourceUri(raw).toString();
  } on FormatException {
    return null;
  } on SourceFailure {
    return null;
  }
}

/// Only public HTTPS subframes may load inside the temporary probe WebView.
/// Main-frame navigation remains strictly pinned by [matchesProbePage].
@visibleForTesting
bool allowsProbeSubframe(String url) {
  try {
    publicSourceUri(url);
    return true;
  } on SourceFailure {
    return false;
  }
}

/// Used only by SourceLibrary.resolveForPlayback. Read the top frame without
/// exposing a message channel to every script and subframe in the WebView.
/// The platform controls subresource loads and its shared first-party store.
Future<String?> probeSubscriptionPage(
  Uri page,
  String agent,
  CancelToken cancel, {
  required void Function(WebViewController? controller) onView,
}) async {
  if (cancel.isCancelled ||
      !validSourceHeader(agent) ||
      !matchesProbePage(page, page.toString())) {
    return null;
  }
  final result = Completer<String?>();
  void finish([String? value]) {
    if (!result.isCompleted) result.complete(value);
  }

  final deadline = Timer(const Duration(seconds: 8), finish);
  unawaited(cancel.whenCancel.then((_) => finish()));
  Timer? polling;
  WebViewController? attached;

  Future<void> open() async {
    final params = WebViewPlatform.instance is WebKitWebViewPlatform
        ? WebKitWebViewControllerCreationParams(
            javaScriptCanOpenWindowsAutomatically: false,
          )
        : const PlatformWebViewControllerCreationParams();
    final view = WebViewController.fromPlatformCreationParams(
      params,
      onPermissionRequest: (request) => unawaited(request.deny()),
    );
    final platform = view.platform;
    if (platform is AndroidWebViewController) {
      final cookies =
          WebViewCookieManager().platform as AndroidWebViewCookieManager;
      await Future.wait([
        cookies.setAcceptThirdPartyCookies(platform, false),
        platform.setMediaPlaybackRequiresUserGesture(true),
        platform.setAllowFileAccess(false),
        platform.setAllowContentAccess(false),
        platform.setGeolocationEnabled(false),
        platform.setMixedContentMode(MixedContentMode.neverAllow),
      ]);
    } else if (platform is! WebKitWebViewController) {
      return finish();
    }
    if (result.isCompleted) return;
    final script = '($_observe)(${jsonEncode(page.toString())})';
    var reading = false;
    Future<void> read() async {
      if (reading || result.isCompleted) return;
      reading = true;
      try {
        final value = await view.runJavaScriptReturningResult(script);
        final link = probeResult(value);
        if (link != null && !result.isCompleted) {
          final current = await view.currentUrl();
          finish(matchesProbePage(page, current ?? '') ? link : null);
        }
      } catch (_) {
        // During a provisional navigation there may not yet be a document.
      } finally {
        reading = false;
      }
    }

    void observe(String url) {
      if (result.isCompleted) return;
      if (!matchesProbePage(page, url)) return finish();
      polling ??= Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => unawaited(read()),
      );
      unawaited(read());
    }

    await Future.wait([
      view.setUserAgent(agent),
      view.setJavaScriptMode(JavaScriptMode.unrestricted),
      view.setOnJavaScriptAlertDialog((_) async {}),
      view.setOnJavaScriptConfirmDialog((_) async => false),
      view.setOnJavaScriptTextInputDialog((_) async => ''),
      view.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (request.isMainFrame) {
              final allow = result.isCompleted
                  ? request.url == 'about:blank'
                  : polling == null && matchesProbePage(page, request.url);
              return allow
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            }
            return !result.isCompleted && allowsProbeSubframe(request.url)
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageStarted: observe,
          onPageFinished: observe,
          onUrlChange: (change) {
            if (polling != null && !matchesProbePage(page, change.url ?? '')) {
              finish();
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) finish();
          },
          onHttpError: (error) {
            if ((error.request?.uri ?? page) == page) finish();
          },
          onHttpAuthRequest: (request) {
            request.onCancel();
            finish();
          },
          onSslAuthError: (error) {
            unawaited(error.cancel());
            finish();
          },
        ),
      ),
    ]);
    if (result.isCompleted || cancel.isCancelled) return;
    attached = view;
    onView(view);
    if (cancel.isCancelled) return finish();
    await view.loadRequest(page, headers: {'Referer': '${page.origin}/'});
  }

  try {
    unawaited(open().catchError((_) => finish()));
    return await result.future;
  } finally {
    deadline.cancel();
    polling?.cancel();
    if (attached case final view?) {
      // Navigating away also destroys the document's observers. No app-wide
      // cache, cookies or local storage are cleared.
      unawaited(view.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
      onView(null);
    }
  }
}

// Passive discovery only. No play, clicks, network hooks or extra requests.
const _observe = r'''
function (page) {
  if (self !== top || location.href.split('#')[0] !== new URL(page).href) return '';
  if (/验证码|人机验证|安全验证|Just a moment|Access denied|需要登录/i.test(document.title) ||
      document.querySelector('.g-recaptcha,.cf-turnstile,#cf-challenge')) return '';
  if (!window.__shioriObservedMedia) {
    window.open = function () { return null; };
    var direct = '', playlist = '', videoFile = '';
    function media(raw) {
      try {
        if (!raw || raw.length > 4096 || /[\\\x00-\x20\x7f]/.test(raw)) return '';
        var u = new URL(raw, document.baseURI);
        if (u.protocol !== 'https:' || u.username || u.password || u.port) return '';
        if (!/\.(m3u8|mp4|m4v|mov|webm|mkv)$/i.test(u.pathname)) return '';
        u.hash = '';
        return u.href;
      } catch (_) { return ''; }
    }
    function silence(el) {
      if (!el || !/^(VIDEO|AUDIO)$/.test(el.tagName)) return;
      if (!el.muted) el.muted = true;
      if (el.autoplay) el.autoplay = false;
      if (!el.paused) el.pause();
    }
    function scanDoc(doc) {
      doc.querySelectorAll('audio,video').forEach(silence);
      doc.querySelectorAll('video,video source').forEach(function (el) {
        direct = direct || media(el.getAttribute('src')) || media(el.currentSrc);
      });
    }
    function scan() {
      direct = '';
      scanDoc(document);
      document.querySelectorAll('iframe[src]').forEach(function (el) {
        try {
          var frameUrl = new URL(el.getAttribute('src'), document.baseURI);
          ['url', 'v', 'src', 'm3u8', 'play'].forEach(function (key) {
            direct = direct || media(frameUrl.searchParams.get(key));
          });
        } catch (_) {}
        try {
          if (el.contentDocument) scanDoc(el.contentDocument);
          if (el.contentWindow && el.contentWindow.performance) {
            resources(el.contentWindow.performance.getEntriesByType('resource'));
          }
        } catch (_) {}
      });
    }
    function resources(list) {
      list.forEach(function (item) {
        if (!/^(fetch|xmlhttprequest|video|media)$/.test(item.initiatorType)) return;
        var link = media(item.name);
        if (!link) return;
        if (!playlist && /\.m3u8(?:\?|$)/i.test(link)) {
          playlist = link;
        } else if (!videoFile && /\.(mp4|m4v|mov|webm|mkv)(?:\?|$)/i.test(link)) {
          videoFile = link;
        }
      });
    }
    document.addEventListener('play', function (e) { silence(e.target); }, true);
    new MutationObserver(scan).observe(document, {
      subtree: true, childList: true, attributes: true, attributeFilter: ['src', 'autoplay']
    });
    scan();
    try {
      resources(performance.getEntriesByType('resource'));
      new PerformanceObserver(function (list) { resources(list.getEntries()); })
          .observe({entryTypes: ['resource']});
    } catch (_) {}
    window.__shioriObservedMedia = function () {
      return direct || (document.querySelector('video,iframe') ? (playlist || videoFile) : '');
    };
  }
  return window.__shioriObservedMedia();
}
''';
