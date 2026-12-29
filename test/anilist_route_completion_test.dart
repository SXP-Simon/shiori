import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/custom_list.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _viewer = <String, dynamic>{
  'id': 42,
  'name': 'Reader',
  'unreadNotificationCount': 7,
  'mediaListOptions': {
    'scoreFormat': 'POINT_10_DECIMAL',
    'animeList': {
      'customLists': ['Existing'],
    },
  },
};
const _row = <String, dynamic>{
  'id': 101,
  'mediaId': 11,
  'userId': 42,
  'status': 'CURRENT',
  'progress': 4,
  'private': true,
  'notes': 'private note',
  'updatedAt': 100,
};
final _media = AniListMediaInfo.fromGraphQl({
  'id': 11,
  'type': 'ANIME',
  'episodes': 12,
  'title': {'english': 'Private show'},
  'mediaListEntry': _row,
});
const _name = ValueKey('anilist-group-name');

class _Flow {
  final api = AniListFixture();
  late final app = AppController(anilist: api.client);
  final navigator = GlobalKey<NavigatorState>();
  final pending = Completer<AniListJson>();
  final started = Completer<void>();

  Future<void> login(String hold) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(app.dispose);
    api.respond = (_, _) => {'Viewer': _viewer};
    await app.bootstrap(fetchRemote: false);
    await app.connectAniListWithToken('fixture');
    api.calls.clear();
    api.respond = (query, _) {
      if (query.contains(hold)) {
        started.complete();
        return pending.future;
      }
      return {
        'Viewer': _viewer,
        'MediaList': _row,
        'Page': {'notifications': []},
      };
    };
  }

  Future<BuildContext> mount(WidgetTester t, String hold) async {
    t.view.physicalSize = const Size(480, 1250);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() => login(hold));
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        locale: AppLanguage.en.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
        home: const Scaffold(body: Text('Home')),
      ),
    );
    await t.pumpAndSettle();
    return t.element(find.text('Home'));
  }

  Future<void> coverAndComplete(WidgetTester t, AniListJson data) async {
    expect(started.isCompleted, isTrue);
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Cover'))),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    pending.complete(data);
    await t.pumpAndSettle();
    expect(find.text('Cover'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(navigator.currentState!.canPop(), isFalse);
    expect(find.text('Home'), findsOneWidget);
  }
}

Future<void> _tap(WidgetTester t, String label) async {
  final target = find.text(label);
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pump();
  await t.pump(const Duration(milliseconds: 450));
}

void main() {
  setUp(mockCredentials);

  testWidgets(
    'a cancelled connection cannot retain the previous account’s token',
    (t) async {
      final flow = _Flow();
      final home = await flow.mount(t, 'Viewer');
      final result = showAniListConnectSheet(home, flow.app);
      await t.pumpAndSettle();
      final token = find.byKey(const ValueKey('anilist-token'));
      final field = t.widget<TextField>(token);
      expect(field.obscureText, isFalse);
      expect(field.autocorrect, isFalse);
      expect(field.autofillHints, isNull);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(
        field.enableSuggestions,
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
      );
      expect(field.keyboardType, TextInputType.text);
      final mode = find.byType(PrismSegmentedPill<int>);
      expect(t.widget<PrismSegmentedPill<int>>(mode).enabled, isTrue);
      await t.enterText(token, 'sensitive-fixture');
      await _tap(t, 'Connect');
      expect(flow.started.isCompleted, isTrue);
      expect(t.widget<PrismSegmentedPill<int>>(mode).enabled, isFalse);
      await flow.app.disconnectAniList();
      await t.pump();
      expect(t.widget<TextField>(token).controller!.text, isEmpty);
      flow.pending.complete({'Viewer': _viewer});
      await t.pumpAndSettle();
      expect(flow.app.anilistUser, isNull);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await result;
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'a successful connection still closes after the session changes',
    (t) async {
      final flow = _Flow();
      final home = await flow.mount(t, 'Viewer');
      final result = showAniListConnectSheet(home, flow.app);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'new-fixture');
      await _tap(t, 'Connect');
      flow.pending.complete({
        'Viewer': {..._viewer, 'id': 43},
      });
      await t.pumpAndSettle();
      expect(flow.navigator.currentState!.canPop(), isFalse);
      expect(flow.app.store.loadAniListUser()?.id, 43);
      await result;
    },
  );

  for (final remove in [false, true]) {
    final operation = remove ? 'DeleteMediaListEntry' : 'SaveMediaListEntry';
    testWidgets('$operation completes the sheet beneath a newer route', (
      t,
    ) async {
      final flow = _Flow();
      final home = await flow.mount(t, operation);
      final result = showAniListEntrySheet(home, flow.app, _media);
      await t.pumpAndSettle();
      if (remove) {
        await _tap(t, 'Remove from list');
        await _tap(t, 'Remove');
      } else {
        final notes = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == 'Notes (optional)',
        );
        await t.enterText(notes, 'revised');
        await _tap(t, 'Save & sync');
      }
      await flow.coverAndComplete(t, {
        operation: remove
            ? {'deleted': true}
            : {..._row, 'notes': 'revised', 'updatedAt': 110},
      });
      final media = await result;
      expect(media?.id, 11);
      expect(media?.mediaListEntry?.notes, remove ? null : 'revised');
    });
  }

  testWidgets('sign-out hides the title and disables delete confirmation', (
    t,
  ) async {
    final flow = _Flow();
    final home = await flow.mount(t, 'DeleteMediaListEntry');
    final result = showAniListEntrySheet(home, flow.app, _media);
    await t.pumpAndSettle();
    await _tap(t, 'Remove from list');
    expect(find.textContaining('This deletes progress'), findsOneWidget);
    await flow.app.disconnectAniList();
    await t.pumpAndSettle();
    expect(
      find.textContaining('Private show', skipOffstage: false),
      findsNothing,
    );
    expect(find.text('Remove', skipOffstage: false), findsNothing);
    await _tap(t, 'Account changed. Close this sheet.');
    await _tap(t, 'Close');
    expect(await result, isNull);
    expect(flow.api.calls, isEmpty);
  });

  for (final disconnect in [false, true]) {
    final hold = disconnect ? 'ListSettings' : 'AddCustomList';
    testWidgets('custom lists handle a suspended $hold safely', (t) async {
      final flow = _Flow();
      final home = await flow.mount(t, hold);
      final result = createAniListGroup(home, flow.app, AniListKind.anime);
      await t.pumpAndSettle();
      await t.enterText(find.byKey(_name), 'Weekend');
      await _tap(t, 'Create');
      expect(flow.started.isCompleted, isTrue);
      if (disconnect) {
        await flow.app.disconnectAniList();
        await t.pumpAndSettle();
        expect(find.byKey(_name, skipOffstage: false), findsNothing);
        flow.pending.complete({'Viewer': _viewer});
        await t.pumpAndSettle();
        expect(flow.api.calls, hasLength(1));
        await _tap(t, 'Account changed. Close this sheet.');
        expect(await result, isNull);
      } else {
        await flow.coverAndComplete(t, {
          'UpdateUser': {
            'id': 42,
            'mediaListOptions': {
              'animeList': {
                'customLists': ['Existing', 'Weekend'],
              },
            },
          },
        });
        expect(await result, 'Weekend');
      }
    });
  }

  test(
    'a slow Viewer cannot restore a badge after a successful reset',
    () async {
      final flow = _Flow();
      await flow.login('Viewer');
      final app = flow.app;
      final old = app.refreshAniListProfile();
      await flow.started.future;
      await app.markAniListNotificationsRead();
      expect(app.anilistUser?.unreadNotifications, 0);
      flow.pending.complete({
        'Viewer': {..._viewer, 'name': 'Updated'},
      });
      expect((await old)?.unreadNotifications, 0);
      expect(app.anilistUser?.name, 'Updated');
      expect(app.store.loadAniListUser()?.unreadNotifications, 0);
      flow.api.respond = (_, _) => {
        'Viewer': {..._viewer, 'unreadNotificationCount': 2},
      };
      await app.refreshAniListProfile();
      expect(app.anilistUser?.unreadNotifications, 2);
    },
  );

  test('an old reset cannot clear a replacement account’s badge', () async {
    final flow = _Flow();
    await flow.login('resetNotificationCount:true');
    final app = flow.app;
    final reset = app.markAniListNotificationsRead();
    await flow.started.future;
    flow.api.respond = (_, _) => {
      'Viewer': {..._viewer, 'id': 43, 'unreadNotificationCount': 3},
    };
    await app.connectAniListWithToken('replacement');
    flow.pending.complete({
      'Page': {'notifications': []},
    });
    await reset;
    expect(app.anilistUser?.id, 43);
    expect(app.store.loadAniListUser()?.unreadNotifications, 3);
  });

  test('a failed reset leaves an in-flight Viewer authoritative', () async {
    final flow = _Flow();
    await flow.login('Viewer');
    final old = flow.app.refreshAniListProfile();
    await flow.started.future;
    flow.api.respond = (_, _) => {'Page': null};
    await expectLater(
      flow.app.markAniListNotificationsRead(),
      throwsA(isA<StateError>()),
    );
    expect(flow.app.anilistUser?.unreadNotifications, 7);
    flow.pending.complete({
      'Viewer': {..._viewer, 'unreadNotificationCount': 9},
    });
    expect((await old)?.unreadNotifications, 9);
  });
}
