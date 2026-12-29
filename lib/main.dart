import 'dart:async';
import 'dart:io' show HttpOverrides, Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/hikarinagi/hikarinagi_models.dart';
import 'package:shiori/ui/bangumi/routes.dart';
import 'package:shiori/ui/hikarinagi/hikarinagi_screen.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/bangumi_licenses.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/ui/bangumi/network_image.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart'
    show showFirstLaunchModeDialog;
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/screens/root_shell.dart';
import 'package:shiori/ui/widgets/clipboard_link_sheet.dart';
import 'package:shiori/ui/widgets/startup_screen.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main(List<String> arguments) {
  final network = WatchNetwork();
  HttpOverrides.global = network;
  WidgetsFlutterBinding.ensureInitialized();
  registerBangumiLicenses();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 200 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 1500;
  unawaited(_configureSystemBars());
  final link = arguments
      .where(
        (arg) =>
            BangumiLink.parse(arg) != null ||
            AniListLink.parse(arg) != null ||
            HikarinagiLink.parse(arg) != null,
      )
      .firstOrNull;
  runApp(
    ShioriApp(
      controller: AppController(network: network),
      initialLink: link,
      initialize: true,
    ),
  );
}

Future<void> _configureSystemBars() async {
  try {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  } on PlatformException {
    // The platform's default bars are fine when edge-to-edge is unavailable.
  } on MissingPluginException {
    // Desktop hosts need no system bar configuration.
  }
}

enum _StartupPhase { loading, failed, ready }

class _TopRouteTracker extends NavigatorObserver {
  final List<Route<dynamic>> _stack = <Route<dynamic>>[];

  String? get topName => _stack.isEmpty ? null : _stack.last.settings.name;
  bool get hasPopupOnTop => _stack.isNotEmpty && _stack.last is PopupRoute;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final idx = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (idx != -1 && newRoute != null) {
      _stack[idx] = newRoute;
    } else {
      if (oldRoute != null) _stack.remove(oldRoute);
      if (newRoute != null) _stack.add(newRoute);
    }
  }
}

class ShioriApp extends StatefulWidget {
  const ShioriApp({
    super.key,
    required this.controller,
    this.initialLink,
    this.initialize = false,
    this.promptModeOnFirstLaunch = true,
    this.clipboardProbe,
    this.clipboardHasStrings,
    this.clipboardReadText,
    this.clipboardCheckDelay = const Duration(milliseconds: 200),
  });

  /// Hosts that provide an already prepared controller can skip startup.
  final bool initialize;
  final bool promptModeOnFirstLaunch;
  final String? initialLink;
  final AppController controller;
  final Future<String?> Function(String? lastToken)? clipboardProbe;
  final Future<bool> Function()? clipboardHasStrings;
  final Future<String?> Function()? clipboardReadText;
  final Duration clipboardCheckDelay;

  @override
  State<ShioriApp> createState() => _ShioriAppState();
}

