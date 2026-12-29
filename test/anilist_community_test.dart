import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/catalog.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/notifications.dart';
import 'package:shiori/ui/anilist/user.dart';
import 'package:shiori/ui/screens/anilist_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _user = {'name': 'Reader', 'id': 42};
const _viewer = {'id': 123, 'name': 'Fixture', 'unreadNotificationCount': 5};
const _anime = {
  'id': 1,
  'type': 'ANIME',
  'title': {'english': 'First show'},
};
const _manga = {
  'id': 2,
  'type': 'MANGA',
  'title': {'english': 'Comic title'},
};
const _topic = {
  'id': 52,
  'title': 'New topic',
  'user': _user,
  'viewCount': 4356,
  'replyCount': 0,
  'categories': [
    {'id': 1, 'name': 'Anime'},
  ],
  'mediaCategories': [_anime],
};
const _activity = {
  'id': 30,
  '__typename': 'TextActivity',
  'text': 'Original post',
  'user': _user,
  'likeCount': 3,
  'replyCount': 1,
};
const _review = {
  'id': 22,
  'userId': 42,
  'mediaId': 1,
  'private': false,
  'updatedAt': 1700000000,
  'body': '<b>Full review</b>',
  'summary': 'My impressions',
  'score': 86,
  'media': _anime,
  'user': _user,
  'rating': 3,
  'ratingAmount': 6,
};
const _entry = {
  'mediaId': 1,
  'id': 40,
  'progress': 1,
  'status': 'CURRENT',
  'private': true,
  'media': {..._anime, 'episodes': 12},
};

class _Community {
  _Community({AniListJson recommended = _manga})
    : _rec = {
        'media': _anime,
        'mediaRecommendation': recommended,
        'rating': 90,
      };

  final AniListJson _rec;
  final server = AniListFixture();
  late final controller = AppController(anilist: server.client);
  final writes = <AniListJson>[];
  bool privateMessage = false;
  bool replied = false;
  bool liked = false;
  bool followed = false;
  bool subscribed = false;
  bool blocked = false;
  AniListJson? myReview;

  AniListJson _respond(String q, AniListJson vars) {
    if (q.trimLeft().startsWith('mutation')) writes.add(vars);
    if (q.contains('ToggleLikeV2')) {
      liked = !liked;
      return {
        'ToggleLikeV2': {'isLiked': liked, 'likeCount': liked ? 4 : 3},
      };
    }
    if (q.contains('ToggleFollow')) {
      followed = !followed;
      return {
        'ToggleFollow': {'isFollowing': followed, 'isFollowRequested': false},
      };
    }
    if (q.contains('SaveActivityReply') || q.contains('SaveThreadComment')) {
      replied = true;
      return {
        'result': {'id': 72},
      };
    }
    if (q.contains('Subscription(')) {
      subscribed = vars['value'];
      return {
        'result': {'isSubscribed': subscribed},
      };
    }
    if (q.contains('SaveThread(')) {
      return {
        'SaveThread': {'id': 52},
      };
    }
    if (q.contains('SaveReview(')) {
      myReview = {
        ..._review,
        'user': _viewer,
        'userId': 123,
        'private': vars['private'],
        'summary': vars['summary'],
        'body': vars['body'],
        'rawBody': vars['body'],
        'score': vars['score'],
      };
      return {'SaveReview': myReview};
    }
    if (q.contains('rawBody:body')) {
      return {
        'Viewer': _viewer,
        'Page': {
          'reviews': [?myReview],
        },
      };
    }
    if (q.contains('RateReview')) {
      return {
        'RateReview': {..._review, 'rating': 4, 'userRating': vars['rating']},
      };
    }
    if (q.contains('SaveRecommendation')) {
      return {
        'SaveRecommendation': {
          ..._rec,
          'rating': 91,
          'userRating': vars['rating'],
        },
      };
    }
    if (q.contains('SaveMediaListEntry')) {
      return {
        'SaveMediaListEntry': {..._entry, ...vars, 'id': 40},
      };
    }
    if (q.contains('Viewer')) return {'Viewer': _viewer};
    if (q.contains('notifications(')) {
      return {
        'Page': {
          'notifications': [
            {
              'id': 61,
              'type': 'ACTIVITY_LIKE',
              'user': _user,
              'activityId': 30,
            },
            {'id': 62, 'type': 'AIRING', 'media': _anime, 'episode': 3},
          ],
        },
      };
    }
    if (q.contains('MediaListCollection')) {
      return {
        'MediaListCollection': {
          'lists': [
            {
              'entries': [
                _entry,
                {'id': 11, 'mediaId': 2, 'status': 'PLANNING', 'media': _manga},
              ],
            },
          ],
        },
      };
    }
    if (q.contains('User(')) {
      return {
        'User': {
          ..._user,
          'about': 'Biography',
          'isFollowing': followed,
          'favourites': {
            'items': {
              'nodes': [_anime],
            },
          },
        },
      };
    }
    if (q.contains('Activity(')) {
      return {
        'Activity': privateMessage
            ? {
                'id': 30,
                '__typename': 'MessageActivity',
                'messenger': _user,
                'messengerId': 42,
                'recipient': _viewer,
                'recipientId': 123,
                'isPrivate': true,
                'message': 'Private text',
              }
            : {
                ..._activity,
                'replyCount': replied ? 2 : 1,
                'isSubscribed': subscribed,
              },
      };
    }
    if (q.contains('Thread(')) {
      return {
        'Thread': {..._topic, 'body': 'Topic body'},
      };
    }
    if (q.contains('Review(')) return {'Review': myReview ?? _review};
    if (q.contains('ProgressTarget')) {
      return {
        'Media': {..._anime, 'episodes': 12, 'mediaListEntry': _entry},
      };
    }
    if (q.contains('Media(')) {
      return {
        'Media': {
          ..._anime,
          'isReviewBlocked': blocked,
          'isRecommendationBlocked': blocked,
          'recommendations': {
            'nodes': [_rec],
          },
        },
      };
    }
    return {
      'Page': {
        'activities': [_activity],
        'threads': [_topic],
        'reviews': [myReview ?? _review],
        'recommendations': [_rec],
        'likes': [_user],
        'users': [_user],
        'replies': [
          {
            'id': 71,
            'user': _user,
            'text': 'First reply',
            'comment': 'First reply',
          },
          if (replied)
            {'id': 72, 'user': _viewer, 'text': 'Saved', 'comment': 'Saved'},
        ],
        'items': [_user],
        'media': [vars['type'] == 'MANGA' ? _manga : _anime],
      },
    };
  }

