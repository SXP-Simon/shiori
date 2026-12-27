import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// Pass --dart-define=ANIMEKO_SELECTOR_FIXTURE=/path/to/site-a at 5b92e2197499.
/// Point at Animeko's app/shared/app-data/src/desktopTest/resources/
/// selector-site-fixtures/site-a for its sanitized public site snapshots.
void main() {
  const root = String.fromEnvironment('ANIMEKO_SELECTOR_FIXTURE');
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Animeko web-selector search and per-season channel counts',
    () async {
      SharedPreferences.setMockInitialValues({});
      String file(String name) => File('$root/$name').readAsStringSync();
      final fixture = SourceFixture((request, _) {
        if (request.uri.path == '/search.html') {
          return file(
            request.uri.queryParameters['wd']!.contains('巨人')
                ? 'search-aot.html'
                : 'search-frieren.html',
          );
        }
        final id = RegExp(
          r'^/bangumi/([0-9]+)\.html$',
        ).firstMatch(request.uri.path)![1]!;
        return file('subject-$id.html');
      });
      final library = await installed(fixture, {
        'schemaVersion': 2,
        'mediaSources': [
          {
            'id': 'fixture',
            'factoryId': 'web-selector',
            'version': 2,
            'arguments': {
              'name': 'Fixture Site',
              'searchConfig': jsonDecode(file('config.json')),
            },
          },
        ],
      });
      addTearDown(library.dispose);
      final id = library.entries.single.id;
      expect(await library.lookup(id, '葬送的芙莉莲'), hasLength(2));
      expect(await library.lookup(id, '进击的巨人'), hasLength(10));
      for (final (title, channels, episodes) in [
        ('葬送的芙莉莲', 2, 28),
        ('葬送的芙莉莲 第二季', 3, 10),
        ('进击的巨人 OAD', 1, 8),
      ]) {
        final batch = await library.search([title]).single;
        expect(batch.failure, isNull);
        expect(batch.roads, hasLength(channels), reason: title);
        for (final line in batch.roads) {
          expect(line.episodes.length, episodes, reason: title);
          expect(
            line.episodes.keys.toSet(),
            List.generate(episodes, (i) => i + 1).toSet(),
          );
        }
      }
      // There are films, extras and sequels but no first-season anime.
      expect((await library.search(['进击的巨人']).single).roads, isEmpty);
      expect(fixture.played, isEmpty);
    },
    skip: root.isEmpty,
  );
}
