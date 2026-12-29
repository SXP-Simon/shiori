import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

final surface = find.byType(NouveauToast);

Future<BuildContext> _open(WidgetTester t) async {
  late BuildContext context;
  await t.pumpWidget(
    MaterialApp(
      theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.dark),
      home: Builder(
        builder: (ctx) {
          context = ctx;
          return const Scaffold();
        },
      ),
    ),
  );
  return context;
}

Future<void> _shown(WidgetTester t) async {
  await t.pumpAndSettle();
  expect(surface, findsOneWidget);
}

void main() {
  testWidgets('the host forwards localized messages and undo to Shiori UI', (
    t,
  ) async {
    final context = await _open(t);
    showSuccessToast(
      context,
      '已删除一条观看记录',
      icon: Icons.history_rounded,
      action: (
        label: '撤销',
        onTap: () => showToast(context, '已恢复观看记录', tone: ToastTone.info),
      ),
    );
    await _shown(t);
    final notice = t.widget<ShioriToast>(surface);
    expect(notice.tone, NouveauToastTone.success);
    expect(notice.icon, Icons.history_rounded);
    expect(notice.message, '已删除一条观看记录');
    await t.tap(find.text('撤销'));
    await _shown(t);
    expect(find.text('已恢复观看记录'), findsOneWidget);
    expect(t.widget<NouveauToast>(surface).tone, NouveauToastTone.info);
    dismissToast(context);
    await t.pump();
    expect(surface, findsNothing);
  });

  testWidgets('a late result cannot replace the latest switch choice', (
    t,
  ) async {
    final context = await _open(t);
    final first = Completer<void>();
    var enabled = true;
    final toggle = reportAction(
      context,
      () => first.future,
      success: 'Enabled',
      failure: 'Not saved',
      isRelevant: () => enabled,
    );
    enabled = false;
    await reportAction(
      context,
      () async {},
      success: 'Disabled',
      failure: 'Not saved',
      isRelevant: () => !enabled,
    );
    await _shown(t);
    first.completeError(StateError('old response'));
    await toggle;
    await t.pump();
    expect(find.text('Disabled'), findsOneWidget);
    expect(find.text('Not saved'), findsNothing);
  });

  testWidgets(
    'a completed request does not report success above an unrelated page',
    (t) async {
      final context = await _open(t);
      final pending = Completer<void>();
      final task = reportAction(
        context,
        () => pending.future,
        success: 'Saved',
        failure: 'Failed',
      );
      expect(surface, findsNothing);
      unawaited(
        Navigator.of(
          context,
        ).push<void>(MaterialPageRoute(builder: (_) => const Scaffold())),
      );
      await t.pumpAndSettle();
      pending.complete();
      await task;
      await t.pumpAndSettle();
      expect(surface, findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await reportAction(
        context,
        () => Future.error(StateError('private data')),
        success: 'Saved',
        failure: 'Failed',
      );
      await _shown(t);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.textContaining('private data'), findsNothing);
    },
  );
}
