import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/storage/anilist_account.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/state/app_controller.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _user = AniListUser(id: 74, name: 'Example');
const _legacyToken = 'shiori_anilist_token_v1';
const _legacyProfile = 'shiori_anilist_user_v1';
const _key = 'shiori_anilist_account_v2';
const _sample = 'not-a-real-token';
const _redirect = 'https://anilist.co/api/v2/oauth/pin';

void main() {
  setUp(mockCredentials);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'Pasted tokens and only the official AniList HTTPS redirect are recognised',
    () {
      for (final raw in [
        _sample,
        'Bearer $_sample',
        ' $_redirect#access_token=$_sample&token_type=Bearer&expires_in=7 ',
      ]) {
        expect(AniListClient.tokenFromInput(raw), _sample);
      }
      for (final text in [
        '',
        'https://example.org/pin#access_token=$_sample',
        'https://anilist.co@other.invalid/api/v2/oauth/pin#access_token=$_sample',
        'http://anilist.co/api/v2/oauth/pin#access_token=$_sample',
        '$_redirect?access_token=$_sample',
        '$_redirect#token_type=Bearer',
        'Bearer abc invalid',
        '$_redirect#access_token=%0Afoo',
        '$_redirect#access_token=%ff',
      ]) {
        expect(
          () => AniListClient.tokenFromInput(text),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.toString(),
              'safe error',
              isNot(contains(_sample)),
            ),
          ),
        );
      }
    },
  );

  test('Stored credentials reject invalid header values before use', () async {
    for (final token in ['bad\nvalue', 'Bearer old', 'x' * 16385]) {
      await expectLater(
        AniListAccount.authorized(_user, token),
        throwsStateError,
      );
    }
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      credentialChannel,
      (call) async =>
          utf8.encode(jsonEncode({'viewer': _user.id, 'token': 'bad\nvalue'})),
    );
    await expectLater(
      AniListAccount.restore(
        jsonEncode({'profile': _user.toJson(), 'protected': 'AA=='}),
      ),
      throwsStateError,
    );
  });

  test(
    'A forbidden resource does not sign out a valid viewer or repeat a write',
    () async {
      final f = AniListFixture();
      final checked = Completer<void>();
      f.respond = (q, _) {
        if (q.contains('Viewer') && f.calls.length > 1) checked.complete();
        f.status = q.contains('Viewer') ? 200 : 401;
        return {'Viewer': _user.toJson()};
      };
      final app = AppController(anilist: f.client);
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      await app.connectAniListWithToken(_sample);
      await expectLater(
        app.syncAniListProgress(mediaId: 12, episodeNumber: 1),
        throwsA(isA<AniListAuthorizationError>()),
      );
      await checked.future;
      await Future<void>.delayed(Duration.zero);
      expect(app.isAniListAuthenticated, isTrue);
      expect(app.aniListAuthorizationExpired, isFalse);
      expect(f.calls, hasLength(3));
      expect(
        f.calls.where((r) => r.data['query'].toString().contains('mutation')),
        hasLength(1),
      );
    },
  );

  test(
    'Expired credentials are ignored after signing in to another account',
    () async {
      final f = AniListFixture()
        ..respond = (_, _) => {'Viewer': _user.toJson()};
      final app = AppController(anilist: f.client);
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      await app.connectAniListWithToken(_sample);
      final started = Completer<void>();
      final release = Completer<void>();
      f.respond = (q, _) async {
        if (f.calls.last.headers['Authorization'] == 'Bearer new') {
          f.status = 200;
          return {
            'Viewer': {'id': 99, 'name': 'New account'},
          };
        }
        if (q.contains('Viewer')) {
          started.complete();
          await release.future;
        }
        f.status = 401;
        return {};
      };
      await expectLater(
        f.client.fetchMedia(id: 1, token: _sample),
        throwsStateError,
      );
      await started.future;
      await app.connectAniListWithToken('new');
      release.complete();
      await Future<void>.delayed(Duration.zero);
      expect(app.anilistUser?.id, 99);
      expect(app.anilistToken, 'new');
      expect(app.store.loadAniListToken(), 'new');
    },
  );

  test(
    'Migration round-trips a credential and keeps profile refreshes bound to the same user',
    () async {
      SharedPreferences.setMockInitialValues({
        _legacyProfile: jsonEncode(_user.toJson()),
        _legacyToken: _sample,
      });
      final first = LocalShelfStore();
      await first.init();
      expect(first.loadAniListToken(), _sample);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(_legacyToken), isFalse);
      expect(prefs.containsKey(_legacyProfile), isFalse);
      expect(prefs.getString(_key), isNot(contains(_sample)));
      await first.saveAniListUser(const AniListUser(id: 74, name: 'New name'));
      final second = LocalShelfStore();
      await second.init();
      expect(second.loadAniListToken(), _sample);
      expect(second.loadAniListUser()!.name, 'New name');
      expect(
        () => second.saveAniListUser(const AniListUser(id: 41, name: 'Other')),
        throwsStateError,
      );
      await second.saveAniListAccount(const AniListAccount.reader(null));
      final out = LocalShelfStore();
      await out.init();
      expect(out.loadAniListToken(), isEmpty);
      expect(out.loadAniListUser(), isNull);
    },
  );

  test(
    'Interrupted migration cannot erase the original or block unrelated settings',
    () async {
      SharedPreferences.setMockInitialValues({
        _legacyProfile: jsonEncode(_user.toJson()),
        _legacyToken: _sample,
        'shiori_palette_index_v1': 3,
      });
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(credentialChannel, (call) async {
        if (call.method == 'protect') return Uint8List.fromList([1]);
        throw PlatformException(code: 'unavailable');
      });
      final store = LocalShelfStore();
      await store.init();
      expect(store.aniListAccountUnavailable, isTrue);
      expect(store.loadAniListUser(), isNull);
      expect(store.loadAniListToken(), isEmpty);
      expect(store.loadPaletteIndex(), 3);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_legacyToken), _sample);
      expect(prefs.containsKey(_key), isFalse);
      mockCredentials();
      final recovered = LocalShelfStore();
      await recovered.init();
      expect(recovered.loadAniListToken(), _sample);
      expect(prefs.containsKey(_legacyToken), isFalse);
    },
  );

  test(
    'A mismatched profile or unreadable device key never restores the stale account',
    () async {
      final store = LocalShelfStore();
      await store.init();
      final signedIn = await AniListAccount.authorized(_user, _sample);
      await store.saveAniListAccount(signedIn);
      final prefs = await SharedPreferences.getInstance();
      final bad = jsonDecode(prefs.getString(_key)!) as Map;
      bad['profile']['id'] = 43;
      await prefs.setString(_key, jsonEncode(bad));
      await prefs.setString(_legacyToken, 'old');
      await prefs.setString(_legacyProfile, jsonEncode(_user.toJson()));
      final failed = LocalShelfStore();
      await failed.init();
      expect(failed.loadAniListToken(), isEmpty);
      expect(failed.loadAniListUser(), isNull);
      expect(failed.aniListAccountUnavailable, isTrue);
      await failed.saveAniListAccount(const AniListAccount.reader(_user));
      final reader = LocalShelfStore();
      await reader.init();
      expect(reader.loadAniListUser()?.id, _user.id);
      expect(reader.loadAniListToken(), isEmpty);
      expect(prefs.containsKey(_legacyToken), isFalse);
      expect(prefs.getString(_key), isNot(contains('protected')));
    },
  );

  test(
    'Dismissing login while protection is pending preserves the previous reader',
    () async {
      final f = AniListFixture()
        ..respond = (_, _) => {
          'Viewer': _user.toJson(),
          'User': {'id': 42, 'name': 'Reader'},
        };
      final app = AppController(anilist: f.client);
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      await app.bindPublicAniListUser('Reader');
      final started = Completer<void>();
      final complete = Completer<Uint8List>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(credentialChannel, (call) {
        started.complete();
        return complete.future;
      });
      var open = true;
      final login = app.connectAniListWithToken(_sample, isActive: () => open);
      await started.future;
      open = false;
      complete.complete(Uint8List.fromList([9]));
      await expectLater(login, throwsStateError);
      expect(app.anilistUser?.id, 42);
      expect(app.anilistToken, isEmpty);
      final reloaded = LocalShelfStore();
      await reloaded.init();
      expect(reloaded.loadAniListUser()?.id, 42);
      expect(reloaded.loadAniListToken(), isEmpty);
    },
  );
}
