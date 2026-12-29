import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/account.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';

const _show = BangumiSubject(
  id: 15,
  name: 'Garden in the rain',
  nameCn: '雨中庭园',
);
const _novel = BangumiSubject(id: 16, type: 1, name: 'Novel');
const _user = BangumiUser(id: 1, username: 'fixture', nickname: 'Example');
const _testToken = 'test-only-credential';

class _MockClient extends BangumiClient {
  Completer<void>? signIn;
  BangumiEntry? record;
  @override
  Future<BangumiUser> me({String? verifying}) async {
    if (verifying != _testToken) {
      throw BangumiError('令牌无效', 'Invalid token', status: 401);
    }
    await signIn?.future;
    return _user;
  }

  @override
  Future<BangumiEntry?> collection(int subjectId) async =>
      record?.subjectId == subjectId ? record : null;
}

Future<BangumiSession> _mount(
  WidgetTester t, {
  bool chinese = false,
  double scale = 1,
  bool dark = false,
  _MockClient? client,
}) async {
  SharedPreferences.setMockInitialValues({});
  final session = BangumiSession(client: client ?? _MockClient());
  addTearDown(session.dispose);
  await session.bootstrap(fetchRemote: false);
  await session.setAutoSync(false);
  t.view.physicalSize = const Size(328, 580);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(
        BotanicalPalette.coralRose,
        dark ? Brightness.dark : Brightness.light,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              BangumiAccountCard(session: session),
              for (final item in [_show, _novel])
                BangumiTrackingButton(
                  key: ValueKey('subject-${item.id}'),
                  session: session,
                  subject: item,
                ),
            ],
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return session;
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  setUp(mockCredentials);

  testWidgets(
    'settings stop reporting a retained expired account as connected',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final api = _MockClient();
      final app = AppController(bangumi: BangumiSession(client: api));
      addTearDown(app.dispose);
      await t.runAsync(() async {
        await app.bootstrap(fetchRemote: false);
        await app.bangumi.setAutoSync(false);
        await app.setViewingMode(
          ViewingMode.english,
          tracker: TrackingService.bangumi,
        );
        await app.bangumi.login(_testToken);
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ServicesCard(controller: app)),
        ),
      );
      expect(find.text('Connected · Example'), findsOneWidget);
      api.onUnauthorized!();
      await t.pump();
      expect(app.bangumi.viewer?.id, _user.id);
      expect(find.text('Connected · Example'), findsNothing);
      expect(find.textContaining('Token expired'), findsOneWidget);
    },
  );

  testWidgets(
    'Local editor saves rating, tags, comment and private status at small width',
    (t) async {
      final session = await _mount(t, chinese: true, scale: 1.35);
      await _tap(t, _key('subject-15'));
      await _tap(t, _key('bangumi-status-completed'));
      await _tap(t, _key('bangumi-rate-9'));
      await t.enterText(find.byType(TextField).first, '原创 青春、青春');
      await t.enterText(find.byType(TextField).last, '  很喜欢！  ');
      await _tap(t, _key('bangumi-save'));
      final entry = session.entry(15)!;
      expect(entry.status, BangumiStatus.completed);
      expect(entry.rate, 9);
      expect(entry.isPrivate, isTrue);
      expect(entry.tags, ['原创', '青春']);
      expect(entry.comment, '很喜欢！');
      expect(session.pendingCount, 0);
      await _tap(t, _key('subject-15'));
      await _tap(t, _key('bangumi-status-wish'));
      expect(_key('bangumi-rate-9'), findsNothing);
      await _tap(t, _key('bangumi-save'));
      expect(session.entry(15)?.rate, 0);
      expect(session.entry(15)?.status, BangumiStatus.wish);
      await _tap(t, _key('subject-15'));
      await _tap(t, find.text('移除本机收藏'));
      await _tap(t, find.text('取消').last);
      expect(session.entry(15), isNotNull);
      await _tap(t, find.text('移除本机收藏'));
      await _tap(t, find.text('移除'));
      expect(session.entry(15), isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('The collection shows chapter and volume progress separately', (
    t,
  ) async {
    final session = await _mount(t, chinese: true, scale: 1.7);
    const book = BangumiSubject(
      id: 16,
      type: 1,
      name: 'Novel',
      eps: 48,
      volumes: 6,
      totalEpisodes: 100,
    );
    await session.save(
      const BangumiEntry(subject: book, progress: 24, volumeProgress: 2),
    );
    await _tap(t, _key('subject-16'));
    expect(find.text('24 / 48 话 · 2 / 6 卷'), findsOneWidget);
    expect(find.textContaining('100'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Reading inputs can change independently, survive validation and reset',
    (t) async {
      final session = await _mount(t, scale: 1.3);
      await _tap(t, _key('subject-16'));
      await _tap(t, _key('bangumi-edit-reading'));
      await _tap(t, _key('bangumi-chapters-plus'));
      await _tap(t, _key('bangumi-volumes-plus'));
      await t.enterText(_key('bangumi-chapters'), '4.5');
      await _tap(t, _key('bangumi-save'));
      expect(find.textContaining('Enter whole numbers'), findsOneWidget);
      expect(session.entry(16), isNull);
      expect(
        t.widget<TextField>(_key('bangumi-volumes')).controller!.text,
        '1',
      );
      await t.enterText(_key('bangumi-chapters'), '12');
      await _tap(t, _key('bangumi-save'));
      final saved = session.entry(16)!;
      expect((saved.progress, saved.volumeProgress), (12, 1));
      expect(saved.isPrivate, isTrue);
      expect(saved.status, BangumiStatus.watching);
      await _tap(t, _key('subject-16'));
      expect(find.text('Ch. 12 · Vol. 1'), findsOneWidget);
      await _tap(t, _key('bangumi-edit-reading'));
      await _tap(t, _key('bangumi-volumes-minus'));
      await _tap(t, _key('bangumi-save'));
      expect(
        (session.entry(16)!.progress, session.entry(16)!.volumeProgress),
        (12, 0),
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Pasted lines stay separate and full-width counts preserve an unknown volume',
    (t) async {
      final session = await _mount(t, chinese: true);
      await session.save(const BangumiEntry(subject: _novel, progress: 12));
      await _tap(t, _key('subject-16'));
      await _tap(t, _key('bangumi-edit-reading'));
      final chapters = _key('bangumi-chapters');
      await t.enterText(chapters, '12\n5');
      await _tap(t, _key('bangumi-save'));
      expect(t.widget<TextField>(chapters).controller!.text, '12\n5');
      expect(session.entry(16)!.progress, 12);
      await t.enterText(chapters, '1７');
      await _tap(t, _key('bangumi-chapters-plus'));
      await _tap(t, _key('bangumi-save'));
      final edited = session.entry(16)!;
      expect((edited.progress, edited.volumeProgress), (18, null));
      await _tap(t, _key('subject-16'));
      await _tap(t, _key('bangumi-edit-reading'));
      await t.enterText(_key('bangumi-volumes'), '０');
      await _tap(t, _key('bangumi-save'));
      final reset = session.entry(16)!;
      expect((reset.progress, reset.volumeProgress), (18, 0));
    },
  );

  testWidgets(
    'No implicit reading writes on cancel, status change or animation',
    (t) async {
      final session = await _mount(t, chinese: true, dark: true, scale: 1.8);
      t.view.physicalSize = const Size(280, 520);
      await t.pumpAndSettle();
      await _tap(t, _key('subject-15'));
      expect(_key('bangumi-edit-reading'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, _key('subject-16'));
      await _tap(t, _key('bangumi-edit-reading'));
      await t.enterText(_key('bangumi-chapters'), '33');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(session.entry(16), isNull);
      await _tap(t, _key('subject-16'));
      await _tap(t, _key('bangumi-status-completed'));
      await _tap(t, _key('bangumi-save'));
      expect(session.entry(16)!.status, BangumiStatus.completed);
      expect(session.entry(16)!.progress, 0);
      expect(session.entry(16)!.volumeProgress, isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('A new account cannot submit a previous reading draft', (
    t,
  ) async {
    final session = await _mount(t);
    await _tap(t, _key('subject-16'));
    await _tap(t, _key('bangumi-edit-reading'));
    await t.enterText(_key('bangumi-volumes'), '61');
    await t.runAsync(() => session.login(_testToken));
    await t.pumpAndSettle();
    expect(_key('bangumi-save'), findsNothing);
    expect(find.text('61'), findsNothing);
    expect(session.pendingCount, 0);
    expect(session.entry(16), isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('English book entry keeps the draft on validation failure', (
    t,
  ) async {
    final session = await _mount(t, dark: true, scale: 1.25);
    await _tap(t, _key('subject-16'));
    expect(find.text('Reading'), findsOneWidget);
    expect(find.text('Update reading progress on Bangumi'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'a');
    await t.enterText(find.byType(TextField).last, 'Keep me');
    await _tap(t, _key('bangumi-save'));
    expect(find.textContaining('Use up to 10 tags'), findsOneWidget);
    expect(find.text('Keep me'), findsOneWidget);
    expect(session.entry(16), isNull);
    await t.enterText(find.byType(TextField).first, 'SciFi');
    await _tap(t, _key('bangumi-save'));
    expect(session.entry(16)?.comment, 'Keep me');
    expect(session.entry(16)?.subject.type, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Account changes close out the old editor without publishing its draft',
    (t) async {
      final session = await _mount(t);
      await _tap(t, _key('subject-15'));
      await t.enterText(find.byType(TextField).last, 'Guest draft');
      await session.login(_testToken);
      await t.pumpAndSettle();
      expect(_key('bangumi-save'), findsNothing);
      expect(find.text('Guest draft'), findsNothing);
      await _tap(t, find.text('Close'));
      expect(session.entry(15), isNull);
      expect(session.pendingCount, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Token uses standard keyboard, is validated and disconnected without copying guest records',
    (t) async {
      final session = await _mount(t, scale: 1.35);
      await session.save(const BangumiEntry(subject: _show));
      await t.pumpAndSettle();
      await _tap(t, find.text('Connect Bangumi'));
      final token = _key('bangumi-token');
      final input = t.widget<TextField>(token);
      expect(input.obscureText, isFalse);
      expect(input.autocorrect, isFalse);
      expect(input.enableSuggestions, isTrue);
      expect(input.enableIMEPersonalizedLearning, isTrue);
      expect(input.keyboardType, TextInputType.text);
      await t.enterText(token, 'https://example.invalid/secret');
      await _tap(t, find.text('Connect'));
      expect(find.textContaining('Paste your personal token'), findsOneWidget);
      expect(session.viewer, isNull);
      await t.enterText(token, _testToken);
      await _tap(t, find.text('Connect'));
      expect(session.viewer?.id, 1);
      expect(session.entry(15), isNull);
      await _tap(t, find.text('Manage account'));
      await _tap(t, find.text('Import local titles'));
      await _tap(t, find.text('Select all'));
      await _tap(t, find.text('Import 1'));
      expect(session.entry(15)?.isPrivate, isTrue);
      expect(session.pendingCount, 1);
      await _tap(t, find.text('Disconnect'));
      await _tap(t, find.text('Disconnect').last);
      expect(session.viewer, isNull);
      expect(session.entry(15), isNotNull);
      expect(session.pendingCount, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('A dismissed verification cannot sign into an account later', (
    t,
  ) async {
    final api = _MockClient()..signIn = Completer<void>();
    final session = await _mount(t, chinese: true, dark: true, client: api);
    await _tap(t, find.text('连接 Bangumi'));
    await t.enterText(_key('bangumi-token'), _testToken);
    await _tap(t, find.text('连接'));
    expect(find.text('连接中…'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    api.signIn!.complete();
    await t.pumpAndSettle();
    expect(session.viewer, isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Constructing outside runAsync does not pin subsequent storage transactions to a zone',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final session = BangumiSession(client: _MockClient());
      addTearDown(session.dispose);
      await t.runAsync(
        () => session
            .bootstrap(fetchRemote: false)
            .timeout(const Duration(seconds: 5)),
      );
      await session.save(const BangumiEntry(subject: _show));
      await t.runAsync(
        () => session.removeLocal(_show.id).timeout(const Duration(seconds: 5)),
      );
      expect(session.entries, isEmpty);
    },
  );

  testWidgets('Book review previews the progress that Keep local will save', (
    t,
  ) async {
    final api = _MockClient()
      ..record = const BangumiEntry(
        subject: _novel,
        progress: 12,
        volumeProgress: 3,
      );
    final session = await _mount(t, client: api);
    await session.login(_testToken);
    await session.refreshSubject(16, manual: true);
    await session.save(session.entry(16)!, chaptersRead: 0);
    api.record = api.record!.copyWith(progress: 17, volumeProgress: 4);
    await t.pumpAndSettle();
    await _tap(t, find.text('Manage account'));
    await _tap(t, find.text('Review changes'));
    expect(find.textContaining('Ch. 0 · Vol. 3'), findsOneWidget);
    expect(find.textContaining('Ch. 17 · Vol. 4'), findsOneWidget);
    expect(find.textContaining('Ch. 0 · Vol. 4'), findsOneWidget);
    expect(session.entry(16)!.volumeProgress, 3);
    expect(session.pendingCount, 1);
  });

  testWidgets(
    'Pending changes show the actual differing episode and can be discarded',
    (t) async {
      final session = await _mount(t, scale: 1.3);
      await session.login(_testToken);
      await session.setEpisode(
        _show,
        const BangumiEpisode(id: 101, subjectId: 15),
        BangumiEpisodeState.watched,
      );
      await t.pumpAndSettle();
      await _tap(t, find.text('Manage account'));
      await _tap(t, find.text('Review changes'));
      expect(find.text('Episode #101'), findsOneWidget);
      expect(find.text('Local Watched · Bangumi Unmarked'), findsOneWidget);
      await _tap(t, find.text('Use Bangumi'));
      expect(session.entry(15), isNull);
      expect(session.pendingCount, 0);
      expect(t.takeException(), isNull);
    },
  );
}
