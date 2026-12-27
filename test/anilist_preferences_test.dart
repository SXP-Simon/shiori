import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/notification_types.dart';
import 'package:shiori/ui/anilist/notifications.dart';
import 'package:shiori/ui/anilist/profile_editor.dart';
import 'package:shiori/ui/anilist/user.dart';
import 'package:shiori/ui/screens/anilist_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

typedef _Key = AniListPreference;
const _bio = '    A book  \n**Current**';
const _reader = AniListRef(kind: AniListKind.user, id: 18, name: 'Hana');
const _other = AniListRef(kind: AniListKind.user, id: 23, name: 'Akira');

class _Account {
  final api = AniListFixture();
  late final controller = AppController(anilist: api.client);
  String bio = _bio;
  String profileColor = 'green';
  bool failWrite = false;
  bool ignoreWrite = false;
  bool removed = false;
  Completer<AniListJson>? delay;
  final mutations = <AniListJson>[];
  final options = <String, dynamic>{
    'titleLanguage': 'ENGLISH',
    'staffNameLanguage': 'ROMAJI',
    'activityMergeTime': 60,
    'restrictMessagesToFollowing': true,
    'airingNotifications': true,
    'notificationOptions': [
      for (final type in aniListNotificationGroups.values.expand((e) => e))
        {'type': type, 'enabled': !type.contains('LIKE')},
    ],
    'disabledListActivity': [
      for (final status in AniListMediaStatus.values)
        {
          'type': status.apiValue,
          'disabled': status == AniListMediaStatus.dropped,
        },
    ],
  };
  AniListJson get viewer => {
    'id': 18,
    'name': 'Hana',
    'about': bio,
    'donatorBadge': 'Reader',
    'donatorTier': 1,
    'privacy': 'PUBLIC',
    'mediaListOptions': {'scoreFormat': 'POINT_5'},
    'options': {
      ...options,
      'profileColor': profileColor,
      'timezoneName': 'Asia/Tokyo',
    },
  };

  FutureOr<AniListJson> respond(String query, AniListJson vars) {
    if (query.contains('UpdateUser(')) {
      mutations.add(vars);
      if (failWrite) return {'UpdateUser': null};
      if (!ignoreWrite) {
        bio = vars['about'] as String? ?? bio;
        profileColor = vars['profileColor'] as String? ?? profileColor;
        for (final e in vars.entries) {
          if (options.containsKey(e.key)) options[e.key] = e.value;
        }
      }
      return {'UpdateUser': viewer};
    }
    if (query.contains('DeleteFollower(')) {
      removed = true;
      return {
        'DeleteFollower': {'id': 23, 'isFollower': false},
      };
    }
    if (query.contains('ViewerPreferences') && delay != null) {
      return delay!.future;
    }
    if (query.contains('Viewer')) return {'Viewer': viewer};
    if (query.contains('User(')) {
      if (vars['id'] == _other.id) {
        return {
          'User': {'id': 23, 'name': 'Akira'},
        };
      }
      return {
        'User': {...viewer, 'about': '<p>$bio</p>', 'createdAt': 1530100000},
      };
    }
    return {
      'Page': {
        'users': [
          if (!removed) {'id': 23, 'name': 'Akira'},
        ],
        'notifications': [],
      },
    };
  }

