import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _me = {'id': 42, 'name': 'Aoi'};
const _other = {'id': 53, 'name': 'Reader'};
const _work = {
  'id': 123,
  'type': 'ANIME',
  'title': {'english': 'Weekend in Spring'},
};
const _review = {
  'id': 24,
  'userId': 42,
  'user': _me,
  'mediaId': 123,
  'media': _work,
  'summary': 'The art of slowing down',
  'body': '<p>Looking back on the season.</p>',
  'private': true,
  'score': 84,
  'rating': 2,
  'ratingAmount': 3,
  'createdAt': 1700000000,
  'updatedAt': 1700000001,
};

class _Reviews {
  _Reviews() {
    api.respond = (query, variables) {
      if (query.trimLeft().startsWith('mutation')) {
        writes.add(variables);
        return deleting?.future ?? {'DeleteReview': result};
      }
      if (query.contains('Review(id:')) {
        if (query.contains('Viewer')) {
          return checking?.future ?? {'Viewer': viewer, 'Review': latest};
        }
        return {'Review': record};
      }
      if (query.contains('reviews(')) {
        pageReads++;
        // Deliberately stale after deletion, as can happen in ranked lists.
        return {
          'Page': {
            'reviews': [record],
          },
        };
      }
      return {'Viewer': viewer};
    };
  }

  final api = AniListFixture();
  late final app = AppController(anilist: api.client);
  final writes = <AniListJson>[];
  AniListJson viewer = _me;
  AniListJson record = _review;
  AniListJson latest = _review;
  Object? result = {'deleted': true};
  int pageReads = 0;
  Completer<AniListJson>? checking;
  Completer<AniListJson>? deleting;

  Future<void> delete({
    AniListJson source = _review,
    String token = 'fixture',
    bool Function()? current,
  }) => api.client.deleteReview(
    token: token,
    viewerId: 42,
    review: AniListReview.fromGraphQl(source),
    isCurrent: current ?? () => true,
  );