class _ShioriAppState extends State<ShioriApp> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _routeTracker = _TopRouteTracker();
  final _phase = ValueNotifier(_StartupPhase.loading);
  late final ClipboardLinkDetector _clipboardDetector;
  Timer? _clipboardTimer;
  bool _clipboardSheetOpen = false;
  BotanicalPalette? _palette;
  ThemeMode? _themeMode;
  AppLanguage? _appLanguage;
  Brightness? _brightness;
  bool _restored = false;
  bool _modePrompted = false;
  late ThemeData _lightTheme;
  late ThemeData _darkTheme;
  late WidgetBuilder _home;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clipboardDetector = ClipboardLinkDetector(
      probeClip: widget.clipboardProbe,
      hasStrings: widget.clipboardHasStrings,
      readText: widget.clipboardReadText,
      loadPersistedDigest: () =>
          widget.controller.store.loadLastClipboardDigest(),
      loadPersistedToken: () =>
          widget.controller.store.loadLastClipboardToken(),
      savePersistedFingerprint: (digest, token) => unawaited(
        widget.controller.store.saveLastClipboardFingerprint(
          digest: digest,
          token: token,
        ),
      ),
    );
    _clipboardDetector.restorePersistedFingerprint();
    ClipboardLinkDetector.setWindowFocusListener(_onNativeWindowFocused);
    ClipboardLinkDetector.setSelfCopyDigestHook(
      (digest) => unawaited(
        widget.controller.store.saveLastClipboardFingerprint(digest: digest),
      ),
    );
    if (widget.initialLink != null) {
      _clipboardDetector.markHandled(widget.initialLink!);
    }
    _home = _page((_) => RootShell(controller: widget.controller));
    _syncAppearanceFields();
    widget.controller.addListener(_onControllerChanged);
    if (widget.initialize) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (Platform.isMacOS) unawaited(_acceptDesktopLinks());
        unawaited(_start());
      });
    } else if (widget.initialLink == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scheduleClipboardCheck();
      });
    }
  }

  @override
  void didUpdateWidget(covariant ShioriApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _home = _page((_) => RootShell(controller: widget.controller));
      _syncAppearanceFields();
    } else if (oldWidget.initialize != widget.initialize) {
      _home = _page((_) => RootShell(controller: widget.controller));
    }
  }

  void _syncAppearanceFields() {
    final c = widget.controller;
    if (_palette != c.palette) {
      _palette = c.palette;
      ThemeData buildTheme(Brightness brightness) =>
          buildNouveauTheme(c.palette, brightness);

      _lightTheme = buildTheme(Brightness.light);
      _darkTheme = buildTheme(Brightness.dark);
    }
    _themeMode = c.themeMode;
    _appLanguage = c.appLanguage;
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final c = widget.controller;
    if (_palette == c.palette &&
        _themeMode == c.themeMode &&
        _appLanguage == c.appLanguage) {
      return;
    }
    setState(_syncAppearanceFields);
  }

  // macOS can receive an open-URL event before the Navigator exists.
  Future<void> _acceptDesktopLinks() async {
    try {
      const channel = MethodChannel('io.shiori.nouveau.shiori/deep_links');
      await channel.invokeMethod<void>('ready');
    } on MissingPluginException {
      // A standalone Flutter host may not provide URL activation.
    } on PlatformException {
      // An unavailable link handler must never block startup.
    }
  }

  Future<void> _start() async {
    _phase.value = _StartupPhase.loading;
    final controller = widget.controller;
    try {
      await controller.bootstrap(
        fetchRemote: false,
        onAppearanceRestored: () {
          if (mounted) setState(_syncAppearanceFields);
        },
      );
    } catch (_) {
      if (mounted) _phase.value = _StartupPhase.failed;
      return;
    }
    if (!mounted) return;
    // Set homeLoading before revealing Home so a fresh install goes straight
    // to its skeleton. Neither network request gates a restored page.
    _clipboardDetector.restorePersistedFingerprint();
    final choosingMode =
        widget.promptModeOnFirstLaunch &&
        widget.initialLink == null &&
        controller.needsViewingModeSelection &&
        !_modePrompted;
    // The chooser starts the season request as soon as it commits a mode.
    // Avoid contacting a tracking service while the choice is still open.
    unawaited(controller.refreshHome(includeSeason: !choosingMode));
    _phase.value = _StartupPhase.ready;
    unawaited(controller.updates.initialize());
    if (choosingMode) {
      _modePrompted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !controller.needsViewingModeSelection) return;
        final navContext = _navigator.currentContext;
        if (navContext == null) return;
        unawaited(
          showFirstLaunchModeDialog(navContext, controller).whenComplete(() {
            if (mounted) _scheduleClipboardCheck();
          }),
        );
      });
    } else if (widget.initialLink == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scheduleClipboardCheck();
      });
    }
  }

  bool get _readyForClipboard =>
      mounted &&
      widget.controller.clipboardLinkDetect &&
      !widget.controller.clipboardJumpSuppressed &&
      !(widget.promptModeOnFirstLaunch &&
          widget.controller.needsViewingModeSelection) &&
      (!widget.initialize || _phase.value == _StartupPhase.ready) &&
      !_clipboardSheetOpen;

  void _onNativeWindowFocused() {
    _scheduleClipboardCheck(immediate: true);
  }

  void _scheduleClipboardCheck({bool immediate = false}) {
    if (!_readyForClipboard) return;
    _clipboardTimer?.cancel();
    if (immediate) {
      unawaited(_runClipboardCheck(force: true));
      return;
    }
    final delay = widget.clipboardCheckDelay;
    if (delay <= Duration.zero) {
      unawaited(_runClipboardCheck());
    } else {
      // Wait briefly so Android 10+ Activity regains window focus before
      // reading the clipboard on app resume.
      _clipboardTimer = Timer(delay, () => unawaited(_runClipboardCheck()));
    }
  }

  Future<void> _runClipboardCheck({bool force = false}) async {
    if (!_readyForClipboard || _routeTracker.hasPopupOnTop) return;
    final detection = await _clipboardDetector.inspectClipboard(force: force);
    if (detection == null ||
        !_readyForClipboard ||
        _routeTracker.hasPopupOnTop) {
      return;
    }
    final links = detection.links;
    if (links.length == 1) {
      if (_navigator.currentState == null) return;
      _clipboardDetector.commitDetection(detection);
      _openClipboardLink(links.first);
      return;
    }
    final navContext = _navigator.currentContext;
    if (navContext == null || !navContext.mounted) return;
    _clipboardDetector.commitDetection(detection);
    _clipboardSheetOpen = true;
    try {
      await showClipboardLinksSheet(
        navContext,
        controller: widget.controller,
        links: links,
        onSelect: _openClipboardLink,
      );
    } finally {
      _clipboardSheetOpen = false;
    }
  }

  void _openClipboardLink(ResolvedClipboardLink link) {
    if (!mounted) return;
    final nav = _navigator.currentState;
    if (nav == null) return;
    if (_routeTracker.topName == link.canonicalRoute) return;

    final controller = widget.controller;
    final page = link.isBangumi
        ? bangumiPage(controller, link.bangumi!)
        : link.isHikarinagi
        ? HikarinagiScreen(controller: controller, initialLink: link.hikarinagi)
        : aniListLinkPage(controller, link.anilist!);
    unawaited(
      nav.push<void>(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: link.canonicalRoute),
          builder: _page((_) => page),
        ),
      ),
    );

    final feedbackContext = nav.overlay?.context;
    if (feedbackContext == null || !feedbackContext.mounted) return;
    final offlineTitle = link.peekOfflineTitle(
      controller.catalog.index,
      preferChinese: feedbackContext.isChinese,
    );
    final kind = link.kindLabel(feedbackContext);
    final target = link.fallbackTargetLabel(feedbackContext);
    final summary = offlineTitle ?? (target.isEmpty ? kind : '$kind · $target');
    showToast(
      feedbackContext,
      feedbackContext.tr(
        '已从剪贴板直达 · $summary',
        'Opened from clipboard · $summary',
      ),
      icon: Icons.content_paste_go_rounded,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _scheduleClipboardCheck();
    } else {
      _clipboardTimer?.cancel();
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        _clipboardDetector.onBackgrounded();
      }
    }
  }

  // iOS registers the whole shiori scheme. WidgetsApp drops the authority
  // before onGenerateRoute, so consume other hosts first. Relative routes
  // and valid links still go through the regular Flutter Navigator.
  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async {
    final uri = routeInformation.uri;
    final raw = uri.toString();
    if (raw.isNotEmpty) _clipboardDetector.markHandled(raw);
    // /character/:id and /user/:id are valid on both sites. Preserve the
    // original authority until the route has been assigned to its tracker.
    if (isBangumiOrigin(uri)) {
      if (BangumiLink.parse(raw) != null) {
        void open() {
          if (mounted) _navigator.currentState?.pushNamed<void>(raw);
        }

        if (_navigator.currentState != null) {
          open();
        } else {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            open();
          });
        }
      }
      return true;
    }
    if (HikarinagiLink.parse(raw) != null) {
      void open() {
        if (mounted) _navigator.currentState?.pushNamed<void>(raw);
      }

      if (_navigator.currentState != null) {
        open();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          open();
        });
      }
      return true;
    }
    return (uri.hasScheme || uri.hasAuthority) && !isAniListOrigin(uri);
  }

  @override
  void dispose() {
    _clipboardTimer?.cancel();
    ClipboardLinkDetector.setWindowFocusListener(null);
    ClipboardLinkDetector.setSelfCopyDigestHook(null);
    widget.controller.removeListener(_onControllerChanged);
    WidgetsBinding.instance.removeObserver(this);
    _phase.dispose();
    super.dispose();
  }

  // Keep one Navigator alive from the first frame. A new Android intent can
  // arrive while local storage is opening, including on top of a cold link.
  WidgetBuilder _page(WidgetBuilder buildPage) {
    if (!widget.initialize) return buildPage;
    return (context) => ValueListenableBuilder(
      valueListenable: _phase,
      builder: (context, phase, _) => switch (phase) {
        _StartupPhase.ready => buildPage(context),
        _StartupPhase.loading => const StartupScreen(),
        _StartupPhase.failed => StartupScreen(
          onRetry: () {
            if (_phase.value == _StartupPhase.failed) unawaited(_start());
          },
        ),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    _syncAppearanceFields();
    // Interpolating paper and ink through the same grey makes text vanish
    // halfway through a day/night change. Only animate within one mode.
    final brightness = switch (controller.themeMode) {
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
    };
    final animate =
        _brightness == brightness &&
        !(widget.initialize && !_restored) &&
        !MediaQuery.disableAnimationsOf(context);
    _brightness = brightness;
    if (_phase.value == _StartupPhase.ready) _restored = true;
    return MaterialApp(
      navigatorKey: _navigator,
      navigatorObservers: [_routeTracker],
      title: 'Shiori',
      locale: controller.appLanguage.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      debugShowCheckedModeBanner: false,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      themeMode: controller.themeMode,
      themeAnimationDuration: animate ? NouveauMotion.organic : Duration.zero,
      themeAnimationCurve: NouveauMotion.ease,
      builder: (context, child) {
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: nouveauSystemBars(Theme.of(context).brightness),
          child: NouveauNetworkImageScope(
            resolve: controller.network.bangumi.imageResolver,
            child: child!,
          ),
        );
      },
      routes: {'/': _home},
      initialRoute: widget.initialLink,
      // Flutter passes the full URI at cold start and a relative route
      // for subsequent Android intents. Keep Home below the first link.
      onGenerateInitialRoutes: (name) {
        final link = AniListLink.parse(name, relative: true);
        final bgm = BangumiLink.parse(name, relative: true);
        final hn = HikarinagiLink.parse(name, relative: true);
        return [
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/'),
            builder: _home,
          ),
          if (bgm != null)
            MaterialPageRoute<void>(
              settings: RouteSettings(
                name: ResolvedClipboardLink.bangumi(bgm).canonicalRoute,
              ),
              builder: _page((_) => bangumiPage(controller, bgm)),
            )
          else if (hn != null)
            MaterialPageRoute<void>(
              settings: RouteSettings(
                name: ResolvedClipboardLink.hikarinagi(hn).canonicalRoute,
              ),
              builder: _page(
                (_) =>
                    HikarinagiScreen(controller: controller, initialLink: hn),
              ),
            )
          else if (link != null)
            MaterialPageRoute<void>(
              settings: RouteSettings(
                name: ResolvedClipboardLink.anilist(
                  link,
                  rawUrl: name,
                ).canonicalRoute,
              ),
              builder: _page((_) => aniListLinkPage(controller, link)),
            ),
        ];
      },
      onGenerateRoute: (settings) {
        final routeName = settings.name ?? '';
        final bgm = BangumiLink.parse(routeName, relative: true);
        if (bgm != null) {
          return MaterialPageRoute<void>(
            settings: RouteSettings(
              name: ResolvedClipboardLink.bangumi(bgm).canonicalRoute,
              arguments: settings.arguments,
            ),
            builder: _page((_) => bangumiPage(controller, bgm)),
          );
        }
        final hn = HikarinagiLink.parse(routeName, relative: true);
        if (hn != null) {
          return MaterialPageRoute<void>(
            settings: RouteSettings(
              name: ResolvedClipboardLink.hikarinagi(hn).canonicalRoute,
              arguments: settings.arguments,
            ),
            builder: _page(
              (_) => HikarinagiScreen(controller: controller, initialLink: hn),
            ),
          );
        }
        final link = AniListLink.parse(routeName, relative: true);
        return MaterialPageRoute<void>(
          settings: link != null
              ? RouteSettings(
                  name: ResolvedClipboardLink.anilist(
                    link,
                    rawUrl: routeName,
                  ).canonicalRoute,
                  arguments: settings.arguments,
                )
              : settings,
          builder: _page(
            (context) => link != null
                ? aniListLinkPage(controller, link)
                : NouveauPage(
                    appBar: NouveauAppBar(title: const Text('AniList')),
                    body: NouveauCrestEmptyState(
                      title: context.tr('暂不支持这个链接', 'Unsupported link'),
                      subtitle: context.tr(
                        '可以前往 AniList 发现页搜索作品或人物。',
                        'Try searching for the title or person in AniList Discover.',
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
