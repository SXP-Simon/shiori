import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('WatchProgress mode inference, serialization, and time formatting', () {
    test(
      'infers Mainland vs English mode for legacy records and preserves explicit fields',
      () {
        const legacyBgm = WatchProgress(
          slug: 'bgm:400602',
          infoUrl: 'https://bgm.tv/subject/400602',
          enTitle: '葬送的芙莉莲',
          jpTitle: '葬送のフリーレン',
          posterUrl: '',
          episodeNumber: 3,
          episodeWatchUrl: 'shiori://bangumi/400602/ep/1003/3',
          positionSeconds: 600,
          durationSeconds: 1440,
          audio: AudioTrack.sub,
          updatedAtMs: 1700000000000,
        );
        const legacyEn = WatchProgress(
          slug: 'frieren-beyond-journeys-end-18542',
          infoUrl:
              'https://9animetv.to/watch/frieren-beyond-journeys-end-18542',
          enTitle: 'Frieren',
          jpTitle: 'Sousou no Frieren',
          posterUrl: '',
          episodeNumber: 1,
          episodeWatchUrl: 'https://9animetv.to/watch/frieren?ep=1',
          positionSeconds: 1380,
          durationSeconds: 1440,
          audio: AudioTrack.dub,
          updatedAtMs: 1700000000000,
        );

        expect(legacyBgm.effectiveMode, ViewingMode.mainland);
        expect(legacyBgm.isMainland, isTrue);
        expect(legacyBgm.formattedProgress, '10:00 / 24:00');
        expect(legacyBgm.isFinished, isFalse);

        expect(legacyEn.effectiveMode, ViewingMode.english);
        expect(legacyEn.isMainland, isFalse);
        expect(legacyEn.isFinished, isTrue);

        final explicit = legacyBgm.copyWith(
          viewingMode: ViewingMode.mainland,
          sourceName: '漫岛动漫',
          watchedSeconds: 2700,
        );
        final restored = WatchProgress.fromJson(explicit.toJson());
        expect(restored.viewingMode, ViewingMode.mainland);
        expect(restored.sourceName, '漫岛动漫');
        expect(restored.watchedSeconds, 2700);
      },
    );

    WatchProgress at(DateTime dt) => WatchProgress(
      slug: 'test',
      infoUrl: '',
      enTitle: 'Test',
      jpTitle: 'Test',
      posterUrl: '',
      episodeNumber: 1,
      episodeWatchUrl: '',
      positionSeconds: 60,
      durationSeconds: 1440,
      audio: AudioTrack.sub,
      updatedAtMs: dt.millisecondsSinceEpoch,
    );

    test(
      'Yesterday and the seven-day boundary follow local calendar dates',
      () {
        // In America/New_York these Sundays last 23 and 25 hours respectively.
        for (final day in [DateTime(2026, 3, 8), DateTime(2026, 11, 1)]) {
          final now = DateTime(day.year, day.month, day.day + 1, 9);
          final previous = at(DateTime(day.year, day.month, day.day, 22, 15));
          expect(
            previous.historyBucket(now: now),
            WatchHistoryBucket.yesterday,
          );
          expect(
            previous.formatWatchedAt(chinese: false, now: now),
            'Yesterday 22:15',
          );
          expect(
            at(
              DateTime(now.year, now.month, now.day - 6, 12),
            ).historyBucket(now: now),
            WatchHistoryBucket.thisWeek,
          );
          expect(
            at(
              DateTime(now.year, now.month, now.day - 7, 12),
            ).historyBucket(now: now),
            WatchHistoryBucket.earlier,
          );
        }
      },
    );

    test('Just after midnight relative labels still count elapsed minutes', () {
      final row = at(DateTime(2025, 12, 31, 23, 50));
      final now = DateTime(2026, 1, 1, 0, 10);
      expect(row.historyBucket(now: now), WatchHistoryBucket.yesterday);
      expect(row.historyBucket(now: now.toUtc()), WatchHistoryBucket.yesterday);
      expect(row.formatWatchedAt(chinese: false, now: now), '20m ago');
      expect(row.formatWatchedAt(chinese: true, now: now), '20 分钟前');
    });

    test(
      'formats last watched timestamp and assigns chronological buckets',
      () {
        final now = DateTime(2026, 12, 28, 21, 30);

        expect(
          at(
            now.subtract(const Duration(seconds: 20)),
          ).formatWatchedAt(chinese: true, now: now),
          '刚刚',
        );
        expect(
          at(
            now.subtract(const Duration(minutes: 12)),
          ).formatWatchedAt(chinese: true, now: now),
          '12 分钟前',
        );
        expect(
          at(
            DateTime(2026, 12, 28, 9, 5),
          ).formatWatchedAt(chinese: true, now: now),
          '今天 09:05',
        );
        expect(
          at(DateTime(2026, 12, 28, 9, 5)).historyBucket(now: now),
          WatchHistoryBucket.today,
        );

        final yesterday = DateTime(2026, 12, 27, 22, 15);
        expect(
          at(yesterday).formatWatchedAt(chinese: true, now: now),
          '昨天 22:15',
        );
        expect(
          at(yesterday).formatWatchedAt(chinese: false, now: now),
          'Yesterday 22:15',
        );
        expect(
          at(yesterday).historyBucket(now: now),
          WatchHistoryBucket.yesterday,
        );

        final threeDaysAgo = DateTime(2026, 12, 25, 18, 40);
        expect(
          at(threeDaysAgo).historyBucket(now: now),
          WatchHistoryBucket.thisWeek,
        );
        expect(
          at(threeDaysAgo).formatWatchedAt(chinese: true, now: now),
          '12月25日 18:40',
        );

        final lastYear = DateTime(2025, 11, 1, 14, 0);
        expect(
          at(lastYear).historyBucket(now: now),
          WatchHistoryBucket.earlier,
        );
        expect(
          at(lastYear).formatWatchedAt(chinese: true, now: now),
          '2025年11月1日',
        );

        expect(
          WatchProgress.formatDurationCompact(30, chinese: true),
          '不到 1 分钟',
        );
        expect(
          WatchProgress.formatDurationCompact(2700, chinese: true),
          '45 分钟',
        );
        expect(
          WatchProgress.formatDurationCompact(8100, chinese: true),
          '2 小时 15 分',
        );
        expect(
          WatchProgress.formatDurationCompact(8100, chinese: false),
          '2h 15m',
        );
      },
    );
  });

  testWidgets(
    'ShelfScreen History differentiates Mainland and English records, displays watch time, and clears by mode',
    (t) async {
      final now = DateTime(2026, 12, 29, 0, 2);
      final mainlandEntry = WatchProgress(
        slug: 'bgm:400602',
        infoUrl: 'https://bgm.tv/subject/400602',
        enTitle: '葬送的芙莉莲',
        jpTitle: '葬送のフリーレン',
        posterUrl: '',
        episodeNumber: 3,
        episodeWatchUrl: 'shiori://bangumi/400602/ep/1003/3',
        positionSeconds: 600,
        durationSeconds: 1440,
        audio: AudioTrack.sub,
        updatedAtMs: now
            .subtract(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
        watchedEpisodes: const {1, 2, 3},
        viewingMode: ViewingMode.mainland,
        sourceName: '漫岛动漫',
        watchedSeconds: 3600,
      );
      final englishEntry = WatchProgress(
        slug: 'cowboy-bebop-27',
        infoUrl: 'https://9animetv.to/watch/cowboy-bebop-27',
        enTitle: 'Cowboy Bebop',
        jpTitle: 'Cowboy Bebop',
        posterUrl: '',
        episodeNumber: 5,
        episodeWatchUrl: 'https://9animetv.to/watch/cowboy-bebop-27?ep=5',
        positionSeconds: 720,
        durationSeconds: 1500,
        audio: AudioTrack.dub,
        updatedAtMs: DateTime(
          now.year,
          now.month,
          now.day - 1,
          12,
        ).millisecondsSinceEpoch,
        watchedEpisodes: const {5},
        viewingMode: ViewingMode.english,
        sourceName: 'Vidstream',
        watchedSeconds: 1800,
      );

      SharedPreferences.setMockInitialValues({
        'shiori_app_language_v1': 'zh',
        'shiori_progress_v1': WatchProgress.encodeMap({
          mainlandEntry.slug: mainlandEntry,
          englishEntry.slug: englishEntry,
        }),
      });
      final app = AppController();
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      expect(app.resumeListFor(mode: ViewingMode.mainland), hasLength(1));
      expect(app.resumeListFor(mode: ViewingMode.english), hasLength(1));
      expect(app.totalWatchedSeconds(), 5400);

      final pane = ValueNotifier<int>(1);
      addTearDown(pane.dispose);

      await t.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          theme: buildNouveauTheme(
            BotanicalPalette.defaultPalette,
            Brightness.light,
          ),
          home: Scaffold(
            body: ShelfScreen(
              controller: app,
              paneNotifier: pane,
              historyNow: () => now,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      // Mode counts & cumulative watch duration summary are visible.
      expect(find.text('全部 (2)'), findsOneWidget);
      expect(find.text('大陆追番 (1)'), findsOneWidget);
      expect(find.text('英配动漫 (1)'), findsOneWidget);
      expect(find.textContaining('累计观看 1 小时 30 分'), findsOneWidget);

      // Chronological time group headers & mode/source badges are rendered.
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('昨天'), findsOneWidget);
      expect(find.text('葬送的芙莉莲'), findsOneWidget);
      expect(find.text('Cowboy Bebop'), findsOneWidget);
      expect(find.text('大陆追番'), findsOneWidget);
      expect(find.text('漫岛动漫'), findsOneWidget);
      expect(find.text('英配动漫 · DUB'), findsOneWidget);
      expect(find.text('Vidstream'), findsOneWidget);
      expect(find.textContaining('第 3 集 · 10:00 / 24:00'), findsOneWidget);

      // Filter to Mainland mode only.
      await t.tap(find.text('大陆追番 (1)'));
      await t.pumpAndSettle();
      expect(find.text('葬送的芙莉莲'), findsOneWidget);
      expect(find.text('Cowboy Bebop'), findsNothing);
      expect(find.textContaining('累计观看 1 小时'), findsOneWidget);

      // Clear ONLY Mainland history while preserving English history.
      await t.tap(find.byKey(const ValueKey('history-clear-button')));
      await t.pumpAndSettle();
      expect(find.textContaining('确认清空大陆追番观看历史'), findsOneWidget);
      await t.tap(find.text('确认清空'));
      await t.pumpAndSettle();

      expect(app.resumeListFor(mode: ViewingMode.mainland), isEmpty);
      expect(app.resumeListFor(mode: ViewingMode.english), hasLength(1));
      expect(find.text('暂无大陆追番记录'), findsOneWidget);

      // Switching back to English filter still shows Cowboy Bebop.
      await t.tap(find.text('英配动漫 (1)'));
      await t.pumpAndSettle();
      expect(find.text('Cowboy Bebop'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
