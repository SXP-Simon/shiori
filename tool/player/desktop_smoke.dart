import 'dart:io';

import 'package:flutter/material.dart';

import 'frame_smoke.dart';

/// Separate test entry point. No test assets or switches ship with the app.
Future<void> main() async {
  final root = Platform.environment['SHIORI_SMOKE_DIR']!;
  File file(String name) => File('$root/$name');
  final navigator = GlobalKey<NavigatorState>();
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MaterialApp(navigatorKey: navigator, home: const Scaffold()));
  await WidgetsBinding.instance.endOfFrame;
  try {
    await verifyVideoFrame(
      navigator.currentState!.overlay!,
      file: file,
      onStage: (value) => file('stage.txt').writeAsStringSync(value),
    ).timeout(const Duration(seconds: 50));
    await file('passed').writeAsString('Verified video and captions');
    exit(0);
  } catch (error, stack) {
    await file('error.txt').writeAsString('$error\n$stack');
    exit(1);
  }
}
