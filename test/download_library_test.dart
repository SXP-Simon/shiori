import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/download_actions.dart';
import 'package:shiori/ui/widgets/download_library.dart';
import 'package:shiori_ui/shiori_ui.dart';

DownloadTaskRecord _task(
  String slug,
  int number, {
  String? title,
  AudioTrack audio = AudioTrack.sub,
  DownloadStatus status = DownloadStatus.completed,
}) => DownloadTaskRecord(
  id: DownloadTaskRecord.taskId(slug, number, audio),
  animeSlug: slug,
  infoUrl: 'https://example.org/$slug',
  enTitle: title ?? slug,
  jpTitle: '日本語の題名',
  posterUrl: '',
  episodeNumber: number,
  episodeTitle: 'Part $number',
  watchUrl: 'https://example.org/$slug/$number',
  audio: audio,
  status: status,
  localPlaylistPath: status == DownloadStatus.completed ? 'playlist.m3u8' : '',
  bytesDownloaded: 1 << 20,
  createdAtMs: number,
  updatedAtMs: number,
);

class _Library extends HlsDownloadManager {
  _Library() : super(resolver: StreamResolver(), store: LocalShelfStore());

  @override
  final ValueNotifier<int> libraryChanges = ValueNotifier(0);
  final tasks = <String, DownloadTaskRecord>{};
  final calls = <String>[];
  String? failId;

  @override
  List<DownloadTaskRecord> get allTasks => tasks.values.toList();

  @override
  DownloadTaskRecord? taskFor(
    String slug,
    int episodeNumber,
    AudioTrack audio, {
    String? watchUrl,
  }) => tasks[DownloadTaskRecord.taskId(slug, episodeNumber, audio)];

  Future<void> _change(String id, String action, DownloadStatus? status) async {
    calls.add('$action $id');
    if (id == failId) throw StateError('Test failure with a private path');
    if (status == null) {
      tasks.remove(id);
    } else {
      tasks[id] = tasks[id]!.copyWith(status: status);
    }
    libraryChanges.value++;
    notifyListeners();
  }

  @override
  Future<void> pauseTask(String id) =>
      _change(id, 'pause', DownloadStatus.paused);

  @override
  Future<void> resumeTask(String id) =>
      _change(id, 'resume', DownloadStatus.queued);

  @override
  Future<void> retryTask(String id) =>
      _change(id, 'retry', DownloadStatus.queued);

  @override
  Future<void> cancelTask(String id) =>
      _change(id, 'cancel', DownloadStatus.canceled);

  @override
  Future<void> deleteTask(String id) => _change(id, 'remove', null);

  @override
  void dispose() {
    libraryChanges.dispose();
    super.dispose();
  }
}

