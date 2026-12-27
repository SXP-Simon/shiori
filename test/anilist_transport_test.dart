import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/localized_error.dart';

import 'support/anilist_fixture.dart';

Matcher _failure(String text) => throwsA(
  isA<LocalizedStateError>().having(
    (e) => e.english,
    'English reason',
    contains(text),
  ),
);

void main() {
  test(
    'The last allowed read succeeds and the reset deadline protects writes',
    () async {
      final reset = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 40;
      final f = AniListFixture()
        ..headers = {
          'X-RateLimit-Remaining': ['0'],
          'X-RateLimit-Reset': ['$reset'],
        }
        ..respond = (_, _) => {
          'Viewer': {'id': 99, 'name': 'Reader'},
        };
      expect((await f.client.fetchViewer('test')).id, 99);
      await expectLater(
        f.client.toggleFavourite(token: 'test', kind: AniListKind.anime, id: 3),
        _failure('Try again in'),
      );
      expect(f.calls, hasLength(1));
      expect(f.calls.single.followRedirects, isFalse);
    },
  );

  test(
    'A stale quota header cannot block subsequent legitimate reads',
    () async {
      final f = AniListFixture()
        ..headers = {
          'X-RateLimit-Remaining': ['0'],
          'X-RateLimit-Reset': ['125'],
        }
        ..respond = (_, _) => {
          'Viewer': {'id': 9, 'name': 'Reader'},
        };
      await f.client.fetchViewer('test');
      await f.client.fetchViewer('test');
      expect(f.calls, hasLength(2));
    },
  );

  test(
    'GraphQL-level limits also honor Retry-After and do not replay mutations',
    () async {
      final f = AniListFixture()
        ..errorStatus = 429
        ..error = 'Too many requests';
      await expectLater(
        f.client.toggleFavourite(token: 'test', kind: AniListKind.anime, id: 3),
        _failure('31s'),
      );
      await expectLater(f.client.fetchMedia(id: 3), _failure('Try again in'));
      expect(f.calls, hasLength(1));
    },
  );

  test('Conflicting quota headers use the later reset', () async {
    final reset = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 100;
    final f = AniListFixture()
      ..headers = {
        'Retry-After': ['1'],
        'x-ratelimit-reset': ['$reset'],
      }
      ..status = 429;
    await expectLater(
      f.client.fetchMedia(id: 3),
      throwsA(
        isA<LocalizedStateError>().having(
          (e) => e.english,
          'delay',
          matches(RegExp(r'in (99|100)s')),
        ),
      ),
    );
    expect(f.calls, hasLength(1));
  });

  test(
    'A redirect or forbidden resource never invalidates credentials',
    () async {
      final f = AniListFixture();
      f.client.onUnauthorized = (_) =>
          fail('Rejected an otherwise valid token');
      f.status = 307;
      await expectLater(f.client.fetchViewer('test'), _failure('redirect'));
      f.status = 403;
      await expectLater(
        f.client.fetchViewer('test'),
        _failure('Access denied'),
      );
      expect(f.calls.every((call) => !call.followRedirects), isTrue);
    },
  );

  test(
    'An ambiguous write unlinks the preceding in-flight read for this viewer',
    () async {
      final delayed = Completer<AniListJson>();
      final started = Completer<void>();
      final f = AniListFixture();
      f.respond = (query, _) {
        if (f.calls.length == 1) {
          started.complete();
          return delayed.future;
        }
        if (query.contains('ToggleFavourite')) f.error = 'Lost response';
        return {
          'Viewer': {'id': 9, 'name': 'After'},
        };
      };
      final early = f.client.fetchViewer('test');
      await started.future;
      await expectLater(
        f.client.toggleFavourite(token: 'test', kind: AniListKind.anime, id: 3),
        throwsStateError,
      );
      f.error = null;
      final refresh = f.client.fetchViewer('test');
      delayed.complete({
        'Viewer': {'id': 9, 'name': 'Before'},
      });
      expect((await early).name, 'Before');
      expect((await refresh).name, 'After');
      expect(f.calls, hasLength(3));
    },
  );
}