  Future<void> open(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(650, 1050),
    double scale = 1,
  }) async {
    SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
    server.respond = _respond;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await controller.bootstrap(fetchRemote: false);
      await controller.connectAniListWithToken('test-token');
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  setUp(mockCredentials);
  const showRef = AniListRef(
    kind: AniListKind.anime,
    id: 11,
    name: 'The paper garden',
    favourites: 31,
  );

  Future<_Community> openFavorite(WidgetTester t) async {
    final c = _Community();
    await c.open(
      t,
      AniListFavouriteButton(controller: c.controller, ref: showRef),
    );
    return c;
  }

  testWidgets('A favorite tap uses the state of the displayed button', (
    t,
  ) async {
    final c = await openFavorite(t);
    final pending = Completer<AniListJson>();
    const saved = {
      'ToggleFavourite': {'__typename': 'Favourites'},
    };
    var writes = 0;
    c.server.respond = (query, _) {
      expect(query, contains('ToggleFavourite('));
      writes++;
      return writes == 1 ? pending.future : saved;
    };
    Future<void> tapBeforeFrame() async {
      await t.tap(find.byType(AniListFavouriteButton));
      await t.idle();
    }

    await tapBeforeFrame();
    await tapBeforeFrame();
    await t.pump();
    await t.pump(const Duration(milliseconds: 220));
    final premature = find.text('已取消喜欢').evaluate().isNotEmpty;
    pending.complete(saved);
    await t.pumpAndSettle();
    expect(writes, 1);
    expect(find.text('已喜欢 · 32'), findsOneWidget);

    // The removal finishes before another frame paints the empty heart.
    await tapBeforeFrame();
    expect(c.controller.aniListSession.favourite(showRef).selected, isFalse);
    await tapBeforeFrame();
    await t.pumpAndSettle();
    expect(writes, 2);
    expect(find.text('喜欢 · 31'), findsOneWidget);
    expect(find.text('已取消喜欢'), findsOneWidget);
    expect(premature, isFalse);
  });

  testWidgets(
    'A previous viewer’s favorite button cannot write after sign-in',
    (t) async {
      final c = await openFavorite(t);
      c.server.respond = (_, _) => {
        'Viewer': {..._viewer, 'id': 456},
      };
      final login = c.controller.connectAniListWithToken('other');
      await t.idle();
      expect(c.controller.anilistUser?.id, 456);
      final calls = c.server.calls.length;
      await t.tap(find.text('喜欢 · 31'));
      await t.pumpAndSettle();
      await login;
      expect(c.server.calls, hasLength(calls));
    },
  );

  testWidgets('An incomplete favorite receipt explains how to retry safely', (
    t,
  ) async {
    final c = await openFavorite(t);
    var writes = 0;
    c.server.respond = (query, _) {
      if (query.contains('ToggleFavourite(')) {
        writes++;
        return {'ToggleFavourite': null};
      }
      return {
        'target': {
          '__typename': 'Media',
          'id': 11,
          'type': 'ANIME',
          'isAdult': false,
          'isFavouriteBlocked': false,
          'isFavourite': true,
          'favourites': 32,
        },
      };
    };
    await _tap(t, find.text('喜欢 · 31'));
    expect(find.textContaining('再点一次会先核对'), findsOneWidget);
    await _tap(t, find.text('喜欢 · 31'));
    expect(writes, 1);
    expect(find.text('已喜欢 · 32'), findsOneWidget);
    expect(find.textContaining('再点一次会先核对'), findsNothing);
    expect(find.text('已加入 AniList 喜欢'), findsOneWidget);
  });

  testWidgets(
    'Direct links respect restrictions even without a media overview',
    (tester) async {
      final c = _Community()..blocked = true;
      await c.open(
        tester,
        aniListLinkPage(
          c.controller,
          AniListLink.parse(
            'https://anilist.co/anime/1/Title/recommendations',
          )!,
        ),
      );
      expect(find.text('添加推荐'), findsNothing);
      expect(find.byTooltip('推荐'), findsNothing);
      expect(find.text('Comic title'), findsOneWidget);
      expect(c.writes, isEmpty);
    },
  );

  testWidgets(
    'A new recommendation needs a distinct work and explicit confirmation',
    (tester) async {
      final c = _Community();
      await c.open(
        tester,
        aniListLinkPage(
          c.controller,
          AniListLink.parse(
            'https://anilist.co/anime/1/Title/recommendations',
          )!,
        ),
      );
      await _tap(tester, find.text('添加推荐'));
      await _tap(tester, find.text('First show'));
      expect(find.text('请选择另一部作品'), findsOneWidget);
      await _tap(tester, find.text('漫画'));
      await _tap(tester, find.text('Comic title'));
      expect(c.writes, isEmpty);
      await _tap(tester, find.text('确认公开推荐'));
      expect(c.writes.single, {'id': 1, 'other': 2, 'rating': 'RATE_UP'});
      expect(find.text('Comic title'), findsOneWidget);
      expect(find.text('+91'), findsOneWidget);
    },
  );

  testWidgets(
    'Reviews keep Markdown, default to private and prompt before discarding edits',
    (tester) async {
      final c = _Community();
      await c.open(
        tester,
        aniListLinkPage(
          c.controller,
          AniListLink.parse('shiori://anilist/anime/1/reviews')!,
        ),
      );
      await _tap(tester, find.byTooltip('写长评'));
      final heading = find.byKey(const ValueKey('anilist-heading'));
      final body = find.byKey(const ValueKey('anilist-body'));
      await tester.enterText(heading, 'A private draft');
      await tester.enterText(body, '**Raw Markdown**');
      await tester.pump();
      await _back(tester);
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await _tap(tester, find.text('继续编辑'));
      expect(c.writes, isEmpty);
      await _tap(tester, find.text('保存私密长评'));
      expect(c.writes.single['private'], true);
      expect(c.writes.single.containsKey('id'), isFalse);
      expect(find.text('分享'), findsNothing);
      expect(find.text('私密长评'), findsOneWidget);
      await _tap(tester, find.text('编辑长评'));
      expect(
        tester.widget<TextField>(body).controller!.text,
        '**Raw Markdown**',
      );
      await _tap(tester, find.byType(Switch));
      await _tap(tester, find.text('公开发布长评'));
      expect(c.writes.last['private'], false);
      expect(c.writes.last['id'], 22);
      expect(find.text('分享'), findsOneWidget);
    },
  );

  testWidgets(
    'Forum composition preserves category, media and input on an error',
    (tester) async {
      final c = _Community();
      await c.open(
        tester,
        AniListThreads(
          controller: c.controller,
          initialCategory: '1',
          mediaId: 1,
        ),
        size: const Size(340, 670),
        scale: 1.45,
      );
      await _tap(tester, find.text('发起讨论'));
      await _tap(tester, find.text('公开发布讨论'));
      expect(find.text('请填写标题和正文'), findsOneWidget);
      expect(c.writes, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('anilist-heading')),
        'Test heading',
      );
      await tester.enterText(
        find.byKey(const ValueKey('anilist-body')),
        'Post text',
      );
      c.server.error = 'Try again';
      await _tap(tester, find.text('公开发布讨论'));
      expect(find.textContaining('Try again'), findsOneWidget);
      expect(find.text('Post text'), findsOneWidget);
      c.server.error = null;
      await _tap(tester, find.text('公开发布讨论'));
      expect(c.writes.last, {
        'title': 'Test heading',
        'body': 'Post text',
        'categories': [1],
        'media': [1],
      });
      expect(find.byType(AniListDiscussionScreen), findsOneWidget);
    },
  );

  for (final lostReply in [false, true]) {
    testWidgets(
      'A stale Follow tap cannot undo a ${lostReply ? 'verified' : 'successful'} follow',
      (t) async {
        final c = _Community();
        await c.open(
          t,
          AniListUserScreen(
            controller: c.controller,
            initial: const AniListRef(
              kind: AniListKind.user,
              id: 42,
              name: 'Reader',
            ),
          ),
        );
        final follow = find.byIcon(Icons.person_add_alt_rounded);
        if (lostReply) {
          // Apply the change on the server but lose the mutation result.
          final respond = c.server.respond;
          c.server.respond = (query, vars) {
            final result = respond(query, vars);
            return query.contains('ToggleFollow') ? {} : result;
          };
          await _tap(t, follow);
          c.server.respond = respond;
          expect(c.followed, isTrue);
          expect(follow, findsOneWidget);
        }

        await t.tap(follow);
        await t.idle(); // Deliver the result before the old button repaints.
        expect(c.followed, isTrue);
        await t.tap(follow);
        await t.pumpAndSettle();
        expect(c.writes, [
          {'id': 42},
        ]);
        expect(c.followed, isTrue);

        await _tap(t, find.byIcon(Icons.person_remove_outlined));
        expect(c.writes, hasLength(1));
        await _tap(t, find.text('确认取消关注'));
        expect(c.followed, isFalse);
        expect(c.writes, hasLength(2));
      },
    );
  }

  testWidgets('An old activity heart cannot toggle twice or cross viewers', (
    t,
  ) async {
    final c = _Community();
    await c.open(t, AniListDiscussionScreen(controller: c.controller, id: 30));
    final add = find.byTooltip('点赞').first;

    await t.tap(add);
    await t.idle();
    expect(c.liked, isTrue);
    await t.tap(add);
    await t.pumpAndSettle();
    expect(c.writes.single, {'id': 30, 'type': 'ACTIVITY'});
    await _tap(t, find.byTooltip('取消点赞'));
    expect(c.liked, isFalse);

    final respond = c.server.respond;
    c.server.respond = (query, vars) => query.contains('Viewer')
        ? {
            'Viewer': {..._viewer, 'id': 456},
          }
        : respond(query, vars);
    final login = c.controller.connectAniListWithToken('other');
    await t.idle();
    expect(c.controller.anilistUser?.id, 456);
    await t.tap(add);
    await t.pumpAndSettle();
    await login;
    expect(c.writes, hasLength(2));
    expect(c.liked, isFalse);
  });

  testWidgets(
    'Notifications route to posts, likes, liker profiles and replies without clearing the inbox implicitly',
    (tester) async {
      final c = _Community();
      await c.open(
        tester,
        AniListNotificationsScreen(controller: c.controller),
      );
      expect(c.server.query, contains('resetNotificationCount:false'));
      expect(c.controller.anilistUser!.unreadNotifications, 5);
      await _tap(tester, find.text('Reader · 赞了你的动态'));
      expect(find.byType(AniListDiscussionScreen), findsOneWidget);
      await _tap(tester, find.byTooltip('点赞').first);
      expect(c.writes.single, {'id': 30, 'type': 'ACTIVITY'});
      expect(find.byTooltip('取消点赞'), findsOneWidget);
      await _tap(tester, find.text('4'));
      expect(find.text('点赞用户'), findsOneWidget);
      await _tap(tester, find.text('Reader'));
      expect(find.byType(AniListUserScreen), findsOneWidget);
      await _tap(tester, find.text('关注').last);
      expect(c.followed, isTrue);
      await _back(tester);
      await _back(tester);
      await _tap(tester, find.text('订阅'));
      expect(c.subscribed, isTrue);
      await _tap(tester, find.widgetWithText(TextButton, '回复').first);
      expect(find.text('公开回复'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Saved');
      await _tap(tester, find.text('发送回复'));
      expect(c.writes.last, {'id': 30, 'text': 'Saved'});
      expect(find.textContaining('Saved', findRichText: true), findsWidgets);
      await _back(tester);
      expect(c.controller.anilistUser!.unreadNotifications, 5);
      await _tap(tester, find.byTooltip('全部标为已读'));
      expect(c.server.query, contains('resetNotificationCount:true'));
      expect(c.controller.anilistUser!.unreadNotifications, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Private messages never expose a public share button or public composer',
    (tester) async {
      final c = _Community()..privateMessage = true;
      await c.open(
        tester,
        AniListDiscussionScreen(controller: c.controller, id: 30),
      );
      expect(find.text('私密留言'), findsOneWidget);
      expect(find.byTooltip('分享'), findsNothing);
      await _tap(tester, find.widgetWithText(TextButton, '回复').first);
      expect(find.text('回复私密留言'), findsOneWidget);
      expect(find.text('公开回复'), findsNothing);
      expect(c.writes, isEmpty);
    },
  );

  testWidgets(
    'Thread links retain categories and sort, and nested replies use their parent comment ID',
    (tester) async {
      final c = _Community();
      final link = AniListLink.parse(
        'https://anilist.co/forum/new?category=1',
      )!;
      await c.open(tester, aniListLinkPage(c.controller, link));
      expect(c.server.variables['category'], 1);
      expect(c.server.variables['sort'], ['ID_DESC']);
      await tester.enterText(find.byType(TextField), 'test phrase');
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();
      expect(c.server.variables['search'], 'test phrase');
      await _tap(tester, find.text('New topic'));
      expect(find.text('讨论串'), findsOneWidget);
      await _tap(tester, find.widgetWithText(TextButton, '回复').last);
      await tester.enterText(find.byType(TextField), 'Saved');
      await _tap(tester, find.text('发送回复'));
      expect(c.writes.single, {'id': 52, 'text': 'Saved', 'parent': 71});
    },
  );

  for (final path in [
    'recommendations',
    'anime/1/Title/recommendations',
    'user/Reader/recommendations',
  ]) {
    Future<_Community> openRecommendations(WidgetTester t) async {
      final c = _Community(
        recommended: const {
          'id': 3,
          'type': 'ANIME',
          'title': {'english': 'Second show'},
        },
      );
      await c.open(
        t,
        aniListLinkPage(
          c.controller,
          AniListLink.parse('https://anilist.co/$path')!,
        ),
      );
      expect(find.text('Second show'), findsOneWidget);
      return c;
    }

    Finder vote(String label) => find.byWidgetPredicate(
      (w) => w is NouveauIconButton && w.tooltip == label,
    );

    testWidgets('A stale vote cannot toggle twice on $path', (t) async {
      final c = await openRecommendations(t);
      for (final (label, rating) in [
        ('推荐', 'RATE_UP'),
        ('取消投票', 'NO_RATING'),
        ('不推荐', 'RATE_DOWN'),
      ]) {
        final before = c.writes.length;
        final button = vote(label);
        await t.tap(button);
        await t.idle(); // Deliver the mutation while the old button is visible.
        await t.tap(button);
        await t.pumpAndSettle();
        expect(c.writes.skip(before), [
          {'id': 1, 'other': 3, 'rating': rating},
        ]);
      }
    });

    testWidgets('A stale vote cannot cross viewers on $path', (t) async {
      final c = await openRecommendations(t);
      await _tap(t, vote('推荐'));
      final respond = c.server.respond;
      c.server.respond = (query, vars) => query.contains('Viewer')
          ? {
              'Viewer': {..._viewer, 'id': 456},
            }
          : respond(query, vars);
      final login = c.controller.connectAniListWithToken('other');
      await t.idle();
      expect(c.controller.anilistUser?.id, 456);
      await t.tap(vote('取消投票'));
      await t.idle();
      // Down is unselected for both viewers. Only the account check blocks it.
      await t.tap(vote('不推荐'));
      await t.pumpAndSettle();
      await login;
      expect(c.writes, [
        {'id': 1, 'other': 3, 'rating': 'RATE_UP'},
      ]);
      await _tap(t, vote('不推荐'));
      expect(c.writes.map((v) => v['rating']), ['RATE_UP', 'RATE_DOWN']);
    });
  }

  testWidgets('Review and recommendation votes can be changed and undone', (
    tester,
  ) async {
    final c = _Community();
    await c.open(tester, AniListFeed(controller: c.controller));
    await _tap(tester, find.text('长评'));
    await _tap(tester, find.text('My impressions'));
    await _tap(tester, find.text('有用'));
    expect(c.writes.last, {'id': 22, 'rating': 'UP_VOTE'});
    await _back(tester);
    expect(find.text('4 人觉得有用'), findsOneWidget);
    await _tap(tester, find.text('推荐'));
    await _tap(tester, find.byTooltip('推荐'));
    expect(c.writes.last, {'id': 1, 'other': 2, 'rating': 'RATE_UP'});
    expect(find.text('+91'), findsOneWidget);
    await _tap(tester, find.byTooltip('取消投票'));
    expect(c.writes.last['rating'], 'NO_RATING');
  });

  testWidgets('A stale review vote cannot toggle twice before rebuild', (
    t,
  ) async {
    final c = _Community();
    await c.open(t, AniListReviewScreen(controller: c.controller, id: 22));
    for (final (label, rating) in [
      ('有用', 'UP_VOTE'),
      ('取消有用', 'NO_VOTE'),
      ('无用', 'DOWN_VOTE'),
    ]) {
      final before = c.writes.length;
      final button = find.text(label);
      await t.tap(button);
      await t.idle(); // Deliver the mutation while the old button is visible.
      await t.tap(button);
      await t.pumpAndSettle();
      expect(c.writes.skip(before), [
        {'id': 22, 'rating': rating},
      ]);
    }
  });

  testWidgets('A stale review vote cannot cross AniList viewers', (t) async {
    final c = _Community();
    await c.open(t, AniListReviewScreen(controller: c.controller, id: 22));
    await _tap(t, find.text('有用'));
    final respond = c.server.respond;
    c.server.respond = (query, vars) => query.contains('Viewer')
        ? {
            'Viewer': {..._viewer, 'id': 456},
          }
        : respond(query, vars);
    final login = c.controller.connectAniListWithToken('other');
    await t.idle();
    expect(c.controller.anilistUser?.id, 456);
    await t.tap(find.text('取消有用'));
    await t.idle();
    // Unhelpful is unselected for both viewers; only the viewer/epoch check blocks it.
    await t.tap(find.text('无用'));
    await t.pumpAndSettle();
    await login;
    expect(c.writes, [
      {'id': 22, 'rating': 'UP_VOTE'},
    ]);
    await _tap(t, find.text('无用'));
    expect(c.writes.map((v) => v['rating']), ['UP_VOTE', 'DOWN_VOTE']);
  });

  testWidgets(
    'Library search clears and +1 preserves private progress after reloading',
    (tester) async {
      final c = _Community();
      await c.open(
        tester,
        AniListLibrary(controller: c.controller, userId: 123),
      );
      await tester.enterText(find.byType(TextField), 'First');
      await tester.pumpAndSettle();
      expect(find.text('Comic title'), findsNothing);
      await _tap(tester, find.byIcon(Icons.close_rounded));
      expect(find.text('Comic title'), findsOneWidget);
      await _tap(tester, find.byTooltip('进度 +1').first);
      expect(c.writes.single['private'], true);
      expect(c.writes.single['progress'], 2);
      expect(find.textContaining('2 / 12'), findsOneWidget);
    },
  );

  for (final size in [
    const Size(280, 550),
    const Size(480, 320),
    const Size(1180, 750),
  ]) {
    testWidgets('Large type in signed-in hub and forum filters at $size', (
      tester,
    ) async {
      final c = _Community();
      await c.open(
        tester,
        AniListScreen(controller: c.controller, embedded: true),
        size: size,
        scale: size.width < 400 ? 2 : 1.5,
      );
      for (final text in ['喜欢', '动态', '讨论串', '推荐', '同步', '发现']) {
        await _tap(tester, find.text(text).first);
        expect(tester.takeException(), isNull, reason: text);
      }
      await tester.enterText(find.byType(TextField).first, 'Test');
      tester.view.viewInsets = FakeViewPadding(bottom: size.height * .5);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('Test'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
    testWidgets(
      'Stats on $size accommodate six-digit counts without truncating the value',
      (tester) async {
        final c = _Community();
        await c.open(
          tester,
          const SingleChildScrollView(
            child: AniListDistribution(
              title: '追番状态',
              values: {'看过': 415555, '想看': 15110},
            ),
          ),
          size: size,
          scale: 2,
        );
        expect(find.text('415555'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
