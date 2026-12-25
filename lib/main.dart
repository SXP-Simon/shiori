import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'package:shiori/state/app_controller.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/screens/root_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  PaintingBinding.instance.imageCache.maximumSizeBytes = 200 << 20;

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );

  final controller = AppController();
  await controller.bootstrap(fetchRemote: true);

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
          home: RootShell(controller: controller),
        );
      },
    );
  }
}
