import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/anilist_session.dart';

import 'support/anilist_fixture.dart';

class _Favorites {
  _Favorites({AniListKind kind = AniListKind.manga, this.selected = false}) {
    ref = AniListRef(
      kind: kind,
      id: 11,
      name: 'The paper garden',
      isFavourite: selected,
      favourites: count,
    );
    addTearDown(session.dispose);
    api.respond = (query, vars) {
      api.error = null;
      if (query.contains('ToggleFavourite(')) {
        writes++;
        selected = !selected;
        // The server applied this change but its first receipt was incomplete.
        return {
          'ToggleFavourite': writes == 1 ? null : {'__typename': 'Favourites'},
        };
      }
      checks++;
      return check?.call() ?? {'target': target};
    };
  }

  final api = AniListFixture();
  late final session = AniListSession(api.client);
  late final AniListRef ref;
  bool selected;
  int writes = 0;
  int checks = 0;
  int get count => selected ? 32 : 31;
  FutureOr<AniListJson> Function()? check;
  AniListJson get target => {
    '__typename': switch (ref.kind) {
      AniListKind.character => 'Character',
      AniListKind.staff => 'Staff',
      AniListKind.studio => 'Studio',
      _ => 'Media',
    },
    'id': ref.id,
    if (ref.kind.isMedia) ...{'type': ref.kind.type, 'isAdult': false},
    if (ref.kind != AniListKind.studio) 'isFavouriteBlocked': false,
    'isFavourite': selected,
    'favourites': count,
  };

  Future<void> tap() => session.toggleFavourite('fixture', ref);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final kind in AniListKind.values.where((k) => k != AniListKind.user)) {
    test(
      'An explicit retry keeps an applied ${kind.name} favorite change',
      () async {
        final f = _Favorites(
          kind: kind,
          selected: kind == AniListKind.anime || kind == AniListKind.staff,
        );
        await expectLater(f.tap(), throwsStateError);
        expect((f.writes, f.checks), (1, 0));
        await f.tap();
        expect((f.writes, f.checks), (1, 1));
        expect(f.selected, !f.ref.isFavourite);
        expect(f.session.favourite(f.ref), (
          selected: f.selected,
          count: f.count,
        ));
        expect(f.session.favouritesRevision, 1);
      },
    );
  }

  test('An unsuccessful check never authorizes a second toggle', () async {
    final f = _Favorites();
    await expectLater(f.tap(), throwsStateError);
    expect(
      f.session.needsFavouriteCheck((AniListKind.anime, f.ref.id)),
      isFalse,
    );
    f.check = () {
      f.api.error = 'Offline';
      return {};
    };
    await expectLater(f.tap(), throwsStateError);
    for (final invalid in [
      {...f.target, 'id': 99},
      {...f.target, '__typename': 'Character'},
      {...f.target, 'type': 'ANIME'},
      {...f.target, 'isAdult': true},
      {...f.target, 'isFavourite': null},
      {...f.target, 'isFavouriteBlocked': true},
    ]) {
      f.check = () => {'target': invalid};
      await expectLater(f.tap(), throwsStateError);
    }
    expect(f.writes, 1);
    expect(f.session.favouritesRevision, 0);
    f.check = null;
    await f.tap();
    expect(f.session.favourite(f.ref).selected, isTrue);
    expect(f.writes, 1);
  });

  test(
    'A late failed receipt never marks the next account for retry',
    () async {
      final f = _Favorites();
      final started = Completer<void>();
      final receipt = Completer<AniListJson>();
      f.api.respond = (query, _) {
        if (f.api.calls.length == 1) {
          started.complete();
          return receipt.future;
        }
        return {
          'ToggleFavourite': {'__typename': 'Favourites'},
        };
      };
      final old = f.tap();
      await started.future;
      f.session.reset();
      receipt.complete({'ToggleFavourite': {}});
      await expectLater(old, throwsStateError);
      expect(f.session.needsFavouriteCheck(f.ref.key), isFalse);
      await f.session.toggleFavourite('other', f.ref);
      expect(f.api.calls, hasLength(2));
      expect(f.api.query, contains('ToggleFavourite(mangaId:'));
    },
  );

  test('A pending check cannot toggle again or cross a sign-in', () async {
    final f = _Favorites();
    await expectLater(f.tap(), throwsStateError);
    final started = Completer<void>();
    final check = Completer<AniListJson>();
    f.check = () {
      started.complete();
      return check.future;
    };
    final retry = f.tap();
    await started.future;
    await f.tap();
    expect((f.writes, f.checks), (1, 1));
    f.session.reset();
    f.selected = false;
    check.complete({'target': f.target});
    await retry;
    expect(f.writes, 1);
    expect(f.session.favouritesRevision, 0);
    await f.session.toggleFavourite('other', f.ref);
    expect((f.writes, f.checks), (2, 1));
    expect(f.session.favourite(f.ref).selected, isTrue);
  });
}
