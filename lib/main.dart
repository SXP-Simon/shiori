import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/root_shell.dart';
import 'package:shiori_ui/shiori_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  PaintingBinding.instance.imageCache.maximumSizeBytes = 200 << 20;

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  final controller = AppController();
  // Paint the cached feed or placeholders while the network request runs.
  await controller.bootstrap(fetchRemote: false);
  unawaited(controller.refreshHome());
  unawaited(controller.updates.initialize());

  runApp(ShioriApp(controller: controller));
}

class ShioriApp extends StatelessWidget {
  const ShioriApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'Shiori',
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
          home: RootShell(controller: controller),
        );
      },
    );
  }
}
