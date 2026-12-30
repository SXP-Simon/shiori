import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/services/player/series_sources.dart';

import 'fixtures.dart';

Map<String, dynamic> _animekoRule({
  required String id,
  required String name,
  required String host,
  int? tier,
  Map<String, int>? channelTiers,
}) => {
  'factoryId': 'web-selector',
  'id': id,
  'version': '2',
  'arguments': {
    'name': name,
    'tier': ?tier,
    'channelTiers': ?channelTiers,
    'searchConfig': {
      'searchUrl': 'https://$host/search?wd={keyword}',
      'rawBaseUrl': 'https://$host',
      'subjectFormatId': 'a',
      'channelFormatId': 'index-grouped',
      'selectorSubjectFormatA': {'selectLists': 'div.item > a'},
      'selectorChannelFormatFlattened': {
        'selectChannelNames': '.tabs > a',
        'selectEpisodeLists': '.lists > ul',
        'selectEpisodesFromList': 'a',
      },
    },
  },
};

Map<String, dynamic> _jsonApiRule({
  required String id,
  required String name,
  required String host,
  int? tier,
  Map<String, int>? channelTiers,
}) => {
  'factoryId': 'json-api',
  'id': id,
  'version': '2',
  'arguments': {
    'name': name,
    'tier': ?tier,
    'channelTiers': ?channelTiers,
    'searchConfig': {
      'baseUrl': 'https://$host',
      'search': {
        'request': {'url': 'https://$host/search?q={keyword}', 'method': 'GET'},
        'selectItems': r'$[*]',
        'selectName': r'$.title',
        'selectId': r'$.id',
      },
      'subject': {
        'request': {'url': 'https://$host/anime/{id}', 'method': 'GET'},
        'channelFormatId': 'grouped',
        'channelFormatGrouped': {
          'selectChannels': r'$.sources[*]',
          'selectChannelName': r'$.name',
        },
        'episodes': {
          'selectEpisodes': r'$.episodes[*]',
          'selectName': r'$.title',
          'selectId': r'$.id',
        },
      },
      'play': {
        'request': {'url': 'https://$host/play/{id}', 'method': 'GET'},
        'selectVideoUrl': r'$.url',
      },
    },
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'SourceEntry preserves tier and channelTiers across storage round-trip',
    () async {
      final webRule = _animekoRule(
        id: 'custom-web',
        name: 'Custom Web',
        host: 'custom-web.example',
        tier: 1,
        channelTiers: const {'简中': 0, '繁中': 2, '杜比': 6},
      );
      final apiRule = _jsonApiRule(
        id: 'xifan-dongman-next',
        name: '稀饭动漫 Next',
        host: 'api.xifanacg.com',
        tier: 0,
        channelTiers: const {'主线': 0, '广告线': 6},
      );

      final parsedWeb = SourceEntry.parse(webRule);
      expect(parsedWeb.upstreamTier, 1);
      expect(parsedWeb.effectiveTier, 1);
      expect(parsedWeb.channelTiers, {'简中': 0, '繁中': 2, '杜比': 6});
      expect(parsedWeb.channelTierFor('简中'), 0);
      expect(parsedWeb.channelTierFor('杜比'), 6);

      final restoredWeb = SourceEntry.restore(parsedWeb.toStorage());
      expect(restoredWeb.id, parsedWeb.id);
      expect(restoredWeb.upstreamTier, 1);
      expect(restoredWeb.channelTiers, parsedWeb.channelTiers);

      final parsedApi = SourceEntry.parse(apiRule);
      expect(parsedApi.upstreamTier, 0);
      expect(parsedApi.effectiveTier, 0);
      expect(parsedApi.channelTierFor('广告线'), 6);

      final restoredApi = SourceEntry.restore(parsedApi.toStorage());
      expect(restoredApi.id, parsedApi.id);
      expect(restoredApi.upstreamTier, 0);
      expect(restoredApi.channelTiers, parsedApi.channelTiers);
    },
  );

  test(
    'unified reference tiers align Kazumi and Animeko sources and sortByTier orders stably',
    () async {
      final rules = [
        xpathRule(name: 'moonci')
          ..['baseURL'] = 'https://moonci.example/'
          ..['searchURL'] = 'https://moonci.example/s?q=@keyword',
        xpathRule(name: 'lzizy')
          ..['baseURL'] = 'https://lzizy.example/'
          ..['searchURL'] = 'https://lzizy.example/s?q=@keyword',
        xpathRule(name: 'giriGiriLove')
          ..['baseURL'] = 'https://bg.girigirilove.com/'
          ..['searchURL'] = 'https://bg.girigirilove.com/s?q=@keyword',
        _animekoRule(
          id: '2k-dongman',
          name: '2k动漫',
          host: 'www.mutefun.tv',
          tier: 1,
        ),
        _animekoRule(
          id: 'jibi-dongman',
          name: '叽哔动漫',
          host: 'jibi.example',
          tier: 3,
        ),
      ];
      final library = await installed(SourceFixture(), rules);
      addTearDown(library.dispose);

      expect(library.entries[0].effectiveTier, 6); // moonci -> T6
      expect(library.entries[1].effectiveTier, 3); // lzizy -> T3
      expect(library.entries[2].effectiveTier, 0); // giriGiriLove -> T0
      expect(library.entries[3].effectiveTier, 1); // 2k动漫 -> T1
      expect(library.entries[4].effectiveTier, 2); // 叽哔动漫 -> empirical T2

      await library.sortByTier();
      expect(library.entries.map((e) => e.name), [
        'giriGiriLove',
        '2k动漫',
        '叽哔动漫',
        'lzizy',
        'moonci',
      ]);
    },
  );

  test(
    'channelTiers order roads inside a source and SeriesSources defers T5/T6 demoted channels',
    () async {
      final reader = SourceFixture((req, _) {
        if (req.uri.host == 'giri.example') {
          if (req.uri.path.contains('/search')) {
            return '<div class="item"><a href="/d/1">$testName</a></div>';
          }
          return '''
          <div class="tabs"><a href="#">杜比</a><a href="#">繁中</a><a href="#">简中</a></div>
          <div class="lists">
            <ul><li><a href="/play/dubi/1">第1集</a></li></ul>
            <ul><li><a href="/play/tc/1">第1集</a></li></ul>
            <ul><li><a href="/play/sc/1">第1集</a></li></ul>
          </div>''';
        }
        if (req.uri.path.contains('/search')) {
          return '<div class="item"><a href="/d/2">$testName</a></div>';
        }
        return '''
        <div class="tabs"><a href="#">主线</a></div>
        <div class="lists">
          <ul><li><a href="/play/main/1">第1集</a></li></ul>
        </div>''';
      });

      final library = await installed(reader, [
        _animekoRule(
          id: 'giri-custom',
          name: 'Giri',
          host: 'giri.example',
          tier: 0,
          channelTiers: const {'简中': 0, '繁中': 2, '杜比': 6},
        ),
        _animekoRule(
          id: 'backup-custom',
          name: 'Backup',
          host: 'backup.example',
          tier: 2,
          channelTiers: const {'主线': 1},
        ),
      ]);
      addTearDown(library.dispose);

      final batches = await library.search([testName]).toList();
      final giriBatch = batches.firstWhere((b) => b.sourceName == 'Giri');
      // Within Giri, channels are ordered T0 -> T2 -> T6 instead of raw DOM order.
      expect(giriBatch.roads.map((r) => r.name), ['简中', '繁中', '杜比']);
      expect(giriBatch.roads.map((r) => r.tier), [0, 2, 6]);
      expect(giriBatch.roads.last.demoted, isTrue);

      // Across sources, SeriesSources yields clean channels (Giri 简中/繁中, Backup 主线)
      // BEFORE demoted T6 channels (Giri 杜比).
      final series = SeriesSources();
      addTearDown(series.dispose);
      series.search(
        subject: 'bgm:1',
        titles: const [testName],
        revision: 1,
        fetch: (_) => Stream.fromIterable(batches),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(series.roadsFor(1).map((r) => '${r.sourceName}:${r.name}'), [
        'Giri:简中',
        'Giri:繁中',
        'Backup:主线',
        'Giri:杜比',
      ]);
    },
  );
}
