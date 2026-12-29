import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/player_inputs.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/settings_subpages.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _space = PlayerKey(LogicalKeyboardKey.space);
const _combo = PlayerKey(
  LogicalKeyboardKey.keyP,
  PlayerKey.ctrl | PlayerKey.shift,
);

Future<LocalShelfStore> _open(WidgetTester tester, {bool zh = false}) async {
  SharedPreferences.setMockInitialValues({});
  final controller = AppController();
  addTearDown(controller.dispose);
  await controller.store.init();
  await tester.pumpWidget(
    MaterialApp(
      locale: zh ? AppLanguage.zh.locale : AppLanguage.en.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(
        BotanicalPalette.celadon,
        zh ? Brightness.dark : Brightness.light,
      ),
      home: PlaybackStorageSettingsScreen(controller: controller),
    ),
  );
  await tester.pumpAndSettle();
  await _tap(tester, zh ? '快捷键与手势' : 'Shortcuts & gestures');
  return controller.store;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'missing or corrupt settings retain defaults and explicit unbindings survive',
    () {
      expect(PlayerInputs.decode('not JSON'), same(PlayerInputs.defaults));
      final restored = PlayerInputs.decode(
        '{"bindings":{"toggle":[[-1,0]],"mute":[],"play":[[45,64]]},"seek":-7,"hold":42,"taps":{"right":"invalid","left":"toggle"}}',
      );
      expect(restored.owner(_space), PlayerCommand.toggle);
      expect(restored.keys(PlayerCommand.mute), isEmpty);
      expect(restored.keys(PlayerCommand.play), PlayerCommand.play.defaults);
      expect(restored.seekSeconds, 10);
      expect(restored.holdRate, 0);
      expect(restored.tap(TapZone.right), DoubleTapAction.forward);
      expect(restored.tap(TapZone.left), DoubleTapAction.toggle);
    },
  );

  testWidgets('transfer multiple keys atomically, cancel, disable and reset', (
    tester,
  ) async {
    final store = await _open(tester);
    final saved = store.playerInputs;
    await _tap(tester, 'Seek forward');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('will be removed from “Play / pause”'),
      findsOneWidget,
    );
    await _tap(tester, 'Cancel');
    expect(saved.value.owner(_space), PlayerCommand.toggle);

    await _tap(tester, 'Seek forward');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('Ctrl + Shift + P'), findsOneWidget);
    await _tap(tester, 'Replace & save');
    expect(saved.value.keys(PlayerCommand.forward), [
      ...PlayerCommand.forward.defaults,
      _space,
      _combo,
    ]);
    expect(saved.value.owner(_space), PlayerCommand.forward);
    final reopened = LocalShelfStore();
    await reopened.init();
    expect(
      reopened.playerInputs.value.keys(PlayerCommand.forward),
      saved.value.keys(PlayerCommand.forward),
    );
    expect(
      reopened.playerInputs.value.keys(PlayerCommand.toggle),
      isNot(contains(_space)),
    );

    await _tap(tester, 'Play / pause');
    await _tap(tester, 'Reset action');
    await _tap(tester, 'Replace & save');
    expect(saved.value.owner(_space), PlayerCommand.toggle);
    expect(saved.value.owner(_combo), PlayerCommand.forward);
    await _tap(tester, 'Seek forward');
    await _tap(tester, 'Clear');
    await _tap(tester, 'Save');
    expect(saved.value.keys(PlayerCommand.forward), isEmpty);
    await _tap(tester, 'Reset all');
    await _tap(tester, 'Restore defaults');
    expect(
      saved.value.keys(PlayerCommand.forward),
      PlayerCommand.forward.defaults,
    );
    expect(saved.value.owner(_combo), isNull);
  });

  testWidgets(
    'compact Chinese settings persist double-tap, seek and hold choices',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 630));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = await _open(tester, zh: true);
      await _tap(tester, '手势');
      await _tap(tester, '双击左侧');
      await _tap(tester, '切换全屏');
      await _tap(tester, '双击与按键跳转');
      await _tap(tester, '15 秒');
      await _tap(tester, '长按倍速');
      await _tap(tester, '2.5×');
      expect(
        store.playerInputs.value.tap(TapZone.left),
        DoubleTapAction.fullscreen,
      );
      final reopened = LocalShelfStore();
      await reopened.init();
      final settings = reopened.playerInputs.value;
      expect(settings.seekSeconds, 15);
      expect(settings.holdRate, 2.5);
      expect(settings.tap(TapZone.left), DoubleTapAction.fullscreen);
      expect(settings.tap(TapZone.center), DoubleTapAction.toggle);
      expect(tester.takeException(), isNull);
    },
  );
}
