import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/anilist/images.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _me = {'id': 10, 'name': 'Reader'};
const _other = {'id': 11, 'name': 'Friend'};
const _image = 'https://images.example.org/private.png';
const _record = {
  'id': 20,
  'userId': 10,
  'user': _me,
  'mediaId': 30,
  'media': {
    'id': 30,
    'type': 'ANIME',
    'title': {'english': 'In October'},
  },
  'summary': 'Walks in the rain',
  'body': '<p>Remember this scene</p><img src="$_image">',
  'rawBody': 'Remember this scene\n\n![]($_image)',
  'private': true,
  'score': 87,
  'updatedAt': 1770000000,
};
const _body = ValueKey('anilist-body');

class _Flow {
  _Flow() {
    api.respond = (query, vars) {
      if (query.contains('SaveReview(')) {
        writes.add(vars);
        api.error = mutationError;
        return saving?.future ?? {'SaveReview': result};
      }
      if (query.contains('rawBody:body')) {
        reads++;
        return reading?.future ?? raw;
      }
      if (query.contains('Review(id:')) return {'Review': record};
      return {'Viewer': viewer};
    };
  }
  final api = AniListFixture();
  late final app = AppController(anilist: api.client);
  final nav = GlobalKey<NavigatorState>();
  final writes = <AniListJson>[];
  int reads = 0;
  AniListJson viewer = _me;
  AniListJson record = _record;
  AniListJson? latest = _record;
  AniListJson? result = _record;
  String? mutationError;
  Completer<AniListJson>? reading;
  Completer<AniListJson>? saving;

  AniListJson get raw => {
    'Viewer': viewer,
    'Page': {
      'reviews': [?latest],
    },
  };

  Future<AniListReview?> read() =>
      api.client.findMyReview(mediaId: 30, userId: 10, token: 'test');

  Future<AniListReview> save(AniListReview? previous, {bool active = true}) =>
      api.client.saveReview(
        token: 'test',
        viewerId: 10,
        mediaId: 30,
        summary: 'Walks in the rain',
        body: 'My private draft',
        score: 87,
        isPrivate: true,
        previous: previous,
        isCurrent: () => active,
      );