class _Routes extends NavigatorObserver {
  late MaterialPageRoute<void> player;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is MaterialPageRoute<void>) player = route;
  }

  // Inspect the real route arguments without mounting native player plugins.
  TheaterScreen readPlayer() {
    final screen = player.builder(navigator!.context) as TheaterScreen;
    navigator!.removeRoute(player);
    return screen;
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late _Library library;
  late _Routes routes;
  late AppController controller;

  setUp(() {
    library = _Library();
    routes = _Routes();
    controller = AppController(downloads: library);
  });

  tearDown(() {
    controller.dispose();
    library.dispose();
  });

  Future<void> mount(
    WidgetTester tester,
    List<DownloadTaskRecord> tasks, {
    Size size = const Size(390, 820),
    double scale = 1,
    Brightness brightness = Brightness.light,
    AppLanguage language = AppLanguage.en,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    for (final task in tasks) {
      library.tasks[task.id] = task;
    }
    final pane = ValueNotifier(2);
    addTearDown(pane.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [routes],
        theme: buildNouveauTheme(BotanicalPalette.coralRose, brightness),
        locale: language.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: ShelfScreen(controller: controller, paneNotifier: pane),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final count in [0, 1, 3]) {
    testWidgets('Local books open from the offline shelf with $count shows', (
      t,
    ) async {
      await mount(
        t,
        [for (var i = 0; i < count; i++) _task('show$i', 1)],
        size: const Size(320, 600),
        scale: 1.2,
      );
      await _tap(
        t,
        count == 0 ? find.text('Local books') : find.byTooltip('Local books'),
      );
      expect(find.text('Open EPUB'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Open EPUB'), findsNothing);
      if (count > 1) {
        await _tap(t, find.text('show0'));
        expect(find.byTooltip('Local books'), findsNothing);
        expect(find.text('Local books'), findsNothing);
      }
      expect(library.calls, isEmpty);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
    'One title per show, independent quick play and offline episode mapping',
    (tester) async {
      await mount(tester, [
        _task('test', 1, title: 'H264'),
        _task('vp9', 1, title: 'VP9'),
        _task('av1', 1, title: 'AV1'),
        _task('test', 1, title: 'HEVC', audio: AudioTrack.dub),
        _task('other', 1),
      ], size: const Size(360, 640));
      for (final title in ['H264', 'VP9', 'AV1']) {
        final button = find.bySemanticsLabel('Play offline · $title');
        expect(button, findsOneWidget);
        expect(tester.getCenter(button).dy, lessThan(530));
      }
      expect(find.text('HEVC'), findsNothing);
      expect(find.text('1 episode · SUB / DUB'), findsOneWidget);
      expect(find.text('2 downloaded · 2.0 MB'), findsOneWidget);
      await tester.tap(find.byTooltip('Play offline · H264'));
      final player = routes.readPlayer();
      expect(player.watchUrl, 'https://example.org/test/1');
      expect(player.initialAudio, AudioTrack.sub);
      expect(player.animeDetail!.episodes.single.hasDub, isTrue);
      expect(player.animeDetail!.episodes.single.hasSub, isTrue);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('H264'));
      expect(find.text('Episode 1'), findsNWidgets(2));
      expect(find.text('VP9'), findsNothing);
      expect(find.text('Remove all downloads'), findsNothing);
      await tester.tap(find.byTooltip('Play offline').last);
      expect(routes.readPlayer().initialAudio, AudioTrack.dub);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Only completed episodes of this soundtrack reach the theater, in order',
    (tester) async {
      await mount(tester, [
        _task('A', 3),
        _task('B', 1, title: 'A'),
        _task('A', 1),
        _task('A', 2),
        _task('A', 4, audio: AudioTrack.dub),
        _task('A', 5, status: DownloadStatus.queued),
      ]);
      expect(find.text('A'), findsNWidgets(2));
      await _tap(tester, find.text('A').first);
      await _tap(tester, find.text('Ascending'));
      expect(
        tester.getTopLeft(find.text('Episode 1')).dy,
        greaterThan(tester.getTopLeft(find.text('Episode 3')).dy),
      );
      await tester.tap(find.text('Episode 2'));
      final player = routes.readPlayer();
      expect(player.animeDetail!.slug, 'A');
      expect(player.watchUrl, 'https://example.org/A/2');
      expect(player.animeDetail!.episodes.map((e) => e.watchUrl), [
        for (var i = 1; i <= 3; i++) 'https://example.org/A/$i',
      ]);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('Quick play follows available history, including the audio', (
    tester,
  ) async {
    final saved = _task('A', 8, audio: AudioTrack.dub);
    controller.seedForTest(
      progress: [
        WatchProgress(
          slug: saved.animeSlug,
          infoUrl: saved.infoUrl,
          enTitle: saved.enTitle,
          jpTitle: saved.jpTitle,
          posterUrl: saved.posterUrl,
          episodeNumber: saved.episodeNumber,
          episodeWatchUrl: saved.watchUrl,
          positionSeconds: 145,
          durationSeconds: 1300,
          audio: saved.audio,
          updatedAtMs: 1,
        ),
      ],
    );
    await mount(tester, [
      _task('A', 1),
      _task('A', 8),
      saved,
      _task('A', 9, audio: AudioTrack.dub),
      _task('B', 8, audio: AudioTrack.dub),
    ]);
    await tester.tap(find.byTooltip('Play offline · A'));
    final screen = routes.readPlayer();
    expect(screen.initialAudio, AudioTrack.dub);
    expect(screen.watchUrl, saved.watchUrl);
    expect(screen.animeDetail!.episodes.map((e) => e.number), [8, 9]);
    await tester.pumpAndSettle();
    await library.deleteTask(saved.id);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Play offline · A'));
    final fallback = routes.readPlayer();
    expect(fallback.initialAudio, AudioTrack.sub);
    expect(fallback.watchUrl, 'https://example.org/A/1');
    await tester.pumpAndSettle();
  });

  testWidgets('Single controls, long press and empty detail stay scoped', (
    tester,
  ) async {
    final task = _task(
      'A',
      1,
      status: DownloadStatus.downloading,
    ).copyWith(progress: .4, downloadedSegments: 2, totalSegments: 5);
    await mount(tester, [task, _task('B', 1)]);
    expect(find.byTooltip('Play offline · A'), findsNothing);
    await _tap(tester, find.text('A'));
    await _tap(tester, find.byTooltip('Pause download'));
    expect(find.text('Paused · 40% (2/5)'), findsOneWidget);
    await _tap(tester, find.byTooltip('Resume download'));
    expect(library.calls, ['pause A|1|sub', 'resume A|1|sub']);
    await tester.longPress(find.text('Episode 1'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await _tap(tester, find.byTooltip('Remove selected'));
    await _tap(tester, find.text('Remove'));
    expect(find.text('No downloads yet'), findsOneWidget);
    expect(find.text('B'), findsNothing);
    expect(library.tasks.keys, ['B|1|sub']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('B'), findsOneWidget);
  });

  testWidgets(
    'Actions skip replacements, continue after errors and redact failures',
    (tester) async {
      final previous = _task('A', 1, status: DownloadStatus.queued);
      final broken = _task('A', 2, status: DownloadStatus.queued);
      final good = _task('A', 3, status: DownloadStatus.queued);
      await mount(tester, [
        DownloadTaskRecord.fromJson({...previous.toJson(), 'createdAtMs': 4}),
        broken,
        good,
      ]);
      library.failId = broken.id;
      await applyDownloadAction(
        tester.element(find.byType(DownloadLibrary)),
        controller,
        DownloadAction.pause,
        [previous, broken, good],
        batch: true,
      );
      await tester.pumpAndSettle();
      expect(library.calls, ['pause A|2|sub', 'pause A|3|sub']);
      expect(
        find.textContaining('Could not update every download'),
        findsOneWidget,
      );
      expect(find.textContaining('private path'), findsNothing);
    },
  );

  testWidgets(
    'Cancel confirms the selected snapshot before dropping progress',
    (tester) async {
      final task = _task('A', 1, status: DownloadStatus.paused);
      await mount(
        tester,
        [task],
        size: const Size(320, 700),
        scale: 1.5,
        language: AppLanguage.zh,
      );
      await _tap(tester, find.byTooltip('取消下载'));
      expect(find.text('取消下载？'), findsOneWidget);
      expect(find.textContaining('从头下载'), findsOneWidget);
      expect(library.calls, isEmpty);
      library.tasks[task.id] = DownloadTaskRecord.fromJson({
        ...task.toJson(),
        'createdAtMs': 2,
      });
      library.libraryChanges.value++;
      await _tap(tester, find.text('确认取消'));
      expect(library.calls, isEmpty);
      await _tap(tester, find.byTooltip('取消下载'));
      await _tap(tester, find.text('确认取消'));
      expect(library.calls, ['cancel A|1|sub']);
      expect(find.byTooltip('重试下载'), findsOneWidget);
    },
  );

  testWidgets('Bulk actions use eligible selected tracks in this group only', (
    tester,
  ) async {
    await mount(tester, [
      _task('A', 1),
      _task('A', 1, audio: AudioTrack.dub, status: DownloadStatus.paused),
      _task('A', 2, status: DownloadStatus.downloading),
      _task('A', 3, status: DownloadStatus.queued),
      _task('A', 4, status: DownloadStatus.failed),
      _task('A', 5, status: DownloadStatus.canceled),
      _task('B', 1, status: DownloadStatus.downloading),
    ]);
    expect(find.text('5 episodes · SUB / DUB'), findsOneWidget);
    expect(find.text('1 downloaded · 6.0 MB'), findsOneWidget);
    expect(find.text('1 queued'), findsOneWidget);
    expect(find.text('1 paused'), findsOneWidget);
    expect(find.text('1 failed'), findsOneWidget);
    await _tap(tester, find.text('A'));
    await _tap(tester, find.text('Select'));
    await _tap(tester, find.text('Select all'));
    expect(find.text('6 selected'), findsOneWidget);
    await _tap(tester, find.byTooltip('Pause selected'));
    expect(library.calls, ['pause A|2|sub', 'pause A|3|sub']);
    await _tap(tester, find.byTooltip('Resume selected'));
    expect(library.calls.skip(2), [
      'resume A|1|dub',
      'resume A|2|sub',
      'resume A|3|sub',
    ]);
    await _tap(tester, find.byTooltip('Retry selected'));
    expect(library.calls.skip(5), ['retry A|4|sub', 'retry A|5|sub']);
    await _tap(tester, find.byTooltip('Remove selected'));
    await _tap(tester, find.text('Keep downloads'));
    expect(library.tasks, hasLength(7));
    await _tap(tester, find.byKey(const ValueKey('A|1|sub')));
    expect(find.text('5 selected'), findsOneWidget);
    await _tap(tester, find.byTooltip('Remove selected'));
    expect(find.text('Remove selected downloads?'), findsOneWidget);
    await _tap(tester, find.text('Remove'));
    expect(library.tasks.keys, ['A|1|sub', 'B|1|sub']);
    expect(library.tasks['B|1|sub']!.status, DownloadStatus.downloading);
    expect(find.text('Episode 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Theater entry protects the playing track even when selecting all',
    (tester) async {
      await mount(tester, [
        _task('A', 1),
        _task('A', 1, audio: AudioTrack.dub),
        _task('B', 2),
      ], size: const Size(1200, 820));
      showDownloadGroup(
        tester.element(find.byType(ShelfScreen)),
        controller: controller,
        slug: 'A',
        protectedTaskId: 'A|1|sub',
      );
      await tester.pumpAndSettle();
      expect(find.text('Now playing'), findsOneWidget);
      expect(find.byTooltip('Remove download'), findsOneWidget);
      await _tap(tester, find.text('Select'));
      await _tap(tester, find.text('Select all'));
      expect(find.text('1 selected'), findsOneWidget);
      await _tap(tester, find.text('Remove selected'));
      await _tap(tester, find.text('Remove'));
      expect(library.tasks.keys, ['A|1|sub', 'B|2|sub']);
      expect(find.byTooltip('Remove download'), findsNothing);
      expect(find.text('Select'), findsNothing);
    },
  );

  for (final language in AppLanguage.values) {
    for (final brightness in Brightness.values) {
      testWidgets('Compact and large text, ${language.name} $brightness', (
        tester,
      ) async {
        final tr = language.tr;
        final title = 'とても長い番組名' * 10;
        await mount(
          tester,
          [
            _task('A', 13, title: title, status: DownloadStatus.paused),
            _task('A', 12, status: DownloadStatus.failed),
            _task('B', 1),
          ],
          size: const Size(280, 560),
          scale: 1.7,
          language: language,
          brightness: brightness,
        );
        await _tap(tester, find.text(title));
        await _tap(tester, find.text(tr('批量选择', 'Select')));
        await _tap(tester, find.byTooltip(tr('全选', 'Select all')));
        expect(find.byTooltip(tr('继续所选', 'Resume selected')), findsOneWidget);
        expect(find.byTooltip(tr('重试所选', 'Retry selected')), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(tr('批量选择', 'Select')), findsOneWidget);
      });
    }
  }
}
