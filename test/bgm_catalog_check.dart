// Optional live check. Run with --dart-define=BANGUMI_CONNECTION=ech to
// exercise encrypted handshakes. This file is outside the offline suite.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi/bangumi_client.dart';
import 'package:shiori/services/watch_network.dart';

void main() {
  const selected = String.fromEnvironment(
    'BANGUMI_CONNECTION',
    defaultValue: 'auto',
  );
  final mode = BangumiConnection.values.byName(selected);
  final network = WatchNetwork()..configure('', {}, bangumiConnection: mode);
  final client = BangumiClient(transport: () => network.bangumi);
  tearDownAll(() {
    client.dispose();
    network.dispose();
  });

  void check(String name, Future<int> Function() load) {
    test(name, () async {
      final clock = Stopwatch()..start();
      final count = await HttpOverrides.runWithHttpOverrides(load, network);
      // ignore: avoid_print
      print('$name · $count · ${clock.elapsedMilliseconds} ms');
      expect(count, greaterThan(0));
    });
  }

  for (final probe in [
    WatchProbe.bangumi,
    WatchProbe.recommendations,
    WatchProbe.bangumiCover,
  ]) {
    check(probe.name, () async {
      final result = await probe.check(network);
      expect(result.state, ProbeState.reachable);
      if (mode != BangumiConnection.auto) expect(result.route, mode);
      return result.status!;
    });
  }
  const id = 262897;
  check('schedule', () async => (await client.calendar()).length);
  check('browse', () async => (await client.browse()).items.length);
  check('trending', () async => (await client.trending(limit: 5)).items.length);
  check('search', () async => (await client.search('孤独摇滚')).items.length);
  check('episodes', () async => (await client.episodes(id)).length);
  check('cast', () async => (await client.characters(id)).length);
  check('staff', () async => (await client.persons(id)).length);
  check(
    'comments',
    () async => (await client.comments(id, limit: 5)).items.length,
  );
  check('subject and related titles', () async {
    final subject = await client.subject(id);
    expect(subject.id, id);
    return (await client.recommendations(subject)).length;
  });
}