  Future<void> open(WidgetTester t, {bool signedIn = true}) async {
    SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'en'});
    t.view.physicalSize = const Size(420, 940);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(app.dispose);
    await t.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      if (signedIn) await app.connectAniListWithToken('test');
    });
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        locale: AppLanguage.en.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
        home: AniListReviewScreen(controller: app, id: 20),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> cover(WidgetTester t) async {
    unawaited(
      nav.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Cover'))),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  setUp(mockCredentials);

  test('Saving cannot reuse an in-flight read from an older editor', () async {
    final flow = _Flow();
    final original = await flow.read();
    final pending = flow.reading = Completer<AniListJson>();
    final before = flow.raw;
    final open = flow.read();
    await pumpEventQueue();
    flow.reading = null;
    flow.latest = {..._record, 'private': false};
    final saving = expectLater(flow.save(original), throwsStateError);
    await pumpEventQueue();
    pending.complete(before);
    await saving;
    expect((await open)?.isPrivate, isTrue);
    expect(flow.reads, 3);
    expect(flow.writes, isEmpty);
  });

  test(
    'Review edits and deletion share a per-title lock until acknowledgement',
    () async {
      final flow = _Flow();
      final old = (await flow.read())!;
      flow.reading = Completer();
      flow.saving = Completer();
      final saving = flow.save(old);
      await pumpEventQueue();
      expect(flow.reads, 2);
      await expectLater(flow.save(old), throwsStateError);
      expect(flow.reads, 2);
      flow.reading!.complete(flow.raw);
      await pumpEventQueue();
      expect(flow.writes, hasLength(1));
      final count = flow.api.calls.length;
      await expectLater(
        flow.api.client.deleteReview(
          token: 'test',
          viewerId: 10,
          review: old,
          isCurrent: () => true,
        ),
        throwsStateError,
      );
      expect(flow.api.calls, hasLength(count));
      flow.saving!.complete({'SaveReview': _record});
      expect((await saving).id, old.id);
    },
  );

  test(
    'A missing viewer, private flag or raw body never creates an editor',
    () async {
      final flow = _Flow()..viewer = _other;
      await expectLater(flow.read(), throwsStateError);
      flow.viewer = _me;
      for (final change in [
        {'private': null},
        {'rawBody': null},
        {'rawBody': ''},
        {'mediaId': 31},
        {'userId': 11},
        {'user': _other},
        {'score': null},
      ]) {
        flow.latest = {..._record, ...change};
        await expectLater(flow.read(), throwsStateError);
      }
      flow.record = {..._record, 'userId': 11};
      await expectLater(
        flow.api.client.fetchReview(20, token: 'test'),
        throwsStateError,
      );
      expect(flow.writes, isEmpty);
    },
  );

  test(
    'Save verifies the exact revision even for same-second edits and new reviews',
    () async {
      final flow = _Flow();
      final old = await flow.read();
      await expectLater(flow.save(null), throwsStateError);
      await expectLater(flow.save(old, active: false), throwsStateError);
      for (final change in [
        {'private': false},
        {'score': 90},
        {'rawBody': 'New version'},
        {'summary': 'An edit'},
        {'updatedAt': 1770000001},
        {'id': 21},
      ]) {
        flow.latest = {..._record, ...change};
        await expectLater(flow.save(old), throwsStateError);
      }
      flow.latest = null;
      await expectLater(flow.save(old), throwsStateError);
      expect(flow.writes, isEmpty);
      await flow.save(null);
      expect(flow.writes.single['id'], isNull);
      // Simulate a lost acknowledgement after the first creation.
      flow.latest = _record;
      await expectLater(flow.save(null), throwsStateError);
      expect(flow.writes, hasLength(1));
    },
  );

  test(
    'A mismatched write result or echoed private text is not displayed',
    () async {
      final flow = _Flow();
      final old = await flow.read();
      for (final change in [
        {'private': false},
        {'private': null},
        {'user': _other, 'userId': 11},
        {'id': 21},
        {'mediaId': 99},
        {'body': null},
      ]) {
        flow.result = {..._record, ...change};
        await expectLater(flow.save(old), throwsStateError);
      }
      flow.mutationError = 'Invalid: My private draft';
      await expectLater(
        flow.save(old),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            isNot(contains('My private draft')),
          ),
        ),
      );
    },
  );

  for (final signedIn in [true, false]) {
    testWidgets(
      'Nullable visibility remains readable without external loads (signed in: $signedIn)',
      (t) async {
        final flow = _Flow()..record = {..._record, 'private': null};
        await flow.open(t, signedIn: signedIn);
        expect(
          find.textContaining('Remember this scene', findRichText: true),
          findsOneWidget,
        );
        expect(find.text('Load external image'), findsOneWidget);
        expect(find.byType(AniListInlineImage), findsNothing);
        expect(find.text('Visibility unconfirmed'), findsOneWidget);
        for (final label in [
          'Share',
          'Edit review',
          'Delete review',
          'Helpful',
        ]) {
          expect(find.text(label), findsNothing);
        }
      },
    );
  }

  testWidgets('Private review image consent is scoped to the viewer', (
    t,
  ) async {
    final flow = _Flow();
    await flow.open(t);
    expect(find.byType(AniListInlineImage), findsNothing);
    await _tap(t, find.text('Load external image'));
    final picture = find.byType(AniListInlineImage);
    expect(t.widget<AniListInlineImage>(picture).gallery, [_image]);
    await t.tapAt(t.getTopLeft(picture) + const Offset(20, 20));
    await t.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byTooltip('Copy image link'), findsNothing);
    final logout = flow.app.disconnectAniList();
    await t.pumpAndSettle();
    await logout;
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('Account changed. Close'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Review drafts keep private keyboard and preview protections until sent',
    (t) async {
      final flow = _Flow();
      await flow.open(t);
      await _tap(t, find.text('Edit review'));
      for (final field in t.widgetList<TextField>(find.byType(TextField))) {
        expect(field.obscureText, isFalse);
        expect(field.enableIMEPersonalizedLearning, isTrue);
        expect(field.enableSuggestions, isTrue);
        expect(field.autocorrect, isFalse);
      }
      await _tap(t, find.byType(Switch));
      await _tap(t, find.byTooltip('Preview'));
      expect(find.text('Load external image'), findsOneWidget);
      expect(find.byType(AniListInlineImage), findsNothing);
      final logout = flow.app.disconnectAniList();
      await t.pumpAndSettle();
      await logout;
      expect(find.byKey(_body), findsNothing);
      expect(find.text('Load external image'), findsNothing);
      expect(
        find.textContaining('Remember this scene', findRichText: true),
        findsNothing,
      );
      expect(flow.writes, isEmpty);
    },
  );

  testWidgets('A review made private elsewhere cannot open the share sheet', (
    t,
  ) async {
    final flow = _Flow()
      ..record = {..._record, 'private': false, 'body': 'Shared once'};
    await flow.open(t);
    final pending = Completer<AniListJson>();
    final respond = flow.api.respond;
    flow.api.respond = (_, _) {
      flow.api.respond = respond;
      return pending.future;
    };
    final previous = flow.api.client.fetchReview(20, token: 'test');
    await t.pumpAndSettle();
    final public = flow.record;
    flow.record = _record;
    await _tap(t, find.text('Share'));
    pending.complete({'Review': public});
    await t.pumpAndSettle();
    expect((await previous).isPublic, isTrue);
    expect(find.textContaining('visibility changed'), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(find.text('Private review'), findsOneWidget);
    expect(find.byType(AniListInlineImage), findsNothing);
  });

  testWidgets(
    'A stale public read cannot replace a just-saved private review',
    (t) async {
      final flow = _Flow()
        ..record = {..._record, 'private': false, 'body': 'Previously public'};
      flow.latest = flow.record;
      await flow.open(t);
      expect(find.text('Share'), findsOneWidget);
      await _tap(t, find.text('Edit review'));
      await _tap(t, find.byType(Switch));
      await _tap(t, find.text('Save private review'));
      expect(flow.writes.single['private'], isTrue);
      expect(find.text('Share'), findsNothing);
      expect(find.text('Private review'), findsOneWidget);
      expect(find.text('Load external image'), findsOneWidget);
      expect(find.byType(AniListInlineImage), findsNothing);
    },
  );

  testWidgets('An old draft does not open above an incoming link', (t) async {
    final flow = _Flow()..reading = Completer();
    await flow.open(t);
    await t.tap(find.text('Edit review'));
    await t.pump(const Duration(milliseconds: 100));
    expect(flow.reads, 1);
    await flow.cover(t);
    flow.reading!.complete(flow.raw);
    await t.pumpAndSettle();
    expect(find.text('Cover'), findsOneWidget);
    flow.nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.byKey(_body), findsNothing);
    expect(flow.writes, isEmpty);
  });

  for (final stage in ['logout', 'cover', 'saved']) {
    testWidgets('Single review write with a late response at $stage', (
      t,
    ) async {
      final flow = _Flow();
      await flow.open(t);
      await _tap(t, find.text('Edit review'));
      await t.enterText(find.byKey(_body), 'My revised draft');
      await t.pumpAndSettle();
      final pending = Completer<AniListJson>();
      if (stage == 'saved') {
        flow.saving = pending;
      } else {
        flow.reading = pending;
      }
      final save = t
          .widget<NouveauVineButton>(
            find.widgetWithText(NouveauVineButton, 'Save private review'),
          )
          .onPressed!;
      save();
      save();
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(flow.reads, 2);
      expect(flow.writes.length, stage == 'saved' ? 1 : 0);
      if (stage == 'logout') {
        final logout = flow.app.disconnectAniList();
        await t.pumpAndSettle();
        await logout;
      } else {
        await flow.cover(t);
      }
      pending.complete(stage == 'saved' ? {'SaveReview': _record} : flow.raw);
      await t.pumpAndSettle();
      expect(flow.writes.length, stage == 'saved' ? 1 : 0);
      if (stage != 'logout') {
        expect(find.text('Cover'), findsOneWidget);
        flow.nav.currentState!.pop();
        await t.pumpAndSettle();
      }
      expect(
        find.text('My revised draft'),
        stage == 'cover' ? findsOneWidget : findsNothing,
      );
      expect(t.takeException(), isNull);
    });
  }
}
