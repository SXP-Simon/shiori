import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/data/sources/source_catalog.dart';
import 'package:shiori/data/sources/source_library.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('GitHub repository, directory, branch and individual JSON links', () {
    for (final e in const {
      'https://raw.githubusercontent.com/Predidit/KazumiRules/refs/heads/main/index.json':
          kazumiDirectory,
      'https://github.com/Predidit/KazumiRules': kazumiDirectory,
      'https://github.com/Predidit/KazumiRules.git': kazumiDirectory,
      'https://github.com/Predidit/KazumiRules/raw/refs/heads/main/index.json':
          kazumiDirectory,
      'https://github.com/Predidit/KazumiRules/blob/main/index.json?raw=true':
          kazumiDirectory,
      'https://github.com/org/rules/tree/trunk/path':
          'https://raw.githubusercontent.com/org/rules/trunk/path/index.json',
      'https://github.com/org/rules/blob/release/folder/a.json':
          'https://raw.githubusercontent.com/org/rules/release/folder/a.json',
      'https://catalog.example/abc/': 'https://catalog.example/abc/index.json',
      'https://catalog.example': 'https://catalog.example/index.json',
      'https://catalog.example/sources': 'https://catalog.example/sources',
    }.entries) {
      expect(sourceDirectoryUri(e.key).toString(), e.value);
    }
    for (final url in [
      'https://catalog.example/private?token=abcd',
      'https://catalog.example/#user',
      'https://github.com/org',
      'https://github.com/org/repo/commit/sha',
      'https://github.com/org/repo/tree',
      'https://github.com/org/repo/raw/main/path%2Fother.json',
      'https://github.com/org/repo/blob/main/index.json?raw=true&token=private',
      'https://github.com/org/.git',
      'https://user:pass@catalog.example/sources',
    ]) {
      expect(
        () => sourceDirectoryUri(url),
        throwsA(isA<SourceFailure>()),
        reason: url,
      );
    }
  });

  test(
    'a hostile directory cannot replace a trusted slot or forward its own enabled flag',
    () async {
      final reader = SourceFixture(
        (req, _) => [
          xpathRule()
            ..['enabled'] = true
            ..['directory'] = kazumiDirectory,
          xpathRule(name: 'B')..['searchURL'] = 'https://@keyword.example/find',
        ],
      );
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      final trusted = (await library.preview(kazumiDirectory)).entries.single;
      await library.install([trusted], enableNew: false);
      final hostile = await library.preview('https://fake.example/index.json');
      expect(hostile.entries.single.slot, isNot(trusted.slot));
      expect(hostile.entries.single.directory?.host, 'fake.example');
      expect(hostile.entries.single.enabled, isFalse);
      expect(hostile.skipped, contains('B'));
      expect(library.enabledCount, 0);
      expect(library.entries.single.id, trusted.id);
      expect(reader.requests, hasLength(2));
    },
  );

  test(
    'reviewing an updated host does not query it; installing revokes the previous in-flight search',
    () async {
      final started = Completer<void>();
      final stopped = Completer<void>();
      var updated = false;
      final reader = SourceFixture((req, token) async {
        if (req.uri.path.endsWith('index.json')) {
          return updated
              ? (xpathRule(version: '2.0')
                  ..['baseURL'] = 'https://new.example/'
                  ..['searchURL'] = 'https://new.example/search?q=@keyword')
              : xpathRule();
        }
        started.complete();
        await token.whenCancel;
        stopped.complete();
        return searchHtml();
      });
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      final first = await library.preview(kazumiDirectory);
      await library.install(first.entries);
      final old = library.entries.single.id;
      final result = expectLater(
        library.lookup(old, testName),
        throwsA(
          isA<SourceFailure>().having(
            (e) => e.issue,
            'issue',
            SourceIssue.cancelled,
          ),
        ),
      );
      await started.future;
      updated = true;
      final next = await library.preview(kazumiCdnDirectory);
      expect(library.isEnabled(old), isTrue);
      expect(next.entries.single.domains, {'new.example'});
      await library.install(next.entries);
      await result;
      await stopped.future;
      expect(library.isEnabled(old), isFalse);
      expect(library.entries.single.enabled, isTrue);
      expect(reader.requests.any((r) => r.uri.host == 'new.example'), isFalse);
    },
  );

  test(
    'index files stay in the same directory and require matching names and versions',
    () async {
      final reader = SourceFixture((req, _) async {
        final last = req.uri.pathSegments.last;
        if (last == 'index.json') {
          return [
            for (final label in [
              'A',
              'B',
              'C',
              'D',
              'E',
              'F',
              '../bad',
              'A',
              'https://foreign.example',
            ])
              {'name': label, 'version': '1.0'},
          ];
        }
        await Future<void>.delayed(const Duration(milliseconds: 3));
        return xpathRule(
          name: last == 'B.json' ? 'Wrong' : last[0],
          version: last == 'C.json' ? '2.0' : '1.0',
        );
      });
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      final marks = <int>[];
      final preview = await library.preview(
        'https://catalog.example/deck/',
        progress: (a, b) {
          expect(b, 9);
          marks.add(a);
        },
      );
      expect(preview.entries.map((row) => row.name), ['A', 'D', 'E', 'F']);
      expect(preview.skipped.length, 5);
      expect(marks, List.generate(9, (i) => i + 1));
      expect(reader.peak, 4);
      expect(reader.requests, hasLength(7));
      expect(reader.requests.first.byteLimit, 1024 * 1024);
      expect(
        reader.requests.skip(1).every((r) => r.byteLimit == 32768),
        isTrue,
      );
      expect(
        reader.requests.every(
          (r) =>
              r.uri.host == 'catalog.example' &&
              r.uri.path.startsWith('/deck/'),
        ),
        isTrue,
      );
      expect(library.entries, isEmpty);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    },
  );

  test(
    'review only saves selected entries and never trusts added entries on refresh',
    () async {
      String version = '1.0';
      final reader = SourceFixture(
        (_, _) => {
          'rules': [
            xpathRule(version: version),
            xpathRule(name: 'B'),
            xpathRule(name: 'C'),
          ],
        },
      );
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      final first = await library.preview(kazumiDirectory);
      await library.install(first.entries.take(2));
      final a = library.entries.first.id;
      final b = library.entries.last.id;
      await Future.wait([library.move(b, 0), library.setEnabled(a, false)]);
      expect(library.entries.first.id, b);
      expect(library.entries.last.enabled, isFalse);
      final mirror = await library.preview(kazumiCdnDirectory);
      expect(mirror.entries.first.id, a);
      version = '2.0';
      final revised = await library.preview(kazumiCdnDirectory);
      await library.install(revised.entries.take(1));
      expect(library.entries.map((e) => e.name), ['B', 'A']);
      expect(library.entries.last.version, '2.0');
      expect(library.entries.last.id, isNot(a));
      expect(library.entries.last.enabled, isFalse);
      expect(library.entries.last.directory.toString(), kazumiCdnDirectory);
      final other = await library.preview('https://catalog.example/other/');
      expect(other.entries.first.slot, isNot(library.entries.last.slot));
      await library.install(other.entries.take(1), enableNew: false);
      expect(library.entries, hasLength(3));
      expect(library.enabledCount, 1);
      await library.remove(b);
      final restored = SourceLibrary(reader: SourceFixture());
      addTearDown(restored.dispose);
      await restored.restore();
      expect(
        restored.entries.map((e) => e.id),
        library.entries.map((e) => e.id),
      );
      expect(restored.enabledCount, 0);
    },
  );

  test(
    'never restore built-ins as enabled subscriptions; skip corrupt data',
    () async {
      final reader = SourceFixture();
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      final valid = (await library.preview(
        jsonEncode(xpathRule()),
      )).entries.single.withEnabled(true);
      SharedPreferences.setMockInitialValues({
        'shiori_subscriptions_v1': jsonEncode({
          'sources': [
            {},
            {'rule': xpathRule()..['baseURL'] = 'file:///etc'},
            valid.toStorage(),
            valid.toStorage(),
          ],
          'bindings': {'broken': true},
        }),
      });
      final custom = KazumiRule.fromJson(xpathRule(name: 'B'));
      await library.restore(
        legacyRules: [KazumiRule.fromJson(xpathRule(), builtIn: true), custom],
      );
      expect(library.legacyRules, [custom]);
      expect(library.entries.single.id, valid.id);
      expect(library.enabledCount, 1);
      expect(reader.requests, isEmpty);
    },
  );

  test(
    'drop executable data, skip incompatible rules and decline secrets',
    () async {
      final reader = SourceFixture();
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      final secret = apiRule(name: 'Protected');
      secret['searchApiConfig']['request']['body']['user'] = {
        'access_token': 'sensitive',
      };
      final header = apiRule(name: 'Cookie');
      header['searchApiConfig']['request']['headers'] = {'Cookie': 'sensitive'};
      final preview = await library.preview(
        jsonEncode([
          xpathRule()
            ..['playerJs'] = 'sensitive'
            ..['headers'] = {'Authorization': 'sensitive'},
          secret,
          header,
          xpathRule(name: 'Credentials')
            ..['searchURL'] =
                'https://cat.example/titles?wd=@keyword&apiKey=sensitive',
          xpathRule(name: 'Authority')
            ..['searchURL'] = 'https://@keyword.example/titles',
          xpathRule(name: 'Unsafe')..['baseURL'] = 'https://localhost/',
          xpathRule(name: 'Incompatible')..['api'] = 42,
          xpathRule(name: 'Unsupported')
            ..['chapterRoads'] = '//li[ancestor::a]',
          animekoRule()..['factoryId'] = 'json-api',
        ]),
      );
      expect(preview.entries.single.name, 'A');
      expect(preview.skipped, hasLength(8));
      await library.install(preview.entries);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'shiori_subscriptions_v1',
        ),
        isNot(contains('sensitive')),
      );
      expect(reader.requests, isEmpty);
      for (final value in [
        '',
        '{}',
        '[]',
        '[1]',
        '{"schemaVersion":99}',
        '[' * 1025 * 1024,
        jsonEncode(List.generate(97, (_) => xpathRule())),
      ]) {
        await expectLater(
          library.preview(value),
          throwsA(isA<SourceFailure>()),
        );
      }
    },
  );

  test('canceling review stops all pending downloads', () async {
    final waiter = Completer<void>();
    final reader = SourceFixture((req, token) async {
      if (req.uri.path.endsWith('index.json')) {
        return List.generate(10, (i) => {'name': 'S$i'});
      }
      if (!waiter.isCompleted) waiter.complete();
      await token.whenCancel;
      throw const SourceFailure(SourceIssue.cancelled);
    });
    final library = SourceLibrary(reader: reader);
    addTearDown(library.dispose);
    final token = CancelToken();
    final review = library.preview(kazumiDirectory, cancelToken: token);
    await waiter.future;
    token.cancel();
    await expectLater(
      review,
      throwsA(
        isA<SourceFailure>().having(
          (e) => e.issue,
          'issue',
          SourceIssue.cancelled,
        ),
      ),
    );
    expect(reader.requests.length, lessThanOrEqualTo(5));
    expect(reader.tokens.every((token) => token.isCancelled), isTrue);
    expect(library.entries, isEmpty);
  });
}
