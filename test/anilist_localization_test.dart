import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/main.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _work = {
  'id': 40,
  'type': 'ANIME',
  'title': {'english': 'Sample title'},
  'episodes': 13,
  'format': 'TV_SHORT',
  'season': 'FALL',
  'seasonYear': 2026,
  'startDate': {'year': 2026, 'month': 10, 'day': 1},
  'rankings': [
    {'rank': 12, 'allTime': true, 'type': 'RATED'},
  ],
  'mediaListEntry': {
    'id': 70,
    'mediaId': 40,
    'status': 'CURRENT',
    'progress': 3,
    'notes': 'Keep this draft',
    'private': true,
  },
};

Future<void> _switch(
  WidgetTester t,
  AppController app,
  AppLanguage language,
) async {
  await t.runAsync(() => app.setAppLanguage(language));
  await t.pumpAndSettle();
}

Future<AppController> _start(
  WidgetTester t,
  AniListFixture api,
  String route, {
  bool authenticated = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final app = AppController(anilist: api.client);
  addTearDown(app.dispose);
  t.view.physicalSize = const Size(320, 760);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.runAsync(() async {
    await app.bootstrap(fetchRemote: false);
    if (authenticated) await app.connectAniListWithToken('fixture');
  });
  expect(app.appLanguage, AppLanguage.en);
  await t.pumpWidget(ShioriApp(controller: app, initialLink: route));
  await t.pumpAndSettle();
  return app;
}

void main() {
  setUp(mockCredentials);

  test(
    'Only localize catalog metadata, never change posts or the API keys',
    () {
      final media = AniListMediaInfo.fromGraphQl(_work);
      expect(media.details.startDate.format(chinese: false), 'Oct 1, 2026');
      expect(media.details.startDate.format(chinese: true), '2026 年 10 月 1 日');
      expect(
        media.details.rankings.single.format(chinese: false),
        '#12 Top rated · All time',
      );
      expect(aniListLabel('TV_SHORT', chinese: false), 'TV short');
      expect(aniListLabel('JAPANESE', chinese: false), 'Japanese');
      expect(aniListLabel('ENGLISH', chinese: true), '英语');
      expect(aniListLabel('2026 · ONE_SHOT', chinese: true), '2026 · 短篇漫画');
      expect(aniListLabel('2026 · MOVIE', chinese: false), '2026 · Movie');
      expect(
        AniListMediaStatus.current.labelFor(AniListKind.manga, chinese: false),
        'Reading',
      );
      expect(AniListMediaStatus.current.apiValue, 'CURRENT');
      final notice = AniListNotification.fromGraphQl({
        'type': 'ACTIVITY_REPLY',
        'user': {'id': 1, 'name': 'Reader'},
      });
      expect(
        notice.textFor(chinese: false),
        'Reader · replied to your activity',
      );
      expect(notice.textFor(chinese: true), 'Reader · 回复了你的动态');
      final update = AniListActivityItem.fromGraphQl({
        '__typename': 'ListActivity',
        'status': 'watched episode',
        'progress': '5',
      });
      expect(update.summaryFor(chinese: false), 'Watched episode 5');
      expect(update.summaryFor(chinese: true), '看了第 5 集');
      const original = '习惯用中文写评论 · _not a label_';
      final post = AniListActivityItem.fromGraphQl({'text': original});
      for (final chinese in [true, false]) {
        expect(post.summaryFor(chinese: chinese), original);
      }
    },
  );

  testWidgets(
    'An English deep link opens an editable private entry and switching languages keeps the draft',
    (t) async {
      final api = AniListFixture()
        ..respond = (query, variables) {
          if (query.contains('Viewer {')) {
            return {
              'Viewer': {'id': 99, 'name': 'Viewer'},
            };
          }
          expect(query, contains('Media(id:'));
          return {'Media': _work};
        };
      final app = await _start(
        t,
        api,
        'https://anilist.co/anime/40/sample',
        authenticated: true,
      );
      expect(find.byType(AniListMediaDetailScreen), findsOneWidget);
      expect(find.text('Fall 2026'), findsOneWidget);
      expect(find.text('TV short'), findsOneWidget);
      final tracking = find.textContaining('Watching · 3');
      await t.ensureVisible(tracking);
      await t.tap(tracking);
      await t.pumpAndSettle();
      expect(find.text('AniList watch progress'), findsOneWidget);
      expect(find.text('Keep this draft'), findsOneWidget);
      await t.enterText(find.byType(TextField).last, 'Draft 草稿');
      await t.tap(find.byTooltip('Increase progress'));
      await t.pumpAndSettle();
      final requests = api.calls.length;
      await _switch(t, app, AppLanguage.zh);
      expect(find.text('AniList 追番记录'), findsOneWidget);
      expect(find.text('私密记录'), findsOneWidget);
      await _switch(t, app, AppLanguage.en);
      expect(find.text('Draft 草稿'), findsOneWidget);
      expect(find.text('Private entry'), findsOneWidget);
      expect(t.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(
        t.widget<TextField>(find.byType(TextField).first).controller!.text,
        '4',
      );
      expect(api.calls, hasLength(requests));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A character profile, aliases and credits change language without another fetch',
    (t) async {
      final api = AniListFixture()
        ..respond = (query, variables) {
          if (query.contains('credits:')) {
            return {
              'profile': {
                'credits': {
                  'edges': [
                    {'node': _work, 'characterRole': 'MAIN'},
                  ],
                },
              },
            };
          }
          return {
            'profile': {
              'id': 16,
              'name': {
                'full': 'Mina',
                'alternativeSpoiler': ['The captain'],
              },
              'favourites': 2250,
              'dateOfBirth': {'month': 3, 'day': 30},
              'gender': 'Female',
            },
          };
        };
      final app = await _start(t, api, 'shiori://anilist/character/16');
      expect(find.byType(AniListProfileScreen), findsOneWidget);
      expect(find.text('Birthday'), findsOneWidget);
      expect(find.text('Mar 30'), findsOneWidget);
      expect(find.text('Female'), findsOneWidget);
      expect(find.text('Appearances'), findsOneWidget);
      expect(find.textContaining('Favorite · 2.'), findsOneWidget);
      await t.tap(find.text('Show spoiler aliases'));
      await t.pumpAndSettle();
      final requests = api.calls.length;
      await _switch(t, app, AppLanguage.zh);
      expect(find.text('生日'), findsOneWidget);
      expect(find.text('3 月 30 日'), findsOneWidget);
      expect(find.textContaining('The captain'), findsOneWidget);
      expect(find.text('登场作品'), findsOneWidget);
      expect(api.calls, hasLength(requests));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Thread reply tree stays collapsed when translating the interface',
    (t) async {
      final api = AniListFixture()
        ..respond = (query, variables) {
          if (query.contains('Thread(id:')) {
            return {
              'Thread': {
                'id': 42,
                'title': 'A public thread',
                'body': '<p>原文</p>',
                'replyCount': 2,
              },
            };
          }
          return {
            'Page': {
              'replies': [
                {
                  'id': 14,
                  'comment': '<p>First reply</p>',
                  'childComments': [
                    {'id': 15, 'comment': '<p>Nested reply</p>'},
                  ],
                },
              ],
            },
          };
        };
      final app = await _start(t, api, 'https://anilist.co/forum/thread/42');
      expect(find.byType(AniListDiscussionScreen), findsOneWidget);
      expect(find.text('Replies'), findsOneWidget);
      expect(find.textContaining('原文', findRichText: true), findsOneWidget);
      final collapse = find.text('Hide 1 reply');
      await t.ensureVisible(collapse);
      await t.tap(collapse);
      await t.pumpAndSettle();
      await _switch(t, app, AppLanguage.zh);
      expect(find.text('展开 1 条回复'), findsOneWidget);
      expect(
        find.textContaining('Nested reply', findRichText: true),
        findsNothing,
      );
      await _switch(t, app, AppLanguage.en);
      await t.tap(find.text('Show 1 reply'));
      await t.pumpAndSettle();
      expect(
        find.textContaining('Nested reply', findRichText: true),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );

  test(
    'An AniList error can be shown in either language after a failed request',
    () async {
      final api = AniListFixture()..status = 429;
      try {
        await api.client.fetchActivity(24);
        fail('Rate-limited requests must fail.');
      } on StateError catch (e) {
        expect(localizedErrorMessage(e, chinese: false), contains('31s'));
        expect(localizedErrorMessage(e, chinese: true), contains('31 秒'));
      }
    },
  );
}