  Future<void> start(
    WidgetTester t, {
    bool auth = true,
    bool other = false,
    bool sync = false,
    bool alerts = false,
    Size size = const Size(390, 844),
    double scale = 1,
    bool english = false,
    bool dark = false,
  }) async {
    final lang = english ? AppLanguage.en : AppLanguage.zh;
    SharedPreferences.setMockInitialValues({
      'shiori_app_language_v1': lang.name,
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    addTearDown(controller.dispose);
    api.respond = respond;
    await t.runAsync(() async {
      await controller.bootstrap(fetchRemote: false);
      if (auth) {
        await controller.connectAniListWithToken('example');
      } else {
        await controller.bindPublicAniListUser('Hana');
      }
    });
    await t.pumpWidget(
      MaterialApp(
        locale: lang.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.defaultPalette,
          dark ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: sync
            ? AniListScreen(controller: controller)
            : alerts
            ? AniListNotificationsScreen(controller: controller)
            : AniListUserScreen(
                controller: controller,
                initial: other ? _other : _reader,
              ),
      ),
    );
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

final _about = find.byKey(const ValueKey('anilist-about'));

void main() {
  setUp(mockCredentials);

  test(
    'Sparse changes retain Markdown and unknown alert flags. Clears are explicit.',
    () async {
      final a = _Account();
      final api = a.api;
      api.respond = a.respond;
      final settings = await api.client.fetchPreferences(
        token: 'test',
        viewerId: 18,
      );
      expect(api.query, contains('about(asHtml:false)'));
      expect(settings.viewer.scoreFormat, 'POINT_5');
      expect(settings.viewer.toJson(), isNot(contains('about')));
      final draft = AniListPreferenceDraft(settings);
      expect(draft[_Key.about], _bio);
      draft.set(_Key.about, '');
      draft.set(_Key.restrictMessagesToFollowing, false);
      draft.set(_Key.activityMergeTime, 0);
      draft.setFlag(_Key.notificationOptions, 'ACTIVITY_LIKE', true);
      draft.setFlag(_Key.disabledListActivity, 'DROPPED', false);
      a.options['notificationOptions'] = [
        for (final row in a.options['notificationOptions'] as List)
          if (row['type'] != 'ACTIVITY_REPLY')
            row
          else
            {'type': 'ACTIVITY_REPLY', 'enabled': false},
        {'type': 'FUTURE_SERVER_TYPE', 'enabled': false},
      ];
      // Validate merge logic for a future enum locally, not against today's schema.
      final mixed = draft.variablesFor(
        AniListPreferences.fromGraphQl(a.viewer),
      );
      expect((mixed['notificationOptions'] as List).last, {
        'type': 'FUTURE_SERVER_TYPE',
        'enabled': false,
      });
      (a.options['notificationOptions'] as List).removeLast();
      final saved = await api.client.savePreferences(
        token: 'test',
        draft: draft,
        isActive: () => true,
      );
      expect(api.query, contains('mutation EditViewer'));
      expect(api.query, isNot(contains('profileColor:')));
      expect(
        api.variables.keys,
        unorderedEquals([
          'about',
          'restrictMessagesToFollowing',
          'activityMergeTime',
          'notificationOptions',
          'disabledListActivity',
        ]),
      );
      expect(api.variables['about'], '');
      expect(api.variables['activityMergeTime'], 0);
      expect(api.variables['restrictMessagesToFollowing'], false);
      expect(
        api.variables['notificationOptions'],
        contains(equals({'type': 'ACTIVITY_REPLY', 'enabled': false})),
      );
      expect(
        api.variables['notificationOptions'],
        contains(equals({'type': 'ACTIVITY_LIKE', 'enabled': true})),
      );
      expect(draft.rebase(saved).changed, isFalse);
      expect(a.mutations, hasLength(1));
      await api.client.savePreferences(
        token: 'test',
        draft: draft,
        isActive: () => true,
      );
      expect(a.mutations, hasLength(1));
    },
  );

  test(
    'A save cannot reuse an older editor read after a website edit',
    () async {
      final a = _Account();
      final api = a.api;
      final started = Completer<void>();
      final stale = Completer<AniListJson>();
      final old = a.viewer;
      final draft = AniListPreferenceDraft(AniListPreferences.fromGraphQl(old))
        ..set(_Key.about, 'My draft')
        ..setFlag(_Key.notificationOptions, 'ACTIVITY_LIKE', true);
      api.respond = (query, variables) {
        if (query.contains('ViewerPreferences') && !started.isCompleted) {
          started.complete();
          return stale.future;
        }
        return a.respond(query, variables);
      };
      final opening = api.client.fetchPreferences(token: 'test', viewerId: 18);
      await started.future;
      a.bio = 'Edited on the website';
      final saving = api.client.savePreferences(
        token: 'test',
        draft: draft,
        isActive: () => true,
      );
      stale.complete({'Viewer': old});
      await expectLater(saving, throwsA(isA<AniListPreferenceConflict>()));
      expect((await opening).values[_Key.about], _bio);
      expect(api.calls, hasLength(2));
      expect(a.bio, 'Edited on the website');
      expect(a.mutations, isEmpty);
    },
  );

  test(
    'Two editors cannot replace each other’s notification or activity arrays',
    () async {
      final a = _Account();
      final api = a.api;
      final base = AniListPreferences.fromGraphQl(a.viewer);
      final first = AniListPreferenceDraft(base)
        ..setFlag(_Key.notificationOptions, 'ACTIVITY_REPLY', false)
        ..setFlag(_Key.disabledListActivity, 'PLANNING', true);
      final second = AniListPreferenceDraft(base)
        ..setFlag(_Key.notificationOptions, 'ACTIVITY_LIKE', true)
        ..setFlag(_Key.disabledListActivity, 'DROPPED', false);
      final started = Completer<void>();
      final release = Completer<void>();
      api.respond = (query, variables) async {
        if (query.contains('mutation EditViewer') && !started.isCompleted) {
          started.complete();
          await release.future;
        }
        return a.respond(query, variables);
      };
      Future<AniListPreferences> save(AniListPreferenceDraft draft) => api
          .client
          .savePreferences(token: 'test', draft: draft, isActive: () => true);
      final saving = save(first);
      await started.future;
      await expectLater(save(second), throwsStateError);
      expect(api.calls, hasLength(2));
      release.complete();
      expect(first.appliedTo(await saving), isTrue);
      expect(a.mutations, hasLength(1));
      final confirmed = await save(second);
      expect(first.appliedTo(confirmed), isTrue);
      expect(second.appliedTo(confirmed), isTrue);
      expect(a.mutations, hasLength(2));
    },
  );

  test(
    'A custom list preflight also protects other UpdateUser operations',
    () async {
      final a = _Account();
      final api = a.api;
      final started = Completer<void>();
      final release = Completer<void>();
      final names = ['Autumn'];
      api.respond = (query, variables) async {
        final create = query.contains('mutation AddCustomList');
        if (!create && !query.contains('query ListSettings')) {
          return a.respond(query, variables);
        }
        if (!started.isCompleted) {
          started.complete();
          await release.future;
        }
        if (create) {
          names.add(
            (variables['options']['customLists'] as List).last as String,
          );
        }
        return {
          create ? 'UpdateUser' : 'Viewer': {
            'id': 18,
            'mediaListOptions': {
              'animeList': {'customLists': names.toList()},
            },
          },
        };
      };
      var submissions = 0;
      Future<String> create(String name) => api.client.createCustomList(
        token: 'test',
        viewerId: 18,
        kind: AniListKind.anime,
        name: name,
        isActive: () => true,
        onSubmit: () => submissions++,
      );
      final pending = create('Friday');
      await started.future;
      final blocked = expectLater(create('Saturday'), throwsStateError);
      final edit = api.client.savePreferences(
        token: 'new token for the same account',
        draft: AniListPreferenceDraft(AniListPreferences.fromGraphQl(a.viewer))
          ..set(_Key.about, 'Draft'),
        isActive: () => true,
      );
      final blockedEdit = expectLater(edit, throwsStateError);
      release.complete();
      await Future.wait([blocked, blockedEdit]);
      expect(await pending, 'Friday');
      expect(a.mutations, isEmpty);
      expect(api.calls, hasLength(2));
      expect(submissions, 1);
      expect(await create('Saturday'), 'Saturday');
      expect(api.variables['options']['customLists'], [
        'Autumn',
        'Friday',
        'Saturday',
      ]);
      expect(submissions, 2);
    },
  );

  test(
    'No authenticated write can follow an account switch, mismatch or ambiguous response',
    () async {
      final a = _Account();
      final api = a.api;
      api.respond = a.respond;
      expect(
        api.client.fetchPreferences(token: '', viewerId: 18),
        throwsA(isA<AniListAuthorizationError>()),
      );
      expect(api.calls, isEmpty);
      final base = AniListPreferences.fromGraphQl(a.viewer);
      final draft = AniListPreferenceDraft(base)
        ..set(_Key.profileColor, 'pink');
      var checks = 0;
      await expectLater(
        api.client.savePreferences(
          token: 'test',
          draft: draft,
          isActive: () => ++checks == 1,
        ),
        throwsA(isA<AniListAuthorizationError>()),
      );
      for (final user in [
        {...a.viewer, 'id': 23},
        {...a.viewer}..remove('options'),
        {...a.viewer}..remove('about'),
      ]) {
        api.respond = (_, _) => {'Viewer': user};
        await expectLater(
          api.client.savePreferences(
            token: 'test',
            draft: draft,
            isActive: () => true,
          ),
          throwsStateError,
        );
        expect(api.query, startsWith('query'));
      }
      expect(
        api.calls.where(
          (e) => (e.data['query'] as String).contains('UpdateUser('),
        ),
        isEmpty,
      );
    },
  );

  test(
    'Save only fields supported for this profile and protect partial option arrays',
    () {
      final a = _Account();
      a.options['notificationOptions'] = [
        {'type': 'AIRING', 'enabled': true},
        {'type': 'ACTIVITY_LIKE'},
      ];
      final base = AniListPreferences.fromGraphQl({
        ...a.viewer,
        'donatorTier': 0,
      });
      final draft = AniListPreferenceDraft(base);
      expect(draft[_Key.donatorBadge], isNull);
      expect(draft.flags(_Key.notificationOptions), isEmpty);
      expect(() => draft.set(_Key.donatorBadge, 'Writer'), throwsArgumentError);
      expect(
        () => draft.setFlag(_Key.notificationOptions, 'AIRING', false),
        throwsArgumentError,
      );
      draft.set(_Key.about, 'edit');
      draft.set(_Key.about, _bio);
      expect(draft.changed, isFalse);
    },
  );

  test(
    'Signed-in requests prefer AniList title and name without changing anonymous fallbacks',
    () async {
      final api = AniListFixture();
      api.respond = (q, _) => {
        'Media': {
          'id': 42,
          'type': 'ANIME',
          'title': {
            'english': 'Wind',
            'romaji': 'Kaze',
            if (q.contains('userPreferred')) 'userPreferred': '風',
          },
        },
      };
      final viewer = await api.client.fetchMedia(id: 42, token: 'test');
      expect(viewer!.bestTitle, '風');
      expect(viewer.copyWith(isFavourite: true).bestTitle, '風');
      final guest = await api.client.fetchMedia(id: 42);
      expect(guest!.bestTitle, 'Wind');
      expect(api.query, isNot(contains('userPreferred')));
      final name = AniListRef.fromGraphQl(AniListKind.staff, {
        'id': 1,
        'name': {'userPreferred': '花', 'full': 'Hana'},
      });
      expect(name.name, '花');
    },
  );

  test(
    'New custom lists preserve existing order and scoring. Duplicates and lost replies are safe.',
    () async {
      final api = AniListFixture();
      final names = ['Autumn', 'Slow evenings'];
      const extras = {
        'advancedScoringEnabled': true,
        'advancedScoring': ['Art', 'Story'],
        'sectionOrder': ['Watching', 'Autumn'],
        'splitCompletedSectionByFormat': true,
      };
      var writes = 0;
      api.respond = (q, v) {
        final write = q.contains('UpdateUser(');
        final key = q.contains('animeList') ? 'animeList' : 'mangaList';
        if (write) {
          writes++;
          final options = v['options'] as Map;
          names.add((options['customLists'] as List).last as String);
        }
        return {
          (write ? 'UpdateUser' : 'Viewer'): {
            'id': 18,
            'mediaListOptions': {
              key: {...extras, 'customLists': names.toList()},
            },
          },
        };
      };
      Future<String> create(
        String name, {
        bool retry = false,
        AniListKind kind = AniListKind.anime,
      }) => api.client.createCustomList(
        token: 'test',
        viewerId: 18,
        kind: kind,
        name: name,
        alreadySubmitted: retry,
        isActive: () => true,
      );
      expect(await create('  Friday  '), 'Friday');
      expect(api.variables['options'], {
        ...extras,
        'customLists': ['Autumn', 'Slow evenings', 'Friday'],
      });
      expect(api.query, contains('animeListOptions'));
      await expectLater(create('FRIDAY'), throwsArgumentError);
      expect(await create('Friday', retry: true), 'Friday');
      expect(writes, 1);
      expect(await create('阅读会', kind: AniListKind.manga), '阅读会');
      expect(api.query, contains('mangaListOptions'));
      await expectLater(create(' '), throwsArgumentError);
      expect(writes, 2);
    },
  );

  test(
    'A missing switch or a revoked badge never counts as a successful edit',
    () {
      final a = _Account();
      final base = AniListPreferences.fromGraphQl(a.viewer);
      final draft = AniListPreferenceDraft(base);
      draft.setFlag(_Key.notificationOptions, 'ACTIVITY_LIKE', true);
      a.options['notificationOptions'] = [
        {'type': 'ACTIVITY_MENTION', 'enabled': true},
      ];
      final missing = AniListPreferences.fromGraphQl(a.viewer);
      expect(draft.appliedTo(missing), isFalse);
      expect(draft.canRebaseOn(missing), isFalse);
      expect(() => draft.rebase(missing), throwsStateError);
      final badge = AniListPreferenceDraft(base)
        ..set(_Key.donatorBadge, 'Club');
      final guest = AniListPreferences.fromGraphQl({
        ...a.viewer,
        'donatorTier': 0,
      });
      expect(badge.appliedTo(guest), isFalse);
      expect(badge.canRebaseOn(guest), isFalse);
    },
  );

  for (final tab in AniListEditTab.values) {
    testWidgets(
      'The ${tab.name} skeleton keeps its header and replaces loading semantics',
      (t) async {
        final a = _Account();
        final small = tab != AniListEditTab.profile;
        await a.start(
          t,
          size: small ? const Size(290, 570) : const Size(390, 844),
          scale: small ? 1.75 : 1.0,
        );
        final wait = a.delay = Completer<AniListJson>();
        final ctx = t.element(find.byType(AniListUserScreen));
        unawaited(openAniListEditor(ctx, a.controller, initial: tab));
        await t.pump();
        await t.pump(const Duration(milliseconds: 450));
        await t.pump(const Duration(milliseconds: 100));
        final selected = find.text(switch (tab) {
          AniListEditTab.profile => '主页',
          AniListEditTab.preferences => '偏好',
          AniListEditTab.notifications => '通知',
        });
        final header = t.getRect(selected);
        final about = small ? null : t.getTopLeft(find.text('个人简介'));
        expect(find.bySemanticsLabel('正在加载资料'), findsOneWidget);
        expect(find.byType(NouveauStreamingShimmer), findsWidgets);
        expect(find.byType(TextField), findsNothing);
        expect(
          t.widget<TextButton>(find.widgetWithText(TextButton, '保存')).enabled,
          isFalse,
        );
        wait.complete({'Viewer': a.viewer});
        await t.pumpAndSettle();
        expect(find.bySemanticsLabel('正在加载资料'), findsNothing);
        expect(t.getRect(selected), header);
        if (about != null) {
          expect(t.getTopLeft(find.text('个人简介')).dy, closeTo(about.dy, 8));
        }
        expect(a.mutations, isEmpty);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'The banner and share sheet use the loaded username for a renamed account',
    (t) async {
      final a = _Account();
      await a.start(t);
      a.api.respond = (q, v) {
        if (q.contains('User(') && !q.contains('UpdateUser(')) {
          return {
            'User': {
              ...a.viewer,
              'name': 'HanaNew',
              'statistics': {
                'manga': {'volumesRead': 8},
              },
            },
          };
        }
        return a.respond(q, v);
      };
      await _tap(t, find.text('编辑资料'));
      await t.enterText(_about, 'new');
      await _tap(t, find.text('保存'));
      expect(find.text('HanaNew'), findsNWidgets(2));
      expect(find.text('8 卷'), findsOneWidget);
      await _tap(t, find.byTooltip('分享主页'));
      expect(
        find.textContaining('https://anilist.co/user/HanaNew'),
        findsWidgets,
      );
    },
  );

  testWidgets('Taking the server version preserves unrelated local changes', (
    t,
  ) async {
    final a = _Account();
    await a.start(t);
    await _tap(t, find.text('编辑资料'));
    await t.enterText(_about, 'Unpublished text');
    await _tap(t, find.byTooltip('粉色'));
    a.bio = 'Remote bio';
    await _tap(t, find.text('保存'));
    await _tap(t, find.text('采用线上值'));
    expect(t.widget<TextField>(_about).controller!.text, a.bio);
    expect(a.mutations, isEmpty);
    await _tap(t, find.text('保存'));
    expect(a.mutations, [
      {'profileColor': 'pink'},
    ]);
  });

  testWidgets('A partial response becomes the baseline when undoing a field', (
    t,
  ) async {
    final a = _Account();
    await a.start(t);
    await _tap(t, find.text('编辑资料'));
    await t.enterText(_about, 'Saved elsewhere');
    await _tap(t, find.byTooltip('粉色'));
    a.api.respond = (q, v) {
      if (q.contains('UpdateUser(')) {
        a.bio = v['about'] as String;
        return {'UpdateUser': a.viewer};
      }
      return a.respond(q, v);
    };
    await _tap(t, find.text('保存'));
    expect(find.textContaining('部分修改'), findsOneWidget);
    expect(a.bio, 'Saved elsewhere');
    a.api.respond = a.respond;
    await t.enterText(_about, _bio);
    await _tap(t, find.byTooltip('红色'));
    await _tap(t, find.text('保存'));
    expect(a.mutations.single, {'profileColor': 'red', 'about': _bio});
    expect(a.bio, _bio);
  });

  testWidgets('Changing accounts while the discard sheet is up stays safe', (
    t,
  ) async {
    final a = _Account();
    await a.start(t);
    await _tap(t, find.text('编辑资料'));
    await t.enterText(_about, 'local bio');
    await t.pump();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('继续编辑'), findsOneWidget);
    final logout = a.controller.disconnectAniList();
    await t.pumpAndSettle();
    await logout;
    expect(find.text('local bio'), findsNothing);
    await _tap(t, find.text('继续编辑'));
    expect(find.text('账号已变更'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Saving closes the editor under a link and keeps the new page on top',
    (t) async {
      final a = _Account();
      await a.start(t);
      await _tap(t, find.text('编辑资料'));
      await t.enterText(_about, 'Sent once');
      await t.pump();
      final wait = a.delay = Completer<AniListJson>();
      await t.tap(find.text('保存'));
      // Dio schedules its interceptor on the event queue after the tap.
      await t.pump();
      await t.pump(const Duration(milliseconds: 20));
      expect(
        a.api.calls.where(
          (e) => e.data['query'].toString().contains('ViewerPreferences'),
        ),
        hasLength(2),
      );
      final navigator = Navigator.of(t.element(_about));
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Incoming link')),
        ),
      );
      await t.pump(const Duration(milliseconds: 500));
      wait.complete({'Viewer': a.viewer});
      await t.pumpAndSettle();
      expect(find.text('Incoming link'), findsOneWidget);
      expect(find.text('已保存到 AniList'), findsNothing);
      expect(a.mutations.single, {'about': 'Sent once'});
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(_about, findsNothing);
      expect(find.text('编辑资料'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  test(
    'An incomplete switch list must not implicitly unmute another category',
    () {
      final a = _Account();
      final draft = AniListPreferenceDraft(
        AniListPreferences.fromGraphQl(a.viewer),
      );
      draft.setFlag(_Key.notificationOptions, 'ACTIVITY_MESSAGE', false);
      (a.options['notificationOptions'] as List).removeWhere(
        (e) => e['type'] == 'ACTIVITY_LIKE',
      );
      final partial = AniListPreferences.fromGraphQl(a.viewer);
      expect(
        () => draft.variablesFor(partial),
        throwsA(isA<AniListPreferenceConflict>()),
      );
      expect(draft.canRebaseOn(partial), isFalse);
    },
  );

  testWidgets(
    'Local preview does not contact image hosts embedded in unpublished Markdown',
    (t) async {
      final a = _Account();
      await a.start(t);
      await _tap(t, find.text('编辑资料'));
      expect(
        t.widget<TextField>(_about).enableIMEPersonalizedLearning,
        isFalse,
      );
      await t.enterText(_about, 'img(https://example.org/image.png)');
      await _tap(t, find.byTooltip('预览'));
      expect(find.text('加载外部图片'), findsOneWidget);
      expect(a.mutations, isEmpty);
    },
  );

  testWidgets('Only an authenticated owner can open the editor', (t) async {
    final a = _Account();
    await a.start(t, auth: false);
    expect(find.text('编辑资料'), findsNothing);
    expect(a.api.query, isNot(contains('about(asHtml:false)')));
    await t.pumpWidget(const SizedBox());
    final b = _Account();
    await b.start(t, other: true);
    expect(find.text('编辑资料'), findsNothing);
    expect(find.text('留言'), findsOneWidget);
  });

  testWidgets(
    'Edit, preview and publish the raw bio and a profile color, then refresh Overview',
    (t) async {
      final a = _Account();
      await a.start(t);
      await _tap(t, find.text('编辑资料'));
      expect(t.widget<TextField>(_about).controller!.text, _bio);
      await t.enterText(_about, '**Hana** 弦月');
      await _tap(t, find.byTooltip('预览'));
      expect(find.text('本地预览'), findsOneWidget);
      expect(a.mutations, isEmpty);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.byTooltip('粉色'));
      await _tap(t, find.text('保存'));
      expect(a.mutations, [
        {'about': '**Hana** 弦月', 'profileColor': 'pink'},
      ]);
      expect(find.byType(AniListProfileEditor), findsNothing);
      expect(find.textContaining('弦月', findRichText: true), findsWidgets);
      expect(a.controller.palette, BotanicalPalette.coralRose);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Conflict offers a review. Keeping a draft never resubmits it automatically',
    (t) async {
      final a = _Account();
      await a.start(t, sync: true);
      await _tap(t, find.text('编辑资料'));
      await t.enterText(_about, 'new here');
      a.bio = 'new on web';
      await _tap(t, find.text('保存'));
      expect(a.mutations, isEmpty);
      expect(find.textContaining(a.bio), findsOneWidget);
      await _tap(t, find.text('保留我的草稿'));
      expect(t.widget<TextField>(_about).controller!.text, 'new here');
      expect(a.mutations, isEmpty);
      await _tap(t, find.text('保存'));
      expect(a.mutations, [
        {'about': 'new here'},
      ]);
    },
  );

  testWidgets(
    'A dropped, restricted or ignored change keeps the draft and asks before discarding',
    (t) async {
      final a = _Account();
      await a.start(t);
      await _tap(t, find.text('编辑资料'));
      await t.enterText(_about, 'Retry me');
      a.failWrite = true;
      await _tap(t, find.text('保存'));
      expect(t.widget<TextField>(_about).controller!.text, 'Retry me');
      a.failWrite = false;
      a.ignoreWrite = true;
      await _tap(t, find.text('保存'));
      expect(find.textContaining('部分修改'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.text('继续编辑'));
      expect(t.widget<TextField>(_about).controller!.text, 'Retry me');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.text('放弃修改'));
      expect(_about, findsNothing);
      expect(a.bio, _bio);
    },
  );

  testWidgets(
    'Signing out during preflight clears unsaved data and cancels the mutation',
    (t) async {
      final a = _Account();
      await a.start(t);
      await _tap(t, find.text('编辑资料'));
      await t.enterText(_about, 'Never transmit');
      await t.pump();
      final wait = a.delay = Completer<AniListJson>();
      await t.tap(find.text('保存'));
      // Dio schedules its interceptor on the event queue after the tap.
      await t.pump();
      await t.pump(const Duration(milliseconds: 20));
      expect(
        a.api.calls.where(
          (e) => e.data['query'].toString().contains('ViewerPreferences'),
        ),
        hasLength(2),
      );
      final out = a.controller.disconnectAniList();
      await t.pumpAndSettle();
      await out;
      expect(find.text('Never transmit'), findsNothing);
      expect(find.text('账号已变更'), findsOneWidget);
      wait.complete({'Viewer': a.viewer});
      await t.pumpAndSettle();
      expect(a.mutations, isEmpty);
    },
  );

  testWidgets(
    'Inbox shortcut edits notification switches without marking messages read',
    (t) async {
      final a = _Account();
      await a.start(t, alerts: true);
      await _tap(t, find.byTooltip('通知偏好'));
      await _tap(t, find.text('收到留言'));
      await _tap(t, find.text('保存'));
      expect(a.mutations.single.keys, ['notificationOptions']);
      expect(
        a.mutations.single['notificationOptions'],
        contains(equals({'type': 'ACTIVITY_MESSAGE', 'enabled': false})),
      );
      expect(
        a.api.calls.any(
          (e) => e.data['query'].toString().contains(
            'resetNotificationCount:true',
          ),
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'Removing a follower requires a separate confirmation with their name',
    (t) async {
      final a = _Account();
      await a.start(t);
      await _tap(t, find.text('关注'));
      await _tap(t, find.text('关注者'));
      await _tap(t, find.byTooltip('移除关注者 Akira'));
      expect(find.textContaining('将 Akira'), findsOneWidget);
      expect(a.removed, isFalse);
      await _tap(t, find.text('确认移除关注者'));
      expect(a.removed, isTrue);
      expect(find.byTooltip('移除关注者 Akira'), findsNothing);
    },
  );

  for (final (size, scale, dark) in [
    (const Size(290, 570), 1.75, false),
    (const Size(812, 385), 1.25, true),
    (const Size(1000, 820), 1.0, true),
  ]) {
    testWidgets(
      'Preferences, activity and notifications at $size with text $scale',
      (t) async {
        final a = _Account();
        await a.start(t, english: true, size: size, scale: scale, dark: dark);
        await _tap(t, find.text('Edit profile'));
        await t.enterText(_about, 'Updated');
        await _tap(t, find.text('Options'));
        await _tap(t, find.text('Title language'));
        await _tap(t, find.text('Native'));
        await _tap(t, find.text('Messages only from people I follow'));
        await _tap(t, find.text('Alerts'));
        await _tap(t, find.text('Airing reminders'));
        await _tap(t, find.text('Save'));
        expect(a.mutations.single, {
          'about': 'Updated',
          'titleLanguage': 'NATIVE',
          'restrictMessagesToFollowing': false,
          'airingNotifications': false,
        });
        expect(t.takeException(), isNull);
      },
    );
  }
}
