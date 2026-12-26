import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/screens/root_shell.dart';
import 'package:shiori_ui/shiori_ui.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  PaintingBinding.instance.imageCache.maximumSizeBytes = 200 << 20;

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  final controller = AppController();
  // Paint the cached feed or placeholders while the network request runs.
  await controller.bootstrap(fetchRemote: false);
  unawaited(controller.refreshHome());
  unawaited(controller.updates.initialize());

  final link = arguments
      .where((arg) => AniListLink.parse(arg) != null)
      .firstOrNull;
  runApp(ShioriApp(controller: controller, initialLink: link));
}

class ShioriApp extends StatelessWidget {
  const ShioriApp({super.key, required this.controller, this.initialLink});

  final String? initialLink;

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'Shiori',
          locale: controller.appLanguage.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          debugShowCheckedModeBanner: false,
          theme: buildNouveauTheme(controller.palette, Brightness.light),
          darkTheme: buildNouveauTheme(controller.palette, Brightness.dark),
          themeMode: controller.themeMode,
          themeAnimationDuration: NouveauMotion.organic,
          themeAnimationCurve: NouveauMotion.ease,
          builder: (context, child) {
            final dark = Theme.of(context).brightness == Brightness.dark;
            final bars = dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: bars.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              ),
              child: child!,
            );
          },
          routes: {'/': (_) => RootShell(controller: controller)},
          initialRoute: initialLink,
          // Flutter passes the full URI at cold start and a relative route
          // for subsequent Android intents. Keep Home below the first link.
          onGenerateInitialRoutes: (name) {
            final link = AniListLink.parse(name, relative: true);
            return [
              MaterialPageRoute<void>(
                settings: const RouteSettings(name: '/'),
                builder: (_) => RootShell(controller: controller),
              ),
              if (link != null)
                MaterialPageRoute<void>(
                  settings: RouteSettings(name: name),
                  builder: (_) => aniListLinkPage(controller, link),
                ),
            ];
          },
          onGenerateRoute: (settings) {
            final link = AniListLink.parse(settings.name ?? '', relative: true);
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => link != null
                  ? aniListLinkPage(controller, link)
                  : Scaffold(
                      appBar: AppBar(title: const Text('AniList')),
                      body: NouveauCrestEmptyState(
                        title: context.tr('暂不支持这个链接', 'Unsupported link'),
                        subtitle: context.tr(
                          '可以前往 AniList 发现页搜索作品或人物。',
                          'Try searching for the title or person in AniList Discover.',
                        ),
                      ),
                    ),
            );
          },
        );
      },
    );
  }
}
