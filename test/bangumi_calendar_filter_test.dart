import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_calendar_filter.dart';

void main() {
  final sample = [
    const BangumiSubject(
      id: 100,
      name: 'Obscure Zero',
      coverUrl: 'https://lain.bgm.tv/pic/cover/l/a.jpg',
    ),
    const BangumiSubject(
      id: 200,
      name: 'Niche Low',
      coverUrl: 'https://lain.bgm.tv/pic/cover/l/b.jpg',
      score: 5.0,
      votes: 3,
      collection: {'doing': 10},
    ),
    const BangumiSubject(
      id: 300,
      name: 'Season Hit',
      coverUrl: 'https://lain.bgm.tv/pic/cover/l/c.jpg',
      score: 7.4,
      votes: 1400,
      collection: {'doing': 2000},
    ),
    const BangumiSubject(
      id: 400,
      name: 'Dropped Show',
      coverUrl: 'https://lain.bgm.tv/pic/cover/l/d.jpg',
      score: 6.2,
      votes: 500,
      collection: {'doing': 600},
    ),
    const BangumiSubject(
      id: 500,
      name: 'High Rated sleeper',
      coverUrl: 'https://lain.bgm.tv/pic/cover/l/e.jpg',
      score: 8.6,
      votes: 320,
      collection: {'doing': 450},
    ),
    const BangumiSubject(
      id: 600,
      name: 'Watched Already',
      coverUrl: 'https://lain.bgm.tv/pic/cover/l/f.jpg',
      score: 8.0,
      votes: 900,
      collection: {'doing': 900},
    ),
    const BangumiSubject(
      id: 700,
      name: 'NSFW Entry',
      coverUrl: 'https://lain.bgm.tv/pic/cover/l/g.jpg',
      score: 7.0,
      votes: 100,
      collection: {'doing': 100},
      nsfw: true,
    ),
  ];

  BangumiStatus? statusOf(int id) => switch (id) {
    400 => BangumiStatus.dropped,
    600 => BangumiStatus.completed,
    _ => null,
  };

  test('defaults to popularity order and filters noise/dropped/nsfw', () {
    final res = filterBangumiCalendarItems(items: sample, statusOf: statusOf);
    expect(res.items.map((e) => e.id).toList(), [300, 600, 500, 200]);
    expect(res.hiddenCount, 3); // 100 (zero), 400 (dropped), 700 (nsfw)
  });

  test('hideWatched hides watched entries and increments hiddenCount', () {
    final res = filterBangumiCalendarItems(
      items: sample,
      statusOf: statusOf,
      hideWatched: true,
    );
    expect(res.items.map((e) => e.id).toList(), [300, 500, 200]);
    expect(res.hiddenCount, 4);
  });

  test('rating sort puts highest rated first and unrated last', () {
    final res = filterBangumiCalendarItems(
      items: sample,
      statusOf: statusOf,
      hideLowActivity: false,
      hideDropped: false,
      sort: BangumiCalendarSort.rating,
    );
    expect(res.items.first.id, 500);
    expect(res.items.last.id, 100);
  });

  test(
    'airtime sort orders known times first, then falls back to popularity',
    () {
      final res = filterBangumiCalendarItems(
        items: sample,
        statusOf: statusOf,
        sort: BangumiCalendarSort.airtime,
        times: {
          500: DateTime.utc(2026, 10, 5, 14, 0),
          200: DateTime.utc(2026, 10, 5, 16, 30),
        },
      );
      expect(res.items.map((e) => e.id).toList(), [500, 200, 300, 600]);
    },
  );

  test('tracked entries are never hidden as low-activity noise', () {
    final res = filterBangumiCalendarItems(
      items: [sample.first],
      statusOf: (id) => id == 100 ? BangumiStatus.watching : null,
      hideLowActivity: true,
    );
    expect(res.items.map((e) => e.id).toList(), [100]);
    expect(res.hiddenCount, 0);
  });
}
