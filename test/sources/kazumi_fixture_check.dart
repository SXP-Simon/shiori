import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fixtures.dart';

/// Pass --dart-define=KAZUMI_RULES_DIR=/path/to/KazumiRules at c825b5b49d1.
/// Only read local rule files. All page and media responses below are
/// synthetic, and no requests are made to the sites in the directory.
const dir = String.fromEnvironment('KAZUMI_RULES_DIR');
const direct = 'https://media.example/test.m3u8';
const an = '<a href="/detail/1">$testName</a>';
const ep = '<a href="/play/1">第1集</a>';
String nest(String content, int n) {
  for (int i = 0; i < n; i++) {
    content = '<div></div><div>$content</div>';
  }
  return content;
}

Object search(String name) => switch (name) {
  '7sefun' => nest('<div><div>$an</div><div>$testName</div></div>', 4),
  'AGE' => nest(
    '<div><section><div><div><div><div><div><div></div><div><h5>$an</h5></div></div></div></div></div></div></section></div>',
    1,
  ),
  'DM84' =>
    '<ul class="v_list"><li><a class="title" href="/detail/1">$testName</a></li></ul>',
  'Fantuan' => '<div class="ft-poster">$an</div>',
  'LMM' => '<div id="mdym"><div><h6 class="title">$an</h6></div></div>',
  'mifun' =>
    '<div class="hl-item-content"><div class="hl-item-title">$an</div></div>',
  'mutefun' =>
    '<section class="search-results-section"><a class="video-card" href="/detail/1"><span class="video-card-title">$testName</span></a></section>',
  'xzh' =>
    '<div class="uk-animation-slide-bottom-small"><h3>$testName</h3>$an</div>',
  'giriGiriLove' => {
    'info': {
      'rows': [
        {'vod_id': 1, 'vod_name': testName},
      ],
    },
  },
  'lzizy' => {
    'list': [
      {'vod_id': 1, 'vod_name': testName},
    ],
  },
  'zakoway' => {
    'data': [
      {'id': 1, 'name_cn': testName},
    ],
  },
  'cyfz' || 'dalvdm' || 'moonci' => {
    'list': [
      {'id': 1, 'name': testName},
    ],
  },
  _ => throw StateError('Missing fixture'),
};
const media = {'vod_play_from': 'Fixture', 'vod_play_url': '第1集\$$direct'};
Object chapters(String name) => switch (name) {
  '7sefun' => nest('<div>${nest('<div><div>$ep</div></div>', 1)}</div>', 3),
  'AGE' => nest(
    '<div><section><div>${nest('<div><ul><li>$ep</li></ul></div>', 3)}</div></section></div>',
    1,
  ),
  'cyfz' => {'data': media},
  'dalvdm' =>
    '<div class="lists-box" id="playlist-1"><a href="/index.php/vod/play/1">1</a></div>',
  'DM84' => '<div id="play_list"><ul><li>$ep</li></ul></div>',
  'Fantuan' => '<div class="ft-ep-pane">$ep</div>',
  'giriGiriLove' => {'info': media},
  'LMM' =>
    '<div class="module-player-list"><div class="scroll-content">$ep</div></div>',
  'lzizy' => {
    'list': [media],
  },
  'mifun' =>
    '<div class="hl-tabs-box"><div class="hl-list-wrap"><a href="/vodplay/1">1</a></div></div>',
  'moonci' =>
    '<div class="hl-play-source"><ul class="hl-plays-list"><li>$ep</li></ul></div>',
  'mutefun' =>
    '<div class="episode-panel"><div class="episode-list">$ep</div></div>',
  'xzh' => '<div class="episode-grid">$ep</div>',
  'zakoway' => {
    'data': [
      {'sort': 1},
    ],
  },
  _ => throw StateError('Missing fixture'),
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (dir.isEmpty) {
    throw ArgumentError('Set KAZUMI_RULES_DIR before running this check.');
  }
  for (final index
      in jsonDecode(File('$dir/index.json').readAsStringSync()) as List) {
    final name = index['name'] as String;
    test(
      'official $name - synthetic search, chapters and direct media',
      () async {
        SharedPreferences.setMockInitialValues({});
        final rule = jsonDecode(File('$dir/$name.json').readAsStringSync());
        int step = 0;
        Uri? details;
        final reader = SourceFixture((req, _) {
          if (++step == 1) return search(name);
          details ??= req.uri;
          if (details == req.uri) return chapters(name);
          return '<video src="$direct"></video>';
        });
        final library = await installed(reader, rule);
        addTearDown(library.dispose);
        final batch = await library.search([testName]).single;
        expect(batch.failure, isNull, reason: 'step $step');
        expect(batch.roads.single.episodes.keys, [1]);
        final resolved = await library.resolve(
          batch.roads.single,
          1,
          hlsOnly: true,
        );
        expect(resolved.m3u8Url, direct);
      },
    );
  }
}
