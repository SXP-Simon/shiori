import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/sources/source_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/series_sources.dart';

void main() {
  SourceRoad road(String id, int priority, {String key = 'line'}) => SourceRoad(
    id: key,
    sourceId: id,
    sourceName: id,
    title: 'Example',
    detailUrl: 'https://example.org/$id',
    name: 'Line',
    episodes: const {
      1: 'https://example.org/one',
      3: 'https://example.org/three',
    },
    priority: priority,
  );
  SourceBatch batch(String id, int priority) => SourceBatch(
    sourceId: id,
    sourceName: id,
    priority: priority,
    roads: [road(id, priority)],
  );

  test(
    'subscription IDs and native server IDs never use expiring URLs or list order',
    () {
      final line = subscriptionLine(road('seller', 1));
      expect(subscriptionId(line), 'seller');
      expect(subscriptionId('native_50'), isNull);
      expect(subscriptionId('sub:bad-key'), isNull);
      final streams = [
        for (final id in [
          '1',
          '1',
          'src_2',
          'https://test.example/file?sig=abc',
          'stable',
        ])
          HlsStreamSource(
            id: id,
            name: 'Player',
            m3u8Url: 'https://example.net/stream',
          ),
      ];
      for (final i in [0, 1, 2, 3]) {
        expect(nativeLine(streams, i), isNull);
      }
      expect(nativeLine(streams, 4), 'native_stable');
    },
  );

  testWidgets(
    'progressive title search is reused and cannot invent a missing episode',
    (tester) async {
      final cache = SeriesSources();
      final bus = StreamController<SourceBatch>();
      var calls = 0;
      bool search() => cache.search(
        subject: 'show',
        titles: ['abc'],
        revision: 1,
        fetch: (_) {
          calls++;
          return bus.stream;
        },
      );
      expect(search(), isTrue);
      await tester.pump();
      expect(cache.waitingFor('a'), isTrue);
      bus.add(batch('b', 2));
      await tester.pump();
      expect(cache.waitingFor('b'), isFalse);
      expect(cache.roadsFor(1).single.sourceId, 'b');
      expect(search(), isFalse);
      bus.add(batch('a', 1));
      await tester.pump();
      expect(cache.roadsFor(3).map((e) => e.sourceId), ['a', 'b']);
      expect(cache.roadsFor(2), isEmpty);
      expect(cache.roadsFor(0), isEmpty);
      unawaited(bus.close());
      await tester.pump();
      expect(cache.pending, isFalse);
      expect(search(), isFalse);
      expect(calls, 1);
      cache.dispose();
    },
  );

  testWidgets('changed settings cancel the old query and its late callback', (
    tester,
  ) async {
    final cache = SeriesSources();
    final bus = StreamController<SourceBatch>();
    late CancelToken token;
    cache.search(
      subject: 'show',
      titles: ['abc'],
      revision: 1,
      fetch: (t) {
        token = t;
        return bus.stream;
      },
    );
    await tester.pump();
    bus.add(batch('stale', 0));
    cache.search(
      subject: 'show',
      titles: ['abc'],
      revision: 2,
      fetch: (_) => Stream.value(batch('new', 1)),
    );
    await tester.pump();
    expect(token.isCancelled, isTrue);
    expect(cache.roadsFor(1).single.sourceId, 'new');
    cache.dispose();
    unawaited(bus.close());
    await tester.pump();
  });

  testWidgets(
    'finite title search timeout preserves already confirmed candidates',
    (tester) async {
      final cache = SeriesSources(timeout: const Duration(seconds: 3));
      final bus = StreamController<SourceBatch>();
      cache.search(
        subject: 'show',
        titles: ['abc'],
        revision: 1,
        fetch: (_) => bus.stream,
      );
      await tester.pump();
      bus.add(batch('a', 0));
      await tester.pump(const Duration(seconds: 4));
      expect(cache.pending, isFalse);
      expect(cache.error, SourceIssue.timeout);
      expect(cache.hasConnectionFailure, isTrue);
      expect(cache.roadsFor(1).single.sourceId, 'a');
      cache.dispose();
      unawaited(bus.close());
      await tester.pump();
    },
  );

  testWidgets(
    'lookup errors survive only for the active query, disposal cancels before fetch',
    (tester) async {
      final cache = SeriesSources();
      cache.search(
        subject: 'a',
        titles: ['a'],
        revision: 1,
        fetch: (_) => throw const SourceFailure(SourceIssue.offline),
      );
      await tester.pump();
      expect(cache.error, SourceIssue.offline);
      expect(cache.hasConnectionFailure, isTrue);
      cache.search(
        subject: 'b',
        titles: ['b'],
        revision: 1,
        fetch: (_) =>
            Stream.error(const SourceFailure(SourceIssue.verification)),
      );
      await tester.pump();
      expect(cache.error, SourceIssue.verification);
      expect(cache.hasConnectionFailure, isFalse);
      var called = false;
      cache.search(
        subject: 'a',
        titles: ['a'],
        revision: 2,
        fetch: (_) {
          called = true;
          return const Stream.empty();
        },
      );
      cache.dispose();
      await tester.pump();
      expect(called, isFalse);
    },
  );
}