  Future<void> open(
    WidgetTester t, {
    bool list = false,
    bool signIn = true,
    bool compact = false,
  }) async {
    final lang = compact ? AppLanguage.en : AppLanguage.zh;
    SharedPreferences.setMockInitialValues({
      'shiori_app_language_v1': lang.name,
    });
    t.view.physicalSize = compact ? const Size(300, 620) : const Size(390, 820);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      if (signIn) await app.connectAniListWithToken('fixture');
    });
    await t.pumpWidget(
      MaterialApp(
        locale: lang.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.defaultPalette,
          Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(compact ? 1.65 : 1)),
          child: child!,
        ),
        home: list
            ? Scaffold(body: AniListReviews(controller: app, userId: 42))
            : AniListReviewScreen(controller: app, id: 24),
      ),
    );
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, String label) async {
  final target = find.text(label);
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  setUp(mockCredentials);
  test(
    'Deletion requires an authenticated owner and a complete detail',
    () async {
      final s = _Reviews();
      await expectLater(s.delete(token: ''), throwsStateError);
      for (final changes in [
        {'id': 0},
        {'user': _other},
        {'media': null},
        {
          'media': {..._work, 'isAdult': true},
        },
        {'body': null},
        {'updatedAt': null},
      ]) {
        await expectLater(
          s.delete(source: {..._review, ...changes}),
          throwsStateError,
        );
      }
      expect(s.api.calls, isEmpty);
      s.record = {..._review, 'id': 25};
      await expectLater(
        s.api.client.fetchReview(24, token: 'fixture'),
        throwsStateError,
      );
    },
  );

  test('A changed viewer, title, author or revision stops deletion', () async {
    final s = _Reviews()..viewer = _other;
    await expectLater(s.delete(), throwsStateError);
    s.viewer = _me;
    for (final changes in [
      {'id': 25},
      {'userId': 53},
      {'mediaId': 7},
      {'updatedAt': 1700000002},
      {'private': false},
      {'score': 80},
      {'summary': 'Edited elsewhere'},
      {'body': 'A different revision in the same second'},
    ]) {
      s.latest = {..._review, ...changes};
      await expectLater(s.delete(), throwsStateError);
    }
    expect(s.writes, isEmpty);
    expect(s.api.query, contains('Viewer { id }'));
    expect(s.api.variables, {'id': 24});
  });

  test(
    'Only an explicit successful deletion is accepted and no mutation retries',
    () async {
      final s = _Reviews();
      for (final response in [
        null,
        {},
        {'deleted': false},
        {'deleted': 'true'},
      ]) {
        s.result = response;
        await expectLater(s.delete(), throwsStateError);
      }
      expect(s.writes, hasLength(4));
      for (final write in s.writes) {
        expect(write, {'id': 24});
      }
      expect(s.api.query, contains(r'DeleteReview(id:$id) { deleted }'));
    },
  );

  test('Two detail pages cannot delete the same review twice', () async {
    final s = _Reviews()..checking = Completer<AniListJson>();
    final session = s.app.aniListSession;
    Future<void> remove() => session.deleteReview(
      token: 'fixture',
      viewerId: 42,
      review: AniListReview.fromGraphQl(_review),
      isCurrent: () => true,
    );
    final first = remove();
    expect(session.isDeletingReview(24), isTrue);
    await remove();
    s.checking!.complete({'Viewer': _me, 'Review': _review});
    await first;
    await remove();
    expect(s.writes, hasLength(1));
    expect(session.reviewRevision, 1);
    expect(session.isDeletingReview(24), isFalse);
  });

  testWidgets('Confirm the exact review once and clear stale profile rows', (
    t,
  ) async {
    final s = _Reviews();
    await s.open(t, list: true);
    final session = s.app.aniListSession;
    final previous = AniListReview.fromGraphQl({..._review, 'rating': 5});
    session.recordReview(previous, session.epoch);
    await _tap(t, 'The art of slowing down');
    expect(find.text('分享'), findsNothing);
    await _tap(t, '删除长评');
    expect(find.text('删除私密长评？'), findsOneWidget);
    expect(find.textContaining('@Aoi 为《Weekend in Spring》'), findsOneWidget);
    expect(find.textContaining('无法恢复'), findsOneWidget);
    await _tap(t, '取消');
    expect(s.writes, isEmpty);
    await _tap(t, '删除长评');
    final confirm = t
        .widget<NouveauVineButton>(
          find.widgetWithText(NouveauVineButton, '确认删除'),
        )
        .onPressed!;
    confirm();
    confirm();
    await t.pumpAndSettle();
    expect(s.writes, [
      {'id': 24},
    ]);
    expect(session.reviewRevision, 1);
    expect(session.isReviewDeleted(24), isTrue);
    expect(s.pageReads, 2);
    expect(find.byType(AniListReviewScreen), findsNothing);
    expect(find.text('暂无长评'), findsOneWidget);
    session.recordReview(previous, session.epoch, edited: true);
    expect(session.reviewRevision, 1);
    expect(session.review(AniListReview.fromGraphQl(_review)).rating, 2);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Failure on a small screen keeps the public review and controls',
    (t) async {
      final s = _Reviews()
        ..record = {..._review, 'private': false}
        ..result = {'deleted': false};
      s.latest = s.record;
      await s.open(t, compact: true);
      await t.scrollUntilVisible(
        find.text('Delete review'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(t, 'Delete review');
      expect(find.text('Delete public review?'), findsOneWidget);
      expect(find.textContaining('Weekend in Spring'), findsWidgets);
      await _tap(t, 'Delete permanently');
      expect(
        find.textContaining('Deletion could not be confirmed'),
        findsOneWidget,
      );
      expect(find.text('Delete review'), findsOneWidget);
      expect(find.text('Edit review'), findsOneWidget);
      expect(s.app.aniListSession.reviewRevision, 0);
      expect(s.app.aniListSession.isReviewDeleted(24), isFalse);
      expect(s.writes, hasLength(1));
      expect(t.takeException(), isNull);
    },
  );

  for (final signIn in [true, false]) {
    testWidgets('Non-owners have no delete action (signed in: $signIn)', (
      t,
    ) async {
      final s = _Reviews()
        ..record = {..._review, 'user': _other, 'userId': 53, 'private': false};
      await s.open(t, signIn: signIn);
      expect(find.text('分享'), findsOneWidget);
      expect(find.text('删除长评'), findsNothing);
      expect(s.writes, isEmpty);
    });
  }

  testWidgets('A top-level review route drops its body on deletion', (t) async {
    final s = _Reviews();
    await s.open(t);
    await _tap(t, '删除长评');
    await _tap(t, '确认删除');
    expect(find.text('这篇长评已删除'), findsOneWidget);
    expect(find.text('The art of slowing down'), findsNothing);
    expect(find.text('删除长评'), findsNothing);
    expect(s.writes, hasLength(1));
  });

  for (final stage in ['confirmation', 'check', 'mutation']) {
    testWidgets('Account switch during $stage cannot affect the new viewer', (
      t,
    ) async {
      final s = _Reviews();
      await s.open(t);
      await _tap(t, '删除长评');
      if (stage == 'check') s.checking = Completer<AniListJson>();
      if (stage == 'mutation') s.deleting = Completer<AniListJson>();
      if (stage != 'confirmation') await _tap(t, '确认删除');
      final disconnect = s.app.disconnectAniList();
      await t.pumpAndSettle();
      await disconnect;
      s.checking?.complete({'Viewer': _me, 'Review': _review});
      s.deleting?.complete({
        'DeleteReview': {'deleted': true},
      });
      await t.pumpAndSettle();
      expect(s.writes, hasLength(stage == 'mutation' ? 1 : 0));
      expect(s.app.aniListSession.reviewRevision, 0);
      expect(s.app.aniListSession.isReviewDeleted(24), isFalse);
      expect(find.text('确认删除'), findsNothing);
      expect(find.textContaining('Weekend in Spring'), findsNothing);
      expect(find.text('The art of slowing down'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
